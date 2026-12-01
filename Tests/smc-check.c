#include "SMCReader.h"
#include <stdio.h>

static uint32_t key(const char *s) {
    return ((uint32_t)s[0] << 24) | ((uint32_t)s[1] << 16) | ((uint32_t)s[2] << 8) | (uint32_t)s[3];
}

int main(void) {
    uint32_t connection = panda_smc_open();
    if (!connection) return 1;
    const char *keys[] = {"FNum", "F0Ac", "F1Ac", "F0Mn", "F1Mn", "F0Mx", "F1Mx", "F0Tg", "F1Tg", "FS! ", "F0Md", "F1Md"};
    for (size_t i = 0; i < sizeof(keys) / sizeof(*keys); i++) {
        PandaSMCValue v;
        uint32_t k = key(keys[i]);
        if (!panda_smc_read(connection, k, &v)) { printf("%s: unavailable\n", keys[i]); continue; }
        printf("%s type=%08x attr=%02x bytes=", keys[i], v.type, v.attributes);
        for (size_t n = 0; n < v.size; n++) printf("%02x ", v.bytes[n]);
        puts("");
    }
    panda_smc_close(connection);
}
