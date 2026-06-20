#!/usr/bin/env bash
# Phase 7: signiertes + notarisiertes Developer-ID-Release von VideoOverlay.app.
#
# Voraussetzungen (einmalig, siehe docs/RELEASE.md):
#   1. "Developer ID Application"-Zertifikat im Schlüsselbund
#      (Prüfen:  security find-identity -v -p codesigning | grep "Developer ID")
#   2. Gespeichertes notarytool-Profil:
#         xcrun notarytool store-credentials "$NOTARY_PROFILE" \
#           --apple-id "<deine-apple-id>" --team-id "<TEAM_ID>" \
#           --password "<app-spezifisches-passwort>"
#   3. brew install xcodegen
#
# Aufruf:    ./scripts/build-release.sh
# Env-Vars:  NOTARY_PROFILE (Default "VideoOverlay-Notary")
#            SKIP_NOTARIZE=1  → nur signieren (lokaler Test, keine Notarisierung)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

NOTARY_PROFILE="${NOTARY_PROFILE:-VideoOverlay-Notary}"
SCHEME="VideoOverlay"
APP_NAME="VideoOverlay"
DIST="$ROOT/dist"
ARCHIVE="$DIST/$APP_NAME.xcarchive"
EXPORT_DIR="$DIST/export"
APP="$EXPORT_DIR/$APP_NAME.app"

# --- 0. Developer-ID-Identität + Team-ID automatisch aus dem Schlüsselbund ziehen
IDENTITY_LINE="$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 || true)"
if [[ -z "$IDENTITY_LINE" ]]; then
  echo "❌ Kein 'Developer ID Application'-Zertifikat gefunden." >&2
  echo "   Siehe docs/RELEASE.md, Abschnitt 1 (Zertifikat erstellen)." >&2
  exit 1
fi
# Team-ID = der Klammerausdruck am Ende des Zertifikatsnamens.
TEAM_ID="$(echo "$IDENTITY_LINE" | sed -n 's/.*(\([A-Z0-9]\{10\}\)).*/\1/p')"
# SHA-1 der Identität (2. Spalte) — eindeutig fürs direkte codesign des Helfers.
SIGN_HASH="$(echo "$IDENTITY_LINE" | awk '{print $2}')"
echo "→ Signiere mit: ${IDENTITY_LINE#*\"}"
echo "→ Team-ID: $TEAM_ID"

# --- 1. Frisches Xcode-Projekt aus project.yml
"$ROOT/scripts/gen-project.sh"

# --- 2. Aufräumen + Archiv bauen (Release, manuelle Developer-ID-Signierung)
rm -rf "$DIST"
mkdir -p "$DIST"
echo "→ Archiviere (Release) …"
xcodebuild archive \
  -project "$APP_NAME.xcodeproj" \
  -scheme "$SCHEME" \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="Developer ID Application" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  ENABLE_HARDENED_RUNTIME=YES \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  | tail -5

# --- 3. ExportOptions.plist (Developer ID) erzeugen + exportieren
cat > "$DIST/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict>
</plist>
PLIST

echo "→ Exportiere .app …"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$DIST/ExportOptions.plist" \
  | tail -5

if [[ ! -d "$APP" ]]; then
  echo "❌ Export fehlgeschlagen — $APP nicht gefunden." >&2
  exit 1
fi

# --- 3b. Telemetrie-Helfer (Phase 9.4) bauen, signieren und einbetten.
#         Das Hinzufügen einer Datei entwertet die Export-Signatur der .app,
#         deshalb wird sie danach neu versiegelt (mit Entitlements + Hardened
#         Runtime). Nested code (Helfer) zuerst signieren, dann die äußere App.
echo "→ Baue Telemetrie-Helfer (universal) …"
"$ROOT/scripts/build-telemetry-helper.sh"
HELPER_SRC="$ROOT/tools/telemetry-extractor/dist/telemetry-extractor"
if [[ ! -x "$HELPER_SRC" ]]; then
  echo "❌ Helfer-Binary nicht gefunden: $HELPER_SRC" >&2
  exit 1
fi
HELPERS_DIR="$APP/Contents/Helpers"
mkdir -p "$HELPERS_DIR"
cp "$HELPER_SRC" "$HELPERS_DIR/telemetry-extractor"
echo "→ Signiere Helfer (hardened runtime) …"
codesign --force --options runtime --timestamp \
  --sign "$SIGN_HASH" "$HELPERS_DIR/telemetry-extractor"
echo "→ Versiegle .app neu (Entitlements bleiben erhalten) …"
codesign --force --options runtime --timestamp \
  --entitlements "$ROOT/App/VideoOverlay.entitlements" \
  --sign "$SIGN_HASH" "$APP"

# --- 4. Signatur prüfen (inkl. eingebettetem Helfer)
echo "→ codesign-Verifikation …"
codesign --verify --deep --strict --verbose=2 "$APP"

if [[ "${SKIP_NOTARIZE:-0}" == "1" ]]; then
  echo "✅ Signierte (nicht notarisierte) App: $APP"
  echo "   (SKIP_NOTARIZE=1 → Notarisierung übersprungen.)"
  exit 0
fi

# --- 5. Zum Notarisieren zippen (man kann NICHT direkt an ein .zip stapeln,
#         deshalb hier nur für die Einreichung; das Stapeln passiert an der .app)
NOTARIZE_ZIP="$DIST/$APP_NAME-notarize.zip"
/usr/bin/ditto -c -k --keepParent "$APP" "$NOTARIZE_ZIP"

echo "→ Reiche bei der Apple Notary Service ein (wartet auf Ergebnis) …"
xcrun notarytool submit "$NOTARIZE_ZIP" \
  --keychain-profile "$NOTARY_PROFILE" \
  --wait

# --- 6. Ticket an die .app heften
echo "→ Staple …"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

# --- 7. Gatekeeper-Endprüfung + finales Distributions-Zip (mit Ticket)
echo "→ Gatekeeper-Prüfung …"
spctl -a -vvv -t install "$APP" || true

DIST_ZIP="$DIST/$APP_NAME.zip"
/usr/bin/ditto -c -k --keepParent "$APP" "$DIST_ZIP"

echo ""
echo "✅ Fertig:"
echo "   App  : $APP   (notarisiert + gestapelt)"
echo "   Zip  : $DIST_ZIP   (zum Verteilen)"
