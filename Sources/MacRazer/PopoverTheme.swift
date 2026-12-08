// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import Combine
import MacRazerHoliday
import SwiftUI

/// The theme picked in Settings › Appearance.
enum PopoverTheme: String, CaseIterable, Identifiable {
    case system, dark, light, razerGreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        case .razerGreen: return "Razer Green"
        }
    }
}

/// What the popover and the app's windows actually look like once the theme, the glass switch
/// and the system's light or dark mode are combined. One case per mockup.
enum PopoverLook: Equatable, CaseIterable {
    case lightGlass, darkGlass, greenGlass
    case solidLight, solidDark, solidGreen

    /// Every combination in one place, so the popover, its arrow and the tests can't disagree.
    /// Razer Green is always dark: a light green tint looks washed out.
    static func resolve(theme: PopoverTheme, glass: Bool, systemIsDark: Bool) -> PopoverLook {
        switch theme {
        case .system: return systemIsDark ? (glass ? .darkGlass : .solidDark) : (glass ? .lightGlass : .solidLight)
        case .dark: return glass ? .darkGlass : .solidDark
        case .light: return glass ? .lightGlass : .solidLight
        case .razerGreen: return glass ? .greenGlass : .solidGreen
        }
    }

    var isDark: Bool {
        switch self {
        case .lightGlass, .solidLight: return false
        case .darkGlass, .greenGlass, .solidDark, .solidGreen: return true
        }
    }

    var isGlass: Bool {
        switch self {
        case .lightGlass, .darkGlass, .greenGlass: return true
        case .solidLight, .solidDark, .solidGreen: return false
        }
    }

    /// Whether the thin green edge goes round the popover.
    var hasGreenEdge: Bool { self == .greenGlass }

    /// What's painted over the popover's own material, arrow included. Nil leaves the native
    /// glass as it is. Solid looks are opaque; the green glass is a faint tint.
    var backdropColor: NSColor? {
        switch self {
        case .lightGlass, .darkGlass: return nil
        case .greenGlass: return NSColor(hex: 0x103A14, alpha: 0.35)
        case .solidLight: return NSColor(hex: 0xF5F5F7)
        case .solidDark: return NSColor(hex: 0x1C1C1E)
        case .solidGreen: return NSColor(hex: 0x0F1A11)
        }
    }

    var appearanceName: NSAppearance.Name { isDark ? .darkAqua : .aqua }
}

/// The Appearance settings, stored in UserDefaults. Shared by the Settings window, which
/// edits them, and the app delegate, which applies them to the popover and the windows.
@MainActor
final class AppearanceSettings: ObservableObject {
    static let themeKey = "appearance.theme"
    static let glassKey = "appearance.glass"
    static let twoColumnsKey = "appearance.twoColumnPopover"

    /// The app's one instance. The window controllers reach it here rather than having it
    /// threaded through every initializer; tests make their own with a scratch defaults suite.
    static let shared = AppearanceSettings()

    private let defaults: UserDefaults

    @Published var theme: PopoverTheme {
        didSet { defaults.set(theme.rawValue, forKey: Self.themeKey) }
    }
    @Published var glass: Bool {
        didSet { defaults.set(glass, forKey: Self.glassKey) }
    }
    /// The popover in two columns even with only the mouse. Until the person picks, on for a
    /// small screen and off for a big one; see `PopoverLayout`.
    @Published var twoColumns: Bool {
        didSet { defaults.set(twoColumns, forKey: Self.twoColumnsKey) }
    }

    /// `screenHeight` is the usable height of the screen with the menu bar, for the default.
    /// `NSScreen.main` would be the screen with the key window, which at launch can be any.
    init(defaults: UserDefaults = .standard, screenHeight: CGFloat? = NSScreen.screens.first?.visibleFrame.height) {
        self.defaults = defaults
        // An unknown stored value (a theme removed in a later version) falls back to System
        // rather than failing.
        theme = defaults.string(forKey: Self.themeKey).flatMap(PopoverTheme.init(rawValue:)) ?? .system
        glass = defaults.object(forKey: Self.glassKey) as? Bool ?? false
        twoColumns = defaults.object(forKey: Self.twoColumnsKey) as? Bool
            ?? PopoverLayout.twoColumnsByDefault(screenHeight: screenHeight)
    }

