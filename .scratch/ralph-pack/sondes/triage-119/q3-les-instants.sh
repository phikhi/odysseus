#!/usr/bin/env bash
# Tri de [119], 08/12/2026. Ce que `budget__epoch` fait des formes d'instant que
# l'endpoint réel envoie, et ce que `date` BSD accepte pour le décalage horaire.
#
#   bash q3-les-instants.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done

echo '== budget__epoch (attendu : 1796752800 pour chacune des six premières)'
for v in \
  '2026-12-08T18:00:00.308349+00:00' \
  '2026-12-08T18:00:00+00:00' \
  '2026-12-08T20:00:00+02:00' \
  '2026-12-08T18:00:00Z' \
  '2026-12-08T18:00:00.221755Z' \
  '1796752800' \
  'null' \
  'not an instant'; do
  out="$(budget__epoch "$v")"
  printf '%-34s rc=%s [%s]\n' "$v" "$?" "$out"
done

echo "== date BSD, format '%Y-%m-%dT%H:%M:%S%z'"
for v in '2026-12-08T18:00:00+00:00' '2026-12-08T18:00:00+0000' '2026-12-08T20:00:00+0200'; do
  out="$(date -j -u -f '%Y-%m-%dT%H:%M:%S%z' "$v" +%s 2>/dev/null)"
  printf '%-34s rc=%s [%s]\n' "$v" "$?" "$out"
done
