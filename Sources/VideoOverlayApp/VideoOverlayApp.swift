import SwiftUI

@main
struct VideoOverlayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("VideoOverlay") {
            ContentView()
                .environment(appDelegate.project)
                .frame(minWidth: 960, minHeight: 600)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            ProjectCommands(project: appDelegate.project)
        }
    }
}

/// Phase 7: hält das gemeinsame `ProjectViewModel` und öffnet per Doppelklick
/// (Finder) übergebene `.voproj`-Dateien. Apple liefert solche Öffnen-Events
/// über den App-Delegate, nicht über die SwiftUI-Scene.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let project = ProjectViewModel()

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.pathExtension.lowercased() == "voproj" })
        else { return }
        Task { await project.openProject(from: url) }
    }
}
