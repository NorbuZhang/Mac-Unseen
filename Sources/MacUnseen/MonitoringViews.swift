// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

private func percentage(_ value: Double?) -> String { value.map { format($0, digits: 1) + "%" } ?? "—" }
func formatMonitoredBytes(_ value: Double?) -> String {
    guard let value, value.isFinite, value >= 0, value < Double(Int64.max) else { return "—" }
    return value == 0 ? "0 B" : formatBytes(value)
}
private func bytes(_ value: Double?) -> String { formatMonitoredBytes(value) }
private func rate(_ value: Double?) -> String { value.map { bytes($0) + "/s" } ?? "—" }

struct PerformanceView: View {
    @EnvironmentObject private var store: SensorStore
    @Environment(\.formaFocus) private var focus
    private var reading: PerformanceReading { store.performance }
    @State private var showCPU = false
    @State private var showGPU = false
    @State private var transfer: ChartID = .disk

    var body: some View {
        Page(section: .performance, title: "实时性能", subtitle: "实时读数每秒更新。曲线间隔和保留量可在设置中调整。",
             headerAccessory: AnyView(PowerLink()), showsRefresh: true) {
            processor.pageCard(FocusChapter("cpu", "CPU", "cpu", value: percentage(reading.cpu), chart: .cpu))
            MemoryMonitoringCard(
                reading: reading.memory, history: store.memoryPressureHistory,
                pageBytes: store.systemIdentity.pageBytes, reports: store.systemReports
            )
            .pageCard(FocusChapter("memory", "内存", "memorychip", value: bytes(reading.memory.used),
                                   chart: .memory, tint: AppPalette.brandTeal))
            graphics.pageCard(FocusChapter("gpu", "GPU", "square.3.layers.3d",
                                           value: percentage(reading.gpus.first?.utilization),
                                           chart: .gpu, tint: AppPalette.brandLavender))
            transfers.pageCard("io", "实时读写与网络", chapter: FocusChapter(
                "io", formaText("磁盘与网络", "Disk & network"), "arrow.up.arrow.down",
                value: rate(reading.diskRead), chart: .disk, tint: AppPalette.brandAmber))
        }
    }

    private let processorInfo = "整机 CPU 占用以所有逻辑核心合计为 100%，由相邻两次计数差值计算。系统负载是等待或正在执行的任务数量，不是 CPU 百分比。"

    @ViewBuilder private var processor: some View {
        if focus { FocusProcessor(info: processorInfo) }
        else { processorBoard }
    }

