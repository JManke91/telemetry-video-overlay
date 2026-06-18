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

    func testGapSnapsToNearerSample() throws {
        // Große Lücke (60 s) zwischen zwei Samples → nicht interpolieren.
        let track = TelemetryTrack(
            samples: [
                TelemetrySample(time: 0, speed: 0, distance: 0),
                TelemetrySample(time: 60, speed: 30, distance: 1000)
            ],
            startDate: Date(timeIntervalSince1970: 0)
        )
        // t = 20 näher an Sample 0.
        let near0 = try XCTUnwrap(track.sample(at: 20, maxGap: 5))
        XCTAssertEqual(near0.speed ?? -1, 0, accuracy: 1e-9)
        // t = 50 näher an Sample 1.
        let near1 = try XCTUnwrap(track.sample(at: 50, maxGap: 5))
        XCTAssertEqual(near1.speed ?? -1, 30, accuracy: 1e-9)
    }

    func testGapWithinToleranceInterpolates() throws {
        let track = TelemetryTrack(
            samples: [
                TelemetrySample(time: 0, speed: 0),
                TelemetrySample(time: 4, speed: 40)
            ],
            startDate: Date(timeIntervalSince1970: 0)
        )
        let s = try XCTUnwrap(track.sample(at: 2, maxGap: 5))
        XCTAssertEqual(s.speed ?? -1, 20, accuracy: 1e-9)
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
