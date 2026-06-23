import Foundation

/// Phase 6: Serialisierbarer Projektzustand (`.voproj`-Datei).
///
/// Enthält bewusst **keine** Asset-Daten, nur Verweise auf die gewählten Dateien
/// (per Bookmark + Pfad-Fallback) plus die Sync-/Anzeige-Einstellungen. So bleibt
/// das Dokument klein und das Modell rein (Foundation-only, deterministisch
/// testbar). Bookmark-Erzeugung/-Auflösung passiert in der App-Schicht.
public struct ProjectDocument: Codable, Equatable, Sendable {
    /// Aktuelle Dateiformat-Version. Wird beim Laden geprüft, um künftige
    /// Migrationen zu erlauben.
    ///
    /// - v1: Dateien/Offset/Preset.
    /// - v2 (Phase 8): zusätzlich optionales `customization`. v1-Dokumente
    ///   dekodieren weiter (`customization == nil` ⇒ Seed aus Preset).
    public static let currentVersion = 2

    /// Verweis auf eine importierte Datei. `bookmark` erlaubt das Wiederfinden
    /// auch nach Verschieben/Umbenennen; `path` ist der menschenlesbare
    /// Fallback (und für Anzeige/Diagnose).
    public struct FileReference: Codable, Equatable, Sendable {
        /// Bookmark-Daten (`URL.bookmarkData`), falls beim Speichern erzeugbar.
        public var bookmark: Data?
        /// Absoluter Dateipfad zum Zeitpunkt des Speicherns (Fallback).
        public var path: String

        public init(bookmark: Data?, path: String) {
            self.bookmark = bookmark
            self.path = path
        }
    }

    public var version: Int
    public var video: FileReference?
    public var telemetry: FileReference?
    /// Manueller Sync-Feinabgleich in Sekunden.
    public var manualOffset: TimeInterval
    /// Rohwert des gewählten HUD-Presets (App-seitig auf `HUDPreset` gemappt).
    public var presetID: String
    /// Vom Nutzer angepasstes Overlay-Layout/-Styling (Phase 8). `nil` bei
    /// v1-Dokumenten ⇒ App seedet aus dem Preset.
    public var customization: OverlayCustomization?
    /// Zuletzt abgerufene Wetter-Timeline (optional). Wird gecacht, damit das
    /// Projekt auch offline funktioniert und kein erneuter API-Abruf nötig ist.
    /// `nil` bei Dokumenten ohne Wetter-Opt-in oder ohne vorherigen Abruf.
    /// Rückwärtskompatibel — fehlt der Schlüssel im JSON, dekodiert `nil`.
    public var weatherTimeline: WeatherTimeline?

    public init(
        version: Int = ProjectDocument.currentVersion,
        video: FileReference? = nil,
        telemetry: FileReference? = nil,
        manualOffset: TimeInterval = 0,
        presetID: String,
        customization: OverlayCustomization? = nil,
        weatherTimeline: WeatherTimeline? = nil
    ) {
        self.version = version
        self.video = video
        self.telemetry = telemetry
        self.manualOffset = manualOffset
        self.presetID = presetID
        self.customization = customization
        self.weatherTimeline = weatherTimeline
    }
}

/// Fehler beim Lesen/Schreiben eines Projektdokuments.
public enum ProjectDocumentError: Error, Equatable {
    /// Datei ist kein gültiges Projektdokument (kein JSON / falsche Struktur).
    case malformed
    /// Dokument stammt aus einer neueren App-Version (`found` > unterstützt).
    case unsupportedVersion(found: Int)
}

public extension ProjectDocument {
    /// Kodiert das Dokument als hübsch formatiertes, stabil sortiertes JSON.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Dekodiert ein Dokument und prüft die Formatversion.
    static func decoded(from data: Data) throws -> ProjectDocument {
        let document: ProjectDocument
        do {
            document = try JSONDecoder().decode(ProjectDocument.self, from: data)
        } catch {
            throw ProjectDocumentError.malformed
        }
        guard document.version <= currentVersion else {
            throw ProjectDocumentError.unsupportedVersion(found: document.version)
        }
        return document
    }
}
