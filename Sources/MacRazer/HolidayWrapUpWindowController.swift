// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import MacRazerHoliday
import SwiftUI

/// Hosts `HolidayWrapUpView`: the end-of-season thank-you for Santa leaderboard players,
/// opened once in January when nothing else is on screen (`AppDelegate.offerHolidayWrapUpIfClear`).
@MainActor
final class HolidayWrapUpWindowController: NSObject, AppWindowPresenter, NSWindowDelegate {
    private var window: NSWindow?
    let model: HolidayWrapUp

    init(model: HolidayWrapUp = .shared) { self.model = model }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let root = HolidayWrapUpView(model: model, onClose: { [weak self] in self?.window?.close() })
            let hosting = NSHostingController(rootView: root)
            hosting.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: hosting)
            w.title = "Holiday wrap-up"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            AppearanceSettings.shared.track(w)
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// However it's closed (Not now, Done, the close button), it doesn't come back.
    func windowWillClose(_ notification: Notification) {
        model.finish()
    }
}
