// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import SwiftUI

struct AboutView: View {
    @Environment(\.formaBundle) private var bundle
    private var buildLabel: String {
        let version = bundle.formaVersion
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return [version, build.map { "Build " + $0 }]
            .compactMap { $0 }.joined(separator: "  ·  ")
    }

    var body: some View {
        Page(section: .about, title: "关于", subtitle: "", headerAccessory: AnyView(UpdateControl())) {
            HStack(spacing: 24) {
                SidebarBrandMark().scaleEffect(2.35).frame(width: 82, height: 82)
                VStack(alignment: .leading, spacing: 6) {
                    Text(bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Mac Unseen")
                        .font(.system(size: 28, weight: .semibold)).tracking(-0.6)
                    if !buildLabel.isEmpty {
                        Text(buildLabel).font(.body.monospacedDigit())
                            .foregroundStyle(AppPalette.muted).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 4)
                if let copyright = bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String {
                    VStack(alignment: .trailing, spacing: 5) {
                        Text(copyright).font(.callout).foregroundStyle(AppPalette.muted)
                            .lineLimit(1).minimumScaleFactor(0.9)
                        Link(destination: MacUnseenReleases.repository) {
                            HStack(spacing: 4) {
                                Text("GitHub")
                                Image(systemName: "arrow.up.right")
                            }.font(.callout).foregroundStyle(AppPalette.accentText)
                        }.help(MacUnseenReleases.repository.absoluteString)
                    }.frame(maxWidth: 236, alignment: .trailing)
                }
            }.padding(.vertical, 16)
                .pageCard("identity", formaText("版本信息", "Version"))

            VStack(alignment: .leading, spacing: 19) {
                Text(tr("数据边界")).font(.title3.weight(.semibold))
                note(
                    "lock", formaText("传感器数据", "Sensor data"),
                    formaText("传感器读数在这台 Mac 上处理。", "Sensor readings are processed on this Mac."))
                note(
                    "arrow.triangle.2.circlepath", formaText("检查更新", "Updates"),
                    formaText(
                        "检查时不上传传感器数据。点「更新并重启」后才会下载并验证 Mac Unseen 安装包。可在设置中关闭每日检查。",
                        "Checks never send sensor readings. Choose Update & Restart to download and verify the Mac Unseen update. You can disable daily checks in Settings."
                    ))
                note(
                    "fan", formaText("风扇控制", "Fan control"),
                    formaText(
                        "首次启用时，macOS 会请求管理员授权并安装本地服务。退出应用后，服务会继续执行已应用的风扇设置。",
                        "The first time you enable fan control, macOS asks for administrator approval to install a local service. The service keeps your fan settings active after you quit the app."
                    ))
                note(
                    "macwindow", formaText("系统兼容性", "Compatibility"),
                    tr("这些接口未由 Apple 公开，系统更新后可能失效。"))
            }.pageCard("data", "数据边界")

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(tr("开源组件")).font(.title3.weight(.semibold))
                    Spacer()
                    if let licenses = bundle.resourceURL?.appendingPathComponent("Licenses", isDirectory: true),
                        FileManager.default.fileExists(atPath: licenses.path)
                    {
                        Button {
                            NSWorkspace.shared.open(licenses)
                        } label: {
                            Label(formaText("查看许可证", "Show licenses"), systemImage: "folder")
                        }.help(tr("完整许可证位于应用包 Contents/Resources/Licenses。"))
                    }
                }.padding(.bottom, 10)
                dependency(
                    "olvvier/apple-silicon-accelerometer", "MIT", formaText("Apple SPU 传感器逆向研究", "Apple SPU sensor research")
                )
                dependency("Kyome22/OpenMultitouchSupport", "MIT", formaText("触控板结构与接口", "Trackpad structures and API"))
                dependency("dkorunic/iSMC", "GPL-3.0", formaText("SMC / HID 遥测", "SMC / HID telemetry"))
                dependency("smartmontools/smartmontools", "GPL-2.0+", formaText("NVMe SMART 计数", "NVMe SMART counters"))
                dependency("bruiselea/MAcordion", formaText("自定义许可", "Custom license"), formaText("手风琴", "Accordion"))
                Text(tr("完整许可证位于应用包 Contents/Resources/Licenses。"))
                    .font(.callout).foregroundStyle(AppPalette.muted).padding(.top, 10)
            }.pageCard("credits", "开源组件")
        }
    }

