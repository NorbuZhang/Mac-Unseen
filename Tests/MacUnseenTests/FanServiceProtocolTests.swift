// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Darwin
import FanServiceProtocol
import Foundation
import XCTest

final class FanServiceProtocolTests: XCTestCase {
    func testDecodesExistingServiceStatusAndSavedConfig() throws {
        let legacy = #"""
        {
          "ok": true,
          "status": {
            "fans": [{
              "id": 0, "name": "Fan 1", "actualRPM": 2400, "targetRPM": 3000,
              "minRPM": 1500, "maxRPM": 6000, "forced": true, "systemOverride": false
            }],
            "cpuTemp": 63, "gpuTemp": 58, "maxTemp": 66, "controlTemp": 63,
            "config": {"mode": "manual", "manualRPM": [3000], "targetTemp": 79},
            "failsafeActive": false, "canControl": true, "version": "1.0.4"
          }
        }
        """#
        let response = try JSONDecoder().decode(DaemonResponse.self, from: Data(legacy.utf8))
        let status = try XCTUnwrap(response.status)
        XCTAssertTrue(response.ok)
        XCTAssertEqual(status.fans.first?.actualRPM, 2400)
        XCTAssertEqual(status.cpuTemp, 63)
        XCTAssertEqual(status.gpuTemp, 58)
        XCTAssertEqual(status.config, DaemonConfig(mode: .manual, manualRPM: [3000], targetTemp: 79))
        XCTAssertTrue(status.canControl)
    }

    func testSocketFramesTheExistingSetRequestAndHonorsLimit() throws {
        var sockets = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else {
            return XCTFail("Could not create the socket pair")
        }
        let sender = sockets[0]
        let receiver = sockets[1]
        defer { close(sender); close(receiver) }
        FanSocket.configure(sender, timeoutSeconds: 1)
        FanSocket.configure(receiver, timeoutSeconds: 1)

        let config = DaemonConfig(mode: .curve, targetTemp: 78)
        let payload = try JSONEncoder().encode(DaemonRequest(cmd: .set, config: config))
        XCTAssertTrue(FanSocket.writeLine(payload, to: sender))
        let line = try XCTUnwrap(FanSocket.readLine(from: receiver, limit: payload.count + 1))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
        XCTAssertEqual(raw["cmd"] as? String, "set")
        XCTAssertEqual(try JSONDecoder().decode(DaemonRequest.self, from: line).config, config)

        XCTAssertTrue(FanSocket.writeLine(payload, to: sender))
        XCTAssertNil(FanSocket.readLine(from: receiver, limit: payload.count))
    }
}
