#!/usr/bin/env bash
# Livraison de [119], 08/12/2026. Rejoue, hors du harnais, ce que lit le test opt-in
# « the real usage endpoint answers something this pack can read » — qui passe mais
# n'imprime rien quand il passe — et ce que `budget_check` en décide, pour consigner
# les chiffres. Même requête (`budget__request`, curl réel, config = `.example`
# livré), mêmes lecteurs. N'imprime jamais le jeton ni le corps : seulement les
# lectures, et les chemins de `limits[]` sans leurs valeurs de compte.
#
#   USAGE_TOKEN_CMD='…' bash endpoint-reel.sh [RALPH_DIR]   (défaut : .claude du dépôt)
#
# RALPH_DIR = le `.claude` d'un worktree de `main` pour lire la même réponse avec
# les lecteurs d'avant [119].
set -uo pipefail
root="$(cd "$(dirname "$0")/../../../.." && pwd)"
RALPH_DIR="${1:-$root/.claude}"
export RALPH_DIR
token_cmd="${USAGE_TOKEN_CMD:?USAGE_TOKEN_CMD requis}"
. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
USAGE_TOKEN_CMD="$token_cmd"

REAL_BODY="$(budget__request)"
printf 'requete rc=%s octets=%s UA=%s\n' "$?" "${#REAL_BODY}" "$USAGE_UA"
for window in five_hour seven_day seven_day_opus; do
  printf '%s: [%s]\n' "$window" "$(budget__window "$REAL_BODY" "$window" || echo UNREADABLE)"
done
if command -v budget__scoped_rows >/dev/null 2>&1; then
  if rows="$(budget__scoped_rows "$REAL_BODY")"; then
    printf 'limits: lu\n'
    [ -z "$rows" ] || printf '%s\n' "$rows" | sed 's/^/weekly_scoped: /; s/\t/ | /'
  else
    printf 'limits: ILLISIBLE\n'
  fi
fi
printf '%s' "$REAL_BODY" | forge_json 2>/dev/null |
  awk -F'\t' '$1 ~ /^limits\.[0-9]+\.(kind|group|scope\.model\.display_name)$/ { print "  " $1 " = " $2 }'

# Le corps lu une fois, servi à `budget_check` comme si l'endpoint répondait.
budget__request() { printf '%s' "$REAL_BODY"; }
for MODEL in sonnet claude-fable-5-1; do
  BUDGET__CACHE_BODY='' BUDGET__CACHE_AT=0 BUDGET__SAID=''
  if budget_check; then rc=0; else rc=$?; fi
  printf 'MODEL=%-16s rc=%s state=%s window=%s reset=[%s] headroom=%s\n' "$MODEL" "$rc" \
    "$RALPH_BUDGET_STATE" "${RALPH_BUDGET_WINDOW:-}" "${RALPH_BUDGET_RESET:-}" "${RALPH_BUDGET_HEADROOM:-}"
done
