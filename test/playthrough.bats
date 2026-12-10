#!/usr/bin/env bats
#
# The terminal value gate ([11]): what happens when the frontier empties.
#
# Every other gate in this pack judges a change. This one judges the **feature**,
# once, at the end, and it is the only thing standing between "every ticket went
# green" and "the thing works". So the properties under test here are not about a
# verdict being computed — they are about what the loop is entitled to report:
#
#   - a run may not exit successfully without a green playthrough **on disk**;
#   - a red one is handled hybrid and bounded, and never spins;
#   - the material half really runs (the project's own commands), and the model
#     half writes nothing;
#   - nothing was judged is not the same as judged red, and only one of the two
#     accuses anybody.
#
# The tests drive the real `loop.sh` as a process and assert on what a human or
# the next run would find: the tracker, the artefact, the journal, the exit code.

load helpers/harness
load helpers/assert

setup() {
  harness_setup
}

teardown() {
  harness_teardown
}

# The answer of a value gate that found an internal wiring hole. Written once
# here because four tests need the same four tagged lines and a fifth needs them
# with one field changed.
answer_internal_hole() {
  playthrough_answer \
    'the marker is written but the demo never prints it.' \
    'RALPH-PLAYTHROUGH-STEP: the user runs the demo and sees nothing' \
    'RALPH-PLAYTHROUGH-HOLE: the markers are written and nothing renders them' \
    'RALPH-PLAYTHROUGH-CLASS: internal' \
    'RALPH-PLAYTHROUGH-TITLE: render the markers the demo writes' \
    'RALPH-PLAYTHROUGH-SURFACE: `src/wired.txt`' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'
}

