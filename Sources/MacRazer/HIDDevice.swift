// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import IOKit
import IOKit.hid
import os

/// Thin wrapper over IOKit's HID Manager for talking to the Razer dongle.
///
/// We send a `razer_report` as a HID *feature* report and read the response back as a
/// feature report — mirroring how OpenRazer issues USB control transfers and how
/// 1kc/razer-macos issues feature reports from macOS userspace. No kernel extension needed.
///
/// Report ID: OpenRazer control messages use report id 0x00. We pass reportID 0 to
/// IOHIDDeviceGetReport/SetReport and send the raw 90-byte buffer. If the device NAKs,
/// the next thing to try is prefixing a report-id byte — verify against razer-macos.
final class HIDDevice {

    enum HIDError: Error, CustomStringConvertible {
        case notFound
        case openFailed(IOReturn)
        case setReportFailed(IOReturn)
        case getReportFailed(IOReturn)
        case badResponse
        case timeout
        case commandFailed
        case notSupported

        /// How an IOReturn code shows in `description`, and in the text that stores it.
        static func hex(_ r: IOReturn) -> String { String(format: "0x%08x", UInt32(bitPattern: r)) }

        /// Another app holds the device exclusively (`errorLooksHeldByAnotherApp`).
        var isExclusiveAccess: Bool {
            switch self {
            case .openFailed(let r), .setReportFailed(let r), .getReportFailed(let r): return r == kIOReturnExclusiveAccess
            default: return false
            }
        }

        var description: String {
            let hex = Self.hex
            switch self {
            case .notFound: return "No Razer mouse found on USB (is the cable or 2.4GHz dongle plugged in?)"
            case .openFailed(let r): return "IOHIDDeviceOpen failed: \(hex(r))"
            case .setReportFailed(let r): return "SetReport failed: \(hex(r))"
            case .getReportFailed(let r): return "GetReport failed: \(hex(r))"
            case .badResponse: return "Malformed or mismatched response report"
            case .timeout: return "Device command timed out (known-finicky over the wireless dongle)"
            case .commandFailed: return "Device reported the command failed (status 0x03)"
            case .notSupported: return "Device reports the command as not supported (status 0x05)"
            }
        }
    }

    /// Whether an error string from a failed open/read means the macOS Input Monitoring
    /// permission is missing. `HIDError` renders IOReturn codes as hex only, so match
    /// kIOReturnNotPermitted's hex form — a "NotPermitted" substring never appears.
    static func errorLooksPermissionDenied(_ text: String) -> Bool {
        text.contains("0xe00002e2") // kIOReturnNotPermitted
    }

    /// Whether an error string from a failed open/read means another app holds the mouse
    /// exclusively (kIOReturnExclusiveAccess). MacRazer never opens a device that way, so it
    /// is always some other app: in #139 a wired Lancehead answered for a few seconds after
    /// each plug-in, then every open and write failed with this code.
    ///
    /// For text only, like a device test exchange's stored error. An error still in hand goes
    /// through `isHeldByAnotherApp`, which reads the code itself.
    static func errorLooksHeldByAnotherApp(_ text: String) -> Bool {
        text.contains(HIDError.hex(kIOReturnExclusiveAccess))
    }

    static func isHeldByAnotherApp(_ error: Error) -> Bool {
        (error as? HIDError)?.isExclusiveAccess ?? false
    }

    private let device: IOHIDDevice
    let productID: Int
    let productName: String
    /// Where the device sits on the USB bus. Stable for as long as it stays plugged in.
    let locationID: Int
    /// This interface's IORegistry entry ID. Each enumeration hands out new `IOHIDDevice`
    /// objects that never compare equal, so this is how a later listing finds the open one.
    let registryID: UInt64

    private init(device: IOHIDDevice) {
        self.device = device
        self.registryID = HIDDevice.registryID(of: device)
        self.productID = HIDDevice.intProp(device, kIOHIDProductIDKey) ?? 0
        self.locationID = HIDDevice.intProp(device, kIOHIDLocationIDKey) ?? 0
        self.productName = HIDDevice.productName(of: device)
    }

    /// The device's own USB product string, which works for any Razer mouse without a
    /// registry, else the registry's name for its PID.
    static func productName(of device: IOHIDDevice) -> String {
        let raw = strProp(device, kIOHIDProductKey)?.trimmingCharacters(in: .whitespaces)
        return (raw?.isEmpty == false ? raw! : RazerDevices.info(pid: intProp(device, kIOHIDProductIDKey) ?? 0)?.name) ?? "Razer Mouse"
    }

