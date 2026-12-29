// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

final class AccessibilityChangesTests: XCTestCase {
    private func settle(_ seconds: TimeInterval) {
        let done = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 2)
    }

    func testSeveralNotificationsInARowMeanOneLook() {
        let center = NotificationCenter()
        var looks = 0
        let changes = AccessibilityChanges(center: center, delay: 0.05) { looks += 1 }
        for _ in 0..<5 { center.post(name: AccessibilityChanges.name, object: nil) }
        XCTAssertEqual(looks, 0, "the grant may not read right yet")
        settle(0.2)
        XCTAssertEqual(looks, 1)
        center.post(name: AccessibilityChanges.name, object: nil)
        settle(0.2)
        XCTAssertEqual(looks, 2, "a later change is a new look")
        withExtendedLifetime(changes) {}
    }

    func testNothingRunsOnceItIsGone() {
        let center = NotificationCenter()
        var looks = 0
        var changes: AccessibilityChanges? = AccessibilityChanges(center: center, delay: 0.05) { looks += 1 }
        center.post(name: AccessibilityChanges.name, object: nil)
        XCTAssertNotNil(changes)
        changes = nil
        center.post(name: AccessibilityChanges.name, object: nil)
        settle(0.2)
        XCTAssertEqual(looks, 0)
    }
}
