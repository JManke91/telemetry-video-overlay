import AVFoundation
import Foundation

/// Phase 5: Konfiguration eines Export-Laufs (Auflösung, Codec, Bitrate, Ziel).
struct ExportSettings: Equatable {
    /// Zielauflösung. Die tatsächliche Pixelgröße ergibt sich aus dem
    /// (orientierungsbereinigten) Seitenverhältnis der Quelle; nur die Höhe
    /// wird vorgegeben, die Breite folgt aspektgetreu.
    enum Resolution: String, CaseIterable, Identifiable {
        case source   // wie Quelle
        case p1080    // 1080p
        case p1440    // 1440p
        case p2160    // 4K

        var id: String { rawValue }

        var title: String {
            switch self {
            case .source: return "Original"
            case .p1080:  return "1080p"
            case .p1440:  return "1440p"
            case .p2160:  return "4K"
            }
        }

        /// Zielhöhe in Pixeln; `nil` = Quellhöhe beibehalten.
        var targetHeight: CGFloat? {
            switch self {
            case .source: return nil
            case .p1080:  return 1080
            case .p1440:  return 1440
            case .p2160:  return 2160
            }
        }
    }

    enum Codec: String, CaseIterable, Identifiable {
        case h264
        case hevc
        case proRes422HQ
        case proRes4444

        var id: String { rawValue }

        var title: String {
            switch self {
            case .h264:        return "H.264"
            case .hevc:        return "HEVC (H.265)"
            case .proRes422HQ: return "ProRes 422 HQ"
            case .proRes4444:  return "ProRes 4444"
            }
        }

        var avCodec: AVVideoCodecType {
            switch self {
            case .h264:        return .h264
            case .hevc:        return .hevc
            case .proRes422HQ: return .proRes422HQ
            case .proRes4444:  return .proRes4444
            }
        }

        /// ProRes ist qualitätsbasiert (keine Ziel-Bitrate). Schnitt-/Grading-
        /// Intermediate, praktisch verlustfrei.
        var isProRes: Bool { self == .proRes422HQ || self == .proRes4444 }
        /// Nur Long-GOP-Codecs (H.264/HEVC) nutzen die Bitrate.
        var usesBitrate: Bool { !isProRes }
        /// H.264 kann kein 10-bit/HDR.
        var supportsDeepColor: Bool { self != .h264 }

        /// Export-Container ist immer QuickTime (.mov).
        var fileExtension: String { "mov" }
    }

    var resolution: Resolution = .source
    var codec: Codec = .hevc
    /// Durchschnittliche Ziel-Bitrate in Megabit/s (nur H.264/HEVC).
    var bitrateMbps: Double = 40
    /// Zieldatei (vom Nutzer per Speichern-Dialog gewählt).
    var outputURL: URL?

    /// Bitrate in Bits/s für die Encoder-Settings.
    var averageBitRate: Int { Int(bitrateMbps * 1_000_000) }
}
