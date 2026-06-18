# Robuste Auto-Synchronisation — Recherche & Plan

> **Zweck:** Persistenter Plan für einen **zweiten, zuverlässigeren Sync-Mechanismus**
> zwischen Telemetrie (GPX/FIT) und Video. Ergänzt — nicht ersetzt — den heutigen
> Zeitstempel-Abgleich. Wird in `docs/PLAN.md` als **Phase 9** referenziert.
>
> Kontext kann nach Lesen dieses Dokuments geleert werden — alle Entscheidungen,
> der Algorithmus und die Umsetzungsschritte stehen hier.

---

## 1. Problem & Ist-Zustand

**Heute (Phase 2):** Genau **ein** Automatismus —
`VideoSync.autoOffset(videoStart:trackStart:)` =
`videoCreationDate − telemetryStartDate`. Plus manueller Feinabgleich-Slider
(±120 s) im Editor.

**Das Kernproblem:** Video und Telemetrie werden von **verschiedenen Geräten mit
verschiedenen Uhren** aufgezeichnet:

| Gerät | Zeitquelle | Genauigkeit |
|---|---|---|
| Garmin Edge 840 | **GPS-UTC** (Satellit) | sekundengenau, **driftet nie** |
| iPhone / Strava | **NTP** | sekundengenau |
| Action-Cam (GoPro/DJI/Insta360) | **interne RTC**, manuell/App gesetzt | **driftet**, oft Minuten daneben |

→ Der `creationDate`-Stempel der **Kamera** ist fast immer der Ausreißer. Der
Zeitstempel-Sync ist deshalb nur eine grobe Schätzung; der Nutzer korrigiert
mühsam mit dem Slider. Genau hier setzen die Marktführer mit zusätzlichen
Verfahren an.

---

## 2. State of the Art (Recherche)

### 2.1 Wie der Platzhirsch es löst — Telemetry Overlay / Telemetry Extractor

