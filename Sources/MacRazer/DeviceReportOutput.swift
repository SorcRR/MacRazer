// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// The ways a device report leaves the test window, and the checks on what the person typed.
/// Pure, so the rules (what goes where, what's refused) are tested without a window.
enum DeviceReportOutput {
    /// Limits on the free-text fields. Characters are what the person sees and the counter
    /// shows. UTF-16 code units are what the Worker counts (a JavaScript string's length),
    /// and one character can be many of them, so `cleaned` keeps each field within both and
    /// a real report is never refused for its length.
    static let maxComment = 2000
    static let maxCommentUnits = 8000
    static let maxCredit = 64
    static let maxCreditUnits = 256
    static let maxEmail = 254

    /// The report as JSON. `forPublic` gives `publicCopy`: a GitHub issue is public.
    static func json(_ report: DeviceReport, forPublic: Bool, pretty: Bool = true) -> String {
        let copy = forPublic ? publicCopy(report) : report
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return String(decoding: (try? encoder.encode(copy)) ?? Data(), as: UTF8.self)
    }

    /// The report as a GitHub issue may show it. No reply email: that is only for the
    /// maintainer. Of the apps running on the person's Mac, only Razer's are named. Any other
    /// app that watches mouse buttons, or sent a recorded key, becomes a count or "another app".
    /// The report Send emails keeps every name.
    static func publicCopy(_ report: DeviceReport) -> DeviceReport {
        var copy = report
        copy.replyEmail = nil
        // Razer's by the scan, or by its name: a key Synapse posted still says so after the
        // person quit it and Review scanned again.
        let scanned = Set(report.software?.razer ?? [])
        let razer = { (name: String) in scanned.contains(name) || name.lowercased().hasPrefix("razer") }
        if var software = copy.software {
            let others = software.mouseTaps.filter { !razer($0) }.count + (software.otherApps ?? 0)
            software.mouseTaps = software.mouseTaps.filter(razer)
            software.otherApps = others == 0 ? nil : others
            copy.software = software
        }
        if var sideKeys = copy.sideKeys {
            // Keys listed by usage (a mouse outside the table, or a link not yet verified) may
            // include a keyboard sharing the receiver: only counts and timing go public.
            if SideKeys.verifiedModel(productID: report.device.productID) == nil {
                for i in sideKeys.keys.indices {
                    // The side button number names the key as surely as the usage does.
                    sideKeys.keys[i].usage = 0
                    sideKeys.keys[i].index = nil
                    sideKeys.keys[i].keyboardTypes = nil
                }
            }
            // Keyboard keys among the other inputs (a modifier, Print Screen) are never named
            // in public, whatever the link.
            sideKeys.other.removeAll { $0.hasPrefix(String(format: "%02x:", kHIDPage_KeyboardOrKeypad)) }
            var posted: [String] = []
            for app in sideKeys.posted.map({ razer($0) ? $0 : anotherApp }) where !posted.contains(app) { posted.append(app) }
            sideKeys.posted = posted
            copy.sideKeys = sideKeys
        }
        if var data = copy.buttons.data, let keys = data.keys {
            var kept: [DeviceReport.KeyPress] = []
            for var key in keys {
                if let app = key.postedBy, !razer(app) { key.postedBy = anotherApp }
                if !kept.contains(key) { kept.append(key) }
            }
            data.keys = kept
            copy.buttons.data = data
        }
        return copy
    }

    static let anotherApp = "another app"

    /// The most a report may be, as compact JSON: the Worker refuses anything bigger.
    static let maxReportBytes = 16 * 1024

    /// What `fitted` leaves of the DPI button check.
    static let minTraceEvents = 12

    static func size(_ report: DeviceReport) -> Int { json(report, forPublic: false, pretty: false).utf8.count }

