// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The Basilisk V3 Pro's big side button over Bluetooth, entry 0x0F (`OnboardButton.dpiClutch`).
final class OnboardClutchButtonTests: XCTestCase {
    /// The first five bytes are from its owners' reports; those cut the last two off.
    private let clutch: [UInt8] = [0x06, 0x01, 0x05, 0x01, 0x90, 0x01, 0x90]
    private let f20: [UInt8] = [0x02, 0x02, 0x00, 0x6F, 0, 0, 0]

    private func entry(_ current: [UInt8], factory: [UInt8]? = nil, id: UInt8 = 0x0F, flag: UInt8 = 0) -> Data {
        Data([id, flag] + zip(current, factory ?? clutch).flatMap { [$0, $1] })
    }

    private func write(_ binding: BLEProtocol.DPIButtonBinding, reads: [Data], slot: UInt8 = 1) throws -> [[UInt8]] {
        var reads = reads, writes: [[UInt8]] = []
        try BluetoothDevice.writeDpiCycleBinding(binding, on: .dpiClutch, activeSlot: { slot },
                                                 read: { reads.removeFirst() }, write: { writes.append($0) })
        return writes
    }

    func testReadsWhatTheReportsShow() throws {
        func binding(_ current: [UInt8]) throws -> BLEProtocol.DPIButtonBinding {
            try BLEProtocol.parseBinding(of: .dpiClutch, entry(current))
        }
        XCTAssertEqual(try binding(clutch), .dpiCycle, "the factory function")
        XCTAssertEqual(try binding([0x01, 0x01, 0x03, 0, 0, 0, 0]), .middleClick)
        XCTAssertEqual(try binding(f20), .softwareBridge)
        XCTAssertThrowsError(try binding([0, 0, 0, 0, 0, 0, 0]), "off") {
            XCTAssertEqual($0 as? BLEProtocol.DPIButtonEntryError, .unknownFunction)
        }
    }

    func testAnActionIsWrittenToItsOwnEntryOnce() throws {
        XCTAssertEqual(try write(.softwareBridge, reads: [entry(clutch), entry(f20)]), [[0x01, 0x0F, 0x00] + f20])
    }

    /// The default is the factory block this mouse names, its own DPI included, and goes back
    /// over a function MacRazer can't name too.
    func testTheDefaultIsTheFactoryBlockTheMouseNames() throws {
        let other: [UInt8] = [0x06, 0x01, 0x05, 0x03, 0x20, 0x03, 0x20]
        for current in [f20, [0, 0, 0, 0, 0, 0, 0]] {
            XCTAssertEqual(try write(.dpiCycle, reads: [entry(current, factory: other), entry(other, factory: other)]),
                           [[0x01, 0x0F, 0x00] + other])
        }
    }

    func testNothingIsWrittenOverAnEntryThatIsNotTheClutch() {
        let cases: [(String, Data, UInt8)] = [
            ("another entry", entry(clutch, id: 0x04), 1),
            ("the DPI button", entry(BLEProtocol.dpiCycleBlock, factory: BLEProtocol.dpiCycleBlock, id: 0x60), 1),
            ("another factory function", entry(f20, factory: BLEProtocol.dpiCycleBlock), 1),
            ("a HyperShift layer", entry(clutch, flag: 1), 1),
            ("too short", Data([0x0F, 0, 6, 6]), 1),
            ("empty", Data(), 1),
            ("another profile", entry(clutch), 2),
        ]
        for (name, read, slot) in cases {
            for binding in [BLEProtocol.DPIButtonBinding.softwareBridge, .dpiCycle] {
                var writes = 0
                XCTAssertThrowsError(try BluetoothDevice.writeDpiCycleBinding(
                    binding, on: .dpiClutch, activeSlot: { slot }, read: { read }, write: { _ in writes += 1 }), name)
                XCTAssertEqual(writes, 0, name)
            }
        }
    }

    func testOnlyTheBasiliskV3ProOverBluetoothHasIt() {
        XCTAssertEqual(RazerDevices.onboardButton(pid: 0x00AC), .dpiClutch)
        XCTAssertEqual(ButtonRemapper.dpiButtonSection(pid: 0x00AC, bluetooth: true), .onboardEntry)
        for pid in [0x00AA, 0x00AB] { XCTAssertNil(ButtonRemapper.dpiButtonSection(pid: pid, bluetooth: false)) }
        for pid in [0x00BA, 0x00DC, 0x9999] { XCTAssertEqual(RazerDevices.onboardButton(pid: pid), .dpiCycle) }
    }

    @MainActor
    func testThePageNamesThisButton() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "OnboardClutchButtonTests"))
        defer { defaults.removePersistentDomain(forName: "OnboardClutchButtonTests") }
        let remapper = ButtonRemapper(defaults: defaults)
        remapper.setActiveDevice("V3PRO", deviceID: 0x00AC)
        XCTAssertEqual(remapper.onboardButton.title, "Big Side Button")
        XCTAssertEqual(remapper.dpiCycleLabel(for: .dpiCycle), "DPI Clutch (default)")
        XCTAssertEqual(remapper.dpiCycleLabel(for: .back), "Back")
        let help = RemapView.onboardButtonHelpText(.dpiClutch, privateKeys: false, onboardEntry: true)
        XCTAssertTrue(help.contains("DPI Clutch (default)"))
        XCTAssertTrue(help.contains("Bluetooth only"), "F20 is saved on the mouse, and answered only here")
        let error = MouseController.dpiButtonErrorText(BLEProtocol.DPIButtonEntryError.unknownFunction, button: .dpiClutch)
        XCTAssertTrue(error.contains("DPI Clutch"))
        XCTAssertFalse(error.contains("DPI Cycle"))
        remapper.setActiveDevice("V3X", deviceID: 0x00BA)
        XCTAssertEqual(remapper.onboardButton.title, "DPI Button")
        XCTAssertEqual(remapper.dpiCycleLabel(for: .dpiCycle), "DPI Cycle (default)")
    }
}
