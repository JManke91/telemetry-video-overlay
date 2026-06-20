import Foundation
import CoreLocation

/// **Phase 9.5b — iPhone-Einzelpunkt-Anker (Tier 3, räumlich, uhren-unabhängig).**
///
/// Eine Stock-iPhone-Aufnahme enthält **keinen** fortlaufenden GPS-Track, nur eine
/// **einzelne** Startkoordinate (`com.apple.quicktime.location.ISO6709`). Diese
/// Position des **ersten Frames** (Video-Zeit ≈ 0) wird auf die externe GPX-Polyline
/// projiziert: die **GPX-Zeit** der nächstgelegenen Stelle ist — uhren-unabhängig —
/// die wahre Video-Startzeit und damit ein **driftfreier Offset-Kandidat**
/// (`telemetrieZeit = videoTime + offset`, bei `videoTime = 0` also `offset =
/// t_GPX`).
///
/// **Mehrdeutigkeit & ehrliche Konfidenz.** Die Präzision hängt an der Geometrie:
/// - Bewegt sich das Rad am Start (scharfe Durchfahrt), liegt die nächste Stelle
///   eng begrenzt → schmales Zeit-„Plateau", hohe Konfidenz, korrigiert den
///   Zeitstempel-Drift.
/// - Steht das Rad (Ampel), mappen viele GPX-Punkte auf ~dieselbe Position → breites
///   Plateau, **niedrige Konfidenz**: der Anker kann den Offset nicht schärfer machen
///   als der Zeitstempel-Prior schon ist (er *bestätigt* ihn höchstens).
/// - Schleifen (dieselbe Stelle mehrfach passiert) lösen wir mit dem **Tier-0-
///   Zeitstempel-Prior** auf — der Lauf, der dem Prior am nächsten liegt, gewinnt;
///   ein konkurrierender, fast gleich naher Lauf dämpft die Konfidenz.
///
/// Liefert damit eine **Stimme** (Offset + Konfidenz) für die Fusion (Phase 9.7).
/// Rein/`Foundation`-only und deterministisch → unit-testbar.
public enum SinglePointAnchor {

    public struct Options: Sendable {
        /// Toleranz, wenn die Quelle keine `horizontal.accuracy` liefert (Meter).
        public var defaultAccuracy: CLLocationDistance
        /// Untergrenze der Suchtoleranz (Meter) — fängt das GPS-Abtastraster ab
        /// (bei 1 Hz und Tempo liegen Punkte mehrere Meter auseinander, der wahre
        /// Durchfahrtpunkt liegt also selten exakt auf einem Vertex).
        public var minTolerance: CLLocationDistance
        /// Jenseits dieser Distanz (Meter) gilt der Anker als **nicht** auf der
        /// Strecke (fremder Track / Fehlmessung) → kein Kandidat.
        public var maxDistance: CLLocationDistance
        /// Skalierung der Distanz für die Konfidenz (Meter): bei dieser Distanz
        /// fällt der Distanzfaktor auf 0.
        public var distanceScale: CLLocationDistance
        /// Plateau-Breite (Sekunden), bei der der Span-Faktor der Konfidenz auf 0
        /// fällt. Ein breites Plateau (Stillstand) ⇒ Konfidenz → 0.
        public var spanScale: TimeInterval

        public init(
            defaultAccuracy: CLLocationDistance = 15,
            minTolerance: CLLocationDistance = 12,
            maxDistance: CLLocationDistance = 60,
            distanceScale: CLLocationDistance = 60,
            spanScale: TimeInterval = 12
        ) {
            self.defaultAccuracy = defaultAccuracy
            self.minTolerance = minTolerance
            self.maxDistance = maxDistance
            self.distanceScale = distanceScale
            self.spanScale = spanScale
        }
    }