    /// The report cut to fit `maxReportBytes`, so Send never fails on size. A normal run is a
    /// few KB and comes back untouched. A long one sheds per-command evidence first, a step at
    /// a time, Identify's last since it shows which ids answered, and Lighting's effect reads
    /// and Polling's newer command after all of them (`isEffectRead`, `isPollingRate2`); then the end of the DPI
    /// button check's messages; then the side buttons part's extra entries; then, only if that
    /// isn't enough, the end of the comment, which can be 2000 emoji of many bytes each.
    static func fitted(_ report: DeviceReport, maxBytes: Int = maxReportBytes) -> DeviceReport {
        var r = report
        let evidence: [(String, WritableKeyPath<DeviceReport, [RecordingChannel.Exchange]>)] = [
            ("lighting", \.lighting.exchanges), ("polling", \.polling.exchanges), ("dpi", \.dpi.exchanges),
            ("battery", \.battery.exchanges), ("buttons", \.buttons.exchanges), ("identify", \.identify.exchanges),
        ]
        for (name, path) in evidence where size(r) > maxBytes && !r[keyPath: path].isEmpty {
            // Lighting keeps its effect reads, a few short lines: the ones after the red say
            // whether a mouse that showed no red took it. They go last, below.
            // Polling keeps its polling_rate2 commands: only they say whether the mouse took a
            // rate above 1000 Hz (`DeviceTestSteps.pollingWithFasterCheck`).
            r[keyPath: path] = switch name {
            case "lighting": r[keyPath: path].filter(isEffectRead)
            case "polling": r[keyPath: path].filter(isPollingRate2)
            default: []
            }
            r.exchangesDropped = (r.exchangesDropped ?? []) + [name]
        }
        if size(r) > maxBytes { r.lighting.exchanges = [] }
        if size(r) > maxBytes { r.polling.exchanges = [] }
        // Then the DPI button check's latest messages, down to a few.
        while size(r) > maxBytes, var phase = r.dpiButton?.driver, phase.events.count > minTraceEvents {
            // A few at a time: each pass encodes the whole report to measure it.
            let cut = min(6, phase.events.count - minTraceEvents)
            phase.events.removeLast(cut)
            phase.eventsDropped = (phase.eventsDropped ?? 0) + cut
            r.dpiButton?.driver = phase
        }
        // Then the side buttons part's lists, which a normal run keeps whole, before the
        // person's own words: other inputs and channels down to a few, then keys outside a row
        // from the end, then any key from the end, down to as many as a row has.
        while size(r) > maxBytes, var keys = r.sideKeys {
            if keys.other.count > 4 { keys.other.removeLast() }
            else if keys.keyboards.count > 2 { keys.keyboards.removeLast() }
            else if keys.keys.count > SideKeys.numberRow.count {
                // A list by usage puts the row's keys after the letters: keys outside the row go first.
                keys.keys.remove(at: keys.keys.lastIndex { $0.index == nil } ?? keys.keys.count - 1)
                keys.keysDropped = (keys.keysDropped ?? 0) + 1
            } else { break }
            r.sideKeys = keys
        }
        // One trim fits, since it measures the comment as the encoder writes it (see
        // `ReportComment`). The loop is only a guard in case that measurement and the
        // report's encoding ever disagree.
        while case let excess = size(r) - maxBytes, excess > 0, let comment = r.comment, !comment.isEmpty {
            r.comment = ReportComment.trimmed(comment, dropping: excess)
        }
        return r
    }

    /// A `RazerCommands.getEffect` exchange: which effect a zone held when asked.
    static func isEffectRead(_ exchange: RecordingChannel.Exchange) -> Bool {
        exchange.commandClass == 0x0F && exchange.commandId == 0x82
    }

    /// A polling_rate2 read or write (`RazerCommands.getPollingRate2`, `setPollingRate2`).
    static func isPollingRate2(_ exchange: RecordingChannel.Exchange) -> Bool {
        exchange.commandClass == 0x00 && [0x40, 0xC0].contains(exchange.commandId)
    }

    /// "mouse", or "keyboard" or "mousepad" for an accessory's lighting test.
    static func noun(_ report: DeviceReport) -> String {
        report.accessory?.kind.label.lowercased() ?? "mouse"
    }

