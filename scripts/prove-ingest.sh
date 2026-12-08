#!/usr/bin/env bash
# Proves the ingest endpoint end to end with real HTTP requests.
#
#   scripts/prove-ingest.sh local     against the local stack (supabase start + functions serve)
#   scripts/prove-ingest.sh remote    against the David OS project (guard must pass)
#
# It registers a throwaway device, sends requests, checks each reply, and
# revokes the device on exit. The device key lives only in this process's
# memory: it is never printed, logged or written to a file.
#
# Verdicts: PASS, FAIL, or DID_NOT_RUN (a step could not be attempted).
# Local runs make 16 checks, remote runs 14: the two craving checks (the reply
# channel) run only locally, because a craving in the real ledger would reach
# David's phone through the alert rule.
# Remote runs leave exactly five lines of kind test.ping, which every count excludes.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
MODE="${1:-}"
FAILS=0

did_not_run() { echo "DID_NOT_RUN: $1" >&2; exit 2; }

case "$MODE" in
  local)
    URL="http://127.0.0.1:55321/functions/v1/ingest"
    QUERY=(supabase db query --local)
    ;;
  remote)
    scripts/guard-project.sh >/dev/null || did_not_run "the project guard did not pass"
    REF="$(grep -E '^DAVID_OS_PROJECT_REF=' .env | head -n 1 | cut -d= -f2- | tr -d "\"' \r")"
    URL="https://$REF.supabase.co/functions/v1/ingest"
    QUERY=(supabase db query --linked)
    ;;
  *) did_not_run "say 'local' or 'remote'" ;;
esac

command -v curl >/dev/null || did_not_run "curl is missing"
command -v openssl >/dev/null || did_not_run "openssl is missing"

KEY="$(openssl rand -base64 48 | tr -d '\n=' | tr '+/' '-_')"
HASH="$(printf '%s' "$KEY" | openssl dgst -sha256 -r | cut -d' ' -f1)"
NAME="proof-$(date +%s)"

sql() { "${QUERY[@]}" "$1" 2>&1; }

revoke() {
  sql "update ops.device set revoked_at = now() where name = '$NAME' and revoked_at is null" >/dev/null || true
}
cleanup() { revoke; KEY=""; }
trap cleanup EXIT

sql "insert into ops.device (name, source, key_hash) values ('$NAME', 'mac', '$HASH')" >/dev/null \
  || did_not_run "could not register the proof device"

# post <auth header value> <body> : prints "<status> <response body>"
post() {
  curl -sS -m 20 -o - -w '\n%{http_code}' -X POST "$URL" \
    -H "content-type: application/json" -H "authorization: $1" --data-binary "$2" \
    | awk '{ lines[NR] = $0 } END { printf "%s ", lines[NR]; for (i = 1; i < NR; i++) printf "%s", lines[i]; print "" }'
}

check() { # name, actual, expected substrings...
  local name="$1" actual="$2" want; shift 2
  for want in "$@"; do
    if [[ "$actual" != *"$want"* ]]; then
      echo "FAIL  $name"; echo "      wanted: $want"; echo "      got:    $actual"; FAILS=$((FAILS + 1)); return
    fi
  done
  echo "PASS  $name"
}

# Every body is built into a variable first: macOS ships bash 3.2, which
# mis-parses escaped quotes nested inside "$( )".
stamp() { date "$@" +%Y-%m-%dT%H:%M:%S%z | sed -E 's/([+-][0-9]{2})([0-9]{2})$/\1:\2/'; }
NOW="$(stamp)"
EARLIER="$(stamp -v-2H)"

