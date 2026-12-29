#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="Release"
REGEN=0
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG="Debug" ;;
    --regen) REGEN=1 ;;
  esac
done

CERT_NAME="${VESPER_CERT_NAME:-Vesper Local Dev}"
DERIVED_DATA="${ROOT_DIR}/build/DerivedData"
APP_SRC="${DERIVED_DATA}/Build/Products/${CONFIG}/Vesper.app"
INSTALL_DIR="${HOME}/Applications"
APP_DST="${INSTALL_DIR}/Vesper.app"
STAMP_FILE="${DERIVED_DATA}/.project_stamp"

SIGN_IDENTITY="-"
if security find-identity -v -p codesigning | grep -q "\"${CERT_NAME}\""; then
  SIGN_IDENTITY="${CERT_NAME}"
  echo "Using persistent code-signing identity: ${SIGN_IDENTITY}"
else
  echo "Using ad-hoc signing (run ./scripts/setup_local_cert.sh once to preserve TCC permissions across rebuilds)."
fi

mkdir -p "${DERIVED_DATA}"
# Only regenerate Vesper.xcodeproj when project.yml or the set of source/test files changes.
CURRENT_STAMP="$( (cat project.yml; find Sources Tests -type f | sort) | shasum -a 256 | awk '{print $1}' )"
PREV_STAMP="$(cat "${STAMP_FILE}" 2>/dev/null || true)"
if [[ ! -d Vesper.xcodeproj || "${CURRENT_STAMP}" != "${PREV_STAMP}" || "${REGEN}" == "1" ]]; then
  xcodegen generate --spec project.yml
  echo "${CURRENT_STAMP}" > "${STAMP_FILE}"
else
  echo "Skipping xcodegen (project.yml & file list unchanged)."
fi

if command -v xcbeautify >/dev/null 2>&1; then
  xcodebuild build \
    -project Vesper.xcodeproj \
    -scheme Vesper \
    -configuration "${CONFIG}" \
    -derivedDataPath "${DERIVED_DATA}" \
    -destination 'platform=macOS,arch=arm64' \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_ALLOWED=YES \
    | xcbeautify
else
  xcodebuild build \
    -project Vesper.xcodeproj \
    -scheme Vesper \
    -configuration "${CONFIG}" \
    -derivedDataPath "${DERIVED_DATA}" \
    -destination 'platform=macOS,arch=arm64' \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_ALLOWED=YES \
    -quiet
fi

mkdir -p "${INSTALL_DIR}"
pkill -x Vesper 2>/dev/null || true
sleep 0.15
rm -rf "${APP_DST}"
ditto "${APP_SRC}" "${APP_DST}"

# Prevent Spotlight/LaunchServices from surfacing the build artifact as a duplicate app.
touch "${ROOT_DIR}/build/.metadata_never_index"
/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister -u "${APP_SRC}" 2>/dev/null || true
rm -rf "${APP_SRC}"

if [[ "${SIGN_IDENTITY}" != "-" ]]; then
  if [[ -d "${APP_DST}/Contents/Frameworks/VesperCore.framework" ]]; then
    codesign --force --sign "${SIGN_IDENTITY}" --timestamp=none "${APP_DST}/Contents/Frameworks/VesperCore.framework"
  fi
  shopt -s nullglob
  for dylib in "${APP_DST}/Contents/MacOS/"*.dylib; do
    codesign --force --sign "${SIGN_IDENTITY}" --timestamp=none "${dylib}"
  done
  shopt -u nullglob
  codesign --force --sign "${SIGN_IDENTITY}" --entitlements "${ROOT_DIR}/Sources/App/Vesper.entitlements" --timestamp=none "${APP_DST}"
  codesign --verify --deep --strict "${APP_DST}"
fi

open "${APP_DST}"
echo "Installed and launched: ${APP_DST}"
