// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import ExceptionNote
import XCTest
@testable import MacRazer

/// A trimmed `.ips` in the real two-document shape, modelled on the relaunch crash. It keeps
/// the fields that must never be sent, so the tests can check they aren't.
enum CrashFixture {
    static func ips(bundleID: String? = CrashReportParser.bundleID, bugType: String = "309",
                    frames: Int = 5, asi: String? = nil, symbolLength: Int? = nil) -> Data {
        var header: [String: Any] = [
            "app_name": "MacRazer", "app_version": "0.6.0", "build_version": "41",
            "bug_type": bugType, "os_version": "macOS 26.6.2 (25G83)",
            "incident_id": "5E0C7B1A-8F43-4C2B-9D7E-1A2B3C4D5E6F", "timestamp": "2026-09-23 18:23:32.00 +0300",
        ]
        // `swift run` builds crash under the same name with no bundle ID at all.
        if let bundleID { header["bundleID"] = bundleID }
        let top: [[String: Any]] = [
            ["imageOffset": 1000, "symbol": "_dispatch_assert_queue_fail", "symbolLocation": 120, "imageIndex": 1],
            ["imageOffset": 2000, "symbol": "swift_task_isCurrentExecutorImpl", "symbolLocation": 284, "imageIndex": 2],
            ["imageOffset": 3000, "symbol": "closure #1 in UpdateChecker.relaunch(at:)", "symbolLocation": 52, "imageIndex": 0],
            ["imageOffset": 4000, "symbol": "_NSWorkspaceHandleLSOpenResult", "symbolLocation": 312, "imageIndex": 3],
            ["imageOffset": 0x1234, "imageIndex": 0],
        ]
        let filler: [[String: Any]] = (0..<max(0, frames - top.count)).map {
            let symbol = symbolLength.map { String(repeating: "x", count: $0) } ?? "__CFRunLoopRun_padding_frame_\($0)"
            return ["imageOffset": $0, "symbol": symbol, "symbolLocation": $0, "imageIndex": 3]
        }
        var body: [String: Any] = [
            "modelCode": "Mac14,6", "cpuType": "ARM-64", "translated": false,
            "captureTime": "2026-09-23 18:23:32.1523 +0300",
            "osVersion": ["train": "macOS 26.6.2", "build": "25G83", "releaseType": "User"],
            "crashReporterKey": "B5616992-977A-F25E-7E25-076B609BA683",
            "sleepWakeUUID": "98BFB84B-765C-4D2B-AC5D-136A1464E9F0",
            "procPath": "/Users/jane/Downloads/MacRazer.app/Contents/MacOS/MacRazer",
            "exception": ["type": "EXC_BREAKPOINT", "signal": "SIGTRAP", "codes": "0x1, 0x2"],
            "termination": ["namespace": "SIGNAL", "details": ["Trace/BPT trap: 5"]],
            "faultingThread": 1,
            "threads": [
                ["id": 1, "queue": "com.apple.main-thread", "frames": [top[3]]],
                ["id": 2, "triggered": true, "queue": "com.apple.launchservices.open-queue",
                 "frames": Array((top + filler).prefix(frames))],
            ],
            "usedImages": [
                ["name": "MacRazer", "path": "/Users/jane/Downloads/MacRazer.app/Contents/MacOS/MacRazer"],
                ["name": "libdispatch.dylib", "path": "/usr/lib/system/libdispatch.dylib"],
                ["path": "/usr/lib/swift/libswift_Concurrency.dylib"],
                ["name": "AppKit"],
            ],
        ]
        if let asi { body["asi"] = ["libswiftCore.dylib": [asi]] }
        if symbolLength != nil {
            // An Objective-C exception's stack as well, so both kept stacks are long.
            body["lastExceptionBacktrace"] = Array(filler.prefix(frames))
        }
        let h = try! JSONSerialization.data(withJSONObject: header)
        let b = try! JSONSerialization.data(withJSONObject: body, options: .prettyPrinted)
        return h + Data("\n".utf8) + b
    }
}

