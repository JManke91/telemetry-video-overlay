# Telemetrie-Lücken & Pausen — Recherche & Plan

> **Zweck:** Persistenter Plan für die **korrekte Behandlung von Aufnahme-Lücken**
> in der Telemetrie (Garmin Auto-Pause, manuelle Pause, GPS-Dropouts). Ergänzt die
> Interpolation (`TelemetryInterpolation.swift`) und liefert nebenbei den
> **Pause-Detektor, den der Auto-Sync (Phase 9.6) wiederverwendet**. Referenziert
> in `docs/PLAN.md` als **Phase 10**.
>
> Kontext kann nach Lesen dieses Dokuments geleert werden — Befund, Algorithmus und
> Umsetzungsschritte stehen hier.

---

## 1. Problem & Ist-Zustand

**Befund (forensisch, Fixture `evening-ride`, 2026-06-19):** Der Tacho zeigt an einer
Stelle, an der der Fahrer **nachweislich stand (0 km/h)**, **11 km/h** an, und der
Offset-Slider kann das nicht beheben (das Overlay fällt nie unter ~7 km/h).

Ursache ist **nicht** der Sync, sondern **fehlende Daten + falsche Interpolation**:

- Die GPX (Strava-Export einer **Garmin Edge 840**-Aufzeichnung) enthält **37
  Zeitlücken > 2 s**, u. a. eine **7-s-Lücke `16:55:29 → 16:55:36`** genau am
  gefilmten Stopp. Das Video begann `16:55:34` **mitten in dieser Lücke** (im
  Stand); der Garmin nahm erst `16:55:36` wieder auf, als der Fahrer losrollte.
- Das ist **Garmin Auto Pause**: laut Handbuch *„History is not recorded while the
  activity timer is stopped or paused."* → der Stillstand (0 km/h) steht **gar
  nicht** in der Datei. Der niedrigste abgeleitete Wert im Clip-Fenster ist
  **6,8 km/h**.
- Das Video läuft über den Stillstand durch. `TelemetryTrack.sample(at:offset:)`
  **interpoliert linear über die Lücke** (1,2 → 6,8 km/h) → **Geister-
  Geschwindigkeit** statt 0. Der bestehende `maxGap`-Schutz steht auf **30 s**,
  fängt die 7-s-Pause also nicht; und selbst wenn, würde er auf das **nähere
  Rand-Sample** (6,8 km/h) runden, nicht auf 0.

**Wichtig:** Die GPX-Zeitstempel sind echte UTC-Wanduhr — die Lücken brechen die
**absolute** Synchronisation **nicht** (16:55:38 Video = 16:55:38 Telemetrie).
Der Slider kann den Fehler nicht beheben, weil **kein 0-km/h-Sample existiert**, auf
das man ausrichten könnte. Es ist ein **Daten-/Rendering-Problem**, kein Sync-Fehler.

