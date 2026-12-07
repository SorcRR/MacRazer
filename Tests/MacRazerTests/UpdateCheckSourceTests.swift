// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Where the update check asks: the Worker first when the build has one, GitHub otherwise and
/// whenever the Worker fails. The Worker must never be the reason an update goes unseen.
@MainActor
final class UpdateCheckSourceTests: XCTestCase {
    private let worker = URL(string: "https://reports.example.org/v1/releases?app=0.6.0")!
    private let github = ProjectLinks.releasesAPI
    private let list = Data(#"[{"tag_name":"v0.6.0","body":"Notes","prerelease":false,"draft":false}]"#.utf8)

    private func answer(_ status: Int, _ data: Data) -> UpdateChecker.Fetch {
        { url in (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!) }
    }

    private func never(_ name: String) -> UpdateChecker.Fetch {
        { _ in XCTFail("asked \(name)"); throw URLError(.cancelled) }
    }

    func testAsksTheWorkerFirstAndGitHubNotAtAll() async throws {
        let releases = try await UpdateChecker.fetchReleases(worker: worker, github: github,
                                                             viaWorker: answer(200, list), viaGitHub: never("GitHub"))
        XCTAssertEqual(releases.map(\.version), ["0.6.0"])
    }

    func testFallsBackToGitHubWhenTheWorkerFailsInAnyWay() async throws {
        let failures: [UpdateChecker.Fetch] = [
            answer(502, Data(#"{"ok":false,"error":"upstream"}"#.utf8)),
            answer(200, Data("not json".utf8)),
            { _ in throw URLError(.timedOut) },
        ]
        for failure in failures {
            let releases = try await UpdateChecker.fetchReleases(worker: worker, github: github,
                                                                 viaWorker: failure, viaGitHub: answer(200, list))
            XCTAssertEqual(releases.map(\.version), ["0.6.0"])
        }
    }

    func testABuildWithoutAWorkerAsksGitHubOnly() async throws {
        let releases = try await UpdateChecker.fetchReleases(worker: nil, github: github,
                                                             viaWorker: never("the Worker"), viaGitHub: answer(200, list))
        XCTAssertEqual(releases.map(\.version), ["0.6.0"])
    }

    func testAGitHubErrorIsAFailedCheckNotAnEmptyList() async {
        do {
            _ = try await UpdateChecker.fetchReleases(worker: nil, github: github, viaWorker: never("the Worker"),
                                                      viaGitHub: answer(403, Data(#"{"message":"rate limit"}"#.utf8)))
            XCTFail("a 403 must throw, so the throttle isn't spent on it")
        } catch {}
    }

    func testTheWorkerURLNamesTheMiceAndNothingAboutTheMac() {
        let base = URL(string: "https://reports.example.org")
        let mice = [
            UsagePing.Mouse(pid: 0xDB, name: "Razer Cobra HyperSpeed", link: "dongle", supported: true),
            UsagePing.Mouse(pid: 0x99, name: "Basilisk V3 X.2 & co", link: "bluetooth", supported: false),
        ]
        let url = WorkerEndpoint.releases(appVersion: "0.6.1", mice: mice, base: base)!
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.map(\.name), ["app", "mouse", "mouse"])
        XCTAssertEqual(items[1].value, "00db.dongle.1.Razer Cobra HyperSpeed")
        XCTAssertEqual(items[2].value, "0099.bluetooth.0.Basilisk V3 X.2 & co")
        // The & in a name is escaped, not a new parameter.
        XCTAssertTrue(url.absoluteString.contains("%26"))
        let five = Array(repeating: mice[0], count: 5)
        XCTAssertEqual(URLComponents(url: WorkerEndpoint.releases(appVersion: "0.6.1", mice: five, base: base)!,
                                     resolvingAgainstBaseURL: false)!.queryItems!.count, 5)
    }

    func testTheWorkerURLCarriesOnlyTheAppVersion() {
        let base = URL(string: "https://reports.example.org")
        XCTAssertEqual(WorkerEndpoint.releases(appVersion: "0.6.0", base: base)?.absoluteString,
                       "https://reports.example.org/v1/releases?app=0.6.0")
        XCTAssertEqual(WorkerEndpoint.releases(appVersion: nil, base: base)?.absoluteString,
                       "https://reports.example.org/v1/releases?app=dev")
        XCTAssertNil(WorkerEndpoint.releases(appVersion: "0.6.0", base: nil))
    }

    /// The Worker reads a "+" as a space, as a form decoder does.
    func testAPlusArrivesAsAPlus() {
        let base = URL(string: "https://reports.example.org")
        let mouse = UsagePing.Mouse(pid: 0x99, name: "Pro+ Edition", link: "wired", supported: false)
        let url = WorkerEndpoint.releases(appVersion: "0.9.0+abc", mice: [mouse], count: true, base: base)!
        XCTAssertEqual(url.absoluteString,
                       "https://reports.example.org/v1/releases?app=0.9.0%2Babc&mouse=0099.wired.0.Pro%2B%20Edition&count=1")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.map(\.value), ["0.9.0+abc", "0099.wired.0.Pro+ Edition", "1"])
        XCTAssertEqual(WorkerEndpoint.download(tag: "v1.0+x", base: base)?.absoluteString,
                       "https://reports.example.org/v1/download?via=update&tag=v1.0%2Bx")
    }

    /// A Razer mouse on Bluetooth MacRazer can't control there is counted, so the stats say
    /// which Bluetooth models to add. One it controls is the opened mouse, never a second.
    func testTheCountsCountAnUnknownBluetoothMouse() {
        let cobraPro = HIDDevice.BluetoothProduct(pid: 0x00AF, name: "Cobra Pro")
        let cobraHS = HIDDevice.BluetoothProduct(pid: 0x00DC, name: "Cobra HS")
        let mice = UsageStatsPolicy.connectedMice(opened: nil, plugged: [], bluetooth: [cobraPro, cobraHS, cobraPro])
        XCTAssertEqual(mice, [UsagePing.Mouse(pid: 0x00AF, name: "Cobra Pro", link: "bluetooth", supported: false)])
        // Next to its dongle: the dongle row is the model, the Bluetooth ID its own mouse.
        let dongle = HIDDevice.USBMouse(pid: 0x00B0, name: "Razer Cobra Pro")
        XCTAssertEqual(UsageStatsPolicy.connectedMice(opened: nil, plugged: [dongle], bluetooth: [cobraPro]).map(\.link),
                       ["dongle", "bluetooth"])
        XCTAssertEqual(UsageStatsPolicy.unknownBluetoothMouse(.init(pid: 0x0123, name: "  ")),
                       UsagePing.Mouse(pid: 0x0123, name: "Unknown mouse", link: "bluetooth", supported: false))
    }

    /// The registry's rows are mostly USB IDs. A Bluetooth ID equal to one of them is another
    /// mouse: it keeps its own name, and doesn't merge with that model in the counts.
    func testAnUnknownBluetoothIDIsNotTheUSBModelWithTheSameID() {
        let sameAsDongle = HIDDevice.BluetoothProduct(pid: 0x00B0, name: "Some BT Mouse")
        let opened = UsageStatsPolicy.mouse(pid: 0x00B0, productName: nil, isBluetooth: false, supported: true)
        let mice = UsageStatsPolicy.connectedMice(opened: opened, plugged: [], bluetooth: [sameAsDongle])
        XCTAssertEqual(mice.map(\.name), [opened.name, "Some BT Mouse"])
        XCTAssertEqual(mice.map(\.link), ["dongle", "bluetooth"])
        XCTAssertEqual(UsageStatsPolicy.countIdentity(mice[1]), "176/bluetooth")
        XCTAssertEqual(AnonymousCountReporter.sentKey(mice[1]), "00b0.bluetooth")
        XCTAssertNotEqual(AnonymousCountReporter.sentKey(mice[0]), AnonymousCountReporter.sentKey(mice[1]))
        // A new Bluetooth mouse is a reason to ping.
        XCTAssertEqual(UsageStatsPolicy.event(consent: .granted, version: "1.0", lastReportedVersion: "1.0",
                                              reportedMice: [mice[0].key], connected: mice), .mouse)
    }

    /// Only Razer's Bluetooth vendor ID gives a product ID worth counting.
    func testABluetoothProductNeedsRazersVendorID() {
        XCTAssertEqual(HIDDevice.bluetoothProduct(vendorID: 0x068E, productID: 0x00AF, name: "Cobra Pro"),
                       HIDDevice.BluetoothProduct(pid: 0x00AF, name: "Cobra Pro"))
        XCTAssertNil(HIDDevice.bluetoothProduct(vendorID: 0x004C, productID: 0x0269, name: "Razer Cobra"),
                     "recognised by name, but the ID is another vendor's")
        XCTAssertNil(HIDDevice.bluetoothProduct(vendorID: 0x068E, productID: nil, name: "Cobra Pro"))
        XCTAssertNil(HIDDevice.bluetoothProduct(vendorID: 0x068E, productID: 0x0290, name: "BlackWidow V4",
                                                primaryUsageIsMouse: false), "a keyboard")
    }

    func testTheCountsCountEveryRazerMousePluggedInOnce() {
        let opened = UsageStatsPolicy.mouse(pid: 0xDB, productName: nil, isBluetooth: false, supported: true)
        let plugged = [HIDDevice.USBMouse(pid: 0xDB, name: "Razer Cobra HyperSpeed"),
                       HIDDevice.USBMouse(pid: 0x98, name: "Razer DeathAdder Essential"),
                       HIDDevice.USBMouse(pid: 0x01F0, name: "Razer Something New"),
                       HIDDevice.USBMouse(pid: 0x0287, name: "Razer Keyboard With A Pointer")]
        let mice = UsageStatsPolicy.connectedMice(opened: opened, plugged: plugged)
        XCTAssertEqual(mice.map(\.pid), [0xDB, 0x98, 0x01F0], "the opened one first, each mouse once, no keyboard")
        XCTAssertEqual(mice.map(\.link), ["dongle", "wired", "unknown"])
        XCTAssertEqual(UsageStatsPolicy.connectedMice(opened: nil, plugged: Array(repeating: plugged[1], count: 1)).count, 1)
        // A Cobra HyperSpeed on its cable (0xDA) with its dongle (0xDB) in is one mouse.
        let charging = UsageStatsPolicy.mouse(pid: 0xDA, productName: nil, isBluetooth: false, supported: true)
        XCTAssertEqual(UsageStatsPolicy.connectedMice(opened: charging, plugged: [plugged[0]]).map(\.pid), [0xDA])
        // The DeathAdder V3 Pro's cable has no row of its own, but is that model's; its two
        // generations share a name and are two mice.
        let deathAdder = [HIDDevice.USBMouse(pid: 0xB6, name: "Razer DeathAdder V3 Pro"),
                          HIDDevice.USBMouse(pid: 0xB7, name: "Razer DeathAdder V3 Pro"),
                          HIDDevice.USBMouse(pid: 0xC3, name: "Razer DeathAdder V3 Pro")]
        XCTAssertEqual(UsageStatsPolicy.connectedMice(opened: nil, plugged: deathAdder).map(\.pid), [0xB6, 0xC3])
        // A Mouse Dock Pro plugged in beside the mouse is how it connects, not a second mouse;
        // opened by the controller, it's the mouse on it.
        let dock = HIDDevice.USBMouse(pid: 0xA4, name: "Razer Mouse Dock Pro")
        XCTAssertEqual(UsageStatsPolicy.connectedMice(opened: opened, plugged: [dock]).map(\.pid), [0xDB])
        let onDock = UsageStatsPolicy.mouse(pid: 0xA4, productName: nil, isBluetooth: false, supported: false)
        XCTAssertEqual(UsageStatsPolicy.connectedMice(opened: onDock, plugged: [dock]).map(\.pid), [0xA4])
        let many = (0..<6).map { HIDDevice.USBMouse(pid: 0x100 + $0, name: "Razer Mouse \($0)") }
        XCTAssertEqual(UsageStatsPolicy.connectedMice(opened: opened, plugged: many).count, WorkerEndpoint.maxMice)
    }
}
