import Foundation
import CoreLocation

/// Parameter für die Ableitung/Glättung fehlender Telemetrie-Größen.
public struct DerivationOptions: Sendable {
    /// Gesamt-Fensterbreite (Anzahl Samples, ungerade empfohlen) für die
    /// gleitende Mittelung der abgeleiteten Geschwindigkeit.
    public var speedSmoothingWindow: Int
    /// Halbe Fensterbreite (Samples je Seite) für die Hampel-Ausreißer-Erkennung
    /// auf der rohen abgeleiteten Geschwindigkeit. GPS-Sprünge (einzelne falsche
    /// Fixes) erzeugen physikalisch unmögliche Speed-Spitzen, die der gleitende
    /// Mittelwert nur dämpft, nicht entfernt — sie verfälschten u.a. das
    /// Ride-Maximum. Größer = robuster gegen mehrsekündige Glitch-Cluster.
    public var speedSpikeHalfWindow: Int
    /// Schwelle (Vielfaches der robusten Streuung, MAD·1.4826) für den
    /// Hampel-Filter: liegt ein Sample weiter vom lokalen Median entfernt, gilt
    /// es als Ausreißer und wird durch den Median ersetzt.
    public var speedSpikeSigma: Double
    /// Halbe Fensterbreite (Samples je Seite) für die Steigungsberechnung.
    /// Größer = glatter, aber träger. Steigung ist sehr rauschempfindlich.
    public var gradeHalfWindow: Int
    /// Betragsmäßige Begrenzung der Steigung in Prozent (gegen GPS-Ausreißer).
    public var maxGrade: Double
    /// Minimale horizontale Distanz (m) im Steigungsfenster, darunter wird der
    /// vorherige Steigungswert gehalten (Stillstand → kein sinnvoller Wert).
    public var minHorizontalDelta: Double

    public init(
        speedSmoothingWindow: Int = 5,
        speedSpikeHalfWindow: Int = 7,
        speedSpikeSigma: Double = 3,
        gradeHalfWindow: Int = 10,
        maxGrade: Double = 40,
        minHorizontalDelta: Double = 1.0
    ) {
        self.speedSmoothingWindow = speedSmoothingWindow
        self.speedSpikeHalfWindow = speedSpikeHalfWindow
        self.speedSpikeSigma = speedSpikeSigma
        self.gradeHalfWindow = gradeHalfWindow
        self.maxGrade = maxGrade
        self.minHorizontalDelta = minHorizontalDelta
    }
}

/// Leitet fehlende Größen (Distanz, Geschwindigkeit, Steigung) aus den
/// vorhandenen Daten ab und glättet rauschanfällige Werte.
///
/// Bereits in der Quelle vorhandene Felder (z.B. FIT-Speed/Distance) bleiben
/// unangetastet; abgeleitet wird nur, was komplett fehlt.
public enum TelemetryDerivation {
    public static func derive(_ track: TelemetryTrack, options: DerivationOptions = .init()) -> TelemetryTrack {
        var samples = track.samples
        let n = samples.count
        guard n > 1 else { return track }

        let times = samples.map(\.time)

        // 1) Distanz: kumulierte Haversine-Distanz, falls die Quelle keine liefert.
        if !hasField(samples, \.distance), hasCoordinates(samples) {
            let distances = cumulativeDistance(samples)
            for i in 0..<n { samples[i].distance = distances[i] }
        }

        // 2) Geschwindigkeit aus Distanz/Zeit (zentrale Differenz + Glättung),
        //    falls die Quelle keine liefert.
        if !hasField(samples, \.speed), hasField(samples, \.distance) {
            var speed = [Double](repeating: 0, count: n)
            for i in 0..<n {
                let lo = max(0, i - 1), hi = min(n - 1, i + 1)
                let dt = times[hi] - times[lo]
                if dt > 0, let d0 = samples[lo].distance, let d1 = samples[hi].distance {
                    speed[i] = max(0, (d1 - d0) / dt)
                }
            }
            // GPS-Spitzen (Positionssprünge) vor der Glättung robust entfernen,
            // sonst überleben sie gedämpft und verfälschen u.a. das Ride-Maximum.
            speed = hampelFilter(speed,
                                 halfWindow: options.speedSpikeHalfWindow,
                                 sigma: options.speedSpikeSigma)
            speed = movingAverage(speed, window: options.speedSmoothingWindow)
            for i in 0..<n { samples[i].speed = speed[i] }
        }

        // 3) Steigung aus Höhe & Distanz über ein Fenster (inhärent geglättet),
        //    falls die Quelle keine liefert.
        if !hasField(samples, \.grade), hasField(samples, \.altitude), hasField(samples, \.distance) {
            let w = max(1, options.gradeHalfWindow)
            var lastGrade = 0.0
            for i in 0..<n {
                let lo = max(0, i - w), hi = min(n - 1, i + w)
                guard let e0 = samples[lo].altitude, let e1 = samples[hi].altitude,
                      let d0 = samples[lo].distance, let d1 = samples[hi].distance else {
                    samples[i].grade = lastGrade
                    continue
                }
                let dDist = d1 - d0
                if dDist > options.minHorizontalDelta {
                    let raw = 100 * (e1 - e0) / dDist
                    lastGrade = min(options.maxGrade, max(-options.maxGrade, raw))
                }
                samples[i].grade = lastGrade
            }
        }

        return TelemetryTrack(samples: samples, startDate: track.startDate)
    }

