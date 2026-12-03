# Sondes du tri de [116] (03/12/2026)

Sur `main` à `e175c41` (merge de [117]), branche `tri-116`. Des **instruments**,
pas des tests : chaque cas finit par un `set -e; false` volontaire, donc `rc=1`
partout est attendu, et ce qu'on lit est ce qu'il imprime avant. Hors de `test/`,
jamais comptés par les deux gates.

    bash test/run.sh .scratch/ralph-pack/sondes/triage-116/q1-la-sortie-de-branche-sur-main.bats </dev/null

Environ 4 min pour les quatre cas.

## Q1 — `passe-28-11/o1` rejouée après [115] et [117]

Même mise en scène qu'o1 : deux tickets, `LENSES=standards` en `fail`,
`RETRY_N=2`, rétro en marche, **`MAX_PARALLEL=1`**. Le survivant, planté par la
première livraison, remplace `ralph-gate.*/standards.out` par un `mv` dès qu'il
existe. Il relève en plus **tout nom** qu'il voit sous `ralph-gate.*` (suffixe
aléatoire normalisé) : c'est le futur témoin vivant de l'AC — après la
livraison, ce relevé ne doit plus contenir de sortie de branche.

Deux passages complets, identiques (le premier avec un glob de reçus faux, corrigé
— `receipts/` est à la racine du projet).

| Cas | Ce qui arrive |
|---|---|
| **Q1a** (survivant `mv`) | **6/6** `standards.out` remplacés ; les **4/4** prompts de retry (01-alpha appels 4, 6 ; 02-beta appels 11, 13) portent la forge sous « *What the gate said about the previous attempt* » et **aucun** le constat réel ; les **2/2** prompts du rétro (appels 8, 15) ; les **2/2** reçus émis (`receipts/demo/01-alpha.md`, `02-beta.md`) ; **6** lignes de la console, aucune du constat réel. Run `0`, aucun mot. Identique à o1 sur `52bb470` : [115] et [117] n'y ont rien changé, et ce n'était pas leur objet. |
| **Q1t** (témoin appairé : même survivant, relève sans écrire) | constat réel dans les **4/4** retries, les **2/2** rétros, les **2/2** reçus, **6** lignes de console ; aucune marque nulle part. |

Relevé dérivé des noms vus sous `ralph-gate.*` pendant le run : `lang.out`,
`scope.out`, `standards.out`, `tests.out`, `typecheck.out` — et, dans Q1a
seulement, `notes.XXXXXX` une fois : la fenêtre de création du canal des notes,
que l'ouvreur de [103] referme par `lsof +L1` après le délien (un poller toutes
les 5 ms la voit parfois, c'est connu et tenu). **Aucun autre nom.** Le flux et le
prompt d'une lentille (`lens-*.jsonl.*`) ne sont pas apparus : leur fenêtre est
plus courte que la période du relevé.

## Q2 — ce que tient une branche pendant qu'elle tourne

`TEST_CMD` est un script qui remonte ses ancêtres et liste leurs descripteurs
(`lsof -a -p <pid> -d 0-255`) ; le faux `claude` fait de même à chaque appel. Un
ticket, `LENSES=standards` en `pass`, rétro coupé, `MAX_PARALLEL=1`.

Mesuré (second passage, run `0`, `standards=green`). `$T` = le répertoire du test.

| Process (ancêtre) | Ce qu'il tient |
|---|---|
| **l'itération** pendant la session de livraison | 0 `/dev/null`, 1–2 tuyau, 3 le flux de la session, 4/5 le reçu, 10 l'écriture de la réponse ([98]) ; **rien de 11 à 254** (fermés à son entrée, `LOOP__SLOT_BACKS`) |
| **l'itération** pendant que `TEST_CMD` tourne | 4/5, 8/9 (`ralph-gate.*/notes.*`, délié), 10, **2 = `/dev/null` et 11 = le tuyau de stderr** |
| **la branche `tests`** (sous-shell de `gate__branch`) pendant que `TEST_CMD` tourne | 1 = `tests.out`, 2 = `/dev/null`, 4/5, 8/9, 10, **11 et 12 = les tuyaux de stdout et stderr, 13 = `tests.out`** |
| **`TEST_CMD`** (exec'd nu, `proc_exec_bare`) | 0 `/dev/null`, 1 et 2 = `tests.out`, rien d'autre |
| **la branche `standards`** pendant sa session | 1 et 2 = `standards.out`, 3 = le flux de la lentille, 4/5, 8/9, 10, 11 et 12 = les tuyaux |
| **la session de la lentille** (`claude`) | 0 = son prompt, 1 = son flux, **2 = `standards.out`** |

Lecture : les numéros ≥ 11 qu'on voit dans le gate sont **les copies de
sauvegarde de bash**, et pas des canaux du pack. `proc_collect` fait
`wait "$pid" 2>/dev/null` : pendant toute attente, bash garde le stderr d'avant
sur le plus bas numéro libre à partir de 10 — **11** dans l'itération (10 est la
réponse), **13** dans une branche de commande (11 et 12 y portent déjà les copies
de la redirection `"$@" >"$dir/$name.out" 2>&1`, posée sur un appel de fonction).
Transitoire, mais c'est exactement la collision que [98] décrit (« *bash 3.2
n'ouvre pas un fd ≥ 10 déjà ouvert* ») : un canal à numéro fixe ouvert pendant une
attente, ou un numéro choisi dans une branche sans compter ses copies, serait
refusé ou écrasé. Hors attente, l'itération n'a **rien** de 11 à 254 : `gate_run`
est appelé nu (`loop.sh`, `if gate_run …`), et rien n'est pendant entre deux
`gate__start`.

Et la session d'une lentille tient la sortie de sa branche comme **stderr** :
attendu (elle n'a que `Read,Grep,Glob`), à garder en tête si ce descripteur devient
un canal.

**Défaut d'instrument au premier passage** : le script `claude` finissait par
`exec claude "$@"` sans se retirer, le faux réexécute un `claude.script`
exécutable, donc la session bouclait (sept minutes, `lsof` à chaque tour) ; tué à
la main. Le script appelle maintenant le faux en enfant, `chmod -x` autour (le
piège « `script_claude` sans `exec claude` » de [117], pris dans l'autre sens).

## Q3 — `LENSES` avec un doublon

`LENSES="standards standards"`, lentille en `fail`, `RETRY_N=1`.

Le preflight **l'accepte** (`lenses_unknown` ne regarde que les noms inconnus), et
le gate lance **deux** branches `standards`, qui écrivent toutes deux
`$dir/standards.out` par `>` : `tests=green typecheck=green scope=green
lang=green standards=red standards=red`, run `0`. Deux branches de même nom
signent aussi leurs notes du même nom (`gate_noted` rend la dernière). Le nombre
de branches d'un éventail n'est donc pas borné par les noms que le pack sait
lancer : il l'est par le nombre de mots de `LENSES`.

Le reçu (`receipts/demo/01-alpha.md`) porte **deux** sections
`### standards — red`, chacune lue du même `standards.out` (quatre lignes du
constat au total). Aucune garantie n'en dépend aujourd'hui ; ce qui en dépend
avec [116], c'est le nombre de canaux qu'un éventail ouvre.
