// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import IOKit.hid
import XCTest
@testable import MacRazer

/// The device test's side buttons part: what it makes of the mouse's edges and the tap's
/// events, what the report holds, how it reads, and when the part is offered.
final class SideKeyTimingTests: XCTestCase {
    /// About 83 minutes after startup, in nanoseconds.
    private let base: UInt64 = 5_000_000_000_000
    private func ms(_ value: Double) -> UInt64 { base + UInt64(value * 1_000_000) }
    private func us(_ value: Double) -> UInt64 { base + UInt64(value * 1000) }

    private func edge(_ usage: Int, _ isDown: Bool, at: UInt64, arrival: UInt64? = nil, source: Int = 1,
                      page: Int = 0x07, repeated: Bool = false) -> SideKeyEdge {
        SideKeyEdge(page: page, usage: usage, isDown: isDown, at: at, arrival: arrival ?? at + 300_000,
                    source: source, repeated: repeated)
    }

    private func tap(_ usage: Int, _ isDown: Bool, stamp: UInt64, arrival: UInt64, isRepeat: Bool = false,
                     postedBy: String? = nil) -> SideKeyTapEvent {
        SideKeyTapEvent(usage: usage, isDown: isDown, isRepeat: isRepeat, stamp: stamp, arrival: arrival,
                        keyboardType: 40, postedBy: postedBy)
    }

    /// A press of `usage` from the mouse, twice as over Bluetooth, and the tap's events for it.
    private func press(_ usage: Int, at start: Double, tapLag: Double = 0.5, copyGap: Double = 0.3,
                       stampOffset: Double = 0) -> ([SideKeyEdge], [SideKeyTapEvent]) {
        let down = ms(start), up = ms(start + 80)
        let edges = [edge(usage, true, at: down, arrival: down + 200_000),
                     edge(usage, true, at: down + UInt64(copyGap * 1_000_000), arrival: down + 250_000, source: 2),
                     edge(usage, false, at: up, arrival: up + 200_000),
                     edge(usage, false, at: up + UInt64(copyGap * 1_000_000), arrival: up + 250_000, source: 2)]
        let lag = UInt64(tapLag * 1_000_000), offset = UInt64(stampOffset * 1000)
        let taps = [tap(usage, true, stamp: down + offset, arrival: down + 200_000 + lag),
                    tap(usage, false, stamp: up + offset, arrival: up + 200_000 + lag)]
        return (edges, taps)
    }

    private func run(_ presses: [([SideKeyEdge], [SideKeyTapEvent])], extraEdges: [SideKeyEdge] = [],
                     extraTaps: [SideKeyTapEvent] = [], pid: Int = 0x00B5) -> DeviceReport.SideKeysData {
        SideKeyTiming.result(edges: presses.flatMap(\.0) + extraEdges, taps: presses.flatMap(\.1) + extraTaps,
                             channels: [], interfaces: [], productID: pid, numer: 125, denom: 3)
    }

    func testMatchedPressesGiveTheirSpread() throws {
        let data = run([press(0x1E, at: 0, tapLag: 0.3, stampOffset: 0),
                        press(0x1E, at: 300, tapLag: 0.9, stampOffset: 40),
                        press(0x1E, at: 600, tapLag: 0.5, stampOffset: 10)])
        let key = try XCTUnwrap(data.keys.first)
        XCTAssertEqual(key.order, 1)
        XCTAssertEqual(key.index, 1)
        XCTAssertEqual(key.usage, 0x1E)
        XCTAssertEqual(key.downs, 3)
        XCTAssertEqual(key.ups, 3)
        XCTAssertEqual(key.copies, 6)
        XCTAssertEqual(key.copyGapUs, 300)
        XCTAssertEqual(key.matched, 3)
        XCTAssertEqual(key.tapDowns, 3)
        XCTAssertEqual(key.tapUps, 3)
        XCTAssertEqual(key.tapFirst, 0)
        XCTAssertEqual(key.stampUs, .init(min: 0, mid: 10, max: 40))
        XCTAssertEqual(key.arrivalUs, .init(min: 300, mid: 500, max: 900))
        XCTAssertEqual(key.keyboardTypes, [40])
        XCTAssertEqual(data.unmatchedTap, 0)
        XCTAssertEqual(data.unmatchedMouse, 0)
        XCTAssertEqual(data.clock, .init(numer: 125, denom: 3, stamps: "nanoseconds"))
        XCTAssertFalse(data.repeatsFromMouse)
    }

    /// The tap got the key before the mouse's record arrived: counted, and its timing kept,
    /// with the arrival negative.
    func testTheTapFirstIsCounted() throws {
        let down = ms(0)
        let data = run([], extraEdges: [edge(0x1F, true, at: down, arrival: down + 2_000_000),
                                        edge(0x1F, false, at: ms(80), arrival: ms(80) + 200_000)],
                       extraTaps: [tap(0x1F, true, stamp: down, arrival: down + 1_000_000),
                                   tap(0x1F, false, stamp: ms(80), arrival: ms(80) + 500_000)])
        let key = try XCTUnwrap(data.keys.first)
        XCTAssertEqual(key.matched, 0)
        XCTAssertEqual(key.tapFirst, 1)
        XCTAssertEqual(key.tapDowns, 1)
        XCTAssertEqual(key.tapUps, 1)
        XCTAssertEqual(key.arrivalUs, .init(min: -1000, mid: -1000, max: -1000))
        XCTAssertEqual(data.unmatchedTap, 0)
        XCTAssertEqual(data.unmatchedMouse, 0)
        XCTAssertEqual(data.tapFirst, 1)
    }

