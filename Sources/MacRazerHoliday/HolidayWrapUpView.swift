// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// The wrap-up window: the podium for the top three, then the feedback form, then thanks.
/// Laid out like Report an Issue, at its width. The scenes are always night, whatever the
/// app's theme; the form follows the theme.
public struct HolidayWrapUpView: View {
    @ObservedObject var model: HolidayWrapUp
    @ObservedObject private var holiday = Holiday.shared
    var onClose: () -> Void
    /// Renders pass true: the scenes drawn as they end, with nothing mid-animation.
    var forceStill: Bool

    public init(model: HolidayWrapUp, forceStill: Bool = false, onClose: @escaping () -> Void) {
        self.model = model
        self.forceStill = forceStill
        self.onClose = onClose
    }

    private var still: Bool { forceStill || !holiday.decorationsMove }

    public var body: some View {
        Group {
            switch model.step {
            case .loading: loading
            case .podium: if let final = model.final { PodiumPage(final: final, still: still, onNext: model.continueToFeedback) }
            case .feedback: FeedbackPage(model: model, onClose: onClose)
            case .sent: ThanksPage(model: model, still: still, onClose: onClose)
            }
        }
        .frame(width: 440)
        // Each page at its own height: the window fits to it rather than squeezing it.
        .fixedSize(horizontal: false, vertical: true)
        .task { await model.begin() }
    }

    private var loading: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Fetching the final board…").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }
}

// MARK: - Shared pieces

enum WrapUpColor {
    static let night = Color(hex: 0x0E1A2E)
    static let snowFloor = Color(hex: 0xE9EEF5)
    static let nightText = Color(hex: 0xB4C0D2)
    static let razer = Color(hex: 0x44D62C)
    static let gold = Color(hex: 0xF4D27A)
    static let silver = Color(hex: 0xD3D6DB)
    static let bronze = Color(hex: 0xE0A878)

    static func medal(_ place: Int) -> Color {
        switch place {
        case 1: gold
        case 2: silver
        default: bronze
        }
    }

    static func metal(_ place: Int) -> Color {
        switch place {
        case 1: Color(hex: 0xF4C542)
        case 2: Color(hex: 0xC9CDD3)
        default: Color(hex: 0xD9925A)
        }
    }
}

/// The app's green Send, drawn here since the holiday module doesn't reach the app's styles.
struct WrapUpPrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(hex: 0x0B1A07))
            .padding(.horizontal, 16).frame(minHeight: 30)
            .background(WrapUpColor.razer.opacity(isEnabled ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 7))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 7))
    }
}

/// A trophy cup, in a 132 by 150 box like the design.
struct TrophyShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 132, sy = rect.height / 150
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy) }
        var path = Path()
        path.move(to: p(28, 10)); path.addLine(to: p(104, 10)); path.addLine(to: p(104, 34))
        path.addCurve(to: p(66, 82), control1: p(104, 64), control2: p(88, 80))
        path.addCurve(to: p(28, 34), control1: p(44, 80), control2: p(28, 64))
        path.closeSubpath()
        path.addRect(CGRect(origin: p(58, 82), size: CGSize(width: 16 * sx, height: 22 * sy)))
        path.move(to: p(40, 104)); path.addLine(to: p(92, 104)); path.addLine(to: p(98, 120)); path.addLine(to: p(34, 120))
        path.closeSubpath()
        return path
    }
}

struct TrophyHandles: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 132, sy = rect.height / 150
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy) }
        var path = Path()
        path.move(to: p(30, 18)); path.addCurve(to: p(34, 60), control1: p(8, 18), control2: p(6, 52))
        path.move(to: p(102, 18)); path.addCurve(to: p(98, 60), control1: p(124, 18), control2: p(126, 52))
        return path
    }
}

