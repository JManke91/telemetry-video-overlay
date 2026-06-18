# Design-Quelle — Telemetrie-HUD (Claude Design)

Input für **Phase 4 (Overlay-Design integrieren)**. Der Design-Brief
(`docs/DESIGN_BRIEF.md`) wurde an Claude Design übergeben; das Ergebnis liegt
als Claude-Design-Projekt vor.

## Links

- **Claude-Design-Projekt:**
  https://claude.ai/design/p/a2cdc56d-f1e5-4dc1-ba15-dd0ad343412d?file=Telemetry+HUD+Preview.dc.html
- **Zu implementierende Datei:** `Telemetry HUD Preview.dc.html`
- **Status:** vom Nutzer als *fertig* gemeldet am **2026-06-18**.

## So wird in Phase 4 importiert

Der Vercel-/Claude-Design-Connector (`import-claude-design-from-url`) akzeptiert
**nur** die ausgelieferte Bundle-URL auf `claudeusercontent.com` (self-contained
HTML mit inline Assets), **nicht** die obige `claude.ai/design/p/...`-Projekt-URL.

Ablauf zu Beginn von Phase 4:

1. Im Claude-Design-Connector den Import des obigen Projekts auslösen bzw. die
   `claudeusercontent.com`-Bundle-URL für `Telemetry HUD Preview.dc.html`
   abrufen (die Projekt-Seite ist auth-geschützt und lässt sich nicht direkt
   serverseitig fetchen).
2. Bundle importieren → HTML/CSS-Layout als Referenz.
3. Daraus **SwiftUI-Overlay-Views** ableiten, die an `TelemetrySample`
   (bzw. Track + Progress) binden — siehe Deliverables in `docs/DESIGN_BRIEF.md`.

## Bindungs-Kontext (bereits vorhanden)

- Datenmodell: `TelemetrySample` / `TelemetryTrack` in `VideoOverlayCore`.
- Interpolierter Sample pro Zeitpunkt: `TelemetryTrack.sample(at:offset:)`
  (Phase 2) → liefert genau den Input, den die HUD-Views brauchen.
- Anzeige-Formatierung (km/h, km, %, …): `TelemetryFormat` in der App
  (`Sources/VideoOverlayApp/Views/ImportView.swift`) — bei Bedarf in eine
  gemeinsame Datei extrahieren, wenn die HUD-Views sie mitnutzen.
