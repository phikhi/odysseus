# Livraison de [125], 16/12/2026 — q2 du tri rejouée EN COPIE sur le code livré :
# le chien de garde du gate (`gate__watchdog OWNER 2 <cible>`), le shell armant tué
# aux trois instants (avant le relevé, entre relevé et prise, après la prise),
# ordonné par l'enrobage de `../triage-125/proto.sh`. Le propriétaire est lu par
# `proc_self` avant le fork, comme `gate__await` le fait. Attendu : statut 0, cible
# vivante partout ; ~40 ms avant la prise, ~1 s après.
#
#   TMPDIR=<scratchpad> bash test/run.sh .scratch/ralph-pack/sondes/livraison-125/q2-livre.bats
load /Users/philippekhill/Sites/odysseus/test/helpers/harness
load /Users/philippekhill/Sites/odysseus/test/helpers/assert
setup() { harness_setup; }
teardown() { harness_teardown; }
P=/Users/philippekhill/Sites/odysseus/.scratch/ralph-pack/sondes/triage-125

arm() {
  pack_run_bg ". $P/proto.sh
    sleep 30 &
    victim=\$!
    printf '%s\n' \"\$victim\" >\"\$S/victim.pid\"
    [ \"\$HOLD\" != releve ] || : >\"\$S/hold-releve\"
    proc_self; owner=\"\$PROC_SELF\"
    ( t0=\$(now); rc=0
      gate__watchdog \"\$owner\" 2 \"\$victim\" || rc=\$?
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
  local v; v="$(cat "$SHIM_STATE/victim.pid")"
  sleep 1
  if kill -0 "$v" 2>/dev/null; then printf 'cible   VIVANTE\n'; kill -9 "$v"; else printf 'cible   ABATTUE\n'; fi
  false
}

@test "q2-livre-a : kill AVANT le relevé" {
  export HOLD=releve; arm
  wait_for_file "$SHIM_STATE/in-releve" 200 || fail "jamais entré dans le relevé"
  kill_armer; report
}
@test "q2-livre-c : kill ENTRE relevé et prise" {
  export HOLD=take; arm
  wait_for_file "$SHIM_STATE/in-take" 200 || fail "jamais entré dans la prise"
  kill_armer; report
}
@test "q2-livre-e : kill APRÈS la prise" {
  export HOLD=none; arm
  wait_for_file "$SHIM_STATE/taken" 200 || fail "jamais pris"
  kill_armer; report
}
