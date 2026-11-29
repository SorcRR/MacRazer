// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Combine
import Foundation

/// A Razer mouse the support prompt asks about: not on the verified list, partly verified, or
/// verified here but not on another way it connects (`RazerDevices.needsReport`).
struct UnsupportedMouse: Equatable {
    let pid: Int
    let name: String
    /// False when the mouse is plugged in but the app can't open it yet (no Input Monitoring).
    /// The prompt then leads with the permission instead of the test.
    let canControl: Bool
}

/// What the app remembers about asking for one model. Keyed by PID, not serial: a second unit
/// of the same model tells us nothing new, while the cable, dongle and Bluetooth PIDs of one
/// mouse are separate links that each need testing.
struct SupportPromptRecord: Codable, Equatable {
    var timesAsked = 0
    var lastAsked: Date?
    /// "Don't ask for this mouse" in the window, or "Don't Ask Again" on the popover card.
    /// Earlier versions set it for Hide and Got It on the card too, and the two can't be
    /// told apart now, so those owners stay unasked.
    var declined = false
    /// A report for this PID was sent. Opening the GitHub issue counts only in a build that
    /// can't send, where it is the one way to report.
    var reported = false
    /// The app version the report was sent from. Nil for a report from before this was kept,
    /// which counts as an older version.
    var reportedVersion: String?
    /// The version the window last asked about this mouse in, first asks included. A new
    /// release past it asks once more (`SupportPromptPolicy.shouldAskOnRelease`).
    var askedVersion: String?
    /// The version the popover card was hidden in. Hiding it lasts until the next release.
    var hiddenVersion: String?
}

/// When to ask someone with an unsupported mouse to run the device test. Pure, so the cases
/// that are slow to reach by hand (the reminder a week later, a model promoted in a later
/// release) are tested.
enum SupportPromptPolicy {
    /// The first ask and one reminder. After that only the popover card is left, which the
    /// person sees only when they open the popover anyway.
    static let maxAsks = 2
    static let reminderAfter: TimeInterval = 7 * 24 * 60 * 60

    static func shouldAsk(pid: Int, record: SupportPromptRecord, enabled: Bool, now: Date) -> Bool {
        // Checked here and not only by the caller: a model promoted in a later release stops
        // asking without anything having to clear its record. A mouse fully supported on this
        // link is still asked about when another way it connects needs a report.
        guard enabled, RazerDevices.needsReport(pid: pid) else { return false }
        guard !record.declined, !record.reported, record.timesAsked < maxAsks else { return false }
        guard let last = record.lastAsked else { return true }
        return now.timeIntervalSince(last) >= reminderAfter
    }

    /// The card at the top of the popover. Stays until the person reports or declines, unlike
    /// the window, because it only shows when they've opened the popover themselves. Hiding it
    /// lasts until the next release. For a mouse already reported it is back on each release
    /// a test can confirm something on (`wantsRetest`).
    static func showsCard(pid: Int, record: SupportPromptRecord, enabled: Bool, version: String) -> Bool {
        guard enabled, RazerDevices.needsReport(pid: pid), !record.declined,
              isNewRelease(version, since: record.hiddenVersion) else { return false }
        return !record.reported || wantsRetest(pid: pid, record: record, enabled: enabled, version: version)
    }

    /// A new release for a mouse already reported that still isn't fully supported: worth
    /// testing again, since the release may have changed what works. Only when a test on this
    /// link can confirm something (not `nothingToRunHere`). "Don't ask for this mouse" still
    /// ends it for good, and a report sent from this version ends it until the next one.
    static func wantsRetest(pid: Int, record: SupportPromptRecord, enabled: Bool, version: String) -> Bool {
        guard enabled, version != devVersion, record.reported, !record.declined,
              isNewRelease(version, since: record.reportedVersion) else { return false }
        let ask = RazerDevices.ask(pid: pid)
        return ask.needsReport && !ask.nothingToRunHere
    }

    /// The window once per release, for every owner whose mouse still isn't fully supported,
    /// once the first asks are done: reported, or asked `maxAsks` times. Only when a test on
    /// this link can confirm something; a window just to point at another link isn't worth a
    /// ping each release. A reported mouse gets the "test again" wording (`wantsRetest`).
    static func shouldAskOnRelease(pid: Int, record: SupportPromptRecord, enabled: Bool, version: String) -> Bool {
        guard enabled, version != devVersion, !record.declined,
              isNewRelease(version, since: record.askedVersion) else { return false }
        if record.reported { return wantsRetest(pid: pid, record: record, enabled: enabled, version: version) }
        let ask = RazerDevices.ask(pid: pid)
        return record.timesAsked >= maxAsks && ask.needsReport && !ask.nothingToRunHere
    }

