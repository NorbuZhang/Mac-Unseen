// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import SwiftUI
import XCTest
@testable import MacUnseen

private final class FocusTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

final class FocusInteractionTests: XCTestCase {
    /// Use a private preferences suite and send mouse events only to this test's window.
    @MainActor
    func testLayoutAndChaptersInWindow() async throws {
        guard ProcessInfo.processInfo.environment["FORMA_INTERACT"] == "1" else {
            throw XCTSkip("Set FORMA_INTERACT=1 to exercise the local AppKit window.")
        }
        _ = NSApplication.shared
        let previous = AppLocalization.language
        defer { AppLocalization.language = previous }
        let language = LanguageSettings()
        AppLocalization.language = .simplifiedChinese
        let suite = "FocusInteraction-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        for id in ChartID.allCases { defaults.set(false, forKey: "chart.\(id.rawValue).enabled") }
        let store = SensorStore(defaults: defaults, sensorDirectory: scratch)
        defer { store.stop(); try? FileManager.default.removeItem(at: scratch) }
        // Keep the synthetic samples fixed in this transparent test window.
        store.setWindowVisible(false)
        store.selectedSection = .performance
        store.performance = PerformanceReading(cpu: 33, cores: [21, 45])
        let cpu = store.series(.cpu)
        let now = Date()
        for i in 0..<30 {
            cpu.append([Double(i + 4)], at: now.addingTimeInterval(Double(i - 30)), cadence: 1)
        }
        let count = cpu.points.count
        let monitor = MenuBarMonitor(settings: defaults)
        monitor.store = store
        let host = NSHostingView(rootView: ContentView(store: store, monitor: monitor)
            .environmentObject(monitor.fanControl).environmentObject(store).environmentObject(language)
            .environment(\.sensorActions, SensorActions(store: store))
            .defaultAppStorage(defaults)
            .frame(width: 1220, height: 840))
        let window = FocusTestWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderBack(nil)
        window.makeKey()
        defer { window.orderOut(nil); window.contentView = nil }
        guard window.windowNumber > 0 else { throw XCTSkip("This integration test needs a window server.") }
        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(280))
            host.layoutSubtreeIfNeeded()
        }
        func click(_ x: Double, _ y: Double, in testWindow: NSWindow? = nil) async throws {
            let target = testWindow ?? window
            let height = try XCTUnwrap(target.contentView?.bounds.height)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: height - y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                target.sendEvent(event)
            }
            try await settle()
        }
        // Check only the control or heading that should change. Pointer hover
        // elsewhere in the transparent window must not affect the assertion.
        func image(_ name: String, comparing area: NSRect? = nil) throws -> Data {
            host.displayIfNeeded()
            func render(_ rect: NSRect) throws -> Data {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
                host.cacheDisplay(in: rect, to: bitmap)
                return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            }
            if let path = ProcessInfo.processInfo.environment["FORMA_FOCUS_SHOTS"] {
                try render(host.bounds).write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
            }
            guard var rect = area else { return Data() }
            if !host.isFlipped { rect.origin.y = host.bounds.height - rect.maxY }
            return try render(rect)
        }
        let title = NSRect(x: 456, y: 73, width: 80, height: 32)
        let samples = NSRect(x: 456, y: 318, width: 174, height: 23)
        let firstCore = NSRect(x: 460, y: 420, width: 178, height: 18)
        let sidebarText = NSRect(x: 58, y: 14, width: 135, height: 40)
        try await settle()
        // The shortcut and sidebar must share the power page and back history.
        try await click(1050, 74)
        XCTAssertEqual(store.selectedSection, .power)
        try await click(255, 26)
        XCTAssertEqual(store.selectedSection, .performance)
        try await click(90, 225)
        XCTAssertEqual(store.selectedSection, .power)
        try await click(255, 26)
        XCTAssertEqual(store.selectedSection, .performance)
        let brand = try image("board", comparing: sidebarText)
        XCTAssertFalse(defaults.bool(forKey: "formaFocus"))
        try await click(700, 26)
        XCTAssertEqual(try image("navigation", comparing: sidebarText), brand)
        let original = try image("cpu", comparing: title)
        let allSamples = try image("all-samples", comparing: samples)
        XCTAssertTrue(defaults.bool(forKey: "formaFocus"))
        try await click(1085, 90)
        XCTAssertNotEqual(try image("fifteen", comparing: samples), allSamples)
        XCTAssertEqual(cpu.points.count, count)
        XCTAssertEqual(cpu.window, .minute)
        let ranked = try image("ranked", comparing: firstCore)
        try await click(1140, 394)
        let sorted = try image("sorted", comparing: firstCore)
        XCTAssertNotEqual(sorted, ranked)
        try await click(560, 429)
        XCTAssertNotEqual(try image("pinned", comparing: firstCore), sorted)
        try await click(314, 230)
        let memory = try image("memory", comparing: title)
        XCTAssertNotEqual(memory, original)
        try await click(314, 360)
        let gpu = try image("gpu", comparing: title)
        XCTAssertNotEqual(gpu, memory)
        try await click(314, 480)
        XCTAssertNotEqual(try image("io", comparing: title), gpu)
        try await click(314, 100)
        XCTAssertEqual(try image("cpu-return", comparing: title), original)
        store.selectedSection = .overview
        try await settle()
        XCTAssertTrue(defaults.bool(forKey: "formaFocus"))
        // An unavailable page must keep the saved mode. The live snapshot
        // should enable the picker without leaving and reopening Motion.
        store.selectedSection = .motion
        try await settle()
        XCTAssertFalse(store.advancedSensorsActive)
        try await click(650, 26)
        XCTAssertTrue(defaults.bool(forKey: "formaFocus"))
        let payload: [String: Any] = [
            "timestamp": Date().timeIntervalSince1970, "status": "running",
            "motion": ["orientation": ["roll": 1.0, "pitch": 0.0, "yaw": 0.0]]
        ]
        try JSONSerialization.data(withJSONObject: payload)
            .write(to: scratch.appendingPathComponent("advanced.json"), options: .atomic)
        store.setWindowVisible(true)
        store.setAppActive(true)
        try await settle()
        XCTAssertTrue(store.advancedSensorsActive)
        _ = try image("orientation")
        try await click(650, 26)
        XCTAssertFalse(defaults.bool(forKey: "formaFocus"))
        try await click(700, 26)
        XCTAssertTrue(defaults.bool(forKey: "formaFocus"))
        // Exercise the real file reader and two-second hold without moving the lid.
        func angle(_ value: Int) async throws {
            let now = Date().timeIntervalSince1970
            let sample: [String: Any] = [
                "timestamp": now, "status": "running", "environment": ["lidAngle": value],
                "capabilities": ["lidAngle": "available"], "collectorTimestamps": ["lidAngle": now]
            ]
            try JSONSerialization.data(withJSONObject: sample)
                .write(to: scratch.appendingPathComponent("advanced.json"), options: .atomic)
            try await settle()
        }
        store.selectedSection = .environment
        try await angle(104)
        XCTAssertFalse(store.isMagicAnglePresented)
        try await angle(103)
        let uncovered = try image("angle", comparing: sidebarText)
        for _ in 0..<12 where !store.isMagicAnglePresented { try await angle(104) }
        // Wait for the full-window spring before comparing the underlying sidebar.
        try await settle()
        try await settle()
        XCTAssertTrue(store.isMagicAnglePresented)
        XCTAssertNil(window.attachedSheet)
        XCTAssertNotEqual(try image("angle-104", comparing: sidebarText), uncovered)
        try await click(75, 172)
        XCTAssertEqual(store.selectedSection, .environment)
        try await click(610, 574)
        let story = try XCTUnwrap(window.attachedSheet)
        try await click(534, 42, in: story)
        try await settle()
        XCTAssertNil(window.attachedSheet)
        XCTAssertTrue(store.isMagicAnglePresented)
        try await click(882, 264)
        try await angle(104)
        try await settle()
        XCTAssertFalse(store.isMagicAnglePresented)
        XCTAssertEqual(try image("angle-return", comparing: sidebarText), uncovered)

        store.setWindowVisible(false)
        store.selectedSection = .performance
        try await settle()
        try await click(650, 26)
        XCTAssertFalse(defaults.bool(forKey: "formaFocus"))
        XCTAssertNil(defaults.object(forKey: PageCardOrder.key(for: .performance)))

        let settings = NSHostingView(rootView: ChartSettingsView(preferences: store.chartPreferences, updates: monitor.updates)
            .defaultAppStorage(defaults))
        let panel = FocusTestWindow(contentRect: NSRect(origin: .zero, size: settings.fittingSize),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        panel.contentView = settings
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.orderBack(nil)
        panel.makeKey()
        defer { panel.orderOut(nil); panel.contentView = nil }
        try await settle()
        for (x, choice) in [(577.0, 2), (502.0, 1), (429.0, 0)] {
            try await click(x, 34, in: panel)
            XCTAssertEqual(defaults.object(forKey: "formaAppearance") as? Int, choice)
            XCTAssertFalse(defaults.bool(forKey: "formaFocus"))
            XCTAssertEqual(cpu.window, .minute)
        }
    }
}
