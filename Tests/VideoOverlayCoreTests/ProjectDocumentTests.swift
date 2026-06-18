import XCTest
@testable import VideoOverlayCore

final class ProjectDocumentTests: XCTestCase {

    func testRoundTripPreservesAllFields() throws {
        let original = ProjectDocument(
            video: .init(bookmark: Data([0x01, 0x02, 0x03]), path: "/Movies/ride.mov"),
            telemetry: .init(bookmark: nil, path: "/Data/ride.gpx"),
            manualOffset: -12.5,
            presetID: "Sport Dynamic"
        )

        let data = try original.encoded()
        let decoded = try ProjectDocument.decoded(from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.version, ProjectDocument.currentVersion)
    }

    func testDecodeMinimalDocument() throws {
        let json = """
        { "version": 1, "manualOffset": 0, "presetID": "Clean Minimal" }
        """.data(using: .utf8)!

        let decoded = try ProjectDocument.decoded(from: json)

        XCTAssertNil(decoded.video)
        XCTAssertNil(decoded.telemetry)
        XCTAssertEqual(decoded.presetID, "Clean Minimal")
        XCTAssertEqual(decoded.manualOffset, 0)
    }

    func testDecodeRejectsMalformedData() {
        let garbage = Data("not json".utf8)
        XCTAssertThrowsError(try ProjectDocument.decoded(from: garbage)) { error in
            XCTAssertEqual(error as? ProjectDocumentError, .malformed)
        }
    }

    func testDecodeRejectsNewerVersion() throws {
        let future = ProjectDocument(version: 99, manualOffset: 0, presetID: "Data Dense")
        let data = try future.encoded()
        XCTAssertThrowsError(try ProjectDocument.decoded(from: data)) { error in
            XCTAssertEqual(error as? ProjectDocumentError, .unsupportedVersion(found: 99))
        }
    }
}
