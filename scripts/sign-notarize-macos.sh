#!/usr/bin/env bash
set -euo pipefail

# Sign, notarize, staple, and verify a macOS .dmg (and verify its .app bundle).
#
# Usage:
#   ./scripts/sign-notarize-macos.sh <path/to/NyaPassword.dmg> [path/to/NyaPassword.app]
#
# Environment variables:
#   APPLE_SIGNING_IDENTITY / CODESIGN_IDENTITY  Signing identity (auto-detected if unset)
#   CODESIGN_KEYCHAIN                           Optional keychain path for codesign / find-identity
#   NOTARY_PROFILE                              notarytool keychain profile (default: nya-notary)
#   NOTARY_KEYCHAIN                             Optional keychain path for notarytool
#   SKIP_NOTARIZE=1                             Skip Apple notarization & stapling

if [ $# -lt 1 ]; then
    echo "Usage: $0 <dmg-path> [app-path]" >&2
    exit 1
fi

DMG_PATH="$1"
APP_PATH="${2:-}"

if [ ! -f "$DMG_PATH" ]; then
    echo "DMG not found: $DMG_PATH" >&2
    exit 1
fi

SIGN_ID="${APPLE_SIGNING_IDENTITY:-${CODESIGN_IDENTITY:-}}"
if [ -z "$SIGN_ID" ]; then
    if [ -n "${CODESIGN_KEYCHAIN:-}" ]; then
        SIGN_ID="$(security find-identity -v -p codesigning "$CODESIGN_KEYCHAIN" 2>/dev/null \
            | awk -F'"' '/Developer ID Application/ { print $2; exit }' || true)"
    else
        SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null \
            | awk -F'"' '/Developer ID Application/ { print $2; exit }' || true)"
    fi
fi

if [ -z "$SIGN_ID" ]; then
    echo "No 'Developer ID Application' signing identity found. Set APPLE_SIGNING_IDENTITY or install the certificate." >&2
    exit 1
fi

if [ -n "$APP_PATH" ] && [ -d "$APP_PATH" ]; then
    echo "==> Verifying .app code signature: $APP_PATH"
    codesign --verify --deep --strict --verbose=2 "$APP_PATH"
fi

SIGN_CMD=(codesign --force --timestamp --sign "$SIGN_ID")
if [ -n "${CODESIGN_KEYCHAIN:-}" ]; then
    SIGN_CMD+=(--keychain "$CODESIGN_KEYCHAIN")
fi

echo "==> Signing DMG with identity: $SIGN_ID"
"${SIGN_CMD[@]}" "$DMG_PATH"
codesign --verify --strict --verbose=2 "$DMG_PATH"

if [ "${SKIP_NOTARIZE:-0}" = "1" ]; then
    echo "==> SKIP_NOTARIZE=1; skipping Apple notarization and stapling."
    exit 0
fi

NOTARY_PROFILE="${NOTARY_PROFILE:-nya-notary}"
NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE" --wait)
if [ -n "${NOTARY_KEYCHAIN:-}" ]; then
    NOTARY_ARGS+=(--keychain "$NOTARY_KEYCHAIN")
fi

echo "==> Submitting DMG for Apple notarization (profile: $NOTARY_PROFILE)..."
xcrun notarytool submit "$DMG_PATH" "${NOTARY_ARGS[@]}"

echo "==> Stapling notarization ticket to DMG..."
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"

echo "==> Verifying Gatekeeper assessment..."
spctl -a -vvv -t open --context context:primary-signature "$DMG_PATH"

echo "==> Signed, notarized, and verified: $DMG_PATH"
