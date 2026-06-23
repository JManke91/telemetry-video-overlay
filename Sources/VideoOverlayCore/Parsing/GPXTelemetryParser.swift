import Foundation
import CoreLocation
import CoreGPX

/// Parst eine GPX-Datei (z.B. StravaGPX) in einen `TelemetryTrack`.
///
/// Gelesen werden lat/lon/ele/time pro Trackpoint sowie – falls vorhanden –
/// Herzfrequenz, Trittfrequenz und Lufttemperatur (`atemp`) aus den
/// `gpxtpx:TrackPointExtension`-Tags.
/// Geschwindigkeit, Distanz und Steigung liefert GPX nicht und werden später
/// in `TelemetryDerivation` abgeleitet.
public struct GPXTelemetryParser {
    public init() {}

    public func parse(contentsOf url: URL) throws -> TelemetryTrack {
        guard let data = try? Data(contentsOf: url) else {
            throw TelemetryParsingError.unreadable(url)
        }
        return try parse(data: data)
    }

    public func parse(data: Data) throws -> TelemetryTrack {
        guard let root = GPXParser(withData: data).parsedData() else {
            throw TelemetryParsingError.malformed("GPX konnte nicht geparst werden")
        }

        // Alle Trackpunkte über alle Tracks/Segmente einsammeln.
        let points = root.tracks.flatMap { $0.segments }.flatMap { $0.points }
        guard !points.isEmpty else { throw TelemetryParsingError.empty }

        // Startzeit: Metadaten-Zeit, sonst erste Punktzeit.
        guard let startDate = root.metadata?.time ?? points.first?.time else {
            throw TelemetryParsingError.malformed("GPX ohne Zeitstempel")
        }

        var samples: [TelemetrySample] = []
        samples.reserveCapacity(points.count)

        for point in points {
            guard let date = point.time,
                  let lat = point.latitude,
                  let lon = point.longitude else { continue }

            let ext = point.extensions.flatMap { Self.trackPointValues($0) } ?? [:]

            samples.append(
                TelemetrySample(
                    time: date.timeIntervalSince(startDate),
                    coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                    altitude: point.elevation,
                    heartRate: ext["hr"],
                    cadence: ext["cad"],
                    temperature: ext["atemp"]
                )
            )
        }

        guard !samples.isEmpty else { throw TelemetryParsingError.empty }
        return TelemetryTrack(samples: samples, startDate: startDate)
    }

    /// Sammelt numerische Werte aus den (ggf. verschachtelten/namespaced)
    /// Extension-Tags eines Trackpoints, indiziert nach lokalem Tag-Namen
    /// ("hr", "cad", "atemp", …). Namespace-Präfixe wie `gpxtpx:` werden entfernt.
    static func trackPointValues(_ extensions: GPXExtensions) -> [String: Double] {
        var result: [String: Double] = [:]

        func walk(_ element: GPXExtensionsElement) {
            if let text = element.text?.trimmingCharacters(in: .whitespacesAndNewlines),
               let value = Double(text) {
                result[localName(element.name)] = value
            }
            for child in element.children { walk(child) }
        }

        for child in extensions.children { walk(child) }
        return result
    }

    private static func localName(_ name: String) -> String {
        guard let colon = name.lastIndex(of: ":") else { return name }
        return String(name[name.index(after: colon)...])
    }
}
