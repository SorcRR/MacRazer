// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import XCTest
@testable import MacRazer

/// The Cobra HyperSpeed's DPI button in driver mode, at the edges of a long press: report 4 as
/// the hardware delivers it (two HID devices, each frame twice), the times its keys don't count,
/// the driver mode checks that may come during a swipe, and Input Monitoring after a change of
/// mouse. The keys go through `PrivateKeyTracker` into `handlePrivateKey`, pointer moves into
/// `handle`, and actions and dock swipe frames land in recorders: nothing here opens a HID
/// device, needs a permission or reaches the session.
final class DpiButtonLongPressTests: XCTestCase {
    private let cobra = 0x00DC
    private let keys = DpiButtonPrivateKeys.cobraHyperSpeed
    private let mute = RemapAction.mediaKey(code: 7, name: "Mute")
    private let scale = DockSwipe.Scale(horizontal: 0.001, vertical: 0.002)

    private func preset(_ id: String) -> RemapAction { ButtonRemapper.presets.first { $0.id == id }!.action }

    /// Mission Control up, App Exposé down, Space Left left and Space Right right, Play / Pause
    /// as the click and Mute as Hold, so anything that fires shows up.
    private var swipes: GestureBindings {
        var bindings = GestureBindings(click: .mediaKey(code: 16, name: "Play / Pause"), up: preset("missionControl"),
                                       down: preset("appExpose"), left: preset("spaceLeft"), right: preset("spaceRight"))
        bindings.hold = mute
        return bindings
    }

    private final class Recorded {
        var actions: [RemapAction] = []
        var frames: [DockSwipe.Frame] = []
        var dpiCycles = 0
        var now: TimeInterval = 1000
        var phases: [DockSwipe.Phase] { frames.map(\.phase) }
    }

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    private func defaults(_ name: String) -> UserDefaults {
        let suite = "MacRazerTests.DpiButtonLongPress.\(name)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// A remapper on the Cobra over Bluetooth whose DPI button does `action`, in driver mode,
    /// recording what it fires, its DPI cycles and its dock swipes.
    private func remapper(_ recorded: Recorded, action: RemapAction, name: String = #function) -> ButtonRemapper {
        let scale = scale
        let output = DockSwipeOutput(send: { recorded.frames.append($0) }, scale: { scale })
        let r = ButtonRemapper(defaults: defaults(name), actionEmitter: { recorded.actions.append($0) },
                               dockSwipes: output, clock: { recorded.now })
        r.onDpiCycleRequest = { recorded.dpiCycles += 1 }
        r.setActiveDevice("COBRA-BT", deviceID: cobra)
        r.saveDpiSoftwareAction(action)
        r.dpiDriverModeChanged(.engaged)
        return r
    }

    /// The pointer moving with no button down, 10 ms after the last event.
    private func move(_ r: ButtonRemapper, _ recorded: Recorded, dx: Int64 = 0, dy: Int64 = 0) {
        recorded.now += 0.01
        let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero,
                            mouseButton: .left)!
        event.setIntegerValueField(.mouseEventDeltaX, value: dx)
        event.setIntegerValueField(.mouseEventDeltaY, value: dy)
        _ = r.handle(type: .mouseMoved, event: event)
    }

    /// A frame of report 4 from HID device `source`, through the tracker, to the remapper.
    private func frame(_ r: ButtonRemapper, _ tracker: inout PrivateKeyTracker, _ held: Set<UInt8>, from source: Int) {
        tracker.update(held, from: source).forEach(r.handlePrivateKey)
    }

    // MARK: A long press of another action

