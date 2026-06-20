import Foundation
import VideoOverlayCore

/// **TEMPORÄRE Entwickler-Sonde** (nicht Teil der UI): misst den heutigen
/// Auto-Sync-Codepfad headless gegen ein echtes Video + Telemetrie-Paar und
/// druckt Offset/Konfidenz/Fenster. Aufruf:
///
///     swift run VideoOverlayApp --autosync-probe <video> <telemetrie.gpx|fit>
///
/// Spiegelt `ProjectViewModel.autoDetectSync()` so genau wie möglich (gleicher
/// Analyzer, gleiche 9.6f-Fensterlogik, gleiche IMU-Bevorzugung), um zu prüfen,
/// ob 9.6f/9.6a/10.4 den `evening-ride`-Fall (~7,5 s Uhren-Drift) inzwischen
/// lösen. Nach der Messung wieder entfernen.
enum AutoSyncProbe {

    static func run(video videoURL: URL, telemetry telemetryURL: URL) async {
        func line(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
        line("== Auto-Sync-Sonde ==")
        line("Video:      \(videoURL.lastPathComponent)")
        line("Telemetrie: \(telemetryURL.lastPathComponent)")

        do {
            let video = try await VideoImporter.load(url: videoURL)
            let track = try TelemetryImporter.track(from: telemetryURL)

            line("")
            line("-- Eingaben --")
            line("Video creationDate: \(video.creationDate.map(iso) ?? "—")")
            line("Video make/model:   \(video.cameraMake ?? "—") / \(video.cameraModel ?? "—")")
            line("Video Dauer:        \(fmt(video.duration)) s")
            line("Track startDate:    \(iso(track.startDate))")
            line("Track Dauer:        \(fmt(track.duration)) s, \(track.samples.count) Samples")

            // Eingebettete Telemetrie best-effort (wie loadVideo) — für iPhone leer.
            var embeddedIMU: MotionSignal?
            var embeddedHasUTC = false
            var embeddedCamera = false
            if let result = try? await EmbeddedTelemetryExtractor().extract(from: videoURL) {
                embeddedCamera = true
                embeddedHasUTC = result.hasUTC
                if result.hasIMU { embeddedIMU = result.imu }
                line("Eingebettet:        Kamera=\(result.camera.type), GPS=\(result.hasGPS), IMU=\(result.hasIMU), UTC=\(result.hasUTC)")
            } else {
                line("Eingebettet:        keine (Optical-Flow-Pfad)")
            }

            // Tier 0/1-Anker (wie ProjectViewModel.autoOffset).
            let embeddedUTC: Date? = embeddedHasUTC ? track.startDate : nil
            let autoOffset = VideoSync.autoOffset(
                embeddedGPSUTC: embeddedUTC, creationDate: video.creationDate, trackStart: track.startDate
            ) ?? 0

            // 9.6f-Fenster nach Uhr-Klassifikation.
            let trust = SyncSearchWindow.classify(
                hasEmbeddedUTC: embeddedHasUTC, hasEmbeddedCamera: embeddedCamera,
                make: video.cameraMake, model: video.cameraModel
            )
            let window = SyncSearchWindow.window(for: trust)
            line("")
            line("-- Tier 0/1 + Fenster --")
            line("autoOffset (Prior): \(signed(autoOffset)) s")
            line("Uhr-Klasse:         \(trust.rawValue)")
            line("Suchfenster:        ±\(fmt(window.maxLag)) s, Extra-Mitten \(window.extraCenterOffsets)")

            // Phase 9.5b: iPhone-Einzelpunkt-Anker (räumlich, uhren-unabhängig).
            line("")
            line("-- 9.5b Einzelpunkt-Anker --")
            if let coordinate = video.startCoordinate {
                line(String(format: "Startkoordinate:    %+.5f, %+.5f", coordinate.latitude, coordinate.longitude))
                if let a = SinglePointAnchor.estimate(anchor: coordinate, track: track, prior: autoOffset) {
                    line("Anker-Offset:       \(signed(a.offset)) s   (conf \(fmt(a.confidence)))")
                    line("Δ zu Zeitstempel:   \(signed(a.offset - autoOffset)) s")
                    line("Distanz/Plateau:    \(fmt(a.distance)) m / \(fmt(a.span)) s, Durchfahrten=\(a.passCount)")
                } else {
                    line("Anker:              kein Treffer (zu weit von der Strecke)")
                }
            } else {
                line("Startkoordinate:    — (keine Container-Location)")
            }

            // Probe gewinnen (IMU bevorzugt, sonst Optical-Flow) — wie autoDetectSync.
            let probes: [VideoMotionChannel: MotionSignal]
            if let imu = embeddedIMU, !imu.isEmpty {
                probes = [.cameraIMU: imu]
                line("Probe:              eingebettete IMU")
            } else {
                line("Probe:              Optical-Flow (analysiere Frames …)")
                let out = try await VideoMotionAnalyzer().analyze(url: video.url) { _ in }
                probes = [.motionMagnitude: out.magnitude, .horizontalPan: out.horizontalPan]
                line("  Magnitude-Punkte: \(out.magnitude.points.count), Pan-Punkte: \(out.horizontalPan.points.count)")
            }

            // Phase 9.6e: Stop→Losfahren-Event-Aligner (Flow-Magnitude ↔ GPS-Departure).
            line("")
            line("-- 9.6e Stop→Los-Event-Aligner --")
            if let magnitude = probes[.motionMagnitude] {
                if let s = StopGoEventAligner.estimate(videoMotion: magnitude, track: track, prior: autoOffset) {
                    line("Aligner-Offset:     \(signed(s.offset)) s   (conf \(fmt(s.confidence)))")
                    line("Δ zu Zeitstempel:   \(signed(s.offset - autoOffset)) s")
                    line("Video-Start/GPS-Dep:\(fmt(s.videoMotionStart)) s / \(fmt(s.gpsDeparture)) s "
                        + "(span \(fmt(s.span)) s, Pause=\(s.fromPauseGap), Kand.=\(s.departureCount))")
                } else {
                    line("Aligner:            kein Event (kein Ruhe→Anfahr im Clip / kein GPS-Departure)")
                }
            } else {
                line("Aligner:            — (keine Magnitude-Probe; IMU-Pfad)")
            }

            // Pro-Kanal-Einsicht zusätzlich zum Gesamt-Besten.
            line("")
            line("-- Kanäle einzeln --")
            for (ch, p) in probes {
                if let e = AutoSyncCoordinator.estimate(
                    track: track, probes: [ch: p], initialOffset: autoOffset,
                    extraCenterOffsets: window.extraCenterOffsets, options: .init(maxLag: window.maxLag)
                ) {
                    line("\(pad(ch.rawValue)) offset=\(signed(e.offset)) conf=\(fmt(e.confidence)) "
                        + "accepted=\(e.accepted) peak=\(fmt(e.consensus.peak)) "
                        + "psr=\(fmt(e.consensus.psr)) spread=\(fmt(e.consensus.lagSpread))s win=\(e.consensus.windowCount)")
                } else {
                    line("\(pad(ch.rawValue)) — kein Ergebnis")
                }
            }

            // Zentral-only (ohne ±1-h-Extra-Mitten): findet das enge Fenster den
            // wahren Offset, wenn die DST-Mitten ihn nicht überstimmen?
            line("")
            line("-- Nur zentrales ±\(fmt(window.maxLag))-s-Fenster (ohne ±1-h-Mitten) --")
            for (ch, p) in probes {
                if let e = AutoSyncCoordinator.estimate(
                    track: track, probes: [ch: p], initialOffset: autoOffset,
                    extraCenterOffsets: [], options: .init(maxLag: window.maxLag)
                ) {
                    line("\(pad(ch.rawValue)) offset=\(signed(e.offset)) Δ=\(signed(e.offset - autoOffset)) "
                        + "conf=\(fmt(e.confidence)) accepted=\(e.accepted) peak=\(fmt(e.consensus.peak)) win=\(e.consensus.windowCount)")
                } else {
                    line("\(pad(ch.rawValue)) — kein Ergebnis")
                }
            }

            // Zusätzlich: enges ±12-s-Fenster, zentral (sollte den −7,5-s-Drift einfangen).
            line("")
            line("-- Enges zentrales ±12-s-Fenster --")
            for (ch, p) in probes {
                if let e = AutoSyncCoordinator.estimate(
                    track: track, probes: [ch: p], initialOffset: autoOffset,
                    extraCenterOffsets: [], options: .init(maxLag: 12)
                ) {
                    line("\(pad(ch.rawValue)) offset=\(signed(e.offset)) Δ=\(signed(e.offset - autoOffset)) "
                        + "conf=\(fmt(e.confidence)) accepted=\(e.accepted) peak=\(fmt(e.consensus.peak)) win=\(e.consensus.windowCount)")
                } else {
                    line("\(pad(ch.rawValue)) — kein Ergebnis")
                }
            }

            // Gesamtergebnis (wie autoDetectSync es nähme).
            line("")
            line("-- Gesamt-Ergebnis --")
            if let e = AutoSyncCoordinator.estimate(
                track: track, probes: probes, initialOffset: autoOffset,
                extraCenterOffsets: window.extraCenterOffsets, options: .init(maxLag: window.maxLag)
            ) {
                let level = VideoSync.confidenceLevel(e.confidence)
                line("Kanal:              \(e.channel.rawValue)")
                line("erkannter Offset:   \(signed(e.offset)) s   (conf \(fmt(e.confidence)) = \(level.rawValue))")
                line("Δ zu Zeitstempel:   \(signed(e.offset - autoOffset)) s   (das ist die Drift-Korrektur)")
                line("würde gesnappt:     \(level != .low ? "JA" : "NEIN (nur Vorschlag)")")
                line("erwartet (Befund §8.6): ~+2701.5 s, Korrektur ~ -7.5 s")
            } else {
                line("kein verwertbarer Offset gefunden")
            }
        } catch {
            line("FEHLER: \(error.localizedDescription)")
        }
        line("== Ende ==")
    }

    private static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }
    private static func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
    private static func signed(_ x: Double) -> String { String(format: "%+.1f", x) }
    private static func pad(_ s: String) -> String { s.padding(toLength: 18, withPad: " ", startingAt: 0) }
}
