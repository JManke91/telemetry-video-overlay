import Foundation

extension WeatherTimeline {
    /// Reichert jeden Sample eines Tracks mit Wind (und – falls die Datei selbst
    /// keine führt – Temperatur) aus dieser Timeline an.
    ///
    /// Die Telemetrie-Zeitachse ist relativ zum Aktivitätsstart; der absolute
    /// Zeitpunkt eines Samples ist `track.startDate + sample.time`. Für ihn wird das
    /// (stündlich aufgelöste) Wetter linear interpoliert und auf die Wind-Felder
    /// gelegt. **Vorhandene Datei-Temperatur** (GPX `atemp` / FIT-Record) bleibt
    /// erhalten — die API-Temperatur füllt nur Lücken (`atempPrefersFile`).
    ///
    /// Nicht-destruktiv: liefert eine neue `TelemetryTrack`-Kopie; `knownPauses`
    /// und Start bleiben erhalten (Lücken werden über den neuen Sample-Satz neu
    /// erkannt, identisch zu vorher, da nur Zusatzfelder gesetzt werden).
    public func merged(into track: TelemetryTrack) -> TelemetryTrack {
        guard !isEmpty else { return track }
        let start = track.startDate

        let enriched = track.samples.map { sample -> TelemetrySample in
            let absolute = start.addingTimeInterval(sample.time)
            guard let w = self.sample(at: absolute) else { return sample }
            var copy = sample
            copy.windSpeed = w.windSpeed
            copy.windBearing = w.windBearing
            copy.windGust = w.windGust
            // Datei-Temperatur hat Vorrang; API füllt nur, wenn die Datei keine hat.
            if copy.temperature == nil { copy.temperature = w.temperature }
            return copy
        }

        return TelemetryTrack(
            samples: enriched,
            startDate: start,
            knownPauses: track.knownPauses
        )
    }
}
