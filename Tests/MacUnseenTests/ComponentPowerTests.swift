// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Synchronization
import XCTest
@testable import MacUnseen

final class ComponentPowerTests: XCTestCase {
    func testCountersUseElapsedTimeAndIndependentPackageTotal() {
        let start: [String: Double] = ["CPU": 10, "GPU": 3, "ANE": 1, "DRAM": 4, "DCS": 5, "Chip": 32]
        let end: [String: Double] = ["CPU": 16, "GPU": 5, "ANE": 1, "DRAM": 5, "DCS": 5.5, "Chip": 44]
        XCTAssertEqual(PowerComponent.watts(from: start, to: end, seconds: 2, cadence: 2),
                       [3, 1, 0, 0.5, 0.25, 6])
        for delay in [0, -1, .infinity, .nan, 300] as [Double] {
            XCTAssertTrue(PowerComponent.watts(from: start, to: end, seconds: delay, cadence: 2)
                .allSatisfy { $0 == nil })
        }
    }

    func testNamedCountersAndGaps() {
        let start: [String: Double] = ["DIE_0_CPU Energy": 10, "DIE_1_CPU Energy": 15,
            "GPU Energy": 10, "ANE0": 0, "DRAM0": 7, "DRAM1": 3]
        var end = start
        end["DIE_0_CPU Energy"] = 13
        end["DIE_1_CPU Energy"] = 19
        end["GPU Energy"] = 0
        end["DRAM0"] = 9
        end["DRAM1"] = 4
        XCTAssertEqual(PowerComponent.watts(from: start, to: end, seconds: 1, cadence: 1),
                       [7, nil, 0, 3, nil, nil])
        end.removeValue(forKey: "DRAM1")
        end["GPU Energy"] = 11
        end["DIE_0_CPU Energy"] = 10
        end["DIE_1_CPU Energy"] = 15
        XCTAssertEqual(PowerComponent.watts(from: start, to: end, seconds: 1, cadence: 1),
                       [nil, 1, nil, nil, nil, nil])
    }

    func testPowerDestinationsAndJobs() throws {
        let onlyPower = [ChartJob(id: .power, seconds: 1)]
        XCTAssertEqual(ChartJob.plan(page: .power, settings: [:]), Set(onlyPower))
        XCTAssertEqual(ChartJob.plan(page: .power, settings: [:], foregroundSeconds: 5),
                       [ChartJob(id: .power, seconds: 5)])
        XCTAssertNil(MonitoringRefreshPolicy.sensorInterval(for: .power, active: true,
            advancedActive: false, advancedPending: false, trackpadAvailable: false))
        for page in [DashboardSection.performance, .temperature, .fans] {
            XCTAssertFalse(ChartID.power.visible(on: page))
        }
        XCTAssertEqual(MenuMetric.componentMetrics.compactMap(\.component), PowerComponent.allCases)
        let reading = MenuReading(componentPower: [3.25, 1.75, 0, nil, 2, 8])
        XCTAssertEqual(MenuMetric.componentMetrics.map { reading.title(for: $0, fans: nil) },
                       ["3.25 W", "1.75 W", "0.00 W", "—", "2.00 W", "8.00 W"])
        for item in MenuMetric.componentMetrics {
            XCTAssertEqual(item.section, .power)
            XCTAssertTrue(item.performanceMetrics.isEmpty)
            XCTAssertFalse(item.usesFanService)
            XCTAssertEqual(MenuReading().title(for: item, fans: nil), "—")
        }
    }

