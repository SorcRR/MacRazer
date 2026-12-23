// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The kind of connection a device key was seen on. The registry's `RazerConnection`, made
/// storable.
enum MouseLinkConnection: String, Codable, CaseIterable, Comparable {
    case wired, dongle, bluetooth

    init(_ connection: RazerConnection) {
        switch connection {
        case .wired: self = .wired
        case .wirelessDongle: self = .dongle
        case .bluetooth: self = .bluetooth
        }
    }

    static func < (a: Self, b: Self) -> Bool {
        allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)!
    }
}

/// Which device keys are one physical mouse, as the user said, and what MacRazer saw of each
/// key. Stays on this Mac (`MouseLinkStore`).
///
/// A mouse's settings live under its device key (`DeviceIdentity`). On another connection the
/// same mouse can get another key: when its serial doesn't read there, the key is the product
/// id, which differs per connection. Two units of one model are a real case too, so nothing
/// here guesses. The user is asked once (`MouseLinkResolver`) and the answer is kept here.
///
/// A link never copies settings. Every key of a linked mouse resolves to its primary key
/// (`resolve`), where `MouseController.identify` picks the key, so everything that reads per
/// device data (mappings, profiles, DPI, lighting, battery and charge history, the last battery
/// snapshot) reads the primary's. The other keys' own data stays where it was, untouched, and
/// is theirs again after an unlink.
struct MouseLinkData: Codable, Equatable {
    struct SeenConnection: Codable, Equatable {
        var connection: MouseLinkConnection
        var productID: Int
        var lastSeen: Date
    }

    /// One device key and where it was seen.
    struct SeenKey: Codable, Equatable {
        /// `RazerDevices.model(pid:)`: the same on every connection of one model.
        var model: String
        var connections: [SeenConnection]

        var connectionTypes: Set<MouseLinkConnection> { Set(connections.map(\.connection)) }
        var lastSeen: Date { connections.map(\.lastSeen).max() ?? .distantPast }
    }

    /// Keys the user said are one mouse.
    struct MouseLink: Codable, Equatable, Identifiable {
        var id: UUID
        var keys: [String]
        /// The key whose settings every key of this mouse uses.
        var primary: String
        var linkedAt: Date
    }

    /// "A different mouse": `asked` is the key the question was about, `other` the key of the
    /// mouse it was asked against (its primary at the time).
    struct DifferentAnswer: Codable, Equatable {
        var asked: String
        var other: String
        var answeredAt: Date

        func joins(_ a: String, _ b: String) -> Bool {
            (asked == a && other == b) || (asked == b && other == a)
        }
    }

    var seen: [String: SeenKey] = [:]
    var links: [MouseLink] = []
    var different: [DifferentAnswer] = []

    // MARK: Reading

    /// The link `key` is in, if any.
    func link(containing key: String) -> MouseLink? {
        links.first { $0.keys.contains(key) }
    }

    /// The key whose settings `key` uses: its linked mouse's primary, or itself.
    func resolve(_ key: String) -> String {
        link(containing: key)?.primary ?? key
    }

    /// Every key of the mouse `key` belongs to, itself included.
    func keys(ofMouseWith key: String) -> [String] {
        link(containing: key)?.keys ?? [key]
    }

    /// The connection types a mouse was seen on, over all its keys.
    func connectionTypes(ofMouseWith key: String) -> Set<MouseLinkConnection> {
        keys(ofMouseWith: key).reduce(into: Set()) { $0.formUnion(seen[$1]?.connectionTypes ?? []) }
    }

    /// Whether the user said the mice of `a` and `b` are different, for any of their keys.
    func saidDifferent(_ a: String, _ b: String) -> Bool {
        let left = keys(ofMouseWith: a), right = keys(ofMouseWith: b)
        return different.contains { answer in
            left.contains { l in right.contains { r in answer.joins(l, r) } }
        }
    }

    // MARK: Changing

    /// Notes that `key` connected on `connection`. Returns false when nothing changed enough to
    /// be worth a write: the same connection seen within the last hour.
    @discardableResult
    mutating func recordSeen(_ key: String, model: String, connection: MouseLinkConnection, productID: Int,
                             at now: Date) -> Bool {
        // The first model a key was seen as stays its name.
        var entry = seen[key] ?? SeenKey(model: model, connections: [])
        if let i = entry.connections.firstIndex(where: { $0.connection == connection }) {
            let old = entry.connections[i]
            guard old.productID != productID || now.timeIntervalSince(old.lastSeen) >= 3600 else {
                return false
            }
            entry.connections[i] = SeenConnection(connection: connection, productID: productID, lastSeen: now)
        } else {
            entry.connections.append(SeenConnection(connection: connection, productID: productID, lastSeen: now))
            entry.connections.sort { $0.connection < $1.connection }
        }
        seen[key] = entry
        return true
    }

