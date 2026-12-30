// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The Bluetooth test's DPI and lighting checks, on a mouse that keeps state like a real one.
final class BluetoothChecksTests: XCTestCase {
    /// A mouse over Razer's Bluetooth service. Reads answer from its state, writes change it.
    /// The stage table comes back without its last reserved byte, as the real ones do.
    private final class Mouse: BluetoothWriteChannel {
        var stages: [UInt8]?
        var brightness: [UInt8: UInt8] = [:]
        var effects: [UInt8: [UInt8]] = [:]
        var refuseWrites = false
        var sendsWholeTable = false
        private(set) var writes: [[UInt8]] = []
        var wroteColour: Bool {
            writes.contains(BLEProtocol.Key.staticColor.bytes) || writes.contains(BLEProtocol.Key.effectSet(led: 0x00).bytes)
        }

        func read(_ key: BLEProtocol.Key) throws -> Data {
            let b = key.bytes
            switch (b[0], b[1]) {
            case (0x0B, 0x84):
                guard let stages else { throw HIDDevice.HIDError.notSupported }
                return Data(sendsWholeTable ? stages : stages.dropLast())
            case (0x10, 0x85):
                guard let value = brightness[b[3]] else { throw HIDDevice.HIDError.commandFailed }
                return Data([value])
            case (0x10, 0x83):
                guard let effect = effects[b[3]] else { throw HIDDevice.HIDError.commandFailed }
                return Data(effect)
            default:
                throw HIDDevice.HIDError.notSupported
            }
        }

        func write(_ key: BLEProtocol.Key, payload: [UInt8]) throws {
            XCTAssertTrue(DeviceTestSteps.bluetoothWriteKeys.contains(key), "wrote \(key.bytes)")
            writes.append(key.bytes)
            if refuseWrites { throw HIDDevice.HIDError.commandFailed }
            switch key {
            case .dpiStagesSet: stages = payload
            case .staticColor:
                for led in effects.keys { effects[led] = [0x01, 0, 0, 0x01, payload[5], payload[6], payload[7], 0, 0, 0] }
            case .effectSet(led: 0x00):
                for led in effects.keys { effects[led] = payload }
            default: brightness[key.bytes[3]] = payload[0]
            }
        }
    }

    /// A Cobra HyperSpeed over Bluetooth, from its device test report: five stages from 400,
    /// the first selected, a logo and underglow at 84, Razer green.
    private func cobra() -> Mouse {
        let mouse = Mouse()
        mouse.stages = BLEProtocol.DPIStageTable(active: 0, values: [400, 800, 1600, 3200, 6400]).encoded()
        mouse.brightness = [0x04: 84, 0x0A: 84]
        let green: [UInt8] = [0x01, 0, 0, 0x01, 0x44, 0xD6, 0x2C, 0, 0, 0]
        mouse.effects = [0x00: green, 0x04: green, 0x0A: green]
        return mouse
    }

    func testEveryWriteKeyIsASetTheAppMakes() {
        for key in DeviceTestSteps.bluetoothWriteKeys {
            XCTAssertEqual(key.bytes[1] & 0x80, 0, "\(key.bytes) is a get")
        }
        XCTAssertEqual(DeviceTestSteps.bluetoothWriteKeys.map(\.bytes), [
            [0x0B, 0x04, 0x01, 0x00], [0x10, 0x05, 0x01, 0x01], [0x10, 0x05, 0x01, 0x04],
            [0x10, 0x05, 0x01, 0x0A], [0x10, 0x04, 0x00, 0x00],
            [0x10, 0x03, 0x01, 0x00],
        ])
    }

    /// The probe's guard: nothing outside the list reaches a mouse.
    func testOnlyTheListedKeysMayBeWritten() {
        for key in DeviceTestSteps.bluetoothWriteKeys { XCTAssertTrue(DeviceTestSteps.mayWrite(key)) }
        XCTAssertFalse(DeviceTestSteps.mayWrite(.powerTimeoutSet))
        XCTAssertFalse(DeviceTestSteps.mayWrite(.dpiButtonSet))
        XCTAssertFalse(DeviceTestSteps.mayWrite(.deviceModeSet))
        XCTAssertFalse(DeviceTestSteps.mayWrite(.brightnessSet(led: 0x05)), "not a light the app sets")
    }

