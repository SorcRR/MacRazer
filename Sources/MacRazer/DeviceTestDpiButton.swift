// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import IOKit.hid

/// The Bluetooth test's DPI button check: what a mouse sends when its DPI button is tapped and
/// held in driver mode (`BLEProtocol.DeviceMode`). It answers what
/// `RazerDevices.dpiButtonPrivateKeys` needs to know before a model can have its DPI button
/// remapped. The Cobra HyperSpeed's were found the same way, with `GestureDebugLog`.
///
/// One run, on the person's word: it writes driver mode, listens, and writes normal mode back.
extension DeviceReport {
    static let maxTraceEvents = 48

    /// Schema 8.
    struct DpiButtonData: Codable, Equatable, Sendable {
        var driver: DpiButtonPhase?
        var driverWrite: DriverWrite?
        /// Normal mode was read back after the run. Nil when nothing was written.
        var restored: Bool?

        /// The run got as far as listening.
        var listened: Bool { driver != nil && (driverWrite == .written || driverWrite == .alreadySet) }
        var presses: DpiButtonPresses { driver?.presses ?? .init() }

        /// Whether the check may run again: the mouse is known to be back in normal mode and
        /// kept its link, or nothing was written. Done pressed too soon looks the same as a
        /// mouse that sends nothing, so even a run that heard nothing can be repeated.
        var canRepeat: Bool {
            driverWrite == .unreadable || (listened && restored == true && driver?.linkDropped == false)
        }

        /// This run's data after `earlier`. One that went well but heard less, a tap without the
        /// hold say, doesn't replace the earlier one, nor does one that couldn't read the mode.
        func following(_ earlier: DpiButtonData?) -> DpiButtonData {
            guard let earlier, earlier.listened else { return self }
            if driverWrite == .unreadable { return earlier }
            return canRepeat && presses.kinds < earlier.presses.kinds ? earlier : self
        }
    }

    /// The presses in a stretch of listening.
    struct DpiButtonPresses: Equatable, Sendable {
        var taps = 0
        var holds = 0
        var kinds: Int { (taps > 0 ? 1 : 0) + (holds > 0 ? 1 : 0) }
        var both: Bool { kinds == 2 }
    }

    /// How the switch to driver mode went (`BluetoothDevice.setDeviceMode`).
    enum DriverWrite: String, Codable, Sendable {
        case written, alreadySet, unreadable, notTaken, notReadBack
    }

    /// One stretch of listening.
    struct DpiButtonPhase: Codable, Equatable, Sendable {
        var events: [TraceEvent] = []
        /// The mouse went off Bluetooth during the run. Kept, unlike in the DPI and lighting
        /// checks: whether driver mode costs a mouse its link is part of what this asks.
        var linkDropped = false
        /// When the person was asked to press, on the events' clock. Nil when they never were.
        var askedAt: Int?
        /// The device mode read before and after listening.
        var mode: Int?
        var modeAfter: Int?
        /// The live DPI reply before and after, in hex as it came. A change means the mouse
        /// still acted on its DPI buttons itself.
        var dpiBefore: String?
        var dpiAfter: String?
        /// Messages heard but left out, to keep the report small.
        var eventsDropped: Int?
        /// When listening ended, on the events' clock. Nil while it goes on: a press still down
        /// then is counted only once it has ended.
        var listenedUntil: Int?

        /// A signal that stays down this long is a hold. The Cobra HyperSpeed's tap lasts 55 ms.
        static let holdMs = 400

        /// The taps and holds since the person was asked to press. A hold is a signal that stayed
        /// down, or one on the same report that an earlier tap didn't send: a mouse may have a
        /// short signal for it. The middle and side buttons are recorded but aren't counted.
        /// A notice (report 5) or a message over Razer's service has no release, so each counts
        /// as a tap. A press still down when listening ended is timed to that end.
        var presses: DpiButtonPresses {
            var presses = DpiButtonPresses()
            guard let askedAt else { return presses }
            var down: [String: (ms: Int, signal: String)] = [:]
            var tapSignals: [String: Set<String>] = [:]
            func ended(_ press: (ms: Int, signal: String), from source: String, at ms: Int?) {
                // A signal an earlier tap didn't send is a hold, however long it lasted.
                let newSignal = tapSignals[source]?.contains(press.signal) == false
                if newSignal || ms.map({ $0 - press.ms >= Self.holdMs }) == true {
                    presses.holds += 1
                } else {
                    presses.taps += 1
                    tapSignals[source, default: []].insert(press.signal)
                }
            }
            for event in events where event.ms >= askedAt && !(3...5).contains(event.button ?? 0) {
                guard let report = event.report, report != MouseNoticeReport.reportID else {
                    if event.couldBePress { presses.taps += 1 }
                    continue
                }
                let source = event.button.map { "button \($0)" } ?? "report \(report)"
                let signal = event.button == nil ? event.bytes ?? "hidden" : source
                let isDown = event.down ?? event.couldBePress
                if let press = down[source] {
                    if isDown, press.signal == signal { continue }
                    // Another signal with no release in between says nothing about how long.
                    ended(press, from: source, at: isDown ? nil : event.ms)
                    down[source] = nil
                }
                if isDown { down[source] = (event.ms, signal) }
            }
            // Still down when listening ended, as when Done is clicked mid-hold: timed to the end.
            // Not while listening goes on, so the screen doesn't count a hold that hasn't happened.
            if let listenedUntil {
                for (source, press) in down.sorted(by: { $0.value.ms < $1.value.ms }) {
                    ended(press, from: source, at: listenedUntil)
                }
            }
            return presses
        }
    }

