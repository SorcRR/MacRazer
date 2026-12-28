// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// Which profiles write the lights when applied (`MouseController.appliesLighting`).
final class ProfileLightingTests: XCTestCase {
    private func profile(effect: String) -> MouseProfile {
        MouseProfile(name: "Work", dpi: 1600, pollRate: 1000, brightness: 60, effect: effect,
                     color: RGB(r: 0, g: 255, b: 0), buttonMappings: [:])
    }

    /// Saved while the mouse showed no lighting (the Pro Click V2 before 0.12): it holds no
    /// effect, and applying it must not read that as `.off` and turn the lights off.
    func testAProfileWithNoEffectLeavesTheLightsAlone() {
        XCTAssertFalse(MouseController.appliesLighting(profile(effect: ""), deviceHasLighting: true))
    }

    func testAProfileWithAnEffectWritesThem() {
        XCTAssertTrue(MouseController.appliesLighting(profile(effect: LightingEffect.staticColor.rawValue),
                                                      deviceHasLighting: true))
        XCTAssertTrue(MouseController.appliesLighting(profile(effect: LightingEffect.off.rawValue),
                                                      deviceHasLighting: true), "off is a choice, and kept")
    }

    func testAMouseWithoutLightingNeverGetsThem() {
        XCTAssertFalse(MouseController.appliesLighting(profile(effect: LightingEffect.spectrum.rawValue),
                                                       deviceHasLighting: false))
    }

    /// Such a profile's brightness was never the mouse's. Comparing it once the lighting is
    /// known would un-mark the profile on every read, right after applying it too.
    func testAProfileWithNoEffectNeverDriftsOnBrightness() {
        func drifted(_ effect: String, lit: Bool = true, _ brightness: Int?, _ levels: [UInt8: Int] = [:]) -> Bool {
            MouseController.brightnessDrifted(from: profile(effect: effect), deviceHasLighting: lit,
                                              brightness: brightness, levels: levels)
        }
        XCTAssertFalse(drifted("", 33))
        XCTAssertFalse(drifted("", 33, [Razer.logoLed: 33]))
        let effect = LightingEffect.staticColor.rawValue
        XCTAssertTrue(drifted(effect, 33))
        XCTAssertFalse(drifted(effect, 60))
        XCTAssertFalse(drifted(effect, nil), "nothing read")
        XCTAssertFalse(drifted(effect, lit: false, 33))
        XCTAssertTrue(drifted(effect, 60, [Razer.logoLed: 60, Razer.underglowLed: 33]), "one light changed")
        XCTAssertFalse(drifted(effect, 60, [Razer.logoLed: 60, Razer.underglowLed: 60]))
    }
}
