// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The table of mice whose side buttons type keys, the ids side buttons get in a mapping, and
/// the clocks the side button pieces compare.
final class SideKeysTests: XCTestCase {
    // MARK: The table

    /// Every row is checked the same way, so adding one is a row and a line below.
    func testEveryRowIsConsistent() {
        var productIDs: Set<Int> = []
        for model in SideKeys.models {
            XCTAssertFalse(model.keys.isEmpty, model.name)
            XCTAssertLessThanOrEqual(model.keys.count, SideKeys.maxKeys, model.name)
            XCTAssertEqual(model.keys.map(\.index), Array(1...model.keys.count), "\(model.name): numbered 1 to n, in order")
            XCTAssertEqual(Set(model.keys.map(\.usage)).count, model.keys.count, "\(model.name): no usage twice")
            XCTAssertEqual(Set(model.keys.map(\.keyCode)).count, model.keys.count, "\(model.name): no key code twice")
            for key in model.keys {
                XCTAssertTrue((0x04...0xE7).contains(key.usage), "\(model.name): a key on the keyboard page")
                XCTAssertEqual(SideKeys.keyCode(usage: key.usage), key.keyCode, "\(model.name): the usage table agrees")
                XCTAssertEqual(SideKeys.usage(keyCode: key.keyCode), key.usage, "\(model.name): and back")
                XCTAssertEqual(model.key(usage: key.usage), key)
                XCTAssertEqual(model.key(keyCode: key.keyCode), key)
                XCTAssertEqual(model.key(index: key.index), key)
            }
            for (pid, vendor) in model.links {
                XCTAssertTrue(productIDs.insert(pid).inserted, String(format: "%04x is in one row only", pid))
                XCTAssertNotNil(RazerDevices.info(pid: pid), String(format: "%04x is a registry row", pid))
                let bluetooth = RazerDevices.connection(pid: pid) == .bluetooth
                XCTAssertEqual(vendor, bluetooth ? BLEProtocol.vendorId : Razer.vendorId, String(format: "%04x's vendor", pid))
                XCTAssertEqual(SideKeys.vendorID(productID: pid), vendor)
                XCTAssertTrue(RazerDevices.hasSideKeypad(pid: pid), "a row is a mouse with a side keypad")
            }
        }
    }

    /// Where each row came from: model, link, MacRazer version and date of the report. No
    /// reporter details. A new row adds its line here.
    func testEveryRowCameFromAReport() {
        let sources: [String: String] = [
            // The Bluetooth device test behind this model's Bluetooth row (shipped in 0.14.0,
            // December 2026): all twelve keys heard on the mouse's own channel as 07:1e to
            // 07:27, 07:2d and 07:2e. No report from the dongle yet; the side buttons check
            // will show it.
            "Razer Naga V2 HyperSpeed": "device test, Bluetooth, before 0.14.0, 2026-12",
            // Four Bluetooth tests heard the same twelve keys, and each matched the tap.
            "Razer Naga V3 Pro": "device test, Bluetooth, 0.15.0, 2026-12-27 and 2026-12-28",
        ]
        XCTAssertEqual(Set(SideKeys.models.map(\.name)), Set(sources.keys))
    }

    func testTheNagaV2HyperSpeedTypesTheNumberRow() throws {
        let model = try XCTUnwrap(SideKeys.model(productID: 0x00B4))
        XCTAssertEqual(SideKeys.model(productID: 0x00B5), model, "the dongle and Bluetooth share a row")
        XCTAssertEqual(model.keys.map(\.usage), [0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2D, 0x2E])
        // 5 and 6 are out of order among the key codes.
        XCTAssertEqual(model.keys.map(\.keyCode), [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D, 0x1B, 0x18])
        XCTAssertEqual(model.links[0x00B4], 0x1532)
        XCTAssertEqual(model.links[0x00B5], 0x068E)
    }

