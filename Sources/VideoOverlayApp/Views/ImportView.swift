import SwiftUI

/// Phase 0: Platzhalter. Video-Auswahl & Telemetrie-Import folgen in Phase 1–2.
struct ImportView: View {
    var body: some View {
        StagePlaceholder(
            title: "Import",
            systemImage: "square.and.arrow.down",
            message: "Video und Telemetrie (GPX/FIT) importieren. — Folgt in Phase 1–2."
        )
        .navigationTitle("Import")
    }
}
