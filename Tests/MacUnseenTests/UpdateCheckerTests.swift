// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI
import XCTest
@testable import MacUnseen

final class UpdateCheckerTests: XCTestCase {
    @MainActor
    func testNumericVersionsAndValidatedTags() {
        XCTAssertEqual(UpdateChecker.compare(installed: "0.2.9", tag: "v0.2.10"), .available("v0.2.10"))
        XCTAssertEqual(UpdateChecker.compare(installed: "0.2.2", tag: "0.2.2"), .current)
        XCTAssertEqual(UpdateChecker.compare(installed: "0.2.2", tag: "v0.3.0"), .available("v0.3.0"))
        XCTAssertEqual(UpdateChecker.compare(installed: "0.3.0", tag: "v0.3.0"), .current)
        XCTAssertEqual(UpdateChecker.compare(installed: "0.3.0", tag: "v0.3.1"), .available("v0.3.1"))
        XCTAssertEqual(UpdateChecker.compare(installed: "1.0", tag: "V1.0.0"), .current)
        XCTAssertEqual(UpdateChecker.compare(installed: "1.0", tag: "v0.9.9"), .ahead("v0.9.9"))
        for tag in ["", "v", "1..2", "v3.1-beta", "-1", "1.0/../../", "1.0.2.2", "https://example.org"] {
            XCTAssertEqual(UpdateChecker.compare(installed: "1.0", tag: tag), .failed, tag)
        }
    }

    func testOnlyPublishedStableReleasesAreAccepted() throws {
        let json = #"{"tag_name":"v1.5","draft":false,"prerelease":false,"html_url":"https://example.org"}"#
        let data = Data(json.utf8)
        XCTAssertEqual(try MacUnseenReleases.tag(in: data, status: 200), "v1.5")
        for status in [403, 404, 429, 500] {
            XCTAssertThrowsError(try MacUnseenReleases.tag(in: data, status: status))
        }
        for field in ["draft", "prerelease"] {
            let hidden = json.replacingOccurrences(of: "\"\(field)\":false", with: "\"\(field)\":true")
            XCTAssertThrowsError(try MacUnseenReleases.tag(in: Data(hidden.utf8), status: 200))
        }
        XCTAssertThrowsError(try MacUnseenReleases.tag(in: Data(), status: 200))
    }

    @MainActor
    func testNoStartupRequestDuplicateOrFalseSuccessAfterFailure() async throws {
        actor Feed {
            var count = 0
            func next() throws -> String {
                count += 1
                if count == 1 { throw URLError(.notConnectedToInternet) }
                return "v0.2.2"
            }
        }
        let feed = Feed()
        let suite = "UpdateRetry-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = UpdateChecker(defaults: defaults, installed: "0.2.2") { try await feed.next() }
        XCTAssertEqual(checker.state, .idle)
        let first = try XCTUnwrap(checker.check())
        XCTAssertEqual(checker.state, .checking)
        XCTAssertNil(checker.check())
        await first.value
        XCTAssertEqual(checker.state, .failed)
        await checker.check()?.value
        XCTAssertEqual(checker.state, .current)
        let calls = await feed.count
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testDailySchedulePersistsAndOnlyRemindsForNewerReleases() async throws {
        let suite = "UpdateSchedule-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = UpdateChecker(defaults: defaults, installed: "1.0") { "v1.1" }
        checker.setAutomaticChecks(true)
        for _ in 0..<100 where checker.noticeTag == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(checker.noticeTag, "v1.1")
        let due = try XCTUnwrap(defaults.object(forKey: "formaNextUpdateCheck") as? Date)
        XCTAssertEqual(due.timeIntervalSinceNow, 24 * 3600, accuracy: 5)
        checker.setAutomaticChecks(false)
        XCTAssertNil(checker.noticeTag)

        let reopened = UpdateChecker(defaults: defaults, installed: "1.0") { "v1.2" }
        reopened.setAutomaticChecks(true)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(reopened.state, .idle)
        XCTAssertEqual(reopened.noticeTag, "v1.1")
        reopened.dismissNotice()
        reopened.setAutomaticChecks(false)
        defaults.set(Date().addingTimeInterval(0.1), forKey: "formaNextUpdateCheck")
        reopened.setAutomaticChecks(true)
        XCTAssertNil(reopened.noticeTag)
        for _ in 0..<100 where reopened.noticeTag == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(reopened.noticeTag, "v1.2")
        let upgraded = UpdateChecker(defaults: defaults, installed: "1.2") { "v1.2" }
        upgraded.setAutomaticChecks(true)
        XCTAssertNil(upgraded.noticeTag)
        reopened.setAutomaticChecks(false)
        upgraded.setAutomaticChecks(false)
    }

    @MainActor
    func testTurningOffChecksCancelsPendingRequestsAndPreservesManualChecks() async throws {
        let suite = "UpdateOff-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = UpdateChecker(defaults: defaults, installed: "1.0") {
            try await Task.sleep(for: .milliseconds(150))
            return "v1.1"
        }
        checker.setAutomaticChecks(true)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(checker.state, .checking)
        checker.setAutomaticChecks(false)
        try await Task.sleep(for: .milliseconds(170))
        XCTAssertEqual(checker.state, .idle)
        XCTAssertNil(defaults.object(forKey: "formaNextUpdateCheck"))
        await checker.check()?.value
        XCTAssertEqual(checker.state, .available("v1.1"))
        XCTAssertEqual(checker.noticeTag, "v1.1")
        checker.dismissNotice()
        await checker.check()?.value
        XCTAssertEqual(checker.state, .available("v1.1"))
        XCTAssertNil(checker.noticeTag, "An explicit dismissal applies to this release across windows")
    }