    /// The Naga V3 Pro is read over Bluetooth only: no report shows its dongle or cable yet.
    func testTheNagaV3ProIsReadOverBluetoothOnly() throws {
        let model = try XCTUnwrap(SideKeys.verifiedModel(productID: 0x00E9))
        XCTAssertEqual(model.keys, SideKeys.numberRow)
        XCTAssertEqual(model.links, [0x00E9: 0x068E])
        for pid in [0x00E7, 0x00E8] {
            XCTAssertFalse(RazerDevices.remapsSideKeys(pid: pid))
            XCTAssertTrue(RazerDevices.remapsSideKeysOverBluetooth(modelOf: pid))
        }
        XCTAssertFalse(RazerDevices.remapsSideKeysOverBluetooth(modelOf: 0x008F), "a Naga Pro")
        XCTAssertFalse(RazerDevices.remapsSideKeysOverBluetooth(modelOf: 0x9999))
    }

    /// The dongle remaps, but no report has confirmed its keys: the device test checks it as a
    /// mouse outside the table. Bluetooth is confirmed.
    func testTheDongleIsUnverified() {
        XCTAssertTrue(RazerDevices.remapsSideKeys(pid: 0x00B4))
        XCTAssertTrue(RazerDevices.remapsSideKeys(pid: 0x00B5))
        XCTAssertNil(SideKeys.verifiedModel(productID: 0x00B4))
        XCTAssertNotNil(SideKeys.verifiedModel(productID: 0x00B5))
        XCTAssertNil(SideKeys.verifiedModel(productID: 0x00DB), "not in the table")
        for model in SideKeys.models {
            XCTAssertTrue(model.unverified.isSubset(of: Set(model.links.keys)), model.name)
        }
    }

    /// Exactly the products with a row. `hasSideKeypad` stays wider: every Naga keeps its note.
    func testOnlyRowsRemapSideKeys() {
        let rows = Set(SideKeys.models.flatMap(\.links.keys))
        XCTAssertEqual(rows, [0x00B4, 0x00B5, 0x00E9])
        for info in RazerDevices.known {
            XCTAssertEqual(RazerDevices.remapsSideKeys(pid: info.pid), rows.contains(info.pid), info.name)
        }
        XCTAssertFalse(RazerDevices.remapsSideKeys(pid: 0x008F), "a Naga Pro keeps its note")
        XCTAssertTrue(RazerDevices.hasSideKeypad(pid: 0x008F))
        XCTAssertFalse(RazerDevices.remapsSideKeys(pid: 0x9999))
    }

    func testModelKeyCodesCoverEveryRow() {
        XCTAssertEqual(SideKeys.modelKeyCodes, Set(SideKeys.numberRow.map(\.keyCode)))
    }

    // MARK: Ids

    func testSideButtonIdsCantClashWithMouseButtons() {
        XCTAssertEqual(SideKeys.id(index: 1), 101)
        XCTAssertEqual(SideKeys.id(index: 12), 112)
        for index in 1...SideKeys.maxKeys {
            let id = SideKeys.id(index: index)
            XCTAssertTrue(SideKeys.isSideButton(id))
            XCTAssertEqual(SideKeys.index(of: id), index)
            XCTAssertFalse((0...31).contains(id), "CGEvent button numbers")
            XCTAssertNotEqual(id, ButtonRemapper.dpiButton)
        }
        for button in [ButtonRemapper.dpiButton, 0, 1, 2, 3, 4, 31, 100, 133] {
            XCTAssertFalse(SideKeys.isSideButton(button), "\(button)")
            XCTAssertNil(SideKeys.index(of: button))
        }
    }

    // MARK: Usages and key codes

