// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import AppKit
import CoreGraphics
import Darwin

/// The trackpad's Spaces and Mission Control swipes, made from a mouse. A three or four
/// finger swipe reaches the Dock as a "dock swipe": a stream of events that each say how far
/// the swipe has gone, so the desktop slides, or Mission Control opens, under the fingers,
/// and the Dock decides at the end whether to finish or snap back. A gesture button sends
/// the same stream (`DockSwipeTracker` makes it, `DockSwipePoster` posts it), so these four
/// follow the pointer instead of jumping when a shortcut fires.
///
/// None of this is public API, and macOS reads it two ways (`Method`, chosen at run time):
/// - **macOS 26 and earlier** read undocumented CGEvent fields (`events(for:userData:)`), two
///   events a frame.
/// - **macOS 27** ignores those fields. It reads an IOHIDEvent of the dock swipe type attached
///   to one event a frame (`HIDPayload`), made and attached with private IOKit and SkyLight
///   calls looked up at run time (`AttachedEvent`). When one of them is missing, `isSupported`
///   is false and the four presets fall back to their keyboard shortcuts. Tried on macOS
///   27.2.1, where the Spaces and Mission Control swipes follow the pointer this way.
///
/// Both formats were learned from Mac Mouse Fix and cross-checked against other open-source
/// apps that post them, the macOS 27 sign against OpenLogi's tests on real hardware (see
/// NOTICE.md): facts only, the code is this project's own.
enum DockSwipe {
    /// Which swipe: the event's "motion" value.
    enum Kind: Int64, Sendable {
        /// Three fingers sideways: from one Space to the next.
        case horizontal = 1
        /// Three fingers up or down: Mission Control, App Exposé.
        case vertical = 2
    }

    /// IOHIDEventPhaseBits, as a trackpad's gesture events carry them.
    enum Phase: Int64, Sendable {
        case began = 1
        case changed = 2
        case ended = 4
        case cancelled = 8

        /// The swipe is over: the Dock finishes it or snaps back.
        var isEnd: Bool { self == .ended || self == .cancelled }
    }

    /// One event of a swipe, before it becomes CGEvents (`events(for:userData:)`).
    struct Frame: Equatable, Sendable {
        let kind: Kind
        let phase: Phase
        /// How far the swipe has gone since it began, in the Dock's units: horizontally a
        /// Space is about 1 to 2 (`Scale`), negative towards the Space on the left;
        /// vertically 1 is Mission Control fully open, negative towards Mission Control and
        /// positive towards App Exposé. Every event carries the total, not a step.
        let progress: Double
        /// Progress per second when the swipe ends, the way the hand was moving, so a flick
        /// can finish a swipe that hasn't gone far. 0 until the end.
        var velocity: Double = 0
    }

    /// How this macOS takes a dock swipe.
    enum Method: Equatable, Sendable {
        /// macOS 26 and earlier: the CGEvent fields below (`events(for:userData:)`).
        case eventFields
        /// macOS 27 and later: an IOHIDEvent attached to the event (`AttachedEvent`).
        case attachedHIDEvent

        /// For `GestureDebugLog`.
        var traceDescription: String {
            switch self {
            case .eventFields: "CGEvent fields (macOS 26 and earlier)"
            case .attachedHIDEvent: "attached IOHIDEvent (macOS 27 and later)"
            }
        }
    }

    /// The method this Mac takes, or nil for none: a macOS 27 or later where a private call
    /// the attached event needs is missing (`AttachedEvent.missingSymbol`). Worked out once.
    static let method: Method? = method(
        majorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        missingSymbol: AttachedEvent.missingSymbol)

    /// The method for a macOS of `majorVersion`. `missingSymbol` is only asked on macOS 27 or
    /// later, so an earlier macOS never looks the private calls up.
    static func method(majorVersion: Int, missingSymbol: @autoclosure () -> String?) -> Method? {
        guard majorVersion >= 27 else { return .eventFields }
        return missingSymbol() == nil ? .attachedHIDEvent : nil
    }

    /// Whether this Mac takes dock swipes at all (`method`). Where it doesn't, the four
    /// presets stay keyboard shortcuts.
    static var isSupported: Bool { method != nil }

    // The undocumented CGEvent fields of a dock swipe, as macOS 26 and earlier read them. A
    // trackpad's own events carry them, and the Dock reads them back; the numbers are
    // CGEventField raw values.

    /// The event type, as on the event itself: 30 for the swipe, 29 for the gesture event
    /// that follows it.
    static let typeField: UInt32 = 55
    /// Which kind of gesture the event carries: an IOHIDEventType.
    static let gestureTypeField: UInt32 = 110
    /// kIOHIDEventTypeDockSwipe.
    static let dockSwipeGestureType: Int64 = 23
    /// The phase (`Phase`), in two fields.
    static let phaseFields: [UInt32] = [132, 134]
    /// The swipe's kind (`Kind`), in two fields.
    static let kindFields: [UInt32] = [123, 165]
    /// The kind again, as the 32-bit float whose bits are the kind's number (a denormal).
    static let kindAsFloatBitsFields: [UInt32] = [119, 139]
    /// The progress as a double.
    static let progressField: UInt32 = 124
    /// The progress again, as the bits of a 32-bit float in an integer field. The Dock is
    /// reported to need both.
    static let progressFloatBitsField: UInt32 = 135
    /// The velocity at the end, in two fields (x and y, always equal here).
    static let velocityFields: [UInt32] = [129, 130]
    /// Set by a trackpad whose deltas are inverted (natural scrolling). It changes how the
    /// Dock reads a pinch, not these two kinds; 1 for vertical and 0 for horizontal are the
    /// values whose directions were checked on real Macs (see `Frame.progress`).
    static let invertedFromDeviceField: UInt32 = 136
    /// A field a trackpad's gesture events carry with this value. Its meaning is unknown; it
    /// is copied because it costs nothing.
    static let unknownField: UInt32 = 41
    static let unknownFieldValue: Int64 = 33231
    /// The event types: a swipe event, then a plain gesture event after it.
    static let swipeEventType: Int64 = 30
    static let gestureEventType: Int64 = 29

