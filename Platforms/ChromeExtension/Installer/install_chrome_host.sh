#!/usr/bin/env bash
set -euo pipefail

TOVIEW_SCRIPT_DIRECTORY="$(
  CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd
)"
# shellcheck source=Platforms/ChromeExtension/Installer/chrome_host_common.sh
source "$TOVIEW_SCRIPT_DIRECTORY/chrome_host_common.sh"

TOVIEW_APP_BUNDLE="$TOVIEW_CHROME_DEFAULT_APP_BUNDLE"
TOVIEW_EXTENSION_DIRECTORY=""
TOVIEW_DRY_RUN=0

usage() {
  printf '%s\n' \
    "usage: $0 [--app-bundle ABSOLUTE_PATH]" \
    "          [--extension-dir ABSOLUTE_PATH] [--dry-run]"
}

while (($# > 0)); do
  case "$1" in
    --app-bundle)
      if (($# < 2)); then
        usage >&2
        exit 2
      fi
      TOVIEW_APP_BUNDLE="$2"
      shift 2
      ;;
    --extension-dir)
      if (($# < 2)); then
        usage >&2
        exit 2
      fi
      TOVIEW_EXTENSION_DIRECTORY="$2"
      shift 2
      ;;
    --dry-run)
      TOVIEW_DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

if [[ -z "$TOVIEW_EXTENSION_DIRECTORY" ]]; then
  TOVIEW_EXTENSION_DIRECTORY="$(
    toview_chrome_default_extension_directory "$TOVIEW_SCRIPT_DIRECTORY"
  )"
fi

toview_chrome_require_macos
toview_chrome_validate_helper "$TOVIEW_APP_BUNDLE"
toview_chrome_validate_extension "$TOVIEW_EXTENSION_DIRECTORY"

TOVIEW_HELPER_PATH="$(toview_chrome_helper_path "$TOVIEW_APP_BUNDLE")"
TOVIEW_REGISTRY_DIRECTORY="$(toview_chrome_registry_directory)"
TOVIEW_REGISTRY_MANIFEST="$(toview_chrome_registry_manifest)"

if ((TOVIEW_DRY_RUN == 1)); then
  printf 'Would register %s at:\n  %s\n' \
    "$TOVIEW_CHROME_HOST_NAME" "$TOVIEW_REGISTRY_MANIFEST"
  printf 'Host executable:\n  %s\n' "$TOVIEW_HELPER_PATH"
  printf 'Allowed extension origin:\n  %s\n' "$TOVIEW_CHROME_ALLOWED_ORIGIN"
  exit 0
fi

if [[ -L "$TOVIEW_REGISTRY_DIRECTORY" ]]; then
  toview_chrome_error \
    "Refusing to write through a symlinked registry directory: $TOVIEW_REGISTRY_DIRECTORY"
  exit 1
fi
/bin/mkdir -p -- "$TOVIEW_REGISTRY_DIRECTORY"

if [[ -L "$TOVIEW_REGISTRY_MANIFEST" ]]; then
  toview_chrome_error \
    "Refusing to replace a symlinked host manifest: $TOVIEW_REGISTRY_MANIFEST"
  exit 1
fi
if [[ -e "$TOVIEW_REGISTRY_MANIFEST" && ! -f "$TOVIEW_REGISTRY_MANIFEST" ]]; then
  toview_chrome_error \
    "Host manifest path is not a regular file: $TOVIEW_REGISTRY_MANIFEST"
  exit 1
fi

TOVIEW_TEMP_DIRECTORY="$(
  /usr/bin/mktemp -d "$TOVIEW_REGISTRY_DIRECTORY/.toview-install.XXXXXX"
)"
TOVIEW_TEMP_PLIST="$TOVIEW_TEMP_DIRECTORY/host.plist"
TOVIEW_TEMP_JSON="$TOVIEW_TEMP_DIRECTORY/$TOVIEW_CHROME_HOST_NAME.json"

cleanup() {
  /bin/rm -f -- "$TOVIEW_TEMP_PLIST" "$TOVIEW_TEMP_JSON"
  /bin/rmdir -- "$TOVIEW_TEMP_DIRECTORY" 2>/dev/null || true
}
trap cleanup EXIT

/usr/bin/plutil -create xml1 "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -insert name -string \
  "$TOVIEW_CHROME_HOST_NAME" "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -insert description -string \
  "toView Chrome Native Messaging Host" "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -insert path -string \
  "$TOVIEW_HELPER_PATH" "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -insert type -string stdio "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -insert allowed_origins -array "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -insert allowed_origins.0 -string \
  "$TOVIEW_CHROME_ALLOWED_ORIGIN" "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -convert json -r -o \
  "$TOVIEW_TEMP_JSON" "$TOVIEW_TEMP_PLIST"
/usr/bin/plutil -convert json -o /dev/null -- "$TOVIEW_TEMP_JSON"
/bin/chmod 0644 "$TOVIEW_TEMP_JSON"

if [[ -f "$TOVIEW_REGISTRY_MANIFEST" ]] \
  && /usr/bin/cmp -s "$TOVIEW_TEMP_JSON" "$TOVIEW_REGISTRY_MANIFEST"; then
  printf 'Chrome Native Messaging host is already registered correctly.\n'
  exit 0
fi

/bin/mv -f -- "$TOVIEW_TEMP_JSON" "$TOVIEW_REGISTRY_MANIFEST"
printf 'Registered Chrome Native Messaging host at:\n  %s\n' \
  "$TOVIEW_REGISTRY_MANIFEST"
printf 'Load this trusted unpacked extension manually in chrome://extensions:\n  %s\n' \
  "$TOVIEW_EXTENSION_DIRECTORY"
printf 'Expected extension ID: %s\n' "$TOVIEW_CHROME_EXTENSION_ID"
printf 'No Chrome profile or policy file was modified.\n'
