#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Pomodoro"
CONFIGURATION="${1:-release}"
APP_PATH="$ROOT_DIR/.build/app.noindex/$APP_NAME.app"
DMG_PATH="$ROOT_DIR/dist/$APP_NAME.dmg"
STAGING_DIR="$(mktemp -d)"

trap 'rm -rf "$STAGING_DIR"' EXIT

"$ROOT_DIR/Scripts/package-app.sh" "$CONFIGURATION"

cp -R "$APP_PATH" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"
install -d "$(dirname "$DMG_PATH")"
rm -f "$DMG_PATH"

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING_DIR" \
    -format UDZO \
    -ov \
    "$DMG_PATH" >/dev/null

printf '\nCreated %s\n' "$DMG_PATH"
printf 'Open it, then drag %s.app into Applications.\n' "$APP_NAME"
