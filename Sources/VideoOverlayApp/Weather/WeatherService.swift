import Foundation
import CoreLocation
import VideoOverlayCore

// MARK: - WeatherBuildPolicy

/// Entscheidet **anhand der Build-Konfiguration**, welche Wetter-Provider die App
/// nutzen darf — die zentrale Stelle für die Lizenz-/Verkaufs-Weiche.
///
/// - **Debug/lokal** (`#if DEBUG`): alle Provider, inkl. Open-Meteo (für dich
///   privat/nicht-kommerziell zulässig).
/// - **Release** (Notarisierungs-/Verkaufs-Build, `-configuration Release` →
///   `DEBUG` nicht gesetzt): **nur Provider mit freier Kommerz-Lizenz**
///   (Bright Sky/DWD). Open-Meteos non-commercial Free-Tier wird **nicht** mehr
///   angesprochen; außerhalb DE ist Wind dann nicht verfügbar (Temperatur aus der
///   Datei bleibt überall möglich).
///
/// Sobald du ein Open-Meteo-**Commercial**-Abo hast, ist dies der eine Ort, an dem
/// der globale Provider (mit Key/`customer-api`-Endpoint) wieder freigeschaltet wird.
enum WeatherBuildPolicy {
    static var allowsLicenseRestrictedProviders: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// Der für diesen Build zulässige Router: Bright Sky (DE) immer, Open-Meteo
    /// (global) nur, wenn lizenz-beschränkte Provider erlaubt sind.
    static var router: WeatherProviderRouter {
        WeatherProviderRouter(
            germany: BrightSkyWeatherProvider(),
            global: allowsLicenseRestrictedProviders ? OpenMeteoWeatherProvider() : nil
        )
    }
}

// MARK: - WeatherService

