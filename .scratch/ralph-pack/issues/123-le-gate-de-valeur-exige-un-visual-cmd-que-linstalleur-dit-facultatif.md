# 123 — Le gate de valeur exige un `VISUAL_CMD` que l'installeur dit facultatif

**What to build:** Que l'installeur, l'exemple de configuration et le gate de valeur terminal disent **la même règle**, et qu'un projet sans surface visuelle (une CLI, une bibliothèque, un service) sache **à l'installation** si une nuit pourra clore sa feature, plutôt qu'après avoir payé toutes ses sessions.

Aujourd'hui `playthrough__configured` (`.claude/lib/playthrough.sh`) exige `RUN_CMD` **et** `VISUAL_CMD` **et** `VISUAL_REAL_ASSETS=1` **et** `spec.md`. L'installeur dit autre chose :
- `init.sh:505` : « *with RUN_CMD and VISUAL_CMD **both** empty the value gate refuses* » ;
- `init.sh:506`, pour `VISUAL_CMD` : « *Same trade as above* » ;
- `init.sh:414`, en commentaire : « *with both empty the terminal value gate refuses* » ;
- `.claude/ralph.config.sh.example` : « *with the three keys below unset, a feature cannot be closed at all* ».

Mesuré au run réel du 09/12/2026 (unité 2, `../sondes/validation-reelle/README.md`). Avec `RUN_CMD` posé, `VISUAL_CMD` vide et `VISUAL_REAL_ASSETS=1`, l'installeur a dit « *every refusal `loop.sh` checks at startup passes on this project* ». Le run a ensuite livré les trois tickets, tous gates verts, lentilles comprises. Puis « *VISUAL_CMD is missing* », un ticket `04-playthrough-gap-…` `ready-for-human`, et **rc 4**. Le playthrough n'a lancé aucune session.

**Blocked by:** None

**Write-surface:** `init.sh`, `.claude/lib/playthrough.sh`, `.claude/ralph.config.sh.example`, `test/install.bats`, `test/playthrough.bats`, `test/helpers/harness.bash`, `test/helpers/shims/stub-cmd`, `test/mutate.sh`, `README.md`, `docs/frontiere-de-confiance.md`

**Status:** resolved

Trié le 09/12/2026 (dernier commentaire). Décisions de Philippe :
- **`RUN_CMD` est exigé, `VISUAL_CMD` est facultatif** ;
- **l'ordre des deux commandes est documenté et tenu par un test**, pas changé ;
- **l'installeur dit une configuration qui ne fermera pas, et garde rc 0** ;
- **le refus de l'orthographe d'un no-op s'étend à `RUN_CMD` et `VISUAL_CMD`**.

Les mesures citées viennent de `../sondes/triage-123/`.

- [x] **La règle, en une définition.**
  - Une feature peut fermer quand `RUN_CMD` n'est pas vide, que `VISUAL_REAL_ASSETS=1` et que `spec.md` a été lu. `VISUAL_CMD` n'entre plus dans la condition.
  - **Une fonction publique de `playthrough.sh`** porte la partie configuration et sa phrase (le nom est au choix du livreur, par exemple `playthrough_closable`). Elle ne regarde pas `spec.md`, qui est un fait de la feature et pas de la configuration. `playthrough__configured` l'appelle et y ajoute `spec.md`. Le gate et l'installeur lisent cette définition, et aucune autre.
  - **La phrase `PLAYTHROUGH_UNCONFIGURED` est réécrite.** « *RUN_CMD and VISUAL_CMD are how this project starts its feature and renders it* » disparaît. `RUN_CMD` est la façon dont le projet joue sa feature de bout en bout ; `VISUAL_CMD` est une transcription de plus, facultative.
  - **Tests** (`test/playthrough.bats`) :
    - `RUN_CMD` posé, `VISUAL_CMD` vide, verdict `pass` : exit 0, la feature ferme. **Mesurer le rouge sur `main` d'abord** (attendu : rc 4, « *VISUAL_CMD is missing* », aucune session).
    - `RUN_CMD` vide, `VISUAL_CMD` posé : rc 4, la phrase nomme `RUN_CMD`, aucune session, aucun appel du faux `run`.
    - Le test l. 389 (« *names every key it is missing* ») vide les deux commandes et attend `VISUAL_CMD` dans la sortie. Il devient faux : le réécrire sur ce qui reste exigé.
