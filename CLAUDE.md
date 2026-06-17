# CLAUDE.md — VideoOverlay (Arbeitstitel)

Native **macOS-App** (Swift / SwiftUI + AVFoundation/Metal), die Action-Cam-Videos
mit synchronisierten Telemetrie-Overlays (Geschwindigkeit, Distanz, Höhe, Steigung,
Herzfrequenz, Power, Trittfrequenz, Mini-Karte) versieht und exportiert.

## WICHTIG für jede Sitzung

1. **Lies zuerst `docs/PLAN.md`.** Dort steht der vollständige Entwicklungsplan mit
   Phasen und Checkboxen. Er ist die Single Source of Truth für den Fortschritt.
2. **Halte `docs/PLAN.md` aktuell.** Nach jedem abgeschlossenen Schritt:
   - Checkbox von `[ ]` auf `[x]` setzen.
   - Unter "Aktueller Stand / Nächster Schritt" notieren, wo es weitergeht.
   - Bei Architektur-Entscheidungen kurze Notiz unter "Entscheidungslog".
   So kann der Kontext zwischendurch geleert und nahtlos weitergearbeitet werden.
3. Das Overlay-Design kommt aus **Claude Design** (siehe `docs/DESIGN_BRIEF.md`).
   Designoutput = SwiftUI-Views, die per `ImageRenderer` pro Frame rasterisiert werden.

## Architektur-Kurzfassung

- **Sprache/UI:** Swift 5.9+, SwiftUI, Ziel macOS 14+.
- **Video:** AVFoundation (`AVAsset`, `AVPlayer` für Preview, `AVAssetWriter` +
  custom `AVVideoCompositing` für Export, VideoToolbox-Hardware-Encoding).
- **Overlay-Rendering:** SwiftUI-View parametrisiert durch `TelemetrySample` →
  Live-Overlay im Preview, `ImageRenderer` → CVPixelBuffer beim Export.
- **Parsing:** GPX via `CoreGPX`, FIT via `FitDataProtocol` (oder Garmin FIT SDK).
- **Sync:** Video-`creationDate` ↔ Telemetrie-Startzeit, plus manueller Offset-Slider.
- **Pattern:** MVVM, klare Trennung Import / Parse / Sync / Render / Export.

## Konventionen

- Swift Concurrency (`async/await`, Actors) für Parsing & Export.
- Keine Force-Unwraps in Produktionspfaden; Fehler als `throws` + typed errors.
- Tests für Parser & Interpolation (deterministisch, ohne UI).
- Build/Run via Xcode-Projekt bzw. Swift Package (siehe PLAN Phase 0).
