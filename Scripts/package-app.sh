#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${1:-release}"
APP_NAME="Pomodoro"
# Set to a "Developer ID Application: …" identity for builds you distribute.
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"

case "$CONFIGURATION" in
    debug|release)
        ;;
    *)
        printf 'Usage: %s [debug|release]\n' "$0" >&2
        exit 2
        ;;
esac

cd "$ROOT_DIR"

swift build --configuration "$CONFIGURATION" --product "$APP_NAME"

PRODUCT_DIR="$(swift build --configuration "$CONFIGURATION" --show-bin-path)"
EXECUTABLE="$PRODUCT_DIR/$APP_NAME"
# Spotlight skips folders ending in .noindex, so this build copy doesn't appear
# next to the installed app in Spotlight or the Apps view.
APP_DIR="$ROOT_DIR/.build/app.noindex/$APP_NAME.app"

if [[ ! -x "$EXECUTABLE" ]]; then
    printf 'Built executable was not found at %s\n' "$EXECUTABLE" >&2
    exit 1
fi

rm -rf "$APP_DIR"
install -d "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
install -m 0755 "$EXECUTABLE" "$APP_DIR/Contents/MacOS/$APP_NAME"
install -m 0644 "$ROOT_DIR/$APP_NAME/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null

if [[ -n "$SIGNING_IDENTITY" ]]; then
    codesign --force --options runtime --timestamp \
        --sign "$SIGNING_IDENTITY" \
        "$APP_DIR"
else
    LOCAL_SIGNING="$("$ROOT_DIR/Scripts/local-signing-identity.sh")"
    SIGNING_KEYCHAIN="$(sed -n 1p <<<"$LOCAL_SIGNING")"
    LOCAL_IDENTITY="$(sed -n 2p <<<"$LOCAL_SIGNING")"

    codesign --force --options runtime --timestamp=none \
        --keychain "$SIGNING_KEYCHAIN" \
        --sign "$LOCAL_IDENTITY" \
        "$APP_DIR"
fi

codesign --verify --strict "$APP_DIR"

# Screen Recording permission is tied to the designated requirement, so it must
# name a certificate rather than only the bundle identifier.
DESIGNATED_REQUIREMENT="$(codesign -d --requirements - "$APP_DIR" 2>&1)"

if ! grep -Eq 'certificate (leaf|root)|anchor apple generic' <<<"$DESIGNATED_REQUIREMENT"; then
    printf 'The app signature is not anchored to a certificate:\n%s\n' \
        "$DESIGNATED_REQUIREMENT" >&2
    exit 1
fi

printf '\nCreated %s\n' "$APP_DIR"
printf 'Run: open %q\n' "$APP_DIR"
