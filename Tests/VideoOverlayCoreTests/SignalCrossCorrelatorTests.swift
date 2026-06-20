import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class SignalCrossCorrelatorTests: XCTestCase {

    // MARK: - Synthetische Signal-Helfer

    /// Baut ein `MotionSignal` aus einer Funktion über `fs`-Hz-Abtastung.
    private func makeSignal(
        duration: TimeInterval,
        fs: Double,
        startTime: TimeInterval = 0,
        _ f: (TimeInterval) -> Double
    ) -> MotionSignal {
        let n = Int(duration * fs)
        let points = (0..<n).map { i -> MotionSignal.Point in
            let t = Double(i) / fs
            return MotionSignal.Point(t: startTime + t, value: f(t))
        }
        return MotionSignal(points: points)
    }

    /// Ein „eventreiches", **aperiodisches** Bewegungssignal: Summe von
    /// Gauß-Glocken an festen (pseudo-zufälligen) Zeitpunkten — kontinuierlich
    /// auswertbar und nicht-periodisch, also mit eindeutigem Korrelations-Peak
    /// (wie reale Beschleunigungs-/Kurven-Events). Glockenbreiten ≥1,5 s, damit
    /// auch eine 1-Hz-Abtastung die Form trägt.
    private func eventfulValue(_ t: Double) -> Double {
        let centers: [Double] = [3, 9.2, 14, 21.7, 30.1, 38.4, 45, 52.3, 60, 67.1, 73.5, 81, 88.8, 95.2, 103, 110.4]
        var v = 0.0
        for (i, c) in centers.enumerated() {
            let h = [1.0, 0.7, -0.8][i % 3]
            let w = 1.6 + Double(i % 4) * 0.4
            let d = (t - c) / w
            v += h * exp(-d * d)
        }
        return v
    }

    // MARK: - Lag-Rückgewinnung

    func testRecoversKnownPositiveLag() {
        let fs = 10.0
        let trueOffset = 7.0   // referenzZeit = probeZeit + 7
        // Probe(t) = signal(t); Referenz(t) = signal(t - trueOffset)
        // → Referenz-Ereignis bei probeZeit + trueOffset.
        let probe = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0) }
        let reference = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0 - trueOffset) }

        let result = SignalCrossCorrelator.estimateOffset(reference: reference, probe: probe)
        let r = try! XCTUnwrap(result)
        XCTAssertEqual(r.offset, trueOffset, accuracy: 0.15)
        XCTAssertGreaterThan(r.confidence, 0.6)
    }

    func testRecoversKnownNegativeLag() {
        let fs = 10.0
        let trueOffset = -4.5
        let probe = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0) }
        let reference = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0 - trueOffset) }

        let r = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: reference, probe: probe))
        XCTAssertEqual(r.offset, trueOffset, accuracy: 0.15)
        XCTAssertGreaterThan(r.confidence, 0.6)
    }

    func testLagCenterFindsOffsetOutsideDefaultWindow() {
        // Wahrer Lag 200 s — außerhalb ±120 s um 0, aber innerhalb ±120 s um die
        // Suchmitte 200. Ohne zentrierte Suche unauffindbar.
        let fs = 10.0
        let trueOffset = 200.0
        let probe = makeSignal(duration: 60, fs: fs) { self.eventfulValue($0) }
        let reference = makeSignal(duration: 280, fs: fs) { self.eventfulValue($0 - trueOffset) }

        // Default-Fenster (Mitte 0) verfehlt den Peak.
        let blind = SignalCrossCorrelator.estimateOffset(reference: reference, probe: probe)
        XCTAssertNotEqual(blind?.offset ?? 0, trueOffset, accuracy: 5)

        // Zentriert auf 195 → findet 200.
        let guided = SignalCrossCorrelator.estimateOffset(
            reference: reference, probe: probe,
            options: .init(lagCenter: 195)
        )
        let r = try! XCTUnwrap(guided)
        XCTAssertEqual(r.offset, trueOffset, accuracy: 0.2)
    }

    func testScaleInvariance() {
        // Andere absolute Amplitude darf den Lag nicht verändern (z-Norm).
        let fs = 10.0
        let trueOffset = 3.0
        let probe = makeSignal(duration: 100, fs: fs) { self.eventfulValue($0) }
        let reference = makeSignal(duration: 100, fs: fs) { 50.0 * self.eventfulValue($0 - trueOffset) + 200 }

        let r = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: reference, probe: probe))
        XCTAssertEqual(r.offset, trueOffset, accuracy: 0.2)
    }

    func testRecoversLagWithDifferentSampleRates() {
        // Referenz ~1 Hz (Telemetrie), Probe ~6 Hz (Video-Flow).
        let trueOffset = 5.0
        let reference = makeSignal(duration: 120, fs: 1.0) { self.eventfulValue($0 - trueOffset) }
        let probe = makeSignal(duration: 120, fs: 6.0) { self.eventfulValue($0) }

        let r = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: reference, probe: probe))
        XCTAssertEqual(r.offset, trueOffset, accuracy: 0.3)
    }

    // MARK: - Konfidenz-Verhalten

    func testNoiseStaysBelowAMatchedLock() {
        // Zwei unabhängige Pseudo-Zufallssignale → kein echter gemeinsamer Lag.
        //
        // **Hinweis (Phase 9.6b):** Der GPS-getunte Schmalband-Bandpass (0,02–0,4 Hz,
        // Tiefpass = 2,5-s-Glättung) senkt die effektiven Freiheitsgrade von Weiß-
        // rauschen drastisch → das Lag-Maximum über das breite ±120-s-Fenster wird
        // zufällig überhöht (Einzelfenster-Konfidenz ~0,7 statt <0,45 wie beim alten
        // 0,1–2,0-Hz-Breitband). Weißes Rauschen ist hier der unrealistische Worst
        // Case (reale Bewegungssignale sind bereits bandbegrenzt/glatt). Die strikte
        // absolute Falsch-Lock-Abweisung leistet erst der **Mehrfenster-Konsens +
        // Joint/Varianz-Gate (9.6c)** bzw. die stabilitätsbewusste Konfidenz (9.6d);
        // hier bleibt die robuste **relative** Eigenschaft die Regressionsschranke.
        var seedA: UInt64 = 0x1234_5678
        var seedB: UInt64 = 0x9876_5432
        func rng(_ s: inout UInt64) -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double(s >> 11) / Double(1 << 53) * 2 - 1
        }
        let fs = 10.0
        let reference = makeSignal(duration: 120, fs: fs) { _ in rng(&seedA) }
        let probe = makeSignal(duration: 120, fs: fs) { _ in rng(&seedB) }
        let noise = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: reference, probe: probe))

        // Ein echtes, deckungsgleiches Event-Paar muss klar über dem Rausch-Lock liegen.
        let trueOffset = 2.0
        let cleanProbe = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0) }
        let cleanRef = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0 - trueOffset) }
        let clean = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: cleanRef, probe: cleanProbe))

        XCTAssertGreaterThan(clean.confidence, noise.confidence)
    }

    func testConstantSignalReturnsNil() {
        // Konstante Fahrt ohne Events → z-Norm scheitert → kein Ergebnis.
        let fs = 10.0
        let reference = makeSignal(duration: 60, fs: fs) { _ in 10.0 }
        let probe = makeSignal(duration: 60, fs: fs) { _ in 3.0 }
        XCTAssertNil(SignalCrossCorrelator.estimateOffset(reference: reference, probe: probe))
    }

    func testCleanSignalHasHigherConfidenceThanNoise() {
        let fs = 10.0
        let trueOffset = 2.0
        let probe = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0) }
        let cleanRef = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0 - trueOffset) }
        let clean = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: cleanRef, probe: probe))

        var seed: UInt64 = 0xABCD
        func rng() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        let noiseRef = makeSignal(duration: 120, fs: fs) { _ in rng() }
        let noise = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: noiseRef, probe: probe))

        XCTAssertGreaterThan(clean.confidence, noise.confidence)
    }

    // MARK: - Robustheit

    func testTooShortOverlapReturnsNil() {
        let fs = 10.0
        let reference = makeSignal(duration: 1, fs: fs) { self.eventfulValue($0) }
        let probe = makeSignal(duration: 1, fs: fs) { self.eventfulValue($0) }
        let result = SignalCrossCorrelator.estimateOffset(
            reference: reference, probe: probe,
            options: .init(minOverlap: 30)
        )
        XCTAssertNil(result)
    }

    func testZeroOffsetForIdenticalSignals() {
        let fs = 10.0
        let s = makeSignal(duration: 90, fs: fs) { self.eventfulValue($0) }
        let r = try! XCTUnwrap(SignalCrossCorrelator.estimateOffset(reference: s, probe: s))
        XCTAssertEqual(r.offset, 0, accuracy: 0.05)
        XCTAssertGreaterThan(r.confidence, 0.7)
    }

    // MARK: - Bausteine

    func testZNormalizedHasZeroMeanUnitStd() {
        let z = try! XCTUnwrap(SignalCrossCorrelator.zNormalized([1, 2, 3, 4, 5]))
        let mean = z.reduce(0, +) / Double(z.count)
        let variance = z.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(z.count)
        XCTAssertEqual(mean, 0, accuracy: 1e-9)
        XCTAssertEqual(variance.squareRoot(), 1, accuracy: 1e-9)
    }

    func testZNormalizedConstantIsNil() {
        XCTAssertNil(SignalCrossCorrelator.zNormalized([7, 7, 7, 7]))
    }

    func testResampleLinearInterpolation() {
        // Punkte bei t=0 (0) und t=1 (10) → bei 10 Hz lineare Rampe.
        let signal = MotionSignal(points: [.init(t: 0, value: 0), .init(t: 1, value: 10)])
        let out = SignalCrossCorrelator.resample(signal, dt: 0.1)
        XCTAssertEqual(out.first ?? .nan, 0, accuracy: 1e-9)
        XCTAssertEqual(out[5], 5, accuracy: 1e-9)
        XCTAssertEqual(out.last ?? .nan, 10, accuracy: 1e-9)
    }

    // MARK: - Mehrfenster-Konsens + Gates (Phase 9.6c)

    func testConsensusRecoversLagAndAccepts() {
        // Sauberer, deckungsgleicher Lock → alle Fenster einig → Joint-Gate besteht.
        let fs = 10.0
        let trueOffset = 2.0
        let probe = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0) }
        let reference = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0 - trueOffset) }

        let c = try! XCTUnwrap(SignalCrossCorrelator.estimateConsensus(
            reference: reference, probe: probe, options: .init(maxLag: 30)))
        XCTAssertEqual(c.offset, trueOffset, accuracy: 0.1)
        XCTAssertTrue(c.accepted)
        XCTAssertLessThan(c.lagSpread, 0.2)        // Fenster sind sich einig
        XCTAssertGreaterThan(c.windowCount, 5)     // mehrere Fenster haben beigetragen
        XCTAssertGreaterThan(c.confidence, 0.45)   // mindestens „mittel"
    }

    func testConsensusMedianOutvotesSingleMisleadingWindow() {
        // Der gewichtete Median darf von einzelnen Ausreißer-Fenstern nicht
        // weggezogen werden — und die MAD-Streuung bleibt klein.
        let fs = 10.0
        let trueOffset = -3.5
        let probe = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0) }
        let reference = makeSignal(duration: 120, fs: fs) { self.eventfulValue($0 - trueOffset) }

        let c = try! XCTUnwrap(SignalCrossCorrelator.estimateConsensus(
            reference: reference, probe: probe, options: .init(maxLag: 30)))
        XCTAssertEqual(c.offset, trueOffset, accuracy: 0.1)
        XCTAssertTrue(c.accepted)
    }

    func testConsensusRejectsNoiseViaLagSpread() {
        // Unabhängiges Rauschen → die Fenster locken auf verschiedene Lags →
        // große MAD-Streuung → Joint-Gate scheitert → niedrige Konfidenz.
        // (Genau die Falsch-Lock-Abweisung, die der 9.6b-Schmalband-Bandpass dem
        // Einzelfenster genommen hatte; PSR taugt dort nicht mehr als Gate.)
        var seedA: UInt64 = 0x1234_5678
        var seedB: UInt64 = 0x9876_5432
        func rng(_ s: inout UInt64) -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double(s >> 11) / Double(1 << 53) * 2 - 1
        }
        let fs = 10.0
        let reference = makeSignal(duration: 120, fs: fs) { _ in rng(&seedA) }
        let probe = makeSignal(duration: 120, fs: fs) { _ in rng(&seedB) }

        let c = try! XCTUnwrap(SignalCrossCorrelator.estimateConsensus(
            reference: reference, probe: probe, options: .init(maxLag: 30)))
        XCTAssertFalse(c.accepted)
        XCTAssertGreaterThan(c.lagSpread, 0.2)
        XCTAssertEqual(VideoSync.confidenceLevel(c.confidence), .low)
    }

    func testConsensusFallsBackToSingleWindowForShortClip() {
        // Probe zu kurz für die [20,30,45,60]-Fenster (0,9·Dauer < 20) → ein
        // Voll-Probe-Fenster, dennoch ein verwertbarer, akzeptierter Lock.
        let fs = 10.0
        let trueOffset = 1.0
        let probe = makeSignal(duration: 18, fs: fs) { self.eventfulValue($0) }
        let reference = makeSignal(duration: 60, fs: fs) { self.eventfulValue($0 - trueOffset) }

        let c = try! XCTUnwrap(SignalCrossCorrelator.estimateConsensus(reference: reference, probe: probe))
        XCTAssertEqual(c.windowCount, 1)
        XCTAssertEqual(c.offset, trueOffset, accuracy: 0.15)
        XCTAssertTrue(c.accepted)
    }

    func testWeightedMedianPicksWeightedCrossing() {
        // Gewicht liegt klar auf 10 → gewichteter Median = 10, nicht der
        // ungewichtete Median (≈5).
        let m = SignalCrossCorrelator.weightedMedian([1, 5, 10], weights: [0.1, 0.1, 5.0])
        XCTAssertEqual(m, 10, accuracy: 1e-9)
    }

    func testWeightedMedianFallsBackToPlainMedianAtZeroWeight() {
        let m = SignalCrossCorrelator.weightedMedian([3, 1, 2], weights: [0, 0, 0])
        XCTAssertEqual(m, 2, accuracy: 1e-9)   // ungewichteter Median von {1,2,3}
    }

    func testWeightedMADIgnoresOutliers() {
        // Ein einzelner weit entfernter Wert verschiebt die MAD kaum.
        let values: [Double] = [2.0, 2.01, 1.99, 2.0, 50.0]
        let mad = SignalCrossCorrelator.weightedMAD(values, weights: [1, 1, 1, 1, 1], center: 2.0)
        XCTAssertLessThan(mad, 0.05)
    }

    func testSliceRezeroesTimeAxis() {
        let signal = MotionSignal(points: (0..<100).map { .init(t: Double($0) * 0.5, value: Double($0)) })
        let w = SignalCrossCorrelator.slice(signal, from: 10, length: 5)
        XCTAssertEqual(w.points.first?.t ?? .nan, 0, accuracy: 1e-9)        // re-genullt
        XCTAssertEqual(w.points.first?.value ?? .nan, 20, accuracy: 1e-9)   // t=10 → Index 20
        XCTAssertEqual(w.points.last?.t ?? .nan, 5, accuracy: 1e-9)
    }
}

