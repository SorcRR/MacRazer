// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The side keypad check's write and put-back (`DeviceTestSteps.writeSideKeypad`), against a
/// mouse that keeps a button table per profile slot.
final class SideKeypadCheckTests: XCTestCase {
    /// Answers 05/84 with its slot, and 02/8C and 02/0C from a table per slot. Entries it was
    /// told to refuse answer a write with failure and keep their block.
    private final class TableMouse: RazerTransport {
        var productID = 0x008F
        var productName = "Razer Naga Pro"
        var locationID = 1
        var isBluetooth = false
        var activeSlot: UInt8? = 2
        var tables: [UInt8: [UInt8: [UInt8]]] = [:]
        var refusesWrites: Set<UInt8> = []
        var writes: [(slot: UInt8, id: UInt8, block: [UInt8])] = []

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            switch (report.commandClass, report.commandId) {
            case (0x05, 0x84):
                guard let activeSlot else { throw HIDDevice.HIDError.commandFailed }
                reply.arguments[0] = activeSlot
            case (0x02, 0x8C):
                let slot = report.arguments[0], id = report.arguments[1]
                guard let block = tables[slot]?[id] else { throw HIDDevice.HIDError.commandFailed }
                for (i, byte) in block.enumerated() { reply.arguments[3 + i] = byte }
            case (0x02, 0x0C):
                let slot = report.arguments[0], id = report.arguments[1]
                let block = Array(report.arguments[3..<10])
                writes.append((slot, id, block))
                if refusesWrites.contains(id) { reply.status = RazerStatus.failure.rawValue } else { tables[slot]?[id] = block }
            default:
                throw HIDDevice.HIDError.commandFailed
            }
            return reply
        }

