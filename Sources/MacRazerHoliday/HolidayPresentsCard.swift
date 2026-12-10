// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// How long a present takes to open: three shakes, the lid off, the gift popping out.
private let openingSeconds: Double = 1.5
/// How big the gift is in the scene.
private let giftSize: CGFloat = 40
private let sceneHeight: CGFloat = 112
private let nightTop = Color(hex: 0x16213A)
private let nightBottom = Color(hex: 0x24365A)
private let stripFill = Color(hex: 0x121A2C)

/// The wrapping on each of the three boxes: its size, paper and ribbon.
private struct Wrapping {
    enum Pattern { case stripes, stars, dots }
    let width: CGFloat
    let height: CGFloat
    let paper: Color
    let print: Color
    let ribbon: Color
    let pattern: Pattern
    let spoken: String

    static let all: [Wrapping] = [
        Wrapping(width: 58, height: 50, paper: HolidayColor.red, print: Color.white.opacity(0.55),
                 ribbon: HolidayColor.paleGold, pattern: .stripes, spoken: "red striped paper"),
        Wrapping(width: 48, height: 62, paper: HolidayColor.blue, print: HolidayColor.paleGold,
                 ribbon: HolidayColor.red, pattern: .stars, spoken: "blue paper with stars"),
        Wrapping(width: 54, height: 42, paper: HolidayColor.darkGreen, print: Color.white.opacity(0.7),
                 ribbon: HolidayColor.red, pattern: .dots, spoken: "green paper with dots"),
    ]
}

/// The popover's line for the presents, from December 24 while there are presents to open or
/// to use: what's waiting, and Open for their window. The scene itself is in the window
/// (`HolidayPresentsView`), so the popover stays its usual height. The line can be hidden;
/// Settings brings it back. Nothing on other days, and whenever the decorations are off.
public struct HolidayPresentsRow: View {
    @ObservedObject private var holiday = Holiday.shared
    @ObservedObject private var presents = HolidayPresents.shared
    @ObservedObject private var powerUps = HolidayPowerUps.shared
    @State private var undoShown = false
    /// Each hide gets its own five seconds: an older timer never cuts a newer notice short.
    @State private var undoToken = UUID()

    public init() {}

    public var body: some View {
        if holiday.isFestive, holiday.presentsStage != nil || (!powerUps.unused.isEmpty && !holiday.stillMode) {
            if presents.hidden {
                if undoShown { hiddenNotice }
            } else {
                row
            }
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            Button { presents.onShowWindow?() } label: {
                HStack(spacing: 10) {
                    WigglingGift(wiggles: wiggles)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(HolidayColor.blush.opacity(0.9))
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 3) {
                        Text("Open").font(.system(size: 11.5, weight: .bold))
                        Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(HolidayColor.wine)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(HolidayColor.paleGold, in: Capsule())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title). \(subtitle). Open")
            Button(action: hide) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(HolidayColor.blush.opacity(0.8))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide the presents")
            .accessibilityLabel("Hide the presents")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WrappingPaper())
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(HolidayColor.paleGold.opacity(0.55), lineWidth: 1))
    }

    private var title: String {
        holiday.presentsStage == nil || presents.allOpened ? "Your presents" : "Under the tree"
    }

    /// From Christmas Day, while the presents can be unwrapped and none is opened yet: the gift
    /// wiggles now and then to say there's something to open. Still with Reduce Motion or Low Power Mode.
    private var wiggles: Bool {
        holiday.presentsStage == .open && presents.opened.isEmpty && !holiday.stillMode
    }

    private var subtitle: String {
        let toUse = powerUps.unused.count
        let ready = toUse == 1 ? "1 power-up to use" : "\(toUse) power-ups to use"
        guard let stage = holiday.presentsStage else { return ready }
        if stage == .waiting { return "Do not open until Christmas" }
        let left = HolidayPresents.count - presents.opened.count
        switch left {
        case 0: return toUse > 0 ? ready : "All opened and used. Merry Christmas."
        case HolidayPresents.count: return "Three presents for you"
        default: return left == 1 ? "One more to open" : "\(left) more to open"
        }
    }

    private func hide() {
        presents.setHidden(true)
        undoShown = true
        let token = UUID()
        undoToken = token
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if undoToken == token { undoShown = false }
        }
    }

    private var hiddenNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "gift").font(.system(size: 12)).foregroundStyle(.secondary)
            Text("Presents hidden. Bring them back in Settings.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("Undo") {
                undoShown = false
                presents.setHidden(false)
            }
            .buttonStyle(HolidayPillButton(filled: false))
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
    }
}

