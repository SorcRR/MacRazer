// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The Basilisk V4 HyperSpeed's own polling command, 00:0E / 00:8E, and its dongle's lighting,
/// written on ZERO_LED and read back on 0x0A (openrazer/openrazer#2959).
final class BasiliskV4HyperSpeedTests: XCTestCase {
    func testPollingReadIs008EWithVarstore() {
        let read = RazerCommands.pollingRateRead(command: .basiliskV4HyperSpeed).report
        XCTAssertEqual(read.commandClass, 0x00)
        XCTAssertEqual(read.commandId, 0x8E)
        XCTAssertEqual(read.dataSize, 0x02)
        XCTAssertEqual(read.arguments[0], 0x01)
    }

    func testPollingWriteIsOne000ECommandWithClassicCodes() {
        for (hz, code) in [(1000, UInt8(0x01)), (500, 0x02), (250, 0x04), (125, 0x08)] {
            let reports = RazerCommands.setPollingRateReports(hz, command: .basiliskV4HyperSpeed)
            XCTAssertEqual(reports.count, 1, "\(hz)")
            XCTAssertEqual(reports[0].commandClass, 0x00)
            XCTAssertEqual(reports[0].commandId, 0x0E)
            XCTAssertEqual(reports[0].dataSize, 0x02)
            XCTAssertEqual(Array(reports[0].arguments[0...1]), [0x01, code], "\(hz)")
        }
        // A rate this mouse lacks falls back to 1000 Hz.
        XCTAssertEqual(RazerCommands.setPollingRateV4HyperSpeed(8000).arguments[1], 0x01)
    }

    func testPollingAnswerDecodesTheSecondArgument() {
        var resp = RazerReport(commandClass: 0x00, commandId: 0x8E, dataSize: 0x02)
        resp.arguments[0] = 0x01
        for (code, hz) in [(UInt8(0x01), 1000), (0x02, 500), (0x04, 250), (0x08, 125), (0x10, 0)] {
            resp.arguments[1] = code
            XCTAssertEqual(RazerCommands.parsePollingRateV4HyperSpeed(resp), hz, "code \(code)")
        }
    }

    /// The cable can leave the mouse at 250 Hz. The dongle then reads it as that, and the device
    /// test puts it back rather than leaving 1000 Hz.
    func testTheDeviceTestPuts250HzBack() {
        let mouse = PollingMouse(code: 0x04)
        let record = DeviceTestSteps.polling(mouse, command: .basiliskV4HyperSpeed)
        XCTAssertEqual(record.outcome, .passed)
        XCTAssertEqual(record.data?.original, 250)
        XCTAssertEqual(record.data?.restored, true)
        XCTAssertEqual(mouse.code, 0x04)
        XCTAssertEqual(PopoverView.pollRates(pid: 0x00EA, showsQuarter: true), [125, 250, 500, 1000])
        XCTAssertEqual(PopoverView.pollRates(pid: 0x00EA, showsQuarter: false), [125, 500, 1000])
    }

    private final class PollingMouse: DeviceProbeChannel {
        var code: UInt8
        init(code: UInt8) { self.code = code }
        func send(_ report: RazerReport) throws -> RazerReport {
            if report.commandId == 0x0E { code = report.arguments[1] }
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            reply.arguments[1] = code
            return reply
        }
        func sendWithRetry(_ report: RazerReport, attempts: Int) throws -> RazerReport { try send(report) }
    }

    /// The pair's first argument is the onboard slot, so it follows the one in use.
    func testPollingFollowsTheActiveSlotOnTheDongle() {
        XCTAssertEqual(RazerDevices.pollingInActiveSlot, [0x00EA])
        let read = RazerCommands.pollingRateRead(command: .basiliskV4HyperSpeed).report
        XCTAssertEqual(ActiveSlotChannel.pointed(read, at: 2).arguments[0], 2)
        let write = RazerCommands.setPollingRateV4HyperSpeed(500)
        XCTAssertEqual(Array(ActiveSlotChannel.pointed(write, at: 3).arguments[0...1]), [3, 0x02])
        // The other polling commands carry no slot.
        XCTAssertEqual(ActiveSlotChannel.pointed(RazerCommands.getPollingRate(), at: 2).arguments[0],
                       RazerCommands.getPollingRate().arguments[0])
        XCTAssertEqual(ActiveSlotChannel.pointed(RazerCommands.setPollingRate2(500, argument: 0x01), at: 2).arguments[0], 0x01)
    }

