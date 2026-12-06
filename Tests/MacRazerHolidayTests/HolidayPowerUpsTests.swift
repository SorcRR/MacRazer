// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazerHoliday

/// Presents as power-ups, level 8 and the Scrooge heists.
@MainActor
final class HolidayPowerUpsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var clock = Date()
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "HolidayPowerUpsTests.\(UUID().uuidString)")
        clock = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
    }

    private func holiday() -> Holiday {
        Holiday(defaults: defaults, calendar: calendar, now: { [unowned self] in clock }, watchSystem: false, stillness: { false })
    }

    private struct Parts { let holiday: Holiday; let presents: HolidayPresents; let powerUps: HolidayPowerUps; let game: HolidayGame }

    private func make() -> Parts {
        let h = holiday()
        let presents = HolidayPresents(holiday: h)
        let powerUps = HolidayPowerUps(holiday: h, presents: presents)
        return Parts(holiday: h, presents: presents, powerUps: powerUps, game: HolidayGame(holiday: h, powerUps: powerUps))
    }

    /// Scores `n` points as Santa catches.
    private func score(_ game: HolidayGame, _ n: Int) {
        let spot = UUID()
        game.register(spot, surface: .popover)
        for _ in 0..<n { game.caught(game.forcePeek(.santa, spot: spot).id) }
        game.unregister(spot)
    }

    // MARK: Which gift does what

    func testEveryGiftIsAPowerUpAndTheGoldenOnesAreAllThree() {
        for gift in HolidayGift.allCases { XCTAssertFalse(gift.powerUps.isEmpty, gift.rawValue) }
        XCTAssertEqual(HolidayGift.goldenMouse.powerUps, HolidayPowerUp.allCases)
        XCTAssertEqual(HolidayGift.goldenChocolate.powerUpName, "Slow-mo, Rush and Lucky")
        let regular = HolidayGift.allCases.filter { $0.rarity == .regular }
        XCTAssertTrue(regular.allSatisfy { $0.powerUps.count == 1 })
        let byKind = Dictionary(grouping: regular, by: { $0.powerUps[0] }).mapValues(\.count)
        XCTAssertEqual(byKind, [.slowMo: 7, .rush: 6, .lucky: 7])
    }

    // MARK: Using one

    func testAnOpenedPresentIsUsedOnceForTwoMinutes() throws {
        let parts = make()
        XCTAssertFalse(parts.powerUps.canUse(0), "Not opened yet")
        let gift = try XCTUnwrap(parts.presents.open(0))
        XCTAssertTrue(parts.powerUps.canUse(0))
        XCTAssertEqual(parts.powerUps.unused.map(\.box), [0])
        XCTAssertEqual(parts.powerUps.use(0), gift.powerUps)
        for kind in gift.powerUps { XCTAssertTrue(parts.powerUps.isActive(kind)) }
        XCTAssertNil(parts.powerUps.use(0), "Once only")
        XCTAssertTrue(parts.powerUps.unused.isEmpty)
        clock.addTimeInterval(HolidayPowerUps.duration + 1)
        for kind in gift.powerUps { XCTAssertFalse(parts.powerUps.isActive(kind)) }
        // Kept for the season, after a relaunch.
        let again = HolidayPowerUps(holiday: parts.holiday, presents: HolidayPresents(holiday: parts.holiday))
        XCTAssertTrue(again.isUsed(0))
        XCTAssertTrue(again.heistUnlocked)
    }

    func testTheSameKindAgainAddsToWhatsLeft() throws {
        let h = holiday()
        // Always 0: golden chocolate first, then socks. Both are Slow-mo.
        let presents = HolidayPresents(holiday: h, random: { 0 })
        let powerUps = HolidayPowerUps(holiday: h, presents: presents)
        presents.open(0)
        presents.open(1)
        XCTAssertEqual(presents.gifts.prefix(2), [.goldenChocolate, .socks])
        powerUps.use(0)
        clock.addTimeInterval(30)
        powerUps.use(1)
        let left = try XCTUnwrap(powerUps.running(at: clock).first { $0.kind == .slowMo }?.left)
        XCTAssertEqual(left, 2 * HolidayPowerUps.duration - 30, accuracy: 0.01)
    }

    // MARK: Level 8

    func testLevelEightOpensAtLevelSevenWithAPresentUsed() {
        let parts = make()
        score(parts.game, 200)
        XCTAssertEqual(parts.game.level, 6)
        XCTAssertEqual(parts.game.levelCount, 7)
        XCTAssertFalse(parts.game.isHeistLevel)
        parts.presents.open(1)
        parts.powerUps.use(1)
        XCTAssertEqual(parts.game.level, 7, "Level 8")
        XCTAssertEqual(parts.game.levelCount, 8)
        XCTAssertTrue(parts.game.isHeistLevel)
    }

    func testAPresentBelowLevelSevenDoesntSkipAhead() {
        let parts = make()
        score(parts.game, 150)
        parts.presents.open(0)
        parts.powerUps.use(0)
        XCTAssertEqual(parts.game.level, 5)
        XCTAssertFalse(parts.game.isHeistLevel)
    }

    // MARK: Heists

    func testCatchingBothFoilsTheHeist() {
        let game = make().game
        let a = UUID(), b = UUID()
        game.register(a, surface: .popover)
        game.register(b, surface: .popover)
        let heist = game.forceHeist(scrooge: a, apprentice: b)
        XCTAssertTrue(game.caught(heist.apprentice.id))
        XCTAssertEqual(game.score, 0, "One of two counts for nothing yet")
        XCTAssertEqual(game.bubble?.text, "One more!")
        XCTAssertNil(game.partner)
        XCTAssertEqual(game.peek?.id, heist.scrooge.id, "Scrooge is still out")
        XCTAssertFalse(game.caught(heist.apprentice.id), "Not twice")
        XCTAssertTrue(game.caught(heist.scrooge.id))
        XCTAssertEqual(game.score, 10)
        XCTAssertEqual(game.counts[.scrooge], 1)
        XCTAssertEqual(game.bubble?.text, "Heist foiled! +10")
        XCTAssertNil(game.peek)
        game.timeUp(heist)
        XCTAssertEqual(game.bubble?.text, "Heist foiled! +10", "A foiled heist has no time left to run out")
    }

    func testOneCaughtWhenTimesUpGetsNothing() {
        let game = make().game
        let a = UUID(), b = UUID()
        game.register(a, surface: .popover)
        game.register(b, surface: .popover)
        let heist = game.forceHeist(scrooge: a, apprentice: b)
        game.caught(heist.scrooge.id)
        game.timeUp(heist)
        XCTAssertEqual(game.score, 0)
        XCTAssertNil(game.counts[.scrooge])
        XCTAssertEqual(game.bubble?.text, "They got away!")
        XCTAssertEqual(game.bubble?.spot, b, "Said where the apprentice was")
        XCTAssertNil(game.peek)
        XCTAssertNil(game.partner)
        XCTAssertFalse(game.caught(heist.apprentice.id), "Gone")
    }

    func testClosingTheCardEndsTheHeist() {
        let game = make().game
        let a = UUID(), b = UUID()
        game.register(a, surface: .popover)
        game.register(b, surface: .popover)
        let heist = game.forceHeist(scrooge: a, apprentice: b)
        game.unregister(b)
        XCTAssertNil(game.peek)
        XCTAssertNil(game.partner)
        XCTAssertFalse(game.caught(heist.scrooge.id))
    }

    func testClosingThePopoverAfterCatchingOneEndsItQuietly() {
        let game = make().game
        let a = UUID(), b = UUID()
        game.register(a, surface: .popover)
        game.register(b, surface: .popover)
        game.setVisible(.popover, true)
        let heist = game.forceHeist(scrooge: a, apprentice: b)
        game.caught(heist.scrooge.id)
        game.setVisible(.popover, false)
        XCTAssertNil(game.partner, "The apprentice goes in with the popover")
        XCTAssertFalse(game.caught(heist.apprentice.id))
        XCTAssertEqual(game.score, 0)
    }

    func testUsingAPresentTellsAnyoneWatchingTheLevel() throws {
        let parts = make()
        score(parts.game, 200)
        parts.presents.open(2)
        var heard = 0
        let watch = parts.game.objectWillChange.sink { heard += 1 }
        parts.powerUps.use(2)
        XCTAssertGreaterThan(heard, 0)
        withExtendedLifetime(watch) {}
    }

    // MARK: The Worker

    func testScroogeGoesToTheWorkerOnlyOnceThereIsOne() {
        XCTAssertNil(HolidaySantaClient.json([.santa: 3])["scrooge"], "Exactly what older apps send")
        XCTAssertEqual(HolidaySantaClient.json([.santa: 3]).count, 4)
        XCTAssertEqual(HolidaySantaClient.json([.santa: 3, .scrooge: 2])["scrooge"], 2)
    }

    func testAdoptingTheWorkersCountsIncludesHeists() {
        let game = make().game
        game.adopt([.santa: 5, .scrooge: 2])
        XCTAssertEqual(game.score, 25)
    }
}
