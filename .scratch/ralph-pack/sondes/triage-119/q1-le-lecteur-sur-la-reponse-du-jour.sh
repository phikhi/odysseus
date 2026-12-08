#!/usr/bin/env bash
# Tri de [119], 08/12/2026. Ce que les lecteurs du pack tirent d'une réponse RÉELLE
# de l'endpoint d'usage : `budget__window` par fenêtre, puis `budget_check` entier
# pour trois MODEL, avec la config du `.example` livré.
#
#   USAGE_TOKEN_CMD='…' bash q1-le-lecteur-sur-la-reponse-du-jour.sh
#       interroge l'endpoint (curl réel, jeton jamais imprimé ni écrit) ;
#   bash q1-le-lecteur-sur-la-reponse-du-jour.sh --body FICHIER
#       rejoue sur un corps déjà capturé (ex. reponse-reduite.json).
#
# N'imprime ni le jeton ni le corps : seulement les chiffres lus et les lignes de
# `limits[]` (kind, percent, resets_at, nom du modèle).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR

body_file=''
if [ "${1:-}" = --body ]; then
  body_file="${2:?--body FICHIER}"
else
  token_cmd="${USAGE_TOKEN_CMD:?USAGE_TOKEN_CMD requis (ou --body FICHIER)}"
fi

. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done

if [ -n "$body_file" ]; then
  REAL_BODY="$(cat "$body_file")"
else
  USAGE_TOKEN_CMD="$token_cmd"
  REAL_BODY="$(budget__request)" || REAL_BODY=''
  printf 'requête : %s octets, UA=%s\n' "${#REAL_BODY}" "$USAGE_UA"
fi
[ -n "$REAL_BODY" ] || { echo 'corps vide'; exit 1; }

echo '== budget__window (pourcentage, remise en epoch)'
for w in five_hour seven_day seven_day_opus; do
  printf '%-15s [%s]\n' "$w" "$(budget__window "$REAL_BODY" "$w" || echo ILLISIBLE)"
done

echo '== ce que porte la réponse (lu par python, pas par le pack)'
printf '%s' "$REAL_BODY" | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
for w in ("five_hour", "seven_day"):
    o = d.get(w) or {}
    print("%-15s utilization=%s utilization_precise=%s resets_at=%s" % (
        w, o.get("utilization"), o.get("utilization_precise"), o.get("resets_at")))
for w in ("seven_day_opus", "seven_day_sonnet"):
    print("%-15s %s" % (w, json.dumps(d.get(w))))
for r in d.get("limits") or []:
    m = ((r.get("scope") or {}).get("model") or {}).get("display_name")
    print("limits[]        kind=%s percent=%s percent_precise=%s resets_at=%s modele=%s" % (
        r.get("kind"), r.get("percent"), r.get("percent_precise"), r.get("resets_at"), m))
'

echo '== budget_check sur ce corps, config du .example'
budget__request() { printf '%s' "$REAL_BODY"; }
for MODEL in sonnet opus fable; do
  BUDGET__CACHE_BODY=''
  BUDGET__CACHE_AT=0
  rc=0
  budget_check '' || rc=$?
  printf 'MODEL=%-7s rc=%s state=%s window=%s reset=[%s] source=%s\n' \
    "$MODEL" "$rc" "$RALPH_BUDGET_STATE" "$RALPH_BUDGET_WINDOW" \
    "$RALPH_BUDGET_RESET" "$RALPH_BUDGET_SOURCE"
done
