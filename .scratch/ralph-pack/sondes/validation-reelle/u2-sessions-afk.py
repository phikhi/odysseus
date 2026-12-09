# Validation réelle, unité 2 (09/12/2026). Relève, dans les transcripts que le
# binaire `claude` garde lui-même sous ~/.claude/projects/, les sessions qu'un run
# du pack a lancées : modèle, outils appelés, dernières lignes de la réponse.
# Le pack ne garde pas les flux (reçu : « it never had a name ») ; le binaire,
# lui, garde un transcript par session, rangé sous le slug du worktree.
#
#   python3 -I u2-sessions-afk.py <fichier-repère>
#
# Ne retient que les transcripts modifiés après le mtime du fichier-repère (posé
# juste avant le lancement de `loop.sh`). N'imprime aucun jeton : les transcripts
# n'en portent pas, et seules les 4 dernières lignes de texte sont montrées.
import collections
import glob
import json
import os
import sys

start = os.path.getmtime(sys.argv[1])
rows = []
for f in glob.glob(os.path.expanduser("~/.claude/projects/*ralph-worktree-*/*.jsonl")):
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
