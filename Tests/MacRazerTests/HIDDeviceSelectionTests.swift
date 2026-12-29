// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

final class HIDDeviceSelectionTests: XCTestCase {
    /// The Cobra HyperSpeed dongle's real interface set, captured from `MacRazer info`
    /// on hardware.
    private func hyperSpeedDongle(location: Int = 0x2100000) -> [HIDInterfaceInfo] {
        [
            .init(pid: 0x00DB, locationID: location, usagePage: 0x01, usage: 0x06, maxFeatureReportSize: 0),
            .init(pid: 0x00DB, locationID: location, usagePage: 0x01, usage: 0x06, maxFeatureReportSize: 1),
            .init(pid: 0x00DB, locationID: location, usagePage: 0x01, usage: 0x02, maxFeatureReportSize: 90),
            .init(pid: 0x00DB, locationID: location, usagePage: 0x59, usage: 0x01, maxFeatureReportSize: 51),
            .init(pid: 0x00DB, locationID: location, usagePage: 0x59, usage: 0x01, maxFeatureReportSize: 51),
        ]
    }

    /// A plausible Razer keyboard: unknown PID, keyboard usage, plus a big vendor-page
    /// control interface that outscores the mouse's on raw interface score.
    private func keyboard(pid: Int = 0x0226, location: Int = 0x1100000) -> [HIDInterfaceInfo] {
        [
            .init(pid: pid, locationID: location, usagePage: 0x01, usage: 0x06, maxFeatureReportSize: 0),
            .init(pid: pid, locationID: location, usagePage: 0xFF00, usage: 0x01, maxFeatureReportSize: 512),
        ]
    }

