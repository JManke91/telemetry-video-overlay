import Foundation

/// Phase 8: Vom Nutzer anpassbares Overlay-Layout & -Styling.
///
/// Liegt bewusst in **Core** (Foundation-only, `Codable`, `Sendable`,
/// deterministisch testbar): Farben als RGBA-`Double`, Positionen normiert
/// (0…1, auflösungs-/orientierungsunabhängig). Preview **und** Export teilen
/// sich `HUDOverlay` und damit dieses Modell → WYSIWYG bleibt erhalten.
///
/// In Phase 8.1 wird zunächst nur der Datenpfad (Modell → ViewModel → Preview →
/// Export → `.voproj`) plus Stil (Akzent, globale Größe, Panel-Deckkraft)
/// etabliert; die `modules`-Positionen treibt erst der Layout-Refactor in 8.2.

/// Die anpassbaren Overlay-Module. `metricsGrid` ist das Verbund-Grid des
/// „Data Dense"-Presets, `time` eigenständig, `weather` das Wetter/Wind-Modul.
public enum OverlayModule: String, Codable, CaseIterable, Sendable {
    case speed, distance, map, altitudeProfile, performance, metricsGrid, time, weather
}

/// Die Einzelwerte des „Leistung"-Moduls. Sie teilen sich eine Ansicht/einen
/// Hintergrund, lassen sich aber einzeln ein-/ausblenden — die Ansicht passt
/// ihre Größe an die sichtbaren Werte an. Reihenfolge = Anzeige-Reihenfolge.
public enum PerformanceMetric: String, Codable, CaseIterable, Sendable {
    case heartRate, power, cadence
}

/// Farbe als RGBA-Komponenten (0…1) — Foundation-only, daher in Core.
/// Die `Color`-Brücke lebt in der App-Schicht.
public struct RGBAColor: Codable, Equatable, Sendable {
    public var r, g, b, a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }
}

/// Normierter Punkt (0…1) — Mittelpunkt eines Moduls relativ zur HUD-Fläche.
public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x, y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Konfiguration eines einzelnen Moduls. Reihenfolge im `modules`-Array = Z-Order.
public struct ModuleConfig: Codable, Equatable, Sendable {
    public var module: OverlayModule
    public var isVisible: Bool
    /// Normierter Mittelpunkt (0…1).
    public var position: NormalizedPoint
    /// Pro-Modul-Größenfaktor (Default 1), multiplikativ zum globalen Faktor.
    public var scale: Double

    public init(
        module: OverlayModule,
        isVisible: Bool = true,
        position: NormalizedPoint,
        scale: Double = 1
    ) {
        self.module = module
        self.isVisible = isVisible
        self.position = position
        self.scale = scale
    }
}

/// Maßeinheiten-System (Phase 8.3).
public enum UnitSystem: String, Codable, Sendable {
    case metric, imperial
}

/// Gesamter Customizing-Zustand eines Projekts.
public struct OverlayCustomization: Codable, Equatable, Sendable {
    /// Akzentfarbe; `nil` ⇒ Preset-Default.
    public var accent: RGBAColor?
    /// Globaler Größenfaktor (Default 1).
    public var globalScale: Double
    /// Panel-Deckkraft (0…1); `nil` ⇒ Preset-Default.
    public var panelOpacity: Double?
    /// Tacho-Maximum in km/h (Phase 8.3; Default 60).
    public var speedMaxKMH: Double
    /// Einheitensystem (Phase 8.3; Default metrisch).
    public var unitSystem: UnitSystem
    /// Modul-Konfiguration; Reihenfolge = Z-Order. In 8.1 noch leer (Layout
    /// Preset-fest), ab 8.2 mit normierten Positionen je Modul.
    public var modules: [ModuleConfig]
    /// Welche Einzelwerte das „Leistung"-Modul zeigt. `nil` ⇒ alle (sichtbar,
    /// soweit der Track sie führt) — rückwärtskompatibel zu Projekten vor diesem
    /// Feld, die den Schlüssel nicht enthalten.
    public var performanceMetrics: Set<PerformanceMetric>?

    /// Opt-in: Wetterdaten aus der API abrufen? `nil` ⇒ `false` (off by default).
    /// Rückwärtskompatibel — Projekte ohne diesen Schlüssel dekodieren weiter
    /// (gleiche Semantik wie das `performanceMetrics`-Muster).
    public var weatherEnabled: Bool?

    /// Optional: Wind in **15-Minuten-Auflösung** statt stündlich abrufen
    /// (nur Open-Meteo/global + jüngere Fahrten; sonst stiller Fallback auf
    /// stündlich). `nil` ⇒ `false` (stündlich). Rückwärtskompatibel wie oben.
    public var weatherHighResolution: Bool?

    public init(
        accent: RGBAColor? = nil,
        globalScale: Double = 1,
        panelOpacity: Double? = nil,
        speedMaxKMH: Double = 60,
        unitSystem: UnitSystem = .metric,
        modules: [ModuleConfig] = [],
        performanceMetrics: Set<PerformanceMetric>? = nil,
        weatherEnabled: Bool? = nil,
        weatherHighResolution: Bool? = nil
    ) {
        self.accent = accent
        self.globalScale = globalScale
        self.panelOpacity = panelOpacity
        self.speedMaxKMH = speedMaxKMH
        self.unitSystem = unitSystem
        self.modules = modules
        self.performanceMetrics = performanceMetrics
        self.weatherEnabled = weatherEnabled
        self.weatherHighResolution = weatherHighResolution
    }

    /// Ist der Wetter-API-Abruf für dieses Projekt aktiviert? Default `false`.
    public var isWeatherEnabled: Bool { weatherEnabled ?? false }

    /// Soll der Wind viertelstündlich abgerufen werden? Default `false` (stündlich).
    public var isWeatherHighResolution: Bool { weatherHighResolution ?? false }

    /// Soll dieser Leistungs-Einzelwert angezeigt werden? `nil`-Set ⇒ alle.
    /// (Wirkt nur als Nutzer-Wahl; die tatsächliche Anzeige verlangt zusätzlich,
    /// dass der Track den Wert führt.)
    public func showsPerformanceMetric(_ metric: PerformanceMetric) -> Bool {
        performanceMetrics?.contains(metric) ?? true
    }

    /// Die vom Nutzer gewünschten Leistungs-Werte als konkrete Menge
    /// (`nil` ⇒ alle). Für Renderer, die eine Menge erwarten.
    public var visiblePerformanceMetrics: Set<PerformanceMetric> {
        performanceMetrics ?? Set(PerformanceMetric.allCases)
    }

    /// Neutraler Ausgangszustand: alle Stil-Felder auf Preset-Default (`nil`),
    /// globale Größe 1, metrisch, Tacho-Max 60, kein eigenes Layout.
    public static let `default` = OverlayCustomization()
}
