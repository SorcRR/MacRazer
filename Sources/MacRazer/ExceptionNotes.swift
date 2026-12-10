// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import ExceptionNote
import Foundation

/// The last Objective-C exception thrown on the main thread before a crash, read back from
/// the note `ExceptionNoteInstall` wrote. See there for why a crash log needs it.
struct ExceptionNote: Equatable {
    /// As written in the note: "2026-12-07 18:48:13.9120 -0800".
    var time: String
    /// "NSInvalidArgumentException: the reason".
    var what: String
    var frames: [String]

    init?(_ text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 2, Self.date(lines[0]) != nil else { return nil }
        time = lines[0]
        what = lines[1]
        frames = lines.dropFirst(2).filter { !$0.isEmpty }
    }

    /// Whether the exception came from the run that launched and crashed at these times. Process
    /// IDs get reused, so the ID in the file name isn't enough.
    func isFrom(launch: String?, crash: String?) -> Bool {
        guard let thrown = Self.date(time), let launch = launch.flatMap(Self.date),
              let crash = crash.flatMap(Self.date) else { return false }
        return thrown >= launch && thrown <= crash
    }

    /// A time as macOS writes it in a crash log, and as the note does.
    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSS Z"
        return formatter.date(from: text)
    }
}

/// The notes on disk, one file for each run of the app, named by its process ID. They stay on
/// the Mac: only a crash report the person sends carries one.
struct ExceptionNotes {
    var directory = StoreDirectory.default.appendingPathComponent("Exceptions", isDirectory: true)
    /// Long enough for someone who reopens the app days after a crash.
    static let keptFor: TimeInterval = 30 * 24 * 60 * 60

    func url(pid: Int) -> URL { directory.appendingPathComponent("\(pid).txt") }

    func note(pid: Int) -> ExceptionNote? {
        (try? String(contentsOf: url(pid: pid), encoding: .utf8)).flatMap(ExceptionNote.init)
    }

    /// Starts this run's note, and clears out old ones.
    func start(now: Date = Date()) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        removeOld(now: now)
        ExceptionNoteInstall(url(pid: Int(ProcessInfo.processInfo.processIdentifier)).path)
    }

    func removeOld(now: Date = Date()) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            guard let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(date) > Self.keptFor else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
