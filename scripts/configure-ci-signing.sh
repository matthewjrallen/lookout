#!/bin/bash
set -euo pipefail

if [[ -z ${APPLE_CERTIFICATE:-} && -z ${APPLE_NOTARY_KEY:-} && -z ${APPLE_IDENTITY:-} ]]; then
    exit 0
fi

: "${APPLE_CERTIFICATE:?Set APPLE_CERTIFICATE_P12}"
: "${APPLE_CERTIFICATE_PASSWORD:?Set APPLE_CERTIFICATE_PASSWORD}"
: "${APPLE_IDENTITY:?Set APPLE_SIGNING_IDENTITY}"
: "${APPLE_NOTARY_KEY:?Set APPLE_NOTARY_KEY_P8}"
: "${APPLE_NOTARY_KEY_ID:?Set APPLE_NOTARY_KEY_ID}"
: "${APPLE_NOTARY_ISSUER:?Set APPLE_NOTARY_ISSUER}"
umask 077
directory=$(mktemp -d "$RUNNER_TEMP/lookout-signing.XXXXXX")
trap 'rm -f "$directory/cert.p12" "$directory/auth.p8"' EXIT
keychain="$directory/release.keychain-db"
password=$(openssl rand -hex 32)
printf '%s' "$APPLE_CERTIFICATE" | base64 --decode > "$directory/cert.p12"
printf '%s' "$APPLE_NOTARY_KEY" | base64 --decode > "$directory/auth.p8"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$directory/cert.p12" -P "$APPLE_CERTIFICATE_PASSWORD" -A -t cert -f pkcs12 -k "$keychain"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain"
xcrun notarytool store-credentials LookoutCI --key "$directory/auth.p8" --key-id "$APPLE_NOTARY_KEY_ID" \
    --issuer "$APPLE_NOTARY_ISSUER" --keychain "$keychain"
printf 'APPLE_SIGNING_IDENTITY=%s\nAPPLE_NOTARY_PROFILE=LookoutCI\n' "$APPLE_IDENTITY" >> "$GITHUB_ENV"
