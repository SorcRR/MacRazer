// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import Combine

/// What a present does when it's used. Every gift is one of the three; the golden ones are all
/// three at once.
public enum HolidayPowerUp: String, CaseIterable, Sendable {
    /// Characters stay out 1.5 s longer.
    case slowMo
    /// No gaps: the next one peeks out straight after.
    case rush
    /// Half the peeks, on average, are Rudolph or Little Krampus.
    case lucky

    public var name: String {
        switch self {
        case .slowMo: "Slow-mo"
        case .rush: "Rush"
        case .lucky: "Lucky"
        }
    }

    /// What it does, in a few words.
    public var effect: String {
        switch self {
        case .slowMo: "They stay out 1.5 s longer"
        case .rush: "No waiting between peeks"
        case .lucky: "Rudolph and Krampus more often"
        }
    }

    public var symbol: String {
        switch self {
        case .slowMo: "tortoise.fill"
        case .rush: "bolt.fill"
        case .lucky: "sparkles"
        }
    }
}

extension HolidayGift {
    /// The power-ups this gift gives when used: one, or all three for the golden ones.
    public var powerUps: [HolidayPowerUp] {
        switch self {
        case .socks, .mitten, .hotCocoa, .uglySweater, .mouseScarf, .fruitcake, .pinecone: [.slowMo]
        case .candyCane, .spareBattery, .wrongCable, .tangledLights, .banana, .carrot: [.rush]
        case .snowGlobe, .rubberDuck, .paperCrown, .gingerbreadMouse, .appTip, .coal, .mousePad: [.lucky]
        case .goldenMouse, .goldenChocolate: HolidayPowerUp.allCases
        }
    }

    /// "Slow-mo", or "Slow-mo, Rush and Lucky" for a golden one.
    public var powerUpName: String {
        let names = powerUps.map(\.name)
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }
}

/// The opened presents as power-ups: each can be used once, from Christmas Day until the
/// season ends, for two minutes of play. The clock runs only while the game does (the popover
/// or Settings open, with the decorations on and moving): using one from the presents window,
/// with the popover closed, loses nothing. Kept per season on this Mac; nothing here goes to
/// the Worker, and the score is counted as always, catch by catch.
@MainActor
public final class HolidayPowerUps: ObservableObject {
    public static let shared = HolidayPowerUps(holiday: .shared, presents: .shared)

    /// How long one runs. Using the same kind again adds this to what's left.
    public static let duration: TimeInterval = 120

    /// The boxes whose gift has been used.
    @Published public private(set) var used: Set<Int> = []
    /// Seconds of play each power-up had left when the clock last stopped or started.
    @Published private var left: [HolidayPowerUp: TimeInterval] = [:]
    /// Since when the game has been running, while it is: the clock runs from here.
    @Published public private(set) var playingSince: Date?

    private let holiday: Holiday
    private let presents: HolidayPresents
    private var cancellables: Set<AnyCancellable> = []
    /// While playing, saves what's left every few seconds: a crash or a forced quit gives
    /// back at most that much.
    private var saver: Task<Void, Never>?
    static let saveEvery: Duration = .seconds(5)

    init(holiday: Holiday, presents: HolidayPresents) {
        self.holiday = holiday
        self.presents = presents
        load()
        holiday.$storageSeason.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.load() }
            .store(in: &cancellables)
        // A box opened or the picks changed: what can be used changes with it.
        presents.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    /// Opened boxes not used yet, in box order.
    public var unused: [(box: Int, gift: HolidayGift)] {
        (0..<HolidayPresents.count).compactMap { box in
            guard !used.contains(box), let gift = presents.gift(in: box) else { return nil }
            return (box, gift)
        }
    }

    /// Whether this box's gift can be used now: opened, not used, and in a season where the
    /// characters come out (not with Reduce Motion or Low Power Mode, when nobody peeks).
    public func canUse(_ box: Int) -> Bool {
        holiday.isFestive && !holiday.stillMode && !used.contains(box) && presents.gift(in: box) != nil
    }

    public func isUsed(_ box: Int) -> Bool { used.contains(box) }

