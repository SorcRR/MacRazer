// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import os
import XCTest
@testable import MacRazer

/// The Bluetooth test's DPI button check, against a mouse that only exists here.
final class DpiButtonCheckTests: XCTestCase {
    private final class Mouse: BluetoothModeChannel {
        var mode: UInt8 = 0
        var readable = true
        /// Takes a write but never says so.
        var silentWrites = false
        var refusesDriver = false
        var ignoresDriver = false
        /// Writes of normal mode that go missing.
        var lostRestores = 0
        var gone = false
        private(set) var writes: [BLEProtocol.DeviceMode] = []

        func read(_ key: BLEProtocol.Key) throws -> Data {
            if gone { throw HIDDevice.HIDError.notFound }
            switch key {
            case .deviceModeGet:
                guard readable else { throw HIDDevice.HIDError.timeout }
                return Data([mode, 0])
            case .liveDPIGet: return Data([0x01, 0x90])
            default: throw HIDDevice.HIDError.notSupported
            }
        }

        func write(_ key: BLEProtocol.Key, payload: [UInt8]) throws { XCTFail("wrote \(key.bytes)") }

        func writeDeviceMode(_ mode: BLEProtocol.DeviceMode) throws {
            writes.append(mode)
            if gone { throw HIDDevice.HIDError.notFound }
            if mode == .driver {
                if refusesDriver { throw HIDDevice.HIDError.commandFailed }
                if ignoresDriver { return }
            } else if lostRestores > 0 {
                lostRestores -= 1
                throw HIDDevice.HIDError.timeout
            }
            self.mode = mode.rawValue
            if silentWrites { throw HIDDevice.HIDError.timeout }
        }
    }

    private func driver(_ mouse: Mouse, wait: () -> Void = {}, marked: () -> Void = {}) -> DeviceTestSteps.DriverRun {
        DeviceTestSteps.dpiButtonDriver(mouse, recorder: DpiButtonRecorder(), beforeWrite: marked, wait: wait)
    }

    func testTheDriverRunListensInDriverModeThenPutsNormalBack() {
        let mouse = Mouse()
        var order: [String] = []
        let run = driver(mouse, wait: { order.append("listening in \(mouse.mode)") }, marked: { order.append("marked \(mouse.writes.count)") })
        XCTAssertEqual(order, ["marked 0", "listening in 3"], "the leftover mark goes down before the write")
        XCTAssertEqual(mouse.writes, [.driver, .normal])
        XCTAssertEqual(run.write, .written)
        XCTAssertEqual(run.phase.mode, 3)
        XCTAssertEqual(run.restored, true)
        XCTAssertEqual(mouse.mode, 0)
    }

    func testAnUnreadableModeIsNeverWritten() {
        let mouse = Mouse()
        mouse.readable = false
        let run = driver(mouse, wait: { XCTFail("listened") }, marked: { XCTFail("marked") })
        XCTAssertEqual(run.write, .unreadable)
        XCTAssertNil(run.restored)
        XCTAssertTrue(mouse.writes.isEmpty)
    }

    /// The write may have landed with its reply lost, so normal mode goes back anyway.
    func testAWriteWithNoReplyIsStillPutBack() {
        let mouse = Mouse()
        mouse.silentWrites = true
        let run = driver(mouse, wait: { XCTFail("listened") })
        XCTAssertEqual(run.write, .notTaken)
        XCTAssertEqual(run.restored, true)
        XCTAssertEqual(mouse.mode, 0)
    }

    func testARefusedOrIgnoredWriteDoesntListen() {
        let refuses = Mouse(), ignores = Mouse()
        refuses.refusesDriver = true
        ignores.ignoresDriver = true
        XCTAssertEqual(driver(refuses, wait: { XCTFail("listened") }).write, .notTaken)
        XCTAssertEqual(driver(ignores, wait: { XCTFail("listened") }).write, .notReadBack)
    }

