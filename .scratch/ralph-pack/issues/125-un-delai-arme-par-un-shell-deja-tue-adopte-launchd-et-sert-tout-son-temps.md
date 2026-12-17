# 125 — Un délai armé par un shell déjà tué adopte launchd et sert tout son temps

**What to build:** Qu'un compte à rebours (`proc_countdown`, `.claude/lib/proc.sh`) abandonne dès que le shell qui l'a armé a disparu, **y compris quand ce shell meurt avant que le compte à rebours ait pris son propriétaire**. Et que le test qui le dit (`test/proc.bats` : « *a deadline gives up the moment the shell that armed it is gone* ») mesure cette propriété au lieu de dépendre d'une course.

**Tranché au tri (16/12/2026) : le propriétaire d'un délai est _passé_ par le shell qui l'arme, jamais _découvert_ par le délai.** Ce shell lit son propre pid (`proc_self`) **avant** le fork et le passe à `proc_countdown`, comme `loop.sh` passe `$$` à l'itération depuis [44]. Voir la section « Trié le 16/12/2026 » plus bas.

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

**Mesuré au tri (16/12/2026)** (`../sondes/triage-125/`, README ; `main` à `28b59e9`). Les sondes **ordonnent** la course au lieu de la subir : une copie `declare -f` de `proc_owner_take` attend, avant de prendre, que le test ait tué le shell armant. Les écarts de vitesse de la machine n'y jouent plus.
- **Compte à rebours seul, délai de 5 s, kill avant la prise** : `owner=1`, délai servi en entier, **rc 0**. L'appelant tirerait. Avec le propriétaire passé par l'armant (prototype) : refus en **34 ms**, rc 1.
- **Chien de garde du gate, kill avant le relevé de ses cibles** (`gate.sh:4333`) : le parent relevé est 1 et l'est encore à l'échéance. Le chien de garde **abat la cible orpheline** (statut 7). Kill **entre le relevé et la prise** : il sert ses 2 s et épargne la cible, parce que le parent de celle-ci a changé. Le test du gate est vert dans ce cas, pour une autre raison que la sienne. Avec le propriétaire passé : **statut 0 en 40 ms, cible vivante**, dans les deux fenêtres d'avant la prise. Après la prise, l'abandon prend ~1 s (un pas du compte à rebours), aujourd'hui comme demain.
- **La vérification de la cible ne rattrape donc pas le défaut.** Elle compare le parent de la cible à l'armement et à l'échéance. Quand le kill tombe avant le relevé, les deux lectures valent 1.
- Coût du remède : `proc_self` = **6,1 ms**, une fois par armement, dans le shell qui arme.

**Blocked by:** None

**Write-surface:** `.claude/lib/proc.sh`, `.claude/lib/gate.sh`, `.claude/lib/monitor.sh`, `.claude/lib/playthrough.sh`, `test/helpers/harness.bash`, `test/proc.bats`, `test/gate.bats`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** resolved

Trié le 16/12/2026 (dernier commentaire). Décisions de Philippe (les trois recommandées) :
- **le propriétaire d'un délai est passé par le shell qui arme**, lu par `proc_self` avant le fork. La forme qui découvre disparaît. **Refuser `owner=1` est écarté** : la défense ne tient que sur darwin. Sur Linux, un orphelin est adopté par un *subreaper* (`systemd --user`) dont le pid n'est pas 1. Et un pilote en pid 1 (conteneur) aurait des délais qui ne servent jamais ;
- **les preuves** : des tests ordonnés par un marqueur qu'écrit le délai, plus **une mutation « mauvais propriétaire » par appelant**, rouge sur le témoin « le délai tire encore » de cet appelant ;
- **le périmètre** : la famille du délai seule. `gate.bats:4352` (un survivant rate le `sleep 1` de `TEST_CMD`) et `VACUOUS 06` (collision des créneaux du faux `claude`) restent des courses connues de la baseline. Ce sera la matière de la prochaine passe.

Les mesures et les numéros de ligne viennent de `../sondes/triage-125/README.md` (`main` à `28b59e9`).

