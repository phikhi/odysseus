# Sondes du tri de [126] (14/12/2026)

Sur `main` à `d58f6e7` (merge de [127]), branche `tri-126`. Des **instruments**,
pas des tests : hors de `test/`, jamais comptés par les deux gates. Rien n'a été
édité sous `.claude/` ni `test/`. Toutes **chronométrées** : chacune lancée SEULE,
machine au repos (load ~2–3 sur 12 cœurs), locale de l'opérateur `fr_FR.UTF-8`,
`TMPDIR` du scratchpad.

    bash .scratch/ralph-pack/sondes/passe-10-12/q1-le-cout-dune-passe-du-pilote.sh 25 50 125 250
    bash .scratch/ralph-pack/sondes/triage-126/q1-les-formes-de-la-recherche.sh
    bash .scratch/ralph-pack/sondes/triage-126/q2-une-ligne-longue-dans-le-tracker.sh 10 0 30000 100000
    bash .scratch/ralph-pack/sondes/triage-126/q3-un-champ-sans-expansion.sh
    bash .scratch/ralph-pack/sondes/triage-126/q4-la-decoupe-lineaire.sh
    bash .scratch/ralph-pack/sondes/triage-126/q5-laplatissement.sh

Durées : `passe-10-12/q1` ~8 min ; `q1` ~1 min ; `q2` ~5 min ; `q3` ne finit pas
au-delà de 100 Ko (c'est sa mesure : le borner par `perl -e 'alarm shift; exec @ARGV' 300 …`) ;
`q4` ~10 s ; `q5` ~1 min.

## passe-10-12/q1 rejouée sur `d58f6e7` — le défaut est intact

| N | épingle | prise | comparaison | frontière | un crochet (hold) | **passe** |
|---|---|---|---|---|---|---|
| 25 | 7,9 Ko | 1,29 s | 1,79 s | 0,43 s | 0,17 s | **2,22 s** |
| 50 | 16,4 Ko | 2,51 s | 6,29 s | 1,11 s | 0,31 s | **7,40 s** |
| 125 | 37 Ko | 6,47 s | 52,3 s | 4,94 s | 0,95 s | **57,3 s** |
| 250 | 75 Ko | 12,6 s | 363 s | 23,6 s | 2,85 s | **387 s** |

Mêmes chiffres qu'à la passe (59 s / 402 s). La **prise** (une lecture de chaque
ticket, sans recherche) est linéaire : ×1,95 de 125 à 250. C'est le plancher d'une
comparaison, qui relit chaque ticket : tout ce qui dépasse la prise est la marche.

## q1 — les formes de la recherche

Une recherche du **dernier** id dans une épingle synthétique (lignes de ~190 o de la
forme d'une vraie : clé + sept champs, l'id en dernier), chaque forme dans un `$( )`
comme les appelants d'aujourd'hui.

| N | épingle | W (marche d'aujourd'hui) | P (une expansion par motif) | S (découpe locale + `case`) | S1 (découpe + toutes les lignes) |
|---|---|---|---|---|---|
| 125 | 23 Ko | 0,288 s | 0,122 s | 0,015 s | 0,014 s |
| 250 | 46 Ko | 1,062 s | 0,432 s | 0,019 s | 0,019 s |
| 500 | 93 Ko | 4,095 s | 1,659 s | 0,029 s | 0,031 s |

Les trois formes rendent la même ligne. **P est quadratique aussi** (×3,5 à ×3,8 par
doublement) : sur bash 3.2, `${x%%motif*}` essaie chaque position et le coût de
chaque essai grandit avec la chaîne. La piste « *une seule expansion par motif sur
l'id* » du ticket est donc écartée par la mesure. S est linéaire (le gros de ses
15 ms est le fork du `$( )`).

**Une ligne longue** (dix tickets, le 5ᵉ avec un `Write-surface:` de L octets, un
seul mot, ni tabulation ni saut de ligne ; recherche du 10ᵉ, qui la traverse) :

| L | W (traverse la ligne) | S | `tracker__pin_fields` sur cette ligne |
|---|---|---|---|
| 10 000 | 0,25 s | 0,011 s | 0,16 s |
| 30 000 | 1,63 s | 0,015 s | 0,92 s |
| 100 000 | **16,9 s** | 0,029 s | **9,4 s** |

Quadratique dans la longueur de la ligne : chaque `${id#*$'\t'}` et chaque
`${rest%%$'\t'*}` qui doit enjamber le champ long coûte le carré de ce qu'il enjambe.

## q2 — une ligne longue, sur les vraies fonctions → [126] élargi

Dix tickets copiés du tracker d'odysseus, tous `ready-for-agent` ; le ticket 001
reçoit un `Write-surface:` de L octets. Mêmes mesures que `passe-10-12/q1`.

