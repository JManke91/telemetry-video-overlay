import Foundation

/// Der Sync-Zustand zwischen Video und Telemetrie.
///
/// `autoOffset` kommt aus dem Abgleich der Zeitstempel (Video-Aufnahmezeit ↔
/// Aktivitätsstart). `manualOffset` ist der Feinabgleich des Nutzers über den
/// Slider — Action-Cam-Uhren laufen oft ein paar Sekunden falsch.
///
/// Beide werden zu `totalOffset` addiert und an
/// `TelemetryTrack.sample(at:offset:)` weitergereicht:
///
///     telemetrieZeit = videoTime + totalOffset
public struct VideoSync: Equatable, Sendable {
    /// Woraus ein Offset stammt — zunehmende Verlässlichkeit (siehe
    /// `docs/AUTOSYNC.md`, gestuftes Sync-Modell).
    public enum Source: String, Equatable, Sendable, Codable {
        /// Tier 0: Abgleich der Geräte-Zeitstempel (Kamera-RTC ↔ Aktivitätsstart).
        case timestamp
        /// Tier 1: GPS-UTC aus dem eingebetteten Kamera-Stream.
        case gpsUTC
        /// Tier 2: Kreuzkorrelation zweier Bewegungssignale (uhren-unabhängig).
        case crossCorrelation
        /// Tier 3: räumliches GPS-Pfad-Matching.
        case gpsPath
    }

    /// Qualitatives Konfidenz-Label für die UI.
    public enum ConfidenceLevel: String, Equatable, Sendable {
        case low, medium, high
    }

    /// Aus Zeitstempeln berechneter Versatz in Sekunden.
    public var autoOffset: TimeInterval
    /// Manueller Feinabgleich in Sekunden (positiv = Telemetrie läuft voraus).
    public var manualOffset: TimeInterval

    /// Von einem datenbasierten Verfahren (Kreuzkorrelation/GPS) erkannter
    /// Versatz in Sekunden — `nil`, solange keine Analyse lief.
    public var detectedOffset: TimeInterval?
    /// Konfidenz des erkannten Versatzes (0…1), `nil` ohne Analyse.
    public var confidence: Double?
    /// Quelle des erkannten Versatzes.
    public var source: Source

    public init(
        autoOffset: TimeInterval = 0,
        manualOffset: TimeInterval = 0,
        detectedOffset: TimeInterval? = nil,
        confidence: Double? = nil,
        source: Source = .timestamp
    ) {
        self.autoOffset = autoOffset
        self.manualOffset = manualOffset
        self.detectedOffset = detectedOffset
        self.confidence = confidence
        self.source = source
    }

    /// Gesamter, an die Interpolation zu übergebender Offset.
    ///
    /// Liegt ein erkannter Versatz vor (`detectedOffset`), ersetzt er den
    /// Zeitstempel-`autoOffset` als Basis; der manuelle Slider bleibt stets
    /// additiver Override.
    public var totalOffset: TimeInterval { (detectedOffset ?? autoOffset) + manualOffset }

    /// Qualitatives Label aus der numerischen Konfidenz (≥0,75 hoch, ≥0,45 mittel).
    public static func confidenceLevel(_ confidence: Double) -> ConfidenceLevel {
        if confidence >= 0.75 { return .high }
        if confidence >= 0.45 { return .medium }
        return .low
    }

    /// Berechnet den Auto-Offset aus Video-Aufnahmezeit und Aktivitätsstart.
    ///
    /// Bei `videoTime == 0` (erster Frame, absolut = `videoStart`) soll die
    /// Telemetrie-Zeit `videoStart - trackStart` sein — genau dieser Wert.
    public static func autoOffset(videoStart: Date, trackStart: Date) -> TimeInterval {
        videoStart.timeIntervalSince(trackStart)
    }

    /// Phase 9.4 Tier 1: wählt die verlässlichste Video-Startzeit als Sync-Anker
    /// und berechnet den Offset. Bevorzugt die **eingebettete GPS-UTC** (gleiche,
    /// driftfreie Uhr wie die Frames) vor dem Container-`creationDate` (driftende
    /// Kamera-RTC). `nil`, wenn kein Anker existiert.
    ///
    /// Wichtiger Sonderfall: Wenn der eingebettete GPS-Track als Overlay-Track
    /// übernommen wurde (kein externer GPX/FIT), gilt
    /// `embeddedGPSUTC == trackStart` → Offset = 0, korrekt — das Video und der
    /// Track teilen dieselbe Uhr, kein Versatz nötig. Das alte `creationDate`-
    /// basierte Verfahren lieferte dort einen fehlerhaften Nicht-null-Offset.
    public static func autoOffset(
        embeddedGPSUTC: Date?,
        creationDate: Date?,
        trackStart: Date
    ) -> TimeInterval? {
        let anchor = embeddedGPSUTC ?? creationDate
        guard let anchor else { return nil }
        return autoOffset(videoStart: anchor, trackStart: trackStart)
    }
}