final class MotionSignalTests: XCTestCase {

    func testFromSkipsNilAndNormalizesTime() {
        let raw: [(TimeInterval, Double?)] = [(100, nil), (101, 5), (102, nil), (103, 7)]
        let signal = MotionSignal.from(raw)
        XCTAssertEqual(signal.points.count, 2)
        XCTAssertEqual(signal.points[0].t, 0, accuracy: 1e-9)   // erster gültiger Punkt → 0
        XCTAssertEqual(signal.points[1].t, 2, accuracy: 1e-9)
        XCTAssertEqual(signal.points[0].value, 5)
    }

    func testFromRecordsStartTime() {
        // startTime = absolute Zeit des ersten gültigen Punkts (vor 0-Normierung).
        let raw: [(TimeInterval, Double?)] = [(100, nil), (101, 5), (103, 7)]
        let signal = MotionSignal.from(raw)
        XCTAssertEqual(signal.startTime, 101, accuracy: 1e-9)
        XCTAssertEqual(signal.points[0].t, 0, accuracy: 1e-9)
    }

    func testDirectInitStartTimeDefaultsToZero() {
        let signal = MotionSignal(points: [.init(t: 0, value: 1), .init(t: 1, value: 2)])
        XCTAssertEqual(signal.startTime, 0)
    }