    /// The two events one frame posts with the `eventFields` method, in the order to post
    /// them: the swipe event, then the gesture event the Dock expects after it. Both carry
    /// `userData`, so a tap of ours that sees them can tell they are ours. Pure: nothing is
    /// posted here.
    static func events(for frame: Frame, userData: Int64) -> [CGEvent] {
        guard let swipe = CGEvent(source: nil), let companion = CGEvent(source: nil) else { return [] }
        func field(_ raw: UInt32) -> CGEventField { CGEventField(rawValue: raw)! }

        swipe.setIntegerValueField(field(typeField), value: swipeEventType)
        swipe.setIntegerValueField(field(gestureTypeField), value: dockSwipeGestureType)
        for raw in phaseFields { swipe.setIntegerValueField(field(raw), value: frame.phase.rawValue) }
        for raw in kindFields { swipe.setIntegerValueField(field(raw), value: frame.kind.rawValue) }
        let kindBits = Double(Float32(bitPattern: UInt32(frame.kind.rawValue)))
        for raw in kindAsFloatBitsFields { swipe.setDoubleValueField(field(raw), value: kindBits) }
        swipe.setDoubleValueField(field(progressField), value: frame.progress)
        swipe.setIntegerValueField(field(progressFloatBitsField),
                                   value: Int64(Float32(frame.progress).bitPattern))
        swipe.setIntegerValueField(field(invertedFromDeviceField), value: frame.kind == .vertical ? 1 : 0)
        if frame.phase.isEnd {
            for raw in velocityFields { swipe.setDoubleValueField(field(raw), value: frame.velocity) }
        }
        swipe.setIntegerValueField(field(unknownField), value: unknownFieldValue)

        companion.setIntegerValueField(field(typeField), value: gestureEventType)
        companion.setIntegerValueField(field(unknownField), value: unknownFieldValue)

        for event in [swipe, companion] { event.setIntegerValueField(.eventSourceUserData, value: userData) }
        return [swipe, companion]
    }

    /// How far the pointer must go for the swipe to go a given way: progress per point of
    /// pointer movement, for each kind. Taken when a hold starts, from the screen under the
    /// pointer (`current`).
    struct Scale: Equatable, Sendable {
        var horizontal: Double
        var vertical: Double

        func perPoint(_ kind: Kind) -> Double { kind == .horizontal ? horizontal : vertical }

        /// The gap the Dock draws between two Spaces as they slide, in points.
        static let spaceGap: Double = 63
        /// What `perSpace` assumes when the number of Spaces can't be read: three.
        static let assumedSpaces = 3

        /// The horizontal progress of one whole Space. It depends on how many Spaces the
        /// display has: 2 with one or two, then 1 + 1/(n - 1), down towards 1.
        static func perSpace(_ spaces: Int) -> Double {
            spaces <= 2 ? 2 : 1 + 1 / Double(spaces - 1)
        }

        /// The scale on a screen of `size` with `spaces` Spaces (nil when unknown). The
        /// desktop then slides with the pointer, a whole Space for the screen's width and the
        /// gap after it, and Mission Control opens fully over the screen's height. Both are
        /// starting points that need trying on real hardware: they make a long movement on a
        /// wide screen, and only a flick or most of the way finishes a swipe.
        static func screen(size: CGSize, spaces: Int?) -> Scale {
            let width = max(size.width, 1), height = max(size.height, 1)
            return Scale(horizontal: perSpace(spaces ?? assumedSpaces) / (width + spaceGap),
                         vertical: 1 / height)
        }

        /// The scale for the screen under the pointer now. Main thread only, as the tap is.
        static func current() -> Scale {
            let screen: (size: CGSize, displayID: CGDirectDisplayID?) = MainActor.assumeIsolated {
                let pointer = NSEvent.mouseLocation
                let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
                let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                return (screen?.frame.size ?? CGSize(width: 1440, height: 900),
                        (number as? NSNumber).map { CGDirectDisplayID($0.uint32Value) })
            }
            return Scale.screen(size: screen.size, spaces: screen.displayID.flatMap(ManagedSpaces.count(onDisplay:)))
        }
    }
}

/// How many Spaces a display has, from the window server's own list. Private API, looked up
/// at run time so a macOS without it only loses the count (`Scale.assumedSpaces`).
private enum ManagedSpaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let functions: (MainConnection, CopyDisplaySpaces)? = {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(everywhere, "CGSMainConnectionID"),
              let copy = dlsym(everywhere, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(copy, to: CopyDisplaySpaces.self))
    }()

    /// The display's Spaces, or nil when the list can't be read. With "Displays have
    /// separate Spaces" off there is one entry for every display.
    static func count(onDisplay displayID: CGDirectDisplayID) -> Int? {
        guard let (connection, copy) = functions,
              let displays = copy(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let entry: [String: Any]?
        if displays.count == 1 {
            entry = displays.first
        } else {
            let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
            let name = uuid.map { CFUUIDCreateString(nil, $0) as String }
            entry = displays.first { ($0["Display Identifier"] as? String) == name }
        }
        return (entry?["Spaces"] as? [Any])?.count
    }
}

