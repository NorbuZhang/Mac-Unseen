// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

struct TrackpadView: View {
    @EnvironmentObject private var store: SensorStore
    @State private var held: [TrackpadTouch]?
    @State private var showGrid = true
    @State private var selectedID: Int32?

    private var surface: String {
        let info = store.trackpadDetails
        let w = info.surfaceWidth
        let h = info.surfaceHeight
        guard (1...100_000).contains(w), (1...100_000).contains(h) else { return "—" }
        let scale = max(w, h) >= 1000 ? 100.0 : 1.0
        let width = Double(w) / scale
        let height = Double(h) / scale
        guard (30...300).contains(width), (30...300).contains(height) else { return "—" }
        return "\(format(width, digits: 1)) × \(format(height, digits: 1)) mm"
    }

    var body: some View {
        let touches = held ?? store.displayedTrackpadTouches
        Page(section: .trackpad, title: "触控板", subtitle: "位置、压力和电容数据；压力单位为未经物理标定的相对值") {
            if store.trackpadAvailable {
                let touchSurface = FocusChapter("canvas", formaText("触摸面板", "Touch surface"), "hand.draw",
                                                value: String(touches.count))
                Card(title: "实时触摸面板", symbol: "hand.draw", tint: AppPalette.accent) {
                    HStack(spacing: 16) {
                        Toggle(formaText("坐标网格", "Grid"), isOn: $showGrid).toggleStyle(.checkbox)
                        Spacer()
                        Button {
                            held = held == nil ? store.displayedTrackpadTouches : nil
                            selectedID = nil
                        } label: {
                            Label(
                                held == nil ? formaText("定格触点", "Freeze touches") : formaText("恢复实时", "Resume live"),
                                systemImage: held == nil ? "pause" : "play.fill")
                        }
                        .keyboardShortcut("f", modifiers: [.command, .shift])
                        .disabled(held == nil && touches.isEmpty)
                        .help(formaText("按 ⇧⌘F 定格当前触点，曲线继续采样。", "Press ⇧⌘F to hold the contacts. Chart sampling continues."))
                    }.font(.callout).slipstream(.panel)
                    TouchField(touches: touches, selected: $selectedID, grid: showGrid)
                        .frame(height: 232).slipstream(.panel)
                }.pageCard("canvas", "实时触摸面板", compact: true, chapter: touchSurface)

                Card(
                    title: "当前触点", symbol: "scope", tint: AppPalette.accent,
                    info: "压力是触控板报告的相对按压强度；接触密度是驱动根据手指接触面积和电容分布计算的内部相对值。两者都没有公开的物理单位，适合观察同一次触摸中的相对变化，不能直接换算成重量或压强。"
                ) {
                    if touches.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "hand.tap").font(.system(size: 32, weight: .light)).foregroundStyle(
                                AppPalette.accentText)
                            Text(tr("等待触控板输入")).font(.headline)
                            Text(
                                formaText(
                                    "触摸触控板，按 ⇧⌘F 定格位置与压力。", "Touch the trackpad. Press ⇧⌘F to hold positions and pressure.")
                            )
                            .font(.callout).foregroundStyle(AppPalette.muted).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, minHeight: 235).slipstream()
                    } else {
                        HStack {
                            Text(held != nil ? formaText("已定格", "Frozen") : formaText("实时", "Live"))
                                .foregroundStyle(held != nil ? AppPalette.brandAmber : AppPalette.accentText)
                            Spacer()
                            Text(formaText("位置", "Position") + "  X · Y").foregroundStyle(AppPalette.muted)
                        }.font(.caption.weight(.medium))
                        TrackpadContactGrid(touches: touches, selection: $selectedID).slipstream(.panel)
                    }
                }.pageCard("touches", "当前触点", compact: true, chapter: touchSurface)

                Card(
                    title: "当前读数", symbol: "waveform", tint: AppPalette.accent,
                    info: "这是触控板报告的内部相对压力，不是牛顿或克。它适合比较同一根手指按得更轻还是更重，但不同手指、接触面积和触点位置都会影响数值。只有经过已知重量校准后，实验性电子秤功能才可能换算成克。"
                ) {
                    if held != nil {
                        Text(formaText("以下数据来自定格时刻，压力曲线仍实时更新。", "Values below are frozen. The pressure chart is live."))
                            .foregroundStyle(AppPalette.accentText).font(.callout)
                    }
                    AdaptiveMetricLayout(minimumWidth: 165, spacing: 15) {
                        SensorReadout(title: tr("触点数"), value: String(touches.count))
                        SensorReadout(
                            title: tr("最大压力"), value: format(touches.map(\.pressure).max() ?? 0, digits: 3), unit: tr("相对值"),
                            info: "当前所有触点中最大的原始压力值。它没有公开的物理单位，只能用于观察相对变化，不能直接解释为重量。")
                        SensorReadout(
                            title: tr("总电容"), value: format(touches.reduce(0) { $0 + $1.total }, digits: 3),
                            info: "触控板对所有触点报告的电容总量。手指接触面积、皮肤状态和压力都会影响它，因此它常与压力一起用于判断接触强弱。")
                    }
                }.pageCard("reading", "当前读数", chapter: touchSurface)
                Card(title: "压力趋势（相对值）", symbol: "chart.xyaxis.line", tint: AppPalette.brandLavender) {
                    TrendGraph(series: store.series(.trackpad), tint: AppPalette.brandLavender)
                }.pageCard("pressure", "压力趋势（相对值）", chapter: FocusChapter(
                    "pressure", formaText("压力趋势", "Pressure"), "waveform.path", chart: .trackpad, tint: AppPalette.brandLavender))
                Card(title: "设备信息", symbol: "rectangle.and.hand.point.up.left", tint: AppPalette.accent) {
                    AdaptiveMetricLayout(minimumWidth: 165, spacing: 15) {
                        MetricTile(
                            name: "感应表面", value: surface,
                            info: "触控板私有接口返回的是百分之一毫米量级的整数，例如 12480 × 7680 对应约 124.8 × 76.8 mm。这里换算后显示感应区域的近似物理尺寸；它不是屏幕像素，也不是触点使用的 0–1 归一化坐标。"
                        )
                        MetricTile(
                            name: "传感阵列",
                            value: "\(store.trackpadDetails.sensorRows) × \(store.trackpadDetails.sensorColumns)",
                            info: "触控板内部电容感应网格的行数与列数。系统结合多个感应单元的变化，估算手指位置、接触面积、移动方向和触摸强弱。"
                        )
                        MetricTile(
                            name: "原始数据流", value: store.trackpadDetails.running ? "可读取" : "不可用",
                            info: "表示应用是否已成功连接触控板的原始多点数据流。可读取时能获得触点位置、接触面积和内部相对压力。不同 MacBook 的结构并不完全相同，例如 MacBook Neo 使用机械式多点触控板，因此这里不把数据流等同于 Force Touch。"
                        )
                    }
                }.pageCard(FocusChapter("device", "设备信息", "cpu", value: surface))
            } else {
                ContentUnavailableView(
                    tr("触控板不可用"), systemImage: "hand.raised.slash",
                    description: Text(tr("没有找到可由 MultitouchSupport 访问的内置触控板。")))
                    .slipstream(.panel)
            }
        }
        .onChange(of: touches.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
        }
    }
}

