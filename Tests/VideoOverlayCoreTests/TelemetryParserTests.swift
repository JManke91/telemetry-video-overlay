import XCTest
import CoreLocation
import FitDataProtocol
@testable import VideoOverlayCore

final class TelemetryParserTests: XCTestCase {

    // MARK: - Fixture-Zugriff

    private func fixtureURL(_ name: String, _ ext: String) throws -> URL {
        let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures")
        return try XCTUnwrap(url, "Fixture \(name).\(ext) nicht im Test-Bundle gefunden")
    }

    private var gpxURL: URL { get throws { try fixtureURL("strava-Fahrt_am_Nachmittag", "gpx") } }
    private var fitURL: URL { get throws { try fixtureURL("garmin-23129206958_ACTIVITY", "fit") } }

    // MARK: - GPX (roh)

    func testGPXParsesAllTrackpoints() throws {
        let track = try GPXTelemetryParser().parse(contentsOf: gpxURL)
        XCTAssertEqual(track.samples.count, 7651)
    }

    func testGPXStartDateAndFirstSample() throws {
        let track = try GPXTelemetryParser().parse(contentsOf: gpxURL)

        let expectedStart = ISO8601DateFormatter().date(from: "2026-06-04T11:00:22Z")!
        XCTAssertEqual(track.startDate.timeIntervalSince1970, expectedStart.timeIntervalSince1970, accuracy: 0.5)

        let first = try XCTUnwrap(track.samples.first)
        XCTAssertEqual(first.time, 0, accuracy: 0.5)
        XCTAssertEqual(first.coordinate?.latitude ?? 0, 48.1598380, accuracy: 1e-6)
        XCTAssertEqual(first.coordinate?.longitude ?? 0, 11.5688860, accuracy: 1e-6)
        XCTAssertEqual(first.altitude ?? 0, 518.6, accuracy: 0.01)
        XCTAssertEqual(first.heartRate ?? 0, 116, accuracy: 0.5)
        XCTAssertEqual(first.cadence ?? -1, 0, accuracy: 0.5)
        // `gpxtpx:atemp` (Lufttemperatur) wird jetzt mitgelesen.
        XCTAssertEqual(first.temperature ?? .nan, 26, accuracy: 0.5)
    }

    func testGPXHasNoNativeSpeedOrDistance() throws {
        let track = try GPXTelemetryParser().parse(contentsOf: gpxURL)
        XCTAssertFalse(TelemetryDerivation.hasField(track.samples, \.speed))
        XCTAssertFalse(TelemetryDerivation.hasField(track.samples, \.distance))
        XCTAssertFalse(TelemetryDerivation.hasField(track.samples, \.grade))
    }

    // MARK: - GPX (importiert: abgeleitet + geglättet)

