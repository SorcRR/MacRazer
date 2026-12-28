// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// What the device test found, in the shape a maintainer needs to add or confirm a model:
/// every field of `RazerDeviceInfo` can be filled from it (see the plan in the PR). It is
/// what Copy, the GitHub issue and, later, Send all carry, so the person sending it can read
/// exactly what leaves their Mac.
///
/// Never in here: the serial number (the app keys a mouse by it, and it names one physical
/// unit), USB locations, or anything about the Mac beyond its OS version and the few apps
/// that can take over the mouse's buttons (`software`). Keys the person pressed are only here
/// when they turned on recording them, and then only as key codes (`ButtonsData.keys`). The
/// DPI button check keeps the mouse's own raw messages, but of a keyboard report only F13 to F20.
/// The side buttons check (`sideKeys`) names only keys the mouse itself sent, with their
/// timing. A press of such a key that didn't come from the mouse, the keyboard's most likely, is
/// a count and never says which key, and no other key on the keyboard is read at all.
struct DeviceReport: Codable, Equatable {
    static let currentSchema = 10

    var schemaVersion = DeviceReport.currentSchema
    var appVersion: String
    var macOSVersion: String
    var device: Device
    /// What MacRazer already knew about this model, if anything.
    var registry: Registry?
    var identify: StepRecord<IdentifyData>
    var battery: StepRecord<BatteryData>
    var dpi: StepRecord<DPIData>
    var polling: StepRecord<PollingData>
    var lighting: StepRecord<LightingData>
    var buttons: StepRecord<ButtonsData>
    /// What the mouse answers to commands the steps don't use, read once after Identify.
    /// Schema 2; nil in earlier reports and when Identify found no id to ask with.
    var capabilities: CapabilitiesData?
    /// What the mouse showed over Bluetooth, for a report made there
    /// (`DeviceTestSteps.bluetoothReport`). Schema 4. Its reads are in `capabilities`, with
    /// the Bluetooth key's class and command in place of the USB ones.
    var bluetooth: BluetoothData?
    /// What the DPI buttons send over Bluetooth, when the person ran that check. Schema 8.
    var dpiButton: DpiButtonData?
    /// What it would take to remap the side keypad, when the person ran that check
    /// (`DeviceTestSteps.writeSideKeypad`). Schema 9.
    var sideKeypad: SideKeypadData?
    /// Whether the side buttons, where they type keys, can be told from the keyboard, when the
    /// person ran that part of the side keypad step (DeviceTestSideKeys.swift). Schema 10.
    var sideKeys: SideKeysData?
    /// Set for a keyboard or mousepad's lighting test (`AccessoryTestModel`), which runs only
    /// Identify and Lighting. Schema 5. Nil for a mouse.
    var accessory: AccessoryData?
    /// Razer's software and other button-grabbing apps running when the button step or Review
    /// last looked (`RemapSoftware`). Schema 6. Empty lists mean it looked and found none; nil
    /// in earlier reports and an accessory's.
    var software: SoftwareData?
    var verdict: DeviceTestVerdict?
    var comment: String?
    /// How the person would like to be credited in the README, if at all.
    var credit: String?
    /// For a reply. Only ever sent to the maintainer; never put in a GitHub issue.
    var replyEmail: String?
    /// Steps whose per-command evidence was left out to keep the report under the size the
    /// Worker accepts (`DeviceReportOutput.fitted`). Their outcomes and data are all still here,
    /// and "lighting" may still hold its effect reads.
    var exchangesDropped: [String]?

    struct Device: Codable, Equatable {
        var vendorID: Int
        var productID: Int
        var name: String
        /// The person's answer: the cable and the dongle both enumerate as USB.
        var connection: Connection?
        var interfaces: [DeviceProbe.Interface]
        /// Index into `interfaces` of the one the app opened for control.
        var controlInterface: Int?
    }

    enum Connection: String, Codable { case cable, dongle, bluetooth }

    struct Registry: Codable, Equatable {
        var name: String
        var fullySupported: Bool
        var hasBattery: Bool
        var hasLighting: Bool
        var maxDPI: Int
        var transactionId: UInt8
        var matrixTransactionId: UInt8
        var brightnessLed: UInt8

        init(_ info: RazerDeviceInfo) {
            name = info.name
            // As this build shipped, not as the online support list narrowed it: the report
            // says what the app had, and the maintainer reads it against that version.
            fullySupported = info.fullySupported
            hasBattery = info.hasBattery
            hasLighting = info.hasLighting
            maxDPI = info.maxDPI
            transactionId = info.transactionId
            matrixTransactionId = info.matrixTransactionId
            brightnessLed = info.brightnessLed
        }
    }

    enum Outcome: String, Codable {
        /// Ran, and everything it checked held.
        case passed
        /// Ran, and something that should have worked didn't.
        case failed
        /// The mouse says it doesn't have this (refused, consistently). Not a failure for a
        /// model nobody knows yet: an unlit mouse refusing lighting is the answer.
        case notSupported
        /// The person skipped it, or it never ran.
        case skipped
    }

