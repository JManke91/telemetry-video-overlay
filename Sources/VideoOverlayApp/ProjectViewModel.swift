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

    /// Gewähltes Overlay-Preset (Phase 4, Claude-Design-HUD). Treibt die Chrome
    /// (Glas-Panel/Schatten) und — solange `customization` neutral ist — auch das
    /// Layout (Preset-Vorlage). Ein reiner Stilwechsel überschreibt die
    /// Anpassungen **nicht** mehr still (Phase 8.4); das explizite Verwerfen läuft
    /// über `applyPreset(_:)` (mit Bestätigung in der UI).
    var selectedPreset: HUDPreset = .sportDynamic

    /// Nutzer-Anpassungen des Overlays (Phase 8): Akzentfarbe, globale Größe,
    /// Panel-Deckkraft (8.1) — später Layout/Positionen/Einheiten.
    var customization: OverlayCustomization = .default

    /// Manueller Sync-Feinabgleich in Sekunden (Slider). Wird zum Auto-Offset addiert.
    var manualOffset: TimeInterval = 0

    // MARK: - Auto-Sync (Phase 9.2, Tier 2: Kreuzkorrelation)

    /// Läuft gerade eine Bewegungsanalyse fürs Auto-Sync? (für Button/Spinner).
    var isAutoSyncing = false
    /// Fortschritt (0…1) der laufenden Bewegungsanalyse.
    var autoSyncProgress: Double = 0
    /// Zuletzt datenbasiert erkannter **absoluter** Offset (telemetrieZeit =
    /// videoTime + offset); `nil`, solange keine Analyse lief. Reine Anzeige —
    /// **angewandt** wird er per Slider-Snap über `manualOffset` (überlebt so
    /// auch das Speichern/Laden ohne neues `.voproj`-Feld).
    var detectedOffset: TimeInterval?
    /// Konfidenz (0…1) des erkannten Offsets.
    var detectedConfidence: Double?
    /// Welcher Probe-Kanal das Ergebnis lieferte (Magnitude/Yaw).
    var detectedChannel: VideoMotionChannel?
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
            clearDetectedSync()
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
            clearDetectedSync()
        } catch {
            track = nil
            telemetryURL = nil
            importError = error.localizedDescription
        }
    }

    /// Setzt den manuellen Feinabgleich zurück (Auto-Sync bleibt).
    func resetManualOffset() { manualOffset = 0 }

    /// Qualitatives Konfidenz-Label des erkannten Offsets (nil ohne Analyse).
    var detectedConfidenceLevel: VideoSync.ConfidenceLevel? {
        detectedConfidence.map(VideoSync.confidenceLevel)
    }

    /// Kann der datenbasierte Auto-Sync (Tier 2) laufen? Braucht Video + Track;
    /// der Zeitstempel-`autoOffset` dient nur als Suchmitte (auch 0 ist ok).
    var canRunAutoSync: Bool { hasVideo && hasTelemetry }

    /// Slider-Position, die den erkannten Offset exakt übernimmt
    /// (`totalOffset == detectedOffset`). `nil` ohne Erkennung.
    private var detectedManualOffset: TimeInterval? {
        detectedOffset.map { $0 - autoOffset }
    }

    /// Ist der zuletzt erkannte Offset aktuell auf den Slider angewandt? Bewegt
    /// der Nutzer den Slider weg, wird das hier `false` (UI zeigt „nicht
    /// übernommen"). Toleranz = Slider-Schrittweite.
    var isDetectedApplied: Bool {
        guard let target = detectedManualOffset else { return false }
        return abs(manualOffset - target) < 0.05
    }

    /// Verwirft eine vorhandene Auto-Sync-Erkennung (bei Datei-/Projektwechsel,
    /// damit kein veralteter Offset/Label stehen bleibt).
    private func clearDetectedSync() {
        detectedOffset = nil
        detectedConfidence = nil
        detectedChannel = nil
        autoSyncProgress = 0
    }

    /// **Phase 9.2 (Tier 2):** Analysiert die Videobewegung (`VideoMotionAnalyzer`)
    /// und korreliert sie uhren-unabhängig gegen die Telemetrie
    /// (`AutoSyncCoordinator`). Bei Erfolg wird der **Slider** auf das Ergebnis
    /// gesnappt (`manualOffset = offset − autoOffset`), sodass der erkannte Versatz
    /// über die bestehende Persistenz erhalten bleibt. Konfidenz/Kanal werden für
    /// die UI gemerkt.
    ///
    /// Off-main, mit Fortschritt und abbrechbar (das aufrufende `Task`).
    ///
    /// **Phase 9.3 (Konfidenz-Gate):** Der Slider wird **nur bei ausreichender
    /// Konfidenz** (≥ mittel) automatisch gesnappt. Bei niedriger Konfidenz wird
    /// das Ergebnis nur angezeigt (`detectedOffset`/`detectedConfidence`), der
    /// Slider bleibt unangetastet — der Nutzer entscheidet bewusst über
    /// `applyDetectedSync()`. So wird ein unsicherer Lock nicht blind übernommen
    /// (genau der „kurz/eventarm"-Fall, AUTOSYNC §7).
    func autoDetectSync() async {
        guard let video, let track, !isAutoSyncing else { return }
        isAutoSyncing = true
        autoSyncProgress = 0
        importError = nil
        defer { isAutoSyncing = false }

        let analyzer = VideoMotionAnalyzer()
        do {
            let probe = try await analyzer.analyze(url: video.url) { [weak self] fraction in
                Task { @MainActor in self?.autoSyncProgress = fraction }
            }
            let probes: [VideoMotionChannel: MotionSignal] = [
                .motionMagnitude: probe.magnitude,
                .horizontalPan: probe.horizontalPan
            ]
            // Zeitstempel-Offset (Tier 0) als Suchmitte — der Clip kann tief im
            // Track liegen (langer Ride, kurzer Clip).
            guard let estimate = AutoSyncCoordinator.estimate(
                track: track, probes: probes, initialOffset: autoOffset
            ) else {
                importError = "Auto-Sync: kein verlässlicher Versatz in den Bewegungsdaten gefunden."
                return
            }
            detectedOffset = estimate.offset
            detectedConfidence = estimate.confidence
            detectedChannel = estimate.channel
            // Nur bei ausreichender Konfidenz blind übernehmen; bei niedriger
            // Konfidenz das Ergebnis nur anzeigen (ehrliche Warnung in der UI).
            if VideoSync.confidenceLevel(estimate.confidence) != .low {
                applyDetectedSync()
            }
        } catch is CancellationError {
            // Abbruch ist kein Fehler.
        } catch {
            importError = "Auto-Sync fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    /// Snappt den Slider auf den zuletzt erkannten Offset (`totalOffset =
    /// detectedOffset`). Wird automatisch bei ausreichender Konfidenz aufgerufen
    /// und sonst vom „Trotzdem übernehmen"-Button bei niedriger Konfidenz.
    func applyDetectedSync() {
        guard let target = detectedManualOffset else { return }
        manualOffset = target
    }

    // MARK: - Tacho-Maximum (Phase 8.3)

    /// Höchste im Track geführte Geschwindigkeit in km/h (nil ohne Track/Speed).
    var trackMaxSpeedKMH: Double? {
        guard let maxMPS = trackSamples.compactMap(\.speed).max() else { return nil }
        return maxMPS * 3.6
    }

    /// Setzt das Tacho-Maximum auf das Ride-Maximum, aufgerundet auf den nächsten
    /// 5er-Schritt und auf den Reglerbereich (20…300 km/h) geklemmt. So pegt die
    /// Nadel beim Spitzenwert knapp unter dem Anschlag statt am Limit zu kleben.
    func setSpeedMaxToTrackMax() {
        guard let maxKMH = trackMaxSpeedKMH else { return }
        let rounded = (maxKMH / 5).rounded(.up) * 5
        customization.speedMaxKMH = min(max(rounded, 20), 300)
    }

    // MARK: - Layout-Editing (Phase 8.2b)

    /// Materialisiert die Modul-Liste aus der aktiven Preset-Vorlage, falls der
    /// Nutzer noch kein eigenes Layout hat. Danach trägt `customization.modules`
    /// (Drag, Sichtbarkeit, Größe). Da die Vorlage exakt dem bisherigen Fallback
    /// in `HUDOverlay` entspricht, ändert das Seeding nichts am Aussehen.
    func seedModulesIfNeeded(isPortrait: Bool) {
        guard customization.modules.isEmpty else { return }
        customization.modules = selectedPreset.defaultCustomization(isPortrait: isPortrait).modules
    }

    /// Die aktuell wirksame Modul-Liste: das eigene Layout, sonst die
    /// orientierungsabhängige Preset-Vorlage (= Fallback des `HUDOverlay`).
    func effectiveModules(isPortrait: Bool) -> [ModuleConfig] {
        customization.modules.isEmpty
            ? selectedPreset.defaultCustomization(isPortrait: isPortrait).modules
            : customization.modules
    }

    private func moduleIndex(of module: OverlayModule) -> Int? {
        customization.modules.firstIndex { $0.module == module }
    }

    func isModuleVisible(_ module: OverlayModule, isPortrait: Bool) -> Bool {
        effectiveModules(isPortrait: isPortrait).first { $0.module == module }?.isVisible ?? false
    }

    func moduleScale(_ module: OverlayModule, isPortrait: Bool) -> Double {
        effectiveModules(isPortrait: isPortrait).first { $0.module == module }?.scale ?? 1
    }

    /// Schaltet die Sichtbarkeit eines Moduls. Ein bislang nicht im Layout
    /// enthaltenes Modul (z. B. `speed` im „Data Dense"-Preset) wird beim
    /// Einschalten hinzugefügt — an seiner Vorlagen-Position, sonst mittig.
    func setModuleVisible(_ module: OverlayModule, _ visible: Bool, isPortrait: Bool) {
        seedModulesIfNeeded(isPortrait: isPortrait)
        if let i = moduleIndex(of: module) {
            customization.modules[i].isVisible = visible
        } else if visible {
            let position = selectedPreset.defaultCustomization(isPortrait: isPortrait)
                .modules.first { $0.module == module }?.position
                ?? NormalizedPoint(x: 0.5, y: 0.5)
            customization.modules.append(ModuleConfig(module: module, position: position))
        }
    }

    func setModuleScale(_ module: OverlayModule, _ scale: Double, isPortrait: Bool) {
        seedModulesIfNeeded(isPortrait: isPortrait)
        guard let i = moduleIndex(of: module) else { return }
        customization.modules[i].scale = scale
    }

    // MARK: - Preset-Vorlage & granulares Zurücksetzen (Phase 8.4)

    /// Hat der Nutzer überhaupt etwas angepasst (≠ Preset-Default)?
    var isCustomized: Bool { customization != .default }

    /// Wendet ein Preset als **frische Vorlage** an: alle Anpassungen (Stil **und**
    /// Layout) werden verworfen. Bewusst explizit statt stillem Überschreiben beim
    /// Preset-Wechsel — die UI fragt vorher nach, falls Anpassungen bestehen.
    func applyPreset(_ preset: HUDPreset) {
        selectedPreset = preset
        customization = .default
    }

    /// Nur die Stil-Felder (Akzent, globale Größe, Panel-Deckkraft, Einheiten,
    /// Tacho-Max) auf die Preset-Defaults; das Layout (Positionen/Sichtbarkeit/
    /// Größe je Modul) bleibt erhalten.
    func resetStyle() {
        customization.accent = nil
        customization.globalScale = 1
        customization.panelOpacity = nil
        customization.speedMaxKMH = 60
        customization.unitSystem = .metric
    }

    /// Nur das Layout zurück auf die Preset-Vorlage (leert `modules` → Fallback);
    /// Stil-Overrides bleiben. Der Aufrufer re-seedet bei Bedarf (Editiermodus).
    func resetLayout() {
        customization.modules = []
    }

    /// Setzt ein einzelnes Modul (Position, Sichtbarkeit, Größe) auf seine
    /// Preset-Vorlage zurück. Fehlt es in der Vorlage, landet es neutral mittig.
    func resetModule(_ module: OverlayModule, isPortrait: Bool) {
        seedModulesIfNeeded(isPortrait: isPortrait)
        guard let i = moduleIndex(of: module) else { return }
        if let templated = selectedPreset.defaultCustomization(isPortrait: isPortrait)
            .modules.first(where: { $0.module == module }) {
            customization.modules[i] = templated
        } else {
            customization.modules[i].position = NormalizedPoint(x: 0.5, y: 0.5)
            customization.modules[i].scale = 1
        }
    }

    /// Verwirft alle Anpassungen (Stil + Layout). Der Aufrufer re-seedet bei
    /// Bedarf (Editiermodus).
    func resetAll() {
        customization = .default
    }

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
            presetID: selectedPreset.rawValue,
            customization: customization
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
        customization = .default
        importError = nil
        clearDetectedSync()
        stage = .importStage
    }

    /// Stellt Preset/Offset wieder her und lädt die referenzierten Dateien.
    /// Nicht (mehr) auffindbare Dateien werden gesammelt gemeldet.
    private func apply(_ document: ProjectDocument) async {
        selectedPreset = HUDPreset(rawValue: document.presetID) ?? .sportDynamic
        // v2-Dokumente bringen ihre Anpassungen mit; v1 (`nil`) startet neutral
        // (= Seed aus dem Preset über den `HUDOverlay`-Fallback).
        customization = document.customization ?? .default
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
