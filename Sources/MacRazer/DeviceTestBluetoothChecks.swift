// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The Bluetooth test's DPI and lighting checks: the USB test's DPI and lighting steps, over
/// Razer's Bluetooth service, with only the writes the app already makes on the Cobra
/// HyperSpeed (0x00DC) and the Basilisk V3 X HyperSpeed (0x00BA). Each check puts back what it
/// changed and reads it again to be sure. Run only when the person asks, in the app; the CLI's
/// Bluetooth test stays read-only. The DPI button check is apart (DeviceTestDpiButton.swift).
extension DeviceTestSteps {
    /// Every key the checks may write. `BluetoothProbe.write` refuses any other.
    /// - the stage table, to select another stage, as the DPI button and the popover do;
    /// - brightness on the scroll wheel (0x01, the V3 X), the logo and the underglow (0x04 and
    ///   0x0A, the Cobra);
    /// - the whole mouse's static colour.
    static let bluetoothWriteKeys: [BLEProtocol.Key] = [
        .dpiStagesSet,
        .brightnessSet(led: Razer.scrollLed), .brightnessSet(led: Razer.logoLed),
        .brightnessSet(led: Razer.underglowLed),
        .staticColor,
    ]

    /// Whether the checks may write `key`: only the keys in `bluetoothWriteKeys`.
    static func mayWrite(_ key: BLEProtocol.Key) -> Bool { bluetoothWriteKeys.contains(key) }

    /// The lights the checks dim, by the names the report and the Worker use for them.
    static let bluetoothDimLeds: [(name: String, led: UInt8)] = [
        ("SCROLL", Razer.scrollLed), ("LOGO", Razer.logoLed), ("UNDERGLOW", Razer.underglowLed),
    ]

    /// The lights whose effect the red check reads, so none of them is left red: every zone the
    /// read-only test asks about.
    static let bluetoothEffectLeds: [UInt8] = [0x00, 0x01, 0x04, 0x05, 0x0A]

    /// Whether the read-only test found anything the checks could change: Razer's service
    /// answered, and the stage table or a light that can be dimmed answered too.
    static func offersBluetoothChecks(_ report: DeviceReport) -> Bool {
        guard report.device.connection == .bluetooth, report.identify.outcome == .passed,
              let reads = report.capabilities?.reads else { return false }
        let dimmable = Set(bluetoothDimLeds.map(\.led))
        return reads.contains { read in
            guard read.answer == .answered else { return false }
            if read.name == "dpiStages" { return true }
            return read.name == "brightness" && read.led.map(dimmable.contains) == true && (read.response?.first ?? 0) > 0
        }
    }

    // MARK: DPI

    /// Whether the read-only test's stage table read answered. True when it wasn't asked, so
    /// the check finds out itself.
    static func stagesAnswered(_ report: DeviceReport) -> Bool {
        guard let read = report.capabilities?.reads.first(where: { $0.name == "dpiStages" }) else { return true }
        return read.answer == .answered
    }

    /// Selects the next DPI stage, reads the table back, and selects the original stage again.
    /// The stages themselves never change. Only a table that the app's encoding writes back
    /// byte for byte is touched: one with a different X and Y, its own stage numbering, values
    /// out of range, or a trailing byte the mouse didn't send would come back changed, so it's
    /// left alone and the step skipped.
    /// `stagesAnswered` is false when the read-only test asked for the stage table and got no
    /// answer: the mouse isn't asked again, and the step is not supported.
    static func bluetoothDPI(_ channel: BluetoothWriteChannel, stagesAnswered: Bool = true)
        -> DeviceReport.StepRecord<DeviceReport.DPIData> {
        var record = DeviceReport.StepRecord<DeviceReport.DPIData>()
        guard stagesAnswered else {
            record.outcome = .notSupported
            record.error = "The mouse didn't answer for its DPI stages over Bluetooth."
            return record
        }
        var data = DeviceReport.DPIData()
        let raw: [UInt8]
        do {
            raw = Array(try channel.read(.dpiStagesGet))
        } catch {
            // A mouse that refuses the stage read has no DPI stages over Bluetooth: missing,
            // not broken. A timeout says nothing, so that one fails.
            record.error = String(describing: error)
            record.outcome = DeviceProbe.isRefusal(error) ? .notSupported : .failed
            return record
        }
        do {
            let original = try BLEProtocol.DPIStageTable(decoding: raw)
            data.original = original.values[original.active]
            data.stages = original.values
            data.activeStageByte = Int(raw[0])
            data.firstStageNumber = raw.count > 2 ? Int(raw[2]) : nil
            guard writesBack(original, raw: raw) else {
                record.outcome = .skipped
                record.error = "The DPI stages aren't in the layout MacRazer writes, so they were left alone."
                record.data = data
                return record
            }
            guard let test = original.nextStage() else {
                record.outcome = .skipped
                record.error = "The mouse has one DPI stage, so there's no other stage to select."
                record.data = data
                return record
            }
            data.test = test.values[test.active]
            var wrote = false
            defer {
                // On every path once anything was written: the person's stage goes back.
                if wrote { data.restored = writeStages(channel, original) == original }
            }
            wrote = true
            let readBack = writeStages(channel, test)
            data.readBack = readBack.map { $0.values[$0.active] }
            record.outcome = readBack == test ? .passed : .failed
            if readBack == nil { record.error = "The mouse didn't take the other stage, or didn't say which it's on." }
        } catch {
            record.error = String(describing: error)
            record.outcome = .failed
        }
        if record.outcome == .passed, !data.restored { record.outcome = .failed }
        record.data = data
        return record
    }

