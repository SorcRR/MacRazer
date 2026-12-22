// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    /// Posted on the main thread after the user links, unlinks or answers, so an open Mice page
    /// reads the store again.
    static let mouseLinksChanged = Notification.Name("MacRazer.mouseLinksChanged")
}

/// How the prompt and the Mice page name a connection.
extension MouseLinkConnection {
    /// "A … just connected ___".
    var connectedPhrase: String {
        switch self {
        case .wired: return "by cable"
        case .dongle: return "through its dongle"
        case .bluetooth: return "over Bluetooth"
        }
    }

    /// "You have settings for one ___".
    var settingsPhrase: String {
        switch self {
        case .wired: return "on its cable"
        case .dongle: return "on its dongle"
        case .bluetooth: return "over Bluetooth"
        }
    }

    /// The chip's name.
    var label: String {
        switch self {
        case .wired: return "Cable"
        case .dongle: return "Dongle"
        case .bluetooth: return "Bluetooth"
        }
    }

    var symbol: String {
        switch self {
        case .wired: return "cable.connector"
        case .dongle: return "dot.radiowaves.left.and.right"
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        }
    }

    /// "Keep the ___ settings".
    var keepNoun: String {
        switch self {
        case .wired: return "cable's"
        case .dongle: return "dongle's"
        case .bluetooth: return "Bluetooth"
        }
    }
}

/// One "Is this the same mouse?" question, ready to show.
struct MouseLinkQuestion: Equatable {
    /// The key that just connected. Never shown.
    let key: String
    let model: String
    let connection: MouseLinkConnection
    let candidates: [MouseLinkResolver.Candidate]
    /// The connected key has settings of its own, so "Same mouse" asks which set to keep.
    let hasOwnSettings: Bool

    static func phrase(_ types: [MouseLinkConnection]) -> String {
        ListFormatter.english(types.sorted().map(\.settingsPhrase))
    }

    static func keepLabel(_ types: [MouseLinkConnection]) -> String {
        let sorted = types.sorted()
        if sorted.count == 1 { return "Keep the \(sorted[0].keepNoun) settings" }
        return "Keep the \(ListFormatter.english(sorted.map { $0.label.lowercased() })) settings"
            .replacingOccurrences(of: "bluetooth", with: "Bluetooth")
    }

    var body: String {
        let lead = "A \(model) just connected \(connection.connectedPhrase)."
        if candidates.count == 1 {
            let where_ = Self.phrase(candidates[0].connections.map(\.connection))
            return "\(lead) You have settings for one \(where_). If it's the same mouse, MacRazer can use those settings here too."
        }
        return "\(lead) You have settings for more than one. If it's one of them, pick it, and MacRazer uses its settings here too."
    }
}

/// Asks once whether a mouse that connected under a new key is one MacRazer already has
/// settings for, on another connection (`MouseLinkResolver`). Brings the window up when the
/// mouse connects, without taking focus, and holds it while the screen is locked or asleep,
/// while a device test runs, and while another question is on screen. Nothing runs on a timer:
/// each of those ending is a notification that looks again.
@MainActor
final class MouseLinkPrompter {
    private let controller: MouseController
    private let store: MouseLinkStore
    /// Something the question must not cover or interrupt: any of the app's other windows,
    /// the popover, the menu.
    var isBusy: () -> Bool = { false }
    /// Called a turn after the question's window closes, once it no longer counts as open.
    var onClosed: (() -> Void)?
    private lazy var window = MouseLinkPromptWindowController(
        onAnswer: { [weak self] question, answer in self?.answered(question, answer) },
        onClosed: { [weak self] in
            self?.onClosed?()
            self?.lookSoon()
        })
    /// The keys asked about this launch, answered or not. "Not now" asks again next launch.
    private(set) var askedThisLaunch: Set<String> = []
    /// Keys unlinked or forgotten in Settings while connected: asked again at their next
    /// connection, not straight away. Cleared when the mouse goes or another key connects.
    private var heldUntilReconnect: Set<String> = []
    /// The latest connected key that may need asking.
    private var pending: MouseSighting?
    private var cancellables: Set<AnyCancellable> = []
    /// Kept for the app's life, like the prompter itself.
    private var observers: [NSObjectProtocol] = []

    init(controller: MouseController, store: MouseLinkStore = MouseLinkStore()) {
        self.controller = controller
        self.store = store
    }

    var promptWindow: AppWindowPresenter { window }