    private static func intProp(_ dev: IOHIDDevice, _ key: String) -> Int? {
        IOHIDDeviceGetProperty(dev, key as CFString) as? Int
    }
    private static func strProp(_ dev: IOHIDDevice, _ key: String) -> String? {
        IOHIDDeviceGetProperty(dev, key as CFString) as? String
    }

    /// Every HID interface matching `criteria` (an IOHID matching dictionary). The one place
    /// that builds a manager and enumerates, so a fix to the pattern lands once.
    static func devices(matching criteria: [String: Any]) -> [IOHIDDevice] {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, criteria as CFDictionary)
        guard let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
        return Array(set)
    }

    /// Enumerate every HID interface the matching device(s) expose. Do NOT open the
    /// manager — that grabs all interfaces (incl. the keyboard/mouse ones, which need
    /// Input Monitoring) and is what produced kIOReturnNotOpen. We only need the device
    /// list; opening happens per-device.
    /// All HID interfaces for the vendor (any product). We pick the right one by control score.
    static func matchingDevices(vendorId: Int) -> [IOHIDDevice] {
        devices(matching: [kIOHIDVendorIDKey as String: vendorId])
    }

    /// A Razer mouse plugged in by cable or dongle, found without opening anything.
    struct USBMouse: Equatable {
        let pid: Int
        let name: String
    }

    /// Every Razer mouse plugged in by cable or dongle, one entry per product. Listing devices
    /// needs no permission, so this works before Input Monitoring.
    ///
    /// Matched on an interface whose *primary* usage is Mouse. Matching any Mouse usage would
    /// also catch a keyboard that carries a pointer collection on one of its interfaces. A
    /// mouse's own pointer interface has it as the primary usage, as on the Cobra HyperSpeed
    /// (the capture in `HIDDeviceSelectionTests`) and as `HIDDeviceSelection` already assumes
    /// when it ranks devices. Product lines that are never mice are dropped by name on top,
    /// for a keyboard or keypad that still gets through, and so is any accessory MacRazer
    /// lights (`HIDDeviceSelection.listsAsMouse`). A mouse on Bluetooth isn't plugged in, even
    /// one that keeps the USB vendor id there (the Naga Pro).
    static func razerMice() -> [USBMouse] {
        var seen = Set<Int>()
        return devices(matching: [
            kIOHIDVendorIDKey as String: Razer.vendorId,
            kIOHIDPrimaryUsagePageKey as String: kHIDPage_GenericDesktop,
            kIOHIDPrimaryUsageKey as String: kHIDUsage_GD_Mouse,
        ])
        .filter { !(strProp($0, kIOHIDTransportKey) ?? "").localizedCaseInsensitiveContains("Bluetooth") }
        .map { USBMouse(pid: productID(of: $0), name: productName(of: $0)) }
        .sorted { $0.pid < $1.pid }
        .filter { HIDDeviceSelection.listsAsMouse(pid: $0.pid, productName: $0.name) && seen.insert($0.pid).inserted }
    }

    /// Razer mouse model keywords — used to recognise a Bluetooth-connected Razer mouse, which
    /// reports a generic (non-Razer) vendor id and a shortened product name (e.g. "Cobra HS").
    private static let razerMouseKeywords = [
        "razer", "cobra", "basilisk", "deathadder", "naga", "viper", "mamba",
        "lancehead", "orochi", "atheris", "hyperspeed",
    ]

    /// A Razer mouse macOS has connected over Bluetooth.
    struct BluetoothMouse: Equatable {
        let name: String
        /// Set when the registry can control this model over Bluetooth
        /// (`RazerDevices.bluetoothPIDs`), through Razer's GATT service (`BluetoothDevice`).
        let controllablePID: Int?
    }

    /// The Razer mouse connected over **Bluetooth**, if any, preferring one MacRazer can
    /// control. Over Bluetooth the mouse enumerates as a plain HID mouse with no control
    /// interface, so this is plain IOHID enumeration: nothing is opened, no permission is
    /// needed, and CoreBluetooth (with its permission prompt) stays away from everyone who
    /// has no such mouse. Models without Bluetooth control are recognised by name so the UI
    /// can explain why and prompt switching to 2.4GHz / USB-C.
    static func bluetoothRazerMouse(preferring name: String? = nil) -> BluetoothMouse? {
        pick(bluetoothRazerMice(), preferring: name)
    }

    /// The mouse named `name` when there's one, else one MacRazer can control, else the
    /// first. Pure, so the choice is tested without devices.
    static func pick(_ found: [BluetoothMouse], preferring name: String?) -> BluetoothMouse? {
        if let name, let named = found.first(where: { $0.name == name }) { return named }
        return found.first { $0.controllablePID != nil } ?? found.first
    }

    /// Every Razer mouse macOS has on Bluetooth (`classifyBluetoothMouse`).
    static func bluetoothRazerMice() -> [BluetoothMouse] {
        // Generic Desktop (0x01) / Mouse (0x02), any vendor — the BLE mouse isn't VID 0x1532.
        let found = devices(matching: [
            kIOHIDDeviceUsagePageKey as String: 0x01,
            kIOHIDDeviceUsageKey as String: 0x02,
        ]).compactMap { dev -> BluetoothMouse? in
            guard (strProp(dev, kIOHIDTransportKey) ?? "").localizedCaseInsensitiveContains("Bluetooth"),
                  let name = strProp(dev, kIOHIDProductKey) else { return nil }
            return classifyBluetoothMouse(vendorID: intProp(dev, kIOHIDVendorIDKey),
                                          productID: intProp(dev, kIOHIDProductIDKey), name: name,
                                          primaryUsageIsMouse: intProp(dev, kIOHIDPrimaryUsagePageKey) == 0x01
                                              && intProp(dev, kIOHIDPrimaryUsageKey) == 0x02)
        }
        return BluetoothServiceMemory.applied(to: found)
    }

    /// Whether a Bluetooth HID mouse is a Razer one, and one we can control. Control needs
    /// the exact Bluetooth vendor and product id (a name match could be another model on the
    /// same service). Either of Razer's vendor ids (`BLEProtocol.razerVendorIds`) is enough to
    /// recognise one, whatever its name: the Pro Click V2 Vertical Edition calls itself
    /// "PCV2 Ver" (#35). Without one, the name.
    ///
    /// A Razer keyboard on Bluetooth has the same vendor id and may carry a pointer collection,
    /// so a PID the registry doesn't know also needs a name no keyboard line uses
    /// (`HIDDeviceSelection.couldBeMouse`), as on USB, and either Mouse as its primary usage
    /// or a mouse's name. Not the primary usage alone: a mouse with macro keys may list its
    /// keyboard collection first.
    static func classifyBluetoothMouse(vendorID: Int?, productID: Int?, name: String,
                                       primaryUsageIsMouse: Bool = true) -> BluetoothMouse? {
        if RazerDevices.isBluetoothModel(vendorID: vendorID, productID: productID) {
            return BluetoothMouse(name: name, controllablePID: productID)
        }
        if let vendorID, BLEProtocol.razerVendorIds.contains(vendorID) {
            let lower = name.lowercased()
            guard HIDDeviceSelection.couldBeMouse(productName: name),
                  primaryUsageIsMouse || razerMouseKeywords.contains(where: { lower.contains($0) }) else { return nil }
            return BluetoothMouse(name: name, controllablePID: nil)
        }
        let lower = name.lowercased()
        guard razerMouseKeywords.contains(where: { lower.contains($0) }) else { return nil }
        return BluetoothMouse(name: name, controllablePID: nil)
    }

    /// A Razer mouse on Bluetooth by the product ID Razer gave it there, for the usage counts.
    struct BluetoothProduct: Equatable {
        let pid: Int
        let name: String
    }

    /// Every Razer mouse on Bluetooth with a Razer product ID, one entry per ID. Plain IOHID
    /// listing like `bluetoothRazerMouse`: nothing is opened and CoreBluetooth isn't asked.
    static func razerBluetoothProducts() -> [BluetoothProduct] {
        var seen = Set<Int>()
        return devices(matching: [
            kIOHIDDeviceUsagePageKey as String: 0x01,
            kIOHIDDeviceUsageKey as String: 0x02,
        ]).compactMap { dev -> BluetoothProduct? in
            guard (strProp(dev, kIOHIDTransportKey) ?? "").localizedCaseInsensitiveContains("Bluetooth"),
                  let name = strProp(dev, kIOHIDProductKey) else { return nil }
            return bluetoothProduct(vendorID: intProp(dev, kIOHIDVendorIDKey), productID: intProp(dev, kIOHIDProductIDKey),
                                    name: name, primaryUsageIsMouse: intProp(dev, kIOHIDPrimaryUsagePageKey) == 0x01
                                        && intProp(dev, kIOHIDPrimaryUsageKey) == 0x02)
        }
        .sorted { $0.pid < $1.pid }
        .filter { seen.insert($0.pid).inserted }
    }

    /// A mouse `classifyBluetoothMouse` recognises, but only under one of Razer's vendor IDs
    /// (`BLEProtocol.razerVendorIds`): a mouse matched by name alone carries another vendor's
    /// product ID, which says nothing about the model.
    static func bluetoothProduct(vendorID: Int?, productID: Int?, name: String,
                                 primaryUsageIsMouse: Bool = true) -> BluetoothProduct? {
        guard let vendorID, BLEProtocol.razerVendorIds.contains(vendorID), let productID,
              classifyBluetoothMouse(vendorID: vendorID, productID: productID, name: name,
                                     primaryUsageIsMouse: primaryUsageIsMouse) != nil else { return nil }
        return BluetoothProduct(pid: productID, name: name)
    }

    /// What the device test's report says about one interface.
    private static func interfaceSummary(_ dev: IOHIDDevice) -> DeviceProbe.Interface {
        DeviceProbe.Interface(
            productID: intProp(dev, kIOHIDProductIDKey) ?? 0,
            product: strProp(dev, kIOHIDProductKey) ?? "",
            usagePage: intProp(dev, kIOHIDPrimaryUsagePageKey) ?? 0,
            usage: intProp(dev, kIOHIDPrimaryUsageKey) ?? 0,
            maxFeatureReportSize: intProp(dev, kIOHIDMaxFeatureReportSizeKey) ?? 0,
            maxInputReportSize: intProp(dev, kIOHIDMaxInputReportSizeKey) ?? 0,
            transport: strProp(dev, kIOHIDTransportKey) ?? "")
    }

    /// A Bluetooth HID device's ids and interfaces, for the device test's report.
    struct BluetoothHID: Equatable {
        let vendorID: Int?
        let productID: Int?
        let interfaces: [DeviceProbe.Interface]
    }

    /// Every Bluetooth HID interface macOS lists under `name`: report sizes included, as a
    /// feature report of 1 byte is what says a mouse can't take Razer's control report there.
    static func bluetoothHID(name: String) -> BluetoothHID {
        // Filtered here, not by IOKit: it ignores the product name when matching and returns
        // every HID device, so reports listed other Bluetooth devices by name, often with their
        // owner's name in it.
        let devices = devices(matching: [:]).filter {
            isBluetoothInterface(product: strProp($0, kIOHIDProductKey), transport: strProp($0, kIOHIDTransportKey), of: name)
        }
        let interfaces = devices.map(interfaceSummary).sorted { ($0.usagePage, $0.usage, $0.maxFeatureReportSize) < ($1.usagePage, $1.usage, $1.maxFeatureReportSize) }
        // The ids from the mouse interface, when there's one.
        let mouse = devices.first { intProp($0, kIOHIDPrimaryUsagePageKey) == 0x01 && intProp($0, kIOHIDPrimaryUsageKey) == 0x02 }
            ?? devices.first
        return BluetoothHID(vendorID: mouse.flatMap { intProp($0, kIOHIDVendorIDKey) },
                            productID: mouse.flatMap { intProp($0, kIOHIDProductIDKey) },
                            interfaces: interfaces)
    }

    /// Whether an interface belongs to the Bluetooth device macOS lists as `name`.
    static func isBluetoothInterface(product: String?, transport: String?, of name: String) -> Bool {
        product == name && (transport ?? "").localizedCaseInsensitiveContains("Bluetooth")
    }

    /// Every HID interface the vendor's devices expose, in a stable order, and which one is
    /// used for control: `opened` when given, the interface actually under test, else the one
    /// `open(vendorId:)` would pick. For the device test's report; the order is sorted because
    /// macOS returns the set in no particular order.
    static func interfaceSummaries(vendorId: Int, opened: HIDDevice? = nil) -> (interfaces: [DeviceProbe.Interface], control: Int?) {
        let devices = matchingDevices(vendorId: vendorId)
        let summaries = devices.map(interfaceSummary)
        // Selection's pick can differ from what is open: the app may have opened a device
        // before a better one was plugged in, and the report must name the one it probed.
        let chosen = HIDDeviceSelection.reportedControlIndex(
            registryIDs: devices.map(registryID(of:)), opened: opened?.registryID,
            selected: { HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaceInfos(devices)) }
        ).map { summaries[$0] }
        let sorted = summaries.sorted {
            ($0.productID, $0.usagePage, $0.usage, $0.maxFeatureReportSize, $0.maxInputReportSize)
                < ($1.productID, $1.usagePage, $1.usage, $1.maxFeatureReportSize, $1.maxInputReportSize)
        }
        return (sorted, chosen.flatMap { sorted.firstIndex(of: $0) })
    }

    /// One-line description of an interface, for the `info` diagnostic.
    static func describe(_ dev: IOHIDDevice) -> String {
        let pid = intProp(dev, kIOHIDProductIDKey) ?? 0
        let up = intProp(dev, kIOHIDPrimaryUsagePageKey) ?? 0
        let usage = intProp(dev, kIOHIDPrimaryUsageKey) ?? 0
        let maxFeat = intProp(dev, kIOHIDMaxFeatureReportSizeKey) ?? 0
        let maxIn = intProp(dev, kIOHIDMaxInputReportSizeKey) ?? 0
        let loc = intProp(dev, kIOHIDLocationIDKey) ?? 0
        let transport = strProp(dev, kIOHIDTransportKey) ?? "?"
        return String(
            format: "pid=0x%04x usagePage=0x%02x usage=0x%02x maxFeature=%d maxInput=%d transport=%@ loc=0x%x",
            pid, up, usage, maxFeat, maxIn, transport, loc
        )
    }

    /// Find and open the control interface. Which physical device (and which of its
    /// interfaces) wins is decided by `HIDDeviceSelection` — matching is vendor-wide, so
    /// with a Razer keyboard or second mouse attached, the mouse must be picked by rank
    /// (registry-known PID → mouse-usage device → score), not by raw interface score.
    /// A mouse's cable with its dongle also plugged in gets the dongle while the cable
    /// doesn't answer (`openCableOrItsDongle`).
    static func open(vendorId: Int) throws -> HIDDevice {
        let usb = try controlInterfaceAndDongle(vendorId: vendorId)
        return try openCableOrItsDongle(usb.pick, dongle: usb.dongle).device
    }

    /// Opens `usb`, selection's pick. When that's a mouse's cable with its `dongle` plugged in
    /// too, the cable has to answer first: a mouse still switching over gets the dongle
    /// instead, which still works. `onDongle` says it did, so the app can try the cable again.
    static func openCableOrItsDongle(_ usb: IOHIDDevice, dongle: IOHIDDevice?) throws
        -> (device: HIDDevice, onDongle: Bool) {
        // The cable is searched before the dongle is weighed against it: a cable that answers
        // only on another id, or on another interface, is still the better link.
        let opened = try openPreferringCable(cable: { findAnsweringLink(try open(usb)) },
                                             dongle: dongle.map { d in { (device: try open(d), heard: nil) } },
                                             answers: { $0.heard ?? answers($0.device) },
                                             close: { $0.device.close() })
        return (opened.onDongle ? findAnsweringLink(opened.device.device).device : opened.device.device, opened.onDongle)
    }

    /// Per interface picked and searched this run (by registry ID, new on every replug), what
    /// the search found there.
    private static let searched = OSAllocatedUnfairLock<[UInt64: LinkSearch.Outcome]>(initialState: [:])

    /// Records (or with nil, drops) what a search found on `pickID`, and drops the entries of
    /// interfaces no longer attached, so replugs don't pile up.
    private static func remember(_ outcome: LinkSearch.Outcome?, for pickID: UInt64) {
        let attached = Set(matchingDevices(vendorId: Razer.vendorId).map(registryID(of:)))
        searched.withLock { found in
            found[pickID] = outcome
            found = found.filter { attached.contains($0.key) || $0.key == pickID }
        }
        RazerDevices.forgetLearnedTransactionIds(keeping: attached)
    }

    /// For a mouse whose protocol is a guess (`RazerDevices.guessesProtocol`): when the
    /// interface `opened` doesn't hear its id, tries the other transaction ids on it, then
    /// every id on the mouse's other interfaces that can carry the control report. A verified
    /// mouse on a cable tries only its own id on its other interfaces
    /// (`RazerDevices.searchesInterfaces`). The first that is heard is used from then on: the
    /// id through `RazerDevices.learnTransactionId` for this plug-in, the interface for as
    /// long as the mouse stays plugged in. Returns the
    /// device to use, which is `opened` unless another interface answered (then `opened` is
    /// closed), and whether a read on it was heard: nil when none was sent.
    ///
    /// Without this an unknown wired mouse on another id (#139, a Lancehead Tournament
    /// Edition) showed up on plug-in, timed out on every read and dropped to Offline after
    /// the first two polls. A verified wireless mouse skips all of it: its id is known to
    /// work, so silence there means asleep. Costs one read when the mouse answers, as it
    /// does on every reopen once the right id is learned. A search that found nothing isn't run
    /// again until `LinkSearch.retryDelay` has passed: a mouse nothing answers on reopens on
    /// every poll, and the full search there would hold up the queue for seconds each time.
    static func findAnsweringLink(_ opened: HIDDevice) -> (device: HIDDevice, heard: Bool?) {
        let pid = opened.productID
        guard RazerDevices.searchesInterfaces(pid: pid) else { return (opened, nil) }
        let pickID = opened.registryID
        var before = searched.withLock { $0[pickID] }
        // Another interface answered on this plug-in: go straight there.
        if let winnerID = LinkSearch.redirect(pick: pickID, after: before) {
            if let winner = matchingDevices(vendorId: Razer.vendorId).first(where: { registryID(of: $0) == winnerID }),
               let reopened = try? open(winner, as: "answering interface") {
                opened.close()
                return (reopened, nil)
            }
            // Gone or won't open: search again rather than stay on a pick known to be silent.
            before = nil
            remember(nil, for: pickID)
        }
        let read = RazerCommands.getFirmwareVersion()
        let current = RazerDevices.transactionId(pid: pid, commandClass: read.commandClass, commandId: read.commandId,
                                                 link: pickID)
        func result(_ dev: HIDDevice, _ id: UInt8, attempts: Int = 1) -> Result<RazerReport, Error> {
            Result { try dev.sendWithRetry(read, attempts: attempts, transactionId: id) }
        }
        switch LinkSearch.afterFirstRead(heard: LinkSearch.heard(result(opened, current)), pick: pickID,
                                         before: before, now: Date()) {
        case .use(let record):
            if let record { remember(record, for: pickID) }
            return (opened, true)
        case .quiet:
            return (opened, false)
        case .search:
            break
        }

        let others = otherControlInterfaces(of: opened).compactMap { try? open($0, as: "fallback interface") }
        let links = [opened] + others
        let ids = LinkSearch.ids(guessing: RazerDevices.guessesProtocol(pid: pid), current: current)
        let found = LinkSearch.firstHeard(links: links.indices.map { $0 },
                                          ids: ids, current: current,
                                          acceptsRefusal: RazerDevices.connection(pid: pid) != .wirelessDongle,
                                          skipping: (0, current)) { result(links[$0], $1) }
        let winner = found.map { links[$0.link] }
        links.filter { $0 !== winner }.forEach { $0.close() }
        // One more try on the id in use, not a full retry: a mouse that was only slow once
        // answers the second time.
        let settled = LinkSearch.afterSearch(found: found.map { (links[$0.link].registryID, $0.id) }, current: current,
                                             before: before, now: Date(),
                                             currentHeardOnWinner: { winner.map { LinkSearch.heard(result($0, current, attempts: 2)) } ?? false })
        remember(settled.outcome, for: pickID)
        guard let winner else {
            FileHandle.standardError.write(Data("[MacRazer] no interface or transaction id answered\n".utf8))
            return (opened, false)
        }
        if let id = settled.learn { RazerDevices.learnTransactionId(id, replacing: current, link: winner.registryID) }
        FileHandle.standardError.write(Data(String(
            format: "[MacRazer] answered with transaction id 0x%02X on %@\n",
            settled.learn ?? current, describe(winner.device)).utf8))
        return (winner, true)
    }

    /// This mouse's other interfaces that can carry the control report: same product, same
    /// USB location. Not opened.
    private static func otherControlInterfaces(of mouse: HIDDevice) -> [IOHIDDevice] {
        matchingDevices(vendorId: Razer.vendorId).filter { dev in
            !CFEqual(dev, mouse.device) && productID(of: dev) == mouse.productID
                && locationID(of: dev) == mouse.locationID
                && (intProp(dev, kIOHIDMaxFeatureReportSizeKey) ?? 0) >= HIDDeviceSelection.controlReportSize
        }
    }

    /// The decision `openCableOrItsDongle` makes, apart from IOHID so it can be tested. The
    /// cable stays open until the dongle has opened: if the dongle won't, the cable is
    /// still better than nothing. A cable that won't open at all gets the dongle too, since
    /// selection hides the dongle while its cable is plugged in.
    static func openPreferringCable<Device>(cable: () throws -> Device, dongle: (() throws -> Device)?,
                                            answers: (Device) -> Bool,
                                            close: (Device) -> Void) throws -> (device: Device, onDongle: Bool) {
        let opened: Device
        do {
            opened = try cable()
        } catch {
            // The cable's error is the one worth reporting when the dongle fails too.
            guard let dongle, let fallback = try? dongle() else { throw error }
            return (fallback, true)
        }
        guard let dongle, !answers(opened), let fallback = try? dongle() else { return (opened, false) }
        close(opened)
        return (fallback, true)
    }

    /// One quick read, to tell a link that answers from one that only enumerates.
    static func answers(_ device: HIDDevice) -> Bool {
        (try? device.sendWithRetry(RazerCommands.getFirmwareVersion(), attempts: 1)) != nil
    }

    /// Whether `cable` answers, opened just for the read and closed again.
    static func cableAnswers(_ cable: IOHIDDevice) -> Bool {
        guard let opened = try? open(cable, as: "cable check") else { return false }
        defer { opened.close() }
        return answers(opened)
    }

    /// The control interface `open(vendorId:)` would pick, without opening it — so a caller
    /// can look at its product id first (see `MouseController.openTransport`).
    static func controlInterface(vendorId: Int) throws -> IOHIDDevice {
        let devices = matchingDevices(vendorId: vendorId)
        guard !devices.isEmpty else { throw HIDError.notFound }

        guard let idx = HIDDeviceSelection.controlInterfaceIndex(interfaces: interfaceInfos(devices)) else {
            throw HIDError.notFound
        }
        return devices[idx]
    }

    /// `controlInterface(vendorId:)`'s pick, plus the dongle of the same mouse when the pick
    /// is its cable and both are plugged in. One listing for both. Nothing is opened.
    static func controlInterfaceAndDongle(vendorId: Int) throws -> (pick: IOHIDDevice, dongle: IOHIDDevice?) {
        let devices = matchingDevices(vendorId: vendorId)
        let infos = interfaceInfos(devices)
        guard let idx = HIDDeviceSelection.controlInterfaceIndex(interfaces: infos) else {
            throw HIDError.notFound
        }
        let dongle = HIDDeviceSelection.dongleIndex(ofCable: infos[idx].pid, interfaces: infos).map { devices[$0] }
        return (devices[idx], dongle)
    }

    /// Every device plugged in by cable or dongle that could be the mouse, best first. Listing
    /// opens nothing, so it needs no permission.
    static func mouseCandidates() -> [HIDDeviceSelection.Candidate] {
        HIDDeviceSelection.candidates(interfaces: interfaceInfos(matchingDevices(vendorId: Razer.vendorId)))
    }

    /// The control interface of every accessory `RazerAccessories` knows, without opening
    /// them, one per unit. Picked by `RazerAccessories.controlInterfaceIndices`.
    static func accessoryControlInterfaces() -> [IOHIDDevice] {
        let devices = matchingDevices(vendorId: Razer.vendorId)
        return RazerAccessories.controlInterfaceIndices(interfaces: interfaceInfos(devices)).map { devices[$0] }
    }

    /// What `HIDDeviceSelection` ranks each interface by.
    private static func interfaceInfos(_ devices: [IOHIDDevice]) -> [HIDInterfaceInfo] {
        devices.map { dev in
            HIDInterfaceInfo(pid: intProp(dev, kIOHIDProductIDKey) ?? 0,
                             locationID: intProp(dev, kIOHIDLocationIDKey) ?? 0,
                             usagePage: intProp(dev, kIOHIDPrimaryUsagePageKey) ?? 0,
                             usage: intProp(dev, kIOHIDPrimaryUsageKey) ?? 0,
                             maxFeatureReportSize: intProp(dev, kIOHIDMaxFeatureReportSizeKey) ?? 0,
                             productName: productName(of: dev))
        }
    }

    static func productID(of dev: IOHIDDevice) -> Int { intProp(dev, kIOHIDProductIDKey) ?? 0 }
    static func locationID(of dev: IOHIDDevice) -> Int { intProp(dev, kIOHIDLocationIDKey) ?? 0 }
    static func registryID(of dev: IOHIDDevice) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(dev), &id)
        return id
    }

    /// Runs `body` with this mouse's other interfaces that can carry the control report,
    /// opened, and closes them after. For the device test, when the interface picked doesn't
    /// answer: an answer on another one means the selection is wrong for this mouse.
    func withOtherControlInterfaces<T>(_ body: ([(usagePage: Int, usage: Int, channel: TransactionChannel)]) -> T) -> T {
        let opened: [(usagePage: Int, usage: Int, device: HIDDevice)] = HIDDevice.otherControlInterfaces(of: self).compactMap { dev in
            guard let other = try? HIDDevice.open(dev, as: "fallback interface") else { return nil }
            return (HIDDevice.intProp(dev, kIOHIDPrimaryUsagePageKey) ?? 0, HIDDevice.intProp(dev, kIOHIDPrimaryUsageKey) ?? 0, other)
        }
        defer { opened.forEach { $0.device.close() } }
        return body(opened.map { ($0.usagePage, $0.usage, $0.device) })
    }

    /// `role` names the interface in the log: the device test also opens others to try.
    static func open(_ chosen: IOHIDDevice, as role: String = "control interface") throws -> HIDDevice {
        // stderr, not stdout: this fires on every (re)open inside the GUI app too, and the
        // CLI's actual output goes to stdout.
        FileHandle.standardError.write(Data("[MacRazer] \(role): \(describe(chosen))\n".utf8))
        // Not asked of macOS again after a refusal, on every poll (`HIDOpenGate`).
        let openResult = HIDOpenGate.shared.open(chosen)
        guard openResult == kIOReturnSuccess else { throw HIDError.openFailed(openResult) }
        return HIDDevice(device: chosen)
    }

    /// Wait between SetReport and GetReport, in microseconds. Cobra Pro / HyperSpeed route
    /// through `RAZER_NEW_MOUSE_RECEIVER_WAIT_US` = 31000µs in OpenRazer. Too short a wait
    /// returns status 0x01 (BUSY) with empty arguments.
    static let receiverWaitUs: useconds_t = 31_000

    /// Send a report and read the response. Razer's request/response pattern: SetReport the
    /// request, sleep the receiver wait, then GetReport. If the device replies BUSY (0x01),
    /// it hasn't finished yet — wait and re-read a few times before giving up.
    func send(_ report: RazerReport) throws -> RazerReport {
        try send(report, transactionId: nil)
    }

    /// `transactionId` overrides the registry's for this one command. Only the device test
    /// passes one, to find which id an unknown model answers to; everything else passes nil.
    func send(_ report: RazerReport, transactionId: UInt8?) throws -> RazerReport {
        var report = report
        // Per-model (and per-command-class) transaction id from the registry, stamped at
        // the single point every command passes through — the builders in `RazerCommands`
        // stay model-agnostic.
        report.transactionId = transactionId ?? RazerDevices.transactionId(
            pid: productID, commandClass: report.commandClass, commandId: report.commandId, link: registryID)
        let out = report.serialized()
        let setResult = out.withUnsafeBufferPointer { ptr in
            IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0, ptr.baseAddress!, ptr.count)
        }
        guard setResult == kIOReturnSuccess else { throw HIDError.setReportFailed(setResult) }

        usleep(HIDDevice.receiverWaitUs)

        // Re-read while the device reports BUSY, hands back a short/stale/mismatched
        // report, or hasn't written a response yet.
        var lastProblem = HIDError.timeout
        // idle: at most five short re-reads, only while a command is waiting for its answer.
        for busyAttempt in 0..<5 {
            var inBuf = [UInt8](repeating: 0, count: RazerReport.wireSize)
            var inLen = inBuf.count
            let getResult = inBuf.withUnsafeMutableBufferPointer { ptr in
                IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0, ptr.baseAddress!, &inLen)
            }
            guard getResult == kIOReturnSuccess else { throw HIDError.getReportFailed(getResult) }
            // A short transfer leaves the pre-zeroed buffer parsing as an all-zeros
            // "success" with zero arguments — not-ready, not data. Re-read.
            guard inLen == RazerReport.wireSize, let parsed = RazerReport.parse(inBuf) else {
                lastProblem = .badResponse
                if busyAttempt < 4 { usleep(HIDDevice.receiverWaitUs * useconds_t(busyAttempt + 1)) }
                continue
            }
            // A response that doesn't echo the request's command bytes is stale — the
            // previous command's reply still sitting in the buffer, or a zeroed
            // placeholder. Consuming it would publish another command's arguments as this
            // one's data (OpenRazer rejects these the same way). Re-read.
            guard parsed.commandClass == report.commandClass, parsed.commandId == report.commandId else {
                lastProblem = .badResponse
                if busyAttempt < 4 { usleep(HIDDevice.receiverWaitUs * useconds_t(busyAttempt + 1)) }
                continue
            }

            switch parsed.status {
            case RazerStatus.busy.rawValue:
                // Verified on the HyperSpeed: BUSY here means "response not ready yet" and
                // a re-read returns the real reply. (OpenRazer notes some commands on other
                // models reply BUSY yet succeed; such a model would mis-report writes here.)
                lastProblem = .timeout
                if busyAttempt < 4 { usleep(HIDDevice.receiverWaitUs * useconds_t(busyAttempt + 1)) }
                continue
            case RazerStatus.timeout.rawValue:
                throw HIDError.timeout
            case RazerStatus.failure.rawValue:
                // Parsing a failure reply's arguments as real data is how a garbage
                // brightness/DPI ends up in the UI (or persisted into a profile).
                throw HIDError.commandFailed
            case RazerStatus.notSupported.rawValue:
                throw HIDError.notSupported
            default:
                return parsed // 0x02 successful (unknown statuses pass through, like OpenRazer)
            }
        }
        throw lastProblem
    }

    /// How many tries everyday traffic gets. `DeviceProbe` uses the same number, so a probe
    /// that passes says the app's own reads and writes will too.
    static let defaultAttempts = 3

    /// Send with retry + linear backoff — the wireless dongle is documented as finicky and
    /// battery reads in particular time out intermittently. See `RazerRetry`.
    func sendWithRetry(_ report: RazerReport, attempts: Int = HIDDevice.defaultAttempts) throws -> RazerReport {
        try sendWithRetry(report, attempts: attempts, transactionId: nil)
    }

    /// As above, with the transaction id override `send(_:transactionId:)` describes.
    func sendWithRetry(_ report: RazerReport, attempts: Int, transactionId: UInt8?) throws -> RazerReport {
        try RazerRetry.run(attempts: attempts) { try send(report, transactionId: transactionId) }
    }

    func close() {
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }
}
