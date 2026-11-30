// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Two cases the Cobra HyperSpeed's cable (0x00DA) opened: the menu label once a saved action
/// can sit over an entry that isn't DPI Cycle, and what a mouse with no DPI button is refused.
/// Nothing reaches a mouse: the controller's device queue is held for the whole run.
final class DpiButtonUSBLabelTests: XCTestCase {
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
    /// driver mode is wanted and the short key carries out Copy, so the menu has to say Copy
    /// and not the entry's Back. Before the cable, a saved action always had DPI Cycle in the
    /// entry (`configureDpiCycle` wrote it first), so the two could not disagree.
    func testOverBluetoothTheMenuNamesTheActionMacRazerCarriesOut() {
        let copy = ButtonRemapper.presets.first { $0.id == "copy" }!.action
        let r = ButtonRemapper(defaults: defaults(#function), actionEmitter: { _ in }, privateKeys: FakeSource())
        r.setActiveDevice("COBRA-SERIAL", deviceID: 0x00DA)
        r.saveDpiSoftwareAction(copy)
        r.setActiveDevice("COBRA-SERIAL", deviceID: 0x00DC)
        XCTAssertEqual(r.dpiCycleSoftwareAction, copy, "the cable's action is loaded over Bluetooth")
        XCTAssertNotEqual(r.currentDpiDriverModeNeed, .none, "and is MacRazer's to carry out there")
        // `DpiCycleBindingSection.menuLabel` over Bluetooth: the label of the entry as read.
        XCTAssertEqual(r.dpiCycleLabel(for: .back), copy.label + " (MacRazer)",
                       "the menu says Back while a short press does Copy")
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