struct SensorReadout: View {
    let title: String
    let value: String
    var unit: String = ""
    var info: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.callout).foregroundStyle(AppPalette.muted)
                if let info { InfoButton(text: info, context: title) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(.system(size: 28, weight: .medium)).monospacedDigit().tracking(-0.7)
                if !unit.isEmpty { Text(unit).font(.callout).foregroundStyle(AppPalette.muted) }
            }.lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading).slipstream()
    }
}

struct TrackpadContactGrid: View {
    let touches: [TrackpadTouch]
    @Binding var selection: Int32?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // Four contacts are easier to compare in two equal rows.
            if touches.count >= 3 && touches.count != 4 {
                grid(columns: 3).frame(minWidth: 3 * 112 + 2 * 8)
            }
            grid(columns: touches.count > 1 ? 2 : 1)
        }
    }

    private func grid(columns: Int) -> some View {
        let column = GridItem(.flexible(minimum: 0), spacing: 8)
        return LazyVGrid(columns: Array(repeating: column, count: columns), spacing: 8) {
            ForEach(touches) { touch in
                Button {
                    selection = selection == touch.id ? nil : touch.id
                } label: {
                    ContactTile(touch: touch, selected: selection == touch.id)
                }
                .buttonStyle(FormaPress(radius: 8))
                .accessibilityAddTraits(selection == touch.id ? .isSelected : [])
            }
        }
    }
}

private struct ContactTile: View {
    let touch: TrackpadTouch
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("#\(touch.id)").foregroundStyle(AppPalette.accentText).bold()
                Spacer(minLength: 0)
                Text(touch.stateName).foregroundStyle(AppPalette.muted)
            }
            Text(format(touch.x, digits: 3) + " · " + format(touch.y, digits: 3))
                .font(.callout.weight(.medium))
            reading(tr("压力"), touch.pressure)
            reading(formaText("接触密度", "Density"), touch.density)
        }
        .font(.caption).monospacedDigit().foregroundStyle(AppPalette.ink)
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(8)
        .background(selected ? AppPalette.accent.opacity(0.15) : AppPalette.tileFill,
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private func reading(_ name: String, _ value: Double) -> some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(AppPalette.muted)
            Spacer(minLength: 0)
            Text(format(value, digits: 3))
        }
    }
}

private struct TouchField: View {
    let touches: [TrackpadTouch]
    @Binding var selected: Int32?
    let grid: Bool
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 17).fill(AppPalette.wash)
                    .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(AppPalette.muted.opacity(0.4), lineWidth: 1) }
                if grid {
                    Canvas { context, size in
                        for x in 1..<24 {
                            for y in 1..<14 {
                                let r = (x % 6 == 0 || y == 7) ? 1.25 : 0.7
                                let point = CGRect(
                                    x: size.width * Double(x) / 24 - r, y: size.height * Double(y) / 14 - r, width: 2 * r,
                                    height: 2 * r)
                                context.fill(Path(ellipseIn: point), with: .color(AppPalette.muted.opacity(0.28)))
                            }
                        }
                    }.accessibilityHidden(true)
                }
                ForEach(touches) { touch in
                    let chosen = selected == touch.id
                    let color = chosen ? AppPalette.brandAmber : AppPalette.accent
                    let d = max(36, min(90, 34 + touch.majorAxis * 210 + touch.pressure * 18))
                    Button {
                        selected = chosen ? nil : touch.id
                    } label: {
                        ZStack {
                            Circle().fill(color.opacity(0.17)).stroke(color.opacity(0.5), lineWidth: 1)
                            Circle().fill(color).frame(width: 28, height: 28)
                            Text("\(touch.id)").font(.caption.bold()).foregroundStyle(.white)
                        }.frame(width: d, height: d)
                    }.buttonStyle(.plain)
                        .accessibilityLabel("#\(touch.id)  " + tr("压力") + " " + format(touch.pressure, digits: 3))
                        .position(x: min(w - 15, max(15, w * touch.x)), y: min(h - 15, max(15, h * (1 - touch.y))))
                }
            }.clipShape(RoundedRectangle(cornerRadius: 17))
        }
    }
}
