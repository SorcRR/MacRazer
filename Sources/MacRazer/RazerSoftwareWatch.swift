// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The Razer software running now, for the popover's notice (`PopoverStatus.Notice.razerSoftware`).
///
/// Looked up only when asked, off the main thread, and at most once per `minimumInterval`:
/// the popover asks when it opens and when the mouse starts failing, never on a redraw.
@MainActor
final class RazerSoftwareWatch: ObservableObject {
    static let shared = RazerSoftwareWatch()

    /// The names `RemapSoftware.razerProcesses` found last time, or none before the first look.
    @Published private(set) var names: [String] = []

    static let minimumInterval: TimeInterval = 15

    /// What the `razer-software` renders show: the app and a helper.
    static let previewNames = ["Razer Synapse", "Razer Synapse Service"]

    private var lastLook: Date?
    private var looking = false
    /// Set by `loadPreview`: a render shows the names it was given, not this Mac's.
    private var frozen = false
    private let lookUp: @Sendable () -> [String]

    init(lookUp: @escaping @Sendable () -> [String] = RemapSoftware.razerProcesses) {
        self.lookUp = lookUp
    }

    /// Looks again, unless a look is running or the last one was under `minimumInterval` ago.
    func refresh(now: Date = Date()) {
        guard !frozen, !looking else { return }
        if let lastLook, now.timeIntervalSince(lastLook) < Self.minimumInterval, now >= lastLook { return }
        lastLook = now
        looking = true
        let lookUp = lookUp
        DispatchQueue.global(qos: .utility).async {
            let found = lookUp()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.looking = false
                if found != self.names { self.names = found }
            }
        }
    }

    /// For `render-ui razer-software`.
    func loadPreview(_ names: [String]) {
        frozen = true
        self.names = names
    }
}
