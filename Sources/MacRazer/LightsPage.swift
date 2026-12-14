// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import SwiftUI

/// The button at the end of the main brightness slider that opens the Lights page. Green while
/// the lights are at different levels. As tall as the slider row, so the card keeps its height.
struct SeparateLightsButton: View {
    let differ: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        Button(action: action) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(differ ? Color.razerGreenText : Color.primary)
                .frame(width: 28, height: 18)
                .background(differ ? Color.razerGreen.opacity(0.18) : Color.primary.opacity(0.08), in: shape)
                .hoverHighlight(shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help("Set each light")
        .accessibilityLabel("Set each light")
        .accessibilityValue(differ ? "Lights are at different levels" : "")
    }
}

/// Sub-page of the popover: a brightness for each light on the mouse (`SeparateLight`), under a
/// drawing that shows which is which. Brightness only. A colour per light would go in each
/// light's row; over Bluetooth the colour command names no light, so it can't be had there.
struct LightsPage: View {
    let lights: [SeparateLight]
    /// What the lights show: the mouse's colour, a rainbow, or nothing with the effect off.
    let glow: AccessoryIcon.Glow
    let enabled: Bool
    /// Changes when a write failed, so a slider goes back to what the light still has.
    let failedWrite: Date?
    let onBack: () -> Void
    /// A light's LED group and its new percent.
    let onSet: (UInt8, Int) -> Void
    let onMatchAll: (Int) -> Void

    /// Slider positions by LED group, from a drag until the mouse takes the level.
    @State private var values: [UInt8: Double] = [:]

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                BackButton(action: onBack)
                Text("Lights").font(.system(size: 16, weight: .semibold))
                Spacer()
                if lights.differ { matchAllButton }
            }
            .padding(.bottom, 4)
            card {
                MouseLightsDrawing(levels: lights.map { ($0.place, value($0) / 100) }, glow: glow)
                    .frame(maxWidth: .infinity)
                    .frame(height: 236)
                    .accessibilityHidden(true)
            }
            card {
                VStack(spacing: 14) {
                    ForEach(lights) { row($0) }
                }
            }
            .disabled(!enabled)
        }
        .padding(16)
        // Only a light whose level changed: one light's write landing mustn't pull back the
        // slider of another being dragged.
        .onChangeCompat(of: lights) { old, new in
            for light in new where !old.contains(light) { values[light.led] = nil }
        }
        .onChangeCompat(of: failedWrite) { _, _ in values = [:] }
    }

    private func value(_ light: SeparateLight) -> Double { values[light.led] ?? Double(light.level) }

    private var matchAllButton: some View {
        Button { onMatchAll(lights.brightest) } label: {
            Text(verbatim: "Match all (\(lights.brightest)%)")
                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.primary.opacity(0.12), in: Capsule())
                .hoverHighlight(Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .help("Set every light to the brightest one's level")
    }

    private func row(_ light: SeparateLight) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: light.place.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 22, height: 22)
                    .background(Color.orange.opacity(0.22), in: RoundedRectangle(cornerRadius: 6))
                Text(light.place.title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(verbatim: "\(Int(value(light)))%")
                    .font(.system(size: 11.5)).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            BrightnessSlider(value: Binding(get: { value(light) }, set: { values[light.led] = $0 }),
                             label: "\(light.place.title) brightness") {
                onSet(light.led, $0)
            }
        }
    }
}

/// A mouse from above with each light at its level. A generic shape, not the model's own: it
/// is there to tell the lights apart. Still, so it costs nothing while shown.
struct MouseLightsDrawing: View {
    /// Each light's brightness, 0 to 1.
    let levels: [(place: LightPlace, level: Double)]
    let glow: AccessoryIcon.Glow

