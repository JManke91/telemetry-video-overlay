import Foundation

/// Globaler Wetter-Provider über Open-Meteo. Kein API-Key. Daten unter
/// **CC-BY 4.0** → die Attribution (`attribution`) muss im Overlay/Impressum
/// erscheinen.
///
/// Wind wird direkt in m/s angefragt (`wind_speed_unit=ms`); Zeiten in UTC.
///
/// **Auflösung** (`Resolution`): standardmäßig **stündlich** über das ERA5-Archiv
/// (deckt beliebig alte Fahrten ab). Optional **viertelstündlich** (15 min) über die
/// *Historical-Forecast*-API — feiner, aber nur für **jüngere** Fahrten verfügbar
/// (Modellarchiv ~letzte Jahre); für ältere liefert sie nichts (`WeatherError.noData`),
/// weshalb der Aufrufer auf stündlich zurückfallen sollte (`WeatherService`).
public struct OpenMeteoWeatherProvider: WeatherProvider {
    public let attribution = "Open-Meteo / ERA5"

    /// Open-Meteos **Free-Tier** ist non-commercial → in verkauften Builds nicht
    /// nutzbar (dort bräuchte es das kostenpflichtige Commercial-Abo).
    public let commercialUseAllowed = false

    /// Zeitliche Auflösung der abgefragten Wetterdaten.
    public enum Resolution: Sendable {
        /// Stündlich über das ERA5-Archiv (alle Daten, beliebig alt).
        case hourly
        /// Viertelstündlich (15 min) über die Historical-Forecast-API (nur jüngere
        /// Fahrten; sonst leer → Fallback auf `.hourly` beim Aufrufer).
        case quarterHourly

        /// Standard-Endpunkt der jeweiligen Auflösung.
        var defaultBaseURL: URL {
            switch self {
            case .hourly:
                return URL(string: "https://archive-api.open-meteo.com/v1/archive")!
            case .quarterHourly:
                return URL(string: "https://historical-forecast-api.open-meteo.com/v1/forecast")!
            }
        }

        /// Name des Query-Parameters **und** des JSON-Blocks der Antwort.
        var blockKey: String {
            switch self {
            case .hourly:        return "hourly"
            case .quarterHourly: return "minutely_15"
            }
        }
    }

    public let resolution: Resolution

    /// Basis-Endpunkt (überschreibbar für Tests / alternative Hosts). Default = der
    /// zur `resolution` passende Open-Meteo-Endpunkt.
    public let baseURL: URL

    public init(resolution: Resolution = .hourly, baseURL: URL? = nil) {
        self.resolution = resolution
        self.baseURL = baseURL ?? resolution.defaultBaseURL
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
        components.queryItems = [
            .init(name: "latitude", value: Self.coord(latitude)),
            .init(name: "longitude", value: Self.coord(longitude)),
            .init(name: "start_date", value: Self.day.string(from: start)),
            .init(name: "end_date", value: Self.day.string(from: end)),
            // `hourly` bzw. `minutely_15`, je nach Auflösung.
            .init(name: resolution.blockKey, value: "temperature_2m,wind_speed_10m,wind_direction_10m,wind_gusts_10m"),
            .init(name: "wind_speed_unit", value: "ms"),
            .init(name: "timezone", value: "UTC"),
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
        // Je nach Auflösung steckt der Datenblock unter `hourly` oder `minutely_15`;
        // wir nehmen den, der tatsächlich Werte führt (robust gegen beide Antworten).
        let block = [decoded.hourly, decoded.minutely_15]
            .compactMap { $0 }
            .first { !($0.time?.isEmpty ?? true) }
        guard let times = block?.time, !times.isEmpty else { throw WeatherError.noData }

        let temps = block?.temperature_2m ?? []
        let speeds = block?.wind_speed_10m ?? []
        let dirs = block?.wind_direction_10m ?? []
        let gusts = block?.wind_gusts_10m ?? []

        var samples: [WeatherSample] = []
        samples.reserveCapacity(times.count)
        for (i, t) in times.enumerated() {
            guard let date = isoUTC.date(from: t) else { continue }
            samples.append(
                WeatherSample(
                    date: date,
                    temperature: temps[safe: i] ?? nil,
                    windSpeed: speeds[safe: i] ?? nil,
                    windBearing: dirs[safe: i] ?? nil,
                    windGust: gusts[safe: i] ?? nil
                )
            )
        }
        guard !samples.isEmpty else { throw WeatherError.noData }
        return WeatherTimeline(samples: samples)
    }

    // MARK: - Decoding

    private struct Response: Decodable {
        let hourly: Block?
        let minutely_15: Block?
    }
    /// Ein Wert-Block der Antwort (gleiche Struktur für `hourly` und `minutely_15`).
    private struct Block: Decodable {
        let time: [String]?
        let temperature_2m: [Double?]?
        let wind_speed_10m: [Double?]?
        let wind_direction_10m: [Double?]?
        let wind_gusts_10m: [Double?]?
    }

    // MARK: - Formatters

    /// Koordinaten mit fester Präzision, Punkt als Dezimaltrenner (POSIX).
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

    /// Open-Meteo liefert `time` als „yyyy-MM-dd'T'HH:mm" **ohne** Zone (== UTC,
    /// da `timezone=UTC` angefragt).
    static let isoUTC: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()
}

extension Array {
    /// Sicherer Indexzugriff: `nil` außerhalb der Grenzen.
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
