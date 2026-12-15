// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The lighting effects the UI picker and saved profiles share. Raw values are what profiles
/// persist AND what the picker displays — renaming a case would orphan every saved profile's
/// effect (it decodes as a plain string and falls back to `.off`), so treat them as frozen.
enum LightingEffect: String, CaseIterable, Identifiable {
    case staticColor = "Static"
    case breathing = "Breathing"
    case spectrum = "Spectrum"
    case wave = "Wave"
    case off = "Off"
    var id: Self { self }

    /// The effect takes the lighting colour, so the colour controls apply to it.
    var usesColor: Bool { self == .staticColor || self == .breathing }

    /// The effect a colour pick lands on: Breathing keeps breathing in the new colour, any
    /// other effect switches to Static. Where effects can't be set (Bluetooth) it's always
    /// Static, the only one with a command there.
    func afterColorPick(effectsSupported: Bool = true) -> LightingEffect {
        self == .breathing && effectsSupported ? .breathing : .staticColor
    }
}

/// The latest value asked of a device that hasn't answered yet. Lighting is published only
/// once the device takes it, so a second click that lands before the first write answers
/// has to build on this, not on the published state. Only the latest request's answer
/// clears it: an older one finishing must not hide a newer one still queued.
struct PendingRequest<Value> {
    private(set) var value: Value?
    private var latest = 0

    /// Call when queueing a write. Returns the token to hand to `finish`.
    mutating func begin(_ value: Value) -> Int {
        latest &+= 1
        self.value = value
        return latest
    }

    /// Call when a write answers, success or not.
    mutating func finish(_ token: Int) {
        if token == latest { value = nil }
    }
}

/// A named, switchable snapshot of everything the popover lets you configure: DPI, polling rate,
/// lighting, and button remaps. The physical "profile" button on the mouse only cycles DPI
/// stages in firmware — there's no onboard multi-profile storage or button-press notification to
/// hook into, so switching profiles is an app-side action taken from the popover.
struct MouseProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var dpi: Int
    var pollRate: Int
    var brightness: Int // percent; the brightest light's when `lightLevels` is set
    /// Raw value of `LightingEffect` — stored as a string so one unrecognized value can't
    /// fail the whole profiles array's decode. Read through `lightingEffect`.
    var effect: String
    /// Only meaningful when the effect `usesColor` (static or breathing).
    var color: RGB

    var lightingEffect: LightingEffect { LightingEffect(rawValue: effect) ?? .off }
    var buttonMappings: [Int: RemapAction]
    /// The onboard DPI stage table (what the mouse's DPI button cycles). Optional so
    /// profiles saved before this existed keep decoding (they apply without touching the
    /// stage table, exactly as they always did).
    var dpiStages: [Int]?
    /// The wave's speed byte (`WaveSpeed`). Optional for the same reason: older profiles
    /// apply at whatever speed the slider has.
    var waveSpeed: UInt8?
    /// Each light's percent by LED group, when they were set apart (`SeparateLight`). Nil, as
    /// in older profiles, puts every light at `brightness`.
    var lightLevels: [Int: Int]?
    /// False for a profile saved on a link that can't read or change its polling rate
    /// (`RazerDeviceInfo.ignoresPollingWrites`): `pollRate` is then only a placeholder, and
    /// applying the profile leaves the rate alone, on the mouse's cable too. Nil, as in every
    /// other profile, means it sets the rate. Apart from `pollRate`, which builds without this
    /// need to decode the profiles at all.
    var setsPollRate: Bool?

    var appliesPollRate: Bool { setsPollRate ?? true }

    /// What the profile sets `led` to.
    func level(of led: UInt8) -> Int { max(0, min(lightLevels?[Int(led)] ?? brightness, 100)) }

    init(name: String, dpi: Int, pollRate: Int, brightness: Int, effect: String, color: RGB,
         buttonMappings: [Int: RemapAction], dpiStages: [Int]? = nil, waveSpeed: UInt8? = nil,
         lightLevels: [Int: Int]? = nil, setsPollRate: Bool? = nil) {
        self.id = UUID()
        self.name = name
        self.dpi = dpi
        self.pollRate = pollRate
        self.brightness = brightness
        self.effect = effect
        self.color = color
        self.buttonMappings = buttonMappings
        self.dpiStages = dpiStages
        self.waveSpeed = waveSpeed
        self.lightLevels = lightLevels
        self.setsPollRate = setsPollRate
    }

    /// One-line summary shown under a profile's name in the manage page. `effect` is empty
    /// for profiles saved on mice without lighting — don't show a lighting mode they can't have.
    /// `showsPollRate` is false on a link that can't change its polling rate. A profile that
    /// doesn't set the rate never shows one.
    func summary(showsPollRate: Bool = true) -> String {
        (["\(dpi) DPI"] + (showsPollRate && appliesPollRate ? ["\(pollRate) Hz"] : []) + (effect.isEmpty ? [] : [effect]))
            .joined(separator: " · ")
    }
}

/// Per-device persistence for `[MouseProfile]`, following the same UserDefaults pattern as
/// `ButtonRemapper`'s mapping storage (JSON-encoded `Data` under a device-keyed string).
struct ProfileStore {
    private static func key(forDevice deviceKey: String) -> String { "profiles-\(deviceKey)" }
    private static func activeKey(forDevice deviceKey: String) -> String { "activeProfileID-\(deviceKey)" }

    static func profiles(forDevice deviceKey: String) -> [MouseProfile] {
        guard let data = UserDefaults.standard.data(forKey: key(forDevice: deviceKey)),
              let decoded = try? JSONDecoder().decode([MouseProfile].self, from: data) else { return [] }
        return decoded
    }

    static func save(_ profiles: [MouseProfile], forDevice deviceKey: String) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        UserDefaults.standard.set(data, forKey: key(forDevice: deviceKey))
    }

    static func activeProfileID(forDevice deviceKey: String) -> UUID? {
        guard let raw = UserDefaults.standard.string(forKey: activeKey(forDevice: deviceKey)) else { return nil }
        return UUID(uuidString: raw)
    }

    static func setActiveProfileID(_ id: UUID?, forDevice deviceKey: String) {
        if let id {
            UserDefaults.standard.set(id.uuidString, forKey: activeKey(forDevice: deviceKey))
        } else {
            UserDefaults.standard.removeObject(forKey: activeKey(forDevice: deviceKey))
        }
    }

    /// Drops a device key's profile storage entirely — used after its contents were
    /// migrated to another key.
    static func removeStorage(forDevice deviceKey: String) {
        UserDefaults.standard.removeObject(forKey: key(forDevice: deviceKey))
        UserDefaults.standard.removeObject(forKey: activeKey(forDevice: deviceKey))
    }
}
