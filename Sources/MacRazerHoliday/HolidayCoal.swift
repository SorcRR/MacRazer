// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import SwiftUI

/// The night behind the coal, the same in light and dark like the presents' scene.
private let coalPanel = Color(hex: 0x121A2C)
private let coalText = Color(hex: 0xD5DCEA)

/// A grumpy lump of coal in a crooked Santa hat. Drawn once and still: nothing here moves.
struct HolidayCoalArt: View {
    /// The whole picture, snow and night sky included, or just the lump.
    let scene: Bool

    /// The drawing's own coordinates: 356 x 226 for the scene, and the part of it with the lump.
    private static let sceneFrame = CGRect(x: 0, y: 0, width: 356, height: 226)
    private static let lumpFrame = CGRect(x: 80, y: 18, width: 220, height: 192)

    private var frame: CGRect { scene ? Self.sceneFrame : Self.lumpFrame }

    var body: some View {
        Canvas { ctx, size in
            let scale = size.width / frame.width
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -frame.minX, y: -frame.minY)
            if scene { Self.drawNight(&ctx) }
            Self.drawLump(&ctx)
            if scene { Self.drawSnowInFront(&ctx) }
        }
        .aspectRatio(frame.width / frame.height, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private static func polygon(_ points: [(CGFloat, CGFloat)]) -> Path {
        Path { p in
            p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            p.closeSubpath()
        }
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }

    /// A bank of snow or hill: a wavy top edge from side to side, filled down to the bottom.
    private static func bank(from left: CGFloat, _ control: CGPoint, to middle: CGPoint, _ control2: CGPoint, right: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: left))
            p.addQuadCurve(to: middle, control: control)
            p.addQuadCurve(to: CGPoint(x: 356, y: right), control: control2)
            p.addLine(to: CGPoint(x: 356, y: 226))
            p.addLine(to: CGPoint(x: 0, y: 226))
            p.closeSubpath()
        }
    }

    private static func drawNight(_ ctx: inout GraphicsContext) {
        ctx.fill(Path(sceneFrame), with: .color(Color(hex: 0x16213A)))
        ctx.fill(bank(from: 130, CGPoint(x: 90, y: 96), to: CGPoint(x: 190, y: 124), CGPoint(x: 290, y: 152), right: 112),
                 with: .color(Color(hex: 0x24365A)))
        let flakes: [(CGFloat, CGFloat, CGFloat, Double)] = [
            (26, 40, 2.5, 0.9), (62, 92, 1.8, 0.6), (48, 150, 2.2, 0.8), (96, 28, 1.6, 0.7), (118, 66, 2, 0.5),
            (300, 38, 2.4, 0.9), (330, 96, 1.8, 0.7), (316, 140, 2.2, 0.6), (282, 18, 1.6, 0.6), (346, 58, 1.5, 0.5),
        ]
        for (x, y, r, opacity) in flakes { ctx.fill(dot(x, y, r, r), with: .color(.white.opacity(opacity))) }
        ctx.fill(bank(from: 184, CGPoint(x: 70, y: 166), to: CGPoint(x: 170, y: 182), CGPoint(x: 270, y: 198), right: 176),
                 with: .color(Color(hex: 0xE6EEF8)))
        ctx.fill(bank(from: 204, CGPoint(x: 110, y: 190), to: CGPoint(x: 220, y: 206), CGPoint(x: 330, y: 222), right: 200),
                 with: .color(.white))
        ctx.fill(dot(190, 196, 104, 11), with: .color(Color(hex: 0x9DB4D6)))
    }

    /// A drift over the foot of the lump, so it sits in the snow.
    private static func drawSnowInFront(_ ctx: inout GraphicsContext) {
        let drift = Path { p in
            p.move(to: CGPoint(x: 112, y: 200))
            p.addQuadCurve(to: CGPoint(x: 190, y: 199), control: CGPoint(x: 150, y: 188))
            p.addQuadCurve(to: CGPoint(x: 272, y: 198), control: CGPoint(x: 230, y: 210))
            p.addQuadCurve(to: CGPoint(x: 190, y: 212), control: CGPoint(x: 250, y: 212))
            p.addQuadCurve(to: CGPoint(x: 112, y: 200), control: CGPoint(x: 130, y: 212))
        }
        ctx.fill(drift, with: .color(.white))
    }

    private static func drawLump(_ ctx: inout GraphicsContext) {
        // Lit from the upper left: each facet its own flat grey.
        let facets: [(UInt32, [(CGFloat, CGFloat)])] = [
            (0x2C2C2A, [(92, 176), (104, 118), (142, 84), (198, 74), (250, 92), (284, 134), (290, 178), (262, 198), (118, 198)]),
            (0x55554F, [(104, 118), (142, 84), (198, 74), (176, 112), (128, 130)]),
            (0x444440, [(198, 74), (250, 92), (236, 124), (176, 112)]),
            (0x1D1D1B, [(250, 92), (284, 134), (290, 178), (252, 160), (236, 124)]),
            (0x3A3A37, [(92, 176), (104, 118), (128, 130), (122, 176), (118, 198)]),
            (0x141413, [(252, 160), (290, 178), (262, 198), (226, 198)]),
            (0x77776F, [(142, 84), (198, 74), (190, 88), (150, 98)]),
        ]
        for (color, points) in facets { ctx.fill(polygon(points), with: .color(Color(hex: color))) }

        let round = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round) }
        for (eye, pupil) in [(160.0, 163.0), (212.0, 209.0)] {
            ctx.fill(dot(eye, 142, 14, 15), with: .color(.white))
            ctx.fill(dot(pupil, 146, 6, 6), with: .color(HolidayColor.ink))
        }
        let brows = Path { p in
            p.move(to: CGPoint(x: 143, y: 124)); p.addLine(to: CGPoint(x: 176, y: 134))
            p.move(to: CGPoint(x: 229, y: 124)); p.addLine(to: CGPoint(x: 196, y: 134))
        }
        ctx.stroke(brows, with: .color(Color(hex: 0x0E0E0D)), style: round(7))
        let frown = Path { p in
            p.move(to: CGPoint(x: 170, y: 176))
            p.addQuadCurve(to: CGPoint(x: 204, y: 176), control: CGPoint(x: 187, y: 164))
        }
        ctx.stroke(frown, with: .color(Color(hex: 0xF1EFE8)), style: round(4))

        // The hat, its fold in shadow, the fur band and the bobble.
        let hat = Path { p in
            p.move(to: CGPoint(x: 140, y: 86))
            p.addQuadCurve(to: CGPoint(x: 204, y: 30), control: CGPoint(x: 150, y: 34))
            p.addQuadCurve(to: CGPoint(x: 268, y: 66), control: CGPoint(x: 248, y: 28))
            p.addQuadCurve(to: CGPoint(x: 228, y: 62), control: CGPoint(x: 242, y: 54))
            p.addLine(to: CGPoint(x: 238, y: 84))
            p.closeSubpath()
        }
        ctx.fill(hat, with: .color(HolidayColor.red))
        let fold = Path { p in
            p.move(to: CGPoint(x: 204, y: 30))
            p.addQuadCurve(to: CGPoint(x: 268, y: 66), control: CGPoint(x: 248, y: 28))
            p.addQuadCurve(to: CGPoint(x: 228, y: 62), control: CGPoint(x: 242, y: 54))
            p.addLine(to: CGPoint(x: 238, y: 84))
            p.addLine(to: CGPoint(x: 206, y: 82))
            p.addQuadCurve(to: CGPoint(x: 204, y: 30), control: CGPoint(x: 222, y: 52))
        }
        ctx.fill(fold, with: .color(HolidayColor.deepRed))
        let band = Path { p in
            p.move(to: CGPoint(x: 134, y: 92))
            p.addQuadCurve(to: CGPoint(x: 244, y: 88), control: CGPoint(x: 186, y: 66))
        }
        ctx.stroke(band, with: .color(.white), style: round(17))
        ctx.fill(dot(270, 72, 12, 12), with: .color(.white))
    }
}

