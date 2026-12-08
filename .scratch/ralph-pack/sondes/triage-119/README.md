# Tri de [119] — le lecteur de l'endpoint d'usage (08/12/2026)

Mesures du tri de [119]. `main` à `20140ff`, branche `tri-119`, `claude` **2.1.336**, darwin 25.6.0.
Rien n'a été édité sous `.claude/` ni `test/`. Ne compte pas dans les passes (3/5).
Référence amont : `../validation-reelle/README.md` §2 (unité 1, même jour).

## Q1 — Les lecteurs du pack sur une réponse du jour

Une requête réelle à 13:28 UTC (jeton : la commande du trousseau validée par Philippe le 08/12, préfixe
`sk-ant-oat01-`, 108 caractères, jamais imprimé). `reponse-reduite.json` garde les clés que le pack lit
ou devrait lire. Les données de compte (`extra_usage`, `spend`, `seven_day_breakdown`) sont retirées ;
la réponse complète faisait 3041 octets.

    bash q1-le-lecteur-sur-la-reponse-du-jour.sh --body reponse-reduite.json

    five_hour       [6 ]
    seven_day       [100 ]          ← utilization 1.0, utilization_precise 0.6
    seven_day_opus  [ILLISIBLE]     ← null
    MODEL=sonnet  rc=1 state=blocked window=seven_day reset=[] source=endpoint
    MODEL=opus    rc=1 state=blocked window=seven_day reset=[] source=endpoint
    MODEL=fable   rc=1 state=blocked window=seven_day reset=[] source=endpoint

**Un run lancé à cette minute, avec un jeton, s'arrête au premier contrôle.** Le log dit
« *seven_day is at 100% of the subscription and this project stops at 80%* », pour 0,6 % réel. C'est la
première ligne de [119] mesurée sur `budget_check` entier, et plus seulement sur `budget__window`.
Le code d'arrêt est `6` (le chemin hebdomadaire de `loop.sh`), et aucun successeur n'est armé : la remise
est vide.

`limits[]` porte les mêmes chiffres que les clés par fenêtre (`session` 6 = `five_hour` 6.0,
`weekly_all` 1 = `seven_day` 1.0), avec le même `resets_at`. Il porte en plus une ligne `weekly_scoped`,
modèle « Fable », `percent` 0. `weekly_scoped_shares` donne à cette ligne une part de 50 % de l'hebdo.

## Q2 — Ce que le client officiel dit de cette réponse

Le binaire `claude` 2.1.336 est un bundle JS compilé : les descriptions de son propre schéma s'y lisent
en clair (`q2-le-schema-du-client.sh`). C'est ce que la version installée attend, pas une documentation.
Le client lui-même prévient : « *Experimental — the response shape may change* ».

1. **`utilization`** : « *Percentage of the window used, 0-100.* »
   **`utilization_precise`** : « *The same percentage to one decimal, for display. […] To tell whether
   the limit is reached, use utilization: a blocked account can read just under 100 here.* »
   **`resets_at`** : « *ISO 8601 timestamp when the window resets.* »
