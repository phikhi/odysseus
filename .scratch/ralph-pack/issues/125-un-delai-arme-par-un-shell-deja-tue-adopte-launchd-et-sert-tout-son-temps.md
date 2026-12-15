# 125 — Un délai armé par un shell déjà tué adopte launchd et sert tout son temps

**What to build:** Qu'un compte à rebours (`proc_countdown`, `.claude/lib/proc.sh`) abandonne dès que le shell qui l'a armé a disparu, **y compris quand ce shell meurt avant que le compte à rebours ait pris son propriétaire**. Et que le test qui le dit (`test/proc.bats` : « *a deadline gives up the moment the shell that armed it is gone* ») mesure cette propriété au lieu de dépendre d'une course.

**Le défaut.** `proc_owner_take` **découvre** son propriétaire : c'est le parent de son propre shell, lu par `ps -o ppid=`. Si le shell qui arme meurt entre le fork et cette lecture, le compte à rebours est déjà orphelin. Son parent est alors **launchd (pid 1)**. `proc_owner_take` accepte 1 (il ne refuse que vide et 0), puis `proc_owner_gone` compare le parent à 1 et répond « toujours là » à chaque seconde. Le délai sert donc tout son temps.

**Mesuré le 10/12/2026** (`../sondes/livraison-123/s3-course-du-compte-a-rebours.bats`, deux tours) :

    take start 1796890721.779
    kill       1796890721.782 parent=14116
    take done  1796890721.796 owned=14151 owner=1
    pas revenu en 20 s

- Le `kill -9` tombe **3 à 5 ms** après le début de `proc_owner_take`, qui finit 12 à 17 ms plus tard avec `owner=1`.
- **Le test a la même course** : le faux run écrit `armed` dès le fork du compte à rebours, pas quand celui-ci a pris son propriétaire. Le test tue sur `armed`.
- Le test est **rouge 3/3 en isolé** sur la branche de [123] et **2/2 sur un worktree de `main` (`3ecbc66`)**, où `proc.sh`, `test/proc.bats` et `test/helpers/` sont identiques octet pour octet. Il était vert à la baseline du 08/12/2026 (1249/0/6) : c'est le timing de la machine qui a changé, pas le code. Hors harnais, avec 2 s entre l'armement et le kill, le compte à rebours voit `now=1` et rend 1 à la seconde suivante.
- **Ce que ça fausse dans `mutate.sh`** : l'entrée `36 a countdown serves out a run that is gone` vise ce test. Puisqu'il est rouge sans mutation, elle rend `ok` **gratuitement** (gate complet du 09-10/12, ligne 265 du journal). Elle est à rejouer une fois le test réparé.

**Ce que le pack expose** (lu, pas rejoué en run réel). Quatre appelants découvrent leur propriétaire :
- le chien de garde du gate (`gate.sh:4339`) ;
- la grâce du moniteur (`monitor.sh:195`) ;
- le délai du playthrough (`playthrough.sh:354`) ;
- `proc.sh:761`.

