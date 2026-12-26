// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation

enum SwapWindow: Int, CaseIterable {
    case halfMinute = 30, minute = 60, fiveMinutes = 300, quarterHour = 900, hour = 3600

    private static let preferenceKey = "swapChartWindowSeconds"

    static func saved(in defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.integer(forKey: preferenceKey)) ?? .minute
    }

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }

    var title: String {
        switch self {
        case .halfMinute: "30 秒"
        case .minute: "60 秒"
        case .fiveMinutes: "5 分钟"
        case .quarterHour: "15 分钟"
        case .hour: "1 小时"
        }
    }
}

extension SwapCounters {
    var bytesIn: Double { Double(pagesIn) * pageSize }
    var bytesOut: Double { Double(pagesOut) * pageSize }

    func writeShare(diskBytes: Double?) -> Double? {
        guard let diskBytes, diskBytes.isFinite, diskBytes > 0, pageSize > 0,
              bytesOut <= diskBytes else { return nil }
        return 100 * bytesOut / diskBytes
    }
}

struct SwapPoint: Equatable, Sendable {
    let date: Date
    let read: Double?
    let write: Double?
    var cadence: Int = 1
}

struct SwapHistory: Sendable {
    private(set) var points: [SwapPoint] = []
    private(set) var pointLimit = 0
    mutating func setLimit(_ value: Int, at date: Date) {
        pointLimit = value
        trim(at: date)
        if value > 0 { points = points.map { $0 } }
    }

    private(set) var window: SwapWindow

    init(window: SwapWindow = .minute) {
        self.window = window
    }

    mutating func select(_ newWindow: SwapWindow, at date: Date) {
        // An expansion after a pause must never recover expired samples.
        let shrinking = newWindow.rawValue < window.rawValue
        if !shrinking { trim(at: date) }
        window = newWindow
        if shrinking {
            trim(at: date)
            // Release the old large backing buffer as well as its samples.
            points = points.map { $0 }
        }
    }

    mutating func trim(at date: Date) {
        if let last = points.last, date < last.date { points = []; return }
        let limit = window.rawValue
        let cutoff = date.addingTimeInterval(-Double(limit))
        // (now - window, now] retains exactly 60 points at a 1 Hz cadence.
        let expired = points.prefix { $0.date <= cutoff }.count
        let remove = max(expired, points.count - (pointLimit > 0 ? min(pointLimit, limit) : limit))
        if remove == points.count { points = [] }
        else if remove > 0 { points.removeFirst(remove) }
    }

    mutating func append(_ reading: MemoryReading, at date: Date, cadence: Int = 1) {
        if points.last?.date == date { return }
        if let last = points.last, date < last.date { points = [] }
        // Missing readings mark gaps when a reader restarts.
        points.append(SwapPoint(date: date, read: reading.swapIn, write: reading.swapOut, cadence: cadence))
        trim(at: date)
    }
}
