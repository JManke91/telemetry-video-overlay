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

    public init(samples: [TelemetrySample], startDate: Date) {
        self.samples = samples.sorted { $0.time < $1.time }
        self.startDate = startDate
    }

    public var isEmpty: Bool { samples.isEmpty }

    /// Dauer der Aktivität in Sekunden (0 bei < 2 Samples).
    public var duration: TimeInterval {
        guard let first = samples.first, let last = samples.last else { return 0 }
        return last.time - first.time
    }
}
