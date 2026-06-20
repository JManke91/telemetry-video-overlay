import Foundation

/// Schätzt den Zeitversatz zwischen zwei Bewegungssignalen rein aus ihren Daten —
/// **ohne Geräte-Uhren** (Phase 9, Tier 2 / Kern).
///
/// Verfahren (Standardrezept der Sensor-Sync-Literatur, vgl. `docs/AUTOSYNC.md`):
/// Resampling auf ein gemeinsames Gitter → Detrend/Bandpass → z-Normalisierung →
/// normalisierte Kreuzkorrelation über einen Lag-Bereich → parabolische
/// Sub-Sample-Verfeinerung → Konfidenz aus Peak-Höhe und Peak-to-Sidelobe-Ratio.
///
/// Rein/`Foundation`-only und deterministisch → voll unit-testbar.
public enum SignalCrossCorrelator {

    public struct Options: Sendable {
        /// Gemeinsame Abtastrate (Hz). 10 Hz reicht für sub-frame-Genauigkeit bei
        /// 30 fps und hält die Korrelation klein. (GPS-Fall: 4–10 Hz genügt — das
        /// Resampling dient nur der Sub-Sample-Lag-Auflösung, nicht neuer Information,
        /// da die 1-Hz-GPS-Dynamik bei ≤0,5 Hz Nyquist liegt.)
        public var sampleRate: Double
        /// Halber Lag-Suchbereich (Sekunden) um den Startwert (`±maxLag`).
        public var maxLag: TimeInterval
        /// Mitte des Lag-Suchbereichs (Sekunden) — der **Tier-0/1-Startwert**
        /// (Zeitstempel-/GPS-UTC-Offset). Gesucht wird `lagCenter ± maxLag`. So
        /// findet ein kurzer Clip auch seine Stelle in einem langen Track, statt
        /// blind den Track-Anfang zu durchsuchen. Default 0 (= reine Signal-Suche).
        public var lagCenter: TimeInterval
        /// Untere Bandpass-Eckfrequenz (Hz) — entfernt langsame Drift/Offset.
        public var lowCutHz: Double
        /// Obere Bandpass-Eckfrequenz (Hz) — glättet hochfrequentes Rauschen.
        public var highCutHz: Double
        /// Bandpass an/aus (aus = nur Detrend über z-Norm).
        public var bandpass: Bool
        /// Minimale Überlappung (Sekunden), darunter kein verlässliches Ergebnis.
        public var minOverlap: TimeInterval

        /// Defaults sind auf die **GPS-Dynamik** (Tier 2) abgestimmt (Phase 9.6b,
        /// AUTOSYNC §8.4): 1-Hz-GPS hat **Nyquist 0,5 Hz**; die korrelierbare Fahr-
        /// dynamik (An-/Abbremsen, Kurven) liegt bei ~0,02–0,4 Hz. Der alte
        /// 0,1-Hz-Hochpass entfernte gerade die langsame Anfahr-Rampe (der schärfste
        /// Sync-Event im `evening-ride`-Fixture); 2,0 Hz lag weit über Nyquist und
        /// ließ nur Rauschen durch. **0,02 Hz Hochpass** (Drift/DC raus, ~50-s-Trend
        /// bleibt erhalten) … **0,4 Hz Tiefpass** (knapp unter Nyquist, erhält
        /// Brems-/Kurven-Events). Das alte 0,1–2,0 Hz ist nur für High-Rate-IMU
        /// (Phase 9.4) sinnvoll.
        public init(
            sampleRate: Double = 10,
            maxLag: TimeInterval = 120,
            lagCenter: TimeInterval = 0,
            lowCutHz: Double = 0.02,
            highCutHz: Double = 0.4,
            bandpass: Bool = true,
            minOverlap: TimeInterval = 5
        ) {
            self.sampleRate = sampleRate
            self.maxLag = maxLag
            self.lagCenter = lagCenter
            self.lowCutHz = lowCutHz
            self.highCutHz = highCutHz
            self.bandpass = bandpass
            self.minOverlap = minOverlap
        }
    }

    /// Ergebnis einer Kreuzkorrelations-Schätzung.
    public struct Result: Equatable, Sendable {
        /// Geschätzter Versatz in Sekunden mit der Konvention
        /// `referenzZeit = probeZeit + offset` (analog `telemetrieZeit =
        /// videoTime + offset`).
        public var offset: TimeInterval
        /// Kombinierte Konfidenz 0…1 (Peak-Höhe × Peak-to-Sidelobe-Faktor).
        public var confidence: Double
        /// Normalisierter Peak-Korrelationswert (-1…1).
        public var peak: Double
        /// Peak-to-Sidelobe-Ratio in Standardabweichungen.
        public var psr: Double

