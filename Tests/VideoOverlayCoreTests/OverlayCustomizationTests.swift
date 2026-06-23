import XCTest
@testable import VideoOverlayCore

final class OverlayCustomizationTests: XCTestCase {

    func testDefaultValues() {
        let c = OverlayCustomization.default
        XCTAssertNil(c.accent)
        XCTAssertEqual(c.globalScale, 1)
        XCTAssertNil(c.panelOpacity)
        XCTAssertEqual(c.speedMaxKMH, 60)
        XCTAssertEqual(c.unitSystem, .metric)
        XCTAssertTrue(c.modules.isEmpty)
    }

    func testCodableRoundTrip() throws {
        let original = OverlayCustomization(
            accent: RGBAColor(r: 1, g: 0.5, b: 0.25, a: 0.8),
            globalScale: 1.4,
            panelOpacity: 0.33,
            speedMaxKMH: 120,
            unitSystem: .imperial,
            modules: [
                ModuleConfig(module: .time, isVisible: true,
                             position: NormalizedPoint(x: 0.5, y: 0.95), scale: 0.9),
                ModuleConfig(module: .altitudeProfile, isVisible: false,
                             position: NormalizedPoint(x: 0.5, y: 0.05), scale: 1.2)
            ]
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(OverlayCustomization.self, from: data)

        XCTAssertEqual(decoded, original)
    }

    func testDefaultRoundTrip() throws {
        let data = try JSONEncoder().encode(OverlayCustomization.default)
        let decoded = try JSONDecoder().decode(OverlayCustomization.self, from: data)
        XCTAssertEqual(decoded, .default)
    }

    func testModuleConfigDefaults() {
        let config = ModuleConfig(module: .speed, position: NormalizedPoint(x: 0.1, y: 0.9))
        XCTAssertTrue(config.isVisible)
        XCTAssertEqual(config.scale, 1)
    }

    func testRGBAColorDefaultAlpha() {
        let color = RGBAColor(r: 0.2, g: 0.4, b: 0.6)
        XCTAssertEqual(color.a, 1)
    }

    func testAllModulesCoverExpectedCases() {
        XCTAssertEqual(
            Set(OverlayModule.allCases),
            [.speed, .distance, .map, .altitudeProfile, .performance, .metricsGrid, .time, .weather]
        )
    }

    // MARK: - Layout (Phase 8.2b)

    /// Die Modul-Reihenfolge (= Z-Order) und die normierten Positionen müssen
    /// einen Codable-Round-Trip exakt überstehen — sonst verschöbe sich das
    /// gespeicherte Layout beim erneuten Öffnen eines `.voproj`.
    func testModulesPreserveZOrderAndPositions() throws {
        let modules: [ModuleConfig] = [
            ModuleConfig(module: .map, position: NormalizedPoint(x: 0.9, y: 0.1)),
            ModuleConfig(module: .speed, position: NormalizedPoint(x: 0.12, y: 0.86)),
            ModuleConfig(module: .altitudeProfile, isVisible: false,
                         position: NormalizedPoint(x: 0.5, y: 0.92), scale: 1.3)
        ]
        let original = OverlayCustomization(modules: modules)

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(OverlayCustomization.self, from: data)

        // Z-Order bleibt erhalten …
        XCTAssertEqual(decoded.modules.map(\.module), [.map, .speed, .altitudeProfile])
        // … und jede Position/Größe/Sichtbarkeit exakt.
        XCTAssertEqual(decoded.modules, modules)
        XCTAssertEqual(decoded.modules[0].position, NormalizedPoint(x: 0.9, y: 0.1))
        XCTAssertEqual(decoded.modules[2].scale, 1.3)
        XCTAssertFalse(decoded.modules[2].isVisible)
    }

    /// Eine geänderte Position eines Moduls darf die anderen nicht berühren.
    func testUpdatingOnePositionLeavesOthersUnchanged() {
        var c = OverlayCustomization(modules: [
            ModuleConfig(module: .speed, position: NormalizedPoint(x: 0.1, y: 0.9)),
            ModuleConfig(module: .map, position: NormalizedPoint(x: 0.9, y: 0.1))
        ])
        c.modules[0].position = NormalizedPoint(x: 0.5, y: 0.5)

        XCTAssertEqual(c.modules[0].position, NormalizedPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(c.modules[1].position, NormalizedPoint(x: 0.9, y: 0.1))
    }

    // MARK: - Leistungs-Einzelwerte (granulare Leistung)

    /// `nil`-Auswahl bedeutet „alle sichtbar" — die rückwärtskompatible Default.
    func testPerformanceMetricsNilMeansAllVisible() {
        let c = OverlayCustomization.default
        XCTAssertNil(c.performanceMetrics)
        for metric in PerformanceMetric.allCases {
            XCTAssertTrue(c.showsPerformanceMetric(metric))
        }
        XCTAssertEqual(c.visiblePerformanceMetrics, Set(PerformanceMetric.allCases))
    }

    /// Eine konkrete Auswahl blendet genau die abgewählten Werte aus.
    func testPerformanceMetricsExplicitSelection() {
        var c = OverlayCustomization.default
        c.performanceMetrics = [.heartRate, .cadence]   // Power abgewählt
        XCTAssertTrue(c.showsPerformanceMetric(.heartRate))
        XCTAssertTrue(c.showsPerformanceMetric(.cadence))
        XCTAssertFalse(c.showsPerformanceMetric(.power))
        XCTAssertEqual(c.visiblePerformanceMetrics, [.heartRate, .cadence])
    }

    /// Alle abgewählt: leere Menge, nichts sichtbar (der Renderer blendet dann
    /// das ganze Panel aus).
    func testPerformanceMetricsAllDeselected() {
        var c = OverlayCustomization.default
        c.performanceMetrics = []
        for metric in PerformanceMetric.allCases {
            XCTAssertFalse(c.showsPerformanceMetric(metric))
        }
        XCTAssertTrue(c.visiblePerformanceMetrics.isEmpty)
    }

    /// **Kern-Garantie:** ein altes `.voproj` ohne den Schlüssel dekodiert zu
    /// `nil` (= alle sichtbar) — kein Bruch bestehender Projekte.
    func testDecodingLegacyJSONWithoutKeyKeepsAllVisible() throws {
        // JSON ganz ohne `performanceMetrics`-Feld.
        let json = """
        {"globalScale":1,"speedMaxKMH":60,"unitSystem":"metric","modules":[]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(OverlayCustomization.self, from: json)
        XCTAssertNil(decoded.performanceMetrics)
        XCTAssertTrue(decoded.showsPerformanceMetric(.power))
        XCTAssertEqual(decoded.visiblePerformanceMetrics, Set(PerformanceMetric.allCases))
    }

    /// Die Auswahl übersteht einen Codable-Round-Trip exakt.
    func testPerformanceMetricsRoundTrip() throws {
        var original = OverlayCustomization.default
        original.performanceMetrics = [.power]
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(OverlayCustomization.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.performanceMetrics, [.power])
    }

    // MARK: - Wetter-Opt-in (Rückwärtskompatibilität)

    /// Ein altes `.voproj` ohne den `weatherEnabled`-Schlüssel dekodiert zu `nil`
    /// (= deaktiviert) — kein Bruch bestehender Projekte.
    func testDecodingLegacyJSONWithoutWeatherEnabledIsOff() throws {
        let json = """
        {"globalScale":1,"speedMaxKMH":60,"unitSystem":"metric","modules":[]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(OverlayCustomization.self, from: json)
        XCTAssertNil(decoded.weatherEnabled,
                     "Fehlendes Feld muss nil dekodieren (opt-out by default).")
        XCTAssertFalse(decoded.isWeatherEnabled,
                       "isWeatherEnabled muss bei nil false liefern.")
    }

    /// `weatherEnabled = true` übersteht einen Codable-Round-Trip.
    func testWeatherEnabledRoundTrip() throws {
        var original = OverlayCustomization.default
        original.weatherEnabled = true
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(OverlayCustomization.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.isWeatherEnabled)
    }

    // MARK: - Einheiten-Umrechnung (Phase 8.3)

    private let acc = 1e-9

    func testMetricSpeedConversion() {
        // 10 m/s = 36 km/h.
        XCTAssertEqual(UnitSystem.metric.speed(fromMPS: 10), 36, accuracy: acc)
        XCTAssertEqual(UnitSystem.metric.speedUnitLabel, "km/h")
    }

    func testImperialSpeedConversion() {
        // 10 m/s = 22.3693… mph.
        XCTAssertEqual(UnitSystem.imperial.speed(fromMPS: 10), 22.369362920544025, accuracy: acc)
        XCTAssertEqual(UnitSystem.imperial.speedUnitLabel, "mph")
    }

    func testDistanceConversion() {
        // 1609.344 m = 1.609344 km = exakt 1 Meile.
        XCTAssertEqual(UnitSystem.metric.distance(fromMeters: 1609.344), 1.609344, accuracy: acc)
        XCTAssertEqual(UnitSystem.imperial.distance(fromMeters: 1609.344), 1, accuracy: acc)
        XCTAssertEqual(UnitSystem.metric.distanceUnitLabel, "km")
        XCTAssertEqual(UnitSystem.imperial.distanceUnitLabel, "mi")
    }

    func testAltitudeConversion() {
        // 100 m = 328.0839… ft.
        XCTAssertEqual(UnitSystem.metric.altitude(fromMeters: 100), 100, accuracy: acc)
        XCTAssertEqual(UnitSystem.imperial.altitude(fromMeters: 100), 328.0839895013123, accuracy: acc)
        XCTAssertEqual(UnitSystem.metric.altitudeUnitLabel, "m")
        XCTAssertEqual(UnitSystem.imperial.altitudeUnitLabel, "ft")
    }

    func testSpeedMaxConversionKeepsGaugeProportional() {
        // Das gespeicherte Maximum ist km/h; der Füllanteil muss in beiden
        // Systemen identisch sein (Speed/Max skalieren beide linear).
        let maxKMH = 60.0
        XCTAssertEqual(UnitSystem.metric.speedMax(fromKMH: maxKMH), 60, accuracy: acc)
        XCTAssertEqual(UnitSystem.imperial.speedMax(fromKMH: maxKMH), 37.28227153424004, accuracy: acc)

        let mps = 12.5   // beliebige Geschwindigkeit
        let metricFraction = UnitSystem.metric.speed(fromMPS: mps) / UnitSystem.metric.speedMax(fromKMH: maxKMH)
        let imperialFraction = UnitSystem.imperial.speed(fromMPS: mps) / UnitSystem.imperial.speedMax(fromKMH: maxKMH)
        XCTAssertEqual(metricFraction, imperialFraction, accuracy: acc)
    }
}