    func testSpeedChannelFromTrack() {
        let samples = (0..<5).map { TelemetrySample(time: TimeInterval($0), speed: Double($0)) }
        let track = TelemetryTrack(samples: samples, startDate: Date())
        let signal = MotionSignal.reference(from: track, channel: .speed)
        XCTAssertEqual(signal.points.count, 5)
        XCTAssertEqual(signal.points.map(\.value), [0, 1, 2, 3, 4])
    }

    func testSpeedChannelInjectsPauseFloor() {
        // Phase 10.4: Bewegung → 8-s-Stillstand-Lücke (kaum Positionsänderung →
        // Pause) → wieder Bewegung. Roh fehlt die 0 km/h (Auto-Pause schreibt sie
        // nicht); der Builder muss den 0-Boden in die Lücke einsetzen.
        var samples: [TelemetrySample] = []
        for i in 0...2 {
            samples.append(TelemetrySample(
                time: TimeInterval(i),
                coordinate: .init(latitude: 48.0, longitude: 11.0 + Double(i) * 1e-4),
                speed: 10))
        }
        // Lücke t=2 → t=10: Position quasi unverändert → Stillstand.
        let standstill = samples[2].coordinate!
        for i in 0...2 {
            samples.append(TelemetrySample(
                time: TimeInterval(10 + i),
                coordinate: .init(latitude: standstill.latitude,
                                  longitude: standstill.longitude + Double(i) * 1e-4),
                speed: 10))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())
        XCTAssertEqual(track.gaps.count, 1)
        XCTAssertEqual(track.gaps.first?.kind, .pause)

        let signal = MotionSignal.reference(from: track, channel: .speed)
        // Genau zwei eingesetzte 0-Punkte (alle realen Samples = 10 m/s) …
        let zeros = signal.points.filter { $0.value == 0 }
        XCTAssertEqual(zeros.count, 2)
        // … und sie liegen zeitlich **innerhalb** der Lücke (relative Achse: erster
        // Sample bei t=0 → before rel 2 s, after rel 10 s).
        for z in zeros {
            XCTAssertGreaterThan(z.t, 2)
            XCTAssertLessThan(z.t, 10)
        }
    }

