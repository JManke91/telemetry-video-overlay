import Foundation
import VideoOverlayCore

/// Zentrale Anzeige-Formatierung. Optionale Werte → "—".
///
/// Phase 4: aus `ImportView.swift` hierher extrahiert und um die vom
/// Claude-Design-HUD genutzten Helfer (`speedValue`, `distanceValue`,
/// `gradePct`, …) ergänzt. Zwei Stilfamilien teilen sich denselben Namespace:
/// - **Tabellen-Stil** (`speed`, `distance`, `meters`, `percent`, `int`):
///   Zahl + Einheit in einem String, für die Import-Übersicht.
/// - **HUD-Stil** (`speedValue`, `distanceValue`, `altitudeValue`, `gradePct`,
///   `whole`): nur die nackte Zahl, weil die HUD-Views die Einheit separat setzen.
///
/// Phase 8.3: Die HUD-Stil-Helfer rechnen über ein `UnitSystem` (Core) ins
/// gewählte Anzeigesystem um (km/h↔mph, km↔mi, m↔ft). Die **Import-Tabelle
/// bleibt bewusst metrisch** (Roh-Dateninspektion, unabhängig vom Overlay-Stil).
enum TelemetryFormat {
    static let placeholder = "—"

    // MARK: Tabellen-Stil (Zahl + Einheit)

    static func speed(_ mps: Double?) -> String {
        guard let mps else { return placeholder }
        return String(format: "%.1f km/h", mps * 3.6)
    }
    static func distance(_ meters: Double?) -> String {
        guard let meters else { return placeholder }
        return String(format: "%.2f km", meters / 1000)
    }
    static func meters(_ value: Double?) -> String {
        guard let value else { return placeholder }
        return String(format: "%.0f m", value)
    }
    static func percent(_ value: Double?) -> String {
        guard let value else { return placeholder }
        return String(format: "%.1f %%", value)
    }
    static func int(_ value: Double?, unit: String) -> String {
        guard let value else { return placeholder }
        return "\(Int(value.rounded())) \(unit)"
    }

    // MARK: HUD-Stil (nur die Zahl, Einheit setzt die View)

    /// m/s → Geschwindigkeit im gewählten System (km/h bzw. mph), keine Dezimalen.
    static func speedValue(_ ms: Double?, units: UnitSystem = .metric) -> String {
        guard let ms else { return placeholder }
        return String(format: "%.0f", units.speed(fromMPS: ms))
    }
    /// meters → Distanz im gewählten System (km bzw. mi), eine Dezimale.
    static func distanceValue(_ m: Double?, units: UnitSystem = .metric) -> String {
        guard let m else { return placeholder }
        return String(format: "%.1f", units.distance(fromMeters: m))
    }
    /// "12.4 von 20.0" — aktuell von gesamt (im gewählten System, eine Dezimale).
    static func distanceOfTotal(_ m: Double?, total: Double?, units: UnitSystem = .metric) -> String {
        "\(distanceValue(m, units: units)) von \(distanceValue(total, units: units))"
    }
    /// meters → Höhe im gewählten System (m bzw. ft), keine Dezimalen.
    static func altitudeValue(_ m: Double?, units: UnitSystem = .metric) -> String {
        guard let m else { return placeholder }
        return String(format: "%.0f", units.altitude(fromMeters: m))
    }
    /// percent grade with explicit sign.
    static func gradePct(_ p: Double?) -> String {
        guard let p else { return placeholder }
        return String(format: "%+.1f", p)
    }
    /// generic whole-number readout (bpm / W / rpm).
    static func whole(_ v: Double?) -> String {
        guard let v else { return placeholder }
        return String(format: "%.0f", v)
    }
    /// TimeInterval → "m:ss".
    static func clock(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Wanduhr-Zeitstempel „yyyy/MM/dd HH:mm:ss" für den Action-Cam-Look.
    /// Wirkt nur, wenn `time` eine absolute Unix-Zeit ist (≥ Jahr 2001);
    /// relative Zeiten (Sekunden seit Aktivitätsstart) fallen auf `clock` zurück.
    static func timestamp(_ t: TimeInterval) -> String {
        guard t >= 978_307_200 else { return clock(t) }   // 2001-01-01 UTC
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    // MARK: Allgemein

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, sec)
            : String(format: "%d:%02d", m, sec)
    }
    static func signedSeconds(_ seconds: TimeInterval) -> String {
        String(format: "%+.1f s", seconds)
    }
    static func dateTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .medium
        return f.string(from: date)
    }
}
