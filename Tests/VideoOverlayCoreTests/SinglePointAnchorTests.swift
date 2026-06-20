import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class SinglePointAnchorTests: XCTestCase {

    // Referenzbreite für die ENU-Hilfe (Anker liegt stets hier).
    private let lat0 = 48.0
    private let lon0 = 11.0
    private var mPerDegLat: Double { 111_320 }
    private var mPerDegLon: Double { 111_320 * cos(lat0 * .pi / 180) }

    /// Baut eine Koordinate aus ENU-Metern (x = Ost, y = Nord) um den Anker.
    private func coord(x: Double, y: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat0 + y / mPerDegLat,
                               longitude: lon0 + x / mPerDegLon)
    }

    private var anchor: CLLocationCoordinate2D { coord(x: 0, y: 0) }

    /// Track aus (Zeit, ENU-Meter)-Paaren.
    private func track(_ pts: [(t: Double, x: Double, y: Double)]) -> TelemetryTrack {
        TelemetryTrack(
            samples: pts.map { TelemetrySample(time: $0.t, coordinate: coord(x: $0.x, y: $0.y)) },
            startDate: Date(timeIntervalSince1970: 0)
        )
    }

    // MARK: - Bewegte Durchfahrt korrigiert den Zeitstempel-Drift

    func testMovingPassCorrectsDriftedPrior() {
        // Gerade W→O, 10 m/s, 1 Hz; der Anker liegt exakt auf dem Punkt bei t=20.
        let pts = (0...40).map { (t: Double($0), x: 10 * (Double($0) - 20), y: 0.0) }
        let est = SinglePointAnchor.estimate(anchor: anchor, track: track(pts), prior: 27)
        let e = try! XCTUnwrap(est)
        // Der Anker zieht den (um +7 s verdrifteten) Prior auf die Durchfahrt zurück.
        XCTAssertLessThan(abs(e.offset - 20), 2.0)
        XCTAssertLessThan(e.offset, 27)            // korrigiert nach unten
        XCTAssertEqual(e.passCount, 1)
        XCTAssertGreaterThan(e.confidence, 0.7)    // scharfe Durchfahrt → hohe Konfidenz
    }

    // MARK: - Stillstand am Start → niedrige Konfidenz, bestätigt nur den Prior

    func testStationaryStartIsLowConfidence() {
        // Rad steht: viele Punkte auf ~derselben Position über 30 s.
        let pts = (0...30).map { (t: Double($0), x: 0.0, y: 0.0) }
        let est = SinglePointAnchor.estimate(anchor: anchor, track: track(pts), prior: 15)
        let e = try! XCTUnwrap(est)
        XCTAssertEqual(e.offset, 15, accuracy: 0.01)   // Prior bleibt stehen (Bestätigung)
        XCTAssertGreaterThan(e.span, 25)               // breites Plateau
        XCTAssertLessThan(e.confidence, 0.1)           // ehrliche niedrige Konfidenz
    }

    // MARK: - Anker fernab der Strecke → kein Kandidat

    func testAnchorFarFromTrackReturnsNil() {
        // Strecke ~1,5 km östlich des Ankers.
        let pts = (0...10).map { (t: Double($0), x: 1500 + 10 * Double($0), y: 0.0) }
        XCTAssertNil(SinglePointAnchor.estimate(anchor: anchor, track: track(pts), prior: 0))
    }

    // MARK: - Schleife: Prior wählt die richtige Annäherung

    func testLoopDisambiguatedByPrior() {
        // Strecke passiert den Anker (Ursprung) zweimal: bei t=2 und t=6.
        let xs: [Double] = [-50, -25, 0, 25, 50, 25, 0, -25, -50]
        let pts = xs.enumerated().map { (t: Double($0.offset), x: $0.element, y: 0.0) }
        let t = track(pts)

        let late = try! XCTUnwrap(SinglePointAnchor.estimate(anchor: anchor, track: t, prior: 6))
        XCTAssertEqual(late.passCount, 2)
        XCTAssertEqual(late.offset, 6, accuracy: 0.6)   // zweite Durchfahrt
        XCTAssertGreaterThan(late.offset, 4)

        let early = try! XCTUnwrap(SinglePointAnchor.estimate(anchor: anchor, track: t, prior: 2))
        XCTAssertEqual(early.offset, 2, accuracy: 0.6)  // erste Durchfahrt
    }

    // MARK: - Entartete Eingaben

    func testTooFewCoordinatesReturnsNil() {
        let t = track([(t: 0, x: 0, y: 0)])
        XCTAssertNil(SinglePointAnchor.estimate(anchor: anchor, track: t, prior: 0))
    }
}
