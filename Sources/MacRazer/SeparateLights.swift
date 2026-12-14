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

extension Collection where Element == SeparateLight {
    /// What the main slider shows, and the level "Match all" sets.
    var brightest: Int { map(\.level).max() ?? 0 }
    var differ: Bool { contains { $0.level != first?.level } }
}
