// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Combine
import IOKit.hid

/// Drives the device test window: which screen is showing, running each step on the mouse
/// through `MouseController`, and building the report as it goes.
///
/// The steps themselves live in `DeviceTestSteps` and are tested there. This decides only
/// when they run: Identify and Battery read and run by themselves; DPI, polling and lighting
/// change things, so they wait for Run and can be skipped without touching the mouse.
@MainActor
final class DeviceTestModel: ObservableObject {
    enum Stage: Int, Comparable {
        case intro, permission, bluetooth, dpiButton, identify, battery, dpi, polling, lighting, buttons, sideKeypad, review
        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    /// The stages the progress bar counts.
    static let steps: [Stage] = [.identify, .battery, .dpi, .polling, .lighting, .buttons, .sideKeypad, .review]

    enum Answer: Equatable {
        case yes, no, unsure
        var asBool: Bool? {
            switch self {
            case .yes: return true
            case .no: return false
            case .unsure: return nil
            }
        }
    }

    /// Why the test can't start at all.
    enum Blocker: Equatable {
        case noMouse
        case bluetoothOnly(String)
        /// Plugged in, but another app holds it exclusively (#139).
        case heldByAnotherApp
    }

    /// When a relaunch for Input Monitoring was asked for, so the test window reopens after
    /// it. A date rather than a flag: a relaunch that fails doesn't terminate, and a flag left
    /// behind would open the test on some unrelated launch days later.
    nonisolated static let resumeKey = "deviceTest.resumeAfterRelaunch"
    nonisolated static let resumeWindow: TimeInterval = 120

    /// Whether this launch is the relaunch the test asked for. Clears the request either way.
    nonisolated static func takeResumeRequest(_ defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let asked = defaults.object(forKey: resumeKey) as? Date
        defaults.removeObject(forKey: resumeKey)
        guard let asked else { return false }
        return now.timeIntervalSince(asked) >= 0 && now.timeIntervalSince(asked) < resumeWindow
    }

    @Published private(set) var stage: Stage = .intro
    @Published private(set) var running = false {
        didSet {
            guard !running else { return }
            let waiting = idleWaiters
            idleWaiters = []
            waiting.forEach { $0() }
        }
    }
    private var idleWaiters: [() -> Void] = []

    /// Runs `body` once no step is running: now, or when the current one finishes. Quit waits
    /// on this, because a step may have the mouse dark, red or at a test DPI until it ends.
    func whenIdle(_ body: @escaping () -> Void) {
        if running { idleWaiters.append(body) } else { body() }
    }
    @Published private(set) var report: DeviceReport?
    @Published private(set) var blocker: Blocker? {
        // Only on the intro, the one screen that offers it: Start clears the blocker on its way
        // out, and that shouldn't cost two device listings.
        didSet { if stage == .intro, blocker != oldValue { refreshBluetoothOffer() } }
    }
    @Published private(set) var needsRelaunch = false
    @Published var connection: DeviceReport.Connection? {
        didSet { report?.device.connection = connection }
    }
    @Published var maxProbe = false
    @Published var dimmed: Answer? { didSet { foldLightingAnswers() } }
    @Published var turnedRed: Answer? { didSet { foldLightingAnswers() } }
    @Published private(set) var buttonsSeen: [String] = []
    /// What the step shows, one chip per input (`ButtonCapture.chip`). Like `buttonsSeen`,
    /// but a tilting wheel gets a chip per direction.
    @Published private(set) var buttonChips: [String] = []
    /// Whether the button step could open the mouse to listen. False means it can't hear
    /// presses (no Input Monitoring, or the mouse went away), and the step says so.
    @Published private(set) var listening = false
    /// The button step's opt-in: also record ordinary key presses, for side buttons set on
    /// the mouse (or by software) to send keys. It hears the keyboard too, so it starts off
    /// on every run, and turning it off clears what it recorded.
    @Published var recordKeys = false {
        didSet { if recordKeys != oldValue { updateKeyCapture() } }
    }
    @Published private(set) var keysSeen: [DeviceReport.KeyPress] = []
    /// Why recording keys couldn't start, for the step to show.
    @Published private(set) var keyCaptureProblem: String?
    /// Razer's software and other button-grabbing apps, as the button step or Review last saw.
    @Published private(set) var software = DeviceReport.SoftwareData()
    /// Razer's software running as the window opened, for the intro's warning. It can block
    /// every write the test makes, so it's worth quitting before Start, not just at the buttons.
    @Published private(set) var razerSoftware: [String] = []

    /// Looks for Razer's software off the main thread, for the intro. On each opening of the
    /// window: the person may have quit it since.
    func lookForRazerSoftware() {
        guard previewPID == nil else { return }
        let started = generation
        DispatchQueue.global(qos: .utility).async {
            let found = RemapSoftware.razerProcesses()
            Task { @MainActor [weak self] in
                guard let self, self.generation == started, self.razerSoftware != found else { return }
                self.razerSoftware = found
            }
        }
    }
    /// The run is the Bluetooth test, whose steps are its own screen, the DPI button, then the button step.
    @Published private(set) var bluetoothRun = false
    /// The Bluetooth test's DPI and lighting checks ran (`startBluetoothChecks`), so its
    /// screen asks the lighting questions instead of offering them.
    @Published private(set) var bluetoothChecksRan = false
    /// Why the last try at the checks couldn't reach the mouse, shown with the offer to try
    /// again. Nil once they ran, or before any try.
    @Published private(set) var bluetoothChecksProblem: String?
    /// The colour a mouse had before it went off Bluetooth in the red check, for the next run to
    /// put back. Kept across tests, and only used for the mouse it came from.
    private var owedColour: (pid: Int, name: String, colour: RGB)?
    /// The DPI button check is going on now (DeviceTestDpiButton.swift).
    @Published private(set) var dpiButtonRunning = false
    /// It's listening: time to press. Before and after that, it's talking to the mouse.
    @Published private(set) var dpiButtonListening = false
    /// What it has heard so far, so the screen answers each press.
    @Published private(set) var dpiButtonPresses = DeviceReport.DpiButtonPresses()
    /// Why the last try at it got nowhere, shown with the offer to try again.
    @Published private(set) var dpiButtonProblem: String?
    /// Signalled to end the listening early: Done, or the window closing.
    private var dpiButtonStop = DispatchSemaphore(value: 0)
    @Published var comment = ""
    /// Which mouse sits on the dock or mat under test. Its PID is the dock's, so the report
    /// can't tell otherwise. Sent as the first line of the comment.
    @Published var dockMouse = ""
    @Published var credit = ""
    @Published var replyEmail = ""
    @Published private(set) var copied = false
    @Published private(set) var issueOpened = false

    enum SendState: Equatable {
        case idle, sending, sent
        case failed(DeviceReportSender.Outcome)
    }
    @Published private(set) var sendState = SendState.idle
    /// Bumped by `reset`, so a Send still in flight when the window closes can't land on the
    /// next test.
    private var generation = 0

    let controller: MouseController
    private let permissions: PermissionsModel
    private var capture: ButtonCapture?
    /// The button step's answer to "Did every button you pressed show up?": 0 for yes, else
    /// how many didn't. Nil until answered (`ButtonsData.unheard`).
    @Published var unheard: Int?
    /// The button step's timeline so far (`ButtonsData.events`), and when the step opened.
    private var buttonEvents: [DeviceReport.ButtonEvent] = []
    private var buttonStepOpened = Date()
    /// Reads DPI and the active slot twice a second while the button step is open, on a
    /// cable or dongle.
    private var stateWatch: Task<Void, Never>?
    /// Whether this visit to the step keeps a timeline (`watchesState(bluetooth:listening:)`).
    private var watchesState = false
    private var keyCapture: KeystrokeCapture?
    private var keyLog = KeystrokeLog()
    private var standardId: UInt8 = 0x1F
    private var matrixId: UInt8 = 0x1F
    /// A known model's per-command ids, used as the app's own traffic would.
    private var overrides: [UInt16: UInt8] = [:]
    /// The steps write to the mouse's active onboard slot (`RazerDevices.testsInActiveSlot`).
    private var activeSlot = false
    private var lightSweep: [DeviceProbe.LEDAnswer]?
    private var sessionOpen = false
    /// The Bluetooth test is reading, which `endSession` waits for.
    private var bluetoothRunning = false

    /// Where Send goes, or nil in a build without the Worker, which hides Send and the reply
    /// address that only Send would carry. Copy and the GitHub issue work either way.
    let reportEndpoint: URL?

