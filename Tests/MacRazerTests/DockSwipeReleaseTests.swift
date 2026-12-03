// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import XCTest
@testable import MacRazer

/// How a dock swipe ends as the button comes up (`DockSwipeTracker.end(at:)`), across what
/// changes the pointer's reports: the report rate (Bluetooth's 125 Hz and a cable's 1000 Hz),
/// the axis, and the screen and number of Spaces. A hand that really goes back cancels; one
/// that settles and nudges back ends with no velocity, the same frame every time.
final class DockSwipeReleaseTests: XCTestCase {
    private let rates: [Double] = [125, 1000]

    /// Real scales: a small screen and a large one, with one, three and sixteen Spaces.
    private let scales: [DockSwipe.Scale] = [
        .screen(size: CGSize(width: 1440, height: 900), spaces: 1),
        .screen(size: CGSize(width: 1440, height: 900), spaces: 3),
        .screen(size: CGSize(width: 6016, height: 3384), spaces: 16),
    ]

    private let slots = SystemSwipeSlots(up: .missionControl, down: .appExpose, left: .spaceLeft, right: .spaceRight)

    /// One axis of a swipe: right towards Space Right, or up towards Mission Control.
    private struct Axis {
        let name: String
        /// The pointer's sign along the axis that heads for the swipe.
        let forward: Double
        let horizontal: Bool
    }

    private let axes = [Axis(name: "right, Space Right", forward: 1, horizontal: true),
                        Axis(name: "up, Mission Control", forward: -1, horizontal: false)]

    /// `count` reports of `step` points along `axis` (signed with the pointer), `interval`
    /// seconds apart, the first `interval` after `time`, which moves on to the last.
    private func reports(_ t: inout DockSwipeTracker, _ time: inout TimeInterval, _ axis: Axis,
                         count: Int, step: Double, interval: TimeInterval) {
        for _ in 0..<count {
            time += interval
            _ = axis.horizontal ? t.move(dx: step, dy: 0, at: time) : t.move(dx: 0, dy: step, at: time)
        }
    }

    /// A tracker that has gone 300 points towards the swipe at 1500 points per second, at `rate`.
    private func swiped(_ axis: Axis, scale: DockSwipe.Scale, rate: Double,
                        time: inout TimeInterval) -> DockSwipeTracker {
        var t = DockSwipeTracker(slots: slots, scale: scale, at: 0)
        let step = 1500 / rate
        reports(&t, &time, axis, count: Int((300 / step).rounded()), step: axis.forward * step, interval: 1 / rate)
        XCTAssertTrue(t.isSwiping)
        return t
    }

    /// Going back on purpose cancels at either report rate, on either axis, on any screen with
    /// any number of Spaces, whether the release comes with the last report or one report
    /// later: 60 points at 600 points per second straight after a fast swipe, and a slower,
    /// longer pull back, 150 points at 300 points per second.
    func testADeliberateReturnCancelsAtEitherReportRate() throws {
        let returns: [(points: Double, speed: Double)] = [(60, 600), (150, 300)]
        for rate in rates {
            for axis in axes {
                for scale in scales {
                    for back in returns {
                        for releaseAfter in [0, 1 / rate] {
                            let name = "\(Int(rate)) Hz, \(axis.name), \(scale.horizontal) a point, "
                                + "\(Int(back.points)) points back at \(Int(back.speed)), released \(releaseAfter) s later"
                            var time = 0.0
                            var t = swiped(axis, scale: scale, rate: rate, time: &time)
                            let step = back.speed / rate
                            reports(&t, &time, axis, count: Int((back.points / step).rounded()),
                                    step: -axis.forward * step, interval: 1 / rate)
                            let progress = t.progress
                            let end = try XCTUnwrap(t.end(at: time + releaseAfter), name)
                            XCTAssertEqual(end.phase, .cancelled, name)
                            XCTAssertEqual(end.progress, progress, name)
                            XCTAssertNotEqual(end.progress, 0, "\(name): still short of the start")
                            XCTAssertLessThan(end.velocity * end.progress, 0, "\(name): heading back")
                        }
                    }
                }
            }
        }
    }

