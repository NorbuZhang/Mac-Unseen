import XCTest
@testable import MacUnseen

final class MenuRefreshTests: XCTestCase {
    func testFreshProbeSupersedesSlowTelemetryAndExpires() throws {
        let now = Date()
        let data = Data(#"{"inputPower":-95.79,"inputVoltage":28.0}"#.utf8)
        let fresh = try XCTUnwrap(LivePowerSnapshot.decodeProbe(data, at: now))
        var battery = BatterySnapshot(externalConnected: true, liveInputPower: 4.3)
        battery.mergeInput(fresh, at: now)
        XCTAssertEqual(battery.liveInputPower, 95.79)
        XCTAssertEqual(battery.liveInputVoltage, 28)
        XCTAssertEqual(try XCTUnwrap(battery.liveInputCurrent), 95.79 / 28, accuracy: 0.0001)
        XCTAssertEqual(MenuReading(battery: battery).title(for: .power, fans: nil), "95.8 W")
        battery.liveInputPower = 7
        battery.mergeInput(fresh, at: now.addingTimeInterval(3))
        XCTAssertEqual(battery.liveInputPower, 7)
        battery.mergeInput(LivePowerSnapshot(inputPower: 0, timestamp: now), at: now)
        XCTAssertEqual(battery.liveInputPower, 0)
        battery.externalConnected = false
        battery.mergeInput(fresh, at: now)
        XCTAssertNil(battery.liveInputPower)
        XCTAssertNil(battery.liveInputCurrent)
        XCTAssertNil(battery.liveInputVoltage)
        XCTAssertNil(LivePowerSnapshot.decodeProbe(Data("{}".utf8), at: now))
    }

    @MainActor func testSamplingEveryPinnedMetricAndOverviewTwice() async throws {
        for metric in MenuMetric.allCases {
            let sampler = MenuSampler()
            let a = await sampler.sample(metric, expanded: metric == .overview)
            try await Task.sleep(for: .milliseconds(60))
            let b = await sampler.sample(metric, expanded: metric == .overview)
            XCTAssertGreaterThan(try XCTUnwrap(b.sampledAt), try XCTUnwrap(a.sampledAt))
            XCTAssertGreaterThan(try XCTUnwrap(b.uptime), try XCTUnwrap(a.uptime))
            if metric.performanceMetrics.contains(.cpu) { XCTAssertNotNil(b.performance.cpu) }
            if metric.performanceMetrics.contains(.memory) { XCTAssertGreaterThan(b.performance.memory.total, 0) }
            if metric == .power || metric == .battery || metric == .overview { XCTAssertNotNil(b.battery) }
            print("Menu check",metric.rawValue,a.title(for: metric, fans:nil),"->",b.title(for: metric, fans:nil))
        }
    }

    @MainActor func testPinnedPowerFollowsHelperAndFallsBackWhilePanelIsClosed() async {
        let sampler = MenuSampler(readBattery: {
            BatterySnapshot(externalConnected: true, liveInputPower: 4.3)
        }, readPower: { LivePowerSnapshot(inputPower: 81.2, timestamp: Date()) })
        let first = await sampler.sample(.overview, expanded: true,
            helperPower: LivePowerSnapshot(inputPower: 95.79, timestamp: Date()))
        XCTAssertEqual(first.title(for: .power, fans: nil), "95.8 W")
        let second = await sampler.sample(.power, expanded: false,
            helperPower: LivePowerSnapshot(inputPower: 63.25, timestamp: Date()))
        XCTAssertEqual(second.battery?.liveInputPower, 63.25)
        let expired = await sampler.sample(.power, expanded: false,
            helperPower: LivePowerSnapshot(inputPower: 95.79, timestamp: Date().addingTimeInterval(-5)))
        XCTAssertEqual(expired.title(for: .power, fans: nil), "81.2 W")
        let fallback = MenuSampler(readBattery: { BatterySnapshot(externalConnected: true, liveInputPower: 4.3) },
                                  readPower: { nil })
        let last = await fallback.sample(.power, expanded: false)
        XCTAssertEqual(last.title(for: .power, fans: nil), "4.3 W")
    }

    func testUptimeIncludesMinutes() {
        XCTAssertEqual(MenuReading.uptimeLabel(3660), "1:01")
        XCTAssertEqual(MenuReading.uptimeLabel(86460), "1d 0:01")
    }
}
