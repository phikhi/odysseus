# Validation réelle, unité 2 (09/12/2026). Relève, dans les transcripts que le
# binaire `claude` garde lui-même sous ~/.claude/projects/, les sessions qu'un run
# du pack a lancées : modèle, outils appelés, dernières lignes de la réponse.
# Le pack ne garde pas les flux (reçu : « it never had a name ») ; le binaire,
# lui, garde un transcript par session, rangé sous le slug du worktree.
#
#   python3 -I u2-sessions-afk.py <fichier-repère> [<racine du projet>]
#
# Passe du 10/12/2026 : le juge du gate de valeur tourne dans l'arbre PRINCIPAL,
# pas dans un worktree ; son transcript est sous le slug du projet. Donner la
# racine du projet pour le relever aussi (sinon : livraisons, lentilles, rétros).
#
# Ne retient que les transcripts modifiés après le mtime du fichier-repère (posé
# juste avant le lancement de `loop.sh`). N'imprime aucun jeton : les transcripts
# n'en portent pas, et seules les 4 dernières lignes de texte sont montrées.
import collections
import glob
import json
import os
import re
import sys

start = os.path.getmtime(sys.argv[1])
rows = []
files = glob.glob(os.path.expanduser("~/.claude/projects/*ralph-worktree-*/*.jsonl"))
if len(sys.argv) > 2:
    slug = re.sub(r"[^A-Za-z0-9]", "-", os.path.abspath(sys.argv[2]))
    files += glob.glob(os.path.expanduser("~/.claude/projects/" + slug + "/*.jsonl"))
for f in files:
    if os.path.getmtime(f) < start:
        continue
    model = first = last = None
    tools = collections.Counter()
    for line in open(f):
        try:
            e = json.loads(line)
        except ValueError:
            continue
        first = first or e.get("timestamp")
        m = e.get("message") or {}
        if not isinstance(m, dict):
            continue
        model = m.get("model") or model
        content = m.get("content")
        if isinstance(content, list):
            for b in content:
                if not isinstance(b, dict):
                    continue
                if b.get("type") == "tool_use":
                    tools[b["name"]] += 1
                if b.get("type") == "text" and e.get("type") == "assistant":
                    last = b["text"]
    wt = os.path.basename(os.path.dirname(f)).rsplit("-", 1)[-1]
    rows.append((first or "", wt, model, dict(tools), (last or "").strip().splitlines()[-4:]))

for first, wt, model, tools, tail in sorted(rows, key=lambda r: (r[0], r[1])):
    print(first, wt, model, tools)
    for line in tail:
        print("   |", line[:160])
print(len(rows), "session(s)")