    func look(systemIsDark: Bool) -> PopoverLook {
        PopoverLook.resolve(theme: theme, glass: glass, systemIsDark: systemIsDark)
    }

    // MARK: Windows

    private let windows = NSHashTable<NSWindow>.weakObjects()
    /// The look last given to the windows, so a window opened later matches them.
    private var windowLook: PopoverLook?

    /// Gives a window the current look (glass or solid, light, dark or green) and keeps it
    /// updated when the setting or the system's light or dark mode changes.
    func track(_ window: NSWindow) {
        windows.add(window)
        let look = windowLook ?? look(systemIsDark: NSApplication.shared.effectiveAppearance.isDark)
        WindowBackdrop.apply(look, to: window)
        // Candy canes and snow behind the content in December; nothing the rest of the year.
        let container = WindowBackdrop.container(of: window)
        if container.decor == nil { container.setDecor(HolidayWindowDecor.makeView(for: window)) }
    }

    /// Re-applies a look to every tracked window. Takes the look rather than working it out
    /// from `theme`, because the owner calls this from a `$theme` subscriber, which runs before
    /// the property itself has changed.
    func applyToWindows(_ look: PopoverLook) {
        windowLook = look
        for window in windows.allObjects { WindowBackdrop.apply(look, to: window) }
    }
}

/// One column or two for the popover's main page.
enum PopoverLayout {
    /// The popover's width in two columns. Wide enough that the five lighting effects fit
    /// their tabs without crowding.
    static let twoColumnWidth: CGFloat = 760
    /// The popover's width in one column.
    static let oneColumnWidth: CGFloat = 380

    /// Below this usable height (13- to 15-inch laptops at their default scaling) one column can run off
    /// the bottom with a few sections open, so two columns is the default there.
    static let smallScreenHeight: CGFloat = 1000

    /// The setting's default until the person picks: two columns on a small screen.
    static func twoColumnsByDefault(screenHeight: CGFloat?) -> Bool {
        guard let screenHeight else { return false }
        return screenHeight < smallScreenHeight
    }

    /// Two columns when the person picked them, and always with more than one Razer device
    /// connected: a keyboard or mousepad under the mouse's column would push the popover
    /// off a small screen.
    static func usesTwoColumns(preferred: Bool, hasMouse: Bool, accessories: Int) -> Bool {
        preferred || (hasMouse ? 1 : 0) + accessories > 1
    }
}

