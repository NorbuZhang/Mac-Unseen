// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation
import IOKit

/// The AGX driver reports cumulative nanoseconds per user client. Clients can
/// come and go within a process, so never subtract unrelated client totals.
struct ProcessGPU: Sendable {
    var clients: [UInt64: UInt64] = [:]

    var seconds: Double? {
        clients.isEmpty ? nil : clients.values.reduce(0.0) { $0 + Double($1) } / 1e9
    }

    func percent(since old: Self?, elapsed: Double) -> Double? {
        guard let old, elapsed > 0, elapsed <= 10, !clients.isEmpty else { return nil }
        var nanos = 0.0
        for (id, current) in clients {
            guard let previous = old.clients[id], current >= previous else { return nil }
            nanos += Double(current - previous)
        }
        return nanos / (elapsed * 1e7)
    }

    static func read() -> [Int32: Self] {
        var result: [Int32: Self] = [:]
        guard let match = IOServiceMatching("IOAccelerator") else { return result }
        var devices: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &devices) == KERN_SUCCESS else { return result }
        defer { IOObjectRelease(devices) }
        while case let device = IOIteratorNext(devices), device != 0 {
            defer { IOObjectRelease(device) }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(device, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while case let client = IOIteratorNext(children), client != 0 {
                defer { IOObjectRelease(client) }
                var id: UInt64 = 0
                var raw: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(client, &raw, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let props = raw?.takeRetainedValue() as? [String: Any],
                      let creator = props["IOUserClientCreator"] as? String, creator.hasPrefix("pid "),
                      let pid = Int32(creator.dropFirst(4).prefix(while: { $0.isNumber })), pid > 0,
                      let entries = props["AppUsage"] as? [[String: Any]],
                      IORegistryEntryGetRegistryEntryID(client, &id) == KERN_SUCCESS else { continue }
                let values = entries.compactMap { ($0["accumulatedGPUTime"] as? NSNumber)?.uint64Value }
                guard !values.isEmpty, values.count == entries.count else { continue }
                result[pid, default: Self()].clients[id] = values.reduce(0, &+)
            }
        }
        return result
    }
}
