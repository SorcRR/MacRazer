// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation

/// Persists battery %/timestamp samples and derives a time-until-empty estimate.
///
/// No device API exists for this — we log samples and fit a discharge rate. Accuracy is
/// poor with little data and improves over time. Always present the result as an estimate.
struct BatterySample: Codable, Equatable {
    let t: Date
    let pct: Int
}

final class BatteryHistory {
    private let store: VersionedFileStore<[BatterySample]>
    private(set) var samples: [BatterySample] = [] {
        didSet { sessionRateCache = nil }
    }
    /// `sessionRatePerHour` is a full pass over up to `maxSamples` samples, and every poll asks
    /// for it twice: once for the estimate, once for the rate the usage page shows. It only
    /// changes when `samples` does. The outer optional is "not computed yet"; the inner one is
    /// the fit's own "no confident trend".
    private var sessionRateCache: Double??
    /// Raw samples of the last *real* finished cycle (per `ChargeCycleHistory.isRealCycle`;
    /// noise blips don't replace it), kept so the usage chart can show ~two charges of
    /// context instead of blanking out at every recharge. Persisted in its own file so the
    /// main history file's format — and existing users' data — stays untouched.
    private(set) var previousCycleSamples: [BatterySample] = []
    private let previousStore: VersionedFileStore<[BatterySample]>

    /// Keep a bounded window so a single charge cycle dominates the fit, but generous enough
    /// that the usage graph can show the *whole* cycle rather than just a recent slice. With
    /// `sameRunSpacing` thinning a steady percent to about one sample a minute, this covers
    /// hundreds of hours of use. Unthinned, the 4s in-use poll filled it in about a day of use,
    /// and a Cobra HyperSpeed's charge lasts longer than that.
    private let maxSamples = 25_000

    /// While the percent stays the same, keep a sample about this often and move the newest
    /// one up to each poll instead of adding one. Well under `maxIdleGap`, so the rate fit
    /// still reads the time between kept samples as use, and evenly spaced, so the fit
    /// weighs the time as it did one sample per poll. Each run keeps its first sample, the
    /// moment the percent changed.
    static let sameRunSpacing: TimeInterval = 60
    /// Per-device key (e.g. the PID hex) so each mouse keeps its own history + learned rate.
    private let deviceKey: String

    /// Fired with the about-to-be-cleared samples once per reset that actually had samples
    /// (a charge event or an uptick). Callers must filter noise themselves;
    /// `ChargeCycleHistory.recordFinishedCycle` does this via its span/drop thresholds.
    var onCycleFinished: (([BatterySample]) -> Void)?

    /// Fired with (previous percent, new percent, elapsed seconds) for every consecutive
    /// in-cycle sample pair — the raw signal `DischargeCurveModel` learns dwell times from.
    var onInterval: ((_ fromPercent: Int, _ toPercent: Int, _ duration: TimeInterval) -> Void)?

    /// Fired instead of `onInterval` when the gap between two in-cycle samples exceeds
    /// `maxIdleGap`: continuous observation broke, so the curve model must not treat what
    /// it sees next as a continuation of the dwell it was accumulating.
    var onObservationGap: (() -> Void)?

    struct Estimate {
        let hoursRemaining: Double
        let basis: BatteryEstimateBasis
    }

    /// Above this, a gap between two samples isn't real usage time — the mouse went to sleep,
    /// got disconnected, or the app was closed, none of which the device "remembers" as
    /// discharging once reconnected. Generous margin above both poll cadences (4-15s) so it
    /// never clips a real interval, but well short of any genuine offline gap. Used three
    /// ways: intervals longer than this are excluded from `DischargeCurveModel`'s dwell
    /// learning (a multi-hour disconnect would otherwise be credited as multi-hour dwell time
    /// at whatever percent it spans), the session rate fit splices them out so idle time
    /// doesn't distort the slope, and an uptick spanning such a gap must clear
    /// `maxGapRecovery` (not the in-cycle +1) before it's read as a recharge.
    private let maxIdleGap: TimeInterval = 5 * 60

    /// A rested cell reads higher than it did under load: after hours offline (Mac asleep,
    /// mouse switched off) the fuel gauge legitimately comes back several percent up —
    /// voltage recovery, no charger involved. Reading that as a recharge would wipe the
    /// cycle on every overnight sleep, so a post-gap uptick up to this many points continues
    /// the cycle; anything bigger is treated as a charge that happened while nobody was
    /// watching. Within continuous observation the tolerance stays at 1 — consecutive 4-15s
    /// polls can only jitter by gauge rounding.
    private let maxGapRecovery = 9

