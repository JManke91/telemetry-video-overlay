import Foundation
import CoreLocation

extension TelemetryTrack {
    /// Liefert einen interpolierten `TelemetrySample` für eine Video-Abspielzeit.
    ///
    /// Die Telemetrie-Zeitachse ist relativ zum Aktivitätsstart (`startDate`),
    /// also `samples.first?.time ≈ 0`. Die Video-Abspielzeit ist relativ zum
    /// Videostart (0 = erster Frame). Der `offset` bildet beide aufeinander ab:
    ///
    ///     telemetrieZeit = videoTime + offset
    ///
    /// `offset` ist üblicherweise `VideoSync.totalOffset` (Auto-Abgleich aus
    /// Zeitstempeln + manueller Feinabgleich).
    ///
    /// - Parameters:
    ///   - videoTime: Abspielposition relativ zum Videostart in Sekunden.
    ///   - offset: Sync-Offset in Sekunden (siehe oben).
    ///   - maxGap: Überschreitet der zeitliche Abstand der beiden umgebenden
    ///     Samples diesen Wert (z.B. GPS-Ausfall oder pausierte Aufnahme), wird
    ///     **nicht** interpoliert, sondern auf das zeitlich nähere Sample
    ///     gerundet. Verhindert sinnlose lineare „Geisterfahrten" über Lücken.
    ///     Default 30 s — deutlich über normaler 1-Hz-Abtastung, fängt also nur
    ///     echte Lücken/Pausen ab.
    /// - Returns: Interpolierter Sample (mit `time == videoTime + offset`),
    ///   an den Rändern der zeitlich nächste Endpunkt (geclamped),
    ///   oder `nil`, wenn der Track leer ist.
    public func sample(
        at videoTime: TimeInterval,
        offset: TimeInterval = 0,
        maxGap: TimeInterval = 30
    ) -> TelemetrySample? {
        guard let first = samples.first, let last = samples.last else { return nil }

        let t = videoTime + offset

        // Außerhalb des Tracks → Endpunkte halten.
        if t <= first.time { return first }
        if t >= last.time { return last }

        // Bracket [lo, hi]: hi = erstes Sample mit time >= t.
        let hi = lowerBound(forTime: t)
        let lo = hi - 1
        let a = samples[lo]
        let b = samples[hi]

        let span = b.time - a.time
        guard span > 0 else { return a }

        // Lücke: nicht interpolieren, näheres Sample nehmen.
        if span > maxGap {
            return (t - a.time) <= (b.time - t) ? a : b
        }

        let fraction = (t - a.time) / span
        return Self.interpolated(a, b, fraction: fraction, time: t)
    }

    /// Anteil (0…1) der Videodauer, der bei gegebenem `offset` tatsächlich von
    /// echter Telemetrie abgedeckt wird.
    ///
    /// Außerhalb des Tracks hält `sample(at:offset:)` stillschweigend die
    /// Endpunkte — ein eingefrorenes Overlay, das ein Sync-/Datei-Problem
    /// verschleiert. Mit dieser Kennzahl kann die UI warnen, wenn Video und
    /// Telemetrie kaum oder gar nicht überlappen.
    ///
    /// - Parameters:
    ///   - duration: Videodauer in Sekunden.
    ///   - offset: Sync-Offset (`telemetrieZeit = videoTime + offset`).
    /// - Returns: `1` = Telemetrie deckt das ganze Video ab, `0` = keine
    ///   Überlappung. `1` auch, wenn keine sinnvolle Berechnung möglich ist
    ///   (leerer Track / Dauer 0 → keine Warnung erzwingen).
    public func coverage(ofVideoDuration duration: TimeInterval, offset: TimeInterval) -> Double {
        guard duration > 0,
              let first = samples.first,
              let last = samples.last,
              last.time > first.time else { return 1 }

        // Auf der Telemetrie-Zeitachse läuft das Video von `offset` bis
        // `offset + duration`. Schneide das mit dem Track-Intervall.
        let videoStart = offset
        let videoEnd = offset + duration
        let overlap = min(videoEnd, last.time) - max(videoStart, first.time)
        return min(max(overlap, 0) / duration, 1)
    }

    /// Index des ersten Samples mit `time >= t`. Erwartet
    /// `first.time < t < last.time` (Ränder werden vom Aufrufer abgefangen).
    private func lowerBound(forTime t: TimeInterval) -> Int {
        var lo = 0
        var hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time < t {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    /// Lineare Interpolation zweier Samples. Optionale Felder werden nur
    /// interpoliert, wenn beide Seiten einen Wert haben; sonst wird der
    /// vorhandene Wert übernommen (siehe `Self.lerp`).
    static func interpolated(
        _ a: TelemetrySample,
        _ b: TelemetrySample,
        fraction f: Double,
        time t: TimeInterval
    ) -> TelemetrySample {
        TelemetrySample(
            time: t,
            coordinate: lerp(a.coordinate, b.coordinate, f),
            altitude: lerp(a.altitude, b.altitude, f),
            speed: lerp(a.speed, b.speed, f),
            distance: lerp(a.distance, b.distance, f),
            grade: lerp(a.grade, b.grade, f),
            heartRate: lerp(a.heartRate, b.heartRate, f),
            power: lerp(a.power, b.power, f),
            cadence: lerp(a.cadence, b.cadence, f)
        )
    }

    /// Lineare Interpolation zweier optionaler Werte. Fehlt eine Seite, wird die
    /// vorhandene übernommen; fehlen beide, bleibt das Ergebnis `nil`.
    static func lerp(_ a: Double?, _ b: Double?, _ f: Double) -> Double? {
        switch (a, b) {
        case let (a?, b?): return a + (b - a) * f
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    /// Lineare Interpolation zweier optionaler Koordinaten (lat/lon getrennt).
    /// Für die kurzen Abstände zwischen Telemetrie-Samples ausreichend genau.
    static func lerp(
        _ a: CLLocationCoordinate2D?,
        _ b: CLLocationCoordinate2D?,
        _ f: Double
    ) -> CLLocationCoordinate2D? {
        switch (a, b) {
        case let (a?, b?):
            return CLLocationCoordinate2D(
                latitude: a.latitude + (b.latitude - a.latitude) * f,
                longitude: a.longitude + (b.longitude - a.longitude) * f
            )
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }
}
