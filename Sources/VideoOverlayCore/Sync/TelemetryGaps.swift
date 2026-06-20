import Foundation
import CoreLocation

/// Erkennt **Aufnahme-Lücken** in einem `TelemetryTrack` und klassifiziert sie als
/// **Pause** (Fahrer stand — Auto-Pause/manuell) oder **GPS-Dropout** (Fahrer fuhr
/// weiter, GPS fehlte — Tunnel/Wald). Rein/`Foundation`-only und deterministisch
/// testbar (Phase 10.1).
///
/// **Warum nötig:** Garmin Auto-Pause schreibt den Stillstand (0 km/h) gar nicht in
/// die Datei — es entsteht eine Zeitlücke. `TelemetryTrack.sample(at:offset:)` würde
/// linear über die Lücke interpolieren und so eine **Geister-Geschwindigkeit** statt
/// 0 zeigen. Dieser Detektor liefert die Lücken-Intervalle samt Typ; die
/// lücken-bewusste Interpolation (Phase 10.2) und der Auto-Sync (Phase 9.6e) bauen
/// darauf auf. Voller Befund: `docs/TELEMETRY_GAPS.md`.
///
/// **Diskriminator Pause vs. Dropout:** die *implizite Geschwindigkeit* über die
/// Lücke, `dist(before, after) / Δt`. Sie skaliert automatisch mit der Lückenlänge
/// (10 m in 5 s = Pause; 2 km in 154 s = Dropout) — anders als eine feste
/// Meter-Schwelle, die jeden Tunnelabschnitt fälschlich als Stillstand zeigen würde.
public enum TelemetryGaps {

    /// Art einer erkannten Lücke.
    public enum GapKind: Sendable, Equatable {
        /// Fahrer stand still (implizite Geschw. < `maxPauseSpeed`) — an dieser
        /// Lücke gehört speed/cadence/power auf 0 (Phase 10.2).
        case pause
        /// GPS-Ausfall, Fahrer fuhr weiter (implizite Geschw. hoch **oder**
        /// Distanz nicht bestimmbar). Werte halten, **nicht** auf 0 setzen.
        case dropout
    }

    /// Eine erkannte Lücke zwischen zwei aufeinanderfolgenden Samples.
    public struct Gap: Equatable, Sendable {
        /// Track-Zeit-Intervall der Lücke (relativ, `[before.time, after.time]`).
        public var range: ClosedRange<TimeInterval>
        public var kind: GapKind
        /// Letztes Sample **vor** der Lücke.
        public var before: TelemetrySample
        /// Erstes Sample **nach** der Lücke.
        public var after: TelemetrySample
        /// Implizite Geschwindigkeit über die Lücke in m/s (`nil`, wenn die Distanz
        /// mangels Koordinaten/Distanzfeld nicht bestimmbar war → als Dropout
        /// klassifiziert).
        public var impliedSpeed: Double?

        public init(
            range: ClosedRange<TimeInterval>,
            kind: GapKind,
            before: TelemetrySample,
            after: TelemetrySample,
            impliedSpeed: Double?
        ) {
            self.range = range
            self.kind = kind
            self.before = before
            self.after = after
            self.impliedSpeed = impliedSpeed
        }

        /// Dauer der Lücke in Sekunden.
        public var duration: TimeInterval { range.upperBound - range.lowerBound }
    }

    /// Schwellen des Detektors. **Empirisch an echten Clips zu justieren**
    /// (Garmin-Auto-Pause-Schwelle ist konfigurierbar) — siehe
    /// `docs/TELEMETRY_GAPS.md` §7.
    public struct Options: Sendable {
        /// Mindest-Δt zweier Samples, ab der eine „Lücke" vorliegt (Sekunden).
        /// 4 s liegt klar über 1-Hz-Abtastung, unter typischen Ampel-Stopps.
        public var minGap: TimeInterval
        /// Implizite Geschwindigkeit (m/s), **unter** der eine Lücke als Pause gilt
        /// (≈ 5 km/h). Darüber: Dropout.
        ///
        /// **Warum 1,4 und nicht 0,8 (Befund evening-ride, 2026-06-19):** Steht der
        /// Fahrer (z. B. unter Bäumen) still, **driftet die GPS-Position** über die
        /// Lücke trotzdem um einige Meter — eine 7-s-Lücke an einem echten Stopp ergab
        /// `6,5 m → 0,92 m/s` und wurde mit `0,8` fälschlich als Dropout klassifiziert
        /// (Tacho hielt ~7 km/h statt 0). Die echten Stopps der Fixture liegen bei
        /// `0,01…1,16 m/s`, die echten Dropouts (Fahrer fuhr weiter) bei `8,4…12,3 m/s`
        /// — dazwischen klafft eine große Lücke. `1,4 m/s` trennt beide mit Reserve
        /// nach beiden Seiten und ist eine gängige „stehend vs. fahrend"-Schwelle.
        public var maxPauseSpeed: Double
        /// Robustheit gegen Nicht-1-Hz-Quellen: die effektive Lücken-Schwelle ist
        /// `max(minGap, medianFactor × median(Δt))`. So skaliert sie mit der
        /// tatsächlichen Abtastrate, statt 4 s hart anzunehmen.
        public var medianFactor: Double

