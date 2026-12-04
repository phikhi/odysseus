# Sondes de la livraison de [116] (04/12/2026)

Branche `116-la-sortie-de-branche-sans-nom`, partie de `main` à `6837cb6`. Des
**instruments**, pas des tests : chaque cas finit par un `false` volontaire, donc
`rc=1` partout est attendu, et ce qu'on lit est ce qu'il imprime avant. Hors de
`test/`, jamais comptés par les deux gates.

    bash test/run.sh .scratch/ralph-pack/sondes/ticket-116/<fichier>.bats </dev/null

## Rouge sur `main` (mesuré avant d'écrire une ligne de `.claude/`)

Le test de run réel de la livraison (`test/gate.bats`, « as the branch said it »,
gabarit `triage-116/q1`) lancé sur le code de `main` (`6837cb6`, `.claude/` intact) :

| MP | Ce qui arrive |
|---|---|
| **1** | rouge : « *a session was handed a line the survivor wrote* » — appels 4, 6 (retries de 01-alpha), 8 (rétro), 11, 13 (retries de 02-beta), 15 (rétro) : **6/6 prompts** |
| **2** | rouge, même phrase — appels 6, 7, 10, 11, 14, 15 : **6/6 prompts** |

Après la livraison : vert aux deux, le survivant voit le répertoire du gate
(`survivor.saw`), n'y trouve que des noms `*.XXXXXX` dans leur instant de
création, et la parole de la lentille arrive dans les 4 retries, les 2 rétros, les
2 reçus et 6 lignes de console.

## P1 — ce qu'un `pack_run` de la suite tient au-dessus de 9

`p1-descripteurs-dun-pack-run.bats`. Nu : `0 1 2`. Sous une redirection posée sur
un appel de fonction (`f >x 2>&1`) : `0 1 2 10 11` — les copies de sauvegarde de
bash, au plus bas numéro libre à partir de 10. D'où les canaux de branche **comptés
depuis 254 vers le bas** (253/254, 251/252, …) : un test qui appelle
`gate_run … >/dev/null 2>&1` tient 10 et 11 pendant tout le gate, et bash 3.2
n'ouvre pas un numéro ≥ 10 déjà ouvert, sans rien dire (mesuré : `exec 11>/dev/null;
exec 11<>f` rend 0 et 11 reste `/dev/null`). L'ouvreur de [103] le refuserait
(« *unseen* ») — sûr, mais faux refus.

## La marche par expansion est quadratique (mesuré, hors sonde)

La marche « à la `tracker__pin_find` » que le tri recommandait pour la copie du reçu
(`case *$'\n'*`, `${rest%%$'\n'*}`, `${rest#*$'\n'}`) est **quadratique dans la
longueur d'une ligne**, en `fr_FR.UTF-8` comme en `C` (bash 3.2.57) :

| ligne de | `%%$'\n'*` (UTF-8) | `%%$'\n'*` (C) | pas complet `%%` + `#*` (UTF-8) |
|---|---|---|---|
| 20 Ko | 0,066 s | 0,010 s | — |
| 100 Ko | 1,476 s | 0,104 s | 7,3 s |
| 20 Mo | — | — | jamais revenu (tué après 2 min sur la seule `%%`) |

La coupe par longueur (`${t:${#l}+1}`) est linéaire (0,009 s à 100 Ko), et
`${x//$'\n'/ }` aussi (0,014 s à 100 Ko). Retenu pour la copie : `read` sur une
substitution de processus (`done < <(printf '%s' "$text")`, `/dev/fd/63` : un tuyau,
aucun nom) — **linéaire** : 1 Mo d'une ligne en 0,42 s, 20 Mo en 7,9 s, ligne vide et
dernière ligne sans saut final gardées. L'ancien code lisait le fichier par `read`
tamponné, linéaire aussi : la marche par expansion aurait été une régression sur une
sortie à lignes longues.

## P2 — une branche qui émet 20 Mo (DoD 3)

`p2-vingt-megaoctets.bats` : `TEST_CMD` rouge qui écrit 20 Mo, en 250 000 lignes de
80 octets (P2a) puis en une seule ligne (P2b), `RETRY_N=0`, aucune lentille.

| Cas | `main` (`6837cb6`) | livraison |
|---|---|---|
| **P2a** 250 000 lignes | 14 s ; console 20 lignes ; reçu 200 lignes, « *the first 249800 line(s) of 250000* » | **11 s** ; identique (console 20 lignes, reçu 200 lignes, même en-tête) |
| **P2b** une ligne de 20 Mo | 279 s ; console et reçu portent la ligne entière | **301 s** ; identique |

Lecture : à lignes ordinaires, la lecture unique par `awk` (un passage, ne garde que
la fin) est plus rapide que l'ancien trio `awk` + `read` + `tail` sur le fichier. Sur
une seule ligne de 20 Mo, le coût était déjà là sur `main` — ailleurs que dans la
lecture de la branche (le reçu, le brief et le journal portent la ligne entière) —, et
la livraison y ajoute ~20 s (la lecture par tuyau, octet par octet). Pas borné ici : la
longueur d'une ligne citée n'est pas l'objet de [116], et `main` ne la bornait pas
non plus.