    func testATapEventWithNoRecordOnlyCounts() {
        let alone = [tap(0x20, true, stamp: ms(0), arrival: ms(0.5)), tap(0x20, false, stamp: ms(50), arrival: ms(50.5)),
                     tap(0x20, true, stamp: ms(400), arrival: ms(400.5), isRepeat: true)]
        let data = run([], extraTaps: alone)
        XCTAssertEqual(data.unmatchedTap, 1, "one down: the repeat and the up follow it")
        XCTAssertTrue(data.keys.isEmpty, "nothing says which key")
        XCTAssertEqual(data.unmatchedMouse, 0)
    }

    /// A key from the mouse, then the same key typed on the keyboard: the second is a count.
    func testAKeyboardPressOfAHeardKeyIsOnlyCounted() throws {
        let data = run([press(0x1E, at: 0)], extraTaps: [tap(0x1E, true, stamp: ms(500), arrival: ms(500.5)),
                                                         tap(0x1E, false, stamp: ms(560), arrival: ms(560.5))])
        let key = try XCTUnwrap(data.keys.first)
        XCTAssertEqual(key.tapDowns, 1)
        XCTAssertEqual(key.tapUps, 1)
        XCTAssertEqual(data.unmatchedTap, 1)
    }

    func testRecordsTheTapNeverSawCountAsUnmatchedMouse() {
        let (edges, _) = press(0x21, at: 0)
        let data = run([(edges, [])])
        XCTAssertEqual(data.keys.first?.downs, 1)
        XCTAssertEqual(data.keys.first?.tapDowns, 0)
        XCTAssertEqual(data.unmatchedMouse, 1)
        XCTAssertNil(data.clock?.stamps, "the tap saw nothing")
    }

    func testKeysAreInTheOrderHeardAndCheckedAgainstTheRow() throws {
        let data = run([press(0x22, at: 0), press(0x1E, at: 200), press(0x04, at: 400)])
        XCTAssertEqual(data.keys.map(\.usage), [0x22, 0x1E], "a key outside the row is only counted")
        XCTAssertEqual(data.keys.map(\.order), [1, 2])
        XCTAssertEqual(data.keys.map(\.index), [5, 1])
        XCTAssertEqual(data.model, .init(inTable: true, rowKeys: 12, rowHeard: 2, extra: 1))
        XCTAssertFalse(try XCTUnwrap(data.model).complete)
    }

    func testAMouseWithNoRowIsTimedToo() throws {
        let data = run([press(0x04, at: 0), press(0x05, at: 200)], pid: 0x008F)
        XCTAssertEqual(data.model, .init(inTable: false))
        XCTAssertEqual(data.keys.map(\.index), [nil, nil])
        XCTAssertEqual(data.matched, 2)
    }

    func testEveryKeyOfTheRowHeardIsComplete() throws {
        let data = run(SideKeys.numberRow.enumerated().map { press($0.element.usage, at: Double($0.offset) * 200) })
        XCTAssertTrue(try XCTUnwrap(data.model).complete)
        XCTAssertEqual(data.matched, 12)
        XCTAssertEqual(data.mouseDowns, 12)
    }

    func testOtherUsagesAreListedOnceAndCapped() {
        var extra: [SideKeyEdge] = []
        for usage in 0..<20 {
            extra.append(edge(0xE9 + usage, true, at: ms(Double(usage) * 10), page: 0x0C))
            extra.append(edge(0xE9 + usage, true, at: ms(Double(usage) * 10 + 500), page: 0x0C))
        }
        extra.append(edge(4, true, at: ms(900), page: 0x09))
        let data = run([], extraEdges: extra)
        XCTAssertEqual(data.other.count, SideKeyTiming.maxOther)
        XCTAssertEqual(data.other.first, "0c:e9")
        XCTAssertEqual(Set(data.other).count, data.other.count)
        XCTAssertTrue(data.keys.isEmpty)
    }

    func testTheMouseRepeatingADownIsNoted() {
        let data = run([press(0x1E, at: 0)], extraEdges: [edge(0x1E, true, at: ms(30), repeated: true)])
        XCTAssertTrue(data.repeatsFromMouse)
        XCTAssertEqual(data.keys.first?.downs, 1)
    }

    func testPostedKeysNameTheAppAndAreNotTimed() {
        let data = run([press(0x1E, at: 0)], extraTaps: [tap(0x1E, true, stamp: 0, arrival: ms(300), postedBy: "Some Remapper"),
                                                         tap(0x1E, true, stamp: 0, arrival: ms(310), postedBy: "Some Remapper")])
        XCTAssertEqual(data.posted, ["Some Remapper"])
        XCTAssertEqual(data.unmatchedTap, 0)
    }

    func testStampsThatReadAsTicksOrNotAtAll() {
        let tickStamp = (ms(0) / 125) * 3
        var data = run([], extraEdges: [edge(0x1E, true, at: ms(0))],
                       extraTaps: [tap(0x1E, true, stamp: tickStamp, arrival: ms(0.5))])
        XCTAssertEqual(data.clock?.stamps, "ticks")
        XCTAssertEqual(data.matched, 1)
        data = run([], extraEdges: [edge(0x1E, true, at: ms(0))], extraTaps: [tap(0x1E, true, stamp: 0, arrival: ms(0.5))])
        XCTAssertEqual(data.clock?.stamps, "unusable")
        XCTAssertEqual(data.matched, 0)
        XCTAssertEqual(data.unmatchedTap, 1)
        data = run([], extraEdges: [edge(0x1E, true, at: ms(0)), edge(0x1F, true, at: ms(100))],
                   extraTaps: [tap(0x1E, true, stamp: 0, arrival: ms(0.5)), tap(0x1F, true, stamp: ms(100), arrival: ms(100.5))])
        XCTAssertEqual(data.clock?.stamps, "mixed")
    }

