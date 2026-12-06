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
    /// Scrooge's apprentice, out with him in a heist: drawn as himself, counted with Scrooge.
    public var apprentice = false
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
    public static let shared = HolidayGame(holiday: .shared, powerUps: .shared)

    @Published public private(set) var peek: HolidayPeek?
    /// In a Scrooge heist, his apprentice on another card, out at the same time as `peek`.
    @Published public private(set) var partner: HolidayPeek?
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
    private var lastSpot: [HolidaySurface: UUID] = [:]
    private var justCaught: [HolidaySurface: Bool] = [:]
    /// The last real click or drag in one of the app's windows: nothing peeks right after one.
    private var lastInteraction: Date?
    private var clickMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []
    /// After a level-up, a couple of peeks halfway between the old speed and the new.
    private var warmUpFrom: Int?
    private var warmUpLeft = 0
    /// The heist out now: Scrooge's and the apprentice's peeks, and which are caught so far.
    private var heist: (ids: Set<UUID>, caught: Set<UUID>)?
    private let powerUps: HolidayPowerUps?
    private var random: () -> Double

    /// How long nothing peeks after a real click or drag.
    static let quietAfterInteraction: TimeInterval = 3

    public init(holiday: Holiday, powerUps: HolidayPowerUps? = nil,
                random: @escaping () -> Double = { Double.random(in: 0..<1) }) {
        self.holiday = holiday
        self.powerUps = powerUps
        self.random = random
        load()
        // A turn later: @Published sends before the property changes, so reading `isFestive`
        // straight away would see the old value.
        holiday.$isFestive.combineLatest(holiday.$stillMode)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in MainActor.assumeIsolated { self?.restartAll() } }
            .store(in: &cancellables)
        // Using a present can open level 8: everything showing the level hears about it.
        powerUps?.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // A new season starts at zero: the stored values are per season.
        holiday.$storageSeason.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.load() }
            .store(in: &cancellables)
    }

    /// 0-based. 7 is level 8, the Scrooge heists: past level 7 once a present has been used.
    public var level: Int {
        let byScore = HolidayGameRules.level(for: score)
        return byScore == HolidayGameRules.levelThresholds.count - 1 && powerUps?.heistUnlocked == true ? byScore + 1 : byScore
    }

    /// How many levels there are for this player: 8 once level 8 is open, 7 before.
    public var levelCount: Int {
        level >= HolidayGameRules.levelThresholds.count ? HolidayGameRules.levelCountWithHeist : HolidayGameRules.levelThresholds.count
    }

    /// Level 8: Scrooge heists come out.
    public var isHeistLevel: Bool { level >= HolidayGameRules.levelThresholds.count }

    // MARK: What the views tell the game

    func register(_ id: UUID, surface: HolidaySurface) {
        spots[id] = Spot(surface: surface)
        #if DEBUG
        // `MACRAZER_HOLIDAY_PEEK=reindeer` (any character) shows one at once on the first
        // card, for still renders of the popover and Settings.
        if peek == nil, let name = ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_PEEK"],
           let character = HolidayCharacter(rawValue: name) {
            _ = forcePeek(character, spot: id)
        }
        // `=heist`: Scrooge on the first card and his apprentice on the second.
        if ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_PEEK"] == "heist", surface == .popover {
            debugHeistSpots.append(id)
            if debugHeistSpots.count == 2 { _ = forceHeist(scrooge: debugHeistSpots[0], apprentice: debugHeistSpots[1]) }
        }
        #endif
    }

    func unregister(_ id: UUID) {
        spots[id] = nil
        if peek?.spot == id || partner?.spot == id { endHeist() }
        if peek?.spot == id { peek = nil }
    }

    func setHovered(_ id: UUID, _ hovered: Bool) {
        spots[id]?.hovered = hovered
    }

    /// The popover opened or closed, or the Settings window came and went.
    public func setVisible(_ surface: HolidaySurface, _ visible: Bool) {
        if visible { visibleSurfaces.insert(surface) } else { visibleSurfaces.remove(surface) }
        if !visible, isOut(on: surface) { endHeist(); self.peek = nil }
        updateClickMonitor()
        restart(surface)
    }

    /// A click on the character showing on this card. Ignored if it already left.
    @discardableResult
    func caught(_ peekID: UUID) -> Bool {
        if heist?.ids.contains(peekID) == true { return caughtInHeist(peekID) }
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

    private func restartAll() {
        updateClickMonitor()
        for surface in HolidaySurface.allCases { restart(surface) }
    }

    private func restart(_ surface: HolidaySurface) {
        loops[surface]?.cancel()
        loops[surface] = nil
        guard holiday.isFestive, !holiday.stillMode, visibleSurfaces.contains(surface) else {
            if !peekIsPinned, isOut(on: surface) { endHeist(); self.peek = nil }
            return
        }
        loops[surface] = Task { [weak self] in await self?.run(surface) }
    }

    private func run(_ surface: HolidaySurface) async {
        while !Task.isCancelled {
            let gap = powerUps?.isActive(.rush) == true ? HolidayGameRules.rushGap
                : HolidayGameRules.gap(score: score, justCaught: justCaught[surface] ?? false)
            justCaught[surface] = false
            try? await Task.sleep(for: .seconds(pick(in: gap)))
            // Wait for a moment with no real click and a card that isn't under the pointer.
            var spot = eligibleSpot(on: surface)
            while !Task.isCancelled, spot == nil {
                try? await Task.sleep(for: .seconds(1))
                spot = eligibleSpot(on: surface)
            }
            guard !Task.isCancelled, let spot else { return }
            if surface == .popover, isHeistLevel, random() < 1 / Double(HolidayGameRules.heistOneIn),
               case let others = eligibleSpots(on: surface).filter({ $0 != spot }), !others.isEmpty {
                let other = others[min(Int(random() * Double(others.count)), others.count - 1)]
                await runHeist(on: surface, scrooge: spot, apprentice: other)
                if Task.isCancelled { return }
                continue
            }
            let bonusOneIn = powerUps?.isActive(.lucky) == true ? 2 : surface.bonusOneIn
            let character = random() < 1 / Double(bonusOneIn) ? surface.bonus : surface.regular
            let warm = warmUpLeft > 0 ? warmUpFrom : nil
            if warmUpLeft > 0 { warmUpLeft -= 1 }
            let seconds = HolidayGameRules.visible(character, level: level, warmingUpFrom: warm) * slowMo
            let peek = HolidayPeek(id: UUID(), spot: spot, character: character,
                                   edge: PeekEdge.allCases[Int(random() * 3) % 3],
                                   position: 0.15 + random() * 0.65, seconds: seconds)
            lastSpot[surface] = spot
            self.peek = peek
            try? await Task.sleep(for: .seconds(seconds))
            // Its own character goes back in, whatever ended the wait. Caught meanwhile, it's
            // gone already and `caught` started a fresh loop; restarted for another reason (a
            // wake, midnight), this one ends too, but never leaves a character out.
            if self.peek?.id == peek.id { self.peek = nil }
            if Task.isCancelled { return }
        }
    }

    /// A card to peek from now, or nil to wait. There's one character at a time across the
    /// popover and Settings, so while one is out anywhere, the other window waits its turn.
    func eligibleSpot(on surface: HolidaySurface) -> UUID? {
        let pool = eligibleSpots(on: surface)
        guard !pool.isEmpty else { return nil }
        return pool[min(Int(random() * Double(pool.count)), pool.count - 1)]
    }

    /// The cards that could take a peek now, in a fixed order; none while one is out.
    private func eligibleSpots(on surface: HolidaySurface) -> [UUID] {
        if peek != nil || partner != nil { return [] }
        if let last = lastInteraction, holiday.now().timeIntervalSince(last) < Self.quietAfterInteraction { return [] }
        let choices = spots.filter { $0.value.surface == surface && !$0.value.hovered }.map(\.key)
        let fresh = choices.filter { $0 != lastSpot[surface] }
        let pool = fresh.isEmpty ? choices : fresh
        return pool.sorted { $0.uuidString < $1.uuidString }
    }

    /// Slow-mo stretches every peek while it runs.
    private var slowMo: Double { powerUps?.isActive(.slowMo) == true ? HolidayGameRules.slowMoFactor : 1 }

    // MARK: Scrooge heists

    /// Scrooge on one card and his apprentice on another, out together. Catching both is the
    /// heist foiled; when time's up with only one caught, the other gets away.
    private func runHeist(on surface: HolidaySurface, scrooge: UUID, apprentice: UUID) async {
        let seconds = HolidayGameRules.heistSeconds * slowMo
        let edge = { PeekEdge.allCases[Int(self.random() * 3) % 3] }
        let him = HolidayPeek(id: UUID(), spot: scrooge, character: .scrooge, edge: edge(),
                              position: 0.15 + random() * 0.65, seconds: seconds)
        let boy = HolidayPeek(id: UUID(), spot: apprentice, character: .scrooge, edge: edge(),
                              position: 0.15 + random() * 0.65, seconds: seconds, apprentice: true)
        heist = ([him.id, boy.id], [])
        lastSpot[surface] = scrooge
        peek = him
        partner = boy
        try? await Task.sleep(for: .seconds(seconds))
        // Cut short (a wake, midnight, the popover closing): both go back in, nothing said.
        if Task.isCancelled { endHeist(); return }
        heistTimedOut(him, boy)
    }

    /// A character, or the heist's apprentice, out on this surface.
    private func isOut(on surface: HolidaySurface) -> Bool {
        [peek, partner].contains { $0.map { spots[$0.spot]?.surface == surface } ?? false }
    }

    /// Time's up for this heist. Foiled meanwhile, `caughtInHeist` already ended it.
    private func heistTimedOut(_ him: HolidayPeek, _ boy: HolidayPeek) {
        guard let heist, heist.ids == [him.id, boy.id] else { return }
        if heist.caught.count == 1 {
            let left = heist.caught.contains(him.id) ? boy : him
            show(HolidayBubble(id: UUID(), spot: left.spot, text: "They got away!", character: .scrooge))
        }
        endHeist()
    }

    private func caughtInHeist(_ peekID: UUID) -> Bool {
        guard var current = heist, !current.caught.contains(peekID),
              let caught = [peek, partner].compactMap({ $0 }).first(where: { $0.id == peekID }),
              let surface = spots[caught.spot]?.surface else { return false }
        current.caught.insert(peekID)
        heist = current
        lastInteraction = nil
        if peek?.id == peekID { peek = nil } else { partner = nil }
        guard current.caught == current.ids else {
            show(HolidayBubble(id: UUID(), spot: caught.spot, text: "One more!", character: .scrooge))
            return true
        }
        heist = nil
        score += HolidayCharacter.scrooge.points
        counts[.scrooge, default: 0] += 1
        save()
        holiday.recordPlayedOnce()
        show(HolidayBubble(id: UUID(), spot: caught.spot, text: HolidayCharacter.scrooge.catchLine, character: .scrooge))
        justCaught[surface] = true
        restart(surface)
        return true
    }

    /// Both back in, whatever ended it.
    private func endHeist() {
        guard heist != nil else { return }
        heist = nil
        peek = nil
        partner = nil
    }

    private func show(_ bubble: HolidayBubble) {
        self.bubble = bubble
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.3))
            if self?.bubble == bubble { self?.bubble = nil }
        }
    }

    private func pick(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + random() * (range.upperBound - range.lowerBound)
    }

    /// Watches clicks and drags in the app's own windows, only while a game is running on an
    /// open surface: never off season. It only notes the time; the event goes on untouched.
    private func updateClickMonitor() {
        if visibleSurfaces.isEmpty || !holiday.isFestive || holiday.stillMode {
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
    private var debugHeistSpots: [UUID] = []

    /// For tests: a heist out straight away on two registered spots, and its time running out.
    func forceHeist(scrooge: UUID, apprentice: UUID) -> (scrooge: HolidayPeek, apprentice: HolidayPeek) {
        let him = HolidayPeek(id: UUID(), spot: scrooge, character: .scrooge, edge: .bottom, position: 0.5, seconds: 2)
        let boy = HolidayPeek(id: UUID(), spot: apprentice, character: .scrooge, edge: .bottom, position: 0.5, seconds: 2,
                              apprentice: true)
        heist = ([him.id, boy.id], [])
        peek = him
        partner = boy
        return (him, boy)
    }

    func timeUp(_ heist: (scrooge: HolidayPeek, apprentice: HolidayPeek)) { heistTimedOut(heist.scrooge, heist.apprentice) }

    /// For tests: show a peek straight away on a registered spot.
    func forcePeek(_ character: HolidayCharacter, spot: UUID) -> HolidayPeek {
        let p = HolidayPeek(id: UUID(), spot: spot, character: character, edge: .bottom, position: 0.5, seconds: 2)
        peek = p
        return p
    }
    #endif
}
