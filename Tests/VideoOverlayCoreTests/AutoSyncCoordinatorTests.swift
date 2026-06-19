import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class AutoSyncCoordinatorTests: XCTestCase {

    /// Aperiodisches, eventreiches Signal (Gauß-Glocken) — eindeutiger Peak.
    private func eventfulValue(_ t: Double) -> Double {
        let centers: [Double] = [3, 9.2, 14, 21.7, 30.1, 38.4, 45, 52.3, 60, 67.1, 73.5, 81, 88.8, 95.2]
        var v = 0.0
        for (i, c) in centers.enumerated() {
            let h = [1.0, 0.7, -0.8][i % 3]
            let w = 1.6 + Double(i % 4) * 0.4
            let d = (t - c) / w
            v += h * exp(-d * d)
        }
        return v
    }

    // MARK: - Absolute Offset-Rückgewinnung über die startTime-Achsen

    func testRecoversAbsoluteOffsetWithDistinctStartTimes() {
        // Aufbau: telemetrieZeit = videoTime + oTrue.
        // Referenz (Telemetrie, Speed-Kanal) startet bei abs. 100 s, Probe (Video)
        // bei Clip-Zeit 10 s. Der relative Korrelations-Lag muss über die
        // startTimes korrekt auf den absoluten Offset zurückgerechnet werden.
        let fs = 10.0
        let oTrue = 95.0          // = K + refStart - probeStart mit K=5, 100, 10
        let refStart = 100.0
        let probeStart = 10.0
        let k = 5.0

        // Track: Speed-Samples bei abs. Zeit refStart + lokalT; Wert = event(localT - K).
        let n = Int(120 * fs)
        let samples = (0..<n).map { i -> TelemetrySample in
            let localT = Double(i) / fs
            return TelemetrySample(time: refStart + localT, speed: eventfulValue(localT - k))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())

        // Probe (Video-Magnitude): event(localT), Clip-Zeit ab probeStart.
        let probePoints = (0..<n).map { i -> MotionSignal.Point in
            MotionSignal.Point(t: Double(i) / fs, value: eventfulValue(Double(i) / fs))
        }
        let probe = MotionSignal(points: probePoints, startTime: probeStart)

        let estimate = AutoSyncCoordinator.estimate(
            track: track, probes: [.motionMagnitude: probe]
        )
        let e = try! XCTUnwrap(estimate)
        XCTAssertEqual(e.offset, oTrue, accuracy: 0.2)
        XCTAssertEqual(e.channel, .motionMagnitude)
        XCTAssertGreaterThan(e.confidence, 0.6)
    }

    func testFindsShortClipDeepInLongTrackViaInitialOffset() {
        // Kurzer „Clip" (30 s) tief in einem langen Track (600 s). Ohne
        // `initialOffset` läge der wahre Lag (≈300 s) außerhalb des ±120-s-Fensters
        // um den Track-Anfang; mit dem Tier-0-Startwert wird er gefunden.
        let fs = 10.0
        let oTrue = 300.0      // telemetrieZeit = videoTime + 300
        let probeStart = 0.0

        // Track: 0…600 s Speed, Event-Form über die ganze Länge.
        let n = Int(600 * fs)
        let samples = (0..<n).map { i -> TelemetrySample in
            let t = Double(i) / fs
            return TelemetrySample(time: t, speed: eventfulValue(t - oTrue))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())

        // Probe: 30 s Clip mit event(t) (= telem-Event bei t + oTrue).
        let m = Int(30 * fs)
        let probe = MotionSignal(
            points: (0..<m).map { .init(t: Double($0) / fs, value: eventfulValue(Double($0) / fs)) },
            startTime: probeStart
        )

        // Ohne Hinweis (initialOffset 0, Default-maxLag) → kein Treffer am Anfang.
        let blind = AutoSyncCoordinator.estimate(track: track, probes: [.motionMagnitude: probe])
        XCTAssertNotEqual(blind?.offset ?? 0, oTrue, accuracy: 5)

        // Mit Tier-0-Startwert in der Nähe → exakter Treffer.
        let guided = AutoSyncCoordinator.estimate(
            track: track, probes: [.motionMagnitude: probe], initialOffset: 290
        )
        let e = try! XCTUnwrap(guided)
        XCTAssertEqual(e.offset, oTrue, accuracy: 0.3)
        XCTAssertGreaterThan(e.confidence, 0.5)
    }

    // MARK: - Kanalwahl

    func testPicksHigherConfidenceChannel() {
        let fs = 10.0
        let count = Int(120 * fs)

        // Track mit Speed (für Magnitude) und Koordinaten (für Turn-Rate).
        // Speed-Signal sauber zum Magnitude-Probe passend, Turn-Rate kaum nutzbar
        // (Geradeausfahrt) → Magnitude muss gewinnen.
        var samples: [TelemetrySample] = []
        var lon = 11.0
        for i in 0..<count {
            let t = Double(i) / fs
            lon += 0.00001   // monotone Geradeausfahrt → kaum Kursänderung
            samples.append(TelemetrySample(
                time: t,
                coordinate: CLLocationCoordinate2D(latitude: 48.0, longitude: lon),
                speed: eventfulValue(t)
            ))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())

        let magnitudeProbe = MotionSignal(points: (0..<count).map {
            .init(t: Double($0) / fs, value: eventfulValue(Double($0) / fs))
        })
        // Pan-Probe: Rauschen, soll nicht gewinnen.
        var seed: UInt64 = 0xC0FFEE
        func rng() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        let panProbe = MotionSignal(points: (0..<count).map { .init(t: Double($0) / fs, value: rng()) })

        let estimate = AutoSyncCoordinator.estimate(
            track: track,
            probes: [.motionMagnitude: magnitudeProbe, .horizontalPan: panProbe]
        )
        let e = try! XCTUnwrap(estimate)
        XCTAssertEqual(e.channel, .motionMagnitude)
    }

    // MARK: - Robustheit

    func testReturnsNilWhenNoChannelUsable() {
        // Track ohne Speed/Koordinaten → keine Referenzkanäle baubar.
        let track = TelemetryTrack(
            samples: (0..<50).map { TelemetrySample(time: TimeInterval($0)) },
            startDate: Date()
        )
        let probe = MotionSignal(points: (0..<50).map { .init(t: Double($0), value: Double($0)) })
        XCTAssertNil(AutoSyncCoordinator.estimate(track: track, probes: [.motionMagnitude: probe]))
    }

    func testReturnsNilForEmptyProbes() {
        let track = TelemetryTrack(
            samples: (0..<50).map { TelemetrySample(time: TimeInterval($0), speed: Double($0)) },
            startDate: Date()
        )
        XCTAssertNil(AutoSyncCoordinator.estimate(track: track, probes: [:]))
    }

    func testChannelMapping() {
        XCTAssertEqual(VideoMotionChannel.motionMagnitude.referenceChannel, .speed)
        XCTAssertEqual(VideoMotionChannel.horizontalPan.referenceChannel, .turnRate)
    }
}
