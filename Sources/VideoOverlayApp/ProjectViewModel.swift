import CoreGraphics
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

    /// Nächster Workflow-Schritt (nil am Ende). Treibt die „Weiter"-Navigation.
    var next: WorkflowStage? {
        switch self {
        case .importStage: return .editor
        case .editor: return .export
        case .export: return nil
        }
    }

    /// Vorheriger Workflow-Schritt (nil am Anfang). Treibt die „Zurück"-Navigation.
    var previous: WorkflowStage? {
        switch self {
        case .importStage: return nil
        case .editor: return .importStage
        case .export: return .editor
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
    var video: LoadedVideo? {
        didSet {
            // Das Vorschaubild gehört zur konkreten Datei — bei Wechsel/Entfernen
            // sofort verwerfen (das neue lädt `loadVideo` best-effort nach).
            if video?.url != oldValue?.url { videoThumbnail = nil }
        }
    }
    /// Kleines Vorschaubild des geladenen Videos für die Import-Karte
    /// (best-effort, `nil` ⇒ Icon-Fallback).
    var videoThumbnail: CGImage?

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

    // MARK: - Wetter / Wind (Phase: Wetter-Overlay)

    /// Gemeinsamer Wetter-Dienst (URLSession-backed, per-App-Singleton).
    private let weatherService = WeatherService()

    /// Zuletzt abgerufene Wetter-Timeline für den aktuellen Track. `nil`, solange
    /// kein Abruf erfolgte oder der Track keine Koordinaten / kein Startdatum hat.
    /// Wird beim Projekt-Öffnen aus `ProjectDocument.weatherTimeline` (Codable)
    /// wiederhergestellt, um offline arbeiten zu können.
    var weatherTimeline: WeatherTimeline?

    /// Laufender Wetter-Abruf — abbrechbar (z. B. bei Track-/Projektwechsel).
    private var weatherFetchTask: Task<Void, Never>?

    /// Letzte Wetter-Fehlermeldung (nil = kein Fehler).
    var weatherError: String?

    /// Läuft gerade ein Wetter-Abruf?
    var isFetchingWeather = false

    /// Attribution-String des zuletzt genutzten Wetter-Providers (nil = noch kein Abruf).
    var weatherAttribution: String?

    // MARK: - Auto-Sync (Phase 9.2, Tier 2: Kreuzkorrelation)

    /// Phasen einer laufenden „Aus Bewegung"-Analyse. Zweistufig, weil die Operation
    /// **zwei** Abschnitte hat: die *messbare* Frame-Analyse (determinierter Balken,
    /// 0…1) und die *nicht* einfach instrumentierbare Kreuzkorrelation/Fusion. Letztere
    /// lief vorher unsichtbar nach 100 % → der Nutzer hielt es für fertig. Die eigene
    /// `computing`-Phase überbrückt diese Lücke (HIG: **gleiche Balkenform**, nur
    /// determiniert → indeterminiert — kein Wechsel auf einen Kreis-Spinner).
    enum AutoSyncPhase: Equatable, Sendable {
        case idle
        case analyzing(Double)   // messbare Frame-Analyse, 0…1
        case computing           // indeterminierte Schätzer-Rechnung
    }

    /// Aktuelle Phase der „Aus Bewegung"-Analyse (treibt Balken/Spinner/Label).
    var autoSyncPhase: AutoSyncPhase = .idle

    /// Läuft gerade *irgendeine* Auto-Sync-Phase? (Guard + Ergebnis-Ausblendung.)
    var isAutoSyncing: Bool { autoSyncPhase != .idle }
    /// Zuletzt datenbasiert erkannter **absoluter** Offset (telemetrieZeit =
    /// videoTime + offset); `nil`, solange keine Analyse lief. Reine Anzeige —
    /// **angewandt** wird er per Slider-Snap über `manualOffset` (überlebt so
    /// auch das Speichern/Laden ohne neues `.voproj`-Feld).
    var detectedOffset: TimeInterval?
    /// Konfidenz (0…1) des erkannten Offsets.
    var detectedConfidence: Double?
    /// Welcher Probe-Kanal das Ergebnis lieferte (Magnitude/Yaw).
    var detectedChannel: VideoMotionChannel?
    /// Beschluss der letzten Fusion: `.locked` (≥2 unabhängige Stimmen einig →
    /// blind übernommen) oder `.manual` (nur Vorschlag, Slider unangetastet).
    /// `nil`, solange keine Analyse lief. Steuert, ob die Ergebnis-Detailzeile eine
    /// Bestätigung oder die ehrliche „warum nur Vorschlag"-Begründung zeigt.
    var detectedDecision: SyncVoteFusion.Decision?
    /// Die Tier-2-Bewegungsschätzung der letzten Analyse (Offset/Konfidenz/Lock-
    /// Status) — Grundlage der ehrlichen Begründung, *warum* nicht automatisch
    /// gelockt wurde. `nil`, wenn die Kreuzkorrelation nichts Verwertbares lieferte.
    var motionEstimate: AutoSyncCoordinator.Estimate?
    /// Dauer (s) des zuletzt analysierten Bewegungssignals. Unter ~20 s ist kein
    /// Mehrfenster-Konsens möglich (alle Konsens-Fenster ≥20 s) — fließt in die
    /// Begründung ein. 0, solange keine Analyse lief.
    var analyzedMotionDuration: TimeInterval = 0

    /// **Phase 9.4 (Tier 1):** Die Kamera, deren eingebettete Telemetrie das
    /// Video lieferte — `nil`, wenn keine vorhanden war. Reine Info (z. B.
    /// „GoPro HERO11 Black" in der UI), zeigt zugleich an, dass `track` aus dem
    /// Video selbst stammt.
    var embeddedCamera: EmbeddedTelemetry.Camera?
    /// **Phase 9.4 (Tier 2, „moderne IMU-Cross-Correlation"):** das aus dem Video
    /// extrahierte Kamera-**IMU**-Signal (Betrag der Drehrate, gleiche Uhr wie das
    /// Video), sofern vorhanden. Gehört zum **Video**, nicht zum Track — bleibt
    /// daher auch bestehen, wenn der Track aus einer externen GPX/FIT stammt (der
    /// klassische GoPro-+-Garmin-Fall). `autoDetectSync()` bevorzugt es als
    /// Korrelations-Probe vor dem teuren Optical-Flow.
    var embeddedIMU: MotionSignal?
    /// **Phase 9.4 Tier 1 / 9.6f:** Absolute GPS-UTC des ersten eingebetteten
    /// GPS-Frames der Kamera — gleiche, driftfreie Uhr wie die Videoframes. Wird
    /// als verlässlichster `videoStart`-Anker für den Auto-Offset bevorzugt
    /// (schlägt das Container-`creationDate`, das an der driftenden Kamera-RTC
    /// hängt). `nil`, solange keine eingebettete GPS-UTC erkannt wurde.
    var embeddedVideoStartUTC: Date?
    /// **Phase 9.5b (Tier 3, iPhone-Einzelpunkt-Anker):** Schätzung aus der
    /// **einzelnen** Video-Startkoordinate (`video.startCoordinate`, ISO 6709) gegen
    /// die GPX-Polyline — ein **uhren-unabhängiger** Offset-Kandidat (Position statt
    /// Zeit). Geht als **Stimme** in die Fusion (`autoDetectSync()`, Phase 9.7a) ein;
    /// bei Stillstand am Clip-Start ehrlich ≈0 Konfidenz (→ ausgefiltert). `nil`,
    /// solange Startkoordinate oder Track fehlt (z. B. Action-Cam ohne Location).
    var anchorEstimate: SinglePointAnchor.Estimate?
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
    /// Tier 1 (eingebettete GPS-UTC) oder Tier 0 (Container-`creationDate`) reichen.
    var canAutoSync: Bool { (embeddedVideoStartUTC != nil || video?.creationDate != nil) && track != nil }

    /// Aus Zeitstempeln berechneter Offset (0, falls kein Anker vorhanden).
    ///
    /// **Tier 1 (Priorität):** eingebettete Kamera-GPS-UTC — gleiche Uhr wie die
    /// Frames, kein RTC-Drift. **Tier 0 (Fallback):** Container-`creationDate`.
    ///
    /// Wenn der eingebettete GPS-Track als Overlay-Track übernommen wurde
    /// (`embeddedVideoStartUTC == track.startDate`), ist der Offset korrekt 0 —
    /// das alte `creationDate`-Verfahren lieferte dort fälschlicherweise einen
    /// Nicht-null-Wert.
    var autoOffset: TimeInterval {
        guard let track else { return 0 }
        return VideoSync.autoOffset(
            embeddedGPSUTC: embeddedVideoStartUTC,
            creationDate: video?.creationDate,
            trackStart: track.startDate
        ) ?? 0
    }

    /// Tier 1 aktiv: Der Zeitstempel-Sync ankert auf der eingebetteten Kamera-
    /// GPS-UTC (gleiche Uhr wie das Video) statt auf dem Container-`creationDate`.
    var syncBaseIsEmbeddedUTC: Bool { embeddedVideoStartUTC != nil }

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
    ///
    /// - Parameter attemptEmbedded: Beim **Nutzer-Import** (Default) wird zusätzlich
    ///   versucht, eingebettete Kamera-Telemetrie zu lesen (Phase 9.4). Beim
    ///   **Projekt-Öffnen** ist das `false` — dort stellt `apply(_:)` den
    ///   gespeicherten Track selbst wieder her und darf nicht überschrieben werden.
    func loadVideo(url: URL, attemptEmbedded: Bool = true) async {
        isLoading = true
        importError = nil
        defer { isLoading = false }
        do {
            video = try await VideoImporter.load(url: url)
            videoThumbnail = await VideoImporter.thumbnail(url: url)
            previewTime = 0
            embeddedIMU = nil // gehört zum vorigen Video — vor der Extraktion verwerfen.
            embeddedVideoStartUTC = nil
            clearDetectedSync()
            // Phase 9.4: Eingebettete Kamera-Telemetrie best-effort lesen — auch wenn
            // schon ein externer Track geladen ist, denn das **IMU** (gleiche Uhr wie
            // das Video) ist die beste Auto-Sync-Probe gegen *jede* Referenz (GoPro +
            // externe Garmin-GPX). Der GPS-Track wird nur übernommen, wenn noch keiner
            // existiert (siehe `loadEmbeddedTelemetry`). Kameras ohne Telemetrie
            // (z. B. iPhone) bleiben still → Fallback auf Optical-Flow.
            if attemptEmbedded { await loadEmbeddedTelemetry(from: url) }
            updateAnchorEstimate() // Phase 9.5b: neue Startkoordinate ggf. gegen Track.
        } catch {
            importError = error.localizedDescription
        }
    }

    /// **Phase 9.4 (Tier 1):** Versucht, **eingebettete** Kamera-Telemetrie aus
    /// dem Video zu lesen (`EmbeddedTelemetryExtractor` → gebündeltes Rust-CLI).
    /// Bei Erfolg wird der GPS-Track übernommen (mit absoluter UTC = Tier-1-Anker)
    /// und die Kamera gemerkt. **Best-effort:** Fehlt der Helfer oder enthält das
    /// Video keine Telemetrie, passiert nichts (kein Fehler in der UI) — der
    /// Nutzer importiert dann wie gewohnt GPX/FIT.
    func loadEmbeddedTelemetry(from videoURL: URL) async {
        let extractor = EmbeddedTelemetryExtractor()
        guard let result = try? await extractor.extract(from: videoURL) else { return }
        embeddedCamera = result.camera
        // Tier 1-Anker: GPS-UTC des ersten eingebetteten GPS-Frames. Gehört zum
        // Video, nicht zum Track — auch gültig, wenn der Track extern (GPX/FIT) ist.
        // Unabhängig davon, ob der GPS-Track als Overlay-Track übernommen wird.
        embeddedVideoStartUTC = result.hasUTC ? result.track.startDate : nil
        // IMU als Auto-Sync-Probe merken (gehört zum Video, unabhängig vom Track).
        if result.hasIMU { embeddedIMU = result.imu }
        // Als Overlay-Track nur übernehmen, wenn ein zeitlich verorteter GPS-Track
        // vorliegt (UTC-Anker) **und** noch kein externer Track geladen ist.
        guard result.hasGPS, track == nil else { return }
        track = TelemetryDerivation.derive(result.track)
        telemetryURL = nil
        previewTime = 0
        clearDetectedSync()
        updateAnchorEstimate()
    }

    /// Lädt & parst eine Telemetrie-Datei (GPX/FIT) abseits des Main-Actors.
    ///
    /// - Parameter clearWeatherCache: `true` (Default) beim Nutzer-Import —
    ///   vorhandene Timeline verwerfen und ggf. neu abrufen. `false` beim
    ///   Projekt-Öffnen, damit `apply(_:)` die gecachte Timeline selbst anwendet.
    func loadTelemetry(url: URL, clearWeatherCache: Bool = true) async {
        isLoading = true
        importError = nil
        defer { isLoading = false }
        do {
            track = try await Task.detached(priority: .userInitiated) {
                try TelemetryImporter.track(from: url)
            }.value
            telemetryURL = url
            embeddedCamera = nil // Track kommt nun aus der Datei, nicht der Kamera.
            previewTime = 0
            clearDetectedSync()
            updateAnchorEstimate() // Phase 9.5b: neuer Track ggf. gegen Startkoordinate.
            // Wetter: beim Nutzer-Import Timeline verwerfen und ggf. frisch abrufen.
            if clearWeatherCache {
                weatherTimeline = nil
                updateWeatherIfNeeded()
            }
        } catch {
            track = nil
            telemetryURL = nil
            importError = error.localizedDescription
        }
    }

    /// Setzt den manuellen Feinabgleich zurück (Auto-Sync bleibt).
    func resetManualOffset() { manualOffset = 0 }

    // MARK: - Wetter-Opt-in & Abruf

    /// Ist der Wetter-API-Abruf für dieses Projekt aktiviert?
    var isWeatherEnabled: Bool {
        get { customization.isWeatherEnabled }
        set { customization.weatherEnabled = newValue ? true : nil }
    }

    /// Soll der Wind in 15-Minuten-Auflösung abgerufen werden? Wirkt nur global
    /// (Open-Meteo); DE/Bright Sky bleibt stündlich. Umschalten löst — falls
    /// aktiviert — einen Neu-Abruf aus.
    var isWeatherHighResolution: Bool {
        get { customization.isWeatherHighResolution }
        set {
            customization.weatherHighResolution = newValue ? true : nil
            weatherTimeline = nil
            updateWeatherIfNeeded()
        }
    }

    /// Startet oder beendet den Wetter-Abruf je nach `isWeatherEnabled`.
    /// Wird aufgerufen, wenn der Nutzer den Opt-in-Schalter umlegt **oder** nach
    /// dem Laden eines Tracks mit Zeitstempel (= absolutem `startDate`).
    func updateWeatherIfNeeded() {
        weatherFetchTask?.cancel()
        weatherFetchTask = nil
        guard isWeatherEnabled, let track else {
            // Opt-out: vorhandene Timeline behalten (für Offline-Anzeige).
            return
        }
        weatherFetchTask = Task { await fetchWeather(for: track) }
    }

    /// Holt Wetterdaten für `track` und verdrahtet sie via `WeatherTimeline.merged`.
    private func fetchWeather(for track: TelemetryTrack) async {
        isFetchingWeather = true
        weatherError = nil
        defer { isFetchingWeather = false }

        do {
            let timeline = try await weatherService.fetchTimeline(
                for: track,
                highResolution: customization.isWeatherHighResolution
            )
            guard !Task.isCancelled else { return }
            weatherTimeline = timeline
            // Attribution ermitteln — nutzt die gleiche Routing-Logik wie der Abruf.
            if let coord = track.samples.compactMap(\.coordinate).first {
                weatherAttribution = await weatherService.attributionString(for: coord)
            }
            applyWeatherTimeline(timeline, to: track)
        } catch is CancellationError {
            // Abbruch ist kein Fehler.
        } catch WeatherError.providerUnavailable {
            // Release-Build außerhalb DE: kein frei-kommerzieller Provider.
            weatherError = "Winddaten sind in dieser Version nur innerhalb Deutschlands "
                + "verfügbar. Die Temperatur aus der Aktivitätsdatei wird weiterhin angezeigt."
        } catch {
            weatherError = "Wetterdaten konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    /// Reichert den aktuellen Track mit den Wetterdaten an und ersetzt `self.track`.
    /// Nicht-destruktiv: liefert eine neue `TelemetryTrack`-Kopie (alle anderen
    /// Felder bleiben unverändert).
    private func applyWeatherTimeline(_ timeline: WeatherTimeline, to track: TelemetryTrack) {
        self.track = timeline.merged(into: track)
        // Wetter-Modul einblenden, wenn noch nicht im Layout vorhanden.
        ensureWeatherModuleVisible()
    }

    /// Stellt sicher, dass das Wetter-Modul nach einem erfolgreichen Abruf
    /// sichtbar ist. Wurde es vom Nutzer explizit ausgeblendet, bleibt das
    /// erhalten (nur beim allerersten Einblenden aktiv).
    private func ensureWeatherModuleVisible() {
        // Ist es schon im eigenen Layout, nichts tun (Nutzer hat entschieden).
        if customization.modules.contains(where: { $0.module == .weather }) { return }
        // Noch kein eigenes Layout → beim Seeden wird weather vom Solver platziert.
        // Der Solver setzt es per Default auf unsichtbar (Slot visible: false) —
        // hier setzen wir es explizit auf sichtbar.
        let portrait: Bool = video?.displaySize.map { $0.height > $0.width } ?? false
        seedModulesIfNeeded(isPortrait: portrait)
        if let i = customization.modules.firstIndex(where: { $0.module == .weather }) {
            customization.modules[i].isVisible = true
        }
    }

    // MARK: - Geführter Manuell-Abgleich (Phase 9.7b)

    /// `.pause`-Intervalle des Tracks in **Telemetrie-Zeit** — die Snap-Ziele und
    /// schattierten Bänder der Speed-Kurve unter dem Scrubber (9.7b). Leer ohne Track.
    var pauseRanges: [ClosedRange<TimeInterval>] {
        track?.gaps.filter { $0.kind == .pause }.map(\.range) ?? []
    }

    /// Setzt den **Gesamt**-Offset auf `total`, indem der manuelle Anteil passend
    /// gewählt wird (`manualOffset = total − autoOffset`), geklemmt auf den
    /// Reglerbereich ±120 s. Treibt den geführten Manuell-Abgleich (9.7b): das
    /// Ziehen der Speed-Kurve und das Einrasten auf eine GPS-Pause.
    func setTotalOffset(_ total: TimeInterval) {
        manualOffset = min(max(total - autoOffset, -120), 120)
    }

    /// Nominelle Bildrate des Videos (fps) für den frame-genauen Feinabgleich und
    /// die Frame-Anzeige. Fällt auf 30 zurück, wenn die Spur keine liefert.
    var videoFrameRate: Double {
        guard let fps = video?.nominalFrameRate, fps > 0 else { return 30 }
        return fps
    }

    /// Verschiebt die **Telemetrie** entlang der Video-Zeitachse um `seconds`
    /// (positiv = Telemetrie erscheint **früher**, also Kurve nach links — gleiche
    /// Richtung wie das Ziehen der Kurve). Treibt die Nudge-Buttons des
    /// Feinabgleichs; klemmt wie `setTotalOffset` auf den Reglerbereich ±120 s.
    func nudgeTelemetry(earlierBy seconds: TimeInterval) {
        manualOffset = min(max(manualOffset + seconds, -120), 120)
    }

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

    /// Ehrliche Begründung, **warum** der letzte Auto-Sync nur einen Vorschlag
    /// liefert statt automatisch zu locken (nur im `.manual`-Beschluss; `nil` bei
    /// `.locked` oder ohne Analyse). Unterscheidet zwei grundverschiedene Fälle:
    ///
    /// 1. **Quellen widersprechen sich** — die Bewegungs-Kreuzkorrelation hat einen
    ///    *stabilen* Lock gefunden, der aber nicht mit dem Zeitstempel übereinstimmt
    ///    (> 2 s auseinander). Dann ist der Bewegungs-Vorschlag der wertvollere
    ///    (uhren-unabhängig) und sollte an der Kurve geprüft werden.
    /// 2. **Zu wenig Tempo-Dynamik** — die Kreuzkorrelation fand kein verlässliches
    ///    Muster (nahezu konstante Geschwindigkeit ⇒ kaum korrelierbare Brems-/
    ///    Kurven-Events). Der diskriminierende Faktor ist die **Varianz** des
    ///    (bandpass-gefilterten) Tempo-Signals, **nicht** primär die Cliplänge — ein
    ///    längerer Clip hilft nur, weil er eher ein dynamisches Ereignis enthält und
    ///    erst ab ~20 s den robusteren Mehrfenster-Konsens erlaubt. Der Versatz
    ///    beruht hier weiter auf dem Zeitstempel.
    var autoSyncLimitationReason: String? {
        guard detectedDecision == .manual, detectedOffset != nil else { return nil }
        // Fall 1: Bewegung lieferte einen belastbaren, aber abweichenden Lock.
        if let motion = motionEstimate, motion.accepted,
           VideoSync.confidenceLevel(motion.confidence) != .low {
            return "Bewegungs- und Zeitstempel-Abgleich weichen voneinander ab — "
                + "Vorschlag bitte an der Kurve prüfen."
        }
        // Fall 2: schwache/mehrdeutige Bewegung → zu wenig Tempo-Dynamik.
        var reason = "Zu wenig Tempo-Varianz für einen Bewegungs-Abgleich "
            + "(nahezu konstante Geschwindigkeit) — der Versatz beruht weiter auf "
            + "dem Zeitstempel."
        if analyzedMotionDuration > 0, analyzedMotionDuration < 20 {
            reason += " Ein längerer Abschnitt mit Bremsen oder Kurven hilft."
        }
        return reason
    }

    /// Verwirft eine vorhandene Auto-Sync-Erkennung (bei Datei-/Projektwechsel,
    /// damit kein veralteter Offset/Label stehen bleibt).
    private func clearDetectedSync() {
        detectedOffset = nil
        detectedConfidence = nil
        detectedChannel = nil
        detectedDecision = nil
        motionEstimate = nil
        analyzedMotionDuration = 0
        autoSyncPhase = .idle
    }

    /// **Phase 9.5b:** Berechnet den iPhone-Einzelpunkt-Anker neu, sobald
    /// Video-Startkoordinate **und** Track vorliegen. Der Zeitstempel-`autoOffset`
    /// dient als Prior (Schleifen-Disambiguierung bzw. bester Tipp im Plateau).
    /// `nil`, wenn eine der beiden Eingaben fehlt.
    func updateAnchorEstimate() {
        guard let coordinate = video?.startCoordinate, let track else {
            anchorEstimate = nil
            return
        }
        anchorEstimate = SinglePointAnchor.estimate(
            anchor: coordinate, track: track, prior: autoOffset
        )
    }

    /// **Phase 9.2–9.7a (Stimmen-Fusion):** Sammelt alle **unabhängigen**
    /// Offset-Schätzer als Stimmen und fusioniert sie (`SyncVoteFusion`):
    /// - **Tier 0/1** Zeitstempel-Anker (`autoOffset`; Container-`creationDate`
    ///   conf 0,5 bzw. eingebettete GPS-UTC conf 0,8 — gleiche Uhr wie die Frames),
    /// - **9.5b** iPhone-Einzelpunkt-Anker (`anchorEstimate`, räumlich/uhren-unabhängig),
    /// - **9.6e** Stop→Los-Event-Aligner (Flow-Magnitude ↔ GPS-Departure),
    /// - **Tier 2** Bewegungssignal-Kreuzkorrelation (`AutoSyncCoordinator`).
    ///
    /// **Fusionsregel (konservativ):** Nur wenn **≥ 2 unabhängige** Stimmen auf
    /// **± 2 s** übereinstimmen, wird der fusionierte Offset **automatisch** auf den
    /// Slider gesnappt (`manualOffset = offset − autoOffset`, Label „hoch"). Sonst
    /// **kein blinder Lock** — der beste Einzelvorschlag wird nur **angezeigt**
    /// (`detectedOffset`/`detectedConfidence`), der Slider bleibt unangetastet, der
    /// Nutzer eskaliert bewusst (`applyDetectedSync()` bzw. Manuell-Abgleich 9.7b).
    /// Genau der „kurz/eventarm"-Fall (AUTOSYNC §7): Tier 0 allein lockt nie.
    ///
    /// Off-main, mit Fortschritt und abbrechbar (das aufrufende `Task`).
    func autoDetectSync() async {
        guard let video, let track, !isAutoSyncing else { return }
        autoSyncPhase = .analyzing(0)
        importError = nil
        defer { autoSyncPhase = .idle }

        do {
            let probes: [VideoMotionChannel: MotionSignal]
            if let imu = embeddedIMU, !imu.isEmpty {
                // Beste Probe: eingebettete Kamera-IMU (gleiche Uhr, hohe Rate). Kein
                // teurer Optical-Flow nötig — die Frame-Analyse wird übersprungen
                // (die Phase springt gleich unten auf `.computing`).
                probes = [.cameraIMU: imu]
            } else {
                // Fallback: Bewegungssignal aus den Frames gewinnen (jede Kamera).
                let analyzer = VideoMotionAnalyzer()
                let probe = try await analyzer.analyze(url: video.url) { [weak self] fraction in
                    // Callback kommt von einem Hintergrund-Thread; pro Prozent ein Task.
                    // Nur in der `analyzing`-Phase und nur monoton wachsend setzen: sonst
                    // springt der Balken zurück, oder eine **späte** Meldung überschriebe
                    // die schon begonnene `computing`-Phase (MainActor-Tasks haben keine
                    // Reihenfolge-Garantie).
                    Task { @MainActor in
                        guard let self,
                              case let .analyzing(current) = self.autoSyncPhase,
                              fraction > current else { return }
                        self.autoSyncPhase = .analyzing(fraction)
                    }
                }
                probes = [
                    .motionMagnitude: probe.magnitude,
                    .horizontalPan: probe.horizontalPan
                ]
            }
            // Phase 9.6f: Suchfenster nach Vertrauenswürdigkeit der Kamera-Uhr
            // dimensionieren — enges Fenster bei GPS-UTC/NTP (weniger Nebenmaxima-
            // Fehl-Locks), weit bei frei laufender Action-Cam-RTC. Bei NTP zusätzlich
            // ±1 h gegen Zeitzonen-/DST-Patzer.
            let trust = SyncSearchWindow.classify(
                hasEmbeddedUTC: embeddedVideoStartUTC != nil,
                hasEmbeddedCamera: embeddedCamera != nil,
                make: video.cameraMake,
                model: video.cameraModel
            )
            let window = SyncSearchWindow.window(for: trust)

            // Phase 2: ab hier läuft die nicht-instrumentierbare Schätzer-Rechnung →
            // indeterminierter „Versatz wird berechnet …"-Zustand. Überbrückt die Lücke
            // nach 100 % Frame-Analyse, in der der Nutzer vorher fälschlich „fertig" las.
            autoSyncPhase = .computing

            // Vor dem teuren Block billig abbrechen, falls der Nutzer schon weg ist.
            if Task.isCancelled { return }

            // --- Schwere, reine Core-Schätzer OFF-MAIN ---
            // `StopGoEventAligner.estimate` und v. a. die Mehrfenster-Kreuzkorrelation
            // `AutoSyncCoordinator.estimate` sind CPU-gebundene Schleifen über den
            // (langen) Track — auf dem MainActor fror das die UI bei 100 % ein. In
            // einen `Task.detached` auslagern: läuft **versions-stabil** auf dem
            // Cooperative-Pool (anders als ein `nonisolated async`-Helfer, der unter
            // Swift 6.2/SE-0461 wieder auf dem Caller-Actor liefe). Alle Eingaben sind
            // `Sendable`-Wertetypen → sauberer Capture ohne `@unchecked`.
            let priorOffset = autoOffset
            let extraCenters = window.extraCenterOffsets
            let maxLag = window.maxLag
            let (tier2, stopGo): (AutoSyncCoordinator.Estimate?, StopGoEventAligner.Estimate?) =
                await Task.detached(priority: .userInitiated) {
                    // 9.6e: Stop→Los-Event-Aligner (nur mit Magnitude-Probe).
                    let stopGo = probes[.motionMagnitude].flatMap {
                        StopGoEventAligner.estimate(videoMotion: $0, track: track, prior: priorOffset)
                    }
                    // Tier 2: Bewegungssignal-Kreuzkorrelation (Suchmitte = Prior).
                    let tier2 = AutoSyncCoordinator.estimate(
                        track: track,
                        probes: probes,
                        initialOffset: priorOffset,
                        extraCenterOffsets: extraCenters,
                        options: .init(maxLag: maxLag)
                    )
                    return (tier2, stopGo)
                }.value

            // Nach der Rechnung erneut prüfen — nie veraltete Ergebnisse anwenden.
            if Task.isCancelled { return }

            // --- Stimmen sammeln (Phase 9.7a; günstig, auf dem MainActor) ---
            var votes: [SyncVoteFusion.Vote] = []

            // Tier 0/1: Zeitstempel-Anker. Konservativ als **zählende** Stimme, aber
            // mit moderater Konfidenz — driftet (RTC) bzw. driftfrei (GPS-UTC). Lockt
            // nie allein (braucht eine zweite, unabhängige Stimme).
            if canAutoSync {
                let utc = syncBaseIsEmbeddedUTC
                votes.append(.init(
                    offset: autoOffset,
                    confidence: utc ? 0.8 : 0.5,
                    source: utc ? .gpsUTC : .timestamp
                ))
            }
            // 9.5b: iPhone-Einzelpunkt-Anker (bei Stillstand ehrlich ≈0 → ausgefiltert).
            if let anchor = anchorEstimate {
                votes.append(.init(offset: anchor.offset, confidence: anchor.confidence,
                                   source: .singlePointAnchor))
            }
            if let stopGo {
                votes.append(.init(offset: stopGo.offset, confidence: stopGo.confidence,
                                   source: .stopGoEvent))
            }
            if let tier2 {
                votes.append(.init(offset: tier2.offset, confidence: tier2.confidence,
                                   source: .crossCorrelation))
            }

            // --- Fusion: lock nur bei ≥2 unabhängigen Stimmen auf ±2 s ---
            let fusion = SyncVoteFusion.fuse(votes: votes)
            detectedOffset = fusion.offset
            detectedConfidence = fusion.confidence
            detectedChannel = tier2?.channel // Kanal-Info für die UI (sofern Tier 2 lief).
            detectedDecision = fusion.decision
            motionEstimate = tier2
            analyzedMotionDuration = probes.values.map(\.duration).max() ?? 0

            guard fusion.offset != nil else {
                importError = "Auto-Sync: kein verlässlicher Versatz in den Daten gefunden."
                return
            }
            // Nur ein echter Mehrstimmen-Lock wird blind übernommen; sonst bleibt der
            // Slider stehen und der Nutzer eskaliert bewusst (geführter Manuell-Abgleich).
            if fusion.decision == .locked {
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
        customization.modules = defaultModulesForLayout(isPortrait: isPortrait)
    }

    /// Die aktuell wirksame Modul-Liste: das eigene Layout, sonst die
    /// größen-bewusste Preset-Vorlage (= Fallback des `HUDOverlay`).
    func effectiveModules(isPortrait: Bool) -> [ModuleConfig] {
        guard customization.modules.isEmpty else { return customization.modules }
        return defaultModulesForLayout(isPortrait: isPortrait)
    }

    /// Die größen-bewusste Preset-Vorlage für die aktuelle Video-Geometrie — eine
    /// Quelle für Seed, Fallback, Einblenden und Zurücksetzen einzelner Module.
    private func defaultModulesForLayout(isPortrait: Bool) -> [ModuleConfig] {
        let ctx = layoutContext(isPortrait: isPortrait)
        return selectedPreset.defaultModules(frame: ctx.frame, scale: ctx.scale,
                                             performanceGaugeCount: performanceGaugeCount)
    }

    /// Wie viele Leistungs-Tachos tatsächlich erscheinen (Track führt den Wert UND
    /// der Nutzer hat ihn aktiv) — steuert die Höhe der vertikalen Spalte, damit
    /// ihre Unterkante bündig auf der unteren Kante sitzt.
    private var performanceGaugeCount: Int {
        let av = MetricAvailability(track: trackSamples)
        return PerformanceMetric.allCases.filter {
            av.has($0) && customization.showsPerformanceMetric($0)
        }.count
    }

    /// Fläche + Maßstab für das größen-bewusste Default-Layout. Nutzt die echte
    /// Video-Anzeigegröße (gleiches Seitenverhältnis wie Preview/Export); fehlt
    /// sie, ein kanonisches 16:9 bzw. 9:16. `scale` = kurze Kante / 1080 · globale
    /// Größe, identisch zur Render-Skala in `HUDOverlay` — die resultierenden
    /// normierten Positionen sind maßstabsunabhängig (Preview ↔ Export ↔ Seed).
    private func layoutContext(isPortrait: Bool) -> (frame: CGSize, scale: CGFloat) {
        let frame: CGSize
        if let s = video?.displaySize, s.width > 0, s.height > 0 {
            frame = s
        } else {
            frame = isPortrait ? CGSize(width: 1080, height: 1920) : CGSize(width: 1920, height: 1080)
        }
        let base = max(min(frame.width, frame.height) / 1080, 0.0001)
        return (frame, base * max(customization.globalScale, 0.0001))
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
            let position = defaultModulesForLayout(isPortrait: isPortrait)
                .first { $0.module == module }?.position
                ?? NormalizedPoint(x: 0.5, y: 0.5)
            customization.modules.append(ModuleConfig(module: module, position: position))
        }
    }

    // MARK: - Leistungs-Einzelwerte (Phase: granulare Leistung)

    /// Soll dieser Leistungs-Einzelwert (Herz/Power/Tritt) gezeigt werden?
    /// `nil`-Auswahl ⇒ alle sichtbar (rückwärtskompatibel).
    func isPerformanceMetricVisible(_ metric: PerformanceMetric) -> Bool {
        customization.showsPerformanceMetric(metric)
    }

    /// Schaltet einen einzelnen Leistungs-Wert. Beim ersten Eingriff wird die
    /// bislang `nil`-Auswahl („alle") zu einer konkreten Menge materialisiert,
    /// damit das Abwählen eines Werts die anderen erhält.
    func setPerformanceMetricVisible(_ metric: PerformanceMetric, _ visible: Bool) {
        var set = customization.performanceMetrics ?? Set(PerformanceMetric.allCases)
        if visible { set.insert(metric) } else { set.remove(metric) }
        customization.performanceMetrics = set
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
        // Beim „Leistung"-Modul auch die Einzelwert-Auswahl zurück auf „alle".
        if module == .performance { customization.performanceMetrics = nil }
        seedModulesIfNeeded(isPortrait: isPortrait)
        guard let i = moduleIndex(of: module) else { return }
        if let templated = defaultModulesForLayout(isPortrait: isPortrait)
            .first(where: { $0.module == module }) {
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
            customization: customization,
            weatherTimeline: weatherTimeline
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
        weatherFetchTask?.cancel()
        weatherFetchTask = nil
        video = nil
        track = nil
        telemetryURL = nil
        embeddedCamera = nil
        embeddedIMU = nil
        embeddedVideoStartUTC = nil
        anchorEstimate = nil
        documentURL = nil
        manualOffset = 0
        previewTime = 0
        selectedPreset = .sportDynamic
        customization = .default
        importError = nil
        weatherTimeline = nil
        weatherError = nil
        weatherAttribution = nil
        isFetchingWeather = false
        clearDetectedSync()
        stage = .importStage
    }

    /// Stellt Preset/Offset wieder her und lädt die referenzierten Dateien.
    /// Nicht (mehr) auffindbare Dateien werden gesammelt gemeldet.
    private func apply(_ document: ProjectDocument) async {
        weatherFetchTask?.cancel()
        weatherFetchTask = nil
        selectedPreset = HUDPreset(rawValue: document.presetID) ?? .sportDynamic
        // v2-Dokumente bringen ihre Anpassungen mit; v1 (`nil`) startet neutral
        // (= Seed aus dem Preset über den `HUDOverlay`-Fallback).
        customization = document.customization ?? .default
        manualOffset = document.manualOffset
        previewTime = 0
        // Gecachte Wetter-Timeline wiederherstellen (Offline-Betrieb).
        weatherTimeline = document.weatherTimeline
        weatherError = nil

        var missing: [String] = []

        if let ref = document.video {
            if let url = ProjectFile.resolve(ref) {
                await loadVideo(url: url, attemptEmbedded: false)
            } else {
                video = nil
                missing.append(URL(fileURLWithPath: ref.path).lastPathComponent)
            }
        } else {
            video = nil
        }

        if let ref = document.telemetry {
            if let url = ProjectFile.resolve(ref) {
                // `clearWeatherCache: false` — `apply` verwaltet die Wetter-Timeline
                // selbst: sie wurde oben aus dem Dokument wiederhergestellt.
                await loadTelemetry(url: url, clearWeatherCache: false)
            } else {
                track = nil
                telemetryURL = nil
                missing.append(URL(fileURLWithPath: ref.path).lastPathComponent)
            }
        } else {
            track = nil
            telemetryURL = nil
        }

        // Gecachte Timeline auf den wiederhergestellten Track anwenden.
        // Falls opt-in und kein Cache: frisch abrufen.
        if let timeline = weatherTimeline, let restoredTrack = track {
            applyWeatherTimeline(timeline, to: restoredTrack)
        } else if isWeatherEnabled {
            updateWeatherIfNeeded()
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
