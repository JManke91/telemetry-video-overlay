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

    // MARK: - Extra-Suchmitten (Phase 9.6f, ±1 h gegen TZ/DST)

    func testFindsOffsetOneHourOffViaExtraCenter() {
        // Der Zeitstempel-Prior ist um exakt 1 h daneben (DST-Patzer): der wahre
        // Offset ist +3600 s, gesucht wird aber um 0 mit nur ±30 s. Erst die
        // Extra-Suchmitte bei +3600 findet ihn.
        let fs = 10.0
        let oTrue = 3600.0

        // Track nur in der Nähe des wahren Offsets (spart Samples): speed(t) =
        // event(t − oTrue), Zeiten absolut um 3600.
        let lo = Int((oTrue - 50) * fs), hi = Int((oTrue + 100) * fs)
        let samples = (lo...hi).map { i -> TelemetrySample in
            let t = Double(i) / fs
            return TelemetrySample(time: t, speed: eventfulValue(t - oTrue))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())

        // Probe: 30-s-Clip, event(t') ab Clip-Zeit 0.
        let m = Int(30 * fs)
        let probe = MotionSignal(points: (0..<m).map { .init(t: Double($0) / fs, value: eventfulValue(Double($0) / fs)) })

        // Ohne Extra-Mitte: enges ±30-s-Fenster um den falschen Prior (0) → kein
        // Überlapp mit dem Track (beginnt erst bei ~3550 s) → kein Ergebnis.
        let withoutExtra = AutoSyncCoordinator.estimate(
            track: track, probes: [.motionMagnitude: probe],
            initialOffset: 0, options: .init(maxLag: 30))
        XCTAssertNotEqual(withoutExtra?.offset ?? 0, oTrue, accuracy: 5)

        // Mit Extra-Mitte +3600 → exakter Treffer.
        let withExtra = try! XCTUnwrap(AutoSyncCoordinator.estimate(
            track: track, probes: [.motionMagnitude: probe],
            initialOffset: 0, extraCenterOffsets: [3600, -3600], options: .init(maxLag: 30)))
        XCTAssertEqual(withExtra.offset, oTrue, accuracy: 0.5)
    }

    func testStrongCentralIsNotOverriddenByExtraCenter() {
        // Fix (ii), AUTOSYNC §8.6: zwei gleich starke Locks — am zentralen Prior UND
        // 1 h entfernt. Der zentrale (vertrauenswürdige) Lock muss gewinnen; eine
        // ±1-h-Mitte darf einen *ebenbürtigen* Treffer NICHT überstimmen (nur einen
        // entscheidend stärkeren). Sonst snappte ein Schein-Peak den Nutzer 1 h weg.
        let fs = 10.0
        var samples: [TelemetrySample] = []
        // Region A um den Prior (Offset 0): event(t).
        for i in 0...Int(160 * fs) {
            let t = Double(i) / fs
            samples.append(TelemetrySample(time: t, speed: eventfulValue(t)))
        }
        // Region B exakt 1 h später, gleiche Form: event(t − 3600).
        for i in Int(3560 * fs)...Int(3720 * fs) {
            let t = Double(i) / fs
            samples.append(TelemetrySample(time: t, speed: eventfulValue(t - 3600)))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())
        let probe = MotionSignal(points: (0..<Int(120 * fs)).map {
            .init(t: Double($0) / fs, value: eventfulValue(Double($0) / fs))
        })

        let e = try! XCTUnwrap(AutoSyncCoordinator.estimate(
            track: track, probes: [.motionMagnitude: probe],
            initialOffset: 0, extraCenterOffsets: [3600, -3600], options: .init(maxLag: 30)))
        XCTAssertEqual(e.offset, 0, accuracy: 5)            // zentraler Lock gewinnt
        XCTAssertNotEqual(e.offset, 3600, accuracy: 100)    // nicht zur +1-h-Mitte gesnappt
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
        XCTAssertEqual(VideoMotionChannel.cameraIMU.referenceChannel, .turnRate)
    }

    // MARK: - Eingebettete Kamera-IMU als Probe (Phase 9.4, „IMU-Cross-Correlation")

    func testRecoversOffsetFromCameraIMUAgainstTurnRate() {
        // Aufbau: telemetrieZeit = videoTime + oTrue. Der Track ist eine kurvige
        // Fahrt, deren Kursänderungsrate die eventreiche Form um `oTrue` trägt; die
        // Kamera-IMU-Probe trägt dieselbe Form ab Clip-Zeit 0. Beide Kanäle nehmen
        // den Betrag (|dΨ/dt| bzw. |Drehrate|) → formgleich, korrelierbar.
        let fs = 10.0
        let oTrue = 8.0
        let n = Int(120 * fs)

        // Kurvige Polylinie: Kurs integriert eine eventförmige Drehrate auf.
        var lat = 48.0, lon = 11.0, heading = 0.0
        let stepMeters = 4.0
        var samples: [TelemetrySample] = []
        samples.reserveCapacity(n)
        for i in 0..<n {
            let t = Double(i) / fs
            samples.append(TelemetrySample(
                time: t,
                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                speed: 10
            ))
            heading += eventfulValue(t - oTrue) * 0.03   // Drehrate ∝ event(t − oTrue)
            lat += stepMeters * cos(heading) / 111_111
            lon += stepMeters * sin(heading) / (111_111 * cos(lat * .pi / 180))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())

        // IMU-Probe: |Drehrate| ab Clip-Zeit 0 = |event(t')|.
        let probe = MotionSignal(points: (0..<n).map {
            .init(t: Double($0) / fs, value: abs(eventfulValue(Double($0) / fs)))
        })

        let e = try! XCTUnwrap(AutoSyncCoordinator.estimate(
            track: track, probes: [.cameraIMU: probe],
            initialOffset: oTrue, options: .init(maxLag: 30)
        ))
        XCTAssertEqual(e.channel, .cameraIMU)
        XCTAssertEqual(e.offset, oTrue, accuracy: 0.5)
    }

    // MARK: - Mehrfenster-Konsens / Gate (Phase 9.6c)

    func testCleanLockPassesJointGate() {
        let fs = 10.0
        let count = Int(120 * fs)
        let samples = (0..<count).map { i -> TelemetrySample in
            let t = Double(i) / fs
            return TelemetrySample(time: t, speed: eventfulValue(t - 2.0))
        }
        let track = TelemetryTrack(samples: samples, startDate: Date())
        let probe = MotionSignal(points: (0..<count).map { .init(t: Double($0) / fs, value: eventfulValue(Double($0) / fs)) })

        let e = try! XCTUnwrap(AutoSyncCoordinator.estimate(
            track: track, probes: [.motionMagnitude: probe], options: .init(maxLag: 30)))
        XCTAssertTrue(e.accepted)
        XCTAssertEqual(e.offset, 2.0, accuracy: 0.1)
        XCTAssertGreaterThan(e.consensus.windowCount, 5)
    }

    func testNoiseProbeIsRejectedByGate() {
        // Sauberer Speed-Track, aber das Video-Bewegungssignal ist reines Rauschen
        // → kein stabiler Lock → Joint-Gate scheitert → niedrige Konfidenz.
        let fs = 10.0
        let count = Int(120 * fs)
        let samples = (0..<count).map { TelemetrySample(time: Double($0) / fs, speed: eventfulValue(Double($0) / fs)) }
        let track = TelemetryTrack(samples: samples, startDate: Date())

        var seed: UInt64 = 0xBADF00D
        func rng() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        let probe = MotionSignal(points: (0..<count).map { .init(t: Double($0) / fs, value: rng()) })

        let e = try! XCTUnwrap(AutoSyncCoordinator.estimate(
            track: track, probes: [.motionMagnitude: probe], options: .init(maxLag: 30)))
        XCTAssertFalse(e.accepted)
        XCTAssertEqual(VideoSync.confidenceLevel(e.confidence), .low)
    }
}
