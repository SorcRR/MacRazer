// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
import AppKit
import SwiftUI
@testable import MacRazer

final class PopoverThemeTests: XCTestCase {
    /// Every theme × glass × system mode, against the table the mockups were approved from.
    func testEveryCombinationResolvesToTheApprovedLook() {
        let expected: [(PopoverTheme, Bool, Bool, PopoverLook)] = [
            (.system, true, false, .lightGlass),
            (.system, true, true, .darkGlass),
            (.system, false, false, .solidLight),
            (.system, false, true, .solidDark),
            (.dark, true, false, .darkGlass),
            (.dark, true, true, .darkGlass),
            (.dark, false, false, .solidDark),
            (.dark, false, true, .solidDark),
            (.light, true, false, .lightGlass),
            (.light, true, true, .lightGlass),
            (.light, false, false, .solidLight),
            (.light, false, true, .solidLight),
            // Razer Green stays dark on a light Mac.
            (.razerGreen, true, false, .greenGlass),
            (.razerGreen, true, true, .greenGlass),
            (.razerGreen, false, false, .solidGreen),
            (.razerGreen, false, true, .solidGreen),
        ]
        XCTAssertEqual(expected.count, PopoverTheme.allCases.count * 2 * 2)
        for (theme, glass, systemIsDark, look) in expected {
            XCTAssertEqual(PopoverLook.resolve(theme: theme, glass: glass, systemIsDark: systemIsDark), look,
                           "\(theme), glass \(glass), system dark \(systemIsDark)")
        }
    }

    func testLookProperties() {
        for look in PopoverLook.allCases {
            XCTAssertEqual(look.appearanceName, look.isDark ? .darkAqua : .aqua)
            // Plain glass keeps the native material; everything else paints over it.
            let plainGlass = look == .lightGlass || look == .darkGlass
            XCTAssertEqual(look.backdropColor == nil, plainGlass, "\(look)")
            // A solid look must actually be solid, or the material shows through.
            if !look.isGlass { XCTAssertEqual(look.backdropColor?.alphaComponent, 1, "\(look)") }
        }
        XCTAssertEqual(PopoverLook.allCases.filter(\.hasGreenEdge), [.greenGlass])
        XCTAssertFalse(PopoverLook.lightGlass.isDark)
        XCTAssertFalse(PopoverLook.solidLight.isDark)
        XCTAssertTrue(PopoverLook.solidGreen.isDark)
    }

    @MainActor
    func testSettingsDefaultAndPersist() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppearanceSettings(defaults: defaults)
        XCTAssertEqual(settings.theme, .system)
        XCTAssertFalse(settings.glass)

