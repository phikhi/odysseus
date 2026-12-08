# 119 — Le lecteur de l'endpoint d'usage lit une réponse que le dépôt a inventée

**What to build:** Que `budget_check` lise la réponse **réelle** de `GET /api/oauth/usage`. Aujourd'hui `budget__window` et `budget__epoch` lisent la forme du faux de la suite (`budget_payload`) : `utilization` en fraction, `resets_at` en epoch ou en ISO terminé par `Z`, `seven_day_opus` toujours rempli. La vraie réponse, mesurée le 08/12/2026, a une autre forme.
- `utilization` est un **pourcentage arrondi à l'entier** (`4.0`, avec `utilization_precise` à `3.5`). Une fenêtre à `1.0` est lue **100 %**.
- `resets_at` vaut `2026-12-08T18:00:00.221755+00:00` (microsecondes, `+00:00`) : **illisible**, la remise sort vide.
- `seven_day_opus` vaut `null`. Une limite hebdomadaire par modèle vit dans `limits[]` (`weekly_scoped`, modèle « Fable »).

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/budget.sh`, `.claude/lib/scheduler.sh`, `.claude/ralph.config.sh.example`, `test/budget.bats`, `test/scheduler.bats`, `test/smoke.bats`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - une réponse de la forme réelle (extrait dans `../sondes/validation-reelle/README.md` §2) à `utilization` `1.0` ne bloque pas le run ;
  - à `95.0` sur `five_hour`, le run met en pause jusqu'à l'instant de `resets_at` au lieu de s'arrêter ;
  - à `80.0` sur `seven_day`, le successeur de [09] est armé à cette remise ;
  - et le faux de la suite répond dans cette forme-là, pas dans celle qu'il a aujourd'hui.

## Comments

- **Ouvert par l'unité 1 de la validation réelle** (08/12/2026, `../sondes/validation-reelle/README.md` §2). Mesuré par `../sondes/validation-reelle/u1-endpoint-dusage.sh` (mêmes lecteurs que le test opt-in, config = `.example` livré, `curl` réel, jeton du trousseau validé par Philippe) : `five_hour: 4`, `seven_day: 0`, la remise **vide** après le pourcentage, `seven_day_opus: UNREADABLE`.

- **Les deux défauts, isolés.**
  - `budget__window` : `0.0 → 0`, **`1.0 → 100`**, `2.0 → 2`, `4.0 → 4`, `95.0 → 95`. La règle `u <= 1 ? fraction : pourcentage` tranchait entre deux formes imaginées. La forme réelle est un pourcentage entier, donc `1.0` couvre tout [0,5 ; 1,5) % : le début de **chaque** fenêtre.
  - `budget__epoch` : `…221755+00:00 → rc=1`, `…+00:00 → rc=1`, `…Z → 1796752800`, `….221755Z → 1796752800`. Le `sed` ne retire les fractions que devant `Z`, et `date -j -f '%Y-%m-%dT%H:%M:%SZ'` ne connaît pas `+00:00`.

- **Ce que ça fait à un run.** Lu, pas rejoué ; le rejeu en run entier est l'AC.
  - Fenêtre à `1.0` → `blocked`. Hebdomadaire : arrêt `stop_code=6` (« *the weekly usage limit blocks this run* »). `five_hour` : `budget_span ""` échoue et c'est aussi un arrêt `stop_code=6` (« *its reset is not an instant this run can wait for (none, …)* »).
  - Au vrai mur des 5 h : arrêt au lieu de la pause de [08].
  - Au vrai mur hebdomadaire : `scheduler_arm` reçoit une remise vide, rien n'est armé ([09]).
  - L'arrêt est **dit**, donc ce n'est pas un faux vert. C'est une nuit perdue au premier pour-cent de chaque fenêtre.

- **Le signal in-band n'a pas cette forme**, et c'est sans doute d'où vient le faux. Le `rate_limit_event` du flux réel porte `"utilization": 0.03` (une fraction) et `"resetsAt": 1796752800` (un epoch). Deux sources, deux formes : le lecteur de chacune doit être tenu par sa propre capture.

- **À trancher au tri.**
  - Lire `utilization` comme un pourcentage seulement, ou `utilization_precise` ?
  - Lire `limits[]`, qui porte `percent`, `resets_at`, `kind`, `scope`, plutôt que les clés par fenêtre ?
  - Que devient la garde « opus » quand la limite par modèle s'appelle « Fable » et vit dans `weekly_scoped` ?
  - Le test opt-in exige `seven_day_opus` lisible : à réécrire avec ce ticket, ou avec [120].

- **Lien avec [120]** : tant que le test opt-in saute toujours, rien dans la suite ne peut confirmer ce ticket contre l'endpoint réel. Pas de `Blocked by:`, l'ordre est à fixer au tri.