final class CrashReportParserTests: XCTestCase {
    func testReadsTheCrashedThreadAndItsContext() throws {
        let r = try XCTUnwrap(CrashReportParser.parse(CrashFixture.ips()))
        XCTAssertEqual(r.appVersion, "0.6.0")
        XCTAssertEqual(r.build, "41")
        XCTAssertEqual(r.os, "macOS 26.6.2 (25G83)")
        XCTAssertEqual(r.model, "Mac14,6")
        XCTAssertEqual(r.exception, "EXC_BREAKPOINT (SIGTRAP)")
        XCTAssertEqual(r.termination, "SIGNAL: Trace/BPT trap: 5")
        XCTAssertEqual(r.queue, "com.apple.launchservices.open-queue", "the faulting thread, not the main one")
        XCTAssertEqual(r.frames, [
            "libdispatch.dylib  _dispatch_assert_queue_fail + 120",
            "libswift_Concurrency.dylib  swift_task_isCurrentExecutorImpl + 284",
            "MacRazer  closure #1 in UpdateChecker.relaunch(at:) + 52",
            "AppKit  _NSWorkspaceHandleLSOpenResult + 312",
            "MacRazer  +0x1234",
        ])
    }

    func testLeavesOutWhatIdentifiesThePersonOrTheMac() {
        let report = CrashReportParser.parse(CrashFixture.ips(
            asi: "Fatal error: /Users/jane/src/MacRazer/Foo.swift:12 boom"))!
        let json = CrashReportOutput.json(report)
        XCTAssertFalse(json.contains("jane"), json)
        XCTAssertFalse(json.contains("B5616992"), "crashReporterKey follows the Mac across reports")
        XCTAssertFalse(json.contains("98BFB84B"))
        XCTAssertEqual(report.message, "Fatal error: ~/src/MacRazer/Foo.swift:12 boom")
    }

    func testRedactsAnyHomeFolder() {
        XCTAssertEqual(CrashReportParser.redacted("/Users/jane.doe/Downloads/x.app and /Users/bob"),
                       "~/Downloads/x.app and ~")
        XCTAssertEqual(CrashReportParser.redacted("/usr/lib/system/libdispatch.dylib"),
                       "/usr/lib/system/libdispatch.dylib")
    }

    func testRefusesOtherAppsAndOtherReports() {
        XCTAssertNil(CrashReportParser.parse(CrashFixture.ips(bundleID: "com.example.other")))
        XCTAssertNil(CrashReportParser.parse(CrashFixture.ips(bundleID: nil)), "a swift run build")
        XCTAssertNil(CrashReportParser.parse(CrashFixture.ips(bugType: "288")), "a hang, not a crash")
        XCTAssertNil(CrashReportParser.parse(Data("not a report".utf8)))
        XCTAssertNil(CrashReportParser.parse(Data()))
    }

    func testCapsAFrameLine() {
        let r = CrashReportParser.parse(CrashFixture.ips(frames: 6, symbolLength: 5000))!
        let long = r.frames[5]
        XCTAssertEqual(long.count, CrashReportParser.maxFrameLine)
        XCTAssertTrue(long.hasPrefix("AppKit  xxx"), "the start, which names the code, is kept")
        XCTAssertTrue(long.hasSuffix("…"))
        XCTAssertEqual(r.frames[2], "MacRazer  closure #1 in UpdateChecker.relaunch(at:) + 52", "short ones untouched")
    }

    func testCapsTheStackDepth() {
        let r = CrashReportParser.parse(CrashFixture.ips(frames: 200))!
        XCTAssertEqual(r.frames.count, CrashReportParser.maxFrames)
    }
}

final class ExceptionNoteTests: XCTestCase {
    private let thrown = ExceptionNote.date("2026-12-07 18:48:13.9120 -0800")!

    private func text(_ reason: String? = "view has no window") -> String {
        ExceptionNoteText(NSException(name: .invalidArgumentException, reason: reason), thrown)
    }

