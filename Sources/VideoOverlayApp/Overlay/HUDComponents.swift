import SwiftUI
import CoreLocation
import VideoOverlayCore

// Phase 4 — übernommen aus Claude Design ("SwiftUI-Hiking-App-Design",
// Datei `swiftui/HUDComponents.swift`). Angepasst an das bestehende
// `VideoOverlayCore`-Datenmodell:
//   - Bindet an `VideoOverlayCore.TelemetrySample` (statt des verworfenen
//     Design-eigenen Modells).
//   - Profil-/Karten-Komponenten bekommen den **bereits interpolierten**
//     `sample` der App (respektiert Sync-Offset + Lücken-Handling) statt selbst
//     per Fortschritt über das Array zu interpolieren. `progress` (0…1, aus der
//     Telemetrie-Zeit) dient nur noch dem Karten-Marker.

/// Gesamtdistanz eines Sample-Arrays (größter vorhandener Distanzwert).
extension Array where Element == TelemetrySample {
    var totalDistance: Double? { compactMap(\.distance).max() }
}

/// Welche Metriken der Track **überhaupt** führt. Felder, die im gesamten
/// Track nie einen Wert haben (z. B. Power bei reinem GPX), werden im HUD gar
/// nicht erst angezeigt — statt eines sinnlosen „—"-Platzhalters. Die Prüfung
/// ist track- (nicht sample-)bezogen: ein Feld, das Daten hat, aber während
/// einer GPS-Lücke kurz `nil` ist, behält seinen Platz (kein Flackern/Layout-
/// Sprung). Einmal pro Frame berechnet (`contains` short-circuited).
struct MetricAvailability {
    let speed: Bool
    let distance: Bool
    let altitude: Bool
    let grade: Bool
    let heartRate: Bool
    let power: Bool
    let cadence: Bool
    let coordinate: Bool

    init(track: [TelemetrySample]) {
        speed     = track.contains { $0.speed != nil }
        distance  = track.contains { $0.distance != nil }
        altitude  = track.contains { $0.altitude != nil }
        grade     = track.contains { $0.grade != nil }
        heartRate = track.contains { $0.heartRate != nil }
        power     = track.contains { $0.power != nil }
        cadence   = track.contains { $0.cadence != nil }
        coordinate = track.contains { $0.coordinate != nil }
    }

    var hasAnyPerformance: Bool { heartRate || power || cadence }
}

// MARK: - Metric cell (label + value + unit)

/// The atomic readout used across every preset: a small tracking label
/// above a large monospaced-digit value and its unit.
struct MetricCell: View {
    let label: String
    let value: String
    let unit: String
    let theme: HUDTheme
    let scale: CGFloat
    var valueSize: CGFloat = 30
    var icon: String? = nil
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 2 * scale) {
            HStack(spacing: 5 * scale) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: valueSize * 0.42 * scale, weight: .semibold))
                        .foregroundStyle(theme.accent)
                }
                Text(label)
                    .font(.system(size: 11.5 * scale, weight: theme.labelWeight))
                    .tracking(1.4 * scale)
                    .foregroundStyle(theme.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4 * scale) {
                Text(value)
                    .font(.system(size: valueSize * scale, weight: .semibold, design: theme.valueDesign))
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                Text(unit)
                    .font(.system(size: valueSize * 0.40 * scale, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
            }
        }
    }
}

// MARK: - Speed gauge

/// The most prominent element. Three looks share one value pipeline:
/// `.arc` (270° tacho + needle), `.minimal` (huge thin numerals + bar),
/// `.compact` (inline monospaced figure for dense layouts).
struct SpeedGauge: View {
    enum Style { case arc, minimal, compact }

    let speed: Double?          // m/s
    /// Tacho-Maximum, intern in km/h gehalten (anteilig, unabhängig vom System).
    let maxKMH: Double
    let theme: HUDTheme
    let scale: CGFloat
    var units: UnitSystem = .metric
    var style: Style = .arc
    var diameter: CGFloat = 220