        public init(offset: TimeInterval, confidence: Double, peak: Double, psr: Double) {
            self.offset = offset
            self.confidence = confidence
            self.peak = peak
            self.psr = psr
        }
    }

    /// Schätzt den Offset, bei dem das Referenzsignal (z. B. Telemetrie) am besten
    /// auf das Probe-Signal (z. B. Video) passt.
    ///
    /// Ein positiver Offset bedeutet, dass ein Ereignis in der **Referenz** zu
    /// einer höheren Zeit liegt als im **Probe**-Signal — exakt die Semantik von
    /// `TelemetryTrack.sample(at:offset:)` (`referenzZeit = probeZeit + offset`).
    ///
    /// - Returns: `nil`, wenn die Signale zu kurz sind oder die Überlappung im
    ///   Lag-Bereich `minOverlap` unterschreitet.
    public static func estimateOffset(
        reference: MotionSignal,
        probe: MotionSignal,
        options: Options = .init()
    ) -> Result? {
        let fs = options.sampleRate
        guard fs > 0,
              reference.points.count >= 2,
              probe.points.count >= 2 else { return nil }

        let dt = 1.0 / fs

        // 1) Resampling beider Signale auf das gemeinsame Gitter (Index n → t = n·dt,
        //    jeweils ab ihrem eigenen 0).
        var ref = resample(reference, dt: dt)
        var prb = resample(probe, dt: dt)
        guard ref.count >= 2, prb.count >= 2 else { return nil }

        // 2) Detrend/Bandpass.
        if options.bandpass {
            ref = bandpass(ref, fs: fs, lowCut: options.lowCutHz, highCut: options.highCutHz)
            prb = bandpass(prb, fs: fs, lowCut: options.lowCutHz, highCut: options.highCutHz)
        }

        // 3) z-Normalisierung → skaleninvariant.
        guard let refZ = zNormalized(ref), let prbZ = zNormalized(prb) else { return nil }

        // 4) Normalisierte Kreuzkorrelation über den Lag-Bereich, zentriert auf
        //    den Tier-0/1-Startwert (`lagCenter`).
        let maxLagSamples = Int((options.maxLag * fs).rounded())
        let centerSamples = Int((options.lagCenter * fs).rounded())
        let minOverlapSamples = max(2, Int((options.minOverlap * fs).rounded()))

        var bestLag = centerSamples
        var bestCorr = -Double.infinity
        var correlogram: [(lag: Int, corr: Double)] = []

        for lag in (centerSamples - maxLagSamples)...(centerSamples + maxLagSamples) {
            guard let corr = normalizedCorrelation(refZ, prbZ, lag: lag, minOverlap: minOverlapSamples) else { continue }
            correlogram.append((lag, corr))
            if corr > bestCorr {
                bestCorr = corr
                bestLag = lag
            }
        }

        guard !correlogram.isEmpty, bestCorr.isFinite else { return nil }

        // 5) Parabolische Sub-Sample-Verfeinerung um den Peak.
        let refined = parabolicRefine(correlogram, peakLag: bestLag)
        let offset = refined * dt

        // 6) Konfidenz aus Peak-Höhe + Peak-to-Sidelobe-Ratio.
        let psr = peakToSidelobeRatio(correlogram, peakLag: bestLag, fs: fs)
        let confidence = combinedConfidence(peak: bestCorr, psr: psr)

        return Result(offset: offset, confidence: confidence, peak: bestCorr, psr: psr)
    }

    // MARK: - Mehrfenster-Konsens + Gates (Phase 9.6c)