/// App-seitiger Wetter-Dienst. Koppelt `URLSession` als `WeatherDataFetcher` an
/// den `WeatherProviderRouter` (Bright Sky für DE, Open-Meteo global) und stellt
/// eine einzige öffentliche Methode bereit, die eine `WeatherTimeline` für einen
/// Telemetrie-Track abruft.
///
/// **Privacy:** Der Abruf ist opt-in pro Projekt (Schalter im Inspector). GPS-
/// Koordinaten werden **nie** ohne explizite Nutzereinwilligung gesendet.
///
/// **Attribution:** Open-Meteo-Daten unterliegen CC-BY 4.0 — die `attribution`-
/// Eigenschaft des genutzten Providers **muss** in der UI angezeigt werden.
actor WeatherService {

    /// Gemeinsame `URLSession`, die für alle Wetter-Anfragen genutzt wird.
    private let session: URLSession

    /// Router, der DE-Tracks an Bright Sky und den Rest an Open-Meteo leitet —
    /// im Release-Build ohne Open-Meteo (siehe `WeatherBuildPolicy`).
    private let router: WeatherProviderRouter

    init(session: URLSession = .shared, router: WeatherProviderRouter = WeatherBuildPolicy.router) {
        self.session = session
        self.router = router
    }

    // MARK: - Fetcher-Fabrik

    /// `WeatherDataFetcher`, der die `URLSession` des Actors kapselt und
    /// HTTP-Fehler in `WeatherError.transport` verwandelt.
    private var fetcher: WeatherDataFetcher {
        let session = self.session
        return { url in
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw WeatherError.transport("HTTP \(http.statusCode)")
            }
            return data
        }
    }

    // MARK: - Öffentliche API

    /// Holt Wetterdaten für den Zeitraum und die Koordinaten des Tracks.
    ///
    /// - Parameter track: Der Telemetrie-Track mit absolutem `startDate`.
    /// - Returns: Eine `WeatherTimeline` (stündliche Stützstellen), auf deren
    ///   `attribution` der Aufrufer hinweisen muss, wenn er Open-Meteo-Daten erhält.
    /// - Throws: `WeatherError` bei Netzwerk- oder API-Problemen.
    ///
    /// Besonderheiten:
    /// - Fehlt dem Track `startDate` oder liefert er keine Koordinaten, wird
    ///   `WeatherError.noData` geworfen (kein Netzwerk-Aufruf).
    /// - Die repräsentative Koordinate ist der **Mittelpunkt** der Track-Koordinaten
    ///   (robuster Schätzwert für lange Rides, die mehrere Wetter-Stationen berühren).
    /// - Start/End werden um je eine Stunde verbreitert, damit auch die Randwerte
    ///   sauber interpoliert werden können.
    ///
    /// - Parameter highResolution: Wenn `true`, wird für **globale** Tracks
    ///   (nicht DE) zuerst Open-Meteo in **15-Minuten-Auflösung** versucht; liefert
    ///   das nichts (ältere Fahrt außerhalb des Modellarchivs) oder schlägt fehl,
    ///   fällt der Abruf still auf den **stündlichen** Standard-Pfad zurück. Für
    ///   DE-Tracks (Bright Sky) hat der Schalter keine Wirkung — die DWD-Beobachtungen
    ///   sind stündlich.
    func fetchTimeline(
        for track: TelemetryTrack,
        highResolution: Bool = false
    ) async throws -> WeatherTimeline {
        guard let coordinate = representativeCoordinate(of: track) else {
            throw WeatherError.noData
        }
        let (start, end) = timeRange(of: track)

        // 15-Min läuft über Open-Meteo → nur, wenn der Build lizenz-beschränkte
        // Provider erlaubt (Debug), und nur außerhalb DE (Bright Sky ist stündlich).
        if highResolution,
           WeatherBuildPolicy.allowsLicenseRestrictedProviders,
           !WeatherProviderRouter.isInGermany(latitude: coordinate.latitude,
                                              longitude: coordinate.longitude) {
            let fine = OpenMeteoWeatherProvider(resolution: .quarterHourly)
            // Best-effort: jeder Fehler / leeres Ergebnis ⇒ Fallback auf stündlich.
            if let timeline = try? await fine.fetch(
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                start: start,
                end: end,
                using: fetcher
            ), !timeline.isEmpty {
                return timeline
            }
        }

        return try await router.fetch(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            start: start,
            end: end,
            using: fetcher
        )
    }

    /// Gibt den `attribution`-String des Providers zurück, der für diese
    /// Koordinate genutzt würde — für die UI-Anzeige (Quellen-/Impressum-Hinweis).
    /// `nil`, wenn für die Region in diesem Build kein Provider verfügbar ist.
    func attributionString(for coordinate: CLLocationCoordinate2D) -> String? {
        router.provider(latitude: coordinate.latitude, longitude: coordinate.longitude)?.attribution
    }

    /// Steht für diese Koordinate in diesem Build überhaupt ein Provider bereit?
    /// (Außerhalb DE im Release-Build = `false`.)
    func hasProvider(for coordinate: CLLocationCoordinate2D) -> Bool {
        router.provider(latitude: coordinate.latitude, longitude: coordinate.longitude) != nil
    }

    // MARK: - Private Helfer

    /// Mittelpunkt der Koordinaten des Tracks (nil, wenn keine vorhanden).
    private func representativeCoordinate(
        of track: TelemetryTrack
    ) -> CLLocationCoordinate2D? {
        let coords = track.samples.compactMap(\.coordinate)
        guard !coords.isEmpty else { return nil }
        let midLat = coords.map(\.latitude).reduce(0, +) / Double(coords.count)
        let midLon = coords.map(\.longitude).reduce(0, +) / Double(coords.count)
        return CLLocationCoordinate2D(latitude: midLat, longitude: midLon)
    }

    /// [start − 1 h, end + 1 h] des Tracks für die API-Anfrage.
    private func timeRange(of track: TelemetryTrack) -> (start: Date, end: Date) {
        let first = track.samples.first?.time ?? 0
        let last  = track.samples.last?.time  ?? 0
        let start = track.startDate.addingTimeInterval(first - 3600)
        let end   = track.startDate.addingTimeInterval(last  + 3600)
        return (start, end)
    }
}
