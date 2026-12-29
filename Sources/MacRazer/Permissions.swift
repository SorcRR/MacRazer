// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import IOKit.hid

/// The System Settings privacy panes this app sends users to — one place for the
/// `x-apple.systempreferences` deep links instead of hand-rolled copies per caller.
enum SystemSettingsPanes {
    static func openInputMonitoring() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    static func openAccessibility() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private static func open(_ urlString: String) {
        if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
    }
}

/// Single source of truth for the two macOS permissions MacRazer needs, and the actions to
/// grant them. Drives the first-run setup window (`PermissionsView`).
///
/// - **Input Monitoring** — required to open the Razer HID device for battery / DPI / polling
///   / lighting. macOS gates this because the device enumerates as a keyboard/mouse.
/// - **Accessibility** — required for button remapping and reversing mouse scrolling.
@MainActor
final class PermissionsModel: ObservableObject {
    /// Input Monitoring granted (the blocking permission — nothing reads from the mouse without it).
    @Published private(set) var inputMonitoring = false
    /// Accessibility granted (optional — button remapping and scroll reversal need it).
    @Published private(set) var accessibility = false
    /// Input Monitoring is granted at the API level, but the *running* process still can't open
    /// the device — the grant only takes effect after a relaunch. The classic macOS TCC gotcha.
    @Published private(set) var needsRelaunch = false
    /// The automatic relaunch failed (translocated run from the DMG, no bundle under
    /// `swift run`) — tell the user to quit and reopen manually instead of doing nothing.
    @Published private(set) var relaunchFailed = false

    private weak var remapper: ButtonRemapper?
    private weak var controller: MouseController?

    init(remapper: ButtonRemapper? = nil, controller: MouseController? = nil) {
        self.remapper = remapper
        self.controller = controller
    }

    /// A mouse MacRazer controls over Bluetooth is connected. It needs no Input Monitoring,
    /// unless its side buttons are mapped (`sideButtonsMapped`).
    @Published private(set) var bluetoothControllable = false
    /// The connected mouse has side buttons MacRazer remaps, and one of them is mapped
    /// (`ButtonRemapper.sideButtonsMapped`). Their listener needs Input Monitoring on any link.
    @Published private(set) var sideButtonsMapped = false

    /// Both required permissions satisfied (Accessibility is optional, so it doesn't gate this).
    var allRequiredGranted: Bool {
        Self.requiredGranted(inputMonitoring: inputMonitoring, bluetoothControllable: bluetoothControllable,
                             sideButtonsMapped: sideButtonsMapped)
    }

    /// A Bluetooth-controlled mouse needs no Input Monitoring, unless its side buttons are mapped.
    nonisolated static func requiredGranted(inputMonitoring: Bool, bluetoothControllable: Bool,
                                            sideButtonsMapped: Bool) -> Bool {
        inputMonitoring || (bluetoothControllable && !sideButtonsMapped)
    }

    // MARK: - Status

    /// Re-read both permissions from the system. Call on launch, when the setup window appears,
    /// and whenever the app returns to the foreground (e.g. back from System Settings).
    ///
    /// `userAsked`: from a button, so what macOS refused earlier is tried again. Coming to the
    /// front isn't that: closing a macOS prompt can bring the app forward, and a try there
    /// could show the next one. A grant is noticed either way.
    func recheck(userAsked: Bool = false) {
        guard !RenderOptions.isActive else { return }
        if userAsked { HIDOpenGate.shared.userLooked() }
        inputMonitoring = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        bluetoothControllable = HIDDevice.bluetoothRazerMouse()?.controllablePID != nil
        sideButtonsMapped = remapper?.sideButtonsMapped ?? false
        // refreshAccessibility also (re)installs the event tap once granted.
        remapper?.refreshAccessibility(prompt: false, userLooked: userAsked)
        accessibility = remapper?.accessibilityGranted ?? accessibility
        // Granted in System Settings but the device still reports a permission error → relaunch.
        if let c = controller, inputMonitoring, !c.connected, let err = c.lastError {
            needsRelaunch = HIDDevice.errorLooksPermissionDenied(err)
        } else {
            needsRelaunch = false
        }
    }

    // MARK: - Interactive grant (from the setup window)

    /// Fire the most useful action for the current state: the native prompt when undetermined,
    /// or System Settings when previously denied (the native prompt won't reappear once denied).
    func grantInputMonitoring() {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: break
        case kIOHIDAccessTypeDenied: openInputMonitoringSettings()
        default: _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        recheck()
    }

    func grantAccessibility() {
        remapper?.refreshAccessibility(prompt: true) // shows the native Accessibility prompt
        recheck()
    }

    func openInputMonitoringSettings() { SystemSettingsPanes.openInputMonitoring() }

    func openAccessibilitySettings() { SystemSettingsPanes.openAccessibility() }

    /// Relaunch so a freshly-granted Input Monitoring permission takes effect. Only meaningful for
    /// the packaged `.app` (a no-op shape under `swift run`, which has no bundle to relaunch).
    func relaunch() {
        relaunchFailed = false
        AppRelaunch.openNewInstance(of: Bundle.main.bundleURL) { [weak self] launched in
            // Only quit once the replacement instance actually launched — terminating on a
            // failed open (no bundle under `swift run`, app translocation) would turn
            // "Quit & Relaunch" into plain "Quit". But don't fail silently either: say so,
            // so the user quits and reopens manually instead of concluding the button is broken.
            if launched {
                NSApp.terminate(nil)
            } else {
                self?.relaunchFailed = true
            }
        }
    }

    // MARK: - Preview

    /// Mixed state for the `render-permissions` preview command (IM granted, Accessibility not).
    func loadPreviewState() {
        inputMonitoring = true
        accessibility = false
        needsRelaunch = false
    }

}
