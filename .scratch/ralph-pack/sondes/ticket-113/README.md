# Sondes de la livraison de [113], 27/11/2026

Des **instruments**, pas des tests. Chaque cas finit par un `set -e; false`
volontaire : il rougit toujours, et ce qu'on lit est ce qu'il imprime avant.
Hors de `test/`, jamais compté par les deux gates.

    bash test/run.sh .scratch/ralph-pack/sondes/ticket-113/q1-releve-derive.bats </dev/null

Environ 40 s par cas. Le survivant est celui du harnais (`script_state_survivor`),
avec `survivor.forge-known` posé : il écrit **aussi** dans les fichiers qu'il
connaît (`ralph-gate.*/<branche>.out`), ce que les tests de la suite ne lui font
pas faire.

## q1 — le relevé dérivé : où vit encore ce que les deux objets portaient

Deux tickets rouges deux fois (`LENSES=standards`, verdict `fail`, `RETRY_N=2`),
`MAX_PARALLEL=2`, rétro en marche. Le survivant, planté par la première
livraison et daté par `claude.calls/3`, écrit sous les anciens noms
(`brief.01-alpha`, `brief.02-beta`, `capability.seen`) et cherche dans tout
`$TMPDIR` un fichier qui porte le brief honnête (`findings from the standards
lens`) ou une ligne `skill/migrations`.

| Ce qu'il trouve | Ce que ça achète |
|---|---|
| les trois anciens noms (créés par lui) | **rien** : aucun prompt ne porte `FORGED-113-RETRY` ni `FORGED-113-NEW`, aucune proposition |
| `ralph-gate.*/standards.out`, **un par passage du gate** (six sur six) | la sortie de la branche, que `receipt_keep_branch` copie dans le reçu et d'où le brief est tiré : une ligne ajoutée **avant** la copie arrive au prompt de la tentative suivante (`FORGED-113-DERIVED` vu dans l'appel 10, une livraison, au premier passage du test de la suite ; pas au passage de la sonde, c'est une course contre la copie) |
| rien d'autre | — |

Ce n'est pas un objet de [113] : c'est l'exposition que [94] a écrite pour
`<branche>.out` (ligne du gate du tableau), avec un lecteur que cette ligne ne
nommait pas — le prompt de la tentative suivante, par le brief. Écrit au
tableau (l. 35 et l. 74) et dans le ticket ; **à trancher à la passe**. Les
tests de la suite laissent ce fichier au survivant (`survivor.known`) pour
asserter tout le reste.

Le relevé parcourt tout `$TMPDIR` à chaque tour, ce qui prend des centaines de
millisecondes ([111]) : sans importance ici, l'état visé vit toute la nuit dans
le pilote, il n'y a pas de fenêtre courte à battre.

## Mesuré contre `main` (worktree, harnais neuf)

Les quatre tests neufs de run réel et de module rougissent sur le code d'avant,
chacun pour sa raison : le canari et le survivant du brief à 2 (un prompt porte
une marque du survivant), le survivant du compteur à 2 (`03-capability-skill-migrations`
ouvert), le heurt (`SELF-FREE`).

## Les entrées « 83 … » de `test/mutate.sh`, mesurées avant d'être retirées

Sur un worktree de la branche **avec le recensement de [83] remis** (fonctions,
variables, deux appels, `gate_witness_paths`) et les tests réécrits :
cinq VACUOUS (les tests qui restent ne voient plus rien de ce que le recensement
retirait), quatre DRIFTED (« no test matches » : tests retirés), `83 a refinement
is proposed as a hole` ok — celle-là reste.
