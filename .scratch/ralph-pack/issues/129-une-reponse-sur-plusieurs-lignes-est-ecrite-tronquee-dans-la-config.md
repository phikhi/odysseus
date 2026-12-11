# 129 — Une réponse sur plusieurs lignes est écrite tronquée dans la config

**What to build:** Qu'une réponse donnée à la première installation arrive dans `.claude/ralph.config.sh` telle qu'elle a été donnée, lignes comprises. Ou, si une clé ne peut pas porter plusieurs lignes, que l'installeur le refuse au lieu d'écrire la première.

**Le défaut.**
- `WORKTREE_PROVISION` est « *one path per line* » par contrat ([13]) : `.env`, `node_modules`, un virtualenv.
- `init.sh` range chaque réponse dans `INIT_ANSWERS`, une ligne `CLÉ<TAB>valeur` par réponse (`init__record`). `init__answer_of` la relit par `sed -n "s/^CLÉ<TAB>//p" | tail -1`. Les lignes suivantes d'une valeur ne commencent pas par `CLÉ<TAB>` : elles sont perdues.
- `init_config` écrit donc la **première ligne** seule, en rc 0, sans un mot.

**Mesuré le 10/12/2026** en livrant [127] (vrai installeur, projet jetable, `main` à `36639ab`) : `WORKTREE_PROVISION=$'.env\nnode_modules' bash init.sh --yes …` → rc 0, et la config porte `WORKTREE_PROVISION=${WORKTREE_PROVISION-'.env'}`. Le premier gate d'un projet qui a besoin de `node_modules` dans son worktree rougit, pour une raison qui n'a rien à voir avec le ticket ([13]).

- Au terminal, `init__ask` lit une seule ligne (`read -r`) : une réponse sur plusieurs lignes n'y est pas possible du tout. Le défaut touche le chemin non interactif (`--yes`, un CI, le wizard `npx`).
- [127] a encodé l'environnement relevé (`INIT_ENV_VALUE`, `init__encode`/`init__decode`) et la config gardée (`INIT_CONFIG_VALUES`) pour comparer une valeur entière. Il n'a pas touché `INIT_ANSWERS` : c'est hors de ses AC.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `init.sh`, `test/install.bats`, `test/mutate.sh`.

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - la réponse multi-ligne de la mesure arrive entière dans la config écrite (relue par `env -i bash -c '. config'`), ou elle est refusée avec une phrase ;
  - un test qui la donne, rouge sur le code d'aujourd'hui.

## Comments

- **Ouvert en livrant [127]** (10/12/2026), sur décision de Philippe.
- **À trancher au tri.**
  - **Écrire ou refuser.** Une valeur multi-ligne entre apostrophes, dans la forme `${CLÉ-'…'}`, se source entière : le test « *a multi-line value of the kept config…* » de [127] l'écrit ainsi à la main et la relit. `init__quote` n'a pas été mesuré sur une telle valeur. Il suffirait sans doute que `INIT_ANSWERS` porte l'encodage de [127].
  - **Quelles clés.** `WORKTREE_PROVISION` seule, ou toute clé : rien n'interdit un `TEST_CMD` sur deux lignes.
- **Contrainte posée par [127]** (livré le 10/12/2026). Toute lecture d'une valeur par l'installeur passe par `init__run_value` (la config gardée quand elle existe, sinon la réponse ou le défaut). `init__answer_of` ne reste lu que par `init__effective` et `init_config` : le corriger ici ne doit pas ajouter de lecteur ailleurs. L'encodage existe déjà (`init__encode` / `init__decode`) : le réutiliser plutôt qu'en écrire un second.
