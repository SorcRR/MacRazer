// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import ObjectiveC
import SwiftUI
import XCTest
@testable import MacRazer

/// Keeps AppKit's "adding an unknown subview" warning from coming back. AppKit gives it when
/// a view it didn't put there lands in a window's frame view, the view that draws the title
/// bar and holds the content view. The glass, the tint and the holiday background all belong
/// inside the content view instead.
///
/// The main checks look at the views: everything in the frame view besides the content view
/// comes from AppKit, and the glass, tint and holiday background sit inside the content view.
/// Those catch every offender. AppKit's own warning is watched too where the macOS running
/// the tests has the method behind it (older ones, like CI's, don't). AppKit gives it only
/// once per process, so that check sees just the first one.
final class WindowFrameViewTests: XCTestCase {
    /// Each way the app builds its windows, tracked twice (the controllers track again each
    /// time a window is shown), given every look, shown and closed, leaves the frame view
    /// with only what AppKit puts there.
    @MainActor
    func testNoTrackedWindowAddsToTheFrameView() throws {
        let watching = UnknownSubviewWatch.install()
        let suite = "WindowFrameViewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppearanceSettings(defaults: defaults)

        for (name, makeWindow) in windowKinds() {
            let warnings = UnknownSubviewWatch.count
            let window = makeWindow()
            settings.track(window)
            settings.track(window)
            for look in [PopoverLook.greenGlass, .solidDark] { settings.applyToWindows(look) }
            show(window)

            let content = try XCTUnwrap(window.contentView, name)
            let frameView = try XCTUnwrap(content.superview, name)
            // AppKit's own views (the title bar, and the blur it adds behind a full-size
            // content view) are all it expects there.
            let appKit = Bundle(for: NSView.self)
            for view in frameView.subviews where view !== content {
                XCTAssertTrue(Bundle(for: type(of: view)) == appKit,
                              "\(name) has a \(type(of: view)) in its frame view")
            }
            // The glass is an AppKit view, so it's checked by where it is.
            let container = try XCTUnwrap(window.contentViewController as? WindowBackdropContainer, name)
            XCTAssertTrue(content === container.view, name)
            let decor = try XCTUnwrap(container.decor, "\(name) has no holiday background")
            let parts: [(String, NSView)] = [("glass", container.glass), ("tint", container.tint),
                                             ("holiday background", decor)]
            for (part, view) in parts {
                XCTAssertTrue(view.isDescendant(of: content), "\(name) has its \(part) outside the content view")
            }
            if watching {
                XCTAssertEqual(UnknownSubviewWatch.count, warnings, "AppKit warned about \(name)")
            }
        }
    }

    /// Says so when the watch can't run here, so a skipped watch shows in the results rather
    /// than passing quietly. The placement checks above run either way.
    func testAppKitsWarningCanBeWatched() throws {
        guard UnknownSubviewWatch.install() else {
            throw XCTSkip("This macOS has no -[NSThemeFrame _didAddUnknownSubview:], so AppKit's "
                + "warning isn't watched here. The placement checks still run.")
        }
    }

    /// The windows the app builds, one of each kind: plain hosting windows (most of them),
    /// Settings with its content under the title bar and a fixed size, Remap following its
    /// content's preferred size, and a window with a bare content view and no controller.
    @MainActor
    private func windowKinds() -> [(String, () -> NSWindow)] {
        [
            ("A hosting window", {
                let window = NSWindow(contentViewController:
                    NSHostingController(rootView: Color.clear.frame(width: 300, height: 200)))
                window.styleMask = [.titled, .closable]
                return window
            }),
            ("A resizable hosting window", {
                let window = NSWindow(contentViewController:
                    NSHostingController(rootView: Color.clear.frame(minWidth: 300, minHeight: 200)))
                window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
                return window
            }),
            ("Settings", {
                let hosting = NSHostingController(rootView: Color.clear.frame(width: 400, height: 300))
                hosting.sizingOptions = []
                let window = NSWindow(contentViewController: hosting)
                window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.setContentSize(NSSize(width: 400, height: 300))
                return window
            }),
            ("Remap", {
                let hosting = NSHostingController(rootView: Color.clear.frame(width: 500, height: 400))
                hosting.sizingOptions = [.preferredContentSize]
                let window = NSWindow(contentViewController: hosting)
                window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
                return window
            }),
            ("A window with no controller", {
                NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
            }),
        ]
    }

    /// Shows the window the way the controllers do, lets AppKit finish with it, and closes it.
    @MainActor
    private func show(_ window: NSWindow) {
        window.isReleasedWhenClosed = false
        window.center()
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window.close()
    }
}

/// Counts the calls AppKit makes when it finds a view it doesn't know in a window's frame
/// view, by wrapping the private method that gives the warning.
@MainActor
private enum UnknownSubviewWatch {
    private(set) static var count = 0
    private static var installed = false

    /// Starts watching. False when this macOS doesn't have the method.
    @discardableResult
    nonisolated static func install() -> Bool {
        let selector = NSSelectorFromString("_didAddUnknownSubview:")
        guard let frameClass = NSClassFromString("NSThemeFrame"),
              let method = class_getInstanceMethod(frameClass, selector) else { return false }
        MainActor.assumeIsolated {
            guard !installed else { return }
            typealias Original = @convention(c) (AnyObject, Selector, NSView) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
            let block: @convention(block) (AnyObject, NSView) -> Void = { frame, view in
                MainActor.assumeIsolated { count += 1 }
                original(frame, selector, view)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
            installed = true
        }
        return true
    }
}
