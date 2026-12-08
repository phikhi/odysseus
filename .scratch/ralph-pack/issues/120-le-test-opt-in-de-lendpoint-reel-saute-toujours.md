# 120 — Le test opt-in de l'endpoint réel saute toujours : le harnais désarme son jeton

**What to build:** Que `RALPH_REAL_USAGE=1 USAGE_TOKEN_CMD='…' test/run.sh test/budget.bats`, la commande que l'en-tête du test documente, interroge vraiment l'endpoint. Aujourd'hui `harness_setup` → `harness__clear_env` désarme toutes les clés du `.example`, `USAGE_TOKEN_CMD` compris, **avant** que le test lise la variable. Le test saute donc toujours, avec une phrase qui accuse l'opérateur : « *USAGE_TOKEN_CMD is not set: the endpoint needs a bearer token* ».

**Blocked by:** None

**Write-surface:** celle de [119], qui le livre

**Status:** resolved

**Absorbé par [119]** (tri du 08/12/2026, décision de Philippe) : **ne se livre pas seul.** Son AC est un AC de [119] (« *[120] : le test opt-in tourne* »), livré dans la même branche ; la session qui livre [119] passe ce ticket à `resolved` avec le même merge. Raison : réparé seul, le test rougirait sur l'endpoint réel (il exige `seven_day_opus`, que la vraie réponse met à `null`), et réparé après, [119] n'aurait que la sonde hors harnais pour preuve « run réel ».

- [x] Voir [119], AC « *[120] : le test opt-in tourne* ». Ce que la mesure exigeait déjà : lancé comme documenté avec une commande de jeton valide, le test **atteint** l'endpoint (une requête partie, un corps lu), au lieu de sauter. Un test opt-in qui saute alors que l'opt-in est donné est une faute visible, pas un skip.

## Comments

- **Ouvert par l'unité 1 de la validation réelle** (08/12/2026, `../sondes/validation-reelle/README.md` §2) :

      RALPH_REAL_USAGE=1 USAGE_TOKEN_CMD='bash …/usage-token.sh' \
        bash test/run.sh test/budget.bats -f "real usage endpoint" </dev/null
      → - the real usage endpoint answers something this pack can read
          (skipped: USAGE_TOKEN_CMD is not set: the endpoint needs a bearer token)

- **Pourquoi `RALPH_REAL_CLAUDE` n'a pas ce défaut** : ce n'est pas une clé du `.example`, donc `harness__clear_env` ne la connaît pas. `USAGE_TOKEN_CMD` en est une, à juste titre : l'exportée du développeur fausserait tous les autres tests de `budget.bats`. Le désarmement est correct ; c'est le test opt-in qui lit le mauvais moment. Depuis quand : à dater au tri (`harness__clear_env` dérive du `.example` depuis [40]/[89]).

- **Conséquence** : la ligne « Le run s'arrête avant de cramer l'abonnement » du tableau tient l'endpoint pour lisible « tant qu'un humain n'a pas lancé ce test ». Personne ne pouvait le lancer. La mesure de [119] a dû passer par une sonde hors du harnais (`../sondes/validation-reelle/u1-endpoint-dusage.sh`).

- **Une fois réparé, le test sera rouge** sur l'endpoint réel : il exige `seven_day_opus` lisible, et la vraie réponse le met à `null` ([119]). L'ordre des deux est à fixer au tri.

- **À relire au tri** : les autres tests opt-in (`RALPH_REAL_*`) lisent-ils une variable que `harness__clear_env` désarme ? Mesuré ici pour `RALPH_REAL_CLAUDE` / `RALPH_REAL_MODEL` (non désarmés, le contrat réel a tourné) ; le reste n'a pas été recensé.

- **Trié avec [119] le 08/12/2026** (`../sondes/triage-119/README.md`, Q4). Fusionné dans [119], décision de Philippe.
  - **Depuis quand** : depuis la naissance du test. À `ddc9e32` ([08], 06/08/2026), `harness__clear_env` désarmait déjà toutes les clés du `.example`, `USAGE_TOKEN_CMD` compris : le test n'a jamais tourné. [89] (`3964a8b`) a protégé l'interrupteur `RALPH_REAL_USAGE` de ce désarmement (`smoke.bats` l. 146-152), pas le jeton.
  - **Les autres opt-in** (« *à relire au tri* » ci-dessus) : `RALPH_REAL_USAGE`, `RALPH_REAL_CLAUDE`, `RALPH_REAL_MODEL`. Aucun n'est une clé du `.example`. Le seul opt-in qui lit une clé désarmée est `USAGE_TOKEN_CMD`.
  - **Pourquoi `test/run.sh` sort de la surface** : `RALPH_REAL_CLAUDE` le traverse déjà (unité 1), l'environnement de l'opérateur arrive au test, c'est le harnais qui l'efface.
  - **Même réparé, le test était trop faible** : il n'asserte que l'absence de `UNREADABLE`, et `budget__window` imprime `"6 "` (remise vide) sur la vraie réponse. [119] exige un pourcentage **et** une remise.

- **Livré avec [119]** (08/12/2026, branche `119-le-lecteur-de-lendpoint-dusage`). Détail et mesures dans le commentaire de livraison de [119].
  - **Le mécanisme.** `harness_setup` prend `USAGE_TOKEN_CMD` sous `RALPH_TEST_USAGE_TOKEN_CMD` **avant** `harness__clear_env`, qui reste inchangé (le désarmement est correct). La forme documentée de la commande ne change pas, donc ni `init.sh`, ni le recensement de `smoke.bats` (aucun nom neuf dans la source du pack).
  - **Le second piège, trouvé en le lançant.** Le test tournait enfin, mais lisait `token: none` : le harnais déplace aussi `HOME`, et le trousseau macOS ne répond pas sous un autre `HOME` (`security find-generic-password` → rc **44**, rc 0 sous le vrai). Le harnais garde donc aussi le `HOME` de l'opérateur (`RALPH_TEST_HOST_HOME`, comme `CONTRACT_HOST_HOME` du contrat réel), et le test évalue la ligne de jeton sous ce `HOME`, comme un vrai run.
  - **Tenu hors ligne** par `smoke.bats` « *the token command of the real-endpoint test is kept from the pack, not from the test* » et deux entrées `120 …` de `test/mutate.sh`. Le test réel lui-même ne se mute pas hors ligne.
  - **Rouge remesuré sur `main`** (worktree à `5fcf491`), même commande : `- … (skipped: USAGE_TOKEN_CMD is not set: the endpoint needs a bearer token)`. **Vert sur la branche** à 14:49 UTC : `✓ the real usage endpoint answers something this pack can read`.
