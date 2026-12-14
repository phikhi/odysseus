# 126 — Une passe du pilote coûte le cube du tracker

**What to build:** Qu'une passe du pilote et un crochet de l'épingle coûtent un temps à peu près linéaire dans la taille du tracker, et plus le cube. Linéaire aussi dans la **longueur d'un ticket** : un seul champ long, écrit par une session dans un ticket qu'elle crée, ne doit plus coûter des minutes à chaque passe de chaque run suivant (trouvé au tri). Que la règle de [108] (« *that one stays where a list is bounded* ») soit tenue par un recensement, et non par la mémoire de qui écrit la marche suivante.

**Le défaut.** L'épingle du run ([115]) est une chaîne d'une ligne par ticket, `TRACKER__PIN`. Elle est **marchée par expansion** :

    line="${rest%%$'\n'*}" rest="${rest#*$'\n'}"

Chaque pas recopie tout ce qui reste de la chaîne. En UTF-8, il la reconvertit aussi en caractères larges. Un pas coûte donc la longueur du **reste**, pas celle de la ligne.
- `tracker__pin_find` marche l'épingle jusqu'au ticket cherché : O(N × |épingle|).
- `tracker_pin_hold_all`, la comparaison de chaque passe ([115]), l'appelle une fois par ticket : O(N² × |épingle|). L'épingle grandit avec N, donc c'est **cubique**.
- `tracker_pin_frontier` ([117]) marche l'épingle deux fois, puis la liste des ids pour chaque bloqueur qui ne se résout pas d'un coup.

`proc.sh` (commentaire de `proc_lines`, [108]) le disait déjà : « *1.9 s for a thousand lines, 47 s for five thousand. So that one stays where a list is bounded* ». Le tracker n'est pas une liste bornée :
- les tickets résolus restent dans le tracker local ;
- un ticket qu'une session crée va au puits humain, renuméroté, et il **reste** ([21], [27]).

**Mesuré le 10/12/2026** (`../sondes/passe-10-12/q1-le-cout-dune-passe-du-pilote.sh`). Ce sont les fonctions du pack, hors harnais et sans session, sur des copies renumérotées du propre tracker d'odysseus : 125 tickets de la forme d'un vrai tracker, tous `ready-for-agent`. Locale `fr_FR.UTF-8` (celle de l'opérateur ; le pack n'en impose aucune).

| N tickets | épingle | prise (1 fois) | comparaison (chaque passe) | frontière (chaque passe) | **passe** | un crochet |
|---|---|---|---|---|---|---|
| 25 | 7,9 Ko | 1,4 s | 1,9 s | 0,5 s | **2,4 s** | — |
| 50 | 16,7 Ko | 2,9 s | 6,7 s | 1,2 s | **7,9 s** | — |
| 125 | 38 Ko | 6,7 s | 53,9 s | 5,2 s | **59 s** | 0,97 s |
| 125, `LC_ALL=C` | 38 Ko | 6,5 s | 14,5 s | 2,4 s | **17 s** | — |
| 250 | 76 Ko | 13,9 s | 376 s | 25,5 s | **402 s** | — |

- Ces chiffres valent sur une machine au repos. Le même 125 a rendu **1106 s** de comparaison pendant qu'un autre `bash` du pack recopiait une ligne de 20 Mo (P2b de `ticket-116/p2`, au même moment).
- La marche seule, sur des lignes **courtes** de 50 octets : 1000 lignes en 3,2 s, 2000 en 12,6 s, 4000 en 50 s (UTF-8) ; 4000 en 10,5 s en `C`. **C'est la longueur totale qui coûte, pas celle d'une ligne.**
- **Rejoué au tri le 14/12/2026 sur `d58f6e7`** : 125 → **57,3 s**, 250 → **387 s**, crochet 0,95 s → 2,85 s. Le défaut est intact. La prise (une lecture de chaque ticket, sans recherche) est linéaire, ×1,95 de 125 à 250 : c'est le plancher d'une comparaison, qui relit chaque ticket.