    /// Nothing in the result can name a key the mouse didn't send.
    func testOnlyKeysFromTheMouseAreNamed() {
        let typed = SideKeys.numberRow.flatMap { key in
            [tap(key.usage, true, stamp: ms(Double(key.index) * 100), arrival: ms(Double(key.index) * 100 + 0.5)),
             tap(key.usage, false, stamp: ms(Double(key.index) * 100 + 50), arrival: ms(Double(key.index) * 100 + 50.5))]
        }
        let data = run([press(0x1E, at: 5000)], extraTaps: typed)
        XCTAssertEqual(data.keys.map(\.usage), [0x1E])
        XCTAssertEqual(data.unmatchedTap, 12)
        XCTAssertTrue(data.other.isEmpty)
        let json = DeviceReportOutput.json(withSideKeys(data), forPublic: false, pretty: false)
        for key in SideKeys.numberRow.dropFirst() {
            XCTAssertFalse(json.contains("\"usage\":\(key.usage)"), "\(key.usage)")
        }
    }

    func testTheKeyboardsAreFoundAmongTheInterfaces() {
        let interfaces = [
            DeviceProbe.Interface(productID: 0xB5, product: "Naga", usagePage: 1, usage: 2, maxFeatureReportSize: 0, maxInputReportSize: 9, transport: "Bluetooth Low Energy"),
            DeviceProbe.Interface(productID: 0xB5, product: "Naga", usagePage: 1, usage: 6, maxFeatureReportSize: 0, maxInputReportSize: 9, transport: "Bluetooth Low Energy"),
            DeviceProbe.Interface(productID: 0xB5, product: "Naga", usagePage: 1, usage: 6, maxFeatureReportSize: 0, maxInputReportSize: 9, transport: "Bluetooth Low Energy"),
        ]
        func channel(_ source: Int, usage: Int, keys: Int) -> SideKeyChannel {
            .init(source: source, transport: "Bluetooth Low Energy", usagePage: 1, usage: usage, maxInputReportSize: 9,
                  maxFeatureReportSize: 0, keyElements: keys, reportIDs: keys > 0 ? [6] : [])
        }
        let found = SideKeyTiming.keyboards([channel(1, usage: 6, keys: 12), channel(2, usage: 2, keys: 0), channel(3, usage: 6, keys: 12),
                                             channel(4, usage: 6, keys: 3)], interfaces: interfaces)
        XCTAssertEqual(found.map(\.interface), [1, 2, nil], "each place once, none left for the third")
        XCTAssertEqual(found.map(\.elements), [12, 12, 3])
        XCTAssertEqual(found.first?.reportIDs, [6])
        let many = (1...12).map { channel($0, usage: 6, keys: 1) }
        XCTAssertEqual(SideKeyTiming.keyboards(many, interfaces: []).count, SideKeyTiming.maxKeyboards)
    }

    /// The Worker refuses a whole report over its limits: at most 8 keyboard types per key, and
    /// a transport of at most 32 characters.
    func testTheBlockStaysWithinTheWorkersLimits() throws {
        let presses = (0..<12).map { i -> ([SideKeyEdge], [SideKeyTapEvent]) in
            let (edges, taps) = press(0x1E, at: Double(i) * 300)
            return (edges, taps.map {
                SideKeyTapEvent(usage: $0.usage, isDown: $0.isDown, isRepeat: $0.isRepeat, stamp: $0.stamp,
                                arrival: $0.arrival, keyboardType: 40 + i, postedBy: nil)
            })
        }
        let key = try XCTUnwrap(run(presses).keys.first)
        XCTAssertEqual(key.matched, 12)
        XCTAssertEqual(key.keyboardTypes, Array(40..<48))

        let long = SideKeyChannel(source: 1, transport: String(repeating: "x", count: 40), usagePage: 1, usage: 6,
                                  maxInputReportSize: 9, maxFeatureReportSize: 0, keyElements: 12, reportIDs: [6])
        XCTAssertEqual(SideKeyTiming.keyboards([long], interfaces: []).first?.transport?.count, SideKeyTiming.maxTransport)
    }

    // MARK: What the tap may look at

    /// The privacy rule: the tap starts with the model rows' keys and only ever adds a key the
    /// mouse itself sent. A key typed only on the keyboard is never let in.
    func testTheTapsListOnlyGrowsFromTheMouse() {
        let recorder = SideKeyCheckRecorder()
        XCTAssertTrue(recorder.allows(keyCode: 0x12), "1")
        XCTAssertFalse(recorder.allows(keyCode: 0), "a")
        XCTAssertFalse(recorder.allows(keyCode: 36), "Return")
        recorder.edge(edge(0x04, true, at: ms(0)))
        XCTAssertTrue(recorder.allows(keyCode: 0), "the mouse sent a")
        recorder.edge(edge(0xE9, true, at: ms(10), page: 0x0C))
        recorder.edge(edge(0xE1, true, at: ms(20)))
        XCTAssertFalse(recorder.allows(keyCode: 56), "a modifier has no key event to time")
        XCTAssertFalse(recorder.allows(keyCode: 36))
        XCTAssertEqual(recorder.snapshot.edges.count, 3)
    }

    /// A mouse in the table never adds a key: a keyboard paired to its dongle can't reach the tap.
    func testAMouseInTheTableNeverGrowsTheList() {
        let recorder = SideKeyCheckRecorder(grows: false)
        recorder.edge(edge(0x04, true, at: ms(0)))
        XCTAssertFalse(recorder.allows(keyCode: 0))
        XCTAssertTrue(recorder.allows(keyCode: 0x12))
        XCTAssertEqual(recorder.snapshot.edges.count, 1, "still listed as a key from the mouse")
    }

