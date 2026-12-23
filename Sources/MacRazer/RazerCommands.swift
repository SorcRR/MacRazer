// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// Device + command constants ported from the OpenRazer Cobra Pro driver, which the
/// Cobra HyperSpeed reuses unmodified (per PR openrazer/openrazer#2583).
///
/// The per-model `transaction_id.id` byte lives in `RazerDevices` and is stamped by
/// `HIDDevice.send` — the builders here are model-agnostic.
enum Razer {
    static let vendorId: Int = 0x1532

    // Cobra HyperSpeed product IDs (PR #2583 added BOTH):
    static let pidHyperSpeedWired: Int = 0x00DA
    static let pidHyperSpeedWireless: Int = 0x00DB // user's connection mode (2.4GHz dongle)

    // Reference / template devices already in OpenRazer:
    static let pidCobra: Int = 0x00A3
    static let pidCobraProWired: Int = 0x00AF
    static let pidCobraProWireless: Int = 0x00B0

    // razercommon.h LED storage
    static let varstore: UInt8 = 0x01
    static let nostore: UInt8 = 0x00

    // LED ids (razercommon.h)
    static let backlightLed: UInt8 = 0x05
    static let logoLed: UInt8 = 0x04
    static let scrollLed: UInt8 = 0x01
    static let rightSideLed: UInt8 = 0x10
    static let leftSideLed: UInt8 = 0x11
    /// Not in razercommon.h. The Basilisk V3 Pro 35K and V4 HyperSpeed answer effect reads
    /// on it, beside ZERO, SCROLL and LOGO. Taken to be the underglow, the lit part left over.
    static let underglowLed: UInt8 = 0x0A
    /// "All zones as one" for the effect commands — and, on no model yet seen, for
    /// brightness. Named so the `brightness` probe's sweep reads as a set of constants
    /// rather than three names and a literal.
    static let zeroLed: UInt8 = 0x00
}

/// RGB triple.
struct RGB: Codable, Equatable, Sendable {
    var r: UInt8, g: UInt8, b: UInt8
}

/// The wave effect's speed byte, `args[4]` of the wave command. Lower is faster
/// (`razerchromacommon.c`): OpenRazer always sends 0x28, and Razer's own "Fast Wave" uses 0x10.
/// The slider spans 0xC8 to 0x08. A wave's speed goes with 1 / byte, so the slider is
/// geometric: each step multiplies the byte by the same factor, and the standard 0x28
/// (200 / 40 = 40 / 8) sits exactly in the middle. Verified on the Cynosa Chroma (the
/// slider's range) and the Cobra HyperSpeed (0xC8 answered and ran slower).
enum WaveSpeed {
    static let standard: UInt8 = 0x28
    static let slowest: UInt8 = 0xC8
    static let fastest: UInt8 = 0x08

    /// The speed byte for a slider position, 0 (slowest) to 1 (fastest).
    static func byte(fromFraction fraction: Double) -> UInt8 {
        let f = max(0, min(fraction, 1))
        return UInt8((Double(slowest) * pow(Double(fastest) / Double(slowest), f)).rounded())
    }

    /// What VoiceOver says for a slider position: the slider runs 0 to 1, and a bare
    /// percentage there reads like a brightness ("0%" sounds like off).
    static func spokenValue(fromFraction fraction: Double) -> String {
        switch fraction {
        case ..<0.15: return "Slowest"
        case ..<0.4: return "Slow"
        case ..<0.6: return "Standard"
        case ..<0.85: return "Fast"
        default: return "Fastest"
        }
    }

    /// The slider position for a speed byte; bytes outside the range pin to its ends.
    static func fraction(fromByte byte: UInt8) -> Double {
        let b = Double(max(fastest, min(byte, slowest)))
        return log(Double(slowest) / b) / log(Double(slowest) / Double(fastest))
    }
}

/// Command builders — direct ports of razerchromacommon.c. The per-model transaction id is
/// stamped later by `HIDDevice.send` (see `RazerDevices.transactionId`).
enum RazerCommands {

    /// razer_chroma_misc_get_battery_level() -> get_razer_report(0x07, 0x80, 0x02)
    /// Response arguments[1] is the battery level on a 0-255 scale.
    /// Driver comment: "Returns an integer which needs to be scaled from 0-255 -> 0-100".
    /// NOTE: this is the command that TIMES OUT over the 2.4GHz dongle in the PR author's
    /// testing (dmesg command_class 07, command_id 81). Handle timeouts with backoff.
    static func getBatteryLevel() -> RazerReport {
        RazerReport(commandClass: 0x07, commandId: 0x80, dataSize: 0x02)
    }

    /// razer_chroma_standard_get_serial() -> get_razer_report(0x00, 0x82, 0x16).
    /// Response arguments hold the device's serial as an ASCII string — a stable per-unit id.
    static func getSerial() -> RazerReport {
        RazerReport(commandClass: 0x00, commandId: 0x82, dataSize: 0x16)
    }

    /// Decode a serial response into a sanitized string, or nil if blank/all-zero.
    static func parseSerial(_ resp: RazerReport) -> String? {
        let bytes = Array(resp.arguments.prefix(22)).prefix { $0 != 0 }
        let raw = String(decoding: bytes, as: UTF8.self)
        let s = raw.filter { $0.isLetter || $0.isNumber }
        guard s.count >= 4, Set(s).count > 1 else { return nil } // reject "" / "000000000000"
        return s
    }

