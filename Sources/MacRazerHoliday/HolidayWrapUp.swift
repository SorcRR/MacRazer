// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Foundation

/// How the player's season ended, for the wrap-up window.
public struct HolidayFinal: Equatable, Sendable {
    /// Your row: the name you played under, and the score and catches the Worker stored (this
    /// Mac's when the board couldn't be reached).
    public var you: HolidayPlayer
    /// Your place on the frozen board. Nil when the board couldn't be reached.
    public var place: Int?
    public var playerCount: Int?
    /// The top three with their places, best first, when you're one of them. Ties share a place.
    public var podium: [(place: Int, player: HolidayPlayer)]

    public var isPodium: Bool { (place ?? .max) <= 3 }

    public static func == (a: HolidayFinal, b: HolidayFinal) -> Bool {
        a.you == b.you && a.place == b.place && a.playerCount == b.playerCount
            && a.podium.map(\.place) == b.podium.map(\.place) && a.podium.map(\.player) == b.podium.map(\.player)
    }

    /// The top three of `board`, each placed the way the board places them: one more than the
    /// players ahead.
    /// You're always one of the three when your place makes the podium: among equal scores
    /// your row comes first.
    static func podium(of board: HolidayBoard) -> [(place: Int, player: HolidayPlayer)] {
        let top = board.top.sorted { $0.score != $1.score ? $0.score > $1.score : ($0.isYou && !$1.isYou) }
        return top.prefix(3).map { player in (place: 1 + top.filter { $0.score > player.score }.count, player: player) }
    }
}

public enum HolidayReaction: String, CaseIterable, Sendable {
    case loved, fine, notForMe

    public var label: String {
        switch self {
        case .loved: "Loved it"
        case .fine: "It was fine"
        case .notForMe: "Not for me"
        }
    }

    public var symbol: String {
        switch self {
        case .loved: "heart.fill"
        case .fine: "hand.thumbsup"
        case .notForMe: "hand.thumbsdown"
        }
    }
}

/// The end of the season: a thank-you to everyone who joined the Santa leaderboard, with their
/// final place (a podium for the top three) and a short feedback form. Shown once, from Jan 7
/// to Jan 24: the Worker deletes the season's board on Jan 25, and with it the final place.
/// Nothing is sent but the feedback, and only when Send is pressed.
@MainActor
public final class HolidayWrapUp: ObservableObject {
    public static let shared = HolidayWrapUp(holiday: .shared, game: .shared, leaderboard: .shared)

    public enum Step: Equatable, Sendable { case loading, podium, feedback, sent }
    public enum SendState: Equatable, Sendable { case idle, sending, failed(busy: Bool), sent }

    /// January, from the day after the season to the day before the Worker deletes the board.
    static let days = 7...24
    static let maxAnswer = 1000
    static let maxName = 256
    static let maxEmail = 254

    @Published public private(set) var step: Step = .loading
    @Published public private(set) var final: HolidayFinal?
    @Published public var reaction: HolidayReaction?
    @Published public var enjoyed = "" { didSet { if enjoyed.count > Self.maxAnswer { enjoyed = String(enjoyed.prefix(Self.maxAnswer)) } } }
    @Published public var change = "" { didSet { if change.count > Self.maxAnswer { change = String(change.prefix(Self.maxAnswer)) } } }
    @Published public var next = "" { didSet { if next.count > Self.maxAnswer { next = String(next.prefix(Self.maxAnswer)) } } }
    @Published public var name = "" { didSet { if name.count > Self.maxName { name = String(name.prefix(Self.maxName)) } } }
    @Published public var replyEmail = "" { didSet { if replyEmail.count > Self.maxEmail { replyEmail = String(replyEmail.prefix(Self.maxEmail)) } } }
    @Published public var includeBoard = true
    @Published public private(set) var sendState: SendState = .idle
    /// The reply address that went with the feedback, for the thank-you.
    @Published public private(set) var sentReplyEmail: String?

    public typealias Send = (URLRequest) async throws -> (Data, URLResponse)

