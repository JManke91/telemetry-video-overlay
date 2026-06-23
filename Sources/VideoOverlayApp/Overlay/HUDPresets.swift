import SwiftUI
import VideoOverlayCore

// Phase 4 — übernommen aus Claude Design ("SwiftUI-Hiking-App-Design",
// Datei `swiftui/HUDPresets.swift`). Angepasst: Der bereits interpolierte
// `sample` (Sync-Offset + Lücken-Handling aus `VideoOverlayCore`) wird von
// außen durchgereicht; `progress` (0…1, aus der Telemetrie-Zeit) steuert nur
// noch den Karten-Marker.
//
// Phase 5 — orientierungsadaptiv: Action-Cam-/iPhone-Videos kommen sowohl im
// Quer- als auch im Hochformat. `scale = min(Breite, Höhe) / 1080`.
//
// Phase 8.2a — **daten-getriebenes Layout**: Die früher hart codierten
// Eck-Layouts (drei Container-Structs mit `.anchored(...)`) sind ersetzt durch
// eine Modul-Liste (`OverlayCustomization.modules`, Z-Order = Array-Reihenfolge).
// `HUDOverlay` rendert jedes sichtbare/verfügbare Modul über einen Dispatcher
// (`moduleView(...)`) an seinem normierten Mittelpunkt (`.position`). Die Presets
// liefern über `defaultModules(frame:scale:)` nur noch eine **Vorlage** — die
// Positionen werden größen-bewusst gepackt (siehe Solver weiter unten).
// Interaktion (Drag & Drop, Pro-Modul-Sichtbarkeit/Größe) folgt in 8.2b.

