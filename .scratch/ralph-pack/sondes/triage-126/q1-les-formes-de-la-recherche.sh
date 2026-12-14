#!/usr/bin/env bash
# Tri de [126], 14/12/2026. What finding one ticket in the run's pin costs, by the
# form of the search, on synthetic pins of N lines shaped like the real one
# (~300 bytes a line, key + seven fields, the id last). The pack's own
# `tracker__pin_find` is sourced from the checkout this script lives in; the other
# forms are written here, as the triage weighs them.
#
#   W  the walk by expansion of today (`tracker__pin_find`), in `$( )` as callers do
#   P  one expansion by pattern on the id: `${pin%%$'\t'"$id"$'\n'*}` then the last line
#   S  a local split on newlines (`IFS=$'\n'`, as `proc_lines`) and a scan by `case`
#   S1 one split, then every id of the pin found by index — what a pass would do
#
# Then the length of ONE line: a pin of ten tickets where one `Write-surface:` is
# L bytes, and a find that crosses it, by W and by S.
#
#   bash q1-les-formes-de-la-recherche.sh            (N = 125 250 500, L = 10k 30k 100k)
#
# Chronométrée : la lancer SEULE, jamais à côté d'une autre sonde ou d'un gate.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR
. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done

now() { LC_ALL=C perl -MTime::HiRes=time -e 'printf q(%.3f), time'; }
since() { LC_ALL=C awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.3f", b - a }'; }

# A pin of N lines; line I carries a surface of SURF bytes when I = BIG.
make_pin() {
  local n="$1" big="${2:-0}" surf="${3:-0}" i pin='' s body
  body="$(printf '%0200d' 0)"
  i=1
  while [ "$i" -le "$n" ]; do
    s=".claude/lib/tracker.sh .claude/loop.sh test/tracker-local.bats"
    if [ "$i" = "$big" ]; then s="$(head -c "$surf" /dev/zero | tr '\0' 'a')"; fi
    pin="$pin"'1234567.890'$'\t''ready-for-agent'$'\t'''$'\t''0'$'\t''None'$'\t'"$s"$'\t''4242424242.'"${body:0:40}"$'\t'"$(printf '%03d' "$i")-un-ticket-de-la-forme-dun-vrai"$'\n'
    i=$((i + 1))
  done
  printf '%s' "$pin"
}

find_P() {
  local pin="$1" id="$2" before
  case "$pin" in *$'\t'"$id"$'\n'*) ;; *) return 1 ;; esac
  before="${pin%%$'\t'"$id"$'\n'*}"
  printf '%s\n' "${before##*$'\n'}"$'\t'"$id"
}

find_S() {
  local pin="$1" id="$2" IFS=$'\n' lines line
  set -f
  lines=($pin)
  set +f
  for line in ${lines[@]+"${lines[@]}"}; do
    case "$line" in *$'\t'"$id") printf '%s\n' "$line"; return 0 ;; esac
  done
  return 1
}

pass_S1() {
  local pin="$1" IFS=$'\n' lines line n=0
  set -f
  lines=($pin)
  set +f
  for line in ${lines[@]+"${lines[@]}"}; do
    case "$line" in *$'\t'*) n=$((n + 1)) ;; esac
  done
  printf '%s' "$n"
}

echo "== one find of the LAST id, by form (UTF-8: LANG=${LANG:-} LC_ALL=${LC_ALL:-})"
for n in 125 250 500; do
  pin="$(make_pin "$n")"$'\n'
  id="$(printf '%03d' "$n")-un-ticket-de-la-forme-dun-vrai"
  t="$(now)"; w="$(tracker__pin_find "$pin" "$id")"; tw="$(since "$t")"
  t="$(now)"; p="$(find_P "$pin" "$id")"; tp="$(since "$t")"
  t="$(now)"; s="$(find_S "$pin" "$id")"; ts="$(since "$t")"
  t="$(now)"; c="$(pass_S1 "$pin")"; t1="$(since "$t")"
  same=no; [ "$w" = "$p" ] && [ "$w" = "$s" ] && same=yes
  printf 'N=%s pin=%so  W=%ss  P=%ss  S=%ss  S1(all %s)=%ss  same=%s\n' \
    "$n" "${#pin}" "$tw" "$tp" "$ts" "$c" "$t1" "$same"
done

echo "== one find that crosses a long Write-surface (ten tickets, the 5th one long; last id sought)"
for l in 10000 30000 100000; do
  pin="$(make_pin 10 5 "$l")"$'\n'
  id="010-un-ticket-de-la-forme-dun-vrai"
  t="$(now)"
  w="$(perl -e 'alarm shift; exec @ARGV' 300 bash -c '
    . "$RALPH_DIR/ralph.config.sh.example"; for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
    tracker__pin_find "$1" "$2"' _ "$pin" "$id")" || w="(no answer in 300 s)"
  tw="$(since "$t")"
  t="$(now)"; s="$(find_S "$pin" "$id")"; ts="$(since "$t")"
  t="$(now)"
  f="$(perl -e 'alarm shift; exec @ARGV' 300 bash -c '
    . "$RALPH_DIR/ralph.config.sh.example"; for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
    line="$1"; line="${line#*$'"'"'\t'"'"'}"
    tracker__pin_fields "$line" a b c d e f; printf "%s" "${#e}"' _ "$(printf '%s' "$pin" | sed -n 5p)")" || f="(no answer in 300 s)"
  tf="$(since "$t")"
  printf 'L=%s  W(crossing)=%ss%s  S=%ss  pin_fields(that line)=%ss surface=%s\n' \
    "$l" "$tw" "$( [ "${#w}" -gt 0 ] && [ "$w" != "(no answer in 300 s)" ] && echo '' || echo " $w")" "$ts" "$tf" "$f"
done
