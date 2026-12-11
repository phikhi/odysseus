# 127 — L'installeur lit les réponses et les défauts, jamais la config du projet

**What to build:** Qu'une réinstallation du pack (le chemin de mise à jour : « *a project installing a newer checkout* », `init.sh`) dise à l'opérateur ce que **le run lira**, c'est-à-dire la configuration qu'elle garde. Aujourd'hui, elle décrit les réponses qu'on lui a tapées et qu'elle n'écrit nulle part. Et qu'elle n'exige pas, en non interactif, des valeurs qu'elle va ignorer. Même chose pour `init.sh sweep`, qui taille les reçus sur un défaut au lieu de la config du projet.

**Le défaut.**
- `init.sh` garde `.claude/ralph.config.sh` (« *kept the existing .claude/ralph.config.sh — never overwritten* »).
- En non interactif, il exige pourtant que chaque valeur forcée soit **retapée** sur la ligne de commande. Sans elles : rc 3 (« *not a terminal, so these values cannot be confirmed by a human and must be spelt on the command line* »). Au terminal, il pose les dix questions et propose les défauts du `.example`, pas les valeurs gardées.
- Ces réponses sont dans l'**environnement** de l'installeur. La config déposée lit ses clés en `${CLÉ:-défaut}`. Donc tout ce que l'installeur évalue après avoir sourcé la config voit **les réponses, pas la config**. C'est le cas de `init_validate`, donc de la phrase de [123] (`playthrough_closable`) et des refus de `loop.sh`.
- Le reste vient des réponses directement (`init__answer_of`) ou, à défaut, du `.example` (`init__effective`) : les notes de fin, le répertoire du tracker provisionné, **le bloc de `CLAUDE.md`**, **la rétention des reçus**.

**Mesuré le 10/12/2026** (passe : `../sondes/passe-10-12/q2-la-reinstallation.sh` ; tri : `../sondes/triage-127/q1-ce-que-la-reinstallation-lit.sh`, vrai installeur, projets jetables, `main` à `3caf044`) :

| Cas | Ce que dit ou fait l'installeur | Ce que lit un run lancé ensuite |
|---|---|---|
| **R1** : installé avec `RUN_CMD` vide (la phrase de [123] est dite), réinstallé en tapant un `RUN_CMD` | rc 0, **aucune** phrase « *no feature can be closed* » | `RUN_CMD=[]` → rc 4 après le dernier ticket : **le défaut de [123], rouvert par la mise à jour** |
| **R2** : installé avec `FEATURE=demo`, réinstallé en tapant `FEATURE=autre` | « *provisioned .scratch/autre/issues* », annonce `.scratch/autre/`, et **réécrit le bloc de `CLAUDE.md`** — fichier scellé que chaque session lit — avec `.scratch/autre/` | `FEATURE=[demo]` : une session cherchera ses tickets là où le run ne les lit pas. Les deux répertoires sont sur le disque |
| **R0** : réinstallé sans réponse | rc 3 : les **dix** valeurs forcées (`FEATURE` … `WORKTREE_PROVISION`), pour une config qu'il ne touchera pas | — |
| **R3** : réinstallé **au terminal**, Entrée à chaque question | dix questions ; propose `FEATURE []`, `SCHEDULER [auto]`, `VISUAL_REAL_ASSETS [0]` ; rc 3 « *FEATURE was left empty* » | `demo`, `none`, `1` : les valeurs gardées ne sont jamais montrées |
| **R4** : config `RECEIPTS_RETENTION_DAYS=365`, un reçu de 60 jours, réinstallation avec balayage | « *pruned 1 receipt(s) older than RECEIPTS_RETENTION_DAYS=30* » | `365` ; le reçu est **supprimé**, et `receipts/` est ignoré par git : **perdu** |
| **R4b** : même projet, `init.sh sweep --target .` (la commande « entre deux runs » du README) | même phrase, 30 jours | reçu **supprimé** : pas seulement la réinstallation |
| **R5** : config qui pose `USAGE_TOKEN_CMD` | « *USAGE_TOKEN_CMD is empty…* » | posé |
| **R6** : config éditée à la main en `${TYPECHECK_CMD:-''}`, réinstallée en tapant `TYPECHECK_CMD=none` | « *every refusal `loop.sh` checks at startup passes* » | `gate_preflight` rc 1, « *TYPECHECK_CMD is empty* » → exit 2 |