extension DockSwipe {
    /// What the `attachedHIDEvent` method attaches for one frame: an IOHIDEvent of the dock
    /// swipe type, as a trackpad's own events carry it on macOS 27, with a velocity event as
    /// its child at the end. Pure, so tests check it on any Mac; `AttachedEvent` makes it.
    ///
    /// The type and field numbers are Apple's own, from IOHIDFamily's open-source
    /// IOHIDEventTypes.h (an event field is its type << 16 | an index); which of them the Dock
    /// needs, and how they are signed, comes from the projects credited in NOTICE.md.
    struct HIDPayload: Equatable, Sendable {
        /// kIOHIDEventTypeDockSwipe.
        static let dockSwipeType: UInt32 = 23
        /// kIOHIDEventTypeVelocity.
        static let velocityType: UInt32 = 9
        /// kIOHIDEventFieldDockSwipeMotion: the swipe's kind (`Kind`), an integer.
        static let motionField: UInt32 = dockSwipeType << 16 | 1
        /// kIOHIDEventFieldDockSwipeProgress: the progress, set as a double. IOKit keeps it in
        /// 16.16 fixed point, so it reads back to within 1/65536.
        static let progressField: UInt32 = dockSwipeType << 16 | 2
        /// kIOHIDEventFieldDockSwipeFlavor: who the swipe is for, an integer.
        static let flavorField: UInt32 = dockSwipeType << 16 | 5
        /// kIOHIDGestureFlavorDockPrimary: the Dock's three or four finger swipe.
        static let dockFlavor = 3
        /// kIOHIDEventFieldVelocityX and Y, both set to the velocity (Z stays 0).
        static let velocityFields: [UInt32] = [velocityType << 16 | 0, velocityType << 16 | 1]
        /// kIOHIDEventEventOptionPhaseShift: the phase (`Phase`) sits in the event flags'
        /// top byte.
        static let phaseShift: UInt32 = 24

        /// The event flags: the phase, shifted.
        let flags: UInt32
        let motion: Int
        /// `Frame.progress`, signed the way macOS 27 reads it (`orientation`).
        let progress: Double
        /// The velocity child's value, signed with the progress: on an end only, nil before.
        /// In progress per second, as the fields method sends it (`Frame.velocity`). Which unit
        /// macOS 27 expects isn't known: Mac Mouse Fix sends about 100 times the last step and
        /// says it isn't sure either.
        let velocity: Double?

        /// `naturalScrolling`: the setting as the swipe began (`DockGestures.naturalScrolling`).
        init(_ frame: Frame, naturalScrolling: Bool) {
            let orientation = Self.orientation(naturalScrolling: naturalScrolling)
            flags = UInt32(frame.phase.rawValue) << Self.phaseShift
            motion = Int(frame.kind.rawValue)
            progress = orientation * frame.progress
            velocity = frame.phase.isEnd ? orientation * frame.velocity : nil
        }

        /// What `Frame.progress` is multiplied by. The fields method sends `Frame.progress` as
        /// it is (its sign was checked on 26.3). Against that, macOS 27 reads the attached
        /// progress the other way while Natural scrolling is on (the macOS default), and the
        /// same way while it is off: seen on 27.0.1 with both settings, 14 of 14 Space switches,
        /// in OpenLogi's pull request 1703, and what Mac Mouse Fix's own macOS 27 path does. So
        /// the swipe still follows the slots. The velocity is signed with the progress, or the
        /// end rebounds (seen by a companion fix for Mac Mouse Fix on macOS 27; NOTICE.md).
        static func orientation(naturalScrolling: Bool) -> Double { naturalScrolling ? -1 : 1 }
    }

    /// The private calls the `attachedHIDEvent` method makes, looked up once at run time
    /// (`dlopen` and `dlsym`), so a macOS that lacks one only loses the method
    /// (`missingSymbol`) and keeps the keyboard shortcuts.
    ///
    /// Ownership (measured on macOS 27.2.1 with a process that posted nothing):
    /// IOHIDEventCreate follows the Create rule, so `event(for:userData:)` releases each
    /// IOHIDEvent it makes. IOHIDEventAppendEvent retains the child it is given, so the
    /// velocity event is released once appended. SLEventSetIOHIDEvent keeps a copy of the
    /// IOHIDEvent in the CGEvent (its retain count doesn't change, and the CGEvent's event reads
    /// back as a different object with the same fields), so the dock swipe event is released
    /// once attached and the CGEvent then owns everything the frame needs. 200,000 events made
    /// this way grew the heap by under 200 bytes.
    enum AttachedEvent {
        private typealias Create = @convention(c) (CFAllocator?, UInt32, UInt64, UInt32) -> UnsafeMutableRawPointer?
        private typealias SetFlags = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Void
        private typealias SetInteger = @convention(c) (UnsafeMutableRawPointer, UInt32, CFIndex) -> Void
        private typealias SetDouble = @convention(c) (UnsafeMutableRawPointer, UInt32, Double) -> Void
        private typealias Append = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer, UInt32) -> Void
        private typealias Attach = @convention(c) (CGEvent, UnsafeMutableRawPointer) -> Void

        private struct Calls: Sendable {
            /// IOHIDEventCreate(allocator, type, timestamp, options), +1.
            let create: Create
            /// IOHIDEventSetEventFlags(event, flags).
            let setFlags: SetFlags
            /// IOHIDEventSetIntegerValue(event, field, value).
            let setInteger: SetInteger
            /// IOHIDEventSetDoubleValue(event, field, value).
            let setDouble: SetDouble
            /// IOHIDEventAppendEvent(parent, child, options).
            let append: Append
            /// SLEventSetIOHIDEvent(cgEvent, hidEvent), SkyLight's.
            let attach: Attach
        }

