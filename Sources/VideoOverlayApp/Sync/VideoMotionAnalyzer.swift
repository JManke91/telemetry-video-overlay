import AVFoundation
import Vision
import CoreVideo
import VideoOverlayCore

/// Fehler der Video-Bewegungsanalyse.
enum VideoMotionAnalyzerError: LocalizedError {
    case noVideoTrack
    case readFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "Das Video enthält keine lesbare Videospur."
        case .readFailed(let m):
            return "Bewegungsanalyse fehlgeschlagen: \(m)"
        }
    }
}

/// Phase 9.2/9.6a (Tier 2, universeller Fallback): gewinnt ein **Bewegungssignal
/// aus den Videoframes** — ganz ohne eingebettete Kamera-Telemetrie, funktioniert
/// also mit *jeder* Kamera.
///
/// Verfahren: Frames werden bei ~`sampleRate` Hz stark **heruntergerechnet** und
/// **orientierungsbereinigt** gelesen (`AVAssetReaderVideoCompositionOutput` mit
/// kleiner `renderSize`); pro aufeinanderfolgendem Paar berechnet Vision
/// (`VNGenerateOpticalFlowRequest`) das **dichte Flussfeld** (dx, dy je Pixel).
/// Daraus entstehen zwei **mount-/roll-invariante** Probe-Kanäle:
///
/// - **Magnitude** = **Median der Fluss-Magnitude** ∝ Bodengeschwindigkeit
///   (vs. Telemetrie-Speed). Der Median ist robust gegen bewegte Objekte und
///   Wackler und mittelt — anders als ein globaler 2-DOF-Shift — den **radial
///   divergenten Vorwärtsfluss** vom Focus-of-Expansion *nicht* weg.
/// - **horizontaler Schwenk** = `|mittlerer horizontaler Fluss|` (Yaw-Proxy)
///   ∝ Kursänderungsrate (vs. Turn-Rate). Eine Kameragier erzeugt nahezu
///   uniformen Querfluss → großer Mittelwert; reine Vorwärtsfahrt erzeugt
///   antisymmetrischen Querfluss → Mittelwert ≈ 0. So trennt der Kanal Kurven
///   sauber von Geradeausfahrt.
///
/// (Der frühere `VNTranslationalImageRegistrationRequest` schätzte nur einen
/// globalen Shift = Schwenk/Wackeln und war für Vorwärts-Speed einer Front-/
/// POV-Kamera nahezu blind — AUTOSYNC §8.2. Dichter Fluss behebt das.)
///
/// Der `SignalCrossCorrelator` z-normalisiert ohnehin → die absolute Pixel-Skala
/// ist egal, nur die **zeitliche Form** zählt (Stillstand ≈ 0, Events = Ausschläge).
///
/// Läuft off-main (nicht `@MainActor`-isoliert), meldet Fortschritt und respektiert
/// `Task`-Cancellation — analog zur Export-Pipeline.
final class VideoMotionAnalyzer {

    /// Fortschritt (0…1). Wird auf einem beliebigen Thread aufgerufen.
    typealias ProgressHandler = @Sendable (Double) -> Void

    struct Options: Sendable {
        /// Analysierte Frames pro Sekunde (ganzzahlig genutzt). ~5 Hz reicht für
        /// sub-frame-Sync gegen 1-Hz-GPS und hält die Frame-Zahl klein.
        var sampleRate: Int = 5
        /// Zielhöhe der heruntergerechneten Analyse-Frames (px). ~180 px (→ ~320×180
        /// bei 16:9) ist die für dichten Fluss empfohlene, günstige Größe.
        var analysisHeight: Int = 180
        /// Beginn des Analysefensters (Clip-Sekunden).
        var startTime: TimeInterval = 0
        /// Ende des Analysefensters (Clip-Sekunden); `nil` = bis Clip-Ende.
        var endTime: TimeInterval?

        init(
            sampleRate: Int = 5,
            analysisHeight: Int = 180,
            startTime: TimeInterval = 0,
            endTime: TimeInterval? = nil
        ) {
            self.sampleRate = sampleRate
            self.analysisHeight = analysisHeight
            self.startTime = startTime
            self.endTime = endTime
        }
    }

    /// Die beiden Probe-Kanäle (relative, 0-normierte Zeitachse; `startTime` =
    /// Clip-Zeit des ersten ausgewerteten Frames).
    struct Output: Sendable {
        var magnitude: MotionSignal
        var horizontalPan: MotionSignal
    }

    init() {}

