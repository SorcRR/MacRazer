// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import XCTest
@testable import MacRazer

/// The DPI button of a mouse with private keys (`RazerDevices.dpiButtonPrivateKeys`), in driver
/// mode, at the edges of a long press: report 4 as the hardware delivers it (two HID devices,
/// each frame twice), the times its keys don't count, the driver mode checks that may come
/// during a swipe, and Input Monitoring after a change of mouse. Every such mouse in the table
/// gets each test. The keys go through `PrivateKeyTracker` into `handlePrivateKey`, pointer
/// moves into `handle`, and actions and dock swipe frames land in recorders: nothing here opens
/// a HID device, needs a permission or reaches the session.
final class DpiButtonLongPressTests: XCTestCase {
    private let mute = RemapAction.mediaKey(code: 7, name: "Mute")
    private let scale = DockSwipe.Scale(horizontal: 0.001, vertical: 0.002)

    /// Every mouse whose DPI button reports private keys, with its keys.
    private var mice: [(pid: Int, keys: DpiButtonPrivateKeys)] {
        let mice = RazerDevices.known.compactMap { info in info.dpiButtonPrivateKeys.map { (pid: info.pid, keys: $0) } }
        XCTAssertTrue(mice.contains { $0.pid == 0x00DC }, "the Cobra HyperSpeed over Bluetooth")
        return mice
    }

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

