# 116 — La sortie d'une branche du gate est un fichier nommé que trois canaux sans nom relisent

**What to build:** Que ce qu'une branche rouge du gate a dit — la prose d'une lentille, la sortie d'une commande du projet — n'arrive au reçu, au brief de la tentative suivante ([14], [113]), au prompt du rétro ni au journal que telle que la branche l'a écrite. Aujourd'hui `gate__branch` redirige la branche par `"$@" >"$dir/$name.out"`, un fichier nommé de `ralph-gate.*` ; `gate__report` (la console) et `receipt_keep_branch` (le reçu, donc `retro_keep_brief` et `receipt_render` → `retro__prompt`) le relisent **par le chemin** après la collecte. C'est le seul objet non scellé du `$TMPDIR` que le pack relit pour son contenu.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/gate.sh`, `.claude/lib/receipt.sh`, `.claude/lib/lenses.sh`, `test/gate.bats`, `test/receipt.bats`, `test/retro.bats`, `test/canary.bats`, `test/helpers/harness.bash`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà : à `MAX_PARALLEL=1`, un process qui remplace `ralph-gate.*/<branche>.out` pendant la branche ne fait arriver sa ligne dans aucun prompt (retry, rétro), dans aucun reçu émis ni sur la console, et la parole réelle de la lentille y est — témoin appairé compris (`../sondes/passe-28-11/o1-la-sortie-de-branche.bats`, O1t). Le survivant de la suite n'a plus de `survivor.known` à laisser.

## Comments

- **Ouvert par la passe transversale du 28/11/2026** (`../passe-transversale-28-11.md`, §2), décision de Philippe (« ouvrir [116] needs-triage » plutôt que l'aveu). C'est la trouvaille de [113] (`../sondes/ticket-113/q1`), mesurée plus loin.

- **Mesuré** (`../sondes/passe-28-11/o1-la-sortie-de-branche.bats`, `main` à `52bb470`, `MAX_PARALLEL=1`, deux tickets, `LENSES=standards` en `fail`, `RETRY_N=2`, rétro en marche). Le survivant, planté par la première livraison, **remplace** `standards.out` par un `mv` dès qu'il existe (celui de [113] *ajoutait* et gagnait une fois sur deux) : la branche continue d'écrire dans l'inode qu'elle a ouvert, délié, et tout lecteur par le chemin lit le fichier du survivant.
  - **O1a/b/c** (trois runs sur trois) : 6/6 sorties remplacées par run ; **4/4** prompts de retry portent la forge sous « *What the gate said about the previous attempt at this ticket* » et **aucun** le constat réel ; **2/2** prompts du rétro ; **2/2** reçus émis ; 6 lignes de console. Run `0`, aucun mot. Le retry et le rétro de **02-beta** la portent aussi : le survivant de 01-alpha parle à un autre ticket, à `MAX_PARALLEL=1`.
  - **O1t** (témoin) : le constat réel dans les 4 retries et les 2 rétros, aucune marque.

- **Ce que le survivant achète de plus qu'une session**, qui est la raison d'un ticket : la sortie d'une branche objective, la session l'écrit déjà par ses propres tests, donc dans son propre brief. Ce qu'elle n'a pas sans `.out` : **remplacer** la parole d'une lentille (le juge indépendant) au lieu de l'influencer par le diff ; parler au retry et au rétro d'un **autre** ticket ; et par le rétro de cet autre ticket proposer une leçon de `LEARNINGS.md` dite à toute session suivante, un modèle dans la chaîne — la forme que [111] a fermée pour le prompt du rétro, ouverte ici par sa source.

- **Ce que le tableau dit de faux aujourd'hui** (à réécrire avec la livraison, ou tel quel si le tri choisit l'aveu) :
  - ligne « Ce qu'un **flux de session** dit » : range « *la prose d'une lentille rouge (`lenses_findings`, qui part au reçu et au prochain essai)* » parmi ce qui est fermé — `session_stream | lenses_findings` imprime sur la sortie de la branche, que `gate__branch` écrit dans le fichier nommé : [97] a retiré un nom que le gate refait une ligne plus haut ;
  - ligne « Une leçon injectée … » : « *ce que le modèle lit avant de proposer … lui arrive sur un canal délié* », vrai du transport, faux du contenu (le reçu rendu) ;
  - ligne « Ce qu'une session apprend de la tentative précédente », point (2) : « une course, 1 sur 2 » — déterministe par remplacement, effaçante, et inter-tickets ;
  - ligne de `MAX_PARALLEL` (l. 35) et ligne du reçu (l. 72) : la borne de [94], « *de la prose dans le journal du matin et dans le reçu, jamais une couleur* », ne comptait ni le brief ni le rétro, qui lisaient déjà ce reçu ;
  - la phrase du reçu lui-même, « *For a review lens this is the only copy: the prompt and the stream have no name* », et le commentaire de `receipt_keep_branch`, qui taisent le nom de la copie.