    private var processorBoard: some View {
        Card(
            title: "CPU", symbol: "cpu", tint: AppPalette.accent,
            info: processorInfo
        ) {
            CoreInstruments(reading: reading, name: store.system.chipName, logicalCount: store.systemIdentity.logicalCores)
            TrendGraph(series: store.series(.cpu), tint: AppPalette.accent)
            HStack(spacing: 12) {
                Text(formaText("平均负载", "Load average")).slipstream().foregroundStyle(AppPalette.muted)
                InfoButton(text: "负载是可运行任务数的时间平均值。1、5、15 分钟分别反映短期到长期趋势。例如 1 分钟值高于 15 分钟值，表示近期负载上升。")
                ForEach(0..<3, id: \.self) { index in
                    let minutes = [1, 5, 15][index]
                    HStack(spacing: 6) {
                        Text(formaText("\(minutes) 分钟", "\(minutes) min")).foregroundStyle(AppPalette.muted)
                        Text(
                            reading.loadAverages.indices.contains(index)
                                ? format(reading.loadAverages[index], digits: 2) : "—"
                        )
                        .monospacedDigit().fontWeight(.semibold)
                    }.padding(.leading, 9).slipstream()
                }
                Spacer()
                Button {
                    showCPU = true
                } label: {
                    Label(formaText("处理器规格", "Processor details"), systemImage: "info.circle")
                }.buttonStyle(.link).tint(AppPalette.accentText)
                    .popover(isPresented: $showCPU) {
                        ProcessorSpecificationsView(identity: store.systemIdentity).equatable()
                            .frame(width: 570).padding(24)
                    }
            }.font(.callout).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private let gpuInfo = "GPU 占用来自驱动报告。不同机型和系统版本提供的项目可能不同；未提供的字段显示 —。GPU 分配内存属于系统内存的一部分，不应再次加到整机内存占用中。"

    @ViewBuilder private var graphics: some View {
        if focus {
            VStack(alignment: .leading, spacing: 22) {
                FocusGraph(series: store.series(.gpu), title: "GPU 占用", tint: AppPalette.brandLavender, info: gpuInfo)
                FormaRule()
                if reading.gpus.isEmpty {
                    Text(tr("当前驱动未提供 GPU 占用数据。")).foregroundStyle(AppPalette.muted)
                }
                ForEach(reading.gpus) { gpu in
                    Card(title: gpu.name, symbol: "square.3.layers.3d", tint: AppPalette.brandLavender) {
                        MetricGrid(metrics: [
                            Metric(name: "GPU 占用", value: percentage(gpu.utilization)),
                            Metric(name: "渲染器占用", value: percentage(gpu.renderer)),
                            Metric(name: "分块器占用", value: percentage(gpu.tiler)),
                            Metric(name: "GPU 分配内存", value: bytes(gpu.allocatedMemory)),
                        ])
                    }
                }
                displayReport
            }
        } else { graphicsBoard }
    }

    private var graphicsBoard: some View {
        Card(title: "GPU", symbol: "square.3.layers.3d", tint: AppPalette.brandLavender, info: gpuInfo) {
            if reading.gpus.isEmpty {
                Text(tr("当前驱动未提供 GPU 占用数据。")).foregroundStyle(AppPalette.muted)
            }
            ForEach(reading.gpus) { gpu in
                HStack(alignment: .center, spacing: 28) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(gpu.name).fontWeight(.semibold).textSelection(.enabled)
                        if let count = gpu.cores {
                            Text(formaText("\(count) 个核心", "\(count) cores")).font(.callout).foregroundStyle(
                                AppPalette.muted)
                        }
                    }.frame(minWidth: 136, maxWidth: 200, alignment: .leading)
                    VStack(spacing: 9) {
                        engine("GPU 占用", gpu.utilization, AppPalette.brandLavender)
                        engine("渲染器占用", gpu.renderer, AppPalette.brandAmber)
                        engine("分块器占用", gpu.tiler, AppPalette.accent)
                    }
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(tr("GPU 分配内存")).font(.callout).foregroundStyle(AppPalette.muted)
                        Text(bytes(gpu.allocatedMemory)).monospacedDigit().font(.title2.weight(.medium))
                    }.fixedSize()
                }
            }
            TrendGraph(series: store.series(.gpu), tint: AppPalette.brandLavender)
            displayReport
        }
    }

    private var displayReport: some View {
        DisclosureGroup(formaText("显示器与图形设备", "Displays and graphics devices"), isExpanded: $showGPU) {
            InlineSystemReport(
                reports: store.systemReports, id: "SPDisplaysDataType",
                excluding: reading.gpus.isEmpty ? [] : ["Chipset Model"]
            ).padding(.top, 12)
        }.tint(AppPalette.accentText)
    }

    private func engine(_ title: String, _ value: Double?, _ tint: Color) -> some View {
        HStack(spacing: 12) {
            Text(tr(title)).frame(width: 107, alignment: .leading).foregroundStyle(AppPalette.muted)
            GeometryReader { proxy in
                Capsule().fill(AppPalette.wash).overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: proxy.size.width * min(1, max(0, (value ?? 0) / 100)))
                }
            }.frame(height: 6)
            Text(percentage(value)).monospacedDigit().frame(width: 53, alignment: .trailing)
        }.font(.callout).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var transfers: some View {
        Card(
            title: "实时读写与网络", symbol: "arrow.up.arrow.down", tint: AppPalette.brandAmber,
            info: "速率由累计字节数的差值除以实际采样间隔得到。磁盘统计存储驱动的底层 I/O；网络统计活动的 en 系列物理接口，包括局域网流量，排除回环和 VPN 隧道以避免重复计数。它不是网速测试。"
        ) {
            if focus {
                FocusTransfers()
                FormaRule()
                MetricGrid(metrics: [
                    Metric(name: "磁盘读取", value: rate(reading.diskRead)),
                    Metric(name: "磁盘写入", value: rate(reading.diskWrite)),
                    Metric(name: "网络接收", value: rate(reading.networkReceive)),
                    Metric(name: "网络发送", value: rate(reading.networkSend)),
                ])
            } else {
                HStack(spacing: 20) {
                    transferButton(.disk, "磁盘读取", reading.diskRead, "磁盘写入", reading.diskWrite, AppPalette.brandAmber)
                    transferButton(.network, "网络接收", reading.networkReceive, "网络发送", reading.networkSend, AppPalette.accent)
                }
                TrendGraph(series: store.series(transfer), tint: transfer == .disk ? AppPalette.brandAmber : AppPalette.accent)
                    .id(transfer)
            }
        }
    }

    private func transferButton(
        _ chart: ChartID, _ first: String, _ receive: Double?,
        _ second: String, _ send: Double?, _ tint: Color
    ) -> some View {
        Button {
            transfer = chart
        } label: {
            HStack(spacing: 14) {
                ForEach([first, second], id: \.self) { label in
                    VStack(alignment: .leading, spacing: 6) {
                        Label(tr(label), systemImage: first == label ? "arrow.down.left" : "arrow.up.right")
                            .font(.callout).foregroundStyle(AppPalette.muted)
                        Text(rate(first == label ? receive : send)).font(.system(size: 20, weight: .medium))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chart.xyaxis.line").foregroundStyle(transfer == chart ? tint : AppPalette.muted)
            }.padding(.vertical, 13).padding(.horizontal, 8).contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    Rectangle().fill(transfer == chart ? tint : AppPalette.rule).frame(height: transfer == chart ? 2 : 1)
                }
        }.buttonStyle(SubtlePressButtonStyle()).accessibilityAddTraits(transfer == chart ? .isSelected : [])
            .help(formaText("显示", "Show ") + tr(chart.title))
    }
}

