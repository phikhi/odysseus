#!/usr/bin/env bash
# Tri de [125] : chaque appelant a-t-il un témoin « le délai tire encore » ? Lancé
# dans une copie de l'arbre où proc_countdown ne sert jamais (mutation 36).
#
#   rsync -a --exclude .scratch --exclude .git <odysseus>/ <scratch>/wt-125/
#   perl -0pi -e 's/^proc_countdown\(\) \{/proc_countdown() { return 1;/m' <scratch>/wt-125/.claude/lib/proc.sh
#   bash q3-temoins-par-appelant.sh <scratch>/wt-125 <scratch>/tmp-w/
cd "$1" || exit 2
for spec in \
  'test/failures.bats|hangs is red' \
  'test/gate.bats|run that armed it is there' \
  'test/smart-zone.bats|killed after the grace' \
  'test/playthrough.bats|deadline stopped is not accused' \
  'test/proc.bats|taken down at its bound, said, and refused'; do
  f="${spec%%|*}"; n="${spec#*|}"
  s=$(date +%s)
  out="$(TMPDIR="$2" perl -e 'alarm shift; exec @ARGV' 400 bash test/run.sh -f "$n" "$f" 2>&1)"
  printf '%-24s %-48s %3ss  %s\n' "$f" "$n" "$(( $(date +%s) - s ))" "$(printf '%s\n' "$out" | tail -1)"
done