**Quellen:**
- [Edge 840 — Using Auto Pause](https://www8.garmin.com/manuals/webhelp/GUID-16B12CFE-F96E-4DE9-9F5F-8C4A5936D3B9/EN-US/GUID-C5E73CA9-B524-41D7-8D78-1114D9C35274.html)
- [gpx2video — `--telemetry-pause-detection`](https://github.com/progweb/gpx2video)
- [GpxFix — Gap-Filling 30 s–10 min](https://www.gpxfix.eu/)

---

## 2. Zwei Lücken-Typen — sauber trennen

Nicht jede Lücke ist ein Stopp. Der **Diskriminator ist der Versatz zwischen den
beiden Lücken-Rändern** (bzw. die *implizite Geschwindigkeit* `Versatz/Δt`):

| Typ | Erkennung | Realität | Korrekte Darstellung |
|---|---|---|---|
| **Pause** (Auto/manuell) | implizite Geschw. `dist(a,b)/Δt` **< ~0,8 m/s** (≈ 3 km/h) | Fahrer stand | **speed/cadence/power = 0**, Position/Distanz/Höhe/Grade **eingefroren** (Wert von `a`), **HR linear überbrückt** |
| **GPS-Dropout** | implizite Geschw. **hoch** (Tunnel/Wald, Fahrer fuhr weiter) | unbekannter Pfad | **nicht** auf 0 setzen — nähere/letzte Werte **halten** (heutiges Snap-Verhalten ok), optional als „—"/no-data markieren |

**Warum die implizite Geschwindigkeit statt einer festen Meter-Schwelle:** sie
skaliert automatisch mit der Lückenlänge (10 m in 5 s = Pause; 10 m in 0,5 s nie eine
Lücke; 2 km in 154 s = Dropout). Ohne diese Unterscheidung würde „alles auf 0" jeden
**Tunnel-/Waldabschnitt** fälschlich als Stillstand zeigen.

**Feld-Semantik bei einer Pause (NICHT „alles auf 0"):**
- ✅ **speed, cadence, power → 0** (Stillstand).
- ⛔ **distance** bleibt **eingefroren** (kumulativ — Nullen würde den „16,0 km"-
  Zähler und den Höhenprofil-Marker zurückspringen lassen).
- ⛔ **altitude** halten (575 m, nicht Meereshöhe); **grade → 0** (Stand).
- ⛔ **heartRate** linear überbrücken/halten (Herz schlägt weiter; bei langer Pause
  sinkt sie — lineare Überbrückung ist eine vertretbare Näherung).

---

## 3. Architektur — ein gemeinsamer Detektor, mehrere Konsumenten

**Single Source of Truth:** ein reiner, deterministischer Core-Detektor; die GPX/
heuristische und die FIT/explizite Quelle liefern dasselbe Interface.

**Core (`Sources/VideoOverlayCore/Sync/` o. `…/Model/`):**
- `TelemetryGaps` (o. `PauseDetector`):
  ```
  enum GapKind { case pause, dropout }
  struct Gap { var range: ClosedRange<TimeInterval>  // Track-Zeit (relativ)
               var kind: GapKind
               var before: TelemetrySample; var after: TelemetrySample }
  struct Options { var minGap: TimeInterval = 4        // ab hier „Lücke"
                   var maxPauseSpeed: Double = 0.8 }    // m/s, darunter = Pause
  static func gaps(in track: TelemetryTrack, options: Options = .init()) -> [Gap]
  ```
  - **`minGap`** robust gegen Nicht-1-Hz-Quellen: `max(minGap, k × median(Δt))`
    (z. B. `k=5`). 4 s liegt klar über 1-Hz-Abtastung, unter typischen Ampel-Stopps.
  - Schwellen sind **Defaults, empirisch an echten Clips zu justieren** — dokumentieren.

**Konsument 1 — `TelemetryTrack.sample(at:offset:)`** (behebt den sichtbaren Fehler):
- Fällt die Abfragezeit in eine **`.pause`**: **synthetisiertes Stand-Sample**
  zurückgeben (speed/cadence/power 0; Position/Distanz/Höhe/Grade = Wert von
  `before`; HR linear `before↔after`). Statt des heutigen „auf näheres Sample
  runden".
- Fällt sie in einen **`.dropout`**: näheren/letzten Wert **halten** (heutiges
  Verhalten genügt; kein erfundener Pfad).
- Den festen `maxGap = 30 s` durch den Detektor ablösen (bzw. auf ~4 s senken und
  über die Klassifikation entscheiden). **Nicht-destruktiv** — der Roh-Track bleibt
  unangetastet, die Korrektur entsteht beim Lesen → voll testbar, kein Migrations-/
  Persistenz-Effekt.

**Konsument 2 — Auto-Sync (Phase 9.6e, Kreuzkorrelation):**
- Der Signal-Builder (`MotionSignal.speed(from:)` u. a.) nutzt **denselben
  Detektor**, um an Pausen den **0-km/h-Boden wieder einzusetzen** → stellt genau
  das **Stopp→Anfahr-Event** wieder her, an dem die Korrelation lockt (das Auto-Pause
  sonst entfernt). So verstärken sich Lücken-Fix und Auto-Sync gegenseitig.
- **Abhängigkeit:** AUTOSYNC §8.4 **9.6e** (Hard-Stop-Event-Seeding) baut auf 10.1.

**`coverage(ofVideoDuration:offset:)`** bleibt korrekt — Pausen/Dropouts liegen
innerhalb des Track-Intervalls, die Abdeckung ändert sich nicht.

---

## 4. FIT bevorzugen — explizite Pausen statt Heuristik

GPX liefert nur **Lücken**, aus denen wir Pausen *erschließen*. **FIT** enthält
**explizite Timer-Events**: `event`-Messages mit `event = timer` und
`event_type = start / stop / stop_all` (Records pausieren dazwischen). Damit
**kennen** wir die Pausen-Intervalle exakt — keine Heuristik nötig. (FIT trennt zudem
*elapsed* vs. *moving time*.)

**Plan:**
- `FITTelemetryParser` um die Timer-Events erweitern → bekannte Aufnahme-Segmente /
  Pausen-Intervalle.
- `TelemetryTrack` ein **optionales** Feld geben (z. B. `recordingSegments:
  [ClosedRange<TimeInterval>]?` bzw. `knownPauses`), das der FIT-Parser füllt; bei
  GPX bleibt es `nil`.
- Der Detektor **bevorzugt** explizite FIT-Pausen und fällt nur bei `nil` auf die
  Lücken-Heuristik (§2) zurück. Gleiches Interface, besseres Signal, wenn vorhanden.
- Hinweis: **Strava-GPX-Export verwirft die Events** → nur Lücken übrig → Heuristik
  nötig. Dieselbe Fahrt als FIT wäre eindeutig.

---

## 5. Edge-Cases

- **Clip beginnt in einer Lücke** (unser Fall): Abfragezeit zwischen Vor- und
  Nach-Pausen-Sample → `.pause` → speed 0. ✔
- Lücke am **Track-Anfang/-Ende**; **mehrere aufeinanderfolgende** Lücken.
- **Kurze GPS-Aussetzer (1–2 s)** aus normalem Jitter → unter `minGap` → ignorieren.
- **Langer Dropout, der eigentlich ein Stopp war** (selten) → implizite-Geschw.-Gate
  fängt es (kleiner Versatz trotz langer Lücke = Pause).
- **HR über lange Pause:** lineare Überbrückung kann zu hoch sein (HR sinkt im Stand)
  — vertretbare Näherung, ggf. später verfeinern.

---

## 6. Phasen-Plan (→ `docs/PLAN.md` Phase 10)

**Empfohlene Reihenfolge: 10.1 → 10.2 zuerst** (behebt den sichtbaren Tacho-Fehler
und liefert den Detektor, den Auto-Sync 9.6e braucht), danach FIT (10.3); 10.4 ist
Teil von Phase 9.6.

- **10.1 Core-Pause-Detektor (rein, testbar).** `TelemetryGaps`/`PauseDetector`:
  Lücken-Erkennung (`minGap`, median-Δt-robust), Pause-vs-Dropout-Klassifikation
  (implizite Geschw. `< maxPauseSpeed`). Tests: synthetische Tracks mit Pause-Lücke
  (kleiner Versatz) und Dropout-Lücke (großer Versatz), Schwellen-Ränder,
  mehrere/aneinandergrenzende Lücken.
- **10.2 Lücken-bewusste Interpolation (`sample(at:offset:)`).** `.pause` →
  Stand-Sample (speed/cadence/power 0; Position/Distanz/Höhe/Grade gehalten; HR
  überbrückt); `.dropout` → halten. `maxGap` durch Detektor ablösen/senken.
  **Nicht-destruktiv.** Tests + Regression auf der getrimmten `evening-ride`-Fixture
  (Phase 9.6g): Clip-Beginn (im Stand) zeigt **0 km/h**.
- **10.3 FIT-Timer-Events (explizite Pausen).** `FITTelemetryParser` +
  `TelemetryTrack.recordingSegments/knownPauses`; Detektor bevorzugt sie. Tests gegen
  eine FIT-Fixture mit Pause.
- **10.4 (Querverweis) Detektor im Auto-Sync.** In Phase **9.6e** den 0-km/h-Boden an
  Pausen ins Korrelationssignal einsetzen (siehe AUTOSYNC §8.4). Kein eigener Schritt
  hier, nur die Abhängigkeit.
- **10.5 Verifikation.** Echter Clip: Tacho zeigt 0 am Stopp, Distanz/Höhenprofil
  springen nicht. (Optional: dezente „Pause"-Anzeige — vermutlich unnötig.)

---

## 7. Risiken & offene Fragen

- **Schwellen** (`minGap`, `maxPauseSpeed`) empirisch justieren — an mehreren echten
  Clips/Geräten prüfen (Garmin Auto-Pause-Schwelle ist konfigurierbar).
- **HR-Überbrückung** über lange Pausen (s. Edge-Cases).
- **GPS-Jitter im Stand**: selbst ohne Lücke kann GPS am Stand kleine Bewegung
  vortäuschen → die abgeleitete Geschw. ist nie exakt 0. Der Pause-Detektor greift
  aber nur an *Lücken*; den Rest glättet `speedSmoothingWindow`. Falls nötig später:
  „near-zero speed clamp" bei sehr kleiner Bewegung (separat, nicht hier).
- **Dropout-Darstellung**: halten vs. „—" — fürs Erste halten; UI-Entscheid offen.
