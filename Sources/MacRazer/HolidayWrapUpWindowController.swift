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
            let hosting = NSHostingController(rootView: root)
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

    /// Asks for the page's size again. Only the content's requested size is set here: the
    /// window itself is resized by its backdrop container (`AppearanceSettings.track`), which
    /// adds the title bar and keeps the top edge. Setting the window's frame here as well had
    /// two owners of its size, a title bar apart, correcting each other in a layout loop: the
    /// presents window crashed that way.
    private func fitToContent() {
        guard let hosting else { return }
        let size = hosting.sizeThatFits(in: NSSize(width: 440, height: 10_000))
        guard size.height > 0, abs(size.height - hosting.preferredContentSize.height) > 0.5
                || abs(size.width - hosting.preferredContentSize.width) > 0.5 else { return }
        hosting.preferredContentSize = size
        // The container passes it on to the window in its next layout.
        window?.contentView?.needsLayout = true
    }

    /// Closed after sending, it's done. Closed without sending, it comes back once on a later day.
    func windowWillClose(_ notification: Notification) {
        model.finish()
    }
}
