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
    /// Trainings-Maxima der physiologischen Kanäle — Bezugsgröße der
    /// Sport-Dynamic-Zonen-Gauges (Akt-Wert anteilig am Workout-Maximum).
    var maxHeartRate: Double? { compactMap(\.heartRate).max() }
    var maxPower: Double? { compactMap(\.power).max() }
    var maxCadence: Double? { compactMap(\.cadence).max() }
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
    /// Führt der Track mindestens einen Temperatur-Messwert?
    let temperature: Bool
    /// Führt der Track mindestens einen Windgeschwindigkeits-Messwert?
    let wind: Bool

    init(track: [TelemetrySample]) {
        speed       = track.contains { $0.speed != nil }
        distance    = track.contains { $0.distance != nil }
        altitude    = track.contains { $0.altitude != nil }
        grade       = track.contains { $0.grade != nil }
        heartRate   = track.contains { $0.heartRate != nil }
        power       = track.contains { $0.power != nil }
        cadence     = track.contains { $0.cadence != nil }
        coordinate  = track.contains { $0.coordinate != nil }
        temperature = track.contains { $0.temperature != nil }
        wind        = track.contains { $0.windSpeed != nil }
    }

    var hasAnyPerformance: Bool { heartRate || power || cadence }
    /// Führt der Track mindestens eine Wetter-Größe (Temperatur oder Wind)?
    var hasAnyWeather: Bool { temperature || wind }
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
            // ticks + numeric scale labels (0 / max⅓ / max⅔ / max)
            SpeedTicks(theme: theme, scale: scale, maxKMH: maxKMH, units: units)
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
            // Wert sitzt klar unter der Zeiger-Nabe (Design: Block bei ~58 % der
            // Tacho-Höhe), sonst überlappt die große Zahl die Mitten-Nabe.
            .offset(y: size * 0.24)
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
/// (rotated into place by the gauge). Length matches the design: tip reaches
/// ~half the radius, short tail past the hub.
private struct NeedleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: CGPoint(x: c.x - rect.width * 0.03, y: c.y))
        p.addLine(to: CGPoint(x: c.x + rect.width * 0.25, y: c.y))
        return p
    }
}

/// Tick marks around the 270° arc (major every third), with a numeric scale
/// label inside each major tick (0 / ⅓ / ⅔ / max, in the display unit).
private struct SpeedTicks: View {
    let theme: HUDTheme
    let scale: CGFloat
    var maxKMH: Double = 60
    var units: UnitSystem = .metric

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2
            let count = 9
            // Skalen-Maximum im Anzeigesystem (km/h bzw. mph).
            let displayMax = units.speed(fromMPS: maxKMH / 3.6)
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
                if major {
                    let lr = r - len - 13 * scale
                    let lp = CGPoint(x: c.x + cos(ang) * lr, y: c.y + sin(ang) * lr)
                    let label = Text(String(format: "%.0f", displayMax * f))
                        .font(.system(size: 12.5 * scale, weight: .semibold))
                        .foregroundStyle(theme.textPrimary.opacity(0.82))
                    ctx.draw(label, at: lp, anchor: .center)
                }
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
    /// Vom Nutzer gewählte Einzelwerte. Default = alle (rückwärtskompatibel zu
    /// Aufrufern, die noch keine Auswahl durchreichen).
    var visibleMetrics: Set<PerformanceMetric> = Set(PerformanceMetric.allCases)
    let theme: HUDTheme
    let scale: CGFloat
    var axis: Axis = .horizontal
    var valueSize: CGFloat = 26