    // MARK: - Helpers

    static func hasField(_ samples: [TelemetrySample], _ keyPath: KeyPath<TelemetrySample, Double?>) -> Bool {
        samples.contains { $0[keyPath: keyPath] != nil }
    }

    static func hasCoordinates(_ samples: [TelemetrySample]) -> Bool {
        samples.contains { $0.coordinate != nil }
    }

    /// Kumulierte Strecke entlang der Koordinaten (Haversine). Punkte ohne
    /// Koordinate erben die bis dahin aufgelaufene Distanz.
    static func cumulativeDistance(_ samples: [TelemetrySample]) -> [Double] {
        var result = [Double](repeating: 0, count: samples.count)
        var cumulative = 0.0
        for i in 1..<samples.count {
            if let a = samples[i - 1].coordinate, let b = samples[i].coordinate {
                cumulative += haversine(a, b)
            }
            result[i] = cumulative
        }
        return result
    }

    /// Großkreis-Distanz zwischen zwei Koordinaten in Metern.
    static func haversine(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let earthRadius = 6_371_000.0
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Hampel-Filter: ersetzt Ausreißer durch den lokalen Median. Für jedes
    /// Sample wird im Fenster (±`halfWindow`) der Median und die robuste Streuung
    /// (MAD·1.4826) bestimmt; weicht das Sample um mehr als `sigma`·Streuung ab,
    /// gilt es als Ausreißer. Konstante/saubere Signale (MAD = 0) bleiben
    /// unverändert — nur echte Spitzen werden geglättet.
    static func hampelFilter(_ values: [Double], halfWindow: Int, sigma: Double) -> [Double] {
        guard halfWindow > 0, values.count > 2 else { return values }
        var out = values
        for i in 0..<values.count {
            let lo = max(0, i - halfWindow), hi = min(values.count - 1, i + halfWindow)
            let window = Array(values[lo...hi]).sorted()
            let median = window[window.count / 2]
            let deviations = window.map { abs($0 - median) }.sorted()
            let mad = deviations[deviations.count / 2]
            let robustSigma = 1.4826 * mad
            if robustSigma > 0, abs(values[i] - median) > sigma * robustSigma {
                out[i] = median
            }
        }
        return out
    }

    /// Zentriert gleitender Mittelwert über `window` Samples (Ränder verkürzt).
    static func movingAverage(_ values: [Double], window: Int) -> [Double] {
        guard window > 1, values.count > 1 else { return values }
        let half = window / 2
        var out = values
        for i in 0..<values.count {
            let lo = max(0, i - half), hi = min(values.count - 1, i + half)
            var sum = 0.0
            for j in lo...hi { sum += values[j] }
            out[i] = sum / Double(hi - lo + 1)
        }
        return out
    }
}
