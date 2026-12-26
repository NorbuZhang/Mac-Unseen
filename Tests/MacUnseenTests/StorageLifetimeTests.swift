// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation
import XCTest
@testable import MacUnseen

final class StorageLifetimeTests: XCTestCase {
    private func smart(_ fields: String, disk: String = "disk0") -> StorageSMARTSnapshot? {
        let json = """
        {"device":{"name":"/dev/\(disk)"},"nvme_smart_health_information_log":{\(fields)}}
        """
        return AdvancedSnapshotParser.nvme(Data(json.utf8), device: "/dev/disk0")
    }

    func testNVMeCountersUseThousandSectorUnitsAndKeepZeroDistinctFromMissing() throws {
        let values = try XCTUnwrap(smart(#""data_units_read":0,"data_units_written":"2500000","percentage_used":101"#))
        XCTAssertEqual(values.totalBytesRead, 0)
        XCTAssertEqual(values.totalBytesWritten, 1_280_000_000_000)
        XCTAssertEqual(values.healthPercentage, 0)
        XCTAssertEqual(formatOptionalBytes(values.totalBytesRead), "0 B")
        XCTAssertEqual(formatOptionalBytes(nil), "—")
        XCTAssertEqual(formatOptionalBytes(.infinity), "—")
        XCTAssertEqual(formatOptionalBytes(Double(Int64.max)), "—")
        let partial = try XCTUnwrap(smart(#""data_units_read":1234"#))
        XCTAssertEqual(partial.totalBytesRead, 631_808_000)
        XCTAssertNil(partial.totalBytesWritten)
        XCTAssertNil(partial.healthPercentage)
        XCTAssertNil(smart(#""data_units_read":1"#, disk: "disk1"))
        XCTAssertNil(smart(""))
        XCTAssertNil(smart(#""data_units_read":true"#)?.totalBytesRead)
        XCTAssertNil(smart(#""data_units_written":-1"#)?.totalBytesWritten)
    }

    func testSMARTCountsAreSeparateFromDriverBytesAndStayWithTheirOwnDisk() throws {
        var disk = DiskSnapshot(bsdName: "disk0", location: "Internal", solidState: true,
                                bytesRead: 1234, bytesWritten: 5678)
        let helper = StorageSMARTSnapshot(available: true, totalBytesRead: 512000, totalBytesWritten: 1024000)
        XCTAssertTrue(disk.needsSMARTFallback)
        XCTAssertNil(disk.smart(fallback: nil).totalBytesRead)
        XCTAssertEqual(disk.smart(fallback: helper).totalBytesRead, 512000)
        disk.localSMART = try XCTUnwrap(smart(#""data_units_read":3"#))
        XCTAssertEqual(disk.smart(fallback: helper).totalBytesRead, 1536000)
        XCTAssertEqual(disk.smart(fallback: helper).totalBytesWritten, 1024000)
        disk.localSMART.totalBytesWritten = 0
        XCTAssertFalse(disk.needsSMARTFallback)
        XCTAssertEqual(disk.smart(fallback: helper).totalBytesWritten, 0)
        XCTAssertEqual(disk.bytesRead, 1234)
        XCTAssertEqual(disk.bytesWritten, 5678)

        disk.localSMART = StorageSMARTSnapshot()
        disk.bsdName = "disk2"
        XCTAssertTrue(disk.canReadNVMe)
        XCTAssertNil(disk.smart(fallback: helper).totalBytesRead)
        for name in ["disk", "disk0s1", "/dev/disk0", "disk0/../disk2", "sd0"] {
            disk.bsdName = name
            XCTAssertFalse(disk.canReadNVMe)
        }
        disk.bsdName = "disk0"
        disk.removable = true
        XCTAssertFalse(disk.canReadNVMe)
        disk.removable = false
        disk.location = "External"
        XCTAssertFalse(disk.canReadNVMe)
        XCTAssertNil(disk.smart(fallback: helper).totalBytesWritten)
    }

    func testBundledSMARTReadsAndCachesInternalNVMeWithoutElevation() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["FORMA_TEST_SMART"] == "1" else {
            throw XCTSkip("Set FORMA_TEST_SMART=1 on a Mac with user-readable NVMe SMART.")
        }
        XCTAssertNotEqual(geteuid(), 0)
        let bundle = try XCTUnwrap(environment["FORMA_BUNDLE"].flatMap(Bundle.init(path:)))
        let smartctl = try XCTUnwrap(bundle.url(forResource: "smartctl", withExtension: nil))
        let first = HardwareStatusReader.readStorage(includeDeviceMetadata: false, smartctl: smartctl)
        let drive = try XCTUnwrap(first.disks.first(where: \.canReadNVMe))
        XCTAssertNotNil(drive.localSMART.passed)
        XCTAssertNotNil(drive.localSMART.totalBytesRead)
        XCTAssertNotNil(drive.localSMART.totalBytesWritten)
        XCTAssertFalse(drive.needsSMARTFallback)
        let cached = HardwareStatusReader.readStorage(includeDeviceMetadata: false, previous: first,
                                                       smartctl: URL(fileURLWithPath: "/nonexistent-smartctl"))
        XCTAssertEqual(cached.disks.first { $0.id == drive.id }?.localSMART, drive.localSMART)
        var expired = first
        for index in expired.disks.indices { expired.disks[index].localSMART.sampledAt = .distantPast }
        let refreshed = HardwareStatusReader.readStorage(includeDeviceMetadata: false, previous: expired,
                                                        smartctl: smartctl)
        let updated = try XCTUnwrap(refreshed.disks.first { $0.id == drive.id })
        XCTAssertNotNil(updated.localSMART.totalBytesRead)
        XCTAssertNotEqual(updated.localSMART.sampledAt, drive.localSMART.sampledAt)
    }
}
