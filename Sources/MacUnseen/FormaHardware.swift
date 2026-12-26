// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

/// A labeled, selectable primary reading. The full unit is always voiced.
struct HardwareReading: View {
    let metric: Metric
    var tint: Color = AppPalette.ink
    var size: CGFloat = 25
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(tr(metric.name)).font(.callout).foregroundStyle(AppPalette.muted)
                if let info = metric.info { InfoButton(text: info, context: metric.name) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(tr(metric.value)).font(.system(size: size, weight: .medium)).monospacedDigit()
                    .foregroundStyle(tint).textSelection(.enabled)
                if !metric.unit.isEmpty && !["—", "-"].contains(metric.value) {
                    Text(tr(metric.unit)).font(.body).foregroundStyle(AppPalette.muted)
                }
            }.lineLimit(1).minimumScaleFactor(0.72)
            if let detail = metric.detail {
                Text(tr(detail)).font(.caption).foregroundStyle(AppPalette.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).slipstream()
    }
}

struct HardwarePlotRow: View {
    let label: String
    let value: String
    let fraction: Double?
    let color: Color
    var info: String? = nil
    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Text(tr(label)).font(.callout)
                if let info { InfoButton(text: info, context: label) }
            }.frame(width: 164, alignment: .leading)
            GeometryReader { geometry in
                Capsule().fill(AppPalette.rule).overlay(alignment: .leading) {
                    if let fraction, fraction.isFinite, fraction > 0 {
                        Capsule().fill(color)
                            .frame(width: geometry.size.width * min(1, fraction))
                    }
                }
            }.frame(height: 7).accessibilityHidden(true)
            Text(value).font(.body.weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.75).frame(width: 128, alignment: .trailing)
                .textSelection(.enabled)
        }.frame(minHeight: 25)
    }
}

/// The two segments represent relative volumes rather than transfer speeds.
struct TrafficSplit: View {
    var received: Double
    var sent: Double
    var incoming: String
    var outgoing: String

    var body: some View {
        let total = received + sent
        VStack(spacing: 10) {
            HStack {
                item(incoming, received, AppPalette.accent, "arrow.down.left")
                Spacer(minLength: 10)
                item(outgoing, sent, AppPalette.brandLavender, "arrow.up.right")
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Rectangle().fill(total > 0 ? AppPalette.brandLavender : AppPalette.rule)
                    if total > 0 {
                        Rectangle().fill(AppPalette.accent)
                            .frame(width: width * min(1, max(0, received / total)))
                    }
                }.clipShape(Capsule())
            }.frame(height: 9).accessibilityHidden(true)
        }
    }

    private func item(_ key: String, _ value: Double, _ tint: Color, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.callout.bold()).foregroundStyle(tint)
            Text(tr(key)).font(.callout).foregroundStyle(AppPalette.muted)
            Text(formatMonitoredBytes(value)).font(.body.weight(.semibold)).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.72).accessibilityElement(children: .combine)
    }
}

struct BatteryInstrument: View {
    let metrics: [Metric]
    let battery: BatterySnapshot
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.formaFocus) private var focus

    var body: some View {
        HStack(spacing: 32) {
            ZStack {
                ChargeDial(fraction: (battery.percentage ?? 0) / 100, tint: tint)
                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(battery.percentage.map { format($0, digits: 0) } ?? "—")
                            .font(.system(size: 44, weight: .medium)).tracking(-1.3).monospacedDigit()
                            .contentTransition(.numericText(value: battery.percentage ?? 0))
                            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: battery.percentage)
                        if battery.percentage != nil { Text("%").font(.title3).foregroundStyle(AppPalette.muted) }
                    }
                    HStack(spacing: 5) {
                        Text(tr(metrics[0].name)).foregroundStyle(AppPalette.muted)
                        if let help = metrics[0].info { InfoButton(text: help, context: metrics[0].name) }
                    }
                }
            }.frame(width: 181, height: 181).slipstream(.gauge).zIndex(1)
            if focus {
                MetricGrid(metrics: Array(metrics.dropFirst()), tint: tint)
            } else {
                batterySummary
            }
        }.padding(.vertical, 5)
    }

    private var batterySummary: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: battery.externalConnected ? "powerplug" : "battery.75percent")
                        .foregroundStyle(AppPalette.accentText)
                    Text(tr(metrics[4].value)).font(.system(size: 20, weight: .semibold))
                    if let help = metrics[4].info { InfoButton(text: help, context: metrics[4].name) }
                }.slipstream()
                Spacer(minLength: 4)
                Text(tr(metrics[5].value)).font(.callout.weight(.medium)).foregroundStyle(AppPalette.muted)
                if let help = metrics[5].info { InfoButton(text: help, context: metrics[5].name) }
            }
            SoftDivider()
            HStack(alignment: .top, spacing: 13) {
                HardwareReading(metric: metrics[3], tint: AppPalette.accentText)
                HardwareReading(metric: metrics[2])
                HardwareReading(metric: metrics[1])
            }
        }
    }
}

