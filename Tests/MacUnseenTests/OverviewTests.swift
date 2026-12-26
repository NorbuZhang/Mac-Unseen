// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class OverviewTests: XCTestCase {
    func testCardOrderSurvivesRelaunchAndReflowsAcrossGroups() {
        let original = OverviewTile.allCases
        XCTAssertEqual(OverviewTile.rows(original), [[.cpu, .gpu, .memory], [.transfer], [.storage], [.power]])
        let legacy = OverviewTile.order("storage,sensors,memory,transfer,gpu,power,cpu")
        XCTAssertEqual(legacy, [.storage, .memory, .transfer, .gpu, .power, .cpu])
        XCTAssertEqual(OverviewTile.rows(legacy), [[.storage], [.memory, .gpu, .cpu], [.transfer], [.power]])
        let reordered = OverviewTile.moving(.power, to: .gpu, in: original)
        XCTAssertEqual(reordered[1], .power)
        let serialized = reordered.map(\.rawValue).joined(separator: ",")
        XCTAssertEqual(OverviewTile.order(serialized), reordered)
        XCTAssertEqual(OverviewTile.order("memory,invalid,memory,storage").prefix(2), [.memory,.storage])
        for first in original {
            for last in original {
                let order = OverviewTile.moving(first, to: last, in: original)
                XCTAssertEqual(Set(order), Set(original))
                XCTAssertEqual(order.firstIndex(of: first), original.firstIndex(of: last))
                let rows = OverviewTile.rows(order, previous: original)
                XCTAssertEqual(rows.map(\.count).sorted(), [1, 1, 1, 3])
                XCTAssertEqual(Set(rows.flatMap { $0 }), Set(original))
                XCTAssertEqual(Set(rows.first(where: { $0.count == 3 }) ?? []), [.cpu, .gpu, .memory])
                XCTAssertEqual(OverviewTile.rows(OverviewTile.order(rows.flatMap { $0 }.map(\.rawValue).joined(separator: ","))), rows)
            }
        }
    }

    func testOverviewColumnReorderAndCrossingTheRowBoundary() {
        let original = OverviewTile.allCases
        let swapped = OverviewTile.moving(.gpu, to: .cpu, in: original)
        XCTAssertEqual(OverviewTile.rows(swapped, previous: original).first, [.gpu, .cpu, .memory])
        let down = OverviewTile.moving(.memory, to: .transfer, in: swapped)
        let moved = OverviewTile.rows(down, previous: swapped)
        XCTAssertEqual(moved, [[.transfer], [.gpu, .cpu, .memory], [.storage], [.power]])
        let previous = moved.flatMap { $0 }
        let back = OverviewTile.moving(.transfer, to: .gpu, in: previous)
        XCTAssertEqual(OverviewTile.rows(back, previous: previous).flatMap { $0 }, swapped)
        let wholeRow = OverviewTile.moving(.cpu, to: .power, in: swapped)
        XCTAssertEqual(OverviewTile.rows(wholeRow, previous: swapped), [[.transfer], [.storage], [.power], [.gpu, .cpu, .memory]])
    }

    @MainActor func testUniformSettingsKeepTogglesAndTrimAllBuffers() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        let store = SensorStore(defaults: defaults, sensorDirectory: directory)
        defer {
            store.stop()
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: directory)
        }
        store.setWindowVisible(false)
        let prefs = store.chartPreferences
        prefs[.network].enabled = true
        prefs.applyAll(seconds: 5, window: .fiveMinutes, limit: 300)
        let end = Date()
        for id in ChartID.allCases {
            XCTAssertEqual(prefs[id].enabled, [ChartID.cpu, .gpu, .memory, .network].contains(id))
            XCTAssertEqual(prefs[id].seconds, 5)
            let series = store.series(id)
            for i in 0..<140 {
                series.append([Double(i)], at: end.addingTimeInterval(Double(i-139)), cadence: 1)
            }
            XCTAssertEqual(series.window, .fiveMinutes)
            XCTAssertEqual(series.points.count, 140)
        }
        for i in 0..<140 {
            store.memoryPressureHistory.append(rawLevel: 1, at: end.addingTimeInterval(Double(i-139)))
        }
        prefs.applyAll(seconds: nil, window: .minute, limit: 30)
        for id in ChartID.allCases {
            XCTAssertEqual(store.series(id).points.count, 30)
            XCTAssertEqual(store.series(id).points.first?.values, [110])
        }
        XCTAssertEqual(store.memoryPressureHistory.samples.count, 30)
        XCTAssertEqual(store.swapHistory.pointLimit, 30)
        XCTAssertEqual(store.swapHistory.window, .minute)
        XCTAssertEqual(SwapWindow.saved(in: defaults), .minute)
        store.series(.gpu).select(.quarterHour)
        prefs[.memory].seconds = 2
        prefs.applyAll(seconds: nil, window: nil, limit: 0)
        let saved = ChartPreferences(defaults: defaults)
        XCTAssertEqual(saved[.memory].seconds, 2)
        XCTAssertEqual(saved.foregroundSeconds, 5)
        XCTAssertEqual(saved.pointLimit, 0)
        XCTAssertEqual(TrendSeries(.gpu, defaults: defaults).window, .quarterHour)
        XCTAssertEqual(TrendSeries(.cpu, defaults: defaults).window, .minute)
        XCTAssertEqual(store.series(.cpu).points.count, 30)
        XCTAssertEqual(saved[.network].enabled, true)
        XCTAssertEqual(saved[.swap].enabled, false)
    }

    @MainActor func testTimeAndPointLimitsAndFastSensors() {
        let now = Date()
        var swap = SwapHistory(window: .hour)
        var pressure = MemoryPressureHistory()
        pressure.configure(window: .hour, pointLimit: 0, at: now)
        for i in 0..<150 {
            let date = now.addingTimeInterval(Double(i - 149))
            swap.append(MemoryReading(swapIn: Double(i)), at: date)
            pressure.append(rawLevel: 1, at: date)
        }
        swap.setLimit(60, at: now)
        XCTAssertEqual(swap.points.count, 60)
        swap.select(.halfMinute, at: now)
        XCTAssertEqual(swap.points.count, 30)
        pressure.configure(window: .halfMinute, pointLimit: 60, at: now)
        XCTAssertEqual(pressure.samples.count, 30)
        XCTAssertEqual(ChartJob.plan(page: .overview, settings: [:], foregroundSeconds: 10), [ChartJob(id: .power, seconds: 10)])
        XCTAssertEqual(ChartJob.plan(page: .temperature, settings: [:], foregroundSeconds: 5).first?.temperatureIntervals[.memoryTemp], 5)
    }

    @MainActor func testOverviewSamplesWithSeparateLiveAndHistoryCadence() async throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key)
        let store = SensorStore(defaults: defaults, sensorDirectory: directory)
        defer {
            store.stop()
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: directory)
        }
        store.chartPreferences.applyAll(seconds: 2, window: .minute, limit: 120)
        try await Task.sleep(for: .milliseconds(2650))
        let samples = store.series(.memory).points
        XCTAssertEqual(samples.count, 2)
        XCTAssertNotNil(samples.last?.values.first ?? nil)
        XCTAssertNotNil(store.series(.cpu).points.last?.values.first ?? nil)
        XCTAssertFalse(store.series(.gpu).points.isEmpty)
        XCTAssertTrue(store.memoryPressureHistory.samples.isEmpty)
        XCTAssertGreaterThan(try XCTUnwrap(samples.last?.date.timeIntervalSince(samples[0].date)), 1.9)
        store.setAppActive(false)
        XCTAssertTrue(store.series(.network).points.isEmpty)
    }
}