/// The overall gauge stays independent of the per-core selection.
private struct CoreInstruments: View {
    @Environment(\.flyingPages) private var flying
    let reading: PerformanceReading
    let name: String
    let logicalCount: Int?
    @State private var pinned: Int?
    @State private var hovered: Int?
    private var n: Int { reading.cores.isEmpty ? max(1, logicalCount ?? 1) : reading.cores.count }
    private var active: Int? { pinned ?? hovered }
    private func load(_ i: Int) -> Double? { reading.cores.indices.contains(i) ? reading.cores[i] : nil }

    var body: some View {
        HStack(spacing: 27) {
            VStack(spacing: 3) {
                CPUDial(value: reading.cpu).slipstream(.gauge)
                Text(name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    .minimumScaleFactor(0.72).textSelection(.enabled)
            }.frame(width: 176).zIndex(1)
            Rectangle().fill(AppPalette.rule).frame(width: 1, height: 122)
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 9) {
                    Text(formaText("逻辑核心", "Logical cores")).fontWeight(.medium)
                    if let i = active {
                        Text("CPU \(i + 1)  ·  " + percentage(load(i))).monospacedDigit().foregroundStyle(
                            AppPalette.accentText)
                        if pinned != nil {
                            Button {
                                pinned = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain).foregroundStyle(AppPalette.muted).accessibilityLabel(
                                formaText("取消固定", "Unpin"))
                        }
                    }
                    Spacer()
                    Text(pinned != nil ? formaText("已固定", "Pinned") : formaText("点击可固定读数", "Click a core to pin"))
                        .font(.caption).foregroundStyle(AppPalette.muted)
                }.frame(height: 20)
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(0..<n, id: \.self) { index in
                            core(index).slipstream(.column).containerRelativeFrame(.horizontal, count: min(n, 17), spacing: 0)
                        }
                    }
                }.scrollClipDisabled(flying).scrollBounceBehavior(.basedOnSize, axes: .horizontal).frame(height: 119)
            }
        }.padding(.vertical, 5)
            .onChange(of: n) { _, _ in
                pinned = nil
                hovered = nil
            }
    }

    private func core(_ index: Int) -> some View {
        let value = load(index)
        let selected = index == active
        return Button {
            pinned = pinned == index ? nil : index
        } label: {
            VStack(spacing: 7) {
                Text(value.map { format($0, digits: 0) + "%" } ?? "—")
                    .font(.system(size: 11, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                Canvas { ctx, size in
                    drawCoreColumn(&ctx, size: size, value: value,
                                   tint: selected ? AppPalette.brandAmber : AppPalette.accent)
                }.frame(maxWidth: 30).frame(height: 76).padding(.horizontal, 3)
                Text(String(index + 1)).font(.system(size: 11, weight: selected ? .bold : .regular))
                    .foregroundStyle(selected ? AppPalette.ink : AppPalette.muted).monospacedDigit()
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(SubtlePressButtonStyle())
            .onHover { entered in
                if entered { hovered = index } else if hovered == index { hovered = nil }
            }
            .accessibilityLabel("CPU \(index + 1)").accessibilityValue(percentage(value))
            .accessibilityAddTraits(pinned == index ? .isSelected : [])
    }
}

func drawCoreColumn(_ ctx: inout GraphicsContext, size: CGSize, value: Double?, tint: Color) {
    let stride = size.height / 16
    let count = min(16, max(0, (value ?? 0) * 0.16))
    for i in 0..<16 {
        let rect = CGRect(
            x: 0, y: size.height - stride * CGFloat(i + 1), width: size.width, height: stride - 1.3)
        let bar = Path(roundedRect: rect, cornerRadius: 1.5)
        ctx.fill(bar, with: .color(AppPalette.muted.opacity(0.11)))
        let part = min(1, max(0, count - Double(i)))
        if part > 0 {
            var clipped = ctx
            clipped.clip(
                to: Path(
                    CGRect(x: 0, y: rect.maxY - part * rect.height, width: size.width, height: rect.height)))
            clipped.fill(bar, with: .color(tint))
        }
    }
}

struct CPUDial: View {
    let value: Double?
    var body: some View {
        ZStack(alignment: .bottom) {
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height - 4)
                let radius = min(size.width / 2 - 9, size.height - 9)
                func point(_ fraction: Double, _ r: CGFloat) -> CGPoint {
                    let theta = .pi * (1.0 + fraction)
                    return CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
                }
                for i in 0...60 {
                    let fraction = Double(i) / 60
                    let major = i % 6 == 0
                    var tick = Path()
                    tick.move(to: point(fraction, radius - (major ? 14 : 10)))
                    tick.addLine(to: point(fraction, radius))
                    let filled = fraction < (value ?? 0) / 100
                    let color = filled ? AppPalette.accent : AppPalette.muted.opacity(major ? 0.42 : 0.18)
                    ctx.stroke(tick, with: .color(color), style: StrokeStyle(lineWidth: major ? 3.2 : 2.2, lineCap: .round))
                }
                if let value {
                    let dot = point(min(1, max(0, value / 100)), radius - 5)
                    let pin = Path(ellipseIn: CGRect(x: dot.x - 4.5, y: dot.y - 4.5, width: 9, height: 9))
                    ctx.stroke(pin, with: .color(AppPalette.paper), lineWidth: 3)
                    ctx.fill(pin, with: .color(AppPalette.accent))
                }
            }.accessibilityHidden(true)
            Text(percentage(value)).font(.system(size: 30, weight: .semibold)).tracking(-0.9).monospacedDigit()
                .frame(width: 121).lineLimit(1).minimumScaleFactor(0.77)
        }.frame(height: 90).padding(.bottom, 5)
            .accessibilityElement(children: .combine).accessibilityLabel(tr("CPU 占用")).accessibilityValue(percentage(value))
    }
}

enum ProcessMode: String, CaseIterable, Sendable {
    case overview = "总览"
    case cpu = "CPU"
    case gpu = "GPU"
    case disk = "磁盘"
    case network = "网络"
    case memory = "内存"
    case swap = "Swap"

    var columns: [ProcessSortColumn] {
        switch self {
        case .overview: [.cpu, .gpu, .memory, .diskRead, .diskWrite]
        case .cpu: [.cpu, .cpuSeconds, .threads, .memory]
        case .gpu: [.gpu, .gpuSeconds, .cpu, .memory]
        case .disk: [.diskRead, .diskWrite, .totalRead, .totalWrite]
        case .network: [.networkIn, .networkOut, .totalNetworkIn, .totalNetworkOut]
        case .memory: [.memory, .memoryChange, .virtualSize, .pageIns]
        case .swap: [.swapIn, .totalSwapIn, .memory, .memoryChange]
        }
    }

    var explanation: String {
        switch self {
        case .cpu: "一个逻辑核心满载时 CPU 占用为 100%。CPU 时间从进程启动时累计，线程数为当前值。"
        case .network: "速率根据相邻两次采样计算。累计量只统计系统当前报告的连接，连接关闭后可能减少。— 表示等待采样或数据不可用。"
        case .swap: "换入按进程从 Swap 恢复的内存页大小计算，累计量从进程启动时算起。压缩和预读会使它与整机磁盘读取量不同。"
        case .gpu: "GPU 占用按显卡驱动记录的执行时间估算，并行任务合计可能超过 100%。GPU 时间仅累计仍在连接的客户端，驱动未报告时显示 —。"
        case .overview: "CPU 100% 代表一个逻辑核心。内存显示物理占用，星号表示改用驻留内存。"
        case .disk: "速率按实际间隔计算。累计量从各进程启动时算起，只计当前成员。缓存和延迟写入会影响磁盘计数。"
        case .memory: "净变化显示每秒增减的内存占用，无法反映 RAM 读写带宽。虚拟地址空间包含预留和映射区域。页面调入也包括文件，不能据此推算进程的 Swap 用量。"
        }
    }
}

extension ProcessSortColumn {
    fileprivate var width: CGFloat {
        switch self {
        case .cpu, .gpu: 68
        case .threads: 72
        case .cpuSeconds: 108
        case .diskRead, .diskWrite: 90
        case .pid: 64
        case .memoryChange: 105
        case .pageIns: 88
        default: 98
        }
    }

    fileprivate func display(_ value: Double?) -> String {
        guard let value else { return "—" }
        switch self {
        case .cpu, .gpu: return percentage(value)
        case .cpuSeconds, .gpuSeconds: return format(value, digits: 2) + " s"
        case .threads: return format(value, digits: 0)
        case .diskRead, .diskWrite, .swapIn, .networkIn, .networkOut: return rate(value)
        case .memoryChange: return (value > 0 ? "+" : value < 0 ? "−" : "") + rate(abs(value))
        case .pageIns: return format(value, digits: 1) + tr(" 次/秒")
        default: return bytes(value)
        }
    }
}

struct ProcessesView: View {
    @EnvironmentObject private var store: SensorStore
    var body: some View {
        ProcessList(snapshot: store.processSnapshot, onModeChange: store.setProcessMode)
    }
}

private enum ProcessKey: Hashable {
    case group(String)
    case process(ProcessIdentity)
}

private struct ProcessEntry: Identifiable {
    let id: ProcessKey
    let process: ProcessReading
    var group: ApplicationProcessGroup?
    var nested: Bool
    var title: String { group?.name ?? process.name }

    init(_ item: ProcessReading, group: ApplicationProcessGroup? = nil, nested: Bool = false) {
        self.process = item
        self.group = group
        self.nested = nested
        self.id = group.map { .group($0.id) } ?? .process(item.id)
    }

    func display(_ column: ProcessSortColumn) -> String {
        let metric = group?.metric(for: column)
        let value = group == nil ? process.value(for: column) : metric?.value
        let partial = metric?.partial == true
        let fallback = column == .memory && (group?.usesResidentFallback ?? !process.usesFootprint)
        return (partial && value != nil ? "≥ " : "") + column.display(value) + (fallback && value != nil ? " *" : "")
    }
}

/// Only visible application bundles reach Launch Services. Do this outside the
/// view update and pass an immutable bitmap across the actor boundary.
private actor ProcessIconLoader {
    static let shared = ProcessIconLoader()
    private let cache = NSCache<NSString, CGImage>()

    private init() {
        cache.countLimit = 192
        cache.totalCostLimit = 12 * 1_024 * 1_024
    }

    func image(for path: String, pid: pid_t) -> CGImage? {
        guard !Task.isCancelled, path.hasPrefix("/"), path.hasSuffix(".app") else { return nil }
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let roots = ["/Applications/", "/System/", "/Library/Apple/", NSHomeDirectory() + "/Applications/"]
        let icon: NSImage
        if roots.contains(where: { path.hasPrefix($0) }) {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
            guard roots.contains(where: { url.path.hasPrefix($0) }) else { return nil }
            icon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            guard let running = NSRunningApplication(processIdentifier: pid),
                running.bundleURL?.path == path, let current = running.icon
            else { return nil }
            icon = current
        }
        var rect = CGRect(x: 0, y: 0, width: 40, height: 40)
        guard let bitmap = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        cache.setObject(bitmap, forKey: path as NSString, cost: bitmap.bytesPerRow * bitmap.height)
        return bitmap
    }
}

private struct ProcessIcon: View {
    let process: ProcessReading
    @State private var resolved: (path: String, image: CGImage)?

    private var bundle: String? {
        process.application?.bundlePath ?? process.executablePath.flatMap(ProcessApplication.bundlePath)
    }

    private var symbol: String {
        let name = process.name.lowercased()
        if bundle != nil { return "app" }
        if process.id.pid == 0 { return "cpu" }
        if name.contains("window") || name.contains("display") { return "macwindow" }
        if name.contains("audio") || name.contains("sound") { return "waveform" }
        if name.contains("security") || name.hasPrefix("sec") || name.contains("trust") { return "lock.shield" }
        if name.contains("network") || name.contains("wifi") || name.contains("dns") { return "network" }
        if name.contains("power") || name.contains("battery") { return "bolt" }
        if name.contains("bluetooth") || name.contains("accessory") { return "antenna.radiowaves.left.and.right" }
        if name.contains("user") || name.contains("login") { return "person.crop.circle" }
        if name.contains("container") || name.contains("disk") || name.contains("storage") { return "externaldrive" }
        if name.contains("pref") || name.contains("config") { return "slider.horizontal.3" }
        if name.contains("accessibility") || name.contains("universalaccess") { return "accessibility" }
        if name == "pboard" { return "clipboard" }
        if name.contains("code") || name.contains("python") || name.contains("sh") { return "terminal" }
        return process.executablePath.map(SoftwareIcon.systemPath) == true ? "gearshape" : "square.stack.3d.up"
    }

    var body: some View {
        Group {
            if let resolved, resolved.path == bundle {
                Image(decorative: resolved.image, scale: 2).resizable().scaledToFit()
            } else {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppPalette.accentText)
            }
        }
        .frame(width: 18, height: 18).accessibilityHidden(true)
        .task(id: bundle) {
            guard let bundle, resolved?.path != bundle else { return }
            let icon = await ProcessIconLoader.shared.image(for: bundle, pid: process.id.pid)
            guard !Task.isCancelled, let icon else { return }
            resolved = (bundle, icon)
        }
    }
}

