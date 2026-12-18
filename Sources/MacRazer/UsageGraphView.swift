// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI
import Charts

/// Battery usage sub-page: the current discharge curve, derived stats, and a cross-charge
/// trend chart. Reads only the `@Published` snapshots `MouseController` republishes on the
/// main queue (`batterySamples`, `pastCycles`, etc.) — never the underlying history objects,
/// which are owned and mutated on the `io` queue.
struct UsageGraphView: View {
    @ObservedObject var controller: MouseController
    var onBack: () -> Void

    /// Sample/cycle currently under the pointer, used to draw the hover tooltip on each chart.
    @State private var hoveredSample: BatterySample?
    @State private var hoveredCycle: ChargeCycleSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                BackButton(action: onBack)
                Text("Battery Usage").font(.system(size: 16, weight: .semibold))
                Spacer()
            }
            currentCycleChart
            statsCard
            trendChart
        }
        .padding(16)
        .frame(maxWidth: .infinity)
    }

    // MARK: Current-cycle chart

    /// What the chart actually draws: the previous charge's curve (dimmed context) followed
    /// by the current one. Hover snapping and the "enough data" check run over this same
    /// set, so everything visible is hoverable.
    private var displaySamples: [BatterySample] {
        controller.previousCycleSamples + controller.batterySamples
    }

    private var currentCycleChart: some View {
        card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionLabel("This charge", "bolt.fill")
                    Spacer()
                    // Fixed slot next to the label, not anchored to the hovered point — an
                    // annotation positioned at the mark can overflow the chart's fixed-height
                    // frame and grow the enclosing card, which reads as the whole view jumping.
                    if let hovered = hoveredSample {
                        hoverLabel("\(hovered.pct)% · \(Self.hoverDateFormatter.string(from: hovered.t))")
                    } else if controller.charging {
                        // The chart keeps showing the previous charge while docked — say
                        // why it isn't moving.
                        Text("Charging. Tracking paused")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .frame(height: headerRowHeight)
                if displaySamples.count < 4 {
                    placeholder(controller.charging ? "Charging. Usage tracking paused" : "Gathering data…")
                } else {
                    Chart {
                        // The previous charge, one flat dimmed series behind the live one
                        // (~2 charges of context so a recharge doesn't blank the chart).
                        // Sharing the level bands' by:-value mechanism keeps it a separate
                        // series, so it can't draw a connecting line across the charge gap.
                        ForEach(controller.previousCycleSamples, id: \.t) { sample in
                            LineMark(x: .value("Time", sample.t), y: .value("Battery", sample.pct))
                                .foregroundStyle(by: .value("Level", Self.previousBand))
                                .interpolationMethod(.monotone)
                        }
                        ForEach(controller.batterySamples, id: \.t) { sample in
                            // Colored like the battery bar/gauge on the main page
                            // (low/mid/full). A plain per-point `.foregroundStyle(Color)`
                            // doesn't segment a LineMark in Swift Charts — every point ends
                            // up resolving to one style for the whole line.
                            // `foregroundStyle(by:)` + a matching `chartForegroundStyleScale`
                            // is what actually splits it into colored segments by value.
                            LineMark(x: .value("Time", sample.t), y: .value("Battery", sample.pct))
                                .foregroundStyle(by: .value("Level", Self.levelBand(sample.pct)))
                                .interpolationMethod(.monotone)
                        }
                        if let hovered = hoveredSample {
                            RuleMark(x: .value("Time", hovered.t))
                                .foregroundStyle(.secondary.opacity(0.25))
                            PointMark(x: .value("Time", hovered.t), y: .value("Battery", hovered.pct))
                                .foregroundStyle(isPreviousCycle(hovered) ? Self.previousColor : batteryLevelColor(forPercent: hovered.pct))
                                .symbolSize(50)
                        }
                    }
                    .chartForegroundStyleScale([
                        Self.lowBand: Color.batteryLow, Self.midBand: Color.batteryMid, Self.fullBand: Color.batteryFull,
                        Self.previousBand: Self.previousColor,
                    ])
                    .chartLegend(.hidden)
                    .chartYScale(domain: 0...100)
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                    .chartYAxis { AxisMarks(values: [0, 50, 100]) }
                    .frame(height: 120)
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            hoverCatcher(proxy: proxy, geo: geo) { date in
                                hoveredSample = displaySamples.min {
                                    abs($0.t.timeIntervalSince(date)) < abs($1.t.timeIntervalSince(date))
                                }
                            } onEnd: {
                                hoveredSample = nil
                            }
                        }
                    }
                    // The published samples are re-decimated on every poll, which can shift
                    // which timestamps survive — re-snap an active hover to the new array so
                    // the marker (matched by exact timestamp above) doesn't vanish and leave
                    // a stale hover pill in the header.
                    .onChangeCompat(of: controller.batterySamples) { _, _ in
                        guard let hovered = hoveredSample else { return }
                        hoveredSample = displaySamples.min {
                            abs($0.t.timeIntervalSince(hovered.t)) < abs($1.t.timeIntervalSince(hovered.t))
                        }
                    }
                }
            }
        }
    }

    /// Both cycles come from the same monotonically-timestamped history, so anything at or
    /// before the previous cycle's last sample belongs to the previous cycle.
    private func isPreviousCycle(_ sample: BatterySample) -> Bool {
        guard let lastPrevious = controller.previousCycleSamples.last else { return false }
        return sample.t <= lastPrevious.t
    }

    // MARK: Level-band coloring (matches the battery bar's low/mid/full thresholds)

    private static let lowBand = "Low", midBand = "Mid", fullBand = "Full"
    /// The previous cycle's whole curve maps to this one band → one uniform dimmed line.
    private static let previousBand = "Previous"
    private static let previousColor = Color.gray.opacity(0.55)
    private static func levelBand(_ pct: Int) -> String {
        switch pct {
        case ..<Battery.lowThresholdPercent: return lowBand
        case ..<Battery.midThresholdPercent: return midBand
        default: return fullBand
        }
    }

    // MARK: Stats

    private var statsCard: some View {
        card {
            VStack(alignment: .leading, spacing: 8) {
                statRow("Discharge rate", dischargeRateText)
                // Periodic so an offline reading's age keeps up, like the popover's subtitle.
                // idle: only while the usage page is drawn; hourly with the mouse connected.
                TimelineView(.periodic(from: .now, by: controller.connected ? 3600 : 30)) { _ in
                    statRow("Estimated time remaining", remainingText)
                }
                statRow("Time since last charge", sinceChargeText)
                statRow("Average battery life per charge", averageLifeText)
            }
        }
    }

    private var dischargeRateText: String {
        let productID = controller.deviceID ?? controller.lastBatterySnapshot?.productID
        if productID.map(RazerDevices.usesModelSpecificDischargeCurve(pid:)) == true {
            switch controller.lastBatterySnapshot?.estimateBasis {
            case .learnedCurve:
                return "Model curve"
            case .provisional:
                if let rate = controller.dischargeRatePerHour {
                    return String(format: "~%.1f%%/hr (rough)", rate)
                }
                return "Provisional curve"
            default:
                if let rate = controller.dischargeRatePerHour {
                    return String(format: "~%.1f%%/hr (rough)", rate)
                }
                return "Learning"
            }
        }
        guard let rate = controller.dischargeRatePerHour else { return "—" }
        return String(format: "%.1f%%/hr", rate)
    }

    private var remainingText: String {
        if !controller.connected, let snapshot = controller.lastBatterySnapshot {
            if snapshot.wasCharging { return "Last seen charging" }
            guard let estimate = snapshot.shortEstimateText else { return "Last reading only" }
            let age = LastBatterySnapshot.relativeAgeFormatter.localizedString(for: snapshot.observedAt, relativeTo: Date())
            return "Last: \(estimate) · \(age)"
        }
        // Same snapshot the battery card reads, so the two displays can't disagree, and the
        // learned discharge-curve estimate applies here too.
        if controller.charging { return "Charging" }
        return controller.lastBatterySnapshot?.shortEstimateText ?? "—"
    }

    private var sinceChargeText: String {
        // While charging, the discharge window is empty (`BatteryHistory.record` doesn't log
        // charge-session samples), so `cycleStartedAt` is nil and would render "—"; name the
        // state instead.
        if controller.charging { return "Charging" }
        guard let start = controller.cycleStartedAt else { return "—" }
        let duration = BatteryHistory.formatDuration(hours: Date().timeIntervalSince(start) / 3600)
        // The cycle starts wherever the last charge (full or partial) left off, not necessarily
        // 100% — show that starting level so the duration isn't read as "since it was full".
        guard let startPct = controller.cycleStartedPercent else { return duration }
        return "\(duration) (from \(startPct)%)"
    }

    private var averageLifeText: String {
        guard let avg = controller.averageCycleHours, !controller.pastCycles.isEmpty else {
            return "Not enough charge cycles tracked yet"
        }
        return "\(BatteryHistory.formatDuration(hours: avg)) average (\(controller.pastCycles.count) cycles)"
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 11, weight: .semibold)).monospacedDigit()
        }
    }

    // MARK: Cross-charge trend chart

    private var trendChart: some View {
        card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionLabel("Past charges", "clock.arrow.circlepath")
                    Spacer()
                    if let hovered = hoveredCycle {
                        hoverLabel("\(BatteryHistory.formatDuration(hours: hovered.duration / 3600)) · \(Self.hoverDateFormatter.string(from: hovered.end))")
                    }
                }
                .frame(height: headerRowHeight)
                if controller.pastCycles.isEmpty {
                    placeholder("No completed charge cycles tracked yet")
                } else {
                    // Bucketing by day would stack two same-day charges into one bar; use the
                    // exact end timestamp so each cycle gets its own bar.
                    Chart(controller.pastCycles, id: \.start) { cycle in
                        let isHovered = hoveredCycle?.start == cycle.start
                        BarMark(x: .value("Charge", cycle.end), y: .value("Hours", cycle.duration / 3600))
                            .foregroundStyle(Color.razerGreen.opacity(isHovered ? 1.0 : 0.75))
                    }
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                    .frame(height: 100)
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            hoverCatcher(proxy: proxy, geo: geo) { date in
                                hoveredCycle = controller.pastCycles.min {
                                    abs($0.end.timeIntervalSince(date)) < abs($1.end.timeIntervalSince(date))
                                }
                            } onEnd: {
                                hoveredCycle = nil
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Shared bits

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .center)
    }

    /// Fixed height for each chart's title row, so the hover label appearing/disappearing next
    /// to the section title never changes the row's height and shifts the chart below it.
    private let headerRowHeight: CGFloat = 16

    /// Small pill used by both charts' hover annotations.
    private func hoverLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
    }

    /// Transparent hit-test layer over a chart's plot area: tracks the pointer, converts its
    /// position to the chart's x-axis value, and reports it via `onMove` (nil x is ignored,
    /// since `value(atX:)` returns nil outside the plot area's bounds). `onEnd` fires when the
    /// pointer leaves so the caller can clear its hover state.
    private func hoverCatcher(proxy: ChartProxy, geo: GeometryProxy, onMove: @escaping (Date) -> Void, onEnd: @escaping () -> Void) -> some View {
        Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    let origin: CGPoint
                    if #available(macOS 14, *) {
                        guard let plotFrame = proxy.plotFrame else { return }
                        origin = geo[plotFrame].origin
                    } else {
                        // macOS 13 has only the older, non-optional plotAreaFrame.
                        origin = geo[proxy.plotAreaFrame].origin
                    }
                    guard let date: Date = proxy.value(atX: location.x - origin.x) else { return }
                    onMove(date)
                case .ended:
                    onEnd()
                }
            }
    }

    /// Shared by both charts' hover tooltips. A localized template, not a fixed format — a
    /// hardcoded "h:mm a" would show 12-hour AM/PM times in 24-hour locales. Includes the
    /// day *and* the time: a discharge cycle can span ~4 days (bare time is ambiguous), and
    /// two cycles can end on the same day (bare day is ambiguous).
    private static let hoverDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMd jm")
        return f
    }()
}
