import XCTest
import CoreLocation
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
