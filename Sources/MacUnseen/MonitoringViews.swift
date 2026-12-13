import SwiftUI

private func percentage(_ value: Double?) -> String { value.map { format($0, digits: 1) + "%" } ?? "—" }
func formatMonitoredBytes(_ value: Double?) -> String {
    guard let value, value.isFinite, value >= 0 else { return "—" }
    return value == 0 ? "0 B" : formatBytes(value)
}
private func bytes(_ value: Double?) -> String { formatMonitoredBytes(value) }
private func rate(_ value: Double?) -> String { value.map { bytes($0) + "/s" } ?? "—" }

struct PerformanceView: View {
    @EnvironmentObject private var store: SensorStore
    private var reading: PerformanceReading { store.performance }
    var body: some View {
        Page(section: .performance, title: "实时性能", subtitle: "CPU、GPU、内存与实时传输速率", showsRefresh: true) {
            Text(tr("实时读数每秒更新。曲线间隔和保留量可在设置中调整。"))
                .font(.caption).foregroundStyle(.secondary)
            Card(title: "CPU", symbol: "cpu", tint: .blue,
                 info: "整机 CPU 占用以所有逻辑核心合计为 100%，由相邻两次计数差值计算。系统负载是等待或正在执行的任务数量，不是 CPU 百分比。") {
                Text(store.system.chipName).font(.headline).textSelection(.enabled)
                HStack(alignment: .firstTextBaseline) {
                    Text(percentage(reading.cpu)).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                TrendGraph(series: store.series(.cpu), tint: .blue)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96))], spacing: 10) {
                    ForEach(reading.cores.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("CPU \(index + 1)")
                                Spacer()
                                Text(percentage(reading.cores[index]))
                            }.font(.caption).monospacedDigit()
                            ProgressView(value: (reading.cores[index] ?? 0) / 100).tint(.blue)
                        }
                    }
                }
                MetricGrid(metrics: zip(["1 分钟负载", "5 分钟负载", "15 分钟负载"], reading.loadAverages).map {
                    Metric(name: $0, value: format($1, digits: 2))
                }, tint: .blue)
            Text(tr("负载是可运行任务数的时间平均值。1、5、15 分钟分别反映短期到长期趋势。例如 1 分钟值高于 15 分钟值，表示近期负载上升。")).font(.caption).foregroundStyle(.secondary)
                SoftDivider()
                ProcessorSpecificationsView(identity: store.systemIdentity).equatable()
            }
            .pageCard("cpu", "CPU")
            MemoryMonitoringCard(reading: reading.memory, history: store.memoryPressureHistory,
                                 pageBytes: store.systemIdentity.pageBytes, reports: store.systemReports)
            .pageCard("memory", "内存")
            Card(title: "GPU", symbol: "square.3.layers.3d", tint: .green,
                 info: "GPU 占用来自驱动报告。不同机型和系统版本提供的项目可能不同；未提供的字段显示 —。GPU 分配内存属于系统内存的一部分，不应再次加到整机内存占用中。") {
                if reading.gpus.isEmpty {
                    Text(tr("当前驱动未提供 GPU 占用数据。")) .foregroundStyle(.secondary)
                }
                ForEach(reading.gpus) { gpu in
                    Text(gpu.name).font(.headline)
                    MetricGrid(metrics: [
                        Metric(name: "GPU 占用", value: percentage(gpu.utilization)),
                        Metric(name: "渲染器占用", value: percentage(gpu.renderer)),
                        Metric(name: "分块器占用", value: percentage(gpu.tiler)),
                        Metric(name: "GPU 分配内存", value: bytes(gpu.allocatedMemory)),
                    ], tint: .green)
                }
                TrendGraph(series: store.series(.gpu), tint: .green)
                InlineSystemReport(reports: store.systemReports, id: "SPDisplaysDataType",
                    excluding: reading.gpus.isEmpty ? [] : ["Chipset Model"])
            }
            .pageCard("gpu", "GPU")
            Card(title: "实时读写与网络", symbol: "arrow.up.arrow.down", tint: .orange,
                 info: "速率由累计字节数的差值除以实际采样间隔得到。磁盘统计存储驱动的底层 I/O；网络统计活动的 en 系列物理接口，包括局域网流量，排除回环和 VPN 隧道以避免重复计数。它不是网速测试。") {
                MetricGrid(metrics: [
                    Metric(name: "磁盘读取", value: rate(reading.diskRead)),
                    Metric(name: "磁盘写入", value: rate(reading.diskWrite)),
                    Metric(name: "网络接收", value: rate(reading.networkReceive)),
                    Metric(name: "网络发送", value: rate(reading.networkSend)),
                ], tint: .orange)
                TrendGraph(series: store.series(.disk), tint: .orange)
                SoftDivider()
                TrendGraph(series: store.series(.network), tint: .teal)
            }
            .pageCard("io", "实时读写与网络")
        }
    }
}

enum ProcessMode: String, CaseIterable {
    case overview = "总览", gpu = "GPU", disk = "磁盘", memory = "内存", swap = "Swap"

