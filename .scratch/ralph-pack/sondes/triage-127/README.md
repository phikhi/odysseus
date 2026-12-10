# Tri de [127] — ce que la réinstallation lit (10/12/2026)

Tri du ticket ouvert par la passe transversale du 10/12 (`../passe-10-12/README.md` § q2).
`main` à `3caf044`. Rien n'a été édité sous `.claude/` ni `test/`.

    TMPDIR=<un répertoire à soi> bash .scratch/ralph-pack/sondes/triage-127/q1-ce-que-la-reinstallation-lit.sh

~45 s. Vrai installeur, projets jetables sous `$TMPDIR`, `--no-sweep` sauf R4 et R4b, qui balaient le
`TMPDIR` de la sonde (vide).

## Ce que le code dit, lu au tri

- **La config gardée n'est lue nulle part comme un run la lit.** `init_config` (`init.sh:1028`) la garde
  (« *kept the existing… never overwritten* »). Mais chaque lecture de l'installeur passe par `init__effective`
  (l. 466 : la réponse, sinon le défaut du `.example`) ou `init__answer_of` (l. 477 : la réponse seule). Et quand il
  source la config (`init_validate` l. 1074 → `init__load_pack`), les réponses sont dans son environnement. La config
  lit `${CLÉ:-…}`, donc les réponses gagnent.
- **Les sites**, recensés par `grep -n 'init__effective\|init__answer_of' init.sh` :

  | Site | Clé(s) | Effet | Cas |
  |---|---|---|---|
  | `init_preflight` l. 373 | `USAGE_TOKEN_CMD` | note | R5 |
  | `init_confirmations` l. 515-560 | les dix forcées | présence (rc 3), questions au terminal, vide, no-op (rc 3) | R0, R3 |
  | l. 563, 568 | `GUARDED_PATHS`, `LANG_EXEMPT_PATHS` | refus de `.` (rc 3) | — |
  | l. 577, 579 | `RETRO_MODEL`, `LENSES`, `MAX_PARALLEL` | notes | — |
  | l. 589, 592 | `FEATURE`, `TRACKER_BACKEND` | note du tracker, note de forge | R2 |
  | `init_dirs` l. 723-724 | `FEATURE`, `TRACKER_BACKEND` | répertoires provisionnés | R2 |
  | `init_claude_md` l. 986-987 | `FEATURE`, `TRACKER_BACKEND` | **bloc de `CLAUDE.md`** (scellé, lu par chaque session) | R2 |
  | `init_sweep` l. 1178-1179 | `RECEIPTS_RETENTION_DAYS`, `FEATURE` | **suppression de reçus** | R4, R4b |
  | `init_validate` l. 1074 | toutes | refus de `loop.sh`, phrase de [123] | R1, R6 |

- **`init.sh sweep`** (l. 1291) charge le pack **de la cible**, config comprise. Mais `init_sweep` prend quand même la
  rétention par `init__effective`, c'est-à-dire le défaut du `.example` (30) quand aucune réponse n'est donnée. Ce n'est
  donc pas un défaut de la réinstallation seule : la commande « entre deux runs » du README l'a aussi.
- **Une affectation nue n'est pas recouverte.** Une config éditée à la main en `TYPECHECK_CMD=''` dit vrai à la
  réinstallation : la première version de R6 l'a montré, l'installeur a dit le refus. Le recouvrement ne touche que la
  forme `${CLÉ:-…}`. C'est celle que l'installeur écrit pour chaque réponse, et celle du `.example` pour toutes les
  autres clés.
- **Ce que les tests tiennent.** Une seule réinstallation dans la suite (`test/install.bats:182`), avec **les mêmes**
  réponses. Aucun test ne pose `RECEIPTS_RETENTION_DAYS` ailleurs qu'à son défaut. Aucun test au terminal (pas de pty
  dans la suite).

## Q1 — ce que la réinstallation dit, et ce qu'un run lit ensuite

« Lu par un run » = la config gardée sourcée par `env -i HOME PATH bash -c '. config'`, sans aucune réponse dans
l'environnement.

