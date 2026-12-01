#pragma once
#include <stdbool.h>
#include <stdint.h>
typedef struct { uint32_t type; uint32_t size; uint8_t attributes; uint8_t bytes[32]; } PandaSMCValue;
uint32_t panda_smc_open(void);
void panda_smc_close(uint32_t connection);
bool panda_smc_read(uint32_t connection, uint32_t key, PandaSMCValue *value);
bool panda_smc_set_fan_target(uint32_t connection, unsigned fan, uint32_t encoded);
bool panda_smc_set_fan_mode(uint32_t connection, unsigned fan, bool manual);
bool panda_smc_write(uint32_t connection, uint32_t key, const uint8_t *bytes, uint32_t size);
bool panda_smc_write_raw(uint32_t connection, uint32_t key, const uint8_t *bytes, uint32_t size);