    var columns: [ProcessSortColumn] {
        switch self {
        case .overview: [.cpu, .gpu, .memory, .diskRead, .diskWrite]
        case .gpu: [.gpu, .gpuSeconds, .cpu, .memory]
        case .disk: [.diskRead, .diskWrite, .totalRead, .totalWrite]
        case .memory: [.memory, .memoryChange, .virtualSize, .pageIns]
        case .swap: [.swapIn, .totalSwapIn, .memory, .memoryChange]
        }
    }

    var explanation: String {
        switch self {
        case .swap: "换入按进程从 Swap 恢复的内存页大小计算，累计量从进程启动时算起。压缩和预读会使它与整机磁盘读取量不同。"
        case .gpu: "GPU 占用按显卡驱动记录的执行时间估算，并行任务合计可能超过 100%。GPU 时间仅累计仍在连接的客户端，驱动未报告时显示 —。"
        case .overview: "CPU 100% 代表一个逻辑核心。内存显示物理占用，星号表示改用驻留内存。"
        case .disk: "速率按实际间隔计算。累计量从各进程启动时算起，只计当前成员。缓存和延迟写入会影响磁盘计数。"
        case .memory: "净变化显示每秒增减的内存占用，无法反映 RAM 读写带宽。虚拟地址空间包含预留和映射区域。页面调入也包括文件，不能据此推算进程的 Swap 用量。"
        }
    }
}

private extension ProcessSortColumn {
    var width: CGFloat {
        switch self {
        case .cpu, .gpu: 60
        case .diskRead, .diskWrite: 90
        case .pid: 64
        case .memoryChange: 105
        case .pageIns: 88
        default: 98
        }
    }

    func display(_ value: Double?) -> String {
        guard let value else { return "—" }
        switch self {
        case .cpu, .gpu: return percentage(value)
        case .gpuSeconds: return format(value, digits: 2) + " s"
        case .diskRead, .diskWrite, .swapIn: return rate(value)
        case .memoryChange: return (value > 0 ? "+" : value < 0 ? "−" : "") + rate(abs(value))
        case .pageIns: return format(value, digits: 1) + tr(" 次/秒")
        default: return bytes(value)
        }
    }
}

struct ProcessesView: View {
    @EnvironmentObject private var store: SensorStore
    var body: some View {
        ProcessList(snapshot: store.processSnapshot)
    }
}

struct ProcessList: View {
    let snapshot: ProcessSnapshot
    @State private var mode: ProcessMode
    @State private var query = ""
    @State private var sort = ProcessSort()
    @State private var currentUserOnly = false
    @State private var byApplication = false
    @State private var expandedApps: Set<String> = []

    init(snapshot: ProcessSnapshot, mode: ProcessMode = .overview, byApplication: Bool = false) {
        self.snapshot = snapshot
        _mode = State(initialValue: mode)
        _byApplication = State(initialValue: byApplication)
        _sort = State(initialValue: ProcessSort(column: mode.columns[0]))
    }

