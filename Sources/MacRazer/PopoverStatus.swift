// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// What the popover says about a mouse it can't reach. Kept out of the view so tests can
/// check which message wins.
enum PopoverStatus {
    /// The card shown under the header while the mouse is unreachable.
    enum Notice: Equatable {
        case bluetooth
        case heldByAnotherApp
        /// Razer's own software is running, by these names, and the mouse is in trouble.
        case razerSoftware([String])
    }

    /// `noMouse`: no mouse name known, so the no-mouse card is up and says it there instead.
    /// `razerSoftware` and `mouseTrouble` (see `mouseTrouble(...)`): Razer's software only
    /// gets a word when the mouse is failing too. Synapse sits beside MacRazer without harm
    /// on some Macs, so it running on its own is no reason to say anything.
    static func notice(connected: Bool, onBluetooth: Bool, held: Bool, noMouse: Bool,
                       razerSoftware: [String] = [], mouseTrouble: Bool = false) -> Notice? {
        if !connected {
            if onBluetooth { return .bluetooth }
            if held && !noMouse { return .heldByAnotherApp }
        }
        if mouseTrouble && !razerSoftware.isEmpty && !noMouse { return .razerSoftware(razerSoftware) }
        return nil
    }

    /// How long after a failed write the mouse still counts as failing.
    static let writeFailureWindow: TimeInterval = 10 * 60

    /// The mouse isn't taking commands: a change failed in the last `writeFailureWindow`, and
    /// since the mouse last connected (`connectedSince`: one sent to a sleeping mouse, which
    /// then woke, doesn't count), or a
    /// mouse without a battery reads offline while still plugged in (`deviceKnown`: a cable
    /// pulled out forgets the name). A mouse with a battery reading offline is most likely
    /// asleep, which says nothing about Razer's software, so that alone isn't trouble. Nor is
    /// one another app holds or one on Bluetooth: those have their own notices.
    static func mouseTrouble(connected: Bool, deviceKnown: Bool, hasBattery: Bool, held: Bool,
                             onBluetooth: Bool, lastWriteFailure: Date?, connectedSince: Date? = nil,
                             now: Date) -> Bool {
        guard !held, !onBluetooth, deviceKnown else { return false }
        if connected, let failed = lastWriteFailure, now.timeIntervalSince(failed) < writeFailureWindow,
           now >= failed, failed >= (connectedSince ?? .distantPast) { return true }
        return !connected && !hasBattery
    }

    /// `listed`: the mouse is in the app's table. One there that isn't fully supported has
    /// controls that should work and haven't been confirmed by a test yet: "untested". One
    /// the table doesn't know only gets what the app guesses: "limited support".
    static func headerSubtitle(connected: Bool, supported: Bool, listed: Bool = true, reconnecting: Bool,
                               onBluetooth: Bool, deviceKnown: Bool, held: Bool) -> String {
        if reconnecting && !connected { return "Reconnecting…" }
        if connected {
            if supported { return "Connected" }
            return listed ? "Connected · untested" : "Connected · limited support"
        }
        if onBluetooth { return "On Bluetooth" }
        // Before "Offline": a mouse held from launch has no name yet, but it is plugged in.
        if held { return "In use by another app" }
        if deviceKnown { return "Offline" }
        return "Connect a Razer mouse"
    }
}

/// The advice for a mouse another app holds exclusively (#139), shared by the popover and
/// the device test so they say the same thing.
enum HeldByAnotherApp {
    static let title = "Another app is using this mouse"
    static let apps = "Apps that remap keys or mice can do this, like Karabiner-Elements, SteerMouse or USB Overdrive."
    static let popoverDetail = "An app has taken the mouse for itself, so MacRazer can't reach it. \(apps) Turn off that app's control of this mouse, and MacRazer finds it again on its own."
    static let deviceTestWarning = "Another app has taken your mouse for itself, so the test can't reach it. \(apps) Turn off that app's control of this mouse and press Start again."
}

/// What the popover and the device test say about Razer's own software (Synapse and its
/// helpers, found by `RemapSoftware.razerProcesses`). Shared so they say the same thing.
enum RazerSoftwareWarning {
    static let popoverTitle = "Razer software may be blocking MacRazer"

    static func popoverDetail(_ names: [String]) -> String {
        "\(running(names)) The mouse isn't taking changes. Quit it, or uninstall it if this keeps happening."
    }

    static let deviceTestTitle = "Razer software is running"

    static func deviceTestDetail(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        return "\(DeviceTestVerdict.names(names)) may block MacRazer. Quitting \(names.count == 1 ? "it" : "them") first gives a clearer result."
    }

    private static func running(_ names: [String]) -> String {
        "Razer software is running: \(DeviceTestVerdict.names(names))."
    }
}
