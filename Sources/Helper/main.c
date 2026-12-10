#include "SMCReader.h"
#include "helper_logic.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <errno.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

typedef enum {
    CHARGE_NONE = 0,
    CHARGE_BCLM,
    CHARGE_CHTE,
    CHARGE_CH0B,
    CHARGE_ASSERTION
} ChargeBackend;

typedef enum {
    ADAPTER_NONE = 0,
    ADAPTER_CHIE,
    ADAPTER_CH0I
} AdapterBackend;

static const char path[] = "/var/run/pandafancontrol.sock";
static volatile sig_atomic_t stopping;
static char hwModel[64];

static unsigned fanCount;
static bool hasFtst;
static unsigned owned;
static uint64_t deadline;
static float floorRPM[PANDA_MAX_FANS];

static ChargeBackend chargeBackend = CHARGE_NONE;
static AdapterBackend adapterBackend = ADAPTER_NONE;

static bool chargePaused;
static uint64_t chargeDeadline;
static IOPMAssertionID chargeAssertion = 0;

static bool inflowDisabled;
static uint64_t inflowDeadline;

// Sleep blocking is a lease: it expires unless the app renews it.
static uint64_t sleepDeadline;

static uint32_t thermalKeys[32];
static unsigned thermalKeyCount;

static uint64_t now_s(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000000000ULL; }

static const uint32_t KEY_BCLM = 0x42434C4Du;
static const uint32_t KEY_CHTE = 0x43485445u;
static const uint32_t KEY_CH0B = 0x43483042u;
static const uint32_t KEY_CH0C = 0x43483043u;
static const uint32_t KEY_CHIE = 0x43484945u;
static const uint32_t KEY_CH0I = 0x43483049u;
static const uint32_t KEY_BUIC = 0x42554943u;

static bool supportedModel(const char *model) {
#if defined(__arm64__)
    return strncmp(model, "Mac", 3) == 0;
#else
    return strcmp(model, "MacBookPro16,1") == 0;
#endif
}

static bool keyWritable(uint32_t c, uint32_t key, uint32_t expectedSize) {
    PandaSMCValue info;
    return panda_smc_key_info(c, key, &info) && info.size == expectedSize && (info.attributes & 0x40u);
}

static bool decodeTemperature(const PandaSMCValue *v, float *out) {
    float n = NAN;
    if (v->type == 0x73703738u && v->size == 2) {
        n = (float)(int16_t)(((unsigned)v->bytes[0] << 8) | v->bytes[1]) / 256.0f;
    } else if (v->type == 0x666C7420u && v->size == 4) {
        memcpy(&n, v->bytes, 4);
    } else if (v->type == 0x696F6674u && v->size == 8) {
        uint64_t raw = 0;
        for (unsigned i = 0; i < 8; i++) raw |= ((uint64_t)v->bytes[i]) << (i * 8);
        n = (float)((double)raw / 65536.0);
    }
    if (!(isfinite(n) && n >= 1.0f && n < 130.0f)) return false;
    *out = n;
    return true;
}

static void addThermalKeyIfValid(uint32_t c, uint32_t key) {
    if (thermalKeyCount >= sizeof(thermalKeys) / sizeof(*thermalKeys)) return;
    for (unsigned i = 0; i < thermalKeyCount; i++) {
        if (thermalKeys[i] == key) return;
    }
    PandaSMCValue v;
    float temp = 0;
    if (panda_smc_read(c, key, &v) && decodeTemperature(&v, &temp)) {
        thermalKeys[thermalKeyCount++] = key;
    }
}

