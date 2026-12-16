#!/usr/bin/env bash
# Break one guarantee at a time, and check that the test claiming to cover it
# turns red.
#
# A green suite proves nothing on its own. On this pack, sixteen tests have passed
# while the property they claimed to cover was deleted — a test that raced a few
# microseconds of a truncation window, a test that asserted a log line the loop
# prints anyway, a test that read an environment variable coming from the
# developer's shell rather than from the code, a test that renamed a file in a way
# that changed the answer for the wrong reason, two refutations in the canary that
# were reading the output of the previous `run`, and a threshold test comparing
# against a value on the same side of the line as the constant it was meant to
# rule out. Every one of them was a false green in a pack whose entire job is to
# refuse false greens.
#
# Three of those are worth knowing before writing anything here:
#
#   - every `run` overwrites $output, so a negative assertion aimed at the wrong
#     one can never fail. Keep the output you mean to assert on in a variable.
#   - this file lied too. Twelve entries carried an unescaped `$var` in their
#     replacement half, which perl interpolates to nothing: they broke the file
#     instead of removing the guarantee, reported `ok`, and hid three vacuous
#     tests underneath. A gate that checks tests is a test. Hence BROKEN below.
#   - a substitution without /g edits the **first** match, so an anchor that is
#     not unique is a latent lie. Two entries here aimed at `| gate__drop_bookkeeping`
#     and at `git diff-tree -r`, both unique when written; [29] added a second
#     caller of each *above* them, and from then on the mutation applied cleanly to
#     the wrong function while the test it named kept its guarantee. The symptom is
#     VACUOUS on a healthy test — which reads as the exact opposite of what happened,
#     and would have been "fixed" by rewriting a test that was fine. Anchor on enough
#     context to name one line, not on the interesting token.
#
# So the mutations are not a habit, they are an artefact. Each entry below names
# a guarantee, the edit that removes it, and the test that must fail once it is
# gone. Three outcomes:
#
#   ok        the mutation applied and the test went red — the test is real
#   VACUOUS   the mutation applied and the test stayed green — the test is a lie
#   DRIFTED   the mutation no longer matches the code — the entry needs updating
#   BROKEN    the mutation is not a mutation: it does not compile, or it left a
#             file that no longer parses. An `ok` earned that way proves the suite
#             notices a broken script, not that it covers anything. Escape every
#             `$` in both halves of the expression — `\$idx`, never `$idx`.
#
# DRIFTED is not a false alarm to be silenced: it means the line that carried a
# guarantee moved or disappeared, and nobody re-checked that the guarantee is
# still carried by something.
#
# One shape of guarantee cannot be mutated the way the others can: a termination
# condition. Take it out and the loop it bounded spins instead of failing, so the
# mutated run never comes back, and this script sits blocked with a planted defect
# in the working tree. The test covering such a line has to carry its own deadline
# rather than assert on a run that would never return — see the [25] entries.
#
# Usage
#   bash test/mutate.sh                 every mutation
#   bash test/mutate.sh -f scope        only those whose label matches
#   bash test/mutate.sh -l              list them without running anything
#   bash test/mutate.sh -n              apply each edit and restore it, without
#                                       running the suite: reports DRIFTED and
#                                       BROKEN in seconds instead of hours, and
#                                       says nothing at all about VACUOUS
#
# Adding one, whenever a ticket delivers a guarantee: pick the single line that
# carries it, write the edit that removes it, name the test that must notice.
# If no test notices, the guarantee is not covered — that is the finding.
#
# Runs the real files in place and restores them from a backup, on INT and TERM
# included — but a trap only runs between commands, and this script spends most
# of its time blocked inside `bash test/run.sh`. A TERM arriving there is handled
# minutes later, and a KILL never is: the working tree is then left holding a
# planted defect, in a file nobody edited. Check `git status` after interrupting
# this, and never edit a file while it is running.
#
# Sequential on purpose: the mutations touch the same files.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

BACKUP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ralph-mutate.XXXXXX")"
FILTER=""
LIST_ONLY=0
DRY_RUN=0
TOTAL=0
BAD=0

mutate__restore_all() {
  local saved base
  for saved in "$BACKUP_DIR"/*.bak; do
    [ -e "$saved" ] || continue
    base="$(basename "$saved" .bak)"
    cp "$saved" "$(cat "$BACKUP_DIR/$base.path")"
  done
}

mutate__cleanup() {
  mutate__restore_all
  rm -rf "$BACKUP_DIR"
}
trap 'mutate__cleanup' EXIT
trap 'mutate__cleanup; exit 130' INT TERM

# mutation <label> <file> <perl-expression> <test-file> <test-filter>
mutation() {
  local label="$1" file="$2" expr="$3" testfile="$4" filter="$5"
  local key out

  case "$label" in
    *"$FILTER"*) ;;
    *) return 0 ;;
  esac

  if [ "$LIST_ONLY" = 1 ]; then
    printf '%-46s %s\n' "$label" "$file"
    return 0
  fi

  TOTAL=$((TOTAL + 1))
  key="$(printf '%s' "$file" | tr '/' '_')"
  cp "$file" "$BACKUP_DIR/$key.bak"
  printf '%s' "$file" >"$BACKUP_DIR/$key.path"

  # -Mstrict is load-bearing, not tidiness. A `$var` left unescaped in the
  # replacement half is a perl variable, and perl interpolates it to nothing —
  # silently. The mutation then *breaks* the script instead of removing the
  # guarantee, every test rushes red, and the entry reads `ok` while proving only
  # that the suite notices a broken file. One of these shipped and was caught by
  # the one case where a blanked variable happened to be harmless. Under strict,
  # perl refuses to compile and writes nothing.
  if ! perl -Mstrict -0pi -e "$expr" "$file" 2>"$BACKUP_DIR/$key.perl"; then
    printf 'BROKEN   %s\n         the edit is not a valid mutation: %s\n' \
      "$label" "$(head -1 "$BACKUP_DIR/$key.perl")"
    BAD=$((BAD + 1))
    cp "$BACKUP_DIR/$key.bak" "$file"
    return 0
  fi
  if diff -q "$BACKUP_DIR/$key.bak" "$file" >/dev/null; then
    printf 'DRIFTED  %s\n         the edit no longer matches %s\n' "$label" "$file"
    BAD=$((BAD + 1))
    return 0
  fi

  # And what strict cannot see: perl's special variables ($(, $1, $&) are legal
  # under strict and interpolate to nonsense. A mutation is supposed to remove a
  # guarantee, never to produce a file that no longer parses — that would make any
  # test go red for the wrong reason.
  # The shims have no extension and are bash all the same. A mutation that broke
  # one would turn every test in the file red and read as `ok` — the exact shape
  # of the twelve entries that lied.
  case "$file" in
    *.sh | *.bash | test/helpers/shims/*)
      if ! bash -n "$file" 2>"$BACKUP_DIR/$key.syntax"; then
        printf 'BROKEN   %s\n         the mutated %s no longer parses: %s\n' \
          "$label" "$file" "$(head -1 "$BACKUP_DIR/$key.syntax")"
        BAD=$((BAD + 1))
        cp "$BACKUP_DIR/$key.bak" "$file"
        return 0
      fi
      ;;
  esac

  # The edit applied and the file still parses. Under `-n` that is the whole
  # answer: DRIFTED and BROKEN are questions about *this* file, and only VACUOUS
  # needs the suite. It exists because a ticket that moves code moves anchors, and
  # finding that out costs three hours the other way round — a delay long enough
  # that the honest thing to do at the end of a ticket stops being the cheap thing.
  # It proves nothing about coverage and must never be reported as a green gate:
  # what it rules out is an entry that would have reported DRIFTED anyway.
  if [ "$DRY_RUN" = 1 ]; then
    cp "$BACKUP_DIR/$key.bak" "$file"
    printf 'applies  %s\n' "$label"
    return 0
  fi

  out="$(bash test/run.sh "$testfile" -f "$filter" 2>&1)"
  cp "$BACKUP_DIR/$key.bak" "$file"

  # "No test ran" is asked *before* "no test failed", and the order is the whole
  # difference between a diagnosis and a lie. A run that matched nothing prints
  # `0 tests, 0 failures`, so with the other order a mistyped filter came back
  # VACUOUS — which reads as "this test is a lie" about a test that never ran, and
  # would be "fixed" by rewriting something that was fine. This file has already
  # cost the pack three vacuous tests by being wrong about its own verdicts ([30]).
  if printf '%s' "$out" | grep -qE '^0 tests|(^| )0 tests,'; then
    printf 'DRIFTED  %s\n         no test matches -f "%s" in %s\n' "$label" "$filter" "$testfile"
    BAD=$((BAD + 1))
    return 0
  fi
  if printf '%s' "$out" | grep -qE '(^| )0 failures'; then
    printf 'VACUOUS  %s\n         %s -f "%s" stayed green without it\n' \
      "$label" "$testfile" "$filter"
    BAD=$((BAD + 1))
    return 0
  fi
  printf 'ok       %s\n' "$label"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -f | --filter)
      shift
      FILTER="${1:-}"
      ;;
    -l | --list) LIST_ONLY=1 ;;
    -n | --dry-run) DRY_RUN=1 ;;
    -h | --help)
      sed -n '2,57p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      printf 'mutate.sh: unknown option %s\n' "$1" >&2
      exit 2
      ;;
  esac
  shift
done

LOOP=".claude/loop.sh"
GATE=".claude/lib/gate.sh"
MONITOR=".claude/lib/monitor.sh"
SESSION=".claude/lib/session.sh"
PROC=".claude/lib/proc.sh"
TRACKER=".claude/lib/tracker-local.sh"
TRACKER_IFACE=".claude/lib/tracker.sh"
CLAIM=".claude/lib/claim.sh"
STATE=".claude/lib/state.sh"
FAILURES=".claude/lib/failures.sh"
LENSES_LIB=".claude/lib/lenses.sh"
RECEIPT=".claude/lib/receipt.sh"
RETRO=".claude/lib/retro.sh"
CAPABILITY=".claude/lib/capability.sh"
# Not `LANG`: that one is the locale every command in this script reads.
LANGLIB=".claude/lib/lang.sh"
BUDGET=".claude/lib/budget.sh"
CONCURRENCY=".claude/lib/concurrency.sh"
# Not `SCHEDULER`: that one is a configuration key this pack reads, and a file
# path under its name would read like one here.
SCHEDULER_LIB=".claude/lib/scheduler.sh"
HUMAN_LOOP=".claude/human-loop.sh"
ROUTER=".claude/lib/router.sh"
PLAYTHROUGH=".claude/lib/playthrough.sh"
FORENSIC=".claude/lib/forensic.sh"
FORGE=".claude/lib/forge.sh"
SELECT=".claude/lib/select.sh"
GITLAB=".claude/lib/tracker-gitlab.sh"
GITHUB=".claude/lib/tracker-github.sh"
HARNESS="test/helpers/harness.bash"
# A test file, like the three below it: the rule it holds is about the shipped
# source, so the only thing that can break it is the check itself ([59]). No
# `bash -n` runs on it — a `.bats` file is not valid bash — so an entry aimed here
# has to be a shape that cannot leave the file unparseable.
LAYERING="test/layering.bats"
SHIM="test/helpers/shims/claude"
CONTRACT="test/helpers/claude-contract.bash"
EXAMPLE=".claude/ralph.config.sh.example"
INIT="init.sh"

# ── [01] foundation & harness ────────────────────────────────────────────────

mutation "01 template key ignores file names" "$HARNESS" \
  's/    printf .%s\\n. "\$files"\n//' \
  test/smoke.bats "keyed by names"

mutation "01 config keys leak in from the shell" "$HARNESS" \
  's/^harness__clear_env\(\) \{/harness__clear_env() { return 0;/m' \
  test/smoke.bats "hermetic"

# ── [02] tracker adapter & state model ───────────────────────────────────────

mutation "02 field values keep their trailing blanks" "$TRACKER" \
  's/sub\(\/\[\[:space:\]\]\+\$\/, ""\); //' \
  test/tracker-local.bats "CRLF line endings"

mutation "02 a trailing space is not trimmed either" "$TRACKER" \
  's/sub\(\/\[\[:space:\]\]\+\$\/, ""\); //' \
  test/tracker-local.bats "trailing space"

mutation "02 an ambiguous ticket id is guessed" "$TRACKER" \
  's/  if \[ "\$matches" -gt 1 \]; then/  if false; then/' \
  test/tracker-local.bats "matching two tickets"

mutation "02 an unambiguous id is refused too" "$TRACKER" \
  's/  if \[ "\$matches" -gt 1 \]; then/  if [ "\$matches" -ge 1 ]; then/' \
  test/tracker-local.bats "exactly one ticket"

mutation "02 a missing issues directory is silent" "$TRACKER" \
  's/    printf .tracker: no issues directory[^\n]*\n//' \
  test/loop-happy-path.bats "no issues"

mutation "02 a blocker that points at nothing is ignored" "$TRACKER" \
  's/(depfile="[^\n]*)\|\| return 1/$1|| continue/' \
  test/tracker-local.bats "pointing at nothing"

mutation "02 only the first blocker has to be resolved" "$TRACKER" \
  's/    \[ "\$\(tracker_local__field_of_file "\$depfile" Status\)" = "resolved" \] \|\| return 1/    [ "\$(tracker_local__field_of_file "\$depfile" Status)" = "resolved" ] || return 0/' \
  test/tracker-local.bats "not just the first"

mutation "02 claiming is not a test-and-set" "$TRACKER" \
  's/  state_guard_take "\$guard" "claim guard" \|\| return 1/  :/' \
  test/tracker-local.bats "being taken by a live picker"

mutation "02 marking rewrites the ticket in place" "$TRACKER" \
  's/mv -f "\$work" "\$file"/cat "\$work" >"\$file"; rm -f "\$work"/' \
  test/tracker-local.bats "publishes by rename"

mutation "02 an atomic write is not atomic" "$STATE" \
  's/mv -f "\$tmp" "\$dest"/cat "\$tmp" >"\$dest"; rm -f "\$tmp"/' \
  test/state.bats "publish in one step"

mutation "02 a live lock holder is stolen from" "$STATE" \
  's/  if \[ -n "\$owner" \] && kill -0 "\$owner" 2>\/dev\/null; then/  if false; then/' \
  test/state.bats "not stolen"

mutation "02 the lock is never released" "$STATE" \
  's/^run_lock_release\(\) \{/run_lock_release() { return 0;/m' \
  test/state.bats "released when the run exits"

# ── [03] the loop ────────────────────────────────────────────────────────────

mutation "03 an empty frontier at the start looks like work done" "$LOOP" \
  's/      if \[ "\$iteration" -eq 0 \]; then/      if false; then/' \
  test/loop-happy-path.bats "empty from the start"

mutation "03 a drained frontier looks like nothing to do" "$LOOP" \
  's/      if \[ "\$iteration" -eq 0 \]; then/      if true; then/' \
  test/loop-happy-path.bats "this run drained"

mutation "03 FEATURE is not checked before starting" "$LOOP" \
  's/  if \[ -z "\$\{FEATURE:-\}" \]; then/  if false; then/' \
  test/loop-happy-path.bats "empty FEATURE"

mutation "03 a tracker that does not exist is not checked" "$LOOP" \
  's/    if \[ ! -d "\$dir" \]; then/    if false; then/' \
  test/loop-happy-path.bats "does not exist"

# The condition gained a third term in [23], so the anchor spans two lines now.
# Re-checked rather than path-substituted: what this removes is still the whole of
# "the session's own exit code decides", which is what the test names.
mutation "03 the session decides whether it succeeded" "$LOOP" \
  's/  if \[ "\$rc" -eq 0 \] && \[ "\$\{RALPH_SOFT_LIMIT_HIT:-0\}" = 0 \] &&\n    \[ -z "\$\{RALPH_SESSION_TIMEOUT:-\}" \]; then/  if true; then/' \
  test/loop-happy-path.bats "a session that fails resolves nothing"

mutation "03 the sterile counter never resets" "$LOOP" \
  's/    sterile=0\n  else\n    sterile=\$\(\(sterile \+ 1\)\)/    :\n  else\n    sterile=\$((sterile + 1))/' \
  test/loop-happy-path.bats "sterile counts consecutive"

mutation "03 the iteration cap does not stop the run" "$LOOP" \
  's/if \[ -z "\$stop_code" \] && \[ "\$iteration" -ge "\$ITER_CAP" \]; then/if false; then/' \
  test/loop-happy-path.bats "iteration cap"

mutation "03 a stop request tears the iteration down" "$LOOP" \
  's/  trap .loop_request_stop. TERM INT\n//' \
  test/loop-happy-path.bats "graceful kill"

# Anchored on the `else` above it since [08], and the reason is written at the top
# of this file: a substitution without /g edits the *first* match. [08] added a
# second `tracker_unclaim` — the budget class gives its ticket back too — three
# lines higher, so this entry started removing that one instead and came back
# VACUOUS against a test that was fine. Its own entry is with the [08] block.
mutation "03 the ticket is not given back after a failure" "$FAILURES" \
  's/  else\n    tracker_unclaim "\$ticket"\n/  else\n/' \
  test/loop-happy-path.bats "a session that fails resolves nothing"

mutation "03 sessions are resumed instead of fresh" "$SESSION" \
  's/claude -p /claude -p --continue /' \
  test/loop-happy-path.bats "no --continue"

# ── [04] the smart-zone net ──────────────────────────────────────────────────

# Re-aimed by [96]: the spawn went through `receipt_shut_exec`, so the old anchor
# `DISABLE_AUTO_COMPACT=1 claude` matched nothing and this entry reported DRIFTED
# rather than covering anything. And again by [101], which replaced that helper by
# `proc_exec_bare`.
mutation "04 auto-compact is not turned off for the session" "$SESSION" \
  's/DISABLE_AUTO_COMPACT=1 proc_exec_bare claude/proc_exec_bare claude/' \
  test/smart-zone.bats "auto-compact is off"

# Aimed at the whole termination and not at the TERM inside it, since [23]: the
# TERM alone no longer ends a session, a reaper follows it, and a mutation that
# removed only the signal would be racing that reaper rather than removing a
# guarantee. What the soft limit promises is that the session is *terminated*.
mutation "04 crossing the soft limit does not kill the session" "$MONITOR" \
  's/      monitor__terminate "\$pid"\n//' \
  test/smart-zone.bats "is terminated"

mutation "04 a session that survives its SIGTERM counts as resolved" "$LOOP" \
  's/ && \[ "\$\{RALPH_SOFT_LIMIT_HIT:-0\}" = 0 \]//' \
  test/smart-zone.bats "survives its SIGTERM"

mutation "04 cached tokens do not count toward the window" "$MONITOR" \
  's/  for key in input_tokens cache_creation_input_tokens cache_read_input_tokens output_tokens; do/  for key in input_tokens output_tokens; do/' \
  test/smart-zone.bats "counts cached tokens"

mutation "04 a key matches a longer key" "$MONITOR" \
  's/\{line##\*\\"\$2\\":\}/{line##*\$2\\":}/' \
  test/smart-zone.bats "counts cached tokens"

# Only the carry-over, since [23] put a second statement on that line: what is
# removed here is that the half-line is *kept*, not that it counts as writing —
# the entry below covers the other half of the same line.
mutation "04 a partial stream line is dropped" "$MONITOR" \
  's/\{ MONITOR__PARTIAL="\$MONITOR__PARTIAL\$line";/{ MONITOR__PARTIAL="";/' \
  test/smart-zone.bats "split across two writes"

mutation "04 the threshold is hard-coded" "$SESSION" \
  's/! monitor_watch "\$SESSION_STREAM_BACK" "\$pid" "\$SOFT_LIMIT_TOKENS"/! monitor_watch "\$SESSION_STREAM_BACK" "\$pid" 150000/' \
  test/smart-zone.bats "not a hard-coded"

# ── [05] the objective gate ──────────────────────────────────────────────────

mutation "05 the gate branches run in sequence" "$GATE" \
  's/    gate__branch "\$fd" "\$name" "\$\@"\n  \) &/    gate__branch "\$fd" "\$name" "\$\@"\n  ) \& wait \$!/' \
  test/gate.bats "concurrently"

mutation "05 a branch with no verdict counts green" "$GATE" \
  's/if \[ "\$brc" = 0 \]; then/if [ "\$brc" = 0 ] || [ "\$brc" -gt 128 ]; then/' \
  test/gate.bats "no verdict"

mutation "05 only the tests branch is aggregated" "$GATE" \
  's/  for name in \$names; do/  for name in tests; do/' \
  test/gate.bats "type check resolves nothing"

mutation "05 an empty TEST_CMD is accepted" "$GATE" \
  's/    printf .ralph: TEST_CMD is empty[^\n]*\n    rc=1/    :/' \
  test/gate.bats "empty TEST_CMD"

mutation "05 an empty TYPECHECK_CMD is accepted" "$GATE" \
  's/    printf .ralph: TYPECHECK_CMD is empty[^\n]*\n    rc=1/    :/' \
  test/gate.bats "empty TYPECHECK_CMD"

mutation "05 a project outside git is accepted" "$GATE" \
  's/  if ! proc_git rev-parse --git-dir/  if false \&\& ! proc_git rev-parse --git-dir/' \
  test/gate.bats "no git repository"

mutation "05 'none' is treated as a command to run" "$GATE" \
  's/ && \[ "\$TYPECHECK_CMD" != none \]//' \
  test/gate.bats "genuinely has no type check"

# Anchored on the whole line, not on the pipe alone, and that is the fix for a
# VACUOUS this file reported the day [29] added a second caller of
# gate__drop_bookkeeping *above* this one. A perl substitution without /g edits the
# **first** match: the mutation went on applying cleanly, to the wrong function, and
# the test it named stayed green while having lost nothing. An anchor that is not
# unique is a latent lie — and the symptom is VACUOUS on a healthy test, which reads
# like the opposite of what happened.
mutation "05 the loop's own writes trip the scope-guard" "$GATE" \
  's/"\$base" "\$now" 2>\/dev\/null \|\n    gate__drop_bookkeeping/"\$base" "\$now" 2>\/dev\/null/' \
  test/gate.bats "stays inside its write-surface"

mutation "05 drift is not told apart from a stray write" "$GATE" \
  's/^gate__surface_owner\(\) \{/gate__surface_owner() { return 1;/m' \
  test/gate.bats "named as drift"

mutation "05 an undeclared write-surface allows everything" "$GATE" \
  's/^gate_write_surface\(\) \{/gate_write_surface() { printf "*\\\\n"; return 0;/m' \
  test/gate.bats "no write-surface may not write"

mutation "05 the scope-guard baseline is the last commit" "$LOOP" \
  's/  base="\$\(gate_tree_snapshot\)" \|\| base=""/  base="$(git rev-parse HEAD)"/' \
  test/gate.bats "previous one left in the tree"

mutation "05 a tree dirty before the run is charged to the ticket" "$LOOP" \
  's/  base="\$\(gate_tree_snapshot\)" \|\| base=""/  base="$(git rev-parse HEAD)"/' \
  test/gate.bats "already dirty when the run started"

# Aimed at the function and not at its guard line, deliberately. Blanking the
# `[ -n "$base" ] && [ -n "$now" ] || return 1` line leaves the test green,
# because the guarantee is carried twice: that line, and `pipefail` plus a git
# that refuses an empty tree argument. No mutation can isolate the line while the
# second mechanism stands, so the entry names the guarantee — a scope-guard that
# cannot see must not pass — rather than the line.
mutation "05 a blind scope-guard passes the ticket" "$GATE" \
  's/^gate_changed_files\(\) \{/gate_changed_files() { return 0;/m' \
  test/gate.bats "cannot read the tree"

# Drifted when [29] hoisted the snapshot out of the scope-guard's branch and into
# gate_run: the line that re-read the tree after the session moved, it did not
# disappear. Same guarantee, planted one layer up — a gate that judges the tree the
# session started from sees no session write at all.
mutation "05 the tree is not re-read after the session" "$GATE" \
  's/  RALPH_GATE_TREE="\$\(gate_tree_snapshot\)" \|\| RALPH_GATE_TREE=""/  RALPH_GATE_TREE="\$base"/' \
  test/gate.bats "new file outside"

# Re-anchored by [59], which wrapped the plain add in a status check. The
# guarantee is unchanged — the snapshot sees files git is not tracking — and the
# replacement still has to set `rc` and `diag`: the refusal two lines down reads
# both, and a mutation that left them unset would break the file under `set -u`
# instead of removing the guarantee.
mutation "05 the snapshot ignores untracked files" "$GATE" \
  's/    diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --ignore-errors 2>&1 >\/dev\/null\)" \|\| rc=\$\?/    GIT_INDEX_FILE="\$index" proc_git read-tree HEAD >\/dev\/null 2>\&1\n    diag="\$(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -u --ignore-errors 2>\&1 >\/dev\/null)" || rc=\$?/' \
  test/gate.bats "new file outside"

# Same story as the entry above: `-r` appears twice since [29], and the first
# occurrence is the other diff. Anchored on the trees it takes.
mutation "05 the tree diff is not recursive" "$GATE" \
  's/diff-tree -r --name-only "\$base" "\$now"/diff-tree --name-only "\$base" "\$now"/' \
  test/gate.bats "new file outside"

mutation "05 the gate verdict does not decide the marking" "$LOOP" \
  's/    if gate_run "\$ticket" "\$base" && /    if { gate_run "\$ticket" "\$base" || true; } \&\& /' \
  test/gate.bats "red test suite resolves nothing"

mutation "05 a red gate is journalled as a plain failure" "$LOOP" \
  's/      outcome=gate-red\n/      outcome=failed\n/' \
  test/gate.bats "journalled as such"

mutation "05 the scope class is never said out loud" "$LOOP" \
  's/        loop_log "scope overflow on \$ticket: \$RALPH_GATE_SCOPE_CLASS"/        :/' \
  test/gate.bats "named as drift"

# ── [07] typed failures, rollback, durable green ─────────────────────────────

# No entry for "nothing puts the tree back after a red gate" any more, and the
# reason is worth reading rather than skipping. The canary still asserts the
# property — three attempts, three red scope-guards, never a green bought by
# having failed once — but since [13] it is held **twice**: the rollback undoes
# the attempt, *and* the next attempt gets a worktree made from the branch tip
# that never had it. Removing either line alone leaves the property standing, so
# no single-line mutation can make that test red. A guarantee held redundantly is
# not an uncovered one; what would be dishonest is an entry pretending otherwise.

# The next three moved file in [06]: the restore loop they aim at is now
# `gate_restore_tree` in gate.sh, because the containment of what a review lens
# wrote needs the same twelve lines and a second copy of them would drift. The
# guarantees are unchanged and so are the tests that hold them — what changed is
# which file carries the line, which is exactly what DRIFTED exists to make
# somebody re-check.
#
# Not at the process seam: the loop's post-session snapshot is taken before the
# retry counter is written, so the tracker is identical on both sides of the
# rollback's diff and no full-loop test can see the exclusion work. The test that
# holds it drives the rollback directly, with the counter written in between.
#
# Anchored on `"$path"` and not on `gate_is_bookkeeping`: gate.sh has three callers
# of that rule now, and the other two ask about `"$file"`.
mutation "07 the rollback rewrites the loop's own bookkeeping" "$GATE" \
  's/    if gate_is_bookkeeping "\$path"; then continue; fi\n//' \
  test/failures.bats "never restores the tracker"

mutation "07 a file the session added is not removed" "$GATE" \
  's/        rm -f "\$path"\n/        :\n/' \
  test/failures.bats "removes what the session added"

mutation "07 a file the session deleted is not restored" "$GATE" \
  's/        if ! GIT_INDEX_FILE="\$idx" proc_git checkout-index -f -- "\$path" 2>\/dev\/null; then\n          gate__gap "could not restore \$path" >&2\n          continue\n        fi/        :/' \
  test/failures.bats "brings back what it deleted"

# The seam [06] introduced between the two: the rollback learns what it undid from
# what the primitive printed, and it needs that list for the unstaging and for the
# netting of the "could not undo" line. Emptied rather than removed — a caller that
# gets an empty list is the failure mode, a caller that does not compile is not.
mutation "06 the rollback never learns what it put back" "$FAILURES" \
  's/  proc_lines "\$restored"\n/  proc_lines ""\n/' \
  test/failures.bats "stray write is undone"

mutation "07 what the session staged stays staged" "$FAILURES" \
  's/    proc_git reset -q -- ":\(literal\)\$path" 2>\/dev\/null \|\| true/    :/' \
  test/failures.bats "unstages what it put back"

mutation "07 the commit a session made is left in the history" "$FAILURES" \
  's/    if proc_git reset -q --mixed "\$pre" 2>\/dev\/null; then/    if false; then/' \
  test/failures.bats "commit the session made"

# Aimed at the *restore* and no longer at the commit half: the collateral a
# blanket reset causes is a human's uncommitted work, and since [13] that work is
# not in the tree an iteration touches at all. What is still exactly as wide as
# the session's diff is `gate_restore_tree`, driven as a lib.
mutation "07 the rollback is a blanket reset --hard" "$GATE" \
  's/^gate_restore_tree\(\) \{/gate_restore_tree() { git reset -q --hard HEAD >\/dev\/null 2>\&1; git clean -qfd >\/dev\/null 2>\&1; printf "%s\\n" "reset"; return 0;/m' \
  test/failures.bats "work nobody in this run made stands"

mutation "07 a failure is not counted, so nothing is ever escalated" "$FAILURES" \
  's/      if \[ -z "\$count" \] \|\| \[ "\$count" -gt "\$\{RETRY_N:-2\}" \]; then/      if false; then/' \
  test/failures.bats "buys fresh retries"

mutation "07 the retry budget is hard-coded" "$FAILURES" \
  's/\[ "\$count" -gt "\$\{RETRY_N:-2\}" \]/[ "\$count" -gt 2 ]/' \
  test/failures.bats "retry budget is the configured one"

mutation "07 a contractual overflow is retried like any other failure" "$FAILURES" \
  's/      reason=decision\n//' \
  test/failures.bats "without spending a retry"

mutation "07 the attempt is not kept before the rollback undoes it" "$FAILURES" \
  's/  if \[ -n "\$reason" \] && \[ "\$class" != nothing-delivered \]; then\n    if failures_preserve_attempt "\$ticket" "\$pre" "\$tree"; then\n      RALPH_FAILURE_BRANCH="failed\/\$ticket"\n    fi\n  fi\n//' \
  test/failures.bats "keeps the attempt"

mutation "07 the failed branch carries the loop's own bookkeeping" "$FAILURES" \
  's/  GIT_INDEX_FILE="\$idx" proc_git rm -r -f -q --cached --ignore-unmatch -- \\\n    "\.scratch\/\$\{FEATURE\}" >\/dev\/null 2>&1 \|\| true\n//' \
  test/failures.bats "keeps the attempt"

mutation "07 a slice too big is retried instead of re-sliced" "$FAILURES" \
  's/  if \[ "\$class" = too-big \]; then/  if false; then/' \
  test/failures.bats "is cut up"

mutation "07 a re-slice nobody could produce is retried forever" "$FAILURES" \
  's/    reason=too-big\n//' \
  test/failures.bats "nobody can split"

mutation "07 a plan that widens the write-surface is accepted" "$FAILURES" \
  's/^failures__plan_is_sound\(\) \{/failures__plan_is_sound() { return 0;/m' \
  test/failures.bats "widens the write-surface"

mutation "07 a plan of one ticket counts as a split" "$FAILURES" \
  's/  if \[ "\$\{total:-0\}" -lt 2 \]; then/  if [ "\${total:-0}" -lt 1 ]; then/' \
  test/failures.bats "splits nothing"

mutation "07 the parent of a re-slice goes straight back to the frontier" "$FAILURES" \
  's/  tracker_block_on "\$ticket" "\$children" \|\| true\n//' \
  test/failures.bats "is cut up"

mutation "07 a green iteration is not made durable" "$LOOP" \
  's/      if failures_make_durable "\$ticket" "\$pre" "\$base" "\$\{RALPH_GATE_TREE:-\}"; then/      if true; then/' \
  test/failures.bats "never takes away what an earlier gate"

# Re-anchored by [50], which added `--force` and a status test to this line. The
# guarantee is unchanged and still carried here: the commit is built path by path
# out of the approved list, never from the tree as a whole.
mutation "07 the durable commit takes the whole tree, not what the gate approved" "$FAILURES" \
  's/    if ! GIT_INDEX_FILE="\$idx" proc_git add -A --force -- ":\(literal\)\$path" >\/dev\/null 2>&1; then/    if ! GIT_INDEX_FILE="\$idx" proc_git add -A >\/dev\/null 2>\&1; then/' \
  test/failures.bats "nothing else is"

mutation "07 the durable commit does not move the branch" "$FAILURES" \
  's/ \|\|\n    ! proc_git update-ref -m "ralph: \$ticket" HEAD "\$commit" "\$head" 2>\/dev\/null//' \
  test/failures.bats "nothing else is"

mutation "07 the durable commit is a write, not a compare-and-swap" "$FAILURES" \
  's/HEAD "\$commit" "\$head" 2>\/dev\/null/HEAD "\$commit" 2>\/dev\/null/' \
  test/failures.bats "never overwrites a HEAD"

mutation "07 a session's own tickets reach the frontier" "$LOOP" \
  's/  failures_quarantine_strays "\$ticket" "\$seen" "\$mark" \|\| true\n//' \
  test/failures.bats "own tickets"

# The escalated id is `$final` and not `$stray` since [27]: what a session adds
# is renumbered before it is quarantined, so the id that leaves the frontier is
# the one the ticket ends up carrying. The guarantee is unchanged — a ticket the
# session wrote itself must not sit on the frontier — the line moved under it.
mutation "07 a quarantined ticket is only logged, not taken off the frontier" "$FAILURES" \
  's/    tracker_mark_escalated "\$final" decision \|\| true\n/    :\n/' \
  test/failures.bats "own tickets"

mutation "07 a plan is read even from a session that wrote the tracker" "$FAILURES" \
  's/  if ! failures_quarantine_strays "\$ticket" "\$seen" "\$mark"; then\n    rm -f "\$plan"\n    return 1\n  fi\n//' \
  test/failures.bats "whole plan refused"

# Turned round by [13], and the label with it. [07] wrote "a git that refuses the
# commit is a warning, not the end of the run: the work is in the tree either
# way" — true while the iteration ran in the tree the run was started in, false
# the moment it runs in one about to be destroyed. So the mutation is now the old
# behaviour, swallowing the refusal, and what must go red is the test that used
# to assert it: without the stop, every ticket is marked `resolved` with nothing
# at all behind it.
#
# Pointed at the compare-and-swap race and not at the `main.lock` test, which is
# the one that reads the wrong way round now: a lock on `refs/heads/main` does not
# stop an iteration committing its own detached HEAD, so there the durable commit
# succeeds and it is the *fold* that refuses. Where this line really fails is the
# race, and that test is where it belongs.
mutation "07 a commit git refuses is swallowed and the ticket resolved anyway" "$LOOP" \
  's/      if failures_make_durable "\$ticket" "\$pre" "\$base" "\$\{RALPH_GATE_TREE:-\}"; then/      if failures_make_durable "\$ticket" "\$pre" "\$base" "\${RALPH_GATE_TREE:-}" || true; then/' \
  test/failures.bats "never overwrites a HEAD"

mutation "07 a git that refuses the branch takes the run down" "$FAILURES" \
  's/    if failures_preserve_attempt "\$ticket" "\$pre" "\$tree"; then\n      RALPH_FAILURE_BRANCH="failed\/\$ticket"\n    fi\n  fi/    failures_preserve_attempt "\$ticket" "\$pre" "\$tree"\n  fi/' \
  test/failures.bats "branch git cannot name"

# The entry above tests a *pair*, and there is deliberately no second entry for
# the other half. An iteration runs with errexit on — restored in loop__iterate
# after [13] switched it off by accident, through the `||` of a caller three
# frames up — and that posture is what makes the `|| true` above mean anything.
# Remove the `|| true` and the iteration dies at the refused branch: red, as
# above. Remove the posture instead and the `|| true` catches it: green, for a
# reason that is correct. One line covers both, and an entry attacking the other
# half would report VACUOUS about a guarantee that is held twice.

mutation "07 a gate branch that hangs is left to hang" "$GATE" \
  's/      gate__watchdog "\$owner" "\$GATE_TIMEOUT" \$pids &\n//' \
  test/failures.bats "hangs is red"

mutation "07 the deadline is hard-coded" "$GATE" \
  's/      gate__watchdog "\$owner" "\$GATE_TIMEOUT"/      gate__watchdog "\$owner" 1800/' \
  test/failures.bats "hangs is red"

# Re-anchored by [45], which moved this arm from `gate__log` to `gate__say` and
# gave it a sentence: the guarantee is unchanged — a branch the deadline killed has
# to be reported as one and not as a bare missing verdict — so the edit now takes
# the question away instead of the line, and the arm falls through to `no verdict`.
mutation "07 a timed-out branch is not reported as one" "$GATE" \
  's/^    elif \[ "\$\{GATE_TIMED_OUT:-0\}" = 1 \]; then$/    elif false; then/m' \
  test/failures.bats "hangs is red"

# ── [21] the tracker a session must not write ────────────────────────────────

mutation "21 nothing guards the tracker from a session" "$FAILURES" \
  's/^failures_protect_tracker\(\) \{/failures_protect_tracker() { return 0;/m' \
  test/canary.bats "widen its own write-surface"

mutation "21 the tracker is only watched through its ids" "$LOOP" \
  's/  failures_protect_tracker "\$ticket" "\$tracker_pin" "\$mark" \|\| tracker_written=1\n//' \
  test/failures.bats "not given"

# Re-anchored by [73], which moved the transport of this guard into the adapter
# that owns the storage: the `checkout-index` is `tracker-local.sh`'s now, and the
# guarantee — what a session edited is put back — is unchanged and still carried by
# the same canary.
mutation "21 an edit to a ticket is not put back" "$TRACKER" \
  's/  GIT_INDEX_FILE="\$idx" proc_git -C "\$root" checkout-index -f -- "\$dir\/\$id.md" 2>\/dev\/null \|\| rc=1/  :/' \
  test/canary.bats "widen its own write-surface"
# Re-anchored by [81], which put `retro_hold_index` between the snapshot and the
# spawn: the edit is the same move — read the tracker *after* the session — split
# into a delete and an insert, so a third line landing in that block does not make
# it drift again.

mutation "21 the write-surface is read after the session, not at spawn" "$LOOP" \
  's/  tracker_pin="\$\(tracker_snapshot\)" \|\| tracker_pin=""\n//; s/  loop_spawn_session "\$ticket" "\$outfile" \|\| rc=\$\?\n/  loop_spawn_session "\$ticket" "\$outfile" || rc=\$?\n  tracker_pin="\$(tracker_snapshot)" || tracker_pin=""\n/' \
  test/canary.bats "widen its own write-surface"

mutation "21 an edited tracker still buys a green iteration" "$LOOP" \
  's/ && \[ "\$tracker_written" = 0 \]//' \
  test/failures.bats "pays for the edit"

mutation "21 an edited tracker is journalled as a plain red gate" "$LOOP" \
  's/      \[ "\$tracker_written" = 0 \] \|\| outcome=tracker-write\n//' \
  test/failures.bats "pays for the edit"

# The two below moved with the transport too ([73]): what an addition is worth is
# still the guard's decision, but which git status *is* one is the local adapter's,
# and that is the line these take out.
mutation "21 a ticket the session created is restored away, not quarantined" "$TRACKER" \
  's/^      A\) printf/      A-never) printf/m' \
  test/failures.bats "quietly restored away"

mutation "21 a ticket the session deleted counts as one it created" "$TRACKER" \
  's/^      A\) printf/      A | D) printf/m' \
  test/failures.bats "deletes the whole tracker"

# Re-aimed by [34], which turned the single `git add` of this branch into a loop
# passing `:(literal)`, and re-anchored by [59], which put the add inside a status
# check and made the two branches' add lines byte-identical. The guarantee is
# unchanged and still carried — `--force` is what makes the tracker snapshot
# ignore the project's ignore rules — so the entry follows the line rather than
# being retired. Anchored on `for path in "$@"` so it cannot match the forcing
# loop, whose head reads a heredoc.
mutation "21 the tracker snapshot obeys the project's ignore rules" "$GATE" \
  's/    for path in "\$\@"; do\n      rc=0\n      diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --force --ignore-errors/    for path in "\$\@"; do\n      rc=0\n      diag="\$(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --ignore-errors/' \
  test/failures.bats "scratch out of git"

mutation "21 a tracker nothing can vouch for passes" "$FAILURES" \
  's/    failures__gap "\$ticket: no pre-session tracker snapshot — the tracker cannot be vouched for"\n    return 1/    return 0/' \
  test/failures.bats "vouch for"

mutation "21 the tracker the session staged stays staged" "$TRACKER" \
  's/  proc_git -C "\$root" reset -q -- "\$dir" 2>\/dev\/null \|\| true\n//' \
  test/failures.bats "stay staged"

mutation "21 a plan is read from a session that edited the tracker" "$FAILURES" \
  's/  if ! failures_protect_tracker "\$ticket" "\$tracker_pin" "\$mark"; then\n    rm -f "\$plan"\n    return 1\n  fi\n//' \
  test/failures.bats "edits the tracker has its whole plan"

mutation "21 a session's own commit survives its green gate" "$FAILURES" \
  's/    if proc_git reset -q --mixed "\$pre" 2>\/dev\/null; then\n      failures__log "\$ticket: the session committed/    if false; then\n      failures__log "\$ticket: the session committed/' \
  test/failures.bats "green gate either"

# ── [73] what a session writes in the tracker of a remote backend ────────────

# The whole of the restore, on a backend whose tickets are issues. Without it the
# session's edit stands and the scope-guard reads the surface it granted itself.
mutation "73 nothing puts back what a session wrote on a forge" "$FORGE" \
  's/^forge_snapshot_restore\(\) \{/forge_snapshot_restore() { return 0;/m' \
  test/tracker-remote.bats "edits its own issue over the network is put back"

# The comparison itself: a backend answering "nothing moved" about a tracker it
# has just read is the silence [18] measured, reached one layer lower.
mutation "73 nothing on a forge ever reads as moved" "$FORGE" \
  's/^forge_snapshot_moved\(\) \{/forge_snapshot_moved() { return 0;/m' \
  test/tracker-remote.bats "edits its own issue over the network is put back"

# A listing that refuses, read as a tracker holding nothing: every ticket then
# reads as one the session deleted, and the guard rewrites the lot.
mutation "73 a refused listing is an empty tracker" "$FORGE" \
  's/  now="\$\(forge__records "\$flavour"\)" \|\| return 2/  now="\$(forge__records "\$flavour")" || now=\x27\x27/' \
  test/tracker-remote.bats "would not answer after a session rewrites nothing"

# The reads the restore makes, and the clause of [82] on them: a refusal read as a
# value is a ticket rewritten with what nobody read — and the writer here is a
# control, on somebody else's ticket.
mutation "73 the restore writes on a reading it never took" "$FORGE" \
  's/  rec_n="\$\(forge__record "\$flavour" "\$id"\)" \|\| return 1/  rec_n="\$(forge__record "\$flavour" "\$id")" || rec_n=\x27\x27/' \
  test/tracker-remote.bats "would not answer after a session rewrites nothing"

# One issue reading as two tickets. An id here is `<number>-<slug>` and the slug
# comes out of the body, so a session rewriting its own `Slug:` line changes its id
# without changing its ticket.
mutation "73 the comparison is keyed on the id and not the number" "$FORGE" \
  's/      if \(\$1 != ""\) \{ was\[\$1\] = \$0; slug\[\$1\] = \$2; had\[\$1\] = 1 \}/      if (\$1 != "") { was[\$1 \$2] = \$0; slug[\$1 \$2] = \$2; had[\$1 \$2] = 1 }/; s/      if \(!\(\$1 in had\)\) \{ print "added", \$1, \$2; next \}\n      if \(\$0 != was\[\$1\]\) print "edited", \$1, slug\[\$1\]/      if (!((\$1 \$2) in had)) { print "added", \$1, \$2; next }\n      if (\$0 != was[\$1 \$2]) print "edited", \$1, slug[\$1 \$2]/' \
  test/tracker-remote.bats "slug the session rewrote is one ticket"

# An assignee this pack never stamped, written back by a restore that has no verb
# for it: a claim nobody measured, on somebody else's ticket.
mutation "73 the restore invents an assignee it never read" "$FORGE" \
  's/    \[ -z "\$was_who" \] \|\| return 1\n//' \
  test/tracker-remote.bats "assignee a session added is taken off"

# The state half of the same record. It changes nothing this pack reads and
# everything a human reads: the project's tracker says the ticket is done.
mutation "73 an issue a session closed stays closed" "$FORGE" \
  's/  if \[ "\$was_state" != "\$now_state" \]; then\n    case "\$was_state" in\n      closed\) forge__close "\$flavour" "\$id" \|\| return 1 ;;\n      \*\) forge__reopen "\$flavour" "\$id" \|\| return 1 ;;\n    esac\n  fi\n//' \
  test/tracker-remote.bats "issue a session closed is opened again"

# A restore is a write of the tracker: noted in the register of [13] so a sibling's
# guard does not undo it, and appended to the register of [75] so the reading this
# iteration took stops being served over what was just put back.
mutation "73 a restore is not a write of the tracker" "$TRACKER_IFACE" \
  's/ \| cache_open \| cache_prime \| snapshot \| snapshot_moved\)/ | cache_open | cache_prime | snapshot | snapshot_moved | snapshot_restore)/' \
  test/tracker-remote.bats "restore is a write of the tracker"

# The local backend keeps its own refusal: a tracker it could not compare is not a
# tracker nothing moved in.
mutation "73 a comparison nobody could make is nothing having moved" "$TRACKER" \
  's/  after="\$\(tracker_local_snapshot\)" \|\| return 2/  after="\$(tracker_local_snapshot)" || return 0/' \
  test/failures.bats "one unreadable ticket file does not make every ticket look deleted"

# ── [12] claim liveness ──────────────────────────────────────────────────────

mutation "12 a claim outliving its owner is never reclaimed" "$CLAIM" \
  's/^claim_reclaim_stale\(\) \{/claim_reclaim_stale() { return 0;/m' \
  test/claim.bats "comes back to the frontier and is ground"

# Emptied rather than deleted. Removing the line would leave the `if` below
# reading a declared-but-unset local, which `set -u` turns into a dead loop — red
# for the wrong reason, and neither `bash -n` nor this file's own guards can see
# the difference. The point is a run that never sweeps, not a run that crashes.
mutation "12 the loop never sweeps the claims it inherited" "$LOOP" \
  's/    reclaimed="\$\(claim_reclaim_stale "\$\(loop__inflight_ids\)"\)"/    reclaimed=""/' \
  test/claim.bats "does not report an empty frontier"

mutation "12 a dead owner still answers for its claim" "$CLAIM" \
  's/      kill -0 "\$\{owner#pid:\}" 2>\/dev\/null \|\| return 1/      :/' \
  test/claim.bats "whose owner is gone is reclaimable"

mutation "12 nothing backstops a recycled pid" "$CLAIM" \
  's/    \*\) \[ "\$age" -le "\$CLAIM_TTL" \] \|\| return 1 ;;/    *) ;;/' \
  test/claim.bats "the TTL comes from the config"

# The lesson from [04]'s vacuous threshold test: a test that only asserts the
# claim is reclaimed cannot tell a configured TTL from a hard-coded one, so the
# entry has to be able to plant the constant.
mutation "12 the claim TTL is a constant, not the configured one" "$CLAIM" \
  's/\[ "\$age" -le "\$CLAIM_TTL" \]/[ "\$age" -le 5400 ]/' \
  test/claim.bats "the TTL comes from the config"

mutation "12 an unreadable claim counts as held" "$CLAIM" \
  's/  age="\$\(claim_age_seconds "\$record"\)" \|\| return 1/  age="\$(claim_age_seconds "\$record")" || age=0/' \
  test/claim.bats "uncertain counts as reclaimable"

mutation "12 a claim stamped in the future holds for ever" "$CLAIM" \
  's/  \[ "\$age" -ge 0 \] \|\| return 1\n//' \
  test/claim.bats "uncertain counts as reclaimable"

# Drifted when [26] moved the shape of an owner into claim_owner_kind, so that the
# liveness sweep and the retry policy could not draw the line in two places. Same
# guarantee, one indirection further: an owner read as unreadable is reclaimed on
# sight instead of being waited out.
mutation "12 an owner this pack cannot ping is reclaimed on sight" "$CLAIM" \
  's/    \*\) printf .foreign\\n. ;;/    *) printf "unreadable\\n" ;;/' \
  test/claim.bats "cannot ping waits out the TTL"

# A one-day shift: the conversion is arithmetic, so the way to remove its
# guarantee is to make it wrong rather than to delete it.
mutation "12 the epoch conversion is off by a day" "$CLAIM" \
  's/days=\$\(\(era \* 146097 \+ doe - 719468\)\)/days=\$((era * 146097 + doe - 719469))/' \
  test/claim.bats "without asking date to parse anything"

mutation "12 a reclaim costs nothing and never runs out" "$FAILURES" \
  's/^failures_after_dead_owner\(\) \{/failures_after_dead_owner() { tracker_unclaim "\$1"; printf "retry\\n"; return 0;/m' \
  test/claim.bats "runs out of them goes to the human sink"

mutation "12 a ticket that changed hands is missing from the journal" "$LOOP" \
  's/        loop_journal_append "\$rid" "reclaimed-\$rdisposition" 0 0 0\n//' \
  test/claim.bats "in the run journal"

# The suite's own witness for the other half. The fixture used to stand for
# "someone else's claim" while naming a pid that had never existed, so three
# tests asserting the loop left it alone were asserting that nothing looked.
mutation "12 the fixture's live claim is dead again" "$HARNESS" \
  's/^harness__stamp_live_claims\(\) \{/harness__stamp_live_claims() { return 0;/m' \
  test/claim.bats "left alone by the sweep"

# ── [12] the run lock a session can delete ───────────────────────────────────

mutation "12 a run lock this run no longer holds goes unnoticed" "$LOOP" \
  's/    if \[ -z "\$stop_code" \] && ! run_lock_is_ours; then\n      loop_log "the run lock is gone or not ours any more after \$iteration iterations — stopping rather than grinding beside another run"\n      stop_code=4\n    fi\n//' \
  test/failures.bats "lost its lock"

mutation "12 a lock that was deleted still counts as ours" "$STATE" \
  's/^run_lock_is_ours\(\) \{/run_lock_is_ours() { return 0;/m' \
  test/state.bats "tells a lock we hold"

# ── [22] one run per working tree ────────────────────────────────────────────

mutation "22 the loop takes no lock on the tree it grinds" "$LOOP" \
  's/  tree_lock_acquire \|\| loop__leave 1\n//' \
  test/state.bats "refuses the second run anyway"

mutation "22 the tree lock is per feature after all" "$STATE" \
  's/printf .%s\/ralph\.tree\.lock\\n. "\$gitdir"/printf "%s\/ralph.tree.\${FEATURE:-}.lock\\n" "\$gitdir"/' \
  test/state.bats "whatever feature it grinds"

mutation "22 the tree lock is per repository, not per working tree" "$STATE" \
  's/git rev-parse --git-dir 2>\/dev\/null/git rev-parse --git-common-dir 2>\/dev\/null/' \
  test/state.bats "per working tree"

mutation "22 the tree lock lives inside the tree it guards" "$STATE" \
  's/^ralph_tree_lock_path\(\) \{/ralph_tree_lock_path() { printf "%s\/.tree.lock\\n" "\$(ralph_feature_dir)"; return 0;/m' \
  test/state.bats "out of reach of the tree it guards"

mutation "22 the refusal does not say which run holds the tree" "$STATE" \
  's/ "working-tree lock" "\$\{FEATURE:-unknown\}"/ "working-tree lock"/' \
  test/state.bats "whatever feature it grinds"

mutation "22 the refusal never says why it refuses" "$STATE" \
  's/    printf .ralph: refusing to start[^\n]*\n//' \
  test/state.bats "whatever feature it grinds"

mutation "22 only the last lock taken is released" "$STATE" \
  's/^state_locks_release\(\) \{\n  run_lock_release\n  tree_lock_release/state_locks_release() {\n  run_lock_release/m' \
  test/state.bats "both locks come off together"

# Drifted when [12] made the takeover displace the dead guard by rename instead
# of `rm -rf`. Same guarantee, one line earlier: cutting the takeover off before
# it starts. It is carried by three guards now — the run lock, the tree lock and
# a claim's test-and-set — so this one entry breaks more than the tree lock's test.
mutation "22 a run killed without releasing wedges the tree for good" "$STATE" \
  's/^  moved="\$guard\.stale\.\$\$"/  return 1/m' \
  test/state.bats "working-tree lock whose holder died"

mutation "22 a tree lock this run no longer holds goes unnoticed" "$LOOP" \
  's/    if \[ -z "\$stop_code" \] && ! tree_lock_is_ours; then\n      loop_log "the working-tree lock is gone or not ours any more after \$iteration iterations — stopping rather than grinding beside another run"\n      stop_code=4\n    fi\n//' \
  test/failures.bats "lost the tree lock"

mutation "22 a tree lock that was deleted still counts as ours" "$STATE" \
  's/^tree_lock_is_ours\(\) \{/tree_lock_is_ours() { return 0;/m' \
  test/state.bats "tells a tree lock we hold"

# The risk this ticket created: a second, coarser lock taken first can stand in
# for the per-feature one in almost every test, and then nothing notices if the
# tracker's own lock stops being taken. Both statements have to keep a test.
mutation "22 the tree lock stands in for the feature lock" "$LOOP" \
  's/  run_lock_acquire \|\| loop__leave 1\n//' \
  test/loop-happy-path.bats "refuses to start while another run holds the lock"

# ── [20] the contract against the real binary ────────────────────────────────
#
# Two directions to keep alive, and they need different mutations. The fake
# drifting from the real format is caught by breaking the shim; the contract
# going blind is caught by breaking a check and watching the teeth test notice.
# A contract nobody mutates is a list of assertions that all pass.

mutation "20 the fake's assistant events carry no usage" "$SHIM" \
  's/"usage":\{"input_tokens":1000,"cache_creation_input_tokens"/"no_usage":{"input_tokens":1000,"cache_creation_input_tokens"/g' \
  test/contract-claude.bats "honours the contract"

mutation "20 the fake answers without reading the prompt it was given" "$SHIM" \
  's/^\[ -n "\$answer" \] \|\| answer=done/answer=done/m' \
  test/contract-claude.bats "honours the contract"

mutation "20 the fake hard-codes the permission bypass" "$SHIM" \
  's/^permission_mode="default"/permission_mode="bypassPermissions"/m' \
  test/contract-claude.bats "earns its bypass"

# The whole point of deriving permissionMode from argv rather than hard-coding
# it: the pack dropping the flag has to turn the contract red, on the fake, in
# the hermetic suite.
mutation "20 the pack stops bypassing permissions" "$SESSION" \
  's/    --dangerously-skip-permissions \\\n//' \
  test/contract-claude.bats "honours the contract"

mutation "20 the contract does not read the result with the pack's extractor" "$SESSION" \
  's/^session_result_field\(\) \{/session_result_field() { return 0;/m' \
  test/contract-claude.bats "honours the contract"

mutation "20 the contract ignores usage while the session runs" "$CONTRACT" \
  's/^contract__check_usage_while_running\(\) \{/contract__check_usage_while_running() { return 0;/m' \
  test/contract-claude.bats "has teeth"

mutation "20 the contract ignores the in-band budget signal" "$CONTRACT" \
  's/^contract__check_rate_limit_event\(\) \{/contract__check_rate_limit_event() { return 0;/m' \
  test/contract-claude.bats "has teeth"

mutation "20 the contract accepts two events on one line" "$CONTRACT" \
  's/^contract__check_ndjson\(\) \{/contract__check_ndjson() { return 0;/m' \
  test/contract-claude.bats "sharing one line"

mutation "20 a red contract does not say which side to repair" "$CONTRACT" \
  's/^contract__verdict\(\) \{/contract__verdict() { return 0;/m' \
  test/contract-claude.bats "which side to repair"

mutation "20 an unguarded real spawn is not noticed" "$CONTRACT" \
  's/^contract_unguarded_real_spawns\(\) \{/contract_unguarded_real_spawns() { return 0;/m' \
  test/contract-claude.bats "unguarded real spawn is caught"

# ── [25] the graceful stop, during the gate ──────────────────────────────────
#
# The collection itself moved to lib/proc.sh in [28] — `session_spawn` needed the
# same primitive — so the three entries that used to aim at `gate__collect` aim at
# `proc_collect` now. Re-checked line by line rather than path-substituted: the
# same lines still carry the same guarantees, and the two that end a collection now
# hand the child's status back instead of a blanket 0.

mutation "25 a stop request abandons the branch it interrupted" "$PROC" \
  's/    \[ "\$rc" -gt 128 \] \|\| return "\$rc"/    return "\$rc"/' \
  test/loop-happy-path.bats "during the gate waits"

mutation "25 the branches are collected with a bare wait again" "$GATE" \
  's/    proc_collect "\$brc" \|\| rc=\$\?/    rc=0; wait "\$brc" 2>\/dev\/null || rc=\$?/' \
  test/loop-happy-path.bats "during the gate waits"

# The one guarantee here whose absence is a hang and not a red: without the
# liveness check the collection spins for ever on a branch the deadline killed.
# Runnable only because the test that covers it brings its own deadline instead of
# asserting on a run that would never come back.
mutation "25 a branch the deadline killed is waited for for ever" "$PROC" \
  's/    kill -0 "\$pid" 2>\/dev\/null \|\| return "\$rc"\n//' \
  test/proc.bats "spinning"

mutation "25 a stopped run has no deadline left on a hung branch" "$GATE" \
  's/      gate__watchdog "\$owner" "\$GATE_TIMEOUT" \$pids &\n//' \
  test/loop-happy-path.bats "bounded by the deadline"

# ── [28] the graceful stop, during a session's shutdown ──────────────────────
#
# The second copy of the same defect, on the longer window. The first two entries
# below are the two windows of one line: the gate entry above names it from
# `loop-happy-path`, this one from the session's own shutdown, and neither test
# would notice the other's window.

mutation "28 the session is collected with a bare wait again" "$SESSION" \
  's/  proc_collect "\$pid" \|\| rc=\$\?/  wait "\$pid" || rc=\$?/' \
  test/smart-zone.bats "shutdown waits"

mutation "28 an interrupted collection gives up on the session" "$PROC" \
  's/    \[ "\$rc" -gt 128 \] \|\| return "\$rc"/    return "\$rc"/' \
  test/proc.bats "really exited with"

# The other half of the same line, and a different guarantee: the status has to
# come back, because it is the session's own exit code as far as the loop is
# concerned. A primitive answering 0 for every child turns a crashed session into a
# resolved ticket.
mutation "28 the collection swallows the status the child exited with" "$PROC" \
  's/    \[ "\$rc" -gt 128 \] \|\| return "\$rc"/    [ "\$rc" -gt 128 ] || return 0/' \
  test/failures.bats "a dead session is retried too"

# The lens half of "no claude survives the run", and a different mechanism: a
# branch is a subshell, so it never inherits the stop trap and is never exposed to
# the window above. What holds there is that the watchdog walks *down* the process
# tree — a lens is a grandchild of the loop.
#
# The walk moved to lib/proc.sh in [23], which gave it its second caller; the
# entry follows it and the test that notices does not change, because what it
# covers is the gate's deadline and not the primitive.
mutation "28 the deadline kills the branch but not the lens under it" "$PROC" \
  's/  for child in \$\(ps -A -o pid= -o ppid= 2>\/dev\/null \| awk -v p="\$pid" .\$2 == p \{ print \$1 \}.\); do\n    proc_kill_tree "\$child" "\$signal"\n  done\n//' \
  test/lenses.bats "deadline of its own"

# ── [23] the session that hangs, and the run behind it ───────────────────────
#
# Every entry here removes a *termination*, which is the shape mutate.sh cannot
# handle the ordinary way: take the guarantee out and the mutated run does not
# fail, it never comes back. Two answers, and each entry says which it uses. Most
# of these are bounded by the fake — a quiet session gives up after thirty seconds
# on its own, so the test fails on its assertion instead of hanging, slowly. The
# grace entries are not: a session that ignores its TERM is not bounded by
# anything the pack can see, so that test carries its own deadline.

mutation "23 a session that stops writing is never noticed" "$MONITOR" \
  's/      MONITOR_STOPPED=stall\n/      :\n/' \
  test/smart-zone.bats "stops writing"

mutation "23 the stall deadline is hard-coded" "$MONITOR" \
  's/monitor__deadline "\$\{SESSION_STALL_TIMEOUT:-0\}"/monitor__deadline 1800/' \
  test/smart-zone.bats "stops writing"

mutation "23 a session that emits for ever is never bounded" "$MONITOR" \
  's/      MONITOR_STOPPED=wall\n/      :\n/' \
  test/smart-zone.bats "bounded by the wall clock"

mutation "23 the wall deadline is hard-coded" "$MONITOR" \
  's/monitor__deadline "\$\{SESSION_TIMEOUT:-0\}"/monitor__deadline 10800/' \
  test/smart-zone.bats "bounded by the wall clock"

# The wall clock is measured from the spawn and not from the last write, and that
# is not a detail of implementation: the stream is a file in `.scratch/` that the
# session itself can append to, so a deadline reading it is a deadline a session
# can push back. This is the one nothing it writes can move.
mutation "23 the wall clock restarts whenever the session writes" "$MONITOR" \
  's/\[ "\$\(\(SECONDS - started\)\)" -ge "\$wall" \]/[ "\$((SECONDS - idle))" -ge "\$wall" ]/' \
  test/smart-zone.bats "bounded by the wall clock"

mutation "23 half a line does not count as the session writing" "$MONITOR" \
  's/ \[ -z "\$line" \] \|\| idle=\$SECONDS;//' \
  test/smart-zone.bats "slow halves"

mutation "23 a deadline of nonsense is a deadline" "$MONITOR" \
  "s/'' \\| \\*\\[!0-9\\]\\*\\) printf '0/'' | *[!0-9]*) printf '1/" \
  test/smart-zone.bats "no deadline at all"

mutation "23 a deadline of zero is a deadline" "$MONITOR" \
  's/\[ "\$stall" -gt 0 \]/[ "\$stall" -ge 0 ]/' \
  test/smart-zone.bats "no deadline at all"

# A TERM is a request. Without the reaper the run never comes back at all, which
# is why the test this names brings its own deadline rather than asserting on a
# run that would never return.
mutation "23 a TERM nobody answers hangs the run for ever" "$MONITOR" \
  's/  monitor__reaper "\$owner" "\$pid" "\$grace" &\n  MONITOR_REAPER=\$!\n//' \
  test/smart-zone.bats "killed after the grace"

mutation "23 the grace is hard-coded" "$MONITOR" \
  's/monitor__deadline "\$\{SESSION_KILL_GRACE:-30\}"/monitor__deadline 30/' \
  test/smart-zone.bats "killed after the grace"

# And the other half of the same act: the deadline asks before it takes. A
# `claude` killed outright loses whatever it was in the middle of writing, and
# the pack would never see the result event a real one emits on its way out.
mutation "23 the deadline goes straight to KILL" "$MONITOR" \
  's/  proc_kill_tree "\$pid"\n/  proc_kill_tree "\$pid" KILL\n/' \
  test/smart-zone.bats "exiting cleanly"

mutation "23 the loop reads a terminated session as a finished one" "$LOOP" \
  's/ &&\n    \[ -z "\$\{RALPH_SESSION_TIMEOUT:-\}" \]//' \
  test/smart-zone.bats "exiting cleanly"

# A hang is not evidence about the size of the slice. Classified as one, the loop
# spends a second session producing a split nobody measured — which is what the
# session count in this test is there to catch.
mutation "23 a session that hung is re-sliced as a slice too big" "$FAILURES" \
  "s/    session-stalled \\| session-timeout\\)\\n      printf 'timeout/    session-stalled | session-timeout)\\n      printf 'too-big/" \
  test/smart-zone.bats "stops writing"

# A planning session cut short answers 0, so nothing but this refusal stands
# between half a plan and tickets nobody can delete.
mutation "23 a plan written by a session that hung is acted on" "$FAILURES" \
  's/  if \[ -n "\$\{RALPH_SESSION_TIMEOUT:-\}" \]; then\n    rc=1\n/  if false; then\n    rc=1\n/' \
  test/failures.bats "cut short is refused whole"

mutation "23 a hung ticket is escalated as a failed implementation" "$FAILURES" \
  's/        \[ "\$class" != timeout \] \|\| reason=session-timeout\n//' \
  test/smart-zone.bats "human sink under its own name"

# The default is part of the guarantee: a deadline nobody sets is a deadline
# nobody has, and an AFK pack that shipped these switched off would ship the hole.
mutation "23 the shipped configuration leaves a session unbounded" "$EXAMPLE" \
  's/SESSION_STALL_TIMEOUT:-1800/SESSION_STALL_TIMEOUT:-0/' \
  test/smart-zone.bats "shipped configuration bounds"

# ── [26] what the retry counter counts, and what clears it ───────────────────

mutation "26 a resolution leaves the retry counter standing" "$TRACKER" \
  's/ Status resolved Claimed --drop Failures --drop/ Status resolved Claimed --drop/' \
  test/failures.bats "clears the retry counter"

mutation "26 every reclaim is charged, whoever held the claim" "$FAILURES" \
  's/  if \[ "\$kind" != run \]; then/  if false; then/' \
  test/claim.bats "never pinged costs the ticket nothing"

# The other half of the same guarantee, one module lower: if the pack cannot tell
# its own runs from an owner it never pinged, the policy above has nothing to act
# on. Planted as "everything is one of our runs", which is the direction that costs
# a human their retry budget. Aimed at the reproduction of the original probe, which
# nothing else can redden: the defect it came from needed both halves, so removing
# either one closes the scenario the other opened — what the journal says about each
# night is what carries it.
mutation "26 the pack reads every owner as one of its own runs" "$CLAIM" \
  's/^claim_owner_kind\(\) \{/claim_owner_kind() { printf "run\\n"; return 0;/m' \
  test/claim.bats "three claims taken back"

mutation "26 a reclaim at the ceiling escalates as a failed implementation" "$FAILURES" \
  's/    tracker_mark_escalated "\$ticket" decision/    tracker_mark_escalated "\$ticket" failed-impl/' \
  test/claim.bats "runs out of them goes to the human sink"

# The two notes are guarantees of their own: the ticket is the only place the person
# who lost the claim, or the person draining the human sink, will look. Both notes
# are prose, so the way to remove what they promise is to take the promise out of
# the sentence — the assertion reading it has to be reading the ticket and not the
# run's stdout, which is a mistake this suite has made before.
mutation "26 the ticket never says the claim was taken and not billed" "$FAILURES" \
  's/No retry was charged for it/The retry was charged/' \
  test/claim.bats "never pinged costs the ticket nothing"

mutation "26 the escalated ticket does not say no verdict was involved" "$FAILURES" \
  's/ran out on a reclaim, not on a verdict/ran out/' \
  test/claim.bats "runs out of them goes to the human sink"

# ── [24] the zone git does not show ──────────────────────────────────────────

# Re-anchored by [59]: the forcing loop's add now carries a status check, and its
# line is byte-identical to the pathspec branch's — so this anchors on the
# `[ -n "$path" ] || continue` that only the forcing loop has. `diag=""` rather
# than nothing at all, for the reason the [05] entry above carries: the two lines
# below read `rc` and `diag`.
mutation "24 the snapshot obeys the ignore rules on a guarded path" "$GATE" \
  's/      \[ -n "\$path" \] \|\| continue\n      rc=0\n      diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --force --ignore-errors -- ":\(literal\)\$path" 2>&1 >\/dev\/null\)" \|\| rc=\$\?/      [ -n "\$path" ] || continue\n      rc=0\n      diag=""/' \
  test/gate.bats "guarded path is caught"

mutation "24 the guarded paths are a constant, not the configured ones" "$GATE" \
  's/\$\{GUARDED_PATHS-\.claude\}/.claude/' \
  test/gate.bats "configured ones"

mutation "24 the harness's own configuration is not sealed" "$GATE" \
  's/^gate_is_sealed\(\) \{/gate_is_sealed() { return 1;/m' \
  test/gate.bats "configure the harness"

# The other half of the seal, and the one a reader is likelier to undo by
# accident: asking the write-surface first turns the seal into an ordinary check a
# ticket can declare its way past, which is exactly the armed case.
mutation "24 a write-surface may declare the sealed configuration after all" "$GATE" \
  's/    if gate_is_sealed "\$file"; then/    if gate_is_sealed "\$file" \&\& ! gate_in_surface "\$file" "\$surface"; then/' \
  test/gate.bats "configure the harness"

mutation "24 the zone nothing judged is never named" "$GATE" \
  's/^gate__report_unguarded\(\) \{/gate__report_unguarded() { return 0;/m' \
  test/gate.bats "not judged, and the gate says so"

# Both filters moved into gate__ignored_walk with [30], which gave the listing a
# third exclusion and a descent. The entries follow the lines rather than the
# function: DRIFTED here would mean the guarantee is no longer carried anywhere.
mutation "24 the loop's own bookkeeping counts as an unjudged write" "$GATE" \
  's/  if gate_is_bookkeeping "\$file"; then return 0; fi\n  if gate_under_path/  if gate_under_path/' \
  test/gate.bats "own bookkeeping"

# The lie in the other direction: naming a path the gate *did* judge. Held by the
# two refutations in the same test, which is the shape this suite has got wrong
# before — so the guarded case had to be a project whose only ignored path is a
# guarded one, or the refutation would pass on the strength of another path.
mutation "24 a guarded path is reported as unjudged too" "$GATE" \
  's/  if gate_under_path "\$\{file%\/\}" "\$guarded"; then return 0; fi\n//' \
  test/gate.bats "guarded path is caught"

mutation "24 the rollback says nothing about what it left behind" "$FAILURES" \
  's/^failures__report_unrolled\(\) \{/failures__report_unrolled() { return 0;/m' \
  test/failures.bats "could not undo"

# Tied to having undone something, which silences it in the one case where the
# tree is genuinely not back where the session found it: a session whose only
# write was an ignored file. The call it plants gained two arguments with [29].
mutation "24 the rollback only reports when it undid something" "$FAILURES" \
  's/\n  failures__report_unrolled "\$tree" "\$paths"\n/\n  if [ -n "\$paths" ]; then failures__report_unrolled "\$tree" "\$paths"; fi\n/' \
  test/failures.bats "nothing to undo"

# ── [30] who moves the frontier of that zone ─────────────────────────────────

# The control itself: the snapshot stops obeying the rules of the spawn and goes
# back to obeying whatever the session left behind.
#
# Not aimed at the `.git/info/exclude` test, and that is worth writing down rather
# than discovering twice: there the frontier is *put back* before the tree is taken,
# so the file behind the rule is caught by the ordinary `git add -A` and this entry
# comes back VACUOUS against a healthy test. It is the evidence for the claim in
# gate_run that the verdict does not rest on that ordering. The two tests below are
# the ones where the forcing is the only thing standing: a rule in the working tree,
# which is legitimate and therefore never put back, and a rule this run could not
# put back at all.
mutation "30 the snapshot obeys the rules the session left behind" "$GATE" \
  's/    proc_lines "\$\(gate_guarded_paths\)"\$\x27\\n\x27"\$hidden"\n/    proc_lines "\$(gate_guarded_paths)"\n/' \
  test/gate.bats "does not hide what it wrote behind it"

mutation "30 the same, where the frontier could not be put back" "$GATE" \
  's/    proc_lines "\$\(gate_guarded_paths\)"\$\x27\\n\x27"\$hidden"\n/    proc_lines "\$(gate_guarded_paths)"\n/' \
  test/gate.bats "could not put back"

# The pin records no working-tree rule, so *every* ignored path reads as newly
# hidden: the lie in the other direction, and the one that would make a real
# project red on its own build cache from the first iteration.
mutation "30 the pin records none of the working tree's rules" "$GATE" \
  's/    cp "\$file" "\$rules\/\$file" 2>\/dev\/null \|\| true/    :/' \
  test/gate.bats "does not hide what it wrote behind it"

# And the same for the source that needs no write-surface. Separate entry because
# separate copy: a pin that recorded the tree and not the git directory would red
# every project whose human keeps local excludes.
#
# The anchor moved with [41], which routed that copy through the run's own witness
# — the copy is still the guarantee, the line that carries it is a call now.
mutation "30 the pin records nothing of .git/info/exclude" "$GATE" \
  's/  gate__frontier_common_copy exclude "\$rules\/\.git\/info\/exclude" \\\n    "\$\(gate__ignore_exclude_path\)"/  :/' \
  test/gate.bats "does not hide what it wrote behind it"

# The half that keeps one red iteration from buying a whole night: without the
# restore, the *next* pin records the widened frontier as the project's own.
mutation "30 the frontier of the git directory is not put back" "$GATE" \
  's/^gate__frontier_restore\(\) \{/gate__frontier_restore() { return 1;/m' \
  test/gate.bats "widen the blind zone"

# Reporting the intention instead of the result. `git config --unset` writes the
# repository config, so a key a session put in the user's config survives it — and
# the message said "(put back)" all the same.
#
# Anchored on the `esac` above it since [46], and that is the trap this file
# documents rather than a flourish: `gate__config_restore` ends with the same
# comparison and sits *earlier* in the file, so the bare line would have applied
# cleanly to the wrong function while this test kept its guarantee.
mutation "30 a restore that was only attempted reports success" "$GATE" \
  's/    \*\) return 1 ;;\n  esac\n  \[ "\$\(gate__frontier_current "\$name"\)" = "\$pinned" \]/    *) return 1 ;;\n  esac\n  return 0/' \
  test/gate.bats "could not put back"

# The verdict, as opposed to the visibility: the frontier moves, the file behind it
# is still judged through the pin, and nothing says who moved it.
mutation "30 moving the frontier is not a finding" "$GATE" \
  's/^gate_frontier\(\) \{/gate_frontier() { return 0;/m' \
  test/gate.bats "widen the blind zone"

# Anchored at the start of the line since [109], which put a second copy of the
# same test, two spaces deeper, in the refusal above it: unanchored, this matched
# inside that copy first and took away [109]'s carrier instead of this one.
mutation "30 the scope-guard drops the frontier findings" "$GATE" \
  's/^  if \[ -n "\$\{RALPH_GATE_FRONTIER:-\}" \]; then/  if [ -n "" ]; then/m' \
  test/gate.bats "outside the repository is named"

# The cause behind [24]'s consequence, which is the one line a human gets when the
# rule is legitimate work.
mutation "30 nothing says the session moved the frontier" "$GATE" \
  's/^gate__report_frontier\(\) \{/gate__report_frontier() { return 0;/m' \
  test/gate.bats "does not hide what it wrote behind it"

# Fail-closed. A pin that is set and unreadable must not read as "no pin at all",
# which is the fail-open the whole mechanism would collapse into.
mutation "30 a broken pin snapshots anyway" "$GATE" \
  's/  if gate__frontier_pin_broken; then return 1; fi/  :/' \
  test/gate.bats "pin that cannot be read"

# The folding, which is what keeps a node_modules out of the morning log: descend
# into every folded directory instead of only those holding something judged.
mutation "30 every folded directory is walked, not only the ones that need it" "$GATE" \
  's/^gate__ignored_holds_judged\(\) \{/gate__ignored_holds_judged() { return 0;/m' \
  test/gate.bats "were already there cost nothing"

# And the descent itself, without which the tracker of a project that has not
# committed it is announced as a path nobody judged.
mutation "30 a folded directory holding a judged path is reported whole" "$GATE" \
  's/^gate__ignored_holds_judged\(\) \{/gate__ignored_holds_judged() { return 1;/m' \
  test/gate.bats "tracker is not named"

# The second caller, and the reason it exists: a planning session is never gated,
# so nothing else on that path would put the rules back.
#
# Re-anchored by [100]: the call carries the re-slice's own mark now, taken before
# its planning session — it is still the line that puts the rules back.
mutation "30 the re-slice session's frontier is left where it put it" "$FAILURES" \
  's/moved="\$\(gate_frontier "\$frontier_mark"\)"/moved=""/' \
  test/failures.bats "re-slice session cannot leave"

# The fixture's own world: `.git/info/exclude` is created by every real `git init`,
# and the empty template took it away — which is how the source that needs no
# write-surface stayed unexercisable for thirty tickets.
mutation "30 the fixture project has no local excludes, as before" "$HARNESS" \
  's/  mkdir -p "\$PROJECT_DIR\/\.git\/info"\n/  /' \
  test/gate.bats "widen the blind zone"

# ── [33] a list of paths is not a line of words ──────────────────────────────
#
# Each entry aims at the *passing* of the paths and never at the content of a
# list — replacing what `gate_guarded_paths` returns would prove that removing a
# guarded path removes its guard, which nobody doubted.

# The forcing, cut back into words. Both halves of the old defect come back with
# it: a space makes two pathspecs out of one path, and a glob character makes
# whichever path happens to exist.
# Re-anchored by [59] in two halves rather than as one block: the loop body grew a
# refusal, so matching the whole of it would make this entry drift again on the
# next comment edit. The head and the feed are what carry [33] — one path per line
# — and they are what this puts back into a word-splitting `for`.
mutation "33 the forced paths are split on whitespace again" "$GATE" \
  's/    proc_lines "\$\(gate_guarded_paths\)"\$\x27\\n\x27"\$hidden"\n    for path in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n      \[ -n "\$path" \] \|\| continue\n      rc=0\n/    for path in \$(gate_guarded_paths) \$hidden; do\n      rc=0\n/' \
  test/gate.bats "name has a space is a guard"

# The same edit, judged by the other producer's test: the guarded paths and what
# a rule hid during the iteration travel through one loop, so one entry per list
# rather than one entry for the loop.
mutation "33 the same, on a path a rule hid during the iteration" "$GATE" \
  's/    proc_lines "\$\(gate_guarded_paths\)"\$\x27\\n\x27"\$hidden"\n    for path in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n      \[ -n "\$path" \] \|\| continue\n      rc=0\n/    for path in \$(gate_guarded_paths) \$hidden; do\n      rc=0\n/' \
  test/gate.bats "name has a space does not buy it"

# The pathspec half. A git pathspec is a pattern too, and it falls back to
# wildmatch when nothing carries the name literally — so the guard lands on a
# directory nobody named and the zone line goes quiet about the one it should
# have named.
# Re-anchored by [59] on the forcing loop's own `[ -n "$path" ] || continue`: the
# `|| true` that used to make this line unique is gone, and the pathspec branch
# now carries the identical add.
mutation "33 the forcing hands git a pattern instead of a path" "$GATE" \
  's/      \[ -n "\$path" \] \|\| continue\n      rc=0\n      diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --force --ignore-errors -- ":\(literal\)\$path"/      [ -n "\$path" ] || continue\n      rc=0\n      diag="\$(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --force --ignore-errors -- "\$path"/' \
  test/gate.bats "written as a glob guards nothing"

# The reading half, which has to agree with the forcing: a list of paths read as a
# list of globs makes `zone[1]` mean `zone1` on one side of the mechanism and not
# on the other.
mutation "33 the guarded paths are read as globs again" "$GATE" \
  's/^gate_under_path\(\) \{\n  local file="\$1" path/gate_under_path() {\n  gate_in_surface "\$1" "\$2"; return;\n  local file="\$1" path/m' \
  test/gate.bats "glob character guards itself"

# And the surface, whose list was expanded against the working tree before it was
# matched against anything.
mutation "33 a surface is cut into words by the shell again" "$GATE" \
  's/  proc_lines "\$2"\n  for pattern in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n/  for pattern in \$2; do\n/' \
  test/gate.bats "covers what it should"

# ── [34] a refusal is not an empty measurement ───────────────────────────────
#
# Every entry here aims at the *status* of a measurement and never at what it
# measures. Replacing a list with an empty one would prove that a gate which finds
# nothing says nothing, which nobody doubts; what has to redden is the case where
# nothing could be looked at in the first place.

# The primitive itself, both halves. Answering a refusal with zero is the whole of
# the defect: four readers were written against "empty list means nothing to say".
mutation "34 the primitive answers a refused snapshot with an empty list" "$GATE" \
  's/  now="\$\(gate_tree_snapshot\)" \|\| return 1/  now="\$(gate_tree_snapshot)" || return 0/' \
  test/lenses.bats "closes the measurement"

mutation "34 the primitive answers a missing baseline with an empty list" "$GATE" \
  's/  \[ -n "\$judged" \] \|\| return 1/  [ -n "\$judged" ] || return 0/' \
  test/failures.bats "stops the run instead of laundering"

# The reader that produced the false green: the one half of [06] that is a
# guarantee rather than a hope, passing green without having measured.
mutation "34 the containment reads a refusal as nothing to undo" "$GATE" \
  's/  if ! changed="\$\(gate_unjudged_changes "\$pre"\)"; then\n[^\n]*\n    return 1\n  fi/  changed="\$(gate_unjudged_changes "\$pre")" || changed=""/' \
  test/lenses.bats "cannot be read after the lenses"

# And the second measurement of the same function: putting a write back is a claim
# about a result, so a restore nobody could check is not a restore.
mutation "34 the containment does not check its own restore" "$GATE" \
  's/  if ! left="\$\(gate_unjudged_changes "\$pre"\)"; then\n[^\n]*\n    return 1\n  fi/  left="\$(gate_unjudged_changes "\$pre")" || left=""/' \
  test/lenses.bats "cannot check its own restore"

# The two readers that announce rather than judge. Neither may go red — this is a
# line printed on green iterations — so what must redden is the announcement
# itself becoming silence.
mutation "34 the gate's own zone line reads a refusal as an empty zone" "$GATE" \
  's/  if ! changed="\$\(gate_unjudged_changes "\$2"\)"; then\n[^\n]*\n    return 0\n  fi/  changed="\$(gate_unjudged_changes "\$2")" || changed=""/' \
  test/failures.bats "stops the run instead of laundering"

mutation "34 the rollback's zone line reads a refusal as an empty zone" "$FAILURES" \
  's/  if ! changed="\$\(gate_unjudged_changes "\$tree"\)"; then\n[^\n]*\n    return 0\n  fi/  changed="\$(gate_unjudged_changes "\$tree")" || changed=""/' \
  test/failures.bats "cannot measure what the gate left"

# The other half of the ticket: a rollback that could not act says so, and the run
# stops instead of letting the next iteration adopt the tree as its own baseline.
# Two entries, because raising the flag and reading it are two places to lose it.
mutation "34 a rollback that read no tree does not say so to the loop" "$FAILURES" \
  's/    failures__gap "cannot read the working tree — nothing was rolled back"\n    RALPH_ROLLBACK_FAILED=1\n/    failures__gap "cannot read the working tree — nothing was rolled back"\n/' \
  test/failures.bats "stops the run instead of laundering"

mutation "34 the loop grinds on after a rollback that could not act" "$LOOP" \
  's/  if \[ "\$rollback" = 1 \]; then/  if false; then/' \
  test/failures.bats "stops the run instead of laundering"

# The [33] reading, on the branch [33] had no caller to decide for. The tracker's
# own guard is that caller: a feature directory named with a glob character would
# be snapshotted as a different directory altogether.
mutation "34 the snapshot's pathspec branch hands git a pattern" "$GATE" \
  's/    for path in "\$\@"; do\n      rc=0\n      diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --force --ignore-errors -- ":\(literal\)\$path"/    for path in "\$\@"; do\n      rc=0\n      diag="\$(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --force --ignore-errors -- "\$path"/' \
  test/gate.bats "taken literally, not as a pattern"

# ── [29] the tree the gate judges, taken before the gate runs ────────────────

# The defect itself, planted back. `sleep 1` is what makes it deterministic in the
# direction the probe found: the old code snapshotted from inside the scope-guard's
# branch, so a suite that writes at once always won the race and the artefact was
# charged to the session. Without the sleep this entry would be a draw, which is
# the whole complaint about the code it plants.
mutation "29 the scope-guard snapshots the tree from inside its branch again" "$GATE" \
  's/^gate__scope_guard\(\) \{/gate__scope_guard() { set -- "\$1" "\$2" "\$(sleep 1; gate_tree_snapshot)";/m' \
  test/gate.bats "writes at once is not charged"

# The other half of the hoist, and the one [06] needs: the tree is still taken once
# and before the fan, but it only reaches RALPH_GATE_TREE after the collection —
# which is the state a branch was probed in on 29/07/2026, reading `tree=[]`.
mutation "29 a branch cannot see the tree it is judged on" "$GATE" \
  's/  RALPH_GATE_TREE="\$\(gate_tree_snapshot\)" \|\| RALPH_GATE_TREE=""/  gate_judged="\$(gate_tree_snapshot)" || gate_judged=""/; s/"\$base" "\$RALPH_GATE_TREE" "\$dir\/scope.class"/"\$base" "\$gate_judged" "\$dir\/scope.class"/; s/^  gate__log "\$ticket: \$RALPH_GATE_VERDICTS"/  RALPH_GATE_TREE="\$gate_judged"\n  gate__log "\$ticket: \$RALPH_GATE_VERDICTS"/m' \
  test/gate.bats "branch of this gate can read"

# A guard handed nothing falls back to reading the tree itself, which is not a
# fallback but the race coming back in through gate_changed_files.
#
# Anchored on the `local` line above it since [35], and the reason is the one this
# file opens with: that refusal is now written twice — `gate__nothing_delivered`
# refuses an empty `now` for exactly the same reason and is defined *above* this
# one. A substitution without /g edits the first match, so the entry went on
# applying cleanly to the wrong function and came back VACUOUS about a guard that
# had lost nothing. Caught by the gate; the lesson is unchanged and now has a
# third instance.
mutation "29 a scope-guard handed no tree recomputes one instead of refusing" "$GATE" \
  's/  local surface changed file owner ownerrc=0 class=.. rc=0\n\n  if \[ -z "\$now" \] \|\| ! changed="\$\(gate_changed_files "\$base" "\$now"\)"; then/  local surface changed file owner ownerrc=0 class=\x27\x27 rc=0\n\n  if ! changed="\$(gate_changed_files "\$base" "\$now")"; then/' \
  test/gate.bats "cannot read the tree"

mutation "29 the gate never says what it wrote while it judged" "$GATE" \
  's/^gate__report_changed\(\) \{/gate__report_changed() { return 0;/m' \
  test/gate.bats "goes with the worktree"

# The two halves of this diff that the entries for [05] cover on the other one, and
# they are here because that diff has its own callers now. A build writes into a
# directory, which is why the tests name `build/coverage.xml` and not a path at the
# root: a non-recursive diff would report `build` and read as covered.
mutation "29 the diff of what the gate changed is not recursive" "$GATE" \
  's/diff-tree -r --name-only "\$judged" "\$now"/diff-tree --name-only "\$judged" "\$now"/' \
  test/gate.bats "goes with the worktree"

mutation "29 the loop's own bookkeeping counts as a gate write" "$GATE" \
  's/"\$judged" "\$now" 2>\/dev\/null \|\n    gate__drop_bookkeeping/"\$judged" "\$now" 2>\/dev\/null/' \
  test/failures.bats "leaves it standing"

# Emptied rather than removed: the block that names the zone spans four lines, and
# a list that arrives empty silences it through the same path a gate that wrote
# nothing does. The ignored-zone line above it is untouched, so this entry cannot
# pass on the strength of [24]'s.
mutation "29 the rollback says nothing about what the gate changed" "$FAILURES" \
  's/"\$\(failures__minus "\$changed" "\$undone"\)"/""/' \
  test/failures.bats "leaves it standing"

# And the lie in the other direction: a filter that matches nothing filters nothing,
# so a path the rollback did put back is announced as one it could not. Recalibrated
# by [39], which replaced the word fence this used to blank with a whole-line
# membership test — same guarantee, and the edit that removes it is now the line that
# consults the list at all.
mutation "29 a path the rollback put back is named as one it could not" "$FAILURES" \
  's/    ! failures__in_list "\$item" "\$\{2:-\}" \|\| continue\n//' \
  test/failures.bats "did put back"

# ── [06] the review lens registry ────────────────────────────────────────────

# ── which lenses answer which ticket

mutation "06 an always-on lens is not always on" "$LENSES_LIB" \
  's/^lenses_want_standards\(\) \{/lenses_want_standards() { return 1;/m' \
  test/lenses.bats "answer every ticket"

# The other direction, and the one a table of predicates exists for: a gated lens
# that fires on everything is five sessions an iteration instead of two.
mutation "06 a gated lens fires on every ticket" "$LENSES_LIB" \
  's/^lenses__triggered_by\(\) \{/lenses__triggered_by() { return 0;/m' \
  test/lenses.bats "only looks like a sensitive one"

mutation "06 a tag on the ticket triggers nothing" "$LENSES_LIB" \
  's/  lenses_has_tag "\$ticket" "\$tag" \|\| rc=\$\?\n  \[ "\$rc" = 1 \] \|\| return 0\n//' \
  test/lenses.bats "tagged ticket, and a sensitive surface"

mutation "06 a configured path triggers nothing, only the tag does" "$LENSES_LIB" \
  's/  \[ -n "\$paths" \] \|\| return 1/  return 1/' \
  test/lenses.bats "meeting VISIBLE_PATHS"

# Both sides of the intersection are globs, so `src` against `src/auth/*` matches
# one way round only. Removing the second direction narrows the predicate silently.
mutation "06 the surface intersection is tried one way only" "$LENSES_LIB" \
  's/    gate_in_surface "\$paths" "\$entry" \&\& return 0\n//' \
  test/lenses.bats "directory a sensitive glob is under"

# The boundary [33] put here: the key is authored whitespace-separated and every
# list inside the pack travels one entry per line. Skip the conversion and the key
# arrives as one pattern carrying a space, matching nothing.
mutation "33 the lens path key is not converted where it is read" "$LENSES_LIB" \
  's/  paths="\$\(gate_authored_list "\$paths"\)"\n//' \
  test/lenses.bats "naming several globs"

# ── the registry is a registry

mutation "06 a lens LENSES names but nothing can run is let through" "$GATE" \
  's/  if unknown="\$\(lenses_unknown\)"; then/  if false; then/' \
  test/lenses.bats "stops the run at the door"

mutation "06 switching the judgement tier off is silent" "$GATE" \
  's/      gate__say "\$ticket: no review lens ran \(LENSES is empty\)[^\n]*\n/      :\n/' \
  test/lenses.bats "said out loud"

# ── what a lens is judged on

# The correction [29] left this ticket, planted the way the defect would come back:
# a lens that takes its own snapshot reviews files the session never wrote.
mutation "06 a lens snapshots its own tree instead of the judged one" "$LENSES_LIB" \
  's/  if \[ -z "\$tree" \] \|\| \[ -z "\$base" \]; then/  tree="\$(gate_tree_snapshot)"\n  if [ -z "\$base" ]; then/' \
  test/lenses.bats "not one of its own"

# Re-aimed by [35], which moved the guarantee this used to cover into the gate:
# the loop cannot reach a lens with an empty diff any more, so the test that holds
# the local half calls `lenses_review` directly. The line is still here and still
# load-bearing — a public function handed a base equal to its tree must refuse
# rather than spend a model — and the entry follows it.
mutation "06 an iteration that changed nothing is reviewed anyway" "$LENSES_LIB" \
  's/  \[ -n "\$files" \] \|\| return 1\n//' \
  test/lenses.bats "diff of nothing refuses"

mutation "06 the lens is shown the file names and not the diff" "$LENSES_LIB" \
  's/  lenses__patch "\$base" "\$tree" "\$max" \|\| truncated=1/  :/' \
  test/lenses.bats "not just the names"

# ── the verdict

mutation "06 a lens that said nothing counts green" "$LENSES_LIB" \
  's/^lenses__verdict\(\) \{/lenses__verdict() { printf "pass\\\\n"; return 0;/m' \
  test/lenses.bats "never said what it decided"

# A model quotes the instruction it was given on its way to an answer, and the diff
# under review can carry the token too — this repository's own does.
mutation "06 the first verdict in the stream decides, not the last" "$LENSES_LIB" \
  's/    tail -1 \| sed/    head -1 | sed/' \
  test/lenses.bats "last one in the stream"

mutation "06 a red lens does not redden the gate" "$GATE" \
  's/  gate__aggregate "\$lenses" \|\| agg=1/  gate__aggregate "\$lenses" || true/' \
  test/lenses.bats "red lens makes the gate red"

# ── the lens cannot write, prevention half

# Re-aimed by [31]: the spawn used to pass `--tools "$(lenses_tools)"` inline, and
# it now passes the whole posture. The guarantee is unchanged and still carried —
# emptying the tool set out of the posture leaves the lens with the built-in set,
# writes included — so the entry follows the line rather than being retired.
mutation "06 the lens is spawned with the tools that write" "$LENSES_LIB" \
  's/"--tools \$\(lenses_tools\) --strict-mcp-config --setting-sources user"/"--strict-mcp-config --setting-sources user"/' \
  test/lenses.bats "without the tools that write"

mutation "06 the read-only tool set is widened by one" "$LENSES_LIB" \
  's/Read,Grep,Glob/Read,Grep,Glob,Edit/' \
  test/lenses.bats "without the tools that write"

# ── the lens cannot write, verification half

mutation "06 what a lens wrote is named and left standing" "$GATE" \
  's/^gate__contain_lens_writes\(\) \{/gate__contain_lens_writes() { return 0;/m' \
  test/lenses.bats "is put back"

# The other half of the same function: undoing is not enough if a write that
# survived the undo still passes. Returning early rather than blanking the log, so
# the entry cannot pass on the strength of the message being gone.
mutation "06 a lens write that survived the undo passes anyway" "$GATE" \
  's/  \[ -n "\$left" \] \|\| return 0/  return 0/' \
  test/lenses.bats "cannot be undone refuses to pass"

mutation "06 a containment that cannot see the tree shrugs" "$GATE" \
  's/    gate__say "\$ticket: could not read the tree before the review lenses[^\n]*\n    return 1/    return 0/' \
  test/lenses.bats "cannot be read before the lenses"

# The stream is the mechanism's own write, and it lives under TMPDIR so that the
# mechanism puts nothing in the repository. Moved into the tree, the containment
# above notices it — which is what makes these two guarantees one story.
# The path moved into `lenses__stream` with [43], which gave the stream a second
# reader. Same guarantee, same test: the containment measures what a lens left in
# the tree it was judging, and the mechanism's own file must not be in it.
#
# **Retired by [97], measured VACUOUS on 28/10/2026.** The stream has a name only
# between its `mktemp` and its unlink, before the lens's session exists, so even
# made in the judged tree it is gone long before the containment's snapshot. What
# keeps the mechanism's own file out of the repository is that unlink (`97 … keeps
# its name`); the place under TMPDIR is now defence in depth — it moves [103]'s
# window, it does not close anything a test can see.

# ── the phase, and what it costs

mutation "06 the lenses are spawned on an already-red gate" "$GATE" \
  's/  if \[ "\$objective_rc" != 0 \]; then/  if false; then/' \
  test/lenses.bats "already red"

# A termination guarantee: taken out, the lens phase waits for a session that never
# returns, so the mutated run does not come back at all. The test that holds it
# carries its own deadline — see the [25] entries for why that is the only shape
# that works here.
mutation "06 a lens that never returns is left to hang" "$GATE" \
  's/^gate__await\(\) \{\n  local pids="\$1" names="\$2" watchdog='"''"' brc name rest rc owner\n/gate__await() {\n  local pids="\$1" names="\$2" watchdog='"''"' brc name rest rc owner\n  GATE_TIMEOUT=0\n/m' \
  test/lenses.bats "deadline of its own"

# ── the fake that drives all of the above

# A fake whose call slots race is a fake that cannot count concurrent sessions, and
# [06] is the first ticket that spawns any. The non-atomic version reported one call
# where three had happened and handed a test whichever prompt won.
mutation "06 the fake allocates its call slots without a test-and-set" "$SHIM" \
  's/  if mkdir "\$state\/claude.calls\/\$n" 2>\/dev\/null; then\n    break\n  fi/  if [ ! -d "\$state\/claude.calls\/\$n" ]; then\n    mkdir -p "\$state\/claude.calls\/\$n"\n    break\n  fi/' \
  test/lenses.bats "tagged ticket, and a sensitive surface"

# ── [31] the seal against its own criterion, and the lens posture ────────────

# The list is one printf per group, which is what makes each group mutable on its
# own: emptying one has to red the test that names that group's paths. The paths
# became one argument each with [33] — one path per line, so that a path carrying
# a space is one path — hence one quoted word per group member below.
mutation "31 what a fresh claude reads is not sealed" "$GATE" \
  's/  printf .%s.n. .CLAUDE.md. .CLAUDE.local.md.\n/  :\n/' \
  test/gate.bats "fresh claude reads"

mutation "31 a project MCP config is not sealed" "$GATE" \
  's/  printf .%s.n. ..mcp.json.\n/  :\n/' \
  test/gate.bats "fresh claude reads"

mutation "31 the capabilities a spawn picks up are not sealed" "$GATE" \
  's/  printf .%s.n. ..claude\/agents. ..claude\/commands. ..claude\/skills. ..claude\/hooks.\n/  :\n/' \
  test/gate.bats "fresh claude reads"

# The config the *next run* sources, under the name it actually carries. Reverting
# to the literal is precisely the defect [31] found: `RALPH_CONFIG` is an
# environment variable, and a run started with another value left its real
# configuration coverable by a write-surface.
mutation "31 the sourced config is sealed under a hard-coded name only" "$GATE" \
  's/^gate__sealed_config\(\) \{\n  local config="\$\{RALPH_CONFIG:-\}" root dir/gate__sealed_config() {\n  local config="" root dir/m' \
  test/gate.bats "under the name it carries"

# The path-shape trap, and it fails *open*: `$PWD` is logical, git answers the
# physical path, so a literal prefix test seals nothing and says nothing about it.
# Aimed at the config side because that is the side that carries it — git normalises
# its own answer, so a `pwd -P` on the root was a line nothing could make red, and
# it is gone rather than sitting here as an entry that always says ok.
mutation "31 the sourced config is compared without resolving its own path" "$GATE" \
  's/  dir="\$\(cd "\$\(dirname "\$config"\)" 2>\/dev\/null \&\& pwd -P\)" \|\| return 0/  dir="\$(dirname "\$config")"/' \
  test/gate.bats "under the name it carries"

# The two channels `--tools` does not govern. Both were probed against the real
# binary on 30/07/2026: an MCP server's command is launched and its tools reach the
# model, and a hook in the project's settings runs on the judge's first tool call.
mutation "31 a lens loads the MCP servers of the tree it judges" "$LENSES_LIB" \
  's/ --strict-mcp-config//' \
  test/lenses.bats "starts sterile"

mutation "31 a lens loads the settings of the tree it judges" "$LENSES_LIB" \
  's/ --setting-sources user//' \
  test/lenses.bats "starts sterile"

# And the fake that holds both. It reports what it would have loaded; a fake that
# always answered "nothing" would make the two entries above pass with the flags
# gone, which is the exact failure mode this file was written for.
mutation "31 the fake reports no MCP server whatever it was called with" "$SHIM" \
  's/if \[ "\$strict_mcp" = 0 \] \&\& \[ -f "\$PWD\/.mcp.json" \]; then/if false; then/' \
  test/lenses.bats "starts sterile"

mutation "31 the fake reports no project config whatever it was called with" "$SHIM" \
  's/  \*,project,\*\) record_config .claude\/settings.json CLAUDE.md ;;/  *,nothing,*) : ;;/' \
  test/lenses.bats "starts sterile"

# ── [27] two tickets, one number ─────────────────────────────────────────────

mutation "27 a stray keeps the number another ticket has" "$FAILURES" \
  's/    if ! renamed_to="\$\(tracker_renumber "\$stray"\)" \|\| \[ -z "\$renamed_to" \]; then/    if true; then/' \
  test/failures.bats "one number"

mutation "27 the renumber moves a ticket nothing collides with" "$TRACKER" \
  's/  if \[ "\$carriers" -le 1 \]; then/  if false; then/' \
  test/tracker-local.bats "nobody shares"

mutation "27 a ticket named after the number alone counts as a collision" "$TRACKER" \
  's/  if \[ ! -f "\$dir\/\$nn.md" \]; then/  if true; then/' \
  test/tracker-local.bats "number alone"

mutation "27 nothing looks at the tracker before the run starts" "$TRACKER_IFACE" \
  's/^tracker_preflight\(\) \{/tracker_preflight() { return 0;/m' \
  test/loop-happy-path.bats "duplicate number is named"

mutation "27 the duplicate is named without saying what it blocks" "$TRACKER_IFACE" \
  's/      tracker__is_ambiguous "\$ids" "\$dep" \|\| continue\n/      continue\n/' \
  test/tracker-local.bats "takes out of the frontier"

mutation "27 the next number is deduced from a session's filenames" "$TRACKER" \
  's/awk .BEGIN \{ m = 0 \} length\(\$1\) <= 15 \{/awk \x27BEGIN { m = 0 } {/' \
  test/tracker-local.bats "too wide to be arithmetic"

mutation "27 the next number is never checked against the directory" "$TRACKER" \
  's/  while tracker_local__number_taken "\$dir" "\$\(printf .%02d. "\$nn"\)"; do\n    nn=\$\(\(nn \+ 1\)\)\n  done\n//' \
  test/tracker-local.bats "checked against the directory"

mutation "27 the finding is printed but never journalled" "$LOOP" \
  's/    loop_journal_append "\$subject" "\$outcome" 0 0 0\n//' \
  test/loop-happy-path.bats "duplicate number is named"

# ── [35] an iteration that delivered nothing ─────────────────────────────────

mutation "35 an iteration that changed no file is resolved" "$GATE" \
  's/^gate__nothing_delivered\(\) \{/gate__nothing_delivered() { return 1;/m' \
  test/gate.bats "answered and wrote nothing resolves nothing"

# The other direction, and it is the one [34] paid for: `nothing changed` and
# `nobody could look` are the same silence, and reading the second as the first
# turns a fail-closed into the very false delivered this ticket exists to refuse.
mutation "35 a measurement it could not take is read as nothing delivered" "$GATE" \
  's/  if \[ -z "\$now" \] \|\| ! changed="\$\(gate_changed_files "\$base" "\$now"\)"; then\n    return 1\n  fi/  changed="\$(gate_changed_files "\$base" "\$now")" || changed=""/' \
  test/gate.bats "could not read is not read as nothing to deliver"

# The findings of `gate_frontier` ride on the scope-guard's output, and the
# scope-guard is not started on this path. Without this loop a session that moved
# an ignore rule and wrote nothing would have its move put back in silence ([30]).
mutation "35 a frontier moved on this path is put back without a word" "$GATE" \
  's/      gate__say "\$ticket: \$finding"/      :/' \
  test/gate.bats "moved the ignore frontier is still told so"

mutation "35 the loop journals it as an ordinary red gate" "$LOOP" \
  's/      \[ "\$\{RALPH_GATE_NOTHING_DELIVERED:-0\}" = 0 \] \|\| outcome=nothing-delivered\n//' \
  test/gate.bats "answered and wrote nothing resolves nothing"

# Renamed rather than deleted: the outcome then falls through to the `*)` arm and
# is classified `crash`, which is what a classifier that does not know about this
# route would make of it.
mutation "35 nothing delivered is classified as something else entirely" "$FAILURES" \
  's/    nothing-delivered\)/    never-happens)/' \
  test/failures.bats "nothing ever delivers"

mutation "35 a ticket nothing delivered is escalated as a failed implementation" "$FAILURES" \
  's/          reason=nothing-delivered\n//' \
  test/failures.bats "nothing ever delivers"

# The note is the whole of the routing on this path — there is no verdict and no
# branch to read — so the way to remove what it promises is to take the question
# out of the sentence.
mutation "35 the escalated ticket does not say what to ask about it" "$FAILURES" \
  's/so the question is why this ticket makes a session do nothing/so somebody should look at it/' \
  test/failures.bats "nothing ever delivers"

mutation "35 a forensic branch is written for an attempt that wrote nothing" "$FAILURES" \
  's/  if \[ -n "\$reason" \] && \[ "\$class" != nothing-delivered \]; then/  if [ -n "\$reason" ]; then/' \
  test/failures.bats "nothing ever delivers"

# And the fake that makes the whole suite mean something now. A session that
# delivers is the cooperative case since [35], so a fake that writes nothing puts
# every green in this suite on the failure path — which is exactly the world the
# defect lived in for thirty-five tickets.
mutation "35 the fake session delivers nothing by default" "$SHIM" \
  's/elif \[ ! -f "\$state\/session.silent" \]; then/elif false; then/' \
  test/gate.bats "green on every branch is what resolves a ticket"

# ── [32] the frontier put back where no gate judged ──────────────────────────
#
# Each entry aims at the *class* that reaches the restore and never at the restore
# itself, which is [30]'s and already has its entries: what this ticket delivers is
# that the two classes nothing gated get there at all.

mutation "32 an iteration no gate judged keeps its widened frontier" "$FAILURES" \
  's/      \[ "\$\{RALPH_GATE_FRONTIER_READ:-0\}" = 1 \] \|\| failures__frontier "\$ticket"/      :/' \
  test/failures.bats "crashed cannot leave the ignore frontier widened"

# The correction placed on the path that happened to be probed — which is exactly
# what [30] shipped, and why every class is named by a test of its own.
mutation "32 only the class the probe used gets its frontier back" "$FAILURES" \
  's/^    crash \| timeout \| budget\)$/    crash)/m' \
  test/failures.bats "cut short cannot leave it widened either"

# And the other way the correction goes wrong: bolted on unconditionally, so the
# paths a gate already handled speak twice about one movement.
#
# The edit takes the whole `case` away and not just its class list, and that is
# [43] rather than convenience: from that ticket on, "one caller per iteration" is
# held by two things — the class list *and* the flag the gate raises once it has
# read the frontier. Widening the list alone leaves the flag holding it, so the
# mutation would apply cleanly and this test would stay green while nothing had
# been removed. Diagnosed rather than rewritten: the guarantee has two owners now,
# so the edit has to remove both.
mutation "32 the restore is bolted onto every class, gated or not" "$FAILURES" \
  's/  case "\$class" in\n    crash \| timeout \| budget\)\n      \[ "\$\{RALPH_GATE_FRONTIER_READ:-0\}" = 1 \] \|\| failures__frontier "\$ticket"\n      ;;\n  esac/  failures__frontier "\$ticket"/' \
  test/failures.bats "once, not twice"

# The cause line behind [24]'s consequence, on the path where `gate__report_frontier`
# never runs: without it a human reads "this rollback could not undo … lib/" with
# nothing saying a session had just decided to hide it.
mutation "32 nothing names the tree rules a crashed session wrote" "$FAILURES" \
  's/  if moved="\$\(gate_moved_tree_rules\)"; then/  if false; then/' \
  test/failures.bats "named before it goes"

# ── [36] a deadline that fires for a run that is gone ────────────────────────
#
# Every entry here has a twin that points the other way, and that is the shape of
# the ticket rather than a habit: two of the three guarantees are ways of *not*
# firing, so a correction that disarmed the deadline outright would satisfy them
# both — and leave the suite green with the deadline gone, which is the false green
# [28] paid for on a fake's sleep.

mutation "36 a deadline fires for a run that is gone" "$GATE" \
  's/  proc_countdown "\$owner" "\$limit" \|\| return 0\n//' \
  test/gate.bats "run that armed it is gone"

mutation "36 a countdown serves out a run that is gone" "$PROC" \
  's/    if proc_owner_gone; then return 1; fi\n//' \
  test/proc.bats "shell that armed it is gone"

mutation "36 a deadline fires at a pid that changed hands" "$GATE" \
  's/    \[ "\$\(proc_parent_of "\$pid"\)" = "\$parent" \] \|\| continue\n//' \
  test/gate.bats "changed hands"

# The other half of the same line, and the piège the ticket wrote down: a deadline
# that gives up as soon as there is nothing left to kill loses the *cause*.
# `gate__aggregate` says "red (timed out)" rather than "red (no verdict)" on the
# strength of it, and a branch that overran is where both are true at once.
# Re-anchored by [92]: the answer is the deadline's own exit status now and not a
# marker in the gate's directory, so the edit moves the answer inside the loop
# instead of removing a write — a deadline that killed nobody then comes back 0.
mutation "36 a deadline that fires at nobody loses the cause" "$GATE" \
  's/    proc_kill_tree "\$pid"\n  done\n  return "\$GATE_WATCHDOG_FIRED"/    proc_kill_tree "\$pid"\n    return "\$GATE_WATCHDOG_FIRED"\n  done\n  return 0/' \
  test/gate.bats "changed hands"

# And the disarming one. It has to name the test that proves the deadline still
# *works*, because every other test of the pack is satisfied by a deadline that
# never fires.
mutation "36 no deadline ever serves its time" "$PROC" \
  's/^proc_countdown\(\) \{/proc_countdown() { return 1;/m' \
  test/gate.bats "run that armed it is there"

mutation "36 the session's grace fires at a pid that changed hands" "$MONITOR" \
  's/  \[ "\$\(proc_parent_of "\$pid"\)" = "\$parent" \] \|\| return 0\n//' \
  test/smart-zone.bats "changed hands"

# ── [125] a deadline is handed its armer, never finds it ─────────────────────
#
# Until [125] a deadline *discovered* its owner: its parent, read through `ps`
# after the fork. An armer killed in the ~16 ms before that reading had already
# handed the deadline to init, so the owner recorded was 1, the parent at every
# step, and the deadline served its whole time — and the gate's watchdog took down
# a target orphaned by the same kill (measured, `.scratch/ralph-pack/sondes/
# triage-125/`). The first two entries put discovery back, both halves of it at
# once, and must turn red both tests that kill the armer before the take: the
# unit's, and the gate's two instants before it. Both tests order the kill on a
# marker the deadline writes (`write_deadline_marker`), so neither depends on how
# fast the machine is — the race that made `36 a deadline fires for a run that is
# gone` VACUOUS under load in [127] and [126] is closed by construction there.
mutation "125 a deadline discovers its owner again" "$PROC" \
  's/  proc_owner_take "\$owner" \|\| return 1\n/  proc_owner_take || return 1\n/; s/  PROC_OWNER="\$\{1:-\}"\n/  PROC_OWNER="\${1:-\$(proc_parent_of "\$PROC_OWNED")}"\n/' \
  test/proc.bats "killed before it takes its owner"

mutation "125 the gate's deadline discovers its owner again" "$PROC" \
  's/  proc_owner_take "\$owner" \|\| return 1\n/  proc_owner_take || return 1\n/; s/  PROC_OWNER="\$\{1:-\}"\n/  PROC_OWNER="\${1:-\$(proc_parent_of "\$PROC_OWNED")}"\n/' \
  test/gate.bats "run that armed it is gone, killed before"

# And one per caller, the name its armer hands in replaced by one that is not the
# armer, asked of the witness that the caller's deadline still fires. Each witness
# goes red because the deadline is refused at its take — its parent is not the pid
# it was handed — and never serves: a gate that hangs, a session never KILLed, a
# server never stopped, a line never taken down. Measured: all four witnesses red
# when no deadline serves at all (triage-125/q3), and each one here on its own.
#
# `$PPID` and not `$$`, and the trap is the one the ticket wrote down: `$$` is not
# always a wrong pid. It names the run, and a test that arms from the shell of the
# stand-in run — `pack_run` calling `playthrough__bounded` directly, as the
# playthrough's witness does — *is* the run: there `$$` is the armer, and the
# mutation stays green for a reason that has nothing to do with coverage. Measured
# on 16/12/2026: with `$$`, the gate's, the session's and the evaluation's witnesses
# go red, the playthrough's stays green in three seconds. `$PPID` is never the
# shell that reads it, in any subshell, so it is wrong everywhere: all four red,
# each on "the deadline did not fire" (the run comes back 0 after the `sleep 30`
# finished on its own; the session is never KILLed; the server is not stopped, no
# 143; the line is not refused).
mutation "125 the gate hands its deadline somebody else's name" "$GATE" \
  's/      proc_self\n      owner="\$PROC_SELF"\n      # shellcheck disable=SC2086\n/      proc_self\n      owner="\$PPID"\n      # shellcheck disable=SC2086\n/' \
  test/failures.bats "hangs is red"

mutation "125 the session's grace is handed somebody else's name" "$MONITOR" \
  's/  proc_self\n  owner="\$PROC_SELF"\n  monitor__reaper/  proc_self\n  owner="\$PPID"\n  monitor__reaper/' \
  test/smart-zone.bats "killed after the grace"

mutation "125 the playthrough hands its deadline somebody else's name" "$PLAYTHROUGH" \
  's/      proc_self\n      owner="\$PROC_SELF"\n      \(\n/      proc_self\n      owner="\$PPID"\n      (\n/' \
  test/playthrough.bats "deadline stopped is not accused"

mutation "125 a bounded evaluation hands its deadline somebody else's name" "$PROC" \
  's/    proc_self\n    owner="\$PROC_SELF"\n    \(\n/    proc_self\n    owner="\$PPID"\n    (\n/' \
  test/proc.bats "taken down at its bound, said, and refused"

# What the pack leaves outside the repository. The age condition is the entry that
# would have been vacuous without a fresh directory in the fixture: the run reports
# before it makes any temporary directory of its own, so with only stale ones
# staged the count reads the same either way.
mutation "36 nothing names what earlier runs left in TMPDIR" "$LOOP" \
  's/  proc_lines "\$\(gate_leftovers \|\| true\)"\n  for leftovers in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n    \[ -n "\$leftovers" \] \|\| continue\n    loop_log "\$leftovers"\n  done\n//' \
  test/gate.bats "left behind in TMPDIR"

mutation "36 a run beside this one is counted as a leak" "$GATE" \
  's/ -mtime \+0 2>\/dev\/null/ 2>\/dev\/null/' \
  test/gate.bats "left behind in TMPDIR"

# ── [17] languages ───────────────────────────────────────────────────────────
#
# The rule "durable prose is written in LANG_ARTIFACT" lived in the session
# prompt for thirty tickets with nothing keeping it, so almost every entry here
# names a guarantee that used to be a sentence. Two shapes need care.
#
# The refusals — the three in the preflight and the fail-closed in the branch —
# are ways of *not* passing, and a language gate that refused everything would
# satisfy every one of them. Each has a twin below that removes the ability to
# pass and names a green test, the rule [36] wrote down.
#
# And one guarantee is an **absence**: no session this loop spawns is told
# LANG_INTERACT. There is no line to delete, so that mutation *inserts* the key
# into the prompt and the test that must notice is a refutation.

mutation "17 no branch of the gate looks at the language" "$GATE" \
  's/  if lang_enabled; then\n    names="\$names lang"\n  fi\n//' \
  test/lang.bats "another language than LANG_ARTIFACT is red"

mutation "17 the share of the expected language is not compared" "$LANGLIB" \
  's/    \[ \$\(\(hits \* 100\)\) -lt \$\(\(pct \* total\)\) \] \|\| continue/    [ 1 = 0 ] || continue/' \
  test/lang.bats "another language than LANG_ARTIFACT is red"

mutation "17 nothing counts as a prose file" "$LANGLIB" \
  's/  prose="\$\(lang_prose_paths\)"/  prose=""/' \
  test/lang.bats "another language than LANG_ARTIFACT is red"

# The twin of the three above: a branch that refuses everything satisfies them
# all, so this one has to make a green iteration go red.
mutation "17 the language branch refuses every iteration" "$LANGLIB" \
  's/^lang_check\(\) \{/lang_check() { return 1;/m' \
  test/lang.bats "quoted foreign terms and all"

# An edit matches the file, not the config — the half a share against a config
# key cannot express.
mutation "17 an edit is judged against LANG_ARTIFACT, not against the file" "$LANGLIB" \
  's/^lang__expected\(\) \{\n  local base="\$1" file="\$2" total hits dominant dhits/lang__expected() {\n  printf "%s artifact\\\\n" "\${LANG_ARTIFACT:-en}"; return 0;\n  local base="\$1" file="\$2" total hits dominant dhits/m' \
  test/lang.bats "matches the language of the file"

# And where that language is read from. A control whose input the controlled
# writes is not a control: off the working tree, every file matches itself.
#
# The first shape of this entry read `HEAD:$file` and came back VACUOUS, which is
# the finding rather than a mutation to fix: a session does not commit, so at gate
# time HEAD carries exactly what the base tree does. What the controlled writes is
# the *working tree*, and that is the only baseline that is not a baseline.
mutation "17 the language of a file is read after the session, not before" "$LANGLIB" \
  's/\$\(proc_git cat-file -p "\$base:\$file" 2>\/dev\/null \| lang_measure/\$(cat "\$file" 2>\/dev\/null | lang_measure/' \
  test/lang.bats "read from before the session"

# [29] one branch further along: the suite is writing in the working tree while
# this runs, so reading a file off disk returns a verdict nobody else is judging.
mutation "17 the branch reads the working tree instead of the tree it judges" "$LANGLIB" \
  's/\$\(proc_git cat-file -p "\$now:\$file" 2>\/dev\/null \| lang_measure "\$expected"\)/\$(cat "\$file" 2>\/dev\/null | lang_measure "\$expected")/' \
  test/lang.bats "not what the suite writes beside it"

mutation "17 a file with too little prose is judged anyway" "$LANGLIB" \
  's/    if \[ "\$\{total:-0\}" -lt "\$min" \]; then\n      undecided=\$\(\(undecided \+ 1\)\)\n      continue\n    fi\n//' \
  test/lang.bats "too little prose is not judged"

mutation "17 a word two languages claim votes for both" "$LANGLIB" \
  's/          if \(f\[j\] in claim\) \{ if \(claim\[f\[j\]\] != f\[1\]\) claim\[f\[j\]\] = "" \}\n          else claim\[f\[j\]\] = f\[1\]/          claim[f[j]] = f[1]/' \
  test/lang.bats "claim votes for neither"

# The exemption, and the count that keeps it from being a silent off switch.
mutation "17 the pack's own prose is judged against the project's language" "$LANGLIB" \
  's/    if gate_under_path "\$file" "\$exempt"; then/    if false; then/' \
  test/lang.bats "own files are exempt"

mutation "17 what the exemption took out is not counted" "$LANGLIB" \
  's/      skipped=\$\(\(skipped \+ 1\)\)\n//' \
  test/lang.bats "own files are exempt"

# A name git prints quoted is dropped by the prose glob as well, so removing the
# count is enough to make it vanish in silence — which is the whole point of
# counting it ([39]).
mutation "17 a name nothing can address vanishes in silence" "$LANGLIB" \
  's/      unaddressable=\$\(\(unaddressable \+ 1\)\)\n//' \
  test/lang.bats "prints quoted is counted"

mutation "17 the coverage line is never printed" "$GATE" \
  's/^gate__report_lang\(\) \{/gate__report_lang() { return 0;/m' \
  test/lang.bats "too little prose is not judged"

mutation "17 a run with the gate off looks like a run that was checked" "$GATE" \
  's/    gate__say "\$ticket: the language gate is off \(LANG_CHECK=off\): nothing here checked what language this iteration wrote its prose in"\n//' \
  test/lang.bats "switch the gate off"

# The fail-closed, and it is deliberately not the scope-guard's.
mutation "17 a tree this branch cannot read is read as having no prose" "$LANGLIB" \
  's/    printf .the language gate could not read the working tree — refusing to pass it\\n.\n    return 1/    return 0/' \
  test/lang.bats "cannot read refuses to pass"

# The preflight's three, each the switched-off-by-typo shape.
mutation "17 a LANG_ARTIFACT with no word list starts the run anyway" "$LANGLIB" \
  's/  if ! lang_known "\$\{LANG_ARTIFACT:-\}"; then/  if false; then/' \
  test/lang.bats "no words for is refused"

mutation "17 a LANG_CHECK that is neither on nor off is read as off" "$LANGLIB" \
  's/  case "\$\{LANG_CHECK:-on\}" in\n    on \| off\) ;;/  case "on" in\n    on | off) ;;/' \
  test/lang.bats "neither on nor off is refused"

mutation "17 a threshold that is not a fraction is taken as it stands" "$LANGLIB" \
  's/exit \(t ~ \/\^\(0\(\\\.\[0-9\]\+\)\?\|1\(\\\.0\+\)\?\|\\\.\[0-9\]\+\)\$\/ && t \+ 0 > 0\) \? 0 : 1/exit 0/' \
  test/lang.bats "not a fraction is refused"

mutation "17 an empty prose list leaves nothing to judge, in silence" "$LANGLIB" \
  's/  if \[ -z "\$\(lang_prose_paths\)" \]; then/  if false; then/' \
  test/lang.bats "silently leave nothing to judge"

mutation "17 a floor of zero words divides by zero instead of judging" "$LANGLIB" \
  's/    .. \| \*\[!0-9\]\* \| 0\)\n      printf .ralph: LANG_CHECK_MIN_HITS/    '"''"' | *[!0-9]*)\n      printf '"'"'ralph: LANG_CHECK_MIN_HITS/' \
  test/lang.bats "silently leave nothing to judge"

# And their twin: a preflight that refuses everything satisfies all five.
mutation "17 the preflight refuses every project" "$LANGLIB" \
  's/^lang_preflight\(\) \{/lang_preflight() { return 1;/m' \
  test/lang.bats "quoted foreign terms and all"

mutation "17 the preflight is never asked" "$GATE" \
  's/  lang_preflight \|\| rc=1\n//' \
  test/lang.bats "no words for is refused"

# The rule handed to the session, and the wiring that hands it over.
mutation "17 the session is told nothing about the language" "$LANGLIB" \
  's/^lang_session_rules\(\) \{/lang_session_rules() { return 0;/m' \
  test/lang.bats "prompt carries LANG_ARTIFACT"

mutation "17 the loop stops asking for the rule" "$LOOP" \
  's/^    "\$\(lang_session_rules\)" \\\n//m' \
  test/lang.bats "prompt carries LANG_ARTIFACT"

# It says "checked" only where it is. A prompt that claims a guarantee nothing
# keeps is the exact confusion this ticket was opened to remove.
mutation "17 the prompt claims the rule is checked with the gate off" "$LANGLIB" \
  's/  lang_enabled \|\| return 0\n  printf \x27%s\\n\x27 \\\n    \x27  This one is checked/  printf \x27%s\\n\x27 \\\n    \x27  This one is checked/' \
  test/lang.bats "prompt carries LANG_ARTIFACT"

# The absence. There is no line to remove, so this one puts the key in — and the
# test that has to notice is a refutation.
mutation "17 an AFK session is handed LANG_INTERACT" "$LANGLIB" \
  's/  local artifact="\$\{LANG_ARTIFACT:-en\}"/  local artifact="\${LANG_ARTIFACT:-en} (speaking \${LANG_INTERACT:-en})"/' \
  test/lang.bats "never told LANG_INTERACT"

# ── [08] the usage budget ────────────────────────────────────────────────────
#
# Two shapes need care, and both were written down before the entries.
#
# The refusals — six in the preflight, the cap on a pause, the stop on a weekly
# wall — are ways of *not* spawning, and a budget module that blocked everything
# would satisfy every one of them. Each has a twin here that removes the ability
# to block and names a test that has to stay green ([36]).
#
# And three guarantees are terminations: the cap on a pause, the rule that two
# pauses in a row stop the run, and the stepped sleep a stop can interrupt.
# Removed, they do not fail — they sleep. The tests that carry them bound
# themselves, either by running the loop in the background with a deadline of
# their own or by naming a span the mutated path has to sit through, so a
# mutation that took the bound away comes back red instead of leaving this
# script blocked on a planted defect ([25]).

mutation "08 the budget never blocks a spawn" "$BUDGET" \
  's/^budget_check\(\) \{/budget_check() { return 0;/m' \
  test/budget.bats "a spent session window is waited out"

mutation "08 the budget blocks every spawn" "$BUDGET" \
  's/^budget_check\(\) \{/budget_check() { RALPH_BUDGET_STATE=blocked; RALPH_BUDGET_WINDOW=five_hour; RALPH_BUDGET_RESET=0; RALPH_BUDGET_SOURCE=endpoint; return 1;/m' \
  test/budget.bats "under the thresholds"

mutation "08 a window nothing could read counts as nothing used" "$BUDGET" \
  's/  \[ -n "\$object" \] \|\| return 1/  [ -n "\$object" ] || { printf "0 0\\n"; return 0; }/' \
  test/budget.bats "not read as zero"

mutation "08 the utilisation is never compared to the threshold" "$BUDGET" \
  's/      \[ "\$pct" -ge "\$thresh" \] \|\| continue/      [ 1 = 0 ] || continue/' \
  test/budget.bats "a spent session window is waited out"

mutation "08 the weekly limit is waited out like a session window" "$LOOP" \
  's/      if \[ "\$\{RALPH_BUDGET_WINDOW:-\}" != five_hour \]; then/      if false; then/' \
  test/budget.bats "a weekly limit stops the run"

mutation "08 a reset beyond the cap is slept to anyway" "$BUDGET" \
  's/  \[ "\$span" -le "\$\{BUDGET_MAX_PAUSE:-21600\}" \] \|\| return 1\n//' \
  test/budget.bats "further out than the cap"

mutation "08 a window still blocked after its reset is waited out again" "$LOOP" \
  's/      if \[ "\$budget_paused" = 1 \]; then/      if false; then/' \
  test/budget.bats "still blocked after its own reset"

mutation "08 a pause holds the stop until the reset" "$BUDGET" \
  's/    \[ "\$\{RALPH_STOP:-0\}" = 0 \] \|\| return 1\n//' \
  test/budget.bats "honoured now, not at the reset"

mutation "08 the cached answer survives the pause it preceded" "$BUDGET" \
  's/      BUDGET__CACHE_BODY=..\n      BUDGET__CACHE_AT=0\n//' \
  test/budget.bats "a spent session window is waited out"

mutation "08 the endpoint is asked without a User-Agent" "$BUDGET" \
  's/  else\n    proc_curl -sS --max-time "\$BUDGET__REQUEST_SECONDS" \\\n      -H "User-Agent: \$\{USAGE_UA:-\}" \\\n/  else\n    proc_curl -sS --max-time "\$BUDGET__REQUEST_SECONDS" \\\n/' \
  test/budget.bats "with its User-Agent"

mutation "08 the answer is never cached" "$BUDGET" \
  's/"\$\{USAGE_CACHE_TTL:-180\}"/0/' \
  test/budget.bats "two iterations, one question"

mutation "08 the cache never expires" "$BUDGET" \
  's/"\$\{USAGE_CACHE_TTL:-180\}"/999999/' \
  test/budget.bats "a cache that expires"

mutation "08 the classifier is never asked" "$LOOP" \
  's/    failed \| nothing-delivered\)/    never-a-real-outcome)/' \
  test/budget.bats "not an attempt at the ticket"

mutation "08 a red gate is forgiven for being hungry" "$LOOP" \
  's/    failed \| nothing-delivered\)/    failed | nothing-delivered | gate-red)/' \
  test/budget.bats "not forgiven for being hungry"

mutation "08 a session a deadline cut is read as a budget pause" "$LOOP" \
  's/    failed \| nothing-delivered\)/    failed | nothing-delivered | session-stalled)/' \
  test/budget.bats "whatever its stream says about quota"

mutation "08 a refused session is billed a retry" "$FAILURES" \
  's/^    budget\)\n      # No count/    budget-never-matches)\n      # No count/m' \
  test/budget.bats "not an attempt at the ticket"

mutation "08 a refused ticket is left claimed" "$FAILURES" \
  's/    tracker_unclaim "\$ticket"\n    RALPH_FAILURE_ACTION=given-back\n    failures__log "\$ticket: given back with no retry/    RALPH_FAILURE_ACTION=given-back\n    failures__log "\$ticket: given back with no retry/' \
  test/budget.bats "not an attempt at the ticket"

mutation "08 the disposition line says a retry was spent" "$FAILURES" \
  's/  elif \[ "\$class" = budget \]; then/  elif false; then/' \
  test/budget.bats "not an attempt at the ticket"

mutation "08 a refused session keeps its writes for the next iteration to adopt" "$FAILURES" \
  's/  failures_rollback "\$pre" "\$base" "\$tree" \|\| true/  [ "\$class" = budget ] || failures_rollback "\$pre" "\$base" "\$tree" || true/' \
  test/budget.bats "does not leave half a file"

mutation "08 a refused session keeps the ignore frontier it widened" "$FAILURES" \
  's/^    crash \| timeout \| budget\)$/    crash | timeout)/m' \
  test/budget.bats "widened by a refused session"

mutation "08 the in-band signal is never believed" "$BUDGET" \
  's/^budget_refused\(\) \{/budget_refused() { return 1;/m' \
  test/budget.bats "when the endpoint says nothing"

mutation "08 every session looks refused" "$BUDGET" \
  's/^budget_refused\(\) \{/budget_refused() { return 0;/m' \
  test/budget.bats "still a crash"

# The opus guard of [08], on the limit that replaced it ([119]): the endpoint
# answers `seven_day_opus` as null, and a model's weekly limit is a row of
# `limits[]`, spent by a run whose MODEL names it. Both directions of ignoring
# MODEL, on the twins that run the same answer.
mutation "08 a per-model limit gates a run that does not spend it" "$BUDGET" \
  's/^budget__spends\(\) \{/budget__spends() { return 0;/m' \
  test/budget.bats "watched only by a run that spends it"

mutation "08 a per-model limit is never watched" "$BUDGET" \
  's/^budget__spends\(\) \{/budget__spends() { return 1;/m' \
  test/budget.bats "the weekly limit of the model a run spends stops it"

mutation "08 a budget that is off is asked anyway" "$BUDGET" \
  's/^budget_enabled\(\) \{/budget_enabled() { return 0;/m' \
  test/budget.bats "run without a usage budget"

mutation "08 the budget is off for every project" "$BUDGET" \
  's/^budget_enabled\(\) \{/budget_enabled() { return 1;/m' \
  test/budget.bats "a spent session window is waited out"

mutation "08 what nobody watched is never said" "$BUDGET" \
  's/^budget__say_once\(\) \{/budget__say_once() { return 0;/m' \
  test/budget.bats "run without a usage budget"

mutation "08 the preflight is never asked" "$LOOP" \
  's/  budget_preflight \|\| rc=1\n//' \
  test/budget.bats "neither on nor off is refused"

mutation "08 the preflight refuses every project" "$BUDGET" \
  's/^budget_preflight\(\) \{/budget_preflight() { return 1;/m' \
  test/budget.bats "under the thresholds"

mutation "08 a BUDGET_CHECK that is neither on nor off is read as off" "$BUDGET" \
  's/  case "\$\{BUDGET_CHECK:-on\}" in\n    on \| off\) ;;/  case "on" in\n    on | off) ;;/' \
  test/budget.bats "neither on nor off is refused"

mutation "08 a threshold that is not a fraction is taken as it stands" "$BUDGET" \
  's/  if ! budget__is_fraction "\$\{THRESH_5H:-\}"; then/  if false; then/' \
  test/budget.bats "not a fraction is refused"

mutation "08 an empty User-Agent starts a run that can only collect 429s" "$BUDGET" \
  's/  if \[ -z "\$\{USAGE_UA:-\}" \]; then/  if false; then/' \
  test/budget.bats "unmeasured in silence"

mutation "08 an endpoint nobody named is asked anyway" "$BUDGET" \
  's/  if \[ -z "\$\{USAGE_URL:-\}" \]; then/  if false; then/' \
  test/budget.bats "unmeasured in silence"

mutation "08 a cap of zero turns every window into a stopped run, in silence" "$BUDGET" \
  's/  case "\$\{BUDGET_MAX_PAUSE:-\}" in/  case "21600" in/' \
  test/budget.bats "unmeasured in silence"

mutation "08 a cache TTL nobody can read is taken as it stands" "$BUDGET" \
  's/  case "\$\{USAGE_CACHE_TTL:-\}" in/  case "180" in/' \
  test/budget.bats "unmeasured in silence"

# Not a guarantee of the pack but of the suite, and it is the finding this ticket
# tripped over: the surface list only ever checked one of its two directions, so
# three keys [17] added were missing from it and nothing noticed.
mutation "08 a config key nobody listed goes unnoticed" "$EXAMPLE" \
  's/^BUDGET_CHECK=/BUDGET_UNLISTED="x"\nBUDGET_CHECK=/m' \
  test/smoke.bats "configuration surface"

# ── [13] per-ticket concurrency ──────────────────────────────────────────────

mutation "13 an iteration runs in the tree the run was started in" "$LOOP" \
  's/^loop__iterate\(\) \{/loop__iterate() { set -- "\$1" "\$2" "\$(ralph_project_root)" "\$4";/m' \
  test/loop-happy-path.bats "isolated worktree"

# Anchored on the line above it, and that is the header's own warning read the
# hard way: `  concurrency_worktree_drop "$tree"` also matches *inside* the
# four-space copy on the error path, which comes first in the file — so the
# mutation applied cleanly to a branch nothing takes and reported VACUOUS about
# a test that was fine.
mutation "13 the worktree is never given back" "$LOOP" \
  's/  rm -rf "\$pin"\n  concurrency_worktree_drop "\$tree"\n/  rm -rf "\$pin"\n/' \
  test/concurrency.bats "gives it back"

mutation "13 the parallelism cap is ignored" "$LOOP" \
  's/    if \[ "\$\(loop__inflight_count\)" -ge "\$CONCURRENCY_CAP" \]; then/    if false; then/' \
  test/concurrency.bats "one after the other"

mutation "13 MAX_PARALLEL means nothing" "$CONCURRENCY" \
  's/^concurrency_cap\(\) \{/concurrency_cap() { CONCURRENCY_CAP=1; return 0;/m' \
  test/concurrency.bats "ground at the same time"

mutation "13 a nearly spent window buys the whole cap" "$CONCURRENCY" \
  's/  slots=\$\(\(\(want \* head \+ 99\) \/ 100\)\)/  slots="\$want"/' \
  test/concurrency.bats "buys fewer slots"

mutation "13 nothing says the subscription is unmeasured" "$CONCURRENCY" \
  's/    concurrency__say_once headroom \\\n      "no usage window was measured[^\n]*\n/    :\n/' \
  test/concurrency.bats "buys fewer slots"

mutation "13 two tickets never clash" "$CONCURRENCY" \
  's/^concurrency_clashes\(\) \{/concurrency_clashes() { return 1;/m' \
  test/concurrency.bats "sequenced, whatever MAX_PARALLEL"

mutation "13 a ticket with no write-surface runs beside anything" "$CONCURRENCY" \
  's/  mine="\$\(gate_write_surface "\$ticket"\)" \|\| return 0\n  \[ -n "\$mine" \] \|\| return 0/  mine="\$(gate_write_surface "\$ticket")" || return 0/' \
  test/concurrency.bats "in both directions"

mutation "13 the surfaces are matched one way round only" "$CONCURRENCY" \
  's/      gate_in_surface "\$theirs" "\$entry" && return 0\n//' \
  test/concurrency.bats "in both directions"

mutation "13 the fold is a write, not a compare-and-swap" "$CONCURRENCY" \
  's/git update-ref -m "ralph: \$ticket" HEAD "\$commit" "\$tip" 2>\/dev\/null/git update-ref -m "ralph: \$ticket" HEAD "\$commit" 2>\/dev\/null/' \
  test/concurrency.bats "never overwrites a branch tip"

mutation "13 a fold nobody serialized" "$CONCURRENCY" \
  's/^concurrency__wait_for_guard\(\) \{/concurrency__wait_for_guard() { return 1;/m' \
  test/concurrency.bats "one commit each"

mutation "13 a sibling's commit is replayed over instead of onto" "$CONCURRENCY" \
  's/  if \[ "\$tip" = "\$start" \]; then/  if true; then/' \
  test/concurrency.bats "one commit each"

mutation "13 every fold rebuilds the commit instead of fast-forwarding" "$CONCURRENCY" \
  's/  if \[ "\$tip" = "\$start" \]; then/  if false; then/' \
  test/concurrency.bats "fast-forward onto the very commit"

# Re-anchored by [50], which gave the refresh the pre-fold tip as a second argument.
mutation "13 the tree the run was started in is left behind the branch" "$CONCURRENCY" \
  's/  \[ "\$rc" = 0 \] && concurrency__refresh "\$changed" "\$tip"\n//' \
  test/concurrency.bats "follows the branch"

mutation "13 a green iteration that never reached the branch is resolved anyway" "$LOOP" \
  's/      if \[ -n "\$commit" \] &&\n        concurrency_integrate "\$ticket" "\$start" "\$commit" "\$changed"; then/      if true; then/' \
  test/concurrency.bats "never overwrites a branch tip"

mutation "13 a fold that could not reach the branch does not stop the run" "$LOOP" \
  's/  if \[ "\$outcome" = not-integrated \]; then\n    loop_log "\$ticket: the gate was green and the work did not reach the branch — stopping"\n    stop_code=4\n  fi\n//' \
  test/failures.bats "stops the run rather than resolving nothing"

# DRIFTED when [37] made this list travel one id per line: the exemption used to be
# an inline `case "$held" in *" $id "*`, and it is now one call to `claim__among`,
# which compares whole lines. The guarantee is the same one and it is still carried
# — checked before this anchor was moved, not after — so what changed here is the
# line that carries it and nothing else. The entry two below still removes the
# *comparison*; this one still removes the exemption.
mutation "13 the sweep reclaims the claims this run is holding" "$CLAIM" \
  's/    claim__among "\$id" "\$held" && continue\n//' \
  test/concurrency.bats "does not reclaim a claim this run is holding"

mutation "13 the sweep is not told what is in flight" "$LOOP" \
  's/claim_reclaim_stale "\$\(loop__inflight_ids\)"/claim_reclaim_stale/' \
  test/concurrency.bats "does not reclaim a claim this run is holding"

# The assignment moved into the shared reader when [42] gave the same definition
# to the quarantine, so the anchor carries the line *after* it: the same
# assignment now appears in both guards, and an anchor matching both would edit
# the first and report VACUOUS about a healthy test.
mutation "13 the tracker guard does not know what the loop wrote" "$FAILURES" \
  's/  ours="\$\(failures__register_since "\$mark"\)"\n\n  proc_lines/  ours=" "\n\n  proc_lines/' \
  test/failures.bats "the loop wrote itself is left alone"

# Both entries name the lib-level test and not the parallel run, and that is a
# lesson rather than a preference. Through the loop, the defect only shows when
# the pilot claims the sibling *after* the first iteration has snapshotted the
# tickets — a few command substitutions apart, and under the load of a full pass
# the order flips. The property itself has nothing to do with timing: it is "a
# path the loop wrote is not the session's doing", and it is stated where it can
# be staged exactly.
mutation "13 the loop records none of its own tracker writes" "$TRACKER_IFACE" \
  's/^tracker__note_write\(\) \{/tracker__note_write() { return 0;/m' \
  test/failures.bats "the loop wrote itself is left alone"

# No entry for the *order* of those two lines (`mark` taken before the tickets are
# snapshotted), and it is a deliberate hole rather than an oversight. Swapping
# them only matters when the pilot claims a sibling in the microseconds between
# them: over-excluding leaves a ticket alone, under-excluding destroys a claim.
# Nothing can stand in that window on purpose — the same shape as the race
# `proc_collect` documents and declines to close — so an entry here would be a
# coin toss reported as coverage. The margin is written where it is taken.

mutation "13 an iteration that died without a verdict keeps its ticket" "$LOOP" \
  's/    loop__give_back "\$ticket"\n    loop_log "\$ticket: the iteration died without a verdict/    loop_log "\$ticket: the iteration died without a verdict/' \
  test/concurrency.bats "dies without a verdict"

mutation "13 a child that died hard is waited for for ever" "$LOOP" \
  's/      if \[ -s "\/dev\/fd\/\$back" \] \|\| ! kill -0 "\$pid" 2>\/dev\/null; then/      if [ -s "\/dev\/fd\/\$back" ]; then/' \
  test/concurrency.bats "dies without a verdict"

# Aimed at the whole block and not at its `break`, and the difference is a lesson
# about what this block does. While any iteration is in flight the pilot is inside
# a blocking collection, so it never *reaches* here — what keeps the iterations is
# `loop__reap 1`, and a mutation on the `break` is invisible by construction. What
# this block decides is the other half: with a stop pending, nothing new is
# scheduled. Removed, the run goes on claiming whatever became eligible and comes
# back reporting a drained frontier.
mutation "13 a stop schedules new work anyway" "$LOOP" \
  's/    if \[ -n "\$stop_code" \]; then\n      \[ -n "\$LOOP_SLOTS" \] \|\| break\n      loop__reap 1\n      continue\n    fi/    if false; then\n      break\n    fi/' \
  test/concurrency.bats "iterations in flight finish"

mutation "13 nothing is provisioned into the worktree" "$CONCURRENCY" \
  's/    cp -R "\$root\/\$path" "\$dir\/\$path" 2>\/dev\/null \|\| \{/    true || {/' \
  test/concurrency.bats "copies what the project names"

mutation "13 what the pilot provisioned is never said" "$LOOP" \
  's/    loop_log "\$ticket: \$provisioned path\(s\) provisioned into this iteration.s worktree[^\n]*"\n/    :\n/' \
  test/concurrency.bats "copies what the project names"

mutation "13 a repository with no commit is ground anyway" "$CONCURRENCY" \
  's/^concurrency_preflight\(\) \{/concurrency_preflight() { return 0;/m' \
  test/concurrency.bats "no commit is refused"

mutation "13 a MAX_PARALLEL nobody can read is read as one" "$CONCURRENCY" \
  's/  case "\$\{MAX_PARALLEL:-1\}" in\n    .. \| \*\[!0-9\]\* \| 0\)/  case "\${MAX_PARALLEL:-1}" in\n    never-a-real-value)/' \
  test/concurrency.bats "refused rather than read as 1"

mutation "13 the local excludes are read from the worktree's private git dir" "$GATE" \
  's/  gitdir="\$\(proc_git rev-parse --git-common-dir 2>\/dev\/null\)" \|\| gitdir=""/  gitdir="$(proc_git rev-parse --git-dir 2>\/dev\/null)" || gitdir=""/' \
  test/gate.bats "widen the blind zone through .git/info/exclude"

mutation "13 the sealed config is resolved against the worktree, not the project" "$GATE" \
  's/  root="\$\(cd "\$\(ralph_project_root\)" 2>\/dev\/null && pwd -P\)" \|\| return 0/  root="$(git rev-parse --show-toplevel 2>\/dev\/null)" || return 0/' \
  test/gate.bats "sealed under the name it carries"

# ── [40] the register of the loop's own tracker writes ───────────────────────

# `export VAR` before the assignment is the same thing as after it, and it is the
# form that gives this entry a unique anchor: `RALPH_TRACKER_LOG=''` carries a
# quote the expression would have to fight, and the bare name appears in the
# comment above it.
#
# **Re-aimed by [80], and the move is the ticket's finding rather than upkeep.**
# This entry used to name the scenario that asserts on the tracker and the branch,
# with the argument that an entry aimed at the environment listing would report
# `ok` for a fix that hid the name somewhere else. That argument held only while
# the export was what the delivery needed: it is not. The session finds this file
# by listing `$TMPDIR`, so that scenario is red with the export or without it, and
# an entry aimed at it now says nothing about the export at all — it would report
# VACUOUS about a test that is fine. What the export still costs is exactly what
# the environment listing measures: a name handed to `claude`, which is the last
# thing [40] took away and the only thing this edit puts back.
mutation "40 the register is handed to the session in its environment" "$LOOP" \
  's/  RALPH_TRACKER_LOG="\$\(mktemp/  export RALPH_TRACKER_LOG\n  RALPH_TRACKER_LOG="\$(mktemp/' \
  test/loop-happy-path.bats "handed the loop's register"

# ── [42] the two guards over the tracker read that register ──────────────────

# One entry per guard, because that is exactly what went wrong: the register had
# one producer and one consumer, and each of the two unwired call sites breaks a
# different scenario. An entry aimed at "the register exists" would have reported
# `ok` for the state this ticket found.
#
# Both are aimed at a **defeated ticket** and never at a log line. The sibling's
# marking undone is what the run pays for — a ticket delivered, committed, folded,
# and then put back `claimed` under a pid nobody will release — while the line
# saying the tracker was edited is a symptom the fix could route around.
mutation "42 the re-slice hands its guard the register" "$FAILURES" \
  's/  if ! failures_protect_tracker "\$ticket" "\$tracker_pin" "\$mark"; then/  if ! failures_protect_tracker "\$ticket" "\$tracker_pin"; then/' \
  test/concurrency.bats "a re-slice beside a marking"

# Anchored on the line *after* it: the same assignment appears in
# `failures_protect_tracker`, and an anchor matching both would mutate the first
# one and report VACUOUS about a test that is fine — the shape this file's header
# warns about twice.
mutation "42 the quarantine reads the register" "$FAILURES" \
  's/  ours="\$\(failures__register_since "\$mark"\)"\n\n  # A bracket of the run\x27s pin around every write below/  ours=" "\n\n  # A bracket of the run\x27s pin around every write below/' \
  test/concurrency.bats "children of a sibling's re-slice"

# And the half of it that is not a call site: a creation is noted under the id it
# produced rather than the slug it was handed. Note the slug and every reader is
# comparing against a name no ticket carries — the guards go on reading a register
# and go on being wrong, which is the failure mode this ticket is about.
mutation "42 a creation is noted under the id it produced" "$TRACKER_IFACE" \
  's/      \[ -z "\$out" \] \|\| printf .%s\\n. "\$out"\n      tracker__note_write "\$out"/      [ -z "\$out" ] || printf "%s\\n" "\$out"\n      tracker__note_write "\${1:-}"/' \
  test/failures.bats "left alone by the quarantine"

# ── [80] a register a session reaches by listing $TMPDIR ────────────────────
#
# The channel could not be closed, so what these entries hold is how little a line
# in it buys. A forged entry is an id appended to an append-only file: nothing can
# tell it from a legitimate one, which is why the two clauses below are narrowings
# and not a seal — and why each of them needs its own entry. Remove one and the
# other still closes the scenario it was measured on, so a single entry aimed at
# the delivered gesture would report `ok` for half a fix.
#
# Both are aimed at the **delivered** consequence and never at a log line: the
# ticket's write-surface rewritten to `*` and read by the gate, or a ticket the
# session gave itself walking onto the frontier.

# The clause that holds at any parallelism. Aimed at the half of the gesture that
# runs with the register live — at `MAX_PARALLEL=1` the entry below closes the
# same scenario, so an entry named there would stay green without this line.
mutation "80 the register exempts the iteration's own ticket too" "$FAILURES" \
  's/    \[ "\$id" = "\$ticket" \] \|\| ! failures__in_list/    ! failures__in_list/' \
  test/failures.bats "buys nothing where the register is live"

# And the clause that holds at the shipped one. Aimed at the quarantine, which has
# no second clause: the restore would stay green on the ticket of the iteration
# itself, so an entry named there would be VACUOUS about a guard that really did
# stop reading the register.
mutation "80 a run that can have no sibling reads the register anyway" "$FAILURES" \
  's/  \[ -n "\$mark" \] \|\| return 0\n  concurrency_may_overlap \|\| return 0/  [ -n "\$mark" ] || return 0/' \
  test/failures.bats "no sibling reads no register"

# The other direction, and it is the half [13] and [42] paid for: a narrowing that
# refused every entry would satisfy both entries above and put back the run where
# a sibling's marking is undone by whichever iteration comes back first.
mutation "80 no run is ever allowed a sibling" "$CONCURRENCY" \
  's/^concurrency_may_overlap\(\) \{/concurrency_may_overlap() { return 1;/m' \
  test/concurrency.bats "a re-slice beside a marking"

# ── [44] a run that is gone, and an iteration that goes on delivering ────────
#
# Every entry here comes in a pair, the way [36]'s do and for a sharper reason.
# What this ticket adds is a *refusal*, and a correction that refused everything
# would satisfy every entry aimed at the refusal while taking back exactly what
# [25] and [28] paid for — "the current iteration finishes". So each entry that
# removes the refusal has a twin that removes the capacity to act, and every twin
# names a test that proves an iteration still finishes when its run is merely
# *asked* to stop.
#
# The four aimed at `loop.sh` past the first pair are about **where** the question
# is asked, which is the ticket rather than a detail: one check at the entry leaves
# the whole window of the session and of the gate, and each of the four sites below
# is the far end of a window nothing else covers.

mutation "44 an iteration never records which run forked it" "$LOOP" \
  's/  if ! proc_owner_take "\$\$"; then/  if ! true; then/' \
  test/concurrency.bats "run was killed"

mutation "44 an iteration stands down whatever its run is doing" "$LOOP" \
  's/  if ! proc_owner_take "\$\$"; then/  if ! false; then/' \
  test/concurrency.bats "grinds two disjoint tickets"

mutation "44 the orphan question always answers no" "$LOOP" \
  's/  proc_owner_gone \|\| return 1\n  loop__stand_down/  return 1\n  loop__stand_down/' \
  test/concurrency.bats "run was killed"

mutation "44 the orphan question always answers yes" "$LOOP" \
  's/  proc_owner_gone \|\| return 1\n  loop__stand_down/  :\n  loop__stand_down/' \
  test/concurrency.bats "iterations in flight finish"

# Anchored on the line that follows each one: the four call sites are the same
# three lines, so an anchor on the interesting token would edit the first of them
# and report VACUOUS about a test that is fine — the shape this file's header warns
# about twice.
mutation "44 nothing is asked between the session and the gate" "$LOOP" \
  's/  if loop__orphaned "\$ticket"; then\n    return 0\n  fi\n\n  # Before anything below reads/  # Before anything below reads/' \
  test/concurrency.bats "run was killed"

mutation "44 nothing is asked between the gate and the commit" "$LOOP" \
  's/      if loop__orphaned "\$ticket"; then\n        return 0\n      fi\n      # Durable inside this worktree first/      # Durable inside this worktree first/' \
  test/concurrency.bats "dies during the gate"

mutation "44 nothing is asked between the gate and the failure policy" "$LOOP" \
  's/      if loop__orphaned "\$ticket"; then\n        return 0\n      fi\n      # What this policy is about to write/      # What this policy is about to write/' \
  test/concurrency.bats "bills the ticket nothing"

mutation "44 an orphan gives back a claim it no longer owns" "$LOOP" \
  's/        if loop__orphaned "\$ticket"; then\n          return 0\n        fi\n        tracker_pin_hold "\$ticket"\n/        tracker_pin_hold "\$ticket"\n/' \
  test/concurrency.bats "refuses on its own account"

# And the one refusal that is not the caller's to make: the fold waits on a guard
# `state_guard_take` would hand to an orphan, in the name of a run that is gone.
mutation "44 the fold takes the guard for a run that is gone" "$CONCURRENCY" \
  's/  if proc_owner_gone; then\n/  if false; then\n/' \
  test/concurrency.bats "refuses on its own account"

mutation "44 the fold refuses whatever the run is doing" "$CONCURRENCY" \
  's/  if proc_owner_gone; then\n/  if true; then\n/' \
  test/concurrency.bats "fast-forward onto the very commit"

# The primitive under all of it. The first is the fail-closed half, and its test
# is a deadline handed nobody. Twice re-aimed, for the same reason each time: an
# owner handed in skips the check. An iteration hands `$$` in, so an unreadable link
# is caught one line lower by the link check itself — this entry reported VACUOUS
# against the iteration test that looked like the obvious one; and since [125] a
# deadline is handed its armer too, so the muted `ps` of "cannot read a parent link"
# no longer empties the owner either, and that test is refused by the link. What
# still reaches the check is an empty name, and nothing else does. The second is
# the half that makes an owner handed in worth handing in: without it, a pilot
# that died between the fork and the child's first line is accepted as owner.
mutation "44 an owner nobody can read is taken all the same" "$PROC" \
  's/  \[ -n "\$PROC_OWNER" \] && \[ "\$PROC_OWNER" != 0 \] \|\| return 1\n//' \
  test/proc.bats "handed no owner refuses"

mutation "44 no shell can ever take an owner" "$PROC" \
  's/^proc_owner_take\(\) \{/proc_owner_take() { return 1;/m' \
  test/concurrency.bats "grinds two disjoint tickets"

mutation "44 an owner that is already gone is taken all the same" "$PROC" \
  's/  if proc_owner_gone; then\n    return 1\n  fi\n  return 0\n\}/  return 0\n}/' \
  test/proc.bats "owner handed in is refused"

# ── [41] the ignore frontier is billed to whoever looked first ───────────────
#
# Every entry here aims at the **attribution** and never at the restore. [30]
# already covers "the file goes back" from four angles, and a fix that put the
# file back while leaving the author green is exactly the fix this ticket refuses
# — so a mutation that only broke the restore would report `ok` about a guarantee
# nobody delivered here.

# The register itself: the movement recorded by whichever gate looked first is
# what every iteration behind it reads. Without it, an iteration is charged for
# what it saw with its own eyes — which is the pack before this ticket, and the
# author of the widening walks.
mutation "41 a movement is not recorded for the iterations in flight" "$GATE" \
  's/^gate__frontier_record\(\) \{/gate__frontier_record() { return 0;/m' \
  test/concurrency.bats "charged to every iteration in flight"

# The same hole from the reading side, and it is a separate entry because it is a
# separate half: a run that records faithfully and then only ever reports what it
# detected itself is the same false green.
mutation "41 an iteration reads only what it saw itself" "$GATE" \
  's/^gate__frontier_share\(\) \{/gate__frontier_share() { printf "%s\\\\n" "\$1"; return 0;/m' \
  test/concurrency.bats "charged to every iteration in flight"

# The mark. Reading the whole register instead of what landed after this
# iteration's spawn bills every iteration of the night for a movement that was
# over before it started — the overcharge in the other direction, and the witness
# at MAX_PARALLEL=1 is where it shows.
#
# Aimed at the definition and not at either reader, and that is not a shortcut:
# the first version of this entry anchored on the line that reads the mark, which
# by then existed twice — it edited `gate__frontier_pin_broken` and reported VACUOUS
# about a test that was fine. The two readers now share one definition, so the
# anchor is unique by construction.
mutation "41 the register is read from the beginning of the run" "$GATE" \
  's/^gate__frontier_mark\(\) \{/gate__frontier_mark() { printf "0\\\\n"; return 0;/m' \
  test/concurrency.bats "sequenced bills the session that wrote"

# What nobody can be charged for, said out loud. A bill that cannot be contested
# and is not explained is the half-truth this pack refuses everywhere else.
#
# Re-anchored by [109], which put a second sentence behind the same flag: the line
# that guards both is the one these take away or keep.
mutation "41 nothing names what cannot be attributed" "$GATE" \
  's/  \[ "\$foreign" = 1 \] \|\| return 0\n/  return 0\n/' \
  test/concurrency.bats "charged to every iteration in flight"

# And that the line is a *consequence of concurrency* rather than decoration:
# printed unconditionally it appears at MAX_PARALLEL=1, where the iteration that
# looked is the only one that could have written.
mutation "41 the unattributable line is printed whatever the run does" "$GATE" \
  's/  \[ "\$foreign" = 1 \] \|\| return 0\n//' \
  test/concurrency.bats "sequenced bills the session that wrote"

# The run-level witness of the sources every worktree shares. Without it the pin
# takes its baseline from disk, so an iteration that spawns mid-widening pins the
# widening — and its own restore puts it back over its sibling's witness.
mutation "41 the shared frontier is witnessed once per iteration again" "$GATE" \
  's/^gate__frontier_common_copy\(\) \{\n  local slot="\$1" dest="\$2" live="\$3" common="\$\{RALPH_FRONTIER_COMMON:-\}"/gate__frontier_common_copy() {\n  local slot="\$1" dest="\$2" live="\$3" common=""/m' \
  test/gate.bats "while the frontier was widened"

mutation "41 the pin's manifest reads the shared sources from disk" "$GATE" \
  's/^gate__frontier_pin_manifest\(\) \{\n  local common="\$\{RALPH_FRONTIER_COMMON:-\}"/gate__frontier_pin_manifest() {\n  local common=""/m' \
  test/gate.bats "while the frontier was widened"

# And the loop refusing to start without it, which is what keeps the fallback in
# the library from being the shipped behaviour.
mutation "41 a run with no witness of the shared frontier starts anyway" "$LOOP" \
  's/  if ! RALPH_FRONTIER_COMMON="\$\(gate_frontier_common\)"; then/  RALPH_FRONTIER_COMMON="\$(gate_frontier_common)" || RALPH_FRONTIER_COMMON=""\n  if false; then/' \
  test/gate.bats "witness of the shared frontier"

# The guard that orders the restore. Two iterations detecting and restoring at
# once record one widening twice, so the same movement is billed twice to whoever
# was in flight.
mutation "41 the restore is not ordered between worktrees" "$GATE" \
  's/  if concurrency_frontier_take; then took=1; fi/  :/' \
  test/gate.bats "restore is taken under a guard"

# And the guard released only when it was taken: `state_guard_release` matches on
# `$$`, which every subshell of the pilot shares, so an iteration that timed out
# waiting would take the guard away from the one holding it.
mutation "41 a guard that was never taken is released all the same" "$GATE" \
  's/  if \[ "\$took" = 1 \]; then concurrency_frontier_release \|\| true; fi/  concurrency_frontier_release || true/' \
  test/gate.bats "released only by the iteration that took it"

# What [41] delivers on a path no gate judged is that the movement reaches the
# **siblings**, and this entry has moved once, for the reason [43]'s note three
# entries up gives. It used to be [32]'s own edit — take `failures__frontier` off
# the crash path and nothing recorded the widening — judged by this other
# producer's test. [46] gave that guarantee a second and **earlier** owner:
# `loop__iterate` puts the frontier back the moment its session returns, so the
# crash path records through that instead, and the old edit came back VACUOUS
# about a test that was fine. Diagnosed rather than rewritten. Both owners write
# the register through this one line, so this is the line that removes the
# guarantee on every path; [32]'s entry keeps the old edit, which still removes
# what only `failures__frontier` does — the sentence on the crashed iteration's
# own document.
mutation "41 a crashed iteration's movement never reaches its siblings" "$GATE" \
  's/    printf \x27%s\\t%s\\n\x27 "\$tag" "\$line" >>"\$common\/ledger"/    :/' \
  test/concurrency.bats "no gate judges is still charged"

# Fail-closed on the two things [41] added to `$TMPDIR`. Both had a fallback that
# reads the live sources, so a session that destroyed either would have bought back
# Re-anchored by [81]: the four names typed out here are gone — what holds the
# nine of them is `gate_witness_moved`, a walk of what the pack wrote — and what
# is left is the floor a `gate_*` driven outside a run falls to. It is still the
# line that makes a destroyed witness cost what a destroyed pin costs.
# the pack before this ticket — quietly, where destroying the pin stops the night.
mutation "41 a destroyed run witness reads as no witness at all" "$GATE" \
  's/  \[ -d "\$common" \] \&\& \[ -f "\$common\/ledger" \] \|\| return 0\n//' \
  test/gate.bats "closes the control, like a destroyed pin"

mutation "41 a register that got shorter is nobody's business" "$GATE" \
  's/  \[ "\$total" -lt "\$seen" \] && return 0\n//' \
  test/gate.bats "register of movements that got shorter"

# ── [43] the other half of the iteration, priced ─────────────────────────────
#
# An iteration is `1 + n` sessions, and [08]'s classifier was wired to the one.
# Everything here is about the *difference* a missing verdict can have as its
# reason, so every entry below either makes the pack blind to a refusal or makes
# it credulous about one — and the second direction is the dangerous one: this
# signal comes out of a file a concurrent session can write, so what it may buy is
# a give-back and never a green.

mutation "43 a refused lens is never noticed" "$LENSES_LIB" \
  's/^lenses__refused_posture\(\) \{/lenses__refused_posture() { return 1;/m' \
  test/budget.bats "costs the ticket what a refused delivery session costs"

# Both halves of the ordering, re-anchored by [63]: the question is now asked in
# one place for all three tiers (`budget_refused_silence`), so what each tier owns
# is the argument it passes — and the shared half is mutated once, below, against
# a tier that is not the one that got it wrong.
mutation "43 a lens that answered is read as refused all the same" "$LENSES_LIB" \
  's/  budget_refused_silence "\$verdict" "\$posture" \|\| return 1/  budget_refused_silence none "\$posture" || return 1/' \
  test/lenses.bats "told apart from every other way"

mutation "43 a stream that says nothing about quota is read as a refusal" "$BUDGET" \
  's/^  budget_refused "\$\{2:-\}"$/  return 0/m' \
  test/budget.bats "without being refused is still an attempt"

# The measurement the pack takes itself, against the claim it reads. Without this
# question, anything able to hang a lens past `GATE_TIMEOUT` with one blocked line
# in its stream buys the give-back a real refusal buys. Asked of GATE_TIMED_OUT
# since [92] and no longer of a file in the gate's directory, which is the read a
# survivor of the judged session could have answered for it.
#
# **Two substitutions since [94], and the second one alone came back VACUOUS.**
# That is the whole of what [94] changed here and it is worth reading before
# re-aiming it again: the posture is now read out of the note its own branch left,
# and a branch the watchdog killed never reached the line that writes one — so the
# guarantee is carried per *branch* and no longer by this fan-wide question. The
# question still earns its line, for the case it now owns alone: a lens that
# finished with a genuine refusal beside one the deadline cut. So the edit that
# removes the guarantee has to put the read back in the parent **and** switch the
# question off; either half on its own leaves it standing.
#
# **Retired by [97], and on purpose rather than re-aimed.** The first half put the
# read back in the parent by having the gate open `$dir/lens-$name.jsonl` after the
# branch was gone. Since [97] that file has a name for the millisecond between its
# `mktemp` and its unlink, before the lens's session exists, and the stream lives
# in the branch's memory and dies with it: there is nothing left for a parent to
# open, and the edit would have the gate's two readers — which take the stream on
# stdin now — read the gate's own stdin. The guarantee is carried by structure, a
# killed branch writing no note and keeping its stream to itself; the second half
# alone was measured VACUOUS by [94].

mutation "43 a refused lens cancels the red of a lens that judged" "$GATE" \
  's/    gate__all_in "\$RALPH_GATE_FAILED" "\$refused"; then/    true; then/' \
  test/budget.bats "does not cancel the red of a lens that judged"

mutation "43 a tree the gate could not put back is forgiven for being hungry" "$GATE" \
  's/  if \[ "\$agg" = 1 \] && \[ "\$contained" = 0 \] && \[ -n "\$refused" \] &&/  if [ "\$agg" = 1 ] \&\& [ -n "\$refused" ] \&\&/' \
  test/budget.bats "could not be put back"

# The signal has to leave the iteration. It is read in a worktree that is about to
# be destroyed, and the only process entitled to decline a spawn is the pilot.
mutation "43 the pilot is never told a lens was refused" "$LOOP" \
  's/  if \[ -n "\$\{RALPH_GATE_QUOTA:-\}" \] &&/  if false \&\&/' \
  test/budget.bats "stops on the budget instead of grinding the frontier"

# And the correction [43] had to make to a table that was already wrong for one
# combination: `budget` is a reason, not a kind of session, so "who put the ignore
# rules back" cannot be answered by its name.
mutation "43 a widening a gate already read is charged again" "$FAILURES" \
  's/      \[ "\$\{RALPH_GATE_FRONTIER_READ:-0\}" = 1 \] \|\| failures__frontier "\$ticket"/      failures__frontier "\$ticket"/' \
  test/budget.bats "not charged to the run twice"

# ── [10] the audit receipt, and a journal worth reading ──────────────────────
#
# Two artefacts with two different standings, and most of these entries are about
# the difference. The receipt is built from what the loop measured; the journal is
# a file the judged session can rewrite, so what it earns is detection and never
# authority. An entry that made the receipt read the journal is therefore a
# mutation like any other here — it removes the guarantee by changing where a
# number comes from, not by deleting a line.

mutation "10 no receipt is written at all" "$RECEIPT" \
  's/^receipt_emit\(\) \{/receipt_emit() { return 0;/m' \
  test/receipt.bats "leaves an audit receipt naming its verdicts"

mutation "10 every iteration writes one, superseded or not" "$LOOP" \
  's/^  \[ "\$outcome" != resolved \] \|\| emit=1$/  emit=1/m' \
  test/receipt.bats "only goes back to the frontier"

mutation "10 an escalation ends the ticket without a document" "$LOOP" \
  's/^  case "\$\{RALPH_FAILURE_ACTION:-none\}" in escalated:\*\) emit=1 ;; esac\n//m' \
  test/receipt.bats "a fresh retry does not"

# What the gate collected dies with the gate's own directory unless something
# copies it out in time ([06]). The first entry removes the copy; the second
# shrinks it back to what already scrolled past on stdout, which is the version
# that looks like it works.
mutation "10 a red branch's output dies with the gate" "$GATE" \
  's/^    receipt_keep_branch "\$name" "\$GATE_BRANCH_TEXT" "\$GATE_BRANCH_TOTAL"\n//m' \
  test/receipt.bats "survive the gate"

# Re-aimed by [96]: the branch's output is read into records rather than into a
# file of its own, so the `tail` moved inside a heredoc substitution. Re-aimed by
# [116]: the gate reads a branch once, as many lines as the receipt keeps, and
# that read is where "only what scrolled past" would now be decided.
mutation "10 the receipt keeps only what already scrolled past" "$GATE" \
  's/  local back="\$1" keep="\$\{RECEIPT_MAX_LINES:-0\}" out/  local back="\$1" keep=20 out/' \
  test/receipt.bats "outlives the gate that collected it"

# Re-aimed by [96]: same guarantee, one indent level up.
mutation "10 a truncated branch is quoted as if it were whole" "$RECEIPT" \
  's/^  if \[ "\$total" -gt "\$kept" \]; then$/  if false; then/m' \
  test/receipt.bats "counted rather than silently cut"

# The zones nothing judged, said out loud during the night and kept only here.
mutation "10 what the gate did not judge is said and not kept" "$GATE" \
  's/^  receipt_note "\$@"\n//m' \
  test/receipt.bats "zone nothing in the gate judged"

# [43] where it can actually reach a document: a lens the API refused beside a
# lens that answered `fail` is a billable gate, so the verdict line says red for a
# branch that judged nothing.
mutation "10 a refused lens reaches the receipt as a plain red" "$GATE" \
  's/^        gate__say "\$ticket: the \$name lens judged nothing/        gate__log "\$ticket: the \$name lens judged nothing/m' \
  test/receipt.bats "merely refused is named as such"

mutation "10 the verdicts never reach the receipt" "$LOOP" \
  's/^  receipt_fact verdicts "\$\{RALPH_GATE_VERDICTS:-\}"$/  receipt_fact verdicts ""/m' \
  test/receipt.bats "naming its verdicts"

mutation "10 an empty verdict line passes for a clean one" "$RECEIPT" \
  's/^    printf .No gate ran on this iteration, so there is no verdict here\. An empty verdict line is not a green one\.\\n.$/    printf "\\n"/m' \
  test/receipt.bats "instead of showing an empty verdict line"

mutation "10 an absent branch reads as a passing one" "$RECEIPT" \
  's/A branch that is \*\*absent\*\* above was not run/A branch above was run/' \
  test/receipt.bats "naming its verdicts"

mutation "10 the work is not even referenced" "$LOOP" \
  's/receipt_fact commit "\$commit"/receipt_fact commit ""/' \
  test/receipt.bats "references the work and never inlines it"

# The decision this ticket exists to take ([21]). There is no line that implements
# "does not read `run.log`", so the mutation is the one that makes it read it: the
# receipt's numbers stop being what this process measured and become what the file
# says — which, in the test named here, is what the session wrote into it.
mutation "10 the receipt takes its numbers from the journal" "$LOOP" \
  's/^  receipt_fact turns "\$turns"$/  receipt_fact turns "\$(tr "\\t" "\\n" < "\$(ralph_feature_dir)\/run.log" | sed -n s\/^turns=\/\/p | tail -1)"/m' \
  test/receipt.bats "not built out of the run journal"

# The key this ticket introduced, and the one value of it that empties the audit
# surface without a word.
mutation "10 a receipt that keeps no lines is accepted" "$LOOP" \
  's/^  receipt_preflight \|\| rc=1\n//m' \
  test/receipt.bats "keep no lines is refused at the door"

# Re-aimed by [96]: there is no workspace directory left to share. The channel is
# what two iterations could share, so the edit gives it a fixed name and leaves it
# linked — both of them then take each other's records off one inode, and each
# document carries the other ticket's evidence.
# **The entry that stood here is gone, and that is a measurement rather than a
# retirement for convenience.** "A workspace shared by every iteration in flight"
# was a mutation on the one thing that made two iterations separate: a `mktemp -d`
# name per iteration. [96] took the workspace away, and what keeps two iterations
# apart now is that the evidence is a *variable of a process* — two iterations are
# two processes, and neither can be made to read the other's by editing one file.
# Both re-aimings were tried and both came back VACUOUS against a healthy test: a
# fixed channel name alone (each iteration still unlinks and recreates, so each gets
# its own inode), then a fixed name with the unlink removed (one inode, but each
# `open` has offsets of its own and each store is its own variable, so the documents
# still came out right). The test `two receipts, each about its own ticket` stays as
# the witness that the property holds; there is no edit left that removes it, the
# way there is none for a termination condition (see the header).

mutation "10 the context figure is presented as a total" "$RECEIPT" \
  's/the peak observed in the session/the total for the session/' \
  test/receipt.bats "peak and never a total"

mutation "10 the attempt is always the first one" "$LOOP" \
  's/^  receipt_fact attempt "\$\(\(attempt \+ 1\)\)"$/  receipt_fact attempt 1/m' \
  test/receipt.bats "survives the counter that gets cleared"

# Re-anchored by [16], which added `receipt_path` to this same list — a *read*,
# and it belongs there for the reason the comment beside the list gives: the
# criterion is "did the loop write the ticket a guard over `issues/` is about to
# compare", not "did it touch the disk". The guarantee under test is unchanged and
# was re-checked before the anchor moved: `emit_receipt` is still on the read side,
# so it still hands no id to the restore and the quarantine.
# Re-anchored again by [77], which added `sidecar_path`, `sidecar_witness` and
# `sidecar_drift` to the same list — three reads by the same criterion: none of
# them writes a ticket, and `sidecar_witness` writes only into the run's own
# directory in `$TMPDIR`. The guarantee under test is unchanged and was re-checked
# before the anchor moved.
# And again by [75], which added `cache_open` and `cache_prime` — two more reads
# by the same criterion: one is handed a directory of the run in `$TMPDIR` and the
# other takes a listing into the calling shell, and neither writes a ticket any
# guard over `issues/` will compare. Re-checked before the anchor moved.
# And again by [88], which added `session_rule` — a read by the same criterion:
# it takes no ticket id, answers with a sentence for the prompt, and writes
# nothing a guard over `issues/` will compare. The guarantee under test is
# unchanged — `emit_receipt` is still what this entry takes out of the list — and
# it was re-checked before the anchor moved. It was **found as a DRIFTED on a full
# run** and not by the `-n` of the [88] family alone: an entry anchored on a line
# another ticket edits is only seen by `mutate.sh -n` over the whole file.
mutation "10 writing a receipt counts as writing the ticket" "$TRACKER_IFACE" \
  's/^    frontier \| ids \| read_ticket \| field \| receipt_path \| receipt_dir \| tickets_dir \| session_rule \| emit_receipt \| sidecar_path \| sidecar_witness \| sidecar_drift \| cache_open \| cache_prime \| snapshot \| snapshot_moved\)$/    frontier | ids | read_ticket | field | receipt_path | receipt_dir | tickets_dir | session_rule | sidecar_path | sidecar_witness | sidecar_drift | cache_open | cache_prime | snapshot | snapshot_moved)/m' \
  test/receipt.bats "not a write in the tracker"

# The journal's own two halves. A rewritten one has to be named; an honest one has
# to be left alone — and the second is not decoration, it is the trap the first
# walked into. The reclaim lines were written from the right-hand side of a
# pipeline, so the run's copy of them died in a subshell and every run that
# reclaimed anything ended by accusing itself.
mutation "10 a rewritten journal is never noticed" "$LOOP" \
  's/^loop_journal_verify\(\) \{/loop_journal_verify() { return 0;/m' \
  test/receipt.bats "rewritten under the run is named"

mutation "10 the run's own lines are counted in a subshell" "$LOOP" \
  's/^      for rdisposition in /      : | for rdisposition in /m' \
  test/receipt.bats "does not accuse itself"

# [07]'s open question, answered in one word: the outcome says what happened to the
# iteration, this says what happened to the ticket.
mutation "10 an escalation is not distinguishable from a retry" "$FAILURES" \
  's/^    RALPH_FAILURE_ACTION="escalated:\$reason"\n//m' \
  test/receipt.bats "what the loop then did about the ticket"

mutation "10 a retry is not distinguishable from an escalation" "$FAILURES" \
  's/^    RALPH_FAILURE_ACTION="retry:\$\{count:-\?\}\/\$\{RETRY_N:-2\}"\n//m' \
  test/receipt.bats "what the loop then did about the ticket"

# A `failed/<ticket>` ref a receipt promises has to be one git really wrote: the
# call is `|| true`, so an escalation can land with nothing behind it.
mutation "10 the forensic branch is promised rather than checked" "$FAILURES" \
  's/^    if failures_preserve_attempt "\$ticket" "\$pre" "\$tree"; then\n      RALPH_FAILURE_BRANCH="failed\/\$ticket"\n    fi$/    failures_preserve_attempt "\$ticket" "\$pre" "\$tree" || true\n    RALPH_FAILURE_BRANCH="failed\/\$ticket"/m' \
  test/receipt.bats "forensic branch git refused"

# ── [45] the receipt's producers, read against its criterion ─────────────────
#
# [10] wired the sentences it had in front of it. The criterion in receipt.sh is
# wider than that set — "what nothing judged, plus the admissions that are not
# zeroes" — and four families answered yes to it with no channel at all. Each
# entry below removes one channel rather than one sentence: that is the shape of
# this ticket, and a mutation that deleted a phrase would be testing the phrase.

# The route [10] named in an acceptance criterion and could not reach: it skips
# `failures_handle`, so the action stays `none` and the escalation clause never
# fires. The second entry is the other half of the same line — a ticket really was
# given back, and the journal said nobody did anything.
mutation "45 a green gate whose work vanished leaves no document" "$LOOP" \
  's/^  \[ "\$outcome" != not-integrated \] \|\| emit=1\n//m' \
  test/receipt.bats "never reached the branch leaves a document"

mutation "45 an iteration that gave a ticket back says nobody did" "$LOOP" \
  's/^        RALPH_FAILURE_ACTION=given-back\n//m' \
  test/receipt.bats "never reached the branch leaves a document"

# [43] one door down. Only an exit code is a verdict; the other two arms are the
# branch saying nothing at all, and the receipt is the only place that can last —
# a killed branch's output file is empty, so the findings cannot carry it either.
mutation "45 the deadline that killed a branch is stdout only" "$GATE" \
  's/^      gate__say "\$name red \(timed out after/      gate__log "\$name red (timed out after/m' \
  test/receipt.bats "deadline killed says nothing ran"

mutation "45 a branch that left no verdict is stdout only" "$GATE" \
  's/^      gate__say "\$name red \(no verdict\)/      gate__log "\$name red (no verdict)/m' \
  test/receipt.bats "left no verdict at all"

# The refusal `receipt__verdicts` makes two functions up, made where it was
# missing: a section that vanishes reads as an empty zone on exactly the routes
# where nobody walked one.
mutation "45 an unwalked zone is rendered as an empty one" "$RECEIPT" \
  's/^  if \[ -z "\$notes" \] && \[ -z "\$provisioned" \]; then$/  if false; then/m' \
  test/receipt.bats "walked no zone"

# The second channel, from both ends. The producer first — half of failures.sh
# admitted things no document ever saw — then the renderer, without which the
# admissions accumulate in the workspace and are thrown away with it.
mutation "45 what the policy could not do never reaches the document" "$FAILURES" \
  's/^  receipt_gap "\$@"\n//m' \
  test/receipt.bats "rollback that could not act"

mutation "45 the admissions are collected and never rendered" "$RECEIPT" \
  's/^  receipt__gaps\n//m' \
  test/receipt.bats "rollback that could not act"

# And the trigger that gets a document written on the one route where the
# admissions matter most: the run stops over this rollback, so the fresh retry the
# policy just decided is one nothing will ever spend.
mutation "45 a rollback that could not act ends the run with no document" "$LOOP" \
  's/^  \[ "\$\{RALPH_ROLLBACK_FAILED:-0\}" != 1 \] \|\| emit=1\n//m' \
  test/receipt.bats "rollback that could not act"

mutation "45 a retry nothing will spend is presented as a plan" "$RECEIPT" \
  's/^  stopped="\$\(receipt__fact run-stopped\)"$/  stopped=""/m' \
  test/receipt.bats "rollback that could not act"

# ── [14] auto-learning & ADR ─────────────────────────────────────────────────
#
# The layer that is read by a *model* rather than by a human, which is what makes
# its mutations different in kind: most of the entries below remove something that
# would let text nobody vouched for reach the prompt of the next session.

# The guarantee the whole module rests on. Without the posture the retro is an
# ordinary session with Edit, Write and Bash, standing in the tree of the very
# iteration it is reviewing.
mutation "14 the retro subagent is spawned able to write" "$RETRO" \
  's/  session_spawn "\$prompt" "\$stream" \$\(lenses_posture\) \|\| true/  session_spawn "\$prompt" "\$stream" || true/m' \
  test/retro.bats "no tool that can write"

mutation "14 the retro runs on the delivery tier" "$RETRO" \
  's/^  MODEL="\$\{RETRO_MODEL:-\$saved_model\}"$/  MODEL="\$saved_model"/m' \
  test/retro.bats "no tool that can write"

# Self-suppression: nothing is written unless there is a lesson.
mutation "14 a retro that found nothing writes a record anyway" "$RETRO" \
  's/^  if \[ -n "\$gist" \]; then$/  if true; then/m' \
  test/retro.bats "finds nothing writes nothing"

# And the other half of the same sentence: a session that said nothing is not a
# session that found nothing ([06] on a missing verdict).
mutation "14 a retro that answered nothing reads as one that found nothing" "$RETRO" \
  's/^  if \[ "\$answered" = none \]; then$/  if false; then/m' \
  test/retro.bats "answers nothing at all"

# The anti-noise half of the index: dedup, supersession, drain-by-promotion, and
# the bound. Each of them keeps a working set from becoming a log.
mutation "14 the same lesson is written twice" "$RETRO" \
  's/^    \[ "\$\(retro__norm "\$g"\)" = "\$\(retro__norm "\$gist"\)" \] \|\| continue$/    [ x = y ] || continue/m' \
  test/retro.bats "counted, not written twice"

# Re-anchored by [112], which moved the promotion and the bound out of
# `retro__record_lesson`'s files and into `retro__apply`, the pure function both the
# iteration and the pilot call; the guarantees are unchanged and still retro.bats's.
mutation "14 a recurrent lesson never leaves the working set" "$RETRO" \
  's/^    if \[ "\$count" -ge "\$at" \]; then$/    if false; then/m' \
  test/retro.bats "promoted out of the working set"

mutation "14 a promotion happens without a word on the document" "$RETRO" \
  's/^        receipt_note "a lesson this loop recorded was promoted/        : "a lesson this loop recorded was promoted/m' \
  test/retro.bats "promoted out of the working set"

mutation "14 the index grows past its bound" "$RETRO" \
  's/^    \[ "\$n" -le "\$max" \] \|\| continue$/    :/m' \
  test/retro.bats "drops its oldest line"

mutation "14 what fell off the index is not counted out loud" "$RETRO" \
  's/^        receipt_note "\$a lesson line\(s\) left the injected index/        : "\$a lesson line(s) left the injected index/m' \
  test/retro.bats "drops its oldest line"

mutation "14 a superseded record does not say what replaced it" "$RETRO" \
  's/^retro__supersede_record\(\) \{/retro__supersede_record() { return 0;/m' \
  test/retro.bats "superseded lesson leaves the index"

# What reaches a prompt, and in what shape.
mutation "14 the lesson index reaches no session" "$LOOP" \
  's/^    "\$\(loop__prompt_lessons\)" \\\n//m' \
  test/retro.bats "reaches the next session"

mutation "14 a lesson line is injected unquoted" "$RETRO" \
  's/^    printf .> %s\\n. "\$line"$/    printf "%s\\n" "\$line"/m' \
  test/retro.bats "markdown arrives as text"

# Rewritten by [112]: the index is no copy in `$TMPDIR` any more, so overwriting
# one (the edit this entry made until then) would change nothing and read VACUOUS.
# The move it stands for is the same — a reader that goes to the tree.
mutation "14 the index a prompt is served comes from the working tree" "$RETRO" \
  's!^retro_index\(\) \{$!retro_index() { RETRO__INDEX="\$(retro__parse "\$(cat "\$(retro__index_path)" 2>/dev/null)")";!m' \
  test/retro.bats "reaches no prompt at all"

mutation "14 an index edited under the run is overwritten in silence" "$RETRO" \
  's/^    retro__log "LEARNINGS.md is not what this run last wrote/    : "LEARNINGS.md is not what this run last wrote/m' \
  test/retro.bats "never reaches a prompt, and the run says so"

# The channel between two attempts at one ticket ([10] left it open).
mutation "14 a retried session is told nothing about the attempt before it" "$LOOP" \
  's/^    "\$\(loop__prompt_brief "\$ticket"\)" \\\n//m' \
  test/retro.bats "reaches the next attempt"

mutation "14 nothing is kept from a red gate for the next attempt" "$LOOP" \
  's/^    retry:\*\) retro_keep_brief "\$ticket" ;;$/    retry:*) : ;;/m' \
  test/retro.bats "reaches the next attempt"

mutation "14 a brief is carried past its bound in silence" "$RETRO" \
  's/^  local max="\$\{1:-0\}" line n=0$/  local max=0 line n=0/m' \
  test/retro.bats "brief longer than its bound"

mutation "14 a gist is written at whatever length it came back" "$RETRO" \
  's/^    cut -c1-240$/    cat/m' \
  test/retro.bats "gist longer than one line"

# "14 the brief is not keyed by ticket" moved to the [113] section below, with the
# key: the brief is no file any more, so `retro__brief_path` has nothing to name.

# Which iterations are lesson material: the criterion, not the outcomes that
# happen to exist ([31], [45]).
mutation "14 an iteration nothing judged is lesson material too" "$RETRO" \
  's/^retro_wanted\(\) \{/retro_wanted() { return 0;/m' \
  test/retro.bats "nothing judged the code distils nothing"

# The two promotions, and the line between them ([15]: detecting a missing
# capability is not creating one).
#
# Both edits moved file, and neither moved test: [15] took the decision the
# comment on this ticket asked for and made `capability_propose` the one writer of
# a human-sink ticket, so that its own proposals and this escalation cannot be two
# formats. The guarantee is unchanged and it is still retro.bats that must notice
# — the anchor is simply in the module that owns the shape now.
mutation "14 an escalated rule lands on the frontier instead of the human sink" "$CAPABILITY" \
  's/"\*\*Status:\*\* ready-for-human$/"**Status:** ready-for-agent/m' \
  test/retro.bats "ticket on the human sink"

# Moved file again, and not test: [47] took the deduplication out of
# `capability_propose` and made it an adapter operation, because a caller that
# reads `tracker_ids` and then opens has the whole write between its question and
# its answer. The guarantee is unchanged and retro.bats still owns it — the arm
# that answers "one is already waiting" is simply in the backend now.
mutation "14 an escalation waiting for a human is opened again every night" "$TRACKER" \
  's/^      \*"-\$slug"\) return 0 ;;$/      *"-\$slug") : ;;/m' \
  test/retro.bats "not opened twice"

mutation "14 an internal decision is never recorded" "$RETRO" \
  's/^retro__write_adr\(\) \{/retro__write_adr() { return 1;/m' \
  test/retro.bats "recorded as an ADR"

mutation "14 an ADR is written without a word on the document" "$RETRO" \
  's/^      receipt_note "an architecture decision taken during this iteration/      : "an architecture decision taken during this iteration/m' \
  test/retro.bats "recorded as an ADR"

# The seal, on the criterion [31] wrote and the trap it named for this ticket.
mutation "14 the lesson index is not sealed" "$GATE" \
  "s/^  printf '%s\\\\n' 'LEARNINGS.md' 'learning-records'\\n//m" \
  test/retro.bats "writes the lesson index cannot be green"

# And the values that would switch the layer off without saying so.
mutation "14 a RETRO that is neither on nor off is read as off" "$RETRO" \
  's/^    on \| off\) ;;$/    on | off | maybe) ;;/m' \
  test/retro.bats "neither on nor off"

mutation "14 an index that keeps nothing is accepted" "$RETRO" \
  's/^  case "\$\{LEARNINGS_INDEX_MAX:-\}" in\n    .. \| 0 \| \*\[!0-9\]\*\)/  case "\${LEARNINGS_INDEX_MAX:-}" in\n    XX)/m' \
  test/retro.bats "promotion at zero and an empty brief"

# The index is one file and two iterations can be in flight ([13]). Without the
# guard a lesson is written on top of a sibling's, and the test's live holder
# stops mattering.
mutation "14 the index is published without taking the guard" "$RETRO" \
  's/^retro__guard_take\(\) \{/retro__guard_take() { return 0;/m' \
  test/retro.bats "holds the records"

# And the one route this module has to be silent on. Found by [45]'s own test
# going red: a line here would be the only sentence in a section whose job is to
# confess that nobody walked anything. Named against retro.bats, so the guarantee
# has an owner in the file that created the risk — [45]'s entry still removes the
# confession itself, one function away.
mutation "14 a module line masks the confession of an unwalked zone" "$RETRO" \
  's/^  \[ -n "\$verdicts" \] \|\| return 0\n//m' \
  test/retro.bats "no gate reached gets no line"

mutation "14 the tier switched off says nothing" "$RETRO" \
  's/^    receipt_note "the retro tier is off/    : "the retro tier is off/m' \
  test/retro.bats "tier switched off says so"

mutation "14 a retro the API refused is a lesson that was not there" "$RETRO" \
  's/^  if budget_refused_silence "\$answered" "\$posture"; then$/  if false; then/m' \
  test/retro.bats "API refused distils nothing"

# ── [63] the verdict outranks the event, on this tier too ────────────────────
#
# Two directions, because they are two different defects with two different
# symptoms: asking the budget without regard for what the session said throws the
# answer away, and raising the posture on a session that answered stops the night.
# One entry each, and neither is covered by the other.
mutation "63 the retro asks the budget before it reads the answer" "$RETRO" \
  's/if budget_refused_silence "\$answered" "\$posture"/if budget_refused_silence none "\$posture"/' \
  test/retro.bats "records the lesson it distilled"

mutation "63 a retro that answered raises a posture the pilot has an answer for" "$RETRO" \
  's/^  posture="\$\(session_stream \| budget_stream_posture\)" \|\| posture=\x27\x27$/  posture="\$(session_stream | budget_stream_posture)" || posture=\x27\x27\n  RALPH_RETRO_QUOTA="\$posture"/m' \
  test/retro.bats "does not stop the night"

# The shared half, mutated against the value gate rather than the retro: what has
# to hold is that the rule is one rule, so removing it has to be visible from a
# tier other than the one [63] found it broken in.
mutation "63 the ordering holds for the tier that reads it, not the tier that wrote it" "$BUDGET" \
  's/^  case "\$\{1:-none\}" in$/  case none in/m' \
  test/playthrough.bats "while the window was blocked"

# And the harness, which is where this case lived before it could be written at
# all: `retro_refused` is an event without an answer, and there was no way to
# stage an event *with* one. A shim that dropped the staged event would leave
# every [63] test above green while measuring a default `allowed` stream.
mutation "63 the retro's stream never carries the event a test staged" "$SHIM" \
  's/    rate_limit="\$\(cat "\$state\/retro.rate_limit"\)"/    :/' \
  test/retro.bats "event and all"

# ── [15] detecting a capability, and never building one ──────────────────────
#
# The refusal itself is not mutated here and it has an owner: `.claude/agents`,
# `.claude/commands`, `.claude/skills` and `.claude/hooks` are in
# `gate_sealed_paths`, and the entry that removes them from that list is [31]'s,
# against test/gate.bats. What is mutated here is everything the seal cannot
# reach: the bar, the ordering, the two roots outside every judged tree, and the
# channel that carries the whole thing.

# The bar, both arms. An uncovered class that had to wait for a recurrence would
# never get one — nothing else in a run raises the same name twice by itself.
mutation "15 an uncovered class waits for a recurrence it will not get" "$CAPABILITY" \
  "s/^    printf 'uncovered\\\\n'\$/    printf 'below-bar 0\\/9\\\\n'/m" \
  test/capability.bats "uncovered class does not wait"

mutation "15 a refinement of what exists is proposed on first sight" "$CAPABILITY" \
  's/^  if \[ "\$n" -ge "\$at" \]; then$/  if true; then/m' \
  test/capability.bats "already has is counted"

# Re-anchored by [113]: the count is a walk of the pilot's copy now, compared as
# strings, and no longer a `grep -c` of a file.
mutation "15 the bar counts sightings of anything rather than of one name" "$CAPABILITY" \
  's/^    \[ "\$line" = "\$kind\/\$name" \] \|\| continue$/    [ -n "\$line" ] || continue/m' \
  test/capability.bats "not the model"

# Reuse before create, one step at a time: a lens that exists must beat building
# one, and a skill that exists must beat it too.
mutation "15 what already exists is never looked for" "$CAPABILITY" \
  's/^    for kind in lens skill agent command; do$/    for kind in ; do/m' \
  test/capability.bats "lens beats a skill"

mutation "15 only a lens counts as something to reuse" "$CAPABILITY" \
  's/^    for kind in lens skill agent command; do$/    for kind in lens; do/m' \
  test/capability.bats "kind does not decide the route"

mutation "15 the proposal does not say what already exists" "$CAPABILITY" \
  's/^\$\(capability__cheapest "\$decision" "\$candidate" "\$where" "\$name"\)$/(nothing)/m' \
  test/capability.bats "cheapest answer"

# The channel: without either of these two lines the whole tier is off and no
# test of it can tell that from a subagent that had nothing to say.
mutation "15 the capability review never runs" "$RETRO" \
  's/^  capability_review "\$RETRO_TOKEN" "\$ticket" "\$findings"$/  :/m' \
  test/capability.bats "ticket on the human sink"

mutation "15 the subagent is never told it may name one" "$RETRO" \
  's/^    "\$\(capability_prompt "\$RETRO_TOKEN"\)" \\$/    \x27(nothing)\x27 \\/m' \
  test/capability.bats "told what already exists"

mutation "15 a retro that only named a capability reads as one that said nothing" "$RETRO" \
  's/ \|\|\n    \[ -n "\$capability" \]; then$/; then/m' \
  test/capability.bats "not a retro that said nothing"

# What an answer that is not one costs: a kind this pack cannot act on must not
# become a ticket nobody can read.
mutation "15 an answer this pack cannot read becomes a proposal anyway" "$CAPABILITY" \
  's/^  if ! capability_is_kind "\$kind" \|\| \[ -z "\$name" \]; then$/  if false; then/m' \
  test/capability.bats "cannot read"

# And the `F`, which is the control and not a flourish: without it the kind is a
# regex, `.*` matches `lens`, and the loop writes a file name a session chose with
# a glob character in it.
#
# `\$1` on both halves, and this entry is why the warning at the top of this file
# names `$1` next to `$(` and `$&`: written bare it is perl's first capture group,
# it interpolates to the empty string, and `grep -qx ""` refuses **every** kind —
# which reads as VACUOUS on a test that was doing its job. `-Mstrict` cannot see
# it and neither can `bash -n`: both halves are legal.
mutation "15 the kind a model answered is read as a pattern" "$CAPABILITY" \
  's/  capability_kinds \| grep -qxF "\$1"/  capability_kinds | grep -qx "\$1"/' \
  test/capability.bats "kind that is a pattern"

# And the two silences. A proposal kept below the bar and a tier switched off are
# both iterations where nothing was asked for, and neither may be silent.
mutation "15 a capability kept below the bar is kept in silence" "$CAPABILITY" \
  's/^      receipt_note "the retro asked for a \$kind called/      : "the retro asked for a \$kind called/m' \
  test/capability.bats "counted out loud"

mutation "15 the capability review switched off says nothing" "$CAPABILITY" \
  's/^    receipt_note "the capability review is off/    : "the capability review is off/m' \
  test/capability.bats "switched off says so"

# ── what the seal does not cover ─────────────────────────────────────────────
#
# Two roots reach a later spawn without entering any tree the scope-guard
# compares: the main working tree an iteration is not judged in, and the
# operator's home a lens is deliberately spawned to read.
mutation "15 what a fresh session loads is never witnessed" "$CAPABILITY" \
  's/^capability_witness\(\) \{/capability_witness() { return 1;/m' \
  test/capability.bats "operator's home"

mutation "15 the operator's home is not a place a capability can appear" "$CAPABILITY" \
  's/^  \[ -z "\$\{HOME:-\}" \] \|\| \[ "\$HOME" = "\$root" \] \|\| printf .%s\\n. "\$HOME"$/  :/m' \
  test/capability.bats "operator's home"

mutation "15 a capability that appeared under the run is not said out loud" "$CAPABILITY" \
  's/^    receipt_gap "a capability surface changed while this run was in flight/    : "a capability surface changed while this run was in flight/m' \
  test/capability.bats "main tree"

mutation "15 the witness does not follow a symlinked skill" "$CAPABILITY" \
  's/find -L "\$path" -type f/find "\$path" -type f/' \
  test/capability.bats "symlinked skill"

mutation "15 nothing measures the surfaces again after the session" "$LOOP" \
  's/^  drift_lines="\$\(capability_drift "\$\{RALPH_RETRO_STATE:-\}"\)" \|\| true$/  drift_lines=\x27\x27/m' \
  test/capability.bats "operator's home"

# And the values that would switch the tier off without saying so.
mutation "15 a CAPABILITY that is neither on nor off is read as off" "$CAPABILITY" \
  's/^    on \| off\) ;;$/    on | off | maybe) ;;/m' \
  test/capability.bats "neither on nor off"

mutation "15 a bar of zero is accepted" "$CAPABILITY" \
  's/^  case "\$\{CAPABILITY_RECUR_AT:-\}" in\n    .. \| 0 \| \*\[!0-9\]\*\)$/  case "\${CAPABILITY_RECUR_AT:-}" in\n    XX)/m' \
  test/capability.bats "bar of zero is refused"

mutation "15 the preflight never asks about this tier" "$LOOP" \
  's/^  capability_preflight \|\| rc=1$/  :/m' \
  test/capability.bats "neither on nor off"

# ── [37] the ids of the tracker are a line of words ──────────────────────────
#
# The id namespace is file names a session — or a human — chooses, so each edit
# below is the code exactly as it stood before [37]: a list of ids handed over as
# words, or a membership test asking about words. They are separate entries and
# not one, because the two halves of the same expansion are not the same failure:
# a space cuts an id into ids nothing carries, a `[` replaces it by whatever the
# current directory holds, and a test covering one says nothing about the other.

mutation "37 the strays are recut into words" "$FAILURES" \
  's/  proc_lines "\$\(tracker_ids\)"\n  for id in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n    \[ -n "\$id" \] \|\| continue\n    ! failures__in_list/  for id in \$(tracker_ids); do\n    ! failures__in_list/' \
  test/failures.bats "one stray, not two ghosts"

mutation "37 the register exempts every word of an id" "$FAILURES" \
  's/    if \[ "\$line" = "\$needle" \]; then return 0; fi/    case " \$line " in *" \$needle "*) return 0 ;; esac/' \
  test/failures.bats "shares a word with it"

mutation "37 the quarantine note runs two ids together" "$FAILURES" \
  's!^failures__join\(\) \{!failures__join() { printf "%s" "\$1" | tr -s " " "\\n" | sed "/^\$/d" | tr "\\n" " " | sed "s/ *\$//; s/ /, /g"; return 0;!m' \
  test/failures.bats "one stray, not two ghosts"

mutation "37 the claim sweep walks words" "$CLAIM" \
  's/  proc_lines "\$\(tracker_ids\)"\n  for id in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n    \[ -n "\$id" \] \|\| continue\n    status=/  for id in \$(tracker_ids); do\n    status=/' \
  test/claim.bats "carries a space is still swept"

mutation "37 a sibling in flight exempts every word of its id" "$CLAIM" \
  's/    if \[ "\$line" = "\$needle" \]; then return 0; fi/    case " \$line " in *" \$needle "*) return 0 ;; esac/' \
  test/claim.bats "shares a word with it"

# The producer of that same list, one layer up, and it fails differently from the
# entry above: there the fence answers for a word, here the whole list arrives as
# one line and exempts nobody at all.
mutation "37 the ids in flight are handed over as a line of words" "$LOOP" \
  's/awk -F.\\t. .NF > 1 \{ print \$4 \}./awk -F\x27\\t\x27 \x27NF > 1 { printf "%s ", \$4 }\x27/' \
  test/concurrency.bats "does not reclaim a claim this run is holding"

mutation "37 the surface owner is looked up by words" "$GATE" \
  's/  proc_lines "\$ids"\n  for id in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n    \[ -n "\$id" \] \|\| continue\n    \[ "\$id" != "\$self" \]/  for id in \$ids; do\n    [ "\$id" != "\$self" ]/' \
  test/gate.bats "under a name with a space"

mutation "37 a carrier is named by its first word" "$TRACKER_IFACE" \
  's/      "\$nn"-\*\) printf \x27%s\\n\x27 "\$id" ;;/      "\$nn"-*) printf \x27%s\\n\x27 \$id ;;/' \
  test/tracker-local.bats "the name its file really has"

# ── [47] tracker_open_ticket has no lock ─────────────────────────────────────
#
# Allocating an `NN` is a read-modify-write on a directory with three producers,
# and a collision is permanent: a bare number stops resolving, so every ticket
# carrying `Blocked by: NN` leaves the frontier for good ([27]). Neither repair can
# reach the one the loop creates — the preflight ran at the start of the run, and
# the quarantine's renumber is disarmed by the register of the loop's own writes
# ([13]/[42]) precisely because it is the loop that wrote it.
#
# Each refusal below has its twin that removes the ability to act: a guard that let
# nobody in would satisfy every "it refused" assertion on its own.

mutation "47 the number is allocated with nothing serialising it" "$TRACKER" \
  's/  tracker_local__open_guard_take \|\| \{\n    tracker_local__open_refused [^\n]*refusing to allocate a number[^\n]*\n    return 1\n  \}\n/  true\n/' \
  test/tracker-local.bats "refuses a number it cannot allocate"

mutation "47 the renumber allocates beside an opening" "$TRACKER" \
  's/  tracker_local__open_guard_take \|\| \{\n    tracker_local__open_refused [^\n]*refusing to renumber[^\n]*\n    return 1\n  \}\n/  true\n/' \
  test/tracker-local.bats "renumber refuses rather than allocating"

mutation "47 the guard never lets anybody in" "$TRACKER" \
  's/^tracker_local__open_guard_take\(\) \{/tracker_local__open_guard_take() { return 1;/m' \
  test/tracker-local.bats "refuses a number it cannot allocate"

mutation "47 a finished opening keeps the guard" "$TRACKER" \
  's/^tracker_local__open_guard_release\(\) \{/tracker_local__open_guard_release() { return 0;/m' \
  test/tracker-local.bats "not left behind by an opening"

# The width of the window, and it is the ordering rather than the guard: the
# number used to be chosen before the body was read, so it was reserved and
# unwritten for as long as its caller took to produce one.
mutation "47 the number is chosen before the body arrives" "$TRACKER" \
  's/  mkdir -p "\$dir"\n  body="\$\(cat\)"\n\n/  mkdir -p "\$dir"\n\n/; s/  nn="\$\(tracker_local__next_nn\)"\n/  body="\$(cat)"\n  nn="\$(tracker_local__next_nn)"\n/' \
  test/tracker-local.bats "slow to arrive does not hold a number"

mutation "47 a slug already on the sink is opened again" "$TRACKER" \
  's/^tracker_local__slug_taken\(\) \{/tracker_local__slug_taken() { return 1;/m' \
  test/tracker-local.bats "opens a slug once"

# The same race by its other end: the question and the write on opposite sides of
# the guard, which is what `capability_propose` did when it read `tracker_ids`
# first. The edit puts the check back where the answer goes stale.
mutation "47 the slug is looked up before the body, outside the guard" "$TRACKER" \
  's/  if \[ -n "\$unique" \] && tracker_local__slug_taken "\$dir" "\$slug"; then\n    tracker_local__open_guard_release\n    return 0\n  fi\n\n//; s/  body="\$\(cat\)"\n/  if [ -n "\$unique" ] \&\& tracker_local__slug_taken "\$dir" "\$slug"; then return 0; fi\n  body="\$(cat)"\n/' \
  test/tracker-local.bats "does not open a slug a second one landed"

# The register wants the id the guards will meet in `issues/`, never the slug the
# caller passed: a line naming no ticket exempts nothing, and the proposal the loop
# just opened is quarantined as work a session gave itself ([42]).
mutation "47 a unique opening registers its slug instead of its id" "$TRACKER_IFACE" \
  's/^    open_ticket \| open_unique \| renumber\)$/    open_ticket | renumber)/m' \
  test/tracker-local.bats "the id it made, not the slug"

# And its twin: a line for a creation that did not happen hands both guards an id
# to skip for a ticket this run never touched.
mutation "47 an opening that opened nothing is registered all the same" "$TRACKER_IFACE" \
  's/^      tracker__note_write "\$out"$/      tracker__note_write "\${out:-\$1}"/m' \
  test/tracker-local.bats "opened nothing writes no line"

# ── [39] a name git does not print as itself ─────────────────────────────────
#
# `git diff-tree` C-quotes any name outside pure ASCII, so `docs/spécification.md`
# reached the four consumers of the changed-file list as `"docs/sp\303\251cification.md"`
# — a string `git cat-file`, `git add`, `rm` and `checkout-index` all refuse. Each
# edit below is the code exactly as it stood before [39], and they are separate
# entries for the reason [37] gives about its own family: the four consumers fail
# differently, and a test covering one says nothing about the others.

# The producer every consumer of a changed-file list reads through, so a single
# line carries the whole family. Named against the language gate's test, which is
# where the ticket's own exit criterion is asserted: the count [17] posted while
# waiting for this is zero, and the file is judged under the name it really has.
mutation "39 the changed-file list keeps git's quoting" "$GATE" \
  's/  proc_git -c core\.quotePath=false diff-tree -r --name-only "\$base" "\$now" 2>\/dev\/null \|\n    gate__drop_bookkeeping/  proc_git diff-tree -r --name-only "\$base" "\$now" 2>\/dev\/null | gate__drop_bookkeeping/' \
  test/lang.bats "name it really has"

# The third producer, and the one the ticket did not name: the diff between the
# judged tree and the tree as it is now, which the zone line and the containment of
# what a review lens wrote both read.
mutation "39 the gate's own after-diff keeps git's quoting" "$GATE" \
  's/  proc_git -c core\.quotePath=false diff-tree -r --name-only "\$judged" "\$now" 2>\/dev\/null \|\n    gate__drop_bookkeeping/  proc_git diff-tree -r --name-only "\$judged" "\$now" 2>\/dev\/null | gate__drop_bookkeeping/' \
  test/gate.bats "named readably too"

# The second producer, aimed at its own trees: the restore reads `--name-status`
# and would otherwise inherit the fix through nothing at all.
mutation "39 the restore's own list keeps git's quoting" "$GATE" \
  's/\$\(proc_git -c core\.quotePath=false diff-tree -r --name-status "\$base" "\$now" 2>\/dev\/null\)/$(proc_git diff-tree -r --name-status "\$base" "\$now" 2>\/dev\/null)/' \
  test/failures.bats "removes a name outside pure ASCII"

# What is left quoted whatever that setting says — a tab, a newline, a quote — is
# refused rather than compared to a surface it cannot be compared to. The test
# declares `*`, so a guard that merely stopped matching would still go green.
mutation "39 a name the gate cannot address is judged like any other" "$GATE" \
  's/    if gate_unaddressable "\$file"; then\n      rc=1\n      if \[ -z "\$class" \]; then class=internal; fi\n      printf .wrote %s, a name this gate cannot address[^\n]*\n      continue\n    fi\n//' \
  test/gate.bats "cannot address is red whatever"

# The same question at the other end of the same iteration: the restore must not
# print a name it could not act on as one it put back ([30]).
mutation "39 the restore claims it put back what it could not touch" "$GATE" \
  's/    if gate_unaddressable "\$path"; then\n      gate__gap "could not put back[^\n]*\n      continue\n    fi\n//' \
  test/failures.bats "not reported as one this rollback put back"

# And the channel that admission travels on. `gate_restore_tree` returns its list
# on stdout, both callers read it through a command substitution, so a gap printed
# there is counted as a path that was restored — a failure reported as a success.
mutation "39 the restore's admissions go into its own return value" "$GATE" \
  's/      gate__gap "could not put back \$path — git prints this name quoted and nothing here can address it" >&2/      gate__gap "could not put back \$path — git prints this name quoted and nothing here can address it"/' \
  test/failures.bats "not reported as one this rollback put back"

# The durable commit, as it stood: one call, the list cut into words and globbed.
#
# Named against the path with a *space* and not against the accented one, and the
# first draft of this entry came back VACUOUS for saying otherwise: once the
# producer no longer quotes, `docs/spécification.md` survives word splitting like
# any other name, so the accented test says nothing about this line. What this line
# carries is the [33] half — and it carries it whole, `git add` refusing the entire
# call on one bad pathspec, so the mutated iteration commits nothing at all.
# Recalibrated by [50], which added `--force` and a status test to the loop body.
#
# The first recalibration was a different mutation — rejoining the list into one
# whitespace word one line below, so the anchor would stop moving — and its twin
# came back VACUOUS on a healthy test: `$(... | tr '\n' ' ')` is a **no-op on a
# one-element list**, and the module test that names that twin changes exactly one
# path. The guarantee here is that the list is not word-split, so the mutation has
# to word-split it.
mutation "39 the durable commit stages a line of words" "$FAILURES" \
  's/  proc_lines "\$changed"\n  for path in [^\n]*\n    \[ -n "\$path" \] \|\| continue\n    if ! GIT_INDEX_FILE="\$idx" proc_git add -A --force -- ":\(literal\)\$path" >\/dev\/null 2>&1; then\n.*?\n  done\n/  GIT_INDEX_FILE="\$idx" proc_git add -A --force -- \$changed >\/dev\/null 2>\&1 || true\n/s' \
  test/failures.bats "commits a path whose name carries a space"

# Its twin at the other end of the same function: the caller's index is restaged
# from the same list, so a name that list could not carry left a staged deletion
# behind. Named against a test driven at the *module*, and that is the finding
# rather than a shortcut — since [13] this commit runs in a throwaway worktree, so
# the index it puts back goes with the worktree and no full-loop test can see this
# line. The first draft of this entry named the end-to-end test and came back
# VACUOUS: it was measuring `concurrency__refresh`, one module over.
mutation "39 the index is put back from a line of words" "$FAILURES" \
  's/  proc_lines "\$changed"\n  for path in [^\n]*\n    \[ -n "\$path" \] \|\| continue\n    proc_git add -A --force -- ":\(literal\)\$path" >\/dev\/null 2>&1 \|\| true\n  done\n/  proc_git add -A --force -- \$changed >\/dev\/null 2>\&1 || true\n/' \
  test/failures.bats "no staged reversal, a name with a space included"

# What that `|| true` costs when it fires, which is the general form of the defect
# above: approved, absent from the commit, and silent.
mutation "39 a path git refused to stage is dropped without a word" "$FAILURES" \
  's/    failures__in_list "\$path" "\$refused" \|\| continue\n    failures__gap "\$ticket: \$path was approved by the gate and could not be staged — it is not in this commit"/    failures__in_list "\$path" "\$refused" || continue\n    :/' \
  test/failures.bats "git would not stage is named"

# The last caller [33] had missed: the rollback rejoined the restored paths into
# one whitespace word to unstage them.
mutation "39 the unstaging is handed a line of words" "$FAILURES" \
  's/    proc_git reset -q -- ":\(literal\)\$path" 2>\/dev\/null \|\| true\n    undone=\$\(\(undone \+ 1\)\)/    undone=\$((undone + 1))/; s/  if \[ "\$undone" -gt 0 \]; then/  if [ -n "\$paths" ]; then\n    proc_git reset -q -- \$paths 2>\/dev\/null || true/' \
  test/failures.bats "unstaging survives a path"

# The third place the same list was rejoined into a word, one module over: the
# refresh of the main working tree after a fold walks the list by line and then
# handed `git reset` all of it at once. What it costs is the state that function
# exists to prevent — a delivered path left staged as a deletion in the tree a
# human looks at in the morning.
mutation "39 the tree refresh unstages a line of words" "$CONCURRENCY" \
  's/  proc_lines "\$acted"\n  for path in [^\n]*\n    \[ -n "\$path" \] \|\| continue\n    \(cd "\$root" && proc_git reset -q -- ":\(literal\)\$path" 2>\/dev\/null\) \|\| true\n  done\n/  (cd "\$root" \&\& proc_git reset -q -- \$(printf \x27%s\x27 "\$acted" | tr \x27\\n\x27 \x27 \x27) 2>\/dev\/null) || true\n/' \
  test/failures.bats "commits a path whose name carries a space"

# The residue, at the one consumer that answers about it with a count rather than a
# verdict: a name git quotes whatever `core.quotePath` says is not prose this branch
# can read, and pretending to judge it drops it out of the count in silence.
mutation "39 the language gate judges a name it cannot read" "$LANGLIB" \
  's/    if gate_unaddressable "\$file"; then\n      unaddressable=\$\(\(unaddressable \+ 1\)\)\n      continue\n    fi\n//' \
  test/lang.bats "still prints quoted is counted"

# ── [49] the tracker directory holds the pack's own transients ───────────────
#
# `failures_protect_tracker` compared two tree objects of `issues/` as though that
# directory held nothing but tickets, and this pack puts three other kinds of
# object in there: a claim's guard directory, the temp file every atomic write
# leaves beside its target, the working copy `set_fields` publishes from. One held
# across the pre-session snapshot and released inside the window arrives as a `D`,
# and `checkout-index` put it back — a session that wrote nothing accused on its
# own ticket, an innocent iteration refused a green, and for a claim's guard a lock
# restored with the pilot's own live pid, which nothing releases and which takes
# that ticket off the frontier for the rest of the run.
#
# The predicate has two clauses answering for different producers, so they are
# separate entries: everything this pack leaves in there fails the suffix, and only
# a session can produce a `.md` one level down.

mutation "49 anything beside a ticket is a ticket" "$TRACKER" \
  's/    "\$dir"\/\*\.md\) ;;/    "\$dir"\/*) ;;/' \
  test/failures.bats "atomic write's temp file that vanished"

mutation "49 a .md below the tracker is a ticket" "$TRACKER" \
  's/  rest="\$\{path#"\$dir"\/\}"\n  case "\$rest" in\n    \*\/\*\) return 1 ;;\n  esac\n//' \
  test/failures.bats "is not a ticket is named"

mutation "49 the guard restores whatever moved in there" "$TRACKER" \
  's/    if ! tracker_local__is_ticket_path "\$path" "\$dir"; then\n      printf [^\n]*\n      continue\n    fi\n//' \
  test/failures.bats "claim guard a sibling dropped"

# And the other half of the same decision: what it stops restoring, it names. A
# filter nobody is told about reads exactly like a directory in which nothing else
# ever moves ([24]).
mutation "49 what it leaves alone is left alone in silence" "$FAILURES" \
  's/  \[ "\$others_n" = 0 \] \|\|\n    failures__say [^\n]*\n//' \
  test/failures.bats "is not a ticket is named"

# The fourth reader of [39]'s question, and the only one that cannot tell whether
# what it is looking at is a ticket: without it a quoted name falls through the
# filter into the zone line, as though a ticket the session removed were a temp
# file this pack had left lying about.
mutation "49 a ticket it cannot address is passed over as bookkeeping" "$TRACKER" \
  's/    if gate_unaddressable "\$path"; then\n      printf [^\n]*\n      continue\n    fi\n//' \
  test/failures.bats "cannot address is not vouched"

# What a human sorting the human sink in the morning can tell apart without opening
# the receipt: a plan nothing could be made of, and a plan that was never written.
mutation "49 a split that created nothing says nothing on its ticket" "$FAILURES" \
  's/    printf \x27Re-slice refused[^\n]*\n      tracker_append_note "\$ticket" \|\| true\n//' \
  test/failures.bats "could create nothing"

# And why it created nothing, which only the backend knows: `run.log` records the
# ticket's own escalation (`too-big`), which is the wrong cause, and the two lines
# that name the guard are `printf … >&2`.
mutation "49 the cause of a refused allocation stays on the console" "$TRACKER" \
  's/^  receipt_gap "the ticket-open guard was held[^\n]*\n//m' \
  test/failures.bats "could create nothing"

# The guard [47] added is released by the call that took it and by nothing else —
# unlike the run lock, whose acquisition installs a trap — so a run killed while
# holding it crossed every later run in silence.
mutation "49 a guard a dead run left behind is counted by nobody" "$GATE" \
  's/^gate__stale_guards\(\) \{/gate__stale_guards() { return 1;/m' \
  test/gate.bats "left holding inside the feature"

# Its twin, and what it asserts changed shape with [77] without changing what it
# is for: a guard whose owner still answers is a different fact from one nobody
# owns, and putting it on the line that says an earlier run left it behind is the
# false alarm that makes a morning line unreadable. It now has a line of its own
# instead of silence, and this entry is what keeps the two apart.
mutation "49 a guard something alive is holding is counted as a leak" "$GATE" \
  's/    if \[ -n "\$owner" \] && kill -0 "\$owner" 2>\/dev\/null; then\n      nl=/    if false; then\n      nl=/' \
  test/gate.bats "left holding inside the feature"

# A ticket no iteration could claim had no line in `run.log` at all: the run ended
# sterile against it, and the file a human opens in the morning never named it.
mutation "49 a ticket nobody could claim leaves no line in the journal" "$LOOP" \
  's/^  loop_journal_append "\$ticket" claim-refused 0 0 0\n//m' \
  test/loop-happy-path.bats "no iteration could claim"

# And the sentence itself, as it stood: one line for two causes, naming a holder
# that does not exist whenever the tracker's own exclusion is what refused.
mutation "49 the refusal names an owner nobody holds" "$LOOP" \
  's/^loop__claim_refused\(\) \{/loop__claim_refused() { loop_log "could not claim \$1 — someone else has it"; loop_journal_append "\$1" claim-refused 0 0 0; return 0;/m' \
  test/loop-happy-path.bats "no iteration could claim"

# ── [46] the configuration decides what git runs, too ────────────────────────
#
# Every entry aims at a guarantee and not at the contents of a list: replacing
# what `gate_config_keys` returns wholesale would prove that a key nobody watches
# is not watched, which nobody doubts. The one entry that does touch the list
# takes a *single* key out of it, which is the edit a later ticket tidying this up
# would really make.

# The whole fourth kind. Without it the frontier is [30]'s again — what a check
# can see — and says nothing at all about what git runs.
mutation "46 the configuration half of the frontier is never read" "$GATE" \
  's/^gate__config_manifest\(\) \{/gate__config_manifest() { return 0;/m' \
  test/gate.bats "run its own program through the repository config"

# One key off the derived list, which is what makes the list a list and not a
# decoration: the mechanism still works, and this one key goes unwatched.
mutation "46 core.fsmonitor is off the watched list" "$GATE" \
  's/    \x27core\\\.fsmonitor\x27 \\\n//' \
  test/gate.bats "run its own program through the repository config"

# The file that arms a filter on a path. Without it a `filter.<n>.smudge` is
# watched and inert, and `* filter=x` — or a bare `* text=auto` — is not watched
# at all.
mutation "46 the attributes file is not a source of its own" "$GATE" \
  's/^gate__config_attributes_path\(\) \{/gate__config_attributes_path() { return 0;/m' \
  test/gate.bats "attributes file alone is a movement"

# The verdict. Detected, restored, and not a finding: the iteration goes green
# over a run that has just been executing a program a session chose.
mutation "46 moving what git runs is not a finding" "$GATE" \
  's/    \[ "\$kind" = cfg \] && \[ -n "\$name" \] \|\| continue/    continue/' \
  test/gate.bats "run its own program through the repository config"

# The restore reporting its intention instead of its result — the same lie [30]
# paid for one mechanism up, on the door [15] found open: `git config --unset`
# writes *this* repository's config, so a value in the operator's home survives it
# untouched and "(put back)" would be false.
mutation "46 a configuration restore that was only attempted claims success" "$GATE" \
  's/  proc_git config --unset-all "\$name" >\/dev\/null 2>&1 \|\| true\n  \[ "\$\(gate__frontier_current "\$name"\)" = "\$pinned" \]/  return 0/' \
  test/gate.bats "cannot put back is named"

# Where the restore falls, which is the question [32] asked once and [46] had to
# ask again: put back only at the three gated sites, the tracker guard has already
# staged and checked out every ticket through the session's own filter.
mutation "46 the frontier is put back only once the tracker has been read" "$LOOP" \
  's/^  gate_frontier_put_back >\/dev\/null \|\| true$/  :/m' \
  test/gate.bats "put back before the tracker guard"

# And the register's own rule, which is what makes a second caller safe ([41]
# wrote it as a convention about call sites): a movement no restore can undo is
# re-detected by every look, so without this the iteration is billed twice for one
# widening and every sibling in flight with it.
mutation "46 one movement is recorded once per look instead of once per iteration" "$GATE" \
  's/      \*"\$nl\$tag\$tab\$line\$nl"\*\) continue ;;/      *"never matches this") continue ;;/' \
  test/gate.bats "cannot put back is named"

# ── [46] the witness of [15] reaches a document ──────────────────────────────

# The line itself. Without it the witness is back to a receipt that does not exist
# on this route and a stdout that has scrolled.
mutation "46 the capability witness says nothing a document can keep" "$CAPABILITY" \
  's/    printf \x27%s\\t%s\\t%s\\n\x27 "\$path" capability-drift \\\n      "a capability surface changed under this run: \$path"/    :/' \
  test/capability.bats "iteration a run stops on"

# The pilot's half: the iteration measured it and handed it over in its answer
# ([98]), and nothing carried it to the file a human opens in the morning.
mutation "46 the drift never reaches the run journal" "$LOOP" \
  's/    loop__journal_finding "\$subject" "\$\{said:-capability-drift\}"/    :/' \
  test/capability.bats "iteration a run stops on"

# ── [09] the one-shot successor ──────────────────────────────────────────────
#
# Two halves, and they fail differently. The **chain** is about what a night
# survives — a reversed order still works every week nobody reboots. The
# **instant** is about arming on something nothing measured, which is [27]'s
# fallback that disarms itself, wearing a different hat.

# The ordering, which is the whole of the chain's guarantee. Reversed, the
# transient timer in tmpfs is tried first and a reboot during the wait takes the
# successor with it.
mutation "09 the chain is not ordered by reboot survival" "$SCHEDULER_LIB" \
  's#  printf \x27at\\n\x27\n  case "\$platform" in\n    Darwin\) ;;\n    \*\) printf \x27systemd-run\\n\x27 ;;\n  esac#  case "\$platform" in\n    Darwin) ;;\n    *) printf \x27systemd-run\\n\x27 ;;\n  esac\n  printf \x27at\\n\x27#' \
  test/scheduler.bats "survives a reboot"

# The platform half: a mac has no systemd, and trying one there is a mechanism
# that can only ever fail.
mutation "09 the chain offers systemd on a mac" "$SCHEDULER_LIB" \
  's#    Darwin\) ;;\n    \*\) printf \x27systemd-run\\n\x27 ;;#    *) printf \x27systemd-run\\n\x27 ;;#' \
  test/scheduler.bats "no systemd"

# `none` as a declaration. Without it a project that said it has no scheduler is
# handed one anyway.
mutation "09 SCHEDULER=none is not a declaration" "$SCHEDULER_LIB" \
  's#    none\) return 0 ;;#    none) ;;#' \
  test/scheduler.bats "is a declaration"

# And the other side of that key: a project that named one mechanism falls
# through to the next, so it is told its night survives a reboot when it does not.
mutation "09 naming one mechanism falls through to the next" "$SCHEDULER_LIB" \
  's#    at \| systemd-run\)\n      printf \x27%s\\n\x27 "\$\{SCHEDULER:-\}"\n      return 0\n      ;;#    at | systemd-run) ;;#' \
  test/scheduler.bats "never the next one down"

# The chain probing the machine at all. Without it every candidate is "available"
# and the first submission is where a missing binary is discovered.
mutation "09 the chain does not ask what this machine has" "$SCHEDULER_LIB" \
  's#    command -v "\$mech" >/dev/null 2>&1 \|\| continue\n##' \
  test/scheduler.bats "does not have is not in the chain"

# ── [09] the instant, and the four ways it is not one

# `exit 6` has two causes and only one carries an instant ([08]). Without this
# guard the empty field is arithmetic and the successor is armed at the epoch 0.
mutation "09 a reset nothing measured is armed anyway" "$SCHEDULER_LIB" \
  's#    \x27\x27 \| \*\[!0-9\]\*\)\n      RALPH_SUCCESSOR_WHY="not arming a successor: the reset of the window#    zzz-never-matches)\n      RALPH_SUCCESSOR_WHY="not arming a successor: the reset of the window#' \
  test/scheduler.bats "nothing measured"

# A reset already past. Arming on it wakes a run into the same wall, which arms
# again — an arming storm rather than a night.
mutation "09 a reset in the past is armed" "$SCHEDULER_LIB" \
  's#  if \[ "\$span" -le 0 \]; then#  if [ "\$span" -le -999999999 ]; then#' \
  test/scheduler.bats "in the past"

# "Never +7 days" is a ceiling the window carries. Without it a clock that is
# wrong buys a successor at any instant the endpoint cares to name.
mutation "09 a weekly window has no ceiling of its own" "$SCHEDULER_LIB" \
  's#  printf \x27seven_day\\t604800\\n\x27#  printf \x27seven_day\\t99999999\\n\x27#' \
  test/scheduler.bats "further out than its window"

# The paired witness one line down: with a single shared ceiling both windows
# would pass the entry above and a session window would be armable a week out.
mutation "09 a session window is priced like a weekly one" "$SCHEDULER_LIB" \
  's#  printf \x27five_hour\\t18000\\n\x27#  printf \x27five_hour\\t604800\\n\x27#' \
  test/scheduler.bats "held to five hours"

# A window name this pack does not know, given the widest ceiling instead of a
# refusal — which is the fail-open this whole module is written against.
mutation "09 an unknown window is priced at a week" "$SCHEDULER_LIB" \
  's#    printf \x27%s\\n\x27 "\$seconds"\n    return 0\n  done\n  return 1\n\}#    printf \x27%s\\n\x27 "\$seconds"\n    return 0\n  done\n  scheduler__ceiling_max\n}#' \
  test/scheduler.bats "cannot price"

# The instant from a session's own stream, held to what a pause costs. Without
# it a forged `rate_limit_event` buys a successor days out ([08], [23]).
mutation "09 an instant a session wrote is not capped" "$SCHEDULER_LIB" \
  's#  if \[ "\$source" = stream \] && \[ "\$span" -gt "\$\{BUDGET_MAX_PAUSE:-21600\}" \]; then#  if false; then#' \
  test/scheduler.bats "a session wrote"

# `at` takes whole minutes, so the rounding has a direction and only one of them
# is safe: down wakes the run *before* the wall lifts.
mutation "09 the deadline is rounded down to the minute" "$SCHEDULER_LIB" \
  's#\+ 59\) / 60 \* 60#+ 0) / 60 * 60#' \
  test/scheduler.bats "rounded up to the minute"

# ── [09] the singleton, and what a successor is handed

mutation "09 a second successor is armed over the first" "$SCHEDULER_LIB" \
  's#  if at="\$\(scheduler_armed_at\)"; then#  if false; then#' \
  test/scheduler.bats "already armed for this tree"

# The paired witness: a marker read as live for ever wedges every run after the
# first weekly wall, and passes the entry above.
mutation "09 a marker whose instant has passed still blocks" "$SCHEDULER_LIB" \
  's#  \[ "\$at" -gt "\$now" \] \|\| return 1#  [ -n "\$at" ] || return 1#' \
  test/scheduler.bats "instant has passed"

mutation "09 nothing records that a successor was armed" "$SCHEDULER_LIB" \
  's#  scheduler__mark "\$RALPH_SUCCESSOR_AT" "\$armed" \|\|\n    scheduler__log "armed a successor and could not record it[^\n]*"#  :#' \
  test/scheduler.bats "out of reach of a git add"

# What a successor runs. Anything but the loop is a job that takes neither lock.
mutation "09 the successor is not a run of this loop" "$SCHEDULER_LIB" \
  's#"\$\(scheduler__quote "\$root/\.claude/loop\.sh"\)"#"\$(scheduler__quote "\$root/.claude/lib/select.sh")"#' \
  test/scheduler.bats "takes the run lock"

# `at` mails a job's output, and a headless box has no MTA: without the redirect
# a successor that ran leaves nothing a human can read.
mutation "09 the queued job output goes nowhere" "$SCHEDULER_LIB" \
  's#\[ -z "\$out" \] \|\| exec >>"\$out" 2>&1;#:;#' \
  test/scheduler.bats "lands beside the run journal"

# The decision, mutated the way it would really be undone: by handing the
# successor one of this run's own workspaces ([40] — a queued command line is
# readable by anything running as this user).
mutation "09 the successor is handed one of this run own secrets" "$SCHEDULER_LIB" \
  's#  printf \x27 RALPH_CONFIG=%s\x27 "\$\(scheduler__quote "\$cfg"\)"#  printf \x27 RALPH_CONFIG=%s\x27 "\$(scheduler__quote "\$cfg")"\n  printf \x27 RALPH_RETRO_STATE=%s\x27 "\$(scheduler__quote "\$\{RALPH_RETRO_STATE:-\}")"#' \
  test/scheduler.bats "names nothing of this run"

# ── [09] the residue a fresh run would adopt, and the human fallback

mutation "09 the run-level residue is never read" "$GATE" \
  's/^gate_frontier_residue\(\) \{/gate_frontier_residue() { return 1;/m' \
  test/scheduler.bats "named as a residue"

mutation "09 the pilot does not hand the residue to the scheduler" "$LOOP" \
  's#  residue="\$\(gate_frontier_residue \|\| true\)"#  residue=""#' \
  test/scheduler.bats "queues nothing for the morning"

mutation "09 a residue does not stop the arming" "$SCHEDULER_LIB" \
  's#  if \[ -n "\$residue" \]; then#  if false; then#' \
  test/scheduler.bats "whatever the instant says"

mutation "09 a project that resumes by hand is scheduled for anyway" "$SCHEDULER_LIB" \
  's#  if \[ "\$\{WEEKLY_RESUME:-schedule\}" != schedule \]; then#  if false; then#' \
  test/scheduler.bats "by hand"

# Every mechanism refused and the run says it armed one: the false green of this
# module, and the only one that would let an AFK night end in silence.
mutation "09 a refused submission reads as an armed successor" "$SCHEDULER_LIB" \
  's#  if \[ -z "\$armed" \]; then#  if false; then#' \
  test/scheduler.bats "not a silent success"

# "Armed" read as "will run". `at` answers for its queue and never for the job.
mutation "09 arming claims more than a submission" "$SCHEDULER_LIB" \
  's/^scheduler_caveat\(\) \{/scheduler_caveat() { return 0;/m' \
  test/scheduler.bats "cannot promise"

# ── [09] the wiring, in the pilot

mutation "09 the wall arms nothing" "$LOOP" \
  's#  if \[ "\$\{stop_code:-0\}" = 6 \]; then\n    loop__arm_successor\n  fi#  :#' \
  test/scheduler.bats "arms exactly one successor"

# The journal word. A morning reader has to tell "something will pick this up"
# from "nothing will" without the console output of a process that ended hours ago.
mutation "09 the journal does not tell an armed run from a stopped one" "$SCHEDULER_LIB" \
  's#    0\) printf \x27successor-armed\\n\x27 ;;#    0) printf \x27weekly-pause\\n\x27 ;;#' \
  test/scheduler.bats "arms exactly one successor"

mutation "09 the scheduler keys are not refused at the door" "$LOOP" \
  's#  scheduler_preflight \|\| rc=1#  :#' \
  test/scheduler.bats "outside the set is refused, not read as no mechanism"

mutation "09 a SCHEDULER outside the set is read as no mechanism" "$SCHEDULER_LIB" \
  's#      rc=1\n      ;;\n  esac\n\n  case "\$\{WEEKLY_RESUME:-schedule\}" in#      ;;\n  esac\n\n  case "\$\{WEEKLY_RESUME:-schedule\}" in#' \
  test/scheduler.bats "outside the set is refused, not read as no mechanism"

mutation "09 the cloud skill is refused without its reason" "$SCHEDULER_LIB" \
  's#    schedule \| routines\)#    zzz-never-matches)#' \
  test/scheduler.bats "cloud skill by name"

mutation "09 a WEEKLY_RESUME outside the set is read as human" "$SCHEDULER_LIB" \
  's#      rc=1\n      ;;\n  esac\n\n  return "\$rc"#      ;;\n  esac\n\n  return "\$rc"#' \
  test/scheduler.bats "outside the set is refused, not read as human"

# ── [53] what the queued line carries, and what the job checks before it trusts it

# The guard the job runs before `loop.sh`. Without it the redirection is the
# first thing the job's shell does and it resolves a name a session writes: a
# directory there makes the job exit 1 and the successor never starts at all.
mutation "53 the successor writes through whatever name it was queued with" "$SCHEDULER_LIB" \
  's#usable=\x27ralph_wake_usable\(\) \{ \[ -n "\$1" \][^\n]*\x27#usable=\x27ralph_wake_usable() { [ -n "\$1" ]; };\x27#' \
  test/scheduler.bats "turned into a directory"

# And the other half of the same clause: a check with nowhere to fall back to
# refuses the log and takes the night with it.
mutation "53 a refused log has nothing to fall back to" "$SCHEDULER_LIB" \
  's# ralph_wake_usable "\$2" && out="\$2"; fi;\x27# fi;\x27#' \
  test/scheduler.bats "turned into a directory"

# The fallback lives in the git directory, where nobody looks, so the sentence
# has to reach the file a human opens. Without this line the successor wrote
# somewhere else all night and said so nowhere a reader goes.
mutation "53 the refused log is never named in the journal" "$LOOP" \
  's#    loop_journal_append - successor-log-refused 0 0 0#    :#' \
  test/scheduler.bats "reaches the file a human opens"

# The second selector the environment gives ([31] for the first). Without it a
# run pointed at its tracker by its environment arms a successor that wakes into
# `exit 2, FEATURE is empty` — and journals `successor-armed` doing it.
mutation "53 the queued line does not carry the tracker" "$SCHEDULER_LIB" \
  's#  printf \x27 FEATURE=%s\x27 "\$\(scheduler__quote "\$\{FEATURE:-\}"\)"\n##' \
  test/scheduler.bats "the tracker this run ground"

# The bound on what a marker may claim. Without it the instant a session writes
# into `.git/ralph.successor` decides how many nights are refused.
mutation "53 a marker may claim any instant at all" "$SCHEDULER_LIB" \
  's#  \[ "\$\(\(at - now\)\)" -le "\$\(scheduler__ceiling_max\)" \] \|\| return 1\n##' \
  test/scheduler.bats "could have produced"

# And the bound derived from the table rather than typed: read as zero, every
# marker is beyond it and the fence stops fencing.
mutation "53 the marker bound is not the widest ceiling of the table" "$SCHEDULER_LIB" \
  's#\$2 > max \{ max = \$2 \} END \{ print max \+ 0 \}#END { print 0 }#' \
  test/scheduler.bats "already armed for this tree"

# The word the journal gets. Every refusal said `weekly-pause` until [53], which
# is the exact word of a project that chose to resume by hand.
mutation "53 every refusal is journalled with the same word" "$SCHEDULER_LIB" \
  's#    4\) printf \x27successor-blocked-marker\\n\x27 ;;#    4) printf \x27weekly-pause\\n\x27 ;;#' \
  test/scheduler.bats "which refusal it was"

# A marker nobody woke — the ordinary outcome wherever `atrun` is disabled —
# counted at the start of the next run, the way the other two leftovers are.
mutation "53 a marker nobody woke is counted by nobody" "$GATE" \
  's/^gate__stale_successor\(\) \{/gate__stale_successor() { return 1;/m' \
  test/scheduler.bats "nobody woke is counted"

# The paired witness: counted on the instant and not on the file, or every night
# that armed something would report its own live marker as a leftover.
mutation "53 a marker still waiting for its instant is counted too" "$GATE" \
  's#  \[ "\$at" -le "\$now" \] \|\| return 1#  :#' \
  test/scheduler.bats "nobody woke is counted"

# ── [52] what decides which program the pack runs ────────────────────────────

# The run's baseline of what it resolves its own names to, taken before the first
# session exists. Without it there is nothing to compare a plant against, and the
# witness is silent on the run that produced it.
mutation "52 the run takes no baseline of the programs it runs" "$GATE" \
  's#  gate_path_witness "\$dir" \|\| true\n##' \
  test/gate.bats "plants ahead"

# The trap this ticket is about, one layer down inside its own instrument: bash
# hashes a command path, `command -v` answers out of that table, and the pilot
# resolved `git` before the first session existed. Asked that way the witness
# reports "nothing moved" on exactly the run whose successor runs the plant.
mutation "52 the witness asks this shell's hash table instead of PATH" "$GATE" \
  's/^gate_path_where\(\) \{/gate_path_where() { command -v "\$1" 2>\/dev\/null || printf -- "-\\\\n"; return 0;/m' \
  test/gate.bats "fresh shell"

# The other half of one measurement: a plant *ahead* of the real one moves the
# resolution, a rewrite in place moves only the digest — and the second needs no
# PATH order at all, which makes it the cheaper of the two.
mutation "52 a program overwritten where it stands is not noticed" "$GATE" \
  's# \|\| \[ "\$digest" != "\$was_digest" \]##' \
  test/gate.bats "overwritten where it stands"

# The refusal itself. The queued line carries this run's PATH verbatim and a
# successor is a fresh shell that has hashed nothing, so without this a night ends
# by handing days-out execution to whatever a session left on that PATH.
mutation "52 a run leaving a substituted program arms a successor anyway" "$SCHEDULER_LIB" \
  's#  if \[ -n "\$programs" \]; then#  if false; then#' \
  test/scheduler.bats "planted a program"

# And the pilot's half of it: the scheduler cannot ask this question, the witness
# is the pilot's and dies with it.
mutation "52 the pilot never asks what its programs are before arming" "$LOOP" \
  's#  programs="\$\(gate_path_residue "\$\{RALPH_FRONTIER_COMMON:-\}" \|\| true\)"#  programs=""#' \
  test/scheduler.bats "planted a program"

# The PATH entry no witness can cover, because it is a different directory in
# every shell this pack starts.
mutation "52 the PATH nothing can witness is not refused" "$LOOP" \
  's#  gate_path_preflight \|\| loop__leave 2#  :#' \
  test/gate.bats "not an absolute directory"

# And *when* it is refused, which is the whole of the guarantee: `dirname` here
# would be a program resolved through the very PATH being refused, three dozen
# lines before anything could say so.
mutation "52 the refusal arrives after this pack has run a program" "$LOOP" \
  's#RALPH_DIR="\$\(cd "\$_ralph_src" && pwd\)"#RALPH_DIR="\$(cd "\$(dirname "\$\{BASH_SOURCE\[0\]\}")" && pwd)"#' \
  test/gate.bats "not an absolute directory"

# The entry that cannot travel in a tab-separated witness at all. Without the
# clause the comparison never matches again, the drift fires every iteration and
# no successor is ever armed on that machine, in silence.
mutation "52 a PATH entry the witness cannot record is accepted" "$GATE" \
  's#      \*"\$tab"\* \| \*"\$nl"\*\)#      "ralph-no-such-entry")#' \
  test/gate.bats "cannot travel in the witness"

# And the needle it is matched with. Written as a literal newline because a
# command substitution strips every trailing one, so the obvious spelling is the
# empty string — and an empty needle matches every entry there is, which turns
# this refusal into one that refuses the machine.
mutation "52 the newline needle is an empty string" "$GATE" \
  's#  local nl=\x27\n\x27#  local nl=\x27\x27#' \
  test/gate.bats "not an absolute directory"

# The empty entry a stray colon leaves behind, which means `.` to every shell
# there is and arrives by accident rather than by decision.
mutation "52 the empty PATH entry a stray colon leaves is accepted" "$GATE" \
  's#      /\*\) continue ;;#      "" \| /*) continue ;;#' \
  test/gate.bats "empty PATH entry"

# Both channels at once: `receipt_gap` is called inside the drift, so removing the
# call leaves the receipt and the journal equally silent.
mutation "52 the drift reaches no document at all" "$LOOP" \
  's#\$\(gate_path_drift "\$\{RALPH_FRONTIER_COMMON:-\}"\)##' \
  test/gate.bats "plants ahead"

# [15]'s own lesson, taken rather than repeated: `run.log` is the only durable
# document on the iteration a run stops on, and `git path-drift` there sends a
# human looking for something without saying where.
mutation "52 the journal names the program and not where it resolves" "$GATE" \
  's#\*\) subject="\$name is now \$now" ;;#*) subject="\$name" ;;#' \
  test/gate.bats "plants ahead"

# `-` is the answer for a name no PATH directory answers for, and `[ -f - ]` is
# true in a working directory holding a file called `-`, which a session writes
# with one stray redirection in the worktree this comparison runs in. Without the
# test, every uninstalled name digests to that file and the drift accuses a
# program nobody touched — [49]'s defect through another door.
mutation "52 a name nothing answers for is digested as a file" "$GATE" \
  's#    \[ "\$where" = \x27-\x27 \] \|\| digest="\$\(gate__digest "\$where"\)"\n    \[ "\$where" != "\$was_where" \]#    digest="\$(gate__digest "\$where")"\n    [ "\$where" != "\$was_where" ]#' \
  test/gate.bats "whatever the working directory holds"

# The binary that owns both halves of the judgement — every session and every
# review lens of the next run — left off the list the witness is computed from.
mutation "52 the binary that owns both halves of the judgement is not watched" "$GATE" \
  's#    git claude bash sh at systemd-run#    git bash sh at systemd-run#' \
  test/gate.bats "never the directories"

# ── [91] the shell that carries the verdict ──────────────────────────────────

# The name the four commands of a project go through — `bash -c "$TEST_CMD"`,
# `bash -c "$TYPECHECK_CMD"`, the two of `playthrough__bounded` — and the one
# `scheduler_command` freezes into a successor's line. It was missing from the
# list on the day [52] wrote it, and the derivation is what notices now.
mutation "91 the shell every verdict runs in is on no list" "$GATE" \
  's#    git claude bash sh at systemd-run#    git claude sh at systemd-run#' \
  test/gate.bats "derived from the pack"

# The same edit against the other half of what it buys: not the census, the
# refusal. A run that ends holding a `bash` it did not start with must queue
# nothing for the morning.
mutation "91 a planted bash arms a successor anyway" "$GATE" \
  's#    git claude bash sh at systemd-run#    git claude sh at systemd-run#' \
  test/scheduler.bats "planted a bash"

# The paired witness, and the direction a one-sided derivation cannot see: a list
# *wider* than its criterion has stopped being derived and is a list of what
# somebody once typed. `yes` is a real program on every machine this runs on and
# this pack launches it nowhere.
mutation "91 a name on the list that no call site produces is not noticed" "$GATE" \
  's#basename dirname ps sleep uname#basename dirname ps sleep uname yes#' \
  test/gate.bats "derived from the pack"

# The second half of the ticket: the first word of the project's own four
# commands, which is the program this pack believes above everything it measures
# itself.
mutation "91 the project's own programs are pinned by nobody" "$GATE" \
  's/^gate_path_project_programs\(\) \{/gate_path_project_programs() { return 0;/m' \
  test/gate.bats "out of the configuration"

# And the line that puts them on the manifest, which is a second place the same
# guarantee is lost without the function above changing at all.
mutation "91 the manifest never asks for the project's programs" "$GATE" \
  's#  proc_lines "\$\(gate_path_programs\)"\$\x27\\n\x27"\$\(gate_path_project_programs\)"\n#  proc_lines "\$(gate_path_programs)"\n#' \
  test/gate.bats "out of the configuration"

# And the same edit against a real run, which is where the ordering lives: the
# four keys are configuration, the witness is taken before the first session, and
# nothing but a run can say the config was loaded by then.
mutation "91 a planted project runner arms a successor anyway" "$GATE" \
  's/^gate_path_project_programs\(\) \{/gate_path_project_programs() { return 0;/m' \
  test/scheduler.bats "planted the project"

# A first word that is a path is a file of the project, judged by the scope-guard
# like any other. Pinned as a *name* it is resolved against PATH, where no such
# name lives — a `-` line accusing a program nobody named ([49]'s defect).
mutation "91 a project command that names a path is pinned as a bare name" "$GATE" \
  's#      \*/\*\) continue ;;\n##' \
  test/gate.bats "nothing to pin"

# An environment assignment is a prefix and not the command. Read as the program,
# `NODE_ENV=test npm test` pins `NODE_ENV=test` — a name no PATH answers for — and
# drops the runner on exactly the projects careful enough to set a variable.
mutation "91 an assignment prefix is read as the project's program" "$GATE" \
  's#        \[A-Za-z_\]\*=\*\)#        "ralph-no-such-word")#' \
  test/gate.bats "is a prefix, not the program"

# One name on both lists is one line. Two would be one move reported twice, on a
# channel whose consequence is refusing a successor.
mutation "91 a program on both lists is two lines of the manifest" "$GATE" \
  's#    case "\$seen" in\n      \*" \$name "\*\) continue ;;\n    esac\n##' \
  test/gate.bats "one line of the manifest"

# The trap [52] found one layer down inside its own instrument, still standing at
# the one call site where it is worst: an answer out of this shell's hash table,
# frozen onto a line that runs hours later in a shell that has hashed nothing.
mutation "91 the successor's shell comes from this shell's hash table" "$SCHEDULER_LIB" \
  's#  shell="\$\(gate_path_where bash\)"\n  \[ "\$shell" != \x27-\x27 \] \|\| shell=\x27/bin/bash\x27#  shell="\$(command -v bash 2>/dev/null || printf \x27/bin/bash\x27)"#' \
  test/scheduler.bats "hash table"

# ── [92] the verdict of a branch, and what a session leaves running ──────────

# The channel itself. Reading the exit code back off a file in the gate's own
# directory is what made a verdict writable by whatever the judged session left
# running — a `mktemp` under `$TMPDIR`, created after the run sealed its witnesses
# ([81]), in a directory an `ls` enumerates.
mutation "92 a branch's verdict is read back off a file again" "$GATE" \
  's/    for pair in \$\{GATE_AWAITED:-\}; do\n      case "\$pair" in\n        "\$name="\*\) brc="\$\{pair#\*=\}" ;;\n      esac\n    done/    if [ -f "\$dir\/\$name.rc" ]; then brc="\$(cat "\$dir\/\$name.rc")"; fi/' \
  test/gate.bats "cannot write a branch's verdict"

# And the other end of it: a branch that does not answer with its own status has
# nothing to put in GATE_AWAITED, whoever reads it.
mutation "92 a branch does not answer with its own exit status" "$GATE" \
  's/  "\$\@" >&"\$fd" 2>&1 \|\| rc=\$\?/  "\$@" >\&"\$fd" 2>\&1 || rc=0/' \
  test/gate.bats "with nothing left behind"

# The deadline's half. Losing this answer does not lose the red — a killed branch
# comes back over 128 either way — it loses the sentence that says nothing ran,
# which is the distinction [43] and [45] paid for.
#
# Named against the unit test and not against a run, and that is a measurement
# rather than a preference: the answer is carried twice, by the `return` here and
# by the trap below it, and on a real gate the TERM `gate__await` sends always
# arrives during the walk — so the trap answers and `loop-happy-path` stays green
# without this line. VACUOUS, measured on 23/09/2026. The path that depends on
# this one is a deadline nobody puts away, which is what the test below stages.
mutation "92 the deadline never reports that it expired" "$GATE" \
  's/  return "\$GATE_WATCHDOG_FIRED"\n\}/  return 0\n}/' \
  test/gate.bats "run that armed it is there"

# And the trap that makes that answer reliable rather than usually right: the
# branches die *because* the deadline killed them, so the TERM `gate__await` sends
# next lands while it is still walking the tree.
mutation "92 the deadline's answer is lost to the TERM that puts it away" "$GATE" \
  's/  trap "exit \$GATE_WATCHDOG_FIRED" TERM\n//' \
  test/gate.bats "still says so when it is put away"

# What a session leaves running. Two entries and they are one guarantee held in
# two places: without the group there is nothing to enumerate, and without the
# call nothing enumerates it.
mutation "92 the session is spawned in the group of whoever spawned it" "$SESSION" \
  's/^  set -m$/  :/m' \
  test/gate.bats "a process the session left running is taken back"

mutation "92 what the session left running is nobody's business" "$SESSION" \
  's/^  proc_sweep "\$pid"[^\n]*\n//m' \
  test/gate.bats "a process the session left running is taken back"

# The refusal underneath it, which is what makes the sweep safe to fire at all.
mutation "92 a caller is handed the group it is standing in" "$PROC" \
  's/  \[ -n "\$mine" \] && \[ "\$mine" != 0 \] && \[ "\$leader" != "\$mine" \] \|\| return 0\n//' \
  test/proc.bats "never the group it is handed back"

# ── [95] what this pack launches itself, taken back and named ───────────────
#
# [92] gave a session a process group and a sweep and left the three command lines
# a project hands this pack with neither — measured, and not on a hostile session:
# a `sleep` left by `TEST_CMD` was alive when the run had finished, on a green run
# with the ticket resolved and no line anywhere.
#
# Six entries, and they fail apart. Without the group there is nothing to
# enumerate; without the call nothing enumerates it, at either of the two modules;
# without the one home the two call sites fork a shell of their own again and the
# census is the only thing that notices. The last one is the sweep's silence: it
# speaks only when it found something, and the witness for that is the path where
# the deadline's walk has already emptied the group — where a sweep that spoke
# anyway would accuse a command of leaving `0 process(es)` behind.

mutation "95 the project's command is left in the group that forked it" "$PROC" \
  's/^  set -m$/  :/m' \
  test/proc.bats "leader of a group of its own"

mutation "95 what the project's test command left running is nobody's business" "$GATE" \
  's/  \[ -z "\$GATE_BRANCH_LEADER" \] \|\|\n    proc_sweep "\$GATE_BRANCH_LEADER" "\$GATE_BRANCH_SUBJECT"\n//' \
  test/gate.bats "test command left running is taken back"

mutation "95 the gate's test branch forks a shell of its own again" "$GATE" \
  's/          gate__start tests \\\n            gate__command_branch "the project.s test command" "\$TEST_CMD"/          gate__start tests bash -c "\$TEST_CMD"/' \
  test/gate.bats "has a home that owns it"

mutation "95 the type check forks a shell of its own again" "$GATE" \
  's/          gate__start typecheck \\\n            gate__command_branch "the project.s type check" "\$TYPECHECK_CMD"/          gate__start typecheck bash -c "\$TYPECHECK_CMD"/' \
  test/gate.bats "has a home that owns it"

mutation "95 what the project's run command left running is nobody's business" "$PLAYTHROUGH" \
  's/^  proc_sweep "\$pid" "\$subject"\n//m' \
  test/playthrough.bats "came back on its own is swept"

mutation "95 the sweep speaks whether or not it found anything" "$PROC" \
  's/  \[ -n "\$left" \] \|\| return 0\n//m' \
  test/playthrough.bats "deadline stopped is not accused"

# ── [50] a guarded path a project ignores, approved and never committed ──────
#
# The decision this ticket took: the durable commit stages through the same lens
# the tree was judged through. Without it the gate judged the two forced families
# ([24] and [30]), approved them, rolled them back on red — and on green, the one
# outcome where the work is supposed to survive, committed nothing at all.

mutation "50 the durable commit obeys ignore rules the gate did not" "$FAILURES" \
  's/    if ! GIT_INDEX_FILE="\$idx" proc_git add -A --force -- ":\(literal\)\$path" >\/dev\/null 2>&1; then/    if ! GIT_INDEX_FILE="\$idx" proc_git add -A -- ":(literal)\$path" >\/dev\/null 2>\&1; then/' \
  test/failures.bats "a guarded path the project ignores reaches the history"

# Its twin, and they are one decision: an index that cannot take the path the
# commit just took describes that path as deleted. Named against a module test for
# the reason [39] found the hard way — since [13] this index goes with the
# worktree, so no full-loop assertion can see it.
mutation "50 the index is put back without the force the commit used" "$FAILURES" \
  's/    proc_git add -A --force -- ":\(literal\)\$path" >\/dev\/null 2>&1 \|\| true/    proc_git add -A -- ":(literal)\$path" >\/dev\/null 2>\&1 || true/' \
  test/failures.bats "no staged reversal on an ignored guarded path"

# The gap line reads a status *and* a result, and neither answers alone. Drop the
# status and the project's own test suite is accused: `TEST_CMD` runs after the
# tree was judged, so a delivered file it rewrote differs from the judged tree
# while sitting in the commit with newer bytes.
mutation "50 the gap line reads the result without the status" "$FAILURES" \
  's/    failures__in_list "\$path" "\$refused" \|\| continue\n    failures__gap "\$ticket: \$path was approved/    failures__in_list "\$path" "\$changed" || continue\n    failures__gap "\$ticket: \$path was approved/' \
  test/failures.bats "the suite rewrote after the gate is not accused"

# And the other way round: drop the result and a path the session deleted out of a
# tree that was never committed is accused of not being staged, `git add` having
# refused a pathspec that matched nothing on either side.
mutation "50 the gap line reads the status without the result" "$FAILURES" \
  's/  proc_lines "\$\(proc_git -c core.quotePath=false diff-tree -r --name-only "\$newtree" "\$tree" 2>\/dev\/null\)"\n/  proc_lines "\$refused"\n/' \
  test/failures.bats "deleted is not accused of not being staged"

# The other half of the ticket, one module over: the refresh asked "is this path in
# HEAD" alone and read "no" as "the iteration deleted it", so a path the commit
# could not stage was deleted out of the tree a human looks at — `rmdir -p` taking
# the directory with it.
mutation "50 the tree refresh reads a path it never committed as a deletion" "$CONCURRENCY" \
  's/      if \[ -z "\$tip" \] \|\|\n        \[ -z "\$\(cd "\$root" && proc_git ls-tree "\$tip" -- ":\(literal\)\$path" 2>\/dev\/null\)" \]; then\n        continue\n      fi\n//' \
  test/concurrency.bats "never put on the branch"

# Same rule at the other end of the same function: `git reset -- <path>` sets the
# index entry back to HEAD, so walking the whole approved list unstages a human's
# own staged edit at a name this run declined to commit.
mutation "50 the tree refresh unstages what it did not touch" "$CONCURRENCY" \
  's/  proc_lines "\$acted"\n/  proc_lines "\$changed"\n/' \
  test/concurrency.bats "never put on the branch"

# And the value that makes the question answerable at all. Without the tip the
# refresh cannot tell a deletion from a path that was never on the branch, so it
# treats every one of them as the second and the tree stops following the branch.
mutation "50 the fold does not tell the refresh where the branch was" "$CONCURRENCY" \
  's/  \[ "\$rc" = 0 \] && concurrency__refresh "\$changed" "\$tip"/  [ "\$rc" = 0 ] \&\& concurrency__refresh "\$changed"/' \
  test/concurrency.bats "goes out of the tree the run was started in"

# ── [16] the human sink, drained ─────────────────────────────────────────────

# The order the acceptance criteria ask for. Without the impact key the sink is
# drained by number, which is the order a human would have read it in anyway —
# so what is lost is the whole of what this loop adds to `ls issues/`.
mutation "16 the sink is drained by number and not by impact" "$ROUTER" \
  's/sort -t"\$tab" -k1,1nr -k2,2/sort -t"\$tab" -k2,2/' \
  test/human-loop.bats "unblocking impact"

# The decision [26] left open and named this ticket for. A ticket put back
# carrying `Failures: 3` under `RETRY_N=2` is escalated on its *first* attempt,
# with no retry at all, and is in this sink again an hour later — a human fixes a
# ticket and the loop refuses to try it.
mutation "16 a re-injected ticket keeps the retries it already burned" "$ROUTER" \
  's/  tracker_clear_failures "\$id" \|\| return 1\n//' \
  test/human-loop.bats "retry budget back"

# [14]'s refusal. The retro and capability tiers open *requests* on this sink —
# no surface, no criteria — and an empty write-surface puts every path an
# iteration touches out of scope: one session spent, and a request that comes
# back classified as a scoping conflict.
#
# The anchor carries the sentence under it, and it has to: `router_dossier` reads
# the same field into the same variable and asks the same question of it, three
# functions above, so an edit aimed at the test alone lands there instead ([56]
# turned the guard into an `if` block and made the two lines identical).
mutation "16 a ticket with no write-surface goes back on the frontier" "$ROUTER" \
  's/  if \[ -z "\$surface" \]; then\n    printf \x27ralph: %s declares no/  if false; then\n    printf \x27ralph: %s declares no/' \
  test/human-loop.bats "no write-surface is not put back"

# The anti-false-green criterion of [16], in the one form a check can hold. A
# sink that could resolve is a way around the gate that took thirty tickets to
# build.
mutation "16 the sink can resolve what the loop failed to deliver" "$ROUTER" \
  's/  \[ "\$reason" != sign-off \] \|\| return 0/  return 0/' \
  test/human-loop.bats "cannot resolve a ticket the loop failed to deliver"

# One word, three arrivals. Routed on the word alone, a human is sent to read a
# `failed/<id>` branch that was never written and a red gate that never ran —
# the misrouting [26] and [23] each refused to ship in their own half.
mutation "16 a decision is routed without asking whether anything was judged" "$ROUTER" \
  's/      if router_has_branch "\$id"; then/      if true; then/' \
  test/human-loop.bats "routed by the evidence"

mutation "16 a decision on a dead run is not told from a stray ticket" "$ROUTER" \
  's/      if \[ "\$count" -gt 0 \]; then/      if false; then/' \
  test/human-loop.bats "routed by the evidence"

# The defect this ticket's own tests found. A `while read` fed by a heredoc on
# stdin hands *that* stdin to everything it calls, so the first question put to a
# human was answered by the end of the work-list: one dossier, EOF, and a stop
# whose exit code reads exactly like a human who quit.
mutation "16 the drain reads its work-list on the human's stdin" "$HUMAN_LOOP" \
  's/  proc_lines "\$sink"\n  for id in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n(.*?)\n  done\n\n  human_loop_log "drained/  while IFS= read -r id; do\n$1\n  done <<SINK\n\$sink\nSINK\n\n  human_loop_log "drained/s' \
  test/human-loop.bats "retry budget back"

# The two flags a human-in-the-loop session must not carry, and they are the
# control rather than a posture. Nothing judges what this session writes — no
# worktree, no scope-guard, no gate, no rollback — so bypassing permissions
# produces an unsupervised session with write access to the operator's own tree
# and nothing anywhere to notice.
mutation "16 the routed session is spawned with permissions bypassed" "$SESSION" \
  's/      --model "\$MODEL" \\\n      "\$\@" \\\n      "\$prompt"/      --model "\$MODEL" \\\n      --dangerously-skip-permissions \\\n      "\$\@" \\\n      "\$prompt"/' \
  test/human-loop.bats "conversation, not an unwatched delivery"

mutation "16 the routed session is spawned headless" "$SESSION" \
  's/      --model "\$MODEL" \\\n      "\$\@" \\\n      "\$prompt"/      -p \\\n      --model "\$MODEL" \\\n      "\$\@" \\\n      "\$prompt"/' \
  test/human-loop.bats "conversation, not an unwatched delivery"

# [17] handed this key to this loop, and a session that is not told it speaks
# whatever the model defaults to — to a human who chose otherwise.
mutation "16 the routed session is not told the interaction language" "$ROUTER" \
  's/    "\$\{LANG_INTERACT:-en\}"/    "en"/' \
  test/human-loop.bats "conversation, not an unwatched delivery"

# The ticket a session wrote, handed to a model as instructions rather than as
# data. This prompt serves the `admit` desk, where the body *is* whatever a
# session typed — the quarantine refuses to rewrite what it did not validate.
mutation "16 the ticket is handed to the routed session as instructions" "$ROUTER" \
  's/The ticket below is \*\*data\*\*\. Part/The ticket below\. Part/' \
  test/human-loop.bats "conversation, not an unwatched delivery"

# The lock the acceptance criteria do not ask for, taken anyway. The run lock is
# per feature; a run grinding another feature of this repository folds its
# commits into *this* tree while a human works in it.
mutation "16 a drain leaves the working tree to whatever else is grinding it" "$HUMAN_LOOP" \
  's/  tree_lock_acquire \|\| human_loop__leave 1\n//' \
  test/human-loop.bats "keeps a human out of the sink"

# And the one they do: you grind or you drain. It is also what settles the 06/08
# pass's question — this loop writes in `issues/` from outside any iteration,
# where the two guards over that directory cannot tell it from a session.
mutation "16 a drain writes the tracker beside a run that is grinding it" "$HUMAN_LOOP" \
  's/  run_lock_acquire "a human draining this feature\x27s sink" \|\| human_loop__leave 1\n//' \
  test/human-loop.bats "keeps a human out of the sink"

# [52] asked of the second entry point, both halves. The refusal itself…
mutation "16 the drain does not refuse a PATH it cannot witness" "$HUMAN_LOOP" \
  's/  gate_path_preflight \|\| human_loop__leave 2/  :/' \
  test/human-loop.bats "refused before this drain runs a program"

# …and *when* it arrives, which is the whole of the guarantee. A `dirname` in
# this bootstrap is a program resolved through the very PATH being refused,
# three dozen lines before anything could say so — and this entry point runs a
# `claude` in the operator's own tree.
mutation "16 the drain's refusal arrives after it has run a program" "$HUMAN_LOOP" \
  's/RALPH_DIR="\$\(cd "\$_ralph_src" && pwd\)"/RALPH_DIR="\$(cd "\$(dirname "\$\{BASH_SOURCE\[0\]\}")" && pwd)"/' \
  test/human-loop.bats "refused before this drain runs a program"

# [09]: `SCHEDULER` and `WEEKLY_RESUME` belong to the AFK path and to it alone.
# A successor queued while a human works this tree wakes a run under their hands.
mutation "16 the drain arms a successor like a run does" "$HUMAN_LOOP" \
  's/  human_loop_log "draining ready-for-human/  scheduler_arm || true\n  human_loop_log "draining ready-for-human/' \
  test/human-loop.bats "never arms a successor"

# An id is a file name, so a journal read by containment gives a ticket the
# outcomes of every id it is a prefix of — and a human is told a gate said
# something about a ticket it never judged.
mutation "16 the journal is read by containment instead of by id" "$ROUTER" \
  's/\x27\$2 == want\x27/\x27\$0 ~ want\x27/' \
  test/human-loop.bats "neighbouring id"

# [10]: the receipt carries sentences written where the fact is known. A copy in
# the drain is a second author for one claim, drifting the day either moves.
mutation "16 the drain copies the receipt instead of pointing at it" "$ROUTER" \
  's/  if receipt="\$\(tracker_receipt_path "\$id" 2>\/dev\/null\)" && \[ -n "\$receipt" \]; then/  if receipt="\$(tracker_receipt_path "\$id" 2>\/dev\/null)" \&\& [ -n "\$receipt" ]; then\n    cat "\$receipt"/' \
  test/human-loop.bats "never copied"

# A closed ticket still carrying `Escalation:` reads, to the next person who
# greps this tracker, as a ticket still waiting for a human.
mutation "16 a closed ticket still reads as waiting for a human" "$TRACKER" \
  's/Status wontfix Claimed --drop Escalation --drop/Status wontfix Claimed --drop/' \
  test/human-loop.bats "a human closes"

# The 30/08 pass measured this: `weekly-pause` says "this project resumes by
# hand" and "a forged marker stopped this run arming" with one word, and the
# sentence that told them apart went to stdout and died with the run.
mutation "16 weekly-pause is presented as a project that resumes by hand" "$ROUTER" \
  's/  if grep -q \x27weekly-pause\x27 "\$journal" 2>\/dev\/null; then\n/  if false; then\n/' \
  test/human-loop.bats "words a reader gets wrong"

# ── [51] the diff a lens is shown is the file the list named ─────────────────
#
# The last reader of a path list in the pack that handed an entry back to git as a
# pathspec. Aimed at the magic and at nothing else: a pathspec is wildmatched only
# as a fallback, so the named file comes back either way and only the *over-match*
# changes. The test counts diff headers for exactly that reason, and its paired
# witness — the same two files under names no pathspec can misread — has to stay
# green under this edit.
mutation "51 the lens diff is fetched by pattern instead of by path" "$LENSES_LIB" \
  's/ -- ":\(literal\)\$file" 2>\/dev\/null\)/ -- "\$file" 2>\/dev\/null)/' \
  test/lenses.bats "not its neighbour"

# ── [54] the fold replays the path the approved list named ───────────────────
#
# The last of [33]'s readers, and the one that hid because it does not write: it
# asks a question, and the wrong answer is silent. Without the magic a delivered
# `:odd.txt` is asked about as `odd.txt`, `git ls-tree` answers nothing with rc=0,
# and the branch below reads that as a deletion — `--force-remove` takes a green
# delivery back off the branch. Aimed at this call and no other: the two lines
# under it take a *file name* and not a pathspec, and `:(literal)` there would
# break them. The paired witness in the test — the same fold with a name carrying
# glob metacharacters — has to stay green under this edit, because `git ls-tree`
# does not wildmatch at all.
mutation "54 the replay asks about a delivered path as a pattern" "$CONCURRENCY" \
  's/git ls-tree "\$commit\^\{tree\}" -- ":\(literal\)\$path"/git ls-tree "\$commit^{tree}" -- "\$path"/' \
  test/concurrency.bats "replayed, not removed"

# ── [57] the drain asks again whether it still holds its locks ───────────────
#
# `loop.sh` asks these two at the top of every iteration; the drain took both and
# asked once, while being the entry point that opens an unjudged `claude` in the
# operator's own tree. Five entries, because five different things can be taken
# away: either question on its own, the *position* of the asking, the stop, and
# the code that carries the stop back out of one ticket.
#
# The two questions are separate entries and not one, for the reason the code
# asks them separately: an `rm -rf .scratch` takes the run lock and leaves the
# tree lock, so a drain asking one question for both is green against half the
# ways it loses one.

mutation "57 the drain stops asking about the run lock" "$HUMAN_LOOP" \
  's/  if ! run_lock_is_ours; then\n    human_loop_log "the run lock is gone or not ours any more — stopping rather than draining beside another run"\n    return 1\n  fi\n//' \
  test/human-loop.bats "took the run lock away"

mutation "57 the drain stops asking about the working-tree lock" "$HUMAN_LOOP" \
  's/  if ! tree_lock_is_ours; then\n    human_loop_log "the working-tree lock is gone or not ours any more — stopping rather than opening a session in a tree another run may now claim"\n    return 1\n  fi\n//' \
  test/human-loop.bats "took the working-tree lock away"

# The same guard, one ticket coarse instead of one decision: asked when a ticket
# is picked up and not again after a session returns. Both questions survive,
# both messages survive, the exit code survives — and the menu offers `o` again
# to a human whose session just deleted a lock, which is the second unjudged
# `claude` this whole ticket exists to refuse.
mutation "57 the drain asks at the ticket and not after each decision" "$HUMAN_LOOP" \
  's/    human_loop__locks_are_ours \|\| return 4\n\n//; s/^  while :; do\n/  human_loop__locks_are_ours || return 4\n  while :; do\n/m' \
  test/human-loop.bats "took the run lock away"

# It asks, it says so, and it drains on anyway — which is the shape a lost lock
# had before this ticket, minus the silence. Anchored on the `exit` itself, which
# is the only one in this file: [67] put the journal witness between it and the
# tally, and an anchor spanning the two would have to move again next time.
mutation "57 a lock the drain no longer holds is said and not acted on" "$HUMAN_LOOP" \
  's/^  human_loop__leave 4\n\}/}/m' \
  test/human-loop.bats "took the run lock away"

# And the line that carries the refusal out of one ticket into the drain. Without
# it a lost lock falls through to `*)`, is counted as a ticket left where it was,
# and the drain walks on to the next one.
mutation "57 a lost lock is counted as a ticket left behind" "$HUMAN_LOOP" \
  's/      4\) human_loop__stop_lost_lock "\$drained" "\$left" "\$id" ;;\n//' \
  test/human-loop.bats "took the run lock away"

# ── [55] the two refusals decide on the ticket the drain took ────────────────
#
# [16] placed both refusals beside the transition so a second entry point would
# inherit them, and they read two lines of a file the session this loop opens can
# rewrite — no worktree, no scope-guard, no gate, no rollback. Eight entries,
# because eight different things can be taken away: each refusal's reader, each
# refusal's fail-closed half, the *position* of the pin, the desk that decides
# the next prompt, and the sentence that keeps a refused human from reading a
# drain that looks broken.
#
# Every anchor here carries the line under it. `router__field "$id" Escalation`
# appears three times in this file and `Write-surface` twice: an edit aimed at
# the interesting token alone would apply to `router_desk`, report `ok` against a
# test that never lost its guarantee, and hide the one that did.

mutation "55 the sign-off refusal reads the ticket instead of the pin" "$ROUTER" \
  's/  reason="\$\(router__field "\$id" Escalation\)" \|\| reason=\x27\x27\n  \[ "\$reason" != sign-off \]/  reason="\$(tracker_field "\$id" Escalation 2>\/dev\/null)" || reason=\x27\x27\n  [ "\$reason" != sign-off ]/' \
  test/human-loop.bats "sign-off the drain refuses"

mutation "55 the re-injection refusal reads the ticket instead of the pin" "$ROUTER" \
  's/  surface="\$\(router__field "\$id" \x27Write-surface\x27\)" \|\| surface=\x27\x27\n  if \[ -z "\$surface" \]; then\n    printf \x27ralph: %s declares no/  surface="\$(tracker_field "\$id" \x27Write-surface\x27 2>\/dev\/null)" || surface=\x27\x27\n  if [ -z "\$surface" ]; then\n    printf \x27ralph: %s declares no/' \
  test/human-loop.bats "write-surface the re-injection wants"

# The pin, one decision coarse instead of one ticket coarse: taken on every pass
# of the menu instead of once when the ticket is picked up. Both refusals still
# read it, both sentences survive, and the value they read is the one the session
# that just returned wrote — the menu is re-offered the moment it does ([57]).
mutation "55 the pin is refreshed after every session on the ticket" "$HUMAN_LOOP" \
  's/  router_pin "\$id"\n  router_dossier "\$id"\n\n  while :; do\n/  router_dossier "\$id"\n\n  while :; do\n    router_pin "\$id"\n/' \
  test/human-loop.bats "sign-off the drain refuses"

# Fail-closed, which is the half that survives a second entry point: a transition
# on an unpinned ticket falls back to the tracker instead of refusing, and a
# caller that opens a routed session and then signs off is green with nothing
# anywhere to say so.
mutation "55 an unpinned ticket may still be signed off" "$ROUTER" \
  's/  router__is_pinned "\$id" \|\| return 1\n  reason=/  reason=/' \
  test/human-loop.bats "never pinned is refused"

mutation "55 an unpinned ticket may still be re-injected" "$ROUTER" \
  's/  router__is_pinned "\$id" \|\| return 1\n  surface=/  surface=/' \
  test/human-loop.bats "never pinned is refused"

# The desk, read off the file again. It decides the question, the treatment and
# the whole prompt — so a session that rewrites `Escalation:` chooses the desk of
# the next session opened on the same ticket.
mutation "55 the desk is read off the ticket the session may have written" "$ROUTER" \
  's/ reason count\n  reason="\$\(router__field "\$id" Escalation\)"/ reason count\n  reason="\$(tracker_field "\$id" Escalation 2>\/dev\/null)"/' \
  test/human-loop.bats "route the next session"

# And the two halves of what a refused human is told. Without it the drain
# refuses a sign-off "because it is on this sink as `failed-impl`" while the
# ticket open in front of them says `sign-off` — a control doing its job, read as
# a broken drain.
mutation "55 a refused sign-off does not say the ticket moved under it" "$ROUTER" \
  's/  router__say_drift "\$id" Escalation >&2\n//' \
  test/human-loop.bats "sign-off the drain refuses"

mutation "55 a refused re-injection does not say the ticket moved under it" "$ROUTER" \
  's/  router__say_drift "\$id" \x27Write-surface\x27 >&2\n//' \
  test/human-loop.bats "write-surface the re-injection wants"

# And the repair that refuses everything, which is what the two paired witnesses
# in that file are there to catch: a pin that records nothing leaves both
# refusals refusing every ticket there is, and the two tests above — the ones
# about a session writing itself a field — stay green straight through it. These
# two entries are the only ones that name a witness as the test that must fail.
mutation "55 the pin records no escalation, so no sign-off ever passes" "$ROUTER" \
  's/  ROUTER__PINNED_ESCALATION="\$\(router__now "\$id" Escalation\)" \|\| return 0\n/  ROUTER__PINNED_ESCALATION=\x27\x27\n/' \
  test/human-loop.bats "sign-off the drain found"

mutation "55 the pin records no write-surface, so no re-injection ever passes" "$ROUTER" \
  's/  ROUTER__PINNED_SURFACE="\$\(router__now "\$id" \x27Write-surface\x27\)" \|\| return 0\n/  ROUTER__PINNED_SURFACE=\x27\x27\n/' \
  test/human-loop.bats "write-surface the drain found"

# ── [56] a fix nobody committed is a fix no gate will read ───────────────────
#
# The drain printed "a fresh session and the whole gate decide now" over a fix
# sitting uncommitted in the operator's own tree, which since [13] is a place no
# AFK iteration ever looks: the worktree is made at the tip of the branch. Five
# entries — the two halves of what the drain *says*, the refusal, the witness
# that tells the session's doing from the human's, and the exemption that keeps
# the refusal from firing on the drain's own writing.
#
# The last one is why the paired witness ("the same fix, committed") has its own
# entry naming it: a witness that counted this drain's journal and tracker writes
# would refuse every re-injection there is, and every accusing mutation above
# would pass against it.

mutation "56 the drain says nothing about what a session left in the tree" "$HUMAN_LOOP" \
  's/  if left="\$\(router_tree_note "\$id"\)"; then\n    printf \x27%s\\n\x27 "\$left" \| sed \x27s\/\^\/ralph: \/\x27\n  fi\n//' \
  test/human-loop.bats "left in the working tree is named"

# Said after every session instead of only when there is something to say —
# [37]'s rule from the reading side, and the shape that makes the sentence above
# worthless: a drain that always reports a tree it never measured.
mutation "56 the tree note is printed for a session that left nothing" "$ROUTER" \
  's/  now="\$\(router__tree_dirt\)" \|\| now=\x27\x27\n  \[ -n "\$now" \] \|\| return 1\n/  now="$(router__tree_dirt)" || now=\x27\x27\n/' \
  test/human-loop.bats "left the tree as it found it"

# The refusal itself. Without it `r` clears the retry budget and puts the ticket
# on the frontier over a fix the gate cannot see, which is the measured defect:
# three iterations red, budget gone, and the ticket back here as `failed-impl`.
mutation "56 a fix only in the working tree still goes back on the frontier" "$ROUTER" \
  's/  dirt="\$\(router__tree_dirt\)" \|\| dirt=\x27\x27\n  if \[ -n "\$dirt" \]; then\n/  dirt=\x27\x27\n  if false; then\n/' \
  test/human-loop.bats "only in the working tree does not go back"

# The witness, taken when the ticket is taken. Without it every uncommitted path
# reads as the session's doing, and a human is told a conversation wrote the file
# they had been editing before they started the drain.
mutation "56 the pin records no working tree, so every path reads as the session's" "$ROUTER" \
  's/  ROUTER__PINNED_TREE="\$\(router__tree_dirt\)" \|\| ROUTER__PINNED_TREE=\x27\x27\n/  ROUTER__PINNED_TREE=\x27\x27\n/' \
  test/human-loop.bats "apart from what was already there"

# And the exemption. The drain writes `run.log` and the ticket it is about to
# mark, both under the feature's own directory; counting them makes the drain
# refuse itself. Named against the paired witness, because this is the mutation
# that turns the repair into a refusal of everything.
mutation "56 the tree witness counts the drain's own writing" "$ROUTER" \
  's/    if gate_is_bookkeeping "\$path"; then continue; fi\n//' \
  test/human-loop.bats "the same fix, committed"

# The sentence, which is the other half of what this ticket owed: it named a
# guarantee it did not have. Left unnamed, a human reads "the whole gate decides
# now" and has no reason to look at what is committed.
mutation "56 the re-injection promises the gate without naming what it reads" "$HUMAN_LOOP" \
  's/ — a fresh session and the whole gate decide now, on this branch as it is committed, which is all this tree carries"/ — a fresh session and the whole gate decide now"/' \
  test/human-loop.bats "the same fix, committed"

# ── [58] a routed session resolves the ticket next to the one being drained ──
#
# [55] gave both refusals an input the session cannot forge, and both refusals
# guard a **transition**. `**Status:** resolved` written straight into a
# neighbouring ticket file is not one: the ticket left the sink *and* the
# frontier, `human_loop_main` skipped it in silence, and `grep -c` over the whole
# of the drain's output returned zero.
#
# Nine entries, and two of them are the ones that keep the repair from being a
# refusal of everything in the other direction — a guard that put *every* moved
# ticket back would take the human's own ticket out from under them ([55]), and a
# report printed after every session says nothing at all ([37]). Both are named
# against the test that catches exactly that.

mutation "58 the pin records no tracker, so nothing a session moved is put back" "$ROUTER" \
  's/  ROUTER__PINNED_TRACKER="\$\(tracker_state\)" \|\| return 0\n/  ROUTER__PINNED_TRACKER=\x27\x27\n/' \
  test/human-loop.bats "resolve the ticket this drain has not reached yet"

mutation "58 the drain says nothing about what a session wrote in the tracker" "$HUMAN_LOOP" \
  's/  router_protect_tracker "\$id" \|\| true\n//' \
  test/human-loop.bats "resolve the ticket this drain has not reached yet"

# The restore itself, one entry per state it can write. Named and not put back is
# where the measured defect ends for every ticket the drain never reaches, and
# `ready-for-agent` is the other state a false green has to leave: a ticket that
# was on the frontier and reads `resolved` left it with no gate in between.
mutation "58 a ticket a session took out of this sink is named but never put back" "$ROUTER" \
  's/    ready-for-human\)\n      tracker_mark_escalated "\$other" "\$was_esc" \|\| return 2\n      ;;\n//' \
  test/human-loop.bats "resolve the ticket this drain has not reached yet"

mutation "58 a ticket a session took off the frontier is named but never put back" "$ROUTER" \
  's/    ready-for-agent\)\n      tracker_mark_ready "\$other" \|\| return 2\n      ;;\n//' \
  test/human-loop.bats "resolve a ticket waiting on the frontier"

# And the line the restore stops at. Writing a state this drain never took a copy
# of — `mark_resolved` drops `Failures:`, a claim carries an owner — is a second
# author for state nothing observed, which is worse than the silence it replaces.
mutation "58 a state this drain never measured is written back anyway" "$ROUTER" \
  's/    \*\) return 1 ;;\n  esac\n  return 0\n\}/    *) tracker_mark_resolved "\$other" || return 2 ;;\n  esac\n  return 0\n}/' \
  test/human-loop.bats "cannot write faithfully is named"

# The first of the two witnesses. The ticket a human is deciding on is [55]'s
# case and stays theirs: a guard that put it back would undo a correction made
# in the conversation this loop opened, and every accusing entry above would pass
# against it.
mutation "58 the ticket the human is deciding on is put back like any other" "$ROUTER" \
  's/    if \[ "\$other" = "\$id" \]; then\n      # Deliberately not/    if false; then\n      # Deliberately not/' \
  test/human-loop.bats "the ticket a human is deciding on"

# The second. A report printed after every session is a drain announcing a
# measurement it never made — [37]'s rule from the reading side.
mutation "58 the tracker report is printed for a session that moved nothing" "$ROUTER" \
  's/  \[ "\$said" = 0 \] \|\| return 1\n//' \
  test/human-loop.bats "left the tracker alone"

# The skip, which is where the silence was. Every skip taken there is a ticket
# that was in the sink when the work-list was read and is not any more, so it is
# a change made during this drain and not the two-terminal race [16] chose to
# lose quietly.
mutation "58 a ticket that left this sink during the drain is skipped in silence" "$HUMAN_LOOP" \
  's/    if \[ "\$\(tracker_field "\$id" Status 2>\/dev\/null\)" != ready-for-human \]; then\n      human_loop_log[^\n]*\n      router_journal "\$id" tracker-drift skipped\n      changed=\$\(\(changed \+ 1\)\)\n      continue\n    fi\n/    [ "\$(tracker_field "\$id" Status 2>\/dev\/null)" = ready-for-human ] || continue\n/' \
  test/human-loop.bats "deleted is named, and not skipped in silence"

mutation "58 the tickets that left this sink without a decision are not counted" "$HUMAN_LOOP" \
  's/  \[ "\$changed" = 0 \] \|\|\n    human_loop_log "\$changed ticket\(s\) left this sink while this drain was running, without a decision from it"\n//' \
  test/human-loop.bats "deleted is named, and not skipped in silence"

# And what `n` says about a ticket it is walking away from. The one ticket this
# guard leaves as the session wrote it is also the one that can be left carrying
# a state no transition wrote, so "left in the sink" is a sentence that has to be
# earned rather than printed.
mutation "58 next reports the ticket left in the sink whatever it now reads" "$HUMAN_LOOP" \
  's/        if \[ "\$now" = ready-for-human \]; then/        if true; then/' \
  test/human-loop.bats "the ticket a human is deciding on"

# Fail-closed, for [55]'s reason: with no baseline every ticket in the tracker
# reads as one that appeared during the session, so a second entry point that
# forgot the call would get nonsense instead of a missing guard.
mutation "58 a tracker nothing pinned is read as one this drain took" "$ROUTER" \
  's/  if \[ "\$\{ROUTER__PINNED_ID:-\}" != "\$id" \]; then\n    printf \x27ralph: %s: nothing pinned[^\n]*\n      "\$id" >&2\n    return 1\n  fi\n//' \
  test/human-loop.bats "never pinned cannot be told"

# ── [59] a refusal from git, read as a tree ──────────────────────────────────
#
# The refusal `gate_tree_snapshot` documented rested on `set -e`, and all eleven
# of its callers take it through `x="$(…)" || x=""` — a form that suspends errexit
# for the whole call. So the function ran on, `write-tree` handed back the empty
# or amputated tree, and the caller got `rc=0` and a tree where it believed it was
# getting nothing. Each entry below removes one half of the return-code refusal
# that replaced it.

mutation "59 a whole tree git could not read is handed back anyway" "$GATE" \
  's/    rc=0\n    diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --ignore-errors 2>&1 >\/dev\/null\)" \|\| rc=\$\?\n    if \[ "\$rc" != 0 \] \|\| gate__walk_incomplete "\$diag"; then\n/    GIT_INDEX_FILE="\$index" proc_git add -A >\/dev\/null 2>&1 || true\n    if false; then\n/' \
  test/gate.bats "instead of an amputated tree"

# The same edit, against the two run outcomes it produced. Both are consequences
# of one line and neither is visible at the module: the amputated tree makes every
# path the forcing did not cover look deleted by the session.
mutation "59 an amputated tree convicts the session of a deletion" "$GATE" \
  's/    rc=0\n    diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --ignore-errors 2>&1 >\/dev\/null\)" \|\| rc=\$\?\n    if \[ "\$rc" != 0 \] \|\| gate__walk_incomplete "\$diag"; then\n/    GIT_INDEX_FILE="\$index" proc_git add -A >\/dev\/null 2>&1 || true\n    if false; then\n/' \
  test/gate.bats "stops the run instead of accusing the session"

mutation "59 an amputated tree is delivered under a wide surface" "$GATE" \
  's/    rc=0\n    diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --ignore-errors 2>&1 >\/dev\/null\)" \|\| rc=\$\?\n    if \[ "\$rc" != 0 \] \|\| gate__walk_incomplete "\$diag"; then\n/    GIT_INDEX_FILE="\$index" proc_git add -A >\/dev\/null 2>&1 || true\n    if false; then\n/' \
  test/gate.bats "wide write-surface"

# The pathspec branch. Its `if` line is now byte-identical to the forcing loop's,
# so both entries anchor down to the line that names the branch — the header of
# this file has already paid twice for an anchor that matched two places.
mutation "59 a pathspec over something git could not read answers a tree" "$GATE" \
  's/      if \[ "\$rc" = 1 \] \|\| gate__walk_incomplete "\$diag"; then\n        rm -f "\$index"\n        # On stderr/      if false; then\n        rm -f "\$index"\n        # On stderr/' \
  test/gate.bats "refuses what git could not read"

# And what that costs the one caller of that branch: the tracker guard reads the
# empty tree as every ticket deleted — the outage of [49] from the other end.
mutation "59 one unreadable ticket makes the guard restore every ticket" "$GATE" \
  's/      if \[ "\$rc" = 1 \] \|\| gate__walk_incomplete "\$diag"; then\n        rm -f "\$index"\n        # On stderr/      if false; then\n        rm -f "\$index"\n        # On stderr/' \
  test/failures.bats "look deleted"

# And the boundary this ticket got wrong on its first cut, pinned so it cannot
# come back: refusing every non-zero here refuses a tracker that holds nothing,
# which is the true answer for a directory a session has just deleted — and
# without it nothing is restored.
mutation "59 a tracker that holds nothing is refused instead of read" "$GATE" \
  's/      if \[ "\$rc" = 1 \] \|\| gate__walk_incomplete "\$diag"; then\n        rm -f "\$index"\n        # On stderr/      if [ "\$rc" != 0 ] || gate__walk_incomplete "\$diag"; then\n        rm -f "\$index"\n        # On stderr/' \
  test/failures.bats "deletes the whole tracker gets it back"

# The forcing loop, both ways round, anchored on its own `gate__gap` for the
# reason above. Removing the refusal lets a guarded path git cannot read drop out
# of the tree in silence; widening it to every non-zero takes the tolerance with
# it, and a project naming a path it does not have yet loses every snapshot of the
# night.
mutation "59 a guarded path git could not read drops out in silence" "$GATE" \
  's/      if \[ "\$rc" = 1 \] \|\| gate__walk_incomplete "\$diag"; then\n        rm -f "\$index"\n        gate__gap "cannot snapshot the guarded path/      if false; then\n        rm -f "\$index"\n        gate__gap "cannot snapshot the guarded path/' \
  test/gate.bats "an absent one does not"

mutation "59 a guarded path a project has not created refuses the snapshot" "$GATE" \
  's/      if \[ "\$rc" = 1 \] \|\| gate__walk_incomplete "\$diag"; then\n        rm -f "\$index"\n        gate__gap "cannot snapshot the guarded path/      if [ "\$rc" != 0 ] || gate__walk_incomplete "\$diag"; then\n        rm -f "\$index"\n        gate__gap "cannot snapshot the guarded path/' \
  test/gate.bats "guards nothing, and says so"

# The failure git gives no exit code for at all: `rc=0` and a warning, with every
# path under the directory missing from the tree.
mutation "59 a directory git could not open is only a warning" "$GATE" \
  's/^gate__walk_incomplete\(\) \{/gate__walk_incomplete() { return 1;/m' \
  test/gate.bats "though git only warned"

# And the line that made the difference between an outage and a diagnosis: the
# run of [59] had zero occurrences of `unreadable` or `permission` in its whole
# output.
mutation "59 the refusal does not say what git said" "$GATE" \
  's/^gate__git_said\(\) \{/gate__git_said() { return 0;/m' \
  test/gate.bats "instead of an amputated tree"

# And the rule that keeps the refusal reachable at all. `local x="$(f)"` returns
# the status of `local`, so one caller written that way puts the hole back with
# every functional test still green — which is why the check reads the source and
# why it needs a planted violation of its own.
mutation "59 a declaration that swallows a status is not looked for" "$LAYERING" \
  's/^layering_masked_status\(\) \{/layering_masked_status() { return 0;/m' \
  test/layering.bats "has teeth"

# ── [60] the replay takes a human's commit off the branch ────────────────────
#
# The half of [50] that was left in `concurrency__replay`, and the same shape as
# the three entries above it: "absent from the commit" is two answers, and the
# fold read one. Six entries, because six different things can be taken away —
# the second question, the value that makes it answerable, the two return-code
# refusals that keep both questions honest, and the two journal lines that are the
# only place a human learns a path the gate approved is not on the branch.

mutation "60 the replay reads a path its own commit could not stage as a deletion" "$CONCURRENCY" \
  's/    if \[ -z "\$base" \]; then\n      concurrency__log/    if false; then\n      concurrency__log/' \
  test/concurrency.bats "not taken off the branch"

# The same guarantee through the loop, and it is the one that says the replay is
# reached at MAX_PARALLEL=1: the tip moves because a human commits in another
# terminal, which [56] asks them to do.
mutation "60 a human's commit is folded away end to end" "$CONCURRENCY" \
  's/    if \[ -z "\$base" \]; then\n      concurrency__log/    if false; then\n      concurrency__log/' \
  test/concurrency.bats "survives an iteration whose durable commit"

# And the value that makes the second question answerable at all — [50]'s entry
# for the refresh, one function up. Without it the fold refuses every iteration
# that could not stage something, which is safe and still not delivery.
mutation "60 the fold does not tell the replay where its baseline is" "$CONCURRENCY" \
  's/    concurrency__replay "\$ticket" "\$tip" "\$commit" "\$changed" "\$start" \|\| rc=1/    concurrency__replay "\$ticket" "\$tip" "\$commit" "\$changed" || rc=1/' \
  test/concurrency.bats "survives an iteration whose durable commit"

# Both questions asked by their status and not by an empty answer ([59], [34]).
# `git ls-tree` gives nothing with rc=0 for a path a tree does not carry and
# nothing with rc=128 for a tree it cannot read; swallowed, the first refusal
# removes an approved path and the second keeps a deleted one.
mutation "60 a commit the fold cannot read answers that the session deleted" "$CONCURRENCY" \
  's/    if ! line="\$\(cd "\$root" && proc_git ls-tree "\$commit\^\{tree\}" -- ":\(literal\)\$path" 2>\/dev\/null\)"; then\n      rm -f "\$idx"\n      concurrency__log "\$ticket: git would not say whether \$path is in this[^\n]*\n      return 1\n    fi\n/    line="\$(cd "\$root" \&\& proc_git ls-tree "\$commit^{tree}" -- ":(literal)\$path" 2>\/dev\/null)" || line=""\n/' \
  test/concurrency.bats "refuses the branch instead of removing"

mutation "60 a baseline the fold cannot read answers that it never held the path" "$CONCURRENCY" \
  's/    if ! base="\$\(cd "\$root" && proc_git ls-tree "\$start\^\{tree\}" -- ":\(literal\)\$path" 2>\/dev\/null\)"; then\n      rm -f "\$idx"\n      concurrency__log "\$ticket: git would not say whether \$path was on the branch[^\n]*\n      return 1\n    fi\n/    base="\$(cd "\$root" \&\& proc_git ls-tree "\$start^{tree}" -- ":(literal)\$path" 2>\/dev\/null)" || base=""\n/' \
  test/concurrency.bats "refuses the branch instead of removing"

# The two journal lines. A path the gate approved that is not on the branch is
# what a human has to find in the morning log, and the summary line used to name
# a sibling that was not there while announcing a fold that had just removed a
# file — [30] on `core.excludesFile`, [37] on the quarantine.
mutation "60 the path the fold left alone is not named" "$CONCURRENCY" \
  's/      concurrency__log "\$ticket: \$path is not in this iteration[^\n]*\n//' \
  test/concurrency.bats "not taken off the branch"

mutation "60 the fold reports its intention instead of its result" "$CONCURRENCY" \
  's/  concurrency__log "\$ticket: folded onto the branch over a commit that moved the tip[^\n]*/  concurrency__log "\$ticket: folded onto the branch over a sibling\x27s commit"/' \
  test/concurrency.bats "not taken off the branch"

# ── [61] a heredoc that runs its own prose, and the three fields under it ────
#
# One row of `docs/frontiere-de-confiance.md` taken by both ends. The prompt that
# tells a routed session what this drain watches was built by an **unquoted**
# heredoc, so the two field names [58] wrote in backticks were command
# substitutions: two holes in the prompt and `Status:: command not found` at the
# human, on every routed session, with nothing red anywhere — a substitution that
# fails inside a heredoc writes to stderr and hands back an empty string. And what
# that paragraph was describing turned out to be two fields out of four: the
# 01/09 pass measured `Failures:` moving a desk and a retry budget, `Blocked by:`
# taking a ticket off the frontier, and a body arriving verbatim in the next
# prompt.
#
# The first three entries are the prompt: one for the quoting, two for the values
# that now arrive by `printf` rather than by heredoc expansion — a quoted heredoc
# that swallowed one of those would render a prompt that reads perfectly well and
# says nothing about this ticket.

mutation "61 the routed prompt is built by a heredoc that runs its own prose" "$ROUTER" \
  's/  cat <<\x27PROMPT\x27\n- Do not change this ticket\x27s status/  cat <<PROMPT\n- Do not change this ticket\x27s status/' \
  test/human-loop.bats "arrive whole, backticks and all"

mutation "61 the treatment this ticket was routed to is dropped on the way in" "$ROUTER" \
  's/    "\$treatment" "\$question" "\$id"\n/    "" "\$question" "\$id"\n/' \
  test/human-loop.bats "arrive whole, backticks and all"

mutation "61 the dossier is dropped on the way into the prompt" "$ROUTER" \
  's/    "\$body" "\$dossier" "\$rules"\n/    "\$body" "" "\$rules"\n/' \
  test/human-loop.bats "arrive whole, backticks and all"

# And the rule that keeps the *rest* of the pack from doing it again, with its own
# planted violation — the same shape as [59]'s entry above, and for the same
# reason: it is a property of the source that no functional test can see. The
# second entry is the boundary rather than the rule, because a check that reported
# every backtick would flag the two forms that fix it.
mutation "61 a heredoc that runs its prose is not looked for" "$LAYERING" \
  's/        if \(index\(probe, "`"\) > 0\)\n/        if (0)\n/' \
  test/layering.bats "has teeth"

mutation "61 the escape that keeps prose out of the shell is read as the defect" "$LAYERING" \
  's/        gsub\(\/\\\\\.\/, "", probe\)\n//' \
  test/layering.bats "has teeth"

# `Failures:`, both ends of it. The desk reads the field to tell `triage-host`
# from `admit`, and the menu is re-offered after a session — which is [55]'s own
# argument for pinning `Escalation:`, applied to the field [55] left out. Two
# entries and two tests, because an empty pin and a cleared field look identical
# from one direction only.
mutation "61 the desk reads the retry count off the file a session just wrote" "$ROUTER" \
  's/      count="\$\(router__field "\$id" Failures\)" \|\| count=\x27\x27\n/      count="\$(tracker_field "\$id" Failures 2>\/dev\/null)" || count=\x27\x27\n/' \
  test/human-loop.bats "by writing itself a retry count"

mutation "61 the pin has no answer for the retry count, so every read falls back" "$ROUTER" \
  's/    Failures\) printf \x27%s\\n\x27 "\$ROUTER__PINNED_FAILURES" ;;\n//' \
  test/human-loop.bats "by writing itself a retry count"

mutation "61 the pin records no retry count, so clearing it re-desks the ticket" "$ROUTER" \
  's/  ROUTER__PINNED_FAILURES="\$\(router__now "\$id" Failures\)" \|\| return 0\n/  ROUTER__PINNED_FAILURES=\x27\x27\n/' \
  test/human-loop.bats "by clearing its retry count"

# The snapshot, and the three comparisons made against it. None of the three can
# be put back — a retry count has no verb that writes it, a body is what the
# quarantine refuses to rewrite — so each entry here removes a *naming*, which is
# the whole of what this path can offer.
mutation "61 the snapshot records no body, so every ticket reads as rewritten" "$TRACKER_IFACE" \
  's/  __v="\$\(tracker_digest "\$__id"\)" \|\| return 1\n/  __v=\x27\x27\n/' \
  test/human-loop.bats "left the tracker alone"

mutation "61 a tab a session wrote shifts every column of the snapshot" "$TRACKER_IFACE" \
  's/  tracker__flatten "\$5" "\$__v"\n/  printf -v "\$5" \x27%s\x27 "\$__v"\n/' \
  test/human-loop.bats "does not move which ticket"

mutation "61 the id is read from the column it stood in before this ticket" "$ROUTER" \
  's/    other="\$\(printf \x27%s\x27 "\$line" \| cut -f7-\)"\n/    other="\$(printf \x27%s\x27 "\$line" | cut -f3-)"\n/' \
  test/human-loop.bats "resolve the ticket this drain has not reached yet"

mutation "61 a retry count a session wrote on a neighbour is not looked at" "$ROUTER" \
  's/  if \[ "\$now_fail" != "\$was_fail" \]; then\n/  if false; then\n/' \
  test/human-loop.bats "waiting on the frontier is named"

mutation "61 a blocker a session wrote on a neighbour is not looked at" "$ROUTER" \
  's/  if \[ "\$now_block" != "\$was_block" \]; then\n/  if false; then\n/' \
  test/human-loop.bats "a blocker a routed session wrote"

mutation "61 a body a session rewrote is not looked at" "$ROUTER" \
  's/  if \[ "\$now_digest" != "\$was_digest" \]; then\n/  if false; then\n/' \
  test/human-loop.bats "reaches the next prompt"

# And the two witnesses. A report printed after every session is [37]'s rule
# broken from the reading side, and a guard that stopped restoring would pass
# every accusing entry above it while taking [58] out.
mutation "61 the three unrestored fields are reported for a session that moved none" "$ROUTER" \
  's/  return "\$said"\n\}/  return 0\n}/' \
  test/human-loop.bats "left the tracker alone"

mutation "61 nothing is ever put back, whatever a session moved" "$ROUTER" \
  's/    if \[ "\$now_status" = "\$was_status" \] && \[ "\$now_esc" = "\$was_esc" \]; then\n/    if true; then\n/' \
  test/human-loop.bats "resolve the ticket this drain has not reached yet"

# ── [11] the terminal value gate ─────────────────────────────────────────────
#
# The gate that decides whether a run may say a feature is finished. Its
# guarantees split in three, and each third fails differently:
#
#   the trigger    it runs at an empty frontier, before the successful exit, and
#                  only there
#   the verdict    green **and persisted** closes, and nothing else does — a
#                  refusal, a silence and a red are three different sentences and
#                  only one of them accuses anybody
#   the hybrid     an internal hole comes back as a ticket, bounded, deduplicated;
#                  anything else goes to a human
#
# Two of them are edits that would make a run **spin** rather than fail — the
# bound and the deduplication — so both entries below remove the guard in the
# direction that still terminates: the first re-injects one ticket too many, the
# second opens a second ticket for one hole. A mutation that let the loop
# re-inject for ever would leave this script blocked with a planted defect.

mutation "11 the frontier empties and nothing plays the feature through" "$LOOP" \
  's/        playthrough_close \|\| playthrough_rc=\$\?\n/        playthrough_rc=0\n/' \
  test/playthrough.bats "played through before the run reports a night done"

mutation "11 a value gate that did not come back green closes the feature anyway" "$LOOP" \
  's/        playthrough_close \|\| playthrough_rc=\$\?\n/        playthrough_close || playthrough_rc=0\n/' \
  test/playthrough.bats "a contractual hole goes to a human"

mutation "11 a run that ground nothing plays the feature through too" "$LOOP" \
  's/      if \[ "\$iteration" -gt 0 \]; then\n/      if [ 1 = 1 ]; then\n/' \
  test/playthrough.bats "empty from the start closes nothing"

mutation "11 what the value gate decided leaves no line in the journal" "$LOOP" \
  's/            loop_journal_append - playthrough-green 0 0 0\n//' \
  test/loop-happy-path.bats "appends a line to the run journal"

# The user flow it replays, from both ends ([21]'s corollary: a control that reads
# a file the session can write is not a control). The first entry hands it the file
# on disk, the second stops the copy from being taken at all — an empty witness and
# a missing one are the same value read from two different sides, which is [61]'s
# lesson about mutating a pinned field.
mutation "11 the flow replayed is the file on disk, which a session can rewrite" "$PLAYTHROUGH" \
  's/  spec="\$\{RALPH_PLAYTHROUGH_SPEC:-\}"\n/  spec="\$(playthrough__spec_path)"\n/' \
  test/playthrough.bats "not what a session rewrote"

mutation "11 nothing witnesses the user flow before the first session" "$LOOP" \
  's/  if ! playthrough_witness; then\n/  if ! true; then\n/' \
  test/playthrough.bats "played through before the run reports a night done"

mutation "11 the witness is taken and left empty" "$PLAYTHROUGH" \
  's/  cat "\$\(playthrough__spec_path\)" >"\$file" 2>\/dev\/null \|\| :\n//' \
  test/playthrough.bats "played through before the run reports a night done"

# The tree, and the pin that is deliberately dropped for the length of the call.
# Without the second line the gate refuses on every run that ever delivered — the
# pilot still holds a pin whose directory the iteration's own collection removed —
# which is a guarantee that would have looked like a working refusal.
mutation "11 an unreadable repository is read as a feature with nothing wrong" "$PLAYTHROUGH" \
  's/  tree="\$\(gate_tree_snapshot\)" \|\| tree=\x27\x27\n/  tree="ignored"\n/' \
  test/playthrough.bats "cannot see the tree it would conclude on"

mutation "11 the value gate judges through the pin of the iteration that is over" "$PLAYTHROUGH" \
  's/  local RALPH_FRONTIER_PIN=\x27\x27\n//' \
  test/playthrough.bats "played through before the run reports a night done"

# The material half: the project's own commands, and the claim that makes them
# worth persisting.
mutation "11 the feature is judged without ever being run" "$PLAYTHROUGH" \
  's/  playthrough__bounded "\$dir\/run.out" "\$\{GATE_TIMEOUT:-0\}" "\$RUN_CMD" \\\n    "the project.s run command" \|\| runrc=\$\?\n//' \
  test/playthrough.bats "the material half really runs"

mutation "11 a project that never claimed real assets closes features all the same" "$PLAYTHROUGH" \
  's/  \[ "\$\{VISUAL_REAL_ASSETS:-0\}" = 1 \] \|\|\n    PLAYTHROUGH_UNCLOSABLE_KEYS="\$PLAYTHROUGH_UNCLOSABLE_KEYS VISUAL_REAL_ASSETS"\n//' \
  test/playthrough.bats "has not claimed real assets"

# The model half: read-only, and silent means red.
mutation "11 the value gate is spawned with the tools that write" "$PLAYTHROUGH" \
  's/  session_spawn "\$prompt" "\$stream" \$\(lenses_posture\) \|\| true\n/  session_spawn "\$prompt" "\$stream" || true\n/' \
  test/playthrough.bats "cannot write"

mutation "11 a value gate that answered no verdict at all closes the feature" "$PLAYTHROUGH" \
  's/      outcome=\x27nothing was judged: the value gate ended without a verdict line, and a session that judged nothing closes nothing\x27\n      rc=2\n/      outcome=\x27nothing was judged\x27\n      rc=0\n/' \
  test/playthrough.bats "without a verdict closes nothing"

mutation "11 a session the API refused is reported as one that judged and said nothing" "$PLAYTHROUGH" \
  's/  if budget_refused_silence "\$verdict" \\\n    "\$\(session_stream \| budget_stream_posture\)"; then\n/  if false; then\n/' \
  test/playthrough.bats "the API refused"

# And the ordering of that question, which is a guarantee of its own ([43]): the
# in-band signal can say `blocked` for the window *after* the one this session is
# spending, so a gate that answered `pass` looked. Asked the other way round, a
# feature fails to close on a subscription warning about tomorrow — and the two
# entries are a pair, because removing the branch and reversing its precedence
# are two different defects with two different symptoms.
mutation "11 an event about tomorrow outranks the verdict this session gave" "$PLAYTHROUGH" \
  's/if budget_refused_silence "\$verdict"/if budget_refused_silence none/' \
  test/playthrough.bats "while the window was blocked"

# The document, which is the other half of the closing condition.
mutation "11 a green verdict closes the feature with nothing written down" "$PLAYTHROUGH" \
  's/  if ! playthrough__write "\$verdict" "\$outcome" "\$tree" "\$findings" "\$runrc" "\$visrc" \\\n/  if false \&\& ! playthrough__write "\$verdict" "\$outcome" "\$tree" "\$findings" "\$runrc" "\$visrc" \\\n/' \
  test/playthrough.bats "nobody can read tomorrow"

# The hybrid and its two bounds.
mutation "11 the re-injection budget bounds nothing" "$PLAYTHROUGH" \
  's/      if \[ "\$class" = internal \] && \[ "\$injected" -lt "\$max" \] &&\n/      if [ "\$class" = internal ] \&\& [ "\$injected" -le "\$max" ] \&\&\n/' \
  test/playthrough.bats "past its bound"

mutation "11 the wiring tickets already opened are counted by nobody" "$PLAYTHROUGH" \
  's/^playthrough__opened\(\) \{\n/playthrough__opened() {\n  return 0\n/m' \
  test/playthrough.bats "past its bound"

mutation "11 the same hole opens a second ticket instead of asking a human" "$PLAYTHROUGH" \
  's/ \| tracker_open_unique "\$\(playthrough__slug "\$PLAYTHROUGH_SLUG_PREFIX" "\$title"\)" "\$title" \|\| rc=\$\?\n/ | tracker_open_ticket "\$(playthrough__slug "\$PLAYTHROUGH_SLUG_PREFIX" "\$title")" "\$title" || rc=\$?\n/' \
  test/playthrough.bats "the same hole twice"

mutation "11 a wiring ticket may declare the harness's own configuration" "$PLAYTHROUGH" \
  's/    if gate_in_surface "\$sealed" "\$surface"; then return 1; fi\n//' \
  test/playthrough.bats "cover the harness"

mutation "11 a wiring ticket with no write-surface is handed to a session" "$PLAYTHROUGH" \
  's/  \[ -n "\$surface" \] \|\| return 1\n//' \
  test/playthrough.bats "no write-surface is not handed"

# And the layer next door ([10]): by path, never by content.
mutation "11 the receipt says nothing about what the feature does once it runs" "$RECEIPT" \
  's/  if \[ -f "\$\(playthrough_path\)" \]; then\n/  if false; then\n/' \
  test/playthrough.bats "names the playthrough by path"

# ── [65] the bound counts what the pack opened, not what carries the name ────
#
# `PLAYTHROUGH_REINJECT_MAX` bounds a **stop condition**, so every entry here
# removes its guard in the direction that still terminates — the rule [11] wrote
# for its own two, and the reason this family is written last. A count that is too
# high asks a human sooner; a sentence that says the wrong thing says it once; a
# list read from the wrong place is still a list. None of them lets a red
# playthrough re-inject for ever, which would leave this script blocked with a
# planted defect in the working tree.

mutation "65 the bound counts the tracker's names rather than what this run opened" "$PLAYTHROUGH" \
  's/  printf \x27%s\x27 "\$RALPH_PLAYTHROUGH_OPENED"\n/  tracker_ids 2>\/dev\/null\n/' \
  test/playthrough.bats "do not spend its re-injection budget"

# And the list itself, from its two failure modes: never written, and written
# where it is lost. The second is the reason the append sits in `playthrough_close`
# and not in `playthrough__inject`, where it would read better — the caller takes
# the id out of a command substitution, and a subshell's assignment dies with it.
mutation "65 what this run opened is remembered by nobody" "$PLAYTHROUGH" \
  's/          playthrough__note_opened "\$id"\n//' \
  test/playthrough.bats "past its bound"

mutation "65 the id is remembered inside the substitution that opened it" "$PLAYTHROUGH" \
  's/          playthrough__note_opened "\$id"\n/          \$(playthrough__note_opened "\$id")\n/' \
  test/playthrough.bats "past its bound"

# The deduplication, from both ends ([61]'s lesson about a pinned field): a
# predicate that always says "mine" and one that never does are two different
# defects, and each has a test the other one leaves green.
mutation "65 a duplicate under a slug this run never opened is reported as its own" "$PLAYTHROUGH" \
  's/        elif playthrough__opened_slug "/        elif true \|\| playthrough__opened_slug "/' \
  test/playthrough.bats "opened by nobody here"

mutation "65 a duplicate this run opened itself is reported as a stranger" "$PLAYTHROUGH" \
  's/        elif playthrough__opened_slug "/        elif false \&\& playthrough__opened_slug "/' \
  test/playthrough.bats "the same hole twice"

# And the sentence, from both ends too: silent about what it did not count, and
# talkative about an empty list. The second is what keeps the first honest — a
# clause printed unconditionally reads like a finding on every run.
mutation "65 the sentence at the bound names the bound and nothing else" "$PLAYTHROUGH" \
  's/    strangers="\$\(playthrough__names "\$\(playthrough__strangers\)"\)"\n//' \
  test/playthrough.bats "names the wiring tickets this run did not open"

mutation "65 the clause is printed over an empty list" "$PLAYTHROUGH" \
  's/    \[ -z "\$strangers" \] \|\|\n      printf/    printf/' \
  test/playthrough.bats "past its bound"

# ── [79] a tracker that refused is not a tracker that already has it ─────────
#
# The third answer of `open_unique`, and the channel it takes. An opening prints
# an id, a slug already taken prints nothing — both with a zero status, both a
# success — and a refusal has no fourth thing to print, so it leaves on the
# status. Both producers used to end on `return 0`, so it left on nothing: an
# empty stdout reads "one is already waiting", which is the sentence saying a
# human already has this, on a tracker that never answered.
#
# The staging in every test below is `hold_open_guard`: the local backend's
# ticket-open guard held by the test's own pid, which is the only refusal that
# does not stop the run before the value gate is reached.

mutation "79 a refused capability proposal comes back as one already waiting" "$CAPABILITY" \
  's/ \| tracker_open_unique "\$slug" "\$title" \|\| rc=\$\?\n/ | tracker_open_unique "\$slug" "\$title"\n/' \
  test/capability.bats "is not an open it deduplicated"

# The paired witness of the one above, and it is not decoration: both callers of
# this function test the **id** first, so a status that is wrong on every call
# changes nothing a run does — only the assertion that an opening still answers
# zero can see it.
mutation "79 the capability proposal refuses whatever it is given" "$CAPABILITY" \
  's/  local slug="\$1" title="\$2" body rc=0\n/  local slug="\$1" title="\$2" body rc=1\n/' \
  test/capability.bats "is not an open it deduplicated"

mutation "79 the two silences under a proposal are merged back into one" "$CAPABILITY" \
  's/  elif \[ "\$prc" != 0 \]; then\n/  elif false; then\n/' \
  test/capability.bats "is not one already waiting"

mutation "79 a refused wiring ticket comes back as one already there" "$PLAYTHROUGH" \
  's/ \| tracker_open_unique "\$\(playthrough__slug "\$PLAYTHROUGH_SLUG_PREFIX" "\$title"\)" "\$title" \|\| rc=\$\?\n/ | tracker_open_unique "\$(playthrough__slug "\$PLAYTHROUGH_SLUG_PREFIX" "\$title")" "\$title"\n/' \
  test/playthrough.bats "is not read as one already there"

mutation "79 the escalation of the value gate swallows its own refusal" "$PLAYTHROUGH" \
  's/ \| capability_propose "\$\(playthrough__slug "\$PLAYTHROUGH_GAP_PREFIX" "\$title"\)" "\$title" \|\| rc=\$\?\n/ | capability_propose "\$(playthrough__slug "\$PLAYTHROUGH_GAP_PREFIX" "\$title")" "\$title"\n/' \
  test/playthrough.bats "is not read as one already there"

mutation "79 asking a human says so when nobody was asked" "$PLAYTHROUGH" \
  's/  elif \[ "\$rc" != 0 \]; then\n/  elif false; then\n/' \
  test/playthrough.bats "is not read as one already there"

# ── [48] a ticket name that carries a newline ────────────────────────────────
#
# The limit [37] named and left open: one id per line is the convention *and* the
# separator. Both directions of the predicate are written, because a pin is
# vacuous in one of them and red in the other — a scan that refuses everything
# satisfies "no ghost id" just as well as the fix does, which is what the paired
# witnesses are for.

mutation "48 a name carrying a newline is still an id" "$TRACKER" \
  's/^tracker_local__addressable\(\) \{/tracker_local__addressable() { return 0;/m' \
  test/tracker-local.bats "handed out by no scan"

mutation "48 nothing is an id any more" "$TRACKER" \
  's/^tracker_local__addressable\(\) \{/tracker_local__addressable() { return 1;/m' \
  test/tracker-local.bats "one line is a ticket like any other"

mutation "48 the ghost is gone from the quarantine by luck, not by the backend" "$TRACKER" \
  's/^tracker_local__addressable\(\) \{/tracker_local__addressable() { return 0;/m' \
  test/failures.bats "makes no ghost and no false quarantine"

mutation "48 the paired witness would pass on a quarantine that quarantines nothing" "$FAILURES" \
  's/^failures_quarantine_strays\(\) \{/failures_quarantine_strays() { return 0;/m' \
  test/failures.bats "on one line is quarantined for real"

# Re-anchored by [64]: the sentence moved out of the backend and into the
# interface, which is the whole of that ticket. The guarantee is the same one.
mutation "48 the refusal is silent" "$TRACKER_IFACE" \
  's/^tracker_refuse_name\(\) \{/tracker_refuse_name() { return 0;/m' \
  test/tracker-local.bats "handed out by no scan"

mutation "48 the frontier hands the name out as an id" "$TRACKER" \
  's/    if ! tracker_local__addressable "\$id"; then\n      tracker_refuse_name "\$id"\n      continue\n    fi\n    \[ "\$\(tracker_local__field_of_file "\$file" Status\)" = "ready-for-agent" \]/    [ "\$(tracker_local__field_of_file "\$file" Status)" = "ready-for-agent" ]/' \
  test/tracker-local.bats "handed out by no scan"

mutation "48 the id list hands the name out as an id" "$TRACKER" \
  's/  \[ -d "\$dir" \] \|\| return 0\n  for file in "\$dir"\/\*\.md; do\n    \[ -e "\$file" \] \|\| continue\n    id="\$\(basename "\$file"\)"\n    if ! tracker_local__addressable "\$id"; then\n      tracker_refuse_name "\$id"\n      continue\n    fi\n/  [ -d "\$dir" ] || return 0\n  for file in "\$dir"\/*.md; do\n    [ -e "\$file" ] || continue\n    id="\$(basename "\$file")"\n/' \
  test/tracker-local.bats "handed out by no scan"

mutation "48 an id carrying a newline still resolves to its file" "$TRACKER" \
  's/  tracker_local__addressable "\$id" \|\| return 1\n//' \
  test/tracker-local.bats "resolves to nothing, whoever hands it in"

mutation "48 a name nothing can address is still a carrier of its number" "$TRACKER" \
  's/    tracker_local__addressable "\$file" \|\| continue\n    hit="\$file"/    hit="\$file"/' \
  test/tracker-local.bats "ambiguous by a file nothing can address"

mutation "48 a name nothing can address still holds its number back" "$TRACKER" \
  's/    tracker_local__addressable "\$hit" \|\| continue\n    return 0/    return 0/' \
  test/tracker-local.bats "not held back by a file"

mutation "48 a name nothing can address still takes its slug" "$TRACKER" \
  's/    tracker_local__addressable "\$file" \|\| continue\n    base="\$\(basename "\$file" \.md\)"/    base="\$(basename "\$file" .md)"/' \
  test/tracker-local.bats "slug is not taken by a file"

mutation "48 a name nothing can address still counts as a collision" "$TRACKER" \
  's/      tracker_local__addressable "\$hit" \|\| continue\n      carriers=/      carriers=/' \
  test/tracker-local.bats "not move a ticket over a file"

# ── [64] the constat of [48] gets a journal line and a home in the interface ──
#
# [48] refused the name and said so with a `printf ... >&2` inside the scan. Eight
# times on the console of an AFK run, zero times in `run.log`, in the receipt and
# in the playthrough, and thrown away outright by the consumers that read
# `$(tracker_ids 2>/dev/null)`. The report is now a finding of `tracker_preflight`
# — the channel [27] built for a tracker that is wrong about its own ids — and the
# producer's sentence is the fallback for the callers no preflight covers.
#
# Both directions of the memo are written, because "said once" is vacuous in one
# of them: a memo that silences everything satisfies "not repeated" exactly as
# well as the fix does.

mutation "64 the names the backend refused never reach the preflight" "$TRACKER_IFACE" \
  's/  RALPH_TRACKER_REFUSED="\$sink"\n/  RALPH_TRACKER_REFUSED=""\n/' \
  test/loop-happy-path.bats "named at the start, and the run goes on"

mutation "64 the preflight collects the name and says nothing about it" "$TRACKER_IFACE" \
  's/\n      printf [^\n]*unaddressable-name[^\n]*\n/\n/' \
  test/tracker-local.bats "names the file no scan of this tracker can reach"

mutation "64 the paired witness would pass on a preflight that reports every file" "$TRACKER" \
  's/^tracker_local__addressable\(\) \{/tracker_local__addressable() { return 1;/m' \
  test/tracker-local.bats "a name that fits on one line is no finding at all"

mutation "64 a tracker with no reachable ticket returns before it says why" "$TRACKER_IFACE" \
  's/  \[ -n "\$ids" \] \|\| return "\$found"\n/  [ -n "\$ids" ] || return 0\n/' \
  test/tracker-local.bats "only files are unreachable still says why"

mutation "64 the newline in the name is not escaped out of the finding" "$TRACKER_IFACE" \
  's/\n  name="\$\{name[^\n]*\\\\n\}"\n/\n/' \
  test/tracker-local.bats "names the file no scan of this tracker can reach"

mutation "64 the tab in the name is not escaped out of the finding" "$TRACKER_IFACE" \
  's/\n  name="\$\{name[^\n]*\\\\t\}"\n/\n/' \
  test/tracker-local.bats "does not shift the fields of the finding"

mutation "64 nothing remembers what a reader has already been given" "$TRACKER_IFACE" \
  's/  RALPH_TRACKER_SAID="\$RALPH_TRACKER_SAID\$subject\n"\n/  :\n/' \
  test/tracker-local.bats "says nothing more about a name a reader"

mutation "64 one name given to a reader silences every other" "$TRACKER_IFACE" \
  's/\n    \*\$[^\n]*"\$name"[^\n]*\) return 0 ;;\n/\n    *) return 0 ;;\n/' \
  test/tracker-local.bats "does not silence a second one"

mutation "64 the memo keeps the subject of every finding, whatever its kind" "$TRACKER_IFACE" \
  's/  \[ "\$outcome" = unaddressable-name \] \|\| return 0\n//' \
  test/tracker-local.bats "finding of another kind silences nothing"

mutation "64 the run never tells the interface what it put in front of a human" "$LOOP" \
  's/    tracker_finding_said "\$subject" "\$outcome"\n//' \
  test/loop-happy-path.bats "named at the start, and the run goes on"

mutation "64 the drain never tells the interface what it put in front of a human" "$HUMAN_LOOP" \
  's/    tracker_finding_said "\$subject" "\$outcome"\n//' \
  test/human-loop.bats "names the file no scan can reach, once"

mutation "64 the drain does not run the tracker's own preflight" "$HUMAN_LOOP" \
  's/  human_loop__report_tracker_findings\n//' \
  test/human-loop.bats "names the file no scan can reach, once"

# ── [62] the sweep list is held to its criterion ─────────────────────────────
#
# The list named six of the eighteen names the pack `mktemp`s at the top of
# `$TMPDIR` — a criterion in the sentence, a list copied by hand beside it, [31]'s
# shape and [45]'s. What is covered here is therefore not the list: a second copy
# of it in a test would be the same defect one layer up. It is the *derivation* —
# `test/gate.bats` reads the shipped pack's own `mktemp` calls, resolves each one
# through the pack so that a path named by a function is seen too, and puts every
# top-level name to the control.
#
# Both directions, because a list can be wrong on either side: a name taken out of
# it, and a producer added to a lib without one. The two entries aimed at
# `$STATE` add a function nothing calls — a mutation that only has to exist in the
# source for the scan to have to see it.

mutation "62 the sweep list is narrower than what the pack makes" "$GATE" \
  "s/    'ralph-receipt\.\*' \\\\\n//" \
  test/gate.bats "top of TMPDIR is counted"

mutation "62 the sweep list carries a name nothing in the pack makes" "$GATE" \
  "s/    'ralph-slot\.\*' \\\\\n/    'ralph-slot.*' \\\\\n    'ralph-nothing.*' \\\\\n/" \
  test/gate.bats "top of TMPDIR is counted"

mutation "62 a producer is added and no list follows it" "$STATE" \
  's/^state_guard_take\(\) \{/state_probe_workspace() { mktemp -d "\$\{TMPDIR:-\/tmp\}\/ralph-newthing.XXXXXX"; }\nstate_guard_take() {/m' \
  test/gate.bats "top of TMPDIR is counted"

mutation "62 a top-level name is composed outside a mktemp call" "$STATE" \
  's/^state_guard_take\(\) \{/state_probe_workspace() { mkdir -p "\$\{TMPDIR:-\/tmp\}\/ralph-elsewhere.\$\$"; }\nstate_guard_take() {/m' \
  test/gate.bats "only a mktemp call"

mutation "62 the find expression is built from no list at all" "$GATE" \
  's/^gate_tmp_names\(\) \{/gate_tmp_names() { return 0;/m' \
  test/gate.bats "left behind in TMPDIR"

# And the noun. The sentence said "temporary director(ies)" while counting
# `ralph-slot.writes.*`, a `mktemp` without `-d`, and ten of the eighteen
# producers make a file. A count restricted to directories is the reading the old
# sentence described, and the fixture has to notice it.
mutation "62 only directories are counted, as the sentence used to say" "$GATE" \
  's/-maxdepth 1 \\\(/-maxdepth 1 -type d \\(/' \
  test/gate.bats "left behind in TMPDIR"

# ── [69] what a killed run left, named where a human is looking ──────────────
#
# The finding [16] left open. Both lines are *additions* to `human_loop_main`, so
# the first two entries take them back out — and the last two are the pair that
# keeps them from becoming a refusal, which is the half a deleting mutation cannot
# reach. `gate_leftovers` and `concurrency_leftovers` say "there was nothing to
# say" by returning non-zero, and this file runs under `set -e`: the guarantee is
# as much that a quiet morning still drains as that a loud one is named.

mutation "69 a drain says nothing about what earlier runs left outside it" "$HUMAN_LOOP" \
  's/  proc_lines "\$\(gate_leftovers \|\| true\)"\n  for leftovers in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n    \[ -n "\$leftovers" \] \|\| continue\n    human_loop_log "\$leftovers"\n  done\n//' \
  test/human-loop.bats "left outside this repository"

mutation "69 a drain says nothing about the worktrees a run left registered" "$HUMAN_LOOP" \
  's/  if leftovers="\$\(concurrency_leftovers\)"; then human_loop_log "\$leftovers"; fi\n//' \
  test/human-loop.bats "worktrees an earlier run left registered"

# And the two directions of "it counts, it does not judge". A morning with nothing
# left behind is the one the assignment takes down, and a morning with something
# left behind is the one an operator is refused on — two different defects, and
# each is green under the other's witness.
mutation "69 a repository nobody left a worktree in ends the drain" "$HUMAN_LOOP" \
  's/  if leftovers="\$\(concurrency_leftovers\)"; then human_loop_log "\$leftovers"; fi\n/  leftovers="\$(concurrency_leftovers)"\n  human_loop_log "\$leftovers"\n/' \
  test/human-loop.bats "names nothing and refuses nothing"

mutation "69 what a killed run left is a reason to refuse the human who came to look" "$HUMAN_LOOP" \
  's/  local leftovers\n  proc_lines /  local leftovers\n  if gate_leftovers >\/dev\/null 2>&1; then exit 2; fi\n  proc_lines /' \
  test/human-loop.bats "left outside this repository"

# ── [67] one file, read twice, and journalled without a witness ──────────────
#
# Two halves of `run.log`. The first three entries are about what the drain *says*
# of that file: the reserve one of its two readers carried and the other did not,
# and the one conclusion that is an **absence** — a negation a single forged line
# withdrew, on the one end this pack writes down nowhere else.
#
# The last four are about what the drain *writes* there. Two of them delete the
# witness, and two are the pair that keeps it from becoming a drain that accuses
# itself: a witness written from a subshell and a witness measured from the top of
# the file are both green under the accusing test and both wrong.

mutation "67 the four run-level words arrive without their reserve" "$ROUTER" \
  's/^router__run_notes_caveat\(\) \{/router__run_notes_caveat() { return 0;/m' \
  test/human-loop.bats "reserve the ticket"

mutation "67 one forged line withdraws the end nothing else writes down" "$ROUTER" \
  's/    if \[ -z "\$after" \]; then\n/    if [ -n "\$after" ]; then :; elif [ -z "\$after" ]; then\n/' \
  test/human-loop.bats "nowhere else"

# And the other direction, because a drain that printed the withdrawal sentence
# whatever the file held would pass the entry above while having lost the finding.
mutation "67 the withdrawal is said over a file that withdrew nothing" "$ROUTER" \
  's/    if \[ -z "\$after" \]; then\n/    if [ -n "\$after" ] \&\& [ -z "\$after" ]; then\n/' \
  test/human-loop.bats "killed while draining"

mutation "67 a journal rewritten under the drain is never noticed" "$ROUTER" \
  's/^router_journal_verify\(\) \{/router_journal_verify() { return 0;/m' \
  test/human-loop.bats "rewritten under the drain"

mutation "67 the drain keeps no copy of what it journalled" "$ROUTER" \
  's/  ROUTER__JOURNAL_WITNESS="\$ROUTER__JOURNAL_WITNESS\$line\n"\n//' \
  test/human-loop.bats "rewritten under the drain"

mutation "67 the drain never asks whether its own lines survived" "$HUMAN_LOOP" \
  's/  router_journal_verify \|\| true\n\n  if ! sink="\$\(router_sink\)" \|\| \[ -z "\$sink" \]; then\n/  if ! sink="\$(router_sink)" \|\| [ -z "\$sink" ]; then\n/' \
  test/human-loop.bats "rewritten under the drain"

mutation "67 the drain's own lines are counted in a subshell" "$HUMAN_LOOP" \
  's/  router_protect_tracker "\$id" \|\| true\n/  if moved="\$(router_protect_tracker "\$id")"; then printf \x27%s\\n\x27 "\$moved"; fi\n/' \
  test/human-loop.bats "does not accuse itself"

mutation "67 the drain's block is measured from the top of the file" "$HUMAN_LOOP" \
  's/  router_journal_base\n\n  human_loop_preflight \|\| human_loop__leave 2\n/  human_loop_preflight || human_loop__leave 2\n/' \
  test/human-loop.bats "does not accuse itself"

# ── [66] the ref that chooses the desk ───────────────────────────────────────
#
# The evidence `router_desk` reads that is not a field. Two entries take the pin
# away — one at the moment it is taken, one at the moment it is read — and the
# next four are the three arms of the note plus the sentence the acceptance
# criterion is about: a ref a session erased has to be reported as evidence lost,
# not as a path that moved.
#
# Then the three that a deleting mutation cannot reach. The paired witness puts
# the naming *in* where nothing moved; one entry narrows the note back to the
# drained ticket's own ref, which is green under every other entry here and loses
# the neighbour; and one puts the call back inside a command substitution, where
# it journals into `run.log` and not into the drain's witness — [67]'s trap, on
# the function added after it.
#
# The last one is [59] on this producer: a `git` that would not answer, read as an
# empty namespace, is every pinned ref reported as deleted.

mutation "66 the drain pins no forensic ref" "$ROUTER" \
  's/  ROUTER__PINNED_REFS="\$\(forensic_failed_refs\)" \|\| ROUTER__PINNED_REFS=\x27\x27\n//' \
  test/human-loop.bats "erased a forensic branch"

mutation "66 the desk is chosen on the refs as they stand now" "$ROUTER" \
  's/  if \[ -n "\$\{ROUTER__PINNED_ID:-\}" \] && \[ "\$ROUTER__PINNED_ID" = "\$id" \]; then\n    router__pinned_ref "\$id" >\/dev\/null \|\| return 1\n    return 0\n  fi\n//' \
  test/human-loop.bats "writing itself a forensic branch"

mutation "66 a ref a routed session wrote is not named" "$ROUTER" \
  's/    if printf \x27%s\\n\x27 "\$ROUTER__PINNED_REFS" \|\n      router__ref_target "\$ref" >\/dev\/null; then\n      continue\n    fi\n/    continue\n/' \
  test/human-loop.bats "writing itself a forensic branch"

mutation "66 a ref that is gone is not noticed" "$ROUTER" \
  's/    if \[ -z "\$current" \]; then\n/    if [ -n "\$current" ] \&\& [ -z "\$current" ]; then\n/' \
  test/human-loop.bats "erased a forensic branch"

# And the sentence itself, because naming the deletion is not the guarantee: a
# pin cannot give a forensic tree back, so what it buys is saying that the proof
# is gone rather than that something moved.
mutation "66 evidence destroyed is reported as a ref that moved" "$ROUTER" \
  's/The evidence is lost, not moved/The ref is where it was/' \
  test/human-loop.bats "erased a forensic branch"

mutation "66 a ref pointed somewhere else is not named" "$ROUTER" \
  's/    elif \[ "\$current" != "\$was" \]; then\n/    elif [ "\$current" != "\$was" ] \&\& [ -z "\$current" ]; then\n/' \
  test/human-loop.bats "pointed somewhere else"

# The paired witness: a note that fired whatever the namespace held would pass
# every entry above while being a line printed after every session.
mutation "66 a session that touched no ref is told it wrote one" "$ROUTER" \
  's/    if printf \x27%s\\n\x27 "\$ROUTER__PINNED_REFS" \|\n      router__ref_target "\$ref" >\/dev\/null; then\n      continue\n    fi\n//' \
  test/human-loop.bats "left the forensic refs alone"

mutation "66 only the drained ticket's own ref is looked at" "$ROUTER" \
  's/    who="\$\{ref#refs\/heads\/failed\/\}"\n    if printf/    who="\$\{ref#refs\/heads\/failed\/\}"\n    [ "\$who" = "\$id" ] \|\| continue\n    if printf/' \
  test/human-loop.bats "wrote on a neighbour"

mutation "66 the ref note is taken in a subshell" "$HUMAN_LOOP" \
  's/  router_branch_note "\$id" \|\| true\n/  if refs="\$(router_branch_note "\$id")"; then printf \x27%s\\n\x27 "\$refs"; fi\n/' \
  test/human-loop.bats "writing itself a forensic branch"

mutation "66 a git that would not answer is an empty namespace" "$ROUTER" \
  's/  if ! now="\$\(forensic_failed_refs\)"; then\n/  if now="\$(forensic_failed_refs)" \&\& false; then\n/' \
  test/human-loop.bats "namespace a session emptied"

# ── [68] the user flow the next run's value gate replays ─────────────────────
#
# The fourth object of the same pin, and the only one whose damage lands one
# entry point away: `spec.md` is what the terminal value gate replays, the pilot
# copies it before its first session ([11]), and the interval a routed session
# lives in is exactly the one that copy does not cover.
#
# Two entries take the pin away — one where it is taken, one where the empty pin
# is read — and three are the arms of the note. Then the ones a deleting mutation
# cannot reach: the paired witness, which puts the naming *in* where nothing
# moved; the sentence the acceptance criterion is about, because naming a rewrite
# is not the guarantee — what it buys is a human now and no protection for the
# next run, and that has to be said; and the call put back inside a command
# substitution, where it journals into `run.log` and not into the drain's own
# witness ([67]'s trap, on the function added after it).
#
# The last two are [59] on this producer, at both ends: a `spec.md` that is there
# and unreadable, read as an absence, is a spec reported as deleted — and the
# sentence for that tells a human this feature can no longer be closed.

mutation "68 the drain pins no user flow" "$ROUTER" \
  's/  ROUTER__PINNED_SPEC="\$\(router__spec_digest\)" \|\| ROUTER__PINNED_SPEC=\x27\x27\n//' \
  test/human-loop.bats "rewrote the user flow"

mutation "68 a rewritten user flow is not named" "$HUMAN_LOOP" \
  's/  router_spec_note "\$id" \|\| true\n//' \
  test/human-loop.bats "rewrote the user flow"

mutation "68 the flow note is taken in a subshell" "$HUMAN_LOOP" \
  's/  router_spec_note "\$id" \|\| true\n/  if spec="\$(router_spec_note "\$id")"; then printf \x27%s\\n\x27 "\$spec"; fi\n/' \
  test/human-loop.bats "rewrote the user flow"

# Naming the rewrite is not the guarantee: the pin is per ticket and the note is
# at session return, so what it buys is the human sitting at the sink and not the
# run after them. Said in the sentence, or supposed.
mutation "68 what the naming does not buy is left to be discovered" "$ROUTER" \
  's/What this line buys is you, now: the write survives this drain, the next drain takes it as its own baseline and says nothing, and the run after that replays it./Nothing else is left to say about it./' \
  test/human-loop.bats "rewrote the user flow"

mutation "68 a deleted user flow is reported as a rewritten one" "$ROUTER" \
  's/    \*:missing\)\n/    *:nothing)\n/' \
  test/human-loop.bats "deleted is named as a feature that cannot close"

mutation "68 a user flow that appeared is reported as a rewritten one" "$ROUTER" \
  's/    missing:\*\)\n/    nothing:*)\n/' \
  test/human-loop.bats "written while the drain was on a ticket"

# The paired witness: a note that fired whatever the file held would pass every
# entry above while being a line printed after every session ([37]).
mutation "68 a session that touched no user flow is told it rewrote one" "$ROUTER" \
  's/  \[ "\$now" != "\$ROUTER__PINNED_SPEC" \] \|\| return 1\n//' \
  test/human-loop.bats "left the user flow alone"

mutation "68 a user flow that could not be read after the session is read as an empty one" "$ROUTER" \
  's/  if ! now="\$\(router__spec_digest\)"; then\n/  if now="\$(router__spec_digest)" \&\& false; then\n/' \
  test/human-loop.bats "could not be read is not one a session deleted"

mutation "68 a file that is there and unreadable is read as a file that is not there" "$ROUTER" \
  's/  \[ -n "\$digest" \] \|\| return 1\n//' \
  test/human-loop.bats "could not be read is not one a session deleted"

mutation "68 a pin that read nothing is a baseline all the same" "$ROUTER" \
  's/  if \[ -z "\$\{ROUTER__PINNED_SPEC:-\}" \]; then\n/  if [ -n "\$\{ROUTER__PINNED_SPEC:-\}" ] \&\& [ -z "\$\{ROUTER__PINNED_SPEC:-\}" ]; then\n/' \
  test/human-loop.bats "pin could not read is not a baseline"

mutation "68 the user flow of a ticket nothing pinned is read as one this drain took" "$ROUTER" \
  's/  if \[ "\$\{ROUTER__PINNED_ID:-\}" != "\$id" \]; then\n    printf \x27ralph: %s: nothing pinned the user flow[^\n]*\n      "\$id" >&2\n    return 1\n  fi\n//' \
  test/human-loop.bats "user flow of a ticket this drain never pinned"

# ── [71] what an adapter refuses, and how ────────────────────────────────────
#
# The drain writes a neighbour's ticket with a value read off that ticket, so
# whatever the backend does about a value it will not take, the drain wears. It
# used to end it: `${2:?…}` is a shell exit, the sink's ordinary ticket carries no
# `Escalation:` at all, and since [67] there is no subshell between the drain and
# this operation. Measured: dead mid-sink, exit `0`, a ticket `resolved` no gate
# read, `run.log` empty.
#
# Three halves, three families of entry. The adapter's answer to an empty reason
# and to a missing one. What `router__put_back` does with a refusal, plus the
# paired witness that the reason a neighbour *did* carry still comes back with it.
# And the exit code, which is the half that survives a backend nothing in this
# repository can read — with its own paired witness, because a guard that fired on
# an honest drain would pass every entry below while turning every emptied sink
# into a fault.

mutation "71 an escalation the adapter will not take ends its caller" "$TRACKER" \
  's/  \[ "\$#" -ge 2 \] \|\| return 2\n/  local _reason="\$\{2:?tracker: an escalation needs a reason\}"\n/' \
  test/tracker-local.bats "without a reason"

mutation "71 an empty reason is refused instead of written" "$TRACKER" \
  's/  \[ "\$#" -ge 2 \] \|\| return 2\n/  [ -n "\$\{2:-\}" ] \|\| return 2\n/' \
  test/tracker-local.bats "empty escalation reason"

mutation "71 a neighbour with no escalation comes back carrying an empty one" "$TRACKER" \
  's/Status ready-for-human Escalation --drop Claimed --drop/Status ready-for-human Escalation "\$reason" Claimed --drop/' \
  test/human-loop.bats "without an escalation is put back"

mutation "71 the drain wears an adapter refusal as a restore" "$ROUTER" \
  's/      tracker_mark_escalated "\$other" "\$was_esc" \|\| return 2\n/      tracker_mark_escalated "\$other" "\$was_esc" \|\| true\n/' \
  test/human-loop.bats "refuses to put a neighbour back"

# The paired witness of the two above: an adapter call that dropped the reason
# whatever the ticket carried would pass both of them while emptying the field of
# every neighbour this drain ever puts back.
mutation "71 the reason a neighbour carried is dropped when it is put back" "$ROUTER" \
  's/      tracker_mark_escalated "\$other" "\$was_esc" \|\| return 2\n/      tracker_mark_escalated "\$other" "" \|\| return 2\n/' \
  test/human-loop.bats "has not reached yet"

# The locks install an EXIT trap of their own, so the guard has to be put back
# where they are taken — that is the line, and taking it out is how the defect
# comes back with the locks held.
mutation "71 the locks take the drain's exit guard away with them" "$HUMAN_LOOP" \
  's/  trap \x27human_loop__leave 143\x27 TERM\n  trap human_loop__on_exit EXIT\n/  trap \x27human_loop__leave 143\x27 TERM\n/' \
  test/human-loop.bats "ended in the middle"

mutation "71 the guard is armed only once the locks are taken" "$HUMAN_LOOP" \
  's/\ntrap human_loop__on_exit EXIT\n/\n/' \
  test/human-loop.bats "ended before it took its locks"

# The paired witness: a guard that never saw its own end would call every emptied
# sink a drain that stopped in the middle. Since [99] the end is marked by
# `human_loop__leave`, so the zero that leaves bare is the mutation.
mutation "71 a drain that reached its own end is called one that ended in the middle" "$HUMAN_LOOP" \
  's/    human_loop__leave 0\n/    exit 0\n/' \
  test/human-loop.bats "sign-off is the one escalation"

# And the other end of the same witness: every exit this loop decided on passes
# through untouched — since [99], because it was marked, and not because it was
# not a zero.
mutation "71 the guard rewrites every exit and not only a zero" "$HUMAN_LOOP" \
  's/  \[ "\$\{HUMAN_LOOP__DECIDED:-0\}" != 1 \] \|\| exit "\$rc"\n//' \
  test/human-loop.bats "drained to the end"

# ── [72] what a preamble may write before it holds the locks ─────────────────
#
# Two entry points, one `run.log`, and each carrying a witness that says it is the
# only writer between its base and its check ([10], [67]). The 07/09/2026 pass
# measured the preflight journalling the tracker's findings ([27], [64]) three
# lines before either lock is asked for: the entry point that is refused writes in
# the journal of the one that is not, in both directions, and is accused of it.
#
# Each direction is mutated from the *other* file — the line a run must not see is
# one the drain writes — and the two deleting entries beside them are the paired
# witness a moved call needs: a pack that journalled the findings nowhere at all
# would pass the first two while losing what [27] and [64] built.

mutation "72 the drain journals what it found before it holds the locks" "$HUMAN_LOOP" \
  's/    human_loop_log "\$message"\n/    human_loop_log "\$message"\n    router_journal "\$subject" "\$outcome" drain\n/' \
  test/loop-happy-path.bats "leaves this run's journal alone"

mutation "72 the run journals what it found before it holds the locks" "$LOOP" \
  's/    loop_log "\$message"\n/    loop_log "\$message"\n    loop_journal_append "\$subject" "\$outcome" 0 0 0\n/' \
  test/human-loop.bats "leaves this drain's journal alone"

mutation "72 the run never journals what the tracker preflight found" "$LOOP" \
  's/  loop__journal_tracker_findings\n//' \
  test/loop-happy-path.bats "duplicate number is named at the start"

mutation "72 the drain never journals what the tracker preflight found" "$HUMAN_LOOP" \
  's/  human_loop__journal_tracker_findings\n//' \
  test/human-loop.bats "names the file no scan can reach"

# And the guard on the AFK exit code, which is the symmetry [71] left open and this
# ticket had to settle: `loop.sh` prints `0` for "the frontier was drained", and any
# operation below it that ended this shell used to print it too.

mutation "72 the locks take the run's exit guard away with them" "$LOOP" \
  's/  trap loop__on_exit EXIT\n//' \
  test/loop-happy-path.bats "ended in the middle"

mutation "72 the run's guard is armed only once the locks are taken" "$LOOP" \
  's/\ntrap loop__on_exit EXIT\n/\n/' \
  test/loop-happy-path.bats "ended before it took its locks"

# The paired witness: a guard that never saw its own end would call every drained
# frontier a run that stopped in the middle. Since [99] the end is marked by
# `loop__leave`, so the zero that leaves bare is the mutation.
mutation "72 a run that reached its own end is called one that ended in the middle" "$LOOP" \
  's/      loop__leave 0\n/      exit 0\n/' \
  test/loop-happy-path.bats "grinds the whole frontier"

# And the other end of it: every exit this run decided on passes through untouched
# — since [99], because it was marked, and not because it was not a zero. Aimed at
# the `5`, and that is not interchangeable with the `1` of a lock: `run_lock_acquire`
# fails with the *locks'* own EXIT trap installed over this guard, so a run refused
# there never reaches it at all. The empty frontier is the shortest path that exits
# non-zero with the guard back in place.
mutation "72 the run's guard rewrites every exit and not only a zero" "$LOOP" \
  's/  \[ "\$\{LOOP__DECIDED:-0\}" != 1 \] \|\| exit "\$rc"\n//' \
  test/loop-happy-path.bats "empty from the start is not reported as work done"

# ── [99] a number the entry point did not choose ─────────────────────────────
#
# The guard of [71] and [72] touched a `0` alone, and a shell ended under `errexit`
# leaves with the status of the command that failed — `1`, for nearly anything,
# which both entry points spell "could not start: somebody holds the lock". Since
# [99] the discriminant is the mark `loop__leave` and `human_loop__leave` set
# before they exit, and every entry below takes away one half of that: the
# conversion of a non-zero, a mark on an exit the loop did decide, the census
# that holds the rest, the two handlers the drain chooses a number in, the
# release on the path nobody decided, and the status the conversion would
# otherwise lose.

# The conversion itself: the guard as it was, a non-zero passed on whoever chose it.
mutation "99 a run that died under errexit leaves with the status it died with" "$LOOP" \
  's/  \[ "\$\{LOOP__DECIDED:-0\}" != 1 \] \|\| exit "\$rc"\n/  [ "\${LOOP__DECIDED:-0}" != 1 ] \&\& [ "\$rc" = 0 ] || exit "\$rc"\n/' \
  test/loop-happy-path.bats "with a failing status does not report a refused start"

mutation "99 a drain that died under errexit leaves with the status it died with" "$HUMAN_LOOP" \
  's/  \[ "\$\{HUMAN_LOOP__DECIDED:-0\}" != 1 \] \|\| exit "\$rc"\n/  [ "\${HUMAN_LOOP__DECIDED:-0}" != 1 ] \&\& [ "\$rc" = 0 ] || exit "\$rc"\n/' \
  test/human-loop.bats "with a failing status does not report a refused start"

# The paired witnesses, and the case that tells a repair from a renaming: a `1`
# the loop really decided stays a `1`. The working-tree lock is the refusal that
# reaches the guard — it installs nothing when it refuses — so its exit is the one
# whose mark is load-bearing.
mutation "99 the run's working-tree refusal is not marked as decided" "$LOOP" \
  's/  tree_lock_acquire \|\| loop__leave 1\n/  tree_lock_acquire || exit 1\n/' \
  test/state.bats "refuses the second run anyway"

mutation "99 the drain's working-tree refusal is not marked as decided" "$HUMAN_LOOP" \
  's/  tree_lock_acquire \|\| human_loop__leave 1\n/  tree_lock_acquire || exit 1\n/' \
  test/human-loop.bats "a run grinding this working tree keeps a human out of the sink"

# The census, on the one exit of each file no behaviour test can see: a run lock
# refused leaves through the handler the working-tree lock installed, which
# converts nothing, so a bare `exit 1` there is green everywhere but here.
mutation "99 the run's run-lock refusal leaves bare" "$LOOP" \
  's/  run_lock_acquire \|\| loop__leave 1\n/  run_lock_acquire || exit 1\n/' \
  test/gate.bats "every exit an entry point decides on"

mutation "99 the drain's run-lock refusal leaves bare" "$HUMAN_LOOP" \
  's/ \|\| human_loop__leave 1\n  human_loop__arm_signals\n/ || exit 1\n  human_loop__arm_signals\n/' \
  test/gate.bats "every exit an entry point decides on"

# The two numbers the drain chooses in a handler and in no line of its main
# function. A handler that leaves bare turns a stop somebody asked for into a
# drain ended under its operator.
mutation "99 the drain's TERM handler leaves bare" "$HUMAN_LOOP" \
  's/  trap \x27human_loop__leave 143\x27 TERM\n/  trap \x27state_locks_release; exit 143\x27 TERM\n/' \
  test/human-loop.bats "a TERM to a drain holding its locks"

mutation "99 the drain's INT handler leaves bare" "$HUMAN_LOOP" \
  's/  trap \x27human_loop__leave 130\x27 INT\n/  trap \x27state_locks_release; exit 130\x27 INT\n/' \
  test/human-loop.bats "an INT to a drain holding its locks"

# And the half of the census that reads them, which the lexer cannot: a handler is
# a string.
mutation "99 the census reads no handler string" "$HUMAN_LOOP" \
  's/  trap \x27human_loop__leave 130\x27 INT\n/  trap \x27state_locks_release; exit 130\x27 INT\n/' \
  test/gate.bats "every exit an entry point decides on"

# The mark itself, in the one function that sets it: without it every exit the run
# decided on is a 7.
mutation "99 an exit the run decided on is not marked" "$LOOP" \
  's/  LOOP__DECIDED=1\n  exit "\$1"\n/  exit "\$1"\n/' \
  test/loop-happy-path.bats "empty from the start is not reported as work done"

mutation "99 an exit the drain decided on is not marked" "$HUMAN_LOOP" \
  's/  HUMAN_LOOP__DECIDED=1\n  exit "\$1"\n/  exit "\$1"\n/' \
  test/human-loop.bats "drained to the end"

# The release, on the path nobody decided as on every other: the locks' own handler
# is the one this guard replaced, so it is the only thing that lets them go.
mutation "99 the run's guard releases nothing on its way out" "$LOOP" \
  's/  local rc=\$\?\n  state_locks_release\n  \[ "\$\{LOOP__DECIDED/  local rc=\$?\n  [ "\${LOOP__DECIDED/' \
  test/loop-happy-path.bats "with a failing status does not report a refused start"

mutation "99 the drain's guard releases nothing on its way out" "$HUMAN_LOOP" \
  's/  local rc=\$\?\n  state_locks_release\n  \[ -z "\$HUMAN_LOOP__STATE" \]/  local rc=\$?\n  [ -z "\$HUMAN_LOOP__STATE" ]/' \
  test/human-loop.bats "with a failing status does not report a refused start"

# And the number the conversion replaces, which nothing else keeps.
mutation "99 the status a run was ending with is not said" "$LOOP" \
  's/ended this shell \(status %s\)\. The frontier/ended this shell. The frontier/' \
  test/loop-happy-path.bats "with a failing status does not report a refused start"

mutation "99 the status a drain was ending with is not said" "$HUMAN_LOOP" \
  's/ended this shell \(status %s\)\. What was still/ended this shell. What was still/' \
  test/human-loop.bats "with a failing status does not report a refused start"

# ── [70] the record a human is sent to read ──────────────────────────────────

# The run's baseline of the three zones it writes outside every tree it judges.
# Without it there is nothing to compare a forgery against, and the witness is
# silent on exactly the run that produced one.
mutation "70 the run takes no baseline of the record a human reads" "$LOOP" \
  's#  if ! forensic_witness "\$RALPH_FRONTIER_COMMON"; then#  if false; then#' \
  test/forensic.bats "writes a forensic ref is named"

# The refs zone, out of the manifest the witness and the comparison are both
# built from. `refs/heads/failed/*` is a path in no working tree, so nothing else
# in this pack would ever notice.
mutation "70 the forensic refs are not in the manifest" "$FORENSIC" \
  's#    printf \x27ref\\t%s\\t%s\\n\x27 "\$\{line#\*"\$tab"\}" "\$\{line%%"\$tab"\*\}"\n##' \
  test/forensic.bats "writes a forensic ref is named"

# The receipts zone, likewise: they are in the **main** tree, which is not the
# worktree the scope-guard compares.
mutation "70 the audit receipts are not in the manifest" "$FORENSIC" \
  's#      printf \x27receipt\\t%s\\t%s\\n\x27 "\$file" "\$\(forensic__digest "\$file"\)"\n##' \
  test/forensic.bats "forges an audit receipt"

# And the third object of the same family, the one no probe measured and the
# criterion names. Removing it is the correction that would have been narrower
# than its own sentence ([31], [45]).
mutation "70 the playthrough is not in the manifest" "$FORENSIC" \
  's#    printf \x27playthrough\\t%s\\t%s\\n\x27 "\$file" "\$\(forensic__digest "\$file"\)"#    :#' \
  test/forensic.bats "playthrough is watched because the criterion"

# Both channels at once: `receipt_gap` is called inside the drift, so removing the
# call leaves the journal and the receipt equally silent.
mutation "70 the drift reaches no document at all" "$LOOP" \
  's#\$\(forensic_drift "\$\{RALPH_FRONTIER_COMMON:-\}"\)##' \
  test/forensic.bats "writes a forensic ref is named"

# [15]'"'"'s lesson taken rather than repeated: `run.log` is the only durable document
# on the iteration a run stops on, and a line reading `receipt forensic-drift`
# sends a human looking without saying which one.
mutation "70 the journal names the kind and not the object" "$FORENSIC" \
  's#    printf \x27%s\\t%s\\t%s\\n\x27 "\$key" forensic-drift "\$clause"#    printf \x27%s\\t%s\\t%s\\n\x27 "\$kind" forensic-drift "\$clause"#' \
  test/forensic.bats "writes a forensic ref is named"

# The register, without which the loop reports its own writing as drift — on every
# red night there is, which is the same as reporting none.
mutation "70 the ref this policy is about to write is never registered" "$LOOP" \
  's#      forensic_expect "\$\{RALPH_FRONTIER_COMMON:-\}" ref "\$ticket"\n##' \
  test/forensic.bats "real forensic ref and a real receipt says nothing"

# Aimed at the two-ticket witness and not at the one-ticket one, which is what
# `test/mutate.sh` caught: a single ticket writes its receipt on the **last**
# iteration there is, so nothing ever compares after that write and this entry
# stayed green with the register gone.
mutation "70 the receipt this iteration is about to write is never registered" "$LOOP" \
  's#    forensic_expect "\$\{RALPH_FRONTIER_COMMON:-\}" receipt "\$ticket"\n##' \
  test/forensic.bats "emitted is not drift for the iteration"

# The third one, load-bearing only on the night the value gate writes its document
# and the run then grinds on — which is what a re-injected wiring hole is.
mutation "70 the playthrough the value gate writes is never registered" "$LOOP" \
  's#        forensic_expect "\$\{RALPH_FRONTIER_COMMON:-\}" playthrough\n##' \
  test/forensic.bats "reinjects says nothing about the playthrough"

# [59]'"'"'s rule on the refs: a git that would not answer is not an empty namespace,
# and reading it as one accuses somebody of destroying every piece of evidence
# this repository holds.
mutation "70 a git that would not list the refs is read as a namespace" "$FORENSIC" \
  's#  refs="\$\(forensic_failed_refs\)" \|\| return 1#  refs="\$(forensic_failed_refs)" || refs=\x27\x27#' \
  test/forensic.bats "not a namespace somebody emptied"

# The same rule on the other zone: `find` answers non-zero for a directory it
# could not walk as well as for one that is not there.
mutation "70 a find that would not walk the receipts is read as an empty directory" "$FORENSIC" \
  's#    listing="\$\(find "\$dir" -mindepth 1 2>/dev/null\)" \|\| return 1#    listing="\$(find "\$dir" -mindepth 1 2>/dev/null)" || listing=\x27\x27#' \
  test/forensic.bats "not a directory somebody emptied"

# And its paired witness: the `[ -d ]` that keeps a feature with no receipts yet
# from refusing the whole baseline, which would take the refs down with it.
mutation "70 a receipts directory that does not exist yet refuses the baseline" "$FORENSIC" \
  's#  if dir="\$\(forensic__receipt_dir\)" \&\& \[ -d "\$dir" \]; then#  if dir="\$(forensic__receipt_dir)"; then#' \
  test/forensic.bats "writes a forensic ref is named"

# The third digest state. Without it a document whose mode changed is `-`, which is
# the answer for "not there", and the comparison accuses a session of destroying a
# file still sitting where the human sink points.
mutation "70 a name that cannot be read digests as one that is not there" "$FORENSIC" \
  's#  elif \[ -e "\$1" \]; then\n    sum=\x27\?\x27\n##' \
  test/forensic.bats "cannot be read is not a receipt that is gone"

# And the walk it needs: under `-type f` a receipt replaced by a directory leaves
# the listing altogether and is reported as evidence somebody destroyed.
mutation "70 the receipt walk sees only regular files" "$FORENSIC" \
  's#find "\$dir" -mindepth 1 2>/dev/null#find "\$dir" -mindepth 1 -type f 2>/dev/null#' \
  test/forensic.bats "cannot be read is not a receipt that is gone"

# The zone this witness cannot cover, which a control that excludes something has
# to name.
mutation "70 a backend whose receipts nothing witnesses is not named" "$FORENSIC" \
  's/^forensic_uncovered\(\) \{/forensic_uncovered() { return 1;/m' \
  test/forensic.bats "named once, not silently uncovered"

# Form (3), and the ticket refused to ship form (1) without it: a witness is per
# run, so a forgery laid down by a run nobody has started since is in its baseline
# — and in this drain'"'"'s pin, which compares the drain to itself ([66]).
mutation "70 the dossier shows the two objects bare" "$ROUTER" \
  's#  if \[ "\$shown" = 1 \]; then#  if false; then#' \
  test/forensic.bats "reserve on the two objects it shows"

# The bound on it: a caveat printed under "there is none" is a caveat about an
# absence, which teaches a reader to distrust the one certain sentence there is.
mutation "70 the reserve is printed under an absence too" "$ROUTER" \
  's#  if \[ "\$shown" = 1 \]; then#  if true; then#' \
  test/forensic.bats "no reserve on evidence there is none of"

# ── [18] the remote tracker backends ─────────────────────────────────────────

# A refusal read as an empty list, which is [59]'s rule where it costs the most:
# an empty `ids` is what makes `gate__surface_owner` say nobody declared a path,
# and an empty frontier is what starts the terminal value gate.
mutation "18 a refused id list is an empty tracker" "$FORGE" \
  's#  records="\$\(forge__records "\$flavour"\)" \|\| return 1#  records="\$(forge__records "\$flavour")" || records=\x27\x27#' \
  test/tracker-remote.bats "could not be listed is not an empty frontier"

mutation "18 a refused listing is an empty frontier" "$FORGE" \
  's#this is not an empty frontier\\n\x27 >&2\n    return 1#this is not an empty frontier\\n\x27 >&2\n    return 0#' \
  test/tracker-remote.bats "could not be listed is not an empty frontier"

# The bounded retry on a read, without which a blip in a listing is a night: the
# pilot reads the frontier through a substitution that swallows a status.
mutation "18 a read that refused once is given up on" "$FORGE" \
  's#  \[ "\$method" != GET \] \|\| tries="\$\{FORGE_READ_TRIES:-3\}"#  tries=1#' \
  test/tracker-remote.bats "asked again before it is given up on"

# And the asymmetry, which is the half that matters: a `POST` retried after a
# timeout is a ticket opened twice, and no caller undoes that.
mutation "18 a write is retried like a read" "$FORGE" \
  's#  \[ "\$method" != GET \] \|\| tries="\$\{FORGE_READ_TRIES:-3\}"#  tries="\$\{FORGE_READ_TRIES:-3\}"#' \
  test/tracker-remote.bats "asked again before it is given up on"

# The escaped body is scanned for `\n`; a value ending in a backslash puts one
# right before the `n` of the next separator, so a scan that does not fold escaped
# backslashes first reads the field one character short.
mutation "18 the slug scan does not fold escaped backslashes" "$FORGE" \
  's#        gsub\(/\\\\\\\\/, sep, m\)\n##' \
  test/tracker-remote.bats "not read as the end of the line"

# `awk -v` interprets the escapes of the value it is given: a reason carrying `\n`
# arrives as a real newline and cuts the ticket in two at that line.
mutation "18 a field value travels through awk -v" "$FORGE" \
  's#    FORGE_FIELD_NAME="\$name" FORGE_FIELD_VALUE="\$value" LC_ALL=C awk \x27\n    BEGIN \{ done = 0; has = 0; n = ENVIRON\["FORGE_FIELD_NAME"\]; v = ENVIRON\["FORGE_FIELD_VALUE"\] \}#    LC_ALL=C awk -v n="\$name" -v v="\$value" \x27\n    BEGIN \{ done = 0; has = 0 \}#' \
  test/tracker-remote.bats "carrying an escape does not cut the ticket in two"

# Claim = assignee, which is what a human looking at the forge sees.
mutation "18 a claim is never published on the forge" "$FORGE" \
  's#      forge__assign "\$flavour" "\$num" \|\| true#      :#' \
  test/tracker-remote.bats "published as the assignee and decided locally"

# And the other half: liveness is local, so a claim this machine took has to read
# `owner=pid:<n>` — the only owner `claim.sh` can ping.
mutation "18 a claim is not recorded locally" "$FORGE" \
  's#      forge__record_local "\$id" claim "owner=\$owner at=\$\(ralph_now\)" \|\| rc=1#      true#' \
  test/tracker-remote.bats "published as the assignee and decided locally"

# The `Claimed` field is answered locally and never out of the body, which is
# spec §152 and not an optimisation.
mutation "18 the claim record is read out of the ticket" "$FORGE" \
  's#  if \[ "\$name" = Claimed \]; then#  if false; then#' \
  test/tracker-remote.bats "published as the assignee and decided locally"

# Releasing a claim takes the assignee off too: one left behind is a ticket the
# forge shows as somebody\x27s while the tracker has given it back.
mutation "18 a released claim keeps its assignee" "$FORGE" \
  's#  forge__unassign "\$flavour" "\$num" \|\| true#  true#' \
  test/tracker-remote.bats "clears the claim and the retry counter"

# [26]\x27s obligation on the interface: a counter kept across a delivery is
# cumulative over the ticket\x27s whole life, and nothing goes red over it.
mutation "18 resolving keeps the retry counter" "$FORGE" \
  's#Status resolved Claimed --drop Failures --drop#Status resolved Claimed --drop#' \
  test/tracker-remote.bats "clears the claim and the retry counter"

# [71]: an empty reason is a **value** — the shape of the sink `router__put_back`
# has to be able to restore — and not a refusal.
mutation "18 an empty escalation reason writes a reason" "$FORGE" \
  's#Status ready-for-human Escalation --drop Claimed --drop#Status ready-for-human Escalation "\$reason" Claimed --drop#' \
  test/tracker-remote.bats "empty escalation reason is a value"

# And the other half of the same clause: a missing argument is a return code and
# never a shell exit, because this interface has two callers and one is the drain.
mutation "18 a missing escalation reason ends the caller" "$FORGE" \
  's@  \[ "\$#" -ge 3 \] \|\| return 2@  : "\$\{3:?an escalation needs a reason\}"@' \
  test/tracker-remote.bats "empty escalation reason is a value"

# The integration form the backend shapes: no wait, no verdict from the forge.
mutation "18 the forge verdict is never waited for" "$FORGE" \
  's#  if forge__wait_ci_wanted; then#  if false; then#' \
  test/tracker-remote.bats "wait_ci green closes the ticket"

# A red pipeline that resolves the ticket anyway, which is the false green this
# whole key exists to refuse.
mutation "18 a red pipeline resolves the ticket anyway" "$FORGE" \
  's#    verdict="\$\(forge__integrate "\$flavour" "\$id"\)" \|\| \{\n      forge_mark_escalated "\$flavour" "\$id" "\$\{verdict:-ci-unreachable\}" \|\| true\n      return 1\n    \}#    verdict="\$(forge__integrate "\$flavour" "\$id")" || true#' \
  test/tracker-remote.bats "wait_ci green closes the ticket"

# `auto` is the detection and `on` is a claim the project made: a request with no
# pipeline at all means one thing under each.
mutation "18 on and auto read a missing pipeline the same way" "$FORGE" \
  's#            printf \x27ci-absent\\n\x27\n            return 1#            return 0#' \
  test/tracker-remote.bats "auto passes a project with no pipeline"

# A status neither forge documents, read as "there is no CI": a green through a
# machine that said nothing ([59] applied to a word).
mutation "18 an unrecognised pipeline status is no pipeline" "$FORGE" \
  's#    \*\) printf \x27unknown\\n\x27 ;;#    *) printf \x27none\\n\x27 ;;#' \
  test/tracker-remote.bats "does not recognise is not a green"

# The push is what makes the git references the receipt carries resolve for
# somebody who does not have this repository ([10] refused inlining the diff).
mutation "18 the branch the receipt is about is never pushed" "$FORGE" \
  's#  proc_git push --force "\$\{RECEIPT_REMOTE:-origin\}" "\$src:refs/heads/\$head" >/dev/null 2>&1 \|\| \{#  true \|\| \{#' \
  test/tracker-remote.bats "request whose branch is pushed"

# An adapter that wrote the ticket while emitting a receipt would owe the register
# of [13] an entry it cannot make: the dispatcher exempts `emit_receipt`.
mutation "18 emitting a receipt writes the ticket" "$FORGE" \
  's#  forge__record_local "\$id" receipt "\$url" \|\| true#  forge__set_fields "\$flavour" "\$id" Receipt "\$url" \|\| true#' \
  test/tracker-remote.bats "no ticket is written for it"

# One request per ticket: a second `POST` for a head branch that already has one
# is a 422 on one forge and a duplicate on the other.
mutation "18 a second request is opened instead of rewritten" "$FORGE" \
  's#  if \[ -n "\$reqid" \]; then\n    path="\$\(forge__path "\$flavour" request-one "\$reqid"\)"#  if false; then\n    path="\$(forge__path "\$flavour" request-one "\$reqid")"#' \
  test/tracker-remote.bats "one request per ticket"

# [47]\x27s operation: the question and the write on the same side of one guard.
mutation "18 open_unique opens a second ticket under one slug" "$FORGE" \
  's#    if forge__slug_taken "\$records" "\$slug"; then#    if false \&\& forge__slug_taken "\$records" "\$slug"; then#' \
  test/tracker-remote.bats "open_unique opens once"

# [78]. The listing\x27s status back inside a swallow, which is the shipped defect:
# a refused listing becomes an empty list, an empty list reads "nobody carries this
# slug", and `open_unique` opens a duplicate at every run of a repository the page
# ceiling of [76] refuses.
mutation "78 a refused listing is read as a free slug" "$FORGE" \
  's#    records="\$\(forge__records "\$flavour"\)" \|\| \{\n      forge__guard_release\n      printf [^\n]*\n        "\$slug" >&2\n      return 1\n    \}#    records="\$(forge__records "\$flavour")" \|\| records=""#' \
  test/tracker-remote.bats "not a free slug"

# And the other half of the same AC: a refusal nobody can see is a run that opened
# nothing and said nothing about it. The status stays, the sentence goes.
mutation "78 the refusal to open a unique ticket is silent" "$FORGE" \
  's#      printf \x27forge: the tracker could not be listed[^\n]*\n        "\$slug" >&2\n##' \
  test/tracker-remote.bats "not a free slug"

# The slug in the id, which is what two readers of [65] read out of the id text.
mutation "18 an id carries no slug" "$FORGE" \
  's#  printf \x27%s\\n\x27 "\$num-\$slug"\n  return 0\n\}#  printf \x27%s\\n\x27 "\$num"\n  return 0\n\}#' \
  test/tracker-remote.bats "carries the slug in its id"

# And the field that carries it, written when the pack opens a ticket.
mutation "18 an opened ticket records no slug" "$FORGE" \
  's#  body="\$\(forge__patch_field "\$body" Slug "\$slug"\)"\n##' \
  test/tracker-remote.bats "carries the slug in its id"

# [27] on a backend that numbers server-side: the id it carries after the call is
# the id it was given.
mutation "18 renumber answers something else" "$FORGE" \
  's#^forge_renumber\(\) \{\n  printf \x27%s\\n\x27 "\$2"#forge_renumber() \{\n  printf \x27%s\\n\x27 "\$1"#m' \
  test/tracker-remote.bats "renumber answers the id it was given"

# A dependency that cannot be read is never safe to assume met.
mutation "18 an unreadable blocker counts as resolved" "$FORGE" \
  's#    \[ "\$status" = resolved \] \|\| return 1#    :#' \
  test/tracker-remote.bats "ready-for-agent and unblocked, lowest number first"

# The JSON reader is strict where `budget__window` is tolerant, and the reason is
# what it carries: a value guessed at here is a ticket rewritten.
#
# Widened to letters rather than aimed at the `fail` below it, and that is the
# correction the gate made: neutering one `fail` proved nothing, because the next
# thing the parser met refused for its own reason and the document was still
# rejected. Reading a bare word as a number is the shape that actually gets a
# broken document **past** this function, with a value in it that nobody wrote.
mutation "18 the JSON reader reads a bare word as a number" "$FORGE" \
  's#      if \(c ~ /\[-0-9\]/\) \{\n        k = ""\n        while \(i <= n && substr\(doc, i, 1\) ~ /\[-\+0-9.eE\]/\)#      if (c ~ /[-0-9A-Za-z]/) \{\n        k = ""\n        while (i <= n \&\& substr(doc, i, 1) ~ /[-+0-9.eEA-Za-z]/)#' \
  test/tracker-remote.bats "refuses what it cannot parse"

mutation "18 a unicode escape above ASCII is guessed at" "$FORGE" \
  's#            if \(u > 127\) \{ fail\("a \\\\u escape above ASCII"\); return "" \}#            if (u > 99999) \{ fail("a"); return "" \}#' \
  test/tracker-remote.bats "refuses what it cannot parse"

# The dialect table, on the two entries a mock cannot paper over: the number a
# human types is the project-local one, and this forge assigns by id.
mutation "18 gitlab reads the instance-wide id" "$GITLAB" \
  's#    id-key\) printf \x27iid\\n\x27 ;;#    id-key) printf \x27id\\n\x27 ;;#' \
  test/tracker-remote.bats "gitlab speaks its own dialect"

mutation "18 gitlab assigns by login" "$GITLAB" \
  's#    assign-by\) printf \x27id\\n\x27 ;;#    assign-by) printf \x27login\\n\x27 ;;#' \
  test/tracker-remote.bats "gitlab speaks its own dialect"

# Re-injection drops the escalation reason on both backends, which is one of the
# transitions the two are compared on.
mutation "18 re-injecting keeps the escalation reason" "$FORGE" \
  's#Status ready-for-agent Claimed --drop Escalation --drop#Status ready-for-agent Claimed --drop#' \
  test/tracker-remote.bats "observes the same transitions"

# ── [18] the tracker nothing restores, and the guard that says so ────────────

# The branch that makes a backend taking no snapshot of its tracker an **answer**
# rather than a silence. Without it the guard refuses on every window, and every
# iteration of such a backend is red — a false green traded for no green at all.
#
# Re-aimed by [73]: the question used to be "does this backend keep its tickets in
# a directory of this tree", which stopped being the same fact the day a forge
# gained a snapshot of its own.
mutation "18 the tracker guard has no branch for a backend without a snapshot" "$FAILURES" \
  's/  \[ "\$rc" != 1 \] \|\| return 0/  [ "\$rc" != 99 ] || return 0/' \
  test/tracker-remote.bats "takes no snapshot of its tracker is named once"

# And the same branch taken on **every** backend, which is a guard that stopped
# guarding while every assertion about it went on passing.
mutation "18 the tracker guard takes that branch everywhere" "$FAILURES" \
  's/  \[ "\$rc" != 1 \] \|\| return 0/  [ "\$rc" != 0 ] || return 0/' \
  test/failures.bats "put back, and the iteration pays for the edit"

# The transport asked of the adapter rather than written into the guard. [18] read
# this as a *path* and mutated the line that composed one; since [73] the guard
# composes nothing at all, so what carries the guarantee is the operation itself —
# a backend that is never asked for a snapshot is a tracker nothing compares.
mutation "18 the guard asks no backend for a snapshot of its tracker" "$TRACKER_IFACE" \
  's/^tracker_snapshot\(\) \{ tracker__dispatch snapshot "\$@"; \}/tracker_snapshot() { return 1; }/m' \
  test/tracker-remote.bats "edits its own issue over the network is put back"

# The sentence the run says once about it. A control that excludes a zone has to
# name who guards it, and here nobody does.
mutation "18 nothing says the tracker is witnessed by nothing" "$FORENSIC" \
  's#  if ! forensic__tracker_pin >/dev/null 2>&1; then#  if false; then#' \
  test/tracker-remote.bats "takes no snapshot of its tracker is named once"

# ── [18] a classification the scope-guard cannot make ────────────────────────

# Three answers and not two: the tracker would not say. Read as "nobody declared
# this path", every drift against a contract is retried until the budget is gone.
mutation "18 a refused id list is nobody owning the path" "$GATE" \
  's#  ids="\$\(tracker_ids\)" \|\| return 2#  ids="\$(tracker_ids)" || ids=\x27\x27#' \
  test/tracker-remote.bats "escalates the scope-guard, it does not retry"

mutation "18 the guard does not say it cannot classify" "$GATE" \
  's#    if \[ "\$ownerrc" = 2 \]; then#    if false; then#' \
  test/tracker-remote.bats "escalates the scope-guard, it does not retry"

# ── [18] the reserve the dossier prints ──────────────────────────────────────

# "a receipt lives in the main tree" is false on a backend whose receipt is a pull
# request, and the dossier would be vouching for a witness that refused to take it.
mutation "18 the dossier prints the file reserve on a remote receipt" "$ROUTER" \
  's#    if tracker_receipt_dir >/dev/null 2>&1; then#    if true; then#' \
  test/tracker-remote.bats "reserve written for a remote receipt"

mutation "18 the dossier prints the remote reserve on a file receipt" "$ROUTER" \
  's#    if tracker_receipt_dir >/dev/null 2>&1; then#    if false; then#' \
  test/tracker-remote.bats "still says what a file receipt is"

# ── [76] a tracker is not the first page of it ───────────────────────────────

# The page bound, counted along a run of indices instead of on the set of them:
# `split()` hands back a strnum and the variable it was compared against is not
# initialised, so awk compares `0 == 0` and the first record of every page goes
# uncounted. A full page of a hundred counts ninety-nine, and page two is never
# asked for. The witness has to read a tracker of **more than one full page** —
# on a short tracker the bound is never reached and nothing differs.
mutation "76 the page bound counts along a run again" "$FORGE" \
  's#        if \(f\[1\] ~ /\^\[0-9\]\+\$/ && !\(f\[1\] in seen\)\) \{ seen\[f\[1\]\] = 1; n\+\+ \} \}#        if (f[1] != last) { n++; last = f[1] } }#' \
  test/tracker-remote.bats "more than one full page"

# The other half, and it is a separate entry because a single test would read the
# two as one missing ticket: `forge_json` numbers the elements of every document
# from zero, so without the renumbering the first issue of page two lands on the
# first issue of page one. The witness reads a ticket of the **first** page while
# there is a second — `tracker_ids` merely comes back short, which is what the
# entry above already says.
mutation "76 the pages of a listing are numbered from zero each" "$FORGE" \
  's#    if \[ "\$offset" -gt 0 \]; then#    if false; then#' \
  test/tracker-remote.bats "first page is still readable"

# And the identity itself: a record is the number the forge gave the issue, not
# the slot it arrived in. A window that slides between two requests serves one
# issue on both pages, which is two records with one number when the slot decides.
mutation "76 a record is its place in the array again" "$FORGE" \
  's#        if \(num\[rec\] in emitted\) continue#        if (0 \&\& num[rec] in emitted) continue#' \
  test/tracker-remote.bats "served on two pages is one ticket"

# A listing stopped by this pack's own ceiling, served short instead of refused —
# [59]'s rule one layer up. Nothing downstream can tell a short tracker from a
# small one.
mutation "76 the page ceiling serves a short list instead of refusing" "$FORGE" \
  's#  \[ "\$whole" = 1 \] \|\| \{#  [ 1 = 1 ] || {#' \
  test/tracker-remote.bats "page ceiling refuses"

# `per_page` and the bound written as two numbers again. The ids stay right here,
# which is the whole reason this entry exists: the drift is only visible in the
# URL, and it is silent in both directions.
mutation "76 per_page and the bound are two numbers again" "$GITHUB" \
  's#per_page=\{size\}#per_page=100#' \
  test/tracker-remote.bats "are one number"

# ── [74] the loop swallows the adapter's refusals ────────────────────────────

# The marking, read. `resolved` posted behind a call nobody looked at was true of
# a backend that is a file this process writes and false of one that publishes:
# on a red pipeline the adapter escalates the ticket and refuses, and the journal
# said `resolved` about a ticket the tracker calls `ready-for-human`.
mutation "74 the marking's refusal is swallowed again" "$LOOP" \
  's#        if tracker_mark_resolved "\$ticket"; then#        if tracker_mark_resolved "\$ticket" || true; then#' \
  test/tracker-remote.bats "not a resolved line in the journal"

# The paired witness, and it is the half that says the word is an answer rather
# than a constant: a marking the tracker accepted has to still be `resolved`, on
# the backend where it never refuses and in the file a human opens in the morning.
mutation "74 a marking that succeeded is journalled as a refusal" "$LOOP" \
  's#          outcome=resolved\n        else#          outcome=not-marked\n        else#' \
  test/loop-happy-path.bats "because the marking said so"

# The receipt of that iteration, which is the same document `resolved` produces
# and must not describe it as one. Removing the case leaves the fallback, which
# names the outcome and says nothing about what happened.
mutation "74 the receipt of a refused marking says nothing about it" "$RECEIPT" \
  's#    not-marked\)\n      printf \x27The gate on.*?\n      ;;\n##s' \
  test/tracker-remote.bats "not a resolved line in the journal"

# The frontier read, on the line where a status still exists. Back in the heredoc
# it is a value with no status, and a listing that refused is indistinguishable
# from a frontier that is empty — which is what starts the terminal value gate.
mutation "74 a refused listing is an empty frontier again" "$LOOP" \
  's#  frontier="\$\(select_frontier\)" \|\| return 1#  frontier="\$(select_frontier)" || frontier=\x27\x27#' \
  test/tracker-remote.bats "does not start the terminal value gate"

# And the pilot acting on it, which is a second entry because it is a second
# thing: the function may refuse all it likes if the caller reads the refusal as
# "no ticket this pass".
mutation "74 the pilot reads a refused listing as no ticket" "$LOOP" \
  's#    if \[ "\$frontier_refused" = 1 \]; then#    if false; then#' \
  test/tracker-remote.bats "does not start the terminal value gate"

# The fourth layer's list, read against its criterion rather than against the
# outcomes that existed when it was written ([31], [45]): a green gate whose
# marking the tracker refused judged the code exactly as `resolved` did.
mutation "74 a refused marking is not lesson material" "$RETRO" \
  's#    resolved \| not-marked \| gate-red\) ;;#    resolved | gate-red) ;;#' \
  test/retro.bats "still an iteration that judged the code"

# The same shape in the same file, on the function nobody calls yet: a pipeline
# answers for its last command, so `awk` printed `0` for a tracker that refused.
mutation "74 the frontier count answers zero on a refusal" "$SELECT" \
  's#  local frontier\n  frontier="\$\(tracker_frontier\)" \|\| return 1\n  printf \x27%s\x27 "\$frontier" \| awk#  tracker_frontier | awk#' \
  test/tracker-remote.bats "frontier count refuses"

# ── [77] the guards and the sidecar, in the zone every control steps over ────

# The remise itself: which file a read of this backend resolves against. Back on
# the sidecar, one line a session appends is the answer `tracker_field ID Claimed`
# gives — and `claim_reclaim_stale` leaves the ticket `claimed` for the night.
mutation "77 a read resolves against the file a session appends" "$FORGE" \
  's#  if \[ -n "\$FORGE__SIDECAR_COPY" \] \&\& \[ -f "\$FORGE__SIDECAR_COPY" \]; then\n    printf \x27%s\\n\x27 "\$FORGE__SIDECAR_COPY"\n    return 0\n  fi\n##' \
  test/tracker-remote.bats "neither read nor swallowed"

# The half that keeps the copy usable: a record this run writes has to be in it,
# or the run reads a tracker frozen at the instant of its own baseline — and
# accuses itself of every record it wrote.
mutation "77 the run's own records never reach its copy" "$FORGE" \
  's#      >>"\$FORGE__SIDECAR_COPY" 2>/dev/null \|\| return 1#      >>"\$file" 2>/dev/null || return 1#' \
  test/tracker-remote.bats "accuses nobody of them"

# And the naming half, which is what the remise does not do: the file on disk
# keeps the line, and every reader outside a run reads the file.
mutation "77 nothing is named of a record the run did not write" "$FORGE" \
  's#        if \(\(k SUBSEP now\[k\]\) in ours\) continue#        continue#' \
  test/tracker-remote.bats "named on both documents"

# The baseline, and it is not a second copy of the line above: without it a key
# this run added and the file does not carry **yet** is reported as a record
# somebody deleted — an accusation aimed at the run that is writing it.
mutation "77 a record being written is a record somebody deleted" "$FORGE" \
  's#      for \(k in had\) \{\n        if \(k in now\) continue#      for (k in wrote) \{\n        if (k in now) continue#' \
  test/tracker-remote.bats "instant between the two writes"

# The witness, taken at the same instant as the three of [70] and by the same
# function. Without it there is no copy, so the reads fall back to the file and
# nothing is compared against anything.
mutation "77 no copy of the tracker's local facts is taken" "$FORENSIC" \
  's#  if tracker_sidecar_path >/dev/null 2>\&1; then\n    tracker_sidecar_witness "\$dir" \|\| return 1\n  fi\n##' \
  test/tracker-remote.bats "named on both documents"

# And the two channels, which are this module's rather than the adapter's: a
# sentence nobody carries to `run.log` and to the receipt is a sentence on a
# console at eight in the morning ([45], [64]).
mutation "77 the adapter's drift reaches neither document" "$FORENSIC" \
  's#\$\(tracker_sidecar_drift "\$dir" 2>/dev/null \|\| true\)#\x27\x27#' \
  test/tracker-remote.bats "named on both documents"

# The dossier, and the reserve that was aimed at a network the URL never came
# from. Where a remote receipt *is* is read in a file of this tree.
mutation "77 the dossier says nothing about where the URL was read" "$ROUTER" \
  's#  if \[ "\$kept" = 1 \] \&\& sidecar="\$\(tracker_sidecar_path 2>/dev/null\)" \&\&#  if false \&\& sidecar="\$(tracker_sidecar_path 2>/dev/null)" \&\&#' \
  test/tracker-remote.bats "dossier says where"

# And never under a line that says there is none: the reserve of [70] follows that
# rule and this one has to follow it too.
mutation "77 the reserve is printed over an absent receipt" "$ROUTER" \
  's#  if \[ "\$kept" = 1 \] \&\& sidecar=#  if [ "\$shown" = 1 ] \&\& sidecar=#' \
  test/tracker-remote.bats "dossier says where"

# The second directory a backend of this pack puts an exclusion guard in, one
# level below the two globs this swept: `issues/<id>.md.guard`, the claim guard
# Re-anchored by [81], which moved the walk into `gate__guard_paths` so that a
# third zone could join the two: the edit still takes the tickets directory out
# of the census, which is where a claim guard lives.
# of the local backend ([49] put it there on purpose).
mutation "77 the sweep forgets where a ticket's own guard lives" "$GATE" \
  's#  dir="\$\(tracker_tickets_dir 2>/dev/null\)" \|\| dir=\x27\x27\n  gate__guards_in "\$dir"\n##' \
  test/gate.bats "earlier run left holding"

# And the guard that bites, which this counted as nothing: an owner that answers
# is what refuses every write it serialises, and this runs before an iteration
# exists — the one instant at which "not this run's" is a fact.
mutation "77 a live guard is silence again" "$GATE" \
  's#  if \[ "\$nl" -gt 0 \]; then#  if false; then#' \
  test/gate.bats "earlier run left holding"

# The sentence a refused claim prints, which named the tracker and a holder that
# does not exist. Both halves were false whenever a directory of this tree was
# what refused.
mutation "77 a refused claim accuses the tracker again" "$LOOP" \
  's#  elif note="\$\(gate_guard_note "\$\{RALPH_FRONTIER_COMMON:-\}"\)"; then#  elif false; then#' \
  test/gate.bats "names the guard and not the tracker"

# And its paired witness: the fallback has to say what this run **cannot** say,
# or the sentence above is printed for every refusal there is.
mutation "77 the fallback infers the tracker refused" "$LOOP" \
  's#and no exclusion guard of this tree is held now: this run cannot say what refused, which is the tracker\x27s own exclusion, a guard released since, or the write itself#and the tracker refused the write: nobody is named as holding it#' \
  test/gate.bats "says what this run cannot say"

# The census, which is the only thing that makes "not this run's" measurable
# after the fact: a guard standing before a run took its locks is one no
# iteration of that run can be holding.
mutation "77 nothing records which guards predate the run" "$GATE" \
  's#  \{ gate_guards \|\| true; \} \| cut -f1 >"\$dir/guards" 2>/dev/null \|\| return 1#  : >"\$dir/guards" 2>/dev/null || return 1#' \
  test/gate.bats "names the guard and not the tracker"

# ── [81] the witnesses of the run, counted rather than listed ────────────────
#
# `gate__frontier_pin_broken` carried the criterion in its sentence and four
# names beside it, where the directory holds nine. Every entry below either takes
# the census back to a list, or takes away what one of the witnesses is held to,
# or takes away the run's ability to say which one moved — and the last of those
# is a guarantee of its own here: four of the nine fell in complete silence, and
# a night that stops without naming what stopped it is the same half-truth as a
# night that does not stop.

# The census itself. Without it the seal is empty, and empty means silent
# everywhere: `gate_witness_moved` is written to be quiet where no pilot sealed
# anything, so that `gate_*` stays drivable outside a run.
mutation "81 nothing is sealed, so nothing is held" "$GATE" \
  's/^gate_witness_seal\(\) \{/gate_witness_seal() { return 0;/m' \
  test/gate.bats "a missing one is named"

# And the census reaching only the first holder it is handed, which is the shape
# a hand-written list has: right about the directory somebody was thinking of,
# blind to the two the run puts beside it.
mutation "81 the census covers the first holder and no other" "$GATE" \
  's/  for root in "\$@"; do/  for root in "\$1"; do/' \
  test/gate.bats "a missing one is named"

# The refusal. Without it a witness that is gone is named and walked past, which
# is the pack before this ticket for five of the nine and worse for the four it
# already held: the fallbacks in that directory are "read the live sources".
mutation "81 a destroyed witness of the run refuses nothing" "$GATE" \
  's/  if gate_witness_moved "\$common" >\/dev\/null; then return 0; fi\n//' \
  test/gate.bats "a missing one is named"

# Existence in place of content, which is where §3 of the pass lands: two of the
# most expensive objects here do not disappear, they change.
mutation "81 a witness that is there is the witness that was taken" "$GATE" \
  's/    if \[ "\$now" = "\$digest" \]; then continue; fi/    if [ "\$now" != "-" ]; then continue; fi/' \
  test/gate.bats "costs what a missing one costs"

# And the bound on the three that grow legally. Without it a register rewritten
# shorter than the run sealed it reads as one that grew.
mutation "81 a register rewritten shorter is a register that grew" "$GATE" \
  's/        if \[ "\$\{now##\*\.\}" -ge "\$\{digest##\*\.\}" \]; then continue; fi/        if true; then continue; fi/' \
  test/gate.bats "got shorter than its seal"

# The mode list read the other way: a name on it is a witness exempted from its
# digest, so a list that answered `grows` for everything would be a seal that
# checks nothing at all.
mutation "81 every witness of the run is one this run rewrites" "$GATE" \
  's/  printf .fixed\\n.\n  return 0\n\}/  printf "grows\\n"\n  return 0\n}/' \
  test/gate.bats "costs what a missing one costs"

# The seal reaching the iterations at all, which is what keeps the library's
# silence from being the shipped behaviour.
mutation "81 the run throws its own seal away" "$LOOP" \
  's#  if \[ -z "\$\{RALPH_WITNESS_SEAL:-\}" \]; then#  RALPH_WITNESS_SEAL=\x27\x27\n  if [ -z "\$\{RALPH_WITNESS_SEAL:-\}" ]; then#' \
  test/gate.bats "stops the night and the run names it"

# And the run saying which one moved. The gate still refuses; what goes is the
# line a morning reader needs, which is exactly what the four unheld witnesses
# cost before this ticket.
mutation "81 the run stops without naming the witness" "$LOOP" \
  's/^  proc_lines "\$\(gate_witness_note \|\| true\)"$/  proc_lines ""/m' \
  test/gate.bats "stops the night and the run names it"

# The clause on the refusal itself, for the same reason one layer down: the
# snapshot is the one document a stopped night leaves.
mutation "81 the refusal names the control and not the file" "$GATE" \
  's/refusing to snapshot a tree whose visibility nothing vouches for\$\(gate__witness_clause "\$\{RALPH_FRONTIER_COMMON:-\}"\)/refusing to snapshot a tree whose visibility nothing vouches for/' \
  test/gate.bats "a missing one is named"

# The value gate's own refusal, which is the false green of §3: the copy is
# there, its content is a flow the session wrote, and the feature closes on it.
mutation "81 the value gate replays whatever is in its copy" "$PLAYTHROUGH" \
  's/  if ! gate_witness_vouches "\$spec" "\$flow"; then/  if false; then/' \
  test/playthrough.bats "does not get the feature closed"

# The three entries that held [81]'s put-back of the lesson index —
# `retro_index_note` returning early, `retro_hold_index` not taken, the put-back
# done above MAX_PARALLEL=1 — are retired by [112], which removed the mechanism
# rather than the guarantee: the index is in no file of the run, so there is
# nothing to put back. Measured before retiring them, on the branch of [112]: the
# first two DRIFTED (their anchors are gone), and the third DRIFTED with "no test
# matches" — while its anchor, `  if concurrency_may_overlap; then`, now applies to
# the first such line left in retro.sh, which is [83]'s, and would have mutated the
# wrong function under a label nobody re-read ([109]'s trap). What carries the
# guarantee now is the [112] block below.

# The two zones [77] left unenumerated. The fold's guard is the one that costs:
# held by an owner that answers, a green iteration ends `not-integrated` and the
# night stops with nothing naming the object.
mutation "81 the guards of the common git directory are counted by nobody" "$GATE" \
  's/  concurrency_guards 2>\/dev\/null \|\| true\n//' \
  test/gate.bats "stale guard of the common git directory"

mutation "81 the guard of the lesson records is counted by nobody" "$GATE" \
  's/  retro_guards 2>\/dev\/null \|\| true\n//' \
  test/gate.bats "three zones the pack locks in"

# And the module that answers for its own zone, rather than a path composed in
# the census: one of the two, dropped, is a guard nothing can name.
mutation "81 only one of the two locks of the fold's zone is named" "$CONCURRENCY" \
  's/  printf .%s\\n%s\\n. "\$frontier" "\$integration"/  printf "%s\\n" "\$frontier"/' \
  test/gate.bats "three zones the pack locks in"

# ── [82] a read of the tracker has three answers ─────────────────────────────
#
# The clause is on the interface (`lib/tracker.sh`): `0` and the value, `1` for a
# ticket that is not there, `2` for "I could not tell". Two entries for the
# backend that is the only one with all three, then one per reader that decides
# on the third — and one per reader that had to *stop* deciding on it.
#
# The staging costs no outage and no stub for the first six: this pack's own page
# bound refuses every listing of a run ([76], [78]). The rest need a tracker that
# answers one read and refuses the next, which no configuration of one backend
# produces; those tests stub one field by name and hand every other read to the
# backend, so what is mutated is always the reader.

mutation "82 a refused listing and an absent issue are one code" "$FORGE" \
  's#  rec="\$\(forge__records "\$flavour"\)" \|\| return 2#  rec="\$(forge__records "\$flavour")" || return 1#' \
  test/tracker-remote.bats "two codes"

mutation "82 the field flattens the code its backend answered" "$FORGE" \
  's#  rec="\$\(forge__record "\$flavour" "\$id"\)" \|\| return \$\?\n  body="\$\(forge__unescape#  rec="\$(forge__record "\$flavour" "\$id")" || return 1\n  body="\$(forge__unescape#' \
  test/tracker-remote.bats "two codes"

mutation "82 the body flattens the code its backend answered" "$FORGE" \
  's#  rec="\$\(forge__record "\$flavour" "\$id"\)" \|\| return \$\?\n  body="\$\(printf#  rec="\$(forge__record "\$flavour" "\$id")" || return 1\n  body="\$(printf#' \
  test/tracker-remote.bats "two codes"

mutation "82 a write-surface nobody could read is an empty surface again" "$GATE" \
  's#      0 \| 1\) ;;\n      \*\) return 2 ;;\n    esac\n  fi\n  gate_authored_list#      0 | 1 | 2) ;;\n    esac\n  fi\n  gate_authored_list#' \
  test/tracker-remote.bats "verdict and not an empty perimeter"

mutation "82 the scope-guard judges the tree against a surface nobody read" "$GATE" \
  's#  if ! surface="\$\(gate_write_surface "\$ticket"\)"; then\n    printf \x27the tracker would not say[^\n]*\n    gate_note class contract \|\| true\n    return 1\n  fi#  surface="\$(gate_write_surface "\$ticket")" || surface=\x27\x27#' \
  test/tracker-remote.bats "verdict and not an empty perimeter"

mutation "82 one ticket's unreadable surface reads as not this one" "$GATE" \
  's#    theirs="\$\(gate_write_surface "\$id"\)" \|\| return 2#    theirs="\$(gate_write_surface "\$id")" || theirs=\x27\x27#' \
  test/tracker-remote.bats "read the ids and not one ticket"

mutation "82 a tag nobody could read is a ticket without the tag" "$LENSES_LIB" \
  's#  tracker_pin_read "\$ticket" \|\| return 2\n#  tracker_pin_read "\$ticket" || return 1\n#; s#    0 \| 1\) ;;\n    \*\) return 2 ;;\n  esac\n  for tag in#    0 | 1 | 2) ;;\n  esac\n  for tag in#' \
  test/tracker-remote.bats "not a lens that has nothing to look at"

mutation "82 the lens stops running on a tag question nobody answered" "$LENSES_LIB" \
  's#  lenses_has_tag "\$ticket" "\$tag" \|\| rc=\$\?\n  \[ "\$rc" = 1 \] \|\| return 0#  lenses_has_tag "\$ticket" "\$tag" \&\& return 0#' \
  test/tracker-remote.bats "not a lens that has nothing to look at"

mutation "82 the lens stops running on a surface nobody could read" "$LENSES_LIB" \
  's#  surface="\$\(gate_write_surface "\$ticket"\)" \|\| return 0#  surface="\$(gate_write_surface "\$ticket")" || surface=\x27\x27#' \
  test/tracker-remote.bats "carries no tag and whose surface could not be read"

mutation "82 the reader of the drain flattens the refusal again" "$ROUTER" \
  's#    0 \| 1\) ;;\n    \*\) return 1 ;;\n  esac\n  printf \x27%s\\n\x27 "\$value"#    0 | 1 | 2) ;;\n  esac\n  printf \x27%s\\n\x27 "\$value"#' \
  test/tracker-remote.bats "any one read of the pin"

# Aimed at `Write-surface` and not at `Escalation`, and the choice is what makes
# the entry isolable at all: `router__tracker_state` reads `Status`, `Escalation`,
# `Failures` and `Blocked by` of every ticket, so a refusal on any of those three
# is caught twice and neutering the pin's own line leaves the ticket unpinned all
# the same — VACUOUS, measured. `Write-surface` is read by the pin and by nothing
# else in this file.
mutation "82 the drain pins a field nobody read" "$ROUTER" \
  's#  ROUTER__PINNED_SURFACE="\$\(router__now "\$id" \x27Write-surface\x27\)" \|\| return 0#  ROUTER__PINNED_SURFACE="\$(router__now "\$id" \x27Write-surface\x27)" || ROUTER__PINNED_SURFACE=\x27\x27#' \
  test/tracker-remote.bats "any one read of the pin"

mutation "82 the drain accuses the session of what the tracker would not say" "$ROUTER" \
  's#  now="\$\(router__now "\$id" "\$name"\)" \|\| return 0#  now="\$(router__now "\$id" "\$name")" || now=\x27\x27#' \
  test/tracker-remote.bats "pins nothing on a tracker that would not answer"

mutation "82 the baseline of the drain is filled in where it could not be read" "$TRACKER_IFACE" \
  's#  __v="\$\(tracker__known "\$__id" Status\)" \|\| return 1#  __v="\$(tracker__known "\$__id" Status)" || __v=\x27\x27#' \
  test/tracker-remote.bats "any one read of the pin"

mutation "82 the baseline is taken on a list nobody read" "$TRACKER_IFACE" \
  's#  ids="\$\(tracker_ids\)" \|\| return 1\n#  ids="\$(tracker_ids 2>\/dev\/null)" || ids=\x27\x27\n#' \
  test/tracker-remote.bats "any one read of the pin"

mutation "82 a ticket whose body could not be read is a body that changed" "$TRACKER_IFACE" \
  's#    0 \| 1\) ;;\n    \*\) return 1 ;;\n  esac\n  printf \x27%s\\n\x27 "\$body" \| cksum#    0 | 1 | 2) ;;\n  esac\n  printf \x27%s\\n\x27 "\$body" | cksum#' \
  test/tracker-remote.bats "any one read of the pin"

mutation "82 a tracker that would not list after a session is one a session emptied" "$ROUTER" \
  's#  if ! now_ids="\$\(tracker_ids\)"; then\n    printf \x27ralph: %s: the tracker would not list[^\n]*\n      "\$id" >&2\n    return 1\n  fi#  now_ids="\$(tracker_ids 2>\/dev\/null)" || now_ids=\x27\x27#' \
  test/tracker-remote.bats "not a tracker a session emptied"

mutation "82 a status nobody read is put back all the same" "$ROUTER" \
  's#    if ! now_status="\$\(router__now "\$other" Status\)" \|\|\n      ! now_esc="\$\(router__now "\$other" Escalation\)"; then#    if false; then#' \
  test/tracker-remote.bats "not put back on a state nobody read"

mutation "82 a retry count nobody read is a retry count a session wrote" "$ROUTER" \
  's#  now_fail="\$\(router__now "\$other" Failures\)" \|\| return 1#  now_fail="\$(router__now "\$other" Failures)" || now_fail=\x27\x27#' \
  test/tracker-remote.bats "not a retry budget a session rewrote"

mutation "82 a claim record nobody read is a claim nobody holds" "$CLAIM" \
  's#    record="\$\(tracker_field "\$id" Claimed\)" \|\| continue#    record="\$(tracker_field "\$id" Claimed)" || record=""#' \
  test/tracker-remote.bats "claim record nobody could read"

# The two libs whose fail-safe on an *empty* surface was already right, so what
# the refusal buys them is only the other half: read rather than let travel, or
# `loop.sh` sources a function that now answers `2` under `set -e`. The mutation
# is the refusal let travel, and the test dies with the shell — no printed line.
mutation "82 a refused surface travels out of the clash question" "$CONCURRENCY" \
  's#  mine="\$\(gate_write_surface "\$ticket"\)" \|\| return 0#  mine="\$(gate_write_surface "\$ticket")"#' \
  test/tracker-remote.bats "holds a ticket back, it does not end the run"

mutation "82 a refused surface travels out of the re-slice" "$FAILURES" \
  's#  surface="\$\(gate_write_surface "\$ticket"\)" \|\| return 1#  surface="\$(gate_write_surface "\$ticket")"#' \
  test/tracker-remote.bats "holds a ticket back, it does not end the run"

# ── [75] one reading of the tracker, shared by the forks under it ────────────
#
# The guarantee is a cost — a drained ticket is one listing and not two hundred
# and forty — so the test it hangs off measures the same drain twice, once with
# the reading switched off. Three entries take the three things that make the
# measurement true: the reading being served at all, and the two places the drain
# takes one. The fourth is the one that is not about cost at all: a reading taken
# before a session and served after it makes the four readers of an unjudged
# session report that nothing moved.
#
# `FORGE_CACHE_TTL=0` is what the test switches the sharing off with, so none of
# these may be written as "make the bound zero": that is the configured off
# switch, and mutating it would only turn the control arm into the experiment.

mutation "75 a reading taken is never served to the forks under it" "$FORGE" \
  's#  FORGE__CACHE="\$all"\n  FORGE__CACHE_KEY="\$key"#  FORGE__CACHE="\$all"\n  FORGE__CACHE_KEY=\x27\x27#' \
  test/tracker-remote.bats "not one per question"

mutation "75 the drain reads its sink without a reading of its own" "$HUMAN_LOOP" \
  's#  tracker_cache_prime \|\| true\n\n  local sink id rc=0#  local sink id rc=0#' \
  test/tracker-remote.bats "not one per question"

mutation "75 the drain carries one reading across every decision it takes" "$HUMAN_LOOP" \
  's#    tracker_cache_prime \|\| true\n    # Re-read rather than trusted#    # Re-read rather than trusted#' \
  test/tracker-remote.bats "not one per question"

mutation "75 a session's write on the forge is measured against a reading older than it" "$HUMAN_LOOP" \
  's#  tracker_cache_prime \|\| true\n\n  # What that conversation left#  # What that conversation left#' \
  test/tracker-remote.bats "routed session wrote on the forge"

# And the three bounds. Each one is a different way for a reading to outlive what
# it says: a write nobody else hears about, a clock nobody reads, and a listing
# that refused being kept as though it had answered.

mutation "75 a write made in a fork tells only the fork that made it" "$FORGE" \
  's#  \[ -n "\$FORGE__WRITES" \] \|\| return 0\n  printf \x27%s\\n\x27 "\$\$" >>"\$FORGE__WRITES" 2>\/dev\/null \|\| true#  [ -n "\$FORGE__WRITES" ] || return 0#' \
  test/tracker-remote.bats "a write made in a fork"

mutation "75 a reading is served whatever its age" "$FORGE" \
  's#    age=\$\(\(now - FORGE__CACHE_AT\)\)\n    if \[ "\$age" -ge 0 \] && \[ "\$age" -lt "\$ttl" \]; then#    age=\$((now - FORGE__CACHE_AT))\n    if [ "\$age" -ge 0 ]; then#' \
  test/tracker-remote.bats "once that bound has run out"

mutation "75 a listing that refused is kept as though it had answered" "$FORGE" \
  's#  \[ "\$whole" = 1 \] \|\| \{#  FORGE__CACHE="\$all"\n  FORGE__CACHE_KEY="\$key"\n  FORGE__CACHE_AT="\$now"\n  FORGE__CACHE_WROTE="\$gen"\n  [ "\$whole" = 1 ] || {#' \
  test/tracker-remote.bats "would not answer is not a reading"

# And the two objects this ticket leaves outside the pack's own memory: the
# register in the run's witness directory, and the drain's workspace.

# Re-anchored by [112], which took `index rewritten` off the end of the list and
# left `tracker.writes` as its last line, with no continuation after it. Same
# move: the register is no longer one that may grow.
mutation "75 the register of this run's writes is not one that may grow" "$GATE" \
  's#    sidecar grows \\\n    tracker.writes grows\n#    sidecar grows\n#' \
  test/tracker-remote.bats "may only grow"

mutation "75 the drain leaves its workspace where the next one counts it" "$HUMAN_LOOP" \
  's#  \[ -z "\$HUMAN_LOOP__STATE" \] \|\| rm -rf "\$HUMAN_LOOP__STATE"\n##' \
  test/human-loop.bats "workspace of its own"

# ── [83] the seal is taken before the two objects it should hold ─────────────
#
# [83] held the brief of a retried ticket ([14]) and the count of what a retro asked
# for ([15]) by the **window** of a session: a census the iteration took before its
# spawn of everything the run's seal did not cover, compared after it. Nine entries
# stood here, and [113] retired all nine with the census, on a measurement rather
# than on a reading (27/11/2026, the branch's code with the census put back in, the
# tests rewritten on the new shape): the five that named a test still standing —
# "forged for another ticket", "does not cross the bar" — came out **VACUOUS**, by
# construction, since what a session writes under the old names reaches nothing
# with the census or without it; the four that named a test the ticket retired came
# out DRIFTED. The census held a session and nothing that writes between two of
# them, and the two objects are states of the pilot now: see the [113] section.
#
# The rédaction defect found in passing, and it is one ticket contradicting itself
# rather than two documents disagreeing.
mutation "83 a refinement is proposed as a hole" "$CAPABILITY" \
  's/      printf \x27a %s called `%s` that this project already has something for and that this run asked for again\x27 \\\n        "\$kind" "\$name"/      printf \x27a %s called `%s` that this project does not have\x27 "\$kind" "\$name"/' \
  test/capability.bats "does not say the project has nothing"

# ── [84] the entry point that ran all night and took no reading ──────────────
#
# [75] gave `tracker.sh` two operations and one clause — neither is one an entry
# point may skip on a hunch — and the clause was a paragraph. `loop.sh` took
# `cache_open`, so the register and the cost of appending to it at every write,
# and never took a reading: ninety-three listings against ninety-six. The three
# entries below take the three things that make the AFK measurement true, and the
# fourth takes the shape rather than the cost — an entry point that opens without
# ever priming, which is the state this ticket found and which no test would have
# noticed.
#
# `FORGE_CACHE_TTL=0` is the configured off switch the measurement's control arm
# uses, so none of these may be written as "make the bound zero": that would turn
# the control arm into the experiment.

mutation "84 the pilot pays the register and takes no reading of its own" "$LOOP" \
  's#    tracker_cache_prime \|\| true\n\n    # Whatever finished since the last pass#    # Whatever finished since the last pass#' \
  test/tracker-remote.bats "one reading of the tracker per pass"

mutation "84 the iteration reads the tracker without a reading of its own" "$LOOP" \
  's#  tracker_cache_prime \|\| true\n\n  # Before the gate reads a single field#  # Before the gate reads a single field#' \
  test/tracker-remote.bats "one reading of the tracker per pass"

# The placement and not the line. A reading taken before the session is a reading
# of the tracker as it stood before the one write nothing of this pack can see,
# and every reader below the session is then served from it — starting with the
# quarantine, which exists to notice exactly that write.
mutation "84 the iteration takes its reading before its session, not after" "$LOOP" \
  's#  tracker_cache_prime \|\| true\n\n  # Before the gate reads a single field#  # Before the gate reads a single field#; s#  rc=0\n  loop_spawn_session#  tracker_cache_prime || true\n  rc=0\n  loop_spawn_session#' \
  test/tracker-remote.bats "read by the iteration that spawned it"

# And the census, which is what stops the clause being a paragraph again: the
# entry points are derived from the pack, so a third one added tomorrow is held by
# the same line.
mutation "84 an entry point opens this reading and takes none" "$LOOP" \
  's#\n *tracker_cache_prime \|\| true\n#\n#g' \
  test/tracker-remote.bats "never takes one is refused"

# ── [85] the census of guards, derived rather than copied ────────────────────
#
# `gate__guard_paths` names the zones, and until this ticket its own sentence —
# "every path this pack may be holding an exclusion guard at" — was the only thing
# holding it there. The list had already been wrong twice: [77] closed on the
# question, the pass of 10/09/2026 measured it, [81] wrote the missing zones in by
# hand. What is covered here is therefore not the list — a second copy of it in a
# test would be [62]'s defect one directory in — but the *derivation*:
# `test/gate.bats` reads the shipped pack's own `state_guard_take` calls, has the
# pack compose the path each one takes, and puts every path to the census.
#
# Both directions, because a derivation can fail on either side: a taker added
# with no zone following it, and a taker removed with the floor left where it was.
# The two entries aimed at `$STATE` add a function nothing calls — a mutation that
# only has to exist in the source for the scan to have to see it.

mutation "85 a taker is added and no zone follows it" "$STATE" \
  's/^state_guard_take\(\) \{/state_probe_guard_take() { state_guard_take "\$\{RALPH_DIR:-\/tmp\}\/ralph-newguard.guard" "new guard"; }\nstate_guard_take() {/m' \
  test/gate.bats "takes a guard in a zone the census names"

mutation "85 a taker is removed and the floor stays where it was" "$FORGE" \
  's/    state_guard_take "\$\(forge__guard\)" "forge guard" "\$\{FEATURE:-unknown\}" && return 0\n/    return 0\n/' \
  test/gate.bats "takes a guard in a zone the census names"

# The zone [77] added, taken back out. It is the one a census cannot list in
# advance — a claim guard is named after a ticket — so it is the one a derivation
# has to reach through the pack rather than through a name.
mutation "85 the zone of a ticket's own claim guard is walked by nobody" "$GATE" \
  "s#  dir=\"\\\$\\(tracker_tickets_dir 2>/dev/null\\)\" \\|\\| dir=''\n  gate__guards_in \"\\\$dir\"\n##" \
  test/gate.bats "takes a guard in a zone the census names"

# And the reason two of the eight takers are allowed an answer other than the
# census: an entry point holds those two itself, at the very instant the census is
# read, and every reader of `gate_guards` says a live guard there is not this
# run's. Put one in and the run accuses itself — which is what makes the exception
# a checked property rather than a hole the test walks around.
mutation "85 the locks this entry point holds itself are counted as foreign" "$GATE" \
  's#    gate__guards_in "\$dir"\n  fi#    gate__guards_in "\$dir"\n    ralph_run_lock_path || true\n  fi#' \
  test/gate.bats "takes a guard in a zone the census names"

# The limit of the derivation, made into a rule of its own: it reads
# `state_guard_take` calls, so a `.guard` name composed where nothing takes one
# would put a guard in a place the test above could never ask the census about.
mutation "85 a guard name is composed outside any state_guard_take" "$STATE" \
  's/^state_guard_take\(\) \{/state_probe_guard_path() { echo "\$\{RALPH_DIR:-\/tmp\}\/elsewhere.guard"; }\nstate_guard_take() {/m' \
  test/gate.bats "composes an exclusion guard name"

# And the other half of "a module that answers nothing is not a hole": a drain
# with no lesson workspace contributes no zone, which `gate_guards` documents as
# the honest answer. A module that answered all the same would name a directory
# this run has not got, and the derivation would be reading a path nobody can hold.
mutation "85 a module with nothing to say still names a zone" "$RETRO" \
  's/^retro_guards\(\) \{\n  \[ -n "\$\{RALPH_RETRO_STATE:-\}" \] \|\| return 1\n/retro_guards() {\n/m' \
  test/gate.bats "zone with nothing in it"

# ── [19] the installer ───────────────────────────────────────────────────────
#
# The installer is the one component that lives outside a run, so nothing else in
# this pack judges what it writes: no scope-guard, no rollback, no gate. Its only
# control is `test/install.bats`, which drives it as a process against a project
# that has nothing — which makes these mutations the whole of the evidence that
# the control is real.
#
# One direction is deliberately not mutated and is named here rather than left to
# be noticed: `init_config_check` refuses a key the installer answers that the
# shipped example does not declare, and no non-interactive input reaches it — the
# environment snapshot only records keys the example declares, so the guard can
# only fire on the path where a human is asked a question by a misspelt name. It
# stays because that is the path a later ticket will add a question on.

mutation "19 the substrate is deposited dereferenced" "$INIT" \
  's#cp -RL "\$from"/\. "\$to"/#cp -R "\$from"/. "\$to"/#' \
  test/install.bats "lands as files"

mutation "19 a substrate link that resolves to nothing is deposited all the same" "$INIT" \
  's!      \[ -L "\$from" \] \|\| continue!      continue!' \
  test/install.bats "resolves to nothing is refused"

mutation "19 a project's own CLAUDE.md is overwritten instead of merged" "$INIT" \
  's!        cat "\$file"\n        printf!        printf!' \
  test/install.bats "merged and never overwritten"

# The one file whose name belongs to Claude Code and not to this pack. Replacing
# it takes a project's permissions, hooks and MCP servers away in order to add
# two keys, so it is kept — and the posture it then lacks has to be said, because
# a delivery session that auto-compacts mid-ticket loses the ticket ([04]).
mutation "19 a project's own settings.json is replaced by the pack's" "$INIT" \
  's!  printf \x27%s\\n\x27 \x27\.claude/settings\.json\x27!  return 1!' \
  test/install.bats "own settings.json is kept whole"

mutation "19 a settings.json without the headless posture is kept quietly" "$INIT" \
  's!  init__note "this project\x27s \.claude/settings\.json was kept exactly[^\n]*!  :!' \
  test/install.bats "own settings.json is kept whole"

# [33] applied to this file's own paths. One representative site rather than a
# claim about every quote in the file: a project directory may hold a space, and
# an unquoted expansion turns one path into several.
mutation "19 a project path is word-split into several" "$INIT" \
  's!  mkdir -p "\$INIT_TARGET/\.scratch/\$feature/issues" \|\|!  mkdir -p \$INIT_TARGET/.scratch/\$feature/issues \|\|!' \
  test/install.bats "path holds a space"

mutation "19 the block is appended again instead of replaced" "$INIT" \
  's!start="\$\(grep -nxF -- "\$open" "\$file"!start="\$(grep -nxF -- "a marker no file carries" "\$file"!' \
  test/install.bats "installing twice"

mutation "19 the receipts of an earlier ticket may enter the history" "$INIT" \
  's!^receipts/\n!!m' \
  test/install.bats "ignore block covers exactly the bookkeeping"

mutation "19 a remote backend's sidecar may enter the history" "$INIT" \
  's!^\.scratch/\*/\.forge-claims\n!!m' \
  test/install.bats "ignore block covers exactly the bookkeeping"

mutation "19 the config a project already had is overwritten" "$INIT" \
  's!if \[ -f "\$dest" \]; then\n    init__say "kept!if [ -z "\$dest" ]; then\n    init__say "kept!' \
  test/install.bats "installing twice"

# The example's contract, and the reason the substitution is written *into*
# `${KEY:-…}` rather than appended as a plain assignment: an exported value has to
# win over the file, or a run stops being scriptable from its environment — a CI,
# a test, the one-shot successor of [09].
mutation "19 the written config takes the environment's place" "$INIT" \
  's!printf \x27%s=\$\{%s%s%s\}\\n\x27!printf \x27%s=%s%s%s\\n\x27!' \
  test/install.bats "exported value still wins"

mutation "19 a forced confirmation missing off a terminal is not noticed" "$INIT" \
  's!      init__env_has "\$key" \|\| missing="\$missing \$key"!      :!' \
  test/install.bats "forced confirmation that was not given"

mutation "19 a TEST_CMD that is a no-op is installed without a word" "$INIT" \
  's!    true \| : \| \x27exit 0\x27 \| /bin/true \| /usr/bin/true\)!    __a_command_nobody_spells__)!' \
  test/install.bats "TEST_CMD that is a no-op"

mutation "19 the installer writes while a run is going" "$INIT" \
  's#  if ! tree_lock_acquire; then#  if false; then#' \
  test/install.bats "refuses while a run holds this working tree, and writes nothing"

# [62]'s list, consumed rather than copied. A sweeper with a pattern of its own
# takes the suite's template cache — kept seven days on purpose — and reports
# names the two entry points do not.
mutation "19 the sweep invents its own list of names" "$INIT" \
  's!\$\(gate_tmp_names\)!\$(printf \x27ralph-*\\n\x27)!' \
  test/install.bats "leaves the harness's own namespace alone"

mutation "19 the sweep takes what a live run may still own" "$INIT" \
  's!-name "\$name" -mtime \+7!-name "\$name"!g' \
  test/install.bats "leaves the harness's own namespace alone"

mutation "19 the refusals are no longer read out of loop.sh" "$INIT" \
  's!"\$pack/loop.sh"!/dev/null!' \
  test/install.bats "derived from loop.sh and not retyped"

mutation "19 the aggregator is counted as one of the refusals it aggregates" "$INIT" \
  "s!grep -v .\\^loop_preflight\\\$. \\| LC_ALL=C sort -u!LC_ALL=C sort -u!" \
  test/install.bats "derived from loop.sh and not retyped"

mutation "19 whether this is a tree at all is asked after the lock" "$INIT" \
  's!init_tree_preflight\(\) \{\n  git -C!init_tree_preflight() {\n  return 0\n  git -C!' \
  test/install.bats "not told a run holds it"

mutation "19 the deposit is judged on the copy and not on what landed" "$INIT" \
  's!    \[ -e "\$INIT_TARGET/\$dst" \] \|\|!    true \|\|!' \
  test/install.bats "bootstrap payload missing a piece"

mutation "19 the bootstrap copy stays in the project" "$INIT" \
  's!  rm -f "\$INIT_SELF" \|\| return 0!  return 0!' \
  test/install.bats "bootstrap copy removes itself"

# The other direction, and it is safe only because the test runs the checkout
# half through a copy of the pack: without the guard this deletes the `init.sh`
# of whatever tree it was started from, and a restore would put the bytes back
# without the exec bit.
mutation "19 a checkout deletes its own init.sh on the way out" "$INIT" \
  's!    "\$INIT_TARGET"/\*\) ;;\n    \*\) return 0 ;;!    "\$INIT_TARGET"/*) ;;\n    *) ;;!' \
  test/install.bats "bootstrap copy removes itself"

# ── [87] the four source rules see the third entry point ─────────────────────
#
# Eight entries on a test file, for the same reason the [59] and [61] entries
# above are: what these guarantees are made of *is* the check. The zone the four
# rules walk is derived since [87] instead of written as a glob, and a derivation
# has two ways to lie — it can miss a file, and it can swallow one it cannot
# place. So the entries come in pairs pointed in opposite directions: one that
# narrows the zone back to what the glob covered, one that widens the refusal
# until it eats the pack; one that drops an unplaceable file, one that stops the
# refusal from reaching the rule that asked. An entry that only ever narrowed
# would be satisfied by a derivation that refused everything.

# Aimed at the harness since [89], which is where the walk moved: the zone is now
# read by two censuses, and this entry is the one that keeps the layering rules
# honest about it.
mutation "87 the derived zone stops at .claude, as the glob did" "$HARNESS" \
  's!  find "\$root" \\\n!  find "\$root/.claude" \\\n!' \
  test/layering.bats "derived from the pack"

mutation "87 the marker a sourced module carries is not recognised" "$LAYERING" \
  's/\x27# shellcheck shell=bash\x27\) kind=lib ;;\n/\x27# shellcheck shell=bash\x27) kind=misfiled ;;\n/' \
  test/layering.bats "derived from the pack"

mutation "87 a source the criterion cannot place is dropped instead of refused" "$LAYERING" \
  's/      \*\) kind=\x27\x27 ;;\n/      *) kind=entry ;;\n/' \
  test/layering.bats "has teeth"

mutation "87 a marker and a place that disagree are guessed at" "$LAYERING" \
  's/    if \[ "\$kind" != "\$where" \]; then\n/    if false; then\n/' \
  test/layering.bats "has teeth"

mutation "87 a refusal does not reach the rule that asked for the zone" "$LAYERING" \
  's/printf \x27!%s is neither/printf \x27#%s is neither/' \
  test/layering.bats "has teeth"

# The decision [87] wrote down rather than inherited, as a line that can be taken
# away: `layering_upward` is the one rule that stays on the libs, because an entry
# point sits under no loop and `init.sh` names `loop_preflight` on purpose.
mutation "87 the rule about the loop is pointed at the entry points too" "$LAYERING" \
  's/\$\(layering__zone "\$root" lib\)/\$(layering__zone "\$root" any)/' \
  test/layering.bats "has teeth"

mutation "87 the planted pack no longer carries the third entry point" "$LAYERING" \
  's/  cp "\$RALPH_PACK_ROOT\/init.sh" "\$dest\/init.sh"\n//' \
  test/layering.bats "has teeth"

mutation "87 the third entry point is planted with nothing to find in it" "$LAYERING" \
  's/probe_init_reaches_in\(\) \{ gate__scope_guard x y z; \}\n//' \
  test/layering.bats "has teeth"

# ── [90] the rule reaches the form the prose is actually written in ──────────
#
# Ten entries on a test file, and the shape is [61]'s entry above grown a size:
# what the guarantee is made of *is* the check, and here the check is a quoting
# state machine. So the entries split in two. Four remove a piece of the state
# machine and are witnessed by **the delivered pack itself** — take the escape,
# the single quote, the comment or the heredoc body away and the pack lights up
# with hundreds of findings that are all false, which is the failure mode this
# rule was written to avoid rather than a rule that misses something. The rest
# remove a piece of the report or of the plant, and are witnessed by the planted
# pack. An entry set that only ever made the rule blind would be satisfied by a
# rule that reports nothing; one that only ever made it loud would be satisfied
# by a rule that reports everything.

mutation "90 a backtick a double-quoted string will run is not looked for" "$LAYERING" \
  's/            if \(c == "`"\) \{ say\("inside a double-quoted string"\); i\+\+; continue \}\n//' \
  test/layering.bats "has teeth"

mutation "90 a backtick in a bare word is not looked for" "$LAYERING" \
  's/          if \(c == "`"\) \{ say\("in an unquoted word"\); i\+\+; continue \}\n//' \
  test/layering.bats "has teeth"

# The two forms that fix the defect, one entry each: a rule reporting either is a
# rule that gets worked around. Both are red on the planted pack *and* on the
# delivered one, which is the measure of how much prose the escape carries — 52
# sites, 30 of them in the installer.
mutation "90 the escape that keeps prose out of a double-quoted string is read as the defect" "$LAYERING" \
  's/          if \(c == BS\) \{ i \+= 2; continue \}\n//' \
  test/layering.bats "has teeth"

mutation "90 a single-quoted string is read as code" "$LAYERING" \
  's/          if \(c == SQ\) \{ depth\+\+; stack\[depth\] = "S"; i\+\+; continue \}\n//' \
  test/layering.bats "has teeth"

# The boundary, four entries, each witnessed by the delivered pack. A quote has no
# delimiter, so every one of these is a way to lose the state and report the very
# lines the pack is written the way it is *because of*.
mutation "90 the quoting state does not survive the line that opened it" "$LAYERING" \
  's/        said = 0; n = length\(line\); i = 1/        said = 0; depth = 1; n = length(line); i = 1/' \
  test/layering.bats "double-quoted string"

mutation "90 a substitution does not reopen the quoting inside a double-quoted string" "$LAYERING" \
  's/            if \(c == "\$" && substr\(line, i \+ 1, 1\) == "\("\) \{ depth\+\+; stack\[depth\] = "U"; i \+= 2; continue \}\n//' \
  test/layering.bats "double-quoted string"

mutation "90 a comment is read as code" "$LAYERING" \
  's/if \(c == "#" && .*\) break/if (0) break/' \
  test/layering.bats "double-quoted string"

mutation "90 a heredoc body is read as code" "$LAYERING" \
  's/        if \(inbody\) \{\n/        if (0) {\n/' \
  test/layering.bats "double-quoted string"

# And the two ways the answer stops meaning anything without a single finding
# changing: a file the machine could not read to the end coming back clean, and a
# boundary planted with nothing on its far side.
mutation "90 a file the rule could not read to the end comes back clean" "$LAYERING" \
  's/        if \(depth != 1\)\n/        if (0)\n/' \
  test/layering.bats "has teeth"

mutation "90 a boundary is planted with no violation on its far side" "$LAYERING" \
  's/probe_multiline_program\(\) \{(?:.|\n)*?\n\}\n//' \
  test/layering.bats "has teeth"

# ── [86] the prose the installer deposits is asked of the pack ───────────────
#
# Six entries, in three pairs pointed in opposite directions. The list of sealed
# paths can go wrong by being short and by being long, so there is one of each;
# and a list that is *right today* is not a derivation, so a third entry freezes
# it at today's twelve — green on the equality, red on the copy of the pack that
# seals a thirteenth. The tracker half is the same shape: one entry takes the
# backend out of the sentence, one provisions the directory the sentence says is
# not there, one makes the console and the block two rewritings again.

mutation "86 the block drops a path the pack seals" "$INIT" \
  's/paths="\$\(gate_sealed_paths\)"/paths="\$(gate_sealed_paths | tail -n +2)"/' \
  test/install.bats "the ones the pack seals"

mutation "86 the block names a path the pack does not seal" "$INIT" \
  's/paths="\$\(gate_sealed_paths\)"/paths="\$(gate_sealed_paths; printf "%s\\n" docs)"/' \
  test/install.bats "the ones the pack seals"

# The one that tells a derivation from a list that happens to be right: the
# twelve paths of the day, spelt out. The equality above stays green on it, which
# is the point — what goes red is the pack that seals a thirteenth.
mutation "86 the sealed list is retyped instead of asked of the pack" "$INIT" \
  's!paths="\$\(gate_sealed_paths\)" \|\| return 1!paths="\$(printf "%s\\n" ".claude/settings.local.json" ".claude/settings.json" "CLAUDE.md" "CLAUDE.local.md" ".mcp.json" "LEARNINGS.md" "learning-records" ".claude/agents" ".claude/commands" ".claude/skills" ".claude/hooks" ".claude/ralph.config.sh")" || return 1!' \
  test/install.bats "reaches the block with nobody editing"

mutation "86 the paragraph the block deposits ignores the backend" "$INIT" \
  's/\$\(init_tracker_prose "\$backend" "\$feature"\)/\$(init_tracker_prose local "\$feature")/' \
  test/install.bats "not told its tickets are markdown files"

mutation "86 the issues directory is provisioned for a forge-backed project" "$INIT" \
  's!      return 0\n      ;;\n  esac\n  mkdir -p "\$INIT_TARGET/.scratch/\$feature/issues"!      ;;\n  esac\n  mkdir -p "\$INIT_TARGET/.scratch/\$feature/issues"!' \
  test/install.bats "not told its tickets are markdown files"

mutation "86 the console and the block are two rewritings of one fact" "$INIT" \
  's!init__note "\$\(init_tracker_prose "\$\(init__run_value TRACKER_BACKEND\)" "\$\(init__run_value FEATURE\)"\)"!init__note "Issues and specs are markdown under .scratch/<feature>/."!' \
  test/install.bats "the sentence the operator was shown"

# ── [88] the rules of the prompt come from the modules that keep them ────────
#
# Four rules, one of them derived until this ticket and three typed. What makes
# these entries worth reading together is the *direction* of the defect they
# remove: a typed sentence is not wrong because it drifts away from the control,
# it is wrong because nothing reddens while it does. So the witness is a run —
# one session stages a ticket and the feature spec, and what left the index is
# compared with the name the prompt gave.

# The wiring, both halves. A prompt with no tracker rule at all, and a prompt
# that keeps its own copy of one: the second is the entry that tells a derivation
# from a sentence that happens to be right today.
mutation "88 the loop stops asking for the tracker rule" "$LOOP" \
  's/^    "\$\(tracker_session_rule\)" \\\n//m' \
  test/loop-happy-path.bats "takes out of the index"

mutation "88 the prompt keeps its own copy of the tracker rule" "$LOOP" \
  's/^    "\$\(tracker_session_rule\)" \\$/    \x27- Never stage or commit the tracker (.scratch\/), which is the loop own state.\x27 \\/m' \
  test/loop-happy-path.bats "takes out of the index"

mutation "88 the loop stops asking for the write-surface rule" "$LOOP" \
  's/^    "\$\(gate_session_rule\)" \\\n//m' \
  test/loop-happy-path.bats "pointers to the rest"

# The control moving under a sentence that stays put, which is the whole of what
# a derived sentence buys: de-index the feature directory instead of the tickets
# and the run takes out of the index a path the prompt named as a dead zone.
mutation "88 the de-index is wider than the name the prompt gives" "$TRACKER" \
  's!  proc_git -C "\$root" reset -q -- "\$dir" 2>/dev/null!  proc_git -C "\$root" reset -q -- "\$\{dir%/\*\}" 2>/dev/null!' \
  test/loop-happy-path.bats "takes out of the index"

# And the half [24] asks for: a zone that cannot be closed is named at every
# turn, so a sentence that stops naming it is the defect and not a tidier prompt.
mutation "88 the rule stops naming the zone it does not cover" "$TRACKER" \
  's/ \\\n    \x27- Nothing else under \x60\x27"\$feature"\x27\/\x60 is covered by either of those two\.\x27 \\\n.*?\x27  Leave them alone — no control here would notice\.\x27\n/\n/s' \
  test/loop-happy-path.bats "takes out of the index"

# A backend with no sentence of its own is handed no rule at all, where the
# interface owes it the half `snapshot_restore` keeps on every backend ([73]).
mutation "88 a backend with no sentence of its own loses the rule" "$TRACKER_IFACE" \
  's/^tracker_session_rule\(\) \{/tracker_session_rule() { tracker__dispatch session_rule 2>\/dev\/null; return 0;/m' \
  test/tracker-local.bats "sentence of its own"

# The rule with no list to derive, from both sides: the guard reading another
# field, and the sentence retyping the one it reads.
mutation "88 the scope-guard reads a field the prompt does not name" "$GATE" \
  's/declared="\$\(tracker_field "\$1" "\$GATE_SURFACE_FIELD" 2>\/dev\/null\)"/declared="\$(tracker_field "\$1" "Surface" 2>\/dev\/null)"/' \
  test/gate.bats "field the prompt names"

mutation "88 the sentence retypes the field instead of asking for it" "$GATE" \
  's/\x27"\$GATE_SURFACE_FIELD"\x27:/Surface:/' \
  test/gate.bats "field the prompt names"

# The same operation on the transport where the local backend's sentence would be
# a fiction. A forge that stops answering it falls back on the dispatcher's own
# admission, which [18]'s census is the one to refuse: every routed operation is
# answered by all three shipped backends.
mutation "88 a forge stops answering the session rule" "$GITHUB" \
  's/^tracker_github_session_rule\(\) \{ forge_session_rule github; \}\n//m' \
  test/tracker-remote.bats "every operation the dispatcher routes"

mutation "88 the forge rule tells a session the tracker is here to stage" "$FORGE" \
  's/    \x27- There is nothing of this tracker in this repository to stage or commit\. The\x27 \\\n    \x27  tickets of this project are issues of the \x60\x27"\$flavour"\x27\x60 repository named by\x27 \\\n    \x27  \x60TRACKER_REPO\x60, and no tree of this repository holds them\.\x27 \\\n//' \
  test/tracker-remote.bats "names no index to keep out of"

# The layout the sentence names, retyped instead of asked of the one author of
# it — the [86] shape, on the file a session really can write here ([77]).
mutation "88 the forge rule retypes the sidecar it names" "$FORGE" \
  's/  sidecar="\$\(forge_sidecar_path\)" \|\| return 1/  sidecar=".scratch\/somewhere-else\/.forge-claims"/' \
  test/tracker-remote.bats "names no index to keep out of"

# ── [89] the pack's own namespace, censused ──────────────────────────────────

# Thirteen entries, because what the hermetic environment is made of *is* the
# check. Until this ticket `harness__clear_env` wiped sixty-four config keys
# derived from the `.example` and six pack globals typed by hand out of a hundred
# and forty-nine; the rule holding the other hundred and forty-three was a
# sentence in [40] that nothing read.
#
# The census has four ways to lie and each gets an entry: the zone it walks, the
# names it keeps, the three forms it reads them in, and the key it is cached
# under. Then the thing the census is *for*, which is a separate way to be wrong:
# deriving it and not wiping it.
#
# The paired witness for the run entries is the same suite with nothing exported
# — `an exported config key does not leak in` drives the identical two-ticket run
# without a `RALPH_` variable in sight, and stays green under every entry here.
# Without it, an entry that merely broke the run would read exactly like one that
# proved a leak.

mutation "89 the census is derived and then nobody wipes it" "$HARNESS" \
  's/  for key in \$\(harness_pack_globals\); do\n    unset "\$key"\n  done\n//' \
  test/smoke.bats "exported RALPH_"

mutation "89 the zone of the census stops at .claude, as the old glob did" "$HARNESS" \
  's!  find "\$root" \\\n!  find "\$root/.claude" \\\n!' \
  test/smoke.bats "census of the pack"

mutation "89 only RALPH_ counts as a global the pack makes for itself" "$HARNESS" \
  's/    pat="\$pat\|\^\$\{mod\}_"\n//' \
  test/smoke.bats "census of the pack"

mutation "89 the census stops reading expansions" "$HARNESS" \
  's/^harness__globals_read\(\) \{/harness__globals_read() { return 0;/m' \
  test/smoke.bats "census of the pack"

mutation "89 the census reads assignments with the prose still in them" "$HARNESS" \
  's/^harness__globals_written\(\) \{/harness__globals_written() { return 0;/m' \
  test/smoke.bats "census of the pack"

mutation "89 a command prefix mid-line is not read as an assignment" "$HARNESS" \
  's/^harness__globals_prefixed\(\) \{/harness__globals_prefixed() { return 0;/m' \
  test/smoke.bats "census of the pack"

# Not tidiness: three sources match none of the three passes, and errexit turns a
# pipeline that found nothing into a walk that stops at the fourth file and
# reports success. Twenty-one names out of a hundred and forty-nine, silently.
#
# Two entries and not three, and the third is the one that taught the lesson: the
# same edit on the first pass came back VACUOUS, because that pipeline ends on `tr`
# and `tr` succeeds on empty input. A clause that cannot fail is not a guarantee,
# and the honest thing was to say so where it is written rather than keep an entry
# that proves the suite notices a harmless edit.
mutation "89 an empty assignment pass ends the walk" "$HARNESS" \
  's/\|\| true\n\}\n\n# An assignment whose value starts/\n}\n\n# An assignment whose value starts/' \
  test/smoke.bats "census of the pack"

mutation "89 an empty command-prefix pass ends the walk" "$HARNESS" \
  's/\[A-Z0-9_\]\*="\?\\\$\x27 \|\n    grep -oE \x27\[A-Z\]\[A-Z0-9_\]\*\x27 \|\| true/[A-Z0-9_]*="?\\\$\x27 |\n    grep -oE \x27[A-Z][A-Z0-9_]*\x27/' \
  test/smoke.bats "census of the pack"

mutation "89 the key the census is cached under is blind to the installer" "$HARNESS" \
  's/find \.claude init\.sh test\/fixtures/find .claude test\/fixtures/' \
  test/smoke.bats "cached under sees"

# The five names that preserved an inherited value at `source`, one entry each.
# They are the reason the sentence in [40] was not a rule: it described what
# `loop.sh` does, and these are libs.
mutation "89 a lib keeps the retro state directory a shell exported" "$RETRO" \
  's/^RALPH_RETRO_STATE=\x27\x27$/RALPH_RETRO_STATE="\$\{RALPH_RETRO_STATE:-\}"/m' \
  test/smoke.bats "assigned before it is read"

mutation "89 a lib keeps the receipt flag a shell exported" "$RECEIPT" \
  's/^RALPH_RECEIPT=\x27\x27$/RALPH_RECEIPT="\$\{RALPH_RECEIPT:-\}"/m' \
  test/smoke.bats "assigned before it is read"

mutation "89 a lib keeps the silenced findings a shell exported" "$TRACKER_IFACE" \
  's/^RALPH_TRACKER_SAID=\x27\x27$/RALPH_TRACKER_SAID="\$\{RALPH_TRACKER_SAID:-\}"/m' \
  test/smoke.bats "assigned before it is read"

mutation "89 a lib keeps the spec witness a shell exported" "$PLAYTHROUGH" \
  's/^RALPH_PLAYTHROUGH_SPEC=\x27\x27$/RALPH_PLAYTHROUGH_SPEC="\$\{RALPH_PLAYTHROUGH_SPEC:-\}"/m' \
  test/smoke.bats "assigned before it is read"

mutation "89 a lib keeps the opened list a shell exported" "$PLAYTHROUGH" \
  's/^RALPH_PLAYTHROUGH_OPENED=\x27\x27$/RALPH_PLAYTHROUGH_OPENED="\$\{RALPH_PLAYTHROUGH_OPENED:-\}"/m' \
  test/smoke.bats "assigned before it is read"

# ── [93] the cached template, as an entry of trust of the suite ──────────────
#
# Every entry here names the same thing from a different side: what the suite is
# built out of comes from `$TMPDIR`, under a name that is the content of the
# pack, and until this ticket nothing compared it back. The pass of 22/09/2026
# measured the whole chain — a lib of the tree gutted, a clean copy of the
# template dropped under the new key, the suite green on `1 tests, 0 failures`.

mutation "93 the cached template is taken on trust" "$HARNESS" \
  's/^harness__template_verify\(\) \{/harness__template_verify() { return 0;/m' \
  test/smoke.bats "not the pack of this tree"

mutation "93 the seal of a template reads its names and not its files" "$HARNESS" \
  's/    cat "\$\{paths\[\@\]\}" 2>\/dev\/null\n//' \
  test/smoke.bats "not the pack of this tree"

# The refusal has to name something a reader can open: the seals say *that* the
# two sides differ and never *which* file does.
mutation "93 the refusal does not say which file" "$HARNESS" \
  's/^harness__import_diff\(\) \{/harness__import_diff() { return 0;/m' \
  test/smoke.bats "not the pack of this tree"

# `loop.sh` sources `lib/*.sh` in lexical order, so a file that rode in on the
# template is a module of the pack in every test of the suite.
mutation "93 what rides in on a template is not counted" "$HARNESS" \
  's/  if \[ "\$listed" != "\$found" \]; then/  if false; then/' \
  test/smoke.bats "does not name cannot ride in"

# The one file of the template that is generated and not copied, so the one file
# no source of the repository can be compared against.
mutation "93 the config of a template is not compared back" "$HARNESS" \
  's/  if ! cmp -s "\$sandbox\/ralph.config.sh" "\$project\/.claude\/ralph.config.sh"; then/  if false; then/' \
  test/smoke.bats "config in a cached template"

# What a run rolls back to is `HEAD`, and a lib kept in the commit and absent
# from the tree is a difference no listing of the tree can show.
mutation "93 what a template commits is not looked at" "$HARNESS" \
  's/  if \[ -n "\$dirty" \]; then/  if false; then/' \
  test/smoke.bats "commits is what it holds"

# A cache compared back against its source has to be a cache of that source
# alone. This was true and unnoticed: no test asks for another feature.
mutation "93 the template takes the feature of whichever test built it" "$HARNESS" \
  's/  set_config FEATURE "\$RALPH_TEMPLATE_FEATURE"/  set_config FEATURE "\$RALPH_TEST_FEATURE"/' \
  test/smoke.bats "not of the test that built it"

# The quoting the comparison leans on: the config is written twice per test now,
# once into the template and once into the sandbox it is compared against.
mutation "93 a config value with a quote in it is eaten" "$HARNESS" \
  's/^harness__quote\(\) \{/harness__quote() { printf "\x27%s\x27" "\$1"; return 0;/m' \
  test/smoke.bats "quotes a value"

# ── [94] a branch's second answer, and where it travels ──────────────────────
#
# [92] took the *verdicts* out of the gate's temporary directory and stopped
# there. Three answers were still read out of that directory by the shell that
# forked the branches, after the branches were gone — the kind of overflow, the
# coverage line, the refusal posture of a lens — and two of them decide more than
# a colour: the retry budget of a ticket, and whether the iteration is billed.
#
# Every entry below either puts one of the three back on a file, or takes away the
# one thing that makes the descriptor a guarantee: that nothing the pack `exec`s
# outside itself is holding it.

mutation "94 the gate reads the kind of overflow out of a file again" "$GATE" \
  's/    RALPH_GATE_SCOPE_CLASS="\$\(gate_noted scope class\)" \|\|\n      RALPH_GATE_SCOPE_CLASS=""/    if [ -f "\$dir\/scope.class" ]; then\n      RALPH_GATE_SCOPE_CLASS="\$(cat "\$dir\/scope.class")"\n    fi/' \
  test/gate.bats "kind of overflow a branch found"

mutation "94 a branch's class never leaves the branch" "$GATE" \
  's/  if \[ -n "\$class" \]; then\n    gate_note class "\$class" \|\| true\n  fi\n//' \
  test/gate.bats "class a branch really measured does arrive"

mutation "94 the notes of a fan are never taken" "$GATE" \
  's/^  gate__notes_take\n  return 0\n}/  return 0\n}/m' \
  test/gate.bats "class a branch really measured does arrive"

# Re-aimed by [103], with its two siblings below ("the prompt of a lens", "the
# evidence is in a place again"): the three channels are opened, unlinked and
# checked by one function now, so the three entries take the same unlink away and
# each names its own module's test — one guarantee per channel, one line that
# carries them all ([101]'s shape). The check of [103] refuses a file that kept its
# name too, which is why these tests ask for the name and not for the refusal: the
# channel is refused either way, and what is left in the directory is the finding.
mutation "94 the file a fan answers on keeps its name" "$PROC" \
  's/^  rm -f "\$file"\n  if ! proc__channel_alone/  if ! proc__channel_alone/m' \
  test/gate.bats "file a fan answers on has no name"

# Anchored on the function and not on its first guard, and the reason is a VACUOUS
# this entry earned on its first try: three things in series refuse an unusable
# directory — the guard, the `mktemp` in it, and the `exec` after that — so taking
# any one of them away leaves the refusal standing. What the guarantee is, is that
# `gate__notes_open` never claims to have opened a channel it did not.
mutation "94 a channel that was never opened reports success" "$GATE" \
  's/^gate__notes_open\(\) \{/gate__notes_open() { GATE_NOTES=""; return 0;/m' \
  test/gate.bats "channel that cannot be opened"

mutation "94 a note is as long as it likes" "$GATE" \
  's/^  \[ "\$\{#value\}" -le "\$GATE_NOTE_MAX" \] \|\| return 1\n//m' \
  test/gate.bats "write on it at once"

mutation "94 a note keeps the newlines it was handed" "$GATE" \
  's/  value="\$\{value\/\/\$.\\n.\/ \}"\n  value="\$\{value\/\/\$.\\r.\/ \}"\n//' \
  test/gate.bats "note exists only inside a branch"

mutation "94 a note can be written from outside a branch" "$GATE" \
  's/^  \[ -n "\$\{GATE_BRANCH_NAME:-\}" \] \|\| return 1\n//m' \
  test/gate.bats "note exists only inside a branch"

mutation "94 the coverage line comes back off a file again" "$GATE" \
  's/  zone="\$\(gate_noted lang zone\)" \|\| return 0/  zone="\$(cat "\$\{TMPDIR:-\/tmp\}"\/ralph-gate.*\/lang.zone 2>\/dev\/null | tail -1)"; [ -n "\$zone" ] || return 0/' \
  test/gate.bats "coverage line of the language gate comes off"

mutation "94 the language branch says nothing about what it covered" "$LANGLIB" \
  's/^    gate_note zone "\$zone" \|\| true\n//m' \
  test/lang.bats "the exemption is counted"

# "94 the gate reopens a lens's stream after its branch is gone" — **retired by
# [97]**, for the reason the [43] entry beside the watchdog is: the stream has no
# name after its branch, nor before its session, so there is no file for a parent
# to reopen, and the edit would have the gate read its own stdin. The test it aimed
# at still runs, its survivor looking for the stream under any name made from the
# old one; what keeps a stream out of a stranger's reach is `97 …` below.

mutation "94 a refused lens never gets its posture out of its branch" "$LENSES_LIB" \
  's/  if posture="\$\(session_stream \| lenses__refused_posture "\$verdict"\)"; then\n    gate_note posture "\$posture" \|\| true\n  fi\n//' \
  test/gate.bats "lens the API really refused still gives the ticket back"

# Re-aimed by [101], and not for the usual reason. These two removed
# `gate_notes_shut` from the command branch and from the lens's spawn, and they were
# `ok` — the tests found 9 and 8 open without it and closed with it — on a pack
# whose command and lens held the note channel's write end on another number all
# along: the shut closed by a redirection on a function call, and bash kept a copy.
# The shut is gone. What holds the guarantee now is the bare `exec` at the two
# points where a program the pack did not write is started, which closes every
# channel at once, so these two and [96]'s below share their edits and name
# different tests: one guarantee per channel, one place that keeps them all.
mutation "94 the project's test command keeps the channel open" "$PROC" \
  's/    proc_exec_bare bash -c "\$cmd"/    exec bash -c "\$cmd"/' \
  test/gate.bats "test command is not handed the channel"

mutation "94 a lens's session keeps the channel open" "$SESSION" \
  's/DISABLE_AUTO_COMPACT=1 proc_exec_bare claude/DISABLE_AUTO_COMPACT=1 claude/' \
  test/gate.bats "review lens's session is not handed"

mutation "94 the prompt of a lens keeps its name" "$PROC" \
  's/^  rm -f "\$file"\n  if ! proc__channel_alone/  if ! proc__channel_alone/m' \
  test/lenses.bats "no name for another process to rewrite"

# Re-anchored by [111]: the lens's own channel is gone, and the branch hands the
# text to `session_spawn`. What the entry still removes is the question reaching
# the judge at all.
mutation "94 a lens is spawned without the question its branch wrote" "$LENSES_LIB" \
  's/  session_spawn "\$prompt" "\$stream" \$\(lenses_posture\) \|\| rc=\$\?/  session_spawn "" "\$stream" \$(lenses_posture) || rc=\$?/' \
  test/lenses.bats "handed the diff, not just the names"

# ── [96] where the audit receipt is assembled ────────────────────────────────
#
# The document a human reads *instead of* what happened. Four of these remove a
# guarantee by putting the evidence back somewhere a process can reach it, and the
# fifth removes the channel that makes the strong version possible at all: without
# it eleven of this pack's own sentences — the ones written from a command
# substitution, measured over the suite as 24 writes of 5952 — never reach a
# document, which is [45] and [70] undone one layer down.

mutation "96 the evidence is in a place again" "$PROC" \
  's/^  # Before a byte is written, and that is the order rather than a tidy-up: a record\n  # that reached a named file was reachable, and no later unlink takes that back\.\n  rm -f "\$file"\n//m' \
  test/receipt.bats "workspace to forge"

# Re-aimed by [101], for the reason written above the two [94] entries.
mutation "96 the judged session is handed the channel" "$SESSION" \
  's/DISABLE_AUTO_COMPACT=1 proc_exec_bare claude/DISABLE_AUTO_COMPACT=1 claude/' \
  test/receipt.bats "judged session is not handed"

mutation "96 the project's test command is handed it" "$PROC" \
  's/    proc_exec_bare bash -c "\$cmd"/    exec bash -c "\$cmd"/' \
  test/receipt.bats "test command is not handed it either"

mutation "96 a sentence written a level down never arrives" "$RECEIPT" \
  's/^receipt__put\(\) \{/receipt__put() { [ "\${BASH_SUBSHELL:-0}" = "\${RECEIPT_LEVEL:-}" ] || return 0;/m' \
  test/capability.bats "under the run is named on the receipt"

mutation "96 the document does not say where it was assembled" "$RECEIPT" \
  's/Assembled nowhere a name reaches/Assembled by this run/' \
  test/receipt.bats "says where it was assembled"

# ── [101] a program the pack did not write holds nothing above stderr ────────
#
# The primitive and its two callers. The first three entries are the hole itself,
# at each of the places it can come back: the close taken out, the close narrowed to
# the numbers this pack opens — which is exactly the shape that shipped in [94] and
# [96], since the copies bash keeps are allocated from 10 up — and the command fork
# going back to a plain `exec`. The unit tests carry the high channel and the copy
# on purpose: no descriptor this pack opens today is above 9, so only a test that
# stages one can tell 255 from 9, and [98] is the ticket that opens one.

mutation "101 a program is exec'd holding everything its caller held" "$PROC" \
  's/^  eval "exec \$PROC__ABOVE_STDERR"\n//m' \
  test/proc.bats "bare holds nothing above stderr"

mutation "101 the close stops at the numbers this pack opens" "$PROC" \
  's/\{3\.\.255\}/{3..9}/' \
  test/proc.bats "bare holds nothing above stderr"

mutation "101 a command line is exec'd holding its caller's descriptors" "$PROC" \
  's/    proc_exec_bare bash -c "\$cmd"/    exec bash -c "\$cmd"/' \
  test/proc.bats "holds nothing above stderr either"

# `$!` is what the monitor, the collection and the deadline of a session are aimed
# at. A primitive that ran the program as a child instead of becoming it would
# close the descriptors just as well and hand them the pid of a shell.
mutation "101 the background child runs the program instead of becoming it" "$PROC" \
  's/^  exec "\$@"\n\}/  "\$@"\n}/m' \
  test/proc.bats "exec'd bare in the background"

mutation "101 the canary's sessions hold the pack's descriptors" "$SESSION" \
  's/DISABLE_AUTO_COMPACT=1 proc_exec_bare claude/DISABLE_AUTO_COMPACT=1 claude/' \
  test/canary.bats "nothing the pack launches"

# The receipt says what it does not hold in the same breath as what it does ([24]),
# and the sentence that claimed only the strong half is what [96] was opened for.
mutation "101 the document claims more than was closed" "$RECEIPT" \
  's/(?:,| —) with the exceptions this run did not close:[^\n]*after that check as before it\./. /' \
  test/receipt.bats "says where it was assembled"

mutation "96 the document keeps the claim and drops the reservation" "$RECEIPT" \
  's/^  printf .One source above is written by what it quotes.*\n//m' \
  test/receipt.bats "says where it was assembled"

# ── [102] the hooks git runs for this pack ───────────────────────────────────
#
# Two halves held by two different things: the hook *directory* by a token every
# git of the run carries in its environment, a *configured* hook by [46]'s list.
# The token is given back, exactly as the operator had it, to what the pack did not
# write — three places, one entry each.

# The decisive case: a run whose shells never turned the hooks off.
mutation "102 the run's git reads the hook directory a session writes" "$LOOP" \
  's/^  proc_git_hooks_off$/  :/m' \
  test/canary.bats "common git directory"

# Where it is turned off, which is the guarantee's other half: before the first
# git of the run, which is in the preflight. (The first version of this entry
# moved the line past `ralph_project_root` and came back VACUOUS: that function is
# a `cd` and a `pwd`, and the comment above the line said it was a `git`.)
mutation "102 the run's first git is started before the hooks are off" "$LOOP" \
  's/^  proc_git_hooks_off\n(.*?)^  loop_preflight \|\| loop__leave 2\n/\1  loop_preflight || loop__leave 2\n  proc_git_hooks_off\n/ms' \
  test/gate.bats "told it has no hook directory"

mutation "102 the drain's git reads the hook directory a session writes" "$HUMAN_LOOP" \
  's/^  proc_git_hooks_off$/  :/m' \
  test/human-loop.bats "every git the drain runs"

# A token git does not read: the mechanism is in place and turns nothing off.
mutation "102 the token names a key git ignores" "$PROC" \
  's/^PROC_GIT_HOOKS_OFF="\x27core\.hooksPath=/PROC_GIT_HOOKS_OFF="\x27core.ralphProbe=/m' \
  test/proc.bats "runs no hook from the common git directory"

# Set but not exported: a shell variable git never sees, whenever the operator had
# exported nothing.
mutation "102 the token never reaches git's environment" "$PROC" \
  's/^  export GIT_CONFIG_PARAMETERS\n  return 0\n\}/  return 0\n}/m' \
  test/proc.bats "runs no hook from the common git directory"

mutation "102 the operator's configuration is replaced by the token" "$PROC" \
  's/GIT_CONFIG_PARAMETERS="\$GIT_CONFIG_PARAMETERS \$PROC_GIT_HOOKS_OFF"/GIT_CONFIG_PARAMETERS="\$PROC_GIT_HOOKS_OFF"/' \
  test/proc.bats "keeps what the operator had already told git"

mutation "102 a program exec'd bare keeps the run's git environment" "$PROC" \
  's/^  eval "exec \$PROC__ABOVE_STDERR"\n  proc_git_hooks_given_back\n/  eval "exec \$PROC__ABOVE_STDERR"\n/m' \
  test/proc.bats "gets the operator's git environment back"

# The third state: a shell that turned nothing off has nothing on record, and
# "unset" would take away the value it was started with.
mutation "102 a shell that turned nothing off unsets the operator's value" "$PROC" \
  's/^    unset\) unset GIT_CONFIG_PARAMETERS ;;$/    *) unset GIT_CONFIG_PARAMETERS ;;/m' \
  test/proc.bats "turned nothing off gives nothing back"

mutation "102 the drain's session keeps the drain's git environment" "$SESSION" \
  's/^  \(\n    proc_git_hooks_given_back\n    DISABLE_AUTO_COMPACT=1 exec claude/  (\n    DISABLE_AUTO_COMPACT=1 exec claude/m' \
  test/human-loop.bats "every git the drain runs"

mutation "102 the successor inherits the run's git environment" "$SCHEDULER_LIB" \
  's/^        proc_git_hooks_given_back\n        printf/        printf/m' \
  test/scheduler.bats "operator's git environment"

# One key off [46]'s list, the edit a tidy-up would make: a configured hook is then
# watched by nothing, and the iteration's own snapshots run it.
mutation "102 a configured hook is off the watched list" "$GATE" \
  's/    \x27includeif\\\.\.\*\\\.path\x27 \\\n    \x27hook\\\.\.\*\x27\n/    \x27includeif\\..*\\.path\x27\n/' \
  test/gate.bats "a hook a session configures"

# ── [103] a channel nobody else holds ───────────────────────────────────────
#
# One opener for the three channels, and a question asked of `lsof` once the name
# is gone. The first two entries are the one the ticket asked for by name: the
# check taken away and the opening left intact, which is the code [96] shipped —
# the canary has to see it, and so does the unit test that stages a holder.

mutation "103 a channel is served whoever opened it in the instant it had a name" "$PROC" \
  's/^  if ! proc__channel_alone "\$fd" "\$back"; then\n    eval "exec \$fd>&- \$back<&-"\n    return 1\n  fi\n//m' \
  test/canary.bats "never served"

mutation "103 the shared opener serves a channel a stranger holds" "$PROC" \
  's/^  if ! proc__channel_alone "\$fd" "\$back"; then\n    eval "exec \$fd>&- \$back<&-"\n    return 1\n  fi\n//m' \
  test/proc.bats "opened in the instant it had a name is refused"

# Each answer of the listing, taken away alone. The holder that stays and writes
# nothing is seen by the `held` line and by nothing else.
mutation "103 a process holding the channel is not looked for" "$PROC" \
  's/^      for \(j = 1; j <= n; j\+\+\) if \(K\[j\] == K\[w\] && j != w && j != r\) print "held " P\[j\] " " F\[j\]\n//m' \
  test/proc.bats "opened in the instant it had a name is refused"

mutation "103 a byte written in that instant is served" "$PROC" \
  's/^      if \(S\[w\] != "0"\) print "written " S\[w\]\n//m' \
  test/proc.bats "a byte written into a channel"

mutation "103 a file that kept a name is served" "$PROC" \
  's/\{ print "unseen"; exit \}/exit/' \
  test/proc.bats "kept a name somewhere"

mutation "103 a fifo stands in for a channel" "$PROC" \
  's/^      if \(T\[w\] != "REG"\) \{ print "shape " T\[w\]; exit \}\n//m' \
  test/proc.bats "fifo put in place"

# A termination condition ([25]'s shape): opened write-only, a fifo nobody reads
# never lets the opener return. The test carries its own deadline, and its
# teardown kills what it started.
mutation "103 a fifo in place of the name hangs the opener" "$PROC" \
  's/"exec \$fd<>/"exec \$fd>/' \
  test/proc.bats "fifo put in place"

# Two things in series refuse a listing nobody answered — `silent` when it is
# empty, `unseen` when this shell is not in it — so this entry takes both: one alone
# leaves the other refusing, and that redundancy is written in the code rather than
# found here ([94]).
mutation "103 a check nobody could make reads as passed" "$PROC" \
  's/^      if \(n == 0\) \{ print "silent"; exit \}\n//m; s/\{ print "unseen"; exit \}/exit/' \
  test/proc.bats "nobody resolved a lister in"

mutation "103 a check runs whatever lsof PATH answers now" "$PROC" \
  's/proc_exec_bare "\$PROC_CHANNEL_LSOF" -w/proc_exec_bare lsof -w/' \
  test/proc.bats "the lsof the pilot resolved"

# The other direction: a check that refuses what it should serve is a night with
# no receipt and no gate, on a machine where nothing is wrong.
mutation "103 every channel is refused" "$PROC" \
  's/^    \x27\x27\) return 0 ;;\n//m' \
  test/proc.bats "nothing else holds is served"

mutation "103 a run without lsof starts all the same" "$LOOP" \
  's/^  proc_channel_preflight \|\| rc=1\n//m' \
  test/proc.bats "no lsof is refused before a session"

mutation "103 the preflight finds lsof where there is none" "$PROC" \
  's/^  \[ "\$PROC_CHANNEL_LSOF" = \x27-\x27 \] \|\| return 0\n/  return 0\n/m' \
  test/proc.bats "no lsof is refused before a session"

mutation "103 lsof is not on the list the witness watches" "$GATE" \
  's/basename dirname ps sleep uname lsof/basename dirname ps sleep uname/' \
  test/gate.bats "derived from the pack's source, not retyped"

# Each module going back to opening its own file, unchecked — the shape every one
# of them had until this ticket. One entry per module, because the guarantee is
# that each channel is asked about, not that the opener exists.
mutation "103 the receipt opens its channel without asking who holds it" "$RECEIPT" \
  's/  proc_channel_open "\$RECEIPT_CHANNEL_FD" "\$RECEIPT_CHANNEL_BACK" "\$file" \|\| return 1/  [ -n "\$file" ] && eval "exec \$RECEIPT_CHANNEL_FD<>\\"\\\$file\\" \$RECEIPT_CHANNEL_BACK<\\"\\\$file\\"" && rm -f "\$file" || return 1/' \
  test/receipt.bats "while it had a name is not opened"

mutation "103 the gate opens its notes without asking who holds them" "$GATE" \
  's/  proc_channel_open "\$GATE_NOTES_FD" "\$GATE_NOTES_BACK" "\$file"/  [ -n "\$file" ] && eval "exec \$GATE_NOTES_FD<>\\"\\\$file\\" \$GATE_NOTES_BACK<\\"\\\$file\\"" && rm -f "\$file"/' \
  test/gate.bats "while they had a name refuses to run"

# Re-anchored by [111]: the opener of a lens's prompt is `session_spawn`'s now.
mutation "103 a lens opens its prompt without asking who holds it" "$SESSION" \
  's/  if ! proc_channel_open "\$SESSION_PROMPT_FD" "\$SESSION_PROMPT_BACK" "\$file"; then/  if ! { [ -n "\$file" ] && eval "exec \$SESSION_PROMPT_FD<>\\"\\\$file\\" \$SESSION_PROMPT_BACK<\\"\\\$file\\"" && rm -f "\$file"; }; then/' \
  test/lenses.bats "while it had a name is not spawned"

# The lister, launched holding what the shell that asks holds. Written first as a
# note — "VACUOUS by construction, darwin's lsof closes what it inherits" — and
# then measured: the honest channel is refused three times out of three, held on
# 4 and 5 by a process of the listing itself. The bare exec carries the guarantee
# that nothing but a stranger is ever named.
mutation "103 the lister holds the channel it is asked about" "$PROC" \
  's/proc_exec_bare "\$PROC_CHANNEL_LSOF" -w/"\$PROC_CHANNEL_LSOF" -w/' \
  test/proc.bats "nothing else holds is served"

# ── [104] what git runs for this pack holds nothing of it ────────────────────
#
# The function left in place and the close taken out of it: git, and whatever its
# configuration makes it run, holds the shell's descriptors again. Asked of the
# unit, of a run where the operator's `~/.gitconfig` names the programs, and of the
# canary's sibling in flight — three populations, one edit, three entries, so that
# none of the three tests can be a lie the other two cover.
mutation "104 a git the pack runs holds the shell that ran it" "$PROC" \
  's/^    eval "exec \$PROC__ABOVE_STDERR"\n    exec git "\$\@"/    exec git "\$\@"/m' \
  test/proc.bats "out of configuration holds nothing of the shell"

mutation "104 the operator's configuration runs a program holding the iteration" "$PROC" \
  's/^    eval "exec \$PROC__ABOVE_STDERR"\n    exec git "\$\@"/    exec git "\$\@"/m' \
  test/receipt.bats "operator's git configuration names holds nothing"

mutation "104 a hook a session configures holds its sibling in flight" "$PROC" \
  's/^    eval "exec \$PROC__ABOVE_STDERR"\n    exec git "\$\@"/    exec git "\$\@"/m' \
  test/canary.bats "holds nothing of a sibling iteration in flight"

# The list itself, emptied where it is built: both closers then close nothing.
mutation "104 the list of what is closed above stderr is empty" "$PROC" \
  's/^printf -v PROC__ABOVE_STDERR .*$/PROC__ABOVE_STDERR=""/m' \
  test/proc.bats "out of configuration holds nothing of the shell"

# The one thing `proc_exec_bare` does that this must not.
mutation "104 git is handed the operator's environment back, hook directory and all" "$PROC" \
  's/^    exec git "\$\@"/    proc_git_hooks_given_back\n    exec git "\$\@"/m' \
  test/proc.bats "keeps the token, its status"

# Call sites, each a different reason a census exists: the pilot's own git, a gate
# snapshot that refreshes an index under the iteration's channels, and a git inside
# an unquoted heredoc — the shape the lexer could not see until this ticket. [108]
# took that heredoc out of the pack (it was a list the pack walked, and a heredoc is
# a named file under /var/tmp); the git is in a substitution inside the argument of
# `proc_lines` now, which the lexer reads as it reads any double-quoted string. The
# lexer's reading of heredoc bodies keeps its own entries, a few lines down.
mutation "104 the pilot makes a worktree with a bare git" "$CONCURRENCY" \
  's/if ! \(cd "\$root" && proc_git worktree add/if ! (cd "\$root" \&\& git worktree add/' \
  test/gate.bats "goes through the one function that hands it nothing"

mutation "104 a gate snapshot runs git bare under the iteration's channels" "$GATE" \
  's/diag="\$\(LC_ALL=C GIT_INDEX_FILE="\$index" proc_git add -A --ignore-errors 2>&1/diag="\$(LC_ALL=C GIT_INDEX_FILE="\$index" git add -A --ignore-errors 2>\&1/' \
  test/receipt.bats "operator's git configuration names holds nothing"

mutation "104 a git inside a substitution an argument carries runs bare" "$GATE" \
  's/^  proc_lines "\$\(proc_git -c core\.quotePath=false diff-tree -r --name-status/  proc_lines "\$(git -c core.quotePath=false diff-tree -r --name-status/m' \
  test/gate.bats "goes through the one function that hands it nothing"

# The lexer the census reads through, and the two halves of what it now reads.
mutation "104 the lexer drops what an unquoted heredoc runs" "test/gate.bats" \
  's/    if \(hquoted\) next\n    line = bodysubs\(line\)\n    if \(line == ""\) next\n/    next\n/' \
  test/gate.bats "the lexer reads what an unquoted heredoc runs"

mutation "104 the lexer reads a quoted heredoc as if it ran" "test/gate.bats" \
  's/    if \(hquoted\) next\n//' \
  test/gate.bats "the lexer reads what an unquoted heredoc runs"

# The zone the census leaves out, and what keeps it: the installer opens nothing.
mutation "104 the installer opens a descriptor of its own" "$INIT" \
  's/^init_tree_preflight\(\) \{\n/init_tree_preflight() {\n  exec 9>\/dev\/null\n/m' \
  test/gate.bats "goes through the one function that hands it nothing"

# ── [110] what git runs for this pack reads nothing of the caller's stdin ─────
#
# `proc_git`'s `/dev/null`, asked of the unit and of a night given a stdin of its
# own. Then the one git this pack feeds: its stdin kept, its closes, the flag that
# takes away the launch sharing its pipe, and the census of who may feed git at all
# — each clause by an edit of its own, since the census answers four questions.
mutation "110 a program git launches reads the caller's stdin" "$PROC" \
  's/^    exec git "\$\@" <\/dev\/null$/    exec git "\$\@"/m' \
  test/proc.bats "reads nothing of the caller's stdin"

mutation "110 a program git launches in a night reads the run's stdin" "$PROC" \
  's/^    exec git "\$\@" <\/dev\/null$/    exec git "\$\@"/m' \
  test/gate.bats "the witness of the pinned rules answers whole"

mutation "110 the fed git is handed nothing to read" "$PROC" \
  's/(proc_git_fed\(\) \{\n  \(\n    eval "exec \$PROC__ABOVE_STDERR"\n    exec git "\$\@")\n/$1 <\/dev\/null\n/' \
  test/proc.bats "keeps the token, its status"

mutation "110 the fed git is handed nothing, and the pinned rules hide nothing" "$PROC" \
  's/(proc_git_fed\(\) \{\n  \(\n    eval "exec \$PROC__ABOVE_STDERR"\n    exec git "\$\@")\n/$1 <\/dev\/null\n/' \
  test/gate.bats "an ignore rule written by the session does not hide"

mutation "110 the fed git holds the shell that ran it" "$PROC" \
  's/proc_git_fed\(\) \{\n  \(\n    eval "exec \$PROC__ABOVE_STDERR"\n/proc_git_fed() {\n  (\n/' \
  test/proc.bats "out of configuration holds nothing of the shell"

mutation "110 the witness's git reads an index, and starts what reads its pipe" "$GATE" \
  's/check-ignore --no-index --stdin/check-ignore --stdin/' \
  test/gate.bats "the witness of the pinned rules answers whole"

mutation "110 the witness is piped into a git that hands it /dev/null" "$GATE" \
  's/\| proc_git_fed check-ignore/| proc_git check-ignore/' \
  test/gate.bats "nothing feeds a git"

mutation "110 the pinned rules are asked through /dev/null, and hide nothing" "$GATE" \
  's/\| proc_git_fed check-ignore/| proc_git check-ignore/' \
  test/gate.bats "an ignore rule written by the session does not hide"

mutation "110 the fed git is called with nothing piped into it" "$GATE" \
  's/(  \[ -n "\$listing" \] \|\| return 0\n)(  # The one git of this pack that is fed)/$1  proc_git_fed rev-parse --git-dir >\/dev\/null 2>&1 || true\n$2/' \
  test/gate.bats "nothing feeds a git"

mutation "110 a second git is fed without saying what its pipe can lose" "$ROUTER" \
  's/    proc_git -c core\.quotePath=false ls-files --others --exclude-standard 2>\/dev\/null/    printf "" | proc_git_fed -c core.quotePath=false ls-files --others --exclude-standard 2>\/dev\/null/' \
  test/gate.bats "nothing feeds a git"

mutation "110 a file is redirected into a git that hands it /dev/null" "$ROUTER" \
  's/    proc_git -c core\.quotePath=false ls-files --others --exclude-standard 2>\/dev\/null/    proc_git -c core.quotePath=false ls-files --others --exclude-standard 2>\/dev\/null <"\$RALPH_DIR\/lib\/proc.sh"/' \
  test/gate.bats "nothing feeds a git"

# ── [105] the curl this pack runs holds nothing and reads nothing ────────────
#
# The two halves of `proc_curl`, each taken out alone. The descriptors, asked of
# the unit and of a whole remote night; the configuration, asked of the real curl
# at the unit, of the usage endpoint the pilot reads, and of every first argument
# a remote night handed curl. One edit, several populations, one entry each, so
# that no test can be a lie the others cover.
mutation "105 the pack's curl holds the shell that ran it" "$PROC" \
  's/\( proc_exec_bare curl -q "\$\@" \)/( exec curl -q "\$\@" )/' \
  test/proc.bats "a curl the pack runs holds nothing above stderr"

mutation "105 a remote night's curl holds the iteration's channels" "$PROC" \
  's/\( proc_exec_bare curl -q "\$\@" \)/( exec curl -q "\$\@" )/' \
  test/tracker-remote.bats "every curl a remote night runs holds nothing above stderr"

mutation "105 the pack's curl reads the configuration a session wrote" "$PROC" \
  's/proc_exec_bare curl -q "\$\@"/proc_exec_bare curl "\$\@"/' \
  test/proc.bats "reads no configuration a session could have written"

mutation "105 a session's ~/.curlrc answers the usage endpoint" "$PROC" \
  's/proc_exec_bare curl -q "\$\@"/proc_exec_bare curl "\$\@"/' \
  test/budget.bats "does not answer the usage endpoint for it"

mutation "105 a remote night's curl is not told to read nothing" "$PROC" \
  's/proc_exec_bare curl -q "\$\@"/proc_exec_bare curl "\$\@"/' \
  test/tracker-remote.bats "is told first to read no configuration"

# `-q` counts only as curl's first argument: written anywhere else it is a flag
# curl reads after the file it was meant to keep shut.
mutation "105 the switch is handed to curl where it no longer counts" "$PROC" \
  's/proc_exec_bare curl -q "\$\@"/proc_exec_bare curl "\$\@" -q/' \
  test/proc.bats "reads no configuration a session could have written"

# Call sites. The usage endpoint's two branches, each a bare curl again: one is
# held by the census, the other by the run that reads the endpoint. And the forge
# twice: through a bare call, which the canary holds end to end with the real curl
# and a `~/.curlrc` written by the session; and in the shape the site had before
# this ticket — `set -- curl …` then `"$@"` — which no census of command positions
# sees, and which is why this one reads the word wherever it is.
mutation "105 the usage endpoint is asked by a bare curl" "$BUDGET" \
  's/^    proc_curl -sS --max-time "\$BUDGET__REQUEST_SECONDS" \\\n      -H "User-Agent: \$\{USAGE_UA:-\}" \\\n      -H "Authorization/    curl -sS --max-time "\$BUDGET__REQUEST_SECONDS" \\\n      -H "User-Agent: \${USAGE_UA:-}" \\\n      -H "Authorization/m' \
  test/gate.bats "every curl this pack runs goes through"

mutation "105 the usage endpoint without a token is asked by a bare curl" "$BUDGET" \
  's/^  else\n    proc_curl -sS --max-time "\$BUDGET__REQUEST_SECONDS"/  else\n    curl -sS --max-time "\$BUDGET__REQUEST_SECONDS"/m' \
  test/budget.bats "does not answer the usage endpoint for it"

mutation "105 the forge is asked by a bare curl" "$FORGE" \
  's/^  proc_curl "\$\@" "\$url" 2>\/dev\/null/  curl "\$\@" "\$url" 2>\/dev\/null/m' \
  test/canary.bats "a ~/.curlrc the session writes puts no line in a remote receipt"

mutation "105 the forge builds its curl in an argument list again" "$FORGE" \
  's/^  set -- -sS --max-time "\$\{FORGE_TIMEOUT:-30\}" -X "\$method"/  set -- curl -sS --max-time "\${FORGE_TIMEOUT:-30}" -X "\$method"/m; s/^  proc_curl "\$\@" "\$url" 2>\/dev\/null/  "\$\@" "\$url" 2>\/dev\/null/m' \
  test/gate.bats "every curl this pack runs goes through"

# The exception the receipt named by name until [106] — the operator's token
# command — was retired with it: [106] closed it, and the document now claims it
# with its reason, which the `106 …` entry below holds.

# ── [106] a line of the configuration the pack evaluates ─────────────────────
#
# The three things `proc_eval_bare` does, each taken out alone, and each asked of
# every population that sees it: the unit, a remote night (the iteration), the
# pilot's budget check, the canary. Then the decision that it evaluates in a
# subshell rather than handing the line to `bash -c`, the two call sites, the
# census, and the receipt's sentence.
mutation "106 a line the pack evaluates holds the shell that evaluates it" "$PROC" \
  's/    eval "exec \$PROC__ABOVE_STDERR"\n    exec <\/dev\/null\n/    exec <\/dev\/null\n/' \
  test/proc.bats "a line of the configuration the pack evaluates holds nothing above stderr"

mutation "106 a remote night's token command holds the iteration's channels" "$PROC" \
  's/    eval "exec \$PROC__ABOVE_STDERR"\n    exec <\/dev\/null\n/    exec <\/dev\/null\n/' \
  test/tracker-remote.bats "a token command whose script the session rewrote holds nothing"

mutation "106 the usage token command holds and empties what the pilot holds" "$PROC" \
  's/    eval "exec \$PROC__ABOVE_STDERR"\n    exec <\/dev\/null\n/    exec <\/dev\/null\n/' \
  test/budget.bats "the usage token command holds nothing of the pilot"

mutation "106 a token script the session rewrote writes into a remote receipt" "$PROC" \
  's/    eval "exec \$PROC__ABOVE_STDERR"\n    exec <\/dev\/null\n/    exec <\/dev\/null\n/' \
  test/canary.bats "a token command whose script the session rewrote puts no line"

mutation "106 a line the pack evaluates reads its caller's stdin" "$PROC" \
  's/    exec <\/dev\/null\n    proc_git_hooks_given_back\n    eval "\$1"/    proc_git_hooks_given_back\n    eval "\$1"/' \
  test/proc.bats "reads none of its caller's stdin"

# Since [107] the night's line is forked by `proc_eval_bounded`, from a subshell,
# and bash gives such a fork `/dev/null` for stdin on its own: the closing above is
# one of two carriers there, and taking it alone left the night green (VACUOUS on
# the full run of 15/10/2026). So the night is asked with both gone — the closing,
# and the caller's stdin handed to the fork explicitly. And since [108] the loop
# that evaluates the line no longer has the list on stdin, so the test hands the run
# a finite stdin of its own: on `/dev/null` both entries below were VACUOUS on the
# full run of 16/10/2026 — the line drained nothing because there was nothing.
mutation "106 a remote token command drains the quarantine it is evaluated in" "$PROC" \
  's/    exec <\/dev\/null\n    proc_git_hooks_given_back\n    eval "\$1"/    proc_git_hooks_given_back\n    eval "\$1"/; s/      proc_eval_bare "\$line" 2>\/dev\/null\n    \) &\n/      proc_eval_bare "\$line" 2>\/dev\/null\n    ) <&0 &\n/' \
  test/tracker-remote.bats "drains nothing of the quarantine"

mutation "106 a line the pack evaluates is handed the pack's git environment" "$PROC" \
  's/    exec <\/dev\/null\n    proc_git_hooks_given_back\n    eval "\$1"/    exec <\/dev\/null\n    eval "\$1"/' \
  test/proc.bats "gets the operator's environment back"

# The decision with a price on each side: `bash -c` sees only what is exported,
# and a line may name the sealed configuration it was read out of.
mutation "106 a line the pack evaluates loses the configuration it was read out of" "$PROC" \
  's/    proc_git_hooks_given_back\n    eval "\$1"\n  \)/    proc_git_hooks_given_back\n    exec bash -c "\$1"\n  )/' \
  test/proc.bats "the pack's variables and functions"

# Call sites. Each back to the bare eval it was, asked of the run that decides
# (the canary, the drained quarantine, the pilot) and of the census.
mutation "106 the forge evaluates its token command bare" "$FORGE" \
  's/token="\$\(proc_eval_bounded "\$\{FORGE_TIMEOUT:-30\}" TRACKER_TOKEN_CMD "\$\{TRACKER_TOKEN_CMD\}"\)"/token="\$(eval "\${TRACKER_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/canary.bats "a token command whose script the session rewrote puts no line"

mutation "106 the forge's token command drains the quarantine again" "$FORGE" \
  's/token="\$\(proc_eval_bounded "\$\{FORGE_TIMEOUT:-30\}" TRACKER_TOKEN_CMD "\$\{TRACKER_TOKEN_CMD\}"\)"/token="\$(eval "\${TRACKER_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/tracker-remote.bats "drains nothing of the quarantine"

mutation "106 a bare eval of the forge's token command goes uncounted" "$FORGE" \
  's/token="\$\(proc_eval_bounded "\$\{FORGE_TIMEOUT:-30\}" TRACKER_TOKEN_CMD "\$\{TRACKER_TOKEN_CMD\}"\)"/token="\$(eval "\${TRACKER_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/gate.bats "every line of the configuration this pack evaluates"

mutation "106 the pilot evaluates the usage token command bare" "$BUDGET" \
  's/token="\$\(proc_eval_bounded "\$BUDGET__REQUEST_SECONDS" USAGE_TOKEN_CMD "\$\{USAGE_TOKEN_CMD\}"\)"/token="\$(eval "\${USAGE_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/budget.bats "the usage token command holds nothing of the pilot"

mutation "106 a bare eval of the usage token command goes uncounted" "$BUDGET" \
  's/token="\$\(proc_eval_bounded "\$BUDGET__REQUEST_SECONDS" USAGE_TOKEN_CMD "\$\{USAGE_TOKEN_CMD\}"\)"/token="\$(eval "\${USAGE_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/gate.bats "every line of the configuration this pack evaluates"

# The census's second clause: a line of the configuration hidden behind the
# `exec` of a redirection list is still the line, evaluated bare.
mutation "106 a token command hides behind the exec of a redirection list" "$FORGE" \
  's/token="\$\(proc_eval_bounded "\$\{FORGE_TIMEOUT:-30\}" TRACKER_TOKEN_CMD "\$\{TRACKER_TOKEN_CMD\}"\)"/token="\$(eval "exec 3>&-; \${TRACKER_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/gate.bats "every line of the configuration this pack evaluates"

# The receipt claims the token command with its reason; dropped, the document
# says nothing of the one line of the operator's that a session could rewrite.
mutation "106 the receipt leaves the operator's token command out of its claim" "$RECEIPT" \
  's/ — the operator.{1,12}s own token command included, on a remote backend: .*?\(\[106\]\)//' \
  test/receipt.bats "the document says where it was assembled"

# ── [98] the channel an iteration answers the pilot on ──────────────────────

# The pilot closes the write end right after the fork. Kept, the pilot holds the
# answer of the iteration it just forked, and so does every program it runs by
# its bare name until the next fork: the pilot's own `sleep` in the test writes an
# answer of its own into it, and the answer is refused.
mutation "98 the pilot keeps the write end of the answer it handed over" "$LOOP" \
  's/  eval "exec \$LOOP_SLOT_FD>&-"\n  LOOP_SLOTS=/  :\n  LOOP_SLOTS=/' \
  test/concurrency.bats "an answer waiting to be read"

# An iteration closes every read end it inherited before anything runs. Kept, a
# sibling forked while another is in flight holds that one's answer, and a program
# it runs by its bare name empties it before the pilot reads it.
mutation "98 an iteration keeps the read ends it inherited" "$LOOP" \
  's/  eval "exec \$LOOP__SLOT_BACKS"\n/  :\n/' \
  test/concurrency.bats "an answer waiting to be read"

# The channel through the shared opener and nothing else. Opened bare, the file
# keeps its `mktemp` name under `$TMPDIR` for the whole iteration, and the
# survivor of the canary writes an answer into it.
mutation "98 the answer is opened bare and keeps its name" "$LOOP" \
  's/! proc_channel_open "\$LOOP_SLOT_FD" "\$back" "\$file"; then/! eval "exec \$LOOP_SLOT_FD<>\$file \$back<\$file"; then/' \
  test/canary.bats "cannot keep a sterile night going"

# A refused channel is a refused iteration. Forked anyway, the iteration answers
# into a descriptor that is closed, a session is spent, and nothing names the
# process that held the file.
mutation "98 a refused channel forks the iteration anyway" "$LOOP" \
  's/! proc_channel_open "\$LOOP_SLOT_FD" "\$back" "\$file"; then/! { proc_channel_open "\$LOOP_SLOT_FD" "\$back" "\$file" || true; }; then/' \
  test/loop-happy-path.bats "a channel something held in the instant"

# The shape the pilot reads an answer against. Without it a stranger's record is
# merged into the iteration's own, and the last word wins.
mutation "98 an answer a stranger wrote into is believed" "$LOOP" \
  's/  if \[ -n "\$forged" \]; then\n/  if false; then\n/' \
  test/loop-happy-path.bats "something other than its iteration wrote into"

# One read end per iteration in flight, on numbers that run out.
mutation "98 MAX_PARALLEL has no bound" "$LOOP" \
  's/  loop__slot_preflight \|\| rc=1\n/  :\n/' \
  test/concurrency.bats "MAX_PARALLEL above the read ends"

# What the iteration hands over has to be in the answer: the posture the pilot
# stops on, and the witness lines the journal carries.
mutation "98 the posture never reaches the pilot" "$LOOP" \
  's/  loop__record posture "\$posture" \|\| return 1\n/  :\n/' \
  test/budget.bats "the in-band signal decides the next spawn"

mutation "98 the witness lines never reach the answer" "$LOOP" \
  's/    loop__record drift "\$subject" "\$said" \|\| return 1\n/    :\n/' \
  test/capability.bats "iteration a run stops on"

# And the iteration's own reading of it, which is no longer a file it re-reads.
mutation "98 the iteration classifies on a posture it never read" "$LOOP" \
  's/  posture="\$\(session_stream \| budget_stream_posture\)"\n/  posture=\x27\x27\n/' \
  test/budget.bats "a session the API refused is not an attempt"

# No entry for two things this ticket was told to cover, and the reason is a
# measure in each case, not a guess ([103] wrote a "VACUOUS by construction" note
# before measuring it, and it was wrong):
#
#   the flattening in `loop__record` — removed, the drift, journal and in-band
#   budget tests stay green (measured on four of them, 10/10/2026). No value that
#   reaches an answer today can carry a tab or a line break: the posture and the
#   bookkeeping are single fields of one stream line, and a witness line is split
#   on its tabs and lines before it gets here. Kept as `receipt__put` keeps it,
#   against tomorrow's producer, and said rather than counted.
#
#   [101]'s leftover: "the playthrough's command line holds nothing of the shell
#   that runs it" with `proc_exec_bare` taken out of `proc_group_fork` stays green
#   (measured). The pilot holds a read end only while an iteration is in flight,
#   and the value gate runs at an empty frontier with nothing in flight — so the
#   pilot holds no channel at that instant, by construction of `loop_main`. What a
#   program the pilot runs while it does hold one is asked by the test of
#   `test/concurrency.bats` above, through the pilot's own `sleep`.

# The pilot closes the answer's numbers before anything else: bash 3.2 does not
# reopen a number from 10 up that is already open, so one the run inherited would
# refuse every channel.
mutation "98 the pilot keeps what it inherited on the answer's numbers" "$LOOP" \
  's/  eval "exec \$LOOP_SLOT_FD>&- \$LOOP__SLOT_BACKS"\n/  :\n/' \
  test/loop-happy-path.bats "descriptors the run inherited"

# ── [100] the iteration's pin, held by its content ───────────────────────────
#
# The pin of [30] was held by a question of existence, and a session that rewrote
# it instead of destroying it went green with its rule outliving the run. Every
# entry below takes away one of the things that hold it now: the question, where
# the census is taken, how far it walks, what it can be fooled by, what a restore
# reads in place of a spoiled pin, the mark the register is read from, and the name
# the refusal carries.

# The question itself. Taken and asked by nothing that refuses, the census changes
# nothing for the tree half of the pin — the copies `git check-ignore` answers from
# — and no restore ever reads that half.
mutation "100 the pin is held by its existence alone" "$GATE" \
  's/  if gate__frontier_pin_moved >\/dev\/null; then return 0; fi\n//' \
  test/gate.bats "rewritten copy of the tree's rules"

# Where it is taken. A census nobody took is silent everywhere, by design — `gate_*`
# stays drivable outside a run — so this is the line that keeps that fallback from
# being the shipped behaviour.
mutation "100 the pilot takes no census of its pin" "$LOOP" \
  's/    RALPH_FRONTIER_PIN_SEAL="\$\(gate_frontier_pin_seal "\$pin"\)" \|\| RALPH_FRONTIER_PIN_SEAL=\x27\x27/    RALPH_FRONTIER_PIN_SEAL=\x27\x27/' \
  test/gate.bats "rewrites its iteration's pin is refused"

# How far it walks. [81]'s walk is one level deep, which is right for a directory
# of files and wrong for a git repository: the copies that decide are under `rules/`.
mutation "100 the census stops at the top of the pin" "$GATE" \
  's/    if \[ "\$what" = dir \]; then gate__frontier_pin_walk "\$entry"; fi\n//' \
  test/gate.bats "rewritten copy of the tree's rules"

# A file nobody walked at the pin. A census that compared only the files it knew
# would find every one of them intact.
mutation "100 a file added to the pin is not a pin that moved" "$GATE" \
  's/      for \(p in now\) if \(!\(p in held\)\) print p "\\tappeared"\n//' \
  test/gate.bats "rule file added to the pin"

# What it can be fooled by: a name that prints a line of its own choosing, and
# stands in for the file it names.
mutation "100 a name with a tab or a newline prints itself into the census" "$GATE" \
  's/    case "\$entry" in\n      \*\$\x27\\t\x27\* \| \*\$\x27\\n\x27\*\)\n[^\n]*\n        continue\n        ;;\n    esac\n//' \
  test/gate.bats "name chosen to print a line"

# What a restore reads when the pin is spoiled. One entry per line that decides it:
# whether the pin's manifest is asked about, whether the run's witness stands in
# for it, and whether the copy put back is asked about.
mutation "100 a rewritten manifest in the pin is what this iteration was handed" "$GATE" \
  's/  if \[ -f "\$pin\/manifest" \] && gate__frontier_pin_held "\$pin\/manifest"; then/  if [ -f "\$pin\/manifest" ]; then/' \
  test/gate.bats "rewrites its iteration's pin is refused"

mutation "100 nothing stands in for a pin whose manifest moved" "$GATE" \
  's/  if \[ -n "\$common" \] && \[ -f "\$common\/manifest" \] &&\n    gate_witness_intact "\$common\/manifest"; then/  if false; then/' \
  test/gate.bats "rewrites its iteration's pin is refused"

mutation "100 a rewritten copy in the pin is put back as it stands" "$GATE" \
  's/  if \[ -f "\$copy" \] && gate__frontier_pin_held "\$copy"; then/  if [ -f "\$copy" ]; then/' \
  test/gate.bats "rewrites its iteration's pin is refused"

# And the run's witness asked before it stands in. It is in `$TMPDIR` too, and a
# fallback taken unasked hands the choice of target to a session that forges both.
mutation "100 the run's manifest stands in without its seal" "$GATE" \
  's/  if \[ -n "\$common" \] && \[ -f "\$common\/manifest" \] &&\n    gate_witness_intact "\$common\/manifest"; then/  if [ -n "\$common" ] \&\& [ -f "\$common\/manifest" ]; then/' \
  test/gate.bats "forges both witnesses"

mutation "100 the run's copy is put back without its seal" "$GATE" \
  's/  if \[ -n "\$common" \] && \[ -f "\$common\/\$slot" \] &&\n    gate_witness_intact "\$common\/\$slot"; then/  if [ -n "\$common" ] \&\& [ -f "\$common\/\$slot" ]; then/' \
  test/gate.bats "copy in the run's witness"

# A target nothing vouches for, acted on all the same: `core.excludesFile` is set
# to whatever the manifest it came from names.
mutation "100 a restore acts on a target nothing vouches for" "$GATE" \
  's/  pinned="\$\(gate__frontier_pinned "\$name"\)" \|\| return 1/  pinned="\$(gate__frontier_pinned "\$name")" || :/' \
  test/gate.bats "forges both witnesses"

# The other copy a restore puts back ([46]).
mutation "100 the attributes are put back from the pin unasked" "$GATE" \
  's/        copy="\$\(gate__frontier_held_copy attributes \\\n          "\$\{RALPH_FRONTIER_PIN\}\/attributes"\)" \|\| return 1/        copy="\${RALPH_FRONTIER_PIN}\/attributes"/' \
  test/gate.bats "copy of the attributes was rewritten"

# The mark, read as the session left it.
mutation "100 a rewritten mark is read as the pin's" "$GATE" \
  's/    if gate__frontier_pin_held "\$pin\/ledger-seen"; then/    if true; then/' \
  test/gate.bats "mark rewritten in the pin"

# And the write this ticket took away. Put back, the pack rewrites its own pin
# under the census on any night the frontier moves, and that night stops at its
# next snapshot: "the census holds every file of the pin" is derived by this entry
# and the paired witness, not asserted.
mutation "100 the share writes its mark back into the pin" "$GATE" \
  's/  seen="\$\(gate__frontier_mark "\$mark"\)"\n  total="\$\(awk \x27END \{ print NR \+ 0 \}\x27 "\$ledger"\)"\n  \[ "\$total" -gt "\$seen" \] \|\| return 0\n/  seen="\$(gate__frontier_mark "\$mark")"\n  total="\$(awk \x27END { print NR + 0 }\x27 "\$ledger")"\n  [ "\$total" -gt "\$seen" ] || return 0\n  printf "%s\\n" "\$total" >"\$pin\/ledger-seen" 2>\/dev\/null || true\n/' \
  test/gate.bats "the paired witness: a widening"

# The re-slice's own mark. Without it the second ask reads from the pin's, and
# the delivery session's movement is charged to the planning session in the log.
mutation "100 the re-slice reads the frontier from the pin's mark" "$FAILURES" \
  's/  moved="\$\(gate_frontier "\$frontier_mark"\)"/  moved="\$(gate_frontier)"/' \
  test/gate.bats "re-slice asks the frontier from its own mark"

# The name in the refusal: a night stopped by a rewritten pin says which file.
mutation "100 a refused pin is refused without its name" "$GATE" \
  's/^gate__frontier_pin_clause\(\) \{/gate__frontier_pin_clause() { return 0;/m' \
  test/gate.bats "rewrites its iteration's pin is refused"

# No entry for the census telling a *gone* entry from the others, and the reason is
# what a gone file buys, not an omission: the manifest and `rules/.git` gone are the
# existence question above; `global`, the copy of the exclude or of the attributes
# gone are a narrower frontier, which forces more into the judged tree, never less,
# or a restore that falls back to the run's witness; `ledger-seen` gone reads as
# the start of the run, which bills more. Naming it is the clause's guarantee.

# ── [107] how long a line of the configuration the pack evaluates may take ────
#
# The deadline, asked of the three populations that see it: the unit, a remote
# night (an iteration's first request) and the pilot's budget check. Then each
# call site back to the unbounded evaluation, asked of the run that waits and of
# the census; each bound replaced by one a slow credential store does not fit in,
# asked of the witness that is waited for; and the four things the function does
# besides the deadline — the sweep, the reader between the line and the caller,
# the refusal of a bound it cannot read, the line's stderr — plus the trap that
# keeps the deadline's answer and the refusal that answer turns into.
mutation "107 a line the pack evaluates is never taken down at its bound" "$PROC" \
  's/      proc_countdown "\$owner" "\$limit" "\$pid" \|\| exit 0\n/      exit 0\n/' \
  test/proc.bats "taken down at its bound, said, and refused"

mutation "107 a remote night waits out a token command that sleeps" "$PROC" \
  's/      proc_countdown "\$owner" "\$limit" "\$pid" \|\| exit 0\n/      exit 0\n/' \
  test/tracker-remote.bats "a token command that sleeps holds a remote night"

mutation "107 the pilot waits out a usage token command that sleeps" "$PROC" \
  's/      proc_countdown "\$owner" "\$limit" "\$pid" \|\| exit 0\n/      exit 0\n/' \
  test/budget.bats "holds the pilot for the endpoint's seconds"

mutation "107 the forge evaluates its token command with no deadline" "$FORGE" \
  's/token="\$\(proc_eval_bounded "\$\{FORGE_TIMEOUT:-30\}" TRACKER_TOKEN_CMD "\$\{TRACKER_TOKEN_CMD\}"\)"/token="\$(proc_eval_bare "\${TRACKER_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/tracker-remote.bats "a token command that sleeps holds a remote night"

mutation "107 an unbounded evaluation of the forge's token command goes uncounted" "$FORGE" \
  's/token="\$\(proc_eval_bounded "\$\{FORGE_TIMEOUT:-30\}" TRACKER_TOKEN_CMD "\$\{TRACKER_TOKEN_CMD\}"\)"/token="\$(proc_eval_bare "\${TRACKER_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/gate.bats "every line of the configuration this pack evaluates"

mutation "107 the pilot evaluates the usage token command with no deadline" "$BUDGET" \
  's/token="\$\(proc_eval_bounded "\$BUDGET__REQUEST_SECONDS" USAGE_TOKEN_CMD "\$\{USAGE_TOKEN_CMD\}"\)"/token="\$(proc_eval_bare "\${USAGE_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/budget.bats "holds the pilot for the endpoint's seconds"

mutation "107 an unbounded evaluation of the usage token command goes uncounted" "$BUDGET" \
  's/token="\$\(proc_eval_bounded "\$BUDGET__REQUEST_SECONDS" USAGE_TOKEN_CMD "\$\{USAGE_TOKEN_CMD\}"\)"/token="\$(proc_eval_bare "\${USAGE_TOKEN_CMD}" 2>\/dev\/null)"/' \
  test/gate.bats "every line of the configuration this pack evaluates"

# The price the bound must not charge: a credential store that is slow, and
# answers. Each bound shrunk to a second fails the request it was slow on.
mutation "107 a slow credential store fails the forge's requests" "$FORGE" \
  's/proc_eval_bounded "\$\{FORGE_TIMEOUT:-30\}" TRACKER_TOKEN_CMD/proc_eval_bounded 1 TRACKER_TOKEN_CMD/' \
  test/tracker-remote.bats "within FORGE_TIMEOUT is waited for"

mutation "107 a slow credential store leaves every budget check unmeasured" "$BUDGET" \
  's/proc_eval_bounded "\$BUDGET__REQUEST_SECONDS" USAGE_TOKEN_CMD/proc_eval_bounded 1 USAGE_TOKEN_CMD/' \
  test/budget.bats "a slow usage token command within the endpoint's seconds is waited for"

# The group the sweep reads: forked without job control, the line is in its
# caller's group, which `proc_group_members` refuses by design — so the sweep finds
# nothing, and the census is told of one home fewer.
mutation "107 the line is forked in its caller's group" "$PROC" \
  's/    set -m\n    \(\n      exec >&9 9>&-\n/    (\n      exec >&9 9>&-\n/' \
  test/proc.bats "what a line leaves running once it answered is taken back"

mutation "107 a fork with no group of its own goes uncounted" "$PROC" \
  's/    set -m\n    \(\n      exec >&9 9>&-\n/    (\n      exec >&9 9>&-\n/' \
  test/gate.bats "the pack takes job control for exactly the forks it has to name"

mutation "107 what a line leaves running once it answered is left running" "$PROC" \
  's/    proc_sweep "\$pid" "\$subject"\n//' \
  test/proc.bats "what a line leaves running once it answered is taken back"

# The reader is the design's reason, not decoration: without it the line writes
# straight into the caller's substitution, and a survivor that ignores TERM holds
# the end of file the caller waits for.
mutation "107 a line writes straight into its caller's substitution" "$PROC" \
  's/    exec 9> >\(\n      eval "exec \$PROC__ABOVE_STDERR"\n      exec cat\n    \)\n    reader=\$!\n/    exec 9>&1\n    reader=\n/' \
  test/proc.bats "something a line left holding its output does not hold the call"

# And the reader kept, but waited on for as long as it lives: the survivor's
# sleep, not the second of grace.
mutation "107 the reader is waited on for as long as something holds the line's output" "$PROC" \
  's/      if \[ "\$waited" -ge 1 \]; then\n/      if false; then\n/' \
  test/proc.bats "something a line left holding its output does not hold the call"

mutation "107 a bound that cannot be read leaves the line unbounded" "$PROC" \
  's/        "\$subject" "\$limit" >&2\n      return 1\n/        "\$subject" "\$limit" >&2\n/' \
  test/proc.bats "a bound that is not a whole number of seconds is refused"

mutation "107 a line's chatter reaches its caller's stderr" "$PROC" \
  's/      proc_eval_bare "\$line" 2>\/dev\/null\n/      proc_eval_bare "\$line"\n/' \
  test/proc.bats "its stderr goes nowhere"

# [92]'s race, on this deadline: TERMed in the middle of its walk, it dies with
# its answer, and the line it cut went on to print and exit 0.
mutation "107 a deadline told to stop in its walk loses its answer" "$PROC" \
  's/      trap "exit \$PROC__EVAL_FIRED" TERM\n//' \
  test/proc.bats "a deadline told to stop in the middle of its walk"

mutation "107 a line cut at its bound is handed back as an answer" "$PROC" \
  's/    if \[ "\$fired" = "\$PROC__EVAL_FIRED" \]; then\n.*?\n      exit 1\n    fi\n//s' \
  test/proc.bats "taken down at its bound, said, and refused"

# ── [108] a heredoc is a file with a name, for an instant ────────────────────
#
# bash 3.2 makes every heredoc and here-string a named file under /var/tmp, and a
# process of the user that keeps the descriptor rewrites what the reader has not
# read yet. Every list the pack decides on went through one; they are walked by
# `proc_lines` and split by `proc_split` now, and a census refuses any heredoc
# read by anything but `cat`.

# The walk itself, put back through a file: the spy finds the lines it walks.
mutation "108 proc_lines walks its value through a heredoc" "$PROC" \
  's/  PROC_LINES=\(\$1\)\n/  PROC_LINES=(\$(cat <<LIST\n\$1\nLIST\n))\n/' \
  test/proc.bats "reaches nothing proc_lines hands back"

# The three things `read` does to a line that `proc_split` has to do by hand.
mutation "108 proc_split keeps the separators a line starts with" "$PROC" \
  's/  __s="\$\{__s%%\$\x27\\n\x27\*\}"\n  __s="\$\{__s#"\$\{__s%%\[!\$__ws\]\*\}"\}"\n/  __s="\${__s%%\$\x27\\n\x27*}"\n/' \
  test/proc.bats "makes of a line what read makes of it"

mutation "108 proc_split counts every separator between two fields" "$PROC" \
  's/    __s="\$\{__s#"\$__f"\}"\n    __s="\$\{__s#"\$\{__s%%\[!\$__ws\]\*\}"\}"\n/    __s="\${__s#"\$__f"}"\n    __s="\${__s#[\$__ws]}"\n/' \
  test/proc.bats "makes of a line what read makes of it"

mutation "108 proc_split hands the last name the separators a line ends with" "$PROC" \
  's/  __s="\$\{__s%"\$\{__s##\*\[!\$__ws\]\}"\}"\n//' \
  test/proc.bats "makes of a line what read makes of it"

# The list the forced add walks, back in `<<FORCED`: the spy rewrites the third
# guarded path before it is read, and the file under it is in no snapshot.
mutation "108 the forced add walks its list through a heredoc" "$GATE" \
  's/    proc_lines "\$\(gate_guarded_paths\)"\$\x27\\n\x27"\$hidden"\n    for path in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n(.*?)\n    done\n  fi\n  tree=/    while IFS= read -r path; do\n$1\n    done <<FORCED\n\$(gate_guarded_paths)\n\$hidden\nFORCED\n  fi\n  tree=/s' \
  test/gate.bats "does not take a guarded path out of the snapshot"

# A value read through a heredoc anywhere in the pack is what the census exists to
# see; one site put back is enough.
mutation "108 a list is read through a heredoc again" "$CLAIM" \
  's/  proc_lines "\$2"\n  for line in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n(.*?)\n  done\n/  while IFS= read -r line; do\n$1\n  done <<LIST\n\$2\nLIST\n/s' \
  test/gate.bats "hands a heredoc to nothing but cat"

# The census, taken apart from its side: a reader nobody checks, a kind nobody
# checks, and a lexer that marks nothing.
mutation "108 the heredoc census admits any reader" "test/gate.bats" \
  's/awk -F\x27\\t\x27 \x27NF >= 3 && !\(\$2 == "heredoc" && \$3 == "cat"\)\x27/awk -F\x27\\t\x27 \x27NF >= 3 \&\& !(\$2 == "heredoc")\x27/' \
  test/gate.bats "tells a value it reads from prose it prints"

mutation "108 the heredoc census admits a here-string cat reads" "test/gate.bats" \
  's/awk -F\x27\\t\x27 \x27NF >= 3 && !\(\$2 == "heredoc" && \$3 == "cat"\)\x27/awk -F\x27\\t\x27 \x27NF >= 3 \&\& !(\$3 == "cat")\x27/' \
  test/gate.bats "tells a value it reads from prose it prints"

mutation "108 the lexer marks no heredoc" "test/gate.bats" \
  's/      out = out \(marks \? " <<HEREDOC:" FNR " " : " "\)\n/      out = out " "\n/' \
  test/gate.bats "hands a heredoc to nothing but cat"

# The branch quoted from the end, read from the file itself now: the lines it
# passes over are the ones the count says it dropped.
mutation "108 a red branch is quoted from its beginning" "$RECEIPT" \
  's/    i=\$\(\(kept - RECEIPT_MAX_LINES\)\)\n/    i=0\n/' \
  test/receipt.bats "counted rather than silently cut"

# ── [109] a pin destroyed, and the frontier put back all the same ─────────────
#
# A destroyed pin closed the control and put nothing back. Each entry takes away
# one thing the restore on that path now rests on: the comparison itself, the half
# it is limited to, the seal it asks before using the run's witness, the manifest
# that is gone outside a run, the refusal that says it, and the sentence that says
# what the bill of a pin with no mark is.

# The comparison. Without it the night stops as before, and the rule outlives it.
mutation "109 a destroyed pin puts nothing back" "$GATE" \
  's/    pinned="\$\(gate__frontier_pinned_manifest\)" \|\| return 1\n/    return 1\n/' \
  test/gate.bats "destroys its iteration's pin stops the night"

# The half. The tree's rules have no reference left, and compared against nothing
# every one of them is named as this session's.
mutation "109 a destroyed pin is compared on the tree's rules too" "$GATE" \
  's/      gate__ignore_shared_manifest\n      gate__config_manifest\n      printf/      gate__frontier_manifest\n      printf/' \
  test/gate.bats "compared on its shared half, not on the tree's rules"

# The seal. A run's witness the session rewrote leaves nothing to compare against,
# and compared against nothing every shared source is announced as moved.
mutation "109 a destroyed pin is compared against a witness nothing vouches for" "$GATE" \
  's/    pinned="\$\(gate__frontier_pinned_manifest\)" \|\| return 1\n/    pinned="\$(gate__frontier_pinned_manifest)" || :\n/' \
  test/gate.bats "only when its seal vouches for it"

# Outside a run nothing was censused, so the census vouches for a manifest that is
# gone, read as an empty one: `core.excludesFile` set to nothing and the
# repository's own keys on [46]'s list unset, each called put back.
mutation "109 a manifest that is gone is vouched for outside a run" "$GATE" \
  's/  if \[ -f "\$pin\/manifest" \] && gate__frontier_pin_held "\$pin\/manifest"; then/  if gate__frontier_pin_held "\$pin\/manifest"; then/' \
  test/gate.bats "a pin that is gone vouches for nothing outside a run"

# The refusal that says it. Without it the frontier is put back in silence, on the
# one output a refused snapshot still prints.
mutation "109 the scope-guard's refusal carries no frontier" "$GATE" \
  's/      printf \x27%s\\n\x27 "\$RALPH_GATE_FRONTIER"\n/      :\n/' \
  test/gate.bats "destroys its iteration's pin stops the night"

# And the sentence. A mark that is gone reads the whole night, and the line for a
# movement another pin saw is then no evidence of concurrency.
mutation "109 a pin with no mark is told its bill is concurrency" "$GATE" \
  's/  if \[ -n "\$mark" \] \|\|\n/  if true ||\n/' \
  test/gate.bats "a retry that destroyed its pin is not told"

# ── [97] a session's stream has no name, and one reader ──────────────────────
#
# The name, given back: both ends opened on the file `session_spawn` made, and
# nothing unlinks it or asks who holds it. The three survivors of the tests below
# are the ones the triage of [97] and the pass of 29/09 measured winning on the code
# before it — a bare verdict line appended to a lens's stream and to the value
# gate's, an assistant event appended to the retro's — and each looks under any name
# made from the old one, so a stream given its name back is found again.
mutation "97 a lens's stream keeps its name" "$SESSION" \
  's/  if ! proc_channel_open "\$SESSION_STREAM_FD" "\$SESSION_STREAM_BACK" "\$file"; then/  if ! eval "exec 7<>\\"\\\$file\\" 3<\\"\\\$file\\""; then/' \
  test/canary.bats "cannot forge a lens verdict"

mutation "97 the value gate's stream keeps its name" "$SESSION" \
  's/  if ! proc_channel_open "\$SESSION_STREAM_FD" "\$SESSION_STREAM_BACK" "\$file"; then/  if ! eval "exec 7<>\\"\\\$file\\" 3<\\"\\\$file\\""; then/' \
  test/playthrough.bats "cannot turn the value gate's fail into a pass"

mutation "97 the retro's stream keeps its name" "$SESSION" \
  's/  if ! proc_channel_open "\$SESSION_STREAM_FD" "\$SESSION_STREAM_BACK" "\$file"; then/  if ! eval "exec 7<>\\"\\\$file\\" 3<\\"\\\$file\\""; then/' \
  test/retro.bats "cannot put a lesson in the retro's mouth"

# The write end kept past the fork: whatever this shell starts afterwards holds a
# writer of a stream it is not the session of.
mutation "97 the stream's write end outlives the fork" "$SESSION" \
  's/  eval "exec \$SESSION_STREAM_FD>&- \$SESSION_PROMPT_BACK<&-"\n/  eval "exec \$SESSION_PROMPT_BACK<&-"\n/' \
  test/smart-zone.bats "holds no end of its stream afterwards"

# The rest of the stream left unread: what a session writes while it is being
# stopped is the `result` that carries its turns and cost.
mutation "97 a stream's last lines are never read" "$SESSION" \
  's/  monitor_drain "\$SESSION_STREAM_BACK"\n//' \
  test/smart-zone.bats "reaches the journal"

# The monitor reads every line once and keeps none: everything read while the
# session ran is gone from the only copy there is.
mutation "97 the monitor keeps no line it reads" "$MONITOR" \
  's/      MONITOR_LINES\[\$\{#MONITOR_LINES\[@\]\}\]="\$line"\n//' \
  test/loop-happy-path.bats "each iteration appends a line to the run journal"

# The peak no longer kept where the journal reads it from.
mutation "97 the peak context is never kept" "$MONITOR" \
  's/        MONITOR_PEAK="\$MONITOR_TOKENS"\n/        :\n/' \
  test/smart-zone.bats "the peak context of a normal session is journalled"

# A refused channel, said by nobody.
mutation "97 a refused stream says nothing" "$SESSION" \
  's/    RALPH_SESSION_REFUSED=stream\n    RALPH_SESSION_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n    return 1\n/    return 1\n/' \
  test/smart-zone.bats "never spawned, and says who"

# And left to fall through to the spawn, whose redirection then refuses `claude`
# with a `Bad file descriptor` where the caller's sentence should be.
mutation "97 a refused stream falls through to the spawn" "$SESSION" \
  's/    RALPH_SESSION_REFUSED=stream\n    RALPH_SESSION_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n    return 1\n/    RALPH_SESSION_REFUSED=stream\n    RALPH_SESSION_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n/' \
  test/smart-zone.bats "never spawned, and says who"

# A reader that stops early taking the shell down under `pipefail`.
mutation "97 a reader that stops early takes the shell down" "$SESSION" \
  's/  \) \|\| true\n\}/  )\n}/' \
  test/smart-zone.bats "a reader that stops before the end"

# Each tier's sentence for a stream it could not have.
mutation "97 a lens never says why it was not asked" "$LENSES_LIB" \
  's/    stream\)\n      printf \x27the %s lens could not be given/    never)\n      printf \x27the %s lens could not be given/' \
  test/lenses.bats "a lens whose stream another process holds"

mutation "97 a delivery never says its session was not spawned" "$LOOP" \
  's/  if \[ -n "\$\{RALPH_SESSION_REFUSAL:-\}" \]; then\n    loop_log "\$ticket: no session was spawned/  if false; then\n    loop_log "\$ticket: no session was spawned/' \
  test/loop-happy-path.bats "a delivery whose stream another process holds"

mutation "97 a retro never says its stream was refused" "$RETRO" \
  's/  if \[ -n "\$\{RALPH_SESSION_REFUSAL:-\}" \]; then\n    receipt_note "no lesson was distilled from this iteration: the retro session/  if false; then\n    receipt_note "no lesson was distilled from this iteration: the retro session/' \
  test/retro.bats "a retro whose stream another process holds"

mutation "97 the value gate never says its stream was refused" "$PLAYTHROUGH" \
  's/  if \[ -n "\$\{RALPH_SESSION_REFUSAL:-\}" \]; then\n    outcome="nothing was judged: the value gate/  if false; then\n    outcome="nothing was judged: the value gate/' \
  test/playthrough.bats "a value gate whose stream another process holds"

# The census, derived: a reader nobody ranked, a spawn nobody ranked, and the copy
# read past `session_stream`.
mutation "97 a reader of a stream nobody ranked" "$RETRO" \
  's/  findings="\$\(session_stream \| lenses_findings\)"\n/  findings="\$(session_stream | lenses_findings)"\n  : "\$(session_stream | grep -c .)"\n/' \
  test/gate.bats "every reader of a session's stream is one this census knows"

mutation "97 a session spawned somewhere nobody ranked" "$CAPABILITY" \
  's/^capability_review\(\) \{\n/capability_review() {\n  false && session_spawn \/dev\/null \/dev\/null\n/m' \
  test/gate.bats "every session the pack spawns has its stream's readers ranked"

mutation "97 the copy of a stream read past its one reader" "$RETRO" \
  's/  findings="\$\(session_stream \| lenses_findings\)"\n/  findings="\$(session_stream | lenses_findings)"\n  : "\$\{MONITOR_LINES[*]+x\}"\n/' \
  test/gate.bats "the copy of a stream is named nowhere"

# ── [111] what a session is handed to read has no name ───────────────────────
#
# The name, given back to the prompt: a file at the place, both ends opened on it,
# never unlinked and never asked who holds it — the shape every caller had before
# this ticket, at the one place that makes the file now. One edit, three tests,
# one per reader the triage of [111] measured the survivor reaching: the next
# delivery and both judges (the canary walks all three), the retro alone, and the
# value gate alone. The retro's was first aimed at the survivor of [112], whose
# exclusion this ticket lifted, and came out VACUOUS: that survivor walks all of
# `$TMPDIR` by content on every turn, too slow for a window of a tenth of a second.
mutation "111 the next delivery's prompt is a named file again" "$SESSION" \
  's/  file="\$\(mktemp "\$place.prompt.XXXXXX" 2>\/dev\/null\)" \|\| file=\x27\x27\n  if ! proc_channel_open "\$SESSION_PROMPT_FD" "\$SESSION_PROMPT_BACK" "\$file"; then/  file="\$place.prompt"\n  if ! eval "exec 7>\\"\\\$file\\" 6<\\"\\\$file\\""; then/' \
  test/canary.bats "reaches nothing a later session is handed to read"

# And the same edit against the one witness no timing decides: a prompt with a name
# for the whole of the session is in `.scratch/<feature>/`, where an unfiltered
# `git add -A` stages it in the project's index.
mutation "111 the delivery's prompt can be staged again" "$SESSION" \
  's/  file="\$\(mktemp "\$place.prompt.XXXXXX" 2>\/dev\/null\)" \|\| file=\x27\x27\n  if ! proc_channel_open "\$SESSION_PROMPT_FD" "\$SESSION_PROMPT_BACK" "\$file"; then/  file="\$place.prompt"\n  if ! eval "exec 7>\\"\\\$file\\" 6<\\"\\\$file\\""; then/' \
  test/failures.bats "a tracker the session staged does not stay staged"

mutation "111 the retro's prompt is a named file again" "$SESSION" \
  's/  file="\$\(mktemp "\$place.prompt.XXXXXX" 2>\/dev\/null\)" \|\| file=\x27\x27\n  if ! proc_channel_open "\$SESSION_PROMPT_FD" "\$SESSION_PROMPT_BACK" "\$file"; then/  file="\$place.prompt"\n  if ! eval "exec 7>\\"\\\$file\\" 6<\\"\\\$file\\""; then/' \
  test/retro.bats "reaches nothing the retro's judge reads"

mutation "111 the value gate's prompt is a named file again" "$SESSION" \
  's/  file="\$\(mktemp "\$place.prompt.XXXXXX" 2>\/dev\/null\)" \|\| file=\x27\x27\n  if ! proc_channel_open "\$SESSION_PROMPT_FD" "\$SESSION_PROMPT_BACK" "\$file"; then/  file="\$place.prompt"\n  if ! eval "exec 7>\\"\\\$file\\" 6<\\"\\\$file\\""; then/' \
  test/playthrough.bats "reaches nothing the value gate's judge or its document reads"

# The transcripts back in files, read for the prompt after the sweep and read
# again for the document once the judge's session is over: the shape of the code
# before this ticket, whose second reading printed what a survivor had appended
# under "this loop ran them, no model did".
mutation "111 the document re-reads the transcripts from a file" "$PLAYTHROUGH" \
  's/  proc_group_fork "\$\(ralph_project_root\)" "\$cmd" >&"\$PLAYTHROUGH_TRANSCRIPT_FD" 2>&1/  proc_group_fork "\$(ralph_project_root)" "\$cmd" >"\$place" 2>&1/; s/  PLAYTHROUGH_TRANSCRIPT="\$\(playthrough__bound <&"\$PLAYTHROUGH_TRANSCRIPT_BACK"\)" \|\|/  PLAYTHROUGH_TRANSCRIPT="\$(playthrough__bound <"\$place")" ||/; s/    "\$runout" "\$visout"; then\n/    "\$(playthrough__bound <"\$dir\/run.out")" "\$(playthrough__bound <"\$dir\/visual.out")"; then\n/' \
  test/playthrough.bats "reaches nothing the value gate's judge or its document reads"

# The write end of a transcript kept by the pilot past the fork.
mutation "111 the transcript's write end outlives the fork" "$PLAYTHROUGH" \
  's/  pid="\$PROC_GROUP_PID"\n  eval "exec \$PLAYTHROUGH_TRANSCRIPT_FD>&-"\n/  pid="\$PROC_GROUP_PID"\n/' \
  test/playthrough.bats "holds no end of its transcript"

# The flow read a second time for the judge, after the commands have run: the
# check answers for one reading and the judge is handed another.
mutation "111 the flow is read again after its check" "$PLAYTHROUGH" \
  's/  prompt="\$\(playthrough__prompt "\$flow" "\$tree"/  prompt="\$(playthrough__prompt "\$(cat "\$spec")" "\$tree"/' \
  test/playthrough.bats "reaches nothing the value gate's judge or its document reads"

# A refused prompt, said by nobody; and left to fall through to the write.
mutation "111 a refused prompt says nothing" "$SESSION" \
  's/    RALPH_SESSION_REFUSED=prompt\n    RALPH_SESSION_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n    return 1\n/    return 1\n/' \
  test/smart-zone.bats "a session whose prompt someone else holds"

mutation "111 a refused prompt falls through to the spawn" "$SESSION" \
  's/    RALPH_SESSION_REFUSED=prompt\n    RALPH_SESSION_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n    return 1\n/    RALPH_SESSION_REFUSED=prompt\n    RALPH_SESSION_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n/' \
  test/smart-zone.bats "a session whose prompt someone else holds"

# Which channel it was, lost: every refusal said as the stream's.
mutation "111 a refused prompt is told as the stream" "$SESSION" \
  's/    prompt\) printf \x27the prompt it would have read\\n\x27 ;;\n//' \
  test/smart-zone.bats "a session whose prompt someone else holds"

# Each caller's sentence for a prompt it could not hand over, in a whole run.
mutation "111 a delivery never says its prompt was refused" "$LOOP" \
  's/  if \[ -n "\$\{RALPH_SESSION_REFUSAL:-\}" \]; then\n    loop_log "\$ticket: no session was spawned/  if false; then\n    loop_log "\$ticket: no session was spawned/' \
  test/loop-happy-path.bats "a delivery whose prompt another process holds"

mutation "111 a retro never says its prompt was refused" "$RETRO" \
  's/  if \[ -n "\$\{RALPH_SESSION_REFUSAL:-\}" \]; then\n    receipt_note "no lesson was distilled from this iteration: the retro session/  if false; then\n    receipt_note "no lesson was distilled from this iteration: the retro session/' \
  test/retro.bats "a retro whose prompt another process holds"

mutation "111 the value gate never says its prompt was refused" "$PLAYTHROUGH" \
  's/  if \[ -n "\$\{RALPH_SESSION_REFUSAL:-\}" \]; then\n    outcome="nothing was judged: the value gate/  if false; then\n    outcome="nothing was judged: the value gate/' \
  test/playthrough.bats "a value gate whose prompt another process holds"

mutation "111 a lens never says its prompt was refused" "$LENSES_LIB" \
  's/    prompt\)\n      printf \x27the %s lens could not be handed/    never)\n      printf \x27the %s lens could not be handed/' \
  test/lenses.bats "a lens whose prompt another process holds is never asked"

mutation "111 a re-slice never says its prompt was refused" "$FAILURES" \
  's/  if \[ -n "\$\{RALPH_SESSION_REFUSAL:-\}" \]; then\n    failures__gap "\$ticket: the re-slice session was never spawned/  if false; then\n    failures__gap "\$ticket: the re-slice session was never spawned/' \
  test/failures.bats "a re-slice whose prompt another process holds"

mutation "111 the value gate judges on a transcript it could not vouch for" "$PLAYTHROUGH" \
  's/  if \[ -n "\$PLAYTHROUGH_TRANSCRIPT_REFUSAL" \]; then\n    playthrough__transcript_refused RUN_CMD/  if false; then\n    playthrough__transcript_refused RUN_CMD/' \
  test/playthrough.bats "a value gate whose transcript another process holds"

# ── [112] the lesson index is a state of the pilot, and in no file ───────────
#
# The index is read once from `LEARNINGS.md` into a variable of the pilot, every
# reader is an expansion of the copy a fork inherits, an iteration hands back its
# lesson and nothing else, and the pilot lands it. Every entry below puts back one
# piece of what [81] had — a file the index goes through, a heredoc it is rendered
# by, a pilot that takes what the iteration says the index is — or takes away one
# sentence's condition. The run-real ones are measured against the survivor of
# `script_index_survivor`, which won against [81] at the triage.

# A reader remise sur un fichier: the copy written where the survivor looks, under
# one of the names the index used to have, and the prompt read from it.
mutation "112 the index a prompt is served is read from a file of the run" "$RETRO" \
  's/    RETRO__INDEX="\$\(retro__parse "\$\{text%X\}"\)"\n  fi\n  return 0\n/    RETRO__INDEX="\$(retro__parse "\${text%X}")"\n  fi\n  retro__render "\$RETRO__INDEX" 0 >"\$dir\/index"\n  return 0\n/; s/  RETRO__INDEX="\$entries"\n/  RETRO__INDEX="\$entries"\n  retro__render "\$RETRO__INDEX" 0 >"\$RALPH_RETRO_STATE\/index"\n/; s/^retro_index\(\) \{\n  local work prom\n/retro_index() {\n  local work prom\n  RETRO__INDEX="\$(retro__parse "\$(cat "\$RALPH_RETRO_STATE\/index" 2>\/dev\/null)")"\n/m' \
  test/retro.bats "puts no entry in the lesson index"

# The same file under a name nobody listed — which only the derived half of the
# survivor can find, by what the file holds.
mutation "112 the index a prompt is served is read from a file nobody listed" "$RETRO" \
  's/    RETRO__INDEX="\$\(retro__parse "\$\{text%X\}"\)"\n  fi\n  return 0\n/    RETRO__INDEX="\$(retro__parse "\${text%X}")"\n  fi\n  retro__render "\$RETRO__INDEX" 0 >"\$dir\/served"\n  return 0\n/; s/  RETRO__INDEX="\$entries"\n/  RETRO__INDEX="\$entries"\n  retro__render "\$RETRO__INDEX" 0 >"\$RALPH_RETRO_STATE\/served"\n/; s/^retro_index\(\) \{\n  local work prom\n/retro_index() {\n  local work prom\n  RETRO__INDEX="\$(retro__parse "\$(cat "\$RALPH_RETRO_STATE\/served" 2>\/dev\/null)")"\n/m' \
  test/retro.bats "puts no entry in the lesson index"

# The iteration's decision — already there, or new — taken on a file: the
# survivor's line carrying the real gist under an id of its own makes the retro
# count the lesson on a line nobody wrote, and the lesson never lands.
mutation "112 the iteration decides already-there on a file of the run" "$RETRO" \
  's/    RETRO__INDEX="\$\(retro__parse "\$\{text%X\}"\)"\n  fi\n  return 0\n/    RETRO__INDEX="\$(retro__parse "\${text%X}")"\n  fi\n  retro__render "\$RETRO__INDEX" 0 >"\$dir\/index"\n  return 0\n/; s/  RETRO__INDEX="\$entries"\n/  RETRO__INDEX="\$entries"\n  retro__render "\$RETRO__INDEX" 0 >"\$RALPH_RETRO_STATE\/index"\n/; s/  # again is not a new observation — it is the standing rule doing its job.\n  proc_lines "\$RETRO__INDEX"\n/  # again is not a new observation — it is the standing rule doing its job.\n  proc_lines "\$(retro__parse "\$(cat "\$RALPH_RETRO_STATE\/index" 2>\/dev\/null)")"\n/' \
  test/retro.bats "puts no entry in the lesson index"

# The two renders back through a heredoc — a named file under /var/tmp for an
# instant, which `heredoc_spy` finds and rewrites.
mutation "112 the document is rendered through a heredoc again" "$RETRO" \
  's/^retro__render\(\) \{\n/retro__render() {\n  cat <<\x27HEAD\x27\n# LEARNINGS\nHEAD\n/m; s/^    \x27# LEARNINGS\x27 \\\n//m' \
  test/retro.bats "rendered through no heredoc"

mutation "112 the lessons block is rendered through a heredoc again" "$LOOP" \
  's/^  \[ -n "\$lessons" \] \|\| return 0\n  printf \x27%s\\n\x27 \\\n    \x27\x27 \\\n    \x27## Lessons earlier iterations left\x27 \\\n/  [ -n "\$lessons" ] || return 0\n  cat <<LESSONS\n\n## Lessons earlier iterations left\nLESSONS\n  printf \x27%s\\n\x27 \\\n/m' \
  test/retro.bats "rendered through no heredoc"

# The pilot taking the index from its iteration rather than landing a lesson on
# its own: above MAX_PARALLEL=1 the second answer drops the first lesson.
mutation "112 the pilot adopts the iteration's index instead of landing its lesson" "$RETRO" \
  's/  result="\$\(retro__apply "\$RETRO__INDEX" "\$lesson"\)"/  result="\$(retro__apply \x27\x27 "\$lesson")"/' \
  test/concurrency.bats "both reach the index"

# And the pilot that never lands at all, and the one that lands `none`.
mutation "112 the pilot never lands a lesson" "$LOOP" \
  's/    \*\) \[ -z "\$lesson" \] \|\| retro_land "\$ticket" "\$lesson" \|\| true ;;/    *) : ;;/' \
  test/retro.bats "becomes one record and one index line"

mutation "112 an answer with no lesson is landed as one" "$LOOP" \
  's/  \[ "\$lesson" != none \] \|\| lesson=\x27\x27\n//' \
  test/retro.bats "finds nothing writes nothing"

# The answer's shape: one lesson record, written every time.
mutation "112 a second lesson record is accepted" "$LOOP" \
  's/ rollback-failed \| lesson \| outcome\)/ rollback-failed | outcome)/; s/          drift\) ;;\n/          drift | lesson) ;;\n/' \
  test/retro.bats "answer was refused is not applied"

mutation "112 an answer with nothing to say writes no lesson record" "$LOOP" \
  's/    loop__record lesson none \|\| return 1\n/    :\n/' \
  test/retro.bats "an answer that had none is refused too"

# A lesson that does not land, said with its record.
mutation "112 a lesson that does not land is not said" "$RETRO" \
  's/^retro_strand\(\) \{/retro_strand() { return 0;/m' \
  test/retro.bats "answer was refused is not applied"

# Two equal gists of two iterations in flight: the record in excess says what
# replaces it.
mutation "112 the record in excess does not say what replaces it" "$RETRO" \
  's/        retro__supersede_record "\$\(retro__records_dir\)" "\$a" "\$b"\n//' \
  test/retro.bats "counted on the first"

# The one read of `LEARNINGS.md` a run makes.
mutation "112 a run does not start from the LEARNINGS.md the last one left" "$RETRO" \
  's/    RETRO__INDEX="\$\(retro__parse "\$\{text%X\}"\)"\n//' \
  test/retro.bats "starts from the LEARNINGS.md"

# The sentences, and their conditions: said only of a file this run did not leave.
mutation "112 the pilot says LEARNINGS.md was edited whether or not it was" "$RETRO" \
  's/  if ! retro__tree_is_ours; then\n    retro__log "LEARNINGS.md is not what this run last wrote/  if true; then\n    retro__log "LEARNINGS.md is not what this run last wrote/' \
  test/retro.bats "nobody else touched is never said to be edited"

mutation "112 the receipt says LEARNINGS.md was edited whether or not it was" "$RETRO" \
  's/  if ! concurrency_may_overlap && ! retro__tree_is_ours; then/  if true; then/' \
  test/retro.bats "nobody else touched is never said to be edited"

mutation "112 a publication something wrote into is not said" "$RETRO" \
  's/  if ! retro__tree_is_ours; then\n    retro__log "LEARNINGS.md is not what this run has just written/  if false; then\n    retro__log "LEARNINGS.md is not what this run has just written/' \
  test/retro.bats "written into while it was published"

# ── [114] the prompt of a session is rendered through no heredoc ─────────────
#
# A heredoc put back into the render of a prompt, in the shapes the code had before
# this ticket. The retro's twice: once against the census, which is deterministic,
# and once against the run under the spy — with a substitution in its body, as the
# retro's prompt had, which is what keeps the file alive long enough for the spy to
# read it (a short heredoc is missed now and then, measured on `main` at
# `sondes/ticket-114/q1`). Then one per way the census reaches a function: a rule
# the delivery names, a rubric reached by a name built at run time, the tracker's
# rule reached through the dispatcher's built name, and a block of the value gate
# in the quoted form [61] had given it.
mutation "114 the retro's prompt is a heredoc again" "$RETRO" \
  's/  local ticket="\$1" outcome="\$2" receipt="\$3" text="\$4"\n  printf \x27%s\\n\x27 \\\n    \x27You are the retro subagent of an automated delivery loop\. One iteration on the\x27 \\\n/  local ticket="\$1" outcome="\$2" receipt="\$3" text="\$4"\n  cat <<PROMPT\nYou are the retro subagent of an automated delivery loop. One iteration on the\n\$(tracker_read_ticket "\$ticket" 2>\/dev\/null)\nPROMPT\n  printf \x27%s\\n\x27 \\\n/' \
  test/gate.bats "renders the prompt of a session makes a heredoc"

mutation "114 the retro's prompt is a heredoc again, in the run" "$RETRO" \
  's/  local ticket="\$1" outcome="\$2" receipt="\$3" text="\$4"\n  printf \x27%s\\n\x27 \\\n    \x27You are the retro subagent of an automated delivery loop\. One iteration on the\x27 \\\n/  local ticket="\$1" outcome="\$2" receipt="\$3" text="\$4"\n  cat <<PROMPT\nYou are the retro subagent of an automated delivery loop. One iteration on the\n\$(tracker_read_ticket "\$ticket" 2>\/dev\/null)\nPROMPT\n  printf \x27%s\\n\x27 \\\n/' \
  test/loop-happy-path.bats "no prompt a run hands a session is rendered through a heredoc"

mutation "114 the write-surface rule is a heredoc again" "$GATE" \
  's/gate_session_rule\(\) \{\n  printf \x27%s\\n\x27 \\\n    \x27- Stay inside the ticket\x27"\x27"\x27s declared write-surface: its \x60\x27"\$GATE_SURFACE_FIELD"\x27:\x60\x27 \\\n/gate_session_rule() {\n  cat <<RULE\n- Stay inside the ticket\x27s declared write-surface: its \\\x60\$GATE_SURFACE_FIELD:\\\x60\nRULE\n  printf \x27%s\\n\x27 \\\n/' \
  test/gate.bats "renders the prompt of a session makes a heredoc"

mutation "114 a rubric is a heredoc again" "$LENSES_LIB" \
  's/lenses_rubric_standards\(\) \{\n  printf \x27%s\\n\x27 \\\n    \x27\*\*Standards\.\*\* Does this diff follow the conventions this project already keeps\?\x27 \\\n/lenses_rubric_standards() {\n  cat <<\x27RUBRIC\x27\n**Standards.** Does this diff follow the conventions this project already keeps?\nRUBRIC\n  printf \x27%s\\n\x27 \\\n/' \
  test/gate.bats "renders the prompt of a session makes a heredoc"

mutation "114 the tracker's rule is a heredoc again" "$TRACKER" \
  's/  printf \x27%s\\n\x27 \\\n    \x27- Never stage or commit the tickets, which are in \x60\x27"\$dir"\x27\/\x60\.\x27 \\\n/  cat <<RULE\n- Never stage or commit the tickets, which are in \\\x60\$dir\/\\\x60.\nRULE\n  printf \x27%s\\n\x27 \\\n/' \
  test/gate.bats "renders the prompt of a session makes a heredoc"

mutation "114 the value gate's prompt is a quoted heredoc again" "$PLAYTHROUGH" \
  's/  printf \x27%s\\n\x27 \\\n    \x27You are the terminal value gate of an automated delivery loop\. Every ticket of\x27 \\\n/  cat <<\x27PROMPT\x27\nYou are the terminal value gate of an automated delivery loop. Every ticket of\nPROMPT\n  printf \x27%s\\n\x27 \\\n/' \
  test/gate.bats "renders the prompt of a session makes a heredoc"

mutation "114 the re-slice's prompt is a heredoc again" "$FAILURES" \
  's/  local ticket="\$1" plan="\$2" text="\$3"\n  printf \x27%s\\n\x27 \\\n    \x27You are re-slicing one ticket of an autonomous delivery loop\. A session just ran\x27 \\\n/  local ticket="\$1" plan="\$2" text="\$3"\n  cat <<PROMPT\nYou are re-slicing one ticket of an autonomous delivery loop. A session just ran\n\$(tracker_read_ticket "\$ticket")\nPROMPT\n  printf \x27%s\\n\x27 \\\n/' \
  test/failures.bats "the re-slice's prompt is rendered through no heredoc"

# The census, taken apart from its side: a name built at run time no longer
# followed, a first argument it cannot trace let through — and [108]'s census
# reading one entry point fewer, which its floor of twenty `cat` sites would have
# taken for a census that reads everything. Taking the floor's comparison out was
# the first shape of this entry, and came out VACUOUS for the reason a floor
# exists: it only speaks when the census is broken, so the entry has to break it.
mutation "114 the prompt census follows no name built at run time" "test/gate.bats" \
  's/    for \(k = 1; k <= m; k\+\+\) for \(g in defined\) if \(g ~ bb\[k\]\) visit\(g\)\n//' \
  test/gate.bats "follows a render into what it calls"

mutation "114 the prompt census lets an untraced spawn through" "test/gate.bats" \
  's/    if \(!traced\) printf "\?\\t%s\\n", where\[s\]\n//' \
  test/gate.bats "follows a render into what it calls"

mutation "114 the heredoc census skips an entry point and its floor does not see it" "test/gate.bats" \
  's/    \[ -n "\$f" \] \|\| continue\n    awk -v marks=1 -f "\$RALPH_TEST_DIR\/code\.awk" "\$f" \|\n/    case "\$f" in *init.sh) continue ;; esac\n    awk -v marks=1 -f "\$RALPH_TEST_DIR\/code.awk" "\$f" |\n/' \
  test/gate.bats "hands a heredoc to nothing but cat"

# And the witness of the spy, which must read a heredoc of the run and leave it as
# it is: a witness that rewrote the fake's stream would break the very run it
# vouches for.
mutation "114 the spy rewrites its witness too" "$HARNESS" \
  's/      if \(\$witness\) \{ note\(\x27spy\.witness\x27, "--- \$f\\n\$buf"\); next \}/      if (\$witness) { note(\x27spy.witness\x27, "--- \$f\\n\$buf"); }/' \
  test/loop-happy-path.bats "no prompt a run hands a session is rendered through a heredoc"

# ── [113] the brief and the count are states of the pilot ────────────────────
#
# Both were files of the retro's workspace until this ticket, created inside a
# `loop__iterate … &` after the pilot had sealed that directory, and held by the
# window of a session ([83]) — which holds a session and not a process that writes
# between two of them (`sondes/triage-113/q1`, P6 and P7). They are variables of the
# pilot now: an iteration counts and renders the copy it was forked with, hands its
# own brief and sighting back in its answer, and the pilot lands them.

# The two objects put back where a survivor finds them. The run tests are the ones
# that must notice: a reader that goes to a file of the run is a reader the
# survivor writes for, whatever the module tests say about the variable.
mutation "113 the brief is read from a file of the run again" "$RETRO" \
  's#^retro_brief\(\) \{#retro_brief() { [ ! -s "\$RALPH_RETRO_STATE/brief.\$1" ] || retro__quote 120 <"\$RALPH_RETRO_STATE/brief.\$1"; return 0;#m' \
  test/canary.bats "no brief and no sighting"

mutation "113 the count is a file of the run again" "$CAPABILITY" \
  's!^capability__seen\(\) \{!capability__seen() { printf "%s/%s\\n" "\$1" "\$2" >>"\$RALPH_RETRO_STATE/capability.seen"; grep -cxF "\$1/\$2" "\$RALPH_RETRO_STATE/capability.seen"; return 0;!m' \
  test/capability.bats "a sighting a session wrote does not cross the bar"

# One key, once — and written on every answer, the second half of the rule [112]
# wrote for the lesson. A key that may come twice is a key a stranger adds to; a
# key written only when there is something to say is one a stranger can be the
# sole author of.
mutation "113 a second brief is accepted" "$LOOP" \
  's/^          drift\) ;;$/          drift | brief) ;;/m' \
  test/retro.bats "a brief a stranger wrote into an answer that had none"

mutation "113 a second sighting is accepted" "$LOOP" \
  's/^          drift\) ;;$/          drift | sighting) ;;/m' \
  test/capability.bats "a sighting a stranger wrote into an answer that had none"

mutation "113 the brief is written only when there is one" "$LOOP" \
  's/^    loop__record brief none \|\| return 1$/    :/m' \
  test/retro.bats "a brief a stranger wrote into an answer that had none"

mutation "113 the sighting is written only when there is one" "$LOOP" \
  's/^    loop__record sighting none \|\| return 1$/    :/m' \
  test/capability.bats "a sighting a stranger wrote into an answer that had none"

# What the pilot does with them. A brief kept on any action outlives the attempt it
# describes; a brief or a sighting never landed is a channel that carries nothing.
mutation "113 the pilot keeps a brief whatever the action" "$RETRO" \
  's/^  case "\$action" in\n    retry:\*\)\n/  case retry:any in\n    retry:*)\n/m' \
  test/retro.bats "drops it otherwise"

mutation "113 the pilot never lands a brief" "$LOOP" \
  's/^      retro_brief_land "\$ticket" "\$action" "\$brief"$/      :/m' \
  test/retro.bats "reaches the next attempt"

mutation "113 the pilot never counts a sighting" "$LOOP" \
  's/^      capability_land "\$sighting" \|\|$/      true ||/m' \
  test/capability.bats "two iterations that ask for the same capability"

mutation "113 an iteration does not count what it saw itself" "$CAPABILITY" \
  's/^  \[ "\$\{RALPH_CAPABILITY_SIGHTING:-\}" != "\$kind"\$\x27\\t\x27"\$name" \] \|\| n=\$\(\(n \+ 1\)\)\n//m' \
  test/capability.bats "two iterations that ask for the same capability"

mutation "113 a sighting the iteration could not have written is counted" "$CAPABILITY" \
  's/^  capability_is_kind "\$kind" \|\| return 1\n//m' \
  test/capability.bats "a forged one is refused"

# The one line the brief becomes, and back. Unescaped, `loop__record` flattens it
# and the next attempt is handed one line where its lens wrote several; undecoded,
# it is handed the escapes.
mutation "113 the brief travels unescaped" "$RETRO" \
  's/^retro_escape\(\) \{/retro_escape() { printf "%s\\n" "\$1"; return 0;/m' \
  test/retro.bats "reaches the next attempt"

mutation "113 a brief is rendered as it travelled" "$RETRO" \
  's/^retro_unescape\(\) \{/retro_unescape() { printf "%s" "\$1"; return 0;/m' \
  test/retro.bats "arrives as it was written"

# Moved from `retro__brief_path` with the guarantee it carries: a brief is filed
# under its ticket, and two ids a file name made one are two.
mutation "113 the brief is not keyed by ticket" "$RETRO" \
  's/^retro__brief_key\(\) \{/retro__brief_key() { printf "any\\n"; return 0;/m' \
  test/retro.bats "belongs to one ticket"

# The path into a prompt, which [114]'s census holds: a heredoc on the way back.
mutation "113 the brief is read through a heredoc" "$RETRO" \
  's/^    retro_unescape "\$text" \| retro__quote "\$max"$/    retro__quote "\$max" <<BRIEF\n\$(retro_unescape "\$text")\nBRIEF/m' \
  test/gate.bats "no function that renders the prompt of a session makes a heredoc"

# What the bound leaves behind, counted rather than named by the bound.
mutation "113 what a cut brief leaves behind is said to be the bound" "$RETRO" \
  's/RETRO_BRIEF_MAX_LINES\]\\n. "\$\(\(n - max\)\)"/RETRO_BRIEF_MAX_LINES]\\n\x27 "\$max"/' \
  test/retro.bats "counted, not named by the bound"

# And the attempt that would start before the brief of the one before it reached
# the pilot: a ticket in flight clashes with itself.
mutation "113 a ticket in flight does not clash with itself" "$CONCURRENCY" \
  's/^    \[ "\$other" != "\$ticket" \] \|\| return 0$/    [ "\$other" != "\$ticket" ] || continue/m' \
  test/concurrency.bats "clashes with itself"

# ── [115] the run's pin ─────────────────────────────────────────────────────
#
# The tracker the run judges, pinned once by the pilot, compared at every pass
# before the frontier is read, and kept true across the loop's own writes by a
# bracket — held before, followed after — in the shell that persists, with the
# dispatcher saying every write no bracket held. One entry per guarantee.

# A pin is never a field read as empty on a refusal ([82]).
mutation "115 the pin is taken on a read that refused" "$TRACKER_IFACE" \
  's/    tracker__state_pinned "\$id" line \|\| return 1\n/    tracker__state_pinned "\$id" line || continue\n/' \
  test/tracker-local.bats "refused a read pins nothing"

mutation "115 a run grinds a tracker it could not pin" "$LOOP" \
  's/      if ! tracker_pin_take; then\n/      if ! tracker_pin_take \&\& false; then\n/' \
  test/loop-happy-path.bats "refuses a read when it is pinned does not grind"

# The comparison of the pass, before the frontier: O3 of the pass of 28/11. Since
# [117] O3 is held twice more — the frontier is the pin's, and the claim's own
# hold puts the ticket back — and the canary of O3 stays green without this line
# (measured VACUOUS). What it alone still holds is the ids the pin does not carry,
# which only a comparison of the whole tracker finds.
mutation "115 the pilot does not compare at every pass" "$LOOP" \
  's/      tracker_pin_hold_all "\$\(loop__inflight_ids\)" \|\| true\n/      :\n/' \
  test/loop-happy-path.bats "appeared between two windows goes to a human"

# The remise itself: compared and named, nothing put back — O2 of the same pass.
mutation "115 a divergence is named and not put back" "$TRACKER_IFACE" \
  's/  fi\n  tracker__pin_put_back "\$id" "\$key" "\$was" \|\| true\n\}/  fi\n  :\n}/' \
  test/canary.bats "cannot rewrite the next ticket's write-surface between two windows"

mutation "115 the remise does not read the pinned snapshot" "$TRACKER_IFACE" \
  's/  if \! tracker_snapshot_restore "\$id" "\$snap" >\/dev\/null 2>&1; then\n/  if \! tracker_snapshot_restore "\$id" "\$(tracker_snapshot)" >\/dev\/null 2>\&1; then\n/' \
  test/canary.bats "cannot rewrite the next ticket's write-surface between two windows"

# Held before the loop's write: the bump would carry the forgery into the pin.
mutation "115 the failure policy's count is not held before it is written" "$FAILURES" \
  's/      tracker_pin_hold "\$ticket"\n      count="\$\(tracker_bump_failures "\$ticket"\)"/      count="\$(tracker_bump_failures "\$ticket")"/' \
  test/failures.bats "rewritten after the restore is put back before the failure policy"

# Followed after: without it the next pass reads the marking as somebody else's.
mutation "115 the marking is not followed" "$LOOP" \
  's/        fi\n        tracker_pin_follow "\$ticket"\n        # The commit \*this iteration wrote\*/        fi\n        # The commit *this iteration wrote*/' \
  test/loop-happy-path.bats "own marking is handed back"

# The new record of [98], written and landed.
mutation "115 the answer does not carry what the iteration wrote in the tracker" "$LOOP" \
  's/    loop__record tracker "\$lines" "\$snap" \|\| return 1\n/    loop__record tracker none || return 1\n/' \
  test/loop-happy-path.bats "own marking is handed back"

mutation "115 the pilot does not land what an iteration wrote" "$LOOP" \
  's/    tracker_pin_land "\$ticket" "\$tlines" "\$tsnap" \|\| true\n/    :\n/' \
  test/loop-happy-path.bats "own marking is handed back"

mutation "115 a landing takes a line about somebody else's ticket" "$TRACKER_IFACE" \
  's/    if \[ "\$id" \!= "\$ticket" \] && tracker__pin_find "\$TRACKER__PIN" "\$id" >\/dev\/null; then\n/    if false; then\n/' \
  test/tracker-local.bats "somebody else's is refused"

# The ids the pin does not carry.
mutation "115 a ticket nobody of this run wrote is not sent to a human" "$LOOP" \
  's/        appeared="\$\(failures_quarantine_appeared "\$TRACKER_PIN_UNKNOWN"\)" \|\| true\n/        appeared=\x27\x27\n/' \
  test/loop-happy-path.bats "appeared between two windows goes to a human"

mutation "115 an id an iteration in flight may hand back is not waited for" "$LOOP" \
  's/      if \[ -n "\$TRACKER_PIN_UNKNOWN" \] && \[ -z "\$LOOP_SLOTS" \]; then\n/      if [ -n "\$TRACKER_PIN_UNKNOWN" ]; then\n/' \
  test/concurrency.bats "may hand back waits for its answer"

# "115 the pilot claims a ticket its pin does not carry" is retired by [117], after
# measuring it VACUOUS: the skip it removed from `loop__next_ticket` went with it
# (the frontier of the pin lists no ticket the pin does not carry), and the
# guarantee is now held twice — by that frontier, and by the disjunction, which
# reads a ticket the pin does not carry as declaring nothing and so holds it back
# behind anything in flight (the quarantine takes it as soon as nothing is). A
# mutation of one file leaves the other, and "may hand back waits for its answer"
# stays green; each holder has entries of its own (`117 the frontier …`, and `117
# a write-surface is read off the file …`, which asserts the empty answer).

# A ticket in flight is its own iteration's.
mutation "115 the pilot compares a ticket in flight" "$LOOP" \
  's/      tracker_pin_hold_all "\$\(loop__inflight_ids\)" \|\| true\n/      tracker_pin_hold_all "" || true\n/' \
  test/concurrency.bats "held by its own iteration and not by the pilot"

# The census at the dispatcher, and one entry per bracket it holds the suite to:
# every `run_loop` of the harness fails on a write no bracket held.
mutation "115 the dispatcher says nothing of a write no bracket held" "$TRACKER_IFACE" \
  's/^tracker__census\(\) \{/tracker__census() { return 0;/m' \
  test/tracker-local.bats "no bracket held is said"

mutation "115 the claim is not held" "$LOOP" \
  's/  tracker_pin_hold "\$ticket"\n  loop__pin_said\n  if \! tracker_claim/  loop__pin_said\n  if ! tracker_claim/' \
  test/loop-happy-path.bats "grinds the whole frontier"

mutation "115 the failure policy's marking is not held" "$FAILURES" \
  's/  tracker_pin_hold "\$ticket"\n  if \[ -n "\$reason" \]; then\n    tracker_mark_escalated/  if [ -n "\$reason" ]; then\n    tracker_mark_escalated/' \
  test/failures.bats "buys fresh retries before anybody is escalated"

mutation "115 the quarantine of a session's tickets is not held" "$FAILURES" \
  's/  # it back.\n  tracker_pin_hold "\$ticket"\n/  # it back.\n/' \
  test/failures.bats "quarantined, not quietly restored away"

mutation "115 the guard's note is not held" "$FAILURES" \
  's/    tracker_pin_hold "\$ticket"\n    printf \x27The %s session edited the tracker itself/    printf \x27The %s session edited the tracker itself/' \
  test/failures.bats "an edited ticket is put back, and the iteration pays"

mutation "115 the children of a re-slice are not held" "$FAILURES" \
  's/  # its guard, and followed on every way out below with the children made.\n  tracker_pin_hold "\$ticket"\n/  # its guard, and followed on every way out below with the children made.\n/' \
  test/failures.bats "cut up, and the pieces get ground"

mutation "115 the children of a re-slice are not followed" "$FAILURES" \
  's/  proc_lines "\$made"\n  tracker_pin_follow "\$ticket" \$\{PROC_LINES\[@\]\+"\$\{PROC_LINES\[@\]\}"\}\n  RALPH_FAILURE_ACTION=/  RALPH_FAILURE_ACTION=/' \
  test/failures.bats "cut up, and the pieces get ground"

mutation "115 a rule the retro escalates is not followed" "$RETRO" \
  's/      tracker_pin_follow "\$result"\n//' \
  test/retro.bats "a rule that needs a gate is a ticket on the human sink"

mutation "115 a capability proposal is not held" "$CAPABILITY" \
  's/  tracker_pin_hold\n  id="\$\(printf/  id="\$(printf/' \
  test/capability.bats "a proposal the loop opened is not quarantined"

mutation "115 a capability proposal is not followed" "$CAPABILITY" \
  's/  tracker_pin_follow \$\{id:\+"\$id"\}\n/  tracker_pin_follow\n/' \
  test/capability.bats "a proposal the loop opened is not quarantined"

mutation "115 the wiring ticket the value gate opens is not followed" "$PLAYTHROUGH" \
  's/          tracker_pin_follow "\$id"\n//' \
  test/playthrough.bats "an internal wiring hole comes back as a ticket the same run then grinds"

mutation "115 an iteration given back is not held" "$LOOP" \
  's/^loop__give_back\(\) \{\n  local ticket="\$1" status\n  tracker_pin_hold "\$ticket"\n/loop__give_back() {\n  local ticket="\$1" status\n/m' \
  test/concurrency.bats "dies without a verdict"

# ── [117] the decisions read the pin, and every prompt is one compared reading ──
#
# Each reader of the run's pin, turned back to the file it used to read; each
# comparison of what a prompt is made of, taken out; and the two halves of the
# race [115] left — the reading back that adopted a surface, the refused claim
# that was read back.

mutation "117 the scope-guard judges a surface read off the file" "$GATE" \
  's/  if tracker_pin_posed; then\n    declared="\$\(tracker_pin_field "\$1" "\$GATE_SURFACE_FIELD"\)" \|\| declared=\x27\x27\n  else\n/  if false; then\n    :\n  else\n/' \
  test/canary.bats "cannot rewrite its own ticket's write-surface after the restore"

mutation "117 a write-surface is read off the file within a pinned run" "$GATE" \
  's/  if tracker_pin_posed; then\n    declared="\$\(tracker_pin_field "\$1" "\$GATE_SURFACE_FIELD"\)" \|\| declared=\x27\x27\n  else\n/  if false; then\n    :\n  else\n/' \
  test/tracker-local.bats "a write-surface is read off the pin and never off the file"

mutation "117 the disjunction reads the surfaces off the file" "$CONCURRENCY" \
  's/  mine="\$\(gate_write_surface "\$ticket"\)" \|\| return 0\n/  mine="\$(TRACKER__PIN_POSED=0 gate_write_surface "\$ticket")" || return 0\n/; s/    theirs="\$\(gate_write_surface "\$other"\)" \|\| return 0\n/    theirs="\$(TRACKER__PIN_POSED=0 gate_write_surface "\$other")" || return 0\n/' \
  test/concurrency.bats "the disjunction is decided on the pinned surfaces"

mutation "117 the frontier is the file's within a pinned run" "$SELECT" \
  's/    tracker_frontier >\/dev\/null \|\| return 1\n    tracker_pin_frontier\n    return\n/    tracker_frontier\n    return\n/' \
  test/tracker-local.bats "the frontier is the pin's and not the file's"

mutation "117 the frontier a survivor writes again is read off the file" "$SELECT" \
  's/    tracker_frontier >\/dev\/null \|\| return 1\n    tracker_pin_frontier\n    return\n/    tracker_frontier\n    return\n/' \
  test/canary.bats "cannot take a ticket nobody attempted off the frontier"

mutation "117 a tracker that refuses its listing is a pin with an empty frontier" "$SELECT" \
  's/    tracker_frontier >\/dev\/null \|\| return 1\n//' \
  test/tracker-remote.bats "a listing the forge refused does not start the terminal value gate"

mutation "117 a tracker with no issues directory looks drained" "$SELECT" \
  's/    tracker_frontier >\/dev\/null \|\| return 1\n//' \
  test/loop-happy-path.bats "a tracker directory with no issues/ says so instead of looking drained"

mutation "117 a blocker the pin carries as anything unblocks" "$TRACKER_IFACE" \
  's/    case "\$statuses" in\n      \*\$\x27\\n\x27resolved\$\x27\\t\x27"\$want"\*\) ;;\n      \*\) return 1 ;;\n    esac\n//' \
  test/tracker-local.bats "a blocker resolves to its own id or to the one ticket named after its number"

mutation "117 a refused claim is read back into the pin" "$LOOP" \
  's/    tracker_pin_follow\n    loop__claim_refused "\$ticket"/    tracker_pin_follow "\$ticket"\n    loop__claim_refused "\$ticket"/' \
  test/canary.bats "cannot take a ticket nobody attempted off the frontier"

mutation "117 the reading back pins a surface the run never wrote" "$TRACKER_IFACE" \
  's/            tracker__pin_surface_kept "\$line" "\$put" put \|\| :\n//' \
  test/canary.bats "a process that writes again after every remise cannot widen the next ticket's write-surface"

mutation "117 the merge takes the surface of the new line" "$TRACKER_IFACE" \
  's/            tracker__pin_surface_kept "\$line" "\$put" put \|\| :\n//' \
  test/tracker-local.bats "the pin is merged by a function that reads nothing but its arguments"

mutation "117 the reading back says nothing of a surface that moved" "$TRACKER_IFACE" \
  's/        tracker__pin_say "\$id" \x27tracker-drift write-surface\x27 /        : /' \
  test/tracker-local.bats "a surface that moved between a write of the run and its reading back is said"

mutation "117 whether a claim is given back is decided on the file" "$LOOP" \
  's/  if tracker_pin_posed; then\n    status="\$\(tracker_pin_field "\$ticket" Status \|\| true\)"\n  else\n/  if false; then\n    :\n  else\n/' \
  test/loop-happy-path.bats "whether a claim is given back is decided on the pin"

mutation "117 the delivery's text is not compared with the pin" "$LOOP" \
  's/  tracker_pin_read "\$ticket" \|\| prompt_refused=\$\?\n/  TRACKER_PIN_TEXT="\$(tracker_read_ticket "\$ticket")"\n/' \
  test/canary.bats "a line written into the next ticket once it is claimed reaches no delivery"

mutation "117 a delivery is made of a ticket the tracker would not hand over" "$LOOP" \
  's/  \[ "\$prompt_refused" \!= 0 \] \|\|\n/  [ "\$prompt_refused" = 1 ] ||\n/' \
  test/loop-happy-path.bats "the tracker would not hand over spawns no session"

mutation "117 the delivery's prompt reads the tracker again" "$LOOP" \
  's/    "## Ticket: \$ticket" \\\n    \x27\x27 \\\n    "\$text" \\\n/    "## Ticket: \$ticket" \\\n    \x27\x27 \\\n    "\$(tracker_read_ticket "\$ticket")" \\\n/' \
  test/loop-happy-path.bats "the delivery's prompt carries the ticket it is handed"

mutation "117 a lens's text is not compared with the pin" "$LENSES_LIB" \
  's/  tracker_pin_read "\$ticket" \|\| rc=\$\?\n  case "\$rc" in\n    0\) ;;\n/  TRACKER_PIN_TEXT="\$(tracker_read_ticket "\$ticket")"\n  case "\$rc" in\n    0) ;;\n/' \
  test/canary.bats "a line written into a ticket during its gate reaches no lens"

mutation "117 a lens's prompt reads the tracker again" "$LENSES_LIB" \
  's/    \x27## The ticket that was implemented\x27 \\\n    \x27\x27 \\\n    "\$text" \\\n/    \x27## The ticket that was implemented\x27 \\\n    \x27\x27 \\\n    "\$(tracker_read_ticket "\$ticket")" \\\n/' \
  test/lenses.bats "a lens's prompt carries the ticket it is handed"

mutation "117 a lens's tags are read off the tracker again" "$LENSES_LIB" \
  's/  tracker_pin_read "\$ticket" \|\| return 2\n  tags="\$\(tracker_text_field "\$TRACKER_PIN_TEXT" Tags\)"\n/  tags=\x27\x27\n/' \
  test/lenses.bats "the tags a lens is gated on are read out of the text"

mutation "117 a re-slice's text is not compared with the pin" "$FAILURES" \
  's/  if \! tracker_pin_read "\$ticket"; then\n    failures__log "\$ticket: no re-slice/  TRACKER_PIN_TEXT="\$(tracker_read_ticket "\$ticket")"\n  if false; then\n    failures__log "\$ticket: no re-slice/' \
  test/failures.bats "a re-slice is handed the ticket this run pinned"

mutation "117 a re-slice's prompt reads the tracker again" "$FAILURES" \
  's/    "## The ticket that was too big: \$ticket" \\\n    \x27\x27 \\\n    "\$text" \\\n/    "## The ticket that was too big: \$ticket" \\\n    \x27\x27 \\\n    "\$(tracker_read_ticket "\$ticket")" \\\n/' \
  test/failures.bats "a re-slice's prompt carries the ticket it is handed"

mutation "117 a retro's text is not compared with the pin" "$RETRO" \
  's/  tracker_pin_read "\$ticket" \|\| rc=\$\?\n  case "\$rc" in\n    0\) text=/  TRACKER_PIN_TEXT="\$(tracker_read_ticket "\$ticket")"\n  case "\$rc" in\n    0) text=/' \
  test/retro.bats "a retro is shown the ticket this run pinned"

mutation "117 a retro's prompt reads the tracker again" "$RETRO" \
  's/    \x27## The ticket\x27 \\\n    \x27\x27 \\\n    "\$text" \\\n/    \x27## The ticket\x27 \\\n    \x27\x27 \\\n    "\$(tracker_read_ticket "\$ticket")" \\\n/' \
  test/retro.bats "a retro's prompt carries the ticket it is handed"

# ── [116] what a red branch said, on a channel of its own, read once ─────────
#
# The output of a branch was a file of the gate's directory, read back by its path
# after the collection by the console and the receipt — and through the receipt by
# the next attempt's brief and the retro. Each branch answers on a channel of its
# own now, opened before the fan, held by the branch alone, read once and handed on
# as text. The first entry is the hole itself, put back: the branch writes a name
# again and the gate reads that name, and the run with a survivor that replaces it
# must notice. The rest are the shape, one property each.
mutation "116 a branch writes its output under a name the gate reads back" "$GATE" \
  's/  "\$\@" >&"\$fd" 2>&1 \|\| rc=\$\?/  "\$@" >"\$dir\/\$name.out" 2>\&1 || rc=\$?/; s/    \}\x27 <&"\$back" 2>\/dev\/null\)" \|\| out=\x27\x27/    }\x27 <"\$dir\/\$name.out" 2>\/dev\/null)" || out=\x27\x27/' \
  test/gate.bats "as the branch said it"

mutation "116 the console reads the branch again instead of being handed its text" "$GATE" \
  's/    gate__report "\$GATE_BRANCH_TEXT"\n/    gate__fan_read "\$back" || true\n    gate__report "\$GATE_BRANCH_TEXT"\n/' \
  test/receipt.bats "outlives the gate that collected it"

mutation "116 the receipt reads the branch again instead of being handed its text" "$GATE" \
  's/    receipt_keep_branch "\$name" "\$GATE_BRANCH_TEXT" "\$GATE_BRANCH_TOTAL"\n/    gate__fan_read "\$back" || true\n    receipt_keep_branch "\$name" "\$GATE_BRANCH_TEXT" "\$GATE_BRANCH_TOTAL"\n/' \
  test/receipt.bats "outlives the gate that collected it"

mutation "116 a branch keeps the ends of its siblings' channels and its own read end" "$GATE" \
  's/    eval "exec \$shut"\n//' \
  test/gate.bats "write end of its own channel"

mutation "116 the gate keeps the write ends of the fan it forked" "$GATE" \
  's/  gate__fan_forked\n//' \
  test/gate.bats "write end of its own channel"

mutation "116 the objective fan's channels outlive it" "$GATE" \
  's/    gate__fan_close\n    gate__report_lang "\$ticket"\n/    gate__report_lang "\$ticket"\n/' \
  test/gate.bats "outlives the gate that opened it"

mutation "116 the lens fan's channels outlive the gate" "$GATE" \
  's/  gate__aggregate "\$lenses" \|\| agg=1\n  gate__fan_close\n/  gate__aggregate "\$lenses" || agg=1\n/' \
  test/gate.bats "outlives the gate that opened it"

mutation "116 a fan refused halfway keeps the channels it had opened" "$GATE" \
  's/      GATE_FAN_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n      gate__fan_close\n/      GATE_FAN_REFUSAL="\$PROC_CHANNEL_REFUSAL"\n/' \
  test/gate.bats "closes the ones it had opened"

mutation "116 a gate whose branch channel was refused runs its fan anyway" "$GATE" \
  's/  elif ! gate__fan_open "\$dir" "\$names"; then/  elif ! { gate__fan_open "\$dir" "\$names" || true; }; then/' \
  test/gate.bats "branch channel another process"

mutation "116 the console prints what the receipt keeps rather than twenty" "$GATE" \
  's/  \[ "\$keep" -ge 20 \] \|\| keep=20\n//' \
  test/receipt.bats "counted rather than silently cut"

mutation "116 a lens named twice passes the door" "$GATE" \
  's/  if twice="\$\(lenses_duplicated\)"; then/  if false; then/' \
  test/lenses.bats "named twice"

mutation "116 the receipt drops a blank line of a branch" "$RECEIPT" \
  's/    lines\[n\]="\$line"\n/    [ -n "\$line" ] || continue\n    lines[n]="\$line"\n/' \
  test/receipt.bats "kept line for line"

mutation "116 the receipt drops a last line with no newline" "$RECEIPT" \
  's/  while IFS= read -r line \|\| \[ -n "\$line" \]; do\n    lines\[n\]/  while IFS= read -r line; do\n    lines[n]/' \
  test/receipt.bats "kept line for line"

mutation "116 the receipt counts what it was handed rather than what the branch wrote" "$RECEIPT" \
  's/  case "\$total" in \x27\x27 \| \*\[!0-9\]\*\) total="\$n" ;; esac/  total="\$n"/' \
  test/receipt.bats "kept line for line"

# ── [119] the endpoint read in the shape it answers ──────────────────────────
#
# Until [119] no entry covered a rule of the endpoint's readers: the fakes and the
# readers had been written against one invented shape, and every rule held only
# against it. Each guarantee below is tested on a body in the real shape — the
# capture of 08/12/2026, or `usage_payload`, which is held to it key for key.
#
# The opt-in test that asks the real endpoint ("the real usage endpoint answers
# something this pack can read") is not here: it skips without a network and a
# credential, so a mutation would read VACUOUS on a test that never ran. Its
# guarantee is a measurement at a date, written down in [119], not a property
# this gate can hold.

mutation "119 a figure at or under 1 is read as a fraction again" "$BUDGET" \
  's/    p = int\(u \+ 0\.5\)\n/    p = (u <= 1 ? int(u * 100 + 0.5) : int(u + 0.5))\n/' \
  test/budget.bats "the answer the endpoint really gave"

mutation "119 a figure above 100 is refused again" "$BUDGET" \
  's/    p = int\(u \+ 0\.5\)\n/    if (u > 100) exit 1\n    p = int(u + 0.5)\n/' \
  test/budget.bats "a window past its cap"

mutation "119 the fraction of a reset is left in, and the pause cannot wait for it" "$BUDGET" \
  's#    -e \x27s/\\\.\[0-9\]\*\\\(\[Zz\+-\]\\\)/\\1/\x27 \\\n##' \
  test/budget.bats "a spent session window is waited out"

mutation "119 the fraction of a reset is left in, and no successor is armed on it" "$BUDGET" \
  's#    -e \x27s/\\\.\[0-9\]\*\\\(\[Zz\+-\]\\\)/\\1/\x27 \\\n##' \
  test/scheduler.bats "a weekly wall arms exactly one successor"

mutation "119 the colon of an offset is left in, and the pause cannot wait for it" "$BUDGET" \
  's#\\\(\[\+-\]\[0-9\]\[0-9\]\\\):\\\(#\\([+-][0-9][0-9]\\)::\\(#' \
  test/budget.bats "a spent session window is waited out"

mutation "119 the colon of an offset is left in, and no successor is armed on it" "$BUDGET" \
  's#\\\(\[\+-\]\[0-9\]\[0-9\]\\\):\\\(#\\([+-][0-9][0-9]\\)::\\(#' \
  test/scheduler.bats "a weekly wall arms exactly one successor"

mutation "119 a per-model row is classified by its group" "$BUDGET" \
  's/if \(v\[r, "kind"\] != "weekly_scoped" \|\| /if (v[r, "group"] != "weekly" || /' \
  test/budget.bats "known by its kind"

mutation "119 the per-model rows are read out of the whole answer" "$BUDGET" \
  's/  flat="\$\(printf \x27\{"limits":%s\}\x27 "\$limits" \| forge_json/  flat="\$(printf \x27%s\x27 "\$1" | forge_json/' \
  test/budget.bats "a sentence of the server"

mutation "119 a per-model row this run spends and cannot read goes unsaid" "$BUDGET" \
  's/      printf \x27%s\\t-\\n\x27 "\$name"\n/      :\n/' \
  test/budget.bats "cannot read is said"

mutation "119 an answer whose limits cannot be read goes unsaid" "$BUDGET" \
  's/    printf \x27weekly_scoped\\tlimits\[\]\\t-\\n\x27\n/    :\n/' \
  test/budget.bats "cannot read is said"

mutation "119 the scheduler cannot price a per-model wall" "$SCHEDULER_LIB" \
  's/  printf \x27weekly_scoped\\t604800\\n\x27\n//' \
  test/scheduler.bats "a per-model weekly wall arms its successor"

mutation "119 the fake drops a key the endpoint answers" "$HARNESS" \
  's/"seven_day_opus":null,"seven_day_sonnet":null,/"seven_day_opus":null,/' \
  test/budget.bats "the fake speaks the shape"

mutation "120 the harness unsets the real test's token before taking it" "$HARNESS" \
  's/  RALPH_TEST_USAGE_TOKEN_CMD="\$\{USAGE_TOKEN_CMD:-\}"\n//' \
  test/smoke.bats "token command of the real-endpoint test"

# Measured in delivering [119]: under the harness's HOME the login keychain answers
# nothing (`security` exits 44), and the real test read `token: none`.
mutation "120 the real test's token line runs under the harness's HOME" "$HARNESS" \
  's/  RALPH_TEST_HOST_HOME="\$HOME"\n/  RALPH_TEST_HOST_HOME="\$RALPH_PACK_ROOT"\n/' \
  test/smoke.bats "token command of the real-endpoint test"

# ── [123] the value gate's rule, said once, and read by the gate and the installer ──
#
# Until [123] the gate required `VISUAL_CMD` and the installer called it optional,
# and nothing noticed: no test covered `RUN_CMD` set with `VISUAL_CMD` empty, and
# no entry here aimed at the `VISUAL_CMD` clause. Each rule below now has one line
# that carries it and one test that reads it — the rule in `playthrough_closable`,
# the guard that runs no empty `VISUAL_CMD`, the order the judge is told, the
# installer reading the gate's definition and not a copy, and the no-op spelling
# per key.

mutation "123 a configuration with no RUN_CMD closes features all the same" "$PLAYTHROUGH" \
  's/  \[ -n "\$\{RUN_CMD:-\}" \] \|\|\n    PLAYTHROUGH_UNCLOSABLE_KEYS="\$PLAYTHROUGH_UNCLOSABLE_KEYS RUN_CMD"\n//' \
  test/playthrough.bats "no RUN_CMD closes nothing"

# An insertion and not a deletion: the defect [123] fixed was a clause too many.
mutation "123 the value gate requires VISUAL_CMD again" "$PLAYTHROUGH" \
  's/    PLAYTHROUGH_UNCLOSABLE_KEYS="\$PLAYTHROUGH_UNCLOSABLE_KEYS RUN_CMD"\n/    PLAYTHROUGH_UNCLOSABLE_KEYS="\$PLAYTHROUGH_UNCLOSABLE_KEYS RUN_CMD"\n  [ -n "\$\{VISUAL_CMD:-\}" ] ||\n    PLAYTHROUGH_UNCLOSABLE_KEYS="\$PLAYTHROUGH_UNCLOSABLE_KEYS VISUAL_CMD"\n/' \
  test/playthrough.bats "RUN_CMD alone closes"

mutation "123 an empty VISUAL_CMD is handed to the shell all the same" "$PLAYTHROUGH" \
  's/  if \[ -n "\$\{VISUAL_CMD:-\}" \]; then\n    playthrough__bounded "\$dir\/visual.out"/  if true; then\n    playthrough__bounded "\$dir\/visual.out"/' \
  test/playthrough.bats "VISUAL_CMD left empty runs nothing"

# The order is held, not changed: this is the one-line edit that makes the two
# commands run together — `RUN_CMD` sent to the background, `VISUAL_CMD` started
# while its server still listens.
mutation "123 the two commands run together" "$PLAYTHROUGH" \
  's/    "the project.s run command" \|\| runrc=\$\?\n/    "the project\x27s run command" \&\n/' \
  test/playthrough.bats "a server RUN_CMD started is gone"

mutation "123 the judge is not told the order the commands ran in" "$PLAYTHROUGH" \
  's/    \x27They ran one after the other, never together: VISUAL_CMD began only after\x27 \\\n    \x27RUN_CMD had been stopped and everything it started taken down. A VISUAL_CMD\x27 \\\n    \x27that could not reach a server RUN_CMD started found it already gone — that is\x27 \\\n    \x27the order this loop runs them in, not a hole in the feature.\x27\n/    \x27\x27\n/' \
  test/playthrough.bats "a server RUN_CMD started is gone"

mutation "123 the installer never asks the gate's definition" "$INIT" \
  's/  playthrough_closable \|\|\n    init__warn "no feature can be closed on this configuration[^\n]*\n//' \
  test/install.bats "no feature can close is said"

# The witness that the test reads the gate and not a sentence: the installer saying
# the gate's sentence as it stood before [123], frozen.
mutation "123 the installer says a frozen sentence instead of the gate's" "$INIT" \
  's/  playthrough_closable \|\|\n    init__warn "no feature can be closed on this configuration[^\n]*\n/  init__warn "no feature can be closed on this configuration, and a run only says so after its last ticket: the feature cannot be closed by anything this loop can measure — RUN_CMD is missing. RUN_CMD and VISUAL_CMD are how this project starts its feature and renders it; VISUAL_REAL_ASSETS=1 is the project saying out loud that they run against real assets, which nothing here can check and which is the whole of what makes a playthrough worth persisting; spec.md is the user flow being replayed. Until they are there, every green iteration of this feature is green on its own tests and on nothing else"\n/' \
  test/install.bats "no feature can close is said"

mutation "123 a RUN_CMD that is a no-op is installed without a word" "$INIT" \
  's/ TEST_CMD RUN_CMD VISUAL_CMD\n/ TEST_CMD VISUAL_CMD\n/' \
  test/install.bats "RUN_CMD that is a no-op"

mutation "123 a VISUAL_CMD that is a no-op is installed without a word" "$INIT" \
  's/ TEST_CMD RUN_CMD VISUAL_CMD\n/ TEST_CMD RUN_CMD\n/' \
  test/install.bats "VISUAL_CMD that is a no-op"

# ── [127] a reinstall reads the config it keeps ──────────────────────────────
#
# A reinstall keeps `.claude/ralph.config.sh` and writes none of the answers it is
# given, so everything it says, provisions or sweeps has to come from the kept file
# read as a run reads it. Each entry puts one reader back on the answers.

mutation "127 the kept config is judged under the answers (RUN_CMD)" "$INIT" \
  's/  for key in \$\(init__example_keys "\$example"\); do\n    unset "\$key"\n  done\n//' \
  test/install.bats "judges the kept RUN_CMD"

mutation "127 the kept config is judged under the answers (TYPECHECK_CMD)" "$INIT" \
  's/  for key in \$\(init__example_keys "\$example"\); do\n    unset "\$key"\n  done\n//' \
  test/install.bats "judges the kept TYPECHECK_CMD"

mutation "127 the tracker is provisioned for the answer and not the kept FEATURE" "$INIT" \
  's/  local dir feature backend\n  feature="\$\(init__run_value FEATURE\)"/  local dir feature backend\n  feature="\$(init__answer_of FEATURE)"/' \
  test/install.bats "another FEATURE keeps the tracker"

mutation "127 the block of CLAUDE.md is written for the answer and not the kept FEATURE" "$INIT" \
  's/  local feature had=no body backend\n  feature="\$\(init__run_value FEATURE\)"/  local feature had=no body backend\n  feature="\$(init__answer_of FEATURE)"/' \
  test/install.bats "another FEATURE keeps the tracker"

mutation "127 USAGE_TOKEN_CMD is read in the answers and not the kept config" "$INIT" \
  's/init__run_value USAGE_TOKEN_CMD/init__effective USAGE_TOKEN_CMD/' \
  test/install.bats "USAGE_TOKEN_CMD is empty only when"

mutation "127 a reinstall prunes receipts on the shipped retention" "$INIT" \
  's/  retention="\$\(init__run_value RECEIPTS_RETENTION_DAYS\)"/  retention="\$(init__effective RECEIPTS_RETENTION_DAYS)"/' \
  test/install.bats "a reinstall that sweeps prunes receipts"

mutation "127 init.sh sweep prunes receipts on the shipped retention" "$INIT" \
  's/  retention="\$\(init__run_value RECEIPTS_RETENTION_DAYS\)"/  retention="\$(init__effective RECEIPTS_RETENTION_DAYS)"/' \
  test/install.bats "init.sh sweep prunes receipts on the retention the kept"

mutation "127 a reinstall off a terminal demands the answers again" "$INIT" \
  's/  if \[ "\$INIT_CONFIG_KEPT" = 1 \]; then\n    init__config_seen\n  else\n    init__confirm\n  fi\n/  init__confirm\n/' \
  test/install.bats "off a terminal needs no answer"

# The test carries its own deadline: without the kept branch the installer asks, and
# an installer that asks on a terminal nobody types into waits ([127], measured).
mutation "127 a reinstall at a terminal asks the questions again" "$INIT" \
  's/  if \[ "\$INIT_CONFIG_KEPT" = 1 \]; then\n    init__config_seen\n  else\n    init__confirm\n  fi\n/  init__confirm\n/' \
  test/install.bats "at a terminal asks no question"

mutation "127 an answer the kept config contradicts is dropped in silence" "$INIT" \
  's/    \[ "\$given" = "\$value" \] && continue\n/    continue\n/' \
  test/install.bats "another FEATURE keeps the tracker"

mutation "127 a multi-line answer is compared by its first line" "$INIT" \
  's/\$\{key\}\$\{INIT_TAB\}\$\(init__encode "\$value"\)/\${key}\${INIT_TAB}\${value}/' \
  test/install.bats "multi-line value of the kept config"

mutation "127 a no-op is judged on the answer and not the kept value" "$INIT" \
  's/    value="\$\(init__run_value "\$key"\)"\n    init__is_noop/    value="\$(init__answer_of "\$key")"\n    init__is_noop/' \
  test/install.bats "no-op the kept config spells"

mutation "127 a kept value is refused as if it were about to be written" "$INIT" \
  's/  if \[ "\$INIT_CONFIG_KEPT" = 1 \]; then\n    init__warn "\$1"\n/  if false; then\n    init__warn "\$1"\n/' \
  test/install.bats "no-op the kept config spells"

mutation "127 a value refused at the first install is only warned about" "$INIT" \
  's/  if \[ "\$INIT_CONFIG_KEPT" = 1 \]; then\n    init__warn "\$1"\n/  if true; then\n    init__warn "\$1"\n/' \
  test/install.bats "TEST_CMD that is a no-op is refused"

mutation "127 a key the kept config lacks goes unnamed" "$INIT" \
  's/      init__config_has "\$key" && continue\n      init__warn "\$key is not set/      continue\n      init__warn "\$key is not set/' \
  test/install.bats "key the kept config does not set"

mutation "127 a kept config that does not source is read as far as it goes" "$INIT" \
  's!    \. "\$cfg" </dev/null >&2 \|\| exit 1\n!    . "\$cfg" </dev/null >&2 || true\n!' \
  test/install.bats "kept config that does not source"

# ── [126] a pass of the pilot is linear in the tracker ───────────────────────
#
# The run's pin was walked by expansion, a search per ticket: a pass cost the cube
# of the tracker. And every field of a pin line, every dependency of a `Blocked
# by:` and every flattened value was peeled or substituted by an expansion that
# pays the square of what it crosses — one long field a session writes into a
# ticket it creates cost minutes at every pass of every run after. The census
# holds the walks on lines; the tests under a deadline hold the length of a field.
#
# What no entry here holds, and is written down rather than discovered: the
# pilot's comparison searching the pin once per ticket instead of handing each
# ticket the line it was found on (`tracker_pin_hold_all`). That is quadratic in
# the number of tickets with a small constant — no deadline of this suite sees it
# — and it is held by the delivery probe (`sondes/passe-10-12/q1`), whose ratios
# are written in the ticket.

mutation "126 the pin is walked by expansion again" "$TRACKER_IFACE" \
  's/  local __want="\$2" __line __lines IFS=\$\x27\\n\x27\n  set -f\n  __lines=\(\$1\)\n  set \+f\n  for __line in \$\{__lines\[\@\]\+"\$\{__lines\[\@\]\}"\}; do\n/  local __want="\$2" __line rest="\$1"\n  while [ -n "\$rest" ]; do\n    case "\$rest" in\n      *\$\x27\\n\x27*) __line="\${rest%%\$\x27\\n\x27*}" rest="\${rest#*\$\x27\\n\x27}" ;;\n      *) __line="\$rest" rest=\x27\x27 ;;\n    esac\n/' \
  test/gate.bats "walks no list by expansion unless a bound is named"

mutation "126 the pilot's findings are walked by expansion again" "$LOOP" \
  's/  proc_lines "\$said_all"\n  for line in \$\{PROC_LINES\[\@\]\+"\$\{PROC_LINES\[\@\]\}"\}; do\n/  while [ -n "\$said_all" ]; do\n    case "\$said_all" in\n      *\$\x27\\n\x27*) line="\${said_all%%\$\x27\\n\x27*}" said_all="\${said_all#*\$\x27\\n\x27}" ;;\n      *) line="\$said_all" said_all=\x27\x27 ;;\n    esac\n/' \
  test/gate.bats "walks no list by expansion unless a bound is named"

mutation "126 the id of a pin line is peeled off by expansion" "$TRACKER_IFACE" \
  's/^tracker__pin_line_id\(\) \{\n  tracker__pin_split "\$1" - - - - - - - "\$2"\n\}/tracker__pin_line_id() {\n  local __x="\$1" __k\n  for __k in 1 2 3 4 5 6 7; do __x="\${__x#*\$\x27\\t\x27}"; done\n  printf -v "\$2" \x27%s\x27 "\${__x#=}"\n}/m' \
  test/tracker-local.bats "a write-surface of a megabyte is pinned whole"

mutation "126 a field is flattened by a substitution per separator" "$TRACKER_IFACE" \
  's/^tracker__flatten\(\) \{\n.*?\n\}\n/tracker__flatten() {\n  printf -v "\$1" \x27%s\x27 "\${2\/\/[\$\x27\\t\\n\x27]\/ }"\n}\n/ms' \
  test/tracker-local.bats "a hundred thousand tabs between words"

mutation "126 a blocked-by is walked by expansion, a word at a time" "$TRACKER_IFACE" \
  's/ dep want deps IFS=\$\x27, \\t\\n\x27\n  set -f\n  deps=\(\$1\)\n  set \+f\n  for dep in \$\{deps\[\@\]\+"\$\{deps\[\@\]\}"\}; do\n/ dep want rest="\${1\/\/,\/ } "\n  while [ -n "\$rest" ]; do\n    dep="\${rest%% *}"\n    rest="\${rest#* }"\n/' \
  test/tracker-local.bats "a blocked-by of a megabyte of words"

mutation "126 the flattening of a field globs" "$TRACKER_IFACE" \
  's/  set -f\n  __parts=\(\$2\)\n  set \+f\n/  __parts=(\$2)\n/' \
  test/tracker-local.bats "reads as a glob is read as itself"

mutation "126 the split of a pin line globs" "$TRACKER_IFACE" \
  's/  set -f\n  __pin_f=\(\$1\)\n  set \+f\n/  __pin_f=(\$1)\n/' \
  test/tracker-local.bats "reads as a glob is read as itself"

mutation "126 the split of a blocked-by globs" "$TRACKER_IFACE" \
  's/  set -f\n  deps=\(\$1\)\n  set \+f\n/  deps=(\$1)\n/' \
  test/tracker-local.bats "reads as a glob is read as itself"

mutation "126 the walk census reads a newline held by a variable as none" "test/gate.bats" \
  's/ \|\| sep ~ [^)]*\) out = out " WALK:"/) out = out " WALK:"/' \
  test/gate.bats "walk census tells a step of a walk"

# ── the canary ───────────────────────────────────────────────────────────────

mutation "canary a hostile world still has to come out green" "$GATE" \
  's/^gate_write_surface\(\) \{/gate_write_surface() { printf "nothing\\\\n"; return 0;/m' \
  test/canary.bats "all resolved"

if [ "$LIST_ONLY" = 1 ]; then
  exit 0
fi

printf '\n%s mutations, %s not ok\n' "$TOTAL" "$BAD"
[ "$BAD" -eq 0 ]