**Ce que ça fait à un run** (lu, pas rejoué en run réel).
- Le pilote fait une comparaison et une frontière **à chaque passe**. Il fait aussi une passe chaque fois qu'il attend une place libre (MP > 1) ou une pause du budget (`loop.sh`, commentaire au-dessus de `tracker_pin_hold_all`).
- Chaque écriture de la boucle dans le tracker est encadrée par un crochet (~1 s à 125 tickets). On compte 39 appels de `tracker_pin_hold` / `tracker_pin_follow` hors `tracker.sh` : 20 dans `loop.sh`, 19 dans les libs.
- Un projet avec le tracker d'odysseus perd donc environ une minute par itération. À 250 tickets, près de sept minutes. Rien ne borne le pilote lui-même : aucune échéance, aucun mot.
- **Ce qu'une session peut écrire que rien ne vérifie** (question 5) : des fichiers de tickets dans sa fenêtre. Ils sont mis en quarantaine, mais pas retirés, donc chaque passe de ce run et de tous les suivants marche une épingle plus longue. Rien ne compte ce que ça coûte.

**Trouvé au tri : la longueur d'UN ticket coûte pareil** (`../sondes/triage-126/`, README).
- Chaque champ d'une ligne d'épingle est extrait par expansion (`${id#*$'\t'}` ×7 dans `tracker__pin_line_id` et dans la marche de `tracker__pin_find`, `${rest%%$'\t'*}` dans `tracker__pin_fields`, `tracker_pin_field`, `tracker__pin_surface_kept`, la frontière…). Chaque expansion qui **enjambe** un champ long coûte le carré de ce qu'elle enjambe.
- `q2`, vraies fonctions, dix tickets dont **un** porte un `Write-surface:` de L octets :

  | L | prise | comparaison | frontière | un crochet | **passe** |
  |---|---|---|---|---|---|
  | 0 | 0,57 s | 0,56 s | 0,17 s | 0,10 s | **0,73 s** |
  | 30 000 | 1,26 s | 16,9 s | 3,29 s | 1,65 s | **20,2 s** |
  | 100 000 | 8,14 s | 177,5 s | 34,0 s | 17,1 s | **211,6 s** |

  Au carré de L, 1 Mo ferait des heures par passe.
- **L'aplatissement d'une valeur faite de séparateurs est pire** (`q5`). `tracker_state_of` aplatit chaque champ par `${v//[$'\t\n']/ }` (`tracker_flat` par deux `//`) : 1 000 tabulations 0,09 s, 3 000 → 1,9 s, **10 000 → 64 s**, à peu près le cube. C'est le coût de **chaque lecture** de ce ticket, prise comprise : le run ne démarre plus. La vidange (`router.sh`) lit `tracker_state` et `tracker_flat` : elle paie pareil.
- **Qui peut écrire ces lignes.** Une session, sur un ticket qu'elle **crée** dans sa fenêtre : `failures_quarantine_appeared` le renumérote et l'escalade, « *The body is exactly as it was written* ». Il reste dans le tracker, et chaque run suivant l'épingle. Un process laissé entre deux fenêtres aussi : la remise rend le ticket, mais chaque passe qui compare la forge paie `tracker__pin_fields` dessus.

**Les formes, mesurées au tri** (`q1`, `q3`, `q4` ; une recherche du dernier id ; lignes de la forme d'une vraie).

| Forme | 125 | 250 | 500 | sur une ligne de 100 Ko |
|---|---|---|---|---|
| marche d'aujourd'hui (`tracker__pin_find`) | 0,29 s | 1,06 s | 4,1 s | 16,9 s |
| une expansion par motif sur l'id (`${pin%%$'\t'"$id"$'\n'*}`) | 0,12 s | 0,43 s | 1,66 s | — |
| découpe locale (`IFS=$'\n'`) + `case "$line" in *$'\t'"$id")` | 0,015 s | 0,019 s | 0,029 s | 0,029 s |

- L'expansion par motif, piste écrite à la passe, est **quadratique aussi** sur bash 3.2 : écartée.
- Linéaires, mesurés jusqu'à 10 Mo : la découpe IFS, le retrait d'un préfixe littéral (`${f#=}`), le `case`, la comparaison `[ "$a" = "$b" ]`.
- **Quadratique par occurrence : la substitution `${x//…/…}`** (7,5 s pour remplacer six tabulations dans une ligne de 100 Ko). Une découpe sur la tabulation elle-même ferme les champs vides ([112]) ; elle les garde si aucun champ n'est vide (un préfixe d'un caractère par champ, retiré par `${f#=}` : mesuré, sept champs rendus, identiques à `tracker__pin_fields`). C'est une piste, pas une forme imposée.

