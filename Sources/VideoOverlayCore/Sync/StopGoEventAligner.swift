import Foundation

/// **Phase 9.6e — Stop→Losfahren-Event-Aligner (eigenständiger Tier-2-Schätzer).**
///
/// Diskretes-**Event**-Matching statt Vollwellen-Korrelation: der visuelle
/// **Bewegungsbeginn** (Flow-Magnitude überschreitet eine Schwelle nach einem
/// Ruhe-Plateau) wird auf das **GPS-Departure** (Stillstand→Fahrt der Telemetrie)
/// ausgerichtet. Der Offset ist dann
///
///     offset = t_GPS_departure − t_video_motion        (telemetrieZeit = videoTime + offset)
///
/// **Warum eigenständig (nicht bloß ein Korrelations-Seed):** Ein Stopp→Anfahr-
/// Ereignis ist das **best-synchronisierbare** Signal überhaupt (vgl. AUTOSYNC §8;
/// Driving-Data-Event-Sync, arXiv 1510.06113). Genau dieses Ereignis verwischt die
/// Wellenform-Kreuzkorrelation aber, weil ihr Schmalband-Bandpass + z-Normierung
/// die markante Anfahr-Rampe gerade zu Rauschen glätten (`evening-ride`-Befund,
/// AUTOSYNC §8.6). Daher als getrennter Schätzer, der **Offset *und* Konfidenz**
/// liefert — eine Stimme für die Fusion (9.7), neben dem Tier-0-Zeitstempel und dem
/// Einzelpunkt-Anker (`SinglePointAnchor`, 9.5b).
///
/// **Ehrliche Konfidenz.** Sie ist das Produkt aus
/// - **Plateau-Schärfe** (liegt das Ruhe-Plateau klar unter der Schwelle?),
/// - **Rampen-Schärfe** (steigt die Bewegung danach steil an?),
/// - **Departure-Präzision** (`spanFactor`: ein **Speed-Nulldurchgang** ist scharf,
///   eine **Auto-Pause-Lücke** trägt Hysterese-Unschärfe — Garmin schreibt den
///   Stillstand nicht, das Lücken-Ende fällt selten exakt auf den physischen Start),
/// - **Eindeutigkeit** (mehrere fast gleich gute Departures dämpfen die Konfidenz).
///
/// **Greift nur, wenn der Clip ein solches Event enthält** (Ruhe-Plateau + Anfahr-
/// Rampe im Video **und** mindestens ein GPS-Departure) — sonst `nil` (keine Stimme).
///
/// Rein/`Foundation`-only und deterministisch → unit-testbar (die Frame-Analyse, die
/// das Flow-Magnitude-Signal liefert, liegt in `VideoMotionAnalyzer`, App-Schicht).
public enum StopGoEventAligner {

    public struct Options: Sendable {
        // MARK: Video-Bewegungsbeginn

        /// Quantil für das **Ruhe-Niveau** der Flow-Magnitude (robust gegen
        /// Kamera-Wackeln/Rauschen im Stillstand).
        public var restQuantile: Double
        /// Quantil für das **Bewegungs-Niveau** (Spitzenwert der Magnitude im Clip).
        public var peakQuantile: Double
        /// Mindest-Dynamikumfang `peak − rest` der Magnitude, damit überhaupt ein
        /// Ereignis vorliegt — flaches Signal (Konstantfahrt/Dauerstand) ⇒ `nil`.
        public var minDynamicRange: Double
        /// Anteil von `rest → peak`, ab dem die Magnitude als „in Bewegung" gilt
        /// (die Auslöse-Schwelle des Bewegungsbeginns).
        public var riseFraction: Double
        /// Anteil von `rest → peak`, den die Rampe **erreichen** muss, damit ein
        /// Schwellenübertritt als echter Bewegungsbeginn zählt (statt eines
        /// kurzen Rauschpeaks).
        public var highFraction: Double
        /// Mindestdauer des Ruhe-Plateaus **vor** dem Bewegungsbeginn (Sekunden) —
        /// erst dann ist es ein echter, eingefangener Stopp.
        public var minRestDuration: TimeInterval
        /// Zeitfenster (Sekunden) nach dem Schwellenübertritt, in dem das
        /// Bewegungs-Niveau erreicht werden muss; zugleich der Maßstab der
        /// Rampen-Schärfe (kürzere Anstiegszeit ⇒ schärfer).
        public var rampScale: TimeInterval

        // MARK: GPS-Departure

