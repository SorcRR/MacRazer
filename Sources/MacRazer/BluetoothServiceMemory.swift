import Foundation

/// Bluetooth mice seen connected without Razer's GATT service. The registry can list a model
/// for Bluetooth while some of its firmware doesn't offer the service: #35's Pro Click V2
/// Vertical Edition had only the standard ones, a later one had Razer's too. Such a mouse
/// can't be controlled, so it is shown as one to use over its dongle or cable, with the
/// Bluetooth test offered, rather than as one MacRazer keeps trying to reach.
///
/// Kept for the run, by HID product name. A firmware update that adds the service is picked up
/// the next time MacRazer starts.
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

    /// No peripheral answered for Razer's service, yet one with the HID mouse's name is
    /// connected through the standard ones. A name that doesn't match proves nothing (the
    /// mouse may just have gone to sleep), so that stays an ordinary "not found".
    static func lacksRazerService(hidName: String, connectedWithoutIt names: [String?]) -> Bool {
        names.contains { $0 == hidName }
    }

    /// `mice` with control taken away from any known to lack the service.
    static func applied(to mice: [HIDDevice.BluetoothMouse]) -> [HIDDevice.BluetoothMouse] {
        mice.map { mouse in
            guard mouse.controllablePID != nil, lacks(mouse.name) else { return mouse }
            return HIDDevice.BluetoothMouse(name: mouse.name, controllablePID: nil)
        }
    }
}
