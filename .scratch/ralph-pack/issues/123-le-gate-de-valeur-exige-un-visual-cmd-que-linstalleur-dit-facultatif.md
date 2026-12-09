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

**Status:** ready-for-agent

Trié le 09/12/2026 (dernier commentaire). Décisions de Philippe :
- **`RUN_CMD` est exigé, `VISUAL_CMD` est facultatif** ;
- **l'ordre des deux commandes est documenté et tenu par un test**, pas changé ;
- **l'installeur dit une configuration qui ne fermera pas, et garde rc 0** ;
- **le refus de l'orthographe d'un no-op s'étend à `RUN_CMD` et `VISUAL_CMD`**.

Les mesures citées viennent de `../sondes/triage-123/`.

- [ ] **La règle, en une définition.**
  - Une feature peut fermer quand `RUN_CMD` n'est pas vide, que `VISUAL_REAL_ASSETS=1` et que `spec.md` a été lu. `VISUAL_CMD` n'entre plus dans la condition.
  - **Une fonction publique de `playthrough.sh`** porte la partie configuration et sa phrase (le nom est au choix du livreur, par exemple `playthrough_closable`). Elle ne regarde pas `spec.md`, qui est un fait de la feature et pas de la configuration. `playthrough__configured` l'appelle et y ajoute `spec.md`. Le gate et l'installeur lisent cette définition, et aucune autre.
  - **La phrase `PLAYTHROUGH_UNCONFIGURED` est réécrite.** « *RUN_CMD and VISUAL_CMD are how this project starts its feature and renders it* » disparaît. `RUN_CMD` est la façon dont le projet joue sa feature de bout en bout ; `VISUAL_CMD` est une transcription de plus, facultative.
  - **Tests** (`test/playthrough.bats`) :
    - `RUN_CMD` posé, `VISUAL_CMD` vide, verdict `pass` : exit 0, la feature ferme. **Mesurer le rouge sur `main` d'abord** (attendu : rc 4, « *VISUAL_CMD is missing* », aucune session).
    - `RUN_CMD` vide, `VISUAL_CMD` posé : rc 4, la phrase nomme `RUN_CMD`, aucune session, aucun appel du faux `run`.
    - Le test l. 389 (« *names every key it is missing* ») vide les deux commandes et attend `VISUAL_CMD` dans la sortie. Il devient faux : le réécrire sur ce qui reste exigé.
- [ ] **`VISUAL_CMD` vide ne lance rien, et le dit.**
  - Ni `playthrough__bounded` ni `proc_group_fork` ne reçoivent une chaîne vide (`playthrough.sh:1056`).
  - Le prompt (l. 457) et le document (l. 793) disent « *not declared by this project* » à la place de la transcription. Le statut est `-`, comme pour une commande jamais lancée, et pas `0`.
  - **Test** : `stub_call_count visual` = 0, et le document porte la mention « non déclaré ».
- [ ] **`VISUAL_REAL_ASSETS` garde son nom.** C'est désormais l'affirmation que les commandes posées (`RUN_CMD`, et `VISUAL_CMD` s'il l'est) tournent sur les vrais assets. La prose est réécrite partout où elle ne vise que `VISUAL_CMD` ou « les deux » :
  - la question de l'installeur (`init.sh:507`, « *the two commands above* ») ;
  - le `.example` (l. 452, « *1 = VISUAL_CMD runs against real assets* ») ;
  - le document du playthrough (l. 799, « *its own command* ») ;
  - `docs/frontiere-de-confiance.md:91`.
- [ ] **L'ordre est dit, et un test le tient.**
  - **Mesuré (Q1)** : les deux commandes tournent l'une après l'autre. `RUN_CMD` est arrêté à l'échéance et son groupe balayé avant que `VISUAL_CMD` démarre. Un `VISUAL_CMD` qui interroge le serveur de `RUN_CMD` trouve le port fermé (`curl` rc 7).
  - **La prose dit cette vérité** : chaque commande est autonome, et un `VISUAL_CMD` qui a besoin d'un serveur le lance lui-même. À réécrire :
    - le `.example`, l. 445-450 (« *A `RUN_CMD` that starts a server and never returns is the normal case* », et « *renders the visible surface* ») ;
    - les questions de l'installeur (l. 505-506) ;
    - le prompt du juge (l. 446-451). Il doit dire au juge que `VISUAL_CMD` a tourné après l'arrêt de `RUN_CMD`, sans quoi un échec de connexion se lit comme un trou de câblage.
  - **Le `.example` dit aussi** qu'un serveur arrêté à l'échéance perd ce qu'il n'avait pas encore écrit. Mesuré en Q1 : python hors terminal, transcription vide. Pour l'éviter : `python3 -u`, ou `PYTHONUNBUFFERED=1`.
  - **Test** : un `RUN_CMD` qui dure comme un serveur et un `VISUAL_CMD` qui regarde s'il vit encore. Le document montre qu'il ne vivait plus.
    - Le faux `stub-cmd` peut avoir à apprendre à durer : c'est pourquoi `test/helpers/` est dans la write-surface.
    - Si aucune mutation d'une ligne ne rend les deux commandes concurrentes, le dire dans le ticket plutôt que d'en forcer une.