| Cas | Installeur | Run lancé ensuite |
|---|---|---|
| **R1** : 1re installation `RUN_CMD=` (phrase de [123] dite), réinstallation avec `RUN_CMD` tapé | rc 0, « *every refusal … passes* », **aucune** phrase de [123] | `RUN_CMD=[]` → rc 4 au gate de valeur |
| **R2** : réinstallation avec `FEATURE=autre` | provisionne `.scratch/autre/issues`, annonce `.scratch/autre/`, **réécrit le bloc de `CLAUDE.md`** (`CLAUDE.md \| 2 +-`, « *Issues and specs are markdown under `.scratch/autre/`* ») | `FEATURE=[demo]` ; `.scratch/autre` et `.scratch/demo` sur le disque |
| **R0** : réinstallation sans réponse | rc 3, les dix valeurs forcées exigées | — |
| **R3** : réinstallation **au terminal** (`script -q /dev/null`), Entrée à chaque question | 10 questions ; proposé `FEATURE []`, `SCHEDULER [auto]`, `RUN_CMD []`, `VISUAL_REAL_ASSETS [0]` ; rc 3 « *FEATURE was left empty* » | `demo`, `none`, `python3 -u cli.py demo`, `1` |
| **R4** : config `RECEIPTS_RETENTION_DAYS=365`, reçu de 60 jours, réinstallation **avec** balayage | « *pruned 1 receipt(s) older than RECEIPTS_RETENTION_DAYS=30* » | `365` ; le reçu est **supprimé**, et `receipts/` est ignoré par git : **perdu** |
| **R4b** : même projet, `init.sh sweep --target` sans aucune clé dans l'environnement | même phrase, 30 | reçu **supprimé** |
| **R5** : config qui pose `USAGE_TOKEN_CMD` | « *USAGE_TOKEN_CMD is empty…* » | posé |
| **R6** : config éditée en `${TYPECHECK_CMD:-''}`, réinstallation avec `TYPECHECK_CMD=none` | « *every refusal `loop.sh` checks at startup passes* » | `TYPECHECK_CMD=[]` ; `gate_preflight` rc 1 : « *TYPECHECK_CMD is empty* » → exit 2 |

**R3, piège de sonde** : ce qu'on écrit dans le pty de `script` arrive avant la première question et se perd
(`^D` en tête de la transcription, chaque `read` lit vide). Le cas mesuré est donc « Entrée partout », c'est-à-dire
accepter ce qui est proposé. Ça suffit à la question : ce qui est proposé est le défaut du `.example`, jamais la
valeur gardée, et la réponse serait jetée de toute façon.

## Q2 — les clés que la config gardée n'a pas

- **Zéro aujourd'hui.** L'installeur est né à `2aa5d84` (14/09/2026). Le `.example` y déclarait 65 clés, il en
  déclare 65, et `diff` des lignes d'affectation entre les deux versions est vide (même jeu de clés, mêmes défauts).
  Une config déposée par n'importe quelle version de l'installeur a donc toutes les clés du pack d'aujourd'hui.
- **Le jour où une clé s'ajoute.** Un run source la config **seule** (`loop.sh:84`), sous `set -euo pipefail`
  (`loop.sh:54`), et le `.example` n'est jamais sourcé avant elle. Une clé absente est donc **non définie**. Les
  lectures avec défaut (`${MAX_PARALLEL:-1}`) passent. Les lectures nues font planter le run (« *unbound variable* ») ;
  relevé au tri : `$RUN_CMD` ×2, `${FEATURE}` ×4, `$FEATURE` ×3, `${USAGE_TOKEN_CMD}`, `${GATE_TIMEOUT}`,
  `$GATE_TIMEOUT`.

## Décisions de Philippe (10/12/2026, les quatre recommandées)

1. **La config gardée est la seule source de l'installeur quand elle existe**, lue comme un run la lit (sourcée
   sans aucune clé du `.example` dans l'environnement) : refus, phrase de [123], notes, répertoires, bloc de
   `CLAUDE.md`, balayage. Écartés :
   - « dire les deux » : le bloc réécrit et les reçus supprimés restent ;
   - « écrire les réponses dans la config » : casse « *never overwritten* » ([19]), et un CI qui retape de vieilles
     réponses réécrit la config en silence.
2. **Les réponses ne sont ni exigées ni posées** quand la config est gardée. Le rapport affiche les dix valeurs
   forcées lues dans la config (vues, pas confirmées). Une réponse tapée qui diffère de la config est dite, puis
   ignorée, en rc 0. Écartés : refuser une réponse différente (rc 3), et exiger des réponses qui coïncident.
3. **Une clé que la config gardée n'affecte pas est nommée** comme un refus de démarrage (rc 0, « *edit … and run
   this again* »), avec la ligne exacte du `.example` à copier. Écartés : l'ajouter à la config (première écriture
   dans un fichier jamais écrasé), et la laisser hors de [127].
4. **R4b est absorbé dans [127]** : même mécanisme, même fonction, même correctif.

**Conséquence déduite au tri, pas posée comme question.** Les contrôles de valeur de `init_confirmations` (clé
requise vide, orthographe d'un no-op, `.` pour `GUARDED_PATHS` / `LANG_EXEMPT_PATHS`) portent, à la réinstallation, sur
la valeur **gardée**. Ils sont dits en rc 0, comme les refus de `init_validate`, puisque l'installeur n'écrit pas
cette valeur. À la première installation, rien ne change (rc 3).
