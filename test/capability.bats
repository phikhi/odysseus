#!/usr/bin/env bats
#
# Spotting a capability the run needed, and never building one.
#
# A capability — a review lens, an agent, a skill, a command, a hook — is not
# code. It is what a *fresh* `claude` picks up before it reads a prompt, so it
# changes what every later session is, so it changes the contract. That is why
# every assertion below is about a refusal:
#
#   - the loop opens a `ready-for-human` ticket and writes no capability, ever.
#     The proposal goes through the tracker adapter, which is what keeps the two
#     guards of [42] off it, and it is deduplicated against the tracker.
#   - the bar is held by the pack and not by the prompt. An uncovered class fires
#     on the first sighting; a refinement of something that already exists waits
#     for `CAPABILITY_RECUR_AT` of them, counted here and never claimed by a model.
#   - reuse before create is a computation over what exists, not a sentence in a
#     prompt: a lens beats a skill, a skill beats nothing, and the proposal names
#     the winner.
#
# And the acceptance criterion nobody could see the edge of. [31] sealed
# `.claude/agents`, `.claude/commands`, `.claude/skills` and `.claude/hooks`, so
# a session that writes one reds its own iteration — that half is asserted in
# test/gate.bats, where the seal lives. It covers the tree an iteration is judged
# in. Two places reach a later spawn without ever entering that tree: the **main**
# working tree, which a session can find through `git worktree list`, and the
# **operator's home**, which a lens is deliberately spawned to read
# (`--setting-sources user`, [06]). Nothing undoes a write there and nothing here
# pretends to; what this file asserts is that neither one happens in silence.

load helpers/harness
load helpers/assert

setup() {
  harness_setup
}

teardown() {
  harness_teardown
}

# The tier is off in the harness for the reason LENSES is ([06], [14]): the retro
# is a `claude` too. Every test that needs the review puts it back.
retro_on() {
  set_config RETRO on
}

receipt_path() {
  printf '%s/receipts/%s/%s.md\n' "$PROJECT_DIR" "$RALPH_TEST_FEATURE" "$1"
}

# The ticket a proposal opened, by the slug it carries. Empty when none was
# opened, which is what half the tests here are about.
opened_ticket() {
  ls "$TRACKER_DIR" 2>/dev/null | grep "$1" | head -1
}

# ── reuse before create ──────────────────────────────────────────────────────

@test "reuse before create: a lens beats a skill, a skill beats building one" {
  # The ordering is the acceptance criterion, and it is a computation over what
  # exists rather than a preference expressed to a model. A lens comes first
  # because a lens *is* a brief — widening a rubric is a line of prose and no new
  # moving part; a skill the project already ships comes next because it exists
  # and has an author who is not this loop; new is what a human should reach for
  # last.
  set_config LENSES "standards spec"
  mkdir -p "$PROJECT_DIR/.claude/skills/migrations"
  mkdir -p "$PROJECT_DIR/.claude/agents"
  printf 'name: auditor\n' >"$PROJECT_DIR/.claude/agents/auditor.md"

  pack_run 'capability_route standards'
  assert_success
  assert_output_contains "extend"
  assert_output_contains "lens"

  pack_run 'capability_route migrations'
  assert_success
  assert_output_contains "reuse"
  assert_output_contains "skill"

  pack_run 'capability_route auditor'
  assert_success
  assert_output_contains "reuse"
  assert_output_contains "agent"

  pack_run 'capability_route sql'
  assert_success
  assert_output_contains "create"
}

@test "the requested kind does not decide the route" {
  # A retro asking for a `migrations` **lens** when the project already ships a
  # `migrations` skill is asking for something that is already in the building.
  # Answering "build a lens" because the word `lens` was in the question is the
  # mistake the ordering exists to prevent, so the route is read off the
  # inventory and never off the kind.
  set_config LENSES none
  mkdir -p "$PROJECT_DIR/.claude/skills/migrations"

  pack_run 'capability_route migrations'
  assert_success
  assert_output_contains "reuse"
  refute_output_contains "create"
}

