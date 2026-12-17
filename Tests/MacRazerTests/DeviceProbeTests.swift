// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// `DeviceProbe` is what the CLI probes run on, and what the in-app device test will run on.
/// These drive it with a fake mouse that records every command and answers the way the real
/// protocol does, so the probes' commands, order and decoding are pinned without hardware.
final class DeviceProbeTests: XCTestCase {
    func testBatteryReadsTheLevelByte() throws {
        let mouse = FakeMouse()
        mouse.answers(RazerCommands.getBatteryLevel()) { $0[1] = 217 }
        let battery = try DeviceProbe.battery(mouse)
        XCTAssertEqual(battery.value, 217, "the level is args[1]; args[0] is the var-store echo")
        XCTAssertEqual(battery.response.status, RazerStatus.successful.rawValue)
        XCTAssertEqual(mouse.calls, [.retried(0x07, 0x80, attempts: DeviceProbe.attempts)])
    }

    func testADPIWriteIsConfirmedByTheReadBackNotTheAcknowledgement() throws {
        let mouse = FakeMouse()
        let check = try DeviceProbe.writeDPI(mouse, .init(x: 1600, y: 1600))
        XCTAssertTrue(check.confirmed)
        XCTAssertEqual(check.readBack.value, .init(x: 1600, y: 1600))
        XCTAssertEqual(mouse.calls, [.retried(0x04, 0x05, attempts: 3), .retried(0x04, 0x85, attempts: 3)],
                       "write first, then read back")
    }

    func testAMouseThatClampsIsNotConfirmed() throws {
        // A request above the model's ceiling is acknowledged and then stored as the ceiling.
        // Only the read-back shows it, and that difference is how the device test will find
        // a model's real maximum.
        let mouse = FakeMouse()
        mouse.clamp = { write in
            guard write.commandId == 0x05, write.commandClass == 0x04 else { return write }
            return RazerCommands.setDPI(x: 20000, y: 20000)
        }
        let check = try DeviceProbe.writeDPI(mouse, .init(x: 26000, y: 26000))
        XCTAssertEqual(check.setResponse.status, RazerStatus.successful.rawValue)
        XCTAssertFalse(check.confirmed)
        XCTAssertEqual(check.readBack.value, .init(x: 20000, y: 20000))
    }

    /// The Basilisk Essential answers a DPI read with Y always 0. On a row marked single-axis,
    /// a write that X kept is confirmed. A Y that reads back as another number isn't.
    func testASingleAxisMouseIsConfirmedOnX() throws {
        let mouse = FakeMouse()
        mouse.clamp = { write in
            guard write.commandId == 0x05, write.commandClass == 0x04 else { return write }
            var kept = write
            kept.arguments[3] = 0; kept.arguments[4] = 0
            return kept
        }
        let check = try DeviceProbe.writeDPI(mouse, .init(x: 1600, y: 1600))
        XCTAssertEqual(check.readBack.value, .init(x: 1600, y: 0))
        XCTAssertTrue(check.confirmed(singleAxis: true))
        XCTAssertFalse(check.confirmed, "strict for any other mouse, and the CLI")
        XCTAssertFalse(check.confirmed(singleAxis: false), "a two-axis mouse that drops Y fails")

        let changedY = DeviceProbe.WriteCheck(requested: DeviceProbe.DPI(x: 1600, y: 1600),
                                              setResponse: check.setResponse,
                                              readBack: .init(value: .init(x: 1600, y: 800), response: check.setResponse))
        XCTAssertFalse(changedY.confirmed(singleAxis: true), "a Y the mouse changed is not a single-axis 0")
        let changedX = DeviceProbe.WriteCheck(requested: DeviceProbe.DPI(x: 1600, y: 1600),
                                              setResponse: check.setResponse,
                                              readBack: .init(value: .init(x: 1550, y: 0), response: check.setResponse))
        XCTAssertFalse(changedX.confirmed(singleAxis: true))
    }

    func testPollingRateWriteReadsBack() throws {
        let mouse = FakeMouse()
        let check = try DeviceProbe.writePollingRate(mouse, hz: 500)
        XCTAssertTrue(check.confirmed)
        XCTAssertEqual(check.readBack.value, 500)
        XCTAssertEqual(mouse.calls, [.retried(0x00, 0x05, attempts: 3), .retried(0x00, 0x85, attempts: 3)])
    }

    func testAnUnnamedPollingRateReadsAsZero() throws {
        let mouse = FakeMouse()
        var odd = RazerCommands.setPollingRate(1000)
        odd.arguments[0] = 0x03 // not in the protocol table, as a faster model might answer
        mouse.holds(odd)
        XCTAssertEqual(try DeviceProbe.readPollingRate(mouse).value, 0)
    }

    /// 0x04 is 250 Hz: the byte is 1000 over the rate, and a Pro Click V2 Vertical Edition
    /// answered it. It writes back the same way, so a test can put it back.
    func testTwoHundredFiftyHertzReadsAndWrites() throws {
        XCTAssertEqual(RazerCommands.setPollingRate(250).arguments[0], 0x04)
        let mouse = FakeMouse()
        mouse.holds(RazerCommands.setPollingRate(250))
        XCTAssertEqual(try DeviceProbe.readPollingRate(mouse).value, 250)
    }

    func testIdleTimeWriteReadsBack() throws {
        let mouse = FakeMouse()
        let check = try DeviceProbe.writeIdleTime(mouse, seconds: 300)
        XCTAssertTrue(check.confirmed)
        XCTAssertEqual(check.readBack.value, 300)
        XCTAssertEqual(mouse.calls, [.retried(0x07, 0x03, attempts: 3), .retried(0x07, 0x83, attempts: 3)],
                       "write first, then read back")
    }

