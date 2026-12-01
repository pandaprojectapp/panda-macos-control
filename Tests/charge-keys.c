// Read-only probe of the SMC keys used for charge control. Build: see build.sh flags.
#include "SMCReader.h"
#include <stdio.h>
int main(void) {
    const char *keys[] = {"BCLM","BFCL","CH0B","CH0C","CH0I","CH0J","CH0K","CHTE","CHIE","CHBI","CHLC","ACLC","AC-W","B0AC","B0RM","B0FC","TB0T","TB1T","TB2T","BNum","BSIn","CHWA","BCF0","CHCC","CHCE","CHCR","CHIM","AC-W","ACEN"};
    uint32_t c = panda_smc_open(); if (!c) return 1;
    for (unsigned i = 0; i < sizeof keys / sizeof *keys; i++) {
        const char *k = keys[i]; uint32_t code = (uint32_t)k[0] << 24 | (uint32_t)k[1] << 16 | (uint32_t)k[2] << 8 | (uint32_t)k[3];
        PandaSMCValue v;
        if (!panda_smc_read(c, code, &v)) { printf("%s: —\n", k); continue; }
        printf("%s: type=%c%c%c%c size=%u attr=0x%02x bytes=", k, v.type >> 24, v.type >> 16 & 255, v.type >> 8 & 255, v.type & 255, v.size, v.attributes);
        for (unsigned j = 0; j < v.size; j++) printf("%02x", v.bytes[j]);
        printf("\n");
    }
    panda_smc_close(c); return 0;
}
