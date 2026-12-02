#include "SMCReader.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <poll.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <signal.h>
#include <math.h>
#include <errno.h>
#include <time.h>
#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

static const char path[] = "/var/run/pandafancontrol.sock";
static volatile sig_atomic_t stopping;
static unsigned owned;
static uint64_t deadline;
static float floorRPM[2];
// Sleep blocking is a lease: it expires unless the app renews it.
static uint64_t sleepDeadline;
static uint64_t now_s(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000000000; }
static const uint32_t BCLM = 0x42434c4d;
static bool setLimit(uint32_t c, unsigned limit) {
    uint8_t b = (uint8_t)limit;
    return limit >= 20 && limit <= 100 && panda_smc_write(c, BCLM, &b, 1);
}
static bool pmset(const char *scope, const char *key, const char *value) {
    char *argv[] = { "/usr/bin/pmset", (char *)scope, (char *)key, (char *)value, NULL };
    pid_t pid; int status;
    if (posix_spawn(&pid, argv[0], NULL, NULL, argv, environ) != 0) return false;
    while (waitpid(pid, &status, 0) < 0) if (errno != EINTR) return false;
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}
static bool setSleepBlocked(bool on) {
    bool ok = pmset("-a", "disablesleep", on ? "1" : "0");
    sleepDeadline = on ? (ok ? now_s() + 30 : 0) : (ok ? 0 : now_s()); // failed release retries
    return ok;
}
static void stop(int sig) { (void)sig; stopping = 1; }
static uint32_t key(unsigned i, unsigned suffix) { return 0x46000000u | (('0' + i) << 16) | suffix; }
static int mode(uint32_t c, unsigned i) {
    PandaSMCValue v;
    return panda_smc_read(c, key(i, 0x4d64), &v) && v.type == 0x75693820 && v.size == 1 ? v.bytes[0] : -1;
}
static float rpm(uint32_t c, unsigned i, unsigned suffix) {
    PandaSMCValue v;
    float f;
    if (!panda_smc_read(c, key(i, suffix), &v) || v.type != 0x666c7420 || v.size != 4) return NAN;
    memcpy(&f, v.bytes, 4);
    return f;
}
/* CPU core temperature check: 0 = fine, 1 = hot (85 °C or more: fans go to maximum),
   -1 = no valid reading (the sensor is gone: fans go back to macOS). */
