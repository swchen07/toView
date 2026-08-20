#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="toView"
BUNDLE_ID="com.shawn.toview"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT_DIR/Platforms/macOS/toView.xcodeproj"
DERIVED_DATA="$ROOT_DIR/.build/xcode"
APP_BUNDLE="$DERIVED_DATA/Build/Products/Debug/$APP_NAME.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
APP_EXTENSION="$APP_BUNDLE/Contents/PlugIns/toView Extension.appex"
RUN_LOG="$DERIVED_DATA/$APP_NAME-debug.log"
ARCH="$(uname -m)"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

xcodebuild \
  -quiet \
  -project "$PROJECT" \
  -scheme "$APP_NAME" \
  -configuration Debug \
  -destination "platform=macOS,arch=$ARCH" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  build

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Build completed but $APP_BUNDLE was not created." >&2
  exit 1
fi

open_app() {
  # Launching the .app through LaunchServices also registers its embedded
  # Safari extension. macOS can also discover it shortly after a direct launch,
  # so explicitly unregister this Debug copy after the host starts. The
  # installed /Applications/toView.app remains the canonical Safari extension.
  /usr/bin/nohup "$APP_BINARY" >>"$RUN_LOG" 2>&1 &

  sleep 1
  if [[ -d "$APP_EXTENSION" ]]; then
    /usr/bin/pluginkit -r "$APP_EXTENSION" >/dev/null 2>&1 || true
  fi
  if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -u "$APP_BUNDLE" >/dev/null 2>&1 || true
  fi
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    for _ in {1..20}; do
      if pgrep -x "$APP_NAME" >/dev/null; then
        exit 0
      fi
      sleep 0.25
    done
    echo "$APP_NAME did not remain running after launch." >&2
    exit 1
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