static void detectCapabilities(uint32_t c) {
    PandaSMCValue v;
    if (panda_smc_read(c, 0x464E756Du, &v) && v.type == 0x75693820u && v.size == 1 && v.bytes[0] <= PANDA_MAX_FANS) {
        fanCount = v.bytes[0];
        for (unsigned i = 0; i < fanCount; i++) {
            if (!panda_smc_fan_mode_key(c, i)) { fanCount = 0; break; }
        }
    }

    PandaSMCValue ftstInfo;
    hasFtst = panda_smc_key_info(c, 0x46747374u, &ftstInfo) && ftstInfo.type == 0x75693820u && ftstInfo.size == 1 && (ftstInfo.attributes & 0x40u);

    const uint32_t priorityThermal[] = { 0x54564330u, 0x54434D62u, 0x54433045u, 0x54433044u, 0x54433050u }; // TVC0, TCMb, TC0E, TC0D, TC0P
    for (size_t i = 0; i < sizeof(priorityThermal) / sizeof(*priorityThermal); i++) {
        addThermalKeyIfValid(c, priorityThermal[i]);
    }
    uint32_t totalKeys = panda_smc_key_count(c);
    for (uint32_t i = 0; i < totalKeys && thermalKeyCount < 32; i++) {
        uint32_t key = 0;
        if (!panda_smc_key_by_index(c, i, &key)) continue;
        uint8_t c0 = (key >> 24) & 0xFFu;
        uint8_t c1 = (key >> 16) & 0xFFu;
        if (c0 == 'T' && (c1 == 'p' || c1 == 'e')) addThermalKeyIfValid(c, key);
    }

    if (keyWritable(c, KEY_BCLM, 1)) {
        chargeBackend = CHARGE_BCLM;
    } else if (keyWritable(c, KEY_CHTE, 4)) {
        chargeBackend = CHARGE_CHTE;
    } else if (keyWritable(c, KEY_CH0B, 1) && keyWritable(c, KEY_CH0C, 1)) {
        chargeBackend = CHARGE_CH0B;
    } else {
        IOPMAssertionID probe = 0;
        if (IOPMAssertionCreateWithName(CFSTR("ChargeInhibit"), kIOPMAssertionLevelOn, CFSTR("Panda charge capability probe"), &probe) == kIOReturnSuccess) {
            IOPMAssertionRelease(probe);
            chargeBackend = CHARGE_ASSERTION;
        } else {
            chargeBackend = CHARGE_NONE;
        }
    }

    if (keyWritable(c, KEY_CHIE, 1)) {
        adapterBackend = ADAPTER_CHIE;
    } else if (keyWritable(c, KEY_CH0I, 1)) {
        adapterBackend = ADAPTER_CH0I;
    } else {
        adapterBackend = ADAPTER_NONE;
    }
}

static const char *chargeBackendName(void) {
    switch (chargeBackend) {
    case CHARGE_BCLM: return "bclm";
    case CHARGE_CHTE: return "chte";
    case CHARGE_CH0B: return "ch0b";
    case CHARGE_ASSERTION: return "assertion";
    default: return "none";
    }
}

static const char *adapterBackendName(void) {
    switch (adapterBackend) {
    case ADAPTER_CHIE: return "chie";
    case ADAPTER_CH0I: return "ch0i";
    default: return "none";
    }
}

static int rawBatteryPercent(uint32_t c) {
    PandaSMCValue v;
    if (panda_smc_read(c, KEY_BUIC, &v) && v.size == 1 && v.bytes[0] <= 100) return v.bytes[0];
    return -1;
}

static bool setLimit(uint32_t c, unsigned limit) {
    if (chargeBackend != CHARGE_BCLM || limit < 20 || limit > 100) return false;
    uint8_t b = (uint8_t)limit;
    return panda_smc_write(c, KEY_BCLM, &b, 1);
}

static bool setChargePaused(uint32_t c, bool pause) {
    bool ok = false;
    switch (chargeBackend) {
    case CHARGE_CHTE: {
        uint8_t bytes[4] = { pause ? 1 : 0, 0, 0, 0 };
        ok = panda_smc_write(c, KEY_CHTE, bytes, 4);
        break;
    }
    case CHARGE_CH0B: {
        uint8_t b = pause ? 0x02 : 0x00;
        ok = panda_smc_write(c, KEY_CH0B, &b, 1) && panda_smc_write(c, KEY_CH0C, &b, 1);
        break;
    }
    case CHARGE_ASSERTION:
        if (pause) {
            if (chargeAssertion != 0) ok = true;
            else ok = IOPMAssertionCreateWithName(CFSTR("ChargeInhibit"), kIOPMAssertionLevelOn, CFSTR("Panda MacOS Control: charge limit"), &chargeAssertion) == kIOReturnSuccess;
        } else {
            if (chargeAssertion != 0) { IOPMAssertionRelease(chargeAssertion); chargeAssertion = 0; }
            ok = true;
        }
        break;
    default:
        return false;
    }
    if (ok) {
        chargePaused = pause;
        chargeDeadline = pause ? (now_s() + 60ULL) : 0ULL;
    } else if (!pause) {
        chargeDeadline = now_s();
    }
    return ok;
}

