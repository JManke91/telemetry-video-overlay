# Entwicklungsplan — VideoOverlay

Native macOS-App: Action-Cam-Video + Telemetrie (GPX/FIT) → synchronisiertes
Daten-Overlay → Export.

> **Pflege-Hinweis:** Diese Datei wird während der Umsetzung laufend aktualisiert.
> Checkboxen abhaken, "Aktueller Stand" pflegen, Entscheidungen loggen.

---

## Aktueller Stand / Nächster Schritt

- **Stand:** Phase 0 abgeschlossen. SwiftPM-Paket steht, baut, App startet, Tests grün.
- **Nächster Schritt:** Phase 1 — GPX-Parser (`CoreGPX`) → `TelemetryTrack`, danach
  FIT-Parser (`FitDataProtocol`); Distanz/Speed/Grade ableiten & glätten;
  Unit-Tests gegen die Fixtures schreiben.
- **Fixtures vorhanden** (vom Nutzer abgelegt, `Tests/VideoOverlayCoreTests/Fixtures/`,
  **dieselbe Fahrt** in beiden Formaten — gut für Cross-Validierung):
  - `strava-Fahrt_am_Nachmittag.gpx` — StravaGPX, **7651 Trackpoints @ 1 Hz**,
    04.06.2026 11:00:22Z–13:44:51Z (~2h45m). Felder: lat/lon/ele/time +
    `gpxtpx:hr`, `gpxtpx:cad`, `gpxtpx:atemp`. **Kein Power, keine Speed/Distance**
    → Speed/Distance/Grade müssen aus GPS+Höhe abgeleitet & geglättet werden.
  - `garmin-23129206958_ACTIVITY.fit` — Garmin Edge (~305 KB), liefert laut FIT-Schema
    voraussichtlich Speed/Distance/Power/Cadence/HR/Höhe direkt (in Phase 1 verifizieren).
  - Beide Dateien sind im Repo committet und werden via `resources: .copy("Fixtures")`
    ins Test-Bundle kopiert (Zugriff im Test über `Bundle.module.url(forResource:…)`).
- **Externe Abhängigkeit (parallel):** Phase 4 braucht einen Input des Nutzers —
  den **Link/die URL aus Claude Design** (entsteht aus `docs/DESIGN_BRIEF.md`).
  Phase 0–3 sind davon unabhängig und können vorher laufen.

---

## Produktentscheidungen (fix)

- Plattform: **nativ macOS** (Swift/SwiftUI), Mac-only.
- Datenquellen MVP: **GPX (Strava)** + **FIT (Garmin Edge 860)**. TCX & GoPro-GPMF später.
- Overlay: **fertige Presets zuerst** (2–3 Themes), freier Editor als spätere Ausbaustufe.
- Felder MVP: Geschwindigkeit, Distanz, Höhe, Steigung (%) + Höhenprofil,
  Herzfrequenz, Power, Trittfrequenz, Mini-Karte mit Track + Positionsmarker.

---

## Architektur-Überblick

```
┌────────────┐   ┌─────────────┐   ┌──────────┐   ┌───────────┐   ┌──────────┐
│  Import    │ → │   Parsing   │ → │   Sync   │ → │  Render   │ → │  Export  │
│ Video+Data │   │ GPX / FIT   │   │ Offset   │   │ Overlay   │   │ AVWriter │
└────────────┘   └─────────────┘   └──────────┘   └───────────┘   └──────────┘
                        │                │              │
                        ▼                ▼              ▼
                 [TelemetrySample]  Interpolation  SwiftUI-Overlay
                 timeline (model)   auf Frame-Zeit  (Claude Design)
```

**Zentrales Datenmodell**