- **Contraintes déjà mesurées, pour la forme** :
  - le sceau de longueur est **refusé par mesure** ([94], commentaire de `gate__report`) : `proc_sweep` envoie un TERM à ce qu'une branche de commande laisse et ne le suit pas ([95]), donc un projet honnête dont un process rangé logue en s'arrêtant verrait ses constats refusés tous les matins ;
  - un **tuyau** à la place du fichier attend l'EOF de tout ce qui tient la sortie : un process laissé par `TEST_CMD` bloque la branche jusqu'au délai ([95], [107] pour la forme « lecteur `cat` en substitution de processus ») ;
  - **descripteurs** : 3, 6 et 7 sont pris dans une branche de lentille pendant sa session ([97], [111]), 4/5 par le reçu, 8/9 par les notes du gate, 10 et 11–254 par la réponse d'itération ([98]) ; bash 3.2 n'ouvre pas un fd ≥ 10 déjà ouvert ;
  - **atomicité** : sur un descripteur partagé, huit écrivains concurrents rendent leurs lignes entières à 1000 o et coupées à 4000 o ([94]) — à reprendre si les branches écrivent elles-mêmes dans le store du reçu, une ligne coupée pouvant signer un enregistrement d'un autre nom.

- **Hérité de [115]** (ordre de la passe : [115] → [116], sans `Blocked by:`) : la forme d'épingle que [115] choisit pour le tracker. À relire au tri.

- **Décidé au tri de [115], le 28/11/2026, pour ce ticket-ci** (décision de Philippe, voir le dernier commentaire de [115]) :
  - **La forme retenue pour le tracker.** Le pilote épingle une fois par run, dans une variable non exportée héritée au fork. Les **décisions** lisent l'épingle, jamais le fichier. Tout **prompt** est rendu d'**une seule lecture** dont le `cksum` est comparé à l'épingle (le « digest du lu » de [111]). Ce qu'une itération a écrit remonte par une clé de la réponse de [98], écrite à chaque réponse. Une divergence est remise depuis un instantané qui porte l'état épinglé, et nommée (`tracker-drift`).
  - **Ce qui s'en transpose ici, et ce qui ne s'en transpose pas.**
    - La sortie d'une branche n'a pas d'**état antérieur** à épingler : c'est la branche qui la produit, par un programme que le pack n'a pas écrit (`TEST_CMD`, une lentille).
    - Elle n'a pas non plus de **remise fidèle** : aucun instantané ne la porte.
    - Le sceau de longueur est refusé par mesure ([94]).
    - Ce qui se transpose : la règle « un lecteur ne relit jamais un chemin après coup ». Le reçu, le brief, le rétro et la console devraient lire **une fois** ce que la branche a écrit, sur un objet qu'un process extérieur ne peut ni remplacer ni rouvrir : un canal délié à la [94], ou une lecture unique par l'itération, rendue au pilote par la réponse de [98] comme le brief de [113].
    - À trancher au tri de [116], avec ses contraintes de descripteurs et d'atomicité (ci-dessus).
  - **Un lecteur de plus, ajouté par [115].** Le prompt du rétro rendra le **ticket** d'une lecture comparée, et le **reçu** qu'il cite restera ce que [116] décide. Les deux lectures sont dans `retro__prompt` : les écrire à la même forme.
  - **Hors de ce ticket** : `HEAD` (aveu au tableau, porté par [115]).

