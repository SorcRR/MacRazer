// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// 2026-12-05: a Cobra Pro on its dongle took no changes while Synapse's services ran, and
/// nothing in the popover said why. Razer's software gets a notice, but only while the mouse
/// is failing: on other Macs Synapse runs beside MacRazer without harm.
@MainActor
final class RazerSoftwareNoticeTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let synapse = ["Razer Synapse", "Razer Synapse Service"]

    private func trouble(connected: Bool = true, deviceKnown: Bool = true, hasBattery: Bool = true,
                         held: Bool = false, onBluetooth: Bool = false, failedAgo: TimeInterval? = nil) -> Bool {
        PopoverStatus.mouseTrouble(connected: connected, deviceKnown: deviceKnown, hasBattery: hasBattery,
                                   held: held, onBluetooth: onBluetooth,
                                   lastWriteFailure: failedAgo.map { now.addingTimeInterval(-$0) }, now: now)
    }

    // MARK: Trouble

    func testARecentFailedChangeIsTrouble() {
        XCTAssertTrue(trouble(failedAgo: 5))
        XCTAssertTrue(trouble(failedAgo: PopoverStatus.writeFailureWindow - 1))
    }

    func testAnOldFailedChangeIsNot() {
        XCTAssertFalse(trouble(failedAgo: PopoverStatus.writeFailureWindow + 1))
        XCTAssertFalse(trouble())
    }

    func testAFailureBeforeTheMouseLastConnectedIsNot() {
        // Sent while it slept behind its dongle; it has woken since.
        let failed = now.addingTimeInterval(-60)
        XCTAssertFalse(PopoverStatus.mouseTrouble(connected: true, deviceKnown: true, hasBattery: true, held: false,
                                                  onBluetooth: false, lastWriteFailure: failed,
                                                  connectedSince: now.addingTimeInterval(-30), now: now))
        XCTAssertTrue(PopoverStatus.mouseTrouble(connected: true, deviceKnown: true, hasBattery: true, held: false,
                                                 onBluetooth: false, lastWriteFailure: failed,
                                                 connectedSince: now.addingTimeInterval(-90), now: now))
    }

    func testAMouseWithABatteryReadingOfflineIsNot() {
        // Most likely asleep behind its dongle.
        XCTAssertFalse(trouble(connected: false))
    }

    func testAPluggedInMouseWithoutABatteryReadingOfflineIs() {
        XCTAssertTrue(trouble(connected: false, hasBattery: false))
        // Unplugged: the name is forgotten.
        XCTAssertFalse(trouble(connected: false, deviceKnown: false, hasBattery: false))
    }

    func testHeldOrBluetoothIsLeftToTheirOwnNotices() {
        XCTAssertFalse(trouble(connected: false, hasBattery: false, held: true))
        XCTAssertFalse(trouble(onBluetooth: true, failedAgo: 5))
    }

    // MARK: Notice

    func testRazerSoftwareAndTroubleShowTheNotice() {
        XCTAssertEqual(PopoverStatus.notice(connected: true, onBluetooth: false, held: false, noMouse: false,
                                            razerSoftware: synapse, mouseTrouble: true),
                       .razerSoftware(synapse))
        XCTAssertEqual(PopoverStatus.notice(connected: false, onBluetooth: false, held: false, noMouse: false,
                                            razerSoftware: synapse, mouseTrouble: true),
                       .razerSoftware(synapse))
    }

    func testNoNagWhileTheMouseWorks() {
        XCTAssertNil(PopoverStatus.notice(connected: true, onBluetooth: false, held: false, noMouse: false,
                                          razerSoftware: synapse, mouseTrouble: false))
    }

    func testNoNoticeWithoutRazerSoftware() {
        XCTAssertNil(PopoverStatus.notice(connected: true, onBluetooth: false, held: false, noMouse: false,
                                          razerSoftware: [], mouseTrouble: true))
    }

    func testOtherNoticesWin() {
        XCTAssertEqual(PopoverStatus.notice(connected: false, onBluetooth: true, held: false, noMouse: false,
                                            razerSoftware: synapse, mouseTrouble: true), .bluetooth)
        XCTAssertEqual(PopoverStatus.notice(connected: false, onBluetooth: false, held: true, noMouse: false,
                                            razerSoftware: synapse, mouseTrouble: true), .heldByAnotherApp)
        XCTAssertNil(PopoverStatus.notice(connected: false, onBluetooth: false, held: false, noMouse: true,
                                          razerSoftware: synapse, mouseTrouble: true))
    }

    // MARK: Wording

    func testTheWordingNamesWhatWasFound() {
        XCTAssertEqual(RazerSoftwareWarning.deviceTestDetail(synapse),
                       "Razer Synapse and Razer Synapse Service may block MacRazer. Quitting them first gives a clearer result.")
        XCTAssertEqual(RazerSoftwareWarning.deviceTestDetail(["Razer Synapse"]),
                       "Razer Synapse may block MacRazer. Quitting it first gives a clearer result.")
        XCTAssertNil(RazerSoftwareWarning.deviceTestDetail([]))
        XCTAssertTrue(RazerSoftwareWarning.popoverDetail(["Razer Synapse"]).hasPrefix("Razer software is running: Razer Synapse."))
        for text in [RazerSoftwareWarning.popoverTitle, RazerSoftwareWarning.popoverDetail(synapse)] {
            XCTAssertFalse(text.contains("\u{2014}"))
        }
    }

    // MARK: Watch

    func testTheWatchLooksOffMainAndNotTooOften() async {
        let counter = Counter()
        let watch = RazerSoftwareWatch(lookUp: { counter.bump(); return ["Razer Synapse"] })
        watch.refresh(now: now)
        await waitFor { watch.names == ["Razer Synapse"] }
        watch.refresh(now: now.addingTimeInterval(1))
        watch.refresh(now: now.addingTimeInterval(RazerSoftwareWatch.minimumInterval + 1))
        await waitFor { counter.value == 2 }
        XCTAssertEqual(counter.value, 2)
    }

    func testAPreviewKeepsItsNames() {
        let watch = RazerSoftwareWatch(lookUp: { XCTFail("looked"); return [] })
        watch.loadPreview(["Razer Synapse"])
        watch.refresh(now: now)
        XCTAssertEqual(watch.names, ["Razer Synapse"])
    }

    private func waitFor(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func bump() { lock.withLock { count += 1 } }
}