    /// The report as it leaves a test window: `comment` already cleaned by the window (the
    /// mouse test puts the dock line ahead of it), the credit and reply email cleaned here, a
    /// bad email left out, and the verdict worked out. Not yet `fitted`: see `FitCache`.
    static func prepared(_ report: DeviceReport, comment: String?, credit: String, replyEmail: String) -> DeviceReport {
        var report = report
        report.comment = comment
        report.credit = cleaned(credit, max: maxCredit, units: maxCreditUnits, singleLine: true)
        report.replyEmail = emailProblem(replyEmail) == nil
            ? cleaned(replyEmail, max: maxEmail, units: maxEmail, singleLine: true) : nil
        report.verdict = report.currentVerdict()
        return report
    }

    /// `fitted`, remembered for the last report it was asked about. Fitting encodes the
    /// report to measure it, and a review screen asks on every keystroke.
    struct FitCache {
        private var last: (input: DeviceReport, output: DeviceReport)?

        mutating func fitted(_ report: DeviceReport) -> DeviceReport {
            if let last, last.input == report { return last.output }
            let output = DeviceReportOutput.fitted(report)
            last = (report, output)
            return output
        }
    }

    static func issueTitle(_ report: DeviceReport) -> String {
        let prefix = report.verdict?.subjectPrefix(noun: noun(report)) ?? "Device report"
        return "\(prefix): \(report.device.name) (\(String(format: "0x%04X", report.device.productID)))"
    }

    /// A short readable summary for the top of an issue, above the full JSON. `withComment`
    /// false leaves the comment out, for a link that would be too long with it.
    static func summary(_ report: DeviceReport, withComment: Bool = true) -> String {
        let report = publicCopy(report)
        var lines = ["**\(report.device.name)**, product ID \(String(format: "0x%04X", report.device.productID))"
                     + (report.identify.data?.firmware.map { ", firmware \($0)" } ?? "")
                     + (report.device.connection.map { $0 == .bluetooth ? ", over Bluetooth" : ", over the \($0.rawValue)" } ?? "")]
        if let verdict = report.verdict {
            if !verdict.passed.isEmpty { lines.append("Passed: " + verdict.passed.joined(separator: ", ")) }
            if !verdict.failed.isEmpty { lines.append("Failed: " + verdict.failed.joined(separator: ", ")) }
            if !verdict.notSupported.isEmpty {
                lines.append("Not on this \(noun(report)): " + verdict.notSupported.joined(separator: ", "))
            }
            if !verdict.skipped.isEmpty { lines.append("Skipped: " + verdict.skipped.joined(separator: ", ")) }
        }
        if let reads = report.capabilities?.reads {
            var answered: [String] = []
            for read in reads where read.answer == .answered && read.led == nil && !answered.contains(read.name) {
                answered.append(read.name)
            }
            // Unique: over Bluetooth, brightness and the zone effect both name an LED.
            var leds: [String] = []
            for led in reads.filter({ $0.answer == .answered }).compactMap(\.led) {
                let hex = String(format: "0x%02X", led)
                if !leds.contains(hex) { leds.append(hex) }
            }
            if !leds.isEmpty { answered.append("lighting zones " + leds.joined(separator: " ")) }
            if let table = report.capabilities?.buttonTable, !table.isEmpty {
                answered.append("button table (\(table.count) \(table.count == 1 ? "entry" : "entries"))")
            }
            lines.append("Also answers: " + (answered.isEmpty ? "none of the extra reads" : answered.joined(separator: ", ")))
        }
        if let software = report.software, !software.isEmpty {
            var names = software.razer + software.mouseTaps
            if let others = software.otherApps { names.append("\(others) other \(others == 1 ? "app" : "apps")") }
            lines.append("Running, can take the buttons: " + DeviceTestVerdict.names(names))
        }
        if let keys = report.buttons.data?.keys {
            let label = report.buttons.outcome == .passed || keys.isEmpty ? "Keys recorded" : "Keys only, no mouse buttons"
            lines.append(label + ": " + (keys.isEmpty ? "none" : keys.map(\.displayName).joined(separator: ", ")))
        }
        if let unheard = report.buttons.data?.unheard, unheard > 0 {
            lines.append("Buttons not heard: \(unheard)")
        }
        let changes = buttonStepChanges(report.buttons.data?.events ?? [])
        if !changes.isEmpty { lines.append("Changed during the button step: " + changes.joined(separator: ", ")) }
        lines += dpiButtonLines(report.dpiButton)
        lines += sideKeysLines(report.sideKeys)
        lines += sideKeypadLines(report.sideKeypad)
        if withComment, let comment = report.comment, !comment.isEmpty {
            lines.append("\n> " + comment.replacingOccurrences(of: "\n", with: "\n> "))
        }
        if let credit = report.credit, !credit.isEmpty { lines.append("Credit: \(credit)") }
        return lines.joined(separator: "\n")
    }

