// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation

struct ProcessApplication: Equatable, Sendable {
    let bundlePath: String
    let name: String

    static func bundlePath(for executable: String) -> String? {
        guard executable.hasPrefix("/") else { return nil }
        // Keep the first .app path component, even for nested helpers.
        if let outer = executable.range(of: ".app/", options: .literal) {
            return String(executable[..<outer.upperBound].dropLast())
        }
        return executable.hasSuffix(".app") ? executable : nil
    }

    static func inheritingOwners(_ rows: [ProcessReading]) -> [ProcessReading] {
        // Resolve against the original snapshot. Only indices enter the lookup
        // table, and the array stays shared when no ownership changes are needed.
        let byPID = Dictionary(rows.indices.lazy.map { (rows[$0].id.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var resolved = rows
        for index in rows.indices where rows[index].application == nil && rows[index].parentPID > 1 {
            var current = index
            var visited: Set<Int> = [index]
            for _ in 0..<32 {
                let parentPID = rows[current].parentPID
                guard parentPID > 1, let parent = byPID[parentPID], visited.insert(parent).inserted,
                      rows[parent].uid == rows[index].uid else { break }
                let older = rows[parent].id
                let child = rows[current].id
                guard (older.startSeconds, older.startMicroseconds) <= (child.startSeconds, child.startMicroseconds) else { break }
                if let app = rows[parent].application {
                    resolved[index].application = app
                    break
                }
                current = parent
            }
        }
        return resolved
    }
}

struct ApplicationProcessGroup: Identifiable {
    /// Keep the snapshot shared and only reorder lightweight row indices.
    struct Members: RandomAccessCollection {
        let rows: [ProcessReading]
        let positions: [Int]
        var startIndex: Int { positions.startIndex }
        var endIndex: Int { positions.endIndex }
        subscript(index: Int) -> ProcessReading { rows[positions[index]] }
    }

    let id: String
    let name: String
    let processes: Members
    private var sortMetric: (column: ProcessSortColumn, value: Double?, partial: Bool)? = nil
    var cpu: Double? { value(for: .cpu) }
    var memory: Double? { value(for: .memory) }
    var partialCPU: Bool { isPartial(.cpu) }
    var partialMemory: Bool { isPartial(.memory) }
    var usesResidentFallback: Bool { processes.contains { $0.memory != nil && !$0.usesFootprint } }
    func isPartial(_ column: ProcessSortColumn) -> Bool { metric(for: column).partial }
    func value(for column: ProcessSortColumn) -> Double? { metric(for: column).value }

    func metric(for column: ProcessSortColumn) -> (value: Double?, partial: Bool) {
        if let sortMetric, sortMetric.column == column {
            return (sortMetric.value, sortMetric.partial)
        }
        var total: Double?
        var partial = false
        for row in processes {
            if let value = row.value(for: column) {
                total = (total ?? 0) + value
            } else {
                // A missing signed delta can change the direction of the sum.
                if column == .memoryChange { return (nil, true) }
                partial = true
            }
        }
        return (total, partial)
    }
    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) || processes.contains {
            $0.name.localizedCaseInsensitiveContains(query) || String($0.id.pid).contains(query)
        }
    }
    static func group(_ rows: [ProcessReading], sortColumn: ProcessSortColumn? = nil) -> [Self] {
        var buckets = [String: [Int]](minimumCapacity: rows.count)
        for i in rows.indices {
            let row = rows[i]
            let owner: String
            if let app = row.application {
                owner = "\(row.uid):app:\(app.bundlePath)"
            } else if let path = row.executablePath {
                owner = "\(row.uid):executable:\(path)"
            } else {
                owner = "\(row.uid):pid:\(row.id.pid):\(row.id.startSeconds):\(row.id.startMicroseconds)"
            }
            buckets[owner, default: []].append(i)
        }
        return buckets.map { key, indices in
            let order = indices.count > 1 ? indices.sorted { rows[$0].id.pid < rows[$1].id.pid } : indices
            let first = rows[order[0]]
            var group = Self(id: key, name: first.application?.name ?? first.name,
                             processes: Members(rows: rows, positions: order))
            // Sorting compares the same group many times. Sum only the selected
            // numeric column once, leaving offscreen fields unevaluated.
            if let column = sortColumn, column != .name, column != .pid {
                let metric = group.metric(for: column)
                group.sortMetric = (column, metric.value, metric.partial)
            }
            return group
        }
    }
}

extension ProcessSort {
    func precedes(_ lhs: ApplicationProcessGroup, _ rhs: ApplicationProcessGroup) -> Bool {
        let comparison: ComparisonResult
        switch column {
        case .name: comparison = lhs.name.localizedStandardCompare(rhs.name)
        case .pid:
            comparison = lhs.processes.count == rhs.processes.count ? .orderedSame :
                lhs.processes.count < rhs.processes.count ? .orderedAscending : .orderedDescending
        default:
            let a = lhs.value(for: column)
            let b = rhs.value(for: column)
            if a == nil && b != nil { return false }
            if a != nil && b == nil { return true }
            comparison = a == b ? .orderedSame : (a ?? 0) < (b ?? 0) ? .orderedAscending : .orderedDescending
        }
        if comparison == .orderedSame { return lhs.id < rhs.id }
        return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
    }
}