    /// Eine Offset-Schätzung des Einzelpunkt-Ankers samt Diagnose.
    public struct Estimate: Equatable, Sendable {
        /// **Absoluter** Versatz (`telemetrieZeit = videoTime + offset`), direkt als
        /// `VideoSync`-Basis / Slider-Snap bzw. Fusions-Stimme (9.7) verwendbar.
        public var offset: TimeInterval
        /// Konfidenz 0…1 (Produkt aus Distanz-, Plateau- und Mehrdeutigkeits-Faktor).
        public var confidence: Double
        /// Kleinste Projektions-Distanz des gewählten Laufs (Meter).
        public var distance: CLLocationDistance
        /// Zeitliche Breite des räumlichen Plateaus (Sekunden) = die *ehrliche*
        /// Offset-Unsicherheit dieses Ankers.
        public var span: TimeInterval
        /// Anzahl getrennter Annäherungen an den Ankerpunkt (>1 ⇒ Schleife).
        public var passCount: Int

        public init(
            offset: TimeInterval,
            confidence: Double,
            distance: CLLocationDistance,
            span: TimeInterval,
            passCount: Int
        ) {
            self.offset = offset
            self.confidence = confidence
            self.distance = distance
            self.span = span
            self.passCount = passCount
        }
    }

    /// Schätzt den Offset-Kandidaten aus der Startkoordinate gegen die GPX-Polyline.
    ///
    /// - Parameters:
    ///   - anchor: einzelne Startkoordinate des Videos (erster Frame).
    ///   - accuracy: horizontale Genauigkeit (Meter) als Toleranz/Gewicht, falls
    ///     bekannt; sonst `Options.defaultAccuracy`.
    ///   - track: externe Telemetrie (liefert die Polyline; `sample.time` ist die
    ///     Track-relative Zeit = der gesuchte Offset bei `videoTime = 0`).
    ///   - prior: Tier-0/1-Zeitstempel-Offset zur Disambiguierung (Schleifen) und als
    ///     bester Tipp innerhalb eines breiten Plateaus.
    /// - Returns: die Schätzung oder `nil`, wenn der Track keine ≥2 Koordinaten hat
    ///   oder der Anker zu weit von der Strecke entfernt ist.
    public static func estimate(
        anchor: CLLocationCoordinate2D,
        accuracy: CLLocationDistance? = nil,
        track: TelemetryTrack,
        prior: TimeInterval,
        options: Options = .init()
    ) -> Estimate? {
        let pts = track.samples.compactMap { sample -> (TimeInterval, CLLocationCoordinate2D)? in
            guard let c = sample.coordinate else { return nil }
            return (sample.time, c)
        }
        guard pts.count >= 2 else { return nil }

        let tolerance = max(accuracy ?? options.defaultAccuracy, options.minTolerance)

        // Lokale ENU-Ebene (Meter) mit dem Anker im Ursprung — für die kurzen
        // Distanzen hier (≤ einige 10 m) ist die equirektanguläre Näherung exakt genug.
        let lat0 = anchor.latitude * .pi / 180
        let mPerDegLat = 111_320.0
        let mPerDegLon = 111_320.0 * cos(lat0)
        let xy: [(t: TimeInterval, x: Double, y: Double)] = pts.map { (t, c) in
            (t,
             (c.longitude - anchor.longitude) * mPerDegLon,
             (c.latitude - anchor.latitude) * mPerDegLat)
        }

        // Pro Segment: kleinste Distanz (Parabel-Scheitel) + das Zeit-Teilintervall,
        // in dem die Bahn ≤ Toleranz vom Anker bleibt (für die Plateau-Breite).
        struct NearSegment { var index: Int; var tLo, tHi, minDist, minTime: Double }
        var nearSegments: [NearSegment] = []
        var globalMinDist = Double.infinity
        var globalMinTime = xy[0].t

        for i in 0..<(xy.count - 1) {
            let p0 = xy[i], p1 = xy[i + 1]
            let dx = p1.x - p0.x, dy = p1.y - p0.y
            // |P0 + f·D|² = a·f² + b·f + c  (Anker im Ursprung)
            let a = dx * dx + dy * dy
            let b = 2 * (p0.x * dx + p0.y * dy)
            let c = p0.x * p0.x + p0.y * p0.y

            let fStar = a > 0 ? min(max(-b / (2 * a), 0), 1) : 0
            let dStar = (a * fStar * fStar + b * fStar + c).squareRootClamped()
            let tStar = p0.t + fStar * (p1.t - p0.t)
            if dStar < globalMinDist { globalMinDist = dStar; globalMinTime = tStar }

            guard dStar <= tolerance else { continue }
            // Schnittpunkte mit dem Toleranzkreis: a·f² + b·f + (c − tol²) = 0.
            let cc = c - tolerance * tolerance
            var fLo = 0.0, fHi = 1.0
            if a > 0 {
                let disc = b * b - 4 * a * cc
                let sq = disc.squareRootClamped()
                fLo = max(min((-b - sq) / (2 * a), (-b + sq) / (2 * a)), 0)
                fHi = min(max((-b - sq) / (2 * a), (-b + sq) / (2 * a)), 1)
            } else if cc > 0 {
                continue // Punkt-Segment außerhalb der Toleranz
            }
            nearSegments.append(NearSegment(
                index: i,
                tLo: p0.t + fLo * (p1.t - p0.t),
                tHi: p0.t + fHi * (p1.t - p0.t),
                minDist: dStar,
                minTime: tStar
            ))
        }

        // Benachbarte Near-Segmente zu Läufen (= einzelnen Annäherungen) verschmelzen:
        // gleiche Annäherung, wenn die Segment-Indizes lückenlos aufeinanderfolgen
        // (geteilter Vertex) oder die Zeit-Intervalle aneinanderstoßen.
        struct Pass { var tLo, tHi, minDist, minTime: Double }
        var passes: [Pass] = []
        var lastIndex = Int.min
        for seg in nearSegments {
            if var last = passes.last, (seg.index == lastIndex + 1 || seg.tLo <= last.tHi + 1e-6) {
                last.tHi = max(last.tHi, seg.tHi)
                if seg.minDist < last.minDist { last.minDist = seg.minDist; last.minTime = seg.minTime }
                passes[passes.count - 1] = last
            } else {
                passes.append(Pass(tLo: seg.tLo, tHi: seg.tHi, minDist: seg.minDist, minTime: seg.minTime))
            }
            lastIndex = seg.index
        }

        // Kein Lauf innerhalb der Toleranz: globaler Minimalpunkt als entarteter Lauf,
        // sofern überhaupt nah genug an der Strecke.
        if passes.isEmpty {
            guard globalMinDist <= options.maxDistance else { return nil }
            passes = [Pass(tLo: globalMinTime, tHi: globalMinTime, minDist: globalMinDist, minTime: globalMinTime)]
        }

        // Lauf wählen, der dem Zeitstempel-Prior am nächsten liegt (Schleifen-Auflösung).
        func gap(_ p: Pass) -> TimeInterval {
            if prior < p.tLo { return p.tLo - prior }
            if prior > p.tHi { return prior - p.tHi }
            return 0
        }
        let sorted = passes.sorted { gap($0) < gap($1) }
        let chosen = sorted[0]

        // Offset = der dem Prior nächste, räumlich konsistente Zeitpunkt im Plateau.
        // Liegt der Prior im Plateau, bleibt er stehen (Bestätigung); liegt er außen,
        // zieht ihn der Anker auf den Plateaurand (Drift-Korrektur).
        let offset = min(max(prior, chosen.tLo), chosen.tHi)
        let span = chosen.tHi - chosen.tLo

        // Konfidenz: Distanz · Plateau-Schärfe · Eindeutigkeit (alle müssen gut sein).
        let distanceFactor = clamp01(1 - chosen.minDist / options.distanceScale)
        let spanFactor = clamp01(1 - span / options.spanScale)
        var ambiguityFactor = 1.0
        if sorted.count >= 2 {
            let separation = gap(sorted[1]) - gap(sorted[0]) // ≥ 0
            ambiguityFactor = 0.4 + 0.6 * clamp01(separation / options.spanScale)
        }
        let confidence = distanceFactor * spanFactor * ambiguityFactor

        return Estimate(
            offset: offset,
            confidence: confidence,
            distance: chosen.minDist,
            span: span,
            passCount: passes.count
        )
    }
}

private func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }

private extension Double {
    /// `sqrt`, aber gegen kleine negative Rundungsfehler abgesichert (→ 0).
    func squareRootClamped() -> Double { Foundation.sqrt(Swift.max(0, self)) }
}