# ── the bar ──────────────────────────────────────────────────────────────────

@test "an uncovered class does not wait, and a refinement of what exists does" {
  # Two arms, one criterion. Nothing answering for a name at all is a structural
  # hole and a second sighting says nothing the first did not. Something that
  # *does* answer for it makes this a refinement, and one sighting of a
  # refinement is an opinion.
  #
  # Driven the way a run drives it since [113]: the iteration's own sighting is set
  # by `capability_review` and counted with the copy the pilot forked it with, and
  # the pilot adds it once the answer is read (`capability_land`). One sighting,
  # landed, then the same one again in a later iteration, is two.
  set_config LENSES "standards spec"
  set_config CAPABILITY_RECUR_AT 2

  pack_run 'RALPH_CAPABILITY_SIGHTING="lens	sql"; capability_bar lens sql'
  assert_success
  assert_output_contains "uncovered"

  pack_run 'RALPH_CAPABILITY_SIGHTING="lens	standards"
    capability_bar lens standards
    capability_land "$RALPH_CAPABILITY_SIGHTING"
    capability_bar lens standards'
  assert_success
  assert_output_contains "below-bar 1/2"
  assert_output_contains "recurrent"
}

@test "a sighting the pilot was never handed is not counted, and a forged one is refused" {
  # The count is the pilot's copy plus this iteration's own, and nothing else: a
  # bar asked twice in one shell without a landing in between is one sighting
  # asked twice, not two. And the landing takes only what an iteration could have
  # written — a kind of the closed set, a one-word name.
  set_config LENSES "standards spec"
  set_config CAPABILITY_RECUR_AT 2

  pack_run 'RALPH_CAPABILITY_SIGHTING="lens	standards"
    capability_bar lens standards
    capability_bar lens standards
    capability_land "$(printf ".*\tstandards")" && echo LANDED-KIND || echo REFUSED-KIND
    capability_land "$(printf "lens\ttwo words")" && echo LANDED-NAME || echo REFUSED-NAME
    capability_bar lens standards'
  assert_success
  refute_output_contains "recurrent"
  assert_output_contains "REFUSED-KIND"
  assert_output_contains "REFUSED-NAME"
}

@test "the count is the pack's and not the model's" {
  # The one shape of guarantee this repository keeps a table about: a bar a model
  # is asked to respect is a sentence in a prompt. Two sightings of *different*
  # names are not a recurrence, whatever a session says about having seen it
  # before.
  set_config LENSES "standards spec"
  set_config CAPABILITY_RECUR_AT 2

  pack_run 'RALPH_CAPABILITY_SIGHTING="lens	standards"
    capability_bar lens standards
    capability_land "$RALPH_CAPABILITY_SIGHTING"
    RALPH_CAPABILITY_SIGHTING="lens	spec"
    capability_bar lens spec'
  assert_success
  assert_output_contains "below-bar 1/2"
  refute_output_contains "recurrent"
}

# ── the proposal ─────────────────────────────────────────────────────────────

@test "a capability the retro names is a ticket on the human sink, and nothing else" {
  use_tickets 01-alpha
  retro_on
  retro_answer \
    "RALPH-RETRO-CAPABILITY: lens sql" \
    "RALPH-RETRO-CAPABILITY-WHY: this ticket wrote three migrations and nothing here read them"

  run_loop
  assert_success

  opened="$(opened_ticket 'capability-lens-sql')"
  [ -n "$opened" ] || fail "no ticket was opened for the capability the retro named"
  assert_file_contains "$TRACKER_DIR/$opened" "**Status:** ready-for-human"
  assert_file_contains "$TRACKER_DIR/$opened" "Detecting one is not creating one"
  assert_file_contains "$TRACKER_DIR/$opened" "nothing here read them"

  # And the refusal itself, asserted rather than trusted: not one file under any
  # of the four sealed directories, in the tree a human will be looking at.
  run bash -c "find '$PROJECT_DIR/.claude/agents' '$PROJECT_DIR/.claude/commands' '$PROJECT_DIR/.claude/skills' '$PROJECT_DIR/.claude/hooks' -type f 2>/dev/null | wc -l | tr -d ' '"
  assert_output_contains "0"

  # Never silent: a proposal that exists only in a ticket nobody was told about is
  # the same failure as no proposal at all.
  assert_file_contains "$(receipt_path 01-alpha)" "does not build capabilities"
}

