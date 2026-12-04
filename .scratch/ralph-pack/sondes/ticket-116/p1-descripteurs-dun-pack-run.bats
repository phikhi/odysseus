#!/usr/bin/env bats
# Livraison de [116], 04/12/2026. Instrument : quels numéros ≥ 10 un `pack_run` de
# la suite tient déjà, avec et sans redirection posée sur l'appel d'une fonction
# — pour choisir où le gate ouvre les canaux de ses branches.
load ../../../../test/helpers/harness
load ../../../../test/helpers/assert
setup() { harness_setup; }
teardown() { harness_teardown; }
@test "P1 fds d'un pack_run, nus puis sous redirection d'un appel de fonction" {
  pack_run 'f() { /usr/sbin/lsof -a -p $$ -d 0-255 -F f | grep "^f" | tr "\n" " "; echo; }
    printf "nu: "; f
    printf "sous >/dev/null 2>&1: "; f >"$RALPH_SHIM_STATE/x" 2>&1; cat "$RALPH_SHIM_STATE/x"'
  printf '%s\n' "$output"
  set -e
  false
}
