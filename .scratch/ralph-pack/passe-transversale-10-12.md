# Passe transversale du 10/12/2026

Vingt-et-unième passe, faite sur `main` à `d42e7db` (merge de [123]). Elle vient
après **cinq** livraisons depuis celle du 28/11 : [115] `f3d5bcc`, [117] `e175c41`,
[116] `cff5539`, [119] `9d00698`, [123] `d42e7db`. Cinq sur cinq, la règle telle
quelle, et le compte repart à 0/5 après elle. C'est aussi l'**unité 3** du plan de
validation réelle du 08/12.

- Rejeux, sondes neuves et leur verdict : `sondes/passe-10-12/README.md`.
- **Rien n'a été touché hors `.scratch/`.** La baseline de [123] tient donc telle
  quelle (`run.sh` **1257**/1/**6 skips**, le rouge étant `proc.bats:79`, [125] ;
  `mutate.sh` **1378**/0), et les gates n'ont pas été rejoués.
- **Un run réel**, accepté par Philippe à ce prix : un ticket, cinq sessions, la
  fenêtre 5 h passée de 21 à 22 %.

---

## Ce que la série a tenu

Sur les faux, les sondes « run réel » de la série et de ses tris rendent toutes
leur colonne « branche » :
- le survivant entre deux fenêtres ne gagne plus rien ([115], [117]) ;
- la sortie de branche n'a plus de nom à remplacer ([116]) ;
- l'ordre de `RUN_CMD` et `VISUAL_CMD` est dit au juge, et le no-op est refusé ([123]).

**Sur le vrai binaire**, le pack livré a fait tourner le projet de l'unité 2 sur un
ticket neuf. Run **rc 0** en 59 s :
- gate vert, avec les lentilles `standards` et `spec` ;
- rétro `RALPH-RETRO-NOTHING` ;
- puis **le vrai juge du gate de valeur**, pour la première fois depuis [123]. Il a
  reçu « *VISUAL_CMD — not declared by this project — exit -* » et le paragraphe de
  l'ordre. Il a lu le dépôt avec `Glob` et `Grep` seuls, rejoué les quatre étapes de
  la spec et rendu `pass`. La feature est fermée, le document écrit.

Le défaut que l'unité 2 avait trouvé (rc 4 garanti sans `VISUAL_CMD`) est fermé sur
le vrai binaire. [119] aussi : l'endpoint a été lu avant et après, sans arrêt.

Le reste se trouve hors de la portée des sondes de la série. Celles-ci mettent en
scène deux ou trois tickets sur un projet neuf. Ce qui suit vient de la forme qu'a
un projet **après** son premier mois.

## La racine

> **Chaque garantie de la série a été mesurée sur la forme du premier jour d'un
> projet : deux ou trois tickets, une installation neuve, un faux juge. Le
> deuxième mois d'un projet n'a été mis en scène par aucune sonde. Son tracker ne
> fait que grandir, puisque les tickets résolus et ceux qu'une session a créés y
> restent ; on le voit à odysseus et à ses 125 tickets. Le pack s'y met à jour par
> l'installeur, sur une configuration que celui-ci garde. Sur cette forme-là, deux
> garanties de la série tombent sans qu'aucun test ne rougisse.**
>
> - L'épingle de [115]/[117] est marchée par une expansion que [108] réservait aux
>   listes bornées. Le pilote paie le **cube** du tracker à chaque passe : une
>   minute à 125 tickets, sept à 250.
> - L'avertissement de [123] est calculé sous les réponses que l'opérateur tape à
>   la réinstallation, et pas sur la configuration qu'elle garde. Le défaut de
>   [123] revient donc par la porte de la mise à jour.

