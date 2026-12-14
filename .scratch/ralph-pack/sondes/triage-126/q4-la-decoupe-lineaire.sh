#!/usr/bin/env bash
# Tri de [126], 14/12/2026. Which operation of the pist of q3 is the quadratic one, and
# what a word split costs on a pin line whose surface is L bytes when NO field is empty
# (a one-character prefix per field, removed by `${f#=}`). The `//` runs at 100 Ko only:
# at 1 Mo it does not come back. Chronométrée : la lancer SEULE.
#
#   bash q4-la-decoupe-lineaire.sh
set -uo pipefail
now() { LC_ALL=C perl -MTime::HiRes=time -e 'printf q(%.3f), time'; }
since() { LC_ALL=C awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.3f", b - a }'; }
long="$(head -c 100000 /dev/zero | tr '\0' a)"
line=$'=ready-for-agent\t=\t=\t=None\t='"$long"$'\t=123.45\t=007-un-ticket'
t="$(now)"; us="${line//$'\t'/$'\037'}"; a="$(since "$t")"
t="$(now)"; IFS=$'\037'; set -f; F=($us); set +f; unset IFS; b="$(since "$t")"
printf 'L=100000  //=%ss  split-US=%ss(n=%s)\n' "$a" "$b" "${#F[@]}"
for l in 100000 1000000 10000000; do
  long="$(head -c "$l" /dev/zero | tr '\0' 'a')"
  line=$'=ready-for-agent\t=\t=\t=None\t='"$long"$'\t=123.45\t=007-un-ticket'
  t="$(now)"; IFS=$'\t'; set -f; G=($line); set +f; unset IFS; c="$(since "$t")"
  t="$(now)"; s="${G[4]#=}"; d="$(since "$t")"
  t="$(now)"; case "$line" in *$'\t'=007-un-ticket) hit=yes ;; *) hit=no ;; esac; e="$(since "$t")"
  t="$(now)"; [ "$line" = "$line" ]; g="$(since "$t")"
  printf 'L=%s  split-TAB-prefixed=%ss(n=%s, surface %s)  strip-prefix=%ss  case-on-id=%ss(%s)  compare=%ss\n' \
    "$l" "$c" "${#G[@]}" "${#s}" "$d" "$e" "$hit" "$g"
done