    /// One line for the DPI button check, with how many messages came on each report
    /// id, and how often each mouse button was pressed. The Worker's report email words it the same way.
    static func dpiButtonLines(_ data: DeviceReport.DpiButtonData?) -> [String] {
        guard let data, let driver = data.driver else { return [] }
        var parts: [String]
        switch data.driverWrite {
        case .alreadySet?: parts = ["already in driver mode"]
        case .unreadable?: parts = ["mode unreadable, nothing written"]
        case .notTaken?: parts = ["driver mode not taken"]
        case .notReadBack?: parts = ["driver mode not read back"]
        case .written?, nil: parts = []
        }
        var sources: [(name: String, count: Int)] = []
        for event in driver.events where event.down != false {
            let name = event.button.map { "mouse button \($0)" } ?? event.report.map { "report \($0)" } ?? "Bluetooth service"
            if let i = sources.firstIndex(where: { $0.name == name }) { sources[i].count += 1 } else { sources.append((name, 1)) }
        }
        parts.append(sources.isEmpty ? "nothing heard" : sources.map { "\($0.name) ×\($0.count)" }.joined(separator: ", "))
        if let before = driver.dpiBefore, let after = driver.dpiAfter, before != after { parts.append("DPI changed") }
        if driver.linkDropped { parts.append("Bluetooth dropped") }
        if data.restored == false { parts.append("normal mode not confirmed afterwards") }
        return ["DPI buttons, driver mode: " + parts.joined(separator: "; ")]
    }

