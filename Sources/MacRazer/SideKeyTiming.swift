// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import IOKit.hid

/// One key event the device test's tap saw, for a key it may look at
/// (`SideKeyCheckRecorder.allows`). Only those: every other key is dropped before anything is
/// read from it.
struct SideKeyTapEvent: Equatable, Sendable {
    /// The keyboard page usage of its key code (`SideKeys.usage(keyCode:)`).
    let usage: Int
    let isDown: Bool
    let isRepeat: Bool
    /// The event's own timestamp, as it came (`EventTimestamp` reads it).
    let stamp: UInt64
    /// When the tap got it, in nanoseconds since startup.
    let arrival: UInt64
    /// 0 for an event held before its key was on the list (`SideKeyCheckRecorder.offer`).
    let keyboardType: Int
    /// The app that posted it, for one that didn't come from hardware: "unknown" when macOS
    /// doesn't say which. Nil from hardware.
    let postedBy: String?
}

/// What the side buttons part of the device test found, from what the mouse's own channel
/// sent (`SideKeyEdge`) and what the tap saw. Pure, so it's tested without a mouse.
///
/// The edges and the tap events are played back in the order they arrived through a
/// `SideKeyMatcher`, the one remapping uses, so "matched" is what remapping would have done
/// with the same presses. Every press of a key the mouse didn't send is only counted
/// (`unmatchedTap`): nothing says which key it was.
enum SideKeyTiming {
    static let maxKeys = SideKeys.maxKeys
    static let maxOther = 16
    static let maxKeyboards = 8
    static let maxPosted = 8

    static func result(edges: [SideKeyEdge], taps: [SideKeyTapEvent], channels: [SideKeyChannel],
                       interfaces: [DeviceProbe.Interface], productID: Int,
                       numer: UInt32 = MachTime.timebase.numer, denom: UInt32 = MachTime.timebase.denom,
                       window: UInt64 = SideKeyMatcher.defaultWindow) -> DeviceReport.SideKeysData {
        var data = DeviceReport.SideKeysData()
        data.clock = .init(numer: Int(numer), denom: Int(denom))
        data.keyboards = keyboards(channels, interfaces: interfaces)

        let model = SideKeys.model(productID: productID)
        var stats: [Int: KeyStats] = [:]
        var order: [Int] = []
        var other: [String] = []
        var matcher = SideKeyMatcher(window: window)
        /// When each recorded down arrived, by (usage, stamp, source).
        var downArrival: [RecordKey: UInt64] = [:]
        /// Up edges from the mouse not yet paired with a tap up, per usage.
        var mouseUps: [Int: [UInt64]] = [:]
        /// Tap downs that passed with no record yet: a later record may pair them (tap first).
        var pending: [(usage: Int, at: UInt64?, arrival: UInt64)] = []
        var units: Set<EventTimestamp.Unit> = []
        var unusable = 0
        var posted: [String] = []

        enum Item { case edge(SideKeyEdge), tap(SideKeyTapEvent) }
        func arrival(_ item: Item) -> UInt64 {
            switch item { case .edge(let e): e.arrival; case .tap(let t): t.arrival }
        }
        // Stable: on a tie the edge goes first, as it was stamped first.
        let items = (edges.map(Item.edge) + taps.map(Item.tap)).enumerated()
            .sorted { (arrival($0.element), $0.offset) < (arrival($1.element), $1.offset) }.map(\.element)

        for item in items {
            switch item {
            case .edge(let edge):
                guard edge.page == kHIDPage_KeyboardOrKeypad else {
                    if edge.isDown, !edge.repeated,
                       let label = ButtonCapture.label(page: edge.page, usage: edge.usage, value: 1),
                       !other.contains(label), other.count < maxOther {
                        other.append(label)
                    }
                    continue
                }
                if edge.repeated {
                    if edge.isDown { data.repeatsFromMouse = true }
                    continue
                }
                if edge.isDown, stats[edge.usage] == nil, order.count < maxKeys {
                    order.append(edge.usage)
                    stats[edge.usage] = KeyStats()
                }
                let recorded = matcher.hid(key: edge.usage, isDown: edge.isDown, at: edge.at, source: edge.source)
                guard stats[edge.usage] != nil else { continue }
                switch recorded {
                case .duplicate(let gap):
                    stats[edge.usage]!.copies += 1
                    stats[edge.usage]!.copyGap = max(stats[edge.usage]!.copyGap ?? 0, gap)
                case .recorded:
                    if edge.isDown {
                        stats[edge.usage]!.downs += 1
                        downArrival[RecordKey(edge.usage, edge.at, edge.source)] = edge.arrival
                    } else {
                        stats[edge.usage]!.ups += 1
                        mouseUps[edge.usage, default: []].append(edge.at)
                    }
                case .late(let tapAt):
                    stats[edge.usage]!.downs += 1
                    stats[edge.usage]!.tapFirst += 1
                    if let i = pending.firstIndex(where: { $0.usage == edge.usage && $0.at == tapAt }) {
                        let tap = pending.remove(at: i)
                        stats[edge.usage]!.pair(tapAt: tapAt, tapArrival: tap.arrival, at: edge.at, arrival: edge.arrival)
                    }
                }
            case .tap(let tap):
                if let app = tap.postedBy {
                    if !posted.contains(app), posted.count < maxPosted { posted.append(app) }
                    continue
                }
                let reading = EventTimestamp.read(tap.stamp, now: tap.arrival, numer: numer, denom: denom)
                if let reading { units.insert(reading.unit) } else { unusable += 1 }
                let at = reading?.nanoseconds
                if tap.isDown {
                    let verdict = matcher.keyDown(key: tap.usage, at: at, isRepeat: tap.isRepeat, eligible: true)
                    if tap.isRepeat { continue }
                    if verdict == .swallowAndFire, let claim = matcher.lastClaim, let at {
                        stats[tap.usage]?.matched += 1
                        stats[tap.usage]?.pair(tapAt: at, tapArrival: tap.arrival, at: claim.at,
                                               arrival: downArrival[RecordKey(claim.key, claim.at, claim.source)] ?? tap.arrival)
                        if tap.keyboardType != 0 { stats[tap.usage]?.keyboardTypes.insert(tap.keyboardType) }
                    } else {
                        pending.append((tap.usage, at, tap.arrival))
                    }
                } else {
                    _ = matcher.keyUp(key: tap.usage, at: at)
                    if let at, var ups = mouseUps[tap.usage],
                       let i = ups.indices.min(by: { distance(ups[$0], at) < distance(ups[$1], at) }),
                       distance(ups[i], at) <= window {
                        ups.remove(at: i)
                        mouseUps[tap.usage] = ups
                        stats[tap.usage]?.tapUps += 1
                    }
                }
            }
        }

        // A mouse in the table: only its row's keys are listed, in the order first heard. Any
        // other key is only counted (`model.extra`): a keyboard paired to the same dongle can
        // send its keys under the mouse's product id. Another mouse: every key, by usage, so the
        // order keys were typed in isn't kept.
        let listed = model.map { row in order.filter { row.key(usage: $0) != nil } } ?? order.sorted()
        data.keys = listed.enumerated().map { i, usage in
            stats[usage]!.entry(order: i + 1, usage: usage, index: model?.key(usage: usage)?.index)
        }
        data.other = other
        data.posted = posted
        data.unmatchedTap = pending.count
        data.unmatchedMouse = matcher.counters.unmatchedRecords + matcher.unclaimedDowns
        if !taps.isEmpty {
            data.clock?.stamps = unusable > 0 && units.isEmpty ? "unusable"
                : units.count > 1 || (unusable > 0 && !units.isEmpty) ? "mixed"
                : units.first?.rawValue
        }
        let heard = Set(order)
        data.model = model.map { row in
            let usages = Set(row.keys.map(\.usage))
            return .init(inTable: true, rowKeys: row.keys.count, rowHeard: usages.intersection(heard).count,
                         extra: heard.subtracting(usages).count)
        } ?? .init(inTable: false)
        return data
    }

