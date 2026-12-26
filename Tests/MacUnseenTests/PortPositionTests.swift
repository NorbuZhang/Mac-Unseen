// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation
import SwiftUI
import XCTest
@testable import MacUnseen

final class PortPositionTests: XCTestCase {
    private func bus(_ number: Any?) -> [String: Any] {
        var socket: [String: Any] = ["receptacle_status_key": "receptacle_no_devices_connected"]
        socket["receptacle_id_key"] = number
        return ["receptacle_1_tag": socket]
    }

    func testControllerLocationDecodesTerminatedBytesAndRejectsUnknowns() {
        XCTAssertEqual(PortPosition.decode(Data("left-back\0".utf8)), .leftBack)
        XCTAssertEqual(PortPosition.decode(Data("left-front\0right".utf8)), .leftFront)
        XCTAssertEqual(PortPosition.decode(Data("right".utf8)), .right)
        XCTAssertEqual(PortPosition.decode("  BACK-LEFT\n"), .backLeft)
        XCTAssertNil(PortPosition.decode(Data([0xff, 0])))
        XCTAssertNil(PortPosition.decode(Data([0])))
        XCTAssertNil(PortPosition.decode("left-middle"))
        XCTAssertNil(PortPosition.decode(3))
        XCTAssertNil(PortPosition.decode(nil))
    }

    func testPositionFollowsReceptacleNumberAcrossReorderingAndCableChanges() throws {
        // Deliberately different from this Mac's numbering. The order of buses
        // and the physical position of a numbered port are model-dependent.
        let positions: [Int: PortPosition] = [1: .right, 2: .leftBack, 3: .leftFront]
        let attached = HardwareStatusReader.networkSnapshot(
            profiler: ["SPThunderboltDataType": [bus("3"), bus("1"), bus(2)]],
            preserving: NetworkSnapshot(), includePorts: true,
            cables: [2: USBCable(rating: .gen4)], positions: positions)
        let unplugged = HardwareStatusReader.networkSnapshot(
            profiler: ["SPThunderboltDataType": [bus(2), bus("3"), bus("1")]],
            preserving: attached, includePorts: true, positions: positions)
        for snapshot in [attached, unplugged] {
            XCTAssertEqual(snapshot.ports.count, 3)
            let layout = try XCTUnwrap(NotebookPortLayout(snapshot.ports))
            XCTAssertEqual(layout.left.compactMap(\.number), [2, 3])
            XCTAssertEqual(layout.right.compactMap(\.number), [1])
            XCTAssertTrue(layout.unplaced.isEmpty)
            for (number, position) in positions {
                let port = try XCTUnwrap(snapshot.ports.first { $0.id == "tb-\(number)" })
                XCTAssertEqual(port.number, number)
                XCTAssertEqual(port.position, position)
            }
        }
        XCTAssertEqual(attached.ports.filter(\.connected).compactMap(\.number), [2])
        XCTAssertTrue(unplugged.ports.allSatisfy { !$0.connected && $0.cableRating == nil })
    }

    func testPartialMapDoesNotGuessUnknownOrUnmatchedUSBPositions() throws {
        let snapshot = HardwareStatusReader.networkSnapshot(
            profiler: [
                "SPThunderboltDataType": [bus("3"), bus(nil), bus("1")],
                "SPUSBHostDataType": [["_items": [["_name": "Disk", "USBKeyLocationID": "0x02200000"]]]]
            ], preserving: NetworkSnapshot(), includePorts: true,
            positions: [2: .rightFront, 3: .backRight])
        XCTAssertEqual(snapshot.ports.count, 4)
        XCTAssertEqual(snapshot.ports.compactMap(\.position), [.backRight])
        let partial = try XCTUnwrap(snapshot.ports.first { $0.number == 1 })
        XCTAssertNil(partial.position)
        let unnumbered = snapshot.ports.filter { $0.number == nil }
        XCTAssertEqual(unnumbered.count, 2)
        XCTAssertTrue(unnumbered.allSatisfy { $0.position == nil })
        XCTAssertTrue(unnumbered.contains { $0.deviceName == "Disk" })
        XCTAssertNil(NotebookPortLayout(snapshot.ports))
    }

    func testMapSeparatesUnlocatedDevicesAndFallsBackForAmbiguousPositions() throws {
        let known = PortSnapshot(number: 3, position: .leftBack)
        let unknown = PortSnapshot(number: 1)
        let layout = try XCTUnwrap(NotebookPortLayout([unknown, known]))
        XCTAssertEqual(layout.left, [known])
        XCTAssertEqual(layout.unplaced, [unknown])
        XCTAssertNil(NotebookPortLayout([known, PortSnapshot(number: 2, position: .leftBack)]))
    }

