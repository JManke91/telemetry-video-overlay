import Foundation

/// Der Sync-Zustand zwischen Video und Telemetrie.
///
/// `autoOffset` kommt aus dem Abgleich der Zeitstempel (Video-Aufnahmezeit ↔
/// Aktivitätsstart). `manualOffset` ist der Feinabgleich des Nutzers über den
/// Slider — Action-Cam-Uhren laufen oft ein paar Sekunden falsch.
///
/// Beide werden zu `totalOffset` addiert und an
/// `TelemetryTrack.sample(at:offset:)` weitergereicht:
///
///     telemetrieZeit = videoTime + totalOffset
public struct VideoSync: Equatable, Sendable {
    /// Aus Zeitstempeln berechneter Versatz in Sekunden.
    public var autoOffset: TimeInterval
    /// Manueller Feinabgleich in Sekunden (positiv = Telemetrie läuft voraus).
    public var manualOffset: TimeInterval

    public init(autoOffset: TimeInterval = 0, manualOffset: TimeInterval = 0) {
        self.autoOffset = autoOffset
        self.manualOffset = manualOffset
    }

    /// Gesamter, an die Interpolation zu übergebender Offset.
    public var totalOffset: TimeInterval { autoOffset + manualOffset }

    /// Berechnet den Auto-Offset aus Video-Aufnahmezeit und Aktivitätsstart.
    ///
    /// Bei `videoTime == 0` (erster Frame, absolut = `videoStart`) soll die
    /// Telemetrie-Zeit `videoStart - trackStart` sein — genau dieser Wert.
    public static func autoOffset(videoStart: Date, trackStart: Date) -> TimeInterval {
        videoStart.timeIntervalSince(trackStart)
    }
}
