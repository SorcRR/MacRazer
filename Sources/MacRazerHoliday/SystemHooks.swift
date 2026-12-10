// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit

/// The system settings the decorations follow, in one place.
enum ReduceMotion {
    static var isOn: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func observe(_ handler: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { _ in handler() }
    }

    static func observeWake(_ handler: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in handler() }
    }

    /// The screens going dark or coming back: display sleep, system sleep, the lock screen and
    /// switching to another user. `handler` gets whether anyone can see the screen now.
    static func observeScreens(_ handler: @escaping @Sendable (Bool) -> Void) -> [NSObjectProtocol] {
        let center = NSWorkspace.shared.notificationCenter
        let dark: [Notification.Name] = [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                                         NSWorkspace.sessionDidResignActiveNotification]
        let lit: [Notification.Name] = [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification,
                                        NSWorkspace.sessionDidBecomeActiveNotification]
        return dark.map { name in center.addObserver(forName: name, object: nil, queue: .main) { _ in handler(false) } }
            + lit.map { name in center.addObserver(forName: name, object: nil, queue: .main) { _ in handler(true) } }
    }
}
