import AVFoundation
import CoreGraphics
import CoreLocation
import Foundation
import VideoOverlayCore

/// Metadaten eines importierten Videos, soweit für Sync & Preview nötig.
struct LoadedVideo: Equatable {
    var url: URL
    /// Spieldauer in Sekunden.
    var duration: TimeInterval
    /// Aufnahmezeitpunkt aus den Container-Metadaten (für Auto-Sync). Kann
    /// fehlen — dann ist nur manuelle Synchronisation möglich.
    var creationDate: Date?
    /// Pixelmaße der ersten Videospur **vor** Orientierung (Encoder-Maße).
    var naturalSize: CGSize?
    /// Nominelle Bildrate (fps) der Videospur — treibt den Frame-genauen
    /// Feinabgleich (±1 Frame) und die Frame-Anzeige im Sync-Readout. `0`, falls
    /// nicht lesbar; Nutzer der Eigenschaft fallen dann auf einen Default zurück.
    var nominalFrameRate: Double = 0
    /// `preferredTransform` der Videospur (Rotation/Spiegelung fürs Display).
    var preferredTransform: CGAffineTransform = .identity
    /// Geschätzte Datenrate der Videospur in Bits/s (`estimatedDataRate`); `0`,
    /// falls nicht lesbar. Quelle für Default-/Maximal-Export-Bitrate.
    var estimatedDataRate: Double = 0
    /// Codec der Quell-Videospur (FourCC der ersten `CMFormatDescription`); `nil`,
    /// falls nicht lesbar. Default-Codec für den Export.
    var codecType: CMVideoCodecType?
    /// Kamera-Hersteller aus den Container-Metadaten (`com.apple.quicktime.make`),
    /// falls vorhanden — für die Uhr-Klassifikation des Auto-Sync (Phase 9.6f).
    var cameraMake: String?
    /// Kamera-Modell aus den Container-Metadaten (`com.apple.quicktime.model`).
    var cameraModel: String?
    /// **Einzelne** Startkoordinate aus den Container-Metadaten
    /// (`com.apple.quicktime.location.ISO6709`), falls vorhanden — der iPhone-
    /// Anker für den Einzelpunkt-Sync (Phase 9.5b). Stock-iPhones schreiben **nur**
    /// diesen einen Aufnahme-Startpunkt (keinen GPS-Track).
    var startCoordinate: CLLocationCoordinate2D?

    var fileName: String { url.lastPathComponent }

    /// Angezeigte (orientierungsbereinigte) Pixelmaße — maßgeblich für das
    /// Seitenverhältnis in Vorschau **und** Export (z. B. Hochformat-iPhone:
    /// `naturalSize` ist quer, `displaySize` hoch).
    var displaySize: CGSize? {
        guard let naturalSize else { return nil }
        let t = naturalSize.applying(preferredTransform)
        return CGSize(width: abs(t.width), height: abs(t.height))
    }
}

/// Fehler beim Laden eines Videos.
enum VideoImportError: LocalizedError {
    case noVideoTrack(URL)
    case loadFailed(URL, underlying: String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack(let url):
            return "„\(url.lastPathComponent)“ enthält keine Videospur."
        case .loadFailed(let url, let underlying):
            return "„\(url.lastPathComponent)“ konnte nicht geladen werden: \(underlying)"
        }
    }
}

