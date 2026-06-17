# Prompt für Claude Design — Telemetrie-Overlay (zum Kopieren)

> Den folgenden Block 1:1 an Claude Design übergeben. Er ist bewusst self-contained.
> Wichtig: Output sollen **SwiftUI-Views** sein, die an das unten definierte Datenmodell
> binden — so kann der App-Code sie direkt übernehmen.

---

Du gestaltest das **Telemetrie-Daten-Overlay (HUD)** für eine native macOS-App, die
Action-Cam-Videos vom Rennrad-/Mountainbike-Fahren mit synchronisierten Fahrdaten
versieht (Stil: Telemetry Overlay / RaceRender, aber moderner und cleaner). Das Overlay
wird über laufendes Video gerendert und muss jederzeit gut lesbar bleiben.

## Aufgabe
Entwirf **2–3 umschaltbare Overlay-Presets/Themes** und liefere sie als **SwiftUI-Views**,
die einen `TelemetrySample` als Input bekommen. Jedes Preset komponiert die unten
genannten Komponenten zu einem stimmigen HUD an den Bildschirmrändern (Mitte frei lassen).

## Datenmodell (so binden, Werte sind optional → "—" anzeigen wenn nil)
```swift
struct TelemetrySample {
    var time: TimeInterval
    var coordinate: CLLocationCoordinate2D?   // für Mini-Karte
    var altitude: Double?     // Meter
    var speed: Double?        // m/s  (Anzeige in km/h)
    var distance: Double?     // Meter (Anzeige in km)
    var grade: Double?        // Prozent Steigung
    var heartRate: Double?    // bpm
    var power: Double?        // Watt
    var cadence: Double?      // rpm
}
```
Zusätzlich bekommt das Höhenprofil/die Karte den **gesamten Track** (Array von Samples)
plus den **aktuellen Fortschritt** (0…1) für den mitlaufenden Marker.

## Benötigte Komponenten
1. **Speed-Gauge** — Geschwindigkeit in km/h, prominentestes Element (Tacho-Optik oder
   großes Ziffern-Display mit Skala/Bogen). Flüssig, sportlich.
2. **Distanz & Höhe** — kompaktes Panel: zurückgelegte km + aktuelle Höhe (m).
3. **Steigung + Höhenprofil** — aktuelle Steigung in %, plus ein mitlaufendes
   Höhenprofil-Diagramm (Area-Chart) mit Positionsmarker für die aktuelle Stelle.
4. **Leistungsdaten** — Herzfrequenz (bpm), Power (W), Trittfrequenz (rpm),
   z.B. als Icon+Wert-Reihe.
5. **Mini-Karte** — eingeblendete Karte/Track-Linie mit mitlaufendem Positionspunkt
   (für Design genügt ein stilisierter Track aus dem Koordinaten-Array; keine echte
   Map-Kachel nötig).

## Gestaltungs-Anforderungen
- **Lesbarkeit über beliebigem Video-Hintergrund:** halbtransparente Panels / Blur,
  weiche Schatten, ggf. dünne Outlines/Glow an Text. Kein reiner Text ohne Hintergrund.
- **Anordnung:** Elemente an Ecken/Rändern, Bildmitte frei. Pro Preset ein klares Layout.
- **Auflösungsunabhängig:** sauber bei 1080p **und** 4K (relative Größen, keine fixen Pixel,
  Layout über `GeometryReader`/Skalierungsfaktor).
- **Stil-Richtungen für die Presets** (gern interpretieren/variieren):
  - „Clean Minimal" — viel Negativraum, dünne Linien, neutrale Farben, dezent.
  - „Sport Dynamic" — kräftige Akzentfarbe, Tacho-Gauges, energetisch.
  - „Data Dense" — kompakt, viele Felder gleichzeitig, technischer Look.
- Animierte/interpolierte Werte berücksichtigen (Nadeln/Bars dürfen smooth laufen).
- Einheiten klar beschriften (km/h, km, m, %, bpm, W, rpm).

## Deliverables
- SwiftUI-View je Komponente (parametrisiert durch `TelemetrySample` bzw. Track+Progress).
- Eine Container-View je Preset, die die Komponenten anordnet.
- Ein Enum/Schalter zum Wechseln zwischen den Presets.
- Vorschau mit realistischen Beispielwerten (z.B. 34 km/h, 12.4 km, 540 m, 6.2 %,
  148 bpm, 240 W, 88 rpm) auf dunklem und hellem Hintergrund.
- Farben/Spacing/Typo als wiederverwendbare Konstanten (Theme-Struct).
```
```
Halte den Code idiomatisch SwiftUI (macOS 14+), ohne externe Abhängigkeiten.