        static let ioKitPath = "/System/Library/Frameworks/IOKit.framework/IOKit"
        static let skyLightPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

        /// The calls, or the first one that didn't resolve, as "name (framework)". The
        /// handles stay open for the life of the app.
        private static let calls: Result<Calls, MissingSymbol> = {
            guard let ioKit = dlopen(ioKitPath, RTLD_LAZY) else { return .failure(MissingSymbol("IOKit (dlopen)")) }
            guard let skyLight = dlopen(skyLightPath, RTLD_LAZY) else {
                return .failure(MissingSymbol("SkyLight (dlopen)"))
            }
            func look<T>(_ name: String, in handle: UnsafeMutableRawPointer, _ framework: String,
                         as type: T.Type) throws(MissingSymbol) -> T {
                guard let pointer = dlsym(handle, name) else { throw MissingSymbol("\(name) (\(framework))") }
                return unsafeBitCast(pointer, to: type)
            }
            do throws(MissingSymbol) {
                return .success(Calls(
                    create: try look("IOHIDEventCreate", in: ioKit, "IOKit", as: Create.self),
                    setFlags: try look("IOHIDEventSetEventFlags", in: ioKit, "IOKit", as: SetFlags.self),
                    setInteger: try look("IOHIDEventSetIntegerValue", in: ioKit, "IOKit", as: SetInteger.self),
                    setDouble: try look("IOHIDEventSetDoubleValue", in: ioKit, "IOKit", as: SetDouble.self),
                    append: try look("IOHIDEventAppendEvent", in: ioKit, "IOKit", as: Append.self),
                    attach: try look("SLEventSetIOHIDEvent", in: skyLight, "SkyLight", as: Attach.self)))
            } catch {
                return .failure(error)
            }
        }()

        struct MissingSymbol: Error {
            let description: String
            init(_ description: String) { self.description = description }
        }

        /// The first private call that didn't resolve, or nil when all of them did.
        static var missingSymbol: String? {
            if case .failure(let missing) = calls { return missing.description }
            return nil
        }

        /// The one event a frame posts with this method: an event of type 30 carrying
        /// `userData`, with `payload` attached. Nil when a call is missing or IOKit can't make
        /// the event. Nothing is posted here.
        static func event(for payload: HIDPayload, userData: Int64) -> CGEvent? {
            // Timestamp 0 and sender 0, as Mac Mouse Fix's macOS 27 events have: a test in its
            // pull request 2025 found a real timestamp made no difference.
            guard case .success(let call) = calls, let event = CGEvent(source: nil),
                  let swipe = call.create(nil, HIDPayload.dockSwipeType, 0, 0) else { return nil }
            defer { release(swipe) }
            // The CGEvent's own fields first: written after the attach, a field didn't keep
            // its new value on macOS 27.2.1.
            event.setIntegerValueField(CGEventField(rawValue: DockSwipe.typeField)!, value: DockSwipe.swipeEventType)
            event.setIntegerValueField(.eventSourceUserData, value: userData)
            call.setFlags(swipe, payload.flags)
            call.setInteger(swipe, HIDPayload.motionField, payload.motion)
            call.setInteger(swipe, HIDPayload.flavorField, HIDPayload.dockFlavor)
            call.setDouble(swipe, HIDPayload.progressField, payload.progress)
            // Without the velocity the end still ends; the Dock then has no speed to go on.
            if let velocity = payload.velocity, let child = call.create(nil, HIDPayload.velocityType, 0, 0) {
                for field in HIDPayload.velocityFields { call.setDouble(child, field, velocity) }
                call.append(swipe, child, 0)
                release(child)
            }
            call.attach(event, swipe)
            return event
        }

        /// Gives up the reference IOHIDEventCreate returned.
        private static func release(_ event: UnsafeMutableRawPointer) {
            Unmanaged<AnyObject>.fromOpaque(event).release()
        }
    }
}

/// One of the four system presets a gesture slot can hold that follow the pointer
/// (`DockSwipeTracker`). A slot holds a preset as the very value the menu put there
/// (`RemapPreset.action`), name included: that is what tells it from the same keys recorded
/// as a custom shortcut, which stays a plain keystroke. The flags may lack Fn and numeric pad
/// (`ButtonRemapper.postedFlags` adds them anyway). A preset renamed later must keep
/// matching values saved under its old name here.
enum SystemSwipe: CaseIterable, Sendable {
    case missionControl, appExpose, spaceLeft, spaceRight

    /// The preset's id in `ButtonRemapper.presets`.
    var presetID: String {
        switch self {
        case .missionControl: "missionControl"
        case .appExpose: "appExpose"
        case .spaceLeft: "spaceLeft"
        case .spaceRight: "spaceRight"
        }
    }

    var kind: DockSwipe.Kind {
        switch self {
        case .missionControl, .appExpose: .vertical
        case .spaceLeft, .spaceRight: .horizontal
        }
    }

    /// The sign of the progress that heads for this one (`DockSwipe.Frame.progress`).
    var progressSign: Double {
        switch self {
        case .missionControl, .spaceLeft: -1
        case .appExpose, .spaceRight: 1
        }
    }

    /// The same swipe the other way.
    var opposite: SystemSwipe {
        switch self {
        case .missionControl: .appExpose
        case .appExpose: .missionControl
        case .spaceLeft: .spaceRight
        case .spaceRight: .spaceLeft
        }
    }