    private var eligible: [ProcessReading] { snapshot.rows.filter { !currentUserOnly || $0.uid == getuid() } }
    private var rows: [ProcessReading] {
        eligible.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.id.pid).contains(query) }
            .sorted(by: sort.precedes)
    }
    private var apps: [ApplicationProcessGroup] {
        ApplicationProcessGroup.group(eligible).filter { $0.matches(query) }.sorted(by: sort.precedes)
    }
    var body: some View {
        // Filter/group/sort once for this update; the count and list share it.
        let rows = byApplication ? [] : self.rows
        let apps = byApplication ? self.apps : []
        Page(section: .processes, title: "进程", subtitle: "按软件或进程查看 CPU、GPU、内存和磁盘活动") {
            SwapSummary(reading: snapshot.memory)
            .pageCard("swap", "整机 Swap 已用")
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Picker(tr("列表方式"), selection: $byApplication) {
                        Text(tr("按进程")).tag(false)
                        Text(tr("按软件")).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 220, alignment: .leading)
                    Spacer()
                    Picker(tr("监测项目"), selection: $mode) {
                        ForEach(ProcessMode.allCases, id: \.self) { item in
                            Text(tr(item.rawValue)).tag(item)
                        }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 376)
                        .onChange(of: mode) { _, newMode in
                            sort = ProcessSort(column: newMode.columns[0])
                        }
                }
                HStack(spacing: 16) {
                    TextField(tr("搜索名称或 PID"), text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                    Toggle(tr("仅当前用户"), isOn: $currentUserOnly)
                    Spacer(minLength: 0)
                    Text(tr("点击列标题排序")).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr(mode.explanation))
                    Text(tr(byApplication
                        ? "每 2 秒更新。按应用包和同用户父进程归组，搜索保留整组。共享内存可能重复计算。≥ 表示部分合计，— 表示等待采样或数据不可用。"
                        : "仅在此页每 2 秒更新。— 表示等待采样或数据不可用。"))
                }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if snapshot.failed {
                    Text(tr("无法读取进程列表；系统可能限制了访问。")).foregroundStyle(.secondary)
                } else if snapshot.sampledAt == nil {
                    ProgressView(tr("正在读取进程…"))
                } else {
                    HStack {
                        Text(byApplication ? "\(apps.count) \(tr("个软件／后台服务"))" : "\(rows.count) \(tr("个进程"))")
                        Spacer()
                        if let date = snapshot.sampledAt { Text(date, style: .time).monospacedDigit() }
                    }.font(.caption).foregroundStyle(.secondary)
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            if byApplication {
                                ForEach(apps) { app in
                                    HStack(spacing: 10) {
                                        Button {
                                            if expandedApps.contains(app.id) { expandedApps.remove(app.id) } else { expandedApps.insert(app.id) }
                                        } label: {
                                            HStack(spacing: 7) {
                                                Image(systemName: expandedApps.contains(app.id) ? "chevron.down" : "chevron.right").font(.caption2)
                                                if let member = app.processes.first { SoftwareIcon(process: member) }
                                                Text(app.name).help(app.name).lineLimit(1).truncationMode(.middle)
                                                Spacer(minLength: 0)
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading)
                                            .accessibilityValue(tr(expandedApps.contains(app.id) ? "已展开" : "已折叠"))
                                        Text(String(app.processes.count)).foregroundStyle(.secondary).frame(width: ProcessSortColumn.pid.width, alignment: .trailing)
                                        ForEach(mode.columns, id: \.self) { column in
                                            metricCell(column, value: app.value(for: column), partial: app.isPartial(column),
                                                       fallback: column == .memory && app.usesResidentFallback)
                                        }
                                    }
                                    .font(.system(size: 12)).monospacedDigit().padding(.horizontal, 12).padding(.vertical, 9)
                                    if expandedApps.contains(app.id) {
                                        ForEach(app.processes.sorted(by: sort.precedes)) { process in
                                            processRow(process).padding(.leading, 20).background(.quaternary.opacity(0.3))
                                        }
                                    }
                                    Divider().opacity(0.45)
                                }
                            } else {
                                ForEach(rows) { process in processRow(process); Divider().opacity(0.45) }
                            }
                        } header: {
                            HStack(spacing: 10) {
                                sortHeader(.name, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                                sortHeader(.pid).frame(width: ProcessSortColumn.pid.width)
                                ForEach(mode.columns, id: \.self) { column in
                                    sortHeader(column).frame(width: column.width)
                                }
                            }.padding(.horizontal, 12).padding(.vertical, 4).background(.regularMaterial)
                        }
                    }.background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
                }
            }.pageCard("processes", "进程列表")
        }
    }
    private func processRow(_ process: ProcessReading) -> some View {
        HStack(spacing: 10) {
            SoftwareIcon(process: process)
            Text(process.name).help(process.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Text((byApplication ? "PID " : "") + String(process.id.pid)).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: ProcessSortColumn.pid.width, alignment: .trailing)
            ForEach(mode.columns, id: \.self) { column in
                metricCell(column, value: process.value(for: column),
                           fallback: column == .memory && !process.usesFootprint)
            }
        }.font(.system(size: 12)).monospacedDigit().padding(.horizontal, 12).padding(.vertical, 9)
    }
    private func metricCell(_ column: ProcessSortColumn, value: Double?, partial: Bool = false, fallback: Bool = false) -> some View {
        let text = (partial && value != nil ? "≥ " : "") + column.display(value)
            + (fallback && value != nil ? " *" : "")
        return Text(text).lineLimit(1).minimumScaleFactor(0.75)
            .frame(width: column.width, alignment: .trailing)
            .help(fallback && value != nil ? tr("星号表示使用驻留内存") : tr(column.title) + "  " + text)
    }

    private func sortHeader(_ column: ProcessSortColumn, alignment: Alignment = .trailing) -> some View {
        let title = byApplication && column == .pid ? "成员数"
            : mode == .swap && column == .memoryChange ? "内存净变化" : column.title
        return Button { sort.select(column) } label: {
            HStack(spacing: 5) {
                Text(tr(title)).lineLimit(1).minimumScaleFactor(0.8)
                if sort.column == column {
                    Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold)).accessibilityHidden(true)
                }
            }.font(.system(size: 12, weight: .semibold))
                .foregroundStyle(sort.column == column ? AppPalette.accentText : .secondary)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: alignment).contentShape(Rectangle())
        }.buttonStyle(SubtlePressButtonStyle()).accessibilityLabel(tr(title))
            .accessibilityValue(sort.column == column ? tr(sort.ascending ? "升序" : "降序") : tr("未排序"))
            .help(tr("点击排序，再次点击反转顺序"))
    }
}

struct SwapSummary: View {
    let reading: MemoryReading
    var body: some View {
        HStack(spacing: 12) {
            field("整机 Swap 已用", bytes(reading.swapUsed))
            field("已分配空间", bytes(reading.swapAllocated))
            field("Swap 换入", rate(reading.swapIn))
            field("Swap 换出", rate(reading.swapOut))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        .help(tr("已分配空间随系统需求调整。换入和换出按内存页大小折算，实际磁盘传输量会受压缩影响。"))
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr(label)).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
