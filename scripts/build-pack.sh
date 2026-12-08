#!/usr/bin/env bash
# Builds and signs the shortcuts that carry no secret, then opens each so the
# Mac's Shortcuts app adds it. With the same Apple Account on both devices the
# library syncs to the iPhone. A copy of each signed file also goes to
# iCloud Drive > David OS, so the Files app on the phone can open them if the
# library has not synced yet.
#
#   scripts/build-pack.sh                      every shortcut not yet in the library
#   scripts/build-pack.sh "DOS Craving"        only the named ones (delete their tiles first, RUNBOOK 4.3)
#   scripts/build-pack.sh --force "DOS Craving"  named, even if the Mac's library still lists it
#   scripts/build-pack.sh --quiet [names]      build and sign, do not open
#   scripts/build-pack.sh --list               the names the pack holds, and which the library has
#
# A shortcut already in the library is skipped unless named, because adding
# it again makes a second copy. A named one that the Mac's library still lists
# is refused without --force: a deletion made on the phone takes a minute to
# reach the Mac, and opening the file before that makes the second copy.
# DOS Config is built by scripts/new-device.sh, because it carries the key.
# The names come from phone/make.py (`names`), so the two cannot drift.

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
command -v shortcuts >/dev/null || { echo "STOPPED: the shortcuts tool is missing; this script is for the Mac." >&2; exit 1; }

ALL=()
while IFS= read -r LINE; do [[ -n "$LINE" ]] && ALL+=("$LINE"); done < <(python3 phone/make.py names)
QUIET=0
FORCE=0
LIST=0
NAMES=()
for ARG in "$@"; do
  case "$ARG" in
    --quiet) QUIET=1 ;;
    --force) FORCE=1 ;;
    --list) LIST=1 ;;
    *) NAMES+=("$ARG") ;;
  esac
done

INSTALLED="$(shortcuts list 2>/dev/null || true)"
in_library() { printf '%s\n' "$INSTALLED" | grep -qx -- "$1"; }

if [[ "$LIST" -eq 1 ]]; then
  for NAME in "${ALL[@]}"; do
    if in_library "$NAME"; then echo "in the library:  $NAME"; else echo "not yet:         $NAME"; fi
  done
  exit 0
fi

if [[ ${#NAMES[@]} -eq 0 ]]; then
  SKIPPED=()
  for NAME in "${ALL[@]}"; do
    if in_library "$NAME"; then SKIPPED+=("$NAME"); else NAMES+=("$NAME"); fi
  done
  if [[ ${#SKIPPED[@]} -gt 0 ]]; then
    echo "already in the library, not reopened: ${SKIPPED[*]}"
    echo "to rebuild one, delete its tile in Shortcuts first, then: scripts/build-pack.sh \"<name>\""
  fi
else
  for NAME in "${NAMES[@]}"; do
    KNOWN=0
    for N in "${ALL[@]}"; do [[ "$N" == "$NAME" ]] && KNOWN=1; done
    if [[ "$KNOWN" -eq 0 ]]; then echo "STOPPED: no shortcut named \"$NAME\" in the pack. Names: scripts/build-pack.sh --list" >&2; exit 1; fi
    if in_library "$NAME" && [[ "$FORCE" -eq 0 ]]; then
      echo "STOPPED: \"$NAME\" is still in the Mac's library, so adding it now would make a second copy." >&2
      echo "  If you deleted it on the phone, wait a minute for the Mac to follow, then run this again." >&2
      echo "  Or delete its tile on the Mac: Shortcuts, right-click the tile, Delete, Delete." >&2
      echo "  To add it anyway: scripts/build-pack.sh --force \"$NAME\"" >&2
      exit 1
    fi
  done
fi
if [[ ${#NAMES[@]} -eq 0 ]]; then echo "nothing to add"; exit 0; fi

mkdir -p phone/build/signed
python3 phone/make.py pack >/dev/null
for NAME in "${NAMES[@]}"; do
  rm -f "phone/build/signed/$NAME.shortcut"
  # Signing sends the file to Apple and now and then fails with a network error; one retry.
  if ! shortcuts sign --mode anyone --input "$ROOT/phone/build/$NAME.shortcut" --output "$ROOT/phone/build/signed/$NAME.shortcut" 2>/dev/null; then
    shortcuts sign --mode anyone --input "$ROOT/phone/build/$NAME.shortcut" --output "$ROOT/phone/build/signed/$NAME.shortcut"
  fi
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
  # Shortcuts adds most files on its own; give it a moment, then say which arrived.
  MISSING=()
  for NAME in "${NAMES[@]}"; do
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      shortcuts list 2>/dev/null | grep -qx -- "$NAME" && break
      sleep 1
    done
    shortcuts list 2>/dev/null | grep -qx -- "$NAME" || MISSING+=("$NAME")
  done
  if [[ ${#MISSING[@]} -eq 0 ]]; then
    echo "Added ${#NAMES[@]}: ${NAMES[*]}. The phone has them within a minute."
  else
    echo "Added $(( ${#NAMES[@]} - ${#MISSING[@]} )) of ${#NAMES[@]}. Not yet in the library: ${MISSING[*]}"
    echo "Open Shortcuts on the Mac: a window asks for each one; click Add Shortcut. If the screen was locked, run this again."
  fi
fi
