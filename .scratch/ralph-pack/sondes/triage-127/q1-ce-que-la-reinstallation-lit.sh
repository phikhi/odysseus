#!/usr/bin/env bash
# Tri de [127], 10/12/2026. Le vrai installeur sur un projet qu'il a déjà installé
# (le chemin de mise à jour : `init.sh` garde `.claude/ralph.config.sh`). Pour
# chaque cas : ce que l'installeur dit ou écrit, puis ce que lit un run lancé
# ensuite (la config gardée sourcée sans aucune réponse dans l'environnement).
#
#   R1  1re installation RUN_CMD vide (phrase de [123] dite), réinstallation en
#       tapant un RUN_CMD (rejeu de passe-10-12/q2)
#   R2  réinstallation en tapant FEATURE=autre : provisionné, annoncé, ET le bloc
#       de CLAUDE.md (scellé, lu par chaque session) — ce dernier n'était pas mesuré
#   R0  réinstallation sans réponse : rc 3 (rejeu)
#   R3  réinstallation AU TERMINAL (`script` fournit le pty) : les questions
#       posées et la valeur que chacune propose. Ce qu'on écrit dans le pty arrive
#       avant la première question et se perd : le cas mesuré est « Entrée à
#       chaque question », c'est-à-dire accepter ce qui est proposé
#   R4  balayage (sans --no-sweep, TMPDIR de la sonde) : config gardée
#       RECEIPTS_RETENTION_DAYS=365, un reçu de 60 jours sous receipts/demo/
#   R4b la même config, `init.sh sweep` (la commande « entre deux runs » du
#       README), sans aucune clé dans l'environnement
#   R5  config gardée qui pose USAGE_TOKEN_CMD : la note « is empty » (unité 2)
#   R6  config gardée éditée à la main, valeur vidée dans sa forme
#       `${TYPECHECK_CMD:-''}` (refus de gate_preflight), réinstallée en tapant
#       TYPECHECK_CMD=none : la phrase des refus
#
#   bash q1-ce-que-la-reinstallation-lit.sh [chemin du pack]   (défaut : ce dépôt)
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
pack="${1:-$(cd "$here/../../../.." && pwd)}"
work="$(mktemp -d "${TMPDIR:-/tmp}/triage-127.XXXXXX")"
trap 'rm -rf "$work"' EXIT

projet() {
  local t="$work/$1"
  mkdir -p "$t"
  git -c init.defaultBranch=main init -q "$t"
  git -C "$t" config user.name sonde
  git -C "$t" config user.email sonde@test.invalid
  git -C "$t" config commit.gpgsign false
  printf 'import sys\nprint("convertit", *sys.argv[1:])\n' >"$t/cli.py"
  printf '__pycache__/\n' >"$t/.gitignore"
  git -C "$t" add -A
  git -C "$t" commit -q -m "projet jetable"
  printf '%s\n' "$t"
}

commit_tout() {
  git -C "$1" add -A >/dev/null 2>&1 && git -C "$1" commit -q -m "$2" >/dev/null 2>&1
}

# init NOM CIBLE [--sweep] [CLÉ=VALEUR…] — les réponses de la 1re installation,
# surchargées par les CLÉ=VALEUR données. --no-sweep sauf si --sweep.
init() {
  local nom="$1" t="$2" rc=0 sweep=--no-sweep
  shift 2
  [ "${1:-}" = --sweep ] && {
    sweep=''
    shift
  }
  env FEATURE=demo TEST_CMD="python3 -m unittest" TYPECHECK_CMD=none \
    LANG_ARTIFACT=fr LANG_CHECK=on SCHEDULER=none WORKTREE_PROVISION= \
    VISUAL_REAL_ASSETS=1 RUN_CMD="python3 -u cli.py demo" VISUAL_CMD= \
    TMPDIR="$work" "$@" \
    bash "$pack/init.sh" --yes $sweep --target "$t" --from "$pack" \
    </dev/null >"$work/$nom.out" 2>&1 || rc=$?
  printf '== %s : rc=%s\n' "$nom" "$rc"
}

montre() {
  grep -E "$2" "$work/$1.out" | cut -c1-170 | sed 's/^/   dit : /'
}

# Ce que lit un run lancé ensuite : la config gardée sourcée sans les réponses.
lu() {
  local t="$1"
  shift
  env -i HOME="$HOME" PATH="$PATH" bash -c '
    t="$1"; shift
    . "$t/.claude/ralph.config.sh"
    for k in "$@"; do eval "printf \"   lu par un run : %s=[%s]\n\" \"\$k\" \"\${$k-}\""; done' _ "$t" "$@"
}

printf '\npack : %s (%s)\n\n' "$pack" "$(git -C "$pack" rev-parse --short HEAD)"

# ── R1 ──
t="$(projet r1)"
init r1-premiere "$t" RUN_CMD=
montre r1-premiere 'no feature can be closed'
commit_tout "$t" "pack installé"
init r1-reinstallation "$t"
montre r1-reinstallation 'no feature can be closed|kept the existing|every refusal'
lu "$t" RUN_CMD

# ── R2 ──
t="$(projet r2)"
init r2-premiere "$t"
commit_tout "$t" "pack installé"
init r2-reinstallation "$t" FEATURE=autre
montre r2-reinstallation 'provisioned|Issues and specs are'
grep -o 'Issues and specs are markdown under `[^`]*`' "$t/CLAUDE.md" | sed 's/^/   écrit dans CLAUDE.md : /'
git -C "$t" diff --stat -- CLAUDE.md | sed 's/^/   diff : /'
lu "$t" FEATURE
printf '   trackers sur disque : %s\n' "$(ls "$t/.scratch" | tr '\n' ' ')"

