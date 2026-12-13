import Combine
import XCTest
@testable import MacUnseen

final class BackgroundContinuityTests: XCTestCase {
    func testCadenceHandoffKeepsRealSamplesAndBreaksAfterSuspension() {
        let start = Date()
        for interval in ChartSetting.intervals {
            let end = start.addingTimeInterval(Double(interval) + 0.15)
            XCTAssertTrue(ChartContinuity.connects(start, end, from: 1, to: interval))
            XCTAssertTrue(ChartContinuity.connects(start, end, from: interval, to: 1))
            XCTAssertFalse(ChartContinuity.connects(start, end.addingTimeInterval(120), from: interval, to: 1))
            var pressure = MemoryPressureHistory()
            pressure.append(rawLevel: 1, at: start, cadence: interval)
            pressure.append(rawLevel: 2, at: end)
            XCTAssertFalse(pressure.samples.last!.startsNewSegment)
            pressure.append(rawLevel: 1, at: end.addingTimeInterval(30))
            XCTAssertTrue(pressure.samples.last!.startsNewSegment)
        }
    }

    func testPowerCanBeSampledWithoutChargerReading() throws {
        let sample = try XCTUnwrap(LivePowerSnapshot.decodeProbe(
            Data(#"{"systemPower":8.25,"batteryPower":-9.4}"#.utf8), at: Date()))
        XCTAssertEqual(ChartSensors.power(sample), [8.25, nil, 9.4])
        XCTAssertNil(sample.inputCurrent)
    }

    func testPartialSamplesUpdateOnlyTheirOwnLiveReadings() {
        var value = PerformanceReading(cpu: 51, diskRead: 24, diskWrite: 9)
        let now = Date()
        value.merge(PerformanceReading(memory: MemoryReading(used: 2048, swapIn: 4096), sampledAt: now), for: .memory)
        value.merge(PerformanceReading(networkReceive: 12, networkSend: 56, sampledAt: now), for: .network)
        XCTAssertEqual(value.cpu, 51)
        XCTAssertEqual(value.diskRead, 24)
        XCTAssertEqual(value.memory.used, 2048)
        XCTAssertEqual(value.memory.swapIn, 4096)
        XCTAssertEqual(value.networkSend, 56)
        XCTAssertEqual(value.sampledAt, now)
    }

    @MainActor func testSharedSourceKeepsIndependentDeadlines() {
        let stream = PerformanceStream()
        stream.configure(PerformancePlan(charts: [.memory: 5, .pressure: 2, .swap: 10]))
        let start = ContinuousClock.now
        let baseline = stream.received(PerformanceReading(), at: start)
        XCTAssertEqual(baseline, [.memory: 5, .pressure: 2])
        let value = PerformanceReading(memory: MemoryReading(swapIn: 1024, swapOut: 0))
        XCTAssertEqual(stream.received(value, at: start + .seconds(1)), [.swap: 10])
        XCTAssertEqual(stream.received(value, at: start + .seconds(2)), [.pressure: 2])
        XCTAssertEqual(stream.received(value, at: start + .seconds(4)), [.pressure: 2])
        XCTAssertEqual(stream.nextRead, start + .seconds(5))
        XCTAssertEqual(stream.received(value, at: start + .seconds(5)), [.memory: 5])
    }

    @MainActor func testLivePageSwitchHideResumeAndStop() async throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        let store = SensorStore(defaults: defaults, sensorDirectory: directory, probeDirectory: nil)
        defer {
            store.stop()
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: directory)
        }
        for chart in [ChartID.cpu, .gpu, .memory, .disk, .network, .swap, .pressure] {
            store.chartPreferences[chart] = ChartSetting(enabled: true, seconds: 1)
        }
        let cpu = store.series(.cpu)
        var updates = 0
        let subscription = cpu.objectWillChange.sink { updates += 1 }
        defer { subscription.cancel() }
        try await Task.sleep(for: .milliseconds(1350))
        XCTAssertNotNil(store.performance.cpu)
        let initial = cpu.points.count
        store.selectedSection = .performance
        store.selectedSection = .about
        store.setWindowVisible(false)
        try await Task.sleep(for: .milliseconds(2150))
        XCTAssertGreaterThanOrEqual(cpu.points.count, initial + 2)
        XCTAssertEqual(cpu.points.last?.values.first ?? nil, store.performance.cpu)
        XCTAssertEqual(store.series(.gpu).points.last?.values.first ?? nil, store.performance.gpus.first?.utilization)
        XCTAssertEqual(store.series(.memory).points.last?.values.first ?? nil, store.performance.memory.used)
        XCTAssertEqual(store.series(.disk).points.last?.values.first ?? nil, store.performance.diskRead)
        XCTAssertEqual(store.series(.network).points.last?.values.first ?? nil, store.performance.networkReceive)
        XCTAssertEqual(store.swapHistory.points.last?.read, store.performance.memory.swapIn)
        XCTAssertEqual(store.memoryPressureHistory.samples.last?.percent, store.performance.memory.pressurePercent)
        let hidden = cpu.points.count
        store.selectedSection = .overview
        store.setWindowVisible(true)
        XCTAssertNotNil(store.performance.cpu)
        try await Task.sleep(for: .milliseconds(1150))
        XCTAssertGreaterThan(cpu.points.count, hidden)
        XCTAssertTrue(cpu.points.allSatisfy { $0.values.first ?? nil != nil })
        XCTAssertGreaterThanOrEqual(updates, cpu.points.count)
        store.stop()
        let stopped = cpu.points.count
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(cpu.points.count, stopped)
    }
}
