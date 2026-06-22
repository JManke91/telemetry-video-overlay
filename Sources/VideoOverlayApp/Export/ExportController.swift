import AVFoundation
import Foundation
import Observation
import VideoOverlayCore

/// Phase 5: Steuert einen Export-Lauf für die `ExportView`. Hält Einstellungen
/// und Fortschritt, startet/bricht den `VideoExporter` ab.
@Observable
@MainActor
final class ExportController {

    enum Status: Equatable {
        case idle
        case exporting
        case finished(URL)
        case failed(String)
        case cancelled
    }

    var settings = ExportSettings()
    private(set) var status: Status = .idle
    /// Fortschritt 0…1 während `exporting`.
    private(set) var progress: Double = 0

    @ObservationIgnored private var task: Task<Void, Never>?

    var isExporting: Bool { if case .exporting = status { return true }; return false }

    /// Quelle, deren Defaults bereits übernommen wurden — verhindert, dass eine
    /// Wahl des Nutzers bei jedem Erscheinen der Export-Ansicht überschrieben wird.
    @ObservationIgnored private var configuredSourceURL: URL?

    /// Übernimmt Codec/Bitrate-Defaults aus dem geladenen Video — einmal je Quelle.
    /// Bei Videowechsel werden die Defaults neu gesetzt.
    func configureDefaults(from video: LoadedVideo) {
        guard configuredSourceURL != video.url, !isExporting else { return }
        configuredSourceURL = video.url
        settings.applySourceDefaults(dataRate: video.estimatedDataRate, codecType: video.codecType)
    }

    /// Schlägt einen Standard-Dateinamen aus dem Quellvideo vor.
    func suggestedFileName(for sourceURL: URL) -> String {
        let base = sourceURL.deletingPathExtension().lastPathComponent
        return "\(base)-overlay.\(settings.codec.fileExtension)"
    }

    /// Startet den Export. `track`/`offset`/`preset` kommen aus dem ViewModel;
    /// ohne Track wird das Video nur re-encodiert.
    func start(
        sourceURL: URL,
        track: TelemetryTrack?,
        offset: TimeInterval,
        preset: HUDPreset,
        customization: OverlayCustomization
    ) {
        guard let outputURL = settings.outputURL else { return }
        guard !isExporting else { return }

        status = .exporting
        progress = 0

        // OverlayRasterizer lebt auf dem MainActor; Zielgröße aus dem Quellvideo
        // wird erst im Exporter final bestimmt — hier nur eine sinnvolle
        // Render-Auflösung (wird vom Exporter über die echte Größe gesetzt).
        let settingsSnapshot = settings

        task = Task { [weak self] in
            guard let self else { return }
            let exporter = VideoExporter()
            do {
                let rasterizer = await self.makeRasterizer(
                    sourceURL: sourceURL,
                    track: track,
                    offset: offset,
                    preset: preset,
                    customization: customization,
                    settings: settingsSnapshot
                )
                try await exporter.export(
                    sourceURL: sourceURL,
                    outputURL: outputURL,
                    settings: settingsSnapshot,
                    rasterizer: rasterizer,
                    onProgress: { fraction in
                        Task { @MainActor in self.progress = fraction }
                    }
                )
                self.status = .finished(outputURL)
            } catch is CancellationError {
                self.status = .cancelled
            } catch {
                self.status = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    func reset() {
        guard !isExporting else { return }
        status = .idle
        progress = 0
    }

    /// Baut den Rasterizer mit der tatsächlichen Ausgabegröße (Orientierung +
    /// Auflösungswahl) — dieselbe Geometrie, die der Exporter verwendet.
    private func makeRasterizer(
        sourceURL: URL,
        track: TelemetryTrack?,
        offset: TimeInterval,
        preset: HUDPreset,
        customization: OverlayCustomization,
        settings: ExportSettings
    ) async -> OverlayRasterizer? {
        guard let track, !track.isEmpty else { return nil }
        let size = await Self.outputSize(for: sourceURL, resolution: settings.resolution)
        return OverlayRasterizer(track: track, offset: offset, preset: preset, customization: customization, size: size)
    }

    private static func outputSize(
        for url: URL,
        resolution: ExportSettings.Resolution
    ) async -> CGSize {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else {
            return CGSize(width: 1920, height: 1080)
        }
        return VideoExporter.outputSize(
            naturalSize: natural,
            transform: transform,
            resolution: resolution
        )
    }
}
