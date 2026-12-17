# Sondes de la livraison de [125] — 16/12/2026

Code livré : commit `41fb66e` (branche `125-un-delai-recoit-son-armant`), `main` à `e359a31`. Chaque sonde lancée
**seule**, `TMPDIR` du scratchpad. Les scripts `*.sh` d'ici sont recopiés du scratchpad tels qu'ils ont tourné
(chemins absolus du scratchpad : à adapter pour les rejouer).

## Run réel : q1 et q2 du tri, rejouées en copie sur le code livré (`q1-livre.bats`, `q2-livre.bats`)

Même instrument que le tri (`../triage-125/proto.sh`, HOLD=take / releve / none), mais le délai est le vrai
`proc_countdown OWNER 5` / `gate__watchdog OWNER 2 <cible>`, et le propriétaire est lu par `proc_self` avant le
fork, comme les appelants le font. Trace : `q1-q2-trace-16-12.txt` (charge 16–23 : la sonde suivait l'AC sous
charge).

| | kill → fin | rc / statut | cible |
|---|---|---|---|
| q1 kill **avant** la prise | 34 ms | rc 1 | — |
| q1 kill **après** la prise | 0,98 s | rc 1 | — |
| q2 kill **avant le relevé** | 87 ms (relevé tenu par l'enrobage, pas 50 ms) | 0 | vivante |
| q2 kill **entre relevé et prise** | 27 ms | 0 | vivante |
| q2 kill **après** la prise | 0,98 s | 0 | vivante |

Conforme au ticket : ~40 ms avant la prise, ~1 s après (un pas du compte à rebours), cible vivante partout.

**Sur `main` (worktree détaché à `e359a31`)**, les sondes du tri telles quelles (`load` redirigé vers le worktree) :
rouges retrouvés — **q1a** `owner=1`, 5,1 s servies, rc 0 ; **q2a** statut 7, **cible abattue** ; **q2c** statut 7
(a servi ses 2 s, cible épargnée parce que son parent a changé). q1e : `proc_self` 4,5 ms, `proc_parent_of` 3,5 ms,
prise complète 11,7 ms.

## Raisons des rouges (`mut-reasons.sh`, trace `raisons-des-mutations-16-12.txt`)

Chaque mutation neuve appliquée dans une copie `rsync`, son témoin lancé seul, le message d'échec relevé :

- **découverte remise** : `proc.bats` « *killed before it takes its owner* » → « *served its time for an armer that
  died before it took its owner* » (et « *handed no owner* » rougit aussi : la découverte remplit un nom vide) ;
  `gate.bats`, les deux instants d'avant la prise → avant le relevé, **cible abattue** ; entre relevé et prise, cible
  épargnée mais **statut 7**. Après la prise : vert (normal, la découverte voit l'armant vivant).
- **`36 a deadline fires for a run that is gone`** (compte à rebours retiré du chien de garde) : les trois instants
  rougissent sur « *took down a process tree* ». **Deux corrections pendant la livraison**, mesurées : (1) le premier
  passage rougissait sur `kill_deadline_armer` — le chien de garde tire aussitôt, le faux run n'a plus rien à attendre
  et sort seul, le `kill -9` échouait : précondition, pas garantie → kill tolérant ; (2) le statut était asserté avant
  la cible → ordre inversé (la cible d'abord, c'est le tort ; le statut ensuite, c'est lui qui voit la découverte
  entre relevé et prise).
- **`44 an owner nobody can read`** (refus du vide retiré) : « *served its time with no owner to serve it for* ».
- **mauvais propriétaire, `$PPID`**, un par appelant, chacun rouge sur « le délai n'a pas tiré » : gate → *expected
  exit 4, got 0* (le `sleep 30` finit seul, ticket résolu) ; moniteur → *nothing killed the session* ; playthrough →
  pas de `rc=143` (121 s : le serveur finit seul) ; `proc_eval_bounded` → pas de `status=1`.
- **variante `$$`** : gate, moniteur, `proc_eval_bounded` rouges ; **playthrough VERT en 3 s** — son témoin appelle
  `playthrough__bounded` depuis le shell du faux run (`pack_run`), où `$$` EST l'armant. D'où `$PPID` dans les
  entrées.

## AC « sous charge » (`charge-125.sh`, trace `charge-trace-16-12.txt`)

12 `yes >/dev/null` (tués à la sortie, vérifié : 0 restant), 5 tours, chaque commande seule dans une copie `rsync` :
les tests réécrits (`proc.bats` 5, `gate.bats` 3) verts **5/5** ; les mutations `125 a deadline discovers…`,
`125 the gate's deadline discovers…`, `36 a deadline fires for a run that is gone`, `36 a countdown serves out…`,
`44 an owner nobody can read…` `ok` **5/5**. Charge de 4 au départ à 56 à la fin. La course de la `36` (VACUOUS en
livrant [127] puis [126]) n'est pas sortie : fermée par construction, le kill est ordonné par le délai.

## Gates (`gates-125.sh`, trace `gates-125.log`) et le rouge de la veille (`slow-halves.sh`, `slow-halves.log`)

Worktree figé à `41fb66e`. `run.sh` **1281/1/6** en 18,5 h ; `mutate.sh` **1409/0** en 5,6 h. Le rouge :
`smart-zone.bats` « *a stream arriving in slow halves is not silence* ». `pmset -g log` : **64 veilles** de la machine
pendant `run.sh` (dès 19:07 le 16/12), deux pendant `mutate.sh` (13:32 → 14:17 le 17/12). Un `sleep 3` du faux
`claude` qui enjambe une veille dépasse le délai de silence de 8 s. Rejoué seul en alternant branche (`41fb66e`) et
`main` (`e359a31`), machine éveillée : 3/3 vert de chaque côté, 32–33 s. **Lancer les gates sous `caffeinate -i`.**
