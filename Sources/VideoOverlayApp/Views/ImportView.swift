import SwiftUI
import UniformTypeIdentifiers
import VideoOverlayCore

/// Phase 2: Import von Video (AVAsset) und Telemetrie (GPX/FIT) per Drag&Drop
/// oder Dateiauswahl, plus Synchronisation (Auto-Offset + manueller Feinabgleich)
/// mit Live-Vorschau des interpolierten Samples.
struct ImportView: View {
    @Environment(ProjectViewModel.self) private var project

    @State private var showVideoPicker = false
    @State private var showTelemetryPicker = false
    /// Schwebt gerade ein Drag über der jeweiligen Karte? (Live-Highlight)
    @State private var isVideoDropTargeted = false
    @State private var isTelemetryDropTargeted = false

    private static let videoTypes: [UTType] = [.movie, .quickTimeMovie, .mpeg4Movie, .video]
    private static let telemetryTypes: [UTType] =
        [UTType(filenameExtension: "gpx"), UTType(filenameExtension: "fit")].compactMap { $0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 16) {
                    videoCard
                    telemetryCard
                }

                if let error = project.importError {
                    ErrorBanner(message: error)
                }

                if project.hasVideo || project.hasTelemetry {
                    SyncSection()
                } else {
                    OnboardingHints()
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Import")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WizardFooterBar(
                onContinue: { project.stage = .editor },
                continueTitle: "Weiter zum Editor",
                canContinue: project.isReadyForEditor,
                disabledHint: missingImportHint,
                stage: .importStage
            )
        }
        .fileImporter(
            isPresented: $showVideoPicker,
            allowedContentTypes: Self.videoTypes
        ) { handlePick($0, kind: .video) }
        .fileImporter(
            isPresented: $showTelemetryPicker,
            allowedContentTypes: Self.telemetryTypes
        ) { handlePick($0, kind: .telemetry) }
    }

    /// Erklärt neben dem deaktivierten „Weiter"-Button, was noch fehlt.
    private var missingImportHint: String? {
        switch (project.hasVideo, project.hasTelemetry) {
        case (true, true): return nil
        case (false, false): return "Video und Telemetrie laden, um fortzufahren"
        case (false, true): return "Video laden, um fortzufahren"
        case (true, false): return "Telemetrie laden, um fortzufahren"
        }
    }

    // MARK: - Karten

    private var videoCard: some View {
        ImportCard(
            title: "Video",
            systemImage: "film",
            primaryText: project.video?.fileName,
            secondaryText: project.video.map(Self.videoSummary),
            placeholder: "Video hierher ziehen",
            isBusy: project.isLoading,
            isDropTargeted: isVideoDropTargeted,
            thumbnail: project.videoThumbnail,
            chooseAction: { showVideoPicker = true }
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            load(url, kind: .video)
            return true
        } isTargeted: { isVideoDropTargeted = $0 }
    }

    private var telemetryCard: some View {
        ImportCard(
            title: "Telemetrie",
            systemImage: "point.topleft.down.curvedto.point.bottomright.up",
            primaryText: project.track != nil ? "Track geladen" : nil,
            secondaryText: project.track.map(Self.trackSummary),
            placeholder: "GPX / FIT hierher ziehen",
            isBusy: project.isLoading,
            isDropTargeted: isTelemetryDropTargeted,
            chooseAction: { showTelemetryPicker = true }
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            load(url, kind: .telemetry)
            return true
        } isTargeted: { isTelemetryDropTargeted = $0 }
    }

    // MARK: - Laden

    private enum ImportKind { case video, telemetry }

    private func handlePick(_ result: Result<URL, Error>, kind: ImportKind) {
        switch result {
        case .success(let url): load(url, kind: kind)
        case .failure(let error):
            // Abbruch durch den Nutzer ist kein echter Fehler.
            project.importError = error.localizedDescription
        }
    }

    private func load(_ url: URL, kind: ImportKind) {
        Task {
            switch kind {
            case .video: await project.loadVideo(url: url)
            case .telemetry: await project.loadTelemetry(url: url)
            }
        }
    }

    // MARK: - Zusammenfassungen

    private static func videoSummary(_ video: LoadedVideo) -> String {
        var parts = [TelemetryFormat.duration(video.duration)]
        if let size = video.naturalSize, size != .zero {
            parts.append("\(Int(size.width))×\(Int(size.height))")
        }
        if let date = video.creationDate {
            parts.append("aufg. \(TelemetryFormat.dateTime(date))")
        } else {
            parts.append("kein Aufnahmedatum")
        }
        return parts.joined(separator: " · ")
    }

    private static func trackSummary(_ track: TelemetryTrack) -> String {
        "\(track.samples.count) Punkte · \(TelemetryFormat.duration(track.duration)) · Start \(TelemetryFormat.dateTime(track.startDate))"
    }
}

