#!/usr/bin/env bats
#
# The `local` tracker adapter and the state model it carries.
#
# Everything is asserted on the markdown itself, read by the harness rather
# than by the pack: a reader shared with the implementation could not catch the
# implementation writing nonsense.

load helpers/harness
load helpers/assert

setup() {
  harness_setup
  use_tickets
}

teardown() {
  harness_teardown
}

# ── frontier ─────────────────────────────────────────────────────────────────

@test "the frontier is open, unblocked, ready-for-agent, unclaimed — min-NN first" {
  pack_run 'tracker_frontier'
  assert_success
  assert_equal "$output" "01-alpha
02-beta
07-overlaps-alpha
08-no-write-surface"
}

@test "resolving a blocker moves the blocked ticket into the frontier" {
  pack_run 'tracker_frontier'
  refute_output_contains "03-blocked"

  pack_run 'tracker_mark_resolved 01-alpha'
  assert_success
  assert_ticket_status 01-alpha resolved

  pack_run 'tracker_frontier'
  assert_output_contains "03-blocked"
  refute_output_contains "01-alpha"
}

@test "a blocker pointing at nothing keeps the ticket out of the frontier" {
  cat >"$(ticket_file 10-ghost-blocker)" <<'TICKET'
# 10 — Ghost blocker

**Blocked by:** 42

**Status:** ready-for-agent
TICKET

  pack_run 'tracker_frontier'
  assert_success
  refute_output_contains "10-ghost-blocker"
}

@test "every blocker must be resolved, not just the first" {
  cat >"$(ticket_file 11-two-blockers)" <<'TICKET'
# 11 — Two blockers

**Blocked by:** 01, 02

**Status:** ready-for-agent
TICKET

  pack_run 'tracker_mark_resolved 01-alpha; tracker_frontier'
  assert_success
  refute_output_contains "11-two-blockers"

  pack_run 'tracker_mark_resolved 02-beta; tracker_frontier'
  assert_output_contains "11-two-blockers"
}

@test "select_next_ticket takes the lowest NN, and nothing on an empty frontier" {
  pack_run 'select_next_ticket'
  assert_success
  assert_equal "$output" "01-alpha"

  pack_run 'select_frontier_count'
  assert_equal "$output" "4"

  # Resolving the frontier unblocks 03, so grind until nothing is left.
  pack_run 'while [ -n "$(tracker_frontier)" ]; do
              for t in $(tracker_frontier); do tracker_mark_resolved "$t"; done
            done
            select_next_ticket'
  assert_success
  assert_equal "$output" ""

  pack_run 'select_frontier_count'
  assert_equal "$output" "0"
}

# ── claim ────────────────────────────────────────────────────────────────────

@test "claim stamps an owner and takes the ticket out of the frontier" {
  pack_run 'tracker_claim 01-alpha pid:4242'
  assert_success

  assert_ticket_status 01-alpha claimed
  run ticket_field 01-alpha Claimed
  assert_output_contains "owner=pid:4242"
  assert_output_contains "at=20"

  pack_run 'tracker_frontier'
  refute_output_contains "01-alpha"
}

@test "a second claim on the same ticket loses" {
  pack_run 'tracker_claim 01-alpha pid:1'
  assert_success

  pack_run 'tracker_claim 01-alpha pid:2'
  assert_failure

  run ticket_field 01-alpha Claimed
  assert_output_contains "owner=pid:1"
}

@test "a claim being taken by a live picker is not stolen" {
  guard="$(ticket_file 01-alpha).guard"
  mkdir -p "$guard"
  printf '%s\n' "$$" >"$guard/pid" # this very test process: unquestionably alive

  pack_run 'tracker_claim 01-alpha pid:2'
  assert_failure
  assert_ticket_status 01-alpha ready-for-agent
  assert_equal "$(cat "$guard/pid")" "$$"
}

@test "a claim guard whose holder died is recovered" {
  bash -c 'exit 0' &
  dead=$!
  wait "$dead" 2>/dev/null || true

  guard="$(ticket_file 01-alpha).guard"
  mkdir -p "$guard"
  printf '%s\n' "$dead" >"$guard/pid"

  pack_run 'tracker_claim 01-alpha pid:2'
  assert_success
  assert_output_contains "stale claim guard"
  assert_ticket_status 01-alpha claimed

  [ ! -d "$guard" ] || fail "the guard outlived the claim"
}

@test "the claim guard is released and never shows up as a ticket" {
  pack_run 'tracker_claim 01-alpha pid:1'
  assert_success

  [ ! -d "$(ticket_file 01-alpha).guard" ] || fail "the guard outlived the claim"

  run bash -c "ls '$TRACKER_DIR' | grep -v '\.md\$' || true"
  assert_equal "$output" ""
}

@test "unclaim gives the ticket back and clears the stamp" {
  pack_run 'tracker_claim 01-alpha pid:1; tracker_unclaim 01-alpha'
  assert_success

  assert_ticket_status 01-alpha ready-for-agent
  run ticket_has_field 01-alpha Claimed
  assert_failure

  pack_run 'tracker_frontier'
  assert_output_contains "01-alpha"
}

# ── marking ──────────────────────────────────────────────────────────────────

@test "mark_escalated records a reason and leaves the AFK frontier" {
  pack_run 'tracker_claim 01-alpha pid:1; tracker_mark_escalated 01-alpha failed-impl'
  assert_success

  assert_ticket_status 01-alpha ready-for-human
  run ticket_field 01-alpha Escalation
  assert_equal "$output" "failed-impl"
  run ticket_has_field 01-alpha Claimed
  assert_failure

  pack_run 'tracker_frontier'
  refute_output_contains "01-alpha"
}

@test "mark_escalated refuses to escalate without a reason" {
  # And the refusal is a **return code**, which is what [71] is about: the caller
  # is still there afterwards. This used to be `${2:?…}`, a shell *exit*, and the
  # caller that paid for it is the drain — since [67] there is no subshell between
  # it and this operation, so it died in the middle of a sink and left with `0`,
  # the code its own header documents as "everything in it was drained".
  pack_run 'tracker_mark_escalated 01-alpha || printf "refused rc=%s\n" "$?"
printf "the caller is still here\n"'
  assert_success
  assert_output_contains "refused rc=2"
  assert_output_contains "the caller is still here"
  assert_ticket_status 01-alpha ready-for-agent
}

@test "an empty escalation reason is the sink's ordinary ticket, not a refusal" {
  # The state this pack writes itself: `capability_propose` opens every
  # capability, retro and playthrough proposal as `ready-for-human` with no
  # `Escalation:` at all, and that is the whole of the `request` desk. Until [71]
  # no verb of this interface could write it, so the drain had no way to put such
  # a ticket back the way it found it — and the empty reason is how it is
  # written: the absence of the field, the same gesture `mark_ready` makes.
  pack_run 'tracker_claim 01-alpha pid:1; tracker_mark_escalated 01-alpha ""'
  assert_success

  assert_ticket_status 01-alpha ready-for-human
  run ticket_has_field 01-alpha Escalation
  assert_failure
  run ticket_has_field 01-alpha Claimed
  assert_failure

  pack_run 'tracker_frontier'
  refute_output_contains "01-alpha"
}

@test "mark_ready re-injects an escalated ticket and clears the escalation" {
  pack_run 'tracker_mark_ready 09-escalated'
  assert_success

  assert_ticket_status 09-escalated ready-for-agent
  run ticket_has_field 09-escalated Escalation
  assert_failure

  pack_run 'tracker_frontier'
  assert_output_contains "09-escalated"
}

@test "mark_resolved clears the claim and the retry counter" {
  # The counter is a budget, not a history ([26]): a ticket that returns to the
  # frontier after a delivery returns for a new reason, with its whole budget.
  # Asserted at the adapter level as well as end to end, because it is an
  # obligation of the interface — a backend that keeps the field re-creates the
  # defect, and [18] is going to write one.
  pack_run 'tracker_claim 01-alpha pid:1
    tracker_bump_failures 01-alpha
    tracker_mark_resolved 01-alpha'
  assert_success

  assert_ticket_status 01-alpha resolved
  run ticket_has_field 01-alpha Claimed
  assert_failure
  run ticket_has_field 01-alpha Failures
  assert_failure
}

