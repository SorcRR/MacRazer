import XCTest
@testable import MacRazer

/// A mouse listed for Bluetooth whose firmware lacks Razer's service (#35's Pro Click V2
/// Vertical Edition) is shown as one to switch to its dongle, not one MacRazer keeps trying.
final class BluetoothServiceMemoryTests: XCTestCase {
    override func setUp() { BluetoothServiceMemory.reset() }
    override func tearDown() { BluetoothServiceMemory.reset() }

    private func choose(_ razer: [String?], _ others: [String?], mayBeMissing: Bool = true) -> BluetoothServiceMemory.Choice {
        BluetoothServiceMemory.choose(hidName: "PCV2 Ver", razerNames: razer, otherNames: others,
                                      serviceMayBeMissing: mayBeMissing)
    }

    func testTheRazerPeripheralWithTheMousesNameIsOpened() {
        XCTAssertEqual(choose(["BlackWidow V3 Mini", "PCV2 Ver"], ["PCV2 Ver"]), .razer([1, 0]),
                       "the one with the mouse's name first, the rest after it")
    }

    func testConnectedOnlyThroughTheStandardServicesLacksIt() {
        XCTAssertEqual(choose([], [nil, "PCV2 Ver"]), .lacksService)
        XCTAssertEqual(RazerDevices.razerServiceMayBeMissing, [0x00C9])
    }

    /// A Razer keyboard with the service is never taken for the mouse.
    func testAnotherRazerDeviceIsNotTakenForAMouseWithoutTheService() {
        XCTAssertEqual(choose(["BlackWidow V3 Mini"], ["BlackWidow V3 Mini", "PCV2 Ver"]), .lacksService)
    }

    /// With no name to tell them apart, each Razer peripheral is tried in turn: its PnP ID turns
    /// down a keyboard or another mouse before anything is sent (`BluetoothDevice.attach`). A
    /// mouse whose name differs on the service is still reached with a keyboard connected.
    func testEveryRazerPeripheralIsTriedWhenNoneHasTheName() {
        XCTAssertEqual(choose(["BlackWidow V3 Mini", "Cobra HS"], ["PCV2 Ver"], mayBeMissing: false), .razer([0, 1]))
        XCTAssertEqual(choose(["Cobra HS", nil, "Cobra HS"], [], mayBeMissing: false), .razer([0, 1, 2]))
    }

    /// A model that always has the service is never marked: right after a wake, the service may
    /// not be listed yet. A lone Razer peripheral is still taken, as its name may differ.
    func testOtherModelsAreNeverMarked() {
        XCTAssertEqual(choose([], ["PCV2 Ver"], mayBeMissing: false), .notFound)
        XCTAssertEqual(choose(["Razer Mouse"], ["PCV2 Ver"], mayBeMissing: false), .razer([0]))
    }

    /// No peripheral by that name says nothing: the mouse may have gone to sleep.
    func testNoMatchingPeripheralIsAnOrdinaryNotFound() {
        XCTAssertEqual(choose([], []), .notFound)
        XCTAssertEqual(choose([], ["Magic Mouse", nil]), .notFound)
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

    /// Once the mouse is gone, it's forgotten, so a firmware update or a retry gets a fresh look.
    func testAMouseThatDisconnectsIsLookedAtAgain() {
        let vertical = HIDDevice.BluetoothMouse(name: "PCV2 Ver", controllablePID: 0x00C9)
        BluetoothServiceMemory.markLacking("PCV2 Ver")
        XCTAssertEqual(BluetoothServiceMemory.applied(to: []), [])
        XCTAssertFalse(BluetoothServiceMemory.lacks("PCV2 Ver"))
        XCTAssertEqual(BluetoothServiceMemory.applied(to: [vertical]), [vertical])
    }
}