    /// The system swipe `action` is, or nil for any other action.
    init?(_ action: RemapAction) {
        guard case .keystroke(let keyCode, let modifiers, let name) = action else { return nil }
        let flags = ButtonRemapper.postedFlags(keyCode: keyCode, saved: CGEventFlags(rawValue: modifiers))
        let match = Self.allCases.first { swipe in
            guard let preset = ButtonRemapper.presets.first(where: { $0.id == swipe.presetID }) else { return false }
            return preset.keyCode == keyCode && preset.name == name
                && ButtonRemapper.postedFlags(keyCode: keyCode, saved: preset.flags) == flags
        }
        guard let match else { return nil }
        self = match
    }
}

/// The system swipe each direction of a gesture holds, if any. Worked out once when a hold
/// starts, so the pointer's events only read it.
struct SystemSwipeSlots: Equatable, Sendable {
    var up: SystemSwipe?
    var down: SystemSwipe?
    var left: SystemSwipe?
    var right: SystemSwipe?

    init(up: SystemSwipe? = nil, down: SystemSwipe? = nil, left: SystemSwipe? = nil, right: SystemSwipe? = nil) {
        self.up = up; self.down = down; self.left = left; self.right = right
    }

    init(_ bindings: GestureBindings) {
        self.init(up: SystemSwipe(bindings.up), down: SystemSwipe(bindings.down),
                  left: SystemSwipe(bindings.left), right: SystemSwipe(bindings.right))
    }

    var isEmpty: Bool { up == nil && down == nil && left == nil && right == nil }

    func contains(_ swipe: SystemSwipe) -> Bool { [up, down, left, right].contains(swipe) }

    /// The same slots with `swipe` taken out wherever it is: those directions become ordinary
    /// actions again, fired once by the discrete swipe.
    func removing(_ swipe: SystemSwipe) -> SystemSwipeSlots {
        SystemSwipeSlots(up: up == swipe ? nil : up, down: down == swipe ? nil : down,
                         left: left == swipe ? nil : left, right: right == swipe ? nil : right)
    }

    subscript(direction: GestureDirection) -> SystemSwipe? {
        switch direction {
        case .up: up
        case .down: down
        case .left: left
        case .right: right
        }
    }
}

/// Turns the pointer movement of one gesture-button hold into a dock swipe (`DockSwipe.Frame`)
/// when the way it starts going is a system swipe (`SystemSwipe`). Pure and O(1) per event:
/// the remapper feeds it every movement with the time, and posts what it returns.
///
/// Inside `deadZone` nothing happens, so a click's drift is still a click. Past it the
/// direction of the larger axis decides: a system swipe there begins at once, locks that axis
/// for the rest of the hold, as on a trackpad, and follows every movement along it, backwards
/// too. Towards anything else the hold waits: it becomes the discrete swipe's
/// (`GestureRecognizer`) as that fires, at `GestureRecognizer.threshold` of the same net
/// movement, and this does nothing more. Until then it can still turn towards a system swipe,
/// so the two never disagree on which way a hold went: a hold that starts 13 points towards
/// Launchpad and then goes up opens Mission Control under the pointer, not with its shortcut.
///
/// The sign follows the slots, not the screen: moving towards the slot that holds Space Left
/// heads for the Space on the left, whichever slot that is. Moving back past the start goes
/// on into the opposite slot's swipe when that is the same swipe the other way (Space Right
/// opposite Space Left, App Exposé opposite Mission Control). When the opposite slot is
/// anything else (another action, None, or the other kind of swipe, which can't take over a
/// swipe already under way), the progress stops at zero instead: the swipe can be taken back,
/// but not turned into something else.
struct DockSwipeTracker: Equatable, Sendable {
    /// How far, in points, the pointer must go along one axis before the hold is a swipe.
    /// Above a click's drift, below the discrete swipe's `GestureRecognizer.threshold`.
    static let deadZone: Double = 12
    /// The least time between two `changed` frames. A mouse polling at 1000 Hz would
    /// otherwise send the Dock eight frames for every one a 120 Hz display shows; one polling
    /// at 125 Hz, as over Bluetooth, keeps every frame. The end always carries the latest
    /// progress, so nothing is lost.
    static let minimumFrameInterval: TimeInterval = 1.0 / 240
    /// How quickly the velocity forgets older movement, in seconds.
    static let velocitySmoothing: TimeInterval = 0.05
    /// How fast, in points per second, the pointer must be heading back towards the start as
    /// the button comes up for the swipe to be cancelled (`end(at:)`). Slower is a drift: a
    /// hand that settles and then nudges back a point or a few reads as up to about 60 points
    /// per second at the release (five one-point reports 8 ms apart), and a single point after
    /// a pause as under one. A hand that really goes back reads as several hundred (50 points
    /// in 40 ms as about 600). The pointer's speed, not the progress's, so it is the same on
    /// every screen and for every number of Spaces.
    static let minimumBackSpeed: Double = 100

    enum State: Equatable, Sendable {
        /// Still inside the dead zone, or past it towards a slot that isn't a system swipe
        /// before the discrete swipe fired.
        case undecided
        /// The discrete swipe fired, the way of a slot that isn't a system swipe: the hold is
        /// its for good.
        case discrete
        /// A dock swipe has begun and not ended.
        case swiping
        /// Its end (or cancel) was returned.
        case finished
    }