    /// A tap event for a key that isn't listed never gets that far, but even handed over it
    /// can't change what the mouse's keys say.
    func testAnotherKeysEventLeavesTheResultUnchanged() {
        let presses = [press(0x1E, at: 0), press(0x1F, at: 200)]
        let before = run(presses)
        let after = run(presses, extraTaps: [tap(0x2F, true, stamp: ms(900), arrival: ms(900.4))])
        XCTAssertEqual(after.keys, before.keys)
        XCTAssertEqual(after.unmatchedTap, before.unmatchedTap + 1, "counted, never named")
    }

    /// A mouse outside the table whose tap sees a press first: the event is held a moment and
    /// joins the taps once the mouse sends that key, so the report says tap first.
    func testATapFirstPressIsKeptForAGrowingList() throws {
        let recorder = SideKeyCheckRecorder()
        let early = tap(0x3A, true, stamp: ms(0), arrival: ms(0.2))
        XCTAssertFalse(recorder.allows(keyCode: 122), "F1 isn't on the list yet")
        recorder.offer(early, keyCode: 122)
        recorder.edge(edge(0x3A, true, at: ms(0), arrival: ms(1.2)))
        XCTAssertEqual(recorder.snapshot.taps, [early])
        let data = SideKeyTiming.result(edges: recorder.snapshot.edges, taps: recorder.snapshot.taps, channels: [],
                                        interfaces: [], productID: 0x00DB, numer: 125, denom: 3)
        XCTAssertEqual(try XCTUnwrap(data.keys.first).tapFirst, 1)
        XCTAssertEqual(data.unmatchedMouse, 0)
    }

    /// Held only for a moment, and only for a growing list. Never past the mouse's own keys.
    func testHeldKeysAreDroppedUnread() {
        let recorder = SideKeyCheckRecorder()
        recorder.offer(tap(0x04, true, stamp: ms(0), arrival: ms(0)), keyCode: 0)
        recorder.offer(tap(0x3A, true, stamp: ms(0), arrival: ms(0)), keyCode: 122)
        recorder.edge(edge(0x3A, true, at: ms(150), arrival: ms(150)))
        recorder.edge(edge(0x04, true, at: ms(150), arrival: ms(150)))
        XCTAssertTrue(recorder.snapshot.taps.isEmpty, "both too old")
        for i in 0..<40 { recorder.offer(tap(0x05, true, stamp: ms(200 + Double(i)), arrival: ms(200 + Double(i))), keyCode: 11) }
        recorder.edge(edge(0x05, true, at: ms(240), arrival: ms(240)))
        XCTAssertEqual(recorder.snapshot.taps.count, SideKeyCheckRecorder.maxHeld)
        let fixed = SideKeyCheckRecorder(grows: false)
        XCTAssertNotEqual(DeviceTestView.sideKeysPrivacy(inTable: false), DeviceTestView.sideKeysPrivacy(inTable: true))
        fixed.offer(tap(0x04, true, stamp: ms(0), arrival: ms(0)), keyCode: 0)
        fixed.edge(edge(0x04, true, at: ms(1), arrival: ms(1)))
        XCTAssertTrue(fixed.snapshot.taps.isEmpty)
    }

    /// A mouse in the table lists only its row's keys: a key from a keyboard paired to its
    /// dongle is only counted. Another mouse lists its keys by usage, not in the order typed.
    func testWhichKeysAreNamed() {
        let presses = [press(0x1E, at: 0), press(0x0B, at: 200), press(0x08, at: 400), press(0x1F, at: 600)]
        let naga = run(presses)
        XCTAssertEqual(naga.keys.map(\.usage), [0x1E, 0x1F])
        XCTAssertEqual(naga.keys.map(\.order), [1, 2])
        XCTAssertEqual(naga.model?.extra, 2)
        let other = run(presses, pid: 0x00DB)
        XCTAssertEqual(other.keys.map(\.usage), [0x08, 0x0B, 0x1E, 0x1F])
        XCTAssertEqual(other.keys.map(\.order), [1, 2, 3, 4])
    }

    /// A mouse whose tap stamps come 30 ms after its own: nothing matches in the 25 ms window,
    /// but the spreads still say by how much.
    func testAnOffsetPastTheWindowStillShowsInTheSpread() throws {
        let data = run([press(0x1E, at: 0, tapLag: 30, stampOffset: 30_000), press(0x1F, at: 300, tapLag: 30, stampOffset: 30_000)])
        let key = try XCTUnwrap(data.keys.first)
        XCTAssertEqual(key.matched, 0)
        XCTAssertEqual(key.stampUs?.min, 30_000)
        XCTAssertEqual(data.unmatchedMouse, 2)
        XCTAssertEqual(data.unmatchedTap, 2)
    }

    /// A key outside the row on a mouse in the table is only in `model.extra`: it isn't
    /// counted as a press the tap missed, and an app that posted it isn't named.
    func testAKeyOutsideTheRowLeavesTheCountsAlone() {
        let (edges, _) = press(0x04, at: 400)
        let data = run([press(0x1E, at: 0)], extraEdges: edges,
                       extraTaps: [tap(0x1F, true, stamp: ms(800), arrival: ms(800), postedBy: "Typer"),
                                   tap(0x1E, true, stamp: ms(900), arrival: ms(900), postedBy: "Razer Synapse")])
        XCTAssertEqual(data.unmatchedMouse, 0)
        XCTAssertEqual(data.model?.extra, 1)
        XCTAssertEqual(data.posted, ["Razer Synapse"], "only for a key the mouse sent")
    }

