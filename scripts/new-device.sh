#!/usr/bin/env bash
# Makes a write-only key for one device, stores only its hash, and puts the key
# on the clipboard. The key is never printed, logged or written to a file.
#
# Run it in your own Terminal tab, never through Claude:
#
#   scripts/new-device.sh make iphone-17-pro remote   makes a key; paste it into DOS Config
#   scripts/new-device.sh revoke iphone-17-pro remote stops that key for good
#   scripts/new-device.sh list remote                 shows devices and their state
#
# With the same Apple Account on the Mac and the iPhone, Universal Clipboard
# carries the key across: copy here, paste there. The clipboard is cleared
# after 10 minutes. Names are lower-case letters, digits and dashes.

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
    command -v pbcopy >/dev/null || fail "pbcopy is missing; this script is for the Mac."
    [[ "$(sql "select count(*) as n from ops.device where name = '$NAME' and revoked_at is null" | grep -c '"n": 0')" == 1 ]] \
      || fail "'$NAME' already has an active key. Revoke it first if the phone was lost or replaced."

    KEY="$(openssl rand -base64 48 | tr -d '\n=' | tr '+/' '-_')"
    HASH="$(printf '%s' "$KEY" | openssl dgst -sha256 -r | cut -d' ' -f1)"
    SOURCE="iphone"; [[ "$NAME" == mac* ]] && SOURCE="mac"

    STORED="$(sql "insert into ops.device (name, source, key_hash) values ('$NAME', '$SOURCE', '$HASH') returning name")" || true
    [[ "$STORED" == *"\"name\": \"$NAME\""* ]] || fail "The device could not be stored. Nothing was copied. The database said: $(tail -n 1 <<<"$STORED")"
    printf '%s' "$KEY" | pbcopy
    KEY=""
    # Clear the clipboard after 10 minutes, if it still holds the key.
    ( sleep 600; [[ "$(pbpaste | openssl dgst -sha256 -r | cut -d' ' -f1)" == "$HASH" ]] && printf '' | pbcopy ) >/dev/null 2>&1 &
    disown
    echo "The key for '$NAME' is on the clipboard for 10 minutes. It is not shown anywhere."
    echo "On the iPhone: open DOS Config, tap the key field, and paste."
    ;;
  revoke)
    [[ -n "$NAME" ]] || fail "Give the device name to revoke."
    sql "update ops.device set revoked_at = now() where name = '$NAME' and revoked_at is null" >/dev/null
    echo "Any active key for '$NAME' is now refused."
    ;;
  *) fail "Say make, revoke or list." ;;
esac
