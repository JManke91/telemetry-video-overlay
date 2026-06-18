import Foundation

/// Fehler beim Import/Parsen von Telemetrie-Dateien.
public enum TelemetryParsingError: LocalizedError, Equatable {
    /// Datei konnte nicht gelesen werden (IO, fehlende Datei).
    case unreadable(URL)
    /// Inhalt konnte nicht als erwartetes Format geparst werden.
    case malformed(String)
    /// Datei enthielt keine verwertbaren Trackpunkte.
    case empty
    /// Dateiendung wird nicht unterstützt.
    case unsupportedFormat(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let url):
            return "„\(url.lastPathComponent)“ konnte nicht gelesen werden."
        case .malformed(let detail):
            return "Datei beschädigt oder kein gültiges Format: \(detail)"
        case .empty:
            return "Die Datei enthält keine verwertbaren Trackpunkte."
        case .unsupportedFormat(let ext):
            let name = ext.isEmpty ? "ohne Endung" : ".\(ext)"
            return "Format \(name) wird nicht unterstützt — bitte GPX oder FIT."
        }
    }
}

/// Unterstützte Telemetrie-Quellformate.
public enum TelemetryFileFormat: Sendable {
    case gpx
    case fit

    /// Leitet das Format aus der Dateiendung ab.
    public init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case "gpx": self = .gpx
        case "fit": self = .fit
        default: return nil
        }
    }
}

/// Zentrale Eintrittsstelle: wählt anhand der Dateiendung den passenden Parser
/// und liefert einen abgeleiteten/geglätteten `TelemetryTrack`.
public enum TelemetryImporter {
    /// Lädt eine Telemetrie-Datei und gibt einen fertig abgeleiteten Track zurück.
    ///
    /// - Parameters:
    ///   - url: GPX- oder FIT-Datei.
    ///   - derivation: Optionen für Ableitung/Glättung (Default: Standardwerte).
    public static func track(
        from url: URL,
        derivation: DerivationOptions = .init()
    ) throws -> TelemetryTrack {
        guard let format = TelemetryFileFormat(url: url) else {
            throw TelemetryParsingError.unsupportedFormat(url.pathExtension)
        }
        let raw: TelemetryTrack
        switch format {
        case .gpx: raw = try GPXTelemetryParser().parse(contentsOf: url)
        case .fit: raw = try FITTelemetryParser().parse(contentsOf: url)
        }
        return TelemetryDerivation.derive(raw, options: derivation)
    }
}
