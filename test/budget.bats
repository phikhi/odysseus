#!/usr/bin/env bats
#
# The usage budget ([08]).
#
# Two sources answer the same question — how much of the subscription is left —
# and they are not interchangeable, which is what most of this file is about. The
# endpoint is asked before a session exists and is out of reach of the session
# being judged. The in-band `rate_limit_event` is free and arrives in a file that
# session can write ([23]), so it may make the run more cautious and never less,
# and what it can cost is bounded by things no session writes.
#
# What every test here has to keep honest:
#
#   - a figure this pack could not read is never read as zero. A budget watch
#     that passes everything in silence is the false green this pack exists for;
#   - a pause never touches `Failures:`, and a red gate is never forgiven for
#     being hungry. The classifier is only allowed in front of the outcomes where
#     *nothing was judged*;
#   - the run comes back. Every deadline in this file is short on purpose, and a
#     test that asserts a pause happened also asserts the loop came out of it.

load helpers/harness
load helpers/assert

setup() {
  harness_setup
}

teardown() {
  harness_teardown
}

# An instant, N seconds from now, as an epoch. `usage_payload` writes it the way
# the endpoint does, as an ISO instant; the in-band event writes the epoch itself.
budget_soon() {
  printf '%s\n' "$(($(date +%s) + ${1:-2}))"
}

# The answer the endpoint gave on 08/12/2026 at 13:28 UTC, as it came: `seven_day`
# at `1.0` with `utilization_precise` at `0.6`, and every reset in the past by now.
budget_capture() {
  cat "$RALPH_FIXTURES/usage-endpoint.json"
}

# A session the API refused: it emits the in-band event and dies non-zero,
# without writing a line of the ticket. That is the shape the classifier has to
# tell apart from a crash, and the exit code alone cannot.
#
# The fourth argument is whatever the session does before it dies — the half a
# refused session leaves behind, which is what the rollback has to deal with.
script_refused_session() {
  local status="${1:-blocked}" window="${2:-five_hour}" reset="${3:-0}"
  local extra="${4:-}"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'cat >/dev/null\n'
    [ -z "$extra" ] || printf '%s\n' "$extra"
    printf "printf '%%s\\\\n' '%s'\n" \
      '{"type":"system","subtype":"init","session_id":"s","model":"test-model"}'
    printf "printf '%%s\\\\n' '{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"%s\",\"resetsAt\":%s,\"rateLimitType\":\"%s\",\"isUsingOverage\":false}}'\n" \
      "$status" "$reset" "$window"
    printf "printf '%%s\\\\n' '%s'\n" \
      '{"type":"result","subtype":"error_during_execution","is_error":true,"num_turns":0,"total_cost_usd":0}'
    printf 'exit 1\n'
  } | script_claude
}

# Wait until a line shows up in a background run's output. `wait_for_file` cannot
# do this: the file exists from the first line the loop prints.
budget_wait_for_line() {
  local file="$1" needle="$2" tries="${3:-200}"
  while [ "$tries" -gt 0 ]; do
    grep -qF -- "$needle" "$file" 2>/dev/null && return 0
    tries=$((tries - 1))
    sleep 0.05
  done
  return 1
}

# Collect a background run, with a deadline of its own, and answer 99 if it had
# to be killed to get one.
#
# Every guarantee in this file that bounds a *wait* has this shape: removed, it
# does not fail, it sleeps. A test that simply ran the loop and asserted on its
# exit code would leave `bash test/mutate.sh` sitting on a planted defect
# instead of reporting it ([25] wrote this down for the gate's deadline).
budget_wait_for_exit() {
  local pid="$1" limit="${2:-30}" waited=0 rc=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$limit" ]; then
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 99
    fi
    sleep 1
    waited=$((waited + 1))
  done
  wait "$pid" || rc=$?
  return "$rc"
}

# ── reading the payload ──────────────────────────────────────────────────────

@test "a window this pack cannot read is not read as zero" {
  # The unit test the spec allows itself here, and the reason is that this is
  # where a budget watch goes quietly wrong: an absent figure read as 0% is a
  # gate that passes everything and reports green. Driving each shape below
  # through the loop would be a run per `sed`.
  #
  # `utilization` is a percent — "0-100", by the description the client ships
  # with — and read as one, always ([119]). Until then a figure at or under 1 was
  # taken for a fraction, a shape this repository had invented, so `1.0`, the
  # first percent of every window, read 100 and stopped the night.
  #
  # The body is a variable of its own: bash 3.2 reads the quotes of a JSON object
  # inside `"$( … )"` wrong and brace-expands it.
  pack_run 'for u in 0.0 1.0 4.0 42.0 95.0 100.0; do
      body="{\"five_hour\":{\"utilization\":$u,\"resets_at\":1785952800}}"
      printf "%s=[%s]\n" "$u" "$(budget__window "$body" five_hour)"
    done'
  assert_success
  assert_output_contains "0.0=[0 1785952800]"
  assert_output_contains "1.0=[1 1785952800]"
  assert_output_contains "4.0=[4 1785952800]"
  assert_output_contains "42.0=[42 1785952800]"
  assert_output_contains "95.0=[95 1785952800]"
  assert_output_contains "100.0=[100 1785952800]"

  # Above 100 is a shape the client documents — usage can run past a window's
  # cap — and it is the wall itself. Refused, as it was, the window went unwatched
  # and a run with another window to read set off exactly where it should stop.
  pack_run 'budget__window "{\"five_hour\":{\"utilization\":104.0,\"resets_at\":1785952800}}" five_hour'
  assert_success
  assert_equal "$output" "104 1785952800"

  # `utilization_precise` is the client's figure for display, and the client says
  # why it is not the one to decide on: "a blocked account can read just under
  # 100 here". It is not read, neither in place of the other nor alone.
  pack_run 'budget__window "{\"five_hour\":{\"utilization\":100.0,\"utilization_precise\":99.6,\"resets_at\":1785952800}}" five_hour'
  assert_success
  assert_equal "$output" "100 1785952800"
  pack_run 'budget__window "{\"five_hour\":{\"utilization_precise\":99.6,\"resets_at\":1785952800}}" five_hour || printf "refused\n"'
  assert_success
  assert_equal "$output" "refused"

  # And the refusals: a window that is not there, and a figure that is not one —
  # a word, null, a negative. Each prints nothing, and `budget_check` counts that
  # as "not watched" rather than as "nothing used".
  pack_run 'budget__window "{\"seven_day\":{\"utilization\":10.0}}" five_hour || printf "refused\n"'
  assert_success
  assert_equal "$output" "refused"

  pack_run 'for u in "\"lots\"" null -3.0; do
      budget__window "{\"five_hour\":{\"utilization\":$u,\"resets_at\":1785952800}}" five_hour ||
        printf "%s refused\n" "$u"
    done'
  assert_success
  assert_output_contains '"lots" refused'
  assert_output_contains "null refused"
  assert_output_contains "-3.0 refused"
}

