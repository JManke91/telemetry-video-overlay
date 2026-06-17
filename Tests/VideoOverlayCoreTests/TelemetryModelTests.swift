import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class TelemetryModelTests: XCTestCase {
    func testTrackSortsSamplesByTime() {
        let track = TelemetryTrack(
            samples: [
                TelemetrySample(time: 30),
                TelemetrySample(time: 10),
                TelemetrySample(time: 20)
            ],
            startDate: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(track.samples.map(\.time), [10, 20, 30])
    }

    func testTrackDuration() {
        let track = TelemetryTrack(
            samples: [TelemetrySample(time: 100), TelemetrySample(time: 250)],
            startDate: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(track.duration, 150, accuracy: 0.0001)
    }

    func testEmptyTrack() {
        let track = TelemetryTrack(samples: [], startDate: Date())
        XCTAssertTrue(track.isEmpty)
        XCTAssertEqual(track.duration, 0)
    }

    func testCoordinateEquatable() {
        let a = CLLocationCoordinate2D(latitude: 47.1, longitude: 8.2)
        let b = CLLocationCoordinate2D(latitude: 47.1, longitude: 8.2)
        XCTAssertEqual(a, b)
    }
}
