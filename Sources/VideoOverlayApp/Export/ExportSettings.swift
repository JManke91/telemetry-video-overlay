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

        /// Bildet den Codec der **Quellspur** (FourCC aus der `CMFormatDescription`)
        /// auf einen Export-Codec ab — Grundlage für den „wie Original"-Default.
        /// Nicht unterstützte Codecs → `nil` (der bisherige Default bleibt).
        init?(codecType: CMVideoCodecType) {
            switch codecType {
            case kCMVideoCodecType_H264:
                self = .h264
            case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha:
                self = .hevc
            case kCMVideoCodecType_AppleProRes422HQ:
                self = .proRes422HQ
            case kCMVideoCodecType_AppleProRes4444:
                self = .proRes4444
            default:
                return nil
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
    /// Geschätzte Datenrate der **Quellspur** in Mbit/s (`estimatedDataRate`),
    /// `0` falls unbekannt (z. B. ProRes-Quelle ohne Ziel-Bitrate oder nicht
    /// lesbar). Deckelt die Export-Bitrate: mehr Bits als im Original lassen sich
    /// nicht dazu-encodieren — sie blähen nur die Datei mit Kompressionsartefakten.
    var sourceBitrateMbps: Double = 0
    /// Zieldatei (vom Nutzer per Speichern-Dialog gewählt).
    var outputURL: URL?

    /// Aufschlag auf die Quell-Datenrate, der den Qualitätsverlust eines erneuten
    /// Encodes ausgleicht. Ein Re-Encode bei *gleicher* Bitrate kostet ~0,5 dB PSNR
    /// (Generationsverlust); die übliche „praktisch unsichtbar"-Faustregel liegt bei
    /// +10–20 %, ITU-R BT.1872 rechnet ~+18 % je Encode-Zyklus. +15 % ist ein
    /// belegter Mittelwert (knapp dateigrößen-schonend), damit der Export die
    /// Qualität des Originals **hält** statt minimal darunter zu landen.
    static let generationalHeadroom = 1.15

    /// Untergrenze des Bitrate-Sliders in Mbit/s.
    var minBitrateMbps: Double { 1 }
    /// Obergrenze des Bitrate-Sliders in Mbit/s = Quell-Datenrate + Generations-
    /// Headroom (gerundet), sonst der bisherige Default-Spielraum, wenn die
    /// Quellrate unbekannt ist.
    var maxBitrateMbps: Double {
        sourceBitrateMbps > 0
            ? max((sourceBitrateMbps * Self.generationalHeadroom).rounded(), minBitrateMbps)
            : 120
    }

    /// Bitrate in Bits/s für die Encoder-Settings, hart auf die Quell-Datenrate
    /// gedeckelt (der Slider erzwingt das bereits, dies schützt vor Altwerten).
    var averageBitRate: Int {
        Int(min(bitrateMbps, maxBitrateMbps) * 1_000_000)
    }

    /// Übernimmt Codec und Default-/Maximal-Bitrate aus den Quell-Eigenschaften.
    /// Default-Codec = Quell-Codec (falls unterstützt), Default-**und** Maximal-
    /// Bitrate = Quell-Datenrate **plus Generations-Headroom** (siehe
    /// `generationalHeadroom`). Ist die Quellrate unbekannt, bleibt der bisherige
    /// Default (40 Mbit/s, Maximum 120) erhalten.
    mutating func applySourceDefaults(dataRate: Double, codecType: CMVideoCodecType?) {
        sourceBitrateMbps = dataRate > 0 ? dataRate / 1_000_000 : 0
        if let codecType, let mapped = Codec(codecType: codecType) {
            codec = mapped
        }
        if sourceBitrateMbps > 0 {
            bitrateMbps = maxBitrateMbps   // = Quellrate + Headroom, gerundet
        }
    }
}
