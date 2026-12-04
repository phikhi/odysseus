#!/usr/bin/env bats
# Livraison de [116], 04/12/2026. Instrument (DoD 3, « que se passe-t-il si la
# session émet 20 Mo ») : une branche rouge dont la sortie fait 20 Mo, en 250 000
# lignes puis en UNE ligne, lue une fois sur son canal et passée en texte. On lit
# la durée du run, ce que la console a reçu (lignes, octets), et ce que le reçu a
# gardé. `false` final volontaire : rc=1 attendu.
load ../../../../test/helpers/harness
load ../../../../test/helpers/assert
setup() { harness_setup; }
teardown() { harness_teardown; }

report() {
  local r="$PROJECT_DIR/receipts/$RALPH_TEST_FEATURE/01-alpha.md"
  printf '=== statut %s, durée %ss\n' "$status" "$1"
  printf '=== console : %s lignes du test, %s octets de sortie au total\n' \
    "$(printf '%s\n' "$output" | grep -c 'xxxx')" "$(printf '%s' "$output" | wc -c | tr -d ' ')"
  printf '=== reçu : %s octets, %s lignes du test, en-tête : %s\n' \
    "$(wc -c <"$r" 2>/dev/null | tr -d ' ')" "$(grep -c 'xxxx' "$r" 2>/dev/null)" \
    "$(grep -o 'the first [0-9]* line(s) of [0-9]*' "$r" 2>/dev/null)"
  printf '%s\n' "$output" | grep -E 'tests=|could not' | cut -c1-200
}

@test "P2a 20 Mo en 250 000 lignes de 80 octets" {
  use_tickets 01-alpha
  set_config RETRY_N 0
  set_config LENSES ''
  set_config TEST_CMD 'awk "BEGIN { for (i = 0; i < 250000; i++) printf \"%079d\n\", i }" | sed "s/^/xxxx/"; exit 1'
  local t0=$SECONDS
  run_loop
  report "$((SECONDS - t0))"
  set -e
  false
}

@test "P2b 20 Mo en une seule ligne" {
  use_tickets 01-alpha
  set_config RETRY_N 0
  set_config LENSES ''
  set_config TEST_CMD 'printf xxxx; head -c 20000000 /dev/zero | tr "\0" a; printf "\n"; exit 1'
  local t0=$SECONDS
  run_loop
  report "$((SECONDS - t0))"
  set -e
  false
}
