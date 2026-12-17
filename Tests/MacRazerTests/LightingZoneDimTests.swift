// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The lighting test dims the underglow and side strips too, on a model whose effects go
/// there. Two 35K reports saw the red but not the dim: the underglow took the red and stayed lit.
final class LightingZoneDimTests: XCTestCase {
    private let underglow = DeviceProbe.effectZoneGroups(effectLeds: [Razer.underglowLed])

    /// LOGO answers the sweep; the underglow answers too, at `underglowAt` unless refused.
    private func mouse(underglowAt raw: UInt8?) -> FakeMouse {
        let mouse = FakeMouse()
        mouse.holds(RazerCommands.setBrightness(200, led: Razer.logoLed))
        if let raw { mouse.holds(RazerCommands.setBrightness(raw, led: Razer.underglowLed)) }
        let answers: Set<UInt8> = raw == nil ? [Razer.logoLed] : [Razer.logoLed, Razer.underglowLed]
        mouse.refuse = { $0.commandClass == 0x0F && ($0.commandId & 0x7F) == 0x04 && !answers.contains($0.arguments[1]) }
        return mouse
    }

    private func brightnessWrites(_ mouse: FakeMouse, led: UInt8) -> [UInt8] {
        mouse.sent.filter { $0.commandClass == 0x0F && $0.commandId == 0x04 && $0.arguments[1] == led }.map { $0.arguments[2] }
    }

    private func run(_ mouse: FakeMouse, zoneGroups: [(name: String, led: UInt8)], confirmedLeds: [UInt8] = [],
                     colourOnly: Bool = false)
        -> DeviceReport.StepRecord<DeviceReport.LightingData> {
        let app = RazerCommands.setStatic(led: Razer.logoLed, rgb: RGB(r: 0x44, g: 0xD6, b: 0x2C))
        return DeviceTestSteps.lighting(mouse, sweep: DeviceProbe.brightnessSweep(mouse), restoreEffect: [app],
                                        zoneGroups: zoneGroups, confirmedLeds: confirmedLeds, colourOnly: colourOnly, seconds: 0, wait: { _ in })
    }

    func testAnUnderglowThatAnswersIsDimmedAndPutBack() {
        let mouse = mouse(underglowAt: 180)
        let record = run(mouse, zoneGroups: underglow)
        XCTAssertEqual(record.data?.groups, ["LOGO": 200, "UNDERGLOW": 180])
        let writes = brightnessWrites(mouse, led: Razer.underglowLed)
        XCTAssertEqual(writes.first, 0, "dimmed with the rest")
        XCTAssertEqual(writes.last, 180, "and back to its own brightness")
        XCTAssertEqual(record.data?.restored, true)
    }

