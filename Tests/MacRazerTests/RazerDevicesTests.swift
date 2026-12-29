// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

final class RazerDevicesTests: XCTestCase {
    /// Transaction ids go on the wire for every command (stamped in HIDDevice.send) — pin
    /// them so a registry edit can't silently change the protocol for a verified model.
    /// The misc class (0x07 here) and the extended-matrix class (0x0F) are checked
    /// separately because OpenRazer splits the plain Cobra between them.
    func testTransactionIds() {
        func txn(_ pid: Int, _ cls: UInt8, _ id: UInt8 = 0x80) -> UInt8 {
            RazerDevices.transactionId(pid: pid, commandClass: cls, commandId: id)
        }
        let misc: UInt8 = 0x07, matrix: UInt8 = 0x0F
        for cls in [misc, matrix] {
            XCTAssertEqual(txn(0x00DB, cls), 0x1f) // HyperSpeed (hardware-verified)
            XCTAssertEqual(txn(0x00DA, cls), 0x1f)
            XCTAssertEqual(txn(0x00AF, cls), 0x1f) // Cobra Pro (OpenRazer)
            XCTAssertEqual(txn(0x00B0, cls), 0x1f)
            XCTAssertEqual(txn(0x0062, cls), 0x1f) // Atheris (hardware-verified)
            XCTAssertEqual(txn(0x0090, cls), 0x1f) // Naga Pro dongle (hardware-verified, #69)
            XCTAssertEqual(txn(0x008F, cls), 0x1f)
            XCTAssertEqual(txn(0x00E8, cls), 0x1f) // Naga V3 Pro dongle (hardware-verified, #33)
            XCTAssertEqual(txn(0x00EA, cls), 0x1f) // Basilisk V4 HyperSpeed dongle (hardware-verified)
            XCTAssertEqual(txn(0x00E7, cls), 0x1f) // Naga V3 Pro cable (hardware-verified, #33)
            XCTAssertEqual(txn(0x0067, cls), 0x1f) // Naga Trinity (hardware-verified)
            XCTAssertEqual(txn(0x0053, cls), 0x1f) // Naga Chroma (hardware-verified)
            XCTAssertEqual(txn(0x00A4, cls), 0x1f) // Mouse Dock Pro (hardware-verified)
            XCTAssertEqual(txn(0x00E3, cls), 0x1f) // Basilisk V4 Pro dongle (hardware-verified)
            XCTAssertEqual(txn(0x00C5, cls), 0x1f) // DeathAdder V3 HyperSpeed dongle (hardware-verified)
            XCTAssertEqual(txn(0x007D, cls), 0x1f) // DeathAdder V2 Pro dongle (hardware-verified)
            XCTAssertEqual(txn(0x00B8, cls), 0x1f) // Viper V3 HyperSpeed dongle (hardware-verified)
            XCTAssertEqual(txn(0x00E5, cls), 0x1f) // Viper V4 Pro cable (hardware-verified)
            XCTAssertEqual(txn(0x9999, cls), 0x1f) // unknown → Cobra default
        }
        // Plain Cobra: 0xFF for standard/misc, but 0x1f for extended-matrix (lighting) —
        // per razermouse_driver.c's per-command switches.
        XCTAssertEqual(txn(0x00A3, misc), 0xff)
        XCTAssertEqual(txn(0x00A3, 0x00), 0xff)
        XCTAssertEqual(txn(0x00A3, matrix), 0x1f)
        // Basilisk V3: 0x1f everywhere EXCEPT the DPI-stages pair (per-command override,
        // shared with the plain Cobra's 0xFF group in razermouse_driver.c).
        XCTAssertEqual(txn(0x0099, 0x04, 0x05), 0x1f) // set DPI
        XCTAssertEqual(txn(0x0099, 0x04, 0x85), 0x1f) // get DPI
        XCTAssertEqual(txn(0x0099, 0x04, 0x06), 0xff) // set DPI stages
        XCTAssertEqual(txn(0x0099, 0x04, 0x86), 0xff) // get DPI stages
        XCTAssertEqual(txn(0x0099, matrix, 0x02), 0x1f) // lighting
        // Basilisk V3 X HyperSpeed: 0x1f for every class (hardware-verified — battery,
        // DPI, polling and scroll brightness all answer). Its older sibling, the plain
        // Basilisk X HyperSpeed, takes 0xFF everywhere per razermouse_driver.c.
        for cls in [misc, matrix] {
            XCTAssertEqual(txn(0x00B9, cls), 0x1f)
            XCTAssertEqual(txn(0x0083, cls), 0xff)
        }
    }

