#!/usr/bin/env bash
# Tri de [126], 14/12/2026. The pist written in the ticket for extracting the fields
# of a pin line linearly: every tab turned into a separator that is not IFS
# whitespace (`${line//$'\t'/$'\037'}`), then one word split on it — which keeps an
# empty field, where a split on the tab itself would close the gap ([112]). Checked
# here on bash 3.2: that it keeps empty fields, that it gives the same seven fields
# as `tracker__pin_fields`, and what it costs on a line whose surface is L bytes.
#
#   bash q3-un-champ-sans-expansion.sh      (L = 100000 1000000 10000000)
#
# Chronométrée : la lancer SEULE.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
RALPH_DIR="$root/.claude"
export RALPH_DIR
. "$RALPH_DIR/ralph.config.sh.example"
for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done

now() { LC_ALL=C perl -MTime::HiRes=time -e 'printf q(%.3f), time'; }
since() { LC_ALL=C awk -v a="$1" -v b="$(now)" 'BEGIN { printf "%.3f", b - a }'; }

# The fields of a state line (no key) into F[0..6], linearly.
split_us() {
  local line="$1" IFS=$'\037'
  line="${line//$'\t'/$'\037'}"
  set -f
  F=($line)
  set +f
}

echo "== bash ${BASH_VERSION}, LANG=${LANG:-}"
line=$'ready-for-agent\t\t\tNone\tsrc/a.sh src/b.sh\t123.45\t007-un-ticket'
split_us "$line"
printf 'empty fields kept: n=%s status=[%s] esc=[%s] fail=[%s] blocked=[%s] surface=[%s] digest=[%s] id=[%s]\n' \
  "${#F[@]}" "${F[0]}" "${F[1]}" "${F[2]}" "${F[3]}" "${F[4]}" "${F[5]}" "${F[6]}"
tracker__pin_fields "$line" a b c d e f
printf 'tracker__pin_fields agrees: %s\n' \
  "$([ "$a|$b|$c|$d|$e|$f" = "${F[0]}|${F[1]}|${F[2]}|${F[3]}|${F[4]}|${F[5]}" ] && echo yes || echo no)"

for l in 100000 1000000 10000000; do
  long="$(head -c "$l" /dev/zero | tr '\0' 'a')"
  line=$'ready-for-agent\t\t\tNone\t'"$long"$'\t123.45\t007-un-ticket'
  t="$(now)"; split_us "$line"; ts="$(since "$t")"
  t="$(now)"
  case "$line" in *$'\t'007-un-ticket) hit=yes ;; *) hit=no ;; esac
  tc="$(since "$t")"
  printf 'L=%s  split=%ss (surface %s o, id [%s])  case-on-id=%ss (%s)\n' "$l" "$ts" "${#F[4]}" "${F[6]}" "$tc" "$hit"
done
