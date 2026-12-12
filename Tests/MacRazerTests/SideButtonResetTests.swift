// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The rows come from a Cobra HyperSpeed over Bluetooth (0x00DC) whose side buttons Synapse
/// had set to Ctrl+V and Ctrl+C (a Report an Issue on 0.9.0). The report keeps only the first
/// 12 bytes of each reply and the parser needs 16, so the rest is padded with zeros: the
/// missing bytes are the blocks' last two bytes, zero in every block read so far.
final class SideButtonResetTests: XCTestCase {
    private func reply(_ first12: [UInt8]) -> Data { Data(first12 + [0, 0, 0, 0]) }

    private let back = [UInt8]([4, 0, 2, 1, 2, 1, 1, 4, 25, 0, 0, 0])
    private let forward = [UInt8]([5, 0, 2, 1, 2, 1, 1, 5, 6, 0, 0, 0])
    private let leftClick = [UInt8]([1, 0, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0])

    func testTheReportedRowsReadAsCtrlVAndCtrlCOverTheSideButtons() throws {
        let function = try BLEProtocol.parseButtonFunction(id: 4, reply(back))
        XCTAssertEqual(function.current, [0x02, 0x02, 0x01, 0x19, 0, 0, 0])
        XCTAssertEqual(function.factory, [0x01, 0x01, 0x04, 0, 0, 0, 0])

        let remaps = [SideButtonReset.remap(id: 4, payload: reply(back)),
                      SideButtonReset.remap(id: 5, payload: reply(forward))].compactMap { $0 }
        XCTAssertEqual(remaps.map(\.id), [4, 5])
        XCTAssertEqual(remaps.map(\.factory), [SideButtonReset.mouseBlock(4), SideButtonReset.mouseBlock(5)])
        XCTAssertEqual(remaps.map { SideButtonReset.describe($0.current) }, ["⌃V", "⌃C"])
    }

    // MARK: - USB reads carry the current block only

    func testAUSBReadOfCtrlVIsARemap() throws {
        let remap = try XCTUnwrap(SideButtonReset.remap(id: 4, block: [0x02, 0x02, 0x01, 0x19, 0, 0, 0]))
        XCTAssertEqual(remap.factory, SideButtonReset.mouseBlock(4))
        XCTAssertEqual(SideButtonReset.describe(remap.current), "⌃V")
    }

    func testAUSBFactoryBlockIsNoRemap() {
        XCTAssertNil(SideButtonReset.remap(id: 4, block: SideButtonReset.mouseBlock(4)))
    }

    func testAUSBEmptyBlockIsNoRemap() {
        XCTAssertNil(SideButtonReset.remap(id: 4, block: [0, 0, 0, 0, 0, 0, 0]))
    }

    func testAUSBReplyForAnotherEntryHasNoBlock() {
        var reply = RazerReport(commandClass: 0x02, commandId: 0x8C, dataSize: 0x0A)
        reply.arguments[1] = 0x05
        reply.arguments[3] = 0x02
        XCTAssertNil(SideButtonReset.usbBlock(id: 0x04, reply: reply))
        XCTAssertEqual(SideButtonReset.usbBlock(id: 0x05, reply: reply), [0x02, 0, 0, 0, 0, 0, 0])
    }

    func testTheUSBNoticeNamesTheActiveProfile() {
        let remap = SideButtonReset.Remap(id: 4, current: [0x02, 0x02, 0x01, 0x19, 0, 0, 0],
                                          factory: SideButtonReset.mouseBlock(4))
        XCTAssertTrue(SideButtonReset.noticeText([remap], activeProfileOnly: true).contains("the profile the mouse is using"))
        XCTAssertTrue(SideButtonReset.noticeText([remap]).contains("in the mouse itself"))
    }

    func testUSBOnlyOffersTheSideButtons() {
        XCTAssertNil(SideButtonReset.remap(id: 1, block: [0x02, 0x02, 0, 0x04, 0, 0, 0]))
    }

