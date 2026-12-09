# 123 — Le gate de valeur exige un `VISUAL_CMD` que l'installeur dit facultatif

**What to build:** Que l'installeur, l'exemple de configuration et le gate de valeur terminal disent **la même règle**, et qu'un projet sans surface visuelle (une CLI, une bibliothèque, un service) sache **à l'installation** si une nuit pourra clore sa feature, plutôt qu'après avoir payé toutes ses sessions.

Aujourd'hui `playthrough__configured` (`.claude/lib/playthrough.sh`) exige `RUN_CMD` **et** `VISUAL_CMD` **et** `VISUAL_REAL_ASSETS=1` **et** `spec.md`. L'installeur dit autre chose :
- `init.sh:505` : « *with RUN_CMD and VISUAL_CMD **both** empty the value gate refuses* » ;
- `init.sh:506`, pour `VISUAL_CMD` : « *Same trade as above* » ;
- `init.sh:414`, en commentaire : « *with both empty the terminal value gate refuses* » ;
- `.claude/ralph.config.sh.example` : « *with the three keys below unset, a feature cannot be closed at all* ».

Mesuré au run réel du 09/12/2026 (unité 2, `../sondes/validation-reelle/README.md`). Avec `RUN_CMD` posé, `VISUAL_CMD` vide et `VISUAL_REAL_ASSETS=1`, l'installeur a dit « *every refusal `loop.sh` checks at startup passes on this project* ». Le run a ensuite livré les trois tickets, tous gates verts, lentilles comprises. Puis « *VISUAL_CMD is missing* », un ticket `04-playthrough-gap-…` `ready-for-human`, et **rc 4**. Le playthrough n'a lancé aucune session.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `init.sh`, `.claude/lib/playthrough.sh`, `.claude/ralph.config.sh.example`, `test/install.bats`, `test/playthrough.bats`, `test/mutate.sh`, `README.md`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - la prose de l'installeur, de l'exemple et le gate disent la même règle, et un test la lit **dans le gate** plutôt que dans une phrase retapée ;
  - une configuration qui ne peut pas clore une feature est dite **à l'installation**, comme les refus de `loop_preflight` le sont déjà (`--print-refusals`, dérivé), et pas découverte au bout de la nuit.

## Comments

- **Ouvert par l'unité 2 de la validation réelle** (09/12/2026). Projet jetable `~/Sites/ralph-u2-jetable`, une CLI Python, trois tickets, `claude` 2.1.336, pack à `9d00698`. Le document du playthrough (`docs/playthroughs/convertisseur.md` du projet jetable) porte `**Verdict:** refused` et deux transcripts vides (« *exit -* ») : `RUN_CMD` n'a pas tourné non plus.

- **Le contournement naturel est celui que le pack combat.** Un opérateur dont le projet n'a rien à « rendre » et qui veut voir sa feature close écrira `VISUAL_CMD=true`, ou une commande qui n'affiche rien. L'installeur refuse l'orthographe d'un no-op pour `TEST_CMD` (`true`, `:`, `exit 0`…) et pas pour `VISUAL_CMD`. C'est le « vert sans rien prouver » que la confirmation forcée existe pour arrêter.

- **À trancher au tri.**
  - La règle elle-même : les deux commandes exigées (et alors corriger la prose, et faire dire à l'installeur qu'une feature sans `VISUAL_CMD` ne fermera jamais) ? Ou bien l'une des deux suffit (et alors le playthrough doit savoir rejouer un parcours avec `RUN_CMD` seul, ce qui est le cas d'une CLI) ?
  - Que vaut `VISUAL_REAL_ASSETS=1` quand `VISUAL_CMD` est vide ? Le texte en fait une déclaration sur « *the two commands above* ».
  - L'installeur doit-il rejouer `playthrough__configured` sur la configuration qu'il vient d'écrire, comme il rejoue les refus de démarrage ? Ce n'est pas un refus de démarrage (le run tourne et livre), mais c'est une issue connue d'avance.
