import SwiftUI
import VideoOverlayCore

/// Phase 3: Live-Vorschau. `AVPlayer` zeigt das Video, darüber liegt das
/// (Platzhalter-)Overlay. Ein Periodic Time Observer treibt `previewTime`,
/// woraus der interpolierte `TelemetrySample` für das Overlay entsteht.
struct EditorView: View {
    @Environment(ProjectViewModel.self) private var project

    @State private var controller = PreviewController()
    /// Lief die Wiedergabe vor dem Scrubben? (zum Fortsetzen nach dem Loslassen)
    @State private var wasPlayingBeforeScrub = false
    /// Overlay-Anpassungs-Inspector eingeblendet? (Phase 8.1)
    @State private var showsInspector = false
    /// Layout-Bearbeitungsmodus aktiv? Blendet die Drag-Handles ein (Phase 8.2b).
    @State private var isEditingLayout = false
    /// Im Inspector/Editor ausgewähltes Modul (für Pro-Modul-Größe).
    @State private var selectedModule: OverlayModule?
    /// Preset, dessen Anwendung noch bestätigt werden muss (verwirft Anpassungen).
    @State private var pendingPreset: HUDPreset?
    /// Laufende Auto-Sync-Bewegungsanalyse (Phase 9.3) — abbrechbar.
    @State private var autoSyncTask: Task<Void, Never>?
    /// Einmaliger Hinweis beim ersten Betreten des Layout-Modus (persistiert).
    @AppStorage("hasSeenLayoutEditHint") private var hasSeenLayoutEditHint = false