static int thermal(uint32_t c) {
    PandaSMCValue v;
    float n = NAN;
    if (!panda_smc_read(c, 0x54433045, &v)) return -1;
    if (v.type == 0x73703738 && v.size == 2) n = (float)(int16_t)(((unsigned)v.bytes[0] << 8) | v.bytes[1]) / 256.0f;
    else if (v.type == 0x666c7420 && v.size == 4) memcpy(&n, v.bytes, 4);
    if (!(n >= 1 && n < 130)) return -1;
    return n >= 85 ? 1 : 0;
}
static bool restore(uint32_t c) {
    for (unsigned i = 0; i < 2; i++) {
        if (!(owned & (1u << i))) continue;
        if (mode(c, i) != 0) (void)panda_smc_set_fan_mode(c, i, false);
        if (mode(c, i) == 0) owned &= ~(1u << i);
    }
    return owned == 0;
}
static void fullSpeed(uint32_t c) {
    for (unsigned i = 0; i < 2; i++) {
        if (!(owned & (1u << i))) continue;
        float hi = rpm(c, i, 0x4d78);
        if (hi > 0 && hi <= 12000 && rpm(c, i, 0x5467) != hi) {
            uint32_t encoded; memcpy(&encoded, &hi, 4);
            (void)panda_smc_set_fan_target(c, i, encoded);
        }
    }
}
static const char *apply(uint32_t c, unsigned requested[2], bool renewal) {
    if (renewal && owned != 3) return restore(c) ? "ERR lease-expired\n" : "ERR recovery-unconfirmed\n";
    PandaSMCValue count;
    int heat = thermal(c);
    if (heat < 0 || !panda_smc_read(c, 0x464e756d, &count) || count.type != 0x75693820 || count.size != 1 || count.bytes[0] != 2) goto error;
    float targets[2];
    for (unsigned i = 0; i < 2; i++) {
        int currentMode = mode(c, i);
        float lo = rpm(c, i, 0x4d6e), hi = rpm(c, i, 0x4d78);
        if (!(lo > 0 && hi >= lo && hi <= 12000) || requested[i] > 12000 || currentMode != (owned ? 1 : 0)) goto error;
        if (!owned) floorRPM[i] = rpm(c, i, 0x5467);
        if (!(floorRPM[i] > 0 && floorRPM[i] <= hi)) goto error;
        targets[i] = heat > 0 ? hi : fminf(hi, fmaxf(lo, fmaxf(floorRPM[i], requested[i])));
    }
    for (unsigned i = 0; i < 2; i++) {
        if (!(owned & (1u << i))) {
            owned |= 1u << i;
            if (!panda_smc_set_fan_mode(c, i, true)) goto error;
        }
        if (rpm(c, i, 0x5467) != targets[i]) {
            uint32_t encoded; memcpy(&encoded, &targets[i], 4);
            if (!panda_smc_set_fan_target(c, i, encoded)) goto error;
        }
    }
    if (mode(c, 0) != 1 || mode(c, 1) != 1) goto error;
    deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000000000 + 8;
    return "OK profile\n";
error:
    return restore(c) ? "ERR profile-rejected\n" : "ERR recovery-unconfirmed\n";
}
static void client(int fd, uint32_t c) {
    uid_t uid; gid_t gid;
    struct stat console;
    if (getpeereid(fd, &uid, &gid) != 0 || stat("/dev/console", &console) != 0 || (uid != 0 && (uid < 500 || uid != console.st_uid))) return;
    struct timeval timeout = { .tv_sec = 1 };
    if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof timeout) != 0) return;
    char line[96]; size_t size = 0;
    struct timespec start, now;
    clock_gettime(CLOCK_MONOTONIC, &start);
    while (size + 1 < sizeof line) {
        if (read(fd, line + size, 1) != 1) return;
        if (line[size++] == '\n') break;
        clock_gettime(CLOCK_MONOTONIC, &now);
        if (now.tv_sec - start.tv_sec >= 1) return;
    }
    line[size] = 0;
    if (!size || line[size - 1] != '\n' || strlen(line) != size) return;
    const char *response = "ERR request\n";
    unsigned targets[2]; int end = 0;
    if (!strcmp(line, "PING\n")) response = "OK PandaFanControlHelper/6\n";
    else if (!strcmp(line, "RESTORE\n")) response = restore(c) && mode(c, 0) == 0 && mode(c, 1) == 0 ? "OK restored\n" : "ERR recovery-unconfirmed\n";
    else if (sscanf(line, "APPLY %5u %5u%n", &targets[0], &targets[1], &end) == 2 && line[end] == '\n' && line[end + 1] == 0) response = apply(c, targets, false);
    else if (sscanf(line, "UPDATE %5u %5u%n", &targets[0], &targets[1], &end) == 2 && line[end] == '\n' && line[end + 1] == 0) response = apply(c, targets, true);
    unsigned value; char scope[3];
    if (sscanf(line, "LIMIT %3u%n", &value, &end) == 1 && line[end] == '\n' && line[end + 1] == 0) response = setLimit(c, value) ? "OK limit\n" : "ERR limit\n";
    else if (sscanf(line, "SLEEPBLOCK %1u%n", &value, &end) == 1 && value <= 1 && line[end] == '\n' && line[end + 1] == 0) response = setSleepBlocked(value) ? "OK sleep\n" : "ERR sleep\n";
    else if (sscanf(line, "LOWPOWER %2[abc] %1u%n", scope, &value, &end) == 2 && value <= 1 && line[end] == '\n' && line[end + 1] == 0) {
        char flag[3] = { '-', scope[0], 0 };
        response = scope[1] == 0 && pmset(flag, "lowpowermode", value ? "1" : "0") ? "OK lowpower\n" : "ERR lowpower\n";
    }
    (void)write(fd, response, strlen(response));
}
int main(void) {
    char model[64] = {0}; size_t size = sizeof model;
    if (geteuid() != 0 || sysctlbyname("hw.model", model, &size, NULL, 0) || strcmp(model, "MacBookPro16,1")) return 2;
    signal(SIGPIPE, SIG_IGN); signal(SIGTERM, stop); signal(SIGINT, stop);
    uint32_t c = panda_smc_open(); if (!c) return 3;
    int server = socket(AF_UNIX, SOCK_STREAM, 0); if (server < 0) return 4;
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    memcpy(address.sun_path, path, sizeof path);
    unlink(path);
    if (bind(server, (struct sockaddr *)&address, sizeof address) != 0 || chmod(path, 0666) != 0 || listen(server, 4) != 0) return 5;
    while (!stopping) {
        if (owned) {
            int heat = thermal(c);
            if (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1000000000 >= deadline || heat < 0) (void)restore(c);
            else if (heat > 0) fullSpeed(c); /* overheating: never hand hot fans to a slower controller */
        }
        if (sleepDeadline && now_s() >= sleepDeadline) (void)setSleepBlocked(false);
        struct pollfd p = { .fd = server, .events = POLLIN };
        if (poll(&p, 1, 250) <= 0) continue;
        int fd = accept(server, NULL, NULL);
        if (fd >= 0) { client(fd, c); close(fd); }
    }
    for (int i = 0; i < 3 && !restore(c); i++) usleep(150000);
    if (sleepDeadline) (void)setSleepBlocked(false);
    close(server); unlink(path); panda_smc_close(c);
    return owned ? 6 : 0;
}
