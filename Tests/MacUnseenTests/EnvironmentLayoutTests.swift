// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI
import XCTest
@testable import MacUnseen

final class EnvironmentLayoutTests: XCTestCase {
    func testHigherKelvinMovesRightAndTurnsBlue() throws {
        let scale = AmbientScale.temperature
        let environment = EnvironmentValues()
        let warm = try XCTUnwrap(scale.marker(for: 2700)).resolve(in: environment)
        let cool = try XCTUnwrap(scale.marker(for: 8500)).resolve(in: environment)
        XCTAssertGreaterThan(warm.red, warm.blue)
        XCTAssertGreaterThan(cool.blue, cool.red)
        var previous = -1.0
        for kelvin in [2000.0, 2700, 4325, 5000, 6500, 8500, 10000] {
            let position = try XCTUnwrap(scale.fraction(for: kelvin))
            XCTAssertGreaterThan(position, previous)
            previous = position
        }
        XCTAssertEqual(try XCTUnwrap(scale.fraction(for: 4325)), 0.290625, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(AmbientScale.illuminance.fraction(for: 79)), log10(80.0) / 5, accuracy: 0.000001)
        XCTAssertEqual(AmbientScale.illuminance.marker(for: 1), AmbientScale.illuminance.marker(for: 100_000))
    }

    func testScaleBoundsDoNotChangeTheMeasurement() {
        let scale = AmbientScale.temperature
        XCTAssertNil(scale.marker(for: nil))
        XCTAssertNil(scale.marker(for: .nan))
        XCTAssertNil(scale.marker(for: 0))
        XCTAssertNil(scale.marker(for: .infinity))
        XCTAssertNil(AmbientScale.illuminance.fraction(for: -1))
        XCTAssertEqual(AmbientScale.illuminance.fraction(for: 0), 0)
        XCTAssertEqual(scale.fraction(for: 1500), 0)
        XCTAssertEqual(scale.fraction(for: 15000), 1)
        XCTAssertEqual(AmbientLightReading(kelvin: 15000).temperatureText, "15000")
    }

    func testColorTemperatureIsIndependentOfIlluminance() {
        let sample = AmbientLightReading(kelvin: 4519.69, lux: 83.58)
        XCTAssertEqual(sample.kelvin, 4519.69)
        XCTAssertEqual(sample.temperatureText, "4520")
        XCTAssertEqual(sample.lux, 83.58)
        XCTAssertEqual(AmbientLightReading(kelvin: 3200).temperatureText, "3200")
        XCTAssertEqual(AmbientLightReading(lux: 0).lux, 0)
        for value in [0, -1, Double.nan, .infinity, -.infinity] {
            let missing = AmbientLightReading(kelvin: value, lux: 300)
            XCTAssertNil(missing.kelvin)
            XCTAssertEqual(missing.temperatureText, "—")
            XCTAssertEqual(missing.lux, 300)
        }
        XCTAssertNil(AmbientLightReading(lux: -1).lux)
        XCTAssertNil(AmbientLightReading(lux: .infinity).lux)
        XCTAssertEqual(MonitoringRefreshPolicy.interval(for: .environment, active: true), 1)
        XCTAssertNil(MonitoringRefreshPolicy.interval(for: .environment, active: false))
    }

    @MainActor
    func testLiveAmbientLightWithoutHelper() async throws {
        guard ProcessInfo.processInfo.environment["FORMA_TEST_AMBIENT"] == "1" else {
            throw XCTSkip("Requires a Mac with an accessible color ambient light sensor.")
        }
        let key = "FormaAmbientTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        let store = SensorStore(defaults: defaults, sensorDirectory: scratch, probeDirectory: nil)
        defer {
            store.stop()
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: scratch)
        }
        func waitForReading() async throws {
            for _ in 0..<60 where store.ambientLight.kelvin == nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertGreaterThan(try XCTUnwrap(store.ambientLight.kelvin), 0)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(store.ambientLight.lux), 0)
            print("Live ALS", store.ambientLight)
        }
        store.selectedSection = .environment
        try await waitForReading()
        XCTAssertFalse(store.advancedSensorsActive)
        try await Task.sleep(for: .milliseconds(1100))
        try await waitForReading()
        store.selectedSection = .about
        XCTAssertNil(store.ambientLight.kelvin)
        store.setWindowVisible(false)
        store.selectedSection = .environment
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(store.ambientLight.kelvin)
        store.setWindowVisible(true)
        try await waitForReading()
    }

    func testBothTopCardsResizeWithContainer() {
        let narrow = EnvironmentTopCardLayout.widths(totalWidth: 760)
        let wide = EnvironmentTopCardLayout.widths(totalWidth: 1_060)

        XCTAssertGreaterThan(wide.angle, narrow.angle)
        XCTAssertGreaterThan(wide.ambient, narrow.ambient)
        XCTAssertEqual(narrow.angle, narrow.ambient)
        XCTAssertEqual(wide.angle, wide.ambient)
        XCTAssertEqual(
            narrow.angle + narrow.ambient + EnvironmentTopCardLayout.spacing,
            760
        )
        XCTAssertEqual(
            wide.angle + wide.ambient + EnvironmentTopCardLayout.spacing,
            1_060
        )
    }
}