    struct StepRecord<Data: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        var outcome: Outcome = .skipped
        var data: Data?
        var error: String?
        var exchanges: [RecordingChannel.Exchange] = []
    }

    struct TransactionResult: Codable, Equatable {
        var id: UInt8
        var answered: Bool
        /// Heard, but said no (status 0x03 or 0x05).
        var refused: Bool = false
        /// The groups that answered, for lighting attempts.
        var groups: [String]?
        var error: String?
    }

    struct IdentifyData: Codable, Equatable {
        var firmware: String?
        /// Every id tried with a firmware read.
        var standardAttempts: [TransactionResult]
        /// Every id tried again with a DPI read, when none answered the firmware read: some
        /// models don't have that command, and refusing it says little about the id.
        var dpiAttempts: [TransactionResult]?
        var lightingAttempts: [TransactionResult]
        var standardId: UInt8?
        var lightingId: UInt8?
        /// When no id got an answer on the interface MacRazer picked: the firmware read tried
        /// on the mouse's other interfaces that can carry the control report. An answer here
        /// means the app picks the wrong interface for this mouse.
        var otherInterfaces: [InterfaceAttempt]?
    }

    struct InterfaceAttempt: Codable, Equatable {
        var usagePage: Int
        var usage: Int
        var attempts: [TransactionResult]
    }

    struct BatteryData: Codable, Equatable {
        var raw: UInt8?
        var percent: Int?
        var charging: Bool?
    }

    struct DPIData: Codable, Equatable {
        var original: Int?
        var test: Int?
        var readBack: Int?
        var restored: Bool = false
        var stages: [Int]?
        /// The stage table's own numbering, as the mouse answered: the first stage's number
        /// (0 or 1) and the active-stage byte. Mice differ, and a write numbered the other way
        /// selects the wrong stage.
        var firstStageNumber: Int?
        var activeStageByte: Int?
        /// Optional, run only when asked: what the mouse kept when asked for the protocol's
        /// ceiling. A mouse that clamps reads back its real maximum.
        var maxProbe: Int?
        /// The onboard slot the step wrote to, on a model in `RazerDevices.testsInActiveSlot`
        /// whose slot read answered. Nil everywhere else, including such a model whose slot
        /// read didn't answer: the step then wrote to slot 1, as the app does.
        var onboardSlot: Int?
    }

    struct PollingData: Codable, Equatable {
        var original: Int?
        var test: Int?
        var readBack: Int?
        var restored: Bool = false
    }

    struct LightingData: Codable, Equatable {
        /// Raw 0-255 brightness per group that answered, before the test touched it.
        var groups: [String: UInt8] = [:]
        /// The lights were taken to zero for a moment. Brightness reads back, so this part
        /// is restored exactly.
        var dimShown = false
        /// The mouse was set to static red, then back to the app's own lighting setting.
        /// Skipped where that setting isn't known (the CLI), since an effect can't be read
        /// back and the mouse would be left on a guess.
        var redShown = false
        /// The person's answers: true, false, or nil for not sure.
        var dimmed: Bool?
        var turnedRed: Bool?
        var restored: Bool = false
        /// The onboard slot the step wrote to, as for `DPIData.onboardSlot`.
        var onboardSlot: Int?
        /// True when some zone was left out of the red because its own effect couldn't be
        /// read back on an onboard slot other than 1. Nil otherwise. A `redShown` of false
        /// with this set means the red wasn't tried there, not that the mouse refused it.
        var redSkipped: Bool?

        /// Something was shown, so there are questions to ask. Red alone on a light without
        /// brightness (`colourOnly`).
        var anyShown: Bool { dimShown || redShown }
    }

    struct ButtonsData: Codable, Equatable {
        /// Each distinct input seen, as "page:usage" in hex, e.g. "09:04" for button 4 or
        /// "07:1e" for a key that types 1.
        var seen: [String] = []
        /// Schema 6. The keys macOS saw while the person had "record keyboard keys" on, each
        /// once, sorted. Nil when they never turned it on; empty when they did and nothing came.
        var keys: [KeyPress]?
        /// Schema 7. How many pressed buttons never showed up, by the person's own answer: 0
        /// when every one did. Nil when they didn't answer. A button that does a job inside
        /// the mouse (DPI, profile) sends the Mac nothing, so only the person can say it was
        /// pressed.
        var unheard: Int?
        /// Schema 7. What happened during the step, in order: each input the mouse sent, and
        /// each change of its DPI or active profile slot, which the step reads twice a second.
        /// The first entry is the state it started from. A DPI change with no input next to it
        /// points at a button that changes DPI inside the mouse. Nil on Bluetooth, where the
        /// step reads nothing, and when the mouse's inputs couldn't be heard, where every
        /// change would look silent. At most `maxButtonEvents`.
        var events: [ButtonEvent]?
    }

    static let maxButtonEvents = 128

    /// One moment in the button step: an input (`seen`'s form) or the mouse's DPI and active
    /// profile slot, each only when it changed. `ms` counts from the step opening.
    struct ButtonEvent: Codable, Equatable, Sendable {
        var ms: Int
        var input: String?
        var dpi: Int?
        var slot: Int?
    }

    /// One distinct key press: a macOS virtual key code (not a HID usage like `seen`'s) and
    /// the modifiers held with it. A modifier pressed alone is its own key code with itself
    /// as the modifier.
    struct KeyPress: Codable, Hashable, Comparable {
        var keyCode: Int
        /// Of "control", "option", "shift", "command", in that order.
        var modifiers: [String]
        /// The app that posted the key, for one that didn't come from hardware: a remapper
        /// turning a button into a shortcut. "unknown" when macOS doesn't say which.
        var postedBy: String?

        static func < (a: KeyPress, b: KeyPress) -> Bool {
            (a.keyCode, a.modifiers.joined(separator: "+"), a.postedBy ?? "")
                < (b.keyCode, b.modifiers.joined(separator: "+"), b.postedBy ?? "")
        }
    }

    struct SoftwareData: Codable, Equatable {
        /// Razer processes, by app or executable name (`RemapSoftware.razerName`).
        var razer: [String] = []
        /// Other apps whose event tap can drop an extra-button click
        /// (`ButtonRemapper.competingTapPIDs`).
        var mouseTaps: [String] = []
        /// How many of `mouseTaps` a public copy left out (`DeviceReportOutput.publicCopy`).
        /// Nil in the report Send emails, which names them all.
        var otherApps: Int?

        var isEmpty: Bool { razer.isEmpty && mouseTaps.isEmpty && (otherApps ?? 0) == 0 }
    }

    /// One answer per read in `DeviceTestSteps.capabilityReads`, in that order.
    struct CapabilitiesData: Codable, Equatable {
        var reads: [CapabilityRead] = []
        /// Every entry of the mouse's button function table that answered, read when one of
        /// the `buttonFunction` reads did (`DeviceTestSteps.readButtonTable`). Nil when the
        /// mouse has no table.
        var buttonTable: [ButtonEntry]?
    }

    /// One entry of a button function table: its id and the seven-byte block it holds (a
    /// function type, the data's length, then the data, e.g. 01 01 04 for mouse button 4).
    /// Over Bluetooth, whose layout isn't known yet, the reply's first
    /// `DeviceTestSteps.capabilityResponseBytes` bytes as they came.
    struct ButtonEntry: Codable, Equatable {
        var id: UInt8
        var block: [UInt8]
    }

    struct BluetoothData: Codable, Equatable {
        /// Every GATT service the mouse has, as UUID strings.
        var services: [String] = []
        /// Whether one of them is Razer's control service (`BLEProtocol.serviceUUID`).
        var razerService = false
        /// From the Device Information service's PnP ID.
        var pnpVendorID: Int?
        var pnpProductID: Int?
        var pnpVersion: Int?
        /// The standard Battery service's level, in percent.
        var batteryLevel: Int?
        /// Why part of it couldn't be read: Bluetooth off or not allowed, a slow setup.
        var error: String?
    }

    /// What MacRazer drives a keyboard or mousepad with (`RazerAccessoryInfo`), so the report
    /// says what the app had, the way `registry` does for a mouse.
    struct AccessoryData: Codable, Equatable {
        var kind: AccessoryKind
        /// Tried on real hardware before this report.
        var verified: Bool
        var transactionId: UInt8
        var effectLed: UInt8
        var brightnessLed: UInt8

        init(_ info: RazerAccessoryInfo) {
            kind = info.kind
            verified = info.verified
            transactionId = info.transactionId
            effectLed = info.effectLed
            brightnessLed = info.brightnessLed
        }
    }

    struct CapabilityRead: Codable, Equatable {
        /// Which read, e.g. "pollingRate2" or "zoneEffect" (with `led`).
        var name: String
        var commandClass: UInt8
        var commandId: UInt8
        /// The LED id, for the lighting reads that take one.
        var led: UInt8?
        var answer: CapabilityAnswer
        /// The first `DeviceTestSteps.capabilityResponseBytes` argument bytes of an answer, or
        /// the whole DPI stage table over Bluetooth (`DeviceTestSteps.stageTableBytes`).
        var response: [UInt8]?
    }

    enum CapabilityAnswer: String, Codable {
        /// The mouse has it: status 0x02.
        case answered
        /// Status 0x03. Often a wrong argument (an LED the mouse doesn't have) rather than
        /// a missing command.
        case failed
        /// Status 0x05: the mouse doesn't have the command.
        case notSupported
        /// A timeout or a reply that made no sense.
        case noAnswer
    }
}

extension DeviceReport {
    /// The verdict for the steps as they stand. Buttons are left out: there is nothing a mouse
    /// can get wrong by having a particular set of them.
    /// A keyboard or mousepad is tested on Identify and Lighting alone: it has none of the rest.
    func currentVerdict() -> DeviceTestVerdict {
        if let accessory {
            return DeviceTestVerdict.make(knownFullySupported: accessory.verified, steps: [
                ("Identify", identify.outcome), ("Lighting", lighting.outcome),
            ])
        }
        return DeviceTestVerdict.make(knownFullySupported: registry?.fullySupported ?? false, steps: [
            ("Identify", identify.outcome), ("Battery", battery.outcome), ("DPI", dpi.outcome),
            ("Polling rate", polling.outcome), ("Lighting", lighting.outcome),
        ])
    }
}

// MARK: - Verdict

/// What the test concludes, from the step outcomes and what the registry expected.
///
/// "Passed" is strict on purpose: a confirmation goes into the README's supported-mice table,
/// so it has to mean every check held, nothing was skipped, and on a known model the ids on
/// record were the ones that answered.
struct DeviceTestVerdict: Codable, Equatable {
    enum Kind: String, Codable {
        case confirmed
        case possibleRegression
        case newAllPassed
        case newPartlyPassed
        case partlyTested
    }

    let kind: Kind
    let passed: [String]
    let failed: [String]
    let notSupported: [String]
    let skipped: [String]

    /// The steps that decide the verdict. Buttons are information only: there is nothing a
    /// mouse can get wrong by having a particular set of them.
    static func make(knownFullySupported: Bool, steps: [(name: String, outcome: DeviceReport.Outcome)]) -> DeviceTestVerdict {
        func names(_ o: DeviceReport.Outcome) -> [String] { steps.filter { $0.outcome == o }.map(\.name) }
        let passed = names(.passed), failed = names(.failed)
        let notSupported = names(.notSupported), skipped = names(.skipped)
        let kind: Kind
        if !failed.isEmpty {
            kind = knownFullySupported ? .possibleRegression : .newPartlyPassed
        } else if !skipped.isEmpty {
            kind = .partlyTested
        } else {
            kind = knownFullySupported ? .confirmed : .newAllPassed
        }
        return DeviceTestVerdict(kind: kind, passed: passed, failed: failed,
                                 notSupported: notSupported, skipped: skipped)
    }

    /// "A", "A and B", "A, B and C", for a sentence.
    static func names(_ items: [String]) -> String {
        items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    /// What the window says once Send worked. A known model that passed everything is told
    /// it is already supported: the report is what lets the supported list say so.
    func thankYou(firmware: String?) -> String {
        let names = Self.names
        switch kind {
        case .confirmed:
            return "Your mouse is already fully supported, and your report confirms it"
                + (firmware.map { " on firmware \($0)" } ?? "") + ". It helps keep the supported list accurate."
        case .possibleRegression:
            return "Your mouse should be fully supported, but \(names(failed)) didn't work. Your report shows us what to fix."
        case .newAllPassed:
            return "Everything worked. Once we've looked at your report, your mouse moves to the supported list."
        case .newPartlyPassed:
            return "\(names(failed)) didn't work, so your report shows us exactly what to fix for your mouse."
        case .partlyTested:
            return "Some steps were skipped, so this is a partial report. It still helps."
        }
    }

    /// `thankYou` for a run limited to what was still missing. `leftOut` are the steps it
    /// passed over as already verified, which don't make the report partial.
    static func focusedThankYou(_ verdict: DeviceTestVerdict, leftOut: [String]) -> String {
        if !verdict.failed.isEmpty {
            return "\(names(verdict.failed)) still didn't work, so your report shows us exactly what to fix."
        }
        if verdict.skipped.contains(where: { !leftOut.contains($0) }) {
            return "Some steps were skipped, so this is a partial report. It still helps."
        }
        return "Everything that was still missing worked. Once we've looked at your report, your mouse moves to the supported list."
    }

    /// The email subject's prefix, so the maintainer's inbox sorts itself.
    var subjectPrefix: String { subjectPrefix(noun: "mouse") }

    /// `subjectPrefix` for a device that isn't a mouse: "New keyboard: all passed".
    func subjectPrefix(noun: String) -> String {
        let ran = passed.count + failed.count
        switch kind {
        case .confirmed: return "Confirmation"
        case .possibleRegression: return "Possible regression"
        case .newAllPassed: return "New \(noun): all passed"
        case .newPartlyPassed: return "New \(noun): \(passed.count) of \(ran) passed"
        case .partlyTested: return "Partly tested"
        }
    }
}

// MARK: - Steps

/// The test steps, as plain functions over a channel so they can be driven by a fake mouse.
/// Each runs in one go on the device queue: whatever it changes, it puts back before it
/// returns, on every path, so nothing else the app does can see a test value as the user's.
enum DeviceTestSteps {
    /// Runs a step over the ids Identify found, keeping the evidence of every command it sent.
    /// Identify is the exception: it chooses ids itself, and records its own exchanges.
    /// With `activeSlot`, the step's lighting and DPI commands go to the mouse's active
    /// onboard slot (`ActiveSlotChannel`). The slot read is recorded with the rest.
    static func recorded<T>(_ device: TransactionChannel, standard: UInt8, matrix: UInt8,
                            overrides: [UInt16: UInt8] = [:], activeSlot: Bool = false,
                            _ step: (DeviceProbeChannel) -> DeviceReport.StepRecord<T>) -> DeviceReport.StepRecord<T> {
        let recording = RecordingChannel(base: device)
        let fixed = FixedTransactionChannel(base: recording, standard: standard, matrix: matrix,
                                            overrides: overrides)
        var record = step(activeSlot ? ActiveSlotChannel.wrapping(fixed) : fixed)
        record.exchanges = recording.exchanges
        return record
    }