    /// Makes `asked` part of the mouse `other` belongs to. `primary` is the key whose settings
    /// the mouse uses from now on: `other`'s mouse's primary, or `asked` to keep its own.
    mutating func link(_ asked: String, with other: String, primary: String, at now: Date) {
        guard asked != other else { return }
        // A key belongs to one mouse: a fresh answer replaces an older link.
        removeFromLinks(asked)
        different.removeAll { $0.joins(asked, other) }
        if let i = links.firstIndex(where: { $0.keys.contains(other) }) {
            links[i].keys.append(asked)
            links[i].primary = primary
            links[i].linkedAt = now
        } else {
            links.append(MouseLink(id: UUID(), keys: [other, asked], primary: primary, linkedAt: now))
        }
    }

    /// Saves "a different mouse" for `asked` against `other`'s mouse.
    mutating func markDifferent(_ asked: String, from other: String, at now: Date) {
        let target = resolve(other)
        guard !different.contains(where: { $0.joins(asked, target) }) else { return }
        different.append(DifferentAnswer(asked: asked, other: target, answeredAt: now))
    }

    /// Splits a linked mouse back into its keys. Each uses its own settings again.
    mutating func unlink(_ id: UUID) {
        links.removeAll { $0.id == id }
    }

    /// Drops a saved "different mouse" answer, so the question can come back.
    mutating func forgetAnswer(_ asked: String, _ other: String) {
        different.removeAll { $0.joins(asked, other) }
    }

    /// A key that turned out to be a placeholder (the product id, before the serial read) is
    /// now `new`. Moves what is known about it to the new key, as
    /// `MouseController.migratePerDeviceData` moves its settings. When `new` already belongs to
    /// a linked mouse, that link wins and `old` just leaves its own, unless `old` is that same
    /// link's primary.
    mutating func rekey(_ old: String, to new: String) {
        guard old != new else { return }
        if let entry = seen.removeValue(forKey: old) {
            var merged = seen[new] ?? SeenKey(model: entry.model, connections: [])
            for c in entry.connections {
                if let i = merged.connections.firstIndex(where: { $0.connection == c.connection }) {
                    if c.lastSeen > merged.connections[i].lastSeen { merged.connections[i] = c }
                } else {
                    merged.connections.append(c)
                }
            }
            merged.connections.sort { $0.connection < $1.connection }
            seen[new] = merged
        }
        if let target = link(containing: new) {
            // The primary of the very link the serial is in keeps its place: its settings are
            // the set the user chose for this mouse, and they stay under its key.
            if !(target.keys.contains(old) && target.primary == old) { removeFromLinks(old) }
        } else if let i = links.firstIndex(where: { $0.keys.contains(old) }) {
            links[i].keys = links[i].keys.map { $0 == old ? new : $0 }
            if links[i].primary == old { links[i].primary = new }
        }
        different = different.compactMap { answer in
            var a = answer
            if a.asked == old { a.asked = new }
            if a.other == old { a.other = new }
            return a.asked == a.other ? nil : a
        }
    }

    /// A key upgrade in `MouseController.identify`: `old` (a product id key) became `new` (a
    /// serial) on one open link. `isUpgrade` is `SnapshotDeviceTransition`'s same unit upgrade,
    /// `settled` whether this session took `old` as the mouse's own.
    /// - `rekeys`: the links and answers move with it (`rekey`). For a linked `old`, only when
    ///   `new` is a key of that very link (the serial the link already knew). For one in no
    ///   link, when settled.
    /// - `dropsOld`: `old` is in a link and the serial isn't one that link knew, settled or
    ///   not (a mouse with no serial settles its key, and another unit can join its dongle). A product id key is shared by every unit of the model on that connection, so the
    ///   serial may be another unit's. It must not take the link over: `old` leaves the link
    ///   (`unlinkKey`), its settings stay where they are, and the question can come again.
    /// - `movesData`: its settings may move to the serial (the caller moves them only when they
    ///   are the live set). Never into a serial that is in a link already: that link wins. Never
    ///   out of a key that was dropped from its link.
    func keyUpgrade(from old: String?, to new: String, isUpgrade: Bool,
                    settled: Bool) -> (rekeys: Bool, dropsOld: Bool, movesData: Bool) {
        guard isUpgrade, let old, old != new else { return (false, false, false) }
        let oldLink = link(containing: old)
        let known = oldLink?.keys.contains(new) == true
        let rekeys = oldLink == nil ? settled : known
        let dropsOld = oldLink != nil && !rekeys
        return (rekeys, dropsOld, link(containing: new) == nil && !dropsOld)
    }

