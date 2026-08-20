#!/usr/bin/env bash
set -euo pipefail

TOVIEW_SCRIPT_DIRECTORY="$(
  CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd
)"
# shellcheck source=Platforms/ChromeExtension/Installer/chrome_host_common.sh
source "$TOVIEW_SCRIPT_DIRECTORY/chrome_host_common.sh"

TOVIEW_APP_BUNDLE="$TOVIEW_CHROME_DEFAULT_APP_BUNDLE"
TOVIEW_EXTENSION_DIRECTORY=""
TOVIEW_STATUS=0

usage() {
  printf '%s\n' \
    "usage: $0 [--app-bundle ABSOLUTE_PATH]" \
    "          [--extension-dir ABSOLUTE_PATH]"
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

report_ok() {
  printf 'ok: %s\n' "$*"
}

report_failure() {
  printf 'missing/mismatch: %s\n' "$*" >&2
  TOVIEW_STATUS=1
}

toview_chrome_require_macos

if toview_chrome_validate_helper "$TOVIEW_APP_BUNDLE"; then
  report_ok "host executable is bundled and executable"
else
  report_failure \
    "$TOVIEW_APP_BUNDLE/$TOVIEW_CHROME_HELPER_RELATIVE_PATH is not ready"
fi

if toview_chrome_validate_extension "$TOVIEW_EXTENSION_DIRECTORY"; then
  report_ok "unpacked extension has fixed ID $TOVIEW_CHROME_EXTENSION_ID"
else
  report_failure "unpacked extension is not ready for the fixed Chrome ID"
fi

TOVIEW_REGISTRY_MANIFEST="$(toview_chrome_registry_manifest)"
TOVIEW_EXPECTED_HELPER="$(toview_chrome_helper_path "$TOVIEW_APP_BUNDLE")"

if [[ ! -f "$TOVIEW_REGISTRY_MANIFEST" \
  || -L "$TOVIEW_REGISTRY_MANIFEST" ]]; then
  report_failure "host manifest is not registered at $TOVIEW_REGISTRY_MANIFEST"
else
  if /usr/bin/plutil -convert json -o /dev/null -- \
    "$TOVIEW_REGISTRY_MANIFEST"; then
    report_ok "registered host manifest is valid JSON"
  else
    report_failure "registered host manifest is invalid JSON"
  fi

  TOVIEW_ACTUAL_NAME="$(
    toview_chrome_extract_manifest_value name "$TOVIEW_REGISTRY_MANIFEST"
  )" || TOVIEW_ACTUAL_NAME=""
  TOVIEW_ACTUAL_TYPE="$(
    toview_chrome_extract_manifest_value type "$TOVIEW_REGISTRY_MANIFEST"
  )" || TOVIEW_ACTUAL_TYPE=""
  TOVIEW_ACTUAL_PATH="$(
    toview_chrome_extract_manifest_value path "$TOVIEW_REGISTRY_MANIFEST"
  )" || TOVIEW_ACTUAL_PATH=""
  TOVIEW_ORIGIN_COUNT="$(
    toview_chrome_extract_manifest_value \
      allowed_origins "$TOVIEW_REGISTRY_MANIFEST"
  )" || TOVIEW_ORIGIN_COUNT=""
  TOVIEW_ACTUAL_ORIGIN="$(
    toview_chrome_extract_manifest_value \
      allowed_origins.0 "$TOVIEW_REGISTRY_MANIFEST"
  )" || TOVIEW_ACTUAL_ORIGIN=""

  if [[ "$TOVIEW_ACTUAL_NAME" == "$TOVIEW_CHROME_HOST_NAME" ]]; then
    report_ok "host name is $TOVIEW_CHROME_HOST_NAME"
  else
    report_failure "host name is '$TOVIEW_ACTUAL_NAME'"
  fi
  if [[ "$TOVIEW_ACTUAL_TYPE" == "stdio" ]]; then
    report_ok "host transport type is stdio"
  else
    report_failure "host transport type is '$TOVIEW_ACTUAL_TYPE'"
  fi
  if [[ "$TOVIEW_ACTUAL_PATH" == "$TOVIEW_EXPECTED_HELPER" ]]; then
    report_ok "host path is the expected absolute app helper path"
  else
    report_failure "host path is '$TOVIEW_ACTUAL_PATH'"
  fi
  if [[ "$TOVIEW_ORIGIN_COUNT" == "1" \
    && "$TOVIEW_ACTUAL_ORIGIN" == "$TOVIEW_CHROME_ALLOWED_ORIGIN" ]]; then
    report_ok "allowed_origins contains only the fixed toView extension"
  else
    report_failure \
      "allowed_origins must contain only $TOVIEW_CHROME_ALLOWED_ORIGIN"
  fi
fi

if [[ -d "/Applications/Google Chrome.app" ]]; then
  report_ok "Google Chrome is installed in /Applications"
else
  printf '%s\n' \
    "info: Google Chrome was not found at /Applications/Google Chrome.app"
fi

if ((TOVIEW_STATUS == 0)); then
  printf 'Chrome Native Messaging registration is ready.\n'
else
  printf 'Chrome Native Messaging registration is incomplete.\n' >&2
fi
exit "$TOVIEW_STATUS"
