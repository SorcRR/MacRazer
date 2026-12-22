// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// Settings › Mice: every mouse MacRazer has seen, its connections, and the links the user
/// made between them (`MouseLinkData`). Reads the store when shown and after each change.
/// Nothing on a timer. No serial numbers or product ids on screen.
struct MouseLinksPage: View {
    let store: MouseLinkStore
    /// The key connected now, before links, and its connection, for "Connected now".
    let connected: MouseSighting?
    /// Called after every change, with the keys it touched: the open mouse re-reads its
    /// settings, and the question waits for those keys' next connection.
    let onChanged: (_ keys: [String]) -> Void
    /// Whether a key holds settings the user changed. `MouseLinkStore.hasUserSettings` in the
    /// app; preview data in renders.
    var hasSettings: (String) -> Bool = { MouseLinkStore.hasUserSettings($0) }

    @State private var data = MouseLinkData()
    /// A link by hand where both mice have settings: which to keep is asked first.
    @State private var pendingLink: (mouse: MouseLinkData.Mouse, target: MouseLinkData.Mouse)?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("A mouse can show up as a new mouse on each way it connects. Linked connections share one set of settings. This list stays on this Mac.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let mice = data.mice
            if mice.isEmpty {
                Text("Mice you connect show up here.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 30)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(mice.enumerated()), id: \.element.id) { index, mouse in
                        if index > 0 { Divider().padding(.leading, 52) }
                        row(mouse)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .mouseLinksChanged)) { _ in reload() }
        .confirmationDialog("Which settings should it use?", isPresented: Binding(
            get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }), titleVisibility: .visible) {
            if let pendingLink {
                Button(MouseLinkQuestion.keepLabel(Array(pendingLink.mouse.connectionTypes))) {
                    link(pendingLink.mouse, to: pendingLink.target, primary: pendingLink.mouse.id)
                }
                Button(MouseLinkQuestion.keepLabel(Array(pendingLink.target.connectionTypes))) {
                    link(pendingLink.mouse, to: pendingLink.target, primary: pendingLink.target.id)
                }
                Button("Cancel", role: .cancel) {}
            }
        } message: {
            Text("Both have settings. The other set is kept, and comes back if you unlink them.")
        }
    }

    // MARK: Row

    private func row(_ mouse: MouseLinkData.Mouse) -> some View {
        let targets = data.linkTargets(for: mouse)
        let answers = data.answers(for: mouse)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tint(mouse.kind), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(mouse.model).font(.system(size: 13, weight: .medium))
                HStack(spacing: 6) {
                    ForEach(mouse.connections, id: \.connection) { connection in
                        chip(connection, connectedNow: isConnectedNow(mouse, connection.connection))
                    }
                }
                if let status = status(mouse.kind) {
                    Text(status).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                ForEach(answers, id: \.answer.other) { item in
                    HStack(spacing: 8) {
                        Text(differentText(item.against))
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        Button("Forget answer") { forget(item.answer) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.razerGreenText)
                    }
                }
            }
            Spacer(minLength: 12)
            if case .linked(let id) = mouse.kind {
                Button("Unlink") { unlink(id, keys: mouse.keys) }
                    .controlSize(.small)
            } else if !targets.isEmpty {
                Menu("Link") {
                    Section("Same mouse as") {
                        ForEach(targets) { target in
                            Button(targetLabel(target)) { startLink(mouse, to: target) }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func chip(_ connection: MouseLinkData.SeenConnection, connectedNow: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: connection.connection.symbol)
                .font(.system(size: 10, weight: .semibold))
            Text(connection.connection.label)
                .font(.system(size: 11, weight: .medium))
            Text(connectedNow ? "Connected now" : Self.lastSeenText(connection.lastSeen))
                .font(.system(size: 11))
                .foregroundStyle(connectedNow ? Color.razerGreenText : .secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.07), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func isConnectedNow(_ mouse: MouseLinkData.Mouse, _ connection: MouseLinkConnection) -> Bool {
        guard let connected, mouse.keys.contains(connected.key) else { return false }
        return connected.connection == connection
    }

    private func tint(_ kind: MouseLinkData.Mouse.Kind) -> Color {
        switch kind {
        case .single: return Color(nsColor: .systemGray)
        case .matchedBySerial, .linked: return Color(nsColor: .systemOrange)
        }
    }

    private func status(_ kind: MouseLinkData.Mouse.Kind) -> String? {
        switch kind {
        case .single: return nil
        case .matchedBySerial: return "Matched by serial number. One set of settings."
        case .linked: return "Linked by you. One set of settings."
        }
    }

    private func differentText(_ other: MouseLinkData.Mouse?) -> String {
        guard let other else { return "You said this is a different mouse." }
        let labels = other.connectionTypes.sorted().map(\.label)
        return "You said this is a different mouse from your other one (\(ListFormatter.english(labels)))."
    }

    private func targetLabel(_ target: MouseLinkData.Mouse) -> String {
        "The one \(MouseLinkQuestion.phrase(Array(target.connectionTypes))), last seen \(Self.lastSeenText(target.lastSeen))"
    }

    /// "today", "yesterday", or a short date.
    static func lastSeenText(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "never" }
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday"
        }
        return shortDate.string(from: date)
    }

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f
    }()

    // MARK: Actions

    private func reload() { data = store.load() }

    private func startLink(_ mouse: MouseLinkData.Mouse, to target: MouseLinkData.Mouse) {
        let mine = hasSettings(mouse.id), theirs = hasSettings(target.id)
        if mine && theirs {
            pendingLink = (mouse, target)
        } else {
            link(mouse, to: target, primary: mine ? mouse.id : target.id)
        }
    }

    private func link(_ mouse: MouseLinkData.Mouse, to target: MouseLinkData.Mouse, primary: String) {
        let now = Date()
        store.update { data in
            for key in mouse.keys { data.link(key, with: target.id, primary: primary, at: now) }
        }
        changed(mouse.keys + target.keys)
    }

    private func unlink(_ id: UUID, keys: [String]) {
        store.update { $0.unlink(id) }
        changed(keys)
    }

    private func forget(_ answer: MouseLinkData.DifferentAnswer) {
        store.update { $0.forgetAnswer(answer.asked, answer.other) }
        changed([answer.asked])
    }

    private func changed(_ keys: [String]) {
        reload()
        onChanged(keys)
    }
}
