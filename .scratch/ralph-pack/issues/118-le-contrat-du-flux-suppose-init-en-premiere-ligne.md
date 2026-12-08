# 118 — Le contrat du flux suppose `init` en première ligne ; le vrai binaire la précède des évènements de hook

**What to build:** Que le contrat de [20] mesure le vrai binaire tel qu'il tourne chez un opérateur qui a des hooks utilisateur. Aujourd'hui `contract__check_init` exige que la **première ligne** du flux soit `system/init`. Or `claude` 2.1.336 émet d'abord un `system/hook_started` et un `system/hook_response` par hook `SessionStart` du `~/.claude/settings.json`, puis `init` : quatre de chaque sur la machine de Philippe, `init` en ligne 8. Trois tests réels de `test/contract-claude.bats` rougissent pour ça seul, et l'un d'eux masque l'assertion qui tient la moitié « prévention » de [06].

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `test/helpers/claude-contract.bash`, `test/contract-claude.bats`, `test/helpers/shims/claude`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà : `RALPH_REAL_CLAUDE=1 bash test/run.sh test/contract-claude.bats` vert sur une machine dont le `~/.claude/settings.json` déclare des hooks `SessionStart`, et vert sans eux. Le jeu d'outils d'une lentille à `--tools Read,Grep,Glob` vraiment asserté, et pas seulement atteint après un constat sur `init`. Le test des types d'évènements ne rougit pas sur `system/hook_*`, ou le faux les émet, selon ce que le tri choisit.

## Comments

- **Ouvert par l'unité 1 de la validation réelle** (08/12/2026, `../sondes/validation-reelle/README.md` §1), `claude` 2.1.336, `haiku`, `main` à `cff5539`. 15 tests, 3 rouges :
  - *the real claude honours the same contract* et *… the read-only tool set a lens is given* : « *the first event is not system/init: {"type":"system","subtype":"hook_started",…* » ;
  - *the fake and the real binary emit the same kinds of event* : « *only the real binary emits system/hook_response / system/hook_started: the fake has drifted* ».

- **Le pack ne dépend pas de cette position.** Aucun lecteur de `"init"`, de `permissionMode` ni de la première ligne d'un flux dans `.claude/` : la supposition est celle du contrat, pas celle de la boucle. L'en-tête du helper pose la règle que ce rouge enfreint : « *An event type the pack does not understand may come and go without breaking anything, and asserting on it would only manufacture red runs* » (l'exemple qu'il cite : `system/thinking_tokens`). Le commentaire de `budget_stream_posture` dit la même chose de `rate_limit_event`, « *nothing here depends on that position ([20] found it moves)* ».

- **Ce que le premier constat cachait**, vérifié à la main sur les flux gardés (`RALPH_KEEP_TMP=1`) :
  - `init` : `bypassPermissions`, `session_id`, `model` présents ; aucun autre constat du contrat ;
  - la lentille à `--tools Read,Grep,Glob` : intégrés `Glob,Grep,Read` seulement. L'assertion masquée aurait été verte, mais elle ne regarde pas les **141 `mcp__`** du compte qui arrivent avec `--tools` seul. C'est le test MCP qui tient ce point, avec la posture complète (vert). À relire au tri : l'assertion de [06] dit-elle ce qu'elle croit dire ?

- **À trancher au tri.**
  - Chercher `init` comme le **premier `system/init`**, ou comme le premier évènement hors `system/hook_*` ?
  - Faire émettre des `system/hook_*` au faux, ou exclure explicitement ces types de la comparaison des ensembles ?
  - Que dit la ligne « Le format du flux qu'une session émet » du tableau tant que le contrat réel est rouge sur la machine de l'opérateur ? Elle ne tient alors plus rien entre deux runs réels.