    /// Convert a raw 0-255 battery argument byte to a 0-100 percentage.
    static func batteryPercent(fromRaw raw: UInt8) -> Int {
        Int((Double(raw) * 100.0 / 255.0).rounded())
    }

    /// razer_chroma_standard_get_firmware_version() -> get_razer_report(0x00, 0x81, 0x02).
    /// Response args[0] = major, args[1] = minor.
    static func getFirmwareVersion() -> RazerReport {
        RazerReport(commandClass: 0x00, commandId: 0x81, dataSize: 0x02)
    }

    /// "v1.3", the way OpenRazer prints it.
    static func parseFirmwareVersion(_ resp: RazerReport) -> String {
        "v\(resp.arguments[0]).\(resp.arguments[1])"
    }

    // --- Device mode (class 0x00, the DPI button's driver mode) ---
    //
    // razer_chroma_standard_{get,set}_device_mode. On a Cobra HyperSpeed by cable (0x00DA,
    // firmware v1.0, transaction id 0x1f, control interface) the read `00 84` answered `00 00`,
    // the write `00 04` with `03 00` answered status 02 echoing `03 00`, the read then answered
    // `03 00` and still did seconds later, and `00 00` written the same way read back `00 00`.
    // The same two bytes as over Bluetooth (`BLEProtocol.DeviceMode`). Written only to a mouse
    // with `RazerDevices.dpiButtonPrivateKeys` (`HIDDevice.writeDeviceMode`).

    /// get_razer_report(0x00, 0x84, 0x02). The answer's args[0] is the mode, args[1] its
    /// parameter (`parseDeviceMode`).
    static func getDeviceMode() -> RazerReport {
        RazerReport(commandClass: 0x00, commandId: 0x84, dataSize: 0x02)
    }

    /// get_razer_report(0x00, 0x04, 0x02), args [mode, 0]. Built only from a `DeviceMode`, so
    /// no other mode can be written this way.
    static func setDeviceMode(_ mode: BLEProtocol.DeviceMode) -> RazerReport {
        var r = RazerReport(commandClass: 0x00, commandId: 0x04, dataSize: 0x02)
        r.arguments[0] = mode.rawValue
        r.arguments[1] = 0x00
        return r
    }

    /// The mode a successful answer to `getDeviceMode` or `setDeviceMode` holds, as the same
    /// u16 a Bluetooth read gives (`BLEProtocol.parseDeviceMode`: `03 00` is 3). Nil for an
    /// answer that isn't a success or isn't to a device-mode command.
    static func parseDeviceMode(_ resp: RazerReport) -> UInt16? {
        guard resp.status == RazerStatus.successful.rawValue, resp.commandClass == 0x00,
              resp.commandId == 0x84 || resp.commandId == 0x04 else { return nil }
        return UInt16(resp.arguments[0]) | UInt16(resp.arguments[1]) << 8
    }

    /// One entry of the button-function table, base layer. Read: class 0x02, id 0x8C,
    /// args [slot, id, layer 0]; the reply's args 3–9 are the 7-byte block. The first
    /// argument is the onboard profile slot: VARSTORE (0x01) is slot 1, not the slot in use,
    /// as for DPI and lighting (`ActiveSlotChannel`).
    static func getButtonFunction(id: UInt8, slot: UInt8 = Razer.varstore) -> RazerReport {
        var r = RazerReport(commandClass: 0x02, commandId: 0x8C, dataSize: 0x0A)
        r.arguments[0] = slot
        r.arguments[1] = id
        return r
    }

    /// The same entry, written to profile `slot`. Class 0x02, id 0x0C; args 3–9 the block.
    /// Nothing else in the table, and no other profile slot, is touched.
    static func setButtonFunction(id: UInt8, block: [UInt8], slot: UInt8 = Razer.varstore) -> RazerReport {
        var r = RazerReport(commandClass: 0x02, commandId: 0x0C, dataSize: 0x0A)
        r.arguments[0] = slot
        r.arguments[1] = id
        for (i, byte) in block.prefix(7).enumerated() { r.arguments[3 + i] = byte }
        return r
    }

    /// razer_chroma_misc_get_charging_status() — command_class 0x07, command_id 0x84
    /// (confirmed against razerchromacommon.c:1067).
    static func getChargingStatus() -> RazerReport {
        RazerReport(commandClass: 0x07, commandId: 0x84, dataSize: 0x02)
    }

    /// razer_chroma_misc_set_dpi_xy(VARSTORE, dpi_x, dpi_y)
    ///   get_razer_report(0x04, 0x05, 0x07); args: [VARSTORE, x_hi, x_lo, y_hi, y_lo, 0, 0]
    /// DPI is clamped 100..45000 in the driver, so ARBITRARY DPI is supported (not just the
    /// 5 marketing stages) — the UI dial can be continuous.
    static func setDPI(x: UInt16, y: UInt16) -> RazerReport {
        let dx = min(max(x, 100), 45000)
        let dy = min(max(y, 100), 45000)
        var r = RazerReport(commandClass: 0x04, commandId: 0x05, dataSize: 0x07)
        r.arguments[0] = Razer.varstore
        r.arguments[1] = UInt8((dx >> 8) & 0xFF)
        r.arguments[2] = UInt8(dx & 0xFF)
        r.arguments[3] = UInt8((dy >> 8) & 0xFF)
        r.arguments[4] = UInt8(dy & 0xFF)
        return r
    }

