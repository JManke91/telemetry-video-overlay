import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class ISO6709Tests: XCTestCase {

    func testLatLonOnly() {
        let loc = try! XCTUnwrap(ISO6709.parse("+48.0735+011.4626/"))
        XCTAssertEqual(loc.coordinate.latitude, 48.0735, accuracy: 1e-6)
        XCTAssertEqual(loc.coordinate.longitude, 11.4626, accuracy: 1e-6)
        XCTAssertNil(loc.altitude)
    }

    func testWithAltitude() {
        let loc = try! XCTUnwrap(ISO6709.parse("+48.0735+011.4626+508.000/"))
        XCTAssertEqual(try XCTUnwrap(loc.altitude), 508.0, accuracy: 1e-3)
    }

    func testNegativeComponents() {
        let loc = try! XCTUnwrap(ISO6709.parse("-27.5916-086.5640/"))
        XCTAssertEqual(loc.coordinate.latitude, -27.5916, accuracy: 1e-6)
        XCTAssertEqual(loc.coordinate.longitude, -86.5640, accuracy: 1e-6)
    }

    func testCRSSuffixDoesNotLeakIntoAltitude() {
        // Die Ziffern aus „WGS_84" haben kein Vorzeichen → keine Höhe.
        let loc = try! XCTUnwrap(ISO6709.parse("+48.0735+011.4626CRSWGS_84/"))
        XCTAssertNil(loc.altitude)
        XCTAssertEqual(loc.coordinate.latitude, 48.0735, accuracy: 1e-6)
    }

    func testAltitudeBeforeCRS() {
        let loc = try! XCTUnwrap(ISO6709.parse("+27.5916+086.5640+8850.000CRSWGS_84/"))
        XCTAssertEqual(try XCTUnwrap(loc.altitude), 8850.0, accuracy: 1e-3)
    }

    func testRejectsGarbage() {
        XCTAssertNil(ISO6709.parse(""))
        XCTAssertNil(ISO6709.parse("not a location"))
        XCTAssertNil(ISO6709.parse("+48.0735/"))          // nur eine Komponente
        XCTAssertNil(ISO6709.parse("+99.0+011.0/"))        // Breite außerhalb ±90
    }
}
