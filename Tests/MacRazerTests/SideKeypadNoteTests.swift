// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// A Naga's side keypad types number keys, which the event tap can't tell from the keyboard.
/// The Buttons page says so for every Naga. Only the Trinity's device test reads the keypad.
final class SideKeypadNoteTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        super.tearDown()
    }

    private func remapper() -> ButtonRemapper {
        let name = "MacRazer.SideKeypadNoteTests.\(UUID().uuidString)"
        suites.append(name)
        return ButtonRemapper(defaults: UserDefaults(suiteName: name)!)
    }

    func testOnlyTheNagaTrinityIsFlagged() {
        XCTAssertTrue(RazerDevices.sideKeysTypeNumbers(pid: 0x0067), "Naga Trinity")
        let flagged = RazerDevices.known.filter { $0.sideKeysTypeNumbers }.map(\.pid)
        XCTAssertEqual(flagged, [0x0067])
        XCTAssertFalse(RazerDevices.sideKeysTypeNumbers(pid: 0x00DB), "Cobra HyperSpeed")
        XCTAssertFalse(RazerDevices.sideKeysTypeNumbers(pid: 0xFFFF), "unknown mouse")
    }

    func testEveryNagaGetsTheNote() {
        let nagas = RazerDevices.known.filter { $0.name.hasPrefix("Razer Naga") }.map(\.pid)
        XCTAssertTrue(nagas.contains(0x00E7), "Naga V3 Pro on the cable")
        XCTAssertTrue(nagas.contains(0x00E9), "Naga V3 Pro over Bluetooth")
        for pid in nagas { XCTAssertTrue(RazerDevices.hasSideKeypad(pid: pid), String(format: "0x%04X", pid)) }
        let noted = RazerDevices.known.filter { RazerDevices.hasSideKeypad(pid: $0.pid) }.map(\.pid)
        XCTAssertEqual(Set(noted), Set(nagas), "no other mouse")
        XCTAssertFalse(RazerDevices.hasSideKeypad(pid: 0x00DB), "Cobra HyperSpeed")
        XCTAssertFalse(RazerDevices.hasSideKeypad(pid: 0xFFFF), "unknown mouse")
    }

    func testTheRemapperShowsTheNoteForTheConnectedNaga() {
        let r = remapper()
        XCTAssertFalse(r.hasSideKeypad, "no mouse yet")
        r.setActiveDevice("trinity-serial", deviceID: 0x0067)
        XCTAssertTrue(r.hasSideKeypad)
        r.setActiveDevice("cobra-serial", deviceID: 0x00DB)
        XCTAssertFalse(r.hasSideKeypad, "another mouse took its place")
        r.setActiveDevice("trinity-serial", deviceID: 0x0067)
        r.setActiveDevice("cobra-serial")
        XCTAssertFalse(r.hasSideKeypad, "another mouse whose id hasn't come yet")
        r.setActiveDevice("cobra-serial", deviceID: 0x00DB)
        XCTAssertFalse(r.hasSideKeypad)
        r.setActiveDevice("trinity-serial", deviceID: 0x0067)
        r.setActiveDevice("trinity-serial")
        XCTAssertTrue(r.hasSideKeypad, "the same mouse again, with no id, keeps its id")
        r.setActiveDevice("v3-pro-serial", deviceID: 0x00E8)
        XCTAssertTrue(r.hasSideKeypad, "Naga V3 Pro on its dongle")
        r.setActiveDevice(nil)
        XCTAssertFalse(r.hasSideKeypad, "unplugged")
    }

    func testTheNoteSaysWhyInPlainWords() {
        let text = RemapView.sideKeypadExplanation()
        XCTAssertTrue(text.contains("numbered side buttons"))
        XCTAssertTrue(text.contains("number keys"))
        XCTAssertTrue(text.contains("can't remap them yet"))
        XCTAssertFalse(text.contains("\u{2014}"), "no em dash")
        XCTAssertFalse(text.contains("\u{2013}"), "no en dash")
    }
}
