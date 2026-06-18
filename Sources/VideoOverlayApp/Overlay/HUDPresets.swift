import SwiftUI
import VideoOverlayCore

// Phase 4 — übernommen aus Claude Design ("SwiftUI-Hiking-App-Design",
// Datei `swiftui/HUDPresets.swift`). Angepasst: Der bereits interpolierte
// `sample` (Sync-Offset + Lücken-Handling aus `VideoOverlayCore`) wird von
// außen durchgereicht; `progress` (0…1, aus der Telemetrie-Zeit) steuert nur
// noch den Karten-Marker.
//
// Phase 5 — **orientierungsadaptiv**: Action-Cam-/iPhone-Videos kommen sowohl im
// Quer- als auch im Hochformat. Das Vier-Ecken-Layout passt nur zu breiten
// Frames; im Hochformat würden sich die Panels überlappen. Daher
//   - `scale = min(Breite, Höhe) / 1080` (statt Höhe → im Hochformat sonst
//     riesige Panels; für Querformat unverändert, da dort die Höhe das Minimum
//     ist), und
//   - im Hochformat ein gruppiertes Layout: kompakte Cluster oben (Distanz +
//     Karte) und unten (Tempo, Leistung, Höhenprofil), Bildmitte bleibt frei.

/// Liegt über dem Video-Layer (siehe `EditorView`).
///
/// Auflösungs- **und** orientierungsunabhängig.
struct HUDOverlay: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let preset: HUDPreset

    var body: some View {
        GeometryReader { geo in
            // Bezug auf die kürzere Kante: hält Panels in beiden Orientierungen
            // proportional (Querformat unverändert, Hochformat nicht überdimensioniert).
            let scale = max(min(geo.size.width, geo.size.height) / 1080, 0.0001)
            let isPortrait = geo.size.height > geo.size.width
            let availability = MetricAvailability(track: track)
            ZStack {
                switch preset {
                case .cleanMinimal: CleanMinimalHUD(track: track, sample: sample, progress: progress, availability: availability, scale: scale, isPortrait: isPortrait)
                case .sportDynamic: SportDynamicHUD(track: track, sample: sample, progress: progress, availability: availability, scale: scale, isPortrait: isPortrait)
                case .dataDense:    DataDenseHUD(track: track, sample: sample, progress: progress, availability: availability, scale: scale, isPortrait: isPortrait)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)   // never steal clicks from the player
    }
}

// Corner/edge anchoring helper (file-private).
private extension View {
    func anchored(_ alignment: Alignment, _ edge: CGFloat) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .padding(edge)
    }

    /// Hochformat-Gerüst: oben-/unten-verankerte Cluster, Mitte frei.
    func portraitStack<Top: View, Bottom: View>(
        edge: CGFloat,
        @ViewBuilder top: () -> Top,
        @ViewBuilder bottom: () -> Bottom
    ) -> some View {
        VStack(spacing: 0) {
            top()
            Spacer(minLength: 0)
            bottom()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(edge)
    }
}

// MARK: - Clean Minimal

/// Airy. Naked glow text, a small map, a slim profile.
struct CleanMinimalHUD: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let availability: MetricAvailability
    let scale: CGFloat
    var isPortrait: Bool = false
    private let theme = HUDTheme.cleanMinimal
    private var total: Double? { track.totalDistance }

    var body: some View {
        if isPortrait { portrait } else { landscape }
    }

    private var landscape: some View {
        let edge = 52 * scale
        return ZStack {
            if availability.distance {
                DistancePanel(sample: sample, total: total, theme: theme, scale: scale, valueSize: 30, barWidth: 200)
                    .hudTextShadow(scale)
                    .anchored(.topLeading, edge)
            }
            if availability.coordinate {
                MiniMap(track: track, progress: progress, theme: theme, scale: scale)
                    .frame(width: 210 * scale, height: 132 * scale)
                    .glassPanel(theme, scale: scale, padH: 10, padV: 10)
                    .anchored(.topTrailing, edge)
            }
            if availability.speed {
                SpeedGauge(speed: sample.speed, maxKMH: 60, theme: theme, scale: scale, style: .minimal)
                    .hudTextShadow(scale)
                    .anchored(.bottomLeading, edge)
            }
            if availability.hasAnyPerformance {
                PerformancePanel(sample: sample, availability: availability, theme: theme, scale: scale, axis: .horizontal, valueSize: 26)
                    .hudTextShadow(scale)
                    .anchored(.bottomTrailing, edge)
            }
            if availability.altitude {
                AltitudeProfilePanel(track: track, sample: sample, progress: progress, availability: availability, theme: theme, scale: scale,
                                     profileSize: .init(width: 340, height: 60))
                    .hudTextShadow(scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, edge)
            }
        }
    }

    private var portrait: some View {
        let edge = 40 * scale
        return ZStack {
            // Streckenfortschritt: Karte + Distanz zusammen, oben rechts.
            VStack(alignment: .trailing, spacing: 10 * scale) {
                if availability.coordinate {
                    MiniMap(track: track, progress: progress, theme: theme, scale: scale)
                        .frame(width: 210 * scale, height: 130 * scale)
                        .glassPanel(theme, scale: scale, padH: 10, padV: 10)
                }
                if availability.distance {
                    DistancePanel(sample: sample, total: total, theme: theme, scale: scale, valueSize: 28, barWidth: 210)
                        .hudTextShadow(scale)
                }
            }
            .anchored(.topTrailing, edge)

            // Tacho unten links.
            if availability.speed {
                SpeedGauge(speed: sample.speed, maxKMH: 60, theme: theme, scale: scale, style: .minimal)
                    .hudTextShadow(scale)
                    .anchored(.bottomLeading, edge)
            }

            // Höhenprofil unten zentral, Leistung darunter.
            VStack(spacing: 14 * scale) {
                if availability.altitude {
                    AltitudeProfilePanel(track: track, sample: sample, progress: progress, availability: availability, theme: theme, scale: scale,
                                         profileSize: .init(width: 340, height: 66))
                        .hudTextShadow(scale)
                }
                if availability.hasAnyPerformance {
                    PerformancePanel(sample: sample, availability: availability, theme: theme, scale: scale, axis: .horizontal, valueSize: 24)
                        .hudTextShadow(scale)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, edge)
        }
    }
}

// MARK: - Sport Dynamic

/// Energetic. Big arc tacho, framed glass panels, accent everywhere.
struct SportDynamicHUD: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let availability: MetricAvailability
    let scale: CGFloat
    var isPortrait: Bool = false
    private let theme = HUDTheme.sportDynamic
    private var total: Double? { track.totalDistance }

    var body: some View {
        if isPortrait { portrait } else { landscape }
    }

    private var landscape: some View {
        let edge = 48 * scale
        return ZStack {
            if availability.speed {
                SpeedGauge(speed: sample.speed, maxKMH: 60, theme: theme, scale: scale, style: .arc, diameter: 230)
                    .glassPanel(theme, scale: scale, padH: 16, padV: 16)
                    .anchored(.bottomLeading, edge)
            }
            if availability.distance {
                DistancePanel(sample: sample, total: total, theme: theme, scale: scale, valueSize: 28, barWidth: 220)
                    .glassPanel(theme, scale: scale)
                    .anchored(.topLeading, edge)
            }
            if availability.coordinate {
                MiniMap(track: track, progress: progress, theme: theme, scale: scale)
                    .frame(width: 220 * scale, height: 140 * scale)
                    .glassPanel(theme, scale: scale, padH: 12, padV: 12)
                    .anchored(.topTrailing, edge)
            }
            if availability.altitude {
                AltitudeProfilePanel(track: track, sample: sample, progress: progress, availability: availability, theme: theme, scale: scale,
                                     profileSize: .init(width: 320, height: 82))
                    .glassPanel(theme, scale: scale)
                    .anchored(.bottomTrailing, edge)
            }
            if availability.hasAnyPerformance {
                PerformancePanel(sample: sample, availability: availability, theme: theme, scale: scale, axis: .horizontal, valueSize: 28)
                    .glassPanel(theme, scale: scale, padH: 22, padV: 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, edge)
            }
        }
    }

    private var portrait: some View {
        let edge = 36 * scale
        return ZStack {
            // Streckenfortschritt: Karte + Distanz in EINEM Panel, oben rechts.
            if availability.coordinate || availability.distance {
                VStack(alignment: .leading, spacing: 12 * scale) {
                    if availability.coordinate {
                        MiniMap(track: track, progress: progress, theme: theme, scale: scale)
                            .frame(width: 220 * scale, height: 138 * scale)
                    }
                    if availability.distance {
                        DistancePanel(sample: sample, total: total, theme: theme, scale: scale, valueSize: 30, barWidth: 220)
                    }
                }
                .glassPanel(theme, scale: scale, padH: 14, padV: 14)
                .anchored(.topTrailing, edge)
            }

            // Tacho unten links.
            if availability.speed {
                SpeedGauge(speed: sample.speed, maxKMH: 60, theme: theme, scale: scale, style: .arc, diameter: 190)
                    .glassPanel(theme, scale: scale, padH: 16, padV: 16)
                    .anchored(.bottomLeading, edge)
            }

            // Höhenprofil unten zentral, Leistung direkt darunter.
            VStack(spacing: 12 * scale) {
                if availability.altitude {
                    AltitudeProfilePanel(track: track, sample: sample, progress: progress, availability: availability, theme: theme, scale: scale,
                                         profileSize: .init(width: 340, height: 78))
                        .glassPanel(theme, scale: scale)
                }
                if availability.hasAnyPerformance {
                    PerformancePanel(sample: sample, availability: availability, theme: theme, scale: scale, axis: .horizontal, valueSize: 24)
                        .glassPanel(theme, scale: scale, padH: 20, padV: 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, edge)
        }
    }
}

// MARK: - Data Dense

/// Technical. A monospaced metric grid, map + profile.
struct DataDenseHUD: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let availability: MetricAvailability
    let scale: CGFloat
    var isPortrait: Bool = false
    private let theme = HUDTheme.dataDense
    private var total: Double? { track.totalDistance }

    var body: some View {
        if isPortrait { portrait } else { landscape }
    }

    private var landscape: some View {
        let edge = 40 * scale
        return ZStack {
            denseGrid
                .glassPanel(theme, scale: scale, padH: 18, padV: 18)
                .anchored(.leading, edge)

            if availability.coordinate {
                MiniMap(track: track, progress: progress, theme: theme, scale: scale)
                    .frame(width: 200 * scale, height: 128 * scale)
                    .glassPanel(theme, scale: scale, padH: 10, padV: 10)
                    .anchored(.topTrailing, edge)
            }
            if availability.altitude {
                AltitudeProfilePanel(track: track, sample: sample, progress: progress, availability: availability, theme: theme, scale: scale,
                                     profileSize: .init(width: 360, height: 84))
                    .glassPanel(theme, scale: scale)
                    .anchored(.bottomTrailing, edge)
            }
        }
    }

    private var portrait: some View {
        Color.clear.portraitStack(edge: 36 * scale) {
            HStack(alignment: .top, spacing: 14 * scale) {
                denseGrid
                    .glassPanel(theme, scale: scale, padH: 16, padV: 16)
                Spacer(minLength: 0)
                if availability.coordinate {
                    MiniMap(track: track, progress: progress, theme: theme, scale: scale)
                        .frame(width: 184 * scale, height: 118 * scale)
                        .glassPanel(theme, scale: scale, padH: 10, padV: 10)
                }
            }
        } bottom: {
            if availability.altitude {
                AltitudeProfilePanel(track: track, sample: sample, progress: progress, availability: availability, theme: theme, scale: scale,
                                     profileSize: .init(width: 380, height: 80))
                    .glassPanel(theme, scale: scale)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Nur Zellen für Felder, die der Track führt (ZEIT ist immer vorhanden).
    private var denseGrid: some View {
        let cols = [
            GridItem(.flexible(), spacing: 22 * scale, alignment: .leading),
            GridItem(.flexible(), spacing: 22 * scale, alignment: .leading)
        ]
        return LazyVGrid(columns: cols, alignment: .leading, spacing: 16 * scale) {
            if availability.speed {
                MetricCell(label: "TEMPO",    value: TelemetryFormat.speedKMH(sample.speed),  unit: "km/h", theme: theme, scale: scale, valueSize: 26, icon: "speedometer")
            }
            if availability.grade {
                MetricCell(label: "STEIGUNG", value: TelemetryFormat.gradePct(sample.grade),  unit: "%",    theme: theme, scale: scale, valueSize: 26, icon: "triangle.fill")
            }
            if availability.distance {
                MetricCell(label: "DISTANZ",  value: TelemetryFormat.distanceOfTotal(sample.distance, total: total), unit: "km", theme: theme, scale: scale, valueSize: 26, icon: "ruler.fill")
            }
            if availability.altitude {
                MetricCell(label: "HÖHE",     value: TelemetryFormat.altitudeM(sample.altitude), unit: "m",  theme: theme, scale: scale, valueSize: 26, icon: "mountain.2.fill")
            }
            if availability.heartRate {
                MetricCell(label: "HERZ",     value: TelemetryFormat.whole(sample.heartRate), unit: "bpm",  theme: theme, scale: scale, valueSize: 26, icon: "heart.fill")
            }
            if availability.power {
                MetricCell(label: "POWER",    value: TelemetryFormat.whole(sample.power),     unit: "W",    theme: theme, scale: scale, valueSize: 26, icon: "bolt.fill")
            }
            if availability.cadence {
                MetricCell(label: "TRITT",    value: TelemetryFormat.whole(sample.cadence),   unit: "rpm",  theme: theme, scale: scale, valueSize: 26, icon: "arrow.triangle.2.circlepath")
            }
            MetricCell(label: "ZEIT",     value: TelemetryFormat.clock(sample.time),      unit: "",     theme: theme, scale: scale, valueSize: 26, icon: "clock.fill")
        }
        .frame(width: 268 * scale)
    }
}
