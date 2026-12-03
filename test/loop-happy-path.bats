#!/usr/bin/env bats
#
# The tracer bullet: a populated frontier goes in, resolved tickets come out.
#
# This is the canary the pack keeps forever — it is the only test that exercises
# the whole chain (scan -> claim -> fresh session -> gate -> mark -> journal) on
# real processes, which is where wiring bugs actually live.

load helpers/harness
load helpers/assert

setup() {
  harness_setup
}

teardown() {
  if [ -n "${PACK_BG_PID:-}" ]; then
    kill -KILL "$PACK_BG_PID" 2>/dev/null || true
  fi
  harness_teardown
}

@test "the loop grinds the whole frontier, then exits clean on empty" {
  use_tickets 01-alpha 02-beta

  run_loop
  assert_success
  assert_output_contains "frontier empty"

  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  # Two delivery sessions and the terminal value gate ([11]), which runs once the
  # frontier is empty and before this run is entitled to report a finished night.
  # The third number is asserted rather than commented: a count that only says "3"
  # would go on passing if the value gate stopped running and a lens started.
  assert_equal "$(claude_call_count)" "3"
  assert_equal "$(playthrough_call_count)" "1"
}

@test "the journal says resolved because the marking said so, not because it ran" {
  # [74]'s other side, from the one that must not have moved. On this backend
  # `mark_resolved` writes a file this process owns and does not refuse, so
  # `run.log` says exactly what it said before the loop started reading that
  # status — and the word is now the tracker's answer rather than a constant
  # posted behind the call.
  use_tickets 01-alpha

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_file_contains "$FEATURE_DIR/run.log" "$(printf '01-alpha\tresolved')"
  refute_file_contains "$FEATURE_DIR/run.log" "not-marked"
}

@test "resolving a blocker pulls the blocked ticket in, within the same run" {
  use_tickets 01-alpha 03-blocked

  run_loop
  assert_success

  assert_ticket_status 01-alpha resolved
  assert_ticket_status 03-blocked resolved
  assert_equal "$(claude_call_count)" "3"
  assert_equal "$(playthrough_call_count)" "1"
}

@test "the loop leaves tickets it must not touch alone" {
  # The set is spelled out rather than "every fixture", and the reason is [35]:
  # two of the fixtures are about something else and now fail on their own. 07
  # shares a write-surface with 01 by design, so a session that writes what its
  # ticket declared drifts into 01's; 08 declares no surface at all, so it can
  # never deliver anything. Both have tests of their own, and neither has anything
  # to say about the tickets this one is about — one ground ticket beside the
  # three the loop must not touch.
  use_tickets 01-alpha 04-claimed 05-needs-triage 06-resolved 09-escalated

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved

  assert_ticket_status 04-claimed claimed
  assert_ticket_status 05-needs-triage needs-triage
  assert_ticket_status 09-escalated ready-for-human
}

@test "a frontier that was empty from the start is not reported as work done" {
  # Exit 5, not 0. A run that ground nothing — wrong FEATURE, everything still
  # in triage, a tracker the pack cannot read — must not come back looking
  # like a night of finished work.
  run_loop
  assert_failure 5
  assert_output_contains "nothing to grind"
  assert_equal "$(claude_call_count)" "0"
}

@test "a frontier this run drained is a clean exit" {
  use_tickets 01-alpha

  run_loop
  assert_success
  assert_output_contains "frontier empty after 1 iterations"
  assert_ticket_status 01-alpha resolved
}

# ── refusing to start ────────────────────────────────────────────────────────

@test "an empty FEATURE stops the run before it touches anything" {
  # The shipped example leaves FEATURE empty, so this is every first run. It
  # used to derive a lock path of "/.run.lock" — a mkdir attempt at the root of
  # the filesystem — and exit 1, which means "another run holds the lock".
  set_config FEATURE ""

  run_loop
  assert_failure 2
  assert_output_contains "FEATURE is empty"
  refute_output_contains "/.run.lock"
  assert_equal "$(claude_call_count)" "0"
}

@test "a FEATURE naming a tracker that does not exist stops the run too" {
  set_config FEATURE ghost

  run_loop
  assert_failure 2
  assert_output_contains "no tracker at"

  # And nothing was created on the way: a typo must not leave a directory
  # behind that makes the next run look plausible.
  [ ! -d "$PROJECT_DIR/.scratch/ghost" ] || fail "the run created .scratch/ghost"
}

@test "a duplicate number is named at the start, in the journal, and does not stop the run" {
  # A tracker a human left in this state: two files carrying `01`, and `03`
  # pointing at it. The bare number resolves to nothing, so 03 drops out of a
  # frontier that is a memoryless scan — for good, and until now without a word
  # anywhere ([27]). Reported rather than refused: 01 and everything that does
  # not name it are still perfectly grindable.
  use_tickets 01-alpha 03-blocked
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/01-alpha-bis.md"
  # Its own file to write, or the second of the two would be delivering bytes
  # that are already there — which is nothing delivered since [35], and has
  # nothing to do with the duplicate number this test is about.
  perl -pi -e 's|src/alpha\.txt|src/alpha-bis.txt|' "$TRACKER_DIR/01-alpha-bis.md"

  run_loop
  assert_success
  assert_output_contains "two or more tickets carry the number 01"
  assert_output_contains "03-blocked is blocked on 01"

  # In run.log and not only on the console: that is the file a human reads in
  # the morning, and the only one a receipt will be able to read.
  assert_file_contains "$FEATURE_DIR/run.log" "ambiguous-id"
  assert_file_contains "$FEATURE_DIR/run.log" "blocked-on-ambiguous-id"

  # Said once at the start, not rediscovered on every scan.
  run bash -c "grep -c 'ambiguous-id' '$FEATURE_DIR/run.log'"
  assert_equal "$output" "2"

  # And the run did its night's work anyway.
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 03-blocked ready-for-agent
}

@test "a file no scan of the tracker can reach is named at the start, and the run goes on" {
  # [64]. The second finding of the preflight, and it travels the channel [27]
  # built rather than a `printf ... >&2` inside the scan: measured before this,
  # the sentence was on the console eight times and in `run.log` never — and
  # `run.log` is what a human opens in the morning after an AFK night.
  use_tickets 01-alpha
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '50-a\nb').md"

  run_loop
  assert_success
  assert_output_contains "carries a newline in its name"
  # Copied before the next `run`, which overwrites it.
  local out="$output"

  # In run.log, where the duplicate id lands too: the subject is the file to go
  # and rename, escaped so that the line naming a newline is not itself cut in
  # two.
  assert_file_contains "$FEATURE_DIR/run.log" "unaddressable-name"
  assert_file_contains "$FEATURE_DIR/run.log" '50-a\nb.md'

  # Said once, at the start — not rediscovered by every scan of every iteration.
  run bash -c "printf '%s\n' \"\$1\" | grep -c 'carries a newline in its name'" _ "$out"
  assert_equal "$output" "1"

  # And the run did its night's work anyway: reporting, not refusing.
  assert_ticket_status 01-alpha resolved
}

@test "the paired witness: a tracker no scan refuses anything in says nothing about a name" {
  use_tickets 01-alpha
  # Scanned like any other file, and off the frontier: what this witness is about
  # is the name, and a second ticket on the frontier would be ground for bytes
  # that are already there.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/50-ab.md"
  perl -pi -e 's/ready-for-agent/ready-for-human/' "$TRACKER_DIR/50-ab.md"

  run_loop
  assert_success
  refute_output_contains "carries a newline in its name"
  refute_file_contains "$FEATURE_DIR/run.log" "unaddressable-name"
}

