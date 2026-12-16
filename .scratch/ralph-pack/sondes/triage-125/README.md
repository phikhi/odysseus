# Sondes du tri de [125] — 16/12/2026

`main` à `28b59e9`. Chaque sonde lancée **seule**, `TMPDIR` du scratchpad, charge de fond 3,6–4,6 (démons du
système, 12 cœurs). Microbats n'imprime que sur échec : chaque test d'une sonde finit par `false`.

    TMPDIR=<scratchpad> bash test/run.sh .scratch/ralph-pack/sondes/triage-125/q1-compte-a-rebours.bats
    TMPDIR=<scratchpad> bash test/run.sh .scratch/ralph-pack/sondes/triage-125/q2-chien-de-garde.bats

## L'instrument : ordonner la course au lieu de la subir

`proto.sh`, sourcé par le corps du faux run au-dessus des libs du pack. Il recopie `proc_owner_take` (et
`proc_parent_of`) par `eval "orig_$(declare -f …)"` et les enrobe :

- `HOLD=take` : le délai entre dans sa prise, l'annonce (`in-take`), puis **attend** `killed`, que le test écrit
  après le `kill -9` du shell armant et son `wait`. C'est l'ordre « kill avant la prise », forcé.
- `HOLD=releve` : idem sur le premier `proc_parent_of` du chien de garde, son relevé des cibles (`gate.sh:4333`).
- `HOLD=none` : la prise se fait librement, et `taken` est écrit **après** elle. C'est le marqueur « écrit par le
  délai » que le ticket demande : le test tue sur `taken`, jamais sur un `armed` écrit par le shell qui arme.

`proto.sh` porte aussi le **prototype B** : `proc_countdown_b OWNER LIMIT [PID…]` (refus d'un propriétaire vide,
`proc_owner_take "$owner"`), et `gate__watchdog_b OWNER LIMIT PID…`, recopié de `gate.sh` 4328–4356 sauf le premier
argument. Le shell armant fait `proc_self` **avant** le fork et passe `$PROC_SELF`.

## q1 — le compte à rebours seul (délai de 5 s ; rc 0 = « a servi son temps » = l'appelant TIRERAIT)

| | kill | prise | fin |
|---|---|---|---|
| q1a actuel, kill **avant** la prise | .755 | .807 `owner=1` | **+5,1 s, rc 0** |
| q1b B, kill **avant** la prise | .320 | .344 `rc=1 owner=<armant>` | **+34 ms, rc 1** |
| q1c actuel, kill **après** la prise | .789 | .754 | +0,99 s, rc 1 |
| q1d B, kill **après** la prise | .235 | .205 | +1,00 s, rc 1 |

q1e, coûts (×50, moyenne) : `proc_self` **6,1 ms**, `proc_parent_of` 4,5 ms, prise complète 15,7 ms (fork du
sous-shell compris). Le prix de B est **un `proc_self` par armement**, dans le shell qui arme.

## q2 — le chien de garde du gate (`gate__watchdog`, 2 s, une cible `sleep 30` fille du shell armant)

| | statut | durée | cible |
|---|---|---|---|
| q2a actuel, kill **avant le relevé** | **7** (a tiré) | 2,1 s | **ABATTUE** |
| q2b B, kill avant le relevé | 0 | 42 ms | vivante |
| q2c actuel, kill **entre relevé et prise** | **7** | 2,0 s | vivante (son parent a changé : épargnée) |
| q2d B, kill entre relevé et prise | 0 | 38 ms | vivante |
| q2e actuel, kill après la prise | 0 | 1,0 s | vivante |
| q2f B, kill après la prise | 0 | 1,0 s | vivante |

Les deux prédictions du commentaire de la passe du 10/12 sont mesurées : **avant le relevé**, le parent relevé
est 1, toujours 1 à l'échéance, donc le chien de garde tire sur l'orphelin ; **entre les deux**, il sert son temps
et ne trouve personne. Le test actuel (`gate.bats:3920`) est vert dans ce second cas, pour une autre raison que
la sienne. Il ne regarde ni le statut ni la durée.

## q3 — chaque appelant a-t-il un témoin « le délai tire encore » ?

`witness.sh` (dans le scratchpad, recopié ici) : copie `rsync` de l'arbre, avec la mutation `36 no deadline ever
serves its time` appliquée (`proc_countdown() { return 1;`). Puis chaque test candidat, seul, sous `alarm 400`.
Résultat (16/12, 4 min 06 en tout), **cinq rouges sur cinq** :

| appelant | témoin | durée |
|---|---|---|
| gate | `failures.bats` « *hangs is red* » | 43 s |
| gate | `gate.bats` « *run that armed it is there* » | 25 s |
| moniteur | `smart-zone.bats` « *killed after the grace* » | 26 s |
| playthrough | `playthrough.bats` « *a command the deadline stopped is not accused* » | 121 s (attend la fin du `sleep 120` du serveur) |
| `proc_eval_bounded` | `proc.bats` « *taken down at its bound, said, and refused* » | 31 s |

Ce qui reste à mesurer à la livraison : qu'un mauvais propriétaire sur UN appelant rougit SON témoin (ici, tous
les délais étaient éteints à la fois).

## Pourquoi pas « refuser `owner=1` »

Lu, pas mesuré : la mesure n'est faisable que sur darwin.

- Sur Linux, un orphelin est adopté par le plus proche **subreaper** (`PR_SET_CHILD_SUBREAPER`, par exemple
  `systemd --user`), dont le pid n'est pas 1. La course y donnerait `owner=<subreaper>`, pas 1 : non vue.
- Un pilote lancé en pid 1 (conteneur, `bash loop.sh` en point d'entrée) arme lui-même certains délais. Refuser 1
  les rendrait incapables de servir leur temps : gate et playthrough **sans borne**.

Le pack se dit utilisable sous Linux (`proc.sh:879`). B ne dépend ni de l'un ni de l'autre : le lien comparé est
celui que le shell armant a nommé avant le fork.
