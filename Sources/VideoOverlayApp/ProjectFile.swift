import Foundation
import VideoOverlayCore

/// Phase 6: Brücke zwischen App-URLs und dem reinen `ProjectDocument`.
///
/// Erzeugt/auflöst Datei-Bookmarks, damit ein Projekt seine Quellen auch nach
/// Verschieben/Umbenennen wiederfindet, mit Pfad-Fallback. Die App ist (noch)
/// nicht sandboxed; daher reichen normale Bookmarks ohne Security-Scope.
enum ProjectFile {
    /// Baut eine Datei-Referenz (Bookmark + Pfad) für eine importierte Quelle.
    static func reference(for url: URL) -> ProjectDocument.FileReference {
        let bookmark = try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        return .init(bookmark: bookmark, path: url.path)
    }

    /// Löst eine Referenz wieder zu einer existierenden Datei auf — erst über das
    /// Bookmark, dann über den gespeicherten Pfad. `nil`, wenn nichts existiert.
    static func resolve(_ reference: ProjectDocument.FileReference) -> URL? {
        if let bookmark = reference.bookmark {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        let fallback = URL(fileURLWithPath: reference.path)
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }
}