    /// razer_chroma_misc_get_dpi_xy(VARSTORE) -> get_razer_report(0x04, 0x85, 0x07)
    /// Response mirrors the set layout: args[1..4] = x_hi, x_lo, y_hi, y_lo.
    static func getDPI() -> RazerReport {
        var r = RazerReport(commandClass: 0x04, commandId: 0x85, dataSize: 0x07)
        r.arguments[0] = Razer.varstore
        return r
    }

    /// Decode a DPI response into (x, y).
    static func parseDPI(_ resp: RazerReport) -> (x: UInt16, y: UInt16) {
        let x = (UInt16(resp.arguments[1]) << 8) | UInt16(resp.arguments[2])
        let y = (UInt16(resp.arguments[3]) << 8) | UInt16(resp.arguments[4])
        return (x, y)
    }

    // --- DPI, older one-byte command ---
    //
    // Some older mice refuse the pair above (0x03) and take each axis as one byte, 0xFF being
    // 6750 DPI whatever the sensor's own ceiling (`RazerDeviceInfo.usesOneByteDPI`). Ported
    // from OpenRazer: the reports from razerchromacommon.c, the scale from the daemon's
    // nagahex.py. No mouse has answered it to this app yet.

    /// 0xFF on the one-byte scale.
    static let oneByteDPIScale = 6750

    /// The byte for a DPI, the same one OpenRazer sends: `int(round(dpi / 6750 * 255, 2))`
    /// with the DPI clamped to 100...6750. That rounds down, except within 0.005 of the next
    /// byte. 255 / 6750 is 17 / 450, and the + 2 is that 0.005 in 450ths.
    static func dpiByte(from dpi: UInt16) -> UInt8 {
        let clamped = min(max(Int(dpi), 100), oneByteDPIScale)
        return UInt8((clamped * 17 + 2) / 450)
    }

    /// The DPI for a byte. One byte covers about 26 DPI, so several give the same one: this
    /// picks the multiple of 50 among them (what the slider and presets set), or else the
    /// lowest. OpenRazer rounds down here as well as on the write, so most values it reads
    /// come back one byte lower when written (31 reads as 820, which writes 30). Putting the
    /// user's DPI back must not move it, so this differs: 800 reads back as 800, and any DPI
    /// read here writes the byte it came from. Only bytes 0 to 2 can't, being under 100 DPI.
    static func dpi(fromByte byte: UInt8) -> UInt16 {
        let b = Int(byte)
        let round = UInt16((b * 450 + 447) / 17 / 50 * 50)
        if round >= 100, dpiByte(from: round) == byte { return round }
        return UInt16((b * 450 + 16) / 17)
    }

    /// razer_chroma_misc_set_dpi_xy_byte(dpi_x, dpi_y) -> get_razer_report(0x04, 0x01, 0x03);
    /// args: [x, y, 0]. No storage argument.
    static func setDPIOneByte(x: UInt16, y: UInt16) -> RazerReport {
        var r = RazerReport(commandClass: 0x04, commandId: 0x01, dataSize: 0x03)
        r.arguments[0] = dpiByte(from: x)
        r.arguments[1] = dpiByte(from: y)
        return r
    }

    /// razer_chroma_misc_get_dpi_xy_byte() -> get_razer_report(0x04, 0x81, 0x03).
    /// Response args[0] = x, args[1] = y.
    static func getDPIOneByte() -> RazerReport {
        RazerReport(commandClass: 0x04, commandId: 0x81, dataSize: 0x03)
    }

    static func parseDPIOneByte(_ resp: RazerReport) -> (x: UInt16, y: UInt16) {
        (dpi(fromByte: resp.arguments[0]), dpi(fromByte: resp.arguments[1]))
    }

    /// The report that sets the DPI on this kind of mouse.
    static func dpiWrite(x: UInt16, y: UInt16, oneByte: Bool) -> RazerReport {
        oneByte ? setDPIOneByte(x: x, y: y) : setDPI(x: x, y: y)
    }

    /// The report that reads the DPI, and how to decode its answer.
    static func dpiRead(oneByte: Bool) -> (report: RazerReport, parse: (RazerReport) -> (x: UInt16, y: UInt16)) {
        if oneByte { return (getDPIOneByte(), parseDPIOneByte) }
        return (getDPI(), parseDPI)
    }

    /// What a mouse that takes `dpi` reads back: the value itself, or on the one-byte scale
    /// the value its byte stands for.
    static func landedDPI(_ value: UInt16, oneByte: Bool) -> UInt16 {
        oneByte ? dpi(fromByte: dpiByte(from: value)) : value
    }

    /// razer_chroma_misc_get_dpi_stages(VARSTORE) -> get_razer_report(0x04, 0x86, 0x26)
    /// Response: args[1]=active stage, args[2]=count, then each stage is 7 bytes from args[3]:
    /// [stage#, x_hi, x_lo, y_hi, y_lo, 0, 0]. We read the X DPI of each.
    static func getDPIStages() -> RazerReport {
        var r = RazerReport(commandClass: 0x04, commandId: 0x86, dataSize: 0x26)
        r.arguments[0] = Razer.varstore
        return r
    }

    static func parseDPIStages(_ resp: RazerReport) -> [Int] {
        let count = Int(resp.arguments[2])
        guard count > 0, count <= 7 else { return [] }
        var stages: [Int] = []
        for i in 0..<count {
            let base = 4 + i * 7 // skip stage# byte → x_hi, x_lo
            guard base + 1 < 80 else { break }
            let x = (Int(resp.arguments[base]) << 8) | Int(resp.arguments[base + 1])
            if x > 0 { stages.append(x) }
        }
        return stages
    }

