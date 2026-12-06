// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// The popover's card shape, matched to the app's own `card` so the holiday ones sit in line.
private func holidayCard<Content: View>(tinted: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
    content()
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tinted ? AnyShapeStyle(HolidayColor.blush) : AnyShapeStyle(Color.primary.opacity(0.10)),
                    in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            if tinted { RoundedRectangle(cornerRadius: 13).strokeBorder(HolidayColor.pink.opacity(0.8), lineWidth: 0.5) }
        }
}

/// The line under the header: the countdown, or the day's greeting.
public struct HolidayHeadline: View {
    @ObservedObject private var holiday = Holiday.shared
    public init() {}

    public var body: some View {
        if holiday.isFestive, let text = holiday.headline {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(text).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(holiday.phase == .newYearsDay ? HolidayColor.bronze : HolidayColor.red)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private var symbol: String {
        switch holiday.phase {
        case .christmasEve: "moon.stars"
        case .christmasDay, .afterChristmas: "star"
        case .newYearsDay: "sparkles"
        case .windDown, .lastDay: "shippingbox"
        default: "snowflake"
        }
    }
}

/// The first-open banner, and on the last day the notice that the decorations come down.
/// The app shows this only when it has no notice of its own to show: an update, a crash
/// report or a connection problem always comes first.
public struct HolidayNotice: View {
    @ObservedObject private var holiday = Holiday.shared
    /// The person's own theme, named in the banner as what they'd go back to.
    let themeName: String
    public init(themeName: String) { self.themeName = themeName }

    public var body: some View {
        if holiday.bannerPending {
            banner
                .onAppear { holiday.setBannerInView(true) }
                .onDisappear { holiday.setBannerInView(false) }
        } else if holiday.endingNoticePending {
            ending
        }
    }

    private var banner: some View {
        holidayCard(tinted: true) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "gift").font(.system(size: 17)).foregroundStyle(HolidayColor.deepRed)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your mouse got festive").font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HolidayColor.wine)
                    Text("Holiday decorations are on until Jan 6. Keep them, or go back to your \(themeName) theme. You can switch any time in Settings.")
                        .font(.system(size: 11)).foregroundStyle(HolidayColor.deepRed)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button("Keep it") { holiday.keep() }
                            .buttonStyle(HolidayPillButton(filled: true))
                        Button("Turn off decorations") { holiday.turnOffFromBanner() }
                            .buttonStyle(HolidayPillButton(filled: false))
                    }
                    .padding(.top, 5)
                }
            }
        }
    }

    private var ending: some View {
        holidayCard(tinted: true) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "shippingbox").font(.system(size: 16)).foregroundStyle(HolidayColor.deepRed)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Last day of the holidays").font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HolidayColor.wine)
                    Text("Decorations come down tonight and come back next December. Your \(themeName) theme returns tomorrow.")
                        .font(.system(size: 11)).foregroundStyle(HolidayColor.deepRed)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { holiday.dismissEndingNotice() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(HolidayColor.deepRed)
                        .frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
        }
    }
}

struct HolidayPillButton: ButtonStyle {
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(filled ? HolidayColor.blush : HolidayColor.wine)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(filled ? AnyShapeStyle(HolidayColor.deepRed) : AnyShapeStyle(Color.clear), in: Capsule())
            .overlay { if !filled { Capsule().strokeBorder(HolidayColor.pink, lineWidth: 0.5) } }
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// The score, the level and how far to the next one, from the first catch. Before it, a hint
/// that the characters can be caught.
public struct HolidayScoreLine: View {
    @ObservedObject private var holiday = Holiday.shared
    @ObservedObject private var game = HolidayGame.shared
    @ObservedObject private var leaderboard = HolidayLeaderboard.shared
    @ObservedObject private var powerUps = HolidayPowerUps.shared
    private let onLeaderboard: (() -> Void)?

    /// `onLeaderboard` opens the leaderboard page; the link shows only while there is one.
    public init(onLeaderboard: (() -> Void)? = nil) { self.onLeaderboard = onLeaderboard }

