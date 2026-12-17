import XCTest
@testable import MacRazer

/// A mouse listed for Bluetooth whose firmware lacks Razer's service (#35's Pro Click V2
/// Vertical Edition) is shown as one to switch to its dongle, not one MacRazer keeps trying.
final class BluetoothServiceMemoryTests: XCTestCase {
    override func setUp() { BluetoothServiceMemory.reset() }
    override func tearDown() { BluetoothServiceMemory.reset() }

    func testConnectedThroughOtherServicesMeansNoRazerService() {
        XCTAssertTrue(BluetoothServiceMemory.lacksRazerService(hidName: "PCV2 Ver", connectedWithoutIt: [nil, "PCV2 Ver"]))
    }

    /// No peripheral by that name says nothing: the mouse may have gone to sleep.
    func testNoMatchingPeripheralIsAnOrdinaryNotFound() {
        XCTAssertFalse(BluetoothServiceMemory.lacksRazerService(hidName: "PCV2 Ver", connectedWithoutIt: []))
        XCTAssertFalse(BluetoothServiceMemory.lacksRazerService(hidName: "PCV2 Ver", connectedWithoutIt: ["Magic Mouse", nil]))
    }

    func testAMouseKnownToLackTheServiceIsNotControlled() {
        let vertical = HIDDevice.BluetoothMouse(name: "PCV2 Ver", controllablePID: 0x00C9)
        let cobra = HIDDevice.BluetoothMouse(name: "Cobra HS", controllablePID: 0x00DC)
        XCTAssertEqual(BluetoothServiceMemory.applied(to: [vertical, cobra]), [vertical, cobra], "nothing known yet")

        BluetoothServiceMemory.markLacking("PCV2 Ver")
        let after = BluetoothServiceMemory.applied(to: [vertical, cobra])
        XCTAssertEqual(after, [HIDDevice.BluetoothMouse(name: "PCV2 Ver", controllablePID: nil), cobra])
        XCTAssertEqual(BluetoothMouseStatus(after[0], authorization: .allowedAlways), .needsModeSwitch(name: "PCV2 Ver"),
                       "the popover says to use the dongle and offers the Bluetooth test")
        XCTAssertEqual(HIDDevice.pick(after, preferring: nil), cobra, "a mouse that can be controlled comes first")
    }
}
