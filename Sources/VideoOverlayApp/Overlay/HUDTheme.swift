import AppKit
import SwiftUI
import VideoOverlayCore

// Phase 4 — übernommen aus Claude Design ("SwiftUI-Hiking-App-Design",
// Datei `swiftui/HUDTheme.swift`). Unverändert: keine Abhängigkeit auf das
// (verworfene) Design-Datenmodell, daher 1:1 nutzbar.

// MARK: - Color hex helper

extension Color {
    /// `Color(hex: 0xFF4D2E)` — convenience for the theme constants.
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red:   Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8)  & 0xFF) / 255,
            blue:  Double(hex & 0xFF) / 255,
            opacity: alpha)
    }
}

// MARK: - Color ↔ RGBAColor (Core-Brücke, Phase 8)

extension Color {
    /// SwiftUI-`Color` aus dem Foundation-only `RGBAColor` (Core).
    init(_ rgba: RGBAColor) {
        self.init(.sRGB, red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
    }
}

extension RGBAColor {
    /// `RGBAColor` aus einer SwiftUI-`Color` (über `NSColor`, sRGB-normiert).
    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        self.init(
            r: Double(ns.redComponent),
            g: Double(ns.greenComponent),
            b: Double(ns.blueComponent),
            a: Double(ns.alphaComponent))
    }
}

// MARK: - Theme

/// Reusable visual constants for one HUD preset — colors, spacing, typography.
/// Swap a theme to restyle every component at once.
struct HUDTheme {
    var accent: Color            // primary accent (gauges, markers, traveled track)
    var panelFill: Color         // tint laid over the frosted material
    var panelStroke: Color       // hairline panel outline
    var textPrimary: Color
    var textSecondary: Color
    var valueDesign: Font.Design // numeric typeface (default / rounded / monospaced)
    var labelWeight: Font.Weight
    var cornerRadius: CGFloat
    var material: Material        // blur behind panels

    /// Airy, neutral, thin — lots of negative space.
    static let cleanMinimal = HUDTheme(
        accent:        Color(hex: 0xFF4D2E),
        panelFill:     Color.black.opacity(0.22),
        panelStroke:   Color.white.opacity(0.10),
        textPrimary:   .white,
        textSecondary: Color.white.opacity(0.62),
        valueDesign:   .default,
        labelWeight:   .semibold,
        cornerRadius:  18,
        material:      .ultraThinMaterial)

    /// Energetic — strong accent, big rounded numerals, tacho gauge.
    static let sportDynamic = HUDTheme(
        accent:        Color(hex: 0xFF4D2E),
        panelFill:     Color.black.opacity(0.42),
        panelStroke:   Color.white.opacity(0.14),
        textPrimary:   .white,
        textSecondary: Color.white.opacity(0.72),
        valueDesign:   .rounded,
        labelWeight:   .bold,
        cornerRadius:  24,
        material:      .ultraThinMaterial)

    /// Compact, technical — monospaced, many fields, tight radii.
    static let dataDense = HUDTheme(
        accent:        Color(hex: 0xFF4D2E),
        panelFill:     Color.black.opacity(0.55),
        panelStroke:   Color.white.opacity(0.12),
        textPrimary:   .white,
        textSecondary: Color.white.opacity(0.58),
        valueDesign:   .monospaced,
        labelWeight:   .semibold,
        cornerRadius:  10,
        material:      .ultraThinMaterial)

    /// Classic action-cam telemetry look — bold italic white glow text, no
    /// panels (tuned for bright daylight footage). Most of the chrome is
    /// bespoke per component; the theme mainly carries the shared accent.
    static let actionCamClassic = HUDTheme(
        accent:        Color(hex: 0xFF4D2E),
        panelFill:     Color.clear,
        panelStroke:   Color.clear,
        textPrimary:   .white,
        textSecondary: Color.white.opacity(0.92),
        valueDesign:   .default,
        labelWeight:   .bold,
        cornerRadius:  16,
        material:      .ultraThinMaterial)
}

// MARK: - Preset switch

/// The switchable presets. `allCases` powers a Picker; `theme` maps to constants.
enum HUDPreset: String, CaseIterable, Identifiable {
    case cleanMinimal     = "Clean Minimal"
    case sportDynamic     = "Sport Dynamic"
    case dataDense        = "Data Dense"
    case actionCamClassic = "Action Cam Classic"

    var id: String { rawValue }
    var title: String { rawValue }

    var theme: HUDTheme {
        switch self {
        case .cleanMinimal:     return .cleanMinimal
        case .sportDynamic:     return .sportDynamic
        case .dataDense:        return .dataDense
        case .actionCamClassic: return .actionCamClassic
        }
    }

    /// Panel-Deckkraft des Presets (Tint über dem Blur) — Anker für den
    /// Inspector-Slider, solange der Nutzer keinen Override gesetzt hat.
    var defaultPanelOpacity: Double {
        switch self {
        case .cleanMinimal:     return 0.22
        case .sportDynamic:     return 0.42
        case .dataDense:        return 0.55
        case .actionCamClassic: return 0.0   // naked glow text, no panels
        }
    }
}

// MARK: - Customization-Override (Phase 8)

extension HUDTheme {
    /// Preset-Theme mit den vom Nutzer gesetzten Stil-Overrides (Akzentfarbe,
    /// Panel-Deckkraft). `nil`-Felder der `customization` bleiben beim
    /// Preset-Default. Größe (`globalScale`) reicht `HUDOverlay` separat durch.
    static func resolved(preset: HUDPreset, customization: OverlayCustomization) -> HUDTheme {
        var theme = preset.theme
        if let accent = customization.accent {
            theme.accent = Color(accent)
        }
        if let opacity = customization.panelOpacity {
            // Panel-Deckkraft = Deckkraft des dunklen Tints über dem Blur.
            theme.panelFill = Color.black.opacity(min(max(opacity, 0), 1))
        }
        return theme
    }
}

// MARK: - Shared view sugar

extension View {
    /// Frosted, semi-transparent rounded panel that keeps the HUD legible
    /// over arbitrary video (blur + dark tint + hairline + soft shadow).
    func glassPanel(_ theme: HUDTheme, scale: CGFloat,
                    padH: CGFloat = 16, padV: CGFloat = 13) -> some View {
        let r = theme.cornerRadius * scale
        return self
            .padding(.horizontal, padH * scale)
            .padding(.vertical, padV * scale)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: r, style: .continuous).fill(theme.material)
                    RoundedRectangle(cornerRadius: r, style: .continuous).fill(theme.panelFill)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .strokeBorder(theme.panelStroke, lineWidth: 1 * scale)
            }
            .shadow(color: .black.opacity(0.32), radius: 14 * scale, x: 0, y: 6 * scale)
    }

    /// Soft outline/glow so naked text stays readable without a panel.
    func hudTextShadow(_ scale: CGFloat) -> some View {
        self
            .shadow(color: .black.opacity(0.55), radius: 2 * scale, x: 0, y: 1 * scale)
            .shadow(color: .black.opacity(0.35), radius: 8 * scale)
    }
}
