# 119 — Le lecteur de l'endpoint d'usage lit une réponse que le dépôt a inventée

**What to build:** Que `budget_check` lise la réponse **réelle** de `GET /api/oauth/usage`, telle que l'endpoint la renvoie au 08/12/2026 et telle que le client `claude` 2.1.336 la décrit. Et que le test opt-in qui la confronte à l'endpoint tourne vraiment ([120], absorbé ici). Aujourd'hui `budget__window` et `budget__epoch` lisent la forme du faux de la suite (`budget_payload`) : `utilization` en fraction, `resets_at` en epoch ou en ISO terminé par `Z`, `seven_day_opus` toujours rempli. Mesuré au tri (`../sondes/triage-119/` Q1) sur la réponse de 13:28 UTC : `seven_day` vaut `1.0` pour 0,6 % réel, il est lu 100 %, et un run lancé avec un jeton s'arrête au premier contrôle, sans successeur (la remise est illisible).

**Blocked by:** None

**Write-surface:** `.claude/lib/budget.sh`, `.claude/lib/scheduler.sh`, `.claude/ralph.config.sh.example`, `test/budget.bats`, `test/scheduler.bats`, `test/smoke.bats`, `test/helpers/harness.bash`, `test/fixtures/` (une capture réduite, si le faux en dérive), `test/mutate.sh`, `docs/frontiere-de-confiance.md`, `.scratch/ralph-pack/issues/120-le-test-opt-in-de-lendpoint-reel-saute-toujours.md` ; `init.sh` et `README.md` seulement si la commande opt-in change de forme

**Status:** resolved

Trié le 08/12/2026 (dernier commentaire). Décisions de Philippe : lire **`utilization` en pourcentage** ; la garde « opus » devient une **garde par modèle** lue dans `limits[]` ; **[120] est fusionné ici** ; la trouvaille in-band va à **[122]**. Les mesures citées viennent de `../sondes/triage-119/` (README, Q1–Q5, `reponse-reduite.json`).

- [x] **Le pourcentage.** `budget__window` lit `utilization` comme un pourcentage, toujours.
  - **La règle disparaît.** Plus de `u <= 1 ? fraction : pourcentage`. Lus désormais : `0.0 → 0`, `1.0 → 1`, `4.0 → 4`, `95.0 → 95`, `100.0 → 100`.
  - **`utilization_precise` n'est pas lu**, et le commentaire dit pourquoi : le client le réserve à l'affichage, parce qu'« *a blocked account can read just under 100 here* » (Q2).
  - **Au-dessus de 100, la fenêtre bloque.** Le chiffre est lu tel quel, sans borne haute, donc il passe tout seuil.
    - Aujourd'hui, `u > 100` est refusé. La fenêtre devient « non surveillée », et le run part si une autre fenêtre a été lue : il passe exactement au mur.
    - Le client documente des valeurs au-delà du plafond (Q2, point 4).
    - C'est une décision du tri, dans le sens prudent ; Philippe peut la contester.
  - **Reste illisible, et n'est jamais lu zéro** : `null`, une valeur négative, non numérique ou absente, une fenêtre absente. Inchangé.
  - **Les seuils ne bougent pas.** `THRESH_5H` et `THRESH_WEEK` restent des fractions, avec leur preflight. Seule la lecture de l'endpoint change.
- [x] **L'instant.** `budget__epoch` lit les formes réelles de `resets_at` : `2026-12-08T18:00:00.308349+00:00`, `2026-12-08T18:00:00+00:00` et `2026-12-08T20:00:00+02:00` rendent toutes `1796752800`.
  - **Les formes d'aujourd'hui gardent leur sens** : `…Z`, `….221755Z`, un epoch entier.
  - **`null` et ce qui n'est pas un instant** rendent un code non nul, sans deviner.
  - **Mesuré (Q3)** : `date -j -f '…%S%z'` lit `+0000` et refuse `+00:00`. Il suffit de retirer les fractions, puis le `:` du décalage, et de passer `Z` en `+0000`. BSD d'abord, GNU (`date -d`) ensuite, comme aujourd'hui.
  - **Le signal in-band** (`resetsAt` en epoch) passe par la même fonction : inchangé.
