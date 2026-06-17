import Foundation
import Observation
import VideoOverlayCore

/// Die drei Hauptschritte des Workflows. Steuert die Seitenleisten-Navigation.
enum WorkflowStage: String, CaseIterable, Identifiable {
    case importStage
    case editor
    case export

    var id: String { rawValue }

    var title: String {
        switch self {
        case .importStage: return "Import"
        case .editor: return "Editor"
        case .export: return "Export"
        }
    }

    var systemImage: String {
        switch self {
        case .importStage: return "square.and.arrow.down"
        case .editor: return "slider.horizontal.3"
        case .export: return "square.and.arrow.up"
        }
    }
}

/// Zentrales App-Modell (MVVM). Hält den Projektzustand über die Workflow-Schritte.
/// In Phase 0 nur das Gerüst; Video-/Telemetrie-State folgt in Phase 1–2.
@Observable
@MainActor
final class ProjectViewModel {
    var stage: WorkflowStage = .importStage

    /// Geladener Telemetrie-Track (Phase 1).
    var track: TelemetryTrack?
    /// URL des gewählten Videos (Phase 2).
    var videoURL: URL?

    var hasVideo: Bool { videoURL != nil }
    var hasTelemetry: Bool { track != nil }
    var isReadyForEditor: Bool { hasVideo && hasTelemetry }
}
