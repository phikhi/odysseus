# Sonde du tri de [115] (28/11/2026)

Sur `main` à `5ebe9ea` (merge de la passe du 28/11, code de [113]), branche
`tri-115`. C'est un **instrument**, pas un test : chaque cas finit par un
`set -e; false` volontaire. `rc=1` est donc attendu partout, et ce qu'on lit est
ce qu'il imprime avant. La sonde est hors de `test/` et les deux gates ne la
comptent jamais.

    bash test/run.sh .scratch/ralph-pack/sondes/triage-115/q1-apres-la-restauration.bats </dev/null

Environ 30 s par cas.

## q1 — la surface de son propre ticket, réécrite après la restauration

La passe (`../passe-28-11/o2`) a mesuré une écriture **entre** deux itérations.
Celle-ci tombe **dans** l'itération :

- un seul ticket (01-alpha), `MAX_PARALLEL=1`, lentilles et rétro coupés ;
- la session écrit sa surface et `src/rogue.txt`, et **rien dans le tracker** :
  `failures_protect_tracker` n'a rien à restaurer, et ne refuse donc pas le vert ;
- elle plante un process qui attend qu'un `ralph-gate.*` existe dans `$TMPDIR`
  (créé après la garde du tracker), puis réécrit **une fois** le
  `**Write-surface:**` de 01-alpha en `` `*` `` ;
- entre ce répertoire et la branche `scope`, le gate ouvre ses notes, lit la
  frontière et prend l'arbre.

| Cas | Ce qui arrive |
|---|---|
| **Q1** (deux runs) | Le survivant écrit après `ralph-gate.*`. Ensuite : `scope=green`, `01-alpha -> resolved`, `src/rogue.txt` **replié sur la branche** (`01-alpha: iteration delivered (gate green)`), `Write-surface` laissé à `*`, run `0`, aucun mot. Identique deux fois sur deux. |
| **Q1t** (témoin, aucun survivant) | `scope=red` deux fois, « *wrote src/rogue.txt, outside the declared write-surface* », 01-alpha `ready-for-human`, rien de replié. |

**Ce que ça décide.** La fenêtre de [21] tient ce qu'une session écrit pendant
qu'elle tourne. Le canari « *a session cannot widen its own write-surface* » ne
tient que ça. Les process qu'elle laisse écrivent après la restauration, et le
scope-guard lit le champ à chaud (`gate_write_surface` → `tracker_field`) quelques
millisecondes plus tard.

Un contrôle placé aux **bornes** d'une itération (avant le spawn, avant le
marquage) laisse passer ce cas. Il faut que la **décision** lise une valeur que
le pilote a prise, pas le fichier. D'où la forme retenue au tri (« épingle du
run »).

Même lecture à chaud, relevée par lecture du code et non mesurée :

- le corps du ticket lu par le prompt de la **lentille** pendant le gate
  (`lenses.sh`, `tracker_read_ticket`), c'est-à-dire l'AC sur lequel le juge
  statue ;
- celui de la re-découpe (`failures.sh`) et celui du rétro (`retro.sh`) ;
- `Failures` lu pour le numéro de tentative, après la restauration
  (`loop.sh`) ;
- la frontière (`select_frontier`) et la disjonction de [13]
  (`concurrency_clashes` → `gate_write_surface`).

## Pièges

- Dater « après la restauration » : `ralph-gate.*` apparaît dans `$TMPDIR` au
  `mktemp -d` de `gate_run`, après `failures_protect_tracker`. Un sondage toutes
  les 2 ms le voit avant que la branche `scope` lise la surface.
- La session ne doit **rien** écrire dans le tracker. Sinon la garde restaure,
  renvoie `1`, et l'itération n'a de toute façon pas le droit d'être verte : on
  mesurerait la mauvaise chose.
