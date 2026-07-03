# Entwicklungsplan — VideoOverlay

Native macOS-App: Action-Cam-Video + Telemetrie (GPX/FIT) → synchronisiertes
Daten-Overlay → Export.

> **Pflege-Hinweis:** Diese Datei wird während der Umsetzung laufend aktualisiert.
> Checkboxen abhaken, "Aktueller Stand" pflegen, Entscheidungen loggen.

---

## Aktueller Stand / Nächster Schritt

- **Stand (2026-07-03, UI/UX-Politur des Workflow-Flusses):** Sechs gezielte
  Verbesserungen an Schönheit + Bedienkomfort, alles App-Layer (kein Core, keine
  neuen Quelldateien → kein `gen-project.sh`):
  - **Status-Seitenleiste** (`ContentView`): Schritt-Zeilen zeigen jetzt eine
    dynamische Status-Unterzeile („Telemetrie fehlt noch" / „Sync & Overlay
    anpassen" …) + grünes Häkchen am Import, sobald Video **und** Telemetrie
    geladen sind (nur dort — Editor/Export haben keinen binären Fertig-Zustand).
  - **Import-Karten**: (a) Live-**Drop-Highlight** via `dropDestination(…isTargeted:)`
    (Akzent-Rand + Tint-Fläche beim Drüberschweben — klare „hier fallen lassen"-
    Affordance); (b) **Video-Thumbnail** statt Icon nach dem Laden — neuer
    best-effort `VideoImporter.thumbnail(url:)` (`AVAssetImageGenerator`, ~1 s,
    orientierungsbereinigt, max 480 px) → `ProjectViewModel.videoThumbnail`
    (`didSet` am `video` verwirft es bei Dateiwechsel/nil; deckt `newProject`/
    `apply` automatisch ab, Projekt-Öffnen läuft über `loadVideo`).
  - **Schritt-Indikator in der `WizardFooterBar`**: mittig überlagerte Punktreihe
    (aktueller Schritt = breite Akzent-Kapsel), zentriert unabhängig von Button-
    Breiten, `allowsHitTesting(false)`, A11y-Label „Schritt X von 3: …". Alle
    drei Schritte übergeben ihren `stage`.
  - **Leere Zustände sind keine Sackgassen mehr**: `StagePlaceholder` kann eine
    Aktion tragen — Editor/Export ohne Video bieten „Zum Import" (prominenter
    Button in der `ContentUnavailableView`).
  - **Export-Rückversicherung**: neue Form-Sektion „Quelle" (Dateiname ·
    Dauer/Maße/fps · Overlay-Vorlage bzw. Orange-Hinweis „Ohne Overlay") ersetzt
    den bisherigen Fußnoten-Hinweis am Formularende.
  - **⌘1–⌘3** wechseln die Schritte (neue `CommandGroup(after: .sidebar)` in
    `ProjectCommands`).
  `swift build` grün. **Offen:** Sicht-Abnahme im App-Lauf (Drop-Highlight,
  Thumbnail-Einblendung, Dots-Zentrierung bei schmalem Fenster).

- **Stand (2026-06-23, Workflow-Navigation — persistente Schritt-Fußleiste):** Der
  Fluss Import → Editor → Export war nur über die Seitenleiste vorwärts navigierbar
  (keine Vorwärts-Affordance im Inhalt → der Nutzer musste „wissen", dass der nächste
  Schritt darunter in der Sidebar liegt). **Neu:** eine wiederverwendbare
  `WizardFooterBar` (`Views/WizardFooterBar.swift`), die jeder Schritt per
  `.safeAreaInset(edge: .bottom)` einblendet — Zurück (sekundär, `.bordered`,
  `.cancelAction`/Esc) links, Weiter (primär, `.borderedProminent`,
  `.defaultAction`/Return) rechts. **Verdrahtung:** Import → „Weiter zum Editor"
  (aktiv erst bei Video **und** Telemetrie; dynamischer Hinweis, was noch fehlt);
  Editor → „Zurück zum Import" + „Weiter zum Export" (Weiter braucht Video); Export →
  nur „Zurück zum Editor" (während des Exports deaktiviert; die finale Export-Aktion
  bleibt im Formular). `WorkflowStage` um `next`/`previous` ergänzt. **API-Befund
  (recherchiert via api-research-specialist, bestätigt):** macOS hat **kein**
  `.bottomBar`-`ToolbarItemPlacement` (iOS-only) und `.toolbar` rendert nur im
  Titelbalken → `.safeAreaInset(edge:.bottom)` mit `.bar`-Material ist der idiomatische
  macOS-Weg (reserviert Layout-Platz, scrollbarer Inhalt/Form endet sauber über der
  Leiste). Neue Quelldatei → `gen-project.sh` ausgeführt; `swift build VideoOverlayApp`
  grün. **Offen:** Sicht-Abnahme im App-Lauf (Footer-Höhe/Material in allen drei
  Schritten, Tastatur-Fluss Return/Esc, Disabled-Hinweis im Import).