@test "bump_failures counts from zero and from an existing count" {
  pack_run 'tracker_bump_failures 01-alpha'
  assert_success
  assert_equal "$output" "1"
  run ticket_field 01-alpha Failures
  assert_equal "$output" "1"

  pack_run 'tracker_bump_failures 01-alpha'
  assert_equal "$output" "2"

  # 09 already carries Failures: 2
  pack_run 'tracker_bump_failures 09-escalated'
  assert_equal "$output" "3"
}

@test "marking preserves everything else in the ticket" {
  pack_run 'tracker_mark_resolved 07-overlaps-alpha'
  assert_success

  file="$(ticket_file 07-overlaps-alpha)"
  assert_file_contains "$file" "# 07 — Overlaps alpha"
  assert_file_contains "$file" '**Write-surface:** `src/alpha.txt`, `src/eta.txt`'
  assert_file_contains "$file" "- [ ] \`src/eta.txt\` exists."
}

# ── the remaining operations ─────────────────────────────────────────────────

@test "read_ticket returns the ticket and field reads one field" {
  pack_run 'tracker_read_ticket 01-alpha'
  assert_success
  assert_output_contains "# 01 — Alpha"
  assert_output_contains "src/alpha.txt"

  pack_run 'tracker_field 07-overlaps-alpha Write-surface'
  assert_equal "$output" '`src/alpha.txt`, `src/eta.txt`'

  pack_run 'tracker_read_ticket 99-nope'
  assert_failure
}

@test "a ticket can be addressed by number alone" {
  pack_run 'tracker_field 01 Status'
  assert_success
  assert_equal "$output" "ready-for-agent"
}

@test "open_ticket creates the next NN and lands it in the frontier" {
  pack_run 'printf "%s\n" "**What to build:** Wire the marker into the page." | tracker_open_ticket wiring "Wire the marker"'
  assert_success
  assert_equal "$output" "10-wiring"

  assert_ticket_status 10-wiring ready-for-agent
  assert_file_contains "$(ticket_file 10-wiring)" "# 10 — Wire the marker"
  assert_file_contains "$(ticket_file 10-wiring)" "Wire the marker into the page."
  assert_file_contains "$(ticket_file 10-wiring)" "**Blocked by:** None"

  pack_run 'tracker_frontier'
  assert_output_contains "10-wiring"
}

@test "append_note opens the Comments section once and appends under it" {
  pack_run 'printf "%s\n" "first note" | tracker_append_note 01-alpha'
  assert_success
  pack_run 'printf "%s\n" "second note" | tracker_append_note 01-alpha'
  assert_success

  file="$(ticket_file 01-alpha)"
  assert_file_contains "$file" "first note"
  assert_file_contains "$file" "second note"
  run bash -c "grep -c '^## Comments' '$file'"
  assert_equal "$output" "1"

  # An existing Comments section is reused, not duplicated.
  pack_run 'printf "%s\n" "third note" | tracker_append_note 09-escalated'
  run bash -c "grep -c '^## Comments' '$(ticket_file 09-escalated)'"
  assert_equal "$output" "1"
}

@test "emit_receipt writes the receipt outside the tracker" {
  pack_run 'printf "%s\n" "gate: 4 green" | tracker_emit_receipt 01-alpha'
  assert_success
  assert_equal "$output" "$PROJECT_DIR/receipts/demo/01-alpha.md"

  assert_file_contains "$PROJECT_DIR/receipts/demo/01-alpha.md" "gate: 4 green"
  refute_file_exists "$TRACKER_DIR/01-alpha.md.tmp"
}

# ── the interface itself ─────────────────────────────────────────────────────

@test "an unimplemented backend fails loudly instead of silently" {
  # A name no file in `lib/` implements, and it has to stay one: this test named
  # `github` until [18] shipped that backend, at which point it would have been
  # measuring an adapter rather than the dispatcher's refusal. The pack ships
  # `local`, `github` and `gitlab`; anything else is what a project typing a
  # backend name wrong gets.
  set_config TRACKER_BACKEND jira
  pack_run 'tracker_frontier'
  assert_failure 3
  assert_output_contains 'backend "jira" does not implement frontier'
}

# ── the rule the prompt hands a session about this tracker ───────────────────

@test "the rule names the path this backend really de-indexes, and the zone it does not" {
  # Not a comparison of two readings of the same function — what the sentence is
  # worth is measured on a run, in test/loop-happy-path.bats. What is asserted
  # here is the half that test cannot reach: that the name is *this backend's*
  # and moves with its storage, rather than a constant that happens to be right.
  pack_run 'tracker_session_rule'
  assert_success
  assert_output_contains "which are in \`.scratch/demo/issues/\`"
  assert_output_contains "Nothing else under \`.scratch/demo/\`"
}

@test "a backend with no sentence of its own still hands the session a rule" {
  # Not one of the three this pack ships — [18]'s census refuses a shipped
  # backend that leaves an operation unanswered, and the two forges answer this
  # one since [88]. What is staged here is the backend a *project* brings: it
  # gets the half this interface owes on any backend since [73] — the tickets are
  # snapshotted before a session starts and one that moved is put back — and then
  # the admission, rather than no rule about the tracker at all.
  set_config TRACKER_BACKEND jira
  pack_run 'tracker_session_rule'
  assert_success
  assert_output_contains "do not edit any ticket at all"
  assert_output_contains "put back from that snapshot"
  assert_output_contains "\`jira\` backend keeps in this"
  assert_output_contains "is a sentence it does not answer"
  # And the local backend's name for its own storage is not lent to a backend
  # nobody has read: the path below belongs to one adapter, and a session told to
  # keep out of it would be told a fiction.
  refute_output_contains ".scratch/demo/issues/"
}

# ── atomicity ────────────────────────────────────────────────────────────────

# Racing a reader against a writer proves nothing here: the truncation window
# is microseconds and a bash reader is milliseconds, so such a test passes just
# as happily without any atomicity at all. These two are deterministic instead.

@test "marking publishes by rename, never by rewriting the ticket in place" {
  file="$(ticket_file 01-alpha)"
  before="$(ls -i "$file" | awk '{print $1}')"

  pack_run 'tracker_mark_resolved 01-alpha'
  assert_success

  after="$(ls -i "$file" | awk '{print $1}')"
  [ "$before" != "$after" ] ||
    fail "the ticket kept inode $before: it was written in place, so a crash mid-write truncates it"

  assert_ticket_status 01-alpha resolved
  assert_file_contains "$file" "# 01 — Alpha"
}

@test "a read-only ticket is still markable — the rename goes through the directory" {
  file="$(ticket_file 01-alpha)"
  chmod 444 "$file"

  pack_run 'tracker_mark_resolved 01-alpha'
  assert_success

  assert_ticket_status 01-alpha resolved
  assert_file_contains "$file" "# 01 — Alpha"
}

@test "no temp file is ever left where a frontier scan would find it" {
  pack_run 'tracker_claim 01-alpha pid:1
            tracker_mark_resolved 01-alpha
            tracker_bump_failures 02-beta
            tracker_mark_escalated 02-beta failed-impl'
  assert_success

  run bash -c "ls '$TRACKER_DIR' | grep -v '\.md\$' || true"
  assert_equal "$output" ""

  pack_run 'tracker_frontier'
  assert_equal "$output" "03-blocked
07-overlaps-alpha
08-no-write-surface"
}

# ── the tracker is the only authority ────────────────────────────────────────

@test "the tracker alone rebuilds the state" {
  pack_run 'tracker_claim 02-beta pid:7
            tracker_mark_escalated 07-overlaps-alpha spec-gap
            tracker_bump_failures 01-alpha'
  assert_success

  pack_run 'tracker_frontier'
  before="$output"

  # Move the tracker into an otherwise empty project: same answers, so nothing
  # a run needs lives outside it.
  mkdir -p "$RALPH_TEST_DIR/clone"
  cp -R "$PROJECT_DIR/.scratch" "$RALPH_TEST_DIR/clone/.scratch"

  pack_run "export RALPH_PROJECT_ROOT='$RALPH_TEST_DIR/clone'; tracker_frontier"
  assert_success
  assert_equal "$output" "$before"

  pack_run "export RALPH_PROJECT_ROOT='$RALPH_TEST_DIR/clone'; tracker_field 07-overlaps-alpha Escalation"
  assert_equal "$output" "spec-gap"

  pack_run "export RALPH_PROJECT_ROOT='$RALPH_TEST_DIR/clone'; tracker_field 01-alpha Failures"
  assert_equal "$output" "1"

  pack_run "export RALPH_PROJECT_ROOT='$RALPH_TEST_DIR/clone'; tracker_field 02-beta Claimed"
  assert_output_contains "owner=pid:7"
}

