// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import MacUnseen

final class PageCardOrderTests: XCTestCase {
    private func cards(_ ids: [String]) -> [PageCard] {
        ids.map { PageCard(id: $0, title: $0.uppercased()) }
    }

    func testEveryPageHasItsOwnStorageKey() {
        let sections = DashboardSection.allCases
        XCTAssertEqual(Set(sections.map { PageCardOrder.key(for: $0) }).count, sections.count)
    }

    func testDisconnectReorderAndReconnectKeepsDeviceSlot() {
        let initial = cards(["read", "disk.2", "swap", "disk.0"])
        let first = PageCardOrder(saved: Data(), cards: initial)
        let saved = first.saving(["swap", "disk.2", "read", "disk.0"])
        let removed = PageCardOrder(saved: saved, cards: cards(["read", "disk.0", "swap"]))
        XCTAssertEqual(removed.visible.map(\.id), ["swap", "read", "disk.0"])
        let next = removed.saving(["disk.0", "swap", "read"])
        let connected = PageCardOrder(saved: next, cards: initial)
        XCTAssertEqual(connected.visible.map(\.id), ["disk.0", "disk.2", "swap", "read"])
        XCTAssertEqual(PageCardOrder(saved: Data(), cards: initial).visible, initial)
    }

    func testDynamicAndLocalizedTitlesNeverDetermineOrder() throws {
        let data = try JSONEncoder().encode(["b", "b", "old", "a"])
        let updated = [PageCard(id: "a", title: "相同标题"), PageCard(id: "b", title: "相同标题"),
                       PageCard(id: "x,y", title: "新增")]
        let current = PageCardOrder(saved: data, cards: updated)
        XCTAssertEqual(current.visible.map(\.id), ["b", "a", "x,y"])
        let saved = current.saving(["x,y", "a", "b"])
        XCTAssertEqual(PageCardOrder(saved: saved, cards: cards(["b","a","x,y"])).visible.map(\.id), ["x,y","a","b"])
        XCTAssertEqual(PageCardOrder(saved: Data("bad".utf8), cards: updated).visible, updated)
    }
}