**L'invariant écrit après [116] se trompe de critère.** Il dit « *aucune marche par expansion sur une ligne qu'une session peut allonger* ». La mesure de [116] portait sur une ligne longue, et elle est juste. Mais elle n'est qu'un cas de celle de [108] : ce qui coûte, c'est la longueur de la chaîne marchée.

**Blocked by:** None

**Write-surface:** `.claude/lib/tracker.sh`, `.claude/loop.sh`, `.claude/lib/proc.sh`, `test/tracker-local.bats`, `test/gate.bats`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** ready-for-agent

Trié le 14/12/2026 (dernier commentaire). Décisions de Philippe :
- **la recherche dans l'épingle est une découpe locale** (tableau local, id testé par `case`) ; l'épingle reste **un seul texte** et `tracker__pin_merge` reste pure ;
- **la ligne longue est absorbée** : toute extraction d'un champ d'une ligne d'épingle, et l'aplatissement d'un champ à la lecture d'un ticket, deviennent linéaires dans la longueur de la ligne. **Aucune borne de longueur** ;
- **le recensement couvre tout le pack**, chaque marche avec sa borne nommée ; les quatre marches de `loop.sh` sur les lignes dites sont converties ici ;
- **ce qui tient le coût dans la suite** : le recensement (la forme sur N) et deux tests sous échéance (la longueur) ; les ratios sur N sont mesurés par les sondes à la livraison, pas chronométrés dans la suite ;
- **ce qu'une session ajoute au tracker est dit, pas borné** (une ligne au tableau) ;
- **`LC_ALL=C` est écarté.**

Les mesures et les numéros de ligne viennent de `../sondes/triage-126/README.md` (`main` à `d58f6e7`).

- [ ] **La recherche dans l'épingle : une découpe locale.**
  - `tracker__pin_find` découpe l'épingle **une fois** en tableau **local** (`IFS=$'\n'`, `set -f`, comme `proc_lines` mais sans `PROC_LINES` : la raison écrite au-dessus de la fonction tient toujours — le dispatcher l'appelle à chaque écriture, `tracker__census`). L'id est testé par `case "$line" in *$'\t'"$id")`, id entre guillemets (littéral : un id peut porter `*` ou `[`).
  - `tracker_pin_hold_all` découpe une fois et passe **la ligne trouvée** à `tracker__pin_keep`. Plus une recherche par ticket.
  - `tracker_pin_frontier` découpe une fois (pas deux marches). `tracker__pin_unblocked` ne marche plus la liste des ids : découpe, ou `case` (un `*$'\n'"$dep"-*$'\n'"$dep"-*` dit « deux ou plus » sans marcher).
  - `tracker_pin_ids` et `tracker__pin_merge` ne forkent plus un `$(tracker__pin_line_id …)` par ligne : linéaires en forks aujourd'hui, mais ~2–3 ms par ligne à chaque `follow` et à chaque `land`.
  - `TRACKER__PIN` reste la seule représentation de l'épingle. Aucun tableau global tenu à côté : deux représentations à garder d'accord seraient une dérive neuve.
  - **Tests** (`test/tracker-local.bats`) : la nouvelle recherche rend exactement ce que rendait l'ancienne sur une épingle qui porte des champs vides, un id préfixe d'un autre (`01-a` / `101-a`, `01` / `01-a`), un id qui porte `*` et `[`, la dernière ligne sans saut de ligne final (le piège de [117] : la marche bouclait pour toujours). Les tests de la frontière épinglée existants (l. 1237–1274) restent verts sans être retouchés.
- [ ] **Une ligne d'épingle se lit en temps linéaire dans sa longueur.**
  - Toute extraction d'un champ d'une ligne d'épingle ou d'état : `tracker__pin_line_id`, `tracker__pin_fields`, `tracker_pin_field`, `tracker__pin_surface_kept`, `tracker__state_surface`, l'extraction du digest dans `tracker_pin_read`, celles de la frontière. Jamais un `//`, jamais un `#*` / `%%` qui enjambe un champ que quelqu'un d'autre que ce module peut allonger. La clé et le digest (`cksum`) et l'id (un nom de fichier) sont bornés ; `Status`, `Escalation`, `Failures`, `Blocked by` et `Write-surface` ne le sont pas.
  - Le format de la ligne **d'état** (`tracker_state_of`, sept champs séparés par une tabulation) ne change pas : la vidange le lit (`router.sh`, `cut -f7-`). Celui de la ligne **d'épingle** est interne à `tracker.sh` (les deux shells qui le lisent appellent les mêmes fonctions) : le changer est permis, par exemple pour qu'aucun champ ne soit vide.