    /// A build run from source, which has no version. It never asks on a release: records
    /// from before versions were kept would all count as older.
    static let devVersion = "dev"

    /// Newer only, so a downgrade or a dev build doesn't count as a release. Nil is a version
    /// from before this was kept, which counts as older.
    static func isNewRelease(_ version: String, since: String?) -> Bool {
        guard let since else { return true }
        return VersionCompare.isNewer(version, than: since)
    }
}

/// The one check-up ask for a fully supported mouse. Only for someone new: it waits for two
/// days of use, days the app ran with the mouse connected, and asks on the next one. So it
/// lands once they've used it a little, however far apart those days are. It comes once per
/// Mac, not once per mouse. Someone who updated from a version without it is never asked
/// (`SupportPrompt.noteLaunch`). The test's thank-you screen, where it ends, has the tip
/// button.
enum CheckupPolicy {
    /// Days of use before the one it asks on.
    static let daysBefore = 2

    /// `daysUsed` counts today once the mouse has been connected today; nil when the app ran
    /// before this version, so the person isn't new.
    static func shouldAsk(pid: Int, daysUsed: Int?, asked: Bool, record: SupportPromptRecord,
                          enabled: Bool) -> Bool {
        guard enabled, !asked, let daysUsed, daysUsed > daysBefore else { return false }
        // Fully supported everywhere: a mouse that still needs a report gets the support
        // prompt instead. Not over Bluetooth, where the test only reads.
        guard RazerDevices.support(pid: pid) == .full, !RazerDevices.needsReport(pid: pid),
              RazerDevices.connection(pid: pid) != .bluetooth else { return false }
        return !record.declined && !record.reported
    }
}

/// The prompt's settings and per-model records, kept in `UserDefaults`.
@MainActor
final class SupportPrompt: ObservableObject {
    static let shared = SupportPrompt()

    static let enabledKey = "supportPrompt.enabled"
    static let recordsKey = "supportPrompt.records"
    static let checkupFirstUseKey = "supportPrompt.checkupFirstUse"
    static let checkupDaysKey = "supportPrompt.checkupDays"
    static let checkupLastDayKey = "supportPrompt.checkupLastDay"
    static let checkupAskedKey = "supportPrompt.checkupAsked"

