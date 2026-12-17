// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The app's own DPI on a Basilisk V3 goes to the onboard slot in use. One on profile 3
/// acked writes to slot 1 and read them back, while the mouse didn't change.
final class DPISlotTests: XCTestCase {
    private final class SlotTransport: RazerTransport {
        let productID: Int
        let productName = "Test"
        let locationID = 0
        let isBluetooth = false
        private let slotRead: Result<UInt8, HIDDevice.HIDError>
        private(set) var sent: [RazerReport] = []

        init(productID: Int, slotRead: Result<UInt8, HIDDevice.HIDError>) {
            self.productID = productID
            self.slotRead = slotRead
        }

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            sent.append(report)
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            if report.commandClass == 0x05, report.commandId == 0x84 { reply.arguments[0] = try slotRead.get() }
            return reply
        }
        func close() {}

        var dpi: [RazerReport] { sent.filter { $0.commandClass == 0x04 } }
    }

    private let basiliskV3 = 0x0099

    private func bytes(_ reports: [RazerReport]) -> [[UInt8]] {
        reports.map { [$0.commandClass, $0.commandId] + Array($0.arguments) }
    }

    func testDPIGoesToTheSlotInUse() throws {
        let mouse = SlotTransport(productID: basiliskV3, slotRead: .success(3))
        XCTAssertEqual(try MouseController.writeDPI(1600, to: mouse), 1600)
        XCTAssertEqual(mouse.dpi.count, 1)
        XCTAssertEqual(mouse.dpi[0].arguments[0], 3)
        XCTAssertEqual(Array(mouse.dpi[0].arguments.dropFirst()),
                       Array(RazerCommands.setDPI(x: 1600, y: 1600).arguments.dropFirst()), "only the slot changes")
    }

    func testOnSlotOneTheBytesAreUnchanged() throws {
        let mouse = SlotTransport(productID: basiliskV3, slotRead: .success(1))
        _ = try MouseController.writeDPI(1600, to: mouse)
        XCTAssertEqual(bytes(mouse.dpi), bytes([RazerCommands.setDPI(x: 1600, y: 1600)]))
    }

    func testARefusedOrOddSlotReadMeansSlotOne() throws {
        for answer: Result<UInt8, HIDDevice.HIDError> in [.failure(.notSupported), .failure(.commandFailed), .success(0)] {
            let mouse = SlotTransport(productID: basiliskV3, slotRead: answer)
            _ = try MouseController.writeDPI(1600, to: mouse)
            XCTAssertEqual(mouse.dpi.map { $0.arguments[0] }, [Razer.varstore])
        }
    }

    /// A guess at slot 1 here would be acked and change nothing, with no failure to show.
    func testALostLinkFailsTheWrite() {
        let mouse = SlotTransport(productID: basiliskV3, slotRead: .failure(.timeout))
        XCTAssertThrowsError(try MouseController.writeDPI(1600, to: mouse))
        XCTAssertTrue(mouse.dpi.isEmpty)
    }

    func testOtherMiceAreNotAskedForTheirSlot() throws {
        for pid in [0x00DB, 0x0067, 0x0072] {
            let mouse = SlotTransport(productID: pid, slotRead: .success(2))
            _ = try MouseController.writeDPI(1600, to: mouse)
            XCTAssertEqual(bytes(mouse.sent), bytes([RazerCommands.setDPI(x: 1600, y: 1600)]), "pid \(pid)")
        }
    }

    func testTheStageTableFollowsTheSlotToo() {
        let set = ActiveSlotChannel.pointed(RazerCommands.setDPIStages([800, 1600], activeStage: 0), at: 3)
        let get = ActiveSlotChannel.pointed(RazerCommands.getDPIStages(), at: 3)
        XCTAssertEqual(set.arguments[0], 3)
        XCTAssertEqual(get.arguments[0], 3)
        XCTAssertEqual(RazerDevices.dpiInActiveSlot, [basiliskV3])
    }
}
