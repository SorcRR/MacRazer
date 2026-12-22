// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import XCTest
@testable import MacRazer

/// The same mouse on another connection: when to ask, and what a link does to the key the
/// settings are read under.
final class MouseLinkTests: XCTestCase {
    private let naga = "Razer Naga V2 HyperSpeed"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// The dongle's key (a serial) and the Bluetooth link's (its product id, no serial there).
    private let dongleKey = "PM0000DONGLE1"
    private let btKey = "00b5"

    /// A Naga seen on its dongle, with settings there.
    private func seenOnDongle() -> MouseLinkData {
        var data = MouseLinkData()
        data.recordSeen(dongleKey, model: naga, connection: .dongle, productID: 0x00B4, at: now)
        return data
    }

    private func decide(_ data: MouseLinkData, key: String? = nil, connection: MouseLinkConnection = .bluetooth,
                        model: String? = nil, settings: Set<String>? = nil,
                        asked: Set<String> = []) -> MouseLinkResolver.Decision {
        MouseLinkResolver.decide(key: key ?? btKey, connection: connection, model: model ?? naga, data: data,
                                 hasSettings: { (settings ?? [self.dongleKey]).contains($0) },
                                 askedThisLaunch: asked)
    }

    // MARK: - When to ask

    func testAsksForTheSameModelOnAnotherConnectionWithSettings() {
        guard case .ask(let candidates) = decide(seenOnDongle()) else { return XCTFail("should ask") }
        XCTAssertEqual(candidates.map(\.key), [dongleKey])
        XCTAssertEqual(candidates.first?.connections.map(\.connection), [.dongle])
    }

    func testDoesNotAskForAnotherModel() {
        XCTAssertEqual(decide(seenOnDongle(), model: "Razer Cobra HyperSpeed"), .nothing)
        XCTAssertEqual(decide(seenOnDongle(), model: "Razer Basilisk V3"), .nothing)
    }

    func testDoesNotAskForAModelTheRegistryCantPlace() {
        let decision = MouseLinkResolver.decide(key: btKey, connection: .bluetooth, model: nil, data: seenOnDongle(),
                                                hasSettings: { _ in true }, askedThisLaunch: [])
        XCTAssertEqual(decision, .nothing)
    }

    func testDoesNotAskOnTheSameConnection() {
        // Another key on the dongle is another unit: a mouse has one key per connection.
        XCTAssertEqual(decide(seenOnDongle(), key: "PM0000DONGLE2", connection: .dongle), .nothing)
    }

    func testDoesNotAskWhenTheOtherMouseHasNoSettings() {
        XCTAssertEqual(decide(seenOnDongle(), settings: []), .nothing)
    }

    func testDoesNotAskTwiceInOneLaunch() {
        XCTAssertEqual(decide(seenOnDongle(), asked: [btKey]), .nothing)
    }

    func testAMouseWithOneConnectionTypeIsNeverAsked() {
        // Only cables of this model were ever seen: nothing on another connection to offer.
        var data = MouseLinkData()
        data.recordSeen("CABLE1", model: "Razer Basilisk V3", connection: .wired, productID: 0x0099, at: now)
        XCTAssertEqual(MouseLinkResolver.decide(key: "CABLE2", connection: .wired, model: "Razer Basilisk V3",
                                                data: data, hasSettings: { _ in true }, askedThisLaunch: []), .nothing)
    }

