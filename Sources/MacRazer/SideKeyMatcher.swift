// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import os

/// Tells a side button's key from the same key typed on the keyboard, by time. The mouse's
/// own HID channel records each edge with its hardware timestamp (`hid`); the event tap asks
/// about each key event (`keyDown`, `keyUp`) and gets a verdict: let it through, swallow it, or
/// swallow it and run the button's action. Pure: edges and stamps in nanoseconds in, verdicts
/// out. No clocks, no IOKit, no timers.
///
/// A key is any Int the caller picks: a side button's index for remapping, a HID usage in the
/// device test.
///
/// The rules, in short:
/// - A key down is the mouse's when an unclaimed down record of the same key lies within
///   `window` of the event's own stamp. Each record is claimed once.
/// - There's no waiting. A key down the tap sees before its record exists passes through. That
///   is the accepted failure, and it is counted (`Counters.late`) when the record then arrives.
/// - A release follows its press: the up of a swallowed down is swallowed, unless the same key
///   is also down on the keyboard, when only an up record of the mouse's within the window
///   swallows it.
/// - Repeats follow the last press, and are swallowed only while the mouse still held the key
///   when the repeat was made: it holds it now, or its release was recorded after the repeat's
///   stamp.
/// - Records leave only by count (`capacity`), never because they are old next to a newer
///   one: a tap that runs hundreds of milliseconds late must still find its press, even with
///   the release recorded in between.
/// - When unsure, let the key through. A key stuck in `swallowed` can't block the keyboard:
///   the keyboard's next down passes and marks it `passedDown`, its repeats pass, and its up
///   passes because no up record matches. The worst case is an up an app gets without its
///   down, never a down without its up.
///
/// Modifiers held on the keyboard play no part: a side press with Shift held is still a side
/// press. Unlike the DPI button's F20, which passes when a modifier is held.
struct SideKeyMatcher: Sendable {
    enum Verdict: Equatable, Sendable { case pass, swallow, swallowAndFire }

    /// What `hid` did with an edge.
    enum Recorded: Equatable, Sendable {
        case recorded
        /// A copy of an edge already recorded, from another HID device of the mouse or the
        /// same one: dropped. `gap` is the time between the two.
        case duplicate(gap: UInt64)
        /// A down whose key the tap already let through within `window` of it (`tapAt`): the
        /// tap came first. The record is spent on that event and never matches anything.
        case late(tapAt: UInt64)
    }

    struct Record: Equatable, Sendable {
        let key: Int
        let isDown: Bool
        let at: UInt64
        let source: Int
        var claimed = false
    }

    struct Counters: Equatable, Sendable {
        /// Key downs swallowed for a record.
        var matched = 0
        /// Key downs that passed for want of a record that came after them: a leak.
        var late = 0
        /// Down records nothing claimed, counted as they leave: the tap never saw the key
        /// (Secure Input hides keys from taps), or it was not asked.
        var unmatchedRecords = 0
    }

    /// How far a record's stamp may be from the event's. A start value: the device test's
    /// side buttons part measures the real difference on each mouse that runs it.
    static let defaultWindow: UInt64 = 25_000_000
    /// Two copies of one edge closer than this are one edge. A side button can't be pressed
    /// twice inside it.
    static let defaultDuplicateWindow: UInt64 = 4_000_000
    static let defaultCapacity = 64

    let window: UInt64
    let duplicateWindow: UInt64
    let capacity: Int

    /// Oldest first.
    private(set) var records: [Record] = []
    /// The keys the mouse holds now, with the source whose down was recorded.
    private var heldBy: [Int: Int] = [:]
    /// Tap side: keys whose down was swallowed and whose up hasn't been seen.
    private(set) var swallowed: Set<Int> = []
    /// Tap side: how many downs of each key went through whose ups haven't: the keyboard holds
    /// them, or the mouse does after a press the tap saw first. Counted, at most 2 (the mouse and
    /// the keyboard), so the mouse's passed release doesn't make the tap forget that the keyboard
    /// still holds the same key.
    private var passedDowns: [Int: Int] = [:]
    /// Tap side: keys whose down went through and whose up hasn't.
    var passedDown: Set<Int> { Set(passedDowns.keys) }
    /// Tap side: keys whose latest down was swallowed, for the repeats that follow it.
    private var lastDownSwallowed: Set<Int> = []
    /// Tap side: swallowed keys the mouse still held when the tap was switched off for a moment
    /// (`resetTapState(keepingHeld:)`). Their repeats are still swallowed while the mouse holds
    /// them. A repeat, or a keyboard press of the same key, may have reached an app unseen
    /// meanwhile, so their release always goes through: an up without its down is harmless.
    private var unsure: Set<Int> = []
    /// Downs that passed though they could have matched, newest last, so a record that
    /// arrives after them is counted late rather than left to match something else.
    private var passedEligible: [(key: Int, at: UInt64)] = []
    private(set) var counters = Counters()
    /// The record the latest match, or late record, was paired with.
    private(set) var lastClaim: Record?

