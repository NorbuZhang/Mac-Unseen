// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import SwiftUI
import XCTest

/// Send events directly to the test view without moving the user's pointer.
final class DashboardTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }

    static func show(_ view: some View) async throws -> DashboardTestWindow {
        guard ProcessInfo.processInfo.environment["FORMA_INTERACT"] == "1" else {
            throw XCTSkip("Set FORMA_INTERACT=1 to exercise native dashboard controls.")
        }
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        let window = DashboardTestWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                         styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderBack(nil)
        window.makeKey()
        guard window.windowNumber > 0 else {
            window.dismissTest()
            throw XCTSkip("This interaction requires WindowServer.")
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        return window
    }

    func dismissTest() {
        orderOut(nil)
        contentView = nil
    }

    func click(_ x: CGFloat, _ y: CGFloat) async throws {
        let host = try XCTUnwrap(contentView)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: host.bounds.height - y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(180))
        host.layoutSubtreeIfNeeded()
    }
}
