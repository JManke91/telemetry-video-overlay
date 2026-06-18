import SwiftUI
import VideoOverlayCore

/// Phase 5: Rasterisiert das `HUDOverlay` pro Frame zu einem `CGImage` mit
/// Transparenz (für das Compositing über dem Videoframe).
///
/// `ImageRenderer` ist `@MainActor`-gebunden, daher lebt der Rasterizer auf dem
/// Main-Actor; der Export-Loop hüpft pro Frame kurz hierher. Da die Telemetrie
/// typischerweise nur mit 1 Hz abgetastet ist (das Overlay also kaum von Frame
/// zu Frame springt), wird das Bild über `quantum` zeitlich gerundet **gecacht**
/// — eine spürbare Entlastung des teuren SwiftUI-Renderings ohne sichtbaren
/// Qualitätsverlust (siehe Entscheidungslog Phase 5).
@MainActor
final class OverlayRasterizer {
    private let track: TelemetryTrack
    private let samples: [TelemetrySample]
    private let offset: TimeInterval
    private let preset: HUDPreset
    private let customization: OverlayCustomization
    private let size: CGSize
    private let quantum: Double

    private let firstTime: TimeInterval
    private let lastTime: TimeInterval

    /// Memo des zuletzt gerenderten Overlays (gerundeter Zeit-Key + Bild).
    /// Der Export zieht Frames in streng aufsteigender Zeit, ein alter Key wird
    /// also nie erneut angefragt — ein Eintrag genügt. (Eine unbegrenzte
    /// Dictionary-Cache würde bei langen Clips pro 0,1 s ein 4K-`CGImage`
    /// festhalten → Speicher läuft voll.) Bei einem Quantum-Wechsel wird neu
    /// gerendert, innerhalb desselben Quantums (mehrere Frames) wiederverwendet.
    private var lastKey: Int?
    private var lastImage: CGImage?

    /// - Parameters:
    ///   - quantum: Zeitliche Rundung des Cache-Keys in Sekunden. 0.1 s ≈ 10
    ///     Renderings/s statt 30 bei 30 fps, ohne sichtbaren Versatz der Marker.
    init(
        track: TelemetryTrack,
        offset: TimeInterval,
        preset: HUDPreset,
        customization: OverlayCustomization = .default,
        size: CGSize,
        quantum: Double = 0.1
    ) {
        self.track = track
        self.samples = track.samples
        self.offset = offset
        self.preset = preset
        self.customization = customization
        self.size = size
        self.quantum = max(quantum, 1.0 / 240.0)
        self.firstTime = track.samples.first?.time ?? 0
        self.lastTime = track.samples.last?.time ?? 0
    }

    /// Overlay-Bild für eine Video-Abspielzeit (s). `nil`, wenn an dieser Stelle
    /// kein Sample existiert (leerer Track) — dann wird der Frame unverändert
    /// durchgereicht.
    /// Gerundeter Zeit-Key für eine Video-Abspielzeit — `nonisolated`, damit der
    /// Export-Loop ohne MainActor-Hop entscheiden kann, ob sich das Overlay
    /// gegenüber dem letzten Frame überhaupt ändert (Quantum hängt nur an der
    /// Frame-Zeit, nicht am Offset). Spart bei 30 fps/0,1 s ≈ 2/3 der Hops.
    nonisolated func quantizedKey(forVideoTime videoTime: TimeInterval) -> Int {
        Int((videoTime / quantum).rounded())
    }

    func image(forVideoTime videoTime: TimeInterval) -> CGImage? {
        let key = quantizedKey(forVideoTime: videoTime)
        if key == lastKey { return lastImage }

        let quantizedTime = Double(key) * quantum
        let image = render(atVideoTime: quantizedTime)
        lastKey = key
        lastImage = image
        return image
    }

    private func render(atVideoTime videoTime: TimeInterval) -> CGImage? {
        guard let sample = track.sample(at: videoTime, offset: offset) else { return nil }
        let progress = progress(forVideoTime: videoTime)

        let view = HUDOverlay(
            track: samples,
            sample: sample,
            progress: progress,
            preset: preset,
            customization: customization
        )
        .frame(width: size.width, height: size.height)

        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(size)
        renderer.isOpaque = false       // transparenter Hintergrund fürs Compositing
        renderer.scale = 1              // Frame-Größe ist bereits die Pixelgröße
        return renderer.cgImage
    }

    /// Telemetrie-Fortschritt (0…1) — analog zu `ProjectViewModel.trackProgress`,
    /// damit Mini-Karten-/Höhenprofil-Marker im Export deckungsgleich zur
    /// Vorschau laufen.
    private func progress(forVideoTime videoTime: TimeInterval) -> Double {
        guard lastTime > firstTime else { return 0 }
        let t = videoTime + offset
        return min(max((t - firstTime) / (lastTime - firstTime), 0), 1)
    }
}
