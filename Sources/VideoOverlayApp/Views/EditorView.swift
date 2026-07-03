import SwiftUI
import VideoOverlayCore

/// Phase 3: Live-Vorschau. `AVPlayer` zeigt das Video, darüber liegt das
/// (Platzhalter-)Overlay. Ein Periodic Time Observer treibt `previewTime`,
/// woraus der interpolierte `TelemetrySample` für das Overlay entsteht.
struct EditorView: View {
    @Environment(ProjectViewModel.self) private var project

    @State private var controller = PreviewController()
    /// Overlay-Anpassungs-Inspector eingeblendet? (Phase 8.1)
    @State private var showsInspector = false
    /// Layout-Bearbeitungsmodus aktiv? Blendet die Drag-Handles ein (Phase 8.2b).
    @State private var isEditingLayout = false
    /// Im Inspector/Editor ausgewähltes Modul (für Pro-Modul-Größe).
    @State private var selectedModule: OverlayModule?
    /// Laufende Auto-Sync-Bewegungsanalyse (Phase 9.3) — abbrechbar.
    @State private var autoSyncTask: Task<Void, Never>?
    /// Einmaliger Hinweis beim ersten Betreten des Layout-Modus (persistiert).
    @AppStorage("hasSeenLayoutEditHint") private var hasSeenLayoutEditHint = false
    /// Einmaliger Onboarding-Coach für den geführten Sync (persistiert).
    @AppStorage("hasSeenSyncHint") private var hasSeenSyncHint = false