- [x] **`VISUAL_CMD` vide ne lance rien, et le dit.**
  - Ni `playthrough__bounded` ni `proc_group_fork` ne reçoivent une chaîne vide (`playthrough.sh:1056`).
  - Le prompt (l. 457) et le document (l. 793) disent « *not declared by this project* » à la place de la transcription. Le statut est `-`, comme pour une commande jamais lancée, et pas `0`.
  - **Test** : `stub_call_count visual` = 0, et le document porte la mention « non déclaré ».
- [x] **`VISUAL_REAL_ASSETS` garde son nom.** C'est désormais l'affirmation que les commandes posées (`RUN_CMD`, et `VISUAL_CMD` s'il l'est) tournent sur les vrais assets. La prose est réécrite partout où elle ne vise que `VISUAL_CMD` ou « les deux » :
  - la question de l'installeur (`init.sh:507`, « *the two commands above* ») ;
  - le `.example` (l. 452, « *1 = VISUAL_CMD runs against real assets* ») ;
  - le document du playthrough (l. 799, « *its own command* ») ;
  - `docs/frontiere-de-confiance.md:91`.
- [x] **L'ordre est dit, et un test le tient.**
  - **Mesuré (Q1)** : les deux commandes tournent l'une après l'autre. `RUN_CMD` est arrêté à l'échéance et son groupe balayé avant que `VISUAL_CMD` démarre. Un `VISUAL_CMD` qui interroge le serveur de `RUN_CMD` trouve le port fermé (`curl` rc 7).
  - **La prose dit cette vérité** : chaque commande est autonome, et un `VISUAL_CMD` qui a besoin d'un serveur le lance lui-même. À réécrire :
    - le `.example`, l. 445-450 (« *A `RUN_CMD` that starts a server and never returns is the normal case* », et « *renders the visible surface* ») ;
    - les questions de l'installeur (l. 505-506) ;
    - le prompt du juge (l. 446-451). Il doit dire au juge que `VISUAL_CMD` a tourné après l'arrêt de `RUN_CMD`, sans quoi un échec de connexion se lit comme un trou de câblage.
  - **Le `.example` dit aussi** qu'un serveur arrêté à l'échéance perd ce qu'il n'avait pas encore écrit. Mesuré en Q1 : python hors terminal, transcription vide. Pour l'éviter : `python3 -u`, ou `PYTHONUNBUFFERED=1`.
  - **Test** : un `RUN_CMD` qui dure comme un serveur et un `VISUAL_CMD` qui regarde s'il vit encore. Le document montre qu'il ne vivait plus.
    - Le faux `stub-cmd` peut avoir à apprendre à durer : c'est pourquoi `test/helpers/` est dans la write-surface.
    - Si aucune mutation d'une ligne ne rend les deux commandes concurrentes, le dire dans le ticket plutôt que d'en forcer une.
