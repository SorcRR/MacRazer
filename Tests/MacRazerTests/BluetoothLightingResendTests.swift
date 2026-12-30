// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// A mouse that forgot its colour as it slept gets it back over Bluetooth.
final class BluetoothLightingResendTests: XCTestCase {
    private final class Mouse: RazerTransport {
        let productID: Int
        let productName = "Test"
        let locationID = 0
        let isBluetooth: Bool
        var asleep = false
        private(set) var colors: [RGB] = []
        private(set) var sent = 0

        init(_ productID: Int = 0x00BA, bluetooth: Bool = true) {
            self.productID = productID
            isBluetooth = bluetooth
        }

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            sent += 1
            if asleep { throw HIDDevice.HIDError.timeout }
            // What Bluetooth has no command for is refused, as `BluetoothDevice` does.
            guard let request = BLEProtocol.request(for: report, stages: nil, pid: productID) else { throw HIDDevice.HIDError.notSupported }
            if report.commandClass == 0x0F, report.commandId == 0x02 {
                let bytes = Array(request.payload.dropFirst(request.key == .staticColor ? 5 : 4))
                colors.append(RGB(r: bytes[0], g: bytes[1], b: bytes[2]))
            }
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            return reply
        }
        func close() {}
    }

    private let purple = RGB(r: 128, g: 0, b: 255)
    private let blue = RGB(r: 0, g: 0, b: 255)
    private var saved: MouseLightingStore.Saved { .init(effect: .staticColor, color: purple) }
    private var resend = BluetoothLightingResend()

    override func setUp() { resend = BluetoothLightingResend() }

    private func answered(_ mouse: Mouse, _ saved: MouseLightingStore.Saved?, dark: Bool = false) -> BluetoothLightingResend.Outcome {
        resend.sync(mouse, saved: saved, occasion: .mouseAnswered, heldDark: dark)
    }
    private func settled(_ mouse: Mouse, dark: Bool = false) -> BluetoothLightingResend.Outcome {
        resend.sync(mouse, saved: saved, occasion: .settled, heldDark: dark)
    }

    func testTheColourGoesOutOnTheFirstAnswerAndOnceMoreAfterSettling() {
        let mouse = Mouse()
        resend.mayBeLost()
        XCTAssertEqual(answered(mouse, saved), .sent)
        XCTAssertEqual(answered(mouse, saved), .nothing, "a poll in between doesn't use up the second send")
        XCTAssertEqual(settled(mouse), .sentAgain)
        XCTAssertEqual(answered(mouse, saved), .nothing)
        XCTAssertEqual(settled(mouse), .nothing)
        XCTAssertEqual(mouse.colors, [purple, purple])
    }

    func testNothingIsSentWithoutAReconnect() {
        let mouse = Mouse()
        XCTAssertEqual(answered(mouse, saved), .nothing)
        XCTAssertEqual(mouse.sent, 0)
    }

    func testOnlyASavedStaticColourIsSent() {
        let others: [MouseLightingStore.Saved?] = [nil, .init(effect: nil, color: purple), .init(effect: .spectrum, color: purple),
                                                   .init(effect: .off, color: purple)]
        for other in others {
            let mouse = Mouse()
            resend.mayBeLost()
            XCTAssertEqual(answered(mouse, other), .nothing)
            XCTAssertEqual(mouse.sent, 0)
            XCTAssertFalse(resend.isDue)
        }
    }

    func testUSBAndMiceWithoutLightingAreLeftAlone() throws {
        let unlit = try XCTUnwrap(RazerDevices.known.first { $0.connection == .bluetooth && !$0.hasLighting }).pid
        for mouse in [Mouse(0x00B9, bluetooth: false), Mouse(unlit)] {
            resend.mayBeLost()
            XCTAssertEqual(answered(mouse, saved), .nothing)
            XCTAssertEqual(mouse.sent, 0)
        }
    }

    func testAFailedSendIsTriedAgainButNotForever() {
        let mouse = Mouse()
        mouse.asleep = true
        resend.mayBeLost()
        XCTAssertEqual(answered(mouse, saved), .failed)
        mouse.asleep = false
        XCTAssertEqual(answered(mouse, saved), .sent)

        mouse.asleep = true
        resend.mayBeLost()
        for _ in 0..<BluetoothLightingResend.maxFailures { XCTAssertEqual(answered(mouse, saved), .failed) }
        XCTAssertEqual(answered(mouse, saved), .nothing)
    }

    func testTheColourWaitsWhileTheLightsAreOffWithTheDisplay() {
        let mouse = Mouse()
        resend.mayBeLost()
        XCTAssertEqual(answered(mouse, saved, dark: true), .nothing)
        XCTAssertEqual(mouse.sent, 0)
        XCTAssertEqual(answered(mouse, saved), .sent)
        XCTAssertEqual(settled(mouse, dark: true), .nothing)
        XCTAssertTrue(resend.isDue, "the second send waits too")
        XCTAssertEqual(answered(mouse, saved), .sent)
    }

    // MARK: - Through the controller

    private func controller(with mouse: Mouse) -> MouseController {
        let suite = "BluetoothLightingResendTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let controller = MouseController()
        controller.lightingStore = MouseLightingStore(defaults: defaults)
        controller.displaySleepLights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        controller.lightingStore.save(effect: .staticColor, color: purple, forDevice: "test")
        controller.openForTesting(mouse, key: "test")
        return controller
    }

    func testTheControllerSendsWhatWasSavedForThisMouse() {
        let mouse = Mouse()
        let controller = controller(with: mouse)
        controller.bluetoothReturnedForTesting()
        XCTAssertEqual(mouse.colors, [purple])
        controller.lightingSettledForTesting()
        XCTAssertEqual(mouse.colors, [purple, purple])
    }

    /// The new colour is on the mouse before it is saved: the old one mustn't follow it.
    func testAColourPickedMeanwhileIsNotOverwritten() {
        let mouse = Mouse()
        let controller = controller(with: mouse)
        controller.bluetoothReturnedForTesting()
        controller.setColor(blue)
        controller.drainForTesting()
        controller.lightingSettledForTesting()
        XCTAssertEqual(mouse.colors, [purple, blue])
    }
}
