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

/// Whether a HID interface may be opened. The battery poll opens the mouse again every few seconds
/// while it can't be read. Once macOS refuses an interface for want of Input Monitoring, it isn't
/// opened again until Input Monitoring is newly granted or the user looks (`userLooked`). A
/// refusal while it reads as granted gets a few more tries first (`triesWhileGranted`), as macOS
/// may be about to apply the grant. Meanwhile an open fails at once with the same error, so
/// everything that shows it stays as it was.
///
/// Per interface, since macOS doesn't guard them all alike: a refused keyboard interface says
/// nothing about a dock. Thread safe.
final class HIDOpenGate: Sendable {
    static let shared = HIDOpenGate(granted: {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    })
    static let triesWhileGranted = 3

    /// Refusals in a row, and whether Input Monitoring read as granted at the last one.
    private struct Refusal {
        var granted: Bool
        var count: Int
    }
    /// By interface (`key(for:)`), so it holds no more entries than there are kinds of interface.
    private let refusals = OSAllocatedUnfairLock<[String: Refusal]>(initialState: [:])
    private let granted: @Sendable () -> Bool

    init(granted: @escaping @Sendable () -> Bool) { self.granted = granted }

    /// Asked before every open. Reads Input Monitoring only after a refusal.
    func mayOpen(_ key: String) -> Bool {
        guard let refusal = refusals.withLock({ $0[key] }) else { return true }
        if refusal.granted { return refusal.count < Self.triesWhileGranted }
        return granted()
    }

    /// Told how every open went.
    func opened(_ key: String, _ result: IOReturn) {
        guard result == kIOReturnNotPermitted else {
            refusals.withLock { $0[key] = nil }
            return
        }
        let now = granted()
        refusals.withLock { all in
            let before = all[key].flatMap { $0.granted == now ? $0.count : nil } ?? 0
            all[key] = Refusal(granted: now, count: before + 1)
        }
    }

    func userLooked() { refusals.withLock { $0 = [:] } }

    /// The same after a replug, which a registry id isn't: a mouse coming and going must not get
    /// a fresh try each time.
    private static func key(for device: IOHIDDevice) -> String {
        [kIOHIDVendorIDKey, kIOHIDProductIDKey, kIOHIDTransportKey, kIOHIDPrimaryUsagePageKey,
         kIOHIDPrimaryUsageKey, kIOHIDMaxInputReportSizeKey, kIOHIDMaxFeatureReportSizeKey]
            .map { IOHIDDeviceGetProperty(device, $0 as CFString).map { "\($0)" } ?? "-" }
            .joined(separator: ":")
    }

    /// `IOHIDDeviceOpen`, shared, unless the gate is shut for this interface.
    func open(_ device: IOHIDDevice) -> IOReturn {
        let key = Self.key(for: device)
        guard mayOpen(key) else { return kIOReturnNotPermitted }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        opened(key, result)
        return result
    }
}
