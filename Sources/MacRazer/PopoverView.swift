// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI
import AppKit
import MacRazerHoliday

/// Reports the main page's measured height so the popover can size to it.
private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A colour with one value for light surfaces and one for dark, picked by whatever the view is
/// drawn in. The popover and windows can be either, depending on Settings › Appearance.
private func adaptive(light: NSColor, dark: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) { $0.isDark ? dark : light })
}

extension Color {
    /// Razer brand green (#44D62C) — the single accent, as a fill: slider, active chip/segment,
    /// switches. The same in light and dark. For green text or icons use `razerGreenText`.
    static let razerGreen = Color(nsColor: NSColor(hex: 0x44D62C))
    /// Green for text and icons. The brand green is too light to read on a light background,
    /// so light surfaces get a darker green (#23891A).
    static let razerGreenText = adaptive(light: NSColor(hex: 0x23891A), dark: NSColor(hex: 0x44D62C))
    /// Text and icons drawn on a `razerGreen` fill. Dark in every theme: white on #44D62C is
    /// only about 1.9:1 contrast.
    static let onRazerGreen = Color(nsColor: NSColor(hex: 0x0D2B07))
    /// A deep green for a chosen chip (`ChipPicker`), with white text on it. The same in light
    /// and dark.
    static let razerGreenDeep = Color(nsColor: NSColor(hex: 0x155C10))
    /// The logo's green: brighter than the brand green so it pops on dark, and the darker
    /// text green on light, where a bright green washes out.
    static let razerGreenBright = adaptive(light: NSColor(hex: 0x23891A), dark: NSColor(hex: 0x6BFF40))
    /// The Bluetooth chip's colour. System blue is too dark to read on a dark background,
    /// and this lighter blue too pale on a light one.
    static let bluetoothBlue = adaptive(light: NSColor(hex: 0x0A64D6), dark: NSColor(hex: 0x78B8FF))
    // Lighting swatch hues, shared with the DPI stage chips. A true red: SwiftUI `.red` is
    // a warm orange-red.
    static let swatchRed = Color(red: 1.0, green: 0.0, blue: 0.0)
    static let swatchYellow = Color(red: 1.0, green: 0.85, blue: 0.0)
    static let swatchCyan = Color(red: 0.0, green: 0.8, blue: 1.0)
    static let swatchBlue = Color(red: 0.15, green: 0.35, blue: 1.0)
    // Battery *state* uses Apple system colors (meaning), never the brand green.
    static let batteryFull = Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255)
    static let batteryMid = Color(red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)
    static let batteryLow = Color(red: 0xFF / 255, green: 0x45 / 255, blue: 0x3B / 255)
}

struct PopoverView: View {
    @ObservedObject var controller: MouseController
    @ObservedObject var remapper: ButtonRemapper
    @ObservedObject var updateChecker: UpdateChecker
    @ObservedObject var launchAtLogin: LaunchAtLogin
    /// Settings › Appearance; only the Razer Green glass edge is drawn here. The rest is the
    /// popover's appearance and backdrop, which the app delegate sets.
    @ObservedObject var appearance: AppearanceSettings
    /// Whether to show the card asking for a device test; see `SupportPromptPolicy`.
    @ObservedObject var supportPrompt: SupportPrompt = .shared
    /// Razer keyboards and mousepads plugged in next to the mouse, a card each.
    @ObservedObject var accessories: Accessories = .shared
    /// The December decorations (`MacRazerHoliday`). Off season every holiday view here is
    /// empty and the popover is exactly as it always is.
    @ObservedObject private var holiday: Holiday = .shared
    @Environment(\.colorScheme) private var colorScheme
    /// Opening a window is the owner's job — the popover doesn't know about window controllers.
    /// Deliberately not defaulted: a no-op default would let a future call site forget the
    /// handler and ship a gear button that depresses and does nothing, with no compiler error.
    /// The preview passes an explicit `{}`.
    var onOpenSettings: () -> Void
    /// Opens the device test, from the support card or the "Help test it" link on an untested
    /// mouse or one with limited support.
    /// Not defaulted, for the same reason as `onOpenSettings`.
    var onOpenDeviceTest: () -> Void
    /// Opens the lighting test for an untested keyboard or mousepad, from its card.
    /// Not defaulted, for the same reason as `onOpenSettings`.
    var onTestAccessory: (AccessoryController) -> Void
    /// For `render-ui stages`: open with the DPI card in Edit mode.
    var previewEditingStages = false

    enum Page { case main, color, buttons, usage, profiles, whatsNew, leaderboard }
    @State private var page: Page = .main
    /// The popover is on screen. Its hosting controller outlives each showing, so views here
    /// stay mounted while it's closed; anything periodic has to check this.
    @State private var isShown = false
    @State private var isAddingProfile = false
    @State private var newProfileName = ""
    @State private var dpiValue: Double = 1600
    @State private var brightnessValue: Double = 100
    /// Local mirror of `controller.lightingColor` — only because `ColorPickerPage` needs a
    /// `Binding<Color>`. The controller's published value is the source of truth (lighting
    /// state is device-confirmed there); this follows it via `onChange`.
    @State private var color: Color = .razerGreen
    /// Which device the colour page sets: the mouse, or one accessory's own colour.
    @State private var colorTarget: ColorTarget = .mouse
    enum ColorTarget: Equatable {
        case mouse
        case accessory(AccessoryController.ID)
    }
    /// The colour page's colour while it sets an accessory. Seeded from the accessory when
    /// the page opens.
    @State private var accessoryColor: Color = .razerGreen
    /// Wave speed slider, 0 (slowest) to 1 (fastest); see `WaveSpeed`.
    @State private var waveSpeedValue = 0.5
    /// Recallable custom DPI — persisted per-mouse, and never above the mouse's max.
    @State private var customDPI: Int = 8000
    @State private var editingDpiStage: Int?
    @State private var editingDpiValue = false
    /// The DPI card's Edit mode: clicking a stage chip opens its editor instead of selecting it.
    /// Read through `inStageEditMode`, which drops it when the mouse can't be edited any more.
    @State private var editingDpiStages = false
    private var inStageEditMode: Bool { editingDpiStages && controller.supportsDpiStageEditing }
    @State private var dpiStageDraft = ""
    /// The open stage's value when its editor opened, to tell an untouched field from an edit.
    @State private var dpiStageOriginal = ""
    /// A stage clicked while the open one was being saved: its editor opens once the save ends.
    @State private var pendingDpiStageEdit: Int?
    @State private var dpiStageError: String?
    @FocusState private var dpiStageFieldFocused: Bool
    @State private var versionHovered = false
    @State private var gearHovered = false
    @State private var tipHovered = false

    /// The mouse's rates (`RazerDevices.pollingRates`): the classic three, or up to 8000 Hz on
    /// a polling_rate2 mouse. On a classic mouse 250 Hz joins once the mouse was read at it
    /// (`offersQuarterPollRate`), so the chip stays to go back to.
    private var pollRates: [Int] {
        Self.pollRates(pid: controller.deviceID,
                       showsQuarter: controller.offersQuarterPollRate || controller.pollRate == 250)
    }

    /// `pollRates` without the view, for tests.
    nonisolated static func pollRates(pid: Int?, showsQuarter: Bool) -> [Int] {
        let rates = RazerDevices.pollingRates(pid: pid)
        guard showsQuarter, !rates.contains(250) else { return rates }
        return (rates + [250]).sorted()
    }
    private let defaultStages = [400, 800, 1600, 3200, 6400]
    /// The connected mouse's actual configured DPI stages, or sensible defaults.
    private var displayedStages: [Int] {
        controller.dpiStages.isEmpty ? defaultStages : controller.dpiStages
    }
    /// Popover sizes to the MAIN page content (no empty space); sub-pages match that height
    /// (but never less than `subPageMinHeight`). Buttons page scrolls if taller; colour page
    /// is centred.
    /// One column, or two (`PopoverLayout`): the mouse's status on the left, its settings on
    /// the right, and accessories under whichever column has room. Wide rather than tall, so
    /// it fits under the menu bar on a 13-inch screen with more than the mouse plugged in.
    private var twoColumns: Bool {
        PopoverLayout.usesTwoColumns(preferred: appearance.twoColumns, hasMouse: !noMouse,
                                     accessories: accessories.available.count)
    }
    private var popoverWidth: CGFloat { twoColumns ? PopoverLayout.twoColumnWidth : PopoverLayout.oneColumnWidth }
    /// The page's 12 pt inset and the 10 pt gap between the columns.
    private var columnWidth: CGFloat { (popoverWidth - 24 - 10) / 2 }
    /// Sub-pages are one column of text and controls. In two columns they get the Buttons
    /// and Profiles windows' width, centred.
    private var subPageWidth: CGFloat { twoColumns ? 440 : PopoverLayout.oneColumnWidth }
    /// With its sections collapsed the main page can be short, and sub-pages that scroll (the
    /// usage charts, the button list) would be squeezed into it. Below this they grow instead.
    /// Not the colour page: it's a fixed-size picker, centred, and would only gain empty space.
    private let subPageMinHeight: CGFloat = 560
    /// The colour page only needs room for the picker itself: about 345 pt in one column with
    /// a device line (the tallest it gets). A main page with no mouse and one collapsed
    /// accessory can be shorter, so the page grows to this instead of clipping the slider.
    private let colorPageMinHeight: CGFloat = 360
    @State private var mainHeight: CGFloat = 0
    /// The corner radius NSPopover gives its body, so the green edge sits on the outline.
    /// Measured from a capture on macOS 26; the content view is exactly the body.
    static let popoverCornerRadius: CGFloat = 10