// MARK: - Onboarding

/// Kurze 3-Schritt-Anleitung im leeren Zustand (Phase 6).
private struct OnboardingHints: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("So funktioniert's")
                .font(.title3.weight(.semibold))

            step(1, "film", "Video & Telemetrie laden",
                 "Action-Cam-Clip plus passende GPX-/FIT-Datei derselben Fahrt hierher ziehen oder auswählen.")
            step(2, "slider.horizontal.3", "Im Editor synchronisieren",
                 "Auto-Abgleich aus den Zeitstempeln, Feinabgleich per Slider, Overlay-Stil wählen — live in der Vorschau.")
            step(3, "square.and.arrow.up", "Exportieren",
                 "Auflösung und Codec wählen — das Overlay wird Frame für Frame ins Video gebrannt.")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private func step(_ number: Int, _ systemImage: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(.tint.opacity(0.15)).frame(width: 34, height: 34)
                Image(systemName: systemImage)
                    .foregroundStyle(.tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(number). \(title)").font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Sync-Bereich

private struct SyncSection: View {
    @Environment(ProjectViewModel.self) private var project

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Synchronisation")
                .font(.title3.weight(.semibold))

            if project.canAutoSync {
                Label(
                    "Auto-Abgleich aus Zeitstempeln: \(TelemetryFormat.signedSeconds(project.autoOffset))",
                    systemImage: "clock.arrow.2.circlepath"
                )
                .foregroundStyle(.secondary)
            } else if project.hasVideo && project.hasTelemetry {
                Label(
                    "Kein Aufnahmedatum im Video — bitte im Editor manuell synchronisieren.",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.orange)
            }

            if project.isReadyForEditor {
                Label(
                    "Feinabgleich & Live-Vorschau im Editor-Schritt.",
                    systemImage: "slider.horizontal.3"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Bausteine

private struct ImportCard: View {
    let title: String
    let systemImage: String
    let primaryText: String?
    let secondaryText: String?
    let placeholder: String
    let isBusy: Bool
    /// Schwebt gerade ein Drag über der Karte? → Akzent-Highlight als klare
    /// „hier fallen lassen"-Affordance.
    var isDropTargeted: Bool = false
    /// Vorschaubild des geladenen Videos (nur Video-Karte); ersetzt das Icon.
    var thumbnail: CGImage?
    let chooseAction: () -> Void

    private var isLoaded: Bool { primaryText != nil }

    var body: some View {
        VStack(spacing: 12) {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 110)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.separator, lineWidth: 1)
                    )
                    .overlay(alignment: .bottomLeading) {
                        // Kleines Geladen-Badge auf dem Bild — ersetzt das große
                        // Häkchen-Icon, ohne die Bestätigung zu verlieren.
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.white, .green)
                            .padding(6)
                            .shadow(radius: 2)
                    }
            } else {
                Image(systemName: isLoaded ? "checkmark.circle.fill" : systemImage)
                    .font(.system(size: 34))
                    .foregroundStyle(isLoaded ? .green : .secondary)
                    .symbolRenderingMode(.hierarchical)
            }

            Text(title).font(.headline)

            if let primaryText {
                Text(primaryText)
                    .font(.subheadline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let secondaryText {
                    Text(secondaryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else {
                Text(placeholder)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Button(isLoaded ? "Ersetzen…" : "Auswählen…", action: chooseAction)
                .disabled(isBusy)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .padding(20)
        .background(
            isDropTargeted ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.4)),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(
                    lineWidth: isDropTargeted ? 2.5 : 1.5,
                    dash: isLoaded || isDropTargeted ? [] : [6]
                ))
                .foregroundStyle(isDropTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
        )
        .overlay(alignment: .center) {
            if isBusy { ProgressView() }
        }
        .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
        .animation(.easeInOut(duration: 0.2), value: thumbnail == nil)
    }
}

private struct ErrorBanner: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "xmark.octagon.fill")
            .foregroundStyle(.red)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

// `TelemetryFormat` wurde nach `Overlay/TelemetryFormat.swift` extrahiert
// (Phase 4), damit Import-Tabelle und HUD-Views sich denselben Formatter teilen.