    /// The table, encoded as the app writes it, is the bytes the mouse sent. The mouse leaves
    /// the last stage's final byte off its replies (`BLEProtocol.DPIStageTable`), which is only
    /// known to be zero when the other trailing bytes are.
    static func writesBack(_ table: BLEProtocol.DPIStageTable, raw: [UInt8]) -> Bool {
        guard !table.missesTrailingByte else { return false }
        let encoded = table.encoded()
        return raw == encoded || raw == Array(encoded.dropLast())
    }

    /// Writes the table and reads it back. Nil when the write or the read failed.
    private static func writeStages(_ channel: BluetoothWriteChannel,
                                    _ table: BLEProtocol.DPIStageTable) -> BLEProtocol.DPIStageTable? {
        guard (try? channel.write(.dpiStagesSet, payload: table.encoded())) != nil,
              let back = try? channel.read(.dpiStagesGet) else { return nil }
        return try? BLEProtocol.DPIStageTable(decoding: Array(back))
    }

    // MARK: Lighting

    /// The effect a zone reads as, when it's one static colour: `01 00 00 01 r g b`. The
    /// Cobra HyperSpeed reads Razer green that way in a device test report: `01 00 00 01 44 D6 2C`.
    /// Anything else (the V3 X's zeros, the V3 Pro 35K's `03 …`) is an effect MacRazer can't
    /// write back over Bluetooth.
    static func staticColour(fromEffect bytes: [UInt8]) -> RGB? {
        guard bytes.count >= 7, bytes[0] == 0x01, bytes[1] == 0, bytes[2] == 0, bytes[3] == 0x01 else { return nil }
        return RGB(r: bytes[4], g: bytes[5], b: bytes[6])
    }

    /// The static colour write the app makes over Bluetooth (`BLEProtocol.request(for:stages:)`).
    static func staticColourPayload(_ colour: RGB) -> [UInt8] { [0x04, 0, 0, 0, 0, colour.r, colour.g, colour.b] }

