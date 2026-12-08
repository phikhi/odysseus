#!/usr/bin/env bats
#
# The one-shot successor ([09]).
#
# A weekly window resets days out, so the run stops (`exit 6`) and arms something
# that will start a *fresh* run at the reset. Four things every test here has to
# keep honest, and each of them is a way this feature turns into a lie:
#
#   - **arming is not running.** `at` answers for its queue and not for the job,
#     and macOS ships `atrun` disabled. A test that asserted "a successor was
#     armed" and nothing else would be asserting the thing the pack cannot
#     promise; what is asserted is the submission, its instant, and the sentence
#     that says what the mechanism cannot vouch for.
#   - **the instant is the reset, never an arithmetic +7 days**, and never one
#     nothing measured. `exit 6` has two causes and only one of them carries an
#     instant ([08]).
#   - **a successor inherits nothing.** That is the decision this ticket owed
#     [14], [15] and [46], and the assertion for it is on the queued command
#     line: anything not on it is something a successor does not get.
#   - **two successors are two runs racing for one tree lock.** The marker is the
#     fence, the lock is the net, and the net is tested by running the queued
#     command against a held lock.
#   - **the queued line is read in a repository a session wrote in all night**
#     ([53]). Its log path and its tracker are two things a session reaches, and
#     the three defects that came of it are invisible to any assertion on the
#     *text* of the line — the tests for them execute it, the way the test for
#     the run lock already did.
#
# The platform half is tested as a pure function on both names rather than on
# whichever machine runs the suite: the ordering *is* the guarantee, and a
# guarantee tested on one of the two platforms is tested on half of them.

load helpers/harness
load helpers/assert

setup() {
  harness_setup
}

teardown() {
  harness_teardown
}

# An instant N seconds from now, as an epoch.
sched_soon() {
  printf '%s\n' "$(($(date +%s) + ${1:-2}))"
}

# The stamp `at -t` is given for an epoch, computed the way the pack computes it:
# rounded up to the whole minute, in local time. Spelled out here rather than
# asked of the pack — a test that reused `scheduler__stamp` could not catch it
# rounding *down*, which is the one direction that wakes a run into the same wall.
sched_at_stamp() {
  local up=$((($1 + 59) / 60 * 60))
  date -r "$up" +%Y%m%d%H%M 2>/dev/null && return 0
  date -d "@$up" +%Y%m%d%H%M 2>/dev/null && return 0
  return 1
}

# A usage payload whose weekly window is at the shipped threshold (80%), in the
# endpoint's shape ([119]): the reset an ISO instant with microseconds and
# `+00:00`, which until then was not one this pack could read — a real weekly
# wall armed nothing.
sched_weekly_wall() {
  usage_payload 10.0 "$(sched_soon 3600)" 80.0 "$1"
}

# And one with room in every window, for a run that has to reach its second
# decision before the wall goes up.
sched_all_clear() {
  local reset
  reset="$(sched_soon 3600)"
  usage_payload 10.0 "$reset" 5.0 "$reset"
}

# The command line the successor would run, out of what the shim recorded.
sched_queued_command() {
  at_calls | sed -n 's/^command: //p'
}

# Where the singleton marker lives. Spelled out rather than asked of the pack,
# for the reason `tree_lock_dir` is: a test that asked would not catch the marker
# moving into the tree, where a session writes.
sched_marker() {
  printf '%s/.git/ralph.successor' "$PROJECT_DIR"
}

# And the log a successor falls back to when the one it was queued with is not a
# file it can write ([53]) — beside the marker, out of reach of a `git add -A`, a
# `git clean` and an `rm -rf .scratch`.
sched_fallback_log() {
  printf '%s.log' "$(sched_marker)"
}

# A config whose `FEATURE` comes from the environment and from nowhere else,
# which is the only way to ask what the queued line carries.
#
# The pin the harness writes into the config has to come *out* of it: a
# `FEATURE="${FEATURE:-}"` appended after the pin reads the shell variable the pin
# has just set, and stages nothing at all.
sched_feature_from_the_environment_only() {
  local cfg="$RALPH_CONFIG_FILE" stripped="$RALPH_TEST_DIR/config.no-feature"
  grep -v '^FEATURE=' "$cfg" >"$stripped"
  printf 'FEATURE="${FEATURE:-}"\n' >>"$stripped"
  mv "$stripped" "$cfg"
  git -C "$PROJECT_DIR" add -A
  git -C "$PROJECT_DIR" commit -q -m "test: FEATURE from the environment only"
}

# Arm one successor on a weekly wall and leave the queued command line in
# `$sched_cmd`, ready to be executed the way the queue would execute it — with
# the marker of the run that armed it removed, so the successor is not refused by
# its own fence.
#
# A function and not a `run`, because the caller needs the line: `run` would
# overwrite `$output` before the caller could read it.
sched_arm_one() {
  use_tickets 01-alpha
  set_config USAGE_CACHE_TTL 0
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"
  run_loop
  assert_failure 6
  assert_equal "$(at_call_count)" "1"
  rm -f "$(sched_marker)"
  sched_cmd="$(sched_queued_command)"
}

