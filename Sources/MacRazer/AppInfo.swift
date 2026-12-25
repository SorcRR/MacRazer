// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// What the app knows about itself. One place, because four files had grown their own read of
/// `CFBundleShortVersionString` and they didn't agree on the fallback — which mattered, since
/// one of those disagreements is deliberate (see below) and the rest were accidents.
enum AppInfo {
    /// The bundle's marketing version, or nil under `swift run`, which has no bundle.
    static var version: String? {
        renderVersion ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
    }

    /// The version a `render-*` command shows, from its `version=` argument, so a screenshot
    /// rendered from a `swift build` binary doesn't say "vdev". Set once before rendering.
    nonisolated(unsafe) static var renderVersion: String?

    static var build: String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }

    /// For showing a human. "dev" reads as what it is.
    static var displayVersion: String { version ?? "dev" }

    static var displayBuild: String { build ?? "—" }

    /// For `VersionCompare`. Deliberately **not** `displayVersion`: "0" sorts older than any
    /// real release, so a dev build always sees an update as available, whereas "dev" parses
    /// to 0 by accident rather than by intent and reads as a bug when you meet it.
    static var comparableVersion: String { version ?? unversioned }
    /// A version without the "-dev" a build between releases carries (Scripts/build-app.sh):
    /// "0.8.0-dev" is the 0.8.0 it's built from, so switching between the two isn't an update.
    static func releaseVersion(_ version: String) -> String {
        version.hasSuffix("-dev") ? String(version.dropLast(4)) : version
    }
    /// `comparableVersion` for a build with no version: `swift run`.
    static let unversioned = "0"
}

/// Every URL that identifies this project. Also one place: the repository host appeared in
/// four files, so a rename would have left the updater polling one place while the About
/// window linked to another — and nothing would have failed loudly, the update card would
/// just have quietly stopped finding releases.
/// Somewhere else entirely. `ProjectLinks` is every URL that identifies *this* project, and
/// putting an unrelated one in there would make that sentence false for whoever adds the next.
enum ElsewhereLinks {
    /// The About window's "For developers" section.
    static let hiveship = URL(string: "https://hiveship.app/")!
}

/// The app's Leave a Tip buttons. The Worker knows each by its raw value (`PLACES` in its
/// tip-clicks.ts) and counts one it doesn't know as "other", so add a new one there too.
enum TipPlace: String, CaseIterable {
    case about, holiday, menu, popover, remap, settings, updated
    case deviceTest = "device-test"
    case issueReport = "issue-report"
}

enum ProjectLinks {
    static let repo = URL(string: "https://github.com/SorcRR/MacRazer")!
    /// The homepage, served by Cloudflare from the private Worker repository. GitHub Pages still
    /// serves docs/, which only redirects the old sorcrr.github.io/MacRazer/ address here, so
    /// older builds' links keep working.
    static let site = URL(string: "https://macrazer.com/")!
    static let tip = URL(string: "https://ko-fi.com/sorcrr")!
    /// What a Leave a Tip button opens: the Worker, which counts the click and goes on to
    /// `tip`. In a build without the Worker, `tip` itself.
    static func tip(from place: TipPlace) -> URL { WorkerEndpoint.tip(from: place, appVersion: AppInfo.version) ?? tip }
    static let developer = URL(string: "https://github.com/SorcRR")!
    /// The homepage's section on usage stats: what's sent, and how to delete it.
    static let privacy = URL(string: "https://macrazer.com/#privacy")!

    static let issues = repo.appendingPathComponent("issues")
    /// Where a report goes when Send can't: offline, over the daily cap, or refused.
    static let contactEmail = "contact@macrazer.com"
    /// The longest email link offered. Mail apps differ in how much of a link they take, and
    /// some open nothing past a few thousand characters. Measured on the link itself, after
    /// percent-encoding, which can triple a report full of quotes, braces and line breaks.
    static let maxMailLink = 6000

