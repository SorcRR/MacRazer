// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import XCTest
@testable import MacRazer

/// A `SideKeySource` that opens nothing: it records starts and stops, can refuse to start (and
/// then to pass a check), and hands on edges as the listener would.
final class FakeSideKeySource: SideKeySource {
    var refuses = false
    private(set) var starts: [(vendorID: Int, productID: Int)] = []
    private(set) var stops = 0
    private(set) var checks = 0
    private(set) var isRunning = false
    private(set) var scope: SideKeyScope?
    private var onEdge: (@Sendable (SideKeyEdge) -> Void)?
    private var onDevice: (@Sendable (SideKeyDeviceEvent) -> Void)?

    func start(vendorID: Int, productID: Int, scope: SideKeyScope,
               onEdge: @escaping @Sendable (SideKeyEdge) -> Void,
               onDevice: @escaping @Sendable (SideKeyDeviceEvent) -> Void) -> Bool {
        if isRunning { stop() }
        starts.append((vendorID, productID))
        guard !refuses else { return false }
        isRunning = true
        self.scope = scope
        self.onEdge = onEdge
        self.onDevice = onDevice
        return true
    }

    func stop() {
        stops += 1
        isRunning = false
        onEdge = nil
        onDevice = nil
    }

    func canWatch(vendorID: Int, productID: Int) -> Bool {
        checks += 1
        return !refuses
    }

    /// Side button `index` of the Naga V2 HyperSpeed went down or up on the mouse at `at`.
    func edge(_ index: Int, down: Bool, at: UInt64, source: Int = 1, repeated: Bool = false) {
        onEdge?(SideKeyEdge(page: 0x07, usage: SideKeys.numberRow[index - 1].usage, isDown: down, at: at,
                            arrival: at, source: source, repeated: repeated))
    }

    func removed(source: Int) { onDevice?(.removed(source: source)) }
}

/// Side buttons that type keys, on the Naga V2 HyperSpeed: the remapper's mask, its listener,
/// and what `handle` does with each key event, with edges handed over by a fake source.
final class ButtonRemapperSideKeyTests: XCTestCase {
    static let bluetooth = 0x00B5
    static let dongle = 0x00B4
    static let start: UInt64 = 10_000_000_000_000
    static let ms: UInt64 = 1_000_000

    final class Clock: @unchecked Sendable { var now = ButtonRemapperSideKeyTests.start }
    final class Emitted { var actions: [RemapAction] = [] }
    final class Monitoring { var granted = true }

    let mission = ButtonRemapper.presets.first { $0.id == "missionControl" }!.action
    let copy = RemapAction.keystroke(keyCode: 8, modifiers: CGEventFlags.maskCommand.rawValue, name: "Copy  ⌘C")

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    func defaults(_ name: String = #function) -> UserDefaults {
        let suite = "MacRazerTests.SideKeys.\(name)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    struct Rig {
        let r: ButtonRemapper
        let source: FakeSideKeySource
        let clock: Clock
        let emitted: Emitted
        let monitoring: Monitoring
    }

    /// A remapper on the Naga over Bluetooth with permissions granted and Side 1 on Mission
    /// Control, unless `map` is false.
    func rig(map: Bool = true, pid: Int = bluetooth, name: String = #function) -> Rig {
        let source = FakeSideKeySource(), clock = Clock(), emitted = Emitted(), monitoring = Monitoring()
        let r = ButtonRemapper(defaults: defaults(name), actionEmitter: { emitted.actions.append($0) },
                               sideKeys: source, now: { clock.now }, inputMonitoring: { monitoring.granted })
        r.setActiveDevice("NAGA", deviceID: pid)
        r.lookAtPermissionsForTesting(granted: true)
        if map { r.setAction(mission, for: SideKeys.id(index: 1)) }
        return Rig(r: r, source: source, clock: clock, emitted: emitted, monitoring: monitoring)
    }