/// Pill buttons for the dark panels here.
private struct CoalButton: ButtonStyle {
    let filled: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(filled ? HolidayColor.blush : Color(hex: 0xF4C3C3))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(filled ? AnyShapeStyle(HolidayColor.deepRed) : AnyShapeStyle(Color.clear), in: Capsule())
            .overlay { if !filled { Capsule().strokeBorder(HolidayColor.pink, lineWidth: 1) } }
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
            .contentShape(Capsule())
    }
}

/// "Santa left you some coal", in the popover: once, for a player taken off the Santa leaderboard.
/// It says what the catches looked like and doesn't call anyone a cheater: that's a guess, and it can be wrong.
/// Behind the app's own notices, like the other holiday ones.
public struct HolidayCoalNotice: View {
    @ObservedObject private var leaderboard = HolidayLeaderboard.shared

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HolidayCoalArt(scene: true)
            VStack(alignment: .leading, spacing: 7) {
                Text("Santa left you some coal").font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                Text("Your catches look like a script's work. It's a clever trick, but the leaderboard is for "
                     + "catches made by hand, so you're off it this season.")
                Text("The game still works on this Mac, and so does everything else in MacRazer.")
                HStack(spacing: 8) {
                    Button("Fair enough") { leaderboard.dismissCoalNotice() }.buttonStyle(CoalButton(filled: true))
                    Button("I caught them myself…") { HolidayAppeal.shared.open() }.buttonStyle(CoalButton(filled: false))
                }
                .padding(.top, 5)
            }
            .font(.system(size: 12)).foregroundStyle(coalText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
        }
        .frame(maxWidth: 380)
        .background(coalPanel)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .frame(maxWidth: .infinity)
    }
}