    /// A crash log from a run launched a minute before `thrown`, with macOS's marker thread.
    private func ips(launch: String = "2026-12-07 18:47:13.0000 -0800", marker: Bool = true,
                     asi: String? = nil, logged: Bool = false) throws -> Data {
        let parts = CrashFixture.ips(asi: asi).split(separator: UInt8(ascii: "\n"), maxSplits: 1)
        var body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(parts[1])) as? [String: Any])
        body["pid"] = 812
        body["procLaunch"] = launch
        body["captureTime"] = "2026-12-07 18:48:14.0142 -0800"
        if marker {
            body["threads"] = (body["threads"] as! [[String: Any]]) + [[
                "id": 3, "name": "HIE: M_ 79ba824916e37f12 2026-12-07 18:48:13.913",
                "frames": [["symbol": "SOME_OTHER_THREAD_SWALLOWED_AT_LEAST_ONE_EXCEPTION", "imageIndex": 3]],
            ]]
        }
        if logged { body["lastExceptionBacktrace"] = [["symbol": "logged", "symbolLocation": 1, "imageIndex": 3]] }
        return Data(parts[0]) + Data("\n".utf8) + (try JSONSerialization.data(withJSONObject: body))
    }

    private func note(_ extra: String = "\nAppKit  -[NSPopover show] + 52") -> (Int) -> ExceptionNote? {
        let note = ExceptionNote(text("no window in /Users/jane/x") + extra)
        return { $0 == 812 ? note : nil }
    }

    func testReadsBackWhatWasWritten() throws {
        let note = try XCTUnwrap(ExceptionNote(text("two\nlines") + "\nAppKit  show + 52\nMacRazer  +0x12"))
        XCTAssertEqual(ExceptionNote.date(note.time), thrown)
        XCTAssertEqual(note.what, "NSInvalidArgumentException: two lines")
        XCTAssertEqual(note.frames, ["AppKit  show + 52", "MacRazer  +0x12"])
        XCTAssertEqual(ExceptionNote(text(nil))?.what, "NSInvalidArgumentException: ")
        XCTAssertNil(ExceptionNote(""))
        XCTAssertNil(ExceptionNote("not a time\nsomething"))
    }

    func testCutsALongReasonBetweenCharacters() throws {
        let note = try XCTUnwrap(ExceptionNote(text(String(repeating: "x", count: 499) + "👍🏽 and more")))
        XCTAssertEqual(note.what, "NSInvalidArgumentException: " + String(repeating: "x", count: 499))
    }

    func testTheReportSaysWhatWasSwallowedAndWhere() throws {
        let r = try XCTUnwrap(CrashReportParser.parse(ips(asi: "Fatal error: boom"), note: note()))
        let lines = try XCTUnwrap(r.message).components(separatedBy: " | ")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], "Fatal error: boom", "the crash's own message comes first")
        XCTAssertEqual(lines[1], "macOS swallowed an exception before the crash (HIE: M_ 79ba824916e37f12 2026-12-07 18:48:13.913).")
        XCTAssertTrue(lines[2].hasSuffix("NSInvalidArgumentException: no window in ~/x"), lines[2])
        XCTAssertEqual(r.exceptionFrames, ["AppKit  -[NSPopover show] + 52"])
    }

    func testTheMarkerCountsWithoutANote() throws {
        let r = try XCTUnwrap(CrashReportParser.parse(ips()))
        XCTAssertTrue(r.message?.hasPrefix("macOS swallowed an exception") ?? false)
        XCTAssertNil(r.exceptionFrames)
    }

    func testANoteFromAnotherRunWithTheSameProcessIDIsLeftOut() throws {
        let later = try ips(launch: "2026-12-07 18:48:14.0000 -0800", marker: false)
        let r = try XCTUnwrap(CrashReportParser.parse(later, note: note()))
        XCTAssertNil(r.message)
        XCTAssertNil(r.exceptionFrames)
    }

    func testTheLogsOwnExceptionStackWins() throws {
        let r = try XCTUnwrap(CrashReportParser.parse(ips(logged: true), note: note()))
        XCTAssertEqual(r.exceptionFrames, ["AppKit  logged + 1"])
    }

    func testOldNotesAreRemoved() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ExceptionNoteTests-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = ExceptionNotes(directory: dir)
        for pid in [1, 2] { try text().write(to: notes.url(pid: pid), atomically: true, encoding: .utf8) }
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-ExceptionNotes.keptFor - 60)], ofItemAtPath: notes.url(pid: 1).path)
        notes.removeOld()
        XCTAssertNil(notes.note(pid: 1))
        XCTAssertNotNil(notes.note(pid: 2))
    }
}

