import Foundation
import CoreLocation

/// Parst eine **ISO 6709**-Ortsangabe, wie sie iPhones (und viele andere Geräte)
/// als Container-Metadatum `com.apple.quicktime.location.ISO6709` in ein Video
/// schreiben — die **einzelne Startkoordinate** der Aufnahme (kein Track).
///
/// Apple schreibt die dezimalgrad-Form mit explizitem Vorzeichen je Komponente,
/// z. B. `+48.0735+011.4626/`, optional mit Höhe (`+48.0735+011.4626+508.000/`)
/// und/oder CRS-Suffix (`…CRSWGS_84/`). Dieser Parser liest die **vorzeichen-
/// behafteten** Dezimalzahlen in Reihenfolge: 1. = Breite, 2. = Länge, 3. (falls
/// vorhanden) = Höhe. Ein CRS-Suffix wie `WGS_84` enthält Ziffern **ohne**
/// führendes Vorzeichen und wird deshalb nicht fälschlich als Höhe gelesen.
///
/// Rein/`Foundation`-only und deterministisch → unit-testbar. Phase 9.5b
/// (iPhone-Einzelpunkt-Anker) nutzt das Ergebnis als räumlichen Sync-Anker.
public enum ISO6709 {
    public struct Location: Equatable, Sendable {
        public var coordinate: CLLocationCoordinate2D
        /// Höhe in Metern, falls die Angabe sie enthielt.
        public var altitude: Double?

        public init(coordinate: CLLocationCoordinate2D, altitude: Double? = nil) {
            self.coordinate = coordinate
            self.altitude = altitude
        }
    }

    /// Parst eine ISO-6709-Zeichenkette in eine Koordinate (+ optionale Höhe).
    /// Liefert `nil`, wenn weniger als zwei vorzeichenbehaftete Zahlen vorhanden
    /// sind oder Breite/Länge außerhalb des gültigen Bereichs liegen.
    public static func parse(_ raw: String) -> Location? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        // Nur **vorzeichenbehaftete** Dezimal-Token einsammeln (ISO 6709 schreibt
        // Breite/Länge/Höhe stets mit explizitem + oder −). So bleibt ein Ziffern-
        // anteil eines CRS-Suffix (`WGS_84`) außen vor.
        var numbers: [Double] = []
        var current = ""
        var active = false
        func flush() {
            if active, let value = Double(current) { numbers.append(value) }
            current = ""
            active = false
        }
        for ch in s {
            if ch == "+" || ch == "-" {
                flush()
                current = String(ch)
                active = true
            } else if active && (ch.isNumber || ch == ".") {
                current.append(ch)
            } else {
                flush()
            }
        }
        flush()

        guard numbers.count >= 2 else { return nil }
        let lat = numbers[0], lon = numbers[1]
        guard abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        let altitude = numbers.count >= 3 ? numbers[2] : nil
        return Location(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: altitude
        )
    }
}