    // MARK: DPI

    func testDPISelectsTheNextStageAndPutsTheFirstBack() {
        let mouse = cobra()
        let before = mouse.stages
        let record = DeviceTestSteps.bluetoothDPI(mouse)
        XCTAssertEqual(record.outcome, .passed, record.error ?? "")
        XCTAssertEqual(record.data?.original, 400)
        XCTAssertEqual(record.data?.test, 800)
        XCTAssertEqual(record.data?.readBack, 800)
        XCTAssertEqual(record.data?.stages, [400, 800, 1600, 3200, 6400])
        XCTAssertEqual(record.data?.firstStageNumber, 1)
        XCTAssertEqual(record.data?.activeStageByte, 1)
        XCTAssertEqual(record.data?.restored, true)
        XCTAssertEqual(mouse.stages, before, "the same stages, the first selected again")
        XCTAssertEqual(mouse.writes.count, 2)
    }

    /// A Y unlike X and the mouse's own numbering go back as they came.
    func testDPIKeepsASeparateYAndItsNumbering() {
        let mouse = cobra()
        mouse.stages = [0x03, 0x02, 0x03, 0x90, 0x01, 0x20, 0x03, 0, 0, 0x05, 0x20, 0x03, 0x40, 0x06, 0, 0]
        let before = mouse.stages
        let record = DeviceTestSteps.bluetoothDPI(mouse)
        XCTAssertEqual(record.outcome, .passed)
        XCTAssertEqual(record.data?.test, 800)
        XCTAssertEqual(mouse.writes.count, 2)
        XCTAssertEqual(mouse.stages, before)
    }

    /// A table the app's encoding would change (here one with more after its stages) is never written.
    func testDPILeavesATableItCantWriteBackAlone() {
        let mouse = cobra()
        mouse.stages? += [0x01, 0x02]
        let record = DeviceTestSteps.bluetoothDPI(mouse)
        XCTAssertEqual(record.outcome, .skipped)
        XCTAssertEqual(mouse.writes, [])
        XCTAssertNotNil(record.data?.stages, "what it read is still reported")
    }

    /// Trailing bytes go back as they came. Without the last of them, nothing is written.
    func testDPIKeepsTrailingBytesOrLeavesTheTableAlone() {
        let mouse = cobra()
        mouse.stages = [0x01, 0x02, 0x01, 0x90, 0x01, 0x90, 0x01, 0x90, 0x01, 0x02, 0x20, 0x03, 0x20, 0x03, 0x20, 0x03]
        let before = mouse.stages
        XCTAssertEqual(DeviceTestSteps.bluetoothDPI(mouse).outcome, .skipped, "the last byte didn't come")
        XCTAssertEqual(mouse.writes, [])
        mouse.sendsWholeTable = true
        XCTAssertEqual(DeviceTestSteps.bluetoothDPI(mouse).outcome, .passed)
        XCTAssertEqual(mouse.writes.count, 2)
        XCTAssertEqual(mouse.stages, before)
    }

    func testDPIWithOneStageHasNothingToSelect() {
        let mouse = cobra()
        mouse.stages = BLEProtocol.DPIStageTable(active: 0, values: [800]).encoded()
        XCTAssertEqual(DeviceTestSteps.bluetoothDPI(mouse).outcome, .skipped)
        XCTAssertEqual(mouse.writes, [])
    }

    func testDPIThatDoesntTakeFailsAndStillTriesToPutItBack() {
        let mouse = cobra()
        mouse.refuseWrites = true
        let record = DeviceTestSteps.bluetoothDPI(mouse)
        XCTAssertEqual(record.outcome, .failed)
        XCTAssertEqual(mouse.writes.count, 2, "the test stage, then the original")
    }