- [ ] **L'aplatissement d'un champ est linéaire, et il n'y en a qu'un.**
  - `tracker_state_of` et `tracker_flat` aplatissent par **la même** fonction, linéaire (`q5` : découpe IFS `$'\t\n'` puis jointure sur l'espace, 8 ms pour 10 000 tabulations). `router.sh` continue d'appeler `tracker_flat` : il compare une valeur aplatie à une valeur épinglée, et les deux doivent venir de la même fonction.
  - Ce qui change : une suite de séparateurs devient **une** espace, pas une par séparateur. Rien n'est perdu pour un juge : le digest couvre le corps entier (commentaire de `tracker_flat`). Le dire dans ce commentaire.
- [ ] **Les quatre marches de `loop.sh` sur les lignes dites** (`loop__answer`, `loop__drift_take`, `loop__pin_said`, `loop__finish`) passent à une découpe. Leur nombre de lignes est celui des tickets qu'un survivant forge : rien ne le borne.
- [ ] **Le recensement** (`test/gate.bats`, gabarit du recensement des heredocs de [108] : `pack_heredocs`, plancher dérivé d'une lecture brute, fichier planté).
  - Zone : `harness_pack_sources` (le pack et `init.sh`). Critère : toute affectation qui retire d'une variable un préfixe jusqu'à un saut de ligne pour la réaffecter à elle-même (`V="${V#*$'\n'}"`), **quel que soit le nom** de la variable et l'orthographe du saut de ligne (`$'\n'`, ou une variable qui en tient un). C'est le pas d'une marche.
  - Chaque site trouvé doit figurer dans une **table du test** qui nomme sa borne. Un site hors table est rouge, avec le fichier, la ligne, la fonction et la phrase « *walked by expansion — quadratic in the length of the whole list; split it (proc_lines, or a local IFS split), or name the bound here* ».
  - **Recensement au tri** (13 sites, `main` à `d58f6e7`) ; le livreur le **re-dérive** :

    | Site | Fonction | Ce qui est marché | Borne | Après [126] |
    |---|---|---|---|---|
    | `tracker.sh:948` | `tracker__pin_find` | l'épingle | aucune | découpe |
    | `tracker.sh:1141`, `:1154` | `tracker_pin_frontier` | l'épingle, deux fois | aucune | découpe |
    | `tracker.sh:1197` | `tracker__pin_unblocked` | les ids | aucune | découpe ou `case` |
    | `loop.sh:751` | `loop__answer` | les lignes de dérive | aucune | découpe |
    | `loop.sh:795` | `loop__drift_take` | idem | aucune | découpe |
    | `loop.sh:833` | `loop__pin_said` | `TRACKER_PIN_SAID` | aucune | découpe |
    | `loop.sh:2106` | `loop__finish` | `drift` | aucune | découpe |
    | `loop.sh:667` | `loop__slot_back` | `LOOP_SLOTS` | `MAX_PARALLEL` | reste, dans la table |
    | `loop.sh:1911` | `loop__reap` | `LOOP_SLOTS` | `MAX_PARALLEL` | reste, dans la table |
    | `gate.sh:1849` | `gate__frontier_pin_held` | `RALPH_FRONTIER_PIN_SEAL` | les sources de config épinglées | reste, dans la table |
    | `init.sh:122` | `init__cleanup` | `INIT_TMPFILES` | les fichiers temporaires de l'installeur | reste, dans la table |
    | `gate.sh:4147` | `gate__fan_read` | `out` | **un pas**, pas une marche | reste, dans la table |

    (Le tableau « *Les 19 sites* » de la passe mêlait des expansions seules, qui ne sont pas des marches : `gate.sh:1864`, `:4146`, `forge.sh:309`, `proc.sh:1315`.)
  - **Fichier planté** : le recensement trouve une marche écrite avec `$'\n'`, une écrite avec `"$nl"`, une sur une variable qui ne s'appelle pas `rest` ; il ne compte ni un commentaire, ni une chaîne, ni une expansion seule.
  - Le commentaire de `proc_lines` (`proc.sh`), qui énonce la règle, renvoie au recensement.
- [ ] **Deux tests de longueur, sous échéance** (`test/tracker-local.bats`, vraies fonctions, backend local, `perl -e 'alarm shift; exec @ARGV' 120 …`). Les gates tournent ×5 à ×20 plus lentement sous charge : la marge doit le survivre, et elle le fait (linéaire < 1 s, quadratique = des heures).
  - **Un ticket dont `Write-surface:` fait 1 Mo** (un mot, sans séparateur) parmi trois : prise, comparaison et frontière finissent avant l'échéance. Asserter aussi que la surface épinglée fait **1 Mo** (rien de tronqué) et ce que rend la frontière.
  - **Un ticket dont `Blocked by:` porte 100 000 tabulations entre des mots** (`a<TAB>a<TAB>…a`) : `tracker_state_of` finit avant l'échéance, et rend sept champs. Entre des mots, parce que des tabulations seules sont retirées par la lecture du champ (`tracker_local__field_of_file` ôte les blancs de tête et de queue) et le test ne mesurerait rien — vérifié au tri.
  - **Mesurer le rouge sur `main` d'abord** (l'échéance tombe).
- [ ] **Une mutation par garantie** (`test/mutate.sh`), chacune nommant le test qui doit rougir :
  - la marche par expansion remise dans `tracker__pin_find` → le recensement ;
  - la marche remise dans `loop__pin_said` → le recensement ;
  - un `${id#*$'\t'}` remis pour l'id d'une ligne d'épingle → le test de 1 Mo ;
  - le `//` remis dans l'aplatissement → le test des tabulations ;
  - `tracker_pin_hold_all` qui recherche chaque id au lieu de passer la ligne : **rien ne rougit dans la suite** (quadratique, petite constante). C'est la sonde de livraison qui le tient ; l'écrire ici plutôt que de le découvrir.
- [ ] **La frontière** (`docs/frontiere-de-confiance.md`) : une ligne neuve, « *Ce qu'une session ajoute au tracker, et ce que chaque passe du pilote en paie* ».
  - Ce qui tient : le coût d'une passe linéaire dans le nombre de tickets et dans la longueur de chacun (recensement, deux tests sous échéance).
  - L'aveu : **rien ne borne** le nombre de tickets qu'une session crée dans sa fenêtre, ni leur taille. Chacun est mis en quarantaine, corps intact, et **reste** : ce run et tous les suivants le lisent à chaque passe (~50 ms par ticket à 125 tickets, la prise de `q1`). Une session peut en créer dix mille d'une commande. Décidé au tri : dit, pas borné.
- [ ] `bash test/run.sh` et `bash test/mutate.sh` sont verts, canari compris.
  - **Baseline** : run.sh 1270/1/6 (le rouge est `test/proc.bats:79`, préexistant, [125]) · mutate.sh 1394/0. Deux courses sous charge connues, vertes rejouées seules : `gate.bats:4352` et « *VACUOUS 36 a deadline fires for a run that is gone* » (notées dans [125]). Tout autre rouge est une régression.
- [ ] **Sonder le run réel** : les sondes, chacune **seule**, machine au repos, sur la branche puis sur `main` dans un worktree pour comparer. Chiffres écrits dans le ticket.
  - `../sondes/passe-10-12/q1-le-cout-dune-passe-du-pilote.sh 25 50 125 250`. Attendu : comparaison(125) ≤ 1,5 × prise(125) ; passe(250) / passe(125) ≤ 2,5 (le cube donnait ×6,8).
  - L'étendre (copie, jamais éditée pendant qu'elle tourne) à un crochet **complet** — hold, une écriture (`tracker_bump_failures`), follow — à 125 et 250. Attendu : rapport ≤ 2,5.
  - `../sondes/triage-126/q2-une-ligne-longue-dans-le-tracker.sh 10 0 100000 1000000`. Attendu : passe(L = 100 000) ≤ 3 × passe(L = 0), et 1 Mo en secondes.
  - Un dépassement s'explique au ticket avant de livrer, il ne se range pas.