    /// Parameter des Mehrfenster-Konsens (AUTOSYNC §8.4, Phase 9.6c).
    public struct Windowing: Sendable {
        /// Fensterlängen (Sekunden), über die je ein Einzel-Lag geschätzt wird.
        /// Nur Längen mit `minWindow < w < maxWindowFraction · Probe-Dauer` werden
        /// benutzt; ist keine gültig, fällt der Konsens auf **ein** Fenster über die
        /// volle Probe zurück (= Einzelfenster-Verhalten).
        public var windowLengths: [TimeInterval]
        /// Schrittweite (Sekunden), mit der jedes Fenster über die Probe geschoben wird.
        public var step: TimeInterval
        /// Minimale Fensterlänge (Sekunden), darunter trägt ein Fenster keine Form.
        public var minWindow: TimeInterval
        /// Obergrenze als Bruchteil der Probe-Dauer (ein Fenster darf die Probe nicht
        /// ausfüllen, sonst gäbe es nur eine Stichprobe).
        public var maxWindowFraction: Double
        /// **Joint-Gate** — minimaler (konsens-)Peak (Match-Güte). Default 0,4.
        public var acceptPeak: Double
        /// **Joint-Gate** — maximale Lag-**Streuung** über die Fenster, gemessen als
        /// **gewichtete MAD** (Median der absoluten Abweichungen vom gewichteten
        /// Median, Sekunden). Default 0,2 s. **Das ist der eigentliche Konsens-
        /// Diskriminator:** ein echter Lock liefert über alle Fenster denselben Lag
        /// (MAD ~0,02 s), Rauschen/Falsch-Locks streuen weit (MAD ≫ 1 s). Die MAD
        /// (statt der Standardabweichung) respektiert die Median-Logik — *eine*
        /// Fehlleitung wird überstimmt **und** verfälscht das Maß nicht.
        ///
        /// Bewusst **ohne PSR-Gate** (anders als die ursprüngliche §8.4-Skizze
        /// `PSR≥3`): Messung an echten + synthetischen Signalen zeigt, dass der
        /// Schmalband-Bandpass aus 9.6b die PSR **invertiert** — weißes Rauschen
        /// erreicht über das breite Lag-Fenster eine *höhere* PSR (~3,2) als ein
        /// perfekter Lock (~2,3). Ein `PSR≥3`-Gate würde also gute Locks abweisen und
        /// Rauschen durchlassen. Die PSR bleibt im `Consensus` für die 9.6d-Konfidenz
        /// erhalten, taugt aber nicht als hartes Gate (siehe Entscheidungslog 9.6c).
        public var maxLagSpread: TimeInterval
        /// **Varianz-Gate** — ein Fenster wird verworfen, wenn seine Werte-Streuung
        /// unter `minVarianceFraction · Streuung der vollen Probe` liegt
        /// (Konstantfahrt-Segment, z-Norm degeneriert → kein Sync-Inhalt).
        public var minVarianceFraction: Double

        public init(
            windowLengths: [TimeInterval] = [20, 30, 45, 60],
            step: TimeInterval = 10,
            minWindow: TimeInterval = 5,
            maxWindowFraction: Double = 0.9,
            acceptPeak: Double = 0.4,
            maxLagSpread: TimeInterval = 0.2,
            minVarianceFraction: Double = 0.1
        ) {
            self.windowLengths = windowLengths
            self.step = step
            self.minWindow = minWindow
            self.maxWindowFraction = maxWindowFraction
            self.acceptPeak = acceptPeak
            self.maxLagSpread = maxLagSpread
            self.minVarianceFraction = minVarianceFraction
        }
    }

    /// Ergebnis des Mehrfenster-Konsens.
    public struct Consensus: Equatable, Sendable {
        /// Konsens-Offset (gleiche relative Konvention wie `Result.offset`):
        /// score-gewichteter Median der Einzelfenster-Lags.
        public var offset: TimeInterval
        /// Konfidenz 0…1. Bei nicht bestandenem Joint-Gate auf „niedrig" gedeckelt,
        /// damit ein instabiler/zu schwacher Lock ehrlich abgewiesen wird.
        public var confidence: Double
        /// Score-gewichteter Median-Peak über die Fenster.
        public var peak: Double
        /// Score-gewichteter Median-PSR über die Fenster (für 9.6d; **nicht** Teil
        /// des Joint-Gates — siehe `Windowing.maxLagSpread`).
        public var psr: Double
        /// Lag-Streuung als **gewichtete MAD** (Sekunden) über die Fenster —
        /// der Konsens-Diskriminator (echter Lock ~0,02 s, Rauschen ≫ 1 s).
        public var lagSpread: TimeInterval
        /// Hat das Joint-Gate (`peak ≥ acceptPeak ∧ lagSpread ≤ maxLagSpread`) bestanden?
        public var accepted: Bool
        /// Anzahl der beitragenden Fenster (nach Varianz-Gate).
        public var windowCount: Int