    /// Typing on a keyboard that shares the dongle first can't crowd out the side buttons.
    func testTheRowsKeysAlwaysGetAPlace() {
        let typed = (0..<40).map { i in press(0x04 + (i % 26) + (i >= 26 ? 0x2F - 0x04 : 0), at: Double(i) * 200) }
        let side = SideKeys.numberRow.enumerated().map { i, key in press(key.usage, at: 10_000 + Double(i) * 200) }
        let data = run(typed + side)
        XCTAssertEqual(data.keys.count, 12)
        XCTAssertEqual(data.model?.rowHeard, 12)
    }

    /// A DPI button's F13 to F24 bridge or a modifier doesn't bring the side buttons part.
    func testWhichButtonStepKeysBringTheStep() {
        XCTAssertTrue(DeviceTestSteps.isSideButtonKey("07:1e"))
        XCTAssertTrue(DeviceTestSteps.isSideButtonKey("07:04"))
        XCTAssertFalse(DeviceTestSteps.isSideButtonKey("07:6f"), "F20")
        XCTAssertFalse(DeviceTestSteps.isSideButtonKey("07:68"), "F13")
        XCTAssertFalse(DeviceTestSteps.isSideButtonKey("07:e0"), "left control")
        XCTAssertFalse(DeviceTestSteps.isSideButtonKey("09:04"))
        XCTAssertFalse(DeviceTestSteps.isSideButtonKey("0c:e9"))
    }

    /// A key the tap can't see as a key down is listed with the other inputs, not as a press
    /// the tap missed.
    func testAnUntimedKeyIsAnOtherInput() {
        let (edges, _) = press(0xE0, at: 0)
        let data = run([], extraEdges: edges, pid: 0x00DB)
        XCTAssertTrue(data.keys.isEmpty)
        XCTAssertEqual(data.other, ["07:e0"])
        XCTAssertEqual(data.unmatchedMouse, 0)
    }

    func testTheListenersScope() {
        let keys = SideKeyScope.keys(Set(SideKeys.numberRow.map(\.usage)))
        XCTAssertTrue(keys.passes(page: 0x07, usage: 0x1E))
        XCTAssertFalse(keys.passes(page: 0x07, usage: 0x04))
        XCTAssertFalse(keys.passes(page: 0x0C, usage: 0xE9))
        XCTAssertFalse(keys.passes(page: 0x01, usage: 0x30), "pointer movement")
        XCTAssertFalse(keys.keeps(keyElements: 0))
        XCTAssertEqual(keys.valueMatching, [[kIOHIDElementUsagePageKey: 0x07]])
        let everything = SideKeyScope.everything
        XCTAssertTrue(everything.passes(page: 0x07, usage: 0x04))
        XCTAssertFalse(everything.passes(page: 0x07, usage: 0x01), "rollover")
        XCTAssertFalse(everything.passes(page: 0x07, usage: 0xFFFFFFFF))
        XCTAssertTrue(everything.passes(page: 0x09, usage: 4))
        XCTAssertFalse(everything.passes(page: 0x09, usage: 1), "left click")
        XCTAssertFalse(everything.passes(page: 0x09, usage: 2), "right click")
        XCTAssertTrue(everything.passes(page: 0x0C, usage: 0xE9))
        XCTAssertFalse(everything.passes(page: 0x01, usage: 0x30), "pointer movement")
        XCTAssertFalse(everything.passes(page: 0x01, usage: 0x38), "the wheel")
        XCTAssertTrue(everything.keeps(keyElements: 0))
        XCTAssertEqual(SideKeyListener.vendorID(productID: 0x00B5), 0x068E)
        XCTAssertEqual(SideKeyListener.vendorID(productID: 0x00B4), 0x1532)
        XCTAssertEqual(SideKeyListener.vendorID(productID: 0x00DC), 0x068E, "another mouse's Bluetooth row")
        XCTAssertTrue(SideKeyListener.accepts(vendorID: 0x068E, productID: 0xB5, wantedVendor: 0x068E, wantedProduct: 0xB5))
        XCTAssertFalse(SideKeyListener.accepts(vendorID: 0x1532, productID: 0xB5, wantedVendor: 0x068E, wantedProduct: 0xB5))
        XCTAssertFalse(SideKeyListener.accepts(vendorID: nil, productID: 0xB5, wantedVendor: 0x068E, wantedProduct: 0xB5))
    }

    // MARK: The report

    private func withSideKeys(_ data: DeviceReport.SideKeysData) -> DeviceReport {
        var report = DeviceReportSenderTests.fullReport()
        report.sideKeys = data
        return report
    }

    func testTheReportRoundTrips() throws {
        let report = DeviceReportSenderTests.fullReport()
        XCTAssertNotNil(report.sideKeys)
        let decoded = try JSONDecoder().decode(DeviceReport.self, from: Data(DeviceReportOutput.json(report, forPublic: false).utf8))
        XCTAssertEqual(decoded, report)
    }

    /// A schema 9 report, as earlier builds and a run that skipped the part send it.
    func testASchema9ReportStillDecodes() throws {
        var report = DeviceReportSenderTests.fullReport()
        report.sideKeys = nil
        report.schemaVersion = 9
        let decoded = try JSONDecoder().decode(DeviceReport.self, from: Data(DeviceReportOutput.json(report, forPublic: false).utf8))
        XCTAssertNil(decoded.sideKeys)
        XCTAssertEqual(decoded.schemaVersion, 9)
        XCTAssertEqual(DeviceReport.currentSchema, 10)
    }

    func testFittingKeepsTheBlock() throws {
        var report = DeviceReportSenderTests.fullReport()
        report.comment = String(repeating: "A long comment. ", count: 2000)
        report.identify.exchanges = Array(repeating: report.identify.exchanges[0], count: 200)
        let fitted = DeviceReportOutput.fitted(report)
        XCTAssertLessThanOrEqual(DeviceReportOutput.size(fitted), DeviceReportOutput.maxReportBytes)
        XCTAssertEqual(fitted.sideKeys, report.sideKeys)
        // Twelve keys, every field set: well under the cap on its own.
        let block = try JSONEncoder().encode(DeviceTestModel.previewSideKeys)
        XCTAssertLessThan(block.count, 4096)
    }

