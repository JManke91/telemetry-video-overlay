import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Phase 6: Datei-Menü-Befehle für Projekt-Persistenz (Neu/Öffnen/Speichern).
struct ProjectCommands: Commands {
    let project: ProjectViewModel

    /// In der Info.plist deklarierter exportierter UTType für `.voproj`
    /// (Phase 7). Fallback auf einen dynamisch aus der Endung abgeleiteten Typ,
    /// falls der Katalog (noch) nicht registriert ist (z. B. SwiftPM-Run ohne
    /// App-Bundle).
    static let projectTypeIdentifier = "de.julianmanke.videooverlay.project"
    private static let projectType: UTType =
        UTType(projectTypeIdentifier)
        ?? UTType(filenameExtension: "voproj", conformingTo: .data)
        ?? .data

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("Über \(AppChrome.appName)") { AppChrome.showAboutPanel() }
        }

        CommandGroup(replacing: .newItem) {
            Button("Neues Projekt") { project.newProject() }
                .keyboardShortcut("n", modifiers: .command)

            Button("Projekt öffnen …") { open() }
                .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Projekt speichern") { save() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!project.canSaveProject)

            Button("Projekt speichern unter …") { saveAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!project.canSaveProject)
        }

        // Schnelle Schritt-Navigation (⌘1–⌘3) im Darstellung-Menü — ergänzt
        // Seitenleiste und Fußleisten-Buttons um den Tastatur-Weg.
        CommandGroup(after: .sidebar) {
            Divider()
            Button("Import") { project.stage = .importStage }
                .keyboardShortcut("1", modifiers: .command)
            Button("Editor") { project.stage = .editor }
                .keyboardShortcut("2", modifiers: .command)
            Button("Export") { project.stage = .export }
                .keyboardShortcut("3", modifiers: .command)
        }
    }

    // MARK: - Aktionen

    @MainActor
    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.projectType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await project.openProject(from: url) }
    }

    @MainActor
    private func save() {
        if let url = project.documentURL {
            write(to: url)
        } else {
            saveAs()
        }
    }

    @MainActor
    private func saveAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.projectType]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = project.suggestedProjectName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(to: url)
    }

    @MainActor
    private func write(to url: URL) {
        do {
            try project.saveProject(to: url)
        } catch {
            project.importError = "Speichern fehlgeschlagen: \(error.localizedDescription)"
        }
    }
}