    var body: some View {
        Group {
            if project.hasVideo {
                previewStack
            } else {
                StagePlaceholder(
                    title: "Editor",
                    systemImage: "slider.horizontal.3",
                    message: "Zuerst ein Video im Import-Schritt laden."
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

    private var previewStack: some View {
        @Bindable var project = project

        return VStack(spacing: 16) {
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isEditingLayout && !hasSeenLayoutEditHint {
                LayoutEditHint { hasSeenLayoutEditHint = true }
            }

            transportControls

            if project.hasTelemetry {
                presetPicker
                syncControls
            } else {
                Label(
                    "Kein Telemetrie-Track geladen — Overlay zeigt Platzhalterwerte.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }

    private var transportControls: some View {
        HStack(spacing: 16) {
            Button(action: controller.togglePlayPause) {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 28)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.space, modifiers: [])

            Text(TelemetryFormat.duration(controller.currentTime))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Slider(value: scrubBinding, in: 0...max(controller.duration, 0.1)) { editing in
                if editing {
                    wasPlayingBeforeScrub = controller.isPlaying
                    controller.pause()
                } else if wasPlayingBeforeScrub {
                    controller.play()
                }
            }

            Text(TelemetryFormat.duration(controller.duration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    /// Overlay-Stil-Umschalter (Claude-Design-Presets). Ein Preset ist eine
    /// **Vorlage**: hat der Nutzer schon angepasst, fragt der Wechsel nach, bevor
    /// er Stil + Layout verwirft (Phase 8.4). Ohne Anpassungen wirkt er sofort.
    @ViewBuilder
    private var presetPicker: some View {
        Picker("Overlay-Stil", selection: presetSelection) {
            ForEach(HUDPreset.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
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

    /// Picker-Binding mit Bestätigungs-Abzweig: bei vorhandenen Anpassungen wird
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

    /// Sync-Feinabgleich direkt am Preview: Der Offset wirkt sofort aufs Overlay,
    /// kein Hin- und Herwechseln zwischen Import und Editor mehr.
    @ViewBuilder
    private var syncControls: some View {
        @Bindable var project = project

        VStack(alignment: .leading, spacing: 8) {
            autoSyncControls

            VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Sync-Feinabgleich")
                if project.canAutoSync {
                    Text("· Auto \(TelemetryFormat.signedSeconds(project.autoOffset))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Offset \(TelemetryFormat.signedSeconds(project.sync.totalOffset))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Zurücksetzen", action: project.resetManualOffset)
                    .buttonStyle(.link)
                    .disabled(project.manualOffset == 0)
            }
            .font(.callout)

            // Der Slider regelt nur den manuellen Anteil; `manualOffset = 0`
            // entspricht exakt dem Auto-Sync (= Slidermitte, da Bereich symmetrisch).
            VStack(spacing: 2) {
                Slider(value: $project.manualOffset, in: -120...120, step: 0.1)
                    .overlay(alignment: .center) {
                        if project.canAutoSync {
                            Rectangle()
                                .fill(.primary.opacity(0.45))
                                .frame(width: 1.5, height: 16)
                                .allowsHitTesting(false)
                        }
                    }
                if project.canAutoSync {
                    Text("↑ Auto-Sync")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }

            if project.hasCoverageWarning {
                Label(
                    "Telemetrie deckt nur \(Int((project.syncCoverage * 100).rounded())) % des Videos ab — Offset prüfen oder passende Datei wählen.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
            }
        }
    }

    /// Datenbasierter Auto-Sync (Phase 9.3, Tier 2: Kreuzkorrelation der
    /// Bewegungssignale). Ein Klick analysiert die Videobewegung uhren-unabhängig
    /// gegen die Telemetrie. Bei ausreichender Konfidenz wird der Slider
    /// automatisch gesnappt; bei niedriger Konfidenz wird **ehrlich gewarnt** und
    /// das Übernehmen dem Nutzer überlassen (kein blinder Lock).
    @ViewBuilder
    private var autoSyncControls: some View {
        if project.canRunAutoSync {
            VStack(alignment: .leading, spacing: 6) {
                if project.isAutoSyncing {
                    HStack(spacing: 10) {
                        ProgressView(value: project.autoSyncProgress)
                            .progressViewStyle(.linear)
                        Text("\(Int((project.autoSyncProgress * 100).rounded())) %")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Button("Abbrechen") { autoSyncTask?.cancel() }
                            .buttonStyle(.link)
                    }
                } else {
                    HStack(spacing: 12) {
                        Button {
                            autoSyncTask = Task { await project.autoDetectSync() }
                        } label: {
                            Label("Auto-Sync", systemImage: "wand.and.stars")
                        }
                        .help("Versatz automatisch aus der Bewegung von Video und Telemetrie bestimmen")

                        if let level = project.detectedConfidenceLevel {
                            autoSyncResultLabel(level: level)
                        }
                        Spacer(minLength: 0)
                    }
                }

                autoSyncResultDetail
            }
        }
    }

    /// Kompaktes Konfidenz-Badge neben dem Button nach einer Erkennung.
    private func autoSyncResultLabel(level: VideoSync.ConfidenceLevel) -> some View {
        Label(confidenceTitle(level), systemImage: confidenceIcon(level))
            .font(.caption.weight(.medium))
            .foregroundStyle(confidenceColor(level))
    }

    /// Ergebnis-Detailzeile unter dem Button: bei niedriger Konfidenz die
    /// ehrliche Warnung + „Trotzdem übernehmen", sonst eine knappe Bestätigung.
    @ViewBuilder
    private var autoSyncResultDetail: some View {
        if let level = project.detectedConfidenceLevel,
           let detected = project.detectedOffset,
           !project.isAutoSyncing {
            if level == .low {
                VStack(alignment: .leading, spacing: 4) {
                    Label(
                        "Auto-Sync unsicher (niedrige Konfidenz) — Vorschlag \(TelemetryFormat.signedSeconds(detected)) nicht übernommen. Bitte am Slider prüfen.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                    if !project.isDetectedApplied {
                        Button("Trotzdem übernehmen", action: project.applyDetectedSync)
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                }
            } else if project.isDetectedApplied {
                Label(
                    "Auto-Sync übernommen — Versatz \(TelemetryFormat.signedSeconds(detected)).",
                    systemImage: "checkmark.circle.fill"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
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

    private var scrubBinding: Binding<Double> {
        Binding(
            get: { controller.currentTime },
            set: { controller.seek(to: $0) }
        )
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
            VStack(alignment: .leading, spacing: 2) {
                Text("Layout-Modus")
                    .font(.headline)
                Text("Ziehe die Felder direkt im Video an die gewünschte Position. "
                     + "Sichtbarkeit und Größe je Feld stellst du im Inspektor rechts ein.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

    var body: some View {
        Form {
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

    private func moduleScaleBinding(_ module: OverlayModule) -> Binding<Double> {
        Binding(
            get: { project.moduleScale(module, isPortrait: isPortrait) },
            set: { project.setModuleScale(module, $0, isPortrait: isPortrait) }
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