    /// Sends side key `index` (its key code) to `handle`, stamped `at`. Whether it passed.
    @discardableResult
    func key(_ r: ButtonRemapper, _ index: Int, down: Bool, at: UInt64?, repeating: Bool = false,
             flags: CGEventFlags = [], source: CGEventSource? = nil) -> Bool {
        let code = CGKeyCode(SideKeys.numberRow[index - 1].keyCode)
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
        if let at { event.timestamp = at }
        if repeating { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        event.flags = flags
        return r.handle(type: down ? .keyDown : .keyUp, event: event) != nil
    }

    /// A press of side button `index` on the mouse: its record, then the tap's key down 1 ms
    /// later. Whether the key down passed.
    @discardableResult
    func sidePress(_ rig: Rig, _ index: Int, flags: CGEventFlags = []) -> Bool {
        rig.clock.now += 50 * Self.ms
        rig.source.edge(index, down: true, at: rig.clock.now)
        return key(rig.r, index, down: true, at: rig.clock.now + Self.ms, flags: flags)
    }

    @discardableResult
    func sideRelease(_ rig: Rig, _ index: Int) -> Bool {
        rig.clock.now += 50 * Self.ms
        rig.source.edge(index, down: false, at: rig.clock.now)
        return key(rig.r, index, down: false, at: rig.clock.now + Self.ms)
    }

    /// The keyboard typing side button `index`'s key: no record from the mouse.
    @discardableResult
    func keyboard(_ rig: Rig, _ index: Int, down: Bool, repeating: Bool = false) -> Bool {
        rig.clock.now += 50 * Self.ms
        return key(rig.r, index, down: down, at: rig.clock.now, repeating: repeating)
    }

    // MARK: The mask and the listener

    func testTheTapAsksForKeysOnlyWhileEverythingHolds() {
        let rig = rig()
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))
        XCTAssertTrue(rig.r.sideKeysListening)
        XCTAssertEqual(rig.r.sideKeysState, .ready)

