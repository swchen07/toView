#!/usr/bin/env bash
set -euo pipefail

if (($# == 0)); then
  echo "usage: $0 ARCHIVE.zip [ARCHIVE.zip ...]" >&2
  exit 2
fi

readonly FORBIDDEN_ENTRY_PATTERN='(^|/)(__MACOSX|Development|Tests|\.github|\.git|\.build|dist)(/|$)|(^|/)Package\.swift$'

for archive in "$@"; do
  if [[ ! -f "$archive" ]]; then
    echo "Archive does not exist: $archive" >&2
    exit 1
  fi

  /usr/bin/unzip -tq "$archive" >/dev/null

  if /usr/bin/unzip -Z1 "$archive" \
    | /usr/bin/grep -Eq "$FORBIDDEN_ENTRY_PATTERN"; then
    echo "Archive contains development or packaging-only files: $archive" >&2
    /usr/bin/unzip -Z1 "$archive" \
      | /usr/bin/grep -E "$FORBIDDEN_ENTRY_PATTERN" >&2
    exit 1
  fi
done

printf 'Verified %d release archive(s).\n' "$#"
