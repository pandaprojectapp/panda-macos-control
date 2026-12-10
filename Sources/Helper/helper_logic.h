#pragma once
#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define PANDA_MAX_FANS 8u

typedef enum {
    PANDA_CMD_INVALID = 0,
    PANDA_CMD_PING,
    PANDA_CMD_CAPS,
    PANDA_CMD_RESTORE,
    PANDA_CMD_APPLY,
    PANDA_CMD_UPDATE,
    PANDA_CMD_LIMIT,
    PANDA_CMD_CHARGE,
    PANDA_CMD_INFLOW,
    PANDA_CMD_SLEEPBLOCK,
    PANDA_CMD_LOWPOWER
} PandaCmdType;

typedef struct {
    PandaCmdType type;
    unsigned fan_count;
    unsigned rpms[PANDA_MAX_FANS];
    unsigned value;
    char scope;
} PandaParsedCmd;

static inline float panda_clamp_fan_target(float requested, float floor_rpm, float lo, float hi, bool overheating) {
    if (!isfinite(lo) || !isfinite(hi) || !(lo > 0.0f && hi >= lo && hi <= 12000.0f)) return NAN;
    if (overheating) return hi;
    if (!isfinite(requested) || requested < 0.0f || requested > 12000.0f) return NAN;
    if (!isfinite(floor_rpm) || floor_rpm < 0.0f || floor_rpm > hi) return NAN;
    float base = fmaxf(lo, fmaxf(floor_rpm, requested));
    return fminf(hi, base);
}

static inline bool panda_parse_uint_token(const char **cursor, unsigned max_val, unsigned *out) {
    const char *p = *cursor;
    while (*p == ' ') p++;
    if (!isdigit((unsigned char)*p)) return false;
    errno = 0;
    char *end = NULL;
    unsigned long v = strtoul(p, &end, 10);
    if (errno != 0 || end == p || v > max_val) return false;
    *cursor = end;
    *out = (unsigned)v;
    return true;
}

static inline bool panda_parse_rpm_list(const char *args, unsigned max_fans, unsigned *out_count, unsigned out_rpms[PANDA_MAX_FANS]) {
    if (!args || !out_count || !out_rpms || max_fans == 0 || max_fans > PANDA_MAX_FANS) return false;
    const char *p = args;
    unsigned count = 0;
    while (*p != '\n' && *p != '\0') {
        while (*p == ' ') p++;
        if (*p == '\n' || *p == '\0') break;
        if (count >= max_fans) return false;
        unsigned val = 0;
        if (!panda_parse_uint_token(&p, 12000u, &val)) return false;
        if (*p != ' ' && *p != '\n') return false;
        out_rpms[count++] = val;
    }
    if (count == 0 || *p != '\n' || p[1] != '\0') return false;
    *out_count = count;
    return true;
}

static inline bool panda_parse_command(const char *line, unsigned expected_fans, PandaParsedCmd *out) {
    if (!line || !out) return false;
    memset(out, 0, sizeof(*out));
    if (strcmp(line, "PING\n") == 0) { out->type = PANDA_CMD_PING; return true; }
    if (strcmp(line, "CAPS\n") == 0) { out->type = PANDA_CMD_CAPS; return true; }
    if (strcmp(line, "RESTORE\n") == 0) { out->type = PANDA_CMD_RESTORE; return true; }
    if (strncmp(line, "APPLY ", 6) == 0 || strncmp(line, "UPDATE ", 7) == 0) {
        bool is_update = line[0] == 'U';
        const char *args = line + (is_update ? 7 : 6);
        unsigned count = 0;
        if (expected_fans == 0 || expected_fans > PANDA_MAX_FANS) return false;
        if (!panda_parse_rpm_list(args, expected_fans, &count, out->rpms) || count != expected_fans) return false;
        out->type = is_update ? PANDA_CMD_UPDATE : PANDA_CMD_APPLY;
        out->fan_count = count;
        return true;
    }
    if (strncmp(line, "LIMIT ", 6) == 0) {
        const char *p = line + 6;
        unsigned v = 0;
        if (!panda_parse_uint_token(&p, 100u, &v) || v < 20u || *p != '\n' || p[1] != '\0') return false;
        out->type = PANDA_CMD_LIMIT;
        out->value = v;
        return true;
    }
    if (strncmp(line, "CHARGE ", 7) == 0) {
        const char *p = line + 7;
        unsigned v = 0;
        if (!panda_parse_uint_token(&p, 1u, &v) || *p != '\n' || p[1] != '\0') return false;
        out->type = PANDA_CMD_CHARGE;
        out->value = v;
        return true;
    }
    if (strncmp(line, "INFLOW ", 7) == 0) {
        const char *p = line + 7;
        unsigned v = 0;
        if (!panda_parse_uint_token(&p, 1u, &v) || *p != '\n' || p[1] != '\0') return false;
        out->type = PANDA_CMD_INFLOW;
        out->value = v;
        return true;
    }
    if (strncmp(line, "SLEEPBLOCK ", 11) == 0) {
        const char *p = line + 11;
        unsigned v = 0;
        if (!panda_parse_uint_token(&p, 1u, &v) || *p != '\n' || p[1] != '\0') return false;
        out->type = PANDA_CMD_SLEEPBLOCK;
        out->value = v;
        return true;
    }
    if (strncmp(line, "LOWPOWER ", 9) == 0) {
        const char *p = line + 9;
        while (*p == ' ') p++;
        if (p[0] != 'a' && p[0] != 'b' && p[0] != 'c') return false;
        if (p[1] != ' ') return false;
        char scope = p[0];
        p += 2;
        unsigned v = 0;
        if (!panda_parse_uint_token(&p, 1u, &v) || *p != '\n' || p[1] != '\0') return false;
        out->type = PANDA_CMD_LOWPOWER;
        out->scope = scope;
        out->value = v;
        return true;
    }
    return false;
}
