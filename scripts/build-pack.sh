#!/usr/bin/env bash
# Builds and signs the shortcuts that carry no secret, then opens each so the
# Mac's Shortcuts app adds it. With the same Apple Account on both devices the
# library syncs to the iPhone. A copy of each signed file also goes to
# iCloud Drive > David OS, so the Files app on the phone can open them if the
# library has not synced yet.
#
#   scripts/build-pack.sh                      every shortcut not yet in the library
#   scripts/build-pack.sh "DOS Craving"        only the named ones (delete their tiles first, RUNBOOK 4.3)
#   scripts/build-pack.sh --quiet [names]      build and sign, do not open
#
# A shortcut already in the library is skipped unless named, because adding
# it again makes a second copy. DOS Config is built by scripts/new-device.sh,
# because it carries the key.

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
command -v shortcuts >/dev/null || { echo "STOPPED: the shortcuts tool is missing; this script is for the Mac." >&2; exit 1; }

ALL=("DOS Log" "DOS Flush" "DOS Ping" "DOS Craving" "DOS Docked" "DOS Undocked")
QUIET=0
NAMES=()
for ARG in "$@"; do
  if [[ "$ARG" == "--quiet" ]]; then QUIET=1; else NAMES+=("$ARG"); fi
done

if [[ ${#NAMES[@]} -eq 0 ]]; then
  INSTALLED="$(shortcuts list 2>/dev/null || true)"
  SKIPPED=()
  for NAME in "${ALL[@]}"; do
    if printf '%s\n' "$INSTALLED" | grep -qx -- "$NAME"; then SKIPPED+=("$NAME"); else NAMES+=("$NAME"); fi
  done
  if [[ ${#SKIPPED[@]} -gt 0 ]]; then
    echo "already in the library, not reopened: ${SKIPPED[*]}"
    echo "to rebuild one, delete its tile in Shortcuts first, then: scripts/build-pack.sh \"<name>\""
  fi
fi
if [[ ${#NAMES[@]} -eq 0 ]]; then echo "nothing to add"; exit 0; fi

mkdir -p phone/build/signed
python3 phone/make.py pack >/dev/null
for NAME in "${NAMES[@]}"; do
  rm -f "phone/build/signed/$NAME.shortcut"
  shortcuts sign --mode anyone --input "$ROOT/phone/build/$NAME.shortcut" --output "$ROOT/phone/build/signed/$NAME.shortcut"
  echo "signed: $NAME"
done

ICLOUD="$HOME/Library/Mobile Documents/com~apple~CloudDocs/David OS"
if [[ -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs" ]]; then
  mkdir -p "$ICLOUD"
  for NAME in "${NAMES[@]}"; do cp "phone/build/signed/$NAME.shortcut" "$ICLOUD/"; done
  echo "copies in iCloud Drive > David OS, for the Files app on the phone"
fi

if [[ "$QUIET" -eq 0 ]]; then
  for NAME in "${NAMES[@]}"; do open "phone/build/signed/$NAME.shortcut"; sleep 1; done
  echo "Added ${#NAMES[@]}: ${NAMES[*]}. If a window asks, click Add Shortcut."
fi