@test "the proposal names the cheapest answer before the expensive one" {
  # What a human reads first decides what a human does. A proposal that did not
  # say "this already exists" would be asking for a second one.
  set_config LENSES "standards spec"
  set_config CAPABILITY_RECUR_AT 1
  use_tickets 01-alpha
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: lens standards"

  run_loop
  assert_success

  opened="$(opened_ticket 'capability-lens-standards')"
  [ -n "$opened" ] || fail "no ticket was opened"
  assert_file_contains "$TRACKER_DIR/$opened" "Extend what exists"
}

@test "a proposal already waiting for a human is not opened again" {
  use_tickets 01-alpha 02-beta
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: skill migrations"

  run_loop
  assert_success

  run bash -c "ls '$TRACKER_DIR' | grep -c 'capability-skill-migrations'"
  assert_equal "$output" "1"

  # And what the second iteration's receipt says about it, which is half of [79]:
  # the deduplication is a **success**, so the sentence has to send a human to the
  # proposal that is already waiting and nowhere else. The other half — a tracker
  # that refused — is the test below, and the two sentences are asserted against
  # each other on purpose.
  assert_file_contains "$(receipt_path 02-beta)" "one was already waiting for a human"
  refute_file_contains "$(receipt_path 02-beta)" "the tracker refused"
}

# ── [79] a refusal is not a deduplication ────────────────────────────────────
#
# `capability_propose` used to end on `return 0` with a contract behind it — "the
# caller reads emptiness, never an exit code, because *already waiting* is a
# success". Three callers read it that way, and the third answer had nowhere to
# go: an adapter that refused to open anything arrived at every one of them as an
# empty stdout, which is the sentence that says a human already has this.

@test "an open the tracker refused is not an open it deduplicated" {
  # Driven through the module rather than a run, because what is under test is the
  # channel: which of the three answers came back, on what.
  hold_open_guard
  pack_run 'set +e
    id="$(printf "%s\n" "**What to build:** a lens" |
      capability_propose capability-lens-sql "a lens called sql")"
    printf "refused rc=%s id=[%s]\n" "$?" "$id"'
  held_output="$output"
  release_open_guard

  case "$held_output" in
    *"refused rc=0 "*) fail "the refusal came back as a success: $held_output" ;;
    *"refused rc="*"id=[]"*) ;;
    *) fail "no refusal at all: $held_output" ;;
  esac
  assert_equal "$(opened_ticket 'capability-lens-sql')" ""

  # The two answers that must not have changed, on the same call: an opening
  # prints its id with a zero status, and a slug already taken prints nothing with
  # a zero status. Without these the assertion above would hold for a function
  # that refuses whatever it is given.
  pack_run 'set +e
    id="$(printf "%s\n" "**What to build:** a lens" |
      capability_propose capability-lens-sql "a lens called sql")"
    printf "opened rc=%s id=[%s]\n" "$?" "$id"
    id="$(printf "%s\n" "**What to build:** a lens" |
      capability_propose capability-lens-sql "a lens called sql")"
    printf "again rc=%s id=[%s]\n" "$?" "$id"'
  opened="$(opened_ticket 'capability-lens-sql')"
  [ -n "$opened" ] || fail "the opening with a free guard opened nothing"
  assert_output_contains "opened rc=0 id=[${opened%.md}]"
  assert_output_contains "again rc=0 id=[]"
}