        rig.r.remappingPaused = true
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask), "paused")
        XCTAssertTrue(rig.source.isRunning, "still listening, for a press that wakes the mouse")
        XCTAssertEqual(rig.r.sideKeysState, .paused)
        rig.r.remappingPaused = false
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))

        rig.r.setAction(.passthrough, for: SideKeys.id(index: 1))
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask), "nothing mapped")
        XCTAssertFalse(rig.source.isRunning)
        XCTAssertEqual(rig.r.sideKeysState, .idle)
        rig.r.setAction(mission, for: SideKeys.id(index: 1))

        rig.monitoring.granted = false
        rig.r.lookAtPermissionsForTesting(granted: true)
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask), "no Input Monitoring")
        XCTAssertEqual(rig.r.sideKeysState, .needsInputMonitoring)
        rig.monitoring.granted = true
        rig.r.lookAtPermissionsForTesting(granted: true)
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))

        rig.r.lookAtPermissionsForTesting(granted: false)
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask), "no Accessibility")
        rig.r.lookAtPermissionsForTesting(granted: true)

        rig.r.deviceTestRunning = true
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask), "a device test runs")
        XCTAssertFalse(rig.source.isRunning)
        XCTAssertTrue(sidePress(rig, 1), "the device test's presses aren't remapped")
        XCTAssertTrue(sideRelease(rig, 1))
        rig.r.deviceTestRunning = false
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))
        XCTAssertTrue(rig.emitted.actions.isEmpty)

        rig.r.setActiveDevice("COBRA", deviceID: 0x00DB)
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask), "another mouse")
        XCTAssertFalse(rig.source.isRunning)
        XCTAssertFalse(rig.r.remapsSideKeys)
    }

    func testAGestureOrDpiCycleUnderASideIdAsksForNothing() {
        let rig = rig(map: false)
        rig.r.setMappings([SideKeys.id(index: 1): .gesture(.defaults(click: .passthrough)),
                           SideKeys.id(index: 2): .dpiCycle])
        XCTAssertEqual(rig.r.wantedEventMask, ButtonRemapper.eventMask(keyboard: false, gestures: false))
        XCTAssertFalse(rig.source.isRunning)
    }

    func testTheListenerFollowsTheLinkWithItsVendor() {
        let rig = rig()
        XCTAssertEqual(rig.source.starts.map(\.vendorID), [BLEProtocol.vendorId])
        XCTAssertEqual(rig.source.starts.map(\.productID), [Self.bluetooth])
        XCTAssertEqual(rig.source.scope, .keys(Set(SideKeys.numberRow.map(\.usage))))
        // The same mouse on its dongle: its key may be the same (a link), its id isn't.
        rig.r.setActiveDevice("NAGA", deviceID: Self.dongle)
        XCTAssertEqual(rig.source.starts.count, 2)
        XCTAssertEqual(rig.source.starts.last?.vendorID, Razer.vendorId)
        XCTAssertEqual(rig.source.starts.last?.productID, Self.dongle)
        XCTAssertTrue(rig.r.sideKeysOnUnverifiedLink, "no report from the dongle yet")
        XCTAssertFalse(sidePress(rig, 1), "the dongle remaps too")
        rig.r.setActiveDevice("NAGA", deviceID: Self.bluetooth)
        XCTAssertEqual(rig.source.starts.count, 3)
        XCTAssertEqual(rig.source.starts.last?.vendorID, BLEProtocol.vendorId)
        XCTAssertFalse(rig.r.sideKeysOnUnverifiedLink)
        XCTAssertFalse(sidePress(rig, 1))
        XCTAssertEqual(rig.emitted.actions, [mission, mission])
    }

    /// A start that fails while the mouse comes back (a wake, a replug) is tried once more before
    /// the page asks for a reopen. A wake or the mouse coming back tries afresh.
    func testAFailedStartIsTriedOnceMoreBeforeAskingForAReopen() {
        let rig = rig(map: false)
        rig.source.refuses = true
        rig.r.setAction(mission, for: SideKeys.id(index: 1))
        XCTAssertFalse(rig.r.sideKeyInputBlocked, "one failure isn't a reopen yet")
        let tries = rig.source.starts.count
        rig.r.setAction(copy, for: SideKeys.id(index: 2))
        XCTAssertEqual(rig.source.starts.count, tries, "the retry waits for its moment")
        rig.source.refuses = false
        rig.r.retryFailedSideKeyStart()
        XCTAssertTrue(rig.source.isRunning)
        XCTAssertFalse(rig.r.sideKeyInputBlocked)

        rig.source.refuses = true
        rig.r.restartSideKeys(after: "wake")
        rig.r.retryFailedSideKeyStart()
        XCTAssertTrue(rig.r.sideKeyInputBlocked, "two failures in a row ask for a reopen")
        rig.source.refuses = false
        rig.r.restartSideKeys(after: "unlock")
        XCTAssertFalse(rig.r.sideKeyInputBlocked)
        XCTAssertTrue(rig.source.isRunning, "an unlock tries afresh")
    }

    /// A failure belongs to its link: the dongle failing to open doesn't hold up or block
    /// Bluetooth, and unmapping everything drops a pending retry.
    func testAFailureOnOneLinkLeavesTheOtherAlone() {
        let rig = rig(map: false, pid: Self.dongle)
        rig.source.refuses = true
        rig.r.setAction(mission, for: SideKeys.id(index: 1))
        XCTAssertFalse(rig.source.isRunning)
        rig.source.refuses = false
        rig.r.setActiveDevice("NAGA", deviceID: Self.bluetooth)
        XCTAssertTrue(rig.source.isRunning, "Bluetooth is tried at once")
        XCTAssertEqual(rig.source.starts.last?.productID, Self.bluetooth)

        rig.source.refuses = true
        rig.r.setActiveDevice("NAGA", deviceID: Self.dongle)
        rig.r.retryFailedSideKeyStart()
        XCTAssertTrue(rig.r.sideKeyInputBlocked)
        rig.source.refuses = false
        rig.r.setActiveDevice("NAGA", deviceID: Self.bluetooth)
        XCTAssertFalse(rig.r.sideKeyInputBlocked, "the dongle's block isn't Bluetooth's")
        XCTAssertTrue(rig.source.isRunning)

        // A failed start, then everything unmapped: the next mapping starts with a fresh try.
        rig.source.refuses = true
        rig.r.restartSideKeys(after: "wake")
        rig.r.setAction(.passthrough, for: SideKeys.id(index: 1))
        rig.r.setAction(mission, for: SideKeys.id(index: 1))
        XCTAssertFalse(rig.r.sideKeyInputBlocked, "one failure after the unmap isn't a reopen yet")
    }

    /// The tap was switched off for a moment while Side 1 was held: its repeats don't type the
    /// number, and its release goes through, as a repeat may have reached the app meanwhile.
    func testAHeldSideButtonsRepeatsStaySwallowedAfterABriefTapOutage() {
        let rig = rig()
        XCTAssertFalse(sidePress(rig, 1))
        _ = rig.r.handle(type: .tapDisabledByTimeout, event: CGEvent(source: nil)!)
        rig.clock.now += 400 * Self.ms
        XCTAssertFalse(key(rig.r, 1, down: true, at: rig.clock.now, repeating: true))
        XCTAssertTrue(sideRelease(rig, 1))
        XCTAssertFalse(sidePress(rig, 1), "the next press is the side button's again")
        XCTAssertFalse(sideRelease(rig, 1))
        XCTAssertEqual(rig.emitted.actions, [mission, mission])
    }

    func testAMouseThatWontOpenAsksForAReopenAndLetsKeysThrough() {
        let source = FakeSideKeySource()
        source.refuses = true
        let emitted = Emitted()
        let r = ButtonRemapper(defaults: defaults(), actionEmitter: { emitted.actions.append($0) },
                               sideKeys: source, inputMonitoring: { true })
        r.setActiveDevice("NAGA", deviceID: Self.bluetooth)
        r.lookAtPermissionsForTesting(granted: true)
        r.setAction(mission, for: SideKeys.id(index: 1))
        r.retryFailedSideKeyStart()
        XCTAssertTrue(r.sideKeyInputBlocked)
        XCTAssertEqual(r.sideKeysState, .needsReopen)
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(r.wantedEventMask))
        let tries = source.starts.count
        r.setAction(copy, for: SideKeys.id(index: 2))
        XCTAssertEqual(source.starts.count, tries, "not tried again on every change")
        // The permissions are looked at again, and now it opens.
        source.refuses = false
        r.retryBlockedSideKeys()
        XCTAssertFalse(r.sideKeyInputBlocked)
        r.setAction(copy, for: SideKeys.id(index: 3))
        XCTAssertTrue(source.isRunning)
        XCTAssertEqual(r.sideKeysState, .ready)
    }

    // MARK: Presses

    func testAMappedPressFiresOnceAndIsSwallowedWithItsRepeatsAndRelease() {
        let rig = rig()
        XCTAssertFalse(sidePress(rig, 1))
        XCTAssertEqual(rig.emitted.actions, [mission])
        XCTAssertEqual(rig.r.lastDetectedButton, SideKeys.id(index: 1))
        for _ in 0..<5 {
            rig.clock.now += 30 * Self.ms
            XCTAssertFalse(key(rig.r, 1, down: true, at: rig.clock.now, repeating: true), "a repeat while held")
        }
        XCTAssertFalse(sideRelease(rig, 1))
        XCTAssertEqual(rig.emitted.actions, [mission], "a repeat or a release never fires")
        XCTAssertEqual(rig.r.sideKeyCounters.matched, 1)
    }

    func testARepeatHandedOverAfterTheReleaseWasRecordedIsSwallowed() {
        let rig = rig()
        XCTAssertFalse(sidePress(rig, 1))
        rig.clock.now += 600 * Self.ms
        let repeatAt = rig.clock.now
        rig.source.edge(1, down: false, at: repeatAt + 5 * Self.ms)
        XCTAssertFalse(key(rig.r, 1, down: true, at: repeatAt, repeating: true))
        XCTAssertFalse(key(rig.r, 1, down: false, at: repeatAt + 5 * Self.ms))
        XCTAssertEqual(rig.emitted.actions, [mission])
    }

    func testTheDeviceTestsSideButtonsPartHoldsTheMappingsWithoutASession() {
        let rig = rig()
        let controller = MouseController()
        rig.r.observeDpiCycle(controller: controller)
        rig.r.setActiveDevice("NAGA", deviceID: Self.bluetooth)
        controller.sideKeysCheckStarted(run: 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(rig.r.deviceTestRunning)
        controller.sideKeysCheckStarted(run: 2)
        controller.sideKeysCheckEnded(run: 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(rig.r.deviceTestRunning, "a replaced run doesn't end the newer one")
        controller.sideKeysCheckEnded(run: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(rig.r.deviceTestRunning)
    }

    /// Asleep or away, nothing starts a listener: not the mouse going offline and coming back,
    /// not a mapping change. The tap drops the keys. A wake ends it.
    func testNothingListensWhileAsleepOrAway() {
        let rig = rig()
        rig.r.suspendSideKeys(for: "sleep")
        XCTAssertFalse(rig.source.isRunning)
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))
        rig.r.remappingPaused = true
        rig.r.setAction(copy, for: SideKeys.id(index: 2))
        rig.r.remappingPaused = false
        XCTAssertFalse(rig.source.isRunning, "still asleep")
        rig.r.restartSideKeys(after: "wake")
        XCTAssertTrue(rig.source.isRunning)
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))
    }

    func testAnUnmappedSideButtonTypesItsNumber() {
        let rig = rig()
        XCTAssertTrue(sidePress(rig, 2))
        XCTAssertTrue(sideRelease(rig, 2))
        XCTAssertTrue(rig.emitted.actions.isEmpty)
    }

    func testTheKeyboardAloneAlwaysPasses() {
        let rig = rig()
        XCTAssertTrue(keyboard(rig, 1, down: true))
        XCTAssertTrue(keyboard(rig, 1, down: true, repeating: true))
        XCTAssertTrue(keyboard(rig, 1, down: false))
        XCTAssertTrue(rig.emitted.actions.isEmpty)
    }

    func testModifiersHeldOnTheKeyboardStillMatch() {
        let rig = rig()
        XCTAssertFalse(sidePress(rig, 1, flags: .maskShift))
        XCTAssertFalse(sideRelease(rig, 1))
        XCTAssertFalse(sidePress(rig, 1, flags: .maskCommand))
        XCTAssertFalse(sideRelease(rig, 1))
        XCTAssertEqual(rig.emitted.actions, [mission, mission])
    }

    func testAPressWithoutAUsableStampPasses() {
        let rig = rig()
        rig.source.edge(1, down: true, at: rig.clock.now)
        XCTAssertTrue(key(rig.r, 1, down: true, at: nil), "an event made in code has stamp 0")
        XCTAssertTrue(key(rig.r, 1, down: true, at: rig.clock.now + 60_000_000_000), "a minute off")
        XCTAssertTrue(rig.emitted.actions.isEmpty)
    }

    /// A side button mapped to a shortcut of one of its own keys (Command 1) types it: the
    /// posted key carries MacRazer's marker and is never taken for the mouse's.
    func testAPostedKeyIsNeverSwallowed() {
        let rig = rig()
        rig.clock.now += 50 * Self.ms
        rig.source.edge(1, down: true, at: rig.clock.now)
        XCTAssertTrue(key(rig.r, 1, down: true, at: rig.clock.now, flags: .maskCommand, source: rig.r.postSource))
        XCTAssertTrue(key(rig.r, 1, down: false, at: rig.clock.now, source: rig.r.postSource))
        XCTAssertTrue(rig.emitted.actions.isEmpty)
        XCTAssertEqual(rig.r.sideKeyCounters.matched, 0)
    }

    func testOtherKeysPassUnread() {
        let rig = rig()
        rig.source.edge(1, down: true, at: rig.clock.now)
        for code: CGKeyCode in [0, 11, 36, 49, 0x52, 0x53] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
            event.timestamp = rig.clock.now
            XCTAssertNotNil(rig.r.handle(type: .keyDown, event: event))
        }
        XCTAssertEqual(rig.r.sideKeyCounters, SideKeyMatcher.Counters())
        XCTAssertNil(rig.r.lastDetectedButton)
        // The record is still there for its own key.
        XCTAssertFalse(key(rig.r, 1, down: true, at: rig.clock.now))
    }

    func testAMouseButtonCarryingASideIdFiresNothing() {
        let rig = rig()
        let event = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero,
                            mouseButton: .center)!
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(SideKeys.id(index: 1)))
        XCTAssertNotNil(rig.r.handle(type: .otherMouseDown, event: event))
        XCTAssertTrue(rig.emitted.actions.isEmpty)
        XCTAssertFalse(rig.r.seenButtons.contains(SideKeys.id(index: 1)))
    }

    func testTwoSideButtonsHeldAtOnce() {
        let rig = rig()
        rig.r.setAction(copy, for: SideKeys.id(index: 5))
        XCTAssertFalse(sidePress(rig, 1))
        XCTAssertFalse(sidePress(rig, 5))
        XCTAssertFalse(sideRelease(rig, 1))
        XCTAssertFalse(sideRelease(rig, 5))
        XCTAssertEqual(rig.emitted.actions, [mission, copy])
    }

    /// The same number held on the keyboard and the mouse: one down each way, each release the
    /// way of its own press.
    func testTheSameNumberOnTheKeyboardAndTheMouse() {
        let rig = rig()
        XCTAssertTrue(keyboard(rig, 1, down: true), "the keyboard first")
        XCTAssertFalse(sidePress(rig, 1), "then the mouse")
        XCTAssertFalse(sideRelease(rig, 1), "the mouse's release, by its record")
        XCTAssertTrue(keyboard(rig, 1, down: false), "the keyboard's release, with no record")
        XCTAssertEqual(rig.emitted.actions, [mission])
    }

    // MARK: Release follows its press

    func testAReleaseAfterAnUnmapWhileAnotherIsMappedIsSwallowed() {
        let rig = rig()
        rig.r.setAction(copy, for: SideKeys.id(index: 2))
        XCTAssertFalse(sidePress(rig, 1))
        rig.r.setAction(.passthrough, for: SideKeys.id(index: 1))
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask), "Side 2 keeps the keys")
        XCTAssertFalse(sideRelease(rig, 1), "the release follows its press")
        XCTAssertTrue(sidePress(rig, 1), "and the next press types its number")
        XCTAssertTrue(sideRelease(rig, 1))
    }

    /// Paused, or the last one unmapped, in the middle of a press: the tap loses the keys, so the
    /// release goes to the app on its own. A later tap with keys must not swallow the release of
    /// the keyboard's next press of that number.
    func testAReleaseAfterThePauseGoesThroughAndNothingIsLeftSwallowed() {
        for unmap in [false, true] {
            let rig = rig(name: "\(#function)-\(unmap)")
            XCTAssertFalse(sidePress(rig, 1))
            if unmap { rig.r.setAction(.passthrough, for: SideKeys.id(index: 1)) } else { rig.r.remappingPaused = true }
            let mask = rig.r.wantedEventMask
            XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(mask))
            // What installTapIfNeeded does with the new tap.
            rig.r.tapReplaced(mask: mask)
            // The release goes to the app around the tap, as it has no keys now.
            if unmap { rig.r.setAction(mission, for: SideKeys.id(index: 1)) } else { rig.r.remappingPaused = false }
            rig.r.tapReplaced(mask: rig.r.wantedEventMask)
            XCTAssertTrue(keyboard(rig, 1, down: true))
            XCTAssertTrue(keyboard(rig, 1, down: false), "the keyboard's release is the keyboard's")
        }
    }

    func testTheMouseGoneWhileHeld() {
        let rig = rig()
        XCTAssertFalse(sidePress(rig, 1))
        rig.source.removed(source: 1)
        XCTAssertTrue(keyboard(rig, 1, down: true))
        XCTAssertTrue(keyboard(rig, 1, down: true, repeating: true))
        XCTAssertTrue(keyboard(rig, 1, down: false))
        XCTAssertEqual(rig.emitted.actions, [mission])
    }

    func testTheTapSwitchedOffBetweenDownAndUp() {
        let rig = rig()
        XCTAssertFalse(sidePress(rig, 1))
        _ = rig.r.handle(type: .tapDisabledByTimeout, event: CGEvent(source: nil)!)
        // Its release went by unseen. The keyboard's next press is the keyboard's.
        XCTAssertTrue(keyboard(rig, 1, down: true))
        XCTAssertTrue(keyboard(rig, 1, down: false))
        // And the next press of the side button still works.
        XCTAssertFalse(sidePress(rig, 1))
        XCTAssertFalse(sideRelease(rig, 1))
        XCTAssertEqual(rig.emitted.actions, [mission, mission])
    }

    // MARK: Sleep, wake and reconnect

    func testEachWakeUnlockOrSessionReturnRestartsTheListenerOnce() {
        let rig = rig()
        for reason in ["wake", "unlock", "session active", "mouse wake"] {
            let starts = rig.source.starts.count, stops = rig.source.stops
            rig.r.restartSideKeys(after: reason)
            XCTAssertEqual(rig.source.starts.count, starts + 1, reason)
            XCTAssertEqual(rig.source.stops, stops + 1, reason)
            XCTAssertFalse(sidePress(rig, 1), "a mapped press works after \(reason)")
            XCTAssertFalse(sideRelease(rig, 1))
            XCTAssertTrue(sidePress(rig, 2), "an unmapped one types its number after \(reason)")
            XCTAssertTrue(sideRelease(rig, 2))
        }
        XCTAssertEqual(rig.emitted.actions.count, 4)
    }

    func testTwoWakesInARowGiveTwoRestarts() {
        let rig = rig()
        let starts = rig.source.starts.count
        rig.r.restartSideKeys(after: "wake")
        rig.r.restartSideKeys(after: "wake")
        XCTAssertEqual(rig.source.starts.count, starts + 2)
        XCTAssertTrue(rig.source.isRunning)
    }

    func testSleepStopsTheListenerAndWakeStartsANewOne() {
        let rig = rig()
        rig.r.suspendSideKeys(for: "sleep")
        XCTAssertFalse(rig.source.isRunning)
        XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))
        let starts = rig.source.starts.count
        rig.r.restartSideKeys(after: "wake")
        XCTAssertEqual(rig.source.starts.count, starts + 1)
        XCTAssertFalse(sidePress(rig, 1))
    }

    func testAPressHeldAcrossSleepLeavesTheKeyboardAlone() {
        let rig = rig()
        XCTAssertFalse(sidePress(rig, 1))
        rig.r.suspendSideKeys(for: "sleep")
        rig.r.restartSideKeys(after: "wake")
        XCTAssertTrue(keyboard(rig, 1, down: true))
        XCTAssertTrue(keyboard(rig, 1, down: true, repeating: true))
        XCTAssertTrue(keyboard(rig, 1, down: false))
    }

    /// The mouse reads as offline: its listener goes on, with no keys in the tap, and a press of a
    /// mapped side button asks for a check, as a mapped mouse button's does. The mouse back online
    /// starts a new listener, once.
    func testWhileTheMouseIsAwayAMappedSidePressAsksForACheck() {
        let rig = rig()
        var checks = 0
        rig.r.onPressWhilePaused = { checks += 1 }
        rig.r.remappingPaused = true
        rig.clock.now += 50 * Self.ms
        rig.source.edge(2, down: true, at: rig.clock.now)
        rig.source.edge(1, down: true, at: rig.clock.now)
        rig.source.edge(1, down: false, at: rig.clock.now + 80 * Self.ms)
        let expectation = expectation(description: "main queue")
        DispatchQueue.main.async { expectation.fulfill() }
        wait(for: [expectation], timeout: 2)
        XCTAssertEqual(checks, 1, "Side 1 is mapped, Side 2 isn't, and a release says nothing")
        XCTAssertTrue(rig.emitted.actions.isEmpty)
        let starts = rig.source.starts.count
        rig.r.remappingPaused = false
        XCTAssertEqual(rig.source.starts.count, starts + 1, "the mouse back is one start")
        XCTAssertFalse(sidePress(rig, 1))
    }

    func testRemoveThenAddKeepsWorking() {
        let rig = rig()
        rig.source.removed(source: 1)
        // The manager stays open: its matching brings the mouse back as a new device.
        rig.clock.now += 50 * Self.ms
        rig.source.edge(1, down: true, at: rig.clock.now, source: 2)
        XCTAssertFalse(key(rig.r, 1, down: true, at: rig.clock.now))
        XCTAssertEqual(rig.source.starts.count, 1, "no restart needed")
    }

    func testARepeatedDownFromTheDeviceIsNotAPress() {
        let rig = rig()
        rig.clock.now += 50 * Self.ms
        rig.source.edge(1, down: true, at: rig.clock.now, repeated: true)
        XCTAssertTrue(key(rig.r, 1, down: true, at: rig.clock.now))
    }

    // MARK: Storage, labels and guards

    func testSideIdsAreLabelledAndNeverMouseButtons() {
        XCTAssertEqual(ButtonRemapper.label(for: SideKeys.id(index: 1)), "Side 1")
        XCTAssertEqual(ButtonRemapper.label(for: SideKeys.id(index: 12)), "Side 12")
        XCTAssertEqual(ButtonRemapper.originalClick(for: SideKeys.id(index: 3)), .passthrough)
        let rig = rig()
        rig.r.makeGesture(SideKeys.id(index: 2))
        XCTAssertNil(rig.r.mappings[SideKeys.id(index: 2)], "no gesture for a side button")
        XCTAssertFalse(rig.r.seenButtons.contains(SideKeys.id(index: 1)))
        XCTAssertEqual(rig.r.sideButtonIDs, Array(101...112))
    }

    func testOldTablesLoadAndSideIdsSaveAndLoad() throws {
        let defaults = defaults()
        let old: [Int: RemapAction] = [3: copy, 4: .doubleClick]
        defaults.set(try JSONEncoder().encode(old), forKey: "buttonMappings-NAGA")
        let r = ButtonRemapper(defaults: defaults, actionEmitter: { _ in }, sideKeys: FakeSideKeySource())
        r.setActiveDevice("NAGA", deviceID: Self.bluetooth)
        XCTAssertEqual(r.mappings, old)
        r.setAction(mission, for: SideKeys.id(index: 7))

        let again = ButtonRemapper(defaults: defaults, actionEmitter: { _ in }, sideKeys: FakeSideKeySource())
        again.setActiveDevice("NAGA", deviceID: Self.dongle)
        XCTAssertEqual(again.mappings[SideKeys.id(index: 7)], mission)
        XCTAssertEqual(again.mappings[3], copy)
        XCTAssertEqual(again.seenButtons, [3, 4], "side ids stay out of the mouse buttons")
        XCTAssertTrue(MouseLinkStore.hasUserSettings("NAGA", defaults: defaults))
    }

    func testAProfileKeepsSideButtons() throws {
        let mappings: [Int: RemapAction] = [3: copy, SideKeys.id(index: 1): mission, SideKeys.id(index: 12): .launchpad]
        let profile = MouseProfile(name: "Work", dpi: 1600, pollRate: 1000, brightness: 200,
                                   effect: LightingEffect.staticColor.rawValue, color: RGB(r: 1, g: 2, b: 3),
                                   buttonMappings: mappings)
        let decoded = try JSONDecoder().decode(MouseProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded.buttonMappings, mappings)
        let rig = rig(map: false)
        rig.r.setMappings(decoded.buttonMappings)
        XCTAssertFalse(rig.r.seenButtons.contains(SideKeys.id(index: 1)))
        XCTAssertTrue(rig.source.isRunning, "a profile with side buttons starts the listener")
        XCTAssertFalse(sidePress(rig, 12))
        XCTAssertEqual(rig.emitted.actions, [.launchpad])
    }

    func testAKeyUpgradeMovesSideButtons() throws {
        let oldKey = "test-pid-\(UUID().uuidString)", newKey = "test-serial-\(UUID().uuidString)"
        let defaults = UserDefaults.standard
        defer {
            defaults.removeObject(forKey: "buttonMappings-\(oldKey)")
            defaults.removeObject(forKey: "buttonMappings-\(newKey)")
        }
        let table: [Int: RemapAction] = [SideKeys.id(index: 3): copy]
        defaults.set(try JSONEncoder().encode(table), forKey: "buttonMappings-\(oldKey)")
        MouseController.migratePerDeviceData(from: oldKey, to: newKey)
        let moved = try XCTUnwrap(defaults.data(forKey: "buttonMappings-\(newKey)"))
        XCTAssertEqual(try JSONDecoder().decode([Int: RemapAction].self, from: moved), table)
    }

    /// The dongle and Bluetooth linked as one mouse read the primary's key, so a side button
    /// mapped on one works on the other.
    func testLinkedConnectionsShareSideButtons() {
        var links = MouseLinkData()
        let dongleKey = "PM0000DONGLE", btKey = "00b5"
        links.recordSeen(dongleKey, model: "Razer Naga V2 HyperSpeed", connection: .dongle, productID: Self.dongle, at: Date())
        links.link(btKey, with: dongleKey, primary: dongleKey, at: Date())
        let defaults = defaults()
        let source = FakeSideKeySource(), emitted = Emitted(), clock = Clock()
        let r = ButtonRemapper(defaults: defaults, actionEmitter: { emitted.actions.append($0) },
                               sideKeys: source, now: { clock.now }, inputMonitoring: { true })
        r.lookAtPermissionsForTesting(granted: true)
        r.setActiveDevice(links.resolve(dongleKey), deviceID: Self.dongle)
        r.setAction(mission, for: SideKeys.id(index: 1))
        r.setActiveDevice(links.resolve(btKey), deviceID: Self.bluetooth)
        XCTAssertEqual(r.mappings[SideKeys.id(index: 1)], mission)
        XCTAssertEqual(source.starts.last?.productID, Self.bluetooth)
        let rig = Rig(r: r, source: source, clock: clock, emitted: emitted, monitoring: Monitoring())
        XCTAssertFalse(sidePress(rig, 1))
        XCTAssertEqual(emitted.actions, [mission])
    }

    // MARK: F20 in the same run

    func testF20AndSideKeysInOneRun() {
        let rig = rig()
        // On the Naga F20 isn't a bridge: it goes through untouched.
        let f20 = CGEvent(keyboardEventSource: nil, virtualKey: 90, keyDown: true)!
        // Not the modifiers someone holds on the Mac's keyboard while the tests run.
        f20.flags = []
        XCTAssertNotNil(rig.r.handle(type: .keyDown, event: f20))
        XCTAssertFalse(sidePress(rig, 1))
        // On the Basilisk V3 X the side keys' codes are plain keys, and F20 is the bridge.
        rig.r.setActiveDevice("BASILISK-BT", deviceID: 0x00BA)
        rig.r.saveDpiSoftwareAction(copy)
        rig.r.confirmDpiBridge(binding: .softwareBridge)
        XCTAssertFalse(rig.source.isRunning)
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(rig.r.wantedEventMask))
        XCTAssertTrue(keyboard(rig, 1, down: true))
        XCTAssertTrue(keyboard(rig, 1, down: false))
        XCTAssertNil(rig.r.handle(type: .keyDown, event: f20))
        XCTAssertEqual(rig.emitted.actions, [mission, copy])
    }
}
