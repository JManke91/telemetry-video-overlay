import Foundation
import CoreLocation

/// Ein einzelner Telemetrie-Messpunkt zu einem Zeitpunkt.
///
/// Alle Mess-Felder sind optional, weil je nach Quelle (GPX/FIT) nicht jeder
/// Wert vorhanden ist. Die UI zeigt für `nil` einen Platzhalter ("—").
public struct TelemetrySample: Equatable, Sendable {
    /// Zeitpunkt der Messung. Üblicherweise absolut (Unix-Zeit über `Date`),
    /// kann je nach Pipeline aber auch relativ zum Aktivitätsstart interpretiert werden.
    public var time: TimeInterval

    public var coordinate: CLLocationCoordinate2D?
    /// Höhe in Metern.
    public var altitude: Double?
    /// Geschwindigkeit in m/s (Anzeige in km/h).
    public var speed: Double?
    /// Kumulierte Distanz in Metern (Anzeige in km).
    public var distance: Double?
    /// Steigung in Prozent (abgeleitet/geglättet aus Höhe & Distanz).
    public var grade: Double?
    /// Herzfrequenz in bpm.
    public var heartRate: Double?
    /// Leistung in Watt.
    public var power: Double?
    /// Trittfrequenz in rpm.
    public var cadence: Double?

    // MARK: Wetter
    //
    // `temperature` stammt direkt aus der Telemetriedatei (GPX `gpxtpx:atemp`,
    // FIT-Record-Temperatur). Wind liefern diese Dateien **nicht** — er wird
    // optional aus einer externen Wetter-API (Open-Meteo / Bright Sky) nach
    // Koordinate+Zeitstempel ergänzt (`WeatherTimeline.merged(into:)`).

    /// Lufttemperatur in °C.
    public var temperature: Double?
    /// Windgeschwindigkeit in m/s (Anzeige je nach System km/h bzw. mph).
    public var windSpeed: Double?
    /// **Meteorologische** Windrichtung in Grad — die Richtung, **aus der** der
    /// Wind weht (0 = Nord, 90 = Ost). So liefern es Open-Meteo und Bright Sky.
    public var windBearing: Double?
    /// Windböen in m/s, falls die Quelle sie führt.
    public var windGust: Double?

    public init(
        time: TimeInterval,
        coordinate: CLLocationCoordinate2D? = nil,
        altitude: Double? = nil,
        speed: Double? = nil,
        distance: Double? = nil,
        grade: Double? = nil,
        heartRate: Double? = nil,
        power: Double? = nil,
        cadence: Double? = nil,
        temperature: Double? = nil,
        windSpeed: Double? = nil,
        windBearing: Double? = nil,
        windGust: Double? = nil
    ) {
        self.time = time
        self.coordinate = coordinate
        self.altitude = altitude
        self.speed = speed
        self.distance = distance
        self.grade = grade
        self.heartRate = heartRate
        self.power = power
        self.cadence = cadence
        self.temperature = temperature
        self.windSpeed = windSpeed
        self.windBearing = windBearing
        self.windGust = windGust
    }
}

// CLLocationCoordinate2D ist nicht von Haus aus Equatable.
extension CLLocationCoordinate2D: @retroactive Equatable {
    public static func == (lhs: CLLocationCoordinate2D, rhs: CLLocationCoordinate2D) -> Bool {
        lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
    }
}
