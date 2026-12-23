// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Send, and the contract between the app's report and the Worker that takes it
/// (SorcRR/macrazer-worker, private), through the fixtures in Fixtures/worker/.
final class DeviceReportSenderTests: XCTestCase {
    private let endpoint = URL(string: "https://reports.example/v1/device-report")!

    // MARK: The full report, shared with the Worker's tests

    /// Every field set, so the Worker's schema is checked against all of them, except
    /// `accessory`, which only a keyboard or mousepad report has (`AccessoryTestTests.accessoryReport`,
    /// the Worker's accessory-report.json). Add any new field here too; `testTheWorkerGetsEveryField` then fails until the fixture and the
    /// Worker's `validate.ts` catch up.
    static func fullReport() -> DeviceReport {
        let exchange = RecordingChannel.Exchange(commandClass: 0x04, commandId: 0x85, transactionId: 0x1F, status: 0x02,
                                                 response: [1, 0x19, 0, 0x19, 0, 0, 0, 0], error: nil, milliseconds: 38)
        let failed = RecordingChannel.Exchange(commandClass: 0x00, commandId: 0x81, transactionId: 0xFF, status: nil,
                                               response: [], error: "Device command timed out", milliseconds: 412)
        func attempts(_ answered: UInt8) -> [DeviceReport.TransactionResult] {
            DeviceProbe.knownTransactionIds.map {
                .init(id: $0, answered: $0 == answered, refused: false, groups: $0 == answered ? ["LOGO"] : [],
                      error: $0 == answered ? nil : "Device command timed out")
            }
        }
        var report = DeviceReport(
            appVersion: "0.6.0", macOSVersion: "26.6.2",
            device: .init(vendorID: 0x1532, productID: 0x00DB, name: "Razer Cobra HyperSpeed", connection: .dongle,
                          interfaces: [.init(productID: 0x00DB, product: "Razer Cobra HyperSpeed", usagePage: 1, usage: 2,
                                             maxFeatureReportSize: 90, maxInputReportSize: 8, transport: "USB")],
                          controlInterface: 0),
            registry: RazerDevices.info(pid: 0x00DB).map(DeviceReport.Registry.init),
            identify: .init(outcome: .passed,
                            data: .init(firmware: "v1.0", standardAttempts: attempts(0x1F), dpiAttempts: attempts(0x1F),
                                        lightingAttempts: attempts(0x1F), standardId: 0x1F, lightingId: 0x1F,
                                        otherInterfaces: [.init(usagePage: 0x01, usage: 0x06, attempts: attempts(0x1F))]),
                            error: nil, exchanges: [exchange, failed]),
            battery: .init(outcome: .passed, data: .init(raw: 92, percent: 36, charging: false), exchanges: [exchange]),
            dpi: .init(outcome: .passed,
                       data: .init(original: 6400, test: 6350, readBack: 6350, restored: true,
                                   stages: [400, 800, 1600, 3200, 6400], firstStageNumber: 1, activeStageByte: 4,
                                   maxProbe: 26000, onboardSlot: 2),
                       exchanges: [exchange]),
            polling: .init(outcome: .passed, data: .init(original: 500, test: 1000, readBack: 1000, restored: true)),
            lighting: .init(outcome: .passed,
                            // Every group name the app sends, so the Worker's schema sees them all.
                            data: .init(groups: Dictionary(uniqueKeysWithValues: (DeviceProbe.ledGroups + DeviceProbe.effectZoneGroups)
                                            .enumerated().map { i, g in (g.name, UInt8(10 + i)) }), dimShown: true, redShown: true, dimmed: true,
                                        turnedRed: true, restored: true, onboardSlot: 2, redSkipped: true)),
            // 0c:223 is AC Home: consumer usages run past two hex digits.
            // The keys: a ⌃V from hardware, a ⌘C a remapper posted, and Shift pressed alone.
            buttons: .init(outcome: .passed, data: .init(seen: ["09:04", "09:05", "07:1e", "0c:223"], keys: [
                .init(keyCode: 9, modifiers: ["control"], postedBy: nil),
                .init(keyCode: 8, modifiers: ["command"], postedBy: "Razer Synapse"),
                .init(keyCode: 56, modifiers: ["shift"], postedBy: nil),
            ], unheard: 2, events: [
                .init(ms: 0, dpi: 1600, slot: 1),
                .init(ms: 900, input: "09:04"),
                .init(ms: 2100, dpi: 3200),
                .init(ms: 3400, slot: 2),
            ]), error: "none"),
            // Every read the app makes, so the Worker's schema sees every name and LED id,
            // and every kind of answer.
            capabilities: .init(reads: DeviceTestSteps.capabilityReads.enumerated().map { i, read in
                let answers: [DeviceReport.CapabilityAnswer] = [.answered, .failed, .notSupported, .noAnswer]
                let answer = answers[i % answers.count]
                return .init(name: read.name, commandClass: read.report.commandClass, commandId: read.report.commandId,
                             led: read.report.commandClass == 0x0F ? read.report.arguments[1] : nil, answer: answer,
                             response: answer == .answered
                                 ? Array(read.report.arguments.prefix(DeviceTestSteps.capabilityResponseBytes)) : nil)
            }, buttonTable: [.init(id: 0x04, block: [0x01, 0x01, 0x04, 0, 0, 0, 0]),
                             .init(id: 0x80, block: [0x00, 0x01, 0x00, 0, 0, 0, 0])]),
            // A dongle report never has this; here so the Worker's schema sees every field.
            bluetooth: .init(services: [BLEProtocol.serviceUUID, "180F"], razerService: true, pnpVendorID: 0x068E,
                             pnpProductID: 0x00DC, pnpVersion: 0x0100, batteryLevel: 64, error: "an example error"),
            dpiButton: .init(
                driver: .init(events: [.init(ms: 3000, report: 4, length: 9, bytes: "0404d20000000000"),
                                       .init(ms: 3400, report: 6, length: 9), .init(ms: 3500, length: 8, bytes: "0102"),
                                       .init(ms: 3600, report: 1, length: 0, button: 6, down: true),
                                       .init(ms: 3700, report: 1, length: 0, button: 6, down: false)],
                              linkDropped: true, askedAt: 400, mode: 3, modeAfter: 3, dpiBefore: "0190", dpiAfter: "0190",
                              eventsDropped: 4, listenedUntil: 3900),
                driverWrite: .written, restored: false),
            software: .init(razer: ["Razer Synapse", "RzEngineMonService"], mouseTaps: ["BetterTouchTool"]),
            verdict: nil, comment: "Works on my Mac.\nSide buttons too.", credit: "@someone",
            replyEmail: "person@example.com", exchangesDropped: ["lighting"])
        report.polling.error = "an example error"
        // Every field, both kinds of entry: one that took the stand-in and came back, one the
        // mouse didn't take.
        report.sideKeypad = .init(seize: ["e00002c1", "0"], seizedHeard: true, seizedReachedMac: false, slot: 2,
                                  entries: [.init(id: 0x40, original: [2, 2, 0, 0x1E, 0, 0, 0], standIn: 0x6B,
                                                  written: true, readBack: true, restored: true),
                                            .init(id: 0x50, original: [2, 2, 0, 0x1E, 0, 0, 0], standIn: 0x6C,
                                                  written: false, readBack: false, restored: true)],
                                  heard: ["07:6b", "07:1e"], tapSaw: ["07:6b"], restored: true)
        // Every field: a row's key matched with its copies, a key outside the row heard only
        // by the tap first, and every problem on.
        report.sideKeys = .init(
            permissions: .init(inputMonitoring: true, accessibility: false, listener: true, tap: true),
            secureInput: .init(atStart: false, atEnd: true),
            clock: .init(numer: 125, denom: 3, stamps: "nanoseconds"),
            keyboards: [.init(interface: 0, transport: "Bluetooth Low Energy", elements: 12, reportIDs: [6]),
                        .init(interface: nil, transport: nil, elements: 279, reportIDs: [0, 1])],
            keys: [.init(order: 1, index: 1, usage: 0x1E, downs: 3, ups: 3, copies: 6, copyGapUs: 310, tapDowns: 3, tapUps: 3,
                         matched: 3, tapFirst: 0, stampUs: .init(min: 0, mid: 0, max: 40),
                         arrivalUs: .init(min: 300, mid: 450, max: 900), keyboardTypes: [40]),
                   .init(order: 2, index: nil, usage: 0x04, downs: 1, ups: 1, copies: 0, copyGapUs: nil, tapDowns: 1, tapUps: 0,
                         matched: 0, tapFirst: 1, stampUs: .init(min: -20, mid: -20, max: -20),
                         arrivalUs: .init(min: -1500, mid: -1500, max: -1500), keyboardTypes: nil)],
            keysDropped: 3,
            other: ["0c:e9", "09:04"],
            model: .init(inTable: true, rowKeys: 12, rowHeard: 1, extra: 1),
            unmatchedTap: 2, unmatchedMouse: 1, repeatsFromMouse: true, posted: ["Razer Synapse"],
            seconds: 42, ended: .timeout)
        report.verdict = report.currentVerdict()
        return report
    }

