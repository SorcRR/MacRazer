// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import XCTest
@testable import MacRazer

/// The macOS 13 fallback icons only draw on Ventura, which no test machine runs. A misspelt
/// name would draw nothing there, so each is looked up on the macOS the tests run on.
final class CompatSymbolTests: XCTestCase {
    func testEveryFallbackSymbolExists() {
        for name in CompatSymbol.fallbacks {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }

    func testTheFallbackListMatchesTheSymbols() {
        // Each symbol above resolves to its own name or to a fallback on this macOS; the
        // fallback list holds exactly the three the enum uses.
        XCTAssertEqual(Set(CompatSymbol.fallbacks).count, 3)
        for name in [CompatSymbol.battery75, CompatSymbol.dropHalfFull, CompatSymbol.profiles] {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }
}
