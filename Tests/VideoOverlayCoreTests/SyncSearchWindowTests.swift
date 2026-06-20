import XCTest
@testable import VideoOverlayCore

final class SyncSearchWindowTests: XCTestCase {

    // MARK: - Klassifikation

    func testEmbeddedUTCIsSatellite() {
        // GPS-UTC schlägt alles — auch wenn die Container-Metadaten iPhone sagen.
        let trust = SyncSearchWindow.classify(
            hasEmbeddedUTC: true, hasEmbeddedCamera: true, make: "Apple", model: "iPhone 16 Pro")
        XCTAssertEqual(trust, .satellite)
    }

    func testApplePhoneIsNetworkTime() {
        XCTAssertEqual(
            SyncSearchWindow.classify(hasEmbeddedUTC: false, hasEmbeddedCamera: false, make: "Apple", model: "iPhone 16 Pro Max"),
            .networkTime)
        // Auch nur über das Modell erkennbar.
        XCTAssertEqual(
            SyncSearchWindow.classify(hasEmbeddedUTC: false, hasEmbeddedCamera: false, make: nil, model: "iPhone15,3"),
            .networkTime)
    }

    func testActionCamWithoutUTCIsFreeRunning() {
        // Erkannte Kamera (Parser lieferte Telemetrie), aber keine UTC → driftende RTC.
        XCTAssertEqual(
            SyncSearchWindow.classify(hasEmbeddedUTC: false, hasEmbeddedCamera: true, make: "GoPro", model: "HERO11 Black"),
            .freeRunning)
    }

    func testNoSignalsIsUnknown() {
        XCTAssertEqual(
            SyncSearchWindow.classify(hasEmbeddedUTC: false, hasEmbeddedCamera: false, make: nil, model: nil),
            .unknown)
    }

    // MARK: - Fenster

    func testWindowsPerTrust() {
        XCTAssertEqual(SyncSearchWindow.window(for: .satellite), .init(maxLag: 8))
        XCTAssertEqual(SyncSearchWindow.window(for: .networkTime), .init(maxLag: 30, extraCenterOffsets: [3600, -3600]))
        XCTAssertEqual(SyncSearchWindow.window(for: .freeRunning), .init(maxLag: 300))
        XCTAssertEqual(SyncSearchWindow.window(for: .unknown), .init(maxLag: 120))
    }

    /// Engeres Fenster als der alte Default bei vertrauenswürdiger Uhr (der Sinn von 9.6f).
    func testTrustedClocksNarrowTheWindow() {
        XCTAssertLessThan(SyncSearchWindow.window(for: .satellite).maxLag, SyncSearchWindow.window(for: .unknown).maxLag)
        XCTAssertLessThan(SyncSearchWindow.window(for: .networkTime).maxLag, SyncSearchWindow.window(for: .unknown).maxLag)
    }
}
