// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import IOKit
import IOKit.hid

/// One change of a key or button on the mouse's own HID channel.
struct SideKeyEdge: Equatable, Sendable {
    let page: Int
    let usage: Int
    let isDown: Bool
    /// The hardware timestamp, in nanoseconds since startup (`MachTime`).
    let at: UInt64
    /// When the listener got it, on the same clock.
    let arrival: UInt64
    /// Which of the mouse's HID devices sent it, numbered by the listener.
    let source: Int
    /// The device already held the key down (for a down) or up (for an up): not a change. A
    /// mouse that sends the same down twice shows up here, and it's never a new press.
    let repeated: Bool
}

/// One HID device of the mouse the listener kept, and what it carries.
struct SideKeyChannel: Equatable, Sendable {
    let source: Int
    let transport: String?
    let usagePage: Int
    let usage: Int
    let maxInputReportSize: Int
    let maxFeatureReportSize: Int
    /// Its input elements on the keyboard page (0x07), and the report ids they come in.
    let keyElements: Int
    let reportIDs: [Int]
}

enum SideKeyDeviceEvent: Equatable, Sendable {
    case added(SideKeyChannel)
    case removed(source: Int)
}

/// Which inputs a listener passes on.
enum SideKeyScope: Equatable, Sendable {
    /// Only these keyboard page usages, on HID devices that have keyboard page inputs:
    /// remapping, which wants nothing but a model's side keys.
    case keys(Set<Int>)
    /// Every keyboard page key (0x04 to 0xE7), mouse buttons from 3 up, and consumer controls,
    /// on every HID device of the mouse: the device test, which shows what each button sends.
    case everything

    /// Whether an input is passed on. Never the pointer, the wheel, or left and right clicks.
    func passes(page: Int, usage: Int) -> Bool {
        switch (self, page) {
        case (.keys(let usages), kHIDPage_KeyboardOrKeypad): return usages.contains(usage)
        case (.keys, _): return false
        case (.everything, kHIDPage_KeyboardOrKeypad): return (0x04...0xE7).contains(usage)
        case (.everything, kHIDPage_Button): return (3...0xFFFF).contains(usage)
        case (.everything, kHIDPage_Consumer): return (0x01...0xFFFF).contains(usage)
        case (.everything, _): return false
        }
    }

    /// The element matching for the manager, so nothing else wakes the listener: moving the
    /// mouse sends Generic Desktop values, which never reach the callback.
    var valueMatching: [[String: Int]] {
        switch self {
        case .keys: return [[kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad]]
        case .everything:
            return [kHIDPage_KeyboardOrKeypad, kHIDPage_Button, kHIDPage_Consumer].map { [kIOHIDElementUsagePageKey: $0] }
        }
    }

    /// Whether a HID device is kept: for `.keys`, only one with keyboard page inputs.
    func keeps(keyElements: Int) -> Bool {
        if case .keys = self { return keyElements > 0 }
        return true
    }
}

/// Where side button edges come from. The app's is `SideKeyListener`; tests hand edges over
/// themselves.
protocol SideKeySource: AnyObject {
    var isRunning: Bool { get }
    /// Starts listening to the mouse `productID` of `vendorID`, without seizing it. `onEdge`
    /// and `onDevice` run on the listener's own queue, never the main thread. False when it
    /// can't: Input Monitoring isn't granted, or the mouse's HID devices wouldn't open. A start
    /// always begins anew: a running listener is stopped first.
    func start(vendorID: Int, productID: Int, scope: SideKeyScope,
               onEdge: @escaping @Sendable (SideKeyEdge) -> Void,
               onDevice: @escaping @Sendable (SideKeyDeviceEvent) -> Void) -> Bool
    func stop()
    /// Whether a start would open the mouse now, by opening and closing it at once.
    func canWatch(vendorID: Int, productID: Int) -> Bool
}