    func testALostRestoreIsTriedOnceMore() {
        let mouse = Mouse()
        mouse.lostRestores = 1
        XCTAssertEqual(driver(mouse).restored, true)
        mouse.lostRestores = 2
        XCTAssertEqual(driver(mouse).restored, false)
    }

    func testAMouseThatLeavesWhileListeningIsNotCalledRestored() {
        let mouse = Mouse()
        let run = driver(mouse, wait: { mouse.gone = true })
        XCTAssertEqual(run.write, .written, "what happened before the drop is kept")
        XCTAssertNil(run.phase.modeAfter)
        XCTAssertEqual(run.restored, false)
    }

    func testRecoveryWritesOnlyWhenTheMouseIsInDriverMode() {
        let normal = Mouse(), left = Mouse(), silent = Mouse()
        left.mode = 3
        silent.readable = false
        XCTAssertTrue(DeviceTestSteps.recoverNormalMode(normal))
        XCTAssertTrue(normal.writes.isEmpty)
        XCTAssertTrue(DeviceTestSteps.recoverNormalMode(left))
        XCTAssertEqual(left.writes, [.normal])
        XCTAssertFalse(DeviceTestSteps.recoverNormalMode(silent))
        XCTAssertTrue(silent.writes.isEmpty)
    }

    func testTheOtherChecksCantWriteTheMode() {
        XCTAssertFalse(DeviceTestSteps.mayWrite(.deviceModeSet))
    }

    // MARK: Recorder

    func testTypedKeysAndMovementStayOut() {
        let recorder = DpiButtonRecorder()
        recorder.heard(reportID: 1, bytes: [1, 9, 9], pointer: [1], keyboard: [6])
        recorder.heard(reportID: 6, bytes: [6, 0, 0x04], pointer: [1], keyboard: [6])
        recorder.heard(reportID: 6, bytes: [6, 0, 0x6F], pointer: [1], keyboard: [6])
        var phase = DeviceReport.DpiButtonPhase()
        recorder.finish(&phase)
        XCTAssertEqual(phase.events.map(\.bytes), [nil, "06006f"])
        XCTAssertEqual(phase.events.map(\.length), [3, 3])
    }

    func testButtonsInThePointerReportAreKept() {
        let recorder = DpiButtonRecorder()
        for down in [false, true, true, false] { recorder.heardButton(6, down: down, reportID: 1) }
        recorder.heardButton(1, down: true, reportID: 1)
        recorder.heardButton(2, down: true, reportID: 1)
        var phase = DeviceReport.DpiButtonPhase()
        recorder.finish(&phase)
        XCTAssertEqual(phase.events.map(\.button), [6, 6], "each change once, without left and right")
        XCTAssertEqual(phase.events.map(\.down), [true, false])
    }

    func testAHeartbeatCantCrowdOutTheButtons() {
        let recorder = DpiButtonRecorder()
        for _ in 0..<500 { recorder.heard(reportID: 5, bytes: [5, 0x10], pointer: [], keyboard: []) }
        recorder.heard(reportID: 4, bytes: [4] + Array(repeating: 1, count: 60), pointer: [], keyboard: [])
        var phase = DeviceReport.DpiButtonPhase()
        recorder.finish(&phase)
        XCTAssertEqual(phase.events.count, DpiButtonRecorder.maxPerSource + 1)
        XCTAssertEqual(phase.eventsDropped, 500 - DpiButtonRecorder.maxPerSource)
        XCTAssertEqual(phase.events.last?.length, 61)
        XCTAssertEqual(phase.events.last?.bytes?.count, DpiButtonRecorder.maxBytes * 2)
    }