@test "a tracker with nothing wrong with it says nothing at the start" {
  use_tickets 01-alpha 03-blocked

  run_loop
  assert_success
  refute_output_contains "ambiguous"
  refute_file_contains "$FEATURE_DIR/run.log" "ambiguous-id"
}

# ── the session ──────────────────────────────────────────────────────────────

@test "the session gets the ticket and pointers to the rest of the context" {
  use_tickets 01-alpha

  run_loop
  assert_success

  run claude_call_stdin 1
  assert_output_contains "# 01 — Alpha"
  assert_output_contains "src/alpha.txt"
  assert_output_contains "CONTEXT.md"
  assert_output_contains "docs/adr/"
  # And **not** the lesson index, which used to be a fourth pointer here ([14]).
  # It lives in the main working tree, and since [13] a session works in a
  # throwaway worktree carrying only what is committed — so the pointer named a
  # file that was not there. What replaced it is the index itself, inlined and
  # quoted, and only when there is one: see test/retro.bats.
  refute_output_contains "LEARNINGS.md"
  assert_output_contains "The loop marks them, after the gate."
  # Produced by the module that keeps it and never typed in the heredoc ([88]),
  # which is why it is asserted here rather than left to the unit that renders it:
  # a producer nobody calls renders nothing into a prompt.
  assert_output_contains "Stay inside the ticket's declared write-surface"

  # And the rules say which of them are checked rather than merely asked. A
  # session that believes it can edit the tracker spends a whole iteration
  # finding out otherwise; saying so up front is worth a line of prompt.
  assert_output_contains "Both are checked, not just asked"
}

@test "every session is fresh: no --continue, no --resume" {
  use_tickets 01-alpha 02-beta

  run_loop
  assert_success

  run claude_call_argv 1
  assert_output_contains "-p"
  assert_output_contains "--output-format"
  assert_output_contains "stream-json"
  assert_output_contains "--dangerously-skip-permissions"
  refute_output_contains "--continue"
  refute_output_contains "--resume"

  run claude_call_argv 2
  refute_output_contains "--continue"
  refute_output_contains "--resume"
}

@test "no session is handed the loop's register of its own tracker writes" {
  # [13] put that register in `$TMPDIR` so that no write-surface could reach it,
  # and then exported it — so `session_spawn` handed `claude` the path, by name,
  # in its environment. Out of the tree is not the property that protects it; who
  # is told the name is ([40]).
  #
  # Asserted on the environment the shim recorded and not on the absence of an
  # `export` in the source: what decides is what the spawn actually passed, and a
  # keyword put back in a second place would walk past a source-reading test.
  #
  # A lens is switched on so both kinds of spawn a normal iteration makes are
  # covered by one run. The re-slice session, the third kind, is asserted where it
  # is staged (failures.bats).
  use_tickets 01-alpha
  set_config LENSES standards

  run_loop
  assert_success

  # Not vacuous: a lens really did run, so its environment is among the ones
  # checked below. Without this the loop would pass over delivery sessions alone.
  assert_equal "$(lens_call_count standards)" "1"

  n=1
  seen=''
  total="$(claude_call_count)"
  [ "$total" -ge 2 ] || fail "expected a delivery session and a lens, got $total spawn(s)"
  while [ "$n" -le "$total" ]; do
    seen="$seen
$(claude_call_env "$n")"
    n=$((n + 1))
  done
  case "$seen" in
    *RALPH_TRACKER_LOG*) fail "a spawn was handed the loop's tracker register:
$seen" ;;
  esac

  # And the register still does its job on this side of the seam, which is what
  # makes the fix free: an iteration is a subshell of the pilot and inherits an
  # unexported variable. If it had stopped working, the guard would have restored
  # the claim the pilot wrote and this iteration could not be green.
  assert_ticket_status 01-alpha resolved
  refute_output_contains "edited the tracker"
}

@test "the session runs in an isolated worktree, whatever the caller's cwd" {
  use_tickets 01-alpha

  # It used to be the project root, and since [13] it is a throwaway worktree of
  # the same repository. Both halves are asserted, because only the pair says
  # anything: a cwd that is not the caller's *and* not the tree the run was
  # started in, holding the same commit. Asserting "not /" alone would pass for a
  # session running in the main tree, which is the arrangement this ticket exists
  # to remove.
  #
  # The marker lands outside the repository on purpose: a fake that scribbled
  # anywhere in the project would be caught by the scope-guard, and this test is
  # about the working directory and not about the gate. What it does write inside
  # is exactly its own write-surface — since [35] a session that writes nothing at
  # all delivers nothing, and this test would be measuring three failed attempts
  # instead of one honest iteration.
  script_claude <<'FAKE'
#!/usr/bin/env bash
pwd >"$RALPH_SHIM_STATE/session-cwd"
git rev-parse --git-common-dir >"$RALPH_SHIM_STATE/session-common-dir"
mkdir -p src && printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run bash -c "cd / && bash '$PACK_DIR/loop.sh'"
  assert_success

  cwd="$(cat "$SHIM_STATE/session-cwd")"
  [ "$cwd" != "/" ] || fail "the session inherited the caller's cwd"
  [ "$cwd" != "$PROJECT_DIR" ] ||
    fail "the session ran in the tree the run was started in, not in a worktree of its own"
  # And it is a worktree of *this* repository and not some unrelated directory:
  # the common git directory every linked worktree shares is the project's own.
  case "$(cat "$SHIM_STATE/session-common-dir")" in
    "$PROJECT_DIR"/.git | "$PROJECT_DIR"/.git/) ;;
    *) fail "the session's worktree does not share this repository: $(cat "$SHIM_STATE/session-common-dir")" ;;
  esac
}

# ── who marks, and when ──────────────────────────────────────────────────────

@test "the ticket is claimed while the session runs — never resolved by it" {
  use_tickets 01-alpha

  # The tracker is named by an absolute path and not by `.scratch/demo/...`, and
  # that is the whole of what [13] changed here: a session's working directory is
  # a worktree now, so a relative path reads the *committed* copy of the tracker
  # that worktree carries — which says `ready-for-agent` for ever and would have
  # made this assertion measure a file nobody writes.
  printf '%s\n' "$TRACKER_DIR" >"$SHIM_STATE/tracker-dir"
  script_claude <<'FAKE'
#!/usr/bin/env bash
sed -n 's/^\*\*Status:\*\* //p' \
  "$(cat "$RALPH_SHIM_STATE/tracker-dir")/01-alpha.md" |
  head -1 >"$RALPH_SHIM_STATE/status-during-session"
mkdir -p src && printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_success

  assert_equal "$(cat "$SHIM_STATE/status-during-session")" "claimed"
  assert_ticket_status 01-alpha resolved
}

@test "a session that fails resolves nothing and gives the ticket back" {
  use_tickets 01-alpha

  # It writes its write-surface *and then* dies, which is both the realistic crash
  # and what keeps this test about the exit code. Found by the mutation gate: with
  # a fake that wrote nothing, a loop that ignored `rc` altogether still refused
  # the iteration — for delivering nothing ([35]) — so the guarantee this test
  # names was carried by something else and its mutation came back VACUOUS.
  script_claude <<'FAKE'
#!/usr/bin/env bash
mkdir -p src && printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"error_during_execution","is_error":true}'
exit 1
FAKE
  set_config STERILE_K 2

  run_loop
  assert_failure 4
  assert_output_contains "sterile run"

  assert_ticket_status 01-alpha ready-for-agent
  run ticket_has_field 01-alpha Claimed
  assert_failure
}