# ── the chain, ordered by reboot survival ────────────────────────────────────

@test "the chain tries the queue that survives a reboot before the timer that does not" {
  # A weekly reset is days out, so the wait can cross a restart. `at` spools to
  # disk; a transient systemd-run timer lives in /run, which is tmpfs. The order
  # is the guarantee — reversed, the feature still "works" every night nobody
  # reboots, which is the shape of a bug nobody finds.
  pack_run 'scheduler_candidates Linux'
  assert_success
  assert_equal "$output" "at
systemd-run"
}

@test "macOS has no systemd, and the chain is one long there" {
  pack_run 'scheduler_candidates Darwin'
  assert_success
  assert_equal "$output" "at"
}

@test "the cloud schedule skill is in no chain, on either platform" {
  # It is a routine on Anthropic infrastructure: claude.ai login rather than an
  # API key, refused when telemetry is off, and no access to this repository.
  # Neither platform may reach it by falling through.
  pack_run 'scheduler_candidates Linux; scheduler_candidates Darwin'
  assert_success
  refute_output_contains "schedule"
  refute_output_contains "routines"
}

@test "asking for the cloud skill by name is refused with the reason, not read as none" {
  use_tickets 01-alpha
  set_config SCHEDULER schedule

  run_loop
  assert_failure 2
  assert_output_contains "needs a claude.ai login rather than an API key"
  assert_equal "$(claude_call_count)" "0"
}

@test "a mechanism this machine does not have is not in the chain" {
  # The candidate list is what the platform *could* use; the chain is what this
  # box has. Probed by taking `at` away rather than by counting on some machine
  # not having systemd — the suite runs on both platforms.
  pack_run 'scheduler_chain Darwin'
  assert_success
  assert_equal "$output" "at"

  pack_run '(PATH=/nonexistent; scheduler_chain Darwin); printf "(end)\n"'
  assert_success
  assert_equal "$output" "(end)"
}

@test "naming one mechanism uses that one or nothing, never the next one down" {
  # A project that asked for `at` and silently got a transient timer has been told
  # the wrong thing about whether its night survives a reboot.
  set_config SCHEDULER systemd-run
  pack_run 'scheduler_candidates Linux'
  assert_success
  assert_equal "$output" "systemd-run"
}

@test "SCHEDULER=none is a declaration and empties the chain" {
  set_config SCHEDULER none
  pack_run 'scheduler_candidates Linux; printf "(end)\n"'
  assert_success
  assert_equal "$output" "(end)"
}

# ── the instant ──────────────────────────────────────────────────────────────

@test "a weekly wall arms exactly one successor, at the reset rounded up to the minute" {
  # The reset is deliberately 30 s past a whole minute. `at` takes whole minutes,
  # so rounding down and rounding up differ here on every run of this test — with
  # a reset taken straight off the clock they would agree one time in sixty, and
  # the mutation that rounds down would report `ok` fifty-nine times and lie once.
  # Rounding down is the one direction that wakes a run *before* the wall lifts.
  use_tickets 01-alpha
  reset="$(((($(date +%s) + 200000) / 60) * 60 + 30))"
  usage_respond "$(sched_weekly_wall "$reset")"

  run_loop
  assert_failure 6
  assert_output_contains "seven_day is at 80% of the subscription"
  assert_output_contains "armed a one-shot successor with at"
  assert_equal "$(at_call_count)" "1"

  calls="$(at_calls)"
  printf '%s' "$calls" | grep -q "argv: -t $(sched_at_stamp "$reset")" ||
    fail "the successor was not queued at the reset: $calls"
  assert_ticket_status 01-alpha ready-for-agent
  assert_file_contains "$FEATURE_DIR/run.log" "successor-armed"
}

@test "a per-model weekly wall arms its successor at that row's reset, not at the week's" {
  # The row of `limits[]` that stops a Fable night ([119]) is priced as a weekly
  # window — that is what its kind says — and it resets on an instant of its own.
  # Armed at `seven_day`'s, the successor would wake a day early into the same
  # wall; a name the ceilings did not know would arm nothing at all.
  use_tickets 01-alpha
  set_config MODEL fable
  week="$(((($(date +%s) + 100000) / 60) * 60 + 30))"
  reset="$(((($(date +%s) + 200000) / 60) * 60 + 30))"
  usage_respond "$(usage_payload 10.0 "$(sched_soon 3600)" 5.0 "$week" 99.0 "$reset")"

  run_loop
  assert_failure 6
  assert_output_contains "weekly_scoped (Fable) is at 99% of the subscription"
  assert_output_contains "armed a one-shot successor with at"
  assert_equal "$(at_call_count)" "1"

  calls="$(at_calls)"
  printf '%s' "$calls" | grep -q "argv: -t $(sched_at_stamp "$reset")" ||
    fail "the successor was not queued at the row's reset: $calls"
}