struct Trophy: View {
    let place: Int
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack {
                TrophyHandles().stroke(WrapUpColor.metal(place), style: StrokeStyle(lineWidth: w * 0.075, lineCap: .round))
                TrophyShape().fill(WrapUpColor.metal(place))
                RoundedRectangle(cornerRadius: w * 0.02)
                    .fill(Color(hex: 0x3A2A1C))
                    .frame(width: w * 72 / 132, height: g.size.height * 20 / 150)
                    .position(x: w / 2, y: g.size.height * 130 / 150)
                Capsule().fill(.white.opacity(0.45))
                    .frame(width: w * 0.05, height: g.size.height * 0.2)
                    .rotationEffect(.degrees(8))
                    .position(x: w * 0.34, y: g.size.height * 0.2)
            }
        }
        .aspectRatio(132 / 150, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Snow over a night sky, drifting while not still.
struct WrapUpSnow: View {
    let still: Bool
    var count = 24

    var body: some View {
        // idle: paused when still, and only ticks while the wrap-up window is drawn.
        TimelineView(.animation(minimumInterval: 1 / 20, paused: still)) { context in
            Canvas { ctx, size in
                let t = still ? 0 : context.date.timeIntervalSinceReferenceDate
                var rng = SeededRandom(seed: 7)
                for _ in 0..<count {
                    let x0 = rng.next() * size.width, speed = 18 + rng.next() * 22, phase = rng.next() * 100
                    let r = 1 + rng.next() * 1.6, alpha = 0.35 + rng.next() * 0.5
                    let fall = (t * speed + phase * size.height).truncatingRemainder(dividingBy: size.height + 10)
                    let x = x0 + sin((t + phase) * 0.6) * 8
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: fall - 5, width: r * 2, height: r * 2)),
                             with: .color(.white.opacity(alpha)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The four characters with how many of each were caught.
struct CatchStats: View {
    let counts: [HolidayCharacter: Int]
    var dark = true
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(HolidayCharacter.allCases, id: \.self) { character in
                let n = counts[character] ?? 0
                Group {
                    if compact {
                        HStack(spacing: 6) {
                            HolidayCharacterArt(character: character).frame(width: 22, height: 22)
                            VStack(alignment: .leading, spacing: 0) {
                                Text("\(n)").font(.system(size: 13, weight: .bold))
                                Text(label(character)).font(.system(size: 9.5)).foregroundStyle(WrapUpColor.nightText)
                            }
                        }
                        .padding(.horizontal, 7).padding(.vertical, 5)
                    } else {
                        VStack(spacing: 3) {
                            HolidayCharacterArt(character: character).frame(width: 28, height: 28)
                            Text("\(n)").font(.system(size: 15, weight: .bold))
                            Text(label(character)).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
                .background(Color.white.opacity(dark ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(n) \(label(character))")
            }
        }
    }

    private func label(_ character: HolidayCharacter) -> String {
        switch character {
        case .santa: "Santa"
        case .reindeer: "Rudolph"
        case .elf: "Elves"
        case .krampus: "Krampus"
        }
    }
}

/// Santa, elves, Rudolph and Little Krampus running laps in the snow; standing in a row when still.
struct RunningCrew: View {
    let still: Bool

    private struct Runner {
        let character: HolidayCharacter, size: CGFloat, lap: Double, start: Double, reverse: Bool, hop: Double
    }

    // Krampus runs one step behind the first elf, on the same lap: he's chasing it.
    private let runners = [
        Runner(character: .santa, size: 30, lap: 9, start: 0, reverse: false, hop: 0.34),
        Runner(character: .elf, size: 26, lap: 6.5, start: 0.18, reverse: false, hop: 0.26),
        Runner(character: .krampus, size: 34, lap: 6.5, start: 0.09, reverse: false, hop: 0.22),
        Runner(character: .reindeer, size: 30, lap: 7.5, start: 0.4, reverse: true, hop: 0.3),
        Runner(character: .elf, size: 24, lap: 8, start: 0.62, reverse: true, hop: 0.28),
        Runner(character: .reindeer, size: 28, lap: 10, start: 0.65, reverse: false, hop: 0.32),
        Runner(character: .santa, size: 26, lap: 11, start: 0.18, reverse: true, hop: 0.36),
    ]

    var body: some View {
        // idle: paused when still, and only ticks while the wrap-up window is drawn.
        TimelineView(.animation(minimumInterval: 1 / 20, paused: still)) { context in
            GeometryReader { g in
                let t = context.date.timeIntervalSinceReferenceDate
                ZStack(alignment: .topLeading) {
                    ForEach(runners.indices, id: \.self) { i in
                        let r = runners[i]
                        let (x, y) = position(r, index: i, t: t, width: g.size.width)
                        HolidayCharacterArt(character: r.character)
                            .frame(width: r.size, height: r.size)
                            .position(x: x, y: g.size.height - r.size / 2 - 4 + y)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func position(_ r: Runner, index: Int, t: Double, width: CGFloat) -> (CGFloat, CGFloat) {
        if still {
            let slot = (width - 40) / CGFloat(runners.count)
            return (20 + slot * (CGFloat(index) + 0.5), 0)
        }
        let span = width + 80
        let f = (t / r.lap + r.start).truncatingRemainder(dividingBy: 1)
        let x = r.reverse ? width + 40 - f * span : f * span - 40
        let y = -abs(sin(t * .pi / r.hop)) * 6
        return (x, y)
    }
}

private func ordinal(_ n: Int) -> String {
    let tens = n % 100
    let suffix = (11...13).contains(tens) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th"
    return "\(n)\(suffix)"
}

// MARK: - Podium

struct PodiumPage: View {
    let final: HolidayFinal
    let still: Bool
    let onNext: () -> Void
    @State private var risen = false

    var body: some View {
        VStack(spacing: 0) {
            scene
            VStack(alignment: .leading, spacing: 8) {
                Text(kicker).font(.system(size: 12, weight: .semibold)).tracking(0.5).foregroundStyle(WrapUpColor.gold)
                Text(headline).font(.system(size: 18, weight: .bold))
                Text(line).font(.system(size: 12)).foregroundStyle(Color(hex: 0xB4B4BA))
                    .fixedSize(horizontal: false, vertical: true)
                CatchStats(counts: final.you.counts).padding(.top, 4)
                Text("Final score \(final.you.score)").font(.system(size: 11)).foregroundStyle(Color(hex: 0xA1A1A6))
                    .frame(maxWidth: .infinity)
                Divider().overlay(Color.white.opacity(0.14)).padding(.vertical, 6)
                HStack {
                    Spacer()
                    Button("Collect trophy", action: onNext).buttonStyle(WrapUpPrimaryButton()).keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .foregroundStyle(Color(hex: 0xF2F2F4))
        }
        .background(Color(hex: 0x202024))
        .environment(\.colorScheme, .dark)
        .onAppear {
            if still { risen = true } else { withAnimation(.spring(response: 0.7, dampingFraction: 0.7).delay(0.15)) { risen = true } }
        }
    }

    private var place: Int { final.place ?? 1 }

    private var kicker: String {
        "\(ordinal(place).uppercased()) PLACE OF \(final.playerCount ?? 0)"
    }

    private var headline: String {
        switch place {
        case 1: "You are the season champion"
        case 2: "Silver, one step from the top"
        default: "Bronze. You made the podium"
        }
    }

    private var line: String {
        let name = final.you.name
        switch place {
        case 1: return "Nobody caught more Santas this year. Thank you for playing, \(name). You made my December."
        case 2: return "Only one player caught more. Thank you for playing, \(name). That was a close race."
        default: return "You beat everyone but two. Thank you for playing, \(name)."
        }
    }

    private var scene: some View {
        ZStack(alignment: .bottom) {
            WrapUpColor.night
            WrapUpSnow(still: still)
            WrapUpColor.snowFloor.frame(height: 40)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(order, id: \.self) { slot in block(slot) }
            }
            .frame(width: 330)
            .padding(.bottom, 40)
            RunningCrew(still: still).frame(height: 60)
        }
        .frame(height: 330)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(podiumDescription)
    }

    /// Second, first, third, left to right.
    private let order = [2, 1, 3]

    private func entry(_ slot: Int) -> (place: Int, player: HolidayPlayer)? {
        guard final.podium.count >= slot else { return nil }
        return final.podium[slot - 1]
    }

    private func block(_ slot: Int) -> some View {
        let e = entry(slot)
        let you = e?.player.isYou ?? false
        let shown = e?.place ?? slot
        let height: CGFloat = [1: 110, 2: 80, 3: 58][slot] ?? 58
        return VStack(spacing: 5) {
            Trophy(place: shown)
                .frame(width: you ? 54 : 34)
                .scaleEffect(risen ? 1 : 0.4)
                .opacity(risen ? (e == nil ? 0.25 : 1) : 0)
            Text(e?.player.name ?? " ").font(.system(size: 11, weight: you ? .bold : .regular))
                .foregroundStyle(you ? .white : Color(hex: 0x9AA6B8))
                .lineLimit(1).minimumScaleFactor(0.75)
            ZStack(alignment: .top) {
                // Nobody placed here: a board with fewer than three players.
                UnevenRoundedRectangleCompat(radius: 6).fill(WrapUpColor.medal(shown).opacity(e == nil ? 0.3 : 1))
                VStack(spacing: 4) {
                    Text("\(shown)").font(.system(size: 22, weight: .heavy)).foregroundStyle(Color(hex: 0x2B1E10))
                    if you {
                        Text("You").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(HolidayColor.red, in: Capsule())
                    }
                }
                .padding(.top, 8)
            }
            .frame(height: height)
            .offset(y: risen ? 0 : height)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            // A beam from the top of the sky onto your block.
            if you {
                SpotlightBeam()
                    .fill(LinearGradient(colors: [Color(hex: 0xFFECAA).opacity(0.02), Color(hex: 0xFFECAA).opacity(0.22)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 150, height: 290)
                    .blur(radius: 6)
                    .allowsHitTesting(false)
            }
        }
    }

    private var podiumDescription: String {
        final.podium.map { "\(ordinal($0.place)): \($0.player.name)\($0.player.isYou ? ", you" : "")" }.joined(separator: ". ")
    }
}

/// A spotlight's cone: narrow at the top, as wide as the block at the bottom.
struct SpotlightBeam: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX - r.width * 0.12, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX + r.width * 0.12, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// A rectangle with only its top corners rounded. `UnevenRoundedRectangle` needs macOS 14.
struct UnevenRoundedRectangleCompat: Shape {
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        p.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Feedback

struct FeedbackPage: View {
    @ObservedObject var model: HolidayWrapUp
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let final = model.final { strip(final) }
            VStack(alignment: .leading, spacing: 10) {
                Text("Help me make next December even better").font(.system(size: 16, weight: .semibold))
                Text("Hi, I'm Zsolt. I build MacRazer on my own, in my spare time, and I read every message myself. "
                     + "Tell me what made you smile, what got in the way and what you'd love next time.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                reactions
                answer("What did you enjoy?", text: $model.enjoyed, placeholder: "Rudolph's nose, catching Krampus, the presents…")
                answer("What should I change?", text: $model.change, placeholder: "Too hard, too easy, too distracting…")
                answer("What should the next holiday bring?", text: $model.next, placeholder: "An Easter egg hunt, a Halloween ghost, a new character…")
                HStack(spacing: 8) {
                    field("Your name (optional)", text: $model.name)
                    field("Email, if you'd like a reply", text: $model.replyEmail)
                }
                // The same size either way, so a typo doesn't move the buttons.
                Text(model.emailProblem ?? "Only I see your name and email. Every field is optional.")
                    .font(.system(size: 11))
                    .foregroundStyle(model.emailProblem == nil ? Color.secondary : HolidayColor.red)
                if model.final?.place != nil {
                    Toggle("Include my board name, place and catches", isOn: $model.includeBoard)
                        .toggleStyle(.checkbox).font(.system(size: 12))
                }
                sendNote
                Divider().padding(.vertical, 4)
                HStack(spacing: 8) {
                    Button("Not now", action: onClose).keyboardShortcut(.cancelAction)
                    Spacer()
                    if model.sendState == .sending { ProgressView().controlSize(.small) }
                    // No Return shortcut: Return in a field would send a half-written note.
                    Button { Task { await model.sendFeedback() } } label: { Label("Send to Zsolt", systemImage: "paperplane.fill") }
                        .buttonStyle(WrapUpPrimaryButton())
                        .disabled(!model.canSend)
                }
                .controlSize(.large)
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 22)
        }
    }

    private func strip(_ final: HolidayFinal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                badge(final)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title(final)).font(.system(size: 13, weight: .semibold))
                    Text(subtitle(final)).font(.system(size: 11)).foregroundStyle(WrapUpColor.nightText)
                }
                Spacer(minLength: 0)
            }
            CatchStats(counts: final.you.counts, compact: true)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 16)
        .foregroundStyle(.white)
        .background(WrapUpColor.night)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func badge(_ final: HolidayFinal) -> some View {
        if let place = final.place, place <= 3 {
            Trophy(place: place).frame(width: 30)
        } else if let place = final.place {
            Text("#\(place)").font(.system(size: 22, weight: .heavy)).foregroundStyle(WrapUpColor.gold)
        } else {
            HolidayCharacterArt(character: .santa).frame(width: 32, height: 32)
        }
    }

    private func title(_ final: HolidayFinal) -> String {
        guard let place = final.place, let count = final.playerCount else { return "Thanks for catching Santa, \(final.you.name)" }
        return "\(final.you.name), \(ordinal(place)) of \(count)"
    }

    /// The score formatted as the podium's `Text` shows it, so it reads the same on both pages.
    private func subtitle(_ final: HolidayFinal) -> String {
        let score = "Final score \(final.you.score.formatted())"
        guard let place = final.place, let count = final.playerCount, count > 0, place > 3 else { return score }
        let top = max(1, Int((Double(place) / Double(count) * 100).rounded(.up)))
        return "\(score) · top \(top)%"
    }

    private var reactions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How was Catch Santa?").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 6) {
                ForEach(HolidayReaction.allCases, id: \.self) { r in
                    let on = model.reaction == r
                    Button { model.reaction = on ? nil : r } label: {
                        Label(r.label, systemImage: r.symbol).font(.system(size: 13, weight: on ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .foregroundStyle(on ? Color(hex: 0x14520A) : Color.primary)
                            .background(on ? Color(hex: 0xE6F9E2) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(on ? Color(hex: 0x2E9E1C) : Color.primary.opacity(0.14), lineWidth: on ? 1.5 : 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func answer(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold))
            TextEditor(text: text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .frame(height: 40)
                .padding(4)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .topLeading) {
                    if text.wrappedValue.isEmpty {
                        Text(placeholder).font(.system(size: 13)).foregroundStyle(.tertiary)
                            .padding(.horizontal, 9).padding(.vertical, 4).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(title)
        }
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 8).frame(height: 28)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }

    /// Room for the failure note is always kept, so it showing up doesn't push the buttons
    /// out of a window sized to the form.
    private var sendNote: some View {
        ZStack(alignment: .topLeading) {
            failureNote(busy: false).hidden().accessibilityHidden(true)
            if case .failed(let busy) = model.sendState { failureNote(busy: busy) }
        }
    }

    private func failureNote(busy: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text(busy ? "Lots of notes today. Try again tomorrow, or email me at \(model.contactEmail)."
                          : "It couldn't be sent. Check your connection and try again, or email me at \(model.contactEmail).")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Button("Open in Mail") {
                    model.handedToMail = true
                    if let mail = model.mailURL { NSWorkspace.shared.open(mail) }
                }
                .controlSize(.small)
                .disabled(model.mailURL == nil)
            }
        }
    }
}

// MARK: - Thanks

struct ThanksPage: View {
    @ObservedObject var model: HolidayWrapUp
    let still: Bool
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            crew
            VStack(alignment: .leading, spacing: 10) {
                Text("Thank you, \(model.final?.you.name ?? "Santa catcher")").font(.system(size: 16, weight: .semibold))
                Text(model.sentReplyEmail.map { "Your note is on its way to me. I read every one myself, and if you asked something I'll reply to \($0)." }
                     ?? "Your note is on its way to me. I read every one myself.")
                    .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                Text("Santa and the whole crew will be back next December. See you on the board.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "heart.fill").font(.system(size: 20)).foregroundStyle(HolidayColor.red)
                    Text("MacRazer is free, and I build it in my spare time. A small tip helps keep the project going, "
                         + "and pays for next year's Santa.")
                        .font(.system(size: 12)).foregroundStyle(HolidayColor.wine).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HolidayColor.blush, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(HolidayColor.red.opacity(0.35), lineWidth: 1) }
                Divider().padding(.vertical, 4)
                HStack {
                    if let tip = model.tipURL {
                        Link(destination: tip) {
                            Label {
                                Text("Leave a tip")
                            } icon: {
                                Image(systemName: "heart.fill").symbolRenderingMode(.multicolor).foregroundStyle(HolidayColor.red)
                            }
                        }
                        .buttonStyle(.bordered)
                        .help("Opens MacRazer's Ko-fi page in your browser")
                    }
                    Spacer()
                    Button("Done", action: onClose).buttonStyle(WrapUpPrimaryButton()).keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            }
            .padding(20)
        }
    }

    private var crew: some View {
        // idle: paused when still, and only ticks while the wrap-up window is drawn.
        TimelineView(.animation(minimumInterval: 1 / 20, paused: still)) { context in
            crewScene(t: still ? 0 : context.date.timeIntervalSinceReferenceDate)
        }
        .frame(height: 120)
        .clipped()
        .accessibilityHidden(true)
    }

    private func crewScene(t: Double) -> some View {
            ZStack(alignment: .bottom) {
                WrapUpColor.night
                WrapUpSnow(still: still, count: 14)
                WrapUpColor.snowFloor.frame(height: 22)
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(Array(waving.enumerated()), id: \.offset) { i, w in
                        HolidayCharacterArt(character: w.0)
                            .frame(width: w.1, height: w.1)
                            .rotationEffect(.degrees(still ? 0 : sin(t * 3.5 + Double(i)) * 8))
                            .offset(y: still ? 0 : -abs(sin(t * 3.5 + Double(i))) * 5)
                    }
                }
                .padding(.bottom, 14)
            }
    }

    private let waving: [(HolidayCharacter, CGFloat)] = [(.elf, 34), (.reindeer, 40), (.santa, 48), (.krampus, 44), (.elf, 32)]
}

// MARK: - Link

/// "Leave feedback on the holiday theme": opens the wrap-up's form, for a few days after it
/// first showed (`HolidayWrapUp.popoverLinkDays`, `settingsLinkDays`), until a note is sent.
public struct HolidayFeedbackLink: View {
    @ObservedObject private var model = HolidayWrapUp.shared
    private let days: Int

    public init(days: Int) { self.days = days }

    public var body: some View {
        if model.showsFeedbackLink(days: days) {
            Button { model.openFromLink() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "text.bubble.fill").font(.system(size: 10)).foregroundStyle(HolidayColor.gold)
                    Text("Leave feedback on the holiday theme").font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(HolidayColor.red)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Leave feedback on the holiday theme")
        }
    }
}
