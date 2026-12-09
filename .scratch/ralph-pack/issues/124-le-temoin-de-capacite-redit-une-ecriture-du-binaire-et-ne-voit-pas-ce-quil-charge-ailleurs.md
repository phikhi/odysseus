# 124 — Le témoin de capacité redit une écriture du binaire et ne voit pas ce qu'il charge ailleurs

**What to build:** Que `capability_surfaces` (`.claude/lib/capability.sh`) réponde à son propre critère contre le binaire réel : « *everything a fresh `claude` loads which changes what a session is* ». Le run réel du 09/12/2026 (`claude` 2.1.336) l'a pris en défaut dans les deux sens.

**Du bruit.** La première session AFK (entrée `sdk-cli`) a réécrit `~/.claude/skills/synced/<org>/manifest.json` et `.last-complete-round` à 11:04:59. C'est la synchronisation, par le binaire, des skills du compte claude.ai (`docx`, `pptx`, `computer-use`, `chrome-browser`…). Le témoin a pris sa base avant cette session, donc **chaque itération** du run a redit « *a capability surface changed under this run: ~/.claude/skills* ». Sur 3 itérations : 3 lignes `capability-drift` dans `run.log` et 3 `receipt_gap` sur les reçus. Aucune session n'a écrit là. Le module écarte déjà `~/.claude.json` pour exactement cette raison : « *Witnessing it would report drift on every single iteration, which is the same as reporting none.* »

**Trois chemins que le binaire charge et que la liste ne nomme pas** (lu, pas rejoué) :
- **Les imports d'un `CLAUDE.md`.** `~/.claude/CLAUDE.md` contient `@RTK.md`, et `~/.claude/RTK.md` est injecté dans chaque session AFK : les transcripts le portent en pièce jointe. Le témoin prend l'empreinte de `CLAUDE.md` seul.
- **Les plugins.** `~/.claude/plugins/` contient les hooks, serveurs MCP et skills des plugins activés. Les quatre hooks du plugin `stripe` ont tourné dans chaque session AFK : son `SessionStart` a injecté « *Updating with `npm i -g @stripe/cli@latest` can provide…* ». Rien de ce répertoire n'est dans la liste. `settings.json`, qui dit quels plugins sont activés, y est ; leur contenu n'y est pas.
- **L'auto-mémoire.** La première session de livraison tournait dans le worktree `ralph-worktree.Vvifjm`. Elle a pourtant créé `~/.claude/projects/-Users-philippekhill-Sites-ralph-u2-jetable/memory/`, sous le slug du dépôt **principal**. Ce répertoire est resté vide. Le binaire décrit `autoMemoryEnabled` ainsi : « *When false, Claude will not read from or write to the auto-memory directory* », et ce réglage est actif par défaut. Une session de livraison (`Write`, bypass) peut donc y écrire un fichier que la session suivante lira dans son contexte, qu'elle appartienne à ce run ou à un run ultérieur. C'est le mécanisme pour lequel le pack scelle `LEARNINGS.md` ([14]), mais hors de l'arbre.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/capability.sh`, `.claude/lib/session.sh`, `.claude/lib/lenses.sh`, `test/capability.bats`, `test/contract-claude.bats`, `test/helpers/claude-contract.bash`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - un run réel où aucune session n'écrit dans `$HOME` ne produit aucune ligne `capability-drift` ;
  - chacun des trois chemins est soit surveillé, soit retiré du chargement, soit écrit dans le tableau comme non tenu, avec sa raison.

## Comments

- **Ouvert par l'unité 2 de la validation réelle** (09/12/2026, `../sondes/validation-reelle/README.md`, section « Unité 2 »). Les sessions sont relevées dans les transcripts que le binaire garde lui-même (`../sondes/validation-reelle/u2-sessions-afk.py`).

- **Ce qui n'est pas mesuré.**
  - La fréquence de la synchro : un seul tour en 3 minutes et 12 sessions. Sur une nuit longue, la dérive revient au premier démarrage après chaque tour, puis elle est redite à chaque itération.
  - Qu'une écriture dans l'auto-mémoire, `RTK.md` ou un hook de plugin atteigne bien la session suivante ; aucune session ne l'a tenté. Si une **lentille** charge l'auto-mémoire, une ligne écrite par la session jugée parle à son juge.

- **Leviers trouvés dans le binaire 2.1.336** (chaînes en clair) : `CLAUDE_CODE_DISABLE_AUTO_MEMORY` (variable d'environnement) et `autoMemoryEnabled` (réglage). `session_spawn` pose déjà `DISABLE_AUTO_COMPACT=1` à la session : couper un canal plutôt que le surveiller a donc un précédent dans le pack.

- **À trancher au tri.**
  - `synced/` : l'écarter comme `~/.claude.json`, ou prendre l'empreinte des skills sans le carnet de synchro (`manifest.json`, `.last-complete-round`) ?
  - Les imports `@` : les suivre (il faut alors lire `CLAUDE.md` comme le fait le binaire), ou l'avouer ?
  - L'auto-mémoire : la couper au spawn de toutes les sessions du pack, ou la surveiller ? Qu'y perd un opérateur ?
  - La liste est écrite à la main contre un binaire qui change à chaque release (la synchro des skills n'existait pas à [15]). C'est l'argument de [20] pour un contrat : faut-il un test réel qui relève ce qu'une session charge ?
  - Lien avec [121] : ce que le **compte** et l'**environnement de l'opérateur** apportent à une session est la même classe, vue côté portée là-bas et côté témoin ici.
