// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Combine
import MacRazerHoliday
import SwiftUI

/// Hosts `HolidayWrapUpView`: the end-of-season thank-you for Santa leaderboard players,
/// opened once in January when nothing else is on screen (`AppDelegate.offerHolidayWrapUpIfClear`).
@MainActor
final class HolidayWrapUpWindowController: NSObject, AppWindowPresenter, NSWindowDelegate {
    private var window: NSWindow?
    private var hosting: NSHostingController<HolidayWrapUpView>?
    private var stepWatch: AnyCancellable?
    let model: HolidayWrapUp

    init(model: HolidayWrapUp = .shared) { self.model = model }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let root = HolidayWrapUpView(model: model, onClose: { [weak self] in self?.window?.close() })
            let hosting = WindowHostingController(rootView: root)
            hosting.sizingOptions = [.preferredContentSize]
            self.hosting = hosting
            let w = NSWindow(contentViewController: hosting)
            w.title = "Holiday wrap-up"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            AppearanceSettings.shared.track(w)
            w.center()
            window = w
            // Each step is a different height. The hosting controller's preferred size can miss
            // a step that changes during the first layout (the place comes back at once when
            // the board answers fast), leaving the page clipped, so fit after every change.
            stepWatch = model.$step.removeDuplicates().sink { [weak self] _ in
                DispatchQueue.main.async { self?.fitToContent() }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        model.shown()
    }

    /// The window resized to its page, its top edge where it was.
    private func fitToContent() {
        guard let window, let hosting else { return }
        let size = hosting.sizeThatFits(in: NSSize(width: 440, height: 10_000))
        guard size.height > 0, size != window.contentLayoutRect.size else { return }
        let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let top = window.frame.maxY
        window.setFrame(NSRect(x: window.frame.minX, y: top - frame.height, width: frame.width, height: frame.height),
                        display: true, animate: false)
        // A tall page shouldn't run off the bottom of a small screen.
        if let visible = window.screen?.visibleFrame, window.frame.minY < visible.minY {
            window.setFrameOrigin(NSPoint(x: window.frame.minX, y: visible.minY))
        }
    }

    /// Closed after sending, it's done. Closed without sending, it comes back once on a later day.
    func windowWillClose(_ notification: Notification) {
        model.finish()
    }
}