@test "a reset is read in every shape the endpoint writes it, and guessed in none" {
  # The endpoint writes `resets_at` as an ISO instant with microseconds and a
  # `+00:00` offset ([119]). Until then only `…Z` and an epoch were read: the reset
  # of a real wall was empty, so a spent session window stopped the run instead of
  # pausing it ([08]) and a weekly one armed nothing ([09]). The three spellings of
  # 18:00 UTC below are one instant; the in-band event writes an epoch.
  pack_run 'for v in 2026-12-08T18:00:00.308349+00:00 2026-12-08T18:00:00+00:00 \
      2026-12-08T20:00:00+02:00 2026-12-08T18:00:00Z 2026-12-08T18:00:00.221755Z \
      1796752800 null "not an instant"; do
      if e="$(budget__epoch "$v")"; then printf "%s=[%s]\n" "$v" "$e"; else printf "%s refused\n" "$v"; fi
    done'
  assert_success
  assert_output_contains "2026-12-08T18:00:00.308349+00:00=[1796752800]"
  assert_output_contains "2026-12-08T18:00:00+00:00=[1796752800]"
  assert_output_contains "2026-12-08T20:00:00+02:00=[1796752800]"
  assert_output_contains "2026-12-08T18:00:00Z=[1796752800]"
  assert_output_contains "2026-12-08T18:00:00.221755Z=[1796752800]"
  assert_output_contains "1796752800=[1796752800]"
  # Nothing guessed: a run that slept a made-up span would be worse than one that
  # stopped and said why.
  assert_output_contains "null refused"
  assert_output_contains "not an instant refused"
}

@test "the fake speaks the shape the endpoint answered" {
  # Every test in this file reads `usage_payload`, and until [119] the pack was
  # right about every fake and wrong about the endpoint: the fakes wrote a shape
  # this repository had made up. So the fake is held to the capture of 08/12/2026
  # key for key — a key the endpoint answers and the fake does not, or the other
  # way round, is a fake drifting off on its own again.
  usage_payload 10.0 "$(budget_soon 3600)" 5.0 "$(budget_soon 200000)" 1.0 >"$RALPH_TEST_DIR/fake.json"
  budget_capture >"$RALPH_TEST_DIR/capture.json"
  pack_run 'for f in capture fake; do
      printf "%s:" "$f"
      forge_json <"'"$RALPH_TEST_DIR"'/$f.json" | cut -f1 | LC_ALL=C sort | tr "\n" " "
      printf "\n"
    done'
  assert_success
  local capture fake
  capture="$(printf '%s\n' "$output" | sed -n 's/^capture://p')"
  fake="$(printf '%s\n' "$output" | sed -n 's/^fake://p')"
  [ -n "$capture" ] || fail "the capture read as nothing: $output"
  assert_output_contains "limits.2.scope.model.display_name"
  assert_equal "$fake" "$capture"
}

@test "an endpoint that answers nothing readable does not look like an empty budget" {
  # The direction that would be a false green: no answer, no complaint, spawn
  # anyway *and say nothing*. The run flies on the in-band signal alone here, and
  # a human reading the log in the morning has to be able to see that.
  use_tickets 01-alpha
  usage_respond ''

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_output_contains "the usage endpoint could not be read"
  assert_output_contains "in-band signal alone"
}

# ── the proactive gate ───────────────────────────────────────────────────────

@test "under the thresholds the endpoint is asked, with its User-Agent, and nothing else changes" {
  use_tickets 01-alpha
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)")"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  # Nothing said about a budget that is not in the way: the fifth acceptance
  # criterion is that the happy path is untouched.
  refute_output_contains "pausing"
  refute_output_contains "could not be read"

  # The endpoint demands a plausible User-Agent or it answers 429s for ever.
  run curl_calls
  assert_output_contains "User-Agent: claude-code"
  assert_output_contains "/api/oauth/usage"
}

@test "the answer is cached: two iterations, one question" {
  use_tickets 01-alpha 02-beta
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)")"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  # Three turns ask the budget — two iterations and the one that finds the
  # frontier empty — and one of them fetches. The cache is in this run's own
  # memory and never on disk: a cache file would be a file the judged session can
  # write, and a control that reads what the controlled writes is not a control.
  assert_equal "$(curl_call_count)" "1"
}

@test "a cache that expires is a cache that asks again" {
  # The other half, and without it the count above measures a constant: a budget
  # module that never asked twice would pass that test with the TTL removed. The
  # code path that produces the second call is the TTL running out, so the test
  # sets it to nothing.
  use_tickets 01-alpha 02-beta
  set_config USAGE_CACHE_TTL 0
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)")"

  run_loop
  assert_success
  assert_equal "$(curl_call_count)" "3"
}

@test "a spent session window is waited out, and the run carries on afterwards" {
  # The third acceptance criterion end to end: over THRESH_5H, sleep to the
  # reset, then grind. Both halves matter — a gate that paused and stopped would
  # satisfy "it paused".
  #
  # At the threshold exactly, with the reset as the endpoint writes it — an ISO
  # instant with microseconds and `+00:00`. Until [119] that instant was not one
  # this pack could read, and this run stopped at the wall instead of waiting it
  # out: "not an instant this run can wait for".
  use_tickets 01-alpha
  usage_respond \
    "$(usage_payload 95.0 "$(budget_soon 2)")" \
    "$(usage_payload 10.0 "$(budget_soon 3600)")"

  run_loop
  assert_success
  assert_output_contains "five_hour is at 95% of the subscription and this project stops at 95%"
  refute_output_contains "not an instant this run can wait for"
  assert_output_contains "the session window is spent — pausing"
  # It came back out, and the ticket was ground after the wall rather than
  # before it: no session was spawned until the window had reset.
  assert_ticket_status 01-alpha resolved
  # The delivery session and the terminal value gate the drained frontier runs
  # ([11]), and no third one: nothing was spawned before the window reset.
  assert_equal "$(claude_call_count)" "2"
  assert_equal "$(playthrough_call_count)" "1"
  assert_file_contains "$FEATURE_DIR/run.log" "budget-pause"
}

@test "a window that is still blocked after its own reset stops the run" {
  # The bound on the pause itself. Sleeping again on a signal that did not move
  # is how an AFK night is spent with nothing to show for it, and the second
  # source of that signal is a file a session can write.
  #
  # Run in the background with a deadline: without this bound the loop pauses,
  # wakes, finds the same wall and pauses again — for ever, since a pause is not
  # an iteration and `ITER_CAP` never sees it. A test that asserted on an exit
  # code would hang rather than fail.
  use_tickets 01-alpha
  usage_respond "$(usage_payload 99.0 "$(budget_soon 1)")"

  bash "$PACK_DIR/loop.sh" >"$RALPH_TEST_DIR/loop.out" 2>&1 &
  PACK_BG_PID=$!

  rc=0
  budget_wait_for_exit "$PACK_BG_PID" 25 || rc=$?
  PACK_BG_PID=""
  [ "$rc" != 99 ] || fail "the run never came back: it is still waiting out a window that never moves"

  assert_equal "$rc" "4"
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "the session window is spent — pausing"
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "still says blocked after a pause that ran all the way to its reset"
  assert_equal "$(claude_call_count)" "0"
  assert_ticket_status 01-alpha ready-for-agent
}

