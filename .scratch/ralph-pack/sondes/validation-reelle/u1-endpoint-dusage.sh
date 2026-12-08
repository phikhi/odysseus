#!/usr/bin/env bash
# Validation réelle, unité 1, 08/12/2026. Rejoue, hors du harnais, le corps du test
# « the real usage endpoint answers something this pack can read » (test/budget.bats).
# Hors du harnais parce que `harness__clear_env` vide toutes les clés du `.example`,
# USAGE_TOKEN_CMD compris : le test lancé comme il est documenté saute toujours.
# Même lecteur que le test (`budget__request`, `budget__window`), config = le
# `.example` livré, curl réel. N'imprime jamais le jeton.
#
#   USAGE_TOKEN_CMD='…' bash u1-endpoint-dusage.sh [--raw]
set -uo pipefail
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR
token_cmd="${USAGE_TOKEN_CMD:?USAGE_TOKEN_CMD requis}"
. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
USAGE_TOKEN_CMD="$token_cmd"
body="$(budget__request)"
rc=$?
printf 'rc=%s octets=%s UA=%s URL=%s\n' "$rc" "${#body}" "$USAGE_UA" "$USAGE_URL"
for window in five_hour seven_day seven_day_opus; do
  printf '%s: %s\n' "$window" "$(budget__window "$body" "$window" || echo UNREADABLE)"
done
if [ "${1:-}" = --raw ]; then
  printf '%s\n' "$body"
fi
