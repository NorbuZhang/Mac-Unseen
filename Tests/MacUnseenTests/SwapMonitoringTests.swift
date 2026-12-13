import XCTest
import SystemMonitorBridge
@testable import MacUnseen

final class SwapMonitoringTests: XCTestCase {
    func testLedgerBytesStayIndependentOfDiskAndPageIns() {
        func sample(_ bytes: UInt64?) -> ProcessCounters {
            var item = MUProcessSample()
            item.has_swapins = bytes == nil ? 0 : 1
            item.swapin_bytes = bytes ?? 0
            return ProcessCounters(sample: item)
        }
        let old = sample(16384)
        let new = sample(65536)
        let current = new.activity(since: old, elapsed: 1.5)
        XCTAssertEqual(current.swapIn, 32768)
        XCTAssertEqual(current.totalSwapIn, 65536)
        XCTAssertNil(current.diskRead)
        XCTAssertNil(current.pageIns)
        XCTAssertEqual(new.activity(since: new, elapsed: 2).swapIn, 0)
        XCTAssertNil(sample(nil).activity(since: new, elapsed: 2).totalSwapIn)
        XCTAssertNil(new.activity(since: sample(nil), elapsed: 2).swapIn)
        XCTAssertNil(old.activity(since: new, elapsed: 2).swapIn)
        XCTAssertNil(new.activity(since: old, elapsed: 11).swapIn)
        XCTAssertNil(new.activity(since: nil, elapsed: 2).swapIn)
    }

    func testSoftwareSwapColumnsSortAndRetainPartialCoverage() {
        func process(_ pid: Int32, _ owner: String, _ value: Double?) -> ProcessReading {
            ProcessReading(id: ProcessIdentity(pid: pid, startSeconds: 3, startMicroseconds: 0),
                name: owner, uid: 501, cpu: nil, memory: nil, usesFootprint: true, executablePath: owner,
                activity: ProcessActivity(swapIn: value, totalSwapIn: value.map { $0 * 10 }))
        }
        let rows = [process(1,"/a",12), process(2,"/a",10), process(3,"/b",18),
                    process(4,"/b",nil), process(5,"/c",nil)]
        let groups = ApplicationProcessGroup.group(rows)
        for column in [ProcessSortColumn.swapIn, .totalSwapIn] {
            let sort = ProcessSort(column: column)
            let sorted = groups.sorted(by: sort.precedes)
            XCTAssertEqual(sorted.map(\.name), ["/a","/b","/c"])
            XCTAssertEqual(sorted[0].value(for: column), column == .swapIn ? 22 : 220)
            XCTAssertFalse(sorted[0].isPartial(column))
            XCTAssertTrue(sorted[1].isPartial(column))
            XCTAssertNil(sorted[2].value(for: column))
            XCTAssertEqual(rows.sorted(by: sort.precedes).first?.id.pid, 3)
        }
        XCTAssertEqual(ProcessMode.swap.columns.first, .swapIn)
    }

    func testBootTotalsAndWriteShare() {
        let totals = SwapCounters(pagesIn: 3, pagesOut: 4, pageSize: 16384)
        XCTAssertEqual(totals.bytesIn, 49152)
        XCTAssertEqual(totals.bytesOut, 65536)
        XCTAssertEqual(totals.writeShare(diskBytes: 262144), 25)
        XCTAssertNil(totals.writeShare(diskBytes: nil))
        XCTAssertNil(totals.writeShare(diskBytes: 0))
        XCTAssertNil(totals.writeShare(diskBytes: 1024))
        XCTAssertEqual(SwapCounters(pagesIn: 1, pagesOut: 0, pageSize: 4096).writeShare(diskBytes: 50), 0)
    }

    func testEachWindowBoundsStoredSamplesAtOneAndTwoSecondCadences() {
        let start = Date(timeIntervalSince1970: 100)
        for window in SwapWindow.allCases {
            for interval in [1, 2] {
                var history = SwapHistory(window: window)
                for second in stride(from: 0, through: 4000, by: interval) {
                    history.append(MemoryReading(swapIn: Double(second), swapOut: 0),
                                   at: start.addingTimeInterval(Double(second)))
                }
                XCTAssertEqual(history.points.count, window.rawValue / interval)
                XCTAssertEqual(history.points.last?.read, 4000)
                XCTAssertEqual(history.points.first?.read, Double(4000 - window.rawValue + interval))
            }
        }
    }