`loop.sh:1053` le **reçoit** (`proc_owner_take "$$"`). Un pilote tué par `kill -9` dans les ~15 premières millisecondes d'un délai laisse donc un processus qui compte jusqu'à `GATE_TIMEOUT` (1800 s par défaut), puis qui vérifie le lien de parenté de sa cible avant de tirer. C'est le défaut que [36] avait fermé, rouvert dans une fenêtre étroite.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/proc.sh`, `test/proc.bats`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - le test ne tue le faux run qu'une fois le propriétaire pris (un marqueur écrit **par le compte à rebours**, pas par le shell qui l'arme), et un second test tue **avant** cette prise ;
  - dans les deux cas, le compte à rebours rend 1 sans servir son temps ;
  - l'entrée `36 a countdown serves out a run that is gone` est rejouée et rend `ok` sur un test vert sans mutation.

## Comments

- **Ouvert en livrant [123]** (10/12/2026). C'est le seul rouge du gate complet `run.sh` de cette livraison : 1257 tests, 1 échec, 6 skips. Sur décision de Philippe, [123] est livré avec ce rouge consigné comme préexistant.
- **À trancher au tri.**
  - Refuser `owner=1` dans `proc_owner_take` : un shell qui arme n'est jamais launchd sur darwin, mais il pourrait l'être en conteneur (`bash loop.sh` en pid 1).
  - Ou faire **passer** le propriétaire par le shell qui arme, comme `loop.sh` le fait déjà. En bash 3.2, un sous-shell n'a ni `$BASHPID` ni d'autre nom que celui que `proc_self` lui trouve.
  - Ou les deux.
  - Le commentaire du test voisin (« *A deadline discovers its owner — there is no other name for the shell that armed it* ») est la contrainte à relire d'abord.
- **Écrit par la passe du 10/12/2026** (`../sondes/passe-10-12/README.md`).
  - **Rejoué à l'identique** : `../sondes/livraison-123/s3-*.bats` rend `kill` et `take start` dans la **même milliseconde**, `owner=1`, pas revenu en 20 s. `ps -o ppid=` coûte 2,6 ms par appel sur cette machine ; une prise complète (`proc_self` + `proc_parent_of`) en coûte 12 à 17. Le test tenait tant que le harnais mettait plus longtemps que ça à voir `armed` : **une marge de vitesse, pas une propriété**.
  - **`test/gate.bats:3920`** (« *the gate's deadline does not fire once the run that armed it is gone* ») a **le même motif** : `armed` est écrit au fork de `gate__watchdog`, et le test tue dessus. Lu, pas mesuré : `gate__watchdog` relève le parent de chaque cible (`gate.sh:4333`) **avant** sa prise (`proc_countdown`, l. 4339), donc le kill a deux fenêtres.
    - Kill **entre le relevé et la prise** : propriétaire = 1, le délai sert ses 2 s, puis le lien de la cible (`sleep 30`, rattachée à launchd par le même kill) a changé et il ne tire pas. Parti avant les 5 s du test : **vert, mais pas pour sa raison** (« a servi son délai et n'a trouvé personne », pas « a abandonné dès la mort du run »).
    - Kill **avant le relevé** : parent relevé = 1, toujours 1 à l'échéance, donc il tire sur le `sleep 30` orphelin : rouge (« *took down a process tree* »).
    - Aucune entrée de `test/mutate.sh` ne vise ce test avec la mutation qui retire `proc_owner_gone`. Les deux tests de délai sont à réécrire ensemble, avec le marqueur écrit **par le délai** après sa prise.
- **Vu en livrant [127]** (11/12/2026), deux courses de la même famille, sur une machine lente ce jour-là (gates complets ×5 à ×20 plus lents que d'habitude), toutes deux vertes rejouées seules (3/3) :
  - `mutate.sh` : `VACUOUS 36 a deadline fires for a run that is gone`. La mutation retire `proc_countdown "$limit" || return 0` de `gate__watchdog` (`gate.sh:4339`, l'un des quatre appelants qui découvrent leur propriétaire). Le délai tire donc tout de suite, mais il revérifie le parent de la victime avant de tuer. Si le test a déjà tué le shell armant, le parent est 1 et la victime est épargnée : le test reste vert. Le test (`gate.bats` « *the gate's deadline does not fire once the run that armed it is gone* ») ne tient sa mutation que si le délai est plus rapide que le `kill -9` du test.
  - `run.sh` : `gate.bats:4352` (« *the coverage line of the language gate comes off the branch that measured it* ») : `survivor.saw` absent, le survivant n'a pas atteint le gate pendant le `sleep 1` de `TEST_CMD`. Précondition manquée, pas la garantie.
  - À poser au tri : si [125] change la façon dont un délai connaît son propriétaire, rejouer ces deux-là sous charge.
- **Vu en livrant [126]** (14–15/12/2026, gates sur le commit `71921a6`, worktree figé, charge de fond 4–19 : démons du système) :
  - `run.sh` : **`proc.bats:79` vert**, la seule fois depuis [123]. [126] ne touche de `proc.sh` qu'un commentaire : c'est le minutage, pas une réparation. Le défaut reste ouvert.
  - `mutate.sh` : `VACUOUS 36 a deadline fires for a run that is gone` encore (vert 3/3 rejoué seul), et **une troisième course** : `VACUOUS 06 the fake allocates its call slots without a test-and-set` (`lenses.bats`, « *tagged ticket, and a sensitive surface* »). Sans test-and-set, le faux `claude` ne rougit que si deux lentilles d'une itération le démarrent dans la même fenêtre de quelques microsecondes : probabiliste. Rejouée sous la charge qui suivait le gate : VACUOUS, VACUOUS, ok ; puis en alternant branche et `main`, machine calmée : **5/5 ok de chaque côté**, mêmes durées (24–29 s). Pas une régression ; une mutation qui dépend d'une collision n'est pas un témoin fiable sous charge, comme celle de la `36`.
