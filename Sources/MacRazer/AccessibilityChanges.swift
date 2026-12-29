// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// Says when Accessibility may have been granted or taken away, for any app: macOS posts
/// `name` as the list in System Settings changes. It doesn't say for which app, or which way,
/// so `onChange` looks for itself. Without this, remapping taken down when access was lost
/// would stay down until the user opened MacRazer.
///
/// The answer to `AXIsProcessTrusted` can lag behind the notification, and flipping the switch
/// posts more than one, so `onChange` runs once, `delay` after the last. No timer: nothing runs
/// until macOS posts. Main thread.
final class AccessibilityChanges: NSObject {
    static let name = Notification.Name("com.apple.accessibility.api")

    private let center: NotificationCenter
    private let delay: TimeInterval
    private let onChange: () -> Void
    private var pending: DispatchWorkItem?

    init(center: NotificationCenter = DistributedNotificationCenter.default(), delay: TimeInterval = 1,
         onChange: @escaping () -> Void) {
        self.center = center
        self.delay = delay
        self.onChange = onChange
        super.init()
        if let distributed = center as? DistributedNotificationCenter {
            // AppKit holds distributed notifications back while the app isn't active, which a
            // menu bar app hardly ever is, unless the observer asks for them at once.
            distributed.addObserver(self, selector: #selector(changed), name: Self.name, object: nil,
                                    suspensionBehavior: .deliverImmediately)
        } else {
            center.addObserver(self, selector: #selector(changed), name: Self.name, object: nil)
        }
    }

    deinit {
        pending?.cancel()
        center.removeObserver(self)
    }

    @objc private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
