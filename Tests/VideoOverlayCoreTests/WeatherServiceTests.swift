import XCTest
import CoreLocation
@testable import VideoOverlayCore

final class WeatherServiceTests: XCTestCase {

    // MARK: - Open-Meteo Parsing

    func testOpenMeteoParsesHourlyWindAndTemperature() throws {
        let json = """
        {
          "hourly": {
            "time": ["2026-06-18T16:00", "2026-06-18T17:00"],
            "temperature_2m": [26.0, 27.5],
            "wind_speed_10m": [3.2, 4.0],
            "wind_direction_10m": [180, 200],
            "wind_gusts_10m": [6.0, null]
          }
        }
        """.data(using: .utf8)!

        let timeline = try OpenMeteoWeatherProvider.parse(json)
        XCTAssertEqual(timeline.samples.count, 2)

        let first = timeline.samples[0]
        XCTAssertEqual(first.temperature ?? .nan, 26.0, accuracy: 1e-9)
        XCTAssertEqual(first.windSpeed ?? .nan, 3.2, accuracy: 1e-9)   // schon m/s
        XCTAssertEqual(first.windBearing ?? .nan, 180, accuracy: 1e-9)
        XCTAssertEqual(first.windGust ?? .nan, 6.0, accuracy: 1e-9)

        // null im Array bleibt nil (kein Crash, kein 0).
        XCTAssertNil(timeline.samples[1].windGust)

        // Zeit als UTC interpretiert.
        let expected = ISO8601DateFormatter().date(from: "2026-06-18T16:00:00Z")!
        XCTAssertEqual(first.date.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.5)
    }