    /// A remapper on mouse `pid` whose DPI button does `action`, in driver mode, recording what
    /// it fires, its DPI cycles and its dock swipes.
    private func remapper(_ recorded: Recorded, pid: Int, action: RemapAction, name: String) -> ButtonRemapper {
        let scale = scale
        let output = DockSwipeOutput(send: { recorded.frames.append($0) }, scale: { scale })
        let r = ButtonRemapper(defaults: defaults("\(name)-\(pid)"), actionEmitter: { recorded.actions.append($0) },
                               dockSwipes: output, clock: { recorded.now })
        r.onDpiCycleRequest = { recorded.dpiCycles += 1 }
        r.setActiveDevice("MOUSE-\(pid)", deviceID: pid)
        r.saveDpiSoftwareAction(action)
        r.dpiDriverModeChanged(.engaged)
        XCTAssertTrue(r.privateKeysActive, "\(pid)")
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
        for (pid, keys) in mice {
            let orders: [(String, [(Set<UInt8>, Int)])] = [
                ("alternating", [([keys.long], 1), ([keys.long], 2), ([], 1), ([], 2)]),
                ("the other device first", [([keys.long], 2), ([keys.long], 1), ([], 2), ([], 1)]),
                ("one device's frames at once", [([keys.long], 1), ([], 1), ([keys.long], 2), ([], 2)]),
                ("repeated while held", [([keys.long], 1), ([keys.long], 1), ([keys.long], 2), ([keys.long], 1),
                                         ([keys.long], 2), ([], 1), ([], 1), ([], 2)]),
            ]
            for (order, frames) in orders {
                let name = "\(pid), \(order)"
                let recorded = Recorded()
                let r = remapper(recorded, pid: pid, action: mute, name: "\(#function)-\(order)")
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
        for (pid, keys) in mice {
            for (name, setUp) in cases {
                let recorded = Recorded()
                let r = remapper(recorded, pid: pid, action: mute, name: "\(#function)-\(name)")
                setUp(r)
                var tracker = PrivateKeyTracker()
                frame(r, &tracker, [keys.long], from: 1)
                frame(r, &tracker, [], from: 1)
                XCTAssertEqual(recorded.actions, [], "\(pid), \(name)")
            }
        }
    }

    /// DPI Cycle in Hold steps the DPI stage once for a long press let go in place, however
    /// its frames arrive, and never on the long key's way down: it is a gesture, so the long
    /// key starts the hold and only its release decides.
    func testHoldOnDpiCycleCyclesOnceHoweverTheFramesArrive() {
        var bindings = swipes
        bindings.hold = .dpiCycle
        bindings.click = .dpiCycle
        for (pid, keys) in mice {
            let recorded = Recorded()
            let r = remapper(recorded, pid: pid, action: .gesture(bindings), name: #function)
            var tracker = PrivateKeyTracker()
            frame(r, &tracker, [keys.long], from: 1)
            frame(r, &tracker, [keys.long], from: 2)
            XCTAssertEqual(recorded.dpiCycles, 0, "\(pid): nothing as the long key comes down")
            frame(r, &tracker, [keys.long], from: 1)
            frame(r, &tracker, [], from: 2)
            frame(r, &tracker, [], from: 1)
            XCTAssertEqual(recorded.dpiCycles, 1, "\(pid): Hold, once")
            XCTAssertEqual(recorded.actions, [], "\(pid)")
        }
    }

    // MARK: A swipe and the driver mode checks

    /// A check of driver mode during a swipe that finds it engaged, as the poll's and the
    /// settling checks do (put back if the mouse dropped it, the state staying engaged), is no
    /// reset: the swipe goes on and the release ends it. A disconnect's release, by contrast,
    /// cancels it.
    func testACheckThatFindsDriverModeEngagedLeavesTheSwipeAlone() throws {
        for (pid, keys) in mice {
            let recorded = Recorded()
            let r = remapper(recorded, pid: pid, action: .gesture(swipes), name: #function)
            var tracker = PrivateKeyTracker()
            frame(r, &tracker, [keys.long], from: 1)
            move(r, recorded, dy: -30)
            r.dpiDriverModeChanged(.engaged)
            XCTAssertNotNil(r.gestureHold, "\(pid): still held")
            move(r, recorded, dy: -30)
            frame(r, &tracker, [], from: 1)
            XCTAssertEqual(recorded.phases, [.began, .changed, .ended], "\(pid)")
            let end = try XCTUnwrap(recorded.frames.last)
            XCTAssertEqual(end.progress, -0.12, accuracy: 1e-9, "\(pid)")
            XCTAssertLessThan(end.velocity, 0, "\(pid): still moving up")
            XCTAssertEqual(recorded.actions, [], "\(pid)")

            recorded.frames = []
            frame(r, &tracker, [keys.long], from: 1)
            move(r, recorded, dy: -30)
            tracker.sourceGone(1).forEach(r.handlePrivateKey)
            XCTAssertEqual(recorded.phases, [.began, .cancelled], "\(pid): the mouse went away")
            XCTAssertEqual(recorded.frames.last?.velocity, 0, "\(pid)")
            XCTAssertEqual(recorded.actions, [], "\(pid): no Hold")
        }
    }

    /// Driver mode being engaged again during a swipe (`engaging`, as after a wake or a new
    /// connection) ends the hold as any reset does: its swipe is cancelled with no velocity,
    /// once, and the long key's release after it sends and fires nothing.
    func testDriverModeEngagedAgainDuringASwipeCancelsIt() {
        for (pid, keys) in mice {
            let recorded = Recorded()
            let r = remapper(recorded, pid: pid, action: .gesture(swipes), name: #function)
            var tracker = PrivateKeyTracker()
            frame(r, &tracker, [keys.long], from: 1)
            move(r, recorded, dx: 30)
            r.dpiDriverModeChanged(.engaging)
            XCTAssertNil(r.gestureHold, "\(pid)")
            XCTAssertEqual(recorded.phases, [.began, .cancelled], "\(pid)")
            XCTAssertEqual(recorded.frames.last?.velocity, 0, "\(pid)")
            r.dpiDriverModeChanged(.engaged)
            move(r, recorded, dx: 30)
            frame(r, &tracker, [], from: 1)
            XCTAssertEqual(recorded.frames.count, 2, "\(pid): nothing more")
            XCTAssertEqual(recorded.actions, [], "\(pid): no Hold, no click")
        }
    }

    /// The other HID device's copy of the long key coming after the counted one went away
    /// starts a hold again; that device going away ends it, and still nothing fires.
    func testTheOtherDevicesLateCopyAfterADisconnectFiresNothing() {
        for (pid, keys) in mice {
            let recorded = Recorded()
            let r = remapper(recorded, pid: pid, action: .gesture(swipes), name: #function)
            var tracker = PrivateKeyTracker()
            frame(r, &tracker, [keys.long], from: 1)
            move(r, recorded, dy: 30)
            tracker.sourceGone(1).forEach(r.handlePrivateKey)
            frame(r, &tracker, [keys.long], from: 2)
            tracker.sourceGone(2).forEach(r.handlePrivateKey)
            XCTAssertNil(r.gestureHold, "\(pid)")
            XCTAssertEqual(recorded.phases, [.began, .cancelled], "\(pid)")
            XCTAssertEqual(recorded.actions, [], "\(pid): no Hold")
        }
    }

    // MARK: Input Monitoring after a change of mouse

    /// Coming back to the mouse from another one is a look at Input Monitoring: one taken back
    /// while the other mouse was connected shows at once, not only at the next timer.
    func testAChangeOfMouseReadsInputMonitoringAgain() {
        for (pid, _) in mice {
            var granted = true
            var reads = 0
            let r = ButtonRemapper(defaults: defaults("\(#function)-\(pid)"), actionEmitter: { _ in },
                                   inputMonitoring: { reads += 1; return granted })
            r.onDpiDriverModeWanted = { _ in }
            r.setActiveDevice("MOUSE-\(pid)", deviceID: pid)
            r.saveDpiSoftwareAction(mute)
            r.lookAtPermissionsForTesting(granted: true)
            XCTAssertEqual(r.inputMonitoringGranted, true, "\(pid)")
            XCTAssertEqual(r.currentDpiDriverModeNeed, .ready, "\(pid)")

            r.setActiveDevice("PM2533", deviceID: 0x00BA)
            granted = false
            let before = reads
            r.setActiveDevice("MOUSE-\(pid)", deviceID: pid)
            XCTAssertGreaterThan(reads, before, "\(pid): read again for this mouse")
            XCTAssertEqual(r.inputMonitoringGranted, false, "\(pid)")
            XCTAssertEqual(r.currentDpiDriverModeNeed, .inputMonitoring, "\(pid)")
        }
    }
}
