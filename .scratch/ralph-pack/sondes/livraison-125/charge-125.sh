#!/usr/bin/env bash
# [125] AC « sous charge » : les tests réécrits et leurs mutations, 5 tours, sous
# 12 `yes >/dev/null` (tués à la sortie), chaque commande seule. Copie wt-mut.
S=/private/tmp/claude-501/s/836286473637/scratchpad
W="$S/wt-mut"
rsync -a --exclude .scratch --exclude .git /Users/philippekhill/Sites/odysseus/ "$W/"
cd "$W" || exit 2
pids=''
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do yes >/dev/null & pids="$pids $!"; done
trap 'kill $pids 2>/dev/null' EXIT INT TERM
sleep 5
uptime
for round in 1 2 3 4 5; do
  printf -- '--- tour %s\n' "$round"
  printf 'proc  : %s\n' "$(TMPDIR="$S/tmp-mut" perl -e 'alarm shift; exec @ARGV' 300 bash test/run.sh test/proc.bats -f 'deadline|handed no owner' 2>&1 | tail -1)"
  printf 'gate  : %s\n' "$(TMPDIR="$S/tmp-mut" perl -e 'alarm shift; exec @ARGV' 300 bash test/run.sh test/gate.bats -f 'run that armed it is gone' 2>&1 | tail -1)"
  for m in \
    '125 a deadline discovers its owner again' \
    "125 the gate's deadline discovers its owner again" \
    '36 a deadline fires for a run that is gone' \
    '36 a countdown serves out a run that is gone' \
    '44 an owner nobody can read is taken all the same'; do
    printf '%s\n' "$(TMPDIR="$S/tmp-mut" perl -e 'alarm shift; exec @ARGV' 300 bash test/mutate.sh -f "$m" 2>&1 | head -1)"
  done
done
uptime
