# Livraison de [125], 16/12/2026 — q1 du tri rejouée EN COPIE sur le code livré :
# le compte à rebours seul (`proc_countdown OWNER 5`), le shell armant tué AVANT ou
# APRÈS la prise, ordonné par l'enrobage de `../triage-125/proto.sh` (HOLD=take /
# none). Le propriétaire est celui que le shell armant lit par `proc_self` avant le
# fork — le vrai code, plus le prototype B. Attendu : rc 1 partout, ~40 ms avant la
# prise, ~1 s après. Microbats n'imprime que sur échec : chaque test finit par `false`.
#
#   R=<racine> ; TMPDIR=<scratchpad> bash $R/test/run.sh .scratch/ralph-pack/sondes/livraison-125/q1-livre.bats
#
# R = l'arbre dont on charge le harnais (donc le pack) : la ligne `load` ci-dessous.
load /Users/philippekhill/Sites/odysseus/test/helpers/harness
load /Users/philippekhill/Sites/odysseus/test/helpers/assert
setup() { harness_setup; }
teardown() { harness_teardown; }
P=/Users/philippekhill/Sites/odysseus/.scratch/ralph-pack/sondes/triage-125

arm() {
  pack_run_bg ". $P/proto.sh
    proc_self; owner=\"\$PROC_SELF\"
    ( t0=\$(now); rc=0
      proc_countdown \"\$owner\" 5 || rc=\$?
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

@test "q1-livre-a : kill AVANT la prise" {
  export HOLD=take; arm
  wait_for_file "$SHIM_STATE/in-take" 200 || fail "jamais entré dans la prise"
  kill_armer; report
}
@test "q1-livre-c : kill APRÈS la prise" {
  export HOLD=none; arm
  wait_for_file "$SHIM_STATE/taken" 200 || fail "jamais pris"
  kill_armer; report
}
