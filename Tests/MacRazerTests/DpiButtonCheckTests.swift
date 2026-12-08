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

    func testTheNormalRunWritesNothing() {
        let mouse = Mouse(), recorder = DpiButtonRecorder()
        let phase = DeviceTestSteps.dpiButtonNormal(mouse, recorder: recorder) {
            recorder.heard(reportID: 5, bytes: [5, 2], pointer: [1], keyboard: [6])
        }
        XCTAssertTrue(mouse.writes.isEmpty)
        XCTAssertEqual(phase.mode, 0)
        XCTAssertEqual(phase.dpiBefore, "0190")
        XCTAssertEqual(phase.events.map(\.bytes), ["0502"])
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

    func testTheScreenHearsOfEachPress() {
        let heard = OSAllocatedUnfairLock(initialState: 0)
        let recorder = DpiButtonRecorder(onPress: { heard.withLock { $0 += 1 } })
        recorder.heard(reportID: 1, bytes: [1, 9, 9], pointer: [1], keyboard: [])
        recorder.heardButton(1, down: true, reportID: 1)
        XCTAssertEqual(heard.withLock { $0 }, 0, "moving the mouse and clicking Done aren't DPI buttons")
        recorder.heard(reportID: 4, bytes: [4, 4, 0, 0], pointer: [1], keyboard: [])
        recorder.heard(reportID: 5, bytes: [5, 5, 0x10, 1], pointer: [1], keyboard: [])
        recorder.heard(reportID: 5, bytes: [5, 5, 0x31, 14], pointer: [1], keyboard: [])
        XCTAssertEqual(heard.withLock { $0 }, 0, "an empty report, the heartbeat and the battery aren't either")
        recorder.heard(reportID: 4, bytes: [4, 4, 0x52, 0], pointer: [1], keyboard: [])
        XCTAssertEqual(heard.withLock { $0 }, 1)
        for _ in 0..<100 { recorder.heard(reportID: 5, bytes: [5, 2], pointer: [1], keyboard: []) }
        XCTAssertEqual(heard.withLock { $0 }, 1 + DpiButtonRecorder.maxPerSource - 2, "only what's kept")
    }

    /// As a Cobra HyperSpeed's run came back with Done pressed after three seconds: the switch
    /// itself sent an empty report 4 and 6, and no press followed.
    func testASilentSecondRunIsOfferedAgain() {
        let switching = [DeviceReport.TraceEvent(ms: 173, report: 4, length: 9, bytes: "040400000000000000")]
        var data = DeviceReport.DpiButtonData(normal: .init(), driver: .init(events: switching, askedAt: 246),
                                              driverWrite: .written, restored: true)
        XCTAssertTrue(data.silentInDriverMode)
        XCTAssertEqual(DeviceTestModel.nextDpiButtonRun(data), .driver)
        XCTAssertTrue(DeviceTestView.dpiButtonText(data).contains("heard no press"))
        data.restored = false
        XCTAssertNil(DeviceTestModel.nextDpiButtonRun(data), "not while its mode is in doubt")
        data.restored = true
        data.driver?.events.append(.init(ms: 1900, report: 4, length: 9, bytes: "040452000000000000"))
        XCTAssertFalse(data.silentInDriverMode)
        XCTAssertNil(DeviceTestModel.nextDpiButtonRun(data))
    }

    func testAFailedRetryKeepsTheRunThatListened() {
        let first = DeviceReport.DpiButtonData(normal: .init(mode: 0), driver: .init(askedAt: 246), driverWrite: .written, restored: true)
        XCTAssertEqual(DeviceReport.DpiButtonData(driver: .init(), driverWrite: .unreadable).following(first), first)
        let retry = DeviceReport.DpiButtonData(driver: .init(mode: 3), driverWrite: .written, restored: true).following(first)
        XCTAssertEqual(retry.normal, first.normal)
        XCTAssertEqual(retry.driver?.mode, 3)
        let normal = DeviceReport.DpiButtonData(normal: .init(mode: 0))
        XCTAssertEqual(normal.following(nil), normal)
    }

    func testTheHeardLineNeverCallsAHoldMissed() {
        XCTAssertTrue(DeviceTestView.dpiButtonHeardText(0, run: .normal).contains("That's fine"))
        XCTAssertEqual(DeviceTestView.dpiButtonHeardText(0, run: .driver), "Nothing heard yet.")
        XCTAssertTrue(DeviceTestView.dpiButtonHeardText(1, run: .normal).hasPrefix("Heard 1 signal from"))
        XCTAssertEqual(DeviceTestView.dpiButtonHeardText(4, run: .driver), "Heard 4 signals from your mouse.")
    }

    @MainActor func testSkipTakesNextsPlaceOnlyWhileTheSecondRunWaits() {
        let model = DeviceTestModel(controller: MouseController(), permissions: PermissionsModel(), reportEndpoint: nil)
        model.loadPreview(.bluetooth, pid: 0x00DC, ranSteps: true)
        model.loadPreviewDpiButton(nil, listening: false)
        XCTAssertFalse(model.dpiButtonSecondRunWaits, "the first run is as optional as it was")
        model.loadPreviewDpiButton(.init(normal: .init()), listening: false)
        XCTAssertTrue(model.dpiButtonSecondRunWaits)
        XCTAssertTrue(model.dpiButtonTried, "its card leads the screen")
        model.loadPreviewDpiButton(.init(normal: .init(), driver: .init(), driverWrite: .written, restored: true), listening: false)
        XCTAssertFalse(model.dpiButtonSecondRunWaits)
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

    func testDriverModeIsOfferedOnlyAfterACleanNormalRun() {
        XCTAssertEqual(DeviceTestModel.nextDpiButtonRun(nil), .normal)
        XCTAssertEqual(DeviceTestModel.nextDpiButtonRun(.init(normal: .init(linkDropped: true))), .normal)
        XCTAssertEqual(DeviceTestModel.nextDpiButtonRun(.init(normal: .init())), .driver)
        XCTAssertNil(DeviceTestModel.nextDpiButtonRun(.init(normal: .init(), driver: .init(linkDropped: true))))
    }

    func testADriverRunThatCouldntReadTheModeIsOfferedAgain() {
        let data = DeviceReport.DpiButtonData(normal: .init(), driver: .init(linkDropped: true), driverWrite: .unreadable)
        XCTAssertEqual(DeviceTestModel.nextDpiButtonRun(data), .driver)
        XCTAssertTrue(DeviceTestView.dpiButtonText(data).contains("nothing was changed"), "it never was in that mode")
        XCTAssertNil(DeviceTestModel.nextDpiButtonRun(.init(normal: .init(), driver: .init(), driverWrite: .notTaken)))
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
            "DPI buttons, normal mode: report 5 ×1; DPI changed",
            "DPI buttons, driver mode: report 4 ×1, report 6 ×1, Bluetooth service ×1, mouse button 6 ×1; Bluetooth dropped; normal mode not confirmed afterwards",
        ])
        XCTAssertEqual(DeviceReportOutput.dpiButtonLines(.init(driver: .init(), driverWrite: .notTaken, restored: true)),
                       ["DPI buttons, driver mode: driver mode not taken; nothing heard"])
        XCTAssertEqual(DeviceReportOutput.dpiButtonLines(.init(normal: .init(mode: 3))),
                       ["DPI buttons, first run, already in driver mode: nothing heard"])
        XCTAssertFalse(DeviceReport.DpiButtonData(driver: .init(), driverWrite: .notTaken).heardInDriverMode)
        XCTAssertTrue(DeviceReport.DpiButtonData(driver: .init(), driverWrite: .written).heardInDriverMode)
    }

    func testALongTraceIsTrimmedBeforeTheComment() {
        var report = DeviceReportSenderTests.fullReport()
        let event = DeviceReport.TraceEvent(ms: 100_000, report: 4, length: 64, bytes: String(repeating: "ab", count: 20))
        let phase = DeviceReport.DpiButtonPhase(events: Array(repeating: event, count: DeviceReport.maxTraceEvents))
        report.dpiButton = .init(normal: phase, driver: phase)
        let whole = DeviceReportOutput.fitted(report, maxBytes: 1 << 20)
        XCTAssertEqual(whole, report)
        let fitted = DeviceReportOutput.fitted(report, maxBytes: DeviceReportOutput.size(report) - 3000)
        XCTAssertEqual(fitted.comment, report.comment)
        XCTAssertLessThan(fitted.dpiButton?.normal?.events.count ?? 0, DeviceReport.maxTraceEvents)
        XCTAssertGreaterThanOrEqual(fitted.dpiButton?.normal?.events.count ?? 0, DeviceReportOutput.minTraceEvents)
    }
}
