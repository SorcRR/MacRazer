// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The device test's lighting and DPI commands pointed at the active onboard slot, for the
/// models listed in `RazerDevices.testsInActiveSlot` (the Naga Trinity, Mamba
/// Wireless and Basilisk Ultimate).
final class ActiveSlotChannelTests: XCTestCase {
    /// A mouse with onboard slots: brightness is kept per slot, and only the active slot's
    /// value is what its owner sees. Every write is acked, whichever slot it names.
    private final class SlotMouse: TransactionChannel {
        var active: UInt8
        var answersSlotRead = true
        var refusesBrightnessReads = false
        private(set) var brightness: [UInt8: UInt8] = [:]
        /// DPI per slot, as a raw (hi, lo) pair for X.
        var dpi: [UInt8: UInt16] = [:]
        /// Each slot's effect per zone: the effect report's arguments past the slot byte.
        var effects: [UInt8: [UInt8: [UInt8]]] = [:]
        /// The zones that answer an effect read (0F/82). Others refuse it.
        var effectReadable: Set<UInt8> = []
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
            case (0x04, 0x05):
                dpi[report.arguments[0]] = UInt16(report.arguments[1]) << 8 | UInt16(report.arguments[2])
            case (0x04, 0x85):
                let value = dpi[report.arguments[0]] ?? 800
                for i in [1, 3] {
                    reply.arguments[i] = UInt8(value >> 8)
                    reply.arguments[i + 1] = UInt8(value & 0xFF)
                }
            case (0x0F, 0x02):
                effects[report.arguments[0], default: [:]][report.arguments[1]] = Array(report.arguments[2..<12])
            case (0x0F, 0x82):
                let led = report.arguments[1]
                guard effectReadable.contains(led) else { throw HIDDevice.HIDError.notSupported }
                reply.arguments[0] = 0
                for (i, b) in (effects[report.arguments[0]]?[led] ?? []).enumerated() { reply.arguments[2 + i] = b }
            default: break
            }
            return reply
        }

        /// What the owner sees.
        var shown: UInt8 { brightness[active] ?? 255 }

        /// A zone's static colour in `slot`, nil when it holds another effect or none.
        func staticColour(slot: UInt8, led: UInt8) -> RGB? {
            guard let e = effects[slot]?[led], e[0] == 0x01 else { return nil }
            return RGB(r: e[4], g: e[5], b: e[6])
        }

        /// Sets a zone's effect in `slot` as Synapse would leave it.
        func store(_ report: RazerReport, slot: UInt8) {
            effects[slot, default: [:]][report.arguments[1]] = Array(report.arguments[2..<12])
        }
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
        // Slot 1 is wrapped, so the report can say which slot it was, but nothing changes.
        let onOne = SlotMouse(active: 1)
        let wrapped = try? XCTUnwrap(ActiveSlotChannel.wrapping(onOne) as? ActiveSlotChannel)
        XCTAssertEqual(wrapped?.slot, 1)
        let write = RazerCommands.setBrightness(0, led: Razer.logoLed)
        XCTAssertEqual(wrapped?.pointed(write).arguments, write.arguments)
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

    func testOnlyTheModelsWithASlotMissOptIn() {
        XCTAssertEqual(RazerDevices.testsInActiveSlot, [0x0067, 0x0072, 0x0073, 0x0088, 0x0099, 0x00EA])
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
    /// Off on slot 2 and lit on slot 1: it comes on, dims and goes off again, on slot 2 alone.
    func testALightOffOnTheActiveSlotComesOnThere() throws {
        let mouse = SlotMouse(active: 2)
        _ = try mouse.send(RazerCommands.setBrightness(200, led: Razer.logoLed))
        var slotTwo = RazerCommands.setBrightness(0, led: Razer.logoLed)
        slotTwo.arguments[0] = 2
        _ = try mouse.send(slotTwo)
        let before = mouse.sent.count
        var swept = RazerCommands.getBrightness(led: Razer.logoLed)
        swept.arguments[2] = 200
        let sweep = [DeviceProbe.LEDAnswer(name: "LOGO", led: Razer.logoLed,
                                           result: .success(.init(value: 200, response: swept)))]
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.lighting($0, sweep: sweep, restoreEffect: nil, seconds: 0, wait: { _ in })
        }
        let writes = mouse.sent[before...].filter { $0.commandClass == 0x0F && $0.commandId == 0x04 }
        XCTAssertEqual(writes.map { $0.arguments[2] }, [255, 0, 0], "on, dark, back off")
        XCTAssertEqual(Set(writes.map { $0.arguments[0] }), [2])
        XCTAssertEqual(record.data?.restored, true)
        XCTAssertEqual(mouse.brightness[1], 200, "slot 1 untouched")
    }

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