[goprotelemetryextractor.com](https://goprotelemetryextractor.com) ist der
De-facto-Standard. Sein „zuverlässiger Auto-Sync" beruht **nicht** auf einer
magischen Zeitstempel-Korrektur, sondern auf einem **Datenquellen-Trick**:

- Es extrahiert bevorzugt die **im Video eingebettete Telemetrie** der Kamera
  selbst (**GPMF**-Track bei GoPro Hero5+, eigene Formate bei DJI/Insta360).
  Diese Daten teilen sich **dieselbe Uhr wie die Videoframes** → Sync ist per
  Konstruktion frame-genau, ganz ohne Geräte-Uhren-Abgleich.
- Eingebettete GPS-Daten tragen zudem **GPS-UTC** (≈10 Hz Position) → absolute,
  driftfreie Zeit.
- Für **externe** Quellen (GPX/FIT vom Garmin) sagt die FAQ schlicht: *„If both
  the data and the video contain good timing data, synchronization will happen
  automatically; otherwise sync will have to be tweaked manually."* → also
  Zeitstempel-Abgleich + manuelles Nachregeln, **wie bei uns**. Die Robustheit
  kommt aus dem eingebetteten Kanal, nicht aus cleverer Mathematik.

**Wichtig (korrigiert ggü. einer missverständlichen Quelle):** **GoPro Hero5 und
neuer zeichnen GPS intern auf** (im GPMF-Track). DJI Action 4 / Insta360 brauchen
ein externes Remote-/GPS-Modul, sonst nur IMU (Gyro/Accel) ohne Position.

**Konsequenz für uns:** Der größte Hebel ist, den **eingebetteten Kamera-Kanal zu
nutzen**, wenn vorhanden (GoPro-GPMF steht bereits im Backlog). Damit bekommen
wir entweder driftfreie GPS-UTC **oder** ein hochfrequentes IMU-Signal — beides
löst das Uhren-Problem grundlegend.

### 2.2 Das universelle Verfahren — Signal-Kreuzkorrelation

Wenn **kein** verlässlicher gemeinsamer Zeitstempel existiert (typischer Garmin-
+-beliebige-Kamera-Fall), nutzt Forschung & Industrie **Cross-Correlation zweier
Bewegungssignale**, um den Zeitversatz rein aus den **Daten** zu finden — ganz
ohne Uhren:

- **`imu_video_sync`** ([GitHub](https://github.com/brandonstrohmeyer/imu_video_sync),
  Motorsport-Overlays): extrahiert das **Kamera-IMU** (Gyro/Accel) aus dem MP4
  (via `telemetry-parser`), bildet die **Magnitude**, und korreliert sie gegen das
  IMU/abgeleitete Signal des Datenloggers. Pipeline: beide Signale auf einheitliche
  Rate **resamplen (50 Hz)**, **Bandpass (0,2–8 Hz)**, **z-Score-Normalisierung**,
  dann **normalisierte Kreuzkorrelation** im **Lag-Bereich ±600 s**. Statt eines
  einzelnen Fensters: **viele Fenster, robuster Konsens via gewichtetem Median**
  (stabil trotz Leerlauf/Stillstand). Confidence-Score aus **Peak-Wert**,
  **Peak-to-Sidelobe-Ratio (PSR)**, **Lag-Streuung** und **Drift-Rate**.
- **Archinisis** ([Link](https://archinisis.ch/sensors/video_synchronization.html),
  Sport-Biomechanik): koppelt die Kamera per Hardware-Signal auf der Audiospur an
  GPS-Zeit — für uns nicht nachbaubar, zeigt aber, dass selbst Profis zu
  Zusatzsignalen statt Uhren greifen.
- Akademisch breit belegt (Fahrdaten-Sync über Vibration/Lenkung, Kamera-Arrays
  via Accelerometer): **Magnitudensignal → Bandpass → z-Norm → Kreuzkorrelation →
  Peak = Lag** ist das Standardrezept.

**Kernidee:** Stillstand, Beschleunigen, Bremsen, Kurven erzeugen in **beiden**
Datenquellen ein charakteristisches Muster. Der Zeitversatz ist der Lag, bei dem
die beiden Muster am besten übereinanderliegen. Nach z-Normalisierung ist das
**skaleninvariant** — absolute Einheiten egal, nur die zeitliche Form zählt.

### 2.3 Sonstige Tools

- **DashWare** (2010, von GoPro gekauft, Entwicklung ~2013 eingestellt) und
  **RaceRender** (Motorsport): rein **manueller** Sync-Punkt / Offset. Kein
  Auto-Verfahren — bestätigt, dass „manuell" lange der Normalfall war.
- **`gps-overlay-on-video`** ([GitHub](https://github.com/peregin/gps-overlay-on-video)):
  ebenfalls nur manueller Shift-Parameter.

→ **Fazit der Recherche:** Niemand „repariert" die Kamera-Uhr. Die zuverlässige
Synchronisierung kommt aus **(a) eingebetteter Kamera-Telemetrie (gleiche Uhr/
GPS-UTC)** und/oder **(b) Kreuzkorrelation eines aus dem Video gewonnenen
Bewegungssignals gegen das Telemetrie-Signal.** Beides können wir bauen.

---

## 3. Lösungsstrategie — Gestufter Auto-Sync

Vier Stufen, jede liefert eine Offset-Schätzung **mit Konfidenz**. Die App nimmt
die Schätzung mit der höchsten Konfidenz als `autoOffset`, lässt aber den
manuellen Slider als Override stehen. Reihenfolge = zunehmende Verlässlichkeit:

```
Tier 0  Zeitstempel  (heute)         grob, hängt an Kamera-RTC          → Startwert
Tier 1  GPS-UTC aus Kamera-Stream    driftfrei, sekundengenau           → wenn eingebettetes GPS
Tier 2  Signal-Kreuzkorrelation      sub-frame, uhren-unabhängig  ★      → universell (Kern)
Tier 3  GPS-Pfad-Matching (räumlich) robust gegen jeden Uhrversatz      → wenn Kamera-GPS
```

★ = **Herzstück** und der Teil, der ohne jede eingebettete Kamera-Telemetrie
funktioniert (also auch bei älteren/GPS-losen Cams) — daher **MVP-Priorität**.

### Tier 1 — GPS-UTC aus dem Kamera-Stream
Wenn die Kamera GPS einbettet (GoPro-GPMF; DJI/Insta360 mit Modul), die **GPS-UTC
des ersten Frames** lesen und als `videoStart` benutzen statt `creationDate`.
Das allein eliminiert den häufigsten Fehler (RTC-Drift) und bringt den Offset auf
~1 s — Tier 2 verfeinert dann sub-frame.

### Tier 2 — Signal-Kreuzkorrelation (Kern)
Zwei 1-D-Signale gleicher Rate bauen, normalisieren, kreuzkorrelieren, Peak =
Lag. **Probe-Signal aus dem Video** (in Präferenzreihenfolge):

1. **Eingebettetes GPS** → dessen **Speed-Kurve** vs. Telemetrie-Speed.
2. **Eingebettetes IMU** → **Gyro-/Accel-Magnitude** vs. Telemetrie-`|Beschleunigung|`
   bzw. `|Kursänderungsrate|`.
3. **Optical-Flow aus den Frames** (universeller Fallback, **keinerlei
   eingebettete Metadaten nötig** → funktioniert mit *jeder* Kamera):
   - **Translatorische Bewegungsmagnitude** der Frames ∝ Bodengeschwindigkeit →
     vs. Telemetrie-**Speed**. (Stillstand ≈ 0 Bewegung, schnelle Passagen = viel
     Bewegung; nach z-Norm spielt die Tiefen-Skala keine Rolle, nur das
     Zeitmuster.)
   - **Horizontaler Schwenk (Yaw-Proxy)** vs. Telemetrie-**Kursänderungsrate**.
     Kurven sind scharfe, markante Events → oft das **robusteste** Signal
     (deshalb defaulten Profi-Tools auf Gyro/Yaw).

   Beide Kanäle berechnen, den mit höherer Konfidenz nehmen.

**Referenz-Signal aus der Telemetrie:** Wir haben Speed bereits abgeleitet
(`TelemetryDerivation`); Beschleunigung = Ableitung davon, Kursänderungsrate aus
aufeinanderfolgenden GPS-Headings. Alles schon im Core vorhanden bzw. trivial
ergänzbar.

### Tier 3 — GPS-Pfad-Matching (räumlich)
Wenn die Kamera **eigenes GPS** hat: die beiden lat/lon-Polylinien sind
**dieselbe Fahrt**. Räumliches Matching (Bogenlängen-/ICP-artig) liefert eine
Zeit-Korrespondenz, die gegen **jeden** Uhrversatz immun ist. Höchste
Verlässlichkeit, aber nur bei vorhandenem Kamera-GPS → nach Tier 2.

---

## 4. Algorithmus-Details — Kreuzkorrelation (Tier 2)

Rein, deterministisch, Foundation-only → **in `VideoOverlayCore`, voll
unit-testbar** (Konvention des Projekts: deterministische Core-Tests).

**Eingang:** zwei Zeitreihen `(t_i, v_i)` (Referenz = Telemetrie, Probe = Video),
ungleiche Raten/Längen, evtl. Lücken.

1. **Resampling** beider auf gemeinsames Gitter, **`fs` = 10 Hz** (Telemetrie ist
   ~1 Hz, Video-Flow ~5–10 Hz; 10 Hz reicht für sub-frame-Genauigkeit bei 30 fps
   und hält die FFT klein). Lineare Interpolation, Lücken auf 0/NaN-maskiert.
2. **Detrend + Bandpass** (≈0,1–2 Hz): entfernt langsame Drift/Offset, lässt die
   dynamischen Beschleunigungs-/Kurven-Events stehen.
3. **z-Score-Normalisierung** beider Signale → skaleninvariant.
4. **Normalisierte Kreuzkorrelation** über einen **Lag-Suchbereich** um den
   Tier-0/1-Startwert (Default **±120 s**, weitbar). Direkt für kurze Signale,
   sonst per **FFT** (`O(N log N)`). Peak des normalisierten Korrelogramms = grober
   Lag.
5. **Sub-Sample-Verfeinerung:** parabolische Interpolation um den Peak → Lag feiner
   als das 10-Hz-Raster (sub-frame).
6. **Konfidenz** aus: Peak-Korrelationswert (0…1), **PSR** (Peak vs. Nebenmaxima),
   und — wenn das Signal lang genug ist — **Mehrfenster-Konsens** (gewichteter
   Median der Fenster-Lags; kleine Streuung = hohe Konfidenz). Ergebnis: ein
   `0…1`-Score + qualitatives Label (hoch/mittel/niedrig).

**Ausgang:** `SyncEstimate { offset: TimeInterval, confidence: Double, method }`.

**Testbarkeit:** Synthetisches Signal um bekannten Lag verschieben, ggf. mit
Rauschen/Lücken → Verfahren muss den Lag innerhalb Toleranz zurückgewinnen.
Edge-Cases: konstante Fahrt ohne Events (niedrige Konfidenz → erwartet),
zu-kurze Überlappung, reines Rauschen.

---

## 5. Architektur / Einbettung in die Codebase

**Core (`Sources/VideoOverlayCore/Sync/`) — rein, testbar:**
- `SignalCrossCorrelator.swift` — Resampling, Bandpass, z-Norm, (FFT-)Korrelation,
  Peak-Refine, Konfidenz. Kennt kein AVFoundation.
- `MotionSignal.swift` — kleine Struktur `[(t, value)]` + Builder aus einem
  `TelemetryTrack` (Speed-, `|accel|`-, Turn-Rate-Kanal). Nutzt vorhandene
  Ableitungen.
- `GPSPathMatcher.swift` (Tier 3) — Bogenlängen-/Nearest-Point-Matching zweier
  Polylinien → Offset.
- `VideoSync` erweitern: zusätzlich zu `autoOffset`/`manualOffset` ein
  `detectedOffset: TimeInterval?` + `confidence: Double?` + `source`-Enum
  (`timestamp`/`gpsUTC`/`crossCorrelation`/`gpsPath`). `totalOffset` bevorzugt
  die höchste verfügbare Konfidenz; manueller Slider bleibt Override.

**App (`Sources/VideoOverlayApp/Sync/`) — AVFoundation/Vision-abhängig:**
- `VideoMotionAnalyzer.swift` — Frames bei ~5–10 Hz samplen (`AVAssetImageGenerator`
  oder `AVAssetReader`, stark heruntergerechnet, z. B. 160×90), pro Paar globale
  Bewegung schätzen: `VNTranslationalImageRegistrationRequest` (Vision) oder
  einfache Frame-Differenz/Block-Matching. Liefert Magnitude **und** horizontalen
  Schwenk → zwei Kanäle. Läuft off-main (Swift Concurrency), Fortschritt + Abbruch
  wie beim Export.
- `EmbeddedTelemetryExtractor.swift` (Tier 1/3, später) — Metadaten-/`gpmd`-Track
  des `AVAsset` lesen (`AVAssetReaderTrackOutput` auf der Metadatenspur), **GPMF
  KLV** parsen (GPS5 + GPS-UTC + Gyro/Accel). Beginnt mit GoPro (Backlog-Punkt
  „GoPro-GPMF"); DJI/Insta360 als Ausbau.

**ViewModel/UI:**
- `ProjectViewModel`: `func autoDetectSync() async` startet die Analyse, schreibt
  `detectedOffset`/`confidence`, **snappt den Slider** auf das Ergebnis.
- Editor: Button **„Auto-Sync"** (mit Fortschritt + Konfidenz-Anzeige), neben dem
  bestehenden Slider und der Auto-Sync-Markierung. Bei niedriger Konfidenz ehrlich
  warnen („unsicher — bitte prüfen") statt blind zu snappen.

**Reihenfolge der Verlässlichkeit zur Laufzeit:** Tier 3 (Pfad) > Tier 2 (Korr.) >
Tier 1 (GPS-UTC) > Tier 0 (Zeitstempel). Es wird die höchste *erreichbare* Stufe
mit ausreichender Konfidenz genommen.

---

## 6. Phasen-Plan (→ `docs/PLAN.md` Phase 9)

**9.1 — Kreuzkorrelations-Kern (Core, ohne Video-I/O).** Risiko gering, voll
testbar. `SignalCrossCorrelator` + `MotionSignal` + `VideoSync`-Erweiterung
(`detectedOffset`/`confidence`/`source`). Tests mit synthetischen Signalen.

**9.2 — Optical-Flow-Probe (App).** `VideoMotionAnalyzer` (Vision/Frame-Diff),
off-main mit Fortschritt/Abbruch. End-to-end gegen ein echtes Fixture-Video
(Nutzer liefert Clip + passende GPX/FIT). **Universeller Fallback steht.**
**Fixture vorhanden** (2026-06-18): `Tests/VideoOverlayCoreTests/Fixtures/
evening-ride.MOV` (~70 MB) + `evening-ride.gpx` (dieselbe Ausfahrt). Wegen der
Videogröße noch **nicht** ins Git committet — Ablage (LFS? separater Pfad?) vor dem
Commit mit dem Nutzer klären.

**9.3 — UI-Integration & Abnahme.** „Auto-Sync"-Button, Konfidenz-Anzeige,
Slider-Snapping, ehrliche Low-Confidence-Warnung. Manueller Test: stimmt das
Overlay nach Auto-Sync ohne manuelles Nachregeln?

**9.4 — Eingebettete Kamera-Telemetrie (Tier 1, baut auf Backlog „GoPro-GPMF").**
`EmbeddedTelemetryExtractor` (GoPro-GPMF zuerst): GPS-UTC → Tier 1, IMU-Kanal →
bessere Tier-2-Probe. Doppelnutzen: liefert auch Overlay-Daten ganz **ohne**
externe GPX/FIT.

**9.5 — GPS-Pfad-Matching (Tier 3).** `GPSPathMatcher`, sobald Kamera-GPS
verfügbar ist (aus 9.4). Höchste Verlässlichkeit als Krönung.

**Empfohlener MVP-Schnitt:** **9.1 → 9.2 → 9.3** liefern bereits den
„zuverlässigeren zweiten Mechanismus" für **alle** Kameras (auch GPS-lose). 9.4/9.5
sind der Ausbau Richtung Platzhirsch-Niveau.

---

## 7. Risiken & offene Fragen

- **Optical-Flow-Mehrdeutigkeit:** Bewegungsmagnitude hängt von Szenentiefe/
  Kamerarichtung ab. Mildernd: z-Norm (skaleninvariant) + Yaw/Turn-Rate-Kanal
  (markante Events) + Konfidenz-Gate statt blindem Vertrauen. Heck-/Helm-/
  Gimbal-Kameras testen.
- **Eventarme Fahrten** (lange Konstantfahrt, kein Stopp): wenig zu korrelieren →
  niedrige Konfidenz. Korrektes Verhalten: ehrlich „unsicher" melden, Slider
  anbieten. Tier 1/3 (falls Kamera-GPS) hilft hier.
- **Performance:** Frame-Sampling bei ~5 Hz und 160×90 ist günstig; nur ein Teil
  der Überlappung muss analysiert werden (Fenster um den Startwert). Vorab Limit/
  Timeout, abbrechbar.
- **GPMF-Parsing-Aufwand:** KLV-Format. Erst GoPro, Bibliotheks-Anbindung vs.
  Eigenparser in 9.4 entscheiden. **Bewusst nach** dem universellen 9.1–9.3.
- **Bandpass-Parameter** (Eckfrequenzen) empirisch an echten Clips justieren.

---

## 8. Quellen

- [Telemetry Overlay / Extractor — FAQ (Sync)](https://goprotelemetryextractor.com/gopro-insta-dji-garmin-gpx)
- [Telemetry Extractor — Geräte/Formate](https://goprotelemetryextractor.com/gopro-gps-telemetry-extract)
- [DJI Action 4: erste DJI-Action-Cam mit eingebettetem GPS](https://goprotelemetryextractor.com/blog/first-dji-action-4-camera-with-embedded-gps-data)
- [gopro/gpmf-parser — GPMF-Format](https://github.com/gopro/gpmf-parser)
- [JuanIrache/gopro-telemetry — GPMF auslesen](https://github.com/juanirache/gopro-telemetry)
- [brandonstrohmeyer/imu_video_sync — Kreuzkorrelations-Auto-Sync](https://github.com/brandonstrohmeyer/imu_video_sync)
- [Archinisis — Automatic Video Synchronization](https://archinisis.ch/sensors/video_synchronization.html)
- [peregin/gps-overlay-on-video — manueller Shift](https://github.com/peregin/gps-overlay-on-video)
- [Automatisierter Fahrdaten-Sync über Vibration/Lenkung (arXiv 1510.06113)](https://arxiv.org/pdf/1510.06113)
- [Best Telemetry Overlay Software 2026 — Marktüberblick](https://stintbox.app/guides/best-telemetry-software)
</content>
</invoke>
