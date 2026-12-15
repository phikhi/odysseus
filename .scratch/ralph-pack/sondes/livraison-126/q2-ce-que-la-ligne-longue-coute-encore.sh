#!/usr/bin/env bash
# Livraison de [126], 14/12/2026. What a long field still costs OUTSIDE the pin and
# the reading of a ticket — the question the triage left to the next pass ("which
# of the 31 `#*$'\t'` and 20 `//` bear on a value a session writes?"), asked of two
# of them, on a `Write-surface:` of L bytes (one word):
#
#   (a) `retro_escape` of the pin line an iteration hands back to the pilot ([115]
#       answer, key `tracker`): the real function, on a pin line of [126]'s form.
#       An iteration hands back the line of every ticket it wrote OR CREATED — a
#       ticket a session created is quarantined by the iteration, so it is one.
#   (b) the drain's reading of a state line (`router_protect_tracker`): its seven
#       lines, copied as they stand on the branch (the separator is `$tab`, which
#       the triage's count of `#*$'\t'` did not see).
#
#   bash q2-ce-que-la-ligne-longue-coute-encore.sh L [L…]   (default: 10000 30000 100000)
#
# Chronométrée : la lancer SEULE.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR
. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done

now() { LC_ALL=C perl -MTime::HiRes=time -e 'printf q(%.2f), time'; }
since() { LC_ALL=C awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.2f", b - a }'; }

[ "$#" -gt 0 ] || set -- 10000 30000 100000
for l in "$@"; do
  long="$(head -c "$l" /dev/zero | tr '\0' 'a')"
  pinline="123.45"$'\t'"=ready-for-agent"$'\t'"="$'\t'"="$'\t'"=None"$'\t'"=$long"$'\t'"=678.90"$'\t'"=001-x"
  t="$(now)"; esc="$(retro_escape "$pinline")"; a="$(since "$t")"
  line="ready-for-agent"$'\t\t\t'"None"$'\t'"$long"$'\t'"678.90"$'\t'"001-x"
  tab="$(printf '\t')"
  t="$(now)"
  was_status="${line%%$tab*}"
  rest="${line#*$tab}"
  was_esc="${rest%%$tab*}"
  rest="${rest#*$tab}"
  was_fail="${rest%%$tab*}"
  rest="${rest#*$tab}"
  was_block="${rest%%$tab*}"
  rest="${rest#*$tab}"
  rest="${rest#*$tab}"
  was_digest="${rest%%$tab*}"
  b="$(since "$t")"
  printf 'L=%s retro_escape=%ss (%so) drain-fields=%ss (digest %s)\n' "$l" "$a" "${#esc}" "$b" "$was_digest"
done