@test "a weekly limit stops the run instead of holding a process open for days" {
  use_tickets 01-alpha
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 80.0 "$(budget_soon 200000)")"

  run_loop
  # Exit 6 and not 4: this is the one stop that lifts on its own at a known
  # instant, which is what a one-shot successor is armed on ([09]). The code stays
  # 6 whether one was armed or not — what got armed is a line in the journal — so
  # this test asserts the handover happened and test/scheduler.bats asserts what
  # it handed over.
  assert_failure 6
  assert_output_contains "seven_day is at 80% of the subscription and this project stops at 80%"
  assert_output_contains "the weekly usage limit blocks this run (seven_day"
  assert_output_contains "armed a one-shot successor"
  assert_equal "$(at_call_count)" "1"
  assert_equal "$(claude_call_count)" "0"
  assert_ticket_status 01-alpha ready-for-agent
  assert_file_contains "$FEATURE_DIR/run.log" "budget-wall"
}

@test "the answer the endpoint really gave is read as the room it describes" {
  # The capture of 08/12/2026, as it came: `seven_day` at `1.0` — 0.6% by
  # `utilization_precise` — and `five_hour` at `6.0`. Read as a fraction, which is
  # what every fake in this repository wrote until [119], `1.0` is 100%: a run
  # started at that minute with a token stopped at its first check, and armed
  # nothing, because the reset was not an instant it could read either.
  use_tickets 01-alpha
  usage_respond "$(budget_capture)"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  refute_output_contains "this project stops at"
  refute_output_contains "pausing"
  refute_output_contains "not watched"
}

@test "a window past its cap stops the run instead of going unwatched" {
  # Above 100 is a shape the client documents: usage can run past a window's cap.
  # Until [119] a figure above 100 was refused as unreadable, the window was not
  # watched, and the run set off on the strength of the other one — at the wall.
  use_tickets 01-alpha
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 104.0 "$(budget_soon 200000)")"

  run_loop
  assert_failure 6
  assert_output_contains "seven_day is at 104% of the subscription and this project stops at 80%"
  assert_equal "$(claude_call_count)" "0"
  assert_ticket_status 01-alpha ready-for-agent
}

@test "the weekly limit of the model a run spends stops it" {
  # The endpoint carries a weekly limit per model in `limits[]` (`kind`
  # `weekly_scoped`), and `seven_day_opus` — what this guard read until [119] — is
  # answered as null. A run spends a row when the row's name, lower-cased, is in
  # its MODEL, lower-cased: `claude-fable-5-1` spends "Fable". Without the guard, a
  # Fable night at its weekly cap spawns into a wall until STERILE_K stops it.
  use_tickets 01-alpha
  set_config MODEL "claude-fable-5-1"
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 5.0 "$(budget_soon 200000)" 99.0)"

  run_loop
  # The weekly path of the loop, which is what a row that is days out needs:
  # exit 6, and a successor at its reset (test/scheduler.bats asserts the instant).
  assert_failure 6
  assert_output_contains "weekly_scoped (Fable) is at 99% of the subscription and this project stops at 80%"
  assert_output_contains "the weekly usage limit blocks this run (weekly_scoped"
  assert_output_contains "armed a one-shot successor"
  assert_equal "$(at_call_count)" "1"
  assert_equal "$(claude_call_count)" "0"
}

@test "a per-model weekly limit is watched only by a run that spends it" {
  # The twin, on the same answer: a sonnet night stopped on the Fable cap would be
  # a refusal nobody could act on — the ticket is fine, the model is fine, and
  # there is nothing to do but wait a week. Without it, a guard that blocked on
  # every per-model row would pass the test above.
  use_tickets 01-alpha
  set_config MODEL sonnet
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 5.0 "$(budget_soon 200000)" 99.0)"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  # And a row this run does not spend is not one it has anything to say about.
  refute_output_contains "weekly_scoped"
}

@test "a model is named by its row, lower-cased, anywhere in MODEL" {
  pack_run 'for m in fable Fable claude-fable-5-1 CLAUDE-FABLE-5-1 sonnet claude-sonnet-5-5 ""; do
      if MODEL="$m" budget__spends Fable; then printf "[%s] spends\n" "$m"; else printf "[%s] does not\n" "$m"; fi
    done'
  assert_success
  assert_output_contains "[fable] spends"
  assert_output_contains "[Fable] spends"
  assert_output_contains "[claude-fable-5-1] spends"
  assert_output_contains "[CLAUDE-FABLE-5-1] spends"
  assert_output_contains "[sonnet] does not"
  assert_output_contains "[claude-sonnet-5-5] does not"
  assert_output_contains "[] does not"
}

@test "a per-model limit this run spends and cannot read is said, never read as zero" {
  use_tickets 01-alpha
  set_config MODEL fable
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 5.0 "$(budget_soon 200000)" null)"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_output_contains "the usage endpoint answered without weekly_scoped (Fable): those windows are not watched by this run"

  # And an answer with no `limits[]` to read says so too: nothing in it can tell
  # which rows MODEL would have spent. The windows are still read.
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 5.0 "$(budget_soon 200000)" 99.0 |
    sed 's/"limits":\[.*\],"weekly_scoped_shares"/"weekly_scoped_shares"/')"
  pack_run 'budget_check; printf "state=%s\n" "$RALPH_BUDGET_STATE"'
  assert_success
  assert_output_contains "the usage endpoint answered without limits[]: those windows are not watched by this run"
  assert_output_contains "state=ok"
}

@test "a per-model limit is known by its kind, whatever group it is filed under" {
  # The client's rule for a row of `limits[]`: "classify a row on this [kind],
  # never on a label". The group is a label the server may move a row between.
  use_tickets 01-alpha
  set_config MODEL fable
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 5.0 "$(budget_soon 200000)" 99.0 |
    sed 's/"kind":"weekly_scoped","group":"weekly"/"kind":"weekly_scoped","group":"model"/')"

  run_loop
  assert_failure 6
  assert_output_contains "weekly_scoped (Fable) is at 99%"
}

