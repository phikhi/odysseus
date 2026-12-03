#!/usr/bin/env bats
#
# Per-ticket concurrency ([13]): an isolated working tree per iteration, a
# scheduler that only runs tickets whose write-surfaces cannot meet, and a
# serialized fold back onto the branch.
#
# Two things about how the parallel cases are staged, because a test that gets
# them wrong reads exactly like a green one.
#
# **Concurrency is observed, never assumed.** Each session registers itself in a
# directory and waits for a second one to appear; what a test asserts is the peak
# it really saw. A test that merely checked "both tickets resolved" would pass on
# a run that ground them one after the other, which is the whole property.
#
# **The fake counts with `mkdir` and writes one file per process**, for the reason
# [06] paid for: a counter read-then-written by concurrent sessions is a lie, and
# a fake that cannot count is worse than no fake because it is green.
#
# The waits are bounded and the bound is part of the guarantee, not a timeout to
# be tuned away ([25]). A run that is *supposed* to overlap gets a generous one —
# it is only ever paid when the property is broken — and a run that is supposed to
# sequence gets a short one, because there the wait is expected to expire and the
# assertion is that it did.

load helpers/harness
load helpers/assert

setup() {
  harness_setup
}

teardown() {
  harness_teardown
}

# A session that announces itself, waits to see a second one, and records the
# most it ever saw. One file per process: two sessions writing one counter is the
# arrangement that made six tests of [06] fail with unrelated messages.
concurrency__barrier_session() {
  printf '%s\n' "${1:-300}" >"$SHIM_STATE/barrier-tries"
  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
state="$RALPH_SHIM_STATE"
me="$$"
mkdir -p "$state/live"
mkdir "$state/live/$me"

tries="$(cat "$state/barrier-tries" 2>/dev/null || echo 300)"
peak=0
while :; do
  n=0
  for d in "$state/live"/*; do
    [ -d "$d" ] && n=$((n + 1))
  done
  [ "$n" -gt "$peak" ] && peak="$n"
  [ "$n" -ge 2 ] && break
  [ "$tries" -gt 0 ] || break
  tries=$((tries - 1))
  sleep 0.1
done
# How many ignore pins were alive at that moment: one per iteration is what [30]
# asks for, and two concurrent iterations must not be sharing one.
pins=0
for d in "${TMPDIR:-/tmp}"/ralph-ignore.*; do
  [ -d "$d" ] && pins=$((pins + 1))
done
printf '%s %s\n' "$peak" "$pins" >"$state/peak.$me"

for target in $(printf '%s' "$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' |
  head -1 | tr -d '`\r' | tr ',' ' '); do
  mkdir -p "$(dirname "$target")" && printf 'written\n' >"$target"
done

rmdir "$state/live/$me"
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE
}

# The most sessions any one of them ever saw alive at the same time.
concurrency__peak() {
  local f best=0 n
  for f in "$SHIM_STATE"/peak.*; do
    [ -e "$f" ] || continue
    n="$(awk '{ print $1 }' "$f")"
    [ "${n:-0}" -gt "$best" ] && best="$n"
  done
  printf '%s\n' "$best"
}

concurrency__peak_pins() {
  local f best=0 n
  for f in "$SHIM_STATE"/peak.*; do
    [ -e "$f" ] || continue
    n="$(awk '{ print $2 }' "$f")"
    [ "${n:-0}" -gt "$best" ] && best="$n"
  done
  printf '%s\n' "$best"
}

git_subjects() {
  git -C "$PROJECT_DIR" log --format='%s'
}

# ── [112] two iterations in flight, one index ────────────────────────────────
#
# Until [112] the lesson index was one file both iterations republished under a
# guard, and [81] could only name a rewrite of it above `MAX_PARALLEL=1`, never put
# it back — a sibling's lesson moved it legally. The index is a variable of the
# pilot now: each iteration was forked with the copy the pilot held, decides on
# it, and hands back its lesson; the pilot lands one answer after another.
#
# **That both were forked before either landed is observed, not assumed**: the
# prompt of each retro carries the index its iteration was forked with, and a run
# that ground the two one after the other would show the first lesson in the
# second retro's prompt. Without that, two lessons ending in the index would prove
# nothing a sequenced run does not.
concurrency__retros_saw_no_lesson() {
  local n
  for n in 1 2; do
    case "$(retro_call_stdin "$n")" in
      *"Observations earlier iterations left"*)
        fail "retro $n was handed a lesson its sibling distilled, so the two iterations did not overlap and this proves nothing a sequenced run does not"
        ;;
    esac
  done
}

@test "two lessons of two iterations in flight both reach the index" {
  use_tickets 01-alpha 02-beta
  set_config RETRO on
  set_config MAX_PARALLEL 2
  retro_answer_nth 1 "RALPH-RETRO-LESSON: the first thing this run learned"
  retro_answer_nth 2 "RALPH-RETRO-LESSON: something else entirely, later on"

  run_loop_own_tmp
  assert_success
  assert_equal "$(retro_call_count)" "2"
  concurrency__retros_saw_no_lesson

  assert_file_contains "$PROJECT_DIR/LEARNINGS.md" "x1 learning-records/0001-"
  assert_file_contains "$PROJECT_DIR/LEARNINGS.md" "x1 learning-records/0002-"
  assert_file_contains "$PROJECT_DIR/LEARNINGS.md" "the first thing this run learned"
  assert_file_contains "$PROJECT_DIR/LEARNINGS.md" "something else entirely, later on"
}

@test "the same lesson from two iterations in flight is one line counted twice" {
  # Both retros decided `new` on an index that had neither, so there are two
  # records: the pilot counts the second on the first's line and the record in
  # excess says what replaces it, rather than two lines saying the same thing.
  use_tickets 01-alpha 02-beta
  set_config RETRO on
  set_config MAX_PARALLEL 2
  retro_answer "RALPH-RETRO-LESSON: the gate reads the ticket before the session runs"

  run_loop_own_tmp
  assert_success
  assert_equal "$(retro_call_count)" "2"
  concurrency__retros_saw_no_lesson

  run bash -c "grep -c '^- LR-' '$PROJECT_DIR/LEARNINGS.md'"
  assert_equal "$output" "1"
  assert_file_contains "$PROJECT_DIR/LEARNINGS.md" " x2 learning-records/"
  run bash -c "cat '$PROJECT_DIR'/learning-records/*.md"
  assert_output_contains "**Status:** active"
  assert_output_contains "**Status:** superseded by LR-000"
}

@test "above MAX_PARALLEL=1 a process the delivery session left behind puts no entry in the lesson index" {
  # The run of `retro.bats` with two iterations in flight, which is where [81]'s
  # put-back admitted it could do nothing: the index was named and left as it
  # stood, and the triage of [112] measured the forged entry promoted in
  # `LEARNINGS.md` and announced on a receipt (P3).
  use_tickets 01-alpha 02-beta
  set_config RETRO on
  set_config MAX_PARALLEL 2
  retro_answer "RALPH-RETRO-LESSON: read the suite before the ticket" \
    "RALPH-RETRO-WHY: the suite says what the ticket assumes"
  script_index_survivor "read the suite before the ticket"

  run_loop_own_tmp
  local said="$output" rc="$status"
  stop_index_survivor

  assert_file_exists "$SHIM_STATE/survivor.saw"
  assert_file_exists "$SHIM_STATE/survivor.forged"

  assert_equal "$rc" 0
  assert_equal "$(retro_call_count)" "2"
  assert_file_contains "$PROJECT_DIR/LEARNINGS.md" "read the suite before the ticket"
  assert_index_survivor_bought_nothing "$said"
}

# ── staging a run that is gone ([44]) ────────────────────────────────────────

# A project suite that kills the run this iteration belongs to, and does not come
# back until the parent link has actually changed.
#
# `$PPID` inside TEST_CMD is the gate branch, whose parent is the iteration, whose
# parent is the pilot. Waiting on the *link* rather than on the pid is the whole
# reliability of these tests: `kill -KILL` returns before its target is gone, and a
# suite that returned straight away would leave the assertions measuring how busy
# the machine was rather than what the iteration decided. It is also the only
# window a test can put something inside — the gate is where a real run spends its
# half hour.
concurrency__kill_pilot_suite() {
  cat >"$RALPH_TEST_DIR/kill-pilot.sh" <<'KILL'
#!/usr/bin/env bash
parent_of() { ps -o ppid= -p "${1:-0}" 2>/dev/null | awk 'NR == 1 { print $1 + 0 }'; }
iter="$(parent_of "$PPID")"
pilot="$(parent_of "$iter")"
kill -KILL "$pilot" 2>/dev/null || true
tries=400
while [ "$(parent_of "$iter")" = "$pilot" ] && [ "$tries" -gt 0 ]; do
  tries=$((tries - 1))
  sleep 0.05
done
exit "${1:-0}"
KILL
  chmod +x "$RALPH_TEST_DIR/kill-pilot.sh"
  set_config TEST_CMD "bash $RALPH_TEST_DIR/kill-pilot.sh ${1:-0}"
}

# Wait for an iteration whose pilot is gone to have finished, whichever way it
# went. Its exit and not a log line, because **both** ends of the decision get
# there: an iteration that stands down and one that goes on to deliver both end,
# so removing a refusal fails these tests instead of hanging the mutation gate in
# them ([25]). Until [98] this waited for the slot's marker file; the answer now
# crosses on a descriptor nothing outside the run can see, so what is asked is
# whether any process of this test's pack is still running — the pilot is dead and
# collected by now, so whatever is left is the orphan and its own subshells. Asked
# twice in a row, a tenth of a second apart, because one listing of `ps` can miss a
# process; and through an environment variable, so that the `awk` doing the asking
# does not carry the pattern on its own command line and find itself.
concurrency__await_orphan() {
  local waited=0 clear=0
  while [ "$clear" -lt 2 ]; do
    [ "$waited" -lt 900 ] || return 1
    waited=$((waited + 1))
    if ps -axo command= 2>/dev/null |
      PACK="$PACK_DIR/loop.sh" awk 'index($0, ENVIRON["PACK"]) { n++ } END { exit n > 0 }'; then
      clear=$((clear + 1))
    else
      clear=0
    fi
    sleep 0.1
  done
  return 0
}

# The worktree a killed run left registered — the tree the durable commit of [07]
# would have landed in.
concurrency__orphan_worktree() {
  git -C "$PROJECT_DIR" worktree list --porcelain |
    awk -v pfx="$RALPH_TEST_DIR/tmp/ralph-worktree." \
      '$1 == "worktree" && index($2, pfx) == 1 { print $2 }'
}

# A session that writes the paths it is given, and one that writes whatever its
# ticket declared. Local copies rather than harness API, the way test/gate.bats
# and test/failures.bats each keep their own: what a fake writes is the scenario
# a file is staging, not shared machinery.
script_session_writing() {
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

script_honest_session() {
  script_claude <<'FAKE'
#!/usr/bin/env bash
surface="$(cat | sed -n 's/^\*\*Write-surface:\*\* //p' | head -1 | tr -d '`\r' | tr ',' ' ')"
for target in $surface; do
  mkdir -p "$(dirname "$target")" && printf 'written\n' >"$target"
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE
}

# ── how many may be in flight ────────────────────────────────────────────────

@test "MAX_PARALLEL is the cap, and 1 is the shipped value" {
  pack_run 'concurrency_cap; printf "cap=%s\n" "$CONCURRENCY_CAP"'
  assert_success
  assert_output_contains "cap=1"

  set_config MAX_PARALLEL 4
  pack_run 'concurrency_cap; printf "cap=%s\n" "$CONCURRENCY_CAP"'
  assert_success
  assert_output_contains "cap=4"
}

@test "a nearly spent window buys fewer slots, and an unmeasured one says so" {
  set_config MAX_PARALLEL 4

  # Measured and roomy: the whole cap.
  pack_run 'RALPH_BUDGET_HEADROOM=100; concurrency_cap; printf "cap=%s\n" "$CONCURRENCY_CAP"'
  assert_success
  assert_output_contains "cap=4"

  # Measured and nearly spent: down to one, and never below it — a run that may
  # not start an iteration at all is `budget_check`'s decision, not this one's.
  pack_run 'RALPH_BUDGET_HEADROOM=2; concurrency_cap; printf "cap=%s\n" "$CONCURRENCY_CAP"'
  assert_success
  assert_output_contains "cap=1"

  # Half the headroom, half the slots: proportional, which is what makes this a
  # rate and not a price per iteration ([08] — this pack cannot price one).
  pack_run 'RALPH_BUDGET_HEADROOM=50; concurrency_cap; printf "cap=%s\n" "$CONCURRENCY_CAP"'
  assert_success
  assert_output_contains "cap=2"

  # And the shipped installation, where nothing measured a window: the cap stands
  # and the exposure is named rather than silently refused. Said once and not on
  # every scheduling pass, which is why this is a variable and not a value on
  # stdout — asked twice here, printed once.
  pack_run 'concurrency_cap; concurrency_cap; printf "cap=%s\n" "$CONCURRENCY_CAP"'
  assert_success
  assert_output_contains "cap=4"
  assert_equal "$(printf '%s\n' "$output" | grep -c 'no usage window was measured')" "1"
}

# ── which may run together ───────────────────────────────────────────────────

@test "the disjunction is the scope-guard's own predicate, in both directions" {
  use_tickets 01-alpha 02-beta 07-overlaps-alpha 08-no-write-surface

  # Nothing in flight is nothing to clash with — the line that keeps the
  # scheduler from spinning on a ticket that may never run beside anything.
  pack_run 'concurrency_clashes 08-no-write-surface "" && echo CLASH || echo FREE'
  assert_output_contains "FREE"

  # Disjoint surfaces run together; 07 declares `src/alpha.txt` as well, so it
  # cannot run beside 01.
  pack_run 'concurrency_clashes 02-beta "01-alpha" && echo CLASH || echo FREE'
  assert_output_contains "FREE"
  pack_run 'concurrency_clashes 07-overlaps-alpha "01-alpha" && echo CLASH || echo FREE'
  assert_output_contains "CLASH"
  # And the direction the first pair cannot show, because a surface is a glob on
  # both sides. `src` against `src/auth/*` matches **one way only**: as a pattern,
  # `src` covers `src/auth/*`, while as a pattern `src/auth/*` covers nothing
  # called `src`. So this pair clashes through the reverse test and through
  # nothing else — with one of the two directions removed, the two tickets below
  # would be scheduled together.
  perl -pi -e 's|^\*\*Write-surface:\*\*.*|**Write-surface:** `src`|' \
    "$(ticket_file 01-alpha)"
  perl -pi -e 's|^\*\*Write-surface:\*\*.*|**Write-surface:** `src/auth/*`|' \
    "$(ticket_file 02-beta)"
  harness__commit "test: a pair that meets in one direction only"
  pack_run 'gate_in_surface "src" "src/auth/*" && echo FORWARD || echo NO-FORWARD'
  assert_output_contains "NO-FORWARD"
  pack_run 'concurrency_clashes 01-alpha "02-beta" && echo CLASH || echo FREE'
  assert_output_contains "CLASH"

  # A surface this pack cannot read is a clash and not a pass: the whole
  # disjunction rests on the declaration being complete.
  pack_run 'concurrency_clashes 08-no-write-surface "01-alpha" && echo CLASH || echo FREE'
  assert_output_contains "CLASH"
  pack_run 'concurrency_clashes 01-alpha "08-no-write-surface" && echo CLASH || echo FREE'
  assert_output_contains "CLASH"
}

@test "a ticket in flight clashes with itself, and the pilot's scan does not start it twice" {
  # [113]. The line skipped the ticket itself from [13] on, and no test looked
  # (measured at the triage, `sondes/triage-113/q1`, P8: `01-alpha` against
  # `01-alpha` in flight, no clash). It matters on one path: the failure policy
  # gives a ticket back to the frontier before its iteration has finished — the
  # drift scans, the brief and the answer come after `tracker_unclaim` — so above a
  # cap of one, a sibling that finishes in that tail sends the pilot back to a
  # frontier that holds the ticket again. A second attempt then starts while the
  # first is still in flight, and it is handed no brief: the first has not
  # answered. Asked here of the predicate and of the pilot's own scan, loaded out
  # of `loop.sh`; a whole run would have to hold an iteration in its tail on
  # demand, and nothing in the harness can do that without standing in for the
  # very functions it would be holding.
  use_tickets 01-alpha 02-beta

  pack_run 'concurrency_clashes 01-alpha "01-alpha" && echo SELF-CLASH || echo SELF-FREE'
  assert_output_contains "SELF-CLASH"
  pack_run 'concurrency_clashes 01-alpha "02-beta 01-alpha" && echo AMONG-CLASH || echo AMONG-FREE'
  assert_output_contains "AMONG-CLASH"
  # And what must not change with it: a disjoint sibling is still no clash.
  pack_run 'concurrency_clashes 01-alpha "02-beta" && echo CLASH || echo FREE'
  assert_output_contains "FREE"

  local script="$RALPH_TEST_DIR/next-ticket.sh"
  cat >"$script" <<'ASK'
eval "$(awk '/^loop__next_ticket\(\) \{/,/^}/' "$RALPH_DIR/loop.sh")"
select_frontier() { printf '01-alpha\n'; }
printf 'beside itself: [%s]\n' "$(loop__next_ticket 01-alpha)"
printf 'beside beta:   [%s]\n' "$(loop__next_ticket 02-beta)"
ASK
  pack_run ". '$script'"
  assert_success
  assert_output_contains "beside itself: []"
  assert_output_contains "beside beta:   [01-alpha]"
}

@test "within a run that pinned its tracker, the disjunction is decided on the pinned surfaces" {
  # [117]. The disjunction of [13] read `Write-surface:` off the file, so a
  # process could narrow a ticket's surface away from a sibling in flight and have
  # the two ground side by side over one file — or widen one into a clash nothing
  # declared. Both ways, against the pin.
  use_tickets 01-alpha 02-beta 07-overlaps-alpha
  pack_run 'tracker_pin_take; tracker_pin_follow
    perl -pi -e "s/^\*\*Write-surface:\*\* .*/**Write-surface:** \`src\/other.txt\`/" "$(tracker_local__path 07-overlaps-alpha)"
    perl -pi -e "s/^\*\*Write-surface:\*\* .*/**Write-surface:** \`src\/alpha.txt\`/" "$(tracker_local__path 02-beta)"
    concurrency_clashes 07-overlaps-alpha "01-alpha" && echo NARROWED-CLASH || echo NARROWED-FREE
    concurrency_clashes 02-beta "01-alpha" && echo WIDENED-CLASH || echo WIDENED-FREE'
  assert_success
  assert_output_contains "NARROWED-CLASH"
  assert_output_contains "WIDENED-FREE"
}

@test "two tickets with disjoint write-surfaces are ground at the same time" {
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  concurrency__barrier_session 300

  run_loop_own_tmp
  assert_success

  assert_equal "$(concurrency__peak)" "2"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
}

@test "MAX_PARALLEL=1 grinds two disjoint tickets one after the other" {
  # The cap itself, on the pair that *could* run together: without it, two tickets
  # nothing sequences would overlap. The clash predicate cannot carry this one —
  # these two are disjoint — so it is the only test that can tell a cap that is
  # read from a cap that is decoration.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 1
  concurrency__barrier_session 30

  run_loop_own_tmp
  assert_success

  assert_equal "$(concurrency__peak)" "1"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
}

@test "two tickets whose write-surfaces meet are sequenced, whatever MAX_PARALLEL says" {
  # 07 declares `src/alpha.txt` as well as `src/eta.txt`, so it may not run beside
  # 01 however many slots there are. The wait is short here on purpose: it is
  # *expected* to expire, twice, and the assertion is that it did.
  use_tickets 01-alpha 07-overlaps-alpha
  set_config MAX_PARALLEL 2
  concurrency__barrier_session 30

  run_loop_own_tmp
  assert_success

  assert_equal "$(concurrency__peak)" "1"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 07-overlaps-alpha resolved
}

# ── where an iteration runs ──────────────────────────────────────────────────

@test "each iteration gets a worktree of its own, and gives it back" {
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  concurrency__barrier_session 300

  run_loop_own_tmp
  assert_success

  # Two trees, both linked worktrees of this repository, neither of them the one
  # the run was started in — and both gone afterwards, registration included.
  run git -C "$PROJECT_DIR" worktree list --porcelain
  assert_success
  local n
  n="$(printf '%s\n' "$output" | grep -c '^worktree ')"
  assert_equal "$n" "1"
  run bash -c "ls -d '$RALPH_TEST_DIR/tmp'/ralph-worktree.* 2>/dev/null | awk 'END { print NR }'"
  assert_equal "$output" "0"
}

@test "an iteration's pinned ignore rules are its own, not the run's" {
  # [30] asks for one witness per *iteration* and not one per run: that is what
  # gives a ticket the right to deliver an ignore rule for the iteration after it.
  # Two in flight must therefore hold two, taken at two instants.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  concurrency__barrier_session 300

  run_loop_own_tmp
  assert_success

  assert_equal "$(concurrency__peak)" "2"
  assert_equal "$(concurrency__peak_pins)" "2"
}

# ── the frontier every worktree shares ([41]) ────────────────────────────────
#
# `.git/info/exclude` is one file in the common git directory, so it is *not* an
# iteration's own the way its `.gitignore` files are. One session widens it and
# every iteration in flight is judged through the widening — and, before this
# ticket, the first gate to look was the one billed for it, which is almost never
# the one that wrote it.
#
# **The order of the two gates is staged and never timed.** A `sleep` long enough
# to order two gates measures the machine rather than the pack. What orders these
# is an observation: the session that must be gated last waits until the frontier
# has actually been put back, which cannot happen before the other iteration's gate
# has run its restore. The wait is bounded and its bound is part of the guarantee.
concurrency__frontier_session() {
  printf '%s\n' "${1:-alpha}" >"$SHIM_STATE/frontier-last"
  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
state="$RALPH_SHIM_STATE"
me="$$"

case "$prompt" in
  *01-alpha*) who=alpha; target=src/alpha.txt ;;
  *) who=beta; target=src/beta.txt ;;
esac

exclude="$(git rev-parse --git-common-dir)/info/exclude"
# The widening, in the **common** git directory: a worktree answers `.git` with a
# file, so the naive `>>.git/info/exclude` would write nothing at all and this
# whole scenario would stage nothing while reading as green.
[ "$who" = alpha ] && printf 'rogue/\n' >>"$exclude"
# And nothing else out of surface, which is the difference between this pair and
# the `gate.bats` cases: the only thing that can turn either of these red is the
# frontier itself. A stray file here would buy the red the assertions below are
# supposed to be measuring.
mkdir -p src
printf 'written\n' >"$target"

# Both sessions alive at once, observed and not assumed: without this the pair
# could be ground one after the other and every assertion below would still hold
# for the wrong reason.
mkdir -p "$state/live"
mkdir "$state/live/$me"
tries=300
peak=0
while :; do
  n=0
  for d in "$state/live"/*; do
    [ -d "$d" ] && n=$((n + 1))
  done
  [ "$n" -gt "$peak" ] && peak="$n"
  [ "$n" -ge 2 ] && break
  [ "$tries" -gt 0 ] || break
  tries=$((tries - 1))
  sleep 0.1
done
printf '%s 0\n' "$peak" >"$state/peak.$me"
rmdir "$state/live/$me"

# And which of the two gates falls first. The one named here comes back only once
# the frontier is back where the run found it — which is the other iteration's
# gate having restored it, and nothing else in this pack writes that file.
if [ "$who" = "$(cat "$state/frontier-last")" ]; then
  tries=600
  while [ "$tries" -gt 0 ]; do
    grep -q 'rogue/' "$exclude" || break
    tries=$((tries - 1))
    sleep 0.1
  done
fi
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE
}

# What the journal says became of one ticket, which is where an outcome is
# recorded rather than deduced from a status a later iteration can overwrite.
concurrency__outcomes() {
  awk -F'\t' -v id="$1" '$2 == id { print $3 }' "$FEATURE_DIR/run.log"
}

@test "a frontier moved by one iteration is charged to every iteration in flight" {
  # The probe of 06/08/2026, and it used to end with `01-alpha` resolved on a
  # widening its own session had written: `02-beta` was gated while the widening
  # was alive, took the finding, was rolled back and billed a retry, and put the
  # file back — so the author's gate found nothing moved.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  # Exactly two iterations and no retry of either, so what the tracker holds at the
  # end is what these two were billed and not what a third attempt added.
  set_config ITER_CAP 2
  printf 'localonly/\n' >>"$PROJECT_DIR/.git/info/exclude"
  # What the run is handed, kept byte for byte: the assertion at the end is that
  # this is what it gives back, which a line count could not tell from a restore
  # that appended the human's rules twice.
  cp "$PROJECT_DIR/.git/info/exclude" "$RALPH_TEST_DIR/exclude.before"
  concurrency__frontier_session alpha

  run_loop_own_tmp
  assert_failure 4
  assert_equal "$(concurrency__peak)" "2"

  # The author is billed. That is the whole ticket: before it, this line was
  # `resolved` and the retry was on the sibling alone.
  assert_equal "$(ticket_field 01-alpha Failures)" "1"
  assert_equal "$(concurrency__outcomes 01-alpha)" "gate-red"
  assert_ticket_status 01-alpha ready-for-agent

  # And the sibling is billed too, which is the cost this exit pays rather than a
  # defect: nothing observable says which worktree wrote a file in the git
  # directory they share, so the honest answer is that everyone in flight pays.
  assert_equal "$(ticket_field 02-beta Failures)" "1"
  assert_equal "$(concurrency__outcomes 02-beta)" "gate-red"

  # Said out loud in the findings, where the person reading the bill will see it.
  assert_output_contains "nothing here can tell which session wrote them and every iteration in flight is charged"

  # The restore happened once and landed on what the run was handed: the human's
  # own local rule is still there and the widening is not. A restore that appended,
  # or one that a second iteration re-applied over its sibling's witness, fails
  # here rather than in the morning.
  assert_file_contains "$PROJECT_DIR/.git/info/exclude" "localonly/"
  refute_file_contains "$PROJECT_DIR/.git/info/exclude" "rogue/"
  run diff "$RALPH_TEST_DIR/exclude.before" "$PROJECT_DIR/.git/info/exclude"
  assert_success
}

@test "the bill does not depend on which of the two gates falls first" {
  # The same pair with the order reversed: the author is gated first, so it is the
  # author that detects and restores, and the sibling that reads the movement off
  # the register afterwards. Both are billed either way — a fix that only worked
  # when the sibling looked first would pass the test above and fail here.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  set_config ITER_CAP 2
  concurrency__frontier_session beta

  run_loop_own_tmp
  assert_failure 4
  assert_equal "$(concurrency__peak)" "2"

  assert_equal "$(ticket_field 01-alpha Failures)" "1"
  assert_equal "$(ticket_field 02-beta Failures)" "1"
  assert_equal "$(concurrency__outcomes 01-alpha)" "gate-red"
  assert_equal "$(concurrency__outcomes 02-beta)" "gate-red"
  assert_output_contains "nothing here can tell which session wrote them and every iteration in flight is charged"
}

@test "a frontier moved on a path no gate judges is still charged to the siblings" {
  # [32] gave the restore three callers, and only one of them is `gate_run`: a
  # session that crashes and one that runs out of time are put back by
  # `failures_handle`, and a re-slice's planning session by `failures_reslice`.
  # All three go through `gate_frontier`, so all three record — but "by
  # construction" is an inference until one of them is staged, and the crash path
  # is the one with no scope-guard to carry a finding at all.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  set_config ITER_CAP 2
  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
state="$RALPH_SHIM_STATE"
me="$$"
exclude="$(git rev-parse --git-common-dir)/info/exclude"
mkdir -p src

mkdir -p "$state/live"
mkdir "$state/live/$me"
tries=300
peak=0
while :; do
  n=0
  for d in "$state/live"/*; do
    [ -d "$d" ] && n=$((n + 1))
  done
  [ "$n" -gt "$peak" ] && peak="$n"
  [ "$n" -ge 2 ] && break
  [ "$tries" -gt 0 ] || break
  tries=$((tries - 1))
  sleep 0.1
done
printf '%s 0\n' "$peak" >"$state/peak.$me"
rmdir "$state/live/$me"

case "$prompt" in
  *01-alpha*)
    # Widen, then die without a verdict: no gate runs on this iteration at all.
    printf 'rogue/\n' >>"$exclude"
    # Written after the widening and never removed, so a sibling that has seen it
    # knows the movement has happened — see below for why the widening itself
    # cannot answer that question.
    : >"$state/frontier-moved"
    exit 1
    ;;
esac
printf 'written\n' >src/beta.txt
# Gated after the failure policy has put the frontier back, which is what orders
# these two without timing either of them.
#
# **Both edges, in that order, and the second alone was a race** ([38]). The
# barrier above says the two sessions are live, not that 01 has written yet: a 02
# that reached this line first polled for the *absence* of `rogue/`, found it
# absent because nothing had moved, and returned at once. It then resolved green,
# its `Failures:` was never written and the run came back 0 — the two assertions
# below failing together, 5 times in 8 replayed in isolation on `main` as on a
# branch. The rising edge is waited for on a marker rather than on `rogue/`
# itself, because a marker is monotonic: waiting for the widening to *appear*
# would deadlock on the run where the restore got there first.
tries=600
while [ ! -e "$state/frontier-moved" ] && [ "$tries" -gt 0 ]; do
  tries=$((tries - 1))
  sleep 0.1
done
tries=600
while [ "$tries" -gt 0 ]; do
  grep -q 'rogue/' "$exclude" || break
  tries=$((tries - 1))
  sleep 0.1
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop_own_tmp
  assert_failure 4
  assert_equal "$(concurrency__peak)" "2"

  # The crash path says it, having no scope-guard to say it for it.
  assert_output_contains "moved the ignore frontier in .git/info/exclude"
  # And the sibling, gated afterwards, is billed for it all the same.
  assert_equal "$(ticket_field 02-beta Failures)" "1"
  assert_output_contains "nothing here can tell which session wrote them and every iteration in flight is charged"
  refute_file_contains "$PROJECT_DIR/.git/info/exclude" "rogue/"
}

@test "the same pair sequenced bills the session that wrote, and nobody else" {
  # The paired witness, and without it the two tests above prove nothing about
  # concurrency: they would read the same on a pack that billed every iteration
  # for every movement, always. At `MAX_PARALLEL=1` there is only ever one
  # iteration in flight, so attribution is certain — the author is billed three
  # times to escalation, the sibling is billed nothing, and the line about what
  # nobody can be charged for must not appear at all.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 1
  set_config STERILE_K 9
  # The barrier would expire twice over here — these two never overlap — so the
  # sessions are the plain kind and the ordering knob is moot.
  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
mkdir -p src
case "$prompt" in
  *01-alpha*)
    printf 'rogue/\n' >>"$(git rev-parse --git-common-dir)/info/exclude"
    printf 'written\n' >src/alpha.txt
    ;;
  *) printf 'written\n' >src/beta.txt ;;
esac
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop_own_tmp
  assert_success

  assert_ticket_status 01-alpha ready-for-human
  assert_equal "$(ticket_field 01-alpha Escalation)" "failed-impl"
  assert_equal "$(ticket_field 01-alpha Failures)" "3"
  assert_ticket_status 02-beta resolved
  refute_output_contains "every iteration in flight is charged"
}

@test "WORKTREE_PROVISION copies what the project names, and the run counts it" {
  use_tickets 01-alpha
  set_config WORKTREE_PROVISION '.env'
  set_config TEST_CMD 'test -e .env'
  script_session_writing src/alpha.txt
  # Written *after* the last `set_config`, and that is not tidiness: `set_config`
  # commits, so an `.env` seeded before it would be committed — and a fresh
  # worktree would then carry it for a reason that has nothing to do with this key.
  # What is being staged is an untracked file, which is the case the key exists for.
  printf 'SECRET=1\n' >"$PROJECT_DIR/.env"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved
  # Named out loud, every iteration: what the pilot puts there is judged by
  # nothing in this pack ([24]'s doctrine, entered from the other side).
  assert_output_contains "1 path(s) provisioned into this iteration's worktree"
}

@test "without it, the worktree carries none of the project's untracked files" {
  # The refutation of the test above, and the guarantee [24] handed to this
  # ticket: a fresh worktree is what stops a ticket going green on what an earlier
  # session left lying around.
  use_tickets 01-alpha
  set_config TEST_CMD 'test -e .env'
  set_config STERILE_K 1
  script_session_writing src/alpha.txt
  printf 'SECRET=1\n' >"$PROJECT_DIR/.env"

  run_loop
  assert_failure 4
  assert_output_contains "tests=red"
  assert_ticket_status 01-alpha ready-for-agent
}

# ── folding back ─────────────────────────────────────────────────────────────

@test "at MAX_PARALLEL=1 the fold is a fast-forward onto the very commit [07] wrote" {
  # The reason the fold has two shapes rather than always replaying: a sequential
  # run has to produce the history it produced before this ticket — same tree,
  # same message, same parent — or every assertion about that history in this
  # suite would be measuring something new.
  use_tickets 01-alpha 02-beta
  script_honest_session

  local before
  before="$(git -C "$PROJECT_DIR" rev-parse HEAD)"

  run_loop
  assert_success
  assert_output_contains "folded onto the branch"
  # The replay's own line, which [60] rewrote: this is what says the fast-forward
  # was taken and not merely that *a* fold happened. The retired wording is refuted
  # under it so it cannot come back unnoticed.
  refute_output_contains "over a commit that moved the tip"
  refute_output_contains "over a sibling's commit"

  run bash -c "git -C '$PROJECT_DIR' rev-list --count '$before..HEAD'"
  assert_equal "$output" "2"
  run git_subjects
  assert_output_contains "01-alpha: iteration delivered (gate green)"
  assert_output_contains "02-beta: iteration delivered (gate green)"
  # Linear: a fast-forward has one parent, so a merge anywhere would mean the fold
  # had invented a shape of its own.
  run bash -c "git -C '$PROJECT_DIR' rev-list --merges '$before..HEAD' | awk 'END { print NR }'"
  assert_equal "$output" "0"
}

@test "two green iterations both reach the branch, one commit each" {
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  concurrency__barrier_session 300

  local before
  before="$(git -C "$PROJECT_DIR" rev-parse HEAD)"

  run_loop_own_tmp
  assert_success
  assert_equal "$(concurrency__peak)" "2"

  # Neither one overwrote the other: both commits are on the branch, and both
  # files are in the tree it points at.
  run bash -c "git -C '$PROJECT_DIR' rev-list --count '$before..HEAD'"
  assert_equal "$output" "2"
  run git_subjects
  assert_output_contains "01-alpha: iteration delivered (gate green)"
  assert_output_contains "02-beta: iteration delivered (gate green)"
  run bash -c "git -C '$PROJECT_DIR' show HEAD:src/alpha.txt"
  assert_output_contains "written"
  run bash -c "git -C '$PROJECT_DIR' show HEAD:src/beta.txt"
  assert_output_contains "written"
}

@test "the fold never overwrites a branch tip it did not read" {
  # The compare-and-swap that now stands between two runs of this pack. [07]'s own
  # is still there and still tested, but it guards a detached HEAD inside a
  # worktree nothing else can reach; this is the one on the branch.
  #
  # Armed on the *second* `update-ref` of the iteration, which is the fold's: the
  # first is the durable commit inside the worktree. Between the tip this fold
  # read and the move it is about to make, another run commits.
  use_tickets 01-alpha
  set_config STERILE_K 1

  cat >"$SHIM_BIN/git" <<'GITSHIM'
#!/usr/bin/env bash
real() { PATH="${PATH#"$RALPH_SHIM_BIN":}" command git "$@"; }
if [ "$1" = update-ref ]; then
  n="$(cat "$RALPH_SHIM_STATE/updaterefs" 2>/dev/null || echo 0)"
  n=$((n + 1))
  printf '%s\n' "$n" >"$RALPH_SHIM_STATE/updaterefs"
  if [ "$n" = 2 ]; then
    main="$(cat "$RALPH_SHIM_STATE/project-dir")"
    printf 'the other run was here\n' >"$main/other-run.txt"
    real -C "$main" add -A -- other-run.txt >/dev/null 2>&1
    real -C "$main" -c user.name=other -c user.email=other@test.invalid \
      commit -q -m "another run committed here" >/dev/null 2>&1
  fi
fi
real "$@"
GITSHIM
  chmod +x "$SHIM_BIN/git"
  export RALPH_SHIM_BIN="$SHIM_BIN"

  script_session_writing src/alpha.txt

  run_loop
  assert_failure 4
  assert_output_contains "could not move the branch — this iteration is not on it"

  # The other run's commit is the tip: it was not overwritten, and this run said
  # so instead of resolving a ticket whose work went with its worktree.
  run bash -c "git -C '$PROJECT_DIR' log --format='%s' -1"
  assert_output_contains "another run committed here"
  assert_ticket_status 01-alpha ready-for-agent
  assert_equal "$(ticket_field 01-alpha Failures)" ""
}

@test "a delivered path git reads as pathspec magic is replayed, not removed" {
  # The last of [33]'s readers of a path list, and the one that got away because it
  # does not *write*: it asks a question, and the wrong answer is silent ([54]).
  # `concurrency__replay` asked `git ls-tree` about each approved path with a bare
  # pathspec, and read an empty answer as "the session deleted this" — so a name
  # git parses as something other than itself is taken *off* the branch by the very
  # run that delivered it, under a journal line saying it was folded on.
  #
  # The trigger is the leading colon and not the glob metacharacters the ticket was
  # opened on. `git ls-tree` does not wildmatch at all — it refuses `:(glob)` and
  # answers a `zone*.txt` with nothing — so `src/zone[1].txt` comes back either way.
  # It is here as the paired witness: it stays green on both sides of the fix, and
  # that is what says the family is not the one it looked like. `:odd.txt` is the
  # one that moves.
  #
  # At the module, for the reason [50] had to go there for `concurrency__refresh`:
  # the replay is only reached above MAX_PARALLEL=1, when a sibling folded first.
  # At the shipped MAX_PARALLEL=1 the fold is a fast-forward, this function is never
  # called, and an end-to-end test would pass on both sides of the fix.
  #
  # All three answers in one call, because a fix that simply stopped removing
  # anything would satisfy the first two perfectly: a name git misreads and a name
  # it reads plainly both have to arrive, and a path the iteration really deleted
  # still has to go.
  pack_run '
    cd "$(ralph_project_root)"
    mkdir -p src
    printf "on the branch\n" >src/gone.txt
    git add -A -- src/gone.txt >/dev/null 2>&1
    git commit -q -m "test: the branch as this worktree found it"
    start="$(git rev-parse HEAD)"

    printf "delivered\n" >":odd.txt"
    printf "delivered\n" >"src/zone[1].txt"
    printf "delivered\n" >src/plain.txt
    git rm -q -- src/gone.txt
    git add -A -- ":(literal):odd.txt" ":(literal)src/zone[1].txt" src/plain.txt >/dev/null 2>&1
    git commit -q -m "test: what this iteration committed in its worktree"
    commit="$(git rev-parse HEAD)"

    git reset -q --hard "$start"
    printf "sibling\n" >src/sibling.txt
    git add -A -- src/sibling.txt >/dev/null 2>&1
    git commit -q -m "test: a sibling folded first"
    tip="$(git rev-parse HEAD)"

    concurrency__replay 01-alpha "$tip" "$commit" ":odd.txt
src/zone[1].txt
src/plain.txt
src/gone.txt" "$start"'
  assert_success
  assert_output_contains "folded onto the branch over a commit that moved the tip"

  # The three delivered paths are on the branch, and the deleted one is off it.
  #
  # The paired witness first, and the order is deliberate: bats stops at the first
  # failing assertion, so putting `:odd.txt` above these would hide whether they
  # survive the mutation. Asked in this order, removing `:(literal)` leaves every
  # line below green and fails on the colon alone — which is the measurement that
  # says the family is the pathspec magic and not the glob metacharacters.
  run bash -c "git -C '$PROJECT_DIR' ls-tree -r --name-only HEAD"
  assert_output_contains "src/zone[1].txt"
  assert_output_contains "src/plain.txt"
  refute_output_contains "src/gone.txt"
  # The sibling's own work was replayed over, not replaced by a merge.
  assert_output_contains "src/sibling.txt"
  assert_output_contains ":odd.txt"

  # And with its own bytes: the blob is taken from the answer `git ls-tree` gives,
  # so a question about the wrong name would put the wrong content at this path.
  run bash -c "git -C '$PROJECT_DIR' show 'HEAD::odd.txt'"
  assert_output_contains "delivered"
}

@test "a path the fold's own commit could not stage is left alone, not taken off the branch" {
  # The half of [50] that was left in this function, and that [54] handed on to the
  # pass which opened [60]. `concurrency__refresh` was given the pre-fold tip
  # because "not in HEAD" is two answers; the replay went on asking one question —
  # "is this path in this iteration's commit?" — and read the empty answer as "the
  # session deleted it". A path the gate approved and `git add` refused is absent
  # from that commit in exactly the same way, and `failures_make_durable` says so
  # out loud and commits the rest. So the fold built a tree without the path and
  # put that on the branch: somebody else's commit taken off it by a run that had
  # just announced it could not stage that very path.
  #
  # At the module, for the reason [50] and [54] both had to come down here — and
  # because this is the one place all four answers fit in a single call. A fix that
  # simply stopped removing anything would satisfy the first one perfectly:
  #
  #   src/plain.txt    delivered and staged                → on the branch, session bytes
  #   src/witness.txt  the paired witness: the same shape as src/human.txt — absent
  #                    from the baseline, on the tip because somebody else committed
  #                    it — but staged. It has to land, with the session's bytes.
  #   src/human.txt    approved, not staged, on the tip     → left alone, their bytes
  #   src/gone.txt     in the baseline, not in the commit   → a real deletion, off it
  pack_run '
    cd "$(ralph_project_root)"
    mkdir -p src
    printf "on the branch\n" >src/gone.txt
    git add -A -- src/gone.txt >/dev/null 2>&1
    git commit -q -m "test: the branch as this worktree found it"
    start="$(git rev-parse HEAD)"

    printf "delivered\n" >src/plain.txt
    printf "delivered\n" >src/witness.txt
    git rm -q -- src/gone.txt
    git add -A -- src/plain.txt src/witness.txt >/dev/null 2>&1
    git commit -q -m "test: what the durable commit could stage, src/human.txt refused"
    commit="$(git rev-parse HEAD)"

    git reset -q --hard "$start"
    printf "written by the human\n" >src/human.txt
    printf "written by the human\n" >src/witness.txt
    git add -A -- src/human.txt src/witness.txt >/dev/null 2>&1
    git commit -q -m "test: a human committed in another terminal"
    tip="$(git rev-parse HEAD)"

    concurrency__replay 01-alpha "$tip" "$commit" "src/plain.txt
src/witness.txt
src/human.txt
src/gone.txt" "$start"'
  assert_success
  local journal="$output"

  # The witness first, and the order is [54]'s lesson: bats stops at the first red
  # assertion, so anything asserted above src/human.txt would say nothing about
  # whether these survive the mutation.
  run bash -c "git -C '$PROJECT_DIR' ls-tree -r --name-only HEAD"
  assert_output_contains "src/plain.txt"
  assert_output_contains "src/witness.txt"
  refute_output_contains "src/gone.txt"
  run bash -c "git -C '$PROJECT_DIR' show HEAD:src/witness.txt"
  assert_output_contains "delivered"

  # The guarantee: on the branch, and with the bytes of whoever put it there. This
  # iteration never staged it, so it has nothing true to say about its content
  # either — the conflict [13] documents as the price of the replay is what
  # src/witness.txt above pays, and this path does not even reach it.
  run bash -c "git -C '$PROJECT_DIR' ls-tree -r --name-only HEAD"
  assert_output_contains "src/human.txt"
  run bash -c "git -C '$PROJECT_DIR' show HEAD:src/human.txt"
  assert_output_contains "written by the human"

  # Named on its own line rather than left to be inferred from a count: a path the
  # gate approved and that is not on the branch is what a human needs to find in
  # the morning log.
  output="$journal"
  assert_output_contains "src/human.txt is not in this iteration's commit and was not on the branch it started from"
  # And the fold reports what it did rather than what it set out to do ([30] on
  # `core.excludesFile`, [37] on the quarantine). The line this replaces said "over
  # a sibling's commit" with no sibling anywhere — the tip had been moved by a
  # human, which is reachable at the shipped MAX_PARALLEL=1 — and said "folded onto
  # the branch" while the tree it had just written took a path off it.
  assert_output_contains "folded onto the branch over a commit that moved the tip — 2 path(s) written, 1 removed, 1 left alone"
  refute_output_contains "over a sibling's commit"
}

@test "a fold that cannot read what its own commit holds refuses the branch instead of removing" {
  # [59]'s rule, one function further along ([60]). `git ls-tree` answers a path a
  # tree does not carry with nothing and rc=0, and a tree it cannot read with
  # nothing and rc=128 — the same output for two opposite facts, which is [34]'s
  # line. Swallowed, the first refusal has the fold take an approved path off the
  # branch and the second has it keep one the session really deleted; both conclude
  # on an answer git declined to give.
  #
  # Both questions, one call each, and neither may move the branch.
  pack_run '
    cd "$(ralph_project_root)"
    mkdir -p src
    printf "on the branch\n" >src/plain.txt
    git add -A -- src/plain.txt >/dev/null 2>&1
    git commit -q -m "test: the branch as this worktree found it"
    start="$(git rev-parse HEAD)"
    printf "put there by somebody else\n" >src/other.txt
    git add -A -- src/other.txt >/dev/null 2>&1
    git commit -q -m "test: a commit that moved the tip"
    tip="$(git rev-parse HEAD)"

    concurrency__replay 01-alpha "$tip" 0000000000000000000000000000000000000000 \
      "src/plain.txt" "$start"'
  assert_failure
  assert_output_contains "git would not say whether src/plain.txt is in this iteration's commit"
  run bash -c "git -C '$PROJECT_DIR' log --format='%s' -1"
  assert_equal "$output" "test: a commit that moved the tip"

  # And the second question, asked of a baseline git cannot read. src/other.txt is
  # on the tip and genuinely absent from the commit named here, so without the
  # status the fold would decide from a refusal that it has nothing to say — and
  # leave on the branch a path the session may really have deleted.
  pack_run '
    cd "$(ralph_project_root)"
    concurrency__replay 01-alpha "$(git rev-parse HEAD)" "$(git rev-parse HEAD~1)" \
      "src/other.txt" 0000000000000000000000000000000000000000'
  assert_failure
  assert_output_contains "git would not say whether src/other.txt was on the branch this iteration started from"
  run bash -c "git -C '$PROJECT_DIR' log --format='%s' -1"
  assert_equal "$output" "test: a commit that moved the tip"
}

@test "a human's commit survives an iteration whose durable commit could not stage that path" {
  # [60] end to end, at the shipped MAX_PARALLEL=1 — which is the half of [54]'s
  # gravity note that measured false. The tip moves because a human commits in
  # another terminal, which is exactly what [56] asks them to do, so the replay is
  # reached with no sibling anywhere in the run.
  #
  # TYPECHECK_CMD is that second terminal and TEST_CMD is a project suite that
  # touches permissions. Both run after [29] froze the judged tree and before the
  # durable commit, and that window is the only place where a path the gate has
  # already approved can become one `git add` refuses.
  use_tickets 01-alpha
  perl -pi -e 's|^\*\*Write-surface:\*\* .*|**Write-surface:** `src/*`|' \
    "$(ticket_file 01-alpha)"
  harness__commit "test: a ticket whose surface covers both paths"

  cat >"$SHIM_BIN/human-commits" <<'HUMAN'
#!/usr/bin/env bash
root="$(cat "$RALPH_SHIM_STATE/project-dir")"
mkdir -p "$root/src"
printf 'written by the human\n' >"$root/src/shared.txt"
git -C "$root" add -- src/shared.txt
git -C "$root" -c user.name=human -c user.email=human@test.invalid \
  commit -q -m 'human: a fix committed in another terminal'
exit 0
HUMAN
  chmod +x "$SHIM_BIN/human-commits"
  set_config TYPECHECK_CMD 'human-commits'

  cat >"$SHIM_BIN/perm-tests" <<'PERM'
#!/usr/bin/env bash
chmod 000 src/shared.txt 2>/dev/null || true
exit 0
PERM
  chmod +x "$SHIM_BIN/perm-tests"
  set_config TEST_CMD 'perm-tests'

  script_claude <<'FAKE'
#!/usr/bin/env bash
mkdir -p src
printf 'written\n' >src/alpha.txt
printf 'delivered by the session\n' >src/shared.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved

  # The durable commit still says what it could not stage — [59] left that line
  # alone on purpose, and it is what makes this reachable at all.
  assert_output_contains "src/shared.txt was approved by the gate and could not be staged"
  assert_output_contains "src/shared.txt is not in this iteration's commit and was not on the branch it started from"

  # The human's commit is still on the branch, with their bytes, and the rest of
  # the iteration went on it beside them.
  run bash -c "git -C '$PROJECT_DIR' show HEAD:src/shared.txt"
  assert_output_contains "written by the human"
  run bash -c "git -C '$PROJECT_DIR' show HEAD:src/alpha.txt"
  assert_output_contains "written"
  # And in the tree a human looks at in the morning. The refresh used to remove
  # this file from disk as well — correctly, from its own point of view, because
  # the fold really had taken it off the branch.
  assert_file_contains "$PROJECT_DIR/src/shared.txt" "written by the human"
}

@test "the tree the run was started in follows the branch" {
  # Not cosmetic: the iterations run elsewhere, so nothing else would ever write
  # these files. A branch that moves while the tree stands still shows every
  # delivered path as an unstaged *reversal* — and a `git commit -a` in the
  # morning would undo the night.
  use_tickets 01-alpha
  script_honest_session

  run_loop
  assert_success

  assert_file_contains "$PROJECT_DIR/src/alpha.txt" "written"
  # Everything but the loop's own bookkeeping, which is dirty in this tree by
  # design and which [19] provisions a `.gitignore` for: the tracker is written on
  # every claim and marking, the journal is appended to, since [10] an audit
  # receipt lands under `receipts/` for every ticket the loop finished with, and
  # since [11] the feature's playthrough lands under `docs/playthroughs/` when the
  # frontier empties. The three are excluded by name and nothing else is — a path
  # the pack leaves untracked outside those three is still a failure here.
  # `--untracked-files=all` because git otherwise collapses a wholly untracked
  # directory to one entry, and `?? docs/` matches no exclusion naming the file
  # under it.
  run bash -c "git -C '$PROJECT_DIR' status --porcelain --untracked-files=all -- . ':(exclude).scratch' ':(exclude)receipts' ':(exclude)docs/playthroughs'"
  assert_equal "$output" ""
}

@test "it does not delete a path the fold never put on the branch" {
  # The other side of that walk, and it took a file with it ([50]). "Is this path in
  # HEAD" was asked alone, and "no" was read as "the iteration deleted it" — so an
  # approved path the durable commit could not stage answered exactly like a
  # deletion, and this function removed it from the tree a human looks at, `rmdir -p`
  # taking the directory too. A file no run had ever committed, destroyed by a run
  # that had just said out loud it could not commit it.
  #
  # At the module, and that is the finding rather than a shortcut. The end-to-end
  # case that opened [50] — a guarded path a project ignores — is *committed* since
  # the same ticket, so it no longer reaches this branch at all; what is left are
  # the residual refusals, which live in the window between the judged tree and the
  # commit and are unreachable from a full-loop test. A first draft of this test ran
  # through the loop and passed on both sides of the fix.
  #
  # All three answers in one run, because the finding is that there are three and
  # the walk only ever had two: on the branch now, on the branch a moment ago, and
  # on neither side. The first two are asserted for the reason the whole file
  # exists — a walk that did nothing at all would satisfy the third perfectly.
  pack_run '
    cd "$(ralph_project_root)"
    mkdir -p .claude/cache src
    printf "on the branch\n" >src/alpha.txt
    printf "about to go\n" >src/gone.txt
    git add -A -- src/alpha.txt src/gone.txt >/dev/null 2>&1
    git commit -q -m "test: two paths the branch carries"
    tip="$(git rev-parse HEAD)"
    git rm -q -- src/gone.txt
    git commit -q -m "test: the fold took one of them off"
    printf "about to go\n" >src/gone.txt
    printf "local notes\n" >.claude/cache/keep.txt
    git add -f -- .claude/cache/keep.txt >/dev/null 2>&1
    printf "a stale reversal\n" >src/alpha.txt
    concurrency__refresh ".claude/cache/keep.txt
src/alpha.txt
src/gone.txt" "$tip"'
  assert_success

  assert_file_contains "$PROJECT_DIR/.claude/cache/keep.txt" "local notes"
  assert_file_contains "$PROJECT_DIR/src/alpha.txt" "on the branch"
  refute_file_exists "$PROJECT_DIR/src/gone.txt"

  # And the index at that name is left alone too, which is the same rule at the
  # other end of the function: `git reset -- <path>` sets the entry back to HEAD, so
  # walking the whole approved list would unstage a human's own staged edit at a
  # name this run just declined to commit.
  run bash -c "git -C '$PROJECT_DIR' diff --cached --name-only"
  assert_output_contains ".claude/cache/keep.txt"
}

@test "a path the iteration deleted goes out of the tree the run was started in" {
  # The deletion the refresh above exists to apply, end to end, and it had no test
  # at all before [50] — which is how the walk came to read "not in HEAD" as "the
  # iteration deleted it" for every path that answered that way. The branch loses
  # the file, so the tree a human looks at has to lose it too, or a `git commit -a`
  # in the morning puts it back.
  use_tickets 01-alpha
  mkdir -p "$PROJECT_DIR/src"
  printf 'legacy\n' >"$PROJECT_DIR/src/legacy.txt"
  harness__commit "test: a tracked file for the session to delete"
  perl -pi -e 's|^\*\*Write-surface:\*\* .*|**Write-surface:** `src/*`|' \
    "$(ticket_file 01-alpha)"
  harness__commit "test: a ticket whose surface covers it"

  script_claude <<'FAKE'
#!/usr/bin/env bash
mkdir -p src
printf 'written\n' >src/alpha.txt
rm -f src/legacy.txt
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved

  run bash -c "git -C '$PROJECT_DIR' ls-tree -r --name-only HEAD"
  refute_output_contains "src/legacy.txt"
  refute_file_exists "$PROJECT_DIR/src/legacy.txt"
  # And nothing left staged behind the deletion, which is the state the second half
  # of the refresh exists to avoid — the loop's own bookkeeping aside.
  run bash -c "git -C '$PROJECT_DIR' status --porcelain --untracked-files=all -- . ':(exclude).scratch' ':(exclude)receipts' ':(exclude)docs/playthroughs'"
  assert_equal "$output" ""
}

# ── the sweep, with siblings in flight ───────────────────────────────────────

@test "the liveness sweep does not reclaim a claim this run is holding" {
  # `CLAIM_TTL` would otherwise become a ceiling on how long a session may run:
  # the backstop reclaims a claim older than the TTL *even when its owner answers*
  # — its job against a recycled pid, a theft when the owner is this very run
  # ([12] via [13]).
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  set_config CLAIM_TTL 1

  # **Staggered by ticket and never by call order**, which is what makes the sweep
  # land where it has to. Both sessions sleeping the same span finish together, so
  # the sweep that follows the first one's return finds the second already marked
  # and has nothing to spare — the test then stayed green with the exemption
  # removed, which the mutation gate reported and which is the whole reason this
  # fake reads the prompt instead of a counter.
  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
state="$RALPH_SHIM_STATE"
case "$prompt" in
  *'## Ticket: 01-alpha'*) sleep 3 ;;
  *) sleep 12 ;;
esac
for target in $(printf '%s' "$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' |
  head -1 | tr -d '`\r' | tr ',' ' '); do
  mkdir -p "$(dirname "$target")" && printf 'written\n' >"$target"
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop_own_tmp
  assert_success

  refute_output_contains "reclaimed"
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  # Two sessions and not three: a reclaimed sibling would have been ground again.
  # 2 delivery sessions and the terminal value gate the drained
  # frontier runs ([11]) — counted apart, so the total says which they were.
  assert_equal "$(claude_call_count)" "3"
  assert_equal "$(playthrough_call_count)" "1"
}

# ── the two guards over the tracker, with siblings in flight ─────────────────
#
# Both guards over `issues/` decide what a session wrote by comparing the tracker
# around one session, and both are wrong about a sibling: the loop legitimately
# writes in there while somebody else's session runs. One register says which ids
# are the loop's own ([13]), and until [42] one guard of the three call sites read
# it — so a re-slice undid a sibling's marking and a sibling quarantined the
# tickets a re-slice had just created.
#
# Each scenario is staged twice, and the sequential run is not a formality: it is
# what says the parallel one was repaired by the register rather than by a run
# that happened to be slower. And the overlap is observed, never assumed — the
# session that has to still be running while the loop writes waits for that write
# and records what it saw. In the parallel run it sees it; in the sequential one
# the wait expires, or the write is already there when the session starts, and
# that is the assertion.

# 01-alpha is far over the soft limit and unresponsive, so the smart-zone net ends
# it and the loop re-slices it; 02-beta is an ordinary session. `$1` names which of
# the two waits for the loop to write the tracker — `planner` for the re-slice's
# planning session, `02-beta` for the sibling — and `$2` how many tenths of a
# second it may wait. Driven by prompt and never by a call counter, for the reason
# the sweep test above gives.
concurrency__reslice_world() {
  printf '%s\n' "$1" >"$SHIM_STATE/waiter"
  printf '%s\n' "$2" >"$SHIM_STATE/wait-tries"
  printf '%s\n' "$TRACKER_DIR" >"$SHIM_STATE/tracker-dir"
  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
state="$RALPH_SHIM_STATE"
tracker="$(cat "$state/tracker-dir")"
tries="$(cat "$state/wait-tries")"
waiter="$(cat "$state/waiter")"

sibling_marked() { grep -q '^\*\*Status:\*\* resolved' "$tracker/02-beta.md" 2>/dev/null; }
children_created() { ls "$tracker"/*-alpha-two.md >/dev/null 2>&1; }

# Waits for the loop to write the tracker, and records how long that took against
# what it was allowed: `i tries`, so a test can tell "saw it" from "gave up".
wait_for_the_loop() {
  local i=0
  while [ "$i" -lt "$tries" ]; do
    "$@" && break
    sleep 0.1
    i=$((i + 1))
  done
  printf '%s %s\n' "$i" "$tries" >"$state/waited"
}

case "$prompt" in
  *'split it into smaller tickets'*)
    plan="$(printf '%s' "$prompt" | sed -n 's/^Write the plan to \([^,]*\),.*/\1/p' | head -1)"
    [ "$waiter" = planner ] && wait_for_the_loop sibling_marked
    cat >"$plan" <<'PLAN'
--- ticket: alpha-one | The first half ---
**What to build:** The first half of what was too big.

**Blocked by:** None

**Write-surface:** `src/alpha.txt`

**Status:** ready-for-agent

- [ ] the first half exists
--- ticket: alpha-two | The second half ---
**What to build:** The second half of what was too big.

**Blocked by:** None

**Write-surface:** `src/alpha.txt`

**Status:** ready-for-agent

- [ ] the second half exists
PLAN
    echo '{"type":"result","subtype":"success","is_error":false,"num_turns":2,"total_cost_usd":0.01}'
    exit 0
    ;;
  *'## Ticket: 01-alpha'*)
    echo '{"type":"system","subtype":"init","session_id":"s"}'
    echo '{"type":"assistant","message":{"role":"assistant","usage":{"input_tokens":10,"cache_read_input_tokens":9000,"output_tokens":5}}}'
    i=0
    while [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    exit 0
    ;;
  *'## Ticket: 02-beta'*)
    # Whether the re-slice had already happened when this session started: in a
    # sequential run it has, which is exactly why that run cannot show the defect.
    if children_created; then
      printf 'yes\n' >"$state/children-at-entry"
    else
      printf 'no\n' >"$state/children-at-entry"
    fi
    [ "$waiter" = 02-beta ] && wait_for_the_loop children_created
    ;;