    let slots: SystemSwipeSlots
    let scale: DockSwipe.Scale
    private(set) var state = State.undecided
    /// The swipe of the slot the pointer first went towards, once one began.
    private(set) var swipe: SystemSwipe?
    /// The progress so far (`DockSwipe.Frame.progress`).
    private(set) var progress: Double = 0
    /// When the pointer last moved.
    private var lastMoveAt: TimeInterval
    /// Net movement while undecided.
    private var dx: Double = 0
    private var dy: Double = 0
    /// Smoothed pointer velocity in points per second, both axes from the start of the hold,
    /// and movement not yet in it (`trackVelocity`).
    private var velocityX: Double = 0
    private var velocityY: Double = 0
    private var unmeasuredX: Double = 0
    private var unmeasuredY: Double = 0
    /// The locked axis is the horizontal one.
    private var horizontalAxis = true
    /// Progress per point of movement along the locked axis, signed for the slots.
    private var gain: Double = 0
    /// The sign the progress must keep, or 0 when it may cross the start (see above).
    private var keepSign: Double = 0
    private var lastFrameAt: TimeInterval = 0

    init(slots: SystemSwipeSlots, scale: DockSwipe.Scale, at time: TimeInterval) {
        self.slots = slots
        self.scale = scale
        self.lastMoveAt = time
    }

    var isSwiping: Bool { state == .swiping }

    /// Adds a movement (CGEvent deltas: y grows downward) made at `time` (seconds, any
    /// monotonic clock). Returns the frame to post: `began` as the hold, past the dead zone,
    /// heads for a system swipe, then `changed` as it moves on, at most every
    /// `minimumFrameInterval`. Nil otherwise.
    mutating func move(dx: Double, dy: Double, at time: TimeInterval) -> DockSwipe.Frame? {
        trackVelocity(dx: dx, dy: dy, at: time)
        switch state {
        case .undecided:
            self.dx += dx
            self.dy += dy
            return lockIfPastDeadZone(at: time)
        case .swiping:
            let moved = clamped(progress + gain * (horizontalAxis ? dx : dy))
            guard moved != progress, let swipe else { return nil }
            progress = moved
            guard time - lastFrameAt >= Self.minimumFrameInterval else { return nil }
            lastFrameAt = time
            return DockSwipe.Frame(kind: swipe.kind, phase: .changed, progress: progress)
        case .discrete, .finished:
            return nil
        }
    }

    private mutating func lockIfPastDeadZone(at time: TimeInterval) -> DockSwipe.Frame? {
        let horizontal = abs(dx), vertical = abs(dy)
        guard max(horizontal, vertical) > Self.deadZone else { return nil }
        // An exact diagonal goes to the horizontal axis, as in `GestureRecognizer`.
        let horizontalAxis = horizontal >= vertical
        let direction: GestureDirection = horizontalAxis ? (dx > 0 ? .right : .left) : (dy > 0 ? .down : .up)
        guard let swipe = slots[direction] else {
            // The remapper feeds `GestureRecognizer` the same movement until a swipe begins,
            // so this is the very move it fires on, the same way.
            if max(horizontal, vertical) >= GestureRecognizer.threshold { state = .discrete }
            return nil
        }
        self.horizontalAxis = horizontalAxis
        // Pointer deltas grow right and down; the gain turns them into progress that heads
        // for this slot's swipe when the pointer goes this slot's way.
        let pointerSign: Double = direction == .right || direction == .down ? 1 : -1
        gain = swipe.progressSign * pointerSign * scale.perPoint(swipe.kind)
        keepSign = slots[direction.opposite] == swipe.opposite ? 0 : swipe.progressSign
        self.swipe = swipe
        state = .swiping
        // The dead zone's movement counts, so the desktop is where the pointer is.
        progress = gain * (horizontalAxis ? dx : dy)
        lastFrameAt = time
        return DockSwipe.Frame(kind: swipe.kind, phase: .began, progress: progress)
    }

    /// An exponential average of the pointer's speed, weighted by time: steady movement reads
    /// as its own speed, whatever the polling rate. Movement that comes with no time since the
    /// last (two events handled together) waits and counts with the next.
    private mutating func trackVelocity(dx: Double, dy: Double, at time: TimeInterval) {
        unmeasuredX += dx
        unmeasuredY += dy
        let elapsed = time - lastMoveAt
        guard elapsed > 0 else { return }
        let keep = exp(-elapsed / Self.velocitySmoothing)
        velocityX = velocityX * keep + (1 - keep) * unmeasuredX / elapsed
        velocityY = velocityY * keep + (1 - keep) * unmeasuredY / elapsed
        unmeasuredX = 0
        unmeasuredY = 0
        lastMoveAt = time
    }

    private func clamped(_ value: Double) -> Double {
        keepSign == 0 ? value : keepSign * max(keepSign * value, 0)
    }

    /// The hold is over at `time`: the button came up. Returns the frame that ends the swipe,
    /// nil when none began. `ended` carries the velocity, which fades the longer the pointer
    /// has been still before `time`, so a flick finishes and a stop leaves it to the progress.
    /// `cancelled` when the pointer was on its way back towards the start at
    /// `minimumBackSpeed` or faster, or is there: the swipe snaps back, as a trackpad's does
    /// when the fingers come back before lifting. Slower than that the hand counts as still,
    /// so settling and nudging back a point doesn't undo a swipe that is nearly done: it ends
    /// with no velocity, and the Dock goes by the progress. Its slight speed back isn't sent,
    /// as a velocity against the progress makes the end rebound (see `HIDPayload.orientation`).
    mutating func end(at time: TimeInterval) -> DockSwipe.Frame? {
        guard state == .swiping, let swipe else { return nil }
        state = .finished
        let fade = exp(-max(time - lastMoveAt, 0) / Self.velocitySmoothing)
        let pointerSpeed = (horizontalAxis ? velocityX : velocityY) * fade
        var velocity = gain * pointerSpeed
        let headingBack = velocity * progress < 0
        let goingBack = headingBack && abs(pointerSpeed) >= Self.minimumBackSpeed
        if headingBack, !goingBack { velocity = 0 }
        let phase: DockSwipe.Phase = progress == 0 || goingBack ? .cancelled : .ended
        return DockSwipe.Frame(kind: swipe.kind, phase: phase, progress: progress, velocity: velocity)
    }
}

