import XCTest
import CoreLocation
@testable import VideoOverlayCore

/// Tests für die JSON-Auswertung der eingebetteten Telemetrie (Phase 9.4).
/// Deterministisch über synthetische CLI-Ausgaben — kein Video, kein Prozess.
final class EmbeddedTelemetryTests: XCTestCase {

    private func decode(_ json: String) throws -> EmbeddedTelemetry {
        try EmbeddedTelemetryDecoder.decode(Data(json.utf8))
    }

    func testGPSWithUTCBuildsAnchoredTrack() throws {
        // Zwei GPS-Fixes mit absoluter UTC (Unix-Sekunden), 1 s auseinander.
        let json = """
        {
          "parser": "gopro",
          "camera_type": "GoPro",
          "camera_model": "HERO11 Black",
          "has_accurate_timestamps": true,
          "gps": [
            {"t": 1700000000.0, "lat": 47.5, "lon": 8.7, "alt": 400.0, "speed_kmh": 36.0, "track": 90.0},
            {"t": 1700000001.0, "lat": 47.5001, "lon": 8.7001, "alt": 401.0, "speed_kmh": 18.0, "track": 91.0}
          ],
          "imu": []
        }
        """
        let result = try decode(json)

        XCTAssertEqual(result.camera.parser, "gopro")
        XCTAssertEqual(result.camera.model, "HERO11 Black")
        XCTAssertTrue(result.hasUTC)
        XCTAssertTrue(result.hasGPS)
        XCTAssertFalse(result.hasIMU)

        // startDate = UTC des ersten Fixes (Tier-1-Anker).
        XCTAssertEqual(result.track.startDate.timeIntervalSince1970, 1700000000.0, accuracy: 1e-6)
        XCTAssertEqual(result.track.samples.count, 2)
        // Relative Zeitachse ab dem ersten Fix.
        XCTAssertEqual(result.track.samples[0].time, 0.0, accuracy: 1e-6)
        XCTAssertEqual(result.track.samples[1].time, 1.0, accuracy: 1e-6)
        // km/h → m/s.
        XCTAssertEqual(result.track.samples[0].speed ?? -1, 10.0, accuracy: 1e-6)
        XCTAssertEqual(result.track.samples[1].speed ?? -1, 5.0, accuracy: 1e-6)
        XCTAssertEqual(result.track.samples[0].coordinate?.latitude ?? 0, 47.5, accuracy: 1e-9)
        XCTAssertEqual(result.track.samples[0].altitude ?? 0, 400.0, accuracy: 1e-9)
    }

    func testGPSWithoutUTCYieldsNoTrack() throws {
        // unix_timestamp == 0 → nicht zeitlich verortbar → kein GPS-Track.
        let json = """
        {
          "parser": "insta360",
          "camera_type": "Insta360",
          "camera_model": null,
          "has_accurate_timestamps": false,
          "gps": [
            {"t": 0.0, "lat": 47.5, "lon": 8.7, "alt": 400.0, "speed_kmh": 36.0, "track": 90.0}
          ],
          "imu": []
        }
        """
        let result = try decode(json)
        XCTAssertFalse(result.hasUTC)
        XCTAssertFalse(result.hasGPS)
        XCTAssertTrue(result.track.isEmpty)
        XCTAssertNil(result.camera.model)
    }

    func testIMUBuildsMagnitudeSignal() throws {
        // Gyro-Betrag aus 3 Achsen; Zeitachse aus ms → s, ab erstem Punkt 0-normiert.
        let json = """
        {
          "parser": "sony",
          "camera_type": "Sony",
          "camera_model": "A7S III",
          "has_accurate_timestamps": true,
          "gps": [],
          "imu": [
            {"t_ms": 0.0,   "gyro": [3.0, 4.0, 0.0], "accl": null},
            {"t_ms": 100.0, "gyro": [0.0, 0.0, 0.0], "accl": null},
            {"t_ms": 200.0, "gyro": [1.0, 2.0, 2.0], "accl": null}
          ]
        }
        """
        let result = try decode(json)
        XCTAssertTrue(result.hasIMU)
        XCTAssertFalse(result.hasGPS)
        XCTAssertEqual(result.imu.points.count, 3)
        XCTAssertEqual(result.imu.points[0].t, 0.0, accuracy: 1e-9)
        XCTAssertEqual(result.imu.points[1].t, 0.1, accuracy: 1e-9)
        XCTAssertEqual(result.imu.points[2].t, 0.2, accuracy: 1e-9)
        XCTAssertEqual(result.imu.points[0].value, 5.0, accuracy: 1e-9)   // |(3,4,0)|
        XCTAssertEqual(result.imu.points[1].value, 0.0, accuracy: 1e-9)
        XCTAssertEqual(result.imu.points[2].value, 3.0, accuracy: 1e-9)   // |(1,2,2)|
        // startTime = absolute Zeit des ersten Punkts (hier 0 s).
        XCTAssertEqual(result.imu.startTime, 0.0, accuracy: 1e-9)
    }

    func testIMUFallsBackToAccelWhenNoGyro() throws {
        let json = """
        {
          "parser": "dji",
          "camera_type": "DJI",
          "camera_model": "Osmo Action 4",
          "has_accurate_timestamps": true,
          "gps": [],
          "imu": [
            {"t_ms": 0.0,  "gyro": null, "accl": [0.0, 0.0, 9.81]},
            {"t_ms": 50.0, "gyro": null, "accl": [0.0, 6.0, 8.0]}
          ]
        }
        """
        let result = try decode(json)
        XCTAssertTrue(result.hasIMU)
        XCTAssertEqual(result.imu.points.count, 2)
        XCTAssertEqual(result.imu.points[0].value, 9.81, accuracy: 1e-6)
        XCTAssertEqual(result.imu.points[1].value, 10.0, accuracy: 1e-6) // |(0,6,8)|
    }

    func testEmptyTelemetryDecodesToEmptyResult() throws {
        let json = """
        {
          "parser": "gopro",
          "camera_type": "GoPro",
          "camera_model": null,
          "has_accurate_timestamps": true,
          "gps": [],
          "imu": []
        }
        """
        let result = try decode(json)
        XCTAssertFalse(result.hasGPS)
        XCTAssertFalse(result.hasIMU)
        XCTAssertFalse(result.hasUTC)
    }

    func testMalformedJSONThrows() {
        XCTAssertThrowsError(try decode("not json")) { error in
            guard case EmbeddedTelemetryError.malformedOutput = error else {
                return XCTFail("Erwartet .malformedOutput, war \(error)")
            }
        }
    }
}
