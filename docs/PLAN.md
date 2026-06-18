# Entwicklungsplan — VideoOverlay

Native macOS-App: Action-Cam-Video + Telemetrie (GPX/FIT) → synchronisiertes
Daten-Overlay → Export.

> **Pflege-Hinweis:** Diese Datei wird während der Umsetzung laufend aktualisiert.
> Checkboxen abhaken, "Aktueller Stand" pflegen, Entscheidungen loggen.

---

## Aktueller Stand / Nächster Schritt

- **Stand (2026-06-18, Phase 9.1 Code abgeschlossen):** Der uhren-unabhängige
  Kreuzkorrelations-Kern steht (Core, voll testbar). `swift build` +
  `swift test` grün (**79 Tests**, +22 ggü. 8.4). Neue Dateien unter
  `Sources/VideoOverlayCore/Sync/`:
  1. **`MotionSignal.swift`** — 1-D-Bewegungssignal `[(t, value)]` mit relativer,
     auf den ersten gültigen Punkt 0-normierter Zeitachse. Builder aus
     `TelemetryTrack`: `speed` (m/s direkt), `acceleration` (|dv/dt|),
     `turnRate` (|dΨ/dt| aus GPS-Headings via `bearing`/`angularDifference`).
     `nil`-Werte werden übersprungen; zu wenige Daten → leeres Signal.
  2. **`SignalCrossCorrelator.swift`** — rein/`Foundation`-only:
     Resampling beider Signale auf ein gemeinsames `fs`-Hz-Gitter (Default 10 Hz)
     → Bandpass als Differenz zweier gleitender Mittel (Detrend + Glättung,
     0,1–2 Hz, **ohne FFT**) → z-Norm → normalisierte Kreuzkorrelation über
     `±maxLag` (Default 120 s) → parabolische Sub-Sample-Verfeinerung → Konfidenz.
     Konvention: `referenzZeit = probeZeit + offset` (= `telemetrieZeit =
     videoTime + offset`). **Konfidenz** = `peak² · min(1, psr/3)` — die Peak-Höhe
     treibt (Match-Güte z-normierter Signale), die **PSR straft nur kleine Werte**
     (mehrdeutige/periodische Peaks); ein *hoher* PSR taugt nicht als Gütesignal,
     weil das Lag-Maximum auch bei Rauschen mehrere σ über den Nebenmaxima liegt.
  3. **`VideoSync`** erweitert: `detectedOffset`/`confidence`/`source`
     (`Source`-Enum: `timestamp`/`gpsUTC`/`crossCorrelation`/`gpsPath`) +
     `ConfidenceLevel`-Label. `totalOffset` = `(detectedOffset ?? autoOffset) +
     manualOffset` (rückwärtskompatibel: ohne Detektion unverändert).
  - **Test-Einsicht:** Sinus-Summen sind quasi-periodisch → mehrdeutige
    Korrelations-Peaks (Aliasing). Die Tests nutzen daher **aperiodische**
    Gauß-Glocken-Signale (kontinuierlich auswertbar, eindeutiger Peak), wie reale
    Beschleunigungs-/Kurven-Events.
- **Nächster Schritt:** **Phase 9.2** — `VideoMotionAnalyzer` (App, Vision/Frame-
  Diff, Optical-Flow-Probe, off-main mit Fortschritt/Abbruch). **Fixture liegt vor**
  (Nutzer, 2026-06-18): `Tests/VideoOverlayCoreTests/Fixtures/evening-ride.MOV`
  (~70 MB) + zugehörige `evening-ride.gpx` (dieselbe Ausfahrt) für den
  End-to-end-Test. **Noch nicht committet** (Video-Größe → Ablage-/LFS-Frage mit
  dem Nutzer klären, bevor es ins Repo geht); 9.1 wurde ohne die Fixtures committet.

- **Stand (2026-06-18, Phase 8.4 abgeschlossen & abgenommen):** Politur der
  Customization-UX steht, manueller Test bestanden — **Phase 8.3 und 8.4 beide
  abgenommen, damit Phase 8 (Anpassbare Overlays) vollständig.** `swift build` +
  `swift test` grün (**57 Tests**, App-Schicht/UI).
  1. **Preset = Vorlage mit Bestätigung** (offene Entscheidung (a) entschieden):
     der stille Reset beim Preset-Wechsel (`selectedPreset.didSet`) ist entfernt;
     `applyPreset(_:)` verwirft Anpassungen nur noch explizit. Der Editor-Picker
     fragt per `confirmationDialog` nach, sobald `isCustomized`.
  2. **Granulares Zurücksetzen**: Menü „Auf Preset zurücksetzen …" mit Nur-Stil /
     Nur-Layout / Einzelmodul / Alles (`resetStyle`/`resetLayout`/`resetModule`/
     `resetAll` im ViewModel; Layout-/Alles-Reset re-seedet im Editiermodus).
  3. **Editiermodus-Onboarding**: `LayoutEditHint`-Banner (einmalig, `@AppStorage`)
     über den Transport-Controls beim Betreten des Layout-Modus.
- **Nächster Schritt:** **Phase 9** — robuste Auto-Synchronisation (zweiter
  Sync-Mechanismus), voller Plan in `docs/AUTOSYNC.md`. MVP-Schnitt 9.1→9.2→9.3
  (Kreuzkorrelations-Kern → Optical-Flow-Probe → UI). 9.2/9.3 brauchen ein echtes
  Fixture-Video + GPX/FIT vom Nutzer.

