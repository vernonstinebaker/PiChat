#!/bin/bash
# PiChat UI test runner — runs on current desktop (needs WindowServer)
# Best run overnight or when workspace is idle
# Cron: 0 3 * * * /Volumes/EnvoyUltra/Programming/Swift/PiChat/Scripts/run-ui-tests.sh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
LOG_FILE="$PROJECT_DIR/uitest-results.log"

cd "$PROJECT_DIR"

echo "=== PiChat UI Tests — $(date) ===" | tee "$LOG_FILE"
xcodegen generate

xcodebuild test \
    -project PiChat.xcodeproj \
    -scheme PiChatApp \
    -destination 'platform=macOS' \
    -only-testing PiChatUITests \
    -derivedDataPath /tmp/PiChatDerived \
    2>&1 | tee -a "$LOG_FILE"

echo "Exit code: $?" | tee -a "$LOG_FILE"