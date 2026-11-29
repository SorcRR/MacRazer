// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import SwiftUI

/// Asks someone whose mouse could use a report to run the device test: one that isn't on the
/// verified list, one that is only partly verified, or one verified on this link whose other
/// ways of connecting still need a test. Opened by the app when such a mouse connects; see
/// `SupportPromptPolicy` for how often.
struct SupportPromptView: View {
    let mouse: UnsupportedMouse
    /// The one check-up ask for a fully supported mouse (`CheckupPolicy`), not a request for
    /// a report.
    var checkup = false
    /// The "test again" ask for a mouse reported from an older version
    /// (`SupportPromptPolicy.wantsRetest`), with `version` the one just released.
    var retest = false
    var version = ""
    var onRunTest: () -> Void
    var onNotNow: () -> Void
    var onDontAsk: () -> Void
    /// Looked up once: the body reads both several times per render.
    private let ask: RazerDevices.LinkAsk
    private var support: RazerDevices.LinkSupport { ask.support }
    private var links: [RazerDevices.LinkToTest] { ask.links }
    private var nothingToRunHere: Bool { ask.nothingToRunHere }
    /// The "test again" wording only where there's a test to run here, as the policy asks.
    private var showsRetest: Bool { retest && !checkup && mouse.canControl && !nothingToRunHere }