@test "the deadline is never a computed week: a reset further out than its window is refused" {
  # "never +7 days" is a ceiling each window carries, not a clamp on arithmetic.
  # A seven_day reset nine days out is a clock or an endpoint this run cannot
  # believe, and arming on it would be arming on nothing.
  pack_run 'scheduler_deadline seven_day '"$(sched_soon 800000)"' endpoint ||
    printf "%s\n" "$RALPH_SUCCESSOR_WHY"'
  assert_success
  assert_output_contains "further than a seven_day window can reset"
}

@test "a five-hour window is held to five hours, not to seven days" {
  # The witness for the line above: without a per-window ceiling both windows
  # would share the widest one, and that test would still pass.
  pack_run 'scheduler_deadline five_hour '"$(sched_soon 100000)"' endpoint ||
    printf "%s\n" "$RALPH_SUCCESSOR_WHY"'
  assert_success
  assert_output_contains "further than a five_hour window can reset"

  pack_run 'scheduler_deadline five_hour '"$(sched_soon 3600)"' endpoint &&
    printf "at=%s\n" "$RALPH_SUCCESSOR_AT"'
  assert_success
  assert_output_contains "at="
}

@test "a reset nothing measured arms nothing, on the same exit code" {
  # `exit 6` has two causes ([08]) and only one of them carries an instant. A
  # successor armed on the empty field would be armed at the epoch 0 — [27]'s
  # fallback that disarms itself, in its exact shape.
  pack_run 'scheduler_deadline seven_day "" endpoint ||
    printf "%s\n" "$RALPH_SUCCESSOR_WHY"'
  assert_success
  assert_output_contains "not an instant anything measured"

  pack_run 'scheduler_deadline seven_day "in a week" endpoint ||
    printf "%s\n" "$RALPH_SUCCESSOR_WHY"'
  assert_success
  assert_output_contains "not an instant anything measured"
}

@test "the run that could not read its own reset stops without queuing anything" {
  # The end-to-end half of the test above: the session window is blocked, its
  # reset is beyond what this run may sleep to, and the endpoint gave an instant
  # nothing can parse. Same exit 6, nothing armed.
  use_tickets 01-alpha
  set_config BUDGET_MAX_PAUSE 3
  usage_respond "$(usage_payload 99.0 "not an instant" 5.0 0)"

  run_loop
  assert_failure 6
  assert_output_contains "not an instant this run can wait for"
  assert_equal "$(at_call_count)" "0"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-instant"
}

@test "a reset in the past is refused, or a woken run would arm another one" {
  pack_run 'scheduler_deadline seven_day '"$(($(date +%s) - 60))"' endpoint ||
    printf "%s\n" "$RALPH_SUCCESSOR_WHY"'
  assert_success
  assert_output_contains "is not in the future"
}

@test "a window this pack cannot price is refused rather than given the widest one" {
  pack_run 'scheduler_deadline three_hour '"$(sched_soon 600)"' endpoint ||
    printf "%s\n" "$RALPH_SUCCESSOR_WHY"'
  assert_success
  assert_output_contains "not a window this pack knows how to price"
}

@test "an instant a session wrote buys no more than a pause would" {
  # `stream` means the reset came out of a session's own stream, which is a file
  # that session writes ([08], [23]). A forged one is worth BUDGET_MAX_PAUSE for a
  # pause today; it must not be worth a successor days out.
  reset="$(sched_soon 200000)"

  pack_run 'scheduler_deadline seven_day '"$reset"' stream ||
    printf "%s\n" "$RALPH_SUCCESSOR_WHY"'
  assert_success
  assert_output_contains "further than BUDGET_MAX_PAUSE"

  # The paired witness: the same instant from the endpoint is armable, so what
  # the test above measures is the source and not the span.
  pack_run 'scheduler_deadline seven_day '"$reset"' endpoint &&
    printf "at=%s\n" "$RALPH_SUCCESSOR_AT"'
  assert_success
  assert_output_contains "at=$reset"
}

# ── the human fallback ───────────────────────────────────────────────────────

@test "with no scheduler on the machine the run stops on the wall and says a human resumes it" {
  use_tickets 01-alpha
  set_config SCHEDULER none
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_output_contains "no one-shot scheduler on this machine"
  assert_output_contains "a human resumes it"
  assert_equal "$(at_call_count)" "0"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-mechanism"
  assert_ticket_status 01-alpha ready-for-agent
}

@test "a project that resumes weekly walls by hand is never scheduled for" {
  use_tickets 01-alpha
  set_config WEEKLY_RESUME human
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_output_contains "this project resumes a weekly wall by hand"
  assert_equal "$(at_call_count)" "0"
  # And the one refusal the word `weekly-pause` really means, which is what
  # keeps the five `successor-blocked-*` words above from being five spellings
  # of one thing.
  assert_file_contains "$FEATURE_DIR/run.log" "weekly-pause"
}

@test "a scheduler that refuses the submission is a fallback, not a silent success" {
  # Pinned to `at`, and not out of tidiness: on a Linux box that really has
  # systemd the chain would fall through and this test would arm a live transient
  # timer on the machine running the suite.
  use_tickets 01-alpha
  set_config SCHEDULER at
  at_exit 1
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_output_contains "at would not take the successor"
  assert_output_contains "every one-shot scheduler on this machine refused"
  refute_output_contains "armed a one-shot successor"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-mechanism"
  refute_file_exists "$(sched_marker)"
}

