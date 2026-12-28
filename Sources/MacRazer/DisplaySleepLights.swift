// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The brightness a mouse had before its lights went off with the display, saved per mouse
/// (`deviceKey`) before the first write. It is there for as long as the lights may be off:
/// a crash, a quit or an unplug meanwhile leaves it behind, and the next time that mouse
/// answers, its lights come back.
struct DimmedLights: Codable, Equatable {
    struct Zone: Codable, Equatable {
        let led: UInt8
        /// The raw 0-255 value, not a percent: raw 4 is 2%, and 2% is raw 5.
        let raw: UInt8
        /// What the zone read after the write of 0, or nil if that read never came.
        var dark: UInt8?

        /// Whether a zone reading `now` still needs its value back. Any other value than the
        /// dimmed one was set by someone else since. 0 always counts as dimmed: a mouse may
        /// answer the read after the write before it has applied it.
        func needsRestoring(now: UInt8) -> Bool {
            guard now != raw else { return false }
            guard now != 0, let dark else { return true }
            return now == dark
        }
    }

    /// The onboard slot the values were read from (`MouseController.lightingSlot`).
    let slot: UInt8
    var zones: [Zone]
}

struct DimmedLightsStore {
    static let prefix = "lightsBeforeDisplaySleep-"
    var defaults: UserDefaults = .standard

    func load(forDevice key: String) -> DimmedLights? {
        defaults.data(forKey: Self.prefix + key).flatMap { try? JSONDecoder().decode(DimmedLights.self, from: $0) }
    }

    func save(_ lights: DimmedLights, forDevice key: String) {
        guard let data = try? JSONEncoder().encode(lights) else { return }
        defaults.set(data, forKey: Self.prefix + key)
    }

    func remove(forDevice key: String) { defaults.removeObject(forKey: Self.prefix + key) }
}

/// Turns the mouse's lights off while the display sleeps and back on after (#246). Dims by
/// brightness, so a one-colour light works too.
///
/// Every zone is read and put back on its own, so zones set to different brightnesses (by
/// Synapse, say) keep them. A zone that reads 0 or refuses the read is never written: there
/// would be no value to go back to.
///
/// No timer anywhere: `MouseController` calls `sync` when the display sleeps or wakes, and
/// after each read the mouse answers. Its device queue only.
struct DisplaySleepLights {
    enum Outcome: Equatable { case nothing, dimmed, restored, failed }

    var store = DimmedLightsStore()
    /// The display is asleep and the setting is on.
    private(set) var wantsDark = false
    /// The mouse the dim was tried on during this display sleep. Tried once each: one that
    /// didn't answer is asleep, with its lights off already.
    private var triedKey: String?

    mutating func setWantsDark(_ dark: Bool) {
        guard dark != wantsDark else { return }
        wantsDark = dark
        triedKey = nil
    }

    /// Dims or restores `dev`, whichever is due. `keys` are the ones its values may be saved
    /// under, its own first (`keys(for:pid:)`).
    mutating func sync(_ dev: any RazerTransport, keys: [String]) -> Outcome {
        guard let key = keys.first else { return .nothing }
        let saved = leftover(keys: keys)
        if wantsDark {
            guard triedKey != key else { return .nothing }
            triedKey = key
            do { return try dim(dev, key: key, saved: saved?.lights) ? .dimmed : .nothing } catch { return .failed }
        }
        guard let saved else { return .nothing }
        // Kept when it fails, so the next answered read tries again. Whether the setting is
        // still on doesn't matter: these lights are off because of it.
        do { try Self.restore(saved.lights, to: dev) } catch { return .failed }
        forget(keys: keys)
        return .restored
    }

    /// Whether `sync` may send anything.
    func isDue(keys: [String]) -> Bool { wantsDark || leftover(keys: keys) != nil }

    /// Someone set a brightness since: that is the one to keep.
    func forget(keys: [String]) { keys.forEach(store.remove(forDevice:)) }

    /// Someone set one light since: only that one keeps what it has now. The others still go
    /// back to theirs.
    func forget(led: UInt8, keys: [String]) {
        guard let (key, saved) = leftover(keys: keys) else { return }
        var lights = saved
        lights.zones.removeAll { $0.led == led }
        if lights.zones.isEmpty { forget(keys: keys) } else { store.save(lights, forDevice: key) }
    }

    /// What `led` goes back to while its lights are off, for showing in place of the 0 read.
    func heldBrightness(led: UInt8, keys: [String]) -> UInt8? {
        leftover(keys: keys)?.lights.zones.first { $0.led == led }?.raw
    }

    /// The mouse's own key, then its PID: a mouse dimmed before its serial could be read was
    /// saved under that, and nothing would look there again once the serial is known.
    static func keys(for key: String?, pid: Int) -> [String] {
        let pidKey = String(format: "%04x", pid)
        guard let key else { return [pidKey] }
        return key == pidKey ? [key] : [key, pidKey]
    }

    private func leftover(keys: [String]) -> (key: String, lights: DimmedLights)? {
        for key in keys { if let lights = store.load(forDevice: key) { return (key, lights) } }
        return nil
    }