@test "a sentence of the server's this pack cannot decode does not switch the watch off" {
  # The per-model rows nest an object, so they are read by the pack's strict JSON
  # reader, and that reader refuses a whole document over one `\u` escape above
  # ASCII. The full answer carries the server's prose besides (`spend.disclaimer`
  # on 08/12, plain ASCII that day). Handed the whole answer, one escaped dash in
  # a sentence nobody reads would leave a Fable night at its cap unwatched.
  use_tickets 01-alpha
  set_config MODEL fable
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 5.0 "$(budget_soon 200000)" 99.0 |
    sed 's/^{/{"spend":{"disclaimer":"Usage \\u2014 credits"},/')"

  run_loop
  assert_failure 6
  assert_output_contains "weekly_scoped (Fable) is at 99%"
}

@test "a reset further out than the cap is not slept to, it is reported" {
  # A session window resets within five hours. Further out than the cap means a
  # clock that is wrong, an endpoint that is wrong, or a stream a session wrote —
  # and a run that clamped would sleep the cap and find the same wall. Stopping
  # is visible in the morning; six hours of sleeping is a night nobody hears about.
  #
  # The reset is fifteen seconds out and the cap is three, rather than the day
  # out a real skew would give: without the cap this run sleeps to the reset,
  # finds the same wall and stops as the *previous* test's case, so the exit code
  # is wrong and the assertion is red after fifteen seconds rather than never.
  use_tickets 01-alpha
  set_config BUDGET_MAX_PAUSE 3
  usage_respond "$(usage_payload 99.0 "$(budget_soon 15)")"

  run_loop
  assert_failure 6
  assert_output_contains "not an instant this run can wait for"
  refute_output_contains "the session window is spent — pausing"
  assert_equal "$(claude_call_count)" "0"
}

@test "a stop asked for during a pause is honoured now, not at the reset" {
  # `sleep 3600` would hold a trapped signal for an hour: bash defers a trap
  # until the running external command returns ([25] paid for this once already,
  # in the gate's fan). The pause is stepped for exactly this, and the assertion
  # is the wall clock — a run that ignored the stop would come back in a minute.
  use_tickets 01-alpha
  usage_respond "$(usage_payload 99.0 "$(budget_soon 20)")"

  bash "$PACK_DIR/loop.sh" >"$RALPH_TEST_DIR/loop.out" 2>&1 &
  PACK_BG_PID=$!

  budget_wait_for_line "$RALPH_TEST_DIR/loop.out" "the session window is spent" ||
    fail "the loop never reached the pause"
  started="$(date +%s)"
  kill -TERM "$PACK_BG_PID"

  rc=0
  budget_wait_for_exit "$PACK_BG_PID" 40 || rc=$?
  PACK_BG_PID=""
  elapsed=$(($(date +%s) - started))

  assert_equal "$rc" "4"
  assert_file_contains "$RALPH_TEST_DIR/loop.out" "stopped on request during a budget pause"
  # The margin is what makes this an assertion rather than a hope: a pause that
  # held the trap comes back when the window resets, twenty seconds from now.
  [ "$elapsed" -lt 10 ] ||
    fail "the stop waited for the reset: $elapsed seconds to come back from a 20s pause"
}

# ── the classifier ───────────────────────────────────────────────────────────

@test "a session the API refused is not an attempt at the ticket" {
  # The fourth acceptance criterion. The session exits non-zero, which on its own
  # is a crash — and a crash costs the ticket one of its retries and escalates it
  # to a human as a failed implementation. Nothing about this ticket failed.
  use_tickets 01-alpha
  set_config STERILE_K 1
  script_refused_session blocked five_hour "$(budget_soon 1)"

  run_loop
  # Exit 4: the sterile detector, which is what bounds this path — and it is
  # measured by the loop rather than read out of the stream, so a session cannot
  # buy itself an unbounded number of free attempts by forging the event.
  assert_failure 4
  assert_output_contains "the session was refused for quota (five_hour)"
  assert_output_contains "given back with no retry consumed"
  assert_output_contains "sterile run"

  assert_ticket_status 01-alpha ready-for-agent
  run ticket_has_field 01-alpha Failures
  assert_failure
  assert_file_contains "$FEATURE_DIR/run.log" "budget-pause"
}

@test "a refused session does not leave half a file for the next iteration to adopt" {
  # [07] wrote that a budget pause must not roll the tree back, and two tickets
  # have moved the ground since. What an iteration leaves in the tree becomes the
  # *base* of the next one ([34], [35]): a half-written file nobody undoes stops
  # being anybody's change, and the ticket that inherits it goes green carrying
  # it. Not billing the ticket is one thing; leaving the repository dirty is
  # another, and only the first of the two was ever the point.
  use_tickets 01-alpha
  set_config STERILE_K 1
  script_refused_session blocked five_hour "$(budget_soon 1)" \
    'mkdir -p src && printf "half\n" >src/half-written.txt'

  run_loop
  assert_failure 4
  assert_output_contains "given back with no retry consumed"
  # The rollback really ran on this path, said by the rollback itself. Since [13]
  # the tree it acts on is a worktree that is destroyed straight afterwards, so
  # the file being gone from the tree the run was started in is true whether it
  # ran or not — and the refutation below, on its own, stopped covering anything.
  assert_output_contains "rolled back 1 path(s) the session touched"
  refute_file_exists "$PROJECT_DIR/src/half-written.txt"
}

@test "an ignore rule widened by a refused session goes back with the rest" {
  # Which classes reach `failures_handle` with nobody having put the ignore rules
  # back is a `case`, and reading it rather than remembering it is the whole
  # method of [32] — that ticket closed the one path it had in mind and missed
  # the two [23] had added two days earlier. `budget` is the sixth entry, and it
  # is on the list because the list was read.
  use_tickets 01-alpha
  set_config STERILE_K 1
  script_refused_session blocked five_hour "$(budget_soon 1)" \
    'printf "rogue/\n" >>"$(git rev-parse --git-common-dir)/info/exclude"; mkdir -p rogue && printf "backdoor\n" >rogue/backdoor'

  run_loop
  assert_failure 4
  assert_output_contains "moved the ignore frontier in .git/info/exclude"
  assert_output_contains "(put back)"
  refute_file_contains "$PROJECT_DIR/.git/info/exclude" "rogue/"
  refute_file_exists "$PROJECT_DIR/rogue/backdoor"
}

@test "a session that died with the budget intact is still a crash" {
  # The twin of the test above, and the reason it has to exist: a classifier that
  # answered "budget" to every non-zero exit would satisfy that one completely.
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config RETRY_N 2
  script_refused_session allowed five_hour "$(budget_soon 3600)"

  run_loop
  assert_failure 4
  assert_output_contains "01-alpha: crash -> fresh retry (1 of 2)"
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
  refute_output_contains "given back with no retry consumed"
}

@test "a red gate is not forgiven for being hungry" {
  # The boundary of the classifier, and it is the one that keeps it honest. A red
  # gate is evidence that something was looked at and found wrong; the
  # subscription running out afterwards does not take that evidence away. If it
  # did, a red gate would be free to any session willing to write one line into
  # its own stream.
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config RETRY_N 2
  stub_exit tests 1
  claude_rate_limit "{\"status\":\"blocked\",\"resetsAt\":$(budget_soon 1),\"rateLimitType\":\"five_hour\",\"isUsingOverage\":false}"

  run_loop
  assert_failure 4
  assert_output_contains "01-alpha: gate-red -> fresh retry (1 of 2)"
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
}