    /// Up to four lines for the side buttons check: what was heard and on which channels, how
    /// the timing went, other keys and inputs from the mouse, and what got in the way. The
    /// Worker's report email words them the same way.
    static func sideKeysLines(_ data: DeviceReport.SideKeysData?) -> [String] {
        guard let data else { return [] }
        var heard: String
        if let model = data.model, model.inTable, let total = model.rowKeys, let got = model.rowHeard {
            heard = "\(got) of \(total) heard"
            if let extra = model.extra, extra > 0 { heard += extra == 1 ? ", 1 other key" : ", \(extra) other keys" }
        } else {
            heard = data.keys.count == 1 ? "1 key heard" : "\(data.keys.count) keys heard"
        }
        if !data.keyboards.isEmpty {
            let links = Array(Set(data.keyboards.compactMap(\.transport))).sorted()
            heard += "; \(data.keyboards.count) keyboard channel" + (data.keyboards.count == 1 ? "" : "s")
                + (links.isEmpty ? "" : " (" + links.joined(separator: ", ") + ")")
        }
        if data.copies > 0 { heard += "; copies dropped \(data.copies)" }
        var lines = ["Side buttons: " + heard]

        if !data.keys.isEmpty, data.permissions.tap {
            var timing = ["matched \(data.matched) of \(data.mouseDowns)"]
            let stamps = data.keys.compactMap(\.stampUs), arrivals = data.keys.compactMap(\.arrivalUs)
            if let low = stamps.map(\.min).min(), let high = stamps.map(\.max).max() {
                timing.append("stamps differ \(low) to \(high) us")
            }
            if let low = arrivals.map(\.min).min(), let high = arrivals.map(\.max).max() {
                timing.append("the tap came \(low) to \(high) us after the mouse")
            }
            timing.append("tap first \(data.tapFirst) " + (data.tapFirst == 1 ? "time" : "times"))
            if data.unmatchedMouse > 0 { timing.append("\(data.unmatchedMouse) from the mouse never seen by the tap") }
            if data.unmatchedTap > 0 { timing.append("\(data.unmatchedTap) seen by the tap but not from the mouse") }
            if let stamps = data.clock?.stamps { timing.append("event stamps read as \(stamps)") }
            lines.append("Side buttons, timing: " + timing.joined(separator: "; "))
        }

        // A public copy has a list by usage stripped to 0 (`publicCopy`): nothing to name.
        let outside = data.keys.filter { $0.index == nil && $0.usage != 0 }.map { String(format: "07:%02x", $0.usage) }
        if data.model?.inTable == true, !outside.isEmpty || !data.other.isEmpty {
            lines.append("Side buttons, other keys from the mouse: " + (outside + data.other).joined(separator: ", "))
        } else if !data.other.isEmpty {
            lines.append("Side buttons, other inputs from the mouse: " + data.other.joined(separator: ", "))
        }

        var problems: [String] = []
        if data.secureInput?.atStart == true || data.secureInput?.atEnd == true { problems.append("Secure Input was on") }
        if !data.permissions.listener { problems.append("couldn't open the mouse") }
        if !data.permissions.tap { problems.append(data.permissions.inputMonitoring ? "the tap didn't start" : "no Input Monitoring") }
        if data.repeatsFromMouse { problems.append("the mouse sent a key down twice") }
        if data.clock?.stamps == "unusable" { problems.append("event stamps unusable") }
        if !data.posted.isEmpty { problems.append("posted by " + data.posted.joined(separator: ", ")) }
        if data.ended == .timeout { problems.append("time ran out") }
        if !problems.isEmpty { lines.append("Side buttons, problems: " + problems.joined(separator: "; ")) }
        return lines
    }

    /// Two lines for the side keypad check: how holding the keypad's channel went, and each
    /// entry's stand-in key. The Worker's report email words them the same way.
    static func sideKeypadLines(_ data: DeviceReport.SideKeypadData?) -> [String] {
        guard let data else { return [] }
        var hold: String
        if data.seize.isEmpty {
            hold = "no keyboard channel"
        } else if let heard = data.seizedHeard {
            hold = heard ? "heard" : "nothing heard"
            if let reached = data.seizedReachedMac { hold += reached ? "; the key still reached macOS" : "; kept from macOS" }
        } else {
            hold = "macOS said no (" + data.seize.joined(separator: ", ") + ")"
        }
        var lines = ["Side keypad, holding it: " + hold]
        guard !data.entries.isEmpty else { return lines + ["Side keypad, stand-in keys: no entry typing 1"] }
        var parts = ["slot " + (data.slot.map(String.init) ?? "1 (none named)")]
        for entry in data.entries {
            let state: String
            if !entry.written { state = "refused" }
            else if !entry.readBack { state = "not read back" }
            else if data.heard.contains(entry.standInLabel) {
                state = data.tapSaw.contains(entry.standInLabel) ? "heard, tap saw it" : "heard, tap didn't see it"
            } else { state = "not heard" }
            parts.append(String(format: "0x%02X → F%d ", entry.id, 16 + entry.standIn - 0x6B) + state)
        }
        parts.append(data.restored == true ? "put back" : "NOT put back")
        return lines + ["Side keypad, stand-in keys: " + parts.joined(separator: "; ")]
    }

    /// How far before a change an input still counts as its cause, in ms. A change is
    /// stamped when the read that saw it started: up to one half-second wait plus one slow
    /// read (two timeouts on a dongle) after the press. The Worker uses the same window.
    static let quietWindowMs = 1500

