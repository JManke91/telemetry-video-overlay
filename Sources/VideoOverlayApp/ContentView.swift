import SwiftUI

/// Wurzel-View: Seitenleiste mit den drei Workflow-Schritten + Detailbereich.
/// Die Schritt-Zeilen zeigen den Projektstatus (was geladen ist / noch fehlt),
/// damit die Seitenleiste den Workflow **erzählt** statt nur zu navigieren.
struct ContentView: View {
    @Environment(ProjectViewModel.self) private var project

    var body: some View {
        @Bindable var project = project
        NavigationSplitView {
            List(WorkflowStage.allCases, selection: $project.stage) { stage in
                WorkflowStageRow(stage: stage)
                    .tag(stage)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
            .navigationTitle("VideoOverlay")
        } detail: {
            switch project.stage {
            case .importStage: ImportView()
            case .editor: EditorView()
            case .export: ExportView()
            }
        }
    }
}

/// Seitenleisten-Zeile eines Workflow-Schritts: Icon, Titel, dynamische
/// Status-Unterzeile und ein grünes Häkchen, sobald der Schritt „erfüllt" ist.
private struct WorkflowStageRow: View {
    @Environment(ProjectViewModel.self) private var project
    let stage: WorkflowStage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: stage.systemImage)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(stage.title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isComplete {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .accessibilityLabel("abgeschlossen")
            }
        }
        .padding(.vertical, 3)
    }

    /// „Erfüllt"-Häkchen nur, wo es eine klare Wahrheit gibt: der Import ist
    /// abgeschlossen, sobald Video **und** Telemetrie geladen sind. Editor/Export
    /// haben keinen binären Fertig-Zustand (Anpassen ist offen, Export lebt im
    /// Schritt selbst) — dort bleibt die Unterzeile die Statusanzeige.
    private var isComplete: Bool {
        stage == .importStage && project.isReadyForEditor
    }

    private var subtitle: String {
        switch stage {
        case .importStage:
            switch (project.hasVideo, project.hasTelemetry) {
            case (true, true): return "Video & Telemetrie geladen"
            case (true, false): return "Telemetrie fehlt noch"
            case (false, true): return "Video fehlt noch"
            case (false, false): return "Video & Telemetrie laden"
            }
        case .editor:
            return project.hasVideo ? "Sync & Overlay anpassen" : "Braucht ein Video"
        case .export:
            return project.hasVideo ? "Video mit Overlay sichern" : "Braucht ein Video"
        }
    }
}

/// Wiederverwendbarer Platzhalter für Schritte, deren Voraussetzung fehlt.
/// Optional mit Aktions-Button (z. B. „Zum Import"), damit der leere Zustand
/// keine Sackgasse ist, sondern direkt zum nächsten sinnvollen Schritt führt.
struct StagePlaceholder: View {
    let title: String
    let systemImage: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