    /// One message from the mouse.
    struct TraceEvent: Codable, Equatable, Sendable {
        var ms: Int
        /// The HID input report's id. Nil for a message over Razer's Bluetooth service.
        var report: Int?
        /// 0 for a mouse button.
        var length: Int
        /// The first `DpiButtonRecorder.maxBytes` bytes in hex. Nil for a keyboard report that
        /// holds anything but F13 to F20 (`GestureDebugReportFilter`): that could be typing.
        var bytes: String?
        /// A mouse button in the pointer report, by its HID usage, and whether it went down or
        /// up. The report itself is left out: it carries every movement.
        var button: Int?
        var down: Bool?

        /// False for what the mouse sends without a press: its heartbeat and battery notices,
        /// and an input report with nothing in it, which the switch to driver mode also causes.
        var couldBePress: Bool {
            guard let report, button == nil, let bytes else { return true }
            let digits = Array(bytes)
            let raw = stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }
            switch MouseNoticeReport.notice(reportID: report, bytes: raw) {
            case .heartbeat?, .battery?: return false
            default: return raw.contains { $0 != 0 && Int($0) != report }
            }
        }
    }
}

/// Collects what the mouse sends, from the HID callback on the main thread and the Bluetooth
/// queue, on one clock. Each source has its own share of the list, so a mouse that sends a
/// heartbeat can't crowd out its buttons.
final class DpiButtonRecorder: @unchecked Sendable {
    static let maxPerSource = 24
    static let maxBytes = 20

    private let lock = NSLock()
    private let now: () -> TimeInterval
    /// Called with the presses so far when they change, on whichever thread the message came.
    private let onPresses: (@Sendable (DeviceReport.DpiButtonPresses) -> Void)?
    /// When the person was asked to press.
    private var askedAt: Int?
    private var presses = DeviceReport.DpiButtonPresses()
    private let start: TimeInterval
    private var events: [DeviceReport.TraceEvent] = []
    private var counts: [Int?: Int] = [:]
    private var dropped = 0
    private var held: Set<Int> = []

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         onPresses: (@Sendable (DeviceReport.DpiButtonPresses) -> Void)? = nil) {
        self.now = now
        self.onPresses = onPresses
        start = now()
    }

    private var elapsedMs: Int { max(0, Int((now() - start) * 1000)) }

    /// The person is asked to press now: what came before isn't a press.
    func ask() -> Int {
        lock.lock()
        defer { lock.unlock() }
        let ms = elapsedMs
        askedAt = ms
        return ms
    }

    /// An input report. Pointer reports are skipped: their buttons come through `heardButton`.
    func heard(reportID: Int, bytes: [UInt8], pointer: Set<Int>, keyboard: Set<Int>) {
        switch GestureDebugReportFilter.verdict(reportID: reportID, bytes: bytes, pointer: pointer, keyboard: keyboard) {
        case .pointer: return
        case .hidden: add(report: reportID, length: bytes.count, bytes: nil)
        case .shown: add(report: reportID, length: bytes.count, bytes: bytes)
        }
    }

    /// A button in a pointer report. Left and right are left out, as in `ButtonCapture`: the
    /// person clicks Done with this mouse.
    func heardButton(_ button: Int, down: Bool, reportID: Int) {
        guard (3...0xFFFF).contains(button) else { return }
        lock.lock()
        let changed = down ? held.insert(button).inserted : held.remove(button) != nil
        lock.unlock()
        if changed { add(report: reportID, length: 0, bytes: nil, button: button, down: down) }
    }

    /// A message over Razer's Bluetooth service that answers nothing the test asked.
    func heardOverService(_ bytes: [UInt8]) { add(report: nil, length: bytes.count, bytes: bytes) }

    private func add(report: Int?, length: Int, bytes: [UInt8]?, button: Int? = nil, down: Bool? = nil) {
        lock.lock()
        guard events.count < DeviceReport.maxTraceEvents, counts[report, default: 0] < Self.maxPerSource else {
            dropped += 1
            lock.unlock()
            return
        }
        counts[report, default: 0] += 1
        events.append(.init(ms: elapsedMs, report: report, length: length,
                            bytes: bytes.map { DeviceTestSteps.hex($0.prefix(Self.maxBytes)) }, button: button, down: down))
        // From what's kept, so the screen never says more than the report will show.
        let heard = DeviceReport.DpiButtonPhase(events: events, askedAt: askedAt).presses
        let changed = heard != presses
        presses = heard
        lock.unlock()
        if changed { onPresses?(heard) }
    }

    func finish(_ phase: inout DeviceReport.DpiButtonPhase) {
        lock.lock()
        defer { lock.unlock() }
        phase.events = events
        phase.eventsDropped = dropped == 0 ? nil : dropped
        phase.listenedUntil = elapsedMs
    }
}

