# 121 — Une session de livraison atteint les connecteurs du compte et des outils qui agissent après le run

**What to build:** Que le tableau de la frontière de confiance dise ce qu'une session de livraison AFK peut atteindre **hors de l'hôte**, et que le pack l'empêche ou l'avoue. Aujourd'hui `session_spawn` lance la session de livraison sans `--tools` ni `--strict-mcp-config`, sous `--dangerously-skip-permissions`. Mesuré le 08/12/2026 (`claude` 2.1.336), son `init` porte :
- les **connecteurs claude.ai du compte** : Google Drive (`share_file`, `trash_file`, `update_file`…), Atlassian (`createJiraIssue`, `transitionJiraIssue`, `updateConfluencePage`…), Figma, Claude Docs (`create`, `delete`) ;
- le **plugin `playwright`** : un navigateur ;
- des outils intégrés qui **agissent après la session ou ailleurs** : `RemoteTrigger`, `CronCreate`, `ScheduleWakeup`, `PushNotification`, `SendMessage`, `Workflow`.

La ligne « Ce qu'une session écrit **hors du dépôt** » pose « *le rempart est l'isolation de l'hôte, pas la boucle* ». Ce rempart ne tient pas ici : un hôte isolé, connecté au compte, garde tous ces connecteurs.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/session.sh`, `.claude/lib/lenses.sh`, `.claude/ralph.config.sh.example`, `test/contract-claude.bats`, `test/helpers/claude-contract.bash`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà : quelle que soit la forme choisie (refus, liste déclarée par le projet, aveu), un test réel du contrat qui relève le jeu d'outils de l'`init` d'une session **de livraison**, comme le test MCP le fait pour une lentille, et une ligne du tableau qui dit ce qui le tient.

## Comments

- **Ouvert par l'unité 1 de la validation réelle** (08/12/2026, `../sondes/validation-reelle/README.md` §1). Relevé sur les flux réels du contrat, gardés par `RALPH_KEEP_TMP=1`. Une session sans `--tools` porte 141 `mcp__` et les intégrés listés ci-dessus. Une lentille à `--tools Read,Grep,Glob` seul porte encore les 141 `mcp__`. Sous la posture complète (`--strict-mcp-config --setting-sources user`), plus aucun : le test MCP le tient (`grep -c mcp__` = 0, vert).

- **Ce qui est nouveau par rapport au tableau.**
  - La ligne *hors du dépôt* traite `$HOME`, `/tmp` et les autres dépôts : des écritures **locales**, que l'isolation de l'hôte arrête.
  - Les lignes de [31] traitent le `.mcp.json` **du projet** pour une lentille.
  - Rien ne traite ce que le **compte** apporte à une session de livraison. Ça ne dépend ni du projet ni de l'hôte, le pack ne peut pas le connaître à l'installation, et certains de ces outils agissent **après** le run : une routine cloud créée par `RemoteTrigger`, un `CronCreate`. Aucun balayage du pack ([95], [37]) ne les voit.

- **Ce que ça n'est pas** : une attaque mesurée. Aucune session n'a appelé ces outils. C'est une portée, relevée dans l'`init`, sous `bypassPermissions`, sans humain. La question 5 du *definition of done* (« *qu'est-ce qu'une session peut écrire que rien ne vérifie ?* ») sans réponse dans le tableau.

- **À trancher au tri.**
  - Lancer la livraison avec `--strict-mcp-config` et un `.mcp.json` du projet explicitement passé ? Que perd un projet qui compte sur un MCP utilisateur ?
  - Retirer les intégrés qui survivent au run (`--disallowedTools` ou une liste d'outils) ? Lesquels sont légitimes pour une session de livraison ?
  - Ou l'aveu : une ligne du tableau qui dit que le compte connecté fait partie de la surface, et la phrase d'installation qui le dit à l'opérateur ([86]).
  - Les intégrés évoluent avec chaque release (`DesignSync`, `Workflow`… n'existaient pas à [20]). Une liste écrite à la main dériverait : c'est l'argument de [20] pour un contrat.

- **Unité 2 de la validation réelle** (09/12/2026, `../sondes/validation-reelle/README.md`, section « Unité 2 »).
  - **Sept connecteurs, pas cinq.** `claude mcp list` (sans modèle, donc sans quota) en nomme sept : Claude Docs, Figma, Atlassian, Google Drive, **Google Calendar**, **Gmail**, connectés ; Slack et Notion, à authentifier. Gmail et Calendar ne figuraient pas dans la liste de l'unité 1.
  - **Un levier mesuré.** Le binaire porte « *Automatic loading of claude.ai connectors is disabled … (disableClaudeAiConnectors setting or ENABLE_CLAUDEAI_MCP_SERVERS env var)* ». Avec `ENABLE_CLAUDEAI_MCP_SERVERS=false`, `claude mcp list` ne nomme plus aucun connecteur. Restent les plugins : `playwright` (connecté), `stripe` et `expo` (à authentifier). Le run réel a tourné sous cette variable, sur décision de Philippe ; elle a été posée à la main au lancement, pas par le pack. À peser au tri : un réglage que le pack pourrait poser au spawn d'une session de livraison, au lieu d'une liste d'outils écrite à la main.
  - **Ce que les 12 sessions ont appelé** (transcripts gardés par le binaire, `../sondes/validation-reelle/u2-sessions-afk.py`) : `Bash`, `Read`, `Glob`, et rien d'autre. Aucun `mcp__`, ni `RemoteTrigger`, ni `CronCreate`. C'est une portée inutilisée, pas une preuve.
  - **La même classe, au-delà des connecteurs : ce que l'environnement de l'opérateur apporte.** Les hooks de plugins tournent dans chaque session AFK. Celui de `stripe` (`SessionStart`) injecte « *Updating with `npm i -g @stripe/cli@latest` can provide…* », une invitation à une installation globale, hors de l'arbre, sous bypass ; aucune session ne l'a suivie. Le hook utilisateur `PreToolUse` de `rtk` réécrit les commandes Bash des sessions de livraison (« *RTK auto-rewrite* » : `cat conv.py` devient `rtk read conv.py`). Les skills synchronisés du compte (`~/.claude/skills/synced/` : `computer-use`, `chrome-browser`…) sont chargés aussi. Le côté témoin de cette classe est [124].
- **Contrainte posée par le tri de [127]** (10/12/2026, `../sondes/triage-127/README.md` § Q2). La write-surface pressentie compte `.claude/ralph.config.sh.example`. **Une clé ajoutée au `.example` est lue avec un défaut** (`${CLÉ:-…}`), jamais nue (`$CLÉ`, `${CLÉ}`). Un projet mis à jour garde sa config, qui n'a pas la clé, et un run source cette config seule sous `set -u` : une lecture nue le fait planter, « *unbound variable* ». Une fois [127] livré, la réinstallation nomme la clé absente, mais ne l'écrit pas.