    /// The Pro Click V2 Vertical Edition (#35, #251): fully verified on the cable and the
    /// dongle. Its lighting is effects only.
    func testProClickV2VerticalEdition() {
        let wired = RazerDevices.info(pid: 0x00C7)
        XCTAssertEqual(wired?.connection, .wired)
        XCTAssertEqual(wired?.maxDPI, 30000)
        XCTAssertEqual(wired?.brightnessLed, Razer.zeroLed)
        XCTAssertEqual(wired?.unverified, [], "its lighting passed on the cable (#251)")
        XCTAssertEqual(wired?.hasBrightness, false, "no LED group answers brightness")
        XCTAssertFalse(RazerDevices.hasBrightness(pid: 0x00C8), "nor over the dongle")
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00C8), "effects still work")
        let dongle = RazerDevices.info(pid: 0x00C8)
        XCTAssertEqual(dongle?.connection, .wirelessDongle, "its dongle answers now")
        XCTAssertEqual(dongle?.unverified, [], "its lighting passed twice")
        XCTAssertEqual(RazerDevices.model(pid: 0x00C8), RazerDevices.model(pid: 0x00C7), "cable and dongle are one mouse")
        XCTAssertNotEqual(RazerDevices.model(pid: 0x00C7), RazerDevices.model(pid: 0x00D1), "not the plain Pro Click V2")
    }

    /// The brightness LED id is not the same across models and a wrong one is not a silent
    /// no-op — the device answers FAILURE (0x03) and the brightness slider stops working.
    func testBrightnessLedPerModel() {
        // Cobra family: only LOGO_LED answers (ZERO/BACKLIGHT refuse).
        XCTAssertEqual(RazerDevices.brightnessLed(pid: 0x00DB), Razer.logoLed)
        XCTAssertEqual(RazerDevices.brightnessLed(pid: 0x00A3), Razer.logoLed)
        // Basilisk V3 X HyperSpeed lights only its scroll wheel — hardware-verified that
        // SCROLL_LED answers and LOGO, ZERO and BACKLIGHT all return 0x03.
        XCTAssertEqual(RazerDevices.brightnessLed(pid: 0x00B9), Razer.scrollLed)
        // From the in-app reports: the Trinity and the Basilisk V4 Pro answer on LOGO and
        // SCROLL only. The Mouse Dock Pro is on LOGO until the mouse on it has answered.
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0067), [Razer.logoLed, Razer.scrollLed, Razer.leftSideLed], "plus its side zone")
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00E3), [Razer.logoLed, Razer.scrollLed])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00A4), [Razer.logoLed])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00E7), [Razer.logoLed, Razer.scrollLed, Razer.backlightLed])
        // Unknown models keep the Cobra-family default.
        XCTAssertEqual(RazerDevices.brightnessLed(pid: 0x9999), Razer.logoLed)
        XCTAssertEqual(RazerDevices.brightnessLed(pid: nil), Razer.logoLed)
    }

    /// The two Basilisk HyperSpeed models differ in exactly the ways that matter for the
    /// UI: the V3 X has scroll lighting and a higher ceiling, the plain X has no lighting.
    func testBasiliskHyperSpeedCapabilities() {
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00B9))
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00B9))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00B9), 18000)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00B9), .wirelessDongle)

        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x0083))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0083), "the plain X HyperSpeed has no RGB at all")
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0083), 16000)

        // Both are AA-cell mice, so neither shares the Cobra's learned discharge curve.
        XCTAssertNil(RazerDevices.dischargeCurveModelKey(pid: 0x00B9))
        XCTAssertNil(RazerDevices.dischargeCurveModelKey(pid: 0x0083))
    }

    /// `testBrightnessLedPerModel` checks the lookup in isolation; this checks the
    /// composition — registry lookup fed into the command builder — actually lands the
    /// model's id in `arguments[1]`, the byte the mouse reads. Verified non-vacuous by
    /// removing `brightnessLed` from the Basilisk entry: it fails with 4 != 1.
    ///
    /// What neither test can reach is `MouseController` passing the right pid in the first
    /// place, which is where the original bug lived — that needs a device. Making `led:`
    /// a required parameter is what actually guards that: a call site can no longer fall
    /// back to LOGO_LED by saying nothing.
    func testBrightnessCommandsCarryTheModelsLed() {
        func setLed(_ pid: Int?) -> UInt8 {
            RazerCommands.setBrightness(128, led: RazerDevices.brightnessLed(pid: pid)).arguments[1]
        }
        func getLed(_ pid: Int?) -> UInt8 {
            RazerCommands.getBrightness(led: RazerDevices.brightnessLed(pid: pid)).arguments[1]
        }
        // Cobra HyperSpeed — the family the old hardcoded value happened to suit.
        XCTAssertEqual(setLed(0x00DB), Razer.logoLed)
        XCTAssertEqual(getLed(0x00DB), Razer.logoLed)
        // Basilisk V3 X HyperSpeed: scroll wheel only. Sending LOGO here is the silent
        // no-op — the mouse answers FAILURE and the slider does nothing.
        XCTAssertEqual(setLed(0x00B9), Razer.scrollLed)
        XCTAssertEqual(getLed(0x00B9), Razer.scrollLed)
        // Unknown model, and no device at all, both fall back to the Cobra family's id.
        XCTAssertEqual(setLed(0x9999), Razer.logoLed)
        XCTAssertEqual(setLed(nil), Razer.logoLed)
    }

    /// The Nagas light three zones and each takes its own brightness. Every other model
    /// writes just its one `brightnessLed`.
    func testBrightnessLedsCoverEveryZone() {
        let naga = [Razer.logoLed, Razer.scrollLed, Razer.backlightLed]
        for pid in [0x0090, 0x008F, 0x00E8] {
            XCTAssertEqual(RazerDevices.brightnessLeds(pid: pid), naga)
        }
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00A3), [Razer.logoLed])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00B9), [Razer.scrollLed])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x9999), [Razer.logoLed])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: nil), [Razer.logoLed])
    }

    func testWriteBrightnessSetsEveryZoneAndStopsOnARefusal() throws {
        let naga = RecordingTransport(productID: 0x00E8)
        try MouseController.writeBrightness(128, to: naga)
        XCTAssertEqual(naga.sent.map { $0.arguments[1] }, [Razer.logoLed, Razer.scrollLed, Razer.backlightLed])
        XCTAssertTrue(naga.sent.allSatisfy { $0.commandId == 0x04 && $0.arguments[2] == 128 })

        let refusing = RecordingTransport(productID: 0x00E8, refuses: Razer.scrollLed)
        XCTAssertThrowsError(try MouseController.writeBrightness(128, to: refusing))
        XCTAssertEqual(refusing.sent.map { $0.arguments[1] }, [Razer.logoLed, Razer.scrollLed])
    }

    /// Which link is still worth a report.
    func testFullySupportedOnAnotherLink() {
        XCTAssertEqual(RazerDevices.modelName("Razer Naga Pro (Wired)"), "Razer Naga Pro")
        XCTAssertEqual(RazerDevices.modelName("Razer Cobra HyperSpeed"), "Razer Cobra HyperSpeed")
        XCTAssertTrue(RazerDevices.fullySupported(modelOf: 0x008F, on: .wirelessDongle))
        XCTAssertTrue(RazerDevices.fullySupported(modelOf: 0x0090, on: .wired), "Naga Pro (Wired), verified now")
        XCTAssertTrue(RazerDevices.fullySupported(modelOf: 0x00EA, on: .wired), "Basilisk V4 HyperSpeed (Wired): polling passed")
        XCTAssertTrue(RazerDevices.fullySupported(modelOf: 0x00DB, on: .wired), "Cobra HyperSpeed (Wired)")
        XCTAssertTrue(RazerDevices.fullySupported(modelOf: 0x00E8, on: .wired), "Naga V3 Pro (Wired)")
        XCTAssertTrue(RazerDevices.fullySupported(modelOf: 0x00C3, on: .wired), "the later DeathAdder V3 Pro's cable")
        XCTAssertFalse(RazerDevices.fullySupported(modelOf: 0x00C1, on: .wired), "no cable row at all")
        XCTAssertFalse(RazerDevices.fullySupported(modelOf: 0x9999, on: .wired))
    }

    /// What each row still needs, and what that leaves verified.
    func testVerifiedAndUnverifiedFeatures() {
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00DB), [])
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x00DB))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0045), [.lighting])
        XCTAssertFalse(RazerDevices.fullySupported(pid: 0x0045))
        XCTAssertNil(RazerDevices.unverified(pid: 0x9999))
        // Verified from 0.7.0 reports. The DeathAdder V2 Pro has no cable row yet, so it
        // still asks for that link; the others have nothing left to ask.
        for pid in [0x0083, 0x007D, 0x00C5, 0x007a, 0x00C4, 0x008F, 0x0077, 0x0080, 0x0078, 0x00C3, 0x00B4] {
            XCTAssertEqual(RazerDevices.support(pid: pid), .full, String(pid, radix: 16))
        }
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0083), [], "no cable mode, and its Bluetooth DPI passed")
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x007a), "its dongle side is verified")
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x007b), "its cable side is verified now")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x007D), [], "its cable row is verified now too")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00C5), [], "its cable row is verified now")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00C4), [], "its dongle row is verified")
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x00C5))
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x00C4))
        XCTAssertEqual(RazerDevices.verified(pid: 0x00C4), [.battery, .dpi, .polling], "no lighting on the mouse at all")
        // The HyperFlux V2 mat: everything but lighting, and no cable link to ask about.
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00CF), [], "a second report confirmed the lighting")
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x00CF))
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x00CF))
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00CF), [])
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00CF), "brightness and colour answered, so it's offered")
        XCTAssertEqual(RazerDevices.verified(pid: 0x00C5), [.battery, .dpi, .polling], "no lighting on the mouse at all")
        XCTAssertEqual(RazerDevices.verified(pid: 0x0067), [.dpi, .polling], "wired only: no battery, lighting offered but unverified")
        XCTAssertEqual(RazerDevices.verified(pid: 0x0078), [.dpi, .polling, .lighting], "Viper: wired only, no battery")
        XCTAssertEqual(RazerDevices.verified(pid: 0x0080), [.battery, .dpi, .polling], "Pro Click: no lighting")
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00EB), [], "Basilisk V4 HyperSpeed cable: polling_rate2 passed")
        XCTAssertTrue(RazerDevices.isCable(0x0080, ofDongle: 0x0077), "Pro Click: same name on both rows")
        XCTAssertTrue(RazerDevices.isCable(0x00E2, ofDongle: 0x00E3), "Basilisk V4 Pro")
        XCTAssertEqual(RazerDevices.verified(pid: 0x0053), [.dpi, .polling], "lighting is hidden and unverified")
        XCTAssertEqual(RazerDevices.verified(pid: 0x9999), [])
    }

    /// Whether a report would still help, on this link or another.
    func testNeedsReport() {
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x00DB), "verified on every link")
        XCTAssertTrue(RazerDevices.needsReport(pid: 0x0077), "its Bluetooth DPI waits")
        XCTAssertTrue(RazerDevices.needsReport(pid: 0x0090), "its Bluetooth lighting waits")
        XCTAssertTrue(RazerDevices.needsReport(pid: 0x00C1), "verified, but its cable has no row yet")
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x00C3), "its cable is verified now")
        XCTAssertTrue(RazerDevices.needsReport(pid: 0x0034), "partly verified")
        XCTAssertTrue(RazerDevices.needsReport(pid: 0x00EA), "its lighting waits, on the dongle and over Bluetooth")
        XCTAssertTrue(RazerDevices.needsReport(pid: 0x9999), "unknown")
        XCTAssertEqual(RazerDevices.support(pid: 0x0090), .full)
        XCTAssertEqual(RazerDevices.support(pid: 0x00D3), .unknown, "on record, nothing shown working")
    }

    /// Which other links of a mouse the intro asks for.
    func testLinksToTest() {
        typealias Link = RazerDevices.LinkToTest
        // A row for the other link that isn't fully supported: named, with what it needs.
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00EC), [Link(connection: .wirelessDongle, missing: [.lighting])],
                       "Basilisk V4 HyperSpeed: its dongle's lighting waits, the cable is verified")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00EB),
                       [Link(connection: .wirelessDongle, missing: [.lighting]), Link(connection: .bluetooth, missing: [.lighting])],
                       "Basilisk V4 HyperSpeed: lighting waits on its dongle and over Bluetooth")
        // Fully supported on every link it has a row for.
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00E8), [Link(connection: .bluetooth, missing: [.lighting])],
                       "Naga V3 Pro: dongle and cable verified, Bluetooth lighting waits")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0090), [Link(connection: .bluetooth, missing: [.lighting])],
                       "Naga Pro: dongle and cable verified, Bluetooth lighting waits")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0077), [Link(connection: .bluetooth, missing: [.dpi])],
                       "Pro Click: dongle and cable verified, Bluetooth DPI waits")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00DB), [])
        // No row for the cable, and a battery: worth asking, worded with an "if".
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00C1), [Link(connection: .wired, missing: nil)])
        // AA-cell mice have no cable mode, so there's nothing to suggest.
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0062), [], "Atheris")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00B9), [], "Basilisk V3 X HyperSpeed")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00B4), [],
                       "Naga V2 HyperSpeed: no cable to ask for, and its Bluetooth DPI passed")
        // Wired only, and Bluetooth never suggested without a row.
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0067), [])
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x9999), [])
    }

    /// A cable report answers a verified dongle row's ask for a cable test, even when the
    /// cable's product id isn't on record. A report from the dongle answers nothing.
    func testReportAnswersTheRowThatAskedForIt() {
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0xFFF0, name: "Razer Viper V3 Pro", on: .wired), [0x00C1])
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0x00C3, name: "Razer DeathAdder V3 Pro", on: .wirelessDongle), [])
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0x008F, name: "Razer Naga Pro", on: .wired), [], "nothing left to ask")
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0xFFF0, name: "Razer Something Else", on: .wired), [])
    }

    /// Two DeathAdder V3 Pro generations report one name. Each cable belongs with its own
    /// dongle, and a cable of neither can't say which one it belongs with.
    func testDeathAdderV3ProGenerationsStayApart() {
        let name = "Razer DeathAdder V3 Pro"
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0x00B6, name: name, on: .wired), [],
                       "the first generation's cable has its own row now: nothing left to ask")
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0x00C2, name: name, on: .wired), [],
                       "and so does the later one's")
        XCTAssertTrue(RazerDevices.isCable(0x00C2, ofDongle: 0x00C3))
        XCTAssertTrue(RazerDevices.isCable(0x00B6, ofDongle: 0x00B7))
        XCTAssertFalse(RazerDevices.isCable(0x00C2, ofDongle: 0x00B7), "the other generation's dongle")
        XCTAssertFalse(RazerDevices.isCable(0x00B6, ofDongle: 0x00C3), "the other generation's dongle")
        XCTAssertEqual(RazerDevices.support(pid: 0x00C2), .full)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00C2), .wired)
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00C2), [.lighting])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00C2), RazerDevices.maxDPI(pid: 0x00C3))
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0xFFF0, name: name, on: .wired), [])
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00B7), [])
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00C3), [])
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0x00B7, name: name, on: .wirelessDongle), [],
                       "the other generation's dongle isn't its cable")
    }

    /// The six mice from the 2026-11-07 and 11-08 reports.
    func testMiceFromTheNovemberEighthReports() {
        // Everything passed, with what each lacks marked.
        XCTAssertEqual(RazerDevices.support(pid: 0x0085), .full)
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x0085), [.battery])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0085), 20000)
        XCTAssertEqual(RazerDevices.support(pid: 0x00B6), .full)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00B6), .wired)
        XCTAssertTrue(RazerDevices.canCharge(pid: 0x00B7), "the V3 Pro's dongle now has a cable to charge on")
        // Lighting still to confirm: hidden until a report shows it works and is safe.
        for pid in [0x0040, 0x0043, 0x004C, 0x004F, 0x0050, 0x006B, 0x0088] {
            XCTAssertEqual(RazerDevices.unverified(pid: pid), [.lighting], String(format: "0x%04X", pid))
            XCTAssertFalse(RazerDevices.info(pid: pid)!.hasLighting)
        }
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0040), 8200)
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x006B), 7200)
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x004F), 2000)
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x004C), 16000)
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0043), 10000)
        for pid in [0x0040, 0x0043, 0x004C, 0x004F, 0x006B] {
            XCTAssertEqual(RazerDevices.notOnMouse(pid: pid), [.battery], String(format: "0x%04X", pid))
            XCTAssertEqual(RazerDevices.connection(pid: pid), .wired)
        }
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00EC), [.lighting])
        XCTAssertEqual(RazerDevices.connection(pid: 0x00EC), .bluetooth)
        // A cable report can't settle the dongle's lighting: only a fully supported row is
        // answered by a report from another link.
        XCTAssertEqual(RazerDevices.rowsAnswered(byReportFrom: 0x0086, name: "Razer Basilisk Ultimate", on: .wired), [])
    }

    /// The mice from the reports after 0.9.0 (2026-11-08 to 11-11).
    func testMiceFromTheZeroNineReports() {
        for pid in [0x00AB, 0x00AA, 0x009C, 0x00C1] {
            XCTAssertEqual(RazerDevices.support(pid: pid), .full, String(format: "0x%04X", pid))
        }
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x009C), "it runs on an AA cell")
        // Basilisk V3 Pro: the cable row matches the dongle's, with LOGO and SCROLL.
        XCTAssertEqual(RazerDevices.info(pid: 0x00AA)?.extraBrightnessLeds, [Razer.scrollLed])
        for pid in [0x00AA, 0x00AB] {
            XCTAssertEqual(RazerDevices.linksToTest(besides: pid), [.init(connection: .bluetooth, missing: [.lighting])],
                           "cable and dongle are tested, Bluetooth lighting waits")
        }
        XCTAssertEqual(RazerDevices.support(pid: 0x00B2), .full, "polling_rate2 passed in a later report")
        XCTAssertTrue(RazerDevices.usesPollingRate2(pid: 0x00B2))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00B2), [.battery, .lighting])
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0046), [.lighting])
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0046))
        // DeathAdder V2: its lighting passed, on LOGO and SCROLL.
        XCTAssertEqual(RazerDevices.support(pid: 0x0084), .full, "DeathAdder V2")
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0084))
        XCTAssertEqual(RazerDevices.info(pid: 0x0084)?.extraBrightnessLeds, [Razer.scrollLed])
        // Naga X and Mamba Tournament Edition: wired only, no battery.
        for pid in [0x0096, 0x0046] {
            XCTAssertEqual(RazerDevices.notOnMouse(pid: pid), [.battery], String(format: "0x%04X", pid))
            XCTAssertEqual(RazerDevices.info(pid: pid)?.connection, .wired)
        }
        // The second Mouse Dock: a receiver, like the first, so the counts look past it.
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00F1), [], "polling_rate2 passed in a later report")
        XCTAssertEqual(RazerDevices.maxPollingRate(pid: 0x00F1), 8000)
        XCTAssertTrue(UsageStatsPolicy.receiverPIDs.contains(0x00F1))
        XCTAssertTrue(DeviceTestModel.isDock(name: "Razer Mouse Dock V2 Pro"))
        for dock in [0x00A4, 0x00F1] {
            XCTAssertFalse(RazerDevices.linksToTest(besides: dock).contains { $0.connection == .wired },
                           "a dock's cable is the mouse's own link")
        }
        // Basilisk V3 Pro 35K dongle: lighting passed with red on each zone, LOGO and SCROLL.
        XCTAssertEqual(RazerDevices.support(pid: 0x00CD), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00CD))
        XCTAssertEqual(RazerDevices.confirmedBrightnessLeds(pid: 0x00CD), [Razer.logoLed, Razer.scrollLed])
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x00D6), RazerDevices.effectLeds(pid: 0x00CC), "Phantom Green 35K")
    }

    /// Identify fails a known model whose lighting id no longer answers, except on a light
    /// with no brightness to read (the Pro Click V2 Vertical Edition).
    func testIdentifyIgnoresLightingThatHasNoBrightness() {
        let mouse = FakeMouse()
        mouse.refuse = { $0.commandClass == 0x0F }
        let (record, _) = DeviceTestSteps.identify(mouse, registry: RazerDevices.info(pid: 0x00C7))
        XCTAssertEqual(record.outcome, .passed)
        let (lit, _) = DeviceTestSteps.identify(mouse, registry: RazerDevices.info(pid: 0x00AB))
        XCTAssertEqual(lit.outcome, .failed, "a lit model that answers no brightness still fails")
    }

    /// The other two all-passed mice from the 2026-11-04 reports.
    func testViperV3ProSEAndViper8KHz() {
        XCTAssertEqual(RazerDevices.support(pid: 0x00DF), .full)
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00DF), 35000)
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00DF), [.lighting])
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0091), [], "polling confirmed on 0.10.0")
        XCTAssertTrue(RazerDevices.usesPollingRate2(pid: 0x0091))
        XCTAssertFalse(RazerDevices.hasBattery(pid: 0x0091))
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0091), [], "wired only")
    }

    /// The Basilisk Mobile from #83: all passed over the dongle, charges by cable.
    func testBasiliskMobile() {
        XCTAssertNotNil(RazerDevices.info(pid: 0x00D4))
        XCTAssertEqual(RazerDevices.support(pid: 0x00D4), .full)
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00D4), 18000, "Focus X 18K; the firmware echoes anything")
        XCTAssertEqual(RazerDevices.connection(pid: 0x00D4), .wirelessDongle)
        XCTAssertFalse(RazerDevices.effects(pid: 0x00D4).contains(.wave))
        XCTAssertTrue(RazerDevices.effects(pid: 0x00A3).contains(.wave))
        XCTAssertTrue(RazerDevices.effects(pid: 0xFFFF).contains(.wave), "an unknown mouse isn't held back")
        let mobile = RazerDevices.effects(pid: 0x00D4)
        XCTAssertEqual(MouseController.supported(.wave, in: mobile), .staticColor)
        XCTAssertEqual(MouseController.supported(.off, in: mobile), .off)
        XCTAssertEqual(MouseController.supported(.breathing, in: [.spectrum, .off]), .spectrum,
                       "a mouse without a static colour falls back to what it has")
        XCTAssertEqual(RazerDevices.effects(pid: 0x00D4), [.staticColor, .off], "OpenRazer: static and none only")
        XCTAssertEqual(RazerDevices.effects(pid: 0x00A3), LightingEffect.allCases, "every effect by default")
        // Its cable (OpenRazer's 0x00D3) is the same model, untested on every step.
        XCTAssertEqual(RazerDevices.connection(pid: 0x00D3), .wired)
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00D3), [.battery, .dpi, .polling, .lighting])
        XCTAssertEqual(RazerDevices.model(pid: 0x00D3), RazerDevices.model(pid: 0x00D4))
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00D4).map(\.connection), [.wired, .bluetooth])
    }

    /// Its Bluetooth tests passed battery and, the second time, DPI. No light dimmed.
    func testBasiliskMobileBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00D5), .bluetooth)
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x068E, productID: 0x00D5))
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00D5))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00D5))
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x00D5), "DPI passed")
        XCTAssertFalse(RazerDevices.supportsStageEditing(pid: 0x00D5))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00D5), [.lighting])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00D5), RazerDevices.maxDPI(pid: 0x00D4))
        XCTAssertEqual(RazerDevices.canCharge(pid: 0x00D5), RazerDevices.canCharge(pid: 0x00D4))
        XCTAssertEqual(RazerDevices.effects(pid: 0x00D5), RazerDevices.effects(pid: 0x00D4))
        XCTAssertEqual(RazerDevices.model(pid: 0x00D5), RazerDevices.model(pid: 0x00D4), "one mouse")
    }

    /// An AA-cell mouse has nothing to charge, so the poll skips that read.
    func testAACellMiceCannotCharge() {
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x00B4), "Naga V2 HyperSpeed")
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x00B8), "Viper V3 HyperSpeed")
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x0062), "Atheris")
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x00B9), "Basilisk V3 X HyperSpeed")
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x0083), "Basilisk X HyperSpeed")
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x00E0), "Orochi V2")
        XCTAssertTrue(RazerDevices.canCharge(pid: 0x00CF), "the HyperFlux V2 has no cable but charges")
        XCTAssertTrue(RazerDevices.canCharge(pid: 0x00DB))
        XCTAssertTrue(RazerDevices.canCharge(pid: 0x9999), "unknown models still ask")
    }

    /// A Bluetooth link with something its read-only test can still confirm keeps its test,
    /// even when the rest needs another link. And a model not on record always has one.
    func testNothingToRunHereOnlyWhenATestHereCanConfirmNothing() {
        let mixed = RazerDevices.LinkAsk(support: .unknown, here: [.battery], elsewhere: [.dpi], links: [],
                                         unknownModel: false)
        XCTAssertFalse(mixed.nothingToRunHere, "the battery can still be read here")
        XCTAssertTrue(mixed.needsReport)
        let unknown = RazerDevices.ask(pid: 0xFFFE)
        XCTAssertFalse(unknown.nothingToRunHere)
        XCTAssertTrue(unknown.needsReport)
        XCTAssertTrue(RazerDevices.ask(pid: 0x00DB).nothingToRunHere, "fully supported")
        XCTAssertFalse(RazerDevices.ask(pid: 0x00DB).needsReport, "and every link verified")
    }

    /// The Orochi V2 passed everything over its dongle and runs on one AA or AAA cell.
    func testOrochiV2() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00E0), .wirelessDongle)
        XCTAssertEqual(RazerDevices.support(pid: 0x00E0), .full)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00E0))
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x00E0), "AA cell, no charging read")
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00E0))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00E0), [.lighting])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00E0), 18000)
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00E0), [],
                       "no cable, and Bluetooth DPI passed on 0x0095")
    }

    /// The Orochi V2's other dongle id passed the same steps.
    func testOrochiV2OtherDongle() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x0094), .wirelessDongle)
        XCTAssertEqual(RazerDevices.support(pid: 0x0094), .full)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x0094))
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x0094), "AA cell, no charging read")
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0094))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x0094), [.lighting])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0094), 18000)
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0094), [],
                       "no cable, and Bluetooth DPI passed on 0x0095")
    }

    /// The Mamba 2015 on its dock passed battery, DPI and polling. Lighting failed.
    func testMamba2015Wireless() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x0045), .wirelessDongle)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x0045))
        XCTAssertTrue(RazerDevices.canCharge(pid: 0x0045), "the dock charges it")
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0045))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0045), 16000)
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0045), [.init(connection: .wired, missing: [.lighting])])
    }

    /// On its cable the Mamba 2015 did the same as on its dock.
    func testMamba2015Wired() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x0044), .wired)
        XCTAssertTrue(RazerDevices.isCable(0x0044, ofDongle: 0x0045))
        XCTAssertEqual(RazerDevices.support(pid: 0x0044), .partly(works: [.battery, .dpi, .polling], missing: [.lighting]))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0044))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0044), RazerDevices.maxDPI(pid: 0x0045))
        XCTAssertEqual(RazerDevices.model(pid: 0x0044), RazerDevices.model(pid: 0x0045), "one mouse")
    }

    /// The Mamba HyperFlux runs on its mat's power: no battery, but everything else passed.
    func testMambaHyperFlux() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x0068), .wired)
        XCTAssertFalse(RazerDevices.hasBattery(pid: 0x0068))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x0068), [.battery], "the mat answers 0% and charging")
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0068))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0068), 16000)
        XCTAssertEqual(RazerDevices.support(pid: 0x0068), .full)
        XCTAssertFalse(RazerDevices.ask(pid: 0x0068).needsReport)
    }

    /// A mouse is no longer asked about polling once reports pass it, whichever command it
    /// takes. The Basilisk V4 HyperSpeed dongle has its own; its lighting still waits.
    func testVerifiedPollingIsNotAskedAbout() {
        let ask = RazerDevices.ask(pid: 0x00EA)
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00EA), [.lighting])
        XCTAssertEqual(ask.here, [.lighting])
        XCTAssertTrue(ask.needsReport, "its lighting")
        XCTAssertEqual(RazerDevices.support(pid: 0x00EA), .partly(works: [.battery, .dpi, .polling], missing: [.lighting]))
        // The classic command.
        XCTAssertEqual(RazerDevices.ask(pid: 0x0039).here, [], "Orochi 2013")
        XCTAssertEqual(RazerDevices.support(pid: 0x0039), .full)
    }

    /// Bluetooth tests passed battery and DPI. The red reached only the logo, so lighting waits.
    /// Its dongle and cable have confirmed everything.
    func testNagaV3ProBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00E9), .bluetooth)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00E9))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00E9), "hidden until its Bluetooth lighting is checked")
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00E9), [.lighting])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00E9), RazerDevices.maxDPI(pid: 0x00E8))
        XCTAssertEqual(RazerDevices.support(pid: 0x00E9), .partly(works: [.battery, .dpi], missing: [.lighting]))
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x00E9))
        XCTAssertTrue(RazerDevices.ask(pid: 0x00E9).needsReport, "its lighting")
        XCTAssertEqual(RazerDevices.ask(pid: 0x00E9).here, [.lighting])
    }

    /// Its Bluetooth test passed everything there is to test on that link.
    func testDeathAdderV2ProBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x008E), .bluetooth)
        XCTAssertEqual(RazerDevices.support(pid: 0x008E), .full)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x008E))
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x008E))
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x008E))
        XCTAssertEqual(RazerDevices.confirmedBrightnessLeds(pid: 0x008E), [Razer.logoLed])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x008E), RazerDevices.maxDPI(pid: 0x007D))
        XCTAssertEqual(RazerDevices.model(pid: 0x008E), RazerDevices.model(pid: 0x007D), "one mouse")
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x1532, productID: 0x008E))
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x008E), "verified on every link")
    }

    /// Its Bluetooth test passed DPI. The battery it read was wrong and its lights weren't tried.
    func testNagaV2ProBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00A9), .bluetooth)
        XCTAssertEqual(RazerDevices.support(pid: 0x00A9), .partly(works: [.dpi], missing: [.battery, .lighting]))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00A9))
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x00A9))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00A9), RazerDevices.maxDPI(pid: 0x00A8))
        XCTAssertEqual(RazerDevices.model(pid: 0x00A9), RazerDevices.model(pid: 0x00A8), "one mouse")
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x068E, productID: 0x00A9))
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00A8),
                       [RazerDevices.LinkToTest(connection: .bluetooth, missing: [.battery, .lighting])])
    }

    /// Its Bluetooth test passed battery and DPI. Its one light wasn't tried.
    func testBasiliskV4HyperSpeedBluetooth() {
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00EC))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00EC), [.lighting])
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x00EC))
    }

    /// Bluetooth tests confirmed the battery on these, and none has lights. DPI passed later on
    /// the Naga V2 HyperSpeed and the Basilisk X HyperSpeed; the Pro Click's still waits.
    func testBluetoothRowsWithoutLights() {
        for (pid, dongle) in [(0x00B5, 0x00B4), (0x0082, 0x0083), (0x0076, 0x0077)] {
            XCTAssertEqual(RazerDevices.connection(pid: pid), .bluetooth)
            XCTAssertTrue(RazerDevices.hasBattery(pid: pid))
            XCTAssertFalse(RazerDevices.hasLighting(pid: pid))
            XCTAssertFalse(RazerDevices.supportsStageEditing(pid: pid))
            XCTAssertEqual(RazerDevices.maxDPI(pid: pid), RazerDevices.maxDPI(pid: dongle))
            XCTAssertEqual(RazerDevices.canCharge(pid: pid), RazerDevices.canCharge(pid: dongle))
            XCTAssertEqual(RazerDevices.notOnMouse(pid: pid), RazerDevices.notOnMouse(pid: dongle))
            XCTAssertEqual(RazerDevices.model(pid: pid), RazerDevices.model(pid: dongle), "one mouse")
        }
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0076), [.dpi], "no lights to test")
        XCTAssertFalse(RazerDevices.writesDPI(pid: 0x0076))
        for pid in [0x00B5, 0x0082] {
            XCTAssertEqual(RazerDevices.support(pid: pid), .full, "DPI passed, no lights to test")
            XCTAssertTrue(RazerDevices.writesDPI(pid: pid))
            XCTAssertFalse(RazerDevices.needsReport(pid: pid), "verified on every link")
        }
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x068E, productID: 0x00E4))
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x1532, productID: 0x0095))
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x1532, productID: 0x0082))
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x1532, productID: 0x0076))
        for pid in [0x00AC, 0x00B5] {
            XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x068E, productID: pid))
        }
    }

    /// Bluetooth links first seen on 0.13.0 (2026-12-17) and 0.15.0 (the plain Pro Click V2,
    /// 2026-12-28). Both Pro Clicks passed battery and DPI, but no light dimmed, so lighting
    /// waits. The DeathAdder has no lights, and two later tests passed its DPI.
    func testBluetoothRowsFromDecember() {
        for (pid, dongle) in [(0x00C9, 0x00C8), (0x00D2, 0x00D1), (0x009D, 0x009C)] {
            XCTAssertEqual(RazerDevices.connection(pid: pid), .bluetooth, String(format: "0x%04X", pid))
            XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x068E, productID: pid))
            XCTAssertTrue(RazerDevices.hasBattery(pid: pid))
            XCTAssertFalse(RazerDevices.hasLighting(pid: pid))
            XCTAssertFalse(RazerDevices.supportsStageEditing(pid: pid))
            XCTAssertEqual(RazerDevices.maxDPI(pid: pid), RazerDevices.maxDPI(pid: dongle))
            XCTAssertEqual(RazerDevices.canCharge(pid: pid), RazerDevices.canCharge(pid: dongle))
            XCTAssertEqual(RazerDevices.model(pid: pid), RazerDevices.model(pid: dongle), "one mouse")
        }
        XCTAssertEqual(HIDDevice.classifyBluetoothMouse(vendorID: 0x068E, productID: 0x00C9, name: "PCV2 Ver"),
                       HIDDevice.BluetoothMouse(name: "PCV2 Ver", controllablePID: 0x00C9))
        XCTAssertEqual(HIDDevice.classifyBluetoothMouse(vendorID: 0x068E, productID: 0x00D2, name: "PCV2"),
                       HIDDevice.BluetoothMouse(name: "PCV2", controllablePID: 0x00D2))
        for pid in [0x00C9, 0x00D2] {
            XCTAssertEqual(RazerDevices.unverified(pid: pid), [.lighting])
            XCTAssertTrue(RazerDevices.writesDPI(pid: pid), "DPI passed")
        }
        XCTAssertNotEqual(RazerDevices.model(pid: 0x00D2), RazerDevices.model(pid: 0x00C9), "two mice")
        XCTAssertEqual(RazerDevices.unverified(pid: 0x009D), [], "no lights to test")
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x009D), "two DPI passes")
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x009D), [.lighting])
    }

    /// Its Bluetooth test passed battery and DPI, and it has no lights. It keeps the USB vendor id.
    func testProClickMiniBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x009B), .bluetooth)
        XCTAssertEqual(HIDDevice.classifyBluetoothMouse(vendorID: 0x1532, productID: 0x009B, name: "ProClickM"),
                       HIDDevice.BluetoothMouse(name: "ProClickM", controllablePID: 0x009B))
        XCTAssertEqual(RazerDevices.support(pid: 0x009B), .full)
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x009B))
        XCTAssertFalse(RazerDevices.supportsStageEditing(pid: 0x009B))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x009B), RazerDevices.maxDPI(pid: 0x009A))
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x009B), "AA cells")
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x009B), [.lighting])
        XCTAssertEqual(RazerDevices.model(pid: 0x009B), RazerDevices.model(pid: 0x009A), "one mouse")
        XCTAssertNotEqual(RazerDevices.model(pid: 0x009B), RazerDevices.model(pid: 0x0076), "not the Pro Click")
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x009A), "verified on every link")
    }

    /// Two Bluetooth tests passed DPI on the Orochi V2 that keeps the USB vendor id, so the app
    /// writes it there. Its battery is confirmed too, and it has no lights.
    func testOrochiV2BluetoothDPIVerified() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x0095), .bluetooth)
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0095), [])
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x0095))
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x0095), "two DPI passes")
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x0095))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0095))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x0095), [.lighting])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0095), RazerDevices.maxDPI(pid: 0x0094))
        XCTAssertEqual(RazerDevices.canCharge(pid: 0x0095), RazerDevices.canCharge(pid: 0x0094))
    }

    /// The Orochi V2 on Razer's Bluetooth vendor id, next to its newer dongle (0x00E0). Its
    /// tests passed battery only: no lights, and DPI was skipped.
    func testOrochiV2BluetoothOnItsNewerId() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00E1), .bluetooth)
        XCTAssertTrue(RazerDevices.isBluetoothModel(vendorID: 0x068E, productID: 0x00E1))
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00E1))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00E1))
        XCTAssertFalse(RazerDevices.writesDPI(pid: 0x00E1), "DPI was skipped")
        XCTAssertFalse(RazerDevices.supportsStageEditing(pid: 0x00E1))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00E1), [.dpi], "no lights to test")
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00E1), RazerDevices.maxDPI(pid: 0x00E0))
        XCTAssertEqual(RazerDevices.canCharge(pid: 0x00E1), RazerDevices.canCharge(pid: 0x00E0))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00E1), RazerDevices.notOnMouse(pid: 0x00E0))
        XCTAssertEqual(RazerDevices.model(pid: 0x00E1), RazerDevices.model(pid: 0x00E0), "one mouse")
        XCTAssertEqual(RazerDevices.model(pid: 0x00E1), RazerDevices.model(pid: 0x0095))
    }

    /// Their Bluetooth tests passed battery and DPI. The red wasn't tried, so lighting waits.
    func testBasiliskProsBluetooth() {
        for (pid, dongle) in [(0x00E4, 0x00E3), (0x00AC, 0x00AB)] {
            XCTAssertEqual(RazerDevices.connection(pid: pid), .bluetooth)
            XCTAssertTrue(RazerDevices.hasBattery(pid: pid))
            XCTAssertTrue(RazerDevices.writesDPI(pid: pid))
            XCTAssertFalse(RazerDevices.hasLighting(pid: pid))
            XCTAssertEqual(RazerDevices.unverified(pid: pid), [.lighting])
            XCTAssertFalse(RazerDevices.supportsStageEditing(pid: pid))
            XCTAssertEqual(RazerDevices.maxDPI(pid: pid), RazerDevices.maxDPI(pid: dongle))
            XCTAssertEqual(RazerDevices.model(pid: pid), RazerDevices.model(pid: dongle))
        }
    }

    /// Its Bluetooth test passed battery and DPI. The red wasn't tried, so lighting waits.
    func testNagaProBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x0092), .bluetooth)
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0092))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0092), [.lighting])
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x0092))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0092), RazerDevices.maxDPI(pid: 0x0090))
        XCTAssertTrue(RazerDevices.hasSideKeypad(pid: 0x0092))
    }

    /// Its Bluetooth tests passed battery and DPI. The colour reached only the logo, so lighting
    /// waits. Its dongle has confirmed everything.
    func testCobraProBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00B1), .bluetooth)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00B1))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00B1), "hidden until the colour reaches every light")
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00B1), [.lighting])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00B1), RazerDevices.maxDPI(pid: 0x00B0))
        XCTAssertEqual(RazerDevices.support(pid: 0x00B1), .partly(works: [.battery, .dpi], missing: [.lighting]))
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x00B1))
        XCTAssertTrue(RazerDevices.ask(pid: 0x00B1).needsReport, "a Bluetooth test can still confirm its lighting")
        XCTAssertEqual(RazerDevices.ask(pid: 0x00B1).here, [.lighting])
    }

    /// Over Bluetooth the battery is confirmed. DPI and lighting wait for a Bluetooth test with
    /// its checks, which set them the way the app does there.
    func testBasiliskV3Pro35KBluetooth() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00CE), .bluetooth)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00CE))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00CE), "hidden, as on its cable")
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00CE), [.dpi, .lighting])
        XCTAssertFalse(RazerDevices.supportsStageEditing(pid: 0x00CE))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00CE), RazerDevices.maxDPI(pid: 0x00CC))
        XCTAssertEqual(RazerDevices.support(pid: 0x00CE), .partly(works: [.battery], missing: [.dpi, .lighting]),
                       "polling never counts as working over Bluetooth")
        XCTAssertEqual(RazerDevices.askable([.battery, .dpi, .polling, .lighting], on: .bluetooth),
                       [.battery, .dpi, .lighting], "the Bluetooth checks set DPI and lighting, never the polling rate")
        let ask = RazerDevices.ask(pid: 0x00CE)
        XCTAssertEqual(ask.elsewhere, [])
        XCTAssertEqual(ask.here, [.dpi, .lighting])
        XCTAssertFalse(ask.nothingToRunHere)
        XCTAssertTrue(ask.needsReport, "a Bluetooth test with its checks can confirm both")
        XCTAssertEqual(RazerDevices.ask(pid: 0x00E3).elsewhere, [], "a USB test checks its own link")
        XCTAssertFalse(RazerDevices.writesDPI(pid: 0x00CE), "nobody has set its DPI over Bluetooth")
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x00BA), "the V3 X's Bluetooth DPI is verified")
        XCTAssertTrue(RazerDevices.writesDPI(pid: 0x00E3), "over USB an unverified DPI is still offered")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00CE).map(\.connection), [],
                       "its cable and dongle have confirmed everything, so it asks for neither")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00CC).filter { $0.connection == .bluetooth },
                       [.init(connection: .bluetooth, missing: [.dpi, .lighting])],
                       "the cable is sent to the Bluetooth test, whose checks can confirm both")
    }

    /// The Basilisk V4 HyperSpeed's dongle refuses polling_rate2 but takes its own command
    /// (k4ton, #55), so its picker shows again. Its cable takes polling_rate2.
    func testAProfileRateFitsTheBasiliskV4HyperSpeedDongle() {
        XCTAssertEqual(RazerDevices.profilePollingRate(250, pid: 0x00EA), 125, "a cable profile's 250 Hz")
        XCTAssertEqual(RazerDevices.profilePollingRate(500, pid: 0x00EA), 500)
        XCTAssertEqual(RazerDevices.profilePollingRate(8000, pid: 0x00EA), 1000)
        XCTAssertEqual(RazerDevices.profilePollingRate(250, pid: 0x00EB), 250, "the cable takes 250")
        XCTAssertEqual(RazerDevices.profilePollingRate(250, pid: 0x00DB), 250, "a classic mouse may read 250")
        XCTAssertEqual(RazerDevices.profilePollingRate(8000, pid: 0x00DB), 1000)
    }

    func testBasiliskV4HyperSpeedDongleHasAPollingPicker() {
        XCTAssertFalse(RazerDevices.ignoresPollingWrites(pid: 0x00EA))
        XCTAssertFalse(RazerDevices.ignoresPollingWrites(pid: 0x00EB))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00EA)?.contains(.polling), false, "four reports passed it")
    }

    /// The Viper V3 HyperSpeed has no lighting and a 26K sensor. Its firmware echoes DPI writes
    /// far above that, so only the registry keeps the slider honest.
    func testViperV3HyperSpeedCapabilities() {
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x00B8))
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00B8))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00B8))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00B8), 26000)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00B8), .wirelessDongle)
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00B8), [], "an AA-cell mouse has no cable mode")
    }

    /// The Viper V4 Pro on its cable: no lighting, and polling verified with polling_rate2
    /// (the classic command is refused).
    func testViperV4ProWiredCapabilities() {
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00E5), [])
        XCTAssertTrue(RazerDevices.usesPollingRate2(pid: 0x00E5))
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00E5))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00E5))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00E5), 45000)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00E5), .wired)
    }

    /// From the November reports: the other link of the Viper V4 Pro and Basilisk V4
    /// HyperSpeed, and four mice new to the registry.
    func testNovemberReportedMice() {
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00E6), [], "its dongle's polling passed since")
        XCTAssertEqual(RazerDevices.support(pid: 0x00E6), .full)
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00EB), [], "the cable's polling passed since")
        for pid in [0x00E6, 0x00EB] {
            XCTAssertTrue(RazerDevices.hasBattery(pid: pid))
            XCTAssertFalse(RazerDevices.hasLighting(pid: pid))
        }
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00E6), 45000)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00E6), .wirelessDongle)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00EB), .wired)
        // Both links of both mice have passed polling since. The V4 HyperSpeed still names its
        // dongle and Bluetooth rows, whose lighting waits.
        let bluetooth = RazerDevices.LinkToTest(connection: .bluetooth, missing: [.lighting])
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00E6), [], "the Viper V4 Pro has no Bluetooth row")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00EA), [bluetooth])
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00EB),
                       [.init(connection: .wirelessDongle, missing: [.lighting]), bluetooth])

        // Pro Click V2: effects only, like the Vertical. The red step landed on both links.
        for pid in [0x00D0, 0x00D1] {
            XCTAssertEqual(RazerDevices.unverified(pid: pid), [], String(format: "0x%04X", pid))
            XCTAssertTrue(RazerDevices.hasLighting(pid: pid), "its owner says it has lights")
            XCTAssertFalse(RazerDevices.hasBrightness(pid: pid), "every group refuses brightness")
            XCTAssertEqual(RazerDevices.info(pid: pid)?.notOnMouse, [])
            XCTAssertEqual(RazerDevices.effectLeds(pid: pid), [Razer.zeroLed, Razer.underglowLed])
        }
        // Naga Trinity: passes on slot 1, misses on slot 2 and beside Razer's software. Lighting
        // is offered, on the slot in use and each zone, but the test still asks about it.
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0067), [.lighting])
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0067))
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x0067), [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.leftSideLed])
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x00D1).map(\.connection), [.bluetooth],
                       "dongle and cable verified, Bluetooth lighting waits")

        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x00A8), "Naga V2 Pro on its dongle")
        XCTAssertEqual(RazerDevices.connection(pid: 0x00A8), .wirelessDongle)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00A8))
        XCTAssertEqual(RazerDevices.info(pid: 0x00A8)?.extraBrightnessLeds, [Razer.backlightLed])
        XCTAssertEqual(RazerDevices.model(pid: 0x00A8), RazerDevices.model(pid: 0x00A7), "one mouse")
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00A8), RazerDevices.maxDPI(pid: 0x00A7))
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x00A7), "Naga V2 Pro")
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00A7))
        XCTAssertEqual(RazerDevices.info(pid: 0x00A7)?.extraBrightnessLeds, [Razer.backlightLed])

        XCTAssertEqual(RazerDevices.unverified(pid: 0x0034), [.lighting], "Taipan: its light refuses these commands")
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0034))
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0034), [], "wired only, no battery")
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0034), 8200)

        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00CC), 35000)
        XCTAssertEqual(RazerDevices.info(pid: 0x00CC)?.extraBrightnessLeds, [Razer.scrollLed])

        // Every report answered on 0x1f, for standard and lighting commands alike.
        for pid in [0x00E6, 0x00EB, 0x00D1, 0x00A7, 0x0034, 0x00CC] {
            XCTAssertEqual(RazerDevices.transactionId(pid: pid, commandClass: 0x04, commandId: 0x05), 0x1f, String(pid, radix: 16))
            XCTAssertEqual(RazerDevices.transactionId(pid: pid, commandClass: 0x0F, commandId: 0x04), 0x1f, String(pid, radix: 16))
        }
    }

    /// The models that answer the classic polling command with "not supported" take
    /// polling_rate2.
    func testPollingRate2Models() {
        for pid in [0x00A4, 0x00F1, 0x00EB, 0x00E3, 0x00E2, 0x00E5, 0x00E6, 0x0091, 0x00B2] {
            XCTAssertTrue(RazerDevices.usesPollingRate2(pid: pid), String(pid, radix: 16))
            XCTAssertEqual(RazerDevices.pollingCommand(pid: pid), .rate2, String(pid, radix: 16))
        }
        // The Basilisk V4 HyperSpeed's dongle refuses polling_rate2 too, and takes its own
        // command. Its cable stays on polling_rate2, which two reports passed.
        XCTAssertFalse(RazerDevices.usesPollingRate2(pid: 0x00EA))
        XCTAssertEqual(RazerDevices.pollingCommand(pid: 0x00EA), .basiliskV4HyperSpeed)
        XCTAssertEqual(RazerDevices.pollingCommand(pid: 0x00DB), .classic)
        XCTAssertEqual(RazerDevices.pollingCommand(pid: 0x9999), .classic)
        XCTAssertEqual(RazerDevices.pollingCommand(pid: nil), .classic)
        XCTAssertFalse(RazerDevices.usesPollingRate2(pid: 0x00DB))
        XCTAssertFalse(RazerDevices.usesPollingRate2(pid: 0x9999), "unknown models still try it")
    }

    /// What the polling picker offers: the classic three, or polling_rate2 rates up to the
    /// row's top rate.
    func testPollingRates() {
        XCTAssertEqual(RazerDevices.pollingRates(pid: 0x00DB), [125, 500, 1000], "Cobra HyperSpeed")
        XCTAssertEqual(RazerDevices.pollingRates(pid: nil), [125, 500, 1000])
        XCTAssertEqual(RazerDevices.pollingRates(pid: 0x00EA), [125, 500, 1000], "Basilisk V4 HyperSpeed")
        XCTAssertEqual(RazerDevices.pollingRates(pid: 0x00EB), [125, 250, 500, 1000], "Basilisk V4 HyperSpeed (Wired)")
        for pid in [0x00E2, 0x00E3, 0x00E5, 0x00E6, 0x0091, 0x00B2] {
            XCTAssertEqual(RazerDevices.pollingRates(pid: pid), [125, 250, 500, 1000, 2000, 4000, 8000], String(pid, radix: 16))
        }
        XCTAssertEqual(RazerDevices.maxPollingRate(pid: 0x00DB), 1000)
        XCTAssertEqual(RazerDevices.maxPollingRate(pid: 0x9999), 1000, "unknown")
        XCTAssertFalse(RazerDevices.known.contains { !$0.usesPollingRate2 && $0.maxPollingRate != 1000 },
                       "only a polling_rate2 mouse goes past 1000 Hz")
    }

    /// The popover's chips: 250 Hz joins a classic mouse read at it, a polling_rate2 mouse has
    /// it already, and rates from 2000 up read as "2K" so seven chips fit.
    func testPollingPickerChips() {
        XCTAssertEqual(PopoverView.pollRates(pid: 0x00DB, showsQuarter: false), [125, 500, 1000])
        XCTAssertEqual(PopoverView.pollRates(pid: 0x00DB, showsQuarter: true), [125, 250, 500, 1000])
        XCTAssertEqual(PopoverView.pollRates(pid: 0x00EB, showsQuarter: true), [125, 250, 500, 1000], "no second 250")
        XCTAssertEqual(PopoverView.pollRates(pid: 0x00E5, showsQuarter: false).map(PopoverView.pollChipTitle),
                       ["125", "250", "500", "1000", "2K", "4K", "8K"])
    }

    /// The reports of 2026-11-09 to 11-18.
    func testMiceFromTheNovemberEighteenReports() {
        for pid in [0x00BF, 0x009E, 0x0039] {
            XCTAssertEqual(RazerDevices.support(pid: pid), .full, String(format: "0x%04X", pid))
        }
        XCTAssertEqual(RazerDevices.connection(pid: 0x00BF), .wirelessDongle)
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00BF), [.lighting], "DeathAdder V4 Pro has no LEDs")
        XCTAssertFalse(RazerDevices.usesPollingRate2(pid: 0x00BF), "the classic command passed, as on its cable")
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x009E), [.lighting])
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x009E))
        // Lighting: its third report saw the dim and the red, two passes to one.
        XCTAssertEqual(RazerDevices.unverified(pid: 0x008C), [])
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x008C))
        XCTAssertEqual(RazerDevices.connection(pid: 0x0086), .wired)
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x0064), [.battery])
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x008C), [.battery])
    }

    /// Records what `MouseController.writeDPI` sends.
    private final class DPITransport: RazerTransport {
        let productID: Int
        let productName = "Test", locationID = 0, isBluetooth = false
        var sent: [RazerReport] = []
        init(_ pid: Int) { productID = pid }
        func sendWithRetry(_ report: RazerReport) throws -> RazerReport { sent.append(report); return report }
        func close() {}
    }

    /// The Naga Epic, from the 2026-12-07 report: the one mouse on the one-byte DPI command.
    @MainActor func testNagaEpic() throws {
        XCTAssertEqual(RazerDevices.unverified(pid: 0x001F), [.dpi, .lighting])
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x001F))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x001F))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x001F), 5600)
        XCTAssertEqual(RazerDevices.connection(pid: 0x001F), .wired)
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x001F).map(\.connection), [.wirelessDongle], "its dock")
        // The report passed battery and polling on 0x1f; OpenRazer sends the DPI pair on 0xFF.
        func id(_ commandClass: UInt8, _ command: UInt8) -> UInt8 {
            RazerDevices.transactionId(pid: 0x001F, commandClass: commandClass, commandId: command)
        }
        XCTAssertEqual([id(0x07, 0x80), id(0x00, 0x05), id(0x04, 0x01), id(0x04, 0x81)], [0x1f, 0x1f, 0xff, 0xff])
        XCTAssertEqual(RazerDevices.known.filter(\.usesOneByteDPI).map(\.pid), [0x001F])
        XCTAssertFalse(RazerDevices.usesOneByteDPI(pid: 0x9999))
        XCTAssertEqual(PopoverView.defaultStages(maxDPI: 5600), [400, 800, 1600, 3200], "no preset past its maximum")
        XCTAssertEqual(PopoverView.defaultStages(maxDPI: 6400), [400, 800, 1600, 3200, 6400])

        // What the slider and profiles send, and what they then show.
        let naga = DPITransport(0x001F)
        XCTAssertEqual(try MouseController.writeDPI(800, to: naga), 800)
        XCTAssertEqual(try MouseController.writeDPI(1234, to: naga), 1218)
        XCTAssertEqual(try MouseController.writeDPI(5612, to: naga), 5612, "a top DPI it reported goes back as it was")
        XCTAssertEqual(naga.sent.last?.arguments[0], 212)
        XCTAssertEqual(naga.sent.map(\.commandId), [0x01, 0x01, 0x01])
        let cobra = DPITransport(0x00DB)
        XCTAssertEqual(try MouseController.writeDPI(1234, to: cobra), 1234)
        XCTAssertEqual(cobra.sent.map { $0.serialized() }, [RazerCommands.setDPI(x: 1234, y: 1234).serialized()])
    }

    /// The Mamba Wireless on its cable: lighting missed on slot 2 (2026-11-28), then passed on
    /// slot 1 (2026-12-09), then on slot 2 with writes naming it (2026-12-15).
    func testMambaWirelessCable() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x0073), .wired)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x0073))
        XCTAssertEqual(RazerDevices.support(pid: 0x0073), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0073))
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x0073), [0x00, 0x04, 0x01])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0073), [Razer.logoLed, Razer.scrollLed])
        XCTAssertTrue(RazerDevices.testsInActiveSlot.contains(0x0073))
        XCTAssertTrue(RazerDevices.lightsInActiveSlot.contains(0x0073))
        XCTAssertFalse(RazerDevices.dpiInActiveSlot.contains(0x0073), "its DPI passed with VARSTORE")
        // Its receiver passed the same, on both slots.
        XCTAssertEqual(RazerDevices.connection(pid: 0x0072), .wirelessDongle)
        XCTAssertEqual(RazerDevices.support(pid: 0x0072), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0072))
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0072), [Razer.logoLed, Razer.scrollLed])
        XCTAssertTrue(RazerDevices.testsInActiveSlot.contains(0x0072))
        XCTAssertTrue(RazerDevices.lightsInActiveSlot.contains(0x0072))
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0073), [])
    }

    /// The reports of 2026-11-11 and 11-12.
    func testMiceFromTheNovemberElevenAndTwelveReports() {
        for pid in [0x008A, 0x009A, 0x007C, 0x00BE] {
            XCTAssertEqual(RazerDevices.support(pid: pid), .full, String(format: "0x%04X", pid))
        }
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x007C), "DeathAdder V2 Pro: lighting on the cable too")
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x008A))
        XCTAssertFalse(RazerDevices.hasBattery(pid: 0x008A))
        XCTAssertFalse(RazerDevices.canCharge(pid: 0x009A), "Pro Click Mini runs on AA cells")
        XCTAssertEqual(RazerDevices.connection(pid: 0x009A), .wirelessDongle)
        // DeathAdder V4 Pro: the classic polling command that passed, until polling_rate2 has.
        XCTAssertFalse(RazerDevices.usesPollingRate2(pid: 0x00BE))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00BE), [.lighting])
    }

    /// The reports of 2026-11-18 to 11-20, most from 0.10.0.
    func testMiceFromTheMidNovemberReports() {
        // Polling confirmed with polling_rate2.
        for pid in [0x0091, 0x00E2, 0x00E3, 0x00A4] {
            XCTAssertEqual(RazerDevices.support(pid: pid), .full, String(format: "0x%04X", pid))
            XCTAssertTrue(RazerDevices.usesPollingRate2(pid: pid))
        }
        XCTAssertEqual(RazerDevices.maxPollingRate(pid: 0x00A4), 8000, "the Mouse Dock Pro read 8000 Hz")
        // DeathAdder Essential (2018): brightness on its green light, no colours.
        XCTAssertEqual(RazerDevices.support(pid: 0x006E), .full)
        XCTAssertTrue(RazerDevices.fixedColor(pid: 0x006E))
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x006E), [Razer.logoLed, Razer.scrollLed])
        XCTAssertEqual(RazerDevices.support(pid: 0x0071), .full, "the White Edition: DPI, polling and its white light")
        // Mamba Elite and Basilisk Essential.
        XCTAssertEqual(RazerDevices.support(pid: 0x006C), .full, "0.11.0 dimmed and reddened every zone, sides too")
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x006C))
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x006C),
                       [Razer.logoLed, Razer.scrollLed, Razer.leftSideLed, Razer.rightSideLed], "the slider reaches the side strips")
        XCTAssertEqual(RazerDevices.support(pid: 0x0065), .full, "X read back every write; Y is always 0")
        XCTAssertTrue(RazerDevices.singleAxisDPI(pid: 0x0065))
        XCTAssertFalse(RazerDevices.singleAxisDPI(pid: 0x008D))
        XCTAssertFalse(RazerDevices.supportsUSBStageEditing(pid: 0x0065), "its button keeps its own stages")
        XCTAssertTrue(RazerDevices.supportsUSBStageEditing(pid: 0x008D))
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0065))
        // Naga Left Handed Edition: everything passed.
        XCTAssertEqual(RazerDevices.support(pid: 0x008D), .full)
        XCTAssertFalse(RazerDevices.usesPollingRate2(pid: 0x008D))
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x008D), [Razer.logoLed, Razer.scrollLed])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x008D), 20000)
        // Viper V4 Pro: the cable passed polling; the dongle passed three times after two fails.
        XCTAssertEqual(RazerDevices.support(pid: 0x00E5), .full)
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00E6), [])
        XCTAssertFalse(RazerDevices.ignoresPollingWrites(pid: 0x00E6), "the picker shows")
        XCTAssertFalse(RazerDevices.ignoresPollingWrites(pid: 0x00E5))
        XCTAssertFalse(RazerDevices.ask(pid: 0x00E6).needsReport, "nothing left to test on the dongle")
        // The Joro is a keyboard, so it's never taken for the mouse.
        XCTAssertEqual(RazerAccessories.info(pid: 0x02CD)?.kind, .keyboard)
        XCTAssertNil(RazerDevices.info(pid: 0x02CD))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0088), [.lighting], "Basilisk Ultimate: colour didn't show")
    }

    /// The Basilisk V3 verified on its cable, with both lit zones on the brightness slider.
    func testBasiliskV3Verified() {
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x0099))
        XCTAssertFalse(RazerDevices.hasBattery(pid: 0x0099))
        XCTAssertEqual(RazerDevices.info(pid: 0x0099)?.extraBrightnessLeds, [Razer.scrollLed])
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x0099), RazerDevices.effectLeds(pid: 0x00CB), "as the V3 35K")
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0099), [Razer.logoLed, Razer.scrollLed, Razer.underglowLed])
        XCTAssertEqual(RazerDevices.confirmedBrightnessLeds(pid: 0x0099), [Razer.logoLed, Razer.scrollLed],
                       "no report has dimmed the underglow yet, so a refusal there can't fail the slider")
        XCTAssertEqual(DeviceProbe.zoneGroups(pid: 0x0099).map(\.name), ["UNDERGLOW"], "the device test dims it too")
        XCTAssertEqual(RazerDevices.linksToTest(besides: 0x0099), [], "wired only, nothing else to ask for")
    }

    /// The DeathAdder Essential: wired, no battery, and a green-only light whose brightness is
    /// all there is to verify. Nothing left to ask its owners for.
    func testDeathAdderEssential() {
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x0098))
        XCTAssertFalse(RazerDevices.needsReport(pid: 0x0098))
        XCTAssertFalse(RazerDevices.hasBattery(pid: 0x0098))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0098), 6400)
        XCTAssertEqual(RazerDevices.connection(pid: 0x0098), .wired)
        XCTAssertTrue(RazerDevices.fixedColor(pid: 0x0098), "green only: brightness, no colours")
        // The older Essentials use 0xFF, as OpenRazer has it. The 2018 one is verified now,
        // with a green-only light, and so is the White Edition, with a white-only one.
        for pid in [0x006E, 0x0071] {
            XCTAssertEqual(RazerDevices.transactionId(pid: pid, commandClass: 0x04, commandId: 0x05), 0xff)
        }
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0071), [])
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0071))
        XCTAssertTrue(RazerDevices.fixedColor(pid: 0x0071), "white only: brightness, no colours")
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0071), [Razer.logoLed, Razer.scrollLed])
        XCTAssertTrue(RazerDevices.fixedColor(pid: 0x006E))
    }

    func testConnectionKind() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00DB), .wirelessDongle)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00DA), .wired)
        XCTAssertEqual(RazerDevices.connection(pid: 0x0099), .wired) // Basilisk V3: wired-only
        XCTAssertEqual(RazerDevices.connection(pid: 0x00DC), .bluetooth)
        XCTAssertNil(RazerDevices.connection(pid: 0x9999), "unknown models show the neutral USB chip")
        XCTAssertNil(RazerDevices.connection(pid: nil))
    }

    /// Bluetooth PIDs come from Razer's Bluetooth vendor id (0x068E), USB ones from 0x1532,
    /// but the registry is keyed by PID alone. A clash would hand one model's capabilities
    /// to the other, so keep every row's PID unique.
    func testPIDsAreUnique() {
        let pids = RazerDevices.known.map(\.pid)
        XCTAssertEqual(pids.count, Set(pids).count)
    }

    /// The Bluetooth Cobra HyperSpeed is the same mouse as the dongle one: same LED for
    /// brightness (verified over BLE: LOGO answers, SCROLL refuses) and same discharge curve.
    func testBluetoothCobraHyperSpeed() {
        XCTAssertEqual(RazerDevices.bluetoothPIDs, [0x0076, 0x0082, 0x008E, 0x0092, 0x0095, 0x009B, 0x009D, 0x00A9, 0x00AC, 0x00B1, 0x00B5, 0x00BA, 0x00C9, 0x00CE, 0x00D2, 0x00D5, 0x00DC, 0x00E1, 0x00E4, 0x00E9, 0x00EC])
        XCTAssertEqual(RazerDevices.bluetoothModelNames, ["Razer Cobra HyperSpeed", "Razer Basilisk V3 X HyperSpeed",
                                                          "Razer Naga V2 HyperSpeed", "Razer Orochi V2", "Razer Basilisk X HyperSpeed",
                                                          "Razer DeathAdder V2 X HyperSpeed", "Razer DeathAdder V2 Pro",
                                                          "Razer Pro Click Mini"],
                       "user-facing text names the model, not the link")
        XCTAssertEqual(RazerDevices.brightnessLed(pid: 0x00DC), Razer.logoLed)
        XCTAssertEqual(RazerDevices.dischargeCurveModelKey(pid: 0x00DC),
                       RazerDevices.dischargeCurveModelKey(pid: 0x00DB))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00DC), RazerDevices.maxDPI(pid: 0x00DB))
    }

    /// OpenRazer lists both Viper Ultimate PIDs for `device_idle_time` and `charge_low_threshold`
    /// (razermouse_driver.c), with transaction id 0xFF for all four commands, which is the row's
    /// own id: no override is needed. The flags go only to rows whose PID was checked there.
    func testViperUltimateTakesIdleTimeAndLowBatteryThreshold() {
        for pid in [0x007B, 0x007A] {
            XCTAssertTrue(RazerDevices.supportsIdleTime(pid: pid), String(pid, radix: 16))
            XCTAssertTrue(RazerDevices.supportsLowBatteryThreshold(pid: pid), String(pid, radix: 16))
            for (cls, id) in [(UInt8(0x07), UInt8(0x03)), (0x07, 0x83), (0x07, 0x01), (0x07, 0x81)] {
                XCTAssertEqual(RazerDevices.transactionId(pid: pid, commandClass: cls, commandId: id), 0xFF,
                               "\(String(pid, radix: 16)) \(cls)/\(id)")
            }
        }
        XCTAssertTrue(RazerDevices.fullySupported(pid: 0x007B), "unchanged: nothing here is a report")
    }

    func testNoOtherRowClaimsThePowerSettingsYet() {
        let withIdle = RazerDevices.known.filter(\.supportsIdleTime).map(\.pid).sorted()
        let withThreshold = RazerDevices.known.filter(\.supportsLowBatteryThreshold).map(\.pid).sorted()
        XCTAssertEqual(withIdle, [0x007A, 0x007B])
        XCTAssertEqual(withThreshold, [0x007A, 0x007B])
        // Bluetooth has its own sleep command, and a mouse OpenRazer doesn't list has neither.
        for pid in [0x00DC, 0x00BA, 0x0039, 0x0071, 0x9999] {
            XCTAssertFalse(RazerDevices.supportsIdleTime(pid: pid), String(pid, radix: 16))
            XCTAssertFalse(RazerDevices.supportsLowBatteryThreshold(pid: pid), String(pid, radix: 16))
        }
    }

    func testBluetoothBasiliskHyperSpeed() {
        XCTAssertEqual(RazerDevices.connection(pid: 0x00BA), .bluetooth)
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x00BA))
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00BA))
        XCTAssertEqual(RazerDevices.brightnessLed(pid: 0x00BA), Razer.scrollLed)
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00BA), 18000)
        XCTAssertTrue(RazerDevices.supportsDpiButtonBinding(pid: 0x00BA))
        XCTAssertTrue(RazerDevices.supportsSleepTimeout(pid: 0x00BA))
        XCTAssertTrue(RazerDevices.supportsStageEditing(pid: 0x00BA))
        XCTAssertTrue(RazerDevices.supportsDpiButtonBinding(pid: 0x00DC),
                      "the Cobra's DPI button, entry 0x60, seen taking F20 on hardware")
        XCTAssertTrue(RazerDevices.hasMultiFunctionTrigger(pid: 0x00BA))
        XCTAssertTrue(RazerDevices.hasMultiFunctionTrigger(pid: 0x00B9), "nor does its dongle send the trigger")
        XCTAssertFalse(RemapView.multiFunctionTriggerExplanation(bluetooth: false).contains("Bluetooth"),
                       "the dongle's note says nothing of Bluetooth")
        XCTAssertTrue(RemapView.multiFunctionTriggerExplanation(bluetooth: false).contains("Synapse"),
                      "it can be remapped once Synapse has set it to a normal button, as the README says")
        XCTAssertFalse(RazerDevices.hasMultiFunctionTrigger(pid: 0x00DC), "the Basilisk's note isn't the Cobra's")
        XCTAssertFalse(RazerDevices.supportsSleepTimeout(pid: 0x00DC))
        XCTAssertFalse(RazerDevices.supportsStageEditing(pid: 0x00DC))
        XCTAssertTrue(RazerDevices.verifiesBrightnessWrite(pid: 0x00BA))
        XCTAssertFalse(RazerDevices.verifiesBrightnessWrite(pid: 0x00DC),
                       "the Cobra's brightness isn't read back after writing")
    }

    func testCapabilityDefaultsForUnknownModels() {
        // Unknown mice are assumed full-featured so the app still attempts controls.
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x9999))
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x9999))
        XCTAssertFalse(RazerDevices.fullySupported(pid: 0x9999))
        XCTAssertNil(RazerDevices.dischargeCurveModelKey(pid: 0x9999))
    }

    func testSilhouetteMapping() {
        XCTAssertEqual(RazerDevices.silhouette(pid: 0x00DB), .cobraPro)
        XCTAssertEqual(RazerDevices.silhouette(pid: 0x0062), .atheris)
        XCTAssertEqual(RazerDevices.silhouette(pid: 0x9999), .cobra) // unknown → generic body
        XCTAssertEqual(RazerDevices.silhouette(pid: nil), .cobra)
    }

    func testProfileSummaryOmitsEmptyEffect() {
        // Profiles saved on lighting-less mice store an empty effect — the summary must not
        // show a lighting mode the mouse can't have.
        var p = MouseProfile(name: "A", dpi: 1600, pollRate: 1000, brightness: 100,
                             effect: "", color: RGB(r: 0, g: 0, b: 0), buttonMappings: [:])
        XCTAssertEqual(p.summary(), "1600 DPI · 1000 Hz")
        XCTAssertEqual(p.summary(showsPollRate: false), "1600 DPI")
        XCTAssertEqual(p.lightingEffect, .off, "empty effect degrades to off on apply")
        p.effect = LightingEffect.wave.rawValue
        XCTAssertEqual(p.summary(), "1600 DPI · 1000 Hz · Wave")
    }

    func testLightingEffectRawValuesAreFrozen() {
        // Raw values are persisted in saved profiles — renaming a case orphans user data.
        XCTAssertEqual(LightingEffect.staticColor.rawValue, "Static")
        XCTAssertEqual(LightingEffect.breathing.rawValue, "Breathing")
        XCTAssertEqual(LightingEffect.spectrum.rawValue, "Spectrum")
        XCTAssertEqual(LightingEffect.wave.rawValue, "Wave")
        XCTAssertEqual(LightingEffect.off.rawValue, "Off")
    }

    /// The Lancehead Tournament Edition (#139): first from OpenRazer, then a report on 0x1f
    /// passed DPI and polling. A second report showed the effect reaching every zone.
    func testLanceheadTournamentEdition() {
        let pid = 0x0060
        XCTAssertEqual(RazerDevices.info(pid: pid)?.name, "Razer Lancehead Tournament Edition")
        for (commandClass, commandId, what) in [(0x04, 0x05, "DPI"), (0x00, 0x85, "polling"), (0x0F, 0x04, "brightness"),
                                                (0x04, 0x06, "stages write"), (0x04, 0x86, "stages read")] {
            XCTAssertEqual(RazerDevices.transactionId(pid: pid, commandClass: UInt8(commandClass), commandId: UInt8(commandId)), 0x1f, what)
        }
        XCTAssertFalse(RazerDevices.hasBattery(pid: pid))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: pid), [.battery])
        XCTAssertTrue(RazerDevices.hasLighting(pid: pid), "the effect reached the side strips too")
        XCTAssertEqual(RazerDevices.unverified(pid: pid), [])
        XCTAssertEqual(RazerDevices.confirmedBrightnessLeds(pid: pid), [Razer.logoLed, Razer.scrollLed])
        XCTAssertEqual(RazerDevices.maxDPI(pid: pid), 16000)
        XCTAssertEqual(RazerDevices.connection(pid: pid), .wired)
        XCTAssertTrue(RazerDevices.guessesProtocol(pid: pid), "OpenRazer says 0x3f, so a silent one is still searched")
    }

    /// The reports of 2026-11-20 to 11-23.
    func testMiceFromTheLateNovemberReports() {
        // Naga Classic Edition: everything passed, LOGO and SCROLL dim.
        XCTAssertEqual(RazerDevices.support(pid: 0x0093), .full)
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0093), [Razer.logoLed, Razer.scrollLed])
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x0093), [.battery])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x0093), 16000)
        // DeathAdder Elite: lighting passed, on LOGO and SCROLL.
        XCTAssertEqual(RazerDevices.support(pid: 0x005C), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x005C))
        XCTAssertFalse(RazerDevices.fixedColor(pid: 0x005C), "the red showed")
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x005C), [Razer.logoLed, Razer.scrollLed])
        // Basilisk V3 Pro 35K Phantom Green Edition: OpenRazer's cable id, lighting two passes to one miss.
        XCTAssertEqual(RazerDevices.connection(pid: 0x00D6), .wired)
        XCTAssertEqual(RazerDevices.support(pid: 0x00D6), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00D6))
        XCTAssertEqual(RazerDevices.confirmedBrightnessLeds(pid: 0x00D6), RazerDevices.confirmedBrightnessLeds(pid: 0x00CC))
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00D6), RazerDevices.brightnessLeds(pid: 0x00CC))
    }

    /// The reports of 2026-11-23 and 11-24.
    func testMiceFromTheNovemberTwentyFourthReports() {
        // Basilisk V3 35K: new, everything passed on the cable.
        XCTAssertEqual(RazerDevices.support(pid: 0x00CB), .full)
        XCTAssertEqual(RazerDevices.connection(pid: 0x00CB), .wired)
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x00CB), [.battery])
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00CB), 35000)
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00CB).prefix(2), [Razer.logoLed, Razer.scrollLed])
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x00CB), RazerDevices.effectLeds(pid: 0x00CC), "as the V3 Pro 35K")
        XCTAssertEqual(RazerDevices.transactionId(pid: 0x00CB, commandClass: 0x04, commandId: 0x86), 0x1f,
                       "its stage table answers on 0x1f, unlike the Basilisk V3's")
        // Basilisk: lighting passed twice.
        XCTAssertEqual(RazerDevices.support(pid: 0x0064), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0064))
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x0064), [.battery])
        // Naga X: passed once the test reached its side light (2026-12-15). It has no logo, so
        // the slider moves the scroll wheel and the side grid. (The Mamba Elite's
        // lighting passed on 0.11.0, see testMiceFromTheMidNovemberReports; its zones stay below.)
        XCTAssertEqual(RazerDevices.support(pid: 0x0096), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0096))
        XCTAssertEqual(RazerDevices.confirmedBrightnessLeds(pid: 0x0096), [Razer.scrollLed, Razer.leftSideLed])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0096), [Razer.scrollLed, Razer.leftSideLed])
        XCTAssertEqual(DeviceProbe.effectZoneGroups(effectLeds: RazerDevices.effectLeds(pid: 0x006C)).map(\.name),
                       ["RIGHT_SIDE", "LEFT_SIDE"])
        XCTAssertEqual(DeviceProbe.effectZoneGroups(effectLeds: RazerDevices.effectLeds(pid: 0x0096)).map(\.name),
                       ["LEFT_SIDE"])
        // Basilisk Ultimate over the dongle: one pass and one fail on 0.10.0, still hidden.
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0088))
    }

    /// The reports of 2026-11-24 and 11-25.
    func testMiceFromTheNovemberTwentyFifthReports() {
        // Basilisk Ultimate on the cable: the per-zone red reached every zone.
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x0086))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0086), [])
        XCTAssertEqual(RazerDevices.connection(pid: 0x0086), .wired)
        XCTAssertEqual(RazerDevices.info(pid: 0x0086)?.extraBrightnessLeds, [Razer.scrollLed])
        // Its dongle still waits.
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x0088))
    }

    func testMiceFromTheNovemberThirtiethReports() {
        // Basilisk V3 Pro 35K cable: the first report that dims the underglow passed.
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00CC))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00CC), [])
        // Pro Click V2 Vertical: red on 0x00 alone didn't show over spectrum, so effects
        // go to 0x0A too, on the cable and the dongle. Passes since verify both.
        for pid in [0x00C7, 0x00C8] {
            XCTAssertEqual(RazerDevices.effectLeds(pid: pid), [Razer.zeroLed, Razer.underglowLed])
            XCTAssertEqual(RazerDevices.unverified(pid: pid), [])
        }
    }

    /// The reports of 2026-12-06 and 12-07.
    func testMiceFromTheDecemberSeventhReports() {
        // Cobra Pro cable: two full passes. The slider moves the scroll wheel too, on both links.
        XCTAssertEqual(RazerDevices.support(pid: 0x00AF), .full)
        for pid in [0x00AF, 0x00B0] {
            XCTAssertEqual(RazerDevices.brightnessLeds(pid: pid), [Razer.logoLed, Razer.scrollLed])
        }
        // Phantom Green 35K dongle: new, the cable's zones, lighting still to confirm.
        XCTAssertEqual(RazerDevices.connection(pid: 0x00D7), .wirelessDongle)
        XCTAssertEqual(RazerDevices.unverified(pid: 0x00D7), [.lighting])
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x00D7))
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x00D7), RazerDevices.effectLeds(pid: 0x00D6))
        XCTAssertTrue(RazerDevices.isCable(0x00D6, ofDongle: 0x00D7))
        // Basilisk Ultimate dongle: missed on slot 3, so its test goes to the slot in use. The
        // app's own lighting doesn't.
        XCTAssertTrue(RazerDevices.testsInActiveSlot.contains(0x0088))
        XCTAssertFalse(RazerDevices.lightsInActiveSlot.contains(0x0088))
        XCTAssertEqual(RazerDevices.unverified(pid: 0x0088), [.lighting])
    }

    func testMiceFromTheDecemberFifthReports() {
        // Cobra Pro dongle: three passes of battery, DPI and polling, two of lighting.
        XCTAssertEqual(RazerDevices.support(pid: 0x00B0), .full)
        XCTAssertTrue(RazerDevices.hasLighting(pid: 0x00B0))
        XCTAssertEqual(RazerDevices.maxDPI(pid: 0x00B0), 30000, "the 45000 echo doesn't raise it")
        // Viper Mini Signature Edition dongle: same as its cable, no lighting.
        XCTAssertEqual(RazerDevices.support(pid: 0x009F), .full)
        XCTAssertEqual(RazerDevices.notOnMouse(pid: 0x009F), [.lighting])
        XCTAssertTrue(RazerDevices.hasBattery(pid: 0x009F))
        XCTAssertFalse(RazerDevices.hasLighting(pid: 0x009F))
    }

    /// Only a mouse whose id is a guess gets searched: one not on record, or on record with
    /// nothing shown working. A verified row is left alone.
    func testGuessesProtocol() {
        XCTAssertTrue(RazerDevices.guessesProtocol(pid: 0x9999), "not on record")
        XCTAssertTrue(RazerDevices.guessesProtocol(pid: 0x00D3), "Basilisk Mobile (Wired): nothing verified")
        XCTAssertFalse(RazerDevices.guessesProtocol(pid: 0x00DB), "Cobra HyperSpeed")
        XCTAssertTrue(RazerDevices.guessesProtocol(pid: 0x0060), "Lancehead TE: verified, but its id may differ")
        XCTAssertFalse(RazerDevices.guessesProtocol(pid: 0x0046), "Mamba TE: DPI and polling verified")
    }

    /// Which silent mice get the interface search: every guess, and a verified mouse on a
    /// cable, which doesn't sleep. Not a verified wireless one, where silence means asleep.
    func testSearchesInterfaces() {
        XCTAssertTrue(RazerDevices.searchesInterfaces(pid: 0x9999), "not on record")
        XCTAssertTrue(RazerDevices.searchesInterfaces(pid: 0x00D3), "Basilisk Mobile (Wired): nothing verified")
        XCTAssertTrue(RazerDevices.searchesInterfaces(pid: 0x0099), "Basilisk V3: verified, but one answered only on its fourth interface")
        XCTAssertFalse(RazerDevices.guessesProtocol(pid: 0x0099), "its id stays: only the interface is searched")
        XCTAssertTrue(RazerDevices.searchesInterfaces(pid: 0x00E7), "Naga V3 Pro (Wired), a wireless mouse's cable")
        XCTAssertFalse(RazerDevices.searchesInterfaces(pid: 0x00E8), "Naga V3 Pro (Wireless): silence means asleep")
        XCTAssertFalse(RazerDevices.searchesInterfaces(pid: 0x00DB), "Cobra HyperSpeed dongle")
    }

    /// A learned id replaces only the id it stands in for, on its own interface, so a
    /// row's per-command split survives, and stops applying once the row is verified.
    func testLearnedTransactionId() {
        defer { RazerDevices.forgetLearnedTransactionIds() }
        let link: UInt64 = 7, other: UInt64 = 8
        XCTAssertNil(RazerDevices.learnedTransactionId(link: link))
        RazerDevices.learnTransactionId(0xff, replacing: 0x1f, link: link)
        XCTAssertEqual(RazerDevices.transactionId(pid: 0x9999, commandClass: 0x04, commandId: 0x05, link: link), 0xff)
        XCTAssertEqual(RazerDevices.transactionId(pid: 0x9999, commandClass: 0x0F, commandId: 0x04, link: link), 0xff)
        XCTAssertEqual(RazerDevices.transactionId(pid: 0x9999, commandClass: 0x04, commandId: 0x05, link: other), 0x1f,
                       "a second mouse of the model keeps its own")
        XCTAssertEqual(RazerDevices.transactionId(pid: 0x9999, commandClass: 0x04, commandId: 0x05), 0x1f, "no link, the row")
        // A verified row's ids are known to work: a learned id doesn't touch them.
        RazerDevices.learnTransactionId(0x3f, replacing: 0x1f, link: 9)
        XCTAssertEqual(RazerDevices.transactionId(pid: 0x00DB, commandClass: 0x00, commandId: 0x81, link: 9), 0x1f)
        // Unless its id may differ: a Lancehead TE that answered 0x3f keeps it.
        XCTAssertEqual(RazerDevices.transactionId(pid: 0x0060, commandClass: 0x04, commandId: 0x05, link: 9), 0x3f)
        // Unplugged interfaces are dropped.
        RazerDevices.learnTransactionId(0x3f, replacing: 0x1f, link: other)
        RazerDevices.forgetLearnedTransactionIds(keeping: [other])
        XCTAssertNil(RazerDevices.learnedTransactionId(link: link))
        XCTAssertNotNil(RazerDevices.learnedTransactionId(link: other))
    }

    // MARK: Effect zones

    /// The effect bytes per zone: class 0x0F, id 0x02, the zone in args[1], and otherwise
    /// exactly what a ZERO_LED write carries.
    func testEffectGoesToEveryZoneOfTheModel() {
        let red = RGB(r: 0xFF, g: 0x00, b: 0x00)
        let basiliskUltimate = RazerCommands.effect(.staticColor, color: red,
                                                    leds: RazerDevices.effectLeds(pid: 0x0086))
        XCTAssertEqual(basiliskUltimate.map { $0.arguments[1] }, [0x00, 0x04, 0x01, 0x11, 0x10])
        for report in basiliskUltimate {
            XCTAssertEqual(report.commandClass, 0x0F)
            XCTAssertEqual(report.commandId, 0x02)
            XCTAssertEqual(report.dataSize, 0x09)
            XCTAssertEqual(Array(report.arguments[0...8]),
                           [Razer.varstore, report.arguments[1], 0x01, 0x00, 0x00, 0x01, 0xFF, 0x00, 0x00])
        }
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x007B), [0x00, 0x04], "Viper Ultimate: logo")
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x0064), [0x00, 0x04, 0x01], "Basilisk: logo, scroll")
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x008C), [0x00, 0x04], "DeathAdder V2 Mini: logo")
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x00CC), [0x00, 0x04, 0x01, 0x0A], "V3 Pro 35K")
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x0088), [0x00, 0x04, 0x01, 0x11, 0x10, 0x0A],
                       "Basilisk Ultimate dongle: its zone read answered on 0x0A too")
        XCTAssertEqual(RazerDevices.effectLeds(pid: 0x0060), [0x00, 0x04, 0x01, 0x11, 0x10], "Lancehead TE")
    }

    func testEveryZoneGetsTheSameEffectBytes() {
        for effect in LightingEffect.allCases {
            let color = RGB(r: 0x44, g: 0xD6, b: 0x2C)
            let zones = RazerCommands.effect(effect, color: color, leds: [0x00, 0x04, 0x01], waveSpeed: 0x30)
            for report in zones {
                let expected = RazerCommands.effect(effect, color: color, led: report.arguments[1], waveSpeed: 0x30)
                XCTAssertEqual(report.serialized(), expected.serialized(), "\(effect) on \(report.arguments[1])")
                var asZero = report
                asZero.arguments[1] = 0x00
                XCTAssertEqual(asZero.serialized(), RazerCommands.effect(effect, color: color, waveSpeed: 0x30).serialized(),
                               "\(effect): only the zone byte differs from ZERO_LED")
            }
        }
    }

    /// A mouse that isn't listed is sent exactly what it was sent before: one ZERO_LED write.
    func testUnlistedMiceKeepTheOneZeroLedWrite() {
        let color = RGB(r: 1, g: 2, b: 3)
        for pid in [0x00DB, 0x00AA, 0x0085, 0x9999] {
            XCTAssertEqual(RazerDevices.effectLeds(pid: pid), [Razer.zeroLed])
            let (_, reports) = MouseController.lightingCommand(.staticColor, color: color, waveSpeed: WaveSpeed.standard,
                                                               effects: LightingEffect.allCases,
                                                               leds: RazerDevices.effectLeds(pid: pid))
            XCTAssertEqual(reports.map { $0.serialized() }, [RazerCommands.setStatic(rgb: color).serialized()])
        }
        XCTAssertEqual(RazerDevices.effectLeds(pid: nil), [Razer.zeroLed])
    }

    func testZoneTableKeepsZeroLedFirstAndLeavesBluetoothAlone() {
        for (pid, leds) in RazerDevices.effectZones {
            XCTAssertEqual(leds.first, Razer.zeroLed, String(format: "0x%04X", pid))
            XCTAssertEqual(Set(leds).count, leds.count, "no zone twice")
            XCTAssertFalse(RazerDevices.bluetoothPIDs.contains(pid), "Bluetooth keeps ZERO_LED")
        }
    }

    /// Every table entry belongs to a USB row.
    func testZoneTablePidsHaveRows() {
        for pid in RazerDevices.effectZones.keys {
            let row = RazerDevices.info(pid: pid)
            XCTAssertNotNil(row, String(format: "0x%04X has no row", pid))
            XCTAssertNotEqual(row?.connection, .bluetooth)
        }
    }

    func testLightingWritesEveryZoneInOrder() throws {
        let viper = RecordingTransport(productID: 0x007B)
        let (_, reports) = MouseController.lightingCommand(.wave, color: RGB(r: 0, g: 0, b: 0), waveSpeed: 0x28,
                                                           effects: LightingEffect.allCases,
                                                           leds: RazerDevices.effectLeds(pid: 0x007B))
        try MouseController.writeLighting(reports, to: viper)
        XCTAssertEqual(viper.sent.map { $0.arguments[1] }, [0x00, 0x04])
        XCTAssertEqual(viper.sent.map { $0.arguments[2] }, [0x04, 0x04], "wave on both")
    }

    /// A zone that refuses doesn't stop the rest, and the write counts while one took it.
    func testOneRefusingZoneDoesNotStopTheOthers() throws {
        let leds = RazerDevices.effectLeds(pid: 0x0086)
        let reports = RazerCommands.effect(.staticColor, color: RGB(r: 9, g: 9, b: 9), leds: leds)
        let refusing = RecordingTransport(productID: 0x0086, refuses: Razer.scrollLed)
        XCTAssertNoThrow(try MouseController.writeLighting(reports, to: refusing))
        XCTAssertEqual(refusing.sent.map { $0.arguments[1] }, leds, "every zone still written")

        let single = RecordingTransport(productID: 0x00DB, refuses: Razer.zeroLed)
        XCTAssertThrowsError(try MouseController.writeLighting(
            RazerCommands.effect(.staticColor, color: RGB(r: 9, g: 9, b: 9), leds: [Razer.zeroLed]), to: single),
            "nothing took it: a failed write, as before")
    }
}

