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

## Build, Run & Release (Phase 7)

**Hybrides Setup:** `Package.swift` ist die Quelle für `VideoOverlayCore` + Tests
(CLI/CI). Das auslieferbare macOS-App-Bundle baut ein **Xcode-Projekt, das via
XcodeGen aus `project.yml` generiert** wird. Das `VideoOverlay.xcodeproj` ist
**git-ignored** (jederzeit reproduzierbar) — nie committen.

- **Lokal in Xcode bauen:** `./scripts/gen-project.sh` (= `xcodegen generate`) →
  `open VideoOverlay.xcodeproj` → Scheme **`VideoOverlay`** (App; `VideoOverlayCore`
  ist nur die Library) → ⌘R. Lokaler Run nutzt Ad-hoc-Signierung („Sign to Run
  Locally"), **kein Zertifikat nötig**.
- **WICHTIG — nie** Build-Settings direkt im `.xcodeproj` ändern (wird überschrieben):
  alle Projekt-Änderungen in **`project.yml`** machen, dann `gen-project.sh` neu laufen.
  **Nach dem Anlegen neuer Quelldateien** unter `Sources/VideoOverlayApp/` einmal
  `gen-project.sh` ausführen, damit Xcode sie sieht.
- **Info.plist & Entitlements** (`App/Info.plist`, `App/VideoOverlay.entitlements`)
  werden über Build-Settings nur **referenziert**, **nicht** von XcodeGen generiert —
  ein `info:`/`entitlements:`-Block in `project.yml` würde die UTType-/DocType-
  Deklarationen überschreiben.
- **Tests** weiterhin nur per CLI: `swift test`. Schneller App-Lauf ohne Xcode:
  `swift run VideoOverlayApp` (Produktname ≠ Xcode-Target, sonst Namenskollision).
- **Release (Developer ID + Notarisierung):** `./scripts/build-release.sh`
  (archive → export → notarytool → stapler). Zertifikat/Notar-Profil sind eingerichtet;
  Schritt-für-Schritt + Zweit-Mac-Abnahme in **`docs/RELEASE.md`**. Bundle-ID
  `de.julianmanke.videooverlay`, Projekt-UTType `de.julianmanke.videooverlay.project`.
  Kein App-Sandbox (Direktvertrieb) → `ProjectFile` nutzt normale Bookmarks.
- **Telemetrie-Helfer (Phase 9.4):** das Rust-CLI `tools/telemetry-extractor/`
  (eingebettete Kamera-Telemetrie via `telemetry-parser`, IPC) ist **kein** Teil des
  Xcode-/SwiftPM-Builds. Braucht **Rust** (`rustup`). Lokal/Dev bauen:
  `./scripts/build-telemetry-helper.sh` → `tools/telemetry-extractor/dist/` (Dev-Pfad
  findet der `EmbeddedTelemetryExtractor`-Locator automatisch). `build-release.sh`
  baut/signiert/bettet ihn in `Contents/Helpers` ein. `target/`+`dist/` git-ignored,
  `Cargo.lock` committet.
