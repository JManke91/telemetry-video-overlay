import Foundation

/// Deutschland-Provider über **Bright Sky**, die freie JSON-API auf die offenen
/// Daten des **Deutschen Wetterdienstes (DWD)**. Kein API-Key, freie (auch
/// kommerzielle) Nutzung unter den DWD-Open-Data-Bedingungen; echte
/// Stationsmessungen statt Reanalyse.
///
/// **Einheiten-Hinweis:** Bright Sky liefert `wind_speed`/`wind_gust_speed` in
/// **km/h** — hier auf m/s (÷3,6) normiert, damit alle Provider dieselbe Einheit
/// liefern. Temperatur in °C, Richtung in Grad.
public struct BrightSkyWeatherProvider: WeatherProvider {
    public let attribution = "Datenbasis: Deutscher Wetterdienst (via Bright Sky)"

    /// DWD-Open-Data ist frei **auch kommerziell** nutzbar (Quellenangabe Pflicht)
    /// → in verkauften Builds erlaubt.
    public let commercialUseAllowed = true

    public let baseURL: URL

    public init(baseURL: URL = URL(string: "https://api.brightsky.dev/weather")!) {
        self.baseURL = baseURL
    }

    public func fetch(
        latitude: Double,
        longitude: Double,
        start: Date,
        end: Date,
        using fetcher: WeatherDataFetcher
    ) async throws -> WeatherTimeline {
        let url = try buildURL(latitude: latitude, longitude: longitude, start: start, end: end)
        let data = try await fetcher(url)
        return try Self.parse(data)
    }

    func buildURL(latitude: Double, longitude: Double, start: Date, end: Date) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw WeatherError.transport("Ungültige Basis-URL")
        }
        // Bright Sky nimmt vollständige ISO-Zeitpunkte; Tagesauflösung genügt für
        // den Rahmen, die Stundenwerte liefert es dazwischen.
        components.queryItems = [
            .init(name: "lat", value: Self.coord(latitude)),
            .init(name: "lon", value: Self.coord(longitude)),
            .init(name: "date", value: Self.day.string(from: start)),
            .init(name: "last_date", value: Self.day.string(from: end)),
            .init(name: "units", value: "dwd"),
        ]
        guard let url = components.url else {
            throw WeatherError.transport("URL konnte nicht gebildet werden")
        }
        return url
    }

    static func parse(_ data: Data) throws -> WeatherTimeline {
        let decoded: Response
        do {
            decoded = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw WeatherError.malformedResponse("\(error)")
        }
        guard let rows = decoded.weather, !rows.isEmpty else { throw WeatherError.noData }

        let samples: [WeatherSample] = rows.compactMap { row in
            guard let date = isoOffset.date(from: row.timestamp) else { return nil }
            return WeatherSample(
                date: date,
                temperature: row.temperature,
                windSpeed: row.wind_speed.map { $0 / 3.6 },
                windBearing: row.wind_direction,
                windGust: row.wind_gust_speed.map { $0 / 3.6 }
            )
        }
        guard !samples.isEmpty else { throw WeatherError.noData }
        return WeatherTimeline(samples: samples)
    }

    // MARK: - Decoding

    private struct Response: Decodable {
        let weather: [Row]?
    }
    private struct Row: Decodable {
        let timestamp: String
        let temperature: Double?
        let wind_speed: Double?
        let wind_direction: Double?
        let wind_gust_speed: Double?
    }

    // MARK: - Formatters

    static func coord(_ v: Double) -> String {
        String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), v)
    }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Bright Sky: „yyyy-MM-dd'T'HH:mm:ssZ" (voller ISO-Zeitstempel mit Offset).
    static let isoOffset: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}
