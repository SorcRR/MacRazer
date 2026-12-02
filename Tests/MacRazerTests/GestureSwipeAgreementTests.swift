// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import XCTest
@testable import MacRazer

/// A hold whose slots mix system swipes and other actions is decided by two pieces fed the
/// same movement: the dock swipe (`DockSwipeTracker`, past its 12 point dead zone) and the
/// discrete swipe (`GestureRecognizer`, at 50 points). Thousands of pseudo-random holds, from a
/// fixed seed, through the remapper: every hold ends as exactly one of a swipe that follows
/// the pointer, one action fired once, or the click, and which one is what the rule says for
/// the running net movement. Never both, and never neither once the movement reached 50
/// points.
final class GestureSwipeAgreementTests: XCTestCase {
    private let trigger = 3
    private let scale = DockSwipe.Scale(horizontal: 0.001, vertical: 0.002)
    private let click = RemapAction.mediaKey(code: 16, name: "Play / Pause")
    private let copy = RemapAction.keystroke(keyCode: 8, modifiers: CGEventFlags.maskCommand.rawValue, name: "Copy  ⌘C")
    private let paste = RemapAction.keystroke(keyCode: 9, modifiers: CGEventFlags.maskCommand.rawValue, name: "Paste  ⌘V")
    private let next = RemapAction.mediaKey(code: 17, name: "Next Track")

    private func preset(_ id: String) -> RemapAction { ButtonRemapper.presets.first { $0.id == id }!.action }

    /// SplitMix64: the same holds on every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private enum Outcome: Equatable, CustomStringConvertible {
        case swipe(SystemSwipe)
        case fired(GestureDirection)
        case click