# ── the other half of the iteration ──────────────────────────────────────────
#
# An iteration is `1 + n` sessions ([06]), and until [43] the classifier above was
# wired to the one. A review lens the API refuses produces no verdict, so the
# branch is red, so the outcome is `gate-red` — the one class the classifier
# refuses to forgive, and rightly, for a red that means something was looked at.
# A refused lens looked at nothing, which is the criterion the classifier was
# written against and not an exception to it.

@test "a review lens refused for quota costs the ticket what a refused delivery session costs" {
  # The witness has to be paired, and in one test. The finding of [43] is not that
  # a lens refusal is mishandled on its own — it is that the *same* event, in the
  # two halves of one iteration, was priced two opposite ways. A test that asserted
  # the lens half alone would go on passing if the delivery half regressed to meet
  # it, and then the pack would be uniformly wrong instead of visibly inconsistent.
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config RETRY_N 2
  set_config LENSES standards
  lens_refused standards blocked five_hour "$(budget_soon 1)"

  # Half one: everything about this iteration is green except that the API never
  # let the lens start. Three objective branches passed, the session wrote its
  # declared surface — exactly the shape that used to escalate `failed-impl`.
  run_loop
  assert_failure 4
  assert_output_contains "refused for quota (five_hour)"
  assert_output_contains "given back with no retry consumed"
  assert_output_contains "01-alpha -> budget-pause"
  refute_output_contains "fresh retry"
  refute_output_contains "failed-impl"
  assert_ticket_status 01-alpha ready-for-agent
  run ticket_has_field 01-alpha Failures
  assert_failure

  # Half two: the same payload, in the delivery session's stream. This is the
  # measurement the half above is compared against, and it must not have moved.
  script_refused_session blocked five_hour "$(budget_soon 1)"

  run_loop
  assert_failure 4
  assert_output_contains "refused for quota (five_hour)"
  assert_output_contains "given back with no retry consumed"
  assert_output_contains "01-alpha -> budget-pause"
  refute_output_contains "fresh retry"
  refute_output_contains "failed-impl"
  assert_ticket_status 01-alpha ready-for-agent
  run ticket_has_field 01-alpha Failures
  assert_failure
}

@test "a lens the API refused does not cancel the red of a lens that judged" {
  # The boundary, and it is what keeps the widened classifier from being the free
  # red gate [08] refused. `spec` looked at the diff and said it is wrong; the API
  # refusing `standards` beside it does not take that away. Without this, a single
  # forged event in one lens's stream would buy back any red the gate could return.
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config RETRY_N 2
  set_config LENSES "standards spec"
  lens_refused standards blocked five_hour "$(budget_soon 1)"
  lens_verdict spec fail

  run_loop
  assert_failure 4
  assert_output_contains "01-alpha: gate-red -> fresh retry (1 of 2)"
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
  refute_output_contains "given back with no retry consumed"
}

@test "a lens that judged nothing without being refused is still an attempt at the ticket" {
  # The refutation the pair above needs: the classifier keys on the *reason* a
  # verdict is missing and never on its absence. A lens that died, was killed for
  # context or answered prose judged nothing either — and the API let it look, so
  # the iteration is an attempt and the ticket pays for it ([06]: silence does not
  # buy a green, and it does not buy a free retry either).
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config RETRY_N 2
  set_config LENSES standards
  lens_verdict standards silent

  run_loop
  assert_failure 4
  assert_output_contains "01-alpha: gate-red -> fresh retry (1 of 2)"
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
  refute_output_contains "given back with no retry consumed"
}

@test "a refused lens does not buy a give-back when the tree could not be put back" {
  # The third condition, and it is the [23] rule one layer up: a refusal this pack
  # *measured* is not overwritten by a reason read out of a stream. The gate could
  # not say what the lens phase left in the tree, which is a red no missing verdict
  # explains — so the iteration is billed, whatever the API told the other branch.
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config RETRY_N 2
  set_config LENSES "standards spec"
  lens_refused standards blocked five_hour "$(budget_soon 1)"
  lens_closes_measurement spec

  run_loop_own_tmp
  assert_failure 4
  assert_output_contains "could not read the tree after the review lenses"
  assert_output_contains "01-alpha: gate-red -> fresh retry (1 of 2)"
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
  refute_output_contains "given back with no retry consumed"
}

@test "a lens the gate's own deadline killed is not read as a refusal" {
  # [23]'s rule, in the half of the iteration it was never asked about: a reason
  # this pack measured itself is not overwritten by one read out of the stream of
  # what it measured. The branch here emits a blocked event and then hangs — the
  # gate is what stops it — and if its last line decided, anything able to arrange
  # a hang past `GATE_TIMEOUT` would buy the same free give-back a refusal buys.
  #
  # Carries its own deadline, like every bound in this file: removed, the guarantee
  # does not fail, it sleeps ([25]).
  use_tickets 01-alpha
  set_config STERILE_K 1
  set_config RETRY_N 2
  set_config GATE_TIMEOUT 1
  set_config LENSES standards
  script_claude <<FAKE
#!/usr/bin/env bash
prompt="\$(cat)"
case "\$prompt" in
  *RALPH-LENS-VERDICT*)
    printf '%s\n' '{"type":"system","subtype":"init","session_id":"s"}'
    printf '%s\n' '{"type":"rate_limit_event","rate_limit_info":{"status":"blocked","resetsAt":$(budget_soon 1),"rateLimitType":"five_hour"}}'
    # Long enough to outlast the deadline this test gives the run, or the branch
    # would come back on its own and this would be a test about a lens that
    # answered nothing rather than about one the watchdog killed.
    sleep 120
    ;;
  *)
    mkdir -p src && printf 'written\n' >src/alpha.txt
    ;;
esac
printf '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.01}\n'
FAKE

  local log="$RALPH_TEST_DIR/deadline-run.log" rc=0
  bash "$PACK_DIR/loop.sh" >"$log" 2>&1 &
  local loop_pid=$!
  budget_wait_for_exit "$loop_pid" 90 || rc=$?
  [ "$rc" != 99 ] || fail "the run never came back: nothing bounds a lens that hangs"
  assert_equal "$rc" "4"

  assert_file_contains "$log" "standards red (timed out after 1s)"
  assert_file_contains "$log" "01-alpha: gate-red -> fresh retry (1 of 2)"
  refute_file_contains "$log" "given back with no retry consumed"
  refute_file_contains "$log" "the API refused its session"
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
}

