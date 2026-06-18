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
        XCTAssertEqual(decoded.version, 2)
        XCTAssertNil(decoded.customization)
    }

    func testRoundTripPreservesCustomization() throws {
        let customization = OverlayCustomization(
            accent: RGBAColor(r: 0.1, g: 0.2, b: 0.3, a: 0.9),
            globalScale: 1.25,
            panelOpacity: 0.5,
            speedMaxKMH: 90,
            unitSystem: .imperial,
            modules: [
                ModuleConfig(module: .speed, isVisible: true,
                             position: NormalizedPoint(x: 0.2, y: 0.8), scale: 1.1),
                ModuleConfig(module: .map, isVisible: false,
                             position: NormalizedPoint(x: 0.85, y: 0.15), scale: 1)
            ]
        )
        let original = ProjectDocument(
            video: .init(bookmark: nil, path: "/Movies/ride.mov"),
            telemetry: .init(bookmark: nil, path: "/Data/ride.fit"),
            manualOffset: 3,
            presetID: "Data Dense",
            customization: customization
        )

        let decoded = try ProjectDocument.decoded(from: original.encoded())

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.customization, customization)
    }

    func testDecodeV1DocumentHasNilCustomization() throws {
        // Ein „altes" v1-Dokument (vor Phase 8) ohne `customization`-Feld muss
        // weiterhin laden — `nil` signalisiert „aus Preset seeden".
        let json = """
        {
          "version": 1,
          "manualOffset": -4.0,
          "presetID": "Clean Minimal",
          "video": { "path": "/Movies/ride.mov" }
        }
        """.data(using: .utf8)!

        let decoded = try ProjectDocument.decoded(from: json)

        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.presetID, "Clean Minimal")
        XCTAssertEqual(decoded.manualOffset, -4)
        XCTAssertEqual(decoded.video?.path, "/Movies/ride.mov")
        XCTAssertNil(decoded.customization)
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
        XCTAssertNil(decoded.customization)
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