    /// A mouse that refuses the stage read has no stages over Bluetooth: not supported, not broken.
    func testDPIWithNoStageTableIsNotSupported() {
        let mouse = cobra()
        mouse.stages = nil
        XCTAssertEqual(DeviceTestSteps.bluetoothDPI(mouse).outcome, .notSupported)
        XCTAssertEqual(mouse.writes, [])
    }

    /// A stage table the read-only test got no answer for isn't asked for again.
    func testDPIWhoseStagesWentUnansweredIsNotSupported() {
        let mouse = cobra()
        let record = DeviceTestSteps.bluetoothDPI(mouse, stagesAnswered: false)
        XCTAssertEqual(record.outcome, .notSupported)
        XCTAssertEqual(mouse.writes, [])
    }

    func testStagesAnswered() {
        let answered = DeviceReport.CapabilityRead(name: "dpiStages", commandClass: 0x0B, commandId: 0x84, answer: .answered)
        var silent = answered
        silent.answer = .noAnswer
        XCTAssertTrue(DeviceTestSteps.stagesAnswered(report(reads: [answered])))
        XCTAssertFalse(DeviceTestSteps.stagesAnswered(report(reads: [silent])))
        XCTAssertTrue(DeviceTestSteps.stagesAnswered(report(reads: [])))
    }

    /// A stage read that times out says nothing about the mouse, so it fails.
    func testDPIWhoseStageReadTimesOutFails() {
        final class Silent: BluetoothWriteChannel {
            func read(_ key: BLEProtocol.Key) throws -> Data { throw HIDDevice.HIDError.timeout }
            func write(_ key: BLEProtocol.Key, payload: [UInt8]) throws { XCTFail("wrote") }
        }
        XCTAssertEqual(DeviceTestSteps.bluetoothDPI(Silent()).outcome, .failed)
    }

    /// Checks cut short by the mouse leaving Bluetooth never reach the report.
    func testChecksResult() {
        let dpi = DeviceReport.StepRecord<DeviceReport.DPIData>(outcome: .failed)
        let lighting = DeviceReport.StepRecord<DeviceReport.LightingData>(outcome: .skipped)
        XCTAssertEqual(DeviceTestSteps.checksResult((dpi, lighting), error: nil, dropped: false), .ran(dpi: dpi, lighting: lighting))
        XCTAssertEqual(DeviceTestSteps.checksResult((dpi, lighting), error: nil, dropped: true), .dropped)
        XCTAssertEqual(DeviceTestSteps.checksResult(nil, error: "Bluetooth is off.", dropped: false), .unreached("Bluetooth is off."))
        XCTAssertEqual(DeviceTestSteps.checksResult(nil, error: nil, dropped: false),
                       .unreached("MacRazer couldn't reach the mouse over Bluetooth."))
    }

    // MARK: Lighting

