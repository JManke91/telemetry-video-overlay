import Foundation
import CoreLocation

/// Telemetrie, die **in der Videodatei selbst** eingebettet ist (GoPro-GPMF,
/// Sony, Insta360, DJI …) — der „Gold-Standard"-Pfad (Phase 9.4, Tier 1).
///
/// Die eigentliche Extraktion macht ein **gebündeltes, signiertes Rust-CLI**
/// (`AdrianEddy/telemetry-parser`, breiteste Kameraabdeckung) über eine simple
/// stdout-JSON-Schnittstelle; die App spricht es per IPC an (`EmbeddedTelemetry
/// Source`). Dieser Typ ist die **kamera-agnostische** Auswertung des Ergebnisses
/// — rein/`Foundation`-only und deterministisch testbar. Voller Plan:
/// `docs/AUTOSYNC.md` §8.5.
public struct EmbeddedTelemetry: Sendable {
    /// Was die Quelle über die Kamera meldet (Parser/Typ/Modell).
    public struct Camera: Sendable, Equatable {
        public var parser: String
        public var type: String
        public var model: String?

        public init(parser: String, type: String, model: String? = nil) {
            self.parser = parser
            self.type = type
            self.model = model
        }
    }

    public var camera: Camera

    /// Aus dem eingebetteten GPS abgeleiteter Track (Position/Höhe/Geschwindigkeit).
    /// Leer, wenn die Kamera kein verwertbares GPS eingebettet hat.
    public var track: TelemetryTrack

    /// `true`, wenn die GPS-Samples eine **absolute UTC** trugen — dann ist
    /// `track.startDate` der Tier-1-Anker (gleiche Uhr wie das Video).
    public var hasUTC: Bool

    /// Bewegungssignal aus der Kamera-**IMU** (Betrag der Drehrate in °/s; fällt
    /// auf den Beschleunigungs-Betrag zurück), relative Zeitachse. Leer, wenn die
    /// Quelle keine IMU lieferte. Hochfrequenter und kamera-eigen → die bessere
    /// Tier-2-Korrelations-Probe als der Optical-Flow (siehe `AutoSyncCoordinator`).
    public var imu: MotionSignal

    public init(camera: Camera, track: TelemetryTrack, hasUTC: Bool, imu: MotionSignal) {
        self.camera = camera
        self.track = track
        self.hasUTC = hasUTC
        self.imu = imu
    }

    public var hasGPS: Bool { !track.isEmpty }
    public var hasIMU: Bool { !imu.isEmpty }
}

/// Fehler beim Extrahieren eingebetteter Telemetrie.
public enum EmbeddedTelemetryError: LocalizedError, Equatable {
    /// Das Helfer-CLI fehlt im Bundle oder ist nicht ausführbar.
    case helperUnavailable
    /// Das CLI brach ab (Datei nicht lesbar / Format nicht unterstützt / keine
    /// Telemetrie). `reason` ist die stderr-Meldung des CLI.
    case extractionFailed(reason: String)
    /// Die stdout-Ausgabe war kein gültiges JSON im erwarteten Schema.
    case malformedOutput(String)
    /// Das Video enthielt keine verwertbare eingebettete Telemetrie.
    case noTelemetry

    public var errorDescription: String? {
        switch self {
        case .helperUnavailable:
            return "Der Telemetrie-Helfer wurde im Programm nicht gefunden."
        case .extractionFailed(let reason):
            return "Eingebettete Telemetrie konnte nicht gelesen werden: \(reason)"
        case .malformedOutput(let detail):
            return "Unerwartete Ausgabe des Telemetrie-Helfers: \(detail)"
        case .noTelemetry:
            return "Das Video enthält keine eingebettete Kamera-Telemetrie."
        }
    }
}

