import Foundation
import CoreLocation

/// Ein eindimensionales Bewegungssignal `[(t, value)]` für die
/// Kreuzkorrelations-Synchronisation (Phase 9, Tier 2).
///
/// Die Zeitachse ist **relativ** (Sekunden ab dem ersten Punkt; `t` startet bei
/// 0). Der Wert ist die jeweilige Bewegungsgröße (z. B. Geschwindigkeit,
/// |Beschleunigung| oder |Kursänderungsrate|). Die absolute Skala ist
/// irrelevant — der Korrelator z-normalisiert ohnehin, nur die **zeitliche Form**
/// zählt.
///
/// `MotionSignal` ist rein/`Foundation`-only und deterministisch testbar.
public struct MotionSignal: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        /// Zeit in Sekunden, relativ zum ersten Punkt (beginnt bei 0).
        public var t: TimeInterval
        public var value: Double

        public init(t: TimeInterval, value: Double) {
            self.t = t
            self.value = value
        }
    }

    /// Zeitlich aufsteigend sortierte Punkte (erster Punkt bei `t == 0`).
    public private(set) var points: [Point]

    /// Absolute Zeit (Sekunden) des ersten Punkts **vor** der 0-Normierung —
    /// der Wert, der von der Originalachse abgezogen wurde. Nötig, um aus einem
    /// relativen Korrelations-Lag wieder einen **absoluten** Offset zu gewinnen
    /// (siehe `AutoSyncCoordinator`). Direkt konstruierte Signale haben `0`.
    public private(set) var startTime: TimeInterval

    public init(points: [Point], startTime: TimeInterval = 0) {
        self.points = points.sorted { $0.t < $1.t }
        self.startTime = startTime
    }

    public var isEmpty: Bool { points.isEmpty }

    /// Dauer in Sekunden (0 bei < 2 Punkten).
    public var duration: TimeInterval {
        guard let first = points.first, let last = points.last else { return 0 }
        return last.t - first.t
    }

    /// Baut ein Signal aus Roh-Paaren `(absoluteTime, value?)`. `nil`-Werte werden
    /// übersprungen; die Zeitachse wird auf den ersten **gültigen** Punkt
    /// nullnormiert.
    public static func from(_ raw: [(TimeInterval, Double?)]) -> MotionSignal {
        let valid = raw.compactMap { (t, v) -> (TimeInterval, Double)? in
            guard let v, v.isFinite else { return nil }
            return (t, v)
        }
        guard let t0 = valid.first?.0 else { return MotionSignal(points: []) }
        return MotionSignal(points: valid.map { Point(t: $0.0 - t0, value: $0.1) }, startTime: t0)
    }
}

// MARK: - Builder aus TelemetryTrack

extension MotionSignal {
    /// Welcher Bewegungskanal aus der Telemetrie als Referenzsignal dient.
    public enum Channel: String, Sendable, CaseIterable {
        /// Geschwindigkeit (m/s). Direkt vorhanden bzw. abgeleitet.
        case speed
        /// Betrag der Längsbeschleunigung |dv/dt| (m/s²).
        case acceleration
        /// Betrag der Kursänderungsrate |dΨ/dt| aus aufeinanderfolgenden
        /// GPS-Headings (rad/s) — Kurven sind markante, robuste Events.
        case turnRate
    }

    /// Erzeugt das Referenzsignal aus einem `TelemetryTrack`.
    ///
    /// - Returns: ein `MotionSignal` des gewünschten Kanals, oder ein leeres
    ///   Signal, wenn die nötigen Felder fehlen.
    public static func reference(from track: TelemetryTrack, channel: Channel) -> MotionSignal {
        switch channel {
        case .speed:        return speed(from: track)
        case .acceleration: return acceleration(from: track)
        case .turnRate:     return turnRate(from: track)
        }
    }

    /// Geschwindigkeitskanal (m/s) direkt aus `sample.speed`.
    static func speed(from track: TelemetryTrack) -> MotionSignal {
        from(track.samples.map { ($0.time, $0.speed) })
    }

    /// |Beschleunigung| = |dv/dt| über zentrale Differenzen der Geschwindigkeit.
    static func acceleration(from track: TelemetryTrack) -> MotionSignal {
        let s = track.samples
        // Nur Samples mit Geschwindigkeit (Reihenfolge erhalten).
        let v = s.compactMap { sample -> (TimeInterval, Double)? in
            guard let speed = sample.speed else { return nil }
            return (sample.time, speed)
        }
        guard v.count >= 3 else { return MotionSignal(points: []) }

        var raw: [(TimeInterval, Double?)] = []
        raw.reserveCapacity(v.count)
        for i in 0..<v.count {
            let lo = max(0, i - 1), hi = min(v.count - 1, i + 1)
            let dt = v[hi].0 - v[lo].0
            let a = dt > 0 ? abs(v[hi].1 - v[lo].1) / dt : nil
            raw.append((v[i].0, a))
        }
        return from(raw)
    }

    /// |Kursänderungsrate| (rad/s) aus aufeinanderfolgenden GPS-Headings.
    static func turnRate(from track: TelemetryTrack) -> MotionSignal {
        let coords = track.samples.compactMap { sample -> (TimeInterval, CLLocationCoordinate2D)? in
            guard let c = sample.coordinate else { return nil }
            return (sample.time, c)
        }
        guard coords.count >= 3 else { return MotionSignal(points: []) }

        // Heading je Segment (zwischen Punkt i und i+1).
        var headings: [Double] = []
        headings.reserveCapacity(coords.count - 1)
        for i in 0..<(coords.count - 1) {
            headings.append(bearing(coords[i].1, coords[i + 1].1))
        }

        // Kursänderungsrate am inneren Punkt i (zwischen Segment i-1 und i).
        var raw: [(TimeInterval, Double?)] = []
        for i in 1..<(coords.count - 1) {
            let dPsi = angularDifference(headings[i - 1], headings[i])
            let dt = coords[i + 1].0 - coords[i - 1].0
            let rate = dt > 0 ? abs(dPsi) / dt : nil
            raw.append((coords[i].0, rate))
        }
        return from(raw)
    }

    // MARK: - Geometrie

    /// Anfangskurs (rad, 0 = Nord) von `a` nach `b`.
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return atan2(y, x)
    }

    /// Vorzeichenbehaftete Winkeldifferenz `b - a`, gewickelt auf (-π, π].
    static func angularDifference(_ a: Double, _ b: Double) -> Double {
        var d = b - a
        while d > .pi { d -= 2 * .pi }
        while d <= -(.pi) { d += 2 * .pi }
        return d
    }
}