    /// Der Füllanteil ist einheiten-unabhängig (Speed und Max skalieren beide
    /// linear) → in km/h gerechnet stimmt der Bogen auch für die mph-Skala.
    private var fraction: CGFloat {
        min(max(CGFloat((speed ?? 0) * 3.6 / max(maxKMH, 0.0001)), 0), 1)
    }
    private var valueText: String { TelemetryFormat.speedValue(speed, units: units) }
    private var unitLabel: String { units.speedUnitLabel }

    var body: some View {
        switch style {
        case .arc:     arcGauge
        case .minimal: minimalGauge
        case .compact: compactGauge
        }
    }

    private var arcGauge: some View {
        let size = diameter * scale
        let line = 12 * scale
        return ZStack {
            // track
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(theme.panelStroke, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(135))
            // progress
            Circle()
                .trim(from: 0, to: 0.75 * fraction)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [theme.accent.opacity(0.55), theme.accent]),
                        center: .center,
                        startAngle: .degrees(135), endAngle: .degrees(405)),
                    style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(135))
                .shadow(color: theme.accent.opacity(0.55), radius: 7 * scale)
            // ticks
            SpeedTicks(theme: theme, scale: scale)
                .padding(line * 0.6)
            // needle + hub
            NeedleShape()
                .stroke(theme.accent, style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round))
                .shadow(color: theme.accent.opacity(0.6), radius: 6 * scale)
                .rotationEffect(.degrees(135 + 270 * Double(fraction)))
            Circle()
                .fill(theme.textPrimary)
                .frame(width: 12 * scale, height: 12 * scale)
            // value
            VStack(spacing: 0) {
                Text(valueText)
                    .font(.system(size: 56 * scale, weight: .bold, design: theme.valueDesign))
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                Text(unitLabel)
                    .font(.system(size: 15 * scale, weight: .semibold))
                    .tracking(2 * scale)
                    .foregroundStyle(theme.textSecondary)
            }
            .offset(y: size * 0.16)
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.25), value: fraction)
    }

    private var minimalGauge: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            HStack(alignment: .firstTextBaseline, spacing: 8 * scale) {
                Text(valueText)
                    .font(.system(size: 96 * scale, weight: .thin))
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                Text(unitLabel)
                    .font(.system(size: 22 * scale, weight: .regular))
                    .foregroundStyle(theme.textSecondary)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(theme.panelStroke).frame(width: 280 * scale, height: 2 * scale)
                Capsule().fill(theme.accent).frame(width: 280 * scale * fraction, height: 2 * scale)
            }
            .animation(.easeOut(duration: 0.25), value: fraction)
        }
    }

    private var compactGauge: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6 * scale) {
            Text(valueText)
                .font(.system(size: 46 * scale, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.textPrimary)
            Text(unitLabel)
                .font(.system(size: 13 * scale, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.textSecondary)
        }
    }
}

/// A needle anchored at the gauge center, pointing toward 3-o'clock at 0°
/// (rotated into place by the gauge).
private struct NeedleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: CGPoint(x: c.x - rect.width * 0.06, y: c.y))
        p.addLine(to: CGPoint(x: c.x + rect.width * 0.34, y: c.y))
        return p
    }
}

/// Tick marks around the 270° arc (major every third).
private struct SpeedTicks: View {
    let theme: HUDTheme
    let scale: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2
            let count = 9
            for i in 0...count {
                let f = Double(i) / Double(count)
                let ang = Angle.degrees(135 + 270 * f).radians
                let major = i % 3 == 0
                let len = (major ? 12.0 : 7.0) * scale
                let outer = CGPoint(x: c.x + cos(ang) * r,         y: c.y + sin(ang) * r)
                let inner = CGPoint(x: c.x + cos(ang) * (r - len), y: c.y + sin(ang) * (r - len))
                var path = Path(); path.move(to: outer); path.addLine(to: inner)
                ctx.stroke(path,
                           with: .color(theme.textSecondary.opacity(major ? 0.9 : 0.45)),
                           lineWidth: (major ? 2.5 : 1.5) * scale)
            }
        }
    }
}

