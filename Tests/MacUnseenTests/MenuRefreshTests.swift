// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class MenuRefreshTests: XCTestCase {
    @MainActor func testClosedMenuCombinesPinsAndKeepsPowerOnBattery() async {
        for connected in [true, false] {
            let sampler = MenuSampler(readBattery: {
                BatterySnapshot(percentage: 67, externalConnected: connected)
            }, readPower: {
                LivePowerSnapshot(inputPower: 65.1, systemPower: 12.3, timestamp: Date())
            })
            let sample = await sampler.sample(metrics: [.power, .systemPower, .battery, .memory], expanded: false)
            XCTAssertEqual(sample.title(for: .systemPower, fans: nil), "12.3 W")
            XCTAssertEqual(sample.title(for: .power, fans: nil), connected ? "65.1 W" : "—")
            XCTAssertEqual(sample.title(for: .battery, fans: nil), "67%")
            XCTAssertGreaterThan(sample.performance.memory.total, 0)
            XCTAssertNil(sample.system)
            XCTAssertNil(sample.lidAngle)
        }
    }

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
        let bundle = ProcessInfo.processInfo.environment["FORMA_BUNDLE"].flatMap { Bundle(path: $0) } ?? .main
        let probe = bundle.url(forResource: "LivePowerProbe", withExtension: nil)
        for metric in MenuMetric.allCases {
            let sampler = MenuSampler(readPower: { LivePowerSnapshot.probe(at: probe) })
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

    @MainActor func testSystemPowerPinWorksOnBatteryAndIgnoresChargerWatts() async {
        let sampler = MenuSampler(readBattery: {
            XCTFail("The closed power pin should not enumerate the battery")
            return BatterySnapshot()
        }, readPower: {
            LivePowerSnapshot(batteryPower: -10.5, systemPower: 9.14, timestamp: Date())
        })
        let live = await sampler.sample(.systemPower, expanded: false,
            helperPower: LivePowerSnapshot(inputPower: 80, systemPower: -12.36, timestamp: Date()))
        XCTAssertNil(live.probePower)
        XCTAssertEqual(live.title(for: .systemPower, fans: nil), "12.4 W")
        let expired = await sampler.sample(.systemPower, expanded: false,
            helperPower: LivePowerSnapshot(systemPower: 90, timestamp: Date().addingTimeInterval(-5)))
        XCTAssertEqual(expired.title(for: .systemPower, fans: nil), "9.1 W")
        let zero = await sampler.sample(.systemPower, expanded: false,
            helperPower: LivePowerSnapshot(systemPower: 0, timestamp: Date()))
        XCTAssertEqual(zero.title(for: .systemPower, fans: nil), "0.0 W")
    }

    @MainActor func testMenuPowerChannelsCanComeFromDifferentSources() async {
        let sampler = MenuSampler(readBattery: { BatterySnapshot(externalConnected: true) },
            readPower: { LivePowerSnapshot(inputPower: 55.8, systemPower: 22.9, timestamp: Date()) })
        let overview = await sampler.sample(.overview, expanded: true,
            helperPower: LivePowerSnapshot(inputPower: 62.3, timestamp: Date()))
        XCTAssertEqual(overview.title(for: .systemPower, fans: nil), "22.9 W")
        XCTAssertEqual(overview.title(for: .power, fans: nil), "62.3 W")
        let panel = await sampler.sample(.systemPower, expanded: true,
            helperPower: LivePowerSnapshot(systemPower: 18.4, timestamp: Date()))
        XCTAssertEqual(panel.title(for: .systemPower, fans: nil), "18.4 W")
        XCTAssertEqual(panel.title(for: .power, fans: nil), "55.8 W")
        let unplugged = MenuSampler(readBattery: { BatterySnapshot(externalConnected: false) },
            readPower: { LivePowerSnapshot(inputPower: 0, systemPower: 6.2, timestamp: Date()) })
        let battery = await unplugged.sample(.battery, expanded: true)
        XCTAssertEqual(battery.title(for: .systemPower, fans: nil), "6.2 W")
        XCTAssertEqual(battery.title(for: .power, fans: nil), "—")
    }

    @MainActor func testMissingSystemPowerNeverUsesInputOrBatteryPower() async {
        let sampler = MenuSampler(readPower: {
            LivePowerSnapshot(inputPower: 70, batteryPower: 20, timestamp: Date())
        })
        for watts in [nil, Double.nan, .infinity, 1001] {
            let sample = await sampler.sample(.systemPower, expanded: false,
                helperPower: LivePowerSnapshot(systemPower: watts, timestamp: Date()))
            XCTAssertEqual(sample.title(for: .systemPower, fans: nil), "—")
        }
        let stale = MenuSampler(readPower: {
            LivePowerSnapshot(systemPower: 28, timestamp: Date().addingTimeInterval(-8))
        })
        let sample = await stale.sample(.systemPower, expanded: false)
        XCTAssertEqual(sample.title(for: .systemPower, fans: nil), "—")
    }

    func testUptimeIncludesMinutes() {
        XCTAssertEqual(MenuReading.uptimeLabel(3660), "1:01")
        XCTAssertEqual(MenuReading.uptimeLabel(86460), "1d 0:01")
    }
}
