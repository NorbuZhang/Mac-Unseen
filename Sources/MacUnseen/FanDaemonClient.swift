// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// Original Mac Unseen contributions under MPL-2.0. See Resources/Attributions.txt for upstream notices.

// Adapted from jbforge/mac-fan-control, commit ae14180d (MIT).
// See Resources/Licenses/FanControl-MIT.txt.
import Darwin
import FanServiceProtocol
import Foundation

enum DaemonClientError: Error, CustomStringConvertible {
    case notRunning
    case connectionFailed(String)
    case badResponse(String)
    case daemonError(String)

    var description: String {
        switch self {
        case .notRunning:
            return tr("风扇服务未运行。")
        case .connectionFailed(let message): return "Could not talk to fanctld: \(message)"
        case .badResponse(let message): return "Bad response from fanctld: \(message)"
        case .daemonError(let message): return message
        }
    }
}

enum DaemonClient {
    static func status() throws -> DaemonStatus {
        try request(DaemonRequest(cmd: .status))
    }

    static func apply(_ config: DaemonConfig) throws -> DaemonStatus {
        try request(DaemonRequest(cmd: .set, config: config))
    }

    private static func request(_ request: DaemonRequest) throws -> DaemonStatus {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DaemonClientError.connectionFailed(String(cString: strerror(errno)))
        }
        defer { close(fd) }
        FanSocket.configure(fd, timeoutSeconds: 3)

        let result = FanSocket.withAddress { connect(fd, $0, $1) }
        guard result == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED {
                throw DaemonClientError.notRunning
            }
            throw DaemonClientError.connectionFailed(String(cString: strerror(errno)))
        }

        let payload = try JSONEncoder().encode(request)
        guard FanSocket.writeLine(payload, to: fd) else {
            throw DaemonClientError.connectionFailed("short write")
        }
        guard let reply = FanSocket.readLine(from: fd, limit: 1_048_576) else {
            throw DaemonClientError.badResponse("no reply")
        }

        let response: DaemonResponse
        do {
            response = try JSONDecoder().decode(DaemonResponse.self, from: reply)
        } catch {
            throw DaemonClientError.badResponse("\(error)")
        }
        guard response.ok else {
            throw DaemonClientError.daemonError(response.error ?? "request failed")
        }
        guard let status = response.status else {
            throw DaemonClientError.badResponse("no status returned")
        }
        return status
    }
}
