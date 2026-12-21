#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

CERT_NAME="${GLINT_CERT_NAME:-Glint Local Dev}"
DERIVED_DATA="${ROOT_DIR}/build/DerivedData"
APP_SRC="${DERIVED_DATA}/Build/Products/Debug/Glint.app"
INSTALL_DIR="${HOME}/Applications"
APP_DST="${INSTALL_DIR}/Glint.app"

SIGN_IDENTITY="-"
if security find-identity -v -p codesigning | grep -q "\"${CERT_NAME}\""; then
  SIGN_IDENTITY="${CERT_NAME}"
  echo "Using persistent code-signing identity: ${SIGN_IDENTITY}"
else
  echo "Using ad-hoc signing (run ./scripts/setup_local_cert.sh once to preserve TCC permissions across rebuilds)."
fi

xcodegen generate --spec project.yml

if command -v xcbeautify >/dev/null 2>&1; then
  xcodebuild build \
    -project Glint.xcodeproj \
    -scheme Glint \
    -configuration Debug \
    -derivedDataPath "${DERIVED_DATA}" \
    CODE_SIGN_IDENTITY="${SIGN_IDENTITY}" \
    CODE_SIGNING_ALLOWED=YES \
    | xcbeautify
else
  xcodebuild build \
    -project Glint.xcodeproj \
    -scheme Glint \
    -configuration Debug \
    -derivedDataPath "${DERIVED_DATA}" \
    CODE_SIGN_IDENTITY="${SIGN_IDENTITY}" \
    CODE_SIGNING_ALLOWED=YES \
    -quiet
fi

mkdir -p "${INSTALL_DIR}"
pkill -x Glint 2>/dev/null || true
sleep 0.2
rm -rf "${APP_DST}"
ditto "${APP_SRC}" "${APP_DST}"

if [[ "${SIGN_IDENTITY}" != "-" ]]; then
  # Sign nested framework first, then main bundle (avoid --deep quirks).
  if [[ -d "${APP_DST}/Contents/Frameworks/GlintCore.framework" ]]; then
    codesign --force --sign "${SIGN_IDENTITY}" --timestamp=none "${APP_DST}/Contents/Frameworks/GlintCore.framework"
  fi
  codesign --force --sign "${SIGN_IDENTITY}" --entitlements "${ROOT_DIR}/Sources/App/Glint.entitlements" --timestamp=none "${APP_DST}"
fi

open "${APP_DST}"
echo "Installed and launched: ${APP_DST}"