    func testAKeySeenOnTheCandidatesConnectionIsAnotherUnit() {
        // The serial read the same over Bluetooth and the dongle for this key: it already has a
        // dongle, so another key on the dongle can't be it.
        var data = seenOnDongle()
        data.recordSeen("PM0000OTHER", model: naga, connection: .dongle, productID: 0x00B4, at: now)
        data.recordSeen("PM0000OTHER", model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        XCTAssertEqual(decide(data, key: "PM0000OTHER", settings: [dongleKey]), .nothing)
    }

    func testTwoCandidatesAreBothOffered() {
        var data = seenOnDongle()
        data.recordSeen("PM0000DONGLE2", model: naga, connection: .dongle, productID: 0x00B4, at: now - 60)
        guard case .ask(let candidates) = decide(data, settings: [dongleKey, "PM0000DONGLE2"]) else {
            return XCTFail("should ask")
        }
        XCTAssertEqual(Set(candidates.map(\.key)), [dongleKey, "PM0000DONGLE2"])
    }

    // MARK: - Answers

    func testSameMouseResolvesToThePrimaryAndIsNotAskedAgain() {
        var data = seenOnDongle()
        data.link(btKey, with: dongleKey, primary: dongleKey, at: now)
        // Every connection reads, and so saves, the primary's settings.
        XCTAssertEqual(data.resolve(btKey), dongleKey)
        XCTAssertEqual(data.resolve(dongleKey), dongleKey)
        XCTAssertEqual(decide(data), .nothing)
    }

    func testDifferentMouseIsNeverAskedAgainAndKeysStayApart() {
        var data = seenOnDongle()
        data.markDifferent(btKey, from: dongleKey, at: now)
        XCTAssertEqual(decide(data), .nothing)
        XCTAssertEqual(data.resolve(btKey), btKey)
        XCTAssertTrue(data.saidDifferent(dongleKey, btKey))
    }

    func testDifferentMouseBeatsTheSessionKeyCarryOver() {
        // Dongle first this session, then Bluetooth with no serial and nothing remembered:
        // DeviceIdentity would carry the dongle's key over. The answer says it's another mouse.
        var data = seenOnDongle()
        data.markDifferent(btKey, from: dongleKey, at: now)
        let carried = DeviceIdentity.choose(probed: nil, sessionKey: dongleKey, sessionIsThisLink: false,
                                            remembered: nil, pidKey: btKey)
        XCTAssertEqual(carried.key, dongleKey)
        XCTAssertEqual(carried.source, .sessionOtherLink)
        let answered = DeviceIdentity.choose(probed: nil, sessionKey: dongleKey, sessionIsThisLink: false,
                                             remembered: nil, pidKey: btKey,
                                             preferPID: data.saidDifferent(dongleKey, btKey))
        XCTAssertEqual(answered.key, btKey)
        XCTAssertEqual(answered.source, .pid)
    }

    func testAFreshSerialStillWinsOverPreferringThePID() {
        let choice = DeviceIdentity.choose(probed: "SERIAL", sessionKey: dongleKey, sessionIsThisLink: false,
                                           remembered: nil, pidKey: btKey, preferPID: true)
        XCTAssertEqual(choice.key, "SERIAL")
    }

    func testOnlyTheMousesOwnKeysSettle() {
        XCTAssertTrue(MouseController.settles(.probed, serialAbsent: false))
        XCTAssertTrue(MouseController.settles(.remembered, serialAbsent: false))
        XCTAssertTrue(MouseController.settles(.pid, serialAbsent: true))
        XCTAssertFalse(MouseController.settles(.pid, serialAbsent: false))
        XCTAssertFalse(MouseController.settles(.sessionOtherLink, serialAbsent: true))
        XCTAssertFalse(MouseController.settles(.sessionThisLink, serialAbsent: true))
    }

    func testKeepingTheConnectedKeysOwnSettingsLeavesTheOtherSetAside() {
        var data = seenOnDongle()
        data.link(btKey, with: dongleKey, primary: btKey, at: now)
        // Both resolve to the Bluetooth key's settings. The dongle's are not read, nor moved.
        XCTAssertEqual(data.resolve(dongleKey), btKey)
        let id = try! XCTUnwrap(data.link(containing: btKey)?.id)
        data.unlink(id)
        // Each key is its own again: the dongle's set is back.
        XCTAssertEqual(data.resolve(dongleKey), dongleKey)
        XCTAssertEqual(data.resolve(btKey), btKey)
    }

    func testUnlinkAsksAgain() {
        var data = seenOnDongle()
        data.link(btKey, with: dongleKey, primary: dongleKey, at: now)
        data.unlink(try! XCTUnwrap(data.link(containing: btKey)?.id))
        XCTAssertNotEqual(decide(data), .nothing)
    }

    func testForgetAnswerAsksAgain() {
        var data = seenOnDongle()
        data.markDifferent(btKey, from: dongleKey, at: now)
        data.forgetAnswer(btKey, dongleKey)
        XCTAssertNotEqual(decide(data), .nothing)
    }

    func testLinkingByHandClearsAnEarlierNo() {
        var data = seenOnDongle()
        data.markDifferent(btKey, from: dongleKey, at: now)
        data.link(btKey, with: dongleKey, primary: dongleKey, at: now)
        XCTAssertTrue(data.different.isEmpty)
        XCTAssertEqual(data.resolve(btKey), dongleKey)
    }

    func testAThirdConnectionJoinsTheLinkedMouse() {
        var data = seenOnDongle()
        data.recordSeen(btKey, model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        data.link(btKey, with: dongleKey, primary: dongleKey, at: now)
        data.link("CABLEKEY", with: btKey, primary: data.resolve(btKey), at: now)
        XCTAssertEqual(data.links.count, 1)
        XCTAssertEqual(data.resolve("CABLEKEY"), dongleKey)
    }

    // MARK: - Key upgrade

    func testAKeyUpgradeFromThePIDKeepsTheLink() {
        var data = seenOnDongle()
        data.recordSeen(btKey, model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        data.link(btKey, with: dongleKey, primary: dongleKey, at: now)
        data.rekey(btKey, to: "PM0000BTSERIAL")
        XCTAssertEqual(data.resolve("PM0000BTSERIAL"), dongleKey)
        XCTAssertNil(data.link(containing: btKey))
        XCTAssertNil(data.seen[btKey])
        XCTAssertEqual(data.seen["PM0000BTSERIAL"]?.connectionTypes, [.bluetooth])
    }

    func testAKeyUpgradeOfThePrimaryMovesThePrimary() {
        var data = seenOnDongle()
        data.link(btKey, with: dongleKey, primary: btKey, at: now)
        data.rekey(btKey, to: "PM0000BTSERIAL")
        XCTAssertEqual(data.resolve(dongleKey), "PM0000BTSERIAL")
    }

    /// What `identify` does on a key upgrade: rekey or drop as the plan says, then resolve.
    private func upgrade(_ data: inout MouseLinkData, _ old: String, to new: String,
                         settled: Bool) -> (key: String, movesData: Bool) {
        let plan = data.keyUpgrade(from: old, to: new, isUpgrade: true, settled: settled)
        if plan.rekeys { data.rekey(old, to: new) }
        if plan.dropsOld { data.unlinkKey(old) }
        return (data.resolve(new), plan.movesData)
    }

    /// Two Nagas. Unit A's dongle serial never reads, so its product id key `00b4` was linked
    /// to A's Bluetooth serial.
    private func linkedDonglePID(primary: String) -> MouseLinkData {
        var data = MouseLinkData()
        data.recordSeen("PM0000ABT", model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        data.recordSeen("00b4", model: naga, connection: .dongle, productID: 0x00B4, at: now)
        data.link("00b4", with: "PM0000ABT", primary: primary, at: now)
        return data
    }

    func testAnotherUnitsLateSerialDoesNotTakeOverTheLink() {
        // Unit B on the dongle: its first read missed, so it used `00b4`, then its serial read.
        var data = linkedDonglePID(primary: "PM0000ABT")
        let result = upgrade(&data, "00b4", to: "PM0000BDONGLE", settled: false)
        XCTAssertEqual(result.key, "PM0000BDONGLE", "B reads its own settings, not A's")
        XCTAssertFalse(result.movesData)
        XCTAssertNil(data.link(containing: "00b4"), "the product id key leaves the link")
        XCTAssertNotNil(data.seen["00b4"], "and is kept, with A's settings under it")
        // B is asked again, against A's Bluetooth.
        XCTAssertEqual(decide(data, key: "PM0000BDONGLE", connection: .dongle, settings: ["PM0000ABT"]),
                       .ask([.init(key: "PM0000ABT", connections: data.seen["PM0000ABT"]!.connections)]))
    }

    func testAnotherUnitsLateSerialLeavesAPrimaryPIDKeysSettingsInPlace() {
        var data = linkedDonglePID(primary: "00b4")
        let result = upgrade(&data, "00b4", to: "PM0000BDONGLE", settled: false)
        XCTAssertFalse(result.movesData, "the set the user chose stays under its key")
        XCTAssertEqual(result.key, "PM0000BDONGLE")
        XCTAssertTrue(data.links.isEmpty, "a link whose primary leaves ends")
    }

    func testTheSameMouseWhoseSerialNowReadsKeepsItsLink() {
        // The dongle's serial reads as the one the link already knew: a true upgrade.
        var data = linkedDonglePID(primary: "00b4")
        let plan = data.keyUpgrade(from: "00b4", to: "PM0000ABT", isUpgrade: true, settled: false)
        XCTAssertTrue(plan.rekeys)
        XCTAssertFalse(plan.dropsOld)
        data.rekey("00b4", to: "PM0000ABT")
        XCTAssertEqual(data.resolve("PM0000ABT"), "00b4", "the chosen set stays in use")
    }

    func testASettledLinkedPIDKeyIsDroppedForASerialTheLinkDoesntKnow() {
        // A's dongle has no serial, so `00b4` settled. Then a serial reads on that dongle: it
        // may be unit B, paired to the same dongle. B must not take A's link or settings over.
        var data = linkedDonglePID(primary: "00b4")
        let result = upgrade(&data, "00b4", to: "PM0000BDONGLE", settled: true)
        XCTAssertFalse(result.movesData)
        XCTAssertEqual(result.key, "PM0000BDONGLE")
        XCTAssertTrue(data.links.isEmpty)
        XCTAssertEqual(data.resolve("PM0000ABT"), "PM0000ABT")
    }

    func testASettledUnlinkedPIDKeyStillUpgrades() {
        var data = seenOnDongle()
        data.recordSeen(btKey, model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        let result = upgrade(&data, btKey, to: "PM0000BTSERIAL", settled: true)
        XCTAssertTrue(result.movesData)
        XCTAssertNil(data.seen[btKey])
        XCTAssertNotNil(data.seen["PM0000BTSERIAL"])
    }

    func testSettingsHoldsOnlyTheConnectedKeyUntilItReconnects() {
        XCTAssertEqual(MouseLinkPrompter.held(["a", "b"], connected: "b"), ["b"])
        XCTAssertEqual(MouseLinkPrompter.held(["a", "b"], connected: nil), [],
                       "a mouse not connected is asked at its next connection")
        XCTAssertEqual(MouseLinkPrompter.held(["a"], connected: "c"), [])
    }

    func testAnUnsettledUnlinkedPIDKeyLeavesTheStoreAlone() {
        var data = seenOnDongle()
        data.recordSeen(btKey, model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        let plan = data.keyUpgrade(from: btKey, to: "PM0000BTSERIAL", isUpgrade: true, settled: false)
        XCTAssertFalse(plan.rekeys, "a product id key used while a read failed may be another unit's")
        XCTAssertTrue(plan.movesData, "the same session upgrade still moves the live set, as before")
    }

    func testAnUpgradeIntoALinkedSerialNeverMovesData() {
        var data = MouseLinkData()
        data.link("A2", with: "A1", primary: "A1", at: now)
        let plan = data.keyUpgrade(from: btKey, to: "A2", isUpgrade: true, settled: true)
        XCTAssertFalse(plan.movesData)
        XCTAssertEqual(data.keyUpgrade(from: btKey, to: "S", isUpgrade: false, settled: true).rekeys, false)
    }

    func testAKeyUpgradeKeepsADifferentAnswer() {
        var data = seenOnDongle()
        data.markDifferent(btKey, from: dongleKey, at: now)
        data.rekey(btKey, to: "PM0000BTSERIAL")
        XCTAssertTrue(data.saidDifferent("PM0000BTSERIAL", dongleKey))
    }

    func testAnUpgradeToAKeyOfAnotherLinkedMouseLeavesTheOldLink() {
        var data = MouseLinkData()
        data.link("A2", with: "A1", primary: "A1", at: now)
        data.link(btKey, with: "B1", primary: "B1", at: now)
        data.rekey(btKey, to: "A2")
        // The serial's own link wins.
        XCTAssertEqual(data.resolve("A2"), "A1")
        XCTAssertNil(data.link(containing: "B1"), "a link left with one key is no link")
    }

    func testAnUpgradeToTheSerialOfItsOwnLinkKeepsThePrimarysSettings() {
        // Bluetooth had no serial at first and was linked with the dongle's serial, keeping
        // the Bluetooth settings. Later the serial reads the same as the dongle's.
        var data = seenOnDongle()
        data.link(btKey, with: dongleKey, primary: btKey, at: now)
        data.rekey(btKey, to: dongleKey)
        XCTAssertEqual(data.resolve(dongleKey), btKey, "the chosen set stays in use")
    }

    func testAnUpgradeOfANonPrimaryToItsOwnLinksSerialEndsTheLink() {
        var data = seenOnDongle()
        data.link(btKey, with: dongleKey, primary: dongleKey, at: now)
        data.rekey(btKey, to: dongleKey)
        XCTAssertTrue(data.links.isEmpty)
        XCTAssertEqual(data.resolve(dongleKey), dongleKey)
    }

    func testAnUpgradeOfAPrimaryToAKeyOfAnotherLinkEndsItsOwnLink() {
        // The set the user chose was the leaving key's. The other keys don't quietly move to
        // a set nobody picked: they're unlinked, each with its own settings.
        var data = MouseLinkData()
        data.link("S", with: btKey, primary: btKey, at: now)
        data.link("CABLE", with: btKey, primary: btKey, at: now)
        data.link("T2", with: "T", primary: "T", at: now)
        data.rekey(btKey, to: "T")
        XCTAssertEqual(data.resolve("S"), "S")
        XCTAssertEqual(data.resolve("CABLE"), "CABLE")
        XCTAssertEqual(data.resolve("T"), "T")
    }

    // MARK: - Seen

    func testSeenIsWrittenOnlyWhenSomethingChanges() {
        var data = MouseLinkData()
        XCTAssertTrue(data.recordSeen("K", model: naga, connection: .dongle, productID: 0x00B4, at: now))
        XCTAssertFalse(data.recordSeen("K", model: naga, connection: .dongle, productID: 0x00B4, at: now + 60))
        XCTAssertTrue(data.recordSeen("K", model: naga, connection: .dongle, productID: 0x00B4, at: now + 3600))
        XCTAssertTrue(data.recordSeen("K", model: naga, connection: .bluetooth, productID: 0x00B5, at: now + 3700))
        XCTAssertEqual(data.seen["K"]?.connectionTypes, [.dongle, .bluetooth])
    }

    func testMiceListsLinkedSerialMatchedAndSingleRows() {
        let data = MouseLinkData.preview(now: now)
        let mice = data.mice
        XCTAssertEqual(mice.count, 4)
        XCTAssertEqual(mice.filter { if case .linked = $0.kind { return true } else { return false } }.count, 1)
        XCTAssertEqual(mice.filter { $0.kind == .matchedBySerial }.count, 1)
        let linked = try! XCTUnwrap(mice.first { if case .linked = $0.kind { return true } else { return false } })
        XCTAssertEqual(linked.connectionTypes, [.dongle, .bluetooth])
        // The second Naga shares the dongle with the linked one, so it can't be linked to it.
        let second = try! XCTUnwrap(mice.first { $0.id == "preview-naga-2" })
        XCTAssertTrue(data.linkTargets(for: second).isEmpty)
        XCTAssertEqual(data.answers(for: second).count, 1)
    }

    func testLinkTargetsAreTheSameModelOnOtherConnections() {
        var data = seenOnDongle()
        data.recordSeen(btKey, model: naga, connection: .bluetooth, productID: 0x00B5, at: now)
        data.recordSeen("COBRA", model: "Razer Cobra HyperSpeed", connection: .bluetooth, productID: 0x00DC, at: now)
        let bt = try! XCTUnwrap(data.mice.first { $0.id == btKey })
        XCTAssertEqual(data.linkTargets(for: bt).map(\.id), [dongleKey])
    }

    // MARK: - Store

    func testStoreRoundTripAndAnOldInstallWithNoStore() throws {
        let suite = "MouseLinkTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MouseLinkStore(defaults: defaults)
        // No store yet: no links, every key is its own.
        XCTAssertEqual(store.load(), MouseLinkData())
        XCTAssertEqual(store.load().resolve(btKey), btKey)
        let saved = MouseLinkData.preview(now: now)
        store.update { $0 = saved }
        XCTAssertEqual(MouseLinkStore(defaults: defaults).load(), saved)
    }

    func testAStoreThatDoesntDecodeReadsAsEmpty() throws {
        let suite = "MouseLinkTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not json".utf8), forKey: MouseLinkStore.defaultsKey)
        XCTAssertEqual(MouseLinkStore(defaults: defaults).load(), MouseLinkData())
    }

    func testAnUnchangedUpdateWritesNothing() throws {
        let suite = "MouseLinkTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        MouseLinkStore(defaults: defaults).update { _ in }
        XCTAssertNil(defaults.object(forKey: MouseLinkStore.defaultsKey))
    }

    func testUserSettingsAreWhatTheUserChanged() throws {
        let suite = "MouseLinkTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(MouseLinkStore.hasUserSettings("K", defaults: defaults))
        // History MacRazer keeps on its own doesn't count.
        defaults.set(0.5, forKey: "learnedDischargeRate-K")
        XCTAssertFalse(MouseLinkStore.hasUserSettings("K", defaults: defaults))
        // An emptied mapping table doesn't either.
        defaults.set(try JSONEncoder().encode([Int: RemapAction]()), forKey: "buttonMappings-K")
        XCTAssertFalse(MouseLinkStore.hasUserSettings("K", defaults: defaults))
        defaults.set(try JSONEncoder().encode([3: RemapAction.doubleClick]), forKey: "buttonMappings-K")
        XCTAssertTrue(MouseLinkStore.hasUserSettings("K", defaults: defaults))
        defaults.removeObject(forKey: "buttonMappings-K")
        defaults.set(1600, forKey: "customDPI-K")
        XCTAssertTrue(MouseLinkStore.hasUserSettings("K", defaults: defaults))
    }

    // MARK: - Wording

    func testTheQuestionReadsAsTheBriefWordsIt() {
        let question = MouseLinkQuestion(
            key: btKey, model: naga, connection: .bluetooth,
            candidates: [.init(key: dongleKey, connections: [.init(connection: .dongle, productID: 0x00B4, lastSeen: now)])],
            hasOwnSettings: false)
        XCTAssertEqual(question.body, "A Razer Naga V2 HyperSpeed just connected over Bluetooth. You have settings "
                       + "for one on its dongle. If it's the same mouse, MacRazer can use those settings here too.")
        XCTAssertEqual(MouseLinkQuestion.keepLabel([.dongle]), "Keep the dongle's settings")
        XCTAssertEqual(MouseLinkQuestion.keepLabel([.bluetooth]), "Keep the Bluetooth settings")
        XCTAssertEqual(MouseLinkQuestion.keepLabel([.bluetooth, .wired]), "Keep the cable and Bluetooth settings")
        XCTAssertFalse(question.body.contains("\u{2014}"))
    }
}
