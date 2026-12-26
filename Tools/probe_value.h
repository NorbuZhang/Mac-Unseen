// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: GPL-3.0-only
// Shared by the standalone GPL probes. Numeric formats follow iSMC v0.16.5
// (Dinko Korunic, 2019–2026), including the Ta0P firmware exception.
#pragma once
__attribute__((used, section("__TEXT,__credits")))
static const char forma_credit[] = "Mac Unseen / SMC probes / 2026 Xuanyu Zhang / iSMC / GPL-3.0-only | https://github.com/NorbuZhang/Mac-Unseen";

#include <math.h>
#include <stdint.h>
#include <string.h>
#include "smc.h"

static inline uint32_t read_big_endian_uint(const UInt8 *bytes, UInt32 size) {
    uint32_t n = 0;
    for (UInt32 i = 0; i < size && i < 4; ++i) n = (n << 8) | bytes[i];
    return n;
}

static inline int decode_value(const SMCVal_t *v, double *out) {
    const char *type = v->dataType;
    if (!v->dataSize) return 0;
    if (!strncmp(type, "flt", 3) && !memcmp(v->key, "Ta0P", 4)) type = "sp78";
    if (!strncmp(type, "flt", 3) && v->dataSize >= 4) {
        float number;
        memcpy(&number, v->bytes, sizeof(number)); // little-endian arm64
        if (!isfinite(number)) return 0;
        *out = number;
    } else if (!strncmp(type, "ioft", 4) && v->dataSize >= 8) {
        uint64_t raw;
        memcpy(&raw, v->bytes, sizeof(raw));
        *out = (double)raw / 65536.0;
    } else if ((!strncmp(type, "fp", 2) || !strncmp(type, "sp", 2)) && v->dataSize >= 2) {
        const char digit = type[3];
        int bits = digit >= '0' && digit <= '9' ? digit - '0'
                 : digit >= 'a' && digit <= 'f' ? digit - 'a' + 10 : -1;
        if (bits < 0) return 0;
        uint16_t raw = (uint16_t)read_big_endian_uint(v->bytes, 2);
        *out = (type[0] == 's' ? (double)(int16_t)raw : (double)raw) / (1u << bits);
    } else if (!strncmp(type, "ui8", 3) || !strncmp(type, "ui16", 4) ||
               !strncmp(type, "ui32", 4) || !strncmp(type, "hex_", 4)) {
        *out = read_big_endian_uint(v->bytes, v->dataSize);
    } else {
        return 0;
    }
    return 1;
}