final class CrashReportOutputTests: XCTestCase {
    func testANormalReportIsUntouched() {
        let r = CrashReportParser.parse(CrashFixture.ips())!
        XCTAssertEqual(CrashReportOutput.fitted(r), r)
    }

    func testDeepFramesGoFirstAndTheTopIsKept() {
        var r = CrashReportParser.parse(CrashFixture.ips(frames: 60))!
        r.comment = "short"
        let limit = CrashReportOutput.size(r) - 500
        let fitted = CrashReportOutput.fitted(r, maxBytes: limit)
        XCTAssertLessThanOrEqual(CrashReportOutput.size(fitted), limit)
        XCTAssertEqual(Array(fitted.frames.prefix(5)), Array(r.frames.prefix(5)))
        XCTAssertEqual(fitted.frames.count + (fitted.framesDropped ?? 0), 60)
        XCTAssertEqual(fitted.comment, "short", "frames give way before the comment does")
    }

    func testTheWorstCaseStillFitsWithoutAComment() {
        // Every frame as long as a line can be, on both stacks, with the longest message and
        // termination: what's left after trimming must be under the limit, or Send can't work.
        let longest = String(repeating: "é", count: CrashReportParser.maxMessage * 2)
        var r = CrashReportParser.parse(CrashFixture.ips(frames: 60, asi: longest, symbolLength: 5000))!
        r.termination = String(longest.prefix(CrashReportParser.maxMessage))
        let fitted = CrashReportOutput.fitted(r)
        XCTAssertLessThanOrEqual(CrashReportOutput.size(fitted), CrashReportOutput.maxReportBytes)
        XCTAssertGreaterThanOrEqual(fitted.frames.count, 10, "the top of the stack is never cut")
        XCTAssertEqual(Array(fitted.frames.prefix(3)), Array(r.frames.prefix(3)))
    }

    func testTheCommentIsCutOnlyOnceFramesAreDown() {
        var r = CrashReportParser.parse(CrashFixture.ips(frames: 30))!
        r.comment = String(repeating: "😀", count: 2000)
        let fitted = CrashReportOutput.fitted(r, maxBytes: 4000)
        XCTAssertLessThanOrEqual(CrashReportOutput.size(fitted), 4000)
        XCTAssertEqual(fitted.frames.count, 10)
        XCTAssertGreaterThan(CrashReportOutput.size(fitted), 4000 - 8, "only as much comment as needed goes")
        XCTAssertTrue(fitted.comment?.allSatisfy { $0 == "😀" } ?? false, "cut between emoji, not inside one")
    }

    func testEscapedCharactersAreCutAtTheirJSONSize() {
        // Quotes, backslashes, newlines and slashes are two bytes each in the JSON.
        var r = CrashReportParser.parse(CrashFixture.ips(frames: 30))!
        r.comment = String(repeating: "\"\\\n/", count: 500)
        let fitted = CrashReportOutput.fitted(r, maxBytes: 4000)
        XCTAssertLessThanOrEqual(CrashReportOutput.size(fitted), 4000)
        XCTAssertGreaterThan(CrashReportOutput.size(fitted), 4000 - 2, "cut to the byte, not more")
    }

