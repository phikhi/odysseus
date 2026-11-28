# Passe transversale du 28/11/2026

Vingtième passe. Faite sur `main` à `52bb470` (merge de [113]). **Cinq**
livraisons depuis celle du 28/10 : [97] `7c25302`, [112] `4f9077f`, [111]
`d8c43cf`, [114] `e2c5ff6`, [113] `52bb470`. Cinq sur cinq, la règle telle
quelle. Le compte repart à 0/5 après elle.

Rejeux, sondes neuves et leur verdict : `sondes/passe-28-11/README.md`. **Rien
touché hors `.scratch/`** → la baseline de [113] tient telle quelle (`run.sh`
**1178**/0/**6 skips**, `mutate.sh` **1293**/0), gates non rejoués.

---

## Ce que la série a tenu

Les onze sondes « run réel » de la série et de ses tris rendent la colonne
« branche » de leur README (tableau du README). Le flux, le prompt, les
transcriptions, la spec, l'index, le brief et l'observation de capacité ne sont
plus atteignables sous aucun nom ; l'espion de heredocs ne lit plus rien du pack ;
un ticket en vol se heurte à lui-même. Rien à rouvrir.

## La racine

> **La série [97]–[113] a sorti du temps d'une session chaque objet que le pack
> relit : le flux et le prompt n'ont plus de nom dès leur création ([97], [111],
> [114]), l'index, le brief et le compteur vivent dans la mémoire du pilote depuis
> le début du run ([112], [113]). Le tri de [113] a écrit la règle qu'elle
> appliquait — *[83] tient la fenêtre d'une session, et rien de ce qui écrit
> entre deux* — et l'a posée à la liste de [83], c'est-à-dire aux objets de
> `ralph-retro.*`. Personne ne l'a posée aux deux autres sources que le pack relit
> pour décider ou pour dire, et dont le point de confiance est encore la fenêtre
> d'une session : le corps des tickets (l'instantané de `issues/` pris avant
> chaque session, [21]/[73]) et la sortie de branche du gate (`<branche>.out`,
> écrite et relue après la fenêtre de la session jugée, [94]). Sur les deux, un
> process laissé par une session antérieure écrit hors de toute fenêtre, et ce
> qu'il écrit devient la ligne de base.**

Une question posée à une liste et pas à son critère, encore ([31]). Le critère :
*toute source que le pack relit pour décider d'une couleur, d'une transition ou de
ce qu'il dit à une session, dont rien ne tient ce qu'elle dit **entre** deux
fenêtres*. Recensé dans le code de `52bb470` :

| Source | Lue par | Point de confiance | Entre deux fenêtres |
|---|---|---|---|
| flux, prompt, transcriptions | juges, prompts | création sans nom ([97], [111]) | sans objet |
| index, brief, compteur | prompts, rétro, capacités | pilote, début du run ([112], [113]) | tenu |
| spec du gate de valeur | juge du gate de valeur | sceau du run ([81], [111]) | tenu |
| règles d'ignore, manifeste, ledger | scope-guard, frontière | pin + témoin du run sous sceau ([81], [100], [109]) | tenu |
| `capability.witness` | capacités | sceau ([15], [81]) | tenu |
| **corps des tickets** (`issues/`) | scope-guard (`Write-surface`), frontière (`Status`, `Blocked by`), budget (`Failures`), prompts (corps entier) | **instantané avant chaque session** | **rien → §1** |
| **`ralph-gate.*/<branche>.out`** | console, reçu, brief, prompt du rétro | **aucun** (fichier nommé du gate) | **rien → §2** |
| plan de re-découpe (`ralph-reslice.*`) | création des enfants | « judged whoever wrote it » (contrat vérifié) | jugé, pas tenu — écrit |
| registre d'écritures (`RALPH_TRACKER_LOG`) | gardes de `issues/` à MP>1 | aucun ([80], écrit) | aveu existant |

La boucle **humaine** a la forme qui manque : `router_pin` épingle quatre champs
et un `cksum` par ticket pour tout le drain, les compare au retour de chaque
session, et dit « *nothing pinned what this tracker said* » quand il n'a pas pu
(tableau l. 16 : « le corps **est** un prompt »). L'AFK n'a jamais eu d'épingle
du tracker plus large qu'une session.

---

## §1 — Le tracker entre deux fenêtres : un faux livré (question 5)