- **Stand (2026-06-18, Phase 8.3 Code abgeschlossen):** Einheiten (km/h↔mph,
  km↔mi, m↔ft) + frei wählbares Tacho-Maximum stehen. `swift build` +
  `swift test` grün (**57 Tests**, +5 ggü. 8.2b). **Phase 8.2b zwischenzeitlich
  abgenommen** (Nutzer, 2026-06-18) → vollständig abgeschlossen.
  1. **Core-Umrechnung** (`UnitSystem+Convert.swift`): reine SI→Anzeige-Mathematik
     + Einheiten-Labels (Foundation-only, deterministisch testbar). Telemetrie
     bleibt intern SI; nur die Anzeige rechnet um.
  2. **App-Formatter** (`TelemetryFormat`): `speedValue`/`distanceValue`/
     `distanceOfTotal`/`altitudeValue` nehmen `units:` und delegieren an Core.
     **Import-Tabelle bleibt bewusst metrisch** (Roh-Daten; offene Entscheidung (b)
     so geschnitten).
  3. **HUD einheiten-aware:** `HUDOverlay` reicht `customization.unitSystem` +
     `speedMaxKMH` an alle Module durch. `SpeedGauge` zeigt Wert + Label im
     gewählten System und nutzt das Tacho-Max (statt fix 60); der Füllanteil ist
     einheiten-unabhängig (km/h-Verhältnis) → Bogen/Ticks/Nadel stimmen auch mph.
     `DistancePanel`/`AltitudeProfilePanel`/`MetricsGrid` ebenso.
  4. **Inspector** (neue Sektion „Werte"): Einheiten-Picker + Tacho-Max-Stepper
     (20…300 km/h, Schritt 10; **kanonisch km/h** beschriftet — mph-Skala wird
     proportional gerechnet, kein Round-Trip-Drift im gespeicherten Wert).
  - **Offen:** **Abnahme (manueller Test)** — Einheiten live in Preview **und**
    Export; Tacho-Skala passt sich an.
- **Nächster Schritt:** **Phase 8.3-Abnahme** durch den Nutzer, danach **Phase 8.4**
  (Politur: Preset↔Customization-UX, granularer Reset, Editiermodus-Onboarding).

- **Stand (2026-06-18, Phase 8.2b Code abgeschlossen):** Interaktiver
  Layout-Editor steht. `swift build` + `swift test` grün (**52 Tests**, +2 ggü.
  8.2a).
  1. **Editiermodus (Toolbar-Toggle „square.dashed"):** Neue `LayoutEditLayer`
     liegt im selben `ZStack` wie das `HUDOverlay` (identische Geometrie, eigener
     `coordinateSpace`-Name) und zeigt pro **sichtbarem + verfügbarem** Modul ein
     Capsule-Handle (Icon + Name) an dessen normiertem Mittelpunkt. Das HUD bleibt
     `allowsHitTesting(false)`; nur diese Ebene nimmt Drags an, und nur im Modus.
  2. **Drag → Position:** `DragGesture(minimumDistance: 0)` schreibt
     `value.location / geo.size` (geklemmt 0…1) nach `customization.modules[i].
     position` — gleiches Koordinatensystem wie das HUD → live WYSIWYG, Tap (0 px)
     wählt nur aus. **Seeding beim Betreten des Editiermodus** (`seedModulesIfNeeded`):
     leere `modules` werden aus der aktiven Preset-Vorlage (orientierungsabhängig)
     materialisiert; Preset-Wechsel im Modus re-seedet sofort (sonst verschwinden
     die Handles).
  3. **Inspector erweitert** (`OverlayInspector`): Sektion **Layout** (Toggle
     „Felder im Video positionieren", spiegelt den Toolbar-Modus) + Sektion
     **Module** (alle 7 `OverlayModule` mit Checkbox-Sichtbarkeit, „scope"-Button
     = auswählen & in den Modus springen; nie geführte Felder via
     `MetricAvailability` ausgegraut) + **Größe je Modul** (Slider 50…200 % für das
     gewählte Modul). „Auf Preset zurücksetzen" leert `customization` und re-seedet
     im Modus.
  4. **ViewModel-Helfer:** `seedModulesIfNeeded`/`effectiveModules`/
     `isModuleVisible`/`moduleScale`/`setModuleVisible`/`setModuleScale` (alle
     orientierungs-parametrisiert). Sichtbarkeit-Einschalten eines im Preset nicht
     vorhandenen Moduls (z. B. `speed` bei „Data Dense") fügt es an seiner
     Vorlagen-Position bzw. mittig hinzu. **Core-Tests** +2: Z-Order/Positionen
     Codable-stabil; Einzel-Update isoliert.
  - **Offen:** **Abnahme (manueller Test)** noch ausstehend — danach 8.2b
    vollständig. Bekannte Kleinigkeit: Drag setzt den Modul-Mittelpunkt auf die
    Cursor-Position (kein Greifpunkt-Offset) → minimaler Sprung beim Anfassen am
    Handle-Rand; bewusst so (Plan: `location/size`).
- **Nächster Schritt:** **Phase 8.2b-Abnahme** durch den Nutzer (frei ziehbar,
  Export deckungsgleich, Größe/Sichtbarkeit pro Modul, `.voproj` speichert
  Positionen, Quer/Hoch plausibel). Danach **Phase 8.3** (Einheiten + Tacho-Max).
- **Stand (2026-06-18, Phase 8.2a Code abgeschlossen):** Layout ist jetzt
  **daten-getrieben**. `swift build` + `swift test` grün (**50 Tests**, unverändert).
  1. **`HUDOverlay` rendert aus einer Modul-Liste** statt aus drei hart codierten
     Eck-Containern: `ForEach` über `modules` (Z-Order = Array-Reihenfolge),
     jedes sichtbare/verfügbare Modul an `.position(x: p.x·B, y: p.y·H)`, Größe
     `baseScale · globalScale · modulScale`. Dispatcher `moduleView(_:isPortrait:
     theme:scale:)` hält die preset-/orientierungsabhängige Chrome (Glas-Panel vs.
     `hudTextShadow`) + Größen an einer Stelle. Container `CleanMinimalHUD`/
     `SportDynamicHUD`/`DataDenseHUD` **entfernt**; `denseGrid` → eigenständiges
     `MetricsGrid` (Modul `metricsGrid`). `MetricAvailability.has(_:)` gatet pro Modul.
  2. **`HUDPreset.defaultCustomization(isPortrait:)`** liefert die Preset-Vorlage:
     normierte Mittelpunkte je Preset × Orientierung (aus den bisherigen Eck-/
     Padding-Layouts geschätzt). `HUDOverlay` fällt darauf zurück, solange
     `customization.modules` leer ist — `ProjectViewModel` seedet weiterhin
     `.default` (leere `modules`), Stil-Overrides wirken wie gehabt. Persistenz/
     ViewModel **unberührt** (8.2b füllt `modules` erst beim ersten Drag).
- **Phase 8.2a abgenommen (2026-06-18):** Sicht-Abgleich bestanden (alle 3 Presets,
  Quer + Hoch). **Vollständig abgeschlossen.**
- **Nächster Schritt:** **Phase 8.2b** (Interaktion) — Editiermodus (Toolbar-Toggle)
  mit Drag-Handles über dem `HUDOverlay` (das `allowsHitTesting(false)` hat),
  `DragGesture` → `customization.modules[i].position` (normiert, geklemmt 0…1),
  Modul-Auswahl + Pro-Modul-Inspector (Sichtbarkeit, Größe). **Beim ersten Drag
  `customization.modules` aus der aktiven Preset-Vorlage seeden** (heute noch leer →
  Fallback). Core-Tests: Template-Erzeugung deterministisch, Positionen Codable-stabil.
- **Stand (2026-06-18, Phase 8.1 Code abgeschlossen):** Datenpfad + Stil-Anpassung
  steht. `swift build` + `swift test` grün (**50 Tests**, +8 ggü. Phase 7).
  1. **Core-Modell** `OverlayCustomization` (`Sources/VideoOverlayCore/Overlay/`):
     `OverlayModule`/`RGBAColor`/`NormalizedPoint`/`ModuleConfig`/`UnitSystem` +
     `OverlayCustomization` (alle `Codable`/`Sendable`) mit `.default`. `modules`
     in 8.1 noch leer (Layout Preset-fest) — Positionen treibt erst 8.2.
  2. **`.voproj`-Migration v1→v2:** `ProjectDocument.currentVersion = 2`, optionales
     `customization`-Feld. v1-Dokumente laden weiter (`customization == nil`).
  3. **Theme-Override:** `HUDTheme.resolved(preset:customization:)` (Akzent +
     Panel-Deckkraft); `Color ↔ RGBAColor`-Brücke (`HUDTheme.swift`, `NSColor`).
     `HUDOverlay` + Container-Structs nehmen `customization`/`theme` durch
     (Container-Theme nicht mehr hart codiert), `scale · globalScale`.
  4. **ViewModel/Export:** `ProjectViewModel.customization` (seedet bei
     Preset-Wechsel via `didSet` neu), in `makeDocument`/`apply`/`newProject`;
     `OverlayRasterizer`/`ExportController`/`ExportView` reichen es durch → Preview
     und Export teilen sich dasselbe `HUDOverlay` (WYSIWYG).
  5. **Inspector** in `EditorView` (`.inspector` + Toolbar-Toggle „paintbrush"):
     ColorPicker (Akzent), Größe-Slider, Panel-Deckkraft-Slider, „Auf Preset
     zurücksetzen".
- **Phase 8.1 abgenommen (2026-06-18):** manueller Test bestanden. Dabei ein Bug
  gefunden & gefixt — die Preview-`HUDOverlay` in `EditorView` bekam `customization`
  nicht durchgereicht (fiel auf `.default` → Inspector wirkte nur im Export).
  **Phase 8.1 damit vollständig abgeschlossen.**
- **Nächster Schritt:** **Phase 8.2a** (Rendering aus Daten / Parität ohne
  Interaktion) — `HUDPreset.defaultCustomization(isPortrait:)` + Modul-Dispatcher,
  Container-HUDs entfallen. Danach 8.2b (Drag & Drop).
  *(Context kann vor Beginn geleert werden — alle Schritte stehen unten.)*
- **Stand (2026-06-18, Phase 7 Code/Setup abgeschlossen):** Auslieferungs-Setup steht,
  soweit ohne Apple-Zertifikat möglich. `swift build` + `swift test` grün (**42 Tests**),
  `xcodebuild … build` erzeugt ein korrektes `VideoOverlay.app` (Bundle-ID
  `de.julianmanke.videooverlay`, kompiliertes `AppIcon.icns`/`Assets.car`, UTType +
  DocType in der Info.plist).
  1. **Xcode-Wrapper via XcodeGen** — `project.yml` baut das App-Target; lokales
     Swift-Package liefert `VideoOverlayCore`. Generiertes `.xcodeproj` git-ignored
     (`scripts/gen-project.sh`). Hybrid bleibt: `Package.swift` = Core + Tests (CLI/CI).
     SwiftPM-Executable-**Produkt** `VideoOverlay` → `VideoOverlayApp` umbenannt
     (Namenskollision mit dem App-Target vermieden).
  2. **Info.plist + UTType** (`App/Info.plist`) — exportierter Typ
     `de.julianmanke.videooverlay.project` + `CFBundleDocumentTypes` (Editor);
     `ProjectCommands` nutzt ihn (mit Fallback). **Wichtig:** Info.plist/Entitlements
     werden **referenziert** (Build-Settings), **nicht** von XcodeGen generiert —
     sonst überschreibt der `info:`-Block die UTType-Deklarationen.
  3. **App-Icon** — Design 1:1 als `.icns`-Set reproduziert
     (`scripts/render-icon.swift` + `make-appicon.sh` → `App/Assets.xcassets`);
     programmatisches Laufzeit-Icon entfernt.
  4. **`.voproj`-Doppelklick** — `AppDelegate.application(_:open:)`.
  5. **Signieren/Notarisieren vorbereitet** — `scripts/build-release.sh`
     (archive → export → `notarytool submit --wait` → `stapler staple` → re-zip,
     Team-ID auto-erkannt) + `docs/RELEASE.md` (Schritt-für-Schritt). Hardened Runtime
     an, Entitlements ohne Sandbox.
- **Erledigt (2026-06-18, mit Nutzer):** Developer-ID-Zertifikat erstellt
  (`Julian Manke (45VTMQ88RW)`), `notarytool`-Profil gespeichert, voller
  Release-Lauf erfolgreich → **notarisierte, gestapelte `dist/VideoOverlay.zip`**
  (Gatekeeper: „accepted, source=Notarized Developer ID").
- **Einzig offen — Abnahme auf zweitem Mac** (`docs/RELEASE.md` §4): `dist/VideoOverlay.zip`
  auf einen fremden Mac kopieren, per Doppelklick öffnen (keine Gatekeeper-Warnung),
  `.voproj`-Doppelklick lädt Projekt, Icon/Über-Fenster prüfen. Danach letzte
  Checkbox abhaken → Phase 7 vollständig, MVP auslieferbar.
- **Nächster Schritt:** Zweit-Mac-Abnahme (nicht autonom machbar — anderer Rechner).
- **Backlog (später):** TCX/GoPro-GPMF, freier Overlay-Editor, weitere Felder,
  optional DMG-Vertrieb (`docs/RELEASE.md`-Anhang).

- **Stand (2026-06-18, Phase 6 Code abgeschlossen):** Politur & Robustheit umgesetzt
  (alle vier Arbeitspakete). `swift build` + `swift test` grün (**42 Tests**, +8 ggü.
  Phase 5).
  1. **Projekt speichern/laden (`.voproj`)** — Neues Core-Modell
     `ProjectDocument` (Codable, versioniert, reines Foundation → deterministisch
     testbar) hält Video-/Telemetrie-Referenzen (Bookmark + Pfad-Fallback),
     `manualOffset`, `presetID`. App-Brücke `ProjectFile` erzeugt/auflöst Bookmarks
     (App nicht sandboxed → normale Bookmarks). `ProjectViewModel`:
     `saveProject(to:)`/`openProject(from:)`/`newProject()`, gemerkt als
     `documentURL`; `apply(_:)` lädt referenzierte Dateien und meldet nicht
     gefundene gesammelt. Menü-Befehle (`ProjectCommands`): Neu (⌘N), Öffnen (⌘O),
     Speichern (⌘S), Speichern unter (⇧⌘S) via `NSOpen/SavePanel`. 4 Tests.
  2. **Fehlerbehandlung gehärtet** — `TelemetryParsingError` ist jetzt
     `LocalizedError` (lesbare deutsche Meldungen statt generischem
     „error 2"-Text). Neuer Core-Helfer `TelemetryTrack.coverage(ofVideoDuration:
     offset:)` (0…1) + ViewModel `hasCoverageWarning` (< 50 %); der Editor warnt,
     wenn Telemetrie und Video beim aktuellen Offset kaum/nicht überlappen (das
     Overlay würde sonst stillschweigend eingefrorene Randwerte zeigen → „Zeitversatz").
     Kaputte/leere Dateien werfen bereits `.malformed`/`.empty`; fehlende GPS/Felder
     blendet `MetricAvailability` (Phase 4) aus. 4 Tests.
  3. **Export-Performance** — `OverlayRasterizer`-Cache von **unbegrenztem Dictionary
     auf Size-1-Memo** umgestellt: Der Export zieht Frames streng zeitlich aufsteigend,
     ein alter Quantum-Key wird nie erneut angefragt → ein Eintrag genügt. (Vorher
     hätte ein langer Clip pro 0,1 s ein 4K-`CGImage` festgehalten — Speicher läuft
     voll.) Zusätzlich `nonisolated quantizedKey(...)`: der Export-Loop überspringt
     den MainActor-Hop, wenn sich der Overlay-Key zum Vorframe nicht ändert
     (≈ 2/3 der Hops bei 30 fps/0,1 s). Dominante Pro-Frame-Kosten bleibt der
     synchrone Core-Image-GPU-Composite (bewusst unangetastet — Parallelisieren
     riskiert die getunte Farb-/Orientierungstreue).
  4. **App-Chrome** — `AppChrome`: programmatisches Dock-Icon (Verlaufs-Panel +
     SF-Symbol „speedometer", kein Asset-Katalog/Info.plist nötig), natives
     Über-Fenster (`orderFrontStandardAboutPanel`, Name/Version/Tagline). Onboarding:
     3-Schritt-Anleitung im leeren Import-Zustand (`OnboardingHints`).
- **Offen / bekannt (aus Phase 5, weiterhin gültig):** Re-Encode (nicht bit-identisch);
  DJI-D-Log-M noch nicht real getestet; Overlay vor Grading eingebrannt. **Neu:**
  4K-Export-Durchsatz nicht gemessen (kein Video-Fixture im Repo); Projekt-Persistenz
  speichert bewusst **keine** Export-Settings (Plan: „gewählte Dateien, Offset, Preset").
- **Nächster Schritt:** **Phase 7 — Xcode-Wrapper & Auslieferung (Developer ID).**
  MVP-Funktionsumfang ist erreicht; für aktive Nutzung/Verkauf fehlt das echte
  `.app`-Bundle (Signierung, Notarisierung, gebündeltes Icon). Vertriebskanal
  festgelegt: **Developer ID + Notarisierung** (kein App-Sandbox → bestehender
  `ProjectFile`-Bookmark-Code bleibt gültig). Detaillierte Checkliste siehe Phase 7.
  *(Context kann vor Beginn geleert werden — alle nötigen Schritte stehen unten.)*
- **Backlog (später):** TCX/GoPro-GPMF, freier Overlay-Editor, weitere Felder
  (siehe Abschnitt „Backlog").
- **Stand (2026-06-18, Phase 5 Code abgeschlossen):** Export-Pipeline steht. Neue
  Dateien unter `Sources/VideoOverlayApp/Export/`:
  - `VideoExporter.swift` — `AVAssetReader` (Video → BGRA, Audio Passthrough) +
    `AVAssetWriter` (VideoToolbox H.264/HEVC). Pull-Loop pro Frame: Frame-Zeit →
    interpolierter Sample → `HUDOverlay` via `ImageRenderer` → Core-Image-
    Compositing über dem orientierten/skalierten Frame → Encode. Backpressure
    kooperativ über `Task.sleep` (statt `requestMediaDataWhenReady`-Callback),
    Cancellation über `Task.checkCancellation()`. Audio wird mit `nil`-Settings
    unverändert durchgeschleift.
  - `OverlayRasterizer.swift` — `@MainActor`-Wrapper um `ImageRenderer`
    (transparenter Hintergrund, Pixelgröße = Ausgabegröße). Cacht das Overlay-Bild
    über einen zeit-gerundeten Key (`quantum` 0,1 s ≈ 10 statt 30 Renderings/s),
    da die Telemetrie ohnehin ~1 Hz ist. Progress identisch zur Vorschau.
  - `ExportSettings.swift` — Auflösung (Original/1080p/1440p/4K, aspektgetreu über
    orientierungsbereinigte Quellhöhe), Codec (H.264 / HEVC / **ProRes 422 HQ /
    ProRes 4444**), Bitrate (nur Long-GOP), Ziel-URL.
  - `ExportController.swift` (`@Observable @MainActor`) — Status (idle/exporting/
    finished/failed/cancelled), Fortschritt, Start/Cancel; baut den Rasterizer mit
    derselben Geometrie wie der Exporter.
  - `ExportView.swift` — Form mit Auflösung/Codec/Bitrate (Bitrate nur bei
    H.264/HEVC), Speicherort über `NSSavePanel`, Fortschrittsbalken + Abbrechen,
    „Im Finder zeigen". Gating: ohne Video Platzhalter; ohne Track Hinweis.
  - **Threading:** Der Export läuft off-main (nonisolated `async`), nur die
    Overlay-Rasterisierung hüpft pro Frame kurz zum MainActor → UI bleibt responsiv.
  `swift build` + `swift test` grün (34 Tests, Core unverändert).
- **Phase 5 abgenommen (2026-06-18):** Manuelle Tests des Nutzers bestanden, dabei
  vier Probleme gefunden **und gefixt**:
  1. **Interleaving-Deadlock** (Hang bei ~17 %): Bei zwei Spuren drosselt der
     `AVAssetWriter` den Video-Input, bis Audio nachzieht. Video+Audio werden jetzt
     **nebenläufig** in einer `TaskGroup` gefüttert; `waitUntilReady` bricht bei
     Writer-Fehler ab (kein Endlos-Loop).
  2. **Video stand kopf:** manueller `preferredTransform` auf einer `CIImage`
     (Ursprung unten-links) → Vertikal-Flip. Frames kommen jetzt aufrecht aus einer
     `AVMutableVideoComposition`; Skalierung danach.
  3. **HUD-Platzierung Hochformat:** Vorschau band ans `naturalSize` (Querformat) →
     Overlay in den Letterbox-Balken; jetzt an die orientierte `displaySize`
     (`LoadedVideo.displaySize`). HUD-Skala `min(B,H)/1080`; eigene Hochformat-
     Layouts pro Preset (Distanz bei der Karte, Tacho unten links, Höhenprofil
     unten zentral).
  4. **Farb-/Helligkeitsverschiebung (HDR):** Quelle ist BT.2020/HLG 10-bit, Render
     nach sRGB tonemappte sie. Jetzt **farbraum-treu**: `ColorInfo` liest die Tags
     generisch, nutzt 10-bit-Pipeline + erweitert-linearen Arbeitsraum (RGBAh),
     leitet den Render-Farbraum **aus dem Quellpuffer** ab (gleicher-Raum-Runde,
     kein Display-Mapping → erhält auch Log-Kurven) und reicht die Original-Tags
     1:1 weiter (`CVBufferPropagateAttachments`). HDR erzwingt HEVC Main10.
- **Offen / bekannt:** (a) Export bleibt ein Re-Encode (nicht bit-identisch; für
  Grading mit ProRes praktisch verlustfrei). (b) **Log-Material (z. B. DJI D-Log M)
  noch nicht real getestet** — Risiko nur bei „unspecified"-getaggter Transfer­funktion;
  Fallback wäre ein strikter Passthrough-Modus ohne Color-Management (auf Abruf).
  (c) Overlay wird vor dem Grading eingebrannt (Grade liegt auch über dem Overlay).
- **Nächster Schritt:** **Phase 6 (Politur & Robustheit)**.
- **Stand (2026-06-18, Phase 4 Code abgeschlossen):** Das Claude-Design-HUD ist
  integriert und ersetzt das `PlaceholderOverlay`. Bezug **nicht** über die
  URL-Import-Variante, sondern direkt über `DesignSync.get_file` aus dem Projekt
  „SwiftUI-Hiking-App-Design" (`a2cdc56d-…`, enthielt fertige SwiftUI-Dateien unter
  `swiftui/`). Übernommen nach `Sources/VideoOverlayApp/Overlay/`:
  - `HUDTheme.swift` (1:1) — `HUDTheme`-Presets (Clean Minimal / Sport Dynamic /
    Data Dense), `HUDPreset`-Enum, `glassPanel`/`hudTextShadow`-View-Sugar,
    `Color(hex:)`.
  - `HUDComponents.swift` — `MetricCell`, `SpeedGauge` (arc/minimal/compact),
    `DistancePanel`, `AltitudeProfilePanel` + `ElevationProfile` (Area-Chart über
    Distanz mit mitlaufendem Marker), `PerformancePanel` (HR/Power/Cadence),
    `MiniMap` (projizierte GPS-Polyline + Positionspunkt).
  - `HUDPresets.swift` — `HUDOverlay`-Einstieg + drei Container-Layouts.
  - `TelemetryFormat.swift` — aus `ImportView` extrahiert und um die HUD-Helfer
    (`speedKMH`, `distanceKM`, `gradePct`, `whole`, `clock`, …) ergänzt; ein
    gemeinsamer Formatter für Import-Tabelle und HUD.
  - **Anpassung ggü. Design:** Das Design-eigene `TelemetryModel.swift`
    (eigene `TelemetrySample`/`TelemetryTrack`/`TelemetryFormat`) wurde
    **verworfen** — die Views binden an `VideoOverlayCore.TelemetrySample`. Statt
    progress-basierter Re-Interpolation über das Array bekommen die Views den
    **bereits interpolierten `currentSample`** der App (respektiert Sync-Offset +
    Lücken-Handling); `progress` (0…1, aus Telemetrie-Zeit) treibt nur den
    Karten-Marker. EditorView: `HUDOverlay` im `ZStack` über dem Player +
    segmentierter Preset-Picker (live umschaltbar). ViewModel: `selectedPreset`,
    `trackSamples`, `trackProgress`. `swift build` + `swift test` grün (34 Tests).
  - **Nachgezogen:** Metriken, die der Track **gar nicht** führt (z. B. Power bei
    reinem GPX), werden im HUD nun **komplett ausgeblendet** statt mit „—". Neues
    `MetricAvailability(track:)` (track- statt sample-bezogen → kein Flackern bei
    GPS-Lücken) gatet in allen drei Presets Panels, Performance-Items, Grid-Zellen
    und den Steigungs-Text. ZEIT bleibt immer sichtbar.
- **Phase 4 abgenommen (2026-06-18):** Manueller Test durch den Nutzer bestanden
  (Presets durchschaltbar, Sync/Lesbarkeit ok, datenlose Felder ausgeblendet).
  **Phase 4 damit vollständig abgeschlossen.**
- **Nächster Schritt:** **Phase 5 (Export)** — `AVAssetWriter` +
  Custom-`AVVideoCompositing`, `HUDOverlay` pro Frame via `ImageRenderer` →
  `CVPixelBuffer`, VideoToolbox-Encoding, Audio durchschleifen. Das HUD ist dafür
  vorbereitet (auflösungsunabhängig über `scale = height/1080`).
- **Stand (Phase 3, abgeschlossen):** Live-Preview steht: `PreviewController`
  (`@Observable @MainActor`) hält den `AVPlayer`, bietet Transport (Play/Pause/Seek)
  und treibt per Periodic Time Observer (~30 Hz) `ProjectViewModel.previewTime` →
  daraus der interpolierte `currentSample`. `VideoPlayerLayerView`
  (`NSViewRepresentable` über `AVPlayerLayer`, `resizeAspect`) trägt das Bild,
  darüber das `PlaceholderOverlay` (HUD-Stand-in bis Phase 4, an `TelemetrySample`
  gebunden, lesbar via dunkle Panels + Schatten). `EditorView` verdrahtet alles:
  Player + Overlay im `ZStack` mit Video-Seitenverhältnis, Transport-Leiste mit
  Scrub-Slider (frame-genauer Seek, Pause-while-scrubbing, Leertaste = Play/Pause),
  Reload via `.task(id: project.videoURL)`. `swift build` + `swift test` grün
  (34 Tests, Core unverändert). Neue Dateien unter
  `Sources/VideoOverlayApp/Preview/`.
  - **Manueller Test (Nutzer, 2026-06-18) bestanden:** Auto-Sync greift, Video läuft
    flüssig, Overlay-Werte laufen synchron mit. Drei UX-Anpassungen danach umgesetzt:
    (1) Sync-Feinabgleich-Slider von Import → **Editor** verlegt (Offset wirkt live
    aufs Overlay, kein Schrittwechsel mehr); Import zeigt nur noch Auto-Sync-Status.
    (2) `PlaceholderOverlay` blendet **fehlende Felder (`nil`) komplett aus** statt
    „—" (z. B. Power bei GPX); `0`-Werte bleiben (echter Messwert). (3) Auto-Sync-
    Punkt (`manualOffset = 0`) auf dem Slider mit Tick + „↑ Auto-Sync"-Label markiert.
- **Nächster Schritt:** Phase 4 — Claude-Design von der URL importieren
  (Bundle-URL auf `claudeusercontent.com`, siehe `docs/DESIGN_SOURCE.md`) und die
  SwiftUI-Overlay-Views übernehmen; `PlaceholderOverlay` durch das echte Design
  ersetzen und an `TelemetrySample` binden (2–3 Presets).
- **Design-Input für Phase 4 liegt vor** (Nutzer, 2026-06-18): Claude-Design-Projekt
  „Telemetry HUD Preview" — Links & Import-Ablauf in `docs/DESIGN_SOURCE.md`.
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
- [x] `TelemetrySample` / `TelemetryTrack` Modell implementieren.
- [x] GPX-Parser → Track (Zeit, lat/lon, Höhe; HR/Cadence aus Extensions wenn vorhanden).
- [x] FIT-Parser → Track (Speed, Distanz, Power, Cadence, HR, Höhe).
- [x] Distanz/Speed/Grade ableiten & glätten, wo Quelle sie nicht liefert.
- [x] Unit-Tests mit Beispiel-Dateien (Strava-GPX, Garmin-FIT).

### Phase 2 — Video-Import & Synchronisation
- [x] Video-Auswahl (Drag&Drop + Dateiauswahl), `AVAsset` laden, `creationDate` lesen.
      (`VideoImporter` lädt async Dauer/`creationDate`/`naturalSize`; `ImportView`
      mit Drop-Zonen + `.fileImporter` für Video und GPX/FIT.)
- [x] Auto-Sync: Video-Startzeit ↔ Telemetrie-Startzeit matchen.
      (`VideoSync.autoOffset(videoStart:trackStart:)`; ViewModel `autoOffset`/`sync`.)
- [x] Manueller Offset-Slider (Sekunden, fein), live im Preview sichtbar.
      (Slider ±120 s, Schritt 0,1 s; Live-Sample-Readout als Stand-in bis Phase 3.)
- [x] Interpolation `sample(at:offset:)` (linear, GPS-Lücken behandeln).
      (`TelemetryTrack.sample(at:offset:maxGap:)`, binäre Suche, Optional-Fallback,
      Lücken-Snapping; 14 Tests.)

### Phase 3 — Live-Preview
- [x] `AVPlayer`-Preview mit Transport (Play/Pause/Scrub).
      (`PreviewController` + `VideoPlayerLayerView`; Scrub mit frame-genauem Seek,
      Pause-while-scrubbing, Leertaste-Shortcut.)
- [x] Periodic Time Observer → Overlay-View mit interpoliertem Sample updaten.
      (~30 Hz Observer → `previewTime` → `currentSample` → `PlaceholderOverlay`.)
- [x] Platzhalter-Overlay (vor Claude-Design-Integration), um Pipeline zu testen.
      (`PlaceholderOverlay`, an `TelemetrySample` gebunden, lesbar über Video.)

### Phase 4 — Overlay-Design integrieren (Claude Design)
> **Voraussetzung (Nutzer-Input):** Nutzer gibt `docs/DESIGN_BRIEF.md` an Claude Design
> und liefert den **resultierenden Link/die URL** zurück. Diese wird importiert
> (Vercel-Tool `import-claude-design-from-url`) → daraus die SwiftUI-Overlay-Views.
> **Quelle & Import-Ablauf: `docs/DESIGN_SOURCE.md`.**
- [x] Claude-Design-**Link/URL** vom Nutzer erhalten (2026-06-18) →
      „Telemetry HUD Preview", siehe `docs/DESIGN_SOURCE.md`.
- [x] Design übernommen → SwiftUI-Overlay-Views in `Sources/VideoOverlayApp/Overlay/`.
      (Bezug via `DesignSync.get_file` direkt aus dem Projekt, da es bereits fertige
      SwiftUI-Dateien enthielt — der URL/Bundle-Import war damit nicht nötig.)
- [x] Views an `VideoOverlayCore.TelemetrySample` gebunden; 3 Presets umschaltbar
      (Clean Minimal / Sport Dynamic / Data Dense) über segmentierten Picker.
- [x] Komponenten: Speed-Gauge, Distanz/Höhe-Panel, Steigung + Höhenprofil-Chart
      (mitlaufender Marker), HR/Power/Cadence, Mini-Karte mit Track.
- [x] Lesbarkeit über beliebigem Video (frosted `glassPanel` + `hudTextShadow`:
      Blur, dunkler Tint, Hairline, Schatten/Glow).
- [x] Skalierung 1080p/4K über `scale = height / 1080` (relative Größen).
- [x] **Abnahme:** manueller Test durch den Nutzer (2026-06-18) bestanden —
      Presets durchschaltbar, datenlose Felder werden korrekt ausgeblendet.

### Phase 5 — Export
- [x] `AVAssetReader` + `AVAssetWriter` Pipeline (Reader/Writer statt
      `AVVideoCompositing` — `ImageRenderer` ist MainActor-gebunden, der Pull-Loop
      erlaubt den kontrollierten MainActor-Hop pro Frame, siehe Entscheidungslog).
- [x] Pro-Frame Overlay-Rasterisierung (`ImageRenderer`) + Core-Image-Compositing
      (mit zeit-gerundetem Overlay-Cache).
- [x] VideoToolbox-Hardware-Encoding (H.264/HEVC), Audio durchschleifen.
- [x] Export-Optionen: Auflösung, Codec (H.264/HEVC/ProRes 422 HQ/4444), Bitrate,
      Ziel (`NSSavePanel`).
- [x] Fortschrittsanzeige + Abbrechen (`Task`-Cancellation).
- [x] Orientierung (Hochformat) korrekt; HUD-Layout adaptiv Quer-/Hochformat.
- [x] Farbraum-/HDR-treu (BT.2020/HLG/PQ + Log erhalten, kein sRGB-Tonemapping).
- [x] **Abnahme:** manueller Export-Test durch den Nutzer bestanden (2026-06-18) —
      Orientierung, Overlay-Platzierung, HDR-Farben ok.

### Phase 6 — Politur & Robustheit
- [x] Fehlerbehandlung (kaputte/leere Dateien, fehlende GPS, Zeitversatz).
      (Parser werfen `.malformed`/`.empty`; `TelemetryParsingError: LocalizedError`;
      `MetricAvailability` für fehlende Felder; neue Sync-Coverage-Warnung im Editor.)
- [x] Projekt speichern/laden (gewählte Dateien, Offset, Preset).
      (`ProjectDocument` in Core + `ProjectFile`/`ProjectCommands` in der App,
      Bookmark + Pfad-Fallback, ⌘N/⌘O/⌘S/⇧⌘S.)
- [x] Performance-Tuning Export (Caching, Parallelisierung).
      (Overlay-Cache von unbegrenzt → Size-1-Memo (O(1) Speicher); MainActor-Hop
      pro Frame entfällt bei unverändertem Overlay-Key. Audio läuft seit Phase 5
      nebenläufig.)
- [x] App-Icon, About, einfache Onboarding-Hinweise.
      (`AppChrome`: programmatisches Dock-Icon + natives Über-Fenster;
      `OnboardingHints` im leeren Import-Zustand.)

### Phase 7 — Xcode-Wrapper & Auslieferung (Developer ID)
> **Ziel:** Aus der SwiftPM-Executable ein signiertes, notarisiertes `.app`-Bundle
> machen, das auf fremden Macs per Doppelklick startet und verkauft werden kann.
> **Kanal: Developer ID + Notarisierung (Direktvertrieb), NICHT Mac App Store** →
> **kein App-Sandbox**, daher bleibt der `ProjectFile`-Bookmark-Code (normale
> Bookmarks) unverändert gültig. Hybrid: `Package.swift` bleibt Quelle für
> `VideoOverlayCore` + Tests (CLI/CI), das Xcode-Projekt baut die App.
- [x] **Xcode-App-Projekt** via **XcodeGen** (`project.yml`): macOS-App-Target,
      Deployment macOS 14, Bundle-ID `de.julianmanke.videooverlay`. Generiertes
      `VideoOverlay.xcodeproj` ist git-ignored (reproduzierbar via
      `./scripts/gen-project.sh`).
- [x] **Core als lokales Swift Package** eingebunden (`packages: VideoOverlay: path: .`);
      App-Target hängt nur am Produkt `VideoOverlayCore`. App-Quellen
      (`Sources/VideoOverlayApp/…`) ins App-Target. `swift test` läuft weiter per CLI.
      (Der SwiftPM-Executable-**Produktname** wurde von `VideoOverlay` →
      `VideoOverlayApp` umbenannt, sonst kollidiert er mit dem Xcode-App-Target.)
- [x] **Info.plist** (`App/Info.plist`): Name/Version/Mindest-macOS; **exportierter
      UTType** `de.julianmanke.videooverlay.project` (conformsTo `public.data`,
      Endung `voproj`) + `CFBundleDocumentTypes` (Role: Editor). **`ProjectCommands`**
      nutzt jetzt den deklarierten UTType (mit Fallback).
- [x] **App-Icon als Asset-Katalog (echtes `.icns`):** Design 1:1 reproduziert →
      1024er-Master (`scripts/render-icon.swift`) → vollständiges AppIcon-Set
      (`scripts/make-appicon.sh` → `App/Assets.xcassets`). **Runtime-Icon entfernt**
      (`AppChrome.makeIcon()`/`installDockIcon()` + `onAppear`-Aufruf gelöscht;
      Über-Fenster-Infos bleiben).
- [x] **Signierung:** **erledigt + verifiziert** (2026-06-18). Developer-ID-
      Zertifikat erstellt (`Developer ID Application: Julian Manke (45VTMQ88RW)`),
      `SKIP_NOTARIZE=1 ./scripts/build-release.sh` erzeugt eine korrekt signierte
      `.app`: Authority-Kette bis Apple Root, `flags=0x10000(runtime)` (Hardened
      Runtime), sicherer Timestamp, Bundle-ID/Team korrekt. `spctl` meldet erwartbar
      „Unnotarized Developer ID" (bis zur Notarisierung).
- [x] **Notarisierung:** **erledigt** (2026-06-18). `notarytool`-Profil
      `VideoOverlay-Notary` gespeichert (Apple-ID `j.manke@icloud.com`);
      `./scripts/build-release.sh` lief durch: Notary-Status **Accepted**,
      `stapler staple` + `validate` ok, `spctl` → **`accepted, source=Notarized
      Developer ID`**. Ergebnis: `dist/VideoOverlay.zip` (verteilbar).
- [x] **`.voproj` per Doppelklick öffnen:** `AppDelegate.application(_:open:)`
      (via `@NSApplicationDelegateAdaptor`) ruft `openProject(from:)`.
- [ ] **Verifizieren** auf **zweitem Mac** (Gatekeeper-frei, `.voproj`-Doppelklick,
      Icon, Über-Fenster) — blockiert auf notarisiertes Build (`docs/RELEASE.md` §4).

### Phase 8 — Anpassbare Overlays (Nutzer-Customizing)

> **Ziel:** Der Nutzer kann die Overlay-Module in der App selbst **positionieren
> (freies Drag & Drop)**, **skalieren (global + pro Modul)** und ihre
> **Akzentfarbe** wählen, dazu **Sichtbarkeit**, **Panel-Deckkraft/Blur**,
> **Tacho-Maximum** und **Einheiten** (km/h↔mph, m↔ft). Löst den ursprünglichen
> Backlog-Punkt „freier Overlay-Editor" ab.
>
> **Designentscheidungen (Nutzer, 2026-06-18):** freies Drag & Drop (statt
> Ecken-Anker) + **alle vier** Extras (Sichtbarkeit, Panel-Deckkraft/Blur,
> Pro-Modul-Größe, Tacho-Max + Einheiten).

**Architektur-Leitidee:** Die heute hart codierten Eck-Layouts
(`.anchored(corner, edge)` pro Preset in `HUDPresets.swift`) werden zu einem
**daten-getriebenen Layout**. Presets werden zu **Vorlagen**, die eine
`OverlayCustomization` erzeugen; `HUDOverlay` rendert daraus eine `ModuleConfig`-
Liste (Z-Order = Array-Reihenfolge). Modell in `VideoOverlayCore`
(Foundation-only, `Codable`, `Sendable`, normierte Positionen, Farben als
RGBA-`Double`). Preview **und** Export teilen sich `HUDOverlay` → WYSIWYG bleibt.

**Datenmodell (Core, neu — `Sources/VideoOverlayCore/Overlay/OverlayCustomization.swift`):**

```swift
public enum OverlayModule: String, Codable, CaseIterable, Sendable {
    case speed, distance, map, altitudeProfile, performance, metricsGrid, time
}
public struct RGBAColor: Codable, Equatable, Sendable { public var r, g, b, a: Double }
public struct NormalizedPoint: Codable, Equatable, Sendable { public var x, y: Double } // 0…1, Mittelpunkt
public struct ModuleConfig: Codable, Equatable, Sendable {
    public var module: OverlayModule
    public var isVisible: Bool
    public var position: NormalizedPoint
    public var scale: Double               // Pro-Modul-Faktor (Default 1)
}
public enum UnitSystem: String, Codable, Sendable { case metric, imperial }
public struct OverlayCustomization: Codable, Equatable, Sendable {
    public var accent: RGBAColor?          // nil → Preset-Default
    public var globalScale: Double         // Default 1
    public var panelOpacity: Double?       // nil → Preset-Default
    public var speedMaxKMH: Double         // Default 60
    public var unitSystem: UnitSystem      // Default .metric
    public var modules: [ModuleConfig]     // Reihenfolge = Z-Order
}
```

Array statt Dictionary: sauberes JSON, stabile Sortierung, **Z-Order gratis**.
**Effektive Sichtbarkeit** = `isVisible && MetricAvailability` (nie geführtes Feld
bleibt aus). `metricsGrid` = Verbund-Modul (heutiges Data-Dense-Grid), `time`
eigenständig.

#### Phase 8.1 — Modell, Persistenz, Akzentfarbe, globale Größe, Panel-Deckkraft
> Datenpfad (Core → ViewModel → Preview → Export → `.voproj`) mit kleiner
> Oberfläche etablieren, **ohne** Layout-Refactor. Positionen bleiben hier noch
> Preset-fest. **Aufwand mittel · Risiko gering.**
- [x] Core-Modell `OverlayCustomization.swift` anlegen (Felder s. o.).
      (`Sources/VideoOverlayCore/Overlay/OverlayCustomization.swift`: alle Typen
      + `OverlayCustomization.default`.)
- [x] `ProjectDocument`: `currentVersion = 2`; optionales `customization`-Feld;
      v1-Dokumente dekodieren weiter (`nil` ⇒ Seed aus Preset). `version <=
      currentVersion`-Gate bleibt gültig.
- [x] `HUDTheme.resolved(preset:customization:)` (Akzent + Panel-Deckkraft-
      Override); `Color ↔ RGBAColor`-Helfer (neben `Color(hex:)`, in `HUDTheme.swift`,
      `import AppKit` für `NSColor`).
- [x] `HUDOverlay`/Container nehmen `customization`, reichen abgeleitetes Theme +
      `globalScale` durch (`scale · globalScale`). Layout noch Preset-fest.
      (Container-Structs nehmen jetzt `theme` als Parameter statt hart codiert.)
- [x] `ProjectViewModel`: `var customization` halten; bei `selectedPreset`-Setzen
      aus Preset-Template seeden (`didSet` → `.default`); in
      `makeDocument()`/`apply(_:)`/`newProject()`.
- [x] Export: `OverlayRasterizer` + `ExportController.start(...)` + `ExportView`
      um `customization` erweitern (Cache-Key unberührt — statisch je Export).
- [x] Inspector-Grundgerüst in `EditorView` (`.inspector`, Toolbar-Toggle
      „paintbrush"): ColorPicker (Akzent), Größe-Slider (0,6…1,6×),
      Panel-Deckkraft-Slider (0…0,9), „Auf Preset zurücksetzen".
- [x] **Tests (Core):** Codable-Round-Trip; `ProjectDocument` v2 Round-Trip;
      v1-JSON → `customization == nil`; Defaults korrekt.
      (`OverlayCustomizationTests` +6, `ProjectDocumentTests` +2 → **50 Tests** grün.)
- [x] **Abnahme (manuell):** Farbe/Größe/Deckkraft live in Preview **und** Export;
      `.voproj` erhält Einstellungen; alte v1-Projekte laden fehlerfrei.
      **Bestanden (Nutzer, 2026-06-18.)** Beim Test ein Bug gefunden & gefixt: die
      Preview-`HUDOverlay` in `EditorView` bekam `customization` nicht durchgereicht
      (fiel auf `.default` zurück → Inspector wirkte nur im Export); behoben.

#### Phase 8.2 — Layout-Refactor + Drag & Drop + Pro-Modul-Größe + Sichtbarkeit
> Kern-Refactor. **Aufwand hoch · Risiko mittel.** Zwei Schritte:
- **8.2a (Rendering aus Daten, Parität ohne Interaktion):** ✅ Code abgeschlossen
      (2026-06-18). `swift build` + `swift test` grün (**50 Tests**, unverändert —
      Layout ist App-Schicht/UI, keine neuen Core-Tests; die kommen in 8.2b).
  - [x] `HUDPreset.defaultCustomization(isPortrait:)` — heutige Eck-Positionen als
        normierte Mittelpunkte je Preset/Orientierung (Data-Dense: `metricsGrid`
        sichtbar, diskrete `speed/distance/performance` nicht in der Vorlage).
        (`HUDPresets.swift`, Extension auf `HUDPreset` → `defaultModules`.)
  - [x] `HUDOverlay` rendert je sichtbares/verfügbares Modul (Z-Order = Array-
        Reihenfolge) an `.position(x: p.x·B, y: p.y·H)` mit
        `baseScale · globalScale · modulScale`; Dispatcher `moduleView(_:isPortrait:
        theme:scale:)` zentralisiert die preset-/orientierungsabhängige Chrome
        (Glas-Panel vs. Text-Schatten) + Größen. Container `CleanMinimalHUD`/
        `SportDynamicHUD`/`DataDenseHUD` entfallen; `denseGrid` → eigenständiges
        `MetricsGrid` (= Modul `metricsGrid`). `MetricAvailability.has(_:)` gatet
        pro Modul. Leere `modules` ⇒ Fallback auf Preset-Vorlage (orientierungs-
        abhängig); sobald 8.2b etwas anpasst, trägt `customization.modules`.
  - [x] Sicht-Abgleich: Default-Customization ≈ heutiges Aussehen (Quer + Hoch).
        **Bestanden (Nutzer, 2026-06-18)** — Layout in allen drei Presets und
        beiden Orientierungen ok. Positionen sind aus den bisherigen Eck-/Padding-
        Layouts geschätzte Mittelpunkte; in 8.2b per Drag feinjustierbar.
        **Phase 8.2a damit vollständig abgeschlossen.**
- **8.2b (Interaktion):** ✅ Code abgeschlossen (2026-06-18). `swift build` +
      `swift test` grün (**52 Tests**, +2). Abnahme noch ausstehend.
  - [x] Editiermodus (Toolbar-Toggle): Editier-Ebene (`LayoutEditLayer`) mit
        Drag-Handles über dem `HUDOverlay` (das `allowsHitTesting(false)` hat),
        nur im Editiermodus.
  - [x] `DragGesture` → `customization.modules[i].position` normiert
        (`location/geo.size`, geklemmt 0…1), gleiches Koordinatensystem wie das HUD
        (eigener benannter `coordinateSpace`).
  - [x] Modul-Auswahl + Inspector pro Modul: Sichtbarkeit-Toggle, Pro-Modul-Größe
        (Slider 50…200 %). Modul-Liste mit Checkboxen über alle 7 `OverlayModule`
        (auch ausgeblendete/nicht vorhandene erreichbar; Einschalten fügt hinzu).
        Z-Order bleibt (Kür) Backlog.
  - [x] Toggle für nie geführte Felder ausgegraut (`MetricAvailability.has`).
  - [x] **Tests (Core):** Z-Order/Positionen stabil über Codable; Einzel-Position-
        Update isoliert. (Template-Erzeugung ist App-Schicht → deterministisch per
        reiner Funktion, ohne Zufall.)
  - [x] **Abnahme:** frei ziehbar, Export deckungsgleich; Größe/Sichtbarkeit pro
        Modul; `.voproj` speichert Positionen; Quer/Hoch plausibel.
        **Bestanden (Nutzer, 2026-06-18). Phase 8.2b vollständig abgeschlossen.**

#### Phase 8.3 — Einheiten (km/h↔mph, m↔ft) + Tacho-Maximum
> Berührt alle Formatierungen → isoliert. **Aufwand mittel · Risiko gering.**
> ✅ Code abgeschlossen (2026-06-18). `swift build` + `swift test` grün
> (**57 Tests**, +5 ggü. 8.2b). Abnahme (manueller Test) noch ausstehend.
- [x] `TelemetryFormat` um `UnitSystem`: Speed, Distanz, Höhe/Höhenprofil + Labels.
      (Reine SI→Anzeige-Mathematik + Labels in **Core**:
      `UnitSystem+Convert.swift` (`speed/distance/altitude(fromMPS/Meters:)`,
      `speedMax(fromKMH:)`, `*UnitLabel`) → deterministisch testbar. App-Formatter
      `TelemetryFormat.speedValue/distanceValue/distanceOfTotal/altitudeValue`
      nehmen `units:` und delegieren an Core. **Import-Tabelle bleibt metrisch**
      (Roh-Dateninspektion, Entscheidung (b)).)
- [x] `SpeedGauge`: `maxKMH` aus `customization.speedMaxKMH` (statt fix 60);
      Ticks/Bogen folgen; imperiale Skala in mph.
      (Wert + Einheiten-Label aus `units`; Füllanteil bleibt einheiten-unabhängig
      (km/h-Verhältnis) → Bogen/Ticks/Nadel stimmen auch für mph. `HUDOverlay`
      reicht `customization.unitSystem`/`speedMaxKMH` an alle Module durch:
      `DistancePanel`, `AltitudeProfilePanel`, `MetricsGrid` einheiten-aware.)
- [x] Inspector: Einheiten-Picker, Tacho-Maximum-Stepper.
      (Neue Sektion „Werte": Picker Metrisch/Imperial + Stepper 20…300 km/h,
      Schritt 10. Tacho-Max wird **kanonisch in km/h** gehalten/beschriftet — die
      mph-Skala rechnet die Anzeige proportional um, kein Round-Trip-Drift.
      Zusatz (Nutzerwunsch): Button **„Auf Ride-Maximum"** setzt das Tacho-Max auf
      die höchste Track-Geschwindigkeit, auf den nächsten 5er aufgerundet und auf
      20…300 km/h geklemmt — `ProjectViewModel.trackMaxSpeedKMH`/
      `setSpeedMaxToTrackMax()`.)
- [x] **Tests:** Formatter-Umrechnung beide Systeme (deterministisch).
      (`OverlayCustomizationTests` +5: Speed/Distanz/Höhe metrisch & imperial,
      Labels, `speedMax`-Proportionalität.)
- [x] **Abnahme:** Einheiten live in Preview + Export; Tacho-Skala passt sich an.
      **Bestanden (Nutzer, 2026-06-18). Phase 8.3 vollständig abgeschlossen.**

#### Phase 8.4 — Politur
> **Aufwand gering–mittel · Risiko gering.** ✅ **Abgeschlossen & abgenommen
> (Nutzer, 2026-06-18).** `swift build` + `swift test` grün (**57 Tests**,
> unverändert — reine App-Schicht/UI).
- [x] Preset ↔ Customization-UX geklärt (offene Entscheidung (a) entschieden:
      **explizites „Vorlage anwenden" mit Bestätigung**). Der stille
      `customization = .default`-`didSet` beim Preset-Wechsel ist **entfernt**;
      `ProjectViewModel.applyPreset(_:)` verwirft Stil **und** Layout bewusst. Der
      Editor-Picker (`presetSelection`-Binding) wendet bei neutralem Zustand sofort
      an, bei vorhandenen Anpassungen erst nach `confirmationDialog`-Bestätigung
      (sonst Revert, da das Binding `selectedPreset` bis dahin nicht ändert).
      `isCustomized` (= `customization != .default`) steuert Dialog + Reset-Gate.
- [x] Reset granular: Inspector-Sektion „Auf Preset zurücksetzen …" als **Menü**
      mit Nur-Stil (`resetStyle`), Nur-Layout (`resetLayout`),
      Einzelmodul (`resetModule`, nur bei Auswahl) und Alles (`resetAll`). Layout-/
      Alles-Reset re-seedet im Editiermodus (sonst verschwinden die Handles).
- [x] Onboarding-Hinweis für den Editiermodus (`LayoutEditHint`, analog
      `OnboardingHints`): einmaliger, per „Verstanden" dauerhaft ausgeblendeter
      Banner (`@AppStorage("hasSeenLayoutEditHint")`), erscheint beim Betreten des
      Layout-Modus über den Transport-Controls.
- [ ] (Kür) Undo/Redo, Snap-Hilfslinien, Z-Order-Controls. **Backlog** (bewusst
      nicht im MVP-Schnitt von 8.4).

**Persistenz/Migration:** `version` 1→2, `customization` optional (alte Projekte
laden, `nil` ⇒ Seed aus Preset). Positionen normiert (auflösungs-/orientierungs-
unabhängig). Farben RGBA-`Double` in Core.

**Offene Entscheidungen:** (a) ~~Preset-Wechsel nach eigener Anpassung — stilles
Re-Seeding (8.1/8.2) vs. explizites „Vorlage anwenden".~~ **Entschieden (8.4):
explizites „Vorlage anwenden" mit Bestätigung** (`didSet`-Reset entfernt). (b)
Import-Tabelle metrisch lassen oder Einheitensystem folgen (in 8.3 entscheiden).
(c) Orientierungswechsel desselben Projekts: normierte Positionen gelten
näherungsweise für beide; getrennte Positionssätze nur bei Bedarf (Backlog).

### Phase 9 — Robuste Auto-Synchronisation (zweiter Sync-Mechanismus)

> **Ziel:** Den heutigen Zeitstempel-Sync (Kamera-`creationDate` ↔ Telemetrie-
> Start) um zuverlässigere, uhren-**un**abhängige Verfahren ergänzen, damit der
> manuelle Slider in den meisten Fällen überflüssig wird. **Vollständiger Plan +
> Recherche (Telemetry Overlay/Extractor, `imu_video_sync`, Archinisis u. a.):
> `docs/AUTOSYNC.md`.**
>
> **Erkenntnis:** Marktführer „reparieren" keine Kamera-Uhr. Verlässlichkeit kommt
> aus (a) **eingebetteter Kamera-Telemetrie** (gleiche Uhr/GPS-UTC) und/oder
> (b) **Kreuzkorrelation** eines aus dem Video gewonnenen Bewegungssignals gegen
> das Telemetrie-Signal. Gestuftes Modell: Tier 0 Zeitstempel (heute) → Tier 1
> GPS-UTC → **Tier 2 Kreuzkorrelation (Kern, universell)** → Tier 3 GPS-Pfad.

- [x] **9.1 Kreuzkorrelations-Kern (Core, testbar):** ✅ abgeschlossen
      (2026-06-18). `MotionSignal` (Speed/`|accel|`/Turn-Rate-Builder aus
      `TelemetryTrack`, relative 0-normierte Zeitachse, `nil`-tolerant) +
      `SignalCrossCorrelator` (Resampling auf gemeinsames 10-Hz-Gitter →
      Differenz-of-Moving-Averages-Bandpass → z-Norm → normalisierte
      Kreuzkorrelation über `±maxLag` → parabolische Sub-Sample-Verfeinerung →
      Konfidenz). `VideoSync` um `detectedOffset`/`confidence`/`source`
      (`Source`-Enum Tier 0–3) + `ConfidenceLevel`-Label erweitert; `totalOffset`
      nutzt `detectedOffset ?? autoOffset` als Basis (manueller Slider bleibt
      additiver Override). Tests: synthetische **aperiodische** Signale (Gauß-
      Glocken) gewinnen bekannten Lag ±0,15 s zurück (auch bei ungleichen Raten),
      Skaleninvarianz, Rauschen/Konstantfahrt → niedrige Konfidenz/`nil`. **79
      Tests** grün (+22 ggü. 8.4).
- [ ] **9.2 Optical-Flow-Probe (App):** `VideoMotionAnalyzer` (Vision/Frame-Diff),
      off-main mit Fortschritt/Abbruch → universeller Fallback ohne eingebettete
      Metadaten. End-to-end gegen echtes Fixture-Video (Nutzer liefert Clip + GPX/FIT).
- [ ] **9.3 UI & Abnahme:** „Auto-Sync"-Button mit Konfidenz, Slider-Snapping,
      ehrliche Low-Confidence-Warnung. (MVP-Schnitt = **9.1→9.2→9.3**, deckt alle
      Kameras ab, auch GPS-lose.)
- [ ] **9.4 Eingebettete Kamera-Telemetrie (Tier 1, baut auf Backlog-GPMF):**
      `EmbeddedTelemetryExtractor` (GoPro-GPMF zuerst) → GPS-UTC + IMU-Kanal;
      liefert nebenbei Overlay-Daten ohne externe Datei.
- [ ] **9.5 GPS-Pfad-Matching (Tier 3):** `GPSPathMatcher` sobald Kamera-GPS
      vorhanden (aus 9.4) — höchste Verlässlichkeit.

### Backlog (nach MVP)
- [ ] TCX-Support, GoPro-GPMF (Telemetrie aus Video extrahieren) — **wird durch
      Phase 9.4 abgedeckt/vorgezogen**.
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
- **2026-06-17** Phase 1: FIT-Lib-Entscheidung gefallen → **`FitDataProtocol`** (reines
  Swift, MIT). Parst die Garmin-Edge-Fixture problemlos (`CrcCheckingStrategy: .ignore`),
  liefert Speed/Distanz/Power/Cadence/HR/Höhe/Position direkt. Garmin FIT SDK (C-Bridge)
  damit nicht nötig.
- **2026-06-17** Phase 1: Ableitung in eigenem `TelemetryDerivation` (Haversine-Distanz,
  zentrale Differenz für Speed, fensterbasierte Steigung mit Clamp + Moving-Average).
  Quelleigene Felder (FIT) werden nie überschrieben, nur fehlende ergänzt.
- **2026-06-18** Phase 2: Sync-Modell = `videoTime + offset` (Telemetrie-Zeit relativ
  zu `startDate`). `offset = autoOffset + manualOffset`. So bleibt die Interpolation
  rein/pure und testbar; UI reicht nur den Gesamt-Offset durch.
- **2026-06-18** Phase 2: GPS-Lücken werden **nicht** linear überbrückt — ab `maxGap`
  (Default 30 s, deutlich > 1-Hz-Abtastung) Snap auf das zeitlich nähere Sample, sonst
  „Geisterfahrt" über Dropouts/Pausen. Optionale Felder: fehlt eine Seite, wird die
  vorhandene übernommen (kein nil-Wert aus halbvollem Bracket).
- **2026-06-18** Phase 2: Dateiauswahl über SwiftUI `.fileImporter` (statt direktem
  `NSOpenPanel`) + `.dropDestination(for: URL.self)`. `.fileImporter` nutzt intern den
  Open-Panel, ist aber idiomatischer und sandbox-/Security-Scope-freundlicher.
- **2026-06-18** Phase 3: Vorschau über `AVPlayerLayer` (`NSViewRepresentable`) statt
  SwiftUI-`VideoPlayer` — der Layer liefert reines Bild ohne eigene Transport-Controls,
  sodass das Overlay sauber darüberliegt (dieselbe View-Hierarchie zielt später auf den
  Export-Pfad). Player-Zustand bewusst in eigenem `PreviewController` (an Videowechsel
  gebunden), nicht im `ProjectViewModel`; der Time Observer schreibt nur `previewTime`
  zurück, die Interpolation bleibt das Single-Source-of-Truth des Modells.
- **2026-06-18** Phase 3 (nach manuellem Test): Sync-Feinabgleich gehört an den
  **Preview** (Editor), nicht in den Import — man sieht das Zusammenspiel von Overlay
  und Bild nur dort, sonst Hin-und-Her-Klicken. Overlay zeigt **keine `nil`-Felder**
  (im Gegensatz zur Import-Tabelle, die „—" nutzt): ein eingebranntes Feld ohne Daten
  wäre im Export sinnlos. Auto-Sync-Punkt am Slider visuell markiert (Vertrauen/
  Orientierung beim manuellen Justieren).
- **2026-06-18** Phase 4 (vorbereitet): Design-Quelle in `docs/DESIGN_SOURCE.md`
  festgehalten. Connector-Import erst zu Phase-4-Beginn (braucht Bundle-URL auf
  `claudeusercontent.com`; Projekt-URL ist auth-geschützt, nicht serverseitig fetchbar).
- **2026-06-18** Phase 4 (umgesetzt): Design-Bezug **nicht** über URL/Bundle-Import,
  sondern über `DesignSync.get_file` aus dem Claude-Design-Projekt
  (`a2cdc56d-…`, Name „SwiftUI-Hiking-App-Design", abweichend vom in
  `DESIGN_SOURCE.md` notierten „Telemetry HUD Preview"). Das Projekt enthielt unter
  `swiftui/` bereits **fertige, idiomatische SwiftUI-Views** — die wurden direkt
  übernommen statt aus HTML/CSS abgeleitet.
- **2026-06-18** Phase 4: Das Design-eigene Datenmodell (`TelemetryModel.swift` mit
  eigener `TelemetrySample`/`TelemetryTrack`/`TelemetryFormat`) wurde **verworfen**,
  um Namens-/Typkollisionen mit `VideoOverlayCore` zu vermeiden. Die HUD-Views binden
  an `VideoOverlayCore.TelemetrySample`. `TelemetryFormat` wurde aus `ImportView`
  in eine geteilte Datei extrahiert und um die HUD-Helfer ergänzt (ein Formatter
  für Import-Tabelle **und** HUD).
- **2026-06-18** Phase 4: Statt der vom Design vorgesehenen progress-basierten
  Re-Interpolation über das Sample-Array bekommt das HUD den **bereits
  interpolierten `currentSample`** der App durchgereicht (zeit-/offset-basiert,
  mit Lücken-Snapping). So bleibt das Overlay deckungsgleich mit dem Sync-Offset.
  `progress` (0…1) wird aus der Telemetrie-Zeit berechnet und treibt nur noch den
  Mini-Karten-Marker; das Höhenprofil verortet seinen Marker ohnehin über die
  Distanz des aktuellen Samples.
- **2026-06-18** Phase 4: Datenlose Metriken werden **track-bezogen** (nicht
  sample-bezogen) ausgeblendet — `MetricAvailability` prüft, ob ein Feld im
  gesamten Track je einen Wert hat. So entfällt ein nie geführtes Feld komplett
  (statt „—"), aber ein kurzes `nil` während einer GPS-Lücke lässt den Slot
  bestehen (kein Flackern/Layout-Sprung). Konsistent mit der Phase-3-Maßgabe,
  dass eingebrannte leere Felder im Export sinnlos sind.
- **2026-06-18** Phase 5: **`AVAssetReader`/`AVAssetWriter`-Pull-Loop statt
  `AVVideoCompositing`.** Der `ImageRenderer` (SwiftUI→`CGImage`) ist
  `@MainActor`-gebunden; im Compositor-Callback der AVFoundation (eigene Queue)
  müsste man pro Frame synchron auf den MainActor blockieren (Deadlock-Gefahr).
  Der manuelle Reader/Writer-Loop läuft off-main und hüpft nur fürs Overlay-Rendern
  kurz zum MainActor → UI bleibt responsiv, Backpressure kooperativ via
  `Task.sleep`-Polling auf `isReadyForMoreMediaData`, Abbruch via
  `Task.checkCancellation()`.
- **2026-06-18** Phase 5: **Overlay-Cache zeit-gerundet** (`quantum` 0,1 s). Die
  Telemetrie ist ~1 Hz, das HUD ändert sich also kaum frameweise; 10 statt 30
  Renderings/s bei 30 fps sparen den teuersten Schritt ohne sichtbaren
  Marker-Versatz (Plan-Optimierung „Overlay nur bei Wertänderung neu rendern").
- **2026-06-18** Phase 5: **Audio-Passthrough** über `nil`-`outputSettings` an
  Reader **und** Writer-Input — keine Re-Kodierung, Originalspur 1:1. Container
  immer QuickTime (`.mov`), nimmt H.264 und HEVC verlustfrei auf.
- **2026-06-18** Phase 5: **Orientierung & Skalierung** über die
  `preferredTransform` der Videospur (für die Action-Cam-Fixtures Identity → No-op;
  für rotierte Quellen mit reiner Rotation korrekt). Ausgabegröße aspektgetreu aus
  der orientierungsbereinigten Quellhöhe (gerade Kantenlängen für den Encoder).
  Mögliche Reflexions-/Y-Flip-Fälle bei exotischen Transforms → Phase 6.
- **2026-06-18** Phase 6: **Projektformat `.voproj` = versioniertes JSON.** Das
  Modell (`ProjectDocument`) liegt in **Core** (rein Foundation, deterministisch
  testbar) und referenziert Dateien per **Bookmark + Pfad-Fallback** statt sie
  einzubetten — Projekt bleibt klein, findet Quellen auch nach Verschieben wieder.
  Bookmark-Erzeugung/-Auflösung in der App-Schicht (`ProjectFile`), normale
  Bookmarks (App nicht sandboxed). Persistiert bewusst nur **Dateien/Offset/Preset**
  (Plan-Vorgabe), nicht die Export-Settings. Format-Version wird beim Laden geprüft
  → klare Fehlermeldung statt Absturz bei neuerem Format.
- **2026-06-18** Phase 6: **Sync-Coverage-Warnung.** `sample(at:offset:)` hält
  außerhalb des Tracks stillschweigend die Endpunkte — ein eingefrorenes Overlay,
  das ein falsches Offset/eine falsche Datei verschleiert. Neuer pure-Core-Helfer
  `coverage(ofVideoDuration:offset:)` liefert den abgedeckten Anteil; der Editor
  warnt unter 50 %. Leerer Track / Dauer 0 → Coverage `1` (keine Fehlwarnung).
- **2026-06-18** Phase 6: **Overlay-Cache = Size-1-Memo statt Dictionary.** Der
  Export-Pull-Loop liest Frames streng zeitlich aufsteigend → ein bereits
  überschrittener Quantum-Key wird nie wieder angefragt. Ein unbegrenztes Dictionary
  hätte über die ganze (ggf. stundenlange) Quelle ein 4K-`CGImage` je 0,1 s
  festgehalten. Zusätzlich `nonisolated quantizedKey(...)`, damit der nebenläufige
  Export-Task den MainActor-Hop überspringt, solange das Overlay gleich bleibt.
  Der GPU-Composite bleibt der dominante Pro-Frame-Posten, wird aber nicht
  parallelisiert (Risiko für Farb-/Orientierungstreue > Nutzen).
- **2026-06-18** Phase 6: **App-Chrome ohne Asset-Katalog.** Da die App eine
  SwiftPM-Executable ohne Info.plist/`.icns` ist, wird das Dock-Icon zur Laufzeit
  programmatisch gezeichnet (`NSApplication.applicationIconImage`) und das
  Über-Fenster über das native `orderFrontStandardAboutPanel` befüllt. Ein echtes
  gebündeltes Icon/Notarisierung kommt erst mit einem späteren Xcode-Wrapper.
- **2026-06-18** Phase 7 (geplant): **Vertrieb über Developer ID + Notarisierung,
  NICHT Mac App Store.** Begründung: Direktvertrieb (eigene Seite/Gumroad) ohne
  Apple-Review, volle Marge, und vor allem **kein App-Sandbox-Zwang** — der in
  Phase 6 gebaute `ProjectFile`-Bookmark-Code (normale Bookmarks) bleibt damit
  gültig (MAS würde Security-Scoped Bookmarks + Entitlements erzwingen). Architektur
  bleibt **hybrid**: `Package.swift` als Quelle für `VideoOverlayCore` + Tests
  (CLI/CI), das Xcode-Projekt baut nur das App-Bundle. Das in Phase 6 zur Laufzeit
  gemalte Dock-Icon wird durch ein echtes Asset-Katalog-`.icns` ersetzt.
- **2026-06-18** Phase 7 (umgesetzt): **Xcode-Projekt via XcodeGen** statt
  handgepflegtem `.pbxproj` — `project.yml` ist deklarativ/versionierbar (konsistent
  mit der Phase-0-Begründung „kein `.pbxproj`-Merge-Schmerz"); das `.xcodeproj` ist
  git-ignored und jederzeit aus `project.yml` reproduzierbar. **Fallstrick:** Der
  XcodeGen-`info:`/`entitlements:`-Block *generiert* die Plists und überschreibt
  handgeschriebene UTType-/DocType-Deklarationen — daher werden Info.plist und
  Entitlements über die Build-Settings `INFOPLIST_FILE`/`CODE_SIGN_ENTITLEMENTS`
  nur **referenziert**.
- **2026-06-18** Phase 7: **SwiftPM-Executable-Produkt umbenannt** (`VideoOverlay`
  → `VideoOverlayApp`). Gleicher Name wie das Xcode-App-Target führte dazu, dass
  `xcodebuild` das Package-Executable (nacktes Mach-O, ohne Bundle/Info.plist/Icon)
  statt der `.app` baute. Targetname == Produktname löst die Kollision; lokaler Lauf
  jetzt `swift run VideoOverlayApp`.
- **2026-06-18** Phase 7: **Bundle-ID `de.julianmanke.videooverlay`** (persönliches
  Reverse-Domain, kein `com.jambit`). Vertrieb wie geplant Developer ID +
  Notarisierung, kein Sandbox. **Zertifikat-/Notar-Schritte sind nicht autonom
  machbar** (brauchen Apple-Account-Aktion + zweiten Mac) → vollständig in
  `docs/RELEASE.md` dokumentiert, `scripts/build-release.sh` automatisiert den Rest
  (Team-ID wird aus dem Developer-ID-Cert im Schlüsselbund auto-erkannt).
- **2026-06-17** Phase 0: **SwiftPM statt Xcode-Projekt** gewählt. Vorteile: Build/Test/Run
  komplett über CLI, sauber versionierbar (kein `.pbxproj`-Merge-Schmerz), `swift test`
  deckt die geforderten deterministischen Parser-Tests direkt ab. Trennung in Library
  (`VideoOverlayCore`, testbar, ohne UI) + Executable (`VideoOverlayApp`, SwiftUI). Bei
  Bedarf (Entitlements, App-Bundle, Notarisierung) später per Xcode-Projekt umhüllbar.

- **2026-06-18** Phase 8 (geplant): **Positionierung = freies Drag & Drop**
  (Nutzerwahl). Folge: Presets werden zu daten-getriebenen Vorlagen, `HUDOverlay`
  rendert aus einer `ModuleConfig`-Liste (Z-Order = Array-Reihenfolge) statt aus
  hart codierten Eck-Layouts.
- **2026-06-18** Phase 8: **Customization-Modell in Core**, Farben als RGBA-`Double`,
  Positionen **normiert (0…1)** — Foundation-only/deterministisch testbar,
  WYSIWYG zwischen Preview und Export über das geteilte `HUDOverlay`.
- **2026-06-18** Phase 8: **Phasenschnitt** — erst Datenpfad + Stil (8.1,
  risikoarm: Modell, `.voproj`-v2-Migration, Export-Verkabelung, Akzentfarbe/Größe/
  Deckkraft), dann der große Layout-Refactor + Interaktion (8.2) auf bereits
  verifizierter Persistenz/Export-Basis.
- **2026-06-18** Phase 8.1 (umgesetzt): **`customization` opt. in `ProjectDocument`,
  Container nehmen `theme` als Parameter.** Statt das Container-Theme weiter hart zu
  codieren (`HUDTheme.cleanMinimal` etc.) reicht `HUDOverlay` das via
  `HUDTheme.resolved(preset:customization:)` abgeleitete Theme durch — minimaler
  Eingriff, der den 8.2-Refactor (Dispatcher statt Container) vorbereitet.
  Panel-Deckkraft mappt auf die Deckkraft des dunklen Tints über dem Blur
  (`panelFill`), nicht auf das `Material` selbst (Blur bleibt erhalten).
  **Preset-Wechsel seedet `customization` still neu** (`didSet` → `.default`,
  offene Entscheidung (a) provisorisch im Sinne von 8.1/8.2); das explizite
  „Vorlage anwenden" mit Bestätigung ist für 8.4 vorgemerkt. `RGBAColor ↔ Color`
  über `NSColor(...).usingColorSpace(.sRGB)` (sRGB-normiert, kein Farbdrift).
- **2026-06-18** Phase 8.3 (umgesetzt): **Einheiten-Mathematik in Core, Anzeige
  rechnet zuletzt um.** Telemetrie bleibt intern SI (m/s, Meter); `UnitSystem`
  bekommt reine, deterministisch testbare Umrechner + Labels in Core
  (`UnitSystem+Convert.swift`), die App-Formatter und HUD-Views nutzen. **Offene
  Entscheidung (b) entschieden:** Die **Import-Tabelle bleibt metrisch** (Roh-
  Dateninspektion, unabhängig vom Overlay-Stil); das Einheitensystem wirkt nur im
  Overlay (Preview + Export, geteiltes `HUDOverlay` → WYSIWYG). **Tacho-Maximum
  kanonisch in km/h** gespeichert/beschriftet: der Gauge rechnet für die mph-Skala
  proportional um (Füllanteil ist einheiten-unabhängig), so vermeidet der Stepper
  Round-Trip-Rundungsdrift im persistierten `speedMaxKMH`.
- **2026-06-18** Phase 8.4 (umgesetzt): **Preset = Vorlage, kein stilles
  Überschreiben mehr.** Offene Entscheidung (a) zugunsten des empfohlenen
  Modells entschieden: Der `selectedPreset.didSet`, der `customization` still auf
  `.default` zurücksetzte (8.1/8.2-Provisorium), ist **entfernt**. Ein Preset ist
  jetzt eine **Vorlage**: `applyPreset(_:)` verwirft Stil + Layout **explizit**;
  der Editor-Picker fragt per `confirmationDialog` nach, sobald `isCustomized`
  (sonst Revert über das Custom-Binding, das `selectedPreset` erst nach Bestätigung
  setzt). **Granularer Reset** statt nur „alles": `resetStyle`/`resetLayout`/
  `resetModule`/`resetAll` (Layout-/Alles-Reset re-seedet im Editiermodus, sonst
  verschwinden die Drag-Handles bei leeren `modules`). Editiermodus-Onboarding als
  `LayoutEditHint` (einmalig via `@AppStorage`, analog `OnboardingHints`). Alles
  App-Schicht/UI → Testzahl unverändert (57).
- **2026-06-18** Phase 9 (geplant, Recherche): **Zweiter Sync-Mechanismus =
  gestuft (Zeitstempel → GPS-UTC → Kreuzkorrelation → GPS-Pfad).** Recherche der
  Marktführer (Telemetry Overlay/Extractor, `imu_video_sync`, Archinisis) zeigt:
  Verlässlichkeit kommt **nicht** aus Uhren-Korrektur, sondern aus eingebetteter
  Kamera-Telemetrie (gleiche Uhr/GPS-UTC) bzw. **Kreuzkorrelation** zweier
  Bewegungssignale (Video-Optical-Flow/IMU ↔ Telemetrie-Speed/Accel/Turn-Rate).
  Entscheidung: **universellen Kreuzkorrelations-Kern zuerst** (rein/Core/testbar,
  funktioniert mit jeder Kamera), eingebettete GPMF-Telemetrie als Ausbau. Voller
  Plan: `docs/AUTOSYNC.md`.
- **2026-06-18** Phase 9.1 (umgesetzt): **Bandpass ohne FFT** — als Differenz
  zweier gleitender Mittel (`smooth(narrow) − smooth(wide)`). Deterministisch,
  abhängigkeitsfrei und für die ~1-Hz-Telemetrie/~10-Hz-Video-Signale ausreichend;
  der im AUTOSYNC-Plan erwähnte FFT-Pfad bleibt eine spätere Optimierung für sehr
  lange Signale. **Konfidenz peak-getrieben, PSR nur als Straffaktor:** Messung an
  synthetischen Signalen zeigte, dass der **PSR bei reinem Rauschen *höher*** liegt
  als bei einem echten Treffer (das Maximum über ~2400 Lags ist konstruktionsbedingt
  mehrere σ über den Nebenmaxima). Ein hoher PSR taugt daher **nicht** als
  Gütesignal; die Peak-Höhe (für z-normierte Signale = Match-Güte) diskriminiert
  sauber (Treffer ≈1 vs. Rauschen ≈0,46). Formel `peak² · min(1, psr/3)`: Quadrat
  spreizt Treffer/Rauschen, der PSR-Gate zieht nur bei *kleinem* PSR (mehrdeutige/
  periodische Peaks) ab. **Test-Signale aperiodisch** (Gauß-Glocken statt
  Sinus-Summen), sonst aliasen quasi-periodische Signale auf falsche Lags.
- **2026-06-18** Phase 9.1: **`totalOffset` = `(detectedOffset ?? autoOffset) +
  manualOffset`.** Ein datenbasiert erkannter Versatz ersetzt den Zeitstempel-
  `autoOffset` als Basis, der manuelle Slider bleibt **additiver Override**. Ohne
  Detektion (`detectedOffset == nil`) ist das Verhalten unverändert → bestehende
  Aufrufer/Tests bleiben gültig.

## Offene Fragen / Risiken

- ~~FIT-Parsing-Lib: `FitDataProtocol` vs. Garmin FIT SDK.~~ **Entschieden (Phase 1):
  `FitDataProtocol`** — parst die Fixture sauber, kein C-Bridge nötig.
- Export-Performance bei 4K: Pro-Frame-ImageRenderer könnte zum Flaschenhals werden →
  ggf. Overlay nur bei Sample-Änderung neu rendern + auf Metal-Compositing setzen.
- GPS-Lücken/Ausreißer: Glättung (Kalman/Moving-Average) ggf. nötig.