/// Liegt über dem Video-Layer (siehe `EditorView`).
///
/// Auflösungs- **und** orientierungsunabhängig.
struct HUDOverlay: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let progress: Double
    let preset: HUDPreset
    /// Nutzer-Anpassungen (Phase 8). Stil (Akzent/Größe/Deckkraft) wirkt immer;
    /// ist `modules` leer, kommt das Layout aus der Preset-Vorlage (8.2a).
    var customization: OverlayCustomization = .default

    var body: some View {
        GeometryReader { geo in
            // Bezug auf die kürzere Kante: hält Panels in beiden Orientierungen
            // proportional (Querformat unverändert, Hochformat nicht überdimensioniert).
            let baseScale = max(min(geo.size.width, geo.size.height) / 1080, 0.0001)
            let globalScale = baseScale * max(customization.globalScale, 0.0001)
            let isPortrait = geo.size.height > geo.size.width
            let availability = MetricAvailability(track: track)
            let theme = HUDTheme.resolved(preset: preset, customization: customization)
            // Leere Modul-Liste ⇒ größen-bewusste Preset-Vorlage (aus Fläche +
            // Maßstab gepackt). Sobald der Nutzer (8.2b) etwas anpasst, trägt
            // `customization.modules`.
            let perfCount = PerformanceMetric.allCases.filter {
                availability.has($0) && customization.showsPerformanceMetric($0)
            }.count
            let modules = customization.modules.isEmpty
                ? preset.defaultModules(frame: geo.size, scale: globalScale,
                                        performanceGaugeCount: perfCount)
                : customization.modules
            ZStack {
                // Array-Reihenfolge = Z-Order (frühe Einträge liegen hinten).
                ForEach(modules.indices, id: \.self) { i in
                    let config = modules[i]
                    if config.isVisible && hasVisibleContent(config.module, availability) {
                        moduleView(config.module,
                                   isPortrait: isPortrait,
                                   theme: theme,
                                   scale: globalScale * max(config.scale, 0.0001))
                            .position(x: config.position.x * geo.size.width,
                                      y: config.position.y * geo.size.height)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)   // never steal clicks from the player
    }

    private var total: Double? { track.totalDistance }

    /// Hat ein Modul tatsächlich etwas anzuzeigen? Für die meisten Module = ob
    /// der Track die Daten führt. Beim „Leistung"-Modul zusätzlich: ist mindestens
    /// einer der vom Nutzer gewählten Einzelwerte vorhanden? (Alle abgewählt ⇒
    /// das ganze Panel inkl. Hintergrund entfällt — kein leerer Kasten.)
    /// Beim „Wetter"-Modul: Track muss mindestens eine Wetter-Größe führen.
    private func hasVisibleContent(_ module: OverlayModule, _ availability: MetricAvailability) -> Bool {
        if module == .performance {
            return PerformanceMetric.allCases.contains { metric in
                availability.has(metric) && customization.showsPerformanceMetric(metric)
            }
        }
        return availability.has(module)
    }

    /// Dispatcher: rendert ein einzelnes Modul im Stil des aktuellen Presets.
    /// Die preset-spezifische „Chrome" (Glas-Panel vs. nackter Text-Schatten)
    /// und die orientierungsabhängigen Größen sind hier zentralisiert — der
    /// Aufrufer kümmert sich nur um Position und Z-Order.
    @ViewBuilder
    private func moduleView(_ module: OverlayModule, isPortrait: Bool,
                            theme: HUDTheme, scale: CGFloat) -> some View {
        switch module {
        case .speed:           speedModule(isPortrait: isPortrait, theme: theme, scale: scale)
        case .distance:        distanceModule(isPortrait: isPortrait, theme: theme, scale: scale)
        case .map:             mapModule(isPortrait: isPortrait, theme: theme, scale: scale)
        case .altitudeProfile: altitudeModule(isPortrait: isPortrait, theme: theme, scale: scale)
        case .performance:     performanceModule(isPortrait: isPortrait, theme: theme, scale: scale)
        case .metricsGrid:     metricsGridModule(isPortrait: isPortrait, theme: theme, scale: scale)
        case .time:            timeModule(theme: theme, scale: scale)
        case .weather:         weatherModule(isPortrait: isPortrait, theme: theme, scale: scale)
        }
    }

    @ViewBuilder
    private func speedModule(isPortrait: Bool, theme: HUDTheme, scale: CGFloat) -> some View {
        let maxKMH = customization.speedMaxKMH
        let units = customization.unitSystem
        switch preset {
        case .cleanMinimal:
            SpeedGauge(speed: sample.speed, maxKMH: maxKMH, theme: theme, scale: scale,
                       units: units, style: .minimal)
                .hudTextShadow(scale)
        case .sportDynamic:
            SpeedGauge(speed: sample.speed, maxKMH: maxKMH, theme: theme, scale: scale,
                       units: units, style: .arc, diameter: isPortrait ? 190 : 230)
                .glassPanel(theme, scale: scale, padH: 16, padV: 16)
        case .dataDense:
            // Kein Standard-Modul im Data-Dense-Preset (steckt im Grid); für 8.2b
            // (manuell hinzugefügt) kompakt mit Panel.
            SpeedGauge(speed: sample.speed, maxKMH: maxKMH, theme: theme, scale: scale,
                       units: units, style: .compact)
                .glassPanel(theme, scale: scale)
        case .actionCamClassic:
            // Mehrfarbiger Tacho (grün→rot), nacktes Glow-Readout, kein Panel.
            ClassicSpeedGauge(speed: sample.speed, maxKMH: maxKMH, scale: scale,
                              units: units, diameter: isPortrait ? 168 : 180)
        }
    }

    @ViewBuilder
    private func distanceModule(isPortrait: Bool, theme: HUDTheme, scale: CGFloat) -> some View {
        let units = customization.unitSystem
        switch preset {
        case .cleanMinimal:
            DistancePanel(sample: sample, total: total, theme: theme, scale: scale,
                          units: units, valueSize: isPortrait ? 28 : 30, barWidth: isPortrait ? 210 : 200)
                .hudTextShadow(scale)
        case .sportDynamic:
            DistancePanel(sample: sample, total: total, theme: theme, scale: scale,
                          units: units, valueSize: isPortrait ? 30 : 28, barWidth: 220)
                .glassPanel(theme, scale: scale)
        case .dataDense:
            DistancePanel(sample: sample, total: total, theme: theme, scale: scale,
                          units: units, valueSize: 28, barWidth: 220)
                .glassPanel(theme, scale: scale)
        case .actionCamClassic:
            // Gesamtstrecke als großes Glow-Readout (km/mi), kein Panel.
            ClassicReadout(label: "Gesamtstrecke",
                           value: TelemetryFormat.distanceValue(total, units: units),
                           unit: units.distanceUnitLabel.uppercased(),
                           scale: scale, valueSize: isPortrait ? 46 : 52)
        }
    }

    /// Karten-Größe + Panel-Padding je Preset/Orientierung (kein ViewBuilder —
    /// ein zuweisendes `switch` ginge dort nicht).
    private func mapSize(isPortrait: Bool) -> (size: CGSize, pad: CGFloat) {
        switch preset {
        case .cleanMinimal: return (.init(width: 210, height: isPortrait ? 130 : 132), 10)
        case .sportDynamic: return (.init(width: 220, height: isPortrait ? 138 : 140), 12)
        case .dataDense:    return (isPortrait ? .init(width: 184, height: 118) : .init(width: 200, height: 128), 10)
        case .actionCamClassic: return (.init(width: 130, height: 130), 0)   // ungenutzt (CompassRose)
        }
    }

    @ViewBuilder
    private func mapModule(isPortrait: Bool, theme: HUDTheme, scale: CGFloat) -> some View {
        switch preset {
        case .actionCamClassic:
            // Kompass-Rose (GPS-Track-Schleife + Peilung) statt der Mini-Karte.
            CompassRose(track: track, progress: progress, scale: scale,
                        diameter: isPortrait ? 120 : 130)
        default:
            let m = mapSize(isPortrait: isPortrait)
            MiniMap(track: track, progress: progress, theme: theme, scale: scale)
                .frame(width: m.size.width * scale, height: m.size.height * scale)
                .glassPanel(theme, scale: scale, padH: m.pad, padV: m.pad)
        }
    }

    private func profileSize(isPortrait: Bool) -> CGSize {
        switch preset {
        case .cleanMinimal: return .init(width: 340, height: isPortrait ? 66 : 60)
        case .sportDynamic: return isPortrait ? .init(width: 340, height: 78) : .init(width: 320, height: 82)
        case .dataDense:    return isPortrait ? .init(width: 380, height: 80) : .init(width: 360, height: 84)
        case .actionCamClassic: return .init(width: 110, height: 110)   // ungenutzt (GradeDial)
        }
    }

    @ViewBuilder
    private func altitudeModule(isPortrait: Bool, theme: HUDTheme, scale: CGFloat) -> some View {
        let availability = MetricAvailability(track: track)
        switch preset {
        case .actionCamClassic:
            // Neigungs-Dial (Steigung % → Grad) statt des Höhenprofils.
            GradeDial(grade: sample.grade, scale: scale, diameter: isPortrait ? 100 : 110)
        case .cleanMinimal, .sportDynamic, .dataDense:
            let profile = profileSize(isPortrait: isPortrait)
            let panel = AltitudeProfilePanel(track: track, sample: sample, progress: progress,
                                             availability: availability, theme: theme, scale: scale,
                                             units: customization.unitSystem, profileSize: profile)
            switch preset {
            case .cleanMinimal: panel.hudTextShadow(scale)
            default:            panel.glassPanel(theme, scale: scale)
            }
        }
    }

    @ViewBuilder
    private func performanceModule(isPortrait: Bool, theme: HUDTheme, scale: CGFloat) -> some View {
        let availability = MetricAvailability(track: track)
        // Vom Nutzer gewählte Einzelwerte (nil ⇒ alle); die tatsächliche Anzeige
        // verlangt zusätzlich, dass der Track den Wert führt (`shows(_:)`).
        let visible = customization.visiblePerformanceMetrics
        switch preset {
        case .cleanMinimal:
            PerformancePanel(sample: sample, availability: availability, visibleMetrics: visible,
                             theme: theme, scale: scale, axis: .horizontal, valueSize: isPortrait ? 24 : 26)
                .hudTextShadow(scale)
        case .sportDynamic:
            // Design-Update: zonen-codierte Mini-Tachos statt Icon+Wert-Streifen.
            PerformanceZoneGauges(track: track, sample: sample, availability: availability,
                                  visibleMetrics: visible, scale: scale,
                                  diameter: isPortrait ? 76 : 80)
                .glassPanel(theme, scale: scale, padH: 18, padV: 12)
        case .dataDense:
            PerformancePanel(sample: sample, availability: availability, visibleMetrics: visible,
                             theme: theme, scale: scale, axis: .horizontal, valueSize: 26)
                .glassPanel(theme, scale: scale)
        case .actionCamClassic:
            // Trittfrequenz / Herzfrequenz / Power als gestapelte Glow-Readouts
            // (rechtsbündig); nur die vom Track geführten UND gewählten Felder.
            VStack(alignment: .trailing, spacing: 14 * scale) {
                if availability.has(.cadence) && visible.contains(.cadence) {
                    ClassicReadout(label: "Trittfrequenz", value: TelemetryFormat.whole(sample.cadence),
                                   unit: "RPM", scale: scale, alignment: .trailing,
                                   valueSize: isPortrait ? 46 : 52)
                }
                if availability.has(.heartRate) && visible.contains(.heartRate) {
                    ClassicReadout(label: "Herzfrequenz", value: TelemetryFormat.whole(sample.heartRate),
                                   unit: "BPM", scale: scale, alignment: .trailing,
                                   valueSize: isPortrait ? 46 : 52)
                }
                if availability.has(.power) && visible.contains(.power) {
                    ClassicReadout(label: "Leistung", value: TelemetryFormat.whole(sample.power),
                                   unit: "W", scale: scale, alignment: .trailing,
                                   valueSize: isPortrait ? 46 : 52)
                }
            }
        }
    }

    @ViewBuilder
    private func metricsGridModule(isPortrait: Bool, theme: HUDTheme, scale: CGFloat) -> some View {
        let availability = MetricAvailability(track: track)
        let pad: CGFloat = isPortrait ? 16 : 18
        MetricsGrid(track: track, sample: sample, availability: availability, theme: theme,
                    scale: scale, units: customization.unitSystem)
            .glassPanel(theme, scale: scale, padH: pad, padV: pad)
    }

    @ViewBuilder
    private func weatherModule(isPortrait: Bool, theme: HUDTheme, scale: CGFloat) -> some View {
        let availability = MetricAvailability(track: track)
        let units = customization.unitSystem
        switch preset {
        case .actionCamClassic:
            // Action-Cam-Stil: nackte Glow-Readouts ohne Panel.
            WeatherPanel(track: track, sample: sample, progress: progress,
                         availability: availability, theme: theme, scale: scale, units: units)
                .hudTextShadow(scale)
        case .cleanMinimal, .sportDynamic, .dataDense:
            WeatherPanel(track: track, sample: sample, progress: progress,
                         availability: availability, theme: theme, scale: scale, units: units)
                .glassPanel(theme, scale: scale)
        }
    }

    @ViewBuilder
    private func timeModule(theme: HUDTheme, scale: CGFloat) -> some View {
        switch preset {
        case .actionCamClassic:
            // Voller Wanduhr-Zeitstempel im fetten kursiven Glow-Stil.
            Text(TelemetryFormat.timestamp(sample.time))
                .font(.system(size: 24 * scale, weight: .heavy)).italic()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.65), radius: 5 * scale, x: 0, y: 2 * scale)
        case .cleanMinimal, .sportDynamic, .dataDense:
            let cell = MetricCell(label: "ZEIT", value: TelemetryFormat.clock(sample.time), unit: "",
                                  theme: theme, scale: scale, valueSize: 30, icon: "clock.fill")
            switch preset {
            case .cleanMinimal: cell.hudTextShadow(scale)
            default:            cell.glassPanel(theme, scale: scale)
            }
        }
    }
}

