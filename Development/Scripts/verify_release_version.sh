#!/usr/bin/env bash
set -euo pipefail

TAG_NAME="${1:-}"
if [[ -z "$TAG_NAME" ]]; then
  echo "Usage: $0 <git-tag>" >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROJECT="$ROOT_DIR/Platforms/macOS/toView.xcodeproj"

MARKETING_VERSION="$({
  xcodebuild \
    -project "$PROJECT" \
    -scheme toView \
    -configuration Release \
    -derivedDataPath "$ROOT_DIR/.build/release-version-check" \
    CODE_SIGNING_ALLOWED=NO \
    -showBuildSettings 2>/dev/null
} | awk '$1 == "MARKETING_VERSION" && $2 == "=" { print $3; exit }')"

if [[ -z "$MARKETING_VERSION" ]]; then
  echo "Unable to resolve MARKETING_VERSION from the Xcode project." >&2
  exit 1
fi

ESCAPED_VERSION="${MARKETING_VERSION//./\\.}"
if [[ "$TAG_NAME" != "v$MARKETING_VERSION" \
  && ! "$TAG_NAME" =~ ^v${ESCAPED_VERSION}-[0-9A-Za-z][0-9A-Za-z._-]*$ ]]; then
  echo "Release tag $TAG_NAME does not match App version $MARKETING_VERSION." >&2
  echo "Use v$MARKETING_VERSION or v$MARKETING_VERSION-<channel>." >&2
  exit 1
fi

MANIFEST_VERSION="$(jq -r '.version // empty' "$ROOT_DIR/Frontend/BrowserExtension/manifest.json")"
if [[ "$MANIFEST_VERSION" != "$MARKETING_VERSION" ]]; then
  echo "Browser extension version $MANIFEST_VERSION does not match App version $MARKETING_VERSION." >&2
  exit 1
fi

echo "Release tag, App version, and browser extension version all match $MARKETING_VERSION."
