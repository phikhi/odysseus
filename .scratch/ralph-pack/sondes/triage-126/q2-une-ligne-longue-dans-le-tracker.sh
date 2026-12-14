#!/usr/bin/env bash
# Tri de [126], 14/12/2026. What ONE ticket whose `Write-surface:` is L bytes long
# costs a pass of the pilot, on the pack's own functions (no harness, no session),
# the way `sondes/passe-10-12/q1` measures a pass: the pin taken once, then the
# comparison (`tracker_pin_hold_all ''`) and the frontier (`select_frontier`) that
# every pass does, and one bracket (`tracker_pin_hold`) on the last ticket.
#
# N tickets copied from odysseus's own tracker, all `ready-for-agent`; ticket 001
# gets a surface of L bytes (one line, no tab, no newline: what `tracker_flat` would
# have made of anything anyway). Who can write that line: a session in its own
# window, on a ticket it creates — quarantined to the human sink with its body, and
# kept ([21], [27]) — or any process between two windows.
#
#   bash q2-une-ligne-longue-dans-le-tracker.sh N L [L…]   (default: 10 0 30000 100000)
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
  local n="$1" l="$2" work i f num base long
  work="$(mktemp -d "${TMPDIR:-/tmp}/triage-126.XXXXXX")"
  mkdir -p "$work/.scratch/demo/issues"
  git -c init.defaultBranch=main init -q "$work"
  i=0
  for f in "$src"/*.md; do
    [ "$i" -lt "$n" ] || break
    i=$((i + 1))
    num="$(printf '%03d' "$i")"
    base="$(basename "$f" .md)"
    base="${base#*-}"
    sed -e 's/^\*\*Status:\*\*.*/**Status:** ready-for-agent/' "$f" >"$work/.scratch/demo/issues/$num-$base.md"
  done
  if [ "$l" -gt 0 ]; then
    long="$(head -c "$l" /dev/zero | tr '\0' 'a')"
    f="$(ls "$work/.scratch/demo/issues/"001-*.md)"
    LONG="$long" perl -0pi -e 's/^\*\*Write-surface:\*\*.*$/**Write-surface:** $ENV{LONG}/m' "$f"
  fi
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
    surf="$(tracker_pin_field "$(tracker_pin_ids | head -1)" Write-surface)"
    t="$(now)"; tracker_pin_hold_all '' || true; hold="$(since "$t")"
    t="$(now)"; fr="$(select_frontier)" || fr=''; front="$(since "$t")"
    nf="$(printf '%s\n' "$fr" | grep -c .)"
    last="$(tracker_pin_ids | tail -1)"
    t="$(now)"; tracker_pin_hold "$last"; hook="$(since "$t")"
    printf 'N=%s L=%s pinned-surface=%so pin=%so take=%ss hold_all=%ss frontier=%ss (%s ids) one-hold=%ss pass=%ss\n' \
      "$n" "$l" "${#surf}" "$pinsz" "$take" "$hold" "$front" "$nf" "$hook" \
      "$(LC_ALL=C awk -v a="$hold" -v b="$front" 'BEGIN { printf "%.2f", a + b }')"
  )
  rm -rf "$work"
}

n="${1:-10}"
[ "$#" -gt 1 ] && shift || set -- 0 30000 100000
for l in "$@"; do one "$n" "$l"; done
