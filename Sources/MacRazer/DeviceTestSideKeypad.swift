// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import IOKit.hid

/// The side keypad check: what it would take to remap a Naga's number keys
/// (`RazerDevices.hasSideKeypad`). The event tap can't tell those keys from the keyboard's, so
/// there are two ways in, and this check gathers what each needs from a real mouse:
///
/// 1. Take the keypad's own keyboard channel for MacRazer alone (`kIOHIDOptionsTypeSeizeDevice`),
///    so its keys never reach macOS as numbers. Nothing on the mouse changes. On a Cobra
///    HyperSpeed here the seize was refused (0xE00002C1, not privileged), so this records
///    whether testers' Macs refuse it too.
/// 2. Write a key nothing else sends (F16 to F19) into the mouse's own button table for the
///    entry that types 1, and see whether that key reaches the Mac where the event tap can
///    act on it. The same write would also carry a final shortcut straight onto the mouse.
///    Every entry written is put back and read back. An entry left over by a quit or a crash
///    is put back at the next launch (`SideKeypadLeftover`).
///
/// One press of side button 1 for each part, on the person's word.
extension DeviceReport {
    /// Schema 9.
    struct SideKeypadData: Codable, Equatable, Sendable {
        /// The seize of each of the mouse's keyboard channels, as the IOReturn in hex: "0" when
        /// it worked. Empty when the mouse has no keyboard channel.
        var seize: [String] = []
        /// While a channel was held, side button 1 was heard on it. Nil when none was held.
        var seizedHeard: Bool?
        /// While a channel was held, macOS still got a key press. Yes or no only, never which
        /// key. Nil when none was held.
        var seizedReachedMac: Bool?
        /// The onboard profile slot the entries were written in (05/84). Nil when the mouse
        /// named none, so slot 1 was used.
        var slot: Int?
        /// Each entry found typing 1, and what happened to it.
        var entries: [SideKeypadEntry] = []
        /// What the mouse's own channels sent while the stand-in keys were in place, in
        /// `ButtonsData.seen`'s form, each once, at most `maxSideKeypadHeard`.
        var heard: [String] = []
        /// The stand-in keys the event tap saw while they were in place, as HID usages in
        /// `heard`'s form. Only those keys are looked for.
        var tapSaw: [String] = []
        /// Every entry written holds its own block again, read back. Nil when nothing was
        /// written.
        var restored: Bool?

        /// The write part got as far as asking for the press.
        var listened: Bool { entries.contains { $0.readBack } }
        /// A stand-in key came back from the mouse, so a write reaches the button.
        var standInHeard: Bool { entries.contains { heard.contains($0.standInLabel) } }
    }

    struct SideKeypadEntry: Codable, Equatable, Sendable {
        var id: Int
        /// The block it held before, 7 bytes.
        var original: [Int]
        /// The HID keyboard usage written in its place.
        var standIn: Int
        /// The write was answered as done.
        var written = false
        /// A read after the write held the stand-in block.
        var readBack = false
        /// Holds `original` again, read back. Nil when it was never written.
        var restored: Bool?

        var standInLabel: String { String(format: "07:%02x", standIn) }
    }
}

extension DeviceTestSteps {
    static let maxSideKeypadHeard = 16

    /// Where a keypad's entries can be: the Trinity and Naga Pro reports put the 12 button
    /// plate at 0x40-0x4B and the 6 or 7 button one at 0x50-0x56.
    static let sideKeypadSearch = UInt8(0x40)...0x5F

    /// Unanswered reads at the start of `sideKeypadSearch` before the check stops looking.
    static let sideKeypadGiveUpAfter = 4

    /// The block of an entry that types 1 with no modifier, as every keypad entry 1 read so far.
    static let typesOne: [UInt8] = keyBlock(0x1E)

    /// F16 to F19: no Mac shortcut uses them, F20 is the DPI button's (`ButtonRemapper`), and
    /// F13 to F15 change the screen brightness on some Macs. One per entry, so one press
    /// says which entry is the plate that's fitted.
    static let standInKeys: [UInt8] = [0x6B, 0x6C, 0x6D, 0x6E]

    /// The virtual key codes macOS gives F16 to F19, in `standInKeys`' order.
    static let standInKeyCodes: [Int] = [0x6A, 0x40, 0x4F, 0x50]

    /// A keyboard block in the read layout: type 2, length 2, modifiers, usage.
    static func keyBlock(_ usage: UInt8) -> [UInt8] { [0x02, 0x02, 0x00, usage, 0, 0, 0] }

    /// The entries to write, from a read of `sideKeypadSearch`: those typing 1, at most one
    /// per stand-in key.
    static func sideKeypadTargets(_ table: [(id: UInt8, block: [UInt8])]) -> [(id: UInt8, block: [UInt8])] {
        Array(table.filter { $0.block == typesOne }.prefix(standInKeys.count))
    }