    /// The screen hears of a press when it ends, and not of what comes before it asked.
    func testTheScreenHearsOfEachPress() {
        let clock = OSAllocatedUnfairLock(initialState: 0.0)
        let heard = OSAllocatedUnfairLock(initialState: [DeviceReport.DpiButtonPresses]())
        let recorder = DpiButtonRecorder(now: { clock.withLock { $0 } }, onPresses: { p in heard.withLock { $0.append(p) } })
        func send(_ key: UInt8, at time: Double) {
            clock.withLock { $0 = time }
            recorder.heard(reportID: 4, bytes: [4, 4, key, 0], pointer: [1], keyboard: [])
        }
        send(0x52, at: 0.1)
        send(0, at: 0.2)
        clock.withLock { $0 = 0.3 }
        XCTAssertEqual(recorder.ask(), 300)
        recorder.heard(reportID: 1, bytes: [1, 9, 9], pointer: [1], keyboard: [])
        recorder.heardButton(1, down: true, reportID: 1)
        recorder.heard(reportID: 5, bytes: [5, 5, 0x10, 1], pointer: [1], keyboard: [])
        XCTAssertEqual(heard.withLock { $0 }, [], "not moving the mouse, clicking Done or the heartbeat")
        send(0x52, at: 1)
        send(0, at: 1.055)
        send(0xD2, at: 3)
        send(0, at: 4)
        XCTAssertEqual(heard.withLock { $0 }, [.init(taps: 1, holds: 0), .init(taps: 1, holds: 1)])
    }

    // MARK: Taps and holds

    private func presses(_ events: [(ms: Int, bytes: String)], report: Int = 4, until: Int? = nil) -> DeviceReport.DpiButtonPresses {
        DeviceReport.DpiButtonPhase(events: events.map { .init(ms: $0.ms, report: report, length: 9, bytes: $0.bytes) }, askedAt: 243,
                                    listenedUntil: until).presses
    }

    /// A Cobra HyperSpeed's run over Bluetooth, as reported: the switch's own empty report, then
    /// four presses let go too soon to be holds.
    func testACobrasTapsAreNotHolds() {
        let tap = "040452000000000000", none = "040400000000000000"
        XCTAssertEqual(presses([(185, none), (2336, tap), (2396, none), (3168, tap), (3220, none), (4495, tap), (4549, none),
                                (4997, tap), (5050, none)]), .init(taps: 4, holds: 0))
    }

    func testAHoldIsASignalThatStaysDownOrOneTheTapDidntSend() {
        XCTAssertEqual(presses([(1000, "0404d2"), (2000, "040400")]), .init(taps: 0, holds: 1))
        XCTAssertEqual(presses([(1000, "040452"), (2000, "040452"), (3000, "040400")]), .init(taps: 0, holds: 1), "repeated while held")
        XCTAssertEqual(presses([(1000, "040452"), (1055, "040400"), (3000, "0404d2"), (3100, "040400")]), .init(taps: 1, holds: 1))
        XCTAssertEqual(presses([(1000, "0404d2")]), .init(), "still down while listening goes on")
    }

    /// Done clicked, or the time up, mid-hold: the press is timed to the end of listening.
    func testAPressStillDownWhenListeningEndsIsTimedToTheEnd() {
        let tap = [(1000, "040452"), (1055, "040400")]
        XCTAssertEqual(presses(tap + [(3000, "040452")], until: 5500), .init(taps: 1, holds: 1), "one signal for both, told apart by time")
        XCTAssertEqual(presses(tap + [(3000, "0404d2")], until: 3100), .init(taps: 1, holds: 1), "a signal the tap didn't send")
        XCTAssertEqual(presses(tap + [(3000, "040452")], until: 3100), .init(taps: 2, holds: 0), "let go of just as it ended")
        XCTAssertEqual(presses(tap + [(3000, "040452")]), .init(taps: 1, holds: 0), "not counted while listening goes on")
        XCTAssertEqual(presses(tap + [(3000, "0404d2")]), .init(taps: 1, holds: 0), "the screen waits for the release")
    }