static bool setInflowDisabled(uint32_t c, bool disable) {
    if (disable) {
        int pct = rawBatteryPercent(c);
        if (pct >= 0 && pct <= 15) return false;
    }
    bool ok = false;
    if (adapterBackend == ADAPTER_CHIE) {
        uint8_t b = disable ? 0x08 : 0x00;
        ok = panda_smc_write(c, KEY_CHIE, &b, 1);
    } else if (adapterBackend == ADAPTER_CH0I) {
        uint8_t b = disable ? 0x01 : 0x00;
        ok = panda_smc_write(c, KEY_CH0I, &b, 1);
    } else {
        return false;
    }
    if (ok) {
        inflowDisabled = disable;
        inflowDeadline = disable ? (now_s() + 30ULL) : 0ULL;
    } else if (!disable) {
        inflowDeadline = now_s();
    }
    return ok;
}

static bool pmset(const char *scope, const char *key, const char *value) {
    char *argv[] = { "/usr/bin/pmset", (char *)scope, (char *)key, (char *)value, NULL };
    pid_t pid;
    int status;
    if (posix_spawn(&pid, argv[0], NULL, NULL, argv, environ) != 0) return false;
    while (waitpid(pid, &status, 0) < 0) if (errno != EINTR) return false;
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

static bool setSleepBlocked(bool on) {
    bool ok = pmset("-a", "disablesleep", on ? "1" : "0");
    sleepDeadline = on ? (ok ? now_s() + 30ULL : 0ULL) : (ok ? 0ULL : now_s());
    return ok;
}

static void stop(int sig) { (void)sig; stopping = 1; }

static uint32_t fanKey(unsigned i, unsigned suffix) { return 0x46000000u | (('0' + i) << 16) | suffix; }

static int mode(uint32_t c, unsigned i) {
    uint32_t k = panda_smc_fan_mode_key(c, i);
    if (!k) return -1;
    PandaSMCValue v;
    return panda_smc_read(c, k, &v) && v.type == 0x75693820u && v.size == 1 ? v.bytes[0] : -1;
}

static float rpm(uint32_t c, unsigned i, unsigned suffix) {
    PandaSMCValue v;
    if (!panda_smc_read(c, fanKey(i, suffix), &v)) return NAN;
    if (v.type == 0x666C7420u && v.size == 4) {
        float f = NAN;
        memcpy(&f, v.bytes, 4);
        return f;
    }
    if (v.type == 0x66706532u && v.size == 2) {
        uint16_t raw = ((uint16_t)v.bytes[0] << 8) | v.bytes[1];
        return (float)raw / 4.0f;
    }
    return NAN;
}

/* CPU core temperature check across discovered sensors:
   0 = fine, 1 = hot (>= 85 C: fans go to maximum), -1 = no valid reading (restore to macOS). */
static int thermal(uint32_t c) {
    float maxTemp = -1.0f;
    for (unsigned i = 0; i < thermalKeyCount; i++) {
        PandaSMCValue v;
        float t = 0;
        if (panda_smc_read(c, thermalKeys[i], &v) && decodeTemperature(&v, &t)) {
            if (t > maxTemp) maxTemp = t;
        }
    }
    if (maxTemp < 1.0f) return -1;
    return maxTemp >= 85.0f ? 1 : 0;
}

static bool restore(uint32_t c) {
    for (unsigned i = 0; i < fanCount; i++) {
        if (!(owned & (1u << i))) continue;
        if (mode(c, i) == 1) (void)panda_smc_set_fan_mode(c, i, false);
        int m = mode(c, i);
        if (m == 0 || m == 3) owned &= ~(1u << i);
    }
    if (owned == 0 && hasFtst) (void)panda_smc_set_fan_test(c, false);
    return owned == 0;
}

static void fullSpeed(uint32_t c) {
    for (unsigned i = 0; i < fanCount; i++) {
        if (!(owned & (1u << i))) continue;
        float hi = rpm(c, i, 0x4D78u);
        float cur = rpm(c, i, 0x5467u);
        if (hi > 0.0f && hi <= 12000.0f && (!isfinite(cur) || fabsf(cur - hi) >= 1.0f)) {
            (void)panda_smc_set_fan_target_rpm(c, i, hi);
        }
    }
}

static const char *apply(uint32_t c, const unsigned requested[PANDA_MAX_FANS], unsigned count, bool renewal) {
    if (fanCount == 0 || count != fanCount) return "ERR no-fans\n";
    unsigned allOwnedMask = (1u << fanCount) - 1u;
    if (renewal && owned != allOwnedMask) return restore(c) ? "ERR lease-expired\n" : "ERR recovery-unconfirmed\n";
    int heat = thermal(c);
    if (heat < 0) goto error;

    float targets[PANDA_MAX_FANS];
    for (unsigned i = 0; i < fanCount; i++) {
        int currentMode = mode(c, i);
        float lo = rpm(c, i, 0x4D6Eu), hi = rpm(c, i, 0x4D78u);
        if (!(lo > 0.0f && hi >= lo && hi <= 12000.0f)) goto error;
        if (owned) {
            if (currentMode != 1) goto error;
        } else {
            if (currentMode != 0 && currentMode != 3) goto error;
            float tg = rpm(c, i, 0x5467u);
            if (!isfinite(tg) || tg < 0.0f) tg = rpm(c, i, 0x4163u);
            floorRPM[i] = tg;
        }
        targets[i] = panda_clamp_fan_target((float)requested[i], floorRPM[i], lo, hi, heat > 0);
        if (!isfinite(targets[i])) goto error;
    }

    if (!owned && hasFtst && !panda_smc_set_fan_test(c, true)) goto error;
    for (unsigned i = 0; i < fanCount; i++) {
        if (!(owned & (1u << i))) {
            owned |= (1u << i);
            if (!panda_smc_set_fan_mode(c, i, true)) goto error;
        }
        float cur = rpm(c, i, 0x5467u);
        if (!isfinite(cur) || fabsf(cur - targets[i]) >= 1.0f) {
            if (!panda_smc_set_fan_target_rpm(c, i, targets[i])) goto error;
        }
    }
    for (unsigned i = 0; i < fanCount; i++) {
        if (mode(c, i) != 1) goto error;
    }
    deadline = now_s() + 8ULL;
    return "OK profile\n";
error:
    return restore(c) ? "ERR profile-rejected\n" : "ERR recovery-unconfirmed\n";
}

static void client(int fd, uint32_t c) {
    uid_t uid;
    gid_t gid;
    struct stat console;
    if (getpeereid(fd, &uid, &gid) != 0 || stat("/dev/console", &console) != 0 || (uid != 0 && (uid < 500 || uid != console.st_uid))) return;
    struct timeval timeout = { .tv_sec = 1 };
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) != 0) return;

    char line[128];
    size_t size = 0;
    uint64_t startNs = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    while (size + 1 < sizeof line) {
        if (read(fd, line + size, 1) != 1) return;
        if (line[size++] == '\n') break;
        if (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - startNs >= 1000000000ULL) return;
    }
    line[size] = 0;
    if (!size || line[size - 1] != '\n' || strlen(line) != size) return;

    char capsBuffer[192];
    const char *response = "ERR request\n";
    PandaParsedCmd cmd;
    if (!panda_parse_command(line, fanCount, &cmd)) {
        (void)write(fd, response, strlen(response));
        return;
    }

    switch (cmd.type) {
    case PANDA_CMD_PING:
        response = "OK PandaFanControlHelper/7\n";
        break;
    case PANDA_CMD_CAPS:
        snprintf(capsBuffer, sizeof capsBuffer, "OK fans=%u charge=%s adapter=%s ftst=%u model=%s\n",
                 fanCount, chargeBackendName(), adapterBackendName(), hasFtst ? 1u : 0u, hwModel);
        response = capsBuffer;
        break;
    case PANDA_CMD_RESTORE: {
        bool ok = restore(c);
        for (unsigned i = 0; ok && i < fanCount; i++) {
            int m = mode(c, i);
            if (m != 0 && m != 3) ok = false;
        }
        response = ok ? "OK restored\n" : "ERR recovery-unconfirmed\n";
        break;
    }
    case PANDA_CMD_APPLY:
        response = apply(c, cmd.rpms, cmd.fan_count, false);
        break;
    case PANDA_CMD_UPDATE:
        response = apply(c, cmd.rpms, cmd.fan_count, true);
        break;
    case PANDA_CMD_LIMIT:
        response = setLimit(c, cmd.value) ? "OK limit\n" : "ERR limit\n";
        break;
    case PANDA_CMD_CHARGE:
        response = setChargePaused(c, cmd.value == 0) ? "OK charge\n" : "ERR charge\n";
        break;
    case PANDA_CMD_INFLOW:
        response = setInflowDisabled(c, cmd.value == 0) ? "OK inflow\n" : "ERR inflow\n";
        break;
    case PANDA_CMD_SLEEPBLOCK:
        response = setSleepBlocked(cmd.value == 1) ? "OK sleep\n" : "ERR sleep\n";
        break;
    case PANDA_CMD_LOWPOWER: {
        char flag[3] = { '-', cmd.scope, 0 };
        response = pmset(flag, "lowpowermode", cmd.value ? "1" : "0") ? "OK lowpower\n" : "ERR lowpower\n";
        break;
    }
    default:
        break;
    }
    (void)write(fd, response, strlen(response));
}

