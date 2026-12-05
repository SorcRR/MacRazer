// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit

/// Closes an older MacRazer that is still open when this one starts.
///
/// 0.11.0 and 0.12.0 could hang while quitting after an update, when a Santa score was
/// waiting to be sent (see `AppRelaunch`). The old copy stays as a second menu bar icon saying
/// "Restarting…", its Quit does nothing, and both talk to the mouse. The old copy runs its own
/// code, so only the new one can end it. Its Quit is asked first, then it's forced.
@MainActor
final class OldCopyCloser: ObservableObject {
    static let shared = OldCopyCloser()

    /// An old copy that was still open even after it was forced. The Updated window then says
    /// how to close it by hand.
    @Published private(set) var stillOpen = false

    /// For `render-updated stillopen`.
    func loadPreviewStillOpen() { stillOpen = true }

    /// What the check needs from a running copy.
    struct Copy: Equatable {
        let pid: pid_t
        let launched: Date?
        let bundlePath: String?
    }

    /// Long enough for a normal quit to finish on its own: it can wait two seconds for a Santa
    /// score and a few for a device test step to put the mouse back.
    static let grace: Duration = .seconds(10)

    /// The copies to close: started before this one, and from this same app or from one no
    /// longer on disk (an update moves the old app aside, then deletes it). A copy from another
    /// place, such as a build being tested next to the installed app, is left alone.
    nonisolated static func stale(among copies: [Copy], me: pid_t, myLaunch: Date?, myBundlePath: String,
                                  exists: (String) -> Bool) -> [pid_t] {
        guard let myLaunch else { return [] }
        return copies.filter { copy in
            guard copy.pid != me, let launched = copy.launched, launched < myLaunch,
                  let path = copy.bundlePath else { return false }
            return path == myBundlePath || !exists(path)
        }.map(\.pid)
    }

    /// At launch. Does nothing when no older copy is open, which is nearly always.
    func closeStaleCopies() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let me = NSRunningApplication.current
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        let pids = Self.stale(
            among: running.map { Copy(pid: $0.processIdentifier, launched: $0.launchDate,
                                      bundlePath: $0.bundleURL?.standardizedFileURL.path) },
            me: me.processIdentifier, myLaunch: me.launchDate,
            myBundlePath: Bundle.main.bundleURL.standardizedFileURL.path,
            exists: { FileManager.default.fileExists(atPath: $0) })
        let old = running.filter { pids.contains($0.processIdentifier) }
        guard !old.isEmpty else { return }
        NSLog("MacRazer: an older copy is still open (pid %@), asking it to quit",
              pids.map(String.init).joined(separator: ", "))
        old.forEach { $0.terminate() }
        Task { [weak self] in
            try? await Task.sleep(for: Self.grace)
            let left = old.filter { !$0.isTerminated }
            guard !left.isEmpty else { return }
            NSLog("MacRazer: the older copy didn't quit, forcing it")
            left.forEach { $0.forceTerminate() }
            try? await Task.sleep(for: .seconds(2))
            self?.stillOpen = left.contains { !$0.isTerminated }
        }
    }
}