    private let holiday: Holiday
    private let game: HolidayGame
    private let leaderboard: HolidayLeaderboard
    private var base: URL?
    private var send: Send?
    private(set) var appVersion = ""
    public private(set) var contactEmail = "contact@macrazer.com"
    public private(set) var tipURL: URL?

    init(holiday: Holiday, game: HolidayGame, leaderboard: HolidayLeaderboard) {
        self.holiday = holiday
        self.game = game
        self.leaderboard = leaderboard
    }

    /// The app hands over the Worker, its version and its links at launch. Without a Worker
    /// the window never shows: there'd be no place to show and nowhere to send.
    public func configure(base: URL?, appVersion: String, contactEmail: String, tip: URL, send: @escaping Send) {
        self.base = base
        self.send = send
        self.appVersion = appVersion
        self.contactEmail = contactEmail
        tipURL = tip
    }

    // MARK: When

    /// Whether the window should open now: in its January days, for a player who joined and
    /// caught something, once, unless the holiday was switched off for everyone.
    public var isDue: Bool {
        #if DEBUG
        if Self.debugPlace != nil { return stored(Bool.self, "wrapUp.done") != true }
        #endif
        return Self.isDue(date: holiday.now(), calendar: holiday.calendar, joined: leaderboard.joined,
                          score: game.score, done: stored(Bool.self, "wrapUp.done") == true,
                          allowed: holiday.remoteAllowed, configured: base != nil && leaderboard.hasSource)
    }

