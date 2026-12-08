#!/usr/bin/env bash
# Store a secret so that its value never appears on screen, in a command line,
# in shell history, in a file in this repository, or in Claude's conversation.
#
# Run it in your own Terminal tab (Command-T), never through Claude:
#
#   scripts/set-secret.sh NAME            stores NAME as a Supabase function secret
#   scripts/set-secret.sh NAME vercel     stores NAME as a Vercel production variable
#
# You are asked for the value twice, with hidden typing. Paste it from your
# password manager both times. Allowed names are the ones listed under
# "Secrets, by name only" in .env.example.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAME="${1:-}"
TARGET="${2:-supabase}"

fail() { echo "STOPPED: $1" >&2; exit 1; }

value=""; again=""
trap 'value=""; again=""' EXIT

[[ -n "$NAME" ]] || fail "Give the secret's name, for example: scripts/set-secret.sh POCKETSMITH_DEVELOPER_KEY"

# Only names declared in .env.example, so a typo cannot create a stray secret.
ALLOWED="$(sed -n 's/^#   \([A-Z][A-Z0-9_]*\) .*/\1/p' "$ROOT/.env.example")"
grep -qx "$NAME" <<<"$ALLOWED" || fail "'$NAME' is not a declared secret. Declared: $(tr '\n' ' ' <<<"$ALLOWED")"

case "$TARGET" in
  supabase|vercel) ;;
  *) fail "Target must be 'supabase' or 'vercel', not '$TARGET'." ;;
esac

# Check the destination before asking for the value.
if [[ "$TARGET" == "supabase" ]]; then
  "$ROOT/scripts/guard-project.sh" >/dev/null
  REF="$(grep -E '^DAVID_OS_PROJECT_REF=' "$ROOT/.env" | head -n 1 | cut -d= -f2- | tr -d "\"' \r")"
else
  [[ -f "$ROOT/.vercel/project.json" ]] || fail "This folder is not linked to the David OS Vercel project yet."
  EXPECTED_VERCEL="$(grep -E '^DAVID_OS_VERCEL_PROJECT_ID=' "$ROOT/.env" | head -n 1 | cut -d= -f2- | tr -d "\"' \r")"
  [[ -n "$EXPECTED_VERCEL" ]] || fail "DAVID_OS_VERCEL_PROJECT_ID is empty in .env."
  grep -q "\"projectId\":\"$EXPECTED_VERCEL\"" <(tr -d ' \n' < "$ROOT/.vercel/project.json") \
    || fail "The linked Vercel project is not the David OS project. Nothing was stored."
fi

read -r -s -p "Paste the value for $NAME (hidden, nothing shows): " value; echo
read -r -s -p "Paste it again to confirm (hidden): " again; echo

# Trim spaces and line endings a paste can carry.
value="${value#"${value%%[![:space:]]*}"}"; value="${value%"${value##*[![:space:]]}"}"
again="${again#"${again%%[![:space:]]*}"}"; again="${again%"${again##*[![:space:]]}"}"

[[ -n "$value" ]] || fail "The value was empty. Nothing was stored."
[[ "$value" == "$again" ]] || fail "The two pastes did not match. Nothing was stored."
[[ "$value" != *"'"* ]] || fail "The value contains a single quote, which this script cannot pass safely. Nothing was stored."

if [[ "$TARGET" == "supabase" ]]; then
  # printf is a shell builtin and <( ) is a pipe, so the value is never in any
  # process's arguments and never written to disk.
  supabase secrets set --project-ref "$REF" --env-file <(printf "%s='%s'\n" "$NAME" "$value") >/dev/null
  value=""; again=""
  supabase secrets list --project-ref "$REF" 2>/dev/null | grep -q "$NAME" \
    && echo "Stored $NAME in Supabase. Its value was not shown anywhere." \
    || fail "Supabase did not list $NAME after storing it. Tell Claude Code: stuck: set-secret $NAME"
else
  # VERIFY on first use: the Vercel CLI reads the value from standard input.
  printf '%s' "$value" | (cd "$ROOT" && npx --yes vercel@latest env add "$NAME" production --sensitive >/dev/null)
  value=""; again=""
  echo "Stored $NAME in Vercel (production). Its value was not shown anywhere."
fi
