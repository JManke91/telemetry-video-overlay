#!/usr/bin/env bash
# Phase 7: erzeugt den macOS-AppIcon-Asset-Katalog aus dem programmatischen Design.
# Rendert ein 1024er-Master (scripts/render-icon.swift) und skaliert per `sips`
# auf alle vom App-Icon-Set verlangten Größen. Idempotent — einfach erneut laufen
# lassen, wenn sich das Icon-Design ändert.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SET="$ROOT/App/Assets.xcassets/AppIcon.appiconset"
MASTER="$(mktemp -t videooverlay-icon).png"

mkdir -p "$SET"
swift "$ROOT/scripts/render-icon.swift" "$MASTER" 1024 >/dev/null

# name=pixelgröße
sizes=( "icon_16=16" "icon_16@2x=32" "icon_32=32" "icon_32@2x=64"
        "icon_128=128" "icon_128@2x=256" "icon_256=256" "icon_256@2x=512"
        "icon_512=512" "icon_512@2x=1024" )

for entry in "${sizes[@]}"; do
  name="${entry%=*}"; px="${entry#*=}"
  sips -z "$px" "$px" "$MASTER" --out "$SET/${name}.png" >/dev/null
done

cat > "$SET/Contents.json" <<'JSON'
{
  "images" : [
    { "size" : "16x16",   "idiom" : "mac", "filename" : "icon_16.png",     "scale" : "1x" },
    { "size" : "16x16",   "idiom" : "mac", "filename" : "icon_16@2x.png",  "scale" : "2x" },
    { "size" : "32x32",   "idiom" : "mac", "filename" : "icon_32.png",     "scale" : "1x" },
    { "size" : "32x32",   "idiom" : "mac", "filename" : "icon_32@2x.png",  "scale" : "2x" },
    { "size" : "128x128", "idiom" : "mac", "filename" : "icon_128.png",    "scale" : "1x" },
    { "size" : "128x128", "idiom" : "mac", "filename" : "icon_128@2x.png", "scale" : "2x" },
    { "size" : "256x256", "idiom" : "mac", "filename" : "icon_256.png",    "scale" : "1x" },
    { "size" : "256x256", "idiom" : "mac", "filename" : "icon_256@2x.png", "scale" : "2x" },
    { "size" : "512x512", "idiom" : "mac", "filename" : "icon_512.png",    "scale" : "1x" },
    { "size" : "512x512", "idiom" : "mac", "filename" : "icon_512@2x.png", "scale" : "2x" }
  ],
  "info" : { "version" : 1, "author" : "xcode" }
}
JSON

rm -f "$MASTER"
echo "AppIcon set geschrieben → $SET"