    init(window: UInt64 = defaultWindow, duplicateWindow: UInt64 = defaultDuplicateWindow,
         capacity: Int = defaultCapacity) {
        self.window = window
        self.duplicateWindow = duplicateWindow
        self.capacity = max(1, capacity)
    }

    /// The keys the mouse holds now, from the edges recorded.
    var held: Set<Int> { Set(heldBy.keys) }

    private static func distance(_ a: UInt64, _ b: UInt64) -> UInt64 { a > b ? a - b : b - a }

    // MARK: HID side

    /// Records one edge from the mouse's own channel.
    @discardableResult
    mutating func hid(key: Int, isDown: Bool, at: UInt64, source: Int) -> Recorded {
        let copies = records.filter { $0.key == key && $0.isDown == isDown && Self.distance($0.at, at) <= duplicateWindow }
        if let gap = copies.map({ Self.distance($0.at, at) }).min() { return .duplicate(gap: gap) }
        if isDown { heldBy[key] = source } else { heldBy.removeValue(forKey: key) }
        var record = Record(key: key, isDown: isDown, at: at, source: source)
        if isDown, let i = passedEligible.firstIndex(where: { $0.key == key && Self.distance($0.at, at) <= window }) {
            let tapAt = passedEligible.remove(at: i).at
            record.claimed = true
            counters.late += 1
            lastClaim = record
            append(record)
            return .late(tapAt: tapAt)
        }
        append(record)
        return .recorded
    }

    private mutating func append(_ record: Record) {
        if records.count >= capacity { drop(records.removeFirst()) }
        records.append(record)
    }

    private mutating func drop(_ record: Record) {
        if record.isDown, !record.claimed { counters.unmatchedRecords += 1 }
    }

    /// A HID device of the mouse went away: its records, and the keys it held, go with it.
    mutating func sourceGone(_ source: Int) {
        for record in records where record.source == source { drop(record) }
        records.removeAll { $0.source == source }
        heldBy = heldBy.filter { $0.value != source }
    }

    /// Drops every record and all tap side state: after sleep, or when the listener restarts.
    mutating func reset() {
        records.forEach { drop($0) }
        records = []
        heldBy = [:]
        resetTapState()
    }

    /// Forgets what the tap side knew, keeping the records: the tap missed events (macOS turned
    /// it off for a moment), so a swallowed down whose up went by unseen must not swallow the
    /// keyboard's next up.
    /// `keepingHeld`: the tap sees keys again at once (it was only switched off for a moment).
    /// A swallowed key the mouse still holds then hasn't been released, so its repeats stay
    /// swallowed rather than typing the number over and over in an app. Its release goes
    /// through (`unsure`).
    mutating func resetTapState(keepingHeld: Bool = false) {
        let kept: Set<Int> = keepingHeld ? swallowed.intersection(lastDownSwallowed).filter { heldBy[$0] != nil } : []
        swallowed = kept
        lastDownSwallowed = kept
        unsure = kept
        passedDowns = [:]
        passedEligible = []
    }

    // MARK: Tap side

    /// A key down for `key` with the event's stamp in nanoseconds (nil or 0: none usable).
    /// `eligible`: the caller wants this key from the mouse now (for remapping: mapped, not
    /// paused, listener running).
    mutating func keyDown(key: Int, at: UInt64?, isRepeat: Bool, eligible: Bool) -> Verdict {
        if isRepeat {
            guard swallowed.contains(key), lastDownSwallowed.contains(key) else { return .pass }
            if heldBy[key] != nil { return .swallow }
            // The mouse let go, but after this repeat was made: a busy main thread can hand the
            // tap a repeat after the release was recorded. It is still the mouse's.
            let stamp = at.flatMap { $0 == 0 ? nil : $0 }
            if let stamp, records.contains(where: { $0.key == key && !$0.isDown && $0.at >= stamp }) { return .swallow }
            return .pass
        }
        let stamp = at.flatMap { $0 == 0 ? nil : $0 }
        if eligible, let stamp, let i = closest(key: key, isDown: true, to: stamp) {
            records[i].claimed = true
            lastClaim = records[i]
            counters.matched += 1
            // Already there: its last release went missing, and this press starts over.
            swallowed.insert(key)
            lastDownSwallowed.insert(key)
            unsure.remove(key)
            return .swallowAndFire
        }
        passedDowns[key] = min(2, (passedDowns[key] ?? 0) + 1)
        lastDownSwallowed.remove(key)
        if eligible, let stamp {
            if passedEligible.count >= capacity { passedEligible.removeFirst() }
            passedEligible.append((key, stamp))
        }
        return .pass
    }