    init(controller: MouseController, permissions: PermissionsModel,
         reportEndpoint: URL? = WorkerEndpoint.deviceReports) {
        self.controller = controller
        self.permissions = permissions
        self.reportEndpoint = reportEndpoint
        // A mouse that wakes on its dongle, or connects over Bluetooth, plugs nothing in: the
        // intro's Bluetooth offer is worked out again when the open mouse changes.
        controllerWatch = controller.$connected.combineLatest(controller.$deviceIsBluetooth)
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.stage == .intro else { return }
                    self.refreshBluetoothOffer()
                }
            }
    }
    private var controllerWatch: AnyCancellable?

    var canSend: Bool { reportEndpoint != nil }

    static var inputMonitoringGranted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    /// How far the registry already supports the connected link. Decides which intro shows.
    typealias Support = RazerDevices.LinkSupport

    var support: Support {
        pinned?.support ?? testedPID.map { RazerDevices.support(pid: $0) } ?? .unknown
    }

    /// What this link still needs that only a test on another link can confirm
    /// (`RazerDevices.LinkAsk.elsewhere`): over Bluetooth, the settings it would have to set.
    /// From the pinned run when there is one, like `support` and `linksToTest`.
    var onlyOtherLinksConfirm: [RazerFeature] {
        pinned?.elsewhere ?? testedPID.map { RazerDevices.ask(pid: $0).elsewhere } ?? []
    }

    /// Opened from the check-up ask (`CheckupPolicy`): a fully supported mouse's intro invites
    /// the test instead of saying there's nothing to check. Cleared when the window closes.
    @Published var checkup = false

    /// Whether the connected model is already on the verified list. Decides the window title.
    var isKnownSupported: Bool { support == .full }
    /// The connected mouse's other links still worth a report, for the intro.
    var linksToTest: [RazerDevices.LinkToTest] {
        pinned?.links ?? testedPID.map { RazerDevices.linksToTest(besides: $0) } ?? []
    }
    /// What no report has shown working on this link yet: everything for a model not on record.
    var missingFeatures: [RazerFeature] {
        if let pinned { return pinned.missing }
        guard let pid = testedPID, let unverified = RazerDevices.unverified(pid: pid) else { return RazerFeature.allCases }
        return unverified
    }
    /// Skipping this step leaves out data the registry still lacks, so Skip asks first.
    var skipNeedsConfirming: Bool { DeviceTestFlow.skipNeedsConfirming(stage, missing: missingFeatures) }
    /// What the registry said when this run began. The online support list can land mid-run
    /// (`SupportList`), and the title, the intro and what Skip asks shouldn't change under it.
    /// Nil at the intro, which follows the registry as it stands.
    private var pinned: Pinned?
    private struct Pinned {
        let support: Support
        let links: [RazerDevices.LinkToTest]
        let missing: [RazerFeature]
        let elsewhere: [RazerFeature]
    }

    private func pin() {
        pinned = nil
        pinned = Pinned(support: support, links: linksToTest, missing: missingFeatures,
                        elsewhere: onlyOtherLinksConfirm)
    }

    #if DEBUG
    /// `pin()`, which `begin()` calls, for the test that a run keeps what it started with.
    func pinForTesting() { pin() }
    #endif

    /// Set only by `loadPreview`, to render each intro without a device.
    private var previewPID: Int?
    /// The mouse the registry is asked about: the preview's, else the connected one.
    private var testedPID: Int? { previewPID ?? controller.deviceID }
    /// The steps this run is limited to, or nil for the full test. Set by "Test what's missing".
    @Published private(set) var focus: [RazerFeature]?
    /// The screens this run passes over: a focused run's, the DPI button's on a mouse that can't
    /// have it, and the side keypad's on a mouse without one.
    var skippedStages: Set<Stage> {
        var skipped = DeviceTestFlow.skipped(focus: focus)
        // Counted until the reads say whether the mouse can have it.
        if report.map(DeviceTestSteps.offersDpiButtonCheck) == false { skipped.insert(.dpiButton) }
        if !offersSideKeypadStage { skipped.insert(.sideKeypad) }
        return skipped
    }

    /// Whether the run shows the side keypad screen: before Identify, by the connected model,
    /// so the step count doesn't change once it has run. Its side buttons part also comes for
    /// a mouse whose button step heard a key from the mouse itself, which adds the step then.
    var offersSideKeypadStage: Bool {
        if let report { return DeviceTestSteps.offersSideKeypadCheck(report) || DeviceTestSteps.offersSideKeysCheck(report) }
        return testedPID.map(RazerDevices.hasSideKeypad(pid:)) ?? false
    }
    /// The stages the progress bar and the step count show for this run.
    var visibleSteps: [Stage] {
        (bluetoothRun ? [.bluetooth, .dpiButton, .buttons, .sideKeypad, .review] : Self.steps).filter { !skippedStages.contains($0) }
    }
    /// What a step left out of a focused run records, so the report doesn't read as if the
    /// person skipped it.
    static let alreadyVerified = "Already verified on this mouse, so this run left it out."
    /// What a step records for something the mouse doesn't have (`RazerDeviceInfo.notOnMouse`).
    nonisolated static func notOnMouseNote(_ feature: RazerFeature) -> String {
        feature == .battery ? "This mouse has no battery, so the test left it out."
            : "This mouse has no lights, so the test left it out."
    }

    /// What the identified mouse doesn't have, for this run: the registry's `notOnMouse`, less
    /// anything the mouse itself contradicts. Set once identify is done.
    @Published private(set) var lacking: Set<RazerFeature> = []

    /// The feature behind `stage`, when the identified mouse doesn't have it. That step then
    /// says so and offers Next instead of running.
    func notOnMouse(_ stage: Stage) -> RazerFeature? {
        lacking.first { DeviceTestFlow.stage(for: $0) == stage }
    }

    /// The registry's `notOnMouse` for `pid`, less what the identify sweep contradicts: an LED
    /// group that answered brightness means the mouse has lights after all, so the lighting
    /// step runs and its report is what corrects the row.
    nonisolated static func lacking(pid: Int, sweep: [DeviceProbe.LEDAnswer]?) -> Set<RazerFeature> {
        var lacking = RazerDevices.notOnMouse(pid: pid)
        if sweep?.contains(where: { (try? $0.result.get()) != nil }) == true { lacking.remove(.lighting) }
        return lacking
    }
    var deviceName: String { report?.device.name ?? controller.deviceName ?? "your mouse" }

    // MARK: - Other devices

    /// Every device plugged in that could be the mouse, when there's more than one. The intro
    /// asks to unplug all but one: the test runs on whichever selection opens, and with a dock
    /// next to its own dongle that may not be the one meant. Empty with one or none.
    @Published private(set) var devices: [HIDDeviceSelection.Candidate] = []

    /// Lists the devices again: when the intro shows, and on a plug event.
    func refreshDevices() {
        let found = HIDDevice.mouseCandidates()
        let shown = found.count > 1 ? found : []
        // Not `index`: it points into an IOHID set whose order changes between listings.
        func same(_ a: [HIDDeviceSelection.Candidate], _ b: [HIDDeviceSelection.Candidate]) -> Bool {
            a.map(\.key) == b.map(\.key) && a.map(\.name) == b.map(\.name)
        }
        if !same(shown, devices) { devices = shown }
    }

    /// A Razer device was plugged in or unplugged. Lists them again if the intro is showing.
    func devicesMayHaveChanged() {
        if stage == .intro { refreshDevices(); refreshBluetoothOffer() }
    }

    /// The devices as the hint names them: each by its name, with the link the registry knows
    /// it by when two share a name, and a number when that doesn't tell them apart either.
    nonisolated static func deviceLabels(_ devices: [HIDDeviceSelection.Candidate]) -> [String] {
        func repeated(_ names: [String]) -> Set<String> {
            Set(Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys)
        }
        let sameName = repeated(devices.map(\.name))
        let linked = devices.map { device -> String in
            guard sameName.contains(device.name),
                  let link = RazerDevices.connection(pid: device.key.pid) else { return device.name }
            return "\(RazerDevices.modelName(device.name)) (\(link.label))"
        }
        let stillSame = repeated(linked)
        var seen: [String: Int] = [:]
        return linked.map { label in
            guard stillSame.contains(label) else { return label }
            seen[label, default: 0] += 1
            return "\(label) \(seen[label]!)"
        }
    }

    /// The intro's hint with more than one device plugged in. `testing` is the device the app
    /// has open, which the test runs on.
    nonisolated static func unplugHint(_ devices: [HIDDeviceSelection.Candidate], testing: String?) -> String {
        let names = deviceLabels(devices)
        let list = names.count == 2 ? "\(names[0]) and \(names[1])"
            : names.dropLast().joined(separator: ", ") + ", and " + (names.last ?? "")
        var hint = "More than one Razer device that could be a mouse is plugged in: \(list). For an accurate test, unplug all but the one you want to test."
        if let testing { hint += " The test will run on \(testing)." }
        return hint
    }

    /// A dock or charging mat that passes commands to the mouse on it. Its product ID is the
    /// dock's whatever mouse is on it, so the review asks which one. A Mamba is never one:
    /// the Mamba HyperFlux and the Mamba Wireless on its dock ("Razer Mamba Dock") each
    /// report as the one mouse they carry, so there is nothing to ask.
    nonisolated static func isDock(name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.contains("mamba") else { return false }
        return lower.contains("dock") || lower.contains("hyperflux")
    }
    var testsDock: Bool { report.map { Self.isDock(name: $0.device.name) } ?? false }

    /// How long the dock field may be.
    nonisolated static let maxDockMouse = 64

    /// How long the comment may be: the report's cap, less the dock line that goes ahead of it.
    var commentLimit: Int { Self.commentLimit(dockMouse: testsDock ? dockMouse : nil) }
    nonisolated static func commentLimit(dockMouse: String?) -> Int {
        guard let line = dockLine(dockMouse) else { return DeviceReportOutput.maxComment }
        return DeviceReportOutput.maxComment - line.count - 2
    }

    /// "Mouse on the dock: …", or nil with nothing filled in.
    nonisolated static func dockLine(_ dockMouse: String?) -> String? {
        DeviceReportOutput.cleaned(dockMouse ?? "", max: maxDockMouse, units: maxDockMouse * 4, singleLine: true)
            .map { "Mouse on the dock: \($0)" }
    }

    /// The comment as the report carries it, cleaned and capped: the dock's mouse first, then
    /// the comment, cut to what's left of both caps so the dock line is never what's dropped.
    nonisolated static func reportComment(_ comment: String, dockMouse: String?) -> String? {
        guard let line = dockLine(dockMouse) else {
            return DeviceReportOutput.cleaned(comment, max: DeviceReportOutput.maxComment,
                                              units: DeviceReportOutput.maxCommentUnits, singleLine: false)
        }
        let rest = DeviceReportOutput.cleaned(comment, max: DeviceReportOutput.maxComment - line.count - 2,
                                              units: DeviceReportOutput.maxCommentUnits - line.utf16.count - 2,
                                              singleLine: false)
        return rest.map { line + "\n\n" + $0 } ?? line
    }
    var emailProblem: String? { DeviceReportOutput.emailProblem(replyEmail) }

    // MARK: - Starting

    /// A Razer mouse is plugged in by cable or dongle. A mouse, not just the vendor id: with
    /// only a Razer keyboard attached, the test would otherwise run on it. See `razerMice`.
    static var razerMousePresent: Bool { !HIDDevice.razerMice().isEmpty }

    /// Why there's no mouse for the test: on Bluetooth, or not connected at all.
    private static func unavailable() -> Blocker {
        HIDDevice.bluetoothRazerMouse().map { .bluetoothOnly($0.name) } ?? .noMouse
    }

    /// `missingOnly` limits the run to what the registry hasn't seen working on this link.
    func start(missingOnly: Bool = false) {
        // A window closed mid-step and reopened: that step is still finishing on the device.
        guard !running else { return }
        // Start is the user asking, so a mouse macOS refused earlier is tried again.
        HIDOpenGate.shared.userLooked()
        blocker = nil
        bluetoothRun = false
        bluetoothChecksRan = false
        bluetoothChecksProblem = nil
        if missingOnly, case .partly(_, let missing) = support { focus = missing } else { focus = nil }
        // A mouse on Bluetooth with the dongle still plugged in gets this far. Identify finds
        // that out on the device queue, which knows the link for certain.
        guard Self.razerMousePresent else {
            blocker = Self.unavailable()
            return
        }
        guard Self.inputMonitoringGranted else {
            stage = .permission
            return
        }
        begin()
    }

    func grantAccess() {
        permissions.grantInputMonitoring()
        if Self.inputMonitoringGranted { begin() }
    }

    /// Called when the window comes back to the front: the person may have just granted it in
    /// System Settings.
    func recheckAccess() {
        // Back from quitting Synapse, say: the intro's warning should go with it.
        if stage == .intro { refreshBluetoothOffer(); refreshDevices(); lookForRazerSoftware() }
        if stage == .permission, !needsRelaunch, Self.inputMonitoringGranted { begin() }
    }

    func openSettings() { permissions.openInputMonitoringSettings() }

    /// macOS applies a fresh Input Monitoring grant to device access only after a relaunch.
    func relaunchAndResume() {
        UserDefaults.standard.set(Date(), forKey: Self.resumeKey)
        permissions.relaunch()
    }

    /// Without Input Monitoring only what macOS lists for anyone can be reported: the product
    /// ID, name and interfaces. Still the first thing needed to add a mouse.
    func continueWithoutAccess() {
        // Nothing more will touch the mouse, so the app's own reads can resume now.
        endSession()
        // Nothing ran, so no step was left out as already verified.
        focus = nil
        let (interfaces, control) = HIDDevice.interfaceSummaries(vendorId: Razer.vendorId)
        let product = control.map { interfaces[$0] } ?? interfaces.first
        let pid = product?.productID ?? 0
        report = Self.emptyReport(pid: pid, name: product?.product ?? "Razer mouse",
                                  interfaces: interfaces, control: control,
                                  identify: .init(outcome: .skipped, error: "Input Monitoring wasn't granted."))
        // Known without reading anything, so it holds here too.
        lacking = Self.lacking(pid: pid, sweep: nil)
        if var marked = report { Self.markNotOnMouse(&marked, lacking: lacking); report = marked }
        stage = .review
        noteSoftware()
    }

    private func begin() {
        needsRelaunch = false
        if !sessionOpen {
            controller.beginDeviceTest()
            sessionOpen = true
        }
        pin()
        stage = .identify
        Task { await runIdentify() }
    }

    /// How the intro offers the Bluetooth test.
    enum BluetoothOffer: Equatable {
        /// No Razer mouse on Bluetooth, or something else blocks the test.
        case none
        /// A Razer mouse is on Bluetooth while another answers by cable or dongle: a second
        /// button beside the full test.
        case alongside
        /// The mouse to test is on Bluetooth: the main action. `usbPlugged` is a Razer
        /// mouse's dongle or cable still plugged in. The Bluetooth test reads over
        /// CoreBluetooth by the mouse's Bluetooth name, so it runs with them in.
        case main(name: String, usbPlugged: Bool)
    }

    /// Works out the offer. Pure, so each case is tested without devices.
    /// - bluetoothMouse: the Razer mouse macOS has on Bluetooth (`HIDDevice.bluetoothRazerMouse`).
    /// - usbPlugged: any Razer mouse interface on USB, a dongle with its mouse away included.
    /// - usbAnswering: MacRazer has a mouse open over cable or dongle and it answers.
    nonisolated static func bluetoothOffer(bluetoothMouse: String?, usbPlugged: Bool, usbAnswering: Bool,
                                           blocker: Blocker?) -> BluetoothOffer {
        guard let name = bluetoothMouse else { return .none }
        switch blocker {
        case .bluetoothOnly?: return .main(name: name, usbPlugged: usbPlugged)
        case .noMouse?, .heldByAnotherApp?: return .none
        case nil: return usbAnswering ? .alongside : .main(name: name, usbPlugged: usbPlugged)
        }
    }

    /// Stored, not computed: working it out lists devices, and the footer reads it on every
    /// redraw.
    @Published private(set) var bluetoothOffer: BluetoothOffer = .none

    /// Whether to offer the Bluetooth test at all.
    var offersBluetoothTest: Bool { bluetoothOffer != .none }

    /// Works `bluetoothOffer` out again: when the blocker changes, each time the window comes
    /// to the front, and when a device comes or goes, so pulling a dongle out or connecting the
    /// mouse over Bluetooth shows at once.
    func refreshBluetoothOffer() {
        let offer = Self.bluetoothOffer(
            bluetoothMouse: HIDDevice.bluetoothRazerMouse()?.name, usbPlugged: Self.razerMousePresent,
            usbAnswering: controller.connected && !controller.deviceIsBluetooth, blocker: blocker)
        if offer != bluetoothOffer { bluetoothOffer = offer }
    }

    /// The intro leads with the Bluetooth test: the mouse to test is on Bluetooth, where the
    /// full test can't run. Not on a fully supported mouse, whose intro has its own buttons.
    var bluetoothTestFirst: Bool {
        if case .main = bluetoothOffer { return support != .full }
        return false
    }

    /// Whether the popover's "Test it over Bluetooth" may start the Bluetooth test itself:
    /// only from the start screen, never over a test the window is already running.
    nonisolated static func startsBluetoothDirectly(stage: Stage, running: Bool) -> Bool {
        stage == .intro && !running
    }

    /// The window was closed and opened again while a step it started is still running (the
    /// Bluetooth test can take half a minute): Start waits for it, so the intro says so.
    var finishingEarlierTest: Bool { stage == .intro && running }

    /// The shorter test for a mouse on Bluetooth (`DeviceTestSteps.bluetoothTest`): reads,
    /// then the DPI and lighting checks if the person asks for them (`startBluetoothChecks`).
    /// Needs no Input Monitoring: nothing goes through IOHID but the interface list.
    /// `preferring` names the mouse to test when more than one Razer mouse is on Bluetooth,
    /// as the popover's notice does for the one MacRazer can't control.
    func startBluetooth(preferring name: String? = nil) {
        guard !running else { return }
        bluetoothChecksRan = false
        bluetoothChecksProblem = nil
        dpiButtonProblem = nil
        guard let mouse = HIDDevice.bluetoothRazerMouse(preferring: name) else {
            blocker = Self.unavailable()
            return
        }
        blocker = nil
        if !sessionOpen {
            // Pauses the app's own reads, Bluetooth ones included, while the test runs.
            controller.beginDeviceTest()
            sessionOpen = true
        }
        pin()
        bluetoothRun = true
        stage = .bluetooth
        Task { await runBluetooth(name: mouse.name) }
    }

    private func runBluetooth(name: String) async {
        running = true
        bluetoothRunning = true
        defer { running = false }
        await controller.releaseBluetoothForDeviceTest()
        let result = await Task.detached {
            if DpiButtonLeftover.name() == name { Self.recoverLeftover(name) }
            return DeviceTestSteps.bluetoothTest(name: name)
        }.value
        bluetoothRunning = false
        // Closed and reset while it ran: the result is for a window that has moved on.
        if stage == .bluetooth { report = result }
        // Nothing more touches the mouse unless the person asks for the checks, which open a
        // session of their own.
        endSession()
    }

    nonisolated static let droppedNote = "Your mouse went off Bluetooth during the checks. Its DPI or lights may not be back yet. Check them, then try again."

    /// The Bluetooth test's reads found something its checks can change.
    var offersBluetoothChecks: Bool {
        stage == .bluetooth && !running && !bluetoothChecksRan
            && report.map(DeviceTestSteps.offersBluetoothChecks) == true
    }

    /// The checks can run again, for someone who looked away while the lights changed.
    var offersBluetoothChecksAgain: Bool {
        stage == .bluetooth && !running && bluetoothChecksRan && report.map(Self.canRepeatBluetoothChecks) == true
    }

    /// Only once everything was put back: the checks return the mouse to what they find, so
    /// after a failed restore a second run would keep the test's own values.
    nonisolated static func canRepeatBluetoothChecks(_ report: DeviceReport) -> Bool {
        // No test DPI: nothing was written, so there was nothing to put back.
        let dpiBack = report.dpi.data.map { $0.test == nil || $0.restored } ?? true
        return dpiBack && report.lighting.data?.restored != false
    }

    nonisolated static func withoutBluetoothChecks(_ report: DeviceReport) -> DeviceReport {
        var report = report
        report.dpi = .init()
        report.lighting = .init()
        report.verdict = report.currentVerdict()
        return report
    }

    /// The DPI and lighting checks over Bluetooth (`DeviceTestSteps.bluetoothChecks`), on the
    /// person's word: they write to the mouse, and the lights need watching.
    func startBluetoothChecks() {
        guard offersBluetoothChecks || offersBluetoothChecksAgain, let report else { return }
        let name = report.device.name
        let pid = report.device.productID
        let stagesAnswered = DeviceTestSteps.stagesAnswered(report)
        if !sessionOpen {
            controller.beginDeviceTest()
            sessionOpen = true
        }
        // Now, not once the task starts: a second click before then would start a second run.
        running = true
        bluetoothChecksRan = true
        bluetoothChecksProblem = nil
        // An earlier run's results go: if this one can't reach the mouse, its questions are off
        // the screen and their missing answers would hold up Next.
        self.report = Self.withoutBluetoothChecks(report)
        dimmed = nil
        turnedRed = nil
        Task { await runBluetoothChecks(name: name, pid: pid, stagesAnswered: stagesAnswered) }
    }

    private func runBluetoothChecks(name: String, pid: Int, stagesAnswered: Bool) async {
        running = true
        bluetoothRunning = true
        defer { running = false }
        await controller.releaseBluetoothForDeviceTest()
        let owed = owedColour.flatMap { $0.pid == pid && $0.name == name ? $0.colour : nil }
        let result = await Task.detached {
            DeviceTestSteps.bluetoothChecks(name: name, pid: pid, stagesAnswered: stagesAnswered, owedColour: owed)
        }.value
        switch result {
        case .ran: if owed != nil { owedColour = nil }
        case .dropped(let colour?): owedColour = (pid, name, colour)
        case .dropped(nil), .unreached: break
        }
        bluetoothRunning = false
        if stage == .bluetooth, report != nil {
            switch result {
            case .ran(let dpi, let lighting):
                report?.dpi = dpi
                report?.lighting = lighting
                report?.verdict = report?.currentVerdict()
            case .unreached(let problem):
                // Nothing was asked, so the report keeps what the reads found, and the offer
                // comes back to try again.
                bluetoothChecksRan = false
                bluetoothChecksProblem = "The checks couldn't reach your mouse, so nothing was changed. " + problem
            case .dropped:
                // Answers that stopped partway say nothing about the mouse: kept out of the
                // report, and offered again.
                bluetoothChecksRan = false
                bluetoothChecksProblem = Self.droppedNote
            }
        }
        endSession()
    }

    // MARK: - The DPI button over Bluetooth

    /// Whether the check can start: it hasn't run, or may run again. Its screen comes after the
    /// DPI and lighting checks, so a link this costs can't take their results with it.
    var offersDpiButtonCheck: Bool {
        stage == .dpiButton && !running && report.map(DeviceTestSteps.offersDpiButtonCheck) == true
            && report?.dpiButton?.canRepeat != false
    }

    nonisolated static let dpiButtonNeedsAccess = "MacRazer needs Input Monitoring to hear the buttons. Allow it in System Settings, then reopen MacRazer and run the Bluetooth test again."
    nonisolated static let dpiButtonNotHeard = "MacRazer couldn't listen to your mouse, so nothing was changed. If you just allowed Input Monitoring, reopen MacRazer and run the Bluetooth test again."

    func startDpiButtonCheck() {
        guard offersDpiButtonCheck, let report else { return }
        dpiButtonProblem = nil
        guard Self.inputMonitoringGranted else {
            permissions.grantInputMonitoring()
            dpiButtonProblem = Self.dpiButtonNeedsAccess
            return
        }
        // Listening before anything is written: driver mode with no way to hear is no use.
        let stop = DispatchSemaphore(value: 0)
        let recorder = DpiButtonRecorder(onPresses: { [weak self] presses in
            Task { @MainActor in
                // Not an earlier check's, or an older count that arrives late.
                guard let self, self.dpiButtonStop === stop,
                      presses.taps + presses.holds > self.dpiButtonPresses.taps + self.dpiButtonPresses.holds else { return }
                self.dpiButtonPresses = presses
            }
        })
        let capture = DpiButtonCapture()
        guard capture.start(vendorID: report.device.vendorID, productID: report.device.productID, recorder: recorder) else {
            dpiButtonProblem = Self.dpiButtonNotHeard
            return
        }
        if !sessionOpen {
            controller.beginDeviceTest()
            sessionOpen = true
        }
        dpiButtonStop = stop
        dpiButtonRunning = true
        dpiButtonPresses = .init()
        dpiButtonListening = false
        running = true
        bluetoothRunning = true
        Task { await runDpiButton(name: report.device.name, pid: report.device.productID, recorder: recorder, capture: capture) }
    }

    /// Done: stop listening now rather than when the time is up.
    func finishDpiButtonListening() { dpiButtonStop.signal() }

    private func runDpiButton(name: String, pid: Int, recorder: DpiButtonRecorder, capture: DpiButtonCapture) async {
        await controller.releaseBluetoothForDeviceTest()
        let stop = dpiButtonStop
        // `MouseController` looks after the mode of a mouse with private keys.
        let keepsLeftover = RazerDevices.dpiButtonPrivateKeys(pid: pid) == nil
        let wait: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.dpiButtonListening = true }
            _ = stop.wait(timeout: .now() + DeviceTestSteps.dpiButtonSeconds)
            Task { @MainActor in self?.dpiButtonListening = false }
        }
        let (data, error) = await Task.detached { () -> (DeviceReport.DpiButtonData?, String?) in
            let (result, error, dropped) = BluetoothProbe.check(hidName: name, onUnsolicited: recorder.heardOverService) {
                DeviceTestSteps.dpiButtonDriver($0, recorder: recorder, beforeWrite: {
                    if keepsLeftover { DpiButtonLeftover.mark(name) }
                }, wait: wait)
            }
            guard var result else { return (nil, error) }
            result.phase.linkDropped = dropped
            let data = DeviceReport.DpiButtonData(driver: result.phase, driverWrite: result.write, restored: result.restored)
            if keepsLeftover, let restored = result.restored {
                if restored { DpiButtonLeftover.clear() } else { DpiButtonLeftover.mark(name) }
            }
            return (data, nil)
        }.value
        capture.stop()
        bluetoothRunning = false
        running = false
        dpiButtonRunning = false
        dpiButtonListening = false
        // Closed and reset while it ran: the result is for a window that has moved on.
        if stage == .dpiButton, report != nil {
            if let data {
                let kept = data.following(report?.dpiButton)
                if data.driverWrite == .unreadable, kept.driverWrite != .unreadable {
                    dpiButtonProblem = "This time your mouse didn't answer, so nothing was changed. Wake it and try again."
                }
                report?.dpiButton = kept
            } else {
                dpiButtonProblem = "MacRazer couldn't reach your mouse, so nothing was changed. " + (error ?? "")
            }
        }
        endSession()
    }

    /// Puts back normal mode on a mouse an earlier run may have left in driver mode. Blocks.
    nonisolated private static func recoverLeftover(_ name: String) {
        if BluetoothProbe.check(hidName: name, DeviceTestSteps.recoverNormalMode).result == true { DpiButtonLeftover.clear() }
    }

    /// At launch: MacRazer quit or crashed while a mouse was in driver mode for the check. The
    /// app's own connection is closed for it, as for a test: with both open, the probe's reads
    /// go unanswered. A mouse that isn't connected is left for the next launch or Bluetooth test.
    func recoverLeftoverMode() {
        guard !running, !sessionOpen, let name = DpiButtonLeftover.name(),
              HIDDevice.bluetoothRazerMice().contains(where: { $0.name == name }) else { return }
        controller.beginDeviceTest()
        sessionOpen = true
        running = true
        bluetoothRunning = true
        Task {
            await controller.releaseBluetoothForDeviceTest()
            await Task.detached { Self.recoverLeftover(name) }.value
            bluetoothRunning = false
            running = false
            endSession()
        }
    }

    // MARK: - Side keypad

    enum SideKeypadPhase: Equatable { case idle, seized, writing, listening, restoring }

    @Published private(set) var sideKeypadPhase: SideKeypadPhase = .idle
    /// Side button 1 was heard in the part now asking for it.
    @Published private(set) var sideKeypadHeard = false
    @Published private(set) var sideKeypadProblem: String?
    /// What the mouse sent during the write part, each once, in order.
    private var sideKeypadLabels: [String] = []
    private var sideKeypadTapSaw: Set<String> = []
    private var sideKeypadReachedMac = false
    /// Done, for the part now listening.
    private var sideKeypadStop = false
    /// The window closed: no more listening, but whatever was written is still put back.
    private var sideKeypadCancelled = false
    /// Counts keypad runs, so one the window closed on can't touch a later test's report.
    private var sideKeypadRun = 0
    /// Waits for the mouse to come back on USB, to put back entries a quit left written.
    private var sideKeypadLeftoverWatch: AnyCancellable?
    /// Debug builds only: a pretend Naga for trying the check by hand (`SideKeypadMock`).
    let sideKeypadMock = SideKeypadMock.fromEnvironment
    private var leftoverDefaults: UserDefaults { sideKeypadMock?.defaults ?? .standard }
    /// A put-back from `recoverSideKeypadLeftover` is under way.
    private var sideKeypadRecovering = false

    var offersSideKeypadCheck: Bool {
        stage == .sideKeypad && !running && !sideKeypadRecovering && report.map(DeviceTestSteps.offersSideKeypadCheck) == true
    }

    nonisolated static let sideKeypadNotPutBack = "MacRazer couldn't put side button 1 back yet. It tries again the next time this mouse is plugged in while MacRazer runs. Until then the button may type F16 to F19."

    func startSideKeypadCheck() {
        guard offersSideKeypadCheck, let report else { return }
        sideKeypadProblem = nil
        if sideKeypadMock != nil {
            running = true
            sideKeypadCancelled = false
            sideKeypadRun += 1
            Task { await runSideKeypad(vendorID: report.device.vendorID, pid: report.device.productID) }
            return
        }
        guard Self.inputMonitoringGranted else {
            permissions.grantInputMonitoring()
            sideKeypadProblem = "MacRazer needs Input Monitoring to hear the side buttons. Allow it in System Settings, then reopen MacRazer and run the test again."
            return
        }
        if !sessionOpen {
            controller.beginDeviceTest()
            sessionOpen = true
        }
        running = true
        sideKeypadCancelled = false
        sideKeypadRun += 1
        Task { await runSideKeypad(vendorID: report.device.vendorID, pid: report.device.productID) }
    }

    /// Done: stop listening for this part now.
    func finishSideKeypadListening() { sideKeypadStop = true }

    /// Until side button 1 is heard, Done, the window closes, or `seconds` pass.
    private func waitForSideKeypadPress(seconds: Double, heard: () -> Bool) async {
        sideKeypadStop = false
        let end = Date().addingTimeInterval(seconds)
        // idle: only while the keypad check asks for a press; ends on the press, Done, the
        // window closing or `seconds`, whichever comes first.
        while !sideKeypadStop, !sideKeypadCancelled, !heard(), Date() < end {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // A moment for a key that got through to reach the tap too.
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    private func runSideKeypad(vendorID: Int, pid: Int) async {
        let run = sideKeypadRun
        var data = DeviceReport.SideKeypadData()

        // Part 1: hold the keypad's own channel. Nothing on the mouse changes.
        sideKeypadHeard = false
        if let mock = sideKeypadMock {
            data.seize = mock.seizeResults
            if mock.seizeWorks {
                sideKeypadPhase = .seized
                let monitor = SideKeypadMock.presses { [weak self] in self?.sideKeypadHeard = true }
                await waitForSideKeypadPress(seconds: 15) { sideKeypadHeard }
                if let monitor { NSEvent.removeMonitor(monitor) }
                data.seizedHeard = sideKeypadHeard
                data.seizedReachedMac = false
            }
        }
        let seize = SideKeypadSeize { [weak self] _ in Task { @MainActor in self?.sideKeypadHeard = true } }
        if sideKeypadMock == nil { data.seize = seize.start(vendorID: vendorID, productID: pid) }
        if seize.holding {
            sideKeypadReachedMac = false
            let tap = KeystrokeCapture { [weak self] event in
                // Only the 1 key, so typing on the keyboard meanwhile doesn't count. Never which key.
                MainActor.assumeIsolated { if case .keyDown(0x12, _, _, _) = event { self?.sideKeypadReachedMac = true } }
            }
            let tapping = tap.start() == .started
            sideKeypadPhase = .seized
            await waitForSideKeypadPress(seconds: 15) { sideKeypadHeard }
            seize.stop()
            tap.stop()
            data.seizedHeard = sideKeypadHeard
            data.seizedReachedMac = tapping ? sideKeypadReachedMac : nil
        }

        // Part 2: a stand-in key in the mouse's own table, then put back.
        if !sideKeypadCancelled {
            sideKeypadPhase = .writing
            // A suite name, not the defaults object, crosses to the io queue.
            let suite = sideKeypadMock?.defaultsSuite
            let written = await sideKeypadStep { device in
                DeviceTestSteps.writeSideKeypad(device) { entries, slot in
                    SideKeypadLeftover.mark(.init(productID: pid, slot: slot, entries: entries),
                                            defaults: suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard)
                }
            }
            data.slot = written?.slot.map(Int.init)
            data.entries = written?.entries ?? []
            if data.entries.contains(where: \.written) {
                sideKeypadHeard = false
                sideKeypadLabels = []
                sideKeypadTapSaw = []
                let standIns = Set(data.entries.map(\.standInLabel))
                let listening: Bool
                let stopListening: () -> Void
                if let mock = sideKeypadMock {
                    // The pretend mouse sends what its table holds, and a stand-in reaches the tap.
                    let monitor = SideKeypadMock.presses { [weak self] in
                        guard let self, let label = mock.pressLabel() else { return }
                        self.sideKeypadSaw(label)
                        if standIns.contains(label) { self.sideKeypadTapSaw.insert(label) }
                    }
                    listening = true
                    stopListening = { if let monitor { NSEvent.removeMonitor(monitor) } }
                } else {
                    let capture = ButtonCapture { [weak self] label, _ in
                        Task { @MainActor in self?.sideKeypadSaw(label) }
                    }
                    let tap = KeystrokeCapture { [weak self] event in
                        MainActor.assumeIsolated {
                            guard case let .keyDown(code, _, _, _) = event,
                                  let index = DeviceTestSteps.standInKeyCodes.firstIndex(of: code) else { return }
                            self?.sideKeypadTapSaw.insert(String(format: "07:%02x", DeviceTestSteps.standInKeys[index]))
                        }
                    }
                    listening = capture.start(vendorID: vendorID, productID: pid)
                    _ = tap.start()
                    stopListening = { capture.stop(); tap.stop() }
                }
                if listening, !sideKeypadCancelled {
                    sideKeypadPhase = .listening
                    await waitForSideKeypadPress(seconds: 20) { sideKeypadLabels.contains(where: standIns.contains) }
                }
                stopListening()
                data.heard = Array(sideKeypadLabels.prefix(DeviceTestSteps.maxSideKeypadHeard))
                data.tapSaw = sideKeypadTapSaw.sorted()
            }
            if !data.entries.isEmpty {
                sideKeypadPhase = .restoring
                let restored = await restoreSideKeypad(slot: SideButtonReset.usbSlot(written?.slot), entries: data.entries)
                for index in data.entries.indices {
                    data.entries[index].restored = restored?[UInt8(data.entries[index].id)] ?? false
                }
                data.restored = data.entries.allSatisfy { $0.restored == true }
            }
        }

        // Something wasn't put back: try again as soon as the mouse is on USB, in this run of the app.
        if data.restored == false { recoverSideKeypadLeftover() }
        sideKeypadPhase = .idle
        guard !sideKeypadCancelled, run == sideKeypadRun, report != nil else {
            // The window closed while it ran: the session it held ends now, unless a new test owns it.
            if stage == .intro {
                running = false
                endSession()
            }
            return
        }
        running = false
        report?.sideKeypad = data
        if data.restored == false { sideKeypadProblem = Self.sideKeypadNotPutBack }
    }

    private func sideKeypadSaw(_ label: String) {
        guard !sideKeypadLabels.contains(label) else { return }
        sideKeypadLabels.append(label)
        if sideKeypadPhase == .listening { sideKeypadHeard = true }
    }

    /// Puts the entries back, per entry whether each reads back as before. Clears the leftover
    /// once every one does. Nil when the mouse couldn't be reached.
    private func restoreSideKeypad(slot: UInt8, entries: [DeviceReport.SideKeypadEntry]) async -> [UInt8: Bool]? {
        let originals = entries.map { SideKeypadLeftover.Entry(id: UInt8($0.id), original: $0.original.map(UInt8.init)) }
        let standIns = Dictionary(uniqueKeysWithValues: entries.map { (UInt8($0.id), UInt8($0.standIn)) })
        let restored = await sideKeypadStep { device in
            DeviceTestSteps.restoreSideKeypad(device, slot: slot, entries: originals, standIns: standIns)
        }
        if originals.allSatisfy({ restored?[$0.id] == true }) { SideKeypadLeftover.clear(defaults: leftoverDefaults) }
        return restored
    }

    /// A keypad step on the mouse under test, or on the pretend one. Nil when the mouse
    /// couldn't be reached.
    private func sideKeypadStep<T: Sendable>(_ body: @escaping @Sendable (RazerTransport) -> T) async -> T? {
        if let mock = sideKeypadMock { return await mock.run(body) }
        return try? await controller.runDeviceTestStep { body($0) }
    }

    /// Debug builds only: the pretend Naga's keypad screen, with the steps before it done.
    func loadMockNaga() {
        guard let mock = sideKeypadMock, !running else { return }
        loadPreview(.sideKeypad, pid: mock.testedProductID, ranSteps: true)
        if mock.scenario == .v2 { loadPreviewBluetooth() }
        listening = false
        report?.sideKeypad = nil
        report?.sideKeys = nil
        sideKeypadProblem = nil
        sideKeysProblem = nil
    }

    /// At launch: MacRazer quit or crashed while the keypad check had entries written. Puts
    /// them back as soon as that mouse is on USB, now or later in this run of the app.
    /// Also after a check in this run that couldn't put them back. The watch stays until they
    /// are back: it fires on a connect, a link change, or `running` ending, never on a timer.
    func recoverSideKeypadLeftover() {
        // The pretend Naga's leftover is never put back on a real mouse.
        guard sideKeypadMock == nil, SideKeypadLeftover.record() != nil, sideKeypadLeftoverWatch == nil else { return }
        sideKeypadLeftoverWatch = controller.$deviceID.combineLatest(controller.$deviceIsBluetooth, $running)
            .receive(on: RunLoop.main)
            .sink { [weak self] pid, bluetooth, running in
                guard let self, !self.sideKeypadRecovering, let record = SideKeypadLeftover.record() else { return }
                guard pid == record.productID, !bluetooth, !running else { return }
                self.sideKeypadRecovering = true
                // An open test window already holds the session: borrow it.
                let opened = !self.sessionOpen
                if opened {
                    self.controller.beginDeviceTest()
                    self.sessionOpen = true
                }
                Task {
                    let restored = try? await self.controller.runDeviceTestStep { device in
                        DeviceTestSteps.restoreSideKeypad(device, slot: record.slot, entries: record.entries, standIns: [:])
                    }
                    if record.entries.allSatisfy({ restored?[$0.id] == true }) {
                        SideKeypadLeftover.clear()
                        self.sideKeypadLeftoverWatch = nil
                    }
                    self.sideKeypadRecovering = false
                    // Unless a test began meanwhile, which then owns the session.
                    if opened, self.stage == .intro, !self.running { self.endSession() }
                }
            }
    }

    // MARK: - Side buttons

    enum SideKeysPhase: Equatable { case idle, listening }

    @Published private(set) var sideKeysPhase: SideKeysPhase = .idle
    /// The keys the mouse sent so far, as keyboard page usages, in the order first heard. The
    /// screen shows one chip each, by order, not by what it types.
    @Published private(set) var sideKeysHeard: [Int] = []
    @Published private(set) var sideKeysProblem: String?
    /// Done, for the side buttons part.
    private var sideKeysStop = false
    /// Counts side buttons runs, so one the window closed on can't touch a later test's report.
    private var sideKeysRun = 0

    var offersSideKeysCheck: Bool {
        stage == .sideKeypad && !running && report.map(DeviceTestSteps.offersSideKeysCheck) == true
    }

    nonisolated static let sideKeysNeedInputMonitoring = "MacRazer needs Input Monitoring to hear the side buttons. Allow it in System Settings, then reopen MacRazer and run the test again."
    nonisolated static let sideKeysCouldNotOpen = "MacRazer couldn't open your mouse to listen. Reopen MacRazer and run the test again."

    func startSideKeysCheck() {
        guard offersSideKeysCheck, let report else { return }
        sideKeysProblem = nil
        if sideKeypadMock == nil, !Self.inputMonitoringGranted {
            permissions.grantInputMonitoring()
            sideKeysProblem = Self.sideKeysNeedInputMonitoring
            // In the report too, so a check that couldn't run reads as that, not as skipped.
            var data = DeviceReport.SideKeysData()
            data.permissions.accessibility = AXIsProcessTrusted()
            self.report?.sideKeys = data
            return
        }
        // Here, not in the task: a Done or a quit before the task starts must still count.
        sideKeysStop = false
        running = true
        sideKeysRun += 1
        // The run number now, not when the task starts: a reset in between must end it.
        let run = sideKeysRun
        // Side button mappings hold off until this run ends (`ButtonRemapper.deviceTestRunning`).
        controller.sideKeysCheckStarted(run: run)
        Task { await runSideKeys(report.device, run: run) }
    }

    /// Done: stop listening to the side buttons now.
    func finishSideKeysCheck() { sideKeysStop = true }

    private func runSideKeys(_ device: DeviceReport.Device, run: Int) async {
        sideKeysHeard = []
        // A verified table link: only its own keys are timed. Any other key is the mouse's too
        // (its memory set to another key, or a keyboard paired to the same dongle), and is
        // only counted, and the tap never looks at it.
        let recorder = SideKeyCheckRecorder(grows: SideKeys.verifiedModel(productID: device.productID) == nil)
        var data = DeviceReport.SideKeysData()
        data.permissions.inputMonitoring = Self.inputMonitoringGranted
        data.permissions.accessibility = AXIsProcessTrusted()
        data.secureInput = .init(atStart: SideKeyTestTap.secureInputOn, atEnd: false)
        // A verified table link counts only its row's keys, as the report lists only those.
        let row = SideKeys.verifiedModel(productID: device.productID)
        let heard: @Sendable (SideKeyEdge) -> Void = { [weak self] edge in
            guard edge.page == kHIDPage_KeyboardOrKeypad, edge.isDown, !edge.repeated,
                  SideKeys.keyCode(usage: edge.usage) != nil,
                  row.map({ $0.key(usage: edge.usage) != nil }) ?? true else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.sideKeysRun == run, self.sideKeysPhase == .listening,
                          !self.sideKeysHeard.contains(edge.usage), self.sideKeysHeard.count < SideKeyTiming.maxKeys else { return }
                    self.sideKeysHeard.append(edge.usage)
                }
            }
        }
        let listener = SideKeyListener()
        let tap = SideKeyTestTap(recorder: recorder)
        var monitor: Any?
        if let mock = sideKeypadMock {
            data.permissions = .init(inputMonitoring: true, accessibility: true, listener: true, tap: true)
            monitor = mock.sideKeyPresses(recorder) { heard($0) }
        } else {
            data.permissions.listener = listener.start(
                vendorID: device.vendorID, productID: device.productID, scope: .everything,
                onEdge: { edge in recorder.edge(edge); heard(edge) }, onDevice: recorder.device)
            data.permissions.tap = data.permissions.listener && tap.start()
        }
        let started = MachTime.nowNanoseconds()
        if data.permissions.listener {
            sideKeysPhase = .listening
            let end = Date().addingTimeInterval(DeviceTestSteps.sideKeysSeconds)
            // idle: only while the side buttons part waits for presses; ends on Done, the window
            // closing or `sideKeysSeconds`, whichever comes first.
            while !sideKeysStop, run == sideKeysRun, Date() < end {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            data.ended = Date() < end ? .done : .timeout
            // A moment for the last release to reach both.
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        tap.stop()
        listener.stop()
        if let monitor { NSEvent.removeMonitor(monitor) }
        sideKeysPhase = .idle
        controller.sideKeysCheckEnded(run: run)
        guard run == sideKeysRun, stage == .sideKeypad, report != nil else {
            // The window closed while it listened. Unless a new test began meanwhile.
            if stage == .intro { running = false }
            return
        }
        running = false
        guard data.permissions.listener else {
            sideKeysProblem = Self.sideKeysCouldNotOpen
            data.secureInput?.atEnd = SideKeyTestTap.secureInputOn
            report?.sideKeys = data
            return
        }
        let snapshot = recorder.snapshot
        var result = SideKeyTiming.result(edges: snapshot.edges, taps: snapshot.taps, channels: snapshot.channels,
                                          interfaces: device.interfaces, productID: device.productID)
        result.permissions = data.permissions
        result.secureInput = data.secureInput
        result.secureInput?.atEnd = SideKeyTestTap.secureInputOn
        result.ended = data.ended
        result.seconds = Int((MachTime.nowNanoseconds() - started) / 1_000_000_000)
        report?.sideKeys = result
    }

    // MARK: - Steps

    private struct IdentifyResult: Sendable {
        let pid: Int
        let name: String
        let record: DeviceReport.StepRecord<DeviceReport.IdentifyData>
        let sweep: [DeviceProbe.LEDAnswer]?
        let capabilities: DeviceReport.CapabilitiesData?
        let interfaces: [DeviceProbe.Interface]
        let control: Int?
    }

    private func runIdentify() async {
        running = true
        defer { running = false }
        do {
            let result = try await controller.runDeviceTestStep { device -> IdentifyResult in
                let info = RazerDevices.info(pid: device.productID)
                let (record, sweep) = DeviceTestSteps.identifyMouse(device, registry: info)
                let capabilities = DeviceTestSteps.capabilities(device, identify: record, registry: info)
                let (interfaces, control) = HIDDevice.interfaceSummaries(vendorId: Razer.vendorId, opened: device)
                return IdentifyResult(pid: device.productID, name: device.productName, record: record,
                                      sweep: sweep, capabilities: capabilities, interfaces: interfaces, control: control)
            }
            if Self.heldByAnotherApp(result.record.error, result.record.exchanges) { return stopHeldByAnotherApp() }
            let info = RazerDevices.info(pid: result.pid)
            report = Self.emptyReport(pid: result.pid, name: result.name, interfaces: result.interfaces,
                                      control: result.control, identify: result.record)
            report?.registry = info.map(DeviceReport.Registry.init)
            report?.capabilities = result.capabilities
            (standardId, matrixId) = DeviceTestSteps.chosenIds(result.record, registry: info)
            overrides = info?.transactionOverrides ?? [:]
            activeSlot = RazerDevices.testsInActiveSlot.contains(result.pid)
            lightSweep = result.sweep
            if let focus {
                for feature in RazerFeature.allCases where !focus.contains(feature) {
                    leaveOut(feature)
                }
            }
            // After the focus: what the mouse lacks is "not on this mouse", not "already verified".
            lacking = Self.lacking(pid: result.pid, sweep: result.sweep)
            if var marked = report { Self.markNotOnMouse(&marked, lacking: lacking); report = marked }
            // Known models say how they connect; only an unknown one needs asking.
            switch info?.connection {
            case .wired?: connection = .cable
            case .wirelessDongle?: connection = .dongle
            default: break
            }
        } catch {
            if HIDDevice.errorLooksPermissionDenied(String(describing: error)) {
                // Granted, but macOS hasn't applied it to this process yet.
                needsRelaunch = true
                stage = .permission
            } else {
                if case MouseController.DeviceTestLinkError.bluetooth(let name) = error {
                    blocker = .bluetoothOnly(name)
                } else if HIDDevice.isHeldByAnotherApp(error) {
                    blocker = .heldByAnotherApp
                } else {
                    blocker = Self.unavailable()
                }
                endSession()
                stage = .intro
            }
        }
    }

    nonisolated static func emptyReport(pid: Int, name: String, interfaces: [DeviceProbe.Interface], control: Int?,
                            identify: DeviceReport.StepRecord<DeviceReport.IdentifyData>) -> DeviceReport {
        DeviceReport(appVersion: AppInfo.displayVersion, macOSVersion: DeviceReport.currentMacOSVersion,
                     device: .init(vendorID: Razer.vendorId, productID: pid, name: name, connection: nil,
                                   interfaces: interfaces, controlInterface: control),
                     registry: nil, identify: identify, battery: .init(), dpi: .init(), polling: .init(),
                     lighting: .init(), buttons: .init(), verdict: nil, comment: nil, credit: nil, replyEmail: nil)
    }

    /// Runs one step over the ids Identify found and stores its record in the report.
    /// `slotted` is for the steps whose commands take the onboard slot (DPI and lighting):
    /// on a model in `RazerDevices.testsInActiveSlot`, they go to the active one.
    private func run<T>(_ keyPath: WritableKeyPath<DeviceReport, DeviceReport.StepRecord<T>>,
                        slotted: Bool = false,
                        _ step: @escaping @Sendable (DeviceProbeChannel) -> DeviceReport.StepRecord<T>) async
    where T: Sendable {
        running = true
        defer { running = false }
        let standard = standardId, matrix = matrixId, overrides = overrides, activeSlot = activeSlot && slotted
        let record: DeviceReport.StepRecord<T>?
        do {
            record = try await controller.runDeviceTestStep { device in
                DeviceTestSteps.recorded(device, standard: standard, matrix: matrix, overrides: overrides,
                                         activeSlot: activeSlot, step)
            }
        } catch {
            if HIDDevice.isHeldByAnotherApp(error) { return stopHeldByAnotherApp() }
            record = nil
        }
        if let record, Self.heldByAnotherApp(record.error, record.exchanges) { return stopHeldByAnotherApp() }
        report?[keyPath: keyPath] = record ?? .init(outcome: .failed, error: "The mouse wasn't reachable.")
    }

    /// Whether a step's failures came from another app taking the mouse mid-test (#139). Its
    /// answers then say nothing about the mouse, and a report of them would read as features
    /// it lacks.
    nonisolated static func heldByAnotherApp(_ error: String?, _ exchanges: [RecordingChannel.Exchange]) -> Bool {
        ([error] + exchanges.map(\.error)).contains { $0.map(HIDDevice.errorLooksHeldByAnotherApp) ?? false }
    }

    /// Drops the run, whose answers can't be trusted, and says why on the first screen.
    private func stopHeldByAnotherApp() {
        reset()
        blocker = .heldByAnotherApp
    }

    func runBattery() async {
        let expects = report?.registry?.hasBattery
        await run(\.battery) { DeviceTestSteps.battery($0, expectsBattery: expects) }
    }

    /// The battery read on a mouse the registry says has none. Read-only, so it still runs,
    /// out of sight: a level means the row is wrong, and the step then shows it as usual so
    /// the report corrects the row. Anything else keeps the note, with what was exchanged.
    private func checkBatteryQuietly() async {
        await runBattery()
        guard var record = report?.battery else { return }
        if Self.batteryContradicts(record) {
            lacking.remove(.battery)
        } else {
            record.outcome = .notSupported
            // The read's own error stays after the note, for whoever reads the report.
            record.error = [Self.notOnMouseNote(.battery), record.error].compactMap { $0 }.joined(separator: " ")
            report?.battery = record
        }
    }

    /// Whether a battery read shows a battery: it passed, or it says the mouse is charging.
    nonisolated static func batteryContradicts(_ record: DeviceReport.StepRecord<DeviceReport.BatteryData>) -> Bool {
        record.outcome == .passed || record.data?.charging == true
    }

    func runDPI() async {
        let probe = maxProbe
        let singleAxis = testedPID.map(RazerDevices.singleAxisDPI(pid:)) ?? false
        let oneByte = testedPID.map(RazerDevices.usesOneByteDPI(pid:)) ?? false
        await run(\.dpi, slotted: true) {
            DeviceTestSteps.dpi($0, maxProbe: probe, singleAxis: singleAxis, oneByte: oneByte)
        }
    }

    /// The polling step also tries a rate above 1000 Hz (`RazerDeviceInfo.testsPollingRate2`).
    var testsFasterPolling: Bool { testedPID.map(RazerDevices.testsPollingRate2(pid:)) ?? false }

    func runPolling() async {
        let command = RazerDevices.pollingCommand(pid: testedPID)
        let slotted = testedPID.map(RazerDevices.pollingInActiveSlot.contains) ?? false
        let faster = testsFasterPolling
        await run(\.polling) {
            faster ? DeviceTestSteps.pollingWithFasterCheck($0)
                : DeviceTestSteps.polling(slotted ? ActiveSlotChannel.wrapping($0) : $0, command: command)
        }
    }

    /// A light with effects but no brightness (the Pro Click V2 Vertical Edition) gets the
    /// red check alone: there is nothing to dim.
    var colourOnlyLighting: Bool {
        testedPID.map { RazerDevices.info(pid: $0)?.hasLighting == true && !RazerDevices.hasBrightness(pid: $0) } ?? false
    }

    /// The setting the red check goes back to, or nil to leave the red out. A light with one
    /// colour of its own (`fixedColor`, like the DeathAdder Essential's green) can't show red,
    /// so its test is the dim alone. Asking about red there only fails a mouse that works.
    nonisolated static func redCheckRestore(pid: Int?, restore: [RazerReport]?) -> [RazerReport]? {
        guard let pid, RazerDevices.fixedColor(pid: pid) else { return restore }
        return nil
    }

    /// A light with one colour of its own gets the dim alone (see `redCheckRestore`).
    var fixedColorLighting: Bool { testedPID.map(RazerDevices.fixedColor(pid:)) ?? false }

    func runLighting() async {
        let sweep = lightSweep
        let restore = Self.redCheckRestore(pid: testedPID, restore: controller.lightingRestoreReports(pid: testedPID))
        // Red on every zone the tested mouse takes effects on, as the popover sends them.
        let red = RazerCommands.effect(.staticColor, color: RGB(r: 255, g: 0, b: 0),
                                       leds: RazerDevices.effectLeds(pid: testedPID))
        // The dim reaches the same zones: the underglow and side strips the sweep doesn't ask.
        let zoneGroups = DeviceProbe.zoneGroups(pid: testedPID)
        let confirmedLeds = RazerDevices.confirmedBrightnessLeds(pid: testedPID)
        let colourOnly = colourOnlyLighting
        let splitRead = RazerDevices.brightnessSplitRead(pid: testedPID)
        dimmed = nil
        turnedRed = nil
        await run(\.lighting, slotted: true) {
            DeviceTestSteps.lighting($0, sweep: sweep, splitRead: splitRead, restoreEffect: restore, red: red,
                                     zoneGroups: zoneGroups, confirmedLeds: confirmedLeds, colourOnly: colourOnly, seconds: 3)
        }
    }

    private func foldLightingAnswers() {
        guard var record = report?.lighting else { return }
        DeviceTestSteps.answered(dimmed: dimmed?.asBool, turnedRed: turnedRed?.asBool, &record)
        report?.lighting = record
    }

    /// The lighting step can move on once every check that ran has an answer, "not sure"
    /// included.
    var lightingAnswered: Bool {
        guard let data = report?.lighting.data, data.anyShown else { return true }
        return (!data.dimShown || dimmed != nil) && (!data.redShown || turnedRed != nil)
    }

    // MARK: - Buttons

    /// The steps in `verdict` that a focused run left out because they were already verified,
    /// as opposed to ones the person chose to skip.
    func leftOut(_ verdict: DeviceTestVerdict) -> [String] {
        guard let focus else { return [] }
        let labels = RazerFeature.allCases.filter { !focus.contains($0) }.map(\.label)
        return verdict.skipped.filter(labels.contains)
    }

    /// Records each step for something the mouse doesn't have, without touching the mouse.
    nonisolated static func markNotOnMouse(_ report: inout DeviceReport, lacking: Set<RazerFeature>) {
        for feature in lacking {
            let note = notOnMouseNote(feature)
            switch feature {
            case .battery: report.battery = .init(outcome: .notSupported, error: note)
            case .dpi: report.dpi = .init(outcome: .notSupported, error: note)
            case .polling: report.polling = .init(outcome: .notSupported, error: note)
            case .lighting: report.lighting = .init(outcome: .notSupported, error: note)
            }
        }
    }

    /// Records a step a focused run doesn't visit.
    private func leaveOut(_ feature: RazerFeature) {
        switch feature {
        case .battery: report?.battery = .init(outcome: .skipped, error: Self.alreadyVerified)
        case .dpi: report?.dpi = .init(outcome: .skipped, error: Self.alreadyVerified)
        case .polling: report?.polling = .init(outcome: .skipped, error: Self.alreadyVerified)
        case .lighting: report?.lighting = .init(outcome: .skipped, error: Self.alreadyVerified)
        }
    }

    private func startListening() {
        buttonsSeen = []
        buttonChips = []
        keyLog = KeystrokeLog()
        keysSeen = []
        unheard = nil
        buttonEvents = []
        buttonStepOpened = Date()
        noteSoftware()
        let capture = ButtonCapture { [weak self] label, chip in
            Task { @MainActor in self?.saw(label, chip: chip) }
        }
        self.capture = capture
        // The report's own vendor: a mouse on Bluetooth enumerates under BLEProtocol's.
        listening = capture.start(vendorID: report?.device.vendorID ?? Razer.vendorId,
                                  productID: report?.device.productID ?? 0)
        watchesState = Self.watchesState(bluetooth: bluetoothRun, listening: listening)
        if watchesState { startStateWatch() }
        updateKeyCapture()
    }

    /// Starts or stops the key tap to match `recordKeys` and the screen: it runs only while
    /// the button step shows with recording on.
    private func updateKeyCapture() {
        if !recordKeys {
            keyCapture?.stop()
            keyCapture = nil
            keyLog = KeystrokeLog()
            keysSeen = []
            keyCaptureProblem = nil
            return
        }
        guard stage == .buttons, keyCapture == nil else { return }
        let capture = KeystrokeCapture { [weak self] event in
            MainActor.assumeIsolated { self?.heard(event) }
        }
        switch capture.start() {
        case .started:
            keyCapture = capture
            keyCaptureProblem = nil
        case .denied, .failed:
            // Off first: turning it off clears the problem along with the keys.
            recordKeys = false
            keyCaptureProblem = Self.keyCaptureRefused
        }
    }

    static let keyCaptureRefused = "MacRazer needs Input Monitoring to hear keys. Allow it in System Settings, then reopen MacRazer and this test."

    private func heard(_ event: KeystrokeCapture.Event) {
        guard recordKeys, stage == .buttons else { return }
        switch event {
        case .keyDown(let keyCode, let flags, let autorepeat, let postedBy):
            keyLog.keyDown(keyCode: keyCode, flags: flags, autorepeat: autorepeat, postedBy: postedBy)
        case .flagsChanged(let keyCode, let flags, let postedBy):
            keyLog.flagsChanged(keyCode: keyCode, flags: flags, postedBy: postedBy)
        }
        let sorted = keyLog.sorted
        if sorted != keysSeen { keysSeen = sorted }
    }

    /// Looks again for software that can take the buttons, and puts what it found in the
    /// report. On arriving at the button step and Review: the person may have quit it since.
    private func noteSoftware() {
        software = RemapSoftware.scan()
        report?.software = software
    }

    private func saw(_ label: String, chip: String) {
        if !buttonsSeen.contains(label) { buttonsSeen.append(label) }
        if !buttonChips.contains(chip) { buttonChips.append(chip) }
        logButtonEvent(.init(ms: buttonStepMs, input: label))
    }

    private var buttonStepMs: Int { Int(Date().timeIntervalSince(buttonStepOpened) * 1000) }

    private func logButtonEvent(_ event: DeviceReport.ButtonEvent) {
        guard buttonEvents.count < DeviceReport.maxButtonEvents else { return }
        buttonEvents.append(event)
    }

    /// Whether the button step keeps a timeline. Not on Bluetooth, where the step reads
    /// nothing. Not when the mouse's own inputs can't be heard either: then every DPI or
    /// profile change would look like a button that works inside the mouse.
    nonisolated static func watchesState(bluetooth: Bool, listening: Bool) -> Bool {
        !bluetooth && listening
    }

    /// Rounds in a row with neither read answered before the watch stops: a mouse that
    /// answers neither would otherwise keep the test's queue busy with timeouts.
    nonisolated static let silentRoundsBeforeStopping = 6

    /// Reads the mouse's DPI and active slot twice a second until the step closes, and logs
    /// each change. Reads only, through the same queue as the steps, so it never overlaps one.
    /// Each event is stamped when its read starts: the change came before that, and a slow
    /// read on a dongle would otherwise push it past the press that caused it.
    private func startStateWatch() {
        stateWatch?.cancel()
        let standard = standardId, matrix = matrixId, overrides = overrides, activeSlot = activeSlot
        let oneByte = testedPID.map(RazerDevices.usesOneByteDPI(pid:)) ?? false
        stateWatch = Task { [weak self] in
            var last: (dpi: Int?, slot: Int?)?
            var silentRounds = 0
            // idle: only in the device test's button step; ends after a few silent rounds or when cancelled.
            while !Task.isCancelled, silentRounds < Self.silentRoundsBeforeStopping {
                guard let controller = self?.controller, let ms = self?.buttonStepMs else { return }
                let state = try? await controller.runDeviceTestStep { device in
                    DeviceTestSteps.mouseState(FixedTransactionChannel(base: device, standard: standard,
                                                                       matrix: matrix, overrides: overrides),
                                               activeSlot: activeSlot, oneByteDPI: oneByte)
                }
                guard !Task.isCancelled, let self else { return }
                if let state, state.dpi != nil || state.slot != nil {
                    silentRounds = 0
                    if let event = Self.stateEvent(ms: ms, state: state, last: last) {
                        self.logButtonEvent(event)
                    }
                    last = (state.dpi ?? last?.dpi, state.slot ?? last?.slot)
                } else {
                    silentRounds += 1
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    /// The event for a state read: everything read the first time, then only what changed. A
    /// read the mouse didn't answer is a gap, not a change.
    nonisolated static func stateEvent(ms: Int, state: (dpi: Int?, slot: Int?),
                                       last: (dpi: Int?, slot: Int?)?) -> DeviceReport.ButtonEvent? {
        let dpi = state.dpi.flatMap { $0 == last?.dpi ? nil : $0 }
        let slot = state.slot.flatMap { $0 == last?.slot ? nil : $0 }
        guard dpi != nil || slot != nil else { return nil }
        return .init(ms: ms, dpi: dpi, slot: slot)
    }

    private func stopListening() {
        capture?.stop()
        capture = nil
        listening = false
        keyCapture?.stop()
        keyCapture = nil
        stateWatch?.cancel()
        stateWatch = nil
        report?.buttons = Self.buttonsRecord(seen: buttonsSeen, keys: recordKeys ? keysSeen : nil,
                                             unheard: unheard, events: watchesState ? buttonEvents : nil)
    }

    /// The button step's record. Only the mouse's own buttons pass it. Keys alone may be the
    /// keyboard, bumped while recording, so they stay in the report but leave the step
    /// unconfirmed (`skipped`). A side button that types a key on the mouse itself shows up
    /// in `seen` as a keyboard usage, so that case still passes.
    nonisolated static func buttonsRecord(seen: [String], keys: [DeviceReport.KeyPress]?,
                                          unheard: Int? = nil, events: [DeviceReport.ButtonEvent]? = nil)
        -> DeviceReport.StepRecord<DeviceReport.ButtonsData> {
        let keysOnly = seen.isEmpty && !(keys ?? []).isEmpty
        return .init(outcome: seen.isEmpty ? .skipped : .passed,
                     data: .init(seen: seen, keys: keys, unheard: unheard, events: events),
                     error: keysOnly ? keysOnlyNote : nil)
    }

    nonisolated static let keysOnlyNote = "Only keys were heard, no mouse buttons. They may be from the keyboard."

    // MARK: - Moving between screens

    func next() {
        guard !running else { return }
        // What the button step heard goes into the report first: a key from the mouse brings
        // the side keypad step (`offersSideKeypadStage`), which the target depends on.
        if stage == .buttons { stopListening() }
        guard let target = DeviceTestFlow.next(from: stage, skipping: skippedStages) else { return }
        move(to: target)
    }

    func back() {
        guard !running, let target = DeviceTestFlow.back(from: stage, identifyRan: report?.identify.data != nil,
                                                                 bluetooth: bluetoothRun,
                                                                 skipping: skippedStages)
        else { return }
        move(to: target)
    }

    /// The side effects of arriving at or leaving a screen: the button step listens only while
    /// it is showing, and Battery reads itself the first time it appears.
    private func move(to target: Stage) {
        if stage == .buttons { stopListening() }
        stage = target
        switch target {
        case .battery where report?.battery.data == nil:
            if notOnMouse(.battery) == nil { Task { await runBattery() } } else { Task { await checkBatteryQuietly() } }
        case .buttons: startListening()
        case .review: noteSoftware()
        default: break
        }
    }

    // MARK: - Review

    /// The report as it would leave the window now: answers folded in, fields cleaned, and
    /// the verdict worked out.
    func finalReport() -> DeviceReport? {
        guard let report else { return nil }
        // Every way out carries the same report, so the one sized for Send.
        return fit.fitted(DeviceReportOutput.prepared(
            report, comment: Self.reportComment(comment, dockMouse: testsDock ? dockMouse : nil),
            credit: credit, replyEmail: replyEmail))
    }
    private var fit = DeviceReportOutput.FitCache()

    func copyReport() {
        guard let report = finalReport() else { return }
        ReportShare.copy(report)
        copied = true
    }

    /// Emails the report, with the reply address, to the maintainer through the Worker.
    func send() {
        guard let endpoint = reportEndpoint, sendState != .sending, sendState != .sent, emailProblem == nil,
              let report = finalReport() else { return }
        sendState = .sending
        let started = generation
        Task {
            let outcome = await DeviceReportSender.send(report, to: endpoint)
            guard generation == started else { return }
            sendState = outcome == .sent ? .sent : .failed(outcome)
        }
    }

    func openGitHubIssue() {
        guard let report = finalReport() else { return }
        ReportShare.openIssue(report)
        issueOpened = true
    }

    // MARK: - Ending

    /// Gives the mouse back to the app. Safe to call more than once. Every step has already
    /// put back what it changed, so this only resumes the app's own reads.
    func endSession() {
        capture?.stop()
        capture = nil
        stateWatch?.cancel()
        stateWatch = nil
        listening = false
        keyCapture?.stop()
        keyCapture = nil
        // The Bluetooth test is still reading over its own connection: resuming the app's reads
        // now would reopen the app's, and the rest would go unanswered. It ends the session
        // itself when it's done.
        guard !bluetoothRunning, sideKeypadPhase == .idle else { return }
        if sessionOpen {
            controller.endDeviceTest()
            sessionOpen = false
        }
    }

    /// The link worth testing next, or nil. A mouse is a different product id on its cable and
    /// its dongle, so each link needs its own report. A known model asks the registry, which
    /// the intro and the support prompt ask too (`RazerDevices.linksToTest`). For an unknown
    /// one, a mouse on a cable with no battery is wired only; otherwise the other USB link.
    var otherLink: DeviceReport.Connection? {
        guard let report, let connection = report.device.connection, connection != .bluetooth else { return nil }
        let pid = report.device.productID
        if RazerDevices.info(pid: pid) != nil {
            let next = RazerDevices.linksToTest(besides: pid).lazy.compactMap { link -> DeviceReport.Connection? in
                switch link.connection {
                case .wired: return .cable
                case .wirelessDongle: return .dongle
                case .bluetooth: return nil
                }
            }.first
            if let next { return next }
            // A battery this run read means a dongle, even when the row says no battery: that
            // report is what corrects the row.
            if connection == .cable, report.battery.outcome == .passed,
               !RazerDevices.fullySupported(modelOf: pid, on: .wirelessDongle) { return .dongle }
            return nil
        }
        if connection == .cable, report.battery.outcome != .passed { return nil }
        return connection == .cable ? .dongle : .cable
    }

    /// From the start again, for the other link once the person has switched to it.
    func testAgain() {
        reset()
        start()
    }

    /// Back to the start, for the next time the window opens.
    func reset() {
        // Ends the listening, so a mouse in driver mode goes back to normal now.
        finishDpiButtonListening()
        dpiButtonProblem = nil
        // The keypad check puts the mouse's entries back and then ends the session itself.
        sideKeypadCancelled = true
        sideKeypadProblem = nil
        // The side buttons part stops listening; its run no longer matches.
        sideKeysRun += 1
        sideKeysProblem = nil
        sideKeysHeard = []
        endSession()
        stage = .intro
        checkup = false
        lacking = []
        pinned = nil
        focus = nil
        report = nil
        blocker = nil
        needsRelaunch = false
        connection = nil
        maxProbe = false
        dimmed = nil
        turnedRed = nil
        buttonsSeen = []
        buttonChips = []
        recordKeys = false
        keysSeen = []
        keyCaptureProblem = nil
        software = .init()
        razerSoftware = []
        bluetoothRun = false
        bluetoothChecksRan = false
        bluetoothChecksProblem = nil
        comment = ""
        dockMouse = ""
        credit = ""
        replyEmail = ""
        copied = false
        issueOpened = false
        sendState = .idle
        generation += 1
    }
}

extension DeviceTestModel {
    /// Sample state for the `render-device-test` command: one screen of a plausible run, no
    /// device needed. The values are illustrative, not from any real mouse.
    func previewSendState(_ state: SendState) {
        sendState = state
        replyEmail = state == .sent ? "you@example.com" : replyEmail
    }

    /// The intro's hint as it shows with `devices` plugged in.
    func loadPreviewDevices(_ devices: [HIDDeviceSelection.Candidate]) {
        self.devices = devices
    }

    /// `pid` picks the intro: a fully supported model, a partly supported one, or one the
    /// registry doesn't know.
    /// For `render-device-test intro razer-software`.
    func loadPreviewRazerSoftware(_ names: [String]) { razerSoftware = names }

    /// For `render-device-test dpibutton`: what the check recorded, or `heard` while it listens.
    func loadPreviewSideKeypad(_ data: DeviceReport.SideKeypadData?, listening: Bool) {
        report?.sideKeypad = data
        if listening { sideKeypadPhase = .listening }
    }

    /// A side buttons part on a Naga V2 HyperSpeed over Bluetooth, every key heard twice and
    /// matched. Illustrative values, not from a real mouse.
    nonisolated static var previewSideKeys: DeviceReport.SideKeysData {
        var data = DeviceReport.SideKeysData()
        data.permissions = .init(inputMonitoring: true, accessibility: true, listener: true, tap: true)
        data.secureInput = .init(atStart: false, atEnd: false)
        data.clock = .init(numer: 125, denom: 3, stamps: "nanoseconds")
        data.keyboards = [.init(interface: 1, transport: "Bluetooth Low Energy", elements: 12, reportIDs: [6]),
                          .init(interface: 3, transport: "Bluetooth Low Energy", elements: 12, reportIDs: [6])]
        data.keys = SideKeys.numberRow.map {
            .init(order: $0.index, index: $0.index, usage: $0.usage, downs: 1, ups: 1, copies: 2, copyGapUs: 310,
                  tapDowns: 1, tapUps: 1, matched: 1, tapFirst: 0, stampUs: .init(min: 0, mid: 0, max: 0),
                  arrivalUs: .init(min: 420, mid: 420, max: 420), keyboardTypes: [40])
        }
        data.model = .init(inTable: true, rowKeys: 12, rowHeard: 12, extra: 0)
        data.seconds = 14
        data.ended = .done
        return data
    }

    /// What the button step heard while it is still open, not yet in the report.
    func loadPreviewHeard(_ seen: [String]) {
        buttonsSeen = seen
        buttonChips = seen
    }

    /// What the button step heard, folded into the report as leaving it does.
    func loadPreviewButtonsSeen(_ seen: [String]) {
        report?.buttons = Self.buttonsRecord(seen: seen, keys: nil)
    }

    /// The run as the Bluetooth test has it, on the screen already loaded.
    func loadPreviewBluetooth() {
        bluetoothRun = true
        report?.device.vendorID = BLEProtocol.vendorId
        report?.device.connection = .bluetooth
        report?.device.controlInterface = nil
        report?.identify = .init()
        report?.battery = .init()
    }

    /// The side buttons part: `heard` as the keys so far while it listens, or `data` once done.
    func loadPreviewSideKeys(_ data: DeviceReport.SideKeysData?, heard: [Int]?) {
        report?.sideKeys = data
        if let heard {
            sideKeysHeard = heard
            sideKeysPhase = .listening
            running = true
        }
    }

    func loadPreviewDpiButton(_ data: DeviceReport.DpiButtonData?, heard: DeviceReport.DpiButtonPresses? = nil) {
        bluetoothRun = true
        bluetoothChecksRan = true
        report?.device.connection = .bluetooth
        report?.bluetooth = .init(services: [BLEProtocol.serviceUUID], razerService: true)
        report?.dpiButton = data
        dpiButtonPresses = heard ?? .init()
        dpiButtonRunning = heard != nil
        dpiButtonListening = heard != nil
        running = heard != nil
    }

    func loadPreview(_ stage: Stage, pid: Int, ranSteps: Bool) {
        previewPID = pid
        func attempts(_ answered: [UInt8]) -> [DeviceReport.TransactionResult] {
            DeviceProbe.knownTransactionIds.map { .init(id: $0, answered: answered.contains($0),
                                                        groups: nil, error: answered.contains($0) ? nil : "timed out") }
        }
        let name = RazerDevices.info(pid: pid).map { RazerDevices.modelName($0.name) } ?? "Razer Mouse"
        var report = Self.emptyReport(
            pid: pid, name: name,
            interfaces: Array(repeating: DeviceProbe.Interface(productID: pid, product: name,
                                                               usagePage: 1, usage: 2, maxFeatureReportSize: 90,
                                                               maxInputReportSize: 8, transport: "USB"), count: 5),
            control: 2,
            identify: .init(outcome: .passed, data: .init(firmware: "v1.0", standardAttempts: attempts([0x1F, 0x3F, 0x08]),
                                                          lightingAttempts: attempts([0x1F, 0x3F, 0x08]),
                                                          standardId: 0x1F, lightingId: 0x1F)))
        report.battery = .init(outcome: .passed, data: .init(raw: 163, percent: 64, charging: false))
        if ranSteps {
            report.dpi = .init(outcome: .passed, data: .init(original: 1600, test: 1550, readBack: 1550, restored: true,
                                                            stages: [400, 800, 1600, 3200, 6400], maxProbe: nil))
            report.polling = .init(outcome: .passed, data: .init(original: 1000, test: 500, readBack: 500, restored: true))
            report.lighting = .init(outcome: .passed, data: .init(groups: ["LOGO": 8], dimShown: true, redShown: true,
                                                                 dimmed: true, turnedRed: true, restored: true))
            dimmed = .yes
            turnedRed = .yes
        }
        // Keys only on a mouse with a side keypad: on another, a key from the mouse adds the side
        // keypad step, and the preview's step count would change.
        buttonsSeen = ["09:04", "09:05"] + (RazerDevices.hasSideKeypad(pid: pid) ? ["07:1e", "07:1f", "07:20"] : [])
        buttonChips = buttonsSeen
        report.buttons = .init(outcome: .passed, data: .init(seen: buttonsSeen))
        listening = true
        connection = .dongle
        // A known model's verdict comes from its registry entry, as in a real run.
        report.registry = RazerDevices.info(pid: pid).map(DeviceReport.Registry.init)
        lacking = Self.lacking(pid: pid, sweep: nil)
        Self.markNotOnMouse(&report, lacking: lacking)
        self.report = report
        self.report?.device.connection = .dongle
        self.stage = stage
    }
}

extension DeviceReport {
    /// "26.6.2": the OS version and nothing else about the Mac.
    static var currentMacOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}

/// Which screen follows which. Pure, so the order is tested apart from the window: the model
/// only adds what happens on arriving (Battery reads itself, the button step listens).
enum DeviceTestFlow {
    static func next(from stage: DeviceTestModel.Stage) -> DeviceTestModel.Stage? {
        switch stage {
        case .identify: return .battery
        case .battery: return .dpi
        case .dpi: return .polling
        case .polling: return .lighting
        case .lighting: return .buttons
        // The Bluetooth test has a button step too: side buttons that go unheard over
        // Bluetooth are what it most needs to show.
        case .bluetooth: return .dpiButton
        case .dpiButton: return .buttons
        case .buttons: return .sideKeypad
        case .sideKeypad: return .review
        case .intro, .permission, .review: return nil
        }
    }

    /// `identifyRan` is false when the test went straight to Review without Input Monitoring:
    /// there are no steps behind it to go back to. `bluetooth` is the Bluetooth test, whose
    /// button step follows its own screens.
    static func back(from stage: DeviceTestModel.Stage, identifyRan: Bool,
                     bluetooth: Bool = false) -> DeviceTestModel.Stage? {
        switch stage {
        case .battery: return .identify
        case .dpi: return .battery
        case .polling: return .dpi
        case .lighting: return .polling
        case .dpiButton: return .bluetooth
        case .buttons: return bluetooth ? .dpiButton : .lighting
        case .sideKeypad: return .buttons
        case .review: return bluetooth || identifyRan ? .sideKeypad : nil
        case .intro, .permission, .bluetooth, .identify: return nil
        }
    }

    /// `next`, passing over the screens in `skipping`.
    static func next(from stage: DeviceTestModel.Stage, skipping: Set<DeviceTestModel.Stage>) -> DeviceTestModel.Stage? {
        var target = next(from: stage)
        while let t = target, skipping.contains(t) { target = next(from: t) }
        return target
    }

    /// `back`, passing over the screens in `skipping`. Identify is never skipped, so there is
    /// always somewhere to land.
    static func back(from stage: DeviceTestModel.Stage, identifyRan: Bool, bluetooth: Bool = false,
                     skipping: Set<DeviceTestModel.Stage>) -> DeviceTestModel.Stage? {
        var target = back(from: stage, identifyRan: identifyRan, bluetooth: bluetooth)
        while let t = target, skipping.contains(t) { target = back(from: t, identifyRan: identifyRan, bluetooth: bluetooth) }
        return target
    }

    /// The feature a step tests, or nil for a step that tests none (identify, buttons, review).
    static func feature(for stage: DeviceTestModel.Stage) -> RazerFeature? {
        RazerFeature.allCases.first { self.stage(for: $0) == stage }
    }

    static func stage(for feature: RazerFeature) -> DeviceTestModel.Stage {
        switch feature {
        case .battery: return .battery
        case .dpi: return .dpi
        case .polling: return .polling
        case .lighting: return .lighting
        }
    }

    /// Whether Skip on `stage` asks first: the step tests something in `missing`. A step
    /// already verified on this link skips straight away.
    static func skipNeedsConfirming(_ stage: DeviceTestModel.Stage, missing: [RazerFeature]) -> Bool {
        missing.contains { self.stage(for: $0) == stage }
    }

    /// The screens a run limited to `focus` passes over: every other feature's, and the
    /// button step, which a report on a model already on record doesn't need. None for nil.
    static func skipped(focus: [RazerFeature]?) -> Set<DeviceTestModel.Stage> {
        guard let focus else { return [] }
        return Set(RazerFeature.allCases.filter { !focus.contains($0) }.map(stage(for:))).union([.buttons, .sideKeypad])
    }
}

/// Copy and Open GitHub issue, shared by the mouse and accessory test windows.
@MainActor
enum ReportShare {
    /// Without the reply email: a clipboard tends to end up pasted somewhere public, and the
    /// address is only for the maintainer.
    static func copy(_ report: DeviceReport) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(DeviceReportOutput.json(report, forPublic: true), forType: .string)
    }

    /// Puts the full report on the clipboard and opens a new issue that asks for it.
    static func openIssue(_ report: DeviceReport) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(DeviceReportOutput.issueClipboard(report), forType: .string)
        NSWorkspace.shared.open(DeviceReportOutput.githubIssue(report))
    }
}