- **Découpe de [115], le 28/11/2026** (décision de Philippe) : ce qui **lit** l'épingle est parti dans **[117]** (`Blocked by: 115`), dont les quatre prompts lus une fois et comparés. File : `115 → 117 → 116`, toujours sans `Blocked by:` ici. Les deux arêtes douces sont donc : [115] pose la forme de l'épingle et sa remise ; [117] pose le « digest du lu », y compris dans `retro__prompt` (le « lecteur de plus » ci-dessus est désormais celui de [117]). Relire les derniers commentaires des deux au tri de ce ticket.

- **Écrit par [115] à sa livraison (30/11/2026) : la forme qu'il a posée.** Un objet du run qu'une session peut réécrire est tenu ainsi :
  - **une valeur du pilote**, prise une fois (`tracker_pin_take`), jamais un fichier ;
  - **héritée au fork** par les itérations ;
  - **chaque écriture légitime encadrée** : tenue avant, suivie après, dans le shell qui persiste, parce qu'une valeur rafraîchie dans un `$( )` meurt avec lui ;
  - **rendue au pilote** par une clé de la réponse de [98], écrite à chaque réponse (`none` sinon), échappée par `retro_escape`, atterrie par une fonction pure ;
  - **le dispatcher**, seul point par où tout passe, **dit** ce qu'aucun crochet ne tient, et le harnais en fait un rouge de toute la suite (`harness__census_heard`).

  Si la sortie d'une branche devient une valeur que le pilote ou l'itération tient, c'est ce gabarit. Le « digest du lu » des prompts reste à poser par [117].

- **Écrit par [117] à sa livraison (01/12/2026) : la forme du « digest du lu », posée pour les quatre prompts.** À relire au tri de ce ticket, pour la sortie d'une branche relue par le brief, le rétro et le reçu.
  - **Une lecture, dans le shell qui décide.** `tracker_pin_read ID` lit le ticket **une fois**, prend le `cksum` de ce texte, le compare au digest épinglé, et laisse le texte dans `TRACKER_PIN_TEXT` ; le prompt est rendu **de ce texte**, passé en argument au moteur de rendu, qui ne lit plus rien lui-même (`loop_session_prompt TICKET TEXT`, `failures__reslice_prompt … TEXT`, `lenses__write_prompt … TEXT`, `retro__prompt … TEXT`). Trois réponses : `0` le texte épinglé (ou aucune épingle posée : la boucle humaine), `1` il se lit autrement (texte vide, rien n'est rendu), `2` le tracker ne l'a pas rendu.
  - **La lecture se fait avant la fenêtre qu'elle protège.** Pour la livraison, avant les instantanés de [21] : une remise prise après eux serait lue par la garde comme l'écriture de la session, et défaite. Pour la re-découpe, avant ceux du planificateur.
  - **Sur divergence, le refus est par lecteur, et la remise n'est jamais dans un `$( )`.** Livraison : pas de session, la tentative est dépensée comme un spawn refusé, et l'itération remet et nomme tout de suite (`tracker_pin_hold ID; tracker_pin_follow` sans argument : comparer, remettre, fermer sans relire). Lentille : la branche est rouge (« *was not run: … reads differently* ») ; elle ne remet pas — une branche est un process à part, ce qu'elle dirait meurt avec elle —, c'est le crochet suivant de la politique d'échec qui remet et nomme. Re-découpe : pas de planificateur (« il faut un humain »). Rétro : pas de juge, la note au reçu ; `tracker_pin_answer` remet.
  - **Ce que la forme ne transpose pas à [116]** : elle compare à une valeur **antérieure** que le pilote a prise (le digest épinglé). La sortie d'une branche n'en a pas — c'est la branche qui la produit. Ce qui se transpose : un moteur de rendu qui reçoit le texte et ne relit rien, et une lecture unique là où la décision se prend. Le `cksum` est affine (quatre octets choisis le rattrapent) : écrit au tableau l. 44 ; une décision lit des champs, jamais ce nombre seul.
  - **`retro__prompt` lit maintenant le ticket ainsi** ; le **reçu** qu'il cite (`receipt_render`, donc la sortie de branche de ce ticket-ci) reste ce que [116] décidera. Les deux sont passés au moteur de rendu par `retro_run` : la forme est prête à recevoir le second.
