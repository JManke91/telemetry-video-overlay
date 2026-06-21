import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class TelemetryDerivationTests: XCTestCase {

    // MARK: - Geometrie / Glättung

    func testHaversineOneDegreeLatitude() {
        let a = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let b = CLLocationCoordinate2D(latitude: 1, longitude: 0)
        // 1° Breitengrad ≈ 111.2 km bei R = 6_371_000 m.
        XCTAssertEqual(TelemetryDerivation.haversine(a, b), 111_194.9, accuracy: 5)
    }

    func testHaversineZeroForSamePoint() {
        let a = CLLocationCoordinate2D(latitude: 48.16, longitude: 11.57)
        XCTAssertEqual(TelemetryDerivation.haversine(a, a), 0, accuracy: 1e-6)
    }

    func testMovingAverageCenteredWindow() {
        let result = TelemetryDerivation.movingAverage([1, 2, 3, 4, 5], window: 3)
        XCTAssertEqual(result, [1.5, 2, 3, 4, 4.5])
    }

    func testMovingAverageWindowOneIsIdentity() {
        XCTAssertEqual(TelemetryDerivation.movingAverage([1, 7, 3], window: 1), [1, 7, 3])
    }

    func testCumulativeDistanceMonotonic() {
        let samples = (0..<5).map {
            TelemetrySample(time: TimeInterval($0),
                            coordinate: CLLocationCoordinate2D(latitude: 48.0 + Double($0) * 0.001,
                                                               longitude: 11.0))
        }
        let distances = TelemetryDerivation.cumulativeDistance(samples)
        XCTAssertEqual(distances[0], 0)
        for i in 1..<distances.count {
            XCTAssertGreaterThan(distances[i], distances[i - 1])
        }
    }

    // MARK: - Ableitung

    /// Distanz steigt 10 m/s, Höhe steigt 1 m je 10 m horizontal → 10 % Steigung.
    private func makeSyntheticTrack() -> TelemetryTrack {
        let samples = (0...40).map { i in
            TelemetrySample(time: TimeInterval(i),
                            altitude: Double(i),
                            distance: Double(i) * 10)
        }
        return TelemetryTrack(samples: samples, startDate: Date(timeIntervalSince1970: 0))
    }

    func testDerivesSpeedFromDistance() {
        let derived = TelemetryDerivation.derive(makeSyntheticTrack())
        // Innerer Punkt: 10 m/s.
        XCTAssertEqual(derived.samples[20].speed!, 10, accuracy: 0.01)
    }

    func testDerivesGradeFromAltitudeAndDistance() {
        let derived = TelemetryDerivation.derive(makeSyntheticTrack())
        XCTAssertEqual(derived.samples[20].grade!, 10, accuracy: 0.01)
    }

    func testDoesNotOverridePresentSpeed() {
        let samples = (0...10).map {
            TelemetrySample(time: TimeInterval($0), speed: 99, distance: Double($0) * 5)
        }
        let derived = TelemetryDerivation.derive(TelemetryTrack(samples: samples,
                                                                startDate: Date(timeIntervalSince1970: 0)))
        XCTAssertTrue(derived.samples.allSatisfy { $0.speed == 99 })
    }

    func testHampelLeavesCleanSignalUnchanged() {
        // Konstantes Signal: MAD = 0 → kein Sample wird als Ausreißer ersetzt.
        let values = [Double](repeating: 10, count: 20)
        XCTAssertEqual(TelemetryDerivation.hampelFilter(values, halfWindow: 7, sigma: 3), values)
    }

    func testHampelReplacesSingleSpike() {
        // Stetig variierendes Signal (alle Werte verschieden → MAD > 0) mit einer
        // groben Spitze, wie ein GPS-Sprung sie erzeugt.
        var values = (0..<31).map { 10 + Double($0) * 0.1 } // 10.0, 10.1, 10.2 …
        values[15] = 90 // GPS-Sprung
        let filtered = TelemetryDerivation.hampelFilter(values, halfWindow: 7, sigma: 3)
        XCTAssertLessThan(filtered[15], 13)
    }

    func testSpeedDerivationRejectsGPSSpike() {
        // Konstante 10 m/s, aber bei einem Punkt springt die Position kurz weit
        // weg (ein falscher GPS-Fix) und zurück → Spitze von ~80 m/s.
        var distances = (0...40).map { Double($0) * 10 }
        distances[20] += 70 // Distanz-Sprung an Index 20
        let samples = distances.enumerated().map { i, d in
            TelemetrySample(time: TimeInterval(i), distance: d)
        }
        let derived = TelemetryDerivation.derive(TelemetryTrack(samples: samples,
                                                                startDate: Date(timeIntervalSince1970: 0)))
        let maxSpeed = derived.samples.compactMap(\.speed).max() ?? 0
        // Ohne Filter läge das Maximum bei ~45 m/s; mit Filter nahe der echten 10 m/s.
        XCTAssertLessThan(maxSpeed, 20)
    }

    func testGradeIsClamped() {
        // Sehr steiler künstlicher Anstieg → muss auf maxGrade begrenzt werden.
        let samples = (0...40).map { i in
            TelemetrySample(time: TimeInterval(i), altitude: Double(i) * 100, distance: Double(i))
        }
        let derived = TelemetryDerivation.derive(TelemetryTrack(samples: samples,
                                                                startDate: Date(timeIntervalSince1970: 0)))
        XCTAssertTrue(derived.samples.allSatisfy { abs($0.grade ?? 0) <= 40 })
    }
}
