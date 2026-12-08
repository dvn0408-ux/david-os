#!/usr/bin/env bash
# Stops any script from touching a Supabase project other than David OS.
#
# Usage:   scripts/guard-project.sh            checks the linked project
#          scripts/guard-project.sh <ref>      also checks a ref a command is about to use
# Exit 0 = safe to continue. Any other exit = stop.
#
# VERIFY once after `supabase link`: that the CLI still records the linked
# project in supabase/.temp/project-ref. If it has moved, update LINKED_FILE.

set -euo pipefail

FORBIDDEN_REFS=(
  "fzlxqlwhjrqdgvruakug"   # trading-platform
  "fpjwgmygthufjqtlpldw"   # finance-os
)

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT/.env"
LINKED_FILE="$ROOT/supabase/.temp/project-ref"

fail() { echo "GUARD STOP: $1" >&2; exit 1; }

[[ -f "$ENV_FILE" ]] || fail ".env not found. Copy .env.example to .env and set DAVID_OS_PROJECT_REF."

EXPECTED="$(grep -E '^DAVID_OS_PROJECT_REF=' "$ENV_FILE" | head -n 1 | cut -d= -f2- | tr -d "\"' \r")"
[[ -n "$EXPECTED" ]] || fail "DAVID_OS_PROJECT_REF is empty in .env."

check_ref() {
  local ref="$1" where="$2"
  for bad in "${FORBIDDEN_REFS[@]}"; do
    [[ "$ref" != "$bad" ]] || fail "$where points at a forbidden project ($ref). This repository must never touch it."
  done
  [[ "$ref" == "$EXPECTED" ]] || fail "$where is '$ref' but this repository is only allowed to touch '$EXPECTED'."
}

check_ref "$EXPECTED" "DAVID_OS_PROJECT_REF"

if [[ -f "$LINKED_FILE" ]]; then
  LINKED="$(tr -d " \r\n" < "$LINKED_FILE")"
  check_ref "$LINKED" "The linked Supabase project"
else
  fail "No linked project found at supabase/.temp/project-ref. Run 'supabase link --project-ref $EXPECTED' first."
fi

if [[ $# -ge 1 ]]; then
  check_ref "$1" "The ref passed to this command"
fi

echo "guard ok: $EXPECTED"
