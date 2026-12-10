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
/// part is set by its own notification. The system's session dictionary is read at launch (a
/// launch behind the lock screen gets no lock notification) and again on every wake, so a
/// lost unlock corrects itself. Its lock key is private and only there while locked: no key
/// in a dictionary that's there means unlocked; no dictionary, the notifications decide.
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
                self.state.locked = locked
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
    /// Nil when the system doesn't say. The key is there only while locked.
    private static var sessionLocked: Bool? {
        guard let session else { return nil }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
    private static var onConsole: Bool { session?[kCGSessionOnConsoleKey as String] as? Bool ?? true }

    /// At launch and on a wake, by then settled: the system's word on the lock, when it has one.
    private static func recheckLock(_ state: inout ScreenState) {
        if let locked = sessionLocked { state.locked = locked }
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