    private func note(_ symbol: String, _ title: String, _ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(AppPalette.accentText).frame(width: 22)
            Text(title).font(.body.weight(.medium)).frame(width: 119, alignment: .leading)
            Text(message).foregroundStyle(AppPalette.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private func dependency(_ repository: String, _ license: String, _ purpose: String) -> some View {
        if let url = URL(string: "https://github.com/" + repository) {
            HStack(alignment: .firstTextBaseline, spacing: 13) {
                Text(purpose).foregroundStyle(AppPalette.muted).frame(maxWidth: .infinity, alignment: .leading)
                Link(destination: url) {
                    HStack(spacing: 5) {
                        Text(repository)
                        Image(systemName: "arrow.up.right").font(.caption2.bold())
                    }
                }.foregroundStyle(AppPalette.accentText).frame(width: 272, alignment: .leading)
                Text(license).font(.callout).foregroundStyle(AppPalette.muted).frame(width: 104, alignment: .trailing)
            }.padding(.vertical, 10).overlay(alignment: .bottom) { FormaRule() }
        }
    }
}

struct UpdateNotice: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        if let tag = updates.noticeTag {
            HStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        notice(tag).fixedSize()
                        Spacer(minLength: 0)
                        InstallButton(updates: updates, tag: tag)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        notice(tag)
                        InstallButton(updates: updates, tag: tag)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Button { updates.dismissNotice() } label: {
                    Image(systemName: "xmark").frame(width: 24, height: 24)
                }.buttonStyle(FormaPress()).foregroundStyle(AppPalette.muted)
                    .disabled(updates.busy)
                    .accessibilityLabel(formaText("不再提醒此版本", "Dismiss this release"))
                    .help(formaText("不再提醒此版本", "Dismiss this release"))
            }
            .font(.callout.weight(.medium))
            .padding(.vertical, 6).padding(.horizontal, 16)
            .background(AppPalette.accent.opacity(0.09))
            FormaRule()
        }
    }

    private func notice(_ tag: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle").foregroundStyle(AppPalette.accentText)
            if case .failed(let reason) = updates.installation {
                Text(reason.message).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(formaText("Mac Unseen \(tag) 已发布", "Mac Unseen \(tag) is available"))
            }
        }.foregroundStyle(AppPalette.ink)
    }
}

private struct GitHubDownload: View {
    var tag: String? = nil

    var body: some View {
        let page = MacUnseenReleases.page
        Link(destination: tag.map { page.appending(path: "tag/" + $0) } ?? page) {
            HStack(spacing: 3) {
                Text(formaText("从 GitHub 下载", "Download on GitHub"))
                Image(systemName: "arrow.up.right").font(.caption2)
            }
        }.foregroundStyle(AppPalette.accentText)
            .help(formaText("在浏览器打开 GitHub 发布页", "Open the GitHub release page in your browser"))
    }
}

private struct InstallButton: View {
    @ObservedObject var updates: UpdateChecker
    let tag: String

    var body: some View {
        HStack(spacing: 6) {
            switch updates.installation {
            case .downloading:
                ProgressView().controlSize(.small)
                Text(formaText("正在下载并验证…", "Downloading & verifying…"))
                Button(formaText("取消", "Cancel")) { updates.cancelDownload() }
            case .installing:
                ProgressView().controlSize(.small)
                Text(formaText("正在安装…", "Installing…"))
            case .idle, .failed:
                Button(formaText("更新并重启", "Update & Restart")) { updates.install(tag: tag) }
                    .disabled(updates.state == .checking)
                    .help(formaText("下载并验证 Mac Unseen \(tag)，安装后重启应用", "Download and verify Mac Unseen \(tag), then install and restart the app"))
                GitHubDownload(tag: tag).padding(.leading, 8)
            }
        }.buttonStyle(.plain).foregroundStyle(AppPalette.accentText).fixedSize()
    }
}

struct UpdateControl: View {
    @EnvironmentObject private var updates: UpdateChecker

    var body: some View {
        HStack(spacing: 8) {
            switch updates.state {
            case .idle: GitHubDownload()
            case .checking:
                ProgressView().controlSize(.small)
                Text(formaText("正在检查…", "Checking…"))
            case .current:
                Label(formaText("已是最新版本", "Up to date"), systemImage: "checkmark.circle")
                GitHubDownload()
            case .ahead(let tag):
                Text(formaText("本机版本高于正式版 \(tag)", "Newer than release \(tag)"))
                GitHubDownload(tag: tag)
            case .available(let tag):
                if updates.noticeTag != tag {
                    if case .failed(let reason) = updates.installation {
                        Text(formaText("未能安装", "Not installed"))
                        InfoButton(text: reason.message, context: tag)
                    } else if !updates.busy {
                        Text(tag)
                    }
                    InstallButton(updates: updates, tag: tag)
                }
            case .failed:
                Text(formaText("检查失败", "Check failed"))
                GitHubDownload()
            }
            if updates.state != .checking && !updates.busy {
                Button {
                    updates.check()
                } label: {
                    Label(updates.state == .failed ? formaText("重试", "Retry") : formaText("检查更新", "Check for Updates"),
                          systemImage: "arrow.clockwise")
                        .padding(.horizontal, 8).frame(height: 28)
                }.buttonStyle(FormaPress()).foregroundStyle(AppPalette.accentText)
                    .help(formaText("在 GitHub 上检查 Mac Unseen 正式版", "Check GitHub for Mac Unseen releases"))
            }
        }.font(.callout.weight(.medium)).fixedSize()
    }
}
