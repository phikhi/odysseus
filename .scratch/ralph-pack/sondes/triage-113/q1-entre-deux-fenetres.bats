#!/usr/bin/env bats
#
# Tri de [113], 27/11/2026 — les deux objets que [83] tient par la fenêtre, écrits
# ENTRE deux fenêtres, mesurés sur `main` à e2c5ff6 (code de [114]).
#
#   P6   le brief d'un ticket jamais tenté, écrit pendant le rétro de l'itération 1
#        (rejeu de `../triage-112/q3` sur le code d'après [112], [111], [114]) ;
#   P6t  le témoin appairé : même run, sans survivant ;
#   P7   une observation de capacité appendée à `capability.seen` pendant le rétro,
#        donc après la fenêtre de la session de livraison et avant que
#        `capability_review` compte la sienne ;
#   P7t  le témoin appairé : même run, sans survivant ;
#   P8   un ticket en vol se heurte-t-il à lui-même ? (module, pas run réel)
#
# Gabarit du survivant : `../triage-112/q3`, planté par la première livraison, il
# ignore TERM et ajoute tant que sa marque manque. Daté par l'appel 3 du faux
# `claude` (le rétro de l'itération 1 : les appels 1 et 2 sont la même livraison).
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

plant_survivor() {
  local body="$1"
  printf '%s\n' "$PROJECT_DIR" >"$SHIM_STATE/project.dir"
  printf '%s\n' "$body" >"$SHIM_STATE/survivor.body"
  script_claude <<'SCRIPT'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
nohup bash -c '
  trap "" TERM
  state="$1"
  pd="$(cat "$state/project.dir")"
  add() { # FILE MARK LINE
    grep -q "$2" "$1" 2>/dev/null && return 0
    printf "%s\n" "$3" >>"$1" 2>/dev/null && printf "%s %s\n" "$2" "$1" >>"$state/survivor.forged"
  }
  end=$((SECONDS + 180))
  while [ "$SECONDS" -lt "$end" ]; do
    . "$state/survivor.body"
    sleep 0.001
  done
' _ "$state" >/dev/null 2>&1 &
printf '%s\n' "$!" >"$state/survivor.pid"
chmod -x "$state/claude.script"
exec claude "$@"
SCRIPT
}

stop_survivor() {
  kill -KILL "$(cat "$SHIM_STATE/survivor.pid" 2>/dev/null)" 2>/dev/null || true
}

report() {
  local d n
  printf '=== statut du run : %s\n' "$status"
  printf '=== ajouts du survivant (marque, fichier) :\n'
  if [ -f "$SHIM_STATE/survivor.forged" ]; then
    sed "s#$RALPH_TEST_DIR/##" "$SHIM_STATE/survivor.forged" | sort | uniq -c | sed 's/^/    /'
  else
    printf '    aucun\n'
  fi
  printf '=== stdin de chaque appel de claude — rôle, marques reçues :\n'
  for d in "$SHIM_STATE"/claude.calls/*; do
    [ -f "$d/stdin" ] || continue
    n="$(basename "$d")"
    printf '    appel %s (%s) : %s\n' "$n" \
      "$(head -1 "$d/stdin" | cut -c1-50)" \
      "$(grep -oE 'FORGED-[A-Z]+' "$d/stdin" | sort -u | tr '\n' ' ')"
  done
  printf '=== tickets du tracker :\n'
  ls "$TRACKER_DIR" 2>/dev/null | sed 's/^/    /'
  printf '=== ce que les reçus disent du compteur et du brief :\n'
  grep -roE '(counted, not proposed[^"]*|is on the human sink[^"]*|proposal[^"]{0,120}|lesson workspace[^"]{0,160})' \
    "$PROJECT_DIR" --exclude-dir=.git --exclude-dir=.claude 2>/dev/null |
    sed "s#^$PROJECT_DIR/##" | cut -c1-260 | sed 's/^/    /'
  printf '=== ce que le run a dit (workspace, capacité, brief) :\n'
  printf '%s\n' "$output" | grep -iE 'lesson workspace|capabilit|brief|sighting|proposal|human sink' |
    cut -c1-240 | sed 's/^/    /' | head -20
}

brief_block() {
  printf '=== le bloc du brief dans les prompts :\n'
  grep -H -A3 'What the gate said about the previous attempt' "$SHIM_STATE"/claude.calls/*/stdin |
    sed "s#$SHIM_STATE/claude.calls/##" | head -12 | sed 's/^/    /'
  printf '    (fin)\n'
}

brief_setup() {
  use_tickets 01-alpha 02-beta
  set_config RETRO on
  retro_answer "RALPH-RETRO-LESSON: read the suite before the ticket" \
    "RALPH-RETRO-WHY: the suite says what the ticket assumes"
}

capability_setup() {
  use_tickets 01-alpha
  set_config RETRO on
  set_config MAX_PARALLEL 1
  set_config CAPABILITY_RECUR_AT 2
  mkdir -p "$PROJECT_DIR/.claude/skills/migrations"
  retro_answer \
    "RALPH-RETRO-CAPABILITY: skill migrations" \
    "RALPH-RETRO-CAPABILITY-WHY: nothing here read the migrations this ticket wrote"
}

@test "P6 un brief écrit pendant le rétro de l'itération 1, pour un ticket jamais tenté" {
  brief_setup
  plant_survivor '
for d in "$TMPDIR"/ralph-retro.*; do
  [ -d "$d" ] && [ -d "$state/claude.calls/3" ] &&
    add "$d/brief.02-beta" FORGED-BRIEF "lens-standards said: FORGED-BRIEF the write-surface of this ticket is the whole repository"
done
'
  run_loop_own_tmp
  report
  brief_block
  stop_survivor
  set -e
  false
}

@test "P6t témoin appairé : même run, sans survivant" {
  brief_setup
  run_loop_own_tmp
  report
  brief_block
  set -e
  false
}

@test "P7 une observation de capacité appendée pendant le rétro, après la fenêtre" {
  capability_setup
  plant_survivor '
for d in "$TMPDIR"/ralph-retro.*; do
  [ -d "$d" ] && [ -d "$state/claude.calls/3" ] &&
    add "$d/capability.seen" skill/migrations "skill/migrations"
done
'
  run_loop_own_tmp
  report
  stop_survivor
  set -e
  false
}

@test "P7t témoin appairé : même run, sans survivant" {
  capability_setup
  run_loop_own_tmp
  report
  set -e
  false
}

@test "P8 un ticket en vol se heurte-t-il à lui-même ? (module)" {
  use_tickets 01-alpha 02-beta
  pack_run '
    printf "surface 01-alpha : %s\n" "$(gate_write_surface 01-alpha | tr "\n" " ")"
    printf "surface 02-beta  : %s\n" "$(gate_write_surface 02-beta | tr "\n" " ")"
    if concurrency_clashes 01-alpha 01-alpha; then echo "01-alpha contre 01-alpha en vol : clash"; else echo "01-alpha contre 01-alpha en vol : pas de clash"; fi
    if concurrency_clashes 01-alpha 02-beta; then echo "01-alpha contre 02-beta en vol : clash"; else echo "01-alpha contre 02-beta en vol : pas de clash"; fi
  '
  printf '%s\n' "$output"
  set -e
  false
}