    /// The previous reading was a reset-worthy uptick that hasn't been recorded yet. A reset
    /// destroys the whole cycle window, so — like the poll state machine's charging
    /// confirm — it only happens once a second consecutive reading agrees. If the next
    /// reading is back at the old baseline, the uptick was a one-off garbage read (seen
    /// around the Mac's own sleep transition) and is forgotten; one skipped tick is free
    /// either way.
    private var pendingUptickReset = false

    /// The persisted learned rate lives in `defaults`; tests inject their own suite so they
    /// never read or pollute the real learned rates. `directory` likewise scopes the
    /// history file (see `VersionedFileStore`).
    private let defaults: UserDefaults

    /// The learned rate, kept in memory and written to `defaults` whenever the history file
    /// is. It is re-blended on every poll that has a session fit, and writing each one meant
    /// a preferences-file rewrite every 15 seconds. Riding on the history write rather than a
    /// timer of its own means the two are always saved, and lost, together.
    private var learnedRate: Double?
    private var learnedRateKey: String { "learnedDischargeRate-\(deviceKey)" }

    /// How often the history file is rewritten outside of `saveNow`. The whole file goes each
    /// time, and a multi-day cycle grows it to several hundred KB, so every 30 seconds added
    /// up to gigabytes a day for one new sample per poll. A crash loses at most this much of
    /// the tail, which reads back as an observation gap: the curve model and the rate fit
    /// already treat those as time not watched, not as discharge.
    static let historySaveInterval: TimeInterval = 5 * 60

    /// `saveInterval` is for tests, which can't wait out the real one.
    init(deviceKey: String, directory: URL? = nil, defaults: UserDefaults = .standard,
         saveInterval: TimeInterval = historySaveInterval) {
        self.deviceKey = deviceKey
        self.defaults = defaults
        store = VersionedFileStore(filename: "battery-history-\(deviceKey).json", version: 1,
                                   saveInterval: saveInterval, directory: directory)
        previousStore = VersionedFileStore(filename: "battery-history-prev-\(deviceKey).json",
                                           version: 1, directory: directory)
        samples = store.load(migratingLegacy: true) ?? []
        previousCycleSamples = previousStore.load() ?? []
        learnedRate = defaults.object(forKey: learnedRateKey) as? Double
    }

