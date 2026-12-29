// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// One side button of a mouse whose side buttons type keys: its place on the mouse, the HID
/// usage it sends on the keyboard page (0x07), and the macOS virtual key code that usage
/// reaches the event tap as. Key codes are key positions, so the keyboard layout doesn't
/// change them.
struct SideKey: Equatable, Sendable {
    /// 1-based, as the mouse numbers the buttons.
    let index: Int
    let usage: Int
    let keyCode: Int
}

/// A mouse model whose side buttons type keys, and which keys. The only thing that decides
/// whether MacRazer treats a mouse's keys as side buttons (`SideKeys.model(productID:)`).
struct SideKeyModel: Equatable, Sendable {
    let name: String
    /// Each product id the model shows up under, with the vendor id of that link: Razer's on
    /// the cable and dongle, `BLEProtocol.vendorId` over Bluetooth.
    let links: [Int: Int]
    /// In the order the mouse numbers them.
    let keys: [SideKey]
    /// Links no device test report has confirmed yet. Remapping still runs on them (shown as
    /// experimental), but the device test lists every key such a link sends, as for a mouse
    /// outside the table, so its reports can confirm the row.
    var unverified: Set<Int> = []

    func isVerified(productID: Int) -> Bool { links[productID] != nil && !unverified.contains(productID) }

    func key(index: Int) -> SideKey? { keys.first { $0.index == index } }
    func key(usage: Int) -> SideKey? { keys.first { $0.usage == usage } }
    func key(keyCode: Int) -> SideKey? { keys.first { $0.keyCode == keyCode } }
}

/// The table of supported mice, the ids side buttons get in a button mapping, and the fixed
/// table from keyboard usages to key codes. Pure.
enum SideKeys {
    /// Every mouse whose side buttons MacRazer reads as side buttons. Nothing else decides
    /// support: the listener, the matcher and the device test all read the count and the keys
    /// from a row, so a model with other keys or another count is a new row, not new code.
    ///
    /// Adding a model: one row here, after a device test report shows every key heard on the
    /// mouse's own channel and matched by the tap with a small timing spread (the side buttons
    /// part of the side keypad step). Add a line to `SideKeysTests.testEveryRowCameFromAReport`
    /// naming the report it came from: model, link, MacRazer version and date. No reporter
    /// details.
    static let models: [SideKeyModel] = [
        // The twelve keys 1 to 9, 0, minus and equals, heard as page 0x07 usages on the mouse's
        // own channel by a device test over Bluetooth. The dongle (0x00B4) is expected to send
        // the same but no report has shown it yet: clear its `unverified` flag once a dongle
        // report confirms the twelve keys.
        SideKeyModel(name: "Razer Naga V2 HyperSpeed",
                     links: [0x00B4: Razer.vendorId, 0x00B5: BLEProtocol.vendorId],
                     keys: numberRow, unverified: [0x00B4]),
        // The same twelve keys, heard and matched over Bluetooth in four device tests. No report
        // has shown its dongle (0x00E8) or cable (0x00E7) yet, so those keep the note.
        SideKeyModel(name: "Razer Naga V3 Pro", links: [0x00E9: BLEProtocol.vendorId], keys: numberRow),
    ]

    /// The keys 1 to 9, 0, minus and equals, as side buttons 1 to 12. Note that 5 and 6 are
    /// out of order among the key codes.
    static let numberRow: [SideKey] = [
        (0x1E, 0x12), (0x1F, 0x13), (0x20, 0x14), (0x21, 0x15), (0x22, 0x17), (0x23, 0x16),
        (0x24, 0x1A), (0x25, 0x1C), (0x26, 0x19), (0x27, 0x1D), (0x2D, 0x1B), (0x2E, 0x18),
    ].enumerated().map { SideKey(index: $0.offset + 1, usage: $0.element.0, keyCode: $0.element.1) }

    static func model(productID: Int) -> SideKeyModel? {
        models.first { $0.links[productID] != nil }
    }

    /// The row for `productID` only when a report confirmed that link: what the device test
    /// checks a mouse against. Nil for an unverified link, whose check lists every key.
    static func verifiedModel(productID: Int) -> SideKeyModel? {
        model(productID: productID).flatMap { $0.isVerified(productID: productID) ? $0 : nil }
    }

