// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Where the Leave a Tip buttons go: through the Worker so the click is counted, or straight
/// to Ko-fi in a build without one.
final class TipLinkTests: XCTestCase {
    private let base = URL(string: "https://reports.example.org")

    func testTheLinkCarriesOnlyTheButtonAndTheVersion() {
        XCTAssertEqual(WorkerEndpoint.tip(from: .updated, appVersion: "0.16.0", base: base)?.absoluteString,
                       "https://reports.example.org/v1/tip?from=updated&app=0.16.0")
        XCTAssertEqual(WorkerEndpoint.tip(from: .deviceTest, appVersion: nil, base: base)?.absoluteString,
                       "https://reports.example.org/v1/tip?from=device-test&app=dev")
        XCTAssertNil(WorkerEndpoint.tip(from: .menu, appVersion: "0.16.0", base: nil))
    }

    /// The Worker's `PLACES` (tip-clicks.ts). A name changed here alone would be counted as "other".
    func testTheNamesAreTheOnesTheWorkerKnows() {
        XCTAssertEqual(TipPlace.allCases.map(\.rawValue).sorted(),
                       ["about", "device-test", "holiday", "issue-report", "menu", "popover", "remap", "settings", "updated"])
    }
}
