# Mac Unseen read-only probes

Run `sh build_probes.sh` on Apple Silicon with Xcode command-line tools and Python 3.
The extracted directory contains all inputs. No Go runtime, downloaded modules or signing key are needed.

These are separate GPL-3.0-only command-line programs. They print JSON on standard output.

- `iSMC -o json temp`, `iSMC -o json power` and `iSMC -o json fans` run the Mac Unseen subset of iSMC.
- `FanSpeedProbe` includes actual RPM and accepts `--diagnostic` for mode and target.
- `LivePowerProbe` reads signed battery, system and input power, plus input voltage.

Xuanyu Zhang adapted the three queries and HID temperature handling on 2026-12-19 from
[dkorunic/iSMC v0.16.5](https://github.com/dkorunic/iSMC/tree/9b21ebd2d2a5e8e396e64e7142570c955638a600).
The original CLI, hardware reports and Go dependencies are absent. The Objective-C program
uses the original sensor lists, platform mapping and AppleSMC transport. It exports numeric
quantities including stopped fans. The three programs share a read-only value decoder.
Preserve upstream notices, the included license and this build script.

The sensor tables in src/ and model table in internal/platform/ come from iSMC,
copyright 2019–2026 Dinko Korunic. See gosmc/ for the transport and its original notices.