    func testAMultiScalarEmojiIsNeverLeftHalfBuilt() {
        // One character of seven scalars, joined. A cut between scalars would leave a broken family.
        let family = "👩‍👩‍👧‍👦"
        var r = CrashReportParser.parse(CrashFixture.ips(frames: 30))!
        r.comment = String(repeating: family, count: 300)
        let fitted = CrashReportOutput.fitted(r, maxBytes: 4000)
        XCTAssertLessThanOrEqual(CrashReportOutput.size(fitted), 4000)
        XCTAssertFalse(fitted.comment?.isEmpty ?? true, "some of the comment survives")
        XCTAssertTrue(fitted.comment?.allSatisfy { $0 == Character(family) } ?? false, "whole families only")
        XCTAssertGreaterThan(CrashReportOutput.size(fitted), 4000 - family.utf8.count, "within one family of the limit")
    }
}

final class CrashLogScannerTests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    private var scanner: CrashLogScanner!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("CrashLogScannerTests-\(UUID())")
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: "CrashLogScannerTests-\(UUID())")
        scanner = CrashLogScanner(directories: [dir, dir.appendingPathComponent("Retired")], defaults: defaults,
                                  exceptionNotes: ExceptionNotes(directory: dir))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    private func write(_ name: String, _ data: Data = CrashFixture.ips(), at date: Date) -> URL {
        let url = dir.appendingPathComponent(name)
        try! data.write(to: url)
        try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return url
    }

    func testTheFirstLookOnlyRecordsWhereItStarted() {
        let now = Date()
        write("MacRazer-2026-01-01-000000.ips", at: now.addingTimeInterval(-86400))
        XCTAssertNil(scanner.takeNewCrash(now: now), "a crash from before the feature isn't offered")
        XCTAssertEqual(defaults.object(forKey: CrashLogScanner.handledThroughKey) as? Date, now)
    }

    func testOffersTheNewestCrashOnceAndCountsThemAll() throws {
        let start = Date().addingTimeInterval(-1000)
        defaults.set(start, forKey: CrashLogScanner.handledThroughKey)
        write("MacRazer-old.ips", at: start.addingTimeInterval(-10))
        write("MacRazer-a.ips", at: start.addingTimeInterval(10))
        var newer = CrashFixture.ips()
        newer = Data(String(decoding: newer, as: UTF8.self).replacingOccurrences(of: "0.6.0", with: "0.6.1").utf8)
        write("MacRazer-b.ips", newer, at: start.addingTimeInterval(20))
        write("OtherApp-c.ips", at: start.addingTimeInterval(30))

        let found = try XCTUnwrap(scanner.takeNewCrash())
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found.report.appVersion, "0.6.1", "the newest")
        XCTAssertNil(scanner.takeNewCrash(), "each crash is offered once")
    }

    func testLooksInRetiredToo() throws {
        let start = Date().addingTimeInterval(-1000)
        defaults.set(start, forKey: CrashLogScanner.handledThroughKey)
        let retired = dir.appendingPathComponent("Retired")
        try FileManager.default.createDirectory(at: retired, withIntermediateDirectories: true)
        let url = retired.appendingPathComponent("MacRazer-r.ips")
        try CrashFixture.ips().write(to: url)
        XCTAssertNotNil(scanner.takeNewCrash())
    }

    func testAFileThatWontParseIsPassedOverButStillMarkedHandled() {
        let start = Date().addingTimeInterval(-1000)
        defaults.set(start, forKey: CrashLogScanner.handledThroughKey)
        write("MacRazer-a.ips", at: start.addingTimeInterval(10))
        write("MacRazer-hang.ips", CrashFixture.ips(bugType: "288"), at: start.addingTimeInterval(20))
        XCTAssertEqual(scanner.takeNewCrash()?.count, 1, "the crash behind the hang is offered, and the hang isn't counted")
        write("MacRazer-hang2.ips", CrashFixture.ips(bugType: "288"), at: Date().addingTimeInterval(-5))
        XCTAssertNil(scanner.takeNewCrash())
        XCTAssertNil(scanner.takeNewCrash(), "and not looked at again")
    }

    func testCountsOnlyCrashesItWouldOffer() throws {
        let start = Date().addingTimeInterval(-1000)
        defaults.set(start, forKey: CrashLogScanner.handledThroughKey)
        for i in 0..<3 { write("MacRazer-dev\(i).ips", CrashFixture.ips(bundleID: nil), at: start.addingTimeInterval(Double(10 + i))) }
        write("MacRazer-app.ips", at: start.addingTimeInterval(5))
        XCTAssertEqual(try XCTUnwrap(scanner.takeNewCrash()).count, 1, "the swift run crashes aren't this app quitting")
    }

    func testCrashesWhileNotAskingAreNeverOfferedLater() {
        let start = Date().addingTimeInterval(-1000)
        defaults.set(start, forKey: CrashLogScanner.handledThroughKey)
        write("MacRazer-while-off.ips", at: start.addingTimeInterval(10))
        scanner.skipAll()
        XCTAssertNil(scanner.takeNewCrash(), "turning it back on starts from then, not from before")
        write("MacRazer-after.ips", at: Date().addingTimeInterval(5))
        XCTAssertEqual(scanner.takeNewCrash()?.count, 1)
    }

    func testDontAskAgainIsRemembered() {
        XCTAssertTrue(scanner.isOffering)
        scanner.isOffering = false
        XCTAssertFalse(CrashLogScanner(directories: [dir], defaults: defaults).isOffering)
    }
}

