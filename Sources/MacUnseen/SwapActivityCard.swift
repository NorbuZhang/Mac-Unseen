import SwiftUI

struct SwapActivityCard: View {
    let reading: PerformanceReading
    let history: SwapHistory
    let onWindowChange: @MainActor @Sendable (SwapWindow) -> Void

    private var share: String {
        guard let value = reading.memory.swapCounters?.writeShare(diskBytes: reading.diskWrittenSinceBoot) else { return "—" }
        if value > 0 && value < 0.01 { return "< 0.01%" }
        return format(value, digits: 2) + "%"
    }

    var body: some View {
        let memory = reading.memory
        Card(title: "Swap 读写", symbol: "arrow.up.arrow.down", tint: .blue,
             info: "整机换入和换出按系统页计数折算。写入占比为本次开机累计换出量除以当前可见磁盘驱动累计写入量。设备变动和计数重置会影响估算。") {
            HStack(spacing: 14) {
                rateLabel("换入读取", memory.swapIn, .blue, dashed: false)
                rateLabel("换出写入", memory.swapOut, .orange, dashed: true)
                Spacer(minLength: 0)
                Picker(tr("曲线时间范围"), selection: Binding(get: { history.window }, set: onWindowChange)) {
                    ForEach(SwapWindow.allCases, id: \.self) { scale in
                        Text(tr(scale.title)).tag(scale)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 314)
            }
            SwapGraph(history: history)
            SoftDivider()
            HStack(spacing: 16) {
                summary("开机以来累计读取", formatMonitoredBytes(memory.swapCounters?.bytesIn))
                summary("开机以来累计写入", formatMonitoredBytes(memory.swapCounters?.bytesOut))
                summary("占磁盘写入量（估算）", share)
            }
            Text(tr("仅在内存中保留所选时长的样本。缩短范围会立即清除较早的数据，调长后从当前记录继续积累。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rateLabel(_ label: String, _ value: Double?, _ color: Color, dashed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Path { line in
                    line.move(to: CGPoint(x: 0, y: 3))
                    line.addLine(to: CGPoint(x: 17, y: 3))
                }.stroke(color, style: StrokeStyle(lineWidth: 2.5, dash: dashed ? [5, 3] : []))
                    .frame(width: 17, height: 6)
                Text(tr(label)).font(.caption).foregroundStyle(.secondary)
            }
            Text(MenuReading.rate(value)).font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }.frame(minWidth: 95, idealWidth: 128, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func summary(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr(label)).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

private struct SwapGraph: View {
    let history: SwapHistory
    private var window: SwapWindow { history.window }
    @State private var hover: Double?

    var body: some View {
        let points = history.points
        let end = points.last?.date ?? Date()
        let duration = Double(window.rawValue)
        let start = end.addingTimeInterval(-duration)
        let peak = points.reduce(0.0) { max($0, $1.read ?? 0, $1.write ?? 0) }
        let ceiling = max(1024, pow(2.0, ceil(log2(max(1, peak)))))
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(MenuReading.rate(ceiling))
                    Spacer()
                    Text(MenuReading.rate(ceiling / 2))
                    Spacer()
                    Text("0 B/s")
                }.frame(width: 78, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.75)
                GeometryReader { proxy in
                    let width = max(1, proxy.size.width)
                    Canvas { context, size in
                        let height = max(1, size.height - 14)
                        for level in [0.0, 0.5, 1.0] {
                            var line = Path()
                            let y = 7 + level * height
                            line.move(to: CGPoint(x: 0, y: y))
                            line.addLine(to: CGPoint(x: size.width, y: y))
                            context.stroke(line, with: .color(.secondary.opacity(0.2)), lineWidth: 1)
                        }
                        func draw(_ field: KeyPath<SwapPoint, Double?>, color: Color, dashed: Bool) {
                            var line = Path()
                            var previous: SwapPoint?
                            var lastPoint: CGPoint?
                            for point in points {
                                guard let rate = point[keyPath: field] else { previous = nil; continue }
                                let position = CGPoint(x: point.date.timeIntervalSince(start) / duration * (size.width - 4) + 2,
                                                       y: 7 + height * (1 - rate / ceiling))
                                if let previous, ChartContinuity.connects(previous.date, point.date, from: previous.cadence, to: point.cadence) {
                                    line.addLine(to: position)
                                } else {
                                    line.move(to: position)
                                    context.fill(Path(ellipseIn: CGRect(x: position.x - 1.5, y: position.y - 1.5, width: 3, height: 3)),
                                                 with: .color(color))
                                }
                                previous = point
                                lastPoint = position
                            }
                            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round, dash: dashed ? [6, 3] : []))
                            if let p = lastPoint, previous?.date == end {
                                context.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)), with: .color(color))
                            }
                        }
                        draw(\.read, color: .blue, dashed: false)
                        draw(\.write, color: .orange, dashed: true)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location): hover = min(1, max(0, (location.x - 2) / max(1, width - 4)))
                        case .ended: hover = nil
                        }
                    }
                    if let hover, let point = nearest(points, to: start.addingTimeInterval(hover * duration)) {
                        let x = point.date.timeIntervalSince(start) / duration * (width - 4) + 2
                        Rectangle().fill(.secondary.opacity(0.5)).frame(width: 1).offset(x: x)
                            .allowsHitTesting(false)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(point.date.formatted(date: .omitted, time: .standard)).fontWeight(.semibold)
                            Text(tr("换入读取") + "  " + MenuReading.rate(point.read))
                            Text(tr("换出写入") + "  " + MenuReading.rate(point.write))
                        }.padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                            .offset(x: x > width / 2 ? x - 168 : x + 10, y: 8)
                            .allowsHitTesting(false)
                    }
                }
            }.frame(height: 148)
            HStack {
                Text(start.formatted(date: .omitted, time: .standard))
                Spacer()
                Text(start.addingTimeInterval(duration / 2).formatted(date: .omitted, time: .standard))
                Spacer()
                Text(end.formatted(date: .omitted, time: .standard))
            }.padding(.leading, 88)
        }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("Swap 读写") + " · " + tr(window.title))
            .accessibilityValue(MenuReading.rate(points.last?.read) + " / " + MenuReading.rate(points.last?.write))
    }

    private func nearest(_ points: [SwapPoint], to time: Date) -> SwapPoint? {
        var low = points.startIndex, high = points.endIndex
        while low < high {
            let mid = (low + high) / 2
            if points[mid].date < time { low = mid + 1 } else { high = mid }
        }
        let candidates = [low - 1, low].filter { points.indices.contains($0) }.map { points[$0] }
        guard let point = candidates.min(by: { abs($0.date.timeIntervalSince(time)) < abs($1.date.timeIntervalSince(time)) }),
              abs(point.date.timeIntervalSince(time)) <= max(1.25, Double(point.cadence) * 0.55) else { return nil }
        return point
    }
}
