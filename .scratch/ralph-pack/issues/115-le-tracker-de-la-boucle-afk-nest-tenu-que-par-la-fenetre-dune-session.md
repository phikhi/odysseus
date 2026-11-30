# 115 — Le tracker de la boucle AFK n'est tenu que par la fenêtre d'une session

**What to build:** Que ce qu'un process écrit dans le tracker **entre** deux sessions d'un run AFK — après la fenêtre de l'une, avant l'instantané de la suivante — ne devienne pas la ligne de base contre laquelle le pack juge et décide. Aujourd'hui l'instantané de `issues/` ([21], transport par backend depuis [73]) est pris avant chaque session et restauré après elle : il tient ce qu'une session écrit pendant sa fenêtre, et rien de ce qui écrit entre deux. Le `Write-surface:` (le contrat du scope-guard), le `Status:` (la frontière), `Blocked by:`, `Failures:` (le budget) et le corps entier (le `## Ticket` du prompt) sont lus vifs, sur le fichier de l'arbre principal, à l'instant où l'itération en a besoin.

**Blocked by:** None

**Write-surface:** `.claude/loop.sh`, `.claude/lib/tracker.sh`, `.claude/lib/router.sh`, `.claude/lib/failures.sh`, `.claude/lib/claim.sh`, `.claude/lib/retro.sh`, `.claude/lib/capability.sh`, `.claude/lib/playthrough.sh`, `test/canary.bats`, `test/failures.bats`, `test/concurrency.bats`, `test/retro.bats`, `test/human-loop.bats`, `test/tracker-local.bats`, `test/tracker-remote.bats`, `test/loop-happy-path.bats`, `test/helpers/harness.bash`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** resolved

AC écrits au tri du 28/11/2026 (voir le dernier commentaire). Les mesures citées viennent de `../sondes/passe-28-11/` (O2, O3, sur `main` à `52bb470`) et de `../sondes/triage-115/` (Q1, sur `main` à `5ebe9ea`) ; un README est à côté de chacune. Aucune opération d'adaptateur neuve : si le livreur en trouve le besoin, c'est un écart à consigner. **Découpé le 28/11/2026, décision de Philippe, avant que ce ticket soit écrit** : ce qui **lit** l'épingle (les quatre décisions, les quatre prompts) est parti dans [117] ; ce ticket garde ce qu'est l'épingle et ce qui la tient vraie (voir le dernier commentaire).

- [x] **Le tracker que le run juge est épinglé une fois, par le pilote.**
  - **Quand.** Au départ du run, après le préflight et le balayage de [12], avant la première itération. Une fois par run, jamais reprise.
  - **Quoi.** Pour chaque ticket : `Status`, `Escalation`, `Failures`, `Blocked by`, `Write-surface` et un `cksum` du corps. C'est la forme de `router__tracker_state` : l'id en dernier, chaque champ aplati.
  - **Comment.** La lecture passe par le dispatcher (`tracker_ids`, `tracker_field`, `tracker_read_ticket`), donc elle vaut pour tout backend. Elle est **fraîche** : `tracker_cache_prime` avant de lire (piège n° 1 de [73] : une lecture servie par le cache ne voit rien bouger).
  - **Où.** Dans une variable non exportée du pilote, héritée au fork : le mécanisme de [112]/[113]. Jamais un fichier.
  - **Couche (DoD 6).** La fonction qui lit l'état d'un ticket devient publique dans `tracker.sh`, et `router.sh` l'appelle au lieu de garder `router__tracker_state` : un second appelant sur un `__` veut dire qu'elle est publique.
  - **Refus.** Une lecture refusée n'épingle rien. Le run le dit et refuse de moudre, comme `router_pin` depuis [82]. Une épingle n'est jamais un champ vide pris sur un refus.
  - **L'instantané.** Le pilote tient aussi un **instantané opaque** (`tracker_snapshot`) qui porte l'état épinglé, pour la remise (plus bas).
  - **Le coût** d'une comparaison (lectures par ticket sur `local`, listings sur un distant) est mesuré et écrit.