        /// Geschwindigkeit (m/s), **unter** der die Telemetrie als „steht" gilt.
        public var stopSpeed: Double
        /// Geschwindigkeit (m/s), **über** der sie als „fährt" gilt (Hysterese gegen
        /// Zappeln im Grenzbereich).
        public var goSpeed: Double
        /// Departure-Unschärfe (Sekunden) einer **Auto-Pause-Lücke** — die Hysterese,
        /// mit der das Lücken-Ende vom physischen Anfahren abweicht. Geht als `span`
        /// in die Konfidenz ein.
        public var pauseHysteresis: TimeInterval

        // MARK: Matching / Konfidenz

        /// **Systematischer GPS-Speed-Nachlauf** (Sekunden): die GPS-Geschwindigkeit
        /// hinkt dem visuellen Anfahren in der Praxis oft 2–3 s nach (Doppler-Filter/
        /// Glättung). Wird vom Offset abgezogen. Default `0` (konservativ, die
        /// Rest-Unschärfe trägt `span`); Fusion/Aufrufer dürfen 2–3 s setzen.
        public var gpsSpeedLag: TimeInterval
        /// Skalierung der Departure-Unschärfe (Sekunden), bei der `spanFactor` auf 0
        /// fällt.
        public var spanScale: TimeInterval
        /// Skalierung der Eindeutigkeit (Sekunden): liegen zwei Departure-Kandidaten
        /// (gemessen am Abstand zum `prior`) näher als das beieinander, sinkt der
        /// Eindeutigkeits-Faktor.
        public var ambiguityScale: TimeInterval
        /// Maximale Abweichung des Offsets vom `prior` (Sekunden), jenseits derer ein
        /// Departure **nicht** als Kandidat gilt (fremdes Ereignis im langen Track).
        /// Default großzügig — das 9.6f-Suchfenster engt in der Praxis enger ein.
        public var maxDeviation: TimeInterval

        public init(
            restQuantile: Double = 0.15,
            peakQuantile: Double = 0.9,
            minDynamicRange: Double = 1e-6,
            riseFraction: Double = 0.25,
            highFraction: Double = 0.6,
            minRestDuration: TimeInterval = 0.5,
            rampScale: TimeInterval = 3,
            stopSpeed: Double = 0.8,
            goSpeed: Double = 1.4,
            pauseHysteresis: TimeInterval = 3,
            gpsSpeedLag: TimeInterval = 0,
            spanScale: TimeInterval = 8,
            ambiguityScale: TimeInterval = 12,
            maxDeviation: TimeInterval = 600
        ) {
            self.restQuantile = restQuantile
            self.peakQuantile = peakQuantile
            self.minDynamicRange = minDynamicRange
            self.riseFraction = riseFraction
            self.highFraction = highFraction
            self.minRestDuration = minRestDuration
            self.rampScale = rampScale
            self.stopSpeed = stopSpeed
            self.goSpeed = goSpeed
            self.pauseHysteresis = pauseHysteresis
            self.gpsSpeedLag = gpsSpeedLag
            self.spanScale = spanScale
            self.ambiguityScale = ambiguityScale
            self.maxDeviation = maxDeviation
        }
    }

    /// Eine Offset-Schätzung des Stop→Go-Aligners samt Diagnose.
    public struct Estimate: Equatable, Sendable {
        /// **Absoluter** Versatz (`telemetrieZeit = videoTime + offset`), direkt als
        /// `VideoSync`-Basis / Slider-Snap bzw. Fusions-Stimme (9.7) verwendbar.
        public var offset: TimeInterval
        /// Konfidenz 0…1 (Plateau-Schärfe · Rampen-Schärfe · Departure-Präzision ·
        /// Eindeutigkeit).
        public var confidence: Double
        /// **Clip-Zeit** des erkannten visuellen Bewegungsbeginns (Sekunden).
        public var videoMotionStart: TimeInterval
        /// **Track-Zeit** des gematchten GPS-Departures (Sekunden).
        public var gpsDeparture: TimeInterval
        /// Departure-Unschärfe (Sekunden) = die *ehrliche* Offset-Unsicherheit dieses
        /// Ankers (Speed-Nulldurchgang scharf, Auto-Pause-Lücke unscharf).
        public var span: TimeInterval
        /// Ob das gematchte Departure aus einer Auto-Pause-**Lücke** stammt
        /// (`true`, unscharf) oder einem **Speed-Nulldurchgang** (`false`, scharf).
        public var fromPauseGap: Bool
        /// Anzahl betrachteter GPS-Departure-Kandidaten (>1 ⇒ Mehrdeutigkeit).
        public var departureCount: Int

        public init(
            offset: TimeInterval,
            confidence: Double,
            videoMotionStart: TimeInterval,
            gpsDeparture: TimeInterval,
            span: TimeInterval,
            fromPauseGap: Bool,
            departureCount: Int
        ) {
            self.offset = offset
            self.confidence = confidence
            self.videoMotionStart = videoMotionStart
            self.gpsDeparture = gpsDeparture
            self.span = span
            self.fromPauseGap = fromPauseGap
            self.departureCount = departureCount
        }
    }