2. **`limits[]`** : `kind` (« *Classify a row on this, never on a label* »), `group`, `percent`
   (« *0-100* »), `resets_at` (ISO 8601), `scope` (modèle ou surface, avec le libellé du serveur),
   `severity` (`normal`/`warning`/`critical`, « *a client never grades a row itself* »), `is_active`
   (« *the server's headline pick* »).
3. **Les limites par modèle** : le client prend les lignes `kind === "weekly_scoped"` qui ont un
   `scope.model.display_name` texte, et compare ce nom **en minuscules** à une liste de modèles. Il en
   fait `{utilization: percent, resets_at}`.
4. **Le signal in-band** (`rate_limit_event`) : `status` ∈ {`allowed`, `allowed_warning`,
   `rejected`}, avec « *allowed_warning once past a warning threshold, rejected at or past its limit* ».
   `rateLimitType` ∈ {`five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet`,
   `seven_day_overage_included`, `overage`}. `utilization` est une fraction, et « *values above 1 occur
   when usage legitimately runs past a window's cap* ».

Conséquences pour [119] :
- le chiffre qui décide est `utilization`, un pourcentage. La règle `u <= 1 ? fraction : pourcentage`
  de `budget__window` tranchait entre deux formes inventées ;
- un pourcentage **au-dessus de 100** est une forme réelle possible, puisque l'usage peut dépasser le
  plafond. `budget__window` le refuse aujourd'hui (`u > 100 → rc=1`). `budget_check` compte alors la
  fenêtre comme « non surveillée » et laisse partir le run si une autre fenêtre a été lue. C'est
  exactement au mur que le run passe ;
- `seven_day_opus` a cédé la place à `limits[]` / `weekly_scoped`.

Le point 4 sort du périmètre de [119] : voir « Trouvaille » plus bas.

## Q3 — Les instants

    bash q3-les-instants.sh

    2026-12-08T18:00:00.308349+00:00   rc=1 []
    2026-12-08T18:00:00+00:00          rc=1 []
    2026-12-08T20:00:00+02:00          rc=1 []
    2026-12-08T18:00:00Z               rc=0 [1796752800]
    2026-12-08T18:00:00.221755Z        rc=0 [1796752800]
    1796752800                         rc=0 [1796752800]
    date -j -f '…%S%z'  +00:00 → rc=1 · +0000 → 1796752800 · +0200 (20:00) → 1796752800

`date` BSD lit `%z` sans deux-points et le refuse avec. Il suffit donc de retirer les fractions et le `:`
du décalage, puis de passer `Z` en `+0000`, pour que la forme BSD lise les trois formes réelles. GNU
(`date -d`) reste en second.

## Q4 — [120] : depuis quand, et qui d'autre

- **Depuis la naissance du test.** À `ddc9e32` ([08], 06/08/2026), `harness__clear_env` désarmait déjà
  toutes les clés du `.example`, et `USAGE_TOKEN_CMD` en était une (ligne 180 d'alors). Le test opt-in
  n'a donc jamais tourné.
  `git show ddc9e32:test/helpers/harness.bash | grep -n 'harness__clear_env()' -A8`
- [89] (`3964a8b`, 22/09) a vu le piège pour l'interrupteur : `smoke.bats` asserte que
  `RALPH_REAL_USAGE` est le seul nom hors recensement, parce que « *Unsetting it would turn a loud skip
  into a silent one* ». Il ne l'a pas vu pour le jeton.
- **Recensement des opt-in** (`grep -rnoE 'RALPH_REAL_[A-Z_]+' test/`) : `RALPH_REAL_USAGE`
  (budget, smoke, harness), `RALPH_REAL_CLAUDE` et `RALPH_REAL_MODEL` (contrat, run.sh, smoke). Aucun
  n'est une clé du `.example`. Le seul opt-in qui lit une clé désarmée est `USAGE_TOKEN_CMD`.
- **Le test, même réparé, ne rougirait pas sur une remise illisible.** Il asserte seulement l'absence de
  `UNREADABLE`, et `budget__window` imprime `"6 "` (remise vide) sur la vraie réponse : cette partie
  serait verte. Seule la ligne `seven_day_opus` le ferait rougir.

## Q5 — Le lecteur JSON strict du pack sur la vraie réponse

    bash q5-forge-json-sur-la-reponse.sh

`forge_json` (forge.sh) lit la réponse réelle (rc 0). Il rend `limits.2.kind weekly_scoped`,
`limits.2.scope.model.display_name Fable`, `limits.2.percent 0`, `limits.2.resets_at …+00:00`. Un
`null` sort comme une valeur vide. Mais il **refuse tout le document** sur un `\u` au-dessus d'ASCII
(« *a \u escape above ASCII* », rc 1), et la réponse complète porte de la prose du serveur
(`spend.disclaimer`). S'il est réutilisé tel quel, un tiret cadratin échappé dans une phrase que le
pack ne lit pas rendrait tout l'endpoint illisible. Mesuré : 0 octet non ASCII et 0 `\u` dans la
réponse de 13:28.

## Décisions de Philippe (08/12/2026)

- **Le chiffre** : `utilization`, en pourcentage seul. C'est ce que le client utilise pour décider ;
  `utilization_precise` peut lire « un peu moins de 100 » au mur.
- **La garde « opus »** devient une **garde par modèle** : les lignes `weekly_scoped` de `limits[]`
  dont le nom de modèle (en minuscules) figure dans `MODEL`, surveillées comme `seven_day`.
  `seven_day_opus` n'est plus lu.
- **[120] fusionné dans [119]** : une seule livraison, et le test opt-in qui tourne vraiment en est la
  preuve « run réel ».
- **La trouvaille in-band** (ci-dessous) : un ticket séparé, [122] `needs-triage`.

## Trouvaille → [122]

Le pack lit `status != allowed` comme un refus (`budget_refused` : « *including a status this pack
has never seen* »). Le client énumère `allowed_warning` : la session tourne, et un seuil d'alerte est
passé. Ce que le pack en fait, lu dans le code de `loop.sh` vers les lignes 1457-1484 et 2756-2790, sans
rejeu :
- un échec réel (`failed`, `nothing-delivered`) devient `budget-pause`, sans retry facturé ;
- dans `budget_check`, un refus force la relecture de l'endpoint. Si l'endpoint ne répond pas, ce qui
  est le cas de la config livrée (`USAGE_TOKEN_CMD` vide), le refus du flux bloque : pause jusqu'à
  `resetsAt` sur `five_hour`, arrêt et successeur sur `seven_day`. Bien avant `THRESH_*` ;
- le faux de la suite (`script_refused_session`) écrit `blocked`, une valeur qui n'existe pas ;
- `scheduler__ceilings` ne connaît ni `seven_day_sonnet`, ni `seven_day_overage_included`, ni `overage`.
