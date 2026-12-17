// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The device test's Bluetooth reads and the report built from them.
final class BluetoothReportTests: XCTestCase {
    /// Answers keys from `answers`, refuses the rest, and stops answering from `silentAfter`
    /// reads on.
    private final class Mouse: BluetoothReadChannel {
        var answers: [[UInt8]: [UInt8]] = [:]
        var silentAfter = Int.max
        private(set) var asked: [[UInt8]] = []
        func read(_ key: BLEProtocol.Key) throws -> Data {
            asked.append(key.bytes)
            if asked.count > silentAfter { throw HIDDevice.HIDError.timeout }
            guard let payload = answers[key.bytes] else { throw HIDDevice.HIDError.notSupported }
            return Data(payload)
        }
    }

    /// The rule that lets this run on anyone's mouse: every key is a read.
    func testEveryBluetoothReadIsAGet() {
        for (name, key) in DeviceTestSteps.bluetoothReads {
            XCTAssertNotEqual(key.bytes[1] & 0x80, 0, "\(name) is not a get")
        }
    }

    func testTheReadsAndTheButtonTable() {
        let mouse = Mouse()
        mouse.answers = [
            BLEProtocol.Key.battery.bytes: [0xC8],
            DeviceTestSteps.bluetoothButtonRead(0x60).bytes: [0x06, 0x01, 0x06],
            DeviceTestSteps.bluetoothButtonRead(0x02).bytes: [0x01, 0x01, 0x02],
            DeviceTestSteps.bluetoothButtonRead(0x30).bytes: [0, 0, 0],
            [0x10, 0x85, 0x01, 0x04]: [0x80],
            [0x10, 0x83, 0x01, 0x04]: [0x01],
        ]
        let data = DeviceTestSteps.bluetoothCapabilities(mouse)
        func answer(_ name: String) -> DeviceReport.CapabilityAnswer? { data.reads.first { $0.name == name }?.answer }
        XCTAssertEqual(data.reads.count, DeviceTestSteps.bluetoothReads.count)
        XCTAssertEqual(answer("battery"), .answered)
        XCTAssertEqual(answer("sleepTimeout"), .notSupported)
        XCTAssertEqual(data.reads.first { $0.name == "brightness" && $0.led == 0x04 }?.response, [0x80])
        XCTAssertEqual(data.buttonTable?.map(\.id), [0x02, 0x60], "0x30 is all zeros")
        XCTAssertEqual(data.buttonTable?.first?.block, [0x01, 0x01, 0x02], "kept as the mouse sent it")
        let probes = [DeviceTestSteps.bluetoothButtonRead(0x04).bytes, DeviceTestSteps.bluetoothButtonRead(0x60).bytes]
        for probe in probes {
            XCTAssertEqual(mouse.asked.filter { $0 == probe }.count, 1, "the sweep reuses the probe's answer")
        }
    }

    /// Every byte of the stage table goes in the report, so a mouse whose stages the DPI check
    /// left alone shows why. Other answers are still cut short.
    func testTheWholeStageTableIsKept() {
        let table: [UInt8] = [1, 5] + (UInt8(1)...5).flatMap { [$0, 0x90, 1, 0x90, 1, 0x90, 1] }
        func kept(_ payload: [UInt8]) -> [UInt8]? {
            let mouse = Mouse()
            mouse.answers = [BLEProtocol.Key.dpiStagesGet.bytes: payload]
            return DeviceTestSteps.bluetoothCapabilities(mouse).reads.first { $0.name == "dpiStages" }?.response
        }
        XCTAssertEqual(kept(table), table)
        XCTAssertEqual(kept(table.dropLast()), table.dropLast(), "the mouse left its last byte off")
        XCTAssertEqual(kept(table + [7, 7]), table + [7, 7], "more than its stages take")
        XCTAssertEqual(kept(table + Array(repeating: 7, count: 60))?.count, DeviceTestSteps.stageTableBytes)
        XCTAssertLessThanOrEqual(DeviceTestSteps.stageTableBytes, 48, "what the Worker accepts (MAX_CAPABILITY_RESPONSE)")

        let mouse = Mouse()
        let long = [UInt8](repeating: 1, count: 40)
        mouse.answers = [[0x10, 0x83, 0x01, 0x04]: long, DeviceTestSteps.bluetoothButtonRead(0x04).bytes: long]
        let data = DeviceTestSteps.bluetoothCapabilities(mouse)
        XCTAssertEqual(data.reads.first { $0.name == "zoneEffect" && $0.led == 0x04 }?.response?.count,
                       DeviceTestSteps.capabilityResponseBytes)
        XCTAssertEqual(data.buttonTable?.first?.block.count, DeviceTestSteps.capabilityResponseBytes)
    }

    func testNoButtonTableWithoutAProbeAnswer() {
        XCTAssertNil(DeviceTestSteps.bluetoothCapabilities(Mouse()).buttonTable)
    }

    /// Each silent read costs a second and a half, so three in a row end the asking.
    func testAMouseThatStopsAnsweringIsLeftAlone() {
        let mouse = Mouse()
        mouse.silentAfter = 2
        let data = DeviceTestSteps.bluetoothCapabilities(mouse)
        XCTAssertEqual(mouse.asked.count, 5)
        XCTAssertTrue(data.reads.dropFirst(2).allSatisfy { $0.answer == .noAnswer })
    }

    private let hid = HIDDevice.BluetoothHID(vendorID: 0x068E, productID: 0x00C9, interfaces: [
        .init(productID: 0x00C9, product: "PCV2 Ver", usagePage: 1, usage: 2, maxFeatureReportSize: 1,
              maxInputReportSize: 8, transport: "Bluetooth Low Energy"),
    ])

