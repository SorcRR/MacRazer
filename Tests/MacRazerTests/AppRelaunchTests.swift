// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import XCTest
@testable import MacRazer

/// LaunchServices calls the open completion on its own queue, so each test here calls back
/// from a background queue too and checks the result still lands on the main actor.
///
/// These can't reproduce the old trap itself. Swift only adds the runtime executor check to a
/// closure handed to an imported Objective-C API, not to a Swift function type like `Opener`.
/// The guard against that regression is `Completion` being `@Sendable`, which stops the
/// closure from inheriting main-actor isolation at compile time.
@MainActor
final class AppRelaunchTests: XCTestCase {
    private struct OpenFailed: Error {}

    private func relaunch(app: Bool, error: (any Error)?) async -> (launched: Bool, onMain: Bool) {
        await withCheckedContinuation { continuation in
            let opener: AppRelaunch.Opener = { _, config, completion in
                XCTAssertTrue(config.createsNewApplicationInstance)
                DispatchQueue.global().async {
                    completion(app ? NSRunningApplication.current : nil, error)
                }
            }
            AppRelaunch.openNewInstance(of: URL(fileURLWithPath: "/Applications/MacRazer.app"),
                                        opener: opener) { launched in
                continuation.resume(returning: (launched, Thread.isMainThread))
            }
        }
    }

    func testSuccessIsReportedOnTheMainActor() async {
        let result = await relaunch(app: true, error: nil)
        XCTAssertTrue(result.launched)
        XCTAssertTrue(result.onMain)
    }

    func testAnErrorMeansNotLaunched() async {
        let result = await relaunch(app: true, error: OpenFailed())
        XCTAssertFalse(result.launched)
        XCTAssertTrue(result.onMain)
    }

    /// The shape of the quit that hung after an update: `launched` quits, the quit waits in a
    /// nested event loop, and what ends the wait is main-queue work. Here the nested loop is
    /// spun by hand and the main-queue work is a flag. Called from a main-queue job, the loop
    /// never drained the queue and the flag stayed false.
    func testANestedLoopInLaunchedStillDrainsTheMainQueue() async {
        let drained = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let opener: AppRelaunch.Opener = { _, _, completion in
                DispatchQueue.global().async { completion(NSRunningApplication.current, nil) }
            }
            AppRelaunch.openNewInstance(of: URL(fileURLWithPath: "/Applications/MacRazer.app"),
                                        opener: opener) { _ in
                final class Flag: @unchecked Sendable { var set = false }
                let flag = Flag()
                DispatchQueue.main.async { flag.set = true }
                let deadline = Date().addingTimeInterval(2)
                while !flag.set, Date() < deadline {
                    _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
                }
                continuation.resume(returning: flag.set)
            }
        }
        XCTAssertTrue(drained, "a quit started from launched would never get its reply")
    }

    func testNoAppMeansNotLaunched() async {
        let result = await relaunch(app: false, error: nil)
        XCTAssertFalse(result.launched)
    }
}