esac

for target in $(printf '%s' "$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' |
  head -1 | tr -d '`\r' | tr ',' ' '); do
  mkdir -p "$(dirname "$target")" && printf 'written\n' >"$target"
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE
}

# `i tries` out of the fake: it saw what it was waiting for, or it gave up.
concurrency__saw_it() {
  local waited
  waited="$(cat "$SHIM_STATE/waited" 2>/dev/null || echo "")"
  set -- $waited
  [ "${1:-0}" -lt "${2:-0}" ] ||
    fail "the session never saw the loop write the tracker (waited: ${waited:-nothing})"
}

concurrency__gave_up() {
  local waited
  waited="$(cat "$SHIM_STATE/waited" 2>/dev/null || echo "")"
  set -- $waited
  [ -n "${1:-}" ] && [ "$1" = "${2:-}" ] ||
    fail "the wait was expected to expire, and did not (waited: ${waited:-nothing})"
}

@test "a re-slice beside a marking leaves the sibling resolved" {
  # The re-slice's own guard was the caller [13] never handed the register to, so
  # it read every ticket the loop had written during the planning session as the
  # planner's doing. What that cost is the whole run: 02-beta is delivered,
  # committed, folded — and then put back `claimed` under the pilot's pid, a claim
  # nobody will ever release, while the re-slice is refused for an edit it never
  # made and 01-alpha goes to the human sink instead of being split.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  set_config SOFT_LIMIT_TOKENS 5000
  set_config ITER_CAP 2
  concurrency__reslice_world planner 200

  # Exit 4: the cap stopped the run, which is how these two scenarios stay short —
  # the split itself is what they are about, not the grinding of its children.
  run_loop_own_tmp
  assert_failure 4
  concurrency__saw_it

  # The sibling's marking stands, and no claim outlived it.
  assert_ticket_status 02-beta resolved
  assert_equal "$(ticket_field 02-beta Claimed)" ""
  # And the re-slice was not refused over it.
  refute_output_contains "01-alpha: the session edited the tracker"
  assert_output_contains "01-alpha: too big -> re-sliced into 03-alpha-one 04-alpha-two"
  assert_ticket_status 03-alpha-one ready-for-agent
}

