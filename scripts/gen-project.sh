#!/usr/bin/env bash
# Phase 7: erzeugt VideoOverlay.xcodeproj aus project.yml.
# Voraussetzung: `brew install xcodegen`.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen fehlt — installieren mit:  brew install xcodegen" >&2
  exit 1
fi

xcodegen generate
echo "VideoOverlay.xcodeproj erzeugt (aus project.yml)."
