import AppKit
import SwiftUI
import VideoOverlayCore

/// Phase 5: Export-Schritt. Wählt Auflösung/Codec/Bitrate/Ziel und brennt das
/// Overlay frame-für-frame ins Video (`VideoExporter`).
struct ExportView: View {
    @Environment(ProjectViewModel.self) private var project
    @State private var controller = ExportController()

    var body: some View {
        Group {
            if project.hasVideo {
                form
            } else {
                StagePlaceholder(
                    title: "Export",
                    systemImage: "square.and.arrow.up",
                    message: "Zuerst ein Video im Import-Schritt laden.",
                    actionTitle: "Zum Import",
                    action: { project.stage = .importStage }
                )
            }
        }
        .navigationTitle("Export")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WizardFooterBar(
                onBack: { project.stage = .editor },
                backTitle: "Zurück zum Editor",
                backDisabled: controller.isExporting,
                stage: .export
            )
        }
        .onAppear {
            if let video = project.video { controller.configureDefaults(from: video) }
        }
        .onChange(of: project.video?.url) {
            if let video = project.video { controller.configureDefaults(from: video) }
        }
    }

    private var form: some View {
        @Bindable var controller = controller

        return Form {
            // Kurze Rückversicherung, **was** exportiert wird — Quelle und Overlay
            // auf einen Blick, bevor Auflösung/Codec gewählt werden.
            Section("Quelle") {
                if let video = project.video {
                    LabeledContent("Video") {
                        Text(video.fileName)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    LabeledContent("Details") {
                        Text(Self.sourceDetails(video))
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Overlay") {
                    if project.hasTelemetry {
                        Text("Vorlage „\(project.selectedPreset.title)“")
                    } else {
                        Text("Ohne Overlay — kein Telemetrie-Track geladen")
                            .foregroundStyle(.orange)
                    }
                }
            }

            Section("Ausgabe") {
                Picker("Auflösung", selection: $controller.settings.resolution) {
                    ForEach(ExportSettings.Resolution.allCases) { Text($0.title).tag($0) }
                }
                Picker("Codec", selection: $controller.settings.codec) {
                    ForEach(ExportSettings.Codec.allCases) { Text($0.title).tag($0) }
                }
                if controller.settings.codec.usesBitrate {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Bitrate")
                            Spacer()
                            Text("\(Int(controller.settings.bitrateMbps)) Mbit/s")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: $controller.settings.bitrateMbps,
                            in: controller.settings.minBitrateMbps...controller.settings.maxBitrateMbps,
                            step: 1
                        )
                        if controller.settings.sourceBitrateMbps > 0 {
                            Text("Max. \(Int(controller.settings.maxBitrateMbps)) Mbit/s — Originalrate (\(Int(controller.settings.sourceBitrateMbps.rounded())) Mbit/s) +15 % Reserve gegen den Re-Encode-Verlust. Mehr bringt keine zusätzliche Qualität.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("ProRes ist qualitätsbasiert (keine Bitrate) — Schnitt-/Grading-Intermediate, große Dateien.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Ziel") {
                HStack {
                    Text(controller.settings.outputURL?.lastPathComponent ?? "Kein Speicherort gewählt")
                        .foregroundStyle(controller.settings.outputURL == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Speicherort wählen …", action: chooseOutput)
                        .disabled(controller.isExporting)
                }
            }

            Section {
                statusRow
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 560)
    }

    @ViewBuilder
    private var statusRow: some View {
        switch controller.status {
        case .idle:
            exportButton
        case .exporting:
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: controller.progress) {
                    Text("Exportiere … \(Int(controller.progress * 100)) %")
                }
                Button("Abbrechen", role: .cancel, action: controller.cancel)
            }
        case .finished(let url):
            VStack(alignment: .leading, spacing: 8) {
                Label("Export abgeschlossen.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                HStack {
                    Button("Im Finder zeigen") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    Button("Erneut exportieren", action: controller.reset)
                }
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Button("Erneut versuchen", action: controller.reset)
            }
        case .cancelled:
            VStack(alignment: .leading, spacing: 8) {
                Label("Export abgebrochen.", systemImage: "xmark.circle")
                    .foregroundStyle(.secondary)
                Button("Zurück", action: controller.reset)
            }
        }
    }

    private var exportButton: some View {
        Button(action: startExport) {
            Label("Exportieren", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(controller.settings.outputURL == nil)
    }

    /// Kompakte Quell-Zeile: Dauer · Maße · fps (nur lesbare Werte).
    private static func sourceDetails(_ video: LoadedVideo) -> String {
        var parts = [TelemetryFormat.duration(video.duration)]
        if let size = video.displaySize, size != .zero {
            parts.append("\(Int(size.width))×\(Int(size.height))")
        }
        if video.nominalFrameRate > 0 {
            parts.append("\(Int(video.nominalFrameRate.rounded())) fps")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Aktionen

    private func startExport() {
        guard let source = project.videoURL else { return }
        controller.start(
            sourceURL: source,
            track: project.track,
            offset: project.sync.totalOffset,
            preset: project.selectedPreset,
            customization: project.customization
        )
    }

    private func chooseOutput() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.canCreateDirectories = true
        if let source = project.videoURL {
            panel.nameFieldStringValue = controller.suggestedFileName(for: source)
        }
        if panel.runModal() == .OK, let url = panel.url {
            controller.settings.outputURL = url
        }
    }
}