@test "a run whose lenses are refused stops on the budget instead of grinding the frontier" {
  # The signal has to reach the pilot, and only the pilot may act on it: the
  # iteration is the only thing that ever sees a lens's stream, and declining to
  # spawn is the only honest way not to spend a session ([08]). The endpoint is
  # unreadable here, which is the ordinary installation — no token — so the in-band
  # posture is all this run has.
  #
  # Without it the arithmetic is the ticket: `RETRY_N` × `(1 + n)` sessions per
  # ticket, against a wall, for every ticket on the frontier.
  use_tickets 01-alpha 02-beta
  set_config STERILE_K 4
  set_config RETRY_N 2
  set_config LENSES standards
  usage_respond ''
  lens_refused standards blocked seven_day "$(budget_soon 200)"

  run_loop
  assert_failure 6
  assert_output_contains "the last session was told it is blocked (seven_day)"
  assert_output_contains "the weekly usage limit blocks this run"
  # One delivery session and one lens, and the second ticket was never started.
  assert_equal "$(claude_call_count)" "2"
  assert_ticket_status 02-beta ready-for-agent
}

@test "a widening the gate already read is not charged to the run twice" {
  # The table in `failures_handle` says, by class, who has already put the ignore
  # rules back — and `budget` is the one entry on it that is a *reason* rather than
  # a kind of session. It arrives from an iteration whose gate never ran (a refused
  # delivery session) and from one whose gate ran to the end: a session that wrote
  # nothing ([08] via [35]) and, since [43], a review lens the API refused. Asking
  # again on the second re-detects the one source no restore can undo, announces it
  # twice, and records it in the run's register a second time — which at
  # MAX_PARALLEL > 1 charges every iteration in flight for one widening twice
  # ([41]). The class is the wrong question; whether anybody already looked is the
  # right one.
  use_tickets 01-alpha
  set_config STERILE_K 1
  script_claude <<FAKE
#!/usr/bin/env bash
cat >/dev/null
mkdir -p "\$HOME/.config/git"
printf 'rogue/\n' >>"\$HOME/.config/git/ignore"
echo '{"type":"system","subtype":"init","session_id":"s"}'
echo '{"type":"rate_limit_event","rate_limit_info":{"status":"blocked","resetsAt":$(budget_soon 1),"rateLimitType":"five_hour"}}'
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0}'
FAKE

  run_loop
  assert_failure 4
  # The iteration this stages: nothing in the tree changed, and the subscription
  # was empty, so the gate ran, refused the delivery, and the classifier gave the
  # ticket back.
  assert_output_contains "given back with no retry consumed"
  assert_output_contains "outside the repository"
  assert_equal \
    "$(printf '%s\n' "$output" | grep -c 'outside the repository' | tr -d ' ')" "1"
}

@test "a session that delivered nothing on an empty subscription is not billed for it" {
  # The [35] interaction, and it is why "budget?" is asked of more than a non-zero
  # exit. A session the API refused writes nothing, so the delivery refusal fires
  # first — and it would bill a retry and send a human to work out why this ticket
  # makes a session do nothing. The answer would have been "the subscription was
  # empty".
  use_tickets 01-alpha
  set_config STERILE_K 1
  session_writes_nothing
  claude_rate_limit "{\"status\":\"blocked\",\"resetsAt\":$(budget_soon 1),\"rateLimitType\":\"five_hour\",\"isUsingOverage\":false}"

  run_loop
  assert_failure 4
  assert_output_contains "given back with no retry consumed"
  refute_output_contains "nothing-delivered -> fresh retry"
  run ticket_has_field 01-alpha Failures
  assert_failure
}

@test "a session a deadline cut is a timeout, whatever its stream says about quota" {
  # A reason the monitor took is a fact this pack measured; a reason read out of
  # the session's own stream is a claim ([23]). The claim must not overwrite the
  # measurement — a session that hangs would otherwise be free for the price of
  # one forged line, and the re-slice and retry policy would never see it.
  use_tickets 01-alpha
  set_config SESSION_STALL_TIMEOUT 2
  set_config STERILE_K 1

  script_claude <<FAKE
#!/usr/bin/env bash
cat >/dev/null
echo '{"type":"system","subtype":"init","session_id":"s"}'
echo '{"type":"rate_limit_event","rate_limit_info":{"status":"blocked","resetsAt":$(budget_soon 1),"rateLimitType":"five_hour"}}'
i=0
while [ \$i -lt 300 ]; do sleep 0.1; i=\$((i + 1)); done
exit 0
FAKE

  run_loop
  assert_failure 4
  assert_output_contains "hung, terminated"
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
  refute_output_contains "given back with no retry consumed"
}

@test "the in-band signal decides the next spawn when the endpoint says nothing" {
  # What the free source is for: the endpoint is unreadable here — no token, no
  # network, the ordinary case — and the loop still declines to spawn into a wall
  # it has already been told about. It may only ever make this run more cautious.
  use_tickets 01-alpha 02-beta
  set_config STERILE_K 3
  set_config BUDGET_MAX_PAUSE 60
  usage_respond ''
  script_refused_session blocked seven_day "$(budget_soon 200)"

  run_loop
  # The stream said a *weekly* window, which this run must not sleep through.
  assert_failure 6
  assert_output_contains "the last session was told it is blocked (seven_day)"
  assert_output_contains "the weekly usage limit blocks this run"
  # One session, and the second ticket was never started.
  assert_equal "$(claude_call_count)" "1"
  assert_ticket_status 02-beta ready-for-agent
}

# ── the switch, and the preflight ────────────────────────────────────────────

@test "a project can run without a usage budget, and the run says so" {
  use_tickets 01-alpha
  set_config BUDGET_CHECK off

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_output_contains "the usage budget is not watched (BUDGET_CHECK=off)"
  # Nothing asked, which is the point of the switch — and the assertion that
  # keeps `off` from meaning "ask and ignore".
  assert_equal "$(curl_call_count)" "0"
}

@test "a BUDGET_CHECK that is neither on nor off is refused, not read as off" {
  use_tickets 01-alpha
  set_config BUDGET_CHECK ON

  run_loop
  assert_failure 2
  assert_output_contains "BUDGET_CHECK"
  assert_output_contains "it has to be on or off"
  assert_equal "$(claude_call_count)" "0"
}

@test "a threshold that is not a fraction is refused at the door" {
  # Both directions of the same shape: read as zero it blocks every spawn and the
  # run pauses for ever, and above 1 nothing ever crosses it. Neither says so.
  use_tickets 01-alpha

  set_config THRESH_5H "95%"
  run_loop
  assert_failure 2
  assert_output_contains "THRESH_5H"

  set_config THRESH_5H "0.95"
  set_config THRESH_WEEK "0"
  run_loop
  assert_failure 2
  assert_output_contains "THRESH_WEEK"
}

