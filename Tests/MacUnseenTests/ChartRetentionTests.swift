// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import SwiftUI
import XCTest
@testable import MacUnseen

final class ChartRetentionTests: XCTestCase {
    @MainActor
    func testLegendAndPickerStackWhenTheRowDoesNotFit() {
        _ = NSApplication.shared
        let header = ChartRetentionHeader(chart: .power, selection: .constant(.minute)) {
            Color.clear.frame(width: 424, height: 24)
        }
        let compact = NSHostingView(rootView: header.frame(width: 498)).fittingSize
        let wide = NSHostingView(rootView: header.frame(width: 920)).fittingSize
        XCTAssertGreaterThan(compact.height, wide.height + 12)
    }

    @MainActor
    func testOneClickUpdatesOnlyTheDisplayedChart() async throws {
        let suite = "ChartRetention-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cpu = TrendSeries(.cpu, defaults: defaults)
        let window = try await DashboardTestWindow.show(TrendGraph(series: cpu, tint: AppPalette.accent)
            .defaultAppStorage(defaults).frame(width: 498, height: 220, alignment: .topLeading))
        defer { window.dismissTest() }
        XCTAssertEqual(cpu.window, .minute)
        // The rightmost segment is one hour in both supported languages.
        try await window.click(481, 12)
        XCTAssertEqual(cpu.window, .hour)
        XCTAssertEqual(TrendSeries(.cpu, defaults: defaults).window, .hour)
        XCTAssertEqual(TrendSeries(.gpu, defaults: defaults).window, .minute)
        XCTAssertEqual(SwapWindow.saved(in: defaults), .minute)
        XCTAssertNil(ChartPreferences(defaults: defaults).lastWindow)
    }

    @MainActor
    func testBulkDurationIsAppliedOnlyOnConfirmation() async throws {
        let previous = AppLocalization.language
        defer { AppLocalization.language = previous }
        for language in AppLanguage.allCases {
            AppLocalization.language = language
            let suite = "ChartDraft-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = ChartPreferences(defaults: defaults)
            let window = try await DashboardTestWindow.show(
                ChartSettingsView(preferences: preferences, updates: UpdateChecker(defaults: defaults))
                    .defaultAppStorage(defaults))
            defer { window.dismissTest() }
            try await window.click(540, 91)
            let view = try XCTUnwrap(window.contentView)
            if language == .english { try await window.click(518, 300) }
            else { try await window.click(444, 284) }
            XCTAssertNil(preferences.lastWindow)
            if let path = ProcessInfo.processInfo.environment["FORMA_FOCUS_SHOTS"] {
                let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: image)
                let file = URL(fileURLWithPath: path).appendingPathComponent("bulk-" + language.rawValue + ".png")
                try image.representation(using: .png, properties: [:])?.write(to: file)
            }
            try await window.click(578, 534)
            XCTAssertEqual(preferences.lastWindow, .hour)
            XCTAssertEqual(SwapWindow.saved(in: defaults), .hour)
            XCTAssertEqual(TrendSeries(.power, defaults: defaults).window, .hour)
        }
    }
}
