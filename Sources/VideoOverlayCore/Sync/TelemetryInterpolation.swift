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
    /// - Returns: Interpolierter Sample (mit `time == videoTime + offset`),
    ///   an den Rändern der zeitlich nächste Endpunkt (geclamped),
    ///   oder `nil`, wenn der Track leer ist.
    ///
    /// **Lücken-bewusst (Phase 10.2):** Fällt die Abfragezeit in eine vom Detektor
    /// (`TelemetryGaps`, vorberechnet in `gaps`) erkannte Aufnahme-Lücke, wird
    /// **nicht** linear interpoliert (das ergäbe eine Geister-Geschwindigkeit über
    /// einen Stillstand/Dropout):
    /// - **`.pause`** → synthetisiertes **Stand-Sample**: speed/cadence/power = 0;
    ///   Position/Distanz/Höhe/Grade auf `before` eingefroren; HR linear `before↔after`
    ///   überbrückt. (Behebt den sichtbaren Tacho-Fehler am gefilmten Stopp.)
    /// - **`.dropout`** → das zeitlich nähere reale Sample **halten** (kein erfundener
    ///   Wert über den GPS-Ausfall).
    /// Die Korrektur entsteht rein beim Lesen; `samples` bleibt unangetastet.
    public func sample(
        at videoTime: TimeInterval,
        offset: TimeInterval = 0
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

        let fraction = (t - a.time) / span

        // Lücken-bewusst: nur im echten Inneren des Brackets (an den Sample-Zeiten
        // selbst liefern wir den realen Messwert, nicht das Synthetikum).
        if fraction > 0, fraction < 1,
           let gap = TelemetryGaps.gap(containing: t, in: gaps) {
            switch gap.kind {
            case .pause:
                return Self.standstillSample(in: gap, at: t)
            case .dropout:
                return fraction <= 0.5 ? a : b
            }
        }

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
            cadence: lerp(a.cadence, b.cadence, f),
            temperature: lerp(a.temperature, b.temperature, f),
            windSpeed: lerp(a.windSpeed, b.windSpeed, f),
            windBearing: lerpAngle(a.windBearing, b.windBearing, f),
            windGust: lerp(a.windGust, b.windGust, f)
        )
    }

    /// Synthetisiertes **Stand-Sample** für eine Abfragezeit innerhalb einer
    /// `.pause`-Lücke: die **Raten** (speed/cadence/power) auf 0, die **kumulativen**
    /// Felder (Position/Distanz/Höhe/Grade) auf den Stand **vor** der Pause
    /// eingefroren, die Herzfrequenz linear über die Lücke überbrückt (sinkt im Stand
    /// realistisch — vertretbare Näherung, vgl. `docs/TELEMETRY_GAPS.md` §5).
    static func standstillSample(in gap: TelemetryGaps.Gap, at t: TimeInterval) -> TelemetrySample {
        let a = gap.before
        let b = gap.after
        let span = b.time - a.time
        let f = span > 0 ? (t - a.time) / span : 0
        return TelemetrySample(
            time: t,
            coordinate: a.coordinate,
            altitude: a.altitude,
            speed: 0,
            distance: a.distance,
            grade: a.grade,
            heartRate: lerp(a.heartRate, b.heartRate, f),
            power: 0,
            cadence: 0,
            temperature: lerp(a.temperature, b.temperature, f),
            windSpeed: lerp(a.windSpeed, b.windSpeed, f),
            windBearing: lerpAngle(a.windBearing, b.windBearing, f),
            windGust: lerp(a.windGust, b.windGust, f)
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

    /// Interpolation zweier optionaler **Winkel** (Grad) auf dem kürzesten Bogen,
    /// damit z.B. 350°→10° über 0° (Δ +20°) statt rückwärts über 180° gemittelt
    /// wird. Fehlt eine Seite, wird die vorhandene übernommen.
    static func lerpAngle(_ a: Double?, _ b: Double?, _ f: Double) -> Double? {
        switch (a, b) {
        case let (a?, b?):
            var delta = (b - a).truncatingRemainder(dividingBy: 360)
            if delta > 180 { delta -= 360 }
            if delta < -180 { delta += 360 }
            let r = (a + delta * f).truncatingRemainder(dividingBy: 360)
            return r < 0 ? r + 360 : r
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
