import SwiftUI

/// Persistente Schritt-Navigationsleiste am unteren Rand jedes Workflow-Schritts
/// (Import → Editor → Export). Macht den Vorwärts-/Rückwärts-Weg sichtbar, statt
/// ihn allein der Seitenleiste zu überlassen.
///
/// **Layout-Mechanik (recherchiert via api-research-specialist):** macOS kennt
/// **kein** `.bottomBar`-`ToolbarItemPlacement` (das ist iOS/watchOS) und `.toolbar`
/// rendert nur im Titelbalken oben. Der idiomatische macOS-Weg für eine fixierte
/// Fußleiste ist `.safeAreaInset(edge: .bottom)` — die Leiste **reserviert Layout-
/// Platz**, d. h. scrollbarer Inhalt (`ScrollView`/`Form`) endet sauber über ihr,
/// nichts verschwindet dahinter.
///
/// - Primäraktion „Weiter" = `.borderedProminent` + `.keyboardShortcut(.defaultAction)`
///   (Return; bekommt automatisch die Default-Button-Hervorhebung).
/// - Sekundäraktion „Zurück" = `.bordered` + `.keyboardShortcut(.cancelAction)` (Esc).
/// - Beide auf `.controlSize(.large)`, damit die Höhen fluchten.
struct WizardFooterBar: View {
    /// Zurück-Aktion. `nil` ⇒ kein Zurück-Button (erster Schritt).
    var onBack: (() -> Void)?
    var backTitle: String = "Zurück"
    var backDisabled: Bool = false

    /// Weiter-Aktion. `nil` ⇒ kein Weiter-Button (letzter Schritt — finale Aktion
    /// lebt im Inhalt, hier nur Zurück).
    var onContinue: (() -> Void)?
    var continueTitle: String = "Weiter"
    /// Sind die Voraussetzungen für „Weiter" erfüllt? Sonst deaktiviert + Hinweis.
    var canContinue: Bool = true
    /// Erklärt neben dem deaktivierten Weiter-Button, was noch fehlt (+ `.help()`).
    var disabledHint: String?

    /// Aktueller Workflow-Schritt für die mittige Fortschrittsanzeige
    /// (Punkt-Indikator). `nil` ⇒ keine Anzeige.
    var stage: WorkflowStage?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if let onBack {
                    Button(backTitle, action: onBack)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)
                        .disabled(backDisabled)
                }

                Spacer(minLength: 12)

                if let onContinue {
                    if !canContinue, let disabledHint {
                        Label(disabledHint, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Button(action: onContinue) {
                        Label(continueTitle, systemImage: "chevron.right")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinue)
                    .help(canContinue ? "" : (disabledHint ?? ""))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            // Mittig **überlagert** statt eingereiht — so bleibt der Indikator
            // exakt zentriert, unabhängig von Button-/Hinweis-Breiten links/rechts.
            .overlay {
                if let stage {
                    StageProgressDots(current: stage)
                        .allowsHitTesting(false)
                }
            }
        }
        .background(.bar)
    }
}

/// Kompakter Schritt-Indikator (Punktreihe, aktueller Schritt als breite Kapsel
/// in Akzentfarbe) — verortet den Nutzer im Import → Editor → Export-Fluss,
/// ohne Platz für eine textuelle Breadcrumb zu verlangen.
private struct StageProgressDots: View {
    let current: WorkflowStage

    var body: some View {
        HStack(spacing: 7) {
            ForEach(WorkflowStage.allCases) { stage in
                Capsule()
                    .fill(stage == current ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                    .frame(width: stage == current ? 22 : 7, height: 7)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: current)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let all = WorkflowStage.allCases
        let index = all.firstIndex(of: current).map { $0 + 1 } ?? 1
        return "Schritt \(index) von \(all.count): \(current.title)"
    }
}
