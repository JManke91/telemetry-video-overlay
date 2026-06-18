import AVFoundation
import CoreGraphics
import Foundation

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
    /// `preferredTransform` der Videospur (Rotation/Spiegelung fürs Display).
    var preferredTransform: CGAffineTransform = .identity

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

            return LoadedVideo(
                url: url,
                duration: seconds.isFinite ? seconds : 0,
                creationDate: creationDate,
                naturalSize: size,
                preferredTransform: transform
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
}
