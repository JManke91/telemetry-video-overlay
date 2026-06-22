import AppKit
import SwiftUI
import VideoOverlayCore

/// **Phase 9.8 — vereinheitlichte Sync-Zeitachse.** Scrubber **und** GPS-Tempo-
/// Kurve teilen sich exakt **eine** horizontale Geometrie (gleiche Breite, keine
/// seitlichen Einrückungen) und einen deckungsgleichen Abspielkopf. Damit liegt
/// die Abspielposition im Video und auf der Kurve übereinander — die Grundlage
/// der Direkt-Manipulation: „schiebe die Kurve unter die Linie".
///
/// **Layout-Prinzip:** Eine **einzige** `GeometryReader` (nur für die Breite) mit
/// fester `.frame(height: lanesHeight)` → endliche, intrinsische Höhe. Wichtig ist
/// vor allem, dass **keine langen einzeiligen Texte** in der umgebenden
/// Bedienspalte stehen: ein solcher Text meldet über `NSHostingView` eine riesige
/// Mindest-**Breite** an den NavigationSplitView-Detail-Host; dessen min/max-Logik
/// kippt dann das Höhen-Layout (das `maxHeight:.infinity`-Video greift die ganze
/// Höhe). Caption und Onboarding bleiben daher bewusst kurz/mehrzeilig.
///
/// Die x-Achse ist die **Video-Zeit**; die Kurve wird bei
/// `telemetrieZeit = videoTime + offset` abgetastet und verschiebt sich mit dem
/// Offset. `.pause`-Intervalle sind die „Stopp"-Snap-Ziele; Loslassen rastet via
/// `ManualSyncSnap` auf die nächste Pause ein. ⌥ hält das Einrasten an.
struct SyncTimelineView: View {
    @Environment(ProjectViewModel.self) private var project
    let controller: PreviewController

    /// Lief die Wiedergabe vor dem Scrubben? (zum Fortsetzen nach dem Loslassen)
    @State private var wasPlayingBeforeScrub = false
    @State private var isScrubbing = false
    /// Gesamt-Offset zu Beginn der laufenden Kurven-Ziehgeste (Translations-Referenz).
    @State private var dragStartOffset: TimeInterval?
    /// Würde der aktuelle Zug auf eine Pause einrasten? (Live-Highlight + Caption).
    @State private var isSnapping = false

    private let scrubHeight: CGFloat = 22
    private let laneGap: CGFloat = 4
    private let curveHeight: CGFloat = 72
    /// Höhe der einzeiligen Kurven-Titelzeile + ihr Abstand zur Kurve. Fix, damit
    /// die `GeometryReader`-Spuren eine **endliche** Gesamthöhe behalten (s. u.).
    private let curveHeaderHeight: CGFloat = 15
    private let curveHeaderGap: CGFloat = 3
    /// Snap-Fenster: nur einrasten, wenn die nächste Pause so nah am Abspielkopf liegt.
    private let snapWindow: TimeInterval = 2.5

    /// Feste Gesamthöhe der Spuren → die **eine** `GeometryReader` (für die Breite)
    /// meldet per `.frame(height:)` eine endliche Höhe. (Der frühere Layout-Bruch
    /// kam vom langen Caption-Text, **nicht** vom GeometryReader — daher hier wieder
    /// der direkte, sofort verfügbare Reader statt verzögerter Preference-Messung.)
    private var lanesHeight: CGFloat {
        hasSpeed
            ? scrubHeight + laneGap + curveHeaderHeight + curveHeaderGap + curveHeight
            : scrubHeight
    }

    var body: some View {
        let duration = project.timelineDuration
        if duration > 0 {
            VStack(alignment: .leading, spacing: 6) {
                transportHeader

                GeometryReader { geo in
                    let w = geo.size.width
                    VStack(spacing: laneGap) {
                        scrubLane(width: w, duration: duration)
                        if hasSpeed {
                            // Titel **direkt** über der Kurve (nicht über dem
                            // Scrubber) — sonst liest er sich als Slider-Label.
                            VStack(alignment: .leading, spacing: curveHeaderGap) {
                                curveHeader
                                curveLane(width: w, duration: duration)
                            }
                        }
                    }
                }
                .frame(height: lanesHeight)

                caption
            }
        }
    }

