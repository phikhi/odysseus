# 115 — Le tracker de la boucle AFK n'est tenu que par la fenêtre d'une session

**What to build:** Que ce qu'un process écrit dans le tracker **entre** deux sessions d'un run AFK — après la fenêtre de l'une, avant l'instantané de la suivante — ne devienne pas la ligne de base contre laquelle le pack juge et décide. Aujourd'hui l'instantané de `issues/` ([21], transport par backend depuis [73]) est pris avant chaque session et restauré après elle : il tient ce qu'une session écrit pendant sa fenêtre, et rien de ce qui écrit entre deux. Le `Write-surface:` (le contrat du scope-guard), le `Status:` (la frontière), `Blocked by:`, `Failures:` (le budget) et le corps entier (le `## Ticket` du prompt) sont lus vifs, sur le fichier de l'arbre principal, à l'instant où l'itération en a besoin.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/loop.sh`, `.claude/lib/failures.sh`, `.claude/lib/tracker.sh`, `.claude/lib/tracker-local.sh`, `.claude/lib/forge.sh`, `test/failures.bats`, `test/canary.bats`, `test/concurrency.bats`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà : à `MAX_PARALLEL=1`, un `Write-surface:` réécrit entre la fenêtre de 01-alpha et celle de 02-beta ne fait pas passer au scope-guard une écriture hors de la surface que 02-beta déclarait au début du run, et un `Status: resolved` posé sur un ticket jamais tenté ne le ferme pas en silence — témoin appairé compris (`../sondes/passe-28-11/o2-le-ticket-entre-deux-fenetres.bats`, O2t).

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