- [x] **Le propriétaire d'un délai est passé, jamais découvert.**
  - `proc_countdown OWNER LIMIT [PID…]`. `OWNER` est le pid du shell qui arme, lu par `proc_self` **dans ce shell, avant le fork**, et gardé aussitôt dans une locale. `PROC_SELF` est une globale que d'autres lisent (`gate.sh:4186`).
  - Un `OWNER` vide ou `0` est refusé : rc 1, sans servir.
  - `proc_owner_take` exige son argument. La forme `${1:-$(proc_parent_of "$PROC_OWNED")}` (`proc.sh:1179`) disparaît : elle n'a plus d'appelant. `loop.sh:1049` ne change pas.
  - Ne **pas** ajouter de refus de `1` (décision ci-dessus).
- [x] **Les quatre appelants passent le pid de leur armant** (coût mesuré : 6 ms par armement) :
  - le gate : `proc_self` avant `gate__watchdog … &` (`gate.sh:4501`). `gate__watchdog` prend le propriétaire en premier argument et le passe à `proc_countdown` (l. 4339). Les **cinq** appels directs de `test/gate.bats` (3937, 3978, 4028, 4075, 5051) suivent ;
  - le moniteur : avant `monitor__reaper … &` (`monitor.sh:160`), puis la l. 195 ;
  - le playthrough : avant le `( … ) &` de `playthrough__bounded` (`playthrough.sh:353`), puis la l. 354 ;
  - `proc_eval_bounded` : dans son sous-shell externe, avant le fork du délai (`proc.sh:761`).
  
  La signature de `playthrough__bounded`, de `proc_eval_bounded` et de `monitor__terminate` ne change pas.
- [x] **Les commentaires qui disent « discover » sont réécrits** : `proc.sh` 1167–1174 (`proc_owner_take` : « *A deadline … can only discover it* ») ; `proc.sh` 1219–1231 (`proc_countdown` : « *Who it serves is discovered rather than passed, and that is the point* », puis « *a future caller that forgot to fork would otherwise overwrite the owner* », qui devient faux : un appelant qui oublie de forker se refuse désormais lui-même) ; `test/proc.bats` 115 et 144. Ce qu'ils doivent dire :
  - le shell armant **a** un nom pour lui-même : `proc_self`, au prix d'un fork ;
  - ce que [36] avait rejeté, c'est `$$` (le run, pas l'armant) et `kill -0` (un numéro). Pas un lien vers l'armant nommé avant le fork ;
  - c'est l'argument que [44] a écrit pour l'itération (« *discovery … would put init in the pilot's place* »), appliqué aux délais.
- [x] **Les tests sont ordonnés par un marqueur, jamais par le minutage.**
  - **Le marqueur.** Un helper de `test/helpers/harness.bash` (gabarit : `../sondes/triage-125/proto.sh`) recopie `proc_owner_take` par `eval "orig_$(declare -f proc_owner_take)"`. Il écrit `taken` **après** la prise, ou il attend `killed` **avant** elle. Un seul helper sert aux deux fichiers.
  - **`test/proc.bats:79` réécrit.** Le test tue sur `taken`. Attendu : rc 1, revenu bien avant la limite (60 s de délai contre 10 s de patience, comme aujourd'hui).
  - **Un test neuf, kill AVANT la prise** (la prise attend `killed`). Attendu : rc 1, revenu bien avant la limite. Il est rouge sur `main` (mesuré, q1a : rc 0 après tout le délai).
  - **`test/gate.bats:3920` réécrit en trois instants** : avant le relevé, entre le relevé et la prise, après la prise. Le test lit le **statut** du chien de garde, en l'enveloppant dans `( rc=0; gate__watchdog … || rc=$?; … ) &` : une seule couche de fork, comme le vrai `&`. Il exige **0** (a abandonné) et pas 7 (a servi), **et** la cible vivante. Il attend « `taken` **ou** fin du chien de garde », jamais un marqueur écrit par le shell armant. Ainsi la mutation qui retire le compte à rebours rougit sur la cible abattue (l'assertion de la garantie), pas sur une précondition, et sans course.
  - **Tout test d'un délai forke le compte à rebours.** Un shell qui passe son propre pid à un délai qu'il exécute **sans** fork se refuse toujours : son parent n'est pas lui. Le test serait vert par construction. « *a deadline that cannot read a parent link refuses to serve its time* » (`test/proc.bats` 113–136) appelle aujourd'hui `proc_countdown 60` sans fork : il faut le forker.