struct ProcessList: View {
    let snapshot: ProcessSnapshot
    private let onModeChange: (ProcessMode) -> Void
    @Environment(\.formaFocus) private var focus
    @State private var mode: ProcessMode
    @State private var query = ""
    @State private var sort = ProcessSort()
    @State private var currentUserOnly = false
    @State private var byApplication = false
    @State private var expandedApps: Set<String> = []
    @State private var selection: ProcessKey?
    @FocusState private var searching: Bool
    @FocusState private var tableFocused: Bool
    @AppStorage(PageCardOrder.key(for: .processes)) private var savedOrder = Data()

    init(snapshot: ProcessSnapshot, mode: ProcessMode = .overview, byApplication: Bool = false,
         onModeChange: @escaping (ProcessMode) -> Void = { _ in }) {
        self.snapshot = snapshot
        self.onModeChange = onModeChange
        _mode = State(initialValue: mode)
        _byApplication = State(initialValue: byApplication)
        _sort = State(initialValue: ProcessSort(column: mode.columns[0]))
    }

    private func visibleRows() -> (items: [ProcessEntry], count: Int) {
        let rows = snapshot.rows
        let owner = currentUserOnly ? getuid() : nil
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if byApplication {
            let eligible = owner.map { uid in rows.filter { $0.uid == uid } } ?? rows
            var groups = ApplicationProcessGroup.group(eligible, sortColumn: sort.column)
            if !search.isEmpty { groups.removeAll { !$0.matches(search) } }
            groups.sort(by: sort.precedes)
            var items: [ProcessEntry] = []
            items.reserveCapacity(groups.count)
            for app in groups {
                guard let first = app.processes.first else { continue }
                items.append(ProcessEntry(first, group: app))
                if expandedApps.contains(app.id) {
                    items.append(contentsOf: app.processes.sorted(by: sort.precedes).map { ProcessEntry($0, nested: true) })
                }
            }
            return (items, groups.count)
        }
        // Move indices rather than copying the complete counters during each sort.
        var indices = rows.indices.filter { index in
            if let owner, rows[index].uid != owner { return false }
            return search.isEmpty || rows[index].name.localizedCaseInsensitiveContains(search)
                || String(rows[index].id.pid).contains(search)
        }
        indices.sort { sort.precedes(rows[$0], rows[$1]) }
        return (indices.map { ProcessEntry(rows[$0]) }, indices.count)
    }

