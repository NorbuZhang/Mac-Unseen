// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class PortsAndGPUTests: XCTestCase {
    func testPortCapabilityIsIndependentOfNegotiatedSpeed() {
        let bus: [String: Any] = [
            "_name": "thunderboltusb4_bus_0",
            "receptacle_1_tag": ["receptacle_id_key": "1", "current_speed_key": "80 Gb/s",
                                 "receptacle_status_key": "receptacle_device_connected"],
            "_items": [["_name": "MacBook Pro", "route_string_key": "1"]]
        ]
        let empty: [String: Any] = ["receptacle_1_tag": ["receptacle_id_key": "3", "current_speed_key": "Up to 120 Gb/s",
                                                         "receptacle_status_key": "receptacle_no_devices_connected"]]
        let data = HardwareStatusReader.networkSnapshot(profiler: ["SPThunderboltDataType": [bus,empty]],
            preserving: NetworkSnapshot(), includePorts: true, hostChip: "Apple M5 Pro")
        XCTAssertEqual(data.ports.map(\.protocolName), Array(repeating: "Thunderbolt 5 / USB4", count: 2))
        XCTAssertEqual(data.ports.map(\.speed), ["80 Gb/s", "Up to 120 Gb/s"])
        XCTAssertEqual(data.ports.map(\.connected), [true,false])
        XCTAssertEqual(data.peripherals.first?.protocolName, "Thunderbolt 5 / USB4")
        XCTAssertEqual(data.peripherals.first?.speed, "80 Gb/s")
        XCTAssertEqual(Thunderbolt.hostGeneration(chip: "Apple M5 Pro", speed: "20 Gb/s"), 5)
        XCTAssertEqual(Thunderbolt.hostGeneration(chip: "Apple M5", speed: "40 Gb/s"), 4)
        XCTAssertEqual(Thunderbolt.hostGeneration(chip: "Apple M1", speed: "40 Gb/s"), 3)
        XCTAssertNil(Thunderbolt.hostGeneration(chip: nil, speed: "40 Gb/s"))
        XCTAssertEqual(Thunderbolt.reported(["device_mode_key": "Thunderbolt 3"]), 3)
    }

    func testGPUTimeSkipsUnavailableCountersAndClientResets() {
        let a = ProcessGPU(clients: [1: 500_000_000, 2: 0])
        let b = ProcessGPU(clients: [1: 800_000_000, 2: 200_000_000])
        XCTAssertEqual(b.seconds, 1)
        XCTAssertEqual(b.percent(since: a, elapsed: 2), 25)
        XCTAssertEqual(b.percent(since: b, elapsed: 1), 0)
        XCTAssertNil(b.percent(since: nil, elapsed: 1))
        XCTAssertNil(a.percent(since: b, elapsed: 1))
        XCTAssertNil(b.percent(since: a, elapsed: 11))
        XCTAssertNil(b.percent(since: ProcessGPU(clients: [1: 1]), elapsed: 2))
        XCTAssertNil(ProcessGPU().seconds)
    }

    func testGPUGroupingAndSorting() {
        let rows = [12.5, 7.5, 15.0, nil].enumerated().map { index, gpu in
            ProcessReading(id: ProcessIdentity(pid: Int32(index + 1), startSeconds: 0, startMicroseconds: 0),
                name: "Example", uid: 501, cpu: nil, memory: nil, usesFootprint: true,
                executablePath: index < 2 ? "/group" : "/app\(index)",
                activity: ProcessActivity(gpu: gpu, gpuSeconds: gpu.map { $0 * 2 }))
        }
        for col in [ProcessSortColumn.gpu, .gpuSeconds] {
            let order = ProcessSort(column: col)
            XCTAssertEqual(rows.sorted(by: order.precedes).first?.id.pid, 3)
            let groups = ApplicationProcessGroup.group(rows).sorted(by: order.precedes)
            XCTAssertEqual(groups.first?.value(for: col), col == .gpu ? 20 : 40)
            XCTAssertNil(groups.last?.value(for: col))
        }
    }

    @MainActor func testProcessReaderReportsDriverCountersWhenAvailable() async throws {
        let reader = PerformanceReader()
        let first = await reader.sampleProcesses()
        try await Task.sleep(for: .milliseconds(350))
        let second = await reader.sampleProcesses()
        let rates = second.rows.compactMap { $0.activity.gpu }
        let clients = first.rows.filter { $0.activity.gpuSeconds != nil }
        print("Process GPU coverage", clients.count, "rates", rates.count, "active", rates.filter { $0 > 0 }.count, "peak", rates.max() ?? -1)
        XCTAssertTrue(first.rows.allSatisfy { $0.activity.gpu == nil })
        if !clients.isEmpty { XCTAssertFalse(rates.isEmpty) }
    }
}
