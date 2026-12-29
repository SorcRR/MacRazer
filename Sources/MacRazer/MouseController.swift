// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import Combine
import AppKit
import CoreBluetooth

/// A Razer mouse on Bluetooth that MacRazer isn't controlling, and why — drives the
/// popover's Bluetooth notice.
enum BluetoothMouseStatus: Equatable {
    /// A model with no Bluetooth control: switch it to the 2.4 GHz dongle or USB-C.
    case needsModeSwitch(name: String)
    /// A supported model not reached yet (just connected, or a failed open backing off).
    case connecting(name: String)
    /// A supported model, but macOS denies MacRazer Bluetooth access.
    case accessDenied(name: String)

    var name: String {
        switch self {
        case .needsModeSwitch(let n), .connecting(let n), .accessDenied(let n): return n
        }
    }

    init(_ mouse: HIDDevice.BluetoothMouse, authorization: CBManagerAuthorization) {
        if mouse.controllablePID == nil {
            self = .needsModeSwitch(name: mouse.name)
        } else if authorization == .denied || authorization == .restricted {
            self = .accessDenied(name: mouse.name)
        } else {
            self = .connecting(name: mouse.name)
        }
    }
}

enum BluetoothRecoveryState: Equatable {
    case idle
    case reconnecting
}

/// Owns the HID device for the app's lifetime and exposes observable state to SwiftUI.
/// All HID IO runs on a serial background queue (the calls block with sleeps); published
/// state is updated on the main queue.
/// `@unchecked Sendable`: state is accessed under a strict discipline — `device` only on the
/// `io` queue, `@Published` properties only on the main queue (via `publish`).
final class MouseController: ObservableObject, @unchecked Sendable {
    static let connectionSoundsEnabledKey = "connectionSoundsEnabled"

    @Published private(set) var connected = false
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var charging = false
    @Published private(set) var dpi: Int = 0
    @Published private(set) var pollRate: Int = 0
    /// The mouse was read at 250 Hz since it connected, so the picker keeps a 250 chip to go
    /// back to after another rate is chosen. OpenRazer doesn't list 250, so it isn't offered
    /// on a mouse never seen at it.
    @Published private(set) var offersQuarterPollRate = false
    /// Percent. The brightest light's on a mouse whose lights are set apart (`separateLights`).
    @Published private(set) var brightness: Int = 100
    /// Each light's percent by LED group, on models in `RazerDevices.separateLights`. Only the
    /// lights that have answered since this mouse was opened. One that refuses a later read
    /// keeps its last level, so the Lights page doesn't close over a single refusal.
    @Published private(set) var lightLevels: [UInt8: Int] = [:]
    /// Lighting state is controller-owned like DPI/brightness: published on successful
    /// device writes only. There's no lighting readback command, so this is the app's
    /// single source of truth for what the mouse is showing — the picker, the swatches,
    /// and profile snapshots all read it (a UI-local copy used to snapshot "phantom"
    /// lighting the mouse never took).
    @Published private(set) var effect: LightingEffect = .staticColor
    /// An effect sent that the mouse hasn't answered yet. Main thread.
    @Published private var pendingEffect = PendingRequest<LightingEffect>()
    /// The effect the mouse will run once its queued writes land: what the next lighting
    /// change builds on.
    var intendedEffect: LightingEffect { supported(pendingEffect.value ?? effect) }
    @Published private(set) var lightingColor = RGB(r: 0x44, g: 0xD6, b: 0x2C) // razer green
    /// The wave's speed byte (`WaveSpeed`). Like the effect it can't be read back, so the last
    /// one set is kept across launches.
    @Published private(set) var waveSpeed: UInt8 =
        (UserDefaults.standard.object(forKey: MouseController.waveSpeedKey) as? Int).map { UInt8(clamping: $0) }
        ?? WaveSpeed.standard {
        didSet { UserDefaults.standard.set(Int(waveSpeed), forKey: Self.waveSpeedKey) }
    }
    static let waveSpeedKey = "mouseWaveSpeed"
    /// The effect and colour last set on each mouse. Settable so tests use a scratch suite.
    var lightingStore = MouseLightingStore()
    /// Counts lighting the app has set on the mouse: an effect, a colour, a brightness or a
    /// profile. Not reads: "Also light the keyboard" follows what the person sets, and the
    /// brightness read after launch would otherwise push the unread default effect along.
    @Published private(set) var lightingChanges = 0
    @Published private(set) var dpiStages: [Int] = [] // the mouse's configured DPI presets
    @Published private(set) var activeDpiStage: Int?
    @Published private(set) var dpiStagesError: String?
    /// The Bluetooth mouse's stage table can't be written back (`BluetoothDevice.stagesAreReadOnly`).
    @Published private(set) var dpiStagesReadOnly = false
    @Published private(set) var isUpdatingDpiStages = false
    @Published private(set) var sleepTimeout: Int?
    @Published private(set) var sleepTimeoutError: String?
    @Published private(set) var isUpdatingSleepTimeout = false
    /// The mouse's low battery threshold in percent (`supportsLowBatteryThreshold`), nil until
    /// it has answered. Whatever the mouse holds, even a value the controls can't set.
    @Published private(set) var lowBatteryThreshold: Int?
    @Published private(set) var lowBatteryThresholdError: String?
    @Published private(set) var timeEstimate: String?
    /// The most recent trusted battery reading, retained while disconnected.
    @Published private(set) var lastBatterySnapshot: LastBatterySnapshot?
    /// Snapshots of `io`-queue-owned history, republished on the main queue for the usage graph.
    @Published private(set) var batterySamples: [BatterySample] = []
    /// The last finished cycle's curve, drawn dimmed behind the current one (~2 charges of
    /// context) so the chart doesn't blank out at a recharge.
    @Published private(set) var previousCycleSamples: [BatterySample] = []
    @Published private(set) var dischargeRatePerHour: Double?
    @Published private(set) var cycleStartedAt: Date?
    @Published private(set) var cycleStartedPercent: Int?
    @Published private(set) var pastCycles: [ChargeCycleSummary] = []
    @Published private(set) var averageCycleHours: Double?
    @Published private(set) var statusText = "…"
    @Published private(set) var lastError: String?
    /// The last poll failed because another app holds the mouse exclusively (#139). Set even
    /// when the mouse was never opened, so `deviceName` is still nil: a mouse already held
    /// when MacRazer starts.
    @Published private(set) var heldByAnotherApp = false
    @Published private(set) var isRefreshing = false
    /// Name of the connected Razer mouse (from its USB product string), or nil if none present.
    @Published private(set) var deviceName: String?
    /// Whether the connected model's control protocol is verified (Cobra family).
    @Published private(set) var deviceSupported = true
    /// Whether the connected mouse has a battery (wired-only mice don't → hide battery UI).
    @Published private(set) var deviceHasBattery = true
    /// Whether the connected mouse has RGB lighting (e.g. the Atheris has none → hide it).
    @Published private(set) var deviceHasLighting = true
    /// Max settable DPI for the connected model (drives the slider range).
    @Published private(set) var deviceMaxDPI = 26000
    /// Bumped whenever a user-initiated device write fails, so the UI can snap its
    /// optimistic slider state back to the real values (the values themselves don't change
    /// on a failed write, so no other `@Published` transition fires).
    @Published private(set) var lastWriteFailure: Date?
    /// When the mouse last went from unreachable to connected. A write that failed before
    /// then, like one sent to a mouse asleep behind its dongle, says nothing about now.
    @Published private(set) var connectedSince: Date?
    /// Product ID of the connected mouse (nil when none) — drives feature gating.
    @Published private(set) var deviceID: Int?
    /// Stable per-unit key (serial number if available, else PID) — drives per-device settings.
    /// For a mouse the user linked across connections, the linked mouse's primary key
    /// (`MouseLinkData.resolve`), so every connection reads and writes one set of settings.
    @Published private(set) var deviceKey: String?
    /// The open link's own key, before links, for the "same mouse?" question
    /// (`MouseLinkPrompter`). Stays on this Mac like the store. Nil when no mouse is there.
    @Published private(set) var linkSighting: MouseSighting?
    /// The connected mouse is on Bluetooth. Read through the `supports…` properties below.
    @Published private(set) var deviceIsBluetooth = false
    /// The DPI button's assignment, as last read from the mouse over Bluetooth, on a model with
    /// `RazerDevices.supportsDpiButtonBinding`. Nil until a read parses, and after a disconnect.
    @Published private(set) var dpiCycleButtonBinding: BLEProtocol.DPIButtonBinding?
    /// Why the last read or write of it failed, in plain words (`dpiButtonErrorText`).
    @Published private(set) var dpiCycleButtonError: String?
    /// That failure found a function on the button MacRazer can't name
    /// (`offersDpiCycleRestore`), so the section offers to put DPI Cycle back, the one thing
    /// written over it (`BluetoothDevice.writeDpiCycleBinding`).
    @Published private(set) var dpiCycleButtonRestorable = false
    @Published private(set) var isUpdatingDpiCycleButton = false
    /// The DPI button's driver mode, on a mouse with `RazerDevices.dpiButtonPrivateKeys`
    /// (`setDpiDriverModeWanted`). `.off` on every other mouse.
    @Published private(set) var dpiDriverMode: DpiDriverModeState = .off
    /// Side buttons the mouse's own table sends something else for (`SideButtonReset`), read
    /// over Bluetooth by `checkSideButtons`. Empty until read, and on other mice.
    @Published private(set) var remappedSideButtons: [SideButtonReset.Remap] = []
    @Published private(set) var isResettingSideButtons = false
    @Published private(set) var sideButtonResetError: String?
    /// The line a reset that went through leaves on the page (`SideButtonReset.doneText`).
    @Published private(set) var sideButtonResetDone: String?
    /// A Razer mouse seen on Bluetooth while we aren't controlling one, and why.
    @Published private(set) var bluetoothMouse: BluetoothMouseStatus?
    /// No mouse is known at all: never seen this session, or unplugged (which forgets its
    /// name). Not a sleeping or out-of-range one, which keeps its name.
    var noMouseKnown: Bool { !connected && deviceName == nil && bluetoothMouse == nil }
    @Published private(set) var bluetoothRecoveryState: BluetoothRecoveryState = .idle
    @Published private(set) var wakeRecoveryCounter = 0

    // What the connected link can do. Bluetooth has no known command for polling rate or
    // effects other than static, and switches DPI only between the mouse's own stages
    // (`BLEProtocol`). A profile sets all of those, so applying one there would half-fail.
    // The HyperPolling models take the newer polling command (`usesPollingRate2`).
    /// Not over Bluetooth, which has no polling command, nor on a link known to refuse a
    /// new rate or keep its own (`RazerDevices.ignoresPollingWrites`).
    var supportsPollRate: Bool {
        !deviceIsBluetooth && !(deviceID.map(RazerDevices.ignoresPollingWrites(pid:)) ?? false)
    }
    var supportsLightingEffects: Bool { !deviceIsBluetooth && !lightHasFixedColor }
    /// The effects this mouse's firmware has (`RazerDeviceInfo.effects`): what the picker
    /// offers. Every effect while no mouse is known.
    var availableEffects: [LightingEffect] { deviceID.map(RazerDevices.effects(pid:)) ?? LightingEffect.allCases }
    /// The effect a colour pick sets: breathing stays breathing where the mouse has it, anything
    /// else becomes the static colour. The colour page goes by this too, so it agrees with the
    /// write.
    var colorPickEffect: LightingEffect {
        supported(intendedEffect.afterColorPick(effectsSupported: supportsLightingEffects))
    }
    /// The light has one colour of its own (`RazerDeviceInfo.fixedColor`): brightness only.
    var lightHasFixedColor: Bool { deviceID.map(RazerDevices.fixedColor(pid:)) ?? false }
    /// False where the light takes effects but has no brightness (`RazerDeviceInfo.hasBrightness`).
    var lightHasBrightness: Bool { deviceID.map(RazerDevices.hasBrightness(pid:)) ?? true }
    /// The lights that can each have a brightness of their own, in the Lights page's order.
    /// Empty on a model nobody has seen holding different levels, and until two have answered.
    var separateLights: [SeparateLight] {
        let lights = (deviceID.flatMap { RazerDevices.separateLights[$0] } ?? []).compactMap { light in
            lightLevels[light.led].map { SeparateLight(led: light.led, place: light.place, level: $0) }
        }
        return lights.count > 1 ? lights : []
    }
    var supportsFreeDPI: Bool { !deviceIsBluetooth }
    /// False over Bluetooth on a model whose DPI nobody has set there (`writesDPI`), or on a
    /// mouse whose stage table can't be written back: the
    /// stage chips show the mouse's stages but don't switch them.
    var supportsDPIWrites: Bool {
        !(deviceIsBluetooth && dpiStagesReadOnly) && (deviceID.map(RazerDevices.writesDPI(pid:)) ?? true)
    }
    /// One stage's DPI can be changed from the popover: the Bluetooth stage table on models
    /// that have it, or the USB one on a model with verified DPI.
    var supportsDpiStageEditing: Bool {
        guard let pid = deviceID else { return false }
        // Over USB the table must have been read: without it the popover shows made-up chips.
        return deviceIsBluetooth ? RazerDevices.supportsStageEditing(pid: pid)
                                 : RazerDevices.supportsUSBStageEditing(pid: pid) && !dpiStages.isEmpty
    }
    /// False on a one-byte DPI mouse, where the chips are plain presets and not its stages.
    var hasDpiStageTable: Bool { !(deviceID.map(RazerDevices.usesOneByteDPI(pid:)) ?? false) }
    var supportsProfiles: Bool { !deviceIsBluetooth }
    /// The USB idle time (`RazerDeviceInfo.supportsIdleTime`). It fills `sleepTimeout`, the
    /// same setting the Bluetooth command (`supportsSleepTimeout`) does.
    var supportsIdleTime: Bool {
        !deviceIsBluetooth && deviceID.map(RazerDevices.supportsIdleTime(pid:)) == true
    }
    var supportsLowBatteryThreshold: Bool {
        !deviceIsBluetooth && deviceID.map(RazerDevices.supportsLowBatteryThreshold(pid:)) == true
    }
    private var ioHasBattery = true // io-queue mirror of deviceHasBattery
    /// False on an AA-cell mouse: it can't charge, so the poll skips the charging read.
    private var ioCanCharge = true

    /// Saved DPI/poll/lighting/button-remap presets for the connected mouse, and which one (if
    /// any) currently matches the live config. Loaded/swapped alongside `deviceKey` in
    /// `ensureDevice()`, same as the battery history.
    @Published private(set) var profiles: [MouseProfile] = []
    @Published private(set) var activeProfileID: UUID?
    /// The most recent profile apply failed (mouse offline/asleep) — without this, tapping
    /// a chip on a sleeping mouse does visibly nothing. Cleared when the next apply starts.
    @Published private(set) var profileApplyFailed = false

