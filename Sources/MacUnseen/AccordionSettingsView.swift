// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI

struct AccordionSettingsView: View {
    @ObservedObject var controller: AccordionController
    let sensorReady: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 34, weight: .light)).foregroundStyle(AppPalette.accentText)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("屏幕里的手风琴"))
                        .font(.title2.bold())
                    Text(tr("让屏幕成为风箱，让键盘奏出音符。"))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Toggle(
                tr("启用手风琴彩蛋"),
                isOn: Binding(
                    get: { controller.isEnabled }, set: { controller.setEnabled($0) }
                )
            )
            .toggleStyle(.switch)
            .disabled(!sensorReady && !controller.isEnabled)

            if !sensorReady {
                Text(tr("需要可用的屏幕角度数据。若刚更新应用，请重新启用隐藏传感器。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if controller.failedToStart {
                Text(tr("无法启动音频，请检查声音输出设备后重试。"))
                    .font(.callout).foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(tr("按住音符键，再轻轻开合屏幕。停止移动后声音渐弱，松开按键停止发声。"))
                    .font(.callout)
                AccordionKeyboard()
                Text(tr("Z / X：降低 / 升高八度 · Esc：关闭彩蛋"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()

            VStack(spacing: 14) {
                HStack {
                    Text(tr("音量")).frame(width: 80, alignment: .leading)
                    Slider(value: $controller.volume, in: 0...1)
                        .accessibilityLabel(tr("音量"))
                    Text("\(Int(controller.volume * 100))%")
                        .monospacedDigit().frame(width: 45, alignment: .trailing)
                }
                HStack {
                    Text(tr("灵敏度")).frame(width: 80, alignment: .leading)
                    Slider(value: $controller.sensitivity, in: 0.5...2)
                        .accessibilityLabel(tr("灵敏度"))
                    Text(String(format: "%.1f×", controller.sensitivity))
                        .monospacedDigit().frame(width: 45, alignment: .trailing)
                }
                Stepper(value: $controller.octave, in: 2...6) {
                    Text("\(tr("起始八度"))  C\(controller.octave)")
                }
            }

            Text(tr("频繁或用力开合屏幕可能增加铰链磨损、影响使用寿命。请小幅、轻柔操作，避免长时间反复开合或强行推至极限角度。"))
                .font(.caption)
                .foregroundStyle(AppPalette.accentText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Link(
                    "Inspired by MAcordion · bruiselea", destination: URL(string: "https://github.com/bruiselea/MAcordion")!
                )
                .font(.caption)
                Spacer()
                Button(tr("完成")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 550).background(AppPalette.paper).tint(AppPalette.accent)
        .background(WindowReader { controller.settingsWindow = $0 })
        .onDisappear { controller.settingsWindow = nil }
    }

}

private struct AccordionKeyboard: View {
    let white = ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";"]
    let notes = ["C", "D", "E", "F", "G", "A", "B", "C", "D", "E"]
    let black = ["W", "E", "", "T", "Y", "U", "", "O", "P"]
    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width / CGFloat(white.count)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(white.indices, id: \.self) { i in
                        VStack(spacing: 2) {
                            Text(white[i]).font(.headline).foregroundStyle(AppPalette.ink)
                            Text(notes[i]).font(.caption).foregroundStyle(AppPalette.muted)
                        }.padding(.bottom, 7).frame(width: width, height: 102, alignment: .bottom)
                            .background(RoundedRectangle(cornerRadius: 6).fill(AppPalette.wash).padding(.horizontal, 1))
                            .accessibilityElement(children: .combine)
                    }
                }
                ForEach(black.indices, id: \.self) { i in
                    if !black[i].isEmpty {
                        VStack(spacing: 3) {
                            Text(black[i]).font(.headline)
                            Text(notes[i] + "♯").font(.caption)
                        }.foregroundStyle(.white).padding(.bottom, 6)
                            .frame(width: width * 0.6, height: 56, alignment: .bottom)
                            .background(AppPalette.brandSlate, in: RoundedRectangle(cornerRadius: 5))
                            .offset(x: (CGFloat(i) + 0.7) * width)
                            .accessibilityElement(children: .combine)
                    }
                }
            }
        }.frame(height: 103)
    }
}

struct WindowReader: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> WindowView { WindowView(onWindow: onWindow) }
    func updateNSView(_ nsView: WindowView, context: Context) { nsView.onWindow = onWindow }

    final class WindowView: NSView {
        var onWindow: (NSWindow?) -> Void
        init(onWindow: @escaping (NSWindow?) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { onWindow(window) }
    }
}