```swift
struct TelemetrySample {
    var time: TimeInterval      // absolut (Unix) oder relativ zum Aktivitätsstart
    var coordinate: CLLocationCoordinate2D?
    var altitude: Double?       // m
    var speed: Double?          // m/s
    var distance: Double?       // m, kumuliert
    var grade: Double?          // % (berechnet aus Höhe/Distanz, geglättet)
    var heartRate: Double?      // bpm
    var power: Double?          // W
    var cadence: Double?        // rpm
}

struct TelemetryTrack {
    var samples: [TelemetrySample]   // zeitlich sortiert
    var startDate: Date
    func sample(at videoTime: TimeInterval, offset: TimeInterval) -> TelemetrySample // interpoliert
}
```

**Rendering-Strategie (Kern der App)**
- Overlay = eine SwiftUI-`View`, die einen `TelemetrySample` als Input nimmt.
- **Preview:** `AVPlayer` + `addPeriodicTimeObserver`; Overlay-View liegt als
  SwiftUI-Layer über dem Video und wird bei jedem Tick mit dem interpolierten
  Sample aktualisiert → flüssige Echtzeit-Vorschau.
- **Export:** Custom `AVVideoCompositing`. Pro Frame:
  1. Frame-Zeit → interpolierter `TelemetrySample`.
  2. Overlay-SwiftUI-View via `ImageRenderer` → `CGImage` → `CVPixelBuffer`.
  3. Frame + Overlay via Core Image/Metal compositen → an `AVAssetWriter`.
  - Optimierung: ImageRenderer-Caching, ggf. Overlay nur bei Wertänderung neu rendern.

---

## Phasen

### Phase 0 — Projekt-Setup
- [x] SwiftPM-Paket "VideoOverlay" angelegt (Executable `VideoOverlayApp` +
      testbare Library `VideoOverlayCore`). Xcode-Projekt bewusst nicht — SwiftPM
      ist CLI-/Test-/Versionskontroll-freundlicher; Xcode-Wrapper später möglich.
- [x] Dependencies via SPM eingebunden: `CoreGPX` 0.9.3, `FitDataProtocol` 2.1.6
      (zieht DataDecoder, FitnessUnits, AntMessageProtocol transitiv). FIT-SDK-Fallback
      bleibt in Phase 1 offen.
- [x] App startet mit leerem Fenster + Grundnavigation (Import → Editor → Export)
      via `NavigationSplitView`; Platzhalter-Views je Schritt.
- [x] Git-Repo initialisiert, `.gitignore` für Swift/Xcode.

### Phase 1 — Daten-Parsing & Modell
- [ ] `TelemetrySample` / `TelemetryTrack` Modell implementieren.
- [ ] GPX-Parser → Track (Zeit, lat/lon, Höhe; HR/Cadence aus Extensions wenn vorhanden).
- [ ] FIT-Parser → Track (Speed, Distanz, Power, Cadence, HR, Höhe).
- [ ] Distanz/Speed/Grade ableiten & glätten, wo Quelle sie nicht liefert.
- [ ] Unit-Tests mit Beispiel-Dateien (Strava-GPX, Garmin-FIT).

### Phase 2 — Video-Import & Synchronisation
- [ ] Video-Auswahl (Drag&Drop + NSOpenPanel), `AVAsset` laden, `creationDate` lesen.
- [ ] Auto-Sync: Video-Startzeit ↔ Telemetrie-Startzeit matchen.
- [ ] Manueller Offset-Slider (Sekunden, fein), live im Preview sichtbar.
- [ ] Interpolation `sample(at:offset:)` (linear, GPS-Lücken behandeln).

### Phase 3 — Live-Preview
- [ ] `AVPlayer`-Preview mit Transport (Play/Pause/Scrub).
- [ ] Periodic Time Observer → Overlay-View mit interpoliertem Sample updaten.
- [ ] Platzhalter-Overlay (vor Claude-Design-Integration), um Pipeline zu testen.

