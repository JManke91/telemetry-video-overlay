import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class StopGoEventAlignerTests: XCTestCase {

    // MARK: - Hilfen

    /// Flow-Magnitude-Probe: `rest` s Ruhe (~0), dann lineare Rampe auf `peak` über
    /// `rampDur` s, danach konstant hoch. 10 Hz, kleines deterministisches Wackeln.
    private func videoSignal(
        rest: Double, rampDur: Double, tail: Double,
        restLevel: Double = 0.2, peak: Double = 10, startTime: Double = 0
    ) -> MotionSignal {
        var pts: [MotionSignal.Point] = []
        let dt = 0.1
        var t = 0.0
        let total = rest + rampDur + tail
        while t <= total + 1e-9 {
            let v: Double
            if t < rest {
                v = restLevel + 0.02 * (t.truncatingRemainder(dividingBy: 0.3)) // minimales Wackeln
            } else if t < rest + rampDur {
                v = restLevel + (peak - restLevel) * (t - rest) / rampDur
            } else {
                v = peak
            }
            pts.append(.init(t: t, value: v))
            t += dt
        }
        return MotionSignal(points: pts, startTime: startTime)
    }

    /// Telemetrie mit Speed-Samples (1 Hz). `stopUntil` s bei 0, dann Rampe auf
    /// `cruise` m/s über `rampDur` s, danach konstant.
    private func speedTrack(stopUntil: Double, rampDur: Double, total: Double, cruise: Double = 8) -> TelemetryTrack {
        var samples: [TelemetrySample] = []
        var t = 0.0
        while t <= total + 1e-9 {
            let v: Double
            if t < stopUntil { v = 0 }
            else if t < stopUntil + rampDur { v = cruise * (t - stopUntil) / rampDur }
            else { v = cruise }
            samples.append(TelemetrySample(time: t, speed: v))
            t += 1
        }
        return TelemetryTrack(samples: samples, startDate: Date(timeIntervalSince1970: 0))
    }

    // MARK: - Sauberer Stopp→Anfahr: scharfes Match, hohe Konfidenz

    func testCleanStopGoAlignsAndHighConfidence() {
        // Video: 4 s Ruhe, dann Anfahr-Rampe (Bewegungsbeginn ~ t=4, clip-relativ).
        let video = videoSignal(rest: 4, rampDur: 2, tail: 4)
        // GPS: steht bis t=24, fährt dann an (Speed-Departure ~ t=24).
        let track = speedTrack(stopUntil: 24, rampDur: 4, total: 60)

        let e = try! XCTUnwrap(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 20))
        // offset = t_GPS_departure − t_video_motion ≈ 24 − 4 = 20.
        XCTAssertEqual(e.offset, 20, accuracy: 1.5)
        XCTAssertFalse(e.fromPauseGap)             // Speed-Nulldurchgang, scharf
        XCTAssertEqual(e.departureCount, 1)
        // Scharfes Event ⇒ mind. „mittlere" Konfidenz. Der ehrliche multiplikative
        // Boden (1-Hz-Speed-Span ~1 s + endliche Anfahr-Rampe) deckelt einen
        // Einzel-Schätzer hier bei ~mittel — die Fusion (9.7) hebt erst ≥2 Stimmen.
        XCTAssertGreaterThan(e.confidence, 0.55)
    }

    // MARK: - Auto-Pause-Lücke (Garmin schreibt 0 km/h nicht) → Departure aus der Lücke

    func testPauseGapDepartureIsDetectedButLessConfident() {
        // Fahrer fährt, steht (Lücke ohne 0-Samples), fährt weiter — Koordinaten dicht
        // beieinander über die Lücke ⇒ als Pause klassifiziert.
        let c0 = CLLocationCoordinate2D(latitude: 48, longitude: 11)
        let c1 = CLLocationCoordinate2D(latitude: 48.00003, longitude: 11) // ~3 m → impliedSpeed klein
        var samples: [TelemetrySample] = []
        for t in stride(from: 0.0, to: 20.0, by: 1.0) {
            samples.append(TelemetrySample(time: t, coordinate: c0, speed: 6))
        }
        // 8-s-Lücke (> Schwelle), Stillstand: keine Samples bei 20…28.
        for t in stride(from: 28.0, through: 50.0, by: 1.0) {
            samples.append(TelemetrySample(time: t, coordinate: c1, speed: 6))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(track.gaps.contains { $0.kind == .pause }, "Lücke muss als Pause erkannt sein")

        let video = videoSignal(rest: 4, rampDur: 2, tail: 4)
        // Departure aus der Lücke liegt am Lücken-Ende (t=28). offset ≈ 28 − 4 = 24.
        let e = try! XCTUnwrap(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 24))
        XCTAssertEqual(e.gpsDeparture, 28, accuracy: 0.01)
        XCTAssertTrue(e.fromPauseGap)
        XCTAssertEqual(e.offset, 24, accuracy: 1.5)
        // Hysterese-Span dämpft die Konfidenz gegenüber dem scharfen Speed-Fall.
        XCTAssertGreaterThan(e.span, 1)
        XCTAssertLessThan(e.confidence, 0.85)
    }

    // MARK: - Clip startet bereits in Bewegung → kein eingefangener Stopp → keine Stimme

    func testNoLeadingRestReturnsNil() {
        // Video startet auf hohem Niveau (kein Ruhe-Plateau).
        let video = videoSignal(rest: 0, rampDur: 0.5, tail: 8)
        let track = speedTrack(stopUntil: 10, rampDur: 4, total: 40)
        XCTAssertNil(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 8))
    }

    // MARK: - Flaches Video (Konstantfahrt, kein Event) → nil

    func testFlatVideoReturnsNil() {
        let pts = stride(from: 0.0, through: 10.0, by: 0.1).map { MotionSignal.Point(t: $0, value: 5) }
        let video = MotionSignal(points: pts, startTime: 0)
        let track = speedTrack(stopUntil: 10, rampDur: 4, total: 40)
        XCTAssertNil(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 0))
    }

    // MARK: - Telemetrie ohne Departure (durchgehend fahrend) → nil

    func testNoGPSDepartureReturnsNil() {
        let video = videoSignal(rest: 4, rampDur: 2, tail: 4)
        // Durchgehend > goSpeed, nie gestoppt.
        let samples = stride(from: 0.0, through: 60.0, by: 1.0).map { TelemetrySample(time: $0, speed: 8) }
        let track = TelemetryTrack(samples: samples, startDate: Date(timeIntervalSince1970: 0))
        XCTAssertNil(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 20))
    }

    // MARK: - Mehrere Stopps: der Prior wählt das richtige Departure

    func testMultipleStopsDisambiguatedByPrior() {
        // Steht 0…10, fährt, steht 30…40, fährt wieder → zwei Speed-Departures (~10, ~40).
        var samples: [TelemetrySample] = []
        for t in stride(from: 0.0, through: 60.0, by: 1.0) {
            let v: Double
            switch t {
            case ..<10: v = 0
            case 10..<30: v = 8
            case 30..<40: v = 0
            default: v = 8
            }
            samples.append(TelemetrySample(time: t, speed: v))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date(timeIntervalSince1970: 0))
        let video = videoSignal(rest: 4, rampDur: 2, tail: 4) // Bewegungsbeginn ~ t=4

        // Prior nahe dem zweiten Departure (~40 − 4 = 36).
        let late = try! XCTUnwrap(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 36))
        XCTAssertEqual(late.gpsDeparture, 40, accuracy: 1.0)
        XCTAssertEqual(late.departureCount, 2)

        // Prior nahe dem ersten Departure (~10 − 4 = 6).
        let early = try! XCTUnwrap(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 6))
        XCTAssertEqual(early.gpsDeparture, 10, accuracy: 1.0)
    }

    // MARK: - Departure jenseits maxDeviation um den Prior → keine Stimme

    func testDepartureOutsidePriorWindowReturnsNil() {
        let video = videoSignal(rest: 4, rampDur: 2, tail: 4)
        let track = speedTrack(stopUntil: 24, rampDur: 4, total: 60) // Departure → offset ~20
        let opts = StopGoEventAligner.Options(maxDeviation: 5)
        // Prior 200 s weit weg vom einzigen Offset (~20) ⇒ außerhalb des Fensters.
        XCTAssertNil(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 200, options: opts))
    }

    // MARK: - GPS-Speed-Nachlauf wird vom Offset abgezogen

    func testGPSSpeedLagShiftsOffset() {
        let video = videoSignal(rest: 4, rampDur: 2, tail: 4)
        let track = speedTrack(stopUntil: 24, rampDur: 4, total: 60)
        let base = try! XCTUnwrap(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 20))
        let lagged = try! XCTUnwrap(StopGoEventAligner.estimate(
            videoMotion: video, track: track, prior: 20,
            options: StopGoEventAligner.Options(gpsSpeedLag: 2.5)
        ))
        XCTAssertEqual(lagged.offset, base.offset - 2.5, accuracy: 0.01)
    }

    // MARK: - Zu wenige Punkte → nil

    func testTooFewVideoPointsReturnsNil() {
        let video = MotionSignal(points: [.init(t: 0, value: 0), .init(t: 1, value: 5)], startTime: 0)
        let track = speedTrack(stopUntil: 10, rampDur: 4, total: 40)
        XCTAssertNil(StopGoEventAligner.estimate(videoMotion: video, track: track, prior: 0))
    }
}
