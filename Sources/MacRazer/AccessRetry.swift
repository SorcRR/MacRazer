// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import IOKit.hid
import os

/// macOS can answer a try at something it guards (opening the mouse, an event tap, posting a
/// click) with a prompt over whatever the user is doing. So a refused try is never repeated on
/// MacRazer's own accord without an end: these two types say when it may be. The user looking
/// (the popover, the Buttons page, Re-check) or a grant always allows another.

/// At most `limit` tries within `window` seconds, then none until `reset`. Once over the limit
/// it stays shut, however long it has been. Thread safe.
final class AccessRetryLimit: Sendable {
    private struct State {
        var tries: [TimeInterval] = []
        var shut = false
    }
    private let limit: Int
    private let window: TimeInterval
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(limit: Int, window: TimeInterval) {
        self.limit = limit
        self.window = window
    }

    /// Counts one try at `now` (seconds on a monotonic clock) and says whether it may go ahead.
    func allows(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        state.withLock { state in
            guard !state.shut else { return false }
            state.tries.removeAll { now - $0 > window }
            state.tries.append(now)
            if state.tries.count > limit { state.shut = true }
            return !state.shut
        }
    }

    var isShut: Bool { state.withLock { $0.shut } }

    func reset() { state.withLock { $0 = State() } }
}

/// Whether the mouse may be opened. The battery poll opens it again every few seconds while it
/// can't be read. Once macOS refuses for want of Input Monitoring, no open is tried until Input
/// Monitoring reads as granted when it didn't at the refusal, or the user looks (`userLooked`).
/// Meanwhile an open fails at once with the same error, so everything that shows it stays as it
/// was. Thread safe.
final class HIDOpenGate: Sendable {
    static let shared = HIDOpenGate(granted: {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    })

    /// Nil while opens may be tried, else whether Input Monitoring read as granted at the refusal.
    private let refusal = OSAllocatedUnfairLock<Bool?>(initialState: nil)
    private let granted: @Sendable () -> Bool

    init(granted: @escaping @Sendable () -> Bool) { self.granted = granted }

    /// Asked before every open. Reads Input Monitoring only after a refusal.
    var mayOpen: Bool {
        guard let grantedThen = refusal.withLock({ $0 }) else { return true }
        guard !grantedThen, granted() else { return false }
        refusal.withLock { $0 = nil }
        return true
    }

    /// Told how every open went.
    func opened(_ result: IOReturn) {
        guard result == kIOReturnNotPermitted else { return }
        let now = granted()
        refusal.withLock { $0 = now }
    }

    func userLooked() { refusal.withLock { $0 = nil } }

    /// `IOHIDDeviceOpen`, shared, unless the gate is shut.
    func open(_ device: IOHIDDevice) -> IOReturn {
        guard mayOpen else { return kIOReturnNotPermitted }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        opened(result)
        return result
    }
}
