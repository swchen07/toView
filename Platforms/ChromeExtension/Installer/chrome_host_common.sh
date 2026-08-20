#!/usr/bin/env bash

# Shared constants and validation helpers for the Chrome Native Messaging
# registration scripts. This file is sourced; it is not a user-facing command.

readonly TOVIEW_CHROME_HOST_NAME="com.shawn.toview"
readonly TOVIEW_CHROME_EXTENSION_ID="keomhhohkangagccblehikpibokodglf"
# These two constants are consumed by scripts that source this helper.
# shellcheck disable=SC2034
readonly TOVIEW_CHROME_ALLOWED_ORIGIN="chrome-extension://${TOVIEW_CHROME_EXTENSION_ID}/"
# shellcheck disable=SC2034
readonly TOVIEW_CHROME_DEFAULT_APP_BUNDLE="/Applications/toView.app"
readonly TOVIEW_CHROME_HELPER_RELATIVE_PATH="Contents/Helpers/toViewChromeHost"

toview_chrome_default_extension_directory() {
  local script_directory="$1"
  local release_candidate="$script_directory/../WebExtension"
  local source_candidate="$script_directory/../../../Frontend/BrowserExtension"
  local candidate

  for candidate in "$release_candidate" "$source_candidate"; do
    if [[ -f "$candidate/manifest.json" ]]; then
      (CDPATH='' cd -- "$candidate" && pwd)
      return 0
    fi
  done

  toview_chrome_error \
    "Could not locate WebExtension next to the release scripts or in the source tree."
  return 1
}

toview_chrome_error() {
  printf 'error: %s\n' "$*" >&2
}

toview_chrome_require_macos() {
  if [[ "$(/usr/bin/uname -s)" != "Darwin" ]]; then
    toview_chrome_error "Chrome host registration is supported only on macOS."
    return 1
  fi
}

toview_chrome_require_absolute_path() {
  local candidate_path="$1"
  local description="$2"

  if [[ "$candidate_path" != /* ]]; then
    toview_chrome_error "$description must be an absolute path: $candidate_path"
    return 1
  fi
}

toview_chrome_registry_directory() {
  if [[ -z "${HOME:-}" || "$HOME" != /* ]]; then
    toview_chrome_error "HOME must resolve to an absolute user home directory."
    return 1
  fi

  printf '%s\n' \
    "$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
}

toview_chrome_registry_manifest() {
  local registry_directory
  registry_directory="$(toview_chrome_registry_directory)" || return 1
  printf '%s/%s.json\n' "$registry_directory" "$TOVIEW_CHROME_HOST_NAME"
}

toview_chrome_helper_path() {
  local app_bundle="$1"
  printf '%s/%s\n' "$app_bundle" "$TOVIEW_CHROME_HELPER_RELATIVE_PATH"
}

toview_chrome_extension_id_from_manifest() {
  local extension_manifest="$1"
  local public_key
  local temporary_der
  local digest_prefix
  local derived_id

  public_key="$(
    /usr/bin/plutil -extract key raw -o - -- "$extension_manifest" 2>/dev/null
  )" || {
    toview_chrome_error \
      "$extension_manifest has no Chrome manifest key for a stable extension ID."
    return 1
  }

  temporary_der="$(
    /usr/bin/mktemp "${TMPDIR:-/tmp}/toview-chrome-public-key.XXXXXX"
  )" || return 1

  if ! printf '%s' "$public_key" | /usr/bin/base64 -D >"$temporary_der"; then
    /bin/rm -f -- "$temporary_der"
    toview_chrome_error "The Chrome extension manifest key is not valid Base64."
    return 1
  fi

  digest_prefix="$(
    /usr/bin/shasum -a 256 "$temporary_der" \
      | /usr/bin/awk '{ print substr($1, 1, 32) }'
  )"
  /bin/rm -f -- "$temporary_der"

  derived_id="$(
    printf '%s' "$digest_prefix" \
      | /usr/bin/tr '0123456789abcdef' 'abcdefghijklmnop'
  )"
  printf '%s\n' "$derived_id"
}

toview_chrome_validate_extension() {
  local extension_directory="$1"
  local extension_manifest="$extension_directory/manifest.json"
  local manifest_version
  local permissions_xml
  local derived_id

  toview_chrome_require_absolute_path \
    "$extension_directory" "The unpacked extension directory" || return 1

  if [[ ! -d "$extension_directory" ]]; then
    toview_chrome_error \
      "Unpacked extension directory does not exist: $extension_directory"
    return 1
  fi
  if [[ ! -f "$extension_manifest" ]]; then
    toview_chrome_error "Extension manifest does not exist: $extension_manifest"
    return 1
  fi
  if ! /usr/bin/plutil -convert json -o /dev/null -- \
    "$extension_manifest"; then
    toview_chrome_error "Extension manifest is not valid JSON: $extension_manifest"
    return 1
  fi

  manifest_version="$(
    /usr/bin/plutil -extract manifest_version raw -o - -- "$extension_manifest"
  )" || return 1
  if [[ "$manifest_version" != "3" ]]; then
    toview_chrome_error "Chrome extension must use Manifest V3."
    return 1
  fi

  permissions_xml="$(
    /usr/bin/plutil -extract permissions xml1 -o - -- "$extension_manifest"
  )" || return 1
  if ! printf '%s\n' "$permissions_xml" \
    | /usr/bin/grep -Fq '<string>nativeMessaging</string>'; then
    toview_chrome_error \
      "Chrome extension manifest must request the nativeMessaging permission."
    return 1
  fi

  derived_id="$(
    toview_chrome_extension_id_from_manifest "$extension_manifest"
  )" || return 1
  if [[ "$derived_id" != "$TOVIEW_CHROME_EXTENSION_ID" ]]; then
    toview_chrome_error \
      "Extension ID mismatch: expected $TOVIEW_CHROME_EXTENSION_ID, got $derived_id."
    return 1
  fi
}

toview_chrome_validate_helper() {
  local app_bundle="$1"
  local helper_path

  toview_chrome_require_absolute_path "$app_bundle" "The app bundle" || return 1
  if [[ ! -d "$app_bundle" ]]; then
    toview_chrome_error "App bundle does not exist: $app_bundle"
    return 1
  fi

  helper_path="$(toview_chrome_helper_path "$app_bundle")"
  if [[ ! -f "$helper_path" ]]; then
    toview_chrome_error \
      "Chrome Native Messaging host is not bundled at $helper_path"
    return 1
  fi
  if [[ ! -x "$helper_path" ]]; then
    toview_chrome_error "Chrome Native Messaging host is not executable: $helper_path"
    return 1
  fi
}

toview_chrome_extract_manifest_value() {
  local key_path="$1"
  local manifest_path="$2"
  /usr/bin/plutil -extract "$key_path" raw -o - -- "$manifest_path" 2>/dev/null
}