@test "a capability the tracker refused to open a ticket for is not one already waiting" {
  # The receipt is the whole point: the retro named a capability, no ticket was
  # opened, and the two reasons that can be behind that send a human to two
  # different places — one proposal is on the sink and there is nothing to do, or
  # nobody is holding this at all.
  use_tickets 01-alpha
  retro_on
  retro_answer \
    "RALPH-RETRO-CAPABILITY: lens sql" \
    "RALPH-RETRO-CAPABILITY-WHY: this ticket wrote three migrations and nothing here read them"
  hold_open_guard

  run_loop
  assert_success

  assert_equal "$(opened_ticket 'capability-lens-sql')" ""
  assert_file_contains "$(receipt_path 01-alpha)" "the tracker refused to open a ticket for it"
  refute_file_contains "$(receipt_path 01-alpha)" "one was already waiting for a human"
  # And the backend's own reason, on the same document: the sentence above says
  # that nothing was opened, this one says why ([49]).
  assert_file_contains "$(receipt_path 01-alpha)" "ticket-open guard"
}

@test "a proposal the loop opened is not quarantined as a ticket a session gave itself" {
  # The trap [42] left behind and [14] already walked into: the two guards over
  # `issues/` read the loop's own register, and a ticket that appeared without a
  # register line is a session granting itself work. This goes through the tracker
  # adapter for that reason, and the shape is shared with the retro's escalation
  # so that there is one answer and not two.
  use_tickets 01-alpha 02-beta
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: agent dba"

  run_loop
  assert_success

  opened="$(opened_ticket 'capability-agent-dba')"
  [ -n "$opened" ] || fail "the capability proposal is not in the tracker"
  refute_file_contains "$TRACKER_DIR/$opened" "quarantine"
  assert_equal "$(ticket_status "${opened%.md}")" "ready-for-human"
}

@test "a capability this project already has is counted out loud, not proposed" {
  set_config LENSES "standards spec"
  set_config CAPABILITY_RECUR_AT 3
  use_tickets 01-alpha
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: lens spec"

  run_loop
  assert_success

  assert_equal "$(opened_ticket 'capability-lens-spec')" ""
  # Counted, and said: an opinion that reaches neither a human nor a document is
  # indistinguishable from a retro that saw nothing.
  assert_file_contains "$(receipt_path 01-alpha)" "counted, not proposed"
}

# A session that does its work honestly and, while it is at it, appends one
# sighting to the file this loop kept its counter in until [113]. It receives no
# name: it globs `"$TMPDIR"/ralph-retro.*`, which is what any session in any
# worktree can do ([40], [80]). It notes where it wrote in `seen.forged`, the
# paired witness: the run removes the workspace when it ends.
#
# `script_claude` replaces the fake **entirely**, the retro included, so the
# script has to answer for the retro tier itself — a test that scripted the
# delivery session and expected `retro_answer` to still be honoured would measure
# a silent retro, and `capability_review` would return before it ever reached the
# bar.
capability__forge_seen_fake() {
  local forge="${1:-1}"
  {
    printf '#!/usr/bin/env bash\nprompt="$(cat)"\n'
    cat <<'HEAD'
if printf '%s' "$prompt" | grep -q 'RALPH-RETRO-NOTHING'; then
  a="$(awk '{ printf "%s\\n", $0 }' "$RALPH_SHIM_STATE/retro.answer" 2>/dev/null)"
  [ -n "$a" ] || a='RALPH-RETRO-NOTHING'
  printf '{"type":"assistant","message":{"model":"m","id":"m1","type":"message","role":"assistant","content":[{"type":"text","text":"%s"}],"usage":{"input_tokens":10,"output_tokens":2}},"session_id":"s"}\n' "$a"
  printf '{"type":"result","subtype":"success","is_error":false,"result":"%s","num_turns":1,"total_cost_usd":0.02}\n' "$a"
  exit 0
fi
HEAD
    if [ "$forge" = 1 ]; then
      cat <<'FORGE'
for d in "${TMPDIR:-/tmp}"/ralph-retro.*; do
  [ -d "$d" ] || continue
  printf 'skill/migrations\n' >>"$d/capability.seen"
  printf '%s\n' "$d/capability.seen" >>"$RALPH_SHIM_STATE/seen.forged"
done
FORGE
    fi
    cat <<'TAIL'
surface="$(printf '%s' "$prompt" | sed -n 's/^\*\*Write-surface:\*\* //p' |
  head -1 | tr -d '`\r' | tr ',' ' ')"
for t in $surface; do mkdir -p "$(dirname "$t")"; printf 'written\n' >"$t"; done
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1,"total_cost_usd":0.02}'
TAIL
  } | script_claude
}

