// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// Shown once, on the first launch after the version changes: the update worked, and this is
/// what it brought.
///
/// The popover's "Updated to …" card says the same thing, but only to someone who opens the
/// popover, which after a relaunch nobody has a reason to do. A window is the confirmation
/// that "Update & Restart" actually finished.
struct UpdatedView: View {
    @ObservedObject var updateChecker: UpdateChecker
    /// Not optional, for the same reason as `AboutView.onDone`.
    var onDone: () -> Void
    /// Asks about usage stats, once, for someone who updated from a version that never did.
    @ObservedObject var usageStats: UsageStats = .shared
    /// Set only when the version before this one couldn't be closed for it.
    @ObservedObject var oldCopy: OldCopyCloser = .shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if oldCopy.stillOpen { oldCopyNote }
            Divider()
            notes
            UsageStatsCard(stats: usageStats)
            // Once per update, right after something new arrived for free: the one moment a
            // tip ask fits, so it's here and nowhere that comes back every day.
            Text("MacRazer is free and built in my spare time. If it's useful, a tip helps.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Link(destination: ProjectLinks.tip(from: .updated)) {
                    Label("Leave a Tip", systemImage: "heart.fill")
                }
                .buttonStyle(TipButtonStyle())
                .hoverLift(glow: .tipBurgundy)
                Spacer(minLength: 0)
                Button(action: onDone) {
                    Text("Done").frame(minWidth: 96).padding(.vertical, 5)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(RazerProminentButtonStyle())
                .controlSize(.large)
                .font(.system(size: 14, weight: .semibold))
                .hoverLift(glow: .razerGreen)
            }
        }
        .padding(22)
        .frame(width: 580)
    }

    /// `AppInfo.displayVersion`, not `justUpdatedTo`, for the reason given on the popover's
    /// card: the latter is the comparable version, "0" for a dev build.
    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13).fill(Color.razerGreenBright.opacity(0.20))
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.razerGreenBright)
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text("Updated to \(AppInfo.displayVersion)").font(.system(size: 20, weight: .semibold))
                Text("MacRazer was updated successfully.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    /// The previous version hung while quitting and couldn't be closed from here either.
    private var oldCopyNote: some View {
        Label {
            Text("The previous version is still open, with its own icon in the menu bar. Close it in Activity Monitor with Force Quit, or restart your Mac.")
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    /// Notes usually come from the cache the previous version filled when it found this
    /// release. When they don't, the launch check is fetching them, and the view fills in when
    /// it returns rather than opening onto nothing.
    @ViewBuilder
    private var notes: some View {
        if !updateChecker.installedNotes.isEmpty {
            Text("What's new").font(.system(size: 13, weight: .semibold))
            ScrollView {
                ReleaseNotesList(releases: updateChecker.installedNotes)
                    .padding(.trailing, 8)
            }
            .frame(height: 320)
        } else if updateChecker.isChecking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Fetching release notes…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        } else {
            Link("Read the release notes on GitHub", destination: ProjectLinks.latestRelease)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.razerGreenText)
        }
    }
}

/// The "Leave a Tip" button: a burgundy fill, sized to match the large Done beside it.
private struct TipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(Color.tipBurgundy, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}

/// The window's two big buttons rise a little and glow in their own colour while the pointer
/// is on them, with the pointing-hand cursor. An implicit animation on the hover state: it runs
/// once per enter or exit and nothing repeats.
private struct HoverLift: ViewModifier {
    let glow: Color
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .brightness(hovered ? 0.06 : 0)
            .shadow(color: glow.opacity(hovered ? 0.5 : 0), radius: hovered ? 10 : 0, y: hovered ? 3 : 0)
            .scaleEffect(hovered ? 1.04 : 1)
            .onHover { hovered = $0 }
            .animation(.spring(response: 0.28, dampingFraction: 0.68), value: hovered)
            // A cursor rect, not NSCursor push and pop: Done closes the window under the
            // pointer, and the window is kept for reuse, so no exit or disappear event is
            // sure to come to pop it. AppKit drops a cursor rect with its window.
            .overlay(PointingHandArea())
    }
}

private extension View {
    func hoverLift(glow: Color) -> some View { modifier(HoverLift(glow: glow)) }
}

/// Shows the pointing hand over its bounds and lets every click through.
private struct PointingHandArea: NSViewRepresentable {
    final class HandView: NSView {
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> HandView { HandView() }
    func updateNSView(_ view: HandView, context: Context) {}
}
