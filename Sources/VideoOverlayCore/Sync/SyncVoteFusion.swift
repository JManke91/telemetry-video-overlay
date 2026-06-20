import Foundation

/// Fusion der unabhängigen Auto-Sync-Schätzer zu **einem** Beschluss (Phase 9.7a,
/// `docs/AUTOSYNC.md`/`docs/PLAN.md`).
///
/// Keine Einzelmethode ist für kurze, eventarme Clips zuverlässig — der Gewinn
/// kommt aus der **Kombination**. Dieses Modul sammelt die Schätzer als **Stimmen**
/// (je Offset + Konfidenz + Herkunft) und wendet die Fusionsregel an:
///
/// > Stimmen **≥ 2 unabhängige** (= verschiedenquellige) Stimmen auf **± `tolerance`**
/// > überein → **automatisch übernehmen**, Label **„hoch"** (grün). Sonst **kein**
/// > blinder Lock, sondern **assistierter Manuell-Modus** (9.7b) — der beste
/// > Einzelvorschlag positioniert den Slider vor.
///
/// Rein / `Foundation`-only und deterministisch → voll unit-testbar
/// (**Stimmen rein, Beschluss raus**). Das Verdrahten der konkreten Schätzer
/// (`VideoSync` Tier 0/1 · `SinglePointAnchor` 9.5b · `StopGoEventAligner` 9.6e ·
/// `AutoSyncCoordinator` Tier 2) zu `Vote`s ist Sache der aufrufenden Schicht.
public enum SyncVoteFusion {

    /// Herkunft einer Stimme — bestimmt die **Unabhängigkeit**: nur Stimmen aus
    /// **verschiedenen** Quellen zählen als gegenseitige Bestätigung.
    public enum VoteSource: String, Sendable, Equatable, CaseIterable, Codable {
        /// Tier 0: Geräte-Zeitstempel (Kamera-RTC ↔ Aktivitätsstart).
        case timestamp
        /// Tier 1: GPS-UTC aus dem eingebetteten Kamera-Stream.
        case gpsUTC
        /// 9.5b: iPhone-Einzelpunkt-Anker (räumlich, uhren-unabhängig).
        case singlePointAnchor
        /// 9.6e: Stop→Los-Event-Aligner (diskretes Bewegungs-Event).
        case stopGoEvent
        /// Tier 2 / 9.6c: Bewegungssignal-Kreuzkorrelation (Mehrfenster-Konsens).
        case crossCorrelation
        /// 9.5a: räumliches GPS-Pfad-Matching (Action-Cam).
        case gpsPath
    }

    /// Eine einzelne Offset-Schätzung als Stimme.
    public struct Vote: Equatable, Sendable {
        /// **Absoluter** Versatz mit der Konvention `telemetrieZeit = videoTime + offset`.
        public var offset: TimeInterval
        /// Ehrliche Konfidenz 0…1 dieser Stimme.
        public var confidence: Double
        /// Woraus die Stimme stammt (Unabhängigkeits-Schlüssel).
        public var source: VoteSource

        public init(offset: TimeInterval, confidence: Double, source: VoteSource) {
            self.offset = offset
            self.confidence = confidence
            self.source = source
        }
    }

    /// Parameter der Fusionsregel.
    public struct Options: Sendable {
        /// Maximale Spreizung (`max − min`) der Offsets innerhalb eines
        /// Übereinstimmungs-Clusters, damit die Stimmen als „einig" gelten.
        /// Default `2 s` — die `± 2 s`-Regel aus dem Plan.
        public var tolerance: TimeInterval
        /// Mindest-Konfidenz, damit eine Stimme **zählt** (zur Übereinstimmung
        /// beitragen darf). Stimmen darunter sind keine echte Information
        /// (z. B. Anker bei Stillstand ≈ 0) und werden ignoriert. Default `0,45`
        /// = die `medium`-Schwelle aus `VideoSync.confidenceLevel`.
        public var minVoteConfidence: Double
        /// Wie viele **unabhängige** (verschiedenquellige) Stimmen mindestens
        /// übereinstimmen müssen, um automatisch zu locken. Default `2`.
        public var minAgreement: Int

        public init(
            tolerance: TimeInterval = 2.0,
            minVoteConfidence: Double = 0.45,
            minAgreement: Int = 2
        ) {
            self.tolerance = tolerance
            self.minVoteConfidence = minVoteConfidence
            self.minAgreement = minAgreement
        }
    }

    /// Wie der Beschluss umzusetzen ist.
    public enum Decision: String, Sendable, Equatable {
        /// ≥ `minAgreement` unabhängige Stimmen einig → Offset automatisch übernehmen.
        case locked
        /// Keine Übereinstimmung → **assistierter Manuell-Modus** (9.7b). `offset`
        /// ist dann nur ein Vorschlag zum Vorpositionieren des Sliders.
        case manual
    }

    /// Das Fusions-Ergebnis: ein Beschluss mit Diagnose.
    public struct Result: Equatable, Sendable {
        /// Locked (auto-übernehmen) oder Manual (geführte Eskalation).
        public var decision: Decision
        /// Bei `.locked`: der fusionierte Offset (konfidenzgewichtetes Mittel der
        /// einigen Stimmen). Bei `.manual`: der beste Einzelvorschlag zum
        /// Vorpositionieren des Sliders — `nil`, wenn **keine** Stimme vorliegt.
        public var offset: TimeInterval?
        /// Kombinierte Konfidenz 0…1.
        public var confidence: Double
        /// Qualitatives Label. Bei `.locked` stets `.high` (die Übereinstimmung
        /// **ist** das Hoch-Konfidenz-Signal); bei `.manual` höchstens `.medium`
        /// (bewusst kein grünes „hoch" ohne Lock).
        public var level: VideoSync.ConfidenceLevel
        /// Die Stimmen des gewinnenden Übereinstimmungs-Clusters (nach Offset
        /// sortiert; bei `.locked` aus ≥ `minAgreement` Quellen). Bei `.manual`
        /// die einzelne Vorschlags-Stimme bzw. leer.
        public var agreeing: [Vote]