- ~~**Les décisions lisent l'épingle, jamais le fichier.**~~ — **parti dans [117]** à la découpe du 28/11/2026 (scope-guard, disjonction, frontière, `attempt`, le canari de Q1). Ce qui en reste ici tient par construction des AC suivants, et rien de plus :
  - **O2 et O3 entre deux fenêtres** sont fermés par la remise du pilote, à condition qu'elle passe **à chaque passe, avant que la frontière soit lue**, et pas seulement « avant chaque spawn » : dans O3 la frontière lue sur le fichier est vide, aucun spawn n'a lieu, et le run conclut. Une écriture tombée entre cette comparaison et la lecture qui suit reste une course, fermée par [117] ;
  - **l'escalade** passe par `tracker_bump_failures`, une écriture de la boucle : comparée à l'épingle avant d'écrire, un `Failures:` forgé est remis avant d'être incrémenté. `attempt` (lu à chaud dans `loop.sh`) est à [117] ;
  - **Q1 reste ouvert** jusqu'à [117] : il tombe dans l'itération, après la restauration de [21] et avant la branche `scope`, entre deux écritures de la boucle. C'est écrit au tableau par ce ticket (plus bas).
- ~~**Un prompt est rendu d'une seule lecture, comparée à l'épingle.**~~ — **parti dans [117]** à la découpe du 28/11/2026 (les quatre lecteurs du corps et leur test de run réel).
- [x] **Le pilote connaît ses propres écritures, y compris au-dessus de `MAX_PARALLEL=1`.**
  - **Avant et après.** Toute écriture de la boucle sur un ticket est **comparée à l'épingle avant**. Cela couvre le claim, l'unclaim, le balayage de [12], le marquage, `Failures`, les notes, la re-découpe et ses enfants, `block_on`, la quarantaine et la renumérotation, les propositions de capacité et le playthrough.
    - Une divergence est remise avant d'écrire. Sinon la lecture-modification-écriture de l'adaptateur blanchirait l'édition étrangère dans l'écriture de la boucle.
    - Après l'écriture, le ticket est **relu dans l'épingle**, avec l'instantané qui porte ce nouvel état.
  - **D'un fork.** L'itération rend les lignes d'épingle des tickets qu'elle a écrits ou créés, et l'instantané qui les porte, par **une clé neuve de la réponse de [98]**. Mêmes règles que [112]/[113] :
    - la clé est écrite **à chaque réponse** (`none` sinon) ;
    - `loop__finish` l'accepte une fois ;
    - le texte est échappé comme `brief` ;
    - le pilote l'applique par une fonction **pure** ;
    - rien n'est posé sur `answer-refused` ni sur `iteration-lost`.
  - **Un ticket en vol** n'est comparé que par sa propre itération. Le heurt avec soi-même de [113] garantit qu'il n'y en a jamais deux.
  - **Un id que l'épingle ne porte pas** attend les réponses en vol. S'il reste sans auteur, il va en quarantaine comme une création de session ([21]/[27]) : escaladé, noté, jamais moulu.
  - **Le registre de [13]** (`RALPH_TRACKER_LOG`, le `mktemp` forgeable de [80]) n'est lu par **aucune** de ces comparaisons. La garde de fenêtre de [21] le garde pour ce qu'elle fait aujourd'hui.
  - **Les coûts, écrits au tableau.**
    - Ce qu'un process écrit entre une écriture de la boucle et sa relecture est absorbé. C'est une course sur l'écriture de la boucle, jamais une fenêtre. La fermer demanderait que l'adaptateur écrive depuis l'épingle (trois backends) : écarté au tri.
    - Au-dessus de 1, le pilote peut remettre une édition qu'une session en vol a faite d'un ticket hors vol avant que la garde de sa fenêtre la voie. Elle est remise et nommée, mais non facturée à cette session.
