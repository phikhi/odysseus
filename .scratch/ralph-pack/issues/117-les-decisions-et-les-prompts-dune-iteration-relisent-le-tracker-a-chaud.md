# 117 — Les décisions et les prompts d'une itération relisent le tracker à chaud

**What to build:** Que rien de ce qui décide d'une itération AFK, ni rien de ce qu'elle donne à lire à un modèle, ne lise le fichier du tracker : la valeur vient de l'épingle du run que [115] pose et tient vraie. Aujourd'hui, même une fois [115] livré, une itération lit à chaud le `Write-surface:` (le scope-guard, la disjonction de [13]), le `Status:` et le `Blocked by:` (la frontière), le `Failures:` (le numéro de tentative) et le corps entier (quatre prompts, dont l'AC sur lequel une lentille statue), **après** la restauration de [21] et quelques millisecondes avant de s'en servir.

**Blocked by:** 115

**Write-surface:** `.claude/loop.sh`, `.claude/lib/tracker.sh`, `.claude/lib/gate.sh`, `.claude/lib/concurrency.sh`, `.claude/lib/select.sh`, `.claude/lib/failures.sh`, `.claude/lib/lenses.sh`, `.claude/lib/retro.sh`, `test/canary.bats`, `test/gate.bats`, `test/concurrency.bats`, `test/failures.bats`, `test/lenses.bats`, `test/retro.bats`, `test/loop-happy-path.bats`, `test/helpers/harness.bash`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** ready-for-agent

Ouvert à la découpe de [115], le 28/11/2026, décision de Philippe (voir le premier commentaire). Les AC viennent du tri de [115] (28/11/2026) et sont déplacés ici tels qu'ils y étaient écrits, sauf ce que la découpe précise. Les mesures citées viennent de `../sondes/triage-115/` (Q1, sur `main` à `5ebe9ea`) et de `../sondes/passe-28-11/` (O2, O3, sur `main` à `52bb470`) ; un README est à côté de chacune. Aucune opération d'adaptateur neuve : si le livreur en trouve le besoin, c'est un écart à consigner.

- [ ] **Les décisions lisent l'épingle, jamais le fichier.**
  - **Le scope-guard** juge contre le `Write-surface:` épinglé (`gate_write_surface`), et la **disjonction** de [13] aussi (`concurrency_clashes`). Mesuré à `MAX_PARALLEL=1`, deux fois sur deux, `scope=green`, fichier hors surface replié, run `0`, aucun mot :
    - **Q1** : le survivant d'une session réécrit la surface de **son propre** ticket après la restauration de [21], avant la branche `scope`. [115] ne le ferme pas : sa remise est aux bornes d'une itération et aux écritures de la boucle, et Q1 tombe entre les deux ;
    - **O2** : le survivant de 01-alpha réécrit celle de 02-beta entre les deux fenêtres. Fermé par la remise de [115] tant que l'écriture précède sa comparaison ; ce ticket ferme la course qui reste (une écriture après la comparaison, avant la branche `scope`).

    Témoins Q1t et O2t : `scope=red`.
  - **La frontière.** Aucun ticket ne la quitte ni n'y entre sur un `Status:` ou un `Blocked by:` que l'épingle ne porte pas. Mesuré (**O3**) : un `Status: resolved` posé sur un ticket jamais tenté le ferme sans session ni reçu, run `0`, et la sortie ne le nomme jamais. [115] le remet à chaque passe avant que la frontière soit lue ; ce qui reste ici est l'écriture tombée entre cette comparaison et `select_frontier`. **À trancher par le livreur, avec sa raison** : intersecter la frontière de l'adaptateur avec l'épingle (alors un ticket que l'épingle dit éligible et que le fichier exclut est une divergence à remettre, sinon le run conclut sur une frontière vide qu'il n'a pas), ou la dériver de l'épingle seule (alors l'ordre « min-NN » est celui du backend, à ne pas réinventer).
  - **Le budget.** Le numéro de tentative vient du `Failures:` épinglé. Aujourd'hui `attempt` est lu dans le fichier (`loop.sh`, après la restauration). La décision d'escalade passe par `tracker_bump_failures`, une écriture de la boucle : [115] la compare à l'épingle avant d'écrire, donc un `Failures:` forgé est remis avant d'être incrémenté. Reste `attempt`.
  - **Le canari** « *a session cannot widen its own write-surface* » reçoit son survivant : Q1 en test de run réel, avec le témoin appairé du même run.
