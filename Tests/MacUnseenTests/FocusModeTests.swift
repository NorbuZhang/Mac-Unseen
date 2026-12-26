// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class FocusModeTests: XCTestCase {
    func testAvailabilityMatchesStudioAndReactsToSensors() {
        let standard: Set<DashboardSection> = [.performance, .processes, .systemInfo, .battery, .network, .ports, .storage]
        for advanced in [true, false] {
            for trackpad in [true, false] {
                var expected = standard
                if advanced { expected.insert(.motion) }
                if trackpad { expected.insert(.trackpad) }
                XCTAssertEqual(Set(DashboardSection.allCases.filter {
                    $0.supportsFocus(advancedSensors: advanced, trackpad: trackpad)
                }), expected)
            }
        }
    }

    func testFocusGroupsFollowSavedOrderAndKeepDisconnectedSlots() throws {
        let disks = FocusChapter("drives", "物理磁盘", "internaldrive", value: "2")
        let swap = FocusChapter("swap", "Swap", "waveform")
        let cards = [
            PageCard(id: "disk.a", title: "Drive A", chapter: disks),
            PageCard(id: "swap", title: "Swap", chapter: swap),
            PageCard(id: "disk.b", title: "Drive B", chapter: disks),
            PageCard(id: "notes", title: "Notes", chapter: disks),
        ]
        let saved = try JSONEncoder().encode(["disk.b", "swap", "notes", "disk.a"])
        let full = PageCardOrder(saved: saved, cards: cards)
        XCTAssertEqual(full.chapters.map(\.id), ["drives", "swap"])
        XCTAssertEqual(full.cards(in: "drives").map(\.id), ["disk.b", "notes", "disk.a"])
        XCTAssertEqual(full.cards(in: "swap").map(\.id), ["swap"])
        XCTAssertEqual(full.cards(in: nil).map(\.id), ["disk.b", "swap", "notes", "disk.a"])
        let removed = PageCardOrder(saved: saved, cards: cards.filter { $0.id != "disk.b" })
        XCTAssertEqual(removed.chapters.map(\.id), ["swap", "drives"])
        XCTAssertEqual(removed.saving(removed.visible.map(\.id)), saved)
    }

    func testDisplayRangePreservesMissingValuesAndOriginalTimestamps() {
        let start = Date(timeIntervalSince1970: 2_000)
        var points: [TrendPoint] = []
        for i in 0..<20 {
            let date = start.addingTimeInterval(Double(i < 10 ? i : i + 10))
            let input: Double = i == 0 ? 99 : Double(i)
            let output: Double? = i == 8 ? nil : Double(20 - i)
            points.append(TrendPoint(date: date, values: [input, output], cadence: 1))
        }
        let trace = FocusTrace(points: points, count: 15, chart: .disk, index: 1)
        XCTAssertEqual(trace.points.count, 15)
        XCTAssertEqual(trace.peak, 15)
        XCTAssertNil(trace.points[3].values[1])
        XCTAssertEqual(trace.time.start, start.addingTimeInterval(5))
        XCTAssertEqual(trace.time.end, start.addingTimeInterval(29))
        XCTAssertNil(trace.time.nearest(in: trace.points, at: 0.5))
        XCTAssertEqual(FocusTrace(points: points, count: 15, chart: .cpu).upper, 20)
        XCTAssertEqual(FocusTrace(points: points, count: 60, chart: .cpu).peak, 99)
        XCTAssertNil(FocusTrace(points: points, count: 60, chart: .gpu, index: 2).peak)
        XCTAssertNil(FocusTrace(points: [], count: 15, chart: .gpu).peak)
    }

    @MainActor func testCoreOrderKeepsIdentityAndRanksMissingValuesLast() {
        let cores: [Double?] = [nil, 0, 55.5, 88, 55.5]
        XCTAssertEqual(FocusCores.order(cores, ranked: true), [3, 2, 4, 1, 0])
        XCTAssertEqual(FocusCores.order(cores, ranked: false), [0, 1, 2, 3, 4])
        XCTAssertEqual(FocusCores.order([], ranked: true), [])
    }
}