    func testPicksTheControlInterfaceOfTheOnlyDevice() {
        let interfaces = hyperSpeedDongle()
        let idx = HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaces)
        XCTAssertEqual(idx, 2, "the maxFeature-90 Mouse interface is the control channel")
    }

    func testKnownMouseBeatsKeyboardWithHigherInterfaceScore() {
        // Keyboard first in the list, and its vendor-page interface scores 1512 vs the
        // mouse's 590 — the registry rank must still pick the mouse.
        let interfaces = keyboard() + hyperSpeedDongle()
        let idx = HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaces)
        XCTAssertEqual(interfaces[idx!].pid, 0x00DB)
        XCTAssertEqual(interfaces[idx!].maxFeatureReportSize, 90)
    }

    func testUnknownMouseBeatsKeyboard() {
        // A mouse model missing from the registry still exposes a Mouse usage interface.
        let unknownMouse: [HIDInterfaceInfo] = [
            .init(pid: 0x0123, locationID: 0x3100000, usagePage: 0x01, usage: 0x02, maxFeatureReportSize: 90),
        ]
        let interfaces = keyboard() + unknownMouse
        let idx = HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaces)
        XCTAssertEqual(interfaces[idx!].pid, 0x0123)
    }

    func testTwoIdenticalMiceResolveStablyByLocation() {
        let a = hyperSpeedDongle(location: 0x2100000)
        let b = hyperSpeedDongle(location: 0x2200000)
        let forward = HIDDeviceSelection.controlInterfaceIndex(interfaces: a + b)
        let reversed = HIDDeviceSelection.controlInterfaceIndex(interfaces: b + a)
        XCTAssertEqual((a + b)[forward!].locationID, 0x2100000, "lowest location wins")
        XCTAssertEqual((b + a)[reversed!].locationID, 0x2100000, "…regardless of enumeration order")
    }

    func testNoControlCapableInterfaceReturnsNil() {
        let interfaces: [HIDInterfaceInfo] = [
            .init(pid: 0x00DB, locationID: 1, usagePage: 0x01, usage: 0x02, maxFeatureReportSize: 8),
            .init(pid: 0x0226, locationID: 2, usagePage: 0x01, usage: 0x06, maxFeatureReportSize: 0),
        ]
        XCTAssertNil(HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaces))
    }

    func testAnUnnamedUnknownDeviceIsUsableWhenItIsTheOnlyOne() {
        // Nothing better attached and no product string to rule it out: still bind the best
        // control-capable interface rather than reporting "not found" (unknown future mice
        // may look like this). A named keyboard is skipped; see the next test.
        let interfaces = keyboard()
        let idx = HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaces)
        XCTAssertEqual(interfaces[idx!].maxFeatureReportSize, 512)
    }

    func testANamedKeyboardIsNeverTakenForTheMouse() {
        let named = keyboard().map {
            HIDInterfaceInfo(pid: $0.pid, locationID: $0.locationID, usagePage: $0.usagePage, usage: $0.usage,
                             maxFeatureReportSize: $0.maxFeatureReportSize, productName: "Razer BlackWidow V4 Pro")
        }
        XCTAssertNil(HIDDeviceSelection.controlInterfaceIndex(interfaces: named),
                     "alone, it must not show as a mouse or get the support prompt")
        let interfaces = named + hyperSpeedDongle()
        XCTAssertEqual(interfaces[HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaces)!].pid, 0x00DB)
    }

    func testARegisteredMouseIsKeptWhateverItsName() {
        let renamed = hyperSpeedDongle().map {
            HIDInterfaceInfo(pid: $0.pid, locationID: $0.locationID, usagePage: $0.usagePage, usage: $0.usage,
                             maxFeatureReportSize: $0.maxFeatureReportSize, productName: "Razer Keyboard Receiver")
        }
        XCTAssertEqual(HIDDeviceSelection.controlInterfaceIndex(interfaces: renamed), 2)
    }

    // MARK: Mouse or not, by name

    func testKeyboardsAndAccessoriesAreNotMice() {
        for name in ["Razer BlackWidow V4 Pro", "Razer Huntsman Mini", "Razer Ornata V3", "Razer Tartarus Pro",
                     "Razer Blade 15", "Razer Pro Type Ultra", "Razer Kraken V3 Pro"] {
            XCTAssertFalse(HIDDeviceSelection.couldBeMouse(productName: name), name)
        }
    }

    /// The DeathStalker V2 Pro on its cable, with the interfaces its 0.15.0 report listed. It
    /// calls itself "DSV2 Pro" and has a Mouse interface, so 0.15.0 took it for a mouse. It
    /// isn't one by its id, nor by its name on an id the app doesn't know.
    func testAKeyboardCalledDSV2ProIsNotTheMouse() {
        for pid in [0x0292, 0x7FFF] {
            let keyboard = [(0x01, 0x02, 0), (0x01, 0x06, 0), (0x01, 0x06, 1), (0x0C, 0x01, 90), (0x59, 0x01, 51)].map {
                HIDInterfaceInfo(pid: pid, locationID: 1, usagePage: $0.0, usage: $0.1,
                                 maxFeatureReportSize: $0.2, productName: "DSV2 Pro")
            }
            XCTAssertNil(HIDDeviceSelection.controlInterfaceIndex(interfaces: keyboard))
            XCTAssertFalse(HIDDeviceSelection.listsAsMouse(pid: pid, productName: "DSV2 Pro"))
        }
    }

    /// A Firefly V2 mousepad next to a Basilisk V3, with the interfaces one 0.6.1 report
    /// listed. The pad has a Mouse interface with a 90-byte report, so 0.6.1 opened it when it
    /// was the only Razer device plugged in. Next to a known mouse it already lost; alone it
    /// must now be skipped too. (Switching once the mouse arrives is `isOutranked`'s job.)
    func testMousepadIsNotTheMouse() {
        let pad = [(0x01, 0x02, 90), (0x01, 0x06, 1)].map {
            HIDInterfaceInfo(pid: 0x0C04, locationID: 1, usagePage: $0.0, usage: $0.1,
                             maxFeatureReportSize: $0.2, productName: "Razer Firefly V2")
        }
        let mouse = [(0x01, 0x02, 0), (0x01, 0x06, 0), (0x01, 0x06, 1), (0x0C, 0x01, 90)].map {
            HIDInterfaceInfo(pid: 0x0099, locationID: 2, usagePage: $0.0, usage: $0.1,
                             maxFeatureReportSize: $0.2, productName: "Razer Basilisk V3")
        }
        let both = pad + mouse
        XCTAssertEqual(HIDDeviceSelection.controlInterfaceIndex(interfaces: both).map { both[$0].pid }, 0x0099)
        XCTAssertNil(HIDDeviceSelection.controlInterfaceIndex(interfaces: pad), "a mousepad alone is no mouse")
        XCTAssertFalse(HIDDeviceSelection.couldBeMouse(productName: "Razer Firefly V2"))
    }

    /// Listing mice leaves out the accessories MacRazer lights, by PID, as well as the product
    /// lines that are never mice. The Mouse Dock Chroma reports the Mouse usage and a name
    /// that could be a mouse's, so only its PID tells it apart.
    func testListingMiceLeavesOutAccessories() {
        XCTAssertTrue(HIDDeviceSelection.couldBeMouse(productName: "Razer Mouse Dock"))
        XCTAssertFalse(HIDDeviceSelection.listsAsMouse(pid: 0x007E, productName: "Razer Mouse Dock"))
        XCTAssertFalse(HIDDeviceSelection.listsAsMouse(pid: 0x0F52, productName: "Razer Thunderbolt 5 Dock Chroma"))
        XCTAssertFalse(HIDDeviceSelection.listsAsMouse(pid: 0x0099, productName: "Razer Firefly V2"))
        XCTAssertTrue(HIDDeviceSelection.listsAsMouse(pid: 0x007B, productName: "Razer Viper Ultimate Dongle"))
        XCTAssertTrue(HIDDeviceSelection.listsAsMouse(pid: 0x00A4, productName: "Razer Mouse Dock Pro"),
                      "the Mouse Dock Pro is the receiver for the mouse on it")
    }

    /// An unknown device opened first gives way when a known mouse is plugged in, and only then.
    func testUnknownDeviceGivesWayToAKnownMouse() {
        XCTAssertTrue(MouseController.isOutranked(currentPID: 0x0C04, currentLocation: 1, best: (0x0099, 2)))
        XCTAssertFalse(MouseController.isOutranked(currentPID: 0x0C04, currentLocation: 1, best: (0x0C04, 1)),
                       "selection still picks it")
        XCTAssertFalse(MouseController.isOutranked(currentPID: 0x0C04, currentLocation: 1, best: nil))
        XCTAssertFalse(MouseController.isOutranked(currentPID: 0x0C04, currentLocation: 1, best: (0xFFF0, 2)),
                       "only a known mouse is worth the switch")
        XCTAssertTrue(MouseController.isOutranked(currentPID: 0x00DB, currentLocation: 1, best: (0x00DA, 2)),
                      "its own cable takes over from the dongle")
        XCTAssertFalse(MouseController.isOutranked(currentPID: 0x00DA, currentLocation: 2, best: (0x00DB, 1)),
                       "never the other way")
        XCTAssertFalse(MouseController.isOutranked(currentPID: 0x00DB, currentLocation: 1, best: (0x0099, 2)),
                       "another known mouse doesn't take over")
    }

    /// A report names the interface the test opened, even when selection would pick another.
    func testReportNamesTheOpenedInterface() {
        let ids: [UInt64] = [11, 22, 33]
        XCTAssertEqual(HIDDeviceSelection.reportedControlIndex(registryIDs: ids, opened: 33, selected: { 0 }), 2)
        XCTAssertEqual(HIDDeviceSelection.reportedControlIndex(registryIDs: ids, opened: 99, selected: { 0 }), 0,
                       "the opened one is gone: fall back to selection")
        XCTAssertEqual(HIDDeviceSelection.reportedControlIndex(registryIDs: ids, opened: nil, selected: { 1 }), 1)
    }

    func testMiceStayMice() {
        // The registry's names, plus older ones that share words with other product lines.
        let names = RazerDevices.known.map(\.name) + ["Razer DeathAdder Chroma", "Razer Mamba Chroma",
                                                       "Razer Naga Trinity", "Razer Orochi V2",
                                                       // A mouse on the dock, if it shows as the dock.
                                                       "Razer Mouse Dock Pro"]
        for name in names {
            XCTAssertTrue(HIDDeviceSelection.couldBeMouse(productName: name), name)
        }
    }
}
