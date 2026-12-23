// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The effect and colour MacRazer last set on a mouse, saved per mouse (`deviceKey`). The
/// protocol can set an effect but not read one back, so without this every launch showed
/// Static in green, whatever the mouse was running. On a cable or a dongle it is only
/// shown: the mouse keeps what it was given. Over Bluetooth a mouse can forget its colour as it
/// sleeps, so there the static colour is sent again (`BluetoothLightingResend`).
struct MouseLightingStore {
    static let prefix = "mouseLighting-"

    struct Saved: Equatable {
        /// nil when the saved effect is one this build doesn't know (added later): the colour
        /// still counts.
        var effect: LightingEffect?
        var color: RGB
    }

    /// The stored form: the effect by its raw name, so an unknown one doesn't lose the colour.
    private struct Stored: Codable {
        var effect: String
        var color: RGB
    }

    var defaults: UserDefaults = .standard

    func load(forDevice key: String) -> Saved? {
        guard let data = defaults.data(forKey: Self.prefix + key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return nil }
        return Saved(effect: LightingEffect(rawValue: stored.effect), color: stored.color)
    }

    func save(effect: LightingEffect, color: RGB, forDevice key: String) {
        guard let data = try? JSONEncoder().encode(Stored(effect: effect.rawValue, color: color)) else { return }
        defaults.set(data, forKey: Self.prefix + key)
    }
}
