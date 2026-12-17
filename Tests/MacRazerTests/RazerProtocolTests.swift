// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

final class RazerReportTests: XCTestCase {
    func testSerializedIs90BytesWithValidCRC() {
        var r = RazerReport(commandClass: 0x04, commandId: 0x05, dataSize: 0x07)
        r.transactionId = 0x1f
        r.arguments[0] = 0x01
        r.arguments[1] = 0x06
        let b = r.serialized()
        XCTAssertEqual(b.count, RazerReport.wireSize)
        XCTAssertEqual(b[88], RazerReport.crc(of: b))
        XCTAssertEqual(b[89], 0x00)
    }

    func testParseRoundTripsSerializedFields() {
        var r = RazerReport(commandClass: 0x07, commandId: 0x80, dataSize: 0x02)
        r.transactionId = 0x1f
        r.status = 0x02
        r.remainingPackets = 0x0102
        r.arguments[1] = 0xD9
        let parsed = RazerReport.parse(r.serialized())
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.status, 0x02)
        XCTAssertEqual(parsed?.transactionId, 0x1f)
        XCTAssertEqual(parsed?.remainingPackets, 0x0102)
        XCTAssertEqual(parsed?.commandClass, 0x07)
        XCTAssertEqual(parsed?.commandId, 0x80)
        XCTAssertEqual(parsed?.dataSize, 0x02)
        XCTAssertEqual(parsed?.arguments[1], 0xD9)
    }

    func testParseRejectsShortBuffer() {
        XCTAssertNil(RazerReport.parse([UInt8](repeating: 0, count: 89)))
        XCTAssertNil(RazerReport.parse([]))
    }

    func testCRCIsXorOfBytes2Through87() {
        var b = [UInt8](repeating: 0, count: 90)
        b[2] = 0xF0
        b[87] = 0x0F
        b[0] = 0xAA // outside CRC range
        b[88] = 0xAA // outside CRC range
        XCTAssertEqual(RazerReport.crc(of: b), 0xFF)
    }
}

final class RazerCommandsTests: XCTestCase {
    func testBatteryPercentScaling() {
        XCTAssertEqual(RazerCommands.batteryPercent(fromRaw: 0), 0)
        XCTAssertEqual(RazerCommands.batteryPercent(fromRaw: 255), 100)
        XCTAssertEqual(RazerCommands.batteryPercent(fromRaw: 217), 85) // observed on hardware
        XCTAssertEqual(RazerCommands.batteryPercent(fromRaw: 128), 50)
    }

    func testDPIEncodeParseRoundTrip() {
        // The response layout mirrors the set layout, so parseDPI(setDPI(...)) round-trips.
        let report = RazerCommands.setDPI(x: 1600, y: 3200)
        let dpi = RazerCommands.parseDPI(report)
        XCTAssertEqual(dpi.x, 1600)
        XCTAssertEqual(dpi.y, 3200)
        // Pin the absolute wire layout too (razer_chroma_misc_set_dpi_xy: VARSTORE,
        // x_hi, x_lo, y_hi, y_lo) — a matched offset error in both encoder and parser
        // would round-trip fine while sending the device garbage.
        XCTAssertEqual(report.commandClass, 0x04)
        XCTAssertEqual(report.commandId, 0x05)
        XCTAssertEqual(Array(report.arguments[0...4]), [0x01, 0x06, 0x40, 0x0C, 0x80])
    }

    func testSetDPIClampsRange() {
        XCTAssertEqual(RazerCommands.parseDPI(RazerCommands.setDPI(x: 50, y: 50)).x, 100)
        XCTAssertEqual(RazerCommands.parseDPI(RazerCommands.setDPI(x: 46000, y: 46000)).x, 45000)
    }

    func testParseDPIStages() {
        var resp = RazerReport(commandClass: 0x04, commandId: 0x86, dataSize: 0x26)
        resp.arguments[2] = 2 // stage count
        // stage 0 at base 4: x = 800
        resp.arguments[4] = 0x03; resp.arguments[5] = 0x20
        // stage 1 at base 11: x = 1600
        resp.arguments[11] = 0x06; resp.arguments[12] = 0x40
        XCTAssertEqual(RazerCommands.parseDPIStages(resp), [800, 1600])
    }

