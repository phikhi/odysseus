#!/usr/bin/env bash
# [125] : smart-zone « a stream arriving in slow halves is not silence », rouge une fois
# dans le run.sh complet (18,5 h). Rejeu seul, en ALTERNANT branche (wt-gate, 41fb66e)
# et main (wt-main2, e359a31), 3 + 3.
S=/private/tmp/claude-501/s/836286473637/scratchpad
mkdir -p "$S/tmp-sh"
cd /Users/philippekhill/Sites/odysseus || exit 2
git worktree add --detach "$S/wt-main2" e359a31 >/dev/null 2>&1
uptime
for i in 1 2 3; do
  for side in wt-gate wt-main2; do
    s=$(date +%s)
    r="$(cd "$S/$side" && TMPDIR="$S/tmp-sh" perl -e 'alarm shift; exec @ARGV' 300 bash test/run.sh test/smart-zone.bats -f 'slow halves' 2>&1 | tail -1)"
    printf '%s %-9s %3ss  %s\n' "$i" "$side" "$(( $(date +%s) - s ))" "$r"
  done
done
uptime
