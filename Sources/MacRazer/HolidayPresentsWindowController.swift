// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Combine
import MacRazerHoliday
import SwiftUI

/// Hosts `HolidayPresentsView`: the presents and their power-ups, in a window of their own so
/// the popover keeps its height. Opened from the popover's presents line.
@MainActor
final class HolidayPresentsWindowController: NSObject, AppWindowPresenter, NSWindowDelegate {
    private var window: NSWindow?
    private var seasonWatch: AnyCancellable?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: HolidayPresentsView())
            hosting.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: hosting)
            w.title = "Presents"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            AppearanceSettings.shared.track(w)
            w.center()
            window = w
            // The season ended or the decorations went off: nothing in it works any more.
            seasonWatch = Holiday.shared.$isFestive.removeDuplicates()
                .sink { [weak self] festive in if !festive { self?.window?.close() } }
        }
        // Once joined, the Worker picks what's inside: asked each time, before a box opens.
        HolidayLeaderboard.shared.presentsChanged()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