    /// A new signal replacing another with no release is still a hold, as at the end, so the
    /// count while listening never goes from a hold back to a tap.
    func testASignalReplacedWithNoReleaseKeepsTheNewSignalRule() {
        let tap = [(1000, "040452"), (1055, "040400")]
        XCTAssertEqual(presses(tap + [(3000, "0404d2"), (3500, "040452"), (3555, "040400")]), .init(taps: 2, holds: 1))
    }

    /// The DPI notice and messages over Razer's service have no release, so time says nothing.
    func testSignalsWithNoReleaseAreTaps() {
        XCTAssertEqual(presses([(1000, "05050201900190"), (3000, "05050203200320")], report: 5), .init(taps: 2, holds: 0))
        let service = DeviceReport.DpiButtonPhase(events: [.init(ms: 500, length: 2, bytes: "0102")], askedAt: 0)
        XCTAssertEqual(service.presses, .init(taps: 1, holds: 0))
        XCTAssertEqual(presses([(1000, "040452"), (3000, "040453"), (3050, "040400")]).taps, 1, "the next signal ends it as a tap")
    }

    func testAMouseButtonIsTimedToo() {
        func button(_ up: Int) -> DeviceReport.DpiButtonPresses {
            DeviceReport.DpiButtonPhase(events: [.init(ms: 100, report: 1, length: 0, button: 6, down: true),
                                                 .init(ms: up, report: 1, length: 0, button: 6, down: false)], askedAt: 0).presses
        }
        XCTAssertEqual(button(200), .init(taps: 1, holds: 0))
        XCTAssertEqual(button(2100), .init(taps: 0, holds: 1))
    }

    func testAnotherButtonIsntTheHold() {
        let tap: [DeviceReport.TraceEvent] = [.init(ms: 100, report: 4, length: 9, bytes: "040452"), .init(ms: 155, report: 4, length: 9, bytes: "040400")]
        for button in [4, 6] {
            let click: [DeviceReport.TraceEvent] = [.init(ms: 900, report: 1, length: 0, button: button, down: true),
                                                    .init(ms: 1000, report: 1, length: 0, button: button, down: false)]
            XCTAssertEqual(DeviceReport.DpiButtonPhase(events: tap + click, askedAt: 0).presses, .init(taps: button == 4 ? 1 : 2, holds: 0))
        }
    }

    private func recorded(taps: Bool = false, holds: Bool = false, write: DeviceReport.DriverWrite = .written,
                          restored: Bool? = true, dropped: Bool = false) -> DeviceReport.DpiButtonData {
        var events: [DeviceReport.TraceEvent] = []
        if taps { events += [.init(ms: 100, report: 4, length: 9, bytes: "040452"), .init(ms: 155, report: 4, length: 9, bytes: "040400")] }
        if holds { events += [.init(ms: 2000, report: 4, length: 9, bytes: "0404d2"), .init(ms: 3000, report: 4, length: 9, bytes: "040400")] }
        return .init(driver: .init(events: events, linkDropped: dropped, askedAt: 0), driverWrite: write, restored: restored)
    }

    func testTheCheckRepeatsOnlyOnAMouseKnownToBeBack() {
        XCTAssertTrue(recorded().canRepeat)
        XCTAssertTrue(recorded(taps: true, holds: true).canRepeat)
        XCTAssertTrue(recorded(write: .unreadable, restored: nil, dropped: true).canRepeat, "nothing was written")
        XCTAssertFalse(recorded(restored: false).canRepeat)
        XCTAssertFalse(recorded(dropped: true).canRepeat)
        XCTAssertFalse(recorded(write: .notTaken).canRepeat)
    }

    func testARetryThatHeardLessKeepsTheEarlierPresses() {
        let first = recorded(taps: true)
        XCTAssertEqual(recorded(write: .unreadable, restored: nil).following(first), first)
        XCTAssertEqual(recorded().following(first), first)
        XCTAssertEqual(first.following(recorded(taps: true, holds: true)), recorded(taps: true, holds: true))
        XCTAssertEqual(recorded(taps: true, holds: true).following(first), recorded(taps: true, holds: true))
        XCTAssertEqual(recorded(restored: false).following(first), recorded(restored: false), "a mouse left in that mode is always told")
        XCTAssertEqual(recorded().following(nil), recorded())
    }