    /// Each DPI or profile change after the button step's first read, as "DPI 1600 → 3200".
    /// One with no input from the mouse in the `quietWindowMs` before it gets "(no input)":
    /// a button that did it inside the mouse. The Worker's report email words it the same way.
    static func buttonStepChanges(_ events: [DeviceReport.ButtonEvent]) -> [String] {
        var dpi: Int?, slot: Int?, out: [String] = []
        for (i, event) in events.enumerated() {
            let quiet = !events[..<i].contains { $0.input != nil && event.ms - $0.ms <= quietWindowMs }
            let note = quiet ? " (no input)" : ""
            if let new = event.dpi {
                if let old = dpi { out.append("DPI \(old) → \(new)" + note) }
                dpi = new
            }
            if let new = event.slot {
                if let old = slot { out.append("profile \(old) → \(new)" + note) }
                slot = new
            }
        }
        return out
    }

    /// Past this, an issue link is too long to rely on: GitHub and browsers cut long ones off.
    static let maxIssueURLLength = 7000

    /// The new-issue link: the summary, and a request to paste the full report, which goes on
    /// the clipboard (`issueClipboard`). Never the JSON itself: a full report, escaped into a
    /// link, often runs past what GitHub accepts, and a cut-off report is worse than none.
    static func githubIssue(_ report: DeviceReport) -> URL {
        let ask = "\n\nThe full report is on your clipboard. Paste it below this line, please.\n\n"
        let footer = "_Sent from MacRazer's device test._"
        if let url = issueURL(title: issueTitle(report), body: summary(report) + ask + footer),
           url.absoluteString.count <= maxIssueURLLength {
            return url
        }
        // Only a long comment gets it this far, and the comment is in the report anyway.
        return issueURL(title: issueTitle(report), body: summary(report, withComment: false) + ask + footer)!
    }

    /// What Open GitHub issue puts on the clipboard: the public report in a collapsed JSON
    /// block, so pasting it into the issue reads well.
    static func issueClipboard(_ report: DeviceReport) -> String {
        "<details><summary>Full report</summary>\n\n```json\n" + json(report, forPublic: true) + "\n```\n</details>"
    }

    static func issueURL(title: String, body: String) -> URL? {
        var components = URLComponents(url: ProjectLinks.issues.appendingPathComponent("new"), resolvingAgainstBaseURL: false)
        components?.setEncodedQuery([URLQueryItem(name: "title", value: title), URLQueryItem(name: "body", value: body)])
        return components?.url
    }

    /// Why an email address can't be used, or nil if it's fine (or empty: it's optional).
    /// Deliberately loose: one @, something either side, a dot in the domain. Line breaks are
    /// refused outright, because this ends up as an email header on Send.
    static func emailProblem(_ email: String) -> String? {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        let problem = "That doesn't look like an email address."
        // No whitespace or control character of any kind: the Worker refuses them, and a
        // line break is how a header gets injected. U+FEFF counts as space to JavaScript.
        if trimmed.utf16.count > maxEmail || trimmed.unicodeScalars.contains(where: {
            $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0 == "\u{FEFF}"
        }) { return problem }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix(".")
        else { return problem }
        return nil
    }

    /// The free-text fields as they go into a report: trimmed, capped at `max` characters and
    /// `units` UTF-16 code units, empty as nil. Control characters go, since the Worker
    /// refuses them. Line breaks become plain "\n", or spaces when `singleLine`.
    static func cleaned(_ text: String, max: Int, units: Int, singleLine: Bool) -> String? {
        var scalars = String.UnicodeScalarView()
        for scalar in text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars {
            switch scalar {
            case "\n", "\r", "\u{85}", "\u{2028}", "\u{2029}": scalars.append(singleLine ? " " : "\n")
            case "\t": scalars.append(singleLine ? " " : "\t")
            default: if scalar.properties.generalCategory != .control { scalars.append(scalar) }
            }
        }
        var value = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        if value.count > max { value = String(value.prefix(max)) }
        if value.utf16.count > units {
            var kept = "", used = 0
            for character in value {
                used += character.utf16.count
                if used > units { break }
                kept.append(character)
            }
            value = kept
        }
        return value.isEmpty ? nil : value
    }
}