# ── what the tracker must survive being written by ───────────────────────────

@test "a ticket written with CRLF line endings is still on the frontier" {
  # A tracker checked out on Windows, or written by an editor that ends lines
  # the DOS way. The carriage return used to ride along in every field value,
  # so no status ever compared equal and the whole tracker went invisible —
  # a run that grinds nothing and calls it success.
  perl -pi -e 's/\n/\r\n/' "$(ticket_file 01-alpha)"

  pack_run 'tracker_frontier'
  assert_success
  assert_output_contains "01-alpha"

  pack_run 'tracker_field 01-alpha Status'
  assert_equal "$output" "ready-for-agent"
}

@test "a trailing space after a field value changes nothing" {
  perl -pi -e 's/\*\*Status:\*\* ready-for-agent$/**Status:** ready-for-agent  /' \
    "$(ticket_file 02-beta)"

  pack_run 'tracker_frontier'
  assert_output_contains "02-beta"
}

@test "a CRLF blocker line still blocks, and still unblocks" {
  perl -pi -e 's/\n/\r\n/' "$(ticket_file 03-blocked)"

  pack_run 'tracker_frontier'
  refute_output_contains "03-blocked"

  pack_run 'tracker_mark_resolved 01-alpha'
  pack_run 'tracker_frontier'
  assert_output_contains "03-blocked"
}

@test "a bare number matching two tickets is refused, not guessed" {
  # Dependencies are written as bare numbers, so resolving `01` to whichever
  # file sorts first would block — or unblock — the wrong ticket in silence.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/01-alpha-bis.md"

  pack_run 'tracker_field 01 Status'
  assert_failure
  assert_output_contains "ambiguous"

  # And a ticket depending on that number stays out of the frontier.
  pack_run 'tracker_frontier'
  refute_output_contains "03-blocked"
}

@test "an id that matches exactly one ticket still resolves by number alone" {
  pack_run 'tracker_field 02 Status'
  assert_success
  assert_equal "$output" "ready-for-agent"
}

# ── two tickets, one number ──────────────────────────────────────────────────
#
# The state above is not hypothetical: a session that renames a ticket file
# produces it out of two decisions that are each correct ([21] restores the
# deletion, quarantines the addition). Nothing used to get the tracker out of
# it, and every ticket holding `Blocked by: NN` left the frontier for good.

@test "renumber moves the ticket that collides and leaves the rest alone" {
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/01-alpha-bis.md"
  pack_run 'tracker_field 01 Status'
  assert_failure

  pack_run 'tracker_renumber 01-alpha-bis'
  assert_success
  assert_equal "$output" "10-alpha-bis"

  assert_file_exists "$(ticket_file 10-alpha-bis)"
  refute_file_exists "$TRACKER_DIR/01-alpha-bis.md"
  assert_file_exists "$(ticket_file 01-alpha)"

  # The whole point: the bare number resolves again, so what depends on it can
  # come back to the frontier.
  pack_run 'tracker_field 01 Status'
  assert_success
  assert_equal "$output" "ready-for-agent"
  pack_run 'tracker_frontier'
  refute_output_contains "03-blocked"
  pack_run 'tracker_mark_resolved 01-alpha'
  pack_run 'tracker_frontier'
  assert_output_contains "03-blocked"
}

@test "renumber leaves an id nobody shares exactly where it is" {
  # The paired witness: without it the test above would pass on an implementation
  # that renumbers every ticket it is handed, which would move ids other tickets
  # point at — the very damage being repaired.
  pack_run 'tracker_renumber 02-beta'
  assert_success
  assert_equal "$output" "02-beta"
  assert_file_exists "$(ticket_file 02-beta)"
  refute_file_exists "$(ticket_file 10-beta)"
}

@test "a ticket named after the number alone is not a collision" {
  # `NN.md` is matched before the `NN-*` glob, so a bare number resolves to it
  # whatever else carries the number. Two `02-*` files are what makes this a test
  # rather than a restatement of the one above: without the exact-match rule the
  # renumber would move one of them, and nothing could have mis-resolved `02`.
  cp "$(ticket_file 02-beta)" "$TRACKER_DIR/02.md"
  cp "$(ticket_file 02-beta)" "$TRACKER_DIR/02-beta-bis.md"

  pack_run 'tracker_renumber 02-beta'
  assert_success
  assert_equal "$output" "02-beta"
  assert_file_exists "$(ticket_file 02-beta)"

  pack_run 'tracker_field 02 Status'
  assert_success
  assert_equal "$output" "ready-for-agent"
}

@test "a number too wide to be arithmetic does not stop the renumber" {
  # A session names the files it writes, so the highest number in the directory
  # is not a number the pack chose. awk renders this one in scientific notation
  # and `$(( ))` calls that a syntax error: the next free number came back empty,
  # and the renumber that keeps a bare number resolvable fell back to leaving the
  # collision exactly where it was — the guarantee above, defeated by a filename.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/01-alpha-bis.md"
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/1000000000000000000000000000000-huge.md"

  pack_run 'tracker_renumber 01-alpha-bis'
  assert_success
  assert_equal "$output" "10-alpha-bis"

  pack_run 'tracker_field 01 Status'
  assert_success
}

@test "the next number is checked against the directory, not deduced from it" {
  # The other half: a ticket already carrying the number the count would hand
  # out. The count reads `NN-slug.md` names, so a ticket named after its number
  # alone is invisible to it — and the id it returns is one a file already has.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/10.md"

  pack_run 'printf "%s\n" "**What to build:** something" | tracker_open_ticket next "Next"'
  assert_success
  assert_equal "$output" "11-next"

  # Which is the damage being avoided: `10` used to resolve to a ticket, and a
  # second one carrying it takes every `Blocked by: 10` out of the frontier.
  assert_file_contains "$TRACKER_DIR/10.md" "# 01 — Alpha"
  refute_file_exists "$(ticket_file 10-next)"
}

@test "the preflight names the duplicate number and what it takes out of the frontier" {
  # A human can still write this by hand, and finding it ticket by ticket in the
  # middle of a night is what the scan exists to avoid.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/01-alpha-bis.md"

  pack_run 'tracker_preflight'
  assert_failure
  assert_output_contains "two or more tickets carry the number 01"
  assert_output_contains "01-alpha-bis, 01-alpha"
  assert_output_contains "03-blocked is blocked on 01"
  assert_output_contains "ambiguous-id"
}

@test "the preflight says nothing about a tracker with nothing wrong with it" {
  pack_run 'tracker_preflight'
  assert_success
  assert_equal "$output" ""
}

# ── an id is the name of a file somebody chose ───────────────────────────────

@test "the preflight names a carrier by the name its file really has" {
  # [37]. `for id in $ids` cut `01-alpha bis` into two ids the directory does not
  # hold, so the scan named `01-alpha` twice at a human and never mentioned the
  # file they would have to go and rename. This finding is read at 3am by somebody
  # who has to find a ticket; naming one that does not exist is the whole cost.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/01-alpha bis.md"

  pack_run 'tracker_preflight'
  assert_failure
  assert_output_contains "two or more tickets carry the number 01"
  assert_output_contains "01-alpha bis, 01-alpha"
  assert_output_contains "03-blocked is blocked on 01, which 2 tickets carry"
}

@test "a ticket whose name carries a space still answers to its own id" {
  # The other end of the same namespace, and the witness for the renumber the
  # quarantine performs: every write operation takes the id as an argument and has
  # to keep resolving to the file. [37] expected this to be the trap and it was
  # not — everything under `tracker_local__path` was already quoted, its glob
  # included (`"$dir/$id"-*.md`, where a metacharacter inside `$id` is literal).
  mv "$(ticket_file 02-beta)" "$TRACKER_DIR/02-beta bis.md"

  pack_run 'tracker_field "02-beta bis" Status'
  assert_success
  assert_equal "$output" "ready-for-agent"

  pack_run 'tracker_frontier | tr "\n" "|"'
  assert_success
  assert_output_contains "02-beta bis|"

  pack_run 'tracker_mark_resolved "02-beta bis"'
  assert_success
  assert_ticket_status "02-beta bis" resolved
}

