// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Turning the mouse's lights off with the display, and putting them back exactly (#246).
final class DisplaySleepLightsTests: XCTestCase {
    /// Holds a brightness per LED group and refuses the groups it doesn't have.
    private final class LitMouse: RazerTransport {
        let productID: Int
        let productName = "Test"
        let locationID = 0
        let isBluetooth = false
        var zones: [UInt8: UInt8]
        var asleep = false
        /// The lowest brightness the firmware keeps.
        var floor: UInt8 = 0
        /// Goes silent after this many more writes.
        var writesUntilAsleep = Int.max
        var activeSlot = Razer.varstore
        /// Called before each write lands.
        var onWrite: () -> Void = {}
        private(set) var sent: [RazerReport] = []

        init(_ productID: Int, _ zones: [UInt8: UInt8]) {
            self.productID = productID
            self.zones = zones
        }

        var writes: [RazerReport] { sent.filter { $0.commandId == 0x04 } }

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            if asleep { throw HIDDevice.HIDError.timeout }
            sent.append(report)
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            if report.commandClass == 0x05 { reply.arguments[0] = activeSlot; return reply }
            let led = report.arguments[1]
            guard let held = zones[led] else { throw HIDDevice.HIDError.commandFailed }
            if report.commandId == 0x04 {
                onWrite()
                zones[led] = max(floor, report.arguments[2])
                writesUntilAsleep -= 1
                if writesUntilAsleep <= 0 { asleep = true }
            } else {
                reply.arguments[2] = held
            }
            return reply
        }
        func close() {}
    }

    private let essential = 0x0098
    private let suite = "DisplaySleepLightsTests"
    private var defaults: UserDefaults!
    private var lights: DisplaySleepLights!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        lights = freshLaunch()
    }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    /// As the app starts: only what was saved is left.
    private func freshLaunch() -> DisplaySleepLights { DisplaySleepLights(store: DimmedLightsStore(defaults: defaults)) }
    private func saved(_ key: String = "A") -> DimmedLights? { DimmedLightsStore(defaults: defaults).load(forDevice: key) }

    private func displaySleeps(_ mouse: LitMouse) -> DisplaySleepLights.Outcome {
        lights.setWantsDark(true)
        return lights.sync(mouse, keys: ["A"])
    }
    private func displayWakes(_ mouse: LitMouse) -> DisplaySleepLights.Outcome {
        lights.setWantsDark(false)
        return lights.sync(mouse, keys: ["A"])
    }

    func testOffWithTheDisplayAndBackToTheExactBrightness() {
        // Raw 4 is 2%, and 2% is raw 5: a percent would come back wrong.
        let mouse = LitMouse(essential, [Razer.logoLed: 4])
        XCTAssertEqual(displaySleeps(mouse), .dimmed)
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 0])
        XCTAssertEqual(displayWakes(mouse), .restored)
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 4])
        XCTAssertNil(saved())
        XCTAssertTrue(mouse.sent.allSatisfy { $0.commandClass == 0x0F && $0.commandId & 0x7F == 0x04 }, "brightness only, no effect")
    }

    func testNothingIsSentWhenNothingIsDue() {
        let mouse = LitMouse(essential, [Razer.logoLed: 200])
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .nothing)
        XCTAssertTrue(mouse.sent.isEmpty)
    }

    func testLightsAlreadyOffStayOff() {
        let mouse = LitMouse(essential, [Razer.logoLed: 0])
        XCTAssertEqual(displaySleeps(mouse), .nothing)
        XCTAssertEqual(displayWakes(mouse), .nothing)
        XCTAssertTrue(mouse.writes.isEmpty)
    }

    func testTheValueIsSavedBeforeTheLightsGoOff() {
        let mouse = LitMouse(essential, [Razer.logoLed: 200])
        var atWrite: DimmedLights?
        mouse.onWrite = { atWrite = self.saved() }
        _ = displaySleeps(mouse)
        XCTAssertEqual(atWrite?.zones.map(\.raw), [200])
    }

    func testEachZoneGetsItsOwnBrightnessBack() {
        let zones: [UInt8: UInt8] = [Razer.logoLed: 200, Razer.underglowLed: 90]
        let mouse = LitMouse(0x00CC, zones)
        XCTAssertEqual(displaySleeps(mouse), .dimmed)
        XCTAssertEqual(Set(mouse.zones.values), [0])
        XCTAssertEqual(displayWakes(mouse), .restored)
        XCTAssertEqual(mouse.zones, zones)
    }

    func testAZoneReadingZeroIsNotWritten() {
        // The Lancehead's 0x0A reads as 0 while lit: there'd be no value to go back to.
        let mouse = LitMouse(0x00CC, [Razer.logoLed: 200, Razer.underglowLed: 0])
        _ = displaySleeps(mouse)
        XCTAssertFalse(mouse.writes.contains { $0.arguments[1] == Razer.underglowLed })
    }

    func testModelsWithoutBrightnessOrWithHiddenLightingAreLeftAlone() throws {
        let noBrightness = try XCTUnwrap(RazerDevices.known.first { $0.hasLighting && !$0.hasBrightness }).pid
        let hidden = try XCTUnwrap(RazerDevices.known.first { !$0.hasLighting }).pid
        for pid in [noBrightness, hidden] {
            lights = freshLaunch()
            let mouse = LitMouse(pid, [Razer.logoLed: 200, Razer.scrollLed: 200])
            XCTAssertEqual(displaySleeps(mouse), .nothing)
            XCTAssertTrue(mouse.sent.isEmpty)
        }
    }

    func testACrashWhileDarkIsPutRightAtTheNextLaunch() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        _ = displaySleeps(mouse)
        lights = freshLaunch()
        // Whatever the setting says by now: nothing asked for dark.
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .restored)
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
    }

    func testAMouseAsleepAtTheWakeGetsItsLightsBackWhenItAnswers() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        _ = displaySleeps(mouse)
        mouse.asleep = true
        XCTAssertEqual(displayWakes(mouse), .failed)
        XCTAssertNotNil(saved())
        mouse.asleep = false
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .restored)
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
    }

    func testAMouseAsleepWhenTheDisplaySleepsIsTriedOnce() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        mouse.asleep = true
        XCTAssertEqual(displaySleeps(mouse), .failed)
        mouse.asleep = false
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .nothing)
        XCTAssertNil(saved())
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
    }

    func testADimCutShortStillRestores() {
        let zones: [UInt8: UInt8] = [Razer.logoLed: 200, Razer.underglowLed: 90]
        let mouse = LitMouse(0x00CC, zones)
        mouse.writesUntilAsleep = 1
        XCTAssertEqual(displaySleeps(mouse), .failed)
        mouse.asleep = false
        mouse.writesUntilAsleep = .max
        XCTAssertEqual(displayWakes(mouse), .restored)
        XCTAssertEqual(mouse.zones, zones)
    }

    func testTheDisplaySleepingAgainKeepsTheRealBrightness() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        _ = displaySleeps(mouse)
        mouse.asleep = true
        _ = displayWakes(mouse)
        mouse.asleep = false
        XCTAssertEqual(displaySleeps(mouse), .dimmed)
        XCTAssertEqual(saved()?.zones.map(\.raw), [130], "not the 0 it holds now")
        _ = displayWakes(mouse)
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
    }

    func testABrightnessSetSinceIsKept() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        _ = displaySleeps(mouse)
        mouse.zones[Razer.logoLed] = 40 // on another computer, say
        XCTAssertEqual(displayWakes(mouse), .restored)
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 40])
        XCTAssertNil(saved())

        _ = displaySleeps(mouse)
        lights.forget(keys: ["A"]) // the slider, or a profile
        XCTAssertEqual(displayWakes(mouse), .nothing)
    }

    func testFirmwareThatNeverReadsZeroIsStillRestored() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        mouse.floor = 3
        _ = displaySleeps(mouse)
        XCTAssertEqual(displayWakes(mouse), .restored)
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
    }

    func testRestoreGoesToTheSlotThatWasDimmed() {
        let trinity = 0x0067
        let leds = RazerDevices.brightnessLeds(pid: trinity)
        let mouse = LitMouse(trinity, Dictionary(uniqueKeysWithValues: leds.map { ($0, 99) }))
        mouse.activeSlot = 2
        _ = displaySleeps(mouse)
        mouse.activeSlot = 3
        _ = displayWakes(mouse)
        XCTAssertEqual(mouse.writes.count, leds.count * 2)
        XCTAssertTrue(mouse.writes.allSatisfy { $0.arguments[0] == 2 })
    }

    func testTheSavedBrightnessIsShownMeanwhile() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        XCTAssertNil(lights.heldBrightness(led: Razer.logoLed, keys: ["A"]))
        _ = displaySleeps(mouse)
        XCTAssertEqual(lights.heldBrightness(led: Razer.logoLed, keys: ["A"]), 130)
        _ = displayWakes(mouse)
        XCTAssertNil(lights.heldBrightness(led: Razer.logoLed, keys: ["A"]))
    }

    func testAnotherMouseDoesNotGetThisOnesBrightness() {
        _ = displaySleeps(LitMouse(essential, [Razer.logoLed: 130]))
        lights.setWantsDark(false)
        let other = LitMouse(0x00DB, [Razer.logoLed: 0])
        XCTAssertEqual(lights.sync(other, keys: ["B"]), .nothing)
        XCTAssertNotNil(saved("A"))
    }

    func testAMouseDimmedBeforeItsSerialWasKnownIsFound() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        lights.setWantsDark(true)
        _ = lights.sync(mouse, keys: DisplaySleepLights.keys(for: "0098", pid: essential))
        lights = freshLaunch()
        XCTAssertEqual(lights.sync(mouse, keys: DisplaySleepLights.keys(for: "SERIAL", pid: essential)), .restored)
        XCTAssertNil(saved("0098"))
    }

    func testNoRecordOutlivesARestoreUnderTheOtherKey() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        lights.setWantsDark(true)
        _ = lights.sync(mouse, keys: ["0098"])
        _ = lights.sync(mouse, keys: ["SERIAL", "0098"])
        lights.setWantsDark(false)
        XCTAssertEqual(lights.sync(mouse, keys: ["SERIAL", "0098"]), .restored)
        XCTAssertNil(saved("SERIAL"))
        XCTAssertNil(saved("0098"))
    }

    func testSavedBrightnessMovesWithTheSerial() {
        let old = "test-old-\(UUID())", new = "test-new-\(UUID())"
        let store = DimmedLightsStore()
        defer { store.remove(forDevice: old); store.remove(forDevice: new) }
        let dimmed = DimmedLights(slot: 1, zones: [.init(led: Razer.logoLed, raw: 130)])
        store.save(dimmed, forDevice: old)
        MouseController.migratePerDeviceData(from: old, to: new)
        XCTAssertEqual(store.load(forDevice: new), dimmed)
        XCTAssertNil(store.load(forDevice: old))
    }

    func testTheSettingIsOffByDefaultAndKept() {
        let key = MouseController.lightsOffWithDisplayKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        let controller = MouseController()
        XCTAssertFalse(controller.lightsOffWithDisplay)
        controller.lightsOffWithDisplay = true
        XCTAssertTrue(MouseController().lightsOffWithDisplay)
    }

    func testAZoneIsRestoredWhenItsReadbackNeverCameOrCameTooSoon() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        for dark in [nil, 130] as [UInt8?] {
            mouse.zones = [Razer.logoLed: 0]
            DimmedLightsStore(defaults: defaults).save(
                DimmedLights(slot: 1, zones: [.init(led: Razer.logoLed, raw: 130, dark: dark)]), forDevice: "A")
            XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .restored)
            XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
        }
    }

    func testOnlyDueWithSomethingToSend() {
        XCTAssertFalse(lights.isDue(keys: ["A"]))
        _ = displaySleeps(LitMouse(essential, [Razer.logoLed: 130]))
        XCTAssertTrue(lights.isDue(keys: ["A"]))
        lights.setWantsDark(false)
        XCTAssertTrue(lights.isDue(keys: ["A"]), "not restored yet")
        lights.forget(keys: ["A"])
        XCTAssertFalse(lights.isDue(keys: ["A"]))
    }

    // MARK: - Through the controller

    private func controller(with mouse: LitMouse, setting: Bool) -> MouseController {
        let key = MouseController.lightsOffWithDisplayKey
        let previous = UserDefaults.standard.object(forKey: key)
        addTeardownBlock { UserDefaults.standard.set(previous, forKey: key) }
        let controller = MouseController()
        controller.displaySleepLights = freshLaunch()
        controller.openForTesting(mouse)
        controller.lightsOffWithDisplay = setting
        return controller
    }

    func testQuittingWhileDarkPutsTheLightsBack() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        let controller = controller(with: mouse, setting: true)
        controller.displayWentDark(true)
        controller.drainForTesting()
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 0])
        controller.restoreLightsForQuit()
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
        XCTAssertNil(saved("0098"))
    }

    func testQuittingRightAfterALateRestoreAndANewDimPutsTheLightsBack() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        let controller = controller(with: mouse, setting: true)
        // Each restore clears the quit flag on the device queue after the next dim set it.
        for dark in [true, false, true, false, true] { controller.displayWentDark(dark) }
        controller.drainForTesting()
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 0])
        controller.restoreLightsForQuit()
        XCTAssertEqual(mouse.zones, [Razer.logoLed: 130])
    }

    func testWithTheSettingOffNothingIsSent() {
        let mouse = LitMouse(essential, [Razer.logoLed: 130])
        let controller = controller(with: mouse, setting: false)
        controller.displayWentDark(true)
        controller.displayWentDark(false)
        controller.drainForTesting()
        controller.restoreLightsForQuit()
        XCTAssertTrue(mouse.sent.isEmpty)
    }

    // MARK: - A dim that wakes the display

    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testTwoWakesRightAfterADimStopIt() {
        var wakeGuard = DimWakeGuard()
        for stopped in [false, true] {
            wakeGuard.dimming(at: start)
            wakeGuard.displayWoke(at: start.addingTimeInterval(1), lastInput: start.addingTimeInterval(-599))
            XCTAssertEqual(wakeGuard.stopped, stopped)
        }
    }

    func testAPersonWakingTheDisplayDoesNot() {
        var wakeGuard = DimWakeGuard()
        for _ in 0..<5 {
            wakeGuard.dimming(at: start)
            wakeGuard.displayWoke(at: start.addingTimeInterval(2), lastInput: start.addingTimeInterval(1.9))
            wakeGuard.dimming(at: start)
            wakeGuard.displayWoke(at: start.addingTimeInterval(1), lastInput: start.addingTimeInterval(-599)) // a lid, once
            wakeGuard.dimming(at: start)
            wakeGuard.displayWoke(at: start.addingTimeInterval(3600), lastInput: start.addingTimeInterval(-400))
        }
        XCTAssertFalse(wakeGuard.stopped)
    }
}