    /// Uses a box's gift. Returns what it started, or nil if it can't be used.
    @discardableResult
    public func use(_ box: Int) -> [HolidayPowerUp]? {
        guard canUse(box), let gift = presents.gift(in: box) else { return nil }
        settle(at: holiday.now())
        for kind in gift.powerUps { left[kind, default: 0] += Self.duration }
        used.insert(box)
        save()
        // Used while playing: save as it runs.
        if isPlaying { startSaving() }
        return gift.powerUps
    }

    /// Whether the game is running now. The game says so whenever that changes.
    public var isPlaying: Bool { playingSince != nil }

    func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        let now = holiday.now()
        settle(at: now)
        playingSince = playing ? now : nil
        save()
        if playing { startSaving() } else { stopSaving() }
    }

    private func startSaving() {
        guard saver == nil, !left.isEmpty else { return }
        saver = Task { [weak self] in
            // idle: only while playing with a power-up running: stopped by `setPlaying(false)`, or
            // here once the last one runs out.
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.saveEvery)
                guard let self, !Task.isCancelled else { return }
                self.flush()
                // All run out: settled, so the change is published and the countdown's
                // once-a-second clock goes away with it, rather than ticking on over nothing.
                if self.running(at: self.holiday.now()).isEmpty {
                    self.settle(at: self.holiday.now())
                    self.saver = nil
                    return
                }
            }
        }
    }

    private func stopSaving() {
        saver?.cancel()
        saver = nil
    }

    /// Saves what's left as of now. The app calls it as it quits, so time played with the
    /// popover open isn't given back on the next launch. Only storage changes: nothing that
    /// views watch, so the saves every few seconds while playing redraw nothing.
    public func flush() { save() }

    /// Seconds of play left for a power-up.
    public func timeLeft(_ kind: HolidayPowerUp, at now: Date) -> TimeInterval {
        let l = left[kind] ?? 0
        guard let since = playingSince else { return l }
        // A clock set back never adds time.
        return max(0, l - max(0, now.timeIntervalSince(since)))
    }

    /// Changing the game now: some time left, and the game running.
    public func isActive(_ kind: HolidayPowerUp) -> Bool {
        isPlaying && timeLeft(kind, at: holiday.now()) > 0
    }

    /// The ones with time left, longest first. They count down only while playing.
    public func running(at now: Date) -> [(kind: HolidayPowerUp, left: TimeInterval)] {
        HolidayPowerUp.allCases.compactMap { kind in
            let l = timeLeft(kind, at: now)
            return l > 0 ? (kind, l) : nil
        }
        .sorted { $0.left != $1.left ? $0.left > $1.left : $0.kind.rawValue < $1.kind.rawValue }
    }

    /// Brings `left` up to now, so it counts from here.
    private func settle(at now: Date) {
        for kind in HolidayPowerUp.allCases { left[kind] = timeLeft(kind, at: now) }
        left = left.filter { $0.value > 0 }
        if playingSince != nil { playingSince = now }
    }

    // MARK: Storage

    private func load() {
        used = Set(holiday.stored([Int].self, "powerups.used") ?? [])
        let raw = holiday.stored([String: Double].self, "powerups.left") ?? [:]
        left = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in HolidayPowerUp(rawValue: k).map { ($0, v) } })
            .filter { $0.value > 0 }
        // A new season mid-game: the clock goes on running if the game is, from now.
        let playing = isPlaying
        stopSaving()
        playingSince = playing ? holiday.now() : nil
        if playing { startSaving() }
        #if DEBUG
        // `MACRAZER_HOLIDAY_POWERUP=slowMo` (or rush, lucky, or several: `slowMo,rush,lucky` as a
        // golden gift gives) starts them with 1:37 left, as if box 1's present were used, for
        // still renders.
        if let names = ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_POWERUP"] {
            for kind in names.split(separator: ",").compactMap({ HolidayPowerUp(rawValue: String($0)) }) {
                left[kind] = Self.duration - 23
                used = [0]
            }
        }
        #endif
    }

    /// What's left as of now, worked out rather than taken from `left`, which counts from
    /// when the clock last started.
    private func save() {
        let now = holiday.now()
        let settled = HolidayPowerUp.allCases.compactMap { kind -> (String, Double)? in
            let l = timeLeft(kind, at: now)
            return l > 0 ? (kind.rawValue, l) : nil
        }
        holiday.setStored(Array(used).sorted(), "powerups.used")
        holiday.setStored(Dictionary(uniqueKeysWithValues: settled), "powerups.left")
    }
}
