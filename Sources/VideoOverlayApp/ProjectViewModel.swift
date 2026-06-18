import Foundation
import Observation
import VideoOverlayCore

/// Die drei Hauptschritte des Workflows. Steuert die Seitenleisten-Navigation.
enum WorkflowStage: String, CaseIterable, Identifiable {
    case importStage
    case editor
    case export

    var id: String { rawValue }

    var title: String {
        switch self {
        case .importStage: return "Import"
        case .editor: return "Editor"
        case .export: return "Export"
        }
    }

    var systemImage: String {
        switch self {
        case .importStage: return "square.and.arrow.down"
        case .editor: return "slider.horizontal.3"
        case .export: return "square.and.arrow.up"
        }
    }
}

/// Zentrales App-Modell (MVVM). Hält den Projektzustand über die Workflow-Schritte.
@Observable
@MainActor
final class ProjectViewModel {
    var stage: WorkflowStage = .importStage

    /// Geladener Telemetrie-Track (Phase 1).
    var track: TelemetryTrack?
    /// Quelldatei des Tracks (für Projekt-Persistenz; `track` selbst ist abgeleitet).
    var telemetryURL: URL?
    /// Importiertes Video inkl. Metadaten (Phase 2).
    var video: LoadedVideo?

    /// Aktuell geöffnetes Projektdokument (`.voproj`), falls vorhanden.
    var documentURL: URL?

    /// Gewähltes Overlay-Preset (Phase 4, Claude-Design-HUD).
    var selectedPreset: HUDPreset = .sportDynamic

    /// Manueller Sync-Feinabgleich in Sekunden (Slider). Wird zum Auto-Offset addiert.
    var manualOffset: TimeInterval = 0
    /// Vorschau-Zeitpunkt relativ zum Videostart (s). In Phase 3 vom Player getrieben;
    /// bis dahin Stand-in für die Live-Anzeige des aktuellen Samples.
    var previewTime: TimeInterval = 0

    /// Läuft gerade ein Import? (für Spinner / Deaktivieren).
    var isLoading = false
    /// Letzte Fehlermeldung (nil = kein Fehler).
    var importError: String?

    // MARK: - Abgeleiteter Zustand

    var videoURL: URL? { video?.url }
    var hasVideo: Bool { video != nil }
    var hasTelemetry: Bool { track != nil }
    var isReadyForEditor: Bool { hasVideo && hasTelemetry }

    /// Ist ein automatischer Zeitstempel-Abgleich möglich?
    var canAutoSync: Bool { video?.creationDate != nil && track != nil }

    /// Aus Zeitstempeln berechneter Offset (0, falls Daten fehlen).
    var autoOffset: TimeInterval {
        guard let creationDate = video?.creationDate, let track else { return 0 }
        return VideoSync.autoOffset(videoStart: creationDate, trackStart: track.startDate)
    }

    /// Aktueller Sync-Zustand (Auto + manuell).
    var sync: VideoSync {
        VideoSync(autoOffset: autoOffset, manualOffset: manualOffset)
    }

    /// Interpolierter Sample am aktuellen Vorschau-Zeitpunkt (nil ohne Track).
    var currentSample: TelemetrySample? {
        track?.sample(at: previewTime, offset: sync.totalOffset)
    }

    /// Alle Track-Samples für die HUD-Form-Komponenten (Höhenprofil, Mini-Karte).
    var trackSamples: [TelemetrySample] { track?.samples ?? [] }

    /// Fortschritt (0…1) der aktuellen Telemetrie-Zeit über den Track. Treibt
    /// den Mini-Karten-Marker. Basiert auf der Telemetrie-Zeit (`previewTime +
    /// offset`), nicht auf der reinen Clip-Position — so respektiert der Marker
    /// den Sync-Offset, genau wie `currentSample`.
    var trackProgress: Double {
        guard let track,
              let first = track.samples.first,
              let last = track.samples.last,
              last.time > first.time else { return 0 }
        let t = previewTime + sync.totalOffset
        return min(max((t - first.time) / (last.time - first.time), 0), 1)
    }

    /// Anteil der Videodauer, der vom Telemetrie-Track abgedeckt wird (0…1).
    /// `1`, solange Video oder Track fehlt (keine Warnung erzwingen).
    var syncCoverage: Double {
        guard let track, let duration = video?.duration, duration > 0 else { return 1 }
        return track.coverage(ofVideoDuration: duration, offset: sync.totalOffset)
    }

    /// Telemetrie und Video überlappen beim aktuellen Offset kaum/nicht — das
    /// Overlay würde über weite Strecken eingefrorene Randwerte zeigen.
    var hasCoverageWarning: Bool {
        hasVideo && hasTelemetry && syncCoverage < 0.5
    }

