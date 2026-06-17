import SwiftUI

@main
struct VideoOverlayApp: App {
    @State private var project = ProjectViewModel()

    var body: some Scene {
        WindowGroup("VideoOverlay") {
            ContentView()
                .environment(project)
                .frame(minWidth: 960, minHeight: 600)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
    }
}
