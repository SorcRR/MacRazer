// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// Keeps the update's progress bar from jumping. On a fast connection the download finishes in
/// a fraction of a second, and a bar that goes from empty to full in one frame reads as a
/// glitch, not as progress. So the bar shows whichever is lower: the real fraction, or a time
/// cap that fills over `minimumDuration`. A slow download still follows the real bytes.
enum DownloadPacing {
    /// The shortest a bar may take from 0 to 100%.
    static let minimumDuration: TimeInterval = 2.5

    /// The fraction to draw, `elapsed` seconds after the download started. Eased, so the bar
    /// starts and lands gently instead of moving at one flat speed.
    static func shown(real: Double, elapsed: TimeInterval) -> Double {
        let clamped = min(max(real, 0), 1)
        return min(clamped, cap(elapsed: elapsed))
    }

    /// The time cap alone: 0 at the start, 1 from `minimumDuration` on.
    static func cap(elapsed: TimeInterval) -> Double {
        let t = min(max(elapsed / minimumDuration, 0), 1)
        return t * t * (3 - 2 * t) // smoothstep
    }

    /// How long a full bar stays up before the card moves on. Without it the last frame drawn
    /// is about 99%: the timeline ticks at 30 fps and the percent is truncated.
    static let landingHold: TimeInterval = 0.3

    /// How long the download must still wait so the bar is seen reaching 100% before the card
    /// moves on to "Installing…".
    static func remainingWait(elapsed: TimeInterval) -> TimeInterval {
        max(0, minimumDuration - elapsed) + landingHold
    }
}

/// Hands its content the paced download fraction. Without a start time (the `render-ui`
/// previews pin a phase directly) it passes the real fraction through.
struct PacedDownloadFraction<Content: View>: View {
    let real: Double
    let startedAt: Date?
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        // Once the cap is spent the real fraction is drawn as it is. A paused timeline would
        // keep its last tick's date, just short of the cap, and hold the bar at 99%.
        if let startedAt, Date().timeIntervalSince(startedAt) < DownloadPacing.minimumDuration {
            // idle: ticks only while this view is drawn during a download, and stops at the
            // first progress update after the cap is spent, or when the card leaves
            // "Downloading", whichever comes first.
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                content(DownloadPacing.shown(real: real, elapsed: context.date.timeIntervalSince(startedAt)))
            }
        } else {
            content(real)
        }
    }
}