    @MainActor
    func testSettingsToggleAndReleaseBanner() async throws {
        let suite = "UpdateControls-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = UpdateChecker(defaults: defaults, installed: "1.0") { "v1.1" }
        let settings = try await DashboardTestWindow.show(
            ChartSettingsView(preferences: ChartPreferences(defaults: defaults), updates: checker)
                .defaultAppStorage(defaults))
        defer { settings.dismissTest() }
        try await settings.click(594, 596)
        XCTAssertEqual(defaults.object(forKey: UpdateChecker.preference) as? Bool, false)
        try await settings.click(594, 596)
        XCTAssertTrue(defaults.bool(forKey: UpdateChecker.preference))

        checker.setAutomaticChecks(true)
        let notice = try await DashboardTestWindow.show(
            VStack(spacing: 0) { UpdateNotice(updates: checker) }
                .frame(width: 395, height: 66).background(AppPalette.paper))
        defer { notice.dismissTest() }
        XCTAssertEqual(checker.noticeTag, "v1.1")
        if let path = ProcessInfo.processInfo.environment["FORMA_FOCUS_SHOTS"] {
            let view = try XCTUnwrap(notice.contentView)
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let file = URL(fileURLWithPath: path).appendingPathComponent("update-notice.png")
            try image.representation(using: .png, properties: [:])?.write(to: file)
        }
        try await settings.click(618, 18)
        XCTAssertNil(checker.noticeTag)
        XCTAssertEqual(defaults.string(forKey: "formaDismissedRelease"), "v1.1")
    }