@test "a ticket whose name carries a newline is handed out by no scan, out loud" {
  # [48], the limit [37] named rather than closed: one id per line is the
  # convention *and* the separator, so a file name carrying a newline came out of
  # both scans as two ids the tracker does not hold — `99-a` and `b` — which
  # entered the frontier where neither could ever be claimed.
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/$(printf "99-a\nb").md"
printf "ids[%s]\n" "$(tracker_ids | tr "\n" "|")"
printf "frontier[%s]\n" "$(tracker_frontier | tr "\n" "|")"
'
  assert_success
  refute_output_contains "|99-a|"
  refute_output_contains "|b|"
  assert_output_contains "ids[01-alpha|02-beta|03-blocked|04-claimed|05-needs-triage|06-resolved|07-overlaps-alpha|08-no-write-surface|09-escalated|]"
  assert_output_contains "frontier[01-alpha|02-beta|07-overlaps-alpha|08-no-write-surface|]"
  # Refused out loud and not skipped: a ticket nobody can reach is worse than a
  # ticket nobody can grind if nothing says which file to go and rename. The name
  # is rendered escaped, so the sentence about a newline is not itself cut in two.
  assert_output_contains 'carries a newline in its name'
  assert_output_contains '"99-a\nb.md"'
}

@test "an id carrying a newline resolves to nothing, whoever hands it in" {
  # The other end of the same rule. Nothing produces such an id any more, so what
  # is left is a caller that already had one — a human, a stale receipt — and the
  # answer has to be "no such ticket" rather than the file, or the backend would
  # hand out through the back door what it refuses at the front.
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/$(printf "99-a\nb").md"
printf "field[%s]\n" "$(tracker_field "$(printf "99-a\nb")" Status || printf "refused")"
'
  assert_success
  assert_output_contains "field[refused]"
}

@test "the paired witness: the same name on one line is a ticket like any other" {
  # Without this the test above proves nothing about newlines: a scan that had
  # simply stopped listing what it does not recognise would satisfy it just as
  # well, and so would one that had stopped listing anything new at all.
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/99-ab.md"
printf "ids[%s]\n" "$(tracker_ids | tr "\n" "|")"
printf "frontier[%s]\n" "$(tracker_frontier | tr "\n" "|")"
'
  assert_success
  assert_output_contains "09-escalated|99-ab|]"
  assert_output_contains "frontier[01-alpha|02-beta|07-overlaps-alpha|08-no-write-surface|99-ab|]"
  refute_output_contains "carries a newline in its name"
}

@test "a bare number is not made ambiguous by a file nothing can address" {
  # The damage a scan-only fix would have left behind, and it is [27]'s: a bare
  # number is how dependencies are written, `tracker_local__path` refuses one that
  # two files carry, and every ticket holding `Blocked by: 99` then leaves the
  # frontier for good. A ghost that no scan sees, no quarantine reaches and no
  # renumber can move must not be one of those two files.
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/99-real.md"
cp "$dir/01-alpha.md" "$dir/$(printf "99-a\nb").md"
printf "field[%s]\n" "$(tracker_field 99 Status)"
'
  assert_success
  assert_output_contains "field[ready-for-agent]"
  refute_output_contains "matches 2 tickets"
}

@test "the paired witness: two addressable files on one number are still refused" {
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/99-real.md"
cp "$dir/01-alpha.md" "$dir/99-ab.md"
printf "field[%s]\n" "$(tracker_field 99 Status || printf "refused")"
'
  assert_success
  assert_output_contains "field[refused]"
  assert_output_contains "matches 2 tickets"
}

@test "a number is not held back by a file nothing can address" {
  # The half that follows from the one above rather than standing on its own: a
  # file that is not a carrier of `10` cannot also be the reason `10` is taken.
  # Holding the number back for it would reserve it against nothing, and the
  # ticket that gets `11` instead is the visible half of an invisible file.
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/$(printf "10-a\nb").md"
printf "opened[%s]\n" "$(printf "**What to build:** x\n" | tracker_open_ticket fresh "Fresh")"
'
  assert_success
  assert_output_contains "opened[10-fresh]"
}

@test "the paired witness: an addressable file does hold its number back" {
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/10-ab.md"
printf "opened[%s]\n" "$(printf "**What to build:** x\n" | tracker_open_ticket fresh "Fresh")"
'
  assert_success
  assert_output_contains "opened[11-fresh]"
}

@test "a slug is not taken by a file nothing can address" {
  # `open_unique` is the deduplication a capability proposal and the retro's
  # escalation both go through ([47]). A file no scan shows a human must not be
  # able to answer "already waiting" on their behalf, for good.
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/$(printf "99-x\n-cap").md"
printf "opened[%s]\n" "$(printf "**What to build:** x\n" | tracker_open_unique cap "Cap")"
'
  assert_success
  assert_output_contains "opened[10-cap]"
}

@test "the paired witness: an addressable file does take its slug" {
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/99-x-cap.md"
printf "opened[%s]\n" "$(printf "**What to build:** x\n" | tracker_open_unique cap "Cap")"
'
  assert_success
  assert_output_contains "opened[]"
}

@test "a renumber does not move a ticket over a file nothing can address" {
  # The quarantine renumbers what a session added so that a bare number keeps
  # resolving ([27]). A ghost is not a collision, and renumbering a ticket because
  # of one would move the ticket every other ticket points at.
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/99-real.md"
cp "$dir/01-alpha.md" "$dir/$(printf "99-a\nb").md"
printf "renumbered[%s]\n" "$(tracker_renumber 99-real)"
'
  assert_success
  assert_output_contains "renumbered[99-real]"
}

@test "the paired witness: a real collision is still renumbered" {
  pack_run '
dir="$(tracker_local__issues_dir)"
cp "$dir/01-alpha.md" "$dir/99-real.md"
cp "$dir/01-alpha.md" "$dir/99-ab.md"
printf "renumbered[%s]\n" "$(tracker_renumber 99-real)"
'
  assert_success
  # `100` and not `10`: both files carry 99, so the highest number in the
  # directory really is 99 and the next free one is past it.
  assert_output_contains "renumbered[100-real]"
}

# ── the finding that names it, and where the finding goes ────────────────────
#
# [64]. [48] refused the name and said so with a `printf ... >&2` inside the scan:
# eight times on the console of an AFK run, zero times in `run.log`, in the audit
# receipt and in the playthrough, and swallowed outright by the consumers that
# read `$(tracker_ids 2>/dev/null)`. The report belongs to the interface, which
# owns the shape of an id, and it comes out of the one channel the pack built for
# a tracker that is wrong about its own ids ([27]).

@test "the preflight names the file no scan of this tracker can reach" {
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '99-a\nb').md"

  pack_run 'tracker_preflight'
  assert_failure
  # Subject, outcome and sentence, in that order and tab-separated: this line is
  # read back by `read -r subject outcome message` in both entry points, so the
  # shape is the guarantee and not the wording.
  assert_output_contains "$(printf '99-a\\nb.md\tunaddressable-name\ttracker: ')"
  assert_output_contains "carries a newline in its name"
}

@test "the paired witness: a name that fits on one line is no finding at all" {
  # Without this the test above passes just as well against a preflight that
  # reported every file it was shown.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/99-ab.md"

  pack_run 'tracker_preflight'
  assert_success
  assert_equal "$output" ""
}

