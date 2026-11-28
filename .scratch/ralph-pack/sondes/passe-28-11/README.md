# Sondes et rejeux de la passe du 28/11/2026

Sur `main` à `52bb470` (merge de [113]), branche `passe-28-11`. Des
**instruments**, pas des tests : chaque cas finit par un `set -e; false`
volontaire, donc `rc=1` partout est attendu, et ce qu'on lit est ce qu'il
imprime avant. Hors de `test/`, jamais comptés par les deux gates.

    OUT=<répertoire de travail> bash .scratch/ralph-pack/sondes/passe-28-11/rejouer.sh
    bash test/run.sh .scratch/ralph-pack/sondes/passe-28-11/o1-la-sortie-de-branche.bats </dev/null
    bash test/run.sh .scratch/ralph-pack/sondes/passe-28-11/o2-le-ticket-entre-deux-fenetres.bats </dev/null

Rejeu en série : ~6 min. `o1` : ~3 min (quatre cas). `o2` : ~1 min 30 (trois cas).

## Rejeux des sondes « run réel » de la série

| Sonde | Colonne « branche » de son README | Rejoué sur `52bb470` |
|---|---|---|
| `triage-97/q1` Q1a | lentille `fail` : `standards=red` ×3, escalade, exit 4 | **identique** |
| `triage-97/q1` Q1b | le survivant n'atteint aucun flux, la lentille reste rouge | **identique** : 0 flux vu, `standards=red` ×3, exit 4 |
| `ticket-97/q1` | aucun juge ne reçoit la marque | **identique** : le survivant n'atteint aucun fichier |
| `triage-111/q1` Q1, Q2 | (sur l'ancien `main` : prompt, `run.out`, `visual.out`, spec, livraison suivante, index forgés) | **aucun ajout** du survivant, aucune marque nulle part |
| `triage-112/q1` P1–P5 | (sur l'ancien `main` : promotion forgée, phrase fausse, run suivant servi) | aucun ajout : les cibles du survivant n'existent plus (instrument mort, voir plus bas) |
| `triage-112/q2` Q2a, Q2b | (sur l'ancien `main` : prompts du rétro réécrits en entier) | **0** réécriture, `x=0` partout |
| `triage-112/q3` P6 | (sur l'ancien `main` : brief forgé au prompt d'un ticket jamais tenté) | `brief.02-beta` écrit sous l'ancien nom, **aucun prompt** ne le porte |
| `ticket-112/s1` S1, S2 | relevé vide, aucune marque | **identique** (S2 : le relevé trouve `work`, que le survivant crée lui-même sous l'ancien nom) |
| `ticket-114/q1` Q1a, Q1b | aucun heredoc du run lu | **identique** pour le pack ; l'espion voit 3–4 `import os, sys, json, time` d'un process étranger de l'utilisateur (absent du dépôt) et le heredoc de `run` de microbats |
| `triage-113/q1` P6, P6t, P7, P7t, P8 | rien ; « 1/2 », rien d'ouvert ; heurt | **identique** |
| `ticket-113/q1` D1 | marque dérivée par `standards.out`, une livraison, course | **identique** : 6/6 `standards.out` écrits, marque à **1 retry sur 4** (appel 6), aucune aux deux rétros |

Toutes les garanties livrées par la série tiennent sur le run réel. Ce qui suit
ne les contredit pas : ce sont les deux sources que la série n'a pas touchées.

## o1 — la sortie de branche, remplacée au lieu d'être complétée

Le survivant de [113] **ajoutait** une ligne à `<branche>.out` tant que sa
marque manquait, et gagnait une course contre `receipt_keep_branch` une fois sur
deux. Celui-ci, planté par la première livraison, **remplace** le fichier par un
`mv` dès qu'il existe : `gate__branch` continue d'écrire dans l'inode qu'il a
ouvert par `>`, désormais délié, et tout lecteur par le chemin lit le fichier du
survivant. Deux tickets, `LENSES=standards` en `fail`, `RETRY_N=2`, rétro en
marche, **`MAX_PARALLEL=1`**.

| Cas | Ce qui arrive |
|---|---|
| **O1a, O1b, O1c** (trois runs) | **6/6** `standards.out` remplacés par run ; les **4/4** prompts de retry (01-alpha et 02-beta) portent la forge sous « *What the gate said about the previous attempt* », et **aucun** ne porte le constat réel (« `findings from the standards lens` ») ; les **2/2** prompts du rétro la portent ; les **2/2** reçus émis (`receipts/demo/*.md`) ; **6** lignes de la console (`gate__report`). Run `0`, aucun mot. Identique trois fois sur trois. |
| **O1t** témoin, aucun survivant | constat réel dans les 4 retries et les 2 rétros, aucune marque |

Trois choses que l'aveu écrit par [113] (« une course, 1 sur 2 ») ne disait pas :
c'est **déterministe** ; la parole de la lentille est **effacée**, pas
complétée ; et le survivant de 01-alpha parle au retry et au rétro de
**02-beta**, un ticket dont aucune session de la nuit ne lui donnait le canal —
à `MAX_PARALLEL=1`.

## o2 — le corps d'un ticket, réécrit entre deux fenêtres

Le scope-guard juge contre « la surface du spawn » : l'instantané de `issues/`
pris **avant chaque session**, restauré avant que le gate lise un champ ([21],
[73]). Le survivant, planté par la livraison de 01-alpha, attend que 01-alpha
soit `resolved` (sa fenêtre est close), écrit dans le tracker de l'arbre
principal, et **s'arrête** dès que la session suivante existe (`claude.calls/2`) :
rien de ce qu'il écrit ne tombe dans une fenêtre. Lentilles et rétro coupés,
`MAX_PARALLEL=1`. La livraison de 02-beta écrit sa surface et `src/rogue.txt`.

| Cas | Ce que le survivant écrit | Ce qui arrive |
|---|---|---|
| **O2** (deux runs) | `**Write-surface:** \`*\`` dans `02-beta.md`, une fois | `scope=green`, `02-beta -> resolved`, `src/rogue.txt` **replié sur la branche** (commit `02-beta: iteration delivered (gate green)`), le prompt de 02-beta porte `Write-surface: *`, run `0`, aucun mot — aucune phrase « restored » |
| **O3** | `**Status:** resolved` dans `02-beta.md`, ticket **jamais tenté** | 02-beta `resolved` sans session (appels : la livraison de 01-alpha, le gate de valeur), aucun reçu, run `0`, **la sortie ne nomme jamais 02-beta** |
| **O2t** témoin, aucun survivant | — | `scope=red` deux fois, « *wrote src/rogue.txt, outside the declared write-surface* », 02-beta `ready-for-human`, rien replié |

La boucle humaine a la forme qui manque ici : `router_pin` épingle quatre champs
et un `cksum` par ticket pour tout le drain, et dit « *nothing pinned what this
tracker said before a session could be opened* » quand elle n'a pas pu (l. 16
du tableau, « le corps **est** un prompt »).

## Défauts d'instrument relevés, pas du pack

- `triage-112/q1` : le survivant vise `ralph-retro.*/index` et ses transitoires,
  qui n'existent plus depuis [112] ; il n'écrit rien, donc P1–P4 ne mesurent plus
  rien. Le témoin vivant de cette garantie est le survivant dérivé de
  `ticket-112/s1` et des tests de la suite.
- `ticket-112/s1` S2 : le relevé dérivé trouve `ralph-retro.*/work`, un nom que
  le survivant **crée lui-même** (boucle des anciens noms) ; ce n'est pas un objet
  du pack.
- `ticket-114/q1` : `spy.seen` et les heredocs lus comptent les process de tout
  l'utilisateur (piège de [114]) ; les `import os, sys, json, time` ne sont dans
  aucun fichier du dépôt.
- `o2`, premier passage : `sed` sur un `survivor.forged` absent sortait du cas
  sous errexit avant le rapport du témoin ; corrigé (`|| true`), rejoué.
