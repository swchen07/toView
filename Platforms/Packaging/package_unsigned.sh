#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-local}"
APP_NAME="toView"

if [[ ! "$VERSION" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  echo "Version must contain only letters, numbers, dots, underscores, and hyphens." >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROJECT="$ROOT_DIR/Platforms/macOS/toView.xcodeproj"
DERIVED_DATA="$ROOT_DIR/.build/release-xcode"
APP_BUNDLE="$DERIVED_DATA/Build/Products/Release/$APP_NAME.app"
DIST_DIR="$ROOT_DIR/dist"
ARCH_LABEL="universal"
APP_ARCHIVE="$DIST_DIR/$APP_NAME-$VERSION-macOS-$ARCH_LABEL-unsigned.zip"
APP_CHECKSUM="$APP_ARCHIVE.sha256"
CHROME_ARCHIVE="$DIST_DIR/$APP_NAME-$VERSION-Chrome-unpacked.zip"
CHROME_CHECKSUM="$CHROME_ARCHIVE.sha256"

# shellcheck source=Platforms/ChromeExtension/Installer/chrome_host_common.sh
source "$ROOT_DIR/Platforms/ChromeExtension/Installer/chrome_host_common.sh"

for output_path in \
  "$APP_ARCHIVE" \
  "$APP_CHECKSUM" \
  "$CHROME_ARCHIVE" \
  "$CHROME_CHECKSUM"; do
  if [[ -e "$output_path" ]]; then
    echo "Refusing to overwrite existing output: $output_path" >&2
    exit 1
  fi
done

toview_chrome_require_macos
toview_chrome_validate_extension "$ROOT_DIR/Frontend/BrowserExtension"

xcodebuild \
  -quiet \
  -project "$PROJECT" \
  -scheme "$APP_NAME" \
  -configuration Release \
  -destination "generic/platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  ARCHS="arm64 x86_64" \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  ONLY_ACTIVE_ARCH=NO \
  build

toview_chrome_validate_helper "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
mkdir -p "$DIST_DIR"
ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent \
  "$APP_BUNDLE" "$APP_ARCHIVE"
(
  cd "$DIST_DIR"
  shasum -a 256 "${APP_ARCHIVE##*/}" >"${APP_CHECKSUM##*/}"
)

CHROME_STAGE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/toview-chrome-release.XXXXXX")"
CHROME_PAYLOAD="$CHROME_STAGE_ROOT/toView-Chrome"
CHROME_COPY_OPTIONS=(--norsrc --noextattr --noqtn --noacl)

cleanup() {
  if [[ -n "${CHROME_STAGE_ROOT:-}" \
    && -d "$CHROME_STAGE_ROOT" \
    && "$CHROME_STAGE_ROOT" == "${TMPDIR:-/tmp}/toview-chrome-release."* ]]; then
    /bin/rm -R -- "$CHROME_STAGE_ROOT"
  fi
}
trap cleanup EXIT

mkdir -p "$CHROME_PAYLOAD/script"
ditto "${CHROME_COPY_OPTIONS[@]}" \
  "$ROOT_DIR/Frontend/BrowserExtension" "$CHROME_PAYLOAD/WebExtension"
for script_name in \
  chrome_host_common.sh \
  install_chrome_host.sh \
  uninstall_chrome_host.sh \
  check_chrome_host.sh; do
  ditto "${CHROME_COPY_OPTIONS[@]}" \
    "$ROOT_DIR/Platforms/ChromeExtension/Installer/$script_name" \
    "$CHROME_PAYLOAD/script/$script_name"
done
ditto "${CHROME_COPY_OPTIONS[@]}" \
  "$ROOT_DIR/Platforms/ChromeExtension/INSTALL.md" \
  "$CHROME_PAYLOAD/INSTALL.md"

(
  cd "$CHROME_STAGE_ROOT"
  COPYFILE_DISABLE=1 /usr/bin/zip -q -r -X \
    "$CHROME_ARCHIVE" "$(basename "$CHROME_PAYLOAD")"
)
(
  cd "$DIST_DIR"
  shasum -a 256 "${CHROME_ARCHIVE##*/}" >"${CHROME_CHECKSUM##*/}"
)

echo "Created $APP_ARCHIVE"
echo "Created $CHROME_ARCHIVE"