    /// A new email to `contactEmail`, started with `subject` and `body`. A body too long for
    /// `maxLength` is cut, whole characters at a time, and says so.
    static func mail(subject: String, body: String = "", maxLength: Int = maxMailLink) -> URL {
        func link(_ body: String) -> URL {
            var components = URLComponents()
            components.scheme = "mailto"
            components.path = contactEmail
            components.queryItems = [URLQueryItem(name: "subject", value: subject)]
                + (body.isEmpty ? [] : [URLQueryItem(name: "body", value: body)])
            return components.url!
        }
        let whole = link(body)
        guard whole.absoluteString.count > maxLength else { return whole }
        // The longest start of the body whose link fits, found by halving.
        let characters = Array(body)
        let marker = "\n\n(cut short)"
        var low = 0, high = characters.count
        while low < high {
            let mid = (low + high + 1) / 2
            if link(String(characters[..<mid]) + marker).absoluteString.count <= maxLength { low = mid } else { high = mid - 1 }
        }
        return link(String(characters[..<low]) + marker)
    }
    /// Where "Full release notes" goes: the popover shows a parsed summary, this is the
    /// unabridged original.
    static let latestRelease = repo.appendingPathComponent("releases/latest")
    /// One release's DMG, by version. The updater fetches the exact release it announced, not
    /// GitHub's "latest" pointer: the app picks the newest release itself, by version number,
    /// while GitHub picks "latest" by date or by hand, and the two can disagree (a hotfix for an
    /// older line published after a newer release). Pinning the download to the announced
    /// version means the card can never offer one version and install another.
    ///
    /// `tag` is the release's tag as GitHub reported it, when the last check recorded one. When
    /// it did not, the card having been restored from preferences at launch or read from a
    /// cache older than the field, the tag is rebuilt as `v<version>`, which is how
    /// `Scripts/release.sh` tags every release. `Scripts/make-dmg.sh` keeps the asset named
    /// `MacRazer.dmg` on every release.
    static func dmg(forVersion version: String, tag: String? = nil) -> URL {
        repo.appendingPathComponent("releases/download/\(tag ?? "v\(version)")/MacRazer.dmg")
    }
    /// The list, not `releases/latest`. The app shows the span between the version you are on
    /// and the one you are getting, and one release cannot describe a span.
    ///
    /// 20 because GitHub's JSON is about 6 KB per release once the author and asset objects
    /// are counted, so this is a ~120 KB ceiling on a once-a-day request. It covers roughly
    /// five years at this project's rate. Anyone further behind sees the most recent releases
    /// only, which is already more than anybody reads.
    ///
    /// `releases/latest` filtered drafts and prereleases on GitHub's side. The list does not,
    /// so that rule now lives in `ReleaseSpan` where it can be tested.
    static let releasesAPI =
        URL(string: "https://api.github.com/repos/SorcRR/MacRazer/releases?per_page=20")!

    // Upstream, credited in the About window and NOTICE.md.
    static let openRazer = URL(string: "https://github.com/openrazer/openrazer")!
    static let cobraHyperSpeedPR = URL(string: "https://github.com/openrazer/openrazer/pull/2583")!
}

/// The Worker behind the device test's Send and the usage stats. It lives in the private
/// SorcRR/macrazer-worker repository. Nil in any
/// build that wasn't given one: a clone, a fork, CI, `swift run`. Those builds hide and switch
/// off everything that would talk to it, so a build from someone else's checkout never
/// sends anything to the maintainer's Worker, or anywhere.
///
/// `Scripts/build-app.sh` writes the address into the bundle's Info.plist from DOMAIN in the
/// maintainer's private settings file (see that repository's README). It is never in the repository.
enum WorkerEndpoint {
    static let infoKey = "MacRazerWorkerURL"
    /// For pointing a development build at `wrangler dev`: `MACRAZER_WORKER_URL=http://127.0.0.1:8787`.
    /// Only a `swift run` build reads it. A packaged app ignores it, so nothing in its launch
    /// environment can send reports, reply addresses included, somewhere else.
    static let environmentKey = "MACRAZER_WORKER_URL"

    static let base: URL? = resolve(environment: ProcessInfo.processInfo.environment[environmentKey],
                                    bundled: Bundle.main.object(forInfoDictionaryKey: infoKey) as? String,
                                    isPackaged: AppInfo.version != nil)

    static func resolve(environment: String?, bundled: String?, isPackaged: Bool) -> URL? {
        isPackaged ? parse(bundled) : parse(environment) ?? parse(bundled)
    }