/// Puts a `PopoverLook` on an ordinary window: the same glass, solid colour or green tint as
/// the popover, so Settings and the other windows match it.
///
/// The glass and the tint have to cover the title bar too, so the window gets a full-size
/// content view and they sit at the back of it, in a `WindowBackdropContainer` that holds the
/// window's own content. They used to go in the window's frame view, which reaches the title
/// bar without that, but AppKit logs a warning for any view added there.
@MainActor
enum WindowBackdrop {
    static func apply(_ look: PopoverLook, to window: NSWindow) {
        window.appearance = NSAppearance(named: look.appearanceName)
        // The title bar shows whatever is behind it, so it matches the rest of the window
        // instead of drawing its own grey strip.
        window.titlebarAppearsTransparent = true
        let container = container(of: window)
        // As for the popover (see AppDelegate): macOS 13 can leave the SwiftUI content in
        // light mode under a dark window, so there the content is told directly. That means
        // the hosting view itself, as in the popover: set only on the container above it, the
        // appearance didn't always reach the SwiftUI text, and Settings kept black text on the
        // Dark and Razer Green themes (a tester's report on the Ventura test build).
        if #unavailable(macOS 14) {
            container.view.appearance = window.appearance
            container.content.view.appearance = window.appearance
        }
        if look.isGlass {
            window.isOpaque = false
            window.backgroundColor = .clear
            container.glass.isHidden = false
            container.tint.fill = look.backdropColor
        } else {
            window.isOpaque = true
            window.backgroundColor = look.backdropColor
            container.glass.isHidden = true
            container.tint.fill = nil
        }
    }

    /// The window's container, put in the first time. The content keeps the size and place it
    /// had, and so does the window.
    static func container(of window: NSWindow) -> WindowBackdropContainer {
        if let container = window.contentViewController as? WindowBackdropContainer { return container }
        let content = window.contentViewController ?? {
            // A window given a bare view rather than a controller.
            let holder = NSViewController()
            holder.view = window.contentView ?? NSView()
            return holder
        }()
        let frame = window.frame
        // Content already laid out under the title bar (Settings) stays at the top. Any other
        // content stays below the title bar, so the strip is still the window's to drag by.
        let underTitleBar = window.styleMask.contains(.fullSizeContentView)
        // The strip the content keeps clear of, and adds to the size it asks the window for:
        // the frame less the content rect, worked out before the content rect covers it.
        let titleBar = underTitleBar ? 0 : frame.height - window.contentRect(forFrameRect: frame).height
        window.styleMask.insert(.fullSizeContentView)
        let container = WindowBackdropContainer(content: content, titleBarHeight: titleBar)
        container.view.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: frame).size)
        window.contentViewController = container
        window.setFrame(frame, display: false)
        // A hosting controller's size only reaches the window on its first layout pass, so a
        // new window is still a 1-point sliver here. Give it its size now, so a `center()`
        // that follows centers the real window, and it doesn't grow out from that point later.
        let fitted = container.view.fittingSize
        if fitted.width > 1, fitted.height > titleBar + 1 { window.setContentSize(fitted) }
        return container
    }
}

/// A tracked window's content view controller: the glass, the tint and the holiday decor at
/// the back, and the window's own content controller in front of them.
@MainActor
final class WindowBackdropContainer: NSViewController {
    let content: NSViewController
    let glass = NSVisualEffectView()
    let tint = PopoverBackdropView()
    private(set) var decor: NSView?
    /// The title bar strip the content sits below, or 0 for content laid out under it.
    /// Measured once, when the window is first tracked. That holds for the windows tracked
    /// today, none of which has a toolbar or goes full screen. A window that does would need
    /// this to follow `window.contentLayoutRect` instead.
    private let titleBarHeight: CGFloat
    /// A resize is on its way (`contentDidLayout`).
    private var resizePending = false