- [x] **Le refus d'un propriétaire vide a son propre test.**
  - Pourquoi : une fois le propriétaire passé, le `ps` muet de « *cannot read a parent link* » n'atteint plus le contrôle « vide ou 0 » (`proc.sh:1180`). Le propriétaire vient de `sh` et non de `ps`, et c'est `proc_owner_gone` qui refuse. Ce test resterait vert sous la mutation `44 an owner nobody can read is taken all the same` (`mutate.sh:2540`) : elle deviendrait VACUOUS.
  - À faire : la recibler sur un test neuf, « un propriétaire vide est refusé » (`proc_countdown '' 60`, forké : rc 1 sans servir).
- [x] **Les mutations** (`test/mutate.sh`), chacune rouge sur un test vert sans mutation :
  - `36 a countdown serves out a run that is gone` vise le test « kill après la prise ». **À rejouer** : aujourd'hui elle rend `ok` gratuitement, puisque le test est rouge sans mutation ;
  - `36 a deadline fires for a run that is gone` vise le `gate.bats` réécrit, et doit rougir sur la cible abattue ;
  - **neuve** : retour à la découverte (`proc_countdown` appelle `proc_owner_take` sans argument, avec la forme `${1:-…}` remise). Doivent rougir : les tests « kill avant la prise », l'unitaire **et** celui du gate ;
  - **quatre neuves, « mauvais propriétaire », une par appelant** : le pid passé est remplacé par un pid qui n'est pas l'armant, et le témoin « le délai tire encore » de l'appelant doit rougir. Attention, `$$` n'est pas toujours un mauvais pid : un test qui arme depuis le shell du faux run a `$$` = l'armant. Vérifier que chaque mutation rougit **pour sa raison**. Les témoins, mesurés au tri (q3 : tous rouges quand aucun délai ne sert) :
    - gate : `test/failures.bats` « *hangs is red* » (43 s) ;
    - moniteur : `test/smart-zone.bats` « *killed after the grace* » (26 s) ;
    - playthrough : `test/playthrough.bats` « *a command the deadline stopped is not accused…* » (121 s : sans délai, il attend la fin du `sleep 120` du serveur) ;
    - `proc_eval_bounded` : `test/proc.bats` « *taken down at its bound, said, and refused* » (31 s) ;
  - **re-ancrer** les entrées dont la ligne change : `mutate.sh` 679, 683 et 1029 (`gate__watchdog "$GATE_TIMEOUT" $pids &`), 1117 (`monitor__reaper "$pid" "$grace" &`), 1873 (`proc_countdown "$limit" || return 0`), 7855, 7859 et 7863 (`proc_countdown "$limit" "$pid" || exit 0`). Lancer `mutate.sh -n` d'abord (jamais pendant une suite) ; un `DRIFTED` veut dire : revérifier que la garantie est encore portée.
- [x] **Sous charge.** Les tests réécrits et leurs mutations rendent le même verdict **5 fois sur 5** sous une charge de fond (par exemple 12 `yes >/dev/null`, tués ensuite), chaque test lancé seul. La course de la `36` sous charge (VACUOUS en livrant [127] puis [126]) doit avoir disparu par construction : c'est ce point qui le mesure.
- [x] **La frontière** (`docs/frontiere-de-confiance.md`, ligne « *Le pack n'agit plus quand le run est mort* », l. 29) :
  - « `proc_countdown`, qui **découvre** qui il sert » devient « reçoit » ;
  - écrire la fenêtre (≈ 16 ms entre le fork et la prise, q1e) et ce qu'elle permettait (q2a : une cible abattue au nom d'un run mort) ;
  - écrire que refuser 1 est écarté, et pourquoi ;
  - **aucune surface neuve pour une session** : le pid vient de `sh -c 'echo $PPID'`, dans le shell qui arme. Aucun fichier, aucune variable exportée. `sh` et `ps` sont résolus comme avant.
- [x] `bash test/run.sh` et `bash test/mutate.sh` verts, canari compris. La baseline perd son rouge (`proc.bats:79`) : **N/0/6**. Les deux courses restantes (`gate.bats:4352`, `VACUOUS 06`) sont hors de [125] : si elles sortent, les rejouer seules.
- [x] **Sonder le run réel.**
  - Rejouer `../sondes/triage-125/q1` et `q2` **en copie**, avec le vrai code livré à la place du prototype. Attendu : rc 1 (q1) ou statut 0 (q2), en ~40 ms quand le kill tombe avant la prise et en ~1 s quand il tombe après, cible vivante partout.
  - Sur `main` dans un worktree : retrouver les rouges de q1a, q2a et q2c.
