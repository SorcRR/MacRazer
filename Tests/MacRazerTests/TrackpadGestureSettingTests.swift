// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import XCTest
@testable import MacRazer

/// The Dock's trackpad gesture settings as a hold goes by them (`DockSwipeOutput.enabled`):
/// asked only for the swipes the hold's slots hold, once each, only as the hold starts, and
/// not at all while the swipes don't follow the pointer. A swipe whose gesture is off is its
/// slot's shortcut, fired once at 50 points, and never part of a swipe already under way. The
/// settings are injected, so nothing here reads this Mac's.
final class TrackpadGestureSettingTests: XCTestCase {
    private let back = 3
    /// 1 point is 0.001 of progress sideways and 0.002 up or down.
    private let scale = DockSwipe.Scale(horizontal: 0.001, vertical: 0.002)
    private let playPause = RemapAction.mediaKey(code: 16, name: "Play / Pause")
    private let copy = RemapAction.keystroke(keyCode: 8, modifiers: CGEventFlags.maskCommand.rawValue, name: "Copy  ⌘C")

    private func preset(_ id: String) -> RemapAction { ButtonRemapper.presets.first { $0.id == id }!.action }

    /// All four system swipes, each on its own side, with Play / Pause as the click.
    private var allFour: GestureBindings {
        GestureBindings(click: playPause, up: preset("missionControl"), down: preset("appExpose"),
                        left: preset("spaceLeft"), right: preset("spaceRight"))
    }

    private final class Recorded {
        var actions: [RemapAction] = []
        var frames: [DockSwipe.Frame] = []
        var phases: [DockSwipe.Phase] { frames.map(\.phase) }
    }

    private final class Clock {
        var now: TimeInterval = 1000
    }

    /// The Dock's trackpad gestures: every one on unless a test turns it off. `reads` is each
    /// swipe asked about, in order.
    private final class DockSetting {
        var off: Set<SystemSwipe> = []
        var reads: [SystemSwipe] = []
    }

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    private func defaults(_ name: String) -> UserDefaults {
        let suite = "MacRazerTests.TrackpadGestureSetting.\(name)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func output(_ recorded: Recorded, dock: DockSetting) -> DockSwipeOutput {
        let scale = scale
        return DockSwipeOutput(send: { recorded.frames.append($0) }, scale: { scale },
                               enabled: { dock.reads.append($0); return !dock.off.contains($0) })
    }

    /// A remapper with Back as a gesture of `bindings` (all four swipes unless given).
    private func remapper(_ recorded: Recorded, bindings: GestureBindings? = nil, clock: Clock,
                          dock: DockSetting, name: String = #function) -> ButtonRemapper {
        let r = ButtonRemapper(defaults: defaults(name), actionEmitter: { recorded.actions.append($0) },
                               dockSwipes: output(recorded, dock: dock), clock: { clock.now })
        r.setMappings([back: .gesture(bindings ?? allFour)])
        return r
    }