    /// #35's Pro Click V2 Vertical Edition: no Razer service, so Identify isn't on this mouse,
    /// yet the battery service and the interface sizes still make a useful report.
    func testAMouseWithoutRazersService() {
        let probe = DeviceReport.BluetoothData(services: ["180F", "1812"], batteryLevel: 64)
        let report = DeviceTestSteps.bluetoothReport(name: "PCV2 Ver", hid: hid, probe: probe, capabilities: nil)
        XCTAssertEqual(report.device.connection, .bluetooth)
        XCTAssertEqual(report.device.vendorID, 0x068E)
        XCTAssertEqual(report.device.interfaces.first?.maxFeatureReportSize, 1)
        XCTAssertEqual(report.identify.outcome, .notSupported)
        XCTAssertEqual(report.battery.outcome, .passed)
        XCTAssertEqual(report.battery.data?.percent, 64)
        XCTAssertEqual(report.verdict?.kind, .partlyTested)
        XCTAssertEqual(report.bluetooth, probe)
    }

    /// Razer's own battery read wins, on the USB scale. Ids fall back to the PnP ID, so a
    /// report never goes out with a vendor the Worker refuses.
    func testBatteryAndIdsFallBack() {
        let probe = DeviceReport.BluetoothData(razerService: true, pnpVendorID: 0x068E, pnpProductID: 0x00E4, batteryLevel: 39)
        let reads = DeviceReport.CapabilitiesData(reads: [
            .init(name: "battery", commandClass: 0x05, commandId: 0x81, answer: .answered, response: [0x61]),
        ])
        let none = HIDDevice.BluetoothHID(vendorID: nil, productID: nil, interfaces: [])
        let report = DeviceTestSteps.bluetoothReport(name: "x", hid: none, probe: probe, capabilities: reads)
        XCTAssertEqual(report.battery.data?.raw, 0x61)
        XCTAssertEqual(report.battery.data?.percent, RazerCommands.batteryPercent(fromRaw: 0x61))
        XCTAssertEqual(report.device.vendorID, 0x068E)
        XCTAssertEqual(report.device.productID, 0x00E4)
        XCTAssertEqual(DeviceTestSteps.bluetoothReport(name: "x", hid: none, probe: .init(), capabilities: nil)
            .device.vendorID, BLEProtocol.vendorId)
    }

    /// No services seen means the probe never got that far, which says nothing about the mouse.
    func testAProbeThatNeverConnectedFailsIdentify() {
        let probe = DeviceReport.BluetoothData(error: "Bluetooth is off, or MacRazer wasn't allowed to use it.")
        let report = DeviceTestSteps.bluetoothReport(name: "x", hid: hid, probe: probe, capabilities: nil)
        XCTAssertEqual(report.identify.outcome, .failed)
        XCTAssertEqual(report.identify.error, probe.error)
        XCTAssertEqual(report.verdict?.notSupported, [])
    }

    func testIdentifyPassesWhenRazersServiceAnswers() {
        let probe = DeviceReport.BluetoothData(services: [BLEProtocol.serviceUUID], razerService: true)
        let answered = DeviceReport.CapabilitiesData(reads: [
            .init(name: "battery", commandClass: 0x05, commandId: 0x81, answer: .answered, response: [0xC8]),
        ])
        XCTAssertEqual(DeviceTestSteps.bluetoothReport(name: "x", hid: hid, probe: probe, capabilities: answered)
            .identify.outcome, .passed)
        XCTAssertEqual(DeviceTestSteps.bluetoothReport(name: "x", hid: hid, probe: probe, capabilities: .init(reads: []))
            .identify.outcome, .failed, "the service is there, but nothing answered")
    }

    func testTheSummarySaysBluetoothAndListsEachZoneOnce() {
        var report = DeviceTestSteps.bluetoothReport(
            name: "Basilisk V4 Pro", hid: hid, probe: .init(razerService: true),
            capabilities: .init(reads: [
                .init(name: "brightness", commandClass: 0x10, commandId: 0x85, led: 0x04, answer: .answered),
                .init(name: "zoneEffect", commandClass: 0x10, commandId: 0x83, led: 0x04, answer: .answered),
            ]))
        report.verdict = report.currentVerdict()
        let summary = DeviceReportOutput.summary(report)
        XCTAssertTrue(summary.contains(", over Bluetooth"))
        XCTAssertTrue(summary.contains("Also answers: lighting zones 0x04\n") || summary.hasSuffix("Also answers: lighting zones 0x04"))
    }

    /// IOKit ignores the product name when matching, so reports listed every Bluetooth device
    /// on the Mac, "Anna's Magic Keyboard" included.
    func testOnlyTheTestedMousesInterfacesAreListed() {
        XCTAssertTrue(HIDDevice.isBluetoothInterface(product: "Cobra HS", transport: "Bluetooth Low Energy", of: "Cobra HS"))
        XCTAssertFalse(HIDDevice.isBluetoothInterface(product: "Anna’s Magic Keyboard", transport: "Bluetooth", of: "Cobra HS"))
        XCTAssertFalse(HIDDevice.isBluetoothInterface(product: nil, transport: "Bluetooth", of: "Cobra HS"))
        XCTAssertFalse(HIDDevice.isBluetoothInterface(product: "Cobra HS", transport: "USB", of: "Cobra HS"))
    }

    /// Against the HID devices of the Mac running the tests: none has this name.
    func testNoDeviceIsListedForANameNothingHas() {
        let hid = HIDDevice.bluetoothHID(name: "MacRazer test: no such device")
        XCTAssertEqual(hid, .init(vendorID: nil, productID: nil, interfaces: []))
    }
}