/// Lädt ein Video via AVFoundation und liest die für Sync relevanten Metadaten.
///
/// Bewusst `async` (AVFoundation-`load(_:)`), damit die UI beim Öffnen großer
/// Dateien nicht blockiert.
enum VideoImporter {
    /// Erzeugt ein kleines Vorschaubild (~1 s in den Clip, orientierungsbereinigt)
    /// für die Import-Karte. Best-effort: liefert `nil` statt zu werfen — die Karte
    /// fällt dann auf das Icon zurück. Die Default-Toleranz des Generators klemmt
    /// die Zeit bei kürzeren Clips automatisch in die Spieldauer.
    static func thumbnail(url: URL, maxDimension: CGFloat = 480) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        let time = CMTime(seconds: 1, preferredTimescale: 600)
        return try? await generator.image(at: time).image
    }

    static func load(url: URL) async throws -> LoadedVideo {
        let asset = AVURLAsset(url: url)

        do {
            let duration = try await asset.load(.duration)
            let seconds = CMTimeGetSeconds(duration)

            // creationDate ist optional; fehlt es, bleibt nur manueller Sync.
            let creationDate = await Self.creationDate(of: asset)

            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = videoTracks.first else {
                throw VideoImportError.noVideoTrack(url)
            }
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let fps = (try? await track.load(.nominalFrameRate)).map(Double.init) ?? 0
            let dataRate = (try? await track.load(.estimatedDataRate)).map(Double.init) ?? 0
            let codecType = (try? await track.load(.formatDescriptions))?.first
                .map(CMFormatDescriptionGetMediaSubType)
            let (make, model) = await Self.cameraIdentity(of: asset)
            let startCoordinate = await Self.startCoordinate(of: asset)

            return LoadedVideo(
                url: url,
                duration: seconds.isFinite ? seconds : 0,
                creationDate: creationDate,
                naturalSize: size,
                nominalFrameRate: fps.isFinite && fps > 0 ? fps : 0,
                preferredTransform: transform,
                estimatedDataRate: dataRate.isFinite && dataRate > 0 ? dataRate : 0,
                codecType: codecType,
                cameraMake: make,
                cameraModel: model,
                startCoordinate: startCoordinate
            )
        } catch let error as VideoImportError {
            throw error
        } catch {
            throw VideoImportError.loadFailed(url, underlying: error.localizedDescription)
        }
    }

    /// Liest den Aufnahmezeitpunkt aus den Common-Metadaten des Assets.
    private static func creationDate(of asset: AVURLAsset) async -> Date? {
        if let item = try? await asset.load(.creationDate),
           let date = try? await item.load(.dateValue) {
            return date
        }
        return nil
    }

    /// Liest Hersteller/Modell aus den Container-Metadaten (für die Uhr-
    /// Klassifikation des Auto-Sync, Phase 9.6f). Sucht über alle Metadaten-Items
    /// nach Identifiern, deren Schlüssel „make"/„model" enthält (deckt
    /// `com.apple.quicktime.make`/`model` der iPhone-Clips ab). Best-effort — fehlt
    /// es, bleibt `nil` und die Klassifikation fällt auf andere Signale zurück.
    private static func cameraIdentity(of asset: AVURLAsset) async -> (make: String?, model: String?) {
        guard let metadata = try? await asset.load(.metadata) else { return (nil, nil) }

        func value(matching keyword: String) async -> String? {
            for item in metadata {
                let key = (item.identifier?.rawValue ?? item.key?.description ?? "").lowercased()
                guard key.contains(keyword) else { continue }
                if let s = try? await item.load(.stringValue), !s.isEmpty { return s }
            }
            return nil
        }

        let make = await value(matching: "make")
        let model = await value(matching: "model")
        return (make, model)
    }

    /// Liest die **einzelne** Aufnahme-Startkoordinate aus den Container-Metadaten
    /// (`com.apple.quicktime.location.ISO6709` bzw. der gemeinsame Location-Key) und
    /// parst sie über `ISO6709` (Phase 9.5b). Best-effort — fehlt sie (viele
    /// Action-Cams, ältere Container), bleibt `nil` und der Einzelpunkt-Anker
    /// entfällt schlicht.
    private static func startCoordinate(of asset: AVURLAsset) async -> CLLocationCoordinate2D? {
        guard let metadata = try? await asset.load(.metadata) else { return nil }
        for item in metadata {
            let key = (item.identifier?.rawValue ?? item.key?.description ?? "").lowercased()
            guard key.contains("location") || key.contains("iso6709") else { continue }
            guard let raw = try? await item.load(.stringValue),
                  let loc = ISO6709.parse(raw) else { continue }
            return loc.coordinate
        }
        return nil
    }
}