    func testAUSBBlockMacRazerCantNameIsNoRemap() {
        // A macro or other unknown function: no factory block from the mouse to check against,
        // so it is never offered for an overwrite.
        XCTAssertNil(SideButtonReset.remap(id: 4, block: [0x03, 0x01, 0x07, 0, 0, 0, 0]))
        XCTAssertNil(SideButtonReset.remap(id: 4, block: [0x01, 0x01, 0x7F, 0, 0, 0, 0]))
    }

    func testTheViperUltimateTestReadIsARemap() {
        // Forward holding ⌘C, as hanlin317's Viper Ultimate read it (#148).
        XCTAssertNotNil(SideButtonReset.remap(id: 5, block: [0x02, 0x02, 0x08, 0x06, 0, 0, 0]))
    }

    // MARK: - USB reset against a fake mouse

    /// A USB mouse with a button table per profile slot. 05/84 names `active`, or is refused.
    private final class FakeUSBMouse: RazerTransport {
        var table: [UInt8: [UInt8: [UInt8]]]
        var active: UInt8?
        var writeStatus: UInt8 = 0x02
        var ignoresWrites = false
        private(set) var writes: [(slot: UInt8, id: UInt8)] = []
        init(table: [UInt8: [UInt8: [UInt8]]], active: UInt8?) { self.table = table; self.active = active }