@MainActor
final class CrashReportModelTests: XCTestCase {

    private func model() -> CrashReportModel {
        CrashReportModel(report: CrashReportParser.parse(CrashFixture.ips())!)
    }

    func testSendsWhatThePersonAdded() async {
        let m = model()
        final class Box: @unchecked Sendable { var report: CrashReport? }
        let box = Box()
        m.deliver = { box.report = $0; return .sent }
        m.comment = "  clicked Update  "
        m.replyEmail = "jane@example.com"
        await m.send()
        XCTAssertEqual(m.state, .sent)
        XCTAssertEqual(box.report?.comment, "clicked Update")
        XCTAssertEqual(box.report?.replyEmail, "jane@example.com")
        XCTAssertFalse(m.canSend, "sent once")
    }

    func testABadEmailBlocksSend() {
        let m = model()
        m.deliver = { _ in .sent }
        m.replyEmail = "not an email"
        XCTAssertFalse(m.canSend)
        XCTAssertNil(m.finalReport().replyEmail)
    }

    func testNothingToSendToMeansNoSend() {
        XCTAssertFalse(model().canSend)
    }

    func testAFailedSendCanBeTriedAgain() async {
        let m = model()
        m.deliver = { _ in .unavailable }
        await m.send()
        guard case .failed(let message) = m.state else { return XCTFail("\(m.state)") }
        XCTAssertTrue(m.canSend)
        XCTAssertTrue(message.contains("internet connection"))
        XCTAssertTrue(message.hasSuffix("email it to us at contact@macrazer.com."))
    }

    func testRefusedDoesNotPointToAGitHubButtonThisWindowLacks() {
        let message = CrashReportModel.sendFailure(.refused)
        XCTAssertFalse(message.contains("GitHub"))
        XCTAssertTrue(message.hasSuffix("You can still email it to us at contact@macrazer.com."))
        XCTAssertTrue(DeviceTestView.sendFailure(.refused).contains("Open a GitHub issue"))
    }

    func testTheDailyCapSaysSo() async {
        let m = model()
        m.deliver = { _ in .tooMany }
        await m.send()
        XCTAssertEqual(m.state, .failed(CrashReportModel.sendFailure(.tooMany)))
        XCTAssertTrue(CrashReportModel.sendFailure(.tooMany).contains("too many from here today"))
    }

