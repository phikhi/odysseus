# Tri de [123] — le gate de valeur et `VISUAL_CMD` (09/12/2026)

Tri du ticket ouvert par l'unité 2 de la validation réelle (`../validation-reelle/README.md` § Unité 2).
`main` à `fabb7f9`. Rien n'a été édité sous `.claude/` ni `test/`.

## Ce que le code dit, lu au tri

- `playthrough__configured` (`.claude/lib/playthrough.sh:1238`) exige `RUN_CMD`, `VISUAL_CMD`,
  `VISUAL_REAL_ASSETS=1` et un `spec.md` lu. Il est appelé une fois, dans `playthrough_close` (l. 1032), **avant**
  toute commande et toute session : un refus ne dépense rien, mais il arrive après toutes les itérations.
- L'installeur dit autre chose à trois endroits : `init.sh:414` (commentaire de `init__forced_optional`),
  `init.sh:505` (question `RUN_CMD` : « *with RUN_CMD and VISUAL_CMD both empty* »), `init.sh:506` (question
  `VISUAL_CMD` : « *Same trade as above* »). Et `init.sh:507` fait de `VISUAL_REAL_ASSETS` une affirmation sur
  « *the two commands above* ».
- `.claude/ralph.config.sh.example` l. 438 : « *with the three keys below unset* ». Et l. 445-450 : « *A `RUN_CMD`
  that starts a server and never returns is the normal case* », puis `VISUAL_CMD` « *renders the visible surface* ».
- Le README (l. 67-79) donne un exemple non interactif avec `RUN_CMD= VISUAL_CMD= VISUAL_REAL_ASSETS=0`, qui installe
  un projet dont aucune feature ne fermera, sans rien en dire.
- `docs/frontiere-de-confiance.md:91` : « *`VISUAL_CMD` tourne sur des données et un build réels* ».
- **Ce que les tests tiennent** : `test/playthrough.bats:370` (`VISUAL_REAL_ASSETS=0` → rc 4, aucune session) et
  `:389` (les deux commandes vides → rc 4, la phrase les nomme). **Aucun test ne couvre `RUN_CMD` posé et
  `VISUAL_CMD` vide**, et aucune mutation de `test/mutate.sh` ne vise la clause `VISUAL_CMD`. Le harnais pose les
  deux commandes par défaut (`test/helpers/harness.bash:736-738`).
- Le refus de l'orthographe d'un no-op (`init.sh`, après les questions : `true`, `:`, `exit 0`, `/bin/true`,
  `/usr/bin/true`) ne vise que `TEST_CMD` (`test/install.bats:526`).
- `init_validate` (`init.sh:1041`) charge le pack **déposé** (libs + configuration écrite), rejoue les refus
  dérivés de `loop.sh`, puis dit « *every refusal `loop.sh` checks at startup passes* ». Une fonction publique de
  `playthrough.sh` y est donc appelable sans rien sourcer de plus.

## Q1 — les deux commandes tournent-elles ensemble ? Non.

`q1-visual-cmd-apres-run-cmd.sh` rejoue la séquence exacte de `playthrough_close`, c'est-à-dire deux
`playthrough__bounded` l'un après l'autre sous la même borne. `RUN_CMD` = un serveur HTTP python sur un port libre,
`VISUAL_CMD` = `curl` sur ce port, `GATE_TIMEOUT=3`.

    == RUN_CMD    rc=143 en 4s
    == VISUAL_CMD rc=7 en 0s
    curl: (7) Failed to connect to 127.0.0.1 port 61383 after 0 ms: Couldn't connect to server
    http 000
    == port 61383 fermé après les deux commandes

- `RUN_CMD` est arrêté à l'échéance, puis son groupe est balayé (`proc_sweep`). **Ensuite** seulement, `VISUAL_CMD`
  démarre et trouve le port fermé. Le cas que la configuration présente comme normal (un serveur, puis un rendu de ce
  serveur) **ne peut pas marcher**. Un `VISUAL_CMD` qui a besoin d'un serveur doit le lancer lui-même.
- **La transcription de `RUN_CMD` est vide** : python bufferise sa sortie standard hors terminal, et un TERM à
  l'échéance la perd. Ce n'est pas un défaut du pack. Mais un projet dont le `RUN_CMD` est un serveur peut remettre au
  juge une transcription vide sans le savoir (`python3 -u`, `PYTHONUNBUFFERED=1`, etc.).

**Piège de sonde** : une sonde qui source les libs et ouvre un canal doit d'abord appeler `gate_path_preflight` puis
`proc_channel_preflight`, comme `loop_preflight` le fait dans le pilote. Sans cela, `PROC_CHANNEL_LSOF` est vide et
**tout canal est refusé** (« *the lister that says who holds it (none was resolved for this run) answered nothing* »).
Le symptôme est rc 1 en 0 s, avec des transcriptions vides : on dirait une commande qui n'a pas tourné.

## Décisions de Philippe (09/12/2026, les quatre recommandées)

1. **`RUN_CMD` exigé, `VISUAL_CMD` facultatif.** `VISUAL_REAL_ASSETS` garde son nom et devient l'affirmation sur les
   commandes posées. Écartés :
   - « l'une des deux suffit » : deux cas à tenir, et un projet sans `RUN_CMD` n'a pas de parcours de bout en bout ;
   - « les deux exigées » : une CLI devrait inventer un `VISUAL_CMD`, ce qui revient au contournement `true`.
2. **L'ordre est documenté dans [123]**, et un test le tient. Écarté : faire tourner les deux commandes ensemble
   (ticket [125]), qui demanderait un signal « prêt » et de la concurrence dans le gate.
3. **L'installeur le dit, rc 0**, avec la fonction même du gate rendue publique. Écartés :
   - le refus, parce qu'installer d'abord et câbler ensuite doit rester possible ;
   - une ligne de plus au démarrage de `loop.sh`, hors du périmètre du ticket.
4. **Le refus de l'orthographe d'un no-op s'étend à `RUN_CMD` et à `VISUAL_CMD`**, avec une seule définition
   partagée avec `TEST_CMD`. `VISUAL_CMD` vide reste permis.
