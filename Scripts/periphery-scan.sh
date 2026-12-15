#!/usr/bin/env bash
set -euo pipefail

SKIP_BUILD=false
if [[ "${1:-}" == "--skip-build" ]]; then
  SKIP_BUILD=true
fi

if [[ "$SKIP_BUILD" == "false" ]]; then
  xcodebuild build -project PiChat.xcodeproj -scheme PiChatApp -destination 'platform=macOS' -quiet
fi

DATA_STORE=$(
  ls -td \
    /Volumes/EnvoyUltra/vds/Library/Developer/Xcode/DerivedData/PiChat-*/Index.noindex/DataStore \
    "$HOME"/Library/Developer/Xcode/DerivedData/PiChat-*/Index.noindex/DataStore \
    2>/dev/null | head -n 1 || true
)

if [[ -z "$DATA_STORE" ]]; then
  echo "error: Could not locate DerivedData Index.noindex/DataStore for PiChat" >&2
  exit 1
fi

TMP_CONFIG=$(mktemp /tmp/pichat-periphery.XXXXXX.yml)
trap 'rm -f "$TMP_CONFIG"' EXIT

cat > "$TMP_CONFIG" <<'EOF'
retain_public: false
retain_codable_properties: true
disable_redundant_public_analysis: true
report_exclude:
  - "**/PiChatTests/**"
  - "**/PiChatIntegrationTests/**"
  - "**/PiChatUITests/**"
EOF

periphery scan \
  --disable-update-check \
  --config "$TMP_CONFIG" \
  --skip-build \
  --index-store-path "$DATA_STORE"