    init(content: NSViewController, titleBarHeight: CGFloat) {
        self.content = content
        self.titleBarHeight = titleBarHeight
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let view = NSView()
        // The popover's own material, so a window and the popover read as the same glass.
        glass.material = .popover
        glass.blendingMode = .behindWindow
        // Stay glass when the window isn't key, rather than going flat grey.
        glass.state = .active
        for layer in [glass, tint] as [NSView] {
            layer.frame = view.bounds
            layer.autoresizingMask = [.width, .height]
            view.addSubview(layer)
        }
        addChild(content)
        let inner = content.view
        inner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            inner.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            inner.topAnchor.constraint(equalTo: view.topAnchor, constant: titleBarHeight),
        ])
        self.view = view
        forwardSize()
    }

    /// Puts the holiday background between the tint and the content, once.
    func setDecor(_ decor: NSView) {
        guard self.decor == nil else { return }
        self.decor = decor
        decor.frame = view.bounds
        decor.autoresizingMask = [.width, .height]
        view.addSubview(decor, positioned: .below, relativeTo: content.view)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        contentDidLayout()
    }

    /// The content was laid out, by this view's layout pass or its own, and may want another
    /// size now. A window on screen is resized just after the pass, not during it: resizing
    /// there makes AppKit start over, and it throws an exception once it has done so too often.
    /// A window in the Dock waits too: it isn't `isVisible`, but it has been on screen.
    func contentDidLayout() {
        guard let window = view.window, window.isVisible || window.isMiniaturized else { return forwardSize() }
        guard !resizePending, let wanted = wantedSize, !fits(wanted) else { return }
        resizePending = true
        // Common modes, so it also runs while a menu is open or a control is being dragged.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resizePending = false
                self.forwardSize()
            }
        }
    }

    /// A hosting controller asks for the size of its content, and only resizes the window
    /// itself while it is the window's content view controller, which is now this one. So the
    /// request is passed on, with the title bar strip added when the content sits below it,
    /// and the window is resized here, keeping its top edge where it was, as AppKit does.
    private func forwardSize() {
        guard let wanted = wantedSize else { return }
        preferredContentSize = wanted
        guard let window = view.window, window.contentView === view, !fits(wanted) else { return }
        let old = window.frame
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: wanted))
        frame.origin = NSPoint(x: old.minX, y: old.maxY - frame.height)
        if window.isVisible, frame.height > old.height, let screen = window.screen?.visibleFrame {
            frame.origin.y = Self.raised(frame, onto: screen)
        }
        window.setFrame(frame, display: window.isVisible)
    }

    /// The size the content asks for, with the title bar strip. Nil when it asks for none.
    private var wantedSize: NSSize? {
        let size = content.preferredContentSize
        guard size.width > 0, size.height > 0 else { return nil }
        return NSSize(width: size.width, height: size.height + titleBarHeight)
    }

    /// Within half a point is the size already: AppKit rounds a frame to the display's pixels,
    /// and an exact compare would resize again on every layout pass.
    private func fits(_ wanted: NSSize) -> Bool {
        abs(view.frame.width - wanted.width) <= 0.5 && abs(view.frame.height - wanted.height) <= 0.5
    }

    /// Where a window that grew has its bottom edge: moved up if its buttons would end up below
    /// the screen, but never so far that its title bar goes off the top.
    nonisolated static func raised(_ frame: NSRect, onto screen: NSRect) -> CGFloat {
        guard frame.minY < screen.minY else { return frame.minY }
        return max(frame.minY, min(screen.minY, screen.maxY - frame.height))
    }
}

/// The hosting controller for a window that follows its content's size
/// (`sizingOptions = [.preferredContentSize]`) and is tracked by `AppearanceSettings`.
///
/// A plain one's `preferredContentSize` changes during its own view's layout, with no key-value
/// notice, no `preferredContentSizeDidChange(for:)` on the parent, and no layout pass for the
/// `WindowBackdropContainer` around it. The window then kept its old size and cut the content
/// off. So this one tells the container.
final class WindowHostingController<Content: View>: NSHostingController<Content> {
    override func viewDidLayout() {
        super.viewDidLayout()
        (parent as? WindowBackdropContainer)?.contentDidLayout()
    }
}

extension NSColor {
    /// An sRGB colour from `0xRRGGBB`, the way the mockups and the docs write them.
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// Paints the solid colour (or the green tint) behind the popover's content. `WindowBackdrop`
/// reuses it as the green tint on the app's windows.
///
/// It sits in the popover's frame view rather than in SwiftUI, because the arrow is drawn by
/// that frame view, outside the content. A SwiftUI background would leave the arrow glass
/// while the body went solid. The frame view clips its subviews to the popover's outline,
/// arrow included, so filling the whole bounds fills exactly the popover.
final class PopoverBackdropView: NSView {
    var fill: NSColor? {
        didSet { isHidden = fill == nil; needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let fill else { return }
        fill.setFill()
        dirtyRect.fill(using: .sourceOver)
    }

    /// Clicks go to the content, never to the backdrop.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
