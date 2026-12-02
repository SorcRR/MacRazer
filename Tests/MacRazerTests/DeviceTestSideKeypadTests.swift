// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The Naga Trinity's device test reads its side keypad's button entries on the slot in use,
/// so a report can show where an onboard write would have to go. Reads only.
final class DeviceTestSideKeypadTests: XCTestCase {
    private let trinity = RazerDevices.info(pid: 0x0067)
    private let found = DeviceReport.StepRecord<DeviceReport.IdentifyData>(outcome: .passed, data: .init(
        standardAttempts: [], lightingAttempts: [], standardId: 0x1F, lightingId: 0x1F))

    func testTheSlotsAsked() {
        XCTAssertEqual(DeviceTestSteps.sideKeypadSlots(activeSlot: nil), [0x00, 0x01], "no slot answer")
        XCTAssertEqual(DeviceTestSteps.sideKeypadSlots(activeSlot: 0x01), [0x00, 0x01], "the sweep may miss slot 1")
        XCTAssertEqual(DeviceTestSteps.sideKeypadSlots(activeSlot: 0x02), [0x00, 0x02])
    }

    func testTheActiveSlotComesFromItsRead() {
        func read(_ answer: DeviceReport.CapabilityAnswer, _ first: UInt8) -> [DeviceReport.CapabilityRead] {
            [.init(name: "activeProfileSlot", commandClass: 0x05, commandId: 0x84, answer: answer,
                   response: answer == .answered ? [first, 0, 0] : nil)]
        }
        XCTAssertEqual(DeviceTestSteps.activeSlot(in: read(.answered, 2)), 2)
        XCTAssertNil(DeviceTestSteps.activeSlot(in: read(.answered, 0)), "not a slot")
        XCTAssertNil(DeviceTestSteps.activeSlot(in: read(.answered, 6)), "past five")
        XCTAssertNil(DeviceTestSteps.activeSlot(in: read(.noAnswer, 2)))
        XCTAssertNil(DeviceTestSteps.activeSlot(in: []))
    }

    func testEachReadNamesTheSlotItAsked() {
        let mouse = FakeMouse()
        let reads = DeviceTestSteps.readSideKeypad(mouse, activeSlot: 0x02)
        let ids = Array(DeviceTestSteps.sideKeypadIds)
        XCTAssertEqual(reads.map(\.name), Array(repeating: "buttonFunctionSlot0", count: ids.count)
                       + Array(repeating: "buttonFunctionSlot2", count: ids.count))
        XCTAssertEqual(mouse.sent.map { $0.arguments[0] }, Array(repeating: 0x00, count: ids.count)
                       + Array(repeating: 0x02, count: ids.count))
        XCTAssertEqual(mouse.sent.map { $0.arguments[1] }, ids + ids)
        XCTAssertTrue(mouse.sent.allSatisfy { $0.commandClass == 0x02 && $0.commandId == 0x8C && $0.commandId & 0x80 != 0 },
                      "every one is a button function get")
        XCTAssertTrue(reads.allSatisfy { $0.answer == .answered && $0.response?.count == DeviceTestSteps.capabilityResponseBytes })
    }

    func testASilentSlotStopsAfterThreeTimeouts() {
        /// Times out on slot 0, refuses id 0x51 on slot 2, answers the rest.
        final class Mouse: DeviceProbeChannel {
            func send(_ report: RazerReport) throws -> RazerReport { try sendWithRetry(report, attempts: 1) }
            func sendWithRetry(_ report: RazerReport, attempts: Int) throws -> RazerReport {
                if report.arguments[0] == 0x00 { throw HIDDevice.HIDError.timeout }
                if report.arguments[1] == 0x51 { throw HIDDevice.HIDError.commandFailed }
                return report
            }
        }
        let reads = DeviceTestSteps.readSideKeypad(Mouse(), activeSlot: 0x02)
        let slot0 = reads.filter { $0.name == "buttonFunctionSlot0" }
        let slot2 = reads.filter { $0.name == "buttonFunctionSlot2" }
        XCTAssertEqual(slot0.map(\.answer), [.noAnswer, .noAnswer, .noAnswer])
        XCTAssertEqual(slot2.count, DeviceTestSteps.sideKeypadIds.count, "a refusal doesn't stop it")
        XCTAssertEqual(slot2[1].answer, .failed)
        XCTAssertNil(slot2[1].response)
    }

    func testAReplyForAnotherIdIsNoAnswer() {
        /// Replays the first reply it gave for every later id.
        final class Mouse: DeviceProbeChannel {
            var first: RazerReport?
            func send(_ report: RazerReport) throws -> RazerReport { try sendWithRetry(report, attempts: 1) }
            func sendWithRetry(_ report: RazerReport, attempts: Int) throws -> RazerReport {
                if let first { return first }
                first = report
                return report
            }
        }
        let reads = DeviceTestSteps.readSideKeypad(Mouse(), activeSlot: nil)
        let slot0 = reads.filter { $0.name == "buttonFunctionSlot0" }
        XCTAssertEqual(slot0.map(\.answer), [.answered, .noAnswer, .noAnswer, .noAnswer],
                       "0x50 answers, then three leftovers end the slot")
        XCTAssertNil(slot0[1].response)
    }

    func testOnlyTheTrinityAsksAndItFitsTheWorkersLimit() throws {
        let mouse = FakeMouse()
        mouse.answers(DeviceTestSteps.activeSlotRead) { $0[0] = 0x02 }
        let data = try XCTUnwrap(DeviceTestSteps.capabilities(mouse, identify: found, registry: trinity))
        let keypad = data.reads.filter { $0.name.hasPrefix("buttonFunctionSlot") }
        XCTAssertEqual(keypad.count, 2 * DeviceTestSteps.sideKeypadIds.count)
        // The Worker refuses a report with more than 64 reads (MAX_CAPABILITY_READS).
        XCTAssertLessThanOrEqual(data.reads.count, 64)
        // The keypad goes before the table sweep, whose leftovers would share its command.
        let gets = mouse.sent.filter { $0.commandClass == 0x02 && $0.commandId == 0x8C }
        let firstKeypad = try XCTUnwrap(gets.firstIndex { $0.arguments[0] == 0x00 })
        let firstSweep = try XCTUnwrap(gets.firstIndex { $0.arguments[1] == 0x01 })
        XCTAssertLessThan(firstKeypad, firstSweep)

        let onSlot1 = FakeMouse()
        onSlot1.answers(DeviceTestSteps.activeSlotRead) { $0[0] = 0x01 }
        let slot1 = try XCTUnwrap(DeviceTestSteps.capabilities(onSlot1, identify: found, registry: trinity))
        XCTAssertEqual(slot1.reads.filter { $0.name == "buttonFunctionSlot1" }.count,
                       DeviceTestSteps.sideKeypadIds.count, "slot 1 is asked, not left to the sweep")

        let other = try XCTUnwrap(DeviceTestSteps.capabilities(FakeMouse(), identify: found,
                                                               registry: RazerDevices.info(pid: 0x00DB)))
        XCTAssertFalse(other.reads.contains { $0.name.hasPrefix("buttonFunctionSlot") }, "the Cobra isn't asked")
        XCTAssertEqual(other.reads.count, DeviceTestSteps.capabilityReads.count)
    }
}