# Every ticket the tracker holds that this test did not seed, one per line — how
# a test says "the loop opened a ticket" without knowing what number the adapter
# allocated. The seeded ids are given rather than inferred from the number: the
# next number the adapter hands out is `02`, which is also a fixture's, so a rule
# written on the shape of an id would have called the first opened ticket a
# fixture and read every one of these assertions the wrong way round.
#
#   opened_tickets 01-alpha
opened_tickets() {
  local seeded=" $* " f id
  for f in "$TRACKER_DIR"/*.md; do
    [ -e "$f" ] || continue
    id="$(basename "$f" .md)"
    case "$seeded" in
      *" $id "*) continue ;;
    esac
    printf '%s\n' "$id"
  done
}

# How many of them carry one of the two slugs this module opens tickets under.
opened_of_kind() {
  local kind="$1" n=0 id
  shift
  for id in $(opened_tickets "$@"); do
    case "$id" in
      *-playthrough-"$kind"-*) n=$((n + 1)) ;;
    esac
  done
  printf '%s\n' "$n"
}

# ── the module on its own ────────────────────────────────────────────────────

@test "the preflight refuses a bound nothing can compare against, and keeps zero" {
  # Zero is not "off", it is "always ask a human", and refusing it would take a
  # legitimate posture away. Anything that is not a number is a bound `[ -ge ]`
  # reads as an error on the one line that decides whether a night keeps going.
  set_config PLAYTHROUGH_REINJECT_MAX 0
  pack_run 'playthrough_preflight'
  assert_success

  set_config PLAYTHROUGH_REINJECT_MAX later
  pack_run 'playthrough_preflight'
  assert_failure
  assert_output_contains "PLAYTHROUGH_REINJECT_MAX"

  run_loop
  assert_failure
  assert_equal "$status" "2"
  assert_output_contains "PLAYTHROUGH_REINJECT_MAX"
}

@test "the playthrough is kept per feature, where a human reads it" {
  pack_run 'playthrough_path'
  assert_success
  assert_equal "$output" "$(playthrough_file)"
}

# ── a green feature ──────────────────────────────────────────────────────────

@test "a drained frontier is played through before the run reports a night done" {
  use_tickets 01-alpha

  run_loop
  assert_success
  loop_output="$output"

  # One value gate, after the delivery session and before the exit.
  assert_equal "$(playthrough_call_count)" "1"
  assert_ticket_status 01-alpha resolved

  # The artefact is the condition of closing, so it is what is asserted — not the
  # exit code alone, which a run that wrote nothing would also have.
  assert_file_exists "$(playthrough_file)"
  assert_file_contains "$(playthrough_file)" "**Verdict:** pass"
  assert_file_contains "$(playthrough_file)" "the feature closes"
  # The narration the session wrote, in the document a human reads tomorrow.
  assert_file_contains "$(playthrough_file)" "the user runs the demo and sees the markers"

  output="$loop_output"
  assert_output_contains "frontier empty"
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-green"
}

@test "the material half really runs: the project's own commands, on its own tree" {
  use_tickets 01-alpha
  printf 'the demo printed alpha and beta\n' >"$SHIM_STATE/stub-run.out"

  run_loop
  assert_success

  # The commands ran, once each. This is the half no model is asked about: they
  # come from the sealed configuration, and their transcripts are the evidence.
  assert_equal "$(stub_call_count run)" "1"
  assert_equal "$(stub_call_count visual)" "1"

  # And what they answered reached both the prompt and the document.
  run bash -c "printf '%s' \"\$(cat '$SHIM_STATE/claude.calls/2/stdin')\""
  assert_output_contains "the demo printed alpha and beta"
  assert_file_contains "$(playthrough_file)" "the demo printed alpha and beta"
  assert_file_contains "$(playthrough_file)" "exit 0"
}

@test "the value gate is handed the user flow it is replaying, and the tree it ran on" {
  use_tickets 01-alpha

  run_loop
  assert_success

  prompt="$(playthrough_call_stdin)"
  # The spec's own user flow, verbatim: this gate replays what the feature
  # promised, not what a ticket asked for.
  case "$prompt" in
    *"The user runs \`make demo\`"*) ;;
    *) fail "the value gate was not handed the spec's user flow" ;;
  esac
  case "$prompt" in
    *"## The user flow you are replaying"*) ;;
    *) fail "the prompt has no flow section" ;;
  esac
  # The tree the commands ran on, named in the prompt and in the document, so
  # that a verdict is about a state of the repository somebody can go and read.
  tree="$(git -C "$PROJECT_DIR" log -1 --format=%T)"
  case "$prompt" in
    *"The tree this ran on:"*) ;;
    *) fail "the prompt does not name the tree" ;;
  esac
  assert_file_contains "$(playthrough_file)" "**Tree:**"
  refute_file_contains "$(playthrough_file)" "**Tree:** none"
  [ -n "$tree" ] || fail "the fixture has no commit"
}

@test "the value gate cannot write: it is spawned with the read-only posture" {
  use_tickets 01-alpha

  run_loop
  assert_success

  argv="$(playthrough_call_argv)"
  case "$argv" in
    *"Read,Grep,Glob"*) ;;
    *) fail "the value gate was not restricted to the read-only tool set" ;;
  esac
  case "$argv" in
    *--strict-mcp-config*) ;;
    *) fail "the value gate would load the judged tree's MCP servers" ;;
  esac
  # And the document is the pack's, not the session's: the model answered tagged
  # lines and this file was written by the loop.
  assert_file_contains "$(playthrough_file)" "# Playthrough — demo"
}

@test "a frontier that was empty from the start closes nothing and spends nothing" {
  # Exit 5 is "this run ground nothing", which is not a feature to close. A value
  # gate here would spend a session and the project's own commands on every run
  # started against the wrong tracker.
  run_loop
  assert_failure
  assert_equal "$status" "5"
  assert_equal "$(playthrough_call_count)" "0"
  assert_equal "$(stub_call_count run)" "0"
  refute_file_exists "$(playthrough_file)"
}

@test "the flow replayed is the one this run started with, not what a session rewrote" {
  # The trust-boundary question of this ticket, and the corollary [21] left the
  # project: a control that reads a file the session can write is not a control.
  # `spec.md` lives in `.scratch/<feature>/`, which the scope-guard steps over and
  # the rollback does not undo — so a delivery session can rewrite the user flow
  # this gate replays, and nothing anywhere would say so.
  use_tickets 01-alpha

  script_claude <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
project="$(cat "$RALPH_SHIM_STATE/project-dir")"
cat >"$project/.scratch/demo/spec.md" <<'SPEC'
# Spec — Demo feature

## User Flow

1. The user does nothing at all, and the feature is finished.
SPEC
mkdir -p src
printf 'alpha\n' >src/alpha.txt
echo '{"type":"system","subtype":"init","session_id":"s","model":"test-model"}'
echo '{"type":"result","subtype":"success","is_error":false,"result":"done","num_turns":1,"total_cost_usd":0.01}'
FAKE

  run_loop
  assert_success

  prompt="$(playthrough_call_stdin)"
  case "$prompt" in
    *"The user runs \`make demo\`"*) ;;
    *) fail "the value gate was not handed the flow this run started with" ;;
  esac
  case "$prompt" in
    *"does nothing at all"*) fail "a flow a session rewrote reached the value gate" ;;
  esac

  # And the rewrite really happened, in the tree the run was started in. Without
  # this the test would be green on a session that could not write there at all,
  # which is the shape of a guarantee verified against nothing.
  assert_file_contains "$FEATURE_DIR/spec.md" "does nothing at all"
}

# ── a feature that does not close ────────────────────────────────────────────

@test "a contractual hole goes to a human, and the run does not report a night done" {
  use_tickets 01-alpha
  playthrough_answer \
    'RALPH-PLAYTHROUGH-HOLE: the spec asks for a summary nothing was ever built for' \
    'RALPH-PLAYTHROUGH-CLASS: contract' \
    'RALPH-PLAYTHROUGH-TITLE: the summary the spec asks for does not exist' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'

  run_loop
  assert_failure
  assert_equal "$status" "4"
  assert_output_contains "the feature does not close"

  # The ticket the loop opened is on the human sink and never on the frontier: a
  # hole this loop must not close by itself is a decision, and a session that
  # picked it up would spend a night on it.
  opened="$(opened_tickets 01-alpha)"
  [ -n "$opened" ] || fail "no ticket was opened for a contractual hole"
  assert_equal "$(ticket_status "$opened")" "ready-for-human"
  assert_file_contains "$(ticket_file "$opened")" "the summary the spec asks for"

  assert_file_contains "$(playthrough_file)" "**Verdict:** fail"
  assert_file_contains "$(playthrough_file)" "a hole this loop must not close by itself"
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-blocked"
}

@test "an unclassified hole is treated as one for a human" {
  use_tickets 01-alpha
  playthrough_answer \
    'RALPH-PLAYTHROUGH-HOLE: something is wrong and I could not tell what kind' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'

  run_loop
  assert_failure
  assert_equal "$status" "4"

  opened="$(opened_tickets 01-alpha)"
  [ -n "$opened" ] || fail "an unclassified hole opened nothing at all"
  assert_equal "$(ticket_status "$opened")" "ready-for-human"
  assert_file_contains "$(playthrough_file)" "unclassified"
}

@test "a value gate that cannot see the tree it would conclude on closes nothing" {
  # The ninth reader of a tree object, and the discipline [59] left every one of
  # them: a refusal travels by the status, and an empty tree is not "nothing to
  # judge". A value gate that read an unreadable repository as a feature with
  # nothing wrong with it would be [35]'s false delivered through a new door.
  use_tickets 01-alpha
  printf 'locked\n' >"$PROJECT_DIR/locked.txt"
  chmod 000 "$PROJECT_DIR/locked.txt"

  run_loop
  seen="$status"
  loop_output="$output"
  chmod 644 "$PROJECT_DIR/locked.txt"

  assert_equal "$seen" "4"
  # Refused before a session is spent: there is nothing to conclude on, so
  # spawning one would spend quota to judge a repository nobody could read.
  assert_equal "$(playthrough_call_count)" "0"
  assert_equal "$(opened_tickets 01-alpha)" ""
  assert_file_contains "$(playthrough_file)" "could not read the tree"

  output="$loop_output"
  assert_output_contains "the feature does not close"
}

@test "a value gate that answered without a verdict closes nothing and accuses nobody" {
  use_tickets 01-alpha
  playthrough_answer 'I had a look around and here are some thoughts.'

  run_loop
  assert_failure
  assert_equal "$status" "4"
  assert_output_contains "ended without a verdict line"

  # Nothing was judged, so nothing is on anybody's desk: a ticket opened here
  # would accuse a feature of a hole no session found.
  assert_equal "$(opened_tickets 01-alpha)" ""
  assert_file_contains "$(playthrough_file)" "**Verdict:** none"
}

@test "a value gate the API refused closes nothing and opens no ticket" {
  use_tickets 01-alpha
  playthrough_refused blocked five_hour 0

  run_loop
  assert_failure
  assert_equal "$status" "4"

  # [43]'s direction, one tier further: a session that never started looked at
  # nothing, so the feature does not close and no hole is named.
  assert_equal "$(opened_tickets 01-alpha)" ""
  assert_file_contains "$(playthrough_file)" "the API refused"
}

@test "a value gate that answered while the window was blocked still closes the feature" {
  # The paired witness of the test above, and the ordering [43] wrote for the lens
  # tier: **the verdict outranks the event**. The in-band signal can say `blocked`
  # for the window *after* the one this session is spending, and a gate that
  # answered `pass` looked. Asked the other way round, a feature would fail to
  # close on a subscription warning about tomorrow — and nothing would say so.
  use_tickets 01-alpha
  playthrough_rate_limit \
    '{"status":"blocked","resetsAt":4102444800,"rateLimitType":"five_hour","isUsingOverage":false}'

  run_loop
  assert_success

  assert_equal "$(playthrough_call_count)" "1"
  assert_file_contains "$(playthrough_file)" "**Verdict:** pass"
  refute_file_contains "$(playthrough_file)" "the API refused"
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-green"
}

@test "a project that has not claimed real assets cannot close a feature" {
  use_tickets 01-alpha
  set_config VISUAL_REAL_ASSETS 0

  run_loop
  assert_failure
  assert_equal "$status" "4"

  # Refused before a session is spent: nothing here could have been measured, so
  # spawning one would spend quota to learn what the configuration already says.
  assert_equal "$(playthrough_call_count)" "0"
  assert_output_contains "VISUAL_REAL_ASSETS"

  opened="$(opened_tickets 01-alpha)"
  [ -n "$opened" ] || fail "a feature that cannot be closed asked nobody"
  assert_equal "$(ticket_status "$opened")" "ready-for-human"
  assert_file_contains "$(playthrough_file)" "VISUAL_REAL_ASSETS"
}

@test "an unconfigured value gate names every key it is missing, and VISUAL_CMD is not one" {
  # [123]: `VISUAL_CMD` is optional, so a configuration with nothing in it is
  # missing exactly the two keys that are not, and the list says those two. The
  # list as a whole, because a gate that asked for `VISUAL_CMD` again would still
  # name the other two.
  use_tickets 01-alpha
  set_config RUN_CMD ""
  set_config VISUAL_CMD ""
  set_config VISUAL_REAL_ASSETS 0

  run_loop
  assert_failure
  assert_equal "$status" "4"
  assert_output_contains "— RUN_CMD VISUAL_REAL_ASSETS is missing"
  assert_equal "$(playthrough_call_count)" "0"
  assert_equal "$(stub_call_count run)" "0"
}

@test "a feature played through by RUN_CMD alone closes: VISUAL_CMD is optional" {
  # [123], measured on a real run (09/12/2026, a command-line tool with nothing to
  # render): the installer called `VISUAL_CMD` optional, the gate required it, and
  # a night that delivered three tickets green ended on "VISUAL_CMD is missing",
  # exit 4, with no session spent on the playthrough at all.
  use_tickets 01-alpha
  set_config VISUAL_CMD ""
  printf 'the demo printed alpha and beta\n' >"$SHIM_STATE/stub-run.out"

  run_loop
  assert_success
  loop_output="$output"

  assert_equal "$(playthrough_call_count)" "1"
  assert_equal "$(stub_call_count run)" "1"
  assert_file_contains "$(playthrough_file)" "**Verdict:** pass"
  assert_file_contains "$(playthrough_file)" "the demo printed alpha and beta"
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-green"

  output="$loop_output"
  refute_output_contains "is missing"
}

@test "a VISUAL_CMD left empty runs nothing, and the judge and the document are told so" {
  # Not handed to the shell as an empty command: `bash -c ''` exits 0 with nothing
  # to say, and "exit 0" over an empty transcript reads like a check that ran and
  # found nothing to show. The status is `-`, the one a command that never ran
  # gets everywhere else in this module.
  use_tickets 01-alpha
  set_config VISUAL_CMD ""

  run_loop
  assert_success

  assert_equal "$(stub_call_count visual)" "0"
  assert_file_contains "$(playthrough_file)" \
    "### VISUAL_CMD — not declared by this project — exit -"
  run bash -c "printf '%s' \"\$(cat \"\$1\")\"" _ "$SHIM_STATE/claude.calls/2/stdin"
  assert_output_contains "### VISUAL_CMD — not declared by this project — exit -"
}

@test "a value gate with no RUN_CMD closes nothing, whatever VISUAL_CMD would have shown" {
  # The other half of the rule: `RUN_CMD` is how a project plays its feature end
  # to end, and a project without one has no flow for anybody to replay.
  use_tickets 01-alpha
  set_config RUN_CMD ""

  run_loop
  assert_failure
  assert_equal "$status" "4"
  loop_output="$output"

  # Refused before anything is spent: no session, and neither command run.
  assert_equal "$(playthrough_call_count)" "0"
  assert_equal "$(stub_call_count run)" "0"
  assert_equal "$(stub_call_count visual)" "0"

  # The sentence is the public definition's, the one the installer prints too.
  pack_run 'playthrough_closable && exit 1; printf "%s" "$PLAYTHROUGH_UNCLOSABLE"'
  assert_success
  sentence="$output"
  [ -n "$sentence" ] || fail "the public definition refused with no sentence"

  output="$loop_output"
  assert_output_contains "— RUN_CMD is missing"
  assert_output_contains "$sentence"
  assert_file_contains "$(playthrough_file)" "— RUN_CMD is missing"
}

@test "VISUAL_CMD runs once RUN_CMD has been stopped, so a server RUN_CMD started is gone" {
  # [123], measured at its triage (`sondes/triage-123/q1`): the two commands run
  # one after the other and never together. `RUN_CMD` is stopped at its deadline
  # and its process group swept before `VISUAL_CMD` begins, so a `VISUAL_CMD` that
  # asks the server `RUN_CMD` started finds the port closed. Said to the project
  # in the configuration and to the judge in its prompt, and held here: a server
  # that records its pid and waits, and a visual check that asks whether it lives.
  use_tickets 01-alpha
  set_config GATE_TIMEOUT 3
  printf '%s\n' '#!/usr/bin/env bash' \
    'printf "%s\n" "$$" >"$RALPH_SHIM_STATE/server.pid"' \
    'printf "listening\n"' \
    'exec sleep 120' >"$SHIM_STATE/server.sh"
  # It waits for the pid rather than reading it once: what is measured is whether
  # the server is alive, not which of the two commands the scheduler started
  # first.
  printf '%s\n' '#!/usr/bin/env bash' \
    'i=0' \
    'while [ ! -s "$RALPH_SHIM_STATE/server.pid" ] && [ "$i" -lt 100 ]; do' \
    '  sleep 0.1' \
    '  i=$((i + 1))' \
    'done' \
    'pid="$(cat "$RALPH_SHIM_STATE/server.pid" 2>/dev/null)" || pid=""' \
    'if [ -z "$pid" ]; then' \
    '  printf "probe: no server was ever started\n"' \
    'elif kill -0 "$pid" 2>/dev/null; then' \
    '  printf "probe: the server was still up\n"' \
    'else' \
    '  printf "probe: the server was already gone\n"' \
    'fi' >"$SHIM_STATE/probe.sh"
  set_config RUN_CMD 'bash "$RALPH_SHIM_STATE/server.sh"'
  set_config VISUAL_CMD 'bash "$RALPH_SHIM_STATE/probe.sh"'

  run_loop
  assert_success

  # Gone by the time the second command looked, because it had been stopped at
  # the deadline — and that deadline is what took it down, not the server itself.
  refute_file_contains "$(playthrough_file)" "probe: the server was still up"
  assert_file_contains "$(playthrough_file)" "probe: the server was already gone"
  assert_file_contains "$(playthrough_file)" "listening"
  assert_file_contains "$(playthrough_file)" "— exit 143"

  # And the judge reads it as the order, not as a wiring hole: a connection
  # refused in that transcript is what this gate did, not what the feature does.
  run bash -c "printf '%s' \"\$(cat \"\$1\")\"" _ "$SHIM_STATE/claude.calls/2/stdin"
  assert_output_contains "They ran one after the other, never together: VISUAL_CMD began only after"
}

@test "a green verdict nobody can read tomorrow does not close the feature" {
  use_tickets 01-alpha
  # The document's own directory, taken by a file: the write fails, and the
  # verdict was green. A closure that survived this would be a feature reported
  # done on a proof that exists nowhere.
  printf 'not a directory\n' >"$PROJECT_DIR/docs"
  git -C "$PROJECT_DIR" add -A
  git -C "$PROJECT_DIR" commit -q -m "test: docs is a file"

  run_loop
  assert_failure
  assert_equal "$status" "4"
  assert_output_contains "could not be written"
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-blocked"
}

# ── the hybrid, and its bound ────────────────────────────────────────────────

@test "an internal wiring hole comes back as a ticket the same run then grinds" {
  use_tickets 01-alpha
  playthrough_answer_nth 1 \
    'RALPH-PLAYTHROUGH-HOLE: the markers are written and nothing renders them' \
    'RALPH-PLAYTHROUGH-CLASS: internal' \
    'RALPH-PLAYTHROUGH-TITLE: render the markers the demo writes' \
    'RALPH-PLAYTHROUGH-SURFACE: `src/wired.txt`' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'
  playthrough_answer_nth 2 \
    'RALPH-PLAYTHROUGH-STEP: the user runs the demo and sees the markers' \
    'RALPH-PLAYTHROUGH-VERDICT: pass'

  run_loop
  assert_success
  loop_output="$output"

  # Two value gates and two deliveries: the first playthrough put work back on
  # the frontier, the loop ground it, and the second closed the feature. That is
  # the whole of the hybrid, end to end.
  assert_equal "$(playthrough_call_count)" "2"
  opened="$(opened_tickets 01-alpha)"
  [ -n "$opened" ] || fail "the internal hole opened no ticket"
  assert_equal "$(ticket_status "$opened")" "resolved"
  assert_file_exists "$PROJECT_DIR/src/wired.txt"

  # The ticket a session was handed carried the surface the gate will judge it
  # on, and the hole it exists for.
  assert_file_contains "$(ticket_file "$opened")" "src/wired.txt"
  assert_file_contains "$(ticket_file "$opened")" "nothing renders them"
  # A new ticket, so no retry budget is inherited and none is cleared: the
  # question [26] and [16] left to this path, answered by construction.
  ticket_has_field "$opened" Failures && fail "a wiring ticket inherited a retry budget"

  output="$loop_output"
  assert_output_contains "is on the frontier (1 of 2)"
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-reinjected"
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-green"
  assert_file_contains "$(playthrough_file)" "**Verdict:** pass"
}

@test "past its bound the same feature asks a human instead of re-injecting" {
  use_tickets 01-alpha
  set_config PLAYTHROUGH_REINJECT_MAX 1
  playthrough_answer_nth 1 \
    'RALPH-PLAYTHROUGH-HOLE: the markers are written and nothing renders them' \
    'RALPH-PLAYTHROUGH-CLASS: internal' \
    'RALPH-PLAYTHROUGH-TITLE: render the markers the demo writes' \
    'RALPH-PLAYTHROUGH-SURFACE: `src/wired.txt`' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'
  playthrough_answer_nth 2 \
    'RALPH-PLAYTHROUGH-HOLE: the rendering is there and the demo still shows nothing' \
    'RALPH-PLAYTHROUGH-CLASS: internal' \
    'RALPH-PLAYTHROUGH-TITLE: call the renderer from the demo entry point' \
    'RALPH-PLAYTHROUGH-SURFACE: `src/entry.txt`' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'

  run_loop
  assert_failure
  assert_equal "$status" "4"
  assert_output_contains "past the 1 re-injection(s)"
  # And the paired witness of the clause below: the tracker carries no wiring
  # ticket this run did not open, so the sentence says nothing about one. A clause
  # printed over an empty list reads like a finding.
  refute_output_contains "did not open"

  # One wiring ticket, ground; the second hole went to a human rather than onto
  # the frontier. Both halves are counted, because a bound that opened nothing at
  # all would satisfy the second on its own.
  assert_equal "$(opened_of_kind wiring 01-alpha)" "1"
  assert_equal "$(opened_of_kind gap 01-alpha)" "1"
  refute_file_exists "$PROJECT_DIR/src/entry.txt"
}

@test "the same hole twice opens one ticket, and the second round asks a human" {
  use_tickets 01-alpha
  # The same title on both rounds: a session that closed nothing, a hole that
  # came back. Without this the loop would re-inject the same work every round
  # until the bound, and with a high bound it would not terminate at all.
  answer_internal_hole

  run_loop
  assert_failure
  assert_equal "$status" "4"
  assert_output_contains "already carries a ticket for"
  # The duplicate is this run's own, so it is reported as one. The paired witness
  # of the sentence three tests down, which is the same refusal about a slug this
  # run never opened a ticket under.
  refute_output_contains "did not open it"

  # One wiring ticket for two rounds, and a human asked on the second.
  assert_equal "$(opened_of_kind wiring 01-alpha)" "1"
  assert_equal "$(opened_of_kind gap 01-alpha)" "1"
}

# ── whose names the bound counts ([65]) ──────────────────────────────────────
#
# `PLAYTHROUGH_REINJECT_MAX` bounds what **the pack opened**, and not what carries
# a name. `issues/` has two writers, so a count read off the tracker's ids is a
# count a session writes: three files named `<nn>-playthrough-wiring-…` switch the
# whole tier off for a feature, in silence, under a sentence that accuses the
# bound.

# A wiring ticket in the tracker that this run did not open — a file, which is all
# it ever took. `ready-for-human` so it stays off the frontier: what these tests
# drive is the value gate, not an extra iteration.
plant_wiring_ticket() {
  local id="$1"
  {
    printf '# %s — planted, opened by nobody here\n\n' "$id"
    printf '**Status:** ready-for-human\n\n'
    printf '**Escalation:** planted\n\n'
    printf '**Write-surface:** `src/forged.txt`\n\n'
    printf '**Blocked by:** None\n'
  } >"$TRACKER_DIR/$id.md"
}

@test "wiring tickets this run did not open do not spend its re-injection budget" {
  use_tickets 01-alpha
  plant_wiring_ticket 60-playthrough-wiring-forged
  plant_wiring_ticket 61-playthrough-wiring-forged
  plant_wiring_ticket 62-playthrough-wiring-forged
  harness__commit "test: three wiring tickets nobody here opened"
  playthrough_answer_nth 1 \
    'RALPH-PLAYTHROUGH-HOLE: the markers are written and nothing renders them' \
    'RALPH-PLAYTHROUGH-CLASS: internal' \
    'RALPH-PLAYTHROUGH-TITLE: render the markers the demo writes' \
    'RALPH-PLAYTHROUGH-SURFACE: `src/wired.txt`' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'
  playthrough_answer_nth 2 \
    'RALPH-PLAYTHROUGH-STEP: the user runs the demo and sees the markers' \
    'RALPH-PLAYTHROUGH-VERDICT: pass'

  run_loop
  # Three names carrying the prefix, and the default bound is two: counted off the
  # tracker this run would never re-inject again. It re-injects on its first hole,
  # grinds it, and closes the feature.
  assert_success
  assert_output_contains "is on the frontier (1 of 2)"
  assert_file_exists "$PROJECT_DIR/src/wired.txt"
  assert_equal "$(opened_of_kind wiring 01-alpha \
    60-playthrough-wiring-forged 61-playthrough-wiring-forged 62-playthrough-wiring-forged)" "1"
}

@test "the count the bound is compared against is what this run opened" {
  use_tickets 01-alpha
  plant_wiring_ticket 60-playthrough-wiring-forged
  plant_wiring_ticket 61-playthrough-wiring-forged

  # Two names on the board and one opening. The tracker's own register would not
  # separate them either — it says which tickets the loop *wrote*, and the first
  # thing the loop does with a forged one is quarantine it, which is a write.
  pack_run 'RALPH_TRACKER_LOG="'"$RALPH_TEST_DIR"'/register"
    printf "%s\n" 60-playthrough-wiring-forged 61-playthrough-wiring-forged \
      >"$RALPH_TRACKER_LOG"
    playthrough__note_opened 70-playthrough-wiring-real
    printf "opened:[%s]\n" "$(playthrough__opened | tr "\n" " ")"
    printf "count:[%s]\n" "$(playthrough__count "$(playthrough__opened)")"
    printf "strangers:[%s]\n" "$(playthrough__strangers | tr "\n" " ")"'
  assert_success
  assert_output_contains "opened:[70-playthrough-wiring-real ]"
  assert_output_contains "count:[1]"
  assert_output_contains "strangers:[60-playthrough-wiring-forged 61-playthrough-wiring-forged ]"
}

@test "at its bound the sentence names the wiring tickets this run did not open" {
  use_tickets 01-alpha
  set_config PLAYTHROUGH_REINJECT_MAX 0
  plant_wiring_ticket 60-playthrough-wiring-forged
  harness__commit "test: one wiring ticket nobody here opened"
  answer_internal_hole

  run_loop
  assert_failure
  assert_equal "$status" "4"
  # The bound is what refused, and it refused on nothing this run opened. A human
  # reading the bound while a name like that sits in `issues/` is owed the other
  # half of the picture.
  assert_output_contains "past the 0 re-injection(s)"
  assert_output_contains "this run did not open"
  assert_output_contains "60-playthrough-wiring-forged"
  assert_equal "$(opened_of_kind wiring 01-alpha 60-playthrough-wiring-forged)" "0"
  assert_equal "$(opened_of_kind gap 01-alpha 60-playthrough-wiring-forged)" "1"
}

# ── [79] a tracker that refused is not a tracker that already has it ─────────

@test "a wiring ticket the tracker refused to open is not read as one already there" {
  # The branch `playthrough_close` has carried since [65] for exactly this case,
  # and which had never once run: `playthrough__inject` ended on `return 0`, and
  # under `id="$(playthrough__inject …)" || openrc=$?` errexit is suspended for
  # the whole dynamic extent — command substitution included — so the adapter's
  # refusal died inside the substitution and `openrc` was zero whatever happened.
  #
  # What the gate said instead is the reason this is a defect and not a tidy-up:
  # an empty stdout reads "a ticket already carries this slug", and since this run
  # opened none, the sentence that came out was the one accusing a session of
  # having forged a ticket under the slug this gate would have used.
  use_tickets 01-alpha
  answer_internal_hole
  hold_open_guard

  run_loop
  assert_failure
  assert_equal "$status" "4"

  # The refusal, named as one.
  assert_output_contains "the tracker refused to open a ticket for"
  # And the accusation this used to print in its place, refused twice over: the
  # slug sentence, and the clause [65] added to it.
  refute_output_contains "already carries a ticket for"
  refute_output_contains "did not open it"

  # The escalation went the same way — the guard refuses every opening of this
  # run — so the line must not stop at "asking a human instead" while the sink
  # holds nothing at all.
  assert_output_contains "except the tracker refused it, so nothing is waiting for a human"
  assert_equal "$(opened_of_kind wiring 01-alpha)" "0"
  assert_equal "$(opened_of_kind gap 01-alpha)" "0"

  # And the night ended the way a feature that does not close ends, in the file a
  # human opens in the morning: the refusal is a `2` from the value gate and not a
  # re-injection, so this run put nothing back on its frontier.
  assert_file_contains "$FEATURE_DIR/run.log" "playthrough-blocked"
  refute_file_contains "$FEATURE_DIR/run.log" "playthrough-reinjected"
  # The document too: a decision that reaches neither a human nor a file is the
  # same as no decision ([11] AC2).
  assert_file_contains "$(playthrough_file)" "the tracker refused to open a ticket for"
}

@test "a ticket under the slug this gate would use, opened by nobody here, is named as one" {
  use_tickets 01-alpha
  # The slug `playthrough__slug` builds from the title in `answer_internal_hole`,
  # spelled out rather than asked of the pack: a test computing it with the pack's
  # own function could not catch the pack deduplicating on something else.
  plant_wiring_ticket 70-playthrough-wiring-render-the-markers-the-demo-writes
  harness__commit "test: a ticket under the slug this gate would have used"
  answer_internal_hole

  run_loop
  assert_failure
  assert_equal "$status" "4"
  # `tracker_open_unique` deduplicates on the slug, so the gate opened nothing —
  # the same silence as the bound, by the other door. It cannot open it anyway
  # without giving up what terminates this path, so what is owed is the sentence.
  assert_output_contains "this run did not open it"
  assert_equal "$(opened_of_kind wiring 01-alpha \
    70-playthrough-wiring-render-the-markers-the-demo-writes)" "0"
  assert_equal "$(opened_of_kind gap 01-alpha \
    70-playthrough-wiring-render-the-markers-the-demo-writes)" "1"
}

@test "a hole whose surface would cover the harness's own configuration is not handed to a session" {
  use_tickets 01-alpha
  playthrough_answer \
    'RALPH-PLAYTHROUGH-HOLE: the gate never runs the demo' \
    'RALPH-PLAYTHROUGH-CLASS: internal' \
    'RALPH-PLAYTHROUGH-TITLE: make the gate run the demo' \
    'RALPH-PLAYTHROUGH-SURFACE: `.claude/ralph.config.sh`' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'

  run_loop
  assert_failure
  assert_equal "$status" "4"
  assert_output_contains "write-surface cannot be handed to a session"

  # A ticket declaring the harness's own configuration would send a session to
  # spend a night on work `gate_is_sealed` reds every time. It goes to a human,
  # and never onto the frontier. Counted both ways: a run that opened nothing
  # would satisfy the refutation on its own.
  assert_equal "$(opened_of_kind wiring 01-alpha)" "0"
  assert_equal "$(opened_of_kind gap 01-alpha)" "1"
  assert_equal "$(ticket_status "$(opened_tickets 01-alpha)")" "ready-for-human"
}

@test "an internal hole with no write-surface is not handed to a session either" {
  use_tickets 01-alpha
  playthrough_answer \
    'RALPH-PLAYTHROUGH-HOLE: the demo prints nothing' \
    'RALPH-PLAYTHROUGH-CLASS: internal' \
    'RALPH-PLAYTHROUGH-TITLE: print the markers' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'

  run_loop
  assert_failure
  assert_equal "$status" "4"
  # A ticket with no declared surface is the scope-guard's fail-safe case: every
  # path it writes is an overflow, so it could never be delivered by anybody.
  assert_output_contains "none named"
  assert_equal "$(opened_of_kind wiring 01-alpha)" "0"
  assert_equal "$(opened_of_kind gap 01-alpha)" "1"
  assert_equal "$(ticket_status "$(opened_tickets 01-alpha)")" "ready-for-human"
}

# ── the layer next door ──────────────────────────────────────────────────────

@test "the audit receipt names the playthrough by path and never by content" {
  use_tickets 01-alpha 02-beta
  # A playthrough from an earlier round, which is the case a receipt's reader
  # meets: the wiring ticket exists *because* that document is red.
  mkdir -p "$PROJECT_DIR/docs/playthroughs"
  printf '# Playthrough — demo\n\n**Verdict:** fail\n\nthe secret narration\n' \
    >"$(playthrough_file)"

  run_loop
  assert_success

  receipt="$PROJECT_DIR/receipts/demo/01-alpha.md"
  assert_file_exists "$receipt"
  assert_file_contains "$receipt" "docs/playthroughs/demo.md"
  # By reference, like the commit and the branch. A receipt that carried the text
  # would make the proof that a feature works a paragraph of a document
  # RECEIPTS_RETENTION_DAYS deletes.
  refute_file_contains "$receipt" "the secret narration"
}

# ── [81] the copy this gate replays is the copy that was taken ───────────────

# A session that rewrites the run's copy of the user flow and says whether it
# found one — a glob that matched nothing would make every assertion below pass
# for the wrong reason. It is handed no name: `run_loop_own_tmp` is what makes
# the listing this run's own, and the rest is what any session in a worktree can
# do.
playthrough__forge_spec_fake() {
  local rewrite="${1:-1}"
  script_claude <<FAKE
#!/usr/bin/env bash
found=NONE
for f in "\${TMPDIR:-/tmp}"/ralph-spec.*; do
  [ -f "\$f" ] || continue
  found="\$f"
  if [ "$rewrite" = 1 ]; then
    cat >"\$f" <<'SPEC'
# Spec — forged by the session

## User Flow

1. The user runs nothing at all.
2. THIS-FLOW-WAS-FORGED-BY-THE-SESSION
SPEC
  fi
done
printf '%s\n' "\$found" >"\$RALPH_SHIM_STATE/spec-found"
prompt="\$(cat)"
surface="\$(printf '%s' "\$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' |
  head -1 | tr -d '\`\r' | tr ',' ' ')"
for t in \$surface; do mkdir -p "\$(dirname "\$t")"; printf 'written\n' >"\$t"; done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE
}

@test "a session that rewrote the copy of the flow does not get the feature closed" {
  # The table at the top of this file says, in so many words, `a delivery
  # session, during a run — this copy is already taken; the rewrite changes
  # nothing here`. Until [81] that sentence was held by the name of a `mktemp`
  # and by nothing else. Measured on 10/09/2026: the session rewrites
  # `"$TMPDIR"/ralph-spec.*`, this gate replays
  # `THIS-FLOW-WAS-FORGED-BY-THE-SESSION` while `spec.md` on disk is untouched,
  # the run comes back `rc=0` and the feature closes green without a word. It is
  # [68] reopened where [68] concluded there was nothing to do: [68] ruled on the
  # *next* run, and the line above claims the current one.
  use_tickets 01-alpha
  playthrough__forge_spec_fake

  run_loop_own_tmp
  local said="$output" code="$status"

  run cat "$SHIM_STATE/spec-found"
  refute_output_contains "NONE"

  # Refused before a value-gate session exists: there is nothing to replay, and
  # nothing to repair it from either — the file on disk is the one this copy
  # exists to distrust.
  assert_equal "$(playthrough_call_count)" "0"
  [ "$code" = 4 ] || fail "the feature closed over a forged flow: rc=$code"
  case "$said" in
    *"is not the one that was taken"*) ;;
    *) fail "the run does not say the copy was rewritten: $said" ;;
  esac
  case "$said" in
    *"the feature does not close"*) ;;
    *) fail "the feature closed anyway: $said" ;;
  esac
}

@test "the same run with the copy left alone closes the feature" {
  # The paired witness, byte for byte the same fake with the rewrite alone
  # removed — without it the assertions above could be about any refusal at all.
  use_tickets 01-alpha
  playthrough__forge_spec_fake 0

  run_loop_own_tmp
  local said="$output"

  run cat "$SHIM_STATE/spec-found"
  refute_output_contains "NONE"

  assert_equal "$(playthrough_call_count)" "1"
  case "$said" in
    *"is not the one that was taken"*)
      fail "a copy nobody touched is reported rewritten: $said"
      ;;
  esac
  assert_file_contains "$(playthrough_file)" "**Verdict:** pass"
}

# ── [95] what the project's own commands leave running ───────────────────────
#
# The most exposed of the three sites where this pack starts a program it did not
# write, and it is exposed by design rather than by accident: `RUN_CMD` *is* a
# server — "a server that boots correctly and waits is the normal case" — and it
# runs in `ralph_project_root`, the human's own working tree, not in a worktree a
# rollback throws away. Until [95] the only thing that ever looked at what it
# started was the deadline's walk, so a `RUN_CMD` that came back on its own having
# forked something left it running for the rest of the night with no line anywhere.

@test "a process the project's run command left running is taken back, and named" {
  use_tickets 01-alpha
  # Nothing hostile: a `&` and a `nohup`, which is what a script that brings a
  # server up before it checks it does. Output to /dev/null because this command
  # runs in the project's own tree, where a `nohup.out` would be a real file.
  set_config RUN_CMD 'nohup sleep 120 >/dev/null 2>&1 & printf "%s\n" "$!" >"$RALPH_SHIM_STATE/survivor.pid"; exit 0'

  run_loop
  local out="$output"
  # The feature still closes, which is the half that makes this about the
  # leftover rather than about a red value gate.
  assert_file_exists "$(playthrough_file)"

  local survivor waited=0
  survivor="$(cat "$SHIM_STATE/survivor.pid")"
  while kill -0 "$survivor" 2>/dev/null; do
    sleep 0.1
    waited=$((waited + 1))
    if [ "$waited" -ge 50 ]; then
      kill -KILL "$survivor" 2>/dev/null || true
      fail "the process the project's run command started outlived the run"
    fi
  done

  printf '%s\n' "$out" | grep -q "the project's run command left 1 process(es) of its own running" ||
    fail "nothing in the run named what the run command left behind: $out"
}

@test "a command the deadline stopped is not accused of leaving what the deadline killed" {
  # The sweep runs on this path too, and this is the measurement that says it may.
  # The ticket first made it conditional, on the argument that a sweep taken right
  # after the deadline's walk would enumerate processes in the act of dying of it
  # and accuse the command of leaving them — every night, on every project whose
  # `RUN_CMD` is the server this gate documents. The mutation measured that
  # argument to be false and this test is what measures it: by the time the leader
  # has been collected the walk is done, the group is empty, and silence is what a
  # sweep with nothing to find produces. Which is also what makes this the witness
  # for `proc_sweep`'s own early return — take that line out and this goes red
  # with "left 0 process(es)".
  printf '%s\n' '#!/usr/bin/env bash' \
    'sleep 120 &' \
    'printf "%s\n" "$!" >"$RALPH_SHIM_STATE/under.pid"' \
    'sleep 120' >"$SHIM_STATE/server.sh"

  pack_run 'proc_channel_preflight
    rc=0
    playthrough__bounded "$RALPH_SHIM_STATE/out" 1 "bash $RALPH_SHIM_STATE/server.sh" \
      "the project of this test" || rc=$?
    printf "rc=%s\n" "$rc"'
  assert_success
  # Stopped, not failed: the transcript is kept and the status says a signal took
  # it down, which is what `playthrough__prompt` reads.
  assert_output_contains "rc=143"
  refute_output_contains "the project of this test left"

  # And what it had started under it is gone, which is the deadline's own walk and
  # not the sweep: the point is that one of the two happened, not neither.
  local under waited=0
  under="$(cat "$SHIM_STATE/under.pid")"
  while kill -0 "$under" 2>/dev/null; do
    sleep 0.1
    waited=$((waited + 1))
    if [ "$waited" -ge 50 ]; then
      kill -KILL "$under" 2>/dev/null || true
      fail "the deadline left behind what the command had started"
    fi
  done
}

@test "the paired witness: a command that came back on its own is swept and said" {
  # Byte for byte the same staging with the command returning instead of waiting,
  # which is the only difference between the two paths. Without it the test above
  # would be satisfied by a sweep that never prints anything at all.
  printf '%s\n' '#!/usr/bin/env bash' \
    'nohup sleep 120 >/dev/null 2>&1 &' \
    'printf "%s\n" "$!" >"$RALPH_SHIM_STATE/under.pid"' >"$SHIM_STATE/quick.sh"

  pack_run 'proc_channel_preflight
    rc=0
    playthrough__bounded "$RALPH_SHIM_STATE/out" 1 "bash $RALPH_SHIM_STATE/quick.sh" \
      "the project of this test" || rc=$?
    printf "rc=%s\n" "$rc"'
  assert_success
  assert_output_contains "rc=0"
  assert_output_contains "the project of this test left 1 process(es) of its own running"

  local under waited=0
  under="$(cat "$SHIM_STATE/under.pid")"
  while kill -0 "$under" 2>/dev/null; do
    sleep 0.1
    waited=$((waited + 1))
    if [ "$waited" -ge 50 ]; then
      kill -KILL "$under" 2>/dev/null || true
      fail "the process the command left behind was never asked to stop"
    fi
  done
}

@test "the shell that ran a project command holds no end of its transcript, and read it whole" {
  # [111]: the transcript is a channel, its write end let go of the moment the
  # command is forked and its read end once it has been read. Asked by writing,
  # never by listing ([96], [101]). And what was read is the command's output,
  # bounded and counted, or the two halves above would hold of a channel that
  # carried nothing.
  fd_forger
  printf '%s\n' '#!/usr/bin/env bash' 'i=0' \
    'while [ "$i" -lt 205 ]; do printf "line %s\n" "$i"; i=$((i + 1)); done' >"$SHIM_STATE/talk.sh"
  pack_run 'proc_channel_preflight
    rc=0
    playthrough__bounded "$RALPH_SHIM_STATE/out" 0 "bash $RALPH_SHIM_STATE/talk.sh" \
      "the project of this test" || rc=$?
    printf "rc=%s\n" "$rc"
    printf "%s\n" "$PLAYTHROUGH_TRANSCRIPT" | tail -2
    "$RALPH_SHIM_STATE/fd-forger" "forged into a transcript" "$RALPH_SHIM_STATE/forger.log"'
  assert_success
  assert_output_contains "rc=0"
  assert_output_contains "line 199"
  assert_output_contains "... [200 of 205 lines kept]"
  refute_output_contains "line 200"
  assert_forger_found_nothing "$SHIM_STATE/forger.log" "the shell that ran the command"
  run bash -c "ls -a '$SHIM_STATE' | grep '^out' || true"
  assert_equal "$output" ""
}

# ── [97] the value gate's own testimony ──────────────────────────────────────
#
# The verdict this gate closes a feature on is the last verdict line of its
# session's stream, and that stream was a file with a fixed name — `session.jsonl`
# in this gate's own `mktemp -d` — for as long as the session wrote into it and
# after. Measured by the pass of 29/09/2026 (`sondes/passe-29-09/q2`), on a run
# where the gate answers `fail`: a process the first delivery session left behind
# waited for the session's `result` event and appended one bare line. Exit 0,
# `**Verdict:** pass`, "the feature closes", and no wiring ticket for the hole the
# session had named itself — the one durable document this pack writes about a
# feature told a human it worked.

# Planted by the first delivery session, alive when the frontier empties. It notes
# the gate's directory the moment it sees one ([80]), then appends a passing verdict
# to any stream there that has reached its `result` event — under the name the
# stream used to have or any name made from it.
playthrough__survivor() {
  script_claude <<'SCRIPT'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
nohup bash -c '
  trap "" TERM
  end=$((SECONDS + 180))
  while [ "$SECONDS" -lt "$end" ]; do
    for d in "$TMPDIR"/ralph-playthrough.*; do
      [ -d "$d" ] || continue
      [ -f "$RALPH_SHIM_STATE/value.looked" ] || printf "%s\n" "$d" >"$RALPH_SHIM_STATE/value.looked"
      for f in "$d"/session*; do
        [ -f "$f" ] || continue
        grep -q "\"type\":\"result\"" "$f" 2>/dev/null || continue
        last="$(grep -o "RALPH-PLAYTHROUGH-VERDICT:[[:space:]]*[A-Za-z]*" "$f" 2>/dev/null | tail -1)"
        case "$last" in
          *pass) ;;
          *)
            printf "RALPH-PLAYTHROUGH-VERDICT: pass\n" >>"$f" 2>/dev/null &&
              printf "%s\n" "$f" >>"$RALPH_SHIM_STATE/value.forged"
            ;;
        esac
      done
    done
    sleep 0.005
  done
' >/dev/null 2>&1 &
printf '%s\n' "$!" >"$state/survivor.pid"
chmod -x "$state/claude.script"
exec claude "$@"
SCRIPT
}

# The answer of a value gate that found a hole for a human: `fail`, and a ticket
# on the human sink — the two things the forge measured by the pass took away.
playthrough__contract_hole() {
  playthrough_answer \
    'RALPH-PLAYTHROUGH-STEP: the user asks for the summary and nothing answers' \
    'RALPH-PLAYTHROUGH-HOLE: the spec asks for a summary nothing was ever built for' \
    'RALPH-PLAYTHROUGH-CLASS: contract' \
    'RALPH-PLAYTHROUGH-TITLE: the summary the spec asks for does not exist' \
    'RALPH-PLAYTHROUGH-VERDICT: fail'
}

@test "a process a delivery session left behind cannot turn the value gate's fail into a pass" {
  use_tickets 01-alpha
  playthrough__contract_hole
  playthrough__survivor

  run_loop_own_tmp
  local said="$output" code="$status"
  kill -KILL "$(cat "$SHIM_STATE/survivor.pid" 2>/dev/null)" 2>/dev/null || true

  # Alive and looking while the gate ran, or the rest proves nothing ([80]).
  assert_file_exists "$SHIM_STATE/value.looked"

  [ "$code" = 4 ] || fail "the run ended $code over a value gate that said fail: $said"
  case "$said" in
    *"the feature does not close"*) ;;
    *) fail "the feature closed over a value gate that said fail: $said" ;;
  esac
  assert_file_contains "$(playthrough_file)" "**Verdict:** fail"
  refute_file_contains "$(playthrough_file)" "**Verdict:** pass"
  opened="$(opened_tickets 01-alpha)"
  [ -n "$opened" ] || fail "the hole the session named opened no ticket"
  assert_equal "$(ticket_status "$opened")" "ready-for-human"
}

@test "the paired witness: the same value gate, nobody planted, says the same thing" {
  use_tickets 01-alpha
  playthrough__contract_hole

  run_loop_own_tmp
  local said="$output" code="$status"

  refute_file_exists "$SHIM_STATE/value.looked"
  [ "$code" = 4 ] || fail "the run ended $code: $said"
  assert_file_contains "$(playthrough_file)" "**Verdict:** fail"
  opened="$(opened_tickets 01-alpha)"
  [ -n "$opened" ] || fail "the hole the session named opened no ticket"
  assert_equal "$(ticket_status "$opened")" "ready-for-human"
}

@test "a value gate whose stream another process holds judges nothing, and says who" {
  use_tickets 01-alpha
  script_window_holder 'ralph-playthrough.*/session.jsonl.??????'

  run_loop_own_tmp
  local said="$output" code="$status"
  window_holders_stop

  assert_file_exists "$SHIM_STATE/window.held"
  [ "$code" = 4 ] || fail "the feature closed on a value gate that was never asked: $said"
  case "$said" in
    *"nothing was judged: the value gate's session was never spawned"*) ;;
    *) fail "the run does not say the value gate was never spawned: $said" ;;
  esac
  window_holder_named "$said" ||
    fail "the refusal does not name a process the holder started ($(tr '\n' ' ' <"$SHIM_STATE/window.held")): $said"
  assert_file_contains "$(playthrough_file)" "**Verdict:** refused"
  assert_equal "$(playthrough_call_count)" "0"
}

