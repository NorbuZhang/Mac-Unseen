// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class ChartSamplingTests: XCTestCase {
    @MainActor func testRemovedFanChartNoLongerSchedulesReads() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        for id in ChartID.allCases { defaults.set(false, forKey: "chart.\(id.rawValue).enabled") }
        defaults.set(true, forKey: "chart.fans.enabled")
        let settings = ChartPreferences(defaults: defaults).settings
        XCTAssertNil(ChartID(rawValue: "fans"))
        XCTAssertTrue(ChartJob.plan(page: .fans, settings: settings).isEmpty)
        XCTAssertTrue(ChartJob.plan(page: nil, settings: settings).isEmpty)
    }

    func testForegroundAndBackgroundPlans() {
        XCTAssertTrue(ChartJob.plan(page: nil, settings: [:]).isEmpty)
        XCTAssertTrue(ChartJob.plan(page: .performance, settings: [:]).isEmpty)
        XCTAssertTrue(ChartJob.plan(page: .storage, settings: [:]).isEmpty)
        for id in ChartID.allCases {
            let enabled = ChartSetting(enabled: true, seconds: 30)
            let jobs = ChartJob.plan(page: nil, settings: [id: enabled])
            XCTAssertEqual(jobs.count, 1)
            XCTAssertEqual(jobs.first?.seconds, 30)
            if id.temperatureGroup != nil {
                XCTAssertEqual(jobs.first?.temperatureIntervals, [id: 30])
            } else {
                XCTAssertEqual(jobs.first?.id, id)
            }
            XCTAssertEqual(ChartJob.plan(page: .about, settings: [id: enabled]), jobs)
        }
        let selected: [ChartID: ChartSetting] = [.gpuTemp: .init(enabled: true, seconds: 10),
                                                 .cpuTemp: .init(enabled: true, seconds: 2)]
        let jobs = ChartJob.plan(page: nil, settings: selected)
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(jobs.first?.temperatureIntervals, [.gpuTemp: 10, .cpuTemp: 2])
        XCTAssertEqual(ChartJob.plan(page: .temperature, settings: selected).first?.temperatureIntervals.count, 7)
        XCTAssertEqual(ChartJob.plan(page: .network, settings: [:]).first?.seconds, 1)
    }

    @MainActor func testSettingsAndIndependentWindows() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = ChartPreferences(defaults: defaults)
        XCTAssertEqual(ChartID.allCases.filter { prefs[$0].enabled }, [.cpu, .gpu, .memory])
        prefs[.cpu].enabled = true
        prefs[.cpu].seconds = 30
        prefs[.cpu].seconds = -4
        let restored = ChartPreferences(defaults: defaults)
        XCTAssertEqual(restored[.cpu], ChartSetting(enabled: true, seconds: 30))
        XCTAssertEqual(restored[.gpu], ChartSetting(enabled: true, seconds: 5))
        let history = TrendSeries(.network, defaults: defaults)
        let end = Date()
        history.select(.hour, at: end.addingTimeInterval(-600))
        for i in 0...600 {
            history.append([Double(i), nil], at: end.addingTimeInterval(Double(i - 600)), cadence: 1)
        }
        history.select(.minute, at: end)
        XCTAssertEqual(history.points.count, 60)
        history.select(.fiveMinutes, at: end)
        XCTAssertEqual(history.points.count, 60)
        XCTAssertEqual(TrendSeries(.network, defaults: defaults).window, .fiveMinutes)
        XCTAssertEqual(TrendSeries(.disk, defaults: defaults).window, .minute)
        history.append([.nan, 0], at: end.addingTimeInterval(400), cadence: 60)
        XCTAssertEqual(history.points.count, 1)
        XCTAssertEqual(history.points.last?.values, [nil, 0])
        history.append([42, 1], at: end.addingTimeInterval(399), cadence: 1)
        XCTAssertEqual(history.points.count, 1)
        XCTAssertEqual(history.points.first?.values, [42, 1])
    }

    @MainActor func testOverviewDefaultsRespectExplicitOffAndSavedInterval() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        defaults.set(false, forKey: "chart.cpu.enabled")
        defaults.set(10, forKey: "chart.gpu.seconds")
        let settings = ChartPreferences(defaults: defaults)
        XCTAssertFalse(settings[.cpu].enabled)
        XCTAssertEqual(settings[.gpu], ChartSetting(enabled: true, seconds: 10))
        XCTAssertTrue(settings[.memory].enabled)
        XCTAssertFalse(settings[.pressure].enabled)
        settings[.gpu].enabled = false
        settings.applyAll(seconds: 2, window: nil, limit: nil)
        let saved = ChartPreferences(defaults: defaults)
        XCTAssertEqual(ChartID.allCases.filter { saved[$0].enabled }, [.memory])
        XCTAssertEqual(ChartJob.plan(page: nil, settings: saved.settings), [ChartJob(id: .memory, seconds: 2)])
    }

    func testSlowRatesUseRealTimeAndRejectSleep() {
        let previous = ["en0": ByteCounters(input: 1000, output: 200)]
        let current = ["en0": ByteCounters(input: 7000, output: 12200)]
        for seconds in [10.0, 30.0, 60.0] {
            let gap = seconds * 1.5 + 1
            let rates = SampleDelta.rates(current: current, previous: previous, elapsed: seconds, maxGap: gap)
            XCTAssertEqual(rates.0, 6000 / seconds)
            XCTAssertEqual(rates.1, 12000 / seconds)
            XCTAssertNil(SampleDelta.rates(current: current, previous: previous, elapsed: 150, maxGap: gap).0)
            var reading = MemoryReading(swapCounters: SwapCounters(pagesIn: 61, pagesOut: 120, pageSize: 16384))
            reading.calculateSwapRates(since: SwapCounters(pagesIn: 1, pagesOut: 0, pageSize: 16384),
                                       elapsed: seconds, maxGap: gap)
            XCTAssertEqual(reading.swapIn, 60 * 16384 / seconds)
            XCTAssertEqual(reading.swapOut, 120 * 16384 / seconds)
            var pressure = MemoryPressureHistory()
            let first = Date()
            pressure.append(rawLevel: 1, at: first)
            pressure.append(rawLevel: 2, at: first.addingTimeInterval(seconds), cadence: Int(seconds))
            XCTAssertEqual(pressure.samples.last?.startsNewSegment, false)
        }
    }

    func testSensorValues() {
        let values = ChartSensors.temperaturePeaks([
            Metric(name: "CPU Core 1", value: "49.9"), Metric(name: "CPU Core 2", value: "53"),
            Metric(name: "GPU", value: "84"), Metric(name: "GPU", value: "nan"),
            Metric(name: "Memory", value: "37"), Metric(name: "SSD", value: "45"),
            Metric(name: "Battery", value: "24"), Metric(name: "Ambient", value: "28"),
            Metric(name: "SoC", value: "41.5"), Metric(name: "GPU", value: "900")
        ])
        XCTAssertEqual(values, ["cpu":53,"gpu":84,"memory":37,"storage":45,"power":24,"environment":28,"soc":41.5])
        XCTAssertEqual(ChartSensors.power(.init(inputPower: 0, batteryPower: -6, systemPower: 5)), [5,0,6])
        XCTAssertEqual(ChartSensors.power(nil), [nil,nil,nil])
    }

    @MainActor func testHiddenWindowSamplingAndStop() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let store = SensorStore(defaults: defaults, sensorDirectory: directory)
        defer {
            store.stop()
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        store.selectedSection = .about
        store.setWindowVisible(false)
        store.chartPreferences[.disk] = ChartSetting(enabled: true, seconds: 1)
        store.chartPreferences[.network] = ChartSetting(enabled: true, seconds: 10)
        store.chartPreferences[.pressure] = ChartSetting(enabled: true, seconds: 1)
        try await Task.sleep(for: .milliseconds(2320))
        XCTAssertGreaterThanOrEqual(store.series(.disk).points.count, 2)
        XCTAssertEqual(store.series(.network).points.count, 1)
        XCTAssertGreaterThanOrEqual(store.memoryPressureHistory.samples.count, 2)
        for id in [ChartID.cpu, .gpu, .memory] {
            XCTAssertFalse(store.series(id).points.isEmpty)
        }
        XCTAssertTrue(store.series(.power).points.isEmpty)
        XCTAssertTrue(store.swapHistory.points.isEmpty)
        store.chartPreferences[.disk].enabled = false
        store.setAppActive(false)
        let count = store.series(.disk).points.count
        let memoryCount = store.memoryPressureHistory.samples.count
        try await Task.sleep(for: .milliseconds(1250))
        XCTAssertEqual(store.series(.disk).points.count, count)
        XCTAssertGreaterThan(store.memoryPressureHistory.samples.count, memoryCount)
    }
}
