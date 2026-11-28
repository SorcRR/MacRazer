// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The device test's lighting and DPI commands pointed at the active onboard slot, for the
/// models listed in `RazerDevices.testsInActiveSlot` (the Naga Trinity).
final class ActiveSlotChannelTests: XCTestCase {
    /// A mouse with onboard slots: brightness is kept per slot, and only the active slot's
    /// value is what its owner sees. Every write is acked, whichever slot it names.
    private final class SlotMouse: TransactionChannel {
        var active: UInt8
        var answersSlotRead = true
        var refusesBrightnessReads = false
        private(set) var brightness: [UInt8: UInt8] = [:]
        private(set) var sent: [RazerReport] = []

        init(active: UInt8) { self.active = active }

        func send(_ report: RazerReport) throws -> RazerReport { try send(report, transactionId: nil) }
        func sendWithRetry(_ report: RazerReport, attempts: Int) throws -> RazerReport {
            try send(report, transactionId: nil)
        }
        func sendWithRetry(_ report: RazerReport, attempts: Int, transactionId: UInt8?) throws -> RazerReport {
            try send(report, transactionId: transactionId)
        }
        func send(_ report: RazerReport, transactionId: UInt8?) throws -> RazerReport {
            sent.append(report)
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            switch (report.commandClass, report.commandId) {
            case (0x05, 0x84):
                guard answersSlotRead else { throw HIDDevice.HIDError.notSupported }
                reply.arguments[0] = active
            case (0x0F, 0x04):
                brightness[report.arguments[0]] = report.arguments[2]
            case (0x0F, 0x84):
                if refusesBrightnessReads { throw HIDDevice.HIDError.notSupported }
                reply.arguments[2] = brightness[report.arguments[0]] ?? 255
            default: break
            }
            return reply
        }

        /// What the owner sees.
        var shown: UInt8 { brightness[active] ?? 255 }
    }

    private func dim(_ mouse: SlotMouse, activeSlot: Bool) {
        let record: DeviceReport.StepRecord<DeviceReport.LightingData> =
            DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: activeSlot) { channel in
                _ = try? channel.send(RazerCommands.setBrightness(0, led: Razer.logoLed))
                return .init(outcome: .passed)
            }
        XCTAssertEqual(record.outcome, .passed)
    }

    func testAMouseOnSlotTwoSeesTheWrite() {
        let mouse = SlotMouse(active: 2)
        dim(mouse, activeSlot: true)
        XCTAssertEqual(mouse.shown, 0, "the dim reached the slot in use")
        XCTAssertNil(mouse.brightness[1], "slot 1 left alone")
    }

    /// What the Trinity's third report looks like: acked, and nothing on the mouse changed.
    func testWithoutItTheWriteLandsInSlotOne() {
        let mouse = SlotMouse(active: 2)
        dim(mouse, activeSlot: false)
        XCTAssertEqual(mouse.brightness[1], 0)
        XCTAssertEqual(mouse.shown, 255)
        XCTAssertFalse(mouse.sent.contains { $0.commandClass == 0x05 }, "no slot read when it's off")
    }

    func testSlotOneAndNoAnswerLeaveTheCommandsAsTheyWere() {
        let onOne = SlotMouse(active: 1)
        XCTAssertFalse(ActiveSlotChannel.wrapping(onOne) is ActiveSlotChannel)
        let silent = SlotMouse(active: 2)
        silent.answersSlotRead = false
        XCTAssertFalse(ActiveSlotChannel.wrapping(silent) is ActiveSlotChannel)
        dim(silent, activeSlot: true)
        XCTAssertEqual(silent.brightness[1], 0, "falls back to slot 1")
    }

    func testOnlyLightingAndDPIGetTheSlot() {
        XCTAssertTrue(ActiveSlotChannel.takesSlot(RazerCommands.setBrightness(10, led: Razer.logoLed)))
        XCTAssertTrue(ActiveSlotChannel.takesSlot(RazerCommands.getBrightness(led: Razer.scrollLed)))
        XCTAssertTrue(ActiveSlotChannel.takesSlot(RazerCommands.setDPI(x: 800, y: 800)))
        XCTAssertTrue(ActiveSlotChannel.takesSlot(RazerCommands.getDPI()))
        XCTAssertTrue(ActiveSlotChannel.takesSlot(RazerCommands.getDPIStages()))
        XCTAssertFalse(ActiveSlotChannel.takesSlot(DeviceTestSteps.activeSlotRead))
        XCTAssertFalse(ActiveSlotChannel.takesSlot(RazerCommands.getBatteryLevel()))
    }

    func testASlotOutsideOneToFiveIsIgnored() {
        var reply = DeviceTestSteps.activeSlotRead
        reply.status = RazerStatus.successful.rawValue
        reply.arguments[0] = 2
        XCTAssertEqual(ActiveSlotChannel.slot(from: reply), 2)
        reply.arguments[0] = 0
        XCTAssertNil(ActiveSlotChannel.slot(from: reply))
        reply.arguments[0] = 9
        XCTAssertNil(ActiveSlotChannel.slot(from: reply))
        reply.arguments[0] = 2
        reply.status = 0x05
        XCTAssertNil(ActiveSlotChannel.slot(from: reply))
    }

    func testOnlyTheTrinityOptsIn() {
        XCTAssertEqual(RazerDevices.testsInActiveSlot, [0x0067])
    }
}