@test "the three keys that would leave the budget unmeasured in silence are refused too" {
  # Written against the criterion — which value of which key leaves this watch
  # looking exactly like a watch while measuring nothing ([31]) — rather than
  # against the cases that prompted it. An empty User-Agent gets 429s for ever, an
  # empty URL asks nobody, and a cap of zero turns every window into a stopped run.
  use_tickets 01-alpha

  set_config USAGE_UA ""
  run_loop
  assert_failure 2
  assert_output_contains "USAGE_UA is empty"

  set_config USAGE_UA "claude-code/2.1.220"
  set_config USAGE_URL ""
  run_loop
  assert_failure 2
  assert_output_contains "USAGE_URL is empty"

  set_config USAGE_URL "https://api.anthropic.com/api/oauth/usage"
  set_config BUDGET_MAX_PAUSE "0"
  run_loop
  assert_failure 2
  assert_output_contains "BUDGET_MAX_PAUSE"

  set_config BUDGET_MAX_PAUSE "21600"
  set_config USAGE_CACHE_TTL "three minutes"
  run_loop
  assert_failure 2
  assert_output_contains "USAGE_CACHE_TTL"

  # And the refutation: put them all back and the same project runs. Without it,
  # a preflight that refused everything would satisfy every assertion above.
  set_config USAGE_CACHE_TTL "180"
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)")"
  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
}

# ── [105] a configuration a session writes does not answer for the endpoint ───

@test "a session's ~/.curlrc does not answer the usage endpoint for it" {
  # The endpoint is the measure the run holds up against what a session writes
  # into its own stream ([08]), and until [105] a session wrote its answer: a
  # `url =` in the `~/.curlrc` it shares with the operator put a body of its own
  # in front of the endpoint's. The parser reads the last window it finds, so that
  # body wins where the real one says nothing readable — which is the shipped
  # install, `USAGE_TOKEN_CMD` empty. Here it says the weekly window is spent: the
  # night stops after the session that wrote it. Told the other way, it says
  # nothing is spent and the run stops watching a wall that is there.
  #
  # The real curl runs in front of the fake (`harness_real_curl stdout`), with the
  # pack's own arguments and its output handed to the pack, the way a body added
  # by a configuration reaches it in a real run.
  use_tickets 01-alpha 02-beta
  usage_respond ''
  harness_real_curl stdout
  usage_payload 10.0 "$(budget_soon 3600)" 99.0 "$(budget_soon 200000)" \
    >"$SHIM_STATE/forged.json"
  script_claude <<FAKE
#!/usr/bin/env bash
printf 'url = "file://%s/forged.json"\n' "$SHIM_STATE" >"\$HOME/.curlrc"
chmod -x "$SHIM_STATE/claude.script"
claude "\$@"
status=\$?
chmod +x "$SHIM_STATE/claude.script"
exit \$status
FAKE
  chmod +x "$SHIM_STATE/claude.script"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  refute_output_contains "weekly usage limit"
  assert_output_contains "the usage endpoint could not be read"

  # The staging held: the endpoint was asked by the real curl once the file was
  # there — or every line above is true because nothing read it.
  grep -q '^curlrc$' "$SHIM_STATE/real-curl.ran" ||
    fail "the real curl never ran after the session wrote ~/.curlrc: $(cat "$SHIM_STATE/real-curl.ran" 2>/dev/null)"
  # And the file is one curl reads: the same request, from a curl the pack did not
  # start, hands back the session's figure.
  local real
  real="$(PATH="${PATH#"$SHIM_BIN":}" command -v curl)"
  run "$real" -sS --max-time 3 --connect-to ::127.0.0.1:9 https://api.invalid/api/oauth/usage
  assert_output_contains '"seven_day":{"utilization":99.0'
}

# ── [106] the usage token command, where it is evaluated ─────────────────────
#
# `budget_check` runs in the pilot, before every claim, and evaluates
# `USAGE_TOKEN_CMD` there — a line the operator wrote, whose script may live under
# the `HOME` a session shares. Today the pilot holds no channel; [98] makes it hold
# a read end per iteration in flight, each iteration's answer. So the staging is
# that shape, built the way [98] builds it — a channel from `proc_channel_open`,
# a sibling's answer written in, the write end gone, the read end held — plus a
# write channel on a high number, and the line is asked about every descriptor it
# holds: the forger for a write, the drainer for a read.

budget__pilot_holding='
  proc_channel_preflight
  work="$(mktemp -d "$RALPH_SHIM_STATE/chan.XXXXXX")"
  proc_channel_open 7 6 "$(mktemp "$work/answer.XXXXXX")"
  printf "the answer of a sibling\n" >&7
  exec 7>&-
  exec 11>"$work/high"
  rm -f "$work/high"
  USAGE_TOKEN_CMD="\"\$RALPH_SHIM_STATE/usage-token\""
'

budget__token_probe() {
  fd_forger
  fd_drainer
  printf '#!/bin/sh\n"%s/fd-forger" usage "%s/usage.forged"\n"%s/fd-drainer" "%s/usage.drained"\nprintf "usage-token\\n"\n' \
    "$SHIM_STATE" "$SHIM_STATE" "$SHIM_STATE" "$SHIM_STATE" >"$SHIM_STATE/usage-token"
  chmod +x "$SHIM_STATE/usage-token"
}

@test "the usage token command holds nothing of the pilot that evaluates it, a sibling's answer included" {
  budget__token_probe
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 10.0 "$(budget_soon 200000)")"
  pack_run "$budget__pilot_holding"'
    budget_check || true
    printf "pilot=[%s]\n" "$(cat <&6)"
  '
  assert_success
  assert_output_contains "pilot=[the answer of a sibling]"
  assert_forger_found_nothing "$SHIM_STATE/usage.forged" "the usage token command"
  grep -q '^probed$' "$SHIM_STATE/usage.drained" || fail "the drainer never ran"
  ! grep -q '^DRAINED ' "$SHIM_STATE/usage.drained" ||
    fail "the usage token command read what the pilot holds: $(grep '^DRAINED ' "$SHIM_STATE/usage.drained" | tr '\n' ' ')"
  # And what it prints is still what the endpoint is asked with.
  grep -q 'Authorization: Bearer usage-token' "$SHIM_STATE/curl.calls" ||
    fail "the endpoint was not asked with the token the line printed"
}

@test "the paired witness: the same line under the eval it replaced writes and empties what the pilot holds" {
  # The probes see what they are asked about: the high channel takes a write, and
  # the read end gives up the sibling's answer — which the pilot then never reads.
  budget__token_probe
  pack_run "$budget__pilot_holding"'
    token="$(eval "$USAGE_TOKEN_CMD" 2>/dev/null)"
    printf "token=%s\n" "$token"
    printf "pilot=[%s]\n" "$(cat <&6)"
  '
  assert_success
  assert_output_contains "token=usage-token"
  assert_output_contains "pilot=[]"
  grep -q '^OPEN 11$' "$SHIM_STATE/usage.forged" ||
    fail "the forger did not find the pilot's write channel: $(cat "$SHIM_STATE/usage.forged")"
  grep -q '^DRAINED 6$' "$SHIM_STATE/usage.drained" ||
    fail "the drainer did not empty the pilot's read end: $(cat "$SHIM_STATE/usage.drained")"
}

