// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Two cases the Cobra HyperSpeed's cable (0x00DA) opened: the menu label once a saved action
/// can sit over an entry that isn't DPI Cycle, and only while driver mode carries it out, and
/// what a mouse with no DPI button is refused. Nothing reaches a mouse: the controller's device
/// queue is held for the whole run.
final class DpiButtonUSBLabelTests: XCTestCase {
    private let copy = ButtonRemapper.presets.first { $0.id == "copy" }!.action

    private static let heldController: MouseController = {
        let controller = MouseController()
        let hold = DispatchSemaphore(value: 0)
        controller.runUserCommandForTesting { hold.wait() }
        return controller
    }()

    private final class FakeSource: PrivateKeySource {
        private(set) var isRunning = false
        func start(productID: Int, onEvent: @escaping (PrivateKeyEvent) -> Void,
                   onNotice: @escaping (MouseNotice) -> Void) -> Bool { isRunning = true; return true }
        func stop() { isRunning = false }
        func canWatch(productID: Int) -> Bool { true }
    }

    private func defaults(_ name: String) -> UserDefaults {
        let suite = "MacRazerTests.DpiButtonUSBLabelTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    /// The same Cobra (one serial, so one saved action) used on its cable, then over
    /// Bluetooth, where its entry 0x60 holds Back (written over Bluetooth before). On the cable
    /// Copy is saved as MacRazer's (no entry is written there). Over Bluetooth it is loaded, so
    /// driver mode is wanted, and once it is engaged the short key carries out Copy, so the menu
    /// has to say Copy and not the entry's Back. Until then a press is the entry's Back, and so
    /// is the menu. Before the cable, a saved action always had DPI Cycle in the entry
    /// (`configureDpiCycle` wrote it first), so the two could not disagree.
    func testOverBluetoothTheMenuNamesTheActionMacRazerCarriesOut() {
        let r = ButtonRemapper(defaults: defaults(#function), actionEmitter: { _ in }, privateKeys: FakeSource())
        r.setActiveDevice("COBRA-SERIAL", deviceID: 0x00DA)
        r.saveDpiSoftwareAction(copy)
        r.setActiveDevice("COBRA-SERIAL", deviceID: 0x00DC)
        XCTAssertEqual(r.dpiCycleSoftwareAction, copy, "the cable's action is loaded over Bluetooth")
        XCTAssertNotEqual(r.currentDpiDriverModeNeed, .none, "and is MacRazer's to carry out there")
        // `DpiCycleBindingSection.menuLabel` over Bluetooth: the label of the entry as read.
        XCTAssertEqual(r.dpiCycleLabel(for: .back), "Back", "driver mode isn't engaged yet: a press is Back")
        r.dpiDriverModeChanged(.engaged)
        XCTAssertEqual(r.dpiCycleLabel(for: .back), copy.label + " (MacRazer)",
                       "the menu says Back while a short press does Copy")
    }

    /// The menu names the saved action exactly when a press carries it out
    /// (`ButtonRemapper.dpiDriverModeInEffect`, what `handlePrivateKey` asks), over Bluetooth and
    /// on the cable alike. In every other state the firmware runs the entry, and the menu names
    /// it as it would with no action saved: over Bluetooth the entry as read (Back here), on the
    /// cable DPI Cycle (default). Those states: driver mode not set up (a permission missing, or
    /// not yet tried), being set up, refused by the mouse, and engaged but with the mouse away.
    func testTheMenuNamesTheSavedActionOnlyWhileAPressCarriesItOut() {
        let states: [(mode: DpiDriverModeState, paused: Bool)] = [
            (.off, false), (.engaging, false), (.unavailable("The mouse didn't take it."), false),
            (.off, true), (.engaged, true), (.engaged, false),
        ]
        let links: [(name: String, pid: Int, entry: BLEProtocol.DPIButtonBinding, firmware: String)] = [
            ("Bluetooth", 0x00DC, .back, "Back"),
            ("Bluetooth", 0x00DC, .dpiCycle, "DPI Cycle (default)"),
            // `DpiCycleBindingSection.menuLabel` on a cable: DPI Cycle, the only thing its entry runs.
            ("cable", 0x00DA, .dpiCycle, "DPI Cycle (default)"),
        ]
        for link in links {
            for state in states {
                let what = "\(link.name), entry \(link.entry.label), \(state.mode), paused \(state.paused)"
                var emitted: [RemapAction] = []
                let r = ButtonRemapper(defaults: defaults(#function), actionEmitter: { emitted.append($0) },
                                       privateKeys: FakeSource())
                r.setActiveDevice("COBRA-SERIAL", deviceID: link.pid)
                r.saveDpiSoftwareAction(copy)
                r.dpiDriverModeChanged(state.mode)
                r.remappingPaused = state.paused
                r.handlePrivateKey(PrivateKeyEvent(code: DpiButtonPrivateKeys.cobraHyperSpeed.short, isDown: true))
                r.handlePrivateKey(PrivateKeyEvent(code: DpiButtonPrivateKeys.cobraHyperSpeed.short, isDown: false))
                let carriedOut = emitted == [copy]
                XCTAssertEqual(carriedOut, state.mode == .engaged && !state.paused, what)
                XCTAssertEqual(r.dpiDriverModeInEffect, carriedOut, what)
                XCTAssertEqual(r.dpiCycleLabel(for: link.entry), carriedOut ? copy.label + " (MacRazer)" : link.firmware,
                               what)
            }
        }
    }

    /// On a Cobra whose entry holds F20 (left there by something else: MacRazer never writes it
    /// to a mouse with private keys), a press types F20 and nothing takes it while driver mode
    /// isn't in effect, so the menu asks for a choice as it does with no action saved. The
    /// Basilisk V3 X's F20 bridge, which isn't driver mode, names its action as it always did.
    func testF20NamesTheActionOnlyWhereSomethingCarriesItOut() {
        let media = RemapAction.mediaKey(code: 16, name: "Play / Pause")
        let cobra = ButtonRemapper(defaults: defaults(#function), actionEmitter: { _ in }, privateKeys: FakeSource())
        cobra.setActiveDevice("COBRA-SERIAL", deviceID: 0x00DC)
        cobra.saveDpiSoftwareAction(media)
        XCTAssertEqual(cobra.dpiCycleLabel(for: .softwareBridge), "MacRazer action (choose…)")
        cobra.dpiDriverModeChanged(.engaged)
        XCTAssertEqual(cobra.dpiCycleLabel(for: .softwareBridge), media.label + " (MacRazer)")

        let basilisk = ButtonRemapper(defaults: defaults(#function + "-basilisk"), actionEmitter: { _ in },
                                      privateKeys: FakeSource())
        basilisk.setActiveDevice("BASILISK", deviceID: 0x00BA)
        XCTAssertFalse(basilisk.supportsDpiPrivateKeys)
        XCTAssertEqual(basilisk.dpiCycleLabel(for: .softwareBridge), "MacRazer action (choose…)")
        basilisk.saveDpiSoftwareAction(media)
        XCTAssertFalse(basilisk.dpiDriverModeInEffect)
        XCTAssertEqual(basilisk.dpiCycleLabel(for: .softwareBridge), media.label + " (MacRazer)")
        XCTAssertEqual(basilisk.dpiCycleLabel(for: .dpiCycle), "DPI Cycle (default)")
    }

    /// `configureDpiButton`'s contract (#175): "False, and nothing written, when this mouse
    /// can't carry it out". `onboardEntry` is also false for no mouse at all and for any mouse
    /// without private keys, and those must still be refused: without that, Launchpad was
    /// taken and a write of DPI Cycle was queued on the controller.
    func testConfigureDpiButtonRefusesWhatThisMouseCantCarryOut() {
        for (key, pid): (String?, Int?) in [(nil, nil), ("PLAIN-USB", 0x00A3)] {
            let r = ButtonRemapper(defaults: defaults(#function), actionEmitter: { _ in }, privateKeys: FakeSource())
            r.setActiveDevice(key, deviceID: pid)
            // The permissions a real run has. Set after `setActiveDevice`, and nothing below
            // installs a tap.
            r.loadPreviewState()
            XCTAssertTrue(r.remappingPermissionsGranted)
            XCTAssertFalse(r.supportsDpiButtonBinding)
            XCTAssertFalse(r.supportsDpiPrivateKeys)
            XCTAssertFalse(r.configureDpiButton(.launchpad, controller: Self.heldController), key ?? "no mouse")
        }
    }
}