    private var order: PageCardOrder {
        PageCardOrder(
            saved: savedOrder,
            cards: [
                PageCard(id: "swap", title: "整机 Swap 已用"),
                PageCard(id: "processes", title: "进程列表"),
            ])
    }

    var body: some View {
        let result = visibleRows()
        let selected = selection.flatMap { key in result.items.first { $0.id == key } }
        let summaryAbove = order.visible.first?.id == "swap"
        VStack(spacing: 0) {
            controls.padding(.horizontal, 26).padding(.vertical, 15)
            SoftDivider()
            if !focus && summaryAbove {
                summary
                SoftDivider()
            }
            columnHeadings.slipstream(.panel)
            SoftDivider()
            table(result.items)
            SoftDivider()
            if let selected {
                selectionDetail(selected)
                SoftDivider()
            } else if focus && !result.items.isEmpty {
                Label(formaText("选中一行，在这里持续查看它的读数。", "Select a row to follow its readings here."),
                      systemImage: "cursorarrow.click")
                    .font(.callout).foregroundStyle(AppPalette.muted)
                    .padding(.horizontal, 26).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .background(AppPalette.accent.opacity(0.06))
                SoftDivider()
            }
            if !focus && !summaryAbove {
                summary
                SoftDivider()
            }
            footer(result.count)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppPalette.paper)
        .onChange(of: byApplication) { selection = nil }
        .onChange(of: selected?.id) { _, id in
            if id == nil { selection = nil }
        }
        .onChange(of: mode, initial: true) { previous, next in
            if previous != next { sort = ProcessSort(column: next.columns[0]) }
            onModeChange(next)
        }
        .onDisappear { onModeChange(.overview) }
    }

