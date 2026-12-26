// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import AppKit
import FanServiceProtocol
import SwiftUI
import XCTest
@testable import MacUnseen

final class FanDiagnosticTests: XCTestCase {
    func sample(_ version: String) -> DaemonStatus {
        let fan = FanStatus(id: 0, name: "Left Fan", actualRPM: 2400, targetRPM: 2400,
                            minRPM: 1700, maxRPM: 5800, forced: true)
        return DaemonStatus(fans: [fan], cpuTemp: 50, config: .init(mode: .manual, manualRPM: [2400]),
                            failsafeActive: false, canControl: true, version: version)
    }

    func testUpgradeOnlyOfferedForOlderVersions() {
        XCTAssertTrue(sample("1.0.4").hasFanServiceUpdate)
        for version in ["1.0.5", "1.0.10", "2.0.0", "preview", ""] {
            XCTAssertFalse(sample(version).hasFanServiceUpdate)
        }
    }

    func testMissingSampleIsNotAStopAndReportUsesHardwareMode() throws {
        var trace = FanTrace(status: sample("1.0.4"))
        trace.append(seconds: 0, reading: nil)
        XCTAssertEqual(trace.range(0), "—")
        let old = #"{"fanCount":1,"speeds":[{"index":1,"rpm":3520}]}"#
        trace.append(seconds: 0.5, reading: try JSONDecoder().decode(FanSpeedReading.self, from: Data(old.utf8)))
        XCTAssertEqual(trace.range(0), "3520–3520 RPM")
        let data = #"{"fanCount":1,"speeds":[{"index":1,"rpm":0,"target":0,"mode":3}]}"#
        trace.append(seconds: 1, reading: try JSONDecoder().decode(FanSpeedReading.self, from: Data(data.utf8)))
        XCTAssertEqual(trace.range(0), "0–3520 RPM")
        XCTAssertTrue(trace.report.contains("0.00\t1\t-\t-\t-"))
        XCTAssertTrue(trace.report.contains("0.50\t1\t3520\t-\t-"))
        XCTAssertTrue(trace.report.contains("1.00\t1\t0\t0\t3"))
    }

    @MainActor
    func testServiceUpdatePromptAndDiagnosticLayout() async throws {
        let status = sample("1.0.4")
        let session = FanControlSession(readStatus: { status }, writeConfig: { _ in
            XCTFail("Viewing diagnostics must never write fan settings")
            return status
        })
        await session.refresh()
        let window = try await DashboardTestWindow.show(
            FanControls(compact: false).environmentObject(session)
                .frame(width: 690).padding(18).background(AppPalette.paper))
        defer { window.dismissTest() }
        let diagnostic = try await DashboardTestWindow.show(
            FanDiagnosticView(status: status).background(AppPalette.paper))
        defer { diagnostic.dismissTest() }
        for (name, panel) in [("fan-service", window), ("fan-diagnostic", diagnostic)] {
            let view = try XCTUnwrap(panel.contentView)
            XCTAssertLessThan(view.bounds.height, 550)
            if let path = ProcessInfo.processInfo.environment["FORMA_FOCUS_SHOTS"] {
                let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: image)
                try image.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
            }
        }
    }
}
