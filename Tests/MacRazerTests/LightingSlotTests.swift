// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The app's own lighting on a Naga Trinity goes to the onboard slot in use. Two of its
/// reports had slot 2 active, and writes to slot 1 were acked while nothing changed.
final class LightingSlotTests: XCTestCase {
    private final class SlotTransport: RazerTransport {
        let productID: Int
        let productName = "Test"
        let locationID = 0
        let isBluetooth = false
        private let slotRead: Result<UInt8, HIDDevice.HIDError>
        private(set) var sent: [RazerReport] = []

        private let refusesBrightness: Set<UInt8>

        init(productID: Int, slotRead: Result<UInt8, HIDDevice.HIDError>, refusesBrightness: Set<UInt8> = []) {
            self.productID = productID
            self.slotRead = slotRead
            self.refusesBrightness = refusesBrightness
        }

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            sent.append(report)
            if report.commandClass == 0x0F, report.commandId == 0x04, refusesBrightness.contains(report.arguments[1]) {
                throw HIDDevice.HIDError.commandFailed
            }
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            if report.commandClass == 0x05, report.commandId == 0x84 { reply.arguments[0] = try slotRead.get() }
            return reply
        }
        func close() {}

        var lighting: [RazerReport] { sent.filter { $0.commandClass == 0x0F } }
    }

    private let trinity = 0x0067
    private var red: [RazerReport] {
        RazerCommands.effect(.staticColor, color: RGB(r: 255, g: 0, b: 0),
                             leds: RazerDevices.effectLeds(pid: trinity), waveSpeed: 0x28)
    }

    func testBrightnessAndEffectsGoToTheSlotInUse() throws {
        let mouse = SlotTransport(productID: trinity, slotRead: .success(2))
        try MouseController.writeBrightness(128, to: mouse)
        try MouseController.writeLighting(red, to: mouse)
        XCTAssertEqual(mouse.lighting.count, RazerDevices.brightnessLeds(pid: trinity).count + red.count)
        XCTAssertTrue(mouse.lighting.allSatisfy { $0.arguments[0] == 2 })
        XCTAssertEqual(mouse.lighting.suffix(red.count).map { Array($0.arguments.dropFirst()) },
                       red.map { Array($0.arguments.dropFirst()) }, "only the slot changes")
    }

    /// Its lighting follows the slot in use, on both links. Its DPI doesn't (`DPISlotTests`).
    func testMambaWirelessLightingFollowsTheSlot() throws {
        for pid in [0x0072, 0x0073] {
            let mouse = SlotTransport(productID: pid, slotRead: .success(2))
            try MouseController.writeBrightness(128, to: mouse)
            XCTAssertEqual(mouse.lighting.map { Array($0.arguments.prefix(2)) }, [[2, Razer.logoLed], [2, Razer.scrollLed]])
        }
    }

    /// The Basilisk V3's slider reaches the underglow, on the slot in use. Nobody has seen the
    /// mouse take brightness there, so a refusal mustn't fail the logo and wheel.
    func testBasiliskV3DimsItsUnderglowToo() throws {
        for refused: Set<UInt8> in [[], [Razer.underglowLed]] {
            let mouse = SlotTransport(productID: 0x0099, slotRead: .success(3), refusesBrightness: refused)
            try MouseController.writeBrightness(0, to: mouse)
            XCTAssertEqual(mouse.lighting.map { Array($0.arguments.prefix(3)) },
                           [[3, Razer.logoLed, 0], [3, Razer.scrollLed, 0], [3, Razer.underglowLed, 0]])
        }
        let logo = SlotTransport(productID: 0x0099, slotRead: .success(1), refusesBrightness: [Razer.logoLed])
        XCTAssertThrowsError(try MouseController.writeBrightness(0, to: logo), "a confirmed light still counts")
    }

    func testARefusedOrOddSlotReadMeansSlotOne() throws {
        for answer: Result<UInt8, HIDDevice.HIDError> in [.failure(.notSupported), .failure(.commandFailed), .success(0)] {
            let mouse = SlotTransport(productID: trinity, slotRead: answer)
            try MouseController.writeLighting(red, to: mouse)
            XCTAssertTrue(mouse.lighting.allSatisfy { $0.arguments[0] == Razer.varstore })
        }
    }

    /// A guess at slot 1 here would be acked and change nothing, with no failure to show.
    func testALostLinkFailsTheWrite() {
        let mouse = SlotTransport(productID: trinity, slotRead: .failure(.timeout))
        XCTAssertThrowsError(try MouseController.writeBrightness(128, to: mouse))
        XCTAssertThrowsError(try MouseController.writeLighting(red, to: mouse))
        XCTAssertTrue(mouse.lighting.isEmpty)
    }

    func testOtherMiceAreNotAskedForTheirSlot() throws {
        let mouse = SlotTransport(productID: 0x00DB, slotRead: .success(2))
        try MouseController.writeBrightness(128, to: mouse)
        XCTAssertTrue(mouse.sent.allSatisfy { $0.commandClass == 0x0F && $0.arguments[0] == Razer.varstore })
    }

    /// A model whose lighting follows the slot must have a test that does too.
    func testTheDeviceTestFollowsTheSameSlot() {
        XCTAssertEqual(RazerDevices.lightsInActiveSlot, [trinity, 0x0072, 0x0073, 0x0099, 0x00EA])
        XCTAssertTrue(RazerDevices.lightsInActiveSlot.isSubset(of: RazerDevices.testsInActiveSlot))
        XCTAssertTrue(RazerDevices.dpiInActiveSlot.isSubset(of: RazerDevices.testsInActiveSlot))
    }
}
