#!/bin/bash
# Release build + deploy for PiChat.
#
# Regenerates the project, builds the Release configuration via the scheme,
# verifies the bundle, installs to /Applications, and relaunches.
#
# Usage:
#   Scripts/release.sh              # build, verify, install, launch
#   PICHAT_RELEASE_DEST=/tmp Scripts/release.sh   # install somewhere else
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="PiChat"
DERIVED="${PICHAT_RELEASE_DERIVED:-/tmp/pichat-release-build}"
DEST="${PICHAT_RELEASE_DEST:-/Applications}"

cd "$PROJECT_DIR"

if [[ -n "$(git status --porcelain)" ]]; then
    echo "ERROR: Working tree is dirty. Commit or stash before releasing." >&2
    git status --short >&2
    exit 1
fi

TAG=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null | sed 's/^v//' || echo "")
COMMIT=$(git rev-parse --short HEAD)
if [[ -z "$TAG" ]]; then
    echo "ERROR: No v* git tag found. Create one first, e.g. git tag v0.2.0" >&2
    exit 1
fi
echo "==> Releasing $TAG (commit $COMMIT)"

echo "==> Regenerating project (xcodegen)"
xcodegen generate

echo "==> Building Release ($APP_NAME)"
xcodebuild \
    -project PiChat.xcodeproj \
    -scheme "$APP_NAME" \
    -configuration Release \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED" \
    build

APP="$DERIVED/Build/Products/Release/$APP_NAME.app"

echo "==> Verifying bundle"
plutil -lint "$APP/Contents/Info.plist"
if [ ! -x "$APP/Contents/MacOS/$APP_NAME" ]; then
    echo "ERROR: bundle has no executable — refusing to install." >&2
    exit 1
fi
codesign --verify --strict "$APP"
"$PROJECT_DIR/Scripts/check_version.sh" "$APP"

echo "==> Installing to $DEST"
osascript -e "tell application \"$APP_NAME\" to quit" >/dev/null 2>&1 || true
osascript -e "tell application \"PiChatApp\" to quit" >/dev/null 2>&1 || true
sleep 1
rm -rf "$DEST/$APP_NAME.app"
rm -rf "$DEST/PiChatApp.app" # legacy name (pre-rename)
cp -R "$APP" "$DEST/"

echo "==> Launching"
open "$DEST/$APP_NAME.app"
sleep 3
if pgrep -xq "$APP_NAME"; then
    echo "OK: installed and running — $DEST/$APP_NAME.app"
else
    echo "WARNING: installed but process not detected after launch." >&2
    exit 1
fi
