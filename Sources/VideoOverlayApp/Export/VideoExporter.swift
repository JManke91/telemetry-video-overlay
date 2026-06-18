import AVFoundation
import CoreImage
import VideoToolbox
import VideoOverlayCore

/// Fehler der Export-Pipeline.
enum ExportError: LocalizedError {
    case noVideoTrack
    case readerSetupFailed(String)
    case writerSetupFailed(String)
    case pixelBufferPoolUnavailable
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "Das Video enthält keine Videospur."
        case .readerSetupFailed(let m):
            return "Lesen des Videos fehlgeschlagen: \(m)"
        case .writerSetupFailed(let m):
            return "Schreiben der Zieldatei fehlgeschlagen: \(m)"
        case .pixelBufferPoolUnavailable:
            return "Konnte keinen Pixelpuffer für die Ausgabe anlegen."
        case .writeFailed(let m):
            return "Export abgebrochen: \(m)"
        }
    }
}

/// Phase 5: Brennt das Telemetrie-Overlay frame-für-frame ins Video und schreibt
/// eine neue Datei.
///
/// Pipeline: `AVAssetReader` dekodiert die Videoframes (BGRA), pro Frame wird der
/// passende Telemetrie-Sample interpoliert, das `HUDOverlay` via `ImageRenderer`
/// rasterisiert (siehe `OverlayRasterizer`) und per Core Image über den Frame
/// composited; `AVAssetWriter` encodiert das Ergebnis (VideoToolbox-Hardware,
/// H.264/HEVC). Die Audiospur wird unverändert durchgeschleift.
///
/// Bewusst Reader/Writer statt `AVVideoCompositing`: Der `ImageRenderer` ist
/// `@MainActor`-gebunden — der Pull-Loop erlaubt einen kontrollierten Hop zum
/// Main-Actor pro Frame, statt im Compositor-Callback der AVFoundation zu hängen.
final class VideoExporter {

    /// Fortschritt (0…1). Wird auf einem beliebigen Thread aufgerufen.
    typealias ProgressHandler = @Sendable (Double) -> Void

    init() {}

