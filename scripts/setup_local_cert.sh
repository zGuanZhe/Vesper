#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${VESPER_CERT_NAME:-Vesper Local Dev}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if security find-identity -v -p codesigning | grep -q "\"${CERT_NAME}\""; then
  echo "Certificate '${CERT_NAME}' already exists in login keychain."
  exit 0
fi

echo "Generating 10-year self-signed code-signing certificate: ${CERT_NAME}"
openssl req -x509 -newkey rsa:2048 -days 3650 \
  -keyout "${TMP_DIR}/dev.key" \
  -out "${TMP_DIR}/dev.crt" \
  -nodes \
  -subj "/CN=${CERT_NAME}" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=codeSigning"

openssl pkcs12 -export -legacy \
  -in "${TMP_DIR}/dev.crt" \
  -inkey "${TMP_DIR}/dev.key" \
  -out "${TMP_DIR}/dev.p12" \
  -password pass:vesper-local

security import "${TMP_DIR}/dev.p12" \
  -k "${HOME}/Library/Keychains/login.keychain-db" \
  -P vesper-local \
  -T /usr/bin/codesign

cat <<EOF

Certificate imported into login keychain as "${CERT_NAME}".
One-time step required:
  1. Open Keychain Access (/System/Library/CoreServices/Applications/Keychain Access.app or Spotlight)
  2. Select "login" -> "Certificates" -> double-click "${CERT_NAME}"
  3. Expand "Trust" -> set "Code Signing" to "Always Trust" -> close & enter your Mac password
After that, ./scripts/dev.sh will automatically sign with "${CERT_NAME}" and Accessibility permissions will persist across rebuilds.
EOF
