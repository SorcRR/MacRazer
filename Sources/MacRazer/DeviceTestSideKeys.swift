// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Carbon.HIToolbox
import IOKit.hid

/// The side buttons part of the device test's side keypad step: for a mouse whose side buttons
/// type keys, whether MacRazer could tell them from the keyboard, and why not when it can't.
///
/// It reads only. Nothing is written to the mouse and nothing is seized. The person presses each
/// side button once, in order, then Done. Meanwhile the production `SideKeyListener` hears the
/// mouse's own HID channel, and a listen-only event tap at the head of the session, like the
/// remapper's, times the same keys as macOS delivers them. `SideKeyTiming` then plays both back
/// through a `SideKeyMatcher`, so the report says what remapping would have done.
///
/// What the tap may look at: the key codes of `SideKeys.models`, plus, for a mouse not in that
/// table or on a link a report hasn't verified yet (`SideKeyModel.unverified`), the key code of
/// any key the mouse itself sends during the check. The list only grows from what the mouse
/// sends. A verified link never grows it: a keyboard paired to the same dongle could send its
/// keys under the mouse's product id. For a mouse outside the table or an unverified link, a
/// key not on the list yet has its code, direction and time held in memory, in case the mouse
/// sends it within 100 ms of the tap. It's dropped at the next key or edge after that, or when
/// the check ends.
/// Every other key is dropped on its key code before anything else is read from it, and a
/// press of a listed key the mouse didn't send is only counted. The tap exists only while the
/// step waits for presses.
extension DeviceReport {
    /// Schema 10. All counts are of key downs unless named otherwise. Times in microseconds.
    struct SideKeysData: Codable, Equatable, Sendable {
        var permissions = Permissions()
        /// Whether Secure Input (a password field) was on as the check started and ended. While
        /// it is on, macOS gives event taps no keys.
        var secureInput: SecureInput?
        var clock: Clock?
        /// The mouse's HID devices that have keyboard page inputs, at most 8.
        var keyboards: [Keyboard] = []
        /// One per key the mouse sent, at most 32. For a verified table link, only its row's keys,
        /// in the order first heard. For another mouse, every key, by usage.
        var keys: [Key] = []
        /// Keys left out of `keys` to fit the report under the Worker's size
        /// (`DeviceReportOutput.fitted`). Nil when none were.
        var keysDropped: Int?
        /// Other inputs the mouse itself sent, not on the keyboard page, in `ButtonsData.seen`'s
        /// form ("0c:e9"), at most 16. A mouse whose side buttons were set to other things.
        var other: [String] = []
        var model: ModelCheck?
        /// Key downs the tap saw for a key it may look at, with no record from the mouse. It may
        /// be the person typing on the keyboard, so never which key.
        var unmatchedTap = 0
        /// Key downs from the mouse the tap never paired with an event.
        var unmatchedMouse = 0
        /// The mouse sent a down for a key it already held.
        var repeatsFromMouse = false
        /// Apps that posted one of the keys during the check (`KeystrokeCapture.postedBy`'s rule).
        var posted: [String] = []
        /// How long it listened, in seconds.
        var seconds = 0
        /// Done, or the time ran out.
        var ended: Ending?

        enum Ending: String, Codable, Sendable { case done, timeout }

        struct Permissions: Codable, Equatable, Sendable {
            var inputMonitoring = false
            var accessibility = false
            /// The listener opened the mouse.
            var listener = false
            /// The tap started.
            var tap = false
        }

        struct SecureInput: Codable, Equatable, Sendable {
            var atStart: Bool
            var atEnd: Bool
        }

        struct Clock: Codable, Equatable, Sendable {
            /// `mach_timebase_info`.
            var numer: Int
            var denom: Int
            /// How the tap's event stamps read (`EventTimestamp`): "nanoseconds", "ticks",
            /// "unusable", or "mixed". Nil when the tap saw nothing.
            var stamps: String?
        }

        struct Keyboard: Codable, Equatable, Sendable {
            /// Its place in `device.interfaces`, when one fits.
            var interface: Int?
            var transport: String?
            /// How many input elements it has on the keyboard page.
            var elements: Int
            var reportIDs: [Int]
        }

