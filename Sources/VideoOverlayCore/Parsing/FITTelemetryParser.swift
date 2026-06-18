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
        do {
            try decoder.decode(data: data, messages: [RecordMessage.self]) { message in
                if let record = message as? RecordMessage {
                    records.append(record)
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
                    cadence: record.cadence?.value
                )
            )
        }

        guard !samples.isEmpty else { throw TelemetryParsingError.empty }
        return TelemetryTrack(samples: samples, startDate: startDate)
    }

    private static func coordinate(from position: Position?) -> CLLocationCoordinate2D? {
        guard let lat = position?.latitude?.converted(to: .degrees).value,
              let lon = position?.longitude?.converted(to: .degrees).value else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}