    /// The mouse's DPI and active profile slot, for the button step's watch (`ButtonEvent`).
    /// One attempt each: it runs twice a second, and a miss is only a gap. Nil for a read the
    /// mouse refuses or doesn't answer. With `activeSlot` (`RazerDevices.testsInActiveSlot`),
    /// the DPI is read from the slot just read, as the DPI step reads it, so a DPI button
    /// pressed on slot 2 shows as a change.
    static func mouseState(_ channel: DeviceProbeChannel, activeSlot: Bool = false,
                           oneByteDPI: Bool = false) -> (dpi: Int?, slot: Int?) {
        let slotReply = try? channel.send(activeSlotRead)
        let slot = slotReply.map { Int($0.arguments[0]) }
        var dpiChannel = channel
        if activeSlot {
            // No slot answer this round: slot 1's DPI would read as a change on a mouse in
            // another slot, so the DPI is a gap too.
            guard let slotReply else { return (nil, nil) }
            if let active = ActiveSlotChannel.slot(from: slotReply) {
                dpiChannel = ActiveSlotChannel(base: channel, slot: active)
            }
        }
        let read = RazerCommands.dpiRead(oneByte: oneByteDPI)
        let dpi = (try? dpiChannel.send(read.report)).map { Int(read.parse($0).x) }
        return (dpi, slot)
    }

    /// The active profile slot (05/84), as `capabilityReads` sends it.
    static let activeSlotRead = RazerReport(commandClass: 0x05, commandId: 0x84, dataSize: 0x0A)

    /// `identify` on a real mouse, which can also try its other interfaces
    /// (`tryInterfaces`) when no id answers on the one MacRazer picked.
    static func identifyMouse(_ device: HIDDevice, registry: RazerDeviceInfo?)
        -> (record: DeviceReport.StepRecord<DeviceReport.IdentifyData>, sweep: [DeviceProbe.LEDAnswer]?) {
        identify(device, registry: registry, others: {
            device.withOtherControlInterfaces { tryInterfaces($0, preferred: registry?.transactionId) }
        })
    }

    /// Tries every transaction id, then reads the firmware with the one chosen. `others` is
    /// asked only when no id got any reply, answer or refusal.
    static func identify(_ device: TransactionChannel, registry: RazerDeviceInfo?,
                         others: () -> [DeviceReport.InterfaceAttempt] = { [] })
        -> (record: DeviceReport.StepRecord<DeviceReport.IdentifyData>, sweep: [DeviceProbe.LEDAnswer]?) {
        let found = identify(device, preferredStandard: registry?.transactionId,
                             preferredMatrix: registry?.matrixTransactionId,
                             oneByteDPI: registry?.usesOneByteDPI ?? false, others: others)
        var record = found.record
        if let registry { askSplitRead(device, registry: registry, &record) }
        // On a known model, the ids on record must be ones the mouse answers to: that is the
        // regression a confirmation exists to catch, and lighting's id counts only where the
        // model has lighting at all.
        if let registry, let data = record.data {
            let standard = data.standardAttempts + (data.dpiAttempts ?? [])
            if !standard.contains(where: { $0.id == registry.transactionId && $0.answered }) { record.outcome = .failed }
            // Not on a light that takes effects but has no brightness (the Pro Click V2
            // Vertical Edition): it answers no brightness read, and that says nothing about
            // the id.
            // Nor on a dock whose mouse answers no lighting read at all: its lighting is that
            // mouse's, and one without lights is the right answer (a Basilisk V4 HyperSpeed
            // on the Mouse Dock Pro). It must have heard and refused: a mouse asleep on the
            // dock times out on every id and still fails, and so does one that refuses some
            // other id while its own stays silent. An answer on another id fails too.
            let dockedMouseUnlit = RazerDevices.lightingFollowsDockedMouse.contains(registry.pid)
                && !data.lightingAttempts.contains(where: \.answered)
                && data.lightingAttempts.contains(where: { $0.id == registry.matrixTransactionId && $0.refused })
            if registry.hasLighting, registry.hasBrightness, !dockedMouseUnlit,
               !data.lightingAttempts.contains(where: { $0.id == registry.matrixTransactionId && $0.answered }) {
                record.outcome = .failed
            }
        }
        return (record, found.sweep)
    }

    /// A model that writes brightness on one LED and answers its read only on another
    /// (`RazerDevices.brightnessSplitRead`) refuses every read the sweep makes, so its id looks
    /// unanswered. Asks the read LED with the model's lighting id, and counts an answer as
    /// that id answering, under the write LED's name. The sweep itself stays as it was: the
    /// lighting step asks the read LED again on its own (`lighting(splitRead:)`).
    private static func askSplitRead(_ device: TransactionChannel, registry: RazerDeviceInfo,
                                     _ record: inout DeviceReport.StepRecord<DeviceReport.IdentifyData>) {
        guard registry.hasLighting, registry.hasBrightness, var data = record.data,
              let split = RazerDevices.brightnessSplitRead(pid: registry.pid),
              let index = data.lightingAttempts.firstIndex(where: { $0.id == registry.matrixTransactionId }),
              !data.lightingAttempts[index].answered else { return }
        let recording = RecordingChannel(base: device)
        let answer = try? recording.sendWithRetry(RazerCommands.getBrightness(led: split.readLed),
                                                  attempts: DeviceProbe.attempts,
                                                  transactionId: registry.matrixTransactionId)
        record.exchanges += recording.exchanges
        guard let answer, answer.arguments[1] == split.readLed else { return }
        data.lightingAttempts[index].answered = true
        data.lightingAttempts[index].refused = false
        data.lightingAttempts[index].groups = (data.lightingAttempts[index].groups ?? [])
            + [DeviceProbe.groupName(led: split.led)]
        data.lightingId = registry.matrixTransactionId
        record.data = data
    }

    /// `identify` on a keyboard or mousepad. It fails when the id MacRazer stamps on its
    /// lighting commands gets no brightness answer: that id is what the card uses.
    static func identifyAccessory(_ device: TransactionChannel, info: RazerAccessoryInfo)
        -> (record: DeviceReport.StepRecord<DeviceReport.IdentifyData>, sweep: [DeviceProbe.LEDAnswer]?) {
        let found = identify(device, preferredStandard: info.transactionId,
                             preferredMatrix: info.transactionId, others: { [] })
        var record = found.record
        if record.data?.lightingAttempts.contains(where: { $0.id == info.transactionId && $0.answered }) != true {
            record.outcome = .failed
        }
        return (record, found.sweep)
    }

    /// Tries every transaction id, preferred ones first, then reads the firmware with the one
    /// chosen. Passed when some read got a real answer.
    private static func identify(_ device: TransactionChannel, preferredStandard: UInt8?, preferredMatrix: UInt8?,
                                 oneByteDPI: Bool = false,
                                 others: () -> [DeviceReport.InterfaceAttempt])
        -> (record: DeviceReport.StepRecord<DeviceReport.IdentifyData>, sweep: [DeviceProbe.LEDAnswer]?) {
        let recording = RecordingChannel(base: device)
        let firmware = DeviceProbe.discoverTransactionIds(recording, read: RazerCommands.getFirmwareVersion(),
                                                          preferred: preferredStandard)
        let dpi = firmware.contains(where: \.answered) ? nil
            : DeviceProbe.discoverTransactionIds(recording, read: RazerCommands.dpiRead(oneByte: oneByteDPI).report,
                                                 preferred: preferredStandard)
        let standard = firmware + (dpi ?? [])
        // An answer to either read beats a refusal of either, and the firmware read's come first.
        let standardId = DeviceProbe.chosenId(standard)
        let lighting = DeviceProbe.discoverMatrixTransactionIds(recording, standard: standardId ?? 0x1F,
                                                                preferred: preferredMatrix)
        let lightingId = DeviceProbe.chosenId(lighting)

        var data = DeviceReport.IdentifyData(
            standardAttempts: results(firmware), dpiAttempts: dpi.map(results),
            lightingAttempts: lighting.map {
                .init(id: $0.id, answered: $0.answered, refused: $0.refused, groups: $0.answeredGroups, error: nil)
            },
            standardId: standardId, lightingId: lightingId)
        // The chosen id's own firmware answer, so the version costs no extra read.
        if let answer = firmware.first(where: { $0.id == standardId && $0.answered }), case .success(let r) = answer.result {
            data.firmware = RazerCommands.parseFirmwareVersion(r)
        }
        if standardId == nil {
            let tried = others()
            if !tried.isEmpty { data.otherInterfaces = tried }
        }

        let outcome: DeviceReport.Outcome = standard.contains(where: \.answered) ? .passed : .failed
        let sweep = lighting.first(where: { $0.id == lightingId })?.sweep
        return (.init(outcome: outcome, data: data, exchanges: recording.exchanges), sweep)
    }