    func testGPXImportDerivesDistanceSpeedGrade() throws {
        let track = try TelemetryImporter.track(from: gpxURL)
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.distance))
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.speed))
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.grade))

        // Distanz monoton steigend, beginnt bei 0.
        XCTAssertEqual(track.samples.first?.distance ?? -1, 0, accuracy: 0.01)
        var last = 0.0
        for s in track.samples {
            let d = try XCTUnwrap(s.distance)
            XCTAssertGreaterThanOrEqual(d, last - 0.001)
            last = d
        }
        // Plausible Gesamtdauer (~2h44m29s).
        XCTAssertEqual(track.duration, 9869, accuracy: 5)
    }

    // MARK: - FIT (roh)

    func testFITParsesRecords() throws {
        let track = try FITTelemetryParser().parse(contentsOf: fitURL)
        XCTAssertGreaterThan(track.samples.count, 100)
    }

    func testFITHasNativeFields() throws {
        let track = try FITTelemetryParser().parse(contentsOf: fitURL)
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.speed), "FIT sollte Speed liefern")
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.distance), "FIT sollte Distanz liefern")
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.heartRate), "FIT sollte HR liefern")
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.cadence), "FIT sollte Cadence liefern")
        XCTAssertTrue(TelemetryDerivation.hasField(track.samples, \.altitude), "FIT sollte Höhe liefern")
        XCTAssertTrue(track.samples.contains { $0.coordinate != nil }, "FIT sollte Position liefern")
    }

    // MARK: - FIT Timer-Events / Pausen (Phase 10.3)

    func testFITDerivesKnownPausesFromTimerEvents() throws {
        // Die Garmin-Edge-Fixture enthält Timer-Events (Auto-Pause). Der Parser muss
        // daraus explizite Pausen-Intervalle ableiten (≠ nil) und jede Record-Lücke
        // als Pause klassifizieren (die Records ruhen genau während der Timer-Pause).
        let track = try FITTelemetryParser().parse(contentsOf: fitURL)
        let pauses = try XCTUnwrap(track.knownPauses, "FIT mit Timer-Events sollte knownPauses liefern")
        XCTAssertFalse(pauses.isEmpty, "Diese Fahrt hat Auto-Pausen")
        XCTAssertFalse(track.gaps.isEmpty, "Pausen erzeugen Record-Lücken")
        XCTAssertTrue(track.gaps.allSatisfy { $0.kind == .pause },
                      "Mit FIT-Timer-Events sind alle Record-Lücken Pausen, keine Dropouts")
    }

    func testFITStandstillSampleAtPause() throws {
        // An einer erkannten Pause liefert die Interpolation 0 statt Geister-Speed.
        let track = try FITTelemetryParser().parse(contentsOf: fitURL)
        let pauseGap = try XCTUnwrap(track.gaps.first { $0.kind == .pause })
        let mid = (pauseGap.range.lowerBound + pauseGap.range.upperBound) / 2
        // `sample(at:)` nimmt Videozeit; offset 0 → Track-Zeit == Videozeit.
        let sample = try XCTUnwrap(track.sample(at: mid))
        XCTAssertEqual(sample.speed, 0, "Geschwindigkeit an der Pause = 0")
    }

    // MARK: - knownPauses-Ableitung (synthetische Timer-Events)

    private func timerEvent(_ offset: TimeInterval, _ type: EventType, startDate: Date) -> EventMessage {
        EventMessage(timeStamp: FitTime(date: startDate.addingTimeInterval(offset)),
                     event: .timer, eventType: type)
    }

    func testKnownPausesPairsStopToStart() {
        let start = Date(timeIntervalSince1970: 1_000_000_000)
        let events = [
            timerEvent(0, .start, startDate: start),
            timerEvent(10, .stopAll, startDate: start),   // Pause-Beginn
            timerEvent(25, .start, startDate: start),      // Pause-Ende → 10...25
            timerEvent(40, .stop, startDate: start),       // zweite Pause
            timerEvent(50, .start, startDate: start)       // → 40...50
        ]
        let pauses = FITTelemetryParser.knownPauses(from: events, startDate: start)
        XCTAssertEqual(pauses, [10.0...25.0, 40.0...50.0])
    }

    func testKnownPausesNilWithoutTimerEvents() {
        // Keine Timer-Events → nil (Detektor fällt auf die Heuristik zurück).
        XCTAssertNil(FITTelemetryParser.knownPauses(from: [], startDate: Date()))
    }

    func testKnownPausesEmptyWhenNoStops() {
        // Timer-Events vorhanden, aber nur Starts → leere (≠ nil) Liste.
        let start = Date(timeIntervalSince1970: 1_000_000_000)
        let events = [timerEvent(0, .start, startDate: start)]
        XCTAssertEqual(FITTelemetryParser.knownPauses(from: events, startDate: start), [])
    }

    func testKnownPausesIgnoresDanglingStopAtEnd() {
        // Ein abschließender Stop ohne folgenden Start (Aufnahme-Ende) ist keine Pause.
        let start = Date(timeIntervalSince1970: 1_000_000_000)
        let events = [
            timerEvent(0, .start, startDate: start),
            timerEvent(100, .stopAll, startDate: start)   // kein Start danach
        ]
        XCTAssertEqual(FITTelemetryParser.knownPauses(from: events, startDate: start), [])
    }

    // MARK: - Cross-Validierung (dieselbe Fahrt in beiden Formaten)

    func testGPXAndFITDescribeSameRide() throws {
        let gpx = try TelemetryImporter.track(from: gpxURL)
        let fit = try TelemetryImporter.track(from: fitURL)

        // Startzeit innerhalb weniger Sekunden.
        XCTAssertEqual(gpx.startDate.timeIntervalSince1970,
                       fit.startDate.timeIntervalSince1970, accuracy: 10)

        // Gesamtdistanz: GPS-abgeleitet vs. Sensor — sollte grob übereinstimmen.
        let gpxDist = try XCTUnwrap(gpx.samples.last?.distance)
        let fitDist = try XCTUnwrap(fit.samples.compactMap(\.distance).last)
        XCTAssertGreaterThan(gpxDist, 1000)
        XCTAssertEqual(gpxDist, fitDist, accuracy: fitDist * 0.15)
    }
}