    /// Obergrenze für Vorschau-/Offset-Regler: bevorzugt Videodauer, sonst Track.
    var timelineDuration: TimeInterval {
        if let d = video?.duration, d > 0 { return d }
        return track?.duration ?? 0
    }

    // MARK: - Aktionen

    /// Lädt ein Video und liest seine Metadaten (async, blockiert die UI nicht).
    func loadVideo(url: URL) async {
        isLoading = true
        importError = nil
        defer { isLoading = false }
        do {
            video = try await VideoImporter.load(url: url)
            previewTime = 0
        } catch {
            importError = error.localizedDescription
        }
    }

    /// Lädt & parst eine Telemetrie-Datei (GPX/FIT) abseits des Main-Actors.
    func loadTelemetry(url: URL) async {
        isLoading = true
        importError = nil
        defer { isLoading = false }
        do {
            track = try await Task.detached(priority: .userInitiated) {
                try TelemetryImporter.track(from: url)
            }.value
            telemetryURL = url
            previewTime = 0
        } catch {
            track = nil
            telemetryURL = nil
            importError = error.localizedDescription
        }
    }

    /// Setzt den manuellen Feinabgleich zurück (Auto-Sync bleibt).
    func resetManualOffset() { manualOffset = 0 }

    // MARK: - Projekt-Persistenz (Phase 6)

    /// Vorgeschlagener Dateiname für „Speichern unter …".
    var suggestedProjectName: String {
        let base = video?.url.deletingPathExtension().lastPathComponent
            ?? telemetryURL?.deletingPathExtension().lastPathComponent
            ?? "Unbenannt"
        return "\(base).voproj"
    }

    /// Es gibt Inhalt, der sich zu speichern lohnt.
    var canSaveProject: Bool { hasVideo || hasTelemetry }

    /// Baut das serialisierbare Dokument aus dem aktuellen Zustand.
    func makeDocument() -> ProjectDocument {
        ProjectDocument(
            video: video.map { ProjectFile.reference(for: $0.url) },
            telemetry: telemetryURL.map { ProjectFile.reference(for: $0) },
            manualOffset: manualOffset,
            presetID: selectedPreset.rawValue
        )
    }

    /// Schreibt das Projekt atomar nach `url` und merkt es als aktuelles Dokument.
    func saveProject(to url: URL) throws {
        let data = try makeDocument().encoded()
        try data.write(to: url, options: .atomic)
        documentURL = url
    }

    /// Liest ein Projektdokument und stellt den Zustand wieder her.
    func openProject(from url: URL) async {
        importError = nil
        let document: ProjectDocument
        do {
            let data = try Data(contentsOf: url)
            document = try ProjectDocument.decoded(from: data)
        } catch let error as ProjectDocumentError {
            importError = Self.message(for: error, url: url)
            return
        } catch {
            importError = "„\(url.lastPathComponent)“ konnte nicht gelesen werden: \(error.localizedDescription)"
            return
        }
        await apply(document)
        documentURL = url
        stage = isReadyForEditor ? .editor : .importStage
    }

    /// Setzt das Projekt auf den leeren Anfangszustand zurück.
    func newProject() {
        video = nil
        track = nil
        telemetryURL = nil
        documentURL = nil
        manualOffset = 0
        previewTime = 0
        selectedPreset = .sportDynamic
        importError = nil
        stage = .importStage
    }

    /// Stellt Preset/Offset wieder her und lädt die referenzierten Dateien.
    /// Nicht (mehr) auffindbare Dateien werden gesammelt gemeldet.
    private func apply(_ document: ProjectDocument) async {
        selectedPreset = HUDPreset(rawValue: document.presetID) ?? .sportDynamic
        manualOffset = document.manualOffset
        previewTime = 0

        var missing: [String] = []

        if let ref = document.video {
            if let url = ProjectFile.resolve(ref) {
                await loadVideo(url: url)
            } else {
                video = nil
                missing.append(URL(fileURLWithPath: ref.path).lastPathComponent)
            }
        } else {
            video = nil
        }

        if let ref = document.telemetry {
            if let url = ProjectFile.resolve(ref) {
                await loadTelemetry(url: url)
            } else {
                track = nil
                telemetryURL = nil
                missing.append(URL(fileURLWithPath: ref.path).lastPathComponent)
            }
        } else {
            track = nil
            telemetryURL = nil
        }

        if !missing.isEmpty {
            importError = "Nicht gefunden: \(missing.joined(separator: ", ")). Bitte erneut importieren."
        }
    }

    private static func message(for error: ProjectDocumentError, url: URL) -> String {
        switch error {
        case .malformed:
            return "„\(url.lastPathComponent)“ ist kein gültiges Projekt."
        case .unsupportedVersion(let found):
            return "„\(url.lastPathComponent)“ wurde mit einer neueren Version erstellt (Format \(found))."
        }
    }
}