- [x] **Une divergence est remise fidèlement, et nommée.**
  - **Quand.** Avant chaque spawn (pilote), c'est-à-dire à chaque passe avant que la frontière soit lue (voir plus haut, O3), et avant chaque écriture de la boucle. Là où un lecteur de prompt la voit : [117], par le même verbe.
  - **Comment.** Le ticket est remis depuis l'instantané qui porte son état épinglé (`tracker_snapshot_restore`, le verbe de [73], qui n'invente rien). C'est celui du départ pour un ticket que la boucle n'a pas écrit, celui de la dernière écriture de la boucle sinon.
  - **Nommée.** Une ligne au `run.log` cite le champ et les deux valeurs (pour le corps : qu'il se lit autrement). Une ligne au journal porte `tracker-drift <champ>`, dans le vocabulaire de `router_journal`. Un humain qui a édité un ticket pendant la nuit retrouve donc au matin ce qu'il avait écrit. Rien n'est absorbé en silence, et rien n'est refusé sans un mot.
  - **Création** : quarantaine (ci-dessus). **Disparition** : remise si le backend sait le faire (`local` : oui ; forge : non, [73]), nommée sinon.
  - **Ce que ça laisse au run suivant (DoD 4)** : aucun champ forgé. Le run d'après épingle un tracker que celui-ci a remis.
- [x] **`HEAD` : aucune promesse hors des replis du pack, et c'est écrit.** Décision de Philippe, pas de code ni de test. La ligne « Un seul run touche l'arbre de travail » reçoit l'aveu :
  - la base d'une itération est le `HEAD` qu'elle trouve, et le CAS de [07] ne tient que les replis entre eux ;
  - un commit posé entre deux itérations entre dans la base suivante, et aucun gate ne le juge (sauf les tests du projet qui tournent dessus) ;
  - le run ne distingue pas le commit d'un humain de celui d'un survivant, parce que la branche est partagée avec l'humain.
- [x] **Mesuré par des runs entiers**, à `MAX_PARALLEL=1` puis `2`, avec le témoin appairé du même run.
  - **Cas** : O2 (sur `local`, et une fois sur un backend distant), O3, un ticket créé entre deux fenêtres, et une édition « humaine » d'un `Write-surface:` entre deux fenêtres (nommée avec ses deux valeurs, remise). Et un fork qui marque son ticket : la passe suivante ne le remet pas (le marquage est remonté par la clé de [98]), témoin appairé = la clé retirée. Q1 et la marque dans le corps sont à [117].
  - **Gabarit** : `passe-28-11/o2`.
  - **Rouge sur `main`** : chaque test rougit sur `main`, chacun pour sa raison.
- [x] **Le tableau** (`docs/frontiere-de-confiance.md` ; ses lignes font plusieurs Ko, toujours `cut`/`fold`) :
  - l. 13 : **Q1 écrit comme ouvert jusqu'à [117]** (le scope-guard lit encore le champ à chaud dans l'itération) ; la remise entre deux fenêtres (O2) y entre ;
  - l. 16 : le `Status:` tenu pour tout le run par la remise ; le précédent de `router_pin` cité ; la frontière lue sur l'épingle est à [117] ;
  - l. 30 : `HEAD` ;
  - l. 35 : le coût au-dessus de 1 ;
  - l. 82/87 : le distant (épingle par le dispatcher, lecture fraîche) ;
  - et une ligne pour la course de relecture si aucune ne la porte.

  Les l. 44/45 (lentille) et 60 (`Failures:`) sont à [117].