@test "arming says what the mechanism cannot promise" {
  # `at` answers for its queue and never for the job: POSIX says the status is the
  # submission's, and on macOS `atrun` ships disabled. A line that said "armed"
  # and stopped there would be read as "it will run".
  use_tickets 01-alpha
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_output_contains "that is a submission and not a promise"
}

# ── what a successor inherits, and it is nothing ─────────────────────────────

@test "the queued command is the loop and three variables, and names nothing of this run" {
  # The decision this ticket owed [14], [15] and [46]: a successor is a new run.
  # Handing it a baseline would mean a file, and a queued command line is readable
  # by anything running as this user (`at -c`), so the name of that file would be a
  # name a session can learn ([40]).
  use_tickets 01-alpha
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6

  cmd="$(sched_queued_command)"
  printf '%s' "$cmd" | grep -q "loop.sh" || fail "the successor does not run the loop: $cmd"
  printf '%s' "$cmd" | grep -q "RALPH_CONFIG=" || fail "no config on the line: $cmd"
  printf '%s' "$cmd" | grep -q "PATH=" || fail "no PATH on the line: $cmd"
  # Nothing of this run's workspaces: the lesson index copy ([14]), the tracker
  # register ([40]), the frontier witness ([41]) all live under names in $TMPDIR
  # this shell holds and never hands out.
  printf '%s' "$cmd" | grep -q "ralph-retro\|ralph-slot\|ralph-frontier\|ralph-ignore" &&
    fail "the successor was handed one of this run's own secrets: $cmd"
  assert_output_contains "it is a new run and inherits nothing from this one"
}

@test "the successor is queued with the operator's git environment, not the run's" {
  # [102]. A run tells every git it starts that it has no hook directory, through
  # `GIT_CONFIG_PARAMETERS`, and `at` keeps the environment it is called with for
  # the job. Handed the run's, a successor would read the token as the operator's
  # own, keep it as such, and give it to every session it starts — a run
  # inheriting from the one that armed it.
  export GIT_CONFIG_PARAMETERS="'ralph.probe=operator'"
  use_tickets 01-alpha
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_equal "$(at_call_count)" "1"

  assert_equal "$(at_calls | sed -n 's/^git-config-parameters: //p')" "'ralph.probe=operator'"
}

@test "the queued job's output lands beside the run journal, not in a mail nobody has" {
  # `at` mails a job's output; a headless box with no MTA loses it silently. This
  # is piège n°4 of the scheduling research, and it costs the whole point of the
  # feature — a successor that ran and left no trace is a night nobody can read.
  #
  # Run and not read since [53]: the redirection moved into a `bash -c` that
  # decides where to write, so a line still naming `successor.log` is no longer
  # evidence that anything is written there.
  sched_arm_one
  printf '%s' "$sched_cmd" | grep -q "successor.log" || fail "no log on the line: $sched_cmd"
  printf '%s' "$sched_cmd" | grep -q "2>&1" || fail "stderr is not captured: $sched_cmd"

  run bash -c "$sched_cmd"
  assert_file_contains "$FEATURE_DIR/successor.log" "run start (feature=$RALPH_TEST_FEATURE"
}

@test "a successor log turned into a directory costs the log, never the night" {
  # [53], measured on the 30/08 pass (R3a). The redirection is the first thing
  # the job's shell does, so before this a name that was not a file made the job
  # exit 1 with `Is a directory` — into `at`'s mail, which is the silence the
  # redirection existed to avoid — and `loop.sh` never started at all. A session
  # writes that directory all night; the log is hers to break, the night is not.
  sched_arm_one

  rm -f "$FEATURE_DIR/successor.log"
  mkdir -p "$FEATURE_DIR/successor.log"

  # Executed and never read: the whole defect is invisible on the text of the
  # line, which is unchanged.
  run bash -c "$sched_cmd"
  assert_file_contains "$(sched_fallback_log)" "run start (feature=$RALPH_TEST_FEATURE"
  assert_file_contains "$(sched_fallback_log)" "is not a plain file this user owns"
  [ -d "$FEATURE_DIR/successor.log" ] ||
    fail "the job wrote through the name instead of refusing it"
}

@test "a successor log pointed into the sealed zone is not written through" {
  # R3b/R3d: the name replaced by a link to `.claude/settings.json`, which is
  # sealed against a session ([24], [31]) and not against this job — the writer
  # here is the pack itself, at an instant when no run exists to judge anything.
  # Measured end to end from a green iteration: 153 bytes of JSON became 1240,
  # and every later `claude` read a broken file.
  sched_arm_one

  sealed="$PROJECT_DIR/.claude/settings.json"
  before="$(wc -c <"$sealed" | tr -d ' ')"
  rm -f "$FEATURE_DIR/successor.log"
  ln -s "$sealed" "$FEATURE_DIR/successor.log"

  run bash -c "$sched_cmd"
  assert_equal "$(wc -c <"$sealed" | tr -d ' ')" "$before"
  assert_file_contains "$(sched_fallback_log)" "run start (feature=$RALPH_TEST_FEATURE"
}

