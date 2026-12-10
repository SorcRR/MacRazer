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
    private var hosting: WindowHostingController<HolidayPresentsView>?
    private var seasonWatch: AnyCancellable?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let hosting = WindowHostingController(rootView: HolidayPresentsView())
            // The view keeps one height as presents are opened and used, so the window never has
            // to be resized by hand: resizing it from code while AppKit was laying it out (a
            // power-up starting as the popover opened, with this window closed) crashed the app.
            hosting.sizingOptions = [.preferredContentSize]
            self.hosting = hosting
            let w = NSWindow(contentViewController: hosting)
            w.title = "Presents"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            AppearanceSettings.shared.track(w)
            w.center()
            window = w
        }
        // The season ended or the decorations went off: nothing in it works any more. Set on
        // every show, so a quick reopen after a close still has it.
        // Closed too when the boxes go at midnight after Dec 26: the scene would drop out
        // and the window shrink from code, the kind of resize that once crashed the app.
        // The window stops following its content at once, here, before SwiftUI can redraw
        // it, and closes a turn later, out of this publisher's delivery.
        if seasonWatch == nil {
            let holiday = Holiday.shared
            var hadBoxes = holiday.presentsStage != nil
            seasonWatch = holiday.$isFestive.combineLatest(holiday.$today)
                .sink { [weak self] festive, _ in
                    // The stage goes by the clock, already past midnight when `today` sends.
                    let hasBoxes = festive && holiday.presentsStage != nil
                    defer { hadBoxes = hasBoxes }
                    guard let self, !festive || (hadBoxes && !hasBoxes) else { return }
                    self.hosting?.sizingOptions = []
                    DispatchQueue.main.async { [weak self] in self?.window?.close() }
                }
        }
        // Once joined, the Worker picks what's inside: asked each time, before a box opens.
        HolidayLeaderboard.shared.presentsChanged()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Closed, it's let go rather than kept hidden: a hidden window's views went on reacting to
    /// the power-ups' clock. A turn later, once AppKit has finished closing it.
    func windowWillClose(_ notification: Notification) {
        seasonWatch = nil
        DispatchQueue.main.async { [weak self] in
            guard self?.window?.isVisible == false else { return }
            self?.window = nil
            self?.hosting = nil
        }
    }
}