    /// The firmware read with every id, on each of `interfaces`: other interfaces of the
    /// mouse, for when the one MacRazer picked didn't answer. One attempt per id: it only has
    /// to show whether an interface answers at all, and the mouse already timed out on every
    /// id once, so retries would add seconds per interface for nothing.
    static func tryInterfaces(_ interfaces: [(usagePage: Int, usage: Int, channel: TransactionChannel)],
                              preferred: UInt8?) -> [DeviceReport.InterfaceAttempt] {
        interfaces.map { usagePage, usage, channel in
            .init(usagePage: usagePage, usage: usage,
                  attempts: results(DeviceProbe.discoverTransactionIds(channel, read: RazerCommands.getFirmwareVersion(),
                                                                       preferred: preferred, attempts: 1)))
        }
    }

    private static func results(_ attempts: [DeviceProbe.TransactionAttempt]) -> [DeviceReport.TransactionResult] {
        attempts.map {
            .init(id: $0.id, answered: $0.answered, refused: $0.refused, groups: nil,
                  error: { if case .failure(let e) = $0.result { return String(describing: e) }; return nil }($0))
        }
    }

    /// The ids the other steps use: what Identify found, else the registry's, else 0x1F.
    static func chosenIds(_ identify: DeviceReport.StepRecord<DeviceReport.IdentifyData>, registry: RazerDeviceInfo?)
        -> (standard: UInt8, matrix: UInt8) {
        let standard = identify.data?.standardId ?? registry?.transactionId ?? 0x1F
        return (standard, identify.data?.lightingId ?? standard)
    }

    /// Read-only commands asked once, to see what else the mouse can do. Each is a get (id
    /// 0x80 or above): nothing here changes a setting. Sources: OpenRazer for polling_rate2,
    /// idle time, the low-battery threshold, Smart-Reel and scroll acceleration; the
    /// Basilisk V4 Pro's own replies (#55) for the wheel mode and levels, the onboard profile
    /// slots, the button function table and the per-zone effect read, which finds lighting
    /// zones the brightness sweep doesn't try (the V4 Pro's underglow is 0x0A).
    static let capabilityReads: [(name: String, report: RazerReport)] = {
        func read(_ commandClass: UInt8, _ id: UInt8, _ size: UInt8, _ args: [UInt8] = []) -> RazerReport {
            var r = RazerReport(commandClass: commandClass, commandId: id, dataSize: size)
            for (i, byte) in args.enumerated() { r.arguments[i] = byte }
            return r
        }
        var reads: [(String, RazerReport)] = [
            ("pollingRate2", read(0x00, 0xC0, 0x01)),
            ("idleTime", read(0x07, 0x83, 0x02)),
            ("lowBatteryThreshold", read(0x07, 0x81, 0x01)),
            ("smartReel", read(0x02, 0x97, 0x02, [Razer.varstore])),
            ("scrollAcceleration", read(0x02, 0x96, 0x02, [Razer.varstore])),
            ("scrollAccelerationLevel", read(0x02, 0xA2, 0x02, [Razer.varstore])),
            ("smartReelSensitivity", read(0x02, 0xA3, 0x02, [Razer.varstore])),
            ("wheelMode", read(0x02, 0xB0, 0x02, [Razer.varstore])),
            ("profileSlots", read(0x05, 0x81, 0x0A)),
            ("activeProfileSlot", activeSlotRead),
            ("buttonFunction", buttonFunctionRead(0x04)),
            ("buttonFunction", buttonFunctionRead(0x05)),
        ]
        // Every LED id OpenRazer names, and a few past them.
        for led in UInt8(0x00)...0x11 {
            reads.append(("zoneEffect", read(0x0F, 0x82, 0x0C, [Razer.varstore, led])))
        }
        return reads
    }()

    /// How many argument bytes each answer keeps: enough for a zone's whole effect body
    /// (args 2-11, its colours included), more than the steps' 8.
    static let capabilityResponseBytes = 12
    /// How many bytes the DPI stage table keeps over Bluetooth: all of it. Two, then seven a
    /// stage, and a few more to show a table that holds more than its stages. Some mice keep
    /// bytes after each stage nobody understands yet (`BLEProtocol.DPIStageTable`), and leave
    /// the last one off, so every stage and the length count. The Worker refuses a longer
    /// answer than its `MAX_CAPABILITY_RESPONSE`: raise and deploy that first.
    static let stageTableBytes = 2 + RazerCommands.maxDPIStages * 7 + 3

    /// `readCapabilities` with the ids Identify chose, or nil when no id answered: every read
    /// would only time out. Shared by the app and the CLI so their reports can't differ.
    static func capabilities(_ device: TransactionChannel,
                             identify: DeviceReport.StepRecord<DeviceReport.IdentifyData>,
                             registry: RazerDeviceInfo?) -> DeviceReport.CapabilitiesData? {
        guard identify.data?.standardId != nil else { return nil }
        let ids = chosenIds(identify, registry: registry)
        let channel = FixedTransactionChannel(base: device, standard: ids.standard, matrix: ids.matrix,
                                              overrides: registry?.transactionOverrides ?? [:])
        var data = readCapabilities(channel)
        // Before the table sweep: it sends the same command, so a late reply from its last
        // id could pass for a keypad answer. The read before this one is a different command.
        if registry?.sideKeysTypeNumbers == true {
            data.reads += readSideKeypad(channel, activeSlot: activeSlot(in: data.reads))
        }
        let probes = data.reads.filter { $0.name == "buttonFunction" && $0.answer == .answered }
        if !probes.isEmpty {
            data.buttonTable = readButtonTable(channel, answered: probes.compactMap(\.response))
        }
        return data
    }

    /// The Naga Trinity's 7 button ring (ids 80-86, 0x50-0x56) and five ids past it, where a
    /// 12 button plate's entries would likely be. One report read the ring as keys 1-7, but
    /// `readButtonTable` sends VARSTORE (slot 1) and that owner was on slot 2. These reads ask
    /// the other slots, so a report can show whether 02/8C's first argument picks the slot,
    /// before anything writes to the table.
    static let sideKeypadIds = UInt8(0x50)...0x5B

    /// Slot 0, which over Bluetooth on the Basilisk V4 Pro means the slot in use, then the
    /// active slot, or slot 1 when the mouse didn't say. Slot 1 is asked here too, though the
    /// table sweep reads it: the sweep may not run, may stop before 0x50, and drops empty
    /// entries.
    static func sideKeypadSlots(activeSlot: UInt8?) -> [UInt8] {
        [0x00, activeSlot ?? 0x01]
    }

    /// The slot the `activeProfileSlot` read answered with, when it's one a mouse can have.
    static func activeSlot(in reads: [DeviceReport.CapabilityRead]) -> UInt8? {
        guard let read = reads.first(where: { $0.name == "activeProfileSlot" }), read.answer == .answered,
              let slot = read.response?.first, ActiveSlotChannel.slots.contains(slot) else { return nil }
        return slot
    }

    /// `buttonFunctionRead` on each of `sideKeypadSlots`, for each of `sideKeypadIds`. Reads
    /// only. Each is named for the slot it asked ("buttonFunctionSlot2"), since the answer's
    /// first byte may echo another one. Every read is the same command, so a reply that
    /// doesn't echo the id asked is a leftover from the last one and counts as no answer, as
    /// in `readButtonTable`. A slot stops after three of those or timeouts in a row.
    static func readSideKeypad(_ channel: DeviceProbeChannel, activeSlot: UInt8?) -> [DeviceReport.CapabilityRead] {
        var reads: [DeviceReport.CapabilityRead] = []
        for slot in sideKeypadSlots(activeSlot: activeSlot) {
            var silent = 0
            for id in sideKeypadIds {
                var report = buttonFunctionRead(id)
                report.arguments[0] = slot
                var read = capabilityRead("buttonFunctionSlot\(slot)", report, channel)
                if read.answer == .answered, read.response.map({ $0.count < 2 || $0[1] != id }) ?? true {
                    read.answer = .noAnswer
                    read.response = nil
                }
                silent = read.answer == .noAnswer ? silent + 1 : 0
                reads.append(read)
                if silent == 3 { break }
            }
        }
        return reads
    }

