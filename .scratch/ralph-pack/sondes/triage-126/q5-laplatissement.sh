#!/usr/bin/env bash
# Tri de [126], 14/12/2026. What `tracker_state_of` pays to flatten a field made of
# tabs (`${v//[$'\t\n']/ }`), against a word split on the same characters joined on
# a space. Chronométrée : la lancer SEULE (10 000 tabs ~ 1 min).
#
#   bash q5-laplatissement.sh
set -uo pipefail
now() { LC_ALL=C perl -MTime::HiRes=time -e 'printf q(%.3f), time'; }
since() { LC_ALL=C awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.3f", b - a }'; }
for l in 1000 3000 10000; do
  v="$(head -c "$l" /dev/zero | tr '\0' '\t')"
  t="$(now)"; w="${v//[$'\t\n']/ }"; a="$(since "$t")"
  t="$(now)"; IFS=$'\t\n'; set -f; P=($v); set +f; IFS=' '; j="${P[*]}"; unset IFS; b="$(since "$t")"
  printf 'L=%s tabs  //class=%ss (%s o out)  split+join=%ss (%s o out)\n' "$l" "$a" "${#w}" "$b" "${#j}"
done