private extension GestureDirection {
    var opposite: GestureDirection {
        switch self {
        case .up: .down
        case .down: .up
        case .left: .right
        case .right: .left
        }
    }
}

/// Where the remapper's dock swipes go: the frames, and the scale to make them with. Tests
/// pass a recorder; the app passes `system(userData:)`.
struct DockSwipeOutput {
    let send: (DockSwipe.Frame) -> Void
    /// The scale for a hold starting now (`DockSwipe.Scale.current`).
    let scale: () -> DockSwipe.Scale
    /// Whether the Dock acts on a swipe now, as its trackpad gesture is on
    /// (`DockGestures.isEnabled`). Asked as each hold starts, once for each swipe its slots
    /// hold. Tests say yes to all unless they test the other way, so none reads this Mac's
    /// settings.
    let enabled: (SystemSwipe) -> Bool

    init(send: @escaping (DockSwipe.Frame) -> Void, scale: @escaping () -> DockSwipe.Scale,
         enabled: @escaping (SystemSwipe) -> Bool = { _ in true }) {
        self.send = send
        self.scale = scale
        self.enabled = enabled
    }

    /// Posts to the session by this Mac's method (`DockSwipe.method`), or nil where it has
    /// none (`DockSwipe.isSupported`), whose system swipes stay keyboard shortcuts. Nil under
    /// XCTest too (`underXCTest`): a test that makes a remapper without an `actionEmitter` and
    /// drives a hold would otherwise open Mission Control or switch Spaces on the Mac running
    /// it. Tests that want the swipes pass their own recorder.
    static func system(userData: Int64) -> DockSwipeOutput? {
        guard !underXCTest else { return nil }
        guard let method = DockSwipe.method else {
            GestureDebugLog.log("SWIPE method: none, \(DockSwipe.AttachedEvent.missingSymbol ?? "a private call")"
                + " did not resolve, so the four system swipes stay keyboard shortcuts")
            return nil
        }
        let poster = DockSwipePoster(userData: userData, method: method)
        return DockSwipeOutput(send: poster.post, scale: DockSwipe.Scale.current,
                               enabled: DockGestures.isEnabled)
    }

    /// Whether this process runs tests: XCTest is loaded in it. Never in the app, which
    /// doesn't link it.
    static let underXCTest = NSClassFromString("XCTestCase") != nil
}

/// The trackpad gesture settings the Dock goes by before it acts on a dock swipe. While the
/// gesture for a swipe is off in System Settings › Trackpad › More Gestures, the Dock ignores
/// that swipe entirely, from a mouse too, so its preset falls back to its keyboard shortcut
/// (`ButtonRemapper.dockSwipeTracker(for:)`). Seen for App Exposé on macOS 26.3, and for
/// Mission Control and the Spaces on macOS 27.2.1 with a Cobra HyperSpeed, where both did
/// nothing. Which settings these are, where they live and what one never written means all
/// come from the macOS 27.2.1 Dock, seen in its binary: `isEnabled(_:)` asks the same values
/// the same way. An earlier Dock may read them differently or not at all; there a swipe whose
/// gesture is off only loses following the pointer, as its shortcut still works. Natural
/// scrolling is here too: macOS 27 signs an attached swipe by it
/// (`DockSwipe.HIDPayload.orientation`).
enum DockGestures {
    static let dockDomain = "com.apple.dock"
    /// More Gestures › Mission Control, in `dockDomain`. On out of the box: the Dock reads a
    /// value never written as on.
    static let missionControlKey = "showMissionControlGestureEnabled"
    /// More Gestures › App Exposé, in `dockDomain`. Off out of the box: the Dock reads a value
    /// never written as off.
    static let appExposeKey = "showAppExposeGestureEnabled"
    /// More Gestures › Swipe between full-screen applications, which is the Spaces swipe: one
    /// key for three fingers and one for four, in the global domain for this Mac only (what
    /// `defaults -currentHost read -g` shows). The trackpad's own domains have them too, but
    /// those aren't what the Dock reads.
    static let fullScreenSwipeKeys = ["com.apple.trackpad.threeFingerHorizSwipeGesture",
                                      "com.apple.trackpad.fourFingerHorizSwipeGesture"]
    /// A `fullScreenSwipeKeys` value that gives those fingers the full-screen swipe. 1 is
    /// swiping between pages, 0 nothing.
    static let fullScreenSwipe = 2
    /// System Settings › Mouse (and Trackpad) › Natural scrolling, in the global domain.
    static let naturalScrollingKey = "com.apple.swipescrolldirection"

    /// Whether the Dock acts on `swipe` now. Read fresh each time: the settings can change in
    /// System Settings while MacRazer runs.
    static func isEnabled(_ swipe: SystemSwipe) -> Bool {
        switch swipe {
        case .missionControl: isOn(dockValue(missionControlKey), unset: true)
        case .appExpose: isOn(dockValue(appExposeKey))
        case .spaceLeft, .spaceRight: swipesBetweenSpaces(fullScreenSwipeKeys.map(globalValueForThisMac))
        }
    }

