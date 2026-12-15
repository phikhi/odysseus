# Sondes de la livraison de [126] (14/12/2026)

Branche `126-la-passe-du-pilote-lineaire`, code du commit `71921a6` ; `main` à
`a914b22` dans un worktree détaché du scratchpad (code identique à `d58f6e7`, celui
du tri). Des **instruments**, pas des tests : hors de `test/`, jamais comptés par
les deux gates. Toutes **chronométrées**, lancées **une à une en série**, rien
d'autre du pack ne tournant (charge de la machine 4,4–5,7 sur 12 cœurs pendant les
mesures, plus haute qu'au tri : les rapports comptent, pas les secondes), locale de
l'opérateur `fr_FR.UTF-8`, `TMPDIR` du scratchpad.

    bash .scratch/ralph-pack/sondes/passe-10-12/q1-le-cout-dune-passe-du-pilote.sh 25 50 125 250
    bash .scratch/ralph-pack/sondes/livraison-126/q1-une-passe-et-un-crochet-complet.sh 25 50 125 250
    bash .scratch/ralph-pack/sondes/triage-126/q2-une-ligne-longue-dans-le-tracker.sh 10 0 100000 1000000
    bash .scratch/ralph-pack/sondes/livraison-126/q2-ce-que-la-ligne-longue-coute-encore.sh 10000 30000 100000

`q1` de la livraison est une **copie** de `passe-10-12/q1` (jamais éditée pendant
qu'elle tourne), étendue à un crochet **complet** — tenue, une écriture
(`tracker_bump_failures`), relecture — et au `cksum` de la frontière, pour montrer
que la branche et `main` choisissent les mêmes tickets.

**Piège** : une sonde bornée par `perl -e 'alarm shift; exec @ARGV' N` tue son shell,
pas le sous-shell `( … )` où elle mesure. Celle de 1 Mo sur `main` a laissé un
orphelin à 99 % de CPU, adopté par `launchd` ; tué à la main avant les gates.

## q1 — une passe et un crochet, branche contre `main`

| N | épingle (br / main) | prise | comparaison br / main | frontière br / main | crochet complet br / main | **passe br / main** |
|---|---|---|---|---|---|---|
| 25 | 8,1 / 7,9 Ko | 1,53 / 1,49 s | 1,48 / 2,01 s | 0,42 / 0,50 s | 0,34 / 0,46 s | **1,90 / 2,51 s** |
| 50 | 16,8 / 16,4 Ko | 3,01 / 2,94 s | 2,96 / 6,77 s | 0,84 / 1,25 s | 0,44 / 0,81 s | **3,80 / 8,02 s** |
| 125 | 38 / 37 Ko | 7,59 / 7,29 s | 7,44 / 53,6 s | 2,08 / 5,50 s | 0,79 / 2,53 s | **9,52 / 59,1 s** |
| 250 | 77 / 75 Ko | 14,8 / 14,6 s | 15,3 / 369 s | 4,28 / 24,5 s | 1,41 / 7,96 s | **19,6 / 393 s** |

- **Mêmes frontières** : 15, 30, 89 et 178 tickets, `cksum` identiques à chaque N
  (3992444730, 2456087434, 1354098581, 880360134). Aucune phrase de dérive des
  deux côtés (`said=0`).
- **Attendus du ticket, tenus** : comparaison(125) / prise(125) = **0,98** (≤ 1,5) ;
  passe(250) / passe(125) = **2,06** (≤ 2,5 ; `main` : ×6,7) ; crochet complet
  (250) / (125) = **1,78** (≤ 2,5 ; `main` : ×3,1).
- La comparaison coûte maintenant la prise : une lecture de chaque ticket, le
  plancher. Ce qui reste au-dessus de la prise est la lecture elle-même (six
  `$( )` par ticket dans `tracker__state_values`), linéaire.
- La copie d'origine (`passe-10-12/q1`) rejouée sur la branche : 1,88 / 3,79 /
  9,58 / 19,59 s par passe, les mêmes.

## q2 du tri — un ticket sur dix à `Write-surface:` de L octets

| L | branche : prise / comparaison / frontière / tenue / **passe** | `main` : **passe** |
|---|---|---|
| 0 | 0,65 / 0,58 / 0,20 / 0,10 / **0,78 s** | **0,84 s** |
| 100 000 | 0,73 / 0,67 / 0,22 / 0,12 / **0,89 s** | **212,5 s** (prise 8,25, comparaison 178, frontière 34, tenue 17,1) |
| 1 000 000 | 1,44 / 1,45 / 0,43 / 0,27 / **1,88 s** | **pas revenu en 300 s** (rc 142) |

- passe(100 000) / passe(0) = **1,14** (≤ 3). Un mégaoctet : **1,9 s** la passe. La
  surface épinglée fait exactement L octets (rien de tronqué).

## q2 de la livraison — ce qu'une ligne longue coûte encore hors de l'épingle

La question que le tri a laissée à la prochaine passe (« *laquelle des 31 `#*$'\t'`
et des 20 `//` porte sur une valeur qu'une session écrit ?* »), posée à deux d'entre
elles, sur une `Write-surface:` de L octets :

| L | (a) `retro_escape` d'une ligne d'épingle rendue | (b) lecture d'une ligne d'état par la vidange |
|---|---|---|
| 10 000 | 0,11 s | 0,09 s |
| 30 000 | 0,87 s | 0,70 s |
| 100 000 | **9,42 s** | **7,52 s** |

Le carré de L dans les deux cas (×8 puis ×11 quand L triple puis fait ×3,3) : un
mégaoctet ferait ~15 min et ~12 min.

- **(a)** `retro_escape` (`retro.sh`) échappe la réponse d'une itération par quatre
  `//`, dont un sur la tabulation : sept par ligne d'épingle, et bash 3.2 paie chaque
  occurrence d'une substitution par le carré de la valeur. Une itération rend la
  ligne de **chaque ticket qu'elle a écrit ou créé** — un ticket qu'une session crée
  est mis en quarantaine par l'itération, donc il en est. Une session qui crée un
  ticket à `Write-surface:` d'1 Mo tient la fin de son itération ~15 min, à chaque
  itération qui l'écrit.
- **(b)** `router_protect_tracker` (`router.sh`) lit chaque ligne d'état de la
  vidange par `${rest#*$tab}`, et le cinquième pas enjambe la surface. Le séparateur
  y est `$tab`, et c'est pourquoi le décompte du tri (`#*$'\t'`) ne l'a pas vu ; le
  recensement de [126] le voit (un séparateur tenu par une variable compte), et la
  table le nomme. La vidange relit chaque ticket après chaque session routée.

Les deux sont hors de la write-surface de [126] : trouvailles, écrites au ticket.