    /// Schätzt den Offset-Kandidaten aus dem visuellen Bewegungsbeginn und dem
    /// GPS-Departure.
    ///
    /// - Parameters:
    ///   - videoMotion: das **Flow-Magnitude**-Signal des Clips
    ///     (`VideoMotionChannel.motionMagnitude`-Probe; relative, 0-normierte
    ///     Zeitachse, `startTime` = Clip-Zeit des ersten Frames).
    ///   - track: externe/eingebettete Telemetrie (liefert Speed-Departures und
    ///     erkannte Pausen-Lücken).
    ///   - prior: Tier-0/1-Zeitstempel-Offset zur Disambiguierung (welches Departure
    ///     im langen Track gemeint ist) und als Plausibilitäts-Fenster.
    /// - Returns: die Schätzung oder `nil`, wenn das Video keinen Bewegungsbeginn nach
    ///   einem Ruhe-Plateau zeigt, die Telemetrie kein Departure enthält, oder kein
    ///   Departure innerhalb `maxDeviation` um den Prior liegt.
    public static func estimate(
        videoMotion: MotionSignal,
        track: TelemetryTrack,
        prior: TimeInterval,
        options: Options = .init()
    ) -> Estimate? {
        guard let motion = videoMotionStart(in: videoMotion, options: options) else { return nil }
        let departures = gpsDepartures(in: track, options: options)
        guard !departures.isEmpty else { return nil }

        let absoluteMotionStart = videoMotion.startTime + motion.t

        // Offset je Departure (mit GPS-Nachlauf-Korrektur). Auf Kandidaten im
        // Plausibilitäts-Fenster um den Prior beschränken.
        struct Candidate { var departure: Departure; var offset: TimeInterval; var gap: TimeInterval }
        let candidates: [Candidate] = departures.compactMap { dep in
            let offset = dep.time - options.gpsSpeedLag - absoluteMotionStart
            let gap = abs(offset - prior)
            guard gap <= options.maxDeviation else { return nil }
            return Candidate(departure: dep, offset: offset, gap: gap)
        }
        guard !candidates.isEmpty else { return nil }

        // Das dem Prior nächste Departure gewinnt (Schleifen-/Mehrfach-Stopp-Auflösung).
        let sorted = candidates.sorted { $0.gap < $1.gap }
        let chosen = sorted[0]

        // Konfidenz: alle Faktoren müssen gut sein (Produkt).
        let spanFactor = clamp01(1 - chosen.departure.span / options.spanScale)
        var ambiguityFactor = 1.0
        if sorted.count >= 2 {
            let separation = sorted[1].gap - sorted[0].gap // ≥ 0
            ambiguityFactor = 0.4 + 0.6 * clamp01(separation / options.ambiguityScale)
        }
        let confidence = motion.plateauFactor * motion.rampFactor * spanFactor * ambiguityFactor

        return Estimate(
            offset: chosen.offset,
            confidence: confidence,
            videoMotionStart: absoluteMotionStart,
            gpsDeparture: chosen.departure.time,
            span: chosen.departure.span,
            fromPauseGap: chosen.departure.fromPauseGap,
            departureCount: candidates.count
        )
    }

    // MARK: - Video-Bewegungsbeginn

    /// Ergebnis der Bewegungsbeginn-Erkennung: relative Clip-Zeit der Anfahr-Flanke
    /// plus die beiden Schärfe-Faktoren der Konfidenz.
    struct MotionOnset { var t: TimeInterval; var plateauFactor: Double; var rampFactor: Double }

