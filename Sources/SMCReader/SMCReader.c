#include "SMCReader.h"
#include <IOKit/IOKitLib.h>
#include <stddef.h>
#include <string.h>
#include <signal.h>
#include <stdio.h>
#include <unistd.h>

// AppleSMC's undocumented Intel request layout. Keep the offsets checked at build time.
typedef struct {
    uint8_t major, minor, build, reserved;
    uint16_t release;
} SMCKeyVersion;

typedef struct {
    uint16_t version, length;
    uint32_t cpuPLimit, gpuPLimit, memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} SMCKeyInfo;

typedef struct {
    uint32_t key;
    SMCKeyVersion version;
    SMCPLimitData limits;
    SMCKeyInfo info;
    uint8_t result, status, command;
    uint32_t data32;
    uint8_t bytes[32];
} Packet;

_Static_assert(sizeof(Packet) == 80, "Unexpected SMC packet size");
_Static_assert(offsetof(Packet, result) == 40, "Unexpected result offset");
_Static_assert(offsetof(Packet, bytes) == 48, "Unexpected payload offset");

uint32_t panda_smc_open(void) {
#if defined(__x86_64__)
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return 0;
    io_connect_t connection = 0;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &connection);
    IOObjectRelease(service);
    return result == KERN_SUCCESS ? connection : 0;
#else
    return 0;
#endif
}

void panda_smc_close(uint32_t connection) {
    if (connection) IOServiceClose(connection);
}

static bool call(uint32_t connection, const Packet *input, Packet *output) {
    size_t size = sizeof(*output);
    memset(output, 0, size);
    return IOConnectCallStructMethod(connection, 2, input, sizeof(*input), output, &size) == KERN_SUCCESS
        && size == sizeof(*output) && output->result == 0;
}

bool panda_smc_read(uint32_t connection, uint32_t key, PandaSMCValue *value) {
    Packet input = { .key = key, .command = 9 }, output;
    if (!call(connection, &input, &output) || output.info.dataSize == 0 || output.info.dataSize > sizeof(value->bytes)) return false;
    value->size = output.info.dataSize;
    value->type = output.info.dataType;
    value->attributes = output.info.dataAttributes;
    input.command = 5;
    input.info.dataSize = value->size;
    if (!call(connection, &input, &output)) return false;
    memcpy(value->bytes, output.bytes, value->size);
    return true;
}

bool panda_smc_set_fan_target(uint32_t connection, unsigned fan, uint32_t encoded) {
    if (geteuid() != 0 || fan > 1) return false;
    uint32_t key = 0x46000000u | ((uint32_t)('0' + fan) << 16) | 0x5467u;
    PandaSMCValue current;
    if (!panda_smc_read(connection, key, &current) || current.type != 0x666C7420 || current.size != 4) return false;
    Packet input = { .key = key, .command = 6 };
    input.info.dataSize = 4; input.info.dataType = current.type; input.info.dataAttributes = current.attributes;
    for (unsigned i = 0; i < 4; ++i) input.bytes[i] = (uint8_t)(encoded >> (i * 8));
    Packet output;
    if (!call(connection, &input, &output)) return false;
    for (unsigned attempt = 0; attempt < 10; ++attempt) {
        if (attempt) usleep(50000);
        if (panda_smc_read(connection, key, &current) && current.type == 0x666C7420 && current.size == 4 && memcmp(current.bytes, input.bytes, 4) == 0) return true;
    }
    return false;
}

bool panda_smc_set_fan_mode(uint32_t connection, unsigned fan, bool manual) {
    if (geteuid() != 0 || fan > 1) return false;
    uint32_t key = 0x46000000u | ((uint32_t)('0' + fan) << 16) | 0x4D64u;
    PandaSMCValue value;
    if (!panda_smc_read(connection, key, &value) || value.type != 0x75693820 || value.size != 1) return false;
    Packet packet = { .key = key, .command = 6 };
    packet.info.dataSize = 1;
    packet.info.dataType = value.type;
    packet.info.dataAttributes = value.attributes;
    packet.bytes[0] = manual ? 1 : 0;
    Packet output;
    if (!call(connection, &packet, &output)) return false;
    for (unsigned i = 0; i <= 20; i++) {
        if (panda_smc_read(connection, key, &value) && value.type == 0x75693820 && value.size == 1 && value.bytes[0] == packet.bytes[0]) return true;
        if (i < 20) usleep(50000);
    }
    return false;
}

// Root-only write without readback: status-like keys may accept a write yet report hardware state.
bool panda_smc_write_raw(uint32_t connection, uint32_t key, const uint8_t *bytes, uint32_t size) {
    PandaSMCValue value;
    if (geteuid() != 0 || !bytes || !panda_smc_read(connection, key, &value) || value.size != size) return false;
    Packet packet = { .key = key, .command = 6 };
    packet.info.dataSize = size;
    packet.info.dataType = value.type;
    packet.info.dataAttributes = value.attributes;
    memcpy(packet.bytes, bytes, size);
    Packet output;
    return call(connection, &packet, &output);
}

// Generic root-only write with readback; the caller validates key and value.
bool panda_smc_write(uint32_t connection, uint32_t key, const uint8_t *bytes, uint32_t size) {
    if (!panda_smc_write_raw(connection, key, bytes, size)) return false;
    PandaSMCValue value;
    for (unsigned i = 0; i <= 20; i++) {
        if (panda_smc_read(connection, key, &value) && value.size == size && memcmp(value.bytes, bytes, size) == 0) return true;
        if (i < 20) usleep(50000);
    }
    return false;
}
