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
}

/// Whether anyone can see the screens: awake, unlocked and this user's session in front. Each
/// is kept on its own, so a display waking on the lock screen doesn't count as seen.
@MainActor
final class ScreenWatch {
    var onChange: ((Bool) -> Void)?
    private(set) var lit = true
    private var displaysAsleep = false, systemAsleep = false, locked = false, sessionInactive = false
    nonisolated(unsafe) private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
        watch(workspace, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false }
        watch(workspace, NSWorkspace.willSleepNotification) { $0.systemAsleep = true }
        watch(workspace, NSWorkspace.didWakeNotification) { $0.systemAsleep = false }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        watch(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        watch(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
    }

    deinit {
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (ScreenWatch) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(self)
                self.update()
            }
        }))
    }

    private func update() {
        let now = !displaysAsleep && !systemAsleep && !locked && !sessionInactive
        guard now != lit else { return }
        lit = now
        onChange?(now)
    }
}