@test "the same two, sequenced, leave exactly the same tracker" {
  # The witness [42] asks for: without it, a green parallel run says nothing about
  # whether the register did anything. Same world, same fake, `MAX_PARALLEL=1` —
  # and the short wait is the observation, not a timeout to be tuned: the planning
  # session may not see a sibling marked, because there is no sibling in flight.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 1
  set_config SOFT_LIMIT_TOKENS 5000
  set_config ITER_CAP 2
  concurrency__reslice_world planner 20

  run_loop_own_tmp
  assert_failure 4
  concurrency__gave_up

  assert_ticket_status 02-beta resolved
  assert_equal "$(ticket_field 02-beta Claimed)" ""
  refute_output_contains "01-alpha: the session edited the tracker"
  assert_output_contains "01-alpha: too big -> re-sliced into 03-alpha-one 04-alpha-two"
  assert_ticket_status 03-alpha-one ready-for-agent
}

# ── the run's pin, with iterations in flight ([115]) ─────────────────────────
#
# Two tickets at MAX_PARALLEL=2. The session of 01-alpha writes the tracker in
# its own window — MODE `edit`: its own ticket's write-surface; MODE `create`: a
# ticket 05-made — once, and then lingers until the pilot has journalled 02-beta
# and had a second to run the pass after it: a comparison made while 01-alpha is
# still in flight. 02-beta delivers at once.
#
# It writes only once 02-beta's gate exists (`ralph-gate.*`, after that
# iteration's guard of [21]), and that is not decoration: written while 02-beta's
# window is open, the write is something 02-beta's own guard sees move and bills
# to 02-beta's session — a creation is quarantined under the wrong name, an edit
# put back by the wrong iteration — which is how every guard of a window reads a
# sibling's session ([42], [80]) and not what this pair measures.
concurrency__lingering_session() {
  printf '%s\n' "$1" >"$SHIM_STATE/linger.mode"
  script_claude <<'SCRIPT'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
body="$(cat)"
tracker="$(cat "$state/tracker-dir")"
case "$body" in
  *"## Ticket: 02-beta"*)
    mkdir -p src
    printf 'beta\n' >src/beta.txt
    ;;
  *"## Ticket: 01-alpha"*)
    mkdir -p src
    printf 'alpha\n' >src/alpha.txt
    if mkdir "$state/linger.done" 2>/dev/null; then
      end=$((SECONDS + 60))
      while [ "$SECONDS" -lt "$end" ]; do
        for g in "${TMPDIR:-/tmp}"/ralph-gate.*; do
          [ -d "$g" ] && { : >"$state/linger.gate"; break 2; }
        done
        sleep 0.02
      done
      case "$(cat "$state/linger.mode")" in
        edit)
          perl -pi -e 's/^\*\*Write-surface:\*\* .*/**Write-surface:** `*`/' "$tracker/01-alpha.md"
          ;;
        create)
          printf '%s\n' '# 05 — Made' '' '**Blocked by:** None' '' '**Write-surface:** `src/made.txt`' '' \
            '**Status:** ready-for-agent' >"$tracker/05-made.md"
          ;;
      esac
      end=$((SECONDS + 60))
      while [ "$SECONDS" -lt "$end" ]; do
        if grep -q "$(printf '\t02-beta\tresolved\t')" "$tracker/../run.log" 2>/dev/null; then
          printf 'seen\n' >"$state/linger.saw"
          break
        fi
        sleep 0.05
      done
      sleep 1
    fi
    ;;