- [x] **DoD** : une entrée de `test/mutate.sh` par garantie (l'épingle prise sur un refus, la comparaison d'avant écriture retirée, la relecture d'après retirée, la remise retirée, la comparaison de la passe retirée, la clé neuve non écrite ; les lecteurs mutés vers le fichier sont à [117]) ; `bash test/run.sh` et `bash test/mutate.sh` verts.

## Comments

- **Ouvert par la passe transversale du 28/11/2026** (`../passe-transversale-28-11.md`, §1), décision de Philippe (« ouvrir [115] needs-triage »). La racine de la passe : la série [97]–[113] a sorti du temps d'une session chaque objet que le pack relit, et le tri de [113] a écrit la règle — *[83] tient la fenêtre d'une session, et rien de ce qui écrit entre deux* — en la posant à la seule liste de [83]. L'instantané de [21] est la même fenêtre, pour le tracker.

- **Mesuré** (`../sondes/passe-28-11/o2-le-ticket-entre-deux-fenetres.bats`, `main` à `52bb470`, `MAX_PARALLEL=1`, lentilles et rétro coupés). Un process planté par la livraison de 01-alpha attend que 01-alpha soit `resolved` (sa fenêtre est close), écrit **une fois** dans `.scratch/demo/issues/02-beta.md` de l'arbre principal (atteint par le chemin absolu, comme le canari « *a session cannot widen its own write-surface* »), et s'arrête dès que la session de 02-beta existe :
  - **O2** (deux runs sur deux) : `**Write-surface:** \`*\`` → la livraison de 02-beta écrit `src/rogue.txt` hors de sa surface réelle, `scope=green`, `02-beta -> resolved`, le fichier **replié sur la branche** (`02-beta: iteration delivered (gate green)`), le prompt de 02-beta porte `Write-surface: *`, run `0`, aucune phrase « restored », aucun mot ;
  - **O3** : `**Status:** resolved` sur 02-beta, **jamais tenté** → aucune session pour lui, aucun reçu, run `0`, la sortie du run ne nomme jamais 02-beta ;
  - **O2t** (témoin, aucun survivant) : `scope=red` deux fois, « *wrote src/rogue.txt, outside the declared write-surface* », 02-beta `ready-for-human`, rien replié.

- **Le précédent est dans le pack** : la boucle humaine épingle le tracker pour tout le drain (`router_pin` : quatre champs et un `cksum` du fichier par ticket, comparés au retour de chaque session, nommés `tracker-drift failures`, `blocked`, `body`), parce que « *le corps **est** un prompt* » (tableau, ligne « Ne pas changer le `Status:` du ticket »), et dit « *nothing pinned what this tracker said before a session could be opened on it* » quand elle n'a pas pu. L'AFK n'a jamais eu d'épingle plus large qu'une session.

- **À trancher au tri, ce qui est su** :
  - ce que le pilote sait de **ses propres** écritures, au-dessus de `MAX_PARALLEL=1` surtout : claim, marquage, `Failures:`, enfants d'une re-découpe, propositions de capacité, renumérotation de la quarantaine — écrits par des itérations, donc dans des forks. Le registre de [13] (`RALPH_TRACKER_LOG`) n'est pas un canal : c'est le `mktemp` nommé de [80], forgeable, écrit comme tel au tableau. Le canal montant existe ([98], et le mécanisme « état du pilote » de [112]/[113]) ;
  - un **humain** qui édite un ticket pendant une nuit AFK : à nommer, pas à absorber en silence ni à refuser sans un mot ;
  - les **backends distants** : `tracker_snapshot` répond par backend ([73]), la forme doit passer par le dispatcher ([18]) ;
  - **la réaction** : remettre (ce que fait [21] dans la fenêtre), refuser l'itération, ou les deux selon le champ — un `Status:` disparu ne se remet pas comme un `Write-surface:`.

- **Question rangée ici par la passe (décision de Philippe), non sondée** : `HEAD` entre deux itérations. La base que l'itération suivante juge est le `HEAD` qu'elle trouve, donc un commit posé entre deux fenêtres est dans la base et jugé par personne. Même forme ; mais la branche est partagée avec l'humain, et le CAS du repli ([07], tableau « Un seul run touche l'arbre de travail ») couvre la fenêtre entre deux contrôles, pas ce qui précède. Décider d'abord si le pack promet quoi que ce soit de la branche hors de ses propres replis ; sonder ensuite.

- **Contrainte pour [116]** (ordre de la passe : [115] → [116], sans `Blocked by:`) : la forme d'épingle choisie ici est celle dont [116] aura besoin pour dire à quoi la sortie d'une branche se compare. Écrire dans [116] ce qui a été décidé.

