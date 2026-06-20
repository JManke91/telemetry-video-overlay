import XCTest
@testable import VideoOverlayCore

final class ManualSyncSnapTests: XCTestCase {

    // MARK: - Grundfall

    func testNoPausesReturnsNil() {
        XCTAssertNil(ManualSyncSnap.snappedOffset(
            playheadVideoTime: 10, currentOffset: 0, pauses: []))
    }

    /// Eine Pause mittig 100…102 (Mitte 101). Abspielkopf bei Video-Zeit 10.
    /// Der Snap-Offset legt die Pausenmitte genau auf den Abspielkopf:
    /// offset = 101 − 10 = 91. Probe: 10 + 91 = 101 (= Pausenmitte). ✓
    func testSinglePauseAlignsCenterUnderPlayhead() {
        let offset = ManualSyncSnap.snappedOffset(
            playheadVideoTime: 10,
            currentOffset: 85,
            pauses: [100...102])
        XCTAssertEqual(offset!, 91, accuracy: 1e-9)
        // Konvention-Probe: telemetrieZeit = videoTime + offset == Pausenmitte.
        XCTAssertEqual(10 + offset!, 101, accuracy: 1e-9)
    }

    // MARK: - Nächste Pause gewinnt

    func testPicksNearestPauseToPlayhead() {
        // Abspielkopf-Telemetriezeit = 10 + 90 = 100. Pausen-Mitten: 60 und 103.
        // 103 ist näher (Δ3) als 60 (Δ40) → snap auf 103 ⇒ offset = 103 − 10 = 93.
        let offset = ManualSyncSnap.snappedOffset(
            playheadVideoTime: 10,
            currentOffset: 90,
            pauses: [58...62, 101...105])
        XCTAssertEqual(offset!, 93, accuracy: 1e-9)
    }

    func testNearestDependsOnCurrentOffset() {
        // Selbe Pausen, aber der Offset verschiebt die nächste auf die andere.
        // Abspielkopf-Telemetriezeit = 10 + 50 = 60 → 60er-Pause (Δ0) gewinnt.
        let offset = ManualSyncSnap.snappedOffset(
            playheadVideoTime: 10,
            currentOffset: 50,
            pauses: [58...62, 101...105])
        XCTAssertEqual(offset!, 50, accuracy: 1e-9) // 60 − 10
    }

    // MARK: - maxDistance

    func testFarPauseOutsideWindowReturnsNil() {
        // Abspielkopf-Telemetriezeit = 0 + 0 = 0; nächste Mitte 101 (Δ101) > Fenster 2,5.
        XCTAssertNil(ManualSyncSnap.snappedOffset(
            playheadVideoTime: 0,
            currentOffset: 0,
            pauses: [100...102],
            maxDistance: 2.5))
    }

    func testPauseInsideWindowSnaps() {
        // Abspielkopf-Telemetriezeit = 100; Mitte 101 (Δ1) ≤ Fenster 2,5 → snap.
        let offset = ManualSyncSnap.snappedOffset(
            playheadVideoTime: 10,
            currentOffset: 90,
            pauses: [100...102],
            maxDistance: 2.5)
        XCTAssertEqual(offset!, 91, accuracy: 1e-9)
    }

    func testWindowEdgeInclusive() {
        // Δ genau = Fenster (2,5) rastet noch ein.
        // Abspielkopf-Telemetriezeit = 100; Mitte 102,5 (Δ2,5).
        let offset = ManualSyncSnap.snappedOffset(
            playheadVideoTime: 10,
            currentOffset: 90,
            pauses: [101...104], // Mitte 102,5
            maxDistance: 2.5)
        XCTAssertEqual(offset!, 92.5, accuracy: 1e-9) // 102,5 − 10
    }

    func testNegativeOffsetSnap() {
        // Telemetrie läuft hinter dem Video (negativer Offset).
        // Abspielkopf-Telemetriezeit = 50 + (−5) = 45; Pause 44…46 (Mitte 45).
        // offset = 45 − 50 = −5.
        let offset = ManualSyncSnap.snappedOffset(
            playheadVideoTime: 50,
            currentOffset: -5,
            pauses: [44...46])
        XCTAssertEqual(offset!, -5, accuracy: 1e-9)
    }
}
