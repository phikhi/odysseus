#!/usr/bin/env bash
# Tri de [119], 08/12/2026. Ce que le client officiel dit de la réponse de
# l'endpoint d'usage et du signal in-band : les descriptions de son propre schéma,
# lues dans le binaire `claude` installé (bundle JS compilé, les chaînes sont en
# clair). Une mesure de ce que la version installée attend, pas une documentation :
# le client lui-même dit « Experimental — the response shape may change ».
#
#   bash q2-le-schema-du-client.sh [CHEMIN_DU_BINAIRE]
set -uo pipefail
bin="${1:-$(readlink -f "$(command -v claude)")}"
printf 'binaire : %s\n' "$bin"
claude --version 2>/dev/null || true
python3 -I - "$bin" <<'PY'
import sys
data = open(sys.argv[1], 'rb').read()

def around(needle, before, after):
    i = data.find(needle.encode())
    if i < 0:
        print('  (absent)')
        return
    print('  ' + data[max(0, i - before):i + len(needle) + after].decode('latin-1').replace('\n', ' '))

print('\n== 1. utilization / utilization_precise (lecture de la réponse de /api/oauth/usage)')
around('utilization:T().nullable().describe("Percentage of the window used, 0-100.")', 0, 330)

print('\n== 2. les lignes de limits[] (kind, percent, resets_at, scope, severity, is_active)')
around('kind:n().max(i).describe("The server\'s meter kind', 0, 1500)

print('\n== 3. le choix des limites par modèle : kind == weekly_scoped, nom du modèle en minuscules')
around('function Bt(e){return e!==null&&typeof e==="object"&&e.kind==="weekly_scoped"', 0, 640)

print('\n== 4. le signal in-band : status, rateLimitType, utilization')
around('status:B(["allowed","allowed_warning","rejected"]),resetsAt:T().int().optional(),rateLimitType', 0, 260)
around('resetsAt is unix epoch seconds. status is the status the server sent', 0, 260)
around('utilization is the fraction of the window used', 0, 200)
PY
