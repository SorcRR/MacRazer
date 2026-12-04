// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

extension View {
    /// `onChange(of:initial:_:)` on macOS 14 and later, called exactly as before. macOS 13 has
    /// only `onChange(of:perform:)`, which hands over the new value alone, so the old one is
    /// the value this view was built with, captured when the body ran.
    @ViewBuilder
    func onChangeCompat<V: Equatable>(of value: V, initial: Bool = false,
                                      _ action: @escaping (_ oldValue: V, _ newValue: V) -> Void) -> some View {
        if #available(macOS 14, *) {
            onChange(of: value, initial: initial, action)
        } else {
            onChange(of: value) { [value] new in action(value, new) }
                .onAppear { if initial { action(value, value) } }
        }
    }
}

/// SF Symbols the app uses that are newer than macOS 13's set, which would draw nothing there.
/// Each is used from the macOS version that has it; older versions get the closest older one.
enum CompatSymbol {
    /// SF Symbols 5 (macOS 14).
    static var battery75: String {
        if #available(macOS 14, *) { "battery.75percent" } else { "battery.75" }
    }
    /// SF Symbols 5 (macOS 14).
    static var dropHalfFull: String {
        if #available(macOS 14, *) { "drop.halffull" } else { "drop.fill" }
    }
    /// SF Symbols 6 (macOS 15).
    static var profiles: String {
        if #available(macOS 15, *) { "person.crop.square.on.square.angled" } else { "person.2.crop.square.stack" }
    }

    /// The older symbols the ones above fall back to. Only macOS 13 draws them, and tests run
    /// on newer macOS, so a test checks each name exists there (old names stay as aliases).
    /// Add a new fallback here too.
    static let fallbacks = ["battery.75", "drop.fill", "person.2.crop.square.stack"]
}
