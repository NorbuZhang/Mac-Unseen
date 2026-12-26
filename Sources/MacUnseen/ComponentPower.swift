// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation
import SystemMonitorBridge

// The first three slots in a power point belong to system, input and battery.
// Keep stable indices even when a particular driver exposes only some channels.
enum PowerComponent: Int, CaseIterable {
    case cpu = 3, gpu, ane, memory, controller, chip

    private static func identify(_ name: String) -> Self? {
        switch name {
        case "CPU", "CPU Energy": return .cpu
        case "GPU", "GPU Energy": return .gpu
        case "Chip", "Package Energy": return .chip
        default:
            if name.hasPrefix("ANE") { return .ane }
            if name.hasPrefix("DRAM") { return .memory }
            if name.hasPrefix("DCS") { return .controller }
            return nil
        }
    }

    static func watts(from previous: [String: Double], to current: [String: Double],
                      seconds: Double, cadence: Int) -> [Double?] {
        guard seconds.isFinite, seconds > 0, seconds <= Double(cadence) * 1.8 + 0.25 else {
            return Array(repeating: nil, count: allCases.count)
        }
        var readings: [Self: Double] = [:]
        // Older Energy Model drivers can publish a channel per die or memory
        // bank. Prefer a package-wide counter if both representations exist.
        var groups: [Self: [String]] = [:]
        for key in Set(previous.keys).union(current.keys) {
            let name = key.hasPrefix("DIE_") ? String(key.split(separator: "_", maxSplits: 2).last ?? "") : key
            guard let part = identify(name) else { continue }
            groups[part, default: []].append(key)
        }
        for (part, keys) in groups {
            let aggregate = keys.first { !$0.hasPrefix("DIE_") && $0.last?.isNumber != true }
            let sources = aggregate.map { [$0] } ?? keys
            var joules = 0.0
            for key in sources {
                guard let start = previous[key], let end = current[key],
                      start >= 0, end >= start else {
                    joules = .nan
                    break
                }
                joules += end - start
            }
            let value = joules / seconds
            guard value.isFinite, value <= 1000 else { continue }
            readings[part] = value
        }
        // A running Mac cannot have a motionless CPU energy counter. PMGR
        // sometimes stalls as a group while the independent GPU stays live.
        if readings[.cpu] == 0 {
            readings = readings.filter { $0.key == .gpu || $0.value > 0 }
        }
        return allCases.map { readings[$0] }
    }
}

// The chart and the menu can have different cadences. Share the physical
// subscription and near-simultaneous counter reads, never their baselines.
actor EnergyCounters {
    struct Snapshot: Sendable {
        let joules: [String: Double]
        let time: ContinuousClock.Instant
    }

    private lazy var monitor = MUCreateEnergyMonitor()
    private var last: Snapshot?
    private let read: (@Sendable () -> [String: Double]?)?

    init(read: (@Sendable () -> [String: Double]?)? = nil) { self.read = read }

    func snapshot(at now: ContinuousClock.Instant) -> Snapshot? {
        if let last, now - last.time < .milliseconds(650) { return last }
        let values: [String: Double]?
        if let read {
            values = read()
        } else {
            values = monitor.flatMap { MUCopyEnergyJoules($0) as? [String: Double] }
        }
        guard let values, !values.isEmpty else { last = nil; return nil }
        last = Snapshot(joules: values, time: now)
        return last
    }
}

actor ComponentPowerReader {
    private let counters: EnergyCounters
    private var baseline: EnergyCounters.Snapshot?
    private static let missing = [Double?](repeating: nil, count: PowerComponent.allCases.count)
    private var last = missing

    init(counters: EnergyCounters) { self.counters = counters }

    func sample(cadence: Int, at now: ContinuousClock.Instant = .now) async -> [Double?] {
        guard let next = await counters.snapshot(at: now) else {
            baseline = nil
            last = Self.missing
            return last
        }
        guard let previous = baseline else { baseline = next; return Self.missing }
        guard next.time > previous.time else { return last }
        baseline = next
        let duration = previous.time.duration(to: next.time).components
        let seconds = Double(duration.seconds) + Double(duration.attoseconds) * 1e-18
        last = PowerComponent.watts(from: previous.joules, to: next.joules, seconds: seconds, cadence: cadence)
        return last
    }
}