R5 avait été vu sur le vrai projet de l'unité 2, en réinstallant le pack livré pour la passe.

**Ce qui l'a laissé passer.** [123] a écrit « `init_validate` l'appelle sur la config déposée ». C'est vrai à la première installation, où la config **est** les réponses. Aucune sonde n'a réinstallé : `livraison-123/s1` installe quatre projets neufs. La suite réinstalle une fois, avec **les mêmes** réponses (`test/install.bats:182`, « *installing twice leaves one block, one config and one set of markers* »), donc la config gardée et les réponses disent la même chose. Aucun test ne pose `RECEIPTS_RETENTION_DAYS` ailleurs qu'à son défaut.

**Blocked by:** None

**Write-surface:** `init.sh`, `test/install.bats`, `test/mutate.sh`, `README.md`

**Status:** resolved

Trié le 10/12/2026 (dernier commentaire). Décisions de Philippe :
- **la config gardée est la seule source de l'installeur quand elle existe**, lue comme un run la lit ;
- **les réponses ne sont ni exigées ni posées** quand la config est gardée ; une réponse qui diffère est dite, puis ignorée, en rc 0 ;
- **une clé que la config gardée n'affecte pas est nommée** comme un refus de démarrage, en rc 0 ;
- **`init.sh sweep` (R4b) est absorbé** ici.

Les mesures et les numéros de ligne viennent de `../sondes/triage-127/README.md` (`main` à `3caf044`).

- [x] **Une lecture de la config gardée, et une seule fonction pour la lire.**
  - Quand `.claude/ralph.config.sh` existe dans la cible, l'installeur la source **une fois**, après la prise du verrou et avant `init_preflight`. Il le fait dans un sous-shell d'où **chaque clé du `.example` de la source** a été retirée (`env -u`, ou `unset` avant le `.`). `HOME` et `PATH` restent. Les valeurs sont gardées dans une variable du pilote, sur le modèle de `INIT_ANSWERS`.
  - Une fonction (nom au choix) rend **la valeur qu'un run lira** : la valeur gardée quand il y a une config, sinon ce que rend `init__effective` aujourd'hui. Chaque lecture du recensement ci-dessous passe par elle. `init__answer_of` ne reste lu que par l'écriture de la première installation (`init_config`) et par `init_config_check`.
  - **Recensement au tri** (`grep -n 'init__effective\|init__answer_of' init.sh`). Le livreur le **re-dérive** au lieu de le croire : un site oublié rouvre le défaut.

    | Site | Clé(s) | Cas |
    |---|---|---|
    | `init_preflight` l. 373 | `USAGE_TOKEN_CMD` | R5 |
    | `init_confirmations` l. 515-575 | les dix forcées, `GUARDED_PATHS`, `LANG_EXEMPT_PATHS` | R0, R3 |
    | l. 577-596 | `RETRO_MODEL`, `LENSES`, `MAX_PARALLEL`, `FEATURE`, `TRACKER_BACKEND` | R2 (note) |
    | `init_dirs` l. 723-724 | `FEATURE`, `TRACKER_BACKEND` | R2 |
    | `init_claude_md` l. 986-987 | `FEATURE`, `TRACKER_BACKEND` | R2 |
    | `init_sweep` l. 1178-1179 | `RECEIPTS_RETENTION_DAYS`, `FEATURE` | R4, R4b |
    | `init_validate` l. 1074-1098 | toutes | R1, R6 |

  - **Première installation : rien ne change.** Sans config, la fonction rend la réponse, sinon le défaut. Tous les tests de première installation existants restent verts sans être retouchés.
- [x] **`init_validate` juge la config comme un run.** (R1, R6)
  - Avant `init__load_pack "$INIT_TARGET/.claude"` (l. 1076), chaque clé du `.example` est retirée du shell de l'installeur. Les refus dérivés de `loop.sh` et `playthrough_closable` voient donc la config gardée. À la première installation, la config écrite porte les réponses : même résultat qu'aujourd'hui.
  - **Tests** (`test/install.bats`). Pour chacun, **mesurer le rouge sur `main` d'abord** :
    - R1 : installé avec `RUN_CMD=`, réinstallé avec un `RUN_CMD` tapé. La sortie contient la phrase **rendue par le gate** : le test l'obtient en appelant la fonction du pack déposé, comme le test de [123], sans la retaper ;
    - R6 : config éditée dans sa forme en `${TYPECHECK_CMD:-''}`, réinstallée avec `TYPECHECK_CMD=none`. La sortie contient le refus de `gate_preflight` et « *the refusals above…* », jamais « *every refusal … passes* ».