    private let defaults: UserDefaults
    /// The running app's version, which a "test again" ask is tied to.
    let version: String
    @Published private(set) var records: [Int: SupportPromptRecord]
    /// Settings › "Ask me to help test my mouse".
    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }

    init(defaults: UserDefaults = .standard, version: String = AppInfo.version ?? SupportPromptPolicy.devVersion) {
        self.defaults = defaults
        self.version = version
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        // A record that fails to decode is treated as never asked: one extra prompt is the
        // worst that can happen.
        records = defaults.data(forKey: Self.recordsKey)
            .flatMap { try? JSONDecoder().decode([Int: SupportPromptRecord].self, from: $0) } ?? [:]
    }

    func record(pid: Int) -> SupportPromptRecord { records[pid] ?? SupportPromptRecord() }

    /// Starts the check-up's clock on the first run on this Mac. `firstRun` is read before
    /// anything else marks the app as having run (`LaunchAtLogin.appliedDefaultKey`), so an
    /// update from a version without the check-up never starts it, and is never asked.
    func noteLaunch(firstRun: Bool, now: Date = Date()) {
        guard firstRun, defaults.object(forKey: Self.checkupFirstUseKey) == nil else { return }
        defaults.set(now, forKey: Self.checkupFirstUseKey)
    }

    /// Counts today as a day of use, once, for someone whose check-up clock has started.
    /// Called while a mouse is connected.
    func noteUse(now: Date = Date(), calendar: Calendar = .current) {
        guard defaults.object(forKey: Self.checkupFirstUseKey) != nil,
              !defaults.bool(forKey: Self.checkupAskedKey) else { return }
        let parts = calendar.dateComponents([.year, .month, .day], from: now)
        let day = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        guard defaults.string(forKey: Self.checkupLastDayKey) != day else { return }
        defaults.set(day, forKey: Self.checkupLastDayKey)
        defaults.set(defaults.integer(forKey: Self.checkupDaysKey) + 1, forKey: Self.checkupDaysKey)
    }

    func shouldAskCheckup(pid: Int) -> Bool {
        let daysUsed = defaults.object(forKey: Self.checkupFirstUseKey) == nil
            ? nil : defaults.integer(forKey: Self.checkupDaysKey)
        return CheckupPolicy.shouldAsk(pid: pid, daysUsed: daysUsed, asked: defaults.bool(forKey: Self.checkupAskedKey),
                                       record: record(pid: pid), enabled: isEnabled)
    }

    /// Once shown, never again, whatever the answer.
    func markCheckupAsked() { defaults.set(true, forKey: Self.checkupAskedKey) }

    /// The window: the first asks and the reminder, then once per release.
    func shouldAsk(pid: Int, now: Date = Date()) -> Bool {
        let record = record(pid: pid)
        return SupportPromptPolicy.shouldAsk(pid: pid, record: record, enabled: isEnabled, now: now)
            || SupportPromptPolicy.shouldAskOnRelease(pid: pid, record: record, enabled: isEnabled, version: version)
    }

    func showsCard(pid: Int) -> Bool {
        SupportPromptPolicy.showsCard(pid: pid, record: record(pid: pid), enabled: isEnabled, version: version)
    }

    /// Whether an ask for this mouse is the "test again" one, which has its own wording.
    func isRetest(pid: Int) -> Bool {
        SupportPromptPolicy.wantsRetest(pid: pid, record: record(pid: pid), enabled: isEnabled, version: version)
    }

    /// Counts one of the first asks when it is one, and notes the version either way, so a
    /// release ask comes only with the next release.
    func markAsked(pid: Int, now: Date = Date()) {
        let first = SupportPromptPolicy.shouldAsk(pid: pid, record: record(pid: pid), enabled: isEnabled, now: now)
        update(pid) { [version] in
            if first { $0.timesAsked += 1; $0.lastAsked = now }
            $0.askedVersion = version
        }
    }

    func markDeclined(pid: Int) { update(pid) { $0.declined = true } }

    /// Not Now or Got It on the popover card: until the next release. "Don't ask for this
    /// mouse" in the window and "Don't Ask Again" on the card end it for good.
    func hideCard(pid: Int) { update(pid) { [version] in $0.hiddenVersion = version } }

    func markReported(pid: Int) { update(pid) { [version] in $0.reported = true; $0.reportedVersion = version } }

    private func update(_ pid: Int, _ change: (inout SupportPromptRecord) -> Void) {
        var record = record(pid: pid)
        change(&record)
        records[pid] = record
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.recordsKey) }
    }

    /// Marks a model reported once a test's report is sent, from wherever the test was opened.
    /// Opening the GitHub issue counts only where Send isn't offered: nothing says the issue was
    /// filed, but without it a build that can't send could never stop asking.
    func trackReports(from model: DeviceTestModel) -> AnyCancellable {
        model.$sendState.combineLatest(model.$issueOpened)
            .sink { [weak self, weak model] state, issueOpened in
                // `report` is read off the model, not from the publishers: it is set before
                // either of these changes and cleared by `reset` before they go back.
                guard let model, state == .sent || (issueOpened && !model.canSend),
                      let device = model.report?.device else { return }
                self?.markReported(pid: device.productID)
                // A link verified elsewhere asked for this one. The report answers it too, so
                // its card doesn't keep asking for a test that has been done.
                guard let link = device.connection.map(RazerConnection.init(reportConnection:)) else { return }
                for pid in RazerDevices.rowsAnswered(byReportFrom: device.productID, name: device.name, on: link) {
                    self?.markReported(pid: pid)
                }
            }
    }

    /// The first unverified mouse among `mice` when the app can't open it, because Input
    /// Monitoring is missing. Supported models are left to the setup window, which already
    /// asks for the permission.
    nonisolated static func mouseWithoutAccess(among mice: [HIDDevice.USBMouse], accessGranted: Bool) -> UnsupportedMouse? {
        guard !accessGranted,
              let mouse = mice.first(where: { !RazerDevices.fullySupported(pid: $0.pid) }) else { return nil }
        return UnsupportedMouse(pid: mouse.pid, name: mouse.name, canControl: false)
    }
}

extension RazerConnection {
    /// The registry's name for the link a device test report was run on.
    init(reportConnection: DeviceReport.Connection) {
        switch reportConnection {
        case .cable: self = .wired
        case .dongle: self = .wirelessDongle
        case .bluetooth: self = .bluetooth
        }
    }
}