    /// Each frame comes from both of the mouse's HID devices, in either order and sometimes
    /// one device's frames all at once; a held key's frames repeat. However they arrive, a
    /// long press of an action that isn't a gesture fires it once, as the long key comes down,
    /// and a short press after it once more. The pointer moving in between changes nothing.
    func testALongPressFiresOnceHoweverItsFramesArrive() {
        let orders: [(String, [(Set<UInt8>, Int)])] = [
            ("alternating", [([keys.long], 1), ([keys.long], 2), ([], 1), ([], 2)]),
            ("the other device first", [([keys.long], 2), ([keys.long], 1), ([], 2), ([], 1)]),
            ("one device's frames at once", [([keys.long], 1), ([], 1), ([keys.long], 2), ([], 2)]),
            ("repeated while held", [([keys.long], 1), ([keys.long], 1), ([keys.long], 2), ([keys.long], 1),
                                     ([keys.long], 2), ([], 1), ([], 1), ([], 2)]),
        ]
        for (name, frames) in orders {
            let recorded = Recorded()
            let r = remapper(recorded, action: mute, name: "\(#function)-\(name)")
            var tracker = PrivateKeyTracker()
            for (index, (held, source)) in frames.enumerated() {
                frame(r, &tracker, held, from: source)
                if index == 0 { move(r, recorded, dy: -80) }
            }
            XCTAssertEqual(recorded.actions, [mute], name)
            XCTAssertNil(r.gestureHold, "\(name): no hold")
            frame(r, &tracker, [keys.short], from: tracker.source ?? 1)
            frame(r, &tracker, [], from: tracker.source ?? 1)
            XCTAssertEqual(recorded.actions, [mute, mute], "\(name): a short press after it fires once more")
            XCTAssertEqual(recorded.dpiCycles, 0, name)
            XCTAssertEqual(recorded.frames, [], "\(name): nothing for the Dock")
        }
    }

    /// While its keys don't count, a long press of an action that isn't a gesture fires
    /// nothing, as a short press doesn't: before driver mode is engaged, while it is being
    /// set up or after it failed or went, and while the mouse is offline (paused).
    func testALongPressFiresNothingWhileTheKeysDontCount() {
        let cases: [(String, (ButtonRemapper) -> Void)] = [
            ("off", { $0.dpiDriverModeChanged(.off) }),
            ("engaging", { $0.dpiDriverModeChanged(.engaging) }),
            ("unavailable", { $0.dpiDriverModeChanged(.unavailable("The mouse didn't accept it.")) }),
            ("paused", { $0.remappingPaused = true }),
        ]
        for (name, setUp) in cases {
            let recorded = Recorded()
            let r = remapper(recorded, action: mute, name: "\(#function)-\(name)")
            setUp(r)
            var tracker = PrivateKeyTracker()
            frame(r, &tracker, [keys.long], from: 1)
            frame(r, &tracker, [], from: 1)
            XCTAssertEqual(recorded.actions, [], name)
        }
    }

    /// DPI Cycle in Hold steps the DPI stage once for a long press let go in place, however
    /// its frames arrive, and never on the long key's way down: it is a gesture, so the long
    /// key starts the hold and only its release decides.
    func testHoldOnDpiCycleCyclesOnceHoweverTheFramesArrive() {
        var bindings = swipes
        bindings.hold = .dpiCycle
        bindings.click = .dpiCycle
        let recorded = Recorded()
        let r = remapper(recorded, action: .gesture(bindings))
        var tracker = PrivateKeyTracker()
        frame(r, &tracker, [keys.long], from: 1)
        frame(r, &tracker, [keys.long], from: 2)
        XCTAssertEqual(recorded.dpiCycles, 0, "nothing as the long key comes down")
        frame(r, &tracker, [keys.long], from: 1)
        frame(r, &tracker, [], from: 2)
        frame(r, &tracker, [], from: 1)
        XCTAssertEqual(recorded.dpiCycles, 1, "Hold, once")
        XCTAssertEqual(recorded.actions, [])
    }

    // MARK: A swipe and the driver mode checks