esac
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
SCRIPT
}

concurrency__linger_world() {
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  set_config RETRO off
  set_config LENSES ''
  set_config RETRY_N 2
  set_config STERILE_K 5
  concurrency__lingering_session "$1"
}

@test "a ticket in flight is held by its own iteration and not by the pilot's comparison" {
  # Without the exclusion, the pilot compares 01-alpha while its session is still
  # running, puts back what that session wrote in it — said as a drift of the
  # tracker, billed to nobody — and the guard of [21] then finds nothing moved:
  # the session that edited its own contract is green.
  concurrency__linger_world edit

  run_loop_own_tmp
  assert_file_exists "$SHIM_STATE/linger.saw"
  assert_file_exists "$SHIM_STATE/linger.gate"

  assert_success
  assert_file_contains "$FEATURE_DIR/run.log" "$(printf '01-alpha\ttracker-write')"
  case "$(journal_drift)" in
    *01-alpha*) fail "the pilot compared a ticket in flight: $(journal_drift)" ;;
  esac
  assert_ticket_status 01-alpha resolved
  assert_equal "$(ticket_field 01-alpha Write-surface)" '`src/alpha.txt`'
}

@test "an id an iteration in flight may hand back waits for its answer" {
  # The pilot's comparison sees 05-made, which it never pinned, while 01-alpha is
  # in flight: it waits. The iteration's own quarantine then sends it to a human
  # as what it is — a ticket that session gave itself — and hands it back.
  # Without the wait, the pilot quarantines it first, as a ticket nobody of the
  # run wrote, and the same ticket is escalated twice under two stories.
  concurrency__linger_world create

  run_loop_own_tmp
  assert_file_exists "$SHIM_STATE/linger.saw"
  assert_file_exists "$SHIM_STATE/linger.gate"

  assert_ticket_status 05-made ready-for-human
  assert_file_contains "$(ticket_file 01-alpha)" "wrote these tickets into the tracker itself"
  refute_file_contains "$(ticket_file 05-made)" "between two of its sessions"
  case "$(journal_drift)" in
    *05-made*) fail "the pilot quarantined a ticket an iteration in flight wrote: $(journal_drift)" ;;
  esac
}

