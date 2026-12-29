// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest

/// Every call macOS can answer with a permission prompt, or that opens System Settings, by file.
/// A new one fails here: first make sure it can't repeat with nobody asking (`AccessRetry.swift`),
/// then add it with what limits it.
final class AccessCallSitesTests: XCTestCase {
    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")

    /// How often `pattern` appears in each source file, comments left out.
    private func calls(_ pattern: String) throws -> [String: Int] {
        let regex = try NSRegularExpression(pattern: pattern)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 50, "the sources went missing")
        var found: [String: Int] = [:]
        for file in files {
            let code = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0 }.joined(separator: "\n")
            let count = regex.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
            if count > 0 { found[file.lastPathComponent] = count }
        }
        return found
    }

    func testOpeningAHIDDevice() throws {
        XCTAssertEqual(try calls(#"IOHID(Device|Manager)Open\("#), [
            "AccessRetry.swift": 1, // the gate itself
            "ButtonCapture.swift": 1, // the device test, once a step
            "DeviceTestDpiButton.swift": 1, // the device test, once a step
            "DeviceTestSideKeypad.swift": 1, // the device test, once a step
            "DpiPrivateKeys.swift": 4, // checks Input Monitoring first
            "GestureDebugLog.swift": 2, // a debug switch, once a launch
            "SideKeyListener.swift": 3, // checks Input Monitoring first
        ])
    }

    func testMakingAnEventTap() throws {
        XCTAssertEqual(try calls(#"\.tapCreate\("#), [
            "ButtonRemapper.swift": 1, // tapRefusals
            "DeviceTestSideKeys.swift": 1, // the device test, once a step
            "RemapCheck.swift": 1, // the command line check
            "ScrollSettings.swift": 1, // failures
        ])
    }

    func testPuttingAnEventTapBack() throws {
        XCTAssertEqual(try calls(#"\.tapEnable\([^\n]*enable: true"#), [
            "ButtonRemapper.swift": 3, // tapOutage, installTapIfNeeded, installTap
            "DeviceTestSideKeys.swift": 2, // while the device test's step runs
            "RemapCheck.swift": 2, // the command line check
            "ScrollSettings.swift": 2, // restarts
        ])
    }

    func testPostingAnEvent() throws {
        XCTAssertEqual(try calls(#"\.post\(tap:"#), [
            "ButtonRemapper.swift": 5, // `apply` checks Accessibility
            "DockSwipe.swift": 1, // `dockSwipeTracker(for:)` checks Accessibility
        ])
    }

    func testAskingOutright() throws {
        XCTAssertEqual(try calls(#"refreshAccessibility\(prompt: true|IOHIDRequestAccess\(|CGRequest\w+Access\("#), [
            "ButtonRemapper.swift": 1, // once a run, and from a button
            "Permissions.swift": 2, // the setup window's buttons
            "RemapCheck.swift": 1, // the command line check
            "RemapView.swift": 2, // Re-check
            "RemapWindowController.swift": 1, // the user opened Configure Buttons
            "SettingsView.swift": 1, // Re-check
        ])
    }

    func testOpeningSystemSettings() throws {
        XCTAssertEqual(try calls(#"SystemSettingsPanes\.open"#), [
            "AppDelegate.swift": 1, "ButtonRemapper.swift": 1, "Permissions.swift": 2,
            "RemapView.swift": 2, "SettingsView.swift": 1, // buttons, every one
        ])
    }
}