        public init(
            decision: Decision,
            offset: TimeInterval?,
            confidence: Double,
            level: VideoSync.ConfidenceLevel,
            agreeing: [Vote]
        ) {
            self.decision = decision
            self.offset = offset
            self.confidence = confidence
            self.level = level
            self.agreeing = agreeing
        }
    }

    /// Wendet die Fusionsregel auf die Stimmen an.
    ///
    /// - Parameters:
    ///   - votes: alle vorliegenden Schätzer-Stimmen (Reihenfolge egal).
    ///   - options: Toleranz, Konfidenz-Schwelle, Mindest-Übereinstimmung.
    /// - Returns: der Beschluss (`.locked` mit fusioniertem Offset, oder `.manual`
    ///   mit bestem Einzelvorschlag).
    public static func fuse(votes: [Vote], options: Options = .init()) -> Result {
        // Nur Stimmen mit echter Information dürfen zur Übereinstimmung beitragen.
        let eligible = votes.filter { $0.confidence >= options.minVoteConfidence }

        if let cluster = bestCluster(in: eligible, tolerance: options.tolerance),
           cluster.distinctSourceCount >= options.minAgreement {
            // Konfidenzgewichtetes Mittel der einigen Stimmen.
            let weightSum = cluster.votes.reduce(0) { $0 + $1.confidence }
            let offset = weightSum > 0
                ? cluster.votes.reduce(0) { $0 + $1.offset * $1.confidence } / weightSum
                : cluster.votes.reduce(0) { $0 + $1.offset } / Double(cluster.votes.count)
            // Unabhängige, übereinstimmende Evidenz kombiniert sich multiplikativ
            // (Noisy-OR): zwei einige `medium`-Stimmen ergeben bereits ~`high`. Die
            // Fusionsregel definiert die Übereinstimmung als hochkonfident → mind. 0,75.
            let combined = 1 - cluster.votes.reduce(1.0) { $0 * (1 - $1.confidence) }
            return Result(
                decision: .locked,
                offset: offset,
                confidence: max(0.75, combined),
                level: .high,
                agreeing: cluster.votes.sorted { $0.offset < $1.offset }
            )
        }

        // Kein Lock: bester Einzelvorschlag (höchste Konfidenz über **alle** Stimmen,
        // auch unter der Schwelle), damit der Slider sinnvoll vorpositioniert wird.
        guard let best = votes.max(by: { $0.confidence < $1.confidence }) else {
            return Result(decision: .manual, offset: nil, confidence: 0, level: .low, agreeing: [])
        }
        // Ohne Lock bewusst nicht „hoch" labeln — höchstens `.medium`.
        let level = min(VideoSync.confidenceLevel(best.confidence), .medium)
        return Result(
            decision: .manual,
            offset: best.offset,
            confidence: best.confidence,
            level: level,
            agreeing: [best]
        )
    }

    // MARK: - Cluster-Suche

    private struct Cluster {
        var votes: [Vote]
        var distinctSourceCount: Int
        var sumConfidence: Double
        var spread: TimeInterval
    }

    /// Findet das stärkste Übereinstimmungs-Cluster: ein nach Offset zusammen-
    /// hängendes Fenster mit Spreizung ≤ `tolerance`. Auswahl nach (1) meisten
    /// **unabhängigen** Quellen, (2) höchster Summen-Konfidenz, (3) geringster
    /// Spreizung — deterministisch.
    private static func bestCluster(in votes: [Vote], tolerance: TimeInterval) -> Cluster? {
        guard !votes.isEmpty else { return nil }
        let sorted = votes.sorted { $0.offset < $1.offset }
        var best: Cluster?
        for i in sorted.indices {
            var window: [Vote] = []
            for j in i..<sorted.count where sorted[j].offset - sorted[i].offset <= tolerance {
                window.append(sorted[j])
            }
            let candidate = Cluster(
                votes: window,
                distinctSourceCount: Set(window.map(\.source)).count,
                sumConfidence: window.reduce(0) { $0 + $1.confidence },
                spread: (window.last?.offset ?? 0) - (window.first?.offset ?? 0)
            )
            if isBetter(candidate, than: best) { best = candidate }
        }
        return best
    }

    private static func isBetter(_ c: Cluster, than best: Cluster?) -> Bool {
        guard let b = best else { return true }
        if c.distinctSourceCount != b.distinctSourceCount {
            return c.distinctSourceCount > b.distinctSourceCount
        }
        if c.sumConfidence != b.sumConfidence { return c.sumConfidence > b.sumConfidence }
        return c.spread < b.spread
    }
}

extension VideoSync.ConfidenceLevel: Comparable {
    private var rank: Int {
        switch self {
        case .low: return 0
        case .medium: return 1
        case .high: return 2
        }
    }
    public static func < (lhs: VideoSync.ConfidenceLevel, rhs: VideoSync.ConfidenceLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}