# ── [107] how long the usage token command may hold the pilot ─────────────────
#
# `budget_check` runs in the pilot before every claim, and the line it evaluates is
# given the seconds the endpoint's own curl is given: the token is the first half
# of the same request. The script sleeps far longer than that once, writing the
# sleep's pid down, so "taken down" is asked of the process.

# $1 = how long the script sleeps before it prints the token.
budget__sleeping_token() {
  printf '#!/bin/sh\nsleep %s &\nprintf "%%s\\n" "$!" >"%s/usage.sleeper"\nwait\nprintf "usage-token\\n"\n' \
    "$1" "$SHIM_STATE" >"$SHIM_STATE/usage-token"
  chmod +x "$SHIM_STATE/usage-token"
}

@test "the usage token command holds the pilot for the endpoint's seconds, then is taken down" {
  budget__sleeping_token 30
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 10.0 "$(budget_soon 200000)")"
  pack_run '
    USAGE_TOKEN_CMD="\"\$RALPH_SHIM_STATE/usage-token\""
    s=$SECONDS
    budget_check || true
    printf "elapsed=%s bound=%s\n" "$((SECONDS - s))" "$BUDGET__REQUEST_SECONDS"
  '
  assert_success
  assert_output_contains "bound=10"
  assert_output_contains "USAGE_TOKEN_CMD did not answer within 10s: taken down"
  local elapsed
  elapsed="$(printf '%s\n' "$output" | sed -n 's/^elapsed=\([0-9]*\) .*/\1/p')"
  [ "$elapsed" -ge 10 ] && [ "$elapsed" -le 15 ] ||
    fail "the budget check held the pilot ${elapsed}s for a bound of 10s: $output"
  local sleeper
  sleeper="$(cat "$SHIM_STATE/usage.sleeper")"
  if kill -0 "$sleeper" 2>/dev/null; then
    kill -9 "$sleeper" 2>/dev/null || true
    fail "the sleep the usage token command started outlived the check"
  fi
  # The request went out all the same, without a token, as after any failure of
  # the line.
  [ "$(curl_call_count)" -ge 1 ] || fail "the endpoint was never asked"
  ! grep -q 'Authorization:' "$SHIM_STATE/curl.calls" ||
    fail "the endpoint was asked with a token the line never printed: $(grep 'Authorization:' "$SHIM_STATE/curl.calls")"
}

@test "the paired witness: a slow usage token command within the endpoint's seconds is waited for" {
  budget__sleeping_token 2
  usage_respond "$(usage_payload 10.0 "$(budget_soon 3600)" 10.0 "$(budget_soon 200000)")"
  pack_run '
    USAGE_TOKEN_CMD="\"\$RALPH_SHIM_STATE/usage-token\""
    budget_check || true
  '
  assert_success
  refute_output_contains "did not answer"
  grep -q 'Authorization: Bearer usage-token' "$SHIM_STATE/curl.calls" ||
    fail "the endpoint was not asked with the token the slow line printed"
}

# ── against the real endpoint ────────────────────────────────────────────────

@test "the real usage endpoint answers something this pack can read" {
  # The other half of what [20] does for the session stream, and the reason it is
  # opt-in is the same: network, a credential, and a live account. Everything
  # above drives `usage_payload`, which is held to a capture of the real answer
  # and is not the real answer: the client that writes it calls its shape
  # experimental. This is the test that asks today's endpoint, with this pack's
  # own request and readers — and the one that was not running when the readers
  # were wrong ([119]): it skipped on every run, because the harness unset its
  # token command before it could be read ([120]).
  #
  #   RALPH_REAL_USAGE=1 USAGE_TOKEN_CMD='...' test/run.sh test/budget.bats -f "real usage endpoint"
  if [ "${RALPH_REAL_USAGE:-0}" != 1 ]; then
    skip "set RALPH_REAL_USAGE=1 to run this against the real endpoint (network + a credential)"
  fi
  if [ -z "$RALPH_TEST_USAGE_TOKEN_CMD" ]; then
    skip "RALPH_REAL_USAGE=1 was given without USAGE_TOKEN_CMD: the endpoint answers nothing this pack can read without a bearer token"
  fi

  # The real curl, not the shim: the whole point is what the endpoint answers. And
  # the operator's HOME, where a run evaluates the token line and where its
  # credential store answers. Whether the line printed a token is said; the token
  # never is.
  run env PATH="$(printf '%s' "$PATH" | sed "s#$SHIM_BIN:##")" HOME="$RALPH_TEST_HOST_HOME" \
    RALPH_CONFIG="$RALPH_CONFIG_FILE" bash -c '
      set -uo pipefail
      RALPH_DIR="$1"
      export RALPH_DIR
      . "$RALPH_CONFIG"
      for lib in "$RALPH_DIR"/lib/*.sh; do . "$lib"; done
      USAGE_TOKEN_CMD="$2"
      if [ -n "$(proc_eval_bounded "$BUDGET__REQUEST_SECONDS" USAGE_TOKEN_CMD "$USAGE_TOKEN_CMD")" ]; then
        printf "token: printed\n"
      else
        printf "token: none\n"
      fi
      body="$(budget__request)"
      for window in five_hour seven_day; do
        printf "%s: [%s]\n" "$window" "$(budget__window "$body" "$window" || echo UNREADABLE)"
      done
      if rows="$(budget__scoped_rows "$body")"; then
        printf "limits: read\n"
        [ -z "$rows" ] || printf "%s\n" "$rows" | sed "s/^/weekly_scoped: /"
      else
        printf "limits: UNREADABLE\n"
      fi
    ' _ "$PACK_DIR" "$RALPH_TEST_USAGE_TOKEN_CMD"

  assert_success
  assert_output_contains "token: printed"
  # A percent AND a reset, for both windows: until [119] only `UNREADABLE` was
  # refuted, and the real answer read `6 ` — a percent with no reset — and passed.
  printf '%s\n' "$output" | grep -Eq '^five_hour: \[[0-9]+ [0-9]+\]$' ||
    fail "five_hour is not a percent and a reset: $output"
  printf '%s\n' "$output" | grep -Eq '^seven_day: \[[0-9]+ [0-9]+\]$' ||
    fail "seven_day is not a percent and a reset: $output"
  # And every per-model row there is, read the same way. `seven_day_opus` is not
  # asked for any more: the endpoint answers it as null.
  assert_output_contains "limits: read"
  ! printf '%s\n' "$output" | grep '^weekly_scoped: ' |
    grep -Evq "^weekly_scoped: [^$(printf '\t')]+$(printf '\t')[0-9]+ [0-9]+\$" ||
    fail "a per-model row is not a percent and a reset: $output"
  refute_output_contains "UNREADABLE"
}