/// The presents line's background, like the paper on the presents: red with faint candy
/// stripes and a gold ribbon across, so it reads as a present, not one of the app's controls.
private struct WrappingPaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [HolidayColor.red, HolidayColor.deepRed], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { ctx, size in
                let band: CGFloat = 5
                var x = -size.height
                while x < size.width + size.height {
                    var stripe = Path()
                    stripe.move(to: CGPoint(x: x, y: size.height))
                    stripe.addLine(to: CGPoint(x: x + size.height, y: 0))
                    stripe.addLine(to: CGPoint(x: x + size.height + band, y: 0))
                    stripe.addLine(to: CGPoint(x: x + band, y: size.height))
                    stripe.closeSubpath()
                    ctx.fill(stripe, with: .color(.white.opacity(0.07)))
                    x += band * 3
                }
                // The ribbon, down behind the gift.
                ctx.fill(Path(CGRect(x: 21.5, y: 0, width: 3, height: size.height)),
                         with: .color(HolidayColor.paleGold.opacity(0.35)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The presents line's gift: a quick shake every few seconds while `wiggles`, still otherwise.
/// A `TimelineView` drives it, ticking only at the shake's steps and only while the gift is on
/// screen. A loop calling `withAnimation` would keep starting animations with the popover
/// closed; nothing drawn, none of them ever ends, and after hours SwiftUI is stuck combining
/// them all on the next frame.
struct WigglingGift: View {
    /// False with Reduce Motion or Low Power Mode too: the caller decides.
    let wiggles: Bool

    /// The shake's angles, a tenth of a second each, dying away to rest.
    static let steps: [Double] = [14, -12, 9, -6, 3, 0]
    static let step = 0.1, every = 3.0

    var body: some View {
        if wiggles {
            // idle: only while the line is drawn, from Christmas Day with nothing opened, not still.
            TimelineView(WiggleSchedule()) { context in
                gift(angle: Self.angle(at: context.date))
            }
        } else {
            gift(angle: 0)
        }
    }

    private func gift(angle: Double) -> some View {
        Image(systemName: "gift.fill").font(.system(size: 16)).foregroundStyle(HolidayColor.paleGold)
            .shadow(color: HolidayColor.wine.opacity(0.6), radius: 1, y: 1)
            .rotationEffect(.degrees(angle), anchor: .bottom)
            .animation(.easeInOut(duration: Self.step), value: angle)
            .frame(width: 24)
            .accessibilityHidden(true)
    }

    /// The angle at a moment: the shake's step in the first 0.6 seconds of every 3, else 0.
    static func angle(at date: Date) -> Double {
        let t = date.timeIntervalSinceReferenceDate
        let phase = t - (t / every).rounded(.down) * every
        let index = Int((phase + step / 100) / step)
        return index < steps.count ? steps[index] : 0
    }
}

/// When the wiggle changes: each step of the shake, every three seconds, and nothing between.
struct WiggleSchedule: TimelineSchedule {
    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        let every = WigglingGift.every, step = WigglingGift.step, count = WigglingGift.steps.count
        var cycle = (startDate.timeIntervalSinceReferenceDate / every).rounded(.down) * every
        var index = 0
        return AnyIterator {
            defer {
                index += 1
                if index == count { index = 0; cycle += every }
            }
            return Date(timeIntervalSinceReferenceDate: cycle + Double(index) * step)
        }
    }
}

/// The presents window: three presents under the tree on December 25 and 26, wrapped and
/// greyed on the 24th, opened in place; then each opened gift as a power-up to use once.
/// After the 26th only the power-ups are left.
public struct HolidayPresentsView: View {
    @ObservedObject private var holiday = Holiday.shared
    @ObservedObject private var presents = HolidayPresents.shared
    @ObservedObject private var powerUps = HolidayPowerUps.shared
    @ObservedObject private var leaderboard = HolidayLeaderboard.shared
    /// When each box started opening in this view, for the animation.
    @State private var openedAt: [Int: Date] = [:]

    public static let width: CGFloat = 400
    /// The window's 18-point margins either side, shared three ways.
    static let slotWidth: CGFloat = (width - 36) / CGFloat(HolidayPresents.count)

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let stage = holiday.presentsStage {
                VStack(alignment: .leading, spacing: 8) {
                    header(stage)
                    VStack(spacing: 0) {
                        scene(stage)
                        // Always there, at one height, so opening a present never makes the window grow.
                        // It names a gift only once it's out of the box: no spoilers mid-shake.
                        if let box = presents.featured, openedAt[box] == nil, let gift = presents.gift(in: box) {
                            GiftStrip(content: .gift(gift))
                        } else {
                            GiftStrip(content: stage == .waiting ? .waiting : leaderboard.presentsOffBoard.map(GiftStrip.Content.offBoard) ?? .unopened)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            powerUpList
        }
        .padding(18)
        .frame(width: Self.width, alignment: .leading)
        // Left open from Dec 24 past midnight: ask for the Worker's picks as the boxes become
        // openable, as `show()` does, so the first one opened holds the Worker's pick.
        .onChange(of: holiday.presentsStage) { stage in
            if stage == .open { leaderboard.presentsChanged() }
        }
    }

    private func header(_ stage: HolidayPresentsStage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "gift.fill").font(.system(size: 15)).foregroundStyle(HolidayColor.red)
            VStack(alignment: .leading, spacing: 1) {
                Text(presents.allOpened ? "Your presents" : "Under the tree")
                    .font(.system(size: 15, weight: .semibold))
                Text(subtitle(stage)).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
    }

    private func subtitle(_ stage: HolidayPresentsStage) -> String {
        if stage == .waiting { return "Do not open until Christmas" }
        let left = HolidayPresents.count - presents.opened.count
        switch left {
        case 0: return "All opened. Merry Christmas."
        case HolidayPresents.count: return "Three presents for you. Click one to open it."
        default: return left == 1 ? "One more to open" : "\(left) more to open"
        }
    }

    private func scene(_ stage: HolidayPresentsStage) -> some View {
        ZStack(alignment: .bottom) {
            NightScene()
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<HolidayPresents.count, id: \.self) { box in
                    // A fixed width each: the opening box is wider than a still gift, and
                    // sized by its content the slots shifted sideways while it played.
                    // A fixed height too, anchored at the bottom: the opening box with its lid
                    // is taller than the scene, and its extra height now goes up into the sky
                    // instead of pushing the names down into the strip.
                    slot(box, stage: stage).frame(width: Self.slotWidth, height: sceneHeight - 10, alignment: .bottom)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 10)
        }
        .frame(height: sceneHeight)
    }

    @ViewBuilder
    private func slot(_ box: Int, stage: HolidayPresentsStage) -> some View {
        let wrapping = Wrapping.all[box]
        if let gift = presents.gift(in: box) {
            OpenedPresent(gift: gift, wrapping: wrapping, startedAt: openedAt[box],
                          still: holiday.stillMode, featured: presents.featured == box) {
                presents.featured = box
            }
        } else {
            WrappedPresent(wrapping: wrapping, waiting: stage == .waiting, holding: presents.awaitingPicks,
                           still: holiday.stillMode, number: box + 1) { open(box) }
        }
    }

    private func open(_ box: Int) {
        guard let gift = presents.open(box) else { return }
        if !holiday.stillMode {
            openedAt[box] = Date()
            // Back to the still gift once it's out, so nothing keeps redrawing.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(openingSeconds + 0.4))
                openedAt[box] = nil
            }
        }
        let rarity: String
        switch gift.rarity {
        case .regular: rarity = ""
        case .rare: rarity = " Rare."
        case .veryRare: rarity = " Very rare."
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: "\(gift.name).\(rarity) \(gift.line)",
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    // MARK: Power-ups

    private var powerUpList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Power-ups").font(.system(size: 13, weight: .semibold))
            // Two lines whichever it says, so the window keeps its height.
            Text(holiday.stillMode
                 ? "Power-ups need the characters, who stay in while Reduce Motion or Low Power Mode is on."
                 : holiday.presentsStage == .waiting
                 ? "From Christmas Day, each present you open is a two-minute boost for catching Santa."
                 : "Use each present once, until Jan 6. Its two minutes count only while the popover or Settings is open.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(height: 32, alignment: .topLeading)
            VStack(spacing: 0) {
                ForEach(0..<HolidayPresents.count, id: \.self) { box in
                    if box > 0 { Divider().padding(.leading, 44) }
                    powerUpRow(box)
                }
            }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            // Room kept for the countdown, so Use never makes the window grow.
            ZStack(alignment: .leading) {
                Color.clear.frame(height: 22)
                HolidayPowerUpTimers()
            }
        }
    }

    @ViewBuilder
    private func powerUpRow(_ box: Int) -> some View {
        HStack(spacing: 10) {
            if let gift = presents.gift(in: box) {
                Text(gift.emoji).font(.system(size: 20)).frame(width: 26)
                // One line each, so a golden gift's longer text never makes the window grow.
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(gift.name): \(gift.powerUpName)").font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(gift.powerUps.count > 1 ? "All three at once" : gift.powerUps.first?.effect ?? "")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if powerUps.isUsed(box) {
                    Label("Used", systemImage: "checkmark").font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Button("Use") { powerUps.use(box) }
                        .buttonStyle(HolidayPillButton(filled: true))
                        .disabled(!powerUps.canUse(box))
                        .accessibilityLabel("Use \(gift.name): \(gift.powerUpName), for two minutes")
                }
            } else {
                Image(systemName: "gift").font(.system(size: 16)).foregroundStyle(.tertiary).frame(width: 26)
                Text(holiday.presentsStage == .open ? "Present \(box + 1): open it above" : "Present \(box + 1): not opened")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 6)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        // One height whether opened or not, so opening a present never makes the list grow.
        .frame(minHeight: 50)
    }
}

/// The power-ups running now, each with its time left: "Rush 1:37". Nothing when none is.
struct HolidayPowerUpTimers: View {
    @ObservedObject private var holiday = Holiday.shared
    @ObservedObject private var powerUps = HolidayPowerUps.shared

    var topPadding: CGFloat = 0

    var body: some View {
        let running = powerUps.running(at: holiday.now())
        if holiday.isFestive, !holiday.stillMode, !running.isEmpty {
            if powerUps.isPlaying {
                // Ticks every second while the time runs; the time is the holiday clock's,
                // which tests and renders set. Goes when the last one runs out: the power-ups
                // publish then.
                // idle: only while drawn and playing with a power-up running.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let running = powerUps.running(at: holiday.now())
                    if !running.isEmpty {
                        timers(running).padding(.top, topPadding)
                    }
                }
            } else {
                // Paused: the time doesn't change, so nothing ticks.
                timers(running).padding(.top, topPadding)
            }
        }
    }

    /// One line whatever runs: all three at once (a golden gift) fit the narrowest place it
    /// shows, so the row never wraps and makes its window or popover grow. Paused shows once,
    /// as a pause sign after them, not in each.
    private func timers(_ running: [(kind: HolidayPowerUp, left: TimeInterval)]) -> some View {
        HStack(spacing: 5) {
            ForEach(running, id: \.kind) { item in
                Label("\(item.kind.name) \(Self.clock(item.left))", systemImage: item.kind.symbol)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(HolidayColor.blush)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(HolidayColor.deepRed, in: Capsule())
                    .opacity(powerUps.isPlaying ? 1 : 0.7)
                    .accessibilityLabel("\(item.kind.name), \(max(0, Int(item.left.rounded(.up)))) seconds left\(powerUps.isPlaying ? "" : ", paused"). \(item.kind.effect)")
            }
            if !powerUps.isPlaying {
                Image(systemName: "pause.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .help("Paused until a card can show characters")
                    .accessibilityHidden(true)
            }
        }
    }

    /// "1:42".
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// The night behind the presents: a garland with lights along the top, a few stars, and snow
/// on the ground. Drawn once.
private struct NightScene: View {
    var body: some View {
        Canvas { ctx, size in
            let sky = Gradient(colors: [nightTop, nightBottom])
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            drawStars(ctx, size)
            drawGarland(ctx, size)
            drawSnow(ctx, size)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawStars(_ ctx: GraphicsContext, _ size: CGSize) {
        var rng = SeededRandom(seed: 41)
        for _ in 0..<18 {
            let x = rng.next() * size.width, y = 18 + rng.next() * (size.height * 0.45)
            let r = 0.5 + rng.next() * 0.8
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                     with: .color(Color.white.opacity(0.35 + rng.next() * 0.4)))
        }
    }

    private func garlandY(_ x: CGFloat, _ width: CGFloat) -> CGFloat {
        let swag = width / 3
        let local = x.truncatingRemainder(dividingBy: swag) / swag
        return 4 + 8 * sin(local * .pi)
    }

    private func drawGarland(_ ctx: GraphicsContext, _ size: CGSize) {
        var rng = SeededRandom(seed: 52)
        for x in stride(from: CGFloat(0), through: size.width, by: 2) {
            let y = garlandY(x, size.width)
            for _ in 0..<2 {
                let angle = rng.next() * 2 * .pi, length = 4 + rng.next() * 4
                var needle = Path()
                needle.move(to: CGPoint(x: x, y: y))
                needle.addLine(to: CGPoint(x: x + cos(angle) * length, y: y + sin(angle) * length))
                let color = HolidayColor.needles[Int(rng.next() * 4.99)]
                ctx.stroke(needle, with: .color(color), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            }
        }
        var i = 0
        for x in stride(from: CGFloat(10), to: size.width, by: 22) {
            let y = garlandY(x, size.width) + 4
            let color = HolidayColor.lights[i % HolidayColor.lights.count]
            ctx.fill(Path(ellipseIn: CGRect(x: x - 5, y: y - 3, width: 10, height: 10)), with: .color(color.opacity(0.3)))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 2.2, y: y, width: 4.4, height: 5.6)), with: .color(color))
            i += 1
        }
    }

    private func drawSnow(_ ctx: GraphicsContext, _ size: CGSize) {
        var ground = Path()
        ground.move(to: CGPoint(x: 0, y: size.height - 16))
        ground.addQuadCurve(to: CGPoint(x: size.width * 0.5, y: size.height - 18),
                            control: CGPoint(x: size.width * 0.25, y: size.height - 24))
        ground.addQuadCurve(to: CGPoint(x: size.width, y: size.height - 15),
                            control: CGPoint(x: size.width * 0.75, y: size.height - 12))
        ground.addLine(to: CGPoint(x: size.width, y: size.height))
        ground.addLine(to: CGPoint(x: 0, y: size.height))
        ground.closeSubpath()
        ctx.fill(ground, with: .color(Color(hex: 0xE6EEF8)))
    }
}

/// A wrapped box: body, lid with its bow, and a gift tag. Lifts a little under the pointer.
private struct WrappedPresent: View {
    let wrapping: Wrapping
    let waiting: Bool
    /// A moment while the board's picks load, once joined: not openable yet, looks the same.
    let holding: Bool
    let still: Bool
    let number: Int
    let onOpen: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: onOpen) {
            BoxArt(wrapping: wrapping, lidLift: 0, lidTurn: 0, glow: 0, seam: Color.white)
                .frame(width: wrapping.width + 8, height: wrapping.height + 16)
                // The drawing ignores the pointer, so the button needs a shape of its own to click.
                .contentShape(Rectangle())
                .offset(y: hovered && !waiting && !holding ? -3 : 0)
                .animation(still ? nil : .easeOut(duration: 0.15), value: hovered)
        }
        .buttonStyle(.plain)
        .disabled(waiting || holding)
        .saturation(waiting ? 0.25 : 1)
        .opacity(waiting ? 0.6 : 1)
        .onHover { hovered = $0 }
        .help(waiting ? "Do not open until Christmas" : holding ? "Getting your presents…" : "Open this present")
        .accessibilityLabel("Present \(number) of 3, \(wrapping.spoken)")
        .accessibilityHint(waiting ? "Opens on Christmas Day" : "Opens it")
    }
}

/// A box drawn in parts, so opening can lift the lid off and let light out of the seam.
private struct BoxArt: View {
    let wrapping: Wrapping
    /// How far the lid has flown up, in points.
    let lidLift: CGFloat
    let lidTurn: Double
    /// Light leaking out of the seam, 0 to 1.
    let glow: Double
    let seam: Color