private struct ChargeDial: View {
    let fraction: Double
    let tint: Color
    var body: some View {
        Canvas { context, size in
            drawChargeDial(&context, size: size, fraction: fraction, tint: tint)
        }.accessibilityHidden(true)
    }
}

func drawChargeDial(_ ctx: inout GraphicsContext, size: CGSize, fraction: Double, tint: Color) {
    var context = ctx
    let radius = min(size.width, size.height) * 0.48
    context.translateBy(x: size.width / 2, y: size.height / 2)
    let steps = 80
    for i in 0..<steps {
        let tick = i.isMultiple(of: 4)
        let line = Path(
            roundedRect: CGRect(x: -1.9, y: -radius, width: 3.8, height: tick ? 20 : 14), cornerRadius: 2)
        context.fill(line, with: .color(Double(i) < fraction * Double(steps) ? tint : AppPalette.rule))
        context.rotate(by: .degrees(360.0 / Double(steps)))
    }
}

struct BatteryCapacityPlot: View {
    let values: [Double?]
    let metrics: [Metric]

    var body: some View {
        let peak = max(values.compactMap { $0 }.max() ?? 0, 1)
        let colors = [AppPalette.blue, AppPalette.accent, AppPalette.brandLavender, AppPalette.brandAmber]
        VStack(spacing: 7) {
            ForEach(metrics.indices, id: \.self) { index in
                let metric = metrics[index]
                HardwarePlotRow(
                    label: metric.name, value: metric.value + (values[index] == nil ? "" : " mAh"),
                    fraction: values[index].map { $0 / peak }, color: colors[index], info: metric.info)
            }
        }
    }
}

struct CellBalance: View {
    let battery: BatterySnapshot
    @State private var relative = false

    var body: some View {
        let cells = battery.cellVoltages
        let low = cells.min() ?? 0
        let high = cells.max() ?? 0
        let spread = high - low
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(formaText("电芯压差", "Cell spread"), systemImage: "arrow.left.and.right")
                    .foregroundStyle(AppPalette.muted)
                Text(format(spread * 1000, digits: 0) + " mV").font(.title3.weight(.medium)).monospacedDigit()
                Spacer()
                Picker(formaText("对比方式", "Comparison"), selection: $relative) {
                    Text(formaText("电压", "Voltage")).tag(false)
                    Text(formaText("相对最低值", "Above minimum")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 216)
            }
            ForEach(cells.indices, id: \.self) { i in
                let difference = cells[i] - low
                HStack(spacing: 20) {
                    HardwarePlotRow(
                        label: formaText("电芯 \(i + 1)", "Cell \(i + 1)"),
                        value: relative
                            ? "+" + format(difference * 1000, digits: 0) + " mV" : format(cells[i], digits: 3) + " V",
                        fraction: relative ? difference / max(spread, 0.001) : cells[i] / max(high, 0.001),
                        color: relative ? AppPalette.brandLavender : AppPalette.accent)
                    if battery.cellResistance.indices.contains(i) {
                        Text(formaText("阻抗指标 ", "Resistance index ") + format(battery.cellResistance[i], digits: 0))
                            .font(.callout).monospacedDigit().foregroundStyle(AppPalette.muted)
                            .frame(width: 145, alignment: .trailing)
                    }
                }
            }
        }
    }
}