    /// Core-Image-Kontext, passend zum Farbraum der Quelle. Für HDR ein
    /// erweitert-linearer BT.2020-Arbeitsraum mit Half-Float-Format, damit
    /// Werte > 1.0 (Highlights) nicht beim Compositing geclippt werden.
    private static func makeContext(deep: Bool) -> CIContext {
        var options: [CIContextOption: Any] = [:]
        if deep {
            options[.workingColorSpace] = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020) as Any
            options[.workingFormat] = CIFormat.RGBAh
        }
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }

    /// Führt den Export aus. `rasterizer` ist `nil`, wenn kein Track geladen ist —
    /// dann wird das Video nur re-encodiert. Respektiert `Task`-Cancellation.
    func export(
        sourceURL: URL,
        outputURL: URL,
        settings: ExportSettings,
        rasterizer: OverlayRasterizer?,
        onProgress: @escaping ProgressHandler
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let duration = CMTimeGetSeconds(try await asset.load(.duration))

        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let formatDescriptions = try await videoTrack.load(.formatDescriptions)
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first

        // Farbraum der Quelle erkennen: iPhone-Material ist oft HDR (BT.2020 +
        // HLG, 10-bit). Würde man nach 8-bit-sRGB rendern, ginge HDR verloren und
        // das Bild wirkt heller/flauer. Darum erhalten wir den Quell-Farbraum
        // (10-bit, HDR-Transferfunktion, HEVC Main10) statt zu konvertieren.
        let color = ColorInfo(formatDescriptions: formatDescriptions)
        let pixelFormat = color.pixelFormat
        let ciContext = Self.makeContext(deep: color.deep)

        let outputSize = Self.outputSize(
            naturalSize: naturalSize,
            transform: preferredTransform,
            resolution: settings.resolution
        )

        // Vorhandene Datei am Ziel entfernen (Writer scheitert sonst).
        try? FileManager.default.removeItem(at: outputURL)

        // MARK: Reader
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) }
        catch { throw ExportError.readerSetupFailed(error.localizedDescription) }

        // Orientierung über eine `AVVideoComposition` lösen (AVFoundation wendet
        // die `preferredTransform` korrekt an → aufrechte Frames). Bewusst NICHT
        // die Rotation manuell auf eine `CIImage` anwenden: deren Ursprung ist
        // unten-links, der Transform aber oben-links → sonst Vertikal-Flip.
        let videoComposition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)

        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
        )
        videoOutput.videoComposition = videoComposition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw ExportError.readerSetupFailed("Videospur nicht lesbar.")
        }
        reader.add(videoOutput)

        // Audio unverändert (nil-Settings = Originalformat → Passthrough).
        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let out = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            if reader.canAdd(out) {
                reader.add(out)
                audioOutput = out
            }
        }

        // MARK: Writer
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov) }
        catch { throw ExportError.writerSetupFailed(error.localizedDescription) }

        // 10-bit/HDR-Material braucht einen 10-bit-fähigen Codec — H.264 kann das
        // nicht, also auf HEVC ausweichen. ProRes/HEVC bleiben wie gewählt.
        let codec: AVVideoCodecType = (color.deep && !settings.codec.supportsDeepColor)
            ? .hevc : settings.codec.avCodec

        var videoSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(outputSize.width),
            AVVideoHeightKey: Int(outputSize.height)
        ]
        // ProRes ist qualitätsbasiert → keine Bitrate/Profil-Settings.
        if !settings.codec.isProRes {
            var compression: [String: Any] = [AVVideoAverageBitRateKey: settings.averageBitRate]
            if color.deep {
                compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
            }
            videoSettings[AVVideoCompressionPropertiesKey] = compression
        }
        if let props = color.videoColorProperties {
            videoSettings[AVVideoColorPropertiesKey] = props
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else {
            throw ExportError.writerSetupFailed("Video-Encoder nicht verfügbar.")
        }
        writer.add(videoInput)

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                kCVPixelBufferWidthKey as String: Int(outputSize.width),
                kCVPixelBufferHeightKey as String: Int(outputSize.height)
            ]
        )

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        // MARK: Start
        guard reader.startReading() else {
            throw ExportError.readerSetupFailed(reader.error?.localizedDescription ?? "unbekannt")
        }
        guard writer.startWriting() else {
            throw ExportError.writerSetupFailed(writer.error?.localizedDescription ?? "unbekannt")
        }
        writer.startSession(atSourceTime: .zero)

        guard let pool = adaptor.pixelBufferPool else {
            reader.cancelReading()
            writer.cancelWriting()
            throw ExportError.pixelBufferPoolUnavailable
        }

        // MARK: Video + Audio (nebenläufig!)
        // Der Writer interleavt beide Spuren und drosselt einen Input, bis der
        // andere zeitlich nachzieht. Würde man erst das ganze Video und dann erst
        // Audio schreiben, blockiert der Video-Input für immer (Deadlock). Daher
        // beide Inputs gleichzeitig füttern — je eigener Output/Input ist thread-safe.
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await self.processVideo(
                        videoOutput: videoOutput,
                        videoInput: videoInput,
                        adaptor: adaptor,
                        pool: pool,
                        writer: writer,
                        outputSize: outputSize,
                        ciContext: ciContext,
                        colorInfo: color,
                        rasterizer: rasterizer,
                        duration: duration,
                        onProgress: onProgress
                    )
                }
                if let audioOutput, let audioInput {
                    group.addTask {
                        try await self.passthroughAudio(
                            output: audioOutput, input: audioInput, writer: writer
                        )
                    }
                }
                try await group.waitForAll()
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }

        // MARK: Abschluss
        if reader.status == .failed {
            writer.cancelWriting()
            throw ExportError.writeFailed(reader.error?.localizedDescription ?? "Lesefehler")
        }
        await writer.finishWriting()
        if writer.status == .failed {
            try? FileManager.default.removeItem(at: outputURL)
            throw ExportError.writeFailed(writer.error?.localizedDescription ?? "Schreibfehler")
        }
        onProgress(1)
    }

    // MARK: - Video-Verarbeitung

    private func processVideo(
        videoOutput: AVAssetReaderOutput,
        videoInput: AVAssetWriterInput,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        pool: CVPixelBufferPool,
        writer: AVAssetWriter,
        outputSize: CGSize,
        ciContext: CIContext,
        colorInfo: ColorInfo,
        rasterizer: OverlayRasterizer?,
        duration: Double,
        onProgress: @escaping ProgressHandler
    ) async throws {
        var lastPercent = -1
        var renderColorSpace: CGColorSpace?   // einmal aus dem ersten Frame ableiten
        var lastOverlayKey = Int.min          // Dedup ohne MainActor-Hop
        var lastOverlay: CGImage?
        while true {
            try Task.checkCancellation()

            guard let sampleBuffer = videoOutput.copyNextSampleBuffer() else { break }
            guard let srcBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }

            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let videoTime = CMTimeGetSeconds(pts)

            // Overlay für diesen Zeitpunkt. Ändert sich der Quantum-Key gegenüber
            // dem letzten Frame nicht, wird das Bild ohne MainActor-Hop wiederverwendet.
            let overlay: CGImage?
            if let rasterizer {
                let key = rasterizer.quantizedKey(forVideoTime: videoTime)
                if key == lastOverlayKey {
                    overlay = lastOverlay
                } else {
                    overlay = await rasterizer.image(forVideoTime: videoTime)
                    lastOverlayKey = key
                    lastOverlay = overlay
                }
            } else {
                overlay = nil
            }

            guard let outBuffer = makePixelBuffer(from: pool) else {
                throw ExportError.pixelBufferPoolUnavailable
            }
            let cs = renderColorSpace ?? colorInfo.renderColorSpace(for: srcBuffer)
            renderColorSpace = cs
            composite(
                source: srcBuffer,
                overlay: overlay,
                outputSize: outputSize,
                ciContext: ciContext,
                renderColorSpace: cs,
                into: outBuffer
            )

            try await waitUntilReady(videoInput, writer: writer)
            adaptor.append(outBuffer, withPresentationTime: pts)

            if duration > 0 {
                let fraction = min(videoTime / duration, 1)
                let percent = Int(fraction * 100)
                if percent != lastPercent {       // nur bei %-Wechsel melden
                    lastPercent = percent
                    onProgress(fraction)
                }
            }
        }
        videoInput.markAsFinished()
    }

    private func passthroughAudio(
        output: AVAssetReaderTrackOutput,
        input: AVAssetWriterInput,
        writer: AVAssetWriter
    ) async throws {
        while true {
            try Task.checkCancellation()
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            try await waitUntilReady(input, writer: writer)
            input.append(sampleBuffer)
        }
        input.markAsFinished()
    }

    /// Wartet (kooperativ) bis der Writer-Input wieder Daten annimmt — ersetzt
    /// den `requestMediaDataWhenReady`-Callback und hält die Logik linear.
    /// Bricht ab, falls der Writer in einen Fehlerzustand gerät (sonst Endlos-Loop).
    private func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        while !input.isReadyForMoreMediaData {
            if writer.status == .failed {
                throw ExportError.writeFailed(writer.error?.localizedDescription ?? "Writer-Fehler")
            }
            try Task.checkCancellation()
            try? await Task.sleep(nanoseconds: 5_000_000)   // 5 ms
        }
    }

    // MARK: - Compositing

    private func composite(
        source: CVPixelBuffer,
        overlay: CGImage?,
        outputSize: CGSize,
        ciContext: CIContext,
        renderColorSpace: CGColorSpace,
        into output: CVPixelBuffer
    ) {
        // Frame kommt bereits aufrecht aus der VideoComposition — nur noch auf die
        // Ausgabegröße skalieren (Aspekt bleibt erhalten, kein Flip-Risiko).
        var image = CIImage(cvPixelBuffer: source)
        if image.extent.height > 0 {
            let scale = outputSize.height / image.extent.height
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }

        if let overlay {
            let overlayImage = CIImage(cgImage: overlay)
            image = overlayImage.composited(over: image)
        }

        // Farb-Tags der Quelle auf den Ausgabe-Puffer übertragen, damit Encoder
        // und spätere Tools (DaVinci) den identischen Farbraum sehen.
        CVBufferPropagateAttachments(source, output)
        ciContext.render(
            image,
            to: output,
            bounds: CGRect(origin: .zero, size: outputSize),
            colorSpace: renderColorSpace
        )
    }

    private func makePixelBuffer(from pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        return buffer
    }

    // MARK: - Geometrie

    /// Zielgröße: orientierungsbereinigtes Seitenverhältnis der Quelle, Höhe nach
    /// Wunsch. Encoder bevorzugen gerade Kantenlängen.
    static func outputSize(
        naturalSize: CGSize,
        transform: CGAffineTransform,
        resolution: ExportSettings.Resolution
    ) -> CGSize {
        let displayed = naturalSize.applying(transform)
        let dispW = abs(displayed.width)
        let dispH = abs(displayed.height)
        guard dispW > 0, dispH > 0 else { return CGSize(width: 1920, height: 1080) }

        let targetH = resolution.targetHeight ?? dispH
        let scale = targetH / dispH
        var outW = (dispW * scale).rounded()
        var outH = targetH.rounded()
        outW -= outW.truncatingRemainder(dividingBy: 2)
        outH -= outH.truncatingRemainder(dividingBy: 2)
        return CGSize(width: max(outW, 2), height: max(outH, 2))
    }
}