    var body: some View {
        Canvas { ctx, size in
            let lidHeight = wrapping.height * 0.24
            let bodyRect = CGRect(x: (size.width - wrapping.width) / 2, y: size.height - wrapping.height + lidHeight,
                                  width: wrapping.width, height: wrapping.height - lidHeight)
            // The light spills out from behind the lid, so the halo goes under the box.
            if glow > 0 { drawHalo(ctx, bodyRect) }
            drawBody(ctx, bodyRect)
            if glow > 0 { drawSeam(ctx, bodyRect) }
            var lid = ctx
            lid.translateBy(x: bodyRect.midX, y: bodyRect.minY - lidLift)
            lid.rotate(by: .degrees(lidTurn))
            drawLid(lid, width: wrapping.width + 4, height: lidHeight)
        }
        .allowsHitTesting(false)
    }

    private func drawBody(_ ctx: GraphicsContext, _ rect: CGRect) {
        let box = Path(roundedRect: rect, cornerRadius: 2)
        ctx.fill(box, with: .color(wrapping.paper))
        var paper = ctx
        paper.clip(to: box)
        drawPattern(paper, rect)
        // Shade on the right, so it reads as a box rather than a tile.
        paper.fill(Path(CGRect(x: rect.maxX - rect.width * 0.28, y: rect.minY, width: rect.width * 0.28, height: rect.height)),
                   with: .color(Color.black.opacity(0.16)))
        let ribbon = CGRect(x: rect.midX - 4, y: rect.minY, width: 8, height: rect.height)
        paper.fill(Path(ribbon), with: .color(wrapping.ribbon))
        paper.fill(Path(CGRect(x: ribbon.maxX - 2.5, y: rect.minY, width: 2.5, height: rect.height)),
                   with: .color(Color.black.opacity(0.15)))
        drawTag(ctx, rect)
    }

