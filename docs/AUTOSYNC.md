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

**9.2 — Optical-Flow-Probe (App). ✅ Code abgeschlossen (2026-06-19).**
`VideoMotionAnalyzer` (Vision `VNTranslationalImageRegistrationRequest` über
heruntergerechnete, orientierungsbereinigte Frames; off-main, Fortschritt/Abbruch)
+ Core-`AutoSyncCoordinator` (Magnitude↔Speed, Pan↔Turn-Rate; absoluter Offset über
`MotionSignal.startTime`) + `SignalCrossCorrelator.lagCenter` (Suche um den
Zeitstempel-Startwert) + `ProjectViewModel.autoDetectSync()` (Slider-Snap). **88
Tests** grün. **Universeller Fallback steht.**
**End-to-end-Befund** gegen `evening-ride.MOV` (26 s) + `evening-ride.gpx` (2,6 h,
1 Hz): Pipeline läuft (~1 s Analyse), aber **niedrige, fensterabhängig instabile
Konfidenz** (~0,2–0,35) → für diesen kurzen Clip + grobe Telemetrie **kein
verlässlicher Lock**; der Zeitstempel bleibt der bessere Schätzer. Erwartetes
Verhalten für den „kurz/eventarm"-Fall (Risiko §7) — 9.3-Gate fängt es ab.
**Fixture** (`Tests/VideoOverlayCoreTests/Fixtures/evening-ride.MOV` ~70 MB +
`.gpx`) liegt vor, ist aber wegen der Videogröße noch **nicht** committet — Ablage
(LFS? separater Pfad?) vor dem Commit mit dem Nutzer klären.

**9.3 — UI-Integration & Abnahme. ✅ abgeschlossen & abgenommen (2026-06-19).**
„Auto-Sync"-Button in `EditorView.autoSyncControls` (linearer Fortschritt + Abbrechen),
farbiges Konfidenz-Badge. Kern = **Konfidenz-Gate**: `ProjectViewModel.autoDetectSync()`
snappt den Slider nur bei Konfidenz ≥ mittel automatisch; bei niedriger Konfidenz
**ehrliche Warnung statt blindem Lock** + „Trotzdem übernehmen" (`applyDetectedSync()`).
Helfer `canRunAutoSync`/`isDetectedApplied`. **Abnahme bestätigt:** `evening-ride`
→ niedrige Konfidenz, Gate warnt ehrlich statt zu snappen — erwartetes Verhalten.
Damit ist der MVP-Schnitt 9.1→9.2→9.3 vollständig. Offen: High-Confidence-Gegentest
auf längerem/event-reichem Clip.

