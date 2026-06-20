import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class TelemetryInterpolationTests: XCTestCase {

    /// Einfacher Track: 0,10,20 s mit linear steigenden Werten.
    private func linearTrack() -> TelemetryTrack {
        TelemetryTrack(
            samples: [
                TelemetrySample(time: 0, coordinate: .init(latitude: 0, longitude: 0),
                                altitude: 100, speed: 0, distance: 0,
                                heartRate: 100, power: 0, cadence: 0),
                TelemetrySample(time: 10, coordinate: .init(latitude: 1, longitude: 2),
                                altitude: 110, speed: 10, distance: 100,
                                heartRate: 120, power: 200, cadence: 80),
                TelemetrySample(time: 20, coordinate: .init(latitude: 2, longitude: 4),
                                altitude: 120, speed: 20, distance: 300,
                                heartRate: 140, power: 400, cadence: 90)
            ],
            startDate: Date(timeIntervalSince1970: 0)
        )
    }

    func testEmptyTrackReturnsNil() {
        let track = TelemetryTrack(samples: [], startDate: Date())
        XCTAssertNil(track.sample(at: 5))
    }

    func testExactSampleTime() throws {
        let s = try XCTUnwrap(linearTrack().sample(at: 10))
        XCTAssertEqual(s.speed ?? -1, 10, accuracy: 1e-9)
        XCTAssertEqual(s.distance ?? -1, 100, accuracy: 1e-9)
        XCTAssertEqual(s.heartRate ?? -1, 120, accuracy: 1e-9)
    }

    func testLinearMidpoint() throws {
        // t = 5 → genau zwischen Sample 0 und 1.
        let s = try XCTUnwrap(linearTrack().sample(at: 5))
        XCTAssertEqual(s.time, 5, accuracy: 1e-9)
        XCTAssertEqual(s.speed ?? -1, 5, accuracy: 1e-9)
        XCTAssertEqual(s.distance ?? -1, 50, accuracy: 1e-9)
        XCTAssertEqual(s.altitude ?? -1, 105, accuracy: 1e-9)
        XCTAssertEqual(s.heartRate ?? -1, 110, accuracy: 1e-9)
        XCTAssertEqual(s.coordinate?.latitude ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.coordinate?.longitude ?? -1, 1.0, accuracy: 1e-9)
    }

    func testNonUniformSegmentFraction() throws {
        // t = 15 → Mitte zwischen Sample 1 (10) und 2 (20); distance 100→300.
        let s = try XCTUnwrap(linearTrack().sample(at: 15))
        XCTAssertEqual(s.distance ?? -1, 200, accuracy: 1e-9)
        XCTAssertEqual(s.power ?? -1, 300, accuracy: 1e-9)
    }

    func testOffsetShiftsMapping() throws {
        // videoTime 0 mit offset 5 → telemetrieZeit 5.
        let s = try XCTUnwrap(linearTrack().sample(at: 0, offset: 5))
        XCTAssertEqual(s.speed ?? -1, 5, accuracy: 1e-9)
    }

    func testNegativeOffsetClampsToStart() throws {
        // videoTime 0, offset -100 → vor Trackbeginn → erster Sample.
        let s = try XCTUnwrap(linearTrack().sample(at: 0, offset: -100))
        XCTAssertEqual(s.speed ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(s.distance ?? -1, 0, accuracy: 1e-9)
    }

    func testClampAfterEnd() throws {
        let s = try XCTUnwrap(linearTrack().sample(at: 999))
        XCTAssertEqual(s.speed ?? -1, 20, accuracy: 1e-9)
        XCTAssertEqual(s.distance ?? -1, 300, accuracy: 1e-9)
    }

    /// Dichter 1-Hz-Track mit einer großen Lücke, über die der Fahrer **weit** kam
    /// (hohe implizite Geschw.) → Dropout. Mitten in der Lücke wird **nicht**
    /// interpoliert, sondern das zeitlich nähere reale Sample gehalten.
    private func dropoutTrack() -> TelemetryTrack {
        TelemetryTrack(
            samples: [
                TelemetrySample(time: 0, speed: 28, distance: 0),
                TelemetrySample(time: 1, speed: 28, distance: 28),
                TelemetrySample(time: 2, speed: 28, distance: 56),
                // 58-s-Lücke, ~1,6 km zurückgelegt → ~28 m/s → Dropout.
                TelemetrySample(time: 60, speed: 30, distance: 1680),
                TelemetrySample(time: 61, speed: 30, distance: 1710),
                TelemetrySample(time: 62, speed: 30, distance: 1740)
            ],
            startDate: Date(timeIntervalSince1970: 0)
        )
    }

    func testDropoutGapHoldsNearerSample() throws {
        let track = dropoutTrack()
        XCTAssertEqual(track.gaps.count, 1)
        XCTAssertEqual(track.gaps.first?.kind, .dropout)
        // t = 10 näher an Sample bei 2 s → Wert halten, nicht interpolieren.
        let near0 = try XCTUnwrap(track.sample(at: 10))
        XCTAssertEqual(near0.speed ?? -1, 28, accuracy: 1e-9)
        XCTAssertEqual(near0.distance ?? -1, 56, accuracy: 1e-9)
        // t = 55 näher an Sample bei 60 s.
        let near1 = try XCTUnwrap(track.sample(at: 55))
        XCTAssertEqual(near1.speed ?? -1, 30, accuracy: 1e-9)
        XCTAssertEqual(near1.distance ?? -1, 1680, accuracy: 1e-9)
    }

    /// Dichter Track mit einem **Stillstand** (Auto-Pause): über 30 s kaum Strecke
    /// → Pause. In der Lücke: speed/cadence/power = 0, Distanz/Höhe/Position
    /// eingefroren auf das Sample **vor** der Pause, HR linear überbrückt.
    private func pauseTrack() -> TelemetryTrack {
        TelemetryTrack(
            samples: [
                TelemetrySample(time: 0, coordinate: .init(latitude: 1, longitude: 1),
                                altitude: 200, speed: 8, distance: 100, grade: 3,
                                heartRate: 150, power: 220, cadence: 85),
                TelemetrySample(time: 1, coordinate: .init(latitude: 1, longitude: 1),
                                altitude: 200, speed: 6, distance: 105, grade: 3,
                                heartRate: 148, power: 180, cadence: 80),
                // 30-s-Pause: Position praktisch unverändert → implizite Geschw. ~0.
                TelemetrySample(time: 32, coordinate: .init(latitude: 1, longitude: 1),
                                altitude: 200, speed: 7, distance: 110, grade: 3,
                                heartRate: 120, power: 200, cadence: 82),
                TelemetrySample(time: 33, coordinate: .init(latitude: 1.0001, longitude: 1),
                                altitude: 201, speed: 9, distance: 121, grade: 3,
                                heartRate: 125, power: 210, cadence: 84)
            ],
            startDate: Date(timeIntervalSince1970: 0)
        )
    }

    func testPauseGapYieldsStandstillSample() throws {
        let track = pauseTrack()
        XCTAssertEqual(track.gaps.count, 1)
        XCTAssertEqual(track.gaps.first?.kind, .pause)

        // Mitten in der Pause (t = 16, Bracket [1 s, 32 s]).
        let s = try XCTUnwrap(track.sample(at: 16))
        // Raten stehen.
        XCTAssertEqual(s.speed ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(s.power ?? -1, 0, accuracy: 1e-9)
        XCTAssertEqual(s.cadence ?? -1, 0, accuracy: 1e-9)
        // Kumulative Felder eingefroren auf das Sample vor der Pause (t = 1 s).
        XCTAssertEqual(s.distance ?? -1, 105, accuracy: 1e-9)
        XCTAssertEqual(s.altitude ?? -1, 200, accuracy: 1e-9)
        XCTAssertEqual(s.grade ?? -1, 3, accuracy: 1e-9)
        XCTAssertEqual(s.coordinate?.latitude ?? -1, 1, accuracy: 1e-9)
        // HR linear über die Lücke (148 → 120 bei f = 15/31).
        XCTAssertEqual(s.heartRate ?? -1, 148 + (120 - 148) * (15.0 / 31.0), accuracy: 1e-6)
    }

    func testExactSampleTimesInsideGapBracketStayReal() throws {
        // An den realen Sample-Zeiten selbst (nicht im Inneren) liefern wir den
        // echten Messwert, nicht das Synthetikum.
        let track = pauseTrack()
        let before = try XCTUnwrap(track.sample(at: 1))
        XCTAssertEqual(before.speed ?? -1, 6, accuracy: 1e-9)
        let after = try XCTUnwrap(track.sample(at: 32))
        XCTAssertEqual(after.speed ?? -1, 7, accuracy: 1e-9)
    }

    func testOptionalFieldFallsBackToPresentSide() throws {
        // Power nur im zweiten Sample vorhanden.
        let track = TelemetryTrack(
            samples: [
                TelemetrySample(time: 0, speed: 0, power: nil),
                TelemetrySample(time: 10, speed: 10, power: 250)
            ],
            startDate: Date(timeIntervalSince1970: 0)
        )
        let s = try XCTUnwrap(track.sample(at: 5))
        XCTAssertEqual(s.speed ?? -1, 5, accuracy: 1e-9)
        // Eine Seite nil → vorhandene Seite übernehmen, nicht 125.
        XCTAssertEqual(s.power ?? -1, 250, accuracy: 1e-9)
    }

    func testManyExactLookupsViaBinarySearch() throws {
        // Größerer Track: jeder exakte Zeitpunkt muss seinen Wert zurückgeben.
        let samples = (0..<1000).map {
            TelemetrySample(time: TimeInterval($0), speed: Double($0))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date(timeIntervalSince1970: 0))
        for i in stride(from: 0, to: 1000, by: 137) {
            let s = try XCTUnwrap(track.sample(at: TimeInterval(i)))
            XCTAssertEqual(s.speed ?? -1, Double(i), accuracy: 1e-9)
        }
    }
}

/// Regression auf der echten `evening-ride`-Fixture (Strava-GPX einer Edge-840-
/// Fahrt mit 36 Aufnahme-Lücken durch Garmin Auto-Pause). Vor Phase 10.2
/// interpolierte `sample(at:)` über die Stillstand-Lücken und zeigte eine
/// Geister-Geschwindigkeit (~7–11 km/h); jetzt muss jeder Pausen-Mittelpunkt
/// **0 km/h** liefern, ohne dass Distanz/Höhe springen.
final class TelemetryGapRegressionTests: XCTestCase {
    private func eveningRide() throws -> TelemetryTrack {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "evening-ride", withExtension: "gpx", subdirectory: "Fixtures"))
        return TelemetryDerivation.derive(try GPXTelemetryParser().parse(contentsOf: url))
    }

    func testEveningRidePausesYieldZeroSpeed() throws {
        let track = try eveningRide()
        let pauses = track.gaps.filter { $0.kind == .pause }
        XCTAssertFalse(pauses.isEmpty, "Fixture sollte Auto-Pause-Lücken enthalten")

        for gap in pauses {
            let mid = (gap.range.lowerBound + gap.range.upperBound) / 2
            let s = try XCTUnwrap(track.sample(at: mid))
            // Kern des Fixes: am Stillstand 0 m/s statt Geister-Geschwindigkeit.
            XCTAssertEqual(s.speed ?? -1, 0, accuracy: 1e-9)
            // Kumulative Distanz darf nicht über die Lücke „weiterlaufen".
            if let dBefore = gap.before.distance, let d = s.distance {
                XCTAssertEqual(d, dBefore, accuracy: 1e-6)
            }
        }
    }

    /// Der **gefilmte Stopp** aus dem Nutzer-Report: bei Offset +2709 s zeigte der
    /// Tacho ~7 km/h statt 0. Die 7-s-Auto-Pause-Lücke `2704…2711 s` hatte durch
    /// GPS-Drift eine implizite Geschw. von 0,92 m/s und wurde mit der alten
    /// 0,8-m/s-Schwelle als **Dropout** (Wert halten) fehlklassifiziert. Mit der
    /// 1,4-m/s-Schwelle ist sie eine **Pause** → 0 km/h. Echte Dropouts derselben
    /// Fahrt (8,4 & 12,3 m/s) bleiben Dropouts.
    func testFilmedStopAtOffset2709IsPause() throws {
        let track = try eveningRide()

        let stop = try XCTUnwrap(
            track.gaps.first { $0.range.contains(2707) },
            "Erwartete Auto-Pause-Lücke um 2707 s")
        XCTAssertEqual(stop.kind, .pause, "GPS-Drift-Stopp (impl. 0,92 m/s) muss Pause sein")

        // Was der Overlay am Clip-Anfang zeigt (Video­zeit 0 bei Offset +2709).
        let atClipStart = try XCTUnwrap(track.sample(at: 0, offset: 2709))
        XCTAssertEqual(atClipStart.speed ?? -1, 0, accuracy: 1e-9,
                       "Tacho am gefilmten Stopp muss 0 sein, keine Geister-Geschwindigkeit")

        // Echte Bewegungs-Dropouts (großer Versatz) bleiben Dropouts.
        let movingDropouts = track.gaps.filter { ($0.impliedSpeed ?? 0) > 5 }
        XCTAssertFalse(movingDropouts.isEmpty)
        XCTAssertTrue(movingDropouts.allSatisfy { $0.kind == .dropout })
    }
}

