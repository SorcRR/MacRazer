// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import SwiftUI

@MainActor
final class DeviceTestWindowController: NSObject, AppWindowPresenter, NSWindowDelegate {
    private var window: NSWindow?
    let model: DeviceTestModel

    /// Called a turn after the window closes, once it no longer counts as open.
    var onClosed: (() -> Void)?

    init(model: DeviceTestModel) { self.model = model }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let root = DeviceTestView(model: model, onClose: { [weak self] in self?.window?.close() })
            let hosting = WindowHostingController(rootView: root)
            hosting.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: hosting)
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            // Themed like the popover per Settings › Appearance, kept up to date when it changes.
            AppearanceSettings.shared.track(w)
            w.delegate = self
            w.center()
            window = w
        }
        // Debug builds only: back on the pretend Naga's keypad screen each time it opens.
        if model.sideKeypadMock != nil, model.stage == .intro { model.loadMockNaga() }
        model.lookForRazerSoftware()
        window?.title = model.isKnownSupported ? "Test This Mouse" : "Help Support This Mouse"
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: NSWindowDelegate

    /// Back in front after a trip to System Settings: the grant may have just happened.
    func windowDidBecomeKey(_ notification: Notification) { model.recheckAccess() }

    /// Closing at any point hands the mouse back. Every step has already put back what it
    /// changed; this resumes the app's own reads and starts the next test from the top.
    func windowWillClose(_ notification: Notification) {
        model.reset()
        DispatchQueue.main.async { [weak self] in self?.onClosed?() }
    }
}
