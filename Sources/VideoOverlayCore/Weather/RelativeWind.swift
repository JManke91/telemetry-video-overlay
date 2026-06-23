import Foundation
import CoreLocation

/// Der Wind **relativ zur Fahrtrichtung** — die für ein Action-Cam-Overlay
/// sinnvolle Größe („Gegenwind/Rückenwind", nicht bloß „Wind aus NW").
public struct RelativeWind: Equatable, Sendable {
    /// Wie der Wind relativ zur Fahrt wirkt.
    public enum Kind: String, Equatable, Sendable {
        case headwind    // Gegenwind
        case tailwind    // Rückenwind
        case crosswind   // Seitenwind
    }

    /// Winkel zwischen Fahrtrichtung und der Richtung, **in die** der Wind bläst,
    /// in Grad [0…180]. 0 = reiner Rückenwind, 180 = reiner Gegenwind.
    public let relativeAngle: Double
    /// Komponente **entlang** der Fahrt (m/s). **Positiv = Gegenwind**, negativ =
    /// Rückenwind (Vorzeichen so gewählt, dass „mehr = anstrengender").
    public let headComponent: Double
    /// Betrag der Seitenwind-Komponente (m/s).
    public let crossComponent: Double
    public let kind: Kind

    /// Leitet den relativen Wind aus Fahrt-Peilung und meteorologischer
    /// Windrichtung ab.
    ///
    /// - Parameters:
    ///   - heading: Fahrtrichtung in Grad (0 = N, im Uhrzeigersinn) — die Richtung,
    ///     **in die** sich der Fahrer bewegt.
    ///   - windBearing: **Meteorologische** Windrichtung in Grad (woher der Wind
    ///     weht). Intern in „wohin" (+180°) umgerechnet.
    ///   - windSpeed: Windgeschwindigkeit in m/s.
    ///   - crosswindBand: |relativer Winkel| ≤ unterer Wert ⇒ `tailwind`,
    ///     ≥ oberer Wert ⇒ `headwind`, dazwischen `crosswind`. Default 45°…135°.
    public init(
        heading: Double,
        windBearing: Double,
        windSpeed: Double,
        crosswindBand: ClosedRange<Double> = 45...135
    ) {
        // Richtung, *in die* der Wind weht.
        let windTo = (windBearing + 180).truncatingRemainder(dividingBy: 360)
        // Vorzeichenbehaftete Differenz Fahrt↔Wind-Ziel auf [-180, 180].
        var diff = (windTo - heading).truncatingRemainder(dividingBy: 360)
        if diff > 180 { diff -= 360 }
        if diff < -180 { diff += 360 }
        let angle = abs(diff)
        self.relativeAngle = angle

        let rad = angle * .pi / 180
        // cos(0)=+1 (Wind bläst in Fahrtrichtung → Rückenwind). Wir wollen
        // headComponent > 0 für Gegenwind ⇒ Vorzeichen umdrehen.
        self.headComponent = -cos(rad) * windSpeed
        self.crossComponent = abs(sin(rad)) * windSpeed

        if angle <= crosswindBand.lowerBound {
            self.kind = .tailwind
        } else if angle >= crosswindBand.upperBound {
            self.kind = .headwind
        } else {
            self.kind = .crosswind
        }
    }
}

/// Leitet die **Fahrt-Peilung** (0 = N, im Uhrzeigersinn) aus zwei aufeinander
/// folgenden Koordinaten ab — die Initial-Bearing-Formel der Großkreis-Navigation.
public enum TrackHeading {
    public static func bearing(
        from a: CLLocationCoordinate2D,
        to b: CLLocationCoordinate2D
    ) -> Double {
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180 / .pi
        return deg < 0 ? deg + 360 : deg
    }
}
