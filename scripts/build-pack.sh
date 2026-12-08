#!/usr/bin/env bash
# Builds and signs the shortcuts that carry no secret (DOS Log, DOS Flush,
# DOS Ping), then opens each so the Mac's Shortcuts app offers "Add Shortcut".
# With the same Apple Account on both devices the library syncs to the iPhone.
# A copy of each signed file also goes to iCloud Drive > David OS, so the
# Files app on the phone can open them if the library has not synced yet.
#
#   scripts/build-pack.sh          build, sign, open
#   scripts/build-pack.sh --quiet  build and sign only
#
# DOS Config is built by scripts/new-device.sh, because it carries the key.

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
command -v shortcuts >/dev/null || { echo "STOPPED: the shortcuts tool is missing; this script is for the Mac." >&2; exit 1; }

mkdir -p phone/build/signed
python3 phone/make.py pack >/dev/null
for NAME in "DOS Log" "DOS Flush" "DOS Ping"; do
  shortcuts sign --mode anyone --input "phone/build/$NAME.shortcut" --output "phone/build/signed/$NAME.shortcut"
  echo "signed: $NAME"
done

ICLOUD="$HOME/Library/Mobile Documents/com~apple~CloudDocs/David OS"
if [[ -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs" ]]; then
  mkdir -p "$ICLOUD"
  for NAME in "DOS Log" "DOS Flush" "DOS Ping"; do cp "phone/build/signed/$NAME.shortcut" "$ICLOUD/"; done
  echo "copies in iCloud Drive > David OS, for the Files app on the phone"
fi

if [[ "${1:-}" != "--quiet" ]]; then
  for NAME in "DOS Log" "DOS Flush" "DOS Ping"; do open "phone/build/signed/$NAME.shortcut"; sleep 1; done
  echo "Click Add Shortcut for each of the three windows in Shortcuts."
fi
