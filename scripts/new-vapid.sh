#!/usr/bin/env bash
# Makes the key pair that signs push alerts (VAPID), stores both halves as
# Supabase function secrets, and prints only the public half. The private key
# exists only in this process's memory: never printed, logged or written to a file.
#
#   scripts/new-vapid.sh            makes the pair, refuses if one already exists
#   scripts/new-vapid.sh --rotate   replaces it. Every phone must then turn alerts on again.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
fail() { echo "STOPPED: $1" >&2; exit 1; }

scripts/guard-project.sh >/dev/null
REF="$(grep -E '^DAVID_OS_PROJECT_REF=' .env | head -n 1 | cut -d= -f2- | tr -d "\"' \r")"
for tool in openssl xxd base64; do command -v "$tool" >/dev/null || fail "$tool is missing"; done

if [[ "${1:-}" != "--rotate" ]] && supabase secrets list --project-ref "$REF" 2>/dev/null | grep -q "VAPID_PUBLIC_KEY"; then
  fail "A push key pair already exists. Run with --rotate only if you mean to replace it."
fi

b64url() { xxd -r -p | base64 | tr '+/' '-_' | tr -d '=\n'; }

PEM="$(openssl ecparam -genkey -name prime256v1 -noout)"
TXT="$(printf '%s\n' "$PEM" | openssl ec -text -noout 2>/dev/null)"
PEM=""
PRIV_HEX="$(printf '%s\n' "$TXT" | awk '/^priv:/{f=1;next} /^pub:/{f=0} f' | tr -d ' :\n')"
PUB_HEX="$(printf '%s\n' "$TXT" | awk '/^pub:/{f=1;next} /^ASN1 OID/{f=0} f' | tr -d ' :\n')"
TXT=""
PRIV_HEX="${PRIV_HEX: -64}"           # the 32-byte scalar; drops a leading 00
PRIV="$(printf '%s' "$PRIV_HEX" | b64url)"
PUB="$(printf '%s' "$PUB_HEX" | b64url)"
PRIV_HEX=""
[[ ${#PUB} -eq 87 && ${#PRIV} -eq 43 ]] || { PRIV=""; fail "the generated keys have the wrong size; nothing was stored"; }

supabase secrets set --project-ref "$REF" --env-file <(printf "VAPID_PRIVATE_KEY='%s'\nVAPID_PUBLIC_KEY='%s'\nVAPID_SUBJECT='%s'\n" "$PRIV" "$PUB" "https://david-os-five.vercel.app") >/dev/null
PRIV=""

supabase secrets list --project-ref "$REF" 2>/dev/null | grep -q "VAPID_PRIVATE_KEY" \
  || fail "Supabase did not list the keys after storing them"
echo "Stored the push keys in Supabase. Public key (not secret): $PUB"