    /// False when there was nothing to turn off. `saved` is a leftover not restored yet: its
    /// values are the real ones, so they're kept rather than read again as 0. Only a light it
    /// doesn't have, set on its own since (`forget(led:)`), is read.
    private func dim(_ dev: any RazerTransport, key: String, saved: DimmedLights?) throws -> Bool {
        guard RazerDevices.hasLighting(pid: dev.productID) else { return false }
        guard var lights = try saved.map({ try Self.addingMissing(to: $0, from: dev) }) ?? Self.read(dev) else { return false }
        store.save(lights, forDevice: key)
        var landed = false
        for index in lights.zones.indices {
            let led = lights.zones[index].led
            guard try Self.answer(dev, RazerCommands.setBrightness(0, led: led), slot: lights.slot) != nil else { continue }
            landed = true
            lights.zones[index].dark = try Self.brightness(dev, led: led, slot: lights.slot)
        }
        // Every zone refused, so nothing is dark and nothing needs restoring.
        guard landed else { store.remove(forDevice: key); return false }
        store.save(lights, forDevice: key)
        return true
    }

    /// Every lit zone that can be put back, or nil with none.
    private static func read(_ dev: any RazerTransport) throws -> DimmedLights? {
        let leds = RazerDevices.brightnessLeds(pid: dev.productID)
        guard !leds.isEmpty else { return nil }
        let slot = try MouseController.lightingSlot(of: dev)
        let zones = try litZones(dev, leds, slot: slot)
        return zones.isEmpty ? nil : DimmedLights(slot: slot, zones: zones)
    }

    private static func addingMissing(to saved: DimmedLights, from dev: any RazerTransport) throws -> DimmedLights {
        let missing = RazerDevices.brightnessLeds(pid: dev.productID).filter { led in !saved.zones.contains { $0.led == led } }
        var lights = saved
        lights.zones += try litZones(dev, missing, slot: saved.slot)
        return lights
    }

    private static func litZones(_ dev: any RazerTransport, _ leds: [UInt8], slot: UInt8) throws -> [DimmedLights.Zone] {
        try leds.compactMap { led in
            try brightness(dev, led: led, slot: slot).flatMap { $0 > 0 ? DimmedLights.Zone(led: led, raw: $0) : nil }
        }
    }

    private static func restore(_ lights: DimmedLights, to dev: any RazerTransport) throws {
        let confirmed = RazerDevices.confirmedBrightnessLeds(pid: dev.productID)
        var due: [(led: UInt8, raw: UInt8)] = []
        for zone in lights.zones {
            if let now = try brightness(dev, led: zone.led, slot: lights.slot), !zone.needsRestoring(now: now) { continue }
            due.append((zone.led, zone.raw))
        }
        guard !due.isEmpty else { return }
        // The rest of a mouse with separate lights goes along at the level it has: one left out
        // of a change made while the mouse moves stays dark (`MouseController.setBrightness(_:led:)`).
        let together = (RazerDevices.separateLights[dev.productID] ?? []).map(\.led)
        for led in together where !due.contains(where: { $0.led == led }) {
            if let now = try brightness(dev, led: led, slot: lights.slot) { due.append((led, now)) }
        }
        for zone in due {
            let took = try answer(dev, RazerCommands.setBrightness(zone.raw, led: zone.led), slot: lights.slot) != nil
            // As in `MouseController.writeBrightness`: a zone only the effect table lists may refuse.
            if !took, confirmed.contains(zone.led) { throw HIDDevice.HIDError.commandFailed }
        }
    }

    /// The zone's raw brightness, or nil when it refuses or answers for another one. Asked on
    /// the LED that answers for it (`RazerDevices.brightnessReadLed(pid:for:)`).
    private static func brightness(_ dev: any RazerTransport, led: UInt8, slot: UInt8) throws -> UInt8? {
        let readLed = RazerDevices.brightnessReadLed(pid: dev.productID, for: led)
        guard let reply = try answer(dev, RazerCommands.getBrightness(led: readLed), slot: slot),
              reply.arguments[1] == readLed else { return nil }
        return reply.arguments[2]
    }

    /// Nil when the mouse refuses the command. A mouse that doesn't answer throws.
    private static func answer(_ dev: any RazerTransport, _ report: RazerReport, slot: UInt8) throws -> RazerReport? {
        do { return try dev.sendWithRetry(ActiveSlotChannel.pointed(report, at: slot)) }
        catch HIDDevice.HIDError.commandFailed, HIDDevice.HIDError.notSupported { return nil }
    }
}

/// Stops the dimming if it is what wakes the display. On some Macs macOS counts every write to
/// the mouse as user activity (#142). Where that wakes a sleeping display, the lights would
/// come back on with it and the two would take turns all night. It didn't on the Cobra
/// HyperSpeed's dongle (macOS 26, 2026-12-12), but other links may differ.
///
/// Main thread, owned by `MouseController`. For this run of the app only.
struct DimWakeGuard: Equatable {
    /// A display waking this soon after the dim, with no input since, was woken by it.
    static let window: TimeInterval = 5
    /// Twice in a row, so a lid opened right after closing doesn't count as that.
    static let limit = 2

    private var dimmedAt: Date?
    private var wakes = 0
    var stopped: Bool { wakes >= Self.limit }

    mutating func dimming(at date: Date) { dimmedAt = date }

    /// `lastInput` is `UserPresence`'s, without what our own writes caused: macOS may log the
    /// dim itself as input, and that would pass for a person here every time.
    mutating func displayWoke(at now: Date, lastInput: Date) {
        guard !stopped, let dimmedAt else { return }
        self.dimmedAt = nil
        let sinceDim = now.timeIntervalSince(dimmedAt)
        wakes = sinceDim <= Self.window && lastInput < dimmedAt ? wakes + 1 : 0
    }
}