    /// Thirty-two keys with every field: a report too big once every exchange is gone sheds
    /// the extra keys before the person's comment, and fits.
    func testFittingShedsExtraKeysBeforeTheComment() throws {
        var data = DeviceTestModel.previewSideKeys
        data.keys += (0..<20).map { i in
            DeviceReport.SideKeysData.Key(order: 13 + i, index: nil, usage: 0x04 + i, downs: 99, ups: 99, copies: 99, copyGapUs: 3999,
                                          tapDowns: 99, tapUps: 99, matched: 99, tapFirst: 99,
                                          stampUs: .init(min: -99999, mid: 99999, max: 99999),
                                          arrivalUs: .init(min: -99999, mid: 99999, max: 99999), keyboardTypes: [40, 41])
        }
        data.other = (0..<16).map { String(format: "0c:%02x", 0xE0 + $0) }
        data.keyboards += Array(repeating: data.keyboards[0], count: 6)
        var report = withSideKeys(data)
        report.comment = "Short."
        var rowOnly = report
        rowOnly.comment = nil
        rowOnly.sideKeys?.keys = Array(data.keys.prefix(12))
        rowOnly.sideKeys?.keysDropped = 20
        rowOnly.sideKeys?.other = Array(data.other.prefix(4))
        rowOnly.sideKeys?.keyboards = Array(data.keyboards.prefix(2))
        rowOnly.comment = report.comment
        let limit = DeviceReportOutput.size(DeviceReportOutput.fitted(rowOnly, maxBytes: .max)) + 100
        let fitted = DeviceReportOutput.fitted(report, maxBytes: limit)
        XCTAssertLessThanOrEqual(DeviceReportOutput.size(fitted), limit)
        let keys = try XCTUnwrap(fitted.sideKeys)
        XCTAssertEqual(keys.keys.filter { $0.index != nil }.count, 12, "the row's keys stay")
        XCTAssertGreaterThan(keys.keysDropped ?? 0, 0)
        XCTAssertEqual(keys.keys.count + (keys.keysDropped ?? 0), 32)
        XCTAssertEqual(fitted.comment, "Short.", "the comment stays")
    }

    /// Another mouse's keys have no row: fitting keeps twelve of them, never none.
    /// A list by usage has the row's keys after the letters: fitting drops the letters first.
    func testFittingKeepsTheRowsKeysOfAListByUsage() throws {
        var data = DeviceTestModel.previewSideKeys
        let letters = (0..<20).map { i in
            DeviceReport.SideKeysData.Key(order: 0, index: nil, usage: 0x04 + i, downs: 99, ups: 99, copies: 99, copyGapUs: 3999,
                                          tapDowns: 99, tapUps: 99, matched: 99, tapFirst: 99,
                                          stampUs: .init(min: -99999, mid: 99999, max: 99999),
                                          arrivalUs: .init(min: -99999, mid: 99999, max: 99999), keyboardTypes: [40, 41])
        }
        data.keys = letters + data.keys
        let fitted = DeviceReportOutput.fitted(withSideKeys(data), maxBytes: 1000)
        XCTAssertEqual(try XCTUnwrap(fitted.sideKeys).keys.map(\.index), Array(1...12).map(Optional.some))
    }

    func testFittingKeepsAnotherMousesKeys() throws {
        var data = DeviceTestModel.previewSideKeys
        data.keys = (0..<32).map { i in
            DeviceReport.SideKeysData.Key(order: i + 1, index: nil, usage: 0x04 + i, downs: 99, ups: 99, copies: 99, copyGapUs: 3999,
                                          tapDowns: 99, tapUps: 99, matched: 99, tapFirst: 99,
                                          stampUs: .init(min: -99999, mid: 99999, max: 99999),
                                          arrivalUs: .init(min: -99999, mid: 99999, max: 99999), keyboardTypes: [40, 41])
        }
        data.model = .init(inTable: false)
        let report = withSideKeys(data)
        let fitted = DeviceReportOutput.fitted(report, maxBytes: 1000)
        XCTAssertEqual(try XCTUnwrap(fitted.sideKeys).keys.count, 12)
        XCTAssertEqual(fitted.sideKeys?.keysDropped, 20)
    }

    /// The dongle's link is unverified: its check lists every key, by usage, as another
    /// mouse's does, while still saying how the row's keys came out.
    func testTheDongleListsEveryKey() {
        let presses = [press(0x1E, at: 0), press(0x0B, at: 200), press(0x1F, at: 400)]
        let dongle = run(presses, pid: 0x00B4)
        XCTAssertEqual(dongle.keys.map(\.usage), [0x0B, 0x1E, 0x1F])
        XCTAssertEqual(dongle.keys.map(\.index), [nil, 1, 2])
        XCTAssertEqual(dongle.model?.rowHeard, 2)
        XCTAssertEqual(run(presses).keys.map(\.usage), [0x1E, 0x1F], "Bluetooth is verified")
    }

