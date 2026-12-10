# 127 — La réinstallation valide la config gardée sous des réponses qu'elle ignore

**What to build:** Qu'une réinstallation du pack (le chemin de mise à jour : « *a project installing a newer checkout* », `init.sh`) dise à l'opérateur ce que **le run lira**, c'est-à-dire la configuration qu'elle garde. Aujourd'hui, elle décrit les réponses qu'on lui a tapées et qu'elle n'écrit nulle part. Et qu'elle n'exige pas, en non interactif, des valeurs qu'elle va ignorer.

**Le défaut.**
- `init.sh` garde `.claude/ralph.config.sh` (« *kept the existing .claude/ralph.config.sh — never overwritten* »).
- En non interactif, il exige pourtant que chaque valeur forcée soit **retapée** sur la ligne de commande. Sans elles : rc 3 (« *not a terminal, so these values cannot be confirmed by a human and must be spelt on the command line* »).
- Ces réponses sont dans l'**environnement** de l'installeur. La config déposée lit ses clés en `${CLÉ:-défaut}`. Donc tout ce que l'installeur évalue après avoir sourcé la config voit **les réponses, pas la config**. C'est le cas de `init_validate`, donc de la phrase de [123] (`playthrough_closable`).
- Le reste vient des réponses directement (`init__effective`) : les notes de fin, le répertoire du tracker provisionné.

**Mesuré le 10/12/2026** (`../sondes/passe-10-12/q2-la-reinstallation.sh`, vrai installeur, projet jetable, `main` à `d42e7db`) :

| Cas | Ce que dit l'installeur | Ce que lit un run lancé ensuite |
|---|---|---|
| **R1** : installé avec `RUN_CMD` vide (la phrase de [123] est dite), réinstallé en tapant un `RUN_CMD` | rc 0, **aucune** phrase « *no feature can be closed* » | `RUN_CMD=[]` → rc 4 après le dernier ticket : **le défaut de [123], rouvert par la mise à jour** |
| **R2** : installé avec `FEATURE=demo`, réinstallé en tapant `FEATURE=autre` | « *provisioned .scratch/autre/issues* », « *Issues and specs are markdown under `.scratch/autre/`* » | `FEATURE=[demo]` : les tickets écrits sous `.scratch/autre/` ne seront jamais lus. Les deux répertoires sont sur le disque |
| **R0** : réinstallé sans réponse | rc 3 : les **dix** valeurs forcées (`FEATURE` … `WORKTREE_PROVISION`), pour une config qu'il ne touchera pas | — |

Le même écart a été vu sur le vrai projet de l'unité 2, en réinstallant le pack livré pour la passe. L'installeur a dit « *USAGE_TOKEN_CMD is empty, so the proactive half of the usage budget is not wired* » alors que la config gardée le pose.

**Ce qui l'a laissé passer.** [123] a écrit « `init_validate` l'appelle sur la config déposée ». C'est vrai à la première installation, où la config **est** les réponses. Aucune sonde n'a réinstallé : `livraison-123/s1` installe quatre projets neufs. La suite réinstalle une fois, avec **les mêmes** réponses (`test/install.bats:181`, « *installing twice leaves one block, one config and one set of markers* »), donc la config gardée et les réponses disent la même chose.

**Blocked by:** None

**Write-surface:** à fixer au tri. Pressentie : `init.sh`, `test/install.bats`, `test/mutate.sh`, `README.md` (le paragraphe de mise à jour, s'il y en a un)

**Status:** needs-triage

- [ ] À écrire au tri. Ce que la mesure exige déjà :
  - R1 : l'avertissement de [123] est dit quand la config **gardée** ne peut clore aucune feature, quoi qu'on ait tapé ;
  - R2 : l'installeur ne provisionne ni n'annonce un tracker que la config gardée ne nomme pas ;
  - un test de réinstallation dont les réponses **diffèrent** de la config gardée.

## Comments

- **Ouvert par la passe transversale du 10/12/2026** (`../passe-transversale-10-12.md` §2).
- **À trancher au tri.**
  - **Valider la config gardée dans un environnement vidé de ses réponses** (`env -u` de chaque clé du `.example` avant de la sourcer), comme le run la lira. Ou dire les deux quand ils diffèrent : « *you answered X, the kept config says Y, a run reads Y* ».
  - **R0** : une réinstallation non interactive doit-elle encore exiger les valeurs forcées ? Elles ne servent qu'à une config qu'elle n'écrit pas. Mais une config gardée peut manquer d'une clé que le pack a ajoutée depuis : c'est le cas où une réponse servirait.
  - **Les clés nouvelles.** Une config gardée d'une version plus ancienne n'a pas les clés ajoutées depuis, et elle prend leurs défauts du `.example`. À recenser au tri : ce que la mise à jour dit de ces clés.