    private static func dockValue(_ key: String) -> Any? {
        let domain = dockDomain as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key as CFString, domain)
    }

    /// A global value from this Mac's own domain and no other, as the Dock reads the
    /// full-screen swipe: a value saved for every Mac doesn't count.
    private static func globalValueForThisMac(_ key: String) -> Any? {
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication,
                                      kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }

    /// Read fresh each time, as `isEnabled`.
    static func naturalScrolling() -> Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return isNaturalScrolling(CFPreferencesCopyAppValue(naturalScrollingKey as CFString,
                                                            kCFPreferencesAnyApplication))
    }

    /// A stored value as a switch: on or off for a number or boolean, and `unset` for a value
    /// never written (or not a number), which is the gesture's macOS default as the Dock has
    /// it: off for App Exposé, on for Mission Control.
    static func isOn(_ value: Any?, unset: Bool = false) -> Bool {
        (value as? NSNumber)?.boolValue ?? unset
    }

    /// Whether the Spaces swipe is on, from the `fullScreenSwipeKeys` values in order: one of
    /// them is `fullScreenSwipe`, as the Dock decides. A value never written counts as
    /// neither, as in the Dock, so with both unwritten the Spaces are shortcuts. That costs
    /// little if the Dock would have taken the swipe after all: the shortcut still switches
    /// Space, only without following the pointer.
    static func swipesBetweenSpaces(_ values: [Any?]) -> Bool {
        values.contains { $0 as? Int == fullScreenSwipe }
    }

    /// Natural scrolling is on unless stored as off: macOS doesn't write the key until the
    /// setting is first changed, and it is on out of the box.
    static func isNaturalScrolling(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? true
    }
}

/// Posts dock swipe frames at the session, as a trackpad's arrive, by this Mac's method
/// (`DockSwipe.Method`): two events a frame with the CGEvent fields, one with an attached
/// IOHIDEvent. Main thread only, like the tap that drives it.
///
/// Under load the Dock can miss an end, which leaves the desktop stuck halfway between two
/// Spaces until the next swipe. So each end goes out again `endRepeats` later. The next
/// swipe's start stops any repeat still waiting: a late end would cut that swipe short. Mac
/// Mouse Fix repeats its ends on macOS 27 too, without knowing whether that is still needed
/// there, so this does the same.
final class DockSwipePoster: @unchecked Sendable {
    static let endRepeats: [TimeInterval] = [0.2, 0.5]

    let method: DockSwipe.Method
    private let userData: Int64
    private let naturalScrolling: () -> Bool
    private let send: (CGEvent) -> Void
    /// Natural scrolling as the swipe under way began, for the attached method's sign
    /// (`DockSwipe.HIDPayload.orientation`): one swipe keeps one sign. On until a swipe begins,
    /// the macOS default.
    private var natural = true
    /// The last end's events, and the timers that post them again. Readable so tests can
    /// see them waiting and fire them.
    private var lastEnd: [CGEvent] = []
    private(set) var repeatTimers: [Timer] = []

    /// `naturalScrolling` is asked as each swipe begins, and only by the attached method.
    init(userData: Int64, method: DockSwipe.Method,
         naturalScrolling: @escaping () -> Bool = DockGestures.naturalScrolling,
         send: @escaping (CGEvent) -> Void = { $0.post(tap: .cgSessionEventTap) }) {
        self.userData = userData
        self.method = method
        self.naturalScrolling = naturalScrolling
        self.send = send
        GestureDebugLog.log("SWIPE method: \(method.traceDescription)")
    }

    deinit { repeatTimers.forEach { $0.invalidate() } }

    func post(_ frame: DockSwipe.Frame) {
        if frame.phase == .began || frame.phase.isEnd { stopRepeats() }
        if frame.phase == .began, method == .attachedHIDEvent { natural = naturalScrolling() }
        let events = events(for: frame)
        events.forEach(send)
        guard frame.phase.isEnd else { return }
        lastEnd = events
        repeatTimers = Self.endRepeats.map { delay in
            let timer = Timer(timeInterval: delay, repeats: false) { [weak self] timer in self?.repeatEnd(timer) }
            // Common modes, as the tap's source: the repeat still goes while a menu is tracking.
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    /// The events of one frame, by `method`. Nothing is posted here.
    private func events(for frame: DockSwipe.Frame) -> [CGEvent] {
        switch method {
        case .eventFields:
            return DockSwipe.events(for: frame, userData: userData)
        case .attachedHIDEvent:
            let payload = DockSwipe.HIDPayload(frame, naturalScrolling: natural)
            guard let event = DockSwipe.AttachedEvent.event(for: payload, userData: userData) else {
                GestureDebugLog.log("SWIPE \(frame.phase): IOKit made no IOHIDEvent, nothing posted")
                return []
            }
            // Not every `changed`: the tap's hot path. The ButtonRemapper's own SWIPE lines
            // give the progress before it is signed for macOS 27.
            if frame.phase != .changed {
                GestureDebugLog.log("SWIPE attached \(frame.phase) motion=\(payload.motion) "
                    + "progress=\(payload.progress) velocity=\(payload.velocity.map { "\($0)" } ?? "none") "
                    + "natural scrolling \(natural ? "on, sign flipped" : "off, sign kept")")
            }
            return [event]
        }
    }

    private func repeatEnd(_ timer: Timer) {
        guard repeatTimers.contains(where: { $0 === timer }) else { return }
        repeatTimers.removeAll { $0 === timer }
        lastEnd.forEach(send)
        if repeatTimers.isEmpty { lastEnd = [] }
    }

    private func stopRepeats() {
        repeatTimers.forEach { $0.invalidate() }
        repeatTimers = []
        lastEnd = []
    }
}