    func testTheWordsFollowThePresses() {
        XCTAssertTrue(DeviceTestView.dpiButtonPrompt(.init(taps: 1, holds: 0)).contains("Now hold"))
        XCTAssertTrue(DeviceTestView.dpiButtonPrompt(.init(taps: 2, holds: 0)).contains("as a tap"))
        XCTAssertTrue(DeviceTestView.dpiButtonPrompt(.init(taps: 0, holds: 1)).contains("Now tap"))
        XCTAssertTrue(DeviceTestView.dpiButtonPrompt(.init(taps: 1, holds: 1)).contains("press Done"))
        XCTAssertEqual(DeviceTestView.dpiButtonSummary(recorded(taps: true)), "Tap recorded, no hold")
        XCTAssertEqual(DeviceTestView.dpiButtonSummary(recorded()), "No press heard")
        XCTAssertTrue(DeviceTestView.dpiButtonResult(recorded(write: .unreadable, restored: nil, dropped: true)).contains("Nothing was changed"))
        XCTAssertTrue(DeviceTestView.dpiButtonResult(recorded(taps: true, holds: true, restored: false)).contains("off and on"))
    }

    /// Its own screen, between the Bluetooth one and the button step, and only on a mouse that can have it.
    @MainActor func testTheDpiButtonHasItsOwnScreen() {
        let model = DeviceTestModel(controller: MouseController(), permissions: PermissionsModel(), reportEndpoint: nil)
        model.loadPreview(.bluetooth, pid: 0x00DC, ranSteps: true)
        model.loadPreviewDpiButton(nil)
        XCTAssertEqual(model.visibleSteps, [.bluetooth, .dpiButton, .buttons, .review])
        XCTAssertFalse(model.offersDpiButtonCheck, "not from the Bluetooth screen")
        model.next()
        XCTAssertEqual(model.stage, .dpiButton)
        XCTAssertTrue(model.offersDpiButtonCheck)
        model.back()
        XCTAssertEqual(model.stage, .bluetooth)

        model.loadPreview(.dpiButton, pid: 0x00BA, ranSteps: true)
        model.loadPreviewDpiButton(nil)
        XCTAssertFalse(model.offersDpiButtonCheck)
        XCTAssertEqual(model.visibleSteps, [.bluetooth, .buttons, .review])
    }

    // MARK: Offer and report

    private func report(pid: Int, pnp: Int? = nil, identify: DeviceReport.Outcome = .passed) -> DeviceReport {
        var report = DeviceTestModel.emptyReport(pid: pid, name: "Mouse", interfaces: [], control: nil, identify: .init(outcome: identify))
        report.device.connection = .bluetooth
        report.bluetooth = .init(razerService: true, pnpProductID: pnp)
        return report
    }

    func testTheOfferLeavesOutTheBasiliskV3X() {
        XCTAssertTrue(DeviceTestSteps.offersDpiButtonCheck(report(pid: 0x00B1)))
        XCTAssertTrue(DeviceTestSteps.offersDpiButtonCheck(report(pid: 0x00DC)), "the known answer to check it against")
        XCTAssertFalse(DeviceTestSteps.offersDpiButtonCheck(report(pid: 0x00BA)))
        XCTAssertFalse(DeviceTestSteps.offersDpiButtonCheck(report(pid: 0, pnp: 0x00BA)))
        XCTAssertFalse(DeviceTestSteps.offersDpiButtonCheck(report(pid: 0x00B1, identify: .failed)))
    }

    // MARK: Replies

    private func header(_ id: UInt8, length: UInt8 = 0, status: UInt8) -> Data { Data([id, length, 0, 0, 0, 0, 0, status]) }

