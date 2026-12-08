#!/usr/bin/env bash
# Makes a write-only key for one device, stores only its hash, and builds the
# DOS Config shortcut with the key inside. The key is never printed, logged or
# put on the clipboard: it goes from this script straight into the signed
# shortcut file under phone/build/signed/, which git ignores.
#
# Run it in your own Terminal tab, never through Claude:
#
#   scripts/new-device.sh make iphone-17-pro remote   makes a key and opens DOS Config to add
#   scripts/new-device.sh revoke iphone-17-pro remote stops that key for good
#   scripts/new-device.sh list remote                 shows devices and their state
#
# With the same Apple Account on the Mac and the iPhone, the Shortcuts library
# syncs, so DOS Config added on the Mac appears on the phone within a minute.
# Names are lower-case letters, digits and dashes.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
ACTION="${1:-}"
NAME="${2:-}"
MODE="${3:-remote}"
[[ "$ACTION" == "list" ]] && MODE="${2:-remote}"

fail() { echo "STOPPED: $1" >&2; exit 1; }

case "$MODE" in
  local)  QUERY=(supabase db query --local) ;;
  remote) scripts/guard-project.sh >/dev/null; QUERY=(supabase db query --linked) ;;
  *) fail "The last argument must be 'local' or 'remote'." ;;
esac

sql() { "${QUERY[@]}" "$1" 2>&1; }

case "$ACTION" in
  list)
    sql "select name, source, to_char(created_at at time zone 'Australia/Brisbane', 'DD Mon YYYY HH24:MI') as made,
                case when revoked_at is null then 'active' else 'revoked' end as state
           from ops.device order by created_at" | grep -E '"(name|source|made|state)"' | paste - - - - | tr -d '" ,' | column -t
    ;;
  make)
    [[ "$NAME" =~ ^[a-z0-9][a-z0-9-]{1,40}$ ]] || fail "Give a name like iphone-17-pro."
    command -v shortcuts >/dev/null || fail "The shortcuts tool is missing; this script is for the Mac."
    case "$MODE" in
      local)  ENDPOINT="http://127.0.0.1:55321/functions/v1/ingest" ;;
      remote) REF="$(grep '^DAVID_OS_PROJECT_REF=' .env | cut -d= -f2)"; [[ -n "$REF" ]] || fail ".env has no DAVID_OS_PROJECT_REF."
              ENDPOINT="https://$REF.supabase.co/functions/v1/ingest" ;;
    esac
    [[ "$(sql "select count(*) as n from ops.device where name = '$NAME' and revoked_at is null" | grep -c '"n": 0')" == 1 ]] \
      || fail "'$NAME' already has an active key. Revoke it first if the phone was lost or replaced."

    KEY="$(openssl rand -base64 48 | tr -d '\n=' | tr '+/' '-_')"
    HASH="$(printf '%s' "$KEY" | openssl dgst -sha256 -r | cut -d' ' -f1)"
    SOURCE="iphone"; [[ "$NAME" == mac* ]] && SOURCE="mac"

    STORED="$(sql "insert into ops.device (name, source, key_hash) values ('$NAME', '$SOURCE', '$HASH') returning name")" || true
    [[ "$STORED" == *"\"name\": \"$NAME\""* ]] || fail "The device could not be stored. The database said: $(tail -n 1 <<<"$STORED")"
    mkdir -p phone/build/signed
    printf '%s\n' "$KEY" | python3 phone/make.py config --endpoint "$ENDPOINT" --device "$NAME" >/dev/null
    KEY=""
    shortcuts sign --mode anyone --input "phone/build/DOS Config.shortcut" --output "phone/build/signed/DOS Config.shortcut"
    rm -f "phone/build/DOS Config.shortcut"
    echo "The key for '$NAME' is inside phone/build/signed/DOS Config.shortcut and nowhere else."
    if [[ "${4:-}" != "--quiet" ]]; then
      open "phone/build/signed/DOS Config.shortcut"
      echo "Click Add Shortcut in the Shortcuts window. Then on the phone: open Shortcuts and tap DOS Config once."
    fi
    ;;
  revoke)
    [[ -n "$NAME" ]] || fail "Give the device name to revoke."
    sql "update ops.device set revoked_at = now() where name = '$NAME' and revoked_at is null" >/dev/null
    echo "Any active key for '$NAME' is now refused."
    ;;
  *) fail "Say make, revoke or list." ;;
esac