    @MainActor
    func testAboutButtonChecksOnceAndShowsRelease() async throws {
        guard let path = ProcessInfo.processInfo.environment["FORMA_BUNDLE"], let bundle = Bundle(path: path) else {
            throw XCTSkip("Set FORMA_BUNDLE to test the About button with a packaged app.")
        }
        let previous = AppLocalization.language
        defer { AppLocalization.language = previous }
        for language in AppLanguage.allCases {
            AppLocalization.language = language
            let suite = "UpdateButton-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let checker = UpdateChecker(defaults: defaults, installed: bundle.formaVersion) { "v99.1.0" }
            var opened: [URL] = []
            let window = try await DashboardTestWindow.show(VStack(spacing: 0) {
                UpdateNotice(updates: checker)
                AboutView().environmentObject(checker)
            }
                .environment(\.openURL, OpenURLAction { url in
                    opened.append(url)
                    return .handled
                })
                .environment(\.formaBundle, bundle).frame(width: 756, height: 550))
            defer { window.dismissTest() }
            XCTAssertEqual(checker.state, .idle)
            let linkX: CGFloat = language == .english ? 480 : 548
            try await window.click(linkX, 21)
            XCTAssertEqual(opened, [MacUnseenReleases.page])
            try await window.click(656, 21)
            XCTAssertEqual(checker.state, .available("v99.1.0"))
            XCTAssertEqual(checker.noticeTag, "v99.1.0")
            try await window.click(659, 18)
            XCTAssertEqual(opened.count, 2)
            XCTAssertEqual(opened.last?.absoluteString, "https://github.com/NorbuZhang/Mac-Unseen/releases/tag/v99.1.0")
            XCTAssertEqual(checker.installation, .idle)
            if let path = ProcessInfo.processInfo.environment["FORMA_FOCUS_SHOTS"] {
                let view = try XCTUnwrap(window.contentView)
                let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: image)
                let file = URL(fileURLWithPath: path).appendingPathComponent("update-" + language.rawValue + ".png")
                try image.representation(using: .png, properties: [:])?.write(to: file)
            }
        }
    }

    @MainActor
    func testOneManualResultFollowsEveryPageAndDismissesEverywhere() async throws {
        let suite = "NoticePages-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let store = SensorStore(defaults: defaults, sensorDirectory: scratch, probeDirectory: nil)
        defer { store.stop(); try? FileManager.default.removeItem(at: scratch) }
        store.setWindowVisible(false)
        let previous = AppLocalization.language
        defer { AppLocalization.language = previous }
        let language = LanguageSettings()
        AppLocalization.language = .simplifiedChinese
        let checker = UpdateChecker(defaults: defaults, installed: "0.3.1") { "v0.3.2" }
        let monitor = MenuBarMonitor(settings: defaults, updates: checker)
        monitor.store = store
        let window = try await DashboardTestWindow.show(ContentView(store: store, monitor: monitor)
            .environmentObject(monitor.fanControl).environmentObject(store).environmentObject(language)
            .environment(\.sensorActions, SensorActions(store: store)).defaultAppStorage(defaults)
            .frame(width: 980, height: 640))
        defer { window.dismissTest() }
        let host = try XCTUnwrap(window.contentView)
        func image(_ rect: CGRect) throws -> Data {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
            host.cacheDisplay(in: rect, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let label = CGRect(x: 236, y: host.isFlipped ? 55 : 640 - 55 - 32, width: 240, height: 32)
        let before = try image(label)
        await checker.check()?.value
        try await Task.sleep(for: .milliseconds(180))
        let visible = try image(label)
        XCTAssertNotEqual(visible, before)
        let output = ProcessInfo.processInfo.environment["MAC_UNSEEN_NOTICE_SHOTS"].map { URL(fileURLWithPath: $0) }
        // Render all page variants without starting their hardware or location requests.
        for section in DashboardSection.allCases {
            store.navigation.selectedSection = section
            try await Task.sleep(for: .milliseconds(120))
            XCTAssertTrue(try image(label) == visible, "Shared notice missing on \(section.rawValue)")
            if let output, section == .power || section == .about {
                try image(host.bounds).write(to: output.appendingPathComponent("mock-" + section.rawValue + ".png"))
            }
        }
        let menu = try await DashboardTestWindow.show(MenuMonitorPanel(monitor: monitor, maxHeight: 570)
            .environmentObject(monitor.fanControl).background(AppPalette.paper))
        defer { menu.dismissTest() }
        XCTAssertEqual(checker.noticeTag, "v0.3.2")
        try await menu.click(367, 115)
        XCTAssertNil(checker.noticeTag)
        XCTAssertTrue(try image(label) != visible)
        XCTAssertEqual(checker.installation, .idle)
    }

    @MainActor
    func testPublicReleaseOnDemand() async throws {
        guard ProcessInfo.processInfo.environment["FORMA_TEST_UPDATES"] == "1" else {
            throw XCTSkip("Set FORMA_TEST_UPDATES=1 to read the public GitHub release.")
        }
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["FORMA_BUNDLE"])
        let version = try XCTUnwrap(Bundle(path: path)?.formaVersion)
        let tag = try await MacUnseenReleases.latestTag()
        let result = UpdateChecker.compare(installed: version, tag: tag)
        print("Installed \(version), latest release \(tag), comparison \(result)")
        XCTAssertNotEqual(result, .failed)
    }
}
