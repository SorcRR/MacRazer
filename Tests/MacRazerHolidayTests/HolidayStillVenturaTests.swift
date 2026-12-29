// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazerHoliday

final class HolidayStillVenturaTests: XCTestCase {
    private func moves(still: Bool, major: Int, minor: Int = 0) -> Bool {
        Holiday.decorationsMove(still: still, system: .init(majorVersion: major, minorVersion: minor, patchVersion: 1))
    }

    func testDecorationsHoldStillOnVentura() {
        XCTAssertFalse(moves(still: false, major: 13))
        XCTAssertFalse(moves(still: false, major: 13, minor: 7))
    }

    func testDecorationsMoveOnLaterSystemsUnlessStill() {
        for major in [14, 15, 26, 27] {
            XCTAssertTrue(moves(still: false, major: major))
            XCTAssertFalse(moves(still: true, major: major))
        }
    }
}