/// Abstrakte Quelle für eingebettete Telemetrie (die **Naht**, hinter der die
/// App das IPC-CLI verbirgt). Hält den Core unabhängig von `Process`/`AVFoundation`
/// und macht die Verdrahtung testbar (ein Fake-Source im Test).
public protocol EmbeddedTelemetrySource: Sendable {
    /// Extrahiert eingebettete Telemetrie aus der Videodatei. Liefert `nil`
    /// (oder wirft `.noTelemetry`), wenn keine vorhanden ist.
    func extract(from videoURL: URL) async throws -> EmbeddedTelemetry
}

// MARK: - JSON-Dekodierung (deterministisch testbar)

/// Wertet die JSON-Ausgabe des `telemetry-extractor`-CLI in ein
/// `EmbeddedTelemetry` aus. Reine Funktion (kein IO) → voll unit-testbar.
public enum EmbeddedTelemetryDecoder {
    /// Schwelle, ab der ein GPS-Zeitstempel als **absolute UTC** (Unix-Sekunden)
    /// gilt statt als „nicht gesetzt" (0). 1e9 ≈ 2001 — jede echte Aufnahme liegt
    /// klar darüber, der `0`-Default klar darunter.
    private static let utcThreshold: Double = 1_000_000_000

    // DTOs spiegeln exakt das CLI-Schema (siehe tools/telemetry-extractor).
    private struct Payload: Decodable {
        var parser: String
        var camera_type: String
        var camera_model: String?
        var has_accurate_timestamps: Bool
        var gps: [GPS]
        var imu: [IMU]

        struct GPS: Decodable {
            var t: Double
            var lat: Double
            var lon: Double
            var alt: Double
            var speed_kmh: Double
            var track: Double
        }
        struct IMU: Decodable {
            var t_ms: Double
            var gyro: [Double]?
            var accl: [Double]?
        }
    }

    public static func decode(_ data: Data) throws -> EmbeddedTelemetry {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw EmbeddedTelemetryError.malformedOutput(error.localizedDescription)
        }

        let camera = EmbeddedTelemetry.Camera(
            parser: payload.parser,
            type: payload.camera_type,
            model: payload.camera_model
        )

        let (track, hasUTC) = buildTrack(from: payload.gps)
        let imu = buildIMU(from: payload.imu)

        return EmbeddedTelemetry(camera: camera, track: track, hasUTC: hasUTC, imu: imu)
    }

    // GPS → TelemetryTrack. Nur mit absoluter UTC zeitlich verortbar; ohne UTC
    // (alle `t == 0`) ist der GPS-Strom nicht synchronisierbar → leerer Track.
    private static func buildTrack(from gps: [Payload.GPS]) -> (TelemetryTrack, Bool) {
        guard let first = gps.first, first.t > utcThreshold else {
            return (TelemetryTrack(samples: [], startDate: Date(timeIntervalSince1970: 0)), false)
        }
        let startDate = Date(timeIntervalSince1970: first.t)
        let samples = gps.map { g in
            TelemetrySample(
                time: g.t - first.t,
                coordinate: CLLocationCoordinate2D(latitude: g.lat, longitude: g.lon),
                altitude: g.alt,
                speed: g.speed_kmh / 3.6 // km/h → m/s (interne SI-Konvention)
            )
        }
        return (TelemetryTrack(samples: samples, startDate: startDate), true)
    }

    // IMU → MotionSignal: Betrag der Drehrate (markante Kurven-/Wackel-Events);
    // fehlt das Gyro, der Beschleunigungs-Betrag. `MotionSignal.from` normiert die
    // Zeitachse und überspringt fehlende Werte.
    private static func buildIMU(from imu: [Payload.IMU]) -> MotionSignal {
        let raw: [(TimeInterval, Double?)] = imu.map { s in
            let vec = s.gyro ?? s.accl
            guard let v = vec, v.count == 3 else { return (s.t_ms / 1000, nil) }
            let mag = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).squareRoot()
            return (s.t_ms / 1000, mag)
        }
        return MotionSignal.from(raw)
    }
}