    private func send(_ r: ButtonRemapper, _ type: CGEventType, dx: Int64 = 0, dy: Int64 = 0) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero,
                            mouseButton: CGMouseButton(rawValue: UInt32(back))!)!
        event.setIntegerValueField(.mouseEventDeltaX, value: dx)
        event.setIntegerValueField(.mouseEventDeltaY, value: dy)
        _ = r.handle(type: type, event: event)
    }

    /// A drag of the held button, 10 ms after the last event.
    private func drag(_ r: ButtonRemapper, _ clock: Clock, dx: Int64 = 0, dy: Int64 = 0) {
        clock.now += 0.01
        send(r, .otherMouseDragged, dx: dx, dy: dy)
    }

    // MARK: What is asked, and when

    /// Only the swipes a gesture's slots hold are asked about: one swipe, one question; the same
    /// swipe in two slots, still one; none, none at all, and the hold has no swipe to follow.
    func testOnlyTheSwipesTheSlotsHoldAreAsked() {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        let mc = preset("missionControl")
        let r = remapper(recorded, bindings: GestureBindings(click: playPause, up: mc, down: copy, left: .passthrough,
                                                             right: .launchpad),
                         clock: clock, dock: dock)
        send(r, .otherMouseDown)
        XCTAssertEqual(dock.reads, [.missionControl])
        send(r, .otherMouseUp)

        dock.reads = []
        r.setMappings([back: .gesture(GestureBindings(click: playPause, up: mc, down: mc, left: copy, right: copy))])
        send(r, .otherMouseDown)
        XCTAssertEqual(dock.reads, [.missionControl], "once, though two slots hold it")
        send(r, .otherMouseUp)

        dock.reads = []
        r.setMappings([back: .gesture(GestureBindings(click: playPause, up: copy, down: .launchpad,
                                                      left: .passthrough, right: .doubleClick))])
        send(r, .otherMouseDown)
        XCTAssertEqual(dock.reads, [], "no system swipe in the slots: nothing to ask")
        XCTAssertNotNil(r.gestureHold)
        XCTAssertNil(r.gestureHold?.swipe)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.actions, [playPause, playPause, playPause], "three clicks, nothing else")
        XCTAssertEqual(recorded.frames, [])
    }

    /// With Mission Control in two slots and its gesture off, both are its shortcut: each
    /// fires once at 50 points, and nothing goes to the Dock.
    func testASwipeInTwoSlotsIsAShortcutInBothWhileItsGestureIsOff() {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        dock.off = [.missionControl]
        let mc = preset("missionControl")
        let r = remapper(recorded, bindings: GestureBindings(click: playPause, up: mc, down: mc, left: copy, right: copy),
                         clock: clock, dock: dock)
        for dy: Int64 in [-30, 30] {
            send(r, .otherMouseDown)
            XCTAssertNil(r.gestureHold?.swipe, "no slot left to follow the pointer")
            drag(r, clock, dy: dy)
            drag(r, clock, dy: dy)
            drag(r, clock, dy: dy * 5)
            send(r, .otherMouseUp)
        }
        XCTAssertEqual(recorded.actions, [mc, mc], "once each way")
        XCTAssertEqual(recorded.frames, [])
    }

    /// While the swipes don't follow the pointer, the Dock's settings don't matter, so they
    /// aren't read at all: each preset is its shortcut anyway.
    func testNothingIsAskedWhileTheSwipesDoNotFollowThePointer() {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        let r = remapper(recorded, clock: clock, dock: dock)
        r.systemSwipesFollowPointer = false
        send(r, .otherMouseDown)
        XCTAssertEqual(dock.reads, [])
        drag(r, clock, dy: -30)
        drag(r, clock, dy: -30)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.actions, [preset("missionControl")])
        XCTAssertEqual(recorded.frames, [])
        XCTAssertEqual(dock.reads, [], "nor during or after the hold")
    }

    /// The settings are read as a hold starts and kept for it: turning the Spaces off in the
    /// middle of a hold doesn't stop the swipe it began as, and turning them back on in the
    /// middle of a hold that began as a shortcut doesn't make it a swipe. Each counts from the
    /// next press.
    func testASettingChangedDuringAHoldCountsFromTheNextPress() {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        let r = remapper(recorded, clock: clock, dock: dock)
        send(r, .otherMouseDown)
        drag(r, clock, dx: -5)
        dock.off = [.spaceLeft, .spaceRight]
        drag(r, clock, dx: -30)
        XCTAssertEqual(recorded.phases, [.began], "the hold began with the Spaces on")
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.phases, [.began, .ended])
        XCTAssertEqual(recorded.actions, [])

        send(r, .otherMouseDown)
        drag(r, clock, dx: -30)
        drag(r, clock, dx: -30)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.actions, [preset("spaceLeft")], "off from this press")
        XCTAssertEqual(recorded.frames.count, 2, "nothing more for the Dock")

        send(r, .otherMouseDown)
        dock.off = []
        drag(r, clock, dx: -30)
        drag(r, clock, dx: -30)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.actions, [preset("spaceLeft"), preset("spaceLeft")], "on again only from the next press")
        XCTAssertEqual(recorded.frames.count, 2)

        send(r, .otherMouseDown)
        drag(r, clock, dx: -30)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.phases, [.began, .ended, .began, .ended], "and then it follows the pointer")
        XCTAssertEqual(recorded.actions.count, 2)
    }

    // MARK: A swipe that is off never mixes with one that is on

    /// The mirror of App Exposé off: with Mission Control off and App Exposé on, a swipe down
    /// taken back up past the start stops there. It never drives Mission Control, which the
    /// Dock would ignore, and never types ⌃↑ either.
    func testWithMissionControlOffAnAppExposeSwipeTakenBackStopsAtTheStart() {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        dock.off = [.missionControl]
        let r = remapper(recorded, clock: clock, dock: dock)
        send(r, .otherMouseDown)
        drag(r, clock, dy: 30)
        XCTAssertEqual(recorded.phases, [.began])
        XCTAssertGreaterThan(recorded.frames.first?.progress ?? 0, 0, "App Exposé")
        drag(r, clock, dy: -200)
        drag(r, clock, dy: -200)
        XCTAssertTrue(recorded.frames.allSatisfy { $0.progress >= 0 }, "never past the start")
        XCTAssertEqual(recorded.frames.last?.progress, 0)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.phases.last, .cancelled)
        XCTAssertEqual(recorded.actions, [], "no ⌃↑ and no click")
    }

    /// A hold that heads for a Space whose gesture is off and turns up before the shortcut
    /// fires is Mission Control following the pointer: no ⌃←, no ⌃↑ and no click.
    func testAHoldTowardsASpaceThatIsOffCanStillTurnIntoMissionControl() throws {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        dock.off = [.spaceLeft, .spaceRight]
        let r = remapper(recorded, clock: clock, dock: dock)
        send(r, .otherMouseDown)
        drag(r, clock, dx: -30)
        XCTAssertEqual(recorded.actions, [])
        XCTAssertEqual(recorded.frames, [])
        drag(r, clock, dy: -70)
        XCTAssertEqual(recorded.phases, [.began])
        let began = try XCTUnwrap(recorded.frames.first)
        XCTAssertEqual(began.kind, .vertical)
        XCTAssertEqual(began.progress, -0.14, accuracy: 1e-9, "70 points up")
        drag(r, clock, dy: -10)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.phases, [.began, .changed, .ended])
        XCTAssertEqual(recorded.actions, [])
    }

    /// Once a Space's shortcut fired, the hold is the shortcut's for good: turning up after it
    /// drives no Mission Control swipe, and the release fires no click.
    func testOnceAShortcutFiredTheHoldNeverBecomesASwipe() {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        dock.off = [.spaceLeft, .spaceRight]
        let r = remapper(recorded, clock: clock, dock: dock)
        send(r, .otherMouseDown)
        drag(r, clock, dx: -30)
        drag(r, clock, dx: -30)
        XCTAssertEqual(recorded.actions, [preset("spaceLeft")], "at 50 points")
        drag(r, clock, dy: -200)
        drag(r, clock, dy: 400)
        send(r, .otherMouseUp)
        XCTAssertEqual(recorded.actions, [preset("spaceLeft")], "once, and no click")
        XCTAssertEqual(recorded.frames, [], "nothing for the Dock")
    }

    // MARK: The DPI button's long press

    /// The Cobra HyperSpeed over Bluetooth, its DPI button a gesture of all four swipes, in
    /// driver mode.
    private func cobraRemapper(_ recorded: Recorded, clock: Clock, dock: DockSetting,
                               name: String = #function) -> ButtonRemapper {
        let r = ButtonRemapper(defaults: defaults(name), actionEmitter: { recorded.actions.append($0) },
                               dockSwipes: output(recorded, dock: dock), clock: { clock.now })
        r.setActiveDevice("COBRA-BT", deviceID: 0x00DC)
        r.saveDpiSoftwareAction(.gesture(allFour))
        r.dpiDriverModeChanged(.engaged)
        return r
    }

    /// The Cobra's long private key going down (the firmware recognised a long press) or up.
    private func longKey(_ r: ButtonRemapper, down: Bool) {
        r.handlePrivateKey(PrivateKeyEvent(code: DpiButtonPrivateKeys.cobraHyperSpeed.long, isDown: down))
    }

    /// A plain pointer move, 10 ms after the last event: how the DPI button's hold moves.
    private func move(_ r: ButtonRemapper, _ clock: Clock, dx: Int64 = 0, dy: Int64 = 0) {
        clock.now += 0.01
        let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero,
                            mouseButton: .left)!
        event.setIntegerValueField(.mouseEventDeltaX, value: dx)
        event.setIntegerValueField(.mouseEventDeltaY, value: dy)
        _ = r.handle(type: .mouseMoved, event: event)
    }

    /// The DPI button's long press is a hold like a mouse button's, so it goes by the same
    /// settings, read as the long key comes: with Mission Control off, up is ⌃↑ once at 50
    /// points and its release fires no Hold, while the Spaces still follow the pointer.
    func testTheDpiButtonsLongPressGoesByTheSameSettings() {
        let recorded = Recorded()
        let clock = Clock()
        let dock = DockSetting()
        dock.off = [.missionControl]
        let r = cobraRemapper(recorded, clock: clock, dock: dock)
        XCTAssertEqual(dock.reads, [], "nothing asked before the long key")
        longKey(r, down: true)
        XCTAssertEqual(Set(dock.reads), Set(SystemSwipe.allCases))
        XCTAssertEqual(dock.reads.count, 4, "once each")
        move(r, clock, dy: -30)
        XCTAssertEqual(recorded.actions, [])
        move(r, clock, dy: -30)
        XCTAssertEqual(recorded.actions, [preset("missionControl")], "at 50 points")
        move(r, clock, dy: -200)
        longKey(r, down: false)
        XCTAssertEqual(recorded.actions, [preset("missionControl")], "once, and no Hold")
        XCTAssertEqual(recorded.frames, [], "nothing for the Dock")

        longKey(r, down: true)
        move(r, clock, dx: -30)
        longKey(r, down: false)
        XCTAssertEqual(recorded.phases, [.began, .ended], "the Spaces still follow the pointer")
        XCTAssertEqual(recorded.frames.first?.kind, .horizontal)
        XCTAssertEqual(recorded.actions, [preset("missionControl")])
    }
}