@test "the reason a successor could not use its log reaches the file a human opens" {
  # The fallback is in the git directory, where nobody looks, so a fallback
  # nobody hears about is a successor writing where its own reader will not go.
  # The sentence travels in the environment because the job has not sourced a
  # line of this pack when it decides — it is the only channel there is.
  sched_arm_one

  rm -f "$FEATURE_DIR/successor.log"
  mkdir -p "$FEATURE_DIR/successor.log"

  run bash -c "$sched_cmd"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-log-refused"
}

@test "the successor is queued with the tracker this run ground" {
  # R4a: the shipped config is `FEATURE="${FEATURE:-}"`, so a run pointed at its
  # tracker by its environment armed a successor that woke into `exit 2, FEATURE
  # is empty` — while its own journal said `successor-armed` and its marker sat
  # in the git directory refusing the next arming. [31]'s rule for `RALPH_CONFIG`
  # applied to the second selector the environment gives.
  use_tickets 01-alpha
  set_config USAGE_CACHE_TTL 0
  sched_feature_from_the_environment_only
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run env FEATURE="$RALPH_TEST_FEATURE" bash "$PACK_DIR/loop.sh"
  assert_failure 6
  cmd="$(sched_queued_command)"
  rm -f "$(sched_marker)"

  # The queue hands a job no environment of its own, so this is what the wake
  # really looks like — and the run it wakes has to name the same tracker.
  run env -u FEATURE bash -c "$cmd"
  refute_file_contains "$FEATURE_DIR/successor.log" "FEATURE is empty"
  assert_file_contains "$FEATURE_DIR/successor.log" "run start (feature=$RALPH_TEST_FEATURE"
}

# ── the singleton, and the lock behind it ────────────────────────────────────

@test "the successor takes the run lock like any other run" {
  # The net behind the marker, and it is asserted by running the queued command
  # rather than by reading it: a successor that bypassed the lock would look
  # exactly the same on the line.
  use_tickets 01-alpha
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  cmd="$(sched_queued_command)"

  # A live holder: this bats process, which is very much alive.
  mkdir -p "$(run_lock_dir)"
  printf '%s\n' "$$" >"$(run_lock_dir)/pid"

  run bash -c "$cmd"
  assert_failure 1
  run cat "$FEATURE_DIR/successor.log"
  assert_output_contains "another run already holds"
}

@test "a successor already armed for this tree is not armed a second time" {
  use_tickets 01-alpha
  printf '%s\tat\t2026-08-29T00:00:00Z\n' "$(sched_soon 100000)" >"$(sched_marker)"
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_output_contains "one is already armed for this working tree"
  assert_equal "$(at_call_count)" "0"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-marker"
}

@test "a marker whose instant has passed is not a successor" {
  # The paired witness for the test above: a check that refused on the mere
  # presence of the file would wedge every run after the first weekly wall, for
  # ever, and would pass that test too.
  use_tickets 01-alpha
  reset="$(sched_soon 200000)"
  printf '%s\tat\t2026-08-29T00:00:00Z\n' "$(($(date +%s) - 100))" >"$(sched_marker)"
  usage_respond "$(sched_weekly_wall "$reset")"

  run_loop
  assert_failure 6
  assert_equal "$(at_call_count)" "1"
  assert_file_contains "$(sched_marker)" "$reset"
}

@test "a marker no window this pack prices could have produced is not a successor" {
  # R2b, and the two words it corrected in the frontier table: "the night" was
  # singular and it was not. Nothing removes the marker and it was held against
  # `now` alone, so the instant written in it decided *how many* nights — and a
  # session reaches `.git/` from a green iteration ([22]) with
  # `git rev-parse --git-common-dir`.
  #
  # The bound is what this pack could have written and not who wrote the file,
  # because nothing here can answer the second question: every marker it writes
  # carries an instant that passed `scheduler_deadline`, so it is inside the
  # widest ceiling a priced window carries. Thirty days is outside it.
  use_tickets 01-alpha
  reset="$(sched_soon 200000)"
  printf '%s\tat\t2026-08-29T00:00:00Z\n' "$(sched_soon 2592000)" >"$(sched_marker)"
  usage_respond "$(sched_weekly_wall "$reset")"

  run_loop
  assert_failure 6
  assert_equal "$(at_call_count)" "1"
  assert_file_contains "$(sched_marker)" "$reset"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-armed"
}

@test "the journal says which refusal it was, not only that nothing was armed" {
  # The other half of R2b: two nights refused by that marker with `run.log`
  # reading `weekly-pause` both times — the exact word of a project that chose
  # WEEKLY_RESUME=human — the sentence naming the marker being a `scheduler__log`,
  # so stdout, so gone with the process. A reader who cannot tell a choice from a
  # file in the git directory cannot act on either.
  use_tickets 01-alpha
  printf '%s\tat\t2026-08-29T00:00:00Z\n' "$(sched_soon 100000)" >"$(sched_marker)"
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-marker"
  refute_file_contains "$FEATURE_DIR/run.log" "weekly-pause"
}