        struct Key: Codable, Equatable, Sendable {
            /// Its place in `keys`, from 1: the order first heard for a verified table link, by usage
            /// for another.
            var order: Int
            /// Its side button number in the model's row (`SideKeys.models`), nil when it isn't in one.
            var index: Int?
            /// The keyboard page usage. 0 in a public copy of a mouse whose keys are listed by
            /// usage (`DeviceReportOutput.publicCopy`).
            var usage: Int
            /// Downs and ups from the mouse, copies left out.
            var downs: Int
            var ups: Int
            /// Copies of an edge dropped (one press from two HID devices), and the widest gap
            /// between two copies.
            var copies: Int
            var copyGapUs: Int?
            /// Downs and ups the tap saw that paired with the mouse's.
            var tapDowns: Int
            var tapUps: Int
            /// Downs that would have been remapped.
            var matched: Int
            /// Downs the tap saw before the mouse's record arrived: the number would have
            /// been typed.
            var tapFirst: Int
            /// Tap stamp minus the mouse's, and tap arrival minus the mouse's, for each paired down.
            var stampUs: Spread?
            var arrivalUs: Spread?
            /// The keyboard type macOS gave the paired downs.
            var keyboardTypes: [Int]?
        }

        struct Spread: Codable, Equatable, Sendable {
            var min: Int
            var mid: Int
            var max: Int

            init(min: Int, mid: Int, max: Int) {
                (self.min, self.mid, self.max) = (min, mid, max)
            }

            /// Nil for no values. `mid` is the median, the upper one of an even count.
            init?(_ values: [Int]) {
                guard !values.isEmpty else { return nil }
                let sorted = values.sorted()
                self.init(min: sorted[0], mid: sorted[sorted.count / 2], max: sorted[sorted.count - 1])
            }
        }

        struct ModelCheck: Codable, Equatable, Sendable {
            /// The product has a row in `SideKeys.models`.
            var inTable: Bool
            /// For a row: its keys, how many of them were heard, and keys heard outside it.
            var rowKeys: Int?
            var rowHeard: Int?
            var extra: Int?

            /// Every key of the row heard, and nothing else.
            var complete: Bool { inTable && rowKeys == rowHeard && extra == 0 }
        }

        var matched: Int { keys.reduce(0) { $0 + $1.matched } }
        var mouseDowns: Int { keys.reduce(0) { $0 + $1.downs } }
        var tapFirst: Int { keys.reduce(0) { $0 + $1.tapFirst } }
        var copies: Int { keys.reduce(0) { $0 + $1.copies } }
    }
}

extension DeviceTestSteps {
    /// Whether the side buttons part runs: a mouse with a side keypad, or one whose button step
    /// heard a keyboard key from the mouse itself. On every link: it reads only.
    static func offersSideKeysCheck(_ report: DeviceReport) -> Bool {
        RazerDevices.hasSideKeypad(pid: report.device.productID)
            || report.buttons.data?.seen.contains(where: isSideButtonKey) == true
    }

    /// A button step entry that hints at side buttons typing keys: a keyboard page key, but
    /// not F13 to F24 (a DPI button's bridge, `RemapCheck.f20Usage`) or a modifier.
    static func isSideButtonKey(_ entry: String) -> Bool {
        let parts = entry.split(separator: ":")
        guard parts.count == 2, Int(parts[0], radix: 16) == kHIDPage_KeyboardOrKeypad,
              let usage = Int(parts[1], radix: 16) else { return false }
        return !(0x68...0x73).contains(usage) && !(0xE0...0xE7).contains(usage)
    }

    /// How long the side buttons part listens before it ends by itself.
    static let sideKeysSeconds: Double = 60
}

/// What the side buttons part heard, shared by the listener's queue and the tap on the main
/// thread. One lock, held for a few instructions.
final class SideKeyCheckRecorder: @unchecked Sendable {
    static let maxEdges = 2048
    static let maxTaps = 2048
    static let maxChannels = 32

    struct Snapshot: Equatable, Sendable {
        var edges: [SideKeyEdge] = []
        var taps: [SideKeyTapEvent] = []
        var channels: [SideKeyChannel] = []
    }

    /// How long a key the tap may not look at yet is held, for a recorder that `grows`: long
    /// enough for the mouse's own report of a key the tap saw first.
    static let holdNanoseconds: UInt64 = 100_000_000
    static let maxHeld = 16

    private let lock = NSLock()
    private var allowed: Set<Int>
    /// See `init`.
    let grows: Bool
    private var state = Snapshot()
    /// Tap events for keys not on the list yet, for at most `holdNanoseconds`, in memory only.
    /// One joins `taps` when the mouse sends its key in that time. The rest are dropped unread.
    private var held: [SideKeyTapEvent] = []

    /// `grows`: a key the mouse sends joins what the tap may look at. Off for a verified table
    /// link (`SideKeys.verifiedModel`), whose own keys are known: a keyboard paired to the same
    /// dongle can show up under the mouse's product id, and its keys then never reach the tap's
    /// list. On for an unverified link, whose keys a report has yet to confirm.
    init(allowed: Set<Int> = SideKeys.modelKeyCodes, grows: Bool = true) {
        self.allowed = allowed
        self.grows = grows
    }

