// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The Basilisk X HyperSpeed's DPI button over Bluetooth (0x0082): bound in the mouse's
/// function table and through F20, as on the Basilisk V3 X, from a test report's reads.
final class BasiliskXDpiButtonTests: XCTestCase {
    private let bluetooth = 0x0082
    private let dongle = 0x0083

    /// Entry 0x60 as the mouse sent it, with the bytes the report leaves off.
    private let factoryEntry = Data([0x60, 0x00, 0x06, 0x06, 0x01, 0x01, 0x06, 0x06, 0, 0, 0, 0, 0, 0, 0, 0])

    /// The same entry holding `block`, as the mouse would answer after a write of it.
    private func entry(holding block: [UInt8]) -> Data {
        Data([0x60, 0x00] + zip(block, BLEProtocol.dpiCycleBlock).flatMap { [$0, $1] })
    }

    func testItIsBoundOverBluetoothOnlyAndNeverInDriverMode() {
        XCTAssertEqual(ButtonRemapper.dpiButtonSection(pid: bluetooth, bluetooth: true), .onboardEntry)
        XCTAssertNil(ButtonRemapper.dpiButtonSection(pid: dongle, bluetooth: false))
        XCTAssertNil(RazerDevices.dpiButtonPrivateKeys(pid: bluetooth))
    }

    func testTheReportedEntryReadsAsDpiCycle() throws {
        XCTAssertEqual(try BLEProtocol.parseDpiButtonBinding(factoryEntry), .dpiCycle)
    }

    /// F20 for a media key, then DPI Cycle back: each written once and read back.
    func testAMediaKeyAndDpiCycleAreWrittenAndReadBack() throws {
        var held = factoryEntry
        var writes: [[UInt8]] = []
        for binding in [BLEProtocol.DPIButtonBinding.softwareBridge, .dpiCycle] {
            try BluetoothDevice.writeDpiCycleBinding(binding, activeSlot: { 1 }, read: { held }, write: { payload in
                writes.append(payload)
                held = self.entry(holding: Array(payload[3...]))
            })
            XCTAssertEqual(try BLEProtocol.parseDpiButtonBinding(held), binding)
        }
        XCTAssertEqual(writes, [[0x01, 0x60, 0x00, 0x02, 0x02, 0x00, 0x6F, 0, 0, 0],
                                [0x01, 0x60, 0x00] + BLEProtocol.dpiCycleBlock])
        XCTAssertEqual(held, factoryEntry)
    }
}
