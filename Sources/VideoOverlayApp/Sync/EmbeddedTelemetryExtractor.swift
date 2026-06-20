import Foundation
import VideoOverlayCore

/// Phase 9.4 (Tier 1, „Gold-Standard"): liest **in der Videodatei eingebettete**
/// Kamera-Telemetrie (GoPro-GPMF, Sony, Insta360, DJI-Action …) über das
/// gebündelte, signierte Rust-CLI `telemetry-extractor`
/// (`AdrianEddy/telemetry-parser`).
///
/// Die App spricht den Helfer per **IPC** an (Video-Pfad als Argument, JSON auf
/// stdout) und delegiert die kamera-agnostische Auswertung an den Core
/// (`EmbeddedTelemetryDecoder`). So bleibt die breite, schwer wartbare
/// Formatabdeckung in einem getrennten, separat signierbaren Prozess; die
/// Swift-Seite kennt nur das simple JSON-Schema. Plan: `docs/AUTOSYNC.md` §8.5.
struct EmbeddedTelemetryExtractor: EmbeddedTelemetrySource {

    /// Name des Helfer-Binaries im Bundle.
    static let helperName = "telemetry-extractor"

    /// Findet das Helfer-CLI: erst die Bundle-Pfade des ausgelieferten `.app`,
    /// dann ein Dev-Override (`VIDEOOVERLAY_TELEMETRY_HELPER`) und der lokale
    /// `cargo build`-Ausgabepfad — damit `swift run`/Tests auch ohne App-Bundle
    /// funktionieren.
    static func locateHelper() -> URL? {
        let fm = FileManager.default

        // 1) App-Bundle: bevorzugt Contents/Helpers, sonst Contents/MacOS.
        let bundle = Bundle.main
        let candidates = [
            bundle.bundleURL.appendingPathComponent("Contents/Helpers/\(helperName)"),
            bundle.url(forAuxiliaryExecutable: helperName),
            bundle.url(forResource: helperName, withExtension: nil)
        ].compactMap { $0 }
        for url in candidates where fm.isExecutableFile(atPath: url.path) {
            return url
        }

        // 2) Dev-Override per Umgebungsvariable.
        if let override = ProcessInfo.processInfo.environment["VIDEOOVERLAY_TELEMETRY_HELPER"],
           fm.isExecutableFile(atPath: override) {
            return URL(fileURLWithPath: override)
        }

        // 3) Lokaler Build (Repo-Layout: tools/telemetry-extractor/dist/…).
        //    Vom Quellpfad dieser Datei aus relativ hochgehen.
        let here = URL(fileURLWithPath: #filePath)
        let repoRoot = here // …/Sources/VideoOverlayApp/Sync/EmbeddedTelemetryExtractor.swift
            .deletingLastPathComponent() // Sync
            .deletingLastPathComponent() // VideoOverlayApp
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repo root
        let dev = repoRoot.appendingPathComponent("tools/telemetry-extractor/dist/\(helperName)")
        if fm.isExecutableFile(atPath: dev.path) { return dev }

        return nil
    }

    func extract(from videoURL: URL) async throws -> EmbeddedTelemetry {
        guard let helper = Self.locateHelper() else {
            throw EmbeddedTelemetryError.helperUnavailable
        }

        let process = Process()
        process.executableURL = helper
        process.arguments = [videoURL.path]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            throw EmbeddedTelemetryError.helperUnavailable
        }

        // stdout vollständig lesen (JSON kann mehrere MB IMU enthalten), dann auf
        // Beendigung warten — der Helfer schreibt nur auf einen großen Kanal.
        let outData = (try? stdout.fileHandleForReading.readToEnd()) ?? Data()
        let errData = (try? stderr.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let reason = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Status \(process.terminationStatus)"
            // „Unsupported file format" / „File is empty" → keine Telemetrie.
            if reason.localizedCaseInsensitiveContains("unsupported")
                || reason.localizedCaseInsensitiveContains("empty") {
                throw EmbeddedTelemetryError.noTelemetry
            }
            throw EmbeddedTelemetryError.extractionFailed(reason: reason)
        }

        let result = try EmbeddedTelemetryDecoder.decode(outData)
        guard result.hasGPS || result.hasIMU else {
            throw EmbeddedTelemetryError.noTelemetry
        }
        return result
    }
}
