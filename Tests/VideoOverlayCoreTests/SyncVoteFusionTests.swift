import XCTest
@testable import VideoOverlayCore

final class SyncVoteFusionTests: XCTestCase {

    private typealias Vote = SyncVoteFusion.Vote

    private func vote(_ offset: TimeInterval, _ confidence: Double, _ source: SyncVoteFusion.VoteSource) -> Vote {
        Vote(offset: offset, confidence: confidence, source: source)
    }

    // MARK: - Lock: ≥2 unabhängige Stimmen einig

    func testTwoIndependentVotesWithinToleranceLock() {
        let result = SyncVoteFusion.fuse(votes: [
            vote(2701.5, 0.6, .timestamp),
            vote(2702.8, 0.7, .stopGoEvent),
        ])
        XCTAssertEqual(result.decision, .locked)
        XCTAssertEqual(result.level, .high)
        // Konfidenzgewichtetes Mittel: (2701,5·0,6 + 2702,8·0,7) / 1,3.
        XCTAssertEqual(result.offset!, (2701.5 * 0.6 + 2702.8 * 0.7) / 1.3, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(result.confidence, 0.75)
        XCTAssertEqual(result.agreeing.count, 2)
    }

    func testThreeWayAgreementLocksAndExcludesOutlier() {
        let result = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.6, .timestamp),
            vote(101.0, 0.6, .singlePointAnchor),
            vote(101.5, 0.6, .stopGoEvent),
            vote(150.0, 0.9, .crossCorrelation), // Ausreißer, einsam
        ])
        XCTAssertEqual(result.decision, .locked)
        XCTAssertEqual(result.agreeing.count, 3)
        XCTAssertFalse(result.agreeing.contains { $0.source == .crossCorrelation })
        XCTAssertEqual(result.offset!, 100.83333333, accuracy: 1e-6)
    }

    // MARK: - Kein Lock

    func testTwoVotesFromSameSourceDoNotLock() {
        // Nicht unabhängig → keine gegenseitige Bestätigung.
        let result = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.6, .crossCorrelation),
            vote(100.5, 0.7, .crossCorrelation),
        ])
        XCTAssertEqual(result.decision, .manual)
        XCTAssertEqual(result.offset, 100.5) // beste Einzelstimme
        XCTAssertLessThanOrEqual(result.level, .medium)
    }

    func testDisagreeingVotesEscalateToManual() {
        let result = SyncVoteFusion.fuse(votes: [
            vote(2700.0, 0.6, .timestamp),
            vote(2760.0, 0.5, .crossCorrelation), // 60 s daneben
        ])
        XCTAssertEqual(result.decision, .manual)
        // Höchste Konfidenz gewinnt den Slider-Vorschlag.
        XCTAssertEqual(result.offset, 2700.0)
    }

    func testLowConfidenceVotesIgnoredEvenIfTheyAgree() {
        // Zwei Stimmen unter der Schwelle, die zufällig übereinstimmen, dürfen
        // nicht locken (keine echte Information).
        let result = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.2, .timestamp),
            vote(100.5, 0.3, .stopGoEvent),
        ])
        XCTAssertEqual(result.decision, .manual)
        XCTAssertEqual(result.offset, 100.5) // bester Vorschlag aus allen Stimmen
    }

    func testSingleStrongVoteDoesNotLock() {
        let result = SyncVoteFusion.fuse(votes: [
            vote(123.0, 0.95, .gpsUTC),
        ])
        XCTAssertEqual(result.decision, .manual)
        XCTAssertEqual(result.offset, 123.0)
        XCTAssertLessThanOrEqual(result.level, .medium)
    }

    func testNoVotesYieldsManualWithoutSuggestion() {
        let result = SyncVoteFusion.fuse(votes: [])
        XCTAssertEqual(result.decision, .manual)
        XCTAssertNil(result.offset)
        XCTAssertEqual(result.confidence, 0)
        XCTAssertEqual(result.level, .low)
        XCTAssertTrue(result.agreeing.isEmpty)
    }

    // MARK: - Toleranz-Ränder

    func testExactlyAtToleranceLocks() {
        let result = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.6, .timestamp),
            vote(102.0, 0.6, .stopGoEvent), // genau +2 s
        ])
        XCTAssertEqual(result.decision, .locked)
    }

    func testJustBeyondToleranceDoesNotLock() {
        let result = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.6, .timestamp),
            vote(102.01, 0.6, .stopGoEvent),
        ])
        XCTAssertEqual(result.decision, .manual)
    }

    func testCustomToleranceWidensAgreement() {
        let votes = [
            vote(100.0, 0.6, .timestamp),
            vote(103.0, 0.6, .stopGoEvent),
        ]
        XCTAssertEqual(SyncVoteFusion.fuse(votes: votes).decision, .manual)
        let wide = SyncVoteFusion.fuse(votes: votes, options: .init(tolerance: 4.0))
        XCTAssertEqual(wide.decision, .locked)
    }

    // MARK: - Cluster-Auswahl bevorzugt mehr unabhängige Quellen

    func testPrefersClusterWithMoreDistinctSources() {
        // Paar bei ~200 hat hohe Konfidenz; Tripel bei ~100 mehr Quellen → Tripel gewinnt.
        let result = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.5, .timestamp),
            vote(100.5, 0.5, .singlePointAnchor),
            vote(101.0, 0.5, .stopGoEvent),
            vote(200.0, 0.9, .crossCorrelation),
            vote(200.5, 0.9, .gpsPath),
        ])
        XCTAssertEqual(result.decision, .locked)
        XCTAssertEqual(result.agreeing.count, 3)
        XCTAssertLessThan(result.offset!, 150)
    }

    func testMinAgreementThreeRequiresThreeSources() {
        let opts = SyncVoteFusion.Options(minAgreement: 3)
        let twoVotes = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.6, .timestamp),
            vote(100.5, 0.6, .stopGoEvent),
        ], options: opts)
        XCTAssertEqual(twoVotes.decision, .manual)

        let threeVotes = SyncVoteFusion.fuse(votes: [
            vote(100.0, 0.6, .timestamp),
            vote(100.5, 0.6, .stopGoEvent),
            vote(101.0, 0.6, .singlePointAnchor),
        ], options: opts)
        XCTAssertEqual(threeVotes.decision, .locked)
    }
}
