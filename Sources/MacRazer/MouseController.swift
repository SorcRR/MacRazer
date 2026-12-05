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
    @Published private(set) var brightness: Int = 100 // percent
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
    /// Each zone's lighting as read from the mouse, on mice whose zones are set one by one
    /// (`ZonedLighting`); empty on every other mouse. `effect`, `lightingColor` and
    /// `brightness` then show the selected zone (the logo when all are selected).
    @Published private(set) var zoneLighting: [LightingZone: ZoneLighting] = [:]
    /// The zone the lighting controls change; nil changes them all.
    @Published private(set) var selectedLightingZone: LightingZone?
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
    @Published private(set) var isUpdatingDpiStages = false
    @Published private(set) var sleepTimeout: Int?
    /// Smart-Reel (`RazerCommands.setScrollSmartReel`), on mice with `RazerDevices.hasWheelControls`; nil
    /// until read, and on every other mouse.
    @Published private(set) var smartReel: Bool?
    /// Smart-Reel sensitivity, `RazerCommands.wheelLevelRange` (higher drops into free
    /// spin more readily), on mice with `RazerDevices.hasSmartReelSensitivity`; nil until read,
    /// and on every other mouse.
    @Published private(set) var smartReelSensitivity: Int?
    /// Scroll acceleration on/off and its level (`RazerCommands.wheelLevelRange`, higher
    /// scrolls further on a fast free spin), on mice with `RazerDevices.hasScrollAcceleration`; nil
    /// until read, and on every other mouse.
    @Published private(set) var scrollAcceleration: Bool?
    @Published private(set) var scrollAccelerationLevel: Int?
    @Published private(set) var sleepTimeoutError: String?
    /// The battery percentage at which the mouse itself goes into its low-battery mode, on mice
    /// with `RazerDevices.supportsLowBatteryThreshold`; nil until read, and on every other mouse.
    @Published private(set) var lowBatteryThreshold: Int?
    @Published private(set) var isUpdatingSleepTimeout = false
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
    /// Product ID of the connected mouse (nil when none) — drives feature gating.
    @Published private(set) var deviceID: Int?
    /// Stable per-unit key (serial number if available, else PID) — drives per-device settings.
    @Published private(set) var deviceKey: String?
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
    // (`BLEProtocol`). A profile sets all of those, so applying one there would half-fail,
    // except on a mouse with onboard slots: its profile lives in the mouse, and switching to
    // its slot brings back what Bluetooth can't set.
    // The HyperPolling models take the newer polling command (`usesPollingRate2`).
    /// Not over Bluetooth, which has no polling command, nor on a link known to keep its rate
    /// whatever it's sent (`RazerDevices.ignoresPollingWrites`).
    var supportsPollRate: Bool {
        !deviceIsBluetooth && !(deviceID.map(RazerDevices.ignoresPollingWrites(pid:)) ?? false)
    }
    var supportsLightingEffects: Bool { (!deviceIsBluetooth || !lightingZones.isEmpty) && !lightHasFixedColor }
    /// The connected mouse's lighting zones (`ZonedLighting`); empty when it is lit as one.
    var lightingZones: [LightingZone] { ZonedLighting.zones(pid: deviceID) }
    /// The effects this mouse's firmware has (`RazerDeviceInfo.effects`, or `ZonedLighting.effects`
    /// on a mouse lit zone by zone): what the picker offers. The classic ones while no mouse is known.
    var availableEffects: [LightingEffect] {
        guard lightingZones.isEmpty else { return ZonedLighting.effects }
        return deviceID.map(RazerDevices.effects(pid:)) ?? LightingEffect.classic
    }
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
    var supportsFreeDPI: Bool { !deviceIsBluetooth }
    /// False over Bluetooth on a model whose DPI nobody has set there (`writesDPI`): the
    /// stage chips show the mouse's stages but don't switch them.
    var supportsDPIWrites: Bool { deviceID.map(RazerDevices.writesDPI(pid:)) ?? true }
    /// One stage's DPI can be changed from the popover: the Bluetooth stage table on models
    /// that have it, or the USB one on a model with verified DPI.
    var supportsDpiStageEditing: Bool {
        guard let pid = deviceID else { return false }
        // Over USB the table must have been read: without it the popover shows made-up chips.
        return deviceIsBluetooth ? RazerDevices.supportsStageEditing(pid: pid)
                                 : RazerDevices.supportsUSBStageEditing(pid: pid) && !dpiStages.isEmpty
    }
    /// Single and Stages DPI modes, the same on every link (`setDPITable`).
    var supportsDpiModes: Bool { deviceID.map(RazerDevices.supportsDpiModes(pid:)) ?? false }
    var supportsProfiles: Bool { !deviceIsBluetooth || activeOnboardSlot != nil }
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
                self.onboardConfirmed = nil
                self.onboardReadFrom = nil
                // Driver mode went with it, and a restore pending for it is dropped now, not
                // written to the connection that replaces it.
                self.dpiDriverModeConnectionLost()
            }
            self.bluetoothOpenFailedAt = nil
            self.performWakeRecoveryAttempt(generation: generation, retryIndex: 0)
        }
    }

    /// Called by the IOKit monitor when macOS removes or re-enumerates the supported BLE HID.
    /// Unlike a timer, these service transitions occur at the mouse's sleep/wake boundary.
    func beginBluetoothWakeRecovery(discardBluetoothSession: Bool = false) {
        beginWakeRecovery(discardBluetoothSession: discardBluetoothSession)
    }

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

    func start() {
        if let snapshot = lastBatterySnapshotStore.load() {
            lastBatterySnapshot = snapshot
            batteryPercent = snapshot.percent
            latestBatterySnapshotForIO = snapshot
        }
        wireHistory()
        lowBatteryNotifier.refreshAuthorization()
        refreshAll()
        scheduleNextPoll(after: BatteryPollStateMachine.Cadence.settling)
        // The history and curve files are written on a throttle, and a Mac that sleeps and
        // then loses power never reaches `applicationWillTerminate`. Save on the way down.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.saveHistorySoon()
        }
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

    private func userIsAway() -> Bool { away().forPoll }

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
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.screensAsleep = true }
        on(workspace, NSWorkspace.screensDidWakeNotification) { $0.screensAsleep = false }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionInactive = true }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionInactive = false }
        on(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        on(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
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
        guard !settingsReadQueued, !deviceTestActive else { return }
        settingsReadQueued = true
        io.async { [weak self] in
            guard let self else { return }
            self.readSettingsSync()
            self.publish { self.settingsReadQueued = false }
        }
    }

    private var settingsTimer: Timer?

    /// io-queue only. The DPI as the last full read found it (the active stage and the stage
    /// table on a mouse the table drives, else the DPI), for `checkLiveSync` to compare.
    private var dpiSignature: [Int]?
    /// Main thread. A check is queued; the timer doesn't queue another behind it.
    private var liveCheckQueued = false

    /// Main thread. The popover's 2-second check (`checkLiveSync`).
    private func checkLive() {
        guard !liveCheckQueued, !settingsReadQueued, !deviceTestActive else { return }
        liveCheckQueued = true
        io.async { [weak self] in
            guard let self else { return }
            self.checkLiveSync()
            self.publish { self.liveCheckQueued = false }
        }
    }

    /// io-queue only. Reads the two things a button on the mouse changes: the active slot
    /// (`checkActiveSlotSync`, which re-reads everything when it moved) and the DPI. Only
    /// when the DPI differs from the last full read does that read run again; otherwise
    /// this is two commands, where a full read is a dozen.
    private func checkLiveSync() {
        guard let dev = device, !userWorkPending else { return }
        let slot = (dev as? OnboardSlotTransport)?.slot
        checkActiveSlotSync()
        guard (dev as? OnboardSlotTransport)?.slot == slot, !userWorkPending else { return }
        let tableDriven = dev.isBluetooth || RazerDevices.supportsDpiModes(pid: dev.productID)
        let now: [Int]?
        if tableDriven {
            now = (try? dev.sendWithRetry(RazerCommands.getDPIStages())).map { r in
                let stages = RazerCommands.parseDPIStages(r)
                let active = RazerCommands.parseActiveDPIStage(r, countFromOne: RazerDevices.dpiStagesCountFromOne(pid: dev.productID))
                return [stages.indices.contains(active) ? active : -1] + stages
            }
        } else {
            now = (try? dev.sendWithRetry(RazerCommands.getDPI())).map { [Int(RazerCommands.parseDPI($0).x)] }
        }
        guard let now, now != dpiSignature else { return }
        readSettingsSync()
    }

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
        // Only what a button on the mouse changes is checked this often (`checkLiveSync`);
        // everything else is read when the popover opens, and again after a change.
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            // A popover left open on an empty desk would keep the display awake too (#142).
            guard let self, !self.userIsAway() else { return }
            self.checkLive()
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        settingsTimer = t
    }

    /// Immediate check triggered by an IOKit plug/unplug event. On a removal we pass
    /// `immediateOffline` so the disconnect shows at once (bypassing the timeout debounce,
    /// since a USB termination is definitive). Also realigns the poll cadence.
    func forceCheck(immediateOffline: Bool) {
        io.async { [weak self] in
            guard let self else { return }
            // A plug event is the only way a different unit can turn up on an interface we
            // already know, so the cached serial is no longer evidence of which mouse it is.
            self.knownSerial = nil
            self.serialAbsent = nil
            self.serialRefusals = nil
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
                    _ = try dev.sendWithRetry(RazerCommands.getDPI())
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
            checkActiveSlotSync()
            syncOnboardButtonsSync()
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
            case .reading, .aliveNoBattery: syncDpiDriverMode(.mouseAnswered)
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
                // Same for the sleep timeout: the controls wait for a fresh read.
                self.update(\.sleepTimeout, nil)
                self.update(\.lowBatteryThreshold, nil)
                if gone {
                    self.update(\.deviceName, nil)
                    self.update(\.deviceID, nil)
                    self.update(\.deviceKey, nil)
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
        checkActiveSlotSync()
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
        let stagesReport = read(RazerCommands.getDPIStages()) { $0 }
        let stages = stagesReport.map { RazerCommands.parseDPIStages($0) } ?? []
        // Over Bluetooth the current DPI *is* the active stage: both reads are the same
        // stage-table request (`BLEProtocol`), so take it from the one already made.
        // A mouse with DPI modes (`supportsDpiModes`) is driven by its stage table on every
        // link, so its active stage counts over USB too. Its DPI is still read on its own
        // there: a direct DPI write (earlier builds, other apps) leaves the table alone.
        let tableDriven = dev.isBluetooth || RazerDevices.supportsDpiModes(pid: dev.productID)
        let activeDpiStage: Int? = tableDriven
            ? stagesReport.flatMap { r in
                let active = RazerCommands.parseActiveDPIStage(r, countFromOne: RazerDevices.dpiStagesCountFromOne(pid: dev.productID))
                return stages.indices.contains(active) ? active : nil
            }
            // Over USB the active byte is one of the table's own stage numbers. Only read on
            // models whose stages can be edited, where a chip click also sets it.
            : RazerDevices.supportsUSBStageEditing(pid: dev.productID)
                ? stagesReport.flatMap { RazerCommands.parseDPIStageTable($0)?.activeIndex }
                : nil
        let d: Int? = dev.isBluetooth
            ? activeDpiStage.map { stages[$0] }
            : read(RazerCommands.getDPI()) { Int(RazerCommands.parseDPI($0).x) }
        // What the 2-second check compares against (`checkLiveSync`); only a complete read.
        let signature = tableDriven ? (stagesReport == nil ? nil : [activeDpiStage ?? -1] + stages) : d.map { [$0] }
        if !linkDead { dpiSignature = signature }
        let pollRead = RazerCommands.pollingRateRead(command: RazerDevices.pollingCommand(pid: dev.productID))
        let p = read(pollRead.report, pollRead.parse)
        // Asked on the read LED (`RazerDevices.brightnessReadLed`), which a split-read model
        // keeps apart from the group it writes. `brightnessLedRead` names that group.
        let brightnessLedRead = RazerDevices.brightnessLed(pid: dev.productID)
        var bRead = RazerDevices.hasBrightness(pid: dev.productID)
            ? read(RazerCommands.getBrightness(led: RazerDevices.brightnessReadLed(pid: dev.productID))) { RazerCommands.brightnessPercent(fromRaw: $0.arguments[2]) }
            : nil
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
        let b = bRead
        let sleep: Int? = {
            if !dev.isBluetooth, RazerDevices.supportsSleepTimeout(pid: dev.productID) {
                return read(RazerCommands.getIdleTime(), RazerCommands.parseIdleTime) ?? nil
            }
            guard RazerDevices.supportsSleepTimeout(pid: dev.productID),
                  let bluetooth = dev.bluetoothDevice,
                  !linkDead, !self.userWorkPending else { return nil }
            do { return try bluetooth.readSleepTimeout() }
            catch HIDDevice.HIDError.timeout { linkDead = true; return nil }
            catch { return nil }
        }()
        let hasWheelControls = RazerDevices.hasWheelControls(pid: dev.productID) && !dev.isBluetooth
        let smartReel = hasWheelControls ? read(RazerCommands.getScrollSmartReel()) { $0.arguments[1] != 0 } : nil
        let hasReelSensitivity = RazerDevices.hasSmartReelSensitivity(pid: dev.productID) && !dev.isBluetooth
        let reelSensitivity = hasReelSensitivity
            ? read(RazerCommands.getSmartReelSensitivity(), RazerCommands.parseWheelLevel) ?? nil : nil
        let hasAcceleration = RazerDevices.hasScrollAcceleration(pid: dev.productID) && !dev.isBluetooth
        let acceleration = hasAcceleration ? read(RazerCommands.getScrollAcceleration()) { $0.arguments[1] != 0 } : nil
        let accelerationLevel = hasAcceleration
            ? read(RazerCommands.getScrollAccelerationLevel(), RazerCommands.parseWheelLevel) ?? nil : nil
        let hasLowBattery = RazerDevices.supportsLowBatteryThreshold(pid: dev.productID)
        let lowBattery = hasLowBattery ? read(RazerCommands.getLowBatteryThreshold(), RazerCommands.parseLowBatteryThreshold) : nil
        // Zone lighting changes only through the app or a profile switch, so it is read once
        // per mouse and slot rather than on every refresh.
        let zonesKey = "\(dev.productID)-\(dev.locationID)-\((dev as? OnboardSlotTransport)?.slot ?? 0)"
        var zonesRead: [LightingZone: ZoneLighting]?
        if zonesReadFor != zonesKey, !ZonedLighting.zones(pid: dev.productID).isEmpty {
            var read: [LightingZone: ZoneLighting] = [:]
            for zone in ZonedLighting.zones(pid: dev.productID) {
                guard let lit = readZoneSync(zone, on: dev) else { break }
                read[zone] = lit
            }
            if read.count == ZonedLighting.zones(pid: dev.productID).count {
                zonesRead = read
                zonesReadFor = zonesKey
            }
        }
        let zones = zonesRead
        let zoned = !ZonedLighting.zones(pid: dev.productID).isEmpty
        publish {
            if let zones { self.showZoneLighting(zones) } else if !zoned { self.update(\.zoneLighting, [:]) }
            if let lowBattery { self.update(\.lowBatteryThreshold, lowBattery) } else if !hasLowBattery { self.update(\.lowBatteryThreshold, nil) }
            // A skipped read keeps the last value, so the switch doesn't blink out of the window.
            if let smartReel { self.update(\.smartReel, smartReel) } else if !hasWheelControls { self.update(\.smartReel, nil) }
            if let reelSensitivity {
                self.update(\.smartReelSensitivity, reelSensitivity)
            } else if !hasReelSensitivity {
                self.update(\.smartReelSensitivity, nil)
            }
            if let acceleration {
                self.update(\.scrollAcceleration, acceleration)
            } else if !hasAcceleration {
                self.update(\.scrollAcceleration, nil)
            }
            if let accelerationLevel {
                self.update(\.scrollAccelerationLevel, accelerationLevel)
            } else if !hasAcceleration {
                self.update(\.scrollAccelerationLevel, nil)
            }
            if let d { self.update(\.dpi, d) }
            if let p {
                self.update(\.pollRate, p)
                if p == 250 { self.update(\.offersQuarterPollRate, true) }
            }
            if let b, self.zoneLighting.isEmpty { self.update(\.brightness, b) }
            if !stages.isEmpty { self.update(\.dpiStages, stages) }
            self.update(\.activeDpiStage, activeDpiStage)
            if let sleep { self.update(\.sleepTimeout, sleep) }
            // The mouse's own controls change config behind the app's back (the DPI-cycle
            // button; onboard memory surviving an app restart). If what we just read
            // contradicts the active profile, its checkmark is a lie — clear it. Comparing
            // against the PROFILE's stored values (not the previous published ones) keeps
            // the launch-time restore honest without clearing it on the first read.
            if let id = self.activeProfileID,
               let active = self.profiles.first(where: { $0.id == id }) {
                let dpiDrifted = d.map { $0 != active.dpi } ?? false
                let pollDrifted = p.map { $0 != active.pollRate } ?? false
                let brightnessDrifted = self.deviceHasLighting && (b.map { $0 != active.brightness } ?? false)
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
    private(set) var deviceTestActive = false
    /// `deviceTestActive` as `io` sees it, set in queue order with the test's own steps.
    private var deviceTestActiveForIO = false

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
                if let self, let bluetooth = self.device?.unwrapped as? BluetoothDevice {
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
        if let slotted = open as? OnboardSlotTransport, let hid = slotted.base as? HIDDevice { return hid }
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

    // MARK: - Onboard buttons (remaps saved in the mouse)

    /// Whether the connected mouse keeps its remaps itself (`OnboardButtons`).
    var supportsOnboardButtons: Bool { deviceID.map { OnboardButtons.layout(pid: $0) != nil } ?? false }
    /// Set when the last attempt to write the remaps into the mouse didn't fully succeed.
    @Published private(set) var onboardWriteError: String?

    /// Which entries MacRazer wrote into which mouse. Tests hand in their own defaults.
    var onboardOwnership = OnboardOwnership(defaults: .standard)

    /// io-queue only. The remap table to keep in the mouse, and the device key it belongs to
    /// (`ButtonRemapper.activeDeviceKey`); nil until the remapper has handed it over, so a poll
    /// that runs first can't write anything.
    private var onboardMappings: (deviceKey: String, mappings: [Int: RemapAction])?
    /// io-queue only. The plan last confirmed in the mouse, and which mouse.
    private var onboardConfirmed: (serial: String, locationID: Int, plan: [OnboardButtons.Entry], shifted: [OnboardButtons.Entry])?
    /// io-queue only. The mouse and slot whose remaps were last read from the mouse
    /// (`OnboardButtons.adopt`); cleared when the link is reopened, so each connection reads
    /// them again.
    private var onboardReadFrom: (serial: String, locationID: Int)?

    /// Main thread. Given the remaps read from the mouse when they differ from the remap
    /// table handed over, with the device key they belong to. Set by `AppDelegate`.
    var onOnboardMappingsRead: ((_ deviceKey: String, _ mappings: [Int: RemapAction]) -> Void)?

    /// Main thread. Hands the remap table over; it is written into the mouse straight away,
    /// and again whenever a mouse whose table is known connects.
    func setOnboardMappings(_ mappings: [Int: RemapAction], deviceKey: String?) {
        let epoch = handedSlotEpoch
        userCommand { [weak self] in
            guard let self else { return }
            // Made before the latest slot change: the previous slot's table. The new slot's
            // own is read from the mouse and handed over (`onOnboardMappingsRead`).
            guard Self.handedTableIsCurrent(handedEpoch: epoch, slotEpoch: self.slotEpoch) else { return }
            self.onboardMappings = deviceKey.map { ($0, mappings) }
            guard self.device != nil else { return }
            self.syncOnboardButtonsSync()
        }
    }

    /// Whether a remap table the remapper hands over belongs to the slot the link is on now.
    static func handedTableIsCurrent(handedEpoch: Int, slotEpoch: Int) -> Bool {
        handedEpoch == slotEpoch
    }

    /// io-queue only. Brings the open mouse's function table in line with the remap table
    /// (`OnboardButtons.sync`), and its HyperShift layer with the HyperShift mappings
    /// (`OnboardButtons.syncShifted`). A remap the mouse
    /// can do is written; a control left unmapped, or one only MacRazer can handle, gets its
    /// factory function back, but only where MacRazer wrote what it holds now
    /// (`OnboardButtons.step`), so a function set some other way is left alone. Needs the
    /// mouse's serial number, which is what MacRazer's record of its writes is kept by; and
    /// the remap table must be this mouse's, so another mouse's remaps are never written.
    private func syncOnboardButtonsSync() {
        guard let dev = device, let table = dev as? ButtonFunctionTable,
              OnboardButtons.layout(pid: dev.productID) != nil,
              let known = knownSerial, known.locationID == dev.locationID, known.pid == dev.productID,
              var handed = onboardMappings, handed.deviceKey == known.serial else { return }
        let slot = (dev as? OnboardSlotTransport)?.slot ?? OnboardSlots.first
        let serial = OnboardSlots.ownershipKey(serial: known.serial, slot: slot)
        // The table as read just now, when it was; the writes below then needn't read it again.
        var fresh: (standard: [UInt8: [UInt8]], shifted: [UInt8: [UInt8]?])?
        if onboardReadFrom.map({ $0.serial != serial || $0.locationID != dev.locationID }) ?? true {
            // First sync on this link or slot: the mouse's remaps win over the table handed
            // over, which on another computer, or after a change made on one, is not what the
            // mouse holds. Nothing is written until the whole table has been read.
            guard let read = readOnboardTablesSync(table, pid: dev.productID) else { return }
            fresh = read
            onboardReadFrom = (serial, dev.locationID)
            // An entry MacRazer never wrote keeps its remap over the factory function: the
            // remaps made before it knew the mouse's table were done in software.
            let owned = onboardOwnership.owned(serial: serial)
            let ownedShifted = onboardOwnership.owned(serial: OnboardOwnership.shiftedKey(serial: serial))
            let adopted = OnboardButtons.adopt(pid: dev.productID, mappings: handed.mappings,
                                               standard: read.standard, shifted: read.shifted,
                                               neverWritten: { id, shifted in ((shifted ? ownedShifted : owned)[id] ?? []).isEmpty })
            if adopted != handed.mappings || onboardPublishNextRead {
                handed = (handed.deviceKey, adopted)
                onboardMappings = handed
                let key = handed.deviceKey
                let epoch = slotEpoch
                publish {
                    self.handedSlotEpoch = epoch
                    self.onOnboardMappingsRead?(key, adopted)
                }
            }
            onboardPublishNextRead = false
        }
        let plan = OnboardButtons.plan(pid: dev.productID, mappings: handed.mappings)
        let shifted = OnboardButtons.shiftedPlan(pid: dev.productID, mappings: handed.mappings)
        if let done = onboardConfirmed, done.serial == serial, done.locationID == dev.locationID,
           done.plan == plan, done.shifted == shifted { return }
        let (owned, failedStandard) = OnboardButtons.sync(table, plan: plan, owned: onboardOwnership.owned(serial: serial),
                                                          current: fresh?.standard)
        onboardOwnership.set(owned, serial: serial)
        var failed = failedStandard
        // The HyperShift layer, kept track of under its own record.
        let shiftedKey = OnboardOwnership.shiftedKey(serial: serial)
        let (shiftedOwned, failedShifted) = OnboardButtons.syncShifted(table, plan: shifted,
                                                                         owned: onboardOwnership.owned(serial: shiftedKey),
                                                                         current: fresh?.shifted)
        onboardOwnership.set(shiftedOwned, serial: shiftedKey)
        failed += failedShifted
        onboardConfirmed = failed == 0 ? (serial, dev.locationID, plan, shifted) : nil
        let message: String? = failed == 0 ? nil : "Couldn't save \(failed) button\(failed == 1 ? "" : "s") in the mouse. MacRazer tries again on its next check."
        publish { self.update(\.onboardWriteError, message) }
    }

    /// io-queue only. Every remappable entry of the mouse's table, both layers (nil for an
    /// unset HyperShift entry), or nil when any read fails.
    private func readOnboardTablesSync(_ table: ButtonFunctionTable, pid: Int)
        -> (standard: [UInt8: [UInt8]], shifted: [UInt8: [UInt8]?])? {
        guard let controls = OnboardButtons.layout(pid: pid) else { return nil }
        var standard: [UInt8: [UInt8]] = [:]
        var shifted: [UInt8: [UInt8]?] = [:]
        for control in controls {
            let id = control.tableID
            guard let block = try? table.readButtonBlock(id) else { return nil }
            standard[id] = block
            // Not `try?`: it would flatten an unset entry (nil) into a failed read.
            do { shifted[id] = .some(try table.readShiftedBlock(id)) } catch { return nil }
        }
        return (standard, shifted)
    }

    // MARK: - Lighting zones

    /// io-queue only. The mouse and slot whose zone lighting was last read.
    private var zonesReadFor: String?
    /// io-queue only. The colour each zone last had, for an effect that reports none.
    private var zoneColors: [LightingZone: RGB] = [:]

    /// io-queue only. One zone's effect, colour and brightness. A colourless effect keeps
    /// the colour last known for the zone.
    private func readZoneSync(_ zone: LightingZone, on dev: any RazerTransport) -> ZoneLighting? {
        guard let effect = (try? dev.sendWithRetry(ZonedLighting.getEffect(zone: zone))).flatMap(ZonedLighting.parseEffect),
              let raw = try? dev.sendWithRetry(RazerCommands.getBrightness(led: zone.rawValue)).arguments[2] else { return nil }
        let color = effect.color ?? zoneColors[zone] ?? RGB(r: 0x44, g: 0xD6, b: 0x2C)
        zoneColors[zone] = color
        return ZoneLighting(effect: effect.effect, color: color,
                            brightness: RazerCommands.brightnessPercent(fromRaw: raw))
    }

    /// Main thread. Publishes the zones' lighting, and the selected zone's in the controls.
    private func showZoneLighting(_ zones: [LightingZone: ZoneLighting]) {
        update(\.zoneLighting, zones)
        guard let shown = zones[selectedLightingZone ?? .logo] else { return }
        update(\.effect, shown.lightingEffect)
        update(\.lightingColor, shown.color)
        update(\.brightness, shown.brightness)
    }

    /// Main thread. Points the lighting controls at one zone, or all of them.
    func selectLightingZone(_ zone: LightingZone?) {
        selectedLightingZone = zone
        showZoneLighting(zoneLighting)
    }

    /// The zones a lighting change goes to.
    private var targetZones: [LightingZone] { selectedLightingZone.map { [$0] } ?? lightingZones }

    /// Whether every zone shows the same lighting.
    var zonesMatch: Bool { Set(zoneLighting.values.map { [$0.effect, "\($0.color)", "\($0.brightness)"] }).count <= 1 }

    /// Main thread. Writes `change` into each target zone and publishes what landed.
    private func setZones(_ change: @escaping (ZoneLighting) -> ZoneLighting) {
        let zones = targetZones
        let fallback = ZoneLighting(effect: effect, color: lightingColor, brightness: brightness)
        let wanted = Dictionary(uniqueKeysWithValues: zones.map { ($0, change(zoneLighting[$0] ?? fallback)) })
        let before = zoneLighting
        userCommand { [weak self] in
            guard let self else { return }
            guard let dev = try? self.ensureDevice() else {
                self.publish { self.lastWriteFailure = Date() }
                return
            }
            var landed: [LightingZone: ZoneLighting] = [:]
            for (zone, lit) in wanted {
                let old = before[zone]
                var ok = true
                if old?.effect != lit.effect || old?.color != lit.color {
                    ok = (try? dev.sendWithRetry(ZonedLighting.setEffect(lit.lightingEffect, color: lit.color, zone: zone))) != nil
                }
                if ok, old?.brightness != lit.brightness {
                    ok = (try? dev.sendWithRetry(RazerCommands.setBrightness(
                        RazerCommands.brightnessRaw(fromPercent: lit.brightness), led: zone.rawValue))) != nil
                }
                if ok { landed[zone] = lit; self.zoneColors[zone] = lit.color }
            }
            let done = landed
            self.publish {
                var all = self.zoneLighting
                for (zone, lit) in done { all[zone] = lit }
                self.showZoneLighting(all)
                if done.count < wanted.count { self.lastWriteFailure = Date() }
                if !done.isEmpty {
                    self.clearActiveProfileIfNeeded()
                    self.lightingChanges &+= 1 // so "Also light the keyboard" follows the zones
                }
            }
        }
    }

    // MARK: - Onboard profile slots

    /// The mouse's active onboard slot (`OnboardSlots`); nil on mice without them, and until
    /// read. Profiles are kept in the mouse only while this is set.
    @Published private(set) var activeOnboardSlot: Int?
    var supportsOnboardSlots: Bool { activeOnboardSlot != nil }
    /// On a mouse with onboard slots, the slots are its profiles: one is always active, and
    /// every setting changed goes into it. Snapshot profiles are for mice without slots.
    var usesSlotProfiles: Bool { supportsOnboardSlots }
    /// The connected mouse keeps its profiles in slots, but they haven't been read (it didn't
    /// answer as the link opened, and hasn't on a poll since). Its profiles can't be shown,
    /// and it must not fall back to snapshot profiles.
    var onboardSlotsUnread: Bool {
        connected && !supportsOnboardSlots && (deviceID.map(RazerDevices.hasOnboardSlots(pid:)) ?? false)
    }
    /// The slots that exist in the mouse, in order: its profiles.
    @Published private(set) var onboardSlotList: [Int] = []
    /// The profiles' names, by slot (`SlotNames`).
    @Published private(set) var slotNames: [Int: String] = [:]

    func slotName(_ slot: Int) -> String { slotNames[slot] ?? SlotNames.defaultName(slot) }

    /// io-queue only. The slots that exist in the open mouse, as last read or changed.
    private var existingSlots: Set<UInt8> = [] {
        didSet {
            let list = existingSlots.map(Int.init).sorted()
            publish { self.update(\.onboardSlotList, list) }
        }
    }

    /// io-queue only. The next sync hands the remaps read from the mouse to the remapper even
    /// when they match the table handed over: set when the link moves to another slot, whose
    /// remaps replace the ones shown.
    private var onboardPublishNextRead = false

    /// io-queue only. Counts the slot changes the link has followed (`followSlotSync`).
    private var slotEpoch = 0
    /// Main thread. The `slotEpoch` of the remaps last handed to the remapper. A table the
    /// remapper hands back from before the latest slot change is the previous slot's: written
    /// to the new one, it would put back to factory every entry MacRazer wrote there.
    private var handedSlotEpoch = 0

    /// io-queue only. The link is on another slot now, or its slot was reset: its remaps are
    /// read back from the mouse on the next sync, from an empty table so nothing of the
    /// previous slot's carries over, and handed to the remapper.
    private func followSlotSync() {
        slotEpoch &+= 1
        onboardConfirmed = nil
        // Read again even when it is the slot last read: a reset changes it under the app.
        onboardReadFrom = nil
        onboardMappings = knownSerial.map { ($0.serial, [:]) }
        onboardPublishNextRead = true
        zonesReadFor = nil
    }

    /// io-queue only. Makes an existing slot the active one and follows it (`followSlotSync`).
    /// The profile shows as active straight away; its settings and remaps are read after
    /// (`slotCommand`), DPI and lighting first, as they are what changes on screen.
    private func enterSlotSync(_ slot: UInt8, on slotted: OnboardSlotTransport) -> Bool {
        if slotted.slot != slot {
            guard (try? slotted.base.sendWithRetry(OnboardSlots.activate(slot))) != nil else { return false }
            slotted.slot = slot
            publish { self.update(\.activeOnboardSlot, Int(slot)) }
        }
        followSlotSync()
        return true
    }

    /// io-queue only. Puts a slot back to how it came from the factory
    /// (`OnboardSlots.factorySettings`, the button table on both layers), and forgets what
    /// MacRazer wrote there. Over USB it needn't be the active slot. Over Bluetooth it is made
    /// active first: table reads there only come from the active slot, so comparing another
    /// slot's entries would read the wrong one (an add made that way cleared slot 1's
    /// HyperShift entries, 2026-10-22). Returns whether every write landed.
    private func writeFactorySlotSync(_ slot: UInt8, on slotted: OnboardSlotTransport) -> Bool {
        guard let controls = OnboardButtons.layout(pid: slotted.productID) else { return false }
        if slotted.isBluetooth, slotted.slot != slot {
            guard enterSlotSync(slot, on: slotted) else { return false }
        }
        let active = slotted.slot
        // Pointed at the slot for these writes only; it isn't made active.
        slotted.slot = slot
        defer { slotted.slot = active }
        var ok = true
        for report in OnboardSlots.factorySettings(pid: slotted.productID) {
            ok = (try? slotted.sendWithRetry(report)) != nil && ok
        }
        for control in controls {
            let id = control.tableID
            if (try? slotted.readButtonBlock(id)) != control.factory {
                ok = (try? slotted.writeButtonBlock(id, block: control.factory)) != nil && ok
            }
            // An unset HyperShift entry already does the factory function.
            if let shifted = (try? slotted.readShiftedBlock(id)) ?? nil, shifted != control.factory {
                ok = (try? slotted.writeShiftedBlock(id, block: control.factory)) != nil && ok
            }
        }
        if let serial = knownSerial?.serial {
            let key = OnboardSlots.ownershipKey(serial: serial, slot: slot)
            onboardOwnership.set([:], serial: key)
            onboardOwnership.set([:], serial: OnboardOwnership.shiftedKey(serial: key))
        }
        if slot == active { followSlotSync() }
        return ok
    }

    /// io-queue only. The link the slots were last read on. A link they weren't read on,
    /// because the mouse didn't answer as it opened (a dongle still waking after the switch
    /// from Bluetooth), gets them read on its next poll (`checkActiveSlotSync`).
    private var slotsReadOn: ObjectIdentifier?

    /// io-queue only. Reads which slots exist and which is active, and points the link at
    /// the active one. Nil on mice without slots, or when the mouse doesn't answer.
    private func readOnboardSlotsSync(_ d: any RazerTransport) -> UInt8? {
        guard let slotted = d as? OnboardSlotTransport,
              let slots = (try? slotted.base.sendWithRetry(OnboardSlots.listSlots())).flatMap(OnboardSlots.parseSlots),
              let active = (try? slotted.base.sendWithRetry(OnboardSlots.getActive())).flatMap(OnboardSlots.parseActive)
        else { return nil }
        existingSlots = slots
        slotted.slot = active
        slotsReadOn = ObjectIdentifier(slotted)
        return active
    }

    /// io-queue only. Makes `slot` the active one, creating it first when it doesn't exist
    /// yet. A new slot is given the wheel settings the mouse has now, since the profile
    /// doesn't carry them, and MacRazer takes over its button table. Returns whether the
    /// mouse is on `slot` afterwards.
    private func activateSlotSync(_ slot: UInt8, on slotted: OnboardSlotTransport) -> Bool {
        if slotted.slot == slot { return true }
        let created = !existingSlots.contains(slot)
        var wheel: [RazerReport] = []
        if created {
            // Read from the slot that is active now, before switching away from it.
            if let mode = try? slotted.sendWithRetry(RazerCommands.getWheelMode()).arguments[1] {
                wheel.append(RazerCommands.setWheelMode(mode))
            }
            if let reel = try? slotted.sendWithRetry(RazerCommands.getScrollSmartReel()).arguments[1] {
                wheel.append(RazerCommands.setScrollSmartReel(reel != 0))
            }
            if RazerDevices.hasSmartReelSensitivity(pid: slotted.productID),
               let level = (try? slotted.sendWithRetry(RazerCommands.getSmartReelSensitivity()))
                   .flatMap(RazerCommands.parseWheelLevel) {
                wheel.append(RazerCommands.setSmartReelSensitivity(level))
            }
            if RazerDevices.hasScrollAcceleration(pid: slotted.productID) {
                if let on = try? slotted.sendWithRetry(RazerCommands.getScrollAcceleration()).arguments[1] {
                    wheel.append(RazerCommands.setScrollAcceleration(on != 0))
                }
                if let level = (try? slotted.sendWithRetry(RazerCommands.getScrollAccelerationLevel()))
                    .flatMap(RazerCommands.parseWheelLevel) {
                    wheel.append(RazerCommands.setScrollAccelerationLevel(level))
                }
            }
            guard (try? slotted.base.sendWithRetry(OnboardSlots.create(slot))) != nil else { return false }
            existingSlots.insert(slot)
        }
        guard (try? slotted.base.sendWithRetry(OnboardSlots.activate(slot))) != nil else { return false }
        slotted.slot = slot
        onboardConfirmed = nil
        // MacRazer switched slot to apply a profile: the profile's remaps go in, rather than
        // the slot's being read back over them.
        if let serial = knownSerial?.serial {
            onboardReadFrom = (OnboardSlots.ownershipKey(serial: serial, slot: slot), slotted.locationID)
        }
        if created {
            for report in wheel { _ = try? slotted.sendWithRetry(report) }
            adoptButtonTableSync(slotted, slot: slot)
        }
        return true
    }

    /// io-queue only. A slot MacRazer just created is its own, whatever it held from before
    /// (a removed slot keeps its old settings), so every entry in it may be put back.
    private func adoptButtonTableSync(_ slotted: OnboardSlotTransport, slot: UInt8) {
        guard let serial = knownSerial?.serial, let controls = OnboardButtons.layout(pid: slotted.productID) else { return }
        let key = OnboardSlots.ownershipKey(serial: serial, slot: slot)
        var owned: [UInt8: Set<[UInt8]>] = [:]
        var shifted: [UInt8: Set<[UInt8]>] = [:]
        for control in controls {
            let id = control.tableID
            if let block = try? slotted.readButtonBlock(id) { owned[id] = [block] }
            if let block = (try? slotted.readShiftedBlock(id)) ?? nil { shifted[id] = [block] }
        }
        onboardOwnership.set(owned, serial: key)
        onboardOwnership.set(shifted, serial: OnboardOwnership.shiftedKey(serial: key))
    }

    /// Main thread. Given the remaps of a profile the mouse switched to by itself (a Cycle
    /// Profile button), so the remapper follows it. Set by `AppDelegate`.
    var onSlotProfileFollowed: ((MouseProfile) -> Void)?

    /// Main thread. The mouse is on `slot`: the profile kept there is the active one.
    private func followActiveSlot(_ slot: Int) {
        guard !usesSlotProfiles, let profile = profiles.first(where: { $0.onboardSlot == slot }),
              profile.id != activeProfileID, let key = profilesStorageKey else { return }
        activeProfileID = profile.id
        ProfileStore.setActiveProfileID(profile.id, forDevice: key)
        // Zoned mice are read back on the next refresh (`zonesReadFor` follows the slot).
        // Others have no lighting read-back, so the app takes the profile's word for it.
        if deviceHasLighting, !profile.effect.isEmpty, lightingZones.isEmpty {
            effect = profile.lightingEffect
            lightingColor = profile.color
        }
        onSlotProfileFollowed?(profile)
    }

    /// io-queue only. Notices the mouse moving to another slot by itself (a Cycle Profile
    /// button) and points the link there, following it (`followSlotSync`). Also reads the
    /// slots on a link they couldn't be read on as it opened.
    private func checkActiveSlotSync() {
        guard let slotted = device as? OnboardSlotTransport, !userWorkPending else { return }
        if slotsReadOn != ObjectIdentifier(slotted) {
            // Not read when this link opened: read them now, and the mouse's profiles appear.
            // The link assumed a slot until now. Still on it, the remaps handed over are its
            // own: following would replace them with an empty table, and so drop the remaps
            // kept on this Mac before MacRazer wrote any into the mouse.
            let assumed = slotted.slot
            guard let active = readOnboardSlotsSync(slotted) else { return }
            if active != assumed { followSlotSync() }
            publish {
                self.update(\.activeOnboardSlot, Int(active))
                self.refreshSettings()
            }
            return
        }
        guard let active = (try? slotted.base.sendWithRetry(OnboardSlots.getActive())).flatMap(OnboardSlots.parseActive),
              active != slotted.slot else { return }
        slotted.slot = active
        existingSlots.insert(active)
        // Its remaps and settings come from the mouse (`followSlotSync`).
        followSlotSync()
        publish {
            self.update(\.activeOnboardSlot, Int(active))
            self.refreshSettings()
        }
    }

    func setSmartReel(_ on: Bool) {
        writeWheelSetting(RazerCommands.setScrollSmartReel(on)) { $0.smartReel = on }
    }

    func setSmartReelSensitivity(_ level: Int) {
        writeWheelSetting(RazerCommands.setSmartReelSensitivity(level)) { $0.smartReelSensitivity = level }
    }

    func setScrollAcceleration(_ on: Bool) {
        writeWheelSetting(RazerCommands.setScrollAcceleration(on)) { $0.scrollAcceleration = on }
    }

    func setScrollAccelerationLevel(_ level: Int) {
        writeWheelSetting(RazerCommands.setScrollAccelerationLevel(level)) { $0.scrollAccelerationLevel = level }
    }

    /// Sends one wheel setting and shows it once the mouse has taken it.
    private func writeWheelSetting(_ report: RazerReport, onSuccess: @escaping @Sendable (MouseController) -> Void) {
        userCommand { [weak self] in
            guard let self else { return }
            let ok = (try? self.ensureDevice().sendWithRetry(report)) != nil
            self.publish {
                guard ok else { self.lastWriteFailure = Date(); return }
                onSuccess(self)
            }
        }
    }

    /// Writes the threshold and reads it back, since the mouse keeps the nearest step of its
    /// 0-255 scale.
    func setLowBatteryThreshold(_ percent: Int) {
        userCommand { [weak self] in
            guard let self else { return }
            let dev = try? self.ensureDevice()
            let readBack = dev.flatMap { dev -> Int? in
                guard (try? dev.sendWithRetry(RazerCommands.setLowBatteryThreshold(percent: percent))) != nil else { return nil }
                return (try? dev.sendWithRetry(RazerCommands.getLowBatteryThreshold())).map(RazerCommands.parseLowBatteryThreshold)
            }
            self.publish {
                guard let readBack, readBack == percent else { self.lastWriteFailure = Date(); return }
                self.lowBatteryThreshold = readBack
            }
        }
    }

    // MARK: - Writes

    // Setters publish (and un-mark the active profile) only when the device write actually
    // succeeded — publishing optimistically would show the new value in the UI while the
    // mouse keeps its old config, and the next settings poll corrects it confusingly.

    func setDPI(_ value: Int) {
        guard supportsDPIWrites else { return }
        let v = UInt16(max(100, min(value, RazerCommands.dpiCeiling)))
        userCommand { [weak self] in
            guard let self else { return }
            self.noteOwnDpiChange()
            let ok = (try? self.ensureDevice().sendWithRetry(RazerCommands.setDPI(x: v, y: v))) != nil
            self.noteOwnDpiChange()
            self.publish {
                guard ok else { self.lastWriteFailure = Date(); return }
                self.dpi = Int(v); self.clearActiveProfileIfNeeded()
            }
        }
    }

    /// Writes the whole stage table: one value for Single mode, five for Stages, with
    /// `active` the stage in use. The table is the one place every link keeps DPI in the
    /// active slot, so this is how a mouse with DPI modes sets any DPI. Writing it moves the
    /// live DPI to the active stage (Basilisk V4 Pro, over the dongle and Bluetooth). Over
    /// USB the table is read back before anything is published; Bluetooth verifies its own
    /// write (`BluetoothDevice`).
    func setDPITable(_ values: [Int], active: Int) {
        guard supportsDpiModes, !values.isEmpty, values.count <= RazerCommands.maxDPIStages else { return }
        let table = values.map { max(100, min($0, deviceMaxDPI)) }
        let active = max(0, min(active, table.count - 1))
        isUpdatingDpiStages = true
        dpiStagesError = nil
        userCommand { [weak self] in
            guard let self else { return }
            do {
                let dev = try self.ensureDevice()
                let fromOne = RazerDevices.dpiStagesCountFromOne(pid: dev.productID)
                _ = try dev.sendWithRetry(RazerCommands.setDPIStages(table, activeStage: active, countFromOne: fromOne))
                if !dev.isBluetooth {
                    let back = try dev.sendWithRetry(RazerCommands.getDPIStages())
                    guard RazerCommands.parseDPIStages(back) == table,
                          RazerCommands.parseActiveDPIStage(back, countFromOne: fromOne) == active else { throw HIDDevice.HIDError.commandFailed }
                }
                self.publish {
                    self.dpiStages = table
                    self.activeDpiStage = active
                    self.dpi = table[active]
                    self.isUpdatingDpiStages = false
                    self.dpiStagesError = nil
                    self.clearActiveProfileIfNeeded()
                }
            } catch {
                self.publish {
                    self.isUpdatingDpiStages = false
                    self.dpiStagesError = "DPI could not be verified: \(error.localizedDescription)"
                    self.lastWriteFailure = Date()
                }
            }
        }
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
                guard let bluetooth = try self.ensureDevice().bluetoothDevice,
                      RazerDevices.supportsStageEditing(pid: bluetooth.productID) else { throw HIDDevice.HIDError.notSupported }
                var table = try bluetooth.readDpiStages()
                guard table.values.indices.contains(index) else { throw HIDDevice.HIDError.badResponse }
                table.values[index] = dpiValue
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

    /// The mouse's own sleep timer: over Bluetooth on the mice that have one there, and over
    /// the dongle and cable (0x07/0x83), on the mice whose row says so.
    var supportsSleepTimeout: Bool {
        guard let pid = deviceID else { return false }
        return RazerDevices.supportsSleepTimeout(pid: pid)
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
                guard !device.isBluetooth else { throw HIDDevice.HIDError.notSupported }
                func sendDPI(_ dpi: Int?) {
                    guard let dpi else { return }
                    let clamped = UInt16(max(100, min(dpi, RazerCommands.dpiCeiling)))
                    v = clamped
                    dpiSent = (try? device.sendWithRetry(RazerCommands.setDPI(x: clamped, y: clamped))) != nil
                }
                sendDPI(selectionDPI)
                var picked: Int?
                do {
                    found = try Self.writeUSBStages(send: device.sendWithRetry) { table in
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
        table.values = table.values.map { max(100, min($0, RazerCommands.dpiCeiling)) }
        _ = try send(RazerCommands.setDPIStages(table))
        guard let back = RazerCommands.parseDPIStageTable(try send(RazerCommands.getDPIStages())),
              back.activeID == table.activeID, back.values.count == table.values.count,
              zip(back.values, table.values).allSatisfy({ abs($0 - $1) < 50 }) else {
            throw HIDDevice.HIDError.badResponse
        }
        return back
    }

    func setSleepTimeout(_ seconds: Int) {
        guard supportsSleepTimeout, BLEProtocol.sleepTimeoutPayload(seconds: seconds) != nil else { return }
        isUpdatingSleepTimeout = true
        sleepTimeoutError = nil
        userCommand { [weak self] in
            guard let self else { return }
            do {
                let dev = try self.ensureDevice()
                if let bluetooth = dev.bluetoothDevice {
                    guard RazerDevices.supportsSleepTimeout(pid: bluetooth.productID) else { throw HIDDevice.HIDError.notSupported }
                    try bluetooth.setSleepTimeout(seconds)
                } else {
                    guard RazerDevices.supportsSleepTimeout(pid: dev.productID) else { throw HIDDevice.HIDError.notSupported }
                    _ = try dev.sendWithRetry(RazerCommands.setIdleTime(seconds: seconds))
                    guard RazerCommands.parseIdleTime(try dev.sendWithRetry(RazerCommands.getIdleTime())) == seconds
                    else { throw HIDDevice.HIDError.commandFailed }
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
                guard let bluetooth = try self.ensureDevice().bluetoothDevice,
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
                let text = Self.dpiButtonErrorText(error)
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
                guard let bluetooth = try self.ensureDevice().bluetoothDevice,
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
                let text = Self.dpiButtonErrorText(error)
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
    static func dpiButtonErrorText(_ error: Error) -> String {
        switch error {
        case BLEProtocol.DPIButtonWriteError.notTaken:
            return "The mouse didn't confirm the change. Try again."
        case BLEProtocol.DPIButtonWriteError.notReadBack:
            return "The mouse didn't read the new setting back, so it may not have changed. Try again."
        case BLEProtocol.DPIButtonEntryError.notTheDpiButton:
            return "MacRazer couldn't confirm this is the mouse's DPI button, so it won't change it."
        case BLEProtocol.DPIButtonEntryError.unrecognized:
            return "MacRazer doesn't recognize what the mouse has saved for this button, so it won't change it."
        case BLEProtocol.DPIButtonEntryError.unknownFunction:
            return "MacRazer doesn't recognize what the mouse has saved for this button. It can only put DPI "
                + "Cycle, the button's own function, back over it."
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
    /// `io` only. The connection `driverMode` is about, so a new one starts it over.
    private weak var driverModeConnection: BluetoothDevice?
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
    /// private keys, and publishes where that leaves it. Nothing goes to any other mouse.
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
        guard let bluetooth = device as? BluetoothDevice,
              RazerDevices.dpiButtonPrivateKeys(pid: bluetooth.productID) != nil else {
            // Another mouse, or none open: whatever was engaged was on a connection now gone.
            if driverModeConnection != nil || occasion == .wantChanged { dpiDriverModeConnectionLost() }
            return
        }
        if driverModeConnection !== bluetooth {
            driverModeConnection = bluetooth
            dpiDriverModeConnectionChanged()
        }
        let now = ProcessInfo.processInfo.systemUptime
        if occasion == .mouseAnswered { driverMode.answered(at: now) }
        let step = driverMode.step(for: occasion, now: now)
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
                let change = try bluetooth.setDeviceMode(.driver, readFirst: true,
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
            restoreNormalMode(on: bluetooth, now: now)
        case .checkLeftover:
            // A background read too: it gives way to a tap, and the next poll does it.
            if userWorkPending { return }
            checkForLeftoverDriverMode(on: bluetooth, now: now)
        }
        publishDriverMode()
    }

    /// `io` only. Driver mode isn't wanted and this run never set it: reads the mode, and only
    /// if it reads as driver mode (an earlier run crashed or was killed with the mouse in it)
    /// writes normal mode back. A read that goes unanswered is tried again like any change
    /// (`DpiDriverModeBook.failed`), and nothing is written.
    private func checkForLeftoverDriverMode(on bluetooth: BluetoothDevice, now: TimeInterval) {
        let mode: UInt16
        do {
            mode = try bluetooth.readDeviceMode()
        } catch {
            driverMode.failed(at: now)
            GestureDebugLog.log("DEVMODE leftover check unanswered (\(driverMode.failures) on this connection): \(error)")
            return
        }
        guard driverMode.leftoverRead(mode) else { return }
        GestureDebugLog.log("DEVMODE found in driver mode with none wanted, left by an earlier run: restoring")
        setDriverModeMaybeSet(true)
        restoreNormalMode(on: bluetooth, now: now)
    }

    /// `io` only. Writes normal mode and reads it back.
    private func restoreNormalMode(on bluetooth: BluetoothDevice, now: TimeInterval) {
        do {
            try bluetooth.setDeviceMode(.normal, readFirst: false)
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
    /// sleeps anyway.
    func restoreDpiDriverModeForQuit() {
        guard driverModeLock.withLock({ driverModeMaybeSet }) else { return }
        let done = DispatchSemaphore(value: 0)
        userCommand { [weak self] in
            defer { done.signal() }
            guard let self else { return }
            guard let bluetooth = self.device as? BluetoothDevice,
                  RazerDevices.dpiButtonPrivateKeys(pid: bluetooth.productID) != nil else {
                GestureDebugLog.log("DEVMODE quit: no connection to the mouse to write normal mode on")
                return
            }
            self.restoreNormalMode(on: bluetooth, now: ProcessInfo.processInfo.systemUptime)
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
    /// from, and the write is read back (`BluetoothDevice.setDpiStages`). Main thread.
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
                guard let bluetooth = try self.ensureDevice() as? BluetoothDevice,
                      RazerDevices.dpiButtonPrivateKeys(pid: bluetooth.productID) != nil else {
                    throw HIDDevice.HIDError.notSupported
                }
                guard let next = try bluetooth.readDpiStages().nextStage() else { return }
                // The mouse tells of the change (report 5, code 02): it is this one, not the
                // firmware cycling DPI with driver mode gone (`dpiDriverModeNoticed`).
                self.noteOwnDpiChange()
                defer { self.noteOwnDpiChange() }
                try bluetooth.setDpiStages(next)
                GestureDebugLog.log("DPI cycle: stage \(next.active + 1) of \(next.values.count), \(next.values[next.active]) DPI")
                // As a press on the mouse shows up at the next read, at once.
                self.publish {
                    self.update(\.dpiStages, next.values)
                    self.update(\.activeDpiStage, next.active)
                    self.update(\.dpi, next.values[next.active])
                }
            } catch {
                GestureDebugLog.log("DPI cycle failed: \(error)")
                self.publish { self.lastWriteFailure = Date() }
            }
        }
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
            guard let self, let transport = (try? self.ensureDevice())?.unwrapped else { return }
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
                let transport = try self.ensureDevice().unwrapped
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

    /// io-queue only. Sets the rate with the command this mouse takes. A mouse not on the classic one
    /// goes through `DeviceProbe.writePollingRate`, the device test's own write: both of
    /// OpenRazer's writes, then a read-back, and the read decides (from fn-milans's Basilisk
    /// V4 Pro work, #55). Polling_rate2 and the Basilisk V4 HyperSpeed's command are USB only,
    /// so those mice are always an `HIDDevice`.
    private static func sendPollingRate(_ hz: Int, to dev: any RazerTransport) -> Bool {
        let command = RazerDevices.pollingCommand(pid: dev.productID)
        guard let hid = dev.unwrapped as? HIDDevice, command != .classic else {
            return (try? dev.sendWithRetry(RazerCommands.setPollingRate(hz))) != nil
        }
        // Pointed at the active slot, like every other settings write (`OnboardSlotTransport`).
        let channel = SlotChannel(base: hid, slot: (dev as? OnboardSlotTransport)?.slot ?? OnboardSlots.first)
        return (try? DeviceProbe.writePollingRate(channel, hz: hz, command: command))?.confirmed ?? false
    }

    /// Sets brightness on every lit zone the model has (`RazerDevices.brightnessLeds`).
    /// Throws on the first confirmed zone that refuses, so a half-dimmed mouse counts as a
    /// failed write. Zones that come only from the effect table are best effort, like the
    /// effect writes to them: a refusal there doesn't fail the slider.
    static func writeBrightness(_ raw: UInt8, to dev: any RazerTransport) throws {
        let confirmed = RazerDevices.confirmedBrightnessLeds(pid: dev.productID)
        for led in RazerDevices.brightnessLeds(pid: dev.productID) {
            let report = RazerCommands.setBrightness(raw, led: led)
            if confirmed.contains(led) {
                _ = try dev.sendWithRetry(report)
            } else {
                _ = try? dev.sendWithRetry(report)
            }
        }
    }

    func setBrightness(_ percent: Int) {
        let pct = max(0, min(percent, 100))
        if !zoneLighting.isEmpty {
            setZones { var z = $0; z.brightness = pct; return z }
            return
        }
        userCommand { [weak self] in
            guard let self else { return }
            let ok = (try? {
                let dev = try self.ensureDevice()
                let led = RazerDevices.brightnessReadLed(pid: dev.productID)
                let raw = RazerCommands.brightnessRaw(fromPercent: pct)
                try Self.writeBrightness(raw, to: dev)
                if RazerDevices.verifiesBrightnessWrite(pid: dev.productID) {
                    let readback = try dev.sendWithRetry(RazerCommands.getBrightness(led: led)).arguments[2]
                    guard readback == raw else { throw HIDDevice.HIDError.commandFailed }
                }
                return true
            }()) != nil
            self.publish {
                guard ok else { self.lastWriteFailure = Date(); return }
                self.brightness = pct; self.clearActiveProfileIfNeeded()
                self.lightingChanges &+= 1
            }
        }
    }

    /// Sets the lighting effect (using the current `lightingColor` for static and breathing).
    /// Like the other setters: the device write happens on `io`, and `effect` is published
    /// only on success — the picker never claims lighting the mouse didn't take.
    func setEffect(_ newEffect: LightingEffect) {
        // A click on the chosen effect (the picker passes every click on), or any caller
        // re-sending the current one: a no-change "set" must not resend the command or
        // un-mark the active profile (the config didn't change).
        // What's published must be what's sent: an effect this mouse lacks is the static colour.
        // A mouse lit zone by zone sets the selected zone, or every zone (`setZones`).
        if !zoneLighting.isEmpty {
            setZones { var z = $0; z.effect = newEffect.rawValue; return z }
            return
        }
        let newEffect = supported(newEffect)
        guard newEffect != intendedEffect else { return }
        sendLighting(newEffect, color: lightingColor) { _ in }
    }

    /// Sets the lighting colour. Breathing keeps breathing in the new colour; any other effect
    /// switches to static. Bluetooth always gets static, the only effect it has a command for,
    /// whatever effect is left over from USB.
    func setColor(_ rgb: RGB) {
        // A zone keeps an effect that has a colour of its own, and takes the new colour.
        if !zoneLighting.isEmpty {
            setZones { var z = $0; z.color = rgb; if !z.lightingEffect.usesColor { z.effect = LightingEffect.staticColor.rawValue }; return z }
            return
        }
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
        for report in reports {
            do {
                _ = try dev.sendWithRetry(report)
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
        guard !usesSlotProfiles, activeProfileID != nil else { return }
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
        var profile = MouseProfile(name: name, dpi: dpi, pollRate: pollRate == 0 ? 1000 : pollRate,
                                    brightness: brightness,
                                    // No LEDs → no effect captured (the picker isn't even
                                    // shown); an empty string keeps the summary honest.
                                    effect: deviceHasLighting ? supported(effect).rawValue : "",
                                    color: lightingColor,
                                    buttonMappings: remapper.mappings,
                                    // The stage table the DPI button cycles is config too.
                                    dpiStages: dpiStages.isEmpty ? nil : dpiStages,
                                    waveSpeed: deviceHasLighting && supported(effect) == .wave ? waveSpeed : nil)
        // It is what the active slot holds now, so it is kept there unless another profile is.
        if supportsOnboardSlots, let slot = activeOnboardSlot, !profiles.contains(where: { $0.onboardSlot == slot }) {
            profile.onboardSlot = slot
        }
        if !zoneLighting.isEmpty {
            profile.zones = Dictionary(uniqueKeysWithValues: zoneLighting.map { ($0.key.storageKey, $0.value) })
            // The whole-mouse fields follow the logo, which is what a refresh compares.
            if let logo = zoneLighting[.logo] {
                profile.brightness = logo.brightness
                profile.effect = logo.effect
                profile.color = logo.color
            }
        }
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

        let dpi = UInt16(max(100, min(profile.dpi, RazerCommands.dpiCeiling)))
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
            .map { max(100, min($0, RazerCommands.dpiCeiling)) }
        let stagesReport = stages.isEmpty ? nil
            : RazerCommands.setDPIStages(stages, activeStage: stages.firstIndex(of: profile.dpi) ?? 0,
                                         countFromOne: deviceID.map(RazerDevices.dpiStagesCountFromOne(pid:)) ?? false)
        // On a mouse with onboard slots the profile goes in its own slot, which is made
        // active first, so every write below lands there (`OnboardSlots`).
        let assigned = Dictionary(uniqueKeysWithValues: profiles.compactMap { p in p.onboardSlot.map { (p.id, $0) } })
        let slot = supportsOnboardSlots ? activeOnboardSlot.flatMap {
            OnboardSlots.slot(for: profile.id, assigned: assigned, active: $0)
        } : nil
        // Zoned mice get each zone's lighting, or the profile's one lighting in every zone
        // when it was saved before zones (`ZonedLighting`).
        let zoneTargets: [LightingZone: ZoneLighting] = Dictionary(uniqueKeysWithValues: lightingZones.map { zone in
            (zone, profile.zones?[zone.storageKey]
                ?? ZoneLighting(effect: effect, color: color, brightness: brightnessPct))
        })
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
            if let slot, let slotted = dev as? OnboardSlotTransport {
                let switched = self.activateSlotSync(UInt8(slot), on: slotted)
                let now = Int(slotted.slot)
                self.publish { self.update(\.activeOnboardSlot, now) }
                guard switched else {
                    self.publish { self.lastWriteFailure = Date(); self.profileApplyFailed = true }
                    return
                }
                // The remapper hands this profile's remaps over once the apply lands; until
                // then a poll must not write the previous profile's into the new slot.
                if let handed = self.onboardMappings { self.onboardMappings = (handed.deviceKey, mappings) }
            }
            self.noteOwnDpiChange()
            let stagesOK = stagesReport.map { (try? dev.sendWithRetry($0)) != nil } ?? true
            let dpiOK = (try? dev.sendWithRetry(RazerCommands.setDPI(x: dpi, y: dpi))) != nil
            self.noteOwnDpiChange()
            // Over Bluetooth only a profile kept in a slot gets here, and its slot already
            // holds the polling rate Bluetooth has no command for.
            let slotKeepsRest = dev.isBluetooth && slot != nil
            // A profile saved on an 8000 Hz mouse asks no more of this one than it can do.
            // Capped for the mouse this reaches, which may not be the one the profile was
            // applied on if they changed in between.
            let hz = min(savedHz, RazerDevices.maxPollingRate(pid: dev.productID))
            // Not sent where the rate never lands: it would only count as a failed apply.
            let pollOK = slotKeepsRest || RazerDevices.ignoresPollingWrites(pid: dev.productID)
                || Self.sendPollingRate(hz, to: dev)
            // Lighting commands only count on models that have lighting — the Atheris
            // (correctly) refuses them, and that must not block its profiles from applying.
            let hasLighting = Self.appliesLighting(profile, deviceHasLighting: RazerDevices.hasLighting(pid: dev.productID))
            var zonesWritten = true
            for (zone, lit) in zoneTargets where hasLighting {
                let effectOK = (try? dev.sendWithRetry(ZonedLighting.setEffect(lit.lightingEffect, color: lit.color, zone: zone))) != nil
                let brightnessOK = (try? dev.sendWithRetry(RazerCommands.setBrightness(
                    RazerCommands.brightnessRaw(fromPercent: lit.brightness), led: zone.rawValue))) != nil
                zonesWritten = zonesWritten && effectOK && brightnessOK
            }
            let zonesOK = zonesWritten
            if hasLighting, !zoneTargets.isEmpty { self.zonesReadFor = nil }
            let brightOK = !hasLighting || !zoneTargets.isEmpty || !RazerDevices.hasBrightness(pid: dev.productID)
                || (try? Self.writeBrightness(RazerCommands.brightnessRaw(fromPercent: brightnessPct), to: dev)) != nil
            // Built for the mouse it reaches: if that changed since the profile was read, an
            // effect it lacks lands as one it has.
            let (landed, lighting) = Self.lightingCommand(effect, color: color, waveSpeed: speed,
                                                          effects: RazerDevices.effects(pid: dev.productID),
                                                          leds: RazerDevices.effectLeds(pid: dev.productID))
            let lightOK = !hasLighting || (zoneTargets.isEmpty
                ? slotKeepsRest || (try? Self.writeLighting(lighting, to: dev)) != nil
                : zonesOK)
            let allOK = stagesOK && dpiOK && pollOK && brightOK && lightOK
            let anyOK = dpiOK || pollOK || (hasLighting && (brightOK || lightOK))
                || (stagesReport != nil && stagesOK)
            self.publish {
                if let token { self.pendingEffect.finish(token) }
                if stagesOK, !stages.isEmpty {
                    self.dpiStages = stages
                    self.activeDpiStage = stages.firstIndex(of: Int(dpi)) ?? 0
                }
                if dpiOK { self.dpi = Int(dpi) }
                if pollOK, !slotKeepsRest { self.pollRate = hz }
                if !zoneTargets.isEmpty, zonesOK { self.showZoneLighting(zoneTargets) }
                else if hasLighting && brightOK { self.brightness = brightnessPct }
                // The contains-check covers a profile deleted while the writes were in
                // flight — marking it active would persist a dangling id.
                if allOK, self.profiles.contains(where: { $0.id == profile.id }) {
                    remapper.setMappings(mappings)
                    if hasLighting, zoneTargets.isEmpty {
                        self.effect = landed
                        self.lightingColor = color
                        if landed == .wave { self.waveSpeed = speed }
                        self.saveLighting()
                        self.lightingChanges &+= 1
                    }
                    self.activeProfileID = profile.id
                    ProfileStore.setActiveProfileID(profile.id, forDevice: key)
                    if let slot, let i = self.profiles.firstIndex(where: { $0.id == profile.id }),
                       self.profiles[i].onboardSlot != slot {
                        self.profiles[i].onboardSlot = slot
                        ProfileStore.save(self.profiles, forDevice: key)
                    }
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

    // MARK: Profiles kept in the mouse's slots

    /// Makes a slot the active profile. Its remaps and settings are read back from the mouse.
    func switchToSlot(_ slot: Int) {
        guard usesSlotProfiles, slot != activeOnboardSlot else { return }
        slotCommand { slotted in self.enterSlotSync(UInt8(slot), on: slotted) }
    }

    /// Adds a profile in the next free slot, as it comes from the factory, and makes it the
    /// active one.
    func addSlotProfile(name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard usesSlotProfiles, !name.isEmpty, let key = profilesStorageKey,
              let slot = OnboardSlots.nextFreeSlot(existing: Set(onboardSlotList)) else { return }
        slotNames[slot] = name
        SlotNames.save(slotNames, forDevice: key)
        slotCommand { slotted in
            guard (try? slotted.base.sendWithRetry(OnboardSlots.create(UInt8(slot)))) != nil else { return false }
            self.existingSlots.insert(UInt8(slot))
            // A removed slot keeps what it held, so a new one is written back to factory, once
            // it is active: over Bluetooth that is the only slot the table reads come from.
            guard self.enterSlotSync(UInt8(slot), on: slotted) else { return false }
            let factory = self.writeFactorySlotSync(UInt8(slot), on: slotted)
            self.syncOnboardButtonsSync()
            return factory
        }
    }

    /// Puts a profile back to how its slot came from the factory, active or not.
    func resetSlotProfile(_ slot: Int) {
        guard usesSlotProfiles else { return }
        slotCommand { slotted in
            let ok = self.writeFactorySlotSync(UInt8(slot), on: slotted)
            if slotted.slot == UInt8(slot) { self.syncOnboardButtonsSync() }
            return ok
        }
    }

    /// Removes a profile and its slot from the mouse; never slot 1, which always exists. When
    /// it was the active one, the mouse goes back to slot 1.
    func deleteSlotProfile(_ slot: Int) {
        guard usesSlotProfiles, slot != Int(OnboardSlots.first), let key = profilesStorageKey else { return }
        slotNames[slot] = nil
        SlotNames.save(slotNames, forDevice: key)
        slotCommand { slotted in
            if slotted.slot == UInt8(slot) {
                guard self.enterSlotSync(OnboardSlots.first, on: slotted) else { return false }
            }
            guard (try? slotted.base.sendWithRetry(OnboardSlots.remove(UInt8(slot)))) != nil else { return false }
            self.existingSlots.remove(UInt8(slot))
            if let serial = self.knownSerial?.serial {
                let owned = OnboardSlots.ownershipKey(serial: serial, slot: UInt8(slot))
                self.onboardOwnership.set([:], serial: owned)
                self.onboardOwnership.set([:], serial: OnboardOwnership.shiftedKey(serial: owned))
            }
            return true
        }
    }

    func renameSlotProfile(_ slot: Int, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let key = profilesStorageKey else { return }
        slotNames[slot] = name
        SlotNames.save(slotNames, forDevice: key)
    }

    /// Runs a slot change on the io queue, then publishes the slot the mouse is on and
    /// re-reads its settings, then its button table, each queued after the other: a read
    /// inside a user command stands down for it (`userWorkPending`). `body` returns whether
    /// it fully landed.
    private func slotCommand(_ body: @escaping @Sendable (OnboardSlotTransport) -> Bool) {
        profileApplyFailed = false
        userCommand { [weak self] in
            guard let self else { return }
            guard let slotted = (try? self.ensureDevice()) as? OnboardSlotTransport else {
                self.publish { self.lastWriteFailure = Date(); self.profileApplyFailed = true }
                return
            }
            let ok = body(slotted)
            let now = Int(slotted.slot)
            self.publish {
                self.update(\.activeOnboardSlot, now)
                if !ok { self.lastWriteFailure = Date(); self.profileApplyFailed = true }
                self.refreshSettings()
                self.io.async { [weak self] in self?.syncOnboardButtonsSync() }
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

    func deleteProfile(_ id: UUID, remapper: ButtonRemapper) {
        guard let key = profilesStorageKey else { return }
        // Its slot is removed from the mouse too (never slot 1, which always exists). When
        // it was the active one the mouse goes back to slot 1, and the profile kept there, if
        // any, is applied so the app and its remaps follow.
        if let slot = profiles.first(where: { $0.id == id })?.onboardSlot, slot != Int(OnboardSlots.first),
           supportsOnboardSlots {
            let fallback = profiles.first { $0.onboardSlot == Int(OnboardSlots.first) }
            userCommand { [weak self] in
                guard let self, let slotted = (try? self.ensureDevice()) as? OnboardSlotTransport else { return }
                let wasActive = slotted.slot == UInt8(slot)
                if wasActive {
                    guard self.activateSlotSync(OnboardSlots.first, on: slotted) else { return }
                }
                if (try? slotted.base.sendWithRetry(OnboardSlots.remove(UInt8(slot)))) != nil {
                    self.existingSlots.remove(UInt8(slot))
                }
                let now = Int(slotted.slot)
                self.publish {
                    self.update(\.activeOnboardSlot, now)
                    guard wasActive else { return }
                    if let fallback, self.connected { self.applyProfile(fallback, remapper: remapper) }
                    self.refreshSettings()
                }
            }
        }
        profiles.removeAll { $0.id == id }
        ProfileStore.save(profiles, forDevice: key)
        if activeProfileID == id {
            activeProfileID = nil
            ProfileStore.setActiveProfileID(nil, forDevice: key)
        }
    }

    /// Populate plausible state for the `render-ui` preview command (no device needed).
    /// `render-ui zones`: a Basilisk V4 Pro, its zones lit differently.
    func setPreviewZonedLighting() {
        deviceName = "Razer Basilisk V4 Pro"
        deviceID = 0x00E3
        let green = RGB(r: 0x44, g: 0xD6, b: 0x2C)
        showZoneLighting([
            .logo: ZoneLighting(effect: .staticColor, color: green, brightness: 33),
            .scrollWheel: ZoneLighting(effect: .breathing, color: RGB(r: 0xFF, g: 0, b: 0), brightness: 33),
            .underglow: ZoneLighting(effect: .spectrum, color: green, brightness: 33),
        ])
    }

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

    /// `render-ui dpi-stages` / `dpi-single`: a Basilisk V4 Pro's DPI modes.
    func setPreviewDpiModes(single: Bool) {
        deviceName = "Razer Basilisk V4 Pro"
        deviceID = 0x00E3
        dpiStages = single ? [1600] : [400, 800, 1600, 3200, 6400]
        activeDpiStage = single ? 0 : 3
        dpi = single ? 1600 : 3200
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

    /// io-queue only. When the open link was last asked for its serial, so a failed read is
    /// asked again every `DeviceIdentity.serialRetryInterval`, not on every poll.
    private var lastSerialAttempt: Date?

    /// io-queue only. A link whose mouse answered the serial read without a usable serial
    /// (sent blanks or zeros, or kept refusing it). Asked again only rarely
    /// (`DeviceIdentity.absentSerialRetryInterval`), since most such mice never have one.
    private var serialAbsent: (locationID: Int, pid: Int)?

    /// io-queue only. How many times in a row a link refused the serial read.
    private var serialRefusals: (locationID: Int, pid: Int, count: Int)?

    /// io-queue only. Reads the serial from the open link; remembers it when it answers.
    private func probeSerial(_ d: any RazerTransport) -> String? {
        lastSerialAttempt = Date()
        switch DeviceIdentity.classify(Result { try d.sendWithRetry(RazerCommands.getSerial()) }) {
        case .serial(let serial):
            serialAbsent = nil
            serialRefusals = nil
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
            return nil
        }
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
        onboardConfirmed = nil // a reopened mouse may have been changed elsewhere
        onboardReadFrom = nil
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
                return RazerDevices.hasOnboardSlots(pid: opened.device.productID) ? OnboardSlotTransport(opened.device) : opened.device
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
            return RazerDevices.hasOnboardSlots(pid: device.productID) ? OnboardSlotTransport(device) : device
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
        if let d = device { return d }
        let d = try openTransport()
        device = d
        onboardReadFrom = nil // read the remaps back from what may be another mouse, or a changed one
        return try identify(d)
    }

    /// Must be called on `io`, from the poll only, so a user's command never waits behind it.
    /// A link whose serial read failed stays open while the mouse answers its battery reads,
    /// so the open never asks again. Ask here instead. Not mid-test: the steps must all talk
    /// to the handle identify chose.
    private func retrySerialIfDue(_ d: any RazerTransport) throws -> any RazerTransport {
        guard !deviceTestActiveForIO,
              DeviceIdentity.serialRetryDue(serialKnown: serialKnown(for: d), serialAbsent: serialAbsent(for: d),
                                            lastAttempt: lastSerialAttempt, now: Date()),
              let serial = probeSerial(d),
              // The usual answer is the key already in use (the remembered serial was
              // right, or a plug event only cleared `knownSerial`): keep the handle.
              DeviceIdentity.reopensAfterRetry(probed: serial, sessionKey: historyKey)
        else { return d }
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
            serial = probeSerial(d)
        }
        let key = DeviceIdentity.key(
            probed: serial, sessionKey: historyKey,
            sessionIsThisLink: historyLink.map { $0.pid == pid && $0.locationID == d.locationID } ?? false,
            remembered: rememberedSerials.serial(pid: pid, locationID: d.locationID),
            pidKey: String(format: "%04x", pid))
        historyLink = (pid, d.locationID)
        // Switch to this mouse's own battery history (per-device file + learned rate).
        if key != historyKey {
            // Same-session key upgrade: the serial probe failed on this session's first
            // open (data landed under the PID fallback) and has now resolved. Move that
            // data to the serial key — it demonstrably belongs to this physical unit (same
            // session, same connection); without this, everything recorded so far would be
            // orphaned forever. Cross-session PID orphans are deliberately NOT migrated:
            // with two same-model units, they could belong to the other mouse.
            let transition = SnapshotDeviceTransition.resolve(
                currentKey: historyKey, newKey: key, serial: serial,
                pidKey: String(format: "%04x", pid))
            let isSameUnitKeyUpgrade = transition == .upgradedFromPID
            if let oldKey = historyKey, let saved = lastBatterySnapshotStore.load(oldKey), saved.deviceKey != key {
                if isSameUnitKeyUpgrade, saved.deviceKey == oldKey {
                    let rekeyed = LastBatterySnapshot(
                        deviceKey: key, productID: saved.productID, deviceName: saved.deviceName,
                        percent: saved.percent, observedAt: saved.observedAt,
                        estimatedHoursRemaining: saved.estimatedHoursRemaining,
                        wasCharging: saved.wasCharging
                    )
                    lastBatterySnapshotStore.save(rekeyed, force: true)
                    lastBatterySnapshotStore.remove(saved.deviceKey)
                    latestBatterySnapshotForIO = rekeyed
                }
            }
            // A missing serial is a failed identity probe, not evidence of a new mouse.
            // Preserve the current offline snapshot and all other devices' snapshots.
            let savedSnapshotForKey = serial == nil
                ? (lastBatterySnapshotStore.load(key) ?? latestBatterySnapshotForIO)
                : lastBatterySnapshotStore.load(key)
            latestBatterySnapshotForIO = savedSnapshotForKey
            let restoredEstimate: String? = {
                guard let savedSnapshotForKey else { return nil }
                return savedSnapshotForKey.wasCharging ? "Charging" : savedSnapshotForKey.estimateText
            }()
            history = Self.handOverHistory(
                history, outgoingKey: historyKey,
                migrate: isSameUnitKeyUpgrade ? { old in Self.migratePerDeviceData(from: old, to: key) } : nil,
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
            let loadedSlotNames = SlotNames.names(forDevice: key, carrying: loadedProfiles)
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
                self.slotNames = loadedSlotNames
                self.profilesLoadedForKey = key
                // A genuinely different physical mouse — re-arm so it gets its own alert
                // instead of inheriting the previous one's "already notified" state. Skipped
                // for the same-unit PID→serial rename above, which would otherwise let one
                // mouse alert twice in a single discharge. Done here on the main queue (not
                // from the io-queue caller) because that's where `notify()` runs — the two
                // must not race on the policy.
                if !isSameUnitKeyUpgrade { self.lowBatteryNotifier.deviceChanged() }
            }
        }
        // A dock's lighting is the mouse's on it, so ask that mouse on every open. A mouse
        // that isn't heard leaves the row's values until a later read hears it.
        probeDockedLighting(d, keepingWhatWasKnown: false)
        let name = d.productName
        let battery = RazerDevices.hasBattery(pid: pid)
        let bluetooth = d.isBluetooth
        ioHasBattery = battery
        slotsReadOn = nil
        let slot = readOnboardSlotsSync(d)
        ioCanCharge = RazerDevices.canCharge(pid: pid)
        // A new link starts level: the remapper hands its table over again for this mouse
        // (`setOnboardMappings`), and one left behind by a slot change on the last link,
        // whose read never ran, mustn't keep every hand-over out.
        let epoch = slotEpoch
        publish {
            self.handedSlotEpoch = epoch
            self.update(\.activeOnboardSlot, slot.map(Int.init))
            if let slot { self.followActiveSlot(Int(slot)) }
            self.update(\.deviceIsBluetooth, bluetooth)
            self.update(\.deviceID, pid)
            self.update(\.deviceKey, key)
            self.update(\.deviceName, name)
            self.update(\.deviceSupported, RazerDevices.fullySupported(pid: pid))
            self.update(\.deviceHasBattery, battery)
            self.update(\.deviceHasLighting, RazerDevices.hasLighting(pid: pid))
            self.update(\.deviceMaxDPI, RazerDevices.maxDPI(pid: pid))
            // What this mouse was last set to, if anything: shown, not sent (see
            // `MouseLightingStore`). With nothing saved it keeps what was showing.
            if let saved = self.lightingStore.load(forDevice: key) {
                self.update(\.lightingColor, saved.color)
                if let effect = saved.effect { self.update(\.effect, effect) }
            }
            // An effect left from another mouse that this one doesn't have (a static-only
            // mouse after one on Wave) starts as the static colour, so the picker, the wave
            // slider, a saved profile and the next colour pick all agree with what it shows.
            self.update(\.effect, self.supported(self.effect))
        }
        if GestureDebugLog.enabled, let bluetooth = d as? BluetoothDevice { scheduleTraceProbes(bluetooth) }
        return d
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
        for prefix in ["learnedDischargeRate-", "buttonMappings-", "buttonMappingsExtended-", "customDPI-", "dpiCycleSoftwareAction-",
                       MouseLightingStore.prefix] {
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
