// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The Naga Trinity's 7 button side ring types number keys, which the event tap can't tell
/// from the keyboard. The Buttons page says so for that mouse, and for no other.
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

    func testTheRemapperShowsTheNoteForTheConnectedTrinity() {
        let r = remapper()
        XCTAssertFalse(r.sideKeysTypeNumbers, "no mouse yet")
        r.setActiveDevice("trinity-serial", deviceID: 0x0067)
        XCTAssertTrue(r.sideKeysTypeNumbers)
        r.setActiveDevice("cobra-serial", deviceID: 0x00DB)
        XCTAssertFalse(r.sideKeysTypeNumbers, "another mouse took its place")
        r.setActiveDevice("trinity-serial", deviceID: 0x0067)
        r.setActiveDevice("cobra-serial")
        XCTAssertFalse(r.sideKeysTypeNumbers, "another mouse whose id hasn't come yet")
        r.setActiveDevice("cobra-serial", deviceID: 0x00DB)
        XCTAssertFalse(r.sideKeysTypeNumbers)
        r.setActiveDevice("trinity-serial", deviceID: 0x0067)
        r.setActiveDevice("trinity-serial")
        XCTAssertTrue(r.sideKeysTypeNumbers, "the same mouse again, with no id, keeps its id")
        r.setActiveDevice(nil)
        XCTAssertFalse(r.sideKeysTypeNumbers, "unplugged")
    }

    func testTheNoteSaysWhyInPlainWords() {
        let text = RemapView.sideKeypadExplanation()
        XCTAssertTrue(text.contains("7 and 12 button side plates"))
        XCTAssertTrue(text.contains("number keys"))
        XCTAssertTrue(text.contains("can't remap them yet"))
        XCTAssertFalse(text.contains("\u{2014}"), "no em dash")
        XCTAssertFalse(text.contains("\u{2013}"), "no en dash")
    }
}
