// SPDX-FileCopyrightText: 2026 Xuanyu Zhang (Mac Unseen, https://github.com/NorbuZhang/Mac-Unseen)
// SPDX-License-Identifier: MPL-2.0

import SwiftUI
import XCTest
@testable import MacUnseen

final class FormaAppearanceTests: XCTestCase {
    func testSettingsReadTheOriginalToolbarValues() throws {
        let values: [ColorScheme?] = [nil, .light, .dark]
        for (rawValue, expected) in values.enumerated() {
            let savedChoice = try XCTUnwrap(FormaAppearance(rawValue: rawValue))
            XCTAssertEqual(savedChoice.colorScheme, expected)
        }
    }
}