**9.4 — Eingebettete Kamera-Telemetrie (Tier 1, baut auf Backlog „GoPro-GPMF").**
`EmbeddedTelemetryExtractor` (GoPro-GPMF zuerst): GPS-UTC → Tier 1, IMU-Kanal →
bessere Tier-2-Probe. Doppelnutzen: liefert auch Overlay-Daten ganz **ohne**
externe GPX/FIT.

**9.5 — GPS-Pfad-/Punkt-Matching (Tier 3).** `GPSPathMatcher`, sobald ein voller
Kamera-GPS-Track vorliegt (9.5a, aus 9.4); für das **iPhone** der
**Einzelpunkt-Anker** (9.5b, ✅ 2026-06-19): die einzelne ISO-6709-Startkoordinate
auf die GPX-Polyline projizieren → GPX-Zeit = wahre Video-Startzeit, uhren-unabhängig.
Kern: `ISO6709` + `SinglePointAnchor` (rein/testbar) → Offset-**Stimme** für die
Fusion (9.7). **Ehrliche Konfidenz**: scharfe Durchfahrt ⇒ hoch (korrigiert Drift),
Stillstand am Start ⇒ ≈0 (bestätigt nur den Zeitstempel-Prior).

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

## 8. Befund 2026-06-19 & Nachschärfungs-Plan (Phase 9.6)

> **Auslöser:** Der `evening-ride`-Auto-Sync liefert nur niedrige Konfidenz
> (~0,2–0,35) und lockt nicht. Eine **forensische Analyse der echten Fixture +
> eine zweite, tiefere Recherche** (camera-agnostisch, fünf Quellgruppen)
> zeigen: das ist **kein Telemetrie-/Signal-Mangel, sondern ein Probe- und
> Tuning-Problem**. Die folgende Diagnose ist evidenzbasiert (ffprobe + numerische
> Auswertung der GPX gegen das Korrelator-Rezept).

### 8.1 Was die Fixture wirklich ist (forensisch)

- `evening-ride.MOV` = **iPhone 16 Pro Max**, 26 s, HEVC, `creationdate`
  `2026-06-18T18:55:34+0200` (= `16:55:34Z`). Sechs `mebx`-Metadatenspuren, aber
  deren **deklarierte Keys sind nur** `video-orientation`, `cinematic-audio`,
  `detected-face`, `live-photo-info`, `scene-illuminance` — **kein** Gyro/Accel,
  **kein** GPS-Track, nur **ein** Start-GPS-Punkt (`ISO6709 +48.0735+011.4626`).
  → Bestätigt durch Recherche: **Stock-iPhone schreibt keine fortlaufende
  CoreMotion-Spur**, nur einen GPS-Anker + Aufnahmezeit. Tier 1/3 (eingebettetes
  GPS/IMU) sind für iPhone **nicht** verfügbar — Optical-Flow ist hier der einzige
  Video-Kanal.
- **Tier 0 ist für diese Fixture bereits korrekt (~1–2 s).** Zum Videozeitpunkt
  `16:55:36Z` steht die GPX bei `(48.0734, 11.4625)` — praktisch identisch mit dem
  eingebetteten Start-GPS. `autoOffset = videoStart − trackStart ≈ +2709 s` setzt
  `previewTime=0` exakt an die richtige Stelle. iPhone (NTP) + Strava/Garmin
  (GPS-UTC) → **beide Uhren genau**. Der Zeitstempel ist hier *nicht* der Ausreißer,
  sondern die richtige Antwort.
- **Das Signal ist ideal, nicht eventarm.** Im ±120-s-Suchfenster gibt es **genau
  ein** markantes Ereignis: ein Quasi-Stopp (1,2 km/h, Ampel/Kreuzung) ~5 s vor
  Clip-Beginn, gefolgt von der **Anfahr-Rampe 10→27 km/h, die der Clip einfängt**;
  drumherum konstante ~25–29 km/h. Eindeutiger geht ein Sync-Feature kaum.

→ **Schlussfolgerung:** Die niedrige Konfidenz kommt **nicht** von fehlenden Events
oder grober Telemetrie, sondern davon, dass der **Video-Probe-Kanal das Ereignis
nicht sauber abbildet** und die **Filter-/Konfidenz-Parameter für GPS-Dynamik
falsch** stehen.

### 8.2 Die drei Ursachen

1. **Falscher Video-Probe (Hauptursache).** `VNTranslationalImageRegistrationRequest`
   schätzt einen **globalen 2-DOF-Shift** — das modelliert Schwenk/Wackeln, nicht
   Vorwärtsfahrt. Vorwärtsgeschwindigkeit erzeugt **radial divergenten Fluss vom
   Focus-of-Expansion**; gegenüberliegende Vektoren heben sich im Mittel auf → die
   „Magnitude" ist für eine **Front-/POV-Kamera nahezu blind für Speed**, genau dort
   wo wir sie brauchen. (Bestätigt durch Optic-Flow-Literatur.)
2. **Falsches Frequenzband.** Das aktuelle `lowCutHz=0.1 … highCutHz=2.0` ist aus
   dem **High-Rate-IMU-Rezept** (`imu_video_sync`: 0,2–8 Hz für 200-Hz-Gyro)
   übernommen. Für **1-Hz-GPS** liegt die Nyquist-Grenze bei **0,5 Hz**; reale
   korrelierbare Dynamik (An-/Abbremsen, Kurven) liegt bei **~0,02–0,4 Hz**. Der
   0,1-Hz-Hochpass (10-s-Detrend) **entfernt gerade die Anfahr-Rampe**, das stärkste
   Feature. Numerisch belegt: am echten Speed-Signal wandert der Lag fensterabhängig.
3. **Konfidenz/Lokalisierung.** Eine monotone Rampe korreliert **breit** → schlechte
   Lag-Lokalisierung + niedriger PSR; die quadratische `peak·peak·psrGate`-Formel
   bestraft das doppelt. Es fehlen **Mehrfenster-Konsens** und ein **Varianz-Gate**
   (Konstantfahrt-Fenster erzeugen Scheinkorrelation).

### 8.3 Korrigiertes Stufenmodell

Der Zeitstempel ist **nicht** pauschal „grob" — seine Verlässlichkeit hängt an der
**Kamera-Uhr**. Tier 0 bekommt daher einen **geräteabhängigen Vertrauens-Prior**,
der zugleich das **Such-Fenster** der Kreuzkorrelation dimensioniert:

| Kamera / Bedingung | Uhr | Such-Fenster um den Zeitstempel-Prior |
|---|---|---|
| iPhone / modernes Android (Auto-Zeit) | NTP | **±2 s** (+ Sicherheits-±1 h gegen TZ/DST) |
| GoPro **mit** GPMF-GPS-Zeit (GPSU/GPS9) | GPS-UTC | auf GPMF-UTC **re-ankern**, ±2 s |
| DJI/Insta360 **app-/GPS-synchronisiert** | GPS | ±2 s |
| GoPro ohne GPS / Akku gezogen | frei laufend / Default-Jahr | **weit (Minuten)**, Default-Jahr-Sentinel erkennen → Prior verwerfen |
| Generische/billige Cam | frei laufend | weitestes Fenster / Prior unbrauchbar |

Damit wird die Kreuzkorrelation zur **Verfeinerung eines vertrauenswürdigen
Priors** (iPhone/GoPro-GPS) bzw. zum **eigentlichen Löser** (driftende RTC) — und
das ±1-h-Sonderfenster fängt Zeitzonen-/DST-Patzer ab.

### 8.4 Phase 9.6 — Nachschärfung des universellen Tier 2 (Entscheidung: zuerst)

Alles unten ist camera-agnostisch (hilft **jeder** Kamera inkl. iPhone). Core-Teile
bleiben rein/testbar; nur der Probe-Extraktor ist App-/Vision-Schicht.

- **9.6a — Optical-Flow-Probe neu (App, `VideoMotionAnalyzer`).** Wechsel von
  `VNTranslationalImageRegistrationRequest` auf **`VNGenerateOpticalFlowRequest`**
  (dichter Fluss, `computationAccuracy = .low/.medium`, ~320×180, ~2–5 Hz,
  `VNSequenceRequestHandler`, `CVPixelBufferPool` wiederverwenden). Daraus zwei
  **mount-/roll-invariante** Skalare je Frame-Paar:
  - **Speed-Proxy** = **getrimmtes Mittel / Median der Fluss-Magnitude** (robust
    gegen bewegte Objekte/Wackeln; Skala/Tiefe egal, da z-normiert).
  - **Turn-Rate-Proxy** = **Rotations-/Curl-Komponente** des Flussfeldes (bzw.
    mittlerer horizontaler Fluss) — Kameragier erzeugt nahezu uniformen Querfluss,
    die Vorwärtsanteile sind antisymmetrisch und mitteln sich weg. **Kurven pinnen
    den Offset meist schärfer als Speed** → beide Kanäle behalten.
- **9.6b — Filter & Resampling für GPS-Dynamik (`SignalCrossCorrelator.Options`).**
  Defaults für den GPS-Fall: **Resample 4–10 Hz**, **Bandpass ~0,02–0,4 Hz**
  (Hochpass entfernt DC/GPS-Drift, Tiefpass bleibt unter Nyquist und erhält
  An-/Abbremsen + Kurven). Empirisch an echten Clips justieren; das alte 0,1–2,0-Hz
  bleibt nur für (späteres) High-Rate-IMU sinnvoll.
- **9.6c — Robustheit: Mehrfenster-Konsens + Gates (Core).** ✅ umgesetzt
  (2026-06-19, `SignalCrossCorrelator.estimateConsensus`). Mehrere Fenster
  (`[20,30,45,60] s`, Schritt 10 s, nur `5 s < w < 0,9·Dauer`; keine gültig →
  ein Voll-Probe-Fenster), je Fenster ein Lag + Score; Kombination per
  **score-gewichtetem Median** (eine Fehlleitung wird überstimmt). **Varianz-Gate:**
  Fenster mit Streuung `< 0,1 · Streuung der vollen Probe` (Konstantfahrt, z-Norm
  degeneriert) verwerfen. **Joint-Gate:** akzeptiere nur bei `peak ≥ 0,4` **und**
  Lag-Streuung über Fenster `≤ 0,2 s`.
  - **Korrektur ggü. der ursprünglichen Skizze (gemessen):** das geplante `PSR ≥ 3`
    ist **gestrichen**. An sauberem vs. Rausch-Signal (je 33 Fenster) zeigt sich:
    Lock → Peak 0,99 / PSR 2,3 / Streuung-MAD 0,02 s; Rauschen → Peak 0,76 /
    PSR **3,2** / MAD **50 s**. Der 9.6b-Schmalband-Bandpass **invertiert die PSR**
    (Rauschen erreicht über das breite Lag-Fenster eine *höhere* PSR als ein Lock),
    macht sie also als Gate untauglich. Der reale Diskriminator ist die
    **Lag-Streuung**, gemessen als **gewichtete MAD** (statt σ → robust gegen die
    Ausreißer-Fenster, die der Median ohnehin überstimmt). PSR bleibt im `Consensus`
    für die 9.6d-Konfidenz erhalten.
- **9.6d — Konfidenz neu (Core).** An `imu_video_sync` orientiert:
  `score = 0,4·clip(peak) + 0,4·clip(PSR/3) + 0,2·clip(1 − stab/0,3)` mit
  `stab` = Lag-Streuung über Fenster. Labels ≥0,75 hoch / ≥0,55 mittel.
- **9.6e — Stop→Los-Event-Aligner (Core). ✅ (2026-06-19)** `StopGoEventAligner`
  (rein/testbar, +9 Tests): den **visuellen Bewegungsbeginn** (Flow-Magnitude
  überschreitet eine `rest→peak`-Schwelle nach einem Ruhe-Plateau, Rampen-Bestätigung
  gegen Rausch-Peaks) gegen das **GPS-Departure** (Speed-Nulldurchgang **oder**
  Auto-Pause-Lücken-Ende aus `TelemetryGaps`) matchen. Liefert **Offset *und*
  Konfidenz** (Plateau- · Rampen-Schärfe · Departure-`span` · Eindeutigkeit) —
  **eigenständiger Schätzer/Fusions-Stimme**, nicht bloß ein Korrelations-Seed. Genau
  der `evening-ride`-Fall (Quasi-Stopp am Clip-Anfang). Der Praxis-Nachlauf (GPS-Speed
  hinkt dem Video 2–3 s nach) ist als `gpsSpeedLag`-Option modelliert (Default `0`;
  die Hysterese-Unschärfe trägt `span` → ehrlich niedrigere Konfidenz im Pausen-Fall).
- **9.6f — Tier-0-Prior & Suchfenster (Core/App).** `VideoSync`/Coordinator: das
  Such-Fenster aus der Tabelle §8.3 ableiten (Kamera-Modell aus den Metadaten),
  zusätzlich ±1 h testen. Tier 0 als vertrauenswürdige Basis surface­n, nicht als
  bloßen „Fallback".
- **9.6g — Fixture & Test.** `evening-ride` auf **~30 s + GPX-Fenster trimmen,
  downscalen (~320×180), committen** (<5 MB) → deterministischer Regressionstest des
  **echten** Probes (High-Confidence-Lock erwartet). Synthetische Core-Tests bleiben.
- **Immer-Anker (UX):** manueller Einzelpunkt-Abgleich (Frame an Landmarke ↔
  GPS-Zeit) als Eskalation — das machen praktisch alle kommerziellen Tools so.

**Realitäts-Check aus der Recherche:** *Kein* kommerzielles Tool macht echten
sub-Sekunden-Auto-Sync aus **externem** GPS — Telemetry Overlay/VIRB/DashWare etc.
synchronisieren per Zeitstempel und lassen sonst manuell justieren. Unser
Optical-Flow-↔-GPS-Ansatz ist **ambitionierter als der Markt** — die Latte ist also
„zuverlässig genug, dass der Slider selten nötig ist", nicht „besser als ein
nicht existierender Standard".

### 8.5 Phase 9.4 — Eingebettete Telemetrie (Gold-Standard, Entscheidung: danach)

Für Kameras **mit** eingebetteter Telemetrie (GoPro HERO5+, Sony, Insta360,
DJI-Action/FPV …) ist die **gleiche-Uhr-Telemetrie** der zuverlässigste Pfad.
**Entscheidung:** **`AdrianEddy/telemetry-parser` (Rust) als gebündeltes CLI**
(`gyro2bb`/`gopro-gps`) ausliefern (breiteste Formatabdeckung sofort) — als
**notarisierter Helfer im Bundle**, via IPC angesprochen. GoPro-GPMF (`gpmd`-Spur:
GYRO/ACCL ~200 Hz, GPS5/GPS9, GPSU-UTC) liefert dann sowohl **Tier-1-GPS-UTC** als
auch ein **hochfrequentes IMU-Signal** als bessere Tier-2-Probe — und nebenbei
Overlay-Daten ohne externe GPX/FIT. **iPhone bleibt außen vor** (keine eingebettete
Bewegung) → dort trägt Phase 9.6. DJI-**Drohnen** liefern `.SRT` statt IMU-Spur;
Insta360-Gyro liegt im `.insv` (nicht `.LRV`).

### 8.6 Befund: Zeitstempel-Offset = Geräte-Uhren-Drift (evening-ride, 2026-06-19)

**Symptom (Nutzer-Report):** Der automatisch bestimmte Versatz lag bei **+2709,0 s**;
ein manuell nachgezogener **+2701,5 s** synchronisierte Video und Telemetrie sichtbar
besser (am bewegten Abschnitt: Video­zeit 13 s → Track 2714,5 s → 15 km/h, deckt sich
mit der Tacho-Anzeige). Der Auto-Wert war also **~7,5 s zu spät**.

**Ursache: Uhren-Drift zwischen den Geräten — NICHT die Aufnahme-Pause.** Forensik an
`Tests/.../Fixtures/evening-ride.MOV` + `evening-ride.gpx`:

- Der Zeitstempel-Offset ist **reine Absolut-Uhren-Arithmetik**, ohne jeden Bezug auf
  Samples, Lücken oder Pausen:
  `autoOffset = creationDate(Video) − startDate(Track) = 16:55:34Z (iPhone) − 16:10:25Z
  (erster GPS-Punkt) = exakt 2709,0 s`.
- **Die Pause kann den Offset nicht verursachen.** GPX-Zeitstempel sind **absolut, nicht
  kumulativ**: der Parser speichert `sample.time = punktDatum − startDate`, die 7-s-Auto-
  Pause-Lücke (`2704…2711 s`) bleibt also als **7-s-Lücke** auf der Zeitachse erhalten
  (das Sample nach der Lücke liegt bei t=2711, nicht 2704) — **keine Stauchung**. Nur
  wenn man (fälschlich) verstrichene/kumulative Zeit nutzte, würden Post-Lücken-Samples
  um 7 s verrutschen — tun sie aber nicht. Dass die Lücke (~7 s) ≈ dem Offset-Fehler
  (~7,5 s) ist, ist **Zufall**.
- **Physik-Beweis für Uhren-Drift:** Ein Videoframe kann nicht *vor* Aufnahmebeginn
  existieren. Der korrekte Offset (+2701,5) legt Frame 0 auf GPS-Zeit **16:55:26,5Z** —
  also **7,5 s vor** dem iPhone-eigenen Aufnahme-Zeitstempel (16:55:34). Das ist nur
  konsistent, wenn die **iPhone-Uhr ~7,5 s vor** der Garmin-GPS-UTC-Uhr lief.
- **Konsequenz:** Aus Zeitstempeln allein ist dieser Rest **nicht** korrigierbar (die
  Drift ist unbekannt). Genau dafür existiert der inhaltsbasierte Tier 2.

**Inhaltsbasierter Auto-Sync gemessen (gleicher Clip, voller Pipeline-Lauf):** beide
Probe-Kanäle liegen **50–110 s daneben** bei **niedriger** Konfidenz —
Magnitude → 2819,9 (conf 0,22), Pan → 2653,5 (conf 0,40), je nur **1 Fenster**
(26-s-Clip ⇒ Einzelfenster-Fallback). Ein **26-s-Clip gegen einen 2,7-h-Track** trägt zu
wenig markante Bewegung; die breite Lag-Suche trifft Nebenmaxima. Die App verhält sich
korrekt: niedrige Konfidenz ⇒ kein Auto-Snap, der Zeitstempel-Prior bleibt stehen. Auch
**Hard-Stop-Seeding (9.6e) ist hier wackelig**: Garmin-Auto-Pause-Hysterese ⇒ die
GPX-Lücke deckt sich nicht sauber mit dem *visuellen* Stopp (Stopp-Alignment landet eher
~2707 als ~2701,5).

**Fazit / Optionen (Stand offen, Entscheidung beim Nutzer):** Dieser Fall — kurzer Clip
+ externes GPS + ~7,5 s Uhren-Drift — ist der harte, den auch kommerzielle Tools dem
**manuellen Slider** überlassen. Echte Verbesserungen: **(1)** eingebettete Telemetrie
(9.4, gleiche Uhr → keine Drift); **(2)** Ein-Klick-**Stopp-Anker** (Nutzer markiert den
Stopp-Frame → Offset schnappt auf die nächste Telemetrie-Pause; deterministisch,
uhren-unabhängig); **(3)** automatisches 9.6e (laut Messung hier unsicher).

> **Breadcrumb / Korrektur zu §8.5:** Die dortige Annahme „iPhone bleibt außen vor
> (keine eingebettete Bewegung)" stimmt **so nicht**: die iPhone-16-Pro-Max-Fixture
> enthält **6 `mebx`-Timed-Metadata-Spuren** (Core Media Metadata, auf der Video-Uhr).
> Inhalt noch **nicht verifiziert** (Orientierung/Stabilisierung/Gesichter? evtl.
> kontinuierliche Kamera-Attitude/Gyro?). Falls eine Spur **kontinuierliche
> Bewegungsdaten** trägt, wäre das ein sauberes, uhren-gleiches Sync-Signal (Gyro-
> Gierrate ↔ GPX-Turn-Rate) — potenziell der robuste Pfad auch für iPhone-Clips. Vor
> 9.4 also die `mebx`-Identifier/Inhalte prüfen (AVAsset-Metadata-Spuren auslesen).

---

## 9. Quellen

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

**Zweite Recherche 2026-06-19 (camera-agnostisch):**
- [AdrianEddy/telemetry-parser — IMU/GPS aus GoPro/Sony/Insta360/DJI u. a.](https://github.com/AdrianEddy/telemetry-parser)
- [Gyroflow — unterstützte Kameras / Gyro-Parsing](https://docs.gyroflow.xyz/app/technical-details/parsing-gyro-data)
- [Apple Vision — `VNGenerateOpticalFlowRequest`](https://developer.apple.com/documentation/vision/vngenerateopticalflowrequest)
- [WWDC2020 — Detect Body and Hand Pose / Vision Optical Flow](https://developer.apple.com/videos/play/wwdc2020/10673/)
- [Optic Flow & Focus-of-Expansion (Scholarpedia)](http://www.scholarpedia.org/article/Optic_flow)
- [QuickTime Location Metadata (Apple)](https://developer.apple.com/documentation/quicktime-file-format/location_metadata)
- [Geolocation-Metadaten in iOS/Android-Videos](https://blog.addpipe.com/geolocation-metadata-ios-android-video-files/)
- [GoPro GPS-Sync / Zeitstempel-Verhalten (GoPro Labs)](https://gopro.github.io/labs/control/gpssync/)
- [Android Network Time Detection](https://source.android.com/docs/core/connect/time/network-time-detection)
- [Nyquist / Sampling (NI)](https://www.ni.com/en/shop/data-acquisition/measurement-fundamentals/analog-fundamentals/acquiring-an-analog-signal--bandwidth--nyquist-sampling-theorem-.html)
</content>
</invoke>