    private func drawPattern(_ ctx: GraphicsContext, _ rect: CGRect) {
        switch wrapping.pattern {
        case .stripes:
            var x = rect.minX - rect.height
            while x < rect.maxX {
                var stripe = Path()
                stripe.move(to: CGPoint(x: x, y: rect.maxY))
                stripe.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                stripe.addLine(to: CGPoint(x: x + rect.height + 4, y: rect.minY))
                stripe.addLine(to: CGPoint(x: x + 4, y: rect.maxY))
                stripe.closeSubpath()
                ctx.fill(stripe, with: .color(wrapping.print))
                x += 10
            }
        case .stars:
            for row in 0..<4 {
                for col in 0..<4 {
                    let cx = rect.minX + 6 + CGFloat(col) * 12 + (row % 2 == 0 ? 0 : 6)
                    let cy = rect.minY + 7 + CGFloat(row) * 12
                    ctx.fill(starPath(center: CGPoint(x: cx, y: cy), outer: 2.8, inner: 1.2), with: .color(wrapping.print))
                }
            }
        case .dots:
            for row in 0..<4 {
                for col in 0..<6 {
                    let cx = rect.minX + 5 + CGFloat(col) * 10 + (row % 2 == 0 ? 0 : 5)
                    let cy = rect.minY + 6 + CGFloat(row) * 9
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - 1.6, y: cy - 1.6, width: 3.2, height: 3.2)), with: .color(wrapping.print))
                }
            }
        }
    }

    private func drawTag(_ ctx: GraphicsContext, _ rect: CGRect) {
        var string = Path()
        string.move(to: CGPoint(x: rect.midX + 4, y: rect.minY + 3))
        string.addLine(to: CGPoint(x: rect.maxX - 7, y: rect.minY + 10))
        ctx.stroke(string, with: .color(Color(hex: 0xD3D1C7)), lineWidth: 0.6)
        let tag = Path(roundedRect: CGRect(x: rect.maxX - 11, y: rect.minY + 9, width: 9, height: 6), cornerRadius: 1)
        ctx.fill(tag, with: .color(Color(hex: 0xF4EAD5)))
    }

    private func drawHalo(_ ctx: GraphicsContext, _ rect: CGRect) {
        let centre = CGPoint(x: rect.midX, y: rect.minY)
        let radius = rect.width * 0.75
        let light = Gradient(colors: [seam.opacity(0.8 * glow), seam.opacity(0)])
        let area = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
        ctx.fill(Path(ellipseIn: area),
                 with: .radialGradient(light, center: centre, startRadius: 0, endRadius: radius))
    }

    private func drawSeam(_ ctx: GraphicsContext, _ rect: CGRect) {
        ctx.fill(Path(CGRect(x: rect.minX, y: rect.minY - 1, width: rect.width, height: 2)), with: .color(seam.opacity(glow)))
    }

    private func drawLid(_ ctx: GraphicsContext, width: CGFloat, height: CGFloat) {
        let rect = CGRect(x: -width / 2, y: -height, width: width, height: height)
        let lid = Path(roundedRect: rect, cornerRadius: 2)
        ctx.fill(lid, with: .color(wrapping.paper))
        var paper = ctx
        paper.clip(to: lid)
        drawPattern(paper, rect)
        paper.fill(Path(CGRect(x: rect.minX, y: rect.maxY - 2, width: rect.width, height: 2)), with: .color(Color.black.opacity(0.18)))
        paper.fill(Path(CGRect(x: -4, y: rect.minY, width: 8, height: rect.height)), with: .color(wrapping.ribbon))
        drawBow(ctx, top: rect.minY)
    }

    private func drawBow(_ ctx: GraphicsContext, top: CGFloat) {
        let color = wrapping.ribbon
        for side in [-1.0, 1.0] as [CGFloat] {
            var loop = ctx
            loop.translateBy(x: side * 5.5, y: top - 3.5)
            loop.rotate(by: .degrees(Double(side) * -18))
            let shape = Path(ellipseIn: CGRect(x: -5.5, y: -3.8, width: 11, height: 7.6))
            loop.fill(shape, with: .color(color))
            loop.fill(Path(ellipseIn: CGRect(x: -2.5, y: -1.6, width: 5, height: 3.2)), with: .color(Color.black.opacity(0.18)))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: -2.8, y: top - 6, width: 5.6, height: 5.6)), with: .color(color))
    }
}

