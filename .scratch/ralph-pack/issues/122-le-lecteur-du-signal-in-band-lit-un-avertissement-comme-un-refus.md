# 122 — Le lecteur du signal in-band lit un avertissement comme un refus

**What to build:** Que le pack lise le `status` du `rate_limit_event` d'une session dans sa forme réelle. Le binaire `claude` 2.1.336 énumère `allowed`, `allowed_warning` (« *once past a warning threshold* ») et `rejected` (« *at or past its limit* »). `budget_refused` lit tout ce qui n'est pas exactement `allowed` comme un refus, « *including a status this pack has never seen* ». Un avertissement, émis pendant que la session tourne normalement, est donc traité comme un mur.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `.claude/lib/budget.sh`, `.claude/lib/scheduler.sh`, `test/budget.bats`, `test/lenses.bats`, `test/scheduler.bats`, `test/contract-claude.bats`, `test/helpers/claude-contract.bash`, `test/mutate.sh`, `docs/frontiere-de-confiance.md`

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - une session dont le flux porte `allowed_warning` et qui échoue pour de vrai est facturée comme un échec, pas classée `budget-pause` ;
  - sans jeton d'endpoint (la config livrée), un `allowed_warning` ne met pas le run en pause et ne l'arrête pas ;
  - un `rejected` garde tout ce que le refus déclenche aujourd'hui ;
  - le faux de la suite écrit les valeurs réelles. Aujourd'hui `script_refused_session` écrit `blocked`, une valeur qui n'existe pas.

## Comments

- **Ouvert par le tri de [119]** (08/12/2026, `../sondes/triage-119/README.md`, Q2 point 4 et « Trouvaille »), sur décision de Philippe : un ticket à part plutôt qu'un AC de plus dans [119]. C'est un autre lecteur (`budget_stream_posture`, `budget_refused`) et une autre source, à tenir par sa propre capture.

- **Ce qui est mesuré.** Les chaînes du schéma dans le binaire (`q2-le-schema-du-client.sh`) :
  - `status: ["allowed","allowed_warning","rejected"]` ;
  - « *allowed_warning once past a warning threshold, rejected at or past its limit. A rejected window alone does not mean requests are refused; the top-level status says whether they are* » ;
  - `rateLimitType: ["five_hour","seven_day","seven_day_opus","seven_day_sonnet","seven_day_overage_included","overage"]` ;
  - un objet `unifiedWindows` (« *@internal* ») qui porte un `status` **par fenêtre**.

- **Ce qui est lu dans le code, pas rejoué** (`loop.sh` vers 1457-1484 et 2756-2790, `budget.sh`) :
  - **un échec réel requalifié.** `failed` ou `nothing-delivered` avec une posture `allowed_warning` devient `budget-pause` : ticket rendu, aucun retry consommé, et la boucle le relance jusqu'à `STERILE_K` ;
  - **une pause ou un arrêt sans jeton.** Dans `budget_check`, un refus force la relecture de l'endpoint. Sans jeton (`USAGE_TOKEN_CMD` vide, la valeur livrée), l'endpoint ne répond pas, et le refus du flux bloque : pause jusqu'à `resetsAt` sur `five_hour`, arrêt `6` et successeur sur `seven_day`. Bien avant `THRESH_*`, au premier seuil d'alerte du serveur ;
  - **les lentilles.** `lenses__refused_posture` lit la même posture : une lentille muette sous `allowed_warning` passe pour « *refused for quota* ».

- **À mesurer au tri.**
  - **La capture.** Aucun flux réel gardé de l'unité 1. Il faut en refaire une : une session `haiku`, `RALPH_KEEP_TMP=1`, `env -u CLAUDECODE …`. Regarder si `unifiedWindows` est émis dans le flux `stream-json`.
  - **Quel `status` le pack lit.** `budget__field` fait `sed 's/.*"status":…/'`, et `.*` est gourmand : il lit le **dernier** `"status":` de la ligne. Si `unifiedWindows` est émis après le `status` du haut, le pack lit le statut d'une fenêtre, et le binaire dit que ce n'est pas celui qui décide.
  - **Les noms de fenêtre.** `scheduler__ceilings` ne connaît ni `seven_day_sonnet`, ni `seven_day_overage_included`, ni `overage`. Un mur in-band qui les nomme ne peut pas armer de successeur (« *not a window this pack knows how to price* »).
  - **Le contrat.** `test/contract-claude.bats` compare les types d'évènement, pas les valeurs de `status`. Faut-il qu'il les tienne ?

- **À trancher au tri.**
  - `allowed_warning` = autorisé ? Le sens prudent de `budget_refused` (« *anything that is not allowed* ») devient alors une liste : `allowed`, `allowed_warning`, et le reste refusé.
  - Un avertissement doit-il ralentir le run ? `RALPH_BUDGET_HEADROOM` de [13] existe pour ça, mais il ne lit que l'endpoint.
  - L'ordre par rapport à [119] : la livraison de [119] laisse ce lecteur tel quel.

- **Ce que [119] laisse à ce ticket** (livraison du 08/12/2026).
  - **Ce lecteur est inchangé**, comme le tri le prévoyait. Le faux in-band (`script_refused_session`, `lens_refused`, `claude_rate_limit`) écrit toujours `blocked`.
  - **L'endpoint, lui, est lu dans sa forme réelle** : `utilization` en pourcentage, `resets_at` ISO, et une garde par modèle sur les lignes `weekly_scoped` de `limits[]`. Avec un jeton, un refus in-band qui force la relecture tombe donc sur une réponse lisible, et c'est elle qui décide. Le cas sans jeton (la config livrée) reste celui que ce ticket décrit.
  - **`scheduler__ceilings` connaît désormais `weekly_scoped`** (604800 s), le nom de fenêtre que `budget_check` pose quand une ligne par modèle bloque. Mais aucun `rateLimitType` in-band ne s'appelle ainsi. **Quel `rateLimitType` le flux émet-il au mur d'une limite par modèle (Fable) ?** `seven_day_opus` ? `seven_day_sonnet` ? autre chose ? La capture du tri doit le chercher : si c'est un nom absent de la table, le run s'arrête sans successeur.
  - **Le faux de l'endpoint a une source** : `test/fixtures/usage-endpoint.json` et `usage_payload` (harnais), tenus clé pour clé par « *the fake speaks the shape the endpoint answered* ». Le faux in-band de ce ticket devrait être tenu de la même façon par sa propre capture.

- **L'unité 2 de la validation réelle ne l'a pas exercé** (09/12/2026). Le run avait un jeton (`USAGE_TOKEN_CMD`, commande trousseau), et la fenêtre 5 h était à 6 % au départ, 8 % à l'arrivée : aucun `allowed_warning` attendu. Les transcripts que le binaire garde (`~/.claude/projects/<slug du worktree>/`) **ne portent pas** le `rate_limit_event` : la capture que ce ticket demande reste à faire sur un flux `stream-json`, pas dans les transcripts.
