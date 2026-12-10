#!/usr/bin/env bash
# Livraison de [123], 09/12/2026. Le VRAI installeur, hors harnais, sur un projet
# jetable (une CLI python, la forme du projet de l'unité 2), dans quatre
# configurations non interactives :
#   a. RUN_CMD vide                         → rc 0, et la phrase du gate
#   b. RUN_CMD posé, VISUAL_CMD vide, VRA=1  → rc 0, aucun avertissement (cas de l'unité 2)
#   c. RUN_CMD=true                         → rc 3, refus du no-op
#   d. VISUAL_CMD=:                         → rc 3, refus du no-op
# Puis, sur (a), la phrase rendue par la fonction publique du pack DÉPOSÉ, pour
# comparer à l'octet avec ce que l'installeur a imprimé.
#
#   bash s1-installeur-reel.sh [chemin du pack]   (défaut : ce dépôt)
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
pack="${1:-$(cd "$here/../../../.." && pwd)}"
work="$(mktemp -d "${TMPDIR:-/tmp}/livraison-123.XXXXXX")"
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

installe() {
  local nom="$1" t rc=0
  shift
  t="$(projet "$nom")"
  env FEATURE=demo TEST_CMD="python3 -m unittest" TYPECHECK_CMD=none \
    LANG_ARTIFACT=fr LANG_CHECK=on SCHEDULER=none WORKTREE_PROVISION= \
    VISUAL_REAL_ASSETS=1 RUN_CMD="python3 -u cli.py demo" VISUAL_CMD= \
    TMPDIR="$work" "$@" \
    bash "$pack/init.sh" --yes --no-sweep --target "$t" --from "$pack" \
    >"$work/$nom.out" 2>&1 || rc=$?
  printf '== %s : rc=%s, loop.sh déposé=%s\n' "$nom" "$rc" \
    "$([ -f "$t/.claude/loop.sh" ] && echo oui || echo non)"
  grep -E 'no feature can be closed|is a no-op|every refusal' "$work/$nom.out" | cut -c1-240
}

installe a-run-vide RUN_CMD=
installe b-unite-2
installe c-run-true RUN_CMD=true
installe d-visual-deux-points VISUAL_CMD=:

phrase="$(env RUN_CMD= RALPH_CONFIG="$work/a-run-vide/.claude/ralph.config.sh" bash -c '
  set -euo pipefail
  RALPH_DIR="$1"; export RALPH_DIR
  . "$RALPH_CONFIG"
  for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
  playthrough_closable && exit 1
  printf "%s" "$PLAYTHROUGH_UNCLOSABLE"' _ "$work/a-run-vide/.claude")"
if grep -qF -- "$phrase" "$work/a-run-vide.out"; then
  echo "== (a) imprime la phrase du gate déposé, à l'octet"
else
  echo "== (a) N'imprime PAS la phrase du gate déposé"
fi
