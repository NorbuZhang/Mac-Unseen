// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
import SystemMonitorBridge
@testable import MacUnseen

final class ProcessActivityTests: XCTestCase {
    private func counters(_ read: UInt64, _ write: UInt64, _ footprint: UInt64, _ ins: UInt64) -> ProcessCounters {
        var sample = MUProcessSample()
        sample.has_usage = 1
        sample.has_io = 1
        sample.has_footprint = 1
        sample.has_virtual = 1
        sample.disk_read_bytes = read
        sample.disk_write_bytes = write
        sample.footprint_bytes = footprint
        sample.virtual_bytes = 1 << 40
        sample.pageins = ins
        return ProcessCounters(sample: sample)
    }

    func testCPUTimeAndThreadsUseNativeSnapshotIncludingInitialZero() {
        var sample = MUProcessSample()
        sample.cpu_nanoseconds = 7_625_000_000
        sample.threads = 17
        let denied = ProcessCounters(sample: sample).activity(since: nil, elapsed: 0)
        XCTAssertNil(denied.cpuSeconds)
        XCTAssertNil(denied.threads)

        sample.has_usage = 1
        let usage = ProcessCounters(sample: sample).activity(since: nil, elapsed: 0)
        XCTAssertEqual(usage.cpuSeconds, 7.625)
        XCTAssertNil(usage.threads)

        sample.has_virtual = 1
        let current = ProcessCounters(sample: sample)
        XCTAssertEqual(current.activity(since: nil, elapsed: 0).threads, 17)
        sample.cpu_nanoseconds = 0
        sample.threads = 0
        let reset = ProcessCounters(sample: sample).activity(since: current, elapsed: 2)
        XCTAssertEqual(reset.cpuSeconds, 0)
        XCTAssertEqual(reset.threads, 0)
        XCTAssertEqual(ProcessSnapshot().networkStatus, .idle)
    }

    func testLiveCountersAndSignedChangesUseActualElapsedTime() {
        let old = counters(1024, 100, 800, 9)
        let new = counters(4096, 100, 200, 12)
        let first = new.activity(since: nil, elapsed: 0)
        XCTAssertNil(first.diskRead)
        XCTAssertNil(first.pageIns)
        XCTAssertNil(first.memoryChange)
        XCTAssertEqual(first.totalRead, 4096)
        XCTAssertEqual(first.totalWrite, 100)
        XCTAssertEqual(first.virtualSize, 1_099_511_627_776)
        let second = new.activity(since: old, elapsed: 1.5)
        XCTAssertEqual(second.diskRead, 2048)
        XCTAssertEqual(second.diskWrite, 0)
        XCTAssertEqual(second.memoryChange, -400)
        XCTAssertEqual(second.pageIns, 2)
    }

    func testResetDeniedAndDelayedCountersNeverFabricateRates() {
        let old = counters(50, 30, 100, 7)
        let new = counters(0, 100, 200, 0)
        let reset = new.activity(since: old, elapsed: 2)
        XCTAssertNil(reset.diskRead)
        XCTAssertEqual(reset.diskWrite, 35)
        XCTAssertNil(reset.pageIns)
        for elapsed in [0, -1, 11, Double.nan] {
            let sample = new.activity(since: old, elapsed: elapsed)
            XCTAssertNil(sample.diskWrite)
            XCTAssertNil(sample.memoryChange)
        }
        var fallback = MUProcessSample()
        fallback.has_usage = 1
        fallback.resident_bytes = 800
        let denied = ProcessCounters(sample: fallback)
        let partial = denied.activity(since: old, elapsed: 2)
        XCTAssertNil(partial.memoryChange)
        XCTAssertNil(partial.totalRead)
        XCTAssertNil(partial.totalWrite)
        XCTAssertNil(partial.virtualSize)
        XCTAssertNil(new.activity(since: denied, elapsed: 2).diskWrite)
    }