    /// The active stage byte from a get-DPI-stages response (args[1]).
    static func parseActiveDPIStage(_ resp: RazerReport) -> Int { Int(resp.arguments[1]) }

    /// A stage table as the mouse reports it, with its own stage numbers. Mice number their
    /// stages from 1 in the reply, and the active byte names one of those numbers, so an edit
    /// writes the numbers back as read instead of assuming a base.
    struct DPIStageTable: Equatable {
        var activeID: UInt8
        var ids: [UInt8]
        var values: [Int]

        /// Index into `values` of the active stage, or nil when the byte names none of them.
        var activeIndex: Int? { ids.firstIndex(of: activeID) }

        /// The table with the stage after the active one active, after the last the first, as
        /// the DPI button steps in normal mode. For MacRazer's DPI cycle in driver mode over
        /// USB, where the firmware no longer steps it (`MouseController.cycleDpiStage`). An
        /// active byte that names no stage steps to the first. Nil with one stage or none:
        /// there is nowhere to go. The same rule as `BLEProtocol.DPIStageTable.nextStage()`.
        func nextStage() -> DPIStageTable? {
            guard ids.count > 1, ids.count == values.count else { return nil }
            var next = self
            next.activeID = ids[activeIndex.map { ($0 + 1) % ids.count } ?? 0]
            return next
        }
    }

    /// The whole table from a get-DPI-stages response, or nil when it's empty, too long, or
    /// has a zero entry (`parseDPIStages` would drop it and the indices would no longer line up).
    static func parseDPIStageTable(_ resp: RazerReport) -> DPIStageTable? {
        let count = Int(resp.arguments[2])
        guard (1...maxDPIStages).contains(count) else { return nil }
        var ids: [UInt8] = []
        var values: [Int] = []
        for i in 0..<count {
            let base = 3 + i * 7
            let x = (Int(resp.arguments[base + 1]) << 8) | Int(resp.arguments[base + 2])
            guard x > 0 else { return nil }
            ids.append(resp.arguments[base])
            values.append(x)
        }
        return DPIStageTable(activeID: resp.arguments[1], ids: ids, values: values)
    }

    /// Writes `table` back with the mouse's own stage numbers and active byte.
    static func setDPIStages(_ table: DPIStageTable) -> RazerReport {
        var r = RazerReport(commandClass: 0x04, commandId: 0x06, dataSize: 0x26)
        let count = min(table.values.count, table.ids.count, maxDPIStages)
        r.arguments[0] = Razer.varstore
        r.arguments[1] = table.activeID
        r.arguments[2] = UInt8(count)
        for i in 0..<count {
            let dpi = UInt16(max(100, min(table.values[i], 45000)))
            let base = 3 + i * 7
            r.arguments[base] = table.ids[i]
            r.arguments[base + 1] = UInt8((dpi >> 8) & 0xFF)
            r.arguments[base + 2] = UInt8(dpi & 0xFF)
            r.arguments[base + 3] = UInt8((dpi >> 8) & 0xFF)
            r.arguments[base + 4] = UInt8(dpi & 0xFF)
        }
        return r
    }

    /// Devices store at most 5 stages (dataSize 0x26 = 3 header bytes + 5 × 7-byte records).
    static let maxDPIStages = 5

    /// razer_chroma_misc_set_dpi_stages(VARSTORE, count, active_stage, dpi[])
    ///   get_razer_report(0x04, 0x06, 0x26); args: [VARSTORE, active, count,
    ///   then per stage: stage# (0-based), x_hi, x_lo, y_hi, y_lo, 0, 0].
    /// X is used for Y too — the app treats DPI as symmetric everywhere.
    static func setDPIStages(_ stages: [Int], activeStage: Int) -> RazerReport {
        var r = RazerReport(commandClass: 0x04, commandId: 0x06, dataSize: 0x26)
        let clamped = stages.prefix(maxDPIStages).map { UInt16(max(100, min($0, 45000))) }
        r.arguments[0] = Razer.varstore
        r.arguments[1] = UInt8(max(0, min(activeStage, clamped.count - 1)))
        r.arguments[2] = UInt8(clamped.count)
        var offset = 3
        for (i, dpi) in clamped.enumerated() {
            r.arguments[offset] = UInt8(i) // stage number, 0-based per the reference
            r.arguments[offset + 1] = UInt8((dpi >> 8) & 0xFF)
            r.arguments[offset + 2] = UInt8(dpi & 0xFF)
            r.arguments[offset + 3] = UInt8((dpi >> 8) & 0xFF)
            r.arguments[offset + 4] = UInt8(dpi & 0xFF)
            offset += 7 // two reserved bytes stay 0
        }
        return r
    }

    /// razer_chroma_misc_set_polling_rate(rate)
    ///   get_razer_report(0x00, 0x05, 0x01); arg0: 1000->0x01, 500->0x02, 125->0x08
    static func setPollingRate(_ hz: Int) -> RazerReport {
        var r = RazerReport(commandClass: 0x00, commandId: 0x05, dataSize: 0x01)
        switch hz {
        case 1000: r.arguments[0] = 0x01
        case 500:  r.arguments[0] = 0x02
        case 250:  r.arguments[0] = 0x04
        case 125:  r.arguments[0] = 0x08
        default:   r.arguments[0] = 0x02 // driver default is 500Hz
        }
        return r
    }

