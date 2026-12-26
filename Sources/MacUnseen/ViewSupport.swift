// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

/// Oldest-to-newest samples occupy fixed slots, with the latest always at the right edge.
enum HistoryAxis {
    static func x(index: Int, count: Int, capacity: Int, width: CGFloat) -> CGFloat {
        width * (CGFloat(capacity - count + index) + 0.5) / CGFloat(capacity)
    }
}

func format(_ value: Double, digits: Int) -> String {
    String(format: "%.\(digits)f", value)
}

func optional(_ value: Double?, digits: Int) -> String {
    value.map { format($0, digits: digits) } ?? "-"
}

func formatBytes(_ bytes: Double) -> String {
    guard bytes > 0 else {
        return "-"
    }
    // Follow the in-app language rather than the Mac's system language.
    return ByteCountFormatStyle(style: .memory)
        .locale(Locale(identifier: AppLocalization.language.rawValue))
        .format(Int64(bytes))
}

/// Explicit numeric conversion: passing Double.init to Optional.map can select
/// init(bitPattern:) for UInt64, turning valid cache sizes into subnormal values.
func formatHardwareBytes(_ bytes: UInt64?) -> String {
    guard let bytes, bytes > 0 else { return "—" }
    let units = ["B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB"]
    var amount = Double(bytes)
    var unit = 0
    while amount >= 1024, unit < units.count - 1 { amount /= 1024; unit += 1 }
    return format(amount, digits: amount.rounded() == amount ? 0 : 2) + " " + units[unit]
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let days = Int(seconds) / 86_400
    let hours = (Int(seconds) % 86_400) / 3_600
    if AppLocalization.language == .english {
        return days > 0
            ? "\(days)d \(hours)h"
            : "\(hours)h"
    }
    return days > 0 ? "\(days)天 \(hours)小时" : "\(hours)小时"
}

func batteryHealth(_ battery: BatterySnapshot) -> String {
    guard let health = battery.healthPercentage, health.isFinite, (0...100).contains(health) else { return "—" }
    return format(health, digits: health.rounded() == health ? 0 : 1)
}

func batteryPower(_ battery: BatterySnapshot) -> Double? {
    guard let voltage = battery.voltage,
          let amperage = battery.amperage
    else {
        return nil
    }
    return abs(voltage * amperage)
}

func formattedInteger(_ value: UInt64) -> String {
    value.formatted(.number.grouping(.automatic))
}

func optionalInteger(_ value: UInt64?) -> String {
    value.map(formattedInteger) ?? "-"
}

func optionalHours(_ value: UInt64?) -> String {
    guard let value else {
        return "-"
    }
    let days = value / 24
    if AppLocalization.language == .english {
        return days > 0
            ? "\(formattedInteger(days)) days"
            : "\(value) hours"
    }
    return days > 0 ? "\(formattedInteger(days)) 天" : "\(value) 小时"
}

/// Match the decimal units used for NVMe lifetime counters in smartctl.
func formatOptionalBytes(_ value: Double?) -> String {
    guard let value, value.isFinite, value >= 0, value < Double(Int64.max) else { return "—" }
    if value == 0 { return "0 B" }
    return ByteCountFormatStyle(style: .decimal)
        .locale(Locale(identifier: AppLocalization.language.rawValue))
        .format(Int64(value))
}

func emptyFallback(
    _ value: String,
    fallback: String = "-"
) -> String {
    value.isEmpty ? fallback : value
}

func wifiProtocolName(_ value: String) -> String {
    let normalized = value.lowercased()
    if normalized.contains("802.11be") {
        return "Wi-Fi 7 (802.11be)"
    }
    if normalized.contains("802.11ax") {
        return "Wi-Fi 6 / 6E (802.11ax)"
    }
    if normalized.contains("802.11ac") {
        return "Wi-Fi 5 (802.11ac)"
    }
    if normalized.contains("802.11n") {
        return "Wi-Fi 4 (802.11n)"
    }
    return value.isEmpty ? "-" : value
}

func waitingMetrics(_ names: [String]) -> [Metric] {
    names.map {
        Metric(
            id: "waiting-\($0)",
            name: $0,
            value: "…",
            detail: "正在读取"
        )
    }
}

func unavailableMetrics(
    _ names: [String],
    capability: String?
) -> [Metric] {
    guard capability == "unsupported" || capability == "unreadable" else {
        return waitingMetrics(names)
    }
    let detail = capability == "unsupported"
        ? "此机型没有对应硬件"
        : "检测到硬件，但无法访问"
    return names.map {
        Metric(
            id: "\(capability ?? "unknown")-\($0)",
            name: $0,
            value: "-",
            detail: detail
        )
    }
}