    var body: some View {
        ZStack {
            switch page {
            case .main: mainPage.transition(.move(edge: .leading))
            case .color: colorPage.transition(.move(edge: .trailing))
            case .buttons: buttonsPage.transition(.move(edge: .trailing))
            case .usage: usagePage.transition(.move(edge: .trailing))
            case .profiles: profilesPage.transition(.move(edge: .trailing))
            case .whatsNew: whatsNewPage.transition(.move(edge: .trailing))
            case .leaderboard: leaderboardPage.transition(.move(edge: .trailing))
            }
        }
        .frame(width: popoverWidth)
        .frame(height: page == .main ? nil : (mainHeight > 0 ? max(mainHeight, page == .color ? colorPageMinHeight : subPageMinHeight) : nil))
        // While a sub-page is showing, the main page is unmounted and the preference reverts
        // to its 0 default — keep the last real measurement so sub-pages stay locked to the
        // main page's height instead of resizing once the transition finishes.
        .onPreferenceChange(HeightKey.self) { if $0 > 0 { mainHeight = $0 } }
        .animation(.easeInOut(duration: 0.26), value: page)
        // Wider by a branch each side while the decorations are on; the pages keep their width.
        .holidayPopoverDecorations()
        .overlay {
            if appearance.look(systemIsDark: colorScheme == .dark).hasGreenEdge {
                // Follows the body's rounded outline; the arrow above it has no edge.
                RoundedRectangle(cornerRadius: Self.popoverCornerRadius)
                    .strokeBorder(Color.razerGreen.opacity(0.45), lineWidth: 1)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
        // Closing the popover resets navigation: reopening onto a stale sub-page (whose
        // gating card may have been disabled in the meantime — e.g. Profiles after a
        // disconnect) is disorienting.
        // The accessory the colour page sets was unplugged or couldn't be opened again: there's
        // nothing left to set.
        .onChangeCompat(of: accessories.available.map(\.id)) { _, ids in
            if page == .color, case .accessory(let id) = colorTarget, !ids.contains(id) { page = .main }
        }
        // Like the mouse's colour on the main page: the wheel shows what the accessory runs,
        // after a failed write or a Follow mouse change too.
        .onChangeCompat(of: colorTargetAccessory?.lighting.color) { _, new in
            if let new { accessoryColor = new.swiftUIColor }
        }
        .onAppear {
            isShown = true
            if previewEditingStages { editingDpiStages = true }
        }
        .onDisappear { page = .main; isShown = false }
    }

    // MARK: Sub-pages

    /// The accessory the colour page sets, while it sets one that's still plugged in.
    private var colorTargetAccessory: AccessoryController? {
        guard case .accessory(let id) = colorTarget else { return nil }
        return accessories.accessory(id)
    }

    /// The effect a pick on the colour page lands on, mouse or accessory: the same rule the
    /// controllers send by, so the wheel goes live exactly when the write won't be Breathing.
    private var colorTargetEffect: LightingEffect {
        if let accessory = colorTargetAccessory {
            return (accessory.latestLighting.effect ?? .staticColor).afterColorPick()
        }
        return controller.colorPickEffect
    }

    /// Which device the page sets, named once there's more than the mouse to choose from.
    private var colorPageDevice: ColorPickerPage.Device? {
        if let accessory = colorTargetAccessory {
            return .init(symbol: accessory.info.kind.symbol, name: accessory.info.name, kind: accessory.info.kind.label)
        }
        guard !accessories.available.isEmpty else { return nil }
        return .init(symbol: "computermouse", name: controller.deviceName ?? "Mouse", kind: "Mouse")
    }

    private var colorPage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ColorPickerPage(color: colorTargetAccessory == nil ? $color : $accessoryColor, device: colorPageDevice,
                            onBack: { page = .main }, live: colorTargetEffect != .breathing,
                            wide: twoColumns) { rgb in
                if let accessory = colorTargetAccessory { accessory.setColor(rgb) } else { controller.setColor(rgb) }
            }
            // One column: the picker's own width. Two: the wheel and the rest side by side.
            .frame(width: twoColumns ? popoverWidth : PopoverLayout.oneColumnWidth)
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }

    private var buttonsPage: some View {
        // Isolated behind .equatable() so the controller's legitimate periodic publishes
        // (a new battery sample every ~15s while discharging) can't re-render this subtree:
        // a re-render dismisses an open SwiftUI Menu, collapsing the shortcut picker while
        // the user is still choosing. This page only depends on the remapper, whose own
        // publishes (detected buttons, mappings) still update it normally.
        // In two columns the page spreads over the whole popover, in two columns of its own.
        ButtonsPage(controller: controller, remapper: remapper, width: popoverWidth, twoColumns: twoColumns,
                    onBack: { page = .main }).equatable()
    }

    private struct ButtonsPage: View, Equatable {
        let controller: MouseController
        let remapper: ButtonRemapper
        let width: CGFloat
        let twoColumns: Bool
        let onBack: () -> Void

        /// The closure is deliberately excluded: it's recreated on every parent render and
        /// always does the same thing (navigate back).
        nonisolated static func == (a: Self, b: Self) -> Bool {
            a.remapper === b.remapper && a.width == b.width && a.twoColumns == b.twoColumns
        }

        var body: some View {
            ScrollView {
                RemapView(remapper: remapper, controller: controller, onBack: onBack, width: width, twoColumns: twoColumns)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var usagePage: some View {
        ScrollView {
            UsageGraphView(controller: controller, onBack: { page = .main })
                .frame(width: subPageWidth)
                .frame(maxWidth: .infinity)
        }
    }

    /// The Santa leaderboard, Dec 1 to Jan 6, from the score line's link.
    private var leaderboardPage: some View {
        ScrollView {
            HolidayLeaderboardPage(onBack: { page = .main })
                .frame(width: subPageWidth)
                .frame(maxWidth: .infinity)
        }
    }

    private var profilesPage: some View {
        ScrollView {
            ProfilesView(controller: controller, remapper: remapper, onBack: { page = .main }, width: subPageWidth)
                .frame(maxWidth: .infinity)
        }
    }

    /// ⌘R — the same shortcut the right-click menu's "Refresh Now" shows. Bound once for the
    /// whole main page rather than to a control inside one card, so it works whichever cards
    /// are showing (a mouse without a battery has no battery card and no refresh button).
    private var refreshShortcut: some View {
        Button("Refresh") { controller.refreshAll() }
            .keyboardShortcut("r")
            .disabled(controller.isRefreshing)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerCard
            HolidayHeadline()
            if let card = supportCard { supportCardView(card) }
            if let version = updateChecker.latestVersion { updateCard(version) }
            // Never both: an update waiting to be installed is the more useful thing to say
            // than one that already was.
            else if updateChecker.justUpdatedTo != nil { updatedCard }
            // A Razer mouse on Bluetooth can't be controlled (no control protocol over BT) —
            // explain it instead of just showing "offline".
            switch offlineNotice {
            case .bluetooth?: bluetoothNotice
            case .heldByAnotherApp?: heldByAnotherAppNotice
            case nil: EmptyView()
            }
            // The holiday banner, or the last-day notice: only when the app has nothing of its
            // own to say. Its notices, and setting up permissions, always come first.
            if supportCard == nil, updateChecker.latestVersion == nil, updateChecker.justUpdatedTo == nil,
               offlineNotice == nil, !needsPermission {
                HolidayNotice(themeName: appearance.theme.title)
            }
            // Nothing to put beside the no-mouse card: it says what to do, across the page.
            if twoColumns && !(noMouse && accessories.available.isEmpty) {
                // Status on the left, settings on the right. Accessories go under the status,
                // where there's room, or on the right when there's no mouse to fill it.
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 10) {
                        statusCards
                        // Dec 24 to 26 only: the presents, under the battery.
                        HolidayPresentsCard()
                        if !noMouse { accessoriesSection }
                    }
                    .frame(width: columnWidth, alignment: .top)
                    VStack(alignment: .leading, spacing: 10) {
                        if noMouse { accessoriesSection } else { mouseSettings }
                    }
                    .frame(width: columnWidth, alignment: .top)
                }
            } else {
                statusCards
                mouseSettings
                accessoriesSection
                HolidayPresentsCard()
            }
            HolidayScoreLine(onLeaderboard: { page = .leaderboard })
            // January, after the wrap-up first showed: back to its form for three days.
            HolidayFeedbackLink(days: HolidayWrapUp.popoverLinkDays)
                .padding(.horizontal, 4)
            footer
        }
        .padding(12)
        .frame(width: popoverWidth)
        .background(refreshShortcut)
        .background(GeometryReader { g in Color.clear.preference(key: HeightKey.self, value: g.size.height) })
        .onAppear {
            if controller.dpi != 0 { dpiValue = Double(controller.dpi) }
            brightnessValue = Double(controller.brightness)
            if let timeout = controller.sleepTimeout { sleepTimeoutValue = Double(timeout) }
            if let threshold = controller.lowBatteryThreshold { lowBatteryValue = Double(threshold) }
            loadCustomDPI()
            color = controller.lightingColor.swiftUIColor
            waveSpeedValue = WaveSpeed.fraction(fromByte: controller.waveSpeed)
        }
        .onChangeCompat(of: controller.lightingColor) { _, new in color = new.swiftUIColor }
        .onChangeCompat(of: controller.waveSpeed) { _, new in waveSpeedValue = WaveSpeed.fraction(fromByte: new) }
        .onChangeCompat(of: controller.dpi) { _, new in if new != 0 { dpiValue = Double(new) } }
        .onChangeCompat(of: controller.brightness) { _, new in brightnessValue = Double(new) }
        // A failed device write leaves the controller's values unchanged, so no value-driven
        // onChange fires — snap the optimistic slider state back to reality explicitly.
        .onChangeCompat(of: controller.lastWriteFailure) { _, _ in
            if controller.dpi != 0 { dpiValue = Double(controller.dpi) }
            brightnessValue = Double(controller.brightness)
            if let timeout = controller.sleepTimeout { sleepTimeoutValue = Double(timeout) }
            if let threshold = controller.lowBatteryThreshold { lowBatteryValue = Double(threshold) }
            waveSpeedValue = WaveSpeed.fraction(fromByte: controller.waveSpeed)
        }
        // A half-typed profile name shouldn't survive its row closing and reappear later.
        .onChangeCompat(of: expandedSections.contains(.profiles)) { _, open in
            if !open { isAddingProfile = false }
        }
        // …or when the row disappears instead of closing (a mouse without profiles).
        .onChangeCompat(of: controller.supportsProfiles) { _, supported in
            if !supported { isAddingProfile = false }
        }
        .onChangeCompat(of: controller.deviceKey) { _, _ in loadCustomDPI() } // reload/clamp per mouse
        .onChangeCompat(of: controller.deviceMaxDPI) { _, _ in loadCustomDPI() }
        .onChangeCompat(of: controller.sleepTimeout) { _, new in if let new { sleepTimeoutValue = Double(new) } }
        .onChangeCompat(of: controller.lowBatteryThreshold) { _, new in if let new { lowBatteryValue = Double(new) } }
    }

    /// The battery and DPI, or with no mouse, the card that says what to do.
    @ViewBuilder private var statusCards: some View {
        if noMouse {
            // A last reading is still worth showing (the snapshot is persisted, so most
            // returning users have one); the empty-state card still says what to do.
            if controller.lastBatterySnapshot != nil { batteryCard.opacity(0.55) }
            noMouseCard
        } else {
            // Battery stays readable (last-known) but dims when offline; its refresh button
            // stays active so you can retry.
            if controller.deviceHasBattery {
                batteryCard.opacity(controller.connected ? 1 : 0.55)
                    .holidayPeekSpot(.popover)
            }
            // Live mouse-config sections: dim AND disable while disconnected.
            dpiCard
                .disabled(!controller.connected)
                .opacity(controller.connected ? 1 : 0.45)
                .holidayPeekSpot(.popover)
        }
    }

    /// The mouse's settings rows. Dims with DPI, but its rows still open and close offline so
    /// the last-known settings stay readable; the controls inside them (and the Buttons page,
    /// which needs the mouse) are what's disabled.
    @ViewBuilder private var mouseSettings: some View {
        if !noMouse {
            settingsGroup
                .opacity(controller.connected ? 1 : 0.45)
        }
    }

    /// No mouse is known at all: never seen this session, or unplugged (which forgets its
    /// name). Not a sleeping or out-of-range one, which keeps its name and its dimmed
    /// controls. With no model to describe, those controls would be placeholders for a mouse
    /// that isn't there — every card disabled, the DPI chips showing defaults — so the page
    /// shows one card that says what to do, the way Control Center's Bluetooth module does
    /// with nothing paired.
    private var noMouse: Bool { controller.noMouseKnown }

    private var noMouseCard: some View {
        card {
            VStack(spacing: 8) {
                Image(systemName: "computermouse")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(controller.heldByAnotherApp ? HeldByAnotherApp.title
                     : needsPermission ? "MacRazer can't see your mouse yet" : "No Razer mouse found")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(controller.heldByAnotherApp ? HeldByAnotherApp.popoverDetail
                     : needsPermission
                     ? "It needs Input Monitoring permission to talk to the mouse."
                     : "Plug in the wireless dongle or a USB cable, or move the mouse to wake it.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if needsPermission {
                    Button {
                        AppDelegate.openInputMonitoringSettings()
                    } label: {
                        Label("Grant Input Monitoring…", systemImage: "lock.shield")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.razerGreenText)
                } else {
                    Button {
                        controller.refreshAll()
                    } label: {
                        Text(controller.isRefreshing ? "Looking…" : "Look Again")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(controller.isRefreshing)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    private var supportsBasiliskBluetooth: Bool {
        controller.deviceIsBluetooth
            && controller.deviceID.map(RazerDevices.supportsStageEditing(pid:)) == true
    }

    // MARK: Custom DPI (per-mouse, clamped to the model's max)

    /// nil while no device key is known — persisting then would land in a "default" slot
    /// shared by every mouse and never migrated to the real key once it resolves.
    private var customDPIKey: String? {
        controller.deviceKey.map { "customDPI-\($0)" }
    }

    /// The DPI slider's value goes to the mouse: at the end of a drag, or once scrolling stops.
    private func commitDPI(_ value: Double) {
        let v = Int(value)
        controller.setDPI(v)
        if !displayedStages.contains(v) { saveCustomDPI(v) } // remember the manual value
    }

    private func loadCustomDPI() {
        let stored = customDPIKey.flatMap { UserDefaults.standard.object(forKey: $0) as? Int }
            ?? min(8000, controller.deviceMaxDPI)
        let clamped = min(max(stored, 100), controller.deviceMaxDPI) // reset if it exceeds this mouse's max
        customDPI = clamped
        if clamped != stored, let key = customDPIKey { UserDefaults.standard.set(clamped, forKey: key) }
    }

    private func saveCustomDPI(_ value: Int) {
        customDPI = value
        if let key = customDPIKey { UserDefaults.standard.set(value, forKey: key) }
    }

    // MARK: Header

    private var headerCard: some View {
        card {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9).fill(Color.razerGreenBright.opacity(0.20))
                    if holiday.isFestive {
                        HolidayHeaderIcon().frame(width: 24, height: 24)
                    } else {
                        Image(nsImage: MenuBarIcon.mouseModel(pid: controller.deviceID, razerCutout: controller.deviceHasLighting, pointSize: 20))
                            .renderingMode(.template)
                            .resizable().scaledToFit()
                            .frame(width: 19, height: 19)
                            .foregroundStyle(Color.razerGreenBright)
                    }
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(controller.deviceName ?? controller.bluetoothMouse?.name
                         ?? controller.lastBatterySnapshot?.deviceName ?? "No mouse connected")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(headerSubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        if let ct = connectionType { connectionChip(ct) }
                    }
                    // Only where it helps: an unverified mouse. A verified one reaches the same
                    // test from the right-click menu, without the popover asking every time.
                    // The support card below says the same thing louder; once it's hidden or
                    // a report went out, this stays as the quiet way back.
                    if controller.connected && !controller.deviceSupported && supportCard == nil {
                        Button(action: onOpenDeviceTest) {
                            HStack(spacing: 3) {
                                Text("Help test it")
                                Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold))
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.razerGreenText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()
                Circle()
                    .fill(controller.connected ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(controller.connected ? "Connected" : "Not connected")
            }
        }
    }

    /// The mouse the support card is for, or nil when there's no card to show. Over Bluetooth
    /// only the card pointing at another link: the device test runs over the cable or dongle.
    private var supportCard: SupportPromptView.Card? {
        guard controller.connected, let pid = controller.deviceID, supportPrompt.showsCard(pid: pid) else { return nil }
        let card = SupportPromptView.card(pid: pid, retest: supportPrompt.isRetest(pid: pid), version: supportPrompt.version)
        return !controller.deviceIsBluetooth || card.otherLinksOnly ? card : nil
    }

    private func supportCardView(_ card: SupportPromptView.Card) -> some View {
        let pid = card.pid
        return
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checklist")
                    .foregroundStyle(Color.razerGreenText)
                    .font(.system(size: 14, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title).font(.system(size: 12, weight: .semibold))
                    Text(card.detail)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if card.otherLinksOnly {
                    // Nothing to run on this link: the card only points at another one. It
                    // gets no window each release, so the card has the lasting "no" itself.
                    Button("Don't Ask Again") { supportPrompt.markDeclined(pid: pid) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .help("Stop asking about this mouse's other connections.")
                    Button("Got It") { supportPrompt.hideCard(pid: pid) }
                        .buttonStyle(RazerProminentButtonStyle())
                        .controlSize(.small)
                        .help("Hide this card until the next update.")
                } else {
                    Button("Not Now") { supportPrompt.hideCard(pid: pid) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .help("Hide this card until the next update. \"Help test it\" stays under the mouse name.")
                    Button("Run the Test", action: onOpenDeviceTest)
                        .buttonStyle(RazerProminentButtonStyle())
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.razerGreenText.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.razerGreenText.opacity(0.28)))
    }

    private var headerSubtitle: String {
        let reconnecting: Bool = {
            if case .reconnecting = controller.bluetoothRecoveryState { return true }
            return false
        }()
        return PopoverStatus.headerSubtitle(connected: controller.connected, supported: controller.deviceSupported,
                                            listed: controller.deviceID.flatMap(RazerDevices.info(pid:)) != nil,
                                            reconnecting: reconnecting, onBluetooth: controller.bluetoothMouse != nil,
                                            deviceKnown: controller.deviceName != nil,
                                            held: controller.heldByAnotherApp)
    }

    /// The active control transport, shown as a small chip beside "Connected". Resolved from
    /// the registry — the PID identifies the link (wireless models enumerate under a
    /// different PID when cabled). The old `charging ⇒ wired` heuristic mislabeled every
    /// wired-only mouse as "2.4 GHz", since a wired mouse never reports charging.
    /// Bluetooth only reads "Connected" for models with Bluetooth control; any other Razer
    /// mouse on Bluetooth is surfaced separately (`bluetoothNotice`).
    private var connectionType: ConnectionChip? {
        guard controller.connected else { return nil }
        switch RazerDevices.connection(pid: controller.deviceID) {
        case .bluetooth:
            // Blue, the colour macOS and the mouse itself use for Bluetooth, so the link
            // reads at a glance as different from the green USB ones. A stronger fill than
            // theirs, or the blue is hard to read on the dark background.
            return ConnectionChip(symbol: "dot.radiowaves.left.and.right", label: RazerConnection.bluetooth.label,
                                  tint: .bluetoothBlue, fillOpacity: 0.3)
        case .wired:
            return ConnectionChip(symbol: "cable.connector", label: RazerConnection.wired.label)
        case .wirelessDongle:
            // `charging` implies a USB-C cable is attached, even though control still
            // flows through the dongle's PID.
            return controller.charging
                ? ConnectionChip(symbol: "cable.connector", label: RazerConnection.wired.label)
                : ConnectionChip(symbol: "antenna.radiowaves.left.and.right",
                                 label: RazerConnection.wirelessDongle.label)
        case nil:
            return ConnectionChip(symbol: "cable.connector", label: RazerConnection.unknownLabel)
        }
    }

    /// How a link's chip looks: green for the USB links, blue for Bluetooth.
    private struct ConnectionChip {
        let symbol: String
        let label: String
        var tint: Color = .razerGreenText
        var fillOpacity: Double = 0.15
    }

    private func connectionChip(_ ct: ConnectionChip) -> some View {
        HStack(spacing: 3) {
            Image(systemName: ct.symbol).font(.system(size: 8.5, weight: .bold))
            Text(ct.label).font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(ct.tint)
        .padding(.horizontal, 5).padding(.vertical, 1.5)
        .background(ct.tint.opacity(ct.fillOpacity), in: Capsule())
    }

    /// Shown when a Razer mouse is on Bluetooth but not under control: either a model with no
    /// Bluetooth control (switch modes), or a supported one MacRazer can't reach right now.
    private var bluetoothNoticeText: String {
        switch controller.bluetoothMouse {
        case .accessDenied(let name):
            return "\(name) can be controlled over Bluetooth, but MacRazer isn't allowed to use Bluetooth. Turn it on in System Settings → Privacy & Security → Bluetooth."
        case .connecting(let name):
            return "MacRazer couldn't reach \(name) over Bluetooth yet. It will keep trying."
        case .needsModeSwitch(let name):
            return "\(name) only reports battery, DPI and lighting over the 2.4 GHz dongle or USB-C, not over Bluetooth. Switch its mode to use MacRazer."
        case nil:
            return ""
        }
    }

    private var bluetoothNotice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .foregroundStyle(Color.batteryMid)
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text("Connected via Bluetooth").font(.system(size: 12, weight: .semibold))
                Text(bluetoothNoticeText)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.batteryMid.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
    }

    /// A slider's value, rounded to `step` counted from `lower`. `Slider(step:)` rounds the
    /// same way, but on macOS it also draws a tick mark per step and rebuilds them each time
    /// the main page appears: 999 on the Basilisk V4 Pro's DPI slider, which held up the way
    /// back from Configure Buttons.
    private func snapped(_ value: Binding<Double>, to step: Double, from lower: Double = 0) -> Binding<Double> {
        Binding(get: { value.wrappedValue },
                set: { value.wrappedValue = lower + (($0 - lower) / step).rounded() * step })
    }

    private var offlineNotice: PopoverStatus.Notice? {
        PopoverStatus.notice(connected: controller.connected, onBluetooth: controller.bluetoothMouse != nil,
                             held: controller.heldByAnotherApp, noMouse: noMouse)
    }

    private var heldByAnotherAppNotice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock")
                .foregroundStyle(Color.batteryMid)
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(HeldByAnotherApp.title).font(.system(size: 12, weight: .semibold))
                Text(HeldByAnotherApp.popoverDetail)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.batteryMid.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
    }

    // MARK: Profiles

    /// Quick-switch chips, shown when the Profiles row is expanded: a chip per saved profile
    /// (filled green when active) plus a "+" chip to save the current setup. Switching never
    /// needs a page navigation; only the rarely-needed rename/delete flow lives behind
    /// "Manage Profiles…". A mouse whose slots are its profiles lists and manages them right
    /// here instead (`SlotProfilesList`).
    private var profilesContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.usesSlotProfiles {
                // The mouse's slots are its profiles, listed and managed right here.
                SlotProfilesList(controller: controller)
            } else if controller.onboardSlotsUnread {
                // Its profiles live in the mouse; never offer app-side snapshots instead.
                Text("Couldn't read the profiles from the mouse. If they don't appear in a moment, reconnect the mouse.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if controller.profiles.isEmpty && !isAddingProfile {
                HStack(spacing: 8) {
                    Text("Save your current setup as a profile")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    addProfileChip
                }
            } else {
                // Wraps to new rows — a plain HStack overflows the fixed-width popover
                // once a handful of profiles exist.
                FlowLayout(spacing: 6) {
                    ForEach(controller.profiles) { profileChip($0) }
                    if !isAddingProfile { addProfileChip }
                }
            }
            if isAddingProfile, !controller.onboardSlotsUnread { addProfileField }
            if controller.profileApplyFailed, !controller.usesSlotProfiles, !controller.onboardSlotsUnread {
                Text("Couldn't apply that. The mouse isn't responding.")
                    .font(.system(size: 10.5)).foregroundStyle(Color.batteryLow)
            }
            if !controller.profiles.isEmpty, !controller.usesSlotProfiles, !controller.onboardSlotsUnread {
                Button("Manage Profiles…") { page = .profiles }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.razerGreenText)
            }
        }
    }

    private func profileChip(_ profile: MouseProfile) -> some View {
        let active = profile.id == controller.activeProfileID
        return Button {
            // Local effect/color state follows via the activeProfileID onChange once the
            // apply actually succeeds — nothing optimistic here.
            controller.applyProfile(profile, remapper: remapper)
        } label: {
            Text(profile.name)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .font(.system(size: 10.5, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? Color.onRazerGreen : Color.secondary)
        .frame(height: 24)
        .background(active ? Color.razerGreen : Color.primary.opacity(0.08), in: Capsule())
        .hoverHighlight(Capsule())
        .lineLimit(1)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// Default name that never collides with an existing profile (count+1 repeats after
    /// deletions).
    private var suggestedProfileName: String {
        let names = Set(controller.profiles.map(\.name))
        var i = controller.profiles.count + 1
        while names.contains("Profile \(i)") { i += 1 }
        return "Profile \(i)"
    }

    private var addProfileChip: some View {
        Button {
            newProfileName = suggestedProfileName
            isAddingProfile = true
        } label: {
            // The circle is part of the label, so the whole of it takes the click, not just
            // the glyph a plain button would otherwise hit-test.
            Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.razerGreenText)
                .frame(width: 24, height: 24)
                .background(Color.razerGreen.opacity(0.12), in: Circle())
                .overlay(Circle().stroke(Color.razerGreen.opacity(0.55), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // dpi == 0 = the first settings read hasn't landed yet; a snapshot taken now
        // would save a profile that later applies as 100 DPI.
        .disabled(controller.dpi == 0)
        .help(controller.dpi == 0 ? "Waiting for the mouse's current settings…" : "Save current setup as a profile")
    }

    private var addProfileField: some View {
        HStack(spacing: 6) {
            TextField("Profile name", text: $newProfileName, onCommit: saveNewProfile)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            Button("Save", action: saveNewProfile)
                .buttonStyle(RazerProminentButtonStyle())
                .controlSize(.small)
                .disabled(newProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel") { isAddingProfile = false }
                .buttonStyle(.plain)
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .transition(.opacity)
    }

    private func saveNewProfile() {
        let name = newProfileName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        controller.saveCurrentAsProfile(name: name, remapper: remapper)
        isAddingProfile = false
    }

    // MARK: Update notice

    private func updateCard(_ version: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Color.razerGreenText)
                    .font(.system(size: 14, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Update available").font(.system(size: 12, weight: .semibold))
                    Text("Version \(version) is out. You're on \(appVersion).")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                // No way out mid-install: dismissing wouldn't stop the swap, it would just
                // hide the only thing telling the user what's happening.
                if !updateChecker.isBusy {
                    Button {
                        updateChecker.dismiss(version)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .help("Skip this version")
                    .accessibilityLabel("Skip version \(version)")
                }
            }
            if let error = updateChecker.downloadError {
                Text(error).font(.system(size: 10.5)).foregroundStyle(Color.batteryLow)
            }
            // A row, not the notes. The main page is already at the height a menu bar
            // popover can use; the notes get their own page rather than competing with the
            // seven cards above them.
            if updateChecker.phase == .idle, !updateChecker.latestNotes.isEmpty {
                Button { page = .whatsNew } label: {
                    HStack(spacing: 6) {
                        Text("What's new in \(version)").font(.system(size: 11, weight: .medium))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(Color.razerGreenText)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            switch updateChecker.phase {
            case .idle: updateActionButton
            case .downloading(let fraction): updateProgress(fraction)
            case .installing: updateBusyLabel("Installing…")
            case .restarting: updateBusyLabel("Restarting…")
            case .needsRestart: updateNeedsRestart
            }
            // After a failed in-place install the manual route still works — offer it rather
            // than leaving "install it manually" as advice with no button attached.
            if updateChecker.downloadError != nil, !updateChecker.isBusy, updateChecker.canInstallInPlace {
                Button("Download the DMG instead") {
                    Task { await updateChecker.downloadAndOpenDMG() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Color.razerGreenText)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.razerGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
    }

    /// One click for the whole thing where that's possible; the old "fetch the DMG and let the
    /// user drag it across" wording where it isn't, so the button never promises a restart it
    /// can't deliver.
    private var updateActionButton: some View {
        Button {
            Task { await updateChecker.downloadAndInstall() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: updateChecker.canInstallInPlace ? "arrow.triangle.2.circlepath" : "arrow.down.to.line")
                Text(updateChecker.canInstallInPlace ? "Update & Restart" : "Download")
            }
            .font(.system(size: 11.5, weight: .medium))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
        }
        .buttonStyle(RazerProminentButtonStyle())
        .controlSize(.small)
    }

    /// The release notes, given the whole popover. Reached from the update card's one row.
    ///
    /// The empty fallback is unreachable today — the row that navigates here is gated on the
    /// same `latestNotes` — but it still renders the page rather than nothing, so a future
    /// call site can at worst produce a thin page with a working back button, never a blank
    /// dead end.
    private var whatsNewPage: some View {
        // Reached from either card, and they are about different releases: one waiting, one
        // already running. An update on offer wins, matching which card is showing.
        let pending = updateChecker.latestVersion
        return WhatsNewPage(version: pending ?? appVersion,
                            releases: pending != nil ? updateChecker.latestNotes
                                                     : updateChecker.installedNotes,
                            canInstallInPlace: updateChecker.canInstallInPlace,
                            // Nothing to install when the notes are about what's already
                            // running, so the page shows no button at all rather than one that
                            // would re-download the version you are reading about.
                            onBack: { page = .main },
                            onUpdate: pending == nil ? nil : {
                                page = .main
                                Task { await updateChecker.downloadAndInstall() }
                            })
            .frame(width: subPageWidth)
            .frame(maxWidth: .infinity)
    }

    /// Shown after the version changes, until dismissed.
    ///
    /// With automatic installs on there is no update card and never was one — this is the only
    /// place the app says a release happened. It is a row and a dismiss, because it is news
    /// rather than a decision.
    ///
    /// Takes no version: `justUpdatedTo` carries the *comparable* version, which is "0" for an
    /// unversioned dev build, and "Updated to 0" is not a sentence. It always describes the
    /// running build, so `appVersion` is both correct and the one worth showing.
    private var updatedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.razerGreenText)
                    .font(.system(size: 14, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Updated to \(appVersion)").font(.system(size: 12, weight: .semibold))
                    Text("You're on the latest version.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    updateChecker.dismissAnnouncement()
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            if !updateChecker.installedNotes.isEmpty {
                Button { page = .whatsNew } label: {
                    HStack(spacing: 6) {
                        Text("What's new in \(appVersion)").font(.system(size: 11, weight: .medium))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(Color.razerGreenText)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.razerGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
    }

    private func updateProgress(_ fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(.razerGreen)
            Text("Downloading… \(Int(fraction * 100))%")
                .font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    /// The update is on disk but the relaunch didn't take. Say so plainly and give the one
    /// action that finishes it — not the error-and-retry treatment a failed install gets.
    private var updateNeedsRestart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Update installed. Quit and reopen MacRazer to use it.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Quit MacRazer") { NSApplication.shared.terminate(nil) }
                .buttonStyle(RazerProminentButtonStyle())
                .controlSize(.small)
                .font(.system(size: 11.5, weight: .medium))
        }
    }

    private func updateBusyLabel(_ text: String) -> some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Battery hero

    private var batteryLevel: Double { Double(controller.batteryPercent ?? 0) / 100 }
    private var batteryColor: Color {
        // No reading yet (nil) is "unknown," not "critically low" — don't flash red before the
        // first successful poll completes.
        guard let pct = controller.batteryPercent else { return .secondary }
        return batteryLevelColor(forPercent: pct)
    }

    private var batteryCard: some View {
        card {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                batteryGauge
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: controller.batteryPercent.map { "\($0)" } ?? "—")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(controller.batteryPercent ?? 100 < Battery.lowThresholdPercent ? Color.batteryLow : .primary)
                        .contentTransition(.numericText())
                    Text("%").font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
                }
                Spacer()
                usageButton
                refreshButton
            }
            // State-coloured level bar.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(batteryColor)
                        // Candy cane in December, unless the colour is saying "getting low".
                        .holidayBarStripes((controller.batteryPercent ?? 0) >= Battery.midThresholdPercent)
                        .frame(width: max(6, geo.size.width * batteryLevel))
                        .animation(.easeInOut, value: batteryLevel)
                }
            }
            .frame(height: 6)
            // Offline and on screen, re-rendered every 30 s so the "· 2 min. ago" age keeps up:
            // nothing else republishes while the mouse is away. Otherwise no timer at all, so a
            // closed popover never wakes the app.
            if isShown && !controller.connected {
                TimelineView(.periodic(from: .now, by: 30)) { _ in batterySubtitleText }
            } else {
                batterySubtitleText
            }
            // With no mouse at all, `noMouseCard` below carries this button instead.
            if needsPermission && !noMouse {
                Button {
                    AppDelegate.openInputMonitoringSettings()
                } label: {
                    Label("Grant Input Monitoring…", systemImage: "lock.shield")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.razerGreenText)
            }
        }
        }
    }

    private var needsPermission: Bool {
        guard !controller.connected, let err = controller.lastError else { return false }
        return HIDDevice.errorLooksPermissionDenied(err)
    }

    /// Custom battery glyph whose fill is proportional to the exact charge level and
    /// coloured by state — so it visibly tracks the percentage (the SF Symbol only had 5 steps).
    private var batteryGauge: some View {
        let bodyW: CGFloat = 30, bodyH: CGFloat = 15, inset: CGFloat = 2.5
        let level = controller.batteryPercent == nil ? 0 : batteryLevel
        return HStack(spacing: 2) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.5)
                RoundedRectangle(cornerRadius: 2)
                    .fill(batteryColor)
                    .frame(width: max(2, (bodyW - inset * 2) * level), height: bodyH - inset * 2)
                    .padding(.leading, inset)
                    .animation(.easeInOut, value: level)
            }
            .frame(width: bodyW, height: bodyH)
            .overlay {
                if controller.charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 0.5)
                }
            }
            // Battery terminal nub.
            Capsule()
                .fill(Color.secondary.opacity(0.55))
                .frame(width: 2.5, height: 5.5)
        }
    }

    private var batterySubtitleText: some View {
        Text(batterySubtitle).font(.system(size: 11)).foregroundStyle(.secondary)
    }

    private var batterySubtitle: String {
        if !controller.connected {
            if let snapshot = controller.lastBatterySnapshot {
                let age = LastBatterySnapshot.relativeAgeFormatter.localizedString(for: snapshot.observedAt, relativeTo: Date())
                if snapshot.wasCharging { return "Last reading: \(snapshot.percent)% · charging · \(age)" }
                if let estimate = snapshot.shortEstimateText {
                    return "\(estimate) · \(age)"
                }
                return "Last reading: \(snapshot.percent)% · \(age) · no estimate yet"
            }
            switch controller.bluetoothMouse {
            case .needsModeSwitch: return "On Bluetooth. Use 2.4 GHz or USB-C"
            case .connecting: return "On Bluetooth. Connecting…"
            case .accessDenied: return "On Bluetooth. Needs Bluetooth access"
            case nil: break
            }
            if needsPermission { return "Needs Input Monitoring permission" }
            return "Disconnected. Wake the mouse and refresh"
        }
        if controller.charging { return "Charging" }
        if let est = controller.timeEstimate { return est }
        if controller.batteryPercent != nil { return "Estimating time remaining…" }
        return "Reading battery…"
    }

    private var usageButton: some View {
        Button { page = .usage } label: {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("View battery usage history")
        .accessibilityLabel("Battery usage history")
    }

    private var refreshButton: some View {
        Button {
            controller.refreshAll()
        } label: {
            ZStack {
                if controller.isRefreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .medium))
                }
            }
            .frame(width: 16, height: 16)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(controller.supportsPollRate ? "Refresh battery, DPI and polling rate (⌘R)" : "Refresh battery and DPI (⌘R)")
        .accessibilityLabel("Refresh")
        .disabled(controller.isRefreshing)
    }

    private var dpiCard: some View {
        Group {
            if controller.supportsDpiModes { dpiModesCard } else { presetDpiCard }
        }
    }

    // MARK: DPI modes (Single / Stages)

    /// The DPI card of a mouse with DPI modes: one value, or five stages with one active,
    /// held in the mouse's stage table so it looks and works the same on every link. The
    /// slider and the number edit the DPI in use: the single value, or the active stage.
    private var dpiModesCard: some View {
        let single = controller.dpiStages.count == 1
        return card {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel("DPI", "scope")
                Spacer()
                dpiValueField
            }
            Picker("", selection: Binding(
                get: { single },
                set: { setDpiMode(single: $0) }
            )) {
                Text("Single").tag(true)
                Text("Stages").tag(false)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .disabled(controller.dpiStages.isEmpty || controller.isUpdatingDpiStages)
            Slider(value: snapped($dpiValue, to: 50, from: 100), in: 100...Double(controller.deviceMaxDPI)) { editing in
                if !editing { setCurrentDPI(Int(dpiValue)) }
            }
            .tint(.razerGreen)
            .controlSize(.small)
            .disabled(controller.dpiStages.isEmpty)
            if !single && !controller.dpiStages.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(controller.dpiStages.enumerated()), id: \.offset) { index, value in
                        stageChip(value, index: index)
                    }
                }
            }
            if let dpiStageError {
                Text(dpiStageError).font(.system(size: 10.5)).foregroundStyle(Color.batteryLow)
            } else if let error = controller.dpiStagesError {
                Text(error).font(.system(size: 10.5)).foregroundStyle(Color.batteryLow)
            }
        }
        }
    }

    /// The DPI in use, which a click turns into a field for typing an exact value.
    private var dpiValueField: some View {
        Group {
            if editingDpiValue {
                TextField("DPI", text: $dpiStageDraft)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                    .focused($dpiStageFieldFocused)
                    .onSubmit { commitDpiValue() }
                    .onExitCommand { editingDpiValue = false }
                    .onAppear { dpiStageFieldFocused = true }
            } else {
                Button {
                    guard !controller.dpiStages.isEmpty else { return }
                    dpiStageError = nil
                    dpiStageDraft = String(Int(dpiValue))
                    editingDpiStage = nil
                    editingDpiValue = true
                } label: { Text(verbatim: "\(Int(dpiValue))") }
                .buttonStyle(.plain)
                .help("Click to type an exact DPI")
            }
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
        .onChangeCompat(of: dpiStageFieldFocused) { _, focused in if !focused { editingDpiValue = false } }
    }

    /// One stage: a click makes it active, Edit DPI in its menu changes its value.
    private func stageChip(_ value: Int, index: Int) -> some View {
        let active = controller.activeDpiStage == index
        let editing = editingDpiStage == index
        return Group {
            if editing {
                TextField("DPI", text: $dpiStageDraft)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .monospacedDigit()
                    .focused($dpiStageFieldFocused)
                    .onSubmit { commitStageValue(index: index) }
                    .onExitCommand { editingDpiStage = nil }
                    .onAppear { dpiStageFieldFocused = true }
            } else {
                Button {
                    guard !active else { return }
                    dpiValue = Double(value)
                    controller.setDPITable(controller.dpiStages, active: index)
                } label: {
                    Text(verbatim: "\(value)")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 10.5, weight: active ? .semibold : .regular).monospacedDigit())
        .foregroundStyle(active ? Color.onRazerGreen : Color.secondary)
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .background(active ? Color.razerGreen : Color.primary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 6))
        .hoverHighlight(RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            Button("Edit DPI") {
                dpiStageError = nil
                dpiStageDraft = String(value)
                editingDpiValue = false
                editingDpiStage = index
                dpiStageFieldFocused = true
            }
        }
        .help("Stage \(index + 1) · Right-click to edit")
        .accessibilityLabel(editing ? "Stage \(index + 1) DPI" : "\(value) DPI, stage \(index + 1)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .disabled(controller.isUpdatingDpiStages || (editingDpiStage != nil && !editing))
    }

    /// A typed DPI, or nil with the reason shown under the card.
    private func typedDPI() -> Int? {
        guard let value = Int(dpiStageDraft.trimmingCharacters(in: .whitespaces)),
              (100...controller.deviceMaxDPI).contains(value) else {
            dpiStageError = "DPI must be between 100 and \(controller.deviceMaxDPI)."
            return nil
        }
        dpiStageError = nil
        return value
    }

    private func commitDpiValue() {
        defer { editingDpiValue = false; dpiStageFieldFocused = false }
        guard let value = typedDPI() else { return }
        dpiValue = Double(value)
        setCurrentDPI(value)
    }

    private func commitStageValue(index: Int) {
        guard editingDpiStage == index else { return }
        defer { editingDpiStage = nil; dpiStageFieldFocused = false }
        guard let value = typedDPI(), controller.dpiStages.indices.contains(index),
              controller.dpiStages[index] != value else { return }
        var stages = controller.dpiStages
        stages[index] = value
        if index == controller.activeDpiStage { dpiValue = Double(value) }
        controller.setDPITable(stages, active: controller.activeDpiStage ?? 0)
    }

    /// The DPI in use becomes `value`: the single value, or the active stage's.
    private func setCurrentDPI(_ value: Int) {
        var stages = controller.dpiStages
        guard !stages.isEmpty else { return }
        let active = min(controller.activeDpiStage ?? 0, stages.count - 1)
        guard stages[active] != value else { return }
        stages[active] = value
        controller.setDPITable(stages, active: active)
    }

    /// Single keeps the DPI in use; Stages brings back the five stages this slot had,
    /// with the one nearest the current DPI active.
    private func setDpiMode(single: Bool) {
        let stages = controller.dpiStages
        guard !stages.isEmpty, single != (stages.count == 1) else { return }
        let current = stages[min(controller.activeDpiStage ?? 0, stages.count - 1)]
        if single {
            if let key = rememberedStagesKey { UserDefaults.standard.set(stages, forKey: key) }
            controller.setDPITable([current], active: 0)
        } else {
            let remembered = rememberedStagesKey.flatMap { UserDefaults.standard.array(forKey: $0) as? [Int] }
            let restored = (remembered?.count == RazerCommands.maxDPIStages ? remembered! : defaultStages)
                .map { min($0, controller.deviceMaxDPI) }
            let nearest = restored.indices.min { abs(restored[$0] - current) < abs(restored[$1] - current) } ?? 0
            dpiValue = Double(restored[nearest])
            controller.setDPITable(restored, active: nearest)
        }
    }

    /// Where the five stages wait while a slot is in Single mode, which holds only one.
    private var rememberedStagesKey: String? {
        guard let key = controller.deviceKey else { return nil }
        return "dpiStages-\(key)-slot\(controller.activeOnboardSlot ?? 1)"
    }

    private var presetDpiCard: some View {
        card {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel("DPI", "scope")
                Spacer()
                if controller.supportsDpiStageEditing { editStagesButton }
                Text(verbatim: "\(Int(dpiValue))")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
            }
            if controller.supportsFreeDPI {
                Slider(value: $dpiValue, in: 100...Double(controller.deviceMaxDPI), step: 50) { editing in
                    if !editing { commitDPI(dpiValue) }
                }
                .tint(.razerGreen)
                .controlSize(.small)
                .holidaySliderStripes((dpiValue - 100) / max(1, Double(controller.deviceMaxDPI) - 100))
                .scrollAdjusts($dpiValue, in: 100...Double(controller.deviceMaxDPI), snap: 50, onCommit: commitDPI)
            }
            HStack(spacing: 6) {
                ForEach(Array(displayedStages.enumerated()), id: \.offset) { index, value in
                    dpiChip(value, index: index)
                }
                if controller.supportsFreeDPI && !inStageEditMode { customChip }
            }
            // Edit mode frames the stage row in green, so it's clear the chips edit now.
            .padding(inStageEditMode ? 5 : 0)
            .background {
                if inStageEditMode {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(Color.razerGreen.opacity(0.08))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.razerGreen, lineWidth: 1.5))
                }
            }
            // Errors first: a write the mouse didn't keep must show even in Edit mode.
            if !controller.supportsDPIWrites {
                // A disabled chip shows no tooltip, so the reason is spelled out here.
                Text("Switch stages with the mouse's DPI button. Changing them over Bluetooth isn't tested on this mouse yet.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let dpiStageError {
                Text(dpiStageError).font(.system(size: 10.5)).foregroundStyle(Color.batteryLow)
            } else if let error = controller.dpiStagesError {
                Text(error).font(.system(size: 10.5)).foregroundStyle(Color.batteryLow)
            } else if inStageEditMode || editingDpiStage != nil {
                Text(editingDpiStage.map { stageRangeHint(index: $0) }
                     ?? "Click a stage to change its DPI. Press Return to save it.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        // Esc can close the popover before the field sees it: leave nothing half-edited for
        // the next time it opens.
        .onDisappear { cancelDpiStageEdit(); editingDpiStages = false }
        .onChangeCompat(of: controller.isUpdatingDpiStages) { _, updating in
            if !updating { openPendingDpiStageEdit() }
        }
        }
    }

    /// Turns the DPI card's Edit mode on and off. Shown only where stages can be written.
    private var editStagesButton: some View {
        Button {
            guard editingDpiStages else { return editingDpiStages = true }
            // Done keeps a changed field: save it, and stay in Edit mode if it's out of range.
            if let open = editingDpiStage, dpiStageDraft != dpiStageOriginal {
                commitDpiStage(index: open)
                guard editingDpiStage == nil else { return }
            }
            cancelDpiStageEdit()
            editingDpiStages = false
        } label: {
            Label(editingDpiStages ? "Done" : "Edit", systemImage: editingDpiStages ? "checkmark" : "pencil")
                .font(.system(size: 10.5, weight: .medium))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color.razerGreenText)
        .help(editingDpiStages ? "Stop editing the DPI stages" : "Change the DPI of each stage on the mouse")
        .disabled(controller.isUpdatingDpiStages)
    }

    /// The values a stage may take: above the stage before it and below the stage after it,
    /// 50 apart like the slider, within the mouse's range. A stage hemmed in by neighbours
    /// closer than that can only keep the value it has.
    nonisolated static func stageRange(stages: [Int], index: Int, maxDPI: Int) -> ClosedRange<Int> {
        guard stages.indices.contains(index) else { return 100...maxDPI }
        let value = stages[index]
        // A neighbour only bounds the stage when the table is in order around it: a table set
        // elsewhere in another order would otherwise lock the stage to its own value.
        let before = index > 0 ? stages[index - 1] : nil
        let after = index < stages.count - 1 ? stages[index + 1] : nil
        let low = before.flatMap { $0 < value ? $0 + 50 : nil } ?? 100
        let high = after.flatMap { $0 > value ? $0 - 50 : nil } ?? maxDPI
        return low <= high ? low...high : value...value
    }

    /// Keeps a typed stage value to digits, at most as many as the mouse's max DPI has.
    nonisolated static func digitsOnly(_ text: String, maxDPI: Int) -> String {
        String(text.filter(\.isASCII).filter(\.isNumber).prefix(String(maxDPI).count))
    }

    private func stageRangeHint(index: Int) -> String {
        let range = Self.stageRange(stages: controller.dpiStages, index: index, maxDPI: controller.deviceMaxDPI)
        guard range.lowerBound < range.upperBound else {
            return "The stages next to stage \(index + 1) leave it no room. Change one of them first."
        }
        return "Stage \(index + 1) can be \(range.lowerBound) to \(range.upperBound). Return saves, Esc cancels."
    }

    /// A fixed-preset DPI chip.
    private func dpiChip(_ value: Int, index: Int) -> some View {
        let activeStageIndex = controller.activeDpiStage.flatMap { stage in
            displayedStages.indices.contains(stage) && displayedStages[stage] == Int(dpiValue) ? stage : nil
        }
        let active = activeStageIndex.map { $0 == index } ?? (Int(dpiValue) == value)
        let accent = DPIStageAccent.forStage(at: index)
        let editing = editingDpiStage == index
        return Group {
            if editing {
                TextField("DPI", text: $dpiStageDraft)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .monospacedDigit()
                    .focused($dpiStageFieldFocused)
                    .onChangeCompat(of: dpiStageDraft) { _, text in
                        let digits = Self.digitsOnly(text, maxDPI: controller.deviceMaxDPI)
                        if digits != text { dpiStageDraft = digits }
                        dpiStageError = nil
                    }
                    .onSubmit { commitDpiStage(index: index) }
                    .onExitCommand { cancelDpiStageEdit() }
                    .onAppear { dpiStageFieldFocused = true }
            } else {
                Button {
                    if inStageEditMode { return beginDpiStageEdit(index: index, value: value) }
                    dpiValue = Double(value)
                    controller.selectDPIStage(index, value: value)
                } label: {
                    // Fill the chip so the whole hover-highlighted area is clickable.
                    Text(verbatim: "\(value)")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 10.5, weight: active ? .semibold : .regular).monospacedDigit())
        // The active stage is a solid fill like every other selected chip; the rest keep the
        // neutral chip and readable secondary text, with the stage hue only as an outline.
        .foregroundStyle(active ? accent.onColor : Color.secondary)
        .frame(maxWidth: .infinity)
        .frame(height: ChipMetrics.height)
        .background(active ? accent.color : Color.primary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            if inStageEditMode {
                // Edit mode: a dashed outline on every chip says each one opens an editor.
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(editing ? Color.razerGreen : accent.color,
                                  style: StrokeStyle(lineWidth: editing ? 2 : 1.5, dash: editing ? [] : [4, 2]))
            } else if !active {
                RoundedRectangle(cornerRadius: 6).strokeBorder(accent.color.opacity(0.7), lineWidth: 1)
            }
        }
        .hoverHighlight(RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            if controller.supportsDpiStageEditing {
                Button("Edit DPI") { beginDpiStageEdit(index: index, value: value) }
            }
        }
        .help(inStageEditMode ? "Stage \(index + 1) · Click to change its DPI"
              : controller.supportsDpiStageEditing ? "Stage \(index + 1) · Right-click or use Edit to change it"
              : "Stage \(index + 1)")
        .accessibilityLabel(editing ? "Stage \(index + 1) DPI" : DPIStageAccent.accessibilityLabel(
            value: value, stageIndex: index))
        .accessibilityAddTraits(active ? .isSelected : [])
        // In Edit mode another chip stays clickable while a field is open: it moves the editor.
        .disabled(controller.isUpdatingDpiStages || !controller.supportsDPIWrites
                  || (editingDpiStage != nil && !editing && !inStageEditMode))
    }

    private func beginDpiStageEdit(index: Int, value: Int) {
        guard controller.supportsDpiStageEditing, !controller.isUpdatingDpiStages else { return }
        if let open = editingDpiStage, open != index, dpiStageDraft != dpiStageOriginal {
            // The open field was changed: save it first, then open this one when that's done.
            commitDpiStage(index: open)
            guard editingDpiStage == nil else { return } // out of range: stay on it
            if controller.isUpdatingDpiStages { pendingDpiStageEdit = index; return }
        }
        dpiStageError = nil
        dpiStageDraft = String(value)
        dpiStageOriginal = dpiStageDraft
        editingDpiStage = index
        dpiStageFieldFocused = true
    }

    /// Opens the editor a click asked for while the previous stage was saving.
    private func openPendingDpiStageEdit() {
        guard let index = pendingDpiStageEdit, !controller.isUpdatingDpiStages else { return }
        pendingDpiStageEdit = nil
        guard inStageEditMode, displayedStages.indices.contains(index) else { return }
        beginDpiStageEdit(index: index, value: displayedStages[index])
    }

    private func cancelDpiStageEdit() {
        pendingDpiStageEdit = nil
        editingDpiStage = nil
        dpiStageFieldFocused = false
        dpiStageError = nil
    }

    private func commitDpiStage(index: Int) {
        guard editingDpiStage == index else { return }
        let range = Self.stageRange(stages: controller.dpiStages, index: index, maxDPI: controller.deviceMaxDPI)
        guard let value = Int(dpiStageDraft), range.contains(value) else {
            // Keep the field open so the number can be fixed, with the range that fits.
            dpiStageError = range.lowerBound < range.upperBound
                ? "Stage \(index + 1) must be between \(range.lowerBound) and \(range.upperBound)."
                : "The stages next to stage \(index + 1) leave it no room. Change one of them first."
            return
        }
        defer { editingDpiStage = nil; dpiStageFieldFocused = false }
        guard controller.dpiStages.indices.contains(index), controller.dpiStages[index] != value else { return }
        dpiStageError = nil
        controller.setDPIStageValue(value, at: index)
    }

    @State private var sleepTimeoutValue: Double = 300
    @State private var lowBatteryValue: Double = 33

    /// The Power Management row's expanded content: the sleep timer, then the
    /// mouse's low-battery threshold. The row shows the first of the two.
    private var powerManagementContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.supportsSleepTimeout { sleepTimeoutControls }
            if controller.lowBatteryThreshold != nil { lowBatteryControls }
        }
    }

    /// Where the mouse goes into its own low-battery mode, 5% to 50%; the factory 33% is in
    /// the presets.
    private var lowBatteryControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "battery.25").font(.system(size: 10)).foregroundStyle(.secondary)
                Text("Low battery at").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(lowBatteryValue))%").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: snapped($lowBatteryValue, to: 1, from: 5), in: 5...50) { editing in
                if !editing { controller.setLowBatteryThreshold(Int(lowBatteryValue)) }
            }
            .tint(.razerGreen)
            .controlSize(.small)
            HStack(spacing: 5) {
                ForEach([5, 10, 20, 33, 50], id: \.self) { value in
                    Button {
                        lowBatteryValue = Double(value)
                        controller.setLowBatteryThreshold(value)
                    } label: {
                        Text("\(value)%")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: Int(lowBatteryValue) == value ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(Int(lowBatteryValue) == value ? Color.onRazerGreen : Color.secondary)
                    .frame(maxWidth: .infinity).frame(height: 23)
                    .background(Int(lowBatteryValue) == value ? Color.razerGreen : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .hoverHighlight(RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Low battery at \(value)%")
                }
            }
        }
        .help("The battery level at which the mouse goes into its own low-battery mode. Saved in the mouse.")
    }

    private var lowBatterySummary: String {
        controller.lowBatteryThreshold == nil ? "…" : "Low at \(Int(lowBatteryValue))%"
    }

    private var sleepTimeoutControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "moon.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                Slider(value: snapped($sleepTimeoutValue, to: 15, from: 60), in: 60...900) { editing in
                    if !editing { controller.setSleepTimeout(Int(sleepTimeoutValue)) }
                }
                .tint(.razerGreen)
                .controlSize(.small)
                .holidaySliderStripes((sleepTimeoutValue - 60) / 840)
                .scrollAdjusts($sleepTimeoutValue, in: 60...900, snap: 15) { controller.setSleepTimeout(Int($0)) }
            }
            .disabled(controller.sleepTimeout == nil)
            ChipPicker(label: "Sleep after", values: [60, 120, 300, 600, 900],
                       // The slider's value, so the row agrees with itself; nothing before the
                       // mouse has reported one.
                       selection: controller.sleepTimeout == nil ? nil : Int(sleepTimeoutValue),
                       title: { formatSleepTimeout($0, compact: true) },
                       spokenTitle: { "Sleep after \(formatSleepTimeout($0))" }) { value in
                sleepTimeoutValue = Double(value)
                controller.setSleepTimeout(value)
            }
            .disabled(controller.sleepTimeout == nil)
            if let error = controller.sleepTimeoutError {
                Text(error).font(.system(size: 10.5)).foregroundStyle(Color.batteryLow)
            }
        }
    }

    /// Nothing to show until the mouse has reported its value: the slider's starting position
    /// is a placeholder, not the mouse's setting.
    ///
    /// A failed write turns the value red (see the row) rather than replacing it: the mouse's
    /// last confirmed timeout is still the useful thing to show, and the error itself is in
    /// the expanded controls.
    private var sleepTimeoutSummary: String {
        controller.sleepTimeout == nil ? "…" : formatSleepTimeout(Int(sleepTimeoutValue))
    }

    /// "5 min" or "4 min 45 s", the way System Settings words its sleep timers, instead of
    /// "5m 00s". `compact` is for the preset chips, five to a row: "5m".
    private func formatSleepTimeout(_ seconds: Int, compact: Bool = false) -> String {
        let minutes = seconds / 60, rest = seconds % 60
        if compact { return rest == 0 ? "\(minutes)m" : "\(minutes)m\(rest)s" }
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }

    /// The custom DPI chip — shows the saved manual value, green outline to mark it as the
    /// custom slot, filled green when the current DPI is a custom (non-preset) value.
    private var customChip: some View {
        let active = !displayedStages.contains(Int(dpiValue))
        return Button {
            dpiValue = Double(customDPI)
            controller.setDPI(customDPI)
        } label: {
            Text(verbatim: "\(active ? Int(dpiValue) : customDPI)")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.system(size: 10.5, weight: active ? .semibold : .regular).monospacedDigit())
        .foregroundStyle(active ? Color.onRazerGreen : Color.razerGreenText)
        .frame(maxWidth: .infinity)
        .frame(height: ChipMetrics.height)
        .background(active ? Color.razerGreen : Color.razerGreen.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(active ? Color.clear : Color.razerGreen.opacity(0.55), lineWidth: 1))
        .hoverHighlight(RoundedRectangle(cornerRadius: 6))
        .help("Your custom DPI. Set it with the slider.")
        .accessibilityLabel("Custom, \(active ? Int(dpiValue) : customDPI) DPI")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// The Polling rate row's expanded content; the row itself shows the current rate.
    private var pollContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChipPicker(label: "Polling rate", values: pollRates, selection: displayedPollRate,
                       title: Self.pollChipTitle, spokenTitle: { "\($0) Hz" }) { controller.setPollRate($0) }

            if let tip = pollRateTip(displayedPollRate) {
                Text(tip)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsPollRateBatteryHint {
                Label("1000 Hz uses the most battery. 500 Hz feels about the same "
                      + "for everyday use.", systemImage: "leaf")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    /// The mouse reports 0 when it hasn't answered yet; the card shows that as 1000, the
    /// firmware default, and so does everything that reads it here.
    private var displayedPollRate: Int { controller.pollRate == 0 ? 1000 : controller.pollRate }

    /// A chip's text: "8K" for 8000 Hz and up from 2000, so seven chips still fit the row.
    nonisolated static func pollChipTitle(_ hz: Int) -> String {
        hz >= 2000 && hz % 1000 == 0 ? "\(hz / 1000)K" : "\(hz)"
    }

    /// What the selected rate is good for. The battery trade-off is only mentioned for a
    /// mouse that has one: on a wired mouse it's a promise about nothing.
    private func pollRateTip(_ hz: Int) -> String? {
        let battery = controller.deviceHasBattery
        switch hz {
        case 2000, 4000, 8000:
            return battery ? "HyperPolling: the quickest response, best on a high refresh rate display. "
                             + "Uses the battery much faster, and more CPU."
                           : "HyperPolling: the quickest response, best on a high refresh rate display. Uses more CPU."
        case 1000: return "Smoothest and quickest to respond. Best for gaming."
        case 250: return battery ? "Easy on the battery, and smoother than 125 Hz."
                                 : "Smoother than 125 Hz, but less than 500 Hz."
        case 500: return battery ? "Smooth for everyday work, and easier on the battery."
                                 : "Smooth for everyday work."
        case 125: return battery ? "Lasts longest on a charge. The pointer can feel less smooth, "
                                    + "especially on high refresh rate displays."
                                 : "The pointer can feel less smooth, especially on high "
                                    + "refresh rate displays."
        default: return nil
        }
    }

    /// Same conditions as the lighting hint: a battery mouse, not charging. Reads the raw
    /// `controller.pollRate`, not `displayedPollRate`: 0 means the rate hasn't been read yet,
    /// and advising a switch to 500 Hz on a mouse that may already be there reads as broken.
    private var showsPollRateBatteryHint: Bool {
        controller.deviceHasBattery && !controller.charging && controller.pollRate == 1000
    }

    /// The Lighting row's expanded content; the row itself shows the effect and brightness.
    private var lightingContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Which part of the mouse the controls below change, on mice lit zone by zone.
            if !controller.lightingZones.isEmpty {
                Picker("", selection: Binding(get: { controller.selectedLightingZone },
                                              set: { controller.selectLightingZone($0) })) {
                    Text("All").tag(LightingZone?.none)
                    ForEach(controller.lightingZones) { Text($0.name).tag(LightingZone?.some($0)) }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
            }
            if controller.lightHasBrightness {
                BrightnessSlider(value: $brightnessValue) { controller.setBrightness($0) }
            }
            // Bound straight to the controller: setEffect publishes only on a successful
            // device write, so a failed change snaps the picker back by itself — no local
            // state, no suppression flags.
            if controller.supportsLightingEffects {
                ChipPicker(label: "Lighting effect", values: controller.availableEffects,
                           selection: controller.effect, title: { $0.rawValue }) { controller.setEffect($0) }
                if controller.effect == .wave {
                    WaveSpeedSlider(value: $waveSpeedValue) { controller.setWaveSpeed(WaveSpeed.byte(fromFraction: $0)) }
                        .transition(.opacity)
                }
            }

            if controller.lightHasFixedColor {
                Text("This mouse's light has one colour of its own, so only its brightness changes.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if controller.effect.usesColor || !controller.supportsLightingEffects {
                HStack(spacing: 7) {
                    ForEach(lightingSwatches.indices, id: \.self) { i in
                        let sw = lightingSwatches[i]
                        SwatchButton(color: sw.color, name: sw.name, selected: sw.color.rgb == color.rgb) {
                            controller.setColor(sw.color.rgb)
                        }
                    }
                    CustomColorWell {
                        colorTarget = .mouse
                        page = .color
                    }
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }

            if showsLightingBatteryHint {
                Label("Bright lighting drains the battery faster. Around \(Battery.lightingHintBrightnessPercent)% "
                      + "or lower lasts noticeably longer.", systemImage: "leaf")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
    }

    /// What the collapsed Lighting row says: the effect and brightness, or just the brightness
    /// where effects can't be read (Bluetooth), or "Off".
    private var lightingSummary: String {
        // 0% draws nothing whatever the effect, the same rule `showsLightingBatteryHint` uses.
        if Int(brightnessValue) == 0 { return "Off" }
        if !controller.supportsLightingEffects { return "\(Int(brightnessValue))%" }
        // All zones selected but lit differently: no one effect describes them.
        if controller.selectedLightingZone == nil, !controller.zonesMatch { return "Per zone" }
        if controller.effect == .off { return "Off" }
        if !controller.lightHasBrightness { return controller.effect.rawValue }
        return "\(controller.effect.rawValue) · \(Int(brightnessValue))%"
    }

    /// Reads the local slider value, not `controller.brightness`, so the hint tracks the
    /// thumb while it's dragged rather than appearing only after the write lands. Skipped
    /// while charging (the drain doesn't matter then) and with lighting off (0% or `.off`
    /// both mean the LEDs draw nothing, whatever the slider says).
    private var showsLightingBatteryHint: Bool {
        // Bluetooth can't set or read an effect, only a colour, so `effect` there is left
        // over from USB and says nothing about whether the lights are on.
        controller.deviceHasBattery && !controller.charging && controller.lightHasBrightness
            && (controller.effect != .off || !controller.supportsLightingEffects)
            && Int(brightnessValue) > Battery.lightingHintBrightnessPercent
    }

    // MARK: Accessories

    /// Razer keyboards and mousepads plugged in next to the mouse, a card each. Not tied to
    /// the mouse: they show, and work, with the mouse asleep or unplugged.
    ///
    /// The cards sit in a recessed tray, a shade darker than the popover with a hairline
    /// edge, so they read as a group of their own rather than more of the mouse's cards.
    @ViewBuilder private var accessoriesSection: some View {
        let devices = accessories.available
        if !devices.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Other Razer devices")
                        .font(.system(size: 10.5, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.secondary)
                    Text("\(devices.count)")
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .background(Color.primary.opacity(0.10), in: Capsule())
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 4)
                .padding(.top, 2)
                .accessibilityElement(children: .combine)
                ForEach(devices) { accessory in
                    // Not a one-colour light: there'd be a colour to follow that nobody can set.
                    AccessoryCard(accessory: accessory, hasMouse: !noMouse && !controller.lightHasFixedColor,
                                  mouseGlow: mouseGlow,
                                  // A lone accessory starts open: there's nothing else to see.
                                  startsOpen: devices.count == 1,
                                  onTest: { onTestAccessory(accessory) }) {
                        colorTarget = .accessory(accessory.id)
                        accessoryColor = accessory.lighting.color.swiftUIColor
                        page = .color
                    }
                }
            }
            .padding(8)
            .background(Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
                        in: RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
        }
    }

    /// What the mouse's light shows, for an accessory following it. Over Bluetooth the
    /// effect can't be set, so it's the colour.
    private var mouseGlow: AccessoryIcon.Glow {
        if Int(brightnessValue) == 0 { return .unlit }
        if !controller.supportsLightingEffects { return .color(controller.lightingColor.swiftUIColor) }
        return AccessoryIcon.Glow(effect: controller.effect, color: controller.lightingColor.swiftUIColor)
    }

    // MARK: Grouped settings

    /// The settings below DPI, each a compact card of its own, the way Control Center lists
    /// its modules. A row shows its current value; the settings rows expand in place to
    /// their controls, each independently of the others, and Buttons opens its page. Which
    /// sections are open is remembered across showings.
    private enum DisclosureSection: String, CaseIterable { case polling, lighting, power, profiles }
    private enum GroupRow: Hashable { case section(DisclosureSection), buttons }
    /// The open sections, comma-separated: `@AppStorage` can't hold a set.
    @AppStorage("popoverExpandedSections") private var expandedSectionsRaw = ""
    private var expandedSections: Set<DisclosureSection> {
        Set(expandedSectionsRaw.split(separator: ",").compactMap { DisclosureSection(rawValue: String($0)) })
    }

    private func toggle(_ section: DisclosureSection) {
        var open = expandedSections
        if open.contains(section) { open.remove(section) } else { open.insert(section) }
        // Written in declaration order so the stored string is stable.
        expandedSectionsRaw = DisclosureSection.allCases.filter { open.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    /// Rows in display order, skipping what this mouse can't do. Profiles come last: they
    /// bundle the rows above them (plus remaps) into presets.
    private var groupRows: [GroupRow] {
        var rows: [GroupRow] = []
        if controller.supportsPollRate { rows.append(.section(.polling)) }
        if controller.deviceHasLighting { rows.append(.section(.lighting)) } // none on e.g. the Atheris
        if controller.supportsSleepTimeout || controller.lowBatteryThreshold != nil { rows.append(.section(.power)) }
        rows.append(.buttons)
        if controller.supportsProfiles { rows.append(.section(.profiles)) }
        return rows
    }

    private var settingsGroup: some View {
        let rows = groupRows
        // Same 10 pt rhythm as the cards above, so each section reads as its own card.
        return VStack(spacing: 10) {
            // Keyed by row, not position, so a row appearing or vanishing (another mouse, the
            // poll rate turning out to be supported) doesn't shift the others' identity.
            ForEach(rows, id: \.self) { row in
                // Each row is its own card, open or closed, rather than one card split by
                // separators: an open section's controls stay clearly inside their row.
                cardSurface(Group {
                    switch row {
                    case .section(.polling):
                        disclosureRow(.polling, title: "Polling rate", symbol: "timer", tint: .blue,
                                      value: "\(displayedPollRate) Hz") { pollContent }
                    case .section(.lighting):
                        disclosureRow(.lighting, title: "Lighting", symbol: "light.max", tint: .orange,
                                      value: lightingSummary) { lightingContent }
                    case .section(.power):
                        disclosureRow(.power, title: "Power Management", symbol: "moon.zzz", tint: .indigo,
                                      value: controller.supportsSleepTimeout ? sleepTimeoutSummary : lowBatterySummary,
                                      valueColor: controller.sleepTimeoutError == nil ? .secondary : .batteryLow) {
                            powerManagementContent
                        }
                    case .section(.profiles):
                        disclosureRow(.profiles, title: "Profiles", symbol: CompatSymbol.profiles,
                                      tint: .purple, value: profilesSummary,
                                      valueColor: controller.profileApplyFailed ? .batteryLow : .secondary) {
                            profilesContent
                        }
                    case .buttons:
                        Button { page = .buttons } label: {
                            groupRowLabel(title: "Buttons", symbol: "keyboard", tint: .razerGreenText,
                                          value: buttonsSummary,
                                          valueColor: buttonsNeedAccess ? .batteryMid : .secondary,
                                          expanded: false)
                        }
                        .buttonStyle(.plain)
                        .disabled(!controller.connected)
                        .accessibilityLabel("Configure Buttons")
                        .accessibilityValue(buttonsSummary)
                    }
                }
                .frame(maxWidth: .infinity))
                .holidayPeekSpot(.popover)
            }
        }
    }

    private func disclosureRow<Content: View>(_ section: DisclosureSection, title: String, symbol: String,
                                              tint: Color, value: String, valueColor: Color = .secondary,
                                              @ViewBuilder content: () -> Content) -> some View {
        let expanded = expandedSections.contains(section)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { toggle(section) }
            } label: {
                groupRowLabel(title: title, symbol: symbol, tint: tint, value: value,
                              valueColor: valueColor, expanded: expanded)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityHint(expanded ? "Collapses the \(title) settings" : "Shows the \(title) settings")
            if expanded {
                content()
                    .disabled(!controller.connected)
                    .padding(.horizontal, 12)
                    // Clear of the header, so a still-highlighted header doesn't sit right on
                    // top of the controls it opened.
                    .padding(.top, 6)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
    }

    /// One row of the group: a tinted icon, the name, the current value and a chevron that
    /// turns down while the row is expanded.
    private func groupRowLabel(title: String, symbol: String, tint: Color, value: String,
                               valueColor: Color, expanded: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(tint.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
            Text(title).font(.system(size: 12, weight: .medium))
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 11.5)).monospacedDigit()
                .foregroundStyle(valueColor)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
        }
        // The hover wash is an inset rounded shape, like a menu item's or a Control Center
        // row's, rather than an edge-to-edge band: a full-width band ran past the inset
        // separators and read as unfinished. Same 12 × 9 overall padding as before.
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .hoverHighlight(RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    /// Saved remaps do nothing without Accessibility access and the event tap, so the row
    /// says so instead of counting them.
    private var buttonsNeedAccess: Bool {
        !remapper.remappingPermissionsGranted && !remapper.mappings.values.filter { $0 != .passthrough }.isEmpty
    }

    private var buttonsSummary: String {
        if buttonsNeedAccess { return "Needs access" }
        // Resetting a button to "Default" stores `.passthrough` rather than removing it.
        let count = remapper.mappings.values.filter { $0 != .passthrough }.count
        return count == 0 ? "" : "\(count) remapped"
    }

    private var profilesSummary: String {
        // A failed apply turns this red (see the row) rather than replacing it, so the row
        // still says which profile is actually active; the error text is in the expanded
        // section.
        if controller.profiles.isEmpty { return "None saved" }
        return controller.profiles.first { $0.id == controller.activeProfileID }?.name ?? "None active"
    }

    // MARK: Footer

    private var appVersion: String { AppInfo.displayVersion }

    private var footer: some View {
        HStack(spacing: 4) {
            Link(destination: ProjectLinks.site) {
                Text(verbatim: "v\(appVersion)")
                    .font(.system(size: 11))
                    // Nothing at rest marks it as a link — the footer should stay quiet — so
                    // hover has to carry the whole affordance: colour and underline together,
                    // since colour alone is easy to miss at 11pt in tertiary grey.
                    .foregroundStyle(versionHovered ? AnyShapeStyle(Color.razerGreenText) : AnyShapeStyle(.tertiary))
                    .underline(versionHovered)
            }
            .buttonStyle(.plain)
            .onHover { versionHovered = $0 }
            .help("Open the MacRazer website")
            Text(verbatim: "· unofficial").font(.system(size: 11)).foregroundStyle(.tertiary)
            Spacer()
            // One quiet icon, never a banner: the popover is where people spend their time,
            // and anything louder here would read as nagging.
            Link(destination: ProjectLinks.tip) {
                Image(systemName: tipHovered ? "heart.fill" : "heart")
                    .font(.system(size: 12.5))
                    .foregroundStyle(tipHovered ? AnyShapeStyle(Color.razerGreenText) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { tipHovered = $0 }
            .help("Leave a tip: MacRazer is free and built in spare time")
            .accessibilityLabel("Leave a tip")
            .padding(.trailing, 8)
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5))
                    // Same hover treatment as the version link beside it — a footer this
                    // quiet needs the cue, and two different ones would be noise.
                    .foregroundStyle(gearHovered ? AnyShapeStyle(Color.razerGreenText) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { gearHovered = $0 }
            .help("MacRazer settings (⌘,)")
            .accessibilityLabel("Settings")
            // The same shortcut as the right-click menu's "Settings…", and every Mac app's.
            .keyboardShortcut(",")
            .padding(.trailing, 6)
            Button("Quit") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

extension Color {
    /// Convert to an 8-bit RGB triple for the device.
    var rgb: RGB {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .red
        return RGB(
            r: UInt8((ns.redComponent * 255).rounded()),
            g: UInt8((ns.greenComponent * 255).rounded()),
            b: UInt8((ns.blueComponent * 255).rounded())
        )
    }
}

extension RGB {
    /// The device triple as a SwiftUI color (inverse of `Color.rgb`).
    var swiftUIColor: Color {
        Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }
}
