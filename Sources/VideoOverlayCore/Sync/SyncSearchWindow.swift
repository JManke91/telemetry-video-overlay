import Foundation

/// Leitet den **Lag-Suchbereich** der Kreuzkorrelation aus der Vertrauenswürdigkeit
/// der **Kamera-Uhr** ab (Phase 9.6f, AUTOSYNC §8.3).
///
/// Hintergrund: Der Zeitstempel-Prior (Tier 0) ist nur so gut wie die Kamera-Uhr.
/// Ein pauschal breites ±120-s-Fenster gibt der Korrelation viele Stellen zum
/// **Fehl-Einrasten** (Nebenmaxima — genau der `evening-ride`-Fehler). Steht die
/// Uhr auf einer driftfreien Quelle (GPS-UTC / NTP), genügt ein **enges** Fenster
/// um den Prior → nur die richtige Stelle bleibt zulässig. Driftet die Uhr frei
/// (Action-Cam-RTC ohne GPS), muss das Fenster **weit** sein, weil der Prior grob ist.
///
/// Rein/`Foundation`-only und deterministisch → voll unit-testbar.
public enum SyncSearchWindow {

    /// Vertrauenswürdigkeit der Kamera-Uhr — bestimmt das Suchfenster.
    public enum ClockTrust: String, Sendable, Equatable, CaseIterable {
        /// GPS-UTC (eingebettetes Kamera-GPS): satellitengenau, driftet nie.
        case satellite
        /// NTP (iPhone / modernes Android mit Auto-Zeit): genau, aber **Zeitzonen-/
        /// DST-Patzer** möglich (Uhr um exakt 1 h verstellt). Praxis-Befund (AUTOSYNC
        /// §8.6): selbst NTP kann ein paar Sekunden gegen GPS-UTC abweichen.
        case networkTime
        /// Frei laufende RTC (Action-Cam ohne GPS, ggf. Akku gezogen): Prior grob,
        /// oft Minuten daneben.
        case freeRunning
        /// Unbekannte Quelle → konservativ breites Fenster (bisheriges Verhalten).
        case unknown
    }

    /// Das resultierende Suchfenster: ein halber Lag-Bereich `maxLag` um **jede**
    /// Suchmitte. `extraCenterOffsets` sind **zusätzliche** Suchmitten relativ zum
    /// Zeitstempel-Prior (für Zeitzonen-/DST-Patzer ±1 h) — jede wird mit demselben
    /// `maxLag` durchsucht, das beste Ergebnis gewinnt.
    public struct Window: Sendable, Equatable {
        public var maxLag: TimeInterval
        public var extraCenterOffsets: [TimeInterval]

        public init(maxLag: TimeInterval, extraCenterOffsets: [TimeInterval] = []) {
            self.maxLag = maxLag
            self.extraCenterOffsets = extraCenterOffsets
        }
    }

    /// Das Fenster für eine Uhr-Klassifikation.
    ///
    /// - `satellite`: ±8 s (Prior praktisch exakt; etwas Reserve gegen Rundung).
    /// - `networkTime`: ±30 s + Suchmitten bei ±1 h. **30 s statt der ±2 s aus der
    ///   §8.3-Skizze**, weil §8.6 an der echten Fixture eine ~7,5-s-NTP-Abweichung
    ///   gegen GPS-UTC gemessen hat — ±2 s würde den wahren Offset *verfehlen*; 30 s
    ///   fängt ihn und ist immer noch 4× enger als der alte Default.
    /// - `freeRunning`: ±300 s (Minuten-Drift erwartbar).
    /// - `unknown`: ±120 s (bisheriges Verhalten, rückwärtskompatibel).
    public static func window(for trust: ClockTrust) -> Window {
        switch trust {
        case .satellite:   return Window(maxLag: 8)
        case .networkTime: return Window(maxLag: 30, extraCenterOffsets: [3600, -3600])
        case .freeRunning: return Window(maxLag: 300)
        case .unknown:     return Window(maxLag: 120)
        }
    }

    /// Klassifiziert die Kamera-Uhr aus den verfügbaren Signalen.
    ///
    /// - Parameters:
    ///   - hasEmbeddedUTC: Das Video trägt **eingebettetes GPS mit UTC** (GoPro-GPMF
    ///     u. a.) → die Aufnahmezeit hängt an der GPS-Uhr → `satellite`.
    ///   - hasEmbeddedCamera: Die Quelle ist eine **erkannte Action-Cam** (Parser
    ///     lieferte Telemetrie), aber **ohne** UTC → frei laufende RTC → `freeRunning`.
    ///   - make/model: Container-Metadaten (`com.apple.quicktime.make`/`model`).
    ///     Apple/iPhone → `networkTime`.
    public static func classify(
        hasEmbeddedUTC: Bool,
        hasEmbeddedCamera: Bool,
        make: String?,
        model: String?
    ) -> ClockTrust {
        if hasEmbeddedUTC { return .satellite }
        let id = [make, model].compactMap { $0?.lowercased() }.joined(separator: " ")
        if id.contains("apple") || id.contains("iphone") || id.contains("ipad") {
            return .networkTime
        }
        if hasEmbeddedCamera { return .freeRunning }
        return .unknown
    }
}
