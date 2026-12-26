// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import SwiftUI
import XCTest
@testable import MacUnseen

final class SupportLayoutTests: XCTestCase {
    @MainActor
    func testFirstOpenAndReopenAfterMovingRunningApp() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let app = root.appending(path: "Desktop/Mac Unseen.app")
        let moved = root.appending(path: "Applications/Mac Unseen.app")
        let contents = app.appending(path: "Contents")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
        try files.createDirectory(at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
        try files.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: source.appending(path: "Info.plist"), to: contents.appending(path: "Info.plist"))
        try files.copyItem(at: source.appending(path: "Support"), to: contents.appending(path: "Resources/Support"))
        let bundle = try XCTUnwrap(Bundle(url: app))
        let original = try XCTUnwrap(SupportConfiguration.load(bundle: bundle).paypalLink)
        let snapshot = SupportResources(bundle: bundle)
        try files.moveItem(at: app, to: moved)
        XCTAssertFalse(files.fileExists(atPath: app.path))
        for _ in 0..<2 {
            let assets = SupportAssets(resources: snapshot)
            XCTAssertEqual(assets.paypalLink, original)
            XCTAssertTrue(try XCTUnwrap(assets.paypalMark).isValid)
            for method in [SupportMethod.wechat, .alipay] {
                let poster = try XCTUnwrap(assets.posters[method])
                XCTAssertNotNil(poster.cgImage(forProposedRect: nil, context: nil, hints: nil))
            }
        }
    }

    @MainActor
    func testPackagedPayPalMarkLoads() throws {
        guard let path = ProcessInfo.processInfo.environment["FORMA_BUNDLE"] else {
            throw XCTSkip("Set FORMA_BUNDLE to verify the PayPal asset.")
        }
        let bundle = try XCTUnwrap(Bundle(path: path))
        let url = try XCTUnwrap(bundle.url(forResource: "paypal-mark-color", withExtension: "svg", subdirectory: "Support"))
        let mark = try XCTUnwrap(NSImage(contentsOf: url))
        XCTAssertTrue(mark.isValid)
        XCTAssertGreaterThan(mark.size.width, 0)
    }

    @MainActor
    func testPaymentMethodsAndFeedbackFitTheSmallestWindow() {
        _ = NSApplication.shared
        let previous = AppLocalization.language
        defer { AppLocalization.language = previous }
        let bundle = ProcessInfo.processInfo.environment["FORMA_BUNDLE"].flatMap { Bundle(path: $0) } ?? .main
        for language in AppLanguage.allCases {
            AppLocalization.language = language
            XCTAssertEqual(DashboardSection.support.formaTitle, language == .english ? "Buy me a coffee" : "请我喝杯奶茶")
            let content = SupportCard(bundle: bundle).frame(width: 689)
            let size = NSHostingView(rootView: content).fittingSize
            // Leave the toolbar and both page insets clear at 980 x 640.
            XCTAssertLessThanOrEqual(size.height + 53 + 30, 640)
            XCTAssertGreaterThan(size.height, 350, "The row needs room for both full-height QR posters.")
        }
    }
}