    func testParseDPIStagesRejectsGarbageCounts() {
        var resp = RazerReport(commandClass: 0x04, commandId: 0x86, dataSize: 0x26)
        resp.arguments[2] = 200 // implausible count from a corrupt read
        XCTAssertEqual(RazerCommands.parseDPIStages(resp), [])
        resp.arguments[2] = 0
        XCTAssertEqual(RazerCommands.parseDPIStages(resp), [])
    }

    func testSetDPIStagesWireLayout() {
        // razer_chroma_misc_set_dpi_stages: [varstore, active, count, then per stage:
        // stage# (0-based), x_hi, x_lo, y_hi, y_lo, 0, 0]. Verified on hardware
        // (write-back of [400,800,1600,3200,6400] active 4 → status 0x2, identical read).
        let r = RazerCommands.setDPIStages([400, 800], activeStage: 1)
        XCTAssertEqual(r.commandClass, 0x04)
        XCTAssertEqual(r.commandId, 0x06)
        XCTAssertEqual(r.dataSize, 0x26)
        XCTAssertEqual(Array(r.arguments[0...2]), [0x01, 1, 2]) // varstore, active, count
        XCTAssertEqual(Array(r.arguments[3...9]), [0, 0x01, 0x90, 0x01, 0x90, 0, 0])  // stage 0: 400
        XCTAssertEqual(Array(r.arguments[10...16]), [1, 0x03, 0x20, 0x03, 0x20, 0, 0]) // stage 1: 800
    }

    func testSetDPIStagesClampsAndRoundTrips() {
        // Set layout matches the get-response layout, so parseDPIStages round-trips it.
        let r = RazerCommands.setDPIStages([50, 800, 46000, 1600, 3200, 6400, 9999], activeStage: 9)
        XCTAssertEqual(RazerCommands.parseDPIStages(r), [100, 800, 45000, 1600, 3200],
                       "values clamp to the protocol range; the table caps at 5 stages")
        XCTAssertEqual(RazerCommands.parseActiveDPIStage(r), 4, "active index clamps to the last stage")
    }

    func testBreathingWireLayouts() {
        // razerchromacommon.c, razer_chroma_extended_matrix_effect_breathing_*: the byte
        // strings in its comment, VARSTORE and the LED group in front.
        let red = RGB(r: 0xFF, g: 0x00, b: 0x00), green = RGB(r: 0x00, g: 0xFF, b: 0x00)

        let single = RazerCommands.setBreathingSingle(rgb: green)
        XCTAssertEqual(single.commandClass, 0x0F)
        XCTAssertEqual(single.commandId, 0x02)
        XCTAssertEqual(single.dataSize, 0x09)
        XCTAssertEqual(Array(single.arguments[0...8]), [0x01, 0x00, 0x02, 0x01, 0x00, 0x01, 0x00, 0xFF, 0x00])
        XCTAssertEqual(single.arguments[9], 0x00)

        let dual = RazerCommands.setBreathingDual(rgb1: green, rgb2: red)
        XCTAssertEqual(dual.dataSize, 0x0C)
        XCTAssertEqual(Array(dual.arguments[0...11]),
                       [0x01, 0x00, 0x02, 0x02, 0x00, 0x02, 0x00, 0xFF, 0x00, 0xFF, 0x00, 0x00])

        let random = RazerCommands.setBreathingRandom()
        XCTAssertEqual(random.dataSize, 0x06)
        XCTAssertEqual(Array(random.arguments[0...5]), [0x01, 0x00, 0x02, 0x00, 0x00, 0x00])

        XCTAssertEqual(RazerCommands.setBreathingSingle(led: 0x04, rgb: red).arguments[1], 0x04)
    }

