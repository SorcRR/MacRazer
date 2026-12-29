// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import CoreGraphics
import IOKit
import XCTest
@testable import MacRazer

/// What macOS refuses is not tried again and again in the background, where each try can show
/// its prompt over the user's work.
final class AccessRetryTests: XCTestCase {
    private final class Flag: @unchecked Sendable { var on = false; var reads = 0 }

    func testTheLimitShutsAndStaysShutUntilReset() {
        let limit = AccessRetryLimit(limit: 3, window: 60)
        XCTAssertEqual([0, 1, 2].map { limit.allows(at: $0) }, [true, true, true])
        XCTAssertFalse(limit.allows(at: 3))
        XCTAssertFalse(limit.allows(at: 10_000), "time alone doesn't open it")
        limit.reset()
        XCTAssertTrue(limit.allows(at: 10_001))
    }

    func testRareTriesNeverReachTheLimit() {
        let limit = AccessRetryLimit(limit: 3, window: 60)
        for minute in 0..<50 { XCTAssertTrue(limit.allows(at: Double(minute) * 61)) }
    }

    func testARefusedOpenIsNotTriedAgainUntilTheGrant() {
        let access = Flag()
        let gate = HIDOpenGate(granted: { access.reads += 1; return access.on })
        XCTAssertTrue(gate.mayOpen)
        XCTAssertEqual(access.reads, 0, "a mouse that opens costs no permission read")
        gate.opened(kIOReturnNotPermitted)
        for _ in 0..<100 { XCTAssertFalse(gate.mayOpen) }
        access.on = true
        XCTAssertTrue(gate.mayOpen)
    }

    /// Granted, but the running app can't use it yet: only the user looking allows one try.
    func testARefusalWhileGrantedWaitsForTheUser() {
        let gate = HIDOpenGate(granted: { true })
        gate.opened(kIOReturnNotPermitted)
        XCTAssertFalse(gate.mayOpen)
        gate.userLooked()
        XCTAssertTrue(gate.mayOpen)
        gate.opened(kIOReturnNotPermitted)
        XCTAssertFalse(gate.mayOpen)
    }

    func testOtherFailuresDoNotShutTheGate() {
        let gate = HIDOpenGate(granted: { false })
        for result in [kIOReturnSuccess, kIOReturnExclusiveAccess, kIOReturnNoDevice] {
            gate.opened(result)
            XCTAssertTrue(gate.mayOpen)
        }
    }

    private func remapper(_ access: Flag, clock: @escaping () -> TimeInterval = { 0 },
                          fired: @escaping (RemapAction) -> Void = { _ in }) -> ButtonRemapper {
        ButtonRemapper(defaults: UserDefaults(suiteName: "AccessRetryTests")!, actionEmitter: fired,
                       clock: clock, accessibility: { access.on })
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: "AccessRetryTests")
        super.tearDown()
    }

    func testATapIsNotPutBackWithoutAccessibility() {
        let access = Flag()
        XCTAssertEqual(remapper(access).tapOutage(), .accessibilityLost)
    }

    func testATapSwitchedOffOverAndOverStaysOff() {
        let access = Flag()
        access.on = true
        var now: TimeInterval = 0
        let r = remapper(access, clock: { now })
        for _ in 0..<20 { XCTAssertEqual(r.tapOutage(), .putBack); now += 0.01 }
        XCTAssertEqual(r.tapOutage(), .leaveOff)
        now += 3600
        XCTAssertEqual(r.tapOutage(), .leaveOff)
    }

    func testNoActionIsPostedWithoutAccessibility() {
        let access = Flag()
        var fired: [RemapAction] = []
        let r = remapper(access, fired: { fired.append($0) })
        let copy = RemapAction.keystroke(keyCode: 8, modifiers: 0, name: "Copy")
        r.fireForTesting(copy)
        XCTAssertEqual(fired, [])
        r.fireForTesting(.launchpad)
        XCTAssertEqual(fired, [.launchpad], "opening an app needs no access")
        access.on = true
        r.fireForTesting(copy)
        XCTAssertEqual(fired, [.launchpad, copy])
    }

    private final class FailingTap: ScrollTapSession, @unchecked Sendable {
        let onStatus: @Sendable (Bool) -> Void
        init(_ onStatus: @escaping @Sendable (Bool) -> Void) { self.onStatus = onStatus }
        func start() { onStatus(false) }
        func stop() {}
    }

    /// The connection and permission publishers call `update` again and again.
    func testAScrollTapThatFailsIsNotTriedForever() {
        var made = 0
        let settings = ScrollSettings(defaults: UserDefaults(suiteName: "AccessRetryTests")!,
                                      sourceIdentificationAvailable: true,
                                      makeTap: { made += 1; return FailingTap($0) })
        settings.setEnabled(true)
        func updates() {
            for _ in 0..<20 {
                settings.update(connected: true, accessibilityGranted: true)
                let ran = expectation(description: "status delivered")
                DispatchQueue.main.async { ran.fulfill() }
                wait(for: [ran], timeout: 2)
            }
        }
        updates()
        let first = made
        XCTAssertLessThanOrEqual(first, 4)
        updates()
        XCTAssertEqual(made, first)
        settings.userLooked()
        settings.update(connected: true, accessibilityGranted: true)
        XCTAssertEqual(made, first + 1)
    }
}
