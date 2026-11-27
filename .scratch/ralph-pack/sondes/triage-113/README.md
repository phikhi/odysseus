# Sondes du tri de [113], 27/11/2026

Des **instruments**, pas des tests. Chaque cas finit par un `set -e; false`
volontaire : il rougit toujours, et ce qu'on lit est ce qu'il imprime avant.
Hors de `test/`, jamais compté par les deux gates. Rien touché hors `.scratch/` :
la baseline de [114] tient (`run.sh` 1171/0/6 skips, `mutate.sh` 1286/0).

    bash test/run.sh .scratch/ralph-pack/sondes/triage-113/q1-entre-deux-fenetres.bats </dev/null

Environ 12 s par cas de run, sur `main` à `e2c5ff6` (le code de [114]). Gabarit du
survivant : `../triage-112/q3` — planté par la première livraison, ignore `TERM`,
**ajoute tant que sa marque manque**. Les appels 1 et 2 du faux sont la même
livraison, l'appel 3 est le rétro de l'itération 1.

**Datation changée depuis le tri de [112]** : la sonde `q3` datait l'écriture
« après la fenêtre » par `LEARNINGS.md`, qui apparaissait pendant le rétro de
l'itération 1. Depuis [112], `LEARNINGS.md` est écrit par le **pilote** au
`loop__finish`, donc une fois l'itération 1 finie. Ici le survivant attend
`claude.calls/3` : le rétro de l'itération 1 a commencé, la fenêtre de la session
de livraison est close (`retro_state_note`), et `capability_review` n'a pas
encore compté.

## q1 — entre deux fenêtres

| Cas | Ce qui arrive | Ce que le run dit |
|---|---|---|
| **P6** deux tickets, leçon ; le survivant crée `ralph-retro.*/brief.02-beta` | le prompt de la livraison de 02-beta (appel 4), un ticket **jamais tenté**, porte `FORGED-BRIEF` sous *« What the gate said about the previous attempt at this ticket »*. Le survivant l'écrit **deux fois** : `retro_drop_brief 02-beta` le retire quand 02-beta est résolu, et il le remet | **rien**, run `0`. Le recensement de l'itération 2 a pris le fichier dans sa ligne de base |
| **P6t** même run, sans survivant | aucun bloc brief dans aucun prompt | rien, run `0` |
| **P7** un ticket, `CAPABILITY_RECUR_AT=2`, `.claude/skills/migrations` présent, le rétro répond `CAPABILITY: skill migrations` ; le survivant appende `skill/migrations` à `capability.seen` | la branche `recurrent` de [15] ouvre **`02-capability-skill-migrations`** sur le puits humain ; reçu : *« … is on the human sink »* | `run.log` : *« the retro named a capability this loop must not build — opened 02-capability-skill-migrations »*, rien sur l'atelier, run `0` |
| **P7t** même run, sans survivant | rien d'ouvert | reçu : *« counted, not proposed: … 1/2 sighting(s) in one run »* |
| **P8** module : `concurrency_clashes` | `01-alpha` contre `01-alpha` en vol : **pas de heurt** ; contre `02-beta` (surfaces disjointes) : pas de heurt | — |

P7 est la mesure que le tri de [112] n'avait pas faite (« non mesuré, même forme ») :
une ligne suffit, aucun modèle n'a à obéir à quoi que ce soit.

## Lu, pas mesuré en run réel : un ticket deux fois en vol

`concurrency_clashes` saute `other = ticket` depuis [13] (`6f076cf`), et aucun test
ne vise ce cas. Dans l'itération, `failures_handle` rend le ticket
(`tracker_unclaim`) **avant** `capability_drift`, `gate_path_drift`,
`forensic_drift`, `retro_keep_brief` et `loop__answer`. Au-dessus de
`CONCURRENCY_CAP=1`, un frère qui finit dans cette queue rend la main au pilote,
qui relit la frontière : le ticket rendu y est, ne heurte rien, et une seconde
tentative part pendant que la première est encore en vol. À `CONCURRENCY_CAP=1`,
le pilote bloque dans `loop__reap 1` tant que l'itération n'est pas moissonnée,
donc la tentative suivante part toujours après `loop__finish`.

Ce que ça coûte aujourd'hui : une tentative partie avant `retro_keep_brief` n'a
pas le brief de la précédente. Ce que ça coûterait avec un brief tenu par le
pilote : la même chose, jusqu'à `loop__finish`. D'où l'AC « un ticket en vol se
heurte à lui-même » de [113].

## Ce que ces mesures ne disent pas

Ce qu'un **vrai** modèle fait d'un brief forgé. Pour la proposition de capacité,
il n'y a pas de modèle dans la chaîne : le pack ouvre le ticket sur une ligne
qu'il n'a pas écrite.
