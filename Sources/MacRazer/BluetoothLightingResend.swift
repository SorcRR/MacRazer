// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// Gives a mouse its colour back when it returns over Bluetooth. A Basilisk V3 X HyperSpeed
/// forgets a colour set over Bluetooth when it sleeps, and wakes in Razer's colour cycle while
/// MacRazer still shows the colour that was picked.
///
/// Only the static colour, the one effect Bluetooth has a command for (`BLEProtocol.request`).
/// A mouse last set to anything else, or never set by MacRazer, is left alone.
///
/// Sent when the mouse first answers, and once more `settleDelay` later: a mouse that just
/// woke can take a setting and drop it again as it finishes starting, as the Cobra HyperSpeed
/// does with driver mode (`DpiDriverModeBook`).
///
/// No timer here: `MouseController` calls `sync` after an answered read, when the display
/// wakes, and once for the second send. Its device queue only.
struct BluetoothLightingResend {
    enum Occasion { case mouseAnswered, settled }
    /// `sent`: the caller comes back with `.settled` after `settleDelay`.
    enum Outcome: Equatable { case nothing, sent, sentAgain, failed }

    private enum State: Equatable {
        case idle
        case due(failures: Int)
        case settling
    }

    static let settleDelay: TimeInterval = 3
    /// Failed sends on one connection before it is left alone until the next.
    static let maxFailures = 3

    private var state = State.idle

    /// Whether the next answered read sends anything.
    var isDue: Bool { if case .due = state { true } else { false } }

    /// A new connection, or a wake: the mouse may have lost its colour.
    mutating func mayBeLost() { state = .due(failures: 0) }

    /// Lighting was just set on purpose, and it landed: that is what the mouse keeps.
    mutating func lightingSet() { state = .idle }

    /// `heldDark`: the lights are off with the display (`DisplaySleepLights`). Nothing is sent
    /// then, since a write could wake the display, and the colour waits for the lights.
    mutating func sync(_ dev: any RazerTransport, saved: MouseLightingStore.Saved?,
                       occasion: Occasion, heldDark: Bool) -> Outcome {
        switch (state, occasion) {
        case (.due, .mouseAnswered), (.settling, .settled): break
        default: return .nothing
        }
        guard let reports = Self.reports(for: dev, saved: saved) else { state = .idle; return .nothing }
        if heldDark {
            state = .due(failures: 0)
            return .nothing
        }
        do {
            try MouseController.writeLighting(reports, to: dev)
        } catch {
            if case .due(let failures) = state, failures + 1 < Self.maxFailures {
                state = .due(failures: failures + 1)
            } else {
                state = .idle
            }
            return .failed
        }
        guard occasion == .mouseAnswered else { state = .idle; return .sentAgain }
        state = .settling
        return .sent
    }

    /// The writes for the saved colour, or nil when there is none to give this mouse back.
    private static func reports(for dev: any RazerTransport, saved: MouseLightingStore.Saved?) -> [RazerReport]? {
        let pid = dev.productID
        let effects = RazerDevices.effects(pid: pid)
        guard dev.isBluetooth, let saved, saved.effect == .staticColor, effects.contains(.staticColor),
              RazerDevices.hasLighting(pid: pid), !RazerDevices.fixedColor(pid: pid) else { return nil }
        return MouseController.lightingCommand(.staticColor, color: saved.color, waveSpeed: WaveSpeed.standard,
                                               effects: effects, leds: RazerDevices.effectLeds(pid: pid)).reports
    }
}
