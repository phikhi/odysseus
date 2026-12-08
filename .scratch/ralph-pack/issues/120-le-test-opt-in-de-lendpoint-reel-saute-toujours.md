# 120 — Le test opt-in de l'endpoint réel saute toujours : le harnais désarme son jeton

**What to build:** Que `RALPH_REAL_USAGE=1 USAGE_TOKEN_CMD='…' test/run.sh test/budget.bats`, la commande que l'en-tête du test documente, interroge vraiment l'endpoint. Aujourd'hui `harness_setup` → `harness__clear_env` désarme toutes les clés du `.example`, `USAGE_TOKEN_CMD` compris, **avant** que le test lise la variable. Le test saute donc toujours, avec une phrase qui accuse l'opérateur : « *USAGE_TOKEN_CMD is not set: the endpoint needs a bearer token* ».

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `test/budget.bats`, `test/helpers/harness.bash`, `test/run.sh`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà : lancé comme documenté avec une commande de jeton valide, le test **atteint** l'endpoint (une requête partie, un corps lu), au lieu de sauter. Un test opt-in qui saute alors que l'opt-in est donné est une faute visible, pas un skip.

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