// MARK: - Verfügbarkeit pro Modul

extension MetricAvailability {
    /// Führt der Track die Daten, die dieses Modul braucht? (Effektive
    /// Sichtbarkeit = `isVisible && has(module)`.) `metricsGrid`/`time` sind
    /// immer verfügbar (ZEIT liegt immer vor; das Grid blendet leere Zellen aus).
    func has(_ module: OverlayModule) -> Bool {
        switch module {
        case .speed:           return speed
        case .distance:        return distance
        case .map:             return coordinate
        case .altitudeProfile: return altitude
        case .performance:     return hasAnyPerformance
        case .metricsGrid, .time: return true
        case .weather:         return hasAnyWeather
        }
    }

    /// Führt der Track diesen Leistungs-Einzelwert?
    func has(_ metric: PerformanceMetric) -> Bool {
        switch metric {
        case .heartRate: return heartRate
        case .power:     return power
        case .cadence:   return cadence
        }
    }
}

// MARK: - Preset-Vorlagen (größen-bewusstes Default-Layout)

// Statt hart codierter Eck-Koordinaten (die Modul-Maße ignorierten und sich
// daher überlappten) packt der Solver jedes Modul **größen-bewusst** an einen
// Bildschirm-Anker: Es kennt das gerenderte Maß jedes Moduls und setzt es bündig
// (mit Sicherheitsrand) in die Ecke/Kante, stapelt mehrere Module pro Anker und
// hält so garantiert Abstand. Die Anker-Zuordnung folgt gängigen Action-Cam-
// Konventionen (GoPro/Garmin/RaceRender): Karte oben links, Distanz/Zeit oben
// rechts, Tempo als „Held" unten links, Leistung unten rechts, Höhenprofil als
// breiter Streifen unten mittig — das Bildzentrum bleibt frei.

