#!/usr/bin/env bats
#
# Livraison de [114], 26/11/2026 — une fois les prompts rendus par `printf`, quels
# heredocs un run fait-il encore ? Deux témoins appairés en dépendent : celui du test
# de [108] (`gate.bats`, « it found the heredocs this run still makes — the prose »)
# et celui que l'AC de [114] demandait (`spy.seen` non vide).
#
# L'espion reçoit un seul marqueur témoin `+` (vide après le `+`) : il note dans
# `spy.witness` TOUT heredoc qu'il lit, sans en réécrire aucun. On imprime la première
# ligne de chacun. Lancer seul (`bash test/run.sh <sonde> </dev/null`) : l'espion voit
# les heredocs de tout process de l'utilisateur.
#
# Instrument, pas test : chaque cas finit par un `false` volontaire.

load ../../../../test/helpers/harness
load ../../../../test/helpers/assert

setup() {
  harness_setup
}

teardown() {
  harness_teardown
}

probe_ignore_paths() {
  local pattern
  for pattern in "$@"; do
    printf '%s\n' "$pattern" >>"$PROJECT_DIR/.gitignore"
  done
  harness__commit "test: the project ignores $*"
}

probe_session_writing() {
  local target
  {
    printf '#!/usr/bin/env bash\n'
    for target in "$@"; do
      printf 'mkdir -p "$(dirname %s)" && printf "written\\n" >>%s\n' "$target" "$target"
    done
    printf '%s\n' \
      "echo '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"num_turns\":1,\"total_cost_usd\":0.02}'"
  } | script_claude
}

probe_report() {
  printf '=== statut du run : %s\n' "$1"
  printf '=== fichiers ouverts (spy.seen) : %s\n' "$(wc -l <"$RALPH_TEST_DIR/spy.seen" 2>/dev/null | tr -d ' ')"
  printf '=== heredocs lus, première ligne non vide de chacun :\n'
  awk '/^--- \/var\/tmp/ { want = 1; next } want && NF { print "    " substr($0, 1, 70); want = 0 }' \
    "$RALPH_TEST_DIR/spy.witness" 2>/dev/null | sort | uniq -c
}

@test "Q1a le run du test de [108] (session scriptée, chemin gardé)" {
  [ "$(uname -s)" = Darwin ] || skip "darwin seulement"
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config GUARDED_PATHS '.claude
assets
vendor'
  probe_ignore_paths 'assets/' 'vendor/'
  probe_session_writing vendor/rogue
  heredoc_spy 120 +

  run_loop
  kill -KILL "$PACK_BG_PID" 2>/dev/null || true
  probe_report "$status"
  false
}

@test "Q1b un run entier : livraison, cinq lentilles, rétro, gate de valeur" {
  [ "$(uname -s)" = Darwin ] || skip "darwin seulement"
  use_tickets 01-alpha
  set_config RETRO on
  set_config LENSES "$(config_default LENSES)"
  heredoc_spy 120 +

  run_loop_own_tmp
  kill -KILL "$PACK_BG_PID" 2>/dev/null || true
  probe_report "$status"
  printf '=== appels claude : %s\n' "$(claude_call_count)"
  false
}
