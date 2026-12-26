#!/bin/sh
# SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
# SPDX-License-Identifier: GPL-3.0-only
# Run in the standalone probe source directory. No network or Go installation.
set -eu
cd "$(dirname "$0")"
out=${1:-.}
mkdir -p "$out"
/usr/bin/python3 probe_tables.py . > "$out/probe_tables.h"
compile() {
    name=$1
    shift
    xcrun clang -arch arm64 -mmacosx-version-min=15.0 -Oz -Wall -Wl,-dead_strip \
        -I "$out" -I gosmc "$@" gosmc/smc.c -framework IOKit -framework CoreFoundation -o "$out/$name"
    strip -x "$out/$name"
    codesign --force --sign - "$out/$name"
}
compile FanSpeedProbe fan_speed_probe.c
compile LivePowerProbe live_power_probe.c
# Preserve the old filename and JSON protocol for existing helper clients.
compile iSMC -fobjc-arc telemetry_probe.m -framework Foundation