    private static func distance(_ a: UInt64, _ b: UInt64) -> UInt64 { a > b ? a - b : b - a }

    private struct RecordKey: Hashable {
        let usage: Int, at: UInt64, source: Int
        init(_ usage: Int, _ at: UInt64, _ source: Int) { (self.usage, self.at, self.source) = (usage, at, source) }
    }

    private struct KeyStats {
        var downs = 0, ups = 0, copies = 0
        var copyGap: UInt64?
        var tapUps = 0, matched = 0, tapFirst = 0
        var stamps: [Int] = [], arrivals: [Int] = []
        var keyboardTypes: Set<Int> = []

        /// A tap down paired with the mouse's record: how far apart the stamps and the arrivals
        /// were, tap minus mouse, in microseconds.
        mutating func pair(tapAt: UInt64, tapArrival: UInt64, at: UInt64, arrival: UInt64) {
            stamps.append(Self.micro(tapAt, at))
            arrivals.append(Self.micro(tapArrival, arrival))
        }

        static func micro(_ a: UInt64, _ b: UInt64) -> Int {
            a >= b ? Int(clamping: (a - b) / 1000) : -Int(clamping: (b - a) / 1000)
        }

        func entry(order: Int, usage: Int, index: Int?) -> DeviceReport.SideKeysData.Key {
            .init(order: order, index: index, usage: usage, downs: downs, ups: ups, copies: copies,
                  copyGapUs: copyGap.map { Int(clamping: $0 / 1000) },
                  tapDowns: matched + tapFirst, tapUps: tapUps, matched: matched, tapFirst: tapFirst,
                  stampUs: .init(stamps), arrivalUs: .init(arrivals),
                  keyboardTypes: keyboardTypes.isEmpty ? nil : keyboardTypes.sorted())
        }
    }

    /// The mouse's HID devices that have keyboard page inputs, each with its place in
    /// `interfaces` (the first entry that fits it and isn't taken), at most `maxKeyboards`.
    static func keyboards(_ channels: [SideKeyChannel], interfaces: [DeviceProbe.Interface]) -> [DeviceReport.SideKeysData.Keyboard] {
        var taken: Set<Int> = []
        return channels.filter { $0.keyElements > 0 }.prefix(maxKeyboards).map { channel in
            let place = interfaces.indices.first { i in
                let interface = interfaces[i]
                return !taken.contains(i) && interface.usagePage == channel.usagePage && interface.usage == channel.usage
                    && interface.maxInputReportSize == channel.maxInputReportSize
                    && interface.maxFeatureReportSize == channel.maxFeatureReportSize
                    && interface.transport == (channel.transport ?? interface.transport)
            }
            if let place { taken.insert(place) }
            return .init(interface: place, transport: channel.transport, elements: channel.keyElements,
                         reportIDs: Array(channel.reportIDs.prefix(8)))
        }
    }
}
