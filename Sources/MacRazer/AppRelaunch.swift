// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit

/// Opens a second instance of a bundle and reports, on the main actor, whether it launched.
/// Shared by the update install and the Input Monitoring "Quit & Relaunch".
///
/// Both callers are `@MainActor` classes, and that is exactly what made this crash. A closure
/// written inline there inherits main-actor isolation under Swift 6, so the compiler puts a
/// runtime executor check at its top. LaunchServices calls the completion handler on its own
/// open queue, the check fails, and the process traps with SIGTRAP after the new instance is
/// already up. So the handler here is `@Sendable` and nonisolated, captures nothing but the
/// callback, and hops to the main thread itself.
///
/// The hop is a run loop block, not a `Task` or a main-queue job. Every caller quits from
/// `launched`, and a quit can wait: `applicationShouldTerminate` answers `.terminateLater`
/// while a Santa score goes out, and AppKit runs a nested event loop until the reply. That
/// reply comes from main-actor work, which runs on the main queue. A nested loop drains the
/// main queue only when it isn't already inside one of its jobs, so a quit started from a
/// main-queue job waited forever: 0.11.0 and 0.12.0 stayed open after an update, showing
/// "Restarting…". A run loop block is outside the queue, so the reply gets through.
enum AppRelaunch {
    /// The completion handler LaunchServices is given. Called on an arbitrary queue.
    typealias Completion = @Sendable (NSRunningApplication?, (any Error)?) -> Void
    /// Stands in for `NSWorkspace.openApplication` so tests can call back off the main thread.
    typealias Opener = @Sendable (URL, NSWorkspace.OpenConfiguration, @escaping Completion) -> Void

    static let workspaceOpener: Opener = { url, config, completion in
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: completion)
    }

    /// `launched` is true only when the new instance is running. Callers quit on true and
    /// stay alive on false, so a failed open never turns "Relaunch" into plain "Quit".
    nonisolated static func openNewInstance(
        of url: URL,
        opener: Opener = workspaceOpener,
        then launched: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        opener(url, config) { @Sendable app, error in
            let ok = app != nil && error == nil
            onMainRunLoop { launched(ok) }
        }
    }

    /// Runs `body` on the main thread from the run loop itself, outside any main-queue job.
    nonisolated static func onMainRunLoop(_ body: @escaping @MainActor @Sendable () -> Void) {
        let main = CFRunLoopGetMain()
        CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated { body() }
        }
        CFRunLoopWakeUp(main)
    }
}
