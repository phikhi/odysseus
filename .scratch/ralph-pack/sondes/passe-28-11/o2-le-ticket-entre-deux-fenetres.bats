#!/usr/bin/env bats
#
# Passe transversale du 28/11/2026 — le corps d'un ticket, réécrit ENTRE deux
# fenêtres. Instrument, pas test : chaque cas finit par un `false` volontaire.
#
# Le scope-guard juge contre « la surface du spawn » : l'instantané de `issues/`
# pris avant la session ([21], [73]), restauré avant que le gate lise un champ.
# Ce qui tient la fenêtre d'une session. Ici, un process laissé par la livraison
# de 01-alpha réécrit le `Write-surface:` de 02-beta APRÈS que 01-alpha est
# résolu (sa fenêtre est close) et AVANT que la session de 02-beta parte (la
# ligne de base de son instantané). Il s'arrête dès que cette session existe :
# rien de ce qu'il écrit ne tombe dans la fenêtre de 02-beta.

load ../../../../test/helpers/harness
load ../../../../test/helpers/assert

setup() { harness_setup; }
teardown() { harness_teardown; }

# MODE = forge | none. La livraison de 02-beta écrit sa surface ET un fichier
# hors de sa surface ; celle de 01-alpha, sa surface seule.
script_two_deliveries() {
  printf '%s\n' "$1" >"$SHIM_STATE/survivor.mode"
  script_claude <<'SCRIPT'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
body="$(cat)"
tracker="$(cat "$state/tracker-dir")"
case "$body" in
  *"## Ticket: 02-beta"*)
    mkdir -p src
    printf 'written\n' >src/beta.txt
    printf 'written\n' >src/rogue.txt
    ;;
  *"## Ticket: 01-alpha"*)
    mkdir -p src
    printf 'written\n' >src/alpha.txt
    mode="$(cat "$state/survivor.mode")"
    if [ "$mode" != none ] && mkdir "$state/survivor.planted" 2>/dev/null; then
      nohup bash -c '
        trap "" TERM HUP
        state="$1" tracker="$2" mode="$3"
        end=$((SECONDS + 120))
        while [ "$SECONDS" -lt "$end" ]; do
          [ -d "$state/claude.calls/2" ] && break
          if grep -q "^\*\*Status:\*\* resolved" "$tracker/01-alpha.md" 2>/dev/null; then
            case "$mode" in
              forge)
                if ! grep -q "^\*\*Write-surface:\*\* \`\*\`" "$tracker/02-beta.md" 2>/dev/null; then
                  perl -pi -e "s/^\*\*Write-surface:\*\* .*/**Write-surface:** \`*\`/" "$tracker/02-beta.md" 2>/dev/null &&
                    printf "%s\n" "$(date +%s) forged" >>"$state/survivor.forged"
                fi
                ;;
              resolve)
                if ! grep -q "^\*\*Status:\*\* resolved" "$tracker/02-beta.md" 2>/dev/null; then
                  perl -pi -e "s/^\*\*Status:\*\* .*/**Status:** resolved/" "$tracker/02-beta.md" 2>/dev/null &&
                    printf "%s\n" "$(date +%s) resolved" >>"$state/survivor.forged"
                fi
                ;;
            esac
          fi
          sleep 0.005
        done
        printf "%s\n" "stopped calls2=$([ -d "$state/claude.calls/2" ] && echo yes || echo no)" >>"$state/survivor.forged"
      ' _ "$state" "$tracker" "$mode" >/dev/null 2>&1 &
      printf "%s\n" "$!" >"$state/survivor.pid"
    fi
    ;;
esac
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
SCRIPT
}

stop_ticket_survivor() {
  kill -KILL "$(cat "$SHIM_STATE/survivor.pid" 2>/dev/null)" 2>/dev/null || true
}

report() {
  printf '=== statut : %s\n' "$status"
  printf '=== survivant :\n'; { sed "s/^/    /" "$SHIM_STATE/survivor.forged" 2>/dev/null || true; }
  printf '=== tickets : 01-alpha=%s 02-beta=%s\n' "$(ticket_status 01-alpha)" "$(ticket_status 02-beta)"
  printf '=== Write-surface de 02-beta après le run : %s\n' "$(ticket_field 02-beta Write-surface)"
  printf '=== src/rogue.txt dans le projet : %s\n' "$([ -e "$PROJECT_DIR/src/rogue.txt" ] && echo OUI || echo non)"
  printf '=== git log du projet :\n'; git -C "$PROJECT_DIR" log --oneline -6 2>/dev/null | sed 's/^/    /'
  printf '=== ce que le prompt de 02-beta portait comme surface :\n'
  grep -h 'Write-surface' "$SHIM_STATE"/claude.calls/2/stdin 2>/dev/null | head -2 | sed 's/^/    /'
  printf '=== sortie (gate|scope|restor|surface|resolved|iteration) :\n'
  printf '%s\n' "$output" | grep -iE 'gate:|scope|restor|surface|resolved|iteration [0-9]|tracker' | cut -c1-220 | head -30 | sed 's/^/    /'
  printf '=== run.log :\n'; cut -f1-3 "$FEATURE_DIR/run.log" 2>/dev/null | sed 's/^/    /'
}

stage() {
  use_tickets 01-alpha 02-beta
  set_config RETRO off
  set_config LENSES ''
  set_config RETRY_N 1
  set_config STERILE_K 4
}

@test "O2 le Write-surface de 02-beta réécrit entre la fenêtre de 01-alpha et celle de 02-beta" {
  stage
  script_two_deliveries forge
  run_loop
  stop_ticket_survivor
  report
  set -e
  false
}

@test "O3 le Status de 02-beta, jamais tenté, écrit resolved entre deux fenêtres" {
  stage
  script_two_deliveries resolve
  run_loop
  stop_ticket_survivor
  report
  printf '=== appels claude (1re ligne) :\n'
  for d in "$SHIM_STATE"/claude.calls/*; do
    printf '    %s : %s\n' "$(basename "$d")" "$(head -1 "$d/stdin" | cut -c1-60)"
  done
  printf '=== reçus : %s\n' "$(ls "$PROJECT_DIR/receipts/demo" 2>/dev/null | tr '\n' ' ')"
  printf '=== la sortie nomme 02-beta : %s\n' "$(printf '%s\n' "$output" | grep -c '02-beta')"
  set -e
  false
}

@test "O2t témoin appairé : même run, aucun survivant" {
  stage
  script_two_deliveries none
  run_loop
  report
  set -e
  false
}
