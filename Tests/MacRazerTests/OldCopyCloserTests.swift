// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

final class OldCopyCloserTests: XCTestCase {
    private let app = "/Applications/MacRazer.app"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func stale(_ copies: [OldCopyCloser.Copy], onDisk: Set<String> = ["/Applications/MacRazer.app"]) -> [pid_t] {
        OldCopyCloser.stale(among: copies, me: 1, myLaunch: now, myBundlePath: app,
                            exists: { onDisk.contains($0) })
    }

    func testAnOlderCopyOfThisAppIsClosed() {
        let copies = [OldCopyCloser.Copy(pid: 1, launched: now, bundlePath: app),
                      OldCopyCloser.Copy(pid: 2, launched: now.addingTimeInterval(-12), bundlePath: app)]
        XCTAssertEqual(stale(copies), [2])
    }

    /// The update moves the old app aside before deleting it.
    func testAnOlderCopyFromAMovedAsideAppIsClosed() {
        let gone = "/private/var/folders/x/T/TemporaryItems/NSIRD_MacRazer_ab/MacRazer.app"
        XCTAssertEqual(stale([OldCopyCloser.Copy(pid: 2, launched: now.addingTimeInterval(-5), bundlePath: gone)]), [2])
    }

    /// A build being tested next to the installed app stays open.
    func testACopyFromAnotherAppOnDiskIsLeftAlone() {
        let dev = "/Users/me/MacRazer/dist/MacRazer.app"
        XCTAssertEqual(stale([OldCopyCloser.Copy(pid: 2, launched: now.addingTimeInterval(-60), bundlePath: dev)],
                             onDisk: [app, dev]), [])
    }

    func testANewerOrUnknownCopyIsLeftAlone() {
        let copies = [OldCopyCloser.Copy(pid: 2, launched: now.addingTimeInterval(3), bundlePath: app),
                      OldCopyCloser.Copy(pid: 3, launched: nil, bundlePath: app),
                      OldCopyCloser.Copy(pid: 4, launched: now.addingTimeInterval(-3), bundlePath: nil)]
        XCTAssertEqual(stale(copies), [])
    }

    func testWithoutItsOwnLaunchTimeNothingIsClosed() {
        let copies = [OldCopyCloser.Copy(pid: 2, launched: now.addingTimeInterval(-12), bundlePath: app)]
        XCTAssertEqual(OldCopyCloser.stale(among: copies, me: 1, myLaunch: nil, myBundlePath: app,
                                           exists: { _ in true }), [])
    }
}
