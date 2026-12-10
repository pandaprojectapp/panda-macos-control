#include "helper_logic.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

int main(void) {
    // Clamp tests including Apple Silicon zero-RPM floor (= 0)
    assert(fabsf(panda_clamp_fan_target(2500.0f, 0.0f, 2317.0f, 6550.0f, false) - 2500.0f) < 0.01f);
    assert(fabsf(panda_clamp_fan_target(1000.0f, 0.0f, 2317.0f, 6550.0f, false) - 2317.0f) < 0.01f);
    assert(fabsf(panda_clamp_fan_target(2400.0f, 3200.0f, 2317.0f, 6550.0f, false) - 3200.0f) < 0.01f);
    assert(fabsf(panda_clamp_fan_target(9000.0f, 0.0f, 2317.0f, 6550.0f, false) - 6550.0f) < 0.01f);
    assert(fabsf(panda_clamp_fan_target(2400.0f, 0.0f, 2317.0f, 6550.0f, true) - 6550.0f) < 0.01f);
    assert(isnan(panda_clamp_fan_target(-1.0f, 0.0f, 2317.0f, 6550.0f, false)));
    assert(isnan(panda_clamp_fan_target(2500.0f, -1.0f, 2317.0f, 6550.0f, false)));
    assert(isnan(panda_clamp_fan_target(2500.0f, 7000.0f, 2317.0f, 6550.0f, false)));

    // RPM list parser
    unsigned rpms[PANDA_MAX_FANS] = {0};
    unsigned count = 0;
    assert(panda_parse_rpm_list("3500\n", 1, &count, rpms) && count == 1 && rpms[0] == 3500);
    assert(panda_parse_rpm_list("2317 4905\n", 2, &count, rpms) && count == 2 && rpms[0] == 2317 && rpms[1] == 4905);
    assert(!panda_parse_rpm_list("12001\n", 1, &count, rpms));
    assert(!panda_parse_rpm_list("-100\n", 1, &count, rpms));
    assert(!panda_parse_rpm_list("3000abc\n", 1, &count, rpms));
    assert(!panda_parse_rpm_list("3000 4000\n", 1, &count, rpms));
    assert(!panda_parse_rpm_list("\n", 1, &count, rpms));
    assert(!panda_parse_rpm_list("3000", 1, &count, rpms));

    // Command parser (v8)
    PandaParsedCmd cmd;
    assert(panda_parse_command("PING\n", 1, &cmd) && cmd.type == PANDA_CMD_PING);
    assert(panda_parse_command("CAPS\n", 1, &cmd) && cmd.type == PANDA_CMD_CAPS);
    assert(panda_parse_command("RESTORE\n", 1, &cmd) && cmd.type == PANDA_CMD_RESTORE);
    assert(panda_parse_command("APPLY 3100\n", 1, &cmd) && cmd.type == PANDA_CMD_APPLY && cmd.fan_count == 1 && cmd.rpms[0] == 3100);
    assert(panda_parse_command("UPDATE 3100 3200\n", 2, &cmd) && cmd.type == PANDA_CMD_UPDATE && cmd.fan_count == 2 && cmd.rpms[1] == 3200);
    assert(!panda_parse_command("APPLY 3100\n", 2, &cmd));
    assert(!panda_parse_command("APPLY 3100\n", 0, &cmd));
    assert(panda_parse_command("LIMIT 80\n", 1, &cmd) && cmd.type == PANDA_CMD_LIMIT && cmd.value == 80);
    assert(!panda_parse_command("LIMIT 19\n", 1, &cmd));
    assert(!panda_parse_command("LIMIT 101\n", 1, &cmd));
    assert(panda_parse_command("CHARGE 0\n", 1, &cmd) && cmd.type == PANDA_CMD_CHARGE && cmd.value == 0);
    assert(panda_parse_command("CHARGE 1\n", 1, &cmd) && cmd.type == PANDA_CMD_CHARGE && cmd.value == 1);
    assert(!panda_parse_command("CHARGE 2\n", 1, &cmd));
    assert(panda_parse_command("INFLOW 0\n", 1, &cmd) && cmd.type == PANDA_CMD_INFLOW && cmd.value == 0);
    assert(panda_parse_command("INFLOW 1\n", 1, &cmd) && cmd.type == PANDA_CMD_INFLOW && cmd.value == 1);
    assert(panda_parse_command("SLEEPBLOCK 1\n", 1, &cmd) && cmd.type == PANDA_CMD_SLEEPBLOCK && cmd.value == 1);
    assert(panda_parse_command("LOWPOWER b 1\n", 1, &cmd) && cmd.type == PANDA_CMD_LOWPOWER && cmd.scope == 'b' && cmd.value == 1);
    assert(!panda_parse_command("LOWPOWER d 1\n", 1, &cmd));
    assert(!panda_parse_command("PING extra\n", 1, &cmd));

    printf("Тесты логики помощника пройдены\n");
    return 0;
}