    private static let rainbow = AngularGradient(
        colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red], center: .center)
    private static let unlit = Color(white: 0.28)

    private var light: AnyShapeStyle {
        switch glow {
        case .color(let color): return AnyShapeStyle(color)
        case .rainbow: return AnyShapeStyle(Self.rainbow)
        case .unlit: return AnyShapeStyle(Self.unlit)
        }
    }

    /// Nil where this mouse has no light.
    private func level(_ place: LightPlace) -> Double? {
        guard let found = levels.first(where: { $0.place == place }) else { return nil }
        return glow == .unlit ? 0 : found.level
    }

    /// A part as it looks unlit, with its light over it and a soft halo around it.
    private func lit(_ shape: some Shape, _ level: Double) -> some View {
        ZStack {
            shape.fill(light).blur(radius: 6).opacity(level * 0.8)
            shape.fill(Self.unlit)
            shape.fill(light).opacity(level)
        }
    }

    var body: some View {
        ZStack {
            if let level = level(.underneath) {
                MouseOutline().fill(light).frame(width: 126, height: 206).blur(radius: 13).opacity(level)
                MouseOutline().stroke(light, lineWidth: 3).frame(width: 121, height: 201).opacity(level)
            }
            MouseOutline().fill(Color(white: 0.13))
                .overlay(MouseOutline().stroke(Color.white.opacity(0.16), lineWidth: 1))
                .frame(width: 116, height: 196)
            // The split between the two buttons, and the wheel in it.
            Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 74).offset(y: -60)
            Capsule().fill(Color(white: 0.05)).frame(width: 18, height: 42).offset(y: -56)
            lit(Capsule(), level(.scrollWheel) ?? 0).frame(width: 9, height: 30).offset(y: -56)
            if let level = level(.sidePanel) {
                lit(KeypadShape(), level).frame(width: 27, height: 49).offset(x: -39, y: 4)
            } else {
                VStack(spacing: 4) {
                    ForEach(0..<2, id: \.self) { _ in
                        Capsule().fill(Self.unlit).frame(width: 5, height: 26)
                    }
                }
                .offset(x: -50, y: -4)
            }
            if let level = level(.logo) {
                lit(LogoShape(), level).frame(width: 26, height: 26).offset(y: 54)
            }
        }
    }
}

private struct MouseOutline: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        var path = Path()
        path.move(to: point(0.5, 0))
        path.addCurve(to: point(0.97, 0.22), control1: point(0.82, 0), control2: point(0.96, 0.05))
        path.addCurve(to: point(0.94, 0.5), control1: point(0.98, 0.33), control2: point(0.94, 0.4))
        path.addCurve(to: point(0.5, 1), control1: point(0.94, 0.78), control2: point(0.87, 1))
        path.addCurve(to: point(0.06, 0.5), control1: point(0.13, 1), control2: point(0.06, 0.78))
        path.addCurve(to: point(0.03, 0.22), control1: point(0.06, 0.4), control2: point(0.02, 0.33))
        path.addCurve(to: point(0.5, 0), control1: point(0.04, 0.05), control2: point(0.18, 0))
        path.closeSubpath()
        return path
    }
}

/// A Naga's side keypad, three keys by four.
private struct KeypadShape: Shape {
    func path(in rect: CGRect) -> Path {
        let gap: CGFloat = 3
        let key = CGSize(width: (rect.width - 2 * gap) / 3, height: (rect.height - 3 * gap) / 4)
        var path = Path()
        for row in 0..<4 {
            for column in 0..<3 {
                let origin = CGPoint(x: rect.minX + CGFloat(column) * (key.width + gap),
                                     y: rect.minY + CGFloat(row) * (key.height + gap))
                path.addRoundedRect(in: CGRect(origin: origin, size: key), cornerSize: CGSize(width: 2, height: 2))
            }
        }
        return path
    }
}

/// A plain eight-pointed seal standing in for the logo, like the row's `seal.fill`.
private struct LogoShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        for step in 0..<16 {
            let radius = min(rect.width, rect.height) / 2 * (step.isMultiple(of: 2) ? 1 : 0.8)
            let angle = CGFloat(step) * .pi / 8 - .pi / 2
            let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