    /// A button function table entry on the base layer: args [VARSTORE, id, layer 0], and
    /// the answer's args 3-9 hold the entry's block. Read from the Basilisk V4 Pro (#55).
    static func buttonFunctionRead(_ id: UInt8) -> RazerReport {
        RazerCommands.getButtonFunction(id: id)
    }

    /// The entry ids `readButtonTable` asks for. The Basilisk V4 Pro's table (#55) runs from
    /// 0x02 to 0x80 with gaps, so this goes some way past it for mice with more buttons.
    static let buttonTableIds = UInt8(0x01)...0x9F

    /// Reads each of `buttonTableIds` on the base layer and keeps the entries that answer:
    /// with the buttons the person pressed, enough to work out a new mouse's table. A read
    /// only, like the rest. `answered` holds replies already read (the `buttonFunction`
    /// probes), whose ids aren't asked again. Stops after a few timeouts in a row, as a mouse
    /// that stopped answering would otherwise cost a third of a second per id.
    static func readButtonTable(_ channel: DeviceProbeChannel, answered: [[UInt8]] = []) -> [DeviceReport.ButtonEntry] {
        // Every read here is the same command, so a reply left over from the last id would
        // pass `send`'s check. The id it echoes is what tells them apart. An all-zero block
        // isn't a function (even Disabled is 00 01 00): no entry.
        func entry(_ id: UInt8, _ arguments: [UInt8]) -> DeviceReport.ButtonEntry? {
            guard arguments.count >= 10, arguments[1] == id else { return nil }
            let block = Array(arguments[3..<10])
            return block.contains(where: { $0 != 0 }) ? .init(id: id, block: block) : nil
        }
        let known = Dictionary(answered.filter { $0.count >= 2 }.map { ($0[1], $0) }, uniquingKeysWith: { a, _ in a })
        var entries: [DeviceReport.ButtonEntry] = []
        var timeouts = 0
        for id in buttonTableIds {
            if let arguments = known[id] {
                if let found = entry(id, arguments) { entries.append(found) }
                continue
            }
            do {
                let answer = try channel.sendWithRetry(buttonFunctionRead(id), attempts: 1)
                timeouts = 0
                if let found = entry(id, Array(answer.arguments)) { entries.append(found) }
            } catch HIDDevice.HIDError.commandFailed, HIDDevice.HIDError.notSupported {
                timeouts = 0
            } catch {
                timeouts += 1
                if timeouts == 4 { break }
            }
        }
        return entries
    }

    /// Asks each of `capabilityReads` once and keeps the answer. No retry: a refusal or a
    /// timeout says the same the second time, and `noAnswer` already marks a read that
    /// didn't come back. The answers are the evidence, so no exchanges are kept: they would
    /// only repeat them.
    static func readCapabilities(_ channel: DeviceProbeChannel) -> DeviceReport.CapabilitiesData {
        DeviceReport.CapabilitiesData(reads: capabilityReads.map { name, report in capabilityRead(name, report, channel) })
    }

    /// One read, asked once, with its answer sorted by what came back.
    static func capabilityRead(_ name: String, _ report: RazerReport, _ channel: DeviceProbeChannel) -> DeviceReport.CapabilityRead {
        var read = DeviceReport.CapabilityRead(
            name: name, commandClass: report.commandClass, commandId: report.commandId,
            led: report.commandClass == 0x0F ? report.arguments[1] : nil, answer: .noAnswer)
        do {
            let answer = try channel.sendWithRetry(report, attempts: 1)
            read.answer = .answered
            read.response = Array(answer.arguments.prefix(capabilityResponseBytes))
        } catch HIDDevice.HIDError.commandFailed {
            read.answer = .failed
        } catch HIDDevice.HIDError.notSupported {
            read.answer = .notSupported
        } catch {
            read.answer = .noAnswer
        }
        return read
    }

    // MARK: Bluetooth

    /// Read-only keys over Razer's Bluetooth service, from the Basilisk V3 X HyperSpeed (#32)
    /// and the Basilisk V4 Pro (#55). The third key byte of a settings read is the profile
    /// slot, 0x01 here. Built here rather than in `BLEProtocol.Key`, where #55 adds its own.
    static let bluetoothReads: [(name: String, key: BLEProtocol.Key)] = {
        typealias Key = BLEProtocol.Key
        var reads: [(String, Key)] = [
            ("battery", .battery),
            ("sleepTimeout", .powerTimeoutGet),
            ("lowBatteryThreshold", Key(0x05, 0x82, 0x00, 0x00)),
            ("profileSlots", Key(0x03, 0x80, 0x00, 0x00)),
            ("activeProfileSlot", Key(0x03, 0x82, 0x00, 0x00)),
            ("dpiStages", .dpiStagesGet),
            ("buttonFunction", bluetoothButtonRead(0x04)),
            ("buttonFunction", bluetoothButtonRead(0x60)),
        ]
        // The LED ids the USB side knows of: ZERO, SCROLL, LOGO, BACKLIGHT and underglow.
        for led: UInt8 in [0x00, 0x01, 0x04, 0x05, 0x0A] {
            reads.append(("brightness", Key(0x10, 0x85, 0x01, led)))
            reads.append(("zoneEffect", Key(0x10, 0x83, 0x01, led)))
        }
        return reads
    }()

    /// An entry of the function table over Bluetooth (the DPI Cycle entry is 0x60).
    static func bluetoothButtonRead(_ id: UInt8) -> BLEProtocol.Key { BLEProtocol.Key(0x08, 0x84, 0x00, id) }

    /// `bluetoothReads`, each asked once, and the button table when one of its probes answered.
    /// Stops asking after a few timeouts in a row: each costs a second and a half over
    /// Bluetooth, and a mouse that stopped answering won't start again.
    static func bluetoothCapabilities(_ channel: BluetoothReadChannel) -> DeviceReport.CapabilitiesData {
        var timeouts = 0
        let reads = bluetoothReads.map { name, key -> DeviceReport.CapabilityRead in
            let b = key.bytes
            var read = DeviceReport.CapabilityRead(name: name, commandClass: b[0], commandId: b[1],
                                                   led: b[0] == 0x10 ? b[3] : nil, answer: .noAnswer)
            guard timeouts < 3 else { return read }
            (read.answer, read.response) = bluetoothAnswer(
                channel, key, keeping: key == .dpiStagesGet ? stageTableBytes : capabilityResponseBytes,
                timeouts: &timeouts)
            return read
        }
        var data = DeviceReport.CapabilitiesData(reads: reads)
        // The probes' own answers, by entry id, so the sweep doesn't ask for them again. Not a
        // timeout: that one gets its second try in the sweep.
        var probed: [UInt8: (DeviceReport.CapabilityAnswer, [UInt8]?)] = [:]
        for (read, request) in zip(reads, bluetoothReads) where read.name == "buttonFunction" && read.answer != .noAnswer {
            probed[request.key.bytes[3]] = (read.answer, read.response)
        }
        if timeouts < 3, reads.contains(where: { $0.name == "buttonFunction" && $0.answer == .answered }) {
            data.buttonTable = buttonTableIds.compactMap { id in
                let (answer, response): (DeviceReport.CapabilityAnswer, [UInt8]?)
                if let known = probed[id] {
                    (answer, response) = known
                } else {
                    guard timeouts < 3 else { return nil }
                    (answer, response) = bluetoothAnswer(channel, bluetoothButtonRead(id), timeouts: &timeouts)
                }
                // Replies are matched to their request by frame id, so no stale one gets here.
                guard answer == .answered, let response, response.contains(where: { $0 != 0 }) else { return nil }
                return .init(id: id, block: response)
            }
        }
        return data
    }

    private static func bluetoothAnswer(_ channel: BluetoothReadChannel, _ key: BLEProtocol.Key,
                                        keeping bytes: Int = capabilityResponseBytes, timeouts: inout Int)
        -> (DeviceReport.CapabilityAnswer, [UInt8]?) {
        do {
            let payload = try channel.read(key)
            timeouts = 0
            return (.answered, Array(payload.prefix(bytes)))
        } catch HIDDevice.HIDError.commandFailed {
            timeouts = 0
            return (.failed, nil)
        } catch HIDDevice.HIDError.notSupported {
            timeouts = 0
            return (.notSupported, nil)
        } catch {
            timeouts += 1
            return (.noAnswer, nil)
        }
    }

    /// The whole Bluetooth test for the mouse macOS lists as `name`. Blocks for as long as the
    /// reads take: call it off the main thread. Shared by the app and the CLI.
    static func bluetoothTest(name: String) -> DeviceReport {
        let hid = HIDDevice.bluetoothHID(name: name)
        let (probe, capabilities) = BluetoothProbe.describe(hidName: name, bluetoothCapabilities)
        return bluetoothReport(name: name, hid: hid, probe: probe, capabilities: capabilities)
    }