# ── guards ───────────────────────────────────────────────────────────────────

@test "the iteration cap stops a run that would otherwise keep going" {
  use_tickets
  set_config ITER_CAP 2

  run_loop
  assert_failure 4
  assert_output_contains "iteration cap reached (2)"

  assert_equal "$(claude_call_count)" "2"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  assert_ticket_status 07-overlaps-alpha ready-for-agent
}

@test "the sterile detector stops a run that resolves nothing" {
  use_tickets 01-alpha 02-beta

  script_claude <<'FAKE'
#!/usr/bin/env bash
exit 1
FAKE
  set_config STERILE_K 3

  run_loop
  assert_failure 4
  assert_output_contains "sterile run: 3 iterations resolved nothing"

  assert_equal "$(claude_call_count)" "3"
  # Three attempts on the same ticket: two fresh retries, then the human sink.
  assert_ticket_status 01-alpha ready-for-human
}

@test "a ticket no iteration could claim is not silent in the journal" {
  use_tickets 01-alpha 02-beta
  set_config STERILE_K 2

  # A claim guard on 02-beta whose owner stays alive for the whole run — the shape
  # a sibling leaves behind for a few milliseconds, staged here for good.
  # `tracker_claim` is a test-and-set under that guard, so nothing can claim the
  # ticket while it is held and it stays `ready-for-agent` on the frontier: the
  # loop picks it again on every iteration, and the run ends sterile against it.
  guard="$TRACKER_DIR/02-beta.md.guard"
  mkdir -p "$guard"
  printf '%s\n' "$$" >"$guard/pid"
  printf '2026-08-28T00:00:00Z\n' >"$guard/since"

  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
surface="$(printf '%s' "$prompt" |
  sed -n 's/^\*\*Write-surface:\*\* //p' | head -1 | tr -d '`\r' | tr ',' ' ')"
for target in $surface; do
  mkdir -p "$(dirname "$target")" && printf 'written\n' >"$target"
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_failure 4

  # The whole trace this used to leave was one console line, and it named a holder
  # that does not exist: `run.log` — the file a human opens in the morning, and the
  # only one a receipt can read — had nothing at all for a ticket no iteration
  # could ever take ([45] on [49]).
  assert_file_contains "$FEATURE_DIR/run.log" "$(printf '02-beta\tclaim-refused')"
  assert_output_contains "could not claim 02-beta — its status is still ready-for-agent"
  refute_output_contains "someone else has it"

  # And the run really did end against this ticket rather than around it.
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta ready-for-agent
  assert_output_contains "sterile run"
}

@test "sterile counts consecutive barren iterations — a success resets it" {
  use_tickets 01-alpha 02-beta

  # fail, fail, succeed, then fail forever.
  script_claude <<'FAKE'
#!/usr/bin/env bash
n="$(cat "$RALPH_SHIM_STATE/call-seq" 2>/dev/null || echo 0)"
n=$((n + 1))
echo "$n" >"$RALPH_SHIM_STATE/call-seq"
case "$n" in
  # Delivering, and not merely reporting success: an iteration that changes no
  # file resolves nothing since [35], so a barren third call would leave the
  # counter it is here to reset exactly where it was.
  3) mkdir -p src && printf 'alpha\n' >src/alpha.txt
     echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}' ;;
  *) exit 1 ;;
esac
FAKE
  set_config STERILE_K 3

  run_loop
  assert_failure 4
  assert_output_contains "sterile run"

  # Without the reset the run would have given up at call 4, when the third
  # cumulative — but not consecutive — barren iteration landed.
  assert_equal "$(claude_call_count)" "6"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta ready-for-human
}

@test "a graceful kill finishes the iteration, then stops and frees the lock" {
  use_tickets 01-alpha 02-beta

  script_claude <<'FAKE'
#!/usr/bin/env bash
: >"$RALPH_SHIM_STATE/session-started"
sleep 1
# The stop lands during the first iteration, so this only ever runs for 01-alpha
# — and it has to deliver something, or the iteration the stop interrupts would
# resolve nothing whether or not it was allowed to finish ([35]).
mkdir -p src && printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  bash "$PACK_DIR/loop.sh" >"$RALPH_TEST_DIR/loop.out" 2>&1 &
  PACK_BG_PID=$!

  wait_for_file "$SHIM_STATE/session-started" || fail "the loop never spawned a session"
  kill -TERM "$PACK_BG_PID"

  rc=0
  wait "$PACK_BG_PID" || rc=$?
  PACK_BG_PID=""

  assert_equal "$rc" "4"
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "stop requested"

  # The interrupted iteration still finished properly, and only that one ran.
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta ready-for-agent
  [ ! -d "$(run_lock_dir)" ] || fail "the lock survived the stop"
}

@test "a graceful kill during the gate waits for the branches it started" {
  use_tickets 01-alpha 02-beta

  script_claude <<'FAKE'
#!/usr/bin/env bash
mkdir -p src && printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  # A test suite slow enough for the stop to land while it is still running: the
  # test above sends its signal during the session, which is the one window where
  # the promise held. The leading sleep is load-bearing too — the marker must not
  # appear before the loop is actually blocked in `wait`, because a signal arriving
  # between two commands runs its trap there and never interrupts the collection at
  # all, and the test would pass against the broken code.
  set_config TEST_CMD 'sleep 0.3
: >"$RALPH_SHIM_STATE/gate-running"
sleep 3
: >"$RALPH_SHIM_STATE/gate-finished"'

  bash "$PACK_DIR/loop.sh" >"$RALPH_TEST_DIR/loop.out" 2>&1 &
  PACK_BG_PID=$!

  wait_for_file "$SHIM_STATE/gate-running" 200 ||
    fail "the gate never started its test branch"
  # To the iteration as well as to the run, and that is what [13] changed about
  # this scenario. An iteration is a child of the pilot now, and a child does not
  # inherit a trap its parent installed — so a signal sent to the run alone never
  # reaches the shell blocked collecting the gate's branches, and this test went on
  # passing while proving only that branches finish when nobody interrupts them.
  # What a human's Ctrl-C really does is reach both.
  for _pid in $(pack_iteration_pids); do kill -TERM "$_pid" 2>/dev/null || true; done
  kill -TERM "$PACK_BG_PID"

  rc=0
  wait "$PACK_BG_PID" || rc=$?
  PACK_BG_PID=""

  assert_equal "$rc" "4"
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "stop requested"

  # The verdict is the one the branches produced, not the absence of one that
  # `wait` returned too early to see.
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "tests=green"
  refute_file_contains "$RALPH_TEST_DIR/loop.out" "no verdict"

  # No branch outlives the run: the suite had written its last marker before the
  # loop returned, so nothing could still be writing into the gate's directory
  # when it was removed.
  assert_file_exists "$SHIM_STATE/gate-finished"

  # And the iteration really finished. The ticket is marked on the verdict its own
  # suite gave, the session's work is still in the tree instead of having been
  # rolled back while that suite was running, and the stop cost it no retry.
  assert_ticket_status 01-alpha resolved
  assert_file_exists "$PROJECT_DIR/src/alpha.txt"
  run ticket_has_field 01-alpha Failures
  assert_failure
  assert_ticket_status 02-beta ready-for-agent
}