C'est la question 3 du DoD (« *que se passe-t-il si…* ») posée au temps plutôt
qu'au volume d'un seul run. Les sondes de [116] avaient posé « *20 Mo* », aucune
« *le quatre-vingtième ticket* ». Et c'est encore une règle posée à un cas plutôt
qu'à son critère ([31]). [108] avait écrit le critère : *une liste dont rien ne
borne la longueur*. [116] l'a récrit en cas : *une ligne qu'une session peut
allonger*. Les marches de [115] et [117] sont passées entre les deux.

---

## §1 — Une passe du pilote coûte le cube du tracker → [126]

Sonde neuve `sondes/passe-10-12/q1`. Ce sont les fonctions du pack, hors harnais et
sans session, sur des copies renumérotées du tracker d'odysseus, en locale UTF-8.

| N | épingle | comparaison | frontière | **passe** |
|---|---|---|---|---|
| 25 | 7,9 Ko | 1,9 s | 0,5 s | **2,4 s** |
| 50 | 16,7 Ko | 6,7 s | 1,2 s | **7,9 s** |
| 125 | 38 Ko | 53,9 s | 5,2 s | **59 s** (17 s en `LC_ALL=C`) |
| 250 | 76 Ko | 376 s | 25,5 s | **402 s** |

- **Un crochet** autour d'une écriture de la boucle coûte 0,97 s à 125 tickets. On
  en compte 39 appels hors `tracker.sh`.
- **La cause.** `tracker__pin_find` marche l'épingle par
  `${rest%%$'\n'*}` / `${rest#*$'\n'}` : chaque pas recopie le reste de la chaîne,
  et la reconvertit en UTF-8. Une recherche coûte donc O(N × |épingle|), et la
  comparaison en fait une par ticket.
- **La même marche sur des lignes courtes**, isolée : 1000 lignes de 50 o en
  3,2 s, 4000 en 50 s. C'est la longueur totale qui coûte, pas celle d'une ligne,
  et l'invariant de la mémoire « *sur une ligne qu'une session peut allonger* »
  se trompe de critère.
- **Question 5** : une session peut créer des tickets dans sa fenêtre. Ils vont au
  puits humain et restent dans le tracker. Chaque passe de ce run, et de tous les
  suivants, marche alors une épingle plus longue, et rien ne le compte.
- **Recensement des 19 sites** (au ticket). Ceux qui marchent une liste bornée sont
  `LOOP_SLOTS` (par `MAX_PARALLEL`) et le sceau de la frontière (une dizaine de
  sources). Quatre marchent le tracker. Quatre marchent des lignes dites, autant
  qu'il y a de tickets qui dérivent. Les autres sont une expansion unique, pas une
  marche.

**Une variance à ne pas relire comme une mesure.** Le même 125 a rendu 1106 s de
comparaison au lieu de 54, au moment où P2b recopiait une ligne de 20 Mo dans un
autre `bash`. Rejoué seul : 54 s. Dans l'autre sens, P2b a pris 1410 s au lieu de
301 pendant que `q1` forkait à côté. Rejoué seul : 357 s.