    /// The report for a mouse on Bluetooth, from what `BluetoothProbe` found and the reads
    /// it ran. Identify passes when Razer's service answered a read; with no such service it's
    /// not on this mouse (#35's Pro Click V2 Vertical Edition has none). With no services seen
    /// at all the probe never got that far (Bluetooth off or not allowed, a slow setup), which
    /// says nothing about the mouse, so it fails rather than counting as not there. Battery
    /// comes from Razer's battery read, on the USB scale, else the standard service. The other
    /// steps need the USB protocol and stay skipped. The ids are IOHID's, else the PnP ID's:
    /// the Worker takes only Razer's vendor ids, so a report must not go out with none.
    static func bluetoothReport(name: String, hid: HIDDevice.BluetoothHID, probe: DeviceReport.BluetoothData,
                                capabilities: DeviceReport.CapabilitiesData?) -> DeviceReport {
        var identify = DeviceReport.StepRecord<DeviceReport.IdentifyData>()
        if probe.services.isEmpty && !probe.razerService {
            identify.outcome = .failed
            identify.error = probe.error ?? "MacRazer couldn't read the mouse's Bluetooth services."
        } else if !probe.razerService {
            identify.outcome = .notSupported
            identify.error = probe.error ?? "No Razer control service over Bluetooth."
        } else {
            identify.outcome = capabilities?.reads.contains { $0.answer == .answered } == true ? .passed : .failed
            identify.error = probe.error
        }
        var battery = DeviceReport.StepRecord<DeviceReport.BatteryData>()
        let raw = capabilities?.reads.first { $0.name == "battery" && $0.answer == .answered }?.response?.first
        if let raw, raw != 0 {
            battery = .init(outcome: .passed, data: .init(raw: raw, percent: RazerCommands.batteryPercent(fromRaw: raw)))
        } else if let level = probe.batteryLevel {
            battery = .init(outcome: .passed, data: .init(percent: level))
        }
        let vendorID = hid.vendorID ?? probe.pnpVendorID ?? BLEProtocol.vendorId
        let productID = hid.productID ?? probe.pnpProductID ?? 0
        var report = DeviceReport(
            appVersion: AppInfo.displayVersion, macOSVersion: DeviceReport.currentMacOSVersion,
            device: .init(vendorID: vendorID, productID: productID, name: name,
                          connection: .bluetooth, interfaces: hid.interfaces, controlInterface: nil),
            registry: RazerDevices.info(pid: productID).map(DeviceReport.Registry.init),
            identify: identify, battery: battery, dpi: .init(), polling: .init(), lighting: .init(), buttons: .init(),
            capabilities: capabilities, bluetooth: probe)
        report.verdict = report.currentVerdict()
        return report
    }

    static func battery(_ channel: DeviceProbeChannel, expectsBattery: Bool?)
        -> DeviceReport.StepRecord<DeviceReport.BatteryData> {
        var record = DeviceReport.StepRecord<DeviceReport.BatteryData>()
        var data = DeviceReport.BatteryData()
        do {
            let level = try DeviceProbe.battery(channel)
            data.raw = level.value
            data.percent = RazerCommands.batteryPercent(fromRaw: level.value)
            data.charging = try? DeviceProbe.charging(channel).value
            // Raw 0 is the protocol's "not ready" (just woken, or refusing around sleep), not
            // an empty battery, so it doesn't pass. A wired-only mouse the registry knows
            // answers zeros too (the Naga Chroma does), and that is no battery, not a fault.
            if level.value != 0 {
                record.outcome = .passed
            } else {
                record.outcome = expectsBattery == false && data.charging != true ? .notSupported : .failed
            }
        } catch {
            record.error = String(describing: error)
            record.outcome = DeviceProbe.isRefusal(error) && expectsBattery != true ? .notSupported : .failed
        }
        record.data = data
        return record
    }

    /// Writes a test DPI 50 away from the current one, reads it back, and restores. Reads the
    /// stage table. `maxProbe` also asks for the protocol's ceiling to see what the mouse
    /// keeps, then restores again.
    /// `singleAxis` confirms the writes on X alone (`RazerDeviceInfo.singleAxisDPI`).
    /// `oneByte` uses the older DPI command (`RazerDeviceInfo.usesOneByteDPI`) and leaves the
    /// stage table alone.
    static func dpi(_ channel: DeviceProbeChannel, maxProbe: Bool, singleAxis: Bool = false,
                    oneByte: Bool = false) -> DeviceReport.StepRecord<DeviceReport.DPIData> {
        var record = DeviceReport.StepRecord<DeviceReport.DPIData>()
        var data = DeviceReport.DPIData()
        data.onboardSlot = (channel as? ActiveSlotChannel).map { Int($0.slot) }
        do {
            let original = try DeviceProbe.readDPI(channel, oneByte: oneByte).value
            data.original = Int(original.x)
            // The lowest one-byte values can't be written back, so don't change them.
            if oneByte, [original.x, original.y].contains(where: { RazerCommands.landedDPI($0, oneByte: true) != $0 }) {
                record.outcome = .failed
                record.error = "The mouse reported a DPI too low to put back."
                record.data = data
                return record
            }
            let test = RazerCommands.landedDPI(original.x > 150 ? original.x - 50 : original.x + 50, oneByte: oneByte)
            data.test = Int(test)
            var wrote = false
            defer {
                // On every path, including a failed read-back: the user's DPI goes back.
                if wrote { data.restored = (try? DeviceProbe.writeDPI(channel, original, oneByte: oneByte).confirmed(singleAxis: singleAxis)) ?? false }
            }
            wrote = true
            let check = try DeviceProbe.writeDPI(channel, .init(x: test, y: test), oneByte: oneByte)
            data.readBack = Int(check.readBack.value.x)
            if maxProbe {
                // nil, not 0, when the probe got no answer: 0 would read as a real ceiling.
                data.maxProbe = (try? DeviceProbe.writeDPI(channel, .init(x: 45000, y: 45000), oneByte: oneByte)).map { Int($0.readBack.value.x) }
            }
            if !oneByte, let table = try? DeviceProbe.readStages(channel) {
                data.stages = table.value.stages
                data.activeStageByte = table.value.activeByte
                if !table.value.stages.isEmpty { data.firstStageNumber = Int(table.response.arguments[3]) }
            }
            record.outcome = check.confirmed(singleAxis: singleAxis) ? .passed : .failed
        } catch {
            record.error = String(describing: error)
            record.outcome = .failed
        }
        // The restore runs as the `do` scope above ends, so `data.restored` is final here.
        if record.outcome == .passed, !data.restored { record.outcome = .failed }
        record.data = data
        return record
    }

    /// Writes another supported rate, reads it back, and restores. `usesPollingRate2` picks the
    /// newer command, for the mice that refuse the classic one.
    static func polling(_ channel: DeviceProbeChannel, usesPollingRate2: Bool) -> DeviceReport.StepRecord<DeviceReport.PollingData> {
        polling(channel, command: usesPollingRate2 ? .rate2 : .classic)
    }

    static func polling(_ channel: DeviceProbeChannel, command: PollingCommand = .classic) -> DeviceReport.StepRecord<DeviceReport.PollingData> {
        var record = DeviceReport.StepRecord<DeviceReport.PollingData>()
        var data = DeviceReport.PollingData()
        do {
            let original = try DeviceProbe.readPollingRate(channel, command: command).value
            data.original = original
            // A rate the table doesn't name (0) can't be written back, so don't change it.
            guard original != 0 else {
                record.outcome = .failed
                record.error = "The mouse reported a polling rate the protocol table doesn't name."
                record.data = data
                return record
            }
            let test = original == 500 ? 1000 : 500
            data.test = test
            var wrote = false
            defer {
                if wrote {
                    data.restored = (try? DeviceProbe.writePollingRate(channel, hz: original,
                                                                       command: command).confirmed) ?? false
                }
            }
            wrote = true
            let check = try DeviceProbe.writePollingRate(channel, hz: test, command: command)
            data.readBack = check.readBack.value
            record.outcome = check.confirmed ? .passed : .failed
        } catch {
            record.error = String(describing: error)
            record.outcome = DeviceProbe.isRefusal(error) ? .notSupported : .failed
        }
        if record.outcome == .passed, !data.restored { record.outcome = .failed }
        record.data = data
        return record
    }

    /// `polling`, then one write above 1000 Hz with polling_rate2, for a mouse on the classic
    /// command that also answers the newer read (`RazerDeviceInfo.testsPollingRate2`). The
    /// outcome stays the classic command's, which is the one the app sends. What the newer one
    /// did is in the step's exchanges, which `DeviceReportOutput.fitted` keeps. The rate is
    /// read before the classic test, which can't name one above 1000 Hz and so can't put it
    /// back, and it goes back last. The rate is read again after `settle` seconds: a
    /// DeathAdder V3 answered another rate right after a write.
    static func pollingWithFasterCheck(_ channel: DeviceProbeChannel, settle: TimeInterval = 0.5) -> DeviceReport.StepRecord<DeviceReport.PollingData> {
        let before = (try? DeviceProbe.readPollingRate(channel, usesPollingRate2: true).value) ?? 0
        var record = polling(channel)
        // No answer, or a rate that can't be written back: leave the newer command alone.
        guard before != 0 else { return record }
        // Refused or unanswered, the old rate still goes back below: a write can land without
        // an answer, and the classic test may have moved the rate itself.
        _ = try? DeviceProbe.writePollingRate(channel, hz: before == 8000 ? 4000 : 8000, usesPollingRate2: true)
        Thread.sleep(forTimeInterval: settle)
        _ = try? DeviceProbe.readPollingRate(channel, usesPollingRate2: true)
        var restored = (try? DeviceProbe.writePollingRate(channel, hz: before, usesPollingRate2: true))?.confirmed ?? false
        if !restored {
            Thread.sleep(forTimeInterval: settle)
            restored = (try? DeviceProbe.readPollingRate(channel, usesPollingRate2: true).value) == before
        }
        if !restored {
            record.data?.restored = false
            if record.outcome == .passed { record.outcome = .failed }
            record.error = [record.error, "The polling rate wasn't put back to \(before) Hz."].compactMap { $0 }.joined(separator: " ")
        }
        return record
    }

