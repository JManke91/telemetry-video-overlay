import XCTest
@testable import VideoOverlayCore

/// Tests für `VideoSync.autoOffset(embeddedGPSUTC:creationDate:trackStart:)` —
/// Phase 9.4 Tier 1: verlässlichster Sync-Anker (eingebettete Kamera-GPS-UTC).
final class VideoSyncTier1Tests: XCTestCase {

    // Festes Datum als Referenz-Basis für alle Tests.
    private let base = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14

    // MARK: - Anker-Priorisierung

    /// Eingebettete GPS-UTC wird dem Container-`creationDate` vorgezogen.
    func testEmbeddedGPSUTCIsPreferredOverCreationDate() throws {
        let trackStart   = base
        let embeddedUTC  = base.addingTimeInterval(120) // +2 min
        let creationDate = base.addingTimeInterval(300) // +5 min — abweichende RTC

        let offset = VideoSync.autoOffset(
            embeddedGPSUTC: embeddedUTC,
            creationDate: creationDate,
            trackStart: trackStart
        )

        // Erwartet: embeddedUTC − trackStart = +120 s (nicht +300 s vom creationDate).
        let value = try XCTUnwrap(offset)
        XCTAssertEqual(value, 120, accuracy: 1e-9)
    }

    /// Nur `creationDate` vorhanden → Fallback auf Tier 0.
    func testFallsBackToCreationDateWhenNoEmbeddedUTC() throws {
        let trackStart   = base
        let creationDate = base.addingTimeInterval(250)

        let offset = VideoSync.autoOffset(
            embeddedGPSUTC: nil,
            creationDate: creationDate,
            trackStart: trackStart
        )

        let value = try XCTUnwrap(offset)
        XCTAssertEqual(value, 250, accuracy: 1e-9)
    }

    /// Beide `nil` → kein Anker verfügbar, Rückgabe `nil`.
    func testReturnsNilWhenBothAnchorsAreNil() {
        let offset = VideoSync.autoOffset(
            embeddedGPSUTC: nil,
            creationDate: nil,
            trackStart: base
        )

        XCTAssertNil(offset)
    }

    /// Eingebetteter GPS-Track als Overlay-Track übernommen:
    /// `embeddedGPSUTC == trackStart` → Offset 0 (korrekt, gleiche Uhr).
    ///
    /// Das alte `creationDate`-Verfahren lieferte dort fälschlicherweise einen
    /// Nicht-null-Wert, weil die Kamera-RTC von der GPS-UTC abweicht.
    func testEmbeddedGPSUTCEqualToTrackStartGivesOffsetZero() throws {
        // Wenn der eingebettete GPS-Track als Overlay-Track übernommen wird,
        // ist track.startDate == embeddedVideoStartUTC.
        let trackStart  = base
        let embeddedUTC = base // identisch — gleiche Uhr

        let offset = VideoSync.autoOffset(
            embeddedGPSUTC: embeddedUTC,
            creationDate: base.addingTimeInterval(42), // RTC würde +42 s liefern
            trackStart: trackStart
        )

        let value = try XCTUnwrap(offset)
        XCTAssertEqual(value, 0, accuracy: 1e-9)
    }

    // MARK: - Rückwärtskompatibilität mit der vorherigen 2-Parameter-Variante

    /// Die bisherige `autoOffset(videoStart:trackStart:)`-Variante bleibt
    /// unberührt und liefert denselben Wert wie die neue Variante mit
    /// `creationDate` (kein `embeddedGPSUTC`).
    func testLegacyOverloadConsistency() {
        let videoStart = base.addingTimeInterval(180)
        let trackStart = base

        let legacy = VideoSync.autoOffset(videoStart: videoStart, trackStart: trackStart)
        let tier1  = VideoSync.autoOffset(
            embeddedGPSUTC: nil,
            creationDate: videoStart,
            trackStart: trackStart
        )

        XCTAssertEqual(legacy, tier1 ?? .nan, accuracy: 1e-9)
    }
}