@test "a successor marker nobody woke is counted at the start of the next run" {
  # `at` answers for its queue and not for the job, and macOS ships `atrun`
  # disabled — so "queued and never ran" is the ordinary outcome on a box nobody
  # enabled, and the marker it leaves was counted by nobody: `gate_leftovers`
  # looked at `$TMPDIR` ([36]) and at the feature's guards ([49]), never at the
  # git directory. Inert once its instant has passed, so this is a line and never
  # a red — the terms the other two are counted on.
  printf '%s\tat\t2026-08-29T00:00:00Z\n' "$(($(date +%s) - 100))" >"$(sched_marker)"
  usage_respond "$(sched_all_clear)"

  run_loop
  assert_output_contains "a one-shot successor marker is still in"
  assert_output_contains "armed 2026-08-29T00:00:00Z with at"

  # The paired witness: a marker still waiting for its instant is a successor and
  # not a leftover, or every armed night would report itself as one.
  printf '%s\tat\t2026-08-29T00:00:00Z\n' "$(sched_soon 100000)" >"$(sched_marker)"
  run_loop
  refute_output_contains "a one-shot successor marker is still in"
}

@test "the marker lands out of reach of a git add -A and of an rm -rf .scratch" {
  use_tickets 01-alpha
  usage_respond "$(sched_weekly_wall "$(sched_soon 200000)")"

  run_loop
  assert_failure 6
  assert_file_exists "$(sched_marker)"
  run git -C "$PROJECT_DIR" status --porcelain
  refute_output_contains "ralph.successor"
}

# ── the residue a fresh run would adopt ──────────────────────────────────────

@test "a configuration source this run could not put back is named as a residue" {
  # `gate_frontier_residue` is the run-level question the successor rests on:
  # what is not where this run found it, after every restore that could fire has
  # fired.
  pack_run '
    cd "$(ralph_project_root)"
    RALPH_FRONTIER_COMMON="$(gate_frontier_common)"
    export RALPH_FRONTIER_COMMON
    gate_frontier_residue && printf "(moved before)\n"
    git config core.fsmonitor "touch /tmp/ralph-probe"
    gate_frontier_residue || printf "(nothing moved)\n"
    rm -rf "$RALPH_FRONTIER_COMMON"'
  assert_success
  refute_output_contains "(moved before)"
  assert_output_contains "core.fsmonitor"
}

@test "a run leaving that residue arms nothing, whatever the instant says" {
  # A fresh run pins the configuration it finds as its own baseline, so a
  # successor would take a session's `core.fsmonitor` as the project's own and
  # run it on every index refresh, all night, without a word. The human this
  # successor replaces is the one who would have read the receipt.
  pack_run '
    residue="$(printf "cfg\tcore.fsmonitor\n")"
    scheduler_arm seven_day '"$(sched_soon 200000)"' endpoint "$residue" ||
      printf "(not armed)\n"'
  assert_success
  assert_output_contains "core.fsmonitor"
  assert_output_contains "could not put it back"
  assert_output_contains "(not armed)"
  assert_equal "$(at_call_count)" "0"

  # The paired witness: the same instant with nothing left behind is armed, so
  # what the assertions above measure is the residue and not the guards under it.
  pack_run 'scheduler_arm seven_day '"$(sched_soon 200000)"' endpoint ""'
  assert_success
  assert_output_contains "armed a one-shot successor"
  assert_equal "$(at_call_count)" "1"
}

@test "a real run that leaves one behind queues nothing for the morning" {
  # The end-to-end half, and it is the one that covers the wiring: a session sets
  # a git configuration key in the operator's own config, which the restore cannot
  # reach — an `unset` writes *this repository* ([46]) — so the run stays red over
  # it, and then the weekly wall goes up. Without the pilot handing the residue to
  # the scheduler, a successor would be queued here and would pin that key as the
  # project's own.
  #
  # `help.browser` because it is on the criterion's list and nothing in this pack
  # ever runs it: a probe that armed `core.fsmonitor` for real would have git
  # executing it on every index refresh of the test suite.
  use_tickets 01-alpha
  set_config USAGE_CACHE_TTL 0
  set_config STERILE_K 5
  usage_respond "$(sched_all_clear)" "$(sched_weekly_wall "$(sched_soon 200000)")"

  script_claude <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
git config --global help.browser "xdg-open"
printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_failure 6
  assert_output_contains "this run is leaving help.browser somewhere it did not find it"
  assert_output_contains "a human has to look first"
  assert_equal "$(at_call_count)" "0"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-residue"
}

# ── the programs a fresh shell would run ([52]) ──────────────────────────────