    /// Two checks a person can see. First every group that answered goes dark for `seconds`
    /// and comes back to its exact brightness. Then, if `restoreEffect` is given, the mouse
    /// turns red at full brightness for `seconds` and goes back to the effect each zone had,
    /// read before anything changes (`RazerCommands.effectRestore`), and to each group's
    /// brightness. A zone that doesn't answer that read, or refuses its own effect back, gets
    /// its `restoreEffect` report instead (the app's own setting). The questions come
    /// afterwards, so nothing is held waiting on the person.
    /// `red` and `restoreEffect` hold one report per effect zone (`RazerDevices.effectLeds`).
    /// Red counts as shown when any zone took it, as in `MouseController.writeLighting`.
    /// `colourOnly` is for a light that takes effects but has no brightness
    /// (`RazerDeviceInfo.hasBrightness`): no group answers the sweep, so there is nothing to
    /// dim, and the red check runs alone. Without it a sweep nobody answered means no lights,
    /// and nothing is sent.
    /// `zoneGroups` are the model's zones past the sweep's four (`DeviceProbe.zoneGroups(pid:)`).
    /// Once the sweep found a group, each is asked for its brightness and, if it answers,
    /// dimmed and restored with the rest. Of these, only the ones in `confirmedLeds`
    /// (`RazerDevices.confirmedBrightnessLeds`) count toward `restored`. A zero answer is
    /// normally left alone: the Lancehead's 0x0A echoes a read back as zero, and a restore to
    /// that would turn a lit underglow off.
    /// A light that is off comes on first, or the dim would show nothing, and ends off again.
    /// When every light found is off, a zone that reads zero joins them if its row confirms
    /// it, or if it also names an effect of its own, which an echo never does.
    /// After the red, each zone that took it is asked what it holds. Nothing here reads the
    /// answer: it goes in the report, to tell a red the mouse dropped from one nobody saw.
    /// `splitRead` is a model that reads brightness on another LED than it writes
    /// (`RazerDevices.brightnessSplitRead`). The sweep's reads all fail on it, so its read LED
    /// is asked here, and the group is written on `led` and read back on `readLed`. A 0 there
    /// isn't taken for the mouse's own level: k4ton's 2026-11-24 report read 0 from a mouse
    /// thought to be lit (#55), and going back to it would leave the lights off. They stay on
    /// at full brightness instead, the step says so (`levelUnknownNote`), and it counts as not
    /// put back, so it can't pass on a level nobody knows.
    static func lighting(_ channel: DeviceProbeChannel, sweep: [DeviceProbe.LEDAnswer]?,
                         splitRead: (led: UInt8, readLed: UInt8)? = nil,
                         restoreEffect: [RazerReport]?,
                         red: [RazerReport] = [RazerCommands.setStatic(rgb: RGB(r: 255, g: 0, b: 0))],
                         zoneGroups: [(name: String, led: UInt8)] = [],
                         confirmedLeds: [UInt8] = [],
                         colourOnly: Bool = false,
                         seconds: Double,
                         wait: (Double) -> Void = { Thread.sleep(forTimeInterval: $0) })
        -> DeviceReport.StepRecord<DeviceReport.LightingData> {
        var record = DeviceReport.StepRecord<DeviceReport.LightingData>()
        var data = DeviceReport.LightingData()
        var answering = (sweep ?? []).compactMap { answer -> LitGroup? in
            guard let reading = try? answer.result.get() else { return nil }
            return LitGroup(name: answer.name, led: answer.led, raw: reading.value)
        }
        data.onboardSlot = (channel as? ActiveSlotChannel).map { Int($0.slot) }
        // A slot other than 1. Slot 1 is where Identify's sweep read and where the app keeps
        // its own setting, so there the step runs as on any other model.
        let slotted = (channel as? ActiveSlotChannel).flatMap { $0.slot == Razer.varstore ? nil : $0 }
        // Identify's sweep read slot 1. On the active slot, each light is read again there,
        // so the restore puts back what the owner had. A light that doesn't answer there is
        // left out: restoring slot 1's value would change the owner's profile.
        if let slotted {
            let found = answering.count
            answering = answering.compactMap { group in
                guard let reply = try? channel.sendWithRetry(RazerCommands.getBrightness(led: group.led), attempts: 2),
                      reply.arguments[1] == group.led else { return nil }
                return LitGroup(name: group.name, led: group.led, raw: reply.arguments[2])
            }
            // Lights Identify found (on slot 1) that none answer on the active slot: a failure,
            // not "no lights", and nothing has been written yet.
            if found > 0, answering.isEmpty {
                record.outcome = .failed
                record.error = "No light answered brightness on onboard slot \(slotted.slot) when asked again, though \(found) answered during Identify."
                record.data = data
                return record
            }
        }
        // Read on the slot in use already, so it needs no second read there. Named for the
        // write LED: the Worker takes only the names it knows (`DeviceProbe.groupName`).
        if let splitRead, !answering.contains(where: { $0.led == splitRead.led }),
           let reply = try? channel.sendWithRetry(RazerCommands.getBrightness(led: splitRead.readLed),
                                                  attempts: DeviceProbe.attempts),
           reply.arguments[1] == splitRead.readLed {
            answering.append(LitGroup(name: DeviceProbe.groupName(led: splitRead.led), led: splitRead.led,
                                      readLed: splitRead.readLed, raw: reply.arguments[2]))
        }
        // Only past a sweep that found a light: an effects-only mouse keeps the red alone. The
        // answer must name the zone asked, as a ZERO read can answer for another.
        let swept = Set(answering.map(\.led))
        let zoneReads = answering.isEmpty ? [] : zoneGroups.filter { !swept.contains($0.led) }.compactMap { group -> LitGroup? in
            guard let reply = try? channel.send(RazerCommands.getBrightness(led: group.led)),
                  reply.arguments[1] == group.led else { return nil }
            return LitGroup(name: group.name, led: group.led, raw: reply.arguments[2])
        }
        let zones = zoneReads.filter { $0.raw > 0 }
        // Everything dimmed. The sweep's groups and the confirmed zones decide `restored`: any
        // other zone that reads back differently is put back as well as it can be, but can't
        // fail a check that passed without it.
        let lit = answering + zones
        let mustComeBack = answering + zones.filter { confirmedLeds.contains($0.led) }
        let bestEffort = zones.filter { !confirmedLeds.contains($0.led) }
        // Each zone's own effect, read before anything is written. ZERO answering as another
        // zone counts only when that zone is the one light found, or every light found holds
        // that same effect (the Cobra HyperSpeed's logo and underglow): otherwise it is one
        // zone's effect, and writing it to ZERO would copy it to all of them.
        // By the LED each answers reads on: that is the one a ZERO read names.
        let litLeds = lit.map(\.readLed)
        func everyLightHolds(_ effect: RazerReport) -> Bool {
            !litLeds.isEmpty && litLeds.allSatisfy { led in
                guard let reply = try? channel.send(RazerCommands.getEffect(led: led)), reply.arguments[1] == led,
                      RazerCommands.effectRestore(from: reply, led: led) != nil else { return false }
                return RazerCommands.effectRestore(from: reply, led: Razer.zeroLed)?.arguments == effect.arguments
            }
        }
        func readOwnEffects() -> [UInt8: RazerReport] {
            Dictionary((restoreEffect ?? []).compactMap { fallback -> (UInt8, RazerReport)? in
                let led = fallback.arguments[1]
                guard let reply = try? channel.send(RazerCommands.getEffect(led: led)),
                      let own = RazerCommands.effectRestore(from: reply, led: led),
                      reply.arguments[1] == led || litLeds == [reply.arguments[1]] || everyLightHolds(own)
                else { return nil }
                return (led, own)
            }, uniquingKeysWith: { first, _ in first })
        }
        // On a model tested on its active slot, `restoreEffect` (the app's own setting)
        // may belong to another slot. Written to the slot in use it would replace the
        // owner's effect there, so a zone whose own effect can't be read back isn't turned
        // red at all, and nothing falls back to the app's setting.
        func redFor(_ own: [UInt8: RazerReport]) -> [RazerReport] {
            guard slotted != nil else { return red }
            let kept = red.filter { own[$0.arguments[1]] != nil }
            if kept.count < red.count { data.redSkipped = true }
            return kept
        }
        let fallbacks = slotted == nil
        guard !answering.isEmpty else {
            // Red alone, then back to each zone's own effect. A light that refuses red is
            // still "not on this mouse", as before.
            if colourOnly, let restoreEffect {
                let ownEffect = readOwnEffects()
                let turnedRed = applyLighting(channel, redFor(ownEffect))
                data.redShown = !turnedRed.isEmpty
                if data.redShown {
                    wait(seconds)
                    recordEffects(channel, turnedRed)
                    data.restored = restoreEffects(channel, restoreEffect, own: ownEffect, turnedRed: turnedRed,
                                                   fallbacks: fallbacks)
                    record.outcome = .skipped
                    record.data = data
                    return record
                }
                // Nothing was sent because no zone's own effect could be read back: that
                // says nothing about whether the mouse has lights.
                if let slotted, data.redSkipped == true, turnedRed.isEmpty {
                    record.outcome = .failed
                    record.error = "No light's own effect could be read on onboard slot \(slotted.slot), so the red was left out."
                    record.data = data
                    return record
                }
            }
            record.outcome = .notSupported
            record.data = data
            return record
        }
        let ownEffect = readOwnEffects()
        // Every light found is off. The zones that read zero too are kept apart from `lit`,
        // which decides whose effect ZERO answers with.
        let allOff = lit.allSatisfy { $0.raw == 0 }
        let offZones = allOff ? zoneReads.filter { confirmedLeds.contains($0.led) || ownEffect[$0.led] != nil } : []
        for group in lit + offZones { data.groups[group.name] = group.raw }

        // Nothing from here to the restore can leave early (every call is `try?`), so the
        // restore always runs once anything has been changed.
        // A light that is off would show nothing when dimmed, and the owner would rightly say
        // no. It is turned on first so the dim can be seen. The restore puts it back off.
        // Any light at 0 counts, as a group can read as lit with no light behind it.
        let shown = lit + offZones
        var raised = false
        for group in shown where group.raw == 0 {
            raised = (try? DeviceProbe.writeBrightness(channel, raw: 255, led: group.led, readLed: group.readLed)) != nil || raised
        }
        if raised { wait(seconds) }
        // An off zone has to read 0 again, whether or not it was seen to come on.
        let required = mustComeBack + offZones
        var dimmedAny = false
        for group in shown {
            dimmedAny = (try? DeviceProbe.writeBrightness(channel, raw: 0, led: group.led, readLed: group.readLed)) != nil || dimmedAny
        }
        data.dimShown = dimmedAny
        if dimmedAny { wait(seconds) }
        var allBack = restoreBrightness(channel, required)
        _ = restoreBrightness(channel, bestEffort)

        var effectBack = true
        if let restoreEffect {
            for group in shown { _ = try? DeviceProbe.writeBrightness(channel, raw: 255, led: group.led, readLed: group.readLed) }
            let turnedRed = applyLighting(channel, redFor(ownEffect))
            data.redShown = !turnedRed.isEmpty
            if data.redShown {
                wait(seconds)
                recordEffects(channel, turnedRed)
            }
            // On the active slot with no zone's own effect read, nothing was turned red, so
            // there is nothing to put back.
            effectBack = (!fallbacks && turnedRed.isEmpty)
                || restoreEffects(channel, restoreEffect, own: ownEffect, turnedRed: turnedRed, fallbacks: fallbacks)
            allBack = restoreBrightness(channel, required) && effectBack && allBack
            _ = restoreBrightness(channel, bestEffort)
        }
        let unknown = lit.filter(\.levelUnknown)
        if !unknown.isEmpty {
            allBack = false
            let on = unknown.allSatisfy {
                (try? DeviceProbe.writeBrightness(channel, raw: $0.restoreRaw, led: $0.led, readLed: $0.readLed)) != nil
            }
            // Not when the colour is stuck too: the note would hide that.
            if on, effectBack { record.error = levelUnknownNote }
        }
        data.restored = allBack

        // The outcome needs the person's answers; `answered(dimmed:turnedRed:_:)` sets it.
        record.outcome = data.dimShown ? .skipped : .failed
        record.data = data
        return record
    }