extension RazerDevicesTests {
    // MARK: Brightness on the effect zones

    /// The slider reaches every zone an effect lights: the confirmed zones first, then the
    /// effect zones not yet listed, never ZERO_LED and never a zone twice.
    func testBrightnessCoversEveryEffectZone() {
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0088), [0x04, 0x01, 0x11, 0x10, 0x0A])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0086), [0x04, 0x01, 0x11, 0x10])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00CC), [0x04, 0x01, 0x0A], "row's scroll zone once")
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x00CD), [0x04, 0x01, 0x0A])
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x007B), [0x04], "Viper Ultimate: logo already the brightness zone")
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: 0x0060), [0x04, 0x01, 0x11, 0x10])
        for (pid, _) in RazerDevices.effectZones {
            let leds = RazerDevices.brightnessLeds(pid: pid)
            let label = String(format: "0x%04X", pid)
            // A model without brightness (the Pro Click V2 and its Vertical Edition) gets none.
            if !RazerDevices.hasBrightness(pid: pid) {
                XCTAssertEqual(leds, [], label)
                continue
            }
            XCTAssertEqual(leds.first, RazerDevices.brightnessLed(pid: pid), label)
            XCTAssertFalse(leds.contains(Razer.zeroLed), label)
            XCTAssertEqual(Set(leds).count, leds.count, label)
        }
    }

    /// The Cobra HyperSpeed's underglow keeps its own brightness, on every link. The slider has
    /// to write it too, and the lighting test to dim it.
    func testCobraHyperSpeedBrightnessReachesTheUnderglow() throws {
        for pid in [0x00DB, 0x00DA, 0x00DC] {
            let label = String(format: "0x%04X", pid)
            let mouse = RecordingTransport(productID: pid)
            try MouseController.writeBrightness(0, to: mouse)
            XCTAssertEqual(mouse.sent.map { $0.arguments[1] }, [Razer.logoLed, Razer.underglowLed], label)
            XCTAssertEqual(mouse.sent.map { $0.arguments[2] }, [0, 0], label)
            XCTAssertEqual(DeviceProbe.zoneGroups(pid: pid).map(\.name), ["UNDERGLOW"], label)
            XCTAssertEqual(RazerDevices.effectLeds(pid: pid), [Razer.zeroLed], "colour reaches it already: " + label)
        }
        XCTAssertTrue(DeviceProbe.zoneGroups(pid: 0x00B0).isEmpty, "the sweep asks its scroll wheel already")
    }

    /// Mice outside the effect table keep exactly the zones their row gives.
    func testUnlistedMiceKeepTheirBrightnessZones() {
        for pid in [0x00DB, 0x00AA, 0x0085, 0x00E7, 0x00B9, 0x9999] {
            XCTAssertEqual(RazerDevices.brightnessLeds(pid: pid), RazerDevices.confirmedBrightnessLeds(pid: pid),
                           String(format: "0x%04X", pid))
        }
        XCTAssertEqual(RazerDevices.brightnessLeds(pid: nil), [Razer.logoLed])
        let cobra = RecordingTransport(productID: 0x00DB)
        try? MouseController.writeBrightness(0x80, to: cobra)
        XCTAssertEqual(cobra.sent.map { $0.serialized() },
                       [Razer.logoLed, Razer.underglowLed].map { RazerCommands.setBrightness(0x80, led: $0).serialized() },
                       "one write per zone of the row")
    }

    func testBrightnessWriteReachesEveryZoneInOrder() throws {
        let dongle = RecordingTransport(productID: 0x0088)
        try MouseController.writeBrightness(0x40, to: dongle)
        XCTAssertEqual(dongle.sent.map { $0.arguments[1] }, [0x04, 0x01, 0x11, 0x10, 0x0A])
        for report in dongle.sent {
            XCTAssertEqual(report.serialized(), RazerCommands.setBrightness(0x40, led: report.arguments[1]).serialized())
        }
    }

    /// A zone known only from the effect table is best effort. A confirmed zone that
    /// refuses still fails the write.
    func testOnlyConfirmedBrightnessZonesCanFailTheWrite() {
        let underglow = RecordingTransport(productID: 0x0088, refuses: Razer.underglowLed)
        XCTAssertNoThrow(try MouseController.writeBrightness(0x40, to: underglow))
        let side = RecordingTransport(productID: 0x0088, refuses: Razer.leftSideLed)
        XCTAssertNoThrow(try MouseController.writeBrightness(0x40, to: side))
        XCTAssertEqual(side.sent.map { $0.arguments[1] }, [0x04, 0x01, 0x11, 0x10, 0x0A], "the rest still written")

        let logo = RecordingTransport(productID: 0x0088, refuses: Razer.logoLed)
        XCTAssertThrowsError(try MouseController.writeBrightness(0x40, to: logo))
        let naga = RecordingTransport(productID: 0x00E7, refuses: Razer.backlightLed)
        XCTAssertThrowsError(try MouseController.writeBrightness(0x40, to: naga), "row zones keep failing the write")
    }
}

/// Records every report and answers it, or throws for one LED group.
private final class RecordingTransport: RazerTransport {
    let productID: Int
    let productName = "Test mouse"
    let locationID = 1
    let isBluetooth = false
    let refuses: UInt8?
    private(set) var sent: [RazerReport] = []

    init(productID: Int, refuses: UInt8? = nil) {
        self.productID = productID
        self.refuses = refuses
    }

    func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
        sent.append(report)
        if report.arguments[1] == refuses { throw HIDDevice.HIDError.commandFailed }
        return report
    }

    func close() {}
}