# ── R0 ──
t="$(projet r0)"
init r0-premiere "$t"
commit_tout "$t" "pack installé"
rc=0
env -u FEATURE -u RUN_CMD TMPDIR="$work" bash "$pack/init.sh" --yes --no-sweep --target "$t" --from "$pack" \
  </dev/null >"$work/r0.out" 2>&1 || rc=$?
printf '== r0-reinstallation-sans-reponse : rc=%s\n' "$rc"
grep -o 'cannot be confirmed[^.]*:[^.]*\.' "$work/r0.out" | cut -c1-170 | sed 's/^/   dit : /'

# ── R3 : au terminal ──
t="$(projet r3)"
init r3-premiere "$t"
commit_tout "$t" "pack installé"
rc=0
printf '\n\n\n\n\n\n\n\n\n\n' |
  env -u FEATURE -u TEST_CMD -u TYPECHECK_CMD -u LANG_ARTIFACT -u LANG_CHECK -u SCHEDULER \
    -u RUN_CMD -u VISUAL_CMD -u VISUAL_REAL_ASSETS -u WORKTREE_PROVISION TMPDIR="$work" \
    script -q /dev/null bash "$pack/init.sh" --no-sweep --target "$t" --from "$pack" \
    >"$work/r3.out" 2>&1 || rc=$?
printf '== r3-reinstallation-au-terminal : rc=%s\n' "$rc"
printf '   questions posées : %s\n' "$(tr -d '\r' <"$work/r3.out" | grep -cE '^  [A-Z_]+ \[[^]]*\]: ')"
tr -d '\r' <"$work/r3.out" | grep -oE '^  (FEATURE|RUN_CMD|SCHEDULER|VISUAL_REAL_ASSETS) \[[^]]*\]' | sed 's/^ */   proposé : /'
tr -d '\r' <"$work/r3.out" | grep -oE 'init: .*' | cut -c1-170 | sed 's/^/   dit : /'
lu "$t" FEATURE RUN_CMD SCHEDULER VISUAL_REAL_ASSETS

# ── R4 : balayage ──
t="$(projet r4)"
init r4-premiere "$t" RECEIPTS_RETENTION_DAYS=365
commit_tout "$t" "pack installé"
mkdir -p "$t/receipts/demo"
printf 'reçu\n' >"$t/receipts/demo/01-vieux.md"
touch -t "$(date -v-60d +%Y%m%d%H%M)" "$t/receipts/demo/01-vieux.md"
init r4-reinstallation "$t" --sweep
montre r4-reinstallation 'pruned'
lu "$t" RECEIPTS_RETENTION_DAYS
if [ -e "$t/receipts/demo/01-vieux.md" ]; then
  printf '   reçu de 60 jours : présent\n'
else
  printf '   reçu de 60 jours : SUPPRIMÉ (receipts/ est ignoré par git : perdu)\n'
fi

# ── R4b : init.sh sweep ──
printf 'reçu\n' >"$t/receipts/demo/02-vieux.md"
touch -t "$(date -v-60d +%Y%m%d%H%M)" "$t/receipts/demo/02-vieux.md"
rc=0
env -u FEATURE -u RECEIPTS_RETENTION_DAYS TMPDIR="$work" bash "$pack/init.sh" sweep --target "$t" --from "$pack" \
  </dev/null >"$work/r4b.out" 2>&1 || rc=$?
printf '== r4b-init-sh-sweep : rc=%s\n' "$rc"
montre r4b 'pruned [0-9]+ receipt'
if [ -e "$t/receipts/demo/02-vieux.md" ]; then
  printf '   reçu de 60 jours : présent\n'
else
  printf '   reçu de 60 jours : SUPPRIMÉ\n'
fi

# ── R5 ──
t="$(projet r5)"
init r5-premiere "$t" USAGE_TOKEN_CMD='security find-generic-password -s x -w'
montre r5-premiere 'USAGE_TOKEN_CMD is empty'
commit_tout "$t" "pack installé"
init r5-reinstallation "$t"
montre r5-reinstallation 'USAGE_TOKEN_CMD is empty'
lu "$t" USAGE_TOKEN_CMD

# ── R6 ──
t="$(projet r6)"
init r6-premiere "$t"
# La valeur changée DANS la forme que l'installeur a écrite (`${KEY:-'…'}`) :
# une affectation nue (`TYPECHECK_CMD=''`) n'est pas recouverte par l'environnement.
sed -i '' "s/^TYPECHECK_CMD=\${TYPECHECK_CMD:-'none'}\$/TYPECHECK_CMD=\${TYPECHECK_CMD:-''}/" "$t/.claude/ralph.config.sh"
grep '^TYPECHECK_CMD=' "$t/.claude/ralph.config.sh" | sed 's/^/   config gardée : /'
commit_tout "$t" "pack installé, TYPECHECK_CMD vidé à la main"
init r6-reinstallation "$t"
montre r6-reinstallation 'every refusal|refusals above|TYPECHECK_CMD is empty'
lu "$t" TYPECHECK_CMD
env -i HOME="$HOME" PATH="$PATH" TMPDIR="$work" bash -c '
  cd "$1" || exit 1
  RALPH_DIR="$1/.claude" RALPH_CONFIG="$1/.claude/ralph.config.sh" RALPH_PROJECT_ROOT="$1"
  export RALPH_DIR RALPH_CONFIG RALPH_PROJECT_ROOT
  . "$RALPH_CONFIG"
  for l in "$RALPH_DIR"/lib/*.sh; do . "$l"; done
  gate_preflight; printf "   gate_preflight sans les réponses : rc=%s\n" "$?"' _ "$t" 2>&1 |
  cut -c1-170 | sed 's/^ralph:/   run dit : ralph:/'