        public init(minGap: TimeInterval = 4, maxPauseSpeed: Double = 1.4, medianFactor: Double = 5) {
            self.minGap = minGap
            self.maxPauseSpeed = maxPauseSpeed
            self.medianFactor = medianFactor
        }
    }

    /// Erkennt alle Lücken im Track und klassifiziert sie.
    ///
    /// - Returns: zeitlich aufsteigend sortierte Lücken (leer, wenn der Track < 2
    ///   Samples hat oder keine Lücke über der Schwelle liegt).
    public static func gaps(in track: TelemetryTrack, options: Options = .init()) -> [Gap] {
        gaps(in: track.samples, knownPauses: track.knownPauses, options: options)
    }

    /// Erkennt alle Lücken in einer (idealerweise zeitlich aufsteigenden) Sample-Folge.
    ///
    /// Eigenständige Variante für `TelemetryTrack.init`, das seine Lücken bei der
    /// Erzeugung einmalig vorberechnet (die lücken-bewusste Interpolation in
    /// `sample(at:offset:)` greift dann ohne Pro-Frame-Kosten darauf zu).
    ///
    /// **`knownPauses` bevorzugt (Phase 10.3):** Liefert die Quelle explizite
    /// Pausen-Intervalle (FIT-Timer-Events), wird **damit** klassifiziert — eine Lücke
    /// gilt als `.pause`, wenn sie ein bekanntes Pausen-Intervall überlappt, sonst als
    /// `.dropout`. Die implizite-Geschwindigkeit-Heuristik greift **nur**, wenn
    /// `knownPauses == nil` (z. B. GPX). `impliedSpeed` wird zur Diagnose weiterhin
    /// berechnet.
    public static func gaps(
        in samples: [TelemetrySample],
        knownPauses: [ClosedRange<TimeInterval>]? = nil,
        options: Options = .init()
    ) -> [Gap] {
        guard samples.count >= 2 else { return [] }

        let threshold = effectiveMinGap(samples: samples, options: options)

        var result: [Gap] = []
        for i in 1..<samples.count {
            let a = samples[i - 1]
            let b = samples[i]
            let dt = b.time - a.time
            guard dt > threshold else { continue }

            let range = a.time...b.time
            let dist = distance(from: a, to: b)
            let implied = dist.map { $0 / dt }

            let kind: GapKind
            if let knownPauses {
                // FIT-Timer-Events kennen die Pause exakt → keine Heuristik.
                kind = knownPauses.contains { $0.overlaps(range) } ? .pause : .dropout
            } else {
                // Ohne bestimmbare Distanz konservativ als Dropout (nichts nullen).
                kind = (implied.map { $0 < options.maxPauseSpeed } ?? false) ? .pause : .dropout
            }

            result.append(Gap(range: range, kind: kind,
                              before: a, after: b, impliedSpeed: implied))
        }
        return result
    }

    /// Findet die Lücke, in deren Intervall `trackTime` fällt (oder `nil`).
    /// Bequemlichkeit für die lücken-bewusste Interpolation (Phase 10.2).
    public static func gap(containing trackTime: TimeInterval, in gaps: [Gap]) -> Gap? {
        gaps.first { $0.range.contains(trackTime) }
    }

    // MARK: - Intern

    /// Effektive Lücken-Schwelle: `max(minGap, medianFactor × median(Δt))`.
    static func effectiveMinGap(samples: [TelemetrySample], options: Options) -> TimeInterval {
        let deltas = zip(samples, samples.dropFirst())
            .map { $1.time - $0.time }
            .filter { $0 > 0 }
        guard let med = median(deltas) else { return options.minGap }
        return max(options.minGap, options.medianFactor * med)
    }

    /// Zurückgelegte Strecke zwischen zwei Samples in Metern. Bevorzugt
    /// GPS-Koordinaten (Großkreis), fällt sonst auf die Differenz des kumulativen
    /// Distanzfelds zurück; ohne beides `nil` (→ nicht klassifizierbar).
    static func distance(from a: TelemetrySample, to b: TelemetrySample) -> Double? {
        if let ca = a.coordinate, let cb = b.coordinate {
            return TelemetryDerivation.haversine(ca, cb)
        }
        if let da = a.distance, let db = b.distance {
            return abs(db - da)
        }
        return nil
    }

    /// Median einer Werteliste (`nil` bei leer).
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let n = sorted.count
        return n.isMultiple(of: 2)
            ? (sorted[n / 2 - 1] + sorted[n / 2]) / 2
            : sorted[n / 2]
    }
}