extension ActiveSlotChannelTests {
    /// Identify read slot 1's brightness. The lighting step on slot 2 puts back slot 2's own.
    func testTheLightingStepRestoresTheActiveSlotsBrightness() throws {
        let mouse = SlotMouse(active: 2)
        _ = try mouse.send(RazerCommands.setBrightness(200, led: Razer.logoLed))  // slot 1
        var slotTwo = RazerCommands.setBrightness(90, led: Razer.logoLed)
        slotTwo.arguments[0] = 2
        _ = try mouse.send(slotTwo)
        var swept = RazerCommands.getBrightness(led: Razer.logoLed)
        swept.arguments[2] = 200
        let sweep = [DeviceProbe.LEDAnswer(name: "LOGO", led: Razer.logoLed,
                                           result: .success(.init(value: 200, response: swept)))]
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.lighting($0, sweep: sweep, restoreEffect: nil, seconds: 0, wait: { _ in })
        }
        XCTAssertEqual(record.data?.dimShown, true)
        XCTAssertEqual(record.data?.restored, true)
        XCTAssertEqual(record.data?.groups["LOGO"], 90, "the report gives slot 2's brightness")
        XCTAssertEqual(mouse.shown, 90, "slot 2 back to its own brightness")
        XCTAssertEqual(mouse.brightness[1], 200, "slot 1 untouched")
    }
}

extension ActiveSlotChannelTests {
    /// A light that won't answer on the active slot is left out, not restored from slot 1.
    func testALightThatDoesntAnswerOnTheSlotIsLeftAlone() {
        let mouse = SlotMouse(active: 2)
        var swept = RazerCommands.getBrightness(led: Razer.scrollLed)
        swept.arguments[2] = 200
        let sweep = [DeviceProbe.LEDAnswer(name: "SCROLL", led: Razer.scrollLed,
                                           result: .success(.init(value: 200, response: swept)))]
        mouse.refusesBrightnessReads = true
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.lighting($0, sweep: sweep, restoreEffect: nil, seconds: 0, wait: { _ in })
        }
        XCTAssertEqual(record.outcome, .failed, "not read as a mouse without lights")
        XCTAssertEqual(record.error?.contains("slot 2"), true)
        XCTAssertNil(mouse.brightness[2], "nothing written to slot 2")
    }
}

extension ActiveSlotChannelTests {
    /// A zone effect reply that echoes the slot still restores.
    func testAnEffectReplyEchoingTheSlotStillRestores() throws {
        let channel = ActiveSlotChannel(base: SlotMouse(active: 2), slot: 2)
        var reply = RazerCommands.getEffect(led: Razer.logoLed)
        reply.status = RazerStatus.successful.rawValue
        for (i, b) in [UInt8(2), Razer.logoLed, 0x01, 0, 0, 0x01, 255, 0, 0, 0, 0, 0].enumerated() { reply.arguments[i] = b }
        let settled = channel.settled(reply, for: RazerCommands.getEffect(led: Razer.logoLed))
        XCTAssertEqual(settled.arguments[0], 0)
        XCTAssertNotNil(RazerCommands.effectRestore(from: settled, led: Razer.logoLed))
        XCTAssertEqual(channel.settled(reply, for: RazerCommands.getBrightness(led: Razer.logoLed)).arguments[0], 2,
                       "only the effect read is settled")
    }
}
