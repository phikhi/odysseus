#!/usr/bin/env bash
# Livraison de [114], 26/11/2026 — le rendu des cinq prompts est-il le même, à
# l'octet près, avant et après la conversion des vingt-trois `cat <<X` en `printf` ?
#
# Usage : bash q2-le-rendu-a-l-octet.sh RACINE SORTIE
#   RACINE  un checkout du dépôt (le dépôt, ou un `git worktree add --detach … main`)
#   SORTIE  un répertoire, vidé puis rempli d'un fichier par cas
# Puis `diff -r SORTIE-main SORTIE-branche`. Mesuré le 26/11 : 162 cas, identiques.
#
# Les sources que les prompts inlinent (ticket, index, brief, diff, inventaire,
# chemins du tracker) sont bouchonnées : ce qui est comparé est le rendu, sous une
# matrice — langue absente/fr, gate de langue on/off, backend local/github/inconnu,
# chemin des tickets absent, index et brief vides ou non, chaque lentille avec et
# sans références, diff coupé ou non, ticket illisible pour le rétro, gate de valeur
# avec et sans FEATURE.
set -euo pipefail
ROOT="$1"
OUT="$2"
rm -rf "$OUT"
mkdir -p "$OUT"
RALPH_DIR="$ROOT/.claude"
export RALPH_DIR
. "$ROOT/.claude/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do
  . "$lib"
done
eval "$(awk '/^loop_session_prompt\(\) \{/,/^}/; /^loop__prompt_lessons\(\) \{/,/^}/; /^loop__prompt_brief\(\) \{/,/^}/' "$ROOT/.claude/loop.sh")"

# The sources a prompt inlines, stubbed: what is compared is the render.
STUB_TICKET_RC=0
tracker_read_ticket() {
  [ "$STUB_TICKET_RC" = 0 ] || return 1
  printf '# %s\n\n**Write-surface:** `src/a.txt`, `src/b c.txt`\n\nA body with `back`, $dollar, \\n and an apostrophe'"'"'s.\n\n' "$1"
}
STUB_INDEX=''
retro_index() { [ -z "$STUB_INDEX" ] || printf '%s\n' "$STUB_INDEX"; }
STUB_BRIEF=''
retro_brief() { [ -z "$STUB_BRIEF" ] || printf '%s\n' "$STUB_BRIEF"; }
gate_changed_files() { printf 'src/a.txt\nsrc/b c.txt\n'; }
STUB_TRUNC=0
lenses__patch() { printf 'diff --git a/x b/x\n+line `x` $y\n'; return "$STUB_TRUNC"; }
capability_inventory() {
  case "$1" in
    lens) printf 'standards\tx\nspec\tx\n' ;;
    skill) printf 'tdd\tx\n' ;;
  esac
}
ralph_project_root() { printf '/proj\n'; }
STUB_ISSUES=0
tracker_local__issues_relpath() { [ "$STUB_ISSUES" = 0 ] || return 1; printf '.scratch/feat/issues\n'; }
forge_sidecar_path() { printf '/proj/.ralph/sidecar.tsv\n'; }
STUB_LANG=on
lang_enabled() { [ "$STUB_LANG" = on ]; }

n=0
out() { n=$((n + 1)); OUTF="$(printf '%s/%04d-%s' "$OUT" "$n" "$1")"; }

for lang in unset fr; do
  if [ "$lang" = unset ]; then unset LANG_ARTIFACT; else LANG_ARTIFACT=fr; fi
  for STUB_LANG in on off; do
    for TRACKER_BACKEND in local github custom; do
      for STUB_ISSUES in 0 1; do
        for STUB_INDEX in '' $'- LR-0001 — a lesson with `tick`\n- LR-0002 — two'; do
          for STUB_BRIEF in '' $'> findings from the standards lens\n> `x` $y'; do
            out "delivery-$lang-$STUB_LANG-$TRACKER_BACKEND-$STUB_ISSUES-${#STUB_INDEX}-${#STUB_BRIEF}"; loop_session_prompt 01-alpha >"$OUTF" 2>&1 || echo "rc=$?" >>"$OUT/rcs"
          done
        done
      done
    done
  done
  TRACKER_BACKEND=local
  out "reslice-$lang"; failures__reslice_prompt 07-big /tmp/plan.txt >"$OUTF" 2>&1
  for refs in unset set; do
    if [ "$refs" = unset ]; then unset FIDELITY_REFS SECURITY_REFS; else FIDELITY_REFS='docs/design.md'; SECURITY_REFS='docs/sec.md'; fi
    for STUB_TRUNC in 0 1; do
      for name in standards spec fidelity accessibility security bogus; do
        out "lens-$lang-$refs-$STUB_TRUNC-$name"; lenses__write_prompt "$name" 01-alpha base tree >"$OUTF" 2>&1 || echo "rc=$?" >>"$OUT/rcs"
      done
    done
  done
  for STUB_TICKET_RC in 0 1; do
    for STUB_INDEX in '' $'- LR-0001 — a lesson'; do
      out "retro-$lang-$STUB_TICKET_RC-${#STUB_INDEX}"; retro__prompt 01-alpha resolved $'# Receipt\n\n`x` $y \\n' >"$OUTF" 2>&1
    done
  done
  STUB_TICKET_RC=0
  for FEATURE in '' feat; do
    out "playthrough-$lang-${#FEATURE}"; RUN_CMD='npm start' VISUAL_CMD='' playthrough__prompt $'# Spec\n\nopen `x` $y\n' /tree 0 124 $'server `up`\n$x' '' >"$OUTF" 2>&1
    out "playthrough2-$lang-${#FEATURE}"; RUN_CMD='' VISUAL_CMD='shot' playthrough__prompt 'no newline at end' /tree 1 0 '' 'png' >"$OUTF" 2>&1
  done
done
printf '%s cases\n' "$n"
