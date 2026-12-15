// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// Where a light sits on the mouse: its name on the Lights page, and where the page's drawing
/// lights up. Per model rather than per LED group, since a group isn't the same light on
/// every mouse (the side keypad is 0x05 on one Naga and 0x11 on another).
enum LightPlace: Equatable {
    case logo, scrollWheel, underneath, sidePanel

    var title: String {
        switch self {
        case .logo: return "Logo"
        case .scrollWheel: return "Scroll wheel"
        case .underneath: return "Underneath"
        case .sidePanel: return "Side panel"
        }
    }

    /// An SF Symbol.
    var symbol: String {
        switch self {
        case .logo: return "seal.fill"
        case .scrollWheel: return "arrow.up.and.down"
        case .underneath: return "light.max"
        case .sidePanel: return "square.grid.3x3.fill"
        }
    }
}

/// One light that holds a brightness of its own, and the level it was last read at or set to.
struct SeparateLight: Equatable, Identifiable {
    let led: UInt8
    let place: LightPlace
    /// Percent.
    var level: Int
    var id: UInt8 { led }
}

/// Where the Lights page's sliders are, ahead of what the mouse has confirmed.
struct LightSliders: Equatable {
    /// From a drag until the mouse takes the level.
    private var moved: [UInt8: Double] = [:]
    /// The last percent sent and not confirmed yet.
    private var sent: [UInt8: Int] = [:]

    func value(of light: SeparateLight) -> Double { moved[light.led] ?? Double(light.level) }

    mutating func move(_ led: UInt8, to value: Double) { moved[led] = value }

    /// The slider was let go at `percent`. False when there is nothing to send: a click on the
    /// knob changes nothing, and mustn't un-mark the active profile.
    mutating func letGo(_ light: SeparateLight, at percent: Int) -> Bool {
        guard percent != sent[light.led] ?? light.level else { return false }
        sent[light.led] = percent
        return true
    }

    /// The mouse's levels changed. A light that didn't keeps its slider, as does one whose
    /// slider has moved on since the write that just landed.
    mutating func levelsChanged(from old: [SeparateLight], to new: [SeparateLight]) {
        for light in new where !old.contains(light) {
            let led = light.led
            if let waiting = sent[led] {
                // An earlier write landed, with a newer one behind it.
                if light.level != waiting, old.first(where: { $0.led == led })?.level != waiting { continue }
                sent[led] = nil
                // This one's, and the slider is being moved again.
                if light.level == waiting, let value = moved[led], Int(value) != waiting { continue }
            }
            moved[led] = nil
        }
    }

    /// A write failed: back to what the lights have.
    mutating func reset() { self = LightSliders() }
}

extension Collection where Element == SeparateLight {
    /// What the main slider shows, and the level "Match all" sets.
    var brightest: Int { map(\.level).max() ?? 0 }
    var differ: Bool { contains { $0.level != first?.level } }
}
