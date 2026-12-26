// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Combine
import Synchronization
import XCTest
@testable import MacUnseen

final class SamplingEfficiencyTests: XCTestCase {
    @MainActor func testChartAndMenuShareOnePowerProbePerTick() async {
        let launches = Mutex(0)
        let probe = PowerProbeSampler {
            let value = launches.withLock { count in count += 1; return Double(count) }
            return LivePowerSnapshot(systemPower: value, timestamp: Date())
        }
        let menu = MenuSampler(powerProbe: probe)
        let start = ContinuousClock.now
        let chart = await probe.sample(at: start)
        let pin = await menu.sample(.systemPower, expanded: false)
        XCTAssertEqual(chart?.systemPower, 1)
        XCTAssertEqual(pin.systemPower, 1)
        let next = await probe.sample(at: start + .seconds(1))
        XCTAssertEqual(next?.systemPower, 2)
        XCTAssertEqual(launches.withLock { $0 }, 2)
    }

    @MainActor func testTemperaturePinDoesNotCollectHardwareInventory() async throws {
        let menu = MenuSampler()
        let sample = await menu.sample(.temperature, expanded: false)
        let system = try XCTUnwrap(sample.system)
        XCTAssertFalse(system.thermalState.isEmpty)
        XCTAssertTrue(system.chipName.isEmpty)
        XCTAssertNil(system.serialNumber)
        XCTAssertEqual(system.memoryTotal, 0)
        XCTAssertEqual(system.diskTotal, 0)
    }

    @MainActor func testChartAppendAndEvictionSendOneChange() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let chart = TrendSeries(.trackpad, defaults: defaults)
        let start = Date()
        chart.setLimit(1, at: start)
        chart.append([0], at: start, cadence: 1)
        var updates = 0
        let observer = chart.objectWillChange.sink { updates += 1 }
        defer { observer.cancel() }
        let next = start.addingTimeInterval(1)
        chart.append([0.5], at: next, cadence: 1)
        chart.append([1], at: next, cadence: 1)
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(chart.points.map(\.values), [[0.5]])
        chart.trim(at: next.addingTimeInterval(61))
        XCTAssertEqual(updates, 2)
        XCTAssertTrue(chart.points.isEmpty)
    }

    @MainActor func testStatusCheckDoesNotConsumeSnapshotBeforeUncovering() async throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: directory)
        }
        func write(lux: Double) throws {
            let payload: [String: Any] = ["status": "running", "timestamp": Date().timeIntervalSince1970,
                                           "environment": ["lux": lux]]
            try JSONSerialization.data(withJSONObject: payload)
                .write(to: directory.appendingPathComponent("advanced.json"), options: .atomic)
        }
        try write(lux: 12)
        let store = SensorStore(defaults: defaults, sensorDirectory: directory, probeDirectory: nil)
        defer { store.stop() }
        store.selectedSection = .environment
        store.setDashboardState(visible: false, active: false)
        try write(lux: 74)
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertNil(store.advanced.environment.lux)
        store.setDashboardState(visible: true, active: false)
        XCTAssertEqual(store.advanced.environment.lux, 74, "The window must render the latest sample even without a new helper write or app activation")
    }

    @MainActor func testRevealingInactiveMotionDashboardDoesNotEnableCapture() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        let store = SensorStore(defaults: defaults, sensorDirectory: directory, probeDirectory: nil)
        defer {
            store.stop()
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: directory)
        }
        store.setDashboardState(visible: false, active: true)
        store.selectedSection = .motion
        store.setDashboardState(visible: true, active: false)
        XCTAssertTrue(store.windowIsVisible)
        let data = try Data(contentsOf: directory.appendingPathComponent("config.json"))
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(config["highRateActive"] as? Bool, false)
        XCTAssertEqual(config["activeSection"] as? String, "inactive")
    }

    func testDensePlotKeepsSpikesEndpointsAndGapsInOrder() {
        var column = PlotColumn()
        var output = [CGPoint]()
        let points = [2, 3, 9, 4, 0, 5, 6, 8, 8, 7].enumerated().map { CGPoint(x: $0.offset, y: $0.element) }
        for index in points.indices {
            if index == 7 { column.flush { output.append($0) } } // new run, same pixel
            column.add(points[index], pixel: index < 9 ? 0 : 1) { output.append($0) }
        }
        column.flush { output.append($0) }
        XCTAssertEqual(output, [0, 2, 4, 6, 7, 8, 9].map { points[$0] })
    }

    func testHourOfFastSamplesHasBoundedDrawCost() {
        var column = PlotColumn()
        var emitted = 0
        for i in 0..<36000 {
            column.add(CGPoint(x: i, y: i % 17), pixel: i / 30) { _ in emitted += 1 }
        }
        column.flush { _ in emitted += 1 }
        XCTAssertLessThanOrEqual(emitted, 4 * 1200)
        XCTAssertGreaterThanOrEqual(emitted, 2 * 1200)
    }
}
