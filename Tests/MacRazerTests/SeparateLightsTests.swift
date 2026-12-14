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
        var failing: Set<UInt8> = []
        var silentFor: Set<UInt8> = []

        init(_ productID: Int, _ zones: [UInt8: UInt8]) {
            self.productID = productID
            self.zones = zones
        }

        func sendWithRetry(_ report: RazerReport) throws -> RazerReport {
            let led = report.arguments[1]
            guard report.commandClass == 0x0F, report.commandId & 0x7F == 0x04 else { throw HIDDevice.HIDError.notSupported }
            if silentFor.contains(led) { throw HIDDevice.HIDError.timeout }
            guard let held = zones[led], !failing.contains(led) else { throw HIDDevice.HIDError.commandFailed }
            var reply = report
            reply.status = RazerStatus.successful.rawValue
            if report.commandId == 0x04 { zones[led] = report.arguments[2] } else { reply.arguments[2] = held }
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

    private func controller(_ mouse: LitMouse) -> MouseController {
        let controller = MouseController()
        controller.displaySleepLights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        controller.openForTesting(mouse)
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
        XCTAssertEqual(lights.sync(mouse, keys: ["A"]), .restored)
        XCTAssertEqual(mouse.zones, [logo: 100, under: 200])
        XCTAssertFalse(lights.isDue(keys: ["A"]))
    }

    func testForgettingTheLastLightLeavesNothingDue() {
        let lights = DisplaySleepLights(store: DimmedLightsStore(defaults: defaults))
        DimmedLightsStore(defaults: defaults).save(DimmedLights(slot: 1, zones: [.init(led: logo, raw: 60)]), forDevice: "A")
        lights.forget(led: logo, keys: ["A"])
        XCTAssertFalse(lights.isDue(keys: ["A"]))
    }

    // MARK: Profiles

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