    func testShorteningDiscardsOlderPointsImmediatelyAndExpandingDoesNotRestoreThem() {
        let end = Date(timeIntervalSince1970: 5000)
        var history = SwapHistory(window: .hour)
        for i in 0...3599 {
            history.append(MemoryReading(swapIn: Double(i)), at: end.addingTimeInterval(Double(i - 3599)))
        }
        XCTAssertEqual(history.points.count, 3600)
        history.select(.minute, at: end)
        XCTAssertEqual(history.points.count, 60)
        XCTAssertEqual(history.points.first?.read, 3540)
        XCTAssertLessThan(history.points.capacity, 200)
        history.select(.hour, at: end)
        XCTAssertEqual(history.points.count, 60)
        history.append(MemoryReading(swapIn: 3600), at: end.addingTimeInterval(1))
        XCTAssertEqual(history.points.count, 61)
        XCTAssertEqual(history.points.first?.read, 3540)
        history.select(.halfMinute, at: end.addingTimeInterval(1))
        XCTAssertEqual(history.points.count, 30)
    }

    func testTimeScaleUsesWallTimeAcrossGapsAndClockChanges() {
        let start = Date(timeIntervalSince1970: 100)
        var history = SwapHistory()
        XCTAssertEqual(history.window, .minute)
        for seconds in [0.0, 1.5, 2, 42.5, 61.5] {
            history.append(MemoryReading(swapIn: seconds), at: start.addingTimeInterval(seconds))
        }
        XCTAssertEqual(history.points.map(\.read), [2, 42.5, 61.5])
        history.append(MemoryReading(), at: start.addingTimeInterval(61.5))
        XCTAssertEqual(history.points.count, 3)
        history.select(.fiveMinutes, at: start.addingTimeInterval(108))
        XCTAssertEqual(history.points.map(\.read), [61.5])
        history.append(MemoryReading(), at: start.addingTimeInterval(110))
        XCTAssertNil(history.points.last?.read)
        history.trim(at: start.addingTimeInterval(410))
        XCTAssertTrue(history.points.isEmpty)
        history.append(MemoryReading(), at: start.addingTimeInterval(500))
        history.append(MemoryReading(), at: start)
        XCTAssertEqual(history.points.count, 1)
        XCTAssertEqual(history.points.first?.date, start)
    }

    func testPreviouslySelectedRangeAppliesBeforeStorageViewOpens() throws {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        XCTAssertEqual(SwapWindow.saved(in: defaults), .minute)
        defaults.set(999, forKey: "swapChartWindowSeconds")
        XCTAssertEqual(SwapWindow.saved(in: defaults), .minute)
        defaults.set(30, forKey: "swapChartWindowSeconds")
        XCTAssertEqual(SwapWindow.saved(in: defaults), .halfMinute)
        SwapWindow.quarterHour.save(in: defaults)
        let restored = SwapHistory(window: .saved(in: defaults))
        XCTAssertEqual(restored.window, .quarterHour)
        XCTAssertTrue(restored.points.isEmpty)
    }

    @MainActor func testLiveSwapMonitoring() async throws {
        XCTAssertEqual(MonitoringRefreshPolicy.interval(for: .storage, active: true), 1)
        XCTAssertNil(MonitoringRefreshPolicy.interval(for: .storage, active: false))
        let reader = PerformanceReader()
        let first = await reader.sampleProcesses()
        let own = try XCTUnwrap(first.rows.first { $0.id.pid == getpid() })
        XCTAssertNotNil(own.activity.totalSwapIn)
        XCTAssertNil(own.activity.swapIn)
        let initial = await reader.sample(including: [.memory, .disk])
        XCTAssertNil(initial.memory.swapIn)
        try await Task.sleep(for: .milliseconds(120))
        let next = await reader.sampleProcesses()
        let result = try XCTUnwrap(next.rows.first { $0.id == own.id })
        XCTAssertNotNil(result.activity.swapIn)
        let storage = await reader.sample(including: [.memory, .disk])
        let totals = try XCTUnwrap(storage.memory.swapCounters)
        XCTAssertNotNil(storage.memory.swapOut)
        XCTAssertNotNil(storage.memory.swapIn)
        let disk = try XCTUnwrap(storage.diskWrittenSinceBoot)
        XCTAssertGreaterThan(disk, 0)
        print("Swap coverage", next.rows.filter { $0.activity.totalSwapIn != nil }.count, "/", next.rows.count,
              "nonzero", next.rows.filter { ($0.activity.totalSwapIn ?? 0) > 0 }.count,
              "system read", totals.bytesIn, "written", totals.bytesOut, "disk written", disk)
    }
}