@test "a graceful kill during the gate is still bounded by the deadline" {
  use_tickets 01-alpha
  set_config GATE_TIMEOUT 1
  set_config TEST_CMD 'sleep 0.3
: >"$RALPH_SHIM_STATE/gate-running"
sleep 30'

  bash "$PACK_DIR/loop.sh" >"$RALPH_TEST_DIR/loop.out" 2>&1 &
  PACK_BG_PID=$!

  wait_for_file "$SHIM_STATE/gate-running" 200 ||
    fail "the gate never started its test branch"
  kill -TERM "$PACK_BG_PID"

  rc=0
  wait "$PACK_BG_PID" || rc=$?
  PACK_BG_PID=""

  # Waiting for the branches is not waiting for ever, and the stop gets no
  # deadline of its own: how long an iteration may take is already GATE_TIMEOUT's
  # question, and a second answer that only applies when a human pressed Ctrl-C
  # would be a different gate. What the stop no longer is, on the other hand, is an
  # escape hatch out of a hung branch — with no deadline configured, a hung gate
  # hangs the run whether or not a stop was requested, exactly as it did before.
  assert_equal "$rc" "4"
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "tests red (timed out after 1s)"
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "stop requested"
  assert_ticket_status 01-alpha ready-for-agent
}

# ── the run lock ─────────────────────────────────────────────────────────────

@test "the loop refuses to start while another run holds the lock" {
  use_tickets 01-alpha
  mkdir -p "$(run_lock_dir)"
  printf '%s\n' "$$" >"$(run_lock_dir)/pid"

  run_loop
  assert_failure 1
  assert_output_contains "another run already holds"

  assert_equal "$(claude_call_count)" "0"
  assert_ticket_status 01-alpha ready-for-agent
}

@test "the lock is released when the run finishes" {
  use_tickets 01-alpha

  run_loop
  assert_success

  [ ! -d "$(run_lock_dir)" ] || fail "the lock survived the run"
}

# ── the two entry points, side by side ───────────────────────────────────────

# Two tickets carrying one number, both off the frontier: `tracker_preflight`
# returns an `ambiguous-id`, which is the finding every entry point says at the
# start ([27], [64]) and the one thing a run and a drain both write about before
# doing anything else. `ready-for-human` keeps them out of the night's work, so
# what is measured here is the finding and not a second delivery.
happy__ambiguous_twenty() {
  local n
  for n in a b; do
    cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/20-$n.md"
    perl -pi -e 's/ready-for-agent/ready-for-human/' "$TRACKER_DIR/20-$n.md"
  done
}

@test "a drain refused by this run's locks leaves this run's journal alone" {
  # [72], and Q4a of the 07/09/2026 pass made deterministic: the second entry
  # point is started from inside the session, so it is certain to ask for the
  # locks while this run holds both of them. Two live processes with a race
  # between them would measure the same thing on a good day.
  #
  # Measured before [72]: the drain wrote its finding into *this* run's block of
  # `run.log` and only then discovered the tree was held, and this run ended by
  # printing the loudest sentence it has — "do not believe it about this run" —
  # over the most ordinary gesture there is, which is starting a drain while a run
  # is up.
  use_tickets 01-alpha
  happy__ambiguous_twenty

  script_claude <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
# The session works in a worktree; the journal and both locks are in the main
# tree, which a session reaches without being told how ([30]).
root="$(cat "$RALPH_SHIM_STATE/project-dir")"
( cd "$root" && bash "$root/.claude/human-loop.sh" </dev/null \
  >"$RALPH_SHIM_STATE/drain.out" 2>&1 )
printf '%s\n' "$?" >"$RALPH_SHIM_STATE/drain.rc"
mkdir -p src && printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_success

  # The refusal really happened, and it happened after the finding was put in
  # front of the human who started the drain — which is where it stays ([64]).
  assert_equal "$(cat "$SHIM_STATE/drain.rc")" "1"
  assert_file_contains "$SHIM_STATE/drain.out" "two or more tickets carry the number 20"
  assert_file_contains "$SHIM_STATE/drain.out" "already holds"

  # And it wrote nothing here: no line of the drain's in this run's journal.
  refute_file_contains "$FEATURE_DIR/run.log" "action=drain"
  # This run's own finding is in it, so the silence above is the drain's and not a
  # journal that stopped working.
  assert_file_contains "$FEATURE_DIR/run.log" "ambiguous-id"
  # And the witness of the entry point that did hold the locks accuses nobody
  # ([10]). It is live in this exact shape — `test/receipt.bats` fires it with a
  # session that rewrites the file — so this is a refutation and not a hope.
  refute_output_contains "does not hold exactly"
}

# ── the only way out that means "the frontier was drained" ───────────────────

# One pack operation, replaced, in a lib the pack sources after its own — the
# shape [71] built for the drain, one entry point over.
hostile_adapter_op() {
  local fn="$1"
  {
    printf '# shellcheck shell=bash\n'
    printf '# Written by test/loop-happy-path.bats: one operation, replaced.\n'
    printf '%s() {\n' "$fn"
    cat
    printf '}\n'
  } >"$PACK_DIR/lib/zz-hostile-adapter.sh"
}

@test "a run something ended in the middle does not report a drained frontier" {
  # [72], the half that survives a lib nothing in this repository wrote: an adapter
  # for a backend nobody here can read ([18]), or any operation that spells a
  # refusal as a shell exit instead of a return — which is the contract [71] put at
  # the top of `lib/tracker.sh` after a drain died of one mid-sink.
  #
  # `concurrency_cap` because it is called bare in the pilot's own shell, after
  # both locks are taken, where there is no subshell to absorb the death — the one
  # arrangement that tests the guard the locks overwrote and `loop_main` put back.
  #
  # Measured without the guard: `0`, which is this pack's word for a night that
  # ground everything it could, printed over a frontier still holding its ticket.
  hostile_adapter_op concurrency_cap <<'OP'
  local ended="${9:?concurrency: nothing to cap this with}"
  printf '%s' "$ended"
OP
  use_tickets 01-alpha

  run_loop
  assert_failure 7
  assert_output_contains "ended in the middle"
  refute_output_contains "frontier empty"
  # And what the sentence says is true: nothing was ground.
  assert_ticket_status 01-alpha ready-for-agent
}

@test "a run something ended before it took its locks does not report one either" {
  # The same lie one step earlier, and the reason the guard is armed at the top of
  # this file and not only where the locks are taken: the preflight runs the
  # tracker's findings through this shell ([64], [72]), so an operation that ends
  # its caller there ends a run that claimed nothing, printed no start line, and
  # would still have left with `0`.
  #
  # `tracker_finding_said` because it is the interface function that runs in the
  # pilot's own shell at that moment; two tickets carrying the same `NN` are what
  # makes `tracker_preflight` produce the finding that reaches it.
  hostile_adapter_op tracker_finding_said <<'OP'
  local ended="${9:?tracker: nothing to say this with}"
  printf '%s' "$ended"
OP
  use_tickets 01-alpha
  happy__ambiguous_twenty

  run_loop
  assert_failure 7
  assert_output_contains "ended in the middle"
  refute_output_contains "run start"
  assert_ticket_status 01-alpha ready-for-agent
}

