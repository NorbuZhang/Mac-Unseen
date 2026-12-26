// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SystemMonitorBridge

struct AmbientLightReading: Equatable, Sendable {
    let kelvin: Double?
    let lux: Double?

    init(kelvin: Double = .nan, lux: Double = .nan) {
        // A zero temperature means no color reading. Zero lux is valid in the dark.
        self.kelvin = kelvin.isFinite && kelvin >= 1 ? kelvin : nil
        self.lux = lux.isFinite && lux >= 0 ? lux : nil
    }

    var temperatureText: String {
        kelvin.map { format($0, digits: 0) } ?? "—"
    }
}

/// Keep HID calls off the main actor. A page visit owns one client, independent
/// of the optional privileged helper that supplies the raw spectral channels.
actor AmbientLightReader {
    private lazy var client = MUCreateAmbientLightClient()

    func sample() -> AmbientLightReading {
        guard let client else { return AmbientLightReading() }
        let reading = MUReadAmbientLight(client)
        return AmbientLightReading(kelvin: reading.kelvin, lux: reading.lux)
    }
}