    /// The USB lighting step's two checks, over Bluetooth. First each lit light that can be
    /// dimmed goes dark for `seconds` and comes back to its exact brightness. Then, only when
    /// every zone that answers reads as one and the same static colour, the mouse turns red for
    /// `seconds` and goes back to that colour, read again to confirm. With any other effect
    /// there's no write that puts it back, so red is skipped (`redSkipped`) and the mouse keeps
    /// its effect. The questions come afterwards, as on USB.
    static func bluetoothLighting(_ channel: BluetoothWriteChannel, seconds: Double,
                                  wait: (Double) -> Void = { Thread.sleep(forTimeInterval: $0) })
        -> DeviceReport.StepRecord<DeviceReport.LightingData> {
        var record = DeviceReport.StepRecord<DeviceReport.LightingData>()
        var data = DeviceReport.LightingData()
        let lit = bluetoothDimLeds.compactMap { name, led -> (String, UInt8, UInt8)? in
            guard let raw = try? channel.read(.brightnessGet(led: led)).first, raw > 0 else { return nil }
            return (name, led, raw)
        }
        guard !lit.isEmpty else {
            record.outcome = .skipped
            record.error = "No light answered on the zones MacRazer can change over Bluetooth."
            return record
        }
        data.groups = Dictionary(lit.map { ($0.0, $0.2) }, uniquingKeysWith: { first, _ in first })

        // Read before anything is written, so the red decision doesn't depend on the dim.
        let effects = Dictionary(bluetoothEffectLeds.compactMap { led in
            // A zone that answers with no bytes isn't there (0x0A on the Naga Pro).
            (try? channel.read(Key(0x10, 0x83, 0x01, led))).flatMap { $0.isEmpty ? nil : (led, Array($0)) }
        }, uniquingKeysWith: { first, _ in first })
        let colours = effects.values.map(staticColour(fromEffect:))
        // Every lit light must have said its colour: the colour write has no LED byte, and a
        // light that didn't say could be left red.
        let original: RGB? = {
            guard lit.allSatisfy({ effects[$0.1] != nil }),
                  let first = colours.first, let colour = first,
                  colours.allSatisfy({ $0 == colour }) else { return nil }
            return colour
        }()

        var dimmedAny = false
        for (_, led, _) in lit {
            dimmedAny = (try? channel.write(.brightnessSet(led: led), payload: [0])) != nil || dimmedAny
        }
        data.dimShown = dimmedAny
        if dimmedAny { wait(seconds) }
        var allBack = restoreBrightness(channel, lit)

        if let original {
            let red = RGB(r: 255, g: 0, b: 0)
            data.redShown = (try? channel.write(.staticColor, payload: staticColourPayload(red))) != nil
            if data.redShown { wait(seconds) }
            // Put back even when the red write said nothing: it may have landed before a lost
            // reply. Then every zone that answered before reads as the colour it had.
            _ = try? channel.write(.staticColor, payload: staticColourPayload(original))
            let back = effects.keys.map { led in
                (try? channel.read(Key(0x10, 0x83, 0x01, led))).flatMap { staticColour(fromEffect: Array($0)) }
            }
            allBack = back.allSatisfy { $0 == original } && allBack
            // A colour write can carry a brightness of its own.
            allBack = restoreBrightness(channel, lit) && allBack
        } else {
            data.redSkipped = true
        }
        data.restored = allBack
        // The outcome needs the person's answers; `answered(dimmed:turnedRed:_:)` sets it.
        record.outcome = data.anyShown ? .skipped : .failed
        if !data.anyShown { record.error = "No light took a change over Bluetooth." }
        record.data = data
        return record
    }

    private typealias Key = BLEProtocol.Key

    /// Each light back to its brightness, read again to confirm. A light already there isn't
    /// written.
    private static func restoreBrightness(_ channel: BluetoothWriteChannel, _ lit: [(String, UInt8, UInt8)]) -> Bool {
        var allBack = true
        for (_, led, raw) in lit {
            if (try? channel.read(.brightnessGet(led: led)).first) == raw { continue }
            _ = try? channel.write(.brightnessSet(led: led), payload: [raw])
            allBack = ((try? channel.read(.brightnessGet(led: led)).first) == raw) && allBack
        }
        return allBack
    }

    /// What `bluetoothChecks` came back with.
    enum ChecksResult: Equatable {
        case ran(dpi: DeviceReport.StepRecord<DeviceReport.DPIData>,
                 lighting: DeviceReport.StepRecord<DeviceReport.LightingData>)
        /// The mouse couldn't be reached over Razer's service, so nothing was asked or
        /// written. Says nothing about DPI or lighting: the person can try again.
        case unreached(String)
        /// The mouse went off Bluetooth partway. What ran says nothing about the mouse, and
        /// the restores may not have reached it.
        case dropped
    }

    /// What a run of the checks amounts to, from what `BluetoothProbe.check` returned.
    static func checksResult(_ result: (DeviceReport.StepRecord<DeviceReport.DPIData>,
                                        DeviceReport.StepRecord<DeviceReport.LightingData>)?,
                             error: String?, dropped: Bool) -> ChecksResult {
        guard let result else { return .unreached(error ?? "MacRazer couldn't reach the mouse over Bluetooth.") }
        if dropped { return .dropped }
        return .ran(dpi: result.0, lighting: result.1)
    }

    /// Both checks over one connection to the mouse macOS lists as `name`. Blocks for as long
    /// as they take: call it off the main thread.
    static func bluetoothChecks(name: String, stagesAnswered: Bool, seconds: Double = 3) -> ChecksResult {
        let (result, error, dropped) = BluetoothProbe.check(hidName: name) { channel in
            (bluetoothDPI(channel, stagesAnswered: stagesAnswered), bluetoothLighting(channel, seconds: seconds))
        }
        return checksResult(result, error: error, dropped: dropped)
    }
}