/// Bildschirm-Anker für das Default-Layout.
private enum LayoutAnchor: CaseIterable {
    case topLeading, topTrailing, bottomLeading, bottomCenter, bottomTrailing
}

/// Ein Modul, sein Default-Anker und ob es per Default sichtbar ist. Reihenfolge
/// innerhalb eines Ankers = Stapelreihenfolge ab der Kante; **sichtbare zuerst,
/// versteckte zuletzt**, damit ein erst später eingeblendetes (zunächst
/// verstecktes) Modul keinen Spalt zwischen den sichtbaren reißt.
private struct LayoutSlot {
    let module: OverlayModule
    let anchor: LayoutAnchor
    var visible: Bool = true
}

extension HUDPreset {
    /// Die Vorlage des Presets als `OverlayCustomization` (Stil neutral, Layout
    /// gesetzt). `HUDOverlay` nutzt nur `.modules`, solange der Nutzer kein
    /// eigenes Layout angelegt hat.
    func defaultLayout(frame: CGSize, scale: CGFloat) -> OverlayCustomization {
        OverlayCustomization(modules: defaultModules(frame: frame, scale: scale))
    }

    /// Normierte Modul-Positionen (0…1, Mittelpunkte), größen-bewusst aus der
    /// HUD-Fläche (`frame`) und dem Render-Maßstab (`scale`, = kurze Kante / 1080
    /// · globale Größe) gepackt, sodass nichts überlappt. Enthält **alle** Module
    /// (versteckte bekommen so trotzdem einen sinnvollen Platz, falls der Nutzer
    /// sie einblendet). Reihenfolge = Z-Order.
    ///
    /// `performanceGaugeCount` = wie viele Leistungs-Tachos tatsächlich erscheinen
    /// (Track führt den Wert UND Nutzer hat ihn aktiv) — die vertikale Spalte
    /// unten rechts ist so hoch wie nötig, damit ihre Unterkante bündig mit
    /// Tempo/Höhenprofil auf der unteren Kante sitzt.
    func defaultModules(frame: CGSize, scale: CGFloat,
                        performanceGaugeCount: Int = 3) -> [ModuleConfig] {
        let isPortrait = frame.height > frame.width
        let slots = layoutSlots(isPortrait: isPortrait)
        let w = max(frame.width, 1), h = max(frame.height, 1)
        // Sicherheitsrand (≈ title-safe) + Stapelabstand, in Design-Punkten · scale.
        let inset = 38 * scale
        let gap = 14 * scale

        // Gerendertes Maß eines Moduls in Pixeln (Design-Punkt · scale).
        func box(_ m: OverlayModule) -> CGSize {
            var s = moduleDesignSize(m, isPortrait: isPortrait)
            // Leistungs-Spalte: Höhe aus der echten Tacho-Zahl, damit die
            // Unterkante auf der gemeinsamen unteren Kante sitzt (siehe
            // `performanceColumnHeight`). Nur im Sport-Dynamic relevant.
            if m == .performance, self == .sportDynamic {
                s.height = performanceColumnHeight(gaugeCount: performanceGaugeCount,
                                                   isPortrait: isPortrait)
            }
            return CGSize(width: s.width * scale, height: s.height * scale)
        }

        // Pro Anker stapeln; Position jedes Moduls unabhängig berechnet.
        var positions: [OverlayModule: NormalizedPoint] = [:]
        for anchor in LayoutAnchor.allCases {
            // Abstand der „Naht-Kante" des nächsten Moduls zur Ankerkante.
            var cursor = inset
            for slot in slots where slot.anchor == anchor {
                let b = box(slot.module)
                let cy: CGFloat
                switch anchor {
                case .topLeading, .topTrailing:
                    cy = cursor + b.height / 2
                case .bottomLeading, .bottomCenter, .bottomTrailing:
                    cy = h - cursor - b.height / 2
                }
                let cx: CGFloat
                switch anchor {
                case .topLeading, .bottomLeading:   cx = inset + b.width / 2
                case .topTrailing, .bottomTrailing: cx = w - inset - b.width / 2
                case .bottomCenter:                 cx = w / 2
                }
                positions[slot.module] = NormalizedPoint(
                    x: Double(min(max(cx / w, 0), 1)),
                    y: Double(min(max(cy / h, 0), 1)))
                cursor += b.height + gap
            }
        }
        return slots.map {
            ModuleConfig(module: $0.module, isVisible: $0.visible,
                         position: positions[$0.module] ?? NormalizedPoint(x: 0.5, y: 0.5))
        }
    }