/// Listens to one mouse's own HID devices for keys, with each key's hardware timestamp. Never
/// seizes: the keys still reach macOS, and the event tap decides what happens to them.
///
/// One `IOHIDManager` per start, on a serial queue of its own at user interactive priority, so
/// a busy main thread doesn't hold edges back. The manager follows the rules of
/// IOHIDManager.h: the queue is set once, every callback is registered before activation, a
/// stop cancels it, it is let go only once its cancel handler ran, and a cancelled one is
/// never used again. Callbacks from a stopped start are dropped.
///
/// Matches vendor and product only, and checks both again on each device handed over. The
/// matching callback brings the mouse back by itself after it went away (a reconnect, a
/// wake): nothing polls. Element matching keeps pointer movement out, so moving the mouse
/// wakes nothing. Needs Input Monitoring, checked before opening: opening without it would
/// show the system prompt.
///
/// The trace (`GestureDebugLog`) gets a `SIDEKEY` line when it starts, stops, and when a
/// device of the mouse comes or goes. Never which key.
///
/// `start` and `stop` from the main thread.
final class SideKeyListener: SideKeySource, @unchecked Sendable {
    private var session: Session?

    var isRunning: Bool { session != nil }

    /// The vendor id a product is matched with: a model's own link from `SideKeys`, else
    /// Bluetooth's for a product the registry has on Bluetooth, else Razer's.
    static func vendorID(productID: Int) -> Int {
        if let vendor = SideKeys.vendorID(productID: productID) { return vendor }
        return RazerDevices.connection(pid: productID) == .bluetooth ? BLEProtocol.vendorId : Razer.vendorId
    }

    private static func matching(vendorID: Int, productID: Int) -> CFDictionary {
        [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID] as CFDictionary
    }

    private static func number(_ device: IOHIDDevice, _ key: String) -> Int? {
        IOHIDDeviceGetProperty(device, key as CFString) as? Int
    }

    /// Whether a device a match handed over is the mouse asked for.
    static func accepts(vendorID: Int?, productID: Int?, wantedVendor: Int, wantedProduct: Int) -> Bool {
        vendorID == wantedVendor && productID == wantedProduct
    }