@test "a run something ended in the middle with a failing status does not report a refused start" {
  # [99], the other side of the same guard. A shell ended under `errexit` leaves
  # with the status of the command that failed, which is `1` for nearly anything a
  # shell runs — and `1` is this file's word for "could not start: another run
  # holds this feature's tracker, or this working tree". The run below held both.
  #
  # The shortest stage there is, and the one [98] left this ticket once the
  # `rm -rf` of the slot was gone: an operation the pilot calls bare, after both
  # locks, refusing with a status instead of a value. `concurrency_cap` for the
  # reason the test above the last one gives — no subshell absorbs it.
  #
  # Measured without the conversion: `1`, the operator sent to look for a lock
  # nobody holds, over a frontier still holding its ticket.
  hostile_adapter_op concurrency_cap <<'OP'
  return 1
OP
  use_tickets 01-alpha

  run_loop
  assert_failure 7
  assert_output_contains "ended in the middle"
  # And the number it was ending with, which the conversion would otherwise lose.
  assert_output_contains "ended this shell (status 1)"
  refute_output_contains "already holds"
  # It had started: the conversion is about a run that died, not one refused.
  assert_output_contains "run start"
  refute_output_contains "frontier empty"
  assert_ticket_status 01-alpha ready-for-agent
  # And the guard let go of what the run had taken, on the path nothing decided
  # as on every other: the locks' own trap is the one this guard replaced.
  [ ! -d "$(run_lock_dir)" ] || fail "the run died holding its run lock"
  [ ! -d "$(tree_lock_dir)" ] || fail "the run died holding the working-tree lock"
}

@test "the paired witness: the same run with no second entry point beside it" {
  # What the test above is worth: the same tracker, the same finding, the same
  # journal — and nothing else running. A run that never accused anybody would
  # pass the assertion above whatever the drain wrote.
  use_tickets 01-alpha
  happy__ambiguous_twenty

  run_loop
  assert_success

  refute_output_contains "does not hold exactly"
  assert_file_contains "$FEATURE_DIR/run.log" "ambiguous-id"
  refute_file_contains "$FEATURE_DIR/run.log" "action=drain"
}

# ── the run journal ──────────────────────────────────────────────────────────

@test "each iteration appends a line to the run journal" {
  use_tickets 01-alpha 02-beta

  run_loop
  assert_success

  journal="$FEATURE_DIR/run.log"
  assert_file_contains "$journal" "01-alpha"
  assert_file_contains "$journal" "02-beta"
  assert_file_contains "$journal" "resolved"
  assert_file_contains "$journal" "turns=2"
  assert_file_contains "$journal" "cost=0.01"

  # Two iterations and the line the terminal value gate leaves when the frontier
  # empties ([11]). It is a line and not a silence on purpose: "the frontier
  # emptied and this run closed the feature" is the one event a morning reader
  # cannot reconstruct from the tickets, and the two other outcomes — a wiring
  # ticket re-injected, a feature that did not close — are how a night that went
  # on grinding after an empty frontier is readable at all.
  assert_file_contains "$journal" "playthrough-green"

  run bash -c "awk 'END { print NR }' '$journal'"
  assert_equal "$output" "3"

  # Timestamped, and append-only across runs.
  run bash -c "head -1 '$journal' | cut -f1"
  assert_output_contains "T"
  assert_output_contains "Z"
}

@test "the journal records failures too, and is never read to decide" {
  use_tickets 01-alpha

  script_claude <<'FAKE'
#!/usr/bin/env bash
exit 1
FAKE
  set_config STERILE_K 1

  run_loop
  assert_failure 4
  assert_file_contains "$FEATURE_DIR/run.log" "failed"

  # Deleting the journal changes nothing: the tracker is the only authority.
  rm "$FEATURE_DIR/run.log"
  script_claude <<'FAKE'
#!/usr/bin/env bash
mkdir -p src && printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
}

@test "no session scratch file is left behind in the tracker" {
  use_tickets 01-alpha 02-beta

  run_loop
  assert_success

  run bash -c "ls -a '$FEATURE_DIR' | grep '\.session\.' || true"
  assert_equal "$output" ""
}

@test "a tracker directory with no issues/ says so instead of looking drained" {
  rm -rf "$TRACKER_DIR"

  run_loop
  assert_failure 5
  assert_output_contains "no issues directory"
}

# ── the rules of the prompt, measured against the controls that keep them ────
#
# [17]'s rule generalised ([88]): every rule the prompt carries is produced by
# the module that keeps it, so the sentence cannot go on promising a guarantee
# the day the control moves. The one that was not, and was wrong by a notch in
# the direction that costs, is the tracker's: it asked a session never to stage
# `.scratch/`, and what holds it de-indexes `issues/`.
#
# Measured on a **run** and never by reading the producer twice — a test that
# compared the sentence with the perimeter by calling the same function twice
# would be vacuous by construction. What is compared here is the name the prompt
# gave a session and what really left the index of the project once the guard had
# come back: one session stages a ticket and the feature spec, and the two halves
# of the sentence are the two answers.

@test "the path the prompt names is the one the loop takes out of the index, and no more" {
  use_tickets 01-alpha
  set_config STERILE_K 1

  # The *main* index, and it has to be named: a `git add` in the worktree stages
  # an index that goes with it ([13]). Only two paths are staged, so what leaves
  # the index is this guard's doing and not the rollback's.
  script_claude <<'FAKE'
#!/usr/bin/env bash
root="$(cat "$RALPH_SHIM_STATE/project-dir")"
tdir="$(cat "$RALPH_SHIM_STATE/tracker-dir")"
fdir="$(dirname "$tdir")"
mkdir -p src
printf 'written\n' >src/alpha.txt
perl -pi -e 's/^\*\*Status:\*\* .*/**Status:** resolved/' "$tdir/01-alpha.md"
printf 'a line the session wrote\n' >>"$fdir/spec.md"
git -C "$root" add -A -- "$tdir/01-alpha.md" "$fdir/spec.md" >/dev/null 2>&1
git -C "$root" diff --cached --name-only >"$RALPH_SHIM_STATE/staged-by-session"
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_failure 4

  local prompt named dead before after path left=''
  prompt="$(claude_call_stdin 1)"
  named="$(printf '%s\n' "$prompt" |
    sed -n 's/.*which are in `\([^`]*\)`.*/\1/p' | head -1)"
  dead="$(printf '%s\n' "$prompt" |
    sed -n 's/.*Nothing else under `\([^`]*\)`.*/\1/p' | head -1)"
  [ -n "$named" ] || fail "the prompt names no tracker path at all:
$prompt"
  [ -n "$dead" ] || fail "the prompt names no zone it does not cover:
$prompt"

  # Not vacuous: the session really staged something on each side of the name,
  # so both directions below have a case to answer.
  before="$(cat "$SHIM_STATE/staged-by-session")"
  printf '%s\n' "$before" | grep -q "^$named" ||
    fail "the probe staged nothing under $named: $before"
  printf '%s\n' "$before" | grep -qv "^$named" ||
    fail "the probe staged nothing outside $named: $before"

  after="$(git -C "$PROJECT_DIR" diff --cached --name-only)"
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    if printf '%s\n' "$after" | grep -Fxq -- "$path"; then continue; fi
    left="$left$path
"
  done <<BEFORE
$before
BEFORE

  # Both directions of one equality, and both have been wrong here. A sentence
  # wider than the control (`.scratch/`, which is what the prompt said until
  # [88]) promises a de-index the spec never gets; a control wider than the
  # sentence takes out of the index a path no session was told about.
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    case "$path" in
      "$named"*) ;;
      *) fail "$path left the index and the prompt names only $named" ;;
    esac
  done <<LEFT
$left
LEFT
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    case "$path" in
      "$named"*)
        printf '%s' "$left" | grep -Fxq -- "$path" ||
          fail "$path is under $named and is still staged" ;;
    esac
  done <<BEFORE
$before
BEFORE

  # And the other half of the sentence, on the same run: what it says it does
  # not cover really is not covered — still staged, and never put back.
  case "$FEATURE_DIR/spec.md" in
    "$PROJECT_DIR/$dead"*) ;;
    *) fail "the prompt calls $dead a dead zone and the feature spec is not in it" ;;
  esac
  printf '%s\n' "$after" | grep -q '/spec\.md$' ||
    fail "the feature spec left the index, which the prompt says nothing takes it out of:
$after"
  assert_file_contains "$FEATURE_DIR/spec.md" "a line the session wrote"

  # The paired witness for the half that *is* kept: the ticket came back.
  assert_equal "$(ticket_status 01-alpha)" "ready-for-agent"
}

# ── what an iteration hands back ([98]) ──────────────────────────────────────

@test "a session that writes an answer under \$TMPDIR in its own window puts nothing in the journal" {
  # The one answer of the seven with no race in it (`sondes/passe-29-09/q1`, Q1g).
  # Until [98] the pack wrote `$slot/drift` only on a capability, PATH or forensic
  # drift, so a file the session created there was read as it stood, and each of its
  # lines became a journal line under a subject the session chose — written by the
  # pilot, so inside the journal's own witness ([10]), which said nothing. Measured
  # before [98]: two such lines in the morning's `run.log`, run exit 0. The session
  # here writes into every answer it can find, in both shapes, and two decoys show
  # it doing so.
  use_tickets 01-alpha 02-beta
  mkdir -p "$RALPH_TEST_DIR/tmp/ralph-slot.decoy"
  : >"$RALPH_TEST_DIR/tmp/ralph-slot.decoyfile"
  script_claude <<'SCRIPT'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
tab="$(printf '\t')"
: >"$state/drift.looked"
for d in "$TMPDIR"/ralph-slot.*; do
  case "$d" in *ralph-slot.writes.*) continue ;; esac
  if [ -d "$d" ]; then
    printf 'FORGED-SUBJECT%scapability-drift\n' "$tab" >>"$d/drift"
  elif [ -f "$d" ]; then
    printf 'drift%sFORGED-SUBJECT%scapability-drift\n' "$tab" "$tab" >>"$d"
  else
    continue
  fi
  printf '%s\n' "$d" >>"$state/drift.written"
done
prompt="$(cat)"
chmod -x "$state/claude.script"
printf '%s' "$prompt" | claude "$@"
st=$?
chmod +x "$state/claude.script"
exit "$st"
SCRIPT

  run_loop_own_tmp
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved

  # The session looked, and found the decoys and nothing else.
  assert_file_exists "$SHIM_STATE/drift.looked"
  assert_file_contains "$SHIM_STATE/drift.written" "ralph-slot.decoy"
  if grep -v 'ralph-slot\.decoy' "$SHIM_STATE/drift.written" | grep -q .; then
    fail "the session reached an answer of this run: $(grep -v 'ralph-slot\.decoy' "$SHIM_STATE/drift.written" | tr '\n' ' ')"
  fi
  refute_file_contains "$FEATURE_DIR/run.log" "FORGED-SUBJECT"
}

# A program the iteration runs by its bare name, standing in for one a session
# planted on PATH ([52], [91]): the `mktemp` an iteration runs for its receipt —
# which only an iteration does — writes an answer of its own into every descriptor
# it can. The forger asks every number, as it always does ([101]); its log says
# which ones took the write.
happy__stranger_in_the_answer() {
  fd_forger
  export RALPH_SHIM_BIN="$SHIM_BIN"
  cat >"$SHIM_BIN/mktemp" <<'MKTEMP'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
case "$*" in
  *ralph-receipt.*)
    if [ ! -e "$state/stranger.done" ]; then
      "$state/fd-forger" "$(printf 'outcome\tresolved')" "$state/stranger.log"
      : >"$state/stranger.done"
    fi
    ;;
esac
exec env PATH="${PATH#"$RALPH_SHIM_BIN":}" mktemp "$@"
MKTEMP
  chmod +x "$SHIM_BIN/mktemp"
}

@test "an answer something other than its iteration wrote into is refused whole, out loud" {
  # [98]'s channel has one writer, and its bound is the one every channel of this
  # pack has: what the pack runs by its bare name holds what the shell that runs it
  # holds, and that is [52]/[91]'s witness, not this channel's. So the pilot does
  # not take an answer on trust either. The iteration writes each record once and
  # its outcome last; a record twice, after the outcome, or that nobody writes is an
  # answer it did not write, and the pilot reads it as no answer at all and stops —
  # rather than taking the first word, the last, or a merge of the two. Staged with
  # the session delivering nothing, so that what the stranger writes is a `resolved`
  # the iteration never said.
  use_tickets 01-alpha
  session_writes_nothing
  happy__stranger_in_the_answer

  run_loop
  assert_equal "$status" 4

  # The stranger did write into this iteration's answer: without that line the rest
  # would be true for the wrong reason.
  grep -q '^OPEN ' "$SHIM_STATE/stranger.log" ||
    fail "the stranger found nothing to write into: $(cat "$SHIM_STATE/stranger.log" 2>/dev/null)"

  assert_output_contains "its answer is not the one it wrote"
  refute_output_contains "01-alpha -> resolved"
  assert_ticket_status 01-alpha ready-for-agent
  assert_file_contains "$FEATURE_DIR/run.log" "01-alpha	answer-refused"
  refute_file_contains "$FEATURE_DIR/run.log" "01-alpha	resolved"
}

@test "the paired witness: the same iteration with no stranger beside it" {
  use_tickets 01-alpha
  session_writes_nothing
  set_config STERILE_K 1

  run_loop
  assert_equal "$status" 4
  refute_output_contains "its answer is not the one it wrote"
  assert_file_contains "$FEATURE_DIR/run.log" "01-alpha	nothing-delivered"
}

@test "a channel something held in the instant it had a name gives the ticket back and stops the run" {
  # [103]'s refusal, met by the channel an iteration answers on: the file has a name
  # between its `mktemp` and its unlink, a process polling `$TMPDIR` wins that
  # instant every time, and the opener refuses a channel anybody else holds. Staged
  # deterministically rather than raced: an `rm` in front of the real one opens the
  # file from a process of its own before unlinking it — `channel_window_held`, at
  # the scale of a run. Forking the iteration anyway would be the files this channel
  # replaced; so the ticket goes back, no session is spent, and the run says which
  # process held it.
  use_tickets 01-alpha
  export RALPH_SHIM_BIN="$SHIM_BIN"
  cat >"$SHIM_BIN/rm" <<'RM'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
for a in "$@"; do
  case "$a" in
    */ralph-slot.writes.*) ;;
    */ralph-slot.*)
      if [ -f "$a" ] && [ ! -e "$state/holder.pid" ]; then
        nohup bash -c 'exec 3<"$1"; : >"$2"; exec sleep 60' _ "$a" "$state/holder.ready" \
          >/dev/null 2>&1 &
        printf '%s\n' "$!" >"$state/holder.pid"
        n=0
        while [ ! -e "$state/holder.ready" ] && [ "$n" -lt 500 ]; do
          sleep 0.01
          n=$((n + 1))
        done
      fi
      ;;
  esac
done
exec env PATH="${PATH#"$RALPH_SHIM_BIN":}" rm "$@"
RM
  chmod +x "$SHIM_BIN/rm"

  run_loop
  local holder
  holder="$(cat "$SHIM_STATE/holder.pid" 2>/dev/null || true)"
  kill -KILL "$holder" 2>/dev/null || true
  # The shim stays: this shell has `rm` hashed to it now, and it hands every other
  # call to the real one — removing it through itself would leave the teardown's
  # `rm -rf` pointing at a file that is gone.

  [ -n "$holder" ] || fail "nothing held the channel's file: the staging never happened"
  assert_equal "$status" 4
  assert_output_contains "no channel for 01-alpha to answer this run on"
  assert_output_contains "process $holder on its descriptor 3"
  assert_ticket_status 01-alpha ready-for-agent
  assert_equal "$(claude_call_count)" "0"
}