    /// Findet den ersten **echten** Bewegungsbeginn (Schwellenübertritt nach einem
    /// hinreichend langen Ruhe-Plateau, der das Bewegungs-Niveau auch erreicht).
    /// `nil`, wenn das Signal flach ist, bereits in Bewegung startet oder kein
    /// solcher Übertritt existiert.
    static func videoMotionStart(in signal: MotionSignal, options: Options) -> MotionOnset? {
        let points = signal.points
        guard points.count >= 4 else { return nil }

        let values = points.map(\.value)
        let rest = quantile(values, options.restQuantile)
        let peak = quantile(values, options.peakQuantile)
        let dynamicRange = peak - rest
        guard dynamicRange > options.minDynamicRange else { return nil }

        let threshold = rest + options.riseFraction * dynamicRange
        let highLevel = rest + options.highFraction * dynamicRange

        // Der Clip muss in Ruhe beginnen — sonst ist der Stopp nicht eingefangen.
        guard points[0].value <= threshold else { return nil }

        var restRunStart = points[0].t
        var inRest = true
        for i in 1..<points.count {
            let p = points[i]
            if p.value <= threshold {
                if !inRest { restRunStart = p.t; inRest = true }
                continue
            }
            // Aufwärts-Übertritt der Schwelle.
            let prev = points[i - 1]
            let restDuration = prev.t - restRunStart
            if inRest && restDuration >= options.minRestDuration {
                // Echte Rampe? Das Bewegungs-Niveau muss innerhalb `rampScale` erreicht werden.
                let limit = p.t + options.rampScale
                if let high = points[i...].first(where: { $0.t <= limit && $0.value >= highLevel }) {
                    let tCross = interpolatedTime(prev.t, prev.value, p.t, p.value, level: threshold)
                    // Plateau-Schärfe: wie tief lag das Ruhe-Plateau unter der Schwelle?
                    let restPoints = points.filter { $0.t >= restRunStart && $0.t <= prev.t }
                    let plateauMean = mean(restPoints.map(\.value)) ?? rest
                    let plateauFactor = clamp01((threshold - plateauMean) / (threshold - rest))
                    // Rampen-Schärfe: wie schnell vom Schwellen- zum Bewegungs-Niveau?
                    let riseTime = max(0, high.t - tCross)
                    let rampFactor = clamp01(1 - riseTime / options.rampScale)
                    return MotionOnset(t: tCross, plateauFactor: plateauFactor, rampFactor: rampFactor)
                }
            }
            inRest = false
        }
        return nil
    }

    // MARK: - GPS-Departure

    /// Ein Stillstand→Fahrt-Übergang der Telemetrie (Track-Zeit) samt Unschärfe.
    struct Departure { var time: TimeInterval; var span: TimeInterval; var fromPauseGap: Bool }

    /// Sammelt alle GPS-Departures: aus **Auto-Pause-Lücken** (Lücken-Ende, unscharf)
    /// und aus **Speed-Nulldurchgängen** der Samples (scharf). Lückenüberspannende
    /// Speed-Übergänge werden übersprungen (die Lücke liefert dort bereits ihr
    /// Departure → keine Doppelzählung).
    static func gpsDepartures(in track: TelemetryTrack, options: Options) -> [Departure] {
        var result: [Departure] = []

        // 1) Auto-Pause-Lücken: das Anfahren liegt am Lücken-Ende (erstes Sample danach).
        for gap in track.gaps where gap.kind == .pause {
            result.append(Departure(time: gap.range.upperBound, span: options.pauseHysteresis, fromPauseGap: true))
        }

        // 2) Speed-Nulldurchgänge (Hysterese stop↔go) innerhalb zusammenhängender Samples.
        let speedPts = track.samples.compactMap { s -> (t: TimeInterval, v: Double)? in
            guard let v = s.speed else { return nil }
            return (s.time, v)
        }
        guard speedPts.count >= 2 else { return result }

        var stopped = speedPts[0].v <= options.stopSpeed
        for i in 1..<speedPts.count {
            let a = speedPts[i - 1], b = speedPts[i]
            if b.v <= options.stopSpeed { stopped = true; continue }
            guard b.v >= options.goSpeed else { continue } // Hysterese-Band: Zustand halten
            defer { stopped = false }
            guard stopped else { continue }
            // Lückenüberspannenden Übergang der Lücke überlassen.
            if track.gaps.contains(where: { $0.kind == .pause && $0.range.overlaps(a.t...b.t) }) { continue }
            let t = interpolatedTime(a.t, a.v, b.t, b.v, level: options.goSpeed)
            result.append(Departure(time: t, span: max(0, b.t - a.t), fromPauseGap: false))
        }
        return result
    }

    // MARK: - Numerik

    /// Lineare Interpolation der Zeit, bei der der Wert `level` zwischen `(t0, v0)`
    /// und `(t1, v1)` durchschritten wird (Fallback `t1` bei flacher Kante).
    static func interpolatedTime(_ t0: Double, _ v0: Double, _ t1: Double, _ v1: Double, level: Double) -> Double {
        let dv = v1 - v0
        guard abs(dv) > 1e-12 else { return t1 }
        let f = min(max((level - v0) / dv, 0), 1)
        return t0 + f * (t1 - t0)
    }

    /// Lineares Quantil (`q` in 0…1) einer Werteliste.
    static func quantile(_ values: [Double], _ q: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        guard sorted.count > 1 else { return sorted[0] }
        let pos = min(max(q, 0), 1) * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down))
        let hi = min(lo + 1, sorted.count - 1)
        return sorted[lo] + (pos - Double(lo)) * (sorted[hi] - sorted[lo])
    }

    static func mean(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

private func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }
