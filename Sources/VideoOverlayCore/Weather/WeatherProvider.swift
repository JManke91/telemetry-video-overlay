import Foundation
import CoreLocation

/// Fehler beim Abruf historischer Wetterdaten.
public enum WeatherError: Error, Equatable, Sendable {
    /// Antwort war kein gültiges/erwartetes JSON.
    case malformedResponse(String)
    /// Die Quelle deckt die angefragte Region/Zeit nicht ab.
    case noData
    /// HTTP- oder Transportfehler (Status / Beschreibung).
    case transport(String)
    /// Für diese Region steht in diesem Build **kein** Provider zur Verfügung —
    /// z.B. weil der Release-Build nur Provider mit freier Kommerz-Lizenz
    /// (Bright Sky/DWD) nutzt und der Track außerhalb deren Abdeckung liegt.
    case providerUnavailable(String)
}

/// Eine injizierbare Netzwerk-Naht. Hält **Core frei von `URLSession`** und damit
/// rein/testbar — die App-Schicht reicht eine `URLSession`-basierte Implementierung
/// hinein, Tests reichen feste Bytes hinein.
public typealias WeatherDataFetcher =
    @Sendable (URL) async throws -> Data

/// Eine Quelle für **historische** Stundenwetterdaten zu Koordinate + Zeitraum.
public protocol WeatherProvider: Sendable {
    /// Menschenlesbarer Quellenname für die Attribution im Overlay/Impressum
    /// (z.B. „Open-Meteo / ERA5", „Deutscher Wetterdienst (Bright Sky)").
    var attribution: String { get }

    /// Darf dieser Provider in einem **kommerziellen** (verkauften) Build genutzt
    /// werden? `true` nur bei freier Kommerz-Lizenz (Bright Sky/DWD-Open-Data).
    /// Open-Meteos Free-Tier ist non-commercial → `false` (Release-Build lässt ihn
    /// weg; siehe `WeatherProviderRouter` + App-`WeatherBuildPolicy`).
    var commercialUseAllowed: Bool { get }

    /// Holt Wind (+ Temperatur) für `[start, end]` an der Koordinate.
    func fetch(
        latitude: Double,
        longitude: Double,
        start: Date,
        end: Date,
        using fetcher: WeatherDataFetcher
    ) async throws -> WeatherTimeline
}

/// Wählt anhand der Koordinate die passende Quelle: **Bright Sky / DWD** für
/// Tracks in Deutschland (gratis inkl. kommerzieller Nutzung, echte Stations-
/// messungen), **Open-Meteo** als globaler Fallback.
///
/// Die Grenze ist die grobe Bounding-Box Deutschlands. Das ist bewusst
/// einfach gehalten: ein paar Kilometer Grenz-Unschärfe sind unkritisch, weil
/// beide Quellen plausible Werte liefern; im Zweifel deckt Open-Meteo global ab.
public struct WeatherProviderRouter: Sendable {
    public let germany: WeatherProvider?
    public let global: WeatherProvider?

    /// - Parameters:
    ///   - germany: Provider für DE-Tracks (Default Bright Sky/DWD, frei kommerziell).
    ///   - global: Provider außerhalb DE. **`nil`** ⇒ außerhalb DE steht kein
    ///     Provider bereit (so schaltet der Release-Build Open-Meteo ab) →
    ///     `provider(...)` liefert `nil`, `fetch(...)` wirft `.providerUnavailable`.
    public init(
        germany: WeatherProvider? = BrightSkyWeatherProvider(),
        global: WeatherProvider? = OpenMeteoWeatherProvider()
    ) {
        self.germany = germany
        self.global = global
    }

    /// Bounding-Box Deutschlands (inkl. kleinem Puffer).
    static let germanyBounds = (
        latMin: 47.0, latMax: 55.2,
        lonMin: 5.7, lonMax: 15.2
    )

    public static func isInGermany(latitude: Double, longitude: Double) -> Bool {
        latitude >= germanyBounds.latMin && latitude <= germanyBounds.latMax
            && longitude >= germanyBounds.lonMin && longitude <= germanyBounds.lonMax
    }

    public func provider(latitude: Double, longitude: Double) -> WeatherProvider? {
        Self.isInGermany(latitude: latitude, longitude: longitude) ? germany : global
    }

    /// Routet auf die passende Quelle und ruft sie ab. Wirft `.providerUnavailable`,
    /// wenn für die Region kein Provider konfiguriert ist (z.B. außerhalb DE im
    /// Release-Build ohne Open-Meteo).
    public func fetch(
        latitude: Double,
        longitude: Double,
        start: Date,
        end: Date,
        using fetcher: WeatherDataFetcher
    ) async throws -> WeatherTimeline {
        guard let provider = provider(latitude: latitude, longitude: longitude) else {
            throw WeatherError.providerUnavailable(
                "Für diese Region ist in dieser Version kein Wetter-Provider verfügbar."
            )
        }
        return try await provider.fetch(
            latitude: latitude,
            longitude: longitude,
            start: start,
            end: end,
            using: fetcher
        )
    }
}