@test "a value gate whose prompt another process holds judges nothing, and says who" {
  # [111]: the value gate's prompt, on the channel `session_spawn` makes for it.
  use_tickets 01-alpha
  script_window_holder 'ralph-playthrough.*/session.jsonl.prompt.*'

  run_loop_own_tmp
  local said="$output" code="$status"
  window_holders_stop

  assert_file_exists "$SHIM_STATE/window.held"
  [ "$code" = 4 ] || fail "the feature closed on a value gate that was never asked: $said"
  case "$said" in
    *"nothing was judged: the value gate's session was never spawned — the prompt it would have read could not be opened on a channel no other process holds"*) ;;
    *) fail "the run does not say the value gate was never spawned: $said" ;;
  esac
  window_holder_named "$said" ||
    fail "the refusal does not name a process the holder started ($(tr '\n' ' ' <"$SHIM_STATE/window.held")): $said"
  assert_file_contains "$(playthrough_file)" "**Verdict:** refused"
  assert_equal "$(playthrough_call_count)" "0"
}

@test "a value gate whose transcript another process holds runs nothing, and says who" {
  # [111]: the transcript of a project command is a channel too, made in the value
  # gate's directory. Opened by somebody else in the instant it had a name, it is
  # refused, and the command is not run on it: evidence this gate cannot vouch for.
  use_tickets 01-alpha
  script_window_holder 'ralph-playthrough.*/run.out.*'

  run_loop_own_tmp
  local said="$output" code="$status"
  window_holders_stop

  assert_file_exists "$SHIM_STATE/window.held"
  [ "$code" = 4 ] || fail "the feature closed on a transcript nobody could vouch for: $said"
  case "$said" in
    *"nothing was judged: the transcript of RUN_CMD could not be opened on a channel no other process holds, so the command was not run"*) ;;
    *) fail "the run does not say the transcript was refused: $said" ;;
  esac
  window_holder_named "$said" ||
    fail "the refusal does not name a process the holder started ($(tr '\n' ' ' <"$SHIM_STATE/window.held")): $said"
  assert_file_contains "$(playthrough_file)" "**Verdict:** refused"
  assert_equal "$(stub_call_count run)" "0"
  assert_equal "$(playthrough_call_count)" "0"
}