    /// Settling after the swipe and nudging back a little before letting go ends the swipe,
    /// never with a velocity against the progress, at either report rate, on either axis and
    /// screen: a single point, a few one-point reports at Bluetooth's interval, and the same few
    /// points in fractions of a point at a cable's 1000 Hz.
    func testSettlingAndNudgingBackEndsWithNoVelocityAtEitherReportRate() throws {
        let nudges: [(name: String, count: Int, step: Double, interval: TimeInterval)] = [
            ("one point", 1, 1, 0.008),
            ("three points 8 ms apart", 3, 1, 0.008),
            ("five points 8 ms apart", 5, 1, 0.008),
            ("3 points in quarter points 1 ms apart", 12, 0.25, 0.001),
            ("2 points in half points 2 ms apart", 4, 0.5, 0.002),
        ]
        for rate in rates {
            for axis in axes {
                for scale in scales {
                    for pause in [0.3, 0.5] {
                        for nudge in nudges {
                            for releaseAfter in [0, 1 / rate] {
                                let name = "\(Int(rate)) Hz, \(axis.name), \(scale.horizontal) a point, pause \(pause) s, "
                                    + "\(nudge.name), released \(releaseAfter) s later"
                                var time = 0.0
                                var t = swiped(axis, scale: scale, rate: rate, time: &time)
                                time += pause - nudge.interval
                                reports(&t, &time, axis, count: nudge.count, step: -axis.forward * nudge.step,
                                        interval: nudge.interval)
                                let progress = t.progress
                                let end = try XCTUnwrap(t.end(at: time + releaseAfter), name)
                                XCTAssertEqual(end.phase, .ended, name)
                                XCTAssertEqual(end.progress, progress, name)
                                // 0 when the hand reads as heading back; when a single point is
                                // still outweighed by the swipe's faded speed, a sliver of that,
                                // with the progress. Never a velocity against it.
                                XCTAssertGreaterThanOrEqual(end.velocity * end.progress, 0, name)
                                XCTAssertLessThan(abs(end.velocity), 1 * scale.perPoint(axis.horizontal ? .horizontal : .vertical),
                                                  "\(name): under a point per second")
                                if end.velocity == 0 { XCTAssertEqual(end.velocity.sign, .plus, "\(name): no negative zero") }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The floor is the pointer's own speed: a steady pull back just under it ends, just over
    /// it cancels, at either report rate and whatever the screen or the number of Spaces.
    func testTheFloorIsThePointersSpeedAtEitherRateOnEveryScreen() throws {
        for rate in rates {
            for axis in axes {
                for scale in scales {
                    for (factor, phase) in [(0.8, DockSwipe.Phase.ended), (1.25, .cancelled)] {
                        let name = "\(Int(rate)) Hz, \(axis.name), \(scale.horizontal) a point, \(factor) times the floor"
                        var time = 0.0
                        var t = swiped(axis, scale: scale, rate: rate, time: &time)
                        let step = DockSwipeTracker.minimumBackSpeed * factor / rate
                        reports(&t, &time, axis, count: Int(0.8 * rate), step: -axis.forward * step, interval: 1 / rate)
                        let end = try XCTUnwrap(t.end(at: time), name)
                        XCTAssertEqual(end.phase, phase, name)
                        XCTAssertNotEqual(end.progress, 0, "\(name): still short of the start")
                        if phase == .ended { XCTAssertEqual(end.velocity, 0, name) }
                    }
                }
            }
        }
    }

    /// A stop near halfway, where the Dock goes by the progress alone, gives the same end every
    /// time: `ended` with the progress as it stands, a velocity of exactly 0 after a drift back
    /// below the floor, and one faded to almost nothing, never against the progress, after a
    /// hand that stayed still. On either axis and screen. Nothing after it.
    func testAStopNearHalfwayEndsTheSameWayEveryTime() throws {
        for axis in axes {
            for scale in scales {
                let perPoint = scale.perPoint(axis.horizontal ? .horizontal : .vertical)
                let halfway = 0.5 / perPoint
                for overshoot in [-2.0, 0, 2] {
                    for drift in [0.0, 1, 3] {
                        let name = "\(axis.name), \(scale.horizontal) a point, \(overshoot) points past halfway, "
                            + "\(drift) back"
                        var t = DockSwipeTracker(slots: slots, scale: scale, at: 0)
                        var time = 0.0
                        let reportsOut = Int(((halfway + overshoot) / 10).rounded(.down))
                        reports(&t, &time, axis, count: reportsOut, step: axis.forward * 10, interval: 0.008)
                        let rest = halfway + overshoot - Double(reportsOut) * 10
                        reports(&t, &time, axis, count: 1, step: axis.forward * rest, interval: 0.008)
                        time += 0.4
                        if drift > 0 { reports(&t, &time, axis, count: 1, step: -axis.forward * drift, interval: 0.008) }
                        var again = t
                        let progress = t.progress
                        XCTAssertEqual(abs(progress), 0.5, accuracy: 6 * perPoint, name)
                        let end = try XCTUnwrap(t.end(at: time + 0.008), name)
                        XCTAssertEqual(end, again.end(at: time + 0.008), "\(name): the same end")
                        XCTAssertEqual(end.phase, .ended, name)
                        XCTAssertEqual(end.progress, progress, name)
                        if drift > 0 {
                            XCTAssertEqual(end.velocity, 0, name)
                        } else {
                            XCTAssertGreaterThanOrEqual(end.velocity * end.progress, 0, "\(name): never against the progress")
                            XCTAssertEqual(end.velocity, 0, accuracy: 1e-3, "\(name): faded after 0.4 s still")
                        }
                        XCTAssertEqual(t.state, .finished, name)
                        XCTAssertNil(t.end(at: time + 0.1), "\(name): ended once")
                        XCTAssertNil(t.move(dx: 50, dy: 50, at: time + 0.2), "\(name): nothing after the end")
                    }
                }
            }
        }
    }
}