    private static var fixture: URL { WorkerFixtures.url("full-report.json") }

    /// The Worker's tests check it accepts this file, and that it computes the same verdict.
    /// Run with UPDATE_WORKER_FIXTURE=1 to rewrite it after changing the report.
    func testTheWorkerGetsEveryField() throws {
        let json = DeviceReportOutput.json(Self.fullReport(), forPublic: false) + "\n"
        if ProcessInfo.processInfo.environment["UPDATE_WORKER_FIXTURE"] == "1" {
            try json.write(to: Self.fixture, atomically: true, encoding: .utf8)
        }
        // Compared as parsed JSON, not text: another Foundation (CI's macOS) may space or
        // escape the same report differently.
        func parsed(_ data: Data) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        }
        let onDisk = try parsed(Data(contentsOf: Self.fixture))
        XCTAssertEqual(onDisk, try parsed(Data(json.utf8)), """
            The report's format changed. Rewrite the fixture with UPDATE_WORKER_FIXTURE=1 swift test \
            --filter DeviceReportSenderTests, update src/validate.ts in SorcRR/macrazer-worker to match, and run its tests.
            """)
    }

    // MARK: Sending

    func testStatusesMapToWhatThePersonIsTold() {
        XCTAssertEqual(DeviceReportSender.outcome(status: 200), .sent)
        XCTAssertEqual(DeviceReportSender.outcome(status: 429), .tooMany)
        for refused in [400, 404, 405, 413, 415] { XCTAssertEqual(DeviceReportSender.outcome(status: refused), .refused) }
        for down in [0, 500, 502, 503] { XCTAssertEqual(DeviceReportSender.outcome(status: down), .unavailable) }
    }

    func testTheRequestCarriesTheReplyEmailAsCompactJSON() throws {
        let request = DeviceReportSender.request(Self.fullReport(), to: endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.timeoutInterval, DeviceReportSender.timeout)
        let body = try XCTUnwrap(request.httpBody)
        let decoded = try JSONDecoder().decode(DeviceReport.self, from: body)
        XCTAssertEqual(decoded.replyEmail, "person@example.com", "Send is the one way out that carries it")
        XCTAssertEqual(decoded, Self.fullReport())
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("\n  "), "compact, not pretty")
    }

    /// The session's cap on a whole request beats the request's own, longer wait.
    func testTheSessionLetsAReportWaitItsFullTime() {
        let session = WorkerSession.shared.configuration
        XCTAssertGreaterThanOrEqual(session.timeoutIntervalForResource, DeviceReportSender.timeout)
        XCTAssertEqual(session.timeoutIntervalForRequest, 10, "everything else still gives up quickly")
    }

    func testTheRequestAlwaysFitsTheWorkersCap() throws {
        var report = Self.fullReport()
        let many = Array(repeating: report.dpi.exchanges[0], count: RecordingChannel.maxExchanges)
        report.identify.exchanges = many; report.dpi.exchanges = many; report.battery.exchanges = many
        report.comment = String(repeating: "👩‍👩‍👧‍👦", count: 700)
        let body = try XCTUnwrap(DeviceReportSender.request(report, to: endpoint).httpBody)
        XCTAssertLessThanOrEqual(body.count, DeviceReportOutput.maxReportBytes)
    }

    func testSendReportsWhatCameBack() async {
        func answering(_ status: Int) -> DeviceReportSender.Transport {
            { request in (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
        }
        let report = Self.fullReport()
        let sent = await DeviceReportSender.send(report, to: endpoint, transport: answering(200))
        XCTAssertEqual(sent, .sent)
        let limited = await DeviceReportSender.send(report, to: endpoint, transport: answering(429))
        XCTAssertEqual(limited, .tooMany)
        let offline = await DeviceReportSender.send(report, to: endpoint) { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(offline, .unavailable)
    }

    /// The real thing, end to end: this app's request, a real URLSession, and the Worker in
    /// Cloudflare's runtime. Skipped unless MACRAZER_WORKER_URL points at one, such as
    /// `npx wrangler dev` in the Worker's repository (http://127.0.0.1:8787). An origin, the
    /// same as `WorkerEndpoint` takes it, so one variable serves both.
    func testSendReachesARunningWorker() async throws {
        guard let url = WorkerEndpoint.parse(ProcessInfo.processInfo.environment[WorkerEndpoint.environmentKey])?
            .appendingPathComponent("v1/device-report") else {
            throw XCTSkip("Set MACRAZER_WORKER_URL to a running Worker to run this.")
        }
        let outcome = await DeviceReportSender.send(Self.fullReport(), to: url)
        XCTAssertEqual(outcome, .sent)
    }

    // MARK: After sending

    func testTheThankYouSaysWhatTheReportMeans() {
        func verdict(_ known: Bool, _ outcomes: [DeviceReport.Outcome]) -> DeviceTestVerdict {
            DeviceTestVerdict.make(knownFullySupported: known, steps: zip(["Identify", "Battery", "DPI", "Polling rate", "Lighting"], outcomes).map { ($0, $1) })
        }
        let all = [DeviceReport.Outcome](repeating: .passed, count: 5)
        XCTAssertEqual(verdict(true, all).thankYou(firmware: "v1.0"),
                       "Your mouse is already fully supported, and your report confirms it on firmware v1.0. It helps keep the supported list accurate.")
        XCTAssertTrue(verdict(false, all).thankYou(firmware: nil).hasPrefix("Everything worked."))
        XCTAssertEqual(verdict(true, [.passed, .passed, .failed, .passed, .failed]).thankYou(firmware: nil),
                       "Your mouse should be fully supported, but DPI and Lighting didn't work. Your report shows us what to fix.")
        XCTAssertTrue(verdict(false, [.passed, .failed, .failed, .failed, .passed]).thankYou(firmware: nil)
            .hasPrefix("Battery, DPI and Polling rate didn't work"))
        XCTAssertTrue(verdict(true, [.passed, .skipped, .passed, .passed, .passed]).thankYou(firmware: nil)
            .hasPrefix("Some steps were skipped"), "a skipped step never reads as a confirmation")
    }
}