- [x] **La garde par modèle remplace la garde opus.** `seven_day_opus` n'est plus lu, et `budget__spends_opus` disparaît ou se généralise.
  - **La sélection.** Une ligne de `limits[]` est une limite par modèle quand son `kind` vaut `weekly_scoped` et qu'elle porte un `scope.model.display_name` texte. Le classement se fait sur `kind`, jamais sur un libellé ni sur `group` : c'est la règle du client (Q2, points 2–3).
  - **Ce qui concerne ce run.** La ligne compte quand son nom, en minuscules, figure dans `MODEL` en minuscules : `fable` et `claude-fable-5-1` dépensent « Fable », `sonnet` non.
  - **La lecture.** `percent` suit la règle du pourcentage ci-dessus, `resets_at` celle de l'instant. Le seuil est `THRESH_WEEK`.
  - **Une ligne qui bloque prend le chemin hebdomadaire de `loop.sh`**, qui traite déjà toute fenêtre autre que `five_hour` ainsi : arrêt `6`, successeur [09] armé à sa remise.
    - Le livreur choisit le nom de la fenêtre (par exemple `weekly_scoped`). Ce nom doit entrer dans `scheduler__ceilings` à 604800 s : la table refuse un nom qu'elle ne connaît pas, et le successeur ne serait pas armé.
    - La ligne `seven_day_opus` de la table reste, parce que le signal in-band peut encore la nommer (Q2, point 4, c'est [122]).
  - **Une ligne qui concerne ce run mais reste illisible** est « non surveillée » et se dit une fois, comme une fenêtre absente aujourd'hui. Un `MODEL` qui ne nomme aucune ligne ne dit rien, comme la garde opus face à une nuit haiku.
  - **Le lecteur de `limits[]`, sans jq.** Les lignes portent un objet imbriqué (`scope.model`), donc l'extraction `[^}]*` de `budget__window` ne suffit pas.
    - `forge_json` peut être réutilisé : c'est un appel public d'un lib voisin, permis par `layering.bats`. Il lit la vraie réponse, mais il refuse **tout le document** sur un `\u` au-dessus d'ASCII (Q5). Or la réponse complète porte de la prose du serveur (`spend.disclaimer`), et cette prose ne doit pas pouvoir éteindre la surveillance. Le livreur borne la lecture, ou la mesure, ou écrit un lecteur limité à `limits`.
    - Le commentaire de tête de `budget__window` (« *deliberately tolerant about two things* ») est réécrit dans le même mouvement.
  - **Ce que la garde ne voit pas**, à dire dans le tableau : elle lit un **nom**, pas un modèle résolu. Un alias qui désigne Fable sans le nommer lui échappe, et seul le signal in-band le rattrape, après une session.
  - **Le `.example`** : ses commentaires sur opus (l. 23-25, 167-168) sont réécrits.
- [x] **Le faux parle la forme réelle.**
  - **La forme.** `utilization` en pourcentage avec `utilization_precise` ; `resets_at` en ISO `….ffffff+00:00`, dérivé de l'epoch que le test veut ; `seven_day_opus` et `seven_day_sonnet` à `null` ; `limits[]` avec ses trois lignes, cohérentes avec les fenêtres.
  - **Les faux concernés** : `budget_payload` (`budget.bats`) ; les helpers `sched_weekly_wall` et `sched_all_clear` (`scheduler.bats`) ; les corps écrits à la main dans ces deux fichiers.
  - **La source de la forme** : la capture `../sondes/triage-119/reponse-reduite.json`, en fixture sous `test/fixtures/` ou citée en commentaire, jamais réinventée. Aucune donnée de compte n'est versionnée (`extra_usage`, `spend`, `seven_day_breakdown`).
  - **`smoke.bats:486` et `budget.bats:862`** relisent un corps pour tester le shim ou `-q` ([105]), pas le lecteur. À juger : les migrer, ou dire en commentaire pourquoi non.
  - **Les assertions qui gravaient la forme inventée sont réécrites** : `0.42 → 42`, « *the percent form has a test of its own* », `420 → refused`.
- [x] **Mesuré par des runs entiers** (`run_loop`, pas seulement `pack_run`), avec un corps de la forme réelle :
  - `seven_day` à `1.0` (`utilization_precise` `0.6`) : le run livre son ticket, sans arrêt ni pause ;
  - `five_hour` à `95.0`, avec un `resets_at` ISO `+00:00` quelques secondes plus loin : le run se met en pause jusqu'à cet instant, reprend et livre. Ce cas couvre la pause de [08] et l'arrêt « *not an instant this run can wait for* » ;
  - `seven_day` à `80.0` : arrêt `6`, et successeur armé **à cette remise**. Dans `scheduler.bats`, l'instant passé à `at` est comparé à celui de `resets_at` ;
  - une fenêtre au-dessus de 100, l'autre basse : le run ne part pas ;
  - `MODEL=fable`, ligne Fable à `99` : arrêt `6`, le log nomme la fenêtre par modèle, successeur armé à sa remise. Le jumeau `MODEL=sonnet`, sur le même corps, livre ;
  - **le rouge sur `main` est mesuré** (`20140ff`) pour chaque cas avant la réparation, avec le témoin du même run.
- [x] **[120] : le test opt-in tourne** (absorbé). La commande que l'en-tête du test documente, `RALPH_REAL_USAGE=1 USAGE_TOKEN_CMD='…' bash test/run.sh test/budget.bats -f "real usage endpoint"`, atteint l'endpoint au lieu de sauter.
  - **La commande de jeton survit à `harness__clear_env`.** Le mécanisme est au choix du livreur : la saisir dans `harness_setup` avant le désarmement, sous un nom du harnais, ou un nom opt-in à part (`RALPH_REAL_USAGE_TOKEN_CMD`).
    - Le désarmement des clés du `.example` reste : il est correct.
    - Si la forme documentée change, l'en-tête du test, l'en-tête de `budget.sh`, `init.sh`, `README.md` et le tableau disent la nouvelle.
    - Le recensement de `smoke.bats` (l. 146-152, « *`RALPH_REAL_USAGE`* » seul nom hors recensement) est revu si un nom apparaît dans la source du pack.
  - **La phrase de saut dit la vraie cause.** Opt-in donné sans jeton : elle le dit, sans accuser l'opérateur à tort.
  - **L'assertion lit la forme réelle.**
    - `five_hour` et `seven_day` doivent avoir **un pourcentage ET une remise** non vides. Aujourd'hui seule l'absence de `UNREADABLE` est assertée, et `"6 "` (remise vide) passerait (Q4).
    - Chaque ligne `weekly_scoped` présente doit être lisible.
    - `seven_day_opus` n'est plus exigé.
  - **Lancé dans la session de livraison**, contre l'endpoint réel, avec la commande du trousseau validée par Philippe le 08/12. Le jeton n'est jamais imprimé : on vérifie seulement son préfixe `sk-ant-oat01-`. La sortie est consignée ici : c'est la preuve « run réel » de la livraison.
  - **[120] passe à `resolved`** avec le merge de ce ticket.
- [x] **Le tableau et les en-têtes.** La ligne « *Le run s'arrête avant de cramer l'abonnement* » de `docs/frontiere-de-confiance.md` (l. 56 ; les lignes y font plusieurs Ko, les lire avec `cut`/`fold`) et le paragraphe « *What is verified and what is merely built* » de `budget.sh` sont réécrits.
  - **L'endpoint n'est plus « une hypothèse tant qu'un humain n'a pas lancé ce test ».** Il est mesuré par un test qui tourne, à une date, sur une version de `claude`.
  - **Ce qui ne se mesure pas est dit** : le client tient lui-même la forme pour expérimentale, et la garde par modèle lit un nom.
  - **Le statut in-band** `allowed_warning`, lu comme un refus, est renvoyé à [122], pas fermé ici.
- [x] **DoD.**
  - **Une entrée de `test/mutate.sh` par garantie**, avec le test qui doit rougir :
    - la règle « ≤ 1 = fraction » remise → le run à `1.0` ;
    - fractions ou décalage non retirés dans `budget__epoch` → la pause et le successeur ;
    - « au-dessus de 100 » à nouveau refusé → le run au-dessus de 100 ;
    - la garde par modèle qui ignore `MODEL`, dans les deux sens → les jumeaux fable et sonnet ;
    - le classement sur un libellé au lieu de `kind`, si le lecteur le permet.
  - **Les deux entrées « *08 the opus limit …* »** (l. 2167-2173) sont réécrites sur la nouvelle garde, ou retirées avec leur mesure.
  - **Aujourd'hui, aucune entrée ne couvre les règles du lecteur** : `grep budget__window test/mutate.sh` ne trouve qu'un commentaire (l. 5921). Le test opt-in ne se mute pas hors ligne, et c'est à dire.
  - **`bash test/run.sh` et `bash test/mutate.sh` verts.** Baseline au tri : 1239/0/6 skips · 1355/0.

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

- **Trié le 08/12/2026** (branche `tri-119`, `main` à `20140ff`, `claude` 2.1.336). Mesures : `../sondes/triage-119/README.md`.
  - **Mesuré en plus de l'unité 1.**
    - **Q1, `budget_check` entier sur la réponse de 13:28 UTC.** `seven_day` vaut `1.0` (précis : `0.6`), il est lu 100 % : `blocked`, remise vide, pour `MODEL` sonnet, opus comme fable. Un run lancé à cette minute avec un jeton s'arrête au premier contrôle.
    - **Q2, le binaire décrit son propre schéma.** `utilization` = « *Percentage of the window used, 0-100* », et le client décide sur lui, pas sur `utilization_precise`. Les limites par modèle viennent de `limits[]`, `kind === "weekly_scoped"`, nom du modèle comparé en minuscules. Côté in-band, `utilization` est une fraction qui dépasse 1 au-delà du plafond, et `status` ∈ {`allowed`, `allowed_warning`, `rejected`}.
    - **Q3, les instants.** BSD lit `%z` sans deux-points.
    - **Q4, [120] date de la naissance du test** ([08], `ddc9e32`). C'est le seul opt-in qui lit une clé désarmée. Et son assertion passerait sur une remise vide.
    - **Q5, `forge_json` lit la vraie réponse**, mais refuse tout le document sur un `\u` au-dessus d'ASCII.
  - **Décisions de Philippe** (les quatre options recommandées) :
    - **le chiffre** : `utilization`, en pourcentage seul ; écarté : `utilization_precise` (le client le réserve à l'affichage), et tout lire dans `limits[]` (il faudrait renommer les fenêtres que le scheduler et le signal in-band partagent) ;
    - **la garde** : une garde par modèle sur les lignes `weekly_scoped` ; écartés : la retirer (une nuit `MODEL=fable` au plafond tournerait à vide jusqu'à `STERILE_K`), et bloquer sur toute ligne `weekly_scoped` (une nuit sonnet s'arrêterait sur le plafond Fable, ce que la garde opus évitait) ;
    - **[120] fusionné dans ce ticket** ; écartés : [120] d'abord, et [119] prouvé par une sonde hors harnais puis [120] ;
    - **la trouvaille in-band** dans un ticket à part, [122] `needs-triage`, plutôt qu'ici.
  - **Décision du tri, contestable** : au-dessus de 100, la fenêtre bloque (voir l'AC du pourcentage).
  - **Ce que la livraison doit savoir.**
    - **À lire** : ce ticket en entier, `../sondes/triage-119/README.md`, puis `../sondes/validation-reelle/README.md` §2.
    - **Le code** :
      - `budget.sh` : en-tête, `budget__window`, `budget__epoch`, `budget_check`, `budget__spends_opus` ;
      - `scheduler.sh` : `scheduler__ceilings`, `scheduler_deadline` ;
      - `loop.sh` l. 2756-2790, en lecture seule ;
      - `test/budget.bats` : `budget_payload` l. 41, les tests unitaires l. 108-142, les jumeaux opus l. 277-301, le test réel l. 989 ;
      - `test/scheduler.bats` : l. 61-77 ;
      - `harness.bash` : `harness__clear_env` l. 151, `usage_respond` l. 1790 ;
      - `smoke.bats` : l. 146-152 et 486.
    - **Mesurer le rouge sur `main` avant d'écrire chaque test.**
    - **Le corps tient sur une ligne**, et `budget__window` fait `tr -d ' \t\n'`, ce qui retire aussi les espaces **dans** les chaînes. Pour un `display_name` de plusieurs mots, le comparer à `MODEL` sans ses espaces, ou ne pas passer par là.
    - **`forge_json` rend `null` comme une valeur vide**, comme une chaîne vide.
    - **Le test réel n'a besoin que de `curl`**, pas du binaire `claude`. Le jeton n'est jamais imprimé.
    - **C'est une livraison** : elle compte, et les passes passent à 4/5.
  - **Contraintes écrites ailleurs.**
    - **[120]** : en-tête « absorbé par [119] ». Il ne se livre pas seul, et la livraison de ce ticket-ci le passe à `resolved`.
    - **[122]** : le lecteur du statut in-band, ouvert `needs-triage` avec ce que ce tri a mesuré.
  - **Pour l'unité 2** du plan de validation réelle, rappel : vérifier que ce ticket est livré avant de lancer le run réel.

- **Livré le 08/12/2026** (branche `119-le-lecteur-de-lendpoint-dusage`, `claude` 2.1.336). [120] livré dans la même branche, passé `resolved`.
  - **Le code** (`budget.sh`).
    - `budget__percent` : **la** règle du pourcentage, pour `utilization` comme pour le `percent` d'une ligne. Décimal positif ou nul, arrondi au plus proche (79,6 bloque à 80), sans borne haute ; plafonné à 999999 pour que bash compare un nombre, dans le sens prudent. `null`, négatif, mot, `1e2` : illisible.
    - `budget__window` lit `utilization` brut (jusqu'à la virgule) et le passe à `budget__percent`. `utilization_precise` n'est pas lu, ni seul ni à la place.
    - `budget__epoch` : fraction retirée, `:` du décalage retiré, `Z` → `+0000`, puis `date -j -u -f '%Y-%m-%dT%H:%M:%S%z'` ; GNU (`date -d`) en second, **non mesuré ici** (pas de `gdate` sur cette machine).
    - `budget__limits` : un petit lecteur awk qui suit chaînes et profondeur et rend le texte du seul tableau `limits` du niveau haut. `budget__scoped_rows` le donne à `forge_json` (appel public de `forge.sh`) et rend `<nom>\t<pct> <epoch>` ou `<nom>\t-` par ligne `kind == weekly_scoped` qui nomme un modèle.
    - `budget__spends` remplace `budget__spends_opus` : nom de la ligne en minuscules contenu dans `MODEL` en minuscules.
    - `budget__readings` : ce que le run surveille, dans l'ordre du coût (`seven_day`, lignes par modèle dépensées, `five_hour`). `budget_check` boucle dessus.
  - **Le nom de fenêtre** : `weekly_scoped`, ajouté à `scheduler__ceilings` (604800 s) ; `seven_day_opus` y reste pour le signal in-band. Le log dit `weekly_scoped (Fable) is at 99% …`. `loop.sh` n'a pas bougé : le chemin hebdomadaire prend toute fenêtre autre que `five_hour`.
  - **Décision prise en livrant** : une réponse sans `limits[]` lisible (absent, `null`, ou refusé par `forge_json`) se dit une fois, « *the usage endpoint answered without limits[]* », pour tout `MODEL` : rien ne dit alors quelles lignes il dépense. Un `MODEL` qui ne nomme aucune ligne d'un `limits[]` lisible ne dit rien.
  - **Rouge mesuré sur `main`** (le `.claude/` de `5fcf491`, identique à `20140ff`, sous les tests de la branche, même run) :
    - `budget.bats` 45 tests, **13 rouges** : la capture réelle (« *seven_day is at 100%* », arrêt 6, « *not arming a successor … (none)* ») ; la pause à `95.0` (arrêt « *not an instant this run can wait for (none …)* ») ; le mur hebdomadaire à `80.0` (rien d'armé) ; `104.0` (« *answered without seven_day* », le run livre) ; `MODEL=claude-fable-5-1` à 99 (le run livre) ; la ligne Fable illisible (silence) ; `kind`/`group` et la prose `\u` (le run livre) ; les unitaires (`1.0=[100 …]`, les formes `+00:00` refusées) ; et deux tests de pause existants, rouges par la même remise illisible. **Témoins verts dans le même run** : le jumeau `MODEL=sonnet`, la forme du faux, le cache, tout le classifieur in-band.
    - `scheduler.bats` 46 tests, **18 rouges** : tous ceux qui exigent un successeur, pour une seule cause (remise ISO illisible). Les refus (« *a reset nothing measured* », résidus, programmes plantés) restent verts : sur `main`, au vrai mur hebdomadaire, ils étaient tenus par le fait que **rien ne s'armait jamais**.
    - Le cas sans `limits[]` : `main` rend `state=ok` en silence (sonde sur le `budget.sh` de `main`).
  - **Run réel — la preuve de [120]**, endpoint réel, jeton de la commande du trousseau validée le 08/12 (préfixe `sk-ant-oat01-` vérifié seul, 108 caractères, jamais imprimé ; `grep -c sk-ant` sur les sorties = 0) :

        RALPH_REAL_USAGE=1 USAGE_TOKEN_CMD='sh …/usage-token.sh' \
          bash test/run.sh test/budget.bats -f "real usage endpoint" </dev/null
        14:49 UTC, branche   ✓ the real usage endpoint answers something this pack can read
        même commande, main  - … (skipped: USAGE_TOKEN_CMD is not set: the endpoint needs a bearer token)

    Les chiffres, que le test n'imprime pas quand il passe : `../sondes/livraison-119/endpoint-reel.sh` (mêmes requête et lecteurs), 14:50 UTC, 3045 octets :

        branche  five_hour: [22 1796752800]  seven_day: [3 1797008400]  weekly_scoped: Fable | 0 1797008400
                 MODEL=sonnet / claude-fable-5-1 : state=ok headroom=76
        main     five_hour: [22 ]            seven_day: [3 ]            (aucune remise)

    `limits[]` du jour : `session`, `weekly_all`, `weekly_scoped` (« Fable »), mêmes `kind` et `group` que la capture de 13:28.
  - **Pièges** (aussi dans la mémoire des pièges de harnais) :
    - **bash 3.2 lit de travers `"$(f "{\"a\":1,\"b\":2}")"`** : les guillemets échappés dans une substitution entre guillemets sont mal appariés, l'objet est **brace-expandé**, `printf` reçoit quatre arguments. Mon premier test unitaire était rouge sur `main` pour cette raison (`0.0=[]` puis `=[]`), pas pour la bonne. Mettre le JSON dans une variable d'abord.
    - **Le trousseau ne répond pas sous le `HOME` du harnais** (rc 44) : voir [120].
    - **`local body` de `budget__fetch`** masque une variable `body` de sonde (déjà noté au tri) : `REAL_BODY`.
  - **Écarts de write-surface** : `README.md` (la phrase « *la moitié endpoint … n'a jamais parlé à l'endpoint* » devenait fausse ; la forme de la commande n'a pas changé) ; `.scratch/ralph-pack/sondes/livraison-119/` (la sonde) ; [122] (contraintes). `init.sh` inchangé : sa phrase reste vraie.
  - **`smoke.bats:486` et `budget.bats` (`~/.curlrc`)** : migrés tous les deux vers `usage_payload` ; le premier ne teste que le shim, le second un corps forgé, mais un corps écrit à la main dans une forme inventée est la façon dont tous les lecteurs se sont trompés.
  - **Question 4** (ce qu'hérite la suite) : [122] reçoit `weekly_scoped` dans la table et la question du `rateLimitType` in-band au mur d'une limite par modèle (écrit dans [122]). L'unité 2 (run réel) lit désormais l'endpoint correctement **si** le projet jetable a un `USAGE_TOKEN_CMD` ; sans, la nuit vole sur le seul in-band, et [122] s'applique.
  - **Question 5** (frontière) : rien de neuf qu'une session écrit. Le corps vient de `proc_curl` (`-q`, [105]), `MODEL` de la config scellée. Aucune règle ajoutée au prompt de session. La ligne du tableau est réécrite (« *Le run s'arrête avant de cramer l'abonnement* ») : mesurée, pas garantie ; forme expérimentale ; garde par nom ; lecture bornée ; [122].
  - **Gates** (worktree figé sur `1ff5af6`, le pack livré octet pour octet) : `bash test/run.sh` **1249 tests, 0 failures, 6 skipped** (14:51 → 17:37 UTC ; baseline 1239/0/6 + 10 tests) · `bash test/mutate.sh` **1369 mutations, 0 not ok** (→ 22:10 UTC ; baseline 1355 − 2 entrées opus + 16). Les 16 entrées `08 a per-model limit …`, `119 …` et `120 …` sont `ok` : règle « ≤ 1 = fraction » remise, « > 100 » refusé à nouveau, fraction et `:` du décalage laissés (pause **et** successeur, quatre entrées), classement sur `group`, lecture du corps entier, ligne ou `limits[]` illisible tue, `weekly_scoped` hors de la table, clé du faux perdue, jeton et `HOME` non gardés par le harnais, et les deux sens de `budget__spends`. Le test opt-in réel n'a pas d'entrée : sans réseau ni jeton il saute, une mutation lirait VACUOUS sur un test qui n'a pas tourné (dit dans `mutate.sh`).
