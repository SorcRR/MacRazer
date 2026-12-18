import Foundation

/// Bluetooth mice seen connected without Razer's GATT service. The registry can list a model
/// for Bluetooth while some of its firmware doesn't offer the service: #35's Pro Click V2
/// Vertical Edition had only the standard ones, a later one had Razer's too. Such a mouse
/// can't be controlled, so it is shown as one to use over its dongle or cable, with the
/// Bluetooth test offered, rather than as one MacRazer keeps trying to reach.
///
/// Kept by HID product name while the mouse stays connected. Only models listed in
/// `RazerDevices.razerServiceMayBeMissing` are checked, so a mouse whose service is merely slow
/// to show after a wake is never marked.
enum BluetoothServiceMemory {
    private static let lock = NSLock()
    /// `lock` only.
    nonisolated(unsafe) private static var lacking: Set<String> = []

    static func markLacking(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        lacking.insert(name)
    }

    static func lacks(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return lacking.contains(name)
    }

    /// Tests only.
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        lacking.removeAll()
    }

    /// Which connected peripheral to open for the Bluetooth HID mouse named `hidName`.
    enum Choice: Equatable {
        /// The peripherals with Razer's service to try, by index, in order. The first whose
        /// PnP ID names the mouse is the one (`BluetoothDevice.connect`).
        case razer([Int])
        /// The mouse is connected, but only through the standard services.
        case lacksService
        case notFound
    }

    /// The Razer-service peripherals with the HID mouse's name, then every other one. Without one
    /// by that name, a model whose firmware may lack the service
    /// (`RazerDevices.razerServiceMayBeMissing`) and is connected by that name through the
    /// standard services lacks it. Otherwise each Razer-service peripheral is tried, as the
    /// mouse's name there may differ from the HID one. One of them may be a Razer keyboard: its
    /// PnP ID turns it down before anything is sent to it. A name seen nowhere proves nothing
    /// (the mouse may have gone to sleep), so that is an ordinary "not found".
    static func choose(hidName: String, razerNames: [String?], otherNames: [String?],
                       serviceMayBeMissing: Bool) -> Choice {
        let named = razerNames.indices.filter { razerNames[$0] == hidName }
        if named.isEmpty, serviceMayBeMissing, otherNames.contains(where: { $0 == hidName }) { return .lacksService }
        let order = named + razerNames.indices.filter { !named.contains($0) }
        return order.isEmpty ? .notFound : .razer(order)
    }

    /// `mice` with control taken away from any known to lack the service. A mouse no longer
    /// connected is forgotten, so the service is looked for again when it comes back.
    static func applied(to mice: [HIDDevice.BluetoothMouse]) -> [HIDDevice.BluetoothMouse] {
        lock.lock(); defer { lock.unlock() }
        lacking.formIntersection(mice.map(\.name))
        return mice.map { mouse in
            guard mouse.controllablePID != nil, lacking.contains(mouse.name) else { return mouse }
            return HIDDevice.BluetoothMouse(name: mouse.name, controllablePID: nil)
        }
    }
}