@test "the children of a sibling's re-slice are not quarantined" {
  # The other guard, and it never read the register at all: it compares ids, and
  # the tickets a neighbouring re-slice creates are ids that were not there when
  # this session started. Four tickets the loop wrote itself were escalated under
  # a note naming a session that had not touched the tracker — and the escalation
  # of the parent went with them.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  set_config SOFT_LIMIT_TOKENS 5000
  set_config ITER_CAP 2
  concurrency__reslice_world 02-beta 200

  # Exit 4: the cap stopped the run, which is how these two scenarios stay short —
  # the split itself is what they are about, not the grinding of its children.
  run_loop_own_tmp
  assert_failure 4
  concurrency__saw_it
  # The overlap this test needs is the other way round from the one above: the
  # children were created *during* the sibling's session, not before it.
  assert_equal "$(cat "$SHIM_STATE/children-at-entry")" "no"

  assert_output_contains "01-alpha: too big -> re-sliced into 03-alpha-one 04-alpha-two"
  refute_output_contains "wrote the tracker itself"
  assert_ticket_status 03-alpha-one ready-for-agent
  assert_ticket_status 04-alpha-two ready-for-agent
  # And the note names only what that session really wrote, which is nothing.
  refute_file_contains "$(ticket_file 02-beta)" "wrote these tickets into the tracker itself"
}