GOOD="$(printf '{"events":[{"kind":"test.ping","occurred_at":"%s","payload":{"note":"prove-ingest %s"}}]}' "$NOW" "$MODE")"
UNKNOWN="$(printf '{"events":[{"kind":"nope","occurred_at":"%s"}]}' "$NOW")"
BROKEN='{"events":['
BIG="$(head -c 300000 /dev/zero | tr '\0' 'x')"
OVERSIZED="$(printf '{"events":[{"kind":"test.ping","occurred_at":"%s","payload":{"note":"%s"}}]}' "$NOW" "$BIG")"
BIG=""
# Offline queue: an event made two hours ago, sent twice in one batch with the same key.
QUEUE="$(printf '{"events":[{"kind":"test.ping","occurred_at":"%s","idem":"%s-q1","payload":{"note":"queued"}},{"kind":"test.ping","occurred_at":"%s","idem":"%s-q1","payload":{"note":"queued"}}]}' "$EARLIER" "$NAME" "$EARLIER" "$NAME")"
LATER="$(printf '{"events":[{"kind":"test.ping","occurred_at":"%s","idem":"%s-after-revoke"}]}' "$NOW" "$NAME")"
# The phone's queue file as it is: one event a line, a blank line, a trailing newline.
LINES_BODY="$(printf '{"kind":"test.ping","occurred_at":"%s","idem":"%s-l1","payload":{"note":"line 1"}}\n\n{"kind":"test.ping","occurred_at":"%s","idem":"%s-l2","payload":{"note":"line 2"}}\n' "$EARLIER" "$NAME" "$NOW" "$NAME")"
SINGLE="$(printf '{"kind":"test.ping","occurred_at":"%s","idem":"%s-single","payload":{"note":"one event, no envelope"}}' "$NOW" "$NAME")"
WRONG_KEY="Bearer $(openssl rand -hex 24)"

R="$(post "" "$GOOD")";               check "no key is refused"             "$R" "401 "
R="$(post "$WRONG_KEY" "$GOOD")";     check "a wrong key is refused"        "$R" "401 "
R="$(post "Bearer $KEY" "$GOOD")";    check "a real event is accepted"      "$R" '200 ' '"accepted":1'
R="$(post "Bearer $KEY" "$GOOD")";    check "a retry is a duplicate"        "$R" '200 ' '"accepted":0' '"duplicates":1'
R="$(post "Bearer $KEY" "$UNKNOWN")"; check "an unknown kind is rejected"   "$R" '200 ' '"reason":"unknown_kind"'
R="$(post "Bearer $KEY" "$BROKEN")";  check "broken JSON is refused"        "$R" "400 "
R="$(curl -sS -m 20 -o /dev/null -w '%{http_code}' "$URL")"; check "GET is refused" "$R" "405"
R="$(post "Bearer $KEY" "$OVERSIZED")"; OVERSIZED=""; check "a body over 256 KB is refused" "$R" "413 "
R="$(post "Bearer $KEY" "$QUEUE")";   check "a queued batch lands once"     "$R" '200 ' '"accepted":1' '"duplicates":1' "\"settled\":[\"$NAME-q1\",\"$NAME-q1\"]"
R="$(post "Bearer $KEY" "$LINES_BODY")"; check "a queue file, one event a line, lands" "$R" '200 ' '"accepted":2'
R="$(post "Bearer $KEY" "$SINGLE")";  check "one event without an envelope lands" "$R" '200 ' '"accepted":1'

LINES="$(sql "select count(*) as n, bool_and(occurred_at <= received_at) as true_times from ledger.event e join ops.device d on d.id = e.device_id where d.name = '$NAME'" | tr -d ' \n')"
check "five lines are in the ledger" "$LINES" '"n":5'
check "late events keep true times"  "$LINES" '"true_times":true'

# The reply channel, local only. A craving stamped now gets its card; one from
# five minutes ago gets nothing. These run after the count, which they would change.
if [[ "$MODE" == "local" ]]; then
  FRESH="$(stamp)"
  CRAVING_NOW="$(printf '{"kind":"craving.logged","occurred_at":"%s","idem":"%s-c1","payload":{"need":"calm","intensity":3}}' "$FRESH" "$NAME")"
  CRAVING_OLD="$(printf '{"kind":"craving.logged","occurred_at":"%s","idem":"%s-c2","payload":{"need":"calm","intensity":3}}' "$(stamp -v-5M)" "$NAME")"
  R="$(post "Bearer $KEY" "$CRAVING_NOW")"; check "a fresh craving gets its reply"        "$R" '200 ' '"title":"Remember your potential. God's watching."'
  R="$(post "Bearer $KEY" "$CRAVING_OLD")"; check "a five-minute-old craving gets no reply" "$R" '200 ' '"show":null'
fi

revoke
R="$(post "Bearer $KEY" "$LATER")";   check "a revoked key is refused"      "$R" "401 "

echo
if [[ "$FAILS" -eq 0 ]]; then echo "VERDICT: PASS ($MODE)"; else echo "VERDICT: FAIL ($FAILS failed, $MODE)"; exit 1; fi