    /// Reads the entries, writes a stand-in into each that types 1, and reads each back.
    /// `beforeWrite` runs once, before the first write, with what a later launch would need to
    /// put them back. Blocks on the device's queue.
    static func writeSideKeypad(_ device: RazerTransport,
                                beforeWrite: ([SideKeypadLeftover.Entry], UInt8) -> Void) -> (slot: UInt8?, entries: [DeviceReport.SideKeypadEntry]) {
        let active = SideButtonReset.usbActiveSlot(device)
        let slot = SideButtonReset.usbSlot(active)
        var table: [(id: UInt8, block: [UInt8])] = []
        var misses = 0
        for id in sideKeypadSearch {
            guard let block = (try? SideButtonReset.usbRead(id: id, slot: slot, on: device)).flatMap({ $0 }) else {
                misses += 1
                // A mouse that answers none of the first few has no table here: don't wait out
                // every read's retries.
                if table.isEmpty, misses >= sideKeypadGiveUpAfter { break }
                continue
            }
            table.append((id, block))
        }
        let targets = sideKeypadTargets(table)
        guard !targets.isEmpty else { return (active, []) }
        beforeWrite(targets.map { .init(id: $0.id, original: $0.block) }, slot)
        var entries: [DeviceReport.SideKeypadEntry] = []
        for (target, key) in zip(targets, standInKeys) {
            var entry = DeviceReport.SideKeypadEntry(id: Int(target.id), original: target.block.map(Int.init), standIn: Int(key))
            let write = try? device.sendWithRetry(RazerCommands.setButtonFunction(id: target.id, block: keyBlock(key), slot: slot))
            entry.written = write?.status == RazerStatus.successful.rawValue
            entry.readBack = (try? SideButtonReset.usbRead(id: target.id, slot: slot, on: device)) == keyBlock(key)
            entries.append(entry)
        }
        return (active, entries)
    }

    /// Puts each entry back where it still holds the stand-in, and reads it back. An entry that
    /// holds something else now was changed by someone else and is left alone.
    static func restoreSideKeypad(_ device: RazerTransport, slot: UInt8,
                                  entries: [SideKeypadLeftover.Entry], standIns: [UInt8: UInt8]) -> [UInt8: Bool] {
        var restored: [UInt8: Bool] = [:]
        for entry in entries {
            let current = try? SideButtonReset.usbRead(id: entry.id, slot: slot, on: device)
            if current == entry.original { restored[entry.id] = true; continue }
            // Unknown stand-in (a leftover): any F16-F19 block is ours.
            let ours = standIns[entry.id].map { [keyBlock($0)] } ?? standInKeys.map(keyBlock)
            guard let current, ours.contains(current) else { restored[entry.id] = false; continue }
            _ = try? device.sendWithRetry(RazerCommands.setButtonFunction(id: entry.id, block: entry.original, slot: slot))
            restored[entry.id] = (try? SideButtonReset.usbRead(id: entry.id, slot: slot, on: device)) == entry.original
        }
        return restored
    }

    /// Whether the check can run: over USB, on a mouse with a side keypad, once Identify passed.
    static func offersSideKeypadCheck(_ report: DeviceReport) -> Bool {
        guard let connection = report.device.connection, connection != .bluetooth else { return false }
        return report.identify.outcome == .passed && RazerDevices.hasSideKeypad(pid: report.device.productID)
    }
}

/// Entries the check wrote and hasn't put back yet: what a launch after a quit or a crash
/// needs to restore them. Cleared once every entry reads back as before.
enum SideKeypadLeftover {
    static let key = "deviceTestSideKeypadLeftover"

    struct Entry: Codable, Equatable, Sendable {
        var id: UInt8
        var original: [UInt8]
    }

    struct Record: Codable, Equatable, Sendable {
        var productID: Int
        var slot: UInt8
        var entries: [Entry]
    }

    static func mark(_ record: Record, defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(record), forKey: key)
    }

    static func clear(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    static func record(defaults: UserDefaults = .standard) -> Record? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }
}

/// Takes a mouse's keyboard channels for MacRazer alone, for the first part of the check, and
/// hears what comes in on them while held. Main thread only, like `ButtonCapture`.
final class SideKeypadSeize: @unchecked Sendable {
    private let onInput: @Sendable (String) -> Void
    private var held: [IOHIDDevice] = []
    private var selfContext: UnsafeMutableRawPointer?

    init(onInput: @escaping @Sendable (String) -> Void) { self.onInput = onInput }

    /// Tries each keyboard channel (usage page 1, usage 6) that sends input. Returns each
    /// attempt's IOReturn in hex. The pointer channel (1:2) is never touched: holding it
    /// would take the pointer away mid-test.
    func start(vendorID: Int, productID: Int) -> [String] {
        let context = Unmanaged.passRetained(self).toOpaque()
        var results: [String] = []
        for device in HIDDevice.devices(matching: [
            kIOHIDVendorIDKey as String: vendorID,
            kIOHIDProductIDKey as String: productID,
            kIOHIDPrimaryUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDPrimaryUsageKey as String: kHIDUsage_GD_Keyboard,
        ]) {
            let size = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0
            guard size > 0 else { continue }
            let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
            results.append(String(UInt32(bitPattern: result), radix: 16))
            guard result == kIOReturnSuccess else { continue }
            IOHIDDeviceRegisterInputValueCallback(device, { context, _, _, value in
                guard let context else { return }
                let element = IOHIDValueGetElement(value)
                guard let label = ButtonCapture.label(page: Int(IOHIDElementGetUsagePage(element)),
                                                      usage: Int(IOHIDElementGetUsage(element)),
                                                      value: IOHIDValueGetIntegerValue(value)) else { return }
                Unmanaged<SideKeypadSeize>.fromOpaque(context).takeUnretainedValue().onInput(label)
            }, context)
            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            held.append(device)
        }
        if held.isEmpty { Unmanaged<SideKeypadSeize>.fromOpaque(context).release() } else { selfContext = context }
        return results
    }

    var holding: Bool { !held.isEmpty }

    func stop() {
        for device in held {
            IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        }
        held.removeAll()
        if let context = selfContext {
            selfContext = nil
            Unmanaged<SideKeypadSeize>.fromOpaque(context).release()
        }
    }
}