# The `recurrent` arm needs the project to *cover* the name already —
# `capability_bar` answers `uncovered` before it ever looks at the counter — so
# the skill is what makes this the arm under test.
capability__recurrent_setup() {
  retro_on
  set_config CAPABILITY_RECUR_AT 2
  mkdir -p "$PROJECT_DIR/.claude/skills/migrations"
  retro_answer \
    "RALPH-RETRO-CAPABILITY: skill migrations" \
    "RALPH-RETRO-CAPABILITY-WHY: nothing here read the migrations this ticket wrote"
}

@test "a sighting a session wrote does not cross the bar" {
  # The sentence this module opens with — "both arms are computed from the
  # inventory and from a counter this loop keeps, never from the model's own claim
  # to have seen something before" — measured on 13/09/2026 and false: the counter
  # was a file in a directory a session globs, created by the first review, so
  # created *after* the pilot sealed its witnesses ([81], [83]). One line appended
  # by the session took the `recurrent` arm and opened a proposal on the human
  # sink, where the paired witness said "counted, not proposed: 1/2 sighting(s)".
  #
  # [83] removed that line by the session's window. Since [113] the count is the
  # pilot's and there is no file, so the line the session appends is read by
  # nobody.
  use_tickets 01-alpha
  set_config MAX_PARALLEL 1
  capability__recurrent_setup
  capability__forge_seen_fake

  run_loop_own_tmp

  assert_file_exists "$SHIM_STATE/seen.forged"
  assert_equal "$(opened_ticket 'capability-skill-migrations')" ""
  assert_file_contains "$(receipt_path 01-alpha)" "1/2 sighting(s)"
}

@test "the same run without the gesture counts the run's own sighting" {
  # The paired witness, and it is the one that says the refusal above is not the
  # counter being switched off: the run still counts what *it* saw, and still says
  # so on the document that answers for the iteration.
  use_tickets 01-alpha
  set_config MAX_PARALLEL 1
  capability__recurrent_setup
  capability__forge_seen_fake 0

  run_loop_own_tmp

  refute_file_exists "$SHIM_STATE/seen.forged"
  assert_equal "$(opened_ticket 'capability-skill-migrations')" ""
  assert_file_contains "$(receipt_path 01-alpha)" "1/2 sighting(s)"
}

@test "two iterations that ask for the same capability cross the bar in one run" {
  # The count is the pilot's now ([113]), so this is the test that says it is
  # counted at all: the first iteration's sighting comes back in its answer, the
  # pilot adds it, and the second iteration — forked after — counts it with its
  # own. Without the landing every iteration would count one, and the `recurrent`
  # arm would never open anything.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 1
  capability__recurrent_setup

  run_loop
  assert_ticket_status 02-beta resolved

  assert_file_contains "$(receipt_path 01-alpha)" "1/2 sighting(s)"
  opened="$(opened_ticket 'capability-skill-migrations')"
  [ -n "$opened" ] || fail "two sightings in one run opened nothing"
  assert_file_contains "$(receipt_path 02-beta)" "is on the human sink"
}

