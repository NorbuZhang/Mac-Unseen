# SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
# SPDX-License-Identifier: GPL-3.0-only
"""Compile iSMC v0.16.5's sensor lists and model families into read-only C tables."""
import json
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
print("// Derived from dkorunic/iSMC (C) 2019–2026 Dinko Korunic, GPL-3.0-only.")
for group in ("temp", "fans", "power"):
    print(f"static const Sensor {group}[] = {{")
    for line in (root / "src" / (group + ".txt")).read_text().splitlines():
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        label, key, *family = line.split(":")
        if group == "fans":
            key, label = key.replace("%d", "%"), label.replace("%d", "%")
        if len(key) != 4 or key.count("%") > 1 or len(family) > 1:
            raise ValueError(line)
        fields = [key, label, family[0] if family else ""]
        print("    {" + ", ".join(map(json.dumps, fields)) + "},")
    print("};")
mapping = (root / "internal/platform/mapping.go").read_text()
models = re.findall(r'^\s*"([^"]+)":\s*\{Name:.*?Family: "([^"]+)"', mapping, re.M)
if len(models) != mapping.count('Family: "') or not models:
    raise ValueError("Unrecognized iSMC model table")
print("static const struct { const char *model, *family; } models[] = {")
for model, family in models:
    if family != "Intel":
        print(f"    {{{json.dumps(model)}, {json.dumps(family)}}},")
print("};")