- [x] **Ce que le ticket suivant hérite**, à écrire dans le commentaire de `proc_countdown` : **tout délai neuf passe le pid de son armant, lu avant le fork**. Tout test d'un délai tue sur un marqueur écrit par le délai (le helper), jamais sur un marqueur du shell armant. Aucun ticket ouvert n'arme de délai au 16/12/2026 (vérifié : [118] [121] [122] [124] [128] [129]).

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
- **Trié le 16/12/2026** (branche `tri-125`, `main` à `28b59e9`). Sondes dans `../sondes/triage-125/` (README, `proto.sh`, `q1`, `q2`, `q3`). Chacune a été lancée **seule**, avec le `TMPDIR` du scratchpad, sous une charge de fond de 3,6 à 4,6. Rien n'a été touché sous `.claude/` ni sous `test/` : **baseline inchangée, 1277/1/6 · 1403/0**.
  - **Appelants re-dérivés.**
    - `proc_countdown` : quatre appelants, `gate.sh:4339` (dans `gate__watchdog`), `monitor.sh:195`, `playthrough.sh:354` et `proc.sh:761`.
    - `proc_owner_take` : `proc_countdown` et `loop.sh:1049`. Le corps du ticket dit 1053, c'était avant [126].
    - `proc_owner_gone` : `proc_countdown`, `concurrency.sh:513` et `loop.sh:926`.
    - Appels directs dans la suite : `gate__watchdog` ×5 dans `test/gate.bats`, `proc_countdown` ×2 dans `test/proc.bats`.
  - **Trouvé au tri : la vérification de la cible ne rattrape pas le défaut** (q2a). La passe l'avait lu, le tri l'a mesuré. Un kill avant le relevé donne un parent relevé à 1, encore 1 à l'échéance : le chien de garde abat l'orphelin. Le défaut n'est donc pas « un délai qui dort pour rien » : c'est le tir de [36], rouvert.
  - **La course de la `36` sous charge a la même racine.** Les tests tuent sur un marqueur écrit par le shell armant (`armed`), donc l'ordre entre le kill et le délai dépend de la vitesse de la machine. Ordonner sur un marqueur écrit par le délai la ferme par construction : c'est l'AC « sous charge ».
  - **q3, les témoins par appelant** : copie `rsync` de l'arbre où `proc_countdown` ne sert jamais (mutation `36 no deadline ever serves its time`), puis chaque test seul :
    - gate : `failures.bats` « *hangs is red* » rouge, 43 s ; `gate.bats` « *run that armed it is there* » rouge, 25 s ;
    - moniteur : `smart-zone.bats` « *killed after the grace* » rouge, 26 s ;
    - playthrough : `playthrough.bats` « *a command the deadline stopped is not accused…* » rouge, 121 s (il attend la fin du `sleep 120` du serveur) ;
    - `proc_eval_bounded` : `proc.bats` « *taken down at its bound, said, and refused* » rouge, 31 s.
    - **Chaque appelant a donc un témoin.** Une mutation « mauvais propriétaire » sur un seul appelant doit rougir le sien : c'est l'AC « mutations ».

  - **Pour la session qui livre.** Lire ce ticket en entier et le README des sondes. Re-dériver les appelants. Mesurer chaque rouge sur `main` d'abord, dans un worktree. Rejouer q1 et q2 **en copie** sur le code livré. Sondes et tests « sous charge » toujours seuls, jamais à côté d'un gate. C'est une livraison : les passes passent à **3/5**.