    /// Analysiert das Video und liefert die beiden Bewegungs-Probe-Kanäle.
    func analyze(
        url: URL,
        options: Options = .init(),
        onProgress: @escaping ProgressHandler
    ) async throws -> Output {
        let asset = AVURLAsset(url: url)
        let fullDuration = CMTimeGetSeconds(try await asset.load(.duration))
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoMotionAnalyzerError.noVideoTrack
        }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)

        let renderSize = Self.renderSize(
            naturalSize: naturalSize, transform: transform, targetHeight: options.analysisHeight
        )

        // Orientierungsbereinigt + heruntergerechnet über eine VideoComposition.
        // `frameDuration` subsamplet direkt auf die Analyserate (kein manuelles
        // Frame-Skipping nötig); `renderSize` liefert die kleinen Frames.
        let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, options.sampleRate)))

        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) }
        catch { throw VideoMotionAnalyzerError.readFailed(error.localizedDescription) }

        let start = max(0, options.startTime)
        let end = min(options.endTime ?? fullDuration, fullDuration)
        if end > start {
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                duration: CMTime(seconds: end - start, preferredTimescale: 600)
            )
        }

        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: [track],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = composition
        // Frames bleiben über Iterationen als `prev` referenziert → echte Kopien,
        // sonst recycelt der Decoder den Puffer unter uns.
        output.alwaysCopiesSampleData = true
        guard reader.canAdd(output) else {
            throw VideoMotionAnalyzerError.readFailed("Videospur nicht lesbar.")
        }
        reader.add(output)

        guard reader.startReading() else {
            throw VideoMotionAnalyzerError.readFailed(reader.error?.localizedDescription ?? "unbekannt")
        }

        let window = max(end - start, 1)
        let handler = VNSequenceRequestHandler()
        var previous: CVPixelBuffer?
        var magnitudeRaw: [(TimeInterval, Double?)] = []
        var panRaw: [(TimeInterval, Double?)] = []
        var lastPercent = -1

        while true {
            try Task.checkCancellation()
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))

            if let previous {
                let (magnitude, pan) = Self.opticalFlow(
                    from: previous, to: buffer, handler: handler
                )
                magnitudeRaw.append((time, magnitude))
                panRaw.append((time, pan))
            }
            previous = buffer

            if window > 0 {
                let fraction = min(max((time - start) / window, 0), 1)
                let percent = Int(fraction * 100)
                if percent != lastPercent {
                    lastPercent = percent
                    onProgress(fraction)
                }
            }
        }

        if reader.status == .failed {
            throw VideoMotionAnalyzerError.readFailed(reader.error?.localizedDescription ?? "Lesefehler")
        }
        onProgress(1)

        return Output(
            magnitude: MotionSignal.from(magnitudeRaw),
            horizontalPan: MotionSignal.from(panRaw)
        )
    }

    // MARK: - Bewegungsschätzung (dichter optischer Fluss)

    /// Dichtes Flussfeld zwischen zwei Frames via Vision, reduziert auf zwei
    /// Skalare: **(Median der Fluss-Magnitude, |mittlerer horizontaler Fluss|)**.
    /// `nil`-Paar, wenn die Flussberechnung scheitert (wird später als Lücke
    /// übersprungen).
    private static func opticalFlow(
        from reference: CVPixelBuffer,
        to floating: CVPixelBuffer,
        handler: VNSequenceRequestHandler
    ) -> (Double?, Double?) {
        let request = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: floating)
        // `.low` genügt für globale Bewegungsstatistik und ist deutlich schneller;
        // wir brauchen keinen pixelgenauen Fluss, nur seine zeitliche Form.
        request.computationAccuracy = .low
        request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        do {
            try handler.perform([request], on: reference)
            guard let observation = request.results?.first as? VNPixelBufferObservation,
                  let stats = Self.flowStatistics(observation.pixelBuffer) else {
                return (nil, nil)
            }
            return (stats.magnitude, stats.horizontal)
        } catch {
            return (nil, nil)
        }
    }

    /// Reduziert ein `TwoComponent32Float`-Flussfeld (dx, dy je Pixel) auf die
    /// beiden Probe-Skalare. Pixel werden mit `pixelStride` abgetastet (eine globale
    /// Statistik braucht nicht jeden Pixel → spart Zeit pro Frame).
    ///
    /// - `magnitude`: **Median** von `√(dx²+dy²)` (robust gegen bewegte Objekte).
    /// - `horizontal`: **Betrag des Mittels von `dx`** (Yaw-Proxy; ein uniformer
    ///   Querfluss = Gier addiert sich, antisymmetrischer Vorwärtsfluss hebt sich auf).
    static func flowStatistics(_ flow: CVPixelBuffer, pixelStride: Int = 2) -> (magnitude: Double, horizontal: Double)? {
        CVPixelBufferLockBaseAddress(flow, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(flow, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(flow) else { return nil }
        let width = CVPixelBufferGetWidth(flow)
        let height = CVPixelBufferGetHeight(flow)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(flow)
        guard width > 0, height > 0 else { return nil }

        let step = max(1, pixelStride)
        var magnitudes: [Float] = []
        magnitudes.reserveCapacity((width / step + 1) * (height / step + 1))
        var sumDx = 0.0
        var count = 0

        for y in Swift.stride(from: 0, to: height, by: step) {
            let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float.self)
            for x in Swift.stride(from: 0, to: width, by: step) {
                let dx = row[x * 2]
                let dy = row[x * 2 + 1]
                magnitudes.append((dx * dx + dy * dy).squareRoot())
                sumDx += Double(dx)
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return (magnitude: Double(Self.median(of: &magnitudes)),
                horizontal: abs(sumDx / Double(count)))
    }

    /// Median (sortiert in place; bei gerader Anzahl Mittel der beiden Mittelwerte).
    private static func median(of values: inout [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        values.sort()
        let mid = values.count / 2
        return values.count.isMultiple(of: 2) ? (values[mid - 1] + values[mid]) / 2 : values[mid]
    }

    // MARK: - Geometrie

    /// Heruntergerechnete, orientierungsbereinigte Analysegröße (gerade Kanten).
    static func renderSize(naturalSize: CGSize, transform: CGAffineTransform, targetHeight: Int) -> CGSize {
        let displayed = naturalSize.applying(transform)
        let dispW = abs(displayed.width)
        let dispH = abs(displayed.height)
        guard dispW > 0, dispH > 0 else { return CGSize(width: 160, height: 90) }

        let targetH = CGFloat(max(2, targetHeight))
        let scale = targetH / dispH
        var w = (dispW * scale).rounded()
        var h = targetH.rounded()
        w -= w.truncatingRemainder(dividingBy: 2)
        h -= h.truncatingRemainder(dividingBy: 2)
        return CGSize(width: max(w, 2), height: max(h, 2))
    }
}
