#!/usr/bin/env bash
# Tri de [119], 08/12/2026. Le lecteur JSON strict du pack (`forge_json`, forge.sh)
# lit-il la réponse réelle ? Et que fait-il d'un `\u` au-dessus d'ASCII dans un
# champ de prose du serveur (`spend.disclaimer` porte du texte libre dans la
# réponse complète ; la réduite ne l'a pas, on l'ajoute ici) ?
#
#   bash q5-forge-json-sur-la-reponse.sh [FICHIER]   (défaut : reponse-reduite.json)
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
body="$(cat "${1:-$here/reponse-reduite.json}")"

echo '== la réponse telle quelle : les chemins de limits[]'
printf '%s' "$body" | forge_json | grep '^limits\.'
echo "rc=${PIPESTATUS[1]}"

echo '== la même, avec un champ de prose qui porte —'
printf '%s' "$body" | sed 's/^{/{"disclaimer":"Usage \\u2014 credits",/' | forge_json >/dev/null
echo "rc=$?"
