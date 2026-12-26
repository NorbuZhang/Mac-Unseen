// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import FanServiceProtocol
import SwiftUI

extension FanMode {
    fileprivate var title: String {
        switch self {
        case .auto: tr("系统自动")
        case .manual: tr("固定转速")
        case .curve: tr("目标温度")
        }
    }
}

struct FanControlCard: View {
    @EnvironmentObject private var store: SensorStore

    var body: some View {
        Card(title: "风扇控制", symbol: "slider.horizontal.3", tint: AppPalette.accent) {
            FanControls(compact: false, visible: store.windowIsVisible)
        }
    }
}

struct FanControls: View {
    @EnvironmentObject private var control: FanControlSession
    @Environment(\.flyingPages) private var flying
    @State private var showingDiagnostics = false
    var compact = true
    var visible = true

    private func columns(for count: Int) -> [GridItem] {
        guard compact else { return [GridItem(.adaptive(minimum: 280), spacing: 20)] }
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
                     count: count > 1 ? 2 : 1)
    }

    private func displayName(_ name: String) -> String {
        guard compact else { return name }
        switch name {
        case "Left Fan": return formaText("左风扇", name)
        case "Right Fan": return formaText("右风扇", name)
        default: return name
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let status = control.status {
                HStack {
                    Text(tr("当前模式")).font(.callout).foregroundStyle(AppPalette.muted)
                    Spacer()
                    Text(status.config.mode.title).foregroundStyle(AppPalette.accentText).fontWeight(.semibold)
                }
                LazyVGrid(columns: columns(for: status.fans.count), spacing: 12) {
                    ForEach(status.fans) { fan in
                        FanReadingLine(
                            name: displayName(fan.name), actual: fan.actualRPM, limit: fan.maxRPM,
                            note: fan.controlPaused == true ? formaText("调速已暂停", "Control paused") : fan.systemOverride
                                ? tr("系统接管")
                                : fan.forced ? tr("目标转速") + "  " + String(Int(fan.targetRPM)) + " RPM" : tr("系统自动"),
                            compact: compact)
                    }
                }
                if status.fans.contains(where: { $0.controlPaused == true }) {
                    Text(formaText("未能持续控制部分风扇，已暂停对它们的调速。点「应用设置」可重试。",
                                   "Control paused for the affected fans. Apply settings to retry."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if status.failsafeActive { Text(tr("温度保护已启用，风扇由服务接管。")).foregroundStyle(.orange) }
                if status.fans.isEmpty {
                    Text(tr("这台 Mac 未报告可控制的风扇。")).foregroundStyle(.secondary)
                } else if !status.canControl {
                    Text(tr("当前风扇服务只提供读数。")).foregroundStyle(.secondary)
                } else {
                    Divider().padding(.vertical, compact ? 1 : 6)
                    VStack(alignment: .leading, spacing: compact ? 8 : 14) {
                        HStack {
                            Text(tr("控制模式")).foregroundStyle(AppPalette.muted)
                            Spacer()
                            if status.config.mode != .auto {
                                Button(tr("恢复系统自动")) { control.apply(.auto) }.buttonStyle(.link)
                            }
                        }
                        Picker(tr("控制模式"), selection: $control.mode) {
                            ForEach(FanMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().controlSize(compact ? .small : .large).slipstream()
                        if control.mode == .manual {
                            HStack {
                                Slider(value: $control.fraction, in: 0...100, step: 1).accessibilityLabel(tr("目标转速"))
                                Text("\(Int(control.fraction))%").monospacedDigit().frame(width: 47, alignment: .trailing)
                            }
                            let targets = ForEach(status.fans) { fan in
                                LabeledContent(displayName(fan.name), value: "\(Int(control.rpm(for: fan))) RPM")
                                    .font(.callout).monospacedDigit()
                            }
                            if compact {
                                LazyVGrid(columns: columns(for: status.fans.count)) { targets }
                            } else {
                                targets
                            }
                        } else if control.mode == .curve {
                            HStack {
                                Slider(value: $control.ceiling, in: 60...95, step: 1).accessibilityLabel(tr("目标温度"))
                                Text("\(Int(control.ceiling)) °C").monospacedDigit().frame(width: 53, alignment: .trailing)
                            }
                        }
                        HStack {
                            Button(tr("一键满转")) { control.applyFullSpeed() }
                                .disabled(status.fullSpeedTargets == nil)
                            Spacer()
                            if control.busy { ProgressView().controlSize(.small) }
                            Button(tr("应用设置")) { control.apply(control.mode) }.buttonStyle(.borderedProminent)
                                .disabled(control.mode == .manual && status.fullSpeedTargets == nil)
                        }
                    }.disabled(control.busy)
                    Text(tr("设置由风扇服务保存，退出 Mac Unseen 后仍会生效。")).font(.caption).foregroundStyle(.secondary)
                }
                if !compact && !flying {
                    HStack(spacing: 12) {
                        Text(formaText("风扇服务 ", "Fan service ") + status.version)
                            .font(.callout).foregroundStyle(AppPalette.muted)
                        if status.hasFanServiceUpdate {
                            Button(formaText("更新风扇服务", "Update fan service")) { control.enableService() }
                                .disabled(control.busy)
                                .help(formaText("需要管理员授权，已保存的调速设置会保留。", "Requires administrator approval. Saved fan settings are kept."))
                        }
                        Spacer()
                        Button(formaText("转速诊断", "Check fan speeds")) { showingDiagnostics = true }
                            .popover(isPresented: $showingDiagnostics) { FanDiagnosticView(status: status) }
                    }
                    if let message = control.installMessage { Text(message).font(.caption) }
                }
            } else if !control.didRead {
                ProgressView().controlSize(.small)
            } else if control.readOnlySpeeds?.fanCount == 0 {
                Text(tr("这台 Mac 未报告可控制的风扇。")).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: columns(for: control.readOnlySpeeds?.speeds.count ?? 0), spacing: 12) {
                    ForEach(control.readOnlySpeeds?.speeds ?? []) { fan in
                        FanReadingLine(
                            name: tr("风扇") + " \(fan.index)", actual: fan.rpm, limit: nil,
                            note: formaText("只读", "Read only"), compact: compact)
                    }
                }
                Text(tr("首次启用需要管理员授权，在本机安装随应用提供的风扇服务。")).foregroundStyle(.secondary)
                Button(tr(control.busy ? "正在启用…" : "启用风扇控制")) { control.enableService() }
                    .buttonStyle(.borderedProminent).controlSize(compact ? .regular : .large)
                    .disabled(control.busy)
                if let installMessage = control.installMessage { Text(installMessage).font(.caption) }
            }
            if let errorText = control.errorText { Text(errorText).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: visible) {
            // MenuBarMonitor owns the popover, including pinned fan refreshes.
            guard !compact, visible else { return }
            // The flight owns a separate session. Read once, without polling
            // or changing the fan controller's in-progress edits.
            if flying {
                if !control.didRead { await control.refresh() }
                return
            }
            while !Task.isCancelled {
                await control.refresh()
                try? await Task.sleep(for: .seconds(3), tolerance: .milliseconds(250))
            }
        }
    }
}

struct FanDial: View {
    let actual: Double
    let limit: Double?
    let compact: Bool

    var body: some View {
        ZStack {
            Circle().stroke(AppPalette.rule, lineWidth: 4)
            if let limit, limit > 0, actual.isFinite {
                Circle().trim(from: 0, to: max(0, min(1, actual / limit)))
                    .stroke(AppPalette.brandTeal, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: "fanblades").font(.system(size: compact ? 20 : 36, weight: .light))
                .foregroundStyle(AppPalette.accentText)
        }.frame(width: compact ? 38 : 74, height: compact ? 38 : 74)
            .accessibilityHidden(true)
    }
}

private struct FanReadingLine: View {
    let name: String
    let actual: Double
    let limit: Double?
    let note: String
    let compact: Bool
    var body: some View {
        HStack(spacing: compact ? 8 : 20) {
            FanDial(actual: actual, limit: limit, compact: compact)
                .slipstream(.rotor)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.callout).foregroundStyle(AppPalette.muted)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(actual.isFinite ? format(actual, digits: 0) : "—")
                        .font(.system(size: compact ? 18 : 30, weight: .medium)).monospacedDigit()
                    Text("RPM").font(.caption).foregroundStyle(AppPalette.muted)
                }
                Text(note).font(.caption).foregroundStyle(AppPalette.muted)
            }.lineLimit(compact ? 1 : nil).minimumScaleFactor(compact ? 0.8 : 1).slipstream()
            Spacer(minLength: 0)
        }.padding(.vertical, compact ? 3 : 9).padding(.leading, 3)
            .accessibilityElement(children: .combine)
    }
}