    func testTheEmailInsteadCarriesTheReportAndTheComment() throws {
        let m = model()
        m.comment = "Opened the popover"
        m.replyEmail = "person@example.com"
        let components = try XCTUnwrap(URLComponents(url: m.mailInstead, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "mailto")
        XCTAssertEqual(components.path, "contact@macrazer.com")
        let body = try XCTUnwrap(components.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertTrue(body.hasPrefix("Opened the popover\n\n{"))
        XCTAssertLessThanOrEqual(m.mailInstead.absoluteString.count, ProjectLinks.maxMailLink)
    }

    func testWhereItCrashedIsTheFirstFrameInOurOwnCode() {
        XCTAssertEqual(model().whereItCrashed, "closure #1 in UpdateChecker.relaunch(at:) + 52")
    }

    func testTheFeatureIsOnExactlyWhenTheWorkerIs() {
        XCTAssertNil(CrashReporting.deliver(to: nil), "no Worker: no window, no scan, no setting")
        XCTAssertNotNil(CrashReporting.deliver(to: URL(string: "https://example.com/v1/crash-report")!))
        XCTAssertEqual(CrashReporting.isAvailable, WorkerEndpoint.crashReports != nil)
        XCTAssertEqual(WorkerEndpoint.resolve(environment: nil, bundled: "https://reports.example.com", isPackaged: true)?
            .appendingPathComponent("v1/crash-report").absoluteString, "https://reports.example.com/v1/crash-report")
    }
}

final class CrashReportWorkerFixtureTests: XCTestCase {
    /// Every field set, so the Worker's schema sees them all.
    static func fullReport() -> CrashReport {
        CrashReport(
            appVersion: "0.8.0", build: "52", os: "macOS 26.1 (25B78)", model: "Mac14,6",
            cpu: "ARM-64", translated: false, time: "2026-11-07 18:23:32.0000 +0200",
            exception: "EXC_BREAKPOINT (SIGTRAP)", codes: "0x0000000000000001, 0x00000001a2b3c4d5",
            termination: "SIGNAL: Trace/BPT trap: 5",
            message: "Fatal error: Unexpectedly found nil while unwrapping an Optional value",
            queue: "com.apple.main-thread",
            frames: [
                "libswiftCore.dylib  _assertionFailure(_:_:file:line:flags:) + 172",
                "MacRazer  MouseController.refresh() + 412",
                "AppKit  -[NSApplication run] + 476",
            ],
            exceptionFrames: ["CoreFoundation  __exceptionPreprocess + 176"],
            framesDropped: 3,
            incident: "5E0C7B1A-8F43-4C2B-9D7E-1A2B3C4D5E6F",
            comment: "Clicked Refresh Now.\nThe mouse was asleep.",
            replyEmail: "person@example.com")
    }

    private static var fixture: URL { WorkerFixtures.url("crash-report.json") }

    /// The Worker's tests check it accepts this file. Run with UPDATE_WORKER_FIXTURE=1 to
    /// rewrite it after changing the report.
    func testTheWorkerGetsEveryField() throws {
        let json = CrashReportOutput.json(Self.fullReport()) + "\n"
        if ProcessInfo.processInfo.environment["UPDATE_WORKER_FIXTURE"] == "1" {
            try json.write(to: Self.fixture, atomically: true, encoding: .utf8)
        }
        func parsed(_ data: Data) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        }
        XCTAssertEqual(try parsed(Data(contentsOf: Self.fixture)), try parsed(Data(json.utf8)), """
            The crash report's format changed. Rewrite the fixture with UPDATE_WORKER_FIXTURE=1 swift test \
            --filter CrashReportWorkerFixtureTests, update src/crash.ts in SorcRR/macrazer-worker to match, and run its tests.
            """)
    }

    func testTheRequestIsCompactJSONToTheEndpoint() throws {
        let endpoint = URL(string: "https://example.com/v1/crash-report")!
        let request = CrashReportSender.request(Self.fullReport(), to: endpoint)
        XCTAssertEqual(request.url, endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let decoded = try JSONDecoder().decode(CrashReport.self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(decoded, Self.fullReport())
    }
}