@test "a tracker whose only files are unreachable still says why there is no work" {
  # The direction an early return swallows. `tracker_ids` answering nothing and
  # `tracker_ids` answering nothing *because every file in the directory is
  # unreachable* look identical from the loop, and only one of them is a tracker
  # somebody has to go and fix.
  rm -f "$TRACKER_DIR"/*.md
  printf '# 99 — a ticket nobody can address\n\n**Status:** ready-for-agent\n' \
    >"$TRACKER_DIR/$(printf '99-a\nb').md"

  pack_run 'tracker_preflight'
  assert_failure
  assert_output_contains "unaddressable-name"
}

@test "a name carrying a tab does not shift the fields of the finding it produces" {
  # The other separator of a finding, and a file name may carry it. Unescaped, the
  # subject would eat the outcome's column, `read -r subject outcome message`
  # would hand a human two thirds of a sentence, and the journal line would name
  # an outcome no reader has ever seen.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '99-a\nb\tc').md"

  pack_run 'tracker_preflight'
  assert_failure
  assert_output_contains "$(printf '99-a\\nb\\tc.md\tunaddressable-name\ttracker: ')"
}

@test "a scan says nothing more about a name a reader has already been given" {
  # What "said out loud" became: said *once*. The producer keeps its sentence for
  # the callers no preflight covers — a name written into `issues/` after the run
  # started — and stops repeating the one an entry point has already put in front
  # of a human.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '99-a\nb').md"

  pack_run '
tracker_finding_said "99-a\nb.md" unaddressable-name
tracker_ids >/dev/null
tracker_frontier >/dev/null
'
  assert_success
  refute_output_contains "carries a newline in its name"
}

@test "the paired witness: a scan nobody told still says it, every time" {
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '99-a\nb').md"

  pack_run '
tracker_ids >/dev/null
tracker_frontier >/dev/null
'
  assert_success
  run bash -c "printf '%s\n' \"\$1\" | grep -c 'carries a newline in its name'" _ "$output"
  assert_equal "$output" "2"
}

@test "one name a reader has been given does not silence a second one" {
  # The pin, in the direction that matters: a memo of what was said is only
  # useful if it is a memo of *what* was said. One entry silencing the file next
  # to it is how a control that reports an action it never took gets written.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '99-a\nb').md"
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '98-c\nd').md"

  pack_run '
tracker_finding_said "99-a\nb.md" unaddressable-name
tracker_ids >/dev/null
'
  assert_success
  assert_output_contains '"98-c\nd.md"'
  refute_output_contains '"99-a\nb.md"'
}

@test "a finding of another kind silences nothing" {
  # The memo is told about every finding and keeps the ones with a second voice.
  # A duplicate id has no producer printing it on the side, and a memo that took
  # the subject of any finding at all would be a memo of the wrong thing.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/$(printf '99-a\nb').md"

  pack_run '
tracker_finding_said "99-a\nb.md" ambiguous-id
tracker_ids >/dev/null
'
  assert_success
  assert_output_contains "carries a newline in its name"
}

# ── one number at a time ─────────────────────────────────────────────────────
#
# Allocating an `NN` reads the directory, takes the max and writes it back, and
# there are three producers of that call now ([13]): a re-slice, the retro's
# escalation and a capability proposal, each inside its own iteration. Two of them
# in flight took the same number, and what that costs is permanent and paid
# elsewhere — a bare number stops resolving, so every ticket carrying
# `Blocked by: NN` leaves the frontier for good ([27]).
#
# The tests below drive the module rather than launching processes and hoping.
# Two openings racing on a real machine is a probe (`.scratch/ralph-pack/sondes/`)
# and never a test: it would measure the machine, which this pack has paid for
# twice. What is asserted here is what the guarantee actually is — the allocation
# happens under a guard, and the guard is not held while a body is being produced.

# A guard held by a process that really is alive, which is the only state
# `state_guard_take` refuses: an owner it cannot see is taken over. The staging
# is `hold_open_guard` in the harness, shared with the two files that need the
# same refusal in front of a whole run ([79]).

@test "an opening refuses a number it cannot allocate under the guard" {
  hold_open_guard
  pack_run 'printf "%s\n" "**What to build:** something" | tracker_open_ticket blocked "Blocked"'
  held_status="$status"
  held_output="$output"
  release_open_guard

  [ "$held_status" != 0 ] || fail "the opening allocated a number nothing serialised"
  case "$held_output" in
    *"could not take the ticket-open guard"*) ;;
    *) fail "the refusal says nothing about the guard: $held_output" ;;
  esac
  refute_file_exists "$(ticket_file 10-blocked)"

  # And the refusal is a refusal and not a broken function: the same call goes
  # through once the guard is free. Without this half, a guard that never let
  # anybody in would pass the assertions above.
  pack_run 'printf "%s\n" "**What to build:** something" | tracker_open_ticket blocked "Blocked"'
  assert_success
  assert_equal "$output" "10-blocked"
}

@test "a renumber refuses rather than allocating beside an opening" {
  # The other writer of the number space. The quarantine calls it from one
  # iteration while a sibling may be opening a re-slice child, so a renumber that
  # allocated outside the guard would hand out a number an opening just took.
  cp "$(ticket_file 01-alpha)" "$TRACKER_DIR/01-alpha-bis.md"

  hold_open_guard
  pack_run 'tracker_renumber 01-alpha-bis'
  held_status="$status"
  release_open_guard

  [ "$held_status" != 0 ] || fail "the renumber allocated a number nothing serialised"
  assert_file_exists "$TRACKER_DIR/01-alpha-bis.md"

  pack_run 'tracker_renumber 01-alpha-bis'
  assert_success
  assert_equal "$output" "10-alpha-bis"
}

@test "a body that is slow to arrive does not hold a number" {
  # The window is not the microsecond one would assume: `nn` used to be computed
  # **before** `body="$(cat)"` was read, so a number was chosen and not yet
  # written for as long as the caller took to produce the body — for a re-slice,
  # the time of a plan. The fifo is what makes this a test and not a race: the
  # first opening cannot finish until this test writes to it, so the ordering is
  # decided here rather than by the scheduler.
  fifo="$RALPH_TEST_DIR/body.fifo"
  mkfifo "$fifo"

  pack_run_bg 'tracker_open_ticket first "First" <'"$fifo"' >'"$RALPH_TEST_DIR"'/first.id'
  # A writer only gets through a fifo once a reader is there, so this returns
  # when the child is inside the call — and it cannot leave it without a body.
  exec 9>"$fifo"
  sleep 0.5

  pack_run 'printf "%s\n" "**What to build:** second" | tracker_open_ticket second "Second"'
  assert_success
  assert_equal "$output" "10-second"

  printf '**What to build:** first\n' >&9
  exec 9>&-
  wait "$PACK_BG_PID" || true

  # 11 and not 10: two tickets carrying 10 is the state nothing repairs.
  assert_equal "$(cat "$RALPH_TEST_DIR/first.id")" "11-first"

  pack_run 'tracker_local__path 10'
  assert_success
  assert_output_contains "10-second.md"
}

@test "open_unique opens a slug once and answers the second by silence" {
  pack_run 'printf "%s\n" "**What to build:** something" | tracker_open_unique proposal "A proposal"'
  assert_success
  assert_equal "$output" "10-proposal"

  pack_run 'printf "%s\n" "**What to build:** something" | tracker_open_unique proposal "A proposal"'
  assert_success
  assert_equal "$output" ""

  run bash -c "ls '$TRACKER_DIR' | grep -c -- '-proposal\.md'"
  assert_equal "$output" "1"
}

@test "an opening in flight does not open a slug a second one landed first" {
  # [47] by its other end. `capability_propose` read `tracker_ids`, found no
  # proposal and opened one, so two proposals in flight both found nothing and
  # both opened — the same race as the number, and a second proposal buries the
  # first on the human sink. The question and the write have to fall on the same
  # side of the guard, which is why this is an operation and not a caller's check.
  fifo="$RALPH_TEST_DIR/body.fifo"
  mkfifo "$fifo"

  pack_run_bg 'tracker_open_unique proposal "A proposal" <'"$fifo"' >'"$RALPH_TEST_DIR"'/first.id'
  exec 9>"$fifo"

  pack_run 'printf "%s\n" "**What to build:** second" | tracker_open_unique proposal "A proposal"'
  assert_success
  assert_equal "$output" "10-proposal"

  printf '**What to build:** first\n' >&9
  exec 9>&-
  wait "$PACK_BG_PID" || true

  # Nothing, because by the time it looked there was one — and it looked under
  # the guard, after its body, not before.
  assert_equal "$(cat "$RALPH_TEST_DIR/first.id")" ""

  run bash -c "ls '$TRACKER_DIR' | grep -c -- '-proposal\.md'"
  assert_equal "$output" "1"
}

@test "the guard is not left behind by an opening that finished" {
  # A guard nobody released is a tracker nobody can add to for as long as the run
  # lives: every stamp inside one run carries the pilot's pid, so `state_guard_take`
  # sees a live owner and waits it out rather than recovering it.
  pack_run 'printf "%s\n" "**What to build:** something" | tracker_open_ticket first "First"'
  assert_success
  refute_file_exists "$FEATURE_DIR/.open.guard/pid"

  pack_run 'tracker_renumber 01-alpha'
  assert_success
  refute_file_exists "$FEATURE_DIR/.open.guard/pid"
}

@test "a unique opening tells the register the id it made, not the slug it was given" {
  # The register is what keeps the two guards over `issues/` off a ticket the loop
  # itself wrote ([13]/[42]), and the one question they ask is whether an id that
  # appeared is the loop's own creation. A line carrying the slug names no ticket
  # at all, so a proposal a sibling iteration finds is quarantined as work a
  # session gave itself, under a note naming a ticket nobody can go and look at.
  #
  # Asserted at the module rather than through a run, and for the reason
  # failures.bats gives for the same assertion on `open_ticket`: the guards run
  # inside another iteration's window, which is not observable at MAX_PARALLEL=1.
  pack_run 'RALPH_TRACKER_LOG="'"$RALPH_TEST_DIR"'/register"
    : >"$RALPH_TRACKER_LOG"
    printf "%s\n" "**What to build:** something" |
      tracker_open_unique proposal "A proposal" >/dev/null
    printf "register:%s\n" "$(cat "$RALPH_TRACKER_LOG")"'
  assert_success
  assert_output_contains "register:10-proposal"
}

@test "a unique opening that opened nothing writes no line to the register" {
  # A creation that did not happen is not a write to exempt: a line here would
  # hand both guards an id to skip for a ticket this run did not touch.
  pack_run 'printf "%s\n" "**What to build:** something" | tracker_open_unique proposal "A proposal"'
  assert_success

  pack_run 'RALPH_TRACKER_LOG="'"$RALPH_TEST_DIR"'/register"
    : >"$RALPH_TRACKER_LOG"
    printf "%s\n" "**What to build:** something" |
      tracker_open_unique proposal "A proposal" >/dev/null
    printf "register:[%s]\n" "$(cat "$RALPH_TRACKER_LOG")"'
  assert_success
  assert_output_contains "register:[]"
}

# ── the run's pin ([115]) ────────────────────────────────────────────────────

@test "a ticket's state line carries its write-surface, flattened, and the id last" {
  pack_run 'tracker_state_of 02-beta'
  assert_success
  assert_equal "$output" "ready-for-agent			None	\`src/beta.txt\`	$(sed 's/x/x/' "$(ticket_file 02-beta)" | cksum | awk '{ print $1 "." $2 }')	02-beta"
}

@test "the pin is merged by a function that reads nothing but its arguments" {
  # Replaced in place, added at the end, the rest left as it was — and nothing
  # read off the tracker: the arguments name tickets this one does not hold. A
  # ticket it already carries keeps the write-surface it was pinned with ([117]):
  # `e` and not `E`, while every other field of the new line is taken.
  #
  # A pin line is `key`, then the seven fields of the state, each behind a `=` so
  # that none is ever empty and a split on the tab keeps every one of them ([126]).
  pack_run 'tracker__pin_merge "$(printf "k1\t=a\t=b\t=c\t=d\t=e\t=f\t=x-one\nk1\t=a\t=\t=c\t=d\t=e\t=f\t=x-two\n")" "$(printf "k2\t=A\t=B\t=\t=D\t=E\t=F\t=x-two\nk2\t=N\t=N\t=N\t=N\t=N\t=N\t=x-new\n")"'
  assert_success
  assert_equal "$output" "$(printf 'k1\t=a\t=b\t=c\t=d\t=e\t=f\t=x-one\nk2\t=A\t=B\t=\t=D\t=e\t=F\t=x-two\nk2\t=N\t=N\t=N\t=N\t=N\t=N\t=x-new')"
}

@test "a pin taken on a tracker that refused a read pins nothing" {
  # [82]'s rule, which `router_pin` has kept since: a field nobody could read is
  # not an empty field, and a run that pinned one would decide on it all night.
  pack_run 'tracker_field() { [ "$2" != Failures ] || return 2; tracker__dispatch field "$@"; }
    if tracker_pin_take; then echo taken; else echo refused; fi
    if tracker_pin_posed; then echo posed; else echo unposed; fi
    tracker_pin_line 01-alpha || echo no-line'
  assert_success
  assert_output_contains refused
  assert_output_contains unposed
  assert_output_contains no-line
  refute_output_contains taken
}

@test "a ticket rewritten after the pin is put back from it, and both values are said" {
  pack_run 'tracker_pin_take; tracker_pin_follow
    perl -pi -e "s/^\*\*Write-surface:\*\* .*/**Write-surface:** \`*\`/" "$(tracker_local__path 02-beta)"
    tracker_pin_hold 02-beta
    tracker_mark_ready 02-beta
    tracker_pin_follow 02-beta
    printf "%s" "$TRACKER_PIN_SAID"
    printf "pinned:%s\n" "$(tracker_pin_field 02-beta Write-surface)"'
  assert_success
  assert_output_contains "$(printf '02-beta\ttracker-drift write-surface\t02-beta reads `Write-surface: `*`` where this run pinned ``src/beta.txt``')"
  assert_output_contains 'pinned:`src/beta.txt`'
  assert_equal "$(ticket_field 02-beta Write-surface)" '`src/beta.txt`'
}

@test "a ticket gone from the tracker is put back where the backend can recreate it, and said" {
  pack_run 'tracker_pin_take; tracker_pin_follow
    rm -f "$(tracker_local__path 02-beta)"
    tracker_pin_hold_all ""
    printf "%s" "$TRACKER_PIN_SAID"'
  assert_success
  assert_output_contains "$(printf '02-beta\ttracker-drift gone\t')"
  refute_output_contains "restore-failed"
  assert_ticket_status 02-beta ready-for-agent
}

@test "an id the pin does not carry is named for the pilot, and nothing is put back for it" {
  pack_run 'tracker_pin_take; tracker_pin_follow
    cp "$(tracker_local__path 01-alpha)" "$(dirname "$(tracker_local__path 01-alpha)")/10-new.md"
    tracker_pin_hold_all "$(printf "01-alpha\n")"
    printf "unknown:[%s]\n" "$TRACKER_PIN_UNKNOWN"
    printf "said:[%s]\n" "$TRACKER_PIN_SAID"'
  assert_success
  assert_output_contains "unknown:[10-new"
  assert_output_contains "said:[]"
}

@test "a write of the loop that no bracket held is said, and one that a bracket held is not" {
  # The dispatcher's half ([115]): it is the one place every write goes through,
  # and it cannot follow a write made in a substitution — so it says the ones
  # nobody bracketed. Outside a run's pin it says nothing at all: that is the
  # drain, and every bare `pack_run` of this suite.
  pack_run 'tracker_mark_ready 01-alpha 2>&1; echo bare-done
    tracker_pin_take; tracker_pin_follow
    tracker_mark_ready 02-beta 2>&1
    tracker_pin_hold 01-alpha
    tracker_mark_ready 01-alpha 2>&1
    printf "body\n" | tracker_open_ticket made "Made" >/dev/null 2>&1
    tracker_pin_follow 01-alpha
    echo end'
  assert_success
  assert_output_contains "mark_ready on 02-beta is a write of this run that no bracket held"
  refute_output_contains "mark_ready on 01-alpha is a write"
  refute_output_contains "a new ticket is a write"
  [ "$(printf '%s\n' "$output" | grep -c 'no bracket held')" = 1 ] || fail "said more than once: $output"
}

@test "a landing names the snapshot it carries, and a ticket of somebody else's is refused" {
  pack_run 'tracker_pin_take; tracker_pin_follow
    snap="$(tracker_snapshot)"
    key="$(printf "%s\n" "$snap" | cksum | awk "{ print \$1 \".\" \$2 }")"
    tracker_pin_land 01-alpha "$(printf "other\t=x\t=\t=\t=\t=\t=d\t=01-alpha\n")" "$snap" || echo refused-whole
    tracker_pin_land 01-alpha "$(printf "%s\t=claimed\t=\t=\t=\t=\t=d\t=01-alpha\n%s\t=resolved\t=\t=\t=\t=\t=d\t=02-beta\n%s\t=ready-for-human\t=\t=\t=\t=\t=d\t=99-made\n" "$key" "$key" "$key")" "$snap"
    printf "said:%s" "$TRACKER_PIN_SAID"
    printf "alpha:%s\n" "$(tracker_pin_field 01-alpha Status)"
    printf "beta:%s\n" "$(tracker_pin_field 02-beta Status)"
    printf "made:%s\n" "$(tracker_pin_field 99-made Status)"'
  assert_success
  assert_output_contains refused-whole
  assert_output_contains "does not hold together"
  assert_output_contains "handed back 02-beta, a ticket this run had pinned"
  assert_output_contains "alpha:claimed"
  assert_output_contains "beta:ready-for-agent"
  assert_output_contains "made:ready-for-human"
}

# ── what reads the pin ([117]) ───────────────────────────────────────────────

@test "within a run that pinned its tracker, the frontier is the pin's and not the file's" {
  # The fixtures' frontier, first read both ways: the rule is the backend's, the
  # order is the backend's. Then four writes nobody of the run made, one per way
  # a frontier read on the file moves — out (a status, a blocker), in (a status,
  # a blocker cleared) — and the frontier of the pin does not move.
  pack_run 'tracker_pin_take; tracker_pin_follow
    printf "same:%s\n" "$([ "$(tracker_frontier)" = "$(tracker_pin_frontier)" ] && echo yes || echo no)"
    dir="$(dirname "$(tracker_local__path 01-alpha)")"
    perl -pi -e "s/^\*\*Status:\*\* .*/**Status:** resolved/" "$dir/02-beta.md"
    perl -pi -e "s/^\*\*Blocked by:\*\* .*/**Blocked by:** 06/" "$dir/02-beta.md" 2>/dev/null
    perl -pi -e "s/^\*\*Blocked by:\*\* .*/**Blocked by:** 05/" "$dir/07-overlaps-alpha.md"
    perl -pi -e "s/^\*\*Status:\*\* .*/**Status:** ready-for-agent/" "$dir/09-escalated.md"
    perl -pi -e "s/^\*\*Blocked by:\*\* .*/**Blocked by:** None/" "$dir/03-blocked.md"
    printf "pin:%s\n" "$(select_frontier | tr "\n" " ")"
    printf "file:%s\n" "$(tracker_frontier | tr "\n" " ")"'
  assert_success
  assert_output_contains "same:yes"
  assert_output_contains "pin:01-alpha 02-beta 07-overlaps-alpha 08-no-write-surface "
  assert_output_contains "file:01-alpha 03-blocked 08-no-write-surface 09-escalated "
}

@test "a blocker the pin carries as resolved unblocks, and only a write this run followed resolves one" {
  pack_run 'tracker_pin_take; tracker_pin_follow
    printf "before:%s\n" "$(tracker_pin_frontier | tr "\n" " ")"
    perl -pi -e "s/^\*\*Status:\*\* .*/**Status:** resolved/" "$(tracker_local__path 01-alpha)"
    printf "forged:%s\n" "$(tracker_pin_frontier | tr "\n" " ")"
    tracker_pin_hold 01-alpha
    tracker_mark_resolved 01-alpha
    tracker_pin_follow 01-alpha
    printf "after:%s\n" "$(tracker_pin_frontier | tr "\n" " ")"'
  assert_success
  assert_output_contains "before:01-alpha 02-beta 07-overlaps-alpha 08-no-write-surface "
  assert_output_contains "forged:01-alpha 02-beta 07-overlaps-alpha 08-no-write-surface "
  assert_output_contains "after:02-beta 03-blocked 07-overlaps-alpha 08-no-write-surface "
}

@test "a blocker resolves to its own id or to the one ticket named after its number, and nothing else" {
  # The local backend's resolution, on the pin: an exact id, or a single
  # `<dep>-…`; none, two, or a ticket that is not resolved, blocks. A word that is
  # not a number is no blocker, as on both adapters.
  pack_run 'ids="$(printf "\n01-alpha\n02-beta\n02-other\n06-resolved\n")"
    st="$(printf "\nready-for-agent\t01-alpha\nresolved\t02-beta\nresolved\t02-other\nresolved\t06-resolved\n")"
    for raw in "None" "06" "06-resolved.md" "06, None" "01" "02" "99" "06 01" "\`01\`"; do
      if tracker__pin_unblocked "$raw" "$ids" "$st"; then echo "[$raw] open"; else echo "[$raw] blocked"; fi
    done'
  assert_success
  assert_output_contains "[None] open"
  assert_output_contains "[06] open"
  assert_output_contains "[06-resolved.md] open"
  assert_output_contains "[06, None] open"
  assert_output_contains "[01] blocked"
  assert_output_contains "[02] blocked"
  assert_output_contains "[99] blocked"
  assert_output_contains "[06 01] blocked"
  assert_output_contains "[\`01\`] open"
}

@test "a surface that moved between a write of the run and its reading back is said, and not pinned" {
  # The race [115] left: a write of the loop, then somebody else's, then the
  # reading back. The race itself is staged here, between the write and the
  # follow, the one place a process that writes again after every remise lands.
  pack_run 'tracker_pin_take; tracker_pin_follow
    tracker_pin_hold 02-beta
    tracker_mark_ready 02-beta
    perl -pi -e "s/^\*\*Write-surface:\*\* .*/**Write-surface:** \`*\`/" "$(tracker_local__path 02-beta)"
    tracker_pin_follow 02-beta
    printf "%s" "$TRACKER_PIN_SAID"
    printf "pinned:%s\n" "$(tracker_pin_field 02-beta Write-surface)"
    printf "surface:%s\n" "$(gate_write_surface 02-beta)"'
  assert_success
  assert_output_contains "$(printf '02-beta\ttracker-drift write-surface\t')"
  assert_output_contains "it moved between a write of this run and its reading back"
  assert_output_contains 'pinned:`src/beta.txt`'
  assert_output_contains "surface:src/beta.txt"
}

@test "within a run that pinned its tracker, a write-surface is read off the pin and never off the file" {
  # And an id the pin does not carry declares nothing this run judges by. Outside
  # a pin — the drain, a bare call — the field, as it always was.
  pack_run 'printf "bare:%s\n" "$(gate_write_surface 02-beta)"
    tracker_pin_take; tracker_pin_follow
    perl -pi -e "s/^\*\*Write-surface:\*\* .*/**Write-surface:** \`*\`/" "$(tracker_local__path 02-beta)"
    cp "$(tracker_local__path 02-beta)" "$(dirname "$(tracker_local__path 02-beta)")/10-new.md"
    printf "pinned:%s\n" "$(gate_write_surface 02-beta)"
    printf "unpinned:[%s]\n" "$(gate_write_surface 10-new)"'
  assert_success
  assert_output_contains "bare:src/beta.txt"
  assert_output_contains "pinned:src/beta.txt"
  assert_output_contains "unpinned:[]"
}

@test "a ticket read for a prompt is the one this run pinned, or nothing at all" {
  pack_run 'printf "bare:%s\n" "$(tracker_pin_read 02-beta && printf "%s" "$TRACKER_PIN_TEXT" | head -1)"
    tracker_pin_take; tracker_pin_follow
    if tracker_pin_read 02-beta; then echo "same:$([ "$TRACKER_PIN_TEXT" = "$(tracker_read_ticket 02-beta)" ] && echo yes)"; fi
    printf "\nMARK-117: a line nobody of this run wrote\n" >>"$(tracker_local__path 02-beta)"
    rc=0; tracker_pin_read 02-beta || rc=$?
    printf "moved:%s text:[%s]\n" "$rc" "$TRACKER_PIN_TEXT"
    rc=0; tracker_pin_read 99-nothing || rc=$?
    printf "unpinned:%s\n" "$rc"'
  assert_success
  assert_output_contains "bare:# 02"
  assert_output_contains "same:yes"
  assert_output_contains "moved:1 text:[]"
  assert_output_contains "unpinned:1"
}

# ── what a pass of the pilot costs ([126]) ───────────────────────────────────
#
# The pin was walked by expansion: every step copied what was left of it, so one
# search cost the square of the pin and the pilot's comparison — a search per
# ticket — its cube: 57 s a pass at 125 tickets, 387 s at 250, on odysseus' own
# tracker. And every field of a pin line was peeled off by an expansion that
# crossed the fields in front of it, so ONE long field cost its square at every
# pass of every run after the session that wrote it: a `Write-surface:` of 100 Ko
# in one ticket out of ten took a pass from 0.7 s to 212 s. The ratios over the
# number of tickets are the delivery probes' to measure (`sondes/passe-10-12/q1`);
# what this suite holds is the length of one ticket — a pass that goes back to the
# square of a megabyte does not come back, and the deadline is what says so.

# `pack_run` under a deadline, and the whole process group goes when it falls: a
# substitution still grinding an expansion would otherwise hold `run`'s pipe open
# long after the shell that forked it was killed, and the test would wait for it.
pack_run_within() {
  local seconds="$1"
  shift
  run env RALPH_CONFIG="$RALPH_CONFIG_FILE" perl -e '
    my $t = shift;
    my $pid = fork;
    if (!$pid) { setpgrp(0, 0); exec @ARGV or exit 127 }
    $SIG{ALRM} = sub { kill "KILL", -$pid; print STDERR "deadline: nothing came back within $t s\n"; exit 142 };
    alarm $t;
    waitpid $pid, 0;
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8);
  ' "$seconds" bash -c '
    set -euo pipefail
    RALPH_DIR="$1"
    shift
    export RALPH_DIR
    . "$RALPH_CONFIG"
    for lib in "$RALPH_DIR"/lib/*.sh; do
      [ -e "$lib" ] || continue
      . "$lib"
    done
    eval "$@"
  ' _ "$PACK_DIR" "$*"
}

@test "a pin line is found by its whole id, whatever the id carries and wherever the line is" {
  # The search of [126] — the pin cut once into its lines, each line asked whether
  # it ends in that id — against what the walk it replaced returned: empty fields,
  # an id that ends another (`01-a` / `101-a`), one that starts another (`01` /
  # `01-a`), an id carrying `*` and `[` that must be read as itself and never as a
  # pattern, and a last line with no newline after it, which is where [117]'s walk
  # looped for ever.
  pack_run 'pin="$(printf "k\t=ready-for-agent\t=\t=\t=\t=\t=d1\t=01-a\nk\t=resolved\t=\t=2\t=01\t=\`x\`\t=d2\t=101-a\nk\t=\t=\t=\t=\t=\t=d3\t=01\nk\t=s\t=e\t=f\t=b\t=w\t=d4\t=a*[b\nk\t=last\t=\t=\t=\t=\t=d5\t=99-last")"
    for want in 01-a 101-a 01 "a*[b" a "a*" 1-a 99-last; do
      if line="$(tracker__pin_find "$pin" "$want")"; then
        printf "%s => %s\n" "$want" "$(printf "%s" "$line" | cut -f7)"
      else
        printf "%s => none\n" "$want"
      fi
    done
    TRACKER__PIN="$pin" TRACKER__PIN_POSED=1
    printf "ids:%s\n" "$(tracker_pin_ids | tr "\n" " ")"
    printf "fields:[%s][%s][%s][%s][%s]\n" "$(tracker_pin_field 101-a Status)" "$(tracker_pin_field 101-a Escalation)" \
      "$(tracker_pin_field 101-a Failures)" "$(tracker_pin_field 101-a "Blocked by")" "$(tracker_pin_field 101-a Write-surface)"
    printf "empty:[%s][%s]\n" "$(tracker_pin_field 01 Status)" "$(tracker_pin_field 01 Write-surface)"
    printf "line:%s\n" "$(tracker_pin_line 101-a | tr "\t" "|")"
    printf "frontier:%s\n" "$(tracker_pin_frontier | tr "\n" " ")"'
  assert_success
  assert_equal "$output" "01-a => =d1
101-a => =d2
01 => =d3
a*[b => =d4
a => none
a* => none
1-a => none
99-last => =d5
ids:01-a 101-a 01 a*[b 99-last 
fields:[resolved][][2][01][\`x\`]
empty:[][]
line:resolved||2|01|\`x\`|d2|101-a
frontier:01-a "
}

@test "a write-surface of a megabyte is pinned whole, and a pass over it comes back" {
  # Three tickets, one carrying a single word of a megabyte where its surface goes:
  # what a session can write into a ticket it creates, which the quarantine keeps
  # body intact for every run after it. The take, the bracket of one write on that
  # very ticket, the comparison and the frontier — each of them crossed the long
  # field by expansion before [126], and the square of 100 Ko was already 212 s a
  # pass.
  local f
  for f in "$TRACKER_DIR"/*.md; do
    case "${f##*/}" in
      01-alpha.md | 02-beta.md | 03-blocked.md) ;;
      *) rm -f "$f" ;;
    esac
  done
  perl -pi -e 's/^\*\*Write-surface:\*\* .*/"**Write-surface:** " . ("w" x 1048576)/e' "$(ticket_file 02-beta)"
  [ "$(ticket_field 02-beta Write-surface | wc -c | tr -d ' ')" = 1048577 ] ||
    fail "the fixture does not carry a surface of a megabyte"

  pack_run_within 120 'tracker_pin_take || echo take-refused
    tracker_pin_follow
    tracker_pin_hold 02-beta
    tracker_bump_failures 02-beta >/dev/null
    tracker_pin_follow 02-beta
    tracker_pin_hold_all "" || echo compare-refused
    printf "frontier:%s\n" "$(tracker_pin_frontier | tr "\n" " ")"
    printf "said:[%s]\n" "$TRACKER_PIN_SAID"
    printf "failures:%s\n" "$(tracker_pin_field 02-beta Failures)"
    surface="$(tracker_pin_field 02-beta Write-surface)"
    printf "surface:%s\n" "${#surface}"
    [ "$surface" = "$(perl -e "print q(w) x 1048576")" ] && echo surface-whole'
  assert_success
  refute_output_contains take-refused
  refute_output_contains compare-refused
  assert_output_contains "frontier:01-alpha 02-beta "
  assert_output_contains "said:[]"
  assert_output_contains "failures:1"
  assert_output_contains "surface:1048576"
  assert_output_contains surface-whole
}

@test "a blocked-by of a hundred thousand tabs between words reads as seven fields, and comes back" {
  # The flattening of a field ([115]) was a substitution per separator, and bash
  # 3.2 pays one of those by the square of the value: 10 000 tabs took 64 s, at
  # every reading of that ticket, the take included. Between words, because a
  # field of tabs alone is emptied by the reading itself — the backend trims the
  # blanks at both ends — and this would then measure nothing. A run of separators
  # is one space since [126], and the digest still covers every byte of the body.
  perl -pi -e 's/^\*\*Blocked by:\*\* .*/"**Blocked by:** " . join("\t", ("b") x 100001)/e' "$(ticket_file 02-beta)"
  [ "$(ticket_field 02-beta 'Blocked by' | tr -cd '\t' | wc -c | tr -d ' ')" = 100000 ] ||
    fail "the fixture does not carry a hundred thousand tabs between words"

  pack_run_within 120 'tracker_state_of 02-beta'
  assert_success
  assert_equal "$(printf '%s\n' "$output" | awk -F'\t' '{ print NF }')" 7
  assert_equal "$(printf '%s\n' "$output" | cut -f4)" "$(perl -e 'print join(" ", ("b") x 100001)')"
  assert_equal "$(printf '%s\n' "$output" | cut -f7)" 02-beta
}

@test "a blocked-by of a megabyte of words is resolved in one pass" {
  # The frontier splits a `Blocked by:` into its dependencies, and that field is one
  # a session can write as long as it likes. It was walked by expansion, a word at
  # a time, each step copying what was left of it.
  perl -pi -e 's/^\*\*Blocked by:\*\* .*/"**Blocked by:** " . join(" ", ("x") x 500000) . " 06"/e' "$(ticket_file 02-beta)"
  pack_run_within 120 'tracker_pin_take || echo take-refused
    tracker_pin_follow
    printf "frontier:%s\n" "$(tracker_pin_frontier | tr "\n" " ")"'
  assert_success
  refute_output_contains take-refused
  assert_output_contains "frontier:01-alpha 02-beta 07-overlaps-alpha 08-no-write-surface "
}

@test "a field that reads as a glob is read as itself, whatever the working directory holds" {
  # Every split of [126] is an unquoted expansion, and an unquoted expansion is also
  # a glob: a `Blocked by:` of `0*` would name every file of the pilot's working
  # directory that starts with a zero, and a surface of `*` every file in it. Files
  # are put there for each to match — `06` for the blocker, `=ab` for a pinned field
  # behind its `=`.
  perl -pi -e 's/^\*\*Blocked by:\*\* .*/**Blocked by:** 0*/; s/^\*\*Write-surface:\*\* .*/**Write-surface:** */' "$(ticket_file 02-beta)"
  mkdir -p "$RALPH_TEST_DIR/globs"
  : >"$RALPH_TEST_DIR/globs/06"
  : >"$RALPH_TEST_DIR/globs/=ab"
  pack_run 'cd "'"$RALPH_TEST_DIR"'/globs"
    printf "state:%s\n" "$(tracker_state_of 02-beta | cut -f4,5 | tr "\t" "|")"
    tracker_pin_take; tracker_pin_follow
    printf "blocked:%s\n" "$(tracker_pin_field 02-beta "Blocked by")"
    printf "surface:%s\n" "$(tracker_pin_field 02-beta Write-surface)"
    printf "frontier:%s\n" "$(tracker_pin_frontier | tr "\n" " ")"'
  assert_success
  assert_output_contains "state:0*|*"
  assert_output_contains "blocked:0*"
  assert_output_contains "surface:*"
  assert_output_contains "frontier:01-alpha 07-overlaps-alpha 08-no-write-surface "
}
