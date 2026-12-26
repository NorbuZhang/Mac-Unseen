// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import SwiftUI

struct MenuMonitorPanel: View {
    @ObservedObject var monitor: MenuBarMonitor
    @EnvironmentObject private var fanControl: FanControlSession
    let maxHeight: CGFloat
    private var data: MenuReading { monitor.reading }
    private var performance: PerformanceReading { data.performance }
    private var overview: Bool { monitor.metric == .overview }

    @State private var expanded: MenuMetric?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            FormaRule()
            UpdateNotice(updates: monitor.updates)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !overview {
                            spotlight
                        }
                        readings
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                }
                .id(monitor.metric)
                .scrollContentBackground(.hidden)
                .onChange(of: expanded) { _, selection in
                    if let selection { reader.scrollTo(selection) }
                }
            }
            FormaRule()
            footer
        }
        .frame(width: 395, height: min(maxHeight, preferredHeight))
        .foregroundStyle(AppPalette.ink)
        // Let NSPopover draw the native backdrop, including Reduce Transparency.
        .tint(AppPalette.accent)
    }

    private var toolbar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 9) {
                if !overview {
                    Button {
                        monitor.selectMetric(.overview)
                    } label: {
                        Image(systemName: "chevron.backward")
                            .frame(width: 24, height: 26)
                    }.buttonStyle(FormaPress()).help(tr("总览")).accessibilityLabel(tr("总览"))
                }
                Menu {
                    Picker(tr("监测项目"), selection: Binding(get: { monitor.metric }, set: monitor.selectMetric)) {
                        ForEach(MenuMetric.allCases, id: \.self) { choice in
                            Label(choice.title, systemImage: choice.symbol).tag(choice)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 6) {
                        Text(overview ? "Mac Unseen" : monitor.metric.title).font(
                            .system(size: 16, weight: .semibold))
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(
                            AppPalette.muted)
                    }
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(tr("监测项目") + " · " + monitor.metric.title)
                Spacer(minLength: 4)
                if let date = data.sampledAt {
                    Text(date, format: .dateTime.hour().minute().second())
                        .font(.caption.monospacedDigit()).foregroundStyle(AppPalette.muted)
                }
                Button {
                    monitor.sample()
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 26, height: 26)
                }.buttonStyle(FormaPress()).help(tr("立即刷新")).accessibilityLabel(tr("立即刷新"))
            }
            if overview {
                HStack(spacing: 6) {
                    Label(tr("菜单栏读数"), systemImage: "menubar.rectangle")
                        .foregroundStyle(AppPalette.muted)
                    Spacer()
                    Menu {
                        Button(tr("仅显示图标")) { monitor.selectOverviewMetric(.overview) }
                        Divider()
                        ForEach(MenuMetric.allCases.filter { $0 != .overview }, id: \.self) { choice in
                            Toggle(isOn: Binding(get: { monitor.overviewMetrics.contains(choice) }, set: { selected in
                                if selected != monitor.overviewMetrics.contains(choice) { monitor.selectOverviewMetric(choice) }
                            })) {
                                Label(choice.title, systemImage: choice.symbol)
                            }
                        }
                    } label: {
                        let count = monitor.overviewMetrics.count
                        Text(count == 0 ? tr("仅显示图标") : count == 1 ? monitor.statusMetric.title :
                             formaText("已选 \(count) 项", "\(count) selected"))
                    }
                    .fixedSize().controlSize(.small)
                    .accessibilityLabel(tr("菜单栏读数"))
                }.font(.callout)
            }
        }.padding(.horizontal, 19).padding(.vertical, 13)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                monitor.showSection(monitor.metric == .systemPower ? .power : monitor.metric.section)
            } label: {
                Label(tr("打开主窗口"), systemImage: "macwindow")
                    .font(.callout.weight(.medium)).foregroundStyle(AppPalette.accentText).padding(
                        .vertical, 5)
            }.buttonStyle(FormaPress())
            Spacer(minLength: 0)
            MenuMonitorToggle(monitor: monitor).toggleStyle(.switch).controlSize(.small).font(.callout)
            Menu {
                Button(tr("退出 Mac Unseen")) { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 16))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(formaText("更多操作", "More actions"))
        }.padding(.horizontal, 19).padding(.vertical, 10)
    }

    private var spotlight: some View {
        HStack(spacing: 12) {
            Image(systemName: monitor.metric.symbol).font(.system(size: 24, weight: .light))
                .foregroundStyle(AppPalette.accentText)
            Text(value(monitor.metric)).font(.system(size: 29, weight: .medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            meter(monitor.metric)
        }.padding(.horizontal, 6).padding(.vertical, 13)
    }

    private func value(_ choice: MenuMetric) -> String {
        data.title(
            for: choice, fans: fanControl.status,
            readOnlyRPM: fanControl.readOnlySpeeds?.speeds.map(\.rpm).max())
    }

    private func percentage(_ choice: MenuMetric) -> Double? {
        switch choice {
        case .cpu: performance.cpu
        case .gpu: performance.gpus.compactMap(\.utilization).max()
        case .renderer: performance.gpus.compactMap(\.renderer).max()
        case .tiler: performance.gpus.compactMap(\.tiler).max()
        case .memory: performance.memory.pressurePercent.map { Double($0) }
        case .battery: data.battery?.percentage
        default: nil
        }
    }

    @ViewBuilder private func meter(_ choice: MenuMetric) -> some View {
        if let percent = percentage(choice), percent.isFinite {
            let width = CGFloat(overview ? 70 : 104)
            Capsule().fill(AppPalette.rule).frame(width: width, height: 5)
                .overlay(alignment: .leading) {
                    Capsule().fill(choice == .memory ? AppPalette.brandLavender : AppPalette.brandTeal)
                        .frame(width: width * CGFloat(min(1, max(0, percent / 100))))
                }.accessibilityHidden(true)
        }
    }

    @ViewBuilder private var readings: some View {
        if overview || monitor.metric == .cpu {
            rows(
                .cpu,
                [
                    ("CPU 占用", MenuReading.value(performance.cpu, unit: "%", digits: 1)),
                    (
                        "1 / 5 / 15 分钟负载",
                        performance.loadAverages.isEmpty
                            ? "—"
                            : performance.loadAverages.map { String(format: "%.2f", $0) }.joined(separator: " / ")
                    ),
                ])
        }
        if overview || monitor.metric.performanceMetrics == [.gpu] {
            group(.gpu) {
                if performance.gpus.isEmpty {
                    Text(tr("当前驱动未提供 GPU 占用数据。")).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(performance.gpus) { gpu in
                    Text(gpu.name).font(.callout.weight(.medium))
                    fields([("GPU 核心数", gpu.cores.map(String.init) ?? "—")])
                    metricRow(
                        .gpu, label: "GPU 占用", value: MenuReading.value(gpu.utilization, unit: "%", digits: 1))
                    metricRow(.renderer, value: MenuReading.value(gpu.renderer, unit: "%", digits: 1))
                    metricRow(.tiler, value: MenuReading.value(gpu.tiler, unit: "%", digits: 1))
                    fields([("GPU 分配内存", formatMonitoredBytes(gpu.allocatedMemory))])
                }
            }
        }
        if overview || monitor.metric == .memory {
            rows(
                .memory,
                [
                    (
                        "内存压力",
                        data.title(for: .memory, fans: nil) + " · "
                            + tr(performance.memory.pressure.flatMap(MemoryPressureLevel.init)?.title ?? "不可用")
                    ),
                    (
                        "已用 / 总内存",
                        formatMonitoredBytes(performance.memory.used) + " / "
                            + formatMonitoredBytes(performance.memory.total > 0 ? performance.memory.total : nil)
                    ),
                    ("压缩内存", formatMonitoredBytes(performance.memory.compressed)),
                    ("已用交换空间", formatMonitoredBytes(performance.memory.swapUsed)),
                    ("Swap 换入", MenuReading.rate(performance.memory.swapIn)),
                    ("Swap 换出", MenuReading.rate(performance.memory.swapOut)),
                ])
        }
        if overview || monitor.metric.section == .power {
            group(.chipPower, title: formaText("芯片功耗", "Chip power")) {
                ForEach(MenuMetric.componentMetrics, id: \.self) { metric in
                    metricRow(metric)
                }
            }
        }
        if overview || monitor.metric.section == .battery {
            group(.battery) {
                metricRow(.battery, label: "电量")
                fields([("供电状态", powerState)])
                metricRow(.systemPower)
                metricRow(.power)
                Button { monitor.showSection(.power) } label: {
                    Label(formaText("查看功耗明细", "View power details"), systemImage: "arrow.up.forward.square")
                }.font(.callout).buttonStyle(.link)
                fields([
                    ("实时输入电压", MenuReading.value(data.battery?.liveInputVoltage, unit: " V", digits: 2)),
                    ("实时输入电流", MenuReading.value(data.battery?.liveInputCurrent, unit: " A", digits: 2)),
                    ("电池温度", MenuReading.value(data.battery?.temperature, unit: " °C", digits: 1)),
                ])
            }
        }
        if overview || monitor.metric.section == .network {
            group(.network, title: DashboardSection.network.title) {
                metricRow(.network)
                metricRow(.upload)
            }
        }
        if overview || monitor.metric.section == .storage {
            group(.storage, title: DashboardSection.storage.title) {
                metricRow(.storage)
                metricRow(.diskWrite)
                fields([
                    (
                        "已用 / 总容量",
                        data.system.flatMap {
                            $0.diskTotal > 0
                                ? formatMonitoredBytes($0.diskUsed) + " / " + formatMonitoredBytes($0.diskTotal)
                                : nil
                        } ?? "—"
                    )
                ])
            }
        }
        if overview || monitor.metric == .temperature {
            rows(.temperature, thermalRows)
        }
        if overview || monitor.metric == .fans { group(.fans) { FanControls() } }
        if overview || monitor.metric == .lidAngle {
            group(.lidAngle) {
                metricRow(.lidAngle, label: "当前角度")
                if let angle = data.lidAngle {
                    LidAngleDiagram(angle: Double(angle))
                        .frame(width: 200, height: 78)
                        .accessibilityHidden(true)
                }
            }
        }
        if overview || monitor.metric == .systemInfo {
            rows(
                .systemInfo,
                [
                    ("芯片", data.system?.chipName ?? "—"),
                    ("运行时间", data.title(for: .systemInfo, fans: nil)),
                ],
                title: DashboardSection.systemInfo.title)
        }

    }

    private var fanPanelHeight: CGFloat {
        if let status = fanControl.status, !status.fans.isEmpty {
            guard status.canControl else { return 305 }
            switch fanControl.mode {
            case .auto: return 410
            case .curve: return 435
            case .manual: return 465
            }
        }
        return fanControl.readOnlySpeeds?.speeds.isEmpty == false ? 340 : 290
    }

    private var preferredHeight: CGFloat {
        switch monitor.metric {
        case .overview: 570
        case .fans: fanPanelHeight
        case .gpu, .renderer, .tiler: performance.gpus.count > 1 ? 555 : 360
        case .lidAngle: 305
        case .battery, .systemPower, .power: 425
        case .cpuPower, .gpuPower, .anePower, .memoryPower, .controllerPower, .chipPower: 380
        case .memory: 365
        default: 280
        }
    }

    private var thermalRows: [(String, String)] {
        var rows = [("热状态", data.system.map { tr($0.thermalState) } ?? "—")]
        if let status = fanControl.status {
            rows += [
                ("CPU", MenuReading.value(status.cpuTemp, unit: " °C", digits: 1)),
                ("GPU", MenuReading.value(status.gpuTemp, unit: " °C", digits: 1)),
            ]
        }
        return rows
    }

    private func metricRow(_ choice: MenuMetric, label: String? = nil, value: String? = nil)
        -> some View
    {
        let name = label.map(tr) ?? choice.title
        let current = monitor.statusMetrics.contains(choice)
        return Button {
            if overview {
                monitor.selectOverviewMetric(choice)
            } else {
                monitor.selectMetric(choice)
            }
        } label: {
            HStack {
                Text(name)
                Spacer()
                Text(value ?? data.title(for: choice, fans: fanControl.status)).monospacedDigit()
                Image(systemName: current ? "pin.fill" : "pin")
                    .font(.caption2).foregroundStyle(current ? Color.accentColor : Color.secondary)
            }.contentShape(Rectangle())
        }
        .font(.callout).buttonStyle(FormaPress())
        .help((current && overview ? formaText("取消固定", "Unpin") : tr("在菜单栏显示")) + " · " + name)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var powerState: String {
        guard let battery = data.battery, battery.percentage != nil || battery.externalConnected else {
            return "—"
        }
        return tr(battery.charging ? "正在充电" : battery.externalConnected ? "外接电源" : "电池供电")
    }

    private func fields(_ pairs: [(String, String)]) -> some View {
        ForEach(pairs.indices, id: \.self) { index in
            LabeledContent(tr(pairs[index].0)) {
                Text(pairs[index].1).monospacedDigit().multilineTextAlignment(.trailing).textSelection(
                    .enabled)
            }.font(.callout)
        }
    }

    private func rows(_ choice: MenuMetric, _ pairs: [(String, String)], title: String? = nil)
        -> some View
    {
        group(choice, title: title) { fields(pairs) }
    }

    private func group<Content: View>(
        _ choice: MenuMetric, title: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let label = title ?? choice.title
        let active = expanded == choice
        let pinned = monitor.statusMetrics.contains(choice)
        return VStack(alignment: .leading, spacing: 0) {
            if overview {
                HStack(spacing: 0) {
                    Button {
                        expanded = active ? nil : choice
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                                .rotationEffect(.degrees(active ? 90 : 0)).foregroundStyle(AppPalette.muted)
                                .frame(width: 11)
                            Image(systemName: choice.symbol).frame(width: 20).foregroundStyle(
                                AppPalette.accentText)
                            Text(label).font(.system(size: 13, weight: .medium))
                            Spacer(minLength: 3)
                            meter(choice)
                            Text(value(choice)).monospacedDigit().font(.system(size: 13, weight: .medium))
                                .frame(minWidth: 64, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.75)
                        }.padding(.horizontal, 6).frame(height: 40).contentShape(Rectangle())
                    }.buttonStyle(FormaPress()).accessibilityValue(
                        active ? formaText("已展开", "Expanded") : formaText("已折叠", "Collapsed"))
                    Button {
                        monitor.selectOverviewMetric(choice)
                    } label: {
                        Image(systemName: pinned ? "pin.fill" : "pin").font(.caption)
                            .foregroundStyle(pinned ? AppPalette.accentText : AppPalette.muted)
                            .frame(width: 27, height: 28)
                    }.buttonStyle(FormaPress())
                        .help((pinned ? formaText("取消固定", "Unpin") : tr("在菜单栏显示")) + " · " + choice.title)
                        .accessibilityLabel((pinned ? formaText("取消固定", "Unpin") : tr("在菜单栏显示")) + " · " + choice.title)
                        .accessibilityAddTraits(pinned ? .isSelected : [])
                }
            }
            if !overview || active {
                VStack(alignment: .leading, spacing: 10) {
                    content()
                    if overview {
                        HStack {
                            Button {
                                monitor.showSection(choice.section)
                            } label: {
                                Label(tr("打开主窗口"), systemImage: "arrow.up.forward.square")
                            }
                            Spacer()
                            Button {
                                monitor.selectMetric(choice)
                            } label: {
                                Label(formaText("仅监测此项", "Monitor only this item"), systemImage: "scope")
                            }
                        }.font(.callout).buttonStyle(.link)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, overview ? 12 : 6).padding(.vertical, 12)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            }
            if overview { FormaRule().padding(.horizontal, 6) }
        }.id(choice)
    }
}