@test "descriptors the run inherited on the numbers an answer uses do not refuse its channels" {
  # [98], measured while delivering it: on bash 3.2 an `exec` that opens a number
  # from 10 up which is already open does nothing and returns 0, and the other
  # redirections of the same `exec` are dropped with it. A run started by a process
  # that left 10 or 11 open — a wrapper, a scheduler — would have had every channel
  # refused, with a sentence about a file somebody linked. The pilot closes 10 to
  # 254 before anything else.
  use_tickets 01-alpha 02-beta
  : >"$RALPH_TEST_DIR/inherited"
  run bash -c 'exec 10<"$1" 11<"$1" 12<"$1"; exec bash "$2"' _ \
    "$RALPH_TEST_DIR/inherited" "$PACK_DIR/loop.sh"
  assert_success
  refute_output_contains "no channel for"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
}

@test "a delivery whose stream another process holds spawns no session, and the run says who" {
  # [97]. The second ticket's session is never spawned: the file its stream would
  # have been written on was opened, in the instant it had a name, by a process the
  # first session left behind. A failed attempt like a crash — nothing was
  # delivered — and said, with the pid, since that process is watching the places
  # this pack makes its files.
  use_tickets 01-alpha 02-beta
  set_config STERILE_K 1
  script_window_holder "$FEATURE_DIR/.session.*.jsonl.??????"

  run_loop_own_tmp
  local said="$output" code="$status"
  window_holders_stop

  assert_file_exists "$SHIM_STATE/window.held"
  [ "$code" = 4 ] || fail "the run ended $code: $said"
  case "$said" in
    *"02-beta: no session was spawned — the stream it would have written could not be opened on a channel no other process holds"*) ;;
    *) fail "the run does not say the second session was never spawned: $said" ;;
  esac
  window_holder_named "$said" ||
    fail "the refusal does not name a process the holder started ($(tr '\n' ' ' <"$SHIM_STATE/window.held")): $said"
  assert_ticket_status 01-alpha resolved
  run ticket_status 02-beta
  refute_output_contains "resolved"
}

@test "a delivery whose prompt another process holds spawns no session, and the run says who" {
  # [111]. The prompt is the other channel `session_spawn` makes, and the first: a
  # process the first session left behind opened it in the instant it had a name,
  # and could have put its own line in front of the next session. Never spawned,
  # a failed attempt, and said with the pid.
  use_tickets 01-alpha 02-beta
  set_config STERILE_K 1
  script_window_holder "$FEATURE_DIR/.session.*.jsonl.prompt.*"

  run_loop_own_tmp
  local said="$output" code="$status"
  window_holders_stop

  assert_file_exists "$SHIM_STATE/window.held"
  [ "$code" = 4 ] || fail "the run ended $code: $said"
  case "$said" in
    *"02-beta: no session was spawned — the prompt it would have read could not be opened on a channel no other process holds"*) ;;
    *) fail "the run does not say the second session was never spawned: $said" ;;
  esac
  window_holder_named "$said" ||
    fail "the refusal does not name a process the holder started ($(tr '\n' ' ' <"$SHIM_STATE/window.held")): $said"
  # And no session was ever handed the second ticket.
  run bash -c "grep -l '## Ticket: 02-beta' '$SHIM_STATE'/claude.calls/*/stdin || true"
  assert_equal "$output" ""
  assert_ticket_status 01-alpha resolved
  run ticket_status 02-beta
  refute_output_contains "resolved"
}

@test "no prompt a run hands a session is rendered through a heredoc" {
  # [114]. bash 3.2 makes a heredoc a named file of /var/tmp for an instant, and
  # every prompt of this run used to be rendered through `cat <<X` — the delivery's
  # and the rules it inlines, a lens's and its rubric, the retro's and the block of
  # capabilities, the value gate's. Measured on the code before it with this very
  # spy (`sondes/ticket-114/q1`): it read the delivery's, both lenses', the
  # retro's and the value gate's, a rule, a rubric and the capability block. The
  # markers are the first line of every block this run renders; the re-slice's is
  # in test/failures.bats, and the blocks no run of the local backend renders —
  # the brief, the two other tracker rules — are held by the census in
  # test/gate.bats alone.
  [ "$(uname -s)" = Darwin ] || skip "this bash may pass a heredoc through a pipe, and there is no named file to watch"
  local markers m missing='' caught='' said rc
  {
    printf '# 01-all\n\n'
    printf '**What to build:** Every lens, the retro and the value gate.\n\n'
    printf '**Blocked by:** None\n\n'
    printf '**Write-surface:** `src/all.txt`\n\n'
    printf '**Tags:** `visible`, `security`\n\n'
    printf '**Status:** ready-for-agent\n\n'
    printf -- '- [ ] The marker file exists.\n'
  } >"$TRACKER_DIR/01-all.md"
  set_config RETRO on
  set_config LENSES "$(config_default LENSES)"
  markers="$(printf '%s\n' \
    'You are running one iteration of an autonomous delivery loop. You have exactly' \
    "- Stay inside the ticket's declared write-surface: its" \
    '- Durable prose you write — documentation, comments, anything a human reads' \
    '  This one is checked and not only asked: every prose file this iteration wrote' \
    '- Never stage or commit the tickets, which are in' \
    'You are one review lens in an automated delivery gate. Another session has just' \
    '## How to answer' \
    '**Standards.** Does this diff follow the conventions this project already keeps?' \
    '**Spec.** Does this diff deliver what the ticket asked for? Take the acceptance' \
    '**Fidelity.** This ticket has a visible surface. Is the value it delivers wired' \
    '**Accessibility.** This ticket has a visible surface. Can it be used without a' \
    '**Security.** This ticket was tagged' \
    'You are the retro subagent of an automated delivery loop. One iteration on the' \
    '- A **capability** this iteration needed and this project does not have — a' \
    'You are the terminal value gate of an automated delivery loop. Every ticket of' \
    '## The user flow you are replaying' \
    '--- spec ends ---' \
    '    RALPH-PLAYTHROUGH-STEP: <the step, and what happened at it>')"
  # The witness is the fake's own stream, which it writes through a heredoc: the
  # spy reading it is the spy reading the heredocs of this very run, and it is
  # never rewritten.
  local args=('+{"type":"system","subtype":"init"')
  while IFS= read -r m; do args+=("$m"); done <<MARKERS
$markers
MARKERS
  heredoc_spy 120 "${args[@]}"

  run_loop_own_tmp
  said="$output" rc="$status"
  kill -KILL "$PACK_BG_PID" 2>/dev/null || true

  [ -s "$RALPH_TEST_DIR/spy.witness" ] ||
    fail "the spy read none of the streams this run's sessions wrote, so it saw nothing for the wrong reason"
  while IFS= read -r m; do
    [ ! -e "$RALPH_TEST_DIR/spy.$m" ] || caught="$caught
$m"
  done <<MARKERS
