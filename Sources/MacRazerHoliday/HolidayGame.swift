// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Combine

/// Which edge of a card a character peeks out from.
public enum PeekEdge: CaseIterable, Sendable {
    case bottom, top, trailing
}

/// One character out of hiding: on which card, from which edge, and where along it.
public struct HolidayPeek: Equatable, Sendable {
    public let id: UUID
    public let spot: UUID
    public let character: HolidayCharacter
    public let edge: PeekEdge
    /// Where along the edge, 0 to 1.
    public let position: Double
    /// How long it stays out, slide included.
    public let seconds: Double
}

/// A "Ho ho ho!" over the card a character was caught on.
public struct HolidayBubble: Equatable, Sendable {
    public let id: UUID
    public let spot: UUID
    public let text: String
    public let character: HolidayCharacter
}

/// What the app's popover delegate tells the module: the popover really opened or closed.
/// SwiftUI's own appear and disappear can't say this, because the app builds the popover's
/// views ahead of time, before anyone opens it.
public enum HolidayPopover {
    @MainActor public static func didShow() {
        Holiday.shared.setPopoverOpen(true)
        HolidayGame.shared.setVisible(.popover, true)
    }

    @MainActor public static func didClose() {
        Holiday.shared.setPopoverOpen(false)
        HolidayGame.shared.setVisible(.popover, false)
    }
}

/// The catch game. Cards register as places to peek from; the game picks one at a time, keeps
/// the score and the level, and stays out of the way of the real app: nothing peeks from the
/// card under the pointer, nothing peeks for a few seconds after a real click or while
/// something's being dragged, and nothing runs while the popover or window is closed.
@MainActor
public final class HolidayGame: ObservableObject {
    public static let shared = HolidayGame(holiday: .shared, powerUps: .shared, watchScreens: true)

    @Published public private(set) var peek: HolidayPeek?
    @Published public private(set) var bubble: HolidayBubble?
    @Published public private(set) var score = 0
    @Published public private(set) var counts: [HolidayCharacter: Int] = [:]

    private let holiday: Holiday
    /// For tests: whether the click monitor is in.
    var watchingClicks: Bool { clickMonitor != nil }
    private struct Spot { let surface: HolidaySurface; var hovered = false }
    private var spots: [UUID: Spot] = [:]
    private var visibleSurfaces: Set<HolidaySurface> = []
    private var loops: [HolidaySurface: Task<Void, Never>] = [:]
    /// Peek loops started, for the tests: a restart pulls back a character that's out.
    private(set) var loopStarts = 0
    private var lastSpot: [HolidaySurface: UUID] = [:]
    private var justCaught: [HolidaySurface: Bool] = [:]
    /// The last real click or drag in one of the app's windows: nothing peeks right after one.
    private var lastInteraction: Date?
    private var clickMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []
    /// The screens are on and unlocked. A popover or Settings left open over a closed lid
    /// mustn't count down a power-up through the night.
    @Published private var screensLit = true
    /// The app's game follows the real screens; the tests' set them with `setScreensLit`.
    private var screens: ScreenWatch?
    /// After a level-up, a couple of peeks halfway between the old speed and the new.
    private var warmUpFrom: Int?
    private var warmUpLeft = 0
    /// The presents used as power-ups: Slow-mo, Rush and Lucky change the timing and the odds.
    private let powerUps: HolidayPowerUps?
    private var random: () -> Double

    /// How long nothing peeks after a real click or drag.
    static let quietAfterInteraction: TimeInterval = 3