    var body: some View {
        Group {
            if project.hasVideo {
                previewStack
            } else {
                StagePlaceholder(
                    title: "Editor",
                    systemImage: "slider.horizontal.3",
                    message: "Zuerst ein Video im Import-Schritt laden.",
                    actionTitle: "Zum Import",
                    action: { project.stage = .importStage }
                )
            }
        }
        .navigationTitle("Editor")
        .toolbar {
            if project.hasVideo {
                Button {
                    isEditingLayout.toggle()
                } label: {
                    Label("Layout bearbeiten",
                          systemImage: isEditingLayout ? "square.dashed.inset.filled" : "square.dashed")
                }
                .help("Overlay-Felder frei positionieren")

                Button {
                    showsInspector.toggle()
                } label: {
                    Label("Overlay anpassen", systemImage: "paintbrush")
                }
                .help("Overlay anpassen (Farbe, Größe, Sichtbarkeit)")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WizardFooterBar(
                onBack: { project.stage = .importStage },
                backTitle: "Zurück zum Import",
                onContinue: { project.stage = .export },
                continueTitle: "Weiter zum Export",
                canContinue: project.hasVideo,
                disabledHint: "Zuerst ein Video laden",
                stage: .editor
            )
        }
        .inspector(isPresented: $showsInspector) {
            OverlayInspector(
                isEditingLayout: $isEditingLayout,
                selectedModule: $selectedModule,
                isPortrait: isPortrait
            )
            .inspectorColumnWidth(min: 240, ideal: 300, max: 380)
        }
        .onChange(of: isEditingLayout) { _, editing in
            if editing {
                // Erst beim Betreten des Editiermodus die Modul-Liste aus der
                // Vorlage materialisieren (vorher leer → Preset-Fallback).
                project.seedModulesIfNeeded(isPortrait: isPortrait)
                showsInspector = true
            } else {
                selectedModule = nil
            }
        }
        .onChange(of: project.selectedPreset) { _, _ in
            // Der Preset-Wechsel leert `modules` (didSet → .default). Im
            // Editiermodus sofort neu seeden, damit die Handles nicht verschwinden.
            selectedModule = nil
            if isEditingLayout { project.seedModulesIfNeeded(isPortrait: isPortrait) }
        }
        .onChange(of: project.videoURL) { _, _ in
            // Bei Dateiwechsel eine laufende Bewegungsanalyse abbrechen, damit ihr
            // Ergebnis nicht über den frisch geladenen Stand schreibt.
            autoSyncTask?.cancel()
        }
        .onDisappear { autoSyncTask?.cancel() }
        .task(id: project.videoURL) { setUpPlayer() }
    }

    // MARK: - Vorschau

    /// **Layout-Konzept (macOS-Best-Practice, statt Einzel-Workarounds):** Vorschau +
    /// Bedienelemente leben in einem **vertikalen `ScrollView`**, dessen Inhalt per
    /// `minHeight: proxy.size.height` mindestens das sichtbare Fenster füllt. Dadurch
    /// *dehnt* sich das Video bei großem Fenster wie bisher, aber bei zu kleinem
    /// Fenster **scrollt** der Inhalt, statt unten abgeschnitten zu werden (vorher
    /// griff das `maxHeight:.infinity`-Video die ganze Höhe und drängte die Sync-
    /// Steuerung aus dem Bild).
    ///
    /// Zwei strukturelle Punkte (recherchiert via api-research-specialist,
    /// `NSHostingView`-Sizing + ScrollView-Mechanik):
    /// - **`.frame(maxWidth: .infinity)` am Inhalt** ist der eigentliche Fix gegen den
    ///   Breiten-Leak (kollabiert die Ideal-Breite auf die angebotene Breite unter den
    ///   min/intrinsic-Proben des Detail-Hosts). **Nicht** der ScrollView — ein
    ///   vertikaler ScrollView wird so breit wie sein Inhalt und würde den Leak
    ///   durchreichen. Mehrzeilige Texte behalten zusätzlich `.fixedSize(.vertical)`.
    /// - **`.padding` liegt *innerhalb* des `minHeight`-Frames**, sonst ist der Inhalt
    ///   stets um den Padding-Betrag zu hoch und scrollt immer.
    private var previewStack: some View {
        @Bindable var project = project

        return GeometryReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 16) {
                    ZStack {
                        Color.black
                        VideoPlayerLayerView(player: controller.player)
                        if let sample = project.currentSample {
                            HUDOverlay(
                                track: project.trackSamples,
                                sample: sample,
                                progress: project.trackProgress,
                                preset: project.selectedPreset,
                                customization: project.customization
                            )
                            if isEditingLayout {
                                LayoutEditLayer(
                                    modules: $project.customization.modules,
                                    track: project.trackSamples,
                                    selectedModule: $selectedModule
                                )
                            }
                        }
                    }
                    .aspectRatio(videoAspect, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    // Begrenzter Flex: Boden (240) gegen Kollaps, natürliches Ziel
                    // (480) und Deckel (760), damit ein Hochkant-Clip in einem hohen
                    // Fenster nicht absurd groß wird (.fit + unbegrenzte Höhe).
                    .frame(minHeight: 240, idealHeight: 480, maxHeight: 760)

                    controlsColumn
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// Alle Bedienelemente unter dem Video (Hinweise, Sync-Zeitachse, Sync-Panel,
    /// Preset-Picker). Jeder enthaltene View meldet eine **endliche** Höhe (der
    /// frühere Layout-Bruch kam vom einzeiligen Caption-Text in `SyncTimelineView`,
    /// nicht von dieser Spalte) → das `maxHeight:.infinity`-Video nimmt nur den Rest.
    @ViewBuilder
    private var controlsColumn: some View {
        VStack(spacing: 16) {
            if isEditingLayout && !hasSeenLayoutEditHint {
                LayoutEditHint { hasSeenLayoutEditHint = true }
            }

            if project.hasTelemetry && hasSpeedTrack && !hasSeenSyncHint {
                SyncCoachCard { hasSeenSyncHint = true }
            }

            // Phase 9.8: vereinheitlichte Zeitachse — Scrubber + GPS-Kurve teilen
            // sich eine Geometrie und einen Abspielkopf (Transport inklusive).
            SyncTimelineView(controller: controller)

            if project.hasTelemetry {
                syncControls
            } else {
                Label(
                    "Kein Telemetrie-Track geladen — Overlay zeigt Platzhalterwerte.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Führt der geladene Track ein Tempo-Signal? (steuert Kurve & Onboarding).
    private var hasSpeedTrack: Bool {
        project.trackSamples.contains { $0.speed != nil }
    }

    /// Sync-Steuerung direkt am Preview. Aufbau folgt dem Arbeitsablauf und hält
    /// jede Aktion bei ihrem Status **und** ihrem Ergebnis zusammen (Phase 9.9):
    /// 1. **Automatischer Abgleich** — Grundlage (Zeitstempel/GPS-Zeit) + Konfidenz,
    ///    direkt darunter die Bewegungs-Verfeinerung *mitsamt* ihrem Ergebnis.
    /// 2. **Feinabgleich von Hand** — Klartext-Offset + Nudge-Buttons.
    /// Der Offset wirkt sofort aufs Overlay.
    @ViewBuilder
    private var syncControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Kurze, mehrzeilige Überschrift (lange einzeilige Texte brechen das
            // Höhen-Layout über den NavigationSplitView-Detail-Host — vgl. SyncTimelineView).
            VStack(alignment: .leading, spacing: 2) {
                Text("Sync")
                    .font(.callout.weight(.semibold))
                Text("Telemetrie zeitlich aufs Video legen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            automaticSyncSection

            Divider()

            manualSyncSection

            if project.hasCoverageWarning {
                Label(
                    "Telemetrie deckt nur \(Int((project.syncCoverage * 100).rounded())) % des Videos ab — Offset prüfen oder passende Datei wählen.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// **Automatischer Abgleich.** Statuszeile (Grundlage + Konfidenz-Badge der
    /// letzten Bewegungsanalyse) und direkt darunter die Verfeinerung selbst —
    /// Button, Erklärung und Ergebnis bilden eine zusammenhängende Einheit, statt
    /// das Ergebnis weit unten unter den Feinabgleich zu verbannen.
    @ViewBuilder
    private var automaticSyncSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if project.canAutoSync {
                HStack(spacing: 8) {
                    Image(systemName: project.syncBaseIsEmbeddedUTC ? "location.fill" : "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Grundlage: \(project.syncBaseIsEmbeddedUTC ? "GPS-Zeit der Kamera" : "Aufnahme-Zeitstempel")")
                        .font(.callout)
                }
            }

            motionRefinement
        }
    }

    /// Datenbasierte Verfeinerung (Tier 2): sucht per Bewegungs-Kreuzkorrelation
    /// **rund um den Zeitstempel-Versatz** (Suchmitte = Prior, gefenstert) die beste
    /// Video↔Telemetrie-Übereinstimmung — also eine Optimierung des bestehenden
    /// Syncs, keine uhren-unabhängige Neubestimmung. Button, Erklärung und Ergebnis
    /// sitzen als Block zusammen; bei ausreichender Konfidenz snappt der Offset
    /// automatisch, bei niedriger warnt `autoSyncResultDetail` ehrlich (kein blinder Lock).
    @ViewBuilder
    private var motionRefinement: some View {
        if project.canRunAutoSync {
            VStack(alignment: .leading, spacing: 8) {
                switch project.autoSyncPhase {
                case .analyzing(let fraction):
                    motionProgressRow(value: fraction,
                                      text: "\(Int((fraction * 100).rounded())) %",
                                      a11yLabel: "Auto-Sync – Frame-Analyse",
                                      a11yValue: "\(Int((fraction * 100).rounded())) Prozent",
                                      numeric: true)
                case .computing:
                    // **Gleiche** Balkenform wie die Analyse-Phase, nur ohne `value`
                    // = indeterminiert (HIG: keinen Wechsel auf einen Kreis-Spinner).
                    motionProgressRow(value: nil,
                                      text: "Versatz wird berechnet …",
                                      a11yLabel: "Auto-Sync – Versatz berechnen",
                                      a11yValue: "läuft",
                                      numeric: false)
                case .idle:
                    motionIdle
                }
            }
            // Sanfter, unaufdringlicher Übergang (Balken füllt → läuft → Ergebnis).
            .animation(.easeInOut(duration: 0.22), value: project.autoSyncPhase)
            .onChange(of: project.autoSyncPhase) { old, new in
                announceAutoSyncPhase(from: old, to: new)
            }
        }
    }

    /// Ruhezustand der Bewegungs-Verfeinerung: Aktions-Button (Verb, das das
    /// Ergebnis benennt) + kurze Erklärung; nach einem Lauf das Ergebnis direkt
    /// darunter (`autoSyncResultDetail`) statt weit entfernt.
    @ViewBuilder
    private var motionIdle: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    autoSyncTask = Task { await project.autoDetectSync() }
                } label: {
                    Label("Per Bewegung verfeinern", systemImage: "wand.and.stars")
                }
                .controlSize(.small)
                .help("Sucht rund um den Zeitstempel-Versatz nach der besten "
                      + "Übereinstimmung zwischen der Bewegung im Video (bzw. der "
                      + "Kamera-IMU) und der Telemetrie (Kreuzkorrelation) und "
                      + "korrigiert ihn entsprechend.")
                // Konfidenz-Badge **direkt am Button**, nicht weit rechts am Rand.
                if let level = project.detectedConfidenceLevel {
                    autoSyncResultLabel(level: level)
                }
                Spacer(minLength: 0)
            }

            // Erklärung nur, solange noch kein Ergebnis vorliegt — danach trägt die
            // Ergebniszeile die Aussage. Mehrzeilig (Layout-Constraint, s. o.).
            if project.detectedConfidenceLevel == nil {
                Text("Verfeinert den Zeitstempel-Sync: gleicht die Bewegung im Video "
                     + "per Kreuzkorrelation mit der Telemetrie ab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            autoSyncResultDetail
        }
    }

    /// Gemeinsame Balken-Zeile für Analyse- und Rechenphase (gleiche Form, nur der
    /// Determiniertheits-/Text-Unterschied) — vermeidet duplizierte HStacks.
    private func motionProgressRow(value: Double?, text: String,
                                   a11yLabel: String, a11yValue: String,
                                   numeric: Bool) -> some View {
        HStack(spacing: 10) {
            Group {
                if let value { ProgressView(value: value) } else { ProgressView() }
            }
            .progressViewStyle(.linear)
            .frame(width: 90)

            Text(text)
                .font(.caption)
                .monospacedDigit()
                .contentTransition(numeric ? .numericText() : .identity)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button("Abbrechen") { autoSyncTask?.cancel() }
                .buttonStyle(.link)
        }
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(a11yLabel)
        .accessibilityValue(a11yValue)
    }

    /// Genau **eine** VoiceOver-Ansage je Phasenwechsel (nicht pro Tick) — sonst bliebe
    /// der Übergang von 100 % Analyse zur Versatz-Rechnung für VoiceOver still, und
    /// Tick-Ansagen würden den Nutzer überfluten.
    private func announceAutoSyncPhase(from old: ProjectViewModel.AutoSyncPhase,
                                       to new: ProjectViewModel.AutoSyncPhase) {
        switch (old, new) {
        case (.analyzing, .computing):
            AccessibilityNotification.Announcement(
                "Frame-Analyse abgeschlossen, Versatz wird berechnet").post()
        case (.computing, .idle):
            AccessibilityNotification.Announcement("Auto-Sync abgeschlossen").post()
        default:
            break
        }
    }

    /// **Feinabgleich von Hand.** Klartext-Offset (nennt bewegtes Objekt + Richtung +
    /// Frames statt eines nackten Vorzeichens — vermeidet die klassische Sync-
    /// Vorzeichen-Verwirrung) + Nudge-Buttons, deren Richtung die Ziehrichtung der
    /// Kurve spiegelt: links = Telemetrie früher.
    @ViewBuilder
    private var manualSyncSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Feinabgleich von Hand")
                Spacer()
                Text(offsetReadout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Zurücksetzen", action: project.resetManualOffset)
                    .buttonStyle(.link)
                    .disabled(project.manualOffset == 0)
            }
            .font(.callout)

            nudgeButtons
        }
    }

    /// Menschlich lesbarer Offset: „Telemetrie 3,2 s früher (96 F)" statt „+3,2 s".
    /// Positiver `manualOffset` ⇒ Telemetrie erscheint früher (Kurve nach links).
    private var offsetReadout: String {
        let m = project.manualOffset
        if abs(m) < 0.05 { return "auf Auto-Sync" }
        let frames = Int((abs(m) * project.videoFrameRate).rounded())
        let secs = String(format: "%.1f", abs(m))
        let dir = m > 0 ? "früher" : "später"
        return "Telemetrie \(secs) s \(dir) (\(frames) F)"
    }

    /// Frame-/Sekunden-genaue Nudge-Buttons. Richtung = Ziehrichtung der Kurve:
    /// linke Buttons schieben die Telemetrie **früher** (Kurve nach links).
    private var nudgeButtons: some View {
        let fps = project.videoFrameRate
        return HStack(spacing: 6) {
            Text("früher").font(.system(size: 9)).foregroundStyle(.secondary)
            nudgeButton("backward.frame", "1 Frame früher (Kurve nach links)") {
                project.nudgeTelemetry(earlierBy: 1 / fps)
            }
            nudgeButton("arrowtriangle.left.fill", "0,1 s früher") {
                project.nudgeTelemetry(earlierBy: 0.1)
            }
            Divider().frame(height: 14)
            nudgeButton("arrowtriangle.right.fill", "0,1 s später") {
                project.nudgeTelemetry(earlierBy: -0.1)
            }
            nudgeButton("forward.frame", "1 Frame später (Kurve nach rechts)") {
                project.nudgeTelemetry(earlierBy: -1 / fps)
            }
            Text("später").font(.system(size: 9)).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func nudgeButton(_ system: String, _ help: String,
                             _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 18)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(help)
    }

    /// Kompaktes Konfidenz-Badge neben dem Button nach einer Erkennung.
    private func autoSyncResultLabel(level: VideoSync.ConfidenceLevel) -> some View {
        Label(confidenceTitle(level), systemImage: confidenceIcon(level))
            .font(.caption.weight(.medium))
            .foregroundStyle(confidenceColor(level))
            .help("Wie sicher der Bewegungs-Abgleich ist: Video- und Telemetrie-"
                  + "Bewegung wurden verglichen — je deutlicher und markanter sie "
                  + "übereinstimmen (Bremsen, Kurven, Antritte), desto höher.")
    }

    /// Klartext, was die Konfidenz-Stufe für das Ergebnis bedeutet (führt die
    /// Ergebniszeile an, damit das Badge nicht unkommentiert dasteht).
    private func confidenceExplanation(_ level: VideoSync.ConfidenceLevel) -> String {
        switch level {
        case .high:   return "Bewegung passt klar zur Telemetrie."
        case .medium: return "Bewegung passt plausibel, aber nicht eindeutig."
        case .low:    return "Bewegung war zu uneindeutig für einen sicheren Abgleich."
        }
    }

    /// Ergebnis-Detailzeile unter dem Button. Drei Fälle, keiner mehr eine
    /// Sackgasse (Phase 9.7b-Lücke geschlossen):
    /// - **Mehrstimmen-Lock & übernommen** → knappe grüne Bestätigung.
    /// - **Vorschlag liegt vor, ist aber nicht angewandt** (jede Konfidenz unter
    ///   „hoch") → ehrliche Begründung *warum* + Vorschlagswert + „Übernehmen".
    ///   Übernehmen wirkt sofort aufs Overlay und ist über „Zurücksetzen" reversibel,
    ///   also zugleich die Vorschau.
    /// - **Vorschlag = aktueller Versatz** (z. B. Bewegung konnte den Zeitstempel
    ///   nicht verfeinern) → nur die Begründung, kein Button (nichts zu übernehmen).
    @ViewBuilder
    private var autoSyncResultDetail: some View {
        if let level = project.detectedConfidenceLevel,
           let detected = project.detectedOffset,
           !project.isAutoSyncing {
            VStack(alignment: .leading, spacing: 4) {
                // Was die Konfidenz konkret bedeutet — direkt unter dem Badge, damit
                // „mittlere/niedrige Konfidenz" nicht unerklärt bleibt.
                Label(confidenceExplanation(level), systemImage: level == .low
                      ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(level == .low ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if project.detectedDecision == .locked, project.isDetectedApplied {
                    Label(
                        "Übernommen — Versatz \(TelemetryFormat.signedSeconds(detected)).",
                        systemImage: "checkmark.circle.fill"
                    )
                    .foregroundStyle(.secondary)
                } else {
                    // Spezifischer Grund (Divergenz / zu wenig Tempo-Varianz) ergänzt
                    // die allgemeine Konfidenz-Erklärung um das *Warum* + Abhilfe.
                    if let reason = project.autoSyncLimitationReason {
                        Text(reason)
                            .foregroundStyle(level == .low ? .orange : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !project.isDetectedApplied {
                        HStack(spacing: 8) {
                            Text("Vorschlag: Versatz \(TelemetryFormat.signedSeconds(detected))")
                                .foregroundStyle(.secondary)
                            Button("Übernehmen", action: project.applyDetectedSync)
                                .buttonStyle(.link)
                        }
                    }
                }
            }
            .font(.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func confidenceTitle(_ level: VideoSync.ConfidenceLevel) -> String {
        switch level {
        case .high:   return "hohe Konfidenz"
        case .medium: return "mittlere Konfidenz"
        case .low:    return "niedrige Konfidenz"
        }
    }

    private func confidenceIcon(_ level: VideoSync.ConfidenceLevel) -> String {
        switch level {
        case .high:   return "checkmark.seal.fill"
        case .medium: return "checkmark.seal"
        case .low:    return "exclamationmark.triangle.fill"
        }
    }

    private func confidenceColor(_ level: VideoSync.ConfidenceLevel) -> Color {
        switch level {
        case .high:   return .green
        case .medium: return .yellow
        case .low:    return .orange
        }
    }

    // MARK: - Verdrahtung

    private func setUpPlayer() {
        controller.onTimeChange = { [project] time in project.previewTime = time }
        guard let video = project.video else { return }
        controller.load(url: video.url, duration: video.duration)
    }

    private var videoAspect: CGFloat {
        // Angezeigte (orientierte) Größe — sonst landet das HUD bei Hochformat-
        // Videos in den seitlichen Letterbox-Balken statt über dem Bild.
        if let size = project.video?.displaySize, size.width > 0, size.height > 0 {
            return size.width / size.height
        }
        return 16.0 / 9.0
    }

    /// Hochformat-Video? Bestimmt die orientierungsabhängige Preset-Vorlage
    /// beim Seeden der Modul-Positionen.
    private var isPortrait: Bool { videoAspect < 1 }
}

// MARK: - Layout-Editier-Ebene (Phase 8.2b)

/// Liegt im selben `ZStack` wie das `HUDOverlay` (identische Geometrie) und
/// zeigt pro sichtbarem/verfügbarem Modul ein verschiebbares Handle. Das HUD
/// selbst bleibt `allowsHitTesting(false)`; nur diese Ebene nimmt Drags an —
/// und nur, solange der Layout-Modus aktiv ist. Positionen werden normiert
/// (`location / size`, geklemmt 0…1) im selben Koordinatensystem geschrieben,
/// das auch das HUD zum Platzieren nutzt → WYSIWYG.
private struct LayoutEditLayer: View {
    @Binding var modules: [ModuleConfig]
    let track: [TelemetrySample]
    @Binding var selectedModule: OverlayModule?

    private let space = "hudLayoutEdit"

    var body: some View {
        GeometryReader { geo in
            let availability = MetricAvailability(track: track)
            ZStack(alignment: .topLeading) {
                ForEach(modules.indices, id: \.self) { i in
                    let config = modules[i]
                    if config.isVisible && availability.has(config.module) {
                        handle(for: config.module, selected: selectedModule == config.module)
                            .position(x: config.position.x * geo.size.width,
                                      y: config.position.y * geo.size.height)
                            .gesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                                    .onChanged { value in
                                        selectedModule = config.module
                                        let nx = min(max(value.location.x / geo.size.width, 0), 1)
                                        let ny = min(max(value.location.y / geo.size.height, 0), 1)
                                        modules[i].position = NormalizedPoint(x: nx, y: ny)
                                    }
                            )
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .coordinateSpace(name: space)
    }

    private func handle(for module: OverlayModule, selected: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: 10, weight: .bold))
            Image(systemName: module.icon)
                .font(.system(size: 11))
            Text(module.title)
                .font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .foregroundStyle(selected ? Color.accentColor : .primary)
        .background(.thinMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                selected ? Color.accentColor : Color.white.opacity(0.45),
                lineWidth: selected ? 2 : 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        .contentShape(Capsule())
    }
}

// MARK: - Layout-Modus-Hinweis (Phase 8.4)

/// Einmaliger Onboarding-Hinweis, der beim Betreten des Layout-Modus erscheint
/// (analog `OnboardingHints`). Per „Verstanden" dauerhaft ausgeblendet.
private struct LayoutEditHint: View {
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "hand.draw")
                .font(.title3)
                .foregroundStyle(.tint)
            // Bewusst **mehrere kurze** Zeilen statt eines langen Absatzes: ein langer
            // einzeiliger Text erzwingt sonst über den NavigationSplitView-Detail-Host
            // eine riesige Mindest-Breite und zerstört das Layout (Seitenleiste klappt
            // weg, Video greift die ganze Höhe). Vgl. `SyncCoachCard`.
            VStack(alignment: .leading, spacing: 2) {
                Text("Layout-Modus")
                    .font(.headline)
                Text("Ziehe die Felder direkt im Video an die Position.")
                    .foregroundStyle(.secondary)
                Text("Sichtbarkeit und Größe je Feld: im Inspektor rechts.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            Spacer(minLength: 12)
            Button("Verstanden", action: onDismiss)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Sync-Onboarding-Coach (Phase 9.8)

/// Einmaliger Coach über der Sync-Zeitachse — erklärt die Direkt-Manipulation in
/// einem Satz, statt den Nutzer mit Marker-Legenden und Absolutzahlen zu erschlagen.
/// Per „Verstanden" dauerhaft ausgeblendet (`hasSeenSyncHint`).
private struct SyncCoachCard: View {
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "wand.and.stars")
                .font(.title3)
                .foregroundStyle(.tint)
            // Bewusst **mehrere kurze** Zeilen statt eines langen Absatzes: ein langer
            // einzeiliger Text erzwingt sonst über den NavigationSplitView-Detail-Host
            // eine riesige Mindest-Breite und zerstört das Höhen-Layout (Video greift
            // die ganze Höhe). Kurze Zeilen haben eine kleine Ideal-Breite → unkritisch.
            VStack(alignment: .leading, spacing: 2) {
                Text("Telemetrie zum Video ausrichten")
                    .font(.headline)
                Text("Die Kurve zeigt das GPS-Tempo der Datei.")
                    .foregroundStyle(.secondary)
                Text("Zieh sie an einem Stopp unter die weiße Linie.")
                    .foregroundStyle(.secondary)
                Text("Unsicher? „Per Bewegung verfeinern“.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            Spacer(minLength: 12)
            Button("Verstanden", action: onDismiss)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Overlay-Inspector (Phase 8.1 / 8.2b)

/// Anpassungen des Overlays: Stil (Akzentfarbe, globale Größe, Panel-Deckkraft)
/// sowie — ab Phase 8.2b — Layout (Editiermodus, Sichtbarkeit und Größe je
/// Modul). Wirkt live auf die Vorschau **und** den Export (geteiltes `HUDOverlay`).
private struct OverlayInspector: View {
    @Environment(ProjectViewModel.self) private var project
    @Binding var isEditingLayout: Bool
    @Binding var selectedModule: OverlayModule?
    let isPortrait: Bool
    /// Preset, dessen Anwendung noch bestätigt werden muss (verwirft Anpassungen).
    @State private var pendingPreset: HUDPreset?
    /// Steuert den DSGVO-Einwilligungsdialog vor dem ersten Wetter-Abruf.
    @State private var showsWeatherConsent = false

    var body: some View {
        Form {
            // Phase 9.8-Folgefix: Die Preset-Vorlage ist der erste Schritt der
            // Overlay-Anpassung und gehört daher an den Kopf des Stil-Inspectors —
            // statt unter das Video, wo der lange Segmented-Picker die Bedienspalte
            // füllte. Als Form-Dropdown (kein `.segmented`) passt er in die schmale
            // Inspector-Breite.
            Section("Vorlage") {
                Picker("Overlay-Design", selection: presetSelection) {
                    ForEach(HUDPreset.allCases) { Text($0.title).tag($0) }
                }
                .confirmationDialog(
                    "Vorlage „\(pendingPreset?.title ?? "")“ anwenden?",
                    isPresented: confirmPresetBinding,
                    titleVisibility: .visible
                ) {
                    Button("Anwenden & zurücksetzen", role: .destructive) {
                        if let preset = pendingPreset { project.applyPreset(preset) }
                        pendingPreset = nil
                    }
                    Button("Abbrechen", role: .cancel) { pendingPreset = nil }
                } message: {
                    Text("Deine Anpassungen (Farbe, Größe, Positionen, Sichtbarkeit) "
                         + "werden auf die Vorlage zurückgesetzt.")
                }
            }

            Section("Stil") {
                ColorPicker("Akzentfarbe", selection: accentBinding, supportsOpacity: false)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Größe")
                        Spacer()
                        Text("\(Int((project.customization.globalScale * 100).rounded())) %")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: globalScaleBinding, in: 0.6...1.6)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Panel-Deckkraft")
                        Spacer()
                        Text("\(Int((panelOpacityBinding.wrappedValue * 100).rounded())) %")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: panelOpacityBinding, in: 0...0.9)
                }
            }

            Section("Werte") {
                Picker("Einheiten", selection: unitSystemBinding) {
                    Text("Metrisch (km/h, km, m)").tag(UnitSystem.metric)
                    Text("Imperial (mph, mi, ft)").tag(UnitSystem.imperial)
                }

                Stepper(value: speedMaxBinding, in: 20...300, step: 10) {
                    HStack {
                        Text("Tacho-Maximum")
                        Spacer()
                        Text("\(Int(project.customization.speedMaxKMH.rounded())) km/h")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                if let maxKMH = project.trackMaxSpeedKMH {
                    Button("Auf Ride-Maximum (\(Int(maxKMH.rounded())) km/h)") {
                        project.setSpeedMaxToTrackMax()
                    }
                }
            }

            Section {
                Toggle("Felder im Video positionieren", isOn: $isEditingLayout)
            } header: {
                Text("Layout")
            } footer: {
                Text("Im Layout-Modus die Felder direkt auf dem Video ziehen. "
                     + "Sichtbarkeit und Größe je Modul unten.")
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            weatherSection

            moduleSection

            if let module = selectedModule {
                Section("Größe: \(module.title)") {
                    moduleScaleControl(module)
                }
            }

            Section {
                Menu("Auf Preset zurücksetzen …") {
                    if let module = selectedModule {
                        Button("Nur „\(module.title)“") { project.resetModule(module, isPortrait: isPortrait) }
                    }
                    Button("Nur Stil (Farbe, Größe, Einheiten)") { project.resetStyle() }
                    Button("Nur Layout (Positionen, Sichtbarkeit)", action: resetLayout)
                    Divider()
                    Button("Alles", role: .destructive, action: resetAll)
                }
                .disabled(!project.isCustomized)
            } footer: {
                Text("Setzt einzelne Teile oder alles auf die Vorgaben des aktuellen Presets zurück.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Overlay")
    }

    // MARK: - Wetter-Opt-in (Phase: Wetter-Overlay)

    @ViewBuilder
    private var weatherSection: some View {
        let hasTrackWithCoords = MetricAvailability(track: project.trackSamples).coordinate
        Section {
            Toggle(isOn: weatherEnabledBinding) {
                Label("Wetterdaten abrufen", systemImage: "wind")
            }
            .disabled(!hasTrackWithCoords)
            .help(hasTrackWithCoords
                  ? "GPS-Koordinaten werden direkt an die Wetter-API gesendet."
                  : "Zum Abrufen muss der Track GPS-Koordinaten enthalten.")
            .confirmationDialog(
                "Wetterdaten abrufen?",
                isPresented: $showsWeatherConsent,
                titleVisibility: .visible
            ) {
                Button("Einverstanden – abrufen") {
                    project.isWeatherEnabled = true
                    project.updateWeatherIfNeeded()
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text(weatherConsentMessage)
            }

            // 15-Min-Option läuft über Open-Meteo → nur sinnvoll/erlaubt, wenn der
            // Build lizenz-beschränkte Provider nutzen darf (Debug). Im Release
            // ausgeblendet (dort nur Bright Sky/DWD = stündlich).
            if project.isWeatherEnabled, WeatherBuildPolicy.allowsLicenseRestrictedProviders {
                Toggle(isOn: weatherHighResBinding) {
                    Text("Feinere Auflösung (15 min)")
                }
                .toggleStyle(.checkbox)
                .padding(.leading, 20)
                .help("Wind viertelstündlich statt stündlich — nur außerhalb "
                      + "Deutschlands (Open-Meteo) und für jüngere Fahrten; sonst "
                      + "automatisch stündlich.")
            }

            if project.isFetchingWeather {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Wetterdaten werden geladen …")
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
            }

            if let error = project.weatherError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let attribution = project.weatherAttribution {
                Text("Quelle: \(attribution)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Wetter")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Opt-in pro Projekt. Bei Aktivierung werden Standort (GPS) und "
                     + "Zeit der Aktivität direkt an den Wetterdienst gesendet — ohne "
                     + "Zwischenserver. Siehe Datenschutzerklärung.")
                Text("Datenquellen: \(weatherSourcesDescription)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Beschreibt die in **diesem Build** genutzten Quellen (Attribution/Impressum).
    private var weatherSourcesDescription: String {
        WeatherBuildPolicy.allowsLicenseRestrictedProviders
            ? "Deutscher Wetterdienst (DWD, via Bright Sky) für Deutschland; "
                + "Open-Meteo / ERA5 (CC BY 4.0) global."
            : "Deutscher Wetterdienst (DWD, via Bright Sky). Winddaten nur "
                + "innerhalb Deutschlands."
    }

    /// DSGVO-Einwilligungstext — nennt die Empfänger je nach Build.
    private var weatherConsentMessage: String {
        "Zur Anzeige von Temperatur und Wind werden Standort (GPS-Koordinaten) und "
            + "Zeit dieser Aktivität direkt an folgende Dienste gesendet: "
            + "\(weatherSourcesDescription) "
            + "Es werden keine Daten über einen eigenen Server geleitet. "
            + "Du kannst dies jederzeit wieder ausschalten."
    }

    private var weatherEnabledBinding: Binding<Bool> {
        Binding(
            get: { project.isWeatherEnabled },
            set: { newValue in
                if newValue {
                    // Einschalten erst nach ausdrücklicher Einwilligung (DSGVO).
                    showsWeatherConsent = true
                } else {
                    project.isWeatherEnabled = false
                    project.updateWeatherIfNeeded()
                }
            }
        )
    }

    private var weatherHighResBinding: Binding<Bool> {
        Binding(
            get: { project.isWeatherHighResolution },
            // Der Setter im ViewModel löst selbst den Neu-Abruf aus.
            set: { project.isWeatherHighResolution = $0 }
        )
    }

    // MARK: - Modul-Liste (Sichtbarkeit, Auswahl)

    @ViewBuilder
    private var moduleSection: some View {
        let availability = MetricAvailability(track: project.trackSamples)
        Section("Module") {
            ForEach(OverlayModule.allCases, id: \.self) { module in
                let available = availability.has(module)
                HStack {
                    Toggle(isOn: visibilityBinding(module)) {
                        Label(module.title, systemImage: module.icon)
                    }
                    .toggleStyle(.checkbox)

                    Spacer()

                    if available {
                        Button {
                            selectedModule = module
                            isEditingLayout = true
                        } label: {
                            Image(systemName: "scope")
                                .foregroundStyle(selectedModule == module ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Auswählen und im Video positionieren")
                    }
                }
                .disabled(!available)
                .help(available ? "" : "Dieses Feld führt der geladene Track nicht.")

                // „Leistung" bündelt drei Einzelwerte in einer Ansicht — sie
                // lassen sich einzeln ein-/ausblenden (die Ansicht schrumpft mit).
                if module == .performance,
                   project.isModuleVisible(module, isPortrait: isPortrait),
                   availability.hasAnyPerformance {
                    ForEach(PerformanceMetric.allCases, id: \.self) { metric in
                        let metricAvailable = availability.has(metric)
                        Toggle(isOn: performanceMetricBinding(metric)) {
                            Label(metric.title, systemImage: metric.icon)
                        }
                        .toggleStyle(.checkbox)
                        .padding(.leading, 22)
                        .disabled(!metricAvailable)
                        .help(metricAvailable ? "" : "Dieser Wert liegt im geladenen Track nicht vor.")
                    }
                }
            }
        }
    }

    private func moduleScaleControl(_ module: OverlayModule) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Modul-Größe")
                Spacer()
                Text("\(Int((project.moduleScale(module, isPortrait: isPortrait) * 100).rounded())) %")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: moduleScaleBinding(module), in: 0.5...2.0)
        }
    }

    // MARK: - Zurücksetzen (Phase 8.4)

    /// Layout zurück auf die Preset-Vorlage; im Editiermodus sofort re-seeden,
    /// sonst verschwinden die Drag-Handles (leere `modules`).
    private func resetLayout() {
        project.resetLayout()
        if isEditingLayout { project.seedModulesIfNeeded(isPortrait: isPortrait) }
    }

    /// Stil **und** Layout verwerfen.
    private func resetAll() {
        project.resetAll()
        selectedModule = nil
        if isEditingLayout { project.seedModulesIfNeeded(isPortrait: isPortrait) }
    }

    // MARK: - Bindings auf die Core-Customization

    private func visibilityBinding(_ module: OverlayModule) -> Binding<Bool> {
        Binding(
            get: { project.isModuleVisible(module, isPortrait: isPortrait) },
            set: { project.setModuleVisible(module, $0, isPortrait: isPortrait) }
        )
    }

    private func performanceMetricBinding(_ metric: PerformanceMetric) -> Binding<Bool> {
        Binding(
            get: { project.isPerformanceMetricVisible(metric) },
            set: { project.setPerformanceMetricVisible(metric, $0) }
        )
    }

    private func moduleScaleBinding(_ module: OverlayModule) -> Binding<Double> {
        Binding(
            get: { project.moduleScale(module, isPortrait: isPortrait) },
            set: { project.setModuleScale(module, $0, isPortrait: isPortrait) }
        )
    }

    /// Preset-Binding mit Bestätigungs-Abzweig: bei vorhandenen Anpassungen wird
    /// der Wechsel als `pendingPreset` zwischengeparkt (Dialog), sonst direkt
    /// angewandt. Der `applyPreset`/`onChange`-Pfad re-seedet im Editiermodus.
    private var presetSelection: Binding<HUDPreset> {
        Binding(
            get: { project.selectedPreset },
            set: { newValue in
                guard newValue != project.selectedPreset else { return }
                if project.isCustomized {
                    pendingPreset = newValue
                } else {
                    project.applyPreset(newValue)
                }
            }
        )
    }

    private var confirmPresetBinding: Binding<Bool> {
        Binding(
            get: { pendingPreset != nil },
            set: { if !$0 { pendingPreset = nil } }
        )
    }

    /// Akzentfarbe; ohne Override zeigt der Picker die Preset-Farbe an.
    private var accentBinding: Binding<Color> {
        Binding(
            get: {
                if let accent = project.customization.accent { return Color(accent) }
                return project.selectedPreset.theme.accent
            },
            set: { project.customization.accent = RGBAColor($0) }
        )
    }

    private var globalScaleBinding: Binding<Double> {
        Binding(
            get: { project.customization.globalScale },
            set: { project.customization.globalScale = $0 }
        )
    }

    private var unitSystemBinding: Binding<UnitSystem> {
        Binding(
            get: { project.customization.unitSystem },
            set: { project.customization.unitSystem = $0 }
        )
    }

    private var speedMaxBinding: Binding<Double> {
        Binding(
            get: { project.customization.speedMaxKMH },
            set: { project.customization.speedMaxKMH = $0 }
        )
    }

    /// Panel-Deckkraft; ohne Override zeigt der Slider den Preset-Wert an.
    private var panelOpacityBinding: Binding<Double> {
        Binding(
            get: { project.customization.panelOpacity ?? project.selectedPreset.defaultPanelOpacity },
            set: { project.customization.panelOpacity = $0 }
        )
    }
}