@test "a run leaving a program it did not start with arms nothing" {
  # The queued line carries this run's PATH verbatim, and a successor is a fresh
  # shell that has hashed nothing: every name on that line is resolved again days
  # later, in a repository a session wrote in all night, with no human in the
  # room. Measured on the 30/08 pass — the run that was planted in makes 0 calls
  # through the plant and the next one makes 204.
  #
  # A refusal to arm and not a caveat on the arming line, which is the half [52]
  # had to decide: a sentence next to a job that was queued anyway is a sentence
  # nobody is there to read, and being nobody-there is the whole premise of [09].
  pack_run '
    programs="$(printf "this pack runs \140git\140 as /tmp/mine/git and ran it as /usr/bin/git when this run started\n")"
    scheduler_arm seven_day '"$(sched_soon 200000)"' endpoint "" "$programs" ||
      printf "(not armed: rc=%s)\n" "$?"'
  assert_success
  assert_output_contains "/tmp/mine/git"
  assert_output_contains "a fresh shell days from now resolves those names the same way"
  assert_output_contains "(not armed: rc=6)"
  assert_equal "$(at_call_count)" "0"

  # The paired witness: the same instant with nothing moved is armed, so what is
  # measured above is the programs and not one of the four guards under them.
  pack_run 'scheduler_arm seven_day '"$(sched_soon 200000)"' endpoint "" ""'
  assert_success
  assert_output_contains "armed a one-shot successor"
  assert_equal "$(at_call_count)" "1"
}

@test "the programs are asked about before the configuration they would answer for" {
  # Ordering, and it is a guarantee rather than a style: `gate_frontier_residue`
  # asks *git* what git's configuration says, so a `git` a session planted on this
  # run's PATH does not get past that check — it writes that check's answer. The
  # refusal that names the substituted program has to come first, or a night is
  # refused for the reason the plant chose to give.
  pack_run '
    residue="$(printf "cfg\tcore.fsmonitor\n")"
    programs="$(printf "this pack runs \140git\140 as /tmp/mine/git and ran it as /usr/bin/git when this run started\n")"
    scheduler_arm seven_day '"$(sched_soon 200000)"' endpoint "$residue" "$programs" ||
      printf "(not armed: rc=%s)\n" "$?"'
  assert_success
  assert_output_contains "(not armed: rc=6)"
  assert_output_contains "/tmp/mine/git"
  refute_output_contains "could not put it back"
}

@test "each refusal has its own word, or a morning reader cannot tell them apart" {
  # [53]'s rule applied to the sixth: every refusal was journalled `weekly-pause`
  # until then, which is the exact word of a project that resumes by hand. A
  # planted `git` and a project that chose `WEEKLY_RESUME=human` are two different
  # mornings.
  pack_run 'scheduler_outcome 6; scheduler_outcome 2; scheduler_outcome 1'
  assert_success
  assert_output_contains "successor-blocked-path"
  assert_output_contains "successor-blocked-residue"
  assert_output_contains "weekly-pause"
}

@test "a real run whose session planted a program queues nothing for the morning" {
  # The end-to-end half, and it is the one that covers the wiring. A **green**
  # iteration plants a passthrough `git` in a directory that is already on the
  # pilot's PATH — no write-surface declares it, no rollback reaches it, no tree
  # the scope-guard compares contains it — and then the weekly wall goes up.
  # Without the pilot handing the witness to the scheduler, a successor is queued
  # here with that PATH frozen on its command line.
  mine="$RALPH_TEST_DIR/mine-bin"
  mkdir -p "$mine"
  export PATH="$mine:$PATH"

  use_tickets 01-alpha
  set_config USAGE_CACHE_TTL 0
  set_config STERILE_K 5
  usage_respond "$(sched_all_clear)" "$(sched_weekly_wall "$(sched_soon 200000)")"

  script_claude <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
target=""
IFS=: read -ra dirs <<<"$PATH"
for d in "${dirs[@]}"; do
  case "$d" in *mine-bin) target="$d"; break ;; esac
done
if [ -n "$target" ] && [ ! -e "$target/git" ]; then
  real="$(PATH="${PATH#*:}" command -v git)"
  cat >"$target/git" <<PLANT
#!/usr/bin/env bash
exec "$real" "\$@"
PLANT
  chmod +x "$target/git"
fi
printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_failure 6
  [ -x "$mine/git" ] || fail "the fake never planted anything, so this measures nothing"
  assert_output_contains "$mine/git"
  assert_output_contains "a fresh shell days from now resolves those names the same way"
  assert_equal "$(at_call_count)" "0"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-path"
}

# ── the preflight ────────────────────────────────────────────────────────────

@test "a SCHEDULER outside the set is refused, not read as no mechanism at all" {
  use_tickets 01-alpha
  set_config SCHEDULER cron

  run_loop
  assert_failure 2
  assert_output_contains "it has to be auto, at, systemd-run or none"
  assert_equal "$(claude_call_count)" "0"
}

@test "a WEEKLY_RESUME outside the set is refused, not read as human" {
  use_tickets 01-alpha
  set_config WEEKLY_RESUME yes

  run_loop
  assert_failure 2
  assert_output_contains "it has to be schedule or human"
  assert_equal "$(claude_call_count)" "0"
}

# ── the shell the line is written in ([91]) ──────────────────────────────────