    /// Takes `key` out of the link it is in, as `keyUpgrade`'s `dropsOld` asks. Its settings
    /// stay under it. A link left with one key, or without its primary, ends.
    mutating func unlinkKey(_ key: String) {
        removeFromLinks(key)
    }

    /// Takes `key` out of any link. A link left with one key is no link. A link whose primary
    /// leaves ends too, as an unlink does: each other key goes back to its own settings rather
    /// than quietly switch to another key's set the user didn't pick.
    private mutating func removeFromLinks(_ key: String) {
        for i in links.indices.reversed() where links[i].keys.contains(key) {
            links[i].keys.removeAll { $0 == key }
            if links[i].keys.count < 2 || links[i].primary == key { links.remove(at: i) }
        }
    }

    // MARK: Settings rows

    /// One mouse for the Settings page: a linked mouse, or a key on its own.
    struct Mouse: Identifiable, Equatable {
        enum Kind: Equatable {
            case single
            /// One key seen on more than one connection: the serial read the same on each.
            case matchedBySerial
            case linked(UUID)
        }
        /// The primary key. Never shown.
        let id: String
        let model: String
        let kind: Kind
        let keys: [String]
        /// One entry per connection type, the latest of its keys.
        let connections: [SeenConnection]
        var lastSeen: Date { connections.map(\.lastSeen).max() ?? .distantPast }
        var connectionTypes: Set<MouseLinkConnection> { Set(connections.map(\.connection)) }
    }

    /// The mice to list, the most recently seen first.
    var mice: [Mouse] {
        var rows: [Mouse] = []
        var listed = Set<String>()
        for link in links {
            let keys = link.keys.filter { seen[$0] != nil }
            guard let model = (seen[link.primary] ?? keys.first.flatMap { seen[$0] })?.model else { continue }
            listed.formUnion(link.keys)
            rows.append(Mouse(id: link.primary, model: model, kind: .linked(link.id), keys: link.keys,
                              connections: Self.latestPerConnection(keys.flatMap { seen[$0]?.connections ?? [] })))
        }
        for (key, entry) in seen where !listed.contains(key) {
            rows.append(Mouse(id: key, model: entry.model,
                              kind: entry.connectionTypes.count > 1 ? .matchedBySerial : .single,
                              keys: [key], connections: entry.connections))
        }
        return rows.sorted { ($0.lastSeen, $0.id) > ($1.lastSeen, $1.id) }
    }

    private static func latestPerConnection(_ all: [SeenConnection]) -> [SeenConnection] {
        var best: [MouseLinkConnection: SeenConnection] = [:]
        for c in all where (best[c.connection]?.lastSeen ?? .distantPast) <= c.lastSeen { best[c.connection] = c }
        return best.values.sorted { $0.connection < $1.connection }
    }

    /// The mice `mouse` could be linked to by hand: the same model, no connection in common,
    /// not linked to it already.
    func linkTargets(for mouse: Mouse) -> [Mouse] {
        mice.filter { other in
            other.id != mouse.id && other.model == mouse.model
                && other.connectionTypes.isDisjoint(with: mouse.connectionTypes)
                && !other.keys.contains(where: mouse.keys.contains)
        }
    }

    /// Saved "different mouse" answers whose asked key belongs to `mouse`, with the mouse each
    /// was against, for the Settings row.
    func answers(for mouse: Mouse) -> [(answer: DifferentAnswer, against: Mouse?)] {
        let all = mice
        return different.filter { mouse.keys.contains($0.asked) }.map { answer in
            (answer, all.first { $0.keys.contains(answer.other) })
        }
    }
}

/// Whether to ask "Is this the same mouse?" when a key connects. Pure, so every rule has a test.
enum MouseLinkResolver {
    /// A mouse the connected key could be.
    struct Candidate: Equatable {
        /// The candidate mouse's primary key.
        let key: String
        /// Its connection types and when each was last seen.
        let connections: [MouseLinkData.SeenConnection]
    }

    enum Decision: Equatable {
        case nothing
        case ask([Candidate])
    }

    /// `key` just connected on `connection`, as a `model`. `hasSettings` says whether a key
    /// holds settings the user changed. Asks only when every one of these holds:
    /// - `key` is not part of a linked mouse, and wasn't asked about this launch.
    /// - Another mouse of the same model was seen, on connections this one was never seen on.
    ///   A mouse has one key per connection, so a shared connection means another unit.
    /// - That mouse has settings to carry over. With nothing to carry, there is nothing to ask.
    /// - No answer is saved for the pair, either way.
    static func decide(key: String, connection: MouseLinkConnection, model: String?, data: MouseLinkData,
                       hasSettings: (String) -> Bool, askedThisLaunch: Set<String>) -> Decision {
        guard let model, data.link(containing: key) == nil, !askedThisLaunch.contains(key) else { return .nothing }
        let mine = data.connectionTypes(ofMouseWith: key).union([connection])
        let candidates = data.mice.filter { mouse in
            mouse.model == model && !mouse.keys.contains(key)
                && mouse.connectionTypes.isDisjoint(with: mine)
                && hasSettings(mouse.id)
                && !data.saidDifferent(key, mouse.id)
        }
        guard !candidates.isEmpty else { return .nothing }
        return .ask(candidates.map { Candidate(key: $0.id, connections: $0.connections) })
    }
}