    func testOtherCommandsAreUnchanged() {
        XCTAssertEqual(RazerCommands.setPollingRateReports(1000, command: .classic).map(\.commandId), [0x05])
        XCTAssertEqual(RazerCommands.setPollingRateReports(1000, command: .rate2).map(\.commandId), [0x40, 0x40])
        XCTAssertEqual(RazerCommands.pollingRateRead(command: .rate2).report.commandId, 0xC0)
        XCTAssertEqual(RazerCommands.pollingRateRead(command: .classic).report.commandId, 0x85)
    }

    // MARK: - Lighting

    private let dongle = 0x00EA

    func testOnlyTheDongleReadsBrightnessElsewhere() throws {
        let split = try XCTUnwrap(RazerDevices.brightnessSplitRead(pid: dongle))
        XCTAssertEqual(split.led, Razer.zeroLed)
        XCTAssertEqual(split.readLed, 0x0A)
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: dongle), [Razer.zeroLed], "0x0A is read, never written")
        XCTAssertEqual(RazerDevices.brightnessReadLed(pid: dongle, for: Razer.logoLed), Razer.logoLed)
        for row in RazerDevices.known where row.pid != dongle {
            XCTAssertNil(RazerDevices.brightnessSplitRead(pid: row.pid), row.name)
        }
        XCTAssertNil(RazerDevices.brightnessSplitRead(pid: 0xFFFF))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00EB), "nobody has tried the cable")
    }

    /// Keeps a brightness and an effect per onboard slot. Takes both on ZERO_LED, answers a
    /// brightness read only on 0x0A, and names 0x0A in an effect read, as k4ton's reports show.
    private final class SplitReadMouse: TransactionChannel, RazerTransport {
        let productID = 0x00EA, productName = "Test", locationID = 0, isBluetooth = false
        var activeSlot: UInt8 = 1
        var brightness: [UInt8: UInt8] = [1: 77, 2: 140]
        /// Effect, then the rest of the arguments past the LED: static in Razer green.
        var effect: [UInt8: [UInt8]] = [1: [1, 0, 0, 1, 68, 214, 44], 2: [1, 0, 0, 1, 9, 8, 7]]
        var readLedAnswers = true
        /// Reads 0 on 0x0A until the first brightness write, or always, whatever the level.
        var readsZeroUntilWritten = false
        var alwaysReadsZero = false
        /// Refuses every brightness write from this one on.
        var refusesBrightnessWritesFrom = Int.max
        /// Takes the red and refuses every effect after it.
        var refusesEffectsAfterTheFirst = false
        private(set) var sent: [RazerReport] = []
        var brightnessWrites: [[UInt8]] {
            sent.filter { $0.commandClass == 0x0F && $0.commandId == 0x04 }.map { Array($0.arguments.prefix(3)) }
        }

        func send(_ report: RazerReport) throws -> RazerReport {
            sent.append(report)
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            let slot = report.arguments[0], led = report.arguments[1]
            switch (report.commandClass, report.commandId) {
            case (0x05, 0x84): reply.arguments[0] = activeSlot
            case (0x0F, 0x04):
                guard led == Razer.zeroLed else { throw HIDDevice.HIDError.commandFailed }
                guard brightnessWrites.count < refusesBrightnessWritesFrom else { throw HIDDevice.HIDError.commandFailed }
                readsZeroUntilWritten = false
                brightness[slot] = report.arguments[2]
            case (0x0F, 0x84):
                guard led == 0x0A, readLedAnswers else { throw HIDDevice.HIDError.commandFailed }
                reply.arguments[2] = readsZeroUntilWritten || alwaysReadsZero ? 0 : brightness[slot] ?? 0
            case (0x0F, 0x02):
                guard led == Razer.zeroLed else { throw HIDDevice.HIDError.commandFailed }
                let writes = sent.filter { $0.commandClass == 0x0F && $0.commandId == 0x02 }.count
                guard writes == 1 || !refusesEffectsAfterTheFirst else { throw HIDDevice.HIDError.commandFailed }
                effect[slot] = Array(report.arguments[2..<9])
            case (0x0F, 0x82):
                guard led == Razer.zeroLed || led == 0x0A else { throw HIDDevice.HIDError.commandFailed }
                reply.arguments[0] = 0
                reply.arguments[1] = 0x0A
                reply.arguments.replaceSubrange(2..<9, with: effect[slot] ?? [])
            default: break
            }
            return reply
        }
        func sendWithRetry(_ report: RazerReport) throws -> RazerReport { try send(report) }
        func sendWithRetry(_ report: RazerReport, attempts: Int) throws -> RazerReport { try send(report) }
        func send(_ report: RazerReport, transactionId: UInt8?) throws -> RazerReport { try send(report) }
        func sendWithRetry(_ report: RazerReport, attempts: Int, transactionId: UInt8?) throws -> RazerReport { try send(report) }
        func close() {}
    }

    private func runLighting(_ mouse: SplitReadMouse, wait: @escaping (Double) -> Void = { _ in }) -> DeviceReport.StepRecord<DeviceReport.LightingData> {
        let sweep = DeviceProbe.brightnessSweep(mouse)
        XCTAssertFalse(sweep.contains { (try? $0.result.get()) != nil }, "the sweep finds nothing")
        // The app's own setting, blue here: falling back to it would show.
        let app = RazerCommands.effect(.staticColor, color: RGB(r: 0, g: 0, b: 255), leds: RazerDevices.effectLeds(pid: dongle))
        return DeviceTestSteps.lighting(ActiveSlotChannel.wrapping(mouse), sweep: sweep,
                                        splitRead: RazerDevices.brightnessSplitRead(pid: dongle), restoreEffect: app,
                                        zoneGroups: DeviceProbe.zoneGroups(pid: dongle),
                                        confirmedLeds: RazerDevices.confirmedBrightnessLeds(pid: dongle),
                                        seconds: 2, wait: wait)
    }

    /// Dims, turns red and puts both back, on the slot in use and no other.
    func testTheDeviceTestDimsAndRestoresOnTheSlotInUse() throws {
        for slot: UInt8 in [1, 2] {
            let mouse = SplitReadMouse()
            mouse.activeSlot = slot
            let brightness = mouse.brightness, effect = mouse.effect
            var seen: [UInt8?] = []
            var record = runLighting(mouse) { _ in seen.append(mouse.brightness[slot]) }
            XCTAssertEqual(seen, [0, 255], "dark, then red at full brightness")
            let data = try XCTUnwrap(record.data)
            XCTAssertEqual(data.groups, ["ZERO": try XCTUnwrap(brightness[slot])], "a name the Worker takes")
            XCTAssertTrue(data.dimShown)
            XCTAssertTrue(data.redShown)
            XCTAssertNotEqual(data.redSkipped, true)
            XCTAssertEqual(data.restored, true)
            XCTAssertEqual(mouse.brightness, brightness)
            XCTAssertEqual(mouse.effect, effect, "its own effect, not the app's setting")
            XCTAssertTrue(mouse.brightnessWrites.allSatisfy { $0[0] == slot && $0[1] == Razer.zeroLed })
            DeviceTestSteps.answered(dimmed: true, turnedRed: true, &record)
            XCTAssertEqual(record.outcome, .passed)
        }
    }

    /// k4ton's 2026-11-24 report read 0 on 0x0A from a mouse thought to be lit. The test must
    /// not turn such a mouse's lights off, nor pass on a level it doesn't know.
    func testAZeroReadLeavesTheLightsOn() throws {
        let once = SplitReadMouse(), always = SplitReadMouse(), off = SplitReadMouse()
        once.readsZeroUntilWritten = true
        always.alwaysReadsZero = true
        off.brightness[1] = 0
        for mouse in [once, always, off] {
            let effect = mouse.effect
            var record = runLighting(mouse)
            XCTAssertEqual(mouse.brightness, [1: 255, 2: 140])
            XCTAssertEqual(mouse.effect, effect, "its own effect still goes back")
            let data = try XCTUnwrap(record.data)
            XCTAssertEqual(data.groups, ["ZERO": 0], "the report keeps what was read")
            XCTAssertFalse(data.restored)
            XCTAssertEqual(record.error, DeviceTestSteps.levelUnknownNote)
            DeviceTestSteps.answered(dimmed: true, turnedRed: true, &record)
            XCTAssertEqual(record.outcome, .failed)
        }
    }

    /// Says the lights were left on only when the mouse took that write.
    func testAZeroReadWithARefusedRestoreSaysNothingOfTheSort() throws {
        let mouse = SplitReadMouse()
        mouse.readsZeroUntilWritten = true
        mouse.refusesBrightnessWritesFrom = 3 // On, then dark. Nothing after that.
        let record = runLighting(mouse)
        XCTAssertEqual(record.data?.restored, false)
        XCTAssertNil(record.error)
    }

    func testTheNoteDoesNotHideAStuckColour() {
        let mouse = SplitReadMouse()
        mouse.readsZeroUntilWritten = true
        mouse.refusesEffectsAfterTheFirst = true
        let record = runLighting(mouse)
        XCTAssertEqual(mouse.brightness[1], 255)
        XCTAssertEqual(record.data?.restored, false)
        XCTAssertNil(record.error)
    }

    func testASilentReadLedMeansNoLights() {
        let mouse = SplitReadMouse()
        mouse.readLedAnswers = false
        XCTAssertEqual(runLighting(mouse).outcome, .notSupported)
        XCTAssertTrue(mouse.brightnessWrites.isEmpty)
    }

    /// The identify sweep never asks 0x0A, so on its own it finds no lighting id. k4ton's
    /// first dongle report (#55) failed identify this way while every other step passed.
    func testIdentifyAsksTheReadLed() throws {
        let mouse = SplitReadMouse()
        let (record, sweep) = DeviceTestSteps.identify(mouse, registry: RazerDevices.info(pid: dongle))
        XCTAssertEqual(record.outcome, .passed)
        let data = try XCTUnwrap(record.data)
        XCTAssertEqual(data.lightingId, 0x1F)
        let attempt = try XCTUnwrap(data.lightingAttempts.first { $0.id == 0x1F })
        XCTAssertTrue(attempt.answered)
        XCTAssertFalse(attempt.refused)
        XCTAssertEqual(attempt.groups, ["ZERO"])
        // The sweep handed to the lighting step is untouched: it asks 0x0A itself.
        XCTAssertFalse(try XCTUnwrap(sweep).contains { (try? $0.result.get()) != nil })

        mouse.readLedAnswers = false
        XCTAssertEqual(DeviceTestSteps.identify(mouse, registry: RazerDevices.info(pid: dongle)).record.outcome, .failed)
    }

    /// The Worker turns a report down for a lighting group it doesn't know.
    func testSplitReadGroupsAreNamesTheWorkerTakes() {
        let workerNames: Set = ["LOGO", "SCROLL", "ZERO", "BACKLIGHT", "UNDERGLOW", "RIGHT_SIDE", "LEFT_SIDE"]
        for row in RazerDevices.known {
            guard let split = RazerDevices.brightnessSplitRead(pid: row.pid) else { continue }
            XCTAssertTrue(workerNames.contains(DeviceProbe.groupName(led: split.led)), row.name)
        }
    }

    func testTheSliderWritesZeroOnTheSlotInUse() throws {
        let mouse = SplitReadMouse()
        mouse.activeSlot = 2
        try MouseController.writeBrightness(84, to: mouse)
        XCTAssertEqual(mouse.brightnessWrites, [[2, Razer.zeroLed, 84]])
        XCTAssertEqual(mouse.brightness, [1: 77, 2: 84])
    }

    /// Off with the display and back: the level comes from 0x0A and goes back to ZERO_LED.
    func testOffWithTheDisplayAndBack() throws {
        let suite = "BasiliskV4HyperSpeedTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        var lights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        let mouse = SplitReadMouse()
        mouse.activeSlot = 2
        lights.setWantsDark(true)
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .dimmed)
        XCTAssertEqual(mouse.brightness, [1: 77, 2: 0])
        XCTAssertEqual(lights.heldBrightness(led: RazerDevices.brightnessLed(pid: dongle), keys: ["A"]), 140,
                       "what the popover shows meanwhile")
        lights.setWantsDark(false)
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .restored)
        XCTAssertEqual(mouse.brightness, [1: 77, 2: 140])
    }
}
