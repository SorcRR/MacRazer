// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

final class MouseLightingStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        suite = "MouseLightingStoreTests.\(UUID())"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    /// The tester's case: Spectrum set, the app quit and opened again, still Spectrum.
    func testSpectrumComesBackAfterARelaunch() {
        MouseLightingStore(defaults: defaults).save(effect: .spectrum, color: RGB(r: 255, g: 0, b: 0), forDevice: "pid-0084")
        let relaunched = MouseLightingStore(defaults: defaults)
        XCTAssertEqual(relaunched.load(forDevice: "pid-0084"),
                       .init(effect: .spectrum, color: RGB(r: 255, g: 0, b: 0)))
    }

    func testEachMouseKeepsItsOwn() {
        let store = MouseLightingStore(defaults: defaults)
        store.save(effect: .wave, color: RGB(r: 1, g: 2, b: 3), forDevice: "a")
        store.save(effect: .breathing, color: RGB(r: 4, g: 5, b: 6), forDevice: "b")
        XCTAssertEqual(store.load(forDevice: "a")?.effect, .wave)
        XCTAssertEqual(store.load(forDevice: "b")?.effect, .breathing)
        XCTAssertNil(store.load(forDevice: "c"), "a mouse never set has nothing saved")
    }

    /// An effect from a later version reads as unknown, and the colour still counts.
    func testAnUnknownEffectKeepsTheColour() throws {
        let json = #"{"effect":"Starlight","color":{"r":9,"g":8,"b":7}}"#
        defaults.set(Data(json.utf8), forKey: MouseLightingStore.prefix + "a")
        let saved = try XCTUnwrap(MouseLightingStore(defaults: defaults).load(forDevice: "a"))
        XCTAssertNil(saved.effect)
        XCTAssertEqual(saved.color, RGB(r: 9, g: 8, b: 7))
    }

    /// The PID key becomes the serial key once the serial is read: the lighting moves with it.
    func testMovesWithTheMouseWhenItsKeyUpgrades() {
        let oldKey = "test-pid-\(UUID().uuidString)", newKey = "test-serial-\(UUID().uuidString)"
        let store = MouseLightingStore()
        defer {
            UserDefaults.standard.removeObject(forKey: MouseLightingStore.prefix + oldKey)
            UserDefaults.standard.removeObject(forKey: MouseLightingStore.prefix + newKey)
        }
        store.save(effect: .spectrum, color: RGB(r: 0, g: 0, b: 0), forDevice: oldKey)
        MouseController.migratePerDeviceData(from: oldKey, to: newKey)
        XCTAssertNil(store.load(forDevice: oldKey))
        XCTAssertEqual(store.load(forDevice: newKey)?.effect, .spectrum)
    }
}