- [x] **Le tracker, le bloc et les notes nomment le `FEATURE` gardé.** (R2, R5)
  - Réinstallation avec `FEATURE=autre` sur une config `demo` :
    - aucun `.scratch/autre` n'est créé ;
    - `CLAUDE.md` est inchangé à l'octet près (`git diff --quiet -- CLAUDE.md` après un commit de la 1re installation) ;
    - la note du tracker dit `.scratch/demo/`.
  - R5 : une config qui pose `USAGE_TOKEN_CMD` ne fait pas dire « *USAGE_TOKEN_CMD is empty* » à la réinstallation. Une config qui le laisse vide le fait encore dire.
  - **Tests** : les deux, en rouge sur `main` d'abord.
- [x] **Le balayage taille sur la rétention de la config.** (R4, R4b)
  - `init_sweep` prend `RECEIPTS_RETENTION_DAYS` et `FEATURE` par la nouvelle fonction. C'est aussi vrai pour `init.sh sweep` (l. 1291), qui charge le pack de la cible mais lit aujourd'hui le défaut du `.example`.
  - **Tests** : config `RECEIPTS_RETENTION_DAYS=365`, un reçu de 60 jours et un de 400 jours sous `receipts/<feature>/` (`touch -t`), `TMPDIR` du test.
    - **Réinstallation avec balayage** : le reçu de 60 jours reste, celui de 400 est taillé. Asserter **les deux**, sinon un balayage qui ne taille plus rien passe le test.
    - **`init.sh sweep`** : même config, mêmes deux reçus, même résultat.
    - **Sans config** : `init.sh sweep` garde le défaut (30) et le dit.
