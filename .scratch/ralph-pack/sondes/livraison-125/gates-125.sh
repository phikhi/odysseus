#!/usr/bin/env bash
# [125] gates complets sur le worktree figé (41fb66e) : run.sh puis mutate.sh, en
# séquence, sortie complète dans des fichiers (jamais `| tail`).
S=/private/tmp/claude-501/s/836286473637/scratchpad
mkdir -p "$S/tmp-gate"
cd "$S/wt-gate" || exit 2
uptime
s=$(date +%s)
TMPDIR="$S/tmp-gate" bash test/run.sh >"$S/run-full.out" 2>&1
printf 'run.sh rc=%s %ss\n' "$?" "$(( $(date +%s) - s ))"
tail -3 "$S/run-full.out"
uptime
s=$(date +%s)
TMPDIR="$S/tmp-gate" bash test/mutate.sh >"$S/mutate-full.out" 2>&1
printf 'mutate.sh rc=%s %ss\n' "$?" "$(( $(date +%s) - s ))"
tail -3 "$S/mutate-full.out"
git -C "$S/wt-gate" status --short
uptime
