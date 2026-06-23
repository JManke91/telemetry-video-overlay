import Foundation
import CoreLocation

/// Ein Wetter-Messpunkt zu einem **absoluten** Zeitpunkt (Wanduhrzeit, UTC-basiert
/// über `Date`). Wind-Felder folgen der meteorologischen Konvention: `windBearing`
/// ist die Richtung, **aus der** der Wind weht (0 = Nord, im Uhrzeigersinn).
///
/// Quelle ist eine externe Wetter-API (Open-Meteo / Bright Sky); die Auflösung ist
/// typischerweise **stündlich**. Felder sind optional, weil nicht jede Quelle alle
/// Größen liefert.
public struct WeatherSample: Codable, Equatable, Sendable {
    public var date: Date
    /// Lufttemperatur in °C.
    public var temperature: Double?
    /// Windgeschwindigkeit in m/s.
    public var windSpeed: Double?
    /// Meteorologische Windrichtung in Grad (woher der Wind weht, 0 = N).
    public var windBearing: Double?
    /// Windböen in m/s.
    public var windGust: Double?

    public init(
        date: Date,
        temperature: Double? = nil,
        windSpeed: Double? = nil,
        windBearing: Double? = nil,
        windGust: Double? = nil
    ) {
        self.date = date
        self.temperature = temperature
        self.windSpeed = windSpeed
        self.windBearing = windBearing
        self.windGust = windGust
    }
}

/// Eine zeitlich sortierte Folge stündlicher `WeatherSample`s mit linearer
/// Nachschlag-Interpolation — die Brücke zwischen den grob aufgelösten Wetterdaten
/// und der sekündlichen Telemetrie.
public struct WeatherTimeline: Codable, Equatable, Sendable {
    /// Zeitlich aufsteigend sortierte Stützstellen.
    public let samples: [WeatherSample]

    public init(samples: [WeatherSample]) {
        self.samples = samples.sorted { $0.date < $1.date }
    }

    public var isEmpty: Bool { samples.isEmpty }

    /// Interpoliertes Wetter für einen absoluten Zeitpunkt. An den Rändern werden
    /// die Endpunkte gehalten; Windrichtung wird auf dem kürzesten Bogen gemittelt
    /// (350°↔10° über 0°). `nil` nur bei leerer Timeline.
    public func sample(at date: Date) -> WeatherSample? {
        guard let first = samples.first, let last = samples.last else { return nil }
        if date <= first.date { return endpoint(first, at: date) }
        if date >= last.date { return endpoint(last, at: date) }

        // Bracket [lo, hi]: hi = erste Stützstelle mit date >= gesuchtem date.
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].date < date { lo = mid + 1 } else { hi = mid }
        }
        let b = samples[hi]
        let a = samples[hi - 1]
        let span = b.date.timeIntervalSince(a.date)
        guard span > 0 else { return endpoint(a, at: date) }
        let f = date.timeIntervalSince(a.date) / span

        return WeatherSample(
            date: date,
            temperature: Self.lerp(a.temperature, b.temperature, f),
            windSpeed: Self.lerp(a.windSpeed, b.windSpeed, f),
            windBearing: Self.lerpAngle(a.windBearing, b.windBearing, f),
            windGust: Self.lerp(a.windGust, b.windGust, f)
        )
    }

    private func endpoint(_ s: WeatherSample, at date: Date) -> WeatherSample {
        var copy = s
        copy.date = date
        return copy
    }

    static func lerp(_ a: Double?, _ b: Double?, _ f: Double) -> Double? {
        switch (a, b) {
        case let (a?, b?): return a + (b - a) * f
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    static func lerpAngle(_ a: Double?, _ b: Double?, _ f: Double) -> Double? {
        switch (a, b) {
        case let (a?, b?):
            var d = (b - a).truncatingRemainder(dividingBy: 360)
            if d > 180 { d -= 360 }
            if d < -180 { d += 360 }
            let r = (a + d * f).truncatingRemainder(dividingBy: 360)
            return r < 0 ? r + 360 : r
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }
}