    private var hasSpeed: Bool {
        project.trackSamples.contains { $0.speed != nil }
    }

    // MARK: - Transport-Kopfzeile

    private var transportHeader: some View {
        HStack(spacing: 14) {
            Button(action: controller.togglePlayPause) {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 24)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.space, modifiers: [])

            Text(TelemetryFormat.duration(controller.currentTime))
                .monospacedDigit()
                .foregroundStyle(.primary)

            Spacer()

            Text(TelemetryFormat.duration(controller.duration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    // MARK: - Scrubber-Spur (Video-Zeit)

    private func scrubLane(width: CGFloat, duration: TimeInterval) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(.quaternary.opacity(0.6))
                .frame(height: 5)
            // Fortschritt + Griff + Abspielkopf-Stummel: isolierte Sub-View,
            // liest previewTime → nur sie rendert pro Tick neu.
            ScrubHead(duration: duration, width: width, laneHeight: scrubHeight)
        }
        .frame(maxWidth: .infinity)
        .frame(height: scrubHeight)
        .contentShape(Rectangle())
        .gesture(scrubGesture(width: width))
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0 else { return }
                if !isScrubbing {
                    isScrubbing = true
                    wasPlayingBeforeScrub = controller.isPlaying
                    controller.pause()
                }
                let frac = min(max(value.location.x / width, 0), 1)
                controller.seek(to: Double(frac) * controller.duration)
            }
            .onEnded { _ in
                isScrubbing = false
                if wasPlayingBeforeScrub { controller.play() }
            }
    }

    // MARK: - Kurven-Spur (Telemetrie-Zeit, verschiebt sich mit dem Offset)

