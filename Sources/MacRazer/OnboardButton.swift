// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The one button MacRazer rebinds in a mouse's onboard function table over Bluetooth
/// (`RazerDevices.supportsDpiButtonBinding`), by its entry there. Everything named "DPI
/// button" in that path (`BLEProtocol.DPIButtonBinding`, `ButtonRemapper.configureDpiCycle`,
/// `DpiCycleBindingSection`) is about this button, and `DPIButtonBinding.dpiCycle` means its
/// factory function, whatever that is.
enum OnboardButton: Equatable, Sendable {
    /// Entry 0x60, DPI Cycle from the factory.
    case dpiCycle
    /// Entry 0x0F, the big side button of the Basilisk V3 Pro: a DPI clutch from the factory.
    /// The mouse drops to a lower DPI while it's held and sends macOS nothing.
    case dpiClutch

    var entryID: UInt8 {
        switch self {
        case .dpiCycle: 0x60
        case .dpiClutch: 0x0F
        }
    }

    /// What the Buttons page calls it.
    var title: String {
        switch self {
        case .dpiCycle: ButtonRemapper.label(for: ButtonRemapper.dpiButton)
        case .dpiClutch: "Big Side Button"
        }
    }

    var factoryFunction: String {
        switch self {
        case .dpiCycle: "DPI Cycle"
        case .dpiClutch: "DPI Clutch"
        }
    }

    /// The label of a binding on this button's menu. Only the factory function's differs.
    func label(for binding: BLEProtocol.DPIButtonBinding) -> String {
        binding == .dpiCycle ? "\(factoryFunction) (default)" : binding.label
    }
}

extension BLEProtocol {
    /// A read of the clutch's entry: what it does now, and the factory block the mouse names,
    /// which is what DPI Clutch (default) writes back. That block holds the clutch's DPI and no
    /// report has shown all of it, so it is never built here. Fails closed: the reply must be
    /// entry 0x0F with flag 0 (with 01 the second block is a HyperShift layer, not the factory
    /// function) and its factory function must be the clutch, `06` with `05` as its third byte.
    static func parseDpiClutchEntry(_ payload: Data) throws -> (factory: [UInt8], binding: DPIButtonBinding?) {
        let id = OnboardButton.dpiClutch.entryID
        guard payload.count >= 16, Array(payload)[1] == 0x00,
              let entry = try? parseButtonFunction(id: id, payload) else { throw DPIButtonEntryError.unrecognized }
        guard entry.factory[0] == 0x06, entry.factory[2] == 0x05 else { throw DPIButtonEntryError.notTheDpiButton }
        let binding = entry.current == entry.factory ? .dpiCycle : namedBinding(entry.current)
        return (entry.factory, binding)
    }

    /// What a read of `button`'s entry says it does now. `parseDpiButtonBinding` for the DPI button.
    static func parseBinding(of button: OnboardButton, _ payload: Data) throws -> DPIButtonBinding {
        guard button == .dpiClutch else { return try parseDpiButtonBinding(payload) }
        guard let binding = try parseDpiClutchEntry(payload).binding else { throw DPIButtonEntryError.unknownFunction }
        return binding
    }

    /// The set payload that puts `binding` on `button`. `before` is the read the write follows.
    static func bindingPayload(_ binding: DPIButtonBinding, on button: OnboardButton, before: Data) throws -> [UInt8] {
        guard button == .dpiClutch else { return Array(dpiButtonPayload(for: binding)) }
        let block = try binding.block ?? parseDpiClutchEntry(before).factory
        return buttonFunctionPayload(id: button.entryID, block: block)
    }
}