    func testColourPickKeepsBreathingOnlyWhereEffectsWork() {
        XCTAssertEqual(LightingEffect.breathing.afterColorPick(effectsSupported: true), .breathing)
        XCTAssertEqual(LightingEffect.breathing.afterColorPick(effectsSupported: false), .staticColor,
                       "Bluetooth has no breathing command")
        for other in [LightingEffect.staticColor, .spectrum, .wave, .off] {
            XCTAssertEqual(other.afterColorPick(effectsSupported: true), .staticColor)
        }
    }

    func testPendingRequestKeepsTheLatestUntilItAnswers() {
        var pending = PendingRequest<LightingEffect>()
        XCTAssertNil(pending.value)
        let breathing = pending.begin(.breathing)
        let wave = pending.begin(.wave)
        XCTAssertEqual(pending.value, .wave)
        pending.finish(breathing)
        XCTAssertEqual(pending.value, .wave, "an older write answering must not hide a newer one still queued")
        pending.finish(wave)
        XCTAssertNil(pending.value)
    }

    func testBreathingProfileRoundTrips() throws {
        let profile = MouseProfile(name: "Calm", dpi: 800, pollRate: 500, brightness: 60,
                                   effect: LightingEffect.breathing.rawValue,
                                   color: RGB(r: 0x12, g: 0x34, b: 0x56), buttonMappings: [:])
        let decoded = try JSONDecoder().decode(MouseProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded, profile)
        XCTAssertEqual(decoded.lightingEffect, .breathing)
        XCTAssertEqual(decoded.color, RGB(r: 0x12, g: 0x34, b: 0x56))
    }

    func testProfileDecodesWithoutDPIStagesField() {
        // Profiles saved before dpiStages existed must keep decoding (and apply without
        // touching the stage table).
        let legacy = """
        [{"id":"6F1C7C5C-0000-0000-0000-000000000000","name":"Old","dpi":1600,"pollRate":1000,
        "brightness":80,"effect":"Static","color":{"r":1,"g":2,"b":3},"buttonMappings":{}}]
        """
        let decoded = try? JSONDecoder().decode([MouseProfile].self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded?.count, 1)
        XCTAssertNil(decoded?[0].dpiStages)
        XCTAssertEqual(decoded?[0].appliesPollRate, true, "older profiles set their rate as before")
    }