    /// razer_chroma_misc_get_polling_rate() -> get_razer_report(0x00, 0x85, 0x01)
    /// Response arg[0]: 0x01->1000, 0x02->500, 0x08->125.
    static func getPollingRate() -> RazerReport {
        RazerReport(commandClass: 0x00, commandId: 0x85, dataSize: 0x01)
    }

    /// Decode a poll-rate response arg[0] to Hz (0 if unrecognised).
    static func parsePollingRate(_ resp: RazerReport) -> Int {
        switch resp.arguments[0] {
        case 0x01: return 1000
        case 0x02: return 500
        // Not in OpenRazer's table, but the byte is 1000 divided by the rate, and a Pro Click V2
        // Vertical Edition left at 250 Hz answers it.
        case 0x04: return 250
        case 0x08: return 125
        default:   return 0
        }
    }

    /// Supported polling rates for this device (basic command set).
    static let supportedPollingRates = [125, 500, 1000]

    // --- Polling rate, newer command (polling_rate2) ---
    //
    // The mice that answer the classic pair with "not supported" (0x05) take this one
    // (`RazerDeviceInfo.usesPollingRate2`). Taken from fn-milans's Basilisk V4 Pro work
    // (#55), where it was written and read back on the mouse, and checked against OpenRazer's
    // razer_chroma_misc_{get,set}_polling_rate2.

    /// razer_chroma_misc_get_polling_rate2() -> get_razer_report(0x00, 0xC0, 0x01).
    /// Response arg[1] is the rate code (`pollingRate2Codes`). The Basilisk V4 Pro, V4
    /// HyperSpeed, Mouse Dock V2 Pro and DeathAdder V3 answered `00 08` (1000 Hz) in test
    /// reports, and a Viper V4 Pro on its cable `00 01` (8000 Hz).
    static func getPollingRate2() -> RazerReport {
        RazerReport(commandClass: 0x00, commandId: 0xC0, dataSize: 0x01)
    }

    /// razer_chroma_misc_set_polling_rate2(rate, argument) -> get_razer_report(0x00, 0x40, 0x02),
    /// args [argument, code]. An unknown rate falls back to 1000 Hz.
    static func setPollingRate2(_ hz: Int, argument: UInt8) -> RazerReport {
        var r = RazerReport(commandClass: 0x00, commandId: 0x40, dataSize: 0x02)
        r.arguments[0] = argument
        r.arguments[1] = pollingRate2Codes.first { $0.hz == hz }?.code ?? 0x08
        return r
    }

    /// Decode a polling_rate2 answer to Hz (0 if unrecognised).
    static func parsePollingRate2(_ resp: RazerReport) -> Int {
        pollingRate2Codes.first { $0.code == resp.arguments[1] }?.hz ?? 0
    }

    /// OpenRazer's polling_rate2 codes, one bit per rate.
    static let pollingRate2Codes: [(hz: Int, code: UInt8)] = [
        (8000, 0x01), (4000, 0x02), (2000, 0x04), (1000, 0x08), (500, 0x10), (250, 0x20), (125, 0x40),
    ]

    /// The reports that set the rate, in order. OpenRazer sends every polling_rate2 mouse the
    /// write twice, with argument 0x00 and then 0x01 ("maybe varstore"), on the cable too. The
    /// second one's status isn't what counts: the caller reads the rate back.
    static func setPollingRateReports(_ hz: Int, usesPollingRate2: Bool) -> [RazerReport] {
        setPollingRateReports(hz, command: usesPollingRate2 ? .rate2 : .classic)
    }

    static func setPollingRateReports(_ hz: Int, command: PollingCommand) -> [RazerReport] {
        switch command {
        case .classic: return [setPollingRate(hz)]
        case .rate2: return [setPollingRate2(hz, argument: 0x00), setPollingRate2(hz, argument: 0x01)]
        case .basiliskV4HyperSpeed: return [setPollingRateV4HyperSpeed(hz)]
        }
    }

    /// The report that reads the rate, and how to decode its answer.
    static func pollingRateRead(usesPollingRate2: Bool) -> (report: RazerReport, parse: (RazerReport) -> Int) {
        pollingRateRead(command: usesPollingRate2 ? .rate2 : .classic)
    }

    static func pollingRateRead(command: PollingCommand) -> (report: RazerReport, parse: (RazerReport) -> Int) {
        switch command {
        case .classic: return (getPollingRate(), parsePollingRate)
        case .rate2: return (getPollingRate2(), parsePollingRate2)
        case .basiliskV4HyperSpeed: return (getPollingRateV4HyperSpeed(), parsePollingRateV4HyperSpeed)
        }
    }

    // --- Polling rate, Basilisk V4 HyperSpeed ---
    //
    // This mouse answers both the classic pair (00:05/00:85) and polling_rate2 (00:40/00:C0)
    // with "not supported" (0x05). It takes 00:0E to set and 00:8E to read, args [0x01, code],
    // with the classic codes: 0x01 = 1000, 0x02 = 500, 0x08 = 125 Hz. From
    // openrazer/openrazer#2959 (USB captures of Synapse 4, replayed on the mouse). 1000 Hz is
    // the bundled receiver's top rate. 0x04 = 250 Hz isn't in those captures, but the byte is
    // 1000 over the rate, as in the classic command, and the cable can leave the mouse there.
    // So it is read, and written to put the rate back, but not one of the rates offered.

    static let pollingRatesV4HyperSpeed = [125, 500, 1000]

    static func getPollingRateV4HyperSpeed() -> RazerReport {
        var r = RazerReport(commandClass: 0x00, commandId: 0x8E, dataSize: 0x02)
        r.arguments[0] = 0x01
        return r
    }