        public init(
            offset: TimeInterval,
            confidence: Double,
            peak: Double,
            psr: Double,
            lagSpread: TimeInterval,
            accepted: Bool,
            windowCount: Int
        ) {
            self.offset = offset
            self.confidence = confidence
            self.peak = peak
            self.psr = psr
            self.lagSpread = lagSpread
            self.accepted = accepted
            self.windowCount = windowCount
        }
    }

    /// Robuste Offset-Schätzung über **mehrere überlappende Fenster** der Probe
    /// (Phase 9.6c): je Fenster ein Einzel-Lag + Score, dann score-gewichteter
    /// **Median** (eine Fehlleitung wird überstimmt) + **Joint-Gate**
    /// (`peak ≥ acceptPeak ∧ Lag-Streuung (MAD) ≤ maxLagSpread`) +
    /// **Varianz-Gate** (Konstantfahrt-Fenster verwerfen).
    ///
    /// Der zurückgegebene `offset` lebt im selben relativen Bezugssystem wie
    /// `estimateOffset` (`relRef = relProbe + offset`) — der `AutoSyncCoordinator`
    /// rechnet ihn unverändert auf den absoluten Offset zurück.
    ///
    /// - Returns: `nil`, wenn kein einziges Fenster ein verwertbares Ergebnis liefert.
    public static func estimateConsensus(
        reference: MotionSignal,
        probe: MotionSignal,
        options: Options = .init(),
        windowing: Windowing = .init()
    ) -> Consensus? {
        guard fsValid(options), probe.points.count >= 2 else { return nil }

        let probeDur = probe.duration
        // Volle Streuung der Probe als Bezug fürs Varianz-Gate.
        let fullStd = standardDeviation(probe.points.map(\.value))

        // 1) Fensterlängen filtern; keine gültig → ein Fenster über die volle Probe.
        var lengths = windowing.windowLengths
            .filter { $0 > windowing.minWindow && $0 < windowing.maxWindowFraction * probeDur }
            .sorted()
        if lengths.isEmpty { lengths = [probeDur] }

        // 2) Fenster-Gitter (Länge × Position) abklappern.
        var perWindow: [(offset: TimeInterval, peak: Double, psr: Double, weight: Double)] = []
        for w in lengths {
            var ws = 0.0
            while ws <= probeDur - w + 1e-6 {
                defer { ws += windowing.step }
                let windowProbe = slice(probe, from: ws, length: w)
                guard windowProbe.points.count >= 2 else { continue }

                // Varianz-Gate: Konstantfahrt-Fenster (kaum Streuung) verwerfen.
                if fullStd > 1e-9 {
                    let wStd = standardDeviation(windowProbe.points.map(\.value))
                    if wStd < windowing.minVarianceFraction * fullStd { continue }
                }

                var wOptions = options
                wOptions.lagCenter = options.lagCenter + ws    // Suchmitte mit dem Fenster mitschieben
                guard let r = estimateOffset(reference: reference, probe: windowProbe, options: wOptions) else { continue }

                // off_w (Fensterachse, um ws re-nullt) → globaler relativer Offset.
                perWindow.append((offset: r.offset - ws, peak: r.peak, psr: r.psr, weight: r.confidence))

                // Ein einzelnes Voll-Probe-Fenster (Fallback) braucht keine Schritte.
                if lengths == [probeDur] { break }
            }
        }

        guard !perWindow.isEmpty else { return nil }

        // 3) Score-gewichteter Median (eine Fehlleitung wird überstimmt). Sind alle
        //    Scores 0, fällt jede Gewichtung auf Gleichgewicht zurück.
        let weights = perWindow.map { max($0.weight, 0) }
        let medianOffset = weightedMedian(perWindow.map(\.offset), weights: weights)
        let medianPeak = weightedMedian(perWindow.map(\.peak), weights: weights)
        let medianPSR = weightedMedian(perWindow.map(\.psr), weights: weights)
        // Robuste Lag-Streuung (gewichtete MAD): unempfindlich gegen einzelne
        // Fehl-Locks, die der Median ohnehin überstimmt.
        let lagSpread = weightedMAD(perWindow.map(\.offset), weights: weights, center: medianOffset)

        // 4) Joint-Gate (Peak + Lag-Streuung; **kein** PSR-Gate, s. Windowing-Doc).
        let accepted = medianPeak >= windowing.acceptPeak
            && lagSpread <= windowing.maxLagSpread
        let base = combinedConfidence(peak: medianPeak, psr: medianPSR)
        // Nicht bestanden → unter die „mittel"-Schwelle (0,45) deckeln: ehrlich niedrig.
        let confidence = accepted ? base : min(base, 0.3)

        return Consensus(
            offset: medianOffset,
            confidence: confidence,
            peak: medianPeak,
            psr: medianPSR,
            lagSpread: lagSpread,
            accepted: accepted,
            windowCount: perWindow.count
        )
    }