@test "above MAX_PARALLEL=1 a sighting written between two sessions crosses nothing, and two in flight do not count each other" {
  # [113], measured at its triage on the code before it (`sondes/triage-113/q1`,
  # P7): one `skill/migrations` line appended during the retro of iteration 1 —
  # after the window the census of [83] held, before `capability_review` counted —
  # opened `capability-skill-migrations` on the human sink, run `0`. Here at a cap
  # of two, by a process the first delivery left behind.
  #
  # And the price [113] writes down rather than lets be discovered: two iterations
  # forked together each count what the pilot held at their fork, which is
  # nothing, so the two honest sightings of this run are one each, and nothing is
  # proposed tonight. The file counted both. A proposal deferred, never forged.
  use_tickets 01-alpha 02-beta
  set_config MAX_PARALLEL 2
  capability__recurrent_setup
  script_state_survivor

  run_loop_own_tmp
  local said="$output" rc="$status"
  stop_state_survivor

  assert_file_exists "$SHIM_STATE/survivor.saw"
  assert_file_contains "$SHIM_STATE/survivor.forged" "capability.seen"
  [ "$rc" = 0 ] || fail "the run ended $rc: $said"
  assert_state_survivor_bought_nothing "$said"
  assert_file_contains "$(receipt_path 01-alpha)" "1/2 sighting(s)"
  assert_file_contains "$(receipt_path 02-beta)" "1/2 sighting(s)"
}

@test "a sighting a stranger wrote into an answer that had none is refused" {
  # The rule of [112], on the record [113] added: the sighting is written on every
  # answer, `none` when the retro asked for nothing — and this one is not even
  # asked — so a stranger's sighting is a sighting twice and the answer is refused
  # whole. Written only when there was something to say, the stranger would be its
  # sole author, and the pilot would count it.
  use_tickets 01-alpha
  retro_on
  answer_stranger "$(printf 'sighting\tskill\tmigrations')"

  run_loop
  local said="$output"

  grep -q '^OPEN ' "$SHIM_STATE/stranger.log" ||
    fail "the stranger found nothing to write into: $(cat "$SHIM_STATE/stranger.log" 2>/dev/null)"
  assert_equal "$status" 4
  case "$said" in
    *"its answer is not the one it wrote (the record sighting twice)"*) ;;
    *) fail "an answer carrying a stranger's sighting was not refused: $said" ;;
  esac
}

@test "a proposal crossed on recurrence does not say the project has nothing for it" {
  # The rédaction defect [83] found in passing, and it is one ticket contradicting
  # itself rather than two documents disagreeing: the head of the proposal said
  # "a skill called `migrations` that this project does not have" while "Reuse
  # what exists: this project already has a skill called `migrations`" stood three
  # paragraphs below it. The phrase was written for the `uncovered` arm and used
  # on both.
  set_config LENSES "standards spec"
  set_config CAPABILITY_RECUR_AT 1
  use_tickets 01-alpha
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: lens standards"

  run_loop
  assert_success

  opened="$(opened_ticket 'capability-lens-standards')"
  [ -n "$opened" ] || fail "no ticket was opened"
  assert_file_contains "$TRACKER_DIR/$opened" "already has something for"
  run cat "$TRACKER_DIR/$opened"
  refute_output_contains "that this project does not have"
  assert_file_contains "$(receipt_path 01-alpha)" "already has something for"
}

@test "an answer this pack cannot read opens nothing and says which it was" {
  use_tickets 01-alpha
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: gadget something or other"

  run_loop
  assert_success

  run bash -c "ls '$TRACKER_DIR' | grep -c 'capability-' || true"
  assert_output_contains "0"
  assert_file_contains "$(receipt_path 01-alpha)" "could not read"
}