    func canWatch(vendorID: Int, productID: Int) -> Bool {
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else { return false }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, Self.matching(vendorID: vendorID, productID: productID))
        let open = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        defer { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        // Only the devices with keys count, as in a start: the pointer's opens without Input
        // Monitoring, so it alone says nothing about whether the keys can be heard.
        let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []).filter { !Self.keyElements($0).isEmpty }
        return DpiPrivateKeyWatcher.startWorks(managerOpen: open, present: devices.count,
                                               opened: open == kIOReturnSuccess ? devices.count : Self.openable(devices))
    }

    /// The keyboard page inputs of `device`: the side keys come on such a device only.
    static func keyElements(_ device: IOHIDDevice) -> [IOHIDElement] {
        (IOHIDDeviceCopyMatchingElements(device, [kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad] as CFDictionary,
                                         IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] ?? [])
            .filter { [kIOHIDElementTypeInput_Button, kIOHIDElementTypeInput_Misc, kIOHIDElementTypeInput_Axis]
                .contains(IOHIDElementGetType($0)) }
    }

    /// How many of `devices` open on their own, each closed again at once: when the manager's
    /// open fails for one of them, the others may still listen.
    static func openable(_ devices: Set<IOHIDDevice>) -> Int {
        devices.filter { device in
            guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return false }
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            return true
        }.count
    }

    func start(vendorID: Int, productID: Int, scope: SideKeyScope,
               onEdge: @escaping @Sendable (SideKeyEdge) -> Void,
               onDevice: @escaping @Sendable (SideKeyDeviceEvent) -> Void) -> Bool {
        stop()
        let what = String(format: "vendor %04x product %04x", vendorID, productID)
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else {
            GestureDebugLog.log("SIDEKEY listener not started for \(what): Input Monitoring is not granted")
            return false
        }
        let session = Session(vendorID: vendorID, productID: productID, scope: scope, onEdge: onEdge, onDevice: onDevice)
        let (open, present, opened) = session.activate()
        GestureDebugLog.log("SIDEKEY listener started for \(what): open=\(HIDDevice.HIDError.hex(open)), \(opened) of \(present) devices")
        // Opened with none of the mouse's devices there: the matching callback brings them.
        guard DpiPrivateKeyWatcher.startWorks(managerOpen: open, present: present, opened: opened) else {
            session.cancel()
            GestureDebugLog.log("SIDEKEY listener stopped: the mouse wouldn't open")
            return false
        }
        self.session = session
        return true
    }

    func stop() {
        guard let session else { return }
        self.session = nil
        session.cancel()
        GestureDebugLog.log("SIDEKEY listener stopped")
    }

    deinit { session?.cancel() }

    /// One start: its manager, its queue, and the state the callbacks keep. Everything but
    /// `stopped` is touched on `queue` only, once activated.
    private final class Session: @unchecked Sendable {
        let vendorID: Int
        let productID: Int
        let scope: SideKeyScope
        let onEdge: @Sendable (SideKeyEdge) -> Void
        let onDevice: @Sendable (SideKeyDeviceEvent) -> Void
        let queue = DispatchQueue(label: "MacRazer.sideKeys", qos: .userInteractive)
        /// Guards `manager` and `stopped`, the two things `cancel` touches from the main thread.
        private let lock = NSLock()
        /// Kept until the cancel handler ran, as IOHIDManager.h asks.
        private var manager: IOHIDManager?
        /// Set by `cancel`, so values already on the queue go nowhere.
        private var stopped = false
        /// The devices kept, by their source number.
        private var devices: [(device: IOHIDDevice, source: Int)] = []
        /// What each device holds down now, as page << 16 | usage.
        private var held: [Int: Set<Int>] = [:]
        private var nextSource = 0

        init(vendorID: Int, productID: Int, scope: SideKeyScope,
             onEdge: @escaping @Sendable (SideKeyEdge) -> Void,
             onDevice: @escaping @Sendable (SideKeyDeviceEvent) -> Void) {
            self.vendorID = vendorID
            self.productID = productID
            self.scope = scope
            self.onEdge = onEdge
            self.onDevice = onDevice
        }

        /// Creates, registers, opens and activates the manager. Returns the open's result and
        /// how many of the mouse's devices are there now.
        /// The manager's open result, the mouse's devices there, and how many of those open.
        /// One the manager couldn't open (held exclusively elsewhere) doesn't stop the rest.
        func activate() -> (IOReturn, Int, Int) {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatching(manager, SideKeyListener.matching(vendorID: vendorID, productID: productID))
            IOHIDManagerSetInputValueMatchingMultiple(manager, scope.valueMatching as CFArray)
            // Retained for the callbacks until the cancel handler runs.
            let context = Unmanaged.passRetained(self).toOpaque()
            IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
                guard let context else { return }
                Unmanaged<Session>.fromOpaque(context).takeUnretainedValue().added(device)
            }, context)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
                guard let context else { return }
                Unmanaged<Session>.fromOpaque(context).takeUnretainedValue().removed(device)
            }, context)
            IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
                guard let context else { return }
                Unmanaged<Session>.fromOpaque(context).takeUnretainedValue().received(value)
            }, context)
            IOHIDManagerSetDispatchQueue(manager, queue)
            IOHIDManagerSetCancelHandler(manager) { [self] in
                // On the queue, after the last callback: now the manager may go.
                lock.withLock { self.manager = nil }
                Unmanaged<Session>.fromOpaque(context).release()
            }
            let open = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            let found = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []).filter {
                SideKeyListener.accepts(vendorID: SideKeyListener.number($0, kIOHIDVendorIDKey),
                                        productID: SideKeyListener.number($0, kIOHIDProductIDKey),
                                        wantedVendor: vendorID, wantedProduct: productID)
            }
            // Only the devices a start keeps count (`SideKeyScope.keeps`). The mouse's pointer
            // opens without Input Monitoring, so counting it would call a start that hears no
            // key a good one.
            .filter { scope.keeps(keyElements: SideKeyListener.keyElements($0).count) }
            let present = found.count
            let opened = open == kIOReturnSuccess ? present : SideKeyListener.openable(found)
            lock.withLock { self.manager = manager }
            IOHIDManagerActivate(manager)
            return (open, present, opened)
        }

        /// Stops every callback. The manager is closed and let go on the queue, by the cancel
        /// handler.
        func cancel() {
            let manager: IOHIDManager? = lock.withLock {
                stopped = true
                return self.manager
            }
            guard let manager else { return }
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerCancel(manager)
        }

        private var isStopped: Bool { lock.withLock { stopped } }

        private func added(_ device: IOHIDDevice) {
            guard !isStopped, !devices.contains(where: { CFEqual($0.device, device) }) else { return }
            let vendor = SideKeyListener.number(device, kIOHIDVendorIDKey)
            let product = SideKeyListener.number(device, kIOHIDProductIDKey)
            guard SideKeyListener.accepts(vendorID: vendor, productID: product, wantedVendor: vendorID, wantedProduct: productID) else {
                GestureDebugLog.log(String(format: "SIDEKEY listener passes over a device of vendor %04x product %04x",
                                           vendor ?? 0, product ?? 0))
                return
            }
            let keys = SideKeyListener.keyElements(device)
            guard scope.keeps(keyElements: keys.count) else { return }
            nextSource += 1
            devices.append((device, nextSource))
            let channel = SideKeyChannel(
                source: nextSource,
                transport: IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String,
                usagePage: SideKeyListener.number(device, kIOHIDPrimaryUsagePageKey) ?? 0,
                usage: SideKeyListener.number(device, kIOHIDPrimaryUsageKey) ?? 0,
                maxInputReportSize: SideKeyListener.number(device, kIOHIDMaxInputReportSizeKey) ?? 0,
                maxFeatureReportSize: SideKeyListener.number(device, kIOHIDMaxFeatureReportSizeKey) ?? 0,
                keyElements: keys.count,
                reportIDs: Set(keys.map { Int(IOHIDElementGetReportID($0)) }).sorted())
            GestureDebugLog.log(String(format: "SIDEKEY device added: product %04x, %@, %d key inputs",
                                       productID, channel.transport ?? "unknown link", keys.count))
            onDevice(.added(channel))
        }

        private func removed(_ device: IOHIDDevice) {
            guard let index = devices.firstIndex(where: { CFEqual($0.device, device) }) else { return }
            let source = devices.remove(at: index).source
            held.removeValue(forKey: source)
            GestureDebugLog.log(String(format: "SIDEKEY device removed: product %04x", productID))
            guard !isStopped else { return }
            onDevice(.removed(source: source))
        }

        private func received(_ value: IOHIDValue) {
            let arrival = MachTime.nowNanoseconds()
            guard !isStopped else { return }
            let element = IOHIDValueGetElement(value)
            let page = Int(IOHIDElementGetUsagePage(element)), usage = Int(IOHIDElementGetUsage(element))
            guard scope.passes(page: page, usage: usage) else { return }
            let device = IOHIDElementGetDevice(element)
            guard let source = devices.first(where: { CFEqual($0.device, device) })?.source else { return }
            let isDown = IOHIDValueGetIntegerValue(value) != 0
            let code = page << 16 | usage
            var holds = held[source] ?? []
            let repeated = holds.contains(code) == isDown
            if isDown { holds.insert(code) } else { holds.remove(code) }
            held[source] = holds
            onEdge(SideKeyEdge(page: page, usage: usage, isDown: isDown,
                               at: MachTime.nanoseconds(ticks: IOHIDValueGetTimeStamp(value)), arrival: arrival,
                               source: source, repeated: repeated))
        }
    }
}
