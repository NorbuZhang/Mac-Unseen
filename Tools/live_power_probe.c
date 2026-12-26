// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)

/*
 * Read-only Apple SMC live power probe for Mac Unseen.
 * Copyright (C) 2026 Mac Unseen contributors.
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License, version 3.
 * SPDX-License-Identifier: GPL-3.0-only
 */

#include <stdio.h>
#include "probe_value.h"

static int read_key(
    io_connect_t connection,
    const char *key,
    double minimum,
    double maximum,
    double *decoded
) {
    SMCVal_t value;
    if (SMCReadKey(connection, key, &value) != kIOReturnSuccess
        || !decode_value(&value, decoded)
        || !isfinite(*decoded)
        || *decoded < minimum
        || *decoded > maximum) {
        return 0;
    }
    return 1;
}

static void write_number(
    const char *name,
    double value,
    int *wrote_value
) {
    if (*wrote_value) {
        putchar(',');
    }
    printf("\"%s\":%.6f", name, value);
    *wrote_value = 1;
}

int main(void) {
    io_connect_t connection = IO_OBJECT_NULL;
    kern_return_t result = SMCOpen("AppleSMC", &connection);
    if (result != kIOReturnSuccess) {
        fprintf(stderr, "unable to open Apple SMC: return code %d\n", result);
        return 1;
    }

    double input_power;
    double battery_power;
    double system_power;
    double input_voltage;
    int has_input_power = read_key(
        connection, "PDTR", -1000, 1000, &input_power
    );
    int has_battery_power = read_key(
        connection, "PPBR", -1000, 1000, &battery_power
    );
    int has_system_power = read_key(
        connection, "PSTR", -1000, 1000, &system_power
    );
    int has_input_voltage = read_key(
        connection, "VD0R", 0, 100, &input_voltage
    );

    putchar('{');
    int wrote_value = 0;
    if (has_input_power) {
        write_number("inputPower", input_power, &wrote_value);
    }
    if (has_battery_power) {
        write_number("batteryPower", battery_power, &wrote_value);
    }
    if (has_system_power) {
        write_number("systemPower", system_power, &wrote_value);
    }
    if (has_input_voltage) {
        write_number("inputVoltage", input_voltage, &wrote_value);
    }
    puts("}");
    SMCClose(connection);
    return wrote_value ? 0 : 1;
}