    /// An edge from the mouse. A key it sends joins what the tap may look at, if `grows`, and
    /// the tap's events for it from just before join it too: the tap may see a press first.
    func edge(_ edge: SideKeyEdge) {
        lock.withLock {
            if grows {
                prune(now: edge.arrival)
                if edge.page == kHIDPage_KeyboardOrKeypad, let code = SideKeys.keyCode(usage: edge.usage),
                   allowed.insert(code).inserted {
                    for event in held where event.usage == edge.usage && state.taps.count < Self.maxTaps {
                        state.taps.append(event)
                    }
                    held.removeAll { $0.usage == edge.usage }
                }
            }
            if state.edges.count < Self.maxEdges { state.edges.append(edge) }
        }
    }

    /// A tap event: kept when its key is on the list, else held a moment for a recorder that
    /// `grows` and dropped by any other. Decided under the same lock as `edge`, so a key that
    /// joins the list meanwhile can't leave its event stranded in `held`.
    func offer(_ event: SideKeyTapEvent, keyCode: Int) {
        lock.withLock {
            if allowed.contains(keyCode) {
                if state.taps.count < Self.maxTaps { state.taps.append(event) }
                return
            }
            guard grows else { return }
            prune(now: event.arrival)
            if held.count >= Self.maxHeld { held.removeFirst() }
            held.append(event)
        }
    }

    private func prune(now: UInt64) {
        held.removeAll { now > $0.arrival && now - $0.arrival > Self.holdNanoseconds }
    }

    func device(_ event: SideKeyDeviceEvent) {
        guard case .added(let channel) = event else { return }
        lock.withLock { if state.channels.count < Self.maxChannels { state.channels.append(channel) } }
    }

    func allows(keyCode: Int) -> Bool { lock.withLock { allowed.contains(keyCode) } }

    func tap(_ event: SideKeyTapEvent) {
        lock.withLock { if state.taps.count < Self.maxTaps { state.taps.append(event) } }
    }

    var snapshot: Snapshot { lock.withLock { state } }
}

/// The side buttons part's listen-only event tap, at the head of the session like the
/// remapper's, on the main run loop like it. Listen-only, so it needs Input Monitoring and not
/// Accessibility, and it can't change or drop anything. Looks at a key's code first and lets
/// go of every key the recorder doesn't allow before anything else is read.
///
/// Main thread only.
final class SideKeyTestTap: @unchecked Sendable {
    private let recorder: SideKeyCheckRecorder
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var appNames: [pid_t: String?] = [:]

    init(recorder: SideKeyCheckRecorder) { self.recorder = recorder }

    /// The tap holds only an unretained pointer, so dropping the last reference ends it.
    deinit { stop() }

    var isRunning: Bool { tap != nil }

    /// False without Input Monitoring (macOS is not asked again here), or when macOS won't
    /// make the tap.
    func start() -> Bool {
        guard !isRunning else { return true }
        guard CGPreflightListenEventAccess() else { return false }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: Self.callback, userInfo: context)
        else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let owner = Unmanaged<SideKeyTestTap>.fromOpaque(userInfo).takeUnretainedValue()
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap = owner.tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown, .keyUp:
            // The key code first, and nothing more for a key that isn't allowed. Only for a mouse
            // outside the table is such a key held a moment, as the mouse may send it just after,
            // and then only its direction and when: no keyboard type, no app.
            let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let allowed = owner.recorder.allows(keyCode: code)
            guard allowed || owner.recorder.grows, let usage = SideKeys.usage(keyCode: code) else { break }
            let tapEvent = SideKeyTapEvent(
                usage: usage, isDown: type == .keyDown,
                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                stamp: event.timestamp, arrival: MachTime.nowNanoseconds(),
                keyboardType: allowed ? Int(event.getIntegerValueField(.keyboardEventKeyboardType)) : 0,
                postedBy: allowed ? owner.postedBy(event) : nil)
            owner.recorder.offer(tapEvent, keyCode: code)
        default: break
        }
        return Unmanaged.passUnretained(event)
    }

    /// As `KeystrokeCapture` tells a posted key: an app's process id, else not the HID
    /// system's state.
    private func postedBy(_ event: CGEvent) -> String? {
        let pid = pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
        if pid > 0 {
            if appNames[pid] == nil {
                appNames[pid] = .some(ButtonRemapper.appName(pid: pid).map { String($0.prefix(RemapSoftware.maxNameLength)) })
            }
            if let name = appNames[pid] ?? nil { return name }
        }
        let state = event.getIntegerValueField(.eventSourceStateID)
        return state == Int64(CGEventSourceStateID.hidSystemState.rawValue) ? nil : "unknown"
    }

    /// Whether a password field has Secure Input on now.
    static var secureInputOn: Bool { IsSecureEventInputEnabled() }
}
