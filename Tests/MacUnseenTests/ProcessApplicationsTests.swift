// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class ProcessApplicationsTests: XCTestCase {
    private func row(_ pid: Int32, _ path: String? = nil, uid: UInt32 = 501,
                     cpu: Double? = 10, memory: Double? = 100, app: ProcessApplication? = nil,
                     parent: Int32 = 1, started: UInt64 = 100) -> ProcessReading {
        ProcessReading(id: ProcessIdentity(pid: pid, startSeconds: started, startMicroseconds: 0),
                       name: "Same Name", uid: uid, cpu: cpu, memory: memory, usesFootprint: true,
                       parentPID: parent, executablePath: path, application: app)
    }
    func testNestedHelpersUseOuterApplicationAndOtherPathsStayUnbundled() {
        XCTAssertEqual(ProcessApplication.bundlePath(for: "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"), "/Applications/Browser.app")
        XCTAssertEqual(ProcessApplication.bundlePath(for: "/Applications/工具.app"), "/Applications/工具.app")
        XCTAssertEqual(ProcessApplication.bundlePath(for: "/apps/a.app.old/较新.app/Contents/x"), "/apps/a.app.old/较新.app")
        XCTAssertNil(ProcessApplication.bundlePath(for: "/usr/bin/python3"))
        XCTAssertNil(ProcessApplication.bundlePath(for: "relative.app/tool"))
    }
    func testApplicationTotalsIncludeHelpersWithoutMergingNamesOrUsers() {
        let app = ProcessApplication(bundlePath: "/Applications/Test.app", name: "Test")
        let rows = [row(10, app: app), row(11, cpu: 25, memory: 200, app: app),
                    row(12, "/usr/bin/first"), row(13, "/usr/bin/second"), row(14, uid: 502, app: app)]
        let groups = ApplicationProcessGroup.group(rows)
        XCTAssertEqual(groups.count, 4)
        let merged = groups.first { $0.processes.count == 2 }!
        XCTAssertEqual(merged.cpu, 35)
        XCTAssertEqual(merged.memory, 300)
        XCTAssertTrue(merged.matches("11"))
        XCTAssertEqual(merged.processes.count, 2)
    }
    func testUnknownMetricsArePartialOrUnavailableRatherThanZero() {
        let rows = [row(10, "/bin/tool"), row(11, "/bin/tool", cpu: nil, memory: nil)]
        let group = ApplicationProcessGroup.group(rows)[0]
        XCTAssertEqual(group.cpu, 10)
        XCTAssertTrue(group.partialCPU)
        XCTAssertTrue(group.partialMemory)
        let unknown = ApplicationProcessGroup.group([rows[1]])[0]
        XCTAssertNil(unknown.cpu)
        XCTAssertNil(unknown.memory)
        XCTAssertEqual(ApplicationProcessGroup.group([row(1), row(2)]).count, 2)
    }
    func testParentInheritanceUsesCurrentSampleAndRejectsReusedParentsOrDifferentUsers() {
        let app = ProcessApplication(bundlePath: "/Applications/Test.app", name: "Test")
        let rows = [row(10, app: app), row(11, parent: 10, started: 101),
                    row(12, uid: 502, parent: 10, started: 101), row(13, parent: 10, started: 99)]
        let resolved = ProcessApplication.inheritingOwners(rows)
        XCTAssertEqual(resolved[1].application, app)
        XCTAssertNil(resolved[2].application)
        XCTAssertNil(resolved[3].application)
    }
    func testNetworkAndCPUColumnsSortAndAggregateWithoutCountingMissingValuesAsZero() {
        func reading(_ pid: Int32, _ path: String, _ value: Double?) -> ProcessReading {
            var process = row(pid, path)
            process.activity = ProcessActivity(
                cpuSeconds: value, threads: value.map { $0 * 2 },
                networkIn: value.map { $0 * 3 }, networkOut: value.map { $0 * 4 },
                totalNetworkIn: value.map { $0 * 5 }, totalNetworkOut: value.map { $0 * 6 })
            return process
        }
        let rows = [reading(9, "/bin/a", 4), reading(8, "/bin/a", 5), reading(7, "/bin/b", nil),
                    reading(6, "/bin/b", 0), reading(5, "/bin/c", nil)]
        let columns: [ProcessSortColumn] = [.cpuSeconds, .threads, .networkIn, .networkOut, .totalNetworkIn, .totalNetworkOut]
        for (index, column) in columns.enumerated() {
            let groups = ApplicationProcessGroup.group(rows, sortColumn: column)
            let sorted = groups.sorted(by: ProcessSort(column: column).precedes)
            XCTAssertEqual(sorted[0].processes.map(\.id.pid), [8, 9])
            XCTAssertEqual(sorted[0].value(for: column), Double(9 * (index + 1)))
            XCTAssertFalse(sorted[0].isPartial(column))
            XCTAssertEqual(sorted[1].value(for: column), 0)
            XCTAssertTrue(sorted[1].isPartial(column))
            XCTAssertNil(sorted[2].value(for: column))
            XCTAssertEqual(sorted[0].value(for: .memory), 200) // Other fields do not reuse the sort total.
            for ascending in [true, false] {
                let order = ProcessSort(column: column, ascending: ascending)
                XCTAssertEqual(groups.sorted(by: order.precedes).map { $0.processes[0].id.pid },
                               ascending ? [6, 8, 5] : [8, 6, 5])
                let ordered = rows.sorted(by: order.precedes)
                XCTAssertEqual(ordered.first?.id.pid, ascending ? 6 : 8)
                XCTAssertNil(ordered.last?.value(for: column))
            }
        }
    }

    func testCachedSignedChangesRemainUnavailableAndRefreshWithMembership() {
        var a = row(1, "/bin/a")
        a.activity.memoryChange = -50
        var b = row(2, "/bin/a")
        let first = ApplicationProcessGroup.group([a, b], sortColumn: .memoryChange)[0]
        XCTAssertTrue(first.isPartial(.memoryChange))
        XCTAssertNil(first.value(for: .memoryChange))
        b.activity.memoryChange = 20
        let second = ApplicationProcessGroup.group([a, b], sortColumn: .memoryChange)[0]
        XCTAssertEqual(second.value(for: .memoryChange), -30)
        XCTAssertFalse(second.isPartial(.memoryChange))
        XCTAssertNil(first.value(for: .memoryChange))
    }

    func testParentResolutionHandlesOutOfOrderChainsAndCycles() {
        let app = ProcessApplication(bundlePath: "/Applications/Test.app", name: "Test")
        let rows = [row(3, parent: 2), row(4, parent: 5), row(2, parent: 6), row(5, parent: 4), row(6, app: app)]
        let resolved = ProcessApplication.inheritingOwners(rows)
        XCTAssertEqual(resolved.map(\.application), [app, nil, app, nil, app])
        XCTAssertNil(rows[0].application)
    }

    func testApplicationSortingUsesMemberCountAndKeepsUnknownMetricsLast() {
        let groups = ApplicationProcessGroup.group([row(1, "/a"), row(2, "/a"), row(3, "/b", cpu: nil)])
        var sort = ProcessSort(column: .pid, ascending: false)
        XCTAssertEqual(groups.sorted(by: sort.precedes).first?.processes.count, 2)
        sort.column = .cpu
        for ascending in [true, false] {
            sort.ascending = ascending
            XCTAssertNil(groups.sorted(by: sort.precedes).last?.cpu)
        }
    }
}