    mutating func keyUp(key: Int, at: UInt64?) -> Verdict {
        if unsure.remove(key) != nil {
            // An app may have seen a down of this key while the tap was off: let the up through.
            let stamp = at.flatMap { $0 == 0 ? nil : $0 }
            if let stamp, let record = closest(key: key, isDown: false, to: stamp) { records[record].claimed = true }
            swallowed.remove(key)
            lastDownSwallowed.remove(key)
            passedUp(key)
            return .pass
        }
        guard swallowed.contains(key) else {
            passedUp(key)
            return .pass
        }
        let stamp = at.flatMap { $0 == 0 ? nil : $0 }
        let record = stamp.flatMap { closest(key: key, isDown: false, to: $0) }
        if passedDowns[key] == nil {
            // A release follows its press, record or not. Its record, if there, is spent.
            if let record { records[record].claimed = true }
            swallowed.remove(key)
            lastDownSwallowed.remove(key)
            return .swallow
        }
        // The same key is down on the keyboard too: only the mouse's own release is swallowed.
        guard let record else {
            passedUp(key)
            return .pass
        }
        records[record].claimed = true
        swallowed.remove(key)
        lastDownSwallowed.remove(key)
        return .swallow
    }

    private mutating func passedUp(_ key: Int) {
        guard let count = passedDowns[key] else { return }
        passedDowns[key] = count > 1 ? count - 1 : nil
    }

    /// The unclaimed record of `key` in that direction nearest to `stamp`, within `window`.
    private func closest(key: Int, isDown: Bool, to stamp: UInt64) -> Int? {
        var best: (index: Int, distance: UInt64)?
        for (i, record) in records.enumerated() where record.key == key && record.isDown == isDown && !record.claimed {
            let d = Self.distance(record.at, stamp)
            if d <= window, d < (best?.distance ?? .max) { best = (i, d) }
        }
        return best?.index
    }

    /// Down records nothing has claimed yet. With `counters.unmatchedRecords`, every down the
    /// mouse sent that the tap never matched.
    var unclaimedDowns: Int { records.filter { $0.isDown && !$0.claimed }.count }
}

/// The matcher shared between the HID listener's queue, which records edges, and the event
/// tap on the main thread, which asks for verdicts. One lock, held for a few instructions per
/// call; nothing is called out while holding it, and nothing ever waits for a record.
final class SideKeyEdges: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<SideKeyMatcher>

    init(_ matcher: SideKeyMatcher = SideKeyMatcher()) {
        lock = OSAllocatedUnfairLock(initialState: matcher)
    }

    @discardableResult
    func record(key: Int, isDown: Bool, at: UInt64, source: Int) -> SideKeyMatcher.Recorded {
        lock.withLock { $0.hid(key: key, isDown: isDown, at: at, source: source) }
    }

    /// The verdict, and for a swallowAndFire the record it claimed.
    func keyDown(key: Int, at: UInt64?, isRepeat: Bool, eligible: Bool) -> (SideKeyMatcher.Verdict, SideKeyMatcher.Record?) {
        lock.withLock { matcher in
            let verdict = matcher.keyDown(key: key, at: at, isRepeat: isRepeat, eligible: eligible)
            return (verdict, verdict == .swallowAndFire ? matcher.lastClaim : nil)
        }
    }

    func keyUp(key: Int, at: UInt64?) -> SideKeyMatcher.Verdict {
        lock.withLock { $0.keyUp(key: key, at: at) }
    }

    func sourceGone(_ source: Int) { lock.withLock { $0.sourceGone(source) } }
    func reset() { lock.withLock { $0.reset() } }
    func resetTapState(keepingHeld: Bool = false) { lock.withLock { $0.resetTapState(keepingHeld: keepingHeld) } }
    var counters: SideKeyMatcher.Counters { lock.withLock { $0.counters } }
    var held: Set<Int> { lock.withLock { $0.held } }
}
