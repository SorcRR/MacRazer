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

/// What decides whether anyone can see the screens. Kept apart from the notifications so
/// the tests can drive it.
struct ScreenState: Equatable {
    var displaysAsleep = false, systemAsleep = false, locked = false, switchedAway = false

    var lit: Bool { !displaysAsleep && !systemAsleep && !locked && !switchedAway }

    /// Back from another user: coming in through the login window may not send an unlock, so
    /// being back counts as unlocked.
    mutating func sessionBecameActive() {
        switchedAway = false
        locked = false
    }
}

/// Whether anyone can see the screens: awake, unlocked and this user's session in front. Each
/// part is set by its own notification. The system's session dictionary is read only at
/// launch, as a hint: a launch behind the lock screen (an update's relaunch) gets no lock
/// notification. Its lock key is private, so a missing one means unlocked.
@MainActor
final class ScreenWatch {
    /// Called after each notification, with whether the screens are seen now. The game keeps
    /// the last value and ignores repeats.
    var onChange: ((Bool) -> Void)?
    private(set) var state: ScreenState
    nonisolated(unsafe) private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
        state = ScreenState(locked: Self.lockedAtLaunch, switchedAway: !Self.onConsoleAtLaunch)
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
        watch(workspace, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false }
        watch(workspace, NSWorkspace.willSleepNotification) { $0.systemAsleep = true }
        watch(workspace, NSWorkspace.didWakeNotification) { $0.systemAsleep = false }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.switchedAway = true }
        watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionBecameActive() }
        watch(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        watch(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
    }

    deinit {
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    var lit: Bool { state.lit }

    private static var session: [String: Any]? { CGSessionCopyCurrentDictionary() as? [String: Any] }
    private static var lockedAtLaunch: Bool { session?["CGSSessionScreenIsLocked"] as? Bool ?? false }
    private static var onConsoleAtLaunch: Bool { session?[kCGSessionOnConsoleKey as String] as? Bool ?? true }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name,
                       _ change: @escaping @MainActor (inout ScreenState) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(&self.state)
                self.onChange?(self.state.lit)
            }
        }))
    }
}
