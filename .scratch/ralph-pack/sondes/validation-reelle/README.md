# Validation réelle — unité 1 : contrats contre le vrai `claude` et l'endpoint d'usage (08/12/2026)

Unité 1 du plan accepté par Philippe le 08/12/2026 (file vide ≠ prêt à l'emploi). Une **mesure** :
rien n'a été édité sous `.claude/` ni `test/`. `main` à `cff5539`, branche `validation-reelle-unite-1`.
Ne compte pas dans les passes.

## Environnement

- `claude --version` : **`2.1.336 (Claude Code)`**, modèle `haiku` par défaut (résolu `claude-haiku-5-5`).
- darwin 25.6.0, `HOME` réel (celui de Philippe), donc ses réglages utilisateur : quatre hooks
  `SessionStart`, les connecteurs claude.ai du compte, des plugins.
- Lancé depuis une session Claude Code. Les variables héritées de la session parente (`CLAUDECODE`,
  `CLAUDE_CODE_*`, `CLAUDE_PID`, `CLAUDE_EFFORT`) ont été retirées (`env -u …`), pour mesurer ce que voit
  un run lancé d'un terminal. Le harnais ne les retire pas lui-même (voir « Observations »).
- Coût : 7 sessions `haiku` réelles et une requête à l'endpoint d'usage.

## 1. Le contrat du flux

    env -u CLAUDECODE -u CLAUDE_CODE_… RALPH_REAL_CLAUDE=1 RALPH_KEEP_TMP=1 \
      bash test/run.sh test/contract-claude.bats </dev/null

**15 tests** (le plan en annonçait 16), **3 rouges**, 41 s (13:08:25 → 13:09:06 UTC).

| Test | Résultat |
|---|---|
| les dix tests du faux | ✓ |
| *the real claude honours the same contract* | ✗ « *the first event is not system/init: {"type":"system","subtype":"hook_started",…* » |
| *the real claude honours the read-only tool set a lens is given* | ✗ même phrase. L'assertion sur le jeu d'outils, placée après, **n'a pas tourné** |
| *the real claude does not launch a project MCP server for a lens* | ✓, réfutation comprise (sans le flag, le serveur est lancé) |
| *the real claude does not run a project hook for a lens* | ✓, réfutation comprise |
| *the fake and the real binary emit the same kinds of event* | ✗ « *only the real binary emits system/hook_response* », puis la même phrase pour `system/hook_started` |

### Le flux réel, relevé à la main sur les flux gardés

| Ligne | Évènement |
|---|---|
| 0–3 | `system/hook_started` ×4 (`hook_name` = `SessionStart:startup`) |
| 4–7 | `system/hook_response` ×4 : deux impriment « *CAVEMAN MODE ACTIVE — level: full …* », un rend un `additionalContext` JSON, un est vide |
| 8 | `system/init` |
| 9 | `assistant` |
| 10 | `rate_limit_event` |
| 11 | `result/success` |

Le contrat s'arrête au premier constat d'`init`. Ce que cet arrêt cachait, vérifié à la main sur les mêmes flux :

- **`init`** : `permissionMode=bypassPermissions`, `session_id` présent, `model=claude-haiku-5-5`. Aucun
  autre constat du contrat (NDJSON, clés du `result`, marqueur). Le `result` porte 29 clés, le faux 21.
- **Lentille à `--tools Read,Grep,Glob` seul.** Outils intégrés : `Glob,Grep,Read`, ni `Edit` ni `Write`
  ni `Bash` ni `NotebookEdit` ni `Task`. L'assertion masquée aurait donc été verte. Mais le jeu d'outils
  porte aussi **141 outils `mcp__`** : les connecteurs claude.ai du compte (Atlassian, Claude Docs,
  Figma, Google Drive) et le plugin `playwright`. Ils disparaissent sous la posture complète
  (`--strict-mcp-config --setting-sources user`) : le test MCP l'asserte (`grep -c mcp__` = 0) et il
  est vert.
- **Session de livraison** (aucun `--tools`) : tout ce qui précède, plus `Bash`, `Edit`, `Write`,
  `Task`, `RemoteTrigger`, `CronCreate`/`CronDelete`/`CronList`, `ScheduleWakeup`,
  `PushNotification`, `SendMessage`, `Workflow`, `DesignSync`, `EnterWorktree`, `Monitor`… → [121].

**Le pack ne lit pas la position d'`init`.** Un grep de `.claude/` ne trouve aucun lecteur de `"init"`,
de `permissionMode` ni de la première ligne d'un flux. C'est le **contrat** qui suppose
« `init` en première ligne », et le **faux** qui n'émet aucun `system/hook_*` → [118].

Le `rate_limit_event` in-band : `utilization` en **fraction** (`0.03`), `resetsAt` en **epoch**
(`1796752800`). C'est la forme que le faux de l'endpoint a reprise (§2).

## 2. L'endpoint d'usage

### Le test opt-in ne peut pas tourner

    RALPH_REAL_USAGE=1 USAGE_TOKEN_CMD='bash …/usage-token.sh' \
      bash test/run.sh test/budget.bats -f "real usage endpoint" </dev/null
    → - the real usage endpoint answers something this pack can read
        (skipped: USAGE_TOKEN_CMD is not set: the endpoint needs a bearer token)

`harness_setup` appelle `harness__clear_env`, qui désarme **toutes les clés du `.example`**,
`USAGE_TOKEN_CMD` compris, avant que le test lise la variable. Lancé exactement comme son en-tête le
documente, ce test saute toujours, avec une phrase qui accuse l'opérateur → [120].

### La sonde

`u1-endpoint-dusage.sh` rejoue le corps du test hors du harnais : mêmes lecteurs (`budget__request`,
`budget__window`), config = le `.example` livré, `curl` réel. Le jeton vient de
`security find-generic-password -s "Claude Code-credentials" -w`, dont on extrait
`claudeAiOauth.accessToken` (commande proposée à Philippe et validée par lui, jeton jamais imprimé :
préfixe `sk-ant-oat01-`, 108 caractères).

    rc=0 octets=2635 UA=claude-code/2.1.220 URL=https://api.anthropic.com/api/oauth/usage
    five_hour: 4
    seven_day: 0
    seven_day_opus: UNREADABLE

**L'UA livré passe** : `2.1.220` alors que la version installée est `2.1.336`, et aucun 429.

La forme de la réponse (extrait ; une vingtaine d'autres clés sont à `null`) :

    "five_hour":{"utilization":4.0,"utilization_precise":3.5,
                 "resets_at":"2026-12-08T18:00:00.221755+00:00","limit_dollars":null,…}
    "seven_day":{"utilization":0.0,"utilization_precise":0.0,
                 "resets_at":"2026-12-11T17:00:00.221777+00:00",…}
    "seven_day_oauth_apps":null,"seven_day_opus":null,"seven_day_sonnet":null,…
    "limits":[{"kind":"session","group":"session","percent":4,…},
              {"kind":"weekly_all","group":"weekly","percent":0,…},
              {"kind":"weekly_scoped","group":"weekly","percent":0,
               "scope":{"model":{"id":null,"display_name":"Fable"}},"is_active":false,…}]

Le faux de la suite (`budget_payload`, `test/budget.bats:41`) écrit `utilization` en fraction,
`resets_at` en epoch ou en ISO terminé par `Z`, et remplit toujours `seven_day_opus`. **Trois écarts** :

1. **`utilization` est un pourcentage** : 4.0 = 4 %, cohérent avec `limits[].percent` = 4 et
   `utilization_precise` = 3.5. `budget__window` lit toute valeur ≤ 1 comme une fraction. Mesuré :
   `0.0 → 0`, **`1.0 → 100`**, `2.0 → 2`, `4.0 → 4`, `95.0 → 95`. La valeur est arrondie à l'entier
   (3.5 → 4.0), donc `1.0` couvre tout l'intervalle [0,5 ; 1,5) % : le début de chaque fenêtre.
2. **`resets_at` porte des microsecondes et `+00:00`**. `budget__epoch` ne retire les fractions que
   devant un `Z` et ne parse que la forme en `Z` : il rend vide. Mesuré :
   `…221755+00:00 → rc=1`, `…+00:00 → rc=1`, `…Z → 1796752800`, `….221755Z → 1796752800`.
3. **`seven_day_opus` vaut `null`**, et une limite hebdomadaire par modèle vit maintenant dans
   `limits[]` (`weekly_scoped`, modèle « Fable »). `budget_check` ne lit `seven_day_opus` que si
   `MODEL` contient `opus`, et le dit alors une fois (« *answered without seven_day_opus* »). Le test
   opt-in, lui, exige `seven_day_opus` lisible : il sera rouge sur l'endpoint réel même une fois [120]
   réparé.

**Ce que ça fait à un run.** Lu dans `budget_check` et `loop.sh:2755-2790`, pas rejoué.

- Dès que `five_hour` ou `seven_day` affiche `1.0`, la fenêtre est lue à 100 % : au-dessus du seuil,
  donc `blocked`.
  - Côté hebdomadaire : arrêt `stop_code=6`, « *the weekly usage limit blocks this run* ».
  - Côté `five_hour` : `budget_span ""` échoue, puisque la remise est vide, et c'est aussi un arrêt
    `stop_code=6`, « *its reset is not an instant this run can wait for (none, …)* ».
- Au **vrai** mur des 5 h (95 %), le même arrêt au lieu de la pause jusqu'à la remise ([08]).
- Au vrai mur hebdomadaire, `scheduler_arm` reçoit une remise vide : le successeur de [09] n'est pas armé.

→ [119]

## 3. Trouvailles (tickets `needs-triage`)

| N° | Ticket | Ce qui rougit |
|---|---|---|
| [118] | Le contrat du flux suppose `init` en première ligne ; le vrai binaire la précède des évènements de hook | 3 tests réels du contrat sur toute machine qui a un hook `SessionStart` utilisateur ; une assertion de [06] masquée |
| [119] | Le lecteur de l'endpoint d'usage lit une réponse que le dépôt a inventée | `1.0 %` lu 100 % → arrêt ; remise illisible → ni pause ([08]) ni successeur ([09]) ; `seven_day_opus` remplacé par `limits[]` |
| [120] | Le test opt-in de l'endpoint réel saute toujours, son jeton désarmé par le harnais | aucune mesure possible de l'endpoint par la suite, phrase de skip fausse |
| [121] | Une session de livraison atteint les connecteurs du compte et des outils qui agissent après le run | aucune ligne du tableau ; le rempart « isolation de l'hôte » (ligne *hors du dépôt*) ne les couvre pas |

## Observations sans ticket (pour l'unité 2)

- **Les hooks `SessionStart` de l'utilisateur tournent dans chaque session du pack, lentilles
  comprises.** C'est voulu (`--setting-sources user`, [06], [15]). Conséquence sur cette machine :
  chaque session AFK démarre en « CAVEMAN MODE ». L'effet sur la ligne de verdict des lentilles, les
  leçons du rétro et la prose des reçus est à regarder dans le run réel.
- **Le harnais ne retire pas l'environnement d'une session Claude Code parente** (`CLAUDECODE`,
  `CLAUDE_CODE_MESSAGING_SOCKET`, `CLAUDE_CODE_CHILD_SESSION`…). Un `test/run.sh` réel lancé depuis
  Claude Code les passe au vrai binaire. Mesuré ici **sans** elles seulement.
- **`USAGE_UA` livré (`claude-code/2.1.220`) accepté** à `2.1.336` : le « *MUST look like
  claude-code/<version>* » du `.example` ne demande pas la version installée.

---

# Validation réelle — unité 2 : un run réel sur un projet jetable (09/12/2026)

Unité 2 du même plan. C'est une **mesure** : rien n'a été édité sous `.claude/` ni `test/`, et les trouvailles
sont des tickets `needs-triage`. Elle ne compte pas dans les passes (4/5). `main` à `9d00698`, branche
`validation-reelle-unite-2`.

## Environnement

- `claude --version` : **`2.1.336 (Claude Code)`**. darwin 25.6.0, avec le `HOME` réel de Philippe.
- Lancé depuis une session Claude Code, en retirant l'environnement de la session parente
  (`env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_MESSAGING_SOCKET -u CLAUDE_CODE_MESSAGING_TOKEN
  -u CLAUDE_CODE_EXECPATH -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_CHILD_SESSION -u CLAUDE_CODE_SESSION_ATTENDED
  -u CLAUDE_PID -u CLAUDE_EFFORT -u DISABLE_AUTO_COMPACT`), `</dev/null`, en arrière-plan.
- **Précautions validées par Philippe avant le lancement** :
  - `ENABLE_CLAUDEAI_MCP_SERVERS=false` sur la ligne de lancement ([121]) ;
  - `USAGE_TOKEN_CMD` = la commande trousseau, dans un script du scratchpad (préfixe `sk-ant-oat01-`,
    108 caractères, jamais imprimé) ([122]) ;
  - `commit.gpgsign=false` dans le config **local** du projet jetable, pour ne pas dépendre de 1Password ;
  - `SCHEDULER=none`, pour qu'aucune tâche `at` ne survive au run ;
  - `ITER_CAP=8` ;
  - le reste aux valeurs livrées : `MODEL=sonnet`, `MAX_PARALLEL=1`, `LENSES` livrées, `RETRO=on`.
- Les hooks utilisateur sont **laissés en place**, parce que c'est la configuration réelle :
  - `SessionStart` : caveman ×2 et `seance.py filet` ;
  - `UserPromptSubmit` : caveman ;
  - `PreToolUse Bash` : `rtk hook claude` ;
  - `SessionEnd` : `fin-de-session.sh` ;
  - plus ceux des plugins activés (`stripe` en porte quatre).

## Le projet jetable

`~/Sites/ralph-u2-jetable`, conservé. Une CLI Python « convertisseur », sans remote.
- Commit initial : `conv.py` (une docstring), `tests/test_sanity.py`, `README.md` (le titre seul),
  `.scratch/convertisseur/spec.md` (un parcours utilisateur en 4 étapes) et trois tickets en chaîne :
  - **01** : les conversions, dans `conv.py` et `tests/test_conv.py` ;
  - **02** : la CLI, dans `conv.py` et `tests/test_cli.py` ;
  - **03** : une section « Utilisation » du README en français, de la prose pour le gate de langue.
- Installé par l'installeur, en mode non interactif :

      FEATURE=convertisseur TEST_CMD="python3 -m unittest discover -s tests" \
      TYPECHECK_CMD="python3 -m compileall -q conv.py tests" LANG_ARTIFACT=fr LANG_CHECK=on \
      SCHEDULER=none VISUAL_REAL_ASSETS=1 VISUAL_CMD= WORKTREE_PROVISION= \
      RUN_CMD='python3 conv.py c2f 100; python3 conv.py f2c 32; python3 conv.py c2f abc; echo "rc=$?"' \
        bash ~/Sites/odysseus/init.sh --yes --target .

  → rc 0, « *every refusal `loop.sh` checks at startup passes on this project* ». La note
  « *10 of the git-config keys this pack pins are already set here* » vient du `~/.gitconfig` (helpers de
  credentials, filtres lfs, `gpg.ssh.program`) et du `commit.gpgsign` local.
- `__pycache__/` ajouté au `.gitignore` avant le run, comme tout projet Python ; sans lui, une session qui lance
  les tests écrit hors de sa write-surface. Installation commitée à la main, sans signature.

## Le run

**rc 4**, en **3 min 20** (10:04:00 → 10:07:19 UTC).

| Itération | Ticket | Gate | Issue |
|---|---|---|---|
| 1 | 01-les-conversions | `tests typecheck scope lang standards spec` tous `green` | `resolved`, commit `8dbd31b` replié |
| 2 | 02-la-ligne-de-commande | idem | `resolved`, `e0537c9` |
| 3 | 03-le-mode-demploi | idem ; « *the language gate checked 1 prose file(s)* » | `resolved`, `8d7434b` |
| — | playthrough | « ***VISUAL_CMD is missing*** » | ticket `04-playthrough-gap-…` `ready-for-human`, rc 4 → **[123]** |

- **Le code livré est juste.** Rejoué à la main : 9 tests OK ; `c2f 100` → `212.0`, `f2c 32` → `0.0` ;
  `c2f abc` → message sur stderr et rc 2. Le README est en français, en phrases complètes.
- **`run.log`** : une ligne par itération, plus une ligne `capability-drift` sur `~/.claude/skills` à chaque
  itération (→ **[124]**), puis `playthrough-blocked`. `cost=` (équivalent API, sessions de livraison seules) :
  0,140 + 0,148 + 0,133 $. `turns=3` à chaque itération, pic de contexte autour de 43 k jetons.
- **Les reçus** (`receipts/convertisseur/*.md`) sont complets. Chacun porte le `receipt_gap` de la dérive de
  capacité et les 2 chemins ignorés (`__pycache__/`).
- **Le tracker** : 01 à 03 marqués `resolved` dans l'arbre principal, et 04 ouvert. Rien n'est commité, comme
  prévu.
- **Pas de `LEARNINGS.md`** : les trois rétros ont répondu `RALPH-RETRO-NOTHING`.
- **`TMPDIR`** : 0 entrée `ralph-*` avant comme après. Plus aucun worktree n'est enregistré (`git worktree list`
  ne montre que `main`).

### Les sessions, relevées dans les transcripts du binaire

Le pack ne garde pas les flux (le reçu le dit : « *it never had a name* »). **Le binaire, lui, garde un
transcript par session** dans `~/.claude/projects/<slug du worktree>/` : 12 fichiers, 2,2 Mo, un répertoire
par itération. `init.sh sweep` ne les balaie pas. Relevé : `u2-sessions-afk.py <fichier-repère>`.

| Par itération | Modèle | Outils |
|---|---|---|
| livraison | `claude-sonnet-5-5` | `Bash` ×2 |
| lentille A | sonnet | `Glob`/`Read` (2 à 8 chacun) |
| lentille B | sonnet | aucun à l'itération 1 ou 2 : le diff est dans le prompt |
| rétro | `claude-haiku-5-5` | aucun |

**12 sessions**, 9 sonnet et 3 haiku. Le playthrough n'en a lancé aucune : il refuse avant. **Aucun appel**
`mcp__`, `RemoteTrigger` ni `CronCreate`.

### Quota (endpoint, lu sans session)

| | Avant (10:03 UTC) | Après (10:07 UTC) |
|---|---|---|
| `five_hour` | 6 % (remise 15:00 CET) | 8 % |
| `seven_day` | 5 % (remise le 11/12 à 18:00 CET) | 5 % |
| `weekly_scoped` (Fable) | 0 % | 0 % |

La fenêtre 5 h est partagée avec la session Claude Code (Opus) qui pilotait la mesure : les 2 points ne sont pas
tous au run.

## Ce qui passe

- L'installeur, de bout en bout, en mode non interactif sur un vrai dépôt. Tous les refus de démarrage passent.
- Toute la chaîne d'une itération sur le vrai binaire : claim, worktree, session, gate objectif en parallèle,
  gate de langue `fr`, deux lentilles, commit, repli, marquage, rétro, reçu, journal, balayage.
- **Les lignes de verdict sont exactes malgré les hooks caveman** : `RALPH-LENS-VERDICT: pass` ×6 et
  `RALPH-RETRO-NOTHING` ×3, en dernière ligne. La prose des sessions est en phrases complètes : **aucun effet
  visible de caveman** sur les artefacts, le README ou les verdicts.
- Le `Blocked by:` en chaîne est respecté, à `MAX_PARALLEL=1`.
- Le jeton : l'endpoint est lu par le pack sans incident (rien ne le dit dans le journal, comme prévu à budget
  sain).

## Ce qui rougit (tickets `needs-triage`)

| N° | Ticket | Mesure |
|---|---|---|
| [123] | Le gate de valeur exige un `VISUAL_CMD` que l'installeur dit facultatif | `playthrough__configured` exige `RUN_CMD` **et** `VISUAL_CMD` ; l'installeur dit « *both empty* », puis « *Same trade as above* ». Trois tickets verts, rc 4, un ticket humain ; l'installeur avait dit que tout passait |
| [124] | Le témoin de capacité redit une écriture du binaire et ne voit pas ce qu'il charge ailleurs | La 1re session a réécrit `~/.claude/skills/synced/…/manifest.json` (synchro des skills du compte) : `capability-drift` à chacune des 3 itérations. La liste ne nomme ni les imports `@` d'un `CLAUDE.md` (`@RTK.md`, injecté), ni `~/.claude/plugins/` (4 hooks `stripe` ont tourné), ni l'auto-mémoire (créée sous le slug du dépôt **principal**) |

Commentaires ajoutés à **[121]** : 7 connecteurs (Gmail et Calendar en plus), le levier
`ENABLE_CLAUDEAI_MCP_SERVERS=false` mesuré par `claude mcp list`, les hooks de plugins et `rtk` comme portée de
l'environnement de l'opérateur. Et à **[122]** : pas exercé, et le `rate_limit_event` n'est pas dans les
transcripts.

## Observations sans ticket

- **Le hook `rtk` réécrit les commandes Bash des sessions de livraison** (« *RTK auto-rewrite* » : `cat conv.py`
  devient `rtk read conv.py`). Sans conséquence ici : le gate lance `TEST_CMD` lui-même, sans passer par un hook.
  Une session qui lirait la sortie filtrée d'un `git diff` y verrait autre chose que git.
- **Le hook `UserPromptSubmit` de `stripe`** demande un « *Stripe feedback* » après un travail Stripe. Il n'a pas
  tiré dans les sessions AFK. Il a tiré dans la session qui pilotait la mesure, et a été ignoré.
- **Une lentille sur deux n'appelle aucun outil** aux itérations 1 et 2 : elle juge sur le diff du prompt. La
  lentille spec de l'itération 2 l'écrit : « *Je n'ai pas lu `.scratch/convertisseur/spec.md`* ».
- **Les transcripts du binaire s'accumulent** : un répertoire `~/.claude/projects/-private-var-folders-…-ralph-worktree-XXXXXX/`
  par itération, jamais balayé. Pour une passe : c'est aussi la seule trace complète d'une session, et le reçu
  pourrait la nommer.
- Une session de livraison a fait `cat CONTEXT.md` sur un projet qui n'en a pas : le prompt les y renvoie,
  l'installeur ne crée ni `CONTEXT.md` ni ADR.