    /// Saved where the rate can't be known: it isn't shown or applied on any link, and older
    /// builds, which need `pollRate`, can still read the profile.
    func testAProfileCanLeaveThePollingRateAlone() throws {
        let profile = MouseProfile(name: "Dongle", dpi: 800, pollRate: 1000, brightness: 60, effect: "",
                                   color: RGB(r: 0, g: 0, b: 0), buttonMappings: [:], setsPollRate: false)
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(MouseProfile.self, from: data)
        XCTAssertFalse(decoded.appliesPollRate)
        XCTAssertEqual(decoded.summary(), "800 DPI")
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"pollRate\":1000"))
    }

    func testParseSerial() {
        var resp = RazerReport(commandClass: 0x00, commandId: 0x82, dataSize: 0x16)
        for (i, byte) in Array("PM-2434H01234567".utf8).enumerated() { resp.arguments[i] = byte }
        XCTAssertEqual(RazerCommands.parseSerial(resp), "PM2434H01234567") // dash stripped

        var zeros = RazerReport(commandClass: 0x00, commandId: 0x82, dataSize: 0x16)
        XCTAssertNil(RazerCommands.parseSerial(zeros)) // all-zero → nil
        for i in 0..<12 { zeros.arguments[i] = UInt8(ascii: "0") }
        XCTAssertNil(RazerCommands.parseSerial(zeros)) // "000000000000" → nil
    }

    func testPollingRateMapping() {
        for (hz, code) in [(1000, UInt8(0x01)), (500, 0x02), (125, 0x08)] {
            var resp = RazerReport(commandClass: 0x00, commandId: 0x85, dataSize: 0x01)
            resp.arguments[0] = code
            XCTAssertEqual(RazerCommands.parsePollingRate(resp), hz)
            XCTAssertEqual(RazerCommands.setPollingRate(hz).arguments[0], code)
        }
        var junk = RazerReport(commandClass: 0x00, commandId: 0x85, dataSize: 0x01)
        junk.arguments[0] = 0x77
        XCTAssertEqual(RazerCommands.parsePollingRate(junk), 0)
    }

    /// polling_rate2 matches OpenRazer's razer_chroma_misc_{get,set}_polling_rate2.
    func testPollingRate2MatchesOpenRazer() {
        let get = RazerCommands.getPollingRate2()
        XCTAssertEqual([get.commandClass, get.commandId, get.dataSize], [0x00, 0xC0, 0x01])
        let set = RazerCommands.setPollingRate2(8000, argument: 0x01)
        XCTAssertEqual([set.commandClass, set.commandId, set.dataSize], [0x00, 0x40, 0x02])
        XCTAssertEqual(Array(set.arguments.prefix(2)), [0x01, 0x01])
        for (hz, code) in [(8000, UInt8(0x01)), (4000, 0x02), (2000, 0x04), (1000, 0x08), (500, 0x10), (250, 0x20), (125, 0x40)] {
            XCTAssertEqual(RazerCommands.setPollingRate2(hz, argument: 0).arguments[1], code, "\(hz)")
        }
        XCTAssertEqual(RazerCommands.setPollingRate2(777, argument: 0).arguments[1], 0x08, "unknown falls back to 1000")
    }

    /// The answers test reports got: `00 08` from the Basilisk V4 Pro, V4 HyperSpeed, Mouse Dock
    /// V2 Pro and DeathAdder V3, and `00 01` from a Viper V4 Pro on its cable.
    func testPollingRate2AnswersFromReports() {
        func answer(_ bytes: [UInt8]) -> Int {
            var r = RazerReport(commandClass: 0x00, commandId: 0xC0, dataSize: 0x01)
            for (i, b) in bytes.enumerated() { r.arguments[i] = b }
            return RazerCommands.parsePollingRate2(r)
        }
        XCTAssertEqual(answer([0x00, 0x08]), 1000)
        XCTAssertEqual(answer([0x00, 0x01]), 8000)
        XCTAssertEqual(answer([0x00, 0x03]), 0, "not one code")
    }

    /// Every polling_rate2 mouse gets both of OpenRazer's writes, 0x00 then 0x01; the rest get
    /// the classic one.
    func testPollingRateReports() {
        let rate2 = RazerCommands.setPollingRateReports(4000, usesPollingRate2: true)
        XCTAssertEqual(rate2.map(\.commandId), [0x40, 0x40])
        XCTAssertEqual(rate2.map { $0.arguments[0] }, [0x00, 0x01])
        XCTAssertEqual(rate2.map { $0.arguments[1] }, [0x02, 0x02])
        let classic = RazerCommands.setPollingRateReports(500, usesPollingRate2: false)
        XCTAssertEqual(classic.map(\.commandId), [0x05])
        XCTAssertEqual(RazerCommands.pollingRateRead(usesPollingRate2: true).report.commandId, 0xC0)
        XCTAssertEqual(RazerCommands.pollingRateRead(usesPollingRate2: false).report.commandId, 0x85)
    }

    /// OpenRazer's razer_chroma_misc_{get,set}_idle_time: class 0x07, ids 0x83 / 0x03, two
    /// bytes of seconds big-endian, clamped to 60-900.
    func testIdleTimeMatchesOpenRazer() {
        let get = RazerCommands.getIdleTime()
        XCTAssertEqual([get.commandClass, get.commandId, get.dataSize], [0x07, 0x83, 0x02])
        let set = RazerCommands.setIdleTime(seconds: 300)
        XCTAssertEqual([set.commandClass, set.commandId, set.dataSize], [0x07, 0x03, 0x02])
        XCTAssertEqual(Array(set.arguments.prefix(3)), [0x01, 0x2C, 0x00], "300 s is 0x012C, high byte first")
        XCTAssertEqual(Array(RazerCommands.setIdleTime(seconds: 60).arguments.prefix(2)), [0x00, 0x3C])
        XCTAssertEqual(Array(RazerCommands.setIdleTime(seconds: 900).arguments.prefix(2)), [0x03, 0x84])
        XCTAssertEqual(RazerCommands.idleTimeRange, 60...900)
        // Past the ends it goes out as the end, as the driver's clamp() sends it.
        for (asked, sent) in [(59, 60), (0, 60), (-1, 60), (901, 900), (100_000, 900)] {
            XCTAssertEqual(RazerCommands.parseIdleTime(RazerCommands.setIdleTime(seconds: asked)), sent, "\(asked)")
        }
    }

    func testIdleTimeAnswerIsBigEndianAndUnfiltered() {
        var answer = RazerReport(commandClass: 0x07, commandId: 0x83, dataSize: 0x02)
        answer.arguments[0] = 0x01; answer.arguments[1] = 0x2C
        XCTAssertEqual(RazerCommands.parseIdleTime(answer), 300)
        answer.arguments[0] = 0x00; answer.arguments[1] = 0x00
        XCTAssertEqual(RazerCommands.parseIdleTime(answer), 0, "what the mouse says, in range or not")
        answer.arguments[0] = 0xFF; answer.arguments[1] = 0xFF
        XCTAssertEqual(RazerCommands.parseIdleTime(answer), 65535)
    }

    /// A value the mouse holds past the controls' span is published as it is, so the controls
    /// stay usable: the slider sits on the nearer end and no chip is picked, while the row
    /// shows the real number.
    func testAHeldValueOutsideTheSpanPinsTheSliderAndPicksNoChip() {
        let idle = RazerCommands.idleTimeRange
        XCTAssertEqual(RazerCommands.sliderPosition(held: 30, in: idle), 60)
        XCTAssertEqual(RazerCommands.sliderPosition(held: 1200, in: idle), 900)
        XCTAssertEqual(RazerCommands.sliderPosition(held: 120, in: idle), 120)
        XCTAssertNil(RazerCommands.chipSelection(held: 30, sliderValue: 60, in: idle), "not the 1 min chip")
        XCTAssertEqual(RazerCommands.chipSelection(held: 60, sliderValue: 60, in: idle), 60)
        XCTAssertNil(RazerCommands.chipSelection(held: nil, sliderValue: 300, in: idle), "nothing read yet")

        let low = RazerCommands.lowBatteryThresholdRange
        XCTAssertEqual(RazerCommands.sliderPosition(held: 50, in: low), 25)
        XCTAssertEqual(RazerCommands.sliderPosition(held: 2, in: low), 5)
        XCTAssertNil(RazerCommands.chipSelection(held: 50, sliderValue: 25, in: low), "not the 25% chip")
        XCTAssertEqual(RazerCommands.chipSelection(held: 25, sliderValue: 25, in: low), 25)
        XCTAssertEqual(RazerCommands.chipSelection(held: 15, sliderValue: 20, in: low), 20, "follows a drag in range")
    }

    /// OpenRazer's razer_chroma_misc_{get,set}_low_battery_threshold: class 0x07, ids 0x81 /
    /// 0x01, one byte, clamped to 0x0C-0x3F. Its comment gives 0x3F = 25%, 0x26 = 15%, 0x0C = 5%.
    func testLowBatteryThresholdMatchesOpenRazer() {
        let get = RazerCommands.getLowBatteryThreshold()
        XCTAssertEqual([get.commandClass, get.commandId, get.dataSize], [0x07, 0x81, 0x01])
        XCTAssertNotEqual(get.commandId, 0x82, "0x82 is OpenRazer's dock brightness read")
        let set = RazerCommands.setLowBatteryThreshold(percent: 15)
        XCTAssertEqual([set.commandClass, set.commandId, set.dataSize], [0x07, 0x01, 0x01])
        XCTAssertEqual(set.arguments[0], 0x26)
        XCTAssertEqual(RazerCommands.lowBatteryThresholdByte(percent: 5), 0x0C)
        XCTAssertEqual(RazerCommands.lowBatteryThresholdByte(percent: 25), 0x3F)
        XCTAssertEqual(RazerCommands.lowBatteryThresholdRange, 5...25)
        // The driver clamps the byte, so a percentage past the ends goes out as the end.
        for (asked, byte) in [(0, UInt8(0x0C)), (4, 0x0C), (26, 0x3F), (100, 0x3F), (-3, 0x0C)] {
            XCTAssertEqual(RazerCommands.lowBatteryThresholdByte(percent: asked), byte, "\(asked)")
        }
    }

    /// The daemon writes floor(percent / 100 * 255) and reads back round(byte / 255 * 100), so
    /// every percentage the controls offer comes back as itself, and the probe's `confirmed`
    /// can be exact.
    func testEveryOfferedLowBatteryPercentReadsBackAsItself() {
        for percent in RazerCommands.lowBatteryThresholdRange {
            let sent = RazerCommands.setLowBatteryThreshold(percent: percent)
            XCTAssertTrue(RazerCommands.lowBatteryThresholdBytes.contains(sent.arguments[0]), "\(percent)")
            XCTAssertEqual(RazerCommands.parseLowBatteryThreshold(sent), percent, "\(percent)")
        }
        var answer = RazerReport(commandClass: 0x07, commandId: 0x81, dataSize: 0x01)
        answer.arguments[0] = 0x7F
        XCTAssertEqual(RazerCommands.parseLowBatteryThreshold(answer), 50, "a value past 25% is shown as held")
    }

    // MARK: One-byte DPI

    /// The reports, from razerchromacommon.c: class 0x04, 0x01 and 0x81, three bytes, no
    /// storage argument.
    func testOneByteDPIReports() {
        let set = RazerCommands.setDPIOneByte(x: 1800, y: 5600)
        XCTAssertEqual([set.commandClass, set.commandId, set.dataSize], [0x04, 0x01, 0x03])
        XCTAssertEqual(Array(set.arguments.prefix(4)), [68, 211, 0, 0])
        let get = RazerCommands.getDPIOneByte()
        XCTAssertEqual([get.commandClass, get.commandId, get.dataSize], [0x04, 0x81, 0x03])
        XCTAssertTrue(get.arguments.allSatisfy { $0 == 0 })
        let back = RazerCommands.parseDPIOneByte(set)
        XCTAssertEqual([back.x, back.y], [1800, 5600])
    }

    /// Every DPI sends the byte OpenRazer's `int(round(dpi / 6750 * 255, 2))` would.
    func testOneByteDPISendsOpenRazersByte() {
        for dpi in 0...7000 {
            let clamped = Double(min(max(dpi, 100), 6750))
            let expected = UInt8((clamped / 6750 * 255 * 100).rounded() / 100)
            XCTAssertEqual(RazerCommands.dpiByte(from: UInt16(dpi)), expected, "\(dpi) DPI")
        }
        XCTAssertEqual(RazerCommands.dpiByte(from: 45000), 255)
    }

    /// Putting back a DPI that was read must not move it, and a slider step must read back as
    /// itself, or the poll would clear the active profile.
    func testOneByteDPIRoundTrips() {
        for byte in UInt8(3)...255 {
            XCTAssertEqual(RazerCommands.dpiByte(from: RazerCommands.dpi(fromByte: byte)), byte)
        }
        for dpi in stride(from: UInt16(100), through: 6750, by: 50) {
            XCTAssertEqual(RazerCommands.landedDPI(dpi, oneByte: true), dpi)
        }
        XCTAssertEqual(RazerCommands.dpi(fromByte: 0), 0, "no reading")
        XCTAssertEqual(RazerCommands.dpi(fromByte: 46), 1218, "no multiple of 50 here")
        XCTAssertEqual(RazerCommands.landedDPI(1234, oneByte: true), 1218)
        XCTAssertEqual(RazerCommands.landedDPI(1234, oneByte: false), 1234)
    }

    func testDPICommandPicksTheMousesOwn() {
        XCTAssertEqual(RazerCommands.dpiWrite(x: 800, y: 900, oneByte: false).serialized(),
                       RazerCommands.setDPI(x: 800, y: 900).serialized())
        XCTAssertEqual(RazerCommands.dpiRead(oneByte: false).report.commandId, 0x85)
        XCTAssertEqual(RazerCommands.dpiWrite(x: 800, y: 900, oneByte: true).commandId, 0x01)
        XCTAssertEqual(RazerCommands.dpiRead(oneByte: true).report.commandId, 0x81)
    }

    func testBrightnessConversions() {
        XCTAssertEqual(RazerCommands.brightnessRaw(fromPercent: 0), 0)
        XCTAssertEqual(RazerCommands.brightnessRaw(fromPercent: 100), 255)
        XCTAssertEqual(RazerCommands.brightnessRaw(fromPercent: 150), 255) // clamped
        XCTAssertEqual(RazerCommands.brightnessRaw(fromPercent: -5), 0)   // clamped
        XCTAssertEqual(RazerCommands.brightnessPercent(fromRaw: 255), 100)
        XCTAssertEqual(RazerCommands.brightnessPercent(fromRaw: 0), 0)
    }
}