    func testTheUsageTableMatchesKnownKeys() {
        XCTAssertEqual(SideKeys.keyCode(usage: 0x04), 0, "a")
        XCTAssertEqual(SideKeys.keyCode(usage: 0x1D), 6, "z")
        XCTAssertEqual(SideKeys.keyCode(usage: 0x28), 36, "Return")
        XCTAssertEqual(SideKeys.keyCode(usage: 0x3A), 122, "F1")
        XCTAssertEqual(SideKeys.keyCode(usage: 0x6F), 90, "F20")
        XCTAssertEqual(SideKeys.keyCode(usage: 0x50), 123, "left arrow")
        XCTAssertNil(SideKeys.keyCode(usage: 0xE1), "a modifier comes as a flag change")
        XCTAssertNil(SideKeys.keyCode(usage: 0x01), "rollover isn't a key")
        // Two usages share the backslash key code: the US one wins on the way back.
        XCTAssertEqual(SideKeys.usage(keyCode: 42), 0x31)
        for (usage, code) in SideKeys.keyCodeByUsage where usage != 0x32 {
            XCTAssertEqual(SideKeys.usage(keyCode: code), usage, String(format: "%02x", usage))
        }
    }
}

final class MachTimeTests: XCTestCase {
    func testTicksBecomeNanosecondsOnBothTimebases() {
        XCTAssertEqual(MachTime.nanoseconds(ticks: 3, numer: 125, denom: 3), 125)
        XCTAssertEqual(MachTime.nanoseconds(ticks: 24_000_000, numer: 125, denom: 3), 1_000_000_000)
        XCTAssertEqual(MachTime.nanoseconds(ticks: 123_456_789, numer: 1, denom: 1), 123_456_789)
        XCTAssertEqual(MachTime.nanoseconds(ticks: 0, numer: 125, denom: 3), 0)
    }

    /// A year of uptime in ticks overflows 64 bits once multiplied by 125, but not the full
    /// width multiply.
    func testLargeValuesDontOverflow() {
        let year: UInt64 = 365 * 24 * 3600 * 24_000_000
        XCTAssertGreaterThan(year.multipliedReportingOverflow(by: 125).partialValue / 3, 0)
        XCTAssertEqual(MachTime.nanoseconds(ticks: year, numer: 125, denom: 3), 365 * 24 * 3600 * 1_000_000_000)
        XCTAssertEqual(MachTime.nanoseconds(ticks: .max, numer: 125, denom: 3), .max, "capped, not wrapped")
    }

    /// Checked against the clock "now" comes from: equal to within a few microseconds.
    func testTheTimebaseAgreesWithTheUptimeClock() {
        let ticks = mach_absolute_time()
        let now = MachTime.nowNanoseconds()
        let converted = MachTime.nanoseconds(ticks: ticks)
        XCTAssertLessThan(converted > now ? converted - now : now - converted, 1_000_000)
    }

    func testTheEventStampReadsAsWhicheverIsNearNow() throws {
        let now: UInt64 = 5_000_000_000_000 // about 83 minutes after startup
        // Apple silicon: a stamp in nanoseconds, and one in ticks.
        let ns = try XCTUnwrap(EventTimestamp.read(now - 2_000_000, now: now, numer: 125, denom: 3))
        XCTAssertEqual(ns.unit, .nanoseconds)
        XCTAssertEqual(ns.nanoseconds, now - 2_000_000)
        let ticks = try XCTUnwrap(EventTimestamp.read(now / 125 * 3, now: now, numer: 125, denom: 3))
        XCTAssertEqual(ticks.unit, .ticks)
        XCTAssertEqual(ticks.nanoseconds, now)
        // Intel: both readings are the same number, read as nanoseconds.
        let intel = try XCTUnwrap(EventTimestamp.read(now - 1000, now: now, numer: 1, denom: 1))
        XCTAssertEqual(intel.unit, .nanoseconds)
        XCTAssertEqual(intel.nanoseconds, now - 1000)
    }

    func testZeroAndFarOffStampsAreUnusable() {
        let now: UInt64 = 5_000_000_000_000
        XCTAssertNil(EventTimestamp.read(0, now: now, numer: 125, denom: 3), "an event made in code")
        XCTAssertNil(EventTimestamp.read(now - 6_000_000_000, now: now, numer: 125, denom: 3), "six seconds off")
        XCTAssertNil(EventTimestamp.read(now + 6_000_000_000, now: now, numer: 1, denom: 1))
        XCTAssertNotNil(EventTimestamp.read(now - 4_000_000_000, now: now, numer: 1, denom: 1), "four seconds is still this event")
    }
}
