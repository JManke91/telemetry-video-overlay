import Foundation

/// Phase 8.3 — Einheiten-Umrechnung & -Beschriftung.
///
/// Liegt bewusst in **Core** (Foundation-only, deterministisch testbar): Die
/// reine SI→Anzeige-Mathematik und die Einheiten-Labels gehören nicht in die
/// View-Schicht. Die App-Formatter (`TelemetryFormat`) und die HUD-Views nutzen
/// diese Helfer, damit Preview **und** Export dieselbe Umrechnung teilen.
///
/// Konvention: Telemetrie wird intern stets in SI gehalten (Speed m/s, Distanz/
/// Höhe in Metern). Erst die Anzeige rechnet ins gewählte System um.
public extension UnitSystem {

    // MARK: Geschwindigkeit (intern m/s)

    /// Anzeige-Einheit der Geschwindigkeit.
    var speedUnitLabel: String { self == .metric ? "km/h" : "mph" }

    /// m/s → Anzeigewert (km/h bzw. mph).
    func speed(fromMPS mps: Double) -> Double {
        self == .metric ? mps * 3.6 : mps * 2.2369362920544025
    }

    /// Das Tacho-Maximum wird intern in km/h gehalten (Plan: `speedMaxKMH`).
    /// Für die imperiale Skala in mph umrechnen (Bogen/Ticks bleiben anteilig).
    func speedMax(fromKMH kmh: Double) -> Double {
        self == .metric ? kmh : kmh / 1.609344
    }

    // MARK: Distanz (intern Meter)

    /// Anzeige-Einheit der Distanz.
    var distanceUnitLabel: String { self == .metric ? "km" : "mi" }

    /// Meter → Anzeigewert (km bzw. Meilen).
    func distance(fromMeters m: Double) -> Double {
        self == .metric ? m / 1000 : m / 1609.344
    }

    // MARK: Höhe (intern Meter)

    /// Anzeige-Einheit der Höhe.
    var altitudeUnitLabel: String { self == .metric ? "m" : "ft" }

    /// Meter → Anzeigewert (Meter bzw. Fuß).
    func altitude(fromMeters m: Double) -> Double {
        self == .metric ? m : m * 3.280839895013123
    }
}
