# 126 — Une passe du pilote coûte le cube du tracker

**What to build:** Qu'une passe du pilote et un crochet de l'épingle coûtent un temps à peu près linéaire dans la taille du tracker, et plus le cube. Que la règle de [108] (« *that one stays where a list is bounded* ») soit tenue par un recensement, et non par la mémoire de qui écrit la marche suivante.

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

**Ce que ça fait à un run** (lu, pas rejoué en run réel).
- Le pilote fait une comparaison et une frontière **à chaque passe**. Il fait aussi une passe chaque fois qu'il attend une place libre (MP > 1) ou une pause du budget (`loop.sh`, commentaire au-dessus de `tracker_pin_hold_all`).
- Chaque écriture de la boucle dans le tracker est encadrée par un crochet (~1 s à 125 tickets). On compte 39 appels de `tracker_pin_hold` / `tracker_pin_follow` hors `tracker.sh` : 20 dans `loop.sh`, 19 dans les libs.
- Un projet avec le tracker d'odysseus perd donc environ une minute par itération. À 250 tickets, près de sept minutes. Rien ne borne le pilote lui-même : aucune échéance, aucun mot.
- **Ce qu'une session peut écrire que rien ne vérifie** (question 5) : des fichiers de tickets dans sa fenêtre. Ils sont mis en quarantaine, mais pas retirés, donc chaque passe de ce run et de tous les suivants marche une épingle plus longue. Rien ne compte ce que ça coûte.

**Les 19 sites de marche par expansion, au code de `d42e7db`.**

| Site | Ce qui est marché | Borné par |
|---|---|---|
| `loop.sh:667`, `:1911` | `LOOP_SLOTS` | `MAX_PARALLEL` — **borné** |
| `gate.sh:1849` | `RALPH_FRONTIER_PIN_SEAL` | les sources de config épinglées, une dizaine — **borné** |
| `gate.sh:1864`, `:4146-4147`, `forge.sh:309`, `proc.sh:1315` (`proc_split`) | **une** expansion, pas une marche | — |
| `tracker.sh:948` (`tracker__pin_find`) | l'épingle | **le tracker** |
| `tracker.sh:1141`, `:1154` (`tracker_pin_frontier`) | l'épingle, deux fois | **le tracker** |
| `tracker.sh:1197` (`tracker__pin_unblocked`) | les ids, par bloqueur | **le tracker** |
| `loop.sh:751`, `:795`, `:833`, `:2106` | les lignes dites (dérive, épingle) | **le nombre de tickets qui dérivent**, qu'un survivant ou une session choisit |

**L'invariant écrit après [116] se trompe de critère.** Il dit « *aucune marche par expansion sur une ligne qu'une session peut allonger* ». La mesure de [116] portait sur une ligne longue, et elle est juste. Mais elle n'est qu'un cas de celle de [108] : ce qui coûte, c'est la longueur de la chaîne marchée.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/tracker.sh`, `.claude/loop.sh`, `test/tracker.bats`, `test/mutate.sh`, et un recensement (sur le modèle des recensements de [108] / [114]) dans la suite.

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - une comparaison de chaque passe dont le coût, sur le tracker d'odysseus (125 tickets), se compte en secondes et non en minutes, mesuré par la sonde `q1` ;
  - le même coût à 250 tickets, pour montrer que la courbe a changé de forme, pas seulement de constante ;
  - un recensement qui refuse une marche par expansion sur une liste que ni `MAX_PARALLEL` ni une constante du pack ne bornent.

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