    func start() {
        controller.$linkSighting
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] sighting in
                guard let self else { return }
                // The question on screen is about a key that just changed (its serial read
                // late): its answer would land on a key that's gone. Ask about the new one.
                if let asked = self.window.questionKey, let sighting, sighting.key != asked {
                    self.window.close()
                    self.askedThisLaunch.remove(asked)
                }
                if sighting.map({ self.heldUntilReconnect.contains($0.key) }) != true {
                    self.heldUntilReconnect = []
                }
                if sighting?.settled == true {
                    self.pending = sighting
                } else if sighting?.key != self.pending?.key {
                    // Another mouse, or none. The same key read again without its serial
                    // keeps its place in line.
                    self.pending = nil
                }
                self.lookSoon()
            }.store(in: &cancellables)
        controller.$deviceTestActive
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.lookSoon() }
            .store(in: &cancellables)
        // Any of the app's windows closing may be what held the question back.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookSoon() }
            })
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        for (center, name) in [(workspace, NSWorkspace.sessionDidBecomeActiveNotification),
                               (workspace, NSWorkspace.screensDidWakeNotification),
                               (distributed as NotificationCenter, Notification.Name("com.apple.screenIsUnlocked"))] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookSoon() }
            }
            observers.append(token)
        }
    }

    /// Something that held the question back may have ended. A turn later: a window closing
    /// still counts as on screen while it closes.
    func lookSoon() {
        DispatchQueue.main.async { [weak self] in self?.lookNow() }
    }

    private func lookNow() {
        guard let sighting = pending, let connection = sighting.connection else { return }
        guard !window.isVisible, !controller.deviceTestActive, !isBusy(), !Self.sessionIsAway() else { return }
        let decision = MouseLinkResolver.decide(
            key: sighting.key, connection: connection, model: sighting.model, data: store.load(),
            hasSettings: { MouseLinkStore.hasUserSettings($0) },
            askedThisLaunch: askedThisLaunch.union(heldUntilReconnect))
        pending = nil
        guard case .ask(let candidates) = decision, let model = sighting.model else { return }
        askedThisLaunch.insert(sighting.key)
        window.show(MouseLinkQuestion(key: sighting.key, model: model, connection: connection,
                                      candidates: candidates,
                                      hasOwnSettings: MouseLinkStore.hasUserSettings(sighting.key)))
    }

    /// The user unlinked or forgot an answer in Settings: the question waits for the key's
    /// next connection, as the page says.
    func noteHandledInSettings(_ keys: [String]) {
        askedThisLaunch.subtract(keys)
        heldUntilReconnect.formUnion(Self.held(keys, connected: controller.linkSighting?.key))
    }

    /// Of the keys handled in Settings, the ones held until they reconnect: only the key
    /// connected now. A key not connected is asked about at its next connection, which is
    /// that very sighting, so holding it would skip that question.
    nonisolated static func held(_ keys: [String], connected: String?) -> Set<String> {
        guard let connected, keys.contains(connected) else { return [] }
        return [connected]
    }

    enum Answer: Equatable {
        /// The same mouse as `candidate`. `keepOwn`: use the connected key's settings.
        case same(candidate: String, keepOwn: Bool)
        case different
    }

    private func answered(_ question: MouseLinkQuestion, _ answer: Answer) {
        let now = Date()
        store.update { data in
            // Rekeyed since it was asked (a late serial): the key is gone, so is the question.
            guard data.seen[question.key] != nil else { return }
            switch answer {
            case .same(let candidate, let keepOwn):
                let primary = keepOwn ? question.key : data.resolve(candidate)
                data.link(question.key, with: candidate, primary: primary, at: now)
            case .different:
                for candidate in question.candidates { data.markDifferent(question.key, from: candidate.key, at: now) }
            }
        }
        controller.mouseLinksChanged()
        NotificationCenter.default.post(name: .mouseLinksChanged, object: nil)
    }

    /// The screen is locked, asleep, or another user has the session: nobody would see it.
    static func sessionIsAway() -> Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return true }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if session["CGSSessionScreenIsLocked"] as? Bool == true { return true }
        return session[kCGSessionOnConsoleKey as String] as? Bool == false
    }
}

/// The question's window. Opened by the app, never by a click, so it doesn't take focus.
@MainActor
final class MouseLinkPromptWindowController: NSObject, AppWindowPresenter, NSWindowDelegate {
    private let onAnswer: (MouseLinkQuestion, MouseLinkPrompter.Answer) -> Void
    private let onClosed: () -> Void
    private var window: NSWindow?

