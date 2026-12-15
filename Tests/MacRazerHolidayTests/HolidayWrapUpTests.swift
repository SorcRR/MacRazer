// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazerHoliday

@MainActor
final class HolidayWrapUpTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var clock = Date()
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    override func setUp() async throws {
        suite = "HolidayWrapUpTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        at(2026, 12, 20)
    }

    /// No plist left behind in ~/Library/Preferences for every test run.
    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func at(_ y: Int, _ m: Int, _ d: Int) {
        clock = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private struct Parts {
        let holiday: Holiday
        let game: HolidayGame
        let board: HolidayLeaderboard
        let wrapUp: HolidayWrapUp
    }

    /// A player who joined in December, caught a few, and comes back on `day` in January.
    private func make(source: HolidayBoardSource? = HolidayMockBoard(players: 128), join: Bool = true,
                      catches: [HolidayCharacter: Int] = [.santa: 10, .elf: 2], day: Int = 10) async -> Parts {
        let h = Holiday(defaults: defaults, calendar: calendar, now: { [unowned self] in clock },
                        watchSystem: false, stillness: { false })
        let game = HolidayGame(holiday: h)
        let board = HolidayLeaderboard(holiday: h, game: game, presents: HolidayPresents(holiday: h), source: source)
        game.adopt(catches)
        if join { _ = await board.join(as: "Frosty Gingerbread") }
        at(2027, 1, day)
        h.refresh()
        let wrapUp = HolidayWrapUp(holiday: h, game: game, leaderboard: board)
        wrapUp.configure(base: URL(string: "https://reports.example/")!, appVersion: "0.12.0",
                         contactEmail: "contact@example.com", tip: URL(string: "https://tip.example")!,
                         send: { _ in throw URLError(.notConnectedToInternet) })
        return Parts(holiday: h, game: game, board: board, wrapUp: wrapUp)
    }

    private func json(_ w: HolidayWrapUp) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(w.body())) as? [String: Any])
    }

    // MARK: When

    func testDueOnlyInItsJanuaryDays() {
        func due(_ m: Int, _ d: Int, joined: Bool = true, score: Int = 5, done: Bool = false, allowed: Bool = true,
                 configured: Bool = true) -> Bool {
            let date = calendar.date(from: DateComponents(year: 2027, month: m, day: d, hour: 12))!
            return HolidayWrapUp.isDue(date: date, calendar: calendar, joined: joined, score: score, done: done,
                                       allowed: allowed, configured: configured)
        }
        XCTAssertFalse(due(1, 6), "The last day of the season")
        XCTAssertTrue(due(1, 7))
        XCTAssertTrue(due(1, 24))
        XCTAssertFalse(due(1, 25), "The Worker has deleted the board")
        XCTAssertFalse(due(12, 10))
        XCTAssertFalse(due(2, 10))
        XCTAssertFalse(due(1, 10, joined: false))
        XCTAssertFalse(due(1, 10, score: 0), "Joined but never caught anything")
        XCTAssertFalse(due(1, 10, done: true))
        XCTAssertFalse(due(1, 10, allowed: false), "The holiday switched off for everyone")
        XCTAssertFalse(due(1, 10, configured: false), "A build without the Worker")
    }

    func testClosedWithoutSendingAsksOnceMoreOnALaterDay() async {
        let p = await make()
        XCTAssertTrue(p.wrapUp.isDue)
        p.wrapUp.finish()
        XCTAssertFalse(p.wrapUp.isDue, "Not again the same day")
        XCTAssertFalse(relaunched(p).isDue, "Remembered across launches")

        at(2027, 1, 11)
        let nextDay = relaunched(p)
        XCTAssertTrue(nextDay.isDue, "Once more the next day")
        XCTAssertFalse(p.holiday.pendingChanges.contains(.wrapUpDismissed), "Not counted after the first close")
        nextDay.finish()
        at(2027, 1, 14)
        XCTAssertFalse(relaunched(p).isDue, "Twice is enough")
        XCTAssertEqual(p.holiday.pendingChanges.filter { $0 == .wrapUpDismissed }.count, 1, "Counted for the report")
        relaunched(p).finish()
        XCTAssertEqual(p.holiday.pendingChanges.filter { $0 == .wrapUpDismissed }.count, 1, "Counted once")
    }

    func testFeedbackLinkShowsForItsDaysUntilSent() async {
        let p = await make()
        let w = p.wrapUp
        XCTAssertFalse(w.showsFeedbackLink(days: 3), "Not before the window showed")
        w.shown()
        w.finish()
        XCTAssertTrue(w.showsFeedbackLink(days: 3))
        at(2027, 1, 12)
        XCTAssertTrue(w.showsFeedbackLink(days: 3), "The third day")
        at(2027, 1, 13)
        XCTAssertFalse(w.showsFeedbackLink(days: 3), "Gone from the popover")
        XCTAssertTrue(w.showsFeedbackLink(days: 7), "Still in Settings")
        at(2027, 1, 17)
        XCTAssertFalse(w.showsFeedbackLink(days: 7), "Gone after a week")

        at(2027, 1, 11)
        w.handedToMail = true
        w.finish()
        XCTAssertFalse(w.showsFeedbackLink(days: 7), "Gone once sent")
    }

    func testOpeningFromTheLinkSkipsThePodium() async {
        let p = await make()
        var opened = false
        p.wrapUp.onOpen = { opened = true }
        p.wrapUp.openFromLink()
        XCTAssertTrue(opened)
        await p.wrapUp.begin()
        XCTAssertEqual(p.wrapUp.step, .feedback)
    }

    func testSentOrHandedToMailIsDoneAtOnce() async {
        let p = await make()
        p.wrapUp.handedToMail = true
        p.wrapUp.finish()
        at(2027, 1, 11)
        XCTAssertFalse(relaunched(p).isDue)
    }

    private func relaunched(_ p: Parts) -> HolidayWrapUp {
        let w = HolidayWrapUp(holiday: p.holiday, game: p.game, leaderboard: p.board)
        w.configure(base: URL(string: "https://reports.example/")!, appVersion: "", contactEmail: "",
                    tip: URL(string: "https://tip.example")!, send: { _ in throw URLError(.badURL) })
        return w
    }

    func testNotDueWithoutJoiningOrAWorker() async {
        let notJoined = await make(join: false)
        XCTAssertFalse(notJoined.wrapUp.isDue)
        let noSource = await make(source: nil)
        XCTAssertFalse(noSource.wrapUp.isDue)
    }

    // MARK: Final place

    func testPodiumPlacesTiesTogether() {
        func player(_ id: String, _ score: Int) -> HolidayPlayer {
            HolidayPlayer(id: id, name: id, score: score, counts: [:], gifts: [], isYou: id == "you")
        }
        let board = HolidayBoard(playerCount: 50, top: [player("a", 90), player("you", 90), player("c", 40), player("d", 10)],
                                 you: nil, yourRank: 1)
        let podium = HolidayFinal.podium(of: board)
        XCTAssertEqual(podium.map(\.place), [1, 1, 3])
        XCTAssertEqual(podium.map(\.player.id), ["you", "a", "c"], "Among equal scores, you first")

        let crowded = HolidayBoard(playerCount: 50, top: [player("a", 90), player("b", 80), player("c", 30), player("d", 30),
                                                          player("you", 30)], you: nil, yourRank: 3)
        XCTAssertEqual(HolidayFinal.podium(of: crowded).map(\.player.id), ["a", "b", "you"], "A tie for third keeps you on it")
    }

    func testBeginFindsTheFinalPlace() async {
        let p = await make()
        await p.wrapUp.begin()
        let final = p.wrapUp.final
        XCTAssertNotNil(final?.place)
        XCTAssertEqual(p.wrapUp.step, final?.isPodium == true ? .podium : .feedback)
        XCTAssertEqual(final?.you.name, "Frosty Gingerbread")
    }

    func testUnreachableBoardGoesStraightToTheForm() async {
        let p = await make(source: FailingBoard())
        await p.wrapUp.begin()
        XCTAssertEqual(p.wrapUp.step, .feedback)
        XCTAssertNil(p.wrapUp.final?.place)
        XCTAssertEqual(p.wrapUp.final?.you.score, p.game.score, "This Mac's score")
    }

    // MARK: Feedback

    func testNeedsAReactionOrAnAnswer() async {
        let w = await make().wrapUp
        XCTAssertFalse(w.canSend)
        w.enjoyed = "   \n "
        XCTAssertFalse(w.canSend, "Blank doesn't count")
        w.enjoyed = "Rudolph"
        XCTAssertTrue(w.canSend)
        w.enjoyed = ""
        w.reaction = .loved
        XCTAssertTrue(w.canSend)
    }

    func testAReplyAddressMustLookLikeOne() async {
        let w = await make().wrapUp
        w.reaction = .fine
        for bad in ["me", "me@", "me@example", "@example.com", "me@.com", "me@example."] {
            w.replyEmail = bad
            XCTAssertNotNil(w.emailProblem, bad)
            XCTAssertFalse(w.canSend, bad)
        }
        w.replyEmail = " me@example.com "
        XCTAssertNil(w.emailProblem)
        XCTAssertTrue(w.canSend)
        w.replyEmail = ""
        XCTAssertNil(w.emailProblem, "Optional")
    }

    func testAnswersAreCapped() async {
        let w = await make().wrapUp
        w.change = String(repeating: "x", count: 1500)
        XCTAssertEqual(w.change.count, 1000)
        w.name = String(repeating: "n", count: 300)
        XCTAssertEqual(w.name.count, 256)
    }

    func testTextIsCleanedTheWayTheWorkerChecksIt() async throws {
        let w = await make().wrapUp
        // 1000 characters fit the box, but each emoji is two UTF-16 units to the Worker.
        w.enjoyed = String(repeating: "🎅", count: 1000)
        XCTAssertEqual(w.enjoyed.count, 1000)
        w.change = "Line one\r\nline\ttwo\u{7}\u{2028}"
        w.name = "Zs\nolt\t"
        var body = try json(w)
        let enjoyed = try XCTUnwrap(body["enjoyed"] as? String)
        XCTAssertEqual(enjoyed.utf16.count, 1000)
        XCTAssertEqual(enjoyed.count, 500, "Cut at a whole emoji")
        XCTAssertEqual(body["change"] as? String, "Line one\nline\ttwo", "Line breaks and tabs stay in answers")
        XCTAssertEqual(body["name"] as? String, "Zsolt", "Nothing but text in a one-line field")

        w.enjoyed = "\u{7}\u{FEFF} \u{1B}"
        w.change = ""
        XCTAssertFalse(w.canSend, "Nothing left once cleaned")
        body = try json(w)
        XCTAssertNil(body["enjoyed"])
    }

    func testBodyLeavesOutBlanksAndKeepsTheBoardOnlyWhenTicked() async throws {
        let p = await make()
        await p.wrapUp.begin()
        let w = p.wrapUp
        w.reaction = .notForMe
        w.next = "  A ghost  "
        w.name = " "
        var body = try json(w)
        XCTAssertEqual(body["schema"] as? Int, 1)
        XCTAssertEqual(body["season"] as? Int, 2026)
        XCTAssertEqual(body["appVersion"] as? String, "0.12.0")
        XCTAssertEqual(body["reaction"] as? String, "notForMe")
        XCTAssertEqual(body["next"] as? String, "A ghost")
        XCTAssertNil(body["enjoyed"])
        XCTAssertNil(body["name"])
        XCTAssertNil(body["replyEmail"])
        let board = try XCTUnwrap(body["board"] as? [String: Any])
        XCTAssertEqual(board["name"] as? String, "Frosty Gingerbread")
        XCTAssertEqual(board["place"] as? Int, w.final?.place)
        let counts = try XCTUnwrap(board["counts"] as? [String: Int])
        XCTAssertEqual(Set(counts.keys), ["santa", "reindeer", "elf", "krampus"])

        w.includeBoard = false
        body = try json(w)
        XCTAssertNil(body["board"])
    }

    func testNoBoardWithoutAPlace() async throws {
        let p = await make(source: FailingBoard())
        await p.wrapUp.begin()
        p.wrapUp.reaction = .loved
        XCTAssertNil(try json(p.wrapUp)["board"], "The Worker refuses a board with no place")
    }

    func testSendingEndsTheWindowOnSuccessOnly() async {
        let p = await make()
        await p.wrapUp.begin()
        let w = p.wrapUp
        w.reaction = .loved
        w.replyEmail = "me@example.com"
        var status = 503
        var sent: URLRequest?
        w.configure(base: URL(string: "https://reports.example/")!, appVersion: "0.12.0", contactEmail: "c@example.com",
                    tip: URL(string: "https://tip.example")!, send: { request in
                        sent = request
                        return (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
                    })
        await w.sendFeedback()
        XCTAssertEqual(w.sendState, .failed(busy: false))
        XCTAssertNotEqual(w.step, .sent)
        XCTAssertEqual(sent?.url?.absoluteString, "https://reports.example/v1/holiday-feedback")
        XCTAssertEqual(sent?.httpMethod, "POST")
        XCTAssertEqual(sent?.timeoutInterval, 30, "as long as a report, which the server also emails")

        status = 429
        await w.sendFeedback()
        XCTAssertEqual(w.sendState, .failed(busy: true))

        status = 204
        await w.sendFeedback()
        XCTAssertEqual(w.step, .sent)
        XCTAssertEqual(w.sentReplyEmail, "me@example.com")
        XCTAssertFalse(w.isDue, "Sent counts as done")
        at(2027, 1, 11)
        XCTAssertFalse(w.isDue, "Even on a later day")
    }

    func testClosingWhileSendingWaitsForTheAnswer() async {
        for status in [204, 503] {
            // A fresh player each time.
            defaults.removePersistentDomain(forName: suite)
            at(2026, 12, 20)
            let p = await make()
            await p.wrapUp.begin()
            let w = p.wrapUp
            w.finish() // The first close, yesterday's.
            at(2027, 1, 11)
            w.reaction = .loved
            var answer: CheckedContinuation<Int, Never>?
            w.configure(base: URL(string: "https://reports.example/")!, appVersion: "", contactEmail: "",
                        tip: URL(string: "https://tip.example")!, send: { request in
                            let code = await withCheckedContinuation { answer = $0 }
                            return (Data(), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
                        })
            let sending = Task { await w.sendFeedback() }
            while answer == nil { await Task.yield() }
            w.finish() // Closed while the note is on its way.
            XCTAssertFalse(p.holiday.pendingChanges.contains(.wrapUpDismissed), "Not yet: \(status)")
            answer?.resume(returning: status)
            await sending.value
            let dismissed = p.holiday.pendingChanges.contains(.wrapUpDismissed)
            XCTAssertEqual(dismissed, status != 204, "Counted only when the note didn't go: \(status)")
            XCTAssertFalse(relaunched(p).isDue, "Done either way: \(status)")
        }
    }

    func testClosingWhileLoadingTriesAgainNextTime() async {
        let slow = SlowBoard()
        let p = await make(source: slow)
        slow.slow = true
        let loading = Task { await p.wrapUp.begin() }
        await Task.yield()
        loading.cancel()
        await loading.value
        XCTAssertNil(p.wrapUp.final, "Not stored without a place")
        XCTAssertEqual(p.wrapUp.step, .loading, "begin() runs again on the next open")
    }

    func testMailFallbackCarriesTheAnswers() async throws {
        let w = await make().wrapUp
        w.reaction = .loved
        w.enjoyed = "The sleigh"
        let url = try XCTUnwrap(w.mailURL)
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "mailto")
        XCTAssertEqual(parts.path, "contact@example.com")
        let body = try XCTUnwrap(parts.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertTrue(body.contains("Loved it"))
        XCTAssertTrue(body.contains("The sleigh"))
    }
}

/// Joins like the mock, then can't be reached for the final board.
@MainActor
private final class FailingBoard: HolidayBoardSource {
    private let mock = HolidayMockBoard(players: 10)
    func join(name: String) async throws -> HolidayJoinReply { try await mock.join(name: name) }
    func score(_ counts: [HolidayCharacter: Int]) async throws -> Int { try await mock.score(counts) }
    func leave() async throws {}
    func board(you: HolidayPlayer?) async throws -> HolidayBoard { throw URLError(.notConnectedToInternet) }
    func presents(opened: Set<Int>) async throws -> HolidayPresentsReply { try await mock.presents(opened: opened) }
}

/// Joins like the mock, then takes its time over the final board, until cancelled.
@MainActor
private final class SlowBoard: HolidayBoardSource {
    private let mock = HolidayMockBoard(players: 10)
    /// Off while joining, which reads the board too.
    var slow = false
    func join(name: String) async throws -> HolidayJoinReply { try await mock.join(name: name) }
    func score(_ counts: [HolidayCharacter: Int]) async throws -> Int { try await mock.score(counts) }
    func leave() async throws {}
    func board(you: HolidayPlayer?) async throws -> HolidayBoard {
        if slow { try await Task.sleep(nanoseconds: 30_000_000_000) }
        return try await mock.board(you: you)
    }
    func presents(opened: Set<Int>) async throws -> HolidayPresentsReply { try await mock.presents(opened: opened) }
}
