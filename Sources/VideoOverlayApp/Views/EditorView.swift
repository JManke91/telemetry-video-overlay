import SwiftUI

/// Phase 0: Platzhalter. Live-Preview + Overlay-Editor folgen in Phase 3–4.
struct EditorView: View {
    var body: some View {
        StagePlaceholder(
            title: "Editor",
            systemImage: "slider.horizontal.3",
            message: "Live-Vorschau mit synchronisiertem Overlay. — Folgt in Phase 3–4."
        )
        .navigationTitle("Editor")
    }
}
