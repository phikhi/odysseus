#!/usr/bin/env bash
# Livraison de [123], 09/12/2026. La mesure q1 du tri (`../triage-123/`) rejouée
# sur le code livré, avec un vrai serveur python (`-u`, cette fois) et un vrai curl,
# puis le prompt que le juge recevrait sur ces deux transcriptions : la section
# « What the project's own commands answered », telle quelle.
#
#   bash s2-ordre-dit-au-juge.sh [chemin du pack]   (défaut : ce dépôt)
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="${1:-$(cd "$here/../../../.." && pwd)}"
RALPH_DIR="$root/.claude"
export RALPH_DIR

. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
# Ce que `loop_preflight` fait dans le pilote : sans lister résolu, tout canal est refusé.
gate_path_preflight >/dev/null || exit 1
proc_channel_preflight || exit 1

work="$(mktemp -d "${TMPDIR:-/tmp}/livraison-123.XXXXXX")"
trap 'rm -rf "$work"' EXIT
RALPH_PROJECT_ROOT="$work"
port="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
GATE_TIMEOUT=3
RUN_CMD="python3 -I -u -m http.server $port --bind 127.0.0.1"
VISUAL_CMD="curl -sS -o /dev/null -w 'http %{http_code}\n' http://127.0.0.1:$port/"

runrc=0 visrc=0
playthrough__bounded "$work/run.out" "$GATE_TIMEOUT" "$RUN_CMD" "the project's run command" || runrc=$?
runout="$PLAYTHROUGH_TRANSCRIPT"
playthrough__bounded "$work/visual.out" "$GATE_TIMEOUT" "$VISUAL_CMD" "the project's visual check" || visrc=$?
visout="$PLAYTHROUGH_TRANSCRIPT"

printf '== RUN_CMD rc=%s, VISUAL_CMD rc=%s\n' "$runrc" "$visrc"
playthrough__prompt "flow" "$work" "$runrc" "$visrc" "$runout" "$visout" |
  awk '/^## What the project/ { on = 1 } /^## How to answer/ { on = 0 } on'

printf '\n== et le même prompt pour un projet sans VISUAL_CMD (statut `-`) :\n'
VISUAL_CMD=''
playthrough__prompt "flow" "$work" "$runrc" - "$runout" '' |
  awk '/^### VISUAL_CMD/ { on = 1 } /^## How to answer/ { on = 0 } on'