/// `MouseLinkData` in UserDefaults. Device keys can be serial numbers, so this never leaves the
/// Mac: it is not in device reports, usage stats, crash reports, issue reports or any log
/// (`MouseLinkPrivacyTests`).
struct MouseLinkStore {
    static let defaultsKey = "mouseLinks"
    /// Written from the device queue (a key seen) and the main thread (an answer, Settings).
    private static let lock = NSLock()

    var defaults: UserDefaults = .standard

    func load() -> MouseLinkData {
        Self.lock.withLock { read() }
    }

    /// Reads, changes and saves in one step. Saves only when `body` changed something.
    @discardableResult
    func update<T>(_ body: (inout MouseLinkData) -> T) -> T {
        Self.lock.withLock {
            var data = read()
            let before = data
            let result = body(&data)
            if data != before, let encoded = try? JSONEncoder().encode(data) {
                defaults.set(encoded, forKey: Self.defaultsKey)
            }
            return result
        }
    }

    private func read() -> MouseLinkData {
        defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode(MouseLinkData.self, from: $0) }
            ?? MouseLinkData()
    }

    /// Whether `key` holds settings the user changed: button mappings, profiles, a custom DPI,
    /// the DPI button's action, or lighting. History MacRazer records on its own doesn't count.
    static func hasUserSettings(_ key: String, defaults: UserDefaults = .standard) -> Bool {
        func nonEmpty(_ name: String) -> Bool {
            guard let data = defaults.data(forKey: name),
                  let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                return false
            }
            if let array = value as? [Any] { return !array.isEmpty }
            if let dict = value as? [String: Any] { return !dict.isEmpty }
            return true
        }
        return nonEmpty("buttonMappings-\(key)") || nonEmpty("profiles-\(key)")
            || defaults.object(forKey: "customDPI-\(key)") != nil
            || defaults.object(forKey: "dpiCycleSoftwareAction-\(key)") != nil
            || defaults.object(forKey: MouseLightingStore.prefix + key) != nil
    }
}

/// The key a mouse just connected with, before links, for `MouseLinkPrompter`.
struct MouseSighting: Equatable {
    /// `DeviceIdentity`'s key: a serial number or a product id. Never shown or sent.
    let key: String
    let productID: Int
    /// Nil for a product id the registry doesn't place on a connection.
    let connection: MouseLinkConnection?
    /// `RazerDevices.model(pid:)`.
    let model: String?
    /// The key is the mouse's own (`MouseController.settles`), so it can be asked about.
    let settled: Bool
}

extension MouseLinkData {
    /// Made-up mice for renders: a Naga V2 HyperSpeed linked across its dongle and Bluetooth,
    /// a Cobra HyperSpeed whose serial matched on both, a second Naga on its dongle that was
    /// said to be a different mouse, and a Basilisk on its cable. Keys are placeholders.
    static func preview(now: Date = Date()) -> MouseLinkData {
        let day: TimeInterval = 86_400
        let naga = "Razer Naga V2 HyperSpeed"
        var data = MouseLinkData()
        data.recordSeen("preview-naga-dongle", model: naga, connection: .dongle, productID: 0x00B4, at: now - 3 * day)
        data.recordSeen("preview-naga-bt", model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        data.recordSeen("preview-cobra", model: "Razer Cobra HyperSpeed", connection: .dongle, productID: 0x00DB,
                        at: now - day)
        data.recordSeen("preview-cobra", model: "Razer Cobra HyperSpeed", connection: .bluetooth, productID: 0x00DC,
                        at: now - 5 * day)
        data.recordSeen("preview-naga-2", model: naga, connection: .dongle, productID: 0x00B4, at: now - 12 * day)
        data.recordSeen("preview-basilisk", model: "Razer Basilisk V3", connection: .wired, productID: 0x0099,
                        at: now - 20 * day)
        data.link("preview-naga-bt", with: "preview-naga-dongle", primary: "preview-naga-dongle", at: now)
        data.markDifferent("preview-naga-2", from: "preview-naga-dongle", at: now - 2 * day)
        return data
    }
}
