// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// The device test window. One screen per step; see `DeviceTestModel` for when each runs.
struct DeviceTestView: View {
    @ObservedObject var model: DeviceTestModel
    var onClose: () -> Void
    /// Skip was pressed on a step the registry still needs; the dialog asks to run it instead.
    @State private var confirmingSkip = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.visibleSteps.contains(model.stage) { progress.padding(.bottom, 14) }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider().padding(.vertical, 12)
            footer
        }
        .padding(20)
        .frame(width: Self.width)
        // The smallest screen: `NSScreen.main` is the one with the focus, so clicking on another
        // screen could resize the window.
        .frame(minHeight: Self.minHeight(screenHeight: NSScreen.screens.map(\.visibleFrame.height).min()))
        .alert("Could you run this test?", isPresented: $confirmingSkip) {
            // First, so macOS makes it the alert's default button.
            Button("Run Test") { runCurrentStep() }
            Button("Skip Anyway") { model.next() }
            // Esc backs out of the question and leaves the step as it was.
            Button("Cancel", role: .cancel) {}
        } message: {
            if let feature = DeviceTestFlow.feature(for: model.stage) { Text(Self.skipMessage(for: feature)) }
        }
    }

    static let width: CGFloat = 560

    /// Tall enough for the longest usual screen, Review or the Bluetooth results, so the window
    /// keeps one size from step to step. A longer one still makes the window grow. Less on a
    /// small screen, so the window doesn't start out taller than it.
    nonisolated static func minHeight(screenHeight: CGFloat?) -> CGFloat {
        let usual: CGFloat = 600
        guard let screenHeight else { return usual }
        return max(420, min(usual, screenHeight - 100))
    }

    nonisolated static func skipMessage(for feature: RazerFeature) -> String {
        // "DPI" stays in capitals; "Polling rate" and "Lighting" read mid-sentence.
        let name = feature == .dpi ? feature.label : feature.label.lowercased()
        return "We don't have \(name) data for this mouse yet, so this result would really help. "
            + "If your mouse doesn't have this feature, run it anyway: the test records that too, "
            + "and it tries to put your settings back afterwards."
    }

    /// Skip, or the question first on a step the registry still needs.
    private func skip() {
        if model.skipNeedsConfirming { confirmingSkip = true } else { model.next() }
    }

    /// The Run button's work, and the dialog's Run Test.
    private func runCurrentStep() {
        Task {
            switch model.stage {
            case .dpi: await model.runDPI()
            case .polling: await model.runPolling()
            case .lighting: await model.runLighting()
            default: break
            }
        }
    }

    // MARK: Progress

    /// One segment per test step, matching the "Step 2 of 6" count; Review fills them all.
    private var progress: some View {
        HStack(spacing: 4) {
            ForEach(Array(model.visibleSteps.dropLast().enumerated()), id: \.offset) { _, step in
                Capsule()
                    .fill(step <= model.stage ? Color.razerGreen : Color.primary.opacity(0.15))
                    .frame(height: 4)
            }
        }
    }

    // MARK: Screens

    @ViewBuilder private var content: some View {
        switch model.stage {
        case .intro: intro
        case .permission: permission
        case .bluetooth: bluetooth
        case .dpiButton: dpiButton
        case .identify: identify
        case .battery: battery
        case .dpi: dpi
        case .polling: polling
        case .lighting: lighting
        case .buttons: buttons
        case .sideKeypad: sideKeypad
        case .review: review
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            // First: the rest of the intro describes the device the test will run on.
            if !model.devices.isEmpty {
                // On Bluetooth the test can't use the open mouse, so it names none.
                reportWarning(DeviceTestModel.unplugHint(model.devices, testing: model.controller.deviceIsBluetooth
                                                   ? nil : model.controller.deviceName))
            }
            switch model.support {
            case .full where model.checkup:
                tag("Fully supported", color: .razerGreenText)
                reportTitle("A check-up for your \(model.deviceName)")
                reportNote("Everything MacRazer controls has been tested on this mouse. This run checks that it all works on your Mac too. About two minutes. Keep the mouse on and nearby.")
                privacyNotes
            case .full:
                tag("Fully supported", color: .razerGreenText)
                reportTitle("Your \(model.deviceName) doesn't need a test")
                reportNote("Everything MacRazer controls has already been tested on this mouse over this connection. There's nothing left to check.")
                linkCards
                reportNote("You can still run the test. After a firmware update, a report shows whether anything stopped working.")
            case .partly(let works, let missing):
                tag("Partly supported", color: .batteryMid)
                reportTitle("Help finish support for your \(model.deviceName)")
                card {
                    VStack(spacing: 4) {
                        reportRow("Already works", Self.list(works), color: .razerGreenText)
                        reportRow("Still needs testing", Self.list(missing), color: .batteryMid)
                    }
                }
                if model.onlyOtherLinksConfirm.isEmpty {
                    reportNote("The test can check just what's missing. Keep the mouse on and nearby.")
                } else {
                    reportNote("The Bluetooth test can't confirm these. Connect the cable or the dongle to test them.")
                }
                linkCards
                privacyNotes
            case .unknown:
                reportTitle("Help support your \(model.deviceName)")
                reportNote("About two minutes. Keep the mouse on, nearby, and connected by cable or dongle.")
                privacyNotes
            }
            if model.blocker == nil, case .main(let name, usbPlugged: true) = model.bluetoothOffer {
                reportNote("Your \(name) is connected over Bluetooth. The Bluetooth test works without unplugging anything.")
            }
            switch model.blocker {
            case .noMouse?:
                reportWarning("No Razer mouse is connected by cable or dongle right now. Connect it and press Start again.")
            case .bluetoothOnly(let name)?:
                reportWarning("\(name) is connected over Bluetooth. The full test needs the dongle or the cable: switch it over and press Start again. Or run the shorter Bluetooth test.")
            case .heldByAnotherApp?:
                reportWarning(HeldByAnotherApp.deviceTestWarning)
            case nil:
                EmptyView()
            }
            // Not while a blocker is up: that one is what stops the test.
            if model.blocker == nil, let detail = RazerSoftwareWarning.deviceTestDetail(model.razerSoftware) {
                WarningBanner(title: RazerSoftwareWarning.deviceTestTitle, detail: detail)
            }
            if model.finishingEarlierTest {
                reportNote("The test you started earlier is still finishing with your mouse. Start works again in a moment.")
            }
        }
    }

    private var privacyNotes: some View {
        VStack(alignment: .leading, spacing: 12) {
            card {
                Text("MacRazer talks to your mouse the way it does every day and records how it answers. It also asks, read-only, which other features the mouse has. Anything it changes is put back when each step ends, even if you stop half way.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            reportNote("Nothing is sent anywhere unless you choose to at the end, and you'll see all of it first. Your mouse's serial number is never included.")
        }
    }

    /// One card per other link of this mouse that still needs a report.
    @ViewBuilder private var linkCards: some View {
        ForEach(model.linksToTest, id: \.connection) { link in
            card {
                Text(Self.linkText(link))
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func list(_ features: [RazerFeature]) -> String {
        features.map(\.label).joined(separator: ", ")
    }

    /// What to tell the person about another link. Without a row for it, the mouse may not
    /// have that link at all, so the wording starts with "if". From Bluetooth there's no cable
    /// or dongle to unplug first.
    static func linkText(_ link: RazerDevices.LinkToTest, from current: RazerConnection? = nil) -> String {
        if current == .bluetooth, link.connection != .bluetooth {
            let switchStep = link.connection == .wired ? "plug the cable in" : "switch the mouse to its dongle"
            let opening = link.missing.map {
                "On its \(link.connection == .wired ? "cable" : "dongle"), this mouse still needs testing: \(list($0))."
            } ?? (link.connection == .wired
                ? "If your mouse also works on its cable, that hasn't been tested yet."
                : "If your mouse also has a dongle, that hasn't been tested yet.")
            return "\(opening) To help, \(switchStep) and run the test."
        }
        switch (link.connection, link.missing) {
        case (.wired, nil):
            return "If your mouse also works on its cable, that hasn't been tested yet. To help, plug the cable in, unplug the dongle, and run the test."
        case (.wirelessDongle, nil):
            return "If your mouse also has a dongle, that hasn't been tested yet. To help, unplug the cable, switch the mouse to its dongle, and run the test."
        case (.bluetooth, nil):
            return "If your mouse also works over Bluetooth, that hasn't been tested yet. To help, switch it to Bluetooth and run the Bluetooth test."
        case (.wired, let missing?):
            return "On its cable, this mouse still needs testing: \(list(missing)). To help, plug the cable in, unplug the dongle, and run the test."
        case (.wirelessDongle, let missing?):
            return "On its dongle, this mouse still needs testing: \(list(missing)). To help, unplug the cable, switch the mouse to its dongle, and run the test."
        case (.bluetooth, let missing?):
            return "Over Bluetooth, this mouse still needs testing: \(list(missing)). To help, switch it to Bluetooth and run the Bluetooth test."
        }
    }

    private var bluetooth: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepTitle("Bluetooth", changes: model.bluetoothChecksRan)
            reportNote(model.bluetoothChecksRan
                ? "What your mouse shares over Bluetooth, and how it took the DPI and lighting checks."
                : "What your mouse shares over Bluetooth, and which of Razer's commands it answers there. This part only reads. macOS may ask you to allow Bluetooth first.")
            if model.running && model.bluetoothChecksRan {
                reportRunning("Watch your mouse: its DPI changes and comes back, then its lights go dark, then red…")
            } else if model.running {
                reportRunning("Reading your mouse over Bluetooth. This can take up to half a minute.")
            } else if let report = model.report, let bt = report.bluetooth {
                card {
                    VStack(spacing: 4) {
                        reportRow("Name", report.device.name)
                        reportRow("Product ID", String(format: "0x%04X", report.device.productID))
                        reportRow("Razer's service", bt.razerService ? "Yes" : "No")
                        // The report's own reading: Razer's battery read when it answered, else
                        // the standard service, so this shows what will be sent.
                        reportRow("Battery", report.battery.data?.percent.map { "\($0)%" } ?? "Unknown")
                        if let reads = report.capabilities?.reads {
                            reportRow("Answered", "\(reads.filter { $0.answer == .answered }.count) of \(reads.count) reads")
                        }
                        if let table = report.capabilities?.buttonTable, !table.isEmpty {
                            reportRow("Button table", "\(table.count) \(table.count == 1 ? "entry" : "entries")")
                        }
                    }
                }
                if let error = bt.error { reportWarning(error) }
                bluetoothChecks(report)
            }
        }
    }

    /// The offer to check DPI and lighting after the reads, then what they showed.
    @ViewBuilder private func bluetoothChecks(_ report: DeviceReport) -> some View {
        if model.offersBluetoothChecks {
            card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Check DPI and lighting too").font(.system(size: 13, weight: .semibold))
                    Text("Your mouse answered. MacRazer can switch it to its next DPI stage and back. Then it turns the lights dark, then red, for three seconds each. Red is only tried if your lights are one plain colour, which MacRazer can put back. Everything goes back afterwards.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let problem = model.bluetoothChecksProblem {
                        Text(problem)
                            .font(.system(size: 12)).foregroundStyle(Color.batteryMid)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.bluetoothChecksProblem == nil {
                        Button { model.startBluetoothChecks() } label: {
                            startLabel("Run the checks").font(.system(size: 13, weight: .semibold))
                        }
                        .buttonStyle(RazerProminentButtonStyle()).controlSize(.large)
                    } else {
                        RerunButton("Try again") { model.startBluetoothChecks() }
                    }
                }
            }
        } else if model.bluetoothChecksRan {
            card {
                VStack(alignment: .leading, spacing: 4) {
                    outcomeRow("DPI", report.dpi.outcome)
                    if let error = report.dpi.error {
                        Text(error).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let data = report.lighting.data, data.anyShown {
                if data.dimShown { reportQuestion("Did the lights go dark for a moment?", $model.dimmed) }
                if data.redShown {
                    reportQuestion(data.dimShown ? "Then did they turn red?" : "Did the lights turn red for a moment?",
                                   $model.turnedRed)
                }
                if data.redSkipped == true {
                    reportNote("Red was skipped. Your lights run an effect MacRazer can't put back over Bluetooth.")
                }
                reportNote(data.restored ? "Everything has been put back." : "Something couldn't be put back. Check your mouse's lighting.")
            } else {
                outcomeRow("Lighting", report.lighting.outcome)
                if let error = report.lighting.error { reportNote(error) }
            }
            if model.offersBluetoothChecksAgain {
                HStack(spacing: 12) {
                    RerunButton("Run the checks again") { model.startBluetoothChecks() }
                    Text("Missed the lights? They can change once more.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var dpiButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepTitle("DPI button", changes: true)
            if model.dpiButtonListening {
                card {
                    VStack(alignment: .leading, spacing: 10) {
                        pressRow("Tap the DPI button once.", done: model.dpiButtonPresses.taps > 0)
                        pressRow("Hold it for two seconds, then let go.", done: model.dpiButtonPresses.holds > 0)
                        Text(Self.dpiButtonPrompt(model.dpiButtonPresses))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(model.dpiButtonPresses == .init() ? Color.secondary : Color.razerGreenText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                reportNote("The button won't change the DPI for now. If MacRazer doesn't hear a press, press Done anyway. That's useful to know too.")
            } else if model.dpiButtonRunning {
                reportRunning("Switching your mouse's mode. Leave it on…")
            } else if let data = model.report?.dpiButton {
                card {
                    VStack(alignment: .leading, spacing: 8) {
                        reportRow("DPI button", Self.dpiButtonSummary(data), color: data.presses.both ? .razerGreenText : .secondary)
                        Text(Self.dpiButtonResult(data))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if model.offersDpiButtonCheck { RerunButton("Try again") { model.startDpiButtonCheck() } }
                    }
                }
            } else {
                reportNote("This shows whether your mouse's DPI button could be remapped. MacRazer asks the mouse to hand the button to your Mac, listens while you press it, then switches the mouse back.")
                card {
                    Text("This may not have been tried on your model, and it could drop the Bluetooth connection. If the DPI button stops working afterwards, switch the mouse off and on.")
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                reportNote("No DPI button on your mouse? Press Skip.")
            }
            if !model.dpiButtonRunning, let problem = model.dpiButtonProblem { reportWarning(problem) }
        }
    }

    private var sideKeypad: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.sideKeypadPhase == .idle {
                stepTitle("Side keypad", changes: false)
                if model.report.map(DeviceTestSteps.offersSideKeysCheck) == true { sideKeys }
                // The keypad memory part, on a cable or dongle, with its own Start. Hidden
                // only while the side buttons part listens.
                if model.report.map(DeviceTestSteps.offersSideKeypadCheck) == true, model.sideKeysPhase == .idle {
                    keypadMemory
                }
            } else {
                stepTitle("Side keypad", changes: true)
                keypadMemory
            }
        }
    }

    /// The side buttons part: press each side button once, MacRazer times them.
    @ViewBuilder private var sideKeys: some View {
        if model.sideKeysPhase == .listening {
            card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Press each side button once, in order. Leave the keyboard alone until you press Done.")
                        .font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    let total = model.report.flatMap { SideKeys.model(productID: $0.device.productID) }?.keys.count
                    Text(Self.sideKeysCount(heard: model.sideKeysHeard.count, of: total))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.sideKeysHeard.isEmpty ? Color.secondary : Color.razerGreenText)
                    if !model.sideKeysHeard.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(Array(model.sideKeysHeard.indices), id: \.self) { i in
                                chip(Self.ordinal(i + 1), color: .razerGreen)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(model.sideKeysHeard.count) heard")
                    }
                }
            }
            if model.sideKeypadMock != nil {
                reportWarning("Pretend mouse: the keys 1 to 0, minus and equals are its side buttons.")
            }
            reportNote(Self.sideKeysPrivacy(inTable: model.report.map { SideKeys.verifiedModel(productID: $0.device.productID) != nil } ?? true))
        } else if let data = model.report?.sideKeys {
            card {
                VStack(alignment: .leading, spacing: 8) {
                    reportRow("Side buttons heard", Self.sideKeysHeardSummary(data), color: data.keys.isEmpty ? .secondary : .razerGreenText)
                    reportRow("Told from the keyboard", Self.sideKeysMatchSummary(data),
                              color: !data.keys.isEmpty && data.matched == data.mouseDowns ? .razerGreenText : .secondary)
                    if let problem = Self.sideKeysProblemText(data) {
                        Text(problem).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if model.offersSideKeysCheck { RerunButton("Try again") { model.startSideKeysCheck() } }
                }
            }
        } else {
            reportNote("This finds out whether MacRazer can tell your side buttons from your keyboard. Nothing on the mouse changes.")
            card {
                Text("Press Start, then press each side button once, in order. Then press Done.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            reportNote(Self.sideKeysPrivacy(inTable: model.report.map { SideKeys.verifiedModel(productID: $0.device.productID) != nil } ?? true))
        }
        if model.sideKeysPhase == .idle, let problem = model.sideKeysProblem { reportWarning(problem) }
    }

    /// What the part records. A mouse outside the table has every key it sends listed, and a
    /// keyboard sharing its receiver can show up as the mouse, so that one says so.
    nonisolated static func sideKeysPrivacy(inTable: Bool) -> String {
        inTable
            ? "MacRazer listens to the side buttons and times them against what macOS sees. It doesn't record anything you type on your keyboard."
            : "MacRazer listens to the side buttons and times them against what macOS sees. It notes which keys your mouse sends. A keyboard that shares the mouse's receiver can look like the mouse, so leave it alone until you press Done."
    }

    /// "1st", "2nd", "3rd", "4th", ... "11th", "12th", "13th", "21st".
    nonisolated static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    /// While it listens: "Listening…", "3 heard", or "3 of 12 heard" for a model with a row.
    nonisolated static func sideKeysCount(heard: Int, of total: Int?) -> String {
        guard heard > 0 else { return "Listening…" }
        return total.map { "\(heard) of \($0) heard" } ?? "\(heard) heard"
    }

    nonisolated static func sideKeysHeardSummary(_ data: DeviceReport.SideKeysData) -> String {
        if data.keys.isEmpty { return data.other.isEmpty ? "None" : "None that type keys" }
        if let model = data.model, model.inTable, let total = model.rowKeys, let heard = model.rowHeard {
            return "\(heard) of \(total)" + ((model.extra ?? 0) > 0 ? ", and \(model.extra ?? 0) other" : "")
        }
        return data.keys.count == 1 ? "1 key" : "\(data.keys.count) keys"
    }

    nonisolated static func sideKeysMatchSummary(_ data: DeviceReport.SideKeysData) -> String {
        guard !data.keys.isEmpty else { return "Nothing to check" }
        guard data.permissions.tap else { return "Couldn't check" }
        let downs = data.mouseDowns
        if data.matched == downs { return downs == 1 ? "Yes" : "Yes, all \(downs) presses" }
        return "\(data.matched) of \(downs) presses"
    }

    /// One line on what got in the way, or nil.
    nonisolated static func sideKeysProblemText(_ data: DeviceReport.SideKeysData) -> String? {
        if data.secureInput?.atStart == true || data.secureInput?.atEnd == true {
            return "A password field had the keyboard, so macOS kept the keys from MacRazer. That's in the report."
        }
        if !data.permissions.tap { return "MacRazer couldn't watch the keys macOS gets. That's in the report." }
        if data.keys.isEmpty, !data.other.isEmpty {
            return "Your side buttons send something other than keys. That's useful to know, and it's in the report."
        }
        if data.keys.isEmpty { return "Nothing came from the side buttons. If you pressed them, that's useful to know too." }
        return nil
    }

    /// The keypad memory part, as it was: hold the keypad's channel, then a stand-in key.
    @ViewBuilder private var keypadMemory: some View {
        switch model.sideKeypadPhase {
        case .seized, .listening:
            card {
                VStack(alignment: .leading, spacing: 10) {
                    pressRow(model.sideKeypadPhase == .seized ? "Press side button 1 once." : "Press side button 1 once more.",
                             done: model.sideKeypadHeard)
                    Text(model.sideKeypadHeard ? "Heard it. One moment…" : "Listening…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.sideKeypadHeard ? Color.razerGreenText : Color.secondary)
                }
            }
            if model.sideKeypadMock != nil {
                reportWarning("Pretend Naga: press 1 on your keyboard for side button 1.")
            }
            reportNote(model.sideKeypadPhase == .seized
                       ? "If a 1 gets typed somewhere, that's fine. It's part of what this finds out."
                       : "Button 1 types F16 to F19 for a moment. MacRazer puts it back straight after.")
        case .writing:
            reportRunning("Changing side button 1 for a moment…")
        case .restoring:
            reportRunning("Putting side button 1 back…")
        case .idle:
            if let data = model.report?.sideKeypad {
                card {
                    VStack(alignment: .leading, spacing: 8) {
                        reportRow("Holding the keypad", Self.sideKeypadSeizeSummary(data),
                                  color: data.seizedHeard == true && data.seizedReachedMac == false ? .razerGreenText : .secondary)
                        reportRow("Changing the button", Self.sideKeypadWriteSummary(data),
                                  color: data.standInHeard ? .razerGreenText : .secondary)
                        if let restored = data.restored {
                            reportRow("Put back", restored ? "Yes" : "Not yet", color: restored ? .razerGreenText : .batteryMid)
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text("Keypad memory").font(.system(size: 13, weight: .semibold))
                    tag("Changes, then puts back", color: .batteryMid)
                }
                reportNote("This finds out how MacRazer could remap your side keypad another way. It has two parts, and each asks you to press side button 1 once.")
                card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. MacRazer tries to take the keypad for itself. Nothing on the mouse changes.")
                        Text("2. MacRazer sets side button 1 to a spare key (F16 to F19) in the mouse's memory, listens while you press it, then puts it back and checks.")
                    }
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                reportNote("If MacRazer quits before putting it back, it puts it back the next time it runs with this mouse plugged in. Rather not? Just leave it out.")
                // Without the side buttons part, the footer's Start is this one.
                if model.report.map(DeviceTestSteps.offersSideKeysCheck) == true {
                    Button { model.startSideKeypadCheck() } label: { startLabel("Start the keypad check") }
                        .disabled(!model.offersSideKeypadCheck)
                }
            }
        }
        if model.sideKeypadPhase == .idle, let problem = model.sideKeypadProblem { reportWarning(problem) }
    }

    nonisolated static func sideKeypadSeizeSummary(_ data: DeviceReport.SideKeypadData) -> String {
        guard data.seizedHeard != nil else { return data.seize.isEmpty ? "No keypad channel" : "macOS said no" }
        switch (data.seizedHeard == true, data.seizedReachedMac) {
        case (true, false): return "Works"
        case (true, true): return "Heard, but the key still got through"
        case (true, nil): return "Heard"
        case (false, _): return "Nothing heard"
        }
    }

    nonisolated static func sideKeypadWriteSummary(_ data: DeviceReport.SideKeypadData) -> String {
        if data.entries.isEmpty { return "No button typing 1 found" }
        if !data.listened { return "The mouse didn't take it" }
        if data.standInHeard { return data.tapSaw.isEmpty ? "Works, macOS didn't see the key" : "Works" }
        return "No change heard"
    }

    private func pressRow(_ text: String, done: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.razerGreenText : .secondary)
                .accessibilityHidden(true)
            Text(text).font(.system(size: 13, weight: .semibold))
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "Heard" : "Not heard yet")
    }

    /// The answer to each press while the DPI button check listens.
    nonisolated static func dpiButtonPrompt(_ presses: DeviceReport.DpiButtonPresses) -> String {
        switch (presses.taps, presses.holds) {
        case (0, 0): return "Listening…"
        case (1, 0): return "Heard your tap. Now hold the button."
        case (_, 0): return "That came through as a tap. Keep the button down longer."
        case (0, _): return "Heard your hold. Now tap the button."
        default: return "Heard both. If your mouse has another DPI button, press that one too. Then press Done."
        }
    }

    nonisolated static func dpiButtonSummary(_ data: DeviceReport.DpiButtonData) -> String {
        guard data.listened else { return data.driverWrite == .unreadable ? "Mouse didn't answer" : "Mode not supported" }
        switch (data.presses.taps > 0, data.presses.holds > 0) {
        case (true, true): return "Tap and hold recorded"
        case (true, false): return "Tap recorded, no hold"
        case (false, true): return "Hold recorded, no tap"
        case (false, false): return "No press heard"
        }
    }

    nonisolated static func dpiButtonResult(_ data: DeviceReport.DpiButtonData) -> String {
        if data.driverWrite == .unreadable { return "Nothing was changed. Wake your mouse and try again, or press Next to go on." }
        if data.restored == false {
            return "MacRazer couldn't confirm your mouse is back in its normal mode. Switch the mouse off and on to be sure."
        }
        if data.driver?.linkDropped == true { return "Your mouse went off Bluetooth in that mode. That's useful to know, and it's in the report." }
        guard data.listened else { return "Your mouse didn't switch modes. That's useful to know, and it's in the report." }
        let back = "Your mouse is back in its normal mode."
        switch (data.presses.taps > 0, data.presses.holds > 0) {
        case (true, true): return back
        case (true, false): return back + " To record both, try again: tap the button once, then keep it down for two full seconds."
        case (false, true): return back + " To record both, try again: tap the button briefly, then hold it."
        case (false, false): return back + " You can try again. If it stays silent, that's useful to know too."
        }
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 12) {
            reportTitle("One permission first")
            reportNote("MacRazer needs Input Monitoring to read your mouse's battery, DPI and lighting. Without it, only the first step can run.")
            card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Input Monitoring").font(.system(size: 13, weight: .semibold))
                    if model.needsRelaunch {
                        Text("Access is granted, but macOS only applies it after MacRazer restarts. It will reopen this test for you.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Grant it in the prompt, or in System Settings if you turned it down before.")
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !model.needsRelaunch {
                Button("Open System Settings") { model.openSettings() }.buttonStyle(.link)
            }
        }
    }

    private var identify: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepTitle("Identify", changes: false)
            reportNote("What macOS reports, and which settings your mouse understands.")
            if model.running {
                reportRunning("Asking your mouse which settings it understands. This can take up to half a minute.")
            } else if let report = model.report {
                card {
                    VStack(spacing: 4) {
                        reportRow("Name", report.device.name)
                        reportRow("Product ID", String(format: "0x%04X", report.device.productID))
                        reportRow("Firmware", report.identify.data?.firmware ?? "Unknown")
                        reportRow("Interfaces", "\(report.device.interfaces.count)" + (report.device.controlInterface != nil ? ", control found" : ""))
                        reportRow("Command format", commandFormat(report.identify.data))
                    }
                }
                outcomeRow("Identify", report.identify.outcome)
                VStack(alignment: .leading, spacing: 4) {
                    Text("How is it connected right now?").font(.system(size: 12))
                    ChoiceButtons(selection: $model.connection, options: [
                        .init(value: .some(.cable), title: "Cable", icon: "cable.connector"),
                        .init(value: .some(.dongle), title: "Dongle", icon: "antenna.radiowaves.left.and.right"),
                        .init(value: nil, title: "Not sure", icon: "questionmark.circle"),
                    ])
                }
            }
        }
    }

    private func commandFormat(_ data: DeviceReport.IdentifyData?) -> String {
        guard let data, let id = data.standardId else { return "No format answered" }
        let answered = data.standardAttempts.filter(\.answered).map { String(format: "0x%02X", $0.id) }
        return String(format: "0x%02X", id) + (answered.count > 1 ? " (also \(answered.dropFirst().joined(separator: ", ")))" : "")
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.notOnMouse(.battery) != nil {
                reportTitle("Battery")
                notOnMouse("battery")
            } else {
                stepTitle("Battery", changes: false)
                reportNote("Reads the level and whether it's charging.")
                batteryBody
            }
        }
    }

    @ViewBuilder private var batteryBody: some View {
        if model.running {
            reportRunning("Reading the battery…")
        } else if let record = model.report?.battery {
            card {
                VStack(spacing: 4) {
                    reportRow("Battery", record.data?.percent.map { "\($0)%" } ?? "No answer")
                    reportRow("Charging", record.data?.charging.map { $0 ? "Yes" : "No" } ?? "No answer")
                }
            }
            outcomeRow("Battery", record.outcome)
            reportNote("Plug in the cable now and check again to see charging detected.")
            RerunButton("Check again") { Task { await model.runBattery() } }
        }
    }

    private var dpi: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepTitle("DPI", changes: true)
            reportNote("Sets a value about 50 away from yours, reads it back, then puts yours back.")
            if model.running {
                reportRunning("Testing DPI…")
            } else if let record = model.report?.dpi, record.data != nil || record.error != nil {
                card {
                    VStack(spacing: 4) {
                        reportRow("Yours", record.data?.original.map(String.init) ?? "No answer")
                        reportRow("Test, read back", "\(record.data?.test.map(String.init) ?? "–"), \(record.data?.readBack.map(String.init) ?? "–")")
                        reportRow("Put back", record.data?.restored == true ? "Yes" : "No", color: record.data?.restored == true ? .razerGreenText : .batteryMid)
                        if let stages = record.data?.stages { reportRow("Stages", stages.map(String.init).joined(separator: " · ")) }
                        if let max = record.data?.maxProbe { reportRow("Highest it kept", String(max)) }
                    }
                }
                outcomeRow("DPI", record.outcome)
            } else {
                Toggle(isOn: $model.maxProbe) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Also find the highest DPI").font(.system(size: 12))
                        Text("Asks for the maximum and records what the mouse keeps. Your pointer may jump for a moment.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    private var polling: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepTitle("Polling rate", changes: true)
            reportNote(model.testsFasterPolling
                       ? "Tries another rate and one above 1000 Hz, reads each back, then puts yours back."
                       : "Tries another rate, reads it back, then puts yours back.")
            if model.running {
                reportRunning("Testing the polling rate…")
            } else if let record = model.report?.polling, record.data != nil || record.error != nil {
                card {
                    VStack(spacing: 4) {
                        reportRow("Yours", record.data?.original.map { "\($0) Hz" } ?? "No answer")
                        reportRow("Test, read back", "\(record.data?.test.map { "\($0) Hz" } ?? "–"), \(record.data?.readBack.map { "\($0) Hz" } ?? "–")")
                        reportRow("Put back", record.data?.restored == true ? "Yes" : "No", color: record.data?.restored == true ? .razerGreenText : .batteryMid)
                    }
                }
                outcomeRow("Polling rate", record.outcome)
            }
        }
    }

    private var lighting: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.notOnMouse(.lighting) != nil {
                reportTitle("Lighting")
                notOnMouse("lights")
            } else {
                stepTitle("Lighting", changes: true)
                lightingBody
            }
        }
    }

    @ViewBuilder private var lightingBody: some View {
        if model.running {
            reportRunning(model.colourOnlyLighting ? "Watch your mouse: red for a moment…"
                          : model.fixedColorLighting ? "Watch your mouse: dark for a moment…" : "Watch your mouse: dark, then red…")
        } else if let record = model.report?.lighting, record.data != nil {
            if let data = record.data, data.anyShown {
                if data.dimShown { reportQuestion("Did the lights go dark for a moment?", $model.dimmed) }
                if data.redShown {
                    reportQuestion(data.dimShown ? "Then did they turn red?" : "Did the lights turn red for a moment?",
                                   $model.turnedRed)
                }
                reportNote(data.restored ? "Everything has been put back."
                           : record.error ?? "Something couldn't be put back. Check the lighting in the popover.")
            } else {
                outcomeRow("Lighting", record.outcome)
            }
        } else {
            reportNote(model.colourOnlyLighting
                       ? "Watch your mouse while this runs. Its lights turn red for three seconds, then go back to MacRazer's current lighting setting."
                       : model.fixedColorLighting
                       ? "Watch your mouse while this runs. Its lights go dark for three seconds, then come back to your brightness. If they are off, they come on first. This mouse has one fixed colour, so there is no colour check."
                       : "Watch your mouse while this runs. Its lights go dark for three seconds, then turn red for three seconds. If they are off, they come on first. Afterwards they go back to your brightness and to MacRazer's current lighting setting.")
        }
    }

    private var buttons: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepTitle("Side buttons", changes: false)
            reportNote(model.recordKeys
                ? "Press every extra button once. Only press the mouse's buttons now."
                : "Press every extra button once. Only this mouse is listened to.")
            if let warning = Self.softwareWarning(model.software) { reportWarning(warning) }
            if model.listening || model.recordKeys {
                card {
                    VStack(alignment: .leading, spacing: 6) {
                        let nothing = model.buttonsSeen.isEmpty && model.keysSeen.isEmpty
                        Text(nothing ? "Nothing yet" : "Seen so far")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        FlowLayout(spacing: 6) {
                            ForEach(model.buttonChips, id: \.self) { label in
                                chip(ButtonCapture.friendlyName(label), color: .razerGreen)
                            }
                            ForEach(model.keysSeen, id: \.self) { key in
                                chip(key.displayName + (key.postedBy.map { " (from \($0))" } ?? ""), color: .batteryMid)
                            }
                        }
                    }
                }
            }
            if model.listening {
                reportNote("Side keys that type numbers are normal on some models. That's useful to know too.")
            } else {
                reportWarning("MacRazer can't hear this mouse's buttons right now. Recording keys below may still catch them.")
            }
            unheardQuestion
            Toggle(isOn: $model.recordKeys) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also record keyboard keys").font(.system(size: 12))
                    Text("For side buttons set to type a shortcut, like Ctrl+C. This also hears your keyboard. So while it's on, press only the mouse's buttons. MacRazer keeps just each key and its modifiers, and only while this step is open. Turning it off clears them.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)
            if let problem = model.keyCaptureProblem {
                reportWarning(problem)
                Button("Open System Settings") { model.openSettings() }.buttonStyle(.link)
            }
        }
    }

    /// "Did every button you pressed show up?" (`ButtonsData.unheard`). Some buttons change
    /// the DPI or profile inside the mouse and send the Mac nothing, so only the person knows
    /// they pressed one.
    private var unheardQuestion: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Did every button you pressed show up here?").font(.system(size: 12))
            ChoiceButtons(selection: Binding<Int?>(
                get: { model.unheard.map { min($0, 1) } },
                set: { model.unheard = $0 == 0 ? 0 : max(model.unheard ?? 1, 1) }
            ), options: [
                .init(value: .some(0), title: "Yes", icon: "checkmark.circle"),
                .init(value: .some(1), title: "Some didn't", icon: "exclamationmark.circle"),
            ])
            if let count = model.unheard, count > 0 {
                Stepper(value: Binding(get: { count }, set: { model.unheard = $0 }), in: 1...24) {
                    Text("\(count) didn't show up").font(.system(size: 12))
                }
                reportNote("Some buttons change the DPI or profile inside the mouse and never tell the Mac. Knowing they're there helps us make them remappable.")
            }
        }
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.25)))
    }

    /// What the button step and Review say about software that can take the buttons, or nil
    /// when there is none.
    nonisolated static func softwareWarning(_ software: DeviceReport.SoftwareData) -> String? {
        let names = DeviceTestVerdict.names
        var lines: [String] = []
        if !software.razer.isEmpty {
            lines.append("Razer software is running: \(names(software.razer)). It can take over the side buttons, so MacRazer may not see them. Quit it and press the buttons again.")
        }
        if !software.mouseTaps.isEmpty {
            lines.append("\(names(software.mouseTaps)) also \(software.mouseTaps.count == 1 ? "watches" : "watch") mouse buttons and can catch them before MacRazer does.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    @ViewBuilder private var review: some View {
        if model.sendState == .sent, let report = model.finalReport(), let verdict = report.verdict {
            sent(report, verdict)
        } else {
            reviewForm
        }
    }

    private func sent(_ report: DeviceReport, _ verdict: DeviceTestVerdict) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            reportTitle("Thank you")
            card {
                Text(model.focus == nil ? verdict.thankYou(firmware: report.identify.data?.firmware)
                     : DeviceTestVerdict.focusedThankYou(verdict, leftOut: model.leftOut(verdict)))
                    .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            reportNote(report.replyEmail.map { "Your report is on its way to the maintainer, who can reply to \($0)." }
                 ?? "Your report is on its way to the maintainer.")
            // Only once the report is sent: the person has just helped, and the ask is the
            // footer's quiet button, not a banner. Before the test-again cards' next steps.
            reportNote(Self.tipLine(model.support))
            if report.device.connection == .bluetooth {
                card {
                    Text("Over its dongle or cable, MacRazer can run the full test. If your mouse has either, switch to it and run the test again from the menu.")
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let other = model.otherLink {
                card {
                    Text(other == .cable
                         ? "On its cable, this mouse is a different product to MacRazer, so it needs its own test. If you can, plug the cable in, unplug the dongle, and press Test again."
                         : "On its dongle, this mouse is a different product to MacRazer, so it needs its own test. If you can, unplug the cable, switch the mouse to its dongle, and press Test again.")
                        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var reviewForm: some View {
        let report = model.finalReport()
        return VStack(alignment: .leading, spacing: 10) {
            reportTitle("Review")
            reportNote(model.canSend
                ? "Send emails this report to the maintainer. You can also copy it, or open a GitHub issue and paste it in. Nothing leaves your Mac until you choose one."
                : "Copy the report, or open a GitHub issue and paste it in. Nothing leaves your Mac until you choose one.")
            if let report, let verdict = report.verdict {
                card {
                    VStack(spacing: 4) {
                        reportRow(report.device.name, String(format: "0x%04X", report.device.productID) + (report.identify.data?.firmware.map { ", \($0)" } ?? ""))
                        if !verdict.passed.isEmpty { reportRow("Worked", verdict.passed.joined(separator: ", "), color: .razerGreenText) }
                        if !verdict.failed.isEmpty { reportRow("Didn't work", verdict.failed.joined(separator: ", "), color: .batteryMid) }
                        if !verdict.notSupported.isEmpty { reportRow("Not on this mouse", verdict.notSupported.joined(separator: ", ")) }
                        let leftOut = model.leftOut(verdict)
                        if !leftOut.isEmpty { reportRow("Already verified", leftOut.joined(separator: ", ")) }
                        let skipped = verdict.skipped.filter { !leftOut.contains($0) }
                        if !skipped.isEmpty { reportRow("Skipped", skipped.joined(separator: ", ")) }
                        if let unheard = report.buttons.data?.unheard, unheard > 0 {
                            reportRow("Buttons not heard", "\(unheard)")
                        }
                        if let data = report.dpiButton {
                            reportRow("DPI button", Self.dpiButtonSummary(data))
                        }
                        if let keys = report.buttons.data?.keys {
                            reportRow(report.buttons.outcome == .passed || keys.isEmpty ? "Keys recorded" : "Keys only, no buttons",
                                      keys.isEmpty ? "None" : keys.map(\.displayName).joined(separator: ", "))
                        }
                    }
                }
                if let warning = report.software.flatMap(Self.softwareWarning) { reportWarning(warning) }
                reportNote("The report also names any Razer apps or apps that watch mouse buttons running on this Mac. With keys recorded, it names any app that sent one. Nothing else about your apps. A GitHub issue names only Razer's.")
                ClickableDisclosure("Show full report") {
                    ScrollView {
                        Text(DeviceReportOutput.json(report, forPublic: true))
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 110)
                }
                .font(.system(size: 11))
            }
            if model.testsDock {
                // The report names only the dock: the mouse on it answers under the dock's ID.
                TextField("Which mouse is on the dock? (optional)", text: Binding(
                    get: { model.dockMouse },
                    set: { model.dockMouse = String($0.prefix(DeviceTestModel.maxDockMouse)) }))
                    .inputBox()
            }
            TextField("Name or GitHub handle to credit (optional)", text: $model.credit)
                .inputBox()
            // Only Send carries it, so without the Worker there's nowhere for it to go.
            if model.canSend {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Your email, if you'd like a reply (optional)", text: $model.replyEmail)
                    .inputBox()
                if let problem = model.emailProblem {
                    reportWarning(problem)
                } else {
                    // Copy and the GitHub issue are public-facing, so they leave it out.
                    Text("Only Send includes it, and only the maintainer sees it.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            }
            VStack(alignment: .trailing, spacing: 2) {
                TextEditor(text: Binding(get: { model.comment },
                                         set: { model.comment = String($0.prefix(model.commentLimit)) }))
                    .editorBox(placeholder: "Comments or feedback (optional)", isEmpty: model.comment.isEmpty)
                // Verbatim: a localized number would print 2000 as "2.000" in some regions.
                Text(verbatim: "\(model.comment.count) / \(model.commentLimit)")
                    .font(.system(size: 10))
                    .foregroundStyle(model.comment.count > model.commentLimit ? Color.batteryMid : .secondary)
                // The dock field grew after the comment was written: say what gets cut.
                if model.comment.count > model.commentLimit {
                    Text("The end of your comment won't fit with the dock's mouse and will be cut.")
                        .font(.system(size: 10)).foregroundStyle(Color.batteryMid)
                }
            }
            if model.copied { reportNote("Copied.") }
            if model.issueOpened { reportNote("The full report is on your clipboard. Paste it into the issue before you submit it.") }
            switch model.sendState {
            case .sending: reportRunning("Sending…")
            case .failed(let outcome):
                reportSendFailure(Self.sendFailure(outcome), mail: ProjectLinks.mail(
                    subject: "MacRazer device report" + (report.map { ": \($0.device.name)" } ?? "")))
            case .idle, .sent: EmptyView()
            }
        }
    }

    /// The thank-you screen's line for the tip button. A mouse MacRazer can't control yet
    /// isn't saving anyone a trip to Windows, so its line says what a tip does instead.
    static func tipLine(_ support: RazerDevices.LinkSupport) -> String {
        support == .unknown
            ? "MacRazer is free and built in spare time. Tips help it learn more mice like yours."
            : "MacRazer is free. If it saves you a trip to Windows, a tip keeps it going."
    }

    /// What the report windows say when Send fails, ending with how to reach us by email
    /// instead. `emailHint` is that ending, as each window puts it.
    /// `offersGitHub` is whether the window has an Open GitHub issue button to point to.
    static func sendFailure(_ outcome: DeviceReportSender.Outcome,
                            emailHint: String = "press Copy and email the report to \(ProjectLinks.contactEmail)",
                            offersGitHub: Bool = true) -> String {
        switch outcome {
        case .tooMany:
            return "Your report wasn't sent: there have been too many from here today. Try again tomorrow, or \(emailHint)."
        case .refused where offersGitHub:
            return "Your report wasn't sent: the report server didn't accept it. Open a GitHub issue, or \(emailHint)."
        case .refused:
            return "Your report wasn't sent: the report server didn't accept it. You can still \(emailHint)."
        case .unavailable, .sent:
            return "Your report wasn't sent: the report server couldn't be reached. Check your internet connection and try again, or \(emailHint)."
        }
    }

    // MARK: Footer

    /// Large buttons, unless a screen's row doesn't fit at that size. The longest row is the
    /// start screen of a partly supported mouse that also offers the Bluetooth test.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            footerRow.controlSize(.large)
            footerRow.controlSize(.regular)
        }
    }

    @ViewBuilder private var footerRow: some View {
        HStack {
            switch model.stage {
            case .intro where model.support == .full && model.checkup:
                Button("Cancel", action: onClose)
                Spacer()
                Button { model.start() } label: { startLabel("Start") }.keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
                    .disabled(model.running)
            case .intro where model.support == .full:
                Button("Test anyway") { model.start() }.disabled(model.running)
                Spacer()
                // A verified mouse on Bluetooth: "Test anyway" can only say to switch links, so
                // the Bluetooth test is offered here too.
                if model.offersBluetoothTest {
                    Button("Bluetooth test") { model.startBluetooth() }.disabled(model.running)
                }
                Button("Close", action: onClose).keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
            case .intro where model.bluetoothTestFirst:
                // The mouse is on Bluetooth: the USB test would only stop and say so.
                Button("Cancel", action: onClose)
                Spacer()
                Button("Bluetooth test") { model.startBluetooth() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(RazerProminentButtonStyle()).disabled(model.running)
            case .intro:
                Button("Cancel", action: onClose)
                Spacer()
                if model.offersBluetoothTest {
                    Button("Bluetooth test") { model.startBluetooth() }.disabled(model.running)
                }
                if case .partly = model.support {
                    Button("Full test") { model.start() }.disabled(model.running)
                    Button("Test what's missing") { model.start(missingOnly: true) }
                        .keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
                        .disabled(model.running)
                } else {
                    Button { model.start() } label: { startLabel("Start") }.keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
                        .disabled(model.running)
                }
            case .permission:
                Button("Continue without it") { model.continueWithoutAccess() }
                Spacer()
                if model.needsRelaunch {
                    Button("Quit and reopen") { model.relaunchAndResume() }.keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
                } else {
                    Button("Grant access") { model.grantAccess() }.keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
                }
            case .bluetooth:
                Spacer()
                Button { model.next() } label: { nextLabel("Next") }.disabled(model.running || !model.lightingAnswered)
                    .keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
            case .review where model.sendState == .sent:
                // The next step the screen asks for comes first.
                if model.otherLink != nil { RerunButton("Test again", compact: true) { model.testAgain() } }
                Link(destination: ProjectLinks.tip(from: .deviceTest)) {
                    Label {
                        Text("Leave a tip")
                    } icon: {
                        // Multicolor: a bordered button tints a plain symbol with its label color.
                        Image(systemName: "heart.fill").symbolRenderingMode(.multicolor)
                            .foregroundStyle(Color(nsColor: .systemRed))
                    }
                }
                .buttonStyle(.bordered)
                .help("Opens MacRazer's Ko-fi page in your browser")
                Spacer()
                Button("Done", action: onClose).keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
            case .review:
                Button("Copy") { model.copyReport() }
                Button("Open GitHub issue") { model.openGitHubIssue() }
                Spacer()
                Button("Done", action: onClose)
                // Green as the screen's main action, but no default shortcut: Return in the email
                // or credit field would send the report before the comment is written, and it
                // can't be sent twice.
                if model.canSend {
                    Button("Send") { model.send() }
                        .buttonStyle(RazerProminentButtonStyle())
                        .disabled(model.sendState == .sending || model.emailProblem != nil)
                }
            default:
                Button("Back") { model.back() }.disabled(model.running || model.stage == .identify)
                Spacer()
                if let index = model.visibleSteps.firstIndex(of: model.stage) {
                    Text("Step \(index + 1) of \(model.visibleSteps.count - 1)")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                stepButtons
            }
        }
    }

    /// Run and Skip for steps that change something and haven't run yet; Next otherwise.
    @ViewBuilder private var stepButtons: some View {
        switch model.stage {
        case .dpi where model.report?.dpi.data == nil && model.report?.dpi.error == nil:
            Button("Skip") { skip() }.disabled(model.running)
            Button { runCurrentStep() } label: { startLabel("Run") }.disabled(model.running).keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
        case .polling where model.report?.polling.data == nil && model.report?.polling.error == nil:
            Button("Skip") { skip() }.disabled(model.running)
            Button { runCurrentStep() } label: { startLabel("Run") }.disabled(model.running).keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
        case .lighting where model.report?.lighting.data == nil && model.notOnMouse(.lighting) == nil:
            Button("Skip") { skip() }.disabled(model.running)
            Button { runCurrentStep() } label: { startLabel("Run") }.disabled(model.running).keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
        case .dpiButton where model.dpiButtonRunning:
            // No Return shortcut: what the DPI button sends could be one. Green once there's
            // nothing left to press.
            if model.dpiButtonPresses.both {
                Button("Done") { model.finishDpiButtonListening() }.buttonStyle(RazerProminentButtonStyle())
                    .disabled(!model.dpiButtonListening)
            } else {
                Button("Done") { model.finishDpiButtonListening() }.disabled(!model.dpiButtonListening)
            }
        case .dpiButton where model.report?.dpiButton == nil:
            Button("Skip") { model.next() }.disabled(model.running)
            Button { model.startDpiButtonCheck() } label: { startLabel("Start") }.disabled(!model.offersDpiButtonCheck)
                .keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
        case .sideKeypad where model.sideKeypadPhase == .seized || model.sideKeypadPhase == .listening:
            // No Return shortcut: the side buttons type keys.
            Button("Done") { model.finishSideKeypadListening() }
        case .sideKeypad where model.sideKeysPhase == .listening:
            // No Return shortcut here either.
            Button("Done") { model.finishSideKeysCheck() }.buttonStyle(RazerProminentButtonStyle())
        case .sideKeypad where model.report.map(DeviceTestSteps.offersSideKeysCheck) == true && model.report?.sideKeys == nil:
            Button("Skip") { model.next() }.disabled(model.running)
            Button { model.startSideKeysCheck() } label: { startLabel("Start") }.disabled(!model.offersSideKeysCheck)
                .buttonStyle(RazerProminentButtonStyle())
        case .sideKeypad where model.report.map(DeviceTestSteps.offersSideKeysCheck) != true && model.report?.sideKeypad == nil:
            Button("Skip") { model.next() }.disabled(model.running)
            Button { model.startSideKeypadCheck() } label: { startLabel("Start") }.disabled(!model.offersSideKeypadCheck)
                .buttonStyle(RazerProminentButtonStyle())
        case .buttons:
            // No Return shortcut while keys are recorded: the Return that pressed Next would
            // land in the report as a key, and a side button set to Return would skip ahead.
            Button { model.next() } label: { nextLabel(model.buttonsSeen.isEmpty && model.keysSeen.isEmpty ? "Skip" : "Next") }
                .keyboardShortcut(model.recordKeys ? nil : .defaultAction).buttonStyle(RazerProminentButtonStyle())
        default:
            Button { model.next() } label: { nextLabel("Next") }
                .disabled(model.running || model.report == nil || (model.stage == .lighting && !model.lightingAnswered))
                .keyboardShortcut(.defaultAction).buttonStyle(RazerProminentButtonStyle())
        }
    }

    // MARK: Pieces

    /// A green footer button that starts something: a play icon before the title.
    private func startLabel(_ title: String) -> some View {
        Label(title, systemImage: "play.fill")
    }

    /// A green footer button that moves on: the title, then a chevron.
    private func nextLabel(_ title: String) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
        }
    }

    /// A step for something the mouse doesn't have: it says so, and Next moves on.
    private func notOnMouse(_ what: String) -> some View {
        reportNote("Your \(model.deviceName) has no \(what), so there's nothing to test here. Click Next to go on.")
    }

    private func stepTitle(_ text: String, changes: Bool) -> some View {
        HStack(spacing: 8) {
            reportTitle(text)
            tag(changes ? "Changes, then puts back" : "Reads only", color: changes ? .batteryMid : .razerGreenText)
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
    }

    private func outcomeRow(_ label: String, _ outcome: DeviceReport.Outcome) -> some View {
        let (text, color): (String, Color) = {
            switch outcome {
            case .passed: return ("Works", .razerGreenText)
            case .failed: return ("Didn't work", .batteryMid)
            case .notSupported: return ("Not on this mouse", .secondary)
            case .skipped: return ("Skipped", .secondary)
            }
        }()
        return reportRow(label, text, color: color)
    }

}