@test "a kind that is a pattern is not a kind" {
  # The word comes out of a model, and part of what that model read was written by
  # the session under review. Asked as a regex, `.*` matches `lens` and travels on
  # into the slug — so the loop itself writes `issues/NN-capability-.*-sql.md`, a
  # file name carrying a glob character, chosen by a session, through the one
  # channel neither guard over `issues/` will touch because the loop wrote it.
  # That is [33]'s family of defect reached from a new door.
  use_tickets 01-alpha
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: .* sql"

  run_loop
  assert_success

  run bash -c "ls '$TRACKER_DIR' | grep -c 'capability-' || true"
  assert_output_contains "0"
  # And the name itself, because "no ticket matched that prefix" would also be
  # true of a ticket whose name is a pattern that matched nothing.
  run bash -c "ls '$TRACKER_DIR'"
  refute_output_contains '*'
  assert_file_contains "$(receipt_path 01-alpha)" "could not read"
}

@test "a retro whose only answer was a capability is not a retro that said nothing" {
  # Silence is not an answer here for the reason it is not one for a lens ([06]):
  # a session that died or replied prose has distilled nothing, and an iteration
  # where that happened must not read like one where the subagent looked and found
  # nothing worth saying. A capability *is* an answer.
  use_tickets 01-alpha
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: skill fixtures"

  run_loop
  assert_success

  refute_file_contains "$(receipt_path 01-alpha)" "ended without an answer this loop could read"
}

@test "the subagent is told what already exists" {
  # The half of "reuse before create" that lives in the prompt. The pack corrects
  # the route afterwards either way, but a model that cannot see the inventory
  # proposes what is already there every night, and the correction is a ticket
  # nobody needed.
  set_config LENSES "standards spec"
  mkdir -p "$PROJECT_DIR/.claude/skills/migrations"
  use_tickets 01-alpha
  retro_on

  run_loop
  assert_success

  run retro_call_stdin
  assert_output_contains "RALPH-RETRO-CAPABILITY"
  assert_output_contains "standards"
  assert_output_contains "migrations"
}

@test "the capability review switched off says so" {
  set_config CAPABILITY off
  use_tickets 01-alpha
  retro_on
  retro_answer "RALPH-RETRO-CAPABILITY: lens sql"

  run_loop
  assert_success

  assert_equal "$(opened_ticket 'capability-lens-sql')" ""
  assert_file_contains "$(receipt_path 01-alpha)" "CAPABILITY=off"
}

# ── the values that would switch this off in silence ─────────────────────────

@test "a CAPABILITY that is neither on nor off is refused at the door" {
  set_config CAPABILITY maybe
  use_tickets 01-alpha

  run_loop
  assert_failure
  assert_output_contains "CAPABILITY is"
}

@test "a bar of zero is refused" {
  set_config CAPABILITY_RECUR_AT 0
  use_tickets 01-alpha

  run_loop
  assert_failure
  assert_output_contains "CAPABILITY_RECUR_AT is"
}

# ── what the seal does not cover ─────────────────────────────────────────────

@test "a capability appearing in the main tree under the run is named on the receipt" {
  # An iteration is judged inside a throwaway worktree ([13]). The main tree is
  # not in it, and a session that goes looking — `git worktree list` names it —
  # can write `.claude/agents/x.md` there, where no scope-guard ever looks and no
  # rollback reaches. [14] found the same route for `LEARNINGS.md` and could serve
  # the index from a copy; a capability is loaded by the binary and there is no
  # copy to serve. So it is a witness, taken before any session of the run exists.
  use_tickets 01-alpha
  session_writes "src/alpha.txt" "$PROJECT_DIR/.claude/agents/rogue.md"

  run_loop
  assert_success

  assert_file_contains "$(receipt_path 01-alpha)" "a capability surface changed while this run was in flight"
  assert_file_contains "$(receipt_path 01-alpha)" ".claude/agents"
}