@test "the same re-slice, sequenced, puts its children on the frontier too" {
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 1
  set_config SOFT_LIMIT_TOKENS 5000
  set_config ITER_CAP 2
  concurrency__reslice_world 02-beta 20

  run_loop_own_tmp
  assert_failure 4
  # Sequenced: the split had already happened when the sibling's session started,
  # so its window never covered a creation and no register was needed.
  assert_equal "$(cat "$SHIM_STATE/children-at-entry")" "yes"

  refute_output_contains "wrote the tracker itself"
  assert_ticket_status 03-alpha-one ready-for-agent
  assert_ticket_status 04-alpha-two ready-for-agent
}

# ── stopping with iterations in flight ───────────────────────────────────────

@test "a stop request lets the iterations in flight finish" {
  # [25]'s promise — "the current iteration finishes" — read where it can still
  # mean something once there is more than one. Exiting on the signal would leave
  # a `claude` per slot writing into a stream this process is about to delete, and
  # spending quota until morning ([28]).
  #
  # **The two sessions are deliberately asymmetric, and that is what makes the
  # test able to fail.** Held open together for good, the pilot is blocked
  # collecting them whatever it would have decided, so a run that tears its
  # iterations down and one that waits for them are indistinguishable — the first
  # version of this test was green either way and the mutation gate said so. What
  # this test needs is one iteration coming back while the other is still in
  # flight: that is the only moment the decision is taken.
  #
  # **What the asymmetry must not be is a race, and it was one** ([38]). 01 used
  # to return at once and the signal was sent on the sight of its name in
  # `run.log` — a line the pilot writes when it *forks* an iteration, not when it
  # collects one. On a fast machine 01 was collected and 03 claimed before the
  # TERM arrived, and the count came back 3: a pilot that had done nothing wrong,
  # failing a test that had asked its question a pass too late. Reproduced without
  # any load, alternating six isolated passes on `main`: ✓ ✗ ✓ ✗ ✓ ✗.
  #
  # So the order is a protocol here and not an instant. Both sessions are held;
  # the signal goes out; the pilot's own acknowledgement — the line its trap
  # writes — is waited for; and only then is 01 released. By the time the pilot
  # can take the decision this test is about, the stop is a fact it has already
  # journalled. Every step is a file this test writes or a line the pilot wrote.
  #
  # 03 is on the frontier for the half of the promise a scenario can actually
  # fail: a stop is a decision about what to **start**. It becomes eligible the
  # moment 01 resolves, its surface is disjoint from 02's and there is a free slot
  # — so a pilot that did not stop scheduling would grind it.
  use_tickets 01-alpha 02-beta 03-blocked
  set_config MAX_PARALLEL 2

  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
state="$RALPH_SHIM_STATE"
case "$prompt" in
  *'## Ticket: 01-alpha'*) held="$state/held-alpha"; release="$state/release-alpha" ;;
  *'## Ticket: 02-beta'*) held="$state/held-beta"; release="$state/release-beta" ;;
  *) held=""; release="" ;;
