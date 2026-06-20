#!/usr/bin/env bash
# Phase 9.4: baut das gebündelte Telemetrie-Helfer-CLI (Rust) als
# **universelles** (arm64 + x86_64) Binary nach
#   tools/telemetry-extractor/dist/telemetry-extractor
#
# Das Binary liest in Videos eingebettete Kamera-Telemetrie (GoPro/Sony/Insta360/
# DJI …) via AdrianEddy/telemetry-parser und gibt JSON auf stdout aus; die App
# spricht es per IPC an (siehe EmbeddedTelemetryExtractor.swift, docs/AUTOSYNC.md §8.5).
#
# Signierung passiert NICHT hier, sondern beim Release (scripts/build-release.sh
# bettet das Binary signiert + hardened in Contents/Helpers ein). Für `swift run`
# und Xcode-Debug genügt das unsignierte Binary an diesem Pfad (Dev-Fallback im
# Locator). Voraussetzung: Rust-Toolchain (rustup) inkl. x86_64-apple-darwin-Target.
#
# Aufruf:  ./scripts/build-telemetry-helper.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CRATE="$ROOT/tools/telemetry-extractor"
BIN_NAME="telemetry-extractor"
DIST="$CRATE/dist"

# cargo aus dem rustup-Standardpfad nachladen, falls nicht im PATH.
if ! command -v cargo >/dev/null 2>&1; then
  # shellcheck disable=SC1091
  [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
fi
if ! command -v cargo >/dev/null 2>&1; then
  echo "❌ cargo nicht gefunden. Rust installieren: https://rustup.rs" >&2
  exit 1
fi

# Beide Architekturen sicherstellen.
for target in aarch64-apple-darwin x86_64-apple-darwin; do
  if ! rustup target list --installed 2>/dev/null | grep -q "^$target$"; then
    echo "→ Füge Rust-Target $target hinzu …"
    rustup target add "$target"
  fi
done

cd "$CRATE"
echo "→ Baue $BIN_NAME (arm64) …"
cargo build --release --target aarch64-apple-darwin
echo "→ Baue $BIN_NAME (x86_64) …"
cargo build --release --target x86_64-apple-darwin

mkdir -p "$DIST"
echo "→ Erzeuge universelles Binary …"
lipo -create -output "$DIST/$BIN_NAME" \
  "target/aarch64-apple-darwin/release/$BIN_NAME" \
  "target/x86_64-apple-darwin/release/$BIN_NAME"

lipo -info "$DIST/$BIN_NAME"
echo "✅ Helfer gebaut: $DIST/$BIN_NAME"