    func testSpeedChannelLeavesDropoutGapAlone() {
        // Phase 10.4: gleiche 8-s-Lücke, aber ~2 km weiter (Fahrer fuhr weiter) →
        // Dropout, **kein** 0-Boden — sonst täuschte das Signal einen Stopp vor.
        var samples: [TelemetrySample] = []
        for i in 0...2 {
            samples.append(TelemetrySample(
                time: TimeInterval(i),
                coordinate: .init(latitude: 48.0, longitude: 11.0 + Double(i) * 1e-4),
                speed: 10))
        }
        for i in 0...2 {
            samples.append(TelemetrySample(
                time: TimeInterval(10 + i),
                coordinate: .init(latitude: 48.02, longitude: 11.0 + Double(i) * 1e-4),
                speed: 10))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())
        XCTAssertEqual(track.gaps.first?.kind, .dropout)

        let signal = MotionSignal.reference(from: track, channel: .speed)
        XCTAssertFalse(signal.points.contains { $0.value == 0 })
    }

    func testAccelerationChannelMagnitude() {
        // Speed steigt linear → |Beschleunigung| konstant 1 m/s² (Ränder inkl.).
        let samples = (0..<6).map { TelemetrySample(time: TimeInterval($0), speed: Double($0)) }
        let track = TelemetryTrack(samples: samples, startDate: Date())
        let signal = MotionSignal.reference(from: track, channel: .acceleration)
        XCTAssertFalse(signal.isEmpty)
        for p in signal.points {
            XCTAssertEqual(p.value, 1, accuracy: 1e-9)
        }
    }