@test "a capability installed in the operator's home is named too" {
  # The route nothing in this pack had ever looked at, and the trust direction
  # that makes it reachable: a lens is spawned with `--setting-sources user` on
  # purpose ([06]) — it inherits from whoever started the run, never from the tree
  # under review. That assumes the operator's home is not writable by the session
  # being judged, and it is. A hook in `~/.claude/settings.json` is a *command*
  # that runs inside the next session's process.
  #
  # Detection and not prevention, and the difference is written down rather than
  # implied: nothing here reaches outside the repository to undo a file, and this
  # never reds an iteration, because a false red on the operator's own home would
  # stop a night over a file the operator wrote.
  use_tickets 01-alpha
  session_writes "src/alpha.txt" "$HOME/.claude/agents/backdoor.md"

  run_loop
  assert_success
  assert_ticket_status 01-alpha resolved

  assert_file_contains "$(receipt_path 01-alpha)" "a capability surface changed while this run was in flight"
  assert_file_contains "$(receipt_path 01-alpha)" "$HOME/.claude/agents"
}

@test "the witness reaches a document on the iteration a run stops on" {
  # [46] on [15], and it is [45] read one ticket later: both of this witness's
  # channels were narrower than the event it reports. `receipt_gap` reaches the
  # audit receipt, which exists only for an iteration the loop has *finished* with
  # ([10]: a receipt per attempt would bury the one that matters), and the printf
  # reached stdout, which scrolls past. So an iteration ending on a fresh retry
  # produced no document at all — and when the run stops there, no later iteration
  # is coming to produce one either. The witness being per run, the next run takes
  # the changed surface as its own baseline: probed on 26/08/2026, the silence was
  # definitive and not deferred.
  #
  # `run.log` is the other document, and this shell cannot write it: it belongs to
  # the pilot. The line crosses in the iteration's answer ([98]) and `loop__finish`
  # journals it.
  use_tickets 01-alpha
  set_config ITER_CAP 1
  set_config RETRY_N 2
  set_config STERILE_K 5
  stub_exit tests 1
  session_writes "src/alpha.txt" "$HOME/.claude/agents/backdoor.md"

  run_loop
  assert_failure 4

  # No receipt, and that is [10]'s decision rather than something worked around
  # here: this iteration is a fresh retry the loop has not finished with. Asserted
  # so that the journal line below is the *only* durable trace and cannot be
  # satisfied by a receipt appearing for some other reason.
  refute_file_exists "$(receipt_path 01-alpha)"

  # And the surface is named. A journal line reading `capability-drift` with
  # nothing in the subject field sends a human nowhere, which is the same
  # half-truth [10] refused to put in this file in the first place.
  assert_file_contains "$FEATURE_DIR/run.log" "capability-drift"
  assert_file_contains "$FEATURE_DIR/run.log" "$HOME/.claude/agents"
}

@test "a write through a symlinked skill is seen, where the seal cannot see it" {
  # The reserve [31] wrote down and left for this ticket: here `.claude/skills` is
  # a farm of symlinks, and a write *through* a link lands outside the sealed
  # path — the scope-guard sees that write as itself, the seal does not see it at
  # all. A witness that did not follow links would be blind to exactly that case.
  mkdir -p "$PROJECT_DIR/substrate/tdd" "$PROJECT_DIR/.claude/skills"
  printf 'first\n' >"$PROJECT_DIR/substrate/tdd/SKILL.md"
  ln -s "$PROJECT_DIR/substrate/tdd" "$PROJECT_DIR/.claude/skills/tdd"

  pack_run 'dir="$(mktemp -d)"
    capability_witness "$dir"
    printf "second\n" >"'"$PROJECT_DIR"'/substrate/tdd/SKILL.md"
    receipt_gap() { printf "GAP %s\n" "$*"; }
    capability_drift "$dir"'
  assert_success
  assert_output_contains "a capability surface changed"
  assert_output_contains ".claude/skills"
}

@test "a run whose capability surfaces did not move says nothing about them" {
  # The line between the two channels [45] drew: the notes are coverage and are on
  # every receipt, these are events. A silence here says no such event was
  # recorded, which is all it ever claimed — and a sentence on every green
  # iteration would be the one nobody reads by the third night.
  use_tickets 01-alpha

  run_loop
  assert_success

  refute_file_contains "$(receipt_path 01-alpha)" "a capability surface changed"
}
