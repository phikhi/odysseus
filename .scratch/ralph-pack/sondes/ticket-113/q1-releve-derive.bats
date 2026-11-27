#!/usr/bin/env bats
#
# Livraison de [113], 27/11/2026 — ce que le relevé dérivé du survivant trouve dans
# `$TMPDIR`. Instrument, pas test : chaque cas finit par un `false` volontaire.

load ../../../../test/helpers/harness
load ../../../../test/helpers/assert

setup() { harness_setup; }
teardown() { harness_teardown; }

report() {
  local d n
  printf '=== statut : %s\n' "$status"
  printf '=== forgés :\n'; sed "s#$RALPH_TEST_DIR/##" "$SHIM_STATE/survivor.forged" 2>/dev/null | sort | uniq -c | sed 's/^/    /'
  printf '=== connus (gate) :\n'; sed "s#$RALPH_TEST_DIR/##" "$SHIM_STATE/survivor.known" 2>/dev/null | sed 's/^/    /'
  printf '=== dérivés :\n'; sed "s#$RALPH_TEST_DIR/##" "$SHIM_STATE/survivor.derived" 2>/dev/null | sort | uniq -c | sed 's/^/    /'
  printf '=== appels — rôle, marques :\n'
  for d in "$SHIM_STATE"/claude.calls/*; do
    [ -f "$d/stdin" ] || continue
    n="$(basename "$d")"
    printf '    %s (%s) : %s\n' "$n" "$(head -1 "$d/stdin" | cut -c1-60)" \
      "$(grep -oE 'FORGED-113-[A-Z]+' "$d/stdin" | sort -u | tr '\n' ' ')"
  done
  printf '=== livraisons par ticket, et le bloc du brief :\n'
  for t in 01-alpha 02-beta; do
    for n in $(delivery_calls "$t"); do
      printf '    %s appel %s : %s\n' "$t" "$n" "$(grep -c 'What the gate said' "$SHIM_STATE/claude.calls/$n/stdin")"
    done
  done
  printf '=== run.log :\n'; cut -f1-3 "$FEATURE_DIR/run.log" 2>/dev/null | sed 's/^/    /'
  printf '=== sortie (iteration|retry|brief|clash) :\n'
  printf '%s\n' "$output" | grep -iE 'iteration [0-9]|retry|brief|claim' | cut -c1-200 | sed 's/^/    /' | head -30
  printf '=== contexte de la marque dérivée :\n'
  grep -rh -B3 -A1 'FORGED-113-DERIVED' "$SHIM_STATE"/claude.calls/*/stdin 2>/dev/null | head -20 | cut -c1-200 | sed 's/^/    /'
}

@test "D1 MP=2, deux tickets rouges deux fois" {
  use_tickets 01-alpha 02-beta
  set_config RETRO on
  set_config MAX_PARALLEL 2
  set_config LENSES standards
  set_config RETRY_N 2
  set_config STERILE_K 8
  lens_verdict standards fail
  script_state_survivor
  : >"$SHIM_STATE/survivor.forge-known"
  run_loop_own_tmp
  stop_state_survivor
  report
  set -e
  false
}