    private var summary: some View {
        SwapSummary(reading: snapshot.memory).padding(.horizontal, 26).padding(.vertical, 13)
    }

    private var controls: some View {
        VStack(spacing: 13) {
            HStack(spacing: 12) {
                Picker(tr("监测项目"), selection: $mode) {
                    ForEach(ProcessMode.allCases, id: \.self) { item in Text(tr(item.rawValue)).tag(item) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 450, alignment: .leading).slipstream()
                InfoButton(text: mode.explanation)
                Spacer(minLength: 10)
                HStack(spacing: 7) {
                    Button {
                        searching = true
                    } label: {
                        Image(systemName: "magnifyingglass").foregroundStyle(AppPalette.muted).slipstream(.marker)
                    }.buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                        .accessibilityLabel(tr("搜索名称或 PID")).help(tr("搜索名称或 PID") + " ⌘F")
                    TextField(tr("搜索名称或 PID"), text: $query).textFieldStyle(.plain).focused($searching)
                    if !query.isEmpty {
                        Button {
                            query = ""
                            searching = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain).foregroundStyle(AppPalette.muted)
                        .accessibilityLabel(formaText("清空搜索", "Clear search"))
                    }
                }
                .padding(.horizontal, 10).frame(maxWidth: 286, minHeight: 29)
                .background(AppPalette.wash, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(searching ? AppPalette.accent : AppPalette.rule) }
                .onTapGesture { searching = true }
                .onExitCommand { if query.isEmpty { searching = false } else { query = "" } }
            }
            HStack(spacing: 18) {
                Picker(tr("列表方式"), selection: $byApplication) {
                    Text(tr("按进程")).tag(false)
                    Text(tr("按软件")).tag(true)
                }.labelsHidden().frame(width: 148, alignment: .leading).slipstream()
                Toggle(tr("仅当前用户"), isOn: $currentUserOnly).toggleStyle(.checkbox).slipstream()
                if mode == .network {
                    networkMessage.font(.caption).foregroundStyle(AppPalette.muted).lineLimit(1)
                }
                Spacer()
                if !focus {
                    CardOrderButton(cards: order.visible, canReset: !savedOrder.isEmpty) { ids in
                        savedOrder = ids.map { order.saving($0) } ?? Data()
                    }
                }
            }.font(.callout)
        }
    }

    @ViewBuilder private var networkMessage: some View {
        switch snapshot.networkStatus {
        case .idle, .waiting:
            Text(formaText("正在采样网络速率…", "Sampling network rates…"))
        case .unavailable:
            Text(formaText("暂时无法读取进程网络数据", "Process network data unavailable"))
        case .available:
            EmptyView()
        }
    }

    private var columnHeadings: some View {
        HStack(spacing: 9) {
            sortHeader(.name, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            sortHeader(.pid).frame(width: ProcessSortColumn.pid.width)
            ForEach(mode.columns, id: \.self) { column in
                sortHeader(column).frame(width: column.width)
            }
        }.padding(.horizontal, 26).padding(.vertical, 3).background(AppPalette.wash)
    }

    @ViewBuilder private func table(_ items: [ProcessEntry]) -> some View {
        if snapshot.failed {
            ContentUnavailableView(tr("无法读取进程列表；系统可能限制了访问。"), systemImage: "lock")
        } else if snapshot.sampledAt == nil {
            ProgressView(tr("正在读取进程…")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            ContentUnavailableView {
                Label(formaText("找不到匹配的进程", "No matching processes"), systemImage: "magnifyingglass")
            } actions: {
                Button(formaText("清除筛选", "Clear filters")) {
                    query = ""
                    currentUserOnly = false
                }
            }
        } else {
            processRows(items)
        }
    }

    private func processRows(_ items: [ProcessEntry]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        row(item).slipstream(.panel)
                            .padding(.horizontal, 26)
                            .background(selection == item.id ? AppPalette.selected : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selection = item.id
                                tableFocused = true
                            }
                            .contextMenu { actions(item) }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(selection == item.id ? [.isSelected, .isButton] : .isButton)
                            .accessibilityAction { selection = item.id }
                            .accessibilityActions { actions(item) }
                            .id(item.id)
                    }
                }
            }
            .focusable().focused($tableFocused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .home, .end, .leftArrow, .rightArrow, .return, .escape]) { press in
                handle(press, items, proxy)
            }
            .onCopyCommand {
                guard let item = items.first(where: { $0.id == selection }) else { return [] }
                return [NSItemProvider(object: item.title as NSString)]
            }
            .onChange(of: sort) { _, _ in
                if let first = items.first { proxy.scrollTo(first.id, anchor: .top) }
            }
            .onChange(of: selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: query) { _, _ in
                if let first = items.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }

