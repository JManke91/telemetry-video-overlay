import SwiftUI

/// Wurzel-View: Seitenleiste mit den drei Workflow-Schritten + Detailbereich.
struct ContentView: View {
    @Environment(ProjectViewModel.self) private var project

    var body: some View {
        @Bindable var project = project
        NavigationSplitView {
            List(WorkflowStage.allCases, selection: $project.stage) { stage in
                Label(stage.title, systemImage: stage.systemImage)
                    .tag(stage)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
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

/// Wiederverwendbarer Platzhalter für noch nicht implementierte Schritte (Phase 0).
struct StagePlaceholder: View {
    let title: String
    let systemImage: String
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
