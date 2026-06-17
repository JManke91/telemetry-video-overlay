import SwiftUI

/// Phase 0: Platzhalter. Export-Pipeline (AVAssetWriter) folgt in Phase 5.
struct ExportView: View {
    var body: some View {
        StagePlaceholder(
            title: "Export",
            systemImage: "square.and.arrow.up",
            message: "Video mit eingebranntem Overlay exportieren. — Folgt in Phase 5."
        )
        .navigationTitle("Export")
    }
}
