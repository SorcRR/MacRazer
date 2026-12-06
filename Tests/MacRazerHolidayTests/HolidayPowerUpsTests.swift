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
        powerUps.use(0)
        clock.addTimeInterval(30)
        powerUps.use(1)
        let left = try XCTUnwrap(powerUps.running(at: clock).first { $0.kind == .slowMo }?.left)
        XCTAssertEqual(left, 2 * HolidayPowerUps.duration - 30, accuracy: 0.01)
    }

    func testUsedPresentsLeaveTheListToUse() throws {
        let parts = make()
        for box in 0..<HolidayPresents.count { parts.presents.open(box) }
        XCTAssertEqual(parts.powerUps.unused.map(\.box), [0, 1, 2])
        parts.powerUps.use(1)
        XCTAssertEqual(parts.powerUps.unused.map(\.box), [0, 2])
    }
}