    /// Anker-Zuordnung je Preset (alle sieben Module).
    private func layoutSlots(isPortrait: Bool) -> [LayoutSlot] {
        func s(_ m: OverlayModule, _ a: LayoutAnchor, _ v: Bool = true) -> LayoutSlot {
            LayoutSlot(module: m, anchor: a, visible: v)
        }
        switch self {
        case .cleanMinimal, .sportDynamic:
            // Tempo (Held) unten links, Höhenprofil als breiter Streifen unten
            // mittig, Leistung als schmale vertikale Spalte unten rechts — die
            // drei sitzen bündig auf derselben unteren Kante (Bildzentrum frei).
            // Wetter: oben rechts, stapelt unter Distanz — per Default versteckt
            // (wird erst sichtbar, wenn der Track Wetterdaten führt und opt-in an).
            return [s(.map, .topLeading), s(.distance, .topTrailing),
                    s(.weather, .topTrailing, false),
                    s(.speed, .bottomLeading), s(.altitudeProfile, .bottomCenter),
                    s(.performance, .bottomTrailing),
                    s(.time, .topTrailing, false), s(.metricsGrid, .topLeading, false)]
        case .dataDense:
            return [s(.metricsGrid, .topLeading), s(.map, .topTrailing),
                    s(.altitudeProfile, .bottomCenter),
                    s(.speed, .bottomLeading, false), s(.distance, .topLeading, false),
                    s(.performance, .bottomTrailing, false), s(.time, .topTrailing, false),
                    s(.weather, .topTrailing, false)]
        case .actionCamClassic:
            // Klassisches Action-Cam-Layout: Zeit + Gesamtstrecke oben links,
            // Tritt/Herz rechts gestapelt, Kompass unten links, Neigungs-Dial
            // unten mittig, Tacho unten rechts.
            return [s(.time, .topLeading), s(.distance, .topLeading),
                    s(.performance, .topTrailing), s(.map, .bottomLeading),
                    s(.altitudeProfile, .bottomCenter), s(.speed, .bottomTrailing),
                    s(.metricsGrid, .topTrailing, false),
                    s(.weather, .topLeading, false)]
        }
    }