/// An opened present: while it opens, the box shakes, light leaks out, the lid flies and the
/// gift pops out; then the gift stays where the box was, its name on a dark pill.
private struct OpenedPresent: View {
    let gift: HolidayGift
    let wrapping: Wrapping
    let startedAt: Date?
    let still: Bool
    let featured: Bool
    let onSelect: () -> Void

    var body: some View {
        #if DEBUG
        // `MACRAZER_HOLIDAY_OPENING=0.6` draws every open box that far into its opening, for renders.
        if let text = ProcessInfo.processInfo.environment["MACRAZER_HOLIDAY_OPENING"], let t = Double(text) {
            OpeningFrame(gift: gift, wrapping: wrapping, t: t)
        } else {
            animated
        }
        #else
        animated
        #endif
    }

    @ViewBuilder
    private var animated: some View {
        if let startedAt, !still {
            // idle: only during the opening: `startedAt` is cleared just after it ends.
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                let t = timeline.date.timeIntervalSince(startedAt)
                if t < openingSeconds + 0.3 {
                    OpeningFrame(gift: gift, wrapping: wrapping, t: t)
                } else {
                    result
                }
            }
        } else {
            result
        }
    }

    private var result: some View {
        Button(action: onSelect) {
            VStack(spacing: 4) {
                GiftIcon(gift: gift, size: giftSize, rays: gift.rarity != .regular ? 1 : 0)
                NamePill(gift: gift)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(featured ? 1 : 0.92)
        .accessibilityLabel(gift.name)
        .accessibilityHint(gift.line)
    }
}

/// One moment of the opening, `t` seconds in: the box shakes three times, the lid flies off,
/// and the gift pops out, jumps up past full size and drops back into place with a bounce.
private struct OpeningFrame: View {
    let gift: HolidayGift
    let wrapping: Wrapping
    let t: Double
    private let lidRoom: CGFloat = 56
    private static let shakeEnd = 0.62, lidEnd = 0.82, popStart = 0.72

    var body: some View {
        let shaking = t < Self.shakeEnd
        let strength = min(1, t / Self.shakeEnd)
        let angle = shaking ? sin(t * 3 / Self.shakeEnd * 2 * .pi) * (3 + 7 * strength) : 0
        let lidProgress = CGFloat(max(0, min(1, (t - Self.shakeEnd) / (Self.lidEnd - Self.shakeEnd))))
        let glow = shaking ? 0.3 + 0.7 * strength : max(0, 1 - Double(lidProgress))
        let boxFade = t < Self.lidEnd ? 1 : max(0, 1 - (t - Self.lidEnd) / 0.18)
        let pop = Self.pop(max(0, min(1, (t - Self.popStart) / (openingSeconds - Self.popStart))),
                           raysAfter: gift.rarity == .regular ? 0 : 1)
        ZStack(alignment: .bottom) {
            // Room above the box for the lid to fly into.
            BoxArt(wrapping: wrapping, lidLift: lidProgress * 44, lidTurn: Double(lidProgress) * 28,
                   glow: glow, seam: seamColor)
                .frame(width: wrapping.width + 60, height: wrapping.height + 16 + lidRoom)
                .rotationEffect(.degrees(angle), anchor: .bottom)
                .opacity(boxFade)
            if t > Self.popStart {
                Confetti(progress: pop.burst)
                    .frame(width: 110, height: 96)
                    .offset(y: -18)
                VStack(spacing: 4) {
                    GiftIcon(gift: gift, size: giftSize, rays: pop.rays, spin: pop.burst * 40)
                        .scaleEffect(pop.scale, anchor: .bottom)
                        .offset(y: pop.lift)
                    NamePill(gift: gift).opacity(pop.label)
                }
            }
        }
    }

    private struct Pop {
        var scale: CGFloat
        var lift: CGFloat
        var rays: Double
        var label: Double
        var burst: Double
    }

    /// The pop, `p` from 0 to 1: up fast to 1.25 times the size, then down with a bounce.
    /// The rays fade to `raysAfter`, what the still gift keeps: full on a rare one.
    private static func pop(_ p: Double, raysAfter: Double) -> Pop {
        let up = 0.35
        let scale: Double
        let lift: Double
        if p < up {
            let k = p / up
            let ease = 1 - (1 - k) * (1 - k)
            scale = 0.3 + 0.95 * ease
            lift = -16 * ease
        } else {
            let k = (p - up) / (1 - up)
            // A spring settling back to its place: one big swing and a small one.
            let settle = exp(-4.5 * k) * cos(k * 2.6 * .pi)
            scale = 1 + 0.25 * settle
            lift = -16 * max(0, settle)
        }
        return Pop(scale: CGFloat(scale), lift: CGFloat(lift),
                   rays: p < up ? p / up : max(raysAfter, 1 - (p - up) * 1.6),
                   label: max(0, min(1, (p - 0.45) / 0.3)),
                   burst: min(1, p * 1.25))
    }

    /// White for a regular gift, cream for the golden mouse, gold for the chocolate.
    private var seamColor: Color {
        switch gift.rarity {
        case .regular: Color.white
        case .rare: Color(hex: 0xFFF1D0)
        case .veryRare: HolidayColor.paleGold
        }
    }
}

/// The gift itself, with rays behind it while it pops out, and for good on a rare one.
private struct GiftIcon: View {
    let gift: HolidayGift
    let size: CGFloat
    /// 0 to 1: how strong the rays are.
    let rays: Double
    /// How far the rays have turned, in degrees.
    var spin: Double = 0

    var body: some View {
        ZStack {
            if rays > 0 {
                Canvas { ctx, canvas in
                    let centre = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
                    let color = gift.rarity == .regular ? Color.white : HolidayColor.gold
                    for k in 0..<10 {
                        let a = Double(k) / 10 * 2 * .pi
                        var ray = Path()
                        ray.move(to: CGPoint(x: centre.x + cos(a) * size * 0.45, y: centre.y + sin(a) * size * 0.45))
                        ray.addLine(to: CGPoint(x: centre.x + cos(a) * size * 0.75, y: centre.y + sin(a) * size * 0.75))
                        ctx.stroke(ray, with: .color(color.opacity(0.9 * rays)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    }
                }
                .frame(width: size * 1.6, height: size * 1.6)
                .rotationEffect(.degrees(spin))
            }
            if gift.rarity != .regular {
                Circle()
                    .fill(RadialGradient(colors: [HolidayColor.paleGold.opacity(0.85), HolidayColor.gold.opacity(0)],
                                         center: .center, startRadius: 0, endRadius: size * 0.6))
                    .frame(width: size * 1.2, height: size * 1.2)
            }
            Text(gift.emoji).font(.system(size: size * 0.8))
        }
        .frame(width: size * 1.2, height: size * 1.2)
        .accessibilityHidden(true)
    }
}

/// A gift's name on a dark pill (a gold one for the rare gifts): never white on the snow.
private struct NamePill: View {
    let gift: HolidayGift

    var body: some View {
        Text(gift.name)
            .font(.system(size: 10, weight: .semibold))
            .lineLimit(1)
            // Its own width, wider than the box if it must: squeezed to the opening box's
            // width it showed cut off until the opening finished.
            .fixedSize()
            .foregroundStyle(gift.rarity == .regular ? Color.white : HolidayColor.ink)
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(gift.rarity == .regular ? AnyShapeStyle(stripFill.opacity(0.88)) : AnyShapeStyle(HolidayColor.paleGold),
                        in: Capsule())
            .accessibilityHidden(true)
    }
}

/// Confetti bursting up and drifting down as the gift pops out.
private struct Confetti: View {
    let progress: Double

    var body: some View {
        Canvas { ctx, size in
            var rng = SeededRandom(seed: 77)
            let colors = HolidayColor.lights
            let p = progress
            for k in 0..<22 {
                let angle: Double = -Double.pi / 2 + (rng.next() - 0.5) * 2.6
                let speed: Double = 34 + rng.next() * 26
                let dx: Double = cos(angle) * speed * p
                let dy: Double = sin(angle) * speed * p + 44 * p * p
                let x = size.width / 2 + CGFloat(dx)
                let y = size.height * 0.7 + CGFloat(dy)
                var piece = ctx
                piece.translateBy(x: x, y: y)
                piece.rotate(by: .degrees(rng.next() * 360 + p * 200))
                piece.fill(Path(CGRect(x: -1.6, y: -1, width: 3.2, height: 2)),
                           with: .color(colors[k % colors.count].opacity(max(0, 1 - p * 0.6))))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The strip under the scene: the gift picked out, what it is, and how rare. Before any is
/// open it says what to do. One height whatever it holds, room for a line that wraps.
private struct GiftStrip: View {
    enum Content {
        case gift(HolidayGift)
        case unopened
        /// Joined, but these open on this Mac's own picks: they won't show on the board.
        case offBoard(HolidayLeaderboard.PresentsOffBoard)
        case waiting
    }

    let content: Content
    private static let height: CGFloat = 52

    var body: some View {
        HStack(spacing: 9) {
            Text(emoji).font(.system(size: 20))
                .saturation(isGift ? 1 : 0.6)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white)
                Text(line).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)
            }
            Spacer(minLength: 4)
            if let badge {
                Text(badge)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(HolidayColor.ink)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(HolidayColor.paleGold, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
        .background(stripFill)
        .accessibilityElement(children: .combine)
    }

    private var isGift: Bool {
        if case .gift = content { return true }
        return false
    }

    private var emoji: String {
        switch content {
        case .gift(let gift): gift.emoji
        case .unopened, .offBoard, .waiting: "🎁"
        }
    }

    private var title: String {
        switch content {
        case .gift(let gift): gift.name
        case .unopened, .offBoard: "What's inside?"
        case .waiting: "Wrapped and waiting"
        }
    }

    private var line: String {
        switch content {
        case .gift(let gift): gift.line
        case .unopened: "Click a present to open it. Some are rare."
        case .offBoard(.onBreak): "The board is taking a break. Presents opened now won't show on it."
        case .offBoard(.macPicks): "These open on this Mac's own picks, so they won't show on the board."
        case .waiting: "They open on Christmas Day."
        }
    }

    private var badge: String? {
        guard case .gift(let gift) = content else { return nil }
        switch gift.rarity {
        case .regular: return nil
        case .rare: return "Rare"
        case .veryRare: return "Very rare"
        }
    }
}