    /// Keys listed by usage keep their usages in the emailed report, but a public copy shows
    /// only counts and timing. A verified link's row keys stay named.
    func testAPublicCopyHidesKeysListedByUsage() throws {
        var data = run([press(0x1E, at: 0), press(0x0B, at: 200)], extraEdges: [edge(0xE0, true, at: ms(400))], pid: 0x00B4)
        data.other.append("0c:e9")
        for pid in [0x00B4, 0x00DB] {
            var report = withSideKeys(data)
            report.device.productID = pid
            XCTAssertEqual(report.sideKeys?.keys.map(\.usage), [0x0B, 0x1E], "the email keeps them")
            let copy = try XCTUnwrap(DeviceReportOutput.publicCopy(report).sideKeys)
            XCTAssertEqual(copy.keys.map(\.usage), [0, 0])
            XCTAssertEqual(copy.keys.map(\.index), [nil, nil], "a side button number names the key too")
            XCTAssertEqual(copy.keys.compactMap(\.keyboardTypes), [])
            XCTAssertEqual(copy.keys.map(\.downs), data.keys.map(\.downs), "counts stay")
            XCTAssertEqual(copy.keys.map(\.arrivalUs), data.keys.map(\.arrivalUs), "timing stays")
            XCTAssertEqual(copy.other, ["0c:e9"])
            XCTAssertFalse(DeviceReportOutput.json(report, forPublic: true).contains("07:e0"))
            XCTAssertFalse(DeviceReportOutput.summary(report).contains("07:e0"))
        }
        var verified = withSideKeys(run([press(0x1E, at: 0)]))
        verified.device.productID = 0x00B5
        XCTAssertEqual(DeviceReportOutput.publicCopy(verified).sideKeys?.keys.map(\.usage), [0x1E])
        verified.sideKeys?.other = ["07:e1", "0c:e9", "07:46"]
        XCTAssertEqual(DeviceReportOutput.publicCopy(verified).sideKeys?.other, ["0c:e9"], "no keyboard key on any link")
        XCTAssertEqual(verified.sideKeys?.other.count, 3, "the email keeps them")
    }

    /// An unverified link's list by usage stays at 32, the row's keys first.
    func testAListByUsageStaysAtTheCapWithTheRowsKeys() {
        let typed = (0..<40).map { i in press(0x04 + (i % 26) + (i >= 26 ? 0x2F - 0x04 : 0), at: Double(i) * 200) }
        let side = SideKeys.numberRow.enumerated().map { i, key in press(key.usage, at: 10_000 + Double(i) * 200) }
        let data = run(typed + side, pid: 0x00B4)
        XCTAssertEqual(data.keys.count, SideKeyTiming.maxKeys)
        XCTAssertEqual(data.keys.filter { $0.index != nil }.count, 12)
        XCTAssertEqual(data.keys.map(\.usage), data.keys.map(\.usage).sorted())
        XCTAssertEqual(data.keys.map(\.order), Array(1...SideKeyTiming.maxKeys))
    }

    /// The public summary of a list by usage names no keys, not even as "07:00".
    func testThePublicSummaryOfAListByUsageNamesNoKeys() {
        var report = withSideKeys(run(SideKeys.numberRow.enumerated().map { i, key in press(key.usage, at: Double(i) * 200) }, pid: 0x00B4))
        report.device.productID = 0x00B4
        let lines = DeviceReportOutput.sideKeysLines(DeviceReportOutput.publicCopy(report).sideKeys)
        XCTAssertFalse(lines.contains { $0.contains("07:") }, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.first?.hasPrefix("Side buttons: 12 of 12 heard") ?? false)
    }

    func testAPublicCopyNamesOnlyRazersApps() {
        var data = DeviceReport.SideKeysData()
        data.posted = ["Razer Synapse", "Some Remapper", "Another Tool"]
        let copy = DeviceReportOutput.publicCopy(withSideKeys(data))
        XCTAssertEqual(copy.sideKeys?.posted, ["Razer Synapse", DeviceReportOutput.anotherApp])
    }

    // MARK: Lines

    func testLinesForAllHeardAndMatched() {
        var data = DeviceTestModel.previewSideKeys
        data.keys[0].stampUs = .init(min: 0, mid: 10, max: 40)
        data.keys[1].arrivalUs = .init(min: 300, mid: 600, max: 900)
        XCTAssertEqual(DeviceReportOutput.sideKeysLines(data), [
            "Side buttons: 12 of 12 heard; 2 keyboard channels (Bluetooth Low Energy); copies dropped 24",
            "Side buttons, timing: matched 12 of 12; stamps differ 0 to 40 us; the tap came 300 to 900 us after the mouse; tap first 0 times; event stamps read as nanoseconds",
        ])
    }

    func testLinesForSomeUnheardAndOtherKeys() {
        var data = run([press(0x1E, at: 0), press(0x04, at: 200)],
                       extraEdges: [edge(0xE9, true, at: ms(400), page: 0x0C)])
        data.permissions = .init(inputMonitoring: true, accessibility: true, listener: true, tap: true)
        let lines = DeviceReportOutput.sideKeysLines(data)
        XCTAssertEqual(lines.first, "Side buttons: 1 of 12 heard, 1 other key; copies dropped 2")
        XCTAssertEqual(lines.last, "Side buttons, other keys from the mouse: 0c:e9")
    }

    func testLinesWithoutTheTap() {
        var data = run([(press(0x1E, at: 0).0, [])])
        data.permissions = .init(inputMonitoring: false, accessibility: false, listener: true, tap: false)
        XCTAssertEqual(DeviceReportOutput.sideKeysLines(data), [
            "Side buttons: 1 of 12 heard; copies dropped 2",
            "Side buttons, problems: no Input Monitoring",
        ])
    }

    func testLinesWithSecureInputAndNoRow() {
        var data = run([press(0x04, at: 0)], pid: 0x008F)
        data.permissions = .init(inputMonitoring: true, accessibility: true, listener: true, tap: true)
        data.secureInput = .init(atStart: true, atEnd: false)
        data.ended = .timeout
        let lines = DeviceReportOutput.sideKeysLines(data)
        XCTAssertEqual(lines.first, "Side buttons: 1 key heard; copies dropped 2")
        XCTAssertEqual(lines.last, "Side buttons, problems: Secure Input was on; time ran out")
        XCTAssertEqual(DeviceReportOutput.sideKeysLines(nil), [])
    }