struct InterfaceInstrument: View {
    let snapshot: NetworkSnapshot
    @State private var selected: String?
    @State private var reveal = false

    var body: some View {
        let active = snapshot.interfaces.first { $0.name == selected } ?? snapshot.interfaces.first
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 9) {
                Circle().fill(snapshot.connected ? AppPalette.accent : AppPalette.muted).frame(width: 9, height: 9)
                Text(tr(snapshot.connected ? "已连接" : "未连接")).font(.system(size: 23, weight: .semibold))
                InfoButton(text: "只根据当前活动网络接口及其 IP 地址判断，不会向互联网发送探测请求。", context: "连接状态")
                Spacer()
                Text(tr("VPN 隧道")).foregroundStyle(AppPalette.muted)
                Text(snapshot.vpnInterfaceCount == 0 ? tr("未检测到") : String(snapshot.vpnInterfaceCount))
                    .fontWeight(.medium).monospacedDigit()
                InfoButton(text: "根据活动的 utun 系统隧道接口统计。部分 Apple 系统服务也可能使用 utun，因此它不一定全部来自传统 VPN 软件。", context: "VPN 隧道")
            }
            if let active {
                let interface = VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 7) {
                        Image(systemName: active.name == snapshot.wifi.interfaceName ? "wifi" : "network")
                            .foregroundStyle(AppPalette.accentText)
                        Picker(tr("活动接口"), selection: Binding(get: { active.name }, set: { selected = $0 })) {
                            ForEach(snapshot.interfaces) { item in
                                Text(tr(item.displayName) + " · " + item.name).tag(item.name)
                            }
                        }.labelsHidden().pickerStyle(.menu).frame(maxWidth: 276)
                    }
                    HStack(spacing: 6) {
                        let ip = (active.ipv4 + active.ipv6).first ?? "—"
                        Text(reveal ? ip : formaText("IP 地址已隐藏", "IP address hidden"))
                            .font(.callout.monospaced()).foregroundStyle(AppPalette.muted).textSelection(.enabled)
                            .lineLimit(2).truncationMode(.middle)
                        Button {
                            reveal.toggle()
                        } label: {
                            Image(systemName: reveal ? "eye.slash" : "eye").frame(width: 24, height: 22)
                        }.buttonStyle(.borderless).accessibilityLabel(
                            reveal ? formaText("隐藏 IP 地址", "Hide IP address") : formaText("显示 IP 地址", "Show IP address"))
                    }
                }
                let totals = TrafficSplit(
                    received: active.receivedBytes, sent: active.sentBytes,
                    incoming: "本次开机已接收", outgoing: "本次开机已发送")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 23) {
                        interface.frame(width: 304, alignment: .leading)
                        Divider()
                        totals.frame(minWidth: 365)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        interface
                        totals
                    }
                }.frame(minHeight: 66)
            } else {
                Text(formaText("未检测到有 IP 地址的网络接口。", "No network interface with an IP address was found."))
                    .foregroundStyle(AppPalette.muted)
            }
        }
    }
}

