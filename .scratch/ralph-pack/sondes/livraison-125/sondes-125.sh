#!/usr/bin/env bash
# [125] sondes « run réel » : q1/q2 en copie sur le code livré (branche), puis les
# sondes du tri sur un worktree de main (e359a31), seules, après une minute de calme.
S=/private/tmp/claude-501/s/836286473637/scratchpad
mkdir -p "$S/tmp-sonde"
sleep 60
uptime
cd /Users/philippekhill/Sites/odysseus || exit 2
for q in q1-livre q2-livre; do
  printf '=== branche %s\n' "$q"
  TMPDIR="$S/tmp-sonde" perl -e 'alarm shift; exec @ARGV' 300 \
    bash test/run.sh ".scratch/ralph-pack/sondes/livraison-125/$q.bats" 2>&1 |
    grep -E '✗|^ +(take|kill|fini|cible|pas revenu)'
done
cd "$S/wt-main" || exit 2
for q in q1-compte-a-rebours q2-chien-de-garde; do
  printf '=== main %s\n' "$q"
  TMPDIR="$S/tmp-sonde" perl -e 'alarm shift; exec @ARGV' 300 \
    bash test/run.sh "$S/sondes-main/$q.bats" 2>&1 |
    grep -E '✗|^ +(take|kill|fini|cible|pas revenu|proc_self|proc_parent|prise)'
done
uptime
