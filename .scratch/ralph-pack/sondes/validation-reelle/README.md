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