/// Listens to one mouse's whole input reports, as `GestureDebugHIDWatch` does for the trace,
/// and to the buttons in its pointer reports, and hands them to a recorder. Main thread only. Needs Input Monitoring.
final class DpiButtonCapture {
    /// Only ever touched on the main thread, where its device's callbacks run.
    private final class Source: @unchecked Sendable {
        let device: IOHIDDevice
        let buffer: UnsafeMutablePointer<UInt8>
        let size: Int
        let ids: (pointer: Set<Int>, keyboard: Set<Int>)
        let recorder: DpiButtonRecorder

        init(device: IOHIDDevice, size: Int, recorder: DpiButtonRecorder) {
            self.device = device
            self.size = size
            self.recorder = recorder
            ids = GestureDebugHIDWatch.reportIDs(of: device)
            buffer = .allocate(capacity: size)
        }

        deinit { buffer.deallocate() }
    }

    private var sources: [Source] = []

    /// Whether anything opened. False without Input Monitoring or with the mouse gone.
    func start(vendorID: Int, productID: Int, recorder: DpiButtonRecorder) -> Bool {
        for device in HIDDevice.devices(matching: [
            kIOHIDVendorIDKey as String: vendorID,
            kIOHIDProductIDKey as String: productID,
        ]) {
            let size = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0
            guard size > 0, IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { continue }
            let source = Source(device: device, size: size, recorder: recorder)
            IOHIDDeviceRegisterInputReportCallback(device, source.buffer, size, { context, _, _, _, reportID, report, length in
                guard let context else { return }
                let source = Unmanaged<Source>.fromOpaque(context).takeUnretainedValue()
                source.recorder.heard(reportID: Int(reportID),
                                      bytes: Array(UnsafeBufferPointer(start: report, count: max(0, length))),
                                      pointer: source.ids.pointer, keyboard: source.ids.keyboard)
            }, Unmanaged.passUnretained(source).toOpaque())
            IOHIDDeviceRegisterInputValueCallback(device, { context, _, _, value in
                guard let context else { return }
                let source = Unmanaged<Source>.fromOpaque(context).takeUnretainedValue()
                let element = IOHIDValueGetElement(value)
                let reportID = Int(IOHIDElementGetReportID(element))
                guard Int(IOHIDElementGetUsagePage(element)) == kHIDPage_Button, source.ids.pointer.contains(reportID) else { return }
                source.recorder.heardButton(Int(IOHIDElementGetUsage(element)), down: IOHIDValueGetIntegerValue(value) != 0,
                                            reportID: reportID)
            }, Unmanaged.passUnretained(source).toOpaque())
            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            sources.append(source)
        }
        return !sources.isEmpty
    }

