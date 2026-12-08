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