    /// Puts each zone's own effect back, or the app's setting where the zone didn't say or
    /// refuses its own. True when some zone took one and every zone in `turnedRed` did: a
    /// zone that refused the red was never changed, but one that took it and refuses both
    /// restores is left red. Without `fallbacks` (the active slot), only the zones' own
    /// effects go back, and a zone with none is left as it was.
    private static func restoreEffects(_ channel: DeviceProbeChannel, _ settings: [RazerReport],
                                       own: [UInt8: RazerReport], turnedRed: Set<UInt8>,
                                       fallbacks: Bool = true) -> Bool {
        var anyBack = false, redAllBack = true
        for fallback in settings {
            let led = fallback.arguments[1]
            guard fallbacks || own[led] != nil else { continue }
            let back = own[led].flatMap { try? DeviceProbe.applyLighting(channel, $0) } != nil
                || (fallbacks && (try? DeviceProbe.applyLighting(channel, fallback)) != nil)
            anyBack = anyBack || back
            if turnedRed.contains(led), !back { redAllBack = false }
        }
        return anyBack && redAllBack
    }

    /// Reads the effect each zone holds, for the report's exchanges alone. A zone that doesn't
    /// answer changes nothing.
    private static func recordEffects(_ channel: DeviceProbeChannel, _ leds: Set<UInt8>) {
        for led in leds.sorted() { _ = try? channel.send(RazerCommands.getEffect(led: led)) }
    }

    /// Sends every zone's report, all of them even after a refusal. The zones that took it.
    private static func applyLighting(_ channel: DeviceProbeChannel, _ reports: [RazerReport]) -> Set<UInt8> {
        Set(reports.compactMap { report in
            (try? DeviceProbe.applyLighting(channel, report)) != nil ? report.arguments[1] : nil
        })
    }

    /// Shown to the person and sent in the report. The Worker takes `error` on any step.
    static let levelUnknownNote = "MacRazer couldn't tell how bright your lights were, so it left them on at full brightness. "
        + "You can change that with the brightness slider in the popover."

    /// A light the lighting step dims and restores: written on `led`, read back on `readLed`.
    private struct LitGroup {
        let name: String
        let led: UInt8
        let readLed: UInt8
        /// What it read before anything was written.
        let raw: UInt8
        /// Read 0 on another LED than it's written on, which may not be its level.
        var levelUnknown: Bool { readLed != led && raw == 0 }
        var restoreRaw: UInt8 { levelUnknown ? 255 : raw }

        init(name: String, led: UInt8, readLed: UInt8? = nil, raw: UInt8) {
            self.name = name
            self.led = led
            self.readLed = readLed ?? led
            self.raw = raw
        }
    }

    private static func restoreBrightness(_ channel: DeviceProbeChannel, _ groups: [LitGroup]) -> Bool {
        var allBack = true
        for group in groups {
            allBack = ((try? DeviceProbe.writeBrightness(channel, raw: group.restoreRaw, led: group.led,
                                                         readLed: group.readLed).confirmed) ?? false) && allBack
        }
        return allBack
    }

    /// Folds the person's answers into the lighting record. Passes only when every check that
    /// ran was seen and everything went back; any "no" fails it; any "not sure" leaves it
    /// untested, which is never a confirmation.
    static func answered(dimmed: Bool?, turnedRed: Bool?,
                         _ record: inout DeviceReport.StepRecord<DeviceReport.LightingData>) {
        guard var data = record.data, data.anyShown else { return }
        data.dimmed = data.dimShown ? dimmed : nil
        data.turnedRed = data.redShown ? turnedRed : nil
        record.data = data
        let answers = (data.dimShown ? [dimmed] : []) + (data.redShown ? [turnedRed] : [])
        if answers.contains(false) { record.outcome = .failed }
        else if answers.contains(where: { $0 == nil }) { record.outcome = .skipped }
        else { record.outcome = data.restored ? .passed : .failed }
    }

    /// A refusal (0x03) or not-supported (0x05) is the mouse saying no, as opposed to a
    /// timeout or a garbled answer, which say nothing about what it has.
}

// MARK: - Accessories

extension DeviceTestSteps {
    /// The lighting test for a keyboard or mousepad (`AccessoryTestModel`), in one go on its
    /// queue: Identify, then the mouse's own lighting step with this model's red. Everything
    /// it changes is back before it returns.
    static func accessoryLighting(_ device: TransactionChannel, info: RazerAccessoryInfo, restoreEffect: RazerReport?,
                                  seconds: Double, wait: (Double) -> Void = { Thread.sleep(forTimeInterval: $0) })
        -> (identify: DeviceReport.StepRecord<DeviceReport.IdentifyData>,
            lighting: DeviceReport.StepRecord<DeviceReport.LightingData>) {
        let (identify, sweep) = identifyAccessory(device, info: info)
        let standard = identify.data?.standardId ?? info.transactionId
        let matrix = identify.data?.lightingId ?? info.transactionId
        let red = RazerCommands.effect(.staticColor, color: RGB(r: 255, g: 0, b: 0), led: info.effectLed)
        let lighting = recorded(device, standard: standard, matrix: matrix) {
            Self.lighting($0, sweep: sweep, restoreEffect: restoreEffect.map { [$0] }, red: [red],
                          seconds: seconds, wait: wait)
        }
        return (identify, lighting)
    }

    /// The report for an accessory's lighting test. Battery, DPI, polling and buttons stay
    /// skipped and out of the verdict (`DeviceReport.currentVerdict`): an accessory has none.
    static func accessoryReport(info: RazerAccessoryInfo, name: String, interfaces: [DeviceProbe.Interface],
                                control: Int?, identify: DeviceReport.StepRecord<DeviceReport.IdentifyData>,
                                lighting: DeviceReport.StepRecord<DeviceReport.LightingData>) -> DeviceReport {
        var report = DeviceTestModel.emptyReport(pid: info.pid, name: name, interfaces: interfaces,
                                                 control: control, identify: identify)
        report.lighting = lighting
        report.accessory = .init(info)
        return report
    }
}