- **Livré le 16/12/2026** (branche `125-un-delai-recoit-son-armant`, code du commit `41fb66e`). Mesures : `../sondes/livraison-125/README.md`.
  - **Le code** (`proc.sh`, `gate.sh`, `monitor.sh`, `playthrough.sh`).
    - `proc_countdown OWNER LIMIT [PID…]` ; `proc_owner_take "$owner"`. `proc_owner_take` : `PROC_OWNER="${1:-}"`, la forme `${1:-$(proc_parent_of …)}` est retirée ; le refus « vide ou 0 » reste **là seulement** (le doubler dans `proc_countdown`, comme le prototype du tri, aurait rendu la `44` VACUOUS). `loop.sh` inchangé.
    - **Les quatre appelants** lisent leur nom dans le shell qui arme, avant le fork, dans une locale `owner` : `gate__await` (puis `gate__watchdog OWNER LIMIT PID…`), `monitor__terminate` (puis `monitor__reaper OWNER PID GRACE` — signature changée, le ticket ne le disait pas), `playthrough__bounded`, `proc_eval_bounded` (dans son sous-shell externe). Le `proc_self` n'est payé que quand un délai est armé.
    - **Commentaires réécrits** : `proc_owner_take` (le propriétaire est toujours passé ; la fenêtre et ce qu'elle a coûté, mesurés ; pourquoi 1 n'est pas refusé), `proc_countdown` (signature ; ce que [36] avait refusé était `$$` et `kill -0`, pas un nom passé par l'armant ; **ce que doit tout délai neuf et son test**, question 4), `gate__watchdog` (OWNER ; la vérification de la cible ne remplace pas celle du propriétaire, q2a), `test/proc.bats` (« *owner handed in* »).
  - **Le harnais** (`test/helpers/harness.bash`) : `write_deadline_marker` (gabarit `proto.sh` : enrobe `proc_owner_take` et `proc_parent_of` par `declare -f`, `DEADLINE_HOLD` vide / `take` / `aim`, marqueurs `taken`, `in-take`, `in-aim`), `kill_deadline_armer` (kill -9, `wait`, puis `killed`) et `wait_for_either` (le marqueur **ou** la fin du délai : une mutation qui retire la prise rougit sur l'assertion, pas sur un marqueur jamais venu).
  - **Les tests.** `test/proc.bats` : « *gives up the moment the shell that armed it is gone* » tue sur `taken` ; **neuf** « *killed before it takes its owner* » (la prise attend `killed`) ; « *cannot read a parent link* » forké (refusé par le lien désormais, tenu deux fois — à la prise et à chaque pas — donc sans mutation à une ligne, écrit dans le test) ; **neuf** « *handed no owner* » (`proc_countdown '' 60`, forké). `test/gate.bats` : le test de [36] devient **trois tests** (avant le relevé / entre relevé et prise / après la prise), sur un corps commun `gate_watchdog_orphaned` qui arme comme `gate__await`, lit le statut par une seule couche de fork, asserte **la cible d'abord, puis le statut 0** ; les quatre autres appels directs suivent la signature. `test/smart-zone.bats` : l'appel direct de `monitor__reaper` suit (**écart de write-surface**, voir plus bas).
  - **Rouge sur `main`**, mesuré par les sondes du tri rejouées sur un worktree détaché à `e359a31` : q1a `owner=1`, 5,1 s servies, rc 0 ; q2a statut 7, **cible abattue** ; q2c statut 7. Les tests neufs ne tournent pas tels quels sur `main` (signature) : c'est la mutation « découverte remise » qui tient lieu de `main`, et elle les rougit.
  - **Mutations** (`test/mutate.sh`, 1403 → **1409**) :
    - **neuves** : `125 a deadline discovers its owner again` (deux éditions : `proc_owner_take` sans argument + `${1:-$(proc_parent_of …)}` remis ; vérifié que les deux s'appliquent) → `proc.bats` « *killed before it takes its owner* », et sa jumelle `125 the gate's deadline discovers…` → les deux instants d'avant la prise du gate ; **quatre « mauvais propriétaire »**, `owner="$PPID"` : gate → `failures.bats` « *hangs is red* », moniteur → `smart-zone.bats` « *killed after the grace* », playthrough → `playthrough.bats` « *deadline stopped is not accused* », `proc_eval_bounded` → `proc.bats` « *taken down at its bound* ». Chacune rouge **pour sa raison** (« le délai n'a pas tiré » : run rc 0 après le `sleep 30`, session jamais KILLée, pas de 143, pas de refus).
    - **`$$` n'est pas un mauvais pid partout, mesuré** : gate, moniteur et `proc_eval_bounded` rouges, **playthrough vert en 3 s** (son témoin arme depuis le shell du faux run, `pack_run` : `$$` y est l'armant). D'où `$PPID`, jamais l'armant ; écrit en tête des entrées.
    - **`44 an owner nobody can read is taken all the same`** reciblée sur « *handed no owner* » (elle serait devenue VACUOUS sur « *cannot read a parent link* », comme le tri l'avait lu).
    - **`36 a countdown serves out a run that is gone`** rejouée : `ok` (elle ne l'est plus gratuitement, le test est vert sans mutation). **`36 a deadline fires for a run that is gone`** rougit sur la cible abattue aux trois instants — après deux corrections mesurées : le premier passage rougissait sur `kill_deadline_armer` (le chien de garde muté tire aussitôt, le faux run sort seul, le `kill -9` échouait : précondition) → kill tolérant ; et le statut était asserté avant la cible → ordre inversé.
    - **Ré-ancrées** : les neuf du ticket (679, 683, 1029, 1117, 1873, 7855/7859/7863) plus **une dixième**, `06 a lens that never returns is left to hang` (`mutate.sh -n` : DRIFTED, son ancre contient la ligne `local` de `gate__await`, qui gagne `owner` ; la garantie est toujours portée : `GATE_TIMEOUT=0` désarme toujours le chien de garde).
    - Les 32 entrées touchées, dans une copie `rsync` : **32 `ok`**.
  - **Sous charge** (12 `yes`, 5 tours, chaque commande seule) : tests réécrits verts 5/5, cinq mutations (découverte ×2, `36` ×2, `44`) `ok` 5/5 ; charge 4 → 56. La course de la `36` n'est pas sortie : fermée par construction.
  - **Sonder le run réel** : q1 et q2 rejouées en copie sur le code livré (`../sondes/livraison-125/q1-livre.bats`, `q2-livre.bats`) — kill avant la prise : rc 1 / statut 0 en **27 à 87 ms** ; après : **0,98 s** ; cible vivante partout. Sur `main` : les rouges de q1a, q2a, q2c retrouvés (ci-dessus).
  - **Gates** : code du commit `41fb66e`, worktree figé, rien d'autre du pack ne tournant.
    - `bash test/run.sh` : **1281 tests, 1 failure, 6 skipped** (16/12 16:48 → 17/12 11:15, **18,5 h**). 1277 + 4 (`proc.bats` +2, `gate.bats` +2 : un test devenu trois). **`proc.bats:79` est vert** : le rouge de la baseline est levé. Le 1 : `smart-zone.bats` « *a stream arriving in slow halves is not silence* » (« *hung, terminated* »). **La machine a dormi 64 fois pendant ce gate** (`pmset -g log`, dès 19:07 le 16/12, toute la nuit) : un `sleep 3` du faux `claude` qui enjambe une veille dépasse le délai de silence de 8 s. [125] ne touche du moniteur que l'armement du reaper, après la décision de tuer. Rejoué **seul en alternant branche et `main`** (worktrees `41fb66e` / `e359a31`), machine éveillée : **3/3 vert de chaque côté**, 32–33 s partout. Pas une régression.
    - `bash test/mutate.sh` : **1409 mutations, 0 not ok** (17/12 11:15 → 16:53, 5,6 h). Deux veilles pendant ce gate aussi (13:32 → 14:17) : une entrée dont le test rougit à cause d'une veille lirait `ok` à tort. Les 32 entrées que [125] touche ont été vérifiées à part (raisons des rouges relevées, 5/5 sous charge pour cinq d'entre elles) ; les autres visent du code inchangé et étaient `ok` à la baseline. Les courses connues (`36`, `06`, `gate.bats:4352`) ne sont pas sorties.
    - **Baseline après [125]** : run.sh **1281/0/6** (le rouge de la veille rejoué vert 3+3) · mutate.sh **1409/0**.
  - **Écarts de write-surface** : `test/smart-zone.bats` (appel direct de `monitor__reaper` à la l. 676, que le tri n'avait pas recensé — la signature change). Ajouté : `../sondes/livraison-125/`.
  - **Question 4** (ce qu'hérite la suite), écrite dans le commentaire de `proc_countdown` : tout délai neuf passe le pid de son armant, lu par `proc_self` avant le fork et gardé dans une locale, jamais `$$` ; il est forké directement ; son test tue l'armant sur un marqueur écrit par le délai (`write_deadline_marker`), jamais sur un `armed` de l'armant ; une mutation « mauvais propriétaire » prend `$PPID`. Aucun ticket ouvert n'arme de délai (revérifié le 16/12 : [118] [121] [122] [124] [128] [129], aucune mention).
  - **Question 5** (frontière). Aucune surface neuve pour une session : le nom vient de `sh -c 'echo $PPID'` dans le shell qui arme, gardé dans une locale, ni fichier ni variable exportée. Ligne « *Le pack n'agit plus quand le run est mort* » réécrite : « reçoit », la fenêtre (≈ 16 ms, q1e), ce qu'elle permettait (q2a), refuser 1 écarté et pourquoi, ce qui tient la garantie.
  - **Coût** : `proc_self` 4,5 à 6,1 ms par armement (q1e du tri et de la livraison), dans le shell qui arme.
