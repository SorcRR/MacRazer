// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// What the setup window counts as done: a Bluetooth mouse needs no Input Monitoring, unless its
/// side buttons are mapped. Their listener needs it on every link.
final class PermissionsRequiredTests: XCTestCase {
    func testInputMonitoringAloneIsEnough() {
        XCTAssertTrue(PermissionsModel.requiredGranted(inputMonitoring: true, bluetoothControllable: false, sideButtonsMapped: false))
        XCTAssertTrue(PermissionsModel.requiredGranted(inputMonitoring: true, bluetoothControllable: true, sideButtonsMapped: true))
        XCTAssertTrue(PermissionsModel.requiredGranted(inputMonitoring: true, bluetoothControllable: false, sideButtonsMapped: true))
    }

    func testABluetoothMouseNeedsNoneUntilItsSideButtonsAreMapped() {
        XCTAssertTrue(PermissionsModel.requiredGranted(inputMonitoring: false, bluetoothControllable: true, sideButtonsMapped: false))
        XCTAssertFalse(PermissionsModel.requiredGranted(inputMonitoring: false, bluetoothControllable: true, sideButtonsMapped: true))
    }

    func testWithNeitherNothingIsGranted() {
        XCTAssertFalse(PermissionsModel.requiredGranted(inputMonitoring: false, bluetoothControllable: false, sideButtonsMapped: false))
        XCTAssertFalse(PermissionsModel.requiredGranted(inputMonitoring: false, bluetoothControllable: false, sideButtonsMapped: true))
    }
}