- [x] **L'installeur dit une configuration qui ne fermera pas, et garde rc 0.**
  - Dans `init_validate` (`init.sh:1041-1057`), après le rejeu des refus, il appelle la fonction publique sur la configuration qu'il vient d'écrire (le pack déposé est déjà chargé). Si elle refuse, `init__warn` imprime **sa** phrase, par exemple « *no feature can be closed on this configuration — …* ».
  - **Le code de sortie ne change pas.** Installer d'abord et câbler ensuite reste permis. « *every refusal `loop.sh` checks at startup passes* » reste vrai et reste imprimé.
  - **Tests** (`test/install.bats`) :
    - une installation non interactive avec `RUN_CMD=` sort en rc 0, et sa sortie contient la phrase **rendue par le gate**. Le test l'obtient en appelant la fonction du pack déposé ; il ne la retape jamais ;
    - le cas de l'unité 2 (`RUN_CMD` posé, `VISUAL_CMD` vide, `VISUAL_REAL_ASSETS=1`) n'imprime aucun avertissement.
  - **`init__forced_optional`** (l. 410-418) : son commentaire est réécrit. `RUN_CMD` reste parmi les clés dont la réponse vide est permise à l'installation.
  - **Le README** (l. 67-79) : son exemple non interactif (`RUN_CMD= VISUAL_CMD= VISUAL_REAL_ASSETS=0`) installe un projet qui ne fermera jamais. Dire ce que l'installeur répondra, ou changer l'exemple.
- [x] **Le refus de l'orthographe d'un no-op couvre les commandes du gate de valeur.**
  - Une seule définition de l'orthographe (`true`, `:`, `exit 0`, `/bin/true`, `/usr/bin/true` : `init.sh:522`), partagée par `TEST_CMD`, `RUN_CMD` et `VISUAL_CMD` non vide. Pas trois `case` recopiés.
  - Le refus sort en rc 3, avec un message par clé. Ce message dit ce qu'il n'attrape pas (l'orthographe, pas la propriété), comme celui de `TEST_CMD`.
  - **Tests** : `RUN_CMD=true` est refusé (rc 3) ; `VISUAL_CMD=:` est refusé ; `VISUAL_CMD=` passe. Le test l. 526 sur `TEST_CMD` reste.
- [x] **Une mutation par garantie** (`test/mutate.sh`). Chaque entrée nomme le test qui doit rougir :
  - retirer la clause `RUN_CMD` de la fonction publique : le test « `RUN_CMD` vide, rc 4 » rougit ;
  - **remettre** la clause `VISUAL_CMD`, une insertion : le test « `RUN_CMD` seul ferme » rougit ;
  - retirer la garde qui ne lance pas un `VISUAL_CMD` vide : le test « non déclaré, aucun appel » rougit ;
  - retirer l'appel de l'installeur : le test d'installation rougit ;
  - remplacer cet appel par la phrase figée d'aujourd'hui : le test d'installation rougit, et c'est ce qui prouve qu'il lit le gate ;
  - retirer `RUN_CMD`, puis `VISUAL_CMD`, de la liste des clés soumises au refus du no-op : le test correspondant rougit.
- [x] **La frontière.** La ligne de `docs/frontiere-de-confiance.md:91` est réécrite avec la nouvelle portée de `VISUAL_REAL_ASSETS`.
  - Aucune règle n'est ajoutée au prompt du juge : l'ordre des commandes lui est **dit**, pas demandé.
  - La fonction lit la configuration scellée ([24], [31]) dans le pilote, et la configuration déposée dans l'installeur. Aucune des deux n'est un fichier qu'une session écrit.
- [x] `bash test/run.sh` et `bash test/mutate.sh` sont verts, canari compris. Le harnais pose les deux commandes par défaut (`harness.bash:736-738`) : le canari ne devrait pas bouger, mais il faut le vérifier.

## Comments

- **Ouvert par l'unité 2 de la validation réelle** (09/12/2026). Projet jetable `~/Sites/ralph-u2-jetable`, une CLI Python, trois tickets, `claude` 2.1.336, pack à `9d00698`. Le document du playthrough (`docs/playthroughs/convertisseur.md` du projet jetable) porte `**Verdict:** refused` et deux transcripts vides (« *exit -* ») : `RUN_CMD` n'a pas tourné non plus.

- **Le contournement naturel est celui que le pack combat.** Un opérateur dont le projet n'a rien à « rendre » et qui veut voir sa feature close écrira `VISUAL_CMD=true`, ou une commande qui n'affiche rien. L'installeur refuse l'orthographe d'un no-op pour `TEST_CMD` (`true`, `:`, `exit 0`…) et pas pour `VISUAL_CMD`. C'est le « vert sans rien prouver » que la confirmation forcée existe pour arrêter.

- **À trancher au tri.**
  - La règle elle-même : les deux commandes exigées (et alors corriger la prose, et faire dire à l'installeur qu'une feature sans `VISUAL_CMD` ne fermera jamais) ? Ou bien l'une des deux suffit (et alors le playthrough doit savoir rejouer un parcours avec `RUN_CMD` seul, ce qui est le cas d'une CLI) ?
  - Que vaut `VISUAL_REAL_ASSETS=1` quand `VISUAL_CMD` est vide ? Le texte en fait une déclaration sur « *the two commands above* ».
  - L'installeur doit-il rejouer `playthrough__configured` sur la configuration qu'il vient d'écrire, comme il rejoue les refus de démarrage ? Ce n'est pas un refus de démarrage (le run tourne et livre), mais c'est une issue connue d'avance.