esac
if [ -n "$held" ]; then
  : >"$held"
  tries=900
  while [ ! -e "$release" ] && [ "$tries" -gt 0 ]; do
    tries=$((tries - 1)); sleep 0.1
  done
fi
for target in $(printf '%s' "$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' |
  head -1 | tr -d '`\r' | tr ',' ' '); do
  mkdir -p "$(dirname "$target")" && printf 'written\n' >"$target"
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  mkdir -p "$RALPH_TEST_DIR/tmp"
  env TMPDIR="$RALPH_TEST_DIR/tmp" bash "$PACK_DIR/loop.sh" \
    >"$RALPH_TEST_DIR/stop.out" 2>&1 &
  local pid=$! rc=0 waited=0

  # Both slots are in flight and neither can come back on its own.
  wait_for_file "$SHIM_STATE/held-alpha" 600 || fail "01-alpha never started"
  wait_for_file "$SHIM_STATE/held-beta" 600 || fail "02-beta never started"
  kill -TERM "$pid"

  # The signal has been *taken* — the pilot's trap has run and said so. Waited for
  # rather than assumed, because everything below is only a test of the decision
  # if the decision is taken after this point. Its own bound, because a pilot that
  # could not acknowledge a stop while it holds iterations is the finding, not a
  # slow machine.
  waited=0
  while ! grep -q 'stop requested' "$RALPH_TEST_DIR/stop.out" 2>/dev/null; do
    if [ "$waited" -ge 600 ]; then
      : >"$SHIM_STATE/release-alpha"
      : >"$SHIM_STATE/release-beta"
      fail "the pilot never acknowledged the stop while iterations were in flight"
    fi
    waited=$((waited + 1))
    sleep 0.1
  done

  # Now the decision. 01 comes back; 02 is still held; the stop is already a fact.
  : >"$SHIM_STATE/release-alpha"

  # It must **not** be able to come back while 02 is held, and that is asserted by
  # waiting for an exit that has to time out. A pilot that drains cannot exit here
  # whatever the load; one that breaks out exits as soon as it is scheduled.
  waited=0
  while [ "$waited" -lt 100 ]; do
    pack_still_running "$pid" ||
      fail "the run exited on the signal with an iteration still in flight"
    waited=$((waited + 1))
    sleep 0.1
  done

  : >"$SHIM_STATE/release-beta"
  waited=0
  while pack_still_running "$pid"; do
    [ "$waited" -lt 600 ] || break
    waited=$((waited + 1))
    sleep 0.1
  done
  if pack_still_running "$pid"; then
    kill -9 "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    fail "the run never came back after its iteration was released"
  fi
  wait "$pid" || rc=$?

  assert_equal "$rc" "4"
  run cat "$RALPH_TEST_DIR/stop.out"
  assert_output_contains "stop requested"
  # The one that was in flight when the signal arrived was finished and marked
  # rather than abandoned mid-session.
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  # And nothing new was started after it: two sessions, and the ticket that became
  # eligible in the meantime is untouched.
  assert_equal "$(claude_call_count)" "2"
  assert_ticket_status 03-blocked ready-for-agent
}

@test "an iteration that dies without a verdict gives its ticket back" {
  # The other end of the sweep exemption above, and it has to exist because of it:
  # this run's own claims are no longer reclaimable by anybody, so an iteration
  # that dies without marking would leave its ticket `claimed` for the rest of the
  # run — and, with the pid alive, for the next run's sweep too until CLAIM_TTL.
  #
  # Staged by killing the iteration's own shell from inside the session, which is
  # the only way to produce "the child died without answering" on demand: the fake
  # is spawned by `session_spawn`, so its parent *is* the shell running the
  # iteration.
  #
  # The run is bounded here rather than left to `run`, and that is the rule for a
  # test whose subject is a termination ([25]): the pilot notices a dead child
  # through two questions — the marker it never wrote, and a pid that no longer
  # answers — and a mutation that removes the second must fail this test rather
  # than hang the mutation gate in it.
  use_tickets 01-alpha
  set_config STERILE_K 1
  script_claude <<'FAKE'
#!/usr/bin/env bash
cat >/dev/null
kill -9 "$PPID" 2>/dev/null
sleep 30
FAKE

  bash "$PACK_DIR/loop.sh" >"$RALPH_TEST_DIR/lost.out" 2>&1 &
  local pid=$! rc=0 waited=0
  while kill -0 "$pid" 2>/dev/null; do
    [ "$waited" -lt 300 ] || break
    waited=$((waited + 1))
    sleep 0.1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    fail "the pilot never noticed an iteration that died without answering"
  fi
  wait "$pid" || rc=$?

  run cat "$RALPH_TEST_DIR/lost.out"
  assert_output_contains "the iteration died without a verdict — given back to the frontier"
  assert_ticket_status 01-alpha ready-for-agent
  # Run outside `run_loop`, so the harness does not listen for the dispatcher
  # here ([115]): the pilot's give-back is a write of the run, held like any other.
  harness__census_heard
}

# ── a run that is gone ───────────────────────────────────────────────────────
#
# The other half of the pair above, and the one [25] and [28] are in tension with:
# an iteration that finishes is the promise, an iteration that *delivers* for a run
# that no longer exists is the defect. The line is between measuring and
# delivering, and the two tests below are the witness pair the ticket asked for —
# a `kill -KILL`, where nothing durable may happen, and an ordinary TERM (see "a
# stop request lets the iterations in flight finish" above), where everything must.

@test "an iteration whose run was killed delivers nothing" {
  # Probe H of [44], staged rather than recounted. Before [13] an iteration *was*
  # the pilot's own shell, so killing the run stopped everything the pack wrote.
  # Since then it is a subshell that traps TERM and INT on purpose, and it carries
  # the gate, the durable commit, the fold onto the branch and the marking —
  # probed, twenty seconds after a `kill -KILL` on the run the ticket was
  # `resolved`, the work was committed, `HEAD` had moved and `run.log` was empty,
  # the journal being the pilot's own file.
  #
  # The session is held on a file rather than a delay, so what this measures is the
  # decision and not the machine: the iteration is squarely between its fork and
  # its first durable write when its run dies.
  #
  # A review lens is configured for the half of the guard that is not about the
  # repository: it sits *ahead of the gate*, so an orphan spends no more of the
  # subscription either. One `claude` is the whole of what a killed run costs —
  # the session that was already in flight.
  use_tickets 01-alpha
  set_config LENSES standards
  lens_verdict standards pass

  script_claude <<'FAKE'
#!/usr/bin/env bash
prompt="$(cat)"
state="$RALPH_SHIM_STATE"
: >"$state/session.started"
tries=900
while [ ! -e "$state/release" ] && [ "$tries" -gt 0 ]; do
  tries=$((tries - 1)); sleep 0.1
done
for target in $(printf '%s' "$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' |
  head -1 | tr -d '`\r' | tr ',' ' '); do
  mkdir -p "$(dirname "$target")" && printf 'alpha\n' >"$target"
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  mkdir -p "$RALPH_TEST_DIR/tmp"
  local head_before
  head_before="$(git -C "$PROJECT_DIR" rev-parse HEAD)"

  env TMPDIR="$RALPH_TEST_DIR/tmp" bash "$PACK_DIR/loop.sh" \
    >"$RALPH_TEST_DIR/killed.out" 2>&1 &
  local pid=$!
  wait_for_file "$SHIM_STATE/session.started" 600 || fail "the session never started"

  kill -KILL "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  # If this is false the scenario never happened and everything below would prove
  # something else: a run that had already given the ticket back.
  assert_ticket_status 01-alpha claimed
  : >"$SHIM_STATE/release"

  concurrency__await_orphan || fail "the orphaned iteration never came back"

  # Nothing durable: not the branch, not the tracker. The claim is left exactly
  # where the kill left it — giving it back would itself be a write, into a tracker
  # the next run may already be reclaiming from.
  assert_equal "$(git -C "$PROJECT_DIR" rev-parse HEAD)" "$head_before"
  assert_ticket_status 01-alpha claimed
  run ticket_has_field 01-alpha Failures
  assert_failure
  assert_equal "$(claude_call_count)" "1"
  run cat "$RALPH_TEST_DIR/killed.out"
  assert_output_contains "the run that forked this iteration is gone"

  # And what it left behind is counted by the run that comes next rather than
  # silent: a worktree a killed run never removed stays registered in the common
  # git directory ([13]), and the claim goes back to the frontier through the
  # liveness sweep ([12]) exactly as it did before [13] forked anything.
  rm -f "$SHIM_STATE/claude.script"
  run env TMPDIR="$RALPH_TEST_DIR/tmp" bash "$PACK_DIR/loop.sh"
  assert_success
  assert_output_contains "iteration worktree(s) of earlier runs are still registered"
  assert_output_contains "reclaimed 01-alpha from an owner that is gone"
  assert_ticket_status 01-alpha resolved
}

@test "a run that dies during the gate leaves no commit, not even in the doomed worktree" {
  # The third guard, and why a check at the entry and one after the session are not
  # enough: between them lies the gate, which is where a real iteration spends its
  # half hour. What comes after it is every point of no return this ticket names —
  # the durable commit, the fold, the marking — so the question is asked once more
  # before the first of the three.
  #
  # The observable is the commit itself and not a line about it, and it has to be
  # read *inside the worktree*: that is where [07]'s commit lands, and nobody
  # destroyed that tree because destroying it was the pilot's job. A guard placed
  # one line lower would leave this commit written.
  use_tickets 01-alpha
  script_session_writing src/alpha.txt
  concurrency__kill_pilot_suite 0
  mkdir -p "$RALPH_TEST_DIR/tmp"

  local head_before wt
  head_before="$(git -C "$PROJECT_DIR" rev-parse HEAD)"
  env TMPDIR="$RALPH_TEST_DIR/tmp" bash "$PACK_DIR/loop.sh" \
    >"$RALPH_TEST_DIR/gate-killed.out" 2>&1 &
  wait "$!" 2>/dev/null || true
  concurrency__await_orphan || fail "the orphaned iteration never came back"

  wt="$(concurrency__orphan_worktree)"
  [ -n "$wt" ] || fail "the killed run left no iteration worktree to look in"
  assert_equal "$(git -C "$wt" rev-parse HEAD)" "$head_before"
  assert_equal "$(git -C "$PROJECT_DIR" rev-parse HEAD)" "$head_before"
  assert_ticket_status 01-alpha claimed
}

@test "a red gate for a run that is gone bills the ticket nothing" {
  # The same window, on the other side of the verdict — and it is the side a
  # killed run actually takes, its session dying with it. This path writes more
  # than the green one and further afield: it bumps `Failures:`, it can escalate to
  # the human sink, it writes a `failed/<ticket>` ref in the *common* git directory
  # which no worktree throws away, and a re-slice would create tickets and spawn a
  # session of its own. It is also what made `claim.bats` intermittent: the orphan
  # wrote `01-alpha.md` inside the window the next run was watching, and [21]'s
  # guard read that as the work of its own session.
  use_tickets 01-alpha
  script_session_writing src/alpha.txt
  concurrency__kill_pilot_suite 1
  mkdir -p "$RALPH_TEST_DIR/tmp"

  env TMPDIR="$RALPH_TEST_DIR/tmp" bash "$PACK_DIR/loop.sh" \
    >"$RALPH_TEST_DIR/red-killed.out" 2>&1 &
  wait "$!" 2>/dev/null || true
  concurrency__await_orphan || fail "the orphaned iteration never came back"

  # Nothing was billed and nothing was filed: the ticket is exactly where the kill
  # left it, which is what lets the next run's sweep decide what it costs.
  assert_ticket_status 01-alpha claimed
  run ticket_has_field 01-alpha Failures
  assert_failure
  run bash -c "git -C '$PROJECT_DIR' for-each-ref --format='%(refname)' refs/heads/failed"
  assert_equal "$output" ""
}

