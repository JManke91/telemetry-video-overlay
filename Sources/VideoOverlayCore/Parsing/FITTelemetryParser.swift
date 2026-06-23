import Foundation
import CoreLocation
import FitDataProtocol

/// Parst eine FIT-Datei (z.B. Garmin Edge) in einen `TelemetryTrack`.
///
/// FIT-`RecordMessage`s liefern in der Regel Geschwindigkeit, Distanz, Power,
/// Trittfrequenz, Herzfrequenz, Höhe und Position direkt. Fehlt etwas (z.B.
/// Steigung oder bei Geräten ohne Sensor Distanz/Speed), wird es später in
/// `TelemetryDerivation` ergänzt.
public struct FITTelemetryParser {
    public init() {}

    public func parse(contentsOf url: URL) throws -> TelemetryTrack {
        guard let data = try? Data(contentsOf: url) else {
            throw TelemetryParsingError.unreadable(url)
        }
        return try parse(data: data)
    }

    public func parse(data: Data) throws -> TelemetryTrack {
        var decoder = FitFileDecoder(crcCheckingStrategy: .ignore)
        var records: [RecordMessage] = []
        var events: [EventMessage] = []
        do {
            try decoder.decode(data: data, messages: [RecordMessage.self, EventMessage.self]) { message in
                if let record = message as? RecordMessage {
                    records.append(record)
                } else if let event = message as? EventMessage {
                    events.append(event)
                }
            }
        } catch {
            throw TelemetryParsingError.malformed("FIT-Dekodierung fehlgeschlagen: \(error)")
        }

        guard !records.isEmpty else { throw TelemetryParsingError.empty }

        // Startzeit aus dem ersten Record mit gültigem Zeitstempel.
        guard let startDate = records.lazy.compactMap({ $0.timeStamp?.recordDate }).first else {
            throw TelemetryParsingError.malformed("FIT ohne Zeitstempel")
        }

        var samples: [TelemetrySample] = []
        samples.reserveCapacity(records.count)

        for record in records {
            guard let date = record.timeStamp?.recordDate else { continue }

            samples.append(
                TelemetrySample(
                    time: date.timeIntervalSince(startDate),
                    coordinate: Self.coordinate(from: record.position),
                    altitude: record.altitude?.converted(to: .meters).value,
                    speed: record.speed?.converted(to: .metersPerSecond).value,
                    distance: record.distance?.converted(to: .meters).value,
                    heartRate: record.heartRate?.value,
                    power: record.power?.converted(to: .watts).value,
                    cadence: record.cadence?.value,
                    temperature: record.temperature?.converted(to: .celsius).value
                )
            )
        }

        guard !samples.isEmpty else { throw TelemetryParsingError.empty }
        return TelemetryTrack(
            samples: samples,
            startDate: startDate,
            knownPauses: Self.knownPauses(from: events, startDate: startDate)
        )
    }

    /// Leitet aus den **Timer-Events** explizite Pausen-Intervalle (Track-Zeit) ab.
    ///
    /// FIT schreibt `event = timer` mit `eventType = start/stop/stopAll/…`. Zwischen
    /// einem Stop und dem nächsten Start ruht der Aktivitäts-Timer (Auto-Pause oder
    /// manuell) — die Records pausieren dazwischen. Jedes solche Paar wird zu einem
    /// Pausen-Intervall; der Detektor (`TelemetryGaps`) bevorzugt diese Liste
    /// gegenüber der GPX-Heuristik (siehe `docs/TELEMETRY_GAPS.md` §4).
    ///
    /// - Returns: `nil`, wenn die Datei **gar keine** Timer-Events enthält
    ///   (→ Heuristik-Fallback); sonst die (ggf. leere) Liste der Pausen. Eine **leere**
    ///   Liste bedeutet „Timer-Events vorhanden, aber keine Pause" → jede Record-Lücke
    ///   ist ein echter Dropout, kein Stillstand.
    static func knownPauses(from events: [EventMessage], startDate: Date) -> [ClosedRange<TimeInterval>]? {
        let timerEvents = events
            .filter { $0.event == .timer }
            .compactMap { ev -> (time: TimeInterval, type: EventType)? in
                guard let date = ev.timeStamp?.recordDate, let type = ev.eventType else { return nil }
                return (date.timeIntervalSince(startDate), type)
            }
            .sorted { $0.time < $1.time }

        // Keine Timer-Events → unbekannt: der Detektor fällt auf die Heuristik zurück.
        guard !timerEvents.isEmpty else { return nil }

        var pauses: [ClosedRange<TimeInterval>] = []
        var pauseStart: TimeInterval?
        for ev in timerEvents {
            switch ev.type {
            case .stop, .stopAll, .stopDisable, .stopDisableAll:
                // Erster Stop einer Sequenz markiert den Pausenbeginn.
                if pauseStart == nil { pauseStart = ev.time }
            case .start:
                if let start = pauseStart, ev.time > start {
                    pauses.append(start...ev.time)
                }
                pauseStart = nil
            default:
                break
            }
        }
        return pauses
    }

    private static func coordinate(from position: Position?) -> CLLocationCoordinate2D? {
        guard let lat = position?.latitude?.converted(to: .degrees).value,
              let lon = position?.longitude?.converted(to: .degrees).value else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}
