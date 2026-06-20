import Foundation

/// Welcher aus dem **Video bzw. der Kamera** gewonnene Bewegungskanal gegen
/// welchen **Telemetrie**-Kanal kreuzkorreliert wird (Phase 9, Tier 2).
///
/// Mehrere Kanäle können berechnet werden; der Koordinator nimmt den mit der
/// höheren Konfidenz. Forward-Cams liefern über den Optical-Flow oft den
/// robusteren Treffer per Yaw-Proxy (Kurven sind markante, scharfe Events),
/// Heck-/Gimbal-Setups eher über die Bewegungsmagnitude. **Liegt eingebettete
/// Kamera-IMU vor** (GoPro/Sony/Insta360/DJI, Phase 9.4), ist sie die mit
/// Abstand schärfste Probe — hochfrequente, kamera-eigene Drehrate gegen die
/// Telemetrie-Kursänderungsrate (die „moderne IMU-Cross-Correlation").
public enum VideoMotionChannel: String, Sendable, CaseIterable, Equatable {
    /// Translatorische Bewegungsmagnitude der Frames ∝ Bodengeschwindigkeit.
    case motionMagnitude
    /// Horizontaler Schwenk (Yaw-Proxy) ∝ Kursänderungsrate.
    case horizontalPan
    /// **Eingebettete Kamera-IMU** (Betrag der Drehrate) ∝ Kursänderungsrate.
    /// Gleiche Uhr wie das Video, hohe Rate → die zuverlässigste Tier-2-Probe.
    case cameraIMU

    /// Der korrespondierende Telemetrie-Referenzkanal.
    public var referenceChannel: MotionSignal.Channel {
        switch self {
        case .motionMagnitude:        return .speed
        case .horizontalPan, .cameraIMU: return .turnRate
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
        /// Konsens-Rohwerte des Kanals (Mehrfenster-Median, Phase 9.6c): Peak, PSR,
        /// Lag-Streuung, Joint-Gate-Status und Fensterzahl.
        public var consensus: SignalCrossCorrelator.Consensus
        /// Hat der Mehrfenster-Konsens das **Joint-Gate** bestanden (stabiler Lock)?
        public var accepted: Bool { consensus.accepted }

        public init(
            offset: TimeInterval,
            confidence: Double,
            channel: VideoMotionChannel,
            consensus: SignalCrossCorrelator.Consensus
        ) {
            self.offset = offset
            self.confidence = confidence
            self.channel = channel
            self.consensus = consensus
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
    ///   - windowing: Parameter des **Mehrfenster-Konsens** (Phase 9.6c) — mehrere
    ///     überlappende Fenster je Kanal, score-gewichteter Median + Joint-/Varianz-
    ///     Gate. Macht den Lock robust gegen einzelne Fehlleitungen (vorher konnte
    ///     der Schmalband-Bandpass aus 9.6b ein Einzelfenster falsch überhöhen).
    /// - Returns: die Schätzung des Kanals mit der höchsten Konfidenz, oder `nil`,
    ///   wenn kein Kanal ein verwertbares Ergebnis liefert.
    ///   - extraCenterOffsets: **Zusätzliche** Suchmitten relativ zum `initialOffset`
    ///     (Phase 9.6f, AUTOSYNC §8.3). Für NTP-Kameras ±1 h, um Zeitzonen-/DST-Patzer
    ///     abzufangen: jede Mitte wird mit `± options.maxLag` durchsucht, das beste
    ///     Ergebnis über alle Mitten **und** Kanäle gewinnt. Leer = nur `initialOffset`
    ///     (rückwärtskompatibel).
    public static func estimate(
        track: TelemetryTrack,
        probes: [VideoMotionChannel: MotionSignal],
        initialOffset: TimeInterval = 0,
        extraCenterOffsets: [TimeInterval] = [],
        options: SignalCrossCorrelator.Options = .init(),
        windowing: SignalCrossCorrelator.Windowing = .init()
    ) -> Estimate? {
        // Bestes Ergebnis über die gegebenen Suchmitten und alle Kanäle.
        func bestOver(_ centers: [TimeInterval]) -> Estimate? {
            var best: Estimate?
            for channel in VideoMotionChannel.allCases {
                guard let probe = probes[channel], !probe.isEmpty else { continue }
                let reference = MotionSignal.reference(from: track, channel: channel.referenceChannel)
                guard !reference.isEmpty else { continue }

                for center in centers {
                    // `SignalCrossCorrelator` arbeitet auf den **relativen** Achsen (beide
                    // Signale auf ihren ersten gültigen Punkt 0-normiert) und liefert `off`
                    // mit `relRef = relProbe + off`. Zurück auf die absolute Telemetrie-/
                    // Clip-Zeit (mit `relRef = telemZeit − refStart`, `relProbe = videoTime
                    // − probeStart`):
                    //
                    //     telemZeit − refStart = (videoTime − probeStart) + off
                    //     telemZeit = videoTime + (off + refStart − probeStart)
                    //
                    // Damit entspricht der absolute Offset `center` dem relativen
                    // Lag `center − refStart + probeStart` → genau die Suchmitte.
                    var channelOptions = options
                    channelOptions.lagCenter = center - reference.startTime + probe.startTime

                    guard let c = SignalCrossCorrelator.estimateConsensus(
                        reference: reference, probe: probe, options: channelOptions, windowing: windowing
                    ) else { continue }

                    let absolute = c.offset + reference.startTime - probe.startTime
                    let estimate = Estimate(
                        offset: absolute, confidence: c.confidence, channel: channel, consensus: c
                    )
                    best = preferred(estimate, over: best)
                }
            }
            return best
        }

        // Zentrale Suchmitte = der vertrauenswürdige Tier-0/1-Prior.
        let central = bestOver([initialOffset])
        guard !extraCenterOffsets.isEmpty else { return central }

        // Extra-Mitten (±1 h, DST/Zeitzonen-Schutz, Phase 9.6f) **getrennt** auswerten.
        // Sie dürfen den zentralen Prior nur überstimmen, wenn sie einen *entscheidend*
        // stärkeren Lock liefern: bestandenes Joint-Gate **und** hohe Konfidenz **und**
        // der zentrale Lock ist nicht selbst stabil. Ein echter DST-Versatz erzeugt am
        // ±1-h-Punkt einen klaren Treffer, während die Mitte leer bleibt; ein bloßer
        // Schein-Peak (kurzer/schwacher Clip) erreicht diese Schwelle nicht und kann
        // den Nutzer so nicht mehr „eine Stunde weit weg" snappen (AUTOSYNC §8.6).
        let extra = bestOver(extraCenterOffsets.map { initialOffset + $0 })
        guard let extra else { return central }
        guard let central else { return extra }

        let centralIsStable = central.accepted
            && VideoSync.confidenceLevel(central.confidence) != .low
        let extraIsDecisive = extra.accepted
            && VideoSync.confidenceLevel(extra.confidence) == .high
            && !centralIsStable
        return extraIsDecisive ? extra : central
    }

    /// Bevorzugt ein Ergebnis mit bestandenem Joint-Gate; bei Gleichstand die höhere
    /// Konfidenz (strikt → das zuerst gefundene gewinnt bei exaktem Gleichstand).
    private static func preferred(_ estimate: Estimate, over best: Estimate?) -> Estimate {
        guard let b = best else { return estimate }
        if estimate.accepted != b.accepted { return estimate.accepted ? estimate : b }
        return estimate.confidence > b.confidence ? estimate : b
    }
}