    func testAnIdleTimeTheMouseChangedIsNotConfirmed() throws {
        let mouse = FakeMouse()
        mouse.clamp = { write in
            write.commandClass == 0x07 && write.commandId == 0x03 ? RazerCommands.setIdleTime(seconds: 120) : write
        }
        let check = try DeviceProbe.writeIdleTime(mouse, seconds: 300)
        XCTAssertEqual(check.setResponse.status, RazerStatus.successful.rawValue)
        XCTAssertEqual(check.readBack.value, 120)
        XCTAssertFalse(check.confirmed)
    }

    func testLowBatteryThresholdWriteReadsBack() throws {
        let mouse = FakeMouse()
        let check = try DeviceProbe.writeLowBatteryThreshold(mouse, percent: 15)
        XCTAssertTrue(check.confirmed)
        XCTAssertEqual(check.readBack.value, 15)
        XCTAssertEqual(check.readBack.response.arguments[0], 0x26)
        XCTAssertEqual(mouse.calls, [.retried(0x07, 0x01, attempts: 3), .retried(0x07, 0x81, attempts: 3)])
    }

    func testPowerReadsAndRefusalsReachTheCaller() throws {
        let mouse = FakeMouse()
        mouse.holds(RazerCommands.setIdleTime(seconds: 600))
        mouse.holds(RazerCommands.setLowBatteryThreshold(percent: 10))
        XCTAssertEqual(try DeviceProbe.readIdleTime(mouse).value, 600)
        XCTAssertEqual(try DeviceProbe.readLowBatteryThreshold(mouse).value, 10)
        mouse.refuse = { $0.commandClass == 0x07 }
        XCTAssertThrowsError(try DeviceProbe.writeIdleTime(mouse, seconds: 300))
        XCTAssertThrowsError(try DeviceProbe.writeLowBatteryThreshold(mouse, percent: 10))
    }

    func testStageWriteReturnsTheTableReadBack() throws {
        let mouse = FakeMouse()
        let write = try DeviceProbe.writeStages(mouse, stages: [400, 800, 1600], activeStage: 1)
        XCTAssertEqual(write.readBack.value.stages, [400, 800, 1600])
        XCTAssertEqual(write.readBack.value.activeByte, 1)
        XCTAssertEqual(mouse.calls, [.retried(0x04, 0x06, attempts: 3), .retried(0x04, 0x86, attempts: 3)])
    }

    func testBrightnessSweepAsksEveryGroupOnceAndKeepsGoingPastRefusals() {
        // The Basilisk V3 X shape: only the scroll wheel answers.
        let mouse = FakeMouse()
        mouse.holds(RazerCommands.setBrightness(0x80, led: Razer.scrollLed))
        mouse.refuse = { $0.commandClass == 0x0F && $0.arguments[1] != Razer.scrollLed }
        let answers = DeviceProbe.brightnessSweep(mouse)

        XCTAssertEqual(answers.map(\.name), ["LOGO", "SCROLL", "ZERO", "BACKLIGHT"])
        XCTAssertEqual(answers.map(\.led), [Razer.logoLed, Razer.scrollLed, Razer.zeroLed, Razer.backlightLed])
        XCTAssertEqual(try answers[1].result.get().value, 0x80)
        for refused in [answers[0], answers[2], answers[3]] {
            XCTAssertThrowsError(try refused.result.get(), refused.name)
        }
        // A refusal is deterministic per model and LED, so the sweep never retries it.
        XCTAssertEqual(mouse.calls, Array(repeating: .once(0x0F, 0x84), count: 4))
    }

    func testABrightnessWriteThatIsRefusedThrows() {
        // Outside the sweep a refusal is a real failure, not a group that doesn't answer.
        let mouse = FakeMouse()
        mouse.refuse = { $0.commandClass == 0x0F }
        XCTAssertThrowsError(try DeviceProbe.writeBrightness(mouse, raw: 8, led: Razer.logoLed))
    }

    func testBrightnessWriteReadsBackTheGroupItWroteTo() throws {
        // SCROLL, not LOGO: the Basilisk V3 X answers only on its scroll wheel, and a read-back
        // that drifted to LOGO would report every write there as failed. The fake keeps each
        // group's brightness separately, so reading the wrong group gets the wrong value.
        let mouse = FakeMouse()
        mouse.holds(RazerCommands.setBrightness(200, led: Razer.logoLed))
        let check = try DeviceProbe.writeBrightness(mouse, raw: 8, led: Razer.scrollLed)
        XCTAssertTrue(check.confirmed)
        XCTAssertEqual(check.readBack.value, 8)
        XCTAssertEqual(mouse.calls, [.retried(0x0F, 0x04, attempts: 3), .retried(0x0F, 0x84, attempts: 3)])
    }

    func testLightingIsSentWithTheUsualRetries() throws {
        let mouse = FakeMouse()
        let red = RazerCommands.setStatic(rgb: RGB(r: 255, g: 0, b: 0))
        let response = try DeviceProbe.applyLighting(mouse, red)
        XCTAssertEqual(response.status, RazerStatus.successful.rawValue)
        XCTAssertEqual(mouse.calls, [.retried(red.commandClass, red.commandId, attempts: 3)])
    }

    func testErrorsReachTheCaller() {
        // The CLI prints them and the device test records them; a probe swallowing one would
        // turn "the mouse refused" into "the mouse said zero".
        let mouse = FakeMouse()
        mouse.refuse = { _ in true }
        XCTAssertThrowsError(try DeviceProbe.battery(mouse))
        XCTAssertThrowsError(try DeviceProbe.readDPI(mouse))
        XCTAssertThrowsError(try DeviceProbe.readPollingRate(mouse))
        XCTAssertThrowsError(try DeviceProbe.readStages(mouse))
    }
}
