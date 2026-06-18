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
        .task(id: project.videoURL) { setUpPlayer() }
    }

    // MARK: - Vorschau

    private var previewStack: some View {
        VStack(spacing: 16) {
            ZStack {
                Color.black
                VideoPlayerLayerView(player: controller.player)
                if let sample = project.currentSample {
                    HUDOverlay(
                        track: project.trackSamples,
                        sample: sample,
                        progress: project.trackProgress,
                        preset: project.selectedPreset
                    )
                }
            }
            .aspectRatio(videoAspect, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: .infinity, maxHeight: .infinity)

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

    /// Overlay-Stil-Umschalter (Claude-Design-Presets). Wirkt sofort live.
    @ViewBuilder
    private var presetPicker: some View {
        @Bindable var project = project

        Picker("Overlay-Stil", selection: $project.selectedPreset) {
            ForEach(HUDPreset.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    /// Sync-Feinabgleich direkt am Preview: Der Offset wirkt sofort aufs Overlay,
    /// kein Hin- und Herwechseln zwischen Import und Editor mehr.
    @ViewBuilder
    private var syncControls: some View {
        @Bindable var project = project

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
}