final class TelemetryCoverageTests: XCTestCase {
    /// Track 0…100 s.
    private func makeTrack() -> TelemetryTrack {
        TelemetryTrack(
            samples: (0...100).map { TelemetrySample(time: TimeInterval($0)) },
            startDate: Date(timeIntervalSince1970: 0)
        )
    }

    func testFullCoverageWhenVideoInsideTrack() {
        // 60-s-Video, Offset 0 → liegt komplett im 100-s-Track.
        XCTAssertEqual(makeTrack().coverage(ofVideoDuration: 60, offset: 0), 1, accuracy: 1e-9)
    }

    func testPartialCoverageWhenVideoRunsPastTrackEnd() {
        // 60-s-Video startet bei Telemetrie-Sekunde 80 → nur 20 s (bis 100) gedeckt.
        XCTAssertEqual(makeTrack().coverage(ofVideoDuration: 60, offset: 80), 20.0 / 60.0, accuracy: 1e-9)
    }

    func testNoCoverageWhenOffsetMovesTrackOutOfRange() {
        // Video startet weit hinter dem Track-Ende → keine Überlappung.
        XCTAssertEqual(makeTrack().coverage(ofVideoDuration: 60, offset: 500), 0, accuracy: 1e-9)
        // Auch negativ (Video endet vor Track-Beginn).
        XCTAssertEqual(makeTrack().coverage(ofVideoDuration: 60, offset: -500), 0, accuracy: 1e-9)
    }