    /// Höhe der vertikalen Sport-Dynamic-Leistungs-Spalte (Design-Punkte) für
    /// `n` gestapelte `ZoneGauge`s. Spiegelt deren Geometrie: pro Gauge Ring
    /// (= diameter) + interner Abstand + „max N"-Zeile, dazwischen der
    /// `VStack(spacing: 12)`, plus `glassPanel(padV: 12)` oben/unten.
    private func performanceColumnHeight(gaugeCount: Int, isPortrait: Bool) -> CGFloat {
        let n = CGFloat(min(max(gaugeCount, 1), 3))
        let diameter: CGFloat = isPortrait ? 76 : 80
        let perGauge = diameter + 14        // Ring + 3 Abstand + ~11 „max N"
        return n * perGauge + (n - 1) * 12 + 24
    }

    /// Konservatives gerendertes Design-Maß eines Moduls (inkl. Panel-/Text-
    /// Chrome) im jeweiligen Preset, in Design-Punkten **vor** `scale` — gleiche
    /// Bezugsbasis wie der Render-Code. Großzügig aufgerundet: der Packer lässt
    /// dann eher etwas Luft, statt etwas überlappen zu lassen.
    private func moduleDesignSize(_ module: OverlayModule, isPortrait: Bool) -> CGSize {
        switch self {
        case .cleanMinimal:
            switch module {
            case .speed:           return CGSize(width: 300, height: 120)
            case .distance:        return CGSize(width: 250, height: 84)
            case .map:             return CGSize(width: 230, height: 152)
            case .altitudeProfile: return CGSize(width: 360, height: isPortrait ? 116 : 110)
            case .performance:     return CGSize(width: 360, height: 48)
            case .time:            return CGSize(width: 140, height: 60)
            case .metricsGrid:     return CGSize(width: 300, height: 300)
            case .weather:         return CGSize(width: 220, height: 76)
            }
        case .sportDynamic:
            switch module {
            case .speed:           return CGSize(width: isPortrait ? 222 : 262, height: isPortrait ? 222 : 262)
            case .distance:        return CGSize(width: 264, height: 98)
            case .map:             return CGSize(width: 244, height: 166)
            case .altitudeProfile: return CGSize(width: 384, height: isPortrait ? 152 : 156)
            // Vertikale Spalte: Breite = ein Gauge + Panel, Höhe = bis zu 3 Gauges
            // (konservativ; bei weniger Werten sitzt die Spalte etwas höher).
            case .performance:     return CGSize(width: isPortrait ? 112 : 116, height: isPortrait ? 314 : 326)
            case .time:            return CGSize(width: 150, height: 84)
            case .metricsGrid:     return CGSize(width: 300, height: 300)
            case .weather:         return CGSize(width: 240, height: 84)
            }
        case .dataDense:
            switch module {
            case .speed:           return CGSize(width: 162, height: 86)
            case .distance:        return CGSize(width: 252, height: 92)
            case .map:             return CGSize(width: isPortrait ? 204 : 220, height: isPortrait ? 138 : 148)
            case .altitudeProfile: return CGSize(width: 412, height: isPortrait ? 134 : 156)
            case .performance:     return CGSize(width: 320, height: 60)
            case .time:            return CGSize(width: 150, height: 76)
            case .metricsGrid:     return CGSize(width: 300, height: isPortrait ? 300 : 290)
            case .weather:         return CGSize(width: 220, height: 76)
            }
        case .actionCamClassic:
            switch module {
            case .speed:           return CGSize(width: isPortrait ? 168 : 180, height: isPortrait ? 168 : 180)
            case .distance:        return CGSize(width: 220, height: 92)
            case .map:             return CGSize(width: isPortrait ? 120 : 130, height: isPortrait ? 120 : 130)
            case .altitudeProfile: return CGSize(width: isPortrait ? 100 : 110, height: isPortrait ? 100 : 110)
            case .performance:     return CGSize(width: 220, height: isPortrait ? 250 : 280)
            case .time:            return CGSize(width: 150, height: 50)
            case .metricsGrid:     return CGSize(width: 300, height: 300)
            case .weather:         return CGSize(width: 220, height: 70)
            }
        }
    }
}