/// Farbraum-Eigenschaften der Quellspur. Entscheidet, ob HDR-erhaltend
/// (10-bit, BT.2020 + HLG/PQ) oder klassisch SDR (Rec.709) exportiert wird —
/// damit das Video farb-/helligkeitstreu bleibt statt nach sRGB tonemappt zu werden.
/// Farbraum-Eigenschaften der Quellspur — **generisch** aus den Tags gelesen
/// (Primaries/Transfer/Matrix/Bittiefe), nicht auf HDR/SDR hartkodiert. So bleibt
/// auch Log-Material erhalten: der Render-Farbraum wird aus dem Quellpuffer selbst
/// abgeleitet (`renderColorSpace(for:)`), und die Quell-Tags werden 1:1
/// weitergereicht — Core Image macht damit eine farb-identische Runde
/// (Quelle → linear → **gleiche** Quelle zurück), statt in einen Display-Raum
/// zu konvertieren.
struct ColorInfo {
    /// HDR-Transferfunktion (HLG/PQ) → erzwingt einen 10-bit-fähigen Codec.
    let isHDR: Bool
    /// >8 bit ODER HDR → 10-bit-Pipeline + erweitert-linearer Arbeitsraum.
    let deep: Bool
    /// Pixelformat fürs Lesen/Schreiben (10-bit YCbCr bei `deep`, sonst BGRA).
    let pixelFormat: OSType
    /// Für `AVVideoColorPropertiesKey` — die Original-Tags der Quelle (best effort).
    let videoColorProperties: [String: Any]?
    /// Fallback-Farbraum, falls er sich nicht aus dem Puffer ableiten lässt.
    let fallbackColorSpace: CGColorSpace

