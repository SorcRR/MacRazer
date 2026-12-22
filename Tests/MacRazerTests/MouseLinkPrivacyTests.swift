// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The link store holds device keys, which can be serial numbers. It stays on this Mac: nothing
/// that builds a device report, usage stats, a crash report, an issue report or a log reads it,
/// and its own code writes no log.
final class MouseLinkPrivacyTests: XCTestCase {
    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/MacRazer")

    private func source(_ name: String) throws -> String {
        try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8)
    }

    /// Files whose output leaves the Mac or lands in a log a person sends.
    private func outgoingFiles() throws -> [String] {
        let all = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path)
        let prefixes = ["DeviceReport", "DeviceTest", "UsageStats", "AnonymousCountReporter", "CrashReport",
                        "IssueReport", "GestureDebugLog", "AccessoryTest", "ReportComment", "ReportWindowText"]
        let files = all.filter { name in name.hasSuffix(".swift") && prefixes.contains { name.hasPrefix($0) } }
        XCTAssertGreaterThan(files.count, 10, "the list of outgoing files went missing")
        return files
    }

    func testNothingThatLeavesTheMacReadsTheLinks() throws {
        for file in try outgoingFiles() {
            let text = try source(file)
            for name in ["MouseLink", "mouseLinks", MouseLinkStore.defaultsKey, "linkSighting", "MouseSighting"] {
                XCTAssertFalse(text.contains(name), "\(file) mentions \(name)")
            }
        }
    }

    func testTheLinkCodeWritesNoLog() throws {
        for file in ["MouseLinks.swift", "MouseLinkPrompt.swift", "MouseLinksPage.swift"] {
            let text = try source(file)
            for call in ["GestureDebugLog", "NSLog(", "print(", "os_log", "Logger(", "standardError"] {
                XCTAssertFalse(text.contains(call), "\(file) calls \(call)")
            }
        }
    }

    func testTheSightingIsNotLogged() throws {
        // The controller is the one other place that holds a sighting.
        let text = try source("MouseController.swift")
        for line in text.split(separator: "\n") where line.contains("GestureDebugLog.log") || line.contains("NSLog(") {
            XCTAssertFalse(line.contains("rawKey") || line.contains("sighting") || line.contains("mouseLinks"),
                           "a log line names a device key: \(line)")
        }
    }
}