    func stop() {
        for source in sources {
            IOHIDDeviceRegisterInputReportCallback(source.device, source.buffer, source.size, nil, nil)
            IOHIDDeviceRegisterInputValueCallback(source.device, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(source.device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceClose(source.device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        // The buffers go on the next turn of the run loop, not under a report being delivered.
        let finished = sources
        sources = []
        DispatchQueue.main.async { withExtendedLifetime(finished) {} }
    }
}

/// The mouse the check may have left in driver mode, kept across launches: set before the
/// write, cleared once normal mode is read back. A mouse with `dpiButtonPrivateKeys` isn't
/// kept, since `MouseController` looks after its mode.
enum DpiButtonLeftover {
    static let key = "deviceTestDriverModeMouse"

    static func mark(_ name: String, defaults: UserDefaults = .standard) { defaults.set(name, forKey: key) }
    static func clear(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
    static func name(defaults: UserDefaults = .standard) -> String? { defaults.string(forKey: key) }
}

extension DeviceTestSteps {
    static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    /// How long the check listens, unless the person presses Done sooner.
    static let dpiButtonSeconds: Double = 40

    /// Models never put in driver mode here. The Basilisk V3 X HyperSpeed: another project saw
    /// its Bluetooth link fail on that write (`RazerDevices.dpiButtonPrivateKeys`).
    static let dpiButtonExcluded: Set<Int> = [0x00BA]

    /// Whether the check can run on the mouse in this report: Razer's service answered, and the
    /// model isn't one to leave alone, by either id it gives.
    static func offersDpiButtonCheck(_ report: DeviceReport) -> Bool {
        report.device.connection == .bluetooth && report.identify.outcome == .passed
            && !dpiButtonExcluded.contains(report.device.productID)
            && !(report.bluetooth?.pnpProductID.map(dpiButtonExcluded.contains) ?? false)
    }

    private static func readMode(_ channel: BluetoothReadChannel) throws -> UInt16 {
        guard let mode = BLEProtocol.parseDeviceMode(try channel.read(.deviceModeGet)) else {
            throw BLEProtocol.DeviceModeError.unreadable
        }
        return mode
    }

    private static func liveDPI(_ channel: BluetoothReadChannel) -> String? {
        (try? channel.read(.liveDPIGet)).map { hex($0.prefix(DpiButtonRecorder.maxBytes)) }
    }

    /// Reads the mode and DPI, waits while the person presses, and reads both again.
    private static func listen(_ channel: BluetoothReadChannel, recorder: DpiButtonRecorder,
                               wait: () -> Void) -> DeviceReport.DpiButtonPhase {
        var phase = DeviceReport.DpiButtonPhase()
        phase.mode = (try? readMode(channel)).map(Int.init)
        phase.dpiBefore = liveDPI(channel)
        phase.askedAt = recorder.ask()
        wait()
        phase.dpiAfter = liveDPI(channel)
        phase.modeAfter = (try? readMode(channel)).map(Int.init)
        return phase
    }

    struct DriverRun: Equatable, Sendable {
        var phase: DeviceReport.DpiButtonPhase
        var write: DeviceReport.DriverWrite
        var restored: Bool?
    }

    /// The check. Reads the mode, and writes driver mode only when that answered. Listens
    /// only when the mouse reads as being in it. Normal mode goes back after any write that went
    /// out, answered or not. `beforeWrite` runs just before the write.
    static func dpiButtonDriver(_ channel: BluetoothModeChannel, recorder: DpiButtonRecorder,
                                beforeWrite: () -> Void, wait: () -> Void) -> DriverRun {
        var run = DriverRun(phase: .init(), write: .written, restored: nil)
        do {
            let change = try BluetoothDevice.setDeviceMode(.driver, readFirst: true, read: { try readMode(channel) }, write: {
                beforeWrite()
                try channel.writeDeviceMode($0)
            })
            run.write = change == .alreadySet ? .alreadySet : .written
            run.phase = listen(channel, recorder: recorder, wait: wait)
        } catch BLEProtocol.DeviceModeError.unreadable {
            run.write = .unreadable
        } catch BLEProtocol.DeviceModeError.notReadBack(let mode) {
            run.write = .notReadBack
            run.phase.modeAfter = mode.map(Int.init)
        } catch {
            run.write = .notTaken
        }
        recorder.finish(&run.phase)
        if run.write != .unreadable { run.restored = restoreNormalMode(channel) }
        return run
    }

    /// Writes normal mode and reads it back, twice at most.
    static func restoreNormalMode(_ channel: BluetoothModeChannel) -> Bool {
        for _ in 0..<2 {
            try? channel.writeDeviceMode(.normal)
            if (try? readMode(channel)) == BLEProtocol.DeviceMode.normal.value { return true }
        }
        return false
    }

    /// For a mouse an earlier run may have left in driver mode: reads the mode, and writes only
    /// when it is. True once it reads as normal.
    static func recoverNormalMode(_ channel: BluetoothModeChannel) -> Bool {
        guard let mode = try? readMode(channel) else { return false }
        return mode == BLEProtocol.DeviceMode.normal.value || restoreNormalMode(channel)
    }
}