### Phase 4 — Overlay-Design integrieren (Claude Design)
> **Voraussetzung (Nutzer-Input):** Nutzer gibt `docs/DESIGN_BRIEF.md` an Claude Design
> und liefert den **resultierenden Link/die URL** zurück. Diese wird importiert
> (Vercel-Tool `import-claude-design-from-url`) → daraus die SwiftUI-Overlay-Views.
- [ ] Claude-Design-**Link/URL** vom Nutzer erhalten.
- [ ] Design von der URL importieren → SwiftUI-Overlay-Views übernehmen.
- [ ] Views an `TelemetrySample` binden; 2–3 Presets/Themes umschaltbar.
- [ ] Komponenten: Speed-Gauge, Distanz/Höhe-Panel, Steigung + Höhenprofil-Chart
      (mit mitlaufendem Marker), HR/Power/Cadence, Mini-Karte mit Track.
- [ ] Lesbarkeit über beliebigem Video sicherstellen (Panels, Schatten, Outlines).
- [ ] Skalierung 1080p/4K (auflösungsunabhängige Größen).

### Phase 5 — Export
- [ ] Custom `AVVideoCompositing` + `AVAssetWriter` Pipeline.
- [ ] Pro-Frame Overlay-Rasterisierung (`ImageRenderer`) + Compositing.
- [ ] VideoToolbox-Hardware-Encoding (H.264/HEVC), Audio durchschleifen.
- [ ] Export-Optionen: Auflösung, Codec, Bitrate, Zielordner.
- [ ] Fortschrittsanzeige + Abbrechen.

### Phase 6 — Politur & Robustheit
- [ ] Fehlerbehandlung (kaputte/leere Dateien, fehlende GPS, Zeitversatz).
- [ ] Projekt speichern/laden (gewählte Dateien, Offset, Preset).
- [ ] Performance-Tuning Export (Caching, Parallelisierung).
- [ ] App-Icon, About, einfache Onboarding-Hinweise.

### Backlog (nach MVP)
- [ ] TCX-Support, GoPro-GPMF (Telemetrie aus Video extrahieren).
- [ ] Freier Overlay-Editor (Drag&Drop-Platzierung, eigene Felder).
- [ ] Weitere Felder: Temperatur, Laps, Gradient-Farbskala, Geschwindigkeitsverlauf.
- [ ] Cross-Platform-Überlegung (nur falls je gewünscht).

---

## Entscheidungslog

- **2026-06-17** Tech-Stack: nativ macOS/Swift gewählt (Video-Performance,
  Hardware-Encoding, saubere AVFoundation-Integration) statt Electron.
- **2026-06-17** Overlay als SwiftUI-View + `ImageRenderer`, damit Claude-Design-
  Output direkt in Preview- und Export-Pfad nutzbar ist.
- **2026-06-17** Sync = Auto (Zeitstempel) + manueller Offset-Slider (Industriestandard,
  weil Action-Cam-Uhren oft ungenau sind).
- **2026-06-17** Phase 0: **SwiftPM statt Xcode-Projekt** gewählt. Vorteile: Build/Test/Run
  komplett über CLI, sauber versionierbar (kein `.pbxproj`-Merge-Schmerz), `swift test`
  deckt die geforderten deterministischen Parser-Tests direkt ab. Trennung in Library
  (`VideoOverlayCore`, testbar, ohne UI) + Executable (`VideoOverlayApp`, SwiftUI). Bei
  Bedarf (Entitlements, App-Bundle, Notarisierung) später per Xcode-Projekt umhüllbar.

## Offene Fragen / Risiken

- FIT-Parsing-Lib: `FitDataProtocol` (Swift, MIT) vs. Garmin FIT SDK (C/ObjC-Bridge).
  In Phase 1 final entscheiden.
- Export-Performance bei 4K: Pro-Frame-ImageRenderer könnte zum Flaschenhals werden →
  ggf. Overlay nur bei Sample-Änderung neu rendern + auf Metal-Compositing setzen.
- GPS-Lücken/Ausreißer: Glättung (Kalman/Moving-Average) ggf. nötig.
