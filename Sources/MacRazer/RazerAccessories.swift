// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// What kind of accessory a row is, for its icon and the words on its card.
enum AccessoryKind: String, Codable, Equatable, Sendable {
    case keyboard
    case mousepad
    case dock

    /// "Keyboard", "Mousepad", "Dock".
    var label: String {
        switch self {
        case .keyboard: return "Keyboard"
        case .mousepad: return "Mousepad"
        case .dock: return "Dock"
        }
    }

    /// SF Symbol for the card's icon.
    var symbol: String {
        switch self {
        case .keyboard: return "keyboard"
        case .mousepad: return "rectangle.inset.filled"
        case .dock: return "cable.connector"
        }
    }
}

/// A Razer accessory (a keyboard, a mousepad or a dock) whose lighting MacRazer can set. Lighting
/// only: no keys, macros or per-key colour. Kept apart from `RazerDevices`, the mouse
/// registry, on purpose: a PID there ranks first in mouse selection, and an accessory must
/// never be taken for the mouse.
struct RazerAccessoryInfo: Equatable, Sendable {
    let pid: Int
    let name: String
    let kind: AccessoryKind
    /// Tried on real hardware. The others share a verified model's commands in OpenRazer
    /// but haven't been tried, so the card says so.
    let verified: Bool
    /// The `transaction_id.id` stamped on this model's extended-matrix commands (effects and
    /// brightness alike).
    let transactionId: UInt8
    /// The LED the effect commands name.
    let effectLed: UInt8
    /// The LED brightness is read and set on. Not always the effects' one: see the Firefly V2.
    let brightnessLed: UInt8
    /// The effects it has, in the picker's order. OpenRazer gives some pads no wave.
    var effects: [LightingEffect] = LightingEffect.allCases
    /// Effects a `verified` model hasn't been seen running yet. The card says so while one
    /// of these is picked.
    var untestedEffects: Set<LightingEffect> = []
    /// On a cable row: the product id of the same model's dongle. The dongle stays plugged in
    /// while the keyboard charges on the cable, and the keyboard then listens on the cable,
    /// so the dongle's card would set nothing (`RazerAccessories.hidingDongles`).
    var cableOf: Int? = nil
    /// It answers the battery reads the mice use, seen in a report on this very model. The
    /// card then shows its charge.
    var hasBattery = false

    func supports(_ effect: LightingEffect) -> Bool { effects.contains(effect) }

    /// Seen working on this model: a verified model, and not one of its untried effects.
    func isTested(_ effect: LightingEffect) -> Bool { verified && !untestedEffects.contains(effect) }
}

