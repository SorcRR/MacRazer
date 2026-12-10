// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazerHoliday

/// Presents as power-ups.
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
        parts.powerUps.setPlaying(true)
        XCTAssertEqual(parts.powerUps.use(0), gift.powerUps)
        for kind in gift.powerUps { XCTAssertTrue(parts.powerUps.isActive(kind)) }
        XCTAssertNil(parts.powerUps.use(0), "Once only")
        XCTAssertTrue(parts.powerUps.unused.isEmpty)
        clock.addTimeInterval(HolidayPowerUps.duration + 1)
        for kind in gift.powerUps { XCTAssertFalse(parts.powerUps.isActive(kind)) }
        // Kept for the season, after a relaunch.
        let again = HolidayPowerUps(holiday: parts.holiday, presents: HolidayPresents(holiday: parts.holiday))
        XCTAssertTrue(again.isUsed(0))
    }

    func testTheSameKindAgainAddsToWhatsLeft() throws {
        let h = holiday()
        // Always 0: golden chocolate first, then socks. Both are Slow-mo.
        let presents = HolidayPresents(holiday: h, random: { 0 })
        let powerUps = HolidayPowerUps(holiday: h, presents: presents)
        presents.open(0)
        presents.open(1)
        XCTAssertEqual(presents.gifts.prefix(2), [.goldenChocolate, .socks])
        powerUps.setPlaying(true)
        powerUps.use(0)
        clock.addTimeInterval(30)
        powerUps.use(1)
        let left = try XCTUnwrap(powerUps.running(at: clock).first { $0.kind == .slowMo }?.left)
        XCTAssertEqual(left, 2 * HolidayPowerUps.duration - 30, accuracy: 0.01)
    }

    /// Used from the presents window with the popover closed: nothing counts down until the
    /// game runs again.
    func testTheClockRunsOnlyWhilePlaying() throws {
        let parts = make()
        let gift = try XCTUnwrap(parts.presents.open(0))
        let kind = try XCTUnwrap(gift.powerUps.first)
        parts.powerUps.use(0)
        XCTAssertFalse(parts.powerUps.isActive(kind), "Not while nothing is playing")
        clock.addTimeInterval(600)
        XCTAssertEqual(parts.powerUps.timeLeft(kind, at: clock), HolidayPowerUps.duration, "Paused")
        parts.powerUps.setPlaying(true)
        clock.addTimeInterval(50)
        XCTAssertTrue(parts.powerUps.isActive(kind))
        parts.powerUps.setPlaying(false)
        clock.addTimeInterval(3600)
        XCTAssertEqual(parts.powerUps.timeLeft(kind, at: clock), HolidayPowerUps.duration - 50, accuracy: 0.01)
        // Kept as it was over a relaunch.
        let again = HolidayPowerUps(holiday: parts.holiday, presents: HolidayPresents(holiday: parts.holiday))
        XCTAssertEqual(again.timeLeft(kind, at: clock), HolidayPowerUps.duration - 50, accuracy: 0.01)
    }

    /// The game starts and stops the clock as the popover opens and closes.
    func testTheGameRunsTheClock() {
        let parts = make()
        parts.holiday.keep()
        let card = UUID()
        parts.game.register(card, surface: .popover)
        XCTAssertFalse(parts.powerUps.isPlaying)
        parts.game.setVisible(.popover, true)
        XCTAssertTrue(parts.powerUps.isPlaying)
        parts.game.setVisible(.popover, false)
        XCTAssertFalse(parts.powerUps.isPlaying)
    }

    /// On a sub-page (the leaderboard) the main page's cards are gone: nothing can peek, and
    /// the clock waits.
    func testTheClockWaitsWithNoCardToPeekFrom() {
        let parts = make()
        parts.holiday.keep()
        let card = UUID()
        parts.game.register(card, surface: .popover)
        parts.game.setVisible(.popover, true)
        XCTAssertTrue(parts.powerUps.isPlaying)
        parts.game.unregister(card)
        XCTAssertFalse(parts.powerUps.isPlaying, "Leaderboard page: no cards")
        parts.game.register(card, surface: .popover)
        XCTAssertTrue(parts.powerUps.isPlaying, "Back on the main page")
    }

    /// Nothing peeks over the first-open banner: the game, and the power-ups' clock, wait
    /// while it's on screen, until "Keep it".
    func testNothingPlaysWhileTheBannerIsOnScreen() {
        let parts = make()
        XCTAssertTrue(parts.holiday.bannerPending)
        parts.holiday.setBannerInView(true)
        XCTAssertFalse(parts.game.canPlay, "Already in the popover built ahead of time")
        parts.holiday.setPopoverOpen(true)
        XCTAssertFalse(parts.game.canPlay)
        parts.game.register(UUID(), surface: .popover)
        parts.game.setVisible(.popover, true)
        XCTAssertFalse(parts.powerUps.isPlaying)
        parts.holiday.keep()
        XCTAssertTrue(parts.game.canPlay)
    }

    /// The banner is the popover's: Settings plays while it waits there.
    func testTheBannerHoldsOnlyThePopover() {
        let parts = make()
        parts.holiday.setBannerInView(true)
        XCTAssertFalse(parts.game.canPlay(on: .popover))
        XCTAssertTrue(parts.game.canPlay(on: .settings))
        parts.game.register(UUID(), surface: .settings)
        parts.game.setVisible(.settings, true)
        XCTAssertTrue(parts.powerUps.isPlaying)
    }

    /// The app has a notice of its own (Synapse, a mouse on Bluetooth) and leaves the banner
    /// out, maybe all season: the game doesn't wait for an answer it can't get.
    func testABannerThatCantShowDoesntStopTheGame() {
        let parts = make()
        XCTAssertTrue(parts.holiday.bannerPending)
        parts.holiday.setBannerInView(false)
        parts.holiday.setPopoverOpen(true)
        XCTAssertTrue(parts.game.canPlay)
        parts.game.register(UUID(), surface: .popover)
        parts.game.setVisible(.popover, true)
        XCTAssertTrue(parts.powerUps.isPlaying)
    }

    /// The lid closed with the popover or Settings open: the clock stops with the screens and
    /// starts again when they're back.
    func testTheClockStopsWhileTheScreensAreDark() throws {
        let parts = make()
        parts.holiday.keep()
        let kind = try XCTUnwrap(XCTUnwrap(parts.presents.open(0)).powerUps.first)
        parts.powerUps.use(0)
        parts.game.register(UUID(), surface: .popover)
        parts.game.setVisible(.popover, true)
        XCTAssertTrue(parts.powerUps.isPlaying)
        clock.addTimeInterval(20)
        parts.game.setScreensLit(false)
        XCTAssertFalse(parts.powerUps.isPlaying)
        XCTAssertFalse(parts.game.canPlay, "No peeks either")
        clock.addTimeInterval(8 * 3600)
        XCTAssertEqual(parts.powerUps.timeLeft(kind, at: clock), HolidayPowerUps.duration - 20, accuracy: 0.01)
        parts.game.setScreensLit(true)
        XCTAssertTrue(parts.powerUps.isPlaying)
    }

    /// Sleep, the lock and another user each darken the screens; waking from one doesn't
    /// light them while another still holds. Back from another user counts as unlocked.
    func testTheScreensAreSeenOnlyWhenNothingHidesThem() {
        var state = ScreenState(locked: true)
        XCTAssertFalse(state.lit, "Launched behind the lock screen")
        state.locked = false
        XCTAssertTrue(state.lit)
        state.displaysAsleep = true
        state.locked = true
        state.displaysAsleep = false
        XCTAssertFalse(state.lit, "Woken onto the lock screen")
        state.switchedAway = true
        state.sessionBecameActive()
        XCTAssertTrue(state.lit, "Back from another user with no unlock sent")
    }

    /// A fast unlock can come before the wake, while the system still says locked: that stale
    /// read doesn't lock the screens again. Later, the system's word counts.
    func testAFastUnlockOutrunsTheWake() {
        let unlock = Date(timeIntervalSinceReferenceDate: 1000)
        var state = ScreenState(locked: true)
        state.setLocked(false, at: unlock)
        state.systemSaysLocked(at: unlock.addingTimeInterval(1))
        XCTAssertTrue(state.lit, "The wake's stale read")
        state.systemSaysLocked(at: unlock.addingTimeInterval(ScreenState.unlockGrace + 1))
        XCTAssertFalse(state.lit, "Locked again, with the notification missed")
        state.setLocked(true, at: unlock)
        state.setLocked(false, at: unlock.addingTimeInterval(100))
        state.setLocked(true, at: unlock.addingTimeInterval(101))
        XCTAssertFalse(state.lit, "A lock notification always counts")
    }

    /// The popover's banner coming or going leaves a peek in Settings alone.
    func testTheBannerDoesntInterruptSettings() async throws {
        let parts = make()
        let spot = UUID()
        parts.game.register(spot, surface: .settings)
        parts.game.setVisible(.settings, true)
        let starts = parts.game.loopStarts
        XCTAssertGreaterThan(starts, 0, "Settings is playing")
        XCTAssertTrue(parts.powerUps.isPlaying)
        parts.holiday.setBannerInView(true)
        // The game hears of it a turn later, on the main queue.
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(parts.game.loopStarts, starts, "Settings' loop, and its peek, carry on")
        XCTAssertTrue(parts.powerUps.isPlaying)
    }

    /// Quitting with the popover open: the time played is kept as played, not given back.
    func testQuittingWhilePlayingKeepsTheTimeUsed() throws {
        let parts = make()
        let kind = try XCTUnwrap(XCTUnwrap(parts.presents.open(0)).powerUps.first)
        parts.powerUps.setPlaying(true)
        parts.powerUps.use(0)
        clock.addTimeInterval(110)
        parts.powerUps.flush()
        let again = HolidayPowerUps(holiday: parts.holiday, presents: HolidayPresents(holiday: parts.holiday))
        XCTAssertEqual(again.timeLeft(kind, at: clock), 10, accuracy: 0.01)
    }

    func testAClockSetBackAddsNoTime() throws {
        let parts = make()
        let kind = try XCTUnwrap(XCTUnwrap(parts.presents.open(0)).powerUps.first)
        parts.powerUps.setPlaying(true)
        parts.powerUps.use(0)
        clock.addTimeInterval(-600)
        XCTAssertEqual(parts.powerUps.timeLeft(kind, at: clock), HolidayPowerUps.duration, accuracy: 0.01)
    }

    func testNotWithReduceMotion() throws {
        let h = Holiday(defaults: defaults, calendar: calendar, now: { [unowned self] in clock }, watchSystem: false, stillness: { true })
        let presents = HolidayPresents(holiday: h)
        let powerUps = HolidayPowerUps(holiday: h, presents: presents)
        presents.open(0)
        XCTAssertFalse(powerUps.canUse(0))
        XCTAssertNil(powerUps.use(0))
    }

    func testUsedPresentsLeaveTheListToUse() throws {
        let parts = make()
        for box in 0..<HolidayPresents.count { parts.presents.open(box) }
        XCTAssertEqual(parts.powerUps.unused.map(\.box), [0, 1, 2])
        parts.powerUps.use(1)
        XCTAssertEqual(parts.powerUps.unused.map(\.box), [0, 2])
    }

    /// The unopened presents' gift: a short shake that comes to rest, inside its three seconds.
    func testTheGiftShakesBrieflyThenRests() {
        XCTAssertEqual(WigglingGift.steps.last, 0, "Ends at rest")
        XCTAssertTrue(WigglingGift.steps.dropLast().allSatisfy { $0 != 0 })
        XCTAssertLessThan(Double(WigglingGift.steps.count) * WigglingGift.step, WigglingGift.every / 2)
        let cycle = 300.0 * WigglingGift.every
        let at = { (t: Double) in WigglingGift.angle(at: Date(timeIntervalSinceReferenceDate: cycle + t)) }
        XCTAssertEqual(at(0), 14)
        XCTAssertEqual(at(0.1), -12)
        XCTAssertEqual(at(0.25), 9)
        XCTAssertEqual(at(0.5), 0)
        XCTAssertEqual(at(1.5), 0)
    }

    /// The wiggle's clock ticks only at its steps: six a shake, none between, so a popover
    /// left closed for hours queues nothing.
    func testTheWiggleTicksOnlyAtItsSteps() {
        let start = Date(timeIntervalSinceReferenceDate: 300.0 * WigglingGift.every + 1)
        let dates = Array(WiggleSchedule().entries(from: start, mode: .normal).prefix(12))
        let offsets = dates.map { ($0.timeIntervalSinceReferenceDate - 300.0 * WigglingGift.every) }
        XCTAssertEqual(offsets.count, 12)
        // The first is the current cycle's start, in the past: TimelineView takes the latest
        // one due. Then each step, and the next cycle.
        XCTAssertEqual(offsets[0], 0, accuracy: 0.001)
        XCTAssertEqual(offsets[5], 0.5, accuracy: 0.001)
        XCTAssertEqual(offsets[6], WigglingGift.every, accuracy: 0.001)
        XCTAssertEqual(zip(dates, dates.dropFirst()).allSatisfy { $0 < $1 }, true)
    }
}