// MARK: - Modul-Metadaten für den Layout-Editor (Phase 8.2b)

extension OverlayModule {
    /// Anzeigename in der Modul-Liste des Inspectors und auf dem Drag-Handle.
    var title: String {
        switch self {
        case .speed:           return "Tempo"
        case .distance:        return "Distanz"
        case .map:             return "Karte"
        case .altitudeProfile: return "Höhenprofil"
        case .performance:     return "Leistung"
        case .metricsGrid:     return "Werte-Grid"
        case .time:            return "Zeit"
        case .weather:         return "Wetter / Wind"
        }
    }

    /// SF-Symbol für die Modul-Liste und das Drag-Handle.
    var icon: String {
        switch self {
        case .speed:           return "speedometer"
        case .distance:        return "ruler.fill"
        case .map:             return "map.fill"
        case .altitudeProfile: return "chart.line.uptrend.xyaxis"
        case .performance:     return "heart.fill"
        case .metricsGrid:     return "square.grid.2x2.fill"
        case .time:            return "clock.fill"
        case .weather:         return "wind"
        }
    }
}

extension PerformanceMetric {
    /// Anzeigename in der Leistungs-Untergruppe des Inspectors.
    var title: String {
        switch self {
        case .heartRate: return "Herzfrequenz"
        case .power:     return "Leistung"
        case .cadence:   return "Trittfrequenz"
        }
    }