    func testGroupTotalsAndPartialSignedDeltas() {
        func row(_ pid: Int32, _ path: String, _ value: Double?) -> ProcessReading {
            ProcessReading(id: ProcessIdentity(pid: pid, startSeconds: 1, startMicroseconds: 0),
                           name: path, uid: 501, cpu: nil, memory: nil, usesFootprint: true,
                           executablePath: path, activity: ProcessActivity(diskRead: value, diskWrite: value,
                               totalRead: value, totalWrite: value, memoryChange: value.map { -$0 },
                               virtualSize: value, pageIns: value))
        }
        let rows = [row(1, "/a", 10), row(2, "/a", 20), row(3, "/b", 5), row(4, "/b", nil), row(5, "/c", nil)]
        let groups = ApplicationProcessGroup.group(rows)
        let complete = groups.first { $0.name == "/a" }!
        let partial = groups.first { $0.name == "/b" }!
        XCTAssertNil(partial.value(for: .memoryChange))
        XCTAssertEqual(complete.value(for: .memoryChange), -30)
        for column in [ProcessSortColumn.diskRead, .diskWrite, .totalRead, .totalWrite, .pageIns, .virtualSize] {
            XCTAssertTrue(partial.isPartial(column))
            XCTAssertEqual(complete.value(for: column), 30)
            XCTAssertEqual(partial.value(for: column), 5)
            for ascending in [true, false] {
                let sort = ProcessSort(column: column, ascending: ascending)
                XCTAssertEqual(groups.sorted(by: sort.precedes).map(\.name), ascending ? ["/b","/a","/c"] : ["/a","/b","/c"])
                XCTAssertEqual(rows.sorted(by: sort.precedes).first?.id.pid, ascending ? 3 : 2)
                XCTAssertNil(rows.sorted(by: sort.precedes).last?.value(for: column))
            }
        }
    }

    func testSwapRatesUseHostPageSizeAndIndependentCounters() {
        var memory = MemoryReading()
        let old = SwapCounters(pagesIn: 2, pagesOut: 8, pageSize: 16384)
        memory.swapCounters = SwapCounters(pagesIn: 6, pagesOut: 10, pageSize: 16384)
        memory.calculateSwapRates(since: nil, elapsed: 1)
        XCTAssertNil(memory.swapIn)
        memory.calculateSwapRates(since: old, elapsed: 2)
        XCTAssertEqual(memory.swapIn, 32768)
        XCTAssertEqual(memory.swapOut, 16384)
        memory.swapCounters = SwapCounters(pagesIn: 0, pagesOut: 8, pageSize: 16384)
        memory.calculateSwapRates(since: old, elapsed: 1)
        XCTAssertNil(memory.swapIn)
        XCTAssertEqual(memory.swapOut, 0)
        memory.calculateSwapRates(since: old, elapsed: 11)
        XCTAssertNil(memory.swapOut)
    }

    @MainActor
    func testReaderAcrossTwoSamples() async throws {
        let reader = PerformanceReader()
        let first = await reader.sampleProcesses()
        let own = try XCTUnwrap(first.rows.first { $0.id.pid == getpid() })
        XCTAssertGreaterThan(try XCTUnwrap(own.activity.cpuSeconds), 0)
        XCTAssertGreaterThan(try XCTUnwrap(own.activity.threads), 0)
        XCTAssertNotNil(own.activity.totalRead)
        XCTAssertNotNil(own.activity.totalWrite)
        XCTAssertNil(own.activity.diskRead)
        XCTAssertNil(first.memory.swapIn)
        try await Task.sleep(for: .milliseconds(80))
        let second = await reader.sampleProcesses()
        let next = try XCTUnwrap(second.rows.first { $0.id == own.id })
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(next.activity.cpuSeconds), try XCTUnwrap(own.activity.cpuSeconds))
        XCTAssertNotNil(next.activity.diskRead)
        XCTAssertNotNil(next.activity.diskWrite)
        XCTAssertNotNil(next.activity.pageIns)
        XCTAssertNotNil(next.activity.memoryChange)
        XCTAssertGreaterThan(try XCTUnwrap(next.activity.virtualSize), 0)
        XCTAssertNotNil(second.memory.swapIn)
        XCTAssertNotNil(second.memory.swapOut)
        if let used = second.memory.swapUsed {
            XCTAssertLessThanOrEqual(used, try XCTUnwrap(second.memory.swapAllocated))
        }
    }
}