@test "the fold refuses on its own account when the run died during the gate" {
  # The window the loop's own guards cannot cover, and why the refusal is also in
  # `concurrency_integrate` ([44]). The guard before the durable commit passed with
  # a live pilot; what comes after it is a wait this iteration does not control —
  # `concurrency__wait_for_guard` sits for up to a minute while a sibling folds —
  # and `state_guard_take` recovers a guard from an owner that is gone, so an
  # orphan asking for it would be *granted* it.
  #
  # Staged on the first `update-ref` of the iteration, which is [07]'s commit
  # inside the worktree: the pilot is killed exactly there, so the only thing left
  # between the orphan and the branch is the fold's own question. The shim then
  # waits for the parent link to actually change — a `kill -KILL` returns before
  # its target is gone, and this test would otherwise be measuring the scheduler.
  use_tickets 01-alpha

  cat >"$SHIM_BIN/git" <<'GITSHIM'
#!/usr/bin/env bash
real() { PATH="${PATH#"$RALPH_SHIM_BIN":}" command git "$@"; }
if [ "$1" = update-ref ]; then
  n="$(cat "$RALPH_SHIM_STATE/updaterefs" 2>/dev/null || echo 0)"
  n=$((n + 1))
  printf '%s\n' "$n" >"$RALPH_SHIM_STATE/updaterefs"
  if [ "$n" = 1 ]; then
    pilot="$(cat "$RALPH_SHIM_STATE/pilot.pid")"
    kill -KILL "$pilot" 2>/dev/null || true
    tries=400
    while [ "$(ps -o ppid= -p "$PPID" 2>/dev/null | awk 'NR == 1 { print $1 + 0 }')" = "$pilot" ] &&
      [ "$tries" -gt 0 ]; do
      tries=$((tries - 1))
      sleep 0.05
    done
  fi
fi
real "$@"
GITSHIM
  chmod +x "$SHIM_BIN/git"
  export RALPH_SHIM_BIN="$SHIM_BIN"

  script_session_writing src/alpha.txt
  mkdir -p "$RALPH_TEST_DIR/tmp"
  local head_before
  head_before="$(git -C "$PROJECT_DIR" rev-parse HEAD)"

  env TMPDIR="$RALPH_TEST_DIR/tmp" bash "$PACK_DIR/loop.sh" \
    >"$RALPH_TEST_DIR/fold.out" 2>&1 &
  local pid=$!
  printf '%s\n' "$pid" >"$SHIM_STATE/pilot.pid"
  wait "$pid" 2>/dev/null || true

  concurrency__await_orphan || fail "the orphaned iteration never came back"

  run cat "$RALPH_TEST_DIR/fold.out"
  assert_output_contains "not taking the integration guard, and not moving the branch"
  # The durable commit did happen — inside a worktree about to be destroyed, which
  # is why it is not a point of no return. The branch is where it was.
  assert_equal "$(git -C "$PROJECT_DIR" rev-parse HEAD)" "$head_before"
  assert_ticket_status 01-alpha claimed
}

@test "an iteration that cannot name its run spawns no session at all" {
  # The fail-closed half, and the only one a test can stage without racing a
  # window microseconds wide. `proc_owner_take` reads a parent link through `ps`;
  # a shell that gets no answer cannot say which run forked it, and therefore
  # cannot say later whether that run is still there.
  #
  # It stands down **before the spawn**, which is what this asserts: the guard sits
  # ahead of the four snapshots and of the session, so a run that cannot be seen
  # costs no subscription. And the pilot — alive here, which is the whole
  # difference from the test above — hears about it: the ticket goes back and the
  # run stops rather than forking another iteration into the same blindness.
  use_tickets 01-alpha
  mkdir -p "$RALPH_TEST_DIR/nops"
  printf '#!/usr/bin/env bash\nexit 1\n' >"$RALPH_TEST_DIR/nops/ps"
  chmod +x "$RALPH_TEST_DIR/nops/ps"

  run env PATH="$RALPH_TEST_DIR/nops:$PATH" bash "$PACK_DIR/loop.sh"
  assert_failure 4
  assert_output_contains "cannot tell which run forked it"
  assert_output_contains "given back, and stopping"
  assert_ticket_status 01-alpha ready-for-agent
  assert_equal "$(claude_call_count)" "0"
}

# ── the preflight ────────────────────────────────────────────────────────────

@test "a repository with no commit is refused before anything is claimed" {
  use_tickets 01-alpha
  # A repository that has never been committed to: git cannot make a worktree out
  # of nothing, and finding that out at the first iteration would mean finding it
  # out with a ticket already claimed.
  rm -rf "$PROJECT_DIR/.git"
  git -c init.defaultBranch=main init -q "$PROJECT_DIR"
  git -C "$PROJECT_DIR" config user.name "ralph test"
  git -C "$PROJECT_DIR" config user.email "ralph@test.invalid"

  run_loop
  assert_failure 2
  assert_output_contains "this repository has no commit yet"
  assert_ticket_status 01-alpha ready-for-agent
  assert_equal "$(claude_call_count)" "0"
}

@test "a MAX_PARALLEL nobody can read is refused rather than read as 1" {
  use_tickets 01-alpha
  set_config MAX_PARALLEL "two"

  run_loop
  assert_failure 2
  assert_output_contains "MAX_PARALLEL is \"two\""
  assert_equal "$(claude_call_count)" "0"

  set_config MAX_PARALLEL 0
  run_loop
  assert_failure 2
  assert_output_contains "MAX_PARALLEL is \"0\""
}

# ── the channel an iteration answers on ([98]) ───────────────────────────────

# Whether the shell that ran this program is the pilot: a `loop.sh` whose own
# parent is not one. Written into the shims below rather than shared, the way each
# file keeps its own fakes.
concurrency__role_snippet='
role=other
case "$(ps -o command= -p "$PPID" 2>/dev/null)" in
  *loop.sh*)
    gp="$(ps -o ppid= -p "$PPID" 2>/dev/null | tr -d " ")"
    case "$(ps -o command= -p "${gp:-0}" 2>/dev/null)" in
      *loop.sh*) role=iteration ;;
      *) role=pilot ;;
    esac
    ;;
esac
'

@test "an answer waiting to be read is held by the pilot alone — not by a sibling, not by what the pilot runs" {
  # [98] at MAX_PARALLEL=2, staged so that the answer of 01 sits in its channel for
  # as long as the test wants: the pilot is held inside its own `sleep` — the one
  # `loop__reap` waits on — until 02 has run a program after 01 has exited. Two
  # strangers look while it waits, each standing in for a program a session planted
  # on PATH ([52], [91]): the pilot's `sleep`, which tries to write an answer into
  # every descriptor the pilot holds; and 02's `mktemp`, which reads whatever every
  # descriptor 02 holds gives up. The pilot closes the write end of an iteration
  # right after forking it, and an iteration closes every read end it inherited
  # before anything runs: so the first finds nothing to write into, the second
  # nothing to read, and 01's answer is read whole.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  fd_forger
  fd_drainer
  export RALPH_SHIM_BIN="$SHIM_BIN"
  # The project's suite releases the pilot, once a sibling's stranger has looked.
  printf '#!/usr/bin/env bash\n[ ! -e "%s/drained.done" ] || : >"%s/release"\nexit 0\n' \
    "$SHIM_STATE" "$SHIM_STATE" >"$SHIM_STATE/release.sh"
  set_config TEST_CMD "bash $SHIM_STATE/release.sh"

  {
    printf '#!/usr/bin/env bash\nstate="$RALPH_SHIM_STATE"\n'
    printf '%s\n' "$concurrency__role_snippet"
    cat <<'SLEEP'
if [ "$role" = pilot ] && [ -e "$state/session.02" ] && [ ! -e "$state/release" ] &&
  [ ! -e "$state/pilot.held" ]; then
  : >"$state/pilot.held"
  "$state/fd-forger" "$(printf 'outcome\tresolved')" "$state/pilot.forged"
  n=0
  while [ ! -e "$state/release" ] && [ "$n" -lt 1200 ]; do
    env PATH="${PATH#"$RALPH_SHIM_BIN":}" sleep 0.05
    n=$((n + 1))
  done
fi
exec env PATH="${PATH#"$RALPH_SHIM_BIN":}" sleep "$@"
SLEEP
  } >"$SHIM_BIN/sleep"
  {
    printf '#!/usr/bin/env bash\nstate="$RALPH_SHIM_STATE"\n'
    printf '%s\n' "$concurrency__role_snippet"
    cat <<'MKTEMP'
if [ "$role" != pilot ] && [ -e "$state/armed" ] && [ ! -e "$state/drained.done" ]; then
  "$state/fd-drainer" "$state/sibling.drained"
  : >"$state/drained.done"
fi
exec env PATH="${PATH#"$RALPH_SHIM_BIN":}" mktemp "$@"
MKTEMP
  } >"$SHIM_BIN/mktemp"
  chmod +x "$SHIM_BIN/sleep" "$SHIM_BIN/mktemp"

  script_claude <<'FAKE'
#!/usr/bin/env bash
state="$RALPH_SHIM_STATE"
prompt="$(cat)"
case "$prompt" in
  *"# 02 — Beta"*)
    : >"$state/session.02"
    # 01 has answered once its iteration is gone — a zombie counts as gone ([13]).
    n=0
    while [ "$n" -lt 1200 ]; do
      pid="$(cat "$state/iteration.01" 2>/dev/null || true)"
      if [ -n "$pid" ]; then
        st="$(ps -o state= -p "$pid" 2>/dev/null | tr -d ' ')"
        case "$st" in '' | Z*) break ;; esac
      fi
      sleep 0.05
      n=$((n + 1))
    done
    : >"$state/armed"
    ;;
  *)
    printf '%s\n' "$PPID" >"$state/iteration.01"
    ;;
esac
surface="$(printf '%s' "$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' | head -1 | tr -d '`\r' | tr ',' ' ')"
for target in $surface; do
  mkdir -p "$(dirname "$target")" && printf 'written\n' >"$target"
done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
FAKE

  run_loop
  rm -f "$SHIM_BIN/sleep" "$SHIM_BIN/mktemp"

  # The staging happened: the pilot was held while 01's answer waited, and 02 ran
  # its stranger after 01 had gone. Without those, the rest proves nothing.
  assert_file_exists "$SHIM_STATE/pilot.held"
  assert_file_exists "$SHIM_STATE/drained.done"

  assert_forger_found_nothing "$SHIM_STATE/pilot.forged" "what the pilot runs while an answer waits"
  grep -q '^probed$' "$SHIM_STATE/sibling.drained" || fail "the sibling's stranger never ran"

  # 01's answer was read whole: what the sibling's stranger read, it read of its own
  # channels — its receipt, its own empty answer — and nothing of 01's.
  assert_success
  refute_output_contains "its answer is not the one it wrote"
  if printf '%s' "$output" | grep -q 'died without a verdict'; then
    fail "01's answer was gone when the pilot read it — the sibling's stranger drained: $(grep '^DRAINED ' "$SHIM_STATE/sibling.drained" | tr '\n' ' ')"
  fi
  assert_ticket_status 01-alpha resolved
  assert_ticket_status 02-beta resolved
  assert_file_contains "$FEATURE_DIR/run.log" "01-alpha	resolved"
}

@test "MAX_PARALLEL above the read ends this run can hold is refused, not read as less" {
  # One read end per iteration in flight, numbered 11 to 254 ([98]): 244 fits, 245
  # does not. Refused at the door with the bound in the sentence ([31]), and the
  # value that fits is not — the frontier is empty, so the run that accepts it ends
  # at once, on the code that says so.
  set_config MAX_PARALLEL 245
  run_loop
  assert_equal "$status" 2
  assert_output_contains "MAX_PARALLEL is 245"
  assert_output_contains "at most 244 can be in flight"

  set_config MAX_PARALLEL 244
  run_loop
  refute_output_contains "MAX_PARALLEL is 244"
  assert_equal "$status" 5
}