    /// An unknown rate falls back to 1000 Hz, as polling_rate2's does.
    static func setPollingRateV4HyperSpeed(_ hz: Int) -> RazerReport {
        var r = RazerReport(commandClass: 0x00, commandId: 0x0E, dataSize: 0x02)
        r.arguments[0] = 0x01
        switch hz {
        case 500: r.arguments[1] = 0x02
        case 250: r.arguments[1] = 0x04
        case 125: r.arguments[1] = 0x08
        default: r.arguments[1] = 0x01
        }
        return r
    }

    static func parsePollingRateV4HyperSpeed(_ resp: RazerReport) -> Int {
        switch resp.arguments[1] {
        case 0x01: return 1000
        case 0x02: return 500
        case 0x04: return 250
        case 0x08: return 125
        default: return 0
        }
    }

    // --- Power: idle time and low battery threshold (class 0x07) ---
    //
    // From OpenRazer's razerchromacommon.c (razer_chroma_misc_{get,set}_idle_time and
    // razer_chroma_misc_{get,set}_low_battery_threshold), which razermouse_driver.c exposes as
    // the `device_idle_time` and `charge_low_threshold` attributes. Not every mouse has them:
    // the driver's per-PID switches decide, and `RazerDeviceInfo.supportsIdleTime` /
    // `supportsLowBatteryThreshold` follow those. Checked on a Viper Ultimate through its
    // dongle (0x007B), docked and undocked, 2026-12-07: idle time 60, 75, 120 and 900 s and
    // thresholds 15, 20 and 25% each read back as set, status 0x02. Untested: the wired
    // Viper Ultimate (0x007A), thresholds above 25% (this code stops at 25%), and what the
    // mouse does at the threshold.

    /// The seconds before the mouse goes into powersave. razer_chroma_misc_set_idle_time
    /// clamps to this: "must be between 60sec-900sec".
    static let idleTimeRange = 60...900

    /// razer_chroma_misc_get_idle_time() -> get_razer_report(0x07, 0x83, 0x02).
    /// Response args[0..1] are the seconds, big-endian (razer_attr_read_device_idle_time).
    static func getIdleTime() -> RazerReport {
        RazerReport(commandClass: 0x07, commandId: 0x83, dataSize: 0x02)
    }

    /// razer_chroma_misc_set_idle_time(idle_time) -> get_razer_report(0x07, 0x03, 0x02), the
    /// seconds in args[0..1] big-endian, clamped to `idleTimeRange` as OpenRazer clamps them.
    static func setIdleTime(seconds: Int) -> RazerReport {
        var r = RazerReport(commandClass: 0x07, commandId: 0x03, dataSize: 0x02)
        let clamped = max(idleTimeRange.lowerBound, min(seconds, idleTimeRange.upperBound))
        r.arguments[0] = UInt8((clamped >> 8) & 0xFF)
        r.arguments[1] = UInt8(clamped & 0xFF)
        return r
    }

    /// The idle time an answer holds, in seconds, whatever it is: a value outside
    /// `idleTimeRange` is the mouse's own business, and the caller decides whether to show it.
    static func parseIdleTime(_ resp: RazerReport) -> Int {
        Int(resp.arguments[0]) << 8 | Int(resp.arguments[1])
    }

    /// The percentages the low battery threshold can be set to. OpenRazer's set command clamps
    /// the byte to 0x0C...0x3F, which its comment gives as 5% to 25% ("0x3F = 25%, 0x26 = 15%,
    /// 0x0C = 5%"). Razer's own software may offer more; nothing here says the mouse takes it.
    static let lowBatteryThresholdRange = 5...25
    /// The byte range behind `lowBatteryThresholdRange`, razer_chroma_misc_set_low_battery_threshold.
    static let lowBatteryThresholdBytes: ClosedRange<UInt8> = 0x0C...0x3F

    /// razer_chroma_misc_get_low_battery_threshold() -> get_razer_report(0x07, 0x81, 0x01).
    /// Response args[0] is the threshold byte (0-255 scale, like the battery level).
    ///
    /// Not 0x82, which is OpenRazer's razer_chroma_misc_get_dock_brightness.
    static func getLowBatteryThreshold() -> RazerReport {
        RazerReport(commandClass: 0x07, commandId: 0x81, dataSize: 0x01)
    }

    /// The byte for a percentage the way OpenRazer's daemon makes it (`floor(percent / 100 *
    /// 255)`, mamba.py set_low_battery_threshold), then clamped to `lowBatteryThresholdBytes`
    /// as the driver clamps it: 5 -> 0x0C, 15 -> 0x26, 25 -> 0x3F.
    static func lowBatteryThresholdByte(percent: Int) -> UInt8 {
        let byte = percent * 255 / 100
        return UInt8(max(Int(lowBatteryThresholdBytes.lowerBound), min(byte, Int(lowBatteryThresholdBytes.upperBound))))
    }

    /// razer_chroma_misc_set_low_battery_threshold(threshold) -> get_razer_report(0x07, 0x01,
    /// 0x01), the byte in args[0].
    static func setLowBatteryThreshold(percent: Int) -> RazerReport {
        var r = RazerReport(commandClass: 0x07, commandId: 0x01, dataSize: 0x01)
        r.arguments[0] = lowBatteryThresholdByte(percent: percent)
        return r
    }

    /// The percentage an answer holds, rounded as the daemon rounds it (mamba.py
    /// get_low_battery_threshold), whatever the byte is.
    static func parseLowBatteryThreshold(_ resp: RazerReport) -> Int {
        batteryPercent(fromRaw: resp.arguments[0])
    }

