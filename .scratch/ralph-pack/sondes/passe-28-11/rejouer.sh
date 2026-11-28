#!/usr/bin/env bash
# Replay the run-reel probes of [97], [111], [112], [114], [113] (and their
# triages) on main, serially. OUT = where the logs go (a scratch directory).
cd /Users/philippekhill/Sites/odysseus || exit 1
out="${OUT:?set OUT to a scratch directory}"
mkdir -p "$out"
S=.scratch/ralph-pack/sondes
for p in \
  triage-97/q1-le-verdict-dune-lentille.bats \
  ticket-97/q1-lentree-des-juges.bats \
  triage-111/q1-ce-que-lisent-les-juges.bats \
  triage-112/q1-lindex-apres-sa-remise.bats \
  triage-112/q2-lindex-dans-les-heredocs.bats \
  triage-112/q3-le-brief-apres-la-fenetre.bats \
  ticket-112/s1-le-releve-derive.bats \
  ticket-114/q1-ce-que-le-run-fait-encore-en-heredoc.bats \
  triage-113/q1-entre-deux-fenetres.bats \
  ticket-113/q1-releve-derive.bats
do
  n=$(printf '%s' "$p" | tr '/' '_')
  start=$(date +%s)
  bash test/run.sh "$S/$p" </dev/null >"$out/$n.log" 2>&1
  rc=$?
  printf '%s rc=%s %ss\n' "$p" "$rc" "$(( $(date +%s) - start ))" >>"$out/summary"
done
echo EXIT >>"$out/summary"