- [ ] **L'installeur dit une configuration qui ne fermera pas, et garde rc 0.**
  - Dans `init_validate` (`init.sh:1041-1057`), après le rejeu des refus, il appelle la fonction publique sur la configuration qu'il vient d'écrire (le pack déposé est déjà chargé). Si elle refuse, `init__warn` imprime **sa** phrase, par exemple « *no feature can be closed on this configuration — …* ».
  - **Le code de sortie ne change pas.** Installer d'abord et câbler ensuite reste permis. « *every refusal `loop.sh` checks at startup passes* » reste vrai et reste imprimé.
  - **Tests** (`test/install.bats`) :
    - une installation non interactive avec `RUN_CMD=` sort en rc 0, et sa sortie contient la phrase **rendue par le gate**. Le test l'obtient en appelant la fonction du pack déposé ; il ne la retape jamais ;
    - le cas de l'unité 2 (`RUN_CMD` posé, `VISUAL_CMD` vide, `VISUAL_REAL_ASSETS=1`) n'imprime aucun avertissement.
  - **`init__forced_optional`** (l. 410-418) : son commentaire est réécrit. `RUN_CMD` reste parmi les clés dont la réponse vide est permise à l'installation.
  - **Le README** (l. 67-79) : son exemple non interactif (`RUN_CMD= VISUAL_CMD= VISUAL_REAL_ASSETS=0`) installe un projet qui ne fermera jamais. Dire ce que l'installeur répondra, ou changer l'exemple.
- [ ] **Le refus de l'orthographe d'un no-op couvre les commandes du gate de valeur.**
  - Une seule définition de l'orthographe (`true`, `:`, `exit 0`, `/bin/true`, `/usr/bin/true` : `init.sh:522`), partagée par `TEST_CMD`, `RUN_CMD` et `VISUAL_CMD` non vide. Pas trois `case` recopiés.
  - Le refus sort en rc 3, avec un message par clé. Ce message dit ce qu'il n'attrape pas (l'orthographe, pas la propriété), comme celui de `TEST_CMD`.
  - **Tests** : `RUN_CMD=true` est refusé (rc 3) ; `VISUAL_CMD=:` est refusé ; `VISUAL_CMD=` passe. Le test l. 526 sur `TEST_CMD` reste.
- [ ] **Une mutation par garantie** (`test/mutate.sh`). Chaque entrée nomme le test qui doit rougir :
  - retirer la clause `RUN_CMD` de la fonction publique : le test « `RUN_CMD` vide, rc 4 » rougit ;
  - **remettre** la clause `VISUAL_CMD`, une insertion : le test « `RUN_CMD` seul ferme » rougit ;
  - retirer la garde qui ne lance pas un `VISUAL_CMD` vide : le test « non déclaré, aucun appel » rougit ;
  - retirer l'appel de l'installeur : le test d'installation rougit ;
  - remplacer cet appel par la phrase figée d'aujourd'hui : le test d'installation rougit, et c'est ce qui prouve qu'il lit le gate ;
  - retirer `RUN_CMD`, puis `VISUAL_CMD`, de la liste des clés soumises au refus du no-op : le test correspondant rougit.
- [ ] **La frontière.** La ligne de `docs/frontiere-de-confiance.md:91` est réécrite avec la nouvelle portée de `VISUAL_REAL_ASSETS`.
  - Aucune règle n'est ajoutée au prompt du juge : l'ordre des commandes lui est **dit**, pas demandé.
  - La fonction lit la configuration scellée ([24], [31]) dans le pilote, et la configuration déposée dans l'installeur. Aucune des deux n'est un fichier qu'une session écrit.
- [ ] `bash test/run.sh` et `bash test/mutate.sh` sont verts, canari compris. Le harnais pose les deux commandes par défaut (`harness.bash:736-738`) : le canari ne devrait pas bouger, mais il faut le vérifier.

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