    func testLightingDimsThenRedThenPutsTheColourBack() {
        let mouse = cobra()
        var waits = 0
        var record = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 3) { _ in waits += 1 }
        XCTAssertEqual(waits, 2)
        XCTAssertEqual(record.data?.groups, ["LOGO": 84, "UNDERGLOW": 84])
        XCTAssertTrue(mouse.writes.contains(BLEProtocol.Key.brightnessSet(led: 0x0A).bytes), "the underglow dims too")
        XCTAssertEqual(mouse.brightness[0x0A], 84)
        XCTAssertEqual(record.data?.dimShown, true)
        XCTAssertEqual(record.data?.redShown, true)
        XCTAssertNil(record.data?.redSkipped)
        XCTAssertEqual(record.data?.restored, true)
        XCTAssertEqual(mouse.brightness[0x04], 84)
        XCTAssertEqual(mouse.effects[0x04], [0x01, 0, 0, 0x01, 0x44, 0xD6, 0x2C, 0, 0, 0], "Razer green again")
        XCTAssertEqual(record.outcome, .skipped, "until the person answers")
        DeviceTestSteps.answered(dimmed: true, turnedRed: true, &record)
        XCTAssertEqual(record.outcome, .passed)
    }

    /// The test turns a mouse red with the command the app uses on it.
    func testRedGoesOutWithTheAppsOwnCommand() {
        let painted = BLEProtocol.Key.staticColor.bytes, stored = BLEProtocol.Key.effectSet(led: 0x00).bytes
        for (pid, used, other) in [(0x00DC, stored, painted), (0x00AF, stored, painted), (0x008E, painted, stored)] {
            let mouse = cobra()
            let record = DeviceTestSteps.bluetoothLighting(mouse, pid: pid, seconds: 0) { _ in }
            XCTAssertEqual(record.data?.redShown, true)
            XCTAssertEqual(record.data?.restored, true)
            XCTAssertEqual(mouse.writes.filter { $0 == used }.count, 2, "red, then the colour it had")
            XCTAssertFalse(mouse.writes.contains(other))
        }
    }

    /// The V3 Pro 35K reads `03 …`: no write puts that back, so it never turns red.
    func testLightingSkipsRedOnAnEffectItCantPutBack() {
        let mouse = cobra()
        let spectrum: [UInt8] = [0x03, 0, 0, 0, 0x0C, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
        mouse.effects = [0x00: spectrum, 0x01: spectrum, 0x04: spectrum]
        var record = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0) { _ in }
        XCTAssertEqual(record.data?.dimShown, true)
        XCTAssertEqual(record.data?.redShown, false)
        XCTAssertEqual(record.data?.redSkipped, true)
        XCTAssertFalse(mouse.wroteColour)
        XCTAssertEqual(mouse.effects[0x04], spectrum)
        DeviceTestSteps.answered(dimmed: true, turnedRed: nil, &record)
        XCTAssertEqual(record.outcome, .passed, "the dim is all that was shown")
    }

    /// The Naga Pro answers for zone 0x0A with no bytes: there's no such light to leave red.
    func testLightingPassesOverAZoneThatAnswersEmpty() {
        let mouse = cobra()
        mouse.effects[0x0A] = []
        mouse.brightness[0x0A] = nil
        let record = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0) { _ in }
        XCTAssertNil(record.data?.redSkipped)
        XCTAssertEqual(record.data?.redShown, true)
    }

    /// Zones in different colours: one static colour write can't put both back.
    func testLightingSkipsRedWhenZonesDiffer() {
        let mouse = cobra()
        mouse.effects[0x0A] = [0x01, 0, 0, 0x01, 0xFF, 0xFF, 0xFF, 0, 0, 0]
        let record = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0) { _ in }
        XCTAssertEqual(record.data?.redSkipped, true)
        XCTAssertFalse(mouse.wroteColour)
    }

    /// A red reply lost after the mouse took it: the colour still goes back.
    func testLightingPutsTheColourBackWhenTheRedWriteSaysNothing() {
        final class LosesRedReply: BluetoothWriteChannel {
            let mouse: BluetoothWriteChannel
            init(_ mouse: BluetoothWriteChannel) { self.mouse = mouse }
            func read(_ key: BLEProtocol.Key) throws -> Data { try mouse.read(key) }
            func write(_ key: BLEProtocol.Key, payload: [UInt8]) throws {
                try mouse.write(key, payload: payload)
                if key == .effectSet(led: 0x00), payload[4] == 255, payload[5] == 0 { throw HIDDevice.HIDError.timeout }
            }
        }
        let mouse = cobra()
        let record = DeviceTestSteps.bluetoothLighting(LosesRedReply(mouse), pid: 0x00DC, seconds: 0) { _ in }
        XCTAssertEqual(record.data?.redShown, false)
        XCTAssertEqual(record.data?.restored, true)
        XCTAssertEqual(mouse.effects[0x04], [0x01, 0, 0, 0x01, 0x44, 0xD6, 0x2C, 0, 0, 0])
    }

    /// The mouse stores the red and leaves Bluetooth. The next run puts the first colour back.
    func testAColourLostToADroppedRunGoesBackOnTheNext() {
        final class LeavesOnRed: BluetoothWriteChannel {
            let mouse: BluetoothWriteChannel
            var gone = false
            init(_ mouse: BluetoothWriteChannel) { self.mouse = mouse }
            func read(_ key: BLEProtocol.Key) throws -> Data {
                if gone { throw HIDDevice.HIDError.timeout }
                return try mouse.read(key)
            }
            func write(_ key: BLEProtocol.Key, payload: [UInt8]) throws {
                if gone { throw HIDDevice.HIDError.timeout }
                try mouse.write(key, payload: payload)
                if key == .effectSet(led: 0x00) { gone = true }
            }
        }
        let mouse = cobra()
        let green = mouse.effects[0x04]
        var restore = DeviceTestSteps.ColourRestore.notTried
        _ = DeviceTestSteps.bluetoothLighting(LeavesOnRed(mouse), pid: 0x00DC, seconds: 0, wait: { _ in },
                                              colourRestore: { restore = $0 })
        XCTAssertEqual(restore, .owed(RGB(r: 0x44, g: 0xD6, b: 0x2C)))
        XCTAssertNotEqual(mouse.effects[0x04], green, "left red")
        let again = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0, wait: { _ in }, owedColour: restore.stillOwed(nil),
                                                      colourRestore: { restore = $0 })
        XCTAssertEqual(again.data?.restored, true)
        XCTAssertEqual(mouse.effects[0x04], green)
        XCTAssertEqual(restore, .back)
    }

    /// The colour stays owed through runs that never tried red, and any run can come to owe one.
    func testAColourIsOwedUntilItIsSeenBack() {
        let green = RGB(r: 0x44, g: 0xD6, b: 0x2C), other = RGB(r: 1, g: 2, b: 3)
        XCTAssertEqual(DeviceTestSteps.ColourRestore.notTried.stillOwed(green), green)
        XCTAssertNil(DeviceTestSteps.ColourRestore.back.stillOwed(green))
        XCTAssertEqual(DeviceTestSteps.ColourRestore.owed(other).stillOwed(nil), other)

        let mouse = cobra()
        mouse.effects[0x04] = nil
        var restore = DeviceTestSteps.ColourRestore.notTried
        let record = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0, wait: { _ in },
                                                       colourRestore: { restore = $0 })
        XCTAssertEqual(record.data?.redSkipped, true)
        XCTAssertEqual(restore, .notTried)
    }

    /// A colour picked since the dropped run stays, whatever that run still owed.
    func testAnOwedColourOnlyReplacesTheTestsRed() {
        let mouse = cobra()
        let green = mouse.effects[0x04]
        _ = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0, wait: { _ in },
                                              owedColour: RGB(r: 1, g: 2, b: 3))
        XCTAssertEqual(mouse.effects[0x04], green)
    }

    /// A lit light that won't say its effect could be left red, so red isn't tried.
    func testLightingSkipsRedWhenALitLightHidesItsEffect() {
        let mouse = cobra()
        mouse.effects[0x04] = nil
        let record = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0) { _ in }
        XCTAssertEqual(record.data?.redSkipped, true)
        XCTAssertFalse(mouse.wroteColour)
    }

    func testLightingWithNoLitLightWritesNothing() {
        let mouse = cobra()
        mouse.brightness = [0x04: 0, 0x05: 84, 0x0A: 0]
        let record = DeviceTestSteps.bluetoothLighting(mouse, pid: 0x00DC, seconds: 0) { _ in }
        XCTAssertEqual(record.outcome, .skipped)
        XCTAssertNil(record.data)
        XCTAssertEqual(mouse.writes, [], "0x05 isn't a light the app sets over Bluetooth")
    }

    func testStaticColourIsReadOnlyFromThatLayout() {
        XCTAssertEqual(DeviceTestSteps.staticColour(fromEffect: [0x01, 0, 0, 0x01, 0x44, 0xD6, 0x2C, 0, 0, 0]),
                       RGB(r: 0x44, g: 0xD6, b: 0x2C))
        XCTAssertNil(DeviceTestSteps.staticColour(fromEffect: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), "the V3 X's zeros")
        XCTAssertNil(DeviceTestSteps.staticColour(fromEffect: [0x01, 0, 0, 0x02, 1, 2, 3, 4, 5, 6]), "two colours")
        XCTAssertNil(DeviceTestSteps.staticColour(fromEffect: [0x01, 0, 0, 0x01, 1, 2]))
    }

    // MARK: Offer

    private func report(identify: DeviceReport.Outcome = .passed, reads: [DeviceReport.CapabilityRead]) -> DeviceReport {
        var report = DeviceTestModel.emptyReport(pid: 0x00AF, name: "Cobra Pro", interfaces: [], control: nil,
                                                 identify: .init(outcome: identify))
        report.device.connection = .bluetooth
        report.capabilities = .init(reads: reads)
        return report
    }

    func testTheChecksAreOfferedWhenSomethingCanChange() {
        let stages = DeviceReport.CapabilityRead(name: "dpiStages", commandClass: 0x0B, commandId: 0x84, answer: .answered)
        let logo = DeviceReport.CapabilityRead(name: "brightness", commandClass: 0x10, commandId: 0x85, led: 0x04,
                                               answer: .answered, response: [84])
        var dark = logo
        dark.response = [0]
        var underglow = logo
        underglow.led = 0x0A
        var backlight = logo
        backlight.led = 0x05
        XCTAssertTrue(DeviceTestSteps.offersBluetoothChecks(report(reads: [stages])))
        XCTAssertTrue(DeviceTestSteps.offersBluetoothChecks(report(reads: [logo])))
        XCTAssertFalse(DeviceTestSteps.offersBluetoothChecks(report(reads: [dark])), "nothing lit")
        XCTAssertTrue(DeviceTestSteps.offersBluetoothChecks(report(reads: [underglow])))
        XCTAssertFalse(DeviceTestSteps.offersBluetoothChecks(report(reads: [backlight])), "not a light the app sets")
        XCTAssertFalse(DeviceTestSteps.offersBluetoothChecks(report(identify: .notSupported, reads: [stages])))
        var cable = report(reads: [stages])
        cable.device.connection = .cable
        XCTAssertFalse(DeviceTestSteps.offersBluetoothChecks(cable))
    }

    // MARK: Finding the test

    func testThePopoverStartsTheBluetoothTestOnlyFromTheStart() {
        XCTAssertTrue(DeviceTestModel.startsBluetoothDirectly(stage: .intro, running: false))
        XCTAssertFalse(DeviceTestModel.startsBluetoothDirectly(stage: .intro, running: true), "an earlier run is finishing")
        XCTAssertFalse(DeviceTestModel.startsBluetoothDirectly(stage: .dpi, running: false), "mid-test")
    }

    /// The mouse on Bluetooth with its dongle still in: the Bluetooth test reads over
    /// CoreBluetooth, so it leads with no unplug step.
    func testBluetoothMouseWithItsDonglePluggedIn() {
        XCTAssertEqual(DeviceTestModel.bluetoothOffer(bluetoothMouse: "Cobra Pro", usbPlugged: true, usbAnswering: false, blocker: nil),
                       .main(name: "Cobra Pro", usbPlugged: true))
        XCTAssertEqual(DeviceTestModel.bluetoothOffer(bluetoothMouse: "Cobra Pro", usbPlugged: true, usbAnswering: false,
                                                      blocker: .bluetoothOnly("Cobra Pro")),
                       .main(name: "Cobra Pro", usbPlugged: true), "after Start found it on Bluetooth")
    }

    func testBluetoothMouseAlone() {
        XCTAssertEqual(DeviceTestModel.bluetoothOffer(bluetoothMouse: "Cobra Pro", usbPlugged: false, usbAnswering: false, blocker: nil),
                       .main(name: "Cobra Pro", usbPlugged: false))
    }

    func testDongleOnly() {
        XCTAssertEqual(DeviceTestModel.bluetoothOffer(bluetoothMouse: nil, usbPlugged: true, usbAnswering: true, blocker: nil), .none)
        XCTAssertEqual(DeviceTestModel.bluetoothOffer(bluetoothMouse: nil, usbPlugged: true, usbAnswering: false, blocker: nil), .none)
    }

    /// Another mouse answers over USB: the full test stays first, the Bluetooth one beside it.
    func testABluetoothMouseBesideAnotherInUse() {
        XCTAssertEqual(DeviceTestModel.bluetoothOffer(bluetoothMouse: "BSK V3 X HS", usbPlugged: true, usbAnswering: true, blocker: nil),
                       .alongside)
        XCTAssertEqual(DeviceTestModel.bluetoothOffer(bluetoothMouse: "BSK V3 X HS", usbPlugged: true, usbAnswering: false,
                                                      blocker: .heldByAnotherApp), .none)
    }

    /// The popover's notice names the mouse MacRazer can't control: that one is tested, even
    /// with a controllable one on Bluetooth too.
    func testThePopoverTestsTheMouseItsNoticeNames() {
        let cobraHS = HIDDevice.BluetoothMouse(name: "Cobra HS", controllablePID: 0x00DC)
        let cobraPro = HIDDevice.BluetoothMouse(name: "Cobra Pro", controllablePID: nil)
        XCTAssertEqual(HIDDevice.pick([cobraHS, cobraPro], preferring: "Cobra Pro"), cobraPro)
        XCTAssertEqual(HIDDevice.pick([cobraPro, cobraHS], preferring: nil), cobraHS, "else the controllable one")
        XCTAssertEqual(HIDDevice.pick([cobraPro], preferring: "Gone"), cobraPro, "a name no longer listed")
        XCTAssertNil(HIDDevice.pick([], preferring: "Cobra Pro"))
    }

    private func checked(dpiRestored: Bool, lightsRestored: Bool) -> DeviceReport {
        var report = DeviceTestSteps.bluetoothReport(
            name: "Cobra HS", hid: .init(vendorID: 0x068E, productID: 0x00DC, interfaces: []), probe: .init(), capabilities: nil)
        report.dpi = .init(outcome: .passed, data: .init(original: 800, test: 1600, readBack: 1600, restored: dpiRestored))
        report.lighting = .init(outcome: .skipped, data: .init(groups: ["LOGO": 4], dimShown: true, redShown: true,
                                                              restored: lightsRestored))
        return report
    }

    /// The checks put back what they find, so after a failed restore a second run would keep
    /// the test's own DPI or colour.
    func testTheChecksRepeatOnlyOnceEverythingIsBack() {
        XCTAssertTrue(DeviceTestModel.canRepeatBluetoothChecks(checked(dpiRestored: true, lightsRestored: true)))
        XCTAssertFalse(DeviceTestModel.canRepeatBluetoothChecks(checked(dpiRestored: false, lightsRestored: true)))
        XCTAssertFalse(DeviceTestModel.canRepeatBluetoothChecks(checked(dpiRestored: true, lightsRestored: false)))
        var oneStage = checked(dpiRestored: false, lightsRestored: true)
        oneStage.dpi = .init(outcome: .skipped, data: .init(original: 800))
        XCTAssertTrue(DeviceTestModel.canRepeatBluetoothChecks(oneStage), "one DPI stage: nothing was written")
    }

    /// A repeat that can't reach the mouse must not leave questions without answers behind.
    func testARepeatStartsWithoutTheEarlierResults() {
        let cleared = DeviceTestModel.withoutBluetoothChecks(checked(dpiRestored: true, lightsRestored: true))
        XCTAssertEqual(cleared.dpi, .init())
        XCTAssertEqual(cleared.lighting, .init())
        XCTAssertEqual(cleared.verdict, cleared.currentVerdict())
        XCTAssertEqual(cleared.device.name, "Cobra HS")
    }
}