    func testQuickNetworkRefreshPreservesLocationsUntilTheNextPortScan() {
        let profiler: [String: Any] = ["SPThunderboltDataType": [bus("1")]]
        let original = HardwareStatusReader.networkSnapshot(
            profiler: profiler, preserving: NetworkSnapshot(), includePorts: true, positions: [1: .left])
        let quick = HardwareStatusReader.networkSnapshot(
            profiler: [:], preserving: original, includePorts: false)
        XCTAssertEqual(quick.ports, original.ports)
        XCTAssertEqual(quick.ports.first?.position, .left)
        let rescan = HardwareStatusReader.networkSnapshot(
            profiler: profiler, preserving: quick, includePorts: true, positions: [:])
        XCTAssertEqual(rescan.ports.first?.number, 1)
        XCTAssertNil(rescan.ports.first?.position)
    }

    private var proPorts: [PortSnapshot] {
        [
            PortSnapshot(number: 1, position: .right),
            PortSnapshot(number: 2, position: .leftFront),
            PortSnapshot(number: 3, position: .leftBack)
        ]
    }

    func testSideViewsShowLandmarksOnlyForThreePortProLayout() throws {
        let ports = proPorts
        let layout = try XCTUnwrap(NotebookPortLayout(ports, modelName: "MacBook Pro"))
        XCTAssertTrue(layout.showsProLandmarks)
        XCTAssertTrue(try XCTUnwrap(layout.location(of: ports[2])).contains("MagSafe"))
        XCTAssertTrue(try XCTUnwrap(layout.location(of: ports[0])).contains("HDMI"))
        XCTAssertFalse(try XCTUnwrap(NotebookPortLayout(ports, modelName: "MacBook Air")).showsProLandmarks)
        let partial = try XCTUnwrap(NotebookPortLayout(Array(ports.dropFirst()), modelName: "MacBook Pro"))
        XCTAssertFalse(partial.showsProLandmarks)
        XCTAssertEqual(partial.location(of: ports[1]), PortPosition.leftFront.notebookTitle)
        let extra = PortSnapshot(number: 4)
        XCTAssertFalse(try XCTUnwrap(NotebookPortLayout(ports + [extra], modelName: "MacBook Pro")).showsProLandmarks)
    }

    @MainActor
    func testClickPhysicalPortsInCompactFocusModeAndBoard() async throws {
        let layout = try XCTUnwrap(NotebookPortLayout(proPorts, modelName: "MacBook Pro"))
        var selections = [Int]()
        let map = NotebookPortMap(layout: layout, selectedID: nil) {
            if let number = $0.number { selections.append(number) }
        }
        // Click the cutouts, then a label, in both stacked and side-by-side profiles.
        let narrow = try await DashboardTestWindow.show(map.frame(width: 498))
        defer { narrow.dismissTest() }
        try await narrow.click(188, 57)
        try await narrow.click(309, 100)
        try await narrow.click(249, 205)
        let wide = try await DashboardTestWindow.show(map.frame(width: 928))
        defer { wide.dismissTest() }
        try await wide.click(170, 57)
        try await wide.click(278, 57)
        try await wide.click(704, 100)
        XCTAssertEqual(selections, [3, 2, 1, 3, 2, 1])
    }

    func testLivePortNumbersMatchIORegistry() throws {
        guard ProcessInfo.processInfo.environment["FORMA_TEST_PORTS"] == "1" else {
            throw XCTSkip("Set FORMA_TEST_PORTS=1 on a Mac reporting USB-C port locations.")
        }
        let positions = HardwareStatusReader.portPositions()
        print("USB-C port-location", positions.mapValues(\.rawValue))
        XCTAssertFalse(positions.isEmpty)
        let ports = HardwareStatusReader.readNetwork(includePorts: true).ports
        var matched = Set<Int>()
        for port in ports {
            guard let number = port.number else {
                XCTAssertNil(port.position)
                continue
            }
            XCTAssertEqual(port.id, "tb-\(number)")
            XCTAssertEqual(port.position, positions[number])
            if let position = port.position {
                print("Thunderbolt receptacle", number, position.rawValue)
                matched.insert(number)
            }
        }
        XCTAssertFalse(matched.isEmpty, "No reported Thunderbolt receptacle matched a USB-C port location")
    }
}
