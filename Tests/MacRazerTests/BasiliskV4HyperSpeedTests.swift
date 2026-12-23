// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The Basilisk V4 HyperSpeed's own polling command, 00:0E / 00:8E (openrazer/openrazer#2959).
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
}
