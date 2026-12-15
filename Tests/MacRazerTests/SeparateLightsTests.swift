// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Each light on the mouse at a brightness of its own (the Lights page).
@MainActor
final class SeparateLightsTests: XCTestCase {
    private final class LitMouse: RazerTransport, @unchecked Sendable {
        let productID: Int
        let productName = "Test"
        let locationID = 0
        let isBluetooth = false
        var zones: [UInt8: UInt8]
        var written: [UInt8] = []
        /// Refuses reads of these, but takes writes.
        var unreadable: Set<UInt8> = []
        var failing: Set<UInt8> = []
        var silentFor: Set<UInt8> = []
        /// Takes every other write too, as a profile needs. Reads of anything else are refused.
        var takesEverything = false

        init(_ productID: Int, _ zones: [UInt8: UInt8]) {
            self.productID = productID
            self.zones = zones
        }

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            let led = report.arguments[1]
            if takesEverything, report.commandClass != 0x0F || report.commandId == 0x02, report.commandId & 0x80 == 0 {
                var reply = report
                reply.status = RazerStatus.successful.rawValue
                return reply
            }
            guard report.commandClass == 0x0F, report.commandId & 0x7F == 0x04 else { throw HIDDevice.HIDError.notSupported }
            if silentFor.contains(led) { throw HIDDevice.HIDError.timeout }
            guard let held = zones[led], !failing.contains(led) else { throw HIDDevice.HIDError.commandFailed }
            if unreadable.contains(led), report.commandId == 0x84 { throw HIDDevice.HIDError.timeout }
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            if report.commandId == 0x04 { written.append(led); zones[led] = report.arguments[2] } else { reply.arguments[2] = held }
            return reply
        }
        func close() {}
    }

    private let cobra = 0x00DB
    private let logo = Razer.logoLed, under = Razer.underglowLed
    private let suite = "SeparateLightsTests"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    override func setUp() async throws { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    override func tearDown() async throws { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

    private func controller(_ mouse: LitMouse, key: String? = nil) -> MouseController {
        let controller = MouseController()
        controller.displaySleepLights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        controller.openForTesting(mouse, key: key)
        return controller
    }

    /// Waits for the device queue and for what it published.
    private func settle(_ controller: MouseController) {
        controller.drainForTesting()
        let published = expectation(description: "published")
        DispatchQueue.main.async { published.fulfill() }
        wait(for: [published], timeout: 2)
    }

    private func raw(_ percent: Int) -> UInt8 { RazerCommands.brightnessRaw(fromPercent: percent) }

    // MARK: Models

    func testEverySeparateLightIsAConfirmedZoneAndNoneIsMissing() {
        for (pid, lights) in RazerDevices.separateLights {
            XCTAssertEqual(Set(lights.map(\.led)), Set(RazerDevices.brightnessLeds(pid: pid)), String(format: "%04x", pid))
            XCTAssertEqual(Set(lights.map(\.led)), Set(RazerDevices.confirmedBrightnessLeds(pid: pid)))
            XCTAssertGreaterThan(lights.count, 1)
        }
    }

    func testOnlyTheCobraHyperSpeedForNow() {
        XCTAssertEqual(Set(RazerDevices.separateLights.keys), [0x00DB, 0x00DA, 0x00DC])
    }

    func testBrightestAndDiffer() {
        let lights: [SeparateLight] = [.init(led: logo, place: .logo, level: 30), .init(led: under, place: .underneath, level: 80)]
        XCTAssertEqual(lights.brightest, 80)
        XCTAssertTrue(lights.differ)
        XCTAssertFalse([lights[0]].differ)
        XCTAssertFalse([SeparateLight]().differ)
    }

    // MARK: Reading

    func testEachLightIsReadAndBrightnessIsTheBrightest() {
        let controller = controller(LitMouse(cobra, [logo: 0, under: raw(50)]))
        controller.refreshSettings()
        settle(controller)
        XCTAssertEqual(controller.lightLevels, [logo: 0, under: 50])
        XCTAssertEqual(controller.brightness, 50, "a dark logo isn't a dark mouse")
    }

    func testAReadCutShortPublishesNothing() {
        let mouse = LitMouse(cobra, [logo: raw(30), under: raw(80)])
        let controller = controller(mouse)
        controller.refreshSettings()
        settle(controller)
        mouse.zones[logo] = raw(10)
        mouse.silentFor = [under]
        controller.refreshSettings()
        settle(controller)
        XCTAssertEqual(controller.lightLevels, [logo: 30, under: 80])
        XCTAssertEqual(controller.brightness, 80)
    }

    func testALightThatRefusesLeavesTheOther() {
        let controller = controller(LitMouse(cobra, [logo: raw(30)]))
        controller.refreshSettings()
        settle(controller)
        XCTAssertEqual(controller.lightLevels, [logo: 30])
        XCTAssertEqual(controller.brightness, 30)
        XCTAssertTrue(controller.separateLights.isEmpty, "one light: no button")
    }

    func testALightThatRefusesOnceKeepsItsLevel() {
        let mouse = LitMouse(cobra, [logo: raw(30), under: raw(80)])
        let controller = controller(mouse, key: "TEST-LIGHTS")
        controller.refreshSettings()
        settle(controller)
        mouse.failing = [under]
        mouse.zones[logo] = raw(20)
        controller.refreshSettings()
        settle(controller)
        XCTAssertEqual(controller.lightLevels, [logo: 20, under: 80])
        XCTAssertEqual(controller.brightness, 80)
        XCTAssertEqual(controller.separateLights.count, 2, "the Lights page stays open")
    }

    func testAMouseWithOneLevelForAllHasNoSeparateLights() {
        let controller = controller(LitMouse(0x007B, [logo: raw(40)]))
        controller.refreshSettings()
        settle(controller)
        XCTAssertEqual(controller.brightness, 40)
        XCTAssertTrue(controller.lightLevels.isEmpty)
    }

    func testOffWithTheDisplayShowsWhatEachGoesBackTo() {
        let mouse = LitMouse(cobra, [logo: raw(30), under: raw(80)])
        let controller = controller(mouse)
        controller.displaySleepLights.setWantsDark(true)
        XCTAssertEqual(controller.displaySleepLights.sync(mouse, keys: ["00db"]), .dimmed)
        XCTAssertEqual(mouse.zones, [logo: 0, under: 0])
        controller.refreshSettings()
        settle(controller)
        XCTAssertEqual(controller.lightLevels, [logo: 30, under: 80])
    }

    // MARK: Writing

    func testOneLightLeavesTheOther() {
        let mouse = LitMouse(cobra, [logo: raw(80), under: raw(80)])
        let controller = controller(mouse)
        controller.refreshSettings()
        settle(controller)
        let changes = controller.lightingChanges
        controller.setBrightness(30, led: logo)
        settle(controller)
        XCTAssertEqual(mouse.zones, [logo: raw(30), under: raw(80)])
        XCTAssertEqual(controller.lightLevels, [logo: 30, under: 80])
        XCTAssertEqual(controller.brightness, 80)
        XCTAssertEqual(controller.lightingChanges, changes + 1)
    }

    /// On the Cobra HyperSpeed a light not written with the other stays dark after a move.
    func testEveryLightIsSentAgainWithTheOneThatChanged() {
        // Raw 4 is 2%, and 2% is raw 5: the other light goes back exactly.
        for changed in [logo, under] {
            let mouse = LitMouse(cobra, [logo: 4, under: 4])
            let controller = controller(mouse)
            controller.setBrightness(30, led: changed)
            settle(controller)
            XCTAssertEqual(mouse.written, [logo, under])
            XCTAssertEqual(mouse.zones, [logo: 4, under: 4].merging([changed: raw(30)]) { $1 })
        }
    }

    func testAnotherLightThatCannotBeReadGetsTheLevelLastShown() {
        let mouse = LitMouse(cobra, [logo: raw(80), under: raw(60)])
        let controller = controller(mouse)
        controller.refreshSettings()
        settle(controller)
        mouse.unreadable = [under]
        controller.setBrightness(30, led: logo)
        settle(controller)
        XCTAssertEqual(mouse.written, [logo, under])
        XCTAssertEqual(mouse.zones, [logo: raw(30), under: raw(60)])
    }

    func testAnotherLightNeverSeenIsNotWritten() {
        let mouse = LitMouse(cobra, [logo: raw(80), under: raw(80)])
        mouse.failing = [under]
        let controller = controller(mouse)
        controller.setBrightness(30, led: logo)
        settle(controller)
        XCTAssertEqual(mouse.written, [logo])
        XCTAssertNil(controller.lastWriteFailure)
    }

    func testTheMainSliderLevelsThem() {
        let mouse = LitMouse(cobra, [logo: raw(30), under: raw(80)])
        let controller = controller(mouse)
        controller.setBrightness(60)
        settle(controller)
        XCTAssertEqual(mouse.zones, [logo: raw(60), under: raw(60)])
        XCTAssertEqual(controller.lightLevels, [logo: 60, under: 60])
        XCTAssertEqual(controller.brightness, 60)
    }

    func testARefusedWriteKeepsTheLevel() {
        let mouse = LitMouse(cobra, [logo: raw(80), under: raw(80)])
        let controller = controller(mouse)
        controller.refreshSettings()
        settle(controller)
        mouse.failing = [logo]
        controller.setBrightness(30, led: logo)
        settle(controller)
        XCTAssertEqual(controller.lightLevels, [logo: 80, under: 80])
        XCTAssertNotNil(controller.lastWriteFailure)
    }

    func testAMouseNotKnownForItIsNeverWrittenOneLightAtATime() {
        let mouse = LitMouse(0x0084, [logo: raw(80), Razer.scrollLed: raw(80)])
        let controller = controller(mouse)
        controller.setBrightness(30, led: logo)
        settle(controller)
        XCTAssertEqual(mouse.zones[logo], raw(80))
        XCTAssertNotNil(controller.lastWriteFailure)
    }

    func testSettingOneLightStillBringsTheOthersBackFromDisplaySleep() {
        let mouse = LitMouse(cobra, [logo: 60, under: 200])
        var lights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        lights.setWantsDark(true)
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .dimmed)
        lights.setWantsDark(false)
        mouse.zones[logo] = 100
        lights.forget(led: logo, keys: ["A"])
        XCTAssertNil(lights.heldBrightness(led: logo, keys: ["A"]))
        mouse.written = []
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .restored)
        XCTAssertEqual(Set(mouse.written), [logo, under], "a light left out could stay dark")
        XCTAssertEqual(mouse.zones, [logo: 100, under: 200])
        XCTAssertFalse(lights.isDue(keys: ["A"]))
    }

    func testALightSetBeforeTheOthersCameBackGoesOffWithTheNextDisplaySleep() {
        let mouse = LitMouse(cobra, [logo: 60, under: 200])
        var lights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        lights.setWantsDark(true)
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .dimmed)
        mouse.silentFor = [logo, under]
        lights.setWantsDark(false)
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .failed)
        mouse.silentFor = []
        mouse.zones[logo] = 100
        lights.forget(led: logo, keys: ["A"])
        lights.setWantsDark(true)
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .dimmed)
        XCTAssertEqual(mouse.zones, [logo: 0, under: 0])
        lights.setWantsDark(false)
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .restored)
        XCTAssertEqual(mouse.zones, [logo: 100, under: 200])
    }

    func testForgettingTheLastLightLeavesNothingDue() {
        let lights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        DimmedLightsStore(defaults: defaults).save(DimmedLights(slot: 1, zones: [.init(led: logo, raw: 60)]), forDevice: "A")
        lights.forget(led: logo, keys: ["A"])
        XCTAssertFalse(lights.isDue(keys: ["A"]))
    }

    // MARK: The page's sliders

    private func lights(_ logoLevel: Int, _ underLevel: Int) -> [SeparateLight] {
        [.init(led: logo, place: .logo, level: logoLevel), .init(led: under, place: .underneath, level: underLevel)]
    }

    func testAClickOnTheKnobSendsNothing() {
        var sliders = LightSliders()
        sliders.move(logo, to: 30)
        XCTAssertFalse(sliders.letGo(lights(30, 80)[0], at: 30))
        XCTAssertTrue(sliders.letGo(lights(30, 80)[0], at: 50))
    }

    func testMovedBackWhileAWriteIsOnItsWayIsSent() {
        var sliders = LightSliders()
        XCTAssertTrue(sliders.letGo(lights(30, 80)[0], at: 50))
        XCTAssertTrue(sliders.letGo(lights(30, 80)[0], at: 30))
    }

    func testAnEarlierWriteLandingLeavesANewerMove() {
        var sliders = LightSliders()
        for percent in [35, 40] {
            sliders.move(logo, to: Double(percent))
            XCTAssertTrue(sliders.letGo(lights(30, 80)[0], at: percent))
        }
        sliders.levelsChanged(from: lights(30, 80), to: lights(35, 80))
        XCTAssertEqual(sliders.value(of: lights(35, 80)[0]), 40)
        // Dragged on before the second lands.
        sliders.move(logo, to: 60)
        sliders.levelsChanged(from: lights(35, 80), to: lights(40, 80))
        XCTAssertEqual(sliders.value(of: lights(40, 80)[0]), 60)
        XCTAssertTrue(sliders.letGo(lights(40, 80)[0], at: 60))
        sliders.levelsChanged(from: lights(40, 80), to: lights(60, 80))
        XCTAssertEqual(sliders, LightSliders(), "nothing left waiting")
    }

    func testALevelSetElsewhereMovesOnlyItsOwnSlider() {
        var sliders = LightSliders()
        sliders.move(logo, to: 50)
        sliders.move(under, to: 10)
        sliders.levelsChanged(from: lights(30, 80), to: lights(30, 70))
        XCTAssertEqual(sliders.value(of: lights(30, 70)[0]), 50)
        XCTAssertEqual(sliders.value(of: lights(30, 70)[1]), 70)
    }

    // MARK: Profiles

    func testAProfileSavedAppliedAndReadAgainKeepsEachLightAndStaysActive() throws {
        let key = "TEST-SEPARATE-LIGHTS"
        ProfileStore.removeStorage(forDevice: key)
        let mouse = LitMouse(cobra, [logo: raw(30), under: raw(80)])
        mouse.takesEverything = true
        let controller = controller(mouse, key: key)
        defer {
            ProfileStore.removeStorage(forDevice: key)
            UserDefaults.standard.removeObject(forKey: MouseLightingStore.prefix + key)
        }
        let remapper = ButtonRemapper(defaults: defaults, actionEmitter: { _ in })
        controller.refreshSettings()
        settle(controller)
        controller.setDPI(1600)
        settle(controller)
        controller.saveCurrentAsProfile(name: "Mixed", remapper: remapper)
        let saved = try XCTUnwrap(controller.profiles.last)
        XCTAssertEqual(saved.lightLevels, [Int(logo): 30, Int(under): 80])

        controller.setBrightness(50)
        settle(controller)
        XCTAssertNil(controller.activeProfileID)
        controller.applyProfile(saved, remapper: remapper)
        settle(controller)
        XCTAssertFalse(controller.profileApplyFailed)
        XCTAssertEqual(mouse.zones, [logo: raw(30), under: raw(80)])
        XCTAssertEqual(controller.lightLevels, [logo: 30, under: 80])
        controller.refreshSettings()
        settle(controller)
        XCTAssertEqual(controller.activeProfileID, saved.id, "what it set isn't drift")

        // The dimmer light alone, so the brightest still matches.
        mouse.zones[logo] = raw(10)
        controller.refreshSettings()
        settle(controller)
        XCTAssertNil(controller.activeProfileID)
    }

    private func profile(levels: [Int: Int]?) -> MouseProfile {
        MouseProfile(name: "A", dpi: 1600, pollRate: 1000, brightness: 80, effect: "Static",
                     color: RGB(r: 1, g: 2, b: 3), buttonMappings: [:], lightLevels: levels)
    }

    func testAProfileKeepsEachLevel() throws {
        let saved = profile(levels: [Int(logo): 30, Int(under): 80])
        let loaded = try JSONDecoder().decode(MouseProfile.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(loaded, saved)
        XCTAssertEqual(loaded.level(of: logo), 30)
        XCTAssertEqual(loaded.level(of: under), 80)
    }

    func testAnOlderProfileLoadsAndPutsEveryLightAtItsOneLevel() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile(levels: nil))) as? [String: Any])
        json["lightLevels"] = nil
        let loaded = try JSONDecoder().decode(MouseProfile.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(loaded.lightLevels)
        XCTAssertEqual(loaded.level(of: logo), 80)
        XCTAssertEqual(loaded.level(of: under), 80)
    }

    func testWritingAProfilesLevelsReachesEachLight() throws {
        let mouse = LitMouse(cobra, [logo: 0, under: 0])
        try MouseController.writeBrightness(raw(80), separate: [logo: raw(30)], to: mouse)
        XCTAssertEqual(mouse.zones, [logo: raw(30), under: raw(80)])
    }
}
