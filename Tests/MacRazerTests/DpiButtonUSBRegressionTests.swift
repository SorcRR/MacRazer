// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import IOKit.hid
import XCTest
@testable import MacRazer

/// What the Cobra HyperSpeed's cable (0x00DA) must leave as it was, and the edges of what it
/// adds: no other mouse, link, dongle or accessory gets driver mode, the DPI Button section or
/// a watch of its keys; the cable never asks the event tap for keys; a choice on the cable
/// never waits on a write; the same unit moving between its cable, its dongle and Bluetooth
/// under one saved action; driver mode across a change of link; and the USB DPI cycle when a
/// write or a read fails. Nothing here opens a HID device or reaches a mouse: the one
/// controller handed to the remapper has its device queue held for the whole run.
final class DpiButtonUSBRegressionTests: XCTestCase {
    private let cable = 0x00DA
    private let dongle = 0x00DB
    private let bluetooth = 0x00DC
    private let basilisk = 0x00BA
    private let keys = DpiButtonPrivateKeys.cobraHyperSpeed
    /// The DeviceUsagePairs of the cable's key interface (`DpiButtonUSBTests`), and the same
    /// with the pointer's, so a device declaring everything is tried too.
    private let privateKeyPairs: [[String: Int]] = [[kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6],
                                                    [kIOHIDDeviceUsagePageKey: 12, kIOHIDDeviceUsageKey: 1],
                                                    [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 0x80],
                                                    [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 0]]
    private let everythingPairs: [[String: Int]] = [[kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2],
                                                    [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 1],
                                                    [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6],
                                                    [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 0]]
    private let copy = ButtonRemapper.presets.first { $0.id == "copy" }!.action
    private let media = RemapAction.mediaKey(code: 16, name: "Play / Pause")
    private var gesture: RemapAction {
        var bindings = GestureBindings.defaults(for: ButtonRemapper.dpiButton)
        bindings.click = media
        return .gesture(bindings)
    }

    /// A controller whose device queue is held for the rest of the run: whatever a test asks of
    /// it waits behind the hold and never reaches a mouse, the one on this Mac included.
    private static let heldController: MouseController = {
        let controller = MouseController()
        let hold = DispatchSemaphore(value: 0)
        controller.runUserCommandForTesting { hold.wait() }
        return controller
    }()

    private var suites: [String] = []