    /// SF-Symbol passend zum Einzelwert (deckt sich mit dem HUD-Icon).
    var icon: String {
        switch self {
        case .heartRate: return "heart.fill"
        case .power:     return "bolt.fill"
        case .cadence:   return "arrow.triangle.2.circlepath"
        }
    }
}

// MARK: - Metrics grid (Data-Dense-Verbundmodul)

/// Das monospaced Metrik-Grid des „Data Dense"-Presets — ein eigenständiges
/// Modul (`metricsGrid`). Zeigt nur Zellen für Felder, die der Track führt;
/// ZEIT ist immer vorhanden.
struct MetricsGrid: View {
    let track: [TelemetrySample]
    let sample: TelemetrySample
    let availability: MetricAvailability
    let theme: HUDTheme
    let scale: CGFloat
    var units: UnitSystem = .metric
    private var total: Double? { track.totalDistance }

    var body: some View {
        let cols = [
            GridItem(.flexible(), spacing: 22 * scale, alignment: .leading),
            GridItem(.flexible(), spacing: 22 * scale, alignment: .leading)
        ]
        return LazyVGrid(columns: cols, alignment: .leading, spacing: 16 * scale) {
            if availability.speed {
                MetricCell(label: "TEMPO",    value: TelemetryFormat.speedValue(sample.speed, units: units),  unit: units.speedUnitLabel, theme: theme, scale: scale, valueSize: 26, icon: "speedometer")
            }
            if availability.grade {
                MetricCell(label: "STEIGUNG", value: TelemetryFormat.gradePct(sample.grade),  unit: "%",    theme: theme, scale: scale, valueSize: 26, icon: "triangle.fill")
            }
            if availability.distance {
                MetricCell(label: "DISTANZ",  value: TelemetryFormat.distanceOfTotal(sample.distance, total: total, units: units), unit: units.distanceUnitLabel, theme: theme, scale: scale, valueSize: 26, icon: "ruler.fill")
            }
            if availability.altitude {
                MetricCell(label: "HÖHE",     value: TelemetryFormat.altitudeValue(sample.altitude, units: units), unit: units.altitudeUnitLabel,  theme: theme, scale: scale, valueSize: 26, icon: "mountain.2.fill")
            }
            if availability.heartRate {
                MetricCell(label: "HERZ",     value: TelemetryFormat.whole(sample.heartRate), unit: "bpm",  theme: theme, scale: scale, valueSize: 26, icon: "heart.fill")
            }
            if availability.power {
                MetricCell(label: "POWER",    value: TelemetryFormat.whole(sample.power),     unit: "W",    theme: theme, scale: scale, valueSize: 26, icon: "bolt.fill")
            }
            if availability.cadence {
                MetricCell(label: "TRITT",    value: TelemetryFormat.whole(sample.cadence),   unit: "rpm",  theme: theme, scale: scale, valueSize: 26, icon: "arrow.triangle.2.circlepath")
            }
            MetricCell(label: "ZEIT",     value: TelemetryFormat.clock(sample.time),      unit: "",     theme: theme, scale: scale, valueSize: 26, icon: "clock.fill")
        }
        .frame(width: 268 * scale)
    }
}
