#!/usr/bin/env bash
# Passe du 10/12/2026. What one pass of the pilot costs on a tracker of N tickets,
# measured on the pack's own functions (no harness, no session): the pin taken
# once (`tracker_pin_take`), then what EVERY pass does before the frontier
# (`tracker_pin_hold_all`, then `select_frontier` → `tracker_pin_frontier`), and
# one bracket of a loop write (`tracker_pin_hold ID`) on the last ticket.
# Tickets are copies of odysseus's own tracker (`.scratch/ralph-pack/issues`),
# renumbered, so their fields and bodies have the shape of a real one.
#
#   bash q1-le-cout-dune-passe-du-pilote.sh N [N…]   (default: 25 50 125)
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
  work="$(mktemp -d "${TMPDIR:-/tmp}/passe-10-12.XXXXXX")"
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
      # every copy ready-for-agent, so the frontier walks them all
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
    pinsz=0
    t="$(now)"; tracker_pin_take || { echo "take refused"; exit 1; }; take="$(since "$t")"
    pinsz=${#TRACKER__PIN}
    t="$(now)"; tracker_pin_hold_all '' || true; hold="$(since "$t")"
    t="$(now)"; fr="$(select_frontier)" || fr=''; front="$(since "$t")"
    nf="$(printf '%s\n' "$fr" | grep -c .)"
    # one bracket of the loop around a write, on the last ticket the pin carries
    last="$(tracker_pin_ids | tail -1)"
    t="$(now)"; tracker_pin_hold "$last"; hook="$(since "$t")"
    printf 'N=%s pin=%so take=%ss hold_all=%ss frontier=%ss (%s ids) one-hold=%ss pass=%ss\n' \
      "$n" "$pinsz" "$take" "$hold" "$front" "$nf" "$hook" \
      "$(LC_ALL=C awk -v a="$hold" -v b="$front" 'BEGIN { printf "%.2f", a + b }')"
  )
  rm -rf "$work"
}

[ "$#" -gt 0 ] || set -- 25 50 125
for n in "$@"; do one "$n"; done
