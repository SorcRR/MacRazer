// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import os
import XCTest
@testable import MacRazer

/// The rules that tell a side button's key from the keyboard's, by time. Stamps in ms here,
/// turned to nanoseconds by `ms`.
final class SideKeyMatcherTests: XCTestCase {
    private func ms(_ value: Double) -> UInt64 { UInt64(1_000_000_000 + value * 1_000_000) }

    private func matcher() -> SideKeyMatcher { SideKeyMatcher() }

    func testAMatchFiresOnceAndItsReleaseIsSwallowed() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0.2), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.lastClaim?.at, ms(0))
        m.hid(key: 1, isDown: false, at: ms(80), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(80)), .swallow)
        XCTAssertEqual(m.counters, .init(matched: 1, late: 0, unmatchedRecords: 0))
        XCTAssertTrue(m.swallowed.isEmpty)
    }

    /// A repeat made just before the mouse let go reaches the tap after the release was recorded
    /// (a busy main thread): it is still the mouse's, and swallowed, so no lone key down reaches
    /// an app. One made after the release passes.
    func testARepeatMadeBeforeTheReleaseIsTheMousesEvenWhenItComesAfter() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        m.hid(key: 1, isDown: false, at: ms(600), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(595), isRepeat: true, eligible: true), .swallow)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(610), isRepeat: true, eligible: true), .pass, "made after the release")
        XCTAssertEqual(m.keyDown(key: 1, at: nil, isRepeat: true, eligible: true), .pass, "no stamp, not held")
        XCTAssertEqual(m.keyUp(key: 1, at: ms(600)), .swallow)
    }

    /// The keyboard holds the key, the mouse's press of it goes through first (its record came
    /// late), and is let go. The tap must still know the keyboard holds the key: a side press
    /// after that is swallowed, and the keyboard's release, with no record, is the keyboard's.
    func testTheMousesPassedReleaseLeavesTheKeyboardsPressKnown() {
        var m = matcher()
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(100), isRepeat: false, eligible: true), .pass)
        m.hid(key: 1, isDown: true, at: ms(100), source: 1)
        m.hid(key: 1, isDown: false, at: ms(200), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(200)), .pass)
        XCTAssertEqual(m.passedDown, [1], "the keyboard still holds it")
        m.hid(key: 1, isDown: true, at: ms(300), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(300), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(400)), .pass, "the keyboard's release")
        m.hid(key: 1, isDown: false, at: ms(500), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(500)), .swallow, "the mouse's release")
        XCTAssertTrue(m.passedDown.isEmpty)
        XCTAssertTrue(m.swallowed.isEmpty)
    }

    /// The tap sees the down before its record: it passes, and so do its repeats and its up.
    /// The record that comes after is spent on it, counted late.
    func testTheTapFirstLetsThePressThrough() {
        var m = matcher()
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.hid(key: 1, isDown: true, at: ms(0), source: 1), .late(tapAt: ms(0)))
        XCTAssertEqual(m.keyDown(key: 1, at: ms(500), isRepeat: true, eligible: true), .pass)
        m.hid(key: 1, isDown: false, at: ms(600), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(600)), .pass)
        // A keyboard press of the same key a little later doesn't claim the spent record.
        XCTAssertEqual(m.keyDown(key: 1, at: ms(20), isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.counters.late, 1)
        XCTAssertEqual(m.counters.matched, 0)
    }

    /// A stalled main thread: the press and the release are both recorded before the tap
    /// gets the down, 400 ms late. Nothing was thrown away, so both are swallowed.
    func testALateTapStillFindsItsPress() {
        var m = matcher()
        m.hid(key: 3, isDown: true, at: ms(0), source: 1)
        m.hid(key: 3, isDown: false, at: ms(90), source: 1)
        XCTAssertEqual(m.keyDown(key: 3, at: ms(0.1), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.keyUp(key: 3, at: ms(90.1)), .swallow)
    }

    func testAllTwelveInterleavedAndLate() {
        var m = matcher()
        for key in 1...12 {
            m.hid(key: key, isDown: true, at: ms(Double(key) * 30), source: 1)
            m.hid(key: key, isDown: false, at: ms(Double(key) * 30 + 15), source: 1)
        }
        for key in 1...12 {
            XCTAssertEqual(m.keyDown(key: key, at: ms(Double(key) * 30), isRepeat: false, eligible: true), .swallowAndFire, "\(key)")
            XCTAssertEqual(m.keyUp(key: key, at: ms(Double(key) * 30 + 15)), .swallow, "\(key)")
        }
        XCTAssertEqual(m.counters.matched, 12)
    }

    func testTheWindowsEdges() {
        let window = SideKeyMatcher.defaultWindow
        for (offset, expected) in [(window, SideKeyMatcher.Verdict.swallowAndFire), (window + 1, .pass)] {
            for sign in [1, -1] {
                var m = matcher()
                m.hid(key: 1, isDown: true, at: ms(100), source: 1)
                let at = sign > 0 ? ms(100) + offset : ms(100) - offset
                XCTAssertEqual(m.keyDown(key: 1, at: at, isRepeat: false, eligible: true), expected, "\(offset) \(sign)")
            }
        }
    }

    func testTheKeyboardAloneAlwaysPasses() {
        var m = matcher()
        for key in [1, 5, 12] {
            XCTAssertEqual(m.keyDown(key: key, at: ms(0), isRepeat: false, eligible: true), .pass)
            XCTAssertEqual(m.keyDown(key: key, at: ms(500), isRepeat: true, eligible: true), .pass)
            XCTAssertEqual(m.keyUp(key: key, at: ms(600)), .pass)
        }
        XCTAssertEqual(m.counters, .init())
    }

    func testAnIneligibleKeyPasses() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: false), .pass)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(50)), .pass)
    }

    /// The same number on both at once, mouse first: one down swallowed, one passed, each up
    /// goes the way of its own down.
    func testMouseThenKeyboardOnTheSameKey() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(100), isRepeat: false, eligible: true), .pass, "the keyboard's")
        XCTAssertEqual(m.keyDown(key: 1, at: ms(600), isRepeat: true, eligible: true), .pass, "repeats follow the last press")
        // The mouse lets go first: its own up record swallows its up.
        m.hid(key: 1, isDown: false, at: ms(700), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(700)), .swallow)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(900)), .pass, "the keyboard's")
        XCTAssertTrue(m.swallowed.isEmpty)
        XCTAssertTrue(m.passedDown.isEmpty)
    }

    func testKeyboardThenMouseOnTheSameKey() {
        var m = matcher()
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .pass, "the keyboard's")
        m.hid(key: 1, isDown: true, at: ms(200), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(200), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(700), isRepeat: true, eligible: true), .swallow, "repeats follow the mouse, which holds it")
        // The keyboard lets go first: no up record from the mouse, so it passes.
        XCTAssertEqual(m.keyUp(key: 1, at: ms(800)), .pass)
        m.hid(key: 1, isDown: false, at: ms(900), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(900)), .swallow)
        XCTAssertTrue(m.swallowed.isEmpty)
        XCTAssertTrue(m.passedDown.isEmpty)
    }

    func testARecordIsUsedOnce() {
        var m = matcher()
        m.hid(key: 2, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 2, at: ms(1), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.keyDown(key: 2, at: ms(2), isRepeat: false, eligible: true), .pass)
    }

    func testRepeats() {
        var m = matcher()
        // A swallowed down's repeats are swallowed and fire nothing, while the mouse holds it.
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(500), isRepeat: true, eligible: true), .swallow)
        // Once the mouse lets go, repeats pass even though the tap never saw the up.
        m.hid(key: 1, isDown: false, at: ms(600), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(650), isRepeat: true, eligible: true), .pass)
        // A passed down's repeats pass.
        XCTAssertEqual(m.keyDown(key: 4, at: ms(0), isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.keyDown(key: 4, at: ms(500), isRepeat: true, eligible: true), .pass)
    }

    /// Bluetooth delivers each press on two HID devices, sometimes one device's press and
    /// release before the other's.
    func testCopiesFromTwoDevicesCountOnce() {
        var m = matcher()
        XCTAssertEqual(m.hid(key: 1, isDown: true, at: ms(0), source: 1), .recorded)
        XCTAssertEqual(m.hid(key: 1, isDown: false, at: ms(60), source: 1), .recorded)
        XCTAssertEqual(m.hid(key: 1, isDown: true, at: ms(0.3), source: 2), .duplicate(gap: 300_000))
        XCTAssertEqual(m.hid(key: 1, isDown: false, at: ms(60.2), source: 2), .duplicate(gap: 200_000))
        XCTAssertEqual(m.records.count, 2)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(60)), .swallow)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(1), isRepeat: false, eligible: true), .pass, "no second record")
        // A copy from the second device that's out of the duplicate window is its own edge.
        XCTAssertEqual(m.hid(key: 1, isDown: true, at: ms(70), source: 2), .recorded)
    }

    func testTwoSideButtonsHeldAtOnce() {
        for upFirst in [1, 2] {
            var m = matcher()
            m.hid(key: 1, isDown: true, at: ms(0), source: 1)
            m.hid(key: 2, isDown: true, at: ms(30), source: 1)
            XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
            XCTAssertEqual(m.keyDown(key: 2, at: ms(30), isRepeat: false, eligible: true), .swallowAndFire)
            XCTAssertEqual(m.held, [1, 2])
            let other = upFirst == 1 ? 2 : 1
            m.hid(key: upFirst, isDown: false, at: ms(100), source: 1)
            XCTAssertEqual(m.keyUp(key: upFirst, at: ms(100)), .swallow)
            m.hid(key: other, isDown: false, at: ms(150), source: 1)
            XCTAssertEqual(m.keyUp(key: other, at: ms(150)), .swallow)
            XCTAssertTrue(m.swallowed.isEmpty)
        }
    }

    /// Its release went missing: the next press starts over, and the keyboard is never blocked.
    func testAFreshDownForAStillSwallowedKeyStartsOver() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        m.hid(key: 1, isDown: true, at: ms(1000), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(1000), isRepeat: false, eligible: true), .swallowAndFire)
        m.hid(key: 1, isDown: false, at: ms(1100), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(1100)), .swallow)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(2000), isRepeat: false, eligible: true), .pass, "the keyboard's")
        XCTAssertEqual(m.keyUp(key: 1, at: ms(2100)), .pass)
    }

    /// A stuck `swallowed` can't block the keyboard's next press, its repeats or its up.
    func testAStuckSwallowedKeyDoesntBlockTheKeyboard() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        m.hid(key: 1, isDown: false, at: ms(50), source: 1) // the tap never sees this up
        XCTAssertEqual(m.keyDown(key: 1, at: ms(5000), isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(5500), isRepeat: true, eligible: true), .pass)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(5600)), .pass)
    }

    func testUnusableStampsNeverMatch() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: 0, isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.keyDown(key: 1, at: nil, isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(10_000), isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.counters.matched, 0)
    }

    func testCapacityDropsTheOldestAndCountsItUnmatched() {
        var m = SideKeyMatcher(capacity: 64)
        for i in 0..<70 { m.hid(key: 1, isDown: true, at: ms(Double(i) * 100), source: 1) }
        XCTAssertEqual(m.records.count, 64)
        XCTAssertEqual(m.counters.unmatchedRecords, 6)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .pass, "the oldest is gone")
        XCTAssertEqual(m.keyDown(key: 1, at: ms(6900), isRepeat: false, eligible: true), .swallowAndFire)
        XCTAssertEqual(m.unclaimedDowns, 63)
    }

    func testSourceGoneAndResetDropRecordsAndState() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        m.hid(key: 2, isDown: true, at: ms(10), source: 2)
        XCTAssertEqual(m.keyDown(key: 2, at: ms(10), isRepeat: false, eligible: true), .swallowAndFire)
        m.sourceGone(1)
        XCTAssertEqual(m.held, [2])
        XCTAssertEqual(m.counters.unmatchedRecords, 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .pass)
        m.reset()
        XCTAssertTrue(m.records.isEmpty)
        XCTAssertTrue(m.held.isEmpty)
        XCTAssertTrue(m.swallowed.isEmpty)
        XCTAssertTrue(m.passedDown.isEmpty)
        XCTAssertEqual(m.keyUp(key: 2, at: ms(100)), .pass, "a release after a reset isn't the mouse's")
    }

    func testResetTapStateKeepsRecords() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        m.resetTapState()
        XCTAssertEqual(m.keyUp(key: 1, at: ms(80)), .pass, "macOS turned the tap off: the next up is the keyboard's")
        m.hid(key: 2, isDown: true, at: ms(100), source: 1)
        XCTAssertEqual(m.keyDown(key: 2, at: ms(100), isRepeat: false, eligible: true), .swallowAndFire)
    }

    /// The tap was switched off for a moment while a mapped side button was held: its repeats
    /// stay swallowed, so the app doesn't type the number over and over. Its release goes
    /// through, as a repeat or a keyboard press may have reached the app while the tap was off.
    func testAHeldSideKeyKeepsItsRepeatsAcrossABriefTapOutage() {
        var m = matcher()
        m.hid(key: 1, isDown: true, at: ms(0), source: 1)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(0), isRepeat: false, eligible: true), .swallowAndFire)
        m.resetTapState(keepingHeld: true)
        XCTAssertEqual(m.keyDown(key: 1, at: ms(500), isRepeat: true, eligible: true), .swallow)
        m.hid(key: 1, isDown: false, at: ms(700), source: 1)
        XCTAssertEqual(m.keyUp(key: 1, at: ms(700)), .pass, "an up without its down is harmless")
        XCTAssertTrue(m.swallowed.isEmpty)

        // Released while the tap was off: nothing is kept, and the keyboard's key is its own.
        m.hid(key: 2, isDown: true, at: ms(1000), source: 1)
        XCTAssertEqual(m.keyDown(key: 2, at: ms(1000), isRepeat: false, eligible: true), .swallowAndFire)
        m.hid(key: 2, isDown: false, at: ms(1100), source: 1)
        m.resetTapState(keepingHeld: true)
        XCTAssertEqual(m.keyDown(key: 2, at: ms(2000), isRepeat: false, eligible: true), .pass)
        XCTAssertEqual(m.keyDown(key: 2, at: ms(2300), isRepeat: true, eligible: true), .pass)
        XCTAssertEqual(m.keyUp(key: 2, at: ms(2400)), .pass)

        // A plain reset keeps nothing.
        m.hid(key: 4, isDown: true, at: ms(4000), source: 1)
        XCTAssertEqual(m.keyDown(key: 4, at: ms(4000), isRepeat: false, eligible: true), .swallowAndFire)
        m.resetTapState()
        XCTAssertEqual(m.keyDown(key: 4, at: ms(4500), isRepeat: true, eligible: true), .pass)
    }

    /// The shared buffer under load from two threads: no record is claimed twice.
    func testEachRecordIsClaimedAtMostOnceAcrossThreads() {
        let edges = SideKeyEdges(SideKeyMatcher(capacity: 64))
        let presses = 5000
        let group = DispatchGroup()
        let fired = OSAllocatedUnfairLock(initialState: 0)
        let ms = self.ms
        DispatchQueue.global(qos: .userInteractive).async(group: group) {
            for i in 0..<presses { edges.record(key: i % 12, isDown: true, at: ms(Double(i) * 50), source: 1) }
        }
        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            for i in 0..<presses {
                // Two tap downs near each record: at most one may claim it.
                for _ in 0..<2 {
                    let (verdict, _) = edges.keyDown(key: i % 12, at: ms(Double(i) * 50), isRepeat: false, eligible: true)
                    if verdict == .swallowAndFire { fired.withLock { $0 += 1 } }
                }
            }
        }
        group.wait()
        let fires = fired.withLock { $0 }
        XCTAssertLessThanOrEqual(fires, presses)
        let counters = edges.counters
        XCTAssertEqual(counters.matched, fires)
        XCTAssertLessThanOrEqual(counters.matched + counters.late, presses)
    }
}
