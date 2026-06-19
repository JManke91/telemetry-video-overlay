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