    init(mouse: UnsupportedMouse, checkup: Bool = false, retest: Bool = false, version: String = "",
         onRunTest: @escaping () -> Void, onNotNow: @escaping () -> Void, onDontAsk: @escaping () -> Void) {
        self.mouse = mouse
        self.checkup = checkup
        self.retest = retest
        self.version = version
        self.onRunTest = onRunTest
        self.onNotNow = onNotNow
        self.onDontAsk = onDontAsk
        ask = RazerDevices.ask(pid: mouse.pid)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            if showsRetest {
                Text(Self.retestLead(version: version))
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if checkup {
                checkupBody
            } else if !mouse.canControl {
                needsAccessBody
            } else {
                switch support {
                case .full: otherLinksBody
                case _ where nothingToRunHere: elsewhereBody
                // Only what a test here can confirm: the rest is in the link cards' asks.
                case .partly(let works, _): partlyBody(works: works, missing: ask.here)
                case .unknown: readyBody
                }
            }
            if checkup {
                checkupButtons
            } else {
                askButtons
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    /// Asked once, so there's nothing to turn off: No Thanks is the whole answer.
    private var checkupButtons: some View {
        HStack(spacing: 10) {
            Spacer()
            Button("No Thanks", action: onNotNow)
                .keyboardShortcut(.cancelAction)
            // Not the default action, like Run the Test: the window opens on its own.
            Button("Run Check-up", action: onRunTest)
                .buttonStyle(RazerProminentButtonStyle())
        }
    }

    private var checkupBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MacRazer fully supports this mouse. A quick check-up confirms that everything works on your Mac too, and the report helps catch anything a firmware update breaks.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                point("clock", "About 2 minutes. You click a few buttons when asked.")
                point("eye", "You see the full report before anything is sent.")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var askButtons: some View {
        HStack(spacing: 10) {
            Button("Don't ask for this mouse", action: onDontAsk)
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
            if mouse.canControl && nothingToRunHere {
                // Nothing to run on this link. Got It ends the ask, like "Don't ask", but
                // reads as the answer to a note rather than a refusal.
                Button("Got It", action: onDontAsk)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(RazerProminentButtonStyle())
            } else {
                Button("Not Now", action: onNotNow)
                    .keyboardShortcut(.cancelAction)
                // Not the default action: the window opens on its own, and Return pressed for
                // something else shouldn't start a test.
                Button(mouse.canControl ? "Run the Test" : "Get Started", action: onRunTest)
                    .buttonStyle(RazerProminentButtonStyle())
            }
        }
    }

    /// The first line of the "test again" window.
    static func retestLead(version: String) -> String {
        "Thanks for testing this mouse before. MacRazer \(version) is out, and your mouse may work better now. A new test shows what changed."
    }

    private var title: String {
        if checkup { return "Check that everything works" }
        if showsRetest { return "Test your mouse again" }
        guard mouse.canControl else { return "We found a new Razer mouse" }
        if nothingToRunHere {
            return links.count > 1 ? "Test your mouse's other connections" : "Test your mouse's other connection"
        }
        switch support {
        case .full, .partly: return "Help finish support for your mouse"
        case .unknown: return "Help us support your mouse"
        }
    }

    /// The popover card for one mouse: its title and line, for the same three cases as the
    /// window, and whether there's a test to run on this link. Worked out once per render.
    struct Card {
        let pid: Int
        let title: String
        let detail: String
        /// Fully supported here, so the card only points at another link.
        let otherLinksOnly: Bool
    }

    /// `retest` gives the "test again" wording for a mouse reported from an older version.
    static func card(pid: Int, retest: Bool = false, version: String = "") -> Card {
        let ask = RazerDevices.ask(pid: pid)
        let text = retest && !ask.nothingToRunHere ? retestCardText(version: version) : cardText(ask)
        return Card(pid: pid, title: text.title, detail: text.detail, otherLinksOnly: ask.nothingToRunHere)
    }

    static func retestCardText(version: String) -> (title: String, detail: String) {
        ("Test your mouse again", "MacRazer \(version) is out. A new test shows whether this mouse works better now.")
    }

    static func cardText(pid: Int) -> (title: String, detail: String) {
        cardText(RazerDevices.ask(pid: pid))
    }

    private static func cardText(_ ask: RazerDevices.LinkAsk) -> (title: String, detail: String) {
        if ask.nothingToRunHere {
            return (ask.links.count > 1 ? "Test its other connections" : "Test its other connection",
                    linkSummary(ask.links))
        }
        switch ask.support {
        case .full, .partly:
            let missing = ask.here
            return ("Help finish support for this mouse",
                    "\(DeviceTestView.list(missing)) still \(missing.count == 1 ? "needs" : "need") testing. A short test checks just that.")
        case .unknown:
            return ("Help us support this mouse", "A 2-minute test shows us what it can do. You review the report before it's sent.")
        }
    }

    /// One line naming the links still to test, for the card.
    static func linkSummary(_ links: [RazerDevices.LinkToTest]) -> String {
        guard !links.isEmpty else { return "Verified on this connection." }
        let names = links.map { link -> String in
            switch link.connection {
            case .wired: return "its cable"
            case .wirelessDongle: return "its dongle"
            case .bluetooth: return "Bluetooth"
            }
        }
        let joined = names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return "Verified on this connection. If your mouse also uses \(joined), a test there helps."
    }

    private var otherLinksBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MacRazer fully supports this mouse over \(connectionPhrase). Other ways it connects show up to MacRazer as a different mouse, so each needs its own test.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            linkCards
        }
    }

    /// Partly supported here, but what's missing needs another link's test.
    private var elsewhereBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Over \(connectionPhrase) MacRazer can't check \(DeviceTestView.list(ask.elsewhere).lowercased()) yet, because the test there only reads. Other ways it connects show up to MacRazer as a different mouse, so each needs its own test.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            linkCards
        }
    }

    private func partlyBody(works: [RazerFeature], missing: [RazerFeature]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("MacRazer already supports part of this mouse. A short test checks only what's missing.")
                VStack(alignment: .leading, spacing: 4) {
                    labelled("Already works", DeviceTestView.list(works), color: .razerGreenText)
                    labelled("Still needs testing", DeviceTestView.list(missing), color: .batteryMid)
                }
            }
            .font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
            linkCards
            VStack(alignment: .leading, spacing: 8) {
                point("clock", "About a minute. You click a few buttons when asked.")
                point("eye", "You see the full report before anything is sent.")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    /// One note per other link still worth a test, worded as the device test words them.
    @ViewBuilder private var linkCards: some View {
        ForEach(links, id: \.connection) { link in
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: link.connection == .bluetooth ? "dot.radiowaves.left.and.right" : "cable.connector")
                    .foregroundStyle(Color.razerGreenText)
                    .frame(width: 16)
                Text(DeviceTestView.linkText(link, from: RazerDevices.connection(pid: mouse.pid))).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func labelled(_ label: String, _ value: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).foregroundStyle(color).multilineTextAlignment(.trailing)
        }
        .font(.system(size: 12))
    }

    /// "the 2.4 GHz dongle", "its cable", "Bluetooth".
    private var connectionPhrase: String {
        switch RazerDevices.connection(pid: mouse.pid) {
        case .wired?: return "its cable"
        case .wirelessDongle?: return "the 2.4 GHz dongle"
        case .bluetooth?: return "Bluetooth"
        case nil: return "this connection"
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(Color.razerGreenBright.opacity(0.20))
                Image(systemName: "computermouse.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Color.razerGreenBright)
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                HStack(spacing: 6) {
                    Text(mouse.name).font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(connectionLabel)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.razerGreenText)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(Color.razerGreenText.opacity(0.15), in: Capsule())
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// The popover's chip wording.
    private var connectionLabel: String {
        RazerDevices.connection(pid: mouse.pid)?.label ?? RazerConnection.unknownLabel
    }

    private var readyBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("MacRazer doesn't fully support this mouse yet. Some controls may work, others are a best guess.")
                Text("A short test checks what it can do and sends the results to us, so the next release can support it properly.")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                point("clock", "About 2 minutes. You click a few buttons when asked.")
                point("checkmark.shield", "Only mouse details. No personal data, nothing typed.")
                point("eye", "You see the full report before anything is sent.")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var needsAccessBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("MacRazer can't control this mouse yet. A short test tells us what it needs, and it starts with one permission.")
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                step(1, "Allow Input Monitoring", "Needed to talk to the mouse. System Settings opens for you.",
                     current: true)
                step(2, "Run the test", "About 2 minutes. You review the report before sending.", current: false)
            }
        }
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        // A fixed icon column: the symbols differ in width, and Label would let the text shift.
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Color.razerGreenText)
                .frame(width: 16)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }

    private func step(_ number: Int, _ title: String, _ detail: String, current: Bool) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(current ? Color.onRazerGreen : .secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(current ? Color.razerGreen : Color.clear))
                .overlay(Circle().strokeBorder(current ? Color.clear : Color.secondary.opacity(0.5), lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(current ? .primary : .secondary)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.primary.opacity(current ? 0.05 : 0.03), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Hosts `SupportPromptView`. Opened by the app, never by a click, so it doesn't take focus.
@MainActor
final class SupportPromptWindowController: NSObject, AppWindowPresenter, NSWindowDelegate {
    private let prompt: SupportPrompt
    /// True when the run starts from the check-up ask.
    private let onRunTest: (_ checkup: Bool) -> Void
    /// Called a turn after the window closes, once it no longer counts as open.
    private let onClosed: () -> Void
    private var window: NSWindow?

    init(prompt: SupportPrompt, onRunTest: @escaping (_ checkup: Bool) -> Void, onClosed: @escaping () -> Void) {
        self.prompt = prompt
        self.onRunTest = onRunTest
        self.onClosed = onClosed
    }

    var isVisible: Bool { window?.isVisible ?? false }

    /// Brings back a window already built. There is nothing to show before `show(for:)`, which
    /// is how the app opens it.
    func show() { window?.makeKeyAndOrderFront(nil) }

    func show(for mouse: UnsupportedMouse, checkup: Bool = false) {
        // Rebuilt each time: the mouse, and with it the whole message, can differ.
        window?.delegate = nil
        window?.close()
        // As the view words it: without Input Monitoring it leads with the permission.
        let retest = !checkup && mouse.canControl && prompt.isRetest(pid: mouse.pid)
        let controller = NSHostingController(rootView: SupportPromptView(
            mouse: mouse,
            checkup: checkup,
            retest: retest,
            version: prompt.version,
            onRunTest: { [weak self] in
                self?.window?.close()
                self?.onRunTest(checkup)
            },
            onNotNow: { [weak self] in self?.window?.close() },
            onDontAsk: { [weak self] in
                self?.prompt.markDeclined(pid: mouse.pid)
                self?.window?.close()
            }))
        controller.sizingOptions = [.preferredContentSize]
        let w = NSWindow(contentViewController: controller)
        w.title = checkup ? "Mouse Check-up" : retest ? "Test Your Mouse Again" : "Help Support This Mouse"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        AppearanceSettings.shared.track(w)
        w.delegate = self
        w.center()
        window = w
        // The check-up is its own one-time ask: it leaves the per-model record alone.
        if checkup { prompt.markCheckupAsked() } else { prompt.markAsked(pid: mouse.pid) }
        w.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        // Deferred like the Updated window's: it still counts as visible during this call.
        DispatchQueue.main.async { [weak self] in self?.onClosed() }
    }
}