    public init(holiday: Holiday, powerUps: HolidayPowerUps? = nil, watchScreens: Bool = false,
                random: @escaping () -> Double = { Double.random(in: 0..<1) }) {
        self.holiday = holiday
        self.powerUps = powerUps
        self.random = random
        load()
        // A turn later: @Published sends before the property changes, so reading `isFestive`
        // straight away would see the old value.
        holiday.$isFestive.combineLatest(holiday.$stillMode, holiday.$bannerInLayout)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.restartAll() } }
            .store(in: &cancellables)
        // A new season starts at zero: the stored values are per season.
        holiday.$storageSeason.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.load() }
            .store(in: &cancellables)
        if watchScreens {
            let screens = ScreenWatch()
            screens.onChange = { [weak self] lit in self?.setScreensLit(lit) }
            self.screens = screens
            // Launched behind the lock screen (an update's relaunch): dark from the start.
            setScreensLit(screens.lit)
        }
    }

    public var level: Int { HolidayGameRules.level(for: score) }

    /// Whether characters may come out in the popover: decorations on and moving, the screens
    /// on, and the first-open banner not in it. While it is, the popover has a question to ask
    /// and nothing peeks over it. Not "until it's answered": the app leaves the banner out while
    /// it has a notice of its own, sometimes all season, and the game would never start.
    /// Nothing here changes as the popover opens, so what it shows keeps its height.
    public var canPlay: Bool { canPlay(on: .popover) }

    /// The same for a surface. The banner is the popover's: Settings plays regardless.
    func canPlay(on surface: HolidaySurface) -> Bool {
        holiday.isFestive && !holiday.stillMode && screensLit && !(surface == .popover && holiday.bannerInLayout)
    }

    // MARK: What the views tell the game

    func register(_ id: UUID, surface: HolidaySurface) {
        defer { updatePlaying() }
        spots[id] = Spot(surface: surface)
        #if DEBUG
        // `MACRAZER_HOLIDAY_PEEK=reindeer` (any character) shows one at once on the first
        // card, for still renders of the popover and Settings.
        if peek == nil, let name = ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_PEEK"],
           let character = HolidayCharacter(rawValue: name) {
            _ = forcePeek(character, spot: id)
        }
        #endif
    }

    func unregister(_ id: UUID) {
        defer { updatePlaying() }
        spots[id] = nil
        if peek?.spot == id { peek = nil }
    }

    func setHovered(_ id: UUID, _ hovered: Bool) {
        spots[id]?.hovered = hovered
    }

    /// The popover opened or closed, or the Settings window came and went.
    public func setVisible(_ surface: HolidaySurface, _ visible: Bool) {
        if visible { visibleSurfaces.insert(surface) } else { visibleSurfaces.remove(surface) }
        if !visible, let peek, spots[peek.spot]?.surface == surface { self.peek = nil }
        updateClickMonitor()
        restart(surface)
    }

    /// A click on the character showing on this card. Ignored if it already left.
    @discardableResult
    func caught(_ peekID: UUID) -> Bool {
        guard let peek, peek.id == peekID, let surface = spots[peek.spot]?.surface else { return false }
        self.peek = nil
        // The click that caught it isn't a click on the app: no quiet time after it.
        lastInteraction = nil
        let before = level
        score += peek.character.points
        counts[peek.character, default: 0] += 1
        if level > before { warmUpFrom = before; warmUpLeft = HolidayGameRules.warmUpPeeks }
        save()
        holiday.recordPlayedOnce()
        let bubble = HolidayBubble(id: UUID(), spot: peek.spot, text: peek.character.catchLine, character: peek.character)
        self.bubble = bubble
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.3))
            if self?.bubble == bubble { self?.bubble = nil }
        }
        justCaught[surface] = true
        restart(surface)
        return true
    }

    // MARK: The loop

    /// Something every surface depends on changed. A surface whose answer stayed the same
    /// keeps its loop, so the popover's banner coming or going doesn't pull an elf back into
    /// Settings mid-peek.
    private func restartAll() {
        updateClickMonitor()
        for surface in HolidaySurface.allCases
        where (loops[surface] != nil) != (canPlay(on: surface) && visibleSurfaces.contains(surface)) {
            restart(surface)
        }
    }

    private func restart(_ surface: HolidaySurface) {
        loops[surface]?.cancel()
        loops[surface] = nil
        guard canPlay(on: surface), visibleSurfaces.contains(surface) else {
            if let peek, !peekIsPinned, spots[peek.spot]?.surface == surface { self.peek = nil }
            return
        }
        loopStarts += 1
        loops[surface] = Task { [weak self] in await self?.run(surface) }
    }

    private func run(_ surface: HolidaySurface) async {
        // idle: only while a surface that can play is on screen; `restart` cancels it otherwise.
        while !Task.isCancelled {
            let gap = powerUps?.isActive(.rush) == true ? HolidayGameRules.rushGap
                : HolidayGameRules.gap(score: score, justCaught: justCaught[surface] ?? false)
            justCaught[surface] = false
            // In short steps while a Rush could be used, so one used mid-wait cuts the wait
            // short at once. With none to use, in one go.
            let wait = pick(in: gap)
            var waited = 0.0
            while waited < wait, !Task.isCancelled {
                if waited >= HolidayGameRules.rushGap.upperBound, powerUps?.isActive(.rush) == true { break }
                let rushToUse = powerUps?.unused.contains { $0.gift.powerUps.contains(.rush) } == true
                let step = rushToUse ? min(0.25, wait - waited) : wait - waited
                try? await Task.sleep(for: .seconds(step))
                waited += step
            }
            // Wait for a moment with no real click and a card that isn't under the pointer.
            var spot = eligibleSpot(on: surface)
            while !Task.isCancelled, spot == nil {
                try? await Task.sleep(for: .seconds(1))
                spot = eligibleSpot(on: surface)
            }
            guard !Task.isCancelled, let spot else { return }
            let bonusOneIn = powerUps?.isActive(.lucky) == true ? 2 : surface.bonusOneIn
            let character = random() < 1 / Double(bonusOneIn) ? surface.bonus : surface.regular
            let warm = warmUpLeft > 0 ? warmUpFrom : nil
            if warmUpLeft > 0 { warmUpLeft -= 1 }
            let slowMo = powerUps?.isActive(.slowMo) == true ? HolidayGameRules.slowMoExtraSeconds : 0
            let seconds = HolidayGameRules.visible(character, level: level, warmingUpFrom: warm) + slowMo
            let peek = HolidayPeek(id: UUID(), spot: spot, character: character,
                                   edge: PeekEdge.allCases[Int(random() * 3) % 3],
                                   position: 0.15 + random() * 0.65, seconds: seconds)
            lastSpot[surface] = spot
            self.peek = peek
            try? await Task.sleep(for: .seconds(seconds))
            // Its own character goes back in, whatever ended the wait. Caught meanwhile, it's
            // gone already and `caught` started a fresh loop; stopped for another reason (the
            // screens going dark, the season ending), this one ends too, but never leaves a character out.
            if self.peek?.id == peek.id { self.peek = nil }
            if Task.isCancelled { return }
        }
    }

    /// A card to peek from now, or nil to wait. There's one character at a time across the
    /// popover and Settings, so while one is out anywhere, the other window waits its turn.
    func eligibleSpot(on surface: HolidaySurface) -> UUID? {
        if peek != nil { return nil }
        if let last = lastInteraction, holiday.now().timeIntervalSince(last) < Self.quietAfterInteraction { return nil }
        let choices = spots.filter { $0.value.surface == surface && !$0.value.hovered }.map(\.key)
        let fresh = choices.filter { $0 != lastSpot[surface] }
        let pool = fresh.isEmpty ? choices : fresh
        guard !pool.isEmpty else { return nil }
        return pool.sorted { $0.uuidString < $1.uuidString }[min(Int(random() * Double(pool.count)), pool.count - 1)]
    }

    private func pick(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + random() * (range.upperBound - range.lowerBound)
    }

    /// Watches clicks and drags in the app's own windows, only while a game is running on an
    /// open surface: never off season. It only notes the time; the event goes on untouched.
    /// The power-ups' clock runs while a character could come out: the game on, and a card to
    /// peek from on screen. A popover on its leaderboard or another sub-page has none, and the
    /// clock waits there.
    private func updatePlaying() {
        let peekable = spots.values.contains { visibleSurfaces.contains($0.surface) && canPlay(on: $0.surface) }
        powerUps?.setPlaying(peekable)
    }

    /// The screens went dark (sleep, lock, another user) or came back: the peeks, the click
    /// monitor and the power-ups' clock stop and start with them.
    func setScreensLit(_ lit: Bool) {
        guard lit != screensLit else { return }
        screensLit = lit
        restartAll()
    }

    private func updateClickMonitor() {
        // The power-ups' clock runs exactly while the game can: the same test.
        updatePlaying()
        if !visibleSurfaces.contains(where: { canPlay(on: $0) }) {
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
        } else if clickMonitor == nil {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
                MainActor.assumeIsolated { self?.lastInteraction = self?.holiday.now() }
                return event
            }
        }
    }

    /// The Worker's catches, on joining again after a reinstall: each count the higher of the
    /// two, so nothing caught on either side is lost.
    func adopt(_ stored: [HolidayCharacter: Int]) {
        var changed = false
        for (character, n) in stored where n > counts[character, default: 0] {
            counts[character] = n
            changed = true
        }
        guard changed else { return }
        score = counts.reduce(0) { $0 + $1.key.points * $1.value }
        save()
    }

    // MARK: Storage

    private func load() {
        score = holiday.stored(Int.self, "score") ?? 0
        let raw = holiday.stored([String: Int].self, "counts") ?? [:]
        counts = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in HolidayCharacter(rawValue: k).map { ($0, v) } })
        #if DEBUG
        // `MACRAZER_HOLIDAY_SCORE=3` starts as if that many Santas were caught, for renders of
        // the footer after the first catch. Never saved unless a catch saves it.
        if let text = ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_SCORE"], let n = Int(text), n >= 0 {
            score = n
            counts = n > 0 ? [.santa: n] : [:]
        }
        #endif
    }

    private func save() {
        holiday.setStored(score, "score")
        holiday.setStored(Dictionary(uniqueKeysWithValues: counts.map { ($0.key.rawValue, $0.value) }), "counts")
    }

    /// A still render's forced peek stays put, whatever the game does around it.
    private var peekIsPinned: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_PEEK"] != nil
        #else
        false
        #endif
    }

    #if DEBUG
    /// For tests: show a peek straight away on a registered spot.
    func forcePeek(_ character: HolidayCharacter, spot: UUID) -> HolidayPeek {
        let p = HolidayPeek(id: UUID(), spot: spot, character: character, edge: .bottom, position: 0.5, seconds: 2)
        peek = p
        return p
    }
    #endif
}
