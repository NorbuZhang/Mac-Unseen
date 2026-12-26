# Mac Unseen Open-Source Compliance Audit

Updated for the Mac Unseen build in December 2026. This file records build inputs
and packaging checks. Review the actual artifacts and licenses before distribution.

Mac Unseen's original code uses [MPL-2.0](LICENSE). Original contributions are
credited to Xuanyu Zhang. Adaptations retain their upstream credits and terms.
The application communicates with the standalone GPL tools through JSON and
subprocesses. The source archives in this package correspond to those tools.

## Components

### vladkens/macmon

- The AppleCLPC counter identifiers in `Sources/SystemMonitorBridge/Energy.m`
  use the [macOS 27 mapping](https://github.com/vladkens/macmon/blob/main/src/clpc.rs).
- The package includes the MIT notice in `Resources/Licenses/macmon-MIT.txt`.

### bruiselea/MAcordion (accordion addition, 2026-09-28)

- Source revision: `f572aa26161de29d4b6dfc02071d9e4408725918`
- License: MAcordion Custom License, retained verbatim in
  `Resources/Licenses/MAcordion.txt`
- Use: adapted two-detuned-reed synthesis approach and musical keyboard map;
  the DSP callback and lid-motion integration were rewritten for Mac Unseen.
- The upstream text permits use, modification, distribution and sale, provided
  clear, visible credit to the original creator is included.
- Credit and the project link appear in the accordion settings and About page.
  `Attributions.txt` records the source, revision and bundled license location.
- No change to Mac Unseen's root MPL-2.0 license is required by this upstream
  condition. Preserve the MAcordion notice for its adapted material alongside
  the app's license; do not relabel the upstream license as MPL-2.0 or MIT.
- The hinge-use caution in settings is product guidance, not a change to either
  license. The independent GPL tools are described below.

### olvvier/apple-silicon-accelerometer

- Revision: `203685640287449eaecf521c24d1f5e52486ecb7`
- License: MIT
- Use: adapted Apple SPU IOKit access patterns and report layouts in
  `advanced_sensor_helper.py`
- Commercial use: allowed
- Rewriting/modification: allowed
- Conditions: retain the copyright and MIT permission notice in copies or
  substantial portions
- Current status: notice and complete license are bundled

### Kyome22/OpenMultitouchSupport

- Revision: `15c6bb0c6a2d2858559493a28ab23f7ac58648a3`
- License: MIT
- Use: adapted multitouch structures and private API declarations in
  `TrackpadBridge`
- Commercial use: allowed
- Rewriting/modification: allowed
- Conditions: retain the copyright and MIT permission notice
- Current status: source headers identify the adaptation and the complete
  license is bundled

### dkorunic/iSMC

- Version/revision: v0.16.5,
  `9b21ebd2d2a5e8e396e64e7142570c955638a600`
- License: GPL-3.0-only
- Mac Unseen ships a modified subset in three standalone command-line programs.
  The file named iSMC provides the temp, fans and power JSON queries. FanSpeedProbe
  provides RPM and diagnostics. LivePowerProbe reads signed power and voltage.
- Source/MacUnseenProbes.tar.xz contains the Objective-C adaptation, C probes, decoder,
  upstream gosmc transport, model and sensor lists, generator, build script,
  GPL text and credits. Extract it and run `sh build_probes.sh` in MacUnseenProbes.
- The general-purpose Go executable, its modules and its embedded hardware
  reports are no longer distributed in this build. Older packages containing
  that executable still need the corresponding dependency source review.

### smartmontools smartctl

- Version: 7.5, revision 5714
- License: GPL-2.0-or-later
- Use: separate command-line process for NVMe SMART lifetime counters
- Binary provenance: Homebrew arm64 bottle, smartmontools 7.5 revision 0
- Commercial use: allowed, including paid distribution
- Proprietary relicensing: not allowed for smartctl or derivative code
- Current status: GPL text and official 7.5 source archive are bundled; the
  source archive SHA-256 is
  `690b83ca331378da9ea0d9d61008c4b22dde391387b9bbad7f29387f2595f76e`

### Apple frameworks and platform APIs

AppKit, SwiftUI, Foundation, CoreLocation, CoreWLAN, IOKit and system Swift
libraries are supplied by macOS and are not bundled open-source dependencies.
Their use is governed by Apple's SDK and platform agreements.

The SPU and MultitouchSupport interfaces are undocumented/private. This is
separate from open-source licensing:

- direct distribution outside the Mac App Store may still carry contractual,
  compatibility and notarization risks;
- Mac App Store approval should not be expected because the app uses private
  interfaces, requires behavior incompatible with sandboxing, and launches
  privileged helper commands;
- Apple can change or remove these interfaces without notice.

## Commercial release checklist

1. Distribute `Attributions.txt` and all files under `Resources/Licenses`.
2. Keep the GPL source archives available with every binary release.
3. Rebuild all three probes from the included source archive. Provide the
   matching Mac Unseen source and release notices with the published artifacts.
4. Do not impose EULA terms that prohibit recipients from exercising GPL
   rights over iSMC, FanSpeedProbe or smartctl.
5. Record the exact binary hashes, source revisions, compiler/build method and
   any patches for each release.
6. Use direct notarized distribution unless Apple gives explicit approval for
   the private APIs and privileges involved.
7. Re-run the audit whenever a third-party binary or revision changes.

## Rewriting guidance

Ideas, measurements, protocol facts and API names are not automatically
licensed as code. A genuinely independent rewrite can avoid GPL inheritance,
but copying GPL implementation, structure, mappings or non-trivial code into
the rewrite keeps the GPL obligations. Preserve clean-room design notes and
source provenance if replacing GPL tools with proprietary implementations.

### Bundled fan service

Mac Unseen builds the optional fan service from `Sources/FanService`. The
app and service share the socket protocol in `Sources/FanServiceProtocol`.
Both adapt jbforge/mac-fan-control, revision
`ae14180df9d3c762601e1b0126214049c16a7945` (MIT). The original license is
bundled as `Resources/Licenses/FanControl-MIT.txt`. The embedded installer
places the service under `/Library/PrivilegedHelperTools` after authorization.
