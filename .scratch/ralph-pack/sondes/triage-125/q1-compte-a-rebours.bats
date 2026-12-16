# Tri de [125], 16/12/2026 — q1 : le compte à rebours seul, kill du shell armant
# AVANT ou APRÈS la prise du propriétaire, ordonné par un marqueur et non par le
# minutage ; code actuel (le délai DÉCOUVRE son propriétaire) contre prototype B
# (le shell armant le PASSE). Délai de 5 s : rc 0 = « a servi son temps » = l'appelant
# TIRERAIT. Microbats n'imprime que sur échec : chaque test finit par `false`.
#
#   TMPDIR=<scratchpad> bash test/run.sh .scratch/ralph-pack/sondes/triage-125/q1-compte-a-rebours.bats
load /Users/philippekhill/Sites/odysseus/test/helpers/harness
load /Users/philippekhill/Sites/odysseus/test/helpers/assert
setup() { harness_setup; }
teardown() { harness_teardown; }
P=/Users/philippekhill/Sites/odysseus/.scratch/ralph-pack/sondes/triage-125

arm() {
  # $1 = actuel|b
  export VARIANT="$1"
  pack_run_bg ". $P/proto.sh
    if [ \"\$VARIANT\" = b ]; then proc_self; owner=\"\$PROC_SELF\"; fi
    ( t0=\$(now); rc=0
      if [ \"\$VARIANT\" = b ]; then proc_countdown_b \"\$owner\" 5 || rc=\$?
      else proc_countdown 5 || rc=\$?; fi
      printf 'fini    %s rc=%s (armé à %s)\n' \"\$(now)\" \"\$rc\" \"\$t0\" >>\"\$S/trace\"
      : >\"\$S/done\" ) &
    wait"
}
kill_armer() {
  printf 'kill    %s armant=%s\n' "$(perl -MTime::HiRes=time -e 'printf q(%.3f), time')" "$PACK_BG_PID" >>"$SHIM_STATE/trace"
  kill -9 "$PACK_BG_PID"
  wait "$PACK_BG_PID" 2>/dev/null || true
  PACK_BG_PID=""
  : >"$SHIM_STATE/killed"
}
report() {
  wait_for_file "$SHIM_STATE/done" 200 || printf 'pas revenu en 10 s\n'
  cat "$SHIM_STATE/trace"
  false
}

@test "q1a actuel : kill AVANT la prise" {
  export HOLD=take; arm actuel
  wait_for_file "$SHIM_STATE/in-take" 200 || fail "jamais entré dans la prise"
  kill_armer; report
}
@test "q1b prototype B : kill AVANT la prise" {
  export HOLD=take; arm b
  wait_for_file "$SHIM_STATE/in-take" 200 || fail "jamais entré dans la prise"
  kill_armer; report
}
@test "q1c actuel : kill APRÈS la prise" {
  export HOLD=none; arm actuel
  wait_for_file "$SHIM_STATE/taken" 200 || fail "jamais pris"
  kill_armer; report
}
@test "q1d prototype B : kill APRÈS la prise" {
  export HOLD=none; arm b
  wait_for_file "$SHIM_STATE/taken" 200 || fail "jamais pris"
  kill_armer; report
}
@test "q1e coût : proc_self, proc_parent_of, une prise (x50 chacun)" {
  export HOLD=none
  pack_run_bg ". $P/proto.sh
    t0=\$(now); i=0; while [ \$i -lt 50 ]; do proc_self; i=\$((i+1)); done; t1=\$(now)
    i=0; while [ \$i -lt 50 ]; do x=\$(orig_proc_parent_of \$\$); i=\$((i+1)); done; t2=\$(now)
    i=0; while [ \$i -lt 50 ]; do ( orig_proc_owner_take ); i=\$((i+1)); done; t3=\$(now)
    printf 'proc_self      %s ms/appel\n' \$(perl -e \"printf q(%.1f), (\$t1-\$t0)*1000/50\") >>\"\$S/trace\"
    printf 'proc_parent_of %s ms/appel\n' \$(perl -e \"printf q(%.1f), (\$t2-\$t1)*1000/50\") >>\"\$S/trace\"
    printf 'prise complète %s ms/appel (fork du sous-shell compris)\n' \$(perl -e \"printf q(%.1f), (\$t3-\$t2)*1000/50\") >>\"\$S/trace\"
    : >\"\$S/done\""
  wait_for_file "$SHIM_STATE/done" 400 || printf 'pas fini\n'
  cat "$SHIM_STATE/trace"; false
}