final class VersionCompareTests: XCTestCase {
    func testDottedIntegerComparison() {
        XCTAssertTrue(VersionCompare.isNewer("0.1.10", than: "0.1.9"))
        XCTAssertTrue(VersionCompare.isNewer("0.2", than: "0.1.9"))
        XCTAssertTrue(VersionCompare.isNewer("1.0.0", than: "0.9.9"))
        XCTAssertFalse(VersionCompare.isNewer("0.1.9", than: "0.1.10"))
        XCTAssertFalse(VersionCompare.isNewer("0.1.5", than: "0.1.5"))
        XCTAssertFalse(VersionCompare.isNewer("0.1", than: "0.1.0")) // trailing zero equal
    }

    func testComponentsWithPrefixJunkStillCompareByTheirNumber() {
        // Regression 1: compactMap dropped a bad component and shifted the rest left, so
        // "v0.1.0" parsed as [1, 0] and compared 1 > 0 — calling a downgrade an update.
        XCTAssertFalse(VersionCompare.isNewer("v0.1.0", than: "0.2.0"))
        XCTAssertFalse(VersionCompare.isNewer("release-0.1.0", than: "0.2.0"))
        // Regression 2: reading a junk component as a flat 0 fixed the shift but then
        // buried real updates whose leading component wasn't bare digits.
        XCTAssertTrue(VersionCompare.isNewer("V1.2.3", than: "1.0.0"))
        XCTAssertTrue(VersionCompare.isNewer("MacRazer-1.2.3", than: "1.0.0"))
        XCTAssertFalse(VersionCompare.isNewer("V1.0.0", than: "1.0.0"))
        // A pre-release suffix sorts as its base version.
        XCTAssertFalse(VersionCompare.isNewer("0.2.0-beta", than: "0.2.0"))
        XCTAssertTrue(VersionCompare.isNewer("0.3.0-beta", than: "0.2.9"))
    }