        let productID = 0x007b
        let productName = "Fake Viper"
        let locationID = 1
        let isBluetooth = false
        func close() {}

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            var reply = report
            reply.status = 0x02
            switch (report.commandClass, report.commandId) {
            case (0x05, 0x84):
                guard let active else { throw HIDDevice.HIDError.notSupported }
                reply.arguments[0] = active
            case (0x02, 0x8C):
                let block = table[report.arguments[0]]?[report.arguments[1]] ?? Array(repeating: 0, count: 7)
                for (i, byte) in block.enumerated() { reply.arguments[3 + i] = byte }
            case (0x02, 0x0C):
                writes.append((report.arguments[0], report.arguments[1]))
                reply.status = writeStatus
                if writeStatus == 0x02 && !ignoresWrites {
                    table[report.arguments[0], default: [:]][report.arguments[1]] = Array(report.arguments[3..<10])
                }
            default:
                throw HIDDevice.HIDError.notSupported
            }
            return reply
        }
    }

    private let ctrlV: [UInt8] = [0x02, 0x02, 0x01, 0x19, 0, 0, 0]
    private var backRemap: SideButtonReset.Remap {
        SideButtonReset.Remap(id: 4, current: ctrlV, factory: SideButtonReset.mouseBlock(4))
    }

    func testAUSBResetWritesTheSlotInUseOnly() throws {
        let mouse = FakeUSBMouse(table: [1: [4: ctrlV], 2: [4: ctrlV]], active: 2)
        XCTAssertEqual(try SideButtonReset.reset(remap: backRemap, on: mouse), 2)
        XCTAssertEqual(mouse.writes.map(\.slot), [2])
        XCTAssertEqual(mouse.table[2]?[4], SideButtonReset.mouseBlock(4))
        XCTAssertEqual(mouse.table[1]?[4], ctrlV)
        XCTAssertEqual(SideButtonReset.usbDoneText(slot: 2), "Side buttons reset in profile 2, the one the mouse is using.")
    }

    func testAUSBResetFallsBackToSlotOneWhenTheMouseDoesntSay() throws {
        let mouse = FakeUSBMouse(table: [1: [4: ctrlV]], active: nil)
        XCTAssertNil(try SideButtonReset.reset(remap: backRemap, on: mouse))
        XCTAssertEqual(mouse.writes.map(\.slot), [1])
        XCTAssertEqual(SideButtonReset.usbDoneText(slot: nil), "Side buttons reset in the mouse's first profile.")
    }

    func testAUSBResetWritesNothingWhenTheButtonChanged() {
        // The page read slot 1, then the mouse moved to slot 2, whose Back is factory.
        let mouse = FakeUSBMouse(table: [1: [4: ctrlV], 2: [4: SideButtonReset.mouseBlock(4)]], active: 2)
        XCTAssertThrowsError(try SideButtonReset.reset(remap: backRemap, on: mouse)) {
            XCTAssertEqual($0 as? SideButtonReset.ResetError, .changed)
        }
        XCTAssertTrue(mouse.writes.isEmpty)
    }

    func testAUSBResetTheMouseRefusesFails() {
        let mouse = FakeUSBMouse(table: [1: [4: ctrlV]], active: 1)
        mouse.writeStatus = 0x05
        XCTAssertThrowsError(try SideButtonReset.reset(remap: backRemap, on: mouse)) {
            guard case HIDDevice.HIDError.commandFailed = $0 else { return XCTFail("\($0)") }
        }
    }

    func testAUSBResetThatDoesntReadBackFails() {
        let mouse = FakeUSBMouse(table: [1: [4: ctrlV]], active: 1)
        mouse.ignoresWrites = true
        XCTAssertThrowsError(try SideButtonReset.reset(remap: backRemap, on: mouse)) {
            XCTAssertEqual($0 as? SideButtonReset.ResetError, .notReadBack)
        }
    }

    func testAButtonOnItsFactoryFunctionIsNoRemap() {
        XCTAssertNil(SideButtonReset.remap(id: 4, payload: reply([4, 0, 1, 1, 1, 1, 4, 4, 0, 0, 0, 0])))
    }

    func testOnlyTheSideButtonsAreOffered() {
        XCTAssertNil(SideButtonReset.remap(id: 1, payload: reply(leftClick)))
    }

    func testAHyperShiftFlagIsNotReadAsAFactoryBlock() {
        var shifted = back
        shifted[1] = 0x01
        XCTAssertNil(SideButtonReset.remap(id: 4, payload: reply(shifted)))
    }

    func testAFactoryBlockThatIsNotTheButtonItselfIsLeftAlone() {
        // Factory block 01 01 05 on entry 4: not the layout this was read from.
        XCTAssertNil(SideButtonReset.remap(id: 4, payload: reply([4, 0, 2, 1, 2, 1, 1, 5, 25, 0, 0, 0])))
    }

    func testAShortOrMismatchedReplyIsNoRemap() {
        XCTAssertNil(SideButtonReset.remap(id: 4, payload: Data(back)))
        XCTAssertNil(SideButtonReset.remap(id: 5, payload: reply(back)))
    }

    func testAMacroStillCountsWithoutALabel() throws {
        // Type 05 (a macro) on Back: offered, but not described.
        let remap = try XCTUnwrap(SideButtonReset.remap(id: 4, payload: reply([4, 0, 5, 1, 1, 1, 7, 4, 0, 0, 0, 0])))
        XCTAssertNil(SideButtonReset.describe(remap.current))
        XCTAssertTrue(SideButtonReset.noticeText([remap]).contains("Back does something else"))
    }

    func testSwappedButtonsAndALoneModifierAreDescribedHonestly() throws {
        let swapped = try XCTUnwrap(SideButtonReset.remap(id: 4, payload: reply([4, 0, 1, 1, 1, 1, 5, 4, 0, 0, 0, 0])))
        XCTAssertEqual(SideButtonReset.describe(swapped.current), "Forward")
        XCTAssertFalse(SideButtonReset.noticeText([swapped]).contains("mouse buttons"))
        XCTAssertNil(SideButtonReset.describe([0x02, 0x02, 0x01, 0x00, 0, 0, 0]))
    }

    private var factoryBack: [UInt8] { [4, 0, 1, 1, 1, 1, 4, 4, 0, 0, 0, 0] }

    func testASlotHoldsTheRemapOnlyWhenItsReadMatchesExactly() throws {
        let remap = try XCTUnwrap(SideButtonReset.remap(id: 4, payload: reply(back)))
        XCTAssertTrue(SideButtonReset.slotHolds(remap, slotPayload: reply(back)))
        XCTAssertFalse(SideButtonReset.slotHolds(remap, slotPayload: reply(factoryBack)))
        // Ctrl+X instead of Ctrl+V: one byte off.
        XCTAssertFalse(SideButtonReset.slotHolds(remap, slotPayload: reply([4, 0, 2, 1, 2, 1, 1, 4, 27, 0, 0, 0])))
        // Another entry's reply, or one too short to read.
        XCTAssertFalse(SideButtonReset.slotHolds(remap, slotPayload: reply(forward)))
        XCTAssertFalse(SideButtonReset.slotHolds(remap, slotPayload: Data(back)))
        XCTAssertEqual(BLEProtocol.Key.buttonFunctionGet(4, slot: 2).bytes, [0x08, 0x84, 0x02, 0x04])
    }

    func testTheSameRemapInEverySlotResetsEverySlot() throws {
        let remap = try XCTUnwrap(SideButtonReset.remap(id: 4, payload: reply(back)))
        let reads = Dictionary(uniqueKeysWithValues: SideButtonReset.slots.map { ($0, reply(back)) })
        // Whatever slot 03/82 names, even a wrong one, every slot holding it is written.
        XCTAssertEqual(try SideButtonReset.slotsToReset(remap, activeSlot: 2, slotPayloads: reads), [1, 2, 3, 4, 5])
        XCTAssertEqual(try SideButtonReset.slotsToReset(remap, activeSlot: 1, slotPayloads: reads), [1, 2, 3, 4, 5])
        // Three of five hold it, one holds something else: only the three.
        let some: [UInt8: Data] = [1: reply(back), 2: reply(factoryBack), 3: reply(back), 4: reply(back),
                                   5: reply([4, 0, 2, 1, 2, 1, 1, 4, 27, 0, 0, 0])]
        XCTAssertEqual(try SideButtonReset.slotsToReset(remap, activeSlot: 3, slotPayloads: some), [1, 3, 4])
        XCTAssertEqual(SideButtonReset.doneText(profiles: 3), "Side buttons reset on all 3 profiles that had the remap.")
    }

    func testTheRemapOnlyInTheReportedSlotResetsThatSlot() throws {
        let remap = try XCTUnwrap(SideButtonReset.remap(id: 4, payload: reply(back)))
        let reads: [UInt8: Data] = [1: reply(factoryBack), 2: reply(back), 3: reply(factoryBack)]
        XCTAssertEqual(try SideButtonReset.slotsToReset(remap, activeSlot: 2, slotPayloads: reads), [2])
        XCTAssertEqual(SideButtonReset.doneText(profiles: 1), "Side buttons reset.")
    }

    func testTheRemapOnlyInAnotherSlotWritesNothing() throws {
        let remap = try XCTUnwrap(SideButtonReset.remap(id: 4, payload: reply(back)))
        let reads: [UInt8: Data] = [1: reply(factoryBack), 2: reply(factoryBack), 3: reply(back)]
        XCTAssertThrowsError(try SideButtonReset.slotsToReset(remap, activeSlot: 1, slotPayloads: reads)) {
            XCTAssertEqual($0 as? SideButtonReset.ResetError, .slotUnconfirmed)
        }
        // The named slot refused its read: the same.
        XCTAssertThrowsError(try SideButtonReset.slotsToReset(remap, activeSlot: 1, slotPayloads: [3: reply(back)])) {
            XCTAssertEqual($0 as? SideButtonReset.ResetError, .slotUnconfirmed)
        }
    }

    func testTheRemapInNoSlotWritesNothing() throws {
        let remap = try XCTUnwrap(SideButtonReset.remap(id: 4, payload: reply(back)))
        XCTAssertThrowsError(try SideButtonReset.slotsToReset(remap, activeSlot: 1, slotPayloads: [1: reply(factoryBack)])) {
            XCTAssertEqual($0 as? SideButtonReset.ResetError, .notInAnySlot)
        }
        XCTAssertThrowsError(try SideButtonReset.slotsToReset(remap, activeSlot: 1, slotPayloads: [:])) {
            XCTAssertEqual($0 as? SideButtonReset.ResetError, .notInAnySlot)
        }
    }

    func testFailuresReadAsPlainSentences() {
        let errors: [Error] = [SideButtonReset.ResetError.slotUnconfirmed, SideButtonReset.ResetError.notInAnySlot,
                               SideButtonReset.ResetError.notReadBack, SideButtonReset.ResetError.partlyWritten,
                               HIDDevice.HIDError.timeout, HIDDevice.HIDError.commandFailed]
        for error in errors {
            let text = SideButtonReset.failureText(error)
            XCTAssertFalse(text.contains("operation couldn"), text)
            XCTAssertFalse(text.contains("status 0x"), text)
            XCTAssertFalse(text.contains("—"), text)
        }
        XCTAssertTrue(SideButtonReset.failureText(SideButtonReset.ResetError.slotUnconfirmed).contains("changed nothing"))
        XCTAssertTrue(SideButtonReset.failureText(SideButtonReset.ResetError.notInAnySlot).contains("changed nothing"))
        XCTAssertFalse(SideButtonReset.doneText(profiles: 3).contains("—"))
    }

    func testTheResetWriteIsTheFactoryBlockInTheActiveSlot() {
        XCTAssertEqual(BLEProtocol.Key.buttonFunctionSet(4, slot: 2).bytes, [0x08, 0x04, 0x02, 0x04])
        XCTAssertEqual(BLEProtocol.buttonFunctionPayload(id: 4, block: SideButtonReset.mouseBlock(4), slot: 2),
                       [0x02, 0x04, 0x00, 0x01, 0x01, 0x04, 0, 0, 0, 0])
        XCTAssertEqual(BLEProtocol.Key.buttonFunctionGet(5).bytes, [0x08, 0x84, 0x00, 0x05])
    }

    func testTheNoticeNamesBothButtons() {
        let remaps = [SideButtonReset.remap(id: 4, payload: reply(back)),
                      SideButtonReset.remap(id: 5, payload: reply(forward))].compactMap { $0 }
        let text = SideButtonReset.noticeText(remaps)
        XCTAssertTrue(text.contains("Back sends ⌃V and Forward sends ⌃C"), text)
        XCTAssertTrue(text.contains("until they're reset"))
        XCTAssertFalse(text.contains("—"))
    }

    /// The lists inside the page's English sentences are English on a Mac set to any language:
    /// in Spanish the Mac's own formatting made it "Back sends ⌃V y Forward sends ⌃C".
    func testListsInsideEnglishSentencesAreEnglishWhateverTheMacsLanguage() {
        XCTAssertEqual(ListFormatter.english(["Back"]), "Back")
        XCTAssertEqual(ListFormatter.english(["Back", "Forward"]), "Back and Forward")
        XCTAssertEqual(ListFormatter.english(["A", "B", "C"]), "A, B, and C")
        XCTAssertTrue(RemapView.competingAppsText(["SteerMouse", "BetterMouse"]).contains("SteerMouse and BetterMouse"))
    }

    /// A Cobra Pro over Bluetooth whose side buttons were switched off in its own memory, as its
    /// device test read them (2026-12-12).
    func testASideButtonSetToNothingIsARemap() {
        let payload = Data([0x05, 0, 0, 1, 0, 1, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0])
        let remap = SideButtonReset.remap(id: 0x05, payload: payload)
        XCTAssertEqual(remap?.current, [0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(remap?.factory, SideButtonReset.mouseBlock(0x05))
        XCTAssertTrue(SideButtonReset.noticeText([remap].compactMap { $0 }).contains("Forward sends nothing"))
    }

    func testOnlyTheCobrasOverBluetoothAreChecked() {
        XCTAssertTrue(RazerDevices.detectsOnboardSideButtonRemaps(pid: 0x00DC))
        XCTAssertTrue(RazerDevices.detectsOnboardSideButtonRemaps(pid: 0x00B1))
        XCTAssertFalse(RazerDevices.detectsOnboardSideButtonRemaps(pid: 0x00B0))
        XCTAssertFalse(RazerDevices.detectsOnboardSideButtonRemaps(pid: 0x00DB))
        XCTAssertFalse(RazerDevices.detectsOnboardSideButtonRemaps(pid: 0x00BA))
    }
}
