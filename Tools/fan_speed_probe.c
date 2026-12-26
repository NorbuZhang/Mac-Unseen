// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)

/*
 * Read-only Apple SMC fan speed probe for Mac Unseen.
 * Copyright (C) 2026 Mac Unseen contributors.
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License, version 3.
 * SPDX-License-Identifier: GPL-3.0-only
 */

#include <stdio.h>
#include "probe_value.h"

static int decode_speed(const SMCVal_t *value, double *speed) {
    return decode_value(value, speed) && *speed >= 0;
}

int main(int argc, const char *argv[]) {
    const int diagnostic = argc == 2 && strcmp(argv[1], "--diagnostic") == 0;
    io_connect_t connection = IO_OBJECT_NULL;
    kern_return_t result = SMCOpen("AppleSMC", &connection);
    if (result != kIOReturnSuccess) {
        fprintf(stderr, "unable to open Apple SMC: return code %d\n", result);
        return 1;
    }

    SMCVal_t count_value;
    result = SMCReadKey(connection, "FNum", &count_value);
    if (result != kIOReturnSuccess || count_value.dataSize == 0) {
        SMCClose(connection);
        fprintf(stderr, "unable to read fan count\n");
        return 1;
    }

    uint32_t fan_count = read_big_endian_uint(
        count_value.bytes,
        count_value.dataSize
    );
    if (fan_count > 32) {
        fan_count = 32;
    }

    printf("{\"fanCount\":%u,\"speeds\":[", fan_count);
    int wrote_speed = 0;
    for (uint32_t index = 0; index < fan_count; ++index) {
        char key[5];
        snprintf(key, sizeof(key), "F%uAc", index);
        SMCVal_t value;
        double speed;
        if (SMCReadKey(connection, key, &value) != kIOReturnSuccess
            || !decode_speed(&value, &speed)) {
            continue;
        }
        if (wrote_speed) {
            putchar(',');
        }
        printf(
            "{\"index\":%u,\"key\":\"%s\",\"rpm\":%.3f",
            index + 1,
            key,
            speed
        );
        if (diagnostic) {
            double reading;
            snprintf(key, sizeof(key), "F%uTg", index);
            if (SMCReadKey(connection, key, &value) == kIOReturnSuccess && decode_speed(&value, &reading)) {
                printf(",\"target\":%.3f", reading);
            }
            snprintf(key, sizeof(key), "F%uMd", index);
            if (SMCReadKey(connection, key, &value) != kIOReturnSuccess) {
                snprintf(key, sizeof(key), "F%umd", index);
                if (SMCReadKey(connection, key, &value) != kIOReturnSuccess) {
                    value.dataSize = 0;
                }
            }
            if (value.dataSize && decode_speed(&value, &reading)) {
                printf(",\"mode\":%.0f", reading);
            }
        }
        putchar('}');
        wrote_speed = 1;
    }
    puts("]}");
    SMCClose(connection);
    return 0;
}
