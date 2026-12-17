#!/usr/bin/env bash
# [125] : POURQUOI chaque mutation neuve rougit (message d'échec du témoin), plus la
# variante `$$` des « mauvais propriétaire ». Dans la copie wt-mut.
S=/private/tmp/claude-501/s/836286473637/scratchpad
W="$S/wt-mut"
cd "$W" || exit 2
run_one() { # <label> <file> <perl> <testfile> <filter>
  cp "$2" "$S/reason.bak"
  perl -Mstrict -0pi -e "$3" "$2"
  if /usr/bin/diff -q "$S/reason.bak" "$2" >/dev/null; then
    printf '=== DRIFTED  %s\n' "$1"
  else
    s=$(date +%s)
    out="$(TMPDIR="$S/tmp-mut" perl -e 'alarm shift; exec @ARGV' 400 bash test/run.sh "$4" -f "$5" 2>&1)"
    printf '=== %s  (%ss)\n%s\n' "$1" "$(( $(date +%s) - s ))" \
      "$(printf '%s\n' "$out" | grep -v '^\s*$' | grep -E '✗|✓|fail|expected|actual|tests,|answered|took down|served|never|still' | head -12)"
  fi
  cp "$S/reason.bak" "$2"
}
DISC='s/  proc_owner_take "\$owner" \|\| return 1\n/  proc_owner_take || return 1\n/; s/  PROC_OWNER="\$\{1:-\}"\n/  PROC_OWNER="\${1:-\$(proc_parent_of "\$PROC_OWNED")}"\n/'
run_one 'discovery / proc' .claude/lib/proc.sh "$DISC" test/proc.bats 'deadline'
run_one 'discovery / gate' .claude/lib/proc.sh "$DISC" test/gate.bats 'run that armed it is gone'
run_one '36 no countdown in the watchdog / gate' .claude/lib/gate.sh \
  's/  proc_countdown "\$owner" "\$limit" \|\| return 0\n//' test/gate.bats 'run that armed it is gone'
run_one '44 empty owner taken / proc' .claude/lib/proc.sh \
  's/  \[ -n "\$PROC_OWNER" \] && \[ "\$PROC_OWNER" != 0 \] \|\| return 1\n//' test/proc.bats 'deadline|owner'
for tok in '\$PPID' '\$\$'; do
  run_one "gate $tok" .claude/lib/gate.sh \
    "s/      proc_self\n      owner=\"\\\$PROC_SELF\"\n      # shellcheck disable=SC2086\n/      proc_self\n      owner=\"$tok\"\n      # shellcheck disable=SC2086\n/" \
    test/failures.bats 'hangs is red'
  run_one "monitor $tok" .claude/lib/monitor.sh \
    "s/  proc_self\n  owner=\"\\\$PROC_SELF\"\n  monitor__reaper/  proc_self\n  owner=\"$tok\"\n  monitor__reaper/" \
    test/smart-zone.bats 'killed after the grace'
  run_one "playthrough $tok" .claude/lib/playthrough.sh \
    "s/      proc_self\n      owner=\"\\\$PROC_SELF\"\n      \\(\n/      proc_self\n      owner=\"$tok\"\n      (\n/" \
    test/playthrough.bats 'deadline stopped is not accused'
  run_one "eval_bounded $tok" .claude/lib/proc.sh \
    "s/    proc_self\n    owner=\"\\\$PROC_SELF\"\n    \\(\n/    proc_self\n    owner=\"$tok\"\n    (\n/" \
    test/proc.bats 'taken down at its bound, said, and refused'
done