    func testTheSummaryCarriesTheLines() {
        let summary = DeviceReportOutput.summary(DeviceReportSenderTests.fullReport())
        XCTAssertTrue(summary.contains("Side buttons: "))
        XCTAssertTrue(summary.contains("Side buttons, timing: "))
    }

    // MARK: When it's offered

    private func report(pid: Int, connection: DeviceReport.Connection, seen: [String] = []) -> DeviceReport {
        var report = DeviceTestModel.emptyReport(pid: pid, name: "Mouse", interfaces: [], control: nil,
                                                 identify: .init(outcome: .passed))
        report.device.connection = connection
        report.buttons = .init(outcome: seen.isEmpty ? .skipped : .passed, data: .init(seen: seen))
        return report
    }

    func testOfferedForANagaOnEveryLinkAndForAMouseThatSentKeys() {
        XCTAssertTrue(DeviceTestSteps.offersSideKeysCheck(report(pid: 0x00B5, connection: .bluetooth)))
        XCTAssertTrue(DeviceTestSteps.offersSideKeysCheck(report(pid: 0x00B4, connection: .dongle)))
        XCTAssertTrue(DeviceTestSteps.offersSideKeysCheck(report(pid: 0x008F, connection: .cable)), "any Naga")
        XCTAssertFalse(DeviceTestSteps.offersSideKeysCheck(report(pid: 0x00DB, connection: .dongle)))
        XCTAssertFalse(DeviceTestSteps.offersSideKeysCheck(report(pid: 0x00DB, connection: .dongle, seen: ["09:04", "0c:e9"])))
        XCTAssertTrue(DeviceTestSteps.offersSideKeysCheck(report(pid: 0x00DB, connection: .dongle, seen: ["09:04", "07:1e"])))
        XCTAssertTrue(DeviceTestSteps.offersSideKeysCheck(report(pid: 0x9999, connection: .bluetooth, seen: ["07:04"])))
        // The keypad memory part stays USB only.
        XCTAssertFalse(DeviceTestSteps.offersSideKeypadCheck(report(pid: 0x00B5, connection: .bluetooth)))
        XCTAssertTrue(DeviceTestSteps.offersSideKeypadCheck(report(pid: 0x008F, connection: .cable)))
    }

    @MainActor func testTheBluetoothRunShowsTheStepForANaga() {
        let model = DeviceTestModel(controller: MouseController(), permissions: PermissionsModel(), reportEndpoint: nil)
        model.loadPreview(.buttons, pid: 0x00B5, ranSteps: false)
        model.loadPreviewBluetooth()
        XCTAssertTrue(model.visibleSteps.contains(.sideKeypad))
        XCTAssertEqual(model.visibleSteps.last, .review)
        model.next()
        XCTAssertEqual(model.stage, .sideKeypad)
        XCTAssertTrue(model.offersSideKeysCheck)
        XCTAssertFalse(model.offersSideKeypadCheck, "the keypad memory part stays USB only")
    }

    @MainActor func testTheStepComesForAMouseWhoseButtonsSentKeys() {
        let model = DeviceTestModel(controller: MouseController(), permissions: PermissionsModel(), reportEndpoint: nil)
        model.loadPreview(.buttons, pid: 0x00DB, ranSteps: true)
        XCTAssertFalse(model.visibleSteps.contains(.sideKeypad))
        model.loadPreviewButtonsSeen(["09:04", "07:1e"])
        XCTAssertTrue(model.visibleSteps.contains(.sideKeypad))
    }

    /// Next from the button step looks at what it just heard: a key from the mouse brings the step.
    @MainActor func testNextFromButtonsGoesToTheStepWhenTheMouseSentAKey() {
        let model = DeviceTestModel(controller: MouseController(), permissions: PermissionsModel(), reportEndpoint: nil)
        model.loadPreview(.buttons, pid: 0x00DB, ranSteps: true)
        model.loadPreviewButtonsSeen([])
        model.loadPreviewHeard(["09:04", "07:1e"])
        model.next()
        XCTAssertEqual(model.stage, .sideKeypad)
    }

    func testTheScreensWords() {
        XCTAssertEqual(DeviceTestView.ordinal(1), "1st")
        XCTAssertEqual(DeviceTestView.ordinal(2), "2nd")
        XCTAssertEqual(DeviceTestView.ordinal(3), "3rd")
        XCTAssertEqual(DeviceTestView.ordinal(4), "4th")
        XCTAssertEqual(DeviceTestView.ordinal(11), "11th")
        XCTAssertEqual(DeviceTestView.ordinal(12), "12th")
        XCTAssertEqual(DeviceTestView.ordinal(21), "21st")
        XCTAssertEqual(DeviceTestView.sideKeysCount(heard: 0, of: 12), "Listening…")
        XCTAssertEqual(DeviceTestView.sideKeysCount(heard: 5, of: 12), "5 of 12 heard")
        XCTAssertEqual(DeviceTestView.sideKeysCount(heard: 5, of: nil), "5 heard")
        let data = DeviceTestModel.previewSideKeys
        XCTAssertEqual(DeviceTestView.sideKeysHeardSummary(data), "12 of 12")
        XCTAssertEqual(DeviceTestView.sideKeysMatchSummary(data), "Yes, all 12 presses")
        XCTAssertNil(DeviceTestView.sideKeysProblemText(data))
        for text in [DeviceTestView.sideKeysPrivacy(inTable: true), DeviceTestView.sideKeysPrivacy(inTable: false), DeviceTestModel.sideKeysNeedInputMonitoring, DeviceTestModel.sideKeysCouldNotOpen] {
            XCTAssertFalse(text.contains("\u{2014}"), "no em dashes")
        }
    }
}
