import Foundation

/// Welcher aus dem **Video** gewonnene Bewegungskanal gegen welchen
/// **Telemetrie**-Kanal kreuzkorreliert wird (Phase 9, Tier 2).
///
/// Beide Kanäle werden berechnet; der Koordinator nimmt den mit der höheren
/// Konfidenz. Forward-Cams liefern oft den robusteren Treffer über den
/// Yaw-Proxy (Kurven sind markante, scharfe Events), Heck-/Gimbal-Setups eher
/// über die Bewegungsmagnitude — daher beide.
public enum VideoMotionChannel: String, Sendable, CaseIterable, Equatable {
    /// Translatorische Bewegungsmagnitude der Frames ∝ Bodengeschwindigkeit.
    case motionMagnitude
    /// Horizontaler Schwenk (Yaw-Proxy) ∝ Kursänderungsrate.
    case horizontalPan

    /// Der korrespondierende Telemetrie-Referenzkanal.
    public var referenceChannel: MotionSignal.Channel {
        switch self {
        case .motionMagnitude: return .speed
        case .horizontalPan:   return .turnRate
        }
    }
}

/// Koordiniert die Kreuzkorrelations-Synchronisation (Tier 2, der uhren-unabhängige
/// Kern): baut die Telemetrie-Referenzsignale aus dem `TelemetryTrack`, korreliert
/// sie gegen die aus dem Video gewonnenen Probe-Signale und liefert den **absoluten**
/// Offset des Kanals mit der höchsten Konfidenz.
///
/// Rein/`Foundation`-only und deterministisch → voll unit-testbar (die
/// AVFoundation/Vision-Frame-Analyse liegt in `VideoMotionAnalyzer`, App-Schicht).
public enum AutoSyncCoordinator {

    /// Eine Offset-Schätzung samt Konfidenz und Herkunftskanal.
    public struct Estimate: Equatable, Sendable {
        /// **Absoluter** Versatz mit der Konvention `telemetrieZeit = videoTime +
        /// offset` — direkt als `VideoSync`-Basis bzw. Slider-Snap verwendbar.
        public var offset: TimeInterval
        /// Kombinierte Konfidenz 0…1 (vom `SignalCrossCorrelator`).
        public var confidence: Double
        /// Welcher Probe-Kanal gewonnen hat.
        public var channel: VideoMotionChannel
        /// Rohergebnis der Kreuzkorrelation (relativer Lag, Peak, PSR).
        public var correlation: SignalCrossCorrelator.Result

        public init(
            offset: TimeInterval,
            confidence: Double,
            channel: VideoMotionChannel,
            correlation: SignalCrossCorrelator.Result
        ) {
            self.offset = offset
            self.confidence = confidence
            self.channel = channel
            self.correlation = correlation
        }
    }

    /// Schätzt den besten Offset aus Telemetrie + Video-Bewegungssignalen.
    ///
    /// - Parameters:
    ///   - track: geladene Telemetrie (liefert die Referenzkanäle Speed/Turn-Rate).
    ///   - probes: aus dem Video gewonnene Bewegungssignale je Kanal (relative,
    ///     0-normierte Zeitachse; `startTime` = Clip-Zeit des ersten Frames).
    ///   - initialOffset: **Tier-0/1-Startwert** (Zeitstempel-/GPS-UTC-Offset,
    ///     `telemetrieZeit = videoTime + initialOffset`). Der Lag-Suchbereich wird
    ///     darauf zentriert (`± options.maxLag`) — unverzichtbar, damit ein kurzer
    ///     Clip seine Stelle in einem langen Track findet statt blind den
    ///     Track-Anfang zu durchsuchen.
    ///   - options: Korrelations-Parameter (Lag-Bereich, Bandpass …). `lagCenter`
    ///     wird je Kanal aus `initialOffset` gesetzt und überschrieben.
    /// - Returns: die Schätzung des Kanals mit der höchsten Konfidenz, oder `nil`,
    ///   wenn kein Kanal ein verwertbares Ergebnis liefert.
    public static func estimate(
        track: TelemetryTrack,
        probes: [VideoMotionChannel: MotionSignal],
        initialOffset: TimeInterval = 0,
        options: SignalCrossCorrelator.Options = .init()
    ) -> Estimate? {
        var best: Estimate?
        for channel in VideoMotionChannel.allCases {
            guard let probe = probes[channel], !probe.isEmpty else { continue }
            let reference = MotionSignal.reference(from: track, channel: channel.referenceChannel)
            guard !reference.isEmpty else { continue }

            // `SignalCrossCorrelator` arbeitet auf den **relativen** Achsen (beide
            // Signale auf ihren ersten gültigen Punkt 0-normiert) und liefert `off`
            // mit `relRef = relProbe + off`. Zurück auf die absolute Telemetrie-/
            // Clip-Zeit (mit `relRef = telemZeit − refStart`, `relProbe = videoTime
            // − probeStart`):
            //
            //     telemZeit − refStart = (videoTime − probeStart) + off
            //     telemZeit = videoTime + (off + refStart − probeStart)
            //
            // Damit entspricht der absolute Offset `initialOffset` dem relativen
            // Lag `initialOffset − refStart + probeStart` → genau die Suchmitte.
            var channelOptions = options
            channelOptions.lagCenter = initialOffset - reference.startTime + probe.startTime

            guard let r = SignalCrossCorrelator.estimateOffset(
                reference: reference, probe: probe, options: channelOptions
            ) else { continue }

            let absolute = r.offset + reference.startTime - probe.startTime
            let estimate = Estimate(
                offset: absolute, confidence: r.confidence, channel: channel, correlation: r
            )
            if best == nil || estimate.confidence > best!.confidence {
                best = estimate
            }
        }
        return best
    }
}
