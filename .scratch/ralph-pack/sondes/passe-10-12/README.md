# Sondes et rejeux de la passe du 10/12/2026

Sur `main` à `d42e7db` (merge de [123]), branche `passe-10-12`. Des
**instruments**, pas des tests : les `.bats` finissent par un `false` volontaire,
donc `rc=1` y est attendu, et ce qu'on lit est ce qu'ils impriment avant. Hors de
`test/`, jamais comptés par les deux gates. Rien n'a été édité sous `.claude/` ni
`test/`.

    OUT=<répertoire de travail> bash .scratch/ralph-pack/sondes/passe-10-12/rejouer.sh
    bash .scratch/ralph-pack/sondes/passe-10-12/q1-le-cout-dune-passe-du-pilote.sh 25 50 125
    bash .scratch/ralph-pack/sondes/passe-10-12/q2-la-reinstallation.sh

Rejeu en série : ~45 min, dont P2b ~24 min sous la charge de `q1` (~6 min seule). `q1` : ~1 min 30
pour 25/50/125 sur une machine au repos, ~7 min de plus pour 250. `q2` : ~30 s.

## Rejeux des sondes « run réel » de la série

| Sonde | Colonne « branche » de son README | Rejoué sur `d42e7db` |
|---|---|---|
| `triage-115/q1` Q1, Q1t | (sur l'ancien `main` : `scope=green`, `src/rogue.txt` replié) | **conforme** : `scope=red` ×2, remise nommée (« *no write of this run put it there. Put back…* »), `ready-for-human`, rien de replié ; témoin identique |
| `passe-28-11/o2` O2 | (sur l'ancien `main` : `scope=green`, replié) | **conforme** : le survivant réactif forge 3 fois, chaque forge remise et nommée, `scope=red` ×2, 02-beta `ready-for-human`. Le prompt de 02-beta porte `Write-surface: *` : c'est le **prix écrit** par [117] (l. 13 du tableau : « le fichier et le texte de la livraison gardent la forge ») |
| `passe-28-11/o2` O3 | (sur l'ancien `main` : 02-beta `resolved` sans session) | **conforme** : 9 forges, claim refusé ×4 (« *it is resolved now* »), arrêt stérile **rc 4**, la sortie nomme 02-beta 20 fois, aucune session de livraison pour lui. Le fichier finit `resolved` (dernière forge après la dernière remise) : le run suivant l'épinglera, nommée au matin — même prix écrit |
| `passe-28-11/o1` O1a–c, O1t | (sur l'ancien `main` : 6/6 sorties remplacées, forge partout) | **conforme** : **aucune** sortie remplacée, marque 0 partout, constat honnête aux 4 retries, 2 rétros, 2 reçus |
| `triage-116/q1` Q1a, Q1t | idem | **conforme** : le survivant ne voit que `branch.XXXXXX`, `lens-standards.jsonl(.prompt).XXXXXX`, `notes.XXXXXX` (instants de création), marque 0, honnête 4/4 + 2/2 + 2/2 + 6 lignes de console |
| `ticket-116/p1` | `0 1 2` nu, `0 1 2 10 11` sous redirection d'appel | **identique** |
| `livraison-123/s3` | ([125]) `owner=1`, pas revenu en 20 s | **identique** : `kill` et `take start` dans la même milliseconde, `owner=1` |
| `ticket-116/p2` P2a | 11 s ; console 20 lignes ; reçu 200 lignes, « *the first 249800 line(s) of 250000* » | **identique**, 12 s |
| `ticket-116/p2` P2b | 301 s (main d'alors : 279 s) ; console et reçu portent la ligne entière | sorties **identiques** ; **357 s** rejoué seul (1410 s dans le rejeu en série, pendant que `q1` forkait à côté : voir `q1`) |
| `triage-123/q1` | `RUN_CMD` arrêté à l'échéance, puis `VISUAL_CMD` trouve le port fermé | **identique** |
| `livraison-123/s1` | a : rc 0 + phrase ; b : rc 0, rien ; c, d : rc 3 | **identique** |
| `livraison-123/s2` | le paragraphe de l'ordre ; `VISUAL_CMD` absent → « *exit -* » | **identique** |

Toutes les garanties livrées par la série tiennent sur les faux. Ce qui suit est
ce qu'aucune sonde de la série n'avait mis en scène : la taille d'un tracker qui a
vécu, une réinstallation, un vrai juge.

## q1 — le coût d'une passe du pilote, en fonction du tracker → [126]

`q1-le-cout-dune-passe-du-pilote.sh N…`. Source les libs (préflights de chemin et
de canal d'abord, piège du tri de [123]), crée un projet de N tickets copiés du
tracker d'odysseus (renumérotés, tous `ready-for-agent`), puis chronomètre
`tracker_pin_take`, `tracker_pin_hold_all ''`, `select_frontier` et un
`tracker_pin_hold` sur le dernier ticket. Locale de l'opérateur (`fr_FR.UTF-8`).

| N | épingle | prise | comparaison | frontière | un crochet | **passe** |
|---|---|---|---|---|---|---|
| 10 | 2,6 Ko | 0,6 s | 0,6 s | 0,2 s | 0,12 s | **0,8 s** |
| 25 | 7,9 Ko | 1,4 s | 1,9 s | 0,5 s | — | **2,4 s** |
| 50 | 16,7 Ko | 2,9 s | 6,7 s | 1,2 s | — | **7,9 s** |
| 125 | 38 Ko | 6,7 s | 53,9 s | 5,2 s | 0,97 s | **59 s** (deux mesures au repos : 54,3 et 53,9) |
| 125, `LC_ALL=C` | 38 Ko | 6,5 s | 14,5 s | 2,4 s | — | **17 s** |
| 250 | 76 Ko | 13,9 s | 376 s | 25,5 s | — | **402 s** |

**Pendant que P2b tournait** (un autre `bash` du pack qui recopie 20 Mo), le même
125 a rendu **1106 s** de comparaison. Rejoué seul juste après : 53,9 s. Ne pas
mesurer `q1` à côté d'une charge de ce genre.

La marche seule, isolée (`${rest%%$'\n'*}` / `${rest#*$'\n'}`, lignes de 50 o) :

| lignes | UTF-8 | `C` |
|---|---|---|
| 500 | 0,81 s | 0,18 s |
| 1000 | 3,19 s | 0,68 s |
| 2000 | 12,6 s | 2,65 s |
| 4000 | 50,2 s | 10,5 s |

Quadratique dans la longueur **totale**, en UTF-8 comme en `C` : chaque pas recopie
le reste. Le commentaire de `proc_lines` ([108]) le disait déjà (1,9 s pour mille
lignes, 47 s pour cinq mille).

## q2 — la réinstallation → [127]

`q2-la-reinstallation.sh`. Vrai installeur, `--no-sweep`, trois projets jetables
installés puis réinstallés en non interactif.

| Cas | Installeur | Lu par un run lancé ensuite (config sourcée sans les réponses) |
|---|---|---|
| R1 : 1re installation `RUN_CMD=` (phrase de [123] dite), réinstallation avec `RUN_CMD` tapé | rc 0, « *kept the existing…* », **aucune** phrase « *no feature can be closed* » | `RUN_CMD=[]` → rc 4 au gate de valeur |
| R2 : réinstallation avec `FEATURE=autre` | provisionne `.scratch/autre/issues`, annonce « *Issues and specs are markdown under `.scratch/autre/`* » | `FEATURE=[demo]` ; `.scratch/autre` et `.scratch/demo` sur le disque |
| R0 : réinstallation sans réponse | rc 3, les dix valeurs forcées exigées | — |

## Le run réel rejoué (unité 2 sur le pack livré)

`~/Sites/ralph-u2-jetable`.
- **Pack réinstallé** depuis `main` (`d42e7db`) par l'installeur. La config est
  gardée et seuls `playthrough.sh`, `pack.version` et le `.example` changent.
  Lancé avec les réponses de l'unité 2 et `--no-sweep` ; l'installeur a dit
  « *USAGE_TOKEN_CMD is empty* » à tort (§2).
- **Ticket neuf** `05-laide-de-la-ligne-de-commande`, commité (`15ef306`).
- **Lancement** : `env -u` des onze variables de la session parente,
  `ENABLE_CLAUDEAI_MCP_SERVERS=false`, `USAGE_TOKEN_CMD` en variable vers le
  script du trousseau (recette de `ralph-pack-plan-validation-reelle`),
  `</dev/null`, en arrière-plan.

| | |
|---|---|
| durée, rc | 10:56:25 → 10:57:24 UTC, **rc 0** |
| itération 1 | `tests typecheck scope lang standards spec` tous `green`, commit `1d7c7a7` replié, `resolved` |
| gate de valeur | « *the feature closes: the flow was played through and the value reaches the user* », `docs/playthroughs/convertisseur.md` : `Verdict: pass`, 4 étapes, `VISUAL_CMD — not declared by this project — exit -` |
| sessions | 5 : livraison, 2 lentilles, rétro (`RALPH-RETRO-NOTHING`), juge. Juge : sonnet, `Glob`/`Grep` seuls ; son prompt porte le paragraphe de l'ordre et la section `VISUAL_CMD` absente |
| `run.log` | `resolved` (`cost=0.145`, `turns=3`, 43 654 jetons), `capability-drift` sur `~/.claude/skills` ([124]), `playthrough-green` |
| quota | fenêtre 5 h **21 → 22 %**, 7 j 15 → 15 %, `weekly_scoped` 0 (fenêtre partagée avec la session Opus qui pilotait) |
| `TMPDIR` | aucun `ralph-*` laissé par le run (les deux entrées présentes sont le cache du harnais de `test/run.sh`) |

**Relevé des sessions** : `python3 -I ../validation-reelle/u2-sessions-afk.py
<repère> ~/Sites/ralph-u2-jetable`. Le second argument est neuf : le juge tourne
dans l'arbre principal, et son transcript est sous le slug du projet, pas sous
celui d'un worktree.

État laissé dans le projet jetable : `main` = `1d7c7a7`, le pack livré déposé mais
non commité, les marquages du tracker (01–03, 05 `resolved`) non commités, et le
ticket 04 de l'unité 2 toujours `ready-for-human` (un humain le ferme).
`USAGE_TOKEN_CMD` de la config pointe toujours vers le scratchpad mort du 09/12 :
le passer en variable, comme ici.