    init(formatDescriptions: [CMFormatDescription]) {
        let ext = formatDescriptions.first
            .map { CMFormatDescriptionGetExtensions($0) as? [CFString: Any] ?? [:] } ?? [:]

        let primaries = ext[kCVImageBufferColorPrimariesKey] as? String
        let transfer  = ext[kCVImageBufferTransferFunctionKey] as? String
        let matrix    = ext[kCVImageBufferYCbCrMatrixKey] as? String
        let bits = (ext["BitsPerComponent" as CFString] as? Int) ?? 8

        let hlg = transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
        let pq  = transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        isHDR = hlg || pq
        deep = bits > 8 || isHDR
        pixelFormat = deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                           : kCVPixelFormatType_32BGRA

        // Original-Tags 1:1 durchreichen (CV- und AV-Konstanten sind wertgleiche
        // Strings). Nur setzen, wenn vollständig vorhanden.
        if let primaries, let transfer, let matrix {
            videoColorProperties = [
                AVVideoColorPrimariesKey: primaries,
                AVVideoTransferFunctionKey: transfer,
                AVVideoYCbCrMatrixKey: matrix
            ]
        } else {
            videoColorProperties = nil
        }

        if pq {
            fallbackColorSpace = CGColorSpace(name: CGColorSpace.itur_2100_PQ) ?? CGColorSpaceCreateDeviceRGB()
        } else if hlg {
            fallbackColorSpace = CGColorSpace(name: CGColorSpace.itur_2100_HLG) ?? CGColorSpaceCreateDeviceRGB()
        } else {
            fallbackColorSpace = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        }
    }

    /// Farbraum für `CIContext.render`, **aus dem Quellpuffer selbst** abgeleitet —
    /// so wird exakt der Quell-Farbraum re-encodiert (verlustfrei für die Kurve,
    /// inkl. Log). Fällt auf den getaggten Farbraum zurück.
    func renderColorSpace(for buffer: CVPixelBuffer) -> CGColorSpace {
        if let atts = CVBufferCopyAttachments(buffer, .shouldPropagate),
           let cs = CVImageBufferCreateColorSpaceFromAttachments(atts)?.takeRetainedValue() {
            return cs
        }
        return fallbackColorSpace
    }
}