    func testTurnRateChannelDetectsCurve() {
        // Erst geradeaus nach Osten, dann Knick nach Norden → Turn-Rate-Peak.
        var coords: [CLLocationCoordinate2D] = []
        for i in 0..<5 { coords.append(.init(latitude: 48.0, longitude: 11.0 + Double(i) * 0.001)) }
        for i in 1..<5 { coords.append(.init(latitude: 48.0 + Double(i) * 0.001, longitude: 11.004)) }
        let samples = coords.enumerated().map { TelemetrySample(time: TimeInterval($0.offset), coordinate: $0.element) }
        let track = TelemetryTrack(samples: samples, startDate: Date())
        let signal = MotionSignal.reference(from: track, channel: .turnRate)
        XCTAssertFalse(signal.isEmpty)
        // Irgendwo muss eine deutliche Kursänderung (~90°) auftreten.
        XCTAssertGreaterThan(signal.points.map(\.value).max() ?? 0, 0.5)
    }

    func testEmptyChannelsForInsufficientData() {
        let track = TelemetryTrack(samples: [TelemetrySample(time: 0)], startDate: Date())
        XCTAssertTrue(MotionSignal.reference(from: track, channel: .speed).isEmpty)
        XCTAssertTrue(MotionSignal.reference(from: track, channel: .acceleration).isEmpty)
        XCTAssertTrue(MotionSignal.reference(from: track, channel: .turnRate).isEmpty)
    }

