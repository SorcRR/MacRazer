// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import XCTest
@testable import MacRazer

/// Side button 1 of the Naga V2 HyperSpeed and the keyboard's 1, under any order of presses,
/// repeats and releases on either, with changes in between: pausing, mapping and unmapping it,
/// another side button mapped or not (which decides whether the tap keeps the keys), the mouse's
/// record arriving after the tap, a second copy of a record, and an event lost while macOS had
/// the tap off. As in `DpiBridgeSequenceTests`, the harness does what `installTapIfNeeded`
/// does: whenever the wanted mask changes it calls `tapReplaced`, and key events reach `handle`
/// only while that mask has the keys. Without them they go straight to the app.
///
/// What must hold:
/// - An action fires exactly when a key down is swallowed. A repeat or a release never fires.
/// - Once neither the mouse nor the keyboard holds the key, the app doesn't hold it either:
///   never a down without its up.
/// - A keyboard press whose down passed has its release pass, and its repeats while it was the
///   last pressed.
/// - A side press that was swallowed has its release swallowed, as long as the tap kept the keys
///   and nothing was lost in between.
final class SideKeySequenceTests: XCTestCase {
    private typealias T = ButtonRemapperSideKeyTests

    private enum Step: CaseIterable {
        case mouseDown, mouseDownLate, mouseUp, mouseRepeat, keyboardDown, keyboardUp, keyboardRepeat
        case togglePause, toggleMap, toggleOther, lose, copy
    }

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    private final class Harness {
        let r: ButtonRemapper
        let source: FakeSideKeySource
        let clock = T.Clock()
        let emitted = T.Emitted()
        let mission: RemapAction
        var mask: CGEventMask
        var mouseHeld = false, keyboardHeld = false
        /// Which device pressed last, for the repeats macOS makes.
        var lastPressedMouse = false
        /// The app holds the key down: a down went through and no up since.
        var appDown = false
        var mouseDownSwallowed = false, keyboardDownPassed = false
        /// The tap lost the keys, or an event was lost, since this press went down.
        var mouseExempt = false, keyboardExempt = false
        var loseNext = false
        /// An event was lost, a down went around a tap without keys, or the tap lost the keys
        /// mid-press, and the key hasn't been
        /// let go on both since. The tap can't tell
        /// then which device a release belongs to (a lost keyboard down, then a side press:
        /// the keyboard's release reads as the side button's). Only the per press checks are
        /// left out meanwhile. The app is still never left holding the key.
        var lostUntilQuiet = false
        var mapped = true, other = false
        var swallowedDowns = 0
        /// The stamp of the mouse's last down record, for a copy of it.
        var lastMouseDownAt: UInt64?
        var log: [String] = []

        init(defaults: UserDefaults, mission: RemapAction) {
            let source = FakeSideKeySource(), clock = clock, emitted = emitted
            self.source = source
            self.mission = mission
            r = ButtonRemapper(defaults: defaults, actionEmitter: { emitted.actions.append($0) },
                               sideKeys: source, now: { clock.now }, inputMonitoring: { true })
            r.setActiveDevice("NAGA", deviceID: T.bluetooth)
            r.lookAtPermissionsForTesting(granted: true)
            r.setAction(mission, for: SideKeys.id(index: 1))
            mask = r.wantedEventMask
        }

        var tapHasKeys: Bool { ButtonRemapper.includesKeyboardEvents(mask) }

        func syncTap() {
            let wanted = r.wantedEventMask
            guard wanted != mask else { return }
            // A tap that loses the keys forgets what it knew about them (`tapReplaced`), the
            // keyboard holding the key included: as with a lost event, until both let go.
            if !ButtonRemapper.includesKeyboardEvents(wanted), mouseHeld || keyboardHeld { lostUntilQuiet = true }
            r.tapReplaced(mask: wanted)
            mask = wanted
        }

        /// A key event the way the session sends it. Returns whether the tap saw it, and whether
        /// it reached the app.
        func send(down: Bool, repeating: Bool = false, at: UInt64) -> (seen: Bool, passed: Bool) {
            guard tapHasKeys else {
                // A down the tap never saw is as good as lost: it can't know that device holds the key.
                if down, !repeating { lostUntilQuiet = true }
                return (false, true)
            }
            if loseNext {
                loseNext = false
                _ = r.handle(type: .tapDisabledByTimeout, event: CGEvent(source: nil)!)
                lostUntilQuiet = true
                return (false, true)
            }
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 0x12, keyDown: down)!
            event.timestamp = at
            if repeating { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            return (true, r.handle(type: down ? .keyDown : .keyUp, event: event) != nil)
        }

        func allows(_ step: Step) -> Bool {
            switch step {
            case .mouseDown, .mouseDownLate: !mouseHeld
            case .mouseUp: mouseHeld
            case .mouseRepeat: mouseHeld && lastPressedMouse
            case .keyboardDown: !keyboardHeld
            case .keyboardUp: keyboardHeld
            case .keyboardRepeat: keyboardHeld && !lastPressedMouse
            case .lose: tapHasKeys && !loseNext
            case .copy: mouseHeld && lastMouseDownAt != nil
            default: true
            }
        }

        func take(_ step: Step) -> String? {
            log.append("\(step)")
            clock.now += 50 * T.ms
            let before = emitted.actions.count
            switch step {
            case .mouseDown, .mouseDownLate:
                mouseHeld = true
                lastPressedMouse = true
                mouseExempt = lostUntilQuiet
                lastMouseDownAt = clock.now
                if step == .mouseDown { source.edge(1, down: true, at: clock.now) }
                let (_, passed) = send(down: true, at: clock.now + T.ms)
                if step == .mouseDownLate { source.edge(1, down: true, at: clock.now) }
                mouseDownSwallowed = !passed
                if passed { appDown = true } else { swallowedDowns += 1 }
                if emitted.actions.count - before != (passed ? 0 : 1) { return "a mouse down fired \(emitted.actions.count - before) times" }
            case .keyboardDown:
                keyboardHeld = true
                lastPressedMouse = false
                keyboardExempt = lostUntilQuiet
                let (_, passed) = send(down: true, at: clock.now)
                keyboardDownPassed = passed
                if passed { appDown = true } else { swallowedDowns += 1 }
                if emitted.actions.count - before != (passed ? 0 : 1) { return "a keyboard down fired" }
            case .mouseRepeat, .keyboardRepeat:
                let (seen, passed) = send(down: true, repeating: true, at: clock.now)
                if emitted.actions.count != before { return "a repeat fired" }
                if passed { appDown = true }
                if step == .keyboardRepeat, seen, keyboardDownPassed, !keyboardExempt, !passed {
                    return "a repeat of the keyboard's press was swallowed"
                }
            case .mouseUp:
                mouseHeld = false
                source.edge(1, down: false, at: clock.now)
                let (seen, passed) = send(down: false, at: clock.now + T.ms)
                if emitted.actions.count != before { return "a release fired" }
                if passed { appDown = false }
                if seen, mouseDownSwallowed, !mouseExempt, passed { return "the release of a swallowed side press went through" }
            case .keyboardUp:
                keyboardHeld = false
                let (seen, passed) = send(down: false, at: clock.now)
                if emitted.actions.count != before { return "a release fired" }
                if passed { appDown = false }
                if seen, keyboardDownPassed, !keyboardExempt, !passed { return "the keyboard's release was swallowed" }
            case .togglePause:
                r.remappingPaused.toggle()
            case .toggleMap:
                mapped.toggle()
                r.setAction(mapped ? mission : .passthrough, for: SideKeys.id(index: 1))
            case .toggleOther:
                other.toggle()
                r.setAction(other ? mission : .passthrough, for: SideKeys.id(index: 2))
            case .lose:
                loseNext = true
            case .copy:
                // A second copy of the last down from another HID device of the mouse.
                source.edge(1, down: true, at: lastMouseDownAt! + 2 * T.ms, source: 2)
                lastMouseDownAt = nil
            }
            syncTap()
            if lostUntilQuiet { mouseExempt = true; keyboardExempt = true }
            if !mouseHeld, !keyboardHeld {
                if appDown { return "the app holds the key with nothing pressed" }
                if !loseNext { lostUntilQuiet = false }
            }
            return nil
        }
    }

    func testRandomOrdersKeepEveryInvariant() {
        var generator = Generator(state: 0x5EED)
        let mission = ButtonRemapper.presets.first { $0.id == "missionControl" }!.action
        let suite = "MacRazerTests.SideKeySequence"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        for run in 0..<600 {
            UserDefaults().removePersistentDomain(forName: suite)
            let h = Harness(defaults: UserDefaults(suiteName: suite)!, mission: mission)
            for _ in 0..<40 {
                let steps = Step.allCases.filter(h.allows)
                let step = steps.randomElement(using: &generator)!
                if let failure = h.take(step) {
                    XCTFail("run \(run): \(failure) after \(h.log.joined(separator: ", "))")
                    return
                }
            }
            XCTAssertEqual(h.emitted.actions.count, h.swallowedDowns, "run \(run): an action per swallowed down")
        }
    }
}