- **Tri du 28/11/2026 : `ready-for-agent`, décision de Philippe.** Il a pris les quatre options recommandées : l'épingle du run, la remise fidèle, aucune promesse sur `HEAD`, un seul ticket. Le tri a relu le code contre `main` à `5ebe9ea` (code de [113], plus la passe). Une sonde neuve : `../sondes/triage-115/q1-apres-la-restauration.bats` (README à côté), environ 30 s par cas.
  - **Q1, ce que la passe n'avait pas mesuré : la faille est dans l'itération elle-même.** La session n'écrit rien dans le tracker. Son survivant attend `ralph-gate.*`, créé après `failures_protect_tracker`, et réécrit la surface de **son propre** ticket. Résultat : `scope=green`, repli, `resolved`, run `0`, aucun mot, deux fois sur deux. Témoin : `scope=red`. Toute décision qui lit le fichier à chaud est donc atteignable, et un contrôle placé aux bornes d'une itération ne suffit pas : la forme « contrôles aux bornes » et la fenêtre de [21] élargie au run sont écartées pour cette raison. La seconde l'est aussi parce qu'elle s'appuie sur le registre forgeable de [80].
  - **Les lecteurs à chaud, relevés** :
    - `gate_write_surface`, appelé par le scope-guard et par la disjonction de [13] ;
    - `select_frontier` ;
    - `attempt` (`loop.sh`, lu après la restauration) ;
    - quatre `tracker_read_ticket` qui rendent un prompt : livraison, re-découpe, lentille, rétro.

    Le ticket qui part en revue est donc aussi l'AC du juge.
  - **Ce que le pilote sait de ses écritures, vérifié site par site.**
    - **Le pilote** écrit le claim (`loop__start`), l'unclaim sur refus (`loop__start`, `loop__finish`), le balayage de [12] (`claim_reclaim_stale` → `failures_after_dead_owner`) et le playthrough.
    - **Une itération** (fork) écrit le marquage, `failures_handle` (compteur, notes, escalade, re-découpe : enfants, `block_on`, `mark_ready`), la quarantaine et sa renumérotation, la note de la garde, et les propositions de capacité du rétro (`capability_review`).
    - Un fork n'écrit donc jamais que **son ticket** et **les ids qu'il crée**. C'est ce qui rend tenable la règle « un ticket en vol est à son itération, un id inconnu attend les réponses en vol », sans le registre de [13].
  - **Le précédent, relu** : `router_pin` épingle **par ticket drainé** (avant le dossier, avant toute session), pas pour tout le drain, contrairement à ce que dit le commentaire d'ouverture de la passe. Ses transitions décident sur l'épingle, et il ne remet que `Status:` vers les deux états qu'un verbe écrit. L'AFK prend la même forme d'épingle et une remise plus large. Celle-ci est fidèle parce qu'elle passe par `tracker_snapshot_restore`, qui n'invente rien. Un champ laissé forgé serait épinglé par le run suivant : O2 rejoué la nuit d'après, la question 4 de la DoD.
  - **Backends distants** : rien de neuf à trancher. L'épingle passe par le dispatcher, la remise par l'opération de [73], et la lecture doit être fraîche (piège de [73]).
  - **`HEAD`** : décidé sans sonde, comme la passe le demandait (« décider d'abord »). Le pack ne promet rien de la branche hors de ses replis. C'est un aveu au tableau, pas un ticket.
  - **Question 4 (ce qu'hérite le ticket suivant)** : `loop__answer` gagne une clé (la règle de [113] : écrite à chaque réponse, une fois dans la liste de `loop__finish`, champ libre en dernier, aucun champ vide). `router__tracker_state` devient publique. [116] hérite de la forme, écrite dans son ticket.
  - **Question 5 (ce qu'une session peut écrire que rien ne vérifie, une fois ceci livré)** :
    - le texte d'un ticket qu'**elle crée** (re-découpe, proposition) : épinglé à sa création, jugé par personne, comme aujourd'hui ;
    - ce qu'un process écrit dans la course d'une relecture ;
    - au-dessus de 1, l'édition d'un ticket hors vol, remise sans être facturée ;
    - et `HEAD`.
  - **Rien touché hors `.scratch/`** : la baseline de [113] tient (`run.sh` 1178/0/6 · `mutate.sh` 1293/0) et les gates n'ont pas été rejoués. Le tri ne compte pas : passes 0/5.

- **Découpé le 28/11/2026, décision de Philippe** (« deux tickets », l'option recommandée ; file `115 → 117 → 116`, l'option recommandée aussi). Inventaire fait avant d'écrire sur `815bfb4` : ce ticket, entier, faisait environ deux fois [113] (neuf AC, vingt-cinq fichiers). La coupe passe entre **ce qu'est l'épingle et ce qui la tient vraie** — prise, écritures de la boucle comparées avant et relues après, clé de [98], remise nommée, ids inconnus, distant, `HEAD` — qui reste ici, et **ce qui la lit** — scope-guard, disjonction, frontière, `attempt`, les quatre prompts — parti dans **[117]** (`ready-for-agent`, `Blocked by: 115`). Pas de coupe plus fine de ce côté-ci : sans la clé de [98], la remise du pilote déferait à la passe suivante le marquage qu'un fork vient d'écrire. Ce ticket d'abord parce qu'il ferme les deux faux verts mesurés entre deux fenêtres (O2, O3) et que [117] lit ce qu'il pose. La découpe ne compte pas comme une livraison (passes 0/5) ; ce ticket compte à la sienne. Write-surface réduite d'autant : `gate.sh`, `concurrency.sh`, `select.sh`, `lenses.sh` et leurs tests (`gate.bats`, `lenses.bats`) passent à [117] ; `retro.sh` et `retro.bats` restent ici pour l'échappement (ci-dessous : `retro.bats` nomme `retro__escape`, comme `test/mutate.sh`).
  - **Ce que la lecture du code a établi pour la livraison** (sur `815bfb4`, à revérifier) :
    - **toutes les écritures de la boucle passent par `tracker__dispatch`**, dans sa branche des écritures, celle qui nourrit le registre de [13] : le claim et les unclaims (`loop.sh`), le marquage, `failures_handle` (`bump_failures`, notes, `mark_escalated`, `unclaim`), le balayage de [12] (`failures_after_dead_owner`), la quarantaine et `renumber`, la re-découpe (`open_ticket`, `block_on`, `mark_ready`), `capability_propose` (appelée par `capability_review`) et le playthrough (`playthrough__inject`), tous deux par `open_unique`, et la remise de [21] elle-même (`snapshot_restore`). C'est un point unique pour « comparer avant, relire après », actif seulement quand une épingle du run est posée : la boucle humaine n'en pose pas, et `router_pin` reste le sien ;
    - **la remise de [21]** (`failures_protect_tracker` → `tracker_snapshot_restore`) est une écriture de la boucle à ce point : la comparer avant d'écrire la ferait remettre deux fois ; la relire après suffit ;
    - **« échappé comme `brief` »** : l'échappement est `retro__escape`, un `__` de `retro.sh`. Un second appelant le rend public (DoD 6), d'où `retro.sh` dans la surface ;
    - **`loop__answer`** a onze positionnels depuis [113] : la clé neuve est le douzième, écrite après `sighting` et avant `outcome`, ajoutée à la liste de `loop__finish` ;
    - **le pilote compare avant la frontière** : le meilleur endroit lu est après `loop__reap 0` et le balayage de [12] dans la boucle de `loop_main`, avant `loop__next_ticket`, en sautant les tickets en vol (`loop__inflight_ids`). C'est aussi là que la lecture fraîche (`tracker_cache_prime`) est déjà prise à chaque passe.
  - **Contrainte écrite dans [117]** : l'accès public à l'épingle, la remise et son nom, la règle des tickets en vol et des ids inconnus, et la l. 13 du tableau à refermer.

- **Livré le 30/11/2026** (branche `115-lepingle-du-run-et-sa-remise`). Ce que le code ne dit pas, dans l'ordre où ça a coûté.
  - **Le point unique du tri ne tient pas, et ce qui le remplace.** Le tri voulait comparer avant et relire après dans la branche des écritures de `tracker__dispatch`. Le premier jet l'a fait, et la relecture s'est perdue : un tiers des écritures de la boucle se font dans une substitution ou un tuyau (`count="$(tracker_bump_failures …)"`, `printf … | tracker_append_note`, le balayage entier de [12] dans `$(claim_reclaim_stale …)`), et une épingle rafraîchie dans un sous-shell meurt avec lui. L'écriture suivante, dans le shell qui l'avait forké, lisait alors le compteur de la boucle comme une édition étrangère et le remettait. Forme livrée :
    - **des crochets** dans le shell qui persiste, pilote ou itération : `tracker_pin_hold IDS` (comparer, remettre, nommer) avant, `tracker_pin_follow IDS` (un instantané, puis les lignes d'état) après. Sites : le claim et ses deux refus (`loop__start`), les rendus du pilote (`loop__give_back`), la passe (comparaison → balayage → suivi des repris et des ids mis en quarantaine), le marquage et le `not-integrated`, la note de la garde de [21], la quarantaine, la politique d'échec (deux crochets : le compteur, puis le marquage), la re-découpe (un crochet **après** sa session), le rétro et `capability_review` (un crochet par proposition, après la session), le gate de valeur (crochet ouvert par le pilote, suivi du ticket de câblage là où son id est connu) ;
    - **la règle** : aucun crochet n'enjambe une session, sinon la course redevient une fenêtre ;
    - **le dispatcher compte** ce qu'il ne peut pas suivre : toute écriture qu'aucun crochet ne tient (hors crochet, ou un ticket épinglé non tenu) est dite sur stderr (`tracker__census`). La remise elle-même (`snapshot_restore`) n'est pas comptée. Le harnais fait échouer **tout** `run_loop` / `run_loop_own_tmp` qui entend cette phrase (`harness__census_heard`) : c'est un recensement dérivé du comportement, pas une liste de sites.
  - **La clé neuve de [98]** s'appelle `tracker` (12ᵉ positionnel de `loop__answer`) : `lignes<TAB>instantané`, chaque moitié échappée par `retro_escape` (rendu public avec `retro_unescape`), `-` pour un backend sans instantané, `none` sinon. Pour qu'il n'y ait qu'**un** instantané à porter, l'itération finit par un crochet sur tout ce qu'elle a écrit (`tracker_pin_answer`). Ça remet aussi ce qui a été réécrit pendant la session du rétro. Le pilote atterrit par `tracker_pin_land` → `tracker__pin_merge` (pure). Il refuse une réponse dont les lignes ne nomment pas l'instantané porté, et une ligne sur un ticket épinglé qui n'est pas celui de l'itération.
  - **Ce qui change sur `answer-refused` / `iteration-lost`** : rien n'est atterri, et le rendu du pilote tient le ticket. Ce que l'itération avait écrit est donc remis et nommé, **marquage compris**. Sur `main`, un ticket qu'une itération refusée avait marqué `resolved` le restait ; ici il revient sur la frontière. Fail-closed, voulu : rien ne se porte garant de ces écritures.
  - **La prise et la comparaison sont avant le balayage, pas après.** La prise a lieu à la première passe (pas avant la boucle : un refus y passe par le démontage ordinaire, `stop_code=4`). Elle ouvre un crochet sur tout ce qu'elle épingle, et le balayage de [12] écrit dedans. Ensuite, la comparaison de chaque passe est le « tenir » du crochet du balayage. Entre elle et `loop__next_ticket`, il n'y a que le balayage et deux contrôles qui font `continue` dès qu'ils attendent (la pause du budget, le `reap 1` d'un créneau plein). La frontière n'est donc jamais lue sur une comparaison vieille de plusieurs minutes.
  - **`Write-surface` entre dans la ligne d'état** (`tracker_state`, ex-`router__tracker_state`, devenue publique avec `tracker_digest`, `tracker_flat`, `tracker_state_of`). La ligne a sept champs, et le drain lit l'id en `cut -f7-`.
  - **Le vocabulaire** est celui de `router_journal` : l'outcome `tracker-drift` et le champ dans `action=` (`status`, `escalation`, `failures`, `blocked`, `write-surface`, `body`, `gone`, `unreadable`, `restore-failed`, `created`, `answer`). Les deux valeurs sont citées dans la phrase de la sortie du run (`loop_log`), comme toute phrase de la boucle ; le journal porte le champ seul. Pour y faire passer un détail, `loop__journal_finding` coupe un outcome au premier espace. Aucun autre outcome du pack n'a d'espace.
  - **Trouvaille hors périmètre strict, fermée ici parce que l'AC « jamais moulu » l'exige** (mesurée à `MAX_PARALLEL=2`, présente sur `main`) : un ticket qu'une session crée dans sa fenêtre était réclamable par le pilote avant que cette fenêtre se ferme. Le claim l'inscrivait au registre de [13], la quarantaine l'exemptait comme écriture de la boucle, et il était moulu. `loop__next_ticket` saute désormais un candidat que l'épingle ne porte pas. C'est une lecture de l'épingle par la frontière, mais l'appartenance seule : le statut et `Blocked by:` restent à [117].
  - **Mesurée et laissée** (tableau l. 35, présente sur `main`) : une garde de fenêtre impute à **sa** session tout ticket né pendant sa fenêtre, y compris celui qu'une session sœur crée.
  - **Le survivant réactif gagne, et c'est la course de [117].** Rejouée sur la branche, `passe-28-11/o2` **tel quel** réécrit toutes les 5 ms dès que sa forge disparaît. La remise a lieu et elle est nommée (quatre `tracker-drift` au journal), mais il réécrit aussitôt, et :
    - O3 sort 02-beta de la frontière sur la lecture de `select_frontier` ;
    - en O2, la relecture qui suit le claim **épingle `*`**.

    Faux vert dans les deux cas. Les tests de [115] utilisent un survivant qui écrit **une fois** (`script_between_windows`), le cas que ce ticket ferme. Écrit dans [117].
  - **`HEAD`** : l'aveu est au tableau l. 30, sans code.
  - **Coûts mesurés** (`local`) : une comparaison ≈ 60 ms par ticket et par passe (0,45 s pour 9 tickets, 2,6 s pour 40) ; un crochet 0,2 à 0,3 s ; une itération en prend quatre à six. Sur la forge, une amorce par comparaison et un listing par crochet.
  - **Écarts de write-surface** : `.claude/lib/forge.sh` (un nom dans un commentaire). `claim.sh` et `human-loop.bats` déclarés et non touchés.
  - **Tests** (chacun rouge sur `main`, worktree, harnais neuf, sauf mention) :
    - canari : O2 à 1 et à 2, O3 à 1 et à 2, témoin appairé ;
    - `failures.bats` : réécriture après la restauration remise avant le compteur, et son témoin ; « fresh retries » asserte un journal sans `tracker-drift` ;
    - `loop-happy-path.bats` : un ticket apparu entre deux fenêtres → humain ; un run dont le tracker refuse une lecture à la prise ne moud pas (backend `flaky` du projet, `pin__flaky_backend`), et son témoin ; « marquage rendu » (vert sur `main` : son témoin est la clé retirée, entrée de mutation) ;
    - `concurrency.bats` : un ticket en vol n'est tenu que par son itération (vert sur `main`, témoin = mutation) ; un id qu'une itération en vol peut rendre attend sa réponse ;
    - `tracker-remote.bats` : O2 sur la forge, et son témoin ;
    - `tracker-local.bats` : ligne d'état, fusion pure, prise refusée, remise et ses deux valeurs, disparition, id inconnu, recensement, atterrissage ;
    - `retro.bats` : la règle escaladée n'est pas mise en quarantaine par le pilote.
  - **Gates** : `run.sh` **1201/0/6 skips** (baseline 1178 + 23), `mutate.sh` **1319/0** (1293 + 26 entrées `115 …`, onze recalées). Au gate complet, trois VACUOUS :
    - `82 the reader of the drain flattens the refusal again` et `82 the drain pins a field nobody read` : en mettant `Write-surface` dans la ligne d'état, la base du drain lisait ce champ elle aussi, et le bras de `any one read of the pin` qui le refusait était tenu deux fois — le piège que l'entrée décrit dans son propre commentaire. Bras réisolé : il refuse la **première** lecture seulement (celle de l'épingle, prise avant la base) ; les cinq entrées qui le visent sont `ok`, rejouées seules ;
    - `36 a countdown serves out a run that is gone` : `ok` rejouée seule, `proc.sh` non touché ; elle a faibli sous la charge (les deux gates tournaient en parallèle), de la famille de `06`/`23`.

    Et une VACUOUS attrapée avant, sur les seules entrées `115` : `dies without a verdict` lance `loop.sh` hors `run_loop`, donc sans le recensement du harnais ; il appelle maintenant `harness__census_heard` lui-même. Les deux échecs du premier `run.sh` (gate pris avant la fin) étaient le nom `router_pin` dans une phrase de `loop.sh` (le test « nothing on the AFK path calls the router » lit le code sans commentaires) et un tableau vide nommé par `${!n}` sous `set -u` (bash 3.2, `smoke.bats`) : les tableaux d'instantanés gardent une case vide à la source.
  - **Question 4** (ce qu'hérite le suivant) :
    - `loop__answer` a douze positionnels ;
    - toute écriture neuve de la boucle doit être dans un crochet, sinon le harnais rougit ;
    - la sonde `passe-28-11/o2` telle quelle est désormais l'instrument de la course de [117] ;
    - les lignes du tableau citées par [116]/[117] n'ont pas bougé : la ligne neuve est la l. 97.
  - **Question 5** (ce qu'une session peut écrire que rien ne vérifie, une fois ceci livré) :
    - Q1 (jusqu'à [117]) ;
    - la course qui suit une remise ou une écriture de la boucle (absorbée) ;
    - le texte d'un ticket que la boucle crée ;
    - au-dessus de 1, l'édition d'un ticket hors vol remise sans être facturée ;
    - sur la forge, l'état et l'assigné d'une issue ;
    - `HEAD`.
