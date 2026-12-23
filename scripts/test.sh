#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

DERIVED_DATA="${ROOT_DIR}/build/DerivedData"
xcodegen generate --spec project.yml
xcodebuild test \
  -project Vesper.xcodeproj \
  -scheme Vesper \
  -configuration Debug \
  -derivedDataPath "${DERIVED_DATA}" \
  -destination 'platform=macOS,arch=arm64' \
  -quiet
