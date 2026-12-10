#!/usr/bin/env bash
# Replay the run-reel probes of [115], [117], [116], [123] (and their triages)
# on main, serially. OUT = where the logs go (a scratch directory).
cd /Users/philippekhill/Sites/odysseus || exit 1
out="${OUT:?set OUT to a scratch directory}"
mkdir -p "$out"
S=.scratch/ralph-pack/sondes
one() {
  local p="$1" n rc start
  shift
  n=$(printf '%s' "$p" | tr '/' '_')
  start=$(date +%s)
  "$@" </dev/null >"$out/$n.log" 2>&1
  rc=$?
  printf '%s rc=%s %ss\n' "$p" "$rc" "$(( $(date +%s) - start ))" >>"$out/summary"
}
for p in \
  triage-115/q1-apres-la-restauration.bats \
  passe-28-11/o2-le-ticket-entre-deux-fenetres.bats \
  passe-28-11/o1-la-sortie-de-branche.bats \
  triage-116/q1-la-sortie-de-branche-sur-main.bats \
  ticket-116/p1-descripteurs-dun-pack-run.bats \
  livraison-123/s3-course-du-compte-a-rebours.bats \
  ticket-116/p2-vingt-megaoctets.bats
do
  one "$p" bash test/run.sh "$S/$p"
done
for p in \
  triage-123/q1-visual-cmd-apres-run-cmd.sh \
  livraison-123/s1-installeur-reel.sh \
  livraison-123/s2-ordre-dit-au-juge.sh
do
  one "$p" bash "$S/$p"
done
echo EXIT >>"$out/summary"