**La ligne de 20 Mo n'est toujours bornée nulle part.** P2b le montre : la console et
le reçu portent la ligne entière, et le pilote y passe six minutes. [116] l'avait
écrit sans ouvrir de ticket (« *pas borné ici* », la longueur d'une ligne citée
n'était pas son objet). → **[128]**, sur décision de Philippe.

## §2 — La réinstallation valide la config gardée sous des réponses qu'elle ignore → [127]

Sonde neuve `sondes/passe-10-12/q2`, vrai installeur, projets jetables.

En non interactif, `init.sh` garde `.claude/ralph.config.sh` mais exige que les
dix valeurs forcées soient retapées (R0 : rc 3 sinon). Ces réponses sont dans son
environnement, et la config déposée lit ses clés en `${CLÉ:-défaut}`.
`init_validate`, et avec lui la phrase de [123], voit donc les réponses ; les notes
de fin et le répertoire du tracker viennent des réponses directement.
- **R1** : installé avec `RUN_CMD` vide, puis réinstallé en le tapant. Aucun
  avertissement, alors qu'un run lira `RUN_CMD=[]` et sortira rc 4 après son
  dernier ticket.
- **R2** : réinstallé avec `FEATURE=autre`. L'installeur provisionne et annonce
  `.scratch/autre/`, mais le run lit `.scratch/demo/`.
- **Vu aussi sur le vrai projet de l'unité 2** : la réinstallation de cette passe
  a dit « *USAGE_TOKEN_CMD is empty* » alors que la config gardée le pose.

**Question 4** : [123] a écrit « *sur la config déposée* », ce qui est vrai à la
première installation seulement. La suite réinstalle une fois, avec les mêmes
réponses (`install.bats:181`).

## §3 — Le run réel, rejoué sur le pack livré

`~/Sites/ralph-u2-jetable`.
- **Préparation.** Pack réinstallé par l'installeur (config gardée), et ticket
  `05-laide-de-la-ligne-de-commande` commité. Lancement sous les mêmes précautions
  que le 09/12 : `env -u` des onze variables de la session parente,
  `ENABLE_CLAUDEAI_MCP_SERVERS=false`, jeton par la recette du trousseau.
- **Résultat : rc 0 en 59 s.** Cinq sessions : livraison sonnet (`Bash`), deux
  lentilles sonnet (`Grep` ; `Glob` + `Read`), rétro haiku (aucun outil), juge
  sonnet (`Glob` + `Grep`, rien d'autre). Les nombres d'appels diffèrent selon le
  lecteur des transcripts (des entrées y sont dupliquées), d'où les noms seuls. Le
  code livré est juste (`--help` → rc 0, l'aide sur stdout).
- **Inchangé depuis le 09/12** : `capability-drift` sur `~/.claude/skills` ([124]) ;
  les deux chemins `__pycache__/` ignorés que rien ne juge ; `cost=0,145 $` pour la
  livraison.
- **Écart de prose, sans effet ici.** Le paragraphe de l'ordre (« *VISUAL_CMD began
  only after RUN_CMD had been stopped* ») est dit au juge même quand `VISUAL_CMD`
  n'a pas tourné. La section suivante le corrige (« *not declared — exit -* »), et
  le juge n'en a rien fait.
- **Défaut d'instrument, corrigé.** `validation-reelle/u2-sessions-afk.py` ne
  cherchait que sous les slugs `ralph-worktree-*`. Le juge du gate de valeur tourne
  dans l'arbre principal, et son transcript est sous le slug du projet. L'outil
  prend maintenant la racine du projet en second argument.

## §4 — [125] et le timing de la machine

`livraison-123/s3` rejouée : `kill` et `take start` dans la même milliseconde,
`owner=1`, comme le 10/12 au matin. `ps -o ppid=` coûte 2,6 ms ; une prise en coûte
12 à 17. Le test vert du 08/12 tenait par une **marge de vitesse du harnais**, pas
par une propriété du pack.

`test/gate.bats:3920` a le même motif (marqueur écrit au fork, kill dessus), avec
deux fenêtres, et il peut rester vert pour une autre raison que la sienne. C'est
écrit dans [125], pour son tri.

---

## Tickets ouverts par la passe

- **[126]** — une passe du pilote coûte le cube du tracker. `needs-triage`.
- **[127]** — la réinstallation valide la config gardée sous des réponses qu'elle
  ignore. `needs-triage`.
- **[128]** — une ligne citée n'est bornée nulle part (P2b : 20 Mo dans la console
  et le reçu, six minutes de pilote). `needs-triage`.

**Consigné sans ticket**, décision de Philippe : le paragraphe de l'ordre dit au
juge quand `VISUAL_CMD` n'a pas tourné (§3). C'est au prochain ticket qui touche
`playthrough.sh` de le corriger.

Tracker : 128 tickets, 120 résolus. Ouverts : [118], [121], [122], [124], [125],
[126], [127], [128], tous `needs-triage`. N° 129 libre.