    private static func fsValid(_ options: Options) -> Bool { options.sampleRate > 0 }

    /// Schneidet ein zeitliches Fenster `[from, from+length]` (relative Probe-Zeit)
    /// aus und **re-nullt** seine Zeitachse (erster Punkt → `t = 0`).
    static func slice(_ signal: MotionSignal, from: TimeInterval, length: TimeInterval) -> MotionSignal {
        let hi = from + length
        let pts = signal.points
            .filter { $0.t >= from - 1e-9 && $0.t <= hi + 1e-9 }
            .map { MotionSignal.Point(t: $0.t - from, value: $0.value) }
        return MotionSignal(points: pts)
    }

    /// Standardabweichung (Populations-σ) einer Wertereihe.
    static func standardDeviation(_ x: [Double]) -> Double {
        guard x.count >= 2 else { return 0 }
        let mean = x.reduce(0, +) / Double(x.count)
        let variance = x.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(x.count)
        return variance.squareRoot()
    }

    /// Gewichteter Median: kleinster Wert, bei dem das kumulierte Gewicht die Hälfte
    /// des Gesamtgewichts erreicht. Bei Gesamtgewicht 0 → ungewichteter Median.
    static func weightedMedian(_ values: [Double], weights: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let total = weights.reduce(0, +)
        let pairs: [(v: Double, w: Double)]
        if total > 0 {
            pairs = zip(values, weights).map { ($0, $1) }.sorted { $0.0 < $1.0 }
        } else {
            // Gleichgewicht → ungewichteter Median.
            pairs = values.sorted().map { ($0, 1.0) }
        }
        let half = (total > 0 ? total : Double(values.count)) / 2
        var cum = 0.0
        for p in pairs {
            cum += p.w
            if cum >= half { return p.v }
        }
        return pairs.last!.v
    }

    /// Gewichtete **MAD** (Median der absoluten Abweichungen) um `center` —
    /// robustes Streuungsmaß: gewichteter Median von `|value − center|`.
    static func weightedMAD(_ values: [Double], weights: [Double], center: Double) -> Double {
        guard values.count >= 2 else { return 0 }
        let dev = values.map { abs($0 - center) }
        return weightedMedian(dev, weights: weights)
    }

    // MARK: - Schritte

    /// Lineare Resampling auf ein gleichmäßiges Gitter `t = n·dt`, beginnend bei 0.
    /// Werte außerhalb des Signal-Zeitbereichs werden nicht extrapoliert (das
    /// Gitter endet beim letzten Punkt).
    static func resample(_ signal: MotionSignal, dt: Double) -> [Double] {
        let pts = signal.points
        guard let last = pts.last, last.t > 0 else {
            return pts.first.map { [$0.value] } ?? []
        }
        let count = Int((last.t / dt).rounded(.down)) + 1
        var out = [Double](repeating: 0, count: count)
        var j = 0
        for n in 0..<count {
            let t = Double(n) * dt
            // j vorrücken bis pts[j+1].t >= t.
            while j + 1 < pts.count && pts[j + 1].t < t { j += 1 }
            let a = pts[j]
            if j + 1 < pts.count {
                let b = pts[j + 1]
                let span = b.t - a.t
                let f = span > 0 ? (t - a.t) / span : 0
                out[n] = a.value + (b.value - a.value) * f
            } else {
                out[n] = a.value
            }
        }
        return out
    }