extension ActiveSlotChannelTests {
    /// The DPI step reads, writes and restores the slot in use, and says which it was.
    func testTheDPIStepRunsOnTheActiveSlot() {
        let mouse = SlotMouse(active: 2)
        mouse.dpi = [1: 1600, 2: 800]
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.dpi($0, maxProbe: false)
        }
        XCTAssertEqual(record.outcome, .passed)
        XCTAssertEqual(record.data?.original, 800, "slot 2's DPI, not slot 1's")
        XCTAssertEqual(record.data?.onboardSlot, 2)
        XCTAssertTrue(mouse.sent.contains { $0.commandClass == 0x04 && $0.commandId == 0x05 && $0.arguments[0] == 2 })
        XCTAssertEqual(mouse.dpi, [1: 1600, 2: 800], "both slots as they were")
    }

    /// No slot answer: the step writes slot 1, as the app does, and the report says nothing.
    func testWithNoSlotAnswerTheReportNamesNoSlot() {
        let mouse = SlotMouse(active: 2)
        mouse.answersSlotRead = false
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.dpi($0, maxProbe: false)
        }
        XCTAssertNil(record.data?.onboardSlot)
    }

    /// The red goes only to zones whose own effect on the active slot was read, and the app's
    /// own setting (what it keeps on slot 1) is never written to the slot in use.
    func testTheRedSkipsAZoneWhoseEffectCantBeReadBack() throws {
        let mouse = SlotMouse(active: 2)
        let blue = RGB(r: 0, g: 0, b: 255)
        mouse.store(RazerCommands.setStatic(led: Razer.logoLed, rgb: blue), slot: 2)
        mouse.store(RazerCommands.setStatic(led: Razer.scrollLed, rgb: blue), slot: 2)
        mouse.effectReadable = [Razer.logoLed]   // the scroll wheel's effect can't be read
        var swept = RazerCommands.getBrightness(led: Razer.logoLed)
        swept.arguments[2] = 200
        let sweep = [DeviceProbe.LEDAnswer(name: "LOGO", led: Razer.logoLed,
                                           result: .success(.init(value: 200, response: swept)))]
        let green = RGB(r: 0, g: 255, b: 0)
        let appSetting = [RazerCommands.setStatic(led: Razer.logoLed, rgb: green),
                          RazerCommands.setStatic(led: Razer.scrollLed, rgb: green)]
        let red = RGB(r: 255, g: 0, b: 0)
        let reds = [RazerCommands.setStatic(led: Razer.logoLed, rgb: red),
                    RazerCommands.setStatic(led: Razer.scrollLed, rgb: red)]
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.lighting($0, sweep: sweep, restoreEffect: appSetting, red: reds,
                                     seconds: 0, wait: { _ in })
        }
        let data = try XCTUnwrap(record.data)
        XCTAssertTrue(data.redShown)
        XCTAssertTrue(data.restored)
        XCTAssertEqual(data.onboardSlot, 2)
        XCTAssertEqual(data.redSkipped, true, "the scroll wheel was left out")
        XCTAssertEqual(mouse.staticColour(slot: 2, led: Razer.logoLed), blue, "the logo's own colour back")
        XCTAssertEqual(mouse.staticColour(slot: 2, led: Razer.scrollLed), blue, "the scroll wheel never touched")
        XCTAssertFalse(mouse.sent.contains { $0.commandId == 0x02 && $0.arguments[6...8] == [0, 255, 0] },
                       "the app's setting never sent")
    }

    /// With no zone's own effect readable on the active slot, nothing turns red, and that
    /// isn't a failed restore.
    func testNoReadableEffectMeansNoRedAndNothingToRestore() throws {
        let mouse = SlotMouse(active: 2)
        var swept = RazerCommands.getBrightness(led: Razer.logoLed)
        swept.arguments[2] = 200
        let sweep = [DeviceProbe.LEDAnswer(name: "LOGO", led: Razer.logoLed,
                                           result: .success(.init(value: 200, response: swept)))]
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.lighting($0, sweep: sweep,
                                     restoreEffect: [RazerCommands.setStatic(led: Razer.logoLed, rgb: RGB(r: 0, g: 255, b: 0))],
                                     red: [RazerCommands.setStatic(led: Razer.logoLed, rgb: RGB(r: 255, g: 0, b: 0))],
                                     seconds: 0, wait: { _ in })
        }
        let data = try XCTUnwrap(record.data)
        XCTAssertTrue(data.dimShown)
        XCTAssertFalse(data.redShown)
        XCTAssertEqual(data.redSkipped, true, "not tried, rather than refused")
        XCTAssertTrue(data.restored)
        XCTAssertNil(mouse.effects[2])
    }

    /// On slot 1 the app's setting is what the slot holds, so a zone whose effect can't be
    /// read still turns red and goes back to that setting, as on any other model.
    func testOnSlotOneTheRedStillFallsBackToTheAppsSetting() throws {
        let mouse = SlotMouse(active: 1)
        var swept = RazerCommands.getBrightness(led: Razer.logoLed)
        swept.arguments[2] = 200
        let sweep = [DeviceProbe.LEDAnswer(name: "LOGO", led: Razer.logoLed,
                                           result: .success(.init(value: 200, response: swept)))]
        let green = RGB(r: 0, g: 255, b: 0)
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.lighting($0, sweep: sweep,
                                     restoreEffect: [RazerCommands.setStatic(led: Razer.logoLed, rgb: green)],
                                     red: [RazerCommands.setStatic(led: Razer.logoLed, rgb: RGB(r: 255, g: 0, b: 0))],
                                     seconds: 0, wait: { _ in })
        }
        let data = try XCTUnwrap(record.data)
        XCTAssertEqual(data.onboardSlot, 1)
        XCTAssertTrue(data.redShown)
        XCTAssertNil(data.redSkipped)
        XCTAssertTrue(data.restored)
        XCTAssertEqual(mouse.staticColour(slot: 1, led: Razer.logoLed), green)
    }

    /// An effects-only light on another slot whose effect can't be read: the red isn't tried,
    /// and that is a failure to say so, not "no lights".
    func testAColourOnlyLightWithNoReadableEffectIsNotReportedAsMissing() {
        let mouse = SlotMouse(active: 2)
        let record = DeviceTestSteps.recorded(mouse, standard: 0x1F, matrix: 0x1F, activeSlot: true) {
            DeviceTestSteps.lighting($0, sweep: [],
                                     restoreEffect: [RazerCommands.setStatic(led: Razer.logoLed, rgb: RGB(r: 0, g: 255, b: 0))],
                                     red: [RazerCommands.setStatic(led: Razer.logoLed, rgb: RGB(r: 255, g: 0, b: 0))],
                                     colourOnly: true, seconds: 0, wait: { _ in })
        }
        XCTAssertEqual(record.outcome, .failed)
        XCTAssertEqual(record.data?.redSkipped, true)
        XCTAssertNil(mouse.effects[2], "nothing written")
    }

    /// The button step's watch reads DPI from the slot in use, so a DPI button there shows.
    func testTheStateWatchReadsTheActiveSlotsDPI() {
        let mouse = SlotMouse(active: 2)
        mouse.dpi = [1: 1600, 2: 800]
        let channel = FixedTransactionChannel(base: mouse, standard: 0x1F, matrix: 0x1F, overrides: [:])
        XCTAssertEqual(DeviceTestSteps.mouseState(channel, activeSlot: true).dpi, 800)
        XCTAssertEqual(DeviceTestSteps.mouseState(channel, activeSlot: true).slot, 2)
        XCTAssertEqual(DeviceTestSteps.mouseState(channel).dpi, 1600, "other models read slot 1")
    }

    /// A missed slot read is a gap for the DPI too: slot 1's value would read as a change.
    func testTheStateWatchSkipsDPIWhenTheSlotReadMisses() {
        let mouse = SlotMouse(active: 2)
        mouse.dpi = [1: 1600, 2: 800]
        mouse.answersSlotRead = false
        let channel = FixedTransactionChannel(base: mouse, standard: 0x1F, matrix: 0x1F, overrides: [:])
        let state = DeviceTestSteps.mouseState(channel, activeSlot: true)
        XCTAssertNil(state.dpi)
        XCTAssertNil(state.slot)
        XCTAssertEqual(DeviceTestSteps.mouseState(channel).dpi, 1600, "other models still read DPI")
    }
}