int main(void) {
    size_t size = sizeof hwModel;
    if (geteuid() != 0 || sysctlbyname("hw.model", hwModel, &size, NULL, 0) != 0 || !supportedModel(hwModel)) return 2;
    signal(SIGPIPE, SIG_IGN);
    signal(SIGTERM, stop);
    signal(SIGINT, stop);

    uint32_t c = panda_smc_open();
    if (!c) return 3;
    detectCapabilities(c);

    int server = socket(AF_UNIX, SOCK_STREAM, 0);
    if (server < 0) { panda_smc_close(c); return 4; }
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    memcpy(address.sun_path, path, sizeof path);
    unlink(path);
    if (bind(server, (struct sockaddr *)&address, sizeof address) != 0 || chmod(path, 0666) != 0 || listen(server, 4) != 0) {
        close(server);
        panda_smc_close(c);
        return 5;
    }

    while (!stopping) {
        uint64_t now = now_s();
        if (owned) {
            int heat = thermal(c);
            if (now >= deadline || heat < 0) (void)restore(c);
            else if (heat > 0) fullSpeed(c); /* overheating: never hand hot fans to a slower controller */
        }
        if (inflowDisabled) {
            int pct = rawBatteryPercent(c);
            if (now >= inflowDeadline || (pct >= 0 && pct <= 15)) (void)setInflowDisabled(c, false);
        }
        if (chargePaused && now >= chargeDeadline) (void)setChargePaused(c, false);
        if (sleepDeadline && now >= sleepDeadline) (void)setSleepBlocked(false);

        struct pollfd p = { .fd = server, .events = POLLIN };
        if (poll(&p, 1, 250) <= 0) continue;
        int fd = accept(server, NULL, NULL);
        if (fd >= 0) { client(fd, c); close(fd); }
    }

    for (int i = 0; i < 3 && !restore(c); i++) usleep(150000);
    if (inflowDisabled) (void)setInflowDisabled(c, false);
    if (chargePaused) (void)setChargePaused(c, false);
    if (sleepDeadline) (void)setSleepBlocked(false);
    close(server);
    unlink(path);
    panda_smc_close(c);
    return owned ? 6 : 0;
}