enum RazerAccessories {
    /// Every row uses the extended-matrix commands (class 0x0F), the same builders the mice
    /// use, so a row is a PID, a name, a kind, a transaction id and its LEDs.
    static let known: [RazerAccessoryInfo] = [
        // Keyboards (OpenRazer `razerkbd_driver.c`): every effect and the brightness on BACKLIGHT_LED.
        //
        // Hardware-verified 2026-10-30: static, brightness, spectrum and wave all answer 0x02,
        // and the backlight changes. Its control interface reports the Mouse usage, which is
        // why mouse selection filters it out by name and by this table.
        keyboard(0x022A, "Razer Cynosa Chroma", verified: true, transactionId: 0x3F),
        keyboard(0x022C, "Razer Cynosa Chroma Pro", transactionId: 0x3F),
        // Tested from an in-app report on 0.10.0 (firmware v2.1): BACKLIGHT dimmed and came
        // back, and a static colour landed.
        keyboard(0x023F, "Razer Cynosa Lite", verified: true, transactionId: 0x3F),
        // Asked for by a tester with one (email, 2026-12-01). OpenRazer drives both layouts
        // exactly like the Cynosa Chroma: every effect and the brightness on BACKLIGHT_LED
        // with 0x3F. The US layout passed an in-app test (a 0.11.0 dev build, firmware v1.12,
        // 2026-12-05, no credit given): BACKLIGHT dimmed and came back, and a static red
        // landed. The JP layout is still untested.
        .init(pid: 0x0257, name: "Razer Huntsman Mini", kind: .keyboard, verified: true, transactionId: 0x3F,
              effectLed: Razer.backlightLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        keyboard(0x0269, "Razer Huntsman Mini (JP)", transactionId: 0x3F),
        // #75 (MaxL34): an Ornata V3 next to a Naga V3 Pro.
        // Hardware-verified from in-app reports, 2026-11-10: brightness on BACKLIGHT dimmed and
        // came back, and a static colour landed. The other effects follow OpenRazer.
        .init(pid: 0x02A1, name: "Razer Ornata V3", kind: .keyboard, verified: true, transactionId: 0x1F,
              effectLed: Razer.backlightLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        // Its other id, from two in-app reports on 0.11.0 (firmware v1.1, 2026-12-05, no credit
        // given): brightness on BACKLIGHT dimmed and came back, and a static red landed, with 0x1F.
        .init(pid: 0x028F, name: "Razer Ornata V3", kind: .keyboard, verified: true, transactionId: 0x1F,
              effectLed: Razer.backlightLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        keyboard(0x0294, "Razer Ornata V3 X", transactionId: 0x1F),
        .init(pid: 0x02A2, name: "Razer Ornata V3 X", kind: .keyboard, verified: true, transactionId: 0x1F,
              effectLed: Razer.backlightLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        // Tenkeyless, from two in-app reports on 0.11.0 (firmware v1.0, 2026-11-28): brightness
        // on BACKLIGHT dimmed and came back, and a static red landed, with 0x1F.
        .init(pid: 0x02A3, name: "Razer Ornata V3 Tenkeyless", kind: .keyboard, verified: true, transactionId: 0x1F,
              effectLed: Razer.backlightLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        // Joro on its cable, from a 0.10.0 report (firmware v1.2, credit Kartas). Not in the
        // table before, so the app tested it as a mouse: brightness answered on BACKLIGHT and
        // ZERO and dimmed and came back, and a static red on ZERO_LED landed, all with 0x1F.
        // The other effects haven't been seen yet. It's wireless too, but its dongle and
        // Bluetooth product ids aren't known here, so on those links it may still be taken
        // for a mouse until a report gives them.
        .init(pid: 0x02CD, name: "Razer Joro", kind: .keyboard, verified: true, transactionId: 0x1F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        // DeathStalker V2 Pro TKL on its dongle, from a 0.13.0 report (firmware v1.5,
        // 2026-12-14, no credit given). Not in the table before, so the app tested it as a
        // mouse: brightness answered on BACKLIGHT and ZERO, dimmed and came back, and a static
        // red on ZERO_LED landed. It answers 0xFF and 0x80 only; 0x1F and 0x3F get nothing.
        // The battery read passed too. Its Bluetooth product id isn't known here. The other
        // effects haven't been seen yet.
        .init(pid: 0x0296, name: "Razer DeathStalker V2 Pro TKL", kind: .keyboard, verified: true, transactionId: 0xFF,
              effectLed: Razer.zeroLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off], hasBattery: true),
        // The same keyboard on its cable (OpenRazer's TKL_WIRED), from a 0.13.0 report
        // (firmware v1.7, 2026-12-18, no credit given), tested as a mouse. Unlike the dongle,
        // every transaction id answers; the test picked 0x1F. Brightness answered on BACKLIGHT
        // and ZERO, dimmed and came back, and a static red on ZERO_LED landed. The battery read
        // 59% and charging. The other effects haven't been seen yet.
        .init(pid: 0x0298, name: "Razer DeathStalker V2 Pro TKL (Wired)", kind: .keyboard, verified: true, transactionId: 0x1F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off], cableOf: 0x0296, hasBattery: true),
        // The full-size DeathStalker V2 Pro on its cable, from a 0.15.0 report (firmware v1.4,
        // 2026-12-29, no credit given). It names itself "DSV2 Pro", so the app tested it as a
        // mouse. Every transaction id answers; the test picked 0x1F. Brightness answered on
        // BACKLIGHT and ZERO, dimmed and came back, and the owner saw a static red on ZERO_LED.
        // The battery read 100%, not charging. The other effects haven't been seen yet.
        .init(pid: 0x0292, name: "Razer DeathStalker V2 Pro (Wired)", kind: .keyboard, verified: true, transactionId: 0x1F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off], cableOf: 0x0290, hasBattery: true),
        // Its dongle, from OpenRazer's ids alone: untested. OpenRazer drives it exactly like the
        // TKL's dongle, so it gets what that one was seen answering. No battery until a report
        // shows it.
        .init(pid: 0x0290, name: "Razer DeathStalker V2 Pro", kind: .keyboard, verified: false, transactionId: 0xFF,
              effectLed: Razer.zeroLed, brightnessLed: Razer.backlightLed),

        // Mousepads (OpenRazer `razeraccessory_driver.c`): effects on ZERO_LED.
        //
        // Firefly V2, from a user's in-app report: static colour and brightness both landed with
        // transaction id 0x1F, and brightness read back on BACKLIGHT_LED (LOGO_LED read 0).
        // OpenRazer sends 0x3F and ZERO_LED for both; what the pad answered is what's used here.
        // The other effects follow OpenRazer and haven't been seen yet. #75 (MaxL34) also has one.
        .init(pid: 0x0C04, name: "Razer Firefly V2", kind: .mousepad, verified: true, transactionId: 0x1F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        // Firefly V2 Pro, from three in-app reports on firmware v1.0 (2026-11-18): every id
        // answers, but brightness answers on BACKLIGHT_LED only (ZERO_LED, LOGO_LED and
        // SCROLL_LED refuse it), as on the Firefly V2. It dimmed and came back each time, with
        // 0x3F. A static colour on ZERO_LED landed in two of the three. The other effects follow
        // OpenRazer and haven't been seen yet.
        .init(pid: 0x0C08, name: "Razer Firefly V2 Pro", kind: .mousepad, verified: true, transactionId: 0x3F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.backlightLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        // No wave in OpenRazer for the Goliathus pads.
        //
        // Goliathus Chroma, from an in-app report on firmware v1.1: as on the Extended,
        // brightness reads on LOGO_LED (ZERO_LED refuses it), and dimmed and came back there.
        // A static colour on ZERO_LED landed. The other effects follow OpenRazer. A later report
        // (0.9.0, macOS 14.6) dimmed it too, but the owner saw no red.
        .init(pid: 0x0C01, name: "Razer Goliathus Chroma", kind: .mousepad, verified: true,
              transactionId: 0x3F, effectLed: Razer.zeroLed, brightnessLed: Razer.logoLed,
              effects: LightingEffect.allCases.filter { $0 != .wave },
              untestedEffects: [.breathing, .spectrum, .off]),
        // Goliathus Chroma Extended, from an in-app report on firmware v1.1: brightness reads
        // on LOGO_LED (ZERO_LED refuses it), and dimmed and came back there. A static colour on
        // ZERO_LED landed. The other effects follow OpenRazer.
        .init(pid: 0x0C02, name: "Razer Goliathus Chroma Extended", kind: .mousepad, verified: true,
              transactionId: 0x3F, effectLed: Razer.zeroLed, brightnessLed: Razer.logoLed,
              effects: LightingEffect.allCases.filter { $0 != .wave },
              untestedEffects: [.breathing, .spectrum, .off]),
        // Goliathus Chroma 3XL, from an in-app report on firmware v1.0 (0.16.0, 2026-12-30, no
        // credit given): every id answers, and brightness reads on LOGO_LED (ZERO_LED refuses it),
        // as on the other two. It took and read back both the dim and a red on ZERO_LED, but the
        // owner saw neither, so it stays untested. SCROLL_LED answers brightness too, and read 0.
        .init(pid: 0x0C06, name: "Razer Goliathus Chroma 3XL", kind: .mousepad, verified: false,
              transactionId: 0x3F, effectLed: Razer.zeroLed, brightnessLed: Razer.logoLed,
              effects: LightingEffect.allCases.filter { $0 != .wave }),
        // Not the original Firefly (0x0C00): OpenRazer drives it with the older standard-matrix
        // commands, which nothing here builds.

        // Docks: their own underglow, not a mouse's. OpenRazer drives the Thunderbolt 4 Dock
        // Chroma with every effect and the brightness on ZERO_LED, with 0x1F. It has no
        // Thunderbolt 5 Dock Chroma: an owner's report (0.11.0, credit Kartas) gave its id,
        // and it was guessed to work the same way. Its lighting test (0.12.1, firmware v1.0,
        // 2026-12-05, credit Kartas) passed with 0x1F: ZERO_LED dimmed and came back, and a
        // static red landed. BACKLIGHT answers brightness too, and dimmed with it. The dock's
        // reply to the red on ZERO_LED named LED 5 (BACKLIGHT), so the firmware may route
        // effects there. Only static was tried.
        dock(0x0F21, "Razer Thunderbolt 4 Dock Chroma"),
        .init(pid: 0x0F52, name: "Razer Thunderbolt 5 Dock Chroma", kind: .dock, verified: true, transactionId: 0x1F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.zeroLed,
              untestedEffects: [.breathing, .spectrum, .wave, .off]),
        // Mouse Dock Chroma, the Viper Ultimate's charging dock. Its own USB device: the
        // mouse's receiver sits inside it as a separate 0x007B, so this PID is only the light
        // ring. OpenRazer (`razeraccessory_driver.c`) sends every effect and the brightness
        // with 0x3F on ZERO_LED, and gives it no wave. It never reads the brightness back
        // (it returns the last value it set).
        //
        // Hardware-verified 2026-12-07 (macOS 27.3, from the popover's card): static, breathing,
        // spectrum and off all showed on the ring, and the brightness slider dimmed it and
        // brought it back, with 0x3F on ZERO_LED.
        .init(pid: 0x007E, name: "Razer Mouse Dock Chroma", kind: .dock, verified: true, transactionId: 0x3F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.zeroLed,
              effects: LightingEffect.allCases.filter { $0 != .wave }),
    ]

    private static func keyboard(_ pid: Int, _ name: String, verified: Bool = false,
                                 transactionId: UInt8) -> RazerAccessoryInfo {
        .init(pid: pid, name: name, kind: .keyboard, verified: verified, transactionId: transactionId,
              effectLed: Razer.backlightLed, brightnessLed: Razer.backlightLed)
    }

    /// An untested dock, as OpenRazer drives the Thunderbolt 4 one: 0x1F and ZERO_LED.
    private static func dock(_ pid: Int, _ name: String) -> RazerAccessoryInfo {
        .init(pid: pid, name: name, kind: .dock, verified: false, transactionId: 0x1F,
              effectLed: Razer.zeroLed, brightnessLed: Razer.zeroLed)
    }

    static func info(pid: Int) -> RazerAccessoryInfo? { known.first { $0.pid == pid } }

    /// The units found, less any dongle whose keyboard is on its cable too: one keyboard, one
    /// card. With two of the model, one on the cable and one on the dongle, the dongle's card
    /// is hidden too, until the cable comes out.
    static func hidingDongles<Unit>(_ units: [Unit], pid: (Unit) -> Int) -> [Unit] {
        let onCable = Set(units.compactMap { info(pid: pid($0))?.cableOf })
        return units.filter { !onCable.contains(pid($0)) }
    }

    /// The effect command for `effect` on this accessory. The same builders as the mouse's.
    static func report(for effect: LightingEffect, color: RGB, waveSpeed: UInt8 = WaveSpeed.standard,
                       on info: RazerAccessoryInfo) -> RazerReport {
        RazerCommands.effect(effect, color: color, led: info.effectLed, waveSpeed: waveSpeed)
    }

    /// Indexes into `interfaces` of the control interface of every known accessory plugged in,
    /// one per unit (PID and LocationID), ordered by LocationID and then PID so the list
    /// is stable across rescans. A unit without an interface that carries the control report
    /// is left out.
    static func controlInterfaceIndices(interfaces: [HIDInterfaceInfo]) -> [Int] {
        struct Unit: Hashable { let pid: Int; let locationID: Int }
        let units = Dictionary(grouping: interfaces.indices.filter {
            info(pid: interfaces[$0].pid) != nil
                && interfaces[$0].maxFeatureReportSize >= HIDDeviceSelection.controlReportSize
        }) { Unit(pid: interfaces[$0].pid, locationID: interfaces[$0].locationID) }
        return units
            .sorted { a, b in
                a.key.locationID != b.key.locationID ? a.key.locationID < b.key.locationID : a.key.pid < b.key.pid
            }
            .compactMap { _, members in
                members.max { HIDDeviceSelection.controlScore(interfaces[$0]) < HIDDeviceSelection.controlScore(interfaces[$1]) }
            }
    }
}

/// What an accessory was last set to from MacRazer, saved per model. The extended-matrix
/// commands can set an effect but not read one back, so this is the only record of it.
struct AccessoryLighting: Codable, Equatable, Sendable {
    /// nil until MacRazer has set one: the accessory's own effect can't be read.
    var effect: LightingEffect?
    var color: RGB
    var brightness: Int
    /// The wave's speed byte (`WaveSpeed`). Optional so lighting saved before it existed
    /// still decodes; nil is the standard speed.
    var waveSpeed: UInt8?

    static let unknown = AccessoryLighting(effect: nil, color: RGB(r: 0x44, g: 0xD6, b: 0x2C), brightness: 100)
}

/// A wireless accessory's charge, as last read.
struct AccessoryBattery: Equatable, Sendable {
    var percent: Int
    var charging: Bool
    /// The last read got an answer. False while the accessory sleeps, is switched off or is out
    /// of range: the card then dims the charge it knew.
    var isCurrent = true

    /// The charge to show after a read. `raw` is the level byte, nil when the read failed; 0 is
    /// what a device still waking answers, so it counts as no reading, as it does for the
    /// mouse. `charging` is nil when only that read failed, and then keeps what it was.
    static func after(_ previous: AccessoryBattery?, raw: UInt8?, charging: Bool?) -> AccessoryBattery? {
        guard let raw, raw != 0 else {
            var known = previous
            known?.isCurrent = false
            return known
        }
        return AccessoryBattery(percent: RazerCommands.batteryPercent(fromRaw: raw),
                                charging: charging ?? previous?.charging ?? false)
    }
}

extension LightingEffect: Codable {}

extension AccessoryLighting {
    /// An effect this build doesn't know (one added later) reads as nil, "never set", rather
    /// than failing the whole record and losing the colour and brightness with it.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        effect = (try? c.decodeIfPresent(String.self, forKey: .effect))?.flatMap(LightingEffect.init(rawValue:))
        color = try c.decode(RGB.self, forKey: .color)
        brightness = try c.decode(Int.self, forKey: .brightness)
        waveSpeed = try c.decodeIfPresent(UInt8.self, forKey: .waveSpeed)
    }
}

/// Who sets an accessory's colours while Razer Synapse is running, as the person chose.
enum AccessoryLightingOwner: String {
    case macRazer
    case synapse
}

/// Razer Synapse, if it's running. It drives the same lighting and may set its own colours
/// again on a reconnect or a wake.
enum SynapseDetector {
    /// Razer's Mac apps ship under `com.razerzone.`. The name is a fallback for a build
    /// whose bundle id doesn't follow that.
    static func isSynapse(bundleID: String?, name: String?) -> Bool {
        if let bundleID, bundleID.lowercased().hasPrefix("com.razerzone.") { return true }
        return name?.localizedCaseInsensitiveContains("Synapse") ?? false
    }
}