## Comments

- **Ouvert par la passe transversale du 10/12/2026** (`../passe-transversale-10-12.md` §1).
- **À trancher au tri.**
  - **La forme de la recherche.** `tracker__pin_find` ne passe pas par `proc_lines` pour une raison écrite : le dispatcher l'appelle à chaque écriture (`tracker__census`), et un appelant qui marche `PROC_LINES` autour d'une écriture verrait sa liste remplacée sous lui. Pistes :
    - des tableaux parallèles posés à la prise (ids, lignes), parcourus par indice, sans copie ;
    - une seule expansion par motif sur l'id (`${pin#*$'\t'"$id"$'\n'}` et sa sœur) plutôt qu'une marche ;
    - un `read` sur une substitution de processus, linéaire mais qui forke.
  - **`LC_ALL=C` pour le pilote ?** Il divise le coût par quatre sans changer la forme, et les chaînes marchées sont des octets. Mais tout ce que le pack lit de l'opérateur passerait en `C` : à mesurer avant.
  - **Le coût d'un crochet** (~1 s à 125). Il vient de la même recherche, une fois par écriture : à remesurer avec la sonde après le changement de forme.
  - **Ce qu'une session peut ajouter au tracker.** Faut-il borner le nombre de tickets qu'une session peut créer dans une fenêtre, ou seulement le dire ? Une ligne du tableau de `docs/frontiere-de-confiance.md` dans les deux cas.
