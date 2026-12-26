// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class CableSpecificationTests: XCTestCase {
    func testPassiveMarkerFromRegistry() {
        let words = [Data([0x5c, 0x31, 0x60, 0x1c]), Data([0x18, 0x15, 0, 0]),
                     Data([0, 0, 0x26, 0x88]), Data([0x44, 0x26, 0x0a, 0])]
        let rating = USBCable.Rating.decode(["Product Type": 3, "VDOs": words])
        XCTAssertEqual(rating, .gen4)
        XCTAssertEqual(rating?.label, "Thunderbolt 5 / USB4 · 80 Gb/s")
        XCTAssertNil(USBCable.Rating.decode(["Product Type": 1, "VDOs": words]))
        XCTAssertNil(USBCable.Rating.decode(["Product Type": 3, "VDOs": Array(words.prefix(3))]))
        XCTAssertNil(USBCable.Rating.decode([:]))
    }

    func testCableSpeedFieldsAndActiveCableSupport() {
        func rating(_ speed: UInt8, active: Bool = false, flags: UInt8? = nil) -> USBCable.Rating? {
            var words = Array(repeating: Data(repeating: 0, count: 4), count: 3)
            words.append(Data([speed, 0, 0, 0]))
            if let flags { words.append(Data([0, flags, 0, 0])) }
            return USBCable.Rating.decode(["Product Type": active ? 4 : 3, "VDOs": words])
        }
        XCTAssertEqual(rating(0), .usb2)
        XCTAssertEqual(rating(1), .gen1)
        XCTAssertEqual(rating(2), .gen2)
        XCTAssertEqual(rating(3), .gen3)
        XCTAssertNil(rating(5))
        XCTAssertNil(rating(4, active: true))
        XCTAssertNil(rating(4, active: true, flags: 1))
        XCTAssertEqual(rating(4, active: true, flags: 0), .gen4)
    }

    private func sample(link: String? = nil, cable: USBCable? = nil,
                        previous: NetworkSnapshot = NetworkSnapshot()) -> NetworkSnapshot {
        let bus: [String: Any] = [
            "receptacle_1_tag": ["receptacle_id_key": "1", "current_speed_key": link ?? "Up to 120 Gb/s",
                                 "receptacle_status_key": link == nil ? "receptacle_no_devices_connected" : "receptacle_connected"],
            "_items": link == nil ? [] : [["_name": "Display"]]
        ]
        return HardwareStatusReader.networkSnapshot(profiler: ["SPThunderboltDataType": [bus]],
            preserving: previous, includePorts: true, hostChip: "Apple M5 Pro",
            cables: cable.map { [1: $0] } ?? [:])
    }

    func testCableIsIndependentOfSlowerLinkAndIsClearedOnDisconnect() throws {
        let data = sample(link: "20 Gb/s", cable: USBCable(rating: .gen4))
        XCTAssertEqual(data.ports.first?.specification, tr("线缆") + " · Thunderbolt 5 / USB4 · 80 Gb/s")
        XCTAssertEqual(data.peripherals.first?.speed, "20 Gb/s")
        XCTAssertEqual(data.peripherals.first?.protocolName, "Thunderbolt / USB4")
        let replacement = sample(link: "20 Gb/s", cable: USBCable(rating: .gen3), previous: data)
        XCTAssertTrue(try XCTUnwrap(replacement.ports.first).specification.hasSuffix("40 Gb/s"))
        let idle = sample(previous: replacement)
        let port = try XCTUnwrap(idle.ports.first)
        XCTAssertFalse(port.connected)
        XCTAssertNil(port.cableRating)
        XCTAssertTrue(port.specification.hasPrefix(tr("接口") + " · Thunderbolt 5 / USB4"))
        XCTAssertTrue(port.specification.hasSuffix("120 Gb/s"))
        XCTAssertTrue(idle.cables.isEmpty)
    }

    func testUnmarkedCableOnlyShowsLinkAndNeverAssumesHostGeneration() {
        XCTAssertEqual(sample(link: "80 Gb/s").ports.first?.specification,
                       tr("链路") + " · Thunderbolt 5 / USB4 · 80 Gb/s")
        XCTAssertEqual(sample(link: "20 Gb/s").ports.first?.specification,
                       tr("链路") + " · Thunderbolt / USB4 · 20 Gb/s")
        XCTAssertEqual(sample(link: "40 Gb/s").ports.first?.specification,
                       tr("链路") + " · Thunderbolt 3/4 / USB4 · 40 Gb/s")
    }

    func testChargingOnlyAndNoDataLink() {
        let cable = USBCable(connectionID: "1", rating: .usb2)
        let data = sample(cable: cable)
        XCTAssertEqual(data.ports.first?.connected, true)
        XCTAssertEqual(data.ports.first?.specification, tr("线缆") + " · USB 2.0 · 480 Mb/s")
        XCTAssertEqual(data.ports.first?.speed, "")
        XCTAssertEqual(sample(cable: USBCable()).ports.first?.specification, tr("线缆规格未知"))
        let background = HardwareStatusReader.networkSnapshot(profiler: [:], preserving: data, includePorts: false)
        XCTAssertEqual(background.cables, [1: cable])
        XCTAssertEqual(background.ports, data.ports)
    }
}
