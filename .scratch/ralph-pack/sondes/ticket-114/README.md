# Sondes de la livraison de [114] (26/11/2026)

Le rendu des cinq prompts sans heredoc. Lancer chaque `.bats` **seul**, `bash test/run.sh <sonde> </dev/null`, et jamais pendant un gate : `heredoc_spy` lit et réécrit les heredocs de **tout** process de l'utilisateur (voir Q2, incident).

## Q1 — ce que le run fait encore en heredoc (`q1-ce-que-le-run-fait-encore-en-heredoc.bats`)

L'espion reçoit un seul marqueur témoin, `+` (vide après le `+`) : il note tout heredoc qu'il lit, sans rien réécrire. On imprime la première ligne de chacun.

| Cas | `main` (`d8c43cf`) | branche |
|---|---|---|
| Q1a — run du test de [108] (session scriptée, chemin gardé) | 17 ouverts ; lus : le prompt de la livraison, la règle du write-surface, et le heredoc où `run` de microbats range la sortie du run (`lines`) | 15 ouverts ; **aucun heredoc du run lu** |
| Q1b — run entier (livraison, deux lentilles, rétro, gate de valeur) | 31 ouverts ; lus : les prompts de la livraison, des deux lentilles (et leur « How to answer »), du rétro, du gate de valeur (et « The user flow »), une règle, la rubrique Standards, le bloc des capacités ; et les 5 flux du faux `claude` | 20 ouverts ; lus : **les 5 flux du faux `claude` seulement** (+ le heredoc de `run` de microbats) |

Ce qui en découle :

- `spy.seen` ne prouve plus rien : il compte tout fichier `sh-thd-*` ouvert par n'importe quel process de l'utilisateur, et le run AFK ne fait plus aucun heredoc du pack. Le témoin appairé de l'AC (« l'espion a vu d'autres heredocs du même run ») est devenu un heredoc **du run lui-même** : le flux du faux `claude` (qui l'écrit par `cat <<EOF`), ou vingt heredocs témoins faits par une session scriptée (`script_claude_heredoc_witness`). L'espion les note sous un marqueur `+…` sans les réécrire.
- Le test de [108] (`gate.bats`, « rewrites every heredoc it finds ») disait « it found the heredocs this run still makes — the prose » : faux depuis [114], son témoin est passé aux heredocs de sa session.
- Sur `main`, l'espion **manque** des heredocs courts (la rubrique Spec, les règles de langue et du tracker, trois blocs du gate de valeur) : une mutation qui vise le test de l'espion remet un heredoc dont le corps porte une substitution (`$(tracker_read_ticket …)`), qui le garde vivant assez longtemps ; le recensement de `gate.bats` reste le témoin déterministe.

## Q2 — le rendu à l'octet (`q2-le-rendu-a-l-octet.sh`)

`bash q2-le-rendu-a-l-octet.sh RACINE SORTIE` sur un worktree de `main` puis sur la branche, puis `diff -r`. Les sources inlinées sont bouchonnées, le rendu ne l'est pas ; 162 cas (langue, gate de langue, trois backends, chemin des tickets absent, index et brief, cinq lentilles et une inconnue avec et sans références, diff coupé, ticket illisible du rétro, gate de valeur avec et sans `FEATURE`). **Identiques** (mesuré deux fois).

**Incident, et c'est une mesure de plus** : la deuxième comparaison a été lancée pendant que `mutate.sh` faisait tourner les tests de l'espion. Le rendu de `main` est sorti **en `x`**, ligne pour ligne, sur les cas de la livraison (le prompt, les règles, le brief) : l'espion d'un test lancé par un autre process a lu et réécrit les heredocs de ce rendu-là. Le rendu de la branche, lancé juste après sous le même espion, est sorti intact. C'est la faille que [114] ferme, observée hors de tout harnais de test. Et l'inverse coûte : les heredocs de ce rendu ont pu faire rougir un test de l'espion **pour la mauvaise raison** (un faux `ok` de mutation) ; les entrées concernées ont été rejouées seules.