- [x] **Les réponses ne sont ni exigées ni posées quand la config est gardée.** (R0, R3)
  - **Non interactif sans aucune réponse** : rc 0 (aujourd'hui rc 3). Le pack est déposé et « *kept the existing…* » est dit.
  - **Au terminal** : aucune question. **Test au pty** : `script -q /dev/null bash init.sh …`, forme BSD mesurée par R3. La sortie ne contient aucune ligne `  FEATURE [`. La suite n'a aucun test au terminal aujourd'hui. Si `script` manque à la machine du test, faire un `skip` qui le dit, **hors du canari**.
  - **Le rapport affiche les dix valeurs forcées** (`init__forced_required` + `init__forced_optional`) lues dans la config gardée, comme vues et non confirmées. La confirmation a eu lieu à la première installation.
  - **Une réponse donnée qui diffère de la valeur gardée** est dite, une ligne par clé, en rc 0. Par exemple : « *FEATURE=autre was given; the kept .claude/ralph.config.sh says demo, and that is what a run launched without it in its environment reads — edit the config to change it* ». Cela vaut pour **toute** clé du `.example` présente dans l'environnement (celles que `init__snapshot_env` relève), pas seulement les dix. Une réponse égale à la valeur gardée ne dit rien.
  - **Tests** : R0 rc 0, avec les dix valeurs gardées dans la sortie ; R2 avec la ligne `FEATURE` ; une réinstallation avec les mêmes réponses (le test l. 182) n'a aucune ligne de ce genre.
- [x] **Les contrôles de valeur portent sur la config gardée, et sont dits en rc 0.** C'est une conséquence des deux premières décisions, déduite au tri.
  - Les contrôles concernés : une clé requise vide, l'orthographe d'un no-op (`TEST_CMD`, `RUN_CMD`, `VISUAL_CMD`), `.` pour `GUARDED_PATHS` / `LANG_EXEMPT_PATHS`.
  - **À la réinstallation**, ils portent sur la valeur gardée, jamais sur une réponse. Ils impriment **la même phrase** qu'à la première installation, par `init__warn`, en rc 0, comme les refus de `init_validate` : l'installeur n'écrit pas cette valeur.
  - **À la première installation**, rc 3 comme aujourd'hui (tests l. 526, 593…).
  - **Test** : config éditée en `${TEST_CMD:-'true'}`, réinstallée en tapant `TEST_CMD="stub-cmd tests"`. Résultat attendu : rc 0 et la phrase du no-op. La réponse ne la masque pas.
- [x] **Une clé que la config gardée n'affecte pas est nommée.**
  - **Mesuré au tri : zéro aujourd'hui.** Le `.example` déclare 65 clés, et chaque ligne d'affectation est identique depuis `2aa5d84` (14/09/2026, naissance de l'installeur).
  - Le cas arrivera le jour où un ticket ajoute une clé. Un run source la config **seule** (`loop.sh:84`) sous `set -euo pipefail` (`loop.sh:54`). Or certaines clés sont lues nues (`$RUN_CMD`, `${FEATURE}`, `${USAGE_TOKEN_CMD}`, `${GATE_TIMEOUT}`…) : une clé absente fait planter le run, « *unbound variable* ».
  - **Le recensement est dérivé du `.example` déposé**, jamais d'une liste : chaque clé qui reste non définie après la lecture de la config gardée (`${CLÉ+set}`). Elle est nommée avec **la ligne exacte du `.example` à copier**. La phrase est celle des refus (« *edit .claude/ralph.config.sh and run this again* »), en rc 0. Rien n'est écrit dans la config.
  - **Test** : une config gardée amputée d'une ligne (par exemple `RECEIPT_MAX_LINES`) fait nommer la clé avec sa ligne ; une config complète ne nomme rien.
- [x] **Le README dit la mise à jour.**
  - Aujourd'hui, l. 56-63 : « *rejoue tous les refus … sur la configuration qu'il vient d'écrire. Relancé, il ne refait que ce qui a bougé* ».
  - Ajouter que, relancé sur un projet déjà installé, l'installeur :
    - garde la config et ne pose ni n'exige de question ;
    - juge et dit la config gardée ;
    - nomme une réponse qu'il ignore et une clé absente.
  - Dire aussi que `init.sh sweep` taille les reçus selon la `RECEIPTS_RETENTION_DAYS` du projet.
- [x] **Une mutation par garantie** (`test/mutate.sh`). Chaque entrée nomme le test qui doit rougir :
  - `init_validate` source la config sans retirer les clés : les tests R1 et R6 rougissent ;
  - `init_dirs` relit la réponse : le test R2 rougit (répertoire). Puis `init_claude_md` : le test R2 rougit (bloc). Deux mutations ;
  - `init_preflight` relit la réponse : le test R5 rougit ;
  - `init_sweep` reprend `init__effective` : les tests R4 **et** R4b rougissent ;
  - la branche « config gardée » de `init_confirmations` retirée : le test R0 rougit (rc 3) ;
  - la ligne « *was given; the kept … says* » retirée : son test rougit ;
  - les contrôles de valeur remis sur la réponse : le test `${TEST_CMD:-'true'}` rougit ;
  - le recensement des clés absentes retiré : son test rougit.
- [x] **La frontière.** Aucune règle n'est ajoutée à un prompt.
  - L'installeur lit `.claude/ralph.config.sh`. Ce fichier est scellé ([31]) : aucune session ne l'écrit, et seul l'humain l'édite.
  - L'installeur le **source** déjà aujourd'hui (`init_validate`) : le lire plus tôt n'exécute rien de neuf. Rien n'est à ajouter au tableau de `docs/frontiere-de-confiance.md`. Le dire ici à la livraison, ou le corriger si la livraison montre le contraire.
- [x] `bash test/run.sh` et `bash test/mutate.sh` sont verts, canari compris.
  - **Baseline** : run.sh 1257/1/6 (le rouge est `test/proc.bats:79`, préexistant, ouvert en [125]) · mutate.sh 1378/0. Tout autre rouge est une régression.
  - **Sonder le run réel** : rejouer `../sondes/triage-127/q1-ce-que-la-reinstallation-lit.sh` et `../sondes/passe-10-12/q2-la-reinstallation.sh` sur la branche. Chaque cas doit rendre « ce que lit un run » dans la colonne de l'installeur.

## Comments

- **Ouvert par la passe transversale du 10/12/2026** (`../passe-transversale-10-12.md` §2).
- **À trancher au tri.**
  - **Valider la config gardée dans un environnement vidé de ses réponses** (`env -u` de chaque clé du `.example` avant de la sourcer), comme le run la lira. Ou dire les deux quand ils diffèrent : « *you answered X, the kept config says Y, a run reads Y* ».
  - **R0** : une réinstallation non interactive doit-elle encore exiger les valeurs forcées ? Elles ne servent qu'à une config qu'elle n'écrit pas. Mais une config gardée peut manquer d'une clé que le pack a ajoutée depuis : c'est le cas où une réponse servirait.
  - **Les clés nouvelles.** Une config gardée d'une version plus ancienne n'a pas les clés ajoutées depuis, et elle prend leurs défauts du `.example`. À recenser au tri : ce que la mise à jour dit de ces clés.
- **Trié le 10/12/2026** (branche `tri-127`, `main` à `3caf044`). Mesures : `../sondes/triage-127/README.md`. Rien n'a été édité sous `.claude/` ni `test/`.
  - **Trois trouvailles du tri**, au-delà de R0–R2 :
    - **R2 écrit aussi le bloc de `CLAUDE.md`.** Ce fichier est scellé et lu par chaque session : il n'y avait pas qu'une annonce et un répertoire de trop ;
    - **R4/R4b : le balayage supprime des reçus que la config dit de garder.** Il le fait aussi par `init.sh sweep`, hors de toute réinstallation, et `receipts/` est ignoré par git ;
    - **R3 : au terminal, la réinstallation pose dix questions** et propose les défauts du `.example`, pas les valeurs gardées.
  - **La dernière question du passage s'est retournée.** « *Elle prend leurs défauts du `.example`* » est faux : un run ne source jamais le `.example`. Une clé absente de la config est non définie, et une lecture nue fait planter le run sous `set -u`. Il n'y en a aucune aujourd'hui.
  - **Décisions de Philippe** : les quatre recommandées (README de la sonde, § Décisions). La règle des contrôles de valeur en rc 0 à la réinstallation est **déduite** des deux premières, pas posée comme question : la relire en revue.
  - **Contrainte écrite dans [121] et [128]**, qui peuvent ajouter une clé au `.example` : la lire avec un défaut (`${CLÉ:-…}`), jamais nue.
- **Livré le 10/12/2026** (branche `127-linstalleur-lit-la-config-du-projet`).
  - **Le code** (`init.sh`).
    - `init_config_read`, appelée par `init_main` juste après la prise du verrou, avant l'aiguillage `sweep` : quand `.claude/ralph.config.sh` existe, elle le source **une fois**, dans un sous-shell d'où chaque clé du `.example` de la source est retirée (`unset`), stdin `/dev/null`, stdout vers stderr. Les valeurs vont dans `INIT_CONFIG_VALUES` (une ligne `CLÉ<TAB>valeur encodée` par clé posée), `INIT_CONFIG_KEPT=1`.
    - `init__run_value CLÉ` est **la** valeur qu'un run lira : la config gardée quand il y en a une, sinon `init__effective` (réponse, sinon défaut). `init__config_of` / `init__config_has` lisent le magasin.
    - **Recensement re-dérivé** (`grep -n 'init__effective\|init__answer_of' init.sh`) : celui du tri, plus **un site que le grep ne montrait pas** — `init_sweep` lisait `${FEATURE:-}` dans le shell en repli. C'est ce repli qui faisait lire à `init.sh sweep` le `FEATURE` de la cible (le pack de la cible y est sourcé avec la config) ; il est retiré, `init__run_value FEATURE` le remplace. Après livraison, `init__answer_of` n'est lu que par `init__effective` et `init_config`, `init__answer_has` par `init_config`, `init__answer_keys` par `init_config_check`.
    - `init_confirmations` : `init__config_seen` si la config est gardée, sinon `init__confirm` (l'ancien corps : présence hors terminal, rc 3, et les dix questions). Les contrôles de valeur (vide, no-op, `.`) lisent `init__run_value` et passent par `init__refuse_value` : rc 3 à la première installation, `init__warn` de la même phrase à la réinstallation.
    - `init__config_seen` : une note du rapport avec les dix valeurs `CLÉ=[valeur]` (« *seen here, not confirmed* »), puis une ligne par clé de l'environnement (`INIT_ENV_PRESENT`, toutes les clés du `.example`, pas seulement les dix) dont la valeur diffère de la config gardée : « *FEATURE="autre" was given; the kept .claude/ralph.config.sh says "demo", and that is what a run launched without it in its environment reads — edit the config to change it* ».
    - `init_validate` : d'abord les clés du `.example` déposé que la config gardée ne pose pas, nommées avec leur ligne (« *… is not set by .claude/ralph.config.sh, which a run sources alone … The example's line is … — edit .claude/ralph.config.sh and run this again* »), rc 0 ; puis `unset` de chaque clé du `.example` avant `init__load_pack`.
    - **Encodage** : `init__encode` / `init__decode` (`\n` et `\\`, relu par `printf %b`). Appliqué à `INIT_ENV_VALUE` (le relevé de l'environnement) et à `INIT_CONFIG_VALUES`. Sans lui, un `WORKTREE_PROVISION` sur deux lignes (le contrat de la clé) était comparé par sa première ligne et dit « différent » à tort.
  - **Décisions prises en livrant.**
    - **Une config gardée qui ne se source pas arrête la réinstallation en rc 2, avant d'écrire quoi que ce soit** (« *the kept .claude/ralph.config.sh does not source…* »). Avant, `init_validate` mourait aussi en rc 2, mais après le dépôt. Lire « aussi loin que ça va » aurait rendu un magasin partiel, donc des dizaines de clés « absentes » à tort. Un test et une mutation la tiennent.
    - **La règle déduite au tri (contrôles de valeur en rc 0 à la réinstallation) est livrée telle quelle**, rien ne l'a contredite : la valeur jugée est celle du fichier, que l'installeur n'écrit pas. Une config gardée avec `FEATURE` vide est dite (« *FEATURE was left empty…* ») et `init_dirs` ne provisionne rien pour elle, comme à la première installation.
    - **Les refus de `init_validate` ne sont pas mis dans un sous-shell.** Une clé absente lue nue par un refus finirait l'installeur sur « *unbound variable* », comme elle finit un run. Mesuré : aucune lecture nue dans les refus ni dans `playthrough_closable` aujourd'hui, et la contrainte écrite au tri (clé neuve lue avec un défaut) empêche qu'une clé ajoutée en crée une. Reste le cas d'une ligne ancienne supprimée à la main.
    - **La note des dix valeurs est dans le rapport**, les lignes « *was given* » et les contrôles de valeur sont des `init__warn` immédiats, comme les refus.
  - **Rouge mesuré sur `main`** (worktree figé sur `36639ab` + les tests de la branche) : **11 rouges sur 13**, chacun lu.
    - R0 : rc 3 « *not a terminal, so these values cannot be confirmed…* » ; pty : rc 3 (dix questions, `FEATURE` vide) ; R2 : `.scratch/autre` provisionné ; R1 : phrase de [123] absente, « *every refusal … passes* » ; R6 : idem ; R5 : « *USAGE_TOKEN_CMD is empty* » ; R4 et R4b : le reçu de 60 jours supprimé ; no-op gardé : aucune phrase ; clé absente : rien de nommé ; config qui ne se source pas : `CLAUDE.md` recréé, puis rc 2 « *the deposited pack does not load* ».
    - Verts sur `main`, attendu : « *installing twice* » (les deux `refute` ajoutés) et « *init.sh sweep on a project with no config…* » (le chemin du défaut, témoin de non-régression).
    - Le test multi-ligne a été écrit après la mesure ; sa garantie est tenue par sa mutation.
  - **Piège mesuré, consigné dans le test** : la première version du test au pty (`script -q /dev/null … </dev/null`) a **pendu trois heures** sur `main`. `script` ne passe qu'une fin de fichier au terminal quand son entrée s'épuise : la deuxième question attend pour toujours. Le test donne maintenant quarante réponses vides et porte une échéance (`perl -e 'alarm shift; exec @ARGV' 120`) ; sa mutation le prouve sans bloquer `mutate.sh`.
  - **Run réel** : `../sondes/triage-127/q1-ce-que-la-reinstallation-lit.sh` et `../sondes/passe-10-12/q2-la-reinstallation.sh` rejouées sur la branche (TMPDIR à elles). Chaque cas rend dans la colonne de l'installeur ce que lit un run : R1 dit la phrase de [123] (`RUN_CMD=[]`) ; R2 provisionne et écrit `.scratch/demo/` (un seul tracker sur disque) ; R0 rc 0 ; R3 **zéro** question, rc 0 ; R4 et R4b gardent le reçu de 60 jours (`365`) ; R5 ne dit plus « *is empty* » ; R6 dit le refus de `gate_preflight` et « *the refusals above…* ».
  - **Écarts de write-surface** : aucun dans le code. Ajouté hors surface : le ticket **[129]** (trouvaille ci-dessous).
  - **Trouvaille → [129]** (ouvert `needs-triage`, décision de Philippe) : à la **première** installation, une réponse sur plusieurs lignes donnée en variable est écrite tronquée à sa première ligne (`INIT_ANSWERS` est une ligne par réponse). Mesuré : `WORKTREE_PROVISION=$'.env\nnode_modules'` → `WORKTREE_PROVISION=${WORKTREE_PROVISION-'.env'}`, rc 0.
  - **Question 4** (ce qu'hérite la suite). Toute lecture d'une valeur par l'installeur passe par `init__run_value` ; une lecture `init__effective`/`init__answer_of` neuve hors de `init_config` rouvre [127]. Une clé ajoutée au `.example` est nommée à la réinstallation d'un projet qui ne l'a pas, sans une ligne à changer ici. La contrainte de [121] et [128] (lire une clé neuve avec un défaut) reste celle qui empêche un run de planter dessus.
  - **Question 5** (frontière). L'installeur lit `.claude/ralph.config.sh`, scellé ([31]) : aucune session ne l'écrit. Il le source désormais deux fois (lecture, puis `init_validate`), comme il le sourçait une fois : rien de neuf n'est exécuté. Aucune règle de prompt, **rien à ajouter au tableau** de `docs/frontiere-de-confiance.md`.
  - **Mutations** : seize entrées `127 …` (R1 et R6, R4 et R4b, R0 et pty en deux entrées chacune), et l'entrée `86 the console and the block are two rewritings of one fact` ré-ancrée sur `init__run_value`.
  - **Gates** (code du commit `0ea5017`, arbre principal, rien d'autre ne tournant).
    - `bash test/run.sh` : **1270 tests, 2 failures, 6 skipped** (10/12 15:30 → 11/12 11:07 UTC, machine en veille la nuit). La baseline était 1257/1/6 ; [127] ajoute 13 tests (`install.bats` 48 → 61).
      - `test/proc.bats:79` (« *a deadline gives up the moment the shell that armed it is gone* ») : le rouge préexistant, [125].
      - `test/gate.bats:4352` (« *the coverage line of the language gate comes off the branch that measured it* ») : la **précondition** du scénario a manqué (`survivor.saw` absent : le survivant n'a pas atteint le gate pendant le `sleep 1` de `TEST_CMD`), pas la garantie. Le test ne lance pas l'installeur. **Rejoué seul : 3/3 vert.** Course sous la charge de la suite complète, pas une régression.
    - `bash test/mutate.sh` : **1394 mutations, 1 not ok** (11/12 11:4x → 17:45 UTC ; 1378 + les 16 entrées `127`). Le *not ok* est `VACUOUS 36 a deadline fires for a run that is gone` (`gate.sh`, `gate.bats`, que la branche ne touche pas ; `ok` dans la baseline). **Rejouée seule : 3/3 `ok`.** Mécanisme probable : la mutation retire le compte à rebours, le délai tire tout de suite, mais il revérifie le parent de la victime avant de tuer. Sur une machine lente ce jour-là (les entrées `03`–`07` ont tourné à ~1/min contre ~7/min d'habitude), le test avait déjà tué le shell armant : parent = 1, victime épargnée, test vert. C'est la zone de [125] (`gate.sh:4339`), commentaire ajouté là-bas.
    - **Baseline après [127]** : run.sh **1270/1/6** (le 1 = `proc.bats:79`, [125]) · mutate.sh **1394/0**, aux deux courses près ci-dessus, rejouées vertes seules.