    init(onAnswer: @escaping (MouseLinkQuestion, MouseLinkPrompter.Answer) -> Void, onClosed: @escaping () -> Void) {
        self.onAnswer = onAnswer
        self.onClosed = onClosed
    }

    var isVisible: Bool { window?.isVisible ?? false }
    /// The key the question on screen is about, nil when none is.
    private(set) var questionKey: String?

    func show() { window?.orderFrontRegardless() }

    func close() { window?.close() }

    func show(_ question: MouseLinkQuestion) {
        window?.delegate = nil
        window?.close()
        let controller = WindowHostingController(rootView: MouseLinkPromptView(
            question: question,
            onAnswer: { [weak self] answer in
                self?.onAnswer(question, answer)
                self?.window?.close()
            },
            onNotNow: { [weak self] in self?.window?.close() }))
        controller.sizingOptions = [.preferredContentSize]
        let w = NSWindow(contentViewController: controller)
        w.title = "Same Mouse?"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        AppearanceSettings.shared.track(w)
        w.delegate = self
        w.center()
        window = w
        questionKey = question.key
        w.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        questionKey = nil
        DispatchQueue.main.async { [weak self] in self?.onClosed() }
    }
}

/// "Is this the same mouse?", then, when both sides have settings, which set to keep.
struct MouseLinkPromptView: View {
    let question: MouseLinkQuestion
    var onAnswer: (MouseLinkPrompter.Answer) -> Void
    var onNotNow: () -> Void
    @State private var picked: String?
    /// The candidate chosen, waiting for which settings to keep.
    @State var choosingFor: String?

    init(question: MouseLinkQuestion, choosingFor: String? = nil,
         onAnswer: @escaping (MouseLinkPrompter.Answer) -> Void, onNotNow: @escaping () -> Void) {
        self.question = question
        self.onAnswer = onAnswer
        self.onNotNow = onNotNow
        _choosingFor = State(initialValue: choosingFor)
        _picked = State(initialValue: question.candidates.count == 1 ? question.candidates[0].key : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            if let candidate = choosingFor.flatMap({ key in question.candidates.first { $0.key == key } }) {
                keepBody(candidate)
            } else {
                askBody
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.razerGreen, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            Text(choosingFor == nil ? "Is this the same mouse?" : "Which settings should it use?")
                .font(.system(size: 17, weight: .semibold))
        }
    }

    private var askBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(question.body)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            if question.candidates.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(question.candidates, id: \.key) { candidate in
                        candidateRow(candidate)
                    }
                }
            }
            Text("You can change this later in Settings, Mice.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Not Now", action: onNotNow)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Different mouse") { onAnswer(.different) }
                // Not the default action: the window opens on its own, and Return pressed for
                // something else shouldn't answer it.
                Button("Same mouse") { same() }
                    .buttonStyle(RazerProminentButtonStyle())
                    .disabled(picked == nil)
            }
        }
    }

    private func candidateRow(_ candidate: MouseLinkResolver.Candidate) -> some View {
        let on = picked == candidate.key
        return Button { picked = candidate.key } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(on ? Color.razerGreenText : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("The one \(MouseLinkQuestion.phrase(candidate.connections.map(\.connection)))")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("Last seen \(MouseLinksPage.lastSeenText(candidate.connections.map(\.lastSeen).max()))")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.primary.opacity(on ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func same() {
        guard let picked else { return }
        if question.hasOwnSettings {
            choosingFor = picked
        } else {
            onAnswer(.same(candidate: picked, keepOwn: false))
        }
    }

    private func keepBody(_ candidate: MouseLinkResolver.Candidate) -> some View {
        let theirs = candidate.connections.map(\.connection)
        return VStack(alignment: .leading, spacing: 14) {
            Text("This mouse has its own settings \(question.connection.connectedPhrase) too. Pick the set to use on every connection.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            Text("The other set is kept. It comes back if you unlink the mouse in Settings, Mice.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // One above the other: side by side, the longer labels wrap.
            HStack(alignment: .bottom, spacing: 10) {
                Button("Back") { choosingFor = nil }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Button(MouseLinkQuestion.keepLabel(theirs)) {
                        onAnswer(.same(candidate: candidate.key, keepOwn: false))
                    }
                    .buttonStyle(RazerProminentButtonStyle())
                    Button(MouseLinkQuestion.keepLabel([question.connection])) {
                        onAnswer(.same(candidate: candidate.key, keepOwn: true))
                    }
                }
                .fixedSize()
            }
        }
    }
}