    func testAnUnderglowThatRefusesChangesNothing() {
        let mouse = mouse(underglowAt: nil)
        let record = run(mouse, zoneGroups: underglow)
        XCTAssertEqual(record.data?.groups, ["LOGO": 200], "as before")
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.underglowLed), [])
        XCTAssertEqual(record.data?.restored, true)
    }

    func testAZeroAnswerIsLeftAlone() {
        // The Lancehead's 0x0A echoes the read, which reads as zero: putting that back would
        // leave a lit underglow dark.
        let mouse = mouse(underglowAt: 0)
        let record = run(mouse, zoneGroups: underglow)
        XCTAssertNil(record.data?.groups["UNDERGLOW"])
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.underglowLed), [])
    }

    // MARK: Lights that start off

    /// The Basilisk Ultimate in a 0.13.0 report: everything reads 0. The side strip names its
    /// own effect, and 0x0A only echoes both reads.
    private func mouseAllOff(logoAt logo: UInt8 = 0) -> FakeMouse {
        let mouse = FakeMouse()
        let answers: Set<UInt8> = [Razer.logoLed, Razer.rightSideLed, Razer.underglowLed]
        mouse.holds(RazerCommands.setBrightness(logo, led: Razer.logoLed))
        mouse.holds(RazerCommands.setBrightness(0, led: Razer.rightSideLed))
        mouse.holds(RazerCommands.setBrightness(0, led: Razer.underglowLed))
        mouse.refuse = { $0.commandClass == 0x0F && ($0.commandId & 0x7F) == 0x04 && !answers.contains($0.arguments[1]) }
        for led in [Razer.logoLed, Razer.rightSideLed] {
            mouse.answers(RazerCommands.getEffect(led: led)) { args in
                args[0] = 0
                args[2] = 3 // spectrum
            }
        }
        mouse.answers(RazerCommands.getEffect(led: Razer.underglowLed)) { _ in }
        return mouse
    }

    private func runAll(_ mouse: FakeMouse, confirmedLeds: [UInt8] = [], waits: ((Double) -> Void)? = nil)
        -> DeviceReport.StepRecord<DeviceReport.LightingData> {
        let leds = [Razer.logoLed, Razer.rightSideLed, Razer.underglowLed]
        return DeviceTestSteps.lighting(
            mouse, sweep: DeviceProbe.brightnessSweep(mouse),
            restoreEffect: RazerCommands.effect(.staticColor, color: RGB(r: 0x44, g: 0xD6, b: 0x2C), leds: leds),
            red: RazerCommands.effect(.staticColor, color: RGB(r: 255, g: 0, b: 0), leds: leds),
            zoneGroups: DeviceProbe.effectZoneGroups(effectLeds: leds), confirmedLeds: confirmedLeds,
            seconds: 3, wait: waits ?? { _ in })
    }

    func testLightsThatAreOffComeOnBeforeTheDimAndEndOff() {
        let mouse = mouseAllOff()
        var waits: [Double] = []
        let record = runAll(mouse, waits: { waits.append($0) })
        XCTAssertEqual(waits, [3, 3, 3], "on, dark, red")
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.logoLed), [255, 0, 0, 255, 0], "on, dark, back, full for the red, back")
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.rightSideLed), [255, 0, 0, 255, 0], "the side strip with it")
        XCTAssertEqual(record.data?.groups, ["LOGO": 0, "RIGHT_SIDE": 0])
        XCTAssertEqual(record.data?.restored, true)
    }

    func testAnEchoedZeroIsNotALightThatIsOff() {
        let mouse = mouseAllOff()
        _ = runAll(mouse)
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.underglowLed), [], "it named no effect of its own")
        let confirmed = mouseAllOff()
        _ = runAll(confirmed, confirmedLeds: [Razer.underglowLed])
        XCTAssertEqual(brightnessWrites(confirmed, led: Razer.underglowLed), [255, 0, 0, 255, 0], "unless the row confirms it")
    }

    func testAnOffZoneIsLeftAloneWhileAnotherLightIsOn() {
        let mouse = mouseAllOff(logoAt: 200)
        var waits: [Double] = []
        let record = runAll(mouse, waits: { waits.append($0) })
        XCTAssertEqual(waits, [3, 3], "the logo can be seen to dim")
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.rightSideLed), [])
        XCTAssertEqual(record.data?.groups, ["LOGO": 200])
    }

    func testAnOffZoneThatStaysOnFailsTheRestore() {
        let mouse = mouseAllOff()
        mouse.clamp = { report in
            guard report.commandClass == 0x0F, report.commandId == 0x04, report.arguments[1] == Razer.rightSideLed else { return report }
            var kept = report
            kept.arguments[2] = 255
            return kept
        }
        XCTAssertEqual(runAll(mouse).data?.restored, false, "it was off, and the test left it on")
    }

    func testEachRedZoneIsReadBeforeItIsPutBack() throws {
        let mouse = mouseAllOff()
        let record = runAll(mouse)
        let effects = mouse.sent.filter { $0.commandClass == 0x0F && ($0.commandId & 0x7F) == 0x02 }
        let lastRed = try XCTUnwrap(effects.lastIndex { $0.commandId == 0x02 && $0.arguments[2] == 1 && $0.arguments[6] == 255 })
        let after = effects[(lastRed + 1)...].prefix(3)
        XCTAssertEqual(after.map(\.commandId), [0x82, 0x82, 0x82])
        XCTAssertEqual(after.map { $0.arguments[1] }, [Razer.logoLed, Razer.underglowLed, Razer.rightSideLed])
        XCTAssertEqual(record.data?.restored, true)
    }

    func testARefusedReadAfterTheRedChangesNothing() {
        let mouse = mouseAllOff(logoAt: 200)
        let refuse = mouse.refuse
        var red = false
        mouse.refuse = { report in
            if report.commandClass == 0x0F, report.commandId == 0x02 { red = true }
            return refuse(report) || (red && report.commandClass == 0x0F && report.commandId == 0x82)
        }
        let record = runAll(mouse)
        XCTAssertEqual(record.data?.redShown, true)
        XCTAssertEqual(record.data?.restored, true)
    }

    func testTheLongestRunFitsTheReport() {
        // Every group and zone answers and is off: the most commands the step can send.
        let mouse = FakeMouse()
        let leds: [UInt8] = [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.backlightLed,
                             Razer.underglowLed, Razer.rightSideLed, Razer.leftSideLed]
        for led in leds {
            mouse.holds(RazerCommands.setBrightness(0, led: led))
            mouse.answers(RazerCommands.getEffect(led: led)) { args in args[0] = 0; args[2] = 3 }
        }
        let sweep = DeviceProbe.brightnessSweep(mouse)
        let before = mouse.sent.count
        _ = DeviceTestSteps.lighting(mouse, sweep: sweep,
                                     restoreEffect: RazerCommands.effect(.spectrum, color: RGB(r: 0, g: 0, b: 0), leds: leds),
                                     red: RazerCommands.effect(.staticColor, color: RGB(r: 255, g: 0, b: 0), leds: leds),
                                     zoneGroups: DeviceProbe.effectZoneGroups(effectLeds: leds), seconds: 0, wait: { _ in })
        XCTAssertLessThan(mouse.sent.count - before, 150, "the Worker refuses a longer step")
    }

    /// 0x0A answers 180, but every write lands as 255: the restore never reads back 180.
    private func mouseWhoseUnderglowGoesTo255() -> FakeMouse {
        let mouse = mouse(underglowAt: 180)
        mouse.clamp = { report in
            guard report.commandClass == 0x0F, report.commandId == 0x04, report.arguments[1] == Razer.underglowLed else { return report }
            var kept = report
            kept.arguments[2] = 255
            return kept
        }
        return mouse
    }

    func testAZoneThatKeepsItsBrightnessCantFailTheStep() {
        let record = run(mouseWhoseUnderglowGoesTo255(), zoneGroups: underglow)
        XCTAssertEqual(record.data?.groups["UNDERGLOW"], 180)
        XCTAssertEqual(record.data?.restored, true, "as it would be without the zone")
        var answered = record
        DeviceTestSteps.answered(dimmed: true, turnedRed: true, &answered)
        XCTAssertEqual(answered.outcome, .passed)
    }

    func testAConfirmedZoneHasToComeBack() {
        // The Cobra HyperSpeed's row confirms its underglow.
        let confirmed = RazerDevices.confirmedBrightnessLeds(pid: 0x00DB)
        XCTAssertEqual(run(mouseWhoseUnderglowGoesTo255(), zoneGroups: underglow, confirmedLeds: confirmed).data?.restored, false)
        XCTAssertEqual(run(mouse(underglowAt: 180), zoneGroups: underglow, confirmedLeds: confirmed).data?.restored, true)
    }

    func testAnAnswerForAnotherZoneIsNotThisOnes() {
        let mouse = mouse(underglowAt: nil)
        mouse.answers(RazerCommands.getBrightness(led: Razer.rightSideLed)) { args in
            args[1] = Razer.logoLed
            args[2] = 200
        }
        let record = run(mouse, zoneGroups: DeviceProbe.effectZoneGroups(effectLeds: [Razer.rightSideLed]))
        XCTAssertNil(record.data?.groups["RIGHT_SIDE"])
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.rightSideLed), [])
    }

    func testTheSideStripsDimToo() {
        let mouse = mouse(underglowAt: nil)
        mouse.holds(RazerCommands.setBrightness(90, led: Razer.rightSideLed))
        mouse.holds(RazerCommands.setBrightness(120, led: Razer.leftSideLed))
        let sides: Set<UInt8> = [Razer.logoLed, Razer.rightSideLed, Razer.leftSideLed]
        mouse.refuse = { $0.commandClass == 0x0F && ($0.commandId & 0x7F) == 0x04 && !sides.contains($0.arguments[1]) }
        let record = run(mouse, zoneGroups: DeviceProbe.effectZoneGroups(effectLeds: RazerDevices.effectLeds(pid: 0x0060)))
        XCTAssertEqual(record.data?.groups, ["LOGO": 200, "RIGHT_SIDE": 90, "LEFT_SIDE": 120])
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.rightSideLed).first, 0)
        XCTAssertEqual(brightnessWrites(mouse, led: Razer.leftSideLed).last, 120)
    }

    func testAColourOnlyLightIsNotAskedForBrightness() {
        let mouse = FakeMouse()
        mouse.refuse = { $0.commandClass == 0x0F && ($0.commandId & 0x7F) == 0x04 }
        let record = run(mouse, zoneGroups: underglow, colourOnly: true)
        XCTAssertEqual(record.data?.redShown, true)
        XCTAssertFalse(record.data?.dimShown ?? true)
        let asked = mouse.sent.filter { $0.commandClass == 0x0F && $0.commandId == 0x84 }.map { $0.arguments[1] }
        XCTAssertFalse(asked.contains(Razer.underglowLed), "the red check runs alone, as before")
    }

    func testWhichZonesAModelAdds() {
        XCTAssertTrue(DeviceProbe.effectZoneGroups(effectLeds: RazerDevices.effectLeds(pid: 0x9999)).isEmpty,
                      "a model not on record gets no extra reads")
        XCTAssertEqual(DeviceProbe.effectZoneGroups(effectLeds: RazerDevices.effectLeds(pid: 0x00CC)).map(\.name),
                       ["UNDERGLOW"], "Basilisk V3 Pro 35K")
        XCTAssertEqual(DeviceProbe.effectZoneGroups(effectLeds: RazerDevices.effectLeds(pid: 0x0060)).map(\.name),
                       ["RIGHT_SIDE", "LEFT_SIDE"], "Lancehead Tournament Edition")
    }

    func testTheNamesAreTheWorkers() {
        // SorcRR/macrazer-worker's LED_GROUPS: a name it doesn't have gets the report refused.
        XCTAssertEqual((DeviceProbe.ledGroups + DeviceProbe.effectZoneGroups).map(\.name),
                       ["LOGO", "SCROLL", "ZERO", "BACKLIGHT", "UNDERGLOW", "RIGHT_SIDE", "LEFT_SIDE"])
    }
}
