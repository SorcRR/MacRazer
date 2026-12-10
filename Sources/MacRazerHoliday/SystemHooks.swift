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

/// Whether anyone can see the screens: awake, unlocked and this user's session in front.
/// Sleep comes only as notifications; the lock and the session are read from the system each
/// time anything changes, and at launch, so a launch behind the lock screen or a missed
/// unlock after a user switch can't leave it wrong.
@MainActor
final class ScreenWatch {
    /// Called after each change of any of them, with whether the screens are seen now. The
    /// game keeps the last value and ignores repeats.
    var onChange: ((Bool) -> Void)?
    private var displaysAsleep = false, systemAsleep = false
    nonisolated(unsafe) private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
        watch(workspace, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false }
        watch(workspace, NSWorkspace.willSleepNotification) { $0.systemAsleep = true }
        watch(workspace, NSWorkspace.didWakeNotification) { $0.systemAsleep = false }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { _ in }
        watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { _ in }
        watch(distributed, Notification.Name("com.apple.screenIsLocked")) { _ in }
        watch(distributed, Notification.Name("com.apple.screenIsUnlocked")) { _ in }
    }

    deinit {
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    /// Seen now, the lock and the session as the system has them.
    var lit: Bool { !displaysAsleep && !systemAsleep && Self.sessionInFront }

    /// Unlocked and on the console. Assumed so if the system doesn't say.
    static var sessionInFront: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        let locked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        let onConsole = session[kCGSessionOnConsoleKey as String] as? Bool ?? true
        return !locked && onConsole
    }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (ScreenWatch) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(self)
                self.onChange?(self.lit)
            }
        }))
    }
}