// MARK: - Distance (current of total)

/// "DISTANZ — 12.4 von 20.0 km" with an optional thin progress bar.
struct DistancePanel: View {
    let sample: TelemetrySample
    let total: Double?          // meters, full-track distance
    let theme: HUDTheme
    let scale: CGFloat
    var units: UnitSystem = .metric
    var valueSize: CGFloat = 30
    var barWidth: CGFloat = 0   // 0 hides the progress bar

    private var fraction: CGFloat {
        guard let d = sample.distance, let t = total, t > 0 else { return 0 }
        return min(max(CGFloat(d / t), 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6 * scale) {
            HStack(spacing: 5 * scale) {
                Image(systemName: "ruler.fill")
                    .font(.system(size: valueSize * 0.42 * scale, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text("DISTANZ")
                    .font(.system(size: 11.5 * scale, weight: theme.labelWeight))
                    .tracking(1.4 * scale)
                    .foregroundStyle(theme.textSecondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5 * scale) {
                Text(TelemetryFormat.distanceValue(sample.distance, units: units))
                    .font(.system(size: valueSize * scale, weight: .semibold, design: theme.valueDesign))
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                Text("von")
                    .font(.system(size: valueSize * 0.36 * scale, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                Text(TelemetryFormat.distanceValue(total, units: units))
                    .font(.system(size: valueSize * 0.64 * scale, weight: .medium, design: theme.valueDesign))
                    .monospacedDigit()
                    .foregroundStyle(theme.textSecondary)
                Text(units.distanceUnitLabel)
                    .font(.system(size: valueSize * 0.36 * scale, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
            }
            if barWidth > 0 {
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.panelStroke)
                        .frame(width: barWidth * scale, height: 3 * scale)
                    Capsule().fill(theme.accent)
                        .frame(width: barWidth * scale * fraction, height: 3 * scale)
                }
                .animation(.easeOut(duration: 0.25), value: fraction)
            }
        }
    }
}

// MARK: - Altitude profile (+ grade)

/// The altitude readout IS the running elevation profile: current altitude
/// as a number, grade as a secondary figure, and the live position marked
/// as a dot on a continuous altitude-over-distance area chart.
struct AltitudeProfilePanel: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let availability: MetricAvailability
    let theme: HUDTheme
    let scale: CGFloat
    var units: UnitSystem = .metric
    var profileSize: CGSize = .init(width: 300, height: 76)

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * scale) {
            HStack(alignment: .firstTextBaseline, spacing: 6 * scale) {
                Image(systemName: "mountain.2.fill")
                    .font(.system(size: 13 * scale, weight: .bold))
                    .foregroundStyle(theme.accent)
                Text(TelemetryFormat.altitudeValue(sample.altitude, units: units))
                    .font(.system(size: 30 * scale, weight: .semibold, design: theme.valueDesign))
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                Text(units.altitudeUnitLabel)
                    .font(.system(size: 14 * scale, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
                if availability.grade {
                    Image(systemName: "triangle.fill")
                        .font(.system(size: 10 * scale, weight: .bold))
                        .foregroundStyle(theme.accent)
                        .padding(.leading, 8 * scale)
                    Text(TelemetryFormat.gradePct(sample.grade) + " %")
                        .font(.system(size: 16 * scale, weight: .medium, design: theme.valueDesign))
                        .monospacedDigit()
                        .foregroundStyle(theme.textSecondary)
                }
                Text("HÖHENPROFIL")
                    .font(.system(size: 11 * scale, weight: theme.labelWeight))
                    .tracking(1.4 * scale)
                    .foregroundStyle(theme.textSecondary)
                    .padding(.leading, 4 * scale)
            }
            ElevationProfile(track: track, sample: sample, progress: progress, theme: theme, scale: scale)
                .frame(width: profileSize.width * scale, height: profileSize.height * scale)
        }
    }
}

/// Area chart of the whole track's altitude plotted over **distance**, with a
/// running position marker (the current altitude point).
struct ElevationProfile: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let theme: HUDTheme
    let scale: CGFloat

    /// (distance, altitude) pairs — only samples that carry both.
    private var pairs: [(d: Double, a: Double)] {
        track.compactMap { s in
            guard let d = s.distance, let a = s.altitude else { return nil }
            return (d, a)
        }
    }

    /// Marker x as a fraction of the distance axis at the current position.
    private var markerFraction: CGFloat {
        guard let d = sample.distance, let lo = pairs.first?.d, let hi = pairs.last?.d, hi > lo else {
            return CGFloat(min(max(progress, 0), 1))
        }
        return CGFloat(min(max((d - lo) / (hi - lo), 0), 1))
    }

    var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            if pts.count > 1 {
                let mx = geo.size.width * markerFraction
                let my = markerY(pts: pts, x: mx)
                ZStack {
                    // area fill
                    Path { p in
                        p.move(to: CGPoint(x: pts.first!.x, y: geo.size.height))
                        for pt in pts { p.addLine(to: pt) }
                        p.addLine(to: CGPoint(x: pts.last!.x, y: geo.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [theme.accent.opacity(0.40), theme.accent.opacity(0.04)],
                                         startPoint: .top, endPoint: .bottom))
                    // line
                    Path { p in
                        p.move(to: pts.first!)
                        for pt in pts.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round))
                    .shadow(color: theme.accent.opacity(0.5), radius: 4 * scale)
                    // marker line + dot
                    Path { p in
                        p.move(to: CGPoint(x: mx, y: 0)); p.addLine(to: CGPoint(x: mx, y: geo.size.height))
                    }
                    .stroke(theme.textPrimary.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1 * scale, dash: [3 * scale, 3 * scale]))
                    Circle()
                        .fill(theme.accent)
                        .frame(width: 9 * scale, height: 9 * scale)
                        .overlay(Circle().stroke(.white, lineWidth: 1.5 * scale))
                        .position(x: mx, y: my)
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        let ps = pairs
        guard ps.count > 1 else { return [] }
        let alts = ps.map(\.a)
        let minA = alts.min()!, maxA = alts.max()!
        let range = max(maxA - minA, 1)
        let minD = ps.first!.d, maxD = ps.last!.d
        let dRange = max(maxD - minD, 1)
        let top = size.height * 0.12, bottom = size.height * 0.06
        let usable = size.height - top - bottom
        return ps.map { p in
            CGPoint(x: size.width * CGFloat((p.d - minD) / dRange),
                    y: top + usable * (1 - CGFloat((p.a - minA) / range)))
        }
    }

    private func markerY(pts: [CGPoint], x: CGFloat) -> CGFloat {
        guard let first = pts.first else { return 0 }
        if x <= first.x { return first.y }
        for i in 1..<pts.count where pts[i].x >= x {
            let a = pts[i - 1], b = pts[i]
            let t = (x - a.x) / max(b.x - a.x, 0.0001)
            return a.y + (b.y - a.y) * t
        }
        return pts.last!.y
    }
}

// MARK: - Performance (HR / power / cadence)

struct PerformancePanel: View {
    let sample: TelemetrySample
    let availability: MetricAvailability
    let theme: HUDTheme
    let scale: CGFloat
    var axis: Axis = .horizontal
    var valueSize: CGFloat = 26

    /// Nur die vom Track geführten Felder; ein nie vorhandenes Feld (z. B.
    /// Power bei GPX) entfällt komplett statt „—".
    private var items: [PerfItem] {
        var result: [PerfItem] = []
        if availability.heartRate {
            result.append(PerfItem(icon: "heart.fill", value: TelemetryFormat.whole(sample.heartRate), unit: "bpm",
                                   theme: theme, scale: scale, valueSize: valueSize))
        }
        if availability.power {
            result.append(PerfItem(icon: "bolt.fill", value: TelemetryFormat.whole(sample.power), unit: "W",
                                   theme: theme, scale: scale, valueSize: valueSize))
        }
        if availability.cadence {
            result.append(PerfItem(icon: "arrow.triangle.2.circlepath", value: TelemetryFormat.whole(sample.cadence), unit: "rpm",
                                   theme: theme, scale: scale, valueSize: valueSize))
        }
        return result
    }

    var body: some View {
        Group {
            if axis == .horizontal {
                HStack(spacing: 22 * scale) { ForEach(items.indices, id: \.self) { items[$0] } }
            } else {
                VStack(alignment: .leading, spacing: 12 * scale) { ForEach(items.indices, id: \.self) { items[$0] } }
            }
        }
    }
}

private struct PerfItem: View {
    let icon: String
    let value: String
    let unit: String
    let theme: HUDTheme
    let scale: CGFloat
    var valueSize: CGFloat = 26

    var body: some View {
        HStack(spacing: 8 * scale) {
            Image(systemName: icon)
                .font(.system(size: valueSize * 0.62 * scale, weight: .semibold))
                .foregroundStyle(theme.accent)
                .frame(width: valueSize * 0.85 * scale)
            HStack(alignment: .firstTextBaseline, spacing: 3 * scale) {
                Text(value)
                    .font(.system(size: valueSize * scale, weight: .semibold, design: theme.valueDesign))
                    .monospacedDigit()
                    .foregroundStyle(theme.textPrimary)
                Text(unit)
                    .font(.system(size: valueSize * 0.42 * scale, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
            }
        }
    }
}

// MARK: - Mini map

/// Stylized track polyline projected from the coordinate array, with the
/// traveled portion highlighted and a glowing position dot. (No map tiles —
/// purely the GPS shape, which is all the design needs.)
struct MiniMap: View {
    let track: [TelemetrySample]
    let progress: Double
    let theme: HUDTheme
    let scale: CGFloat

    private var coords: [CLLocationCoordinate2D] { track.compactMap(\.coordinate) }

    var body: some View {
        GeometryReader { geo in
            let pts = projected(in: geo.size)
            if pts.count > 1 {
                let idx = Int(round(min(max(progress, 0), 1) * Double(pts.count - 1)))
                ZStack {
                    polyline(pts)
                        .stroke(theme.textPrimary.opacity(0.22),
                                style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round, lineJoin: .round))
                    polyline(Array(pts.prefix(idx + 1)))
                        .stroke(theme.accent,
                                style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round, lineJoin: .round))
                        .shadow(color: theme.accent.opacity(0.7), radius: 5 * scale)
                    Circle()
                        .fill(theme.accent)
                        .frame(width: 11 * scale, height: 11 * scale)
                        .overlay(Circle().stroke(.white, lineWidth: 2 * scale))
                        .shadow(color: theme.accent.opacity(0.8), radius: 6 * scale)
                        .position(pts[idx])
                }
            }
        }
    }

    private func polyline(_ pts: [CGPoint]) -> Path {
        Path { p in
            guard let first = pts.first else { return }
            p.move(to: first)
            for pt in pts.dropFirst() { p.addLine(to: pt) }
        }
    }

    private func projected(in size: CGSize) -> [CGPoint] {
        guard coords.count > 1 else { return [] }
        let lats = coords.map(\.latitude), lons = coords.map(\.longitude)
        let minLat = lats.min()!, maxLat = lats.max()!
        let minLon = lons.min()!, maxLon = lons.max()!
        let latR = max(maxLat - minLat, 1e-6), lonR = max(maxLon - minLon, 1e-6)
        let pad: CGFloat = 12 * scale
        let w = size.width - pad * 2, h = size.height - pad * 2
        return coords.map { c in
            CGPoint(x: pad + w * CGFloat((c.longitude - minLon) / lonR),
                    y: pad + h * (1 - CGFloat((c.latitude - minLat) / latR)))
        }
    }
}
