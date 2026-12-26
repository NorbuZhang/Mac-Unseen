// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// A connection can be present even when macOS exposes no SOP' identity.
struct USBCable: Equatable, Sendable {
    var connectionID: String?
    var rating: Rating?

    enum Rating: Equatable, Sendable {
        case usb2, gen1, gen2, gen3, gen4

        var label: String {
            switch self {
            case .usb2: "USB 2.0 · 480 Mb/s"
            case .gen1: "USB 3.2 Gen 1 · 5 Gb/s"
            case .gen2: "USB 3.2 / USB4 · 20 Gb/s"
            case .gen3: "Thunderbolt 3/4 / USB4 · 40 Gb/s"
            case .gen4: "Thunderbolt 5 / USB4 · 80 Gb/s"
            }
        }

        // USB PD Discover Identity, SOP' only. IOKit returns each VDO as
        // four little-endian bytes. VDO1[2:0] is the USB highest speed.
        static func decode(_ metadata: [String: Any]) -> Self? {
            guard let type = metadata["Product Type"] as? Int, type == 3 || type == 4,
                  let words = metadata["VDOs"] as? [Data], words.count >= 4,
                  words.prefix(4).allSatisfy({ $0.count == 4 }),
                  let first = words[3].first else { return nil }
            let speed = first & 7
            if type == 4 && speed >= 2 {
                // Active cable VDO2 bit 8 is set when USB4 is unsupported.
                guard words.count >= 5, words[4].count == 4,
                      let flags = words[4].dropFirst().first, flags & 1 == 0 else { return nil }
            }
            switch speed {
            case 0: return .usb2
            case 1: return .gen1
            case 2: return .gen2
            case 3: return .gen3
            case 4: return .gen4
            default: return nil
            }
        }
    }
}

extension PortSnapshot {
    var linkDescription: String {
        let rate = AppLocalization.language == .simplifiedChinese
            ? speed.replacingOccurrences(of: "Up to ", with: "最高 ") : speed
        return [protocolName, rate].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var specification: String {
        if connected, let rating = cableRating { return tr("线缆") + " · " + rating.label }
        if connected && protocolName.isEmpty && speed.isEmpty { return tr("线缆规格未知") }
        return [tr(connected ? "链路" : "接口"), linkDescription]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