| L | surface épinglée | épingle | prise | comparaison | frontière | un crochet | **passe** |
|---|---|---|---|---|---|---|---|
| 0 | 174 o | 2,5 Ko | 0,57 s | 0,56 s | 0,17 s | 0,10 s | **0,73 s** |
| 30 000 | 30 000 o | 32 Ko | 1,26 s | 16,9 s | 3,29 s | 1,65 s | **20,2 s** |
| 100 000 | 100 000 o | 102 Ko | 8,14 s | 177,5 s | 34,0 s | 17,1 s | **211,6 s** |

**Un** ticket sur dix suffit : ×290 sur la passe, ×170 sur un crochet. Au carré de
L, 1 Mo ferait ×100 de plus (des heures par passe).

**Qui peut écrire cette ligne.** Une session, dans sa fenêtre, sur un ticket
qu'elle **crée** : `failures_quarantine_appeared` le renumérote, l'escalade et dit
« *The body is exactly as it was written* » — il reste dans le tracker, et chaque
run suivant l'épingle. Un process laissé entre deux fenêtres aussi (la remise le
rend, mais chaque passe qui le compare paie `tracker__pin_fields` sur la forge).

## q3 — extraire un champ sans expansion

La piste écrite d'abord (« *tabulations → séparateur non blanc par `//`, puis une
découpe IFS* ») est **fausse** : 7,5 s à 100 Ko, 1 Mo sans réponse en 300 s. `q4` sépare les deux
opérations :

| L | `${line//$'\t'/$'\037'}` | découpe IFS sur `\037` | découpe IFS sur `\t`, aucun champ vide | `${f#=}` | `case … *$'\t'"$id")` | `[ "$a" = "$a" ]` |
|---|---|---|---|---|---|---|
| 100 Ko | **7,5 s** | 0,010 s | 0,011 s | 0,011 s | 0,011 s | 0,013 s |
| 1 Mo | — | — | 0,037 s | 0,042 s | 0,040 s | 0,061 s |
| 10 Mo | — | — | 0,278 s | 0,335 s | 0,317 s | 0,533 s |

- **La substitution `//` est quadratique par occurrence** sur bash 3.2 ; la découpe
  IFS, le retrait d'un préfixe littéral, le `case` et la comparaison sont linéaires.
- Une découpe sur la tabulation elle-même ferme les champs vides (la tabulation est un
  blanc d'IFS — [112]). Elle les garde si **aucun champ n'est vide** : un préfixe d'un
  caractère par champ (`=status`, `=` pour un champ vide), retiré par `${f#=}`,
  l'assure. Mesuré : 7 champs rendus, champs vides compris, identiques à
  `tracker__pin_fields`. C'est une piste, pas une forme imposée.

**L'aplatissement d'une valeur faite de séparateurs.** `tracker_state_of` aplatit
chaque champ par `${v//[$'\t\n']/ }` (et `tracker_flat` par deux `//`). Sur un champ
fait de tabulations (`q5`) :

| tabulations | `${v//[$'\t\n']/ }` | découpe IFS `$'\t\n'` + `${P[*]}` joint sur l'espace |
|---|---|---|
| 1 000 | 0,09 s | 0,008 s |
| 3 000 | 1,9 s | 0,009 s |
| 10 000 | **64 s** | 0,008 s |

À peu près le **cube** du nombre d'occurrences. Un ticket créé par une session avec
10 Ko de tabulations dans un seul champ coûte 64 s à **chaque lecture** de ce
ticket — prise comprise : le run ne démarre plus, et rien ne borne le pilote. La
vidange (`router.sh`) lit `tracker_state` et `tracker_flat` : elle paie pareil. La
découpe + jointure rend une espace par suite de séparateurs (pas une par
séparateur) : rien n'est perdu pour un juge, le digest couvre le corps entier
(commentaire de `tracker_flat`).

## Ce que le tri n'a pas mesuré

- Le `tracker_pin_follow` (la fusion fork un `$(tracker__pin_line_id)` par ligne
  d'épingle, et `tracker_pin_ids` aussi) : linéaire en forks, constante lourde
  (~2–3 ms par ligne). `q1` ne chronomètre que le `hold` d'un crochet ; la sonde de
  livraison doit chronométrer un crochet **complet** (hold, écriture, follow).
- Le reste du pack hors épingle : 31 extractions `#*$'\t'` (tracker.sh 16, loop.sh 13,
  gate.sh 2) et 20 substitutions `//` sur une tabulation ou un saut de ligne (tracker.sh
  9, loop.sh 3, retro.sh 3, gate.sh 2, init.sh 2, receipt.sh 1). Celles de l'épingle
  et de la lecture d'un ticket sont dans [126] ; les autres sont matière de la
  prochaine passe (laquelle porte sur une valeur qu'une session écrit ?).
