import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class TelemetryGapsTests: XCTestCase {

    // MARK: - Helfer

    /// Baut einen Track aus `(time, lat, lon)`-Tupeln (1 Hz wenn Δt = 1).
    private func track(_ points: [(t: TimeInterval, lat: Double, lon: Double)]) -> TelemetryTrack {
        TelemetryTrack(
            samples: points.map {
                TelemetrySample(time: $0.t,
                                coordinate: .init(latitude: $0.lat, longitude: $0.lon),
                                speed: 5)
            },
            startDate: Date(timeIntervalSince1970: 0)
        )
    }

    /// Punkt rund 100 m nördlich pro 0,001° Breite (≈ 111 m). Praktisch für die
    /// implizite-Geschw.-Rechnung.
    private func lat(forMeters m: Double) -> Double { m / 111_000.0 }

    // MARK: - Keine Lücken

    func testDenseTrackHasNoGaps() {
        // 1-Hz-Track ohne Lücke.
        let t = track((0...10).map { (TimeInterval($0), 0.0, 0.0) })
        XCTAssertTrue(TelemetryGaps.gaps(in: t).isEmpty)
    }

    func testEmptyAndSingleSampleTrack() {
        XCTAssertTrue(TelemetryGaps.gaps(in: TelemetryTrack(samples: [], startDate: Date())).isEmpty)
        let one = TelemetryTrack(samples: [TelemetrySample(time: 0)], startDate: Date())
        XCTAssertTrue(TelemetryGaps.gaps(in: one).isEmpty)
    }

    // MARK: - Pause vs. Dropout

    func testPauseGap_smallDisplacement() {
        // 7-s-Lücke, fast keine Bewegung (≈ 1 m) → Pause.
        var pts: [(TimeInterval, Double, Double)] = [(0, 0, 0), (1, 0, 0), (2, 0, 0)]
        pts.append((9, lat(forMeters: 1), 0))   // 7-s-Lücke, ~1 m → ~0,14 m/s
        pts.append((10, lat(forMeters: 1), 0))
        let t = TelemetryTrack(samples: pts.map {
            TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
        }, startDate: Date())

        let gaps = TelemetryGaps.gaps(in: t)
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?.kind, .pause)
        XCTAssertEqual(gaps.first?.range, 2.0...9.0)
    }

    func testDropoutGap_largeDisplacement() {
        // 10-s-Lücke, ~200 m überbrückt → ~20 m/s → Dropout.
        let pts: [(TimeInterval, Double, Double)] = [
            (0, 0, 0), (1, 0, 0),
            (11, lat(forMeters: 200), 0), (12, lat(forMeters: 210), 0)
        ]
        let t = TelemetryTrack(samples: pts.map {
            TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
        }, startDate: Date())

        let gaps = TelemetryGaps.gaps(in: t)
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?.kind, .dropout)
        XCTAssertGreaterThan(gaps.first?.impliedSpeed ?? 0, 1)
    }

    // MARK: - Schwellen-Ränder

    func testGapDurationThreshold() {
        // medianFactor = 0 isoliert minGap = 4 s als Schwelle (die median-Robustheit
        // testet `testMedianFactorScalesThresholdForSparseSource` separat).
        let opts = TelemetryGaps.Options(minGap: 4, maxPauseSpeed: 0.8, medianFactor: 0)

        // Δt = 3,9 s → keine Lücke.
        let below = track([(0, 0, 0), (3.9, 0, 0), (4.9, 0, 0)])
        XCTAssertTrue(TelemetryGaps.gaps(in: below, options: opts).isEmpty)

        // Δt = 4,1 s → Lücke.
        let above = track([(0, 0, 0), (4.1, 0, 0), (5.1, 0, 0)])
        XCTAssertEqual(TelemetryGaps.gaps(in: above, options: opts).count, 1)
    }

    func testImpliedSpeedThreshold() {
        let opts = TelemetryGaps.Options(minGap: 4, maxPauseSpeed: 1.0, medianFactor: 0)

        // 5-s-Lücke, ~4 m → 0,8 m/s < 1,0 → Pause.
        let pause = track([(0, 0, 0), (5, lat(forMeters: 4), 0), (6, lat(forMeters: 4), 0)])
        XCTAssertEqual(TelemetryGaps.gaps(in: pause, options: opts).first?.kind, .pause)

        // 5-s-Lücke, ~6 m → 1,2 m/s > 1,0 → Dropout.
        let dropout = track([(0, 0, 0), (5, lat(forMeters: 6), 0), (6, lat(forMeters: 6), 0)])
        XCTAssertEqual(TelemetryGaps.gaps(in: dropout, options: opts).first?.kind, .dropout)
    }

    // MARK: - Mehrere / median-robuste Abtastung

    func testMultipleGaps() {
        // Zwei getrennte Lücken: eine Pause (klein), ein Dropout (groß).
        let pts: [(TimeInterval, Double, Double)] = [
            (0, 0, 0), (1, 0, 0),
            (8, lat(forMeters: 1), 0),                 // Pause: 7 s, ~1 m
            (9, lat(forMeters: 1), 0),
            (19, lat(forMeters: 300), 0),              // Dropout: 10 s, ~300 m
            (20, lat(forMeters: 300), 0)
        ]
        let t = TelemetryTrack(samples: pts.map {
            TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
        }, startDate: Date())

        let gaps = TelemetryGaps.gaps(in: t)
        XCTAssertEqual(gaps.count, 2)
        XCTAssertEqual(gaps.map(\.kind), [.pause, .dropout])
    }

    func testMedianFactorScalesThresholdForSparseSource() {
        // 5-Hz-... nein: 0,2-Hz-Quelle (Δt = 5 s ist NORMAL). minGap = 4 würde
        // jedes Sample als Lücke werten; medianFactor × median = 25 s hebt das an.
        let opts = TelemetryGaps.Options(minGap: 4, maxPauseSpeed: 0.8, medianFactor: 5)
        let regular = track(stride(from: 0.0, through: 50.0, by: 5.0).map { ($0, 0.0, 0.0) })
        XCTAssertTrue(TelemetryGaps.gaps(in: regular, options: opts).isEmpty,
                      "Reguläre 5-s-Abtastung darf keine Lücke sein")

        // Eine echte 30-s-Lücke in derselben Quelle wird erkannt.
        var pts = stride(from: 0.0, through: 20.0, by: 5.0).map { ($0, 0.0, 0.0) }
        pts.append((50, 0, 0))      // 30-s-Lücke (> 25 s Schwelle)
        pts.append((55, 0, 0))
        let withGap = track(pts)
        XCTAssertEqual(TelemetryGaps.gaps(in: withGap, options: opts).count, 1)
    }

    // MARK: - Distanz-Fallback & Edge-Cases

    func testFallsBackToDistanceFieldWithoutCoordinates() {
        // Keine Koordinaten, aber kumulatives Distanzfeld → Klassifikation via Feld.
        let opts = TelemetryGaps.Options(minGap: 4, medianFactor: 0)
        let t = TelemetryTrack(samples: [
            TelemetrySample(time: 0, distance: 100),
            TelemetrySample(time: 7, distance: 101),    // +1 m in 7 s → Pause
            TelemetrySample(time: 8, distance: 101)
        ], startDate: Date())
        let gaps = TelemetryGaps.gaps(in: t, options: opts)
        XCTAssertEqual(gaps.first?.kind, .pause)
    }

    func testUnclassifiableGapIsDropout() {
        // Weder Koordinaten noch Distanzfeld → konservativ Dropout, impliedSpeed nil.
        let opts = TelemetryGaps.Options(minGap: 4, medianFactor: 0)
        let t = TelemetryTrack(samples: [
            TelemetrySample(time: 0),
            TelemetrySample(time: 7),
            TelemetrySample(time: 8)
        ], startDate: Date())
        let gaps = TelemetryGaps.gaps(in: t, options: opts)
        XCTAssertEqual(gaps.first?.kind, .dropout)
        XCTAssertNil(gaps.first?.impliedSpeed)
    }

    // MARK: - Lookup-Helfer

    func testGapContainingLookup() {
        let opts = TelemetryGaps.Options(minGap: 4, medianFactor: 0)
        let pts: [(TimeInterval, Double, Double)] = [(0, 0, 0), (7, lat(forMeters: 1), 0), (8, lat(forMeters: 1), 0)]
        let t = TelemetryTrack(samples: pts.map {
            TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
        }, startDate: Date())
        let gaps = TelemetryGaps.gaps(in: t, options: opts)

        XCTAssertNotNil(TelemetryGaps.gap(containing: 3.5, in: gaps))   // mitten in der Lücke
        XCTAssertNil(TelemetryGaps.gap(containing: 7.5, in: gaps))      // nach der Lücke
    }

    // MARK: - Bekannte Pausen (FIT-Timer-Events bevorzugt, Phase 10.3)

    func testKnownPauseOverridesImpliedSpeedHeuristic() {
        // ~200 m über 10 s → ~20 m/s: die Heuristik würde Dropout sagen. Ein
        // überlappendes FIT-Pausen-Intervall hat aber Vorrang → Pause.
        let opts = TelemetryGaps.Options(minGap: 4, medianFactor: 0)
        let pts: [(TimeInterval, Double, Double)] = [
            (0, 0, 0), (1, 0, 0),
            (11, lat(forMeters: 200), 0), (12, lat(forMeters: 210), 0)
        ]
        let samples = pts.map {
            TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
        }
        let gaps = TelemetryGaps.gaps(in: samples, knownPauses: [1.0...11.0], options: opts)
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?.kind, .pause)
        // impliedSpeed wird zur Diagnose dennoch berechnet (hoch, trotz Pause-Klassifik.).
        XCTAssertGreaterThan(gaps.first?.impliedSpeed ?? 0, 1)
    }

    func testKnownPausesEmptyForcesDropout() {
        // ~1 m über 7 s → Heuristik sähe Pause. FIT-Timer-Events liegen vor, melden
        // aber KEINE Pause (leere Liste) → die Lücke ist ein echter Dropout.
        let opts = TelemetryGaps.Options(minGap: 4, medianFactor: 0)
        let pts: [(TimeInterval, Double, Double)] = [
            (0, 0, 0), (1, 0, 0),
            (8, lat(forMeters: 1), 0), (9, lat(forMeters: 1), 0)
        ]
        let samples = pts.map {
            TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
        }
        let gaps = TelemetryGaps.gaps(in: samples, knownPauses: [], options: opts)
        XCTAssertEqual(gaps.first?.kind, .dropout)
    }

    func testKnownPauseNonOverlappingIsDropout() {
        // Pausen-Intervall existiert, überlappt die Lücke aber nicht → Dropout.
        let opts = TelemetryGaps.Options(minGap: 4, medianFactor: 0)
        let pts: [(TimeInterval, Double, Double)] = [
            (0, 0, 0), (1, 0, 0),
            (8, lat(forMeters: 1), 0), (9, lat(forMeters: 1), 0)
        ]
        let samples = pts.map {
            TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
        }
        let gaps = TelemetryGaps.gaps(in: samples, knownPauses: [100.0...110.0], options: opts)
        XCTAssertEqual(gaps.first?.kind, .dropout)
    }

    func testKnownPausesPropagateFromTrackInit() {
        // TelemetryTrack reicht knownPauses an den vorberechneten `gaps`-Pfad durch.
        let pts: [(TimeInterval, Double, Double)] = [
            (0, 0, 0), (1, 0, 0),
            (11, lat(forMeters: 200), 0), (12, lat(forMeters: 210), 0)
        ]
        let track = TelemetryTrack(
            samples: pts.map {
                TelemetrySample(time: $0.0, coordinate: .init(latitude: $0.1, longitude: $0.2))
            },
            startDate: Date(timeIntervalSince1970: 0),
            knownPauses: [1.0...11.0]
        )
        XCTAssertEqual(track.knownPauses, [1.0...11.0])
        XCTAssertEqual(track.gaps.first?.kind, .pause)
    }
}
