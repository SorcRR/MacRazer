// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import Combine
import SwiftUI

/// What a present does when it's used. Every gift is one of the three; the golden ones are all
/// three at once.
public enum HolidayPowerUp: String, CaseIterable, Sendable {
    /// Characters stay out half as long again.
    case slowMo
    /// No gaps: the next one peeks out straight after.
    case rush
    /// Every other peek is Rudolph or Little Krampus.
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
        case .slowMo: "They stay out longer"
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
        return names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}

/// The opened presents as power-ups: each can be used once, from Christmas Day until the
/// season ends, and runs for two minutes. Using the first opens level 8 for a player who has
/// reached level 7. Kept per season on this Mac; nothing here goes to the Worker.
@MainActor
public final class HolidayPowerUps: ObservableObject {
    public static let shared = HolidayPowerUps(holiday: .shared, presents: .shared)

    /// How long one runs. Using the same kind again while it runs adds this to what's left.
    public static let duration: TimeInterval = 120

    /// The boxes whose gift has been used.
    @Published public private(set) var used: Set<Int> = []
    /// When each running power-up ends.
    @Published public private(set) var endsAt: [HolidayPowerUp: Date] = [:]

    private let holiday: Holiday
    private let presents: HolidayPresents
    private var cancellables: Set<AnyCancellable> = []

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

    /// Level 8 is open: a present has been used. The game adds level 7 to this.
    public var heistUnlocked: Bool { !used.isEmpty }

    /// Opened boxes not used yet, in box order.
    public var unused: [(box: Int, gift: HolidayGift)] {
        (0..<HolidayPresents.count).compactMap { box in
            guard !used.contains(box), let gift = presents.gift(in: box) else { return nil }
            return (box, gift)
        }
    }

    /// Whether this box's gift can be used now: opened, not used, and while the game runs.
    public func canUse(_ box: Int) -> Bool {
        holiday.isFestive && !used.contains(box) && presents.gift(in: box) != nil
    }

    public func isUsed(_ box: Int) -> Bool { used.contains(box) }

    /// Uses a box's gift. Returns what it started, or nil if it can't be used.
    @discardableResult
    public func use(_ box: Int) -> [HolidayPowerUp]? {
        guard canUse(box), let gift = presents.gift(in: box) else { return nil }
        let now = holiday.now()
        endsAt = endsAt.filter { $0.value > now }
        for kind in gift.powerUps {
            let from = max(now, endsAt[kind] ?? now)
            endsAt[kind] = from.addingTimeInterval(Self.duration)
        }
        used.insert(box)
        save()
        return gift.powerUps
    }

    public func isActive(_ kind: HolidayPowerUp) -> Bool {
        guard let end = endsAt[kind] else { return false }
        return end > holiday.now()
    }

    /// The running ones and the seconds each has left, longest first.
    public func running(at now: Date) -> [(kind: HolidayPowerUp, left: TimeInterval)] {
        endsAt.compactMap { kind, end in end > now ? (kind, end.timeIntervalSince(now)) : nil }
            .sorted { $0.left != $1.left ? $0.left > $1.left : $0.kind.rawValue < $1.kind.rawValue }
    }

    // MARK: Storage

    private func load() {
        used = Set(holiday.stored([Int].self, "powerups.used") ?? [])
        let raw = holiday.stored([String: Double].self, "powerups.ends") ?? [:]
        let now = holiday.now()
        endsAt = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in
            HolidayPowerUp(rawValue: k).map { ($0, Date(timeIntervalSince1970: v)) }
        }).filter { $0.value > now }
        #if DEBUG
        // `MACRAZER_HOLIDAY_POWERUP=slowMo` (or rush, lucky) starts one running, and opens
        // level 8, for still renders.
        if let name = ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_POWERUP"], let kind = HolidayPowerUp(rawValue: name) {
            endsAt[kind] = holiday.now().addingTimeInterval(Self.duration - 23)
            used = [0]
        }
        #endif
    }

    private func save() {
        holiday.setStored(Array(used).sorted(), "powerups.used")
        holiday.setStored(Dictionary(uniqueKeysWithValues: endsAt.map { ($0.key.rawValue, $0.value.timeIntervalSince1970) }),
                          "powerups.ends")
    }
}

/// Left-aligned rows that wrap, for the power-up buttons. The app's own `FlowLayout` is in the
/// app module, out of reach here.
struct HolidayFlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(width: proposal.width ?? .infinity, subviews: subviews)
        let height = frames.map(\.maxY).max() ?? 0
        let width = proposal.width ?? frames.map(\.maxX).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, subview) in zip(place(width: bounds.width, subviews: subviews), subviews) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let natural = subview.sizeThatFits(.unspecified)
            let size = CGSize(width: min(natural.width, width), height: natural.height)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}