    private func handle(_ press: KeyPress, _ items: [ProcessEntry], _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let current = items.firstIndex(where: { $0.id == selection })
        let index: Int
        switch press.key {
        case .home: index = items.startIndex
        case .end: index = items.count - 1
        case .upArrow:
            index = press.modifiers.contains(.command) ? 0 : max((current ?? items.count) - 1, 0)
        case .downArrow:
            index = press.modifiers.contains(.command) ? items.count - 1 : min((current ?? -1) + 1, items.count - 1)
        case .leftArrow, .rightArrow, .return:
            guard let current else { return .ignored }
            if let group = items[current].group {
                let expanded = expandedApps.contains(group.id)
                if press.key == .return || (press.key == .leftArrow && expanded) || (press.key == .rightArrow && !expanded) {
                    toggle(group.id)
                    return .handled
                }
                guard expanded && press.key == .rightArrow && current + 1 < items.count else { return .ignored }
                index = current + 1
            } else if press.key == .leftArrow, items[current].nested,
                let parent = items[..<current].lastIndex(where: { !$0.nested })
            {
                index = parent
            } else {
                return .ignored
            }
        case .escape:
            selection = nil
            return .handled
        default: return .ignored
        }
        selection = items[index].id
        proxy.scrollTo(items[index].id)
        return .handled
    }

    private func toggle(_ id: String) {
        if expandedApps.contains(id) { expandedApps.remove(id) } else { expandedApps.insert(id) }
    }

    @ViewBuilder private func actions(_ item: ProcessEntry) -> some View {
        Button(formaText("复制名称", "Copy name")) { copy(item.title) }
        if let group = item.group {
            let expanded = expandedApps.contains(group.id)
            Button(expanded ? formaText("收起进程", "Collapse processes") : formaText("展开进程", "Expand processes")) {
                toggle(group.id)
            }
        } else {
            Button(formaText("复制 PID", "Copy PID")) { copy(String(item.process.id.pid)) }
            if let path = item.process.executablePath {
                Button(formaText("复制可执行文件路径", "Copy executable path")) { copy(path) }
            }
        }
    }