    private func curveLane(width: CGFloat, duration: TimeInterval) -> some View {
        let scaleMax = scaleMaxMPS(duration: duration)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.45))
            pauseBands(width: width, height: curveHeight, duration: duration)
            speedCurve(width: width, height: curveHeight, duration: duration, scaleMax: scaleMax)
            // Abspielkopf-Linie + km/h-Wert: isolierte Sub-View (previewTime).
            CurveHead(duration: duration, width: width, height: curveHeight)
            scaleLabel(duration: duration)
        }
        .frame(maxWidth: .infinity)
        .frame(height: curveHeight)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isSnapping ? Color.green : Color.white.opacity(0.08),
                              lineWidth: isSnapping ? 2 : 1)
        }
        .contentShape(Rectangle())
        .gesture(syncGesture(width: width, duration: duration))
    }

    private func scaleLabel(duration: TimeInterval) -> some View {
        Text("0 – \(Int((visibleMaxMPS(duration: duration) * 3.6).rounded())) km/h")
            .font(.system(size: 9))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.top, 3)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func syncGesture(width: CGFloat, duration: TimeInterval) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard width > 0 else { return }
                let base = dragStartOffset ?? project.sync.totalOffset
                if dragStartOffset == nil { dragStartOffset = base }
                // Kurve nach rechts ziehen (Δx>0) ⇒ Events erscheinen später im
                // Video ⇒ Offset sinkt. offset_neu = base − Δt.
                let dt = Double(value.translation.width / width) * duration
                project.setTotalOffset(base - dt)
                isSnapping = !optionHeld && snappedOffset() != nil
            }
            .onEnded { _ in
                // ⌥ hält das Einrasten an (frei positionieren); sonst auf die dem
                // Abspielkopf nächste GPS-Pause schnappen.
                if !optionHeld, let snapped = snappedOffset() {
                    project.setTotalOffset(snapped)
                }
                dragStartOffset = nil
                isSnapping = false
            }
    }

    private var optionHeld: Bool { NSEvent.modifierFlags.contains(.option) }

    private func snappedOffset() -> TimeInterval? {
        ManualSyncSnap.snappedOffset(
            playheadVideoTime: project.previewTime,
            currentOffset: project.sync.totalOffset,
            pauses: project.pauseRanges,
            maxDistance: snapWindow)
    }

    // MARK: - Kurven-Daten & -Ebenen

    private func visibleMaxMPS(duration: TimeInterval) -> Double {
        let offset = project.sync.totalOffset
        let lo = offset, hi = offset + duration
        let visible = project.trackSamples.compactMap { s -> Double? in
            guard let v = s.speed, s.time >= lo, s.time <= hi else { return nil }
            return v
        }
        if let m = visible.max() { return m }
        return project.trackSamples.compactMap(\.speed).max() ?? 1
    }

    private func scaleMaxMPS(duration: TimeInterval) -> Double {
        max(visibleMaxMPS(duration: duration) * 1.15, 1.5)
    }

    /// Zeichenpunkte (Telemetrie-Zeit → m/s); an jeder `.pause` zwei 0-Punkte knapp
    /// innen, damit die Stopp-/Anfahr-Senke (das Snap-Event) sichtbar wird.
    private var speedPoints: [(t: TimeInterval, v: Double)] {
        var pts: [(t: TimeInterval, v: Double)] = project.trackSamples.compactMap {
            guard let v = $0.speed else { return nil }
            return (t: $0.time, v: v)
        }
        for range in project.pauseRanges {
            let inset = min(1.0, (range.upperBound - range.lowerBound) / 4)
            pts.append((t: range.lowerBound + inset, v: 0))
            pts.append((t: range.upperBound - inset, v: 0))
        }
        return pts.sorted { $0.t < $1.t }
    }

    private func speedCurve(width: CGFloat, height: CGFloat,
                            duration: TimeInterval, scaleMax: Double) -> some View {
        let offset = project.sync.totalOffset
        let points = speedPoints
        return Canvas { ctx, _ in
            let top: CGFloat = 4, bottom: CGFloat = 3
            let baseY = height - bottom

            // Gitterlinien (oben = Skalenmax, unten = 0 km/h) direkt im Canvas —
            // vermeidet einen vertikal gierigen Spacer in der Layout-Ebene.
            var grid = Path()
            grid.move(to: CGPoint(x: 0, y: top));        grid.addLine(to: CGPoint(x: width, y: top))
            grid.move(to: CGPoint(x: 0, y: baseY));      grid.addLine(to: CGPoint(x: width, y: baseY))
            ctx.stroke(grid, with: .color(.white.opacity(0.10)), lineWidth: 1)
            func pixel(_ p: (t: TimeInterval, v: Double)) -> CGPoint {
                let x = CGFloat((p.t - offset) / duration) * width
                let norm = CGFloat(min(p.v / scaleMax, 1))
                return CGPoint(x: x, y: baseY - norm * (height - top - bottom))
            }
            let pixels = points.map(pixel).filter { $0.x >= -60 && $0.x <= width + 60 }
            guard pixels.count >= 2 else { return }

            var area = Path()
            area.move(to: CGPoint(x: pixels[0].x, y: baseY))
            for pt in pixels { area.addLine(to: pt) }
            area.addLine(to: CGPoint(x: pixels[pixels.count - 1].x, y: baseY))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(
                Gradient(colors: [Color.accentColor.opacity(0.35), Color.accentColor.opacity(0.04)]),
                startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: baseY)))

            var line = Path()
            line.move(to: pixels[0])
            for pt in pixels.dropFirst() { line.addLine(to: pt) }
            ctx.stroke(line, with: .color(Color.accentColor), lineWidth: 1.5)
        }
        .frame(width: width, height: height)
    }

    @ViewBuilder
    private func pauseBands(width: CGFloat, height: CGFloat, duration: TimeInterval) -> some View {
        let offset = project.sync.totalOffset
        ForEach(Array(project.pauseRanges.enumerated()), id: \.offset) { _, range in
            let x0 = CGFloat((range.lowerBound - offset) / duration) * width
            let x1 = CGFloat((range.upperBound - offset) / duration) * width
            let lo = max(0, min(x0, x1))
            let hi = min(width, max(x0, x1))
            if hi > 0, lo < width {
                let w = max(2, hi - lo)
                ZStack {
                    Rectangle().fill(Color.orange.opacity(0.18))
                    Rectangle().strokeBorder(Color.orange.opacity(0.6),
                                             style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    if w > 54 {
                        Label("Stopp", systemImage: "pause.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    } else if w > 16 {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    }
                }
                .frame(width: w, height: height)
                .contentShape(Rectangle())
                .onTapGesture {
                    // Ein-Klick-Anker: diese GPS-Pause exakt unter den Abspielkopf legen.
                    let center = (range.lowerBound + range.upperBound) / 2
                    project.setTotalOffset(center - project.previewTime)
                }
                .help("Diese GPS-Pause auf den Abspielkopf ausrichten")
                .position(x: lo + w / 2, y: height / 2)
            }
        }
    }

    // MARK: - Beschriftung / Onboarding

    /// Titelzeile **über** der Kurve: benennt deren Herkunft, damit niemand das
    /// GPS-Tempo der Telemetriedatei für die im Video gemessene Geschwindigkeit
    /// hält. Bewusst kurz/einzeilig (lange Texte brechen das Layout, s. o.); das
    /// Detail steckt im `.help()`. Der km/h-Bereich rechts in der Kurve ist die
    /// y-Achse, die weiße Linie der aktuelle Frame.
    private var curveHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "speedometer")
            Text("Tempo aus der Telemetriedatei (GPS)")
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: curveHeaderHeight, alignment: .leading)
        .help("Die im GPX/FIT aufgezeichnete Geschwindigkeit — nicht aus dem Video "
              + "gemessen. Richte ihre Merkmale (Stopps, Antritte) am Videobild aus. "
              + "Der Wert an der weißen Linie ist das Tempo am aktuellen Bild, "
              + "die Skala rechts (0 – … km/h) die y-Achse.")
    }

    @ViewBuilder
    private var caption: some View {
        Group {
            if isSnapping {
                Label("Loslassen rastet auf die GPS-Pause ein.", systemImage: "scope")
                    .foregroundStyle(.green)
            } else if !hasSpeed {
                Label("Kein GPS-Tempo — Feinabgleich per Buttons.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            } else {
                Label("Kurve unter die Linie ziehen (⌥ = frei).", systemImage: "hand.draw")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption2)
        // **Bewusst kurz.** Ein langer Caption-Text meldet über `NSHostingView` eine
        // riesige Ideal-/Mindest-**Breite** an den NavigationSplitView-Detail-Host;
        // dessen min/maxSize-Logik bricht dann das Höhen-Layout (Video greift die
        // ganze Höhe). Die ausführliche Anleitung steht im `SyncCoachCard`-Onboarding.
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Zeit-getriebene Sub-Views (isoliert → nur diese rendern beim ~30-Hz-Tick)

/// Fortschritts-Füllung + Griff der Scrubber-Spur am aktuellen Frame. Liest
/// `previewTime` isoliert. Die Breite kommt als fester Parameter (nicht aus einem
/// GeometryReader), damit kein gieriger Layout-Container entsteht.
private struct ScrubHead: View {
    @Environment(ProjectViewModel.self) private var project
    let duration: TimeInterval
    let width: CGFloat
    let laneHeight: CGFloat

    var body: some View {
        let frac = duration > 0 ? min(max(project.previewTime / duration, 0), 1) : 0
        let x = CGFloat(frac) * width
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.accentColor)
                .frame(width: max(0, x), height: 5)
            Circle()
                .fill(.white)
                .frame(width: 13, height: 13)
                .shadow(color: .black.opacity(0.4), radius: 1.5, y: 0.5)
                .position(x: x, y: laneHeight / 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: laneHeight)
    }
}

/// Abspielkopf-Linie (volle Kurvenhöhe) + GPS-Tempo-Wert am Abspielkopf
/// (Live-Verifikation gegen das Videobild). Liest `previewTime`/`currentSample`
/// isoliert. Breite als fester Parameter (kein GeometryReader).
private struct CurveHead: View {
    @Environment(ProjectViewModel.self) private var project
    let duration: TimeInterval
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let frac = duration > 0 ? min(max(project.previewTime / duration, 0), 1) : 0
        let x = CGFloat(frac) * width
        let onLeft = frac > 0.7
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(.white.opacity(0.9))
                .frame(width: 1.5, height: height)
                .shadow(color: .black.opacity(0.5), radius: 1)
                .position(x: x, y: height / 2)

            Text(speedText)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.55), in: Capsule())
                .fixedSize()
                .position(x: onLeft ? x - 32 : x + 32, y: 13)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height)
    }

    private var speedText: String {
        let units = project.customization.unitSystem
        return "\(TelemetryFormat.speedValue(project.currentSample?.speed, units: units)) \(units.speedUnitLabel)"
    }
}
