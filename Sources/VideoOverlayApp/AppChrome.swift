import AppKit

/// App-Chrome: liefert die Über-Fenster-Infos.
///
/// Phase 7: Das Dock-Icon kommt jetzt aus dem Asset-Katalog (`AppIcon`,
/// generiert via `scripts/make-appicon.sh`) — das frühere programmatische
/// Laufzeit-Icon entfällt mit dem echten `.app`-Bundle.
enum AppChrome {
    static let appName = "VideoOverlay"
    static let version = "1.0 (MVP)"
    static let tagline = "Action-Cam-Videos mit synchronisierten Telemetrie-Overlays."

    /// Öffnet das native Über-Fenster mit unseren Infos.
    static func showAboutPanel() {
        let credits = NSAttributedString(
            string: tagline,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: appName,
            .applicationVersion: version,
            .credits: credits
        ])
    }
}
