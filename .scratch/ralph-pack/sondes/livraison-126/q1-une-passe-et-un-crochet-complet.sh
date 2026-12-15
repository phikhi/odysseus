#!/usr/bin/env bash
# Livraison de [126], 14/12/2026. A copy of `../passe-10-12/q1` (never edited
# while it runs), extended to one COMPLETE bracket of a loop write on the last
# ticket the pin carries: `tracker_pin_hold`, a write (`tracker_bump_failures`),
# `tracker_pin_follow` — the triage measured the hold alone, and the follow's merge
# forked once per pin line. It also prints the cksum of the frontier, so that the
# branch and `main` can be shown to pick the same tickets on the same tracker.
#
#   bash q1-une-passe-et-un-crochet-complet.sh N [N…]   (default: 25 50 125 250)
#
# Chronométrée : la lancer SEULE.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR
src="$root/.scratch/ralph-pack/issues"

now() { LC_ALL=C perl -MTime::HiRes=time -e 'printf q(%.2f), time'; }
since() { LC_ALL=C awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.2f", b - a }'; }

one() {
  local n="$1" work i f num base t
  work="$(mktemp -d "${TMPDIR:-/tmp}/livraison-126.XXXXXX")"
  mkdir -p "$work/.scratch/demo/issues"
  git -c init.defaultBranch=main init -q "$work"
  i=0
  while [ "$i" -lt "$n" ]; do
    for f in "$src"/*.md; do
      [ "$i" -lt "$n" ] || break
      i=$((i + 1))
      num="$(printf '%03d' "$i")"
      base="$(basename "$f" .md)"
      base="${base#*-}"
      sed -e 's/^\*\*Status:\*\*.*/**Status:** ready-for-agent/' "$f" >"$work/.scratch/demo/issues/$num-$base.md"
    done
  done
  (
    cd "$work" || exit 1
    . "$RALPH_DIR/ralph.config.sh.example"
    for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
    RALPH_PROJECT_ROOT="$work"
    FEATURE=demo
    TRACKER_BACKEND=local
    gate_path_preflight >/dev/null || exit 1
    proc_channel_preflight || exit 1
    t="$(now)"; tracker_pin_take || { echo "take refused"; exit 1; }; take="$(since "$t")"
    pinsz=${#TRACKER__PIN}
    tracker_pin_follow
    t="$(now)"; tracker_pin_hold_all '' || true; hold="$(since "$t")"
    t="$(now)"; fr="$(select_frontier)" || fr=''; front="$(since "$t")"
    nf="$(printf '%s\n' "$fr" | grep -c .)"
    sum="$(printf '%s\n' "$fr" | cksum | awk '{ print $1 }')"
    last="$(tracker_pin_ids | tail -1)"
    t="$(now)"; tracker_pin_hold "$last"; hook="$(since "$t")"
    t="$(now)"
    tracker_pin_hold "$last"
    tracker_bump_failures "$last" >/dev/null
    tracker_pin_follow "$last"
    full="$(since "$t")"
    said="$(printf '%s' "$TRACKER_PIN_SAID" | grep -c .)"
    printf 'N=%s pin=%so take=%ss hold_all=%ss frontier=%ss (%s ids, cksum %s) one-hold=%ss full-bracket=%ss said=%s pass=%ss\n' \
      "$n" "$pinsz" "$take" "$hold" "$front" "$nf" "$sum" "$hook" "$full" "$said" \
      "$(LC_ALL=C awk -v a="$hold" -v b="$front" 'BEGIN { printf "%.2f", a + b }')"
  )
  rm -rf "$work"
}

[ "$#" -gt 0 ] || set -- 25 50 125 250
for n in "$@"; do one "$n"; done