    /// Bandpass als Differenz zweier gleitender Mittel (Detrend + Glättung):
    /// `low(narrow) - low(wide)`. Deterministisch, ohne FFT.
    static func bandpass(_ x: [Double], fs: Double, lowCut: Double, highCut: Double) -> [Double] {
        guard x.count > 2 else { return x }
        let wide = max(1, Int((fs / max(lowCut, 1e-6)).rounded()))     // entfernt < lowCut
        let narrow = max(1, Int((fs / max(highCut, 1e-6)).rounded()))  // entfernt > highCut
        let smoothed = movingAverage(x, window: narrow)
        let trend = movingAverage(x, window: wide)
        return zip(smoothed, trend).map { $0 - $1 }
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

    /// z-Score-Normalisierung. `nil`, wenn das Signal (nahezu) konstant ist.
    static func zNormalized(_ x: [Double]) -> [Double]? {
        guard x.count >= 2 else { return nil }
        let mean = x.reduce(0, +) / Double(x.count)
        let variance = x.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(x.count)
        let std = variance.squareRoot()
        guard std > 1e-9 else { return nil }
        return x.map { ($0 - mean) / std }
    }

    /// Normalisierte Korrelation von `ref` und `probe` bei ganzzahligem Lag.
    /// Vergleicht `probe[n]` mit `ref[n + lag]` → `refZeit = probeZeit + lag·dt`.
    /// Normiert auf die tatsächlich überlappenden Samples (skaleninvariant).
    static func normalizedCorrelation(
        _ ref: [Double],
        _ probe: [Double],
        lag: Int,
        minOverlap: Int
    ) -> Double? {
        // n läuft über gültige Probe-Indizes mit 0 <= n+lag < ref.count.
        let nLo = max(0, -lag)
        let nHi = min(probe.count - 1, ref.count - 1 - lag)
        guard nHi >= nLo, (nHi - nLo + 1) >= minOverlap else { return nil }

        var dot = 0.0, normP = 0.0, normR = 0.0
        for n in nLo...nHi {
            let p = probe[n]
            let r = ref[n + lag]
            dot += p * r
            normP += p * p
            normR += r * r
        }
        let denom = (normP * normR).squareRoot()
        guard denom > 1e-12 else { return nil }
        return dot / denom
    }

    /// Parabolische Interpolation des Peaks aus drei Punkten → Sub-Sample-Lag.
    static func parabolicRefine(_ correlogram: [(lag: Int, corr: Double)], peakLag: Int) -> Double {
        guard let idx = correlogram.firstIndex(where: { $0.lag == peakLag }),
              idx > 0, idx < correlogram.count - 1,
              correlogram[idx - 1].lag == peakLag - 1,
              correlogram[idx + 1].lag == peakLag + 1 else {
            return Double(peakLag)
        }
        let yL = correlogram[idx - 1].corr
        let y0 = correlogram[idx].corr
        let yR = correlogram[idx + 1].corr
        let denom = (yL - 2 * y0 + yR)
        guard abs(denom) > 1e-12 else { return Double(peakLag) }
        let delta = 0.5 * (yL - yR) / denom        // (-0.5, 0.5)
        return Double(peakLag) + max(-0.5, min(0.5, delta))
    }

    /// Peak-to-Sidelobe-Ratio: `(peak - meanSidelobe) / stdSidelobe`, wobei eine
    /// Schutzzone (±1 s) um den Peak ausgeschlossen wird.
    static func peakToSidelobeRatio(
        _ correlogram: [(lag: Int, corr: Double)],
        peakLag: Int,
        fs: Double
    ) -> Double {
        let guardSamples = max(1, Int(fs.rounded()))
        let peak = correlogram.first(where: { $0.lag == peakLag })?.corr ?? 0
        let sidelobes = correlogram
            .filter { abs($0.lag - peakLag) > guardSamples }
            .map(\.corr)
        guard sidelobes.count >= 2 else { return 0 }
        let mean = sidelobes.reduce(0, +) / Double(sidelobes.count)
        let variance = sidelobes.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(sidelobes.count)
        let std = variance.squareRoot()
        guard std > 1e-9 else { return 0 }
        return (peak - mean) / std
    }

    /// Kombiniert Peak-Höhe und PSR zu einer 0…1-Konfidenz.
    ///
    /// Treiber ist die **Peak-Höhe** (für z-normierte Signale = Match-Güte): ein
    /// echter Treffer liegt nahe 1, zufällige Übereinstimmung über den breiten
    /// Lag-Bereich deutlich darunter. Quadrieren spreizt die beiden Fälle. Die
    /// **PSR wirkt nur als Strafe bei kleinen Werten** (mehrere gleich hohe Peaks
    /// = mehrdeutig, z. B. periodisches Signal) — ein *hoher* PSR taugt nicht als
    /// Gütesignal, weil das Maximum über viele Lags auch bei reinem Rauschen
    /// mehrere σ über den Nebenmaxima liegt.
    static func combinedConfidence(peak: Double, psr: Double) -> Double {
        let p = max(0, min(1, peak))
        let psrGate = max(0, min(1, psr / 3))    // PSR < 3σ ⇒ mehrdeutig → Abzug
        return max(0, min(1, p * p * psrGate))
    }
}