    func testOpenMeteoEmptyHourlyThrowsNoData() {
        let json = #"{"hourly":{"time":[]}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try OpenMeteoWeatherProvider.parse(json)) {
            XCTAssertEqual($0 as? WeatherError, .noData)
        }
    }

    func testOpenMeteoURLContainsExpectedQuery() throws {
        let provider = OpenMeteoWeatherProvider()
        let url = try provider.buildURL(
            latitude: 48.16, longitude: 11.57,
            start: ISO8601DateFormatter().date(from: "2026-06-18T16:10:25Z")!,
            end: ISO8601DateFormatter().date(from: "2026-06-18T18:49:17Z")!
        )
        let s = url.absoluteString
        XCTAssertTrue(s.contains("latitude=48.16000"), s)
        XCTAssertTrue(s.contains("start_date=2026-06-18"), s)
        XCTAssertTrue(s.contains("end_date=2026-06-18"), s)
        XCTAssertTrue(s.contains("wind_speed_unit=ms"), s)
        XCTAssertTrue(s.contains("wind_direction_10m"), s)
    }

    func testOpenMeteoQuarterHourlyURLUsesForecastHostAndMinutely15() throws {
        let provider = OpenMeteoWeatherProvider(resolution: .quarterHourly)
        let url = try provider.buildURL(
            latitude: 48.16, longitude: 11.57,
            start: ISO8601DateFormatter().date(from: "2026-06-18T16:10:25Z")!,
            end: ISO8601DateFormatter().date(from: "2026-06-18T18:49:17Z")!
        )
        let s = url.absoluteString
        XCTAssertTrue(s.contains("historical-forecast-api.open-meteo.com"), s)
        XCTAssertTrue(s.contains("minutely_15=temperature_2m"), s)
        XCTAssertFalse(s.contains("&hourly="), s)
    }

    func testOpenMeteoParsesMinutely15Block() throws {
        // 15-Minuten-Antwort steckt unter `minutely_15`, sonst gleiche Struktur.
        let json = """
        {
          "minutely_15": {
            "time": ["2026-06-18T16:00", "2026-06-18T16:15", "2026-06-18T16:30"],
            "temperature_2m": [26.0, 26.2, 26.5],
            "wind_speed_10m": [3.0, 3.4, 3.8],
            "wind_direction_10m": [180, 185, 190],
            "wind_gusts_10m": [6.0, 6.4, 6.8]
          }
        }
        """.data(using: .utf8)!

        let timeline = try OpenMeteoWeatherProvider.parse(json)
        XCTAssertEqual(timeline.samples.count, 3)
        // Echte 15-Minuten-Abstände zwischen den Stützstellen.
        XCTAssertEqual(timeline.samples[1].date.timeIntervalSince(timeline.samples[0].date), 900, accuracy: 1)
        XCTAssertEqual(timeline.samples[2].windSpeed ?? .nan, 3.8, accuracy: 1e-9)
    }

    // MARK: - Bright Sky Parsing

    func testBrightSkyParsesAndConvertsKmhToMps() throws {
        let json = """
        {
          "weather": [
            {
              "timestamp": "2026-06-18T16:00:00+00:00",
              "temperature": 26.1,
              "wind_speed": 18.0,
              "wind_direction": 270,
              "wind_gust_speed": 36.0
            }
          ]
        }
        """.data(using: .utf8)!

        let timeline = try BrightSkyWeatherProvider.parse(json)
        XCTAssertEqual(timeline.samples.count, 1)
        let s = timeline.samples[0]
        XCTAssertEqual(s.temperature ?? .nan, 26.1, accuracy: 1e-9)
        // 18 km/h → 5 m/s, 36 km/h → 10 m/s.
        XCTAssertEqual(s.windSpeed ?? .nan, 5.0, accuracy: 1e-9)
        XCTAssertEqual(s.windGust ?? .nan, 10.0, accuracy: 1e-9)
        XCTAssertEqual(s.windBearing ?? .nan, 270, accuracy: 1e-9)
    }

    func testBrightSkyEmptyThrowsNoData() {
        let json = #"{"weather":[]}"#.data(using: .utf8)!
        XCTAssertThrowsError(try BrightSkyWeatherProvider.parse(json)) {
            XCTAssertEqual($0 as? WeatherError, .noData)
        }
    }

    // MARK: - Router

    func testRouterPicksDWDInGermanyAndOpenMeteoElsewhere() {
        let router = WeatherProviderRouter()
        // München.
        XCTAssertTrue(WeatherProviderRouter.isInGermany(latitude: 48.16, longitude: 11.57))
        XCTAssertTrue(router.provider(latitude: 48.16, longitude: 11.57) is BrightSkyWeatherProvider)
        // Paris.
        XCTAssertFalse(WeatherProviderRouter.isInGermany(latitude: 48.85, longitude: 2.35))
        XCTAssertTrue(router.provider(latitude: 48.85, longitude: 2.35) is OpenMeteoWeatherProvider)
        // New York.
        XCTAssertTrue(router.provider(latitude: 40.7, longitude: -74.0) is OpenMeteoWeatherProvider)
    }

    /// Release-Konfiguration (nur frei-kommerzielle Provider): global = nil ⇒
    /// DE läuft über Bright Sky, außerhalb DE wirft der Abruf `.providerUnavailable`.
    func testRouterWithoutGlobalProviderCoversOnlyGermany() async {
        let router = WeatherProviderRouter(germany: BrightSkyWeatherProvider(), global: nil)
        XCTAssertTrue(router.provider(latitude: 48.16, longitude: 11.57) is BrightSkyWeatherProvider)
        XCTAssertNil(router.provider(latitude: 40.7, longitude: -74.0))   // New York → kein Provider

        // Nur freie Kommerz-Lizenz im Spiel.
        XCTAssertTrue(BrightSkyWeatherProvider().commercialUseAllowed)
        XCTAssertFalse(OpenMeteoWeatherProvider().commercialUseAllowed)

        do {
            _ = try await router.fetch(latitude: 40.7, longitude: -74.0,
                                       start: Date(), end: Date()) { _ in Data() }
            XCTFail("Außerhalb DE ohne global-Provider muss .providerUnavailable werfen")
        } catch let error as WeatherError {
            guard case .providerUnavailable = error else {
                return XCTFail("Falscher Fehler: \(error)")
            }
        } catch {
            XCTFail("Unerwarteter Fehler: \(error)")
        }
    }

    // MARK: - Timeline-Interpolation

    func testTimelineInterpolatesLinearlyAndHoldsEndpoints() {
        let t0 = ISO8601DateFormatter().date(from: "2026-06-18T16:00:00Z")!
        let t1 = t0.addingTimeInterval(3600)
        let timeline = WeatherTimeline(samples: [
            WeatherSample(date: t0, temperature: 20, windSpeed: 4, windBearing: 10),
            WeatherSample(date: t1, temperature: 24, windSpeed: 8, windBearing: 350),
        ])

        // Mitte: Temp/Speed linear, Bearing über 0° (10°→350° kürzester Bogen = -20° → 0°).
        let mid = timeline.sample(at: t0.addingTimeInterval(1800))!
        XCTAssertEqual(mid.temperature ?? .nan, 22, accuracy: 1e-9)
        XCTAssertEqual(mid.windSpeed ?? .nan, 6, accuracy: 1e-9)
        XCTAssertEqual(mid.windBearing ?? .nan, 0, accuracy: 1e-6)

        // Vor dem Anfang / nach dem Ende → Endpunkte gehalten.
        XCTAssertEqual(timeline.sample(at: t0.addingTimeInterval(-99))?.temperature ?? .nan, 20, accuracy: 1e-9)
        XCTAssertEqual(timeline.sample(at: t1.addingTimeInterval(99))?.windSpeed ?? .nan, 8, accuracy: 1e-9)
    }

    // MARK: - Relativer Wind

    func testRelativeWindClassification() {
        // Fahrt nach Norden (0°), Wind aus Süden (windBearing 180 → bläst nach N):
        // Wind schiebt → Rückenwind, headComponent negativ.
        let tail = RelativeWind(heading: 0, windBearing: 180, windSpeed: 5)
        XCTAssertEqual(tail.kind, .tailwind)
        XCTAssertEqual(tail.headComponent, -5, accuracy: 1e-6)
        XCTAssertEqual(tail.crossComponent, 0, accuracy: 1e-6)

        // Wind aus Norden (0) bei Nordfahrt → Gegenwind, headComponent +.
        let head = RelativeWind(heading: 0, windBearing: 0, windSpeed: 5)
        XCTAssertEqual(head.kind, .headwind)
        XCTAssertEqual(head.headComponent, 5, accuracy: 1e-6)

        // Wind aus Osten (90) bei Nordfahrt → reiner Seitenwind.
        let cross = RelativeWind(heading: 0, windBearing: 90, windSpeed: 5)
        XCTAssertEqual(cross.kind, .crosswind)
        XCTAssertEqual(cross.headComponent, 0, accuracy: 1e-6)
        XCTAssertEqual(cross.crossComponent, 5, accuracy: 1e-6)
        XCTAssertEqual(cross.relativeAngle, 90, accuracy: 1e-6)
    }

    func testTrackHeadingDueEast() {
        let a = CLLocationCoordinate2D(latitude: 48.0, longitude: 11.0)
        let b = CLLocationCoordinate2D(latitude: 48.0, longitude: 11.001)
        XCTAssertEqual(TrackHeading.bearing(from: a, to: b), 90, accuracy: 0.5)
    }

    // MARK: - Merge in den Track

    func testMergeAppliesWindAndKeepsFileTemperature() {
        let start = ISO8601DateFormatter().date(from: "2026-06-18T16:00:00Z")!
        let track = TelemetryTrack(
            samples: [
                TelemetrySample(time: 0, temperature: 26),     // Datei-Temp vorhanden
                TelemetrySample(time: 1800),                    // keine Datei-Temp
            ],
            startDate: start
        )
        let timeline = WeatherTimeline(samples: [
            WeatherSample(date: start, temperature: 99, windSpeed: 4, windBearing: 180, windGust: 6),
            WeatherSample(date: start.addingTimeInterval(3600), temperature: 99, windSpeed: 8, windBearing: 180, windGust: 12),
        ])

        let merged = timeline.merged(into: track)
        // Wind übernommen.
        XCTAssertEqual(merged.samples[0].windSpeed ?? .nan, 4, accuracy: 1e-9)
        XCTAssertEqual(merged.samples[0].windBearing ?? .nan, 180, accuracy: 1e-9)
        XCTAssertEqual(merged.samples[1].windSpeed ?? .nan, 6, accuracy: 1e-9)   // 30 min → Mitte
        // Datei-Temperatur bleibt erhalten; API füllt nur die Lücke.
        XCTAssertEqual(merged.samples[0].temperature ?? .nan, 26, accuracy: 1e-9)
        XCTAssertEqual(merged.samples[1].temperature ?? .nan, 99, accuracy: 1e-9)
    }
}