Sonde neuve `sondes/passe-28-11/o2`, `MAX_PARALLEL=1`, lentilles et rétro
coupés. Un process planté par la livraison de 01-alpha attend que 01-alpha soit
`resolved`, écrit **une fois** dans `.scratch/demo/issues/02-beta.md` de l'arbre
principal, et s'arrête dès que la session de 02-beta existe.

- **O2** — `Write-surface:` réécrit en `` `*` `` : la livraison de 02-beta écrit
  `src/rogue.txt` hors de sa surface réelle, `scope=green`, `02-beta -> resolved`,
  le fichier **replié sur la branche**, run `0`, aucune phrase « restored »,
  aucun mot. Le prompt de 02-beta portait `Write-surface: *`. Deux runs sur deux.
- **O3** — `Status:` réécrit en `resolved` sur 02-beta **jamais tenté** : aucune
  session, aucun reçu, run `0`, et **la sortie du run ne nomme jamais 02-beta**.
- **O2t** — témoin : `scope=red` ×2, « *wrote src/rogue.txt, outside the declared
  write-surface* », `ready-for-human`.

Ce que ça achète est une **couleur** et une **transition**, pas de la prose : le
scope-guard juge contre un contrat que personne n'a écrit, et un ticket est
fermé sans travail. Le corps entier est aussi le `## Ticket` du prompt, donc une
injection verbatim dans la session suivante. Le canari « *a session cannot widen
its own write-surface* » tient ce qu'il dit — sa propre surface, dans sa propre
fenêtre — et rien de ce qui précède la fenêtre suivante.

Pourquoi c'est la racine et pas un trou de plus : l'instantané de [21] est
exactement le recensement de [83], pour le tracker. Une fenêtre, prise avant la
session, restaurée après ; « *ce qui tient une session et rien de ce qui écrit
entre deux* ». [113] a fermé P6 et P7 en sortant brief et compteur de la
fenêtre ; le tracker est resté dedans.

## §2 — La sortie de branche : ce que trois canaux sans nom transportent (question 4)

Sonde neuve `sondes/passe-28-11/o1`, `MAX_PARALLEL=1`, deux tickets, lentille
`standards` en `fail`, `RETRY_N=2`, rétro en marche. Le survivant **remplace**
`standards.out` par un `mv` dès qu'il existe (au lieu d'y ajouter, comme celui de
[113]).

- **O1a/b/c** : 6/6 sorties remplacées par run ; **4/4** prompts de retry portent
  la forge sous « *What the gate said about the previous attempt at this ticket* »
  et **aucun** ne porte le constat réel ; **2/2** prompts du rétro ; **2/2** reçus
  émis ; 6 lignes de console. Trois runs sur trois. Les retries et le rétro de
  **02-beta** la portent aussi : un survivant de 01-alpha, à `MAX_PARALLEL=1`.
- **O1t** : constat réel partout, aucune marque.

**Ce que chaque ticket de la série a laissé au suivant, sur cette source :**

- **[97]** a sorti la prose d'une lentille rouge d'un flux nommé, et `gate__branch`
  la réécrit, une ligne plus haut, dans un fichier nommé : `session_stream |
  lenses_findings` imprime sur la sortie de la branche, redirigée par `"$@"
  >"$dir/$name.out"`. Le pack refait lui-même le nom que [97] avait retiré. La
  ligne 43 du tableau range « *la prose d'une lentille rouge (`lenses_findings`,
  qui part au reçu et au prochain essai)* » parmi ce qui est **fermé** : elle est
  fausse depuis [97].
- **[111]** a rendu sans nom le prompt du rétro ; son contenu est le reçu rendu
  (`receipt_render`), dont les constats sont lus dans `<branche>.out`. La ligne 73
  (« *ce que le modèle lit avant de proposer … lui arrive sur un canal délié* »)
  est vraie du transport et fausse du contenu. C'est la forme que [111] a fermée
  pour le prompt — un modèle entre la forge et `LEARNINGS.md` —, et qui reste
  ouverte par sa source.
- **[113]** a sorti le brief de la fenêtre et l'a écrit comme aveu : « *une ligne
  qu'un survivant y ajoute avant la copie arrive au prompt* », mesurée 1 fois sur
  2. Remplacer au lieu d'ajouter rend la chose déterministe, **efface** la parole
  de la lentille au lieu de la compléter, et la fait arriver chez un **autre**
  ticket. La ligne 74 est juste dans sa forme et fausse dans sa borne.