    func testBearingEastIsHalfPi() {
        let a = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let b = CLLocationCoordinate2D(latitude: 0, longitude: 1)
        XCTAssertEqual(MotionSignal.bearing(a, b), .pi / 2, accuracy: 1e-6)
    }

    func testAngularDifferenceWraps() {
        XCTAssertEqual(MotionSignal.angularDifference(3.0, -3.0), 2 * .pi - 6.0, accuracy: 1e-9)
        XCTAssertEqual(MotionSignal.angularDifference(0, .pi / 2), .pi / 2, accuracy: 1e-9)
    }
}

final class VideoSyncDetectedOffsetTests: XCTestCase {

    func testDetectedOffsetOverridesAutoOffset() {
        let sync = VideoSync(autoOffset: 30, manualOffset: 2, detectedOffset: -5, confidence: 0.9, source: .crossCorrelation)
        XCTAssertEqual(sync.totalOffset, -3, accuracy: 1e-9)   // -5 + 2
    }

    func testFallsBackToAutoOffsetWithoutDetection() {
        let sync = VideoSync(autoOffset: 30, manualOffset: -2.5)
        XCTAssertEqual(sync.totalOffset, 27.5, accuracy: 1e-9)
        XCTAssertEqual(sync.source, .timestamp)
    }

    func testConfidenceLevelThresholds() {
        XCTAssertEqual(VideoSync.confidenceLevel(0.9), .high)
        XCTAssertEqual(VideoSync.confidenceLevel(0.5), .medium)
        XCTAssertEqual(VideoSync.confidenceLevel(0.1), .low)
    }
}