    @MainActor func testPinsPersistAndSkipUnrelatedProbes() async throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let monitor = MenuBarMonitor(settings: defaults)
        for item in MenuMetric.componentMetrics { monitor.selectOverviewMetric(item) }
        XCTAssertEqual(MenuBarMonitor(settings: defaults).statusMetrics, MenuMetric.componentMetrics)
        let sampler = MenuSampler(readBattery: {
            XCTFail("Unexpected battery read")
            return BatterySnapshot()
        }, readPower: {
            XCTFail("Unexpected SMC probe")
            return nil
        })
        let sample = await sampler.sample(metrics: Set(monitor.statusMetrics), expanded: false)
        XCTAssertEqual(sample.componentPower.count, 6)
        XCTAssertNil(sample.systemPower)
        XCTAssertNil(sample.battery)
        XCTAssertNil(sample.system)
        let cpu = await sampler.sample(.cpu, expanded: false)
        XCTAssertTrue(cpu.componentPower.isEmpty)
    }

    @MainActor func testSharedCountersMaintainIndependentSamplingIntervals() async {
        let reads = Mutex(0)
        let source = EnergyCounters {
            let step = reads.withLock { $0 += 1; return $0 }
            return ["CPU": step == 1 ? 10 : step == 2 ? 12 : 24]
        }
        let chart = ComponentPowerReader(counters: source)
        let menu = ComponentPowerReader(counters: source)
        let start = ContinuousClock.now
        _ = await chart.sample(cadence: 5, at: start)
        _ = await menu.sample(cadence: 1, at: start + .milliseconds(150))
        let first = await menu.sample(cadence: 1, at: start + .seconds(1))
        XCTAssertEqual(first[0], 2)
        let repeatRead = await menu.sample(cadence: 1, at: start + .milliseconds(1100))
        XCTAssertEqual(repeatRead, first)
        let slow = await chart.sample(cadence: 5, at: start + .seconds(5))
        XCTAssertEqual(slow[0], 2.8)
        let expired = await menu.sample(cadence: 1, at: start + .seconds(5))
        XCTAssertTrue(expired.allSatisfy { $0 == nil })
        XCTAssertEqual(reads.withLock { $0 }, 3)
    }

    @MainActor func testPeaksFollowRetentionMissingValuesAndClockChanges() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let series = TrendSeries(.power, defaults: defaults)
        let start = Date()
        XCTAssertNil(series.peak(at: 3))
        series.append([10, nil, 1, 8, .nan], at: start, cadence: 1)
        XCTAssertEqual(series.peak(at: 3), 8)
        XCTAssertNil(series.peak(at: 4))
        series.append([7, 0, nil, 2, 0], at: start.addingTimeInterval(35), cadence: 1)
        XCTAssertEqual(series.peak(at: 3), 8)
        XCTAssertEqual(series.peak(at: 4), 0)
        series.select(.halfMinute, at: start.addingTimeInterval(36))
        XCTAssertEqual(series.peak(at: 3), 2)
        series.append([3], at: start, cadence: 1)
        XCTAssertNil(series.peak(at: 3))
        XCTAssertEqual(series.peak(at: 0), 3)
        series.trim(at: start.addingTimeInterval(90))
        XCTAssertNil(series.peak(at: 0))
    }

    @MainActor func testRepeatedPeakLookupsAcrossOneHour() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let series = TrendSeries(.power, defaults: defaults)
        let start = Date()
        series.select(.hour, at: start)
        for n in 0..<3600 {
            let values: [Double?] = (0..<9).map { i in
                (i + n).isMultiple(of: 31) ? nil : Double((n * 17 + i) % 97) / 10
            }
            series.append(values, at: start.addingTimeInterval(Double(n)), cadence: 1)
        }
        let points = series.points
        let passes = ProcessInfo.processInfo.environment["MAC_UNSEEN_TEST_ENERGY"] == "1" ? 100 : 1
        var scanned = 0.0, cached = 0.0
        let scanTime = ContinuousClock().measure {
            for _ in 0..<passes {
                for part in PowerComponent.allCases {
                    scanned += points.lazy.compactMap { part.watts(at: $0) }.max() ?? 0
                }
            }
        }
        let cachedTime = ContinuousClock().measure {
            for _ in 0..<passes {
                for part in PowerComponent.allCases {
                    cached += series.peak(at: part.rawValue) ?? 0
                }
            }
        }
        XCTAssertEqual(scanned, cached)
        XCTAssertGreaterThan(cached, 0)
        print("Component peaks, \(passes) passes over \(points.count) samples: scan \(scanTime), cached \(cachedTime)")
    }

    @MainActor func testLivePowerChart() async throws {
        guard ProcessInfo.processInfo.environment["MAC_UNSEEN_TEST_ENERGY"] == "1" else {
            throw XCTSkip("Opt in on a Mac with CPU and GPU energy counters.")
        }
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let bundle = ProcessInfo.processInfo.environment["FORMA_BUNDLE"].flatMap(Bundle.init(path:))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        let store = SensorStore(defaults: defaults, sensorDirectory: directory, probeDirectory: bundle?.resourceURL)
        defer {
            store.stop()
            try? FileManager.default.removeItem(at: directory)
        }
        store.selectedSection = .battery
        try await Task.sleep(for: .seconds(3.4))
        let series = store.series(.power)
        let point = try XCTUnwrap(series.points.last)
        XCTAssertEqual(point.values.count, 9)
        guard point.values.count == 9 else { return }
        if bundle != nil { XCTAssertNotNil(point.values[0]) }
        print("Power in W (system, input, battery, CPU, GPU, ANE, DRAM, DCS, chip)", point.values)
        XCTAssertGreaterThan(try XCTUnwrap(point.values[PowerComponent.cpu.rawValue]), 0)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(point.values[PowerComponent.gpu.rawValue]), 0)
        store.selectedSection = .power
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertTrue(store.series(.power) === series)
        XCTAssertGreaterThan(try XCTUnwrap(series.points.last?.values[PowerComponent.cpu.rawValue]), 0)
        store.setWindowVisible(false)
        let count = series.points.count
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(series.points.count, count)
        store.setWindowVisible(true)
        try await Task.sleep(for: .seconds(2.2))
        XCTAssertGreaterThan(series.points.count, count + 1)
        guard series.points.count > count + 1 else { return }
        XCTAssertTrue(series.points[count].values.dropFirst(3).allSatisfy { $0 == nil })
        XCTAssertGreaterThan(try XCTUnwrap(series.points.last?.values[PowerComponent.cpu.rawValue]), 0)
    }
}