    /// Where a slider spanning `range` sits for a value the mouse holds, which may be past
    /// either end (Razer's own software may set one). The popover shows the held value itself.
    static func sliderPosition(held: Int, in range: ClosedRange<Int>) -> Double {
        Double(max(range.lowerBound, min(held, range.upperBound)))
    }

    /// The chip to highlight: the slider's value while the mouse holds one inside `range`,
    /// none for a held value past it, which the slider's pinned end would otherwise pass off
    /// as chosen.
    static func chipSelection(held: Int?, sliderValue: Double, in range: ClosedRange<Int>) -> Int? {
        guard let held, range.contains(held) else { return nil }
        return Int(sliderValue)
    }

    // --- Lighting (extended matrix effect command, class 0x0F / id 0x02) ---
    //
    // Cobra Pro / HyperSpeed drive ALL lighting as one group via led_id ZERO_LED (0x00).
    // The "4 zones" in Razer's marketing are NOT independently addressable in this protocol;
    // the daemon only exposes "all LEDs" + a separate "logo" (LOGO_LED 0x04) group.
    // Extended-matrix effect ids: none=0x00, static=0x01, breathing=0x02, spectrum=0x03, wave=0x04.
    static let zeroLed: UInt8 = 0x00

    /// razer_chroma_extended_matrix_effect_base(arg_size, VARSTORE, led, effect_id)
    ///   get_razer_report(0x0F, 0x02, arg_size); args[0]=store, args[1]=led, args[2]=effect
    private static func effectBase(argSize: UInt8, led: UInt8, effect: UInt8) -> RazerReport {
        var r = RazerReport(commandClass: 0x0F, commandId: 0x02, dataSize: argSize)
        r.arguments[0] = Razer.varstore
        r.arguments[1] = led
        r.arguments[2] = effect
        return r
    }

    /// Static colour. base(0x09, …, 0x01); args[5]=0x01, args[6..8]=r,g,b.
    static func setStatic(led: UInt8 = zeroLed, rgb: RGB) -> RazerReport {
        var r = effectBase(argSize: 0x09, led: led, effect: 0x01)
        r.arguments[5] = 0x01
        r.arguments[6] = rgb.r
        r.arguments[7] = rgb.g
        r.arguments[8] = rgb.b
        return r
    }

    /// Breathing in one colour. razer_chroma_extended_matrix_effect_breathing_single:
    /// base(0x09, …, 0x02); args[3]=0x01, args[5]=0x01 (colour count), args[6..8]=r,g,b.
    /// No speed: in a hardware test, wave's speed byte in args[4] changed nothing here.
    static func setBreathingSingle(led: UInt8 = zeroLed, rgb: RGB) -> RazerReport {
        var r = effectBase(argSize: 0x09, led: led, effect: 0x02)
        r.arguments[3] = 0x01
        r.arguments[5] = 0x01
        r.arguments[6] = rgb.r
        r.arguments[7] = rgb.g
        r.arguments[8] = rgb.b
        return r
    }

    /// Breathing that alternates two colours. razer_chroma_extended_matrix_effect_breathing_dual:
    /// base(0x0C, …, 0x02); args[3]=0x02, args[5]=0x02, args[6..8]=first, args[9..11]=second.
    static func setBreathingDual(led: UInt8 = zeroLed, rgb1: RGB, rgb2: RGB) -> RazerReport {
        var r = effectBase(argSize: 0x0C, led: led, effect: 0x02)
        r.arguments[3] = 0x02
        r.arguments[5] = 0x02
        r.arguments[6] = rgb1.r
        r.arguments[7] = rgb1.g
        r.arguments[8] = rgb1.b
        r.arguments[9] = rgb2.r
        r.arguments[10] = rgb2.g
        r.arguments[11] = rgb2.b
        return r
    }

    /// Breathing in colours the mouse picks. razer_chroma_extended_matrix_effect_breathing_random:
    /// base(0x06, …, 0x02), no further arguments.
    static func setBreathingRandom(led: UInt8 = zeroLed) -> RazerReport {
        effectBase(argSize: 0x06, led: led, effect: 0x02)
    }

    /// Spectrum cycle. base(0x06, …, 0x03).
    static func setSpectrum(led: UInt8 = zeroLed) -> RazerReport {
        effectBase(argSize: 0x06, led: led, effect: 0x03)
    }

    /// Wave. base(0x06, …, 0x04); args[3]=direction (0..2), args[4]=speed (0x28 default).
    static func setWave(led: UInt8 = zeroLed, direction: UInt8 = 0x01, speed: UInt8 = WaveSpeed.standard) -> RazerReport {
        var r = effectBase(argSize: 0x06, led: led, effect: 0x04)
        r.arguments[3] = min(direction, 0x02)
        r.arguments[4] = speed
        return r
    }

    /// Off. base(0x06, …, 0x00).
    static func setNone(led: UInt8 = zeroLed) -> RazerReport {
        effectBase(argSize: 0x06, led: led, effect: 0x00)
    }

    /// The command for a `LightingEffect` on one LED group, mouse or keyboard alike.
    /// `waveSpeed` is the wave's speed byte (see `WaveSpeed`); the other effects have none.
    static func effect(_ effect: LightingEffect, color: RGB, led: UInt8 = zeroLed,
                       waveSpeed: UInt8 = WaveSpeed.standard) -> RazerReport {
        switch effect {
        case .staticColor: return setStatic(led: led, rgb: color)
        case .breathing: return setBreathingSingle(led: led, rgb: color)
        case .spectrum: return setSpectrum(led: led)
        case .wave: return setWave(led: led, speed: waveSpeed)
        case .off: return setNone(led: led)
        }
    }

