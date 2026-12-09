#!/usr/bin/env bash
# Tri de [123], 09/12/2026. Les deux commandes du gate de valeur tournent-elles
# ENSEMBLE ? La configuration dit « A RUN_CMD that starts a server and never
# returns is the normal case » et « VISUAL_CMD renders the visible surface » :
# un VISUAL_CMD qui interroge le serveur de RUN_CMD le trouve-t-il vivant ?
#
# Rejoue la séquence exacte de `playthrough_close` (deux `playthrough__bounded`
# l'un après l'autre, même borne `GATE_TIMEOUT`) avec :
#   RUN_CMD    = un serveur HTTP python sur un port libre (ne rend jamais la main)
#   VISUAL_CMD = curl sur ce port
# et imprime les deux statuts et les deux transcriptions.
#
#   bash q1-visual-cmd-apres-run-cmd.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR

. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
# Ce que `loop_preflight` fait dans le pilote : sans lister résolu, tout canal est refusé.
gate_path_preflight >/dev/null || exit 1
proc_channel_preflight || exit 1

work="$(mktemp -d "${TMPDIR:-/tmp}/triage-123.XXXXXX")"
trap 'rm -rf "$work"' EXIT
RALPH_PROJECT_ROOT="$work"
port="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
GATE_TIMEOUT=3
RUN_CMD="python3 -I -m http.server $port --bind 127.0.0.1"
VISUAL_CMD="curl -sS -o /dev/null -w 'http %{http_code}\n' http://127.0.0.1:$port/"

runrc=0 visrc=0
t0=$SECONDS
playthrough__bounded "$work/run.out" "$GATE_TIMEOUT" "$RUN_CMD" "the project's run command" || runrc=$?
runout="$PLAYTHROUGH_TRANSCRIPT"; [ -z "$PLAYTHROUGH_TRANSCRIPT_REFUSAL" ] || echo "refus RUN_CMD: $PLAYTHROUGH_TRANSCRIPT_REFUSAL"
t1=$SECONDS
playthrough__bounded "$work/visual.out" "$GATE_TIMEOUT" "$VISUAL_CMD" "the project's visual check" || visrc=$?
visout="$PLAYTHROUGH_TRANSCRIPT"
t2=$SECONDS

printf '== RUN_CMD    rc=%s en %ss\n%s\n' "$runrc" "$((t1 - t0))" "$runout"
printf '== VISUAL_CMD rc=%s en %ss\n%s\n' "$visrc" "$((t2 - t1))" "$visout"
if python3 -I -c "import socket,sys; s=socket.socket(); sys.exit(s.connect_ex(('127.0.0.1',$port)))" 2>/dev/null; then
  echo "== port $port encore ouvert après les deux commandes"
else
  echo "== port $port fermé après les deux commandes"
fi