struct PortInstrument: View {
    let ports: [PortSnapshot]
    let modelName: String
    private var isNotebook: Bool { modelName.localizedCaseInsensitiveContains("MacBook") }
    @State private var selectedID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = ports.first { $0.id == selectedID } ?? ports.first(where: \.connected) ?? ports.first
        let layout = isNotebook ? NotebookPortLayout(ports, modelName: modelName) : nil
        VStack(alignment: .leading, spacing: 16) {
            if let layout {
                NotebookPortMap(layout: layout, selectedID: active?.id, select: select)
                FormaRule()
            }
            let remaining = layout?.unplaced ?? ports
            if !remaining.isEmpty { portList(remaining, active: active) }
            if let active {
                details(active, location: layout?.location(of: active) ?? active.position?.title)
            }
        }
    }

    private func select(_ port: PortSnapshot) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) { selectedID = port.id }
    }

    private func portList(_ items: [PortSnapshot], active: PortSnapshot?) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 176, maximum: 340), spacing: 16)], spacing: 18) {
            ForEach(items) { port in
                let selected = port.id == active?.id
                Button {
                    select(port)
                } label: {
                    VStack(spacing: 10) {
                        HStack(spacing: 5) {
                            Text(tr(port.name)).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.82)
                            if selected { Image(systemName: "checkmark").font(.caption.bold()) }
                        }
                        .foregroundStyle(selected ? AppPalette.accentText : AppPalette.ink)
                        if let position = port.position {
                            Text(isNotebook ? position.notebookTitle : position.title)
                                .font(.callout.weight(.medium)).foregroundStyle(AppPalette.ink)
                        }
                        HardwareConnector(connected: port.connected)
                            .frame(width: 94, height: 37).padding(.vertical, 6)
                        Text(port.connected ? tr(emptyFallback(port.deviceName, fallback: "已连接设备")) : tr("未连接设备"))
                            .foregroundStyle(port.connected ? AppPalette.accentText : AppPalette.muted)
                            .font(.callout).lineLimit(1).truncationMode(.middle)
                        Text(port.specification).font(.caption).foregroundStyle(AppPalette.muted)
                            .lineLimit(2).multilineTextAlignment(.center).frame(minHeight: 30)
                    }
                    .frame(maxWidth: .infinity).padding(.horizontal, 8).padding(.vertical, 14)
                    .background(selected ? AppPalette.accent.opacity(0.08) : Color.clear)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(selected ? AppPalette.accent : AppPalette.rule).frame(height: selected ? 2 : 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .help(formaText("查看接口详情", "Inspect port"))
            }
        }
    }

    private func details(_ active: PortSnapshot, location: String?) -> some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(active.number.map { formaText("\($0) 号口", "Port \($0)") } ?? tr(active.name))
                    .font(.body.weight(.semibold)).foregroundStyle(AppPalette.accentText)
                if let location {
                    Text(location).font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(width: 154, alignment: .leading)
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                if active.connected {
                    let link = [active.protocolName, active.speed].filter { !$0.isEmpty }.joined(separator: " · ")
                    line(formaText("连接对象", "Attached"), tr(emptyFallback(active.deviceName, fallback: "已连接设备")))
                    line(formaText("线缆标记", "Cable marker"), active.cableRating?.label ?? tr("线缆规格未知"))
                    line(formaText("当前链路", "Current link"), link.isEmpty ? tr("未能读取") : link)
                } else {
                    Text(active.linkDescription.isEmpty ? tr("未能读取") : active.linkDescription)
                        .font(.body.weight(.medium)).textSelection(.enabled)
                    Text(formaText("连接设备后显示线缆规格和实际链路速率。",
                                   "Connect a device to see the cable rating and link speed."))
                        .font(.callout).foregroundStyle(AppPalette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 4)
    }

    private func line(_ field: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(field).foregroundStyle(AppPalette.muted).frame(width: 114, alignment: .leading)
            Text(value).textSelection(.enabled)
        }.font(.body)
    }
}

private struct HardwareConnector: View {
    let connected: Bool
    var body: some View {
        ZStack {
            Capsule().fill(
                LinearGradient(
                    colors: [Color(white: 0.52), Color(white: 0.93), Color(white: 0.65)],
                    startPoint: .top, endPoint: .bottom)
            )
            .overlay { Capsule().strokeBorder(AppPalette.rule) }
            Capsule().fill(
                LinearGradient(
                    colors: [Color(white: 0.05), Color(white: 0.22)],
                    startPoint: .top, endPoint: .bottom)
            ).padding(3)
            Capsule().fill(connected ? AppPalette.brandTeal : Color(white: 0.46)).frame(width: 57, height: 6)
                .overlay(alignment: .top) {
                    HStack(spacing: 2.6) {
                        ForEach(0..<12, id: \.self) { _ in
                            Rectangle().fill(Color(white: 0.85)).frame(width: 1.4, height: 1.6)
                        }
                    }
                }
        }.accessibilityHidden(true)
    }
}