- **Trié le 09/12/2026** (branche `tri-123`, `main` à `fabb7f9`). Mesures : `../sondes/triage-123/README.md`. Rien n'a été édité sous `.claude/` ni `test/`.
  - **Mesuré au tri.**
    - **Q1, les deux commandes ne tournent pas ensemble.** La sonde `q1-visual-cmd-apres-run-cmd.sh` rejoue les deux `playthrough__bounded` de `playthrough_close` dans l'ordre, avec un serveur HTTP comme `RUN_CMD` et `curl` comme `VISUAL_CMD`. Résultat : `RUN_CMD` rc 143 à l'échéance ; `VISUAL_CMD` rc 7, « *Couldn't connect to server* ». Le cas que le `.example` appelle normal ne marche pas.
    - **Et la transcription du serveur est vide** : python bufferise hors terminal, et le TERM perd le tampon.
    - **Ce que les tests ne tenaient pas** : aucun test ne couvrait « `RUN_CMD` posé, `VISUAL_CMD` vide », et aucune mutation ne visait la clause `VISUAL_CMD`. Le défaut a donc pu vivre entre une prose et un code qui ne se lisaient pas.
  - **Décisions de Philippe** (les quatre options recommandées) :
    - **la règle** : `RUN_CMD` est exigé, `VISUAL_CMD` facultatif, et `VISUAL_REAL_ASSETS` garde son nom. Écartés : « l'une des deux suffit » (deux cas à tenir, et un projet sans `RUN_CMD` n'a pas de parcours de bout en bout) ; « les deux exigées » (une CLI inventerait un `VISUAL_CMD`, ce qui ramène le contournement `true`) ;
    - **l'ordre** est documenté ici, et un test le tient. Écarté : les faire tourner ensemble dans un ticket [125], ce qui demanderait un signal « prêt » et de la concurrence dans le gate ;
    - **l'installeur** dit la configuration qui ne fermera pas, en rc 0, avec la fonction même du gate. Écartés : le refus (installer d'abord et câbler ensuite doit rester possible) ; une ligne de plus au démarrage de `loop.sh` ;
    - **le no-op** : refus de l'orthographe étendu à `RUN_CMD` et `VISUAL_CMD`, une seule définition.
  - **Ce que la livraison doit savoir.**
    - **À lire** : ce ticket en entier, `../sondes/triage-123/README.md`, et `../sondes/validation-reelle/README.md` § Unité 2.
    - **Le code** :
      - `playthrough.sh` :
        - l'en-tête l. 58-69 (« *`RUN_CMD` and `VISUAL_CMD` come from the sealed configuration* », « *cannot close a feature at all* ») ;
        - le prompt, l. 416-512 ;
        - le document, l. 786-800 ;
        - `playthrough_close`, l. 1032-1062 ;
        - `playthrough__configured`, l. 1235-1248 ;
      - `init.sh` :
        - `init__forced_optional`, l. 410-418 ;
        - les questions, l. 505-507 ;
        - le no-op, l. 516-526 ;
        - `init_validate`, l. 1041-1057 ;
        - `init__load_pack`, l. 254 ;
      - `.example`, l. 429-463 ;
      - `README.md`, l. 67-79 ;
      - `test/playthrough.bats`, l. 370-399 ;
      - `test/install.bats`, l. 526 ;
      - `harness.bash`, l. 734-738.
    - **Mesurer le rouge sur `main` avant d'écrire chaque test.**
    - **Piège de sonde.** Une sonde hors harnais qui source les libs doit appeler `gate_path_preflight` puis `proc_channel_preflight` avant d'ouvrir un canal. Sinon tout canal est refusé, avec rc 1 en 0 s et une transcription vide : on dirait une commande qui n'a pas tourné.
    - **Le juge lit le prompt, pas cette prose.** Une phrase du `.example` qui dit l'ordre ne l'apprend pas au juge. C'est pourquoi le prompt le dit aussi.
    - **C'est une livraison** : elle compte, et les passes passent à **5/5**. La passe transversale est due juste après, dans une session à elle.
  - **Ce qu'hérite la suite.** La fonction publique devient **la** définition de « cette configuration peut clore une feature ». Toute clé future du gate de valeur y entre, et nulle part ailleurs : l'installeur et le gate la lisent tous les deux. Aucune contrainte n'est à écrire dans un autre ticket ouvert. [124] touche au témoin de capacité, pas à cette configuration.