        settings.theme = .razerGreen
        settings.glass = false
        let reloaded = AppearanceSettings(defaults: defaults)
        XCTAssertEqual(reloaded.theme, .razerGreen)
        XCTAssertFalse(reloaded.glass)
        XCTAssertEqual(reloaded.look(systemIsDark: false), .solidGreen)
    }

    @MainActor
    func testTwoColumnsDefaultsBySizeUntilPicked() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // A 13-inch laptop (about 875 pt under the menu bar) and a big display.
        XCTAssertTrue(AppearanceSettings(defaults: defaults, screenHeight: 875).twoColumns)
        XCTAssertFalse(AppearanceSettings(defaults: defaults, screenHeight: 1415).twoColumns)
        XCTAssertFalse(AppearanceSettings(defaults: defaults, screenHeight: nil).twoColumns)

        // Once picked, the pick holds on any screen.
        let settings = AppearanceSettings(defaults: defaults, screenHeight: 1415)
        settings.twoColumns = true
        XCTAssertTrue(AppearanceSettings(defaults: defaults, screenHeight: 1415).twoColumns)
        settings.twoColumns = false
        XCTAssertFalse(AppearanceSettings(defaults: defaults, screenHeight: 875).twoColumns)
    }

    /// One column by default; two when picked, and always with more than one device.
    func testTwoColumnsWithMoreThanOneDevice() {
        XCTAssertFalse(PopoverLayout.usesTwoColumns(preferred: false, hasMouse: true, accessories: 0))
        XCTAssertFalse(PopoverLayout.usesTwoColumns(preferred: false, hasMouse: false, accessories: 0))
        XCTAssertFalse(PopoverLayout.usesTwoColumns(preferred: false, hasMouse: false, accessories: 1),
                       "a keyboard alone is one device")
        XCTAssertTrue(PopoverLayout.usesTwoColumns(preferred: false, hasMouse: true, accessories: 1))
        XCTAssertTrue(PopoverLayout.usesTwoColumns(preferred: false, hasMouse: false, accessories: 2))
        XCTAssertTrue(PopoverLayout.usesTwoColumns(preferred: true, hasMouse: true, accessories: 0))
    }

    @MainActor
    func testUnknownStoredThemeFallsBackToSystem() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("neon", forKey: AppearanceSettings.themeKey)
        XCTAssertEqual(AppearanceSettings(defaults: defaults).theme, .system)
    }

    @MainActor
    func testTrackedWindowsGetTheFullLook() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppearanceSettings(defaults: defaults)
        settings.applyToWindows(.solidLight)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSView()
        // A window opened later takes the look the others already have.
        settings.track(window)
        XCTAssertEqual(window.appearance?.name, .aqua)
        XCTAssertTrue(window.isOpaque)
        XCTAssertEqual(window.backgroundColor, PopoverLook.solidLight.backdropColor)

        settings.applyToWindows(.greenGlass)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor, .clear)
        let container = try XCTUnwrap(window.contentViewController as? WindowBackdropContainer)
        XCTAssertFalse(container.glass.isHidden)
        XCTAssertEqual(container.tint.fill, PopoverLook.greenGlass.backdropColor)

        // Applying again reuses the same views rather than stacking new ones.
        settings.applyToWindows(.solidDark)
        XCTAssertTrue(window.contentViewController === container)
        XCTAssertEqual(container.view.subviews.compactMap { $0 as? NSVisualEffectView }.count, 1)
        XCTAssertTrue(container.glass.isHidden)
        XCTAssertNil(container.tint.fill)
        XCTAssertEqual(window.backgroundColor, PopoverLook.solidDark.backdropColor)
    }

    /// The backdrop goes behind the content, not into the window's frame view (AppKit logs a
    /// warning for that), and the window and its content keep the size and place they had.
    @MainActor
    func testTrackingLeavesTheFrameViewAndTheLayoutAlone() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)

        let hosting = NSHostingController(rootView: Color.clear.frame(width: 300, height: 200))
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        // The size the hosting controller asks for lands on the first layout pass.
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let windowFrame = window.frame
        let contentFrame = hosting.view.convert(hosting.view.bounds, to: nil)

        settings.track(window)
        settings.applyToWindows(.greenGlass)
        window.contentView?.layoutSubtreeIfNeeded()

        // Read again: changing the style mask can give the window a new frame view.
        let frameView = try XCTUnwrap(window.contentView?.superview)
        XCTAssertFalse(frameView.subviews.contains { $0 is NSVisualEffectView || $0 is PopoverBackdropView })
        XCTAssertEqual(window.frame, windowFrame)
        XCTAssertEqual(hosting.view.convert(hosting.view.bounds, to: nil), contentFrame)
        XCTAssertEqual(hosting.view.frame.size, NSSize(width: 300, height: 200))
        // The glass covers the title bar too.
        let container = try XCTUnwrap(window.contentViewController as? WindowBackdropContainer)
        XCTAssertEqual(container.glass.convert(container.glass.bounds, to: nil).size, windowFrame.size)
        // The title bar strip is still the window's to drag by: a click there misses the content.
        let strip = NSPoint(x: windowFrame.width / 2, y: windowFrame.height - 5)
        let hit = try XCTUnwrap(container.view.hitTest(container.view.convert(strip, from: nil)))
        XCTAssertFalse(hit.isDescendant(of: hosting.view))
        XCTAssertTrue(hit.mouseDownCanMoveWindow)
        // The holiday background sits between the tint and the content.
        let order = container.view.subviews
        XCTAssertEqual(order.count, 4)
        XCTAssertTrue(order.first === container.glass)
        XCTAssertTrue(order[1] === container.tint)
        XCTAssertTrue(order.last === hosting.view)
    }

    /// Content laid out under the title bar, as Settings is, stays at the very top.
    @MainActor
    func testContentUnderTheTitleBarStaysAtTheTop() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)

        let hosting = NSHostingController(rootView: Color.clear.frame(width: 300, height: 200))
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 300, height: 200))
        window.isReleasedWhenClosed = false
        let windowFrame = window.frame

        settings.track(window)
        window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertEqual(window.frame, windowFrame)
        XCTAssertEqual(hosting.view.convert(hosting.view.bounds, to: nil).size, windowFrame.size)
    }

    /// The app's windows ask for their size through `preferredContentSize`
    /// (`sizingOptions = [.preferredContentSize]`); the default options size them through
    /// constraints instead. The sizing tests run both ways.
    private static let sizingOptions: [(String, NSHostingSizingOptions?)] = [
        ("default sizing", nil), ("preferredContentSize", [.preferredContentSize]),
    ]

    /// A window whose content grows after it's tracked still grows to fit it.
    @MainActor
    func testATrackedWindowStillFollowsItsContentsSize() throws {
        for (name, options) in Self.sizingOptions { try followsItsContentsSize(name, options) }
    }

    @MainActor
    private func followsItsContentsSize(_ name: String, _ options: NSHostingSizingOptions?) throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)

        let hosting = NSHostingController(rootView: Color.clear.frame(width: 300, height: 200))
        if let options { hosting.sizingOptions = options }
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        settings.track(window)
        let strip = window.frame.height - window.contentLayoutRect.height

        hosting.rootView = Color.clear.frame(width: 300, height: 320)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertEqual(window.frame.height, 320 + strip, accuracy: 0.5, name)
        XCTAssertEqual(hosting.view.frame.height, 320, accuracy: 0.5, name)
    }

    /// A window on screen whose model changes, as the device test's does between steps. Nothing
    /// here forces a layout pass, as nothing does in the app: the test above does, and passed while
    /// the real window kept its size and cut the long step off.
    @MainActor
    func testAWindowOnScreenFollowsItsContentsSize() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)

        let model = GrowingModel()
        let hosting = WindowHostingController(rootView: GrowingView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        settings.track(window)
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let top = window.frame.maxY
        let strip = window.frame.height - window.contentLayoutRect.height

        for height in [320, 210, 290] as [CGFloat] {
            model.height = height
            waitForHeight(height, of: hosting.view)
            XCTAssertEqual(window.frame.height, height + strip, accuracy: 0.5)
            XCTAssertEqual(hosting.view.frame.height, height, accuracy: 0.5)
            XCTAssertEqual(window.frame.maxY, top, accuracy: 0.5, "the top edge stays put")
        }

        // Configure Buttons gets its last frame back, which can be a size it no longer has.
        window.setContentSize(NSSize(width: 300, height: 150))
        waitForHeight(290, of: hosting.view)
        XCTAssertEqual(hosting.view.frame.height, 290, accuracy: 0.5)
    }

    /// A closed window is kept, and its model can still change: the device test's does when the
    /// mouse drops off Bluetooth. Resized during the layout pass, it crashed the app.
    @MainActor
    func testAClosedWindowFollowsItsContentsSize() throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)

        let model = GrowingModel()
        let hosting = WindowHostingController(rootView: GrowingView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        settings.track(window)
        window.center()
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.close()

        for height in [500, 320.5, 610, 290, 455.25, 300] as [CGFloat] {
            model.height = height
            waitForHeight(height, of: hosting.view)
            XCTAssertEqual(hosting.view.frame.height, height, accuracy: 1)
        }

        // Grown past the bottom of the screen, it reopens with its buttons in reach.
        let screen = try XCTUnwrap(window.screen).visibleFrame
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: screen.minY + 20))
        model.height = 450
        waitForHeight(450, of: hosting.view)
        XCTAssertEqual(hosting.view.frame.height, 450, accuracy: 1)
        XCTAssertEqual(window.frame.minY, screen.minY, accuracy: 1)
    }

    /// Lets the main run loop go round until the view has that height, for 3 seconds at most: a
    /// busy Mac can need longer than any short fixed wait.
    @MainActor
    private func waitForHeight(_ height: CGFloat, of view: NSView) {
        let end = Date().addingTimeInterval(3)
        while abs(view.frame.height - height) > 0.5, Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// A window that grows past the bottom of the screen moves up, title bar still in reach.
    func testAWindowThatGrewIsRaisedOntoTheScreen() {
        let screen = NSRect(x: 0, y: 50, width: 1000, height: 700)
        func raised(_ y: CGFloat, _ height: CGFloat) -> CGFloat {
            WindowBackdropContainer.raised(NSRect(x: 0, y: y, width: 400, height: height), onto: screen)
        }
        XCTAssertEqual(raised(100, 500), 100, "it fits where it is")
        XCTAssertEqual(raised(-80, 600), 50)
        XCTAssertEqual(raised(-200, 800), -50, "taller than the screen: its top at the screen's top")
        XCTAssertEqual(raised(-100, 900), -100, "already above the top: never moved down")
    }

    /// A new window has its size as soon as it's tracked, so the `center()` the controllers
    /// call next centers the real window rather than a 1-point sliver.
    @MainActor
    func testATrackedWindowIsSizedBeforeItIsCentered() throws {
        for (name, options) in Self.sizingOptions { try sizedBeforeItIsCentered(name, options) }
    }

    @MainActor
    private func sizedBeforeItIsCentered(_ name: String, _ options: NSHostingSizingOptions?) throws {
        let suite = "PopoverThemeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)

        let hosting = NSHostingController(rootView: Color.clear.frame(width: 400, height: 300))
        if let options { hosting.sizingOptions = options }
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        settings.track(window)
        let strip = window.frame.height - window.contentLayoutRect.height
        XCTAssertEqual(window.frame.size, NSSize(width: 400, height: 300 + strip), name)

        window.center()
        let centered = window.frame
        window.orderFront(nil)
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(window.frame, centered, name)
        let screen = try XCTUnwrap(window.screen?.visibleFrame)
        XCTAssertEqual(window.frame.midX, screen.midX, accuracy: 1, name)
    }
}

@MainActor
private final class GrowingModel: ObservableObject { @Published var height: CGFloat = 200 }

private struct GrowingView: View {
    @ObservedObject var model: GrowingModel
    var body: some View { Color.clear.frame(width: 300, height: model.height) }
}