    override func tearDown() {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    private func defaults(_ name: String) -> UserDefaults {
        let suite = "MacRazerTests.DpiButtonUSBRegression.\(name)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// A `PrivateKeySource` that opens nothing and records what it was started for.
    private final class FakeSource: PrivateKeySource {
        private(set) var starts: [Int] = []
        private(set) var isRunning = false
        private var onEvent: ((PrivateKeyEvent) -> Void)?

        func start(productID: Int, onEvent: @escaping (PrivateKeyEvent) -> Void,
                   onNotice: @escaping (MouseNotice) -> Void) -> Bool {
            starts.append(productID)
            isRunning = true
            self.onEvent = onEvent
            return true
        }

        func stop() {
            isRunning = false
            onEvent = nil
        }

        func canWatch(productID: Int) -> Bool { true }
        func send(_ code: UInt8, down: Bool) { onEvent?(PrivateKeyEvent(code: code, isDown: down)) }
    }

    // MARK: No other mouse, link or device

    /// Every other row of the registry, on its own link or any other: no private keys, no
    /// section off Bluetooth, the same section as before on it, and no interface of it is ever
    /// accepted for the keys or watched by the trace as a key interface, whatever it declares.
    /// Every accessory the same, and a Razer keyboard the registry doesn't know.
    func testNoOtherRowOrAccessoryGetsTheSectionTheKeysOrTheTraceWatch() {
        for row in RazerDevices.known where row.pid != cable && row.pid != bluetooth {
            let name = String(format: "%@ %04x", row.name, row.pid)
            XCTAssertNil(row.dpiButtonPrivateKeys, name)
            XCTAssertNil(RazerDevices.dpiButtonPrivateKeys(pid: row.pid), name)
            let onBluetooth = RazerDevices.connection(pid: row.pid) == .bluetooth
            let expected: ButtonRemapper.DpiButtonSection? =
                onBluetooth && RazerDevices.supportsDpiButtonBinding(pid: row.pid) ? .onboardEntry : nil
            XCTAssertEqual(ButtonRemapper.dpiButtonSection(pid: row.pid, bluetooth: onBluetooth), expected, name)
            XCTAssertNil(ButtonRemapper.dpiButtonSection(pid: row.pid, bluetooth: false), "\(name), off Bluetooth")
            XCTAssertFalse(GestureDebugHIDWatch.privateKeyUSBProducts.contains(row.pid), name)
            for vendor in [Razer.vendorId, BLEProtocol.vendorId] {
                for pairs in [privateKeyPairs, everythingPairs] {
                    XCTAssertFalse(PrivateKeyInterface.accepts(vendorID: vendor, productID: row.pid, usagePairs: pairs,
                                                               watching: row.pid), name)
                    XCTAssertFalse(GestureDebugHIDWatch.watchesPrivateKeyInterface(vendorID: vendor, productID: row.pid,
                                                                                    usagePairs: pairs), name)
                }
            }
        }
        for pid in RazerAccessories.known.map(\.pid) + [0x026B] {
            let name = String(format: "accessory %04x", pid)
            for flag in [false, true] {
                XCTAssertNil(ButtonRemapper.dpiButtonSection(pid: pid, bluetooth: flag), name)
            }
            for watching in [pid, cable, bluetooth] {
                XCTAssertFalse(PrivateKeyInterface.accepts(vendorID: Razer.vendorId, productID: pid,
                                                           usagePairs: privateKeyPairs, watching: watching), name)
            }
            XCTAssertFalse(GestureDebugHIDWatch.watchesPrivateKeyInterface(vendorID: Razer.vendorId, productID: pid,
                                                                            usagePairs: privateKeyPairs), name)
        }
    }

    /// The remapper on every other row: no private keys, a saved action kept only where it was
    /// before (the Basilisk over Bluetooth), never a want of driver mode, and no key watch even
    /// if the controller said driver mode was engaged.
    func testTheRemapperOnEveryOtherRowNeverWantsDriverModeNorWatchesKeys() {
        let d = defaults(#function)
        for row in RazerDevices.known where row.pid != cable && row.pid != bluetooth {
            let name = String(format: "%@ %04x", row.name, row.pid)
            let source = FakeSource()
            let r = ButtonRemapper(defaults: d, actionEmitter: { _ in }, privateKeys: source)
            r.setActiveDevice("ROW-\(row.pid)", deviceID: row.pid)
            let binds = RazerDevices.supportsDpiButtonBinding(pid: row.pid)
            XCTAssertFalse(r.supportsDpiPrivateKeys, name)
            XCTAssertEqual(r.offersDpiButton, binds, name)
            r.saveDpiSoftwareAction(media)
            XCTAssertEqual(r.dpiCycleSoftwareAction != nil, binds, name)
            XCTAssertEqual(r.currentDpiDriverModeNeed, .none, name)
            r.dpiDriverModeChanged(.engaged)
            XCTAssertFalse(r.privateKeysActive, name)
            XCTAssertEqual(source.starts, [], name)
        }
    }

    /// The dongle under the cable's serial: the cable's action isn't loaded, wanted or carried
    /// out there, its keys stop being watched, a key that came anyway does nothing, and
    /// clearing the button on the dongle doesn't delete what the cable saved. Back on the cable
    /// it is there.
    func testTheDongleGetsNoneOfItAndKeepsTheCablesAction() {
        let d = defaults(#function)
        let source = FakeSource()
        var emitted: [RemapAction] = []
        let r = ButtonRemapper(defaults: d, actionEmitter: { emitted.append($0) }, privateKeys: source)
        r.setActiveDevice("COBRA-SERIAL", deviceID: cable)
        r.saveDpiSoftwareAction(media)
        r.dpiDriverModeChanged(.engaged)
        XCTAssertEqual(source.starts, [cable])

        r.setActiveDevice("COBRA-SERIAL", deviceID: dongle)
        XCTAssertFalse(source.isRunning, "no keys are watched on the dongle")
        XCTAssertFalse(r.supportsDpiPrivateKeys)
        XCTAssertFalse(r.offersDpiButton)
        XCTAssertNil(r.dpiCycleSoftwareAction)
        XCTAssertEqual(r.currentDpiDriverModeNeed, .none)
        XCTAssertFalse(r.privateKeysActive)
        r.handlePrivateKey(PrivateKeyEvent(code: keys.short, isDown: true))
        r.handlePrivateKey(PrivateKeyEvent(code: keys.short, isDown: false))
        XCTAssertEqual(emitted, [], "a key that came anyway does nothing on the dongle")
        XCTAssertNil(ButtonRemapper.dpiButtonSection(pid: dongle, bluetooth: false))
        r.saveDpiSoftwareAction(nil)
        XCTAssertNotNil(d.data(forKey: "dpiCycleSoftwareAction-COBRA-SERIAL"), "the cable's action stays saved")

        r.setActiveDevice("COBRA-SERIAL", deviceID: cable)
        XCTAssertEqual(r.dpiCycleSoftwareAction, media)
    }

    // MARK: The cable and the event tap

    /// On the cable no action, of all the kinds the menu offers, has the tap ask for keys: the
    /// keys come from the mouse's own interface, never from what a keyboard types. A gesture asks
    /// for the pointer's moves alone. The Basilisk's F20 bridge, which does need keys, shows the
    /// check can tell.
    func testTheCableNeverAsksTheTapForKeys() {
        let d = defaults(#function)
        let r = ButtonRemapper(defaults: d, actionEmitter: { _ in }, privateKeys: FakeSource())
        r.setActiveDevice("CABLE", deviceID: cable)
        let actions: [RemapAction] = [copy, media, .doubleClick, .launchpad, .mouseButton(button: 3, name: "Back"),
                                      .keystroke(keyCode: 105, modifiers: 0, name: "F13"), gesture]
        for action in actions {
            r.saveDpiSoftwareAction(action)
            XCTAssertFalse(ButtonRemapper.includesKeyboardEvents(r.wantedEventMask), action.label)
        }
        r.saveDpiSoftwareAction(gesture)
        XCTAssertEqual(r.wantedEventMask, ButtonRemapper.eventMask(keyboard: false, gestures: false, privateKeyGesture: true))

        let b = ButtonRemapper(defaults: d, actionEmitter: { _ in }, privateKeys: FakeSource())
        b.setActiveDevice("BASILISK", deviceID: basilisk)
        b.saveDpiSoftwareAction(.doubleClick)
        XCTAssertTrue(ButtonRemapper.includesKeyboardEvents(b.wantedEventMask), "the control: F20 needs keys")
    }

    // MARK: A choice on the cable

    /// On the cable nothing is written to the button's entry, so DPI Cycle (default) clears the
    /// saved action at once, with no write to wait for, and a function of the mouse's own
    /// changes nothing. Without the event tap an action of MacRazer's isn't taken.
    func testOnTheCableDpiCycleClearsAtOnceAndAFirmwareFunctionChangesNothing() {
        let d = defaults(#function)
        let controller = Self.heldController
        let r = ButtonRemapper(defaults: d, actionEmitter: { _ in }, privateKeys: FakeSource())
        r.setActiveDevice("CABLE", deviceID: cable)
        r.saveDpiSoftwareAction(gesture)
        for binding in BLEProtocol.DPIButtonBinding.allCases + [.softwareBridge] where binding != .dpiCycle {
            r.configureDpiCycle(binding, controller: controller)
            XCTAssertEqual(r.dpiCycleSoftwareAction, gesture, binding.label)
        }
        XCTAssertTrue(r.configureDpiButton(.passthrough, controller: controller))
        XCTAssertNil(r.dpiCycleSoftwareAction, "cleared at once: there is no entry to write on the cable")
        XCTAssertNil(d.data(forKey: "dpiCycleSoftwareAction-CABLE"))

        r.saveDpiSoftwareAction(gesture)
        XCTAssertTrue(r.configureDpiButton(.dpiCycle, controller: controller))
        XCTAssertNil(r.dpiCycleSoftwareAction)

        XCTAssertFalse(r.remappingPermissionsGranted, "tests run without Accessibility")
        for action in [copy, .mouseButton(button: 3, name: "Back"), media, .launchpad] {
            XCTAssertFalse(r.configureDpiButton(action, controller: controller), action.label)
        }
        XCTAssertFalse(r.makeDpiGesture(controller: controller))
        XCTAssertNil(r.dpiCycleSoftwareAction)
    }

    // MARK: Bluetooth and the Basilisk as they were

    /// The help over Bluetooth, word for word as #175 had it: the cable's own text is only for
    /// the cable.
    func testTheBluetoothHelpIsWordForWordAsBefore() {
        let before = "Media, Double Click, Launchpad, Gesture and keys the mouse can't type itself need MacRazer "
            + "running, with Accessibility and Input Monitoring on. While one is set, the mouse is switched "
            + "to a mode where MacRazer handles the DPI button while it runs. It goes back to normal when "
            + "MacRazer quits or DPI Cycle (default) is chosen. "
            + RemapView.gestureEditorExplanation(longPress: true, followsPointer: false)
        XCTAssertEqual(RemapView.dpiButtonHelpText(privateKeys: true, onboardEntry: true), before)
        XCTAssertEqual(RemapView.dpiButtonHelpText(privateKeys: false, onboardEntry: true),
                       "Media and Double Click require MacRazer running with Accessibility and Input Monitoring "
                        + "enabled. They reserve F20 while active; select DPI Cycle (default) to restore the original button. "
                        + "They work over Bluetooth only: on the dongle the button would just type F20, so restore it "
                        + "before you switch.")
        XCTAssertNotEqual(RemapView.dpiButtonHelpText(privateKeys: true, onboardEntry: false), before)
    }

    /// The Basilisk through the remapper's own flags, as `configureDpiButton` passes them: the
    /// choices its F20 bridge always had, and nothing it never took.
    func testTheBasiliskTakesExactlyWhatItTookBefore() {
        let d = defaults(#function)
        let r = ButtonRemapper(defaults: d, actionEmitter: { _ in }, privateKeys: FakeSource())
        r.setActiveDevice("BASILISK", deviceID: basilisk)
        XCTAssertTrue(r.supportsDpiButtonBinding)
        XCTAssertFalse(r.supportsDpiPrivateKeys)
        XCTAssertEqual(ButtonRemapper.dpiButtonSection(pid: basilisk, bluetooth: true), .onboardEntry)
        func assignment(_ action: RemapAction) -> (binding: BLEProtocol.DPIButtonBinding, softwareAction: RemapAction?)? {
            ButtonRemapper.dpiButtonAssignment(for: action, privateKeys: r.supportsDpiPrivateKeys,
                                               onboardEntry: r.supportsDpiButtonBinding)
        }
        for action in [RemapAction.launchpad, gesture, .keystroke(keyCode: 105, modifiers: 0, name: "F13"),
                       .mouseButton(button: 8, name: "Button 9")] {
            XCTAssertNil(assignment(action), action.label)
        }
        for action in [RemapAction.doubleClick, media] {
            XCTAssertEqual(assignment(action)?.binding, .softwareBridge, action.label)
            XCTAssertEqual(assignment(action)?.softwareAction, action, action.label)
        }
        XCTAssertNil(assignment(copy)?.softwareAction, "a key it types itself")
        XCTAssertFalse(r.configureDpiButton(.launchpad, controller: Self.heldController))
        XCTAssertFalse(r.makeDpiGesture(controller: Self.heldController))
    }

    // MARK: One unit, its cable and Bluetooth

    /// The same Cobra under one serial: an action chosen on the cable (a key the mouse could
    /// type over Bluetooth) is MacRazer's there, and over Bluetooth it is loaded and carried out
    /// through the Bluetooth link's keys, once driver mode is engaged there. Until then the
    /// firmware's DPI Cycle runs on either link, and the menu says so.
    func testAnActionChosenOnTheCableIsCarriedOutOverBluetooth() {
        let d = defaults(#function)
        let source = FakeSource()
        var emitted: [RemapAction] = []
        let r = ButtonRemapper(defaults: d, actionEmitter: { emitted.append($0) }, privateKeys: source)
        r.setActiveDevice("COBRA-SERIAL", deviceID: cable)
        r.saveDpiSoftwareAction(copy)
        XCTAssertEqual(r.dpiCycleLabel(for: .dpiCycle), "DPI Cycle (default)", "saved, driver mode not engaged")

        r.setActiveDevice("COBRA-SERIAL", deviceID: bluetooth)
        XCTAssertEqual(r.dpiCycleSoftwareAction, copy)
        XCTAssertTrue(r.supportsDpiButtonBinding)
        XCTAssertTrue(r.supportsDpiPrivateKeys)
        XCTAssertEqual(r.dpiCycleLabel(for: .dpiCycle), "DPI Cycle (default)", "loaded, driver mode not engaged")
        r.dpiDriverModeChanged(.engaged)
        XCTAssertEqual(r.dpiCycleLabel(for: .dpiCycle), copy.label + " (MacRazer)")
        XCTAssertEqual(source.starts, [bluetooth])
        source.send(keys.short, down: true)
        source.send(keys.short, down: false)
        XCTAssertEqual(emitted, [copy])
        source.send(0x33, down: true)
        source.send(0x33, down: false)
        XCTAssertEqual(emitted, [copy], "another code does nothing")
    }

    // MARK: Driver mode across a change of link

    /// The cable as `FakeMouse`: what is written to 00/04 is what 00/84 answers.
    private func cableMouse(_ mode: BLEProtocol.DeviceMode) -> FakeMouse {
        let mouse = FakeMouse()
        mouse.holds(RazerCommands.setDeviceMode(mode))
        return mouse
    }

    private func set(_ mode: BLEProtocol.DeviceMode, on mouse: FakeMouse) throws -> DeviceModeChange {
        try DeviceModeChange.apply(mode, readFirst: true,
                                   read: { try HIDDevice.readDeviceMode(send: mouse.send) },
                                   write: { try HIDDevice.writeDeviceMode($0, send: mouse.send) })
    }

    /// A restore of normal mode left pending over Bluetooth (the link went before it was
    /// written) is never written to the cable that replaces it. The cable is only read, after
    /// the leftover delay, and written only if it reads as driver mode, which the mouse may have
    /// carried across.
    func testARestorePendingOverBluetoothIsNeverWrittenToTheCable() throws {
        var book = DpiDriverModeBook()
        book.connectionChanged()
        book.setWanted(true)
        XCTAssertEqual(book.step(for: .wantChanged, now: 0), .engage)
        book.mayHaveSet()
        book.engaged(at: 0, wrote: true)
        book.setWanted(false)
        XCTAssertEqual(book.step(for: .wantChanged, now: 1), .restore)
        book.failed(at: 1)

        XCTAssertTrue(book.connectionChanged(), "the restore pending for Bluetooth is dropped")
        XCTAssertFalse(book.maybeSet, "quitting on the cable has nothing to give back")
        for occasion in [DpiDriverModeBook.Occasion.wantChanged, .mouseAnswered, .earlyCheck] {
            XCTAssertEqual(book.step(for: occasion, now: 2), .nothing, "\(occasion)")
        }
        book.answered(at: 2)
        XCTAssertEqual(book.step(for: .mouseAnswered, now: 2 + DpiDriverModeBook.leftoverCheckDelay - 0.5), .nothing)
        XCTAssertEqual(book.step(for: .mouseAnswered, now: 2 + DpiDriverModeBook.leftoverCheckDelay), .checkLeftover)
        var carried = book
        let normal = cableMouse(.normal)
        XCTAssertFalse(book.leftoverRead(try HIDDevice.readDeviceMode(send: normal.send)))
        XCTAssertEqual(normal.sent.map(\.commandId), [0x84], "a cable in normal mode is only read")
        XCTAssertEqual(book.step(for: .mouseAnswered, now: 100), .nothing)

        let driver = cableMouse(.driver)
        XCTAssertTrue(carried.leftoverRead(try HIDDevice.readDeviceMode(send: driver.send)))
        XCTAssertTrue(carried.maybeSet)
    }

    /// Driver mode wanted over Bluetooth and the cable taking over: nothing verified there holds
    /// (the keys aren't taken until the cable reads back), no settling check is left over, and
    /// the cable is engaged afresh, read first, written once, read back, and settles as a new
    /// connection.
    func testDriverModeWantedOverBluetoothIsEngagedAfreshOnTheCable() throws {
        var book = DpiDriverModeBook()
        book.connectionChanged()
        book.setWanted(true)
        book.mayHaveSet()
        XCTAssertTrue(book.engaged(at: 0, wrote: true))
        XCTAssertEqual(book.state(lastError: nil), .engaged)

        book.connectionChanged()
        XCTAssertEqual(book.state(lastError: nil), .off)
        XCTAssertNil(book.nextEarlyCheck, "no settling check of Bluetooth's goes to the cable")
        XCTAssertEqual(book.step(for: .earlyCheck, now: 1), .nothing)
        XCTAssertEqual(book.step(for: .mouseAnswered, now: 1), .engage)
        let usb = cableMouse(.normal)
        let change = try set(.driver, on: usb)
        XCTAssertEqual(usb.calls, [.once(0x00, 0x84), .once(0x00, 0x04), .once(0x00, 0x84)])
        XCTAssertTrue(book.engaged(at: 1, wrote: change == .written), "the cable settles as a new connection")
    }

    /// A mode that is neither normal nor driver (`03 01`) is left alone by the leftover read,
    /// and an engage writes driver mode over it once and reads it back.
    func testAModeWithAParameterIsLeftAloneByTheLeftoverRead() throws {
        let mouse = FakeMouse()
        mouse.answers(RazerCommands.getDeviceMode()) { $0[0] = 0x03; $0[1] = 0x01 }
        XCTAssertEqual(try HIDDevice.readDeviceMode(send: mouse.send), 0x0103)
        var book = DpiDriverModeBook()
        XCTAssertFalse(book.leftoverRead(try HIDDevice.readDeviceMode(send: mouse.send)))
        XCTAssertFalse(book.maybeSet)
        XCTAssertEqual(try set(.driver, on: mouse), .written)
        XCTAssertEqual(mouse.sent.filter { $0.commandId == 0x04 }.count, 1)
    }

    // MARK: The USB DPI cycle when something fails

    /// A five-stage table as the cable answers it, stages numbered from 1, the second active.
    private func stages(_ values: [Int] = [400, 800, 1600, 3200, 6400], activeID: UInt8 = 2) -> RazerReport {
        var r = RazerCommands.setDPIStages(values, activeStage: 0)
        r.arguments[1] = activeID
        for i in values.indices { r.arguments[3 + i * 7] = UInt8(i + 1) }
        return r
    }

    private func cycle(_ mouse: FakeMouse) throws -> RazerCommands.DPIStageTable? {
        try MouseController.cycleUSBStage(send: { try mouse.sendWithRetry($0, attempts: 1) })
    }

    /// A DPI write that fails stops the cycle there: the table isn't written.
    func testACycleWhoseDpiWriteFailsWritesNoTable() {
        let mouse = FakeMouse()
        mouse.holds(stages())
        mouse.refuse = { $0.commandId == 0x05 }
        XCTAssertThrowsError(try cycle(mouse))
        XCTAssertEqual(mouse.sent.map(\.commandId), [0x86, 0x05])
    }

    /// A table write that fails isn't read back as done, and the table keeps its stage.
    func testACycleWhoseTableWriteFailsThrowsAndKeepsTheStage() throws {
        let mouse = FakeMouse()
        mouse.holds(stages())
        mouse.refuse = { $0.commandId == 0x06 }
        XCTAssertThrowsError(try cycle(mouse))
        XCTAssertEqual(mouse.sent.map(\.commandId), [0x86, 0x05, 0x06])
        let table = try XCTUnwrap(RazerCommands.parseDPIStageTable(try mouse.send(RazerCommands.getDPIStages())))
        XCTAssertEqual(table.activeID, 2)
    }

    /// A table that doesn't parse (no stages, or a zero stage) writes nothing at all.
    func testACycleOnATableThatDoesntParseWritesNothing() {
        for edit: (inout [UInt8]) -> Void in [{ $0[2] = 0 }, { $0[2] = 2; $0[4] = 0; $0[5] = 0 }, { $0[2] = 6 }] {
            let mouse = FakeMouse()
            mouse.answers(RazerCommands.getDPIStages(), edit)
            XCTAssertThrowsError(try cycle(mouse))
            XCTAssertEqual(mouse.sent.map(\.commandId), [0x86])
        }
    }

    /// A read back that fails, after both writes, throws.
    func testACycleWhoseReadBackFailsThrows() {
        let mouse = FakeMouse()
        mouse.holds(stages())
        var reads = 0
        mouse.refuse = { report in
            guard report.commandId == 0x86 else { return false }
            reads += 1
            return reads > 1
        }
        XCTAssertThrowsError(try cycle(mouse))
        XCTAssertEqual(mouse.sent.map(\.commandId), [0x86, 0x05, 0x06, 0x86])
    }

    /// Two stages alternate, and the table is written back with its own numbers and values,
    /// only the active byte moved.
    func testTwoStagesAlternateAndTheTableKeepsItsStages() throws {
        let mouse = FakeMouse()
        mouse.holds(stages([800, 1600], activeID: 1))
        XCTAssertEqual(try cycle(mouse)?.activeID, 2)
        XCTAssertEqual(RazerCommands.parseDPI(mouse.sent[1]).x, 1600)
        let written = try XCTUnwrap(RazerCommands.parseDPIStageTable(mouse.sent[2]))
        XCTAssertEqual(written.ids, [1, 2])
        XCTAssertEqual(written.values, [800, 1600])
        XCTAssertEqual(try cycle(mouse)?.activeID, 1)
        XCTAssertEqual(RazerCommands.parseDPI(mouse.sent[5]).x, 800)
    }
}