    static func isDue(date: Date, calendar: Calendar, joined: Bool, score: Int, done: Bool, allowed: Bool,
                      configured: Bool) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        guard parts.month == 1, let day = parts.day, days.contains(day) else { return false }
        return joined && score > 0 && !done && allowed && configured
    }

    /// Shown, closed: never again this season, whatever was pressed.
    public func finish() {
        setStored(true, "wrapUp.done")
    }

    // MARK: Steps

    /// Finds the final place, then shows the podium (top three) or goes straight to the form.
    public func begin() async {
        guard step == .loading, final == nil else { return }
        let found = await findFinal()
        final = found
        step = found.isPodium ? .podium : .feedback
    }

    public func continueToFeedback() { step = .feedback }

    private func findFinal() async -> HolidayFinal {
        #if DEBUG
        if let raw = Self.debugPlace { return Self.debugFinal(raw: raw, name: leaderboard.name, counts: game.counts) }
        #endif
        let local = HolidayPlayer(id: "you", name: leaderboard.name ?? "", score: game.score, counts: game.counts,
                                  gifts: [], isYou: true)
        guard let board = try? await leaderboard.finalBoard(), let rank = board.yourRank else {
            return HolidayFinal(you: local, place: nil, playerCount: nil, podium: [])
        }
        let you = board.you ?? local
        return HolidayFinal(you: you, place: rank, playerCount: max(board.playerCount, rank),
                            podium: rank <= 3 ? HolidayFinal.podium(of: board) : [])
    }

    // MARK: Feedback

    /// A reaction or one answer at least, and a reply address that looks like one if typed.
    public var canSend: Bool {
        sendState != .sending && emailProblem == nil
            && (reaction != nil || ![enjoyed, change, next].allSatisfy(Self.isBlank))
    }

    public var emailProblem: String? {
        let email = replyEmail.trimmingCharacters(in: .whitespaces)
        guard !email.isEmpty, email.range(of: Self.emailPattern, options: .regularExpression) == nil else { return nil }
        return "That email address doesn't look right."
    }

    /// The Worker's check (`EMAIL` in src/validate.ts), so what passes here passes there.
    static let emailPattern = #"^[^@\s]+@[^@\s.][^@\s]*\.[^@\s]*[^@\s.]$"#

    public func sendFeedback() async {
        guard canSend, let base, let send, let body = body() else { return }
        sendState = .sending
        var request = URLRequest(url: base.appendingPathComponent("v1/holiday-feedback"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = body
        do {
            let (_, response) = try await send(request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200..<300:
                sentReplyEmail = trimmed(replyEmail)
                sendState = .sent
                step = .sent
                finish()
            case 429: sendState = .failed(busy: true)
            default: sendState = .failed(busy: false)
            }
        } catch {
            sendState = .failed(busy: false)
        }
    }

    /// What goes to the Worker: `HolidayFeedback` in src/holiday-feedback.ts. Blank fields stay
    /// out, and the board only when ticked and known.
    func body() -> Data? {
        var json: [String: Any] = ["schema": 1, "season": holiday.storageYear ?? 0, "appVersion": appVersion]
        if let reaction { json["reaction"] = reaction.rawValue }
        for (key, value) in [("enjoyed", enjoyed), ("change", change), ("next", next)] {
            if let text = trimmed(value) { json[key] = text }
        }
        if let name = trimmed(name) { json["name"] = name }
        if let email = trimmed(replyEmail) { json["replyEmail"] = email }
        if includeBoard, let final, let place = final.place, let count = final.playerCount {
            let c = final.you.counts
            json["board"] = [
                "name": final.you.name, "place": place, "playerCount": count, "score": final.you.score,
                "counts": ["santa": c[.santa] ?? 0, "reindeer": c[.reindeer] ?? 0, "elf": c[.elf] ?? 0, "krampus": c[.krampus] ?? 0],
            ] as [String: Any]
        }
        return try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
    }

    /// The same words in an email, for when the Worker can't be reached.
    public var mailURL: URL? {
        var lines: [String] = []
        if let reaction { lines.append("Catch Santa: \(reaction.label)") }
        for (title, value) in [("What I enjoyed", enjoyed), ("What should change", change), ("Next holiday", next)] {
            if let text = trimmed(value) { lines += ["\(title):", text, ""] }
        }
        if includeBoard, let final, let place = final.place {
            lines.append("Board: \(final.you.name), #\(place), score \(final.you.score)")
        }
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = contactEmail
        parts.queryItems = [URLQueryItem(name: "subject", value: "Holiday feedback"),
                            URLQueryItem(name: "body", value: lines.joined(separator: "\n"))]
        return parts.url
    }

    // MARK: Helpers

    private static func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func trimmed(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private func stored<T>(_ type: T.Type, _ key: String) -> T? { holiday.stored(type, key) }
    private func setStored(_ value: Any, _ key: String) { holiday.setStored(value, key) }

    // MARK: Previews

    /// For still renders: a step with its final place filled in at once, no Worker.
    public func preview(_ step: Step, place: String, sendFailed: Bool = false) {
        #if DEBUG
        final = Self.debugFinal(raw: place, name: leaderboard.name, counts: game.counts)
        #endif
        self.step = step
        if sendFailed { sendState = .failed(busy: false) }
        if step == .sent { sentReplyEmail = "you@example.com" }
    }

    // MARK: Debug

    #if DEBUG
    /// `MACRAZER_HOLIDAY_WRAPUP=1` (2, 3, 27 or `unknown`) opens the window at launch as that
    /// place, with made-up neighbours, and no Worker. Debug builds only.
    static var debugPlace: String? { ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_WRAPUP"] }

    static func debugFinal(raw: String, name: String?, counts: [HolidayCharacter: Int]) -> HolidayFinal {
        let mine: [HolidayCharacter: Int] = counts.isEmpty ? [.santa: 690, .reindeer: 139, .elf: 150, .krampus: 18] : counts
        let you = HolidayPlayer(id: "you", name: name ?? "Frosty Gingerbread", score: HolidayLeaderboard.points(mine),
                                counts: mine, gifts: [], isYou: true)
        guard let place = Int(raw), place >= 1 else { return HolidayFinal(you: you, place: nil, playerCount: nil, podium: []) }
        let others = ["Jolly Snowball", "Merry Mitten", "Cosy Pinecone"]
        var podium: [(place: Int, player: HolidayPlayer)] = []
        if place <= 3 {
            var names = others.makeIterator()
            for p in 1...3 {
                let player = p == place ? you
                    : HolidayPlayer(id: "p\(p)", name: names.next() ?? "", score: you.score + (place - p) * 90,
                                    counts: [:], gifts: [], isYou: false)
                podium.append((place: p, player: player))
            }
        }
        return HolidayFinal(you: you, place: place, playerCount: 214, podium: podium)
    }
    #endif
}
