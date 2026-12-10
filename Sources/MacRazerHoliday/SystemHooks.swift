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

    /// When the last unlock notification came.
    var unlockedAt: Date?

    var lit: Bool { !displaysAsleep && !systemAsleep && !locked && !switchedAway }

    /// How long after an unlock notification a "locked" read from the system is taken as stale.
    static let unlockGrace: TimeInterval = 10

    /// From the lock notifications.
    mutating func setLocked(_ locked: Bool, at now: Date = Date()) {
        self.locked = locked
        unlockedAt = locked ? nil : now
    }

    /// The system's session says locked. Ignored just after an unlock notification: a fast
    /// unlock (Touch ID, Apple Watch) can come before the wake, while the system still says
    /// locked, and no other unlock would follow. A real lock sends its own notification.
    mutating func systemSaysLocked(at now: Date = Date()) {
        if let unlockedAt, now.timeIntervalSince(unlockedAt) < Self.unlockGrace { return }
        locked = true
    }

    /// Back from another user: coming in through the login window may not send an unlock, so
    /// being back counts as unlocked.
    mutating func sessionBecameActive() {
        switchedAway = false
        locked = false
    }
}

/// Whether anyone can see the screens: awake, unlocked and this user's session in front. Each
/// part is set by its own notification. The system's session dictionary is read at launch (a
/// launch behind the lock screen gets no lock notification) and again on every wake, where a
/// locked screen says so. Its lock key is private and only there while locked, so only a
/// "locked" counts: a missing key changes nothing and the notifications decide. Should a macOS
/// drop the key, the worst is a missed unlock leaving the game still until the next lock and
/// unlock, never one running behind the lock screen.
@MainActor
final class ScreenWatch {
    /// Called after each notification, with whether the screens are seen now. The game keeps
    /// the last value and ignores repeats.
    var onChange: ((Bool) -> Void)?
    private(set) var state: ScreenState
    nonisolated(unsafe) private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// The lock notifications, delivered at once: a menu bar app is almost never the active
    /// one, and by default the system holds distributed notifications for inactive apps.
    private var lockObserver: LockObserver?

    init() {
        state = ScreenState()
        let workspace = NSWorkspace.shared.notificationCenter
        watch(workspace, NSWorkspace.screensDidSleepNotification) { $0.displaysAsleep = true }
        watch(workspace, NSWorkspace.screensDidWakeNotification) { $0.displaysAsleep = false; Self.recheckLock(&$0) }
        watch(workspace, NSWorkspace.willSleepNotification) { $0.systemAsleep = true }
        watch(workspace, NSWorkspace.didWakeNotification) { $0.systemAsleep = false; Self.recheckLock(&$0) }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.switchedAway = true }
        watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionBecameActive() }
        lockObserver = LockObserver { [weak self] locked in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.state.setLocked(locked)
                self.onChange?(self.state.lit)
            }
        }
        // Read after the observers are in, so a lock during launch can't fall between.
        Self.recheckLock(&state)
        state.switchedAway = !Self.onConsole
    }

    deinit {
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    var lit: Bool { state.lit }

    private static var session: [String: Any]? { CGSessionCopyCurrentDictionary() as? [String: Any] }
    /// True when the system says the screen is locked.
    private static var sessionLocked: Bool { session?["CGSSessionScreenIsLocked"] as? Bool ?? false }
    private static var onConsole: Bool { session?[kCGSessionOnConsoleKey as String] as? Bool ?? true }

    /// At launch and on a wake, by then settled: locked if the system says so.
    private static func recheckLock(_ state: inout ScreenState) {
        if sessionLocked { state.systemSaysLocked() }
    }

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

/// `com.apple.screenIsLocked` and `screenIsUnlocked` with `.deliverImmediately`, which only the
/// selector form of the distributed center takes.
private final class LockObserver: NSObject {
    private let handler: (Bool) -> Void

    init(_ handler: @escaping (Bool) -> Void) {
        self.handler = handler
        super.init()
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(locked), name: Notification.Name("com.apple.screenIsLocked"),
                           object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(unlocked), name: Notification.Name("com.apple.screenIsUnlocked"),
                           object: nil, suspensionBehavior: .deliverImmediately)
    }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    @objc private func locked() { onMain { self.handler(true) } }
    @objc private func unlocked() { onMain { self.handler(false) } }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}