- **Livré le 09/12/2026** (branche `123-run-cmd-exige-visual-cmd-facultatif`, commit `3c70576`).
  - **Le code.**
    - `playthrough.sh` : `playthrough_closable` est **la** définition (`RUN_CMD` non vide, `VISUAL_REAL_ASSETS=1`). Elle pose `PLAYTHROUGH_UNCLOSABLE_KEYS` (les clés) et `PLAYTHROUGH_UNCLOSABLE` (la phrase). Les clés sont séparées de la phrase pour que le gate ajoute `spec.md` à la même liste : `playthrough__configured` appelle la fonction publique, ajoute `spec.md`, et rend la phrase par `playthrough__unclosable`, le seul constructeur. La phrase est réécrite : « *RUN_CMD is how this project plays its feature end to end, and the one command the value gate requires; VISUAL_CMD is optional…* ».
    - `playthrough_close` : un `VISUAL_CMD` vide n'atteint ni `playthrough__bounded` ni `proc_group_fork`, et son statut est `-`. Le prompt et le document impriment `### VISUAL_CMD — not declared by this project — exit -` suivi d'une phrase (`PLAYTHROUGH_UNDECLARED`, `PLAYTHROUGH_UNDECLARED_WHY`, une seule rédaction pour les deux lecteurs).
    - Le prompt du juge dit l'ordre : « *They ran one after the other, never together: VISUAL_CMD began only after RUN_CMD had been stopped… not a hole in the feature.* » C'est un fait qu'on lui dit, pas une règle qu'on lui demande.
    - `init.sh` : `init__noop_refused` (`TEST_CMD RUN_CMD VISUAL_CMD`), `init__is_noop` (l'orthographe, une seule fois), `init__noop_cost` (le message par clé). `init_validate` appelle `playthrough_closable` après le rejeu des refus, dans les deux branches, et imprime « *no feature can be closed on this configuration, and a run only says so after its last ticket: <phrase du gate>* ». Son code de retour ne change pas.
    - Prose réécrite : l'en-tête de `playthrough.sh`, le `.example` (ordre, serveur autonome, `python3 -u`/`PYTHONUNBUFFERED=1`, portée de `VISUAL_REAL_ASSETS`), les trois questions de l'installeur, le commentaire de `init__forced_optional`, le README, et la frontière (l. 91, plus « une ou deux transcriptions » l. 92).
  - **Décisions prises en livrant.**
    - **L'ordre n'est pas écrit dans le document.** Dans les chemins refusés, où rien n'a tourné, « *the two ran one after the other* » serait faux. Il est dit au juge, dans le `.example` et à l'installeur.
    - **Le statut `-` est celui que `playthrough_close` décide**, et pas une constante du rendu. C'est ce qui fait tenir la garde par le test : sans elle, le document dit `exit 0`. `stub_call_count visual` = 0 est vrai **trivialement** quand `VISUAL_CMD` est vide, puisque rien ne nomme le faux `visual`. L'assertion est gardée parce que l'AC la demande, mais ce n'est pas elle qui tient la garde.
    - **Le README** : l'exemple non interactif devient `RUN_CMD="npm run demo" VISUAL_CMD= VISUAL_REAL_ASSETS=1`, et un paragraphe dit la règle, l'ordre, et ce que l'installeur répond à une configuration qui ne fermera pas.
    - **L'ordre des clés du `.example` est inchangé** (`VISUAL_CMD`, `VISUAL_REAL_ASSETS`, `RUN_CMD`). Seule la prose a bougé ; chaque commentaire dit « *Required* » ou « *Optional* ».
  - **Rouge mesuré sur `main`** (les tests de la branche sur le `.claude/` et l'`init.sh` de `3ecbc66`, avant toute réparation) : 8 rouges sur les 9 tests écrits (8 nouveaux, 1 réécrit), chacun lu.
    - « *names every key… VISUAL_CMD is not one* » : `main` liste `— RUN_CMD VISUAL_CMD VISUAL_REAL_ASSETS is missing`.
    - « *RUN_CMD alone closes* » et « *VISUAL_CMD left empty runs nothing* » : rc 4, « *VISUAL_CMD is missing* ». C'est le défaut de l'unité 2.
    - « *no RUN_CMD closes nothing* » : rc 4 et aucune session sur `main` aussi (la règle y tenait déjà). Le test rougit seulement sur `playthrough_closable: command not found`. Il garde la règle, et la mutation le prouve.
    - « *a server RUN_CMD started is gone* » : sur `main` la sonde dit déjà `already gone` (l'ordre tenait déjà) ; seul le prompt muet rougit.
    - installeur, phrase du gate : `playthrough_closable: command not found`.
    - no-op `RUN_CMD=true` et `VISUAL_CMD=:` : installés en rc 0.
    - Le 9ᵉ test (`RUN_CMD` sans `VISUAL_CMD` : aucun avertissement) est vert sur `main`, ce qui est attendu : c'est le témoin contre un avertissement de trop.
  - **Mutations** : neuf entrées `123 …`, et l'entrée `11 a project that never claimed real assets…` réancrée sur la nouvelle ligne. Toutes `ok` en ciblé.
    - **La concurrence a une mutation d'une ligne** : `|| runrc=$?` → `&` sur l'appel de `RUN_CMD`. Mesurée à la main, la sonde du test lit `probe: the server was still up`.
    - La première assertion qui cassait était alors `listening` : la transcription est perdue dans le fond. Les assertions ont été réordonnées pour que le rouge parle de l'ordre.
  - **Run réel** (`../sondes/livraison-123/`).
    - `s1-installeur-reel.sh` : le vrai `init.sh` sur un projet jetable (une CLI python), hors harnais.
      - (a) `RUN_CMD=` : rc 0, `loop.sh` déposé, « *every refusal … passes* », puis l'avertissement. La phrase est identique **à l'octet** à celle que rend la fonction du pack déposé (`grep -F`).
      - (b) le cas de l'unité 2 : rc 0, aucun avertissement.
      - (c) `RUN_CMD=true` et (d) `VISUAL_CMD=:` : rc 3, rien déposé.
    - `s2-ordre-dit-au-juge.sh` : q1 rejouée sur le code livré avec `python3 -u` : `RUN_CMD` rc 143, `VISUAL_CMD` rc 7 (« *Couldn't connect to server* »). La transcription du serveur **n'est plus vide** (« *Serving HTTP on 127.0.0.1…* ») : le conseil du `.example` est mesuré. Le prompt rendu porte le paragraphe de l'ordre, et la variante sans `VISUAL_CMD` porte `not declared by this project — exit -`.
    - **Non rejoué** : une session réelle du juge. Le gate de valeur n'a tourné qu'avec le faux `claude`, parce que ce chemin coûte un run réel complet (frontière à vider). La prochaine passe transversale peut rejouer l'unité 2 sur le pack livré.
  - **Écarts de write-surface.**
    - **Non touchés** : `test/helpers/harness.bash` et `test/helpers/shims/stub-cmd`. Le test d'ordre écrit son serveur et sa sonde dans `$SHIM_STATE`, et `stub-cmd` n'a pas eu à apprendre à durer.
    - **Ajouté** : `.scratch/ralph-pack/sondes/livraison-123/`.
  - **Pièges.**
    - Une phrase du prompt coupée sur deux lignes de `printf` : une assertion sur la phrase entière ne la trouve jamais. Asserter une ligne.
    - Une mutation qui envoie `RUN_CMD` en fond fait d'abord rougir l'assertion sur sa transcription, pas celle sur l'ordre. Mettre en tête l'assertion qui porte la garantie.
  - **Question 4** (ce qu'hérite la suite). `playthrough_closable` est la définition de « cette configuration peut clore une feature » : toute clé future du gate de valeur y entre, et nulle part ailleurs. `init__noop_refused` est la liste des commandes dont l'orthographe d'un no-op est refusée : une commande de projet ajoutée au pack y entre. Aucune contrainte n'est à écrire dans un ticket ouvert : [121] touche le `.example` pour les connecteurs, pas cette section.
  - **Question 5** (frontière). Rien de neuf qu'une session écrit. La fonction lit la configuration scellée dans le pilote et la configuration déposée dans l'installeur. Aucune règle n'est ajoutée au prompt du juge : l'ordre lui est **dit**. La ligne du tableau est réécrite.
  - **Gates** (worktree figé sur `3c70576`, le pack livré octet pour octet ; machine mise en veille la nuit, d'où les durées).
    - `bash test/run.sh` : **1257 tests, 1 failure, 6 skipped** (09/12, 12:49 → 16:05 UTC). La baseline était 1249/0/6 ; [123] ajoute 8 tests (9 écrits, dont 1 réécrit : le test l. 389).
    - **Le rouge n'est pas de [123]** : `test/proc.bats:79` (« *a deadline gives up the moment the shell that armed it is gone* »).
      - Il est rouge 3/3 en isolé sur la branche, et 2/2 sur un worktree de `main` (`3ecbc66`), où `proc.sh`, `test/proc.bats` et `test/helpers/` sont identiques.
      - C'est une course mesurée : le `kill -9` tombe avant que le compte à rebours ait pris son propriétaire, qui devient launchd.
      - **Ouvert en [125]** (`needs-triage`). Sur décision de Philippe, [123] est livré avec ce rouge consigné comme préexistant.
    - `bash test/mutate.sh` : **1378 mutations, 0 not ok** (09/12 16:05 → 10/12 09:49 UTC ; baseline 1369/0, plus 9). L'entrée `36 a countdown serves out a run that is gone` y est `ok` **gratuitement**, puisque son test est rouge sans mutation. Elle est à rejouer après [125].
    - Le canari est vert. Les tests du harnais qui posent les deux commandes par défaut n'ont pas bougé.
