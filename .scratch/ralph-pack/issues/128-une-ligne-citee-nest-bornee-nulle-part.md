# 128 — Une ligne citée n'est bornée nulle part

**What to build:** Que ce que le pack cite d'une branche rouge (console, reçu, brief de la tentative suivante, prompt du rétro, journal) soit borné **en octets**, et pas seulement en lignes. Et qu'une sortie de test d'une seule ligne géante ne coûte plus au pilote des minutes que rien ne compte.

**Le défaut.** Le nombre de lignes citées est borné depuis [14] et [116] : `gate__fan_read` garde le total et les `max(RECEIPT_MAX_LINES, 20)` dernières lignes. Mais **une ligne** est citée entière, quelle que soit sa longueur. Les tests d'une session, ou le code qu'elle livre, choisissent ce qu'ils impriment. Une seule ligne suffit donc à faire porter au pack ce qu'elle veut, à la longueur qu'elle veut.

**Mesuré** (`../sondes/ticket-116/p2-vingt-megaoctets.bats` : `TEST_CMD` rouge qui écrit 20 Mo, `RETRY_N=0`, aucune lentille) :

| Cas | Console | Reçu (`receipts/<feature>/<ticket>.md`, durable) | Durée du run |
|---|---|---|---|
| P2a : 250 000 lignes de 80 o | 20 lignes, 2,8 Ko | 200 lignes, 23 Ko, « *the first 249800 line(s) of 250000* » | 12–13 s |
| P2b : **une** ligne de 20 Mo | **20 001 103 octets** | **20 005 277 octets**, sans en-tête de coupe | **357 s** au repos (10/12) ; 301 s le 04/12 ; 279 s sur le `main` d'avant [116] |

- [116] l'avait écrit dans sa sonde (« *Pas borné ici : la longueur d'une ligne citée n'est pas l'objet de [116], et `main` ne la bornait pas non plus* »), sans ticket.
- Son README dit aussi où va le temps, sans l'avoir mesuré : « *le reçu, le brief et le journal portent la ligne entière* ».
- **Non mesuré**, et c'est la question qui compte : avec `RETRY_N` > 0, le brief de [14]/[113] porte-t-il les 20 Mo dans le **prompt** de la tentative suivante (canal 7/6 de `session_spawn`) ? Et dans celui du rétro ? Une session paierait alors un prompt de 20 Mo, ou le binaire le refuserait.

**Question 5 du DoD** : qu'est-ce qu'une session peut écrire que rien ne vérifie ? La longueur de ce que le pack cite d'elle. Le pack le pose ensuite dans un fichier durable (le reçu), dans la console de l'opérateur et dans les prompts suivants.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/gate.sh` (`gate__fan_read`), `.claude/lib/receipt.sh`, `.claude/lib/retro.sh`, `test/gate.bats`, `test/receipt.bats`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - P2b : console et reçu bornés en octets, avec un en-tête qui dit la coupe (comme « *the first N line(s)* » pour les lignes) ;
  - P2b avec `RETRY_N=1` : ce que reçoit le prompt de la tentative suivante, mesuré **avant** la réparation puis après ;
  - le temps de P2b ramené à celui de P2a, ou ce qui reste expliqué.

## Comments

- **Ouvert par la passe transversale du 10/12/2026** (`../passe-transversale-10-12.md` §1, fin), sur décision de Philippe.
- **À trancher au tri.**
  - **Où couper.** Dans `gate__fan_read` (un `awk` d'un passage : `substr` par ligne gardée), une fois pour tous les lecteurs. Ou par lecteur.
  - **Sur quelle borne.** En octets par ligne, en octets au total, ou les deux. Une clé de config, ou une constante du pack.
  - **Où va le temps de P2b.** Le localiser avant de couper (la lecture de la branche n'en était pas la cause selon [116]). Piège de la passe : jamais à côté d'une autre sonde lourde.
- **Contrainte posée par le tri de [127]** (10/12/2026, `../sondes/triage-127/README.md` § Q2). Si la borne devient **une clé de config**, elle est lue avec un défaut (`${CLÉ:-…}`), jamais nue. Un projet mis à jour garde sa config, qui n'a pas la clé, et un run source cette config seule sous `set -u` : une lecture nue le fait planter, « *unbound variable* ». Une fois [127] livré, la réinstallation nomme la clé absente, mais ne l'écrit pas.
- **Contrainte posée par le tri de [126]** (14/12/2026, `../sondes/triage-126/README.md`). Une deuxième source de ligne longue, hors du gate : `tracker__pin_named` (`tracker.sh`) cite la valeur **entière** d'un champ forgé dans la phrase de dérive (« *reads `Write-surface: …` where this run pinned …* »), et `loop__pin_said` / `loop__drift_take` la mettent à la console et au journal. Un `Write-surface:` forgé de 1 Mo, entre deux fenêtres, est une ligne de 1 Mo dite à **chaque passe** où la forge revient. [126] rend linéaire la lecture de ce champ et ne coupe rien de ce qui est dit : si [128] borne une ligne citée, ces phrases sont dans son recensement des lecteurs.
- **Note de la livraison de [126]** (14/12/2026, `../sondes/livraison-126/README.md`).
  - **La passe revient.** Avant [126], une `Write-surface:` forgée d'1 Mo tenait une passe du pilote des heures ; elle prend maintenant 1,9 s, et la phrase de dérive qui cite la valeur entière (`tracker__pin_named`) est donc **vraiment** dite à chaque passe, à la console et au journal (`loop__pin_said`, `loop__drift_take`). La contrainte du tri de [126] ci-dessus est devenue le cas courant.
  - **Une piste pour le temps de P2b, mesurée sur un autre lecteur** : `retro_escape` (`retro.sh`) échappe par quatre `//`, et bash 3.2 paie chaque occurrence d'une substitution par le carré de la valeur (`q2` de la livraison : une ligne de 100 Ko à sept tabulations, **9,4 s** ; ×11 quand la ligne fait ×3,3). Le brief d'une branche rouge passe par cette fonction (`retro_keep_brief`). Non mesuré sur P2b lui-même : à localiser au tri, comme le ticket le demande, avant de couper.