/// On the leaderboard page, where Join or your own row would be.
struct HolidayKickedCard: View {
    let kick: HolidayKick
    @ObservedObject private var appeal = HolidayAppeal.shared

    var body: some View {
        HStack(spacing: 12) {
            if kick.coal { HolidayCoalArt(scene: false).frame(width: 76) }
            VStack(alignment: .leading, spacing: 4) {
                Text(kick.coal ? "You got coal this season" : "You're off this season's board")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text("Joining is closed for this Mac until next December. Your catches still count here.")
                    .font(.system(size: 11)).foregroundStyle(coalText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("I caught them myself…") { appeal.open() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(HolidayColor.pink)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(coalPanel, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

/// "I caught them myself…": a message to me from a kicked player. Goes only when they press Send,
/// through the Worker's holiday feedback route, which emails it.
@MainActor
public final class HolidayAppeal: ObservableObject {
    public static let shared = HolidayAppeal(holiday: .shared, leaderboard: .shared)

    public enum SendState: Equatable, Sendable { case idle, sending, failed(busy: Bool), sent }
    public typealias Send = (URLRequest) async throws -> (Data, URLResponse)

    /// The message form is showing.
    @Published public private(set) var isOpen = false
    @Published public var note = "" {
        didSet { if note.count > HolidayWrapUp.maxAnswer { note = String(note.prefix(HolidayWrapUp.maxAnswer)) } }
    }
    @Published public var replyEmail = "" {
        didSet { if replyEmail.count > HolidayWrapUp.maxEmail { replyEmail = String(replyEmail.prefix(HolidayWrapUp.maxEmail)) } }
    }
    @Published public private(set) var sendState: SendState = .idle

    private let holiday: Holiday
    private let leaderboard: HolidayLeaderboard
    private var base: URL?
    private var send: Send?
    private var appVersion = ""
    public private(set) var contactEmail = "contact@macrazer.com"

    init(holiday: Holiday, leaderboard: HolidayLeaderboard) {
        self.holiday = holiday
        self.leaderboard = leaderboard
    }

    public func configure(base: URL?, appVersion: String, contactEmail: String, send: @escaping Send) {
        self.base = base
        self.appVersion = appVersion
        self.contactEmail = contactEmail
        self.send = send
    }

    /// Opens the form. A message half written is still there; one that went makes room for another.
    public func open() {
        if sendState == .sent {
            note = ""
            sendState = .idle
        }
        isOpen = true
    }

    public func close() { isOpen = false }

    /// The popover closed. A message half written waits for the next time, also after a trip to
    /// Mail; the thank-you, or a form with nothing left to appeal, doesn't come back.
    func popoverClosed() {
        if sendState == .sent || leaderboard.kick == nil { close() }
    }

    public var emailProblem: String? {
        let email = replyEmail.trimmingCharacters(in: .whitespaces)
        guard !email.isEmpty, email.range(of: HolidayWrapUp.emailPattern, options: .regularExpression) == nil else { return nil }
        return "That email address doesn't look right."
    }

    public var canSend: Bool { sendState != .sending && emailProblem == nil && message != nil }

    private var message: String? { HolidayWrapUp.cleaned(note, units: HolidayWrapUp.maxAnswer, multiline: true) }

    public func sendNote() async {
        guard canSend, let body = body() else { return }
        guard let base, let send else { sendState = .failed(busy: false); return }
        sendState = .sending
        var request = URLRequest(url: base.appendingPathComponent("v1/holiday-feedback"))
        // Emailed on the way, which can be slow, like the wrap-up's note.
        request.timeoutInterval = 30
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = body
        do {
            let (_, response) = try await send(request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200..<300:
                sendState = .sent
                // Answered: the notice has done its job.
                leaderboard.dismissCoalNotice()
            case 429: sendState = .failed(busy: true)
            default: sendState = .failed(busy: false)
            }
        } catch {
            sendState = .failed(busy: false)
        }
    }

    /// `HolidayFeedback` in the Worker's src/holiday-feedback.ts, with `appeal`.
    func body() -> Data? {
        guard let message else { return nil }
        var json: [String: Any] = ["schema": 1, "season": holiday.storageYear ?? 0, "appVersion": appVersion, "appeal": message]
        if let name = leaderboard.kick?.name.flatMap({ HolidayWrapUp.cleaned($0, units: HolidayWrapUp.maxName, multiline: false) }) {
            json["name"] = name
        }
        if let email = HolidayWrapUp.cleaned(replyEmail, units: HolidayWrapUp.maxEmail, multiline: false) { json["replyEmail"] = email }
        return try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
    }

    /// The same words in an email, for when the Worker can't be reached.
    public var mailURL: URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = contactEmail
        let name = leaderboard.kick?.name.map { "Board name: \($0)\n\n" } ?? ""
        parts.queryItems = [URLQueryItem(name: "subject", value: "I caught them myself"),
                            URLQueryItem(name: "body", value: name + (message ?? ""))]
        return parts.url
    }

    /// For still renders: the form open in one of its states, nothing sent.
    public func preview(_ state: SendState, note: String) {
        self.note = note
        sendState = state
        isOpen = true
    }
}

/// The message form, over a dimmed popover.
struct HolidayAppealForm: View {
    @ObservedObject var model: HolidayAppeal
    @ObservedObject private var leaderboard = HolidayLeaderboard.shared
    @FocusState private var writing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.sendState == .sent { thanks } else { form }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .foregroundStyle(coalText)
        // The shadow on the panel alone: on the whole form, the text casts one too.
        .background { RoundedRectangle(cornerRadius: 14).fill(coalPanel).shadow(color: .black.opacity(0.4), radius: 18, y: 8) }
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.18), lineWidth: 1) }
        // The panel is dark on every theme, so its fields and controls are too.
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder
    private var form: some View {
        Text("Tell me what happened").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
        Text(leaderboard.kick?.name.map { "If I got this wrong, I'll let you back on the board. Your name there, \($0), goes with the message." }
             ?? "If I got this wrong, I'll let you back on the board. Tell me the name you played under.")
            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        label("Your message")
        TextEditor(text: $model.note)
            .font(.system(size: 13)).foregroundStyle(.white)
            .scrollContentBackground(.hidden)
            .frame(height: 84)
            .padding(5)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            .focused($writing)
            .accessibilityLabel("Your message")
        label("Your email, if you'd like an answer")
        TextField("Optional", text: $model.replyEmail)
            .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(.white)
            .padding(.horizontal, 8).frame(height: 28)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            .accessibilityLabel("Your email, if you'd like an answer")
        if let problem = model.emailProblem {
            Text(problem).font(.system(size: 11)).foregroundStyle(HolidayColor.pink)
        }
        if case .failed(let busy) = model.sendState { failure(busy: busy) }
        HStack(spacing: 8) {
            Button("Send to Zsolt") { Task { await model.sendNote() } }
                .buttonStyle(CoalButton(filled: true)).disabled(!model.canSend)
            Button("Cancel") { model.close() }
                .buttonStyle(CoalButton(filled: false)).keyboardShortcut(.cancelAction)
            if model.sendState == .sending { ProgressView().controlSize(.small).accessibilityLabel("Sending") }
        }
        .padding(.top, 4)
        .onAppear { writing = true }
    }

    @ViewBuilder
    private var thanks: some View {
        Text("Thanks for telling me").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
        Text("Your message is on its way. I read every one myself. If I got it wrong, I'll put you back on the board.")
            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        Button("Close") { model.close() }
            .buttonStyle(CoalButton(filled: true)).keyboardShortcut(.cancelAction)
            .padding(.top, 4)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).accessibilityHidden(true)
    }

    private func failure(busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(busy ? "Lots of messages today. Try again tomorrow, or email me at \(model.contactEmail)."
                      : "It couldn't be sent. Check your connection and try again, or email me at \(model.contactEmail).")
                .font(.system(size: 11)).foregroundStyle(HolidayColor.pink)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open in Mail") { if let mail = model.mailURL { NSWorkspace.shared.open(mail) } }
                .controlSize(.small).disabled(model.mailURL == nil)
        }
    }
}

private struct HolidayAppealModal: ViewModifier {
    @ObservedObject private var model = HolidayAppeal.shared
    @ObservedObject private var leaderboard = HolidayLeaderboard.shared

    /// Gone with the kick or the season, so it can't stay over a popover with nothing to appeal.
    private var showing: Bool { model.isOpen && leaderboard.isAvailable && leaderboard.kick != nil }

    func body(content: Content) -> some View {
        content
            // Out of reach of the pointer, the keyboard and VoiceOver while the form is up.
            .disabled(showing)
            .accessibilityHidden(showing)
            .overlay {
                if showing {
                    ZStack {
                        Color.black.opacity(0.55).ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture {}
                        HolidayAppealForm(model: model)
                    }
                }
            }
            .onDisappear { model.popoverClosed() }
    }
}

extension View {
    /// The message form behind "I caught them myself…", over the whole popover.
    public func holidayAppealModal() -> some View { modifier(HolidayAppealModal()) }
}
