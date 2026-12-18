// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

final class DownloadPacingTests: XCTestCase {
    private let full = DownloadPacing.minimumDuration

    /// The bug: a download done in 0.2 s showed a full bar at once.
    func testFastDownloadFillsOverTheMinimum() {
        XCTAssertEqual(DownloadPacing.shown(real: 1, elapsed: 0), 0)
        XCTAssertLessThan(DownloadPacing.shown(real: 1, elapsed: 0.2), 0.05)
        XCTAssertEqual(DownloadPacing.shown(real: 1, elapsed: full / 2), 0.5, accuracy: 0.0001)
        XCTAssertEqual(DownloadPacing.shown(real: 1, elapsed: full), 1)
    }

    func testSlowDownloadFollowsTheRealBytes() {
        XCTAssertEqual(DownloadPacing.shown(real: 0.3, elapsed: 10), 0.3)
        XCTAssertEqual(DownloadPacing.shown(real: 0.3, elapsed: full), 0.3)
    }

    func testNeverRunsBackwardsAsTimePasses() {
        var last = 0.0
        for step in 0...50 {
            let now = DownloadPacing.shown(real: 1, elapsed: Double(step) * full / 40)
            XCTAssertGreaterThanOrEqual(now, last)
            last = now
        }
        XCTAssertEqual(last, 1)
    }

    func testOutOfRangeInputsAreClamped() {
        XCTAssertEqual(DownloadPacing.shown(real: 1.4, elapsed: 99), 1)
        XCTAssertEqual(DownloadPacing.shown(real: -0.2, elapsed: 99), 0)
        XCTAssertEqual(DownloadPacing.shown(real: 1, elapsed: -1), 0)
    }

    /// The rest of the minimum for a fast download, and always a short hold at 100%, so the
    /// full bar is seen before "Installing…".
    func testRemainingWaitCoversTheMinimumThenHoldsAtFull() {
        let hold = DownloadPacing.landingHold
        XCTAssertGreaterThan(hold, 0)
        XCTAssertEqual(DownloadPacing.remainingWait(elapsed: 0.5), full - 0.5 + hold, accuracy: 0.0001)
        XCTAssertEqual(DownloadPacing.remainingWait(elapsed: full), hold, accuracy: 0.0001)
        XCTAssertEqual(DownloadPacing.remainingWait(elapsed: 30), hold, accuracy: 0.0001)
    }
}