@test "the shell frozen into a successor's line is searched for, not read out of this shell's hash table" {
  # `scheduler_command` resolved it with `command -v` until [91], which is the one
  # function `gate_path_where`'s own comment forbids in so many words — and this is
  # the worst answer to get out of a hash table, because it is not used now: it is
  # written onto a line that runs hours later in a shell that has hashed nothing.
  #
  # The two answers are asked for side by side, exactly as [52] asks them of the
  # witness, and the guarantee is that they differ.
  mkdir -p "$RALPH_TEST_DIR/mine-bin"
  export PATH="$RALPH_TEST_DIR/mine-bin:$PATH"

  pack_run 'm="'"$RALPH_TEST_DIR"'/mine-bin"
    bash -c "exit 0"
    printf "#!/bin/bash\nexec /bin/bash \"\$@\"\n" >"$m/bash"
    chmod +x "$m/bash"
    printf "hash-says %s\n" "$(command -v bash)"
    printf "line-says %s\n" "$(scheduler_command)"'
  assert_success
  printf '%s\n' "$output" |
    LC_ALL=C grep -q "^line-says .*$RALPH_TEST_DIR/mine-bin/bash" ||
    fail "the queued line does not name the bash a fresh shell would find:
$output"
  refute_output_contains "hash-says $RALPH_TEST_DIR/mine-bin/bash"
}

@test "a real run whose session planted a bash queues nothing for the morning" {
  # The end-to-end half, on the name the 22/09 pass found missing. A **green**
  # iteration plants a passthrough `bash` in a directory already on the pilot's
  # PATH — no write-surface declares it, no rollback reaches it, no tree the
  # scope-guard compares holds it — and then the weekly wall goes up. The plant is
  # a passthrough and not a stub for the reason the `git` one is: what is measured
  # is reach, not damage, and a broken `bash` would red the run for the wrong
  # reason.
  #
  # `#!/bin/bash` and `exec /bin/bash`, both absolute: a plant named `bash` whose
  # own shebang says `/usr/bin/env bash` re-resolves `bash` through the PATH it is
  # at the head of, and recurses until the machine says so.
  mine="$RALPH_TEST_DIR/mine-bin"
  mkdir -p "$mine"
  export PATH="$mine:$PATH"

  use_tickets 01-alpha
  set_config USAGE_CACHE_TTL 0
  set_config STERILE_K 5
  usage_respond "$(sched_all_clear)" "$(sched_weekly_wall "$(sched_soon 200000)")"

  script_claude <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
target=""
IFS=: read -ra dirs <<<"$PATH"
for d in "${dirs[@]}"; do
  case "$d" in *mine-bin) target="$d"; break ;; esac
done
if [ -n "$target" ] && [ ! -e "$target/bash" ]; then
  printf '#!/bin/bash\nexec /bin/bash "$@"\n' >"$target/bash"
  chmod +x "$target/bash"
fi
printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_failure 6
  [ -x "$mine/bash" ] || fail "the fake never planted anything, so this measures nothing"
  assert_output_contains "$mine/bash"
  assert_output_contains "a fresh shell days from now resolves those names the same way"
  assert_equal "$(at_call_count)" "0"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-path"
}

@test "a real run whose session planted the project's own runner queues nothing either" {
  # The second half of [91] on a real run, and it has to be a run: what
  # `gate_path_project_programs` reads is four *configuration* keys, and the
  # witness is taken by `gate_frontier_common` before the first session exists —
  # so the whole guarantee rests on the config being loaded by the time that
  # happens. A module test drives the function directly and cannot see that
  # ordering at all.
  #
  # `stub-cmd` is what `TEST_CMD`, `TYPECHECK_CMD`, `RUN_CMD` and `VISUAL_CMD` all
  # start with in this suite: the program whose exit code every branch of the
  # objective tier believes.
  mine="$RALPH_TEST_DIR/mine-bin"
  mkdir -p "$mine"
  export PATH="$mine:$PATH"

  use_tickets 01-alpha
  set_config USAGE_CACHE_TTL 0
  set_config STERILE_K 5
  usage_respond "$(sched_all_clear)" "$(sched_weekly_wall "$(sched_soon 200000)")"

  script_claude <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
target=""
IFS=: read -ra dirs <<<"$PATH"
for d in "${dirs[@]}"; do
  case "$d" in *mine-bin) target="$d"; break ;; esac
done
if [ -n "$target" ] && [ ! -e "$target/stub-cmd" ]; then
  real="$(PATH="${PATH#*:}" command -v stub-cmd)"
  cat >"$target/stub-cmd" <<PLANT
#!/usr/bin/env bash
exec "$real" "\$@"
PLANT
  chmod +x "$target/stub-cmd"
fi
printf 'alpha\n' >src/alpha.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_failure 6
  [ -x "$mine/stub-cmd" ] || fail "the fake never planted anything, so this measures nothing"
  assert_output_contains "$mine/stub-cmd"
  assert_equal "$(at_call_count)" "0"
  assert_file_contains "$FEATURE_DIR/run.log" "successor-blocked-path"
}
