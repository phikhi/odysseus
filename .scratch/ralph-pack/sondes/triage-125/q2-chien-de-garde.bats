# Tri de [125], 16/12/2026 — q2 : le chien de garde du gate (gate__watchdog, 2 s),
# les trois instants d'un kill -9 du shell armant, ordonnés par un marqueur :
#   releve : avant le relevé du parent de ses cibles (gate.sh:4333) ;
#   take   : entre le relevé et la prise du propriétaire (proc_countdown, l. 4339) ;
#   none   : après la prise (`taken` écrit par le délai).
# Code actuel contre prototype B (propriétaire passé par le shell armant).
# Observé : statut du chien de garde, sa durée, la cible (`sleep 30`) encore vivante ?
#
#   TMPDIR=<scratchpad> bash test/run.sh .scratch/ralph-pack/sondes/triage-125/q2-chien-de-garde.bats
load /Users/philippekhill/Sites/odysseus/test/helpers/harness
load /Users/philippekhill/Sites/odysseus/test/helpers/assert
setup() { harness_setup; }
teardown() { harness_teardown; }
P=/Users/philippekhill/Sites/odysseus/.scratch/ralph-pack/sondes/triage-125

arm() {
  export VARIANT="$1"
  pack_run_bg ". $P/proto.sh
    sleep 30 &
    victim=\$!
    printf '%s\n' \"\$victim\" >\"\$S/victim.pid\"
    [ \"\$HOLD\" != releve ] || : >\"\$S/hold-releve\"
    if [ \"\$VARIANT\" = b ]; then proc_self; owner=\"\$PROC_SELF\"; fi
    ( t0=\$(now); rc=0
      if [ \"\$VARIANT\" = b ]; then gate__watchdog_b \"\$owner\" 2 \"\$victim\" || rc=\$?
      else gate__watchdog 2 \"\$victim\" || rc=\$?; fi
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
  if kill -0 "$v" 2>/dev/null; then printf 'cible   VIVANTE\n'; kill -9 "$v"; else printf 'cible   ABATTUE\n'; fi
  false
}

@test "q2a actuel : kill AVANT le relevé" {
  export HOLD=releve; arm actuel
  wait_for_file "$SHIM_STATE/in-releve" 200 || fail "jamais entré dans le relevé"
  kill_armer; report
}
@test "q2b prototype B : kill AVANT le relevé" {
  export HOLD=releve; arm b
  wait_for_file "$SHIM_STATE/in-releve" 200 || fail "jamais entré dans le relevé"
  kill_armer; report
}
@test "q2c actuel : kill ENTRE relevé et prise" {
  export HOLD=take; arm actuel
  wait_for_file "$SHIM_STATE/in-take" 200 || fail "jamais entré dans la prise"
  kill_armer; report
}
@test "q2d prototype B : kill ENTRE relevé et prise" {
  export HOLD=take; arm b
  wait_for_file "$SHIM_STATE/in-take" 200 || fail "jamais entré dans la prise"
  kill_armer; report
}
@test "q2e actuel : kill APRÈS la prise" {
  export HOLD=none; arm actuel
  wait_for_file "$SHIM_STATE/taken" 200 || fail "jamais pris"
  kill_armer; report
}
@test "q2f prototype B : kill APRÈS la prise" {
  export HOLD=none; arm b
  wait_for_file "$SHIM_STATE/taken" 200 || fail "jamais pris"
  kill_armer; report
}