    public var body: some View {
        // Before the first catch, how to play. Then the score, with a one-time ask to join
        // and after that the leaderboard link under it.
        if holiday.isFestive {
            if game.score > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    score
                    if showsLink {
                        if leaderboard.showsJoinNudge { joinNudge } else { link }
                    }
                }
                .padding(.horizontal, 4)
            } else if !holiday.stillMode {
                // Still mode (Reduce Motion, Low Power) has no characters to catch.
                hint
            }
        }
    }

    private var showsLink: Bool { onLeaderboard != nil && leaderboard.isAvailable }

    // MARK: Before the first catch

    private var hint: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                HolidayCastFaces(size: 22)
                Text("Catch Santa").font(.system(size: 12, weight: .semibold)).foregroundStyle(HolidayColor.red)
            }
            Text("Santa and Rudolph peek out from these cards. Elves and Little Krampus hide in Settings. "
                 + "Click one before it ducks away.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if showsLink {
                Button { onLeaderboard?() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trophy.fill").font(.system(size: 10)).foregroundStyle(HolidayColor.gold)
                        Text("See the Santa leaderboard").font(.system(size: 11, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(HolidayColor.red)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("See the Santa leaderboard")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(HolidayColor.gold.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    // MARK: After the first catch

    private var joinNudge: some View {
        // The banner's look, so its pill buttons read the same.
        holidayCard(tinted: true) {
            HStack(alignment: .top, spacing: 10) {
                HolidayCharacterArt(character: .santa).frame(width: 26, height: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nice catch!").font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(HolidayColor.wine)
                    Text("Join the Santa leaderboard and see how you do against everyone else.")
                        .font(.system(size: 11)).foregroundStyle(HolidayColor.deepRed)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button("Join") {
                            leaderboard.dismissJoinNudge()
                            onLeaderboard?()
                        }
                        .buttonStyle(HolidayPillButton(filled: true))
                        Button("Not now") { leaderboard.dismissJoinNudge() }
                            .buttonStyle(HolidayPillButton(filled: false))
                    }
                    .padding(.top, 5)
                }
            }
        }
        .padding(.top, 4)
    }

    private var score: some View {
        VStack(alignment: .leading, spacing: 4) {
            // One VoiceOver stop for the score, level and what's next; the buttons stay apart.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised").font(.system(size: 10.5, weight: .semibold))
                    Text("Score \(game.score)").font(.system(size: 11.5, weight: .semibold))
                    Spacer(minLength: 4)
                    Text("Level \(game.level + 1) of \(game.levelCount)")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .foregroundStyle(HolidayColor.red)
                ProgressView(value: HolidayGameRules.progress(for: game.score))
                    .progressViewStyle(.linear)
                    .tint(HolidayColor.deepRed)
                    .controlSize(.mini)
                Text(breakdown).font(.system(size: 10.5)).foregroundStyle(.secondary)
                Text(next).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            powerUpRow
        }
    }

    // MARK: Power-ups

    /// The opened presents not used yet, as buttons, and the ones running with their time left.
    @ViewBuilder
    private var powerUpRow: some View {
        if !holiday.stillMode, !powerUps.unused.isEmpty || !powerUps.running(at: holiday.now()).isEmpty {
            // Ticks every second; the time is the holiday clock's, which tests and renders set.
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let running = powerUps.running(at: holiday.now())
                if !powerUps.unused.isEmpty || !running.isEmpty {
                    HolidayFlowRow(spacing: 5) {
                        ForEach(running, id: \.kind) { item in
                            Label("\(item.kind.name) \(Self.clock(item.left))", systemImage: item.kind.symbol)
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(HolidayColor.blush)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(HolidayColor.deepRed, in: Capsule())
                                .accessibilityLabel("\(item.kind.name) running, \(Int(item.left)) seconds left. \(item.kind.effect)")
                        }
                        ForEach(powerUps.unused, id: \.box) { item in
                            Button { powerUps.use(item.box) } label: {
                                Text("\(item.gift.emoji) Use: \(item.gift.powerUpName)")
                            }
                            .buttonStyle(HolidayPillButton(filled: true))
                            .help(item.gift.powerUps.map(\.effect).joined(separator: ". ") + ", for two minutes.")
                            .accessibilityLabel("Use \(item.gift.name): \(item.gift.powerUpName), for two minutes")
                        }
                    }
                    .padding(.top, 3)
                }
            }
        }
    }

    /// "1:42".
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    private var link: some View {
        Button { onLeaderboard?() } label: {
            HStack(spacing: 5) {
                Image(systemName: "trophy.fill").font(.system(size: 10)).foregroundStyle(HolidayColor.gold)
                Text(leaderboard.joined ? "Leaderboard" : "Join the Santa leaderboard")
                    .font(.system(size: 11, weight: .semibold))
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(HolidayColor.red)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityLabel(leaderboard.joined ? "Santa leaderboard" : "Join the Santa leaderboard")
    }

    /// Every character caught so far, Settings' ones included, so the parts add up to the score.
    private var breakdown: String {
        HolidayCharacter.allCases.compactMap { character in
            guard let n = game.counts[character], n > 0 else { return nil }
            return "\(n) \(character.countName(n))"
        }.joined(separator: " · ")
    }

    /// Past the last level the bar stays full, so this says what's left to play for.
    private var next: String {
        if game.isHeistLevel {
            return "Level 8: Scrooge and his apprentice peek out together. Catch both for +10."
        }
        guard let left = HolidayGameRules.pointsToNextLevel(from: game.score) else {
            if !powerUps.unused.isEmpty { return "Use a present below to unlock level 8." }
            if holiday.presentsStage == .open, !powerUps.heistUnlocked { return "Open a present to unlock level 8." }
            if holiday.phase == .advent || holiday.phase == .christmasEve {
                return "Open a present on Christmas Day to unlock level 8."
            }
            return leaderboard.rank == 1 ? "All levels completed. Keep catching to hold 1st place."
                : "All levels completed. Keep catching to compete for 1st place."
        }
        return "\(left) more until he gets faster"
    }
}

/// Settings › Appearance: the switch, all season, and the score once there is one.
public struct HolidaySettingsRow: View {
    @ObservedObject private var holiday = Holiday.shared
    @ObservedObject private var game = HolidayGame.shared
    @ObservedObject private var presents = HolidayPresents.shared
    public init() {}

    public var body: some View {
        if holiday.showsSettingsRow {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(get: { holiday.decorationsOn }, set: { holiday.setDecorations(on: $0) })) {
                    HStack(spacing: 8) {
                        HolidayTreeIcon(star: holiday.phase?.hasStar ?? false).frame(width: 16, height: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Holiday decorations").font(.system(size: 13))
                            Text("Dec 1 to Jan 6. Your theme stays the same underneath.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .tint(HolidayColor.deepRed)
                // Dec 24 to 26: brings back presents hidden from the popover.
                if holiday.presentsStage != nil {
                    Toggle(isOn: Binding(get: { !presents.hidden }, set: { presents.setHidden(!$0) })) {
                        HStack(spacing: 8) {
                            Image(systemName: "gift").font(.system(size: 12)).foregroundStyle(HolidayColor.red)
                                .frame(width: 16, height: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Presents under the tree").font(.system(size: 13))
                                Text("In the popover on Dec 25 and 26.")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .tint(HolidayColor.deepRed)
                    .padding(.top, 4)
                }
                if game.score > 0 {
                    Text("Score \(game.score) · Level \(game.level + 1) of \(game.levelCount)")
                        .font(.system(size: 11)).foregroundStyle(HolidayColor.red)
                        .padding(.leading, 24)
                }
            }
        }
    }
}

/// The tree in the popover's header, where the mouse's icon usually is.
public struct HolidayHeaderIcon: View {
    @ObservedObject private var holiday = Holiday.shared
    public init() {}
    public var body: some View {
        HolidayTreeIcon(star: holiday.phase?.hasStar ?? false)
    }
}

/// All four characters' faces in an overlapping row, for the hints that say who to catch.
struct HolidayCastFaces: View {
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: -size * 0.25) {
            ForEach(HolidayCharacter.allCases.filter { $0 != .scrooge }, id: \.self) { character in
                HolidayCharacterArt(character: character).frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}