    /// razer_chroma_extended_matrix_get_effect-style read: get_razer_report(0x0F, 0x82, 0x0C);
    /// args: store, led. The answer's args[2...] have the write's layout (effect id, then its
    /// arguments). Seen on hardware: args[0] comes back 0, and ZERO_LED answers as LOGO.
    static func getEffect(led: UInt8) -> RazerReport {
        var r = RazerReport(commandClass: 0x0F, commandId: 0x82, dataSize: 0x0C)
        r.arguments[0] = Razer.varstore
        r.arguments[1] = led
        return r
    }

    /// The write that puts back the effect `reply` (a `getEffect` answer) describes, on `led`
    /// (the led asked, not the one the answer names). Built with the builders above, so only
    /// shapes they make come back. nil for anything else, and for an answer whose args[0]
    /// isn't 0: a mouse that only echoes the request (args[0] = VARSTORE, the rest 0) has said
    /// nothing. Off is never put back either: an answer of all zeros looks the same as off,
    /// and a mouse left dark is worse than one left in the app's colour. The answer must name
    /// the led asked, except ZERO_LED, which answers as another zone (LOGO on the Lancehead
    /// TE and the Basilisk V4 Pro). Another zone's effect is not this one's.
    static func effectRestore(from reply: RazerReport, led: UInt8) -> RazerReport? {
        let a = reply.arguments
        guard reply.status == RazerStatus.successful.rawValue, a.count >= 12, a[0] == 0,
              a[1] == led || led == zeroLed else { return nil }
        func rgb(_ i: Int) -> RGB { RGB(r: a[i], g: a[i + 1], b: a[i + 2]) }
        switch (a[2], a[3], a[5]) {
        case (0x01, _, 0x01): return setStatic(led: led, rgb: rgb(6))
        case (0x02, 0x01, 0x01): return setBreathingSingle(led: led, rgb: rgb(6))
        case (0x02, 0x02, 0x02): return setBreathingDual(led: led, rgb1: rgb(6), rgb2: rgb(9))
        case (0x03, _, _): return setSpectrum(led: led)
        case (0x04, _, _) where a[3] <= 0x02: return setWave(led: led, direction: a[3], speed: a[4])
        default: return nil
        }
    }

    /// The same effect for each zone in `leds`, in order: one report per zone
    /// (`RazerDevices.effectLeds`). The bytes per report are exactly `effect(…led:)`'s.
    static func effect(_ effect: LightingEffect, color: RGB, leds: [UInt8],
                       waveSpeed: UInt8 = WaveSpeed.standard) -> [RazerReport] {
        leds.map { self.effect(effect, color: color, led: $0, waveSpeed: waveSpeed) }
    }

    // --- LED brightness (extended matrix, class 0x0F) ---

    /// razer_chroma_extended_matrix_brightness(VARSTORE, led, brightness)
    ///   get_razer_report(0x0F, 0x04, 0x03); args: store, led, brightness (0–255)
    /// NOTE: brightness lives on a different LED group than the effect commands, and which
    /// group varies per model — the Cobra HyperSpeed answers only on LOGO_LED (0x04), the
    /// Basilisk V3 X HyperSpeed only on SCROLL_LED (0x01), and every other group returns
    /// status 0x03 (failure). Both verified on hardware.
    ///
    /// `led` is deliberately required rather than defaulted to the Cobra family's value: a
    /// hardcoded LOGO_LED is exactly the bug this parameter was added to fix, and it failed
    /// silently — the device refuses, nothing surfaces, the slider simply does nothing. A
    /// default would let the next call site reproduce that without a compiler error. Pass
    /// `RazerDevices.brightnessLed(pid:)`, which falls back to LOGO_LED for unknown models.
    static func setBrightness(_ value: UInt8, led: UInt8) -> RazerReport {
        var r = RazerReport(commandClass: 0x0F, commandId: 0x04, dataSize: 0x03)
        r.arguments[0] = Razer.varstore
        r.arguments[1] = led
        r.arguments[2] = value
        return r
    }

    /// razer_chroma_extended_matrix_get_brightness(VARSTORE, LOGO_LED)
    ///   get_razer_report(0x0F, 0x84, 0x03). Response args[2] = brightness (0–255).
    static func getBrightness(led: UInt8) -> RazerReport {
        var r = RazerReport(commandClass: 0x0F, commandId: 0x84, dataSize: 0x03)
        r.arguments[0] = Razer.varstore
        r.arguments[1] = led
        return r
    }

    static func brightnessPercent(fromRaw raw: UInt8) -> Int { Int((Double(raw) * 100 / 255).rounded()) }
    static func brightnessRaw(fromPercent pct: Int) -> UInt8 { UInt8((Double(max(0, min(pct, 100))) * 255 / 100).rounded()) }
}

/// Which polling-rate command a mouse takes (`RazerDevices.pollingCommand`).
enum PollingCommand: Equatable, Sendable {
    /// 00:05 / 00:85.
    case classic
    /// polling_rate2, 00:40 / 00:C0: the HyperPolling mice.
    case rate2
    /// 00:0E / 00:8E (`RazerCommands.getPollingRateV4HyperSpeed`).
    case basiliskV4HyperSpeed
}