    /// A check of driver mode during a swipe that finds it engaged, as the poll's and the
    /// settling checks do (put back if the mouse dropped it, the state staying engaged), is no
    /// reset: the swipe goes on and the release ends it. A disconnect's release, by contrast,
    /// cancels it.
    func testACheckThatFindsDriverModeEngagedLeavesTheSwipeAlone() throws {
        let recorded = Recorded()
        let r = remapper(recorded, action: .gesture(swipes))
        var tracker = PrivateKeyTracker()
        frame(r, &tracker, [keys.long], from: 1)
        move(r, recorded, dy: -30)
        r.dpiDriverModeChanged(.engaged)
        XCTAssertNotNil(r.gestureHold, "still held")
        move(r, recorded, dy: -30)
        frame(r, &tracker, [], from: 1)
        XCTAssertEqual(recorded.phases, [.began, .changed, .ended])
        let end = try XCTUnwrap(recorded.frames.last)
        XCTAssertEqual(end.progress, -0.12, accuracy: 1e-9)
        XCTAssertLessThan(end.velocity, 0, "still moving up")
        XCTAssertEqual(recorded.actions, [])

        recorded.frames = []
        frame(r, &tracker, [keys.long], from: 1)
        move(r, recorded, dy: -30)
        tracker.sourceGone(1).forEach(r.handlePrivateKey)
        XCTAssertEqual(recorded.phases, [.began, .cancelled], "the mouse went away")
        XCTAssertEqual(recorded.frames.last?.velocity, 0)
        XCTAssertEqual(recorded.actions, [], "no Hold")
    }

    /// Driver mode being engaged again during a swipe (`engaging`, as after a wake or a new
    /// connection) ends the hold as any reset does: its swipe is cancelled with no velocity,
    /// once, and the long key's release after it sends and fires nothing.
    func testDriverModeEngagedAgainDuringASwipeCancelsIt() {
        let recorded = Recorded()
        let r = remapper(recorded, action: .gesture(swipes))
        var tracker = PrivateKeyTracker()
        frame(r, &tracker, [keys.long], from: 1)
        move(r, recorded, dx: 30)
        r.dpiDriverModeChanged(.engaging)
        XCTAssertNil(r.gestureHold)
        XCTAssertEqual(recorded.phases, [.began, .cancelled])
        XCTAssertEqual(recorded.frames.last?.velocity, 0)
        r.dpiDriverModeChanged(.engaged)
        move(r, recorded, dx: 30)
        frame(r, &tracker, [], from: 1)
        XCTAssertEqual(recorded.frames.count, 2, "nothing more")
        XCTAssertEqual(recorded.actions, [], "no Hold, no click")
    }

    /// The other HID device's copy of the long key coming after the counted one went away
    /// starts a hold again; that device going away ends it, and still nothing fires.
    func testTheOtherDevicesLateCopyAfterADisconnectFiresNothing() {
        let recorded = Recorded()
        let r = remapper(recorded, action: .gesture(swipes))
        var tracker = PrivateKeyTracker()
        frame(r, &tracker, [keys.long], from: 1)
        move(r, recorded, dy: 30)
        tracker.sourceGone(1).forEach(r.handlePrivateKey)
        frame(r, &tracker, [keys.long], from: 2)
        tracker.sourceGone(2).forEach(r.handlePrivateKey)
        XCTAssertNil(r.gestureHold)
        XCTAssertEqual(recorded.phases, [.began, .cancelled])
        XCTAssertEqual(recorded.actions, [], "no Hold")
    }

    // MARK: Input Monitoring after a change of mouse

    /// Coming back to the Cobra from another mouse is a look at Input Monitoring: one taken
    /// back while the other mouse was connected shows at once, not only at the next timer.
    func testAChangeOfMouseReadsInputMonitoringAgain() {
        var granted = true
        var reads = 0
        let r = ButtonRemapper(defaults: defaults(#function), actionEmitter: { _ in },
                               inputMonitoring: { reads += 1; return granted })
        r.onDpiDriverModeWanted = { _ in }
        r.setActiveDevice("COBRA-BT", deviceID: cobra)
        r.saveDpiSoftwareAction(mute)
        r.lookAtPermissionsForTesting(granted: true)
        XCTAssertEqual(r.inputMonitoringGranted, true)
        XCTAssertEqual(r.currentDpiDriverModeNeed, .ready)

        r.setActiveDevice("PM2533", deviceID: 0x00BA)
        granted = false
        let before = reads
        r.setActiveDevice("COBRA-BT", deviceID: cobra)
        XCTAssertGreaterThan(reads, before, "read again for the Cobra")
        XCTAssertEqual(r.inputMonitoringGranted, false)
        XCTAssertEqual(r.currentDpiDriverModeNeed, .inputMonitoring)
    }
}
