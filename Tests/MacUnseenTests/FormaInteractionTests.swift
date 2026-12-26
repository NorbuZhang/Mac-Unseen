// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class FormaInteractionTests: XCTestCase {
    func testDiskReadingsRespectAvailableCapacity() {
        XCTAssertNil(SystemReader.diskUsage(total: 100, important: nil, available: nil))
        XCTAssertEqual(SystemReader.diskUsage(total: 100, important: 0, available: 65), 35)
        XCTAssertEqual(SystemReader.diskUsage(total: 100, important: 70, available: 65), 30)
        XCTAssertEqual(SystemReader.diskUsage(total: 100, important: 201, available: 60), 40)
        XCTAssertEqual(SystemReader.diskUsage(total: 100, important: 0, available: 0), 100)
    }

    func testBackForwardAndNewBranch() {
        var history = VisitHistory()
        history.record(.overview)
        XCTAssertNil(history.move(-1))
        history.record(.battery)
        history.record(.battery)
        history.record(.storage)
        XCTAssertEqual(history.move(-1), .battery)
        XCTAssertEqual(history.move(1), .storage)
        XCTAssertEqual(history.move(-1), .battery)
        history.record(.trackpad)
        XCTAssertFalse(history.canMove(1))
        XCTAssertEqual(history.move(-1), .battery)
        XCTAssertEqual(history.move(-1), .overview)
        XCTAssertFalse(history.canMove(-1))
    }

    func testCrosshairUsesClosestSampleWithoutBridgingGaps() {
        let start = Date(timeIntervalSince1970: 0)
        let points = [0.0, 1.0, 8.0, 10.0].map {
            TrendPoint(date: start.addingTimeInterval($0), values: [$0], cadence: 1)
        }
        let scale = PlotTime(points: points, seconds: 10)
        XCTAssertEqual(scale.start, start)
        XCTAssertNil(scale.nearest(in: [TrendPoint](), at: 0))
        XCTAssertNil(scale.nearest(in: points, at: 0.5))
        XCTAssertEqual(scale.nearest(in: points, at: 0.094)?.date, points[1].date)
        XCTAssertEqual(scale.nearest(in: points, at: 1)?.date, points.last?.date)
        XCTAssertEqual(scale.nearest(in: points, at: 0)?.date, start)
        XCTAssertEqual(scale.nearest(in: points, at: 0.82)?.date, points[2].date)
    }

    func testRightEdgeAndHoverAgreeAcrossAllTimeWindows() {
        let end = Date(timeIntervalSince1970: 5000)
        let previous = end.addingTimeInterval(-7)
        let swap = [previous, end].map { SwapPoint(date: $0, read: 10, write: 20) }
        let pressure = [previous, end].map { MemoryPressureSample(date: $0, level: .normal, percent: 20) }
        let trend = [previous, end].map { TrendPoint(date: $0, values: [20], cadence: 1) }
        for window in SwapWindow.allCases {
            let seconds = Double(window.rawValue)
            let fraction = 1 - 7 / seconds
            let times = [
                PlotTime(end: end, seconds: seconds),
                PlotTime(points: swap, seconds: seconds),
                PlotTime(points: pressure, seconds: seconds),
                PlotTime(points: trend, seconds: seconds)
            ]
            for time in times {
                XCTAssertEqual(time.fraction(for: end), 1)
                XCTAssertEqual(time.fraction(for: previous), fraction, accuracy: 1e-9)
                XCTAssertEqual(time.date(at: 0), time.start)
                XCTAssertEqual(time.date(at: 1), end)
                XCTAssertEqual(time.nearest(in: swap, at: fraction)?.date, previous)
                XCTAssertEqual(time.nearest(in: pressure, at: 1)?.date, end)
                XCTAssertNil(time.nearest(in: swap, at: 1 - 4 / seconds))
                XCTAssertNil(time.nearest(in: trend, at: 0))
            }
        }
    }

    func testFocusAndSidebarShiftOldReadingsLeftWhileFilling() {
        let start = Date(timeIntervalSince1970: 4000)
        for count in [15, 30, 60] {
            for cadence in [0, 1, 5] {
                let step = cadence == 0 ? 0.1 : Double(cadence)
                let chart: ChartID = cadence == 0 ? .trackpad : .cpu
                let samples = (0...count).map {
                    TrendPoint(date: start.addingTimeInterval(Double($0) * step), values: [Double($0)], cadence: cadence)
                }
                for size in [1, 2, 3, count, count + 1] {
                    let trace = FocusTrace(points: Array(samples.prefix(size)), count: count, chart: chart)
                    XCTAssertEqual(trace.time.fraction(for: samples[size - 1].date), 1)
                    XCTAssertEqual(trace.time.duration, Double(count - 1) * step, accuracy: 1e-6)
                    if size > 1 {
                        let previous = trace.time.fraction(for: samples[size - 2].date)
                        XCTAssertEqual(previous, 1 - 1 / Double(count - 1), accuracy: 1e-6)
                        XCTAssertEqual(trace.time.nearest(in: trace.points, at: previous)?.date, samples[size - 2].date)
                    }
                    if size < count { XCTAssertNil(trace.time.nearest(in: trace.points, at: 0)) }
                }
            }
        }
    }
}