    // MARK: - Button function table

    func testGetButtonFunctionWireLayout() {
        let report = RazerCommands.getButtonFunction(id: 0x04)
        XCTAssertEqual(report.commandClass, 0x02)
        XCTAssertEqual(report.commandId, 0x8C)
        XCTAssertEqual(report.dataSize, 0x0A)
        XCTAssertEqual(report.arguments[0], Razer.varstore)
        XCTAssertEqual(report.arguments[1], 0x04)
        XCTAssertEqual(report.arguments[2], 0)
    }

    func testSetButtonFunctionWireLayout() {
        let report = RazerCommands.setButtonFunction(id: 0x04, block: [1, 1, 4, 0, 0, 0, 0])
        XCTAssertEqual(report.commandClass, 0x02)
        XCTAssertEqual(report.commandId, 0x0C)
        XCTAssertEqual(report.dataSize, 0x0A)
        XCTAssertEqual(Array(report.arguments[3..<10]), [1, 1, 4, 0, 0, 0, 0])
    }

    func testSetButtonFunctionKeepsOnlySevenBytes() {
        let report = RazerCommands.setButtonFunction(id: 0x05, block: [1, 1, 5, 0, 0, 0, 0, 9, 9])
        XCTAssertEqual(Array(report.arguments[3..<10]), [1, 1, 5, 0, 0, 0, 0])
        XCTAssertEqual(report.arguments[10], 0)
    }
}
