import Foundation

/// Eine zeitlich sortierte Folge von Telemetrie-Messpunkten plus Startzeitpunkt.
///
/// Die eigentliche Interpolation (`sample(at:offset:)`) wird in Phase 2
/// implementiert; hier steht das Grundgerüst.
public struct TelemetryTrack: Sendable {
    /// Zeitlich aufsteigend sortierte Samples.
    public private(set) var samples: [TelemetrySample]
    /// Absoluter Startzeitpunkt der Aktivität (für Video-Sync).
    public var startDate: Date
    /// **Explizit bekannte Pausen-Intervalle** (Track-Zeit), falls die Quelle sie
    /// liefert — FIT-Timer-Events (`event=timer`, `stop`→`start`) füllen das Feld
    /// (Phase 10.3). **GPX bleibt `nil`** (kennt nur Lücken, aus denen `TelemetryGaps`
    /// Pausen *erschließt*). Der Detektor **bevorzugt** diese Liste: ist sie `≠ nil`,
    /// klassifiziert er Lücken über die Pausen-Intervalle statt über die
    /// implizite-Geschwindigkeit-Heuristik. Voller Plan: `docs/TELEMETRY_GAPS.md` §4.
    public let knownPauses: [ClosedRange<TimeInterval>]?
    /// Bei der Erzeugung einmalig erkannte Aufnahme-Lücken (Pause vs. GPS-Dropout,
    /// `TelemetryGaps`). Die lücken-bewusste Interpolation (`sample(at:offset:)`)
    /// liest hieraus, ohne pro Frame neu zu scannen. Der Roh-`samples`-Stand bleibt
    /// unangetastet — die Korrektur entsteht **beim Lesen** (Phase 10.2).
    public let gaps: [TelemetryGaps.Gap]

    public init(
        samples: [TelemetrySample],
        startDate: Date,
        knownPauses: [ClosedRange<TimeInterval>]? = nil
    ) {
        let sorted = samples.sorted { $0.time < $1.time }
        self.samples = sorted
        self.startDate = startDate
        self.knownPauses = knownPauses
        self.gaps = TelemetryGaps.gaps(in: sorted, knownPauses: knownPauses)
    }

    public var isEmpty: Bool { samples.isEmpty }

    /// Dauer der Aktivität in Sekunden (0 bei < 2 Samples).
    public var duration: TimeInterval {
        guard let first = samples.first, let last = samples.last else { return 0 }
        return last.time - first.time
    }
}
