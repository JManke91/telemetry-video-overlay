import SwiftUI

/// Einstieg: schaltet vor dem GUI in den **temporären** Auto-Sync-Sondenmodus,
/// wenn `--autosync-probe <video> <telemetrie>` übergeben wird (Entwickler-Messung,
/// siehe `AutoSyncProbe`). Sonst startet die normale SwiftUI-App.
@main
enum AppEntry {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--autosync-probe"), args.count >= i + 3 {
            let video = URL(fileURLWithPath: args[i + 1])
            let telemetry = URL(fileURLWithPath: args[i + 2])
            // Main-RunLoop laufen lassen (nicht blockieren) — manche AVFoundation-
            // Callbacks brauchen den Main-Thread; die Task ruft am Ende exit(0).
            Task {
                await AutoSyncProbe.run(video: video, telemetry: telemetry)
                exit(0)
            }
            RunLoop.main.run()
        }
        VideoOverlayApp.main()
    }
}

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