    func testEmptyTrackReportsFullCoverageToAvoidFalseWarning() {
        let empty = TelemetryTrack(samples: [], startDate: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(empty.coverage(ofVideoDuration: 60, offset: 0), 1, accuracy: 1e-9)
    }
}

final class VideoSyncTests: XCTestCase {
    func testAutoOffsetSign() {
        let trackStart = Date(timeIntervalSince1970: 1000)
        // Video startete 30 s nach Aktivitätsbeginn.
        let videoStart = Date(timeIntervalSince1970: 1030)
        XCTAssertEqual(VideoSync.autoOffset(videoStart: videoStart, trackStart: trackStart), 30, accuracy: 1e-9)
    }

    func testTotalOffsetCombines() {
        let sync = VideoSync(autoOffset: 30, manualOffset: -2.5)
        XCTAssertEqual(sync.totalOffset, 27.5, accuracy: 1e-9)
    }

    func testAutoOffsetAppliedToInterpolation() throws {
        // Track startet bei t=0; Video begann 30 s später → bei videoTime 0
        // wollen wir Telemetrie-Sekunde 30 sehen.
        let track = TelemetryTrack(
            samples: (0...60).map { TelemetrySample(time: TimeInterval($0), speed: Double($0)) },
            startDate: Date(timeIntervalSince1970: 1000)
        )
        let sync = VideoSync(autoOffset: 30)
        let s = try XCTUnwrap(track.sample(at: 0, offset: sync.totalOffset))
        XCTAssertEqual(s.speed ?? -1, 30, accuracy: 1e-9)
    }
}