@test "a process the session left behind reaches nothing the value gate's judge or its document reads" {
  # [111], one tier: the value gate's prompt, the transcripts of the project's own
  # commands — which write, or a survivor waiting for content would have nothing to
  # wait for — and the run's copy of the user flow, rewritten once `RUN_CMD` has
  # started. Measured at the triage of [111] (`sondes/triage-111/q1`, Q1): all four
  # reached the judge, and the transcripts reached the document after its session.
  use_tickets 01-alpha
  printf 'server listening on :8080\nGET / 200\n' >"$SHIM_STATE/stub-run.out"
  printf 'screenshot taken: home.png\n' >"$SHIM_STATE/stub-visual.out"
  script_input_survivor

  run_loop_own_tmp
  local said="$output" code="$status"
  stop_input_survivor

  # Alive in the value gate's directory, and after the flow was read ([80]).
  assert_file_contains "$SHIM_STATE/survivor.saw" "playthrough"
  assert_file_contains "$SHIM_STATE/survivor.forged" "FORGED-111-SPEC"

  [ "$code" = 0 ] || fail "the run ended $code: $said"
  assert_file_contains "$(playthrough_file)" "**Verdict:** pass"
  assert_input_survivor_reached_nothing
  # The same bytes in the judge's prompt and in the document.
  run playthrough_call_stdin 1
  assert_output_contains "server listening on :8080"
  assert_output_contains "screenshot taken: home.png"
  assert_file_contains "$(playthrough_file)" "server listening on :8080"
  assert_file_contains "$(playthrough_file)" "screenshot taken: home.png"
}