    /// The vendor id a model's link `productID` is matched with, or nil for a product with no row.
    static func vendorID(productID: Int) -> Int? {
        model(productID: productID)?.links[productID]
    }

    /// Every key code some row uses: what the device test's tap may always look at.
    static var modelKeyCodes: Set<Int> { Set(models.flatMap { $0.keys.map(\.keyCode) }) }

    // MARK: Ids in a button mapping

    /// Side button n's id in a button mapping is `firstID + n - 1`: 101 for side button 1.
    /// Mouse buttons are CGEvent button numbers 0 to 31 and the DPI button is -1, so nothing
    /// clashes.
    static let firstID = 101
    /// Room for up to 32 side buttons: 101 to 132.
    static let maxKeys = 32

    static func id(index: Int) -> Int { firstID + index - 1 }
    static func isSideButton(_ id: Int) -> Bool { (firstID..<firstID + maxKeys).contains(id) }
    static func index(of id: Int) -> Int? { isSideButton(id) ? id - firstID + 1 : nil }

    // MARK: Keyboard usages to key codes

    /// The macOS virtual key code for a usage on the keyboard page, for the keys a mouse
    /// might send. Modifiers are left out: they reach a tap as flag changes, not key presses.
    /// From the HID usage tables and HIToolbox's key codes.
    static let keyCodeByUsage: [Int: Int] = {
        var table: [Int: Int] = [:]
        // a to z
        let letters = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        for (i, code) in letters.enumerated() { table[0x04 + i] = code }
        for key in numberRow { table[key.usage] = key.keyCode }
        let rest: [(Int, Int)] = [
            (0x28, 36), (0x29, 53), (0x2A, 51), (0x2B, 48), (0x2C, 49), (0x2F, 33), (0x30, 30),
            (0x31, 42), (0x32, 42), (0x33, 41), (0x34, 39), (0x35, 50), (0x36, 43), (0x37, 47),
            (0x38, 44), (0x39, 57),
            // F1 to F12
            (0x3A, 122), (0x3B, 120), (0x3C, 99), (0x3D, 118), (0x3E, 96), (0x3F, 97),
            (0x40, 98), (0x41, 100), (0x42, 101), (0x43, 109), (0x44, 103), (0x45, 111),
            // Insert (Help), Home, Page Up, Forward Delete, End, Page Down, arrows
            (0x49, 114), (0x4A, 115), (0x4B, 116), (0x4C, 117), (0x4D, 119), (0x4E, 121),
            (0x4F, 124), (0x50, 123), (0x51, 125), (0x52, 126),
            // Keypad: clear, / * - + enter, 1 to 9, 0, ., the ISO key, =
            (0x53, 71), (0x54, 75), (0x55, 67), (0x56, 78), (0x57, 69), (0x58, 76),
            (0x59, 83), (0x5A, 84), (0x5B, 85), (0x5C, 86), (0x5D, 87), (0x5E, 88),
            (0x5F, 89), (0x60, 91), (0x61, 92), (0x62, 82), (0x63, 65), (0x64, 10), (0x67, 81),
            // F13 to F20
            (0x68, 105), (0x69, 107), (0x6A, 113), (0x6B, 106), (0x6C, 64), (0x6D, 79),
            (0x6E, 80), (0x6F, 90),
        ]
        for (usage, code) in rest { table[usage] = code }
        return table
    }()

    static func keyCode(usage: Int) -> Int? { keyCodeByUsage[usage] }

    /// The usage a key code comes from. Two usages share a code (the US backslash and the
    /// non-US hash key, both 42): the lower usage wins, as the US layout has it.
    static let usageByKeyCode: [Int: Int] = {
        var table: [Int: Int] = [:]
        for (usage, code) in keyCodeByUsage.sorted(by: { $0.key > $1.key }) { table[code] = usage }
        return table
    }()

    static func usage(keyCode: Int) -> Int? { usageByKeyCode[keyCode] }
}

extension RazerDevices {
    /// Whether MacRazer reads this product's side buttons as side buttons: exactly when it has
    /// a row in `SideKeys.models`. `hasSideKeypad` is wider and only decides the Buttons
    /// page's note and the device test's step.
    static func remapsSideKeys(pid: Int) -> Bool { SideKeys.model(productID: pid) != nil }
}