        func close() {}
    }

    private static let one = DeviceTestSteps.typesOne

    /// A Naga Pro's table as its report read it: the 12 button plate at 0x40, the 6 button one
    /// at 0x50, both starting with a 1.
    private func nagaPro() -> TableMouse {
        let mouse = TableMouse()
        var table: [UInt8: [UInt8]] = [0x04: [1, 1, 4, 0, 0, 0, 0]]
        for (i, usage) in [0x1E, 0x1F, 0x20].enumerated() {
            table[0x40 + UInt8(i)] = DeviceTestSteps.keyBlock(UInt8(usage))
            table[0x50 + UInt8(i)] = DeviceTestSteps.keyBlock(UInt8(usage))
        }
        mouse.tables = [1: table, 2: table]
        return mouse
    }

    func testOnlyEntriesTypingOneAreTargets() {
        let table: [(id: UInt8, block: [UInt8])] = [
            (0x40, Self.one), (0x41, DeviceTestSteps.keyBlock(0x1F)),
            (0x48, [2, 2, 0x02, 0x1E, 0, 0, 0]), // Shift+1 isn't the factory 1
            (0x50, Self.one), (0x58, Self.one), (0x59, Self.one), (0x5A, Self.one),
        ]
        XCTAssertEqual(DeviceTestSteps.sideKeypadTargets(table).map(\.id), [0x40, 0x50, 0x58, 0x59],
                       "one per stand-in key")
    }

    func testTheStandInsAvoidTheKeysMacRazerOrMacOSUse() {
        XCTAssertFalse(DeviceTestSteps.standInKeys.contains(0x6F), "F20 is the DPI button's")
        XCTAssertTrue(DeviceTestSteps.standInKeys.allSatisfy { $0 > 0x6A }, "F13 to F15 can change brightness")
        XCTAssertEqual(DeviceTestSteps.standInKeys.count, DeviceTestSteps.standInKeyCodes.count)
    }

    func testItWritesTheSlotInUseAndRecordsTheLeftoverFirst() {
        let mouse = nagaPro()
        var leftover: ([SideKeypadLeftover.Entry], UInt8)?
        let result = DeviceTestSteps.writeSideKeypad(mouse) { entries, slot in
            XCTAssertTrue(mouse.writes.isEmpty, "recorded before the first write")
            leftover = (entries, slot)
        }
        XCTAssertEqual(result.slot, 2)
        XCTAssertEqual(leftover?.1, 2)
        XCTAssertEqual(leftover?.0.map(\.id), [0x40, 0x50])
        XCTAssertEqual(mouse.writes.map(\.slot), [2, 2], "never slot 1 while slot 2 is in use")
        XCTAssertEqual(result.entries.map(\.standIn), [0x6B, 0x6C], "one key per entry, to tell which plate is on")
        XCTAssertTrue(result.entries.allSatisfy { $0.written && $0.readBack })
        XCTAssertEqual(mouse.tables[1]?[0x40], Self.one, "other slots untouched")
    }

    func testPuttingBackRestoresOnlyWhatStillHoldsTheStandIn() {
        let mouse = nagaPro()
        let result = DeviceTestSteps.writeSideKeypad(mouse) { _, _ in }
        // Something else changed 0x50 meanwhile: it isn't ours to put back.
        mouse.tables[2]?[0x50] = DeviceTestSteps.keyBlock(0x04)
        let entries = result.entries.map { SideKeypadLeftover.Entry(id: UInt8($0.id), original: $0.original.map(UInt8.init)) }
        let standIns = Dictionary(uniqueKeysWithValues: result.entries.map { (UInt8($0.id), UInt8($0.standIn)) })
        let restored = DeviceTestSteps.restoreSideKeypad(mouse, slot: 2, entries: entries, standIns: standIns)
        XCTAssertEqual(restored, [0x40: true, 0x50: false])
        XCTAssertEqual(mouse.tables[2]?[0x40], Self.one)
        XCTAssertEqual(mouse.tables[2]?[0x50], DeviceTestSteps.keyBlock(0x04))
    }

    /// A launch after a crash doesn't know which key went where: any of F16 to F19 is ours.
    func testALeftoverIsPutBackWithoutKnowingTheStandIn() {
        let mouse = nagaPro()
        mouse.tables[2]?[0x50] = DeviceTestSteps.keyBlock(0x6D)
        let restored = DeviceTestSteps.restoreSideKeypad(mouse, slot: 2, entries: [.init(id: 0x50, original: Self.one)], standIns: [:])
        XCTAssertEqual(restored, [0x50: true])
        XCTAssertEqual(mouse.tables[2]?[0x50], Self.one)
    }

    func testARefusedWriteIsRecordedAndStillChecked() {
        let mouse = nagaPro()
        mouse.refusesWrites = [0x50]
        let result = DeviceTestSteps.writeSideKeypad(mouse) { _, _ in }
        XCTAssertEqual(result.entries.map(\.written), [true, false])
        XCTAssertEqual(result.entries.map(\.readBack), [true, false])
    }

    func testAMouseWithNoEntryTypingOneIsLeftAlone() {
        let mouse = nagaPro()
        mouse.tables[2]?[0x40] = DeviceTestSteps.keyBlock(0x04)
        mouse.tables[2]?[0x50] = DeviceTestSteps.keyBlock(0x04)
        var marked = false
        let result = DeviceTestSteps.writeSideKeypad(mouse) { _, _ in marked = true }
        XCTAssertTrue(result.entries.isEmpty)
        XCTAssertFalse(marked)
        XCTAssertTrue(mouse.writes.isEmpty)
    }

    /// A mouse that doesn't answer button table reads isn't read 32 times over.
    func testAMouseWithoutATableIsGivenUpOnQuickly() {
        let mouse = nagaPro()
        mouse.tables = [:]
        var reads = 0
        let counting = CountingMouse(mouse) { reads += 1 }
        let result = DeviceTestSteps.writeSideKeypad(counting) { _, _ in XCTFail("nothing to write") }
        XCTAssertTrue(result.entries.isEmpty)
        XCTAssertEqual(reads, DeviceTestSteps.sideKeypadGiveUpAfter)
    }

    private final class CountingMouse: RazerTransport {
        let inner: TableMouse
        let onRead: () -> Void
        init(_ inner: TableMouse, onRead: @escaping () -> Void) { self.inner = inner; self.onRead = onRead }
        var productID: Int { inner.productID }
        var productName: String { inner.productName }
        var locationID: Int { inner.locationID }
        var isBluetooth: Bool { inner.isBluetooth }
        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            if report.commandClass == 0x02, report.commandId == 0x8C { onRead() }
            return try inner.sendWithRetry(report)
        }
        func close() {}
    }

    func testTheLeftoverSurvivesARelaunch() {
        let name = "MacRazer.SideKeypadCheckTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let record = SideKeypadLeftover.Record(productID: 0x008F, slot: 2, entries: [.init(id: 0x40, original: Self.one)])
        SideKeypadLeftover.mark(record, defaults: defaults)
        XCTAssertEqual(SideKeypadLeftover.record(defaults: defaults), record)
        SideKeypadLeftover.clear(defaults: defaults)
        XCTAssertNil(SideKeypadLeftover.record(defaults: defaults))
    }

    func testOnlyUSBNagasAreOffered() {
        var report = DeviceReport(appVersion: "0", macOSVersion: "0",
                                  device: .init(vendorID: 0x1532, productID: 0x008F, name: "Razer Naga Pro", connection: .cable, interfaces: []),
                                  identify: .init(outcome: .passed), battery: .init(outcome: .skipped), dpi: .init(outcome: .skipped),
                                  polling: .init(outcome: .skipped), lighting: .init(outcome: .skipped), buttons: .init(outcome: .skipped))
        XCTAssertTrue(DeviceTestSteps.offersSideKeypadCheck(report))
        report.device.connection = .bluetooth
        XCTAssertFalse(DeviceTestSteps.offersSideKeypadCheck(report))
        report.device.connection = .dongle
        report.device.productID = 0x00DB
        XCTAssertFalse(DeviceTestSteps.offersSideKeypadCheck(report), "Cobra HyperSpeed")
        report.device.productID = 0x008F
        report.identify.outcome = .failed
        XCTAssertFalse(DeviceTestSteps.offersSideKeypadCheck(report))
    }

    func testTheReportLinesMatchTheWorkers() {
        let data = DeviceReport.SideKeypadData(
            seize: ["e00002c1", "e00002c1"], slot: 2,
            entries: [.init(id: 0x40, original: [2, 2, 0, 0x1E, 0, 0, 0], standIn: 0x6B, written: true, readBack: true, restored: true),
                      .init(id: 0x50, original: [2, 2, 0, 0x1E, 0, 0, 0], standIn: 0x6C, written: false, readBack: false, restored: true)],
            heard: ["07:6b"], tapSaw: ["07:6b"], restored: true)
        XCTAssertEqual(DeviceReportOutput.sideKeypadLines(data), [
            "Side keypad, holding it: macOS said no (e00002c1, e00002c1)",
            "Side keypad, stand-in keys: slot 2; 0x40 → F16 heard, tap saw it; 0x50 → F17 refused; put back",
        ])
        XCTAssertEqual(DeviceReportOutput.sideKeypadLines(.init(seize: ["0"], seizedHeard: true, seizedReachedMac: false)), [
            "Side keypad, holding it: heard; kept from macOS",
            "Side keypad, stand-in keys: no entry typing 1",
        ])
        XCTAssertEqual(DeviceReportOutput.sideKeypadLines(nil), [])
    }

    func testTheSummariesReadPlainly() {
        var data = DeviceReport.SideKeypadData(seize: ["e00002c1"])
        XCTAssertEqual(DeviceTestView.sideKeypadSeizeSummary(data), "macOS said no")
        XCTAssertEqual(DeviceTestView.sideKeypadWriteSummary(data), "No button typing 1 found")
        data.entries = [.init(id: 0x40, original: [2, 2, 0, 0x1E, 0, 0, 0], standIn: 0x6B, written: true, readBack: true)]
        data.heard = ["07:6b"]
        data.tapSaw = ["07:6b"]
        XCTAssertEqual(DeviceTestView.sideKeypadWriteSummary(data), "Works")
        for text in [DeviceTestModel.sideKeypadNotPutBack, DeviceTestView.sideKeypadSeizeSummary(data)] {
            XCTAssertFalse(text.contains("\u{2014}"), "no em dash")
        }
    }
}