    static var deviceReports: URL? { base?.appendingPathComponent("v1/device-report") }
    /// "Report an Issue…"; see `IssueReport`.
    static var issueReports: URL? { base?.appendingPathComponent("v1/issue-report") }
    /// The crash report window; see `CrashReporting`.
    static var crashReports: URL? { base?.appendingPathComponent("v1/crash-report") }
    static var usageStats: URL? { base?.appendingPathComponent("v1/stats") }
    /// What's been confirmed on each mouse since this build; see `SupportList`.
    static var supportList: URL? { base?.appendingPathComponent("v1/support-list") }
    /// The updater's download of one release, through the Worker so it's counted. The Worker
    /// redirects to the same file as `ProjectLinks.dmg(forVersion:tag:)`, and the updater goes
    /// there itself if this fails.
    static func download(tag: String, base: URL? = base) -> URL? {
        guard let base else { return nil }
        var components = URLComponents(url: base.appendingPathComponent("v1/download"), resolvingAgainstBaseURL: false)
        components?.setEncodedQuery([URLQueryItem(name: "via", value: "update"), URLQueryItem(name: "tag", value: tag)])
        return components?.url
    }
    /// The link behind a Leave a Tip button. The browser opens it, only on a click; the Worker
    /// counts the button and the app version, with no ID for the Mac, and redirects to
    /// `ProjectLinks.tip`.
    static func tip(from place: TipPlace, appVersion: String?, base: URL? = base) -> URL? {
        guard let base else { return nil }
        var components = URLComponents(url: base.appendingPathComponent("v1/tip"), resolvingAgainstBaseURL: false)
        components?.setEncodedQuery([URLQueryItem(name: "from", value: place.rawValue), URLQueryItem(name: "app", value: appVersion ?? "dev")])
        return components?.url
    }
    /// The Worker's limit on mice per request (`MAX_MICE` in its releases.ts).
    static let maxMice = 4

    /// The update check. It says which app version this is (nil, for a `swift run` build, goes
    /// as "dev"). `AnonymousCountReporter` sends the same request with the connected mouse
    /// models and the usage stats answer and its changes. The Worker counts those per day with
    /// no ID for the Mac, so they need no consent the way the usage stats do; the homepage's
    /// privacy section says so.
    /// `count` asks the Worker to record the count before it answers, and to say so with
    /// `x-counted: 1` (`AnonymousCountReporter.counted`); a plain update check leaves it out.
    static func releases(appVersion: String?, mice: [UsagePing.Mouse] = [], stats: UsageStatsConsent? = nil,
                         changes: [UsageStatsConsent.Change] = [], count: Bool = false, base: URL? = base) -> URL? {
        guard let base else { return nil }
        var components = URLComponents(url: base.appendingPathComponent("v1/releases"), resolvingAgainstBaseURL: false)
        let items = [URLQueryItem(name: "app", value: appVersion ?? "dev")]
            + mice.prefix(maxMice).map { URLQueryItem(name: "mouse", value: mouseValue($0)) }
            + (stats.map { [URLQueryItem(name: "stats", value: $0.countValue)] } ?? [])
            + changes.map { URLQueryItem(name: "change", value: $0.rawValue) }
            + (count ? [URLQueryItem(name: "count", value: "1")] : [])
        components?.setEncodedQuery(items)
        return components?.url
    }

    /// `<pid>.<link>.<0|1>.<name>`: four hex digits, the link, whether it's supported, and the
    /// name last, since only the name can hold a dot.
    static func mouseValue(_ mouse: UsagePing.Mouse) -> String {
        String(format: "%04x", mouse.pid & 0xFFFF) + ".\(mouse.link).\(mouse.supported ? 1 : 0).\(mouse.name)"
    }

    /// An origin and nothing else: https, or plain http only to this Mac for `wrangler dev`.
    /// Anything else counts as not configured rather than as somewhere to send reports.
    static func parse(_ value: String?) -> URL? {
        guard let value, let components = URLComponents(string: value),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/" else { return nil }
        let local = host == "127.0.0.1" || host == "localhost"
        guard components.scheme == "https" || (components.scheme == "http" && local) else { return nil }
        var origin = components
        origin.path = ""
        return origin.url
    }
}

extension URLComponents {
    /// Sets the query with every value fully encoded. `queryItems` leaves "+" alone, and the
    /// Worker and GitHub both read a "+" as a space, so "Pro+" and a version like "0.9.0+abc"
    /// arrived changed.
    mutating func setEncodedQuery(_ items: [URLQueryItem]) {
        percentEncodedQueryItems = items.map {
            // Nil only for text that can't be encoded at all (a lone surrogate); left to
            // URLComponents then, rather than dropping the value.
            URLQueryItem(name: $0.name, value: $0.value.map {
                $0.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed)
                    ?? $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            })
        }
    }

    /// What a query value may hold unencoded: the usual, less the characters a form decoder
    /// reads specially.
    static let queryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=;")
        return allowed
    }()
}