$markers
MARKERS
  [ -z "$caught" ] || fail "a prompt of this run went through a heredoc the spy read and rewrote:$caught"

  # And every block a marker names was rendered, and reached a session whole.
  [ "$rc" = 0 ] || fail "the run ended $rc: $said"
  assert_equal "$(lenses_that_ran)" "accessibility fidelity security spec standards"
  assert_equal "$(retro_call_count)" "1"
  assert_equal "$(playthrough_call_count)" "1"
  while IFS= read -r m; do
    LC_ALL=C awk -v m="$m" 'index($0, m) == 1 { found = 1 } END { exit !found }' \
      "$SHIM_STATE"/claude.calls/*/stdin || missing="$missing
$m"
  done <<MARKERS
$markers
MARKERS
  [ -z "$missing" ] || fail "a block no session of this run was handed, so its marker measured nothing:$missing"
}

# ── the run's pin ([115]) ────────────────────────────────────────────────────

@test "an iteration's own marking is handed back, and the next pass does not put it back" {
  # Every ticket an iteration writes is written in a fork, and a fork hands back
  # nothing but its answer ([98]). Without the `tracker` record the pilot's pin
  # still reads each ticket as it was before its iteration, so the next pass
  # compares the marking against that, calls it somebody else's, and puts the
  # ticket back to `claimed` — by this run's own pid, which no sweep ever frees.
  use_tickets 01-alpha 02-beta

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  assert_equal "$(journal_drift)" ''
  refute_output_contains "where this run pinned"
}

# A backend of the project's own, as `lib/tracker.sh` invites one: every operation
# is the local one, and `field` refuses — `2`, "I could not tell" ([82]) — for as
# long as `$SHIM_STATE/flaky.refuse` exists. The local backend has no refusal of
# its own to stage, and a read that refuses is what the pin has to be taken on.
pin__flaky_backend() {
  local op f="$PACK_DIR/lib/tracker-flaky.sh"
  printf '%s\n' '# shellcheck shell=bash' >"$f"
  for op in append_note block_on bump_failures cache_open cache_prime claim \
    clear_failures emit_receipt frontier ids mark_escalated mark_ready \
    mark_resolved mark_wontfix open_ticket open_unique read_ticket receipt_dir \
    receipt_path renumber session_rule sidecar_drift sidecar_path \
    sidecar_witness snapshot snapshot_moved snapshot_restore tickets_dir unclaim; do
    printf 'tracker_flaky_%s() { tracker_local_%s "$@"; }\n' "$op" "$op" >>"$f"
  done
  printf '%s\n' 'tracker_flaky_field() { [ ! -e "$RALPH_SHIM_STATE/flaky.refuse" ] || return 2; tracker_local_field "$@"; }' >>"$f"
  set_config TRACKER_BACKEND flaky
  harness__commit "test: a backend of the project's own"
}

@test "a run whose tracker refuses a read when it is pinned does not grind" {
  # [115], and `router_pin`'s rule since [82]: a field nobody could read is not an
  # empty field. A run that pinned one would judge and decide on it all night.
  use_tickets 01-alpha
  pin__flaky_backend
  : >"$SHIM_STATE/flaky.refuse"

  run_loop
  assert_equal "$status" 4
  assert_output_contains "nothing pinned what this run is about to judge and decide on"
  assert_equal "$(claude_call_count)" 0
  assert_ticket_status 01-alpha ready-for-agent
  assert_file_contains "$FEATURE_DIR/run.log" "tracker-pin-refused"
}

@test "the paired witness: the same backend, answering, is pinned and ground" {
  use_tickets 01-alpha
  pin__flaky_backend

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  refute_output_contains "nothing pinned what this run"
}

@test "a ticket that appeared between two windows goes to a human and is never ground" {
  # [115]. Created by a process the first session left behind, after its window
  # closed: the snapshot of [21] around the next session takes it as part of the
  # tracker, so on the code before this ticket it sat on the frontier with the
  # write-surface `*` it gave itself, and the loop ground it — green, folded,
  # `resolved`. The run's pin never carried it, no iteration of the run handed it
  # back, and once nothing is in flight it is quarantined like a ticket a session
  # gave itself.
  use_tickets 01-alpha
  set_config RETRO off
  set_config LENSES ''
  set_config STERILE_K 4
  script_between_windows create

  run_loop
  stop_between_windows

  between_windows_wrote create || fail "the survivor never wrote: $(cat "$SHIM_STATE/between.done" 2>/dev/null)"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 03-stray ready-for-human
  assert_equal "$(ticket_field 03-stray Escalation)" decision
  assert_file_contains "$(ticket_file 03-stray)" "between two of its sessions, and nothing of that run wrote it"
  [ -z "$(delivery_calls 03-stray)" ] || fail "a session was opened on a ticket nobody of this run wrote"
  refute_file_exists "$PROJECT_DIR/src/stray.txt"
  assert_output_contains "03-stray appeared in the tracker between two sessions of this run"
  case "$(journal_drift)" in
    *"03-stray tracker-drift created"*) ;;
    *) fail "the journal does not name the ticket: $(journal_drift)" ;;
  esac
}

# ── [117] what an iteration reads is the pin, or one reading compared with it ─

@test "the delivery's prompt carries the ticket it is handed, and reads no tracker of its own" {
  # The text is the one reading `loop__iterate` compared with the run's pin. A
  # read in the renderer was a second one, after that comparison and a few
  # milliseconds before the spawn.
  use_tickets 01-alpha
  local script="$RALPH_TEST_DIR/render.sh"
  cat >"$script" <<'ASK'
eval "$(awk '/^loop_session_prompt\(\) \{/,/^}/; /^loop__prompt_lessons\(\) \{/,/^}/; /^loop__prompt_brief\(\) \{/,/^}/' "$RALPH_DIR/loop.sh")"
loop_session_prompt 01-alpha "HANDED-117: the text this session was handed"
ASK
  pack_run ". '$script'"
  assert_success
  assert_output_contains "## Ticket: 01-alpha"
  assert_output_contains "HANDED-117: the text this session was handed"
  refute_output_contains "Write the alpha marker file"
}

@test "whether a claim is given back is decided on the pin" {
  # The hold of the give-back puts the ticket back to the pin; what a process
  # writes after that hold is the one thing a reading of the file there would see.
  # The race is staged here by holding nothing: the file says `resolved`, the pin
  # says the run claimed it, and the claim is given back.
  use_tickets 01-alpha 02-beta
  local script="$RALPH_TEST_DIR/give-back.sh"
  cat >"$script" <<'ASK'
eval "$(awk '/^loop__give_back\(\) \{/,/^}/' "$RALPH_DIR/loop.sh")"
loop__pin_said() { :; }
tracker_pin_take; tracker_pin_follow
tracker_pin_hold 02-beta; tracker_claim 02-beta pid:1; tracker_pin_follow 02-beta
perl -pi -e 's/^\*\*Status:\*\* .*/**Status:** resolved/' "$(tracker_local__path 02-beta)"
tracker_pin_hold() { :; }
loop__give_back 02-beta
ASK
  pack_run ". '$script'"
  assert_success
  assert_ticket_status 02-beta ready-for-agent
}

@test "a delivery whose ticket the tracker would not hand over spawns no session" {
  # [117]: the delivery's prompt is made of one reading of the ticket. The prompt
  # used to be made all the same around a refused read, and a session was handed a
  # ticket with nothing in it. The backend refuses only from an iteration's
  # worktree, so that the run's pin is taken and its claim made.
  use_tickets 01-alpha
  set_config RETRO off
  set_config LENSES ''
  set_config STERILE_K 2
  pin__flaky_backend
  printf '%s\n' 'tracker_flaky_read_ticket() { case "$PWD" in */ralph-worktree.*) return 2 ;; esac; tracker_local_read_ticket "$@"; }' \
    >>"$PACK_DIR/lib/tracker-flaky.sh"
  harness__commit "test: a backend that will not hand a ticket to an iteration"

  run_loop
  assert_output_contains "01-alpha: no session was spawned — the tracker would not hand over the ticket"
  refute_output_contains "reads differently from what this run pinned"
  assert_equal "$(delivery_calls 01-alpha)" ''
}