    /// Nur die vom Track geführten UND vom Nutzer gewählten Felder. Ein nie
    /// vorhandenes Feld (z. B. Power bei GPX) oder ein abgewähltes entfällt
    /// komplett — der HStack/VStack samt Hintergrund schrumpft passend mit.
    private var items: [PerfItem] {
        var result: [PerfItem] = []
        if availability.heartRate && visibleMetrics.contains(.heartRate) {
            result.append(PerfItem(icon: "heart.fill", value: TelemetryFormat.whole(sample.heartRate), unit: "bpm",
                                   theme: theme, scale: scale, valueSize: valueSize))
        }
        if availability.power && visibleMetrics.contains(.power) {
            result.append(PerfItem(icon: "bolt.fill", value: TelemetryFormat.whole(sample.power), unit: "W",
                                   theme: theme, scale: scale, valueSize: valueSize))
        }
        if availability.cadence && visibleMetrics.contains(.cadence) {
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

// MARK: - Sport-Dynamic Zonen-Gauges

// Phase 8.x — Design-Update „Sport Dynamic" (Claude Design, Datei
// `Telemetry HUD Preview.dc.html`). Der bisherige flache Icon+Wert-Streifen des
// Leistungsmoduls wird im Sport-Dynamic-Preset durch drei zonen-codierte
// Mini-Tachos (Herzfrequenz / Power / Trittfrequenz) ersetzt: ein 270°-Ring,
// dessen Farbe die aktuelle Belastungszone (Anteil am Workout-Maximum) zeigt,
// Wert mittig, darunter „max N".

/// Belastungszonen-Farbskala der Sport-Dynamic-Mini-Tachos: Der ganze Ring
/// nimmt die Farbe der Zone an, in die der aktuelle Anteil (0…1 des
/// Workout-Maximums) fällt. 1:1 aus der Design-Referenz.
private struct EffortZone { let upTo: Double; let color: Color }
private let effortZones: [EffortZone] = [
    .init(upTo: 0.50, color: Color(hex: 0x3B82F6)),  // Regeneration (blau)
    .init(upTo: 0.70, color: Color(hex: 0x22D39B)),  // Grundlage (grün)
    .init(upTo: 0.85, color: Color(hex: 0xFFD23F)),  // Tempo (gelb)
    .init(upTo: 0.95, color: Color(hex: 0xFF8A3D)),  // Schwelle (orange)
    .init(upTo: 1.01, color: Color(hex: 0xFF4D2E)),  // Maximal (rot)
]
private func effortZoneColor(_ fraction: Double) -> Color {
    (effortZones.first { fraction <= $0.upTo } ?? effortZones[effortZones.count - 1]).color
}

/// Ein einzelner zonen-codierter Mini-Tacho: 270°-Ring in der Zonenfarbe,
/// zentriert Icon + Wert + Einheit, darunter „max N". Geometrie proportional
/// zur Design-Referenz (viewBox 88, r 33, Strich 7, Punkt r 4.4).
struct ZoneGauge: View {
    let icon: String
    let value: Double?
    let max: Double?
    let unit: String
    let scale: CGFloat
    var diameter: CGFloat = 80

    private var fraction: Double {
        guard let value, let max, max > 0 else { return 0 }
        return min(Swift.max(value / max, 0), 1)
    }
    private var color: Color { effortZoneColor(fraction) }
    private var pointerAngle: Double { (135 + 270 * fraction) * .pi / 180 }
    /// Skaliert Innen-Typografie mit, falls die Größe vom 80er-Referenz abweicht.
    private var k: CGFloat { diameter / 80 }

    var body: some View {
        let g = diameter * scale
        let ring = g * (66.0 / 88.0)   // gestrichelter Pfadradius = ring/2
        let lw = g * (7.0 / 88.0)
        let dot = g * (8.8 / 88.0)
        VStack(spacing: 3 * scale) {
            ZStack {
                // schwacher Voll-Ring, in der aktuellen Zonenfarbe getönt
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(color.opacity(0.22), style: StrokeStyle(lineWidth: lw, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .frame(width: ring, height: ring)
                // gefüllter Fortschritts-Bogen
                Circle()
                    .trim(from: 0, to: 0.75 * fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .frame(width: ring, height: ring)
                    .shadow(color: color.opacity(0.67), radius: 4 * scale)
                // Zeiger-Punkt auf dem Ring am aktuellen Wert
                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(color, lineWidth: 2.2 * scale))
                    .frame(width: dot, height: dot)
                    .offset(x: cos(pointerAngle) * ring / 2, y: sin(pointerAngle) * ring / 2)
                // Mitte: Icon + Wert + Einheit
                VStack(spacing: 0) {
                    Image(systemName: icon)
                        .font(.system(size: 12 * k * scale, weight: .semibold))
                        .foregroundStyle(color)
                    Text(TelemetryFormat.whole(value))
                        .font(.system(size: 23 * k * scale, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text(unit)
                        .font(.system(size: 8.5 * k * scale, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: g, height: g)
            Text("max \(TelemetryFormat.whole(max))")
                .font(.system(size: 9 * scale, weight: .regular))
                .foregroundStyle(.white.opacity(0.45))
        }
        .animation(.easeOut(duration: 0.25), value: fraction)
    }
}

/// Das Leistungs-Cluster des Sport-Dynamic-Presets: Herzfrequenz / Power /
/// Trittfrequenz als zonen-codierte Mini-Tachos (Wert ↔ Workout-Maximum),
/// **vertikal gestapelt** (gleichbreite Gauges → die Kanten fluchten; passt als
/// schmale Spalte sauber in die untere rechte Ecke). Es erscheinen nur Werte,
/// die der Track führt UND der Nutzer aktiv gelassen hat — sind alle weg,
/// entfällt (über `hasVisibleContent`) das ganze Panel.
struct PerformanceZoneGauges: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let availability: MetricAvailability
    var visibleMetrics: Set<PerformanceMetric> = Set(PerformanceMetric.allCases)
    let scale: CGFloat
    var diameter: CGFloat = 80

    var body: some View {
        VStack(spacing: 12 * scale) {
            if availability.heartRate && visibleMetrics.contains(.heartRate) {
                ZoneGauge(icon: "heart.fill", value: sample.heartRate, max: track.maxHeartRate,
                          unit: "bpm", scale: scale, diameter: diameter)
            }
            if availability.power && visibleMetrics.contains(.power) {
                ZoneGauge(icon: "bolt.fill", value: sample.power, max: track.maxPower,
                          unit: "W", scale: scale, diameter: diameter)
            }
            if availability.cadence && visibleMetrics.contains(.cadence) {
                ZoneGauge(icon: "arrow.triangle.2.circlepath", value: sample.cadence, max: track.maxCadence,
                          unit: "rpm", scale: scale, diameter: diameter)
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

// MARK: - Action-cam classic components
//
// Phase 8.4 — übernommen aus Claude Design (Projekt „Telemetry HUD Preview",
// Datei `swiftui/HUDComponents.swift`, Preset „Action Cam Classic"). Angepasst
// an die Modul-Architektur der App: an `VideoOverlayCore.TelemetrySample`
// gebunden, `units`/`TelemetryFormat` statt fester „km/h"/„km", und die Peilung
// der Kompass-Rose wird aus dem GPS-Track am aktuellen Fortschritt abgeleitet
// (das Design-Modell hatte kein Heading-Feld). Look: fettes kursives Glow-Text,
// keine Panels — für helles Tageslicht-Footage.

/// Big italic glow readout (label + value + unit) — the classic naked text style.
struct ClassicReadout: View {
    let label: String
    let value: String
    let unit: String
    let scale: CGFloat
    var alignment: HorizontalAlignment = .leading
    var valueSize: CGFloat = 52

    var body: some View {
        VStack(alignment: alignment, spacing: 1 * scale) {
            Text(label)
                .font(.system(size: 19 * scale, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
            HStack(alignment: .firstTextBaseline, spacing: 7 * scale) {
                Text(value)
                    .font(.system(size: valueSize * scale, weight: .heavy)).italic()
                    .monospacedDigit()
                Text(unit)
                    .font(.system(size: valueSize * 0.38 * scale, weight: .heavy)).italic()
                    .opacity(0.92)
            }
            .foregroundStyle(.white)
        }
        .shadow(color: .black.opacity(0.6), radius: 5 * scale, x: 0, y: 2 * scale)
    }
}

/// Needle anchored at center, pointing to 3-o'clock at 0° (rotated into place).
private struct ClassicNeedle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: c)
        p.addLine(to: CGPoint(x: c.x + rect.width * 0.30, y: c.y))
        return p
    }
}

/// Classic 270° multi-color speed tacho (green→yellow→orange→red) with a
/// needle and a center speed readout. Light/glow look for bright footage.
struct ClassicSpeedGauge: View {
    let speed: Double?       // m/s
    let maxKMH: Double
    let scale: CGFloat
    var units: UnitSystem = .metric
    var diameter: CGFloat = 150

    private struct Seg { let to: Double; let color: Color }
    private let segs: [Seg] = [
        .init(to: 0.45, color: Color(hex: 0x46C24A)),
        .init(to: 0.68, color: Color(hex: 0xE0D040)),
        .init(to: 0.85, color: Color(hex: 0xF0902E)),
        .init(to: 1.00, color: Color(hex: 0xEE4A36)),
    ]
    /// Einheiten-unabhängig: Speed und Max skalieren beide linear, in km/h
    /// gerechnet stimmt der Bogen also auch für die mph-Skala.
    private var f: CGFloat { min(max(CGFloat((speed ?? 0) * 3.6 / max(maxKMH, 0.0001)), 0), 1) }

    var body: some View {
        let size = diameter * scale
        let lw = 11 * scale
        ZStack {
            ForEach(0..<segs.count, id: \.self) { i in
                let lo = i == 0 ? 0 : segs[i - 1].to
                Circle()
                    .trim(from: 0.75 * lo, to: 0.75 * segs[i].to)
                    .stroke(segs[i].color, style: StrokeStyle(lineWidth: lw, lineCap: .butt))
                    .rotationEffect(.degrees(135))
            }
            ClassicTicks(scale: scale).padding(lw * 0.5 + 3 * scale)
            ClassicNeedle()
                .stroke(Color(hex: 0x3A3A3A), style: StrokeStyle(lineWidth: 4 * scale, lineCap: .round))
                .rotationEffect(.degrees(135 + 270 * Double(f)))
            Circle().fill(Color(hex: 0x3A3A3A)).frame(width: 12 * scale, height: 12 * scale)
            VStack(spacing: 0) {
                Text(TelemetryFormat.speedValue(speed, units: units))
                    .font(.system(size: 40 * scale, weight: .heavy)).italic()
                    .monospacedDigit().foregroundStyle(.white)
                Text(units.speedUnitLabel.uppercased())
                    .font(.system(size: 15 * scale, weight: .heavy)).italic()
                    .tracking(1 * scale).foregroundStyle(.white.opacity(0.92))
            }
            .offset(y: size * 0.15)
            .shadow(color: .black.opacity(0.55), radius: 4 * scale, x: 0, y: 2 * scale)
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.25), value: f)
    }
}

/// Tick marks for the classic tacho (major every other).
private struct ClassicTicks: View {
    let scale: CGFloat
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2
            for i in 0...8 {
                let f = Double(i) / 8
                let ang = Angle.degrees(135 + 270 * f).radians
                let major = i % 2 == 0
                let len = (major ? 9.0 : 5.0) * scale
                let o = CGPoint(x: c.x + cos(ang) * r,         y: c.y + sin(ang) * r)
                let n = CGPoint(x: c.x + cos(ang) * (r - len), y: c.y + sin(ang) * (r - len))
                var path = Path(); path.move(to: o); path.addLine(to: n)
                ctx.stroke(path, with: .color(.white.opacity(0.9)), lineWidth: (major ? 2 : 1.2) * scale)
            }
        }
    }
}

/// Faint grade/pitch dial: a 180° arc, a top dot, and a centered degree value
/// (grade % → angle of incline).
struct GradeDial: View {
    let grade: Double?       // percent
    let scale: CGFloat
    var diameter: CGFloat = 110

    private var degrees: String {
        guard let grade else { return TelemetryFormat.placeholder }
        return String(format: "%.0f°", atan(grade / 100) * 180 / .pi)
    }

    var body: some View {
        let size = diameter * scale
        ZStack {
            Path { p in
                p.addArc(center: CGPoint(x: size / 2, y: size * 0.58),
                         radius: size * 0.40,
                         startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            }
            .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round))
            Circle().fill(.white)
                .frame(width: 6.5 * scale, height: 6.5 * scale)
                .offset(y: -size * 0.22)
            Text(degrees)
                .font(.system(size: 30 * scale, weight: .heavy)).italic()
                .monospacedDigit().foregroundStyle(.white)
                .offset(y: size * 0.06)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.45), radius: 4 * scale, x: 0, y: 2 * scale)
    }
}

/// Compass rose: faint disc, green "N" + GPS track loop, blue heading pointer,
/// and a bearing caption below. The heading is derived from the GPS track at
/// the current progress (the source model carries no heading field).
struct CompassRose: View {
    let track: [TelemetrySample]
    let progress: Double
    let scale: CGFloat
    var diameter: CGFloat = 130

    private var coords: [CLLocationCoordinate2D] { track.compactMap(\.coordinate) }

    /// Initial bearing (0 = N, clockwise) of the track around the current point.
    private var bearing: Double {
        let cs = coords
        guard cs.count > 1 else { return 0 }
        let idx = Int(round(min(max(progress, 0), 1) * Double(cs.count - 1)))
        let a = cs[max(idx - 1, 0)], b = cs[min(idx + 1, cs.count - 1)]
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    private var bearingLabel: String {
        let dirs = ["N", "NO", "O", "SO", "S", "SW", "W", "NW"]
        let i = Int((bearing / 45).rounded()) % 8
        return String(format: "%.0f°%@", bearing, dirs[i])
    }

    var body: some View {
        let size = diameter * scale
        VStack(spacing: 6 * scale) {
            ZStack {
                Circle().fill(Color(hex: 0x969696, alpha: 0.28))
                    .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 1 * scale))
                Text("N")
                    .font(.system(size: 13 * scale, weight: .heavy)).italic()
                    .foregroundStyle(Color(hex: 0x5FD06A))
                    .offset(y: -size * 0.38)
                GeometryReader { geo in
                    trackPath(in: geo.size)
                        .stroke(Color(hex: 0x5FD06A),
                                style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round, lineJoin: .round))
                        .shadow(color: Color(hex: 0x5FD06A).opacity(0.7), radius: 2 * scale)
                }
                .padding(size * 0.24)
                // heading pointer
                CompassPointer()
                    .fill(Color(hex: 0x2E9BFF))
                    .overlay(CompassPointer().stroke(.white, lineWidth: 1 * scale))
                    .frame(width: 14 * scale, height: 18 * scale)
                    .rotationEffect(.degrees(bearing))
            }
            .frame(width: size, height: size)
            Text(bearingLabel)
                .font(.system(size: 19 * scale, weight: .heavy)).italic()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 4 * scale, x: 0, y: 2 * scale)
        }
        .shadow(color: .black.opacity(0.45), radius: 4 * scale)
    }

    private func trackPath(in size: CGSize) -> Path {
        guard coords.count > 1 else { return Path() }
        let lats = coords.map(\.latitude), lons = coords.map(\.longitude)
        let minLat = lats.min()!, maxLat = lats.max()!
        let minLon = lons.min()!, maxLon = lons.max()!
        let latR = max(maxLat - minLat, 1e-6), lonR = max(maxLon - minLon, 1e-6)
        let pts = coords.map { c in
            CGPoint(x: size.width * CGFloat((c.longitude - minLon) / lonR),
                    y: size.height * (1 - CGFloat((c.latitude - minLat) / latR)))
        }
        var p = Path(); p.move(to: pts[0])
        for pt in pts.dropFirst() { p.addLine(to: pt) }
        return p
    }
}

/// Up-pointing triangle for the compass heading pointer.
private struct CompassPointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY * 0.72))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Wetter / Wind

// Phase: Wetter-Overlay.
//
// Zwei Sub-Komponenten teilen sich eine Ansicht:
// · `TemperatureReadout`  — Lufttemperatur mit Thermometer-Symbol.
// · `WindIndicator`       — Wind **relativ zur Fahrtrichtung** (Gegen-/Rücken-/
//   Seitenwind), dargestellt als rotierter Pfeil + Beschriftung.
//
// Routing zu einem gemeinsamen `WeatherPanel`, das per Preset-Chrome (Glass/Text)
// gestylt und im `HUDOverlay`-Dispatcher (module: `.weather`) platziert wird.

/// Zeigt die Lufttemperatur in °C (metrisch) bzw. °F (imperial) als kompakten
/// `MetricCell`-Readout. Erscheint nur, wenn der Track Temperaturdaten führt.
struct TemperatureReadout: View {
    let temperature: Double?   // °C
    let theme: HUDTheme
    let scale: CGFloat
    var units: UnitSystem = .metric

    private var valueText: String {
        guard let t = temperature else { return TelemetryFormat.placeholder }
        let displayTemp = units == .imperial ? t * 9 / 5 + 32 : t
        return String(format: "%.0f", displayTemp)
    }

    private var unitLabel: String { units == .imperial ? "°F" : "°C" }

    var body: some View {
        MetricCell(label: "TEMPERATUR", value: valueText, unit: unitLabel,
                   theme: theme, scale: scale, valueSize: 26,
                   icon: "thermometer.medium")
    }
}

/// Pfeil, der den Wind **relativ zur Fahrtrichtung** anzeigt — als Windvektor aus
/// Sicht des Fahrers (wie eine Fahne im Fahrtwind): der Pfeil zeigt, **wohin** der
/// Wind relativ zur Fahrt bläst (Bildschirm „oben" = Fahrtrichtung).
/// - `signedAngle` 0° → Pfeil nach oben: Wind bläst in Fahrtrichtung ⇒ **Rückenwind**.
/// - `signedAngle` ±180° → Pfeil nach unten: Wind bläst entgegen ⇒ **Gegenwind**.
/// - `signedAngle` −90° → Pfeil nach links, +90° → nach rechts (**Seitenwind**),
///   je nachdem, auf welche Seite der Wind drückt.
private struct WindArrow: View {
    let relativeWind: RelativeWind
    /// Vorzeichenbehafteter Winkel in Grad [−180, 180] = `windTo − heading`, wobei
    /// `windTo = windBearing + 180` die Richtung ist, **in die** der Wind bläst.
    /// Treibt direkt die Pfeilrotation (0 = Fahrtrichtung/oben).
    let signedAngle: Double
    let theme: HUDTheme
    let scale: CGFloat

    /// Drehwinkel des `arrow.up`: 0 = oben (Fahrtrichtung). Da der Pfeil die
    /// Blas-Richtung des Windes zeigt, ist die Rotation direkt `signedAngle`
    /// (0 = mit der Fahrt/Rückenwind nach oben, ±180 = gegen die Fahrt nach unten).
    private var arrowRotation: Double {
        signedAngle
    }

    private var kindLabel: String {
        switch relativeWind.kind {
        case .headwind:  return "Gegenwind"
        case .tailwind:  return "Rückenwind"
        case .crosswind: return "Seitenwind"
        }
    }

    var body: some View {
        VStack(spacing: 4 * scale) {
            ZStack {
                Circle()
                    .fill(theme.panelStroke.opacity(0.35))
                    .frame(width: 44 * scale, height: 44 * scale)
                Image(systemName: "arrow.up")
                    .font(.system(size: 22 * scale, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .rotationEffect(.degrees(arrowRotation))
                    .animation(.easeOut(duration: 0.3), value: arrowRotation)
            }
            Text(kindLabel)
                .font(.system(size: 10 * scale, weight: theme.labelWeight))
                .tracking(0.8 * scale)
                .foregroundStyle(theme.textSecondary)
        }
    }
}

/// Verbund-Wetter-Readout: Temperatur (links) + Wind-Pfeil + km/h-Wert (rechts),
/// horizontal angeordnet. Fehlende Felder werden ausgelassen (kein Flackern).
///
/// **Fahrt-Peilung:** Abgeleitet aus zwei aufeinanderfolgenden Track-Koordinaten
/// rund um den aktuellen Fortschritt via `TrackHeading.bearing`. Sind keine
/// Koordinaten vorhanden, entfällt der Wind-Pfeil.
struct WeatherPanel: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let availability: MetricAvailability
    let theme: HUDTheme
    let scale: CGFloat
    var units: UnitSystem = .metric

    /// Heading aus den GPS-Koordinaten rund um den aktuellen Fortschritt.
    private var heading: Double? {
        let coords = track.compactMap(\.coordinate)
        guard coords.count > 1 else { return nil }
        let idx = Int(round(min(max(progress, 0), 1) * Double(coords.count - 1)))
        let a = coords[max(idx - 1, 0)]
        let b = coords[min(idx + 1, coords.count - 1)]
        guard a != b else { return nil }
        return TrackHeading.bearing(from: a, to: b)
    }

    /// Windrichtung und vorzeichenbehafteter relativer Winkel für `WindArrow`.
    /// `signedAngle = windTo − heading` auf [−180, 180] (Richtung, **in die** der
    /// Wind relativ zur Fahrt bläst):
    /// - 0: bläst mit der Fahrt → Rückenwind
    /// - ±180: bläst entgegen → Gegenwind frontal
    /// - +90 bläst nach rechts, −90 nach links (Seitenwind)
    private var windInfo: (rw: RelativeWind, signedAngle: Double)? {
        guard let heading,
              let windSpeed = sample.windSpeed, windSpeed > 0,
              let windBearing = sample.windBearing else { return nil }
        let rw = RelativeWind(heading: heading, windBearing: windBearing, windSpeed: windSpeed)
        // Vorzeichenbehaftete Differenz: windTo (wohin der Wind bläst) - heading.
        let windTo = (windBearing + 180).truncatingRemainder(dividingBy: 360)
        var diff = (windTo - heading).truncatingRemainder(dividingBy: 360)
        if diff > 180 { diff -= 360 }
        if diff < -180 { diff += 360 }
        return (rw, diff)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16 * scale) {
            if availability.temperature {
                TemperatureReadout(temperature: sample.temperature,
                                   theme: theme, scale: scale, units: units)
            }

            if let info = windInfo, availability.wind {
                Divider()
                    .frame(height: 48 * scale)
                    .opacity(0.4)

                VStack(alignment: .leading, spacing: 2 * scale) {
                    WindArrow(relativeWind: info.rw, signedAngle: info.signedAngle,
                              theme: theme, scale: scale)
                    windSpeedLabel(info.rw)
                }
            }
        }
    }

    @ViewBuilder
    private func windSpeedLabel(_ rw: RelativeWind) -> some View {
        // Betrag der **relevanten** Komponente: bei Gegen-/Rückenwind die
        // Längs-Komponente (|headComponent|), bei Seitenwind die Quer-Komponente.
        // (Reiner Rückenwind hat headComponent < 0 → ohne abs() würde der Wert
        //  fälschlich auf 0 fallen.)
        let componentMPS = rw.kind == .crosswind ? rw.crossComponent : abs(rw.headComponent)
        let displaySpeed = units.speed(fromMPS: componentMPS)
        let unitStr = units == .imperial ? "mph" : "km/h"
        HStack(alignment: .firstTextBaseline, spacing: 3 * scale) {
            Text(String(format: "%.0f", displaySpeed))
                .font(.system(size: 22 * scale, weight: .semibold, design: theme.valueDesign))
                .monospacedDigit()
                .foregroundStyle(theme.textPrimary)
            Text(unitStr)
                .font(.system(size: 10 * scale, weight: .medium))
                .foregroundStyle(theme.textSecondary)
        }
    }
}