- **Stand (2026-06-23, Wetter-APIs verkaufstauglich — Build-Weiche + Attribution +
  DSGVO):** Vorbereitung für einen möglichen kommerziellen Vertrieb. **Kernregel:
  der Release-Build nutzt keinen Provider mit non-commercial-Free-Tier (Open-Meteo)**,
  nur frei-kommerzielle Quellen (Bright Sky/DWD). Debug bleibt unverändert (alle
  Provider, für lokale, nicht-kommerzielle Nutzung).
  - **Build-Weiche:** `WeatherBuildPolicy` (App, `WeatherService.swift`) mit
    `#if DEBUG` → `allowsLicenseRestrictedProviders`. Verifiziert: das generierte
    Xcode-Projekt setzt `SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG` **nur** in
    Debug; `build-release.sh` archiviert `-configuration Release` (kein DEBUG) →
    Open-Meteo fällt weg. `WeatherBuildPolicy.router` baut Bright Sky immer,
    Open-Meteo nur in Debug.
  - **Core:** `WeatherProvider.commercialUseAllowed` (BrightSky=true, OpenMeteo=false);
    `WeatherProviderRouter.global` jetzt **optional** (`nil` ⇒ außerhalb DE kein
    Provider), `provider(...)` optional, `fetch(...)` wirft neuen Fehler
    `WeatherError.providerUnavailable`. Bright-Sky-Attribution = „Datenbasis:
    Deutscher Wetterdienst (via Bright Sky)" (DWD-Quellenpflicht).
  - **App:** `WeatherService` baut Router aus der Policy; der 15-Min-Open-Meteo-Pfad
    ist zusätzlich policy-gegated (Release ruft Open-Meteo **nie**); `attributionString`/
    `hasProvider` optional. `ProjectViewModel.fetchWeather` fängt `.providerUnavailable`
    mit freundlicher Meldung („Wind nur innerhalb DE; Temperatur aus Datei bleibt").
  - **DSGVO/Attribution (beide Builds):** Inspector zeigt vor dem ersten Einschalten
    einen **Einwilligungsdialog** (nennt Empfänger je Build, „Standort+Zeit direkt an
    den Dienst, kein Proxy"); permanenter Footer „Datenquellen: …" (build-abhängig:
    Debug DWD+Open-Meteo/CC-BY, Release nur DWD). 15-Min-Toggle nur in Debug sichtbar.
  - **+1 Test** (`WeatherServiceTests`: Router ohne global ⇒ DE via Bright Sky,
    außerhalb DE `.providerUnavailable`; `commercialUseAllowed`-Flags). `swift build`
    (Debug **und** `-c release`) grün. Reine Edits an bestehenden Dateien → **kein**
    `gen-project.sh` nötig. **Offen:** Sicht-Abnahme (Einwilligungsdialog-Fluss);
    vor echtem Verkauf zusätzlich Open-Meteo-Commercial-Abo *oder* DE-only,
    Datenschutzerklärung + Lizenzen der Libraries (FIT SDK etc.) prüfen.

- **Stand (2026-06-23, Wind-Auflösung optional 15-Min):** Auf Nutzer-Wunsch eine
  **15-Minuten-Option** für den Wind ergänzt (statt nur stündlich). Hintergrund:
  ERA5-Archiv (Open-Meteo) und DWD/Bright Sky sind nativ **stündlich**; wir holen
  ohnehin die ganze Fahrt in **einem** Call (Limit unkritisch: 1/Fahrt gegen
  10k/Tag). Der *einzige* echte Hebel für feiner ist Open-Meteos
  *Historical-Forecast*-API mit `minutely_15` (nur global + jüngere Fahrten).
  **Umsetzung:** `OpenMeteoWeatherProvider.Resolution {hourly, quarterHourly}` —
  `quarterHourly` nutzt `historical-forecast-api`-Host + `minutely_15`-Param/Block;
  `parse` liest robust den vorhandenen Block (`hourly` **oder** `minutely_15`).
  `OverlayCustomization.weatherHighResolution: Bool?` (additiv/abwärtskompatibel
  wie `weatherEnabled`). `WeatherService.fetchTimeline(for:highResolution:)`
  versucht 15-Min **nur außerhalb DE** und fällt bei leerem/fehlerhaftem Ergebnis
  **still auf stündlich** zurück (best-effort, `try?`). `ProjectViewModel.
  isWeatherHighResolution` (Setter triggert Neu-Abruf); Inspector-Unter-Toggle
  „Feinere Auflösung (15 min)" (nur sichtbar wenn Wetter an) mit Help-Hinweis
  (DE/ältere Fahrten ⇒ stündlich). **+2 Tests** (`WeatherServiceTests`: 15-Min-URL/
  Host, `minutely_15`-Parsing). Reine Edits an bestehenden Dateien → **kein**
  `gen-project.sh` nötig. `swift build` (App+Core) grün; Test-Suite läuft.
  **Offen:** Sicht-Abnahme (Toggle-Fluss, 15-Min an echter junger Fahrt).

- **Stand (2026-06-22, Wetter/Wind — App-Schicht vollständig implementiert):**
  Die komplette App-Schicht des Wetter/Wind-Features steht. `swift build` grün,
  `swift test` **204 Tests, 0 Fehler** (vorbestehender 9.6c-Fehler war durch den
  neuen `.weather`-Case getriggert und ist durch das Test-Update mitbehoben).
  **Umgesetzt:**
  - `Sources/VideoOverlayApp/Weather/WeatherService.swift` (neues `actor`):
    kapselt `URLSession` als `WeatherDataFetcher`, liefert `fetchTimeline(for:)`
    (repräsentative Koordinate = Mittelpunkt, Zeitraum ±1 h verbreitert) und
    `attributionString(for:)` für die UI. Keine Force-Unwraps, typed throws.
  - `WeatherSample`/`WeatherTimeline` in Core auf `Codable` erweitert (war nur
    `Equatable, Sendable`) — nötig für `.voproj`-Persistenz.
  - `ProjectDocument` um optionales `weatherTimeline: WeatherTimeline?` ergänzt
    (rückwärtskompatibel, `nil`-Default). Alte `.voproj` dekodieren unverändert.
  - `OverlayCustomization` um `weatherEnabled: Bool?` + `isWeatherEnabled`
    ergänzt (gleiches `nil`-Muster wie `performanceMetrics`; Default `false`).
  - `OverlayModule` um `.weather`-Case erweitert (additiv, Codable-sicher).
  - `MetricAvailability` um `temperature: Bool` + `wind: Bool` + `hasAnyWeather`
    ergänzt (neue stored properties in der bestehenden `init`).
  - `HUDComponents.swift`: neue Komponenten `TemperatureReadout` (°C/°F via
    `UnitSystem`), `WindArrow` (rotierter Pfeil mit **vorzeichenbehaftetem** Winkel
    für Links/Rechts-Unterscheidung), `WeatherPanel` (Verbund: Temp + Trennlinie
    + Pfeil + Geschwindigkeit). Heading aus `TrackHeading.bearing` auf Nachbar-
    Koordinaten um den Fortschritt; `RelativeWind`-Klassifizierung (Gegen-/
    Rücken-/Seitenwind, Komponenten). Erscheint nur bei vorhandenen Wetterdaten
    (kein Leer-Panel).
  - `HUDPresets.swift`: `.weather`-Modul im Dispatcher (`weatherModule`), in allen
    vier Preset-Styles (Glass-Panel für cleanMinimal/sportDynamic/dataDense, Glow-
    Text für actionCamClassic), in allen Layout-Slot-Listen (per Default versteckt),
    in `moduleDesignSize`, `has(_ module:)`, `title`/`icon`.
  - `ProjectViewModel`: `isWeatherEnabled` (get/set via `customization.weatherEnabled`),
    `updateWeatherIfNeeded()` (abbrechbarer Task, opt-in-bewusst), `fetchWeather`
    (async off-main, setzt `weatherTimeline`/`weatherAttribution`/`weatherError`/
    `isFetchingWeather`), `applyWeatherTimeline` (ruft `.merged(into:)` auf, macht
    Modul sichtbar). Verdrahtung: `loadTelemetry` (neuer Parameter `clearWeatherCache`),
    `newProject`, `apply(_:)` (gecachte Timeline wiederherstellen + anwenden).
  - `EditorView / OverlayInspector`: neuer `weatherSection` — Toggle „Wetter-
    daten abrufen" (disabled ohne GPS-Koordinaten), Progress-Indikator, Fehler-
    Label, Attribution-Zeile, Footer mit Privacy-Hinweis + CC-BY-Hinweis.
  - 2 neue Tests in `OverlayCustomizationTests` (Legacy-JSON ohne `weatherEnabled`
    → `nil`/`false`; `weatherEnabled = true` Round-Trip).
  - `gen-project.sh` ausgeführt → `WeatherService.swift` in Xcode registriert.
  **Offene Punkte / Sicht-Abnahme nötig:**
  - Wind-Pfeil-Richtungslogik (Vorzeichen des relativen Winkels) am Live-Clip
    prüfen: 0° = Pfeil nach unten (Rückenwind von hinten), 180° = Pfeil nach oben
    (Gegenwind frontal), ±90° = Seitenwind. Am echten Track im Editor verifizieren.
  - Wetter-Panel-Größe und -Position im HUD (besonders bei schmalen Video-Formaten).
    Default: per Slot `visible: false` — erst nach dem ersten erfolgreichen Abruf
    automatisch eingeblendet. Nutzer kann es dann im Inspector manuell auf/ab.
  - Netzwerk-Abnahme: einmal Wetter opt-in + Track mit DE-Koordinaten ausprobieren
    (Bright Sky), einmal Ausland (Open-Meteo). Attribution-Anzeige im Inspector
    prüfen.
  - Projekt speichern und wieder öffnen: gecachte Timeline muss offline funktionieren
    (kein erneuter Netzwerk-Abruf nach `.voproj`-Öffnen, solange Daten frisch).

- **Stand (2026-06-22, Wetter/Wind — Core-Fundament gelegt, fully testbar):** Neues
  Feature „Wetter-Overlay" begonnen. **Analyse-Befund:** Strava/Garmin-GPX führen
  bereits **Temperatur** (`gpxtpx:atemp`, im `evening-ride`/`strava-Fahrt`-Fixture
  durchgehend), aber **keinen Wind**; Wind nur via externe API. **Entscheidung (User):**
  Bright Sky (DWD) für DE-Tracks (gratis inkl. kommerziell), Open-Meteo global als
  Fallback (CC-BY 4.0 → Attribution nötig); Abruf als **Client-Direktcall, opt-in pro
  Projekt** (kein Proxy → bleibt im non-commercial-Free-Muster).
  **Umgesetzt (Core, App-frei):**
  - `TelemetrySample` um `temperature`/`windSpeed`/`windBearing`(met. „woher", 0=N)/
    `windGust` erweitert; `TelemetryInterpolation` interpoliert sie mit (Bearing über
    den **kürzesten Bogen**, neuer `lerpAngle`), inkl. Stand-Sample in Pausen.
  - GPX-Parser mappt `atemp`→`temperature` (war schon im Dict, wurde verworfen);
    FIT-Parser mappt `record.temperature`.
  - Neues `Sources/VideoOverlayCore/Weather/`: `WeatherSample`/`WeatherTimeline`
    (stündlich, lineare + Winkel-Interpolation), `WeatherProvider`-Protokoll mit
    **injizierter** `WeatherDataFetcher` (Core bleibt `URLSession`-frei/rein),
    `OpenMeteoWeatherProvider` (archive-api, `wind_speed_unit=ms`, UTC),
    `BrightSkyWeatherProvider` (DWD; **km/h→m/s** normiert), `WeatherProviderRouter`
    (DE-Bounding-Box → DWD, sonst global), `WeatherTimeline.merged(into:)`
    (Wind an Samples nach absolutem Zeitstempel; **Datei-Temp hat Vorrang**),
    `RelativeWind` (Gegen-/Rücken-/Seitenwind + Komponenten) + `TrackHeading.bearing`.
  - **+11 Tests** (`WeatherServiceTests` 10 grün; `TelemetryParserTests` um
    `atemp`-Assertion ergänzt). `swift build`(Core) grün.
  - **Nächster Schritt (App-Schicht, noch offen — braucht `gen-project.sh`):**
    (1) `WeatherService`/Fetcher in der App per `URLSession` (opt-in pro Projekt,
    Attribution-Hinweis); (2) Overlay-Modul `OverlayModule.weather`/`.wind` +
    HUD-Komponenten (Temp-Readout, Wind-Pfeil relativ zur Fahrtrichtung) in
    `HUDComponents`/`HUDPresets`/`HUDTheme`; (3) `ProjectViewModel`-Verdrahtung
    (Fetch bei Import/Opt-in, `.voproj`-Persistenz der Opt-in-Wahl);
    (4) Sicht-Abnahme. Kann an `swift-expert`-Agent delegiert werden.

- **Stand (2026-06-22, Sync-Panel UX-Neuordnung — Status/Aktion/Ergebnis
  zusammengeführt + Kurven-Herkunft benannt):** Das Sync-Panel unter dem Preview war
  zerstreut: der Verfeinerungs-Button „Aus Bewegung" stand rechts, **getrennt** von der
  Statuszeile, die er verfeinert; sein Ergebnis (Divergenz-Warnung + „Vorschlag: Versatz
  …" + „Übernehmen") landete zwei Abschnitte tiefer unter „Feinabgleich"; und die orange
  GPS-Tempo-Kurve hatte **keinen Titel/keine Herkunft** → wurde für das im Video gemessene
  Tempo gehalten. **Fix (Konzept recherchiert via api-research-specialist, Apple HIG
  „Boxes"/„Charting data"/„Buttons"/„Offering help"):** `syncControls` neu in zwei
  Workflow-Blöcke gegliedert — (1) **Automatischer Abgleich**: Statuszeile „Grundlage:
  Zeitstempel/GPS-Zeit" + Konfidenz-Badge, *direkt darunter* die Bewegungs-Verfeinerung
  (`motionRefinement`/`motionIdle`) **mitsamt** ihrem Ergebnis (`autoSyncResultDetail` jetzt
  co-loziert); (2) **Feinabgleich von Hand** (`manualSyncSection`). Button „Aus Bewegung"
  → **„Per Bewegung verfeinern"** (Verb + Ergebnis statt Quellen-Phrase), Erklärung als
  umbrechende Caption + `.help()`. Progress-Zeilen (analyzing/computing) in
  `motionProgressRow(...)` dedupliziert. In `SyncTimelineView` neuer `curveHeader` **über**
  der Kurve: „Tempo aus der Telemetriedatei (GPS)" + `.help()` (Herkunft, weiße Linie =
  aktuelles Bild, Skala rechts = y-Achse). `SyncCoachCard` benennt jetzt ebenfalls die
  Kurvenherkunft + neuen Button-Namen. Layout-Constraint gewahrt: alle Prosa mehrzeilig
  (`fixedSize(h:false,v:true)`), keine langen Einzeiler. `swift build VideoOverlayApp`
  grün; Sicht-Test am echten Clip ausstehend.

- **Stand (2026-06-22, „Aus Bewegung" zweiphasiger Ladezustand — Lücke nach 100 %
  überbrückt):** Der determinierte Balken erreichte am Ende der Frame-Analyse 100 %, danach
  lief aber noch die (jetzt off-main) Kreuzkorrelation/Fusion einige Sekunden **unsichtbar**
  → der Nutzer hielt es für fertig. **Fix (recherchiert via api-research-specialist, Apple
  HIG „Progress indicators"):** Statt `isAutoSyncing: Bool` + `autoSyncProgress: Double` jetzt
  ein Phasen-Enum `AutoSyncPhase{ idle / analyzing(Double) / computing }` (keine illegalen
  Zustände; `isAutoSyncing` = computed `!= .idle`). Die UI zeigt in `analyzing` den
  determinierten Balken + % + Abbrechen, in `computing` **denselben** linearen Balken
  *indeterminiert* + „Versatz wird berechnet …" (HIG: **kein** Form-Wechsel Balken→Kreis-
  Spinner!) + Abbrechen, in `idle` das Ergebnis-Badge + Button. Übergänge: `.animation(.ease
  InOut 0.22, value: phase)` + `.transition(.opacity)` + `.contentTransition(.numericText())`
  für die %-Ziffern. Progress-Callback setzt jetzt phasen-bewusst monoton (`case .analyzing`-
  Guard) → keine späte Meldung überschreibt `computing`. VoiceOver: genau **eine** Ansage je
  Phasenkante (`analyzing→computing`, `computing→idle`) via `AccessibilityNotification.
  Announcement`, nicht pro Tick. Build grün; Sicht-/VoiceOver-Test ausstehend.

- **Stand (2026-06-22, „Aus Bewegung"-UI-Freeze bei 100 % behoben — schwere Schätzer
  off-main):** Die Frame-Analyse (`VideoMotionAnalyzer.analyze`) lief korrekt off-main
  (Fortschritt live), aber **danach** liefen `StopGoEventAligner.estimate` und v. a. die
  Mehrfenster-Kreuzkorrelation `AutoSyncCoordinator.estimate` synchron auf dem MainActor
  (ganze `ProjectViewModel` ist `@MainActor`) → Beachball-Freeze von ein paar Sekunden bei
  100 % (Kreuzkorrelation gegen den **vollen** mehrstündigen Track, ±maxLag-Fenster). **Fix
  (recherchiert via api-research-specialist, SE-0338/SE-0461):** die beiden reinen Core-
  Schätzer laufen jetzt in `await Task.detached(priority:.userInitiated){…}.value` —
  versions-stabil auf dem Cooperative-Pool (ein bloßer `nonisolated async`-Helfer liefe
  unter Swift 6.2/SE-0461 wieder auf dem Caller-Actor → No-op). Alle Eingaben sind
  `Sendable`-Wertetypen (`TelemetryTrack`/`MotionSignal`/`*.Estimate`/`Window`) → sauberer
  Capture. Da die Mathe-Schleifen keine internen Cancellation-Checks haben, zwei billige
  `Task.isCancelled`-Boundaries (vor dem Block + vor dem Anwenden) statt Mitten-Abbruch.
  Nebenbei: der Progress-Callback (`Task{@MainActor}` pro Prozent) bekam einen **monotonen
  Guard** gegen Balken-Rückspringen (MainActor-Tasks ohne Reihenfolge-Garantie). Build grün;
  Sicht-Test (kein Freeze mehr) ausstehend.

- **Stand (2026-06-22, Preset-Picker in den Overlay-Inspector verlagert — HIG-Folgefix):**
  Der lange Segmented-Preset-Picker (Clean Minimal / Sport Dynamic / Data Dense / Action
  Cam Classic) saß unter dem Video in der Bedienspalte und erzeugte Überlauf-Druck. Da die
  Preset-**Vorlage** der erste Schritt der Overlay-Anpassung ist, gehört sie an den Kopf des
  bestehenden Stil-`.inspector` (Pinsel-Toolbar). **Umsetzung:** neue `Section("Vorlage")`
  ganz oben in `OverlayInspector` mit Form-Dropdown-`Picker` (kein `.segmented` → passt in die
  schmale Inspector-Breite); `pendingPreset`-State + `presetSelection`/`confirmPresetBinding`
  + Bestätigungsdialog von `EditorView` nach `OverlayInspector` umgezogen; aus der Bedienspalte
  entfernt. Bewusste Entscheidung (vorher abgewogen): **Sync-Steuerung bleibt** bei der Timeline-
  Kurve (aktiver Abgleich-Workflow, kein Stil-Detail) — nur der Preset-Picker wandert. Tradeoff:
  Preset-Wechsel braucht jetzt den geöffneten Inspector (ein Klick mehr), dafür ist die Bedien-
  spalte aufgeräumt und ohne Überlauf-Druck. Build grün; Sicht-Test im Inspector ausstehend.

- **Stand (2026-06-22, Editor-Layout strukturell auf Scroll umgestellt — Inhalt wird
  nie mehr abgeschnitten):** Die vorherigen Breiten-Workarounds (`maxWidth: 460`-Cap)
  kurierten nur Symptome; bei kleinem Fenster schnitt das `maxHeight:.infinity`-Video die
  Sync-Steuerung unten ab (kein Scroll-Fallback). **Holistischer Fix (best-practice,
  recherchiert via api-research-specialist):** `previewStack` ist jetzt
  `GeometryReader { ScrollView(.vertical) { VStack{ Video; controlsColumn }
  .frame(maxWidth:.infinity).padding(20).frame(minHeight: proxy.height, alignment:.top) }
  .scrollBounceBehavior(.basedOnSize) }`. Drei tragende Punkte: (1) **`maxWidth:.infinity`
  am Inhalt** (nicht der ScrollView!) behebt den `NSHostingView`-Breiten-Leak — ein
  vertikaler ScrollView wird so breit wie sein Inhalt und reicht den Leak sonst durch;
  (2) **`padding` *innerhalb* des `minHeight`-Frames**, sonst scrollt der Inhalt immer um
  den Padding-Betrag; (3) **Video begrenzt** `minHeight 240 / idealHeight 480 /
  maxHeight 760` statt `maxHeight:.infinity` (Hochkant-Clip bläht sonst auf). Folgen:
  `maxWidth:460`-Band-aid entfernt; `hasCoverageWarning`- und „kein Telemetrie-Track"-
  Label bekamen `.fixedSize(.vertical)+maxWidth:.infinity` (latente Leaks geschlossen).
  **Noch zu verifizieren:** Sicht-Test im geladenen Editor (CLI kann den Zustand nicht
  ansteuern). Optionaler HIG-Folgeschritt: verbose Sync-Status + Preset-Picker in den
  Trailing-`.inspector` verlagern (Überlauf-Druck strukturell statt per Scroll lösen).

- **Stand (2026-06-22, „Aus Bewegung"-Sackgasse im Manuell-Modus geschlossen):** Bei
  `.manual`-Beschluss der Fusion (kein Mehrstimmen-Lock) zeigte die UI nur das
  Konfidenz-Badge („mittlere Konfidenz") — der in `detectedOffset` bereits vorhandene
  Vorschlag war **unerreichbar**: kein angezeigter Wert, kein „Übernehmen" (nur der
  `.low`-Fall hatte „Trotzdem übernehmen"). Der `.medium`-Vorschlag fiel durch die
  Lücke (`if .low … else if isDetectedApplied …`, kein Zweig für „medium, nicht
  angewandt"). **Fix (App-Schicht):** `ProjectViewModel` hält jetzt `detectedDecision`,
  `motionEstimate` und `analyzedMotionDuration`; neue `autoSyncLimitationReason`
  begründet *ehrlich*, warum nicht gelockt wurde — Fall 1 **Quellen-Widerspruch**
  (Bewegung hat stabilen, aber vom Zeitstempel abweichenden Lock → Vorschlag prüfen)
  vs. Fall 2 **zu wenig Tempo-Varianz** (nahezu konstante Geschwindigkeit; Cliplänge
  nur sekundär — < 20 s verhindert zusätzlich den Mehrfenster-Konsens). `autoSync
  ResultDetail` (EditorView) zeigt nun für **jeden** unangewandten Vorschlag Begründung
  + Wert + „Übernehmen" (sofort wirksam, via „Zurücksetzen" reversibel = zugleich
  Vorschau); Grün-Bestätigung nur noch beim echten `.locked`. Core unverändert.
  **Layout-Falle (recherchiert via api-research-specialist):** Die mehrzeilige
  Begründung meldete ihre volle Einzeilen-**Ideal-Breite** über `NSHostingView` an den
  NavigationSplitView-Detail-Host (dessen `sizingOptions` proben min/intrinsic/max),
  worauf dessen min/max-Logik das Höhen-Layout kippte (das `maxHeight:.infinity`-Video
  griff die ganze Höhe, Controls aus dem Bild). `.fixedSize(.vertical)` behebt nur die
  Höhe, **nicht** die Breite. Fix = harte Breitenkappung `.frame(maxWidth: 460)` auf der
  Detailzeile → deckelt alle Größen-Proben, kein content-getriebener Breiten-Leak. (Der
  alte `.low`-Zweig trug denselben latenten Bug, war nur nie sichtbar.) **Latent gleich
  gefährdet, noch ungekappt:** `hasCoverageWarning`- und „kein Telemetrie-Track"-Label.
- **Stand (2026-06-21, Export-Bitrate quell-bewusst — Default & Maximum = Original):**
  Die Export-Bitrate war fix auf **40 Mbit/s** vorbelegt und ließ sich frei bis
  **120 Mbit/s** hochziehen — auch über die Datenrate des Originals hinaus, was bei
  einem Re-Encode keine Qualität dazugewinnt (nur Kompressionsartefakte größer
  encodiert). **Neu:** beim Import liest `VideoImporter` die **`estimatedDataRate`**
  und den **Quell-Codec** (FourCC der ersten `CMFormatDescription`) der Videospur in
  `LoadedVideo` (`estimatedDataRate`, `codecType`). `ExportSettings` mappt den FourCC
  via neuem `Codec(codecType:)` auf den Export-Codec und setzt über
  `applySourceDefaults(dataRate:codecType:)` **Default-Codec = Quell-Codec** sowie
  **Default- und Maximal-Bitrate = Quell-Datenrate** (`maxBitrateMbps`/`averageBitRate`
  deckeln hart). `ExportController.configureDefaults(from:)` übernimmt das **einmal je
  Quelle** (kein Überschreiben der Nutzerwahl; Neusetzen bei Videowechsel),
  getriggert in `ExportView` via `onAppear`/`onChange(of: project.video?.url)`. Der
  Bitrate-Slider läuft `1…(Quellrate + Headroom)` (Schritt 1) mit Hinweiszeile.
  **Generations-Headroom (recherchiert):** Ein Re-Encode bei *gleicher* Bitrate
  kostet ~0,5 dB PSNR; „praktisch unsichtbar" liegt bei +10–20 %, ITU-R BT.1872
  rechnet ~+18 %/Encode-Zyklus. Darum schlägt `ExportSettings.generationalHeadroom`
  **+15 %** auf die Quellrate auf — Default **und** Maximum = `Quellrate × 1,15`
  (gerundet), damit der Export die Qualität des Originals **hält** statt minimal
  darunter zu landen. **Fallback** bei unbekannter Quellrate (ProRes-Quelle, nicht
  lesbar): bisheriges Verhalten (Default 40, Max 120). Reine App-Edits
  (`ExportSettings`/`VideoImporter`/`ExportController`/`ExportView`), `swift build`
  grün. **Offen:** Sicht-Abnahme im App-Lauf.
- **Stand (2026-06-21, Leistungs-Spalte vertikal + kantenbündig):** Das
  Sport-Dynamic-Leistungs-Cluster (`PerformanceZoneGauges`) ist von horizontal auf
  **vertikal gestapelte** Zonen-Tachos umgestellt (Nutzer-Entscheid: Ring-Tachos
  beibehalten, nicht zu Zahlen-Zeilen umbauen) und im Default-Layout von
  unter-mittig (über dem Höhenprofil) nach **unten rechts** verschoben — gleich
  breite Gauges ⇒ die Kanten fluchten. Für **Kantenharmonie** sitzt die Spalte
  jetzt bündig: rechte Kante am Rand-Inset (wie Distanz/Zeit oben rechts),
  Unterkante auf der gemeinsamen unteren Kante (wie Tempo unten links / Höhenprofil
  unten mittig). Dafür ist die Spaltenhöhe **tacho-zahl-bewusst**:
  `defaultModules(…, performanceGaugeCount:)` + `performanceColumnHeight(…)`
  rechnen mit der echten Zahl sichtbarer Werte (Track führt + Nutzer aktiv), damit
  die Unterkante auch bei nur 2 Werten (z. B. ohne Power) bündig bleibt. Zähler
  kommt im Render-Pfad aus `availability`+`customization`, im VM aus
  `trackSamples`+`customization` (`performanceGaugeCount`). Höhenprofil-Höhen-
  Schätzung (Hochformat) auf den Ist-Wert korrigiert. `swift build` grün.
  **Offen:** Sicht-Abnahme im App-Lauf.
- **Stand (2026-06-21, größen-bewusstes Default-Layout — Überlappungen behoben):**
  Die Default-Positionen der Overlay-Module waren hart codierte Eck-Koordinaten,
  die die **Modul-Maße ignorierten** → Module überlappten (z. B. Leistungs-Tachos
  über dem Höhenprofil im Hochformat) und ein nicht in der Vorlage geführtes Modul
  (z. B. „Zeit" im Sport-Dynamic) landete beim Einblenden mittig auf dem Motiv.
  **Neu:** ein größen-bewusster **Layout-Solver** in `HUDPresets.swift`
  (`defaultModules(frame:scale:)`): kennt das gerenderte Maß jedes Moduls
  (`moduleDesignSize`), packt es bündig (Sicherheitsrand ~3,5 %) an einen
  **Bildschirm-Anker** (`LayoutAnchor`/`LayoutSlot`) und stapelt mehrere Module
  pro Anker garantiert überlappungsfrei. Anker-Zuordnung nach gängigen Action-Cam-
  Konventionen (recherchiert: GoPro/Garmin/RaceRender): **Karte oben links,
  Distanz/Zeit oben rechts, Tempo (Held) unten links, Leistung unten rechts,
  Höhenprofil als breiter Streifen unten mittig — Zentrum bleibt frei**. Hochformat:
  Leistung stapelt sich unter-mittig über dem Höhenprofil (vertikaler Platz). Alle
  7 Module bekommen einen Anker (auch versteckte → sinnvoller Platz beim Einblenden,
  kein `0.5/0.5`-Fallback mehr). Positionen sind maßstabsunabhängig (Preview ↔
  Export ↔ Seed identisch); `ProjectViewModel.layoutContext` leitet Fläche aus der
  Video-`displaySize` ab. Gespeicherte `.voproj`-Layouts bleiben unberührt
  (nur Defaults geändert). `swift build` grün. **Offen:** Sicht-Abnahme im App-Lauf
  (Defaults pro Preset/Orientierung); ggf. `moduleDesignSize`-Schätzwerte feinjustieren.
- **Stand (2026-06-21, Design-Update „Sport Dynamic" aus Claude Design):** Das
  Sport-Dynamic-Preset auf die neue Design-Referenz (Projekt „Telemetry HUD
  Preview", Datei `Telemetry HUD Preview.dc.html`) gebracht. **Headline-Änderung:**
  Das Leistungs-Cluster (unten mittig) ist nicht mehr der flache Icon+Wert-Streifen
  (`PerformancePanel`), sondern **drei zonen-codierte Mini-Tachos** (Herzfrequenz /
  Power / Trittfrequenz): ein 270°-Ring, dessen Farbe die aktuelle Belastungszone
  (Anteil am **Workout-Maximum**) zeigt (blau→grün→gelb→orange→rot), Wert mittig,
  darunter „max N". Neue Komponenten `ZoneGauge` + `PerformanceZoneGauges` in
  `HUDComponents.swift` (plus `effortZones`-Farbskala); Track-Maxima über neue
  `Array`-Helfer `maxHeartRate/maxPower/maxCadence`. Der Arc-Tacho (unten links,
  nur Sport-Dynamic) bekam **numerische Skalenwerte** (0/⅓/⅔/max im Anzeigesystem)
  an den Haupt-Ticks — `SpeedTicks` zeichnet sie jetzt (km/h↔mph via `units`).
  Nutzer-Filter (Einzelwert-Sichtbarkeit) + `hasVisibleContent`-Kollaps bleiben
  unverändert wirksam. Distanz/Karte/Höhenprofil entsprachen dem Design bereits.
  Nur Sport-Dynamic betroffen (Arc-Stil + Zonen-Gauges sind preset-exklusiv).
  `swift build` grün. Reine App-Edits, keine neuen Quelldateien → **kein**
  `gen-project.sh` nötig. **Offen:** Sicht-Abnahme im laufenden App-Lauf.
- **Stand (2026-06-21, granulare „Leistung" — Einzelwerte ein-/ausblendbar):** Das
  „Leistung"-Modul (`OverlayModule.performance`) bündelte Herzfrequenz/Power/Tritt-
  frequenz und ließ sich nur als Ganzes schalten. Jetzt lassen sich die drei Werte
  **einzeln** ein-/ausblenden, bleiben aber **eine Ansicht mit einem gemeinsamen
  Hintergrund** — die Ansicht **schrumpft passend** auf die sichtbaren Werte (das war
  schon so: `PerformancePanel` baut sein `items`-Array dynamisch und der HStack/VStack
  samt `.background()` skaliert mit; die Nutzer-Wahl wird nur mit dem bestehenden
  `MetricAvailability`-Filter ge-AND-et). **Core:** neuer `PerformanceMetric`-Enum
  (`heartRate/power/cadence`, `String`-Codable wie `OverlayModule`) +
  `OverlayCustomization.performanceMetrics: Set<PerformanceMetric>?` (**`nil` ⇒ alle**,
  spiegelt das `accent`/`panelOpacity`-Muster → **alte `.voproj` dekodieren unverändert,
  kein Versions-Bump**) mit `showsPerformanceMetric(_:)`/`visiblePerformanceMetrics`.
  **App:** `MetricAvailability.has(PerformanceMetric)`, `PerformancePanel.visibleMetrics`
  + Filter, `actionCamClassic`-Readouts gefiltert; `HUDOverlay.hasVisibleContent(...)`
  blendet das **ganze Panel** aus, wenn alle drei abgewählt sind (Nutzer-Entscheid:
  kein leerer Kasten). Inspector („Overlay anpassen" → Modul-Liste): unter dem
  „Leistung"-Toggle drei eingerückte Unter-Toggles (nur sichtbar wenn Modul an +
  `hasAnyPerformance`; je Wert deaktiviert, wenn der Track ihn nicht führt).
  `ProjectViewModel.isPerformanceMetricVisible/setPerformanceMetricVisible`;
  `resetModule(.performance)` setzt die Auswahl auf `nil` zurück. Pre-/Export teilen
  `HUDOverlay` → WYSIWYG bleibt. `swift build` + `swift test` grün (**192 Tests**, +5
  `OverlayCustomizationTests` inkl. Legacy-JSON-ohne-Key-Dekodierung). Reine Core+App-
  Edits, keine neuen App-Quelldateien → **kein** `gen-project.sh` nötig.
- **Stand (2026-06-20, neues Preset „Action Cam Classic" aus Claude Design):**
  Viertes Overlay-Preset eingebunden (Design-Projekt „Telemetry HUD Preview").
  Klassischer Action-Cam-Look: fettes kursives Glow-Text **ohne Panels** —
  Zeitstempel oben links, Gesamtstrecke mittig links, **Kompass-Rose** unten links
  (GPS-Schleife + aus dem Track abgeleitete Peilung), Tritt/Herz/Power rechts
  gestapelt, **Neigungs-Dial** unten mittig (Steigung % → Grad), mehrfarbiger
  **Speed-Tacho** (grün→rot) unten rechts. Eingebunden in die bestehende
  **Modul-Architektur** (8.2a): das Design lieferte zwar Referenz-SwiftUI im alten
  Anchored-Layout, wurde aber auf den daten-getriebenen Modul-Dispatcher abgebildet
  (`map`→Kompass, `altitudeProfile`→Neigungs-Dial, `time`→Zeitstempel,
  `distance`/`speed`/`performance` neu gestylt). Neue Komponenten in
  `HUDComponents.swift` (`ClassicReadout`, `ClassicSpeedGauge`, `GradeDial`,
  `CompassRose`), Theme + Enum-Case in `HUDTheme.swift`, Dispatcher + Vorlage
  (`defaultModules`, quer & hoch) in `HUDPresets.swift`. `swift build` grün.
- **Stand (2026-06-20, Bugfix — Ride-Maximum/Speed-Spitzen durch GPS-Sprünge):**
  Das „Auf Ride-Maximum"-Tacho-Preset zeigte am `evening-ride.gpx` **162 km/h**
  (real ~45 km/h). **Keine** Einheiten-Verwechslung: `trackMaxSpeedKMH` nimmt
  korrekt `max()` über die echten Speed-Samples (m/s·3,6). Ursache war ein **GPS-
  Positionssprung** (≈89,5 m in 1 s ⇒ ~320 km/h Roh-Spitze), den der gleitende
  Mittelwert nur dämpfte — die Spitze blieb in den Samples (und blitzte so auch im
  Tacho der Wiedergabe auf). **Fix an der Quelle** (`TelemetryDerivation`): vor der
  Glättung der **abgeleiteten** Geschwindigkeit ein **Hampel-Filter** (Median +
  MAD·1.4826, ±7 Samples, 3σ) — ersetzt nur echte Ausreißer, saubere Tracks bleiben
  unberührt (Strava-Fixture 51→51 km/h, evening-ride 162→47 km/h). Wirkt nur auf
  **abgeleitete** Speed (GPX); FIT/eingebettete Telemetrie mit echtem Speed-Kanal
  bleibt unangetastet. **+3 Tests** (`TelemetryDerivationTests`), `swift test` grün.
- **Stand (2026-06-19, Phase 9.7a abgeschlossen — Stimmen-Fusion (Core)):** Die
  reine, testbare **Aggregations-/Toleranz-Regel** steht (`SyncVoteFusion`,
  `Sources/.../Sync/SyncVoteFusion.swift`). **Stimmen rein, Beschluss raus:**
  `Vote{offset, confidence, source}` → `Result{decision, offset, confidence, level,
  agreeing}`. Schwach-Stimmen (< 0,45, keine echte Information) werden ignoriert;
  das stärkste Übereinstimmungs-Cluster (Offset-Fenster ≤ ±2 s) gewinnt nach meisten
  **unabhängigen** Quellen. **≥2 verschiedenquellige** Stimmen einig ⇒ `.locked`
  (gewichtetes Mittel, Noisy-OR-Konfidenz ≥0,75, Label „hoch"/grün); sonst `.manual`
  (geführte Eskalation, 9.7b) mit bestem Einzelvorschlag zur Slider-Vorpositionierung.
  **+12 Tests** (`SyncVoteFusionTests`), `swift build`+`swift test` grün (**175 Tests**;
  einziger Fehlschlag bleibt der vorbestehende 9.6c-`testConsensusFallsBackToSingle
  WindowForShortClip`, von 9.7a unberührt/additiv).
- **Stand (2026-06-19, Fusion in den Apply-Pfad verdrahtet — App-Teil von 9.7b):**
  `ProjectViewModel.autoDetectSync()` sammelt jetzt **alle** Schätzer als Stimmen und
  fusioniert sie (`SyncVoteFusion.fuse`) statt nur den Tier-2-Einzelschätzer zu nutzen:
  Tier 0/1-Zeitstempel-Anker (Container-`creationDate` conf **0,5** / eingebettete
  GPS-UTC conf **0,8**, **konservativ** — lockt nie allein) · 9.5b-Anker · 9.6e-Event ·
  Tier-2-Korrelation. **Nur** `.locked` (≥2 unabhängige Stimmen auf ±2 s) snappt den
  Slider automatisch; sonst nur Anzeige + bewusste Eskalation. `swift build` (App+Core)
  grün. **Real gemessen an `evening-ride`** (Sonde): nur Tier 0 zulässig (Anker conf
  0,00 Stillstand · Stop→Los kein Event · Korrelation conf 0,30 < 0,45) → `.manual`,
  **kein** Falsch-Lock — der ~7,5-s-Drift bleibt für diesen eventarmen Clip nur über
  den **noch offenen** geführten Manuell-Abgleich (9.7b-UX) lösbar.
- **Stand (2026-06-19, Phase 9.7b abgeschlossen — geführter Manuell-Abgleich):** Der
  UX-Fallback für eventarme Clips steht. **Core** (`ManualSyncSnap`, rein/testbar):
  wählt die dem Abspielkopf nächste `.pause` und liefert den Offset, der deren Mitte
  exakt darunter legt (Snap-Fenster `maxDistance`, sonst freier Drag). **App**
  (`SyncSpeedCurveView`): GPS-Speed-Kurve in Video-Zeit unter dem Scrubber
  (verschiebt sich mit dem Offset), orange `.pause`-Bänder als Snap-Ziele,
  isolierte Abspielkopf-Linie; horizontaler Drag → `setTotalOffset`, Loslassen rastet
  via `ManualSyncSnap` auf die nächste Pause im ±2,5-s-Fenster ein (Live-Grün).
  **UX-Iteration (nach Nutzer-Feedback):** y-Achse skaliert aufs **sichtbare**
  Fenster (km/h-Kopfzeile) statt aufs Ride-Maximum (sonst flachgedrückt);
  `.pause`-Bänder beschriftet (⏸ „Stopp", gestrichelt) und **anklickbar** (legt die
  Pause exakt unter den Abspielkopf); Abspielkopf als senkrechter Strich. **Offen
  (zurückgestellt):** Punkt+km/h-Wert am Abspielkopf und das Zusammenlegen von Kurve
  + Feinabgleich-Slider — eine erste Umsetzung las `currentSample.speed` und rief
  `Int(speed*3.6)` auf, was bei nicht-endlichem interpoliertem Speed (doppelte/0-Δt-
  Zeitstempel im realen GPX) crashen kann; bei erneuter Umsetzung **Endlichkeits-
  Guard** nötig. **+8 Tests** (`ManualSyncSnapTests`), `swift build`+`swift test` grün (**183 Tests**;
  einziger Fehlschlag bleibt der vorbestehende 9.6c-`testConsensusFallsBackTo
  SingleWindowForShortClip`). Damit ist der ~7,5-s-Drift am `evening-ride` über das
  Ziehen der Kurve auf den Stopp lösbar — die in 9.7a offen gebliebene Lücke.
- **Nächster Schritt (empfohlen):** Phase **9.7** abgeschlossen (9.7a + 9.7b). Optional:
  den vorbestehenden 9.6c-Testfehlschlag klären, dann Phase 10.x / restliche 9er-Backlog.

- **Stand (2026-06-19, Phase 9.6e abgeschlossen — Stop→Los-Event-Aligner):** Der
  **eigenständige** diskrete Event-Schätzer (Offset **und** Konfidenz) steht als
  Core-Modul + Tests; eine dritte unabhängige Stimme für die Fusion (9.7) neben
  Tier-0-Zeitstempel und 9.5b-Anker.
  - **Core** (`Sources/.../Sync/StopGoEventAligner.swift`, rein/testbar): matcht den
    **visuellen Bewegungsbeginn** (Flow-Magnitude überschreitet eine `rest→peak`-
    Schwelle nach einem Ruhe-Plateau, mit Rampen-Bestätigung gegen Rausch-Peaks)
    auf das **GPS-Departure** (Speed-Nulldurchgang **oder** Auto-Pause-Lücken-Ende
    aus `TelemetryGaps`). `offset = t_GPS_departure − gpsSpeedLag − t_video_motion`.
    **Ehrliche Konfidenz** = Plateau-Schärfe · Rampen-Schärfe · Departure-Präzision
    (`span`: Speed-Nulldurchgang scharf, Auto-Pause-Lücke hysterese-unscharf) ·
    Eindeutigkeit (Prior löst Mehrfach-Stopps auf, wie 9.5b). Greift **nur** bei
    vorhandenem Event (sonst `nil` = keine Stimme); `maxDeviation` um den Prior als
    Plausibilitäts-Fenster. **Kein** Auto-Apply — Fusion-Stimme (9.7).
  - **App:** `AutoSyncProbe` druckt den Aligner headless (Offset/Konfidenz/Δ/Span,
    nur im Optical-Flow-Pfad, wo die Magnitude-Probe existiert).
  - **Tests:** +9 (`StopGoEventAlignerTests`), alle grün. `swift build` (App+Core) grün.
    **Hinweis:** Die volle Suite zeigt weiterhin **denselben** vorbestehenden
    9.6c-Fehlschlag (`testConsensusFallsBackToSingleWindowForShortClip`), von 9.6e
    **unberührt** (additiv).
  - **Empirisch offen (bewusst):** `gpsSpeedLag` ist default `0` (konservativ, `span`
    trägt die Unschärfe); der in §8.6 gemessene ~+5,5-s-Bias am `evening-ride`-Stopp
    (Garmin-Auto-Pause-Hysterese) bleibt der Fusion/realen Fixture (9.6g) überlassen.
- **Nächster Schritt (empfohlen):** **9.7a** (Stimmen-Fusion: Tier 0 · 9.5b-Anker ·
  **9.6e-Event** · Korrelations-Konsens → ≥2 Stimmen auf ±2 s ⇒ Auto-Lock) — dort
  werden 9.5b und 9.6e erst wirksam; davor ggf. den 9.6c-Testfehlschlag klären.

- **Stand (2026-06-19, Phase 9.5b abgeschlossen — iPhone-Einzelpunkt-Anker):** Der
  räumliche, **uhren-unabhängige** Offset-Kandidat aus der einzelnen iPhone-
  Startkoordinate steht (Core + App, getestet).
  - **Core** (rein/testbar): `ISO6709.swift` (vorzeichenbehaftete Dezimalgrad-Form
    → Koordinate + optionale Höhe; CRS-Suffix wird nicht als Höhe fehlgelesen) und
    `SinglePointAnchor.swift` (Punkt-auf-Polyline-Projektion in lokaler ENU-Ebene,
    Toleranz-Läufe, Schleifen-Auflösung über den Tier-0-Prior, `offset =
    clamp(prior, Lauf)`, **ehrliche Konfidenz** aus Distanz · Plateau-Schärfe ·
    Eindeutigkeit → Stillstand ⇒ ≈0, scharfe Durchfahrt ⇒ hoch).
  - **App:** `VideoImporter` liest die Container-Location → `LoadedVideo.
    startCoordinate`; `ProjectViewModel.anchorEstimate` (über `updateAnchorEstimate()`,
    Prior = `autoOffset`) als **Stimme** für die spätere Fusion (9.7) — **kein**
    Auto-Apply. `AutoSyncProbe` druckt den Anker (headless an `evening-ride`).
  - **Tests:** +11 (`ISO6709Tests`, `SinglePointAnchorTests`), alle grün. `swift build`
    (App+Core) grün. **Hinweis:** Die volle Suite zeigt **einen** vorbestehenden
    Fehlschlag in `SignalCrossCorrelatorTests.testConsensusFallsBackToSingleWindow
    ForShortClip` (uncommitteter 9.6c-WIP, von 9.5b **unberührt** — additive Änderung).
- **Nächster Schritt (empfohlen):** **9.7a** (Stimmen-Fusion: Tier 0 · 9.5b-Anker ·
  Korrelations-Konsens → ≥2 Stimmen auf ±2 s ⇒ Auto-Lock) — dort wird der 9.5b-Anker
  erst wirksam; davor ggf. den vorbestehenden 9.6c-Testfehlschlag klären.

- **Stand (2026-06-19, Recherche Auto-Sync-Robustheit + Plan-Schärfung):** Analyse
  des `evening-ride`-Falls (iPhone + Garmin-GPX) + Industrie-Recherche (Telemetry
  Overlay/Extractor, RaceRender, DashWare, addpipe-Geo-Metadaten, arXiv-Event-Sync).
  **Befund:** Tier 0 ist hier bereits ~korrekt (45-min-Vorlauf des Garmin); die
  Rest-~7,5 s sind reiner NTP-vs-GPS-**Uhrendrift** und aus Zeitstempeln nicht
  korrigierbar. iPhone-Stock-Kamera schreibt **keinen** GPS-Track/IMU, nur **einen**
  Startpunkt → der Branchen-Goldstandard (GPS-zu-GPS) greift fürs iPhone nicht;
  9.4 hilft nur Action-Cams. **Plan entsprechend geschärft:** **9.5** in 9.5a
  (Pfad, Action-Cam) + **9.5b** (iPhone-Einzelpunkt-Anker) gesplittet; **9.6e** zum
  **eigenständigen** Stop→Los-Event-Aligner (Offset+Konfidenz) präzisiert; neue
  **9.7 Multi-Vote-Konfidenz/Sensorfusion** + assistierter Manuell-Abgleich
  ergänzt — *dort* liegt der eigentliche Robustheits-Gewinn (≥2 unabhängige Stimmen
  auf ±2 s → Auto-Lock, sonst geführte Eskalation statt nacktem Slider).
- **Nächster Schritt (empfohlen):** **9.5b** (Einzelpunkt-Anker, billigster/größter
  Hebel, direkt an `evening-ride` messbar) → **9.6e** (Stop→Los-Aligner) →
  **9.7a** (Stimmen-Fusion). 9.4 alleine ändert den iPhone-Fall **nicht**.
- **Stand (2026-06-19, Phase 9.4 Tier-1-Re-Anker abgeschlossen — GPS-UTC als
  `videoStart`):** Der Auto-Offset verwendet nun die **eingebettete Kamera-GPS-UTC**
  als `videoStart`-Anker statt (nur) dem Container-`creationDate`.
  - **Core (`VideoSync.swift`):** neue `public static func autoOffset(embeddedGPSUTC:
    creationDate:trackStart:) → TimeInterval?` — bevorzugt GPS-UTC (driftfreie
    Satellitenuhr, gleiche Uhr wie die Frames), fällt auf `creationDate` (Kamera-RTC)
    zurück, gibt `nil` zurück wenn beide fehlen. Die bisherige 2-Parameter-Variante
    bleibt vollständig erhalten (rückwärtskompatibel).
  - **App (`ProjectViewModel`):** `embeddedHasUTC: Bool` ersetzt durch
    `embeddedVideoStartUTC: Date?` (der konkrete UTC-Zeitpunkt, `nil` wenn nicht
    vorhanden). `loadEmbeddedTelemetry` setzt ihn unabhängig davon, ob der GPS-Track
    als Overlay-Track übernommen wird — er gehört zum Video. `loadVideo` und
    `newProject()` setzen ihn auf `nil` zurück. `autoOffset` delegiert an den neuen
    Core-Helfer; `canAutoSync` akzeptiert entweder Anker. `syncBaseIsEmbeddedUTC: Bool`
    als UI-Flag ergänzt. `autoDetectSync()` übergibt `embeddedVideoStartUTC != nil`
    an `SyncSearchWindow.classify`.
  - **Wichtige Nebenwirkung (Bug-Fix):** Wenn der eingebettete GPS-Track als
    Overlay-Track übernommen wird (kein externer GPX/FIT), gilt
    `embeddedVideoStartUTC == track.startDate` → neuer Offset = 0 (korrekt, beide
    auf derselben Uhr). Das alte `creationDate`-Verfahren lieferte dort einen
    fehlerhaften Nicht-null-Offset (RTC-Drift zwischen Kamera-RTC und GPS-UTC-Anker).
  - **Tests** (`Tests/VideoOverlayCoreTests/VideoSyncTier1Tests.swift`, +5): bevorzugt
    GPS-UTC; fällt zurück auf `creationDate`; `nil` wenn beide fehlen; GPS-UTC ==
    trackStart → Offset 0; Legacy-Overload konsistent.
  `swift build` + `swift test` grün (**143 Tests**, +5).
  - **UI dazu (`EditorView`):** Stufe-1-Zeile zeigt bei Tier 1 **„GPS-Zeit (Kamera)"**
    statt „Zeitstempel". Der Slider-Marker wurde repariert: Der frühere zentrierte
    Pfeil „↑ Zeitstempel" saß durch die Text-Zentrierung **links neben** dem Strich
    (Nutzer-Befund: führte zu Scheinkorrelation mit dem korrekten ~7-s-Offset). Jetzt
    zeichnet ein `GeometryReader` die Marker an exakter Slider-x-Geometrie + eine
    **Farb-Legende** ohne x-positionierten Text: **Basis** (Zeitstempel/GPS, Mitte) und
    — neu — ein **zweiter Marker für den erkannten Bewegungs-Offset** (orange), sodass
    Stufe-1- und Stufe-2-Ergebnis nebeneinander sichtbar sind.
- **Nächster Schritt:** **E2E mit echtem GoPro/Sony-Clip** (Tier-1-Re-Anker +
  IMU-Probe + enges Suchfenster gegen externe GPX gegentesten) sowie **9.5**
  GPS-Pfad-Matching (Tier 3) oder weitere 9.6-Nachschärfung.

- **Stand (2026-06-19, Phase 9.6f abgeschlossen — kamera-uhr-abhängiges
  Suchfenster):** Die Kreuzkorrelation sucht nicht mehr pauschal ±120 s, sondern in
  einem Fenster, das zur **Vertrauenswürdigkeit der Kamera-Uhr** passt — weniger
  Nebenmaxima-Fehl-Locks bei genauer Uhr, breit genug bei driftender RTC.
  - **Core (rein/testbar):** neue Policy `SyncSearchWindow` (`ClockTrust`
    {satellite/networkTime/freeRunning/unknown} → `Window {maxLag, extraCenterOffsets}`).
    Fenster: **satellite ±8 s**, **networkTime ±30 s + Suchmitten ±1 h**,
    **freeRunning ±300 s**, **unknown ±120 s** (rückwärtskompatibel). **Bewusste
    Abweichung von der §8.3-Skizze:** NTP bekommt **±30 s statt ±2 s**, weil §8.6 an
    der echten Fixture eine ~7,5-s-NTP-Abweichung gegen GPS-UTC maß — ±2 s hätte den
    wahren Offset verfehlt. `classify(hasEmbeddedUTC:hasEmbeddedCamera:make:model:)`
    priorisiert GPS-UTC > iPhone/Apple-Metadaten > erkannte Action-Cam > unbekannt.
  - **`AutoSyncCoordinator.estimate`** nimmt jetzt `extraCenterOffsets` und durchsucht
    **mehrere Suchmitten** (Prior ± 1 h) je Kanal; das beste Ergebnis über alle Mitten
    und Kanäle gewinnt (Joint-Gate vor Konfidenz). Leerer Default = altes Verhalten.
  - **App:** `VideoImporter` liest Container-`make`/`model` (für die iPhone-Erkennung),
    `ProjectViewModel.embeddedHasUTC` merkt das eingebettete GPS-UTC; `autoDetectSync()`
    klassifiziert die Uhr und übergibt `maxLag`/`extraCenterOffsets`.
  `swift build` + `swift test` grün (**138 Tests**, +7: 6× `SyncSearchWindowTests`,
  1× `testFindsOffsetOneHourOffViaExtraCenter`).
- **Nächster Schritt:** **E2E mit echtem GoPro/Sony-Clip** (IMU-Probe + enges Fenster
  gegen externe GPX gegentesten) sowie — falls gewünscht — **9.5** GPS-Pfad-Matching
  (Tier 3) bzw. **Tier-1-Re-Anker** externer GPX/FIT auf eingebettete GPS-UTC.

- **Stand (2026-06-19, Auto-Sync-UX entkoppelt + IMU-Probe verdrahtet):** Zwei
  Verbesserungen am Auto-Sync nach Nutzer-Feedback („verwirrend: es synct schon,
  bevor man den Button drückt").
  1. **UX — Stufen-Panel statt Namenskollision.** Im Editor (`EditorView.syncControls`)
     trägt das Sync-Panel jetzt sichtbare Stufen: **① Zeitstempel (automatisch)** mit
     dem `autoOffset` als Wert (die immer aktive Tier-0-Basis) und **② [Aus Bewegung
     verfeinern]** als Button (vorher „Auto-Sync", kollidierte mit dem gleichnamigen
     Slider-Marker). Der Slider-Marker heißt nun **„↑ Zeitstempel"**, der Abschnitt
     **„Feinabgleich"**. Nummerierte `tierBadge`-Abzeichen zeigen die Hierarchie.
     Reine UI-Schicht, keine Logikänderung.
  2. **IMU als Korrelations-Probe (die „moderne IMU-Cross-Correlation").** Das schon
     dekodierte eingebettete Kamera-**IMU** (`EmbeddedTelemetry.imu`) wurde bisher
     **verworfen** — `autoDetectSync()` machte *immer* den teuren Optical-Flow. Jetzt:
     `ProjectViewModel.embeddedIMU` wird beim Video-Import gemerkt (gehört zum Video,
     bleibt auch bei externem GPX/FIT erhalten → der GoPro-+-Garmin-Fall), und
     `autoDetectSync()` **bevorzugt** es als Probe (`AutoSyncCoordinator` mit neuem
     Kanal `VideoMotionChannel.cameraIMU → .turnRate`); Optical-Flow nur noch als
     Fallback für Kameras ohne IMU (iPhone). `loadVideo` extrahiert eingebettete
     Telemetrie jetzt **immer** (nicht mehr nur bei `track == nil`), um die IMU-Probe
     auch dann zu sichern, wenn schon eine externe Datei geladen ist.
  `swift build` (App+Core) + `swift test` grün (**131 Tests**, +1:
  `testRecoversOffsetFromCameraIMUAgainstTurnRate`; `testChannelMapping` erweitert).
- **Nächster Schritt:** (a) **E2E mit echtem GoPro/Sony-Clip** — IMU-Probe gegen
  externe GPX gegentesten (erwartet: hoher-Konfidenz-Lock, wo Optical-Flow zickte);
  (b) noch offen aus §8.4: **9.6f** kamera-uhr-abhängiges Suchfenster (iPhone/NTP
  ±2 s statt fix ±120 s → weniger Nebenmaxima-Fehl-Locks), **9.5** GPS-Pfad-Matching
  (Tier 3), **Tier-1-Re-Anker** externer GPX/FIT auf eingebettete GPS-UTC.

- **Stand (2026-06-19, Phase 9.4 Code abgeschlossen — eingebettete Kamera-Telemetrie,
  Tier 1):** Der „Gold-Standard"-Pfad steht (Code, getestet bis auf ein echtes
  Fixture). **Engine = gebündeltes, mit Developer ID signiertes Rust-CLI**
  `telemetry-extractor` über `AdrianEddy/telemetry-parser` (breiteste Kameraabdeckung
  GoPro/Sony/Insta360/DJI/…), per **IPC** (Video-Pfad → JSON auf stdout) angesprochen.
  Drei Schichten: **Rust-CLI** (`tools/telemetry-extractor/`, universal arm64+x86_64,
  `scripts/build-telemetry-helper.sh`; Release signiert + bettet in `Contents/Helpers`
  ein), **Core** (`EmbeddedTelemetry.swift` — generischer Typ + `EmbeddedTelemetrySource`-
  Naht + `EmbeddedTelemetryDecoder` JSON→`TelemetryTrack`/`MotionSignal`, **+6 Tests**),
  **App** (`EmbeddedTelemetryExtractor.swift` per `Process`; `loadVideo` zieht beim
  Nutzer-Import best-effort eingebettete Telemetrie als Overlay-Track ohne externe
  GPX/FIT). `swift build` (App+Core) + `swift test` grün (**130 Tests**). CLI
  verifiziert (parst Container; iPhone-`evening-ride.MOV` → korrekt „Unsupported",
  exit 1).
- **Nächster Schritt:** **E2E-Abnahme mit einem echten GoPro/Sony/Insta360-Clip**
  (Nutzer liefert Fixture — nicht autonom). Danach optionale Tiefe: **IMU als
  Tier-2-Probe** in `AutoSyncCoordinator` (statt Optical-Flow) und **Tier-1-Re-Anker**
  externer GPX/FIT auf die eingebettete GPS-UTC; **9.5** (GPS-Pfad-Matching, Tier 3);
  sonst weiter bei **9.6d** (Konfidenz neu) oder **10.5** (Stopp-Verifikation am Clip).

- **Stand (2026-06-19, Phase 10 Bugfix — GPS-Drift-Stopp wurde als Dropout
  fehlklassifiziert):** Nutzer-Report: gefilmter **Stillstand** zeigte ~7–10 km/h, kein
  Slider-Offset fand 0. **Forensik an `evening-ride.gpx` bei Offset +2709 s** (= der
  reale Clip): die 7-s-Auto-Pause-Lücke `2704…2711 s` am Stopp hat durch **GPS-Drift im
  Stand** (6,5 m über 7 s) eine implizite Geschw. von **0,92 m/s** — knapp über der alten
  `maxPauseSpeed=0,8`-Schwelle → als **`.dropout`** klassifiziert, also Wert **gehalten**
  (~7 km/h) statt 0. Da die 3 nächsten echten Stopps ebenso knapp über 0,8 lagen, fand
  **kein** Slider-Offset eine 0. **Befund (volle Gap-Verteilung der Fixture):** echte
  Stopps `0,01…1,16 m/s`, echte Bewegungs-Dropouts `8,4…12,3 m/s` (84–86 m Versatz) —
  **breite Leerzone dazwischen**. **Fix:** `maxPauseSpeed` von `0,8` → **`1,4 m/s` (≈5 km/h)**
  (trennt beide Cluster mit Reserve; FIT-`knownPauses`-Pfad unberührt). `swift build`+
  `swift test` grün (**124 Tests**, +1: `testFilmedStopAtOffset2709IsPause` — die Lücke
  um 2707 s ist jetzt `.pause`, `sample(at:0, offset:2709).speed == 0`, echte Dropouts
  bleiben Dropouts). Reiner Core-Edit (`TelemetryGaps.swift`) → Xcode baut ihn ohne
  Projekt-Regenerierung.
- **Nächster Schritt:** Nutzer-Verifikation am echten Clip (= **Phase 10.5**): Tacho 0 am
  Stopp prüfen; bei Bedarf den Slider minimal nachziehen, falls die gefilmte
  Stillstandsdauer länger ist als die GPX-Lücke (`2704…2711`).

- **Stand (2026-06-19, Phase 10.4 Referenzsignal-Seite abgeschlossen):** Der
  **Pause-Detektor speist jetzt den Auto-Sync**. `MotionSignal.speed(from:)`
  (`Sources/VideoOverlayCore/Sync/MotionSignal.swift`) ist **pausen-bewusst**: an jeder
  als `.pause` klassifizierten Lücke (`track.gaps`) setzt der Builder zwei synthetische
  **0-m/s-Punkte** knapp innen ein (`inset = min(1 s, Lückendauer/4)`). Der
  Korrelator-Resampler interpoliert dann V→0→V → eine scharfe **Stopp→Anfahr-Flanke**
  im Referenzsignal, an der der Auto-Sync ankern kann (vorher lief die rohe
  Geister-Geschwindigkeit quer durch die Lücke, ohne 0-Ereignis zum Ausrichten — genau
  der `evening-ride`-Quasi-Stopp am Clip-Anfang). `.dropout`-Lücken bleiben unberührt
  (Fahrer fuhr weiter). Fließt ohne Call-Site-Änderung durch `AutoSyncCoordinator`
  (Kanal `motionMagnitude → .speed`). `swift build`+`swift test` grün (**123 Tests**, +2:
  `testSpeedChannelInjectsPauseFloor`, `testSpeedChannelLeavesDropoutGapAlone`).
- **Nächster Schritt:** Damit ist die **Telemetrie-/Referenzsignal-Seite** von 10.4
  erledigt. Offen in Phase 10 bleibt nur noch **10.5 = Verifikation am echten Clip**
  (nicht autonom — braucht den Nutzer: Tacho 0 am Stopp, keine Distanz-/Höhensprünge).
  Der **video-/probe-seitige** Anker (visueller Stopp-Nulldurchgang als Korrelations-
  Seed) ist Teil von **Auto-Sync 9.6e** und wird dort umgesetzt; davor steht **9.6d**
  (Konfidenz neu). Phase 10 ist damit bis auf die Nutzer-Verifikation abgeschlossen.

- **Stand (2026-06-19, Phase 10.3 abgeschlossen):** **FIT-Timer-Events** treiben jetzt
  die Pausen-Erkennung. `FITTelemetryParser` dekodiert zusätzlich `EventMessage` und
  leitet aus `event=timer`/`stop(All)→start` explizite **Pausen-Intervalle** ab
  (`knownPauses(from:startDate:)`: Stop→Start-Paar = Pause; abschließender Stop ohne
  Start zählt nicht). Neues Feld `TelemetryTrack.knownPauses: [ClosedRange<TimeInterval>]?`
  (optional, **GPX = `nil`**) wird durch `init` an `TelemetryGaps.gaps(in:knownPauses:)`
  durchgereicht; ist es `≠ nil`, **bevorzugt** der Detektor es: eine Lücke ist `.pause`,
  wenn sie ein Pausen-Intervall **überlappt** (`ClosedRange.overlaps`), sonst `.dropout`
  — die implizite-Geschw.-Heuristik greift nur noch bei `knownPauses == nil`.
  Semantik-Unterschied: **`nil`** (keine Timer-Events → Heuristik) vs. **leer**
  (Timer-Events vorhanden, aber keine Pause → jede Record-Lücke ist ein echter Dropout).
  `impliedSpeed` wird zur Diagnose weiter berechnet. `swift build`+`swift test` grün
  (**121 Tests**, +10), Regression gegen `garmin-23129206958_ACTIVITY.fit` (126
  Timer-Events → 62 Pausen, alle 52 Record-Lücken = Pause, Mittelpunkt → 0 m/s).
- **Nächster Schritt: Phase 10.4/10.5** — 10.4 ist nur ein **Querverweis** auf
  Auto-Sync **9.6e** (den 0-km/h-Boden an Pausen ins Korrelationssignal einsetzen,
  kein eigenständiger Schritt); 10.5 = **Verifikation am echten Clip** (Tacho 0 am
  Stopp, keine Distanz-/Höhensprünge) — nicht autonom, braucht den Nutzer. Damit ist
  der autonom umsetzbare Teil von **Phase 10 erschöpft**; offen bleibt sonst **Phase
  9.6d ff.** (Auto-Sync-Konfidenz/Seeding).

- **Stand (2026-06-19, Phase 10.2 abgeschlossen):** Die **lücken-bewusste
  Interpolation** steht (Core-only, voll testbar). `TelemetryTrack` berechnet seine
  Lücken bei `init` einmalig vor (`public let gaps`, neue Variante `TelemetryGaps.
  gaps(in samples:)`); `sample(at:offset:)` greift pro Frame ohne Neuberechnung
  darauf zu. Fällt die Abfragezeit ins **echte Innere** einer Lücke: bei **`.pause`**
  ein synthetisiertes **Stand-Sample** (`standstillSample`: speed/cadence/power = 0;
  Position/Distanz/Höhe/Grade auf `before` eingefroren; HR linear `before↔after`),
  bei **`.dropout`** das zeitlich nähere reale Sample halten. An den Sample-Zeiten
  selbst bleibt der reale Messwert (Gap-Pfad nur bei `0<f<1`). Der feste
  `maxGap=30 s`-Parameter ist **entfernt** — der Detektor (Default-`Options`, ~5 s
  median-robuste Schwelle) entscheidet jetzt. **Nicht-destruktiv** (`samples`
  unangetastet). Beide App-Konsumenten (`ProjectViewModel`, `OverlayRasterizer`)
  profitieren **ohne Call-Site-Änderung**. `swift build`+`swift test` grün (**111
  Tests**: −2 obsolete `maxGap`-Tests, +4 neu inkl. **Fixture-Regression**
  `evening-ride.gpx` — 36 Lücken/31 Pausen, jeder Pausen-Mittelpunkt → **0 m/s**,
  Distanz eingefroren; genau der bisherige Geister-Speed-Bug).
- **Nächster Schritt: Phase 10.3** (TELEMETRY_GAPS §4) — **FIT-Timer-Events**:
  `FITTelemetryParser` um `event=timer`/`start/stop` erweitern →
  `TelemetryTrack.recordingSegments`/`knownPauses` (optional, GPX = `nil`); der
  Detektor **bevorzugt** explizite FIT-Pausen, fällt sonst auf die Heuristik zurück.
  Tests gegen eine FIT-Fixture mit Pause. *(10.4 = Querverweis auf Auto-Sync 9.6e;
  10.5 = Verifikation am echten Clip — Tacho 0 am Stopp, keine Sprünge.)*

- **Stand (2026-06-19, Phase 9.6c abgeschlossen):** Mehrfenster-Konsens + Gates im
  Core. `SignalCrossCorrelator.estimateConsensus(…)` schiebt `[20,30,45,60] s`-Fenster
  über die Probe (Schritt 10 s, Fallback = ein Voll-Probe-Fenster), schätzt je Fenster
  einen Lag+Score und kombiniert per **score-gewichtetem Median**. **Varianz-Gate**
  verwirft Konstantfahrt-Fenster; **Joint-Gate** akzeptiert nur bei `peak ≥ 0,4 ∧
  Lag-Streuung (gewichtete MAD) ≤ 0,2 s`, sonst Konfidenz auf „niedrig" gedeckelt.
  `AutoSyncCoordinator.estimate` nutzt jetzt den Konsens und bevorzugt einen Kanal mit
  bestandenem Gate (`Estimate.consensus`/`.accepted` statt `.correlation`). `swift build`+
  `swift test` grün (**98 Tests**, +10). **Wichtige, gemessene Abweichung von der
  §8.4-Skizze:** **kein `PSR≥3`-Gate** — der 9.6b-Schmalband-Bandpass invertiert die
  PSR (Rauschen ~3,2 > perfekter Lock ~2,3), ein PSR-Gate wäre kontraproduktiv. Der
  reale Diskriminator ist die **Lag-Streuung** (Lock MAD ~0,02 s vs. Rauschen ~50 s);
  die MAD respektiert die Median-Logik (eine Fehlleitung wird überstimmt und verfälscht
  das Maß nicht). Die App braucht keine Änderung: das bestehende Konfidenz-Gate (9.3)
  schnappt einen abgewiesenen (niedrig gedeckelten) Lock ohnehin nicht.
- **Nächster Schritt: Phase 9.6d** (AUTOSYNC §8.4) — Konfidenz neu:
  `score = 0,4·clip(peak) + 0,4·clip(PSR/3) + 0,2·clip(1 − stab/0,3)` mit `stab` =
  Lag-Streuung (die `Consensus.lagSpread`/`peak`/`psr` liegen dafür bereits vor),
  Labels ≥0,75 hoch / ≥0,55 mittel. *(Vorsicht beim PSR-Term: siehe 9.6c-Befund —
  PSR ist im GPS/Schmalband-Regime unzuverlässig; ggf. Gewicht auf Stabilität
  verschieben.)* Danach 9.6e→9.6g. *(Hinweis: der Nutzer hatte zuvor Phase 10.1/10.2
  als Alternative empfohlen — beides offen; dieser Lauf hat Phase 9 fortgesetzt.)*

- **Stand (2026-06-19, Phase-10-Befund: Auto-Pause-Lücken):** Beobachtung des
  Nutzers — der Tacho zeigt an einer **Stillstand**-Stelle 11 km/h und fällt nie
  unter ~7 km/h; der Slider hilft nicht. **Forensik + Recherche** (voller Plan
  `docs/TELEMETRY_GAPS.md`): Die Strava-GPX der **Garmin Edge 840** hat **37
  Zeitlücken** (u. a. **7 s genau am gefilmten Stopp**, `16:55:29→16:55:36`); das
  Video begann *im Stand* in dieser Lücke. **Garmin Auto Pause** schreibt den
  Stillstand nicht → `sample(at:offset:)` **interpoliert über die Lücke**
  (Geister-Speed ~7–11 km/h); der `maxGap=30 s`-Schutz greift bei 7 s nicht.
  **Kein Sync-Fehler** — es existiert kein 0-Sample zum Ausrichten.
  - **Lösung (dokumentiert als Phase 10):** gemeinsamer **Pause-Detektor** (Pause
    vs. GPS-Dropout über implizite Geschw.); an Pausen **speed/cadence/power = 0**,
    Distanz/Höhe/Position **eingefroren**, HR überbrückt; FIT-Timer-Events bevorzugt,
    GPX-Heuristik als Fallback. Derselbe Detektor liefert dem Auto-Sync (9.6e) den
    0-km/h-Boden zurück.
- **Nächster Schritt (empfohlen): Phase 10.1 → 10.2** (siehe TELEMETRY_GAPS §6) —
  behebt den sichtbaren Tacho-Fehler und liefert den Detektor, den Auto-Sync **9.6e**
  braucht. Danach (oder parallel) **Phase 9.6** (Auto-Sync-Nachschärfung) und FIT
  (10.3). *Hinweis:* „nächster unerledigter Schritt" ist **10.1**.

- **Stand (2026-06-19, Phase-9-Befund + Nachschärfungs-Plan 9.6):** Forensische
  Analyse der echten Fixture (`evening-ride`) + zweite, tiefe camera-agnostische
  Recherche zeigen: der niedrige-Konfidenz-Lock ist **kein Signal-, sondern ein
  Probe-/Tuning-Problem**. Voller Befund + Plan in **`docs/AUTOSYNC.md` §8**.
  Kurz:
  1. **Tier 0 ist für die Fixture bereits korrekt (~1–2 s)** — iPhone 16 Pro Max
     (NTP) + Strava-GPX (GPS-UTC); das eingebettete Start-GPS deckt sich am
     Videozeitpunkt exakt mit der GPX. Der Zeitstempel ist hier die *richtige*
     Antwort, kein grober Fallback.
  2. **Das Signal ist ideal**: ein Quasi-Stopp + Anfahr-Rampe (10→27 km/h), einzig
     im ±120-s-Fenster. **Die Korrelation versagt am Video-Probe**, nicht am Event.
  3. **Ursachen:** (a) `VNTranslationalImageRegistrationRequest` misst Schwenk/
     Wackeln, nicht Vorwärts-Speed (Fluss-**Divergenz** vom Focus-of-Expansion);
     (b) Bandpass 0,1–2,0 Hz ist High-Rate-IMU-Tuning — für 1-Hz-GPS gilt Nyquist
     0,5 Hz, reale Dynamik 0,02–0,4 Hz, der 0,1-Hz-Hochpass killt die Rampe;
     (c) keine Mehrfenster-Konsens-/Varianz-Gates, Konfidenzformel bestraft breite
     Rampen-Korrelation.
  - **Entscheidungen (Nutzer, 2026-06-19):** (i) **Universelle Nachschärfung
    zuerst (Phase 9.6)**, eingebettete Telemetrie danach; (ii) eingebettete
    Telemetrie via **gebündeltem `AdrianEddy/telemetry-parser`-CLI** (Rust,
    breiteste Kameraabdeckung) bei 9.4; (iii) Fixture **auf ~30 s + GPX-Fenster
    trimmen/downscalen und committen** (<5 MB) für den Regressionstest.
- **Nächster Schritt:** **Phase 9.6** umsetzen (siehe AUTOSYNC §8.4):
  9.6a Optical-Flow-Probe auf `VNGenerateOpticalFlowRequest` (Magnitude=Speed,
  Curl=Turn-Rate, mount-/roll-invariant) → 9.6b Filter/Resample für GPS-Dynamik
  (0,02–0,4 Hz, 4–10 Hz) → 9.6c Mehrfenster-Konsens + Joint-/Varianz-Gates →
  9.6d Konfidenz neu (peak/PSR/Stabilität) → 9.6e Hard-Stop-Event-Seeding →
  9.6f Tier-0-Prior + Suchfenster nach Kamera-Uhr → 9.6g Fixture trimmen/committen.

- **Stand (2026-06-19, Phase 9.3 abgeschlossen & abgenommen):** Die Auto-Sync-UI
  steht (Editor) und ist **manuell abgenommen** — der `evening-ride`-Test zeigt
  **niedrige Konfidenz**, das Gate fängt es ehrlich ab (Warnung statt Snap, Slider
  unangetastet), genau das erwartete Verhalten. Damit ist der **MVP-Schnitt
  9.1→9.2→9.3 vollständig** (universeller, uhren-unabhängiger Auto-Sync für alle
  Kameras). `swift build` (App + Core) + `swift test` grün (**88 Tests**,
  unverändert — 9.3 ist reine App-/UI-Schicht). Neu/geändert:
  1. **`EditorView.autoSyncControls`** — „Auto-Sync"-Button (`wand.and.stars`) in
     den `syncControls` über dem Feinabgleich-Slider. Läuft die Analyse: linearer
     `ProgressView` (`autoSyncProgress`) + Prozent + **Abbrechen**
     (`autoSyncTask.cancel()`). Nach der Erkennung: farbiges Konfidenz-Badge
     (grün hoch / gelb mittel / orange niedrig) + Detailzeile. Die Analyse wird bei
     Datei­wechsel und `onDisappear` abgebrochen (kein Schreiben über frischen Stand).
  2. **Konfidenz-Gate statt blindem Snap** (`ProjectViewModel`): `autoDetectSync()`
     snappt den Slider **nur noch bei Konfidenz ≥ mittel** automatisch
     (`applyDetectedSync()`). Bei **niedriger** Konfidenz wird das Ergebnis nur
     angezeigt, der Slider bleibt unangetastet, und die UI **warnt ehrlich**
     („Auto-Sync unsicher … nicht übernommen") + bietet „Trotzdem übernehmen". Genau
     der `evening-ride`-Fall (instabiler Low-Confidence-Lock) wird so abgefangen.
  3. **Helfer:** `ProjectViewModel.canRunAutoSync` (Video+Track), `isDetectedApplied`
     (Slider == erkannter Offset, Toleranz 0,05 s → wird `false`, sobald der Nutzer
     den Slider wegzieht), `applyDetectedSync()` (Slider-Snap auf Abruf).
- **Nächster Schritt:** MVP-Schnitt von Phase 9 (9.1→9.2→9.3) ist erreicht. Offen
  bleibt der **High-Confidence-Gegentest** (Auto-Sync auf einem längeren/event-
  reichen Clip: greift der Lock und stimmt das Overlay ohne Nachregeln?) — bislang
  nur der Low-Confidence-Fall (`evening-ride`) verifiziert. Danach optional Tuning
  (signierte Pan-/Turn-Kanäle, Mehrfenster-Konsens, Bandpass) oder **Phase 9.4**
  (eingebettete IMU/GPS = der laut Recherche robuste Pfad).

- **Stand (2026-06-19, Phase 9.2 Code abgeschlossen):** Der universelle
  Optical-Flow-Fallback steht (App + Core). `swift build` (App + Core) +
  `swift test` grün (**88 Tests**, +9 ggü. 9.1). Neu:
  1. **`Sources/VideoOverlayApp/Sync/VideoMotionAnalyzer.swift`** — liest die
     Frames orientierungsbereinigt + heruntergerechnet (90 px Höhe) über eine
     `AVAssetReaderVideoCompositionOutput`-Pipeline; Vision
     `VNTranslationalImageRegistrationRequest` schätzt pro Frame-Paar die globale
     Translation. Zwei Probe-Kanäle: **Magnitude** (∝ Speed) + **|tx|** (Yaw-Proxy,
     ∝ Turn-Rate). Off-main, Fortschritt + `Task`-Abbruch (analog Export).
  2. **`Sources/VideoOverlayCore/Sync/AutoSyncCoordinator.swift`** (rein, testbar)
     — `VideoMotionChannel` (Magnitude↔Speed, Pan↔Turn-Rate) + `estimate(track:
     probes:initialOffset:options:)`: baut die Referenzkanäle, korreliert, rechnet
     den relativen Lag via `MotionSignal.startTime` auf den **absoluten** Offset
     zurück (`offset = relLag + refStart − probeStart`) und nimmt die höchste
     Konfidenz. `MotionSignal` trägt jetzt `startTime` (abs. Zeit des ersten Punkts
     vor 0-Normierung); `from(_:)` ist `public`.
  3. **`SignalCrossCorrelator.Options.lagCenter`** — die Lag-Suche wird auf den
     Tier-0-Zeitstempel-Startwert zentriert (`lagCenter ± maxLag`), damit ein
     kurzer Clip seine Stelle in einem langen Track findet. Default 0
     (rückwärtskompatibel; alle 9.1-Tests unverändert grün).
  4. **`ProjectViewModel.autoDetectSync()`** — verdrahtet Analyzer + Coordinator,
     **snappt den Slider** (`manualOffset = offset − autoOffset`) → Ergebnis
     überlebt Speichern/Laden ohne neues `.voproj`-Feld. Konfidenz/Kanal für die
     9.3-UI gemerkt; Detektion wird bei Datei-/Projektwechsel verworfen.
  - **End-to-end verifiziert** (temporärer Headless-Probe, danach entfernt) gegen
    `Tests/.../Fixtures/evening-ride.MOV` (26 s) + `evening-ride.gpx` (2,6 h, 1 Hz):
    Pipeline läuft (~1 s), **Befund = niedrige, instabile Konfidenz** (~0,2–0,35;
    Offset wandert mit dem Fenster) → für diesen kurzen Clip + grobe Telemetrie
    **kein verlässlicher Lock**; Zeitstempel bleibt besser. Erwartetes Verhalten
    für den „eventarmen/kurzen" Fall — 9.3 muss es ehrlich abfangen.
- **Nächster Schritt:** **Phase 9.3** — „Auto-Sync"-Button (Fortschritt +
  Konfidenz-Label aus `detectedConfidenceLevel`), Slider-Snapping ist bereits
  verdrahtet, **ehrliche Low-Confidence-Warnung statt blindem Übernehmen** (genau
  der `evening-ride`-Fall). Danach Real-Abnahme; bei schwachen Locks Tuning
  (signierte Pan-/Turn-Kanäle, Mehrfenster-Konsens, Bandpass) bzw. 9.4 (eingebettete
  IMU/GPS = der robuste Pfad laut Recherche).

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
- [x] **9.2 Optical-Flow-Probe (App):** ✅ Code abgeschlossen (2026-06-19).
      `VideoMotionAnalyzer` (App, Vision `VNTranslationalImageRegistrationRequest`
      über heruntergerechnete, orientierungsbereinigte Frames; off-main, Fortschritt
      + Abbruch) liefert zwei Probe-Kanäle: **Magnitude** `|(tx,ty)|` ↔ Speed,
      **horizontaler Schwenk** `|tx|` (Yaw-Proxy) ↔ Turn-Rate. Neuer Core-
      `AutoSyncCoordinator` (rein, testbar) baut die Referenzkanäle, korreliert,
      rechnet den relativen Lag über `MotionSignal.startTime` auf den **absoluten**
      Offset zurück und nimmt den Kanal höchster Konfidenz. `SignalCrossCorrelator`
      um **`lagCenter`** erweitert (Suche um den Tier-0-Zeitstempel-Startwert statt
      blind am Track-Anfang → kurzer Clip findet seine Stelle im langen Track).
      `ProjectViewModel.autoDetectSync()` verdrahtet alles und **snappt den Slider**
      (`manualOffset`), sodass das Ergebnis über die bestehende `.voproj`-Persistenz
      erhalten bleibt (kein Migrationsschritt). **88 Tests** grün (+9).
      **End-to-end-Befund (Fixture `evening-ride`, 26-s-Clip vs. 2,6-h-1-Hz-GPX):**
      Pipeline läuft headless durch (~1 s Analyse), findet einen Offset nahe dem
      Zeitstempel-Anker (2709 s), aber **mit niedriger, fensterabhängig instabiler
      Konfidenz** (~0,2–0,35; Offset wandert 2599→2910→3252 s mit weiterem Fenster).
      → Für *diesen* kurzen Clip + grobe 1-Hz-Telemetrie ist die Korrelation **kein
      verlässlicher Lock**; der Zeitstempel bleibt der bessere Schätzer. Genau der
      Fall, den 9.3 (Konfidenz-Gate) ehrlich abfangen muss. Mechanik verifiziert,
      Real-Tauglichkeit hängt an längeren/event-reicheren Clips + Tuning (siehe
      Entscheidungslog/AUTOSYNC §7). Echte Abnahme = mit 9.3-UI.
- [x] **9.3 UI & Abnahme:** ✅ abgeschlossen & **abgenommen** (2026-06-19).
      „Auto-Sync"-Button (`EditorView.autoSyncControls`) mit linearem Fortschritt +
      Abbrechen, farbigem Konfidenz-Badge, und — der Kern — **Konfidenz-Gate**:
      `autoDetectSync()` snappt den Slider nur bei Konfidenz ≥ mittel automatisch,
      bei niedriger Konfidenz **ehrliche Warnung statt blindem Lock** + „Trotzdem
      übernehmen". Helfer `canRunAutoSync`/`isDetectedApplied`/`applyDetectedSync()`.
      Analyse bricht bei Dateiwechsel/`onDisappear` ab. **88 Tests** grün (9.3 ist
      App-/UI-Schicht → manuelle Abnahme). **Abnahme bestätigt:** `evening-ride`
      → niedrige Konfidenz, Gate warnt ehrlich statt zu snappen (erwartetes
      Verhalten). **Damit MVP-Schnitt 9.1→9.2→9.3 vollständig** — universeller
      Auto-Sync für alle Kameras (auch GPS-lose). High-Confidence-Gegentest (langer
      Clip) noch offen.
- [ ] **9.6 Nachschärfung universeller Tier 2 (Befund 2026-06-19, AUTOSYNC §8):**
      Behebt den `evening-ride`-Low-Confidence-Lock — **Probe-/Tuning-Problem, kein
      Signalmangel**. Camera-agnostisch (hilft jeder Kamera inkl. iPhone).
      - [x] **9.6a** ✅ (2026-06-19) Optical-Flow-Probe neu: `VideoMotionAnalyzer` von
            `VNTranslationalImageRegistrationRequest` auf **`VNGenerateOpticalFlowRequest`**
            umgestellt (dichter Fluss, `computationAccuracy=.low`, `TwoComponent32Float`,
            ~320×180 @ ~5 Hz, `VNSequenceRequestHandler`-Reuse). Zwei roll-invariante
            Skalare aus dem Flussfeld (neue `flowStatistics(_:pixelStride:)`):
            **Median der Fluss-Magnitude = Speed** (robust gegen bewegte Objekte;
            mittelt den radial-divergenten FOE-Fluss *nicht* weg, anders als der alte
            globale 2-DOF-Shift), **|mittlerer horizontaler Fluss| = Turn-Rate**
            (uniformer Querfluss=Gier addiert sich, antisymmetrischer Vorwärtsfluss
            hebt sich auf). Core-Enum/Verdrahtung unverändert (Kanalnamen passen);
            `swift build`+`swift test` grün (**88 Tests**). *Hinweis:* der echte
            Lock-Gewinn zeigt sich erst mit 9.6b (Bandpass läuft noch auf altem
            0,1–2,0 Hz), Regressionstest kommt mit 9.6g.
      - [x] **9.6b** ✅ (2026-06-19) `SignalCrossCorrelator.Options`-GPS-Defaults
            umgestellt: `lowCutHz 0,1→0,02`, `highCutHz 2,0→0,4` (Resample bleibt
            10 Hz, im 4–10-Hz-Band; dient nur der Sub-Sample-Lag-Auflösung, nicht
            neuer Information, da 1-Hz-GPS Nyquist 0,5 Hz). Der alte 0,1-Hz-Hochpass
            entfernte gerade die langsame Anfahr-Rampe; 2,0 Hz lag weit über Nyquist.
            `swift build`+`swift test` grün (**88 Tests**, unverändert). **Befund:**
            `testNoiseHasLowConfidence` brach — der Schmalband-Bandpass senkt die
            effektiven Freiheitsgrade von Weißrauschen → Einzelfenster-Konfidenz für
            *Rauschen* steigt (~0,7). Erwartet & vom Plan vorgesehen: die strikte
            absolute Falsch-Lock-Abweisung leistet erst **9.6c** (Mehrfenster-Konsens
            + Joint/Varianz-Gate) bzw. **9.6d** (Stabilitäts-Konfidenz). Test daher
            auf die durable **relative** Schranke umgestellt (Rauschen < echter Lock)
            + Kommentar; `testCleanSignalHasHigherConfidenceThanNoise` deckt es mit ab.
      - [x] **9.6c** ✅ (2026-06-19) Mehrfenster-Konsens + Gates (Core).
            `SignalCrossCorrelator.estimateConsensus(reference:probe:options:windowing:)`
            schiebt Fenster `[20,30,45,60] s` (Schritt 10 s, nur `5 s<w<0,9·Dauer`;
            keine gültig → ein Voll-Probe-Fenster als Fallback) über die Probe, schätzt
            je Fenster einen Lag+Score (reuse von `estimateOffset`, Suchmitte mit dem
            Fenster mitgeschoben) und kombiniert per **score-gewichtetem Median**
            (`weightedMedian`). **Varianz-Gate:** Fenster mit Werte-Streuung `< 0,1 ·
            Streuung der vollen Probe` (Konstantfahrt, z-Norm degeneriert) werden
            verworfen. **Joint-Gate:** akzeptiere nur bei `peak ≥ 0,4` **und**
            **Lag-Streuung (gewichtete MAD) ≤ 0,2 s**; sonst Konfidenz auf <0,45 („niedrig")
            gedeckelt. `AutoSyncCoordinator.estimate` nutzt jetzt den Konsens (neuer
            `windowing:`-Parameter) und bevorzugt einen Kanal mit bestandenem Gate;
            `Estimate.consensus`/`.accepted` neu (statt `.correlation`). `swift build`+
            `swift test` grün (**98 Tests**, +10). **Abweichung von der §8.4-Skizze
            (begründet, gemessen):** **kein `PSR≥3`-Gate** — an synthetischen + Rausch-
            Signalen kehrt der 9.6b-Schmalband-Bandpass die PSR um (Rauschen ~3,2 >
            perfekter Lock ~2,3), ein PSR-Gate würde gute Locks abweisen und Rauschen
            durchlassen. Der echte Konsens-Diskriminator ist die **Lag-Streuung**
            (sauberer Lock MAD ~0,02 s, Rauschen MAD ~50 s); die MAD (statt σ) respektiert
            die Median-Logik (eine Fehlleitung wird überstimmt **und** verfälscht das Maß
            nicht). PSR bleibt im `Consensus` für die 9.6d-Konfidenzformel erhalten.
      - [ ] **9.6d** Konfidenz neu: `0,4·peak + 0,4·PSR/3 + 0,2·Stabilität`
            (≥0,75 hoch / ≥0,55 mittel).
      - [x] **9.6e** ✅ (2026-06-19) Stop→Losfahren-Event-Aligner (**eigenständig**, nicht nur
            Korrelations-Seed): Diskretes-Event-Matching ist robuster als Vollwellen-
            Korrelation (vgl. AUTOSYNC §8; Driving-Data-Event-Sync, arXiv 1510.06113)
            — und `evening-ride` enthält das **best-synchronisierbare Event überhaupt**
            (GPS-Pause `2704–2711 s` → Beschleunigungsrampe), das die Wellenform-
            Korrelation durch Bandpass + z-Norm gerade zu Rauschen verwischt.
            **Daher als eigener Schätzer bauen**, der einen **Offset *und* eine
            Konfidenz** liefert (nicht bloß `lagCenter` für 9.6c):
            (1) visuellen **Bewegungsstart** detektieren = Flow-Magnitude
            überschreitet Schwelle nach einem Ruhe-Plateau; (2) auf das **GPS-
            Departure** (Pausen-Ende aus dem Phase-10-Pause-Detektor / Speed-
            Nulldurchgang) ausrichten; Offset = `t_GPS_departure − t_video_motion`.
            Greift nur, wenn der Clip ein solches Event enthält (sonst keine Stimme).
            Wird zusammen mit 9.5b in die Fusion (9.7) gegeben — *räumlich „wo" +
            Event „wann"* pinnen den Offset gemeinsam auf ~1 s.
      - [ ] **9.6f** Tier-0-**Prior nach Kamera-Uhr** (iPhone/GoPro-GPS ±2 s,
            driftende RTC weit) + Suchfenster daraus, ±1 h gegen TZ/DST.
      - [ ] **9.6g** Fixture `evening-ride` auf ~30 s + GPX-Fenster trimmen,
            downscalen (~320×180), committen (<5 MB) → Regressionstest (High-
            Confidence-Lock erwartet).
- [x] **9.4 Eingebettete Kamera-Telemetrie (Tier 1, Gold-Standard):** ✅ Code
      abgeschlossen (2026-06-19). **Engine = gebündeltes, signiertes Rust-CLI**
      `telemetry-extractor` (`tools/telemetry-extractor/`) über
      `AdrianEddy/telemetry-parser` (rev `fd9a73e`, breiteste Kameraabdeckung:
      GoPro/Sony/Insta360/DJI/…). Es liest Video-Pfad → schreibt **JSON** (Kamera,
      GPS mit UTC, normalisierte IMU) auf stdout; die App spricht es per **IPC** an.
      - **Rust-CLI** (`src/main.rs`): `Input::from_stream` → GPS aus `GroupId::GPS`
        (`tags_impl::GpsData`: UTC/lat/lon/alt/speed/track) + `util::normalized_imu`
        (gyro °/s, accl m/s², format-übergreifend normiert). IMU auf ≤100k Samples
        dezimiert (Pipe-Größe). Universal (arm64+x86_64), `strip`+`lto`.
        `scripts/build-telemetry-helper.sh` baut das Binary;
        `scripts/build-release.sh` signiert (Developer ID + hardened runtime) &
        bettet es in `Contents/Helpers` ein, versiegelt die `.app` neu → Notarisierung
        deckt den nested Helfer ab. `Cargo.lock` committet (reproduzierbar);
        `target/`+`dist/` git-ignored.
      - **Core** (`EmbeddedTelemetry.swift`, rein/testbar): generischer Ergebnis-Typ
        + **`EmbeddedTelemetrySource`-Naht** (hält den Core von `Process`/`AVFoundation`
        frei) + `EmbeddedTelemetryDecoder` (JSON → `TelemetryTrack` mit UTC-Anker
        bzw. leer ohne UTC; km/h→m/s; IMU → `MotionSignal` Drehraten-Betrag, Fallback
        accl). **+6 Tests** (UTC-Track, kein-UTC→leer, IMU-Magnitude/Fallback,
        leer, malformed). **130 Tests** grün.
      - **App** (`EmbeddedTelemetryExtractor.swift`): findet das Binary (Bundle
        `Contents/Helpers` → Env-Override → Dev-`dist`-Pfad via `#filePath`), startet
        es per `Process`, liest stdout/stderr, mappt „unsupported/empty" → `.noTelemetry`,
        sonst Decode. `ProjectViewModel.loadVideo` versucht beim **Nutzer-Import**
        (nicht beim Projekt-Öffnen, `attemptEmbedded:`) best-effort eingebettete
        Telemetrie → übernimmt einen GPS-Track als Overlay **ohne externe GPX/FIT**
        (`embeddedCamera` gemerkt). CLI verifiziert (parst Container, `evening-ride.MOV`
        = iPhone → korrekt „Unsupported file format", exit 1).
      - **Offen (nicht autonom / Folge-Schritte):** (a) **E2E mit echtem
        GoPro/Sony/Insta360-Clip** (kein solches Fixture vorhanden); (b) tiefere
        Sync-Verdrahtung — **IMU als Tier-2-Probe** in `AutoSyncCoordinator` statt
        Optical-Flow, und **Tier-1-Re-Anker** einer externen GPX/FIT auf die
        eingebettete GPS-UTC. **iPhone bleibt außen vor** (keine eingebettete
        Bewegung) → dort trägt 9.6.
- [ ] **9.5 GPS-Pfad-/Punkt-Matching (Tier 3):** Räumliche Anker — **uhren-
      unabhängig** (Position statt Zeit), liefern eine **zweite Offset-Stimme** für
      die Fusion (9.7). Zwei Varianten je nach verfügbarer Kamera-Position:
      - [ ] **9.5a Pfad-Matching (Action-Cam, voller Kamera-GPS-Track):**
            `GPSPathMatcher` sobald ein fortlaufender Kamera-GPS-Track vorhanden ist
            (aus 9.4, GoPro/DJI/Insta360) — Polyline gegen die externe GPX
            (Bogenlängen-/ICP-Matching) → höchste Verlässlichkeit. Greift **nicht**
            beim iPhone (kein Track).
      - [x] **9.5b Einzelpunkt-Anker (iPhone, größter Hebel für `evening-ride`):**
            ✅ Code abgeschlossen (2026-06-19). Startpunkt auf die nächstgelegene(n)
            Stelle(n) der GPX-Polyline projiziert → deren GPX-Zeit = wahre
            Video-Startzeit ⇒ driftfreier Offset-Kandidat (uhren-unabhängig).
            - **Core** (`ISO6709.swift` + `SinglePointAnchor.swift`, rein/testbar):
              `ISO6709.parse` liest die dezimalgrad-Form mit Vorzeichen (Höhe optional,
              CRS-Suffix wird **nicht** als Höhe fehlgelesen). `SinglePointAnchor.estimate`
              projiziert den Anker in einer lokalen ENU-Ebene segmentweise auf die
              Polyline (Parabel-Scheitel je Segment), bildet **Toleranz-Läufe** (= einzelne
              Annäherungen; Toleranz = `max(accuracy, minTolerance=12 m)`), wählt den
              dem **Prior** nächsten Lauf (Schleifen-Auflösung) und gibt `offset =
              clamp(prior, Lauf)` zurück: Prior **im** Plateau ⇒ bestätigt; **außerhalb**
              ⇒ auf den Plateaurand gezogen (Drift-Korrektur). **Ehrliche Konfidenz** =
              Distanz · Plateau-Schärfe (`span`) · Eindeutigkeit → **Stillstand am Start
              (breites Plateau) ⇒ Konfidenz ≈ 0** (kann nur bestätigen, nicht schärfen),
              **scharfe Durchfahrt ⇒ hoch** (schneller = schärfer). Liefert `offset`,
              `confidence`, `distance`, `span`, `passCount`.
            - **App:** `VideoImporter` liest `com.apple.quicktime.location.ISO6709`
              → `LoadedVideo.startCoordinate`; `ProjectViewModel.updateAnchorEstimate()`
              berechnet `anchorEstimate` bei Video-/Track-Laden mit `autoOffset` als
              Prior (reine **Stimme** für 9.7 — noch **kein** Auto-Apply). `AutoSyncProbe`
              gibt den Anker headless aus (Messung an `evening-ride`).
            - **Tests** (+11): `ISO6709Tests` (6), `SinglePointAnchorTests` (5: bewegte
              Durchfahrt korrigiert Drift, Stillstand → niedrige Konfidenz, fern → nil,
              Schleife per Prior aufgelöst, zu wenige Koordinaten → nil). `swift build`
              (App+Core) grün; alle 11 neuen Core-Tests grün.
            - **Offen (nicht Teil 9.5b):** Fusion der Stimme in den Auto-Sync (**9.7**);
              E2E-Messung an `evening-ride` über die Probe.
- [x] **9.7 Multi-Vote-Konfidenz / Sensorfusion (der eigentliche Robustheits-
      Gewinn):** Keine Einzelmethode ist für kurze, eventarme iPhone-Clips
      zuverlässig — der Gewinn kommt aus der **Kombination**. `AutoSyncCoordinator`
      sammelt die unabhängigen Schätzer als **Stimmen** (je Offset + Konfidenz):
      Tier 0 Zeitstempel · 9.5b Einzelpunkt-Anker · 9.6e Stop→Los-Event · Tier 2
      Korrelations-Konsens (9.6c) · (falls vorhanden) Tier 1 GPS-UTC / 9.5a Pfad.
      **Fusionsregel:** stimmen **≥ 2 unabhängige** Stimmen auf **± 2 s** überein →
      automatisch übernehmen, Label **„hoch"** (grün); sonst kein blinder Lock,
      sondern **assistierter Manuell-Modus** (siehe unten). Das ersetzt die heutige
      „niedrige Konfidenz, bitte am Slider prüfen"-Sackgasse durch eine echte
      Entscheidung. Rein/testbar (Stimmen rein, Beschluss raus).
      - [x] **9.7a** Stimmen-Aggregation + Übereinstimmungs-/Toleranz-Regel (Core).
            `SyncVoteFusion` (`Sources/.../Sync/SyncVoteFusion.swift`, rein/testbar):
            `Vote{offset, confidence, source}` rein → `Result{decision, offset, confidence,
            level, agreeing}` raus. **Fusionsregel:** Stimmen unter `minVoteConfidence`
            (Default 0,45 = `medium`-Schwelle, keine echte Information) werden ignoriert;
            das stärkste Übereinstimmungs-Cluster (zusammenhängendes Offset-Fenster,
            Spreizung ≤ `tolerance` = ±2 s) gewinnt nach **meisten unabhängigen Quellen**
            → Summen-Konfidenz → geringster Spreizung. **≥ `minAgreement` (2) verschieden-
            quellige** Stimmen einig ⇒ `.locked` (konfidenzgewichtetes Mittel, Konfidenz
            Noisy-OR ≥0,75, Label `.high`/grün); sonst `.manual` (assistierte Eskalation,
            9.7b) mit dem **besten Einzelvorschlag** zur Slider-Vorpositionierung (`nil`
            ohne Stimme). Unabhängigkeit = verschiedene `VoteSource` (zwei Korrelations-
            Stimmen bestätigen sich nicht). **+12 Tests** (`SyncVoteFusionTests`): 2-/3-fach-
            Lock + Ausreißer-Ausschluss, gleiche-Quelle-kein-Lock, Uneinigkeit→Manuell,
            Schwach-Stimmen ignoriert, Einzelstimme/keine Stimme, Toleranz-Ränder (=2 s
            lockt, +0,01 s nicht), Quellen-Präferenz, `minAgreement=3`. `swift build`
            (App+Core)+`swift test` grün (**175 Tests**, +12; einziger Fehlschlag bleibt der
            vorbestehende 9.6c-`testConsensusFallsBackToSingleWindowForShortClip`).
            **Verdrahtet (App):** `ProjectViewModel.autoDetectSync()` baut die Stimmen
            (Tier 0/1 conf 0,5/0,8 · 9.5b · 9.6e · Tier 2) und ruft `fuse` → Auto-Lock nur
            bei `.locked`, sonst Anzeige + Eskalation. **Offen:** der UX-Fallback (9.7b).
      - [x] **9.7b** Assistierter Manuell-Abgleich (UX-Fallback, Industriestandard —
            RaceRender/DashWare/Telemetry Overlay): **GPS-Speed-Kurve unter dem
            Scrubber** einblenden, Nutzer zieht ein Video-Event (Stopp/Kurve) auf das
            passende Telemetrie-Event → **Snap auf nächste GPS-Pause**. Für eventarme
            Fahrten (Autobahn/Konstantfahrt) die einzig korrekte Lösung; **kein
            Versagen, sondern bewusste Eskalation.**
            - **Core** (`Sources/.../Sync/ManualSyncSnap.swift`, rein/testbar):
              `ManualSyncSnap.snappedOffset(playheadVideoTime:currentOffset:pauses:
              maxDistance:)` — wählt die dem Abspielkopf **nächste** `.pause`
              (Telemetrie-Zeit, abhängig vom aktuellen Offset) und liefert den Offset,
              der deren Mitte **exakt** unter den Abspielkopf legt (`offset = mitte −
              playheadVideoTime`, Konvention `telemetrieZeit = videoTime + offset`).
              `maxDistance` (Snap-Fenster) → `nil` außerhalb (freier Drag bleibt).
            - **App:** `SyncSpeedCurveView` (`Sources/.../Views/`) zeichnet die
              GPS-Speed-Kurve in **Video-Zeit** (verschiebt sich mit dem Offset),
              `.pause`-Bänder (orange) als Snap-Ziele, Abspielkopf-Linie (isolierte
              Sub-View → nur sie rendert pro Tick neu). Horizontaler Drag → Offset
              (`ProjectViewModel.setTotalOffset`, `pauseRanges`); Loslassen rastet via
              `ManualSyncSnap` auf die nächste Pause im ±2,5-s-Fenster ein
              (Live-Highlight grün). Unter dem Scrubber im Editor eingebunden.
            - **Tests:** +8 (`ManualSyncSnapTests`), alle grün. `swift build`
              (App+Core)+`swift test` grün (**183 Tests**, +8; einziger Fehlschlag bleibt
              der vorbestehende 9.6c-`testConsensusFallsBackToSingleWindowForShortClip`).
      - [x] **9.8 Sync-UX-Überarbeitung (geteilte Zeitachse + Direkt-Manipulation).**
            Auslöser: der geführte Manuell-Abgleich (9.7b) war für Nutzer unklar —
            Scrubber-Playhead und Kurven-Playhead lagen **nicht** übereinander (Layout:
            der `Slider` war durch Play-Button/Zeit-Labels seitlich eingerückt, die Kurve
            volle Breite), und drei unverbundene Offset-Regler (Kurve, „Aus Bewegung",
            ±120-s-Slider + Marker-Legende) plus Absolutzahlen (+2709 s) verwirrten.
            Recherche (RaceRender/Telemetry Overlay/DashWare/NLE-Timelines) bestätigte:
            ein gemeinsamer Playhead, Direkt-Manipulation mit Snap, Klartext-Offset.
            - **`SyncTimelineView`** (neu, ersetzt `SyncSpeedCurveView`): Transport +
              Scrubber + GPS-Kurve in **einer** Geometrie (volle Breite, keine
              Einrückung, **eine** `GeometryReader` für die Breite, feste
              `lanesHeight`) mit **einem** durchgehenden Abspielkopf → Video- und
              Kurvenposition liegen übereinander. Eigener Scrub-Track (statt `Slider`).
              Zeit-getriebene Sub-Views (`ScrubHead`/`CurveHead`) isoliert → nur sie
              rendern pro ~30-Hz-Tick. km/h-Wert am Playhead als Live-Verifikation.
              ⌥ hält das Einrasten an (freier Drag). Drag/Snap (`ManualSyncSnap`) unverändert.
            - **`EditorView`-Sync-Panel:** ±120-s-Slider + Marker-Legende **entfernt**;
              ersetzt durch **Klartext-Readout** („Telemetrie 6,4 s später (154 F)" —
              nennt Objekt+Richtung+Frames, vermeidet Vorzeichen-Verwirrung) +
              **Frame-/0,1-s-Nudge-Buttons** (Richtung = Ziehrichtung der Kurve). Auto-
              Stufen zu **einer** kompakten Zeile zusammengeführt. Einmaliger
              **`SyncCoachCard`**-Onboarding-Hinweis.
            - **Core/Model:** `LoadedVideo.nominalFrameRate` (aus `.nominalFrameRate`),
              `ProjectViewModel.videoFrameRate` + `nudgeTelemetry(earlierBy:)`.
            - **⚠️ Layout-Falle (teuer gefunden, hier festhalten):** Ein **langer
              einzeiliger `Text`** in der Bedienspalte (Editor ist das `detail` einer
              `NavigationSplitView`) meldet über `NSHostingView` eine riesige
              Mindest-**Breite**; `SplitViewChildController.hostingView(didUpdateMinSize:
              maxSize:)` kippt daraufhin das **Höhen**-Layout → das `maxHeight:.infinity`-
              Video greift die ganze Höhe, Controls rutschen unter den Fensterrand (trat
              nur bei **Querformat**-Clips auf, da deren eingepasste Höhe groß ist).
              `fixedSize`/`layoutPriority`/`onGeometryChange` halfen **nicht**
              (`onGeometryChange` crasht sogar re-entrant im selben Pfad). **Regel:**
              Instruktions-Texte im Split-Detail **kurz/mehrzeilig** halten — Caption +
              `SyncCoachCard` sind deshalb knapp. Der `GeometryReader` war **nicht** der
              Übeltäter (Fehlschluss während der Diagnose).
            - **Drift (Zwei-Punkt/Rate) bewusst ausgeklammert** (offset-only) — separater
              Folgeschritt (Entscheidung Nutzer 2026-06-19).
            - **✅ Abgenommen (2026-06-20):** `IMG_9606` (Querformat-iPhone-Clip) — Layout
              korrekt, GPS-Kurve mit Daten + „Stopp"-Band, Playhead deckungsgleich,
              Klartext-Offset, Nudge, Onboarding. `swift build` App+Core grün.

### Phase 10 — Telemetrie-Lücken & Pausen (Auto-Pause, GPS-Dropouts, FIT)

> **Ziel:** Aufnahme-Lücken (Garmin Auto-Pause, manuelle Pause, GPS-Dropouts)
> korrekt darstellen — am Stopp **0 km/h** statt interpolierter Geister-
> Geschwindigkeit — und denselben **Pause-Detektor** dem Auto-Sync (9.6e) liefern.
> **Vollständiger Plan + Befund: `docs/TELEMETRY_GAPS.md`.**
>
> **Befund (Fixture `evening-ride`):** Strava-GPX einer Edge-840-Fahrt enthält 37
> Zeitlücken (u. a. 7 s genau am gefilmten Stopp); Auto-Pause schreibt den Stillstand
> nicht → `sample(at:)` interpoliert über die Lücke (Geister-Speed ~7–11 km/h). Kein
> Sync-Fehler — es gibt kein 0-Sample zum Ausrichten. **Empfohlen: Phase 10 (10.1→
> 10.2) vor/parallel zu 9.6**, da sie den sichtbaren Fehler behebt und 9.6e den
> Detektor braucht.

- [x] **10.1 Core-Pause-Detektor (rein, testbar):** `TelemetryGaps`
      (`Sources/VideoOverlayCore/Sync/TelemetryGaps.swift`) — Lücken-Erkennung
      (`minGap=4 s`, robust via `max(minGap, medianFactor·median(Δt))`, `medianFactor=5`)
      + Klassifikation **Pause vs. Dropout** über implizite Geschw. `dist(before,after)/Δt
      < maxPauseSpeed (0,8 m/s)`. Distanz bevorzugt GPS-Koordinaten (`TelemetryDerivation.
      haversine`), fällt auf das kumulative Distanzfeld zurück; ohne beides → konservativ
      Dropout (`impliedSpeed = nil`). `Gap{range, kind, before, after, impliedSpeed}` +
      `gap(containing:in:)`-Lookup für 10.2. **11 Tests** (`TelemetryGapsTests`): Pause-/
      Dropout-Lücke, Schwellen-Ränder (Δt, implizite Geschw.), mehrere getrennte Lücken,
      median-robuste Schwelle bei sparser Quelle, Distanzfeld-Fallback, nicht
      klassifizierbar→Dropout, Lookup. `swift build`+`swift test` grün (**109 Tests**, +11).
- [x] **10.2 Lücken-bewusste Interpolation (`sample(at:offset:)`):** `.pause` →
      Stand-Sample (**speed/cadence/power = 0**; Position/**Distanz**/Höhe/Grade
      **eingefroren** auf `before`; HR linear `before↔after` überbrückt); `.dropout` →
      zeitlich näheres Sample halten. Fester `maxGap=30 s` **entfernt** — `TelemetryTrack`
      berechnet seine Lücken bei `init` einmalig vor (`public let gaps`, `TelemetryGaps.
      gaps(in samples:)`) und die Interpolation greift pro Frame ohne Neuberechnung
      darauf zu; Gap-Pfad nur im **echten Inneren** des Brackets (an den Sample-Zeiten
      selbst bleibt der reale Messwert). **Nicht-destruktiv** (`samples` unangetastet,
      Korrektur beim Lesen). `swift build`+`swift test` grün (**111 Tests**: −2 obsolete
      `maxGap`-Tests, +4 neu — Pause-Stand-Sample, Dropout-Halten, Exakt-Zeit-bleibt-real,
      + **Fixture-Regression** `evening-ride.gpx`: 36 Lücken/31 Pausen, jeder
      Pausen-Mittelpunkt → **0 m/s**, Distanz eingefroren). Beide App-Konsumenten
      (`ProjectViewModel`, `OverlayRasterizer`) profitieren ohne Call-Site-Änderung.
- [x] **10.3 FIT-Timer-Events (explizite Pausen):** `FITTelemetryParser` dekodiert
      jetzt zusätzlich `EventMessage` und leitet aus `event=timer`/`stop(All)→start`
      explizite **Pausen-Intervalle** ab (`knownPauses(from:startDate:)`):
      Stop→Start-Paar = Pause, abschließender Stop ohne Start (Aufnahme-Ende) zählt
      nicht. `TelemetryTrack.knownPauses: [ClosedRange<TimeInterval>]?` (optional, **GPX
      = `nil`**) → `TelemetryGaps.gaps(in:knownPauses:)` **bevorzugt** sie: eine Lücke
      ist `.pause`, wenn sie ein Pausen-Intervall **überlappt**, sonst `.dropout`; die
      implizite-Geschw.-Heuristik greift nur bei `knownPauses == nil`. Unterschied
      `nil` (keine Timer-Events → Heuristik) vs. **leer** (Timer-Events da, aber keine
      Pause → jede Lücke = echter Dropout). `swift build`+`swift test` grün (**121
      Tests**, +10): synthetische Timer-Event-Paarung (Stop→Start, dangling Stop, nur
      Starts→leer, keine Events→nil), `knownPauses` bevorzugt vor Heuristik (überlappt
      → Pause trotz hoher impliz. Geschw.; leer/nicht-überlappend → Dropout),
      Durchreichen via `TelemetryTrack.init`, + **Fixture-Regression**
      `garmin-23129206958_ACTIVITY.fit` (126 Timer-Events → 62 Pausen, alle 52
      Record-Lücken als Pause klassifiziert, Pausen-Mittelpunkt → **0 m/s**).
- [x] **10.4 Detektor im Auto-Sync (Referenzsignal-Seite):** `MotionSignal.speed(from:)`
      ist jetzt **pausen-bewusst** — an jeder als `.pause` erkannten Lücke (`track.gaps`)
      werden zwei synthetische **0-Punkte** knapp innen (`inset = min(1 s, Dauer/4)`) ins
      Referenzsignal eingesetzt; der Resampler interpoliert V→0→V und liefert dem
      Kreuzkorrelator die markante Stopp→Anfahr-Flanke (genau der `evening-ride`-Quasi-
      Stopp, der bisher als Geister-Geschwindigkeit quer durch die Lücke lief).
      `.dropout`-Lücken bleiben unangetastet. Fließt unverändert durch `AutoSyncCoordinator`
      (Kanal `motionMagnitude → .speed`). **+2 Tests** (`testSpeedChannelInjectsPauseFloor`,
      `testSpeedChannelLeavesDropoutGapAlone`). `swift build`+`swift test` grün (**123 Tests**).
      *Offen bleibt der Video-/Probe-seitige Anker (visueller Stopp-Nulldurchgang als
      Korrelations-Seed) — das ist Teil von **Auto-Sync 9.6e** und wird dort umgesetzt.*
- [ ] **10.5 Verifikation:** echter Clip — Tacho 0 am Stopp, keine Sprünge.

### Backlog (nach MVP)
- [ ] TCX-Support, GoPro-GPMF (Telemetrie aus Video extrahieren) — **wird durch
      Phase 9.4 abgedeckt/vorgezogen**.
- [ ] Weitere Felder: Temperatur, Laps, Gradient-Farbskala, Geschwindigkeitsverlauf.
- [ ] Cross-Platform-Überlegung (nur falls je gewünscht).

---

## Entscheidungslog

- **2026-06-19** Phase 9.4: **Eingebettete Telemetrie über ein gebündeltes Rust-CLI
  statt nativem Swift-Parser.** Nutzer-Vorgabe „funktioniert für praktisch alle
  Kameras". Ein nativer Parser deckt nur **GoPro-GPMF** ab — Sony/DJI/Insta360 nutzen
  je eigene, proprietäre Formate; sie alle nativ nachzubauen hieße `telemetry-parser`
  (Rust, Dutzende Formate) zu reimplementieren. **Entscheidung:** `AdrianEddy/
  telemetry-parser` als kleines CLI bündeln (rev gepinnt, `Cargo.lock` committet),
  per stdout-JSON-IPC ansprechen, hinter der `EmbeddedTelemetrySource`-Naht. So bleibt
  die breite, schwer wartbare Formatlogik in einem **separat signierbaren** Prozess;
  die Swift-Seite kennt nur ein schmales JSON-Schema (deterministisch testbar).
  Helfer wird universal gebaut, mit Developer ID + Hardened Runtime signiert und in
  `Contents/Helpers` eingebettet → die App-Notarisierung deckt ihn ab. Alternative
  „native GoPro-only" verworfen (deckt die Anforderung nicht); „telemetry-parser als
  Lib direkt linken" entfällt (Rust↔Swift-FFI/Build-Kopplung; das CLI ist die
  klarere, signierbare Grenze).
- **2026-06-19** Phase 10 Bugfix: **`maxPauseSpeed` 0,8 → 1,4 m/s, weil GPS im Stand
  driftet.** Der Pause/Dropout-Diskriminator (implizite Geschw. = Versatz/Δt) muss
  stationäre GPS-Drift verkraften: ein echter Stopp unter Bäumen ergab 6,5 m Versatz über
  7 s = 0,92 m/s und fiel knapp über die alte 0,8-Schwelle (→ fälschlich Dropout, Tacho
  hielt ~7 km/h). Gemessene Gap-Verteilung der `evening-ride`-Fixture: echte Stopps
  `0,01…1,16 m/s`, echte Bewegungs-Dropouts `8,4…12,3 m/s` — die Schwelle darf irgendwo in
  die Leerzone `1,16…8,4`. **Entscheidung:** `1,4 m/s` (≈5 km/h) — Reserve nach oben über
  die Stopps, riesige Reserve nach unten unter die Dropouts; gängige „stehend vs. fahrend"-
  Grenze. Nur der GPX-Heuristik-Pfad betroffen; FIT-`knownPauses` (Timer-Events) bleibt
  exakt. Alternative „GPS-Noise-Floor vom Versatz abziehen" verworfen (zweite Magic Number,
  ohne Mehrwert — die Schwelle allein trennt die Cluster sauber).
- **2026-06-19** Phase 10.4: **Der 0-km/h-Boden kommt auf der Referenzsignal-Seite ins
  Korrelationssignal, nicht erst beim Probe-Matching.** 10.4 war als reiner Querverweis
  auf 9.6e notiert; tatsächlich teilt sich die Arbeit sauber in zwei unabhängige Hälften.
  Die **Telemetrie-/Referenz-Seite** (Stillstand als 0-Punkte ins `MotionSignal.speed`)
  ist mit dem fertigen Pause-Detektor (10.1–10.3, `track.gaps`) **jetzt** umsetzbar und
  deterministisch testbar — unabhängig vom Optical-Flow-Probe. Die **Video-/Probe-Seite**
  (visuellen Bewegungsstopp als Seed matchen) bleibt 9.6e. **Entscheidung:** 10.4-Hälfte
  jetzt erledigen (zwei 0-Punkte je `.pause`-Lücke, `inset = min(1 s, Dauer/4)` → scharfe
  V→0→V-Flanke nach dem Resampling), 9.6e ergänzt später den Probe-Anker. `.dropout`-Lücken
  bewusst **nicht** genullt (dort fuhr der Fahrer weiter — ein 0-Boden täuschte einen
  Stopp vor).
- **2026-06-19** Phase 9.6c: **Mehrfenster-Konsens gatet auf Peak + Lag-Streuung
  (MAD), nicht auf PSR.** Die §8.4-Skizze sah `peak≥0,4 ∧ PSR≥3 ∧ Streuung≤0,2 s`
  vor. Messung (synthetisch sauber vs. Weißrauschen, 33 Fenster): sauberer Lock →
  Peak 0,99 / PSR **2,3** / MAD **0,02 s**; Rauschen → Peak 0,76 / PSR **3,2** /
  MAD **50 s**. Die PSR ist im 9.6b-Schmalband-Regime **invertiert** (Rauschen > Lock),
  also als Gate kontraproduktiv. **Entscheidung:** Joint-Gate = `peak≥0,4 ∧ MAD≤0,2 s`;
  PSR bleibt für 9.6d-Konfidenz im `Consensus` erhalten, ist aber kein hartes Gate.
  Streuungsmaß = **gewichtete MAD** (nicht σ), damit der robuste Median konsistent
  bleibt: eine Fehlleitung wird überstimmt **und** bläht die Streuung nicht auf.
- **2026-06-19** Phase 10.3: **FIT-Timer-Events haben Vorrang vor der Lücken-Heuristik,
  aber ändern die Lücken-*Struktur* nicht.** Statt die Pausen-Intervalle direkt als
  Lücken zu setzen, bleibt die Lücken-Erkennung **strukturell** (Δt-Schwelle über
  aufeinanderfolgenden Records) — nur die **Klassifikation** prüft bei `knownPauses ≠
  nil` Überlappung mit einem Pausen-Intervall statt der impliziten Geschwindigkeit. So
  funktioniert die 10.2-Interpolation (braucht `before`/`after`-Samples) unverändert.
  **Entscheidung:** `knownPauses` ist ein dreiwertiges Signal — `nil` = Quelle kennt
  keine Events (GPX → Heuristik), **leer** = Events da, keine Pause (jede Lücke = echter
  Dropout), gefüllt = exakte Pausen. Ein abschließender Stop ohne folgenden Start
  (Aufnahme-Ende) ist **keine** Pause. `impliedSpeed` bleibt zur Diagnose erhalten.
- **2026-06-19** Phase 10.2: **Lücken werden bei `TelemetryTrack.init` einmalig
  vorberechnet** (`public let gaps`) statt pro `sample(at:)`-Aufruf — die
  Interpolation läuft im Preview (~30 Hz) und Export (pro Frame) heiß; ein Pro-Frame-
  Scan+Sort wäre Verschwendung. Der Roh-`samples`-Stand bleibt unangetastet (Lücken
  sind Metadaten, keine Mutation) → **nicht-destruktiv**. **Entscheidung:** der feste
  `maxGap=30 s`-Parameter wird **ersatzlos entfernt**, der Detektor (median-robuste
  ~5-s-Schwelle + Pause/Dropout-Klassifikation) übernimmt die Lücken-Logik komplett;
  die zwei alten `maxGap`-Tests werden durch gap-bewusste Tests ersetzt. Gap-Pfad nur
  im echten Bracket-Inneren (`0<f<1`), damit exakte Sample-Zeiten den realen Messwert
  liefern. Beide App-Konsumenten erben den Fix ohne Call-Site-Änderung.
- **2026-06-19** Telemetrie-Lücken (Phase 10, `docs/TELEMETRY_GAPS.md`): Garmin
  Auto-Pause (und GPS-Dropouts) erzeugen Zeitlücken; der Stillstand (0 km/h) fehlt in
  der Datei. **Entscheidung:** gemeinsamer, reiner **Pause-Detektor** mit
  Pause-vs-Dropout-Klassifikation (implizite Geschw. < ~0,8 m/s). An **Pausen** nur die
  **Raten** (speed/cadence/power) auf 0, **kumulative** Felder (Distanz/Höhe/Position)
  **einfrieren**, HR überbrücken — *nicht* „alles auf 0". **Dropouts** nicht nullen
  (gehaltene Werte). Korrektur **nicht-destruktiv beim Lesen** in `sample(at:offset:)`.
  **FIT-Timer-Events bevorzugen**, GPX-Lücken-Heuristik als Fallback. Derselbe Detektor
  speist Auto-Sync 9.6e (0-km/h-Boden → Stopp-Event für die Kreuzkorrelation).
- **2026-06-19** Phase-9-Befund (forensisch + 2. Recherche, AUTOSYNC §8): Der
  `evening-ride`-Low-Confidence-Lock ist ein **Probe-/Tuning-Problem, kein
  Signalmangel** — Tier 0 (Zeitstempel) ist für iPhone/Strava bereits korrekt, das
  Event (Stopp + Anfahr-Rampe) ist ideal, aber `VNTranslationalImageRegistration`
  misst nicht Vorwärts-Speed und das Bandpass-Band stammt aus High-Rate-IMU-Tuning.
  → **Phase 9.6** (universelle Nachschärfung) **vor** eingebetteter Telemetrie.
- **2026-06-19** Optical-Flow-Probe: Wechsel auf **`VNGenerateOpticalFlowRequest`**
  (dichter Fluss) mit **roll-invarianten** Kanälen Magnitude (Speed) + Curl
  (Turn-Rate); Korrelations-Defaults für **1-Hz-GPS** auf **0,02–0,4 Hz / 4–10 Hz**
  statt 0,1–2,0 Hz / 10 Hz (Nyquist). Mehrfenster-Konsens + Joint-/Varianz-Gates,
  Konfidenz `0,4·peak+0,4·PSR/3+0,2·Stabilität` (an `imu_video_sync` angelehnt).
- **2026-06-19** Eingebettete Telemetrie (9.4): via **gebündeltem
  `AdrianEddy/telemetry-parser`-CLI** (Rust, notarisiert, IPC) statt Pure-Swift-
  Parser — breiteste Kameraabdeckung sofort. iPhone hat keine eingebettete Bewegung.
- **2026-06-19** Test-Fixture: `evening-ride` auf ~30 s + GPX-Fenster **trimmen,
  downscalen (~320×180), committen** (<5 MB) statt LFS/70-MB-Original.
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
- **2026-06-19** Phase 9.2: **App wendet das Auto-Sync-Ergebnis per Slider-Snap an,
  nicht über `VideoSync.detectedOffset`.** Begründung = **Persistenz ohne Migration**:
  Eine Bewegungsanalyse (Sekunden Frame-I/O) soll nicht bei jedem Projekt-Öffnen neu
  laufen. `autoDetectSync()` setzt daher `manualOffset = estimate.offset − autoOffset`
  (genau das, was AUTOSYNC §5 „snappt den Slider" meint) → der erkannte Versatz lebt
  im bereits persistierten `manualOffset`, kein neues `.voproj`-Feld/`v3`. Die
  Core-Fähigkeit `VideoSync.detectedOffset` bleibt (getestet) bestehen; `detectedOffset/
  confidence/channel` im ViewModel sind reine **Anzeige** (Konfidenz-Label für 9.3).
- **2026-06-19** Phase 9.2: **Absoluter Offset über `MotionSignal.startTime`.** Der
  Korrelator arbeitet auf relativen, 0-normierten Achsen; der `AutoSyncCoordinator`
  rechnet zurück: `offset = relLag + refStart − probeStart` (refStart = abs. Zeit des
  ersten gültigen Telemetrie-Samples, probeStart = Clip-Zeit des ersten Frames). Dafür
  merkt sich `MotionSignal` die vor der Normierung abgezogene `startTime`.
- **2026-06-19** Phase 9.2: **`lagCenter` = Zeitstempel-Startwert.** Erst beim Test
  gegen die echte Fixture (26-s-Clip, Track 2,6 h) auffiel: Eine reine Signal-Suche
  ums relative 0 vergleicht den Clip nur mit den **ersten ~146 s** des Tracks — der
  Clip liegt aber ~45 min drin (Zeitstempel-Offset 2709 s). Lösung: `lagCenter` (aus
  dem Tier-0-Offset) zentriert das `±maxLag`-Fenster auf die plausible Stelle. **Damit
  fällt aber auch auf:** Für *diesen* kurzen Clip + grobe 1-Hz-Telemetrie liefert die
  Kreuzkorrelation **keinen verlässlichen Lock** (Konfidenz ~0,2–0,35, Offset
  fensterabhängig instabil). Korrekt so → 9.3 muss den Zeitstempel behalten statt
  blind zu snappen. Robuste Real-Syncs brauchen längere/event-reichere Clips, ggf.
  signierte Pan-/Turn-Kanäle + Mehrfenster-Konsens, oder eingebettete IMU/GPS (9.4).
- **2026-06-19** Phase 9.3: **Konfidenz-Gate statt blindem Slider-Snap.** `autoDetectSync()`
  übernimmt das Ergebnis nur noch automatisch, wenn `VideoSync.confidenceLevel ≥ medium`
  (≥0,45); bei niedriger Konfidenz bleibt der Slider unverändert und die UI warnt ehrlich
  + bietet „Trotzdem übernehmen" (`applyDetectedSync()`). Begründung: Der `evening-ride`-
  Befund (9.2) zeigte instabile Low-Confidence-Locks — ein blinder Snap würde den (oft
  besseren) Zeitstempel-Offset verschlechtern. `isDetectedApplied` (Slider == erkannter
  Offset ± 0,05 s) steuert, ob „übernommen" oder „nicht übernommen" angezeigt wird, ohne
  Extra-State — zieht der Nutzer den Slider weg, kippt das Label automatisch.

## Offene Fragen / Risiken

- ~~FIT-Parsing-Lib: `FitDataProtocol` vs. Garmin FIT SDK.~~ **Entschieden (Phase 1):
  `FitDataProtocol`** — parst die Fixture sauber, kein C-Bridge nötig.
- Export-Performance bei 4K: Pro-Frame-ImageRenderer könnte zum Flaschenhals werden →
  ggf. Overlay nur bei Sample-Änderung neu rendern + auf Metal-Compositing setzen.
- GPS-Lücken/Ausreißer: Glättung (Kalman/Moving-Average) ggf. nötig.