    /// `now` is injectable for tests (gap splicing and cycle logic are time-driven).
    func record(percent: Int, charging: Bool, at now: Date = Date()) {
        if charging {
            pendingUptickReset = false
            finishCycle()
            // While charging, keep the window empty rather than appending charge-session
            // samples for the next tick to clear again — the discharge cycle starts at the
            // first not-charging sample, and the file isn't rewritten once per tick all
            // charge session long.
            return
        }
        if let last = samples.last {
            let elapsed = now.timeIntervalSince(last.t)
            // A charge event invalidates the discharge trend — reset the window on an
            // uptick. Post-gap upticks get the recovery tolerance (see `maxGapRecovery`).
            let tolerance = elapsed <= maxIdleGap ? 1 : maxGapRecovery
            if percent > last.pct + tolerance {
                // Hold the reset until a second reading agrees (see `pendingUptickReset`).
                if !pendingUptickReset {
                    pendingUptickReset = true
                    return
                }
                pendingUptickReset = false
                finishCycle()
            } else {
                pendingUptickReset = false
                if elapsed <= maxIdleGap {
                    onInterval?(last.pct, percent, elapsed)
                } else {
                    onObservationGap?()
                }
            }
        }
        let n = samples.count
        if n >= 2, samples[n - 1].pct == percent, samples[n - 2].pct == percent,
           now.timeIntervalSince(samples[n - 2].t) < Self.sameRunSpacing {
            samples[n - 1] = BatterySample(t: now, pct: percent)
        } else {
            samples.append(BatterySample(t: now, pct: percent))
        }
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }
        // Throttled — see VersionedFileStore. The learned rate goes with it.
        if store.save(samples) { persistLearnedRate() }
    }

    /// Ends the current discharge cycle: hands the samples to `onCycleFinished` and clears
    /// the window. No-op when the window is already empty (repeated charging ticks).
    private func finishCycle() {
        guard !samples.isEmpty else { return }
        onCycleFinished?(samples)
        // Keep the finished curve for display (dimmed behind the new cycle on the usage
        // chart) — but only a real cycle: a noise blip (a brief unplug/re-dock) must not
        // replace a full multi-day curve. Same filter as the "Past charges" log, so the
        // dimmed curve and the newest bar always describe the same cycle.
        if ChargeCycleHistory.isRealCycle(samples) {
            previousCycleSamples = samples
            previousStore.saveNow(previousCycleSamples)
        }
        samples.removeAll()
        // A cycle boundary is worth persisting immediately: the file is small right after
        // clearing, and losing the boundary would glue two cycles together.
        store.saveNow(samples)
        persistLearnedRate()
    }

    /// Time the current discharge cycle started (the oldest sample since the last reset), or
    /// nil if there's no data yet.
    var cycleStartedAt: Date? { samples.first?.t }

    /// Battery percent at the start of the current discharge cycle — i.e. what it was charged
    /// to before we started consuming it again. Not necessarily 100%: any uptick (or a
    /// charging report) ends the previous cycle, full or not.
    var cycleStartedPercent: Int? { samples.first?.pct }

    /// The discharge rate currently in effect (session fit if confident, else the persisted
    /// learned rate), exposed for display alongside the formatted estimate.
    var currentRatePerHour: Double? { sessionRatePerHour() ?? learnedRatePerHour }

    /// Persisted discharge rate (%/hour), learned across sessions AND charge cycles so the
    /// estimate is available immediately on launch / after a recharge instead of re-deriving
    /// from scratch each time.
    private var learnedRatePerHour: Double? {
        get { learnedRate }
        set { learnedRate = newValue }
    }

    private func persistLearnedRate() {
        guard let learnedRate else { return }
        defaults.set(learnedRate, forKey: learnedRateKey)
    }

    /// Estimate with provenance for presentation and persistence. Basilisk callers opt into
    /// provisional curve means and a clearly labeled scalar fallback; other devices retain the
    /// generic rate and curve behavior.
    ///
    /// The learned rate is kept up to date for every mouse, the Basilisk included: it's what a
    /// fresh battery cycle falls back on before its own samples show a trend, and on AA cells
    /// that can take days. The Basilisk's estimate says "rough" whenever it leans on it.
    func estimate(currentPercent: Int, curveModel: DischargeCurveModel? = nil,
                  useProvisionalCurve: Bool = false) -> Estimate? {
        var rate: Double?
        if let session = sessionRatePerHour() {
            // Blend the observed rate into the long-term learned rate (EMA), then use it.
            let blended = learnedRatePerHour.map { 0.8 * $0 + 0.2 * session } ?? session
            learnedRatePerHour = min(max(blended, 0.05), 60)
            rate = session
        } else if let learned = learnedRatePerHour, learned > 0 {
            rate = learned
        }
        if let curveModel {
            let curveEstimate = curveModel.estimate(
                currentPercent: currentPercent,
                fallbackRatePerHour: rate,
                allowProvisionalMeans: useProvisionalCurve
            )
            if let curveEstimate {
                let basis: BatteryEstimateBasis = useProvisionalCurve
                    ? (curveEstimate.isFullyTrusted ? .learnedCurve : .provisional)
                    : .genericRate
                return Estimate(hoursRemaining: curveEstimate.hoursRemaining, basis: basis)
            }
        }
        guard let rate else { return nil }
        return Estimate(hoursRemaining: Double(currentPercent) / rate,
                        basis: useProvisionalCurve ? .provisional : .genericRate)
    }

    func estimateHoursRemaining(currentPercent: Int, curveModel: DischargeCurveModel? = nil,
                                useProvisionalCurve: Bool = false) -> Double? {
        estimate(currentPercent: currentPercent, curveModel: curveModel,
                 useProvisionalCurve: useProvisionalCurve)?.hoursRemaining
    }

    /// Linear least-squares fit of the current samples → discharge rate in %/hour (positive),
    /// or nil until there's a confident downward trend.
    ///
    /// The fit sees *active* usage only: an idle/offline gap (mouse asleep or switched off,
    /// app closed, Mac asleep) contributes neither time nor drop. The gap's time is skipped
    /// on the x-axis, and the y-values after it are shifted up by whatever percent was lost
    /// during it (self-drain, fuel-gauge settle), splicing the active segments together.
    /// Keeping either side of a gap would corrupt the slope in opposite directions: counting
    /// the time turns a weekend away into "~19d left" on Monday; counting the drop lands the
    /// weekend's self-drain on a zero-length x-step and steepens the fit. Either error would
    /// also pollute the persisted learned rate through the EMA blend. The estimate therefore
    /// means "time remaining at active use", consistent with the dwell-based curve model,
    /// which excludes those same gaps.
    private func sessionRatePerHour() -> Double? {
        if let cached = sessionRateCache { return cached }
        let rate = fitSessionRatePerHour()
        sessionRateCache = .some(rate)
        return rate
    }

    private func fitSessionRatePerHour() -> Double? {
        guard samples.count >= 4 else { return nil }

        var xs = [Double](repeating: 0, count: samples.count) // active seconds since first sample
        var ys = [Double](repeating: 0, count: samples.count) // percent, gap drops spliced out
        ys[0] = Double(samples[0].pct)
        var splice = 0.0
        for i in 1..<samples.count {
            let dt = samples[i].t.timeIntervalSince(samples[i - 1].t)
            if dt <= maxIdleGap {
                xs[i] = xs[i - 1] + dt
            } else {
                xs[i] = xs[i - 1]
                splice += Double(samples[i - 1].pct - samples[i].pct)
            }
            ys[i] = Double(samples[i].pct) + splice
        }
        guard xs.last! >= 900 else { return nil } // need at least 15 min of active data

        // Require a real, measured discharge before trusting the slope (coarse ~1%/hour drain).
        let drop = ys.first! - ys.last!
        guard drop >= 2 else { return nil }
        let n = Double(xs.count)
        let sumX = xs.reduce(0, +), sumY = ys.reduce(0, +)
        let sumXY = zip(xs, ys).map(*).reduce(0, +)
        let sumXX = xs.map { $0 * $0 }.reduce(0, +)
        let denom = n * sumXX - sumX * sumX
        guard denom != 0 else { return nil }

        let slope = (n * sumXY - sumX * sumY) / denom // % per second
        guard slope < 0 else { return nil }           // not discharging (flat/charging)
        let ratePerHour = -slope * 3600.0
        guard ratePerHour.isFinite, ratePerHour > 0, ratePerHour < 60 else { return nil }
        return ratePerHour
    }

    /// Human-readable "~Xh Ym" / "~Xd Yh" string, or nil.
    func estimateString(currentPercent: Int, curveModel: DischargeCurveModel? = nil) -> String? {
        guard let hours = estimateHoursRemaining(currentPercent: currentPercent, curveModel: curveModel) else { return nil }
        return Self.formatEstimate(hours: hours)
    }

    static func formatEstimate(hours: Double) -> String {
        "~\(formatDuration(hours: hours)) left (est.)"
    }

    /// "Xd Yh" past a day, "Xh Ym" past an hour, else "Xm" — used for every duration-based stat
    /// (estimate, time-since-charge, average cycle length) so long spans don't render as e.g. "39h 0m".
    static func formatDuration(hours: Double) -> String {
        let totalMinutes = max(0, Int(hours * 60))
        let d = totalMinutes / 1440, h = (totalMinutes % 1440) / 60, m = totalMinutes % 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    /// Unconditional write, bypassing both save throttles — for app termination and device
    /// swaps, where the in-memory tail (up to `historySaveInterval` of samples, and the
    /// learned rate) would otherwise be lost.
    func saveNow() {
        store.saveNow(samples)
        persistLearnedRate()
    }

    /// Downsampled copy for display. Swift Charts degrades badly past a few thousand marks,
    /// and the ~120pt-tall usage chart can't show more detail than a few hundred points
    /// anyway — but a full 4-day cycle at the 15s poll interval is up to 25,000 samples.
    /// Keeps each stride's min and max so short-lived dips survive, plus the exact first and
    /// last samples so the cycle's span stays intact.
    static func decimatedForDisplay(_ samples: [BatterySample], maxPoints: Int = 600) -> [BatterySample] {
        guard maxPoints >= 4, samples.count > maxPoints else { return samples }
        let strideSize = Int((Double(samples.count) / Double(maxPoints / 2)).rounded(.up))
        var out: [BatterySample] = []
        out.reserveCapacity(maxPoints + 2)
        out.append(samples[0])
        let lastIndex = samples.count - 1
        var i = 1
        while i < lastIndex {
            let end = min(i + strideSize, lastIndex)
            var lo = i, hi = i
            for j in i..<end {
                if samples[j].pct < samples[lo].pct { lo = j }
                if samples[j].pct > samples[hi].pct { hi = j }
            }
            if lo == hi {
                out.append(samples[lo])
            } else {
                out.append(samples[min(lo, hi)])
                out.append(samples[max(lo, hi)])
            }
            i = end
        }
        out.append(samples[lastIndex])
        return out
    }
}