- **[94]** avait borné ce fichier à « *de la prose dans le journal du matin et
  dans le reçu, jamais une couleur* ». Le brief de [14] et le rétro lisaient déjà
  ce reçu le 24/09 : deux lecteurs que la borne ne comptait pas. Le reçu le dit
  lui-même : « *For a review lens this is the only copy: the prompt and the stream
  have no name* », sans dire que la copie a été lue dans un fichier qui en a un.

Ce que le survivant achète **de plus** qu'une session, et qui décide entre ticket
et aveu : pour une branche objective, la session écrit déjà la sortie de ses
propres tests, donc ce qu'elle veut dans **son** brief. Ce qu'elle n'a pas sans
`.out` : remplacer la parole d'une **lentille** (le juge indépendant), parler
au retry et au rétro d'un **autre** ticket, et, par le rétro de cet autre ticket,
proposer une leçon de `LEARNINGS.md` qui sera dite à toute session suivante —
avec un modèle dans la chaîne, la même borne que [111] n'a pas jugée suffisante
pour le prompt.

## §3 — Question écrite, non sondée

**`HEAD` entre deux itérations.** La base que l'itération suivante juge est le
`HEAD` qu'elle trouve ; un commit posé entre deux fenêtres est dans la base, donc
jugé par personne. Même forme que §1, mais la branche est partagée avec l'humain
(l. 30, l. 33 : le CAS du repli couvre la fenêtre entre deux contrôles, pas ce
qui précède). Pas sondé : décider d'abord si le pack promet quoi que ce soit de
la branche hors de ses propres replis. À poser au tri de §1.

## Décidé par Philippe le 28/11/2026

Les quatre options recommandées : **[115]** et **[116]** ouverts `needs-triage`
(`issues/115-…`, `issues/116-…`), **file [115] → [116]** sans `Blocked by:`, et
`HEAD` entre deux itérations rangé comme question du tri de [115]. Le tracker
compte **116 tickets, 114 résolus, 2 ouverts**. Ce que la passe ouvre compte le
jour de sa livraison : le compte repart à **0/5**.

## Propositions telles qu'elles ont été posées

1. **[115] needs-triage — le tracker de la boucle AFK entre deux fenêtres** (§1).
   Forme à trancher au tri ; ce qui est su : le précédent `router_pin` ;
   ce que le pilote sait de ses propres écritures (claim, marquage, `Failures`,
   enfants de re-découpe, propositions de capacité, renumérotation) au-dessus de
   `MAX_PARALLEL=1`, où les itérations écrivent dans des forks — le registre de
   [13] est le `mktemp` nommé de [80], pas un canal ; un humain qui édite un ticket
   pendant une nuit AFK (à nommer, pas à absorber) ; les backends distants
   (`tracker_snapshot` par backend, [73]). Sondes `o2` (O2, O3, O2t) rouges sur
   `main`, gabarit des tests de run réel.
2. **[116] needs-triage — la sortie de branche du gate n'a plus de nom** (§2), ou
   **l'aveu** : réécrire vraies les lignes 35, 43, 72, 73, 74, la phrase du reçu et
   le commentaire de `receipt_keep_branch`, sans toucher au code. Contraintes déjà
   mesurées pour un ticket : le sceau de longueur refusé par [94] (un projet
   honnête dont un process rangé logue en s'arrêtant) ; un tuyau bloque sur un
   process de `TEST_CMD` qui garde la sortie ([95]) ; fds 3/6/7 pris dans une
   branche de lentille pendant sa session ([97], [111]) ; atomicité des écritures
   concurrentes sur un descripteur partagé, entières à 1000 o et coupées à 4000 o
   ([94]) — à reprendre si les branches écrivent dans le store du reçu.
3. **Ordre proposé : [115] → [116]**, sans `Blocked by:`. [115] achète une
   couleur et une transition, [116] de la prose ; et la forme d'épingle que [115]
   choisira (état du pilote, comme [112]/[113]) est celle dont [116] aura besoin
   pour dire à quoi la sortie d'une branche se compare.

## Défauts d'instrument (pas du pack)

Dans le README des sondes : le survivant de `triage-112/q1` n'a plus de cible ;
le `work` de `ticket-112/s1` S2 est créé par le survivant ; l'espion de
`ticket-114/q1` compte les heredocs de tout l'utilisateur.
