// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit

/// Debug builds only: `MACRAZER_MOCK_MOUSE=naga` opens the device test on the side keypad
/// screen of a pretend Naga Pro, for trying the check by hand without one. The 1 key on the
/// keyboard is side button 1, while the test window is in front. Nothing touches a real mouse,
/// the leftover record goes to its own defaults, and the review can't send.
///
/// - `naga`: the seize is refused, as on a Mac without a helper; the stand-in works.
/// - `naga-seize`: the seize works too.
/// - `naga-stuck`: the mouse won't take its own block back, so the put-back fails.
/// - `naga-nokeys`: no entry types 1.
/// - `naga-v2`: a Naga V2 HyperSpeed over Bluetooth, for the side buttons part alone.
///
/// In the side buttons part, every scenario takes the keys 1 to 0, minus and equals in the
/// test window as side buttons 1 to 12 (`sideKeyPresses`).
final class SideKeypadMock: @unchecked Sendable {
    enum Scenario: String {
        case naga, seize = "naga-seize", stuck = "naga-stuck", noKeys = "naga-nokeys", v2 = "naga-v2"
    }

    let scenario: Scenario
    private let mouse: MockTableMouse
    private let queue = DispatchQueue(label: "MacRazer.mockNaga")
    let defaultsSuite = "MacRazer.mockNaga"
    var defaults: UserDefaults { UserDefaults(suiteName: defaultsSuite) ?? .standard }

    static let fromEnvironment: SideKeypadMock? = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["MACRAZER_MOCK_MOUSE"].flatMap(Scenario.init).map(SideKeypadMock.init)
        #else
        return nil
        #endif
    }()

    static let productID = 0x008F
    /// The Naga V2 HyperSpeed over Bluetooth, for `naga-v2`.
    static let v2ProductID = 0x00B5

    /// The product the test opens on.
    var testedProductID: Int { scenario == .v2 ? Self.v2ProductID : Self.productID }

    init(_ scenario: Scenario) {
        self.scenario = scenario
        mouse = MockTableMouse(scenario: scenario)
        defaults.removeObject(forKey: SideKeypadLeftover.key)
    }

    var seizeResults: [String] { scenario == .seize ? ["0", "0"] : ["e00002c1", "e00002c1"] }
    var seizeWorks: Bool { scenario == .seize }

    /// Runs a step against the pretend mouse, off the main thread like the real ones.
    func run<T: Sendable>(_ body: @escaping @Sendable (RazerTransport) -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body(self.mouse)) }
        }
    }

    /// What side button 1 sends now, labelled as the mouse's own channel would.
    func pressLabel() -> String? {
        queue.sync {
            guard let block = mouse.tables[1]?[0x40], block[0] == 0x02 else { return nil }
            return String(format: "07:%02x", block[3])
        }
    }

    /// Calls `onPress` for each press of the 1 key while one of the app's windows is key, and
    /// swallows it. Needs no permission. Remove it with `NSEvent.removeMonitor`.
    @MainActor static func presses(_ onPress: @escaping @MainActor () -> Void) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 0x12, !event.isARepeat else { return event }
            MainActor.assumeIsolated { onPress() }
            return nil
        }
    }
}

extension SideKeypadMock {
    /// For the side buttons part: each press and release of a number row key in the test
    /// window reaches `recorder` as the pretend mouse's edge, twice as over Bluetooth, and as
    /// the tap's event a moment later. The key is swallowed, so nothing gets typed. Needs no
    /// permission. Remove it with `NSEvent.removeMonitor`.
    @MainActor func sideKeyPresses(_ recorder: SideKeyCheckRecorder, heard: @escaping (SideKeyEdge) -> Void) -> Any? {
        recorder.device(.added(.init(source: 1, transport: "Bluetooth Low Energy", usagePage: 1, usage: 6,
                                     maxInputReportSize: 9, maxFeatureReportSize: 0, keyElements: 12, reportIDs: [6])))
        recorder.device(.added(.init(source: 2, transport: "Bluetooth Low Energy", usagePage: 1, usage: 2,
                                     maxInputReportSize: 9, maxFeatureReportSize: 0, keyElements: 12, reportIDs: [6])))
        return NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            guard let key = SideKeys.numberRow.first(where: { $0.keyCode == Int(event.keyCode) }) else { return event }
            let isDown = event.type == .keyDown
            let stamp = event.cgEvent?.timestamp ?? MachTime.nowNanoseconds()
            let now = MachTime.nowNanoseconds()
            if !event.isARepeat {
                for source in 1...2 {
                    let edge = SideKeyEdge(page: 0x07, usage: key.usage, isDown: isDown, at: stamp + UInt64(source - 1) * 400_000,
                                           arrival: now - 600_000 + UInt64(source - 1) * 100_000, source: source, repeated: false)
                    recorder.edge(edge)
                    heard(edge)
                }
            }
            recorder.tap(SideKeyTapEvent(usage: key.usage, isDown: isDown, isRepeat: event.isARepeat, stamp: stamp,
                                         arrival: now, keyboardType: 40, postedBy: nil))
            return nil
        }
    }
}

/// A Naga Pro's button table on slot 1, as its report read it, answering 05/84, 02/8C and 02/0C.
private final class MockTableMouse: RazerTransport, @unchecked Sendable {
    let productID = SideKeypadMock.productID
    let productName = "Razer Naga Pro"
    let locationID = 1
    let isBluetooth = false
    let scenario: SideKeypadMock.Scenario
    var tables: [UInt8: [UInt8: [UInt8]]] = [:]

    init(scenario: SideKeypadMock.Scenario) {
        self.scenario = scenario
        var table: [UInt8: [UInt8]] = [:]
        for i in 0..<12 {
            let usage: UInt8 = scenario == .noKeys ? 0x04 : [0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2D, 0x2E][i]
            table[0x40 + UInt8(i)] = DeviceTestSteps.keyBlock(usage)
        }
        for i in 0..<7 { table[0x50 + UInt8(i)] = DeviceTestSteps.keyBlock(scenario == .noKeys ? 0x04 : 0x1E + UInt8(i)) }
        tables = [1: table]
    }

    func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
        // A real USB exchange takes a few milliseconds.
        Thread.sleep(forTimeInterval: 0.02)
        var reply = report
        reply.status = RazerStatus.successful.rawValue
        switch (report.commandClass, report.commandId) {
        case (0x05, 0x84):
            reply.arguments[0] = 1
        case (0x02, 0x8C):
            guard let block = tables[report.arguments[0]]?[report.arguments[1]] else { throw HIDDevice.HIDError.timeout }
            for (i, byte) in block.enumerated() { reply.arguments[3 + i] = byte }
        case (0x02, 0x0C):
            let block = Array(report.arguments[3..<10])
            let putBack = !DeviceTestSteps.standInKeys.contains(block[3])
            if scenario == .stuck, putBack {
                reply.status = RazerStatus.failure.rawValue
            } else {
                tables[report.arguments[0]]?[report.arguments[1]] = block
            }
        default:
            throw HIDDevice.HIDError.timeout
        }
        return reply
    }

    func close() {}
}