    func testARefusalGivesWayToASuccess() throws {
        var reply = ProbeReply(id: 0xF0, patient: true)
        XCTAssertEqual(reply.add(header(0xF0, status: 3)), .refused)
        XCTAssertThrowsError(try reply.result())
        XCTAssertEqual(reply.add(header(0xF0, length: 2, status: 2)), .more)
        XCTAssertEqual(reply.refusals, 1)
        XCTAssertEqual(reply.add(Data([3, 0])), .done)
        XCTAssertEqual(try reply.result(), Data([3, 0]))
        XCTAssertTrue(BluetoothProbe.patientReads.contains(.deviceModeGet))

        var other = ProbeReply(id: 0xF1, patient: false)
        XCTAssertEqual(other.add(header(0xF1, status: 3)), .done, "the other checks end at a refusal, as before")
        XCTAssertThrowsError(try other.result())
    }

    func testALateReplyIsntTakenForAMessage() {
        var late = LateReplies()
        late.keep(ProbeReply(id: 0xF0, patient: true))
        XCTAssertFalse(late.take(Data([4, 0x52, 0])), "a message of the mouse's own")
        XCTAssertTrue(late.take(header(0xF0, length: 2, status: 2)))
        XCTAssertTrue(late.take(Data([1, 0x90])))
        XCTAssertFalse(late.take(Data([4, 0x52, 0])), "the late reply is over")

        var answered = ProbeReply(id: 0xF1, patient: true)
        _ = answered.add(header(0xF1, status: 2))
        late.keep(answered)
        XCTAssertFalse(late.take(header(0xF1, status: 2)), "nothing more is due")
    }

    func testTheLeftoverMark() throws {
        let suite = "DpiButtonCheckTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        DpiButtonLeftover.mark("Cobra Pro", defaults: defaults)
        XCTAssertEqual(DpiButtonLeftover.name(defaults: defaults), "Cobra Pro")
        DpiButtonLeftover.clear(defaults: defaults)
        XCTAssertNil(DpiButtonLeftover.name(defaults: defaults))
    }

    /// Worded as the Worker's email words it (`dpiButtonLines` in its tests).
    func testTheSummaryLines() {
        XCTAssertEqual(DeviceReportOutput.dpiButtonLines(DeviceReportSenderTests.fullReport().dpiButton), [
            "DPI buttons, driver mode: report 4 ×1, report 6 ×1, Bluetooth service ×1, mouse button 6 ×1; Bluetooth dropped; normal mode not confirmed afterwards",
        ])
        XCTAssertEqual(DeviceReportOutput.dpiButtonLines(.init(driver: .init(), driverWrite: .notTaken, restored: true)),
                       ["DPI buttons, driver mode: driver mode not taken; nothing heard"])
        XCTAssertFalse(DeviceReport.DpiButtonData(driver: .init(), driverWrite: .notTaken).listened)
        XCTAssertTrue(DeviceReport.DpiButtonData(driver: .init(), driverWrite: .written).listened)
    }

    func testALongTraceIsTrimmedBeforeTheComment() {
        var report = DeviceReportSenderTests.fullReport()
        let event = DeviceReport.TraceEvent(ms: 100_000, report: 4, length: 64, bytes: String(repeating: "ab", count: 20))
        let phase = DeviceReport.DpiButtonPhase(events: Array(repeating: event, count: DeviceReport.maxTraceEvents))
        report.dpiButton = .init(driver: phase)
        let whole = DeviceReportOutput.fitted(report, maxBytes: 1 << 20)
        XCTAssertEqual(whole, report)
        let fitted = DeviceReportOutput.fitted(report, maxBytes: DeviceReportOutput.size(report) - 1500)
        XCTAssertEqual(fitted.comment, report.comment)
        XCTAssertLessThan(fitted.dpiButton?.driver?.events.count ?? 0, DeviceReport.maxTraceEvents)
        XCTAssertGreaterThanOrEqual(fitted.dpiButton?.driver?.events.count ?? 0, DeviceReportOutput.minTraceEvents)
    }
}