- [ ] **Un prompt est rendu d'une seule lecture, comparée à l'épingle.**
  - **Les quatre lecteurs du corps** : la livraison (`loop_session_prompt`), la re-découpe (`failures.sh`), la lentille (`lenses.sh` : l'AC sur lequel le juge statue, lu à chaud pendant le gate) et le rétro (`retro.sh`).
  - **La forme.** Chacun lit le ticket **une fois**, prend le `cksum` de ce qu'il a lu, le compare à l'épingle, et rend le prompt depuis ce même texte. C'est le « digest du lu » de [111] : aucune fenêtre entre le contrôle et le rendu.
  - **Sur divergence**, le texte n'est pas rendu. Le livreur tranche par lecteur : pas de session sur ce ticket cette nuit pour la livraison ; pour une lentille, une branche qui ne peut pas se porter garante, jamais un vert. La divergence est nommée et remise par le verbe de [115] (`tracker-drift <champ>`, valeurs citées).
  - **`Tags:`** (`lenses.sh`, le prédicat d'une lentille gatée) est lu à part et n'est pas un champ de l'épingle : il est couvert par le `cksum` du corps. Le livreur dit s'il le lit du texte comparé ou s'il le laisse, avec sa raison.
  - **Non mesuré au tri** (lu dans le code). Le test de run réel fait partie de l'AC : un survivant ajoute une marque au corps après la restauration, la marque n'atteint ni le prompt de la lentille ni celui de la livraison suivante, avec le témoin appairé.
- [ ] **Mesuré par des runs entiers**, à `MAX_PARALLEL=1` puis `2`, avec le témoin appairé du même run.
  - **Cas** : Q1, la course d'O2 et d'O3 que [115] laisse (une écriture après sa comparaison), la marque dans le corps (lentille, livraison).
  - **Gabarit** : `../sondes/triage-115/q1` (dater « après la restauration » par `ralph-gate.*`, la session n'écrit rien dans le tracker).
  - **Rouge sur le `main` d'après [115]** : chaque test rougit sur ce `main`, chacun pour sa raison.
- [ ] **Le tableau** (`docs/frontiere-de-confiance.md` ; ses lignes font plusieurs Ko, toujours `cut`/`fold`) :
  - l. 13 : « la surface du spawn » devient l'épingle du run ; Q1 (que [115] y aura écrit comme ouvert jusqu'ici) ;
  - l. 16 : la frontière lue sur l'épingle (la remise de [115] y est déjà) ;
  - l. 44/45 : la lentille statue sur un AC lu une fois et comparé ;
  - l. 60 : `Failures:`.
- [ ] **DoD** : une entrée de `test/mutate.sh` par garantie (chaque lecteur d'épingle muté vers le fichier : `gate_write_surface`, `concurrency_clashes`, la frontière, `attempt`, les quatre prompts ; la comparaison du lu retirée) ; `bash test/run.sh` et `bash test/mutate.sh` verts.

## Comments

- **Ouvert à la découpe de [115], le 28/11/2026, décision de Philippe** (« deux tickets », l'option recommandée ; file `115 → 117 → 116`). [115], entier, faisait environ deux fois [113] : neuf AC, vingt-cinq fichiers. La coupe passe entre **ce qu'est l'épingle et ce qui la tient vraie** (prise, écritures de la boucle comparées et relues, clé de [98], remise nommée, ids inconnus, distant, `HEAD`), qui reste dans [115], et **ce qui la lit** (quatre décisions, quatre prompts), qui est ici. La moitié lectrice ne tient pas sans l'autre : sans la clé de [98], la remise du pilote déferait le marquage qu'un fork vient d'écrire. D'où `Blocked by: 115`.

- **Hérité de [115]** (à relire dans son dernier commentaire au moment de livrer) :
  - **l'accès à l'épingle** est public dans `tracker.sh`, sous le nom que [115] aura choisi. Les lecteurs d'ici l'appellent, aucun ne lit sa variable ;
  - **la remise** et son nom (`tracker_snapshot_restore`, `tracker-drift <champ>` au journal, une ligne au `run.log` avec les deux valeurs) : un lecteur de prompt qui voit une divergence passe par le même verbe, il n'en écrit pas un second ;
  - **un ticket en vol** n'est comparé que par sa propre itération, et un id que l'épingle ne porte pas va en quarantaine après les réponses en vol : un lecteur d'ici qui rencontre l'un ou l'autre ne décide pas autrement ;
  - **la ligne l. 13 du tableau** porte, de [115], « Q1 ouvert jusqu'à [117] » : la refermer ici.

  **Précisé à la livraison de [115], le 30/11/2026** (son dernier commentaire en entier).
  - **Les noms.** L'épingle est lue par :
    - `tracker_pin_field ID CHAMP` (`Status`, `Escalation`, `Failures`, `Blocked by`, `Write-surface` ; non-zéro quand rien ne l'a épinglé, à ne jamais lire comme un champ vide) ;
    - `tracker_pin_line ID` (la ligne d'état `status<TAB>escalation<TAB>failures<TAB>blocked<TAB>surface<TAB>digest<TAB>id`) ;
    - `tracker_pin_ids` et `tracker_pin_posed`.

    La remise est `tracker_pin_hold ID…` : elle compare, remet depuis l'instantané épinglé par `tracker_snapshot_restore` et nomme dans `TRACKER_PIN_SAID`, sous la forme `id<TAB>tracker-drift <champ><TAB>phrase`. Dans une itération, ces lignes partent par `loop__drift_take "$TRACKER_PIN_SAID"` à la fin. Dans le pilote, elles partent par `loop__pin_said`. Les deux valeurs sont dans la phrase (sortie du run), le champ seul est au journal (`action=`).
  - **Un crochet par écriture.** Toute écriture de la boucle est entre `tracker_pin_hold` et `tracker_pin_follow`, dans le shell qui persiste, jamais dans un `$( )`. Sinon le dispatcher la dit (`no bracket held`), et `run_loop` rougit dans toute la suite. Un lecteur d'ici qui remet ne crée pas de crochet de plus : il appelle `tracker_pin_hold`.
  - **La frontière lit déjà l'épingle pour l'appartenance** : `loop__next_ticket` saute un candidat que l'épingle ne porte pas. Il reste ici le statut et `Blocked by:`, et la course d'une écriture tombée entre la comparaison de la passe et `select_frontier`.
  - **La course mesurée sur [115], qui est à ce ticket.** `sondes/passe-28-11/o2` **tel quel** est un survivant réactif : il réécrit toutes les 5 ms dès que sa forge disparaît. Rejoué sur la branche de [115], il gagne malgré les remises, nommées (quatre `tracker-drift` au journal) :
    - O3 : 02-beta sort de la frontière ;
    - O2 : la relecture qui suit le claim **épingle `*`**, donc un scope-guard qui lirait l'épingle lirait encore la forge.

    Deux sorties à trancher ici, avec la raison :
    - la relecture (`tracker_pin_follow`) n'adopte pas un champ qu'aucune écriture de la boucle ne touche (`Write-surface`) ;
    - ou une décision lit la valeur épinglée à la prise ou à la création.

    Ce gabarit est l'instrument de tes tests de run réel.
  - **Le digest de l'épingle est `cksum`** (affine, forgeable) : une décision lit les **champs** épinglés, jamais l'égalité de digest seule. Pour les prompts, le « digest du lu » compare un `cksum` : écrire au tableau ce que ça laisse.
  - **Les lignes du tableau** citées ici (l. 13, 16, 44/45, 60) n'ont pas bougé. La ligne neuve de [115] est la l. 97 (« Ce que la boucle écrit dans le tracker, et ce qu'un autre process y écrit pendant ce temps »).

- **Pour [116]** (ordre `115 → 117 → 116`) : la forme du « digest du lu » posée ici pour les quatre prompts est celle dont [116] aura besoin pour la sortie d'une branche relue par le brief, le rétro et le reçu. L'écrire dans [116] à la livraison.