        var description: String {
            switch self {
            case .swipe(let swipe): "swipe \(swipe)"
            case .fired(let direction): "fired \(direction)"
            case .click: "click"
            }
        }
    }

    /// The rule, from the running net movement: a swipe begins the first time it is past the
    /// dead zone the way of a slot that follows the pointer; otherwise the action of the way
    /// it goes fires the first time it reaches 50 points; otherwise the release is the click.
    /// An exact diagonal is horizontal. `slots` nil: nothing follows the pointer.
    private func expected(_ moves: [(Double, Double)], slots: SystemSwipeSlots?) -> (Outcome, reached: Bool) {
        var x = 0.0, y = 0.0
        var reached = false
        for (dx, dy) in moves {
            x += dx
            y += dy
            let far = max(abs(x), abs(y))
            let direction: GestureDirection = abs(x) >= abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .down : .up)
            if far >= GestureRecognizer.threshold { reached = true }
            if let slots, far > DockSwipeTracker.deadZone, let swipe = slots[direction] { return (.swipe(swipe), reached) }
            if far >= GestureRecognizer.threshold { return (.fired(direction), reached) }
        }
        return (.click, reached)
    }

    private func swipe(of frame: DockSwipe.Frame) -> SystemSwipe {
        switch (frame.kind, frame.progress < 0) {
        case (.vertical, true): .missionControl
        case (.vertical, false): .appExpose
        case (.horizontal, true): .spaceLeft
        case (.horizontal, false): .spaceRight
        }
    }

    /// One hold's movement: mostly small steps, some larger, some exact diagonals, and some
    /// fractions of a point, so the holds often start one way and turn, and land on 12 and 50.
    private func hold(_ rng: inout Seeded) -> [(Double, Double)] {
        (0..<Int.random(in: 1...30, using: &rng)).map { _ in
            let kind = Int.random(in: 0..<100, using: &rng)
            var dx: Double, dy: Double
            switch kind {
            case 0..<65:
                dx = Double(Int.random(in: -8...8, using: &rng))
                dy = Double(Int.random(in: -8...8, using: &rng))
            case 65..<82:
                dx = Double(Int.random(in: -25...25, using: &rng))
                dy = Double(Int.random(in: -25...25, using: &rng))
            case 82..<92:
                dx = Double(Int.random(in: -70...70, using: &rng))
                dy = Double(Int.random(in: -70...70, using: &rng))
            default:
                let d = Double(Int.random(in: 1...30, using: &rng))
                dx = Bool.random(using: &rng) ? d : -d
                dy = Bool.random(using: &rng) ? d : -d
            }
            if Int.random(in: 0..<5, using: &rng) == 0 {
                dx += 0.25
                dy -= 0.5
            }
            return (dx, dy)
        }
    }

    private struct Case {
        let name: String
        let bindings: GestureBindings
        /// The slots that follow the pointer, nil for none.
        let slots: SystemSwipeSlots?
        /// The swipes whose trackpad gesture is off in the Dock.
        var off: Set<SystemSwipe> = []
        var followsPointer = true
    }

    private var cases: [Case] {
        let mc = preset("missionControl"), ae = preset("appExpose"), sl = preset("spaceLeft"), sr = preset("spaceRight")
        return [
            Case(name: "the defaults", bindings: .defaults(click: click),
                 slots: SystemSwipeSlots(up: .missionControl, left: .spaceRight, right: .spaceLeft)),
            Case(name: "all four", bindings: GestureBindings(click: click, up: mc, down: ae, left: sl, right: sr),
                 slots: SystemSwipeSlots(up: .missionControl, down: .appExpose, left: .spaceLeft, right: .spaceRight)),
            Case(name: "the Spaces only", bindings: GestureBindings(click: click, up: copy, down: paste, left: sl, right: sr),
                 slots: SystemSwipeSlots(left: .spaceLeft, right: .spaceRight)),
            Case(name: "one swipe", bindings: GestureBindings(click: click, up: copy, down: paste, left: next, right: sr),
                 slots: SystemSwipeSlots(right: .spaceRight)),
            Case(name: "App Exposé off", bindings: GestureBindings(click: click, up: mc, down: ae, left: copy, right: paste),
                 slots: SystemSwipeSlots(up: .missionControl), off: [.appExpose]),
            Case(name: "following the pointer off", bindings: .defaults(click: click), slots: nil, followsPointer: false),
            // After the others, so their holds stay the ones the seed has always given them.
            Case(name: "Mission Control off", bindings: .defaults(click: click),
                 slots: SystemSwipeSlots(left: .spaceRight, right: .spaceLeft), off: [.missionControl]),
            Case(name: "the Spaces off", bindings: GestureBindings(click: click, up: mc, down: ae, left: sl, right: sr),
                 slots: SystemSwipeSlots(up: .missionControl, down: .appExpose), off: [.spaceLeft, .spaceRight]),
            Case(name: "every gesture off", bindings: GestureBindings(click: click, up: mc, down: ae, left: sl, right: sr),
                 slots: nil, off: Set(SystemSwipe.allCases)),
        ]
    }

    private final class Recorded {
        var actions: [RemapAction] = []
        var frames: [DockSwipe.Frame] = []
        var now: TimeInterval = 100
    }

    private let suite = "MacRazerTests.GestureSwipeAgreement"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testEveryHoldIsOneSwipeOneActionOrTheClick() {
        var rng = Seeded(state: 0x5EED_174)
        var tally: [String: Int] = [:]
        for test in cases {
            let recorded = Recorded()
            let scale = scale, off = test.off
            let output = DockSwipeOutput(send: { recorded.frames.append($0) }, scale: { scale },
                                         enabled: { !off.contains($0) })
            let defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            let r = ButtonRemapper(defaults: defaults, actionEmitter: { recorded.actions.append($0) },
                                   dockSwipes: output, clock: { recorded.now })
            r.systemSwipesFollowPointer = test.followsPointer
            let byDirection: [(GestureDirection, RemapAction)] = GestureDirection.allCases.map {
                ($0, test.bindings.action(for: $0))
            }
            for index in 0..<600 {
                let moves = hold(&rng)
                recorded.actions = []
                recorded.frames = []
                r.beginGesture(test.bindings, trigger: trigger)
                XCTAssertEqual(r.gestureHold?.swipe == nil, test.slots == nil, test.name)
                for (dx, dy) in moves {
                    recorded.now += 0.008
                    r.moveGesture(dx: dx, dy: dy, trigger: trigger)
                }
                recorded.now += 0.008
                r.endGesture(trigger: trigger)
                XCTAssertNil(r.gestureHold)
                let actions = recorded.actions, frames = recorded.frames

                let name = "\(test.name), hold \(index): \(moves)"
                let (want, reached) = expected(moves, slots: test.slots)
                let got: Outcome
                if let first = frames.first {
                    XCTAssertEqual(first.phase, .began, name)
                    XCTAssertEqual(frames.filter { $0.phase == .began }.count, 1, name)
                    XCTAssertTrue(frames.last?.phase.isEnd == true, "\(name): the release ends it")
                    XCTAssertEqual(frames.filter { $0.phase.isEnd }.count, 1, name)
                    XCTAssertEqual(actions, [], "\(name): a swipe and nothing else, the click included")
                    got = .swipe(swipe(of: first))
                } else if actions == [click] {
                    got = .click
                } else {
                    XCTAssertEqual(actions.count, 1, "\(name): one action, once, and no click: \(actions)")
                    let fired = byDirection.filter { $0.1 == actions.first }.map(\.0)
                    XCTAssertEqual(fired.count, 1, "\(name): \(actions)")
                    got = fired.first.map(Outcome.fired) ?? .click
                }
                XCTAssertEqual(got, want, name)
                if reached { XCTAssertNotEqual(got, .click, "\(name): 50 points is never a click") }
                tally["\(want)".components(separatedBy: " ").first!, default: 0] += 1
            }
        }
        // The seed has to reach every kind of ending, or the test proves less than it says.
        for kind in ["swipe", "fired", "click"] {
            XCTAssertGreaterThan(tally[kind] ?? 0, 100, "\(kind): \(tally)")
        }
    }
}
