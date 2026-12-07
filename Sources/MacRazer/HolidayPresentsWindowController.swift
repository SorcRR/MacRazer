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
    private var hosting: NSHostingController<HolidayPresentsView>?
    private var seasonWatch: AnyCancellable?
    private var contentWatch: AnyCancellable?

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: HolidayPresentsView())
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
            // The season ended or the decorations went off: nothing in it works any more.
            seasonWatch = Holiday.shared.$isFestive.removeDuplicates()
                .sink { [weak self] festive in if !festive { self?.window?.close() } }
            // A present opened or used, or the day moving on, can change the height. The
            // preferred size alone can miss a change made mid-layout, so fit after each one.
            contentWatch = HolidayPowerUps.shared.objectWillChange.merge(with: Holiday.shared.objectWillChange)
                .sink { [weak self] in DispatchQueue.main.async { self?.fitToContent() } }
        }
        fitToContent()
        // Once joined, the Worker picks what's inside: asked each time, before a box opens.
        HolidayLeaderboard.shared.presentsChanged()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The window resized to its content, its top edge where it was.
    private func fitToContent() {
        guard let window, let hosting else { return }
        let size = hosting.sizeThatFits(in: NSSize(width: HolidayPresentsView.width, height: 10_000))
        guard size.height > 0, size != window.contentLayoutRect.size else { return }
        let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let top = window.frame.maxY
        window.setFrame(NSRect(x: window.frame.minX, y: top - frame.height, width: frame.width, height: frame.height),
                        display: true, animate: false)
        if let visible = window.screen?.visibleFrame, window.frame.minY < visible.minY {
            window.setFrameOrigin(NSPoint(x: window.frame.minX, y: visible.minY))
        }
    }
}