    private func row(_ item: ProcessEntry) -> some View {
        HStack(spacing: 9) {
            HStack(spacing: 7) {
                if let app = item.group {
                    let expanded = expandedApps.contains(app.id)
                    Button {
                        toggle(app.id)
                        selection = item.id
                        tableFocused = true
                    } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 29)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(app.name).accessibilityValue(tr(expanded ? "已展开" : "已折叠"))
                }
                ProcessIcon(process: item.process)
                Text(item.title).fontWeight(item.group == nil ? .regular : .medium)
                    .help(item.title).lineLimit(1).truncationMode(.middle)
            }.padding(.leading, item.nested ? 27 : 0).frame(maxWidth: .infinity, alignment: .leading)
            Text(
                item.group.map { String($0.processes.count) } ?? ((item.nested ? "PID " : "") + String(item.process.id.pid))
            )
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(width: ProcessSortColumn.pid.width, alignment: .trailing)
            ForEach(mode.columns, id: \.self) { column in
                let value = item.display(column)
                Text(value).fontWeight(sort.column == column ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.72)
                    .frame(width: column.width, alignment: .trailing)
                    .help(value.hasSuffix("*") ? tr("星号表示使用驻留内存") : tr(column.title) + "  " + value)
            }
        }.font(.system(size: 12)).monospacedDigit().frame(minHeight: 33)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func selectionDetail(_ item: ProcessEntry) -> some View {
        HStack(spacing: 16) {
            ProcessIcon(process: item.process)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(
                    item.group.map { countLabel($0.processes.count) }
                        ?? "PID \(item.process.id.pid)   ·   UID \(item.process.uid)"
                )
                .font(.caption).foregroundStyle(AppPalette.muted)
            }
            Spacer(minLength: 0)
            ForEach(mode.columns, id: \.self) { field in
                VStack(alignment: .trailing, spacing: 4) {
                    Text(tr(field.title)).font(.caption).foregroundStyle(AppPalette.muted)
                    Text(item.display(field)).font(.callout.weight(.medium)).monospacedDigit()
                }.fixedSize()
            }
            Menu {
                actions(item)
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 21)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(formaText("进程操作", "Process actions"))
            Button {
                selection = nil
            } label: {
                Image(systemName: "xmark.circle")
            }
            .buttonStyle(.plain).accessibilityLabel(tr("关闭"))
        }.padding(.horizontal, 26).padding(.vertical, 12)
            .background(AppPalette.accent.opacity(0.06)).textSelection(.enabled)
    }

    private func countLabel(_ count: Int, applications: Bool = false) -> String {
        let unit = applications ? "个软件／后台服务" : "个进程"
        if count == 1 && AppLocalization.language == .english {
            return applications ? "1 application / background service" : "1 process"
        }
        return "\(count) " + tr(unit)
    }

    private func footer(_ count: Int) -> some View {
        HStack(spacing: 9) {
            Text(countLabel(count, applications: byApplication)).fontWeight(.medium)
            InfoButton(
                text: byApplication
                    ? "每 2 秒更新。按应用包和同用户父进程归组，搜索保留整组。共享内存可能重复计算。≥ 表示部分合计，— 表示等待采样或数据不可用。"
                    : "仅在此页每 2 秒更新。— 表示等待采样或数据不可用。")
            Spacer()
            Text(tr("点击列标题排序"))
            if let date = snapshot.sampledAt { Text(date, style: .time).monospacedDigit() }
        }.font(.callout).foregroundStyle(AppPalette.muted)
            .padding(.horizontal, 26).padding(.vertical, 10)
    }

    private func sortHeader(_ column: ProcessSortColumn, alignment: Alignment = .trailing) -> some View {
        let title =
            byApplication && column == .pid
            ? "成员数"
            : mode == .swap && column == .memoryChange ? "内存净变化" : column.title
        return Button {
            sort.select(column)
        } label: {
            HStack(spacing: 4) {
                Text(tr(title)).lineLimit(1).minimumScaleFactor(0.72)
                if sort.column == column {
                    Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold)).accessibilityHidden(true)
                }
            }.font(.system(size: 12, weight: .semibold))
                .foregroundStyle(sort.column == column ? AppPalette.accentText : AppPalette.muted)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: alignment).contentShape(Rectangle())
        }.buttonStyle(SubtlePressButtonStyle()).accessibilityLabel(tr(title))
            .accessibilityValue(sort.column == column ? tr(sort.ascending ? "升序" : "降序") : tr("未排序"))
            .help(tr("点击排序，再次点击反转顺序"))
    }
}

struct SwapSummary: View {
    let reading: MemoryReading
    var body: some View {
        HStack(spacing: 16) {
            field("整机 Swap 已用", bytes(reading.swapUsed))
            rule
            field("已分配空间", bytes(reading.swapAllocated))
            rule
            field("Swap 换入", rate(reading.swapIn))
            rule
            field("Swap 换出", rate(reading.swapOut))
        }.help(tr("已分配空间随系统需求调整。换入和换出按内存页大小折算，实际磁盘传输量会受压缩影响。"))
    }
    private var rule: some View { Rectangle().fill(AppPalette.rule).frame(width: 1, height: 29) }
    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr(label)).font(.callout).foregroundStyle(AppPalette.muted)
            Text(value).font(.system(size: 19, weight: .medium)).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .slipstream()
    }
}