    /// User preference: show the battery % beside the menu bar icon (persisted).
    @Published var showPercentInMenuBar: Bool = (UserDefaults.standard.object(forKey: "showPercentInMenuBar") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(showPercentInMenuBar, forKey: "showPercentInMenuBar")
            updateStatusText()
        }
    }

    /// User preference: play sounds when the mouse connects or disconnects (persisted).
    @Published var connectionSoundsEnabled: Bool =
        (UserDefaults.standard.object(forKey: MouseController.connectionSoundsEnabledKey) as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(connectionSoundsEnabled, forKey: MouseController.connectionSoundsEnabledKey)
        }
    }

    /// User preference: turn the mouse's lights off while the display sleeps (persisted, off
    /// by default). See `DisplaySleepLights`.
    @Published var lightsOffWithDisplay = UserDefaults.standard.bool(forKey: MouseController.lightsOffWithDisplayKey) {
        didSet {
            UserDefaults.standard.set(lightsOffWithDisplay, forKey: Self.lightsOffWithDisplayKey)
            updateDisplaySleepLights()
        }
    }
    static let lightsOffWithDisplayKey = "lightsOffWithDisplay"
    /// Turning the lights off woke the display, so that stopped for this run (`DimWakeGuard`).
    @Published private(set) var lightsOffWakesDisplay = false

    private let io = DispatchQueue(label: "com.macrazer.hid")

    /// How many user-initiated commands are waiting on `io`.
    ///
    /// Everything the app says to the mouse goes through one serial queue, in order. That is
    /// right for a device that answers one command at a time, but it means a tap can sit
    /// behind work nobody asked for: opening the popover alone issues six round-trips, each
    /// with a receiver wait, so dragging the DPI slider a moment later waited out the better
    /// part of a second before anything happened.
    ///
    /// A background read can be abandoned safely, because the next poll does it again. A
    /// write cannot. So reads check this between round-trips and stop; writes never do.
    private let userWorkLock = NSLock()
    private var userWorkCount = 0

    /// True while a tap is waiting for the device.
    private var userWorkPending: Bool {
        userWorkLock.lock()
        defer { userWorkLock.unlock() }
        return userWorkCount > 0
    }

    /// Enqueue something the user asked for, announcing it before it reaches the queue so a
    /// read already running can stand down.
    private func userCommand(_ body: @escaping @Sendable () -> Void) {
        beginUserWork()
        io.async { [weak self] in
            defer { self?.endUserWork() }
            body()
        }
    }

    #if DEBUG
    /// The bookkeeping above, for the test that says it never leaks. A count stuck above zero
    /// would stop every background read for the life of the process, and the popover would
    /// quietly stop reflecting the mouse.
    var userWorkPendingForTesting: Bool { userWorkPending }
    /// Takes `dev` as the open mouse. With `key`, as the one shown too, so profiles work.
    func openForTesting(_ dev: any RazerTransport, key: String? = nil) {
        io.sync { device = dev }
        guard let key else { return }
        io.sync { historyKey = key }
        deviceID = dev.productID
        deviceKey = key
        deviceHasLighting = RazerDevices.hasLighting(pid: dev.productID)
    }
    /// As after the mouse came back over Bluetooth and answered a read.
    func bluetoothReturnedForTesting() {
        io.sync { lightingResend.mayBeLost(); syncLightingResend(.mouseAnswered) }
    }
    /// The second send falling due.
    func lightingSettledForTesting() { io.sync { syncLightingResend(.settled) } }
    /// Waits for everything queued on `io` so far.
    func drainForTesting() { io.sync {} }
    func runUserCommandForTesting(_ body: @escaping @Sendable () -> Void) { userCommand(body) }
    #endif

    private func beginUserWork() {
        userWorkLock.lock(); userWorkCount += 1; userWorkLock.unlock()
    }

    private func endUserWork() {
        userWorkLock.lock(); userWorkCount -= 1; userWorkLock.unlock()
    }
    private var device: (any RazerTransport)?
    /// `io` queue only. Polls since the dock's mouse was last asked for its lights
    /// (`RazerDevices.shouldReprobeDock`).
    private var dockPollsSinceProbe = 0
    /// When opening a Bluetooth mouse last failed slowly (see `openTransport`).
    private var bluetoothOpenFailedAt: Date?
    /// `io` queue only. Wake/activity checks bypass the long-open cooldown and do not
    /// establish another cooldown if the peripheral is still waking.
    private var bypassBluetoothRetryCooldown = false
    static let bluetoothRetryInterval: TimeInterval = 30
    static func shouldSkipBluetoothRetry(lastFailure: Date?, now: Date,
                                         bypassCooldown: Bool) -> Bool {
        guard !bypassCooldown, let lastFailure else { return false }
        return now.timeIntervalSince(lastFailure) < bluetoothRetryInterval
    }
    private var pollTimer: Timer?
    private var history = BatteryHistory(deviceKey: "default")
    private var cycleHistory = ChargeCycleHistory(deviceKey: "default")
    private var historyKey: String? // device the current history belongs to
    private let lastBatterySnapshotStore = LastBatterySnapshotStore()
    /// io-queue copy used by sleep/termination saves.
    private var latestBatterySnapshotForIO: LastBatterySnapshot?
    /// Learned per-percent discharge curve — only set for models `RazerDevices` covers (see
    /// `dischargeCurveModelKey`); nil leaves every other mouse on the generic rate estimate.
    private var curveModel: DischargeCurveModel?
    private var curveModelKey: String?
    /// Suppresses connect/disconnect sounds until the first poll establishes a baseline.
    private var hasBaseline = false
    private let lowBatteryNotifier = LowBatteryNotifier()
    /// Listens for the mouse itself moving while it reads offline, so a wake is noticed at
    /// once instead of at the next (backed-off) poll. Main thread; see `HIDInputWatcher`.
    private lazy var inputWatcher = HIDInputWatcher(vendorId: Razer.vendorId) { [weak self] in
        // Any Razer mouse moved. That is a reason to look, not proof this one is back: the
        // read decides. If it still fails, the offline publish starts the watcher again.
        self?.mouseInputSeen()
    }
    /// When movement last sent us to the device. A mouse can be moving and still unreadable —
    /// waking up, or answering from a dongle that refuses commands for a moment — and each
    /// failed check restarts the watcher, so without a floor here a hand on the mouse would
    /// turn into a read per movement. Past the floor the ordinary poll takes over, and the
    /// next offline poll starts the watcher again.
    private var lastInputTriggeredCheck = Date.distantPast
    private let wakeRecoveryGenerationLock = NSLock()
    private var wakeRecoveryGeneration = 0

    private func beginWakeRecoveryGeneration() -> Int {
        wakeRecoveryGenerationLock.lock()
        defer { wakeRecoveryGenerationLock.unlock() }
        wakeRecoveryGeneration += 1
        return wakeRecoveryGeneration
    }

    private func isCurrentWakeRecovery(_ generation: Int) -> Bool {
        wakeRecoveryGenerationLock.lock()
        defer { wakeRecoveryGenerationLock.unlock() }
        return generation == wakeRecoveryGeneration
    }

    /// Main thread, from `inputWatcher`.
    private func mouseInputSeen() {
        guard Date().timeIntervalSince(lastInputTriggeredCheck) >= 2 else { return }
        lastInputTriggeredCheck = Date()
        // Log the movement for offline reconnect reports, then use the ordinary offline
        // check so repeated movement still respects the Bluetooth open-failure cooldown.
        FileHandle.standardError.write(Data("[MacRazer] mouse moved while offline — checking now\n".utf8))
        checkIfOffline()
    }

    /// A wake or mouse movement is strong evidence that a sleeping peripheral may have
    /// returned. Retry a bounded number of times, serially, and bypass the slow-open
    /// cooldown for these attempts. This never sends traffic merely to keep the mouse awake.
    private func beginWakeRecovery(discardBluetoothSession: Bool = false) {
        // A device test holds the mouse, and the Bluetooth test has let go of the app's own
        // connection on purpose: reopening it now would leave the test's reads unanswered.
        // `endDeviceTest` reads everything again, which does the recovery's job.
        guard !deviceTestActive else { return }
        let generation = beginWakeRecoveryGeneration()
        if !connected { update(\.bluetoothRecoveryState, .reconnecting) }
        io.async { [weak self] in
            guard let self, self.isCurrentWakeRecovery(generation) else { return }
            // Only an observed HID removal proves the old BLE session needs replacing.
            if discardBluetoothSession, self.device?.isBluetooth == true {
                self.device?.close()
                self.device = nil
                // Driver mode went with it, and a restore pending for it is dropped now, not
                // written to the connection that replaces it.
                self.dpiDriverModeConnectionLost()
            }
            self.bluetoothOpenFailedAt = nil
            // Here and not in each attempt: a retry mustn't send the colour all over again.
            if self.device?.isBluetooth == true { self.lightingResend.mayBeLost() }
            self.performWakeRecoveryAttempt(generation: generation, retryIndex: 0)
        }
    }

    /// Called by the IOKit monitor when macOS removes or re-enumerates the supported BLE HID.
    /// Unlike a timer, these service transitions occur at the mouse's sleep/wake boundary.
    func beginBluetoothWakeRecovery(discardBluetoothSession: Bool = false) {
        beginWakeRecovery(discardBluetoothSession: discardBluetoothSession)
    }

    // idle: a few retries after a wake, one per `bluetoothWakeRetryDelays` entry, then it stops.
    private func performWakeRecoveryAttempt(generation: Int, retryIndex: Int) {
        guard isCurrentWakeRecovery(generation) else { return }
        io.async { [weak self] in
            guard let self, self.isCurrentWakeRecovery(generation) else { return }
            self.bypassBluetoothRetryCooldown = true
            // The mouse may have slept, and driver mode doesn't survive that. The read below
            // engages it again if it went (`syncDpiDriverMode`), reading first, and checks it
            // again as the mouse settles.
            self.dpiDriverModeDoubtful()
            self.readBatterySync()
            if self.pollState.batteryReady, let active = self.device,
               active.isBluetooth, RazerDevices.supportsDpiButtonBinding(pid: active.productID) {
                self.readSettingsSync()
                self.publish {
                    guard self.isCurrentWakeRecovery(generation) else { return }
                    self.update(\.wakeRecoveryCounter, self.wakeRecoveryCounter &+ 1)
                }
            }
            self.bypassBluetoothRetryCooldown = false
            let state = self.pollState
            self.publish {
                self.scheduleNextPoll(from: state)
                guard self.isCurrentWakeRecovery(generation) else { return }
                if self.connected {
                    self.update(\.bluetoothRecoveryState, .idle)
                } else if retryIndex < Self.bluetoothWakeRetryDelays.count {
                    self.update(\.bluetoothRecoveryState, .reconnecting)
                    let delay = Self.bluetoothWakeRetryDelays[retryIndex]
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        self.performWakeRecoveryAttempt(generation: generation, retryIndex: retryIndex + 1)
                    }
                } else {
                    self.update(\.bluetoothRecoveryState, .idle)
                }
            }
        }
    }

    static let bluetoothWakeRetryDelays: [TimeInterval] = [0.3, 1.0, 2.0]
    /// io-queue only: the pure decision core of the poll loop — offline debounce, garbage
    /// rejection, charge confirmation. All the subtle logic lives (and is tested) there;
    /// this class just does the I/O and acts on the verdicts.
    private var pollState = BatteryPollStateMachine()

    /// Re-read notification authorization (launch, and whenever the app is refocused) so a
    /// low-battery alert isn't consumed while notifications are switched off.
    func refreshNotificationAuthorization() { lowBatteryNotifier.refreshAuthorization() }

    /// Debug builds only: `MACRAZER_MOCK_MOUSE=failing` shows the preview Cobra as connected
    /// and makes every change to it fail, as if Razer's software were blocking it. Never
    /// opens the real mouse. For trying the Razer software notice by hand.
    static let mockFailingMouse: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["MACRAZER_MOCK_MOUSE"] == "failing"
        #else
        return false
        #endif
    }()

    /// Debug builds only: a pretend mouse is shown, so the real one is never opened. The
    /// failing Cobra above, or the pretend Naga of `SideKeypadMock`.
    static var mockMouse: Bool { mockFailingMouse || SideKeypadMock.fromEnvironment != nil }

    func start() {
        if Self.mockMouse { loadPreviewState(); return }
        if let snapshot = lastBatterySnapshotStore.load() {
            lastBatterySnapshot = snapshot
            batteryPercent = snapshot.percent
            latestBatterySnapshotForIO = snapshot
        }
        wireHistory()
        lowBatteryNotifier.refreshAuthorization()
        // Started with the display already asleep (an update installed overnight): the first
        // read turns the lights off again, after the old copy put them back as it quit.
        displayDark = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        updateDisplaySleepLights()
        refreshAll()
        scheduleNextPoll(after: BatteryPollStateMachine.Cadence.settling)
        // The history and curve files are written on a throttle, and a Mac that sleeps and
        // then loses power never reaches `applicationWillTerminate`. Save on the way down.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.saveHistorySoon() }
        // Sleep is where a mouse most often disappears: switched off, or its dongle moved to
        // another machine. The poll may be minutes away by then, so ask as soon as we're up.
        // Unless nobody is there: a scheduled or Power Nap wake has no one to show it to, and
        // the read would count as activity (#142). The first input does it instead.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let now = Date()
            self.presenceLock.withLock { self.presence.woke(at: now) }
            if self.pollPause.didWake(awayForWakeCheck: self.away().forWakeCheck) == .wakeCheck {
                self.beginWakeRecovery()
            }
        }
        observeQuietScreens()
    }

    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var quietObservers: [(NotificationCenter, NSObjectProtocol)] = []

    // MARK: - Nobody at the Mac (#142)

    /// Every read counts as user activity to macOS and resets the display's idle timer, so
    /// the routine poll stops while nobody is there. See `UserPresence`.
    /// Recorded on `io` around each read, checked on main.
    private var presence = UserPresence(now: Date())
    private let presenceLock = NSLock()
    /// Main thread. The displays are asleep, the screen is locked, or another user has the
    /// session. Each one means nobody is at this session, whatever the counters say.
    private var screensAsleep = false
    private var screenLocked = false
    private var sessionInactive = false
    /// Main thread. Whether the poll is stopped, and whether a wake check waits (`PollPause`).
    private var pollPause = PollPause()

    /// Main thread. Also takes in the input counters, so call it when deciding, not in a loop.
    /// `forPoll` is for routine reads; `forWakeCheck` leaves the lock screen out (`PollPause`).
    private func away() -> (forPoll: Bool, forWakeCheck: Bool) {
        // The notification is the usual signal. The display's own state backs it up, for a
        // sleep where it didn't come, and for a dark wake, where the screens stay off.
        let screensOff = screensAsleep || CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let seconds = UserPresence.secondsSinceInput()
        let now = Date()
        let idle = presenceLock.withLock {
            presence.observe(secondsSinceInput: seconds, now: now)
            return presence.isAway(now: now)
        }
        let forWakeCheck = screensOff || idle || sessionInactive
        return (forWakeCheck || screenLocked, forWakeCheck)
    }

    func userIsAway() -> Bool { away().forPoll }

    private func lastRealInput() -> Date { presenceLock.withLock { presence.lastInput } }

    /// `io` only: brackets a read of the device, so input the reads themselves produce isn't
    /// taken for a person (`UserPresence`). Returns the call that ends the bracket.
    private func noteDeviceRead() -> () -> Void {
        presenceLock.withLock { presence.readStarted(at: Date()) }
        return { [self] in presenceLock.withLock { presence.readEnded(at: Date()) } }
    }

    private func observeQuietScreens() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping @Sendable (MouseController) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                body(self)
                self.resumeIfSomeoneIsBack()
            }
            quietObservers.append((center, token))
        }
        on(workspace, NSWorkspace.screensDidSleepNotification) {
            $0.screensAsleep = true
            $0.displayWentDark(true)
        }
        on(workspace, NSWorkspace.screensDidWakeNotification) {
            $0.screensAsleep = false
            // Takes the counters in first. `lastInput` leaves out what our own writes caused.
            _ = $0.away()
            $0.displaySleepGuard.displayWoke(at: Date(), lastInput: $0.lastRealInput())
            $0.update(\.lightsOffWakesDisplay, $0.displaySleepGuard.stopped)
            $0.displayWentDark(false)
        }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        on(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        on(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
    }

    // MARK: - Lights off with the display (#246)

    /// `io` only. Settable so tests use a scratch suite.
    var displaySleepLights = DisplaySleepLights()
    /// Main thread.
    private var displaySleepGuard = DimWakeGuard()
    /// Main thread. The display is asleep, for the lights. Not `screensAsleep`, which holds the
    /// poll: this one also starts from the display's own state at launch, and `pollTick`
    /// clears it if the wake notification came before anyone listened.
    private var displayDark = false
    /// This run may have turned the lights off and not put them back, for quitting, which asks from
    /// the main thread. Under the lock.
    private var lightsMaybeOff = false
    private let lightsMaybeOffLock = NSLock()
    /// How long quitting waits for the lights to come back on.
    static let lightsRestoreTimeout: TimeInterval = 2

    /// Main thread. The display went to sleep, or woke.
    func displayWentDark(_ dark: Bool) {
        displayDark = dark
        updateDisplaySleepLights()
    }

    /// Main thread. The display slept or woke, or the setting changed. Goes straight to the
    /// open mouse, so the lights come back with the display and not at the next poll. A mouse
    /// that isn't answering gets them back after its next answered read (`readBatterySync`).
    private func updateDisplaySleepLights() {
        let dark = displayDark && lightsOffWithDisplay && !displaySleepGuard.stopped
        // From before the first command goes out, since any of them could wake the display.
        if dark {
            displaySleepGuard.dimming(at: Date())
            lightsMaybeOffLock.withLock { lightsMaybeOff = true }
        }
        let body: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.displaySleepLights.setWantsDark(dark)
            // Again here: work queued before this may have cleared it since.
            if dark { self.lightsMaybeOffLock.withLock { self.lightsMaybeOff = true } }
            // Nothing to send: no bracket either, or the input that woke the display would be
            // taken for an echo of it.
            guard let dev = self.device, self.displaySleepLights.isDue(keys: self.displaySleepKeys(dev))
                    || (!dark && self.lightingResend.isDue) else { return }
            let readEnded = self.noteDeviceRead()
            defer { readEnded() }
            self.syncDisplaySleepLights()
            // A mouse that came back while the display slept still waits for its colour.
            self.syncLightingResend(.mouseAnswered)
        }
        // Coming back is worth interrupting a background read for. Going dark isn't.
        if dark { io.async(execute: body) } else { userCommand(body) }
    }

    /// `io` only. Only a mouse already open: one that isn't has nothing lit to turn off, and
    /// opening it here could hold the queue for seconds. The caller brackets it
    /// (`noteDeviceRead`): a second bracket inside the poll's would cut that one short.
    private func syncDisplaySleepLights() {
        guard !deviceTestActiveForIO, let dev = device else { return }
        let wasDark = displaySleepLights.wantsDark
        switch displaySleepLights.sync(dev, keys: displaySleepKeys(dev)) {
        case .nothing, .dimmed: break
        case .restored:
            lightsMaybeOffLock.withLock { lightsMaybeOff = false }
        case .failed:
            FileHandle.standardError.write(Data(
                "[MacRazer] lights \(wasDark ? "off" : "on") with the display: the mouse didn't answer\n".utf8))
        }
    }

    // MARK: - Colour back after a Bluetooth reconnect

    /// `io` only.
    private var lightingResend = BluetoothLightingResend()
    /// `io` only. Counts first sends, so a second one left over from an earlier wake is dropped.
    private var lightingResendGeneration = 0

    /// `io` only. Sends the saved colour again if this Bluetooth connection still owes it.
    // idle: at most one one-shot per reconnect or wake, for the second send, then nothing.
    private func syncLightingResend(_ occasion: BluetoothLightingResend.Occasion) {
        guard !deviceTestActiveForIO, let dev = device else { return }
        let saved = historyKey.flatMap(lightingStore.load(forDevice:))
        switch lightingResend.sync(dev, saved: saved, occasion: occasion, heldDark: displaySleepLights.wantsDark) {
        case .nothing, .sentAgain: break
        case .sent:
            lightingResendGeneration &+= 1
            let generation = lightingResendGeneration
            io.asyncAfter(deadline: .now() + BluetoothLightingResend.settleDelay) { [weak self] in
                guard let self, self.lightingResendGeneration == generation else { return }
                let readEnded = self.noteDeviceRead()
                defer { readEnded() }
                self.syncLightingResend(.settled)
            }
        case .failed:
            FileHandle.standardError.write(Data("[MacRazer] colour after a reconnect: the mouse didn't take it\n".utf8))
        }
    }

    /// `io` only.
    private func displaySleepKeys(_ dev: any RazerTransport) -> [String] {
        DisplaySleepLights.keys(for: historyKey, pid: dev.productID)
    }

    /// `io` only. A brightness was just set on purpose, so there is nothing to put back.
    private func forgetDimmedLights(_ dev: any RazerTransport) {
        displaySleepLights.forget(keys: displaySleepKeys(dev))
        lightsMaybeOffLock.withLock { lightsMaybeOff = false }
    }

    /// `io` only. One light's brightness was just set on purpose. The quit flag stays up: the
    /// others may still have theirs to get back.
    private func forgetDimmedLight(_ led: UInt8, _ dev: any RazerTransport) {
        displaySleepLights.forget(led: led, keys: displaySleepKeys(dev))
    }

    /// Called from `applicationWillTerminate`: nothing would turn the lights back on with
    /// MacRazer closed. Waits at most `lightsRestoreTimeout`. If that isn't enough, the next
    /// launch restores them.
    func restoreLightsForQuit() {
        guard lightsMaybeOffLock.withLock({ lightsMaybeOff }) else { return }
        let done = DispatchSemaphore(value: 0)
        userCommand { [weak self] in
            defer { done.signal() }
            self?.displaySleepLights.setWantsDark(false)
            self?.syncDisplaySleepLights()
        }
        _ = done.wait(timeout: .now() + Self.lightsRestoreTimeout)
    }

    /// Main thread. If the poll stopped for an empty desk and someone is back, read now: a
    /// mouse switched off meanwhile still shows connected with its remaps live until then.
    private func resumeIfSomeoneIsBack() {
        guard pollPause.paused || pollPause.wakeCheckDeferred, !deviceTestActive else { return }
        let away = away()
        guard let action = pollPause.someoneMayBeBack(away: away.forPoll, awayForWakeCheck: away.forWakeCheck)
        else { return }
        pollTimer?.invalidate()
        pollTimer = nil
        switch action {
        case .wakeCheck: beginWakeRecovery()
        case .poll: pollTick()
        }
    }

    /// Writes the throttled history and curve out without waiting. The Mac is going to sleep
    /// either way; if the queue is mid-read this lands a moment later, or on wake.
    private func saveHistorySoon() {
        io.async { [weak self] in
            self?.history.saveNow()
            self?.curveModel?.saveNow()
            if let snapshot = self?.latestBatterySnapshotForIO {
                self?.lastBatterySnapshotStore.save(snapshot, force: true)
            }
        }
    }

    /// Hooks `history` to log finished discharge cycles into `cycleHistory` and per-interval
    /// dwell time into `curveModel`, and republishes a snapshot for the view. Re-run whenever
    /// `history`/`cycleHistory` are swapped for a new device.
    private func wireHistory() {
        history.onCycleFinished = { [weak self] samples in
            self?.cycleHistory.recordFinishedCycle(samples: samples)
            // The cycle ended, so whatever dwell the curve model had open at the current
            // percent will never complete — drop it so it can't skew a later cycle's mean.
            self?.curveModel?.observationInterrupted()
            guard let self else { return }
            let cycles = self.cycleHistory.cycles
            let avg = self.cycleHistory.averageCycleDuration.map { $0 / 3600 }
            self.publish { self.pastCycles = cycles; self.averageCycleHours = avg }
        }
        // Reads `self.curveModel` dynamically each call, so it stays correct even when only
        // `curveModel` (not `history`) changes — no separate rewiring needed for that case.
        history.onInterval = { [weak self] from, to, duration in
            self?.curveModel?.record(fromPercent: from, toPercent: to, duration: duration)
        }
        history.onObservationGap = { [weak self] in
            self?.curveModel?.observationInterrupted()
        }
    }

    /// Self-rescheduling poll loop. Scheduled on the common run-loop modes so it keeps firing
    /// even while the menu/popover is being tracked.
    // idle: the battery poll, rescheduled by `pollTick`. With nobody there it pauses (`pausePoll`), and its cadence backs off.
    private func scheduleNextPoll(after interval: TimeInterval) {
        pollTimer?.invalidate()
        pollPause.didSchedule()
        // A poll already on the device queue when a test began still lands here when it
        // finishes. `endDeviceTest` restarts the loop.
        guard !deviceTestActive else { pollTimer = nil; return }
        let t = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            self?.pollTick()
        }
        // A tenth of the wait, so macOS can fold the poll's wakeup in with others' for
        // battery life. No cadence here depends on being exact.
        t.tolerance = interval / 10
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    /// Main thread. Schedules from what the last read found (`state`, a copy taken on `io`)
    /// and whether anyone is at the Mac. Nobody there stops the poll (#142).
    private func scheduleNextPoll(from state: BatteryPollStateMachine) {
        if let next = state.nextPollInterval(pointerActive: Self.pointerIsInUse(), userAway: userIsAway()) {
            scheduleNextPoll(after: next)
        } else {
            pausePoll()
        }
    }

    /// Main thread. Stops reading the mouse and only looks for someone coming back, by the
    /// window server's input counters. Nothing goes to the device until they do.
    private func pausePoll() {
        pollTimer?.invalidate()
        guard !deviceTestActive else { pollTimer = nil; return }
        pollPause.didPause()
        let interval = BatteryPollStateMachine.Cadence.awayCheck
        // idle: this is the idle state: the window server's input counters, read every `awayCheck`; nothing goes to the mouse.
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.resumeIfSomeoneIsBack()
        }
        t.tolerance = interval / 5
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    /// Whether the pointer has been used recently, by any device (see `Cadence.inUse`).
    /// `CGEventSource` answers from the window server's own bookkeeping: no event tap, no
    /// callbacks, no permission. Movement settles it nearly every time; clicks and scrolls
    /// are only asked about once movement has gone quiet, for a hand that clicks without
    /// moving.
    private static func pointerIsInUse() -> Bool {
        let window = BatteryPollStateMachine.Cadence.pointerActiveWindow
        for type in [CGEventType.mouseMoved, .leftMouseDown, .scrollWheel] {
            if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) < window {
                return true
            }
        }
        return false
    }

    private func pollTick() {
        if displayDark, !screensAsleep, CGDisplayIsAsleep(CGMainDisplayID()) == 0 {
            displayWentDark(false)
        }
        let state = away()
        let away = state.forPoll
        // Back after a wake that found nobody there: the wake check does this read, with the
        // Bluetooth cooldown lifted, rather than an ordinary poll.
        if pollPause.timerFired(awayForWakeCheck: state.forWakeCheck) == .wakeCheck {
            beginWakeRecovery()
            return
        }
        io.async { [weak self] in
            guard let self else { return }
            // The timer was set while someone was there, and they may have left since, or
            // the Mac slept in between. Stop here unless a failure still needs its second
            // read (`nextPollInterval` decides that, as it does for the schedule).
            if away, self.pollState.nextPollInterval(pointerActive: false, userAway: true) == nil {
                self.publish { self.pausePoll() }
                return
            }
            self.readBatterySync()
            // Fast while settling or just dropped, slow once connected (faster while the
            // pointer is in use), and backing off when the mouse stays unreachable. See
            // `BatteryPollStateMachine.Cadence`.
            let state = self.pollState
            self.publish { self.scheduleNextPoll(from: state) }
        }
    }

    // MARK: - Reads

    /// Main-thread only (timer/popover callbacks): prevents the 2s popover timer from
    /// stacking reads while one is still grinding through the retry ladder — with a mouse
    /// that answers slowly (or a dongle answering with stale reports), each read can take
    /// seconds, and unconditionally enqueueing every tick would grow the serial io queue's
    /// backlog without bound, delaying user writes by minutes.
    private var settingsReadQueued = false

    /// Settings (DPI + polling) only — no spinner. Call on the main thread.
    func refreshSettings() {
        guard !Self.mockMouse else { return }
        guard !settingsReadQueued, !deviceTestActive else { return }
        settingsReadQueued = true
        io.async { [weak self] in
            guard let self else { return }
            self.readSettingsSync()
            self.publish { self.settingsReadQueued = false }
        }
    }

    private var settingsTimer: Timer?

    /// Called when the popover shows/hides. While it's open we re-read DPI/polling every
    /// couple of seconds so on-mouse changes (e.g. the DPI-cycle button) reflect live.
    func setPopoverVisible(_ visible: Bool) {
        popoverVisible = visible
        settingsTimer?.invalidate()
        settingsTimer = nil
        guard visible, !deviceTestActive else { return }
        // While the mouse is unreachable the poll backs off, so a mouse woken just before
        // opening the popover could otherwise still read offline. Looking is a good moment
        // to check.
        checkIfOffline()
        // Offline, the check above has already read and rescheduled.
        if connected { resumeIfSomeoneIsBack() }
        refreshSettings()
        // idle: only while the popover is open, and skipped while the user is away.
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            // A popover left open on an empty desk would keep the display awake too (#142).
            guard let self, !self.userIsAway() else { return }
            self.refreshSettings()
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        settingsTimer = t
    }

    /// Immediate check triggered by an IOKit plug/unplug event. On a removal we pass
    /// `immediateOffline` so the disconnect shows at once (bypassing the timeout debounce,
    /// since a USB termination is definitive). Also realigns the poll cadence.
    func forceCheck(immediateOffline: Bool) {
        if Self.mockMouse { return }
        io.async { [weak self] in
            guard let self else { return }
            // A plug event is the only way a different unit can turn up on an interface we
            // already know, so the cached serial is no longer evidence of which mouse it is.
            self.knownSerial = nil
            self.serialAbsent = nil
            self.serialRefusals = nil
            self.serialUnanswered = nil
            // A cable plugged in may take a few seconds to answer (`scheduleCableRecheck`).
            self.cableRechecksLeft = Self.cableRechecks
            // Not mid-test: the steps must all talk to the device the test started on. Read
            // here on `io`, not when the event came in, so a test that began in between counts.
            if !self.deviceTestActiveForIO { self.releaseDeviceIfOutranked() }
        }
        checkNow(immediateOffline: immediateOffline)
    }

    /// Must be called on `io`. Selection only ranks devices when it opens one, so a mouse
    /// plugged in after the app opened something else (a keypad, a pad, a device it doesn't
    /// know) never took over until relaunch (#75). On a plug event, let go of an open device
    /// the registry doesn't know when selection now picks a known mouse; the check that
    /// follows opens it. A known mouse is dropped this way only for its own cable, and only
    /// once the cable answers: until then the dongle, which works, is left alone and the
    /// cable is tried again soon (`scheduleCableRecheck`).
    private func releaseDeviceIfOutranked() {
        guard let current = device, !current.isBluetooth else { return }
        let best = try? HIDDevice.controlInterface(vendorId: Razer.vendorId)
        guard Self.isOutranked(currentPID: current.productID, currentLocation: current.locationID,
                               best: best.map { (HIDDevice.productID(of: $0), HIDDevice.locationID(of: $0)) })
        else { return }
        if let best, RazerDevices.isCable(HIDDevice.productID(of: best), ofDongle: current.productID),
           !HIDDevice.cableAnswers(best) {
            scheduleCableRecheck()
            return
        }
        current.close()
        device = nil
    }

    /// How many more times to try the cable after a fall back to its dongle. Reset on each
    /// plug event, so a cable that never answers costs a few reopens, not one every poll.
    private var cableRechecksLeft = 0
    private static let cableRechecks = 5
    private static let cableRecheckDelay: TimeInterval = 2

    /// Must be called on `io`. The cable didn't answer, often a mouse still switching over,
    /// so the app stayed on (or went back to) the dongle. A plug event checks only once, and
    /// a dongle that keeps answering never errors into a reopen, so try the cable again soon.
    /// A recheck that lands mid-test is skipped; `endDeviceTest` starts them over.
    // idle: at most `cableRechecks` (5) one-shots after a change on the cable, rescheduled
    // through `checkNow`.
    private func scheduleCableRecheck() {
        guard cableRechecksLeft > 0 else { return }
        cableRechecksLeft -= 1
        io.asyncAfter(deadline: .now() + Self.cableRecheckDelay) { [weak self] in
            guard let self, !self.deviceTestActiveForIO else { return }
            self.releaseDeviceIfOutranked()
            if self.device == nil { self.checkNow(immediateOffline: false) }
        }
    }

    /// Whether the open device should give way to `best`, selection's pick right now: an
    /// unknown device to a mouse the registry knows, or a dongle to its own mouse's cable.
    /// Not when selection finds nothing: an unplugged device fails its own reads.
    static func isOutranked(currentPID: Int, currentLocation: Int, best: (pid: Int, location: Int)?) -> Bool {
        guard let best, best.pid != currentPID || best.location != currentLocation else { return false }
        // The cable plugged into a mouse on its dongle: the same mouse, moved to the better link.
        if RazerDevices.isCable(best.pid, ofDongle: currentPID) { return true }
        return RazerDevices.info(pid: currentPID) == nil && RazerDevices.info(pid: best.pid) != nil
    }

    /// Main-thread only. A check is already on its way; don't queue another behind it.
    private var offlineCheckQueued = false

    /// Checks at once if the mouse is currently offline, for moments that suggest it may be
    /// back: the popover opening, or a remapped button being pressed. Main thread. Repeated
    /// calls while one check is pending are dropped, so clicking away at a button that isn't
    /// answering can't pile reads up on the serial queue.
    func checkIfOffline() {
        guard !connected, !offlineCheckQueued else { return }
        offlineCheckQueued = true
        io.async { [weak self] in
            guard let self else { return }
            self.readBatterySync()
            let state = self.pollState
            self.publish {
                self.offlineCheckQueued = false
                self.scheduleNextPoll(from: state)
            }
        }
    }

    /// Reads the battery now and realigns the poll cadence to the result.
    private func checkNow(immediateOffline: Bool) {
        io.async { [weak self] in
            guard let self else { return }
            self.readBatterySync(immediateOffline: immediateOffline)
            let state = self.pollState
            self.publish { self.scheduleNextPoll(from: state) }
        }
    }

    /// The online support list changed what the connected mouse still needs (`SupportList`).
    /// Main thread, like every publish.
    func supportListChanged() {
        update(\.deviceSupported, deviceID.map(RazerDevices.fullySupported(pid:)) ?? true)
    }

    /// Full refresh (battery + settings) with the spinner — used by the refresh button.
    /// Re-reads DPI/poll so on-mouse changes (e.g. middle-button DPI cycling) show up.
    func refreshAll() {
        // The user asked, or it's the one at launch or after a device test, so a mouse macOS refused earlier is tried again.
        HIDOpenGate.shared.userLooked()
        guard !deviceTestActive else { return }
        publish { self.isRefreshing = true }
        io.async { [weak self] in
            guard let self else { return }
            self.readBatterySync()
            self.readSettingsSync()
            // Keep the spinner visible long enough to read as feedback — but pace it on the
            // main queue, never by sleeping the serial io queue (that would delay any queued
            // device command, e.g. a DPI write right after tapping refresh).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.isRefreshing = false }
        }
    }

    /// Runs on `io`. Performs the HID reads, feeds the outcome to `pollState` (where every
    /// decision rule lives — see `BatteryPollStateMachine`), and acts on the verdict.
    private func readBatterySync(immediateOffline: Bool = false) {
        // The mock mouse stays connected: only changes to it fail.
        if Self.mockMouse { return }
        let readEnded = noteDeviceRead()
        defer { readEnded() }
        let outcome: BatteryPollStateMachine.ReadOutcome
        var errText: String?
        var held = false
        /// The charging flag as the device reported it this tick, or nil when the charging
        /// read itself failed. The verdict's `isCharging` is the two-poll-*confirmed* one,
        /// which resets on any transient read failure — so a docked mouse looks "not
        /// charging" on the first good poll after one. That's harmless for the history reset
        /// the confirmation guards, but it would fire a false "battery low" while the mouse
        /// sits on the charger, and blink the menu bar bolt off for a whole poll cycle.
        /// Nil is kept distinct from false: the mouse refuses commands around sleep exactly
        /// when it's most likely docked, so "read failed" must not read as "on battery".
        var observedCharging: Bool?
        do {
            let dev = try retrySerialIfDue(ensureDevice())
            if !ioHasBattery {
                // Battery-less mice (wired-only): a DPI read is the alive-check; no battery UI.
                do {
                    _ = try dev.sendWithRetry(RazerCommands.dpiRead(oneByte: RazerDevices.usesOneByteDPI(pid: dev.productID)).report)
                } catch HIDDevice.HIDError.commandFailed, HIDDevice.HIDError.notSupported {
                    // Refused ≠ dead: a failure/not-supported reply proves the link is up,
                    // which is all this check needs (some firmwares may reject this exact
                    // DPI variant while everything else works).
                }
                outcome = .aliveNoBattery
            } else {
                let raw: UInt8
                do {
                    raw = try dev.sendWithRetry(RazerCommands.getBatteryLevel()).arguments[1]
                } catch HIDDevice.HIDError.commandFailed, HIDDevice.HIDError.notSupported {
                    // The device answered — the link is alive — but refused the command
                    // (seen on the HyperSpeed around sleep). Pre-validation builds parsed
                    // these replies as all-zeros; raw 0 keeps taking that grace path
                    // rather than flapping to offline with disconnect sounds.
                    raw = 0
                }
                // Charging status only matters alongside a real battery value — skip it on
                // the raw==0 grace ticks so the fast not-ready poll loop stays one command
                // per tick against an already-fragile (waking/refusing) link. A failed read
                // counts as not-charging. (A garbage-rejected tick still pays for the extra
                // command — bounded at two ticks per episode, not worth pre-empting the
                // state machine's decision here.)
                // raw == 0 is the grace tick (device refused the level read): no charging
                // query is issued, so the state is genuinely unknown rather than false.
                // An AA-cell mouse refuses the charging read every time (0x05), so it isn't
                // sent: one command per tick, and the mouse is known not to be charging.
                if raw != 0 && !ioCanCharge {
                    observedCharging = false
                } else {
                    let chargeReply = raw == 0 ? nil : try? dev.sendWithRetry(RazerCommands.getChargingStatus())
                    observedCharging = raw == 0 ? nil : chargeReply.map { $0.arguments[1] != 0 }
                }
                let charging = observedCharging ?? false
                outcome = .battery(raw: raw, charging: charging)
            }
        } catch {
            releaseDeviceIfNeeded(after: error)
            errText = String(describing: error)
            held = HIDDevice.isHeldByAnotherApp(error)
            // No Razer mouse present at all (vs. present-but-asleep timeout).
            let gone: Bool = { if case HIDDevice.HIDError.notFound = error { return true }; return false }()
            outcome = .failure(deviceGone: gone)
        }

        let verdict = pollState.handle(outcome, immediateOffline: immediateOffline)
        // Driver mode rides on the poll rather than a timer of its own: a read that went
        // through is a moment to engage it on a new connection or check it is still there
        // (`DpiDriverModeBook`), and a mouse gone offline has lost it.
        defer {
            switch verdict {
            case .reading, .aliveNoBattery:
                syncDpiDriverMode(.mouseAnswered)
                syncDisplaySleepLights()
                syncLightingResend(.mouseAnswered)
            case .offline: dpiDriverModeConnectionLost()
            case .notReady, .pendingOffline: break
            }
        }
        switch verdict {
        case .aliveNoBattery:
            // A battery-less (wired) mouse can't be charging — without this the menu bar
            // bolt survives a swap from a charging wireless mouse and never clears.
            publishConnected {
                self.update(\.batteryPercent, nil)
                self.update(\.charging, false)
            }

        case .notReady:
            // Keep the last known value on screen; the fast poll cadence retries shortly.
            publishConnected {}

        case .reading(let pct, let isCharging, let recordSample):
            if recordSample { history.record(percent: pct, charging: isCharging) }
            let estimateHours = isCharging ? nil : history.estimateHoursRemaining(currentPercent: pct, curveModel: curveModel)
            let snapshot = LastBatterySnapshot(
                deviceKey: historyKey ?? String(format: "%04x", device?.productID ?? 0),
                productID: device?.productID ?? 0,
                deviceName: device?.productName ?? "Razer Mouse",
                percent: pct,
                observedAt: Date(),
                estimatedHoursRemaining: estimateHours,
                wasCharging: isCharging
            )
            let previousSnapshot = latestBatterySnapshotForIO?.deviceKey == snapshot.deviceKey
                ? latestBatterySnapshotForIO : lastBatterySnapshotStore.load(snapshot.deviceKey)
            lastBatterySnapshotStore.save(snapshot, previous: previousSnapshot)
            latestBatterySnapshotForIO = snapshot
            let estimate = isCharging ? "Charging" : snapshot.estimateText
            let snap = historySnapshot()
            let chargingNow = observedCharging // immutable capture for the @Sendable publish block
            publishConnected {
                // A real reading proves the mouse is responding again — a stale "couldn't
                // apply" banner would now be lying (polls clear it within ~15s of a wake).
                self.update(\.profileApplyFailed, false)
                self.update(\.batteryPercent, pct)
                if !snapshot.sameDisplayedState(as: self.lastBatterySnapshot) {
                    self.update(\.lastBatterySnapshot, snapshot)
                }
                // Published for display (menu bar bolt, popover badge) off the *observed*
                // flag, not the debounced one: the debounce exists to guard the destructive
                // history reset below, and applying it here blinks the bolt off for a full
                // poll cycle after any transient failure. An unknown read holds the last
                // known state rather than claiming discharge.
                if let chargingNow { self.update(\.charging, chargingNow) }
                self.lowBatteryNotifier.notify(deviceKey: self.deviceKey, deviceName: self.deviceName,
                                               percent: pct, charging: chargingNow)
                self.update(\.timeEstimate, estimate)
                self.update(\.batterySamples, snap.samples)
                self.update(\.previousCycleSamples, snap.previous)
                self.update(\.dischargeRatePerHour, snap.rate)
                self.update(\.cycleStartedAt, snap.cycleStart)
                self.update(\.cycleStartedPercent, snap.cycleStartPct)
                self.update(\.bluetoothMouse, nil)
            }

        case .pendingOffline:
            FileHandle.standardError.write(Data(
                "[MacRazer] battery read failed (\(pollState.consecutiveFailures)): \(errText ?? "?")\n".utf8))

        case .offline(let gone):
            FileHandle.standardError.write(Data(
                "[MacRazer] battery read failed (\(pollState.consecutiveFailures)): \(errText ?? "?")\n".utf8))
            // Can't reach a Razer mouse — is one sitting on Bluetooth instead?
            let btStatus = HIDDevice.bluetoothRazerMouse().map {
                BluetoothMouseStatus($0, authorization: CBManager.authorization)
            }
            let err = errText
            let isHeld = held
            publish {
                let wasConnected = self.connected
                self.update(\.connected, false)
                // Nothing on the USB side will say when a mouse behind its dongle wakes up,
                // but the mouse itself will, the moment it moves.
                self.inputWatcher.start()
                // An unreachable mouse isn't charging as far as we know — leaving this set
                // strands the menu bar bolt on (dimmed) indefinitely after a disconnect.
                self.update(\.charging, false)
                self.update(\.lastError, err)
                self.update(\.heldByAnotherApp, isHeld)
                self.update(\.bluetoothMouse, btStatus)
                // The DPI Cycle assignment read before the mouse went away says nothing about
                // what it holds when it comes back (firmware can reset it). Forget it, so the F20
                // bridge stays unconfirmed until it's read again.
                self.update(\.dpiCycleButtonBinding, nil)
                self.update(\.dpiCycleButtonRestorable, false)
                self.update(\.remappedSideButtons, [])
                self.update(\.sideButtonResetError, nil)
                self.update(\.sideButtonResetDone, nil)
                self.update(\.offersQuarterPollRate, false)
                // Same for the sleep timeout and the low battery threshold: the controls wait
                // for a fresh read, and an error from a change before the disconnect doesn't
                // carry over to the next connection.
                self.update(\.sleepTimeout, nil)
                self.update(\.sleepTimeoutError, nil)
                self.update(\.lowBatteryThreshold, nil)
                self.update(\.lowBatteryThresholdError, nil)
                if gone {
                    self.update(\.deviceName, nil)
                    self.update(\.deviceID, nil)
                    self.update(\.deviceKey, nil)
                    self.update(\.linkSighting, nil)
                    self.update(\.deviceIsBluetooth, false)
                    self.update(\.activeDpiStage, nil)
                }
                self.updateStatusText()
                if self.hasBaseline && wasConnected { self.playSound(connected: false) }
                self.hasBaseline = true
            }
        }
    }

    /// Main-queue publish shared by every "device is reachable" verdict: the connection
    /// flag, error reset, first-baseline and connect-sound handling. `alsoSet` runs inside
    /// the same block, before the status text refresh.
    private func publishConnected(alsoSet: @escaping @Sendable () -> Void) {
        publish {
            let wasConnected = self.connected
            self.update(\.connected, true)
            if !wasConnected { self.connectedSince = Date() }
            self.update(\.bluetoothRecoveryState, .idle)
            self.update(\.lastError, nil)
            self.update(\.heldByAnotherApp, false)
            self.inputWatcher.stop() // in use again: its reports would be a wake-up per movement
            alsoSet()
            self.updateStatusText()
            if self.hasBaseline && !wasConnected {
                self.playSound(connected: true)
                // A sleeping BLE mouse may answer the battery probe before its vendor
                // channel is ready. Queue a focused settings pass after the connection
                // state is published so DPI, binding and power controls converge quickly.
                DispatchQueue.main.async { [self] in
                    guard self.deviceIsBluetooth,
                          self.deviceID.map(RazerDevices.supportsStageEditing(pid:)) == true else { return }
                    self.refreshSettings()
                }
            }
            self.hasBaseline = true
        }
    }

    /// Subtle system sound on a connection-state change. "Pop" pairs with "Submarine" —
    /// both soft and rounded. (System sounds live in /System/Library/Sounds; swap the names
    /// here to taste — e.g. "Bottle", "Tink", "Hero" for connect.)
    private static let connectSound = NSSound.Name("Pop")
    private static let disconnectSound = NSSound.Name("Submarine")
    /// Plays the connect (true) or disconnect (false) sound. Main thread. Swapped out by tests,
    /// so they can check that the setting really gates `playSound`.
    var playConnectionSound: (Bool) -> Void = { connected in
        NSSound(named: connected ? MouseController.connectSound : MouseController.disconnectSound)?.play()
    }

    func playSound(connected: Bool) {
        guard connectionSoundsEnabled else { return }
        playConnectionSound(connected)
    }

    /// Runs on `io`. Per-feature errors (failure/not-supported — e.g. no brightness on the
    /// Atheris) skip just that value, so the others still update; link-level errors
    /// (timeouts, stale reports) abort the remaining reads — grinding three more full retry
    /// ladders against a dead link would occupy the serial queue for seconds and delay any
    /// queued user write. Battery refresh surfaces connection errors; this can fail quietly.
    private func readSettingsSync() {
        let readEnded = noteDeviceRead()
        defer { readEnded() }
        guard let dev = try? ensureDevice() else { return }
        var linkDead = false
        func read<T>(_ report: RazerReport, _ parse: (RazerReport) -> T) -> T? {
            // Stand down the moment a tap is waiting. Whatever is skipped here is read again
            // by the next poll, and a stale DPI reading for two seconds costs less than a
            // slider that does nothing for a second.
            guard !linkDead, !self.userWorkPending else { return nil }
            do { return parse(try dev.sendWithRetry(report)) }
            catch HIDDevice.HIDError.commandFailed, HIDDevice.HIDError.notSupported {
                return nil // this feature only — the device answered, keep reading others
            } catch {
                linkDead = true
                return nil
            }
        }
        // The slots the app writes DPI and lighting to (`dpiSlot`, `lightingSlot`), read once
        // and only on the models that follow the slot in use. A refused read means slot 1, as
        // for the writes.
        let followsDPI = RazerDevices.dpiInActiveSlot.contains(dev.productID)
        let followsLighting = RazerDevices.lightsInActiveSlot.contains(dev.productID)
        let followsPolling = RazerDevices.pollingInActiveSlot.contains(dev.productID)
        let activeSlot = followsDPI || followsLighting || followsPolling
            ? (read(DeviceTestSteps.activeSlotRead) { ActiveSlotChannel.slot(from: $0) } ?? nil) ?? Razer.varstore
            : Razer.varstore
        let dpiSlot = followsDPI ? activeSlot : Razer.varstore
        let oneByteDPI = RazerDevices.usesOneByteDPI(pid: dev.productID)
        let stagesReport = oneByteDPI ? nil : read(ActiveSlotChannel.pointed(RazerCommands.getDPIStages(), at: dpiSlot)) { $0 }
        let stages = stagesReport.map { RazerCommands.parseDPIStages($0) } ?? []
        let stagesReadOnly = (dev as? BluetoothDevice)?.stagesAreReadOnly ?? false
        // Over Bluetooth the current DPI *is* the active stage: both reads are the same
        // stage-table request (`BLEProtocol`), so take it from the one already made.
        let activeDpiStage: Int? = dev.isBluetooth
            ? stagesReport.flatMap { r in
                let active = RazerCommands.parseActiveDPIStage(r)
                return stages.indices.contains(active) ? active : nil
            }
            // Over USB the active byte is one of the table's own stage numbers. Only read on
            // models whose stages can be edited, where a chip click also sets it.
            : RazerDevices.supportsUSBStageEditing(pid: dev.productID)
                ? stagesReport.flatMap { RazerCommands.parseDPIStageTable($0)?.activeIndex }
                : nil
        let dpiRead = RazerCommands.dpiRead(oneByte: oneByteDPI)
        let d: Int? = dev.isBluetooth
            ? activeDpiStage.map { stages[$0] }
            : read(ActiveSlotChannel.pointed(dpiRead.report, at: dpiSlot)) { Int(dpiRead.parse($0).x) }
        let pollRead = RazerCommands.pollingRateRead(command: RazerDevices.pollingCommand(pid: dev.productID))
        let p = read(ActiveSlotChannel.pointed(pollRead.report, at: followsPolling ? activeSlot : Razer.varstore), pollRead.parse)
        let brightnessLedRead = RazerDevices.brightnessLed(pid: dev.productID)
        let lightSlot = followsLighting ? activeSlot : Razer.varstore
        var bRead = RazerDevices.hasBrightness(pid: dev.productID)
            ? read(ActiveSlotChannel.pointed(RazerCommands.getBrightness(led: RazerDevices.brightnessReadLed(pid: dev.productID, for: brightnessLedRead)),
                                             at: lightSlot)) { RazerCommands.brightnessPercent(fromRaw: $0.arguments[2]) }
            : nil
        // Each light's own level, where they can differ. `brightnessLed` was just read.
        var levelsRead: [UInt8: Int] = [:]
        if let lights = RazerDevices.separateLights[dev.productID] {
            levelsRead[brightnessLedRead] = bRead
            for led in lights.map(\.led) where led != brightnessLedRead {
                levelsRead[led] = read(ActiveSlotChannel.pointed(RazerCommands.getBrightness(led: led), at: lightSlot)) {
                    $0.arguments[1] == led ? RazerCommands.brightnessPercent(fromRaw: $0.arguments[2]) : nil
                } ?? nil
            }
            // Cut short, by a dead link or a waiting tap: one light's level would pass for the
            // whole mouse's, and clear a profile that never drifted. The next read has them all.
            if levelsRead.count < lights.count, linkDead || self.userWorkPending {
                levelsRead = [:]
                bRead = nil
            }
        }
        // On a dock, ask the mouse on it again when nothing is known yet (it was silent when
        // the dock opened), or when this read no longer matches what it said: an answer
        // where it had no lights, or a refusal where it had. A different mouse may be there
        // now. Only while the link is up, so this read was heard, and nothing is waiting.
        // An unlit mouse also gets asked now and then: the one read here is on a single
        // group, and a lit mouse swapped in may answer only on others.
        if RazerDevices.lightingFollowsDockedMouse.contains(dev.productID) { dockPollsSinceProbe += 1 }
        if RazerDevices.lightingFollowsDockedMouse.contains(dev.productID), !linkDead, !self.userWorkPending,
           RazerDevices.shouldReprobeDock(known: RazerDevices.dockedLightingLeds(pid: dev.productID),
                                          brightnessAnswered: bRead != nil,
                                          pollsSinceProbe: dockPollsSinceProbe) {
            probeDockedLighting(dev, keepingWhatWasKnown: true)
            let lit = RazerDevices.hasLighting(pid: dev.productID)
            publish { self.update(\.deviceHasLighting, lit) }
            // A read on a group the mouse no longer leads with says nothing about its
            // brightness, and would clear a profile that never drifted.
            if RazerDevices.brightnessLed(pid: dev.productID) != brightnessLedRead { bRead = nil }
        }
        // Off with the display, or not back on yet: the popover and the active profile go by
        // the brightness it goes back to, not the 0 it holds meanwhile.
        if bRead != nil, let held = displaySleepLights.heldBrightness(led: brightnessLedRead, keys: displaySleepKeys(dev)) {
            bRead = RazerCommands.brightnessPercent(fromRaw: held)
        }
        for led in levelsRead.keys {
            if let held = displaySleepLights.heldBrightness(led: led, keys: displaySleepKeys(dev)) {
                levelsRead[led] = RazerCommands.brightnessPercent(fromRaw: held)
            }
        }
        let levels = levelsRead
        let b = levels.values.max() ?? bRead
        let sleep: Int? = {
            // Over USB the idle time, as the mouse holds it even outside OpenRazer's 60-900 s
            // (like the low battery threshold): the controls stay usable, and the popover
            // pins the slider and shows the real value.
            if !dev.isBluetooth, RazerDevices.supportsIdleTime(pid: dev.productID) {
                return read(RazerCommands.getIdleTime(), RazerCommands.parseIdleTime)
            }
            guard RazerDevices.supportsSleepTimeout(pid: dev.productID),
                  let bluetooth = dev as? BluetoothDevice,
                  !linkDead, !self.userWorkPending else { return nil }
            do { return try bluetooth.readSleepTimeout() }
            catch HIDDevice.HIDError.timeout { linkDead = true; return nil }
            catch { return nil }
        }()
        let lowBattery: Int? = !dev.isBluetooth && RazerDevices.supportsLowBatteryThreshold(pid: dev.productID)
            ? read(RazerCommands.getLowBatteryThreshold(), RazerCommands.parseLowBatteryThreshold)
            : nil
        publish {
            if let d { self.update(\.dpi, d) }
            if let p {
                self.update(\.pollRate, p)
                if p == 250 { self.update(\.offersQuarterPollRate, true) }
            }
            if levels.isEmpty {
                if let b { self.update(\.brightness, b) }
            } else {
                let known = self.lightLevels.merging(levels) { _, read in read }
                self.update(\.lightLevels, known)
                self.update(\.brightness, known.values.max() ?? self.brightness)
            }
            if !stages.isEmpty {
                self.update(\.dpiStages, stages)
                self.update(\.dpiStagesReadOnly, stagesReadOnly)
            }
            self.update(\.activeDpiStage, activeDpiStage)
            if let sleep { self.update(\.sleepTimeout, sleep) }
            if let lowBattery { self.update(\.lowBatteryThreshold, lowBattery) }
            // The mouse's own controls change config behind the app's back (the DPI-cycle
            // button; onboard memory surviving an app restart). If what we just read
            // contradicts the active profile, its checkmark is a lie — clear it. Comparing
            // against the PROFILE's stored values (not the previous published ones) keeps
            // the launch-time restore honest without clearing it on the first read.
            if let id = self.activeProfileID,
               let active = self.profiles.first(where: { $0.id == id }) {
                let dpiDrifted = d.map { $0 != active.dpi } ?? false
                let pollDrifted = active.appliesPollRate
                    && (p.map { $0 != active.pollRate
                        && $0 != RazerDevices.profilePollingRate(active.pollRate, pid: self.deviceID) } ?? false)
                let brightnessDrifted = Self.brightnessDrifted(from: active, deviceHasLighting: self.deviceHasLighting,
                                                               brightness: b, levels: levels)
                if dpiDrifted || pollDrifted || brightnessDrifted {
                    self.clearActiveProfileIfNeeded()
                }
            }
        }
    }

    // MARK: - Device test

    /// Main thread. True while the device test holds the mouse. Each test step changes and
    /// restores settings inside one block on the device queue, so nothing can land mid-step
    /// anyway; this keeps the poll and the popover's settings reads from adding traffic and
    /// noise to the session, or publishing a half-way state between steps.
    /// Published for the "same mouse?" question, which waits for the test to end.
    @Published private(set) var deviceTestActive = false
    /// `deviceTestActive` as `io` sees it, set in queue order with the test's own steps.
    private var deviceTestActiveForIO = false

    /// Main thread. The run number of the device test's side buttons part while it listens, nil
    /// otherwise. It can run with no test session open (over Bluetooth the session ends after the
    /// Bluetooth test), so side button mappings follow this as well as `deviceTestActive`: the
    /// part asks for every side button in turn, and none of their actions may fire meanwhile.
    @Published private(set) var sideKeysCheckRun: Int?

    func sideKeysCheckStarted(run: Int) { sideKeysCheckRun = run }

    /// Only the run that started it ends it: a run that a newer one replaced leaves the flag on.
    func sideKeysCheckEnded(run: Int) {
        if sideKeysCheckRun == run { sideKeysCheckRun = nil }
    }

    func beginDeviceTest() {
        deviceTestActive = true
        io.async { [weak self] in self?.deviceTestActiveForIO = true }
        pollTimer?.invalidate()
        pollTimer = nil
        settingsTimer?.invalidate()
        settingsTimer = nil
    }

    /// Closes the app's own Bluetooth connection, for the Bluetooth test: while it stays open,
    /// every read the test sends over its own connection goes unanswered (seen on the Cobra
    /// HyperSpeed). The polls are paused for the test, and `endDeviceTest`'s refresh reopens it.
    func releaseBluetoothForDeviceTest() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            userCommand { [weak self] in
                if let self, let bluetooth = self.device as? BluetoothDevice {
                    bluetooth.closeAndWait()
                    self.device = nil
                }
                done.resume()
            }
        }
    }

    /// Reads everything again rather than trusting what was published before the test: steps
    /// restore what they change, but if a restore failed (the mouse went away mid-step), the
    /// popover should show what the mouse actually holds.
    func endDeviceTest() {
        guard deviceTestActive else { return }
        deviceTestActive = false
        io.async { [weak self] in
            guard let self else { return }
            self.deviceTestActiveForIO = false
            // Rechecks that came due mid-test were skipped: the cable may answer by now.
            self.cableRechecksLeft = Self.cableRechecks
            self.releaseDeviceIfOutranked()
        }
        refreshAll()
        scheduleNextPoll(after: BatteryPollStateMachine.Cadence.settling)
        // A popover opened during the test didn't start its live reads; start them now.
        if popoverVisible { setPopoverVisible(true) }
    }

    /// Main thread. Whether the popover is showing, so a test ending can resume its reads.
    private var popoverVisible = false

    /// Why a device test step can't run on the link the app is using.
    enum DeviceTestLinkError: Error, CustomStringConvertible {
        /// The mouse is on Bluetooth. The test's probes are HID feature reports with chosen
        /// transaction ids, which Razer's Bluetooth protocol doesn't have.
        case bluetooth(name: String)

        var description: String {
            switch self {
            case .bluetooth(let name): return "\(name) is on Bluetooth, which the test can't use."
            }
        }
    }

    /// Runs one test step on the device queue with the open device, ahead of background reads
    /// like any user command. Throws only when there is no device to run it on, or it is on
    /// Bluetooth (`DeviceTestLinkError`): steps record their own failures.
    func runDeviceTestStep<T: Sendable>(_ body: @escaping @Sendable (HIDDevice) -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            userCommand { [weak self] in
                guard let self else { return continuation.resume(throwing: HIDDevice.HIDError.notFound) }
                do {
                    let device = try self.deviceTestDevice()
                    continuation.resume(returning: body(device))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Must be called on `io`, which knows the link for certain; the published
    /// `deviceIsBluetooth` lags it. Never opens Bluetooth: the test can't use it, and a first
    /// open shows macOS's Bluetooth prompt and can hold the queue for seconds.
    private func deviceTestDevice() throws -> HIDDevice {
        if device == nil, let bt = HIDDevice.bluetoothRazerMouse() {
            let usb = try? HIDDevice.controlInterface(vendorId: Razer.vendorId)
            if Self.wouldOpenBluetooth(usbPresent: usb != nil,
                                       usbConnection: usb.flatMap { RazerDevices.connection(pid: HIDDevice.productID(of: $0)) },
                                       bluetoothControllable: bt.controllablePID != nil) {
                throw DeviceTestLinkError.bluetooth(name: bt.name)
            }
        }
        let open = try ensureDevice()
        guard let hid = open as? HIDDevice else { throw DeviceTestLinkError.bluetooth(name: open.productName) }
        return hid
    }

    /// The command for the lighting the app last set, for the test to return to after showing
    /// red. Main thread. The protocol has no lighting read-back, so this is the app's own idea
    /// of what the mouse shows, the same one its controls work from.
    /// One report per effect zone of `pid` (the open mouse's by default).
    func lightingRestoreReports(pid: Int? = nil) -> [RazerReport] {
        Self.lightingCommand(effect, color: lightingColor, waveSpeed: waveSpeed, effects: availableEffects,
                             leds: RazerDevices.effectLeds(pid: pid ?? deviceID)).reports
    }

    // MARK: - Writes

    // Setters publish (and un-mark the active profile) only when the device write actually
    // succeeded — publishing optimistically would show the new value in the UI while the
    // mouse keeps its old config, and the next settings poll corrects it confusingly.

    func setDPI(_ value: Int) {
        guard supportsDPIWrites else { return }
        let v = UInt16(max(100, min(value, 45000)))
        userCommand { [weak self] in
            guard let self else { return }
            self.noteOwnDpiChange()
            let landed = try? Self.writeDPI(v, to: self.ensureDevice())
            self.noteOwnDpiChange()
            self.publish {
                guard let landed else { self.lastWriteFailure = Date(); return }
                self.dpi = landed; self.clearActiveProfileIfNeeded()
            }
        }
    }

    /// Sends a DPI with the command this mouse takes, and returns what it now reads back as.
    /// On the one-byte scale that can differ from what was asked, and publishing the asked
    /// value would make the next poll look like the DPI had changed (`landedDPI`). Not capped
    /// at the model's maximum: the controls are, and a profile must put back the DPI the mouse
    /// reported, which can read just past it (5612 for a 5600 DPI mouse holding byte 212).
    static func writeDPI(_ value: UInt16, to dev: any RazerTransport) throws -> Int {
        let oneByte = RazerDevices.usesOneByteDPI(pid: dev.productID)
        let write = RazerCommands.dpiWrite(x: value, y: value, oneByte: oneByte)
        _ = try dev.sendWithRetry(ActiveSlotChannel.pointed(write, at: try dpiSlot(of: dev)))
        return Int(RazerCommands.landedDPI(value, oneByte: oneByte))
    }

    /// Changes one stage's DPI. The table is read from the mouse right before the write, so
    /// the active stage and the other stages are whatever the mouse holds now: the published
    /// copy can be up to one settings refresh old, and writing it back would undo a press of
    /// the mouse's DPI button made in the meantime.
    func setDPIStageValue(_ value: Int, at index: Int) {
        guard supportsDpiStageEditing else { return }
        let dpiValue = max(100, min(value, deviceMaxDPI))
        guard deviceIsBluetooth else {
            // Over USB the current DPI is separate from the table. When the edited stage is
            // the mouse's active one in the fresh read, the current DPI follows it, as it does
            // on Bluetooth.
            editUSBStages(followingDPI: { $0.activeIndex == index ? dpiValue : nil }) { table in
                guard table.values.indices.contains(index) else { throw HIDDevice.HIDError.badResponse }
                table.values[index] = dpiValue
            }
            return
        }
        isUpdatingDpiStages = true
        dpiStagesError = nil
        userCommand { [weak self] in
            guard let self else { return }
            do {
                guard let bluetooth = try self.ensureDevice() as? BluetoothDevice,
                      RazerDevices.supportsStageEditing(pid: bluetooth.productID) else { throw HIDDevice.HIDError.notSupported }
                var table = try bluetooth.readDpiStages()
                guard table.values.indices.contains(index) else { throw HIDDevice.HIDError.badResponse }
                // Bytes the app doesn't understand sit next to each stage: it can't change one.
                guard !table.usesTrailingBytes else { throw HIDDevice.HIDError.notSupported }
                table.setStage(index, to: dpiValue)
                self.noteOwnDpiChange()
                defer { self.noteOwnDpiChange() }
                try bluetooth.setDpiStages(table)
                let written = table
                self.publish {
                    self.dpiStages = written.values
                    self.activeDpiStage = written.active
                    self.dpi = written.values[written.active]
                    self.isUpdatingDpiStages = false
                    self.dpiStagesError = nil
                    self.clearActiveProfileIfNeeded()
                }
            } catch {
                self.publish {
                    self.isUpdatingDpiStages = false
                    self.dpiStagesError = "DPI stages could not be verified: \(error.localizedDescription)"
                    self.lastWriteFailure = Date()
                }
            }
        }
    }

    /// A stage chip was clicked. Where the USB table can be edited, that stage becomes the
    /// mouse's active one too, so its DPI button carries on from there. Otherwise, and on
    /// Bluetooth, it only sets the current DPI, as before.
    func selectDPIStage(_ index: Int, value: Int) {
        guard !deviceIsBluetooth, supportsDpiStageEditing else { return setDPI(value) }
        editUSBStages(selecting: value) { table in
            guard table.ids.indices.contains(index) else { throw HIDDevice.HIDError.badResponse }
            table.activeID = table.ids[index]
        }
    }

    /// Reads the USB stage table fresh, changes it, writes it and checks the read-back.
    /// Reading first keeps a DPI-button press made since the last refresh, like the Bluetooth
    /// path. An edit sets the current DPI `followingDPI` picks from the fresh table, once the
    /// write landed. A chip click (`selecting`) sets its DPI first, so the click is as quick as
    /// before, and keeps it when the table write fails, without a note: the DPI the person
    /// asked for is what they get.
    private func editUSBStages(selecting selectionDPI: Int? = nil,
                               followingDPI: (@Sendable (RazerCommands.DPIStageTable) -> Int?)? = nil,
                               _ change: @escaping @Sendable (inout RazerCommands.DPIStageTable) throws -> Void) {
        let isSelection = selectionDPI != nil
        if !isSelection { isUpdatingDpiStages = true }
        dpiStagesError = nil
        userCommand { [weak self] in
            guard let self else { return }
            var v: UInt16?
            var found: RazerCommands.DPIStageTable?
            var failure: Error?
            var dpiSent = true
            do {
                let device = try self.ensureDevice()
                guard !device.isBluetooth, !RazerDevices.usesOneByteDPI(pid: device.productID) else { throw HIDDevice.HIDError.notSupported }
                let slot = try Self.dpiSlot(of: device)
                func send(_ report: RazerReport) throws -> RazerReport {
                    try device.sendWithRetry(ActiveSlotChannel.pointed(report, at: slot))
                }
                func sendDPI(_ dpi: Int?) {
                    guard let dpi else { return }
                    let clamped = UInt16(max(100, min(dpi, 45000)))
                    v = clamped
                    dpiSent = (try? send(RazerCommands.setDPI(x: clamped, y: clamped))) != nil
                }
                sendDPI(selectionDPI)
                var picked: Int?
                do {
                    found = try Self.writeUSBStages(send: send) { table in
                        picked = followingDPI?(table)
                        try change(&table)
                    }
                } catch { failure = error }
                if !isSelection, found != nil { sendDPI(picked) }
            } catch {
                failure = error
                dpiSent = !isSelection
            }
            let v2 = v
            let (written, stageError, dpiOK) = (found, failure.map { "\($0.localizedDescription)" }, dpiSent)
            self.publish {
                if !isSelection { self.isUpdatingDpiStages = false }
                if let written {
                    self.dpiStages = written.values
                    self.activeDpiStage = written.activeIndex
                }
                if let v2, dpiOK { self.dpi = Int(v2) }
                if let stageError, !isSelection {
                    self.dpiStagesError = "DPI stages could not be verified: \(stageError)"
                }
                if (stageError != nil && !isSelection) || !dpiOK { self.lastWriteFailure = Date() }
                if written != nil || (v2 != nil && dpiOK) { self.clearActiveProfileIfNeeded() }
            }
        }
    }

    /// The USB table round trip, apart from the device so tests can drive it. A read-back that
    /// differs from what was written throws: the stage write isn't verified by the device test.
    /// Within 50 counts as kept, for firmware that rounds a stage to its own step.
    static func writeUSBStages(send: (RazerReport) throws -> RazerReport,
                               _ change: (inout RazerCommands.DPIStageTable) throws -> Void) throws -> RazerCommands.DPIStageTable {
        guard var table = RazerCommands.parseDPIStageTable(try send(RazerCommands.getDPIStages())) else {
            throw HIDDevice.HIDError.badResponse
        }
        try change(&table)
        table.values = table.values.map { max(100, min($0, 45000)) }
        _ = try send(RazerCommands.setDPIStages(table))
        guard let back = RazerCommands.parseDPIStageTable(try send(RazerCommands.getDPIStages())),
              back.activeID == table.activeID, back.values.count == table.values.count,
              zip(back.values, table.values).allSatisfy({ abs($0 - $1) < 50 }) else {
            throw HIDDevice.HIDError.badResponse
        }
        return back
    }

    /// Sets the sleep timer: the Bluetooth command, or over USB the idle time
    /// (`DeviceProbe.writeIdleTime`, read back like the device test's own write).
    func setSleepTimeout(_ seconds: Int) {
        let overBluetooth = deviceIsBluetooth && deviceID.map(RazerDevices.supportsSleepTimeout(pid:)) == true
            && BLEProtocol.sleepTimeoutPayload(seconds: seconds) != nil
        let overUSB = supportsIdleTime && RazerCommands.idleTimeRange.contains(seconds)
        guard overBluetooth || overUSB else { return }
        isUpdatingSleepTimeout = true
        sleepTimeoutError = nil
        userCommand { [weak self] in
            guard let self else { return }
            do {
                let dev = try self.ensureDevice()
                if let bluetooth = dev as? BluetoothDevice {
                    guard RazerDevices.supportsSleepTimeout(pid: bluetooth.productID) else { throw HIDDevice.HIDError.notSupported }
                    try bluetooth.setSleepTimeout(seconds)
                } else if let hid = dev as? HIDDevice, RazerDevices.supportsIdleTime(pid: hid.productID) {
                    let check = try DeviceProbe.writeIdleTime(hid, seconds: seconds)
                    guard check.confirmed else {
                        // Show what the mouse holds, not the value that didn't stick.
                        self.publish { self.sleepTimeout = check.readBack.value }
                        throw HIDDevice.HIDError.badResponse
                    }
                } else {
                    throw HIDDevice.HIDError.notSupported
                }
                self.publish {
                    self.sleepTimeout = seconds
                    self.isUpdatingSleepTimeout = false
                    self.sleepTimeoutError = nil
                }
            } catch {
                self.publish {
                    self.isUpdatingSleepTimeout = false
                    self.sleepTimeoutError = "Sleep timeout could not be verified: \(error.localizedDescription)"
                    self.lastWriteFailure = Date()
                }
            }
        }
    }

    /// Sets the mouse's low battery threshold, in percent (`RazerCommands.lowBatteryThresholdRange`),
    /// and reads it back. Not part of a profile: it is how the mouse itself behaves, not a
    /// setup to switch between, and a refused write would fail every profile apply.
    func setLowBatteryThreshold(_ percent: Int) {
        guard supportsLowBatteryThreshold, RazerCommands.lowBatteryThresholdRange.contains(percent) else { return }
        lowBatteryThresholdError = nil
        userCommand { [weak self] in
            guard let self else { return }
            do {
                guard let hid = try self.ensureDevice() as? HIDDevice,
                      RazerDevices.supportsLowBatteryThreshold(pid: hid.productID) else { throw HIDDevice.HIDError.notSupported }
                let check = try DeviceProbe.writeLowBatteryThreshold(hid, percent: percent)
                guard check.confirmed else {
                    // Show what the mouse holds, not the value that didn't stick.
                    self.publish { self.lowBatteryThreshold = check.readBack.value }
                    throw HIDDevice.HIDError.badResponse
                }
                self.publish {
                    self.lowBatteryThreshold = percent
                    self.lowBatteryThresholdError = nil
                }
            } catch {
                self.publish {
                    self.lowBatteryThresholdError = "Low battery level could not be verified: \(error.localizedDescription)"
                    self.lastWriteFailure = Date()
                }
            }
        }
    }

    func refreshDpiCycleButtonBinding() {
        guard !RenderOptions.isActive else { return }
        userCommand { [weak self] in
            guard let self else { return }
            self.publish {
                self.isUpdatingDpiCycleButton = true
                self.dpiCycleButtonError = nil
                self.dpiCycleButtonRestorable = false
            }
            do {
                guard let bluetooth = try self.ensureDevice() as? BluetoothDevice,
                      RazerDevices.supportsDpiButtonBinding(pid: bluetooth.productID) else {
                    throw HIDDevice.HIDError.notSupported
                }
                let binding = try bluetooth.readDpiCycleBinding()
                self.publish {
                    self.dpiCycleButtonBinding = binding
                    self.dpiCycleButtonError = nil
                    self.isUpdatingDpiCycleButton = false
                }
            } catch {
                let button = self.device.map { RazerDevices.onboardButton(pid: $0.productID) } ?? .dpiCycle
                let text = Self.dpiButtonErrorText(error, button: button)
                let restorable = Self.offersDpiCycleRestore(after: error)
                self.publish {
                    self.dpiCycleButtonError = text
                    self.dpiCycleButtonRestorable = restorable
                    self.isUpdatingDpiCycleButton = false
                }
            }
        }
    }

    /// Writes the DPI button's assignment. `BluetoothDevice.setDpiCycleBinding` writes nothing
    /// while the mouse says it's on a profile other than 1, or unless the entry it reads first
    /// parses, then reads it back, so `completion` gets true only once the mouse holds `binding`.
    func setDpiCycleButtonBinding(_ binding: BLEProtocol.DPIButtonBinding,
                                  completion: @escaping @Sendable (Bool) -> Void = { _ in }) {
        userCommand { [weak self] in
            guard let self else { return }
            self.publish {
                self.isUpdatingDpiCycleButton = true
                self.dpiCycleButtonError = nil
                self.dpiCycleButtonRestorable = false
            }
            do {
                guard let bluetooth = try self.ensureDevice() as? BluetoothDevice,
                      RazerDevices.supportsDpiButtonBinding(pid: bluetooth.productID) else {
                    throw HIDDevice.HIDError.notSupported
                }
                // Throws unless the mouse reads back exactly this binding.
                try bluetooth.setDpiCycleBinding(binding)
                self.publish {
                    self.dpiCycleButtonBinding = binding
                    self.dpiCycleButtonError = nil
                    self.isUpdatingDpiCycleButton = false
                    completion(true)
                }
            } catch {
                let button = self.device.map { RazerDevices.onboardButton(pid: $0.productID) } ?? .dpiCycle
                let text = Self.dpiButtonErrorText(error, button: button)
                let restorable = Self.offersDpiCycleRestore(after: error)
                self.publish {
                    self.dpiCycleButtonError = text
                    self.dpiCycleButtonRestorable = restorable
                    self.isUpdatingDpiCycleButton = false
                    self.lastWriteFailure = Date()
                    completion(false)
                }
            }
        }
    }

    /// Whether the DPI button section offers Restore DPI Cycle after `error`: only when the
    /// entry read as the DPI button's, holding a function MacRazer can't name
    /// (`DPIButtonEntryError.unknownFunction`), the one case the write puts DPI Cycle back over
    /// what it can't read. Never for a reply that isn't the entry, another factory function, a
    /// profile other than 1 or a failed exchange, where nothing is written at all.
    static func offersDpiCycleRestore(after error: Error) -> Bool {
        (error as? BLEProtocol.DPIButtonEntryError) == .unknownFunction
    }

    /// The DPI button section's line for a failed read or write, in plain words. The write
    /// reads first and throws that read's errors unchanged, so those all say nothing changed.
    static func dpiButtonErrorText(_ error: Error, button: OnboardButton = .dpiCycle) -> String {
        switch error {
        case BLEProtocol.DPIButtonWriteError.notTaken:
            return "The mouse didn't confirm the change. Try again."
        case BLEProtocol.DPIButtonWriteError.notReadBack:
            return "The mouse didn't read the new setting back, so it may not have changed. Try again."
        case BLEProtocol.DPIButtonEntryError.notTheDpiButton:
            return button == .dpiCycle
                ? "MacRazer couldn't confirm this is the mouse's DPI button, so it won't change it."
                : "This button isn't what MacRazer expects on this mouse, so it won't change it."
        case BLEProtocol.DPIButtonEntryError.unrecognized:
            return "MacRazer doesn't recognize what the mouse has saved for this button, so it won't change it."
        case BLEProtocol.DPIButtonEntryError.unknownFunction:
            return "MacRazer doesn't recognize what the mouse has saved for this button. It can only put "
                + "\(button.factoryFunction), the button's own function, back over it."
        case BLEProtocol.DPIButtonEntryError.otherProfileInUse(let slot):
            return "The mouse is on its onboard profile \(slot), and MacRazer can only change this button "
                + "on profile 1, so it won't change it. Switch the mouse to profile 1 and try again."
        case HIDDevice.HIDError.timeout, HIDDevice.HIDError.notFound:
            return "The mouse stopped answering. Check that it's on and try again."
        case HIDDevice.HIDError.notSupported, HIDDevice.HIDError.commandFailed:
            return "The mouse didn't let MacRazer read this button, so MacRazer won't change it."
        default:
            return "MacRazer couldn't read this button from the mouse, so it won't change it. Try again."
        }
    }

    // MARK: - DPI button driver mode

    /// `io` only. When driver mode is read and written (`DpiDriverModeBook`).
    private var driverMode = DpiDriverModeBook()
    /// `io` only. The connection `driverMode` is about, so a new one starts it over: the
    /// Bluetooth connection, or the HID interface opened on a cable or dongle.
    private weak var driverModeConnection: (any DeviceModeLink)?
    /// `io` only. The plain sentence for the last change that failed.
    private var driverModeError: String?
    /// `io` only. The state last handed to the main queue, so a poll that changes nothing
    /// sends nothing there.
    private var publishedDriverMode = DpiDriverModeState.off
    /// `driverMode.maybeSet`, for quitting, which asks from the main thread. Under the lock.
    private var driverModeMaybeSet = false
    private let driverModeLock = NSLock()
    /// How long quitting waits for normal mode to be written back: one write and its read
    /// back, and a little for `io` to free up.
    static let driverModeRestoreTimeout: TimeInterval = 3
    /// `io` only. The book's early check (`DpiDriverModeBook.nextEarlyCheck`) the one-shot on
    /// `io` waits for, nil with none waiting (`scheduleDpiDriverModeEarlyCheck`).
    private var driverModeEarlyCheckFor: TimeInterval?
    /// `io` only. Bumped whenever that one-shot is replaced or dropped, so one already handed
    /// to the queue does nothing.
    private var driverModeEarlyCheckGeneration = 0
    /// How long an early check that fell due while a command waited on `io` waits before it
    /// tries again: a background check gives way to a tap.
    static let driverModeEarlyCheckRetryDelay: TimeInterval = 0.5

    /// Main thread. `ButtonRemapper` needs the DPI button in driver mode, or no longer does:
    /// it has an action MacRazer carries out on a mouse with `RazerDevices.dpiButtonPrivateKeys`,
    /// and the permissions to carry it out. Acted on at once on the device queue, and then
    /// on each poll (`DpiDriverModeBook`).
    func setDpiDriverModeWanted(_ wanted: Bool) {
        guard !RenderOptions.isActive else { return }
        io.async { [weak self] in
            guard let self, self.driverMode.wanted != wanted else { return }
            GestureDebugLog.log("DEVMODE \(wanted ? "wanted" : "no longer wanted")")
            self.driverMode.setWanted(wanted)
            self.syncDpiDriverMode(.wantChanged)
        }
    }

    /// `io` only. Does what `driverMode` says for the open connection, if it is to a mouse with
    /// private keys, and publishes where that leaves it. A link that only restores
    /// (`RazerDevices.restoresDriverModeOnly`, the Cobra's dongle) is read, and given normal
    /// mode back if it reads as driver mode, but never engaged. Nothing goes to any other
    /// mouse. The connection is Bluetooth or USB alike (`DeviceModeLink`): the Cobra HyperSpeed takes the
    /// mode over its cable as it does over Bluetooth (`RazerCommands.getDeviceMode`).
    ///
    /// The mouse goes back to normal mode by itself when it sleeps, reconnects or is switched
    /// off and on, and MacRazer writes normal mode back when it is no longer wanted and when
    /// it quits (`restoreDpiDriverModeForQuit`). If MacRazer crashes or is killed, nothing
    /// writes it back then: the DPI button does nothing until the mouse sleeps or is switched
    /// off and on, or until MacRazer runs again without wanting driver mode, which reads the
    /// mode once and puts normal mode back (`DpiDriverModeBook.Step.checkLeftover`).
    ///
    /// After a wake the Cobra has taken driver mode, read it back and dropped it again a few
    /// hundred milliseconds later as it finished starting. So an engage on a new connection or
    /// after a wake is checked again as it settles, and a notification from the mouse that
    /// suggests it dropped the mode has it read at once (`dpiDriverModeNoticed`): early checks,
    /// each a one-shot on `io` (`scheduleDpiDriverModeEarlyCheck`), not a timer.
    private func syncDpiDriverMode(_ occasion: DpiDriverModeBook.Occasion) {
        guard !deviceTestActiveForIO else { return }
        // Whatever this leaves the book with, the next early check is lined up for it, and one
        // the book has dropped is called off.
        defer { scheduleDpiDriverModeEarlyCheck() }
        let link = device as? any DeviceModeLink
        let restoreOnly = link.map { RazerDevices.restoresDriverModeOnly(pid: $0.productID) } ?? false
        guard let link, restoreOnly || RazerDevices.dpiButtonPrivateKeys(pid: link.productID) != nil else {
            // Another mouse, or none open: whatever was engaged was on a connection now gone.
            if driverModeConnection != nil || occasion == .wantChanged { dpiDriverModeConnectionLost() }
            return
        }
        if driverModeConnection !== link {
            driverModeConnection = link
            dpiDriverModeConnectionChanged()
        }
        let now = ProcessInfo.processInfo.systemUptime
        if occasion == .mouseAnswered { driverMode.answered(at: now) }
        let step = driverMode.step(for: occasion, now: now, canEngage: !restoreOnly)
        switch step {
        case .nothing:
            break
        case .engage, .recheck:
            // A background check gives way to a tap waiting on the queue; the next poll does it,
            // or for an early check, its one-shot shortly.
            if step == .recheck, userWorkPending { return }
            if step == .engage { publishDriverMode(.engaging) }
            // For the trace: an engage, the poll's check, or an early one and why.
            let early = step == .recheck ? driverMode.earlyCheckDue(at: now)?.reason : nil
            let what = step == .engage ? "engage" : Self.dpiDriverModeCheckName(early)
            let done = step == .engage ? "engaged" : early == nil ? "checked" : what
            do {
                let change = try link.setDeviceMode(.driver, readFirst: true,
                                                    beforeWrite: { self.driverModeMayHaveSet() })
                driverModeMayHaveSet()
                let settling = driverMode.engaged(at: now, wrote: change == .written)
                driverModeError = nil
                let result = switch (step, change) {
                case (_, .alreadySet): "already in driver mode"
                case (.engage, .written): "driver mode written and read back"
                default: "it had fallen back to normal mode; driver mode written again and read back"
                }
                GestureDebugLog.log("DEVMODE \(done): \(result)")
                if settling {
                    let delays = DpiDriverModeBook.settlingCheckDelays.map { "\(Int($0)) s" }.joined(separator: " and ")
                    GestureDebugLog.log("DEVMODE settling re-checks scheduled \(delays) from now "
                                        + "(round \(driverMode.settlingRounds) of \(DpiDriverModeBook.maxSettlingRounds))")
                }
            } catch BLEProtocol.DeviceModeError.unreadable where step == .recheck {
                // Most likely still in the mode. Read again a whole interval later, as after
                // an answer: at every poll, a mouse that stopped answering this read would get
                // it every few seconds, each holding the queue up to a lenient timeout. A later
                // settling check still goes; nothing else early does.
                driverMode.recheckUnanswered(at: now)
                GestureDebugLog.log("DEVMODE \(what) unanswered, read again in \(Int(DpiDriverModeBook.recheckInterval)) s"
                                    + (driverMode.nextEarlyCheck != nil ? " or at the next settling re-check" : ""))
            } catch {
                driverMode.failed(at: now)
                driverModeError = Self.dpiDriverModeErrorText(error)
                GestureDebugLog.log("DEVMODE \(what) failed (\(driverMode.failures) on this connection): \(error)")
            }
        case .restore:
            restoreNormalMode(on: link, now: now)
        case .checkLeftover:
            // A background read too: it gives way to a tap, and the next poll does it.
            if userWorkPending { return }
            checkForLeftoverDriverMode(on: link, now: now)
        }
        publishDriverMode()
    }

    /// `io` only. Driver mode isn't wanted and this run never set it: reads the mode, and only
    /// if it reads as driver mode (an earlier run crashed or was killed with the mouse in it)
    /// writes normal mode back. A read that goes unanswered is tried again like any change
    /// (`DpiDriverModeBook.failed`), and nothing is written.
    private func checkForLeftoverDriverMode(on link: any DeviceModeLink, now: TimeInterval) {
        let mode: UInt16
        do {
            mode = try link.readDeviceMode()
        } catch {
            driverMode.failed(at: now)
            GestureDebugLog.log("DEVMODE leftover check unanswered (\(driverMode.failures) on this connection): \(error)")
            return
        }
        guard driverMode.leftoverRead(mode) else { return }
        GestureDebugLog.log("DEVMODE found in driver mode with none wanted, left by an earlier run: restoring")
        setDriverModeMaybeSet(true)
        restoreNormalMode(on: link, now: now)
    }

    /// `io` only. Writes normal mode and reads it back.
    private func restoreNormalMode(on link: any DeviceModeLink, now: TimeInterval) {
        do {
            try link.setDeviceMode(.normal, readFirst: false)
            driverMode.restored()
            driverModeError = nil
            GestureDebugLog.log("DEVMODE restored normal mode")
        } catch {
            driverMode.failed(at: now)
            GestureDebugLog.log("DEVMODE restore failed: \(error)")
        }
        setDriverModeMaybeSet(driverMode.maybeSet)
    }

    /// `io` only. A write of driver mode is going out, or a read found the mouse in it.
    private func driverModeMayHaveSet() {
        driverMode.mayHaveSet()
        setDriverModeMaybeSet(true)
    }

    private func setDriverModeMaybeSet(_ value: Bool) {
        driverModeLock.withLock { driverModeMaybeSet = value }
    }

    /// `io` only. The mouse went offline, which ends driver mode on it.
    private func dpiDriverModeConnectionLost() {
        driverModeConnection = nil
        dpiDriverModeConnectionChanged()
        publishDriverMode()
    }

    /// `io` only. The connection `driverMode` was about is gone or replaced, and driver mode
    /// with it (`DpiDriverModeBook.connectionChanged`): a restore of normal mode pending for it
    /// is dropped, never written to the next connection, and so are its early checks.
    private func dpiDriverModeConnectionChanged() {
        if driverMode.connectionChanged() {
            GestureDebugLog.log("DEVMODE dropped the pending restore of normal mode: the connection it was for is gone, "
                                + "and driver mode with it")
        }
        setDriverModeMaybeSet(driverMode.maybeSet)
        scheduleDpiDriverModeEarlyCheck()
    }

    /// `io` only. The Mac woke or the mouse came back, and may have lost driver mode
    /// (`DpiDriverModeBook.doubtful`). The next read engages it again, then checks it as the
    /// mouse settles; the early checks from before go.
    private func dpiDriverModeDoubtful() {
        driverMode.doubtful()
        scheduleDpiDriverModeEarlyCheck()
    }

    /// `io` only. Has the book's next early check (`DpiDriverModeBook.nextEarlyCheck`: a
    /// settling check, or one a notification called for) run when it falls due, as a one-shot
    /// `asyncAfter` on `io`: no timer, and nothing at all while none is waiting. A one-shot whose
    /// check the book has dropped since (the connection changed, driver mode is no longer
    /// wanted, a change failed) is called off, and one that runs finds nothing to do if the
    /// check went meanwhile. A check that came due while a command waited gave way to it, and
    /// tries again `driverModeEarlyCheckRetryDelay` later.
    // idle: one-shots from the driver mode's short list of early checks, rescheduled through
    // `syncDpiDriverMode`; nothing while the list is empty.
    private func scheduleDpiDriverModeEarlyCheck() {
        guard let due = driverMode.nextEarlyCheck else {
            if driverModeEarlyCheckFor != nil {
                driverModeEarlyCheckFor = nil
                driverModeEarlyCheckGeneration &+= 1
                GestureDebugLog.log("DEVMODE early re-check called off: none is due any more")
            }
            return
        }
        guard due != driverModeEarlyCheckFor else { return }
        driverModeEarlyCheckFor = due
        driverModeEarlyCheckGeneration &+= 1
        let generation = driverModeEarlyCheckGeneration
        let now = ProcessInfo.processInfo.systemUptime
        let delay = due > now ? due - now : Self.driverModeEarlyCheckRetryDelay
        io.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.driverModeEarlyCheckGeneration == generation else { return }
            self.driverModeEarlyCheckFor = nil
            self.syncDpiDriverMode(.earlyCheck)
        }
    }

    /// What a check of driver mode is called in the trace.
    static func dpiDriverModeCheckName(_ early: DpiDriverModeBook.EarlyCheckReason?) -> String {
        switch early {
        case .settling: "settling re-check"
        case .notice(let code): String(format: "re-check for notice %02x", code)
        case nil: "check"
        }
    }

    /// Main thread. The mouse sent `notice` in its report 5, which is watched with its private
    /// keys, so only while driver mode is engaged (`ButtonRemapper.onMouseNotice`). One that
    /// suggests its firmware restarted or cycled DPI itself has the mode read at once, at most
    /// once a second (`DpiDriverModeBook.noticed`): after a wake the Cobra dropped driver mode
    /// by itself as it finished starting, and the DPI button cycled DPI in the firmware until
    /// the next check. A DPI change MacRazer made itself is told apart by its time
    /// (`noteOwnDpiChange`).
    func dpiDriverModeNoticed(_ notice: MouseNotice) {
        guard !RenderOptions.isActive, notice.suggestsModeLost else { return }
        let now = ProcessInfo.processInfo.systemUptime
        io.async { [weak self] in
            guard let self else { return }
            let label = String(format: "DEVMODE notice %02x (%@)", notice.code, notice.name)
            switch self.driverMode.noticed(notice, at: now) {
            case .check:
                GestureDebugLog.log("\(label) calls for a re-check now")
                self.syncDpiDriverMode(.earlyCheck)
            case .ownDpiChange:
                GestureDebugLog.log("\(label) ignored: MacRazer changed the DPI itself just now")
            case .irrelevant, .notEngaged, .debounced:
                break
            }
        }
    }

    /// `io` only. MacRazer is changing the DPI itself, so the mouse's notification of it isn't
    /// the firmware cycling DPI (`DpiDriverModeBook.ownDpiChange`). Said before the write and
    /// again after it.
    private func noteOwnDpiChange() {
        driverMode.ownDpiChange(at: ProcessInfo.processInfo.systemUptime)
    }

    /// `io` only. Publishes `state`, by default where `driverMode` stands.
    private func publishDriverMode(_ state: DpiDriverModeState? = nil) {
        let state = state ?? driverMode.state(lastError: driverModeError)
        guard state != publishedDriverMode else { return }
        publishedDriverMode = state
        publish { self.update(\.dpiDriverMode, state) }
    }

    /// Called from `applicationWillTerminate`. When this run may have left the mouse in driver
    /// mode, writes normal mode back before quitting, so the DPI button cycles DPI again with
    /// MacRazer closed. Waits at most `driverModeRestoreTimeout`: like `flushHistoryToDisk`,
    /// `io` may be busy, and quitting isn't held for it. The mouse loses the mode when it next
    /// sleeps anyway. On a link that only restores (`RazerDevices.restoresDriverModeOnly`), the
    /// mode is read first if this run hasn't yet, and written back only if it reads as driver
    /// mode: quitting right after the cable was unplugged mustn't leave the button dead.
    func restoreDpiDriverModeForQuit() {
        let restoreOnly = deviceID.map(RazerDevices.restoresDriverModeOnly(pid:)) ?? false
        guard restoreOnly || driverModeLock.withLock({ driverModeMaybeSet }) else { return }
        let done = DispatchSemaphore(value: 0)
        userCommand { [weak self] in
            defer { done.signal() }
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if let link = self.device as? any DeviceModeLink, RazerDevices.restoresDriverModeOnly(pid: link.productID) {
                if self.driverMode.maybeSet {
                    self.restoreNormalMode(on: link, now: now)
                } else if !self.driverMode.leftoverChecked {
                    self.checkForLeftoverDriverMode(on: link, now: now)
                }
                return
            }
            guard let link = self.device as? any DeviceModeLink,
                  RazerDevices.dpiButtonPrivateKeys(pid: link.productID) != nil else {
                GestureDebugLog.log("DEVMODE quit: no connection to the mouse to write normal mode on")
                return
            }
            self.restoreNormalMode(on: link, now: now)
        }
        if done.wait(timeout: .now() + Self.driverModeRestoreTimeout) == .timedOut {
            GestureDebugLog.log("DEVMODE quit: gave up waiting for the device queue; normal mode may not have been written")
        }
    }

    /// The Buttons page's line for a change of driver mode that didn't go through, in plain
    /// words. Each says what the DPI button does meanwhile.
    static func dpiDriverModeErrorText(_ error: Error) -> String {
        switch error {
        case BLEProtocol.DeviceModeError.notTaken:
            return "The mouse didn't accept the switch that lets MacRazer handle its DPI button, "
                + "so the button keeps cycling DPI. MacRazer tries again later."
        case BLEProtocol.DeviceModeError.notReadBack:
            return "The mouse didn't confirm the switch that lets MacRazer handle its DPI button, "
                + "so the button may only cycle DPI. MacRazer tries again later."
        case BLEProtocol.DeviceModeError.unreadable:
            return "The mouse didn't answer when MacRazer asked how its DPI button is set, "
                + "so the button keeps cycling DPI. MacRazer tries again later."
        default:
            return "MacRazer couldn't take over the DPI button, so it keeps cycling DPI. "
                + "MacRazer tries again later."
        }
    }

    /// A short press of the DPI button in driver mode, where the firmware no longer cycles DPI
    /// itself: the next stage, after the last the first, as the button does in normal mode.
    /// The stage table is read fresh, so a stage chosen anywhere else since is where it goes on
    /// from, and the write is read back (`BluetoothDevice.setDpiStages`, or over USB
    /// `cycleUSBStage`). Main thread.
    func cycleDpiStage() {
        guard !RenderOptions.isActive else { return }
        userCommand { [weak self] in
            guard let self else { return }
            // A press of the button isn't the test's: the Bluetooth test closed the app's own
            // connection (`releaseBluetoothForDeviceTest`), and `ensureDevice` would open it
            // again under the test, whose reads then go unanswered.
            guard !self.deviceTestActiveForIO else {
                GestureDebugLog.log("DPI cycle skipped: a device test holds the mouse")
                return
            }
            do {
                let device = try self.ensureDevice()
                guard RazerDevices.dpiButtonPrivateKeys(pid: device.productID) != nil else {
                    throw HIDDevice.HIDError.notSupported
                }
                // The mouse may tell of the change (report 5, code 02): it is this one, not the
                // firmware cycling DPI with driver mode gone (`dpiDriverModeNoticed`).
                self.noteOwnDpiChange()
                defer { self.noteOwnDpiChange() }
                let stages: [Int]
                let active: Int
                if let bluetooth = device as? BluetoothDevice {
                    guard let next = try bluetooth.readDpiStages().nextStage() else { return }
                    try bluetooth.setDpiStages(next)
                    stages = next.values
                    active = next.active
                } else {
                    guard let back = try Self.cycleUSBStage(send: device.sendWithRetry),
                          let index = back.activeIndex else { return }
                    stages = back.values
                    active = index
                }
                GestureDebugLog.log("DPI cycle: stage \(active + 1) of \(stages.count), \(stages[active]) DPI")
                // As a press on the mouse shows up at the next read, at once.
                self.publish {
                    self.update(\.dpiStages, stages)
                    self.update(\.activeDpiStage, active)
                    self.update(\.dpi, stages[active])
                }
            } catch {
                GestureDebugLog.log("DPI cycle failed: \(error)")
                self.publish { self.lastWriteFailure = Date() }
            }
        }
    }

    /// The software DPI cycle over a cable or dongle, apart from the device so tests can drive
    /// it. Over USB the current DPI is apart from the stage table, and the button in normal mode
    /// moves both: so the DPI of the next stage is set first, which is what the hand feels, and
    /// then the table's active stage, so the chips and the firmware's own cycle (once MacRazer
    /// quits) carry on from there. The table is read back, and an active stage other than the
    /// one written throws. Nil with nowhere to step to (one stage), and nothing is written.
    ///
    /// The stage's DPI goes to both axes, Y as well as X. MacRazer keeps one DPI per stage, the
    /// X that `RazerCommands.parseDPIStageTable` reads, and every DPI it writes sends that value
    /// as X and as Y: `setDPI(_:)`, and the stage table here (`RazerCommands.setDPIStages`). It
    /// offers no separate Y, so a stage whose Y differs, set by other software, loses it to any
    /// of those writes, not to this one alone.
    static func cycleUSBStage(send: (RazerReport) throws -> RazerReport) throws -> RazerCommands.DPIStageTable? {
        guard let table = RazerCommands.parseDPIStageTable(try send(RazerCommands.getDPIStages())) else {
            throw HIDDevice.HIDError.badResponse
        }
        guard let next = table.nextStage(), let index = next.activeIndex else { return nil }
        let dpi = UInt16(max(100, min(next.values[index], 45000)))
        _ = try send(RazerCommands.setDPI(x: dpi, y: dpi))
        _ = try send(RazerCommands.setDPIStages(next))
        guard let back = RazerCommands.parseDPIStageTable(try send(RazerCommands.getDPIStages())),
              back.activeID == next.activeID, back.values.count == next.values.count else {
            throw HIDDevice.HIDError.badResponse
        }
        return back
    }

    /// The connected mouse is one whose side buttons `checkSideButtons` reads: on Bluetooth
    /// with `detectsOnboardSideButtonRemaps`, or over USB with
    /// `resetsOnboardSideButtonsOverUSB`. Main thread.
    var checksSideButtons: Bool {
        guard connected, let pid = deviceID else { return false }
        if deviceIsBluetooth { return RazerDevices.detectsOnboardSideButtonRemaps(pid: pid) }
        return RazerDevices.resetsOnboardSideButtonsOverUSB(pid: pid)
    }

    /// `checkSideButtons` when `checksSideButtons`. For the Configure Buttons page opening, so
    /// other mice queue nothing.
    func checkSideButtonsIfSupported() {
        guard !RenderOptions.isActive, checksSideButtons else { return }
        checkSideButtons()
    }

    /// Reads the side buttons' entries on a mouse whose table this app can read: Bluetooth
    /// with `detectsOnboardSideButtonRemaps`, or USB with `resetsOnboardSideButtonsOverUSB`.
    /// A read only: a failure leaves the list as it was and says nothing, as the page works
    /// without it.
    func checkSideButtons() {
        userCommand { [weak self] in
            guard let self, let transport = try? self.ensureDevice() else { return }
            // The device itself says which link it is on: `deviceIsBluetooth` is main-thread
            // state and can lag behind the transport this queue holds.
            let overBluetooth = transport.isBluetooth
            var remaps: [SideButtonReset.Remap] = []
            if overBluetooth {
                guard let bluetooth = transport as? BluetoothDevice,
                      RazerDevices.detectsOnboardSideButtonRemaps(pid: bluetooth.productID) else { return }
                for id in SideButtonReset.ids {
                    guard let payload = try? bluetooth.readButtonFunctionPayload(id) else { return }
                    if let remap = SideButtonReset.remap(id: id, payload: payload) { remaps.append(remap) }
                }
            } else {
                guard RazerDevices.resetsOnboardSideButtonsOverUSB(pid: transport.productID) else { return }
                // The slot in use, so a remap in another profile is neither shown nor reset.
                let slot = SideButtonReset.usbSlot(SideButtonReset.usbActiveSlot(transport))
                for id in SideButtonReset.ids {
                    guard let block = try? SideButtonReset.usbRead(id: id, slot: slot, on: transport) else { return }
                    if let remap = SideButtonReset.remap(id: id, block: block) { remaps.append(remap) }
                }
            }
            let found = remaps
            // A read that ends after the mouse went away, or moved to the other link, says
            // nothing about it now.
            self.publish {
                guard self.connected, self.deviceIsBluetooth == overBluetooth else { return }
                self.update(\.remappedSideButtons, found)
            }
        }
    }

    /// Writes each remapped side button's factory block back: over Bluetooth to every profile
    /// slot that holds it (`BluetoothDevice.resetButtonFunction`), over USB to the active
    /// profile (`SideButtonReset.reset`). Each button leaves the list as soon as its write is
    /// confirmed, so a reset that stops halfway still shows only what is left.
    func resetSideButtons() {
        let remaps = remappedSideButtons
        guard !remaps.isEmpty else { return }
        publish {
            self.isResettingSideButtons = true
            self.sideButtonResetError = nil
            self.sideButtonResetDone = nil
        }
        userCommand { [weak self] in
            guard let self else { return }
            do {
                let transport = try self.ensureDevice()
                if transport.isBluetooth {
                    guard let bluetooth = transport as? BluetoothDevice,
                          RazerDevices.detectsOnboardSideButtonRemaps(pid: bluetooth.productID) else {
                        throw HIDDevice.HIDError.notSupported
                    }
                    var written = Set<UInt8>()
                    for remap in remaps {
                        written.formUnion(try bluetooth.resetButtonFunction(remap))
                        self.publish { self.update(\.remappedSideButtons, self.remappedSideButtons.filter { $0.id != remap.id }) }
                    }
                    let done = SideButtonReset.doneText(profiles: written.count)
                    self.publish {
                        self.isResettingSideButtons = false
                        self.sideButtonResetDone = done
                    }
                } else {
                    guard RazerDevices.resetsOnboardSideButtonsOverUSB(pid: transport.productID) else {
                        throw HIDDevice.HIDError.notSupported
                    }
                    var slot: UInt8?
                    for remap in remaps {
                        slot = try SideButtonReset.reset(remap: remap, on: transport)
                        self.publish { self.update(\.remappedSideButtons, self.remappedSideButtons.filter { $0.id != remap.id }) }
                    }
                    let done = SideButtonReset.usbDoneText(slot: slot)
                    self.publish {
                        self.isResettingSideButtons = false
                        self.sideButtonResetDone = done
                    }
                }
            } catch {
                let text = SideButtonReset.failureText(error)
                self.publish {
                    self.isResettingSideButtons = false
                    self.sideButtonResetError = text
                    self.lastWriteFailure = Date()
                }
            }
            // Read again either way, so the notice shows what the mouse holds now.
            self.checkSideButtons()
        }
    }

    /// Always sent, the current rate too: the app's idea of it can be stale (not read yet, or
    /// another change still queued), and dropping a click on it would lose the user's last
    /// choice. Only an actual change un-marks the active profile.
    func setPollRate(_ hz: Int) {
        userCommand { [weak self] in
            guard let self else { return }
            let ok = (try? self.ensureDevice()).map { Self.sendPollingRate(hz, to: $0) } ?? false
            self.publish {
                guard ok else { self.lastWriteFailure = Date(); return }
                // 0 is a rate not read yet, which the popover shows as the default 1000.
                let changed = (self.pollRate == 0 ? 1000 : self.pollRate) != hz
                self.pollRate = hz
                if changed { self.clearActiveProfileIfNeeded() }
            }
        }
    }

    /// io-queue only. Sets the rate with the command this mouse takes. A polling_rate2 mouse
    /// goes through `DeviceProbe.writePollingRate`, the device test's own write: both of
    /// OpenRazer's writes, then a read-back, and the read decides (from fn-milans's Basilisk
    /// V4 Pro work, #55). Polling_rate2 is USB only, so that mouse is always an `HIDDevice`.
    private static func sendPollingRate(_ hz: Int, to dev: any RazerTransport) -> Bool {
        let command = RazerDevices.pollingCommand(pid: dev.productID)
        guard let hid = dev as? HIDDevice, command != .classic else {
            return (try? dev.sendWithRetry(RazerCommands.setPollingRate(hz))) != nil
        }
        // A failed slot read fails the change, as for lighting, rather than writing a slot
        // that may not be in use.
        guard let slot = try? pollingSlot(of: hid) else { return false }
        return (try? DeviceProbe.writePollingRate(ActiveSlotChannel(base: hid, slot: slot), hz: hz,
                                                  command: command))?.confirmed ?? false
    }

    /// The onboard slot the polling rate goes to, as `lightingSlot` does for lighting, on the
    /// models in `RazerDevices.pollingInActiveSlot`.
    static func pollingSlot(of dev: any RazerTransport) throws -> UInt8 {
        try activeSlot(of: dev, if: RazerDevices.pollingInActiveSlot.contains(dev.productID))
    }

    /// The onboard slot lighting goes to: the one in use on a model in
    /// `RazerDevices.lightsInActiveSlot`, slot 1 (VARSTORE) on every other, with nothing sent.
    /// A mouse that refuses the read gets slot 1. A link failure throws, so the change counts
    /// as failed instead of landing in a slot that may not be in use.
    static func lightingSlot(of dev: any RazerTransport) throws -> UInt8 {
        try activeSlot(of: dev, if: RazerDevices.lightsInActiveSlot.contains(dev.productID))
    }

    /// The onboard slot DPI and the DPI stages go to, as `lightingSlot` does for lighting, on
    /// the models in `RazerDevices.dpiInActiveSlot`.
    static func dpiSlot(of dev: any RazerTransport) throws -> UInt8 {
        try activeSlot(of: dev, if: RazerDevices.dpiInActiveSlot.contains(dev.productID))
    }

    /// The slot in use when `follows`, slot 1 (VARSTORE) otherwise, with nothing sent.
    private static func activeSlot(of dev: any RazerTransport, if follows: Bool) throws -> UInt8 {
        guard follows else { return Razer.varstore }
        do {
            return ActiveSlotChannel.slot(from: try dev.sendWithRetry(DeviceTestSteps.activeSlotRead)) ?? Razer.varstore
        } catch HIDDevice.HIDError.commandFailed, HIDDevice.HIDError.notSupported {
            return Razer.varstore
        }
    }

    /// Sets brightness on every lit zone the model has (`RazerDevices.brightnessLeds`).
    /// Throws on the first confirmed zone that refuses, so a half-dimmed mouse counts as a
    /// failed write. Zones that come only from the effect table are best effort, like the
    /// effect writes to them: a refusal there doesn't fail the slider. A zone in `separate`
    /// gets its own value instead of `raw`.
    static func writeBrightness(_ raw: UInt8, separate: [UInt8: UInt8] = [:], to dev: any RazerTransport) throws {
        let confirmed = RazerDevices.confirmedBrightnessLeds(pid: dev.productID)
        let slot = try lightingSlot(of: dev)
        for led in RazerDevices.brightnessLeds(pid: dev.productID) {
            let report = ActiveSlotChannel.pointed(RazerCommands.setBrightness(separate[led] ?? raw, led: led), at: slot)
            if confirmed.contains(led) {
                _ = try dev.sendWithRetry(report)
            } else {
                _ = try? dev.sendWithRetry(report)
            }
        }
    }

    /// Every light at one level, whatever each had.
    func setBrightness(_ percent: Int) {
        let pct = max(0, min(percent, 100))
        userCommand { [weak self] in
            guard let self else { return }
            let pid: Int? = try? {
                let dev = try self.ensureDevice()
                let led = RazerDevices.brightnessReadLed(pid: dev.productID, for: RazerDevices.brightnessLed(pid: dev.productID))
                let raw = RazerCommands.brightnessRaw(fromPercent: pct)
                try Self.writeBrightness(raw, to: dev)
                if RazerDevices.verifiesBrightnessWrite(pid: dev.productID) {
                    let read = ActiveSlotChannel.pointed(RazerCommands.getBrightness(led: led),
                                                         at: try Self.lightingSlot(of: dev))
                    let readback = try dev.sendWithRetry(read).arguments[2]
                    guard readback == raw else { throw HIDDevice.HIDError.commandFailed }
                }
                self.forgetDimmedLights(dev)
                return dev.productID
            }()
            self.publish {
                guard let pid else { self.lastWriteFailure = Date(); return }
                self.brightness = pct; self.clearActiveProfileIfNeeded()
                self.lightLevels = Self.levels(pid: pid) { _ in pct }
                self.lightingChanges &+= 1
            }
        }
    }

    /// One light's brightness, leaving the others as they are. Only on a model whose lights
    /// are known to hold their own (`RazerDevices.separateLights`).
    ///
    /// The others get the level they have sent again. The Cobra HyperSpeed dims its lights while
    /// it moves, and a light not written along with one changed meanwhile stays dark after it
    /// stops, with its level still reading right. Dragging a slider moves the mouse, so that was
    /// nearly every change. Resending the colour didn't bring it back (seen over the dongle,
    /// 2026-12-15).
    func setBrightness(_ percent: Int, led: UInt8) {
        let pct = max(0, min(percent, 100))
        let shown = lightLevels
        userCommand { [weak self] in
            guard let self else { return }
            let ok = (try? {
                let dev = try self.ensureDevice()
                // The mouse may have been swapped since the page was drawn.
                guard let lights = RazerDevices.separateLights[dev.productID], lights.contains(where: { $0.led == led }) else {
                    throw HIDDevice.HIDError.notSupported
                }
                let slot = try Self.lightingSlot(of: dev)
                // Read now and kept raw: what the app last showed may be old, and a percent
                // would round. One that can't be read gets the level last shown, since leaving
                // it out could leave it dark; one never seen is left alone.
                var levels: [UInt8: UInt8] = [:]
                for other in lights.map(\.led) where other != led {
                    let reply = try? dev.sendWithRetry(ActiveSlotChannel.pointed(RazerCommands.getBrightness(led: other), at: slot))
                    if let reply, reply.arguments[1] == other {
                        levels[other] = reply.arguments[2]
                    } else {
                        levels[other] = shown[other].map(RazerCommands.brightnessRaw(fromPercent:))
                    }
                }
                levels[led] = RazerCommands.brightnessRaw(fromPercent: pct)
                for light in lights.map(\.led) {
                    guard let raw = levels[light] else { continue }
                    let write = ActiveSlotChannel.pointed(RazerCommands.setBrightness(raw, led: light), at: slot)
                    if light == led { _ = try dev.sendWithRetry(write) } else { _ = try? dev.sendWithRetry(write) }
                }
                self.forgetDimmedLight(led, dev)
                return true
            }()) != nil
            self.publish {
                guard ok else { self.lastWriteFailure = Date(); return }
                self.lightLevels[led] = pct
                self.update(\.brightness, self.lightLevels.values.max() ?? pct)
                self.clearActiveProfileIfNeeded()
                self.lightingChanges &+= 1
            }
        }
    }

    /// `level` for each light of a model with separate ones; empty for any other.
    private static func levels(pid: Int, _ level: (UInt8) -> Int) -> [UInt8: Int] {
        Dictionary(uniqueKeysWithValues: (RazerDevices.separateLights[pid] ?? []).map { ($0.led, level($0.led)) })
    }

    /// Sets the lighting effect (using the current `lightingColor` for static and breathing).
    /// Like the other setters: the device write happens on `io`, and `effect` is published
    /// only on success — the picker never claims lighting the mouse didn't take.
    func setEffect(_ newEffect: LightingEffect) {
        // A click on the chosen effect (the picker passes every click on), or any caller
        // re-sending the current one: a no-change "set" must not resend the command or
        // un-mark the active profile (the config didn't change).
        // What's published must be what's sent: an effect this mouse lacks is the static colour.
        let newEffect = supported(newEffect)
        guard newEffect != intendedEffect else { return }
        sendLighting(newEffect, color: lightingColor) { _ in }
    }

    /// Sets the lighting colour. Breathing keeps breathing in the new colour; any other effect
    /// switches to static. Bluetooth always gets static, the only effect it has a command for,
    /// whatever effect is left over from USB.
    func setColor(_ rgb: RGB) {
        let target = colorPickEffect
        // No-change re-click. Not while a write is queued: what it lands on isn't known yet.
        guard !(pendingEffect.value == nil && effect == target && lightingColor == rgb) else { return }
        sendLighting(target, color: rgb) { _ in self.lightingColor = rgb }
    }

    /// The one place a lighting command is built: the effect the mouse with these effects
    /// runs for the one asked for, and the command for it on each of `leds`
    /// (`RazerDevices.effectLeds`), in order.
    nonisolated static func lightingCommand(_ effect: LightingEffect, color: RGB, waveSpeed: UInt8,
                                            effects: [LightingEffect],
                                            leds: [UInt8]) -> (effect: LightingEffect, reports: [RazerReport]) {
        let landed = supported(effect, in: effects)
        return (landed, RazerCommands.effect(landed, color: color, leds: leds, waveSpeed: waveSpeed))
    }

    /// Sends an effect to every zone it was built for. Every zone gets its write, even after
    /// one refuses: a logo that has no wave must not keep the scroll wheel from getting it.
    /// Succeeds when any zone took it, since ZERO_LED is listed first on mice where some
    /// firmware shows it and some doesn't. Throws the last error when none did.
    static func writeLighting(_ reports: [RazerReport], to dev: any RazerTransport) throws {
        var lastError: Error?
        var anyTook = false
        let slot = try lightingSlot(of: dev)
        for report in reports {
            do {
                _ = try dev.sendWithRetry(ActiveSlotChannel.pointed(report, at: slot))
                anyTook = true
            } catch {
                lastError = error
            }
        }
        if !anyTook { throw lastError ?? HIDDevice.HIDError.commandFailed }
    }

    /// An effect this mouse has: on a static-only one, breathing, spectrum or wave (from a
    /// profile, or any caller) lands as the static colour (or the first effect it has, for a
    /// mouse without one). Writes apply it again on `io`, for the mouse they actually reach
    /// (`sendLighting`, `applyProfile`), so a switch of mouse mid-write can't slip one through.
    func supported(_ effect: LightingEffect) -> LightingEffect {
        Self.supported(effect, in: availableEffects)
    }

    nonisolated static func supported(_ effect: LightingEffect, in effects: [LightingEffect]) -> LightingEffect {
        if effects.contains(effect) { return effect }
        return effects.contains(.staticColor) ? .staticColor : effects.first ?? .staticColor
    }

    /// Sets the wave's speed. Sent to the mouse straight away while it runs Wave; otherwise
    /// kept for the next time Wave is picked.
    func setWaveSpeed(_ speed: UInt8) {
        guard speed != waveSpeed else { return }
        // intendedEffect is always one this mouse has, so Wave here means the mouse has it.
        guard intendedEffect == .wave else {
            waveSpeed = speed
            return
        }
        // Kept even if the mouse changed under the write and got its static colour instead,
        // as the speed is kept whenever Wave isn't running.
        sendLighting(.wave, color: lightingColor, waveSpeed: speed) { _ in self.waveSpeed = speed }
    }

    /// Every lighting change the user makes goes through here, so it is the one place the
    /// effect and colour controls need to preempt a background read.
    /// The command is built on `io` for the mouse the write reaches, which may not be the one
    /// it was asked for: an effect that mouse lacks lands as one it has, and that's what's
    /// published (and handed to `onSuccess`).
    private func sendLighting(_ effect: LightingEffect, color: RGB, waveSpeed: UInt8? = nil,
                              onSuccess: @escaping @Sendable (LightingEffect) -> Void) {
        let token = pendingEffect.begin(effect)
        let speed = waveSpeed ?? self.waveSpeed
        userCommand { [weak self] in
            guard let self else { return }
            let landed = try? { () throws -> LightingEffect in
                let device = try self.ensureDevice()
                let (landed, reports) = Self.lightingCommand(effect, color: color, waveSpeed: speed,
                                                             effects: RazerDevices.effects(pid: device.productID),
                                                             leds: RazerDevices.effectLeds(pid: device.productID))
                try Self.writeLighting(reports, to: device)
                self.lightingResend.lightingSet()
                return landed
            }()
            self.publish {
                self.pendingEffect.finish(token)
                guard let landed else { self.lastWriteFailure = Date(); return }
                self.effect = landed
                onSuccess(landed)
                self.saveLighting()
                self.clearActiveProfileIfNeeded()
                self.lightingChanges &+= 1
            }
        }
    }

    // MARK: - Profiles

    /// Main thread. After a lighting write lands, so the next launch shows it.
    private func saveLighting() {
        guard let key = deviceKey else { return }
        lightingStore.save(effect: effect, color: lightingColor, forDevice: key)
    }

    private func clearActiveProfileIfNeeded() {
        guard activeProfileID != nil else { return }
        activeProfileID = nil
        if let key = profilesStorageKey { ProfileStore.setActiveProfileID(nil, forDevice: key) }
    }

    /// Called by `ButtonRemapper.onManualChange` — a remap edit made outside `applyProfile`
    /// means the live config no longer matches the active profile.
    func clearActiveProfileIfManuallyChanged() { clearActiveProfileIfNeeded() }

    /// Where the currently-displayed `profiles` are persisted. Falls back to the key they
    /// were loaded under when `deviceKey` clears on a dongle unplug — rename/delete are pure
    /// app-side operations on a list the user can still see, and silently ignoring them
    /// (the field snapping back, the confirmed delete not deleting) reads as broken.
    private var profilesStorageKey: String? { deviceKey ?? profilesLoadedForKey }
    private var profilesLoadedForKey: String?

    /// Captures the current live DPI/poll/brightness/lighting + the remapper's button mappings
    /// as a new named profile for the connected mouse.
    func saveCurrentAsProfile(name: String, remapper: ButtonRemapper) {
        // dpi == 0 means the settings read hasn't succeeded yet — snapshotting it would
        // save a profile that later applies as 100 DPI (the protocol clamp floor). The
        // "+" chip is disabled in that state; this guard is the belt to its braces.
        guard let key = deviceKey, dpi != 0 else { return }
        // Where the link can't report its rate, `pollRate` may be another link's or mouse's.
        let profile = MouseProfile(name: name, dpi: dpi, pollRate: pollRate == 0 || !supportsPollRate ? 1000 : pollRate,
                                    brightness: brightness,
                                    // No LEDs → no effect captured (the picker isn't even
                                    // shown); an empty string keeps the summary honest.
                                    effect: deviceHasLighting ? supported(effect).rawValue : "",
                                    color: lightingColor,
                                    buttonMappings: remapper.mappings,
                                    // The stage table the DPI button cycles is config too.
                                    dpiStages: dpiStages.isEmpty ? nil : dpiStages,
                                    waveSpeed: deviceHasLighting && supported(effect) == .wave ? waveSpeed : nil,
                                    lightLevels: separateLights.differ
                                        ? Dictionary(uniqueKeysWithValues: separateLights.map { (Int($0.led), $0.level) })
                                        : nil,
                                    setsPollRate: supportsPollRate ? nil : false)
        profiles.append(profile)
        ProfileStore.save(profiles, forDevice: key)
        activeProfileID = profile.id
        ProfileStore.setActiveProfileID(profile.id, forDevice: key)
    }

    /// Whether applying `profile` writes the lights: only on a mouse with lighting, and only
    /// when the profile holds an effect. One saved while the mouse showed no lighting holds
    /// none (""), and read as `.off` it would turn the lights off on a mouse whose lighting
    /// the app offers only since (the Pro Click V2). Applying it leaves them alone.
    nonisolated static func appliesLighting(_ profile: MouseProfile, deviceHasLighting: Bool) -> Bool {
        deviceHasLighting && !profile.effect.isEmpty
    }

    /// Whether the brightness just read contradicts `profile`. Never on one that doesn't set
    /// lighting (`appliesLighting`): it was saved where the mouse had no lighting controls, so
    /// its brightness was never the mouse's, and applying it again wouldn't bring it level.
    nonisolated static func brightnessDrifted(from profile: MouseProfile, deviceHasLighting: Bool,
                                              brightness: Int?, levels: [UInt8: Int]) -> Bool {
        guard appliesLighting(profile, deviceHasLighting: deviceHasLighting) else { return false }
        guard levels.isEmpty else { return levels.contains { $0.value != profile.level(of: $0.key) } }
        return brightness.map { $0 != profile.brightness } ?? false
    }

    /// Applies a saved profile's DPI/poll/brightness/lighting and button remaps to the live
    /// mouse. Sends directly on `io` rather than through the public setters: those un-mark
    /// the active profile on every manual change, and publish per-value — whereas an apply
    /// is all-or-nothing: every part (including the software-side button remaps) lands only
    /// when the device took the whole config, so a failed apply changes nothing.
    func applyProfile(_ profile: MouseProfile, remapper: ButtonRemapper) {
        guard let key = deviceKey else {
            profileApplyFailed = true
            return
        }
        profileApplyFailed = false

        let dpi = UInt16(max(100, min(profile.dpi, 45000)))
        let savedHz = profile.pollRate == 0 ? 1000 : profile.pollRate
        let brightnessPct = max(0, min(profile.brightness, 100))
        let effect = supported(profile.lightingEffect)
        // A profile saved before the speed existed keeps whatever speed the slider has.
        let speed = profile.waveSpeed ?? waveSpeed
        let color = profile.color
        let mappings = profile.buttonMappings
        // Restore the onboard stage table (what the DPI button cycles) when the profile
        // captured one, marking the stage matching the profile's DPI active. Written before
        // the explicit DPI set so the current DPI always ends up as the profile says.
        // Clamped exactly like the wire command clamps, so what gets published (and what a
        // later "+" re-snapshots) is what the device actually stored.
        let stages = (profile.dpiStages ?? []).prefix(RazerCommands.maxDPIStages)
            .map { max(100, min($0, 45000)) }
        let stagesReport = stages.isEmpty ? nil
            : RazerCommands.setDPIStages(stages, activeStage: stages.firstIndex(of: profile.dpi) ?? 0)
        // A colour picked while the profile is still applying builds on the profile's effect.
        let token = Self.appliesLighting(profile, deviceHasLighting: deviceHasLighting) ? pendingEffect.begin(effect) : nil

        userCommand { [weak self] in
            guard let self else { return }
            guard let dev = try? self.ensureDevice() else {
                self.publish {
                    if let token { self.pendingEffect.finish(token) }
                    self.lastWriteFailure = Date(); self.profileApplyFailed = true
                }
                return
            }
            self.noteOwnDpiChange()
            // No stage table on a one-byte DPI mouse, whatever the profile holds.
            let sendsStages = stagesReport != nil && !RazerDevices.usesOneByteDPI(pid: dev.productID)
            let stagesOK = !sendsStages || stagesReport.map { report in
                (try? dev.sendWithRetry(ActiveSlotChannel.pointed(report, at: try Self.dpiSlot(of: dev)))) != nil
            } ?? true
            let landedDPI = try? Self.writeDPI(dpi, to: dev)
            let dpiOK = landedDPI != nil
            self.noteOwnDpiChange()
            // A profile saved on an 8000 Hz mouse asks no more of this one than it can do.
            // Capped for the mouse this reaches, which may not be the one the profile was
            // applied on if they changed in between.
            let hz = RazerDevices.profilePollingRate(savedHz, pid: dev.productID)
            // Not sent where the rate never lands: it would only count as a failed apply. Nor
            // from a profile saved on such a link, which never knew the rate.
            let skipsPoll = !profile.appliesPollRate || RazerDevices.ignoresPollingWrites(pid: dev.productID)
            let pollLanded = !skipsPoll && Self.sendPollingRate(hz, to: dev)
            let pollOK = skipsPoll || pollLanded
            // Lighting commands only count on models that have lighting — the Atheris
            // (correctly) refuses them, and that must not block its profiles from applying.
            let hasLighting = Self.appliesLighting(profile, deviceHasLighting: RazerDevices.hasLighting(pid: dev.productID))
            let levels = Self.levels(pid: dev.productID, profile.level(of:))
            let brightOK = !hasLighting || !RazerDevices.hasBrightness(pid: dev.productID)
                || (try? Self.writeBrightness(RazerCommands.brightnessRaw(fromPercent: brightnessPct),
                                              separate: levels.mapValues(RazerCommands.brightnessRaw(fromPercent:)),
                                              to: dev)) != nil
            if hasLighting, brightOK { self.forgetDimmedLights(dev) }
            // Built for the mouse it reaches: if that changed since the profile was read, an
            // effect it lacks lands as one it has.
            let (landed, lighting) = Self.lightingCommand(effect, color: color, waveSpeed: speed,
                                                          effects: RazerDevices.effects(pid: dev.productID),
                                                          leds: RazerDevices.effectLeds(pid: dev.productID))
            let lightOK = !hasLighting || (try? Self.writeLighting(lighting, to: dev)) != nil
            if hasLighting, lightOK { self.lightingResend.lightingSet() }
            let allOK = stagesOK && dpiOK && pollOK && brightOK && lightOK
            let anyOK = dpiOK || pollLanded || (hasLighting && (brightOK || lightOK))
                || (sendsStages && stagesOK)
            self.publish {
                if let token { self.pendingEffect.finish(token) }
                if sendsStages, stagesOK {
                    self.dpiStages = stages
                    self.activeDpiStage = stages.firstIndex(of: Int(dpi)) ?? 0
                }
                if let landedDPI { self.dpi = landedDPI }
                if pollLanded { self.pollRate = hz }
                if hasLighting && brightOK {
                    self.brightness = levels.values.max() ?? brightnessPct
                    self.lightLevels = levels
                }
                // The contains-check covers a profile deleted while the writes were in
                // flight — marking it active would persist a dangling id.
                if allOK, self.profiles.contains(where: { $0.id == profile.id }) {
                    remapper.setMappings(mappings)
                    if hasLighting {
                        self.effect = landed
                        self.lightingColor = color
                        if landed == .wave { self.waveSpeed = speed }
                        self.saveLighting()
                        self.lightingChanges &+= 1
                    }
                    self.activeProfileID = profile.id
                    ProfileStore.setActiveProfileID(profile.id, forDevice: key)
                } else {
                    // Partial/failed apply: don't claim the profile is active, surface the
                    // failure, and let the UI snap optimistic state back to reality. A
                    // partial apply also invalidates whatever profile WAS active — the
                    // config is now a hybrid that matches neither.
                    self.lastWriteFailure = Date()
                    self.profileApplyFailed = true
                    if anyOK { self.clearActiveProfileIfNeeded() }
                }
            }
        }
    }

    func renameProfile(_ id: UUID, to newName: String) {
        // Same trim-and-reject-empty rule as profile creation — a whitespace-only commit
        // would leave a blank, unclickable-looking chip on the main page.
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let key = profilesStorageKey,
              let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[idx].name = name
        ProfileStore.save(profiles, forDevice: key)
    }

    func deleteProfile(_ id: UUID) {
        guard let key = profilesStorageKey else { return }
        profiles.removeAll { $0.id == id }
        ProfileStore.save(profiles, forDevice: key)
        if activeProfileID == id {
            activeProfileID = nil
            ProfileStore.setActiveProfileID(nil, forDevice: key)
        }
    }

    /// Populate plausible state for the `render-ui` preview command (no device needed).
    func loadPreviewState() {
        connected = true
        deviceName = "Razer Cobra HyperSpeed"
        deviceID = 0x00DB
        batteryPercent = 72
        charging = false
        dpi = 1600
        // The stages read from the mouse, as the real popover has them: their own chips, the
        // custom chip after them, and the Edit button.
        dpiStages = [400, 800, 1600, 3200, 6400]
        activeDpiStage = 2 // 1600, zero-based
        pollRate = 1000
        timeEstimate = "~2d 19h left (est.)" // matches BatteryHistory.estimateString's real format
        let now = Date()
        // Every number agrees at 1%/hr: 100% 28h ago, 72% now, 67h left to the 5% every charge
        // ends at, and past charges of about 95h (100% to 5%). The screenshots show the chart
        // and the figures side by side.
        batterySamples = stride(from: 0, through: 28, by: 1).map {
            BatterySample(t: now.addingTimeInterval(Double($0) * -3600), pct: min(100, 72 + $0))
        }.reversed()
        // The charge before it (dimmed context on the usage chart), with a 2h charge gap.
        let previousEnd = now.addingTimeInterval(-30 * 3600)
        previousCycleSamples = stride(from: 0, through: 95, by: 1).map {
            BatterySample(t: previousEnd.addingTimeInterval(Double($0) * -3600), pct: min(100, 5 + $0))
        }.reversed()
        dischargeRatePerHour = 1.0
        cycleStartedAt = batterySamples.first?.t
        cycleStartedPercent = batterySamples.first?.pct
        let cycleHours: [Double] = [95, 94, 97, 95, 93, 96] // the first is previousCycleSamples
        var cycleEnd = previousEnd
        pastCycles = cycleHours.map { hours in
            let cycle = ChargeCycleSummary(start: cycleEnd.addingTimeInterval(-hours * 3600),
                                           end: cycleEnd, startPercent: 100, endPercent: 5)
            cycleEnd = cycle.start.addingTimeInterval(-2 * 3600) // charging in between
            return cycle
        }
        averageCycleHours = 95
        // What the battery usage page reads its time remaining from, matching `timeEstimate`.
        lastBatterySnapshot = LastBatterySnapshot(
            deviceKey: "preview", productID: 0x00DB, deviceName: "Razer Cobra HyperSpeed", percent: 72,
            observedAt: now, estimatedHoursRemaining: 67, wasCharging: false
        )
        updateStatusText()
        let p1 = MouseProfile(name: "Work", dpi: 1600, pollRate: 1000, brightness: 60,
                               effect: LightingEffect.staticColor.rawValue, color: RGB(r: 0x44, g: 0xD6, b: 0x2C), buttonMappings: [:])
        let p2 = MouseProfile(name: "Gaming", dpi: 6400, pollRate: 1000, brightness: 100,
                               effect: LightingEffect.spectrum.rawValue, color: RGB(r: 255, g: 0, b: 0), buttonMappings: [:])
        profiles = [p1, p2]
        activeProfileID = p1.id
    }

    /// For the `render-ui offline` preview: keep last-known values but mark disconnected.
    func setPreviewOffline() {
        connected = false
        let readingDate = Date().addingTimeInterval(-2 * 60)
        lastBatterySnapshot = LastBatterySnapshot(
            deviceKey: "preview", productID: deviceID ?? 0x00DB,
            deviceName: deviceName ?? "Razer Mouse", percent: batteryPercent ?? 72,
            observedAt: readingDate, estimatedHoursRemaining: 39, wasCharging: false
        )
        updateStatusText()
    }

    /// For the `render-ui razer-software` preview: a change that didn't go through just now.
    func setPreviewWriteFailed() { lastWriteFailure = Date() }

    /// For the `render-ui held` preview: a wired mouse another app holds exclusively (#139).
    func setPreviewHeldByAnotherApp() {
        deviceID = 0x0060
        deviceName = "Razer Lancehead Tournament Edition"
        deviceHasBattery = false
        connected = false
        lastError = String(describing: HIDDevice.HIDError.openFailed(kIOReturnExclusiveAccess))
        heldByAnotherApp = true
        updateStatusText()
    }

    /// For the `render-ui held-at-launch` preview: held before MacRazer ever opened it, so
    /// the app never learned its name.
    func setPreviewHeldAtLaunch() {
        setPreviewHeldByAnotherApp()
        deviceID = nil
        deviceName = nil
        updateStatusText()
    }

    /// For the `render-ui bluetooth-connected` preview: the Cobra HyperSpeed controlled over
    /// Bluetooth, so the Bluetooth-only layout (no polling rate, no profiles) renders.
    func setPreviewBluetoothConnected() {
        deviceID = 0x00DC
        deviceIsBluetooth = true
        dpiStages = [400, 800, 1600, 3200, 6400]
        activeDpiStage = 3
        dpi = 3200
    }

    /// For `render-ui`'s `lights` (level) and `mixed`.
    func setPreviewSeparateLights(_ levels: [UInt8: Int]) {
        lightLevels = levels
        brightness = levels.values.max() ?? brightness
    }

    /// For the `render-remap side-buttons` preview: the Cobra over Bluetooth with its side
    /// buttons saved to Ctrl+V and Ctrl+C, as the report that led to `SideButtonReset` had them.
    func setPreviewSideButtonsRemapped() {
        setPreviewBluetoothConnected()
        remappedSideButtons = [
            .init(id: 4, current: [0x02, 0x02, 0x01, 0x19, 0, 0, 0], factory: SideButtonReset.mouseBlock(4)),
            .init(id: 5, current: [0x02, 0x02, 0x01, 0x06, 0, 0, 0], factory: SideButtonReset.mouseBlock(5)),
        ]
    }

    /// For the `render-ui bluetooth` preview: a Razer mouse is on Bluetooth, so no USB control
    /// (dongle present, name known, but no live battery/DPI readings).
    func setPreviewBluetooth() {
        connected = false
        batteryPercent = nil
        timeEstimate = nil
        bluetoothMouse = .needsModeSwitch(name: "Cobra HS")
        updateStatusText()
    }

    /// For the `render-ui viper` preview: a Viper Ultimate on its dongle, with the power
    /// settings it reports.
    func setPreviewViperUltimate() {
        deviceName = "Razer Viper Ultimate"
        deviceID = 0x007B
        sleepTimeout = 300
        lowBatteryThreshold = 15
    }

    // MARK: - Helpers

    /// Writes out the throttled savers' in-memory tail (up to five minutes of samples and
    /// learned rate, and ~30s of curve updates, otherwise dropped on every clean quit).
    /// Called from `applicationWillTerminate`.
    /// Best-effort with a short timeout: the serial queue may be mid-poll inside the HID
    /// retry ladder (seconds of sleeps against a flaky dongle), and wedging quit behind
    /// that is worse than losing the tail — the timeout path just matches the old
    /// unclean-quit behavior.
    func flushHistoryToDisk() {
        let done = DispatchSemaphore(value: 0)
        io.async {
            self.history.saveNow()
            self.curveModel?.saveNow()
            if let snapshot = self.latestBatterySnapshotForIO {
                self.lastBatterySnapshotStore.save(snapshot, force: true)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    /// io-queue only: snapshot of everything the UI derives from `history`, decimated for
    /// display. Shared by the poll path and the device-swap republish so the two can't
    /// drift (e.g. one of them forgetting the decimation).
    private func historySnapshot() -> (samples: [BatterySample], previous: [BatterySample], rate: Double?, cycleStart: Date?, cycleStartPct: Int?) {
        (BatteryHistory.decimatedForDisplay(history.samples),
         BatteryHistory.decimatedForDisplay(history.previousCycleSamples),
         history.currentRatePerHour,
         history.cycleStartedAt,
         history.cycleStartedPercent)
    }

    /// io-queue only. The serial number read the last time a device was opened, and the
    /// interface it was read from, so a reopen doesn't have to ask again. Only a successful
    /// read is kept: a serial that failed to resolve is retried on the next open, which the
    /// same-session key upgrade below depends on. Cleared by `forceCheck` on any plug or
    /// unplug, and by `releaseDeviceIfNeeded` on any USB-level failure, since either can mean
    /// a different unit now sits on the same interface.
    private var knownSerial: (locationID: Int, pid: Int, serial: String)?

    /// The serial each link last reported, across launches (`RememberedSerialStore`).
    private let rememberedSerials = RememberedSerialStore()

    /// Which keys the user said are one mouse, and where each was seen (`MouseLinkData`).
    private let mouseLinks = MouseLinkStore()

    /// io-queue only. The key `DeviceIdentity` chose for the open link, before links. The
    /// session key it is given next time. `historyKey` is the one the settings are read under.
    private var rawKey: String?

    /// io-queue only. Whether `rawKey` was published as the mouse's own key (`settles`).
    private var sightingSettled = false

    /// io-queue only. When the open link was last asked for its serial, so a failed read is
    /// asked again every `DeviceIdentity.serialRetryInterval`, not on every poll.
    private var lastSerialAttempt: Date?

    /// io-queue only. A link whose mouse answered the serial read without a usable serial
    /// (sent blanks or zeros, or kept refusing it). Asked again only rarely
    /// (`DeviceIdentity.absentSerialRetryInterval`), since most such mice never have one.
    private var serialAbsent: (locationID: Int, pid: Int)?

    /// io-queue only. How many times in a row a link refused the serial read.
    private var serialRefusals: (locationID: Int, pid: Int, count: Int)?

    /// io-queue only. How many retries in a row on one open handle the serial read went
    /// unanswered, while the handle stayed open (so the mouse answers its other reads). Only for
    /// whether its product id key counts as the mouse's own (`serialGivenUp`): the retry keeps
    /// asking on the short interval, as a waking mouse needs. Cleared on each new open.
    private var serialUnanswered: (locationID: Int, pid: Int, count: Int)?

    /// io-queue only. Reads the serial from the open link; remembers it when it answers.
    /// `countsUnanswered`: only the retry on a handle kept open counts a missed read
    /// (`serialUnanswered`). A sleeping mouse's reopens miss too, and say nothing about it.
    private func probeSerial(_ d: any RazerTransport, countsUnanswered: Bool = false) -> String? {
        lastSerialAttempt = Date()
        switch DeviceIdentity.classify(Result { try d.sendWithRetry(RazerCommands.getSerial()) }) {
        case .serial(let serial):
            serialAbsent = nil
            serialRefusals = nil
            serialUnanswered = nil
            knownSerial = (d.locationID, d.productID, serial)
            rememberedSerials.remember(serial, pid: d.productID, locationID: d.locationID)
            return serial
        case .absent:
            serialAbsent = (d.locationID, d.productID)
            return nil
        case .refused:
            let sameLink = serialRefusals.map { $0.locationID == d.locationID && $0.pid == d.productID } ?? false
            let count = (sameLink ? serialRefusals?.count ?? 0 : 0) + 1
            serialRefusals = (d.locationID, d.productID, count)
            if DeviceIdentity.refusalsBackOff(count) { serialAbsent = (d.locationID, d.productID) }
            return nil
        case .noAnswer:
            guard countsUnanswered else { return nil }
            let sameLink = serialUnanswered.map { $0.locationID == d.locationID && $0.pid == d.productID } ?? false
            serialUnanswered = (d.locationID, d.productID, (sameLink ? serialUnanswered?.count ?? 0 : 0) + 1)
            return nil
        }
    }

    /// io-queue only. Whether the open link's serial is not coming: the mouse answered without
    /// one, kept refusing, or kept not answering (as many times as refusals back off after).
    /// Its product id key is then the mouse's own, for `MouseLinkData`.
    private func serialGivenUp(for d: any RazerTransport) -> Bool {
        if serialAbsent(for: d) { return true }
        guard let unanswered = serialUnanswered, unanswered.locationID == d.locationID,
              unanswered.pid == d.productID else { return false }
        return DeviceIdentity.refusalsBackOff(unanswered.count)
    }

    /// io-queue only. The link `historyKey` was chosen on, so a failed serial read on another
    /// link prefers that link's remembered serial over the previous mouse's key.
    private var historyLink: (pid: Int, locationID: Int)?

    /// io-queue only. Whether the open link's serial is known.
    private func serialKnown(for d: any RazerTransport) -> Bool {
        knownSerial.map { $0.locationID == d.locationID && $0.pid == d.productID } ?? false
    }

    /// io-queue only. Whether the open link answered the serial read without a usable serial.
    private func serialAbsent(for d: any RazerTransport) -> Bool {
        serialAbsent.map { $0.locationID == d.locationID && $0.pid == d.productID } ?? false
    }

    /// io-queue only. Decides what a failed battery read does to the open handle.
    ///
    /// A timeout is the dongle answering for a mouse that didn't: asleep, switched off, out of
    /// range. The handle is fine, and keeping it spares a re-enumerate, reopen and serial read
    /// on every poll until the mouse is back. It is kept only once the serial is known,
    /// though: while it isn't, reopening is how it gets asked for again when the mouse wakes,
    /// and without that the session's history would stay under the PID fallback key.
    ///
    /// Replies that make no sense drop the handle, so the next poll starts clean. Anything at
    /// the USB level (the device gone, a failed transfer, a failed open) also forgets the
    /// serial, because the thing on that interface may no longer be the same mouse.
    private func releaseDeviceIfNeeded(after error: Error) {
        let serialKnown = device.map { self.serialKnown(for: $0) } ?? false
        let onDongle = device.map {
            !$0.isBluetooth && RazerDevices.connection(pid: $0.productID) == .wirelessDongle
        } ?? false
        let keep = Self.keepsHandleOnTimeout(
            serialKnown: serialKnown, onDongle: onDongle,
            // Only asked when it matters: an IOHID enumeration per failed poll otherwise.
            bluetoothControllable: { HIDDevice.bluetoothRazerMouse()?.controllablePID != nil })
        switch error {
        case HIDDevice.HIDError.timeout where keep:
            return
        case HIDDevice.HIDError.timeout, HIDDevice.HIDError.badResponse:
            break
        default:
            knownSerial = nil
        }
        device?.close() // release the user client now rather than at CF-dealloc time
        device = nil    // drop the handle so we reopen next tick
    }

    /// Whether a timeout keeps the open handle (see `releaseDeviceIfNeeded`). Not when the
    /// handle is a dongle and the mouse has turned up on Bluetooth: it is on one wireless
    /// link at a time, so the dongle will keep timing out, and only a reopen
    /// (`openTransport`) moves over to it.
    static func keepsHandleOnTimeout(serialKnown: Bool, onDongle: Bool,
                                     bluetoothControllable: () -> Bool) -> Bool {
        serialKnown && !(onDongle && bluetoothControllable())
    }

    /// Whether to skip the USB device for the Bluetooth one. A cable wins: it carries
    /// everything, Bluetooth only part of it. A dongle doesn't: it stays plugged in and
    /// enumerating whatever mode the mouse is in, and a mouse macOS has on Bluetooth has
    /// nothing behind the dongle (picking it timed out on every poll on the Cobra HyperSpeed).
    static func prefersBluetooth(over usb: RazerConnection?, bluetoothControllable: Bool) -> Bool {
        bluetoothControllable && usb == .wirelessDongle
    }

    /// `openTransport`'s choice of link, made without opening anything: Bluetooth when it can
    /// be controlled and USB has nothing, or only a dongle (`prefersBluetooth`).
    static func wouldOpenBluetooth(usbPresent: Bool, usbConnection: RazerConnection?,
                                   bluetoothControllable: Bool) -> Bool {
        bluetoothControllable
            && (!usbPresent || prefersBluetooth(over: usbConnection, bluetoothControllable: true))
    }

    /// io-queue only. Moves from one device's battery history to another's, in the order
    /// that loses nothing.
    ///
    /// The outgoing history holds up to `BatteryHistory.historySaveInterval` of samples, and
    /// its learned rate, in memory. They are written first, because `migrate` moves files
    /// and anything not yet on disk would be left behind. The placeholder history the app
    /// starts with (`outgoingKey` nil) belongs to no device and is not written. Static and
    /// closure-driven so the order can be tested without a mouse.
    static func handOverHistory(_ outgoing: BatteryHistory, outgoingKey: String?,
                                migrate: ((String) -> Void)?,
                                makeIncoming: () -> BatteryHistory) -> BatteryHistory {
        guard let outgoingKey else { return makeIncoming() }
        outgoing.saveNow()
        migrate?(outgoingKey)
        return makeIncoming()
    }

    /// Must be called on `io`. Picks the link to talk to the mouse over (`prefersBluetooth`).
    private func openTransport() throws -> any RazerTransport {
        let bt = HIDDevice.bluetoothRazerMouse().flatMap { m in m.controllablePID.map { (pid: $0, name: m.name) } }
        var usbError: Error?
        do {
            // Decided before opening, so an idle dongle isn't opened and closed on every poll.
            let usb = try HIDDevice.controlInterfaceAndDongle(vendorId: Razer.vendorId) // any Razer mouse
            let connection = RazerDevices.connection(pid: HIDDevice.productID(of: usb.pick))
            if !Self.prefersBluetooth(over: connection, bluetoothControllable: bt != nil) {
                let opened = try HIDDevice.openCableOrItsDongle(usb.pick, dongle: usb.dongle)
                if opened.onDongle { scheduleCableRecheck() }
                return opened.device
            }
        } catch {
            // Whatever stopped USB (nothing there, or Input Monitoring not granted, which
            // Bluetooth doesn't need) still leaves a Bluetooth mouse to try.
            guard bt != nil else { throw error }
            usbError = error
        }
        guard let bt else { throw HIDDevice.HIDError.notFound }
        // If Bluetooth fails too, report the USB problem when there was a real one: its
        // error text is what drives the Input Monitoring hint.
        var reportable = usbError
        if case .notFound? = usbError as? HIDDevice.HIDError { reportable = nil }
        // A slow failure (CoreBluetooth timeouts) blocks `io` for seconds, so it isn't
        // retried on every poll. A fast one, like a mouse that just went to sleep, is cheap
        // and retried normally, so it reconnects as soon as it wakes.
        if Self.shouldSkipBluetoothRetry(lastFailure: bluetoothOpenFailedAt, now: Date(),
                                         bypassCooldown: bypassBluetoothRetryCooldown) {
            throw reportable ?? HIDDevice.HIDError.notFound
        }
        let started = Date()
        // The first open is what shows the Bluetooth permission prompt, and Bluetooth stays
        // "unknown" while it's up, so that open times out. That isn't a failure to back off
        // from: the user may click Allow a second later.
        let askingPermission = CBManager.authorization == .notDetermined
        do {
            let device = try BluetoothDevice.open(pid: bt.pid, hidName: bt.name)
            bluetoothOpenFailedAt = nil
            return device
        } catch {
            if !bypassBluetoothRetryCooldown, !askingPermission,
               Date().timeIntervalSince(started) > 1 { bluetoothOpenFailedAt = Date() }
            throw reportable ?? error
        }
    }

    /// Must be called on `io`. Asks the mouse on a dock which lights it has
    /// (`RazerDevices.lightingFollowsDockedMouse`). Nothing heard either keeps what was known
    /// (a later read) or forgets it (a fresh open, which may be another mouse).
    private func probeDockedLighting(_ dev: any RazerTransport, keepingWhatWasKnown: Bool) {
        guard RazerDevices.lightingFollowsDockedMouse.contains(dev.productID),
              let channel = dev as? DeviceProbeChannel else { return }
        dockPollsSinceProbe = 0
        let found = DeviceProbe.dockedLighting(channel, shouldStop: { self.userWorkPending })
        // A probe cut short by a tap says nothing new, so it keeps what was known even on
        // open: forgetting would bring back lights an unlit mouse doesn't have.
        if found == .unknown, keepingWhatWasKnown || userWorkPending { return }
        RazerDevices.learnDockedLighting(found, pid: dev.productID)
    }

    /// Must be called on `io`.
    private func ensureDevice() throws -> any RazerTransport {
        if Self.mockMouse { throw HIDDevice.HIDError.timeout }
        if let d = device { return d }
        let d = try openTransport()
        device = d
        if d.isBluetooth { lightingResend.mayBeLost() } else { lightingResend.lightingSet() }
        return try identify(d)
    }

    /// Must be called on `io`, from the poll only, so a user's command never waits behind it.
    /// A link whose serial read failed stays open while the mouse answers its battery reads,
    /// so the open never asks again. Ask here instead. Not mid-test: the steps must all talk
    /// to the handle identify chose.
    private func retrySerialIfDue(_ d: any RazerTransport) throws -> any RazerTransport {
        guard !deviceTestActiveForIO,
              DeviceIdentity.serialRetryDue(serialKnown: serialKnown(for: d), serialAbsent: serialAbsent(for: d),
                                            lastAttempt: lastSerialAttempt, now: Date())
        else { return d }
        guard let serial = probeSerial(d, countsUnanswered: true) else {
            // A mouse that has no serial to give: its product id key is its own after all.
            settleSightingIfSerialAbsent(d)
            return d
        }
        // The usual answer is the key already in use (the remembered serial was right, or a
        // plug event only cleared `knownSerial`): keep the handle. The key is now known to be
        // the mouse's own.
        guard DeviceIdentity.reopensAfterRetry(probed: serial, sessionKey: rawKey) else {
            if !sightingSettled { noteSighting(d, key: serial, settled: true) }
            return d
        }
        // Another serial: reopen so the key and the settings follow it. Bluetooth tears down
        // on its own queue, so wait for it, or the cancel could land on the new connection.
        if let bluetooth = d as? BluetoothDevice { bluetooth.closeAndWait() } else { d.close() }
        device = nil
        return try ensureDevice()
    }

    /// Must be called on `io`, right after `d` is opened: picks the key its settings and
    /// history live under, and publishes who it is.
    private func identify(_ d: any RazerTransport) throws -> any RazerTransport {
        let pid = d.productID
        // Model-scoped (not per-serial) discharge curve, shared across every unit of a covered
        // model so data accumulates faster. Independent of the per-unit `historyKey` swap below
        // since the curve key is the same across both Cobra HyperSpeed PIDs and every serial.
        let newCurveKey = RazerDevices.dischargeCurveModelKey(pid: pid)
        if newCurveKey != curveModelKey {
            curveModelKey = newCurveKey
            curveModel = newCurveKey.map { DischargeCurveModel(modelKey: $0) }
        }
        // Per-unit key: the device's serial number if it reports one, else the PID. Lets two
        // mice of the same model keep separate settings. If the serial probe fails on a
        // reconnect (the wireless link is already known to be flaky) but we already have a
        // serial-keyed history for this session, keep using it instead of falling back to the
        // PID key — that fallback would fragment one mouse's history across two files on every
        // transient serial-read failure rather than just on a genuine device change. On a
        // fresh launch there is no session key yet: the serial last seen on this link is used
        // (a mouse still asleep after the Mac starts misses the read), retried until it answers.
        let serial: String?
        if let known = knownSerial, known.locationID == d.locationID, known.pid == pid {
            serial = known.serial
        } else {
            // A new open: only misses on this handle count toward giving up on the serial.
            serialUnanswered = nil
            serial = probeSerial(d)
        }
        let pidKey = String(format: "%04x", pid)
        let linksBefore = mouseLinks.load()
        // A saved "different mouse" answer, or a link the user made for this product id's key,
        // beats carrying the last link's key over: both say the carry-over would be a guess
        // against what the user told us.
        let preferPID = rawKey.map { linksBefore.saidDifferent($0, pidKey) } == true
            || linksBefore.link(containing: pidKey) != nil
        let choice = DeviceIdentity.choose(
            probed: serial, sessionKey: rawKey,
            sessionIsThisLink: historyLink.map { $0.pid == pid && $0.locationID == d.locationID } ?? false,
            remembered: rememberedSerials.serial(pid: pid, locationID: d.locationID),
            pidKey: pidKey, preferPID: preferPID)
        let newRaw = choice.key
        historyLink = (pid, d.locationID)
        // Same-session key upgrade: the serial probe failed on this session's first open (data
        // landed under the PID fallback) and has now resolved. That data demonstrably belongs
        // to this physical unit (same session, same connection), so it moves to the serial key;
        // without this, everything recorded so far would be orphaned forever. Cross-session PID
        // orphans are deliberately NOT migrated: with two same-model units, they could belong
        // to the other mouse. Compared on the keys DeviceIdentity chose, before links.
        let oldRaw = rawKey
        let isSameUnitKeyUpgrade = SnapshotDeviceTransition.resolve(
            currentKey: oldRaw, newKey: newRaw, serial: serial, pidKey: pidKey) == .upgradedFromPID
        // Whether the product id key's links and answers move to the serial, and whether its
        // data may (`MouseLinkData.keyUpgrade`).
        let upgrade = linksBefore.keyUpgrade(from: oldRaw, to: newRaw, isUpgrade: isSameUnitKeyUpgrade,
                                             settled: sightingSettled)
        if upgrade.rekeys, let oldRaw { mouseLinks.update { $0.rekey(oldRaw, to: newRaw) } }
        if upgrade.dropsOld, let oldRaw { mouseLinks.update { $0.unlinkKey(oldRaw) } }
        let movesData = upgrade.movesData
        rawKey = newRaw
        // The key the settings are read under: the linked mouse's primary, or the key itself.
        let key = mouseLinks.load().resolve(newRaw)
        var migrateLive: ((String) -> Void)?
        if movesData, let oldRaw {
            // Only when its data is the live set, moved once the outgoing history is saved. A set
            // kept aside under a product id key stays there: it may be from another session,
            // and another unit's.
            if historyKey == oldRaw {
                migrateLive = { old in Self.migratePerDeviceData(from: old, to: newRaw) }
            }
        }
        // A reconnect on the same link whose serial read failed keeps the key it had, and with
        // it what was known about that key.
        let settled = Self.settles(choice.source, serialAbsent: serialGivenUp(for: d))
            || (choice.source == .sessionThisLink && newRaw == oldRaw && sightingSettled)
        noteSighting(d, key: newRaw, settled: settled)
        if key != historyKey {
            adoptKey(key, serial: serial, migrate: migrateLive, upgradeTo: migrateLive == nil ? nil : newRaw,
                     // A dropped key may be another unit's: not the same mouse.
                     sameMouse: isSameUnitKeyUpgrade && !upgrade.dropsOld)
        }

        // A dock's lighting is the mouse's on it, so ask that mouse on every open. A mouse
        // that isn't heard leaves the row's values until a later read hears it.
        probeDockedLighting(d, keepingWhatWasKnown: false)
        let name = d.productName
        let battery = RazerDevices.hasBattery(pid: pid)
        let bluetooth = d.isBluetooth
        ioHasBattery = battery
        ioCanCharge = RazerDevices.canCharge(pid: pid)
        publish {
            self.update(\.deviceIsBluetooth, bluetooth)
            self.update(\.deviceID, pid)
            self.update(\.deviceName, name)
            self.update(\.deviceSupported, RazerDevices.fullySupported(pid: pid))
            self.update(\.deviceHasBattery, battery)
            self.update(\.deviceHasLighting, RazerDevices.hasLighting(pid: pid))
            self.update(\.deviceMaxDPI, RazerDevices.maxDPI(pid: pid))
            // Nothing reads stages on this mouse, so the last mouse's would stay on the chips
            // and go into its profiles.
            if RazerDevices.usesOneByteDPI(pid: pid) {
                self.update(\.dpiStages, [])
                self.update(\.dpiStagesReadOnly, false)
                self.update(\.activeDpiStage, nil)
            }
            // Last: the effect check reads what this mouse offers, published above.
            self.publishKey(key)
        }
        if GestureDebugLog.enabled, let bluetooth = d as? BluetoothDevice { scheduleTraceProbes(bluetooth) }
        return d
    }

    /// io-queue only. Reads the settings and history of `key` from now on: the key a new open
    /// resolved to, or the one a link or unlink made it resolve to (`mouseLinksChanged`).
    /// `migrate` moves the outgoing key's data once its history is saved, for a key upgrade
    /// whose data was the live set, and `upgradeTo` is where it goes. `sameMouse` keeps the
    /// low battery alert's state: the physical mouse didn't change. `relinked` keeps the last
    /// battery reading for the same reason.
    private func adoptKey(_ key: String, serial: String?, migrate: ((String) -> Void)?, upgradeTo: String?,
                          sameMouse: Bool, relinked: Bool = false) {
        if let upgradeTo, let oldKey = historyKey, let saved = lastBatterySnapshotStore.load(oldKey),
           saved.deviceKey != upgradeTo {
            if saved.deviceKey == oldKey {
                let rekeyed = LastBatterySnapshot(
                    deviceKey: upgradeTo, productID: saved.productID, deviceName: saved.deviceName,
                    percent: saved.percent, observedAt: saved.observedAt,
                    estimatedHoursRemaining: saved.estimatedHoursRemaining,
                    wasCharging: saved.wasCharging
                )
                lastBatterySnapshotStore.save(rekeyed, force: true)
                lastBatterySnapshotStore.remove(saved.deviceKey)
                latestBatterySnapshotForIO = rekeyed
            }
        }
        // A missing serial is a failed identity probe, not evidence of a new mouse, and a
        // link the user just made is the same mouse. Preserve the current offline snapshot
        // and all other devices' snapshots.
        // After a link the reading just taken is this very mouse's, and newer than anything
        // stored under the primary, which may be from its other connection last week.
        let savedSnapshotForKey = relinked
            ? (latestBatterySnapshotForIO ?? lastBatterySnapshotStore.load(key))
            : serial == nil
            ? (lastBatterySnapshotStore.load(key) ?? latestBatterySnapshotForIO)
            : lastBatterySnapshotStore.load(key)
        latestBatterySnapshotForIO = savedSnapshotForKey
        let restoredEstimate: String? = {
            guard let savedSnapshotForKey else { return nil }
            return savedSnapshotForKey.wasCharging ? "Charging" : savedSnapshotForKey.estimateText
        }()
        history = Self.handOverHistory(
            history, outgoingKey: historyKey,
            migrate: migrate,
            makeIncoming: { BatteryHistory(deviceKey: key) })
        historyKey = key
        cycleHistory = ChargeCycleHistory(deviceKey: key)
        wireHistory()
        // A charging debounce pending for the previous mouse must not auto-confirm the new
        // one's first read — that's exactly the unverified-first-read case the debounce
        // exists to guard.
        pollState.deviceChanged()
        // The curve model is model-scoped and survives this per-unit swap when both
        // units are the same model — but its open dwell belongs to the previous mouse,
        // and the new one's current percent was never watched arriving.
        curveModel?.observationInterrupted()
        // Republish everything derived from history immediately so the usage graph doesn't
        // keep showing the previous mouse's curve until the next poll tick.
        let snap = historySnapshot()
        let cycles = cycleHistory.cycles
        let avg = cycleHistory.averageCycleDuration.map { $0 / 3600 }
        let loadedProfiles = ProfileStore.profiles(forDevice: key)
        let loadedActiveID = ProfileStore.activeProfileID(forDevice: key)
        publish {
            if self.lastBatterySnapshot?.deviceKey != key {
                self.update(\.lastBatterySnapshot, savedSnapshotForKey)
                self.update(\.batteryPercent, savedSnapshotForKey?.percent)
                self.update(\.timeEstimate, restoredEstimate)
            }
            self.batterySamples = snap.samples
            self.previousCycleSamples = snap.previous
            self.dischargeRatePerHour = snap.rate
            self.cycleStartedAt = snap.cycleStart
            self.cycleStartedPercent = snap.cycleStartPct
            self.pastCycles = cycles
            self.averageCycleHours = avg
            self.profiles = loadedProfiles
            self.activeProfileID = loadedActiveID
            self.profilesLoadedForKey = key
            // A genuinely different physical mouse — re-arm so it gets its own alert
            // instead of inheriting the previous one's "already notified" state. Skipped
            // for the same-unit PID→serial rename above and for a link the user made,
            // which would otherwise let one mouse alert twice in a single discharge. Done here on the main queue (not
            // from the io-queue caller) because that's where `notify()` runs — the two
            // must not race on the policy.
            if !sameMouse {
                self.lowBatteryNotifier.deviceChanged()
                // Another mouse's levels say nothing about this one's lights.
                self.update(\.lightLevels, [:])
            }
        }
    }

    /// io-queue only. Whether a key from `source` is the mouse's own, and so worth remembering
    /// as seen and asking about: a serial read now or before on this link, or the product id
    /// when the mouse has no serial to give. Not a key carried over while a read failed.
    static func settles(_ source: DeviceIdentity.Source, serialAbsent: Bool) -> Bool {
        switch source {
        case .probed, .remembered: return true
        case .pid: return serialAbsent
        case .sessionThisLink, .sessionOtherLink: return false
        }
    }

    /// io-queue only. Notes the key the open link chose (before links), on this Mac only:
    /// as seen on its connection when it is the mouse's own key, and published for the
    /// "same mouse?" question (`MouseLinkPrompter`).
    private func noteSighting(_ d: any RazerTransport, key: String, settled: Bool) {
        let pid = d.productID
        // A dock answers for whichever mouse sits on it, under its own model and id, so it
        // can't say which mouse that is. Left out: neither recorded nor asked about.
        let dock = RazerDevices.lightingFollowsDockedMouse.contains(pid)
        let connection = dock ? nil : RazerDevices.connection(pid: pid).map(MouseLinkConnection.init)
        let model = dock ? nil : RazerDevices.model(pid: pid)
        if settled, let connection, let model {
            mouseLinks.update { $0.recordSeen(key, model: model, connection: connection, productID: pid, at: Date()) }
        }
        sightingSettled = settled
        let sighting = MouseSighting(key: key, productID: pid, connection: connection, model: model, settled: settled)
        publish { self.update(\.linkSighting, sighting) }
    }

    /// io-queue only. A link whose serial read was retried and found none: its product id key
    /// is the mouse's own after all.
    private func settleSightingIfSerialAbsent(_ d: any RazerTransport) {
        guard !sightingSettled, serialGivenUp(for: d), let rawKey,
              rawKey == String(format: "%04x", d.productID) else { return }
        noteSighting(d, key: rawKey, settled: true)
    }

    /// Main thread. The user linked or unlinked mice (`MouseLinkStore`). The open mouse reads its
    /// settings under the key it resolves to now, without a reopen.
    /// Also while the handle is closed but the mouse still shows (asleep behind its dongle):
    /// edits made meanwhile must land on the key it will have when it answers.
    func mouseLinksChanged() {
        guard deviceKey != nil else { return }
        io.async { [weak self] in
            guard let self, let raw = self.rawKey else { return }
            let key = self.mouseLinks.load().resolve(raw)
            guard key != self.historyKey else { return }
            self.adoptKey(key, serial: nil, migrate: nil, upgradeTo: nil, sameMouse: true, relinked: true)
            self.publish {
                // Gone in the meantime: the next open publishes the key.
                guard self.deviceKey != nil else { return }
                self.publishKey(key)
            }
        }
    }

    /// Main thread. Publishes the key the settings are read under, with what was last set on
    /// it that the mouse can't be asked for. After the connected mouse's id and link are
    /// published: the effect check reads what it offers.
    private func publishKey(_ key: String) {
        update(\.deviceKey, key)
        // What this mouse was last set to, if anything: only shown here (see
        // `MouseLightingStore`). With nothing saved it keeps what was showing.
        if let saved = lightingStore.load(forDevice: key) {
            update(\.lightingColor, saved.color)
            if let effect = saved.effect { update(\.effect, effect) }
        }
        // An effect left from another mouse that this one doesn't have (a static-only mouse
        // after one on Wave), or saved on a linked mouse's other connection that offers more,
        // starts as the static colour, so the picker, the wave slider, a saved profile and the
        // next colour pick all agree with what it shows.
        update(\.effect, supported(effect))
    }

    // MARK: - Gesture trace (diagnostic only)

    /// io only. The Bluetooth connection the gesture trace has probed, so each is probed once.
    private weak var traceProbedDevice: BluetoothDevice?
    /// Long enough for the reads a new connection starts with (battery, settings, the DPI
    /// button's entry, the device mode) to be on `io` before the probes.
    static let traceProbeDelay: TimeInterval = 3

    /// io only, with the trace on. Queues the read-only probes (`BLEProtocol.traceProbeKeys`)
    /// for a connection just opened. They only read: the device mode is MacRazer's own to
    /// write (`syncDpiDriverMode`), and its changes are logged there.
    private func scheduleTraceProbes(_ bluetooth: BluetoothDevice) {
        guard traceProbedDevice !== bluetooth else { return }
        traceProbedDevice = bluetooth
        io.asyncAfter(deadline: .now() + Self.traceProbeDelay) { [weak self] in
            GestureDebugLog.log(String(format: "BLEREAD probing %@ (product %04x)", bluetooth.productName, bluetooth.productID))
            self?.runTraceProbes(BLEProtocol.traceProbeKeys[...], on: bluetooth)
        }
    }

    /// io only. One read, then the rest queued behind whatever is waiting on `io` by then, so a
    /// tap never waits for the whole run. Stops when the connection is no longer the one being
    /// probed, or a device test holds the mouse.
    private func runTraceProbes(_ keys: ArraySlice<BLEProtocol.Key>, on bluetooth: BluetoothDevice) {
        guard let key = keys.first else { return }
        guard (device as? BluetoothDevice) === bluetooth, !deviceTestActiveForIO else {
            GestureDebugLog.log("BLEREAD stopped: the connection changed, or a device test holds the mouse")
            return
        }
        GestureDebugLog.log("BLEREAD \(GestureDebugLog.hex(key.bytes)) -> \(bluetooth.traceRead(key))")
        io.async { [weak self] in self?.runTraceProbes(keys.dropFirst(), on: bluetooth) }
    }

    /// Moves every per-device store from one key to another — files and UserDefaults —
    /// filling holes only (existing destination data is never overwritten). The key
    /// patterns mirror their owners (BatteryHistory, ChargeCycleHistory, ProfileStore,
    /// ButtonRemapper, PopoverView's custom DPI).
    static func migratePerDeviceData(from old: String, to new: String) {
        let fm = FileManager.default
        let dir = StoreDirectory.default
        for prefix in ["battery-history-", "charge-cycles-"] {
            let src = dir.appendingPathComponent("\(prefix)\(old).json")
            let dst = dir.appendingPathComponent("\(prefix)\(new).json")
            if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                try? fm.moveItem(at: src, to: dst)
            }
        }
        let defaults = UserDefaults.standard
        for prefix in ["learnedDischargeRate-", "buttonMappings-", "customDPI-", "dpiCycleSoftwareAction-",
                       MouseLightingStore.prefix, DimmedLightsStore.prefix] {
            let srcKey = "\(prefix)\(old)", dstKey = "\(prefix)\(new)"
            if let value = defaults.object(forKey: srcKey), defaults.object(forKey: dstKey) == nil {
                defaults.set(value, forKey: dstKey)
                defaults.removeObject(forKey: srcKey)
            }
        }
        // Profiles get MERGED, not hole-filled: a returning user's serial key usually
        // already has profiles, and one saved minutes ago (under the PID fallback, before
        // the serial resolved) disappearing on reconnect reads as data loss. IDs are
        // unique, so appending the missing ones is safe. The active id travels only with
        // its profile — migrating it alone would persist a dangling id that no chip shows
        // and the drift check can never clear.
        let sourceProfiles = ProfileStore.profiles(forDevice: old)
        if !sourceProfiles.isEmpty {
            var destination = ProfileStore.profiles(forDevice: new)
            let existing = Set(destination.map(\.id))
            destination.append(contentsOf: sourceProfiles.filter { !existing.contains($0.id) })
            ProfileStore.save(destination, forDevice: new)
            if ProfileStore.activeProfileID(forDevice: new) == nil,
               let active = ProfileStore.activeProfileID(forDevice: old),
               destination.contains(where: { $0.id == active }) {
                ProfileStore.setActiveProfileID(active, forDevice: new)
            }
        }
        ProfileStore.removeStorage(forDevice: old)
    }

    private func publish(_ block: @escaping @Sendable () -> Void) {
        DispatchQueue.main.async(execute: block)
    }

    /// Assign a published property only when the value actually changed. Every @Published
    /// set fires objectWillChange even for equal values, and the poll/settings timers
    /// re-publish the same state every few seconds — each no-op publish re-rendered every
    /// observing view, which among other things dismissed any open SwiftUI Menu (the remap
    /// shortcut picker collapsing after ~a second, mid-choice).
    private func update<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<MouseController, T>, _ value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    private func updateStatusText() {
        let text: String
        if !showPercentInMenuBar || !deviceHasBattery {
            text = "" // no-battery mouse or preference off → just the mouse icon
        } else if let p = batteryPercent, connected {
            // Single mouse glyph + percentage only — charging is shown inside the popover.
            text = " \(p)%"
        } else {
            text = " —"
        }
        update(\.statusText, text)
    }
}
