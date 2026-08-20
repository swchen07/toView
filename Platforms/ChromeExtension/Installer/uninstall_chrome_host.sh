#!/usr/bin/env bash
set -euo pipefail

TOVIEW_SCRIPT_DIRECTORY="$(
  CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd
)"
# shellcheck source=Platforms/ChromeExtension/Installer/chrome_host_common.sh
source "$TOVIEW_SCRIPT_DIRECTORY/chrome_host_common.sh"

TOVIEW_DRY_RUN=0

usage() {
  printf 'usage: %s [--dry-run]\n' "$0"
}

while (($# > 0)); do
  case "$1" in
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

toview_chrome_require_macos
TOVIEW_REGISTRY_MANIFEST="$(toview_chrome_registry_manifest)"

if [[ ! -e "$TOVIEW_REGISTRY_MANIFEST" \
  && ! -L "$TOVIEW_REGISTRY_MANIFEST" ]]; then
  printf 'Chrome Native Messaging host is already unregistered.\n'
  exit 0
fi

if [[ -L "$TOVIEW_REGISTRY_MANIFEST" ]]; then
  toview_chrome_error \
    "Refusing to remove a symlinked host manifest: $TOVIEW_REGISTRY_MANIFEST"
  exit 1
fi
if [[ ! -f "$TOVIEW_REGISTRY_MANIFEST" ]]; then
  toview_chrome_error \
    "Host manifest path is not a regular file: $TOVIEW_REGISTRY_MANIFEST"
  exit 1
fi

TOVIEW_REGISTERED_NAME="$(
  toview_chrome_extract_manifest_value name "$TOVIEW_REGISTRY_MANIFEST"
)" || {
  toview_chrome_error "Refusing to remove an unreadable host manifest."
  exit 1
}
if [[ "$TOVIEW_REGISTERED_NAME" != "$TOVIEW_CHROME_HOST_NAME" ]]; then
  toview_chrome_error \
    "Refusing to remove a manifest owned by $TOVIEW_REGISTERED_NAME."
  exit 1
fi

if ((TOVIEW_DRY_RUN == 1)); then
  printf 'Would remove only:\n  %s\n' "$TOVIEW_REGISTRY_MANIFEST"
  exit 0
fi

/bin/rm -f -- "$TOVIEW_REGISTRY_MANIFEST"
printf 'Removed Chrome Native Messaging registration:\n  %s\n' \
  "$TOVIEW_REGISTRY_MANIFEST"
printf '%s\n' \
  "The unpacked extension, Chrome profiles, toView.app, and local library were not changed."
