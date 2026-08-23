#!/usr/bin/env bash
#
# check_version.sh
#
# Verifies that git tag, commit, and Info.plist version agree.
# Fails if the tree is dirty, no v* tag exists, or the built
# plist version doesn't match the git tag.
#
# Usage: Scripts/check_version.sh [<path-to-app>]
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

DIRTY=$(git -C "$ROOT" status --porcelain 2>/dev/null | head -1)
if [[ -n "$DIRTY" ]]; then
    printf 'FAIL: Working tree is dirty\n' >&2
    git -C "$ROOT" status --short >&2
    exit 1
fi
printf 'OK:   Working tree is clean\n'

TAG=$(git -C "$ROOT" describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null | sed 's/^v//' || echo "")
COMMIT=$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo "")

if [[ -z "$TAG" ]]; then
    printf 'FAIL: No v* git tag found (marketing version is the latest vN.N.N tag)\n' >&2
    exit 1
fi
printf 'OK:   Git tag: %s\n' "$TAG"
printf 'OK:   Git commit: %s\n' "$COMMIT"

APP="${1:-}"
if [[ -n "$APP" && -d "$APP" ]]; then
    PLIST="${APP}/Contents/Info.plist"
    if [[ ! -f "$PLIST" ]]; then
        printf 'FAIL: Info.plist not found at %s\n' "$PLIST" >&2
        exit 1
    fi

    PLIST_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST" 2>/dev/null || echo "")
    PLIST_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST" 2>/dev/null || echo "")

    if [[ "$PLIST_VERSION" != "$TAG" ]]; then
        printf 'FAIL: Plist version (%s) does not match git tag (%s)\n' "$PLIST_VERSION" "$TAG" >&2
        exit 1
    fi
    printf 'OK:   Plist version matches tag: %s\n' "$PLIST_VERSION"

    if [[ "$PLIST_BUILD" != "$COMMIT" ]]; then
        printf 'FAIL: Plist build (%s) does not match commit (%s)\n' "$PLIST_BUILD" "$COMMIT" >&2
        exit 1
    fi
    printf 'OK:   Plist build matches commit: %s\n' "$PLIST_BUILD"

    REPO_PLIST="$ROOT/App/Resources/Info.plist"
    REPO_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$REPO_PLIST" 2>/dev/null || echo "")
    if [[ "$REPO_VERSION" == "1.0" ]]; then
        printf 'OK:   Repo Info.plist preserved (placeholder 1.0)\n'
    else
        printf 'WARN:  Repo Info.plist version is %s (expected 1.0)\n' "$REPO_VERSION" >&2
    fi
fi

printf '\nAll version checks passed.\n'