- **Trié le 14/12/2026** (branche `tri-126`, `main` à `d58f6e7`). Mesures : `../sondes/triage-126/README.md`. Rien n'a été édité sous `.claude/` ni `test/`.
  - **Les quatre questions de la passe, tranchées par Philippe** (les options recommandées) :
    - **forme** : découpe locale. Les tableaux parallèles sont écartés (deux représentations à garder d'accord, fusion qui n'est plus pure) ; l'expansion par motif est écartée **par la mesure** (quadratique aussi, `q1`) ; le `read` sur substitution forke et lit octet par octet ;
    - **`LC_ALL=C`** : écarté. Une fois la forme linéaire, il ne divise plus qu'un reste, et il ferait lire en octets tout le texte de l'opérateur (classes `[[:space:]]` de `sed`/`awk`, longueurs `${#x}`) ;
    - **le crochet** : il vient de la même recherche, plus un fork par ligne dans la fusion et dans `tracker_pin_ids` ; tenu par la sonde du crochet complet ;
    - **la croissance** : dite, pas bornée. Une borne est une politique (combien, et que deviennent les tickets au-delà) que ce ticket n'a pas à inventer.
  - **Deux trouvailles du tri, absorbées** (décision de Philippe) : la ligne longue (`q2` : un ticket sur dix, `Write-surface:` de 100 Ko, passe 0,73 s → 212 s) et l'aplatissement (`q5` : 10 000 tabulations, 64 s par lecture). Même cause — une expansion sur une valeur que personne ne borne — et mêmes fonctions : les réécrire deux fois était la reprise.
  - **Une piste du tri était fausse, et c'est écrit pour qu'on ne la reprenne pas** : « *tabulations → séparateur non blanc par `//`, puis découpe IFS* » coûte 7,5 s à 100 Ko (`q3`, `q4`). Le `//` est quadratique par occurrence.
  - **Ce que le ticket ne couvre pas, matière de la prochaine passe** : hors de l'épingle et de la lecture d'un ticket, le pack compte 31 extractions `#*$'\t'` (tracker.sh 16, loop.sh 13, gate.sh 2) et 20 substitutions `//` sur une tabulation ou un saut de ligne (tracker.sh 9, loop.sh 3, retro.sh 3, gate.sh 2, init.sh 2, receipt.sh 1). La question à leur poser : laquelle porte sur une valeur qu'une session écrit ? Le recensement de ce ticket ne couvre que les marches sur des **lignes** (le saut de ligne) ; une marche de **champs** (la tabulation) sur une ligne non bornée n'est tenue, pour l'épingle, que par le test de 1 Mo.
  - **Contrainte écrite dans [128]** : `tracker__pin_named` cite la valeur entière d'un champ forgé dans la phrase de dérive, qui va à la console et au journal. Un `Write-surface:` forgé de 1 Mo est une ligne de 1 Mo dite à chaque passe.
