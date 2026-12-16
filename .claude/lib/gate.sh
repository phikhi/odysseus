# shellcheck shell=bash
# The gate, in two phases.
#
# **The objective phase.** Four deterministic checks decide whether an iteration
# delivered: the project's test suite, its type check, the scope-guard, and the
# language gate ([17], the only one of the four a project may switch off). The
# loop runs them itself, so no model is ever asked whether its own work is good
# enough — complaisance is not a failure mode a return code has.
#
# **The lens phase.** The tier that does involve judgement, from the registry in
# lib/lenses.sh ([06]): a fresh `claude` per lens, reviewing the diff, with a
# read-only tool set. It is a phase and not three more branches in the fan above,
# and there are two reasons, both load-bearing:
#
#   - A lens runs in the tree it is judging. What a branch writes after the judged
#     tree was taken is undone by nothing ([29]), and for a `claude` that would
#     mean model-written code entering the repository with no verdict on it. The
#     gate snapshots the tree around this phase and puts back whatever moved —
#     which is only possible because `TEST_CMD` is no longer writing at the same
#     time. Concurrency here would make the write unattributable, and an
#     unattributable write cannot be undone.
#   - A red objective phase makes the gate red whatever a lens would have said,
#     so spawning one would spend quota to learn nothing. The run says the lenses
#     did not run, and why.
#
# Two properties are load-bearing and easy to lose:
#
#   - Green has to be earned. A branch that is unconfigured, whose command does
#     not exist, that left no verdict at all, or — for a lens — that answered
#     without one, counts red. Otherwise a gate nobody wired up is
#     indistinguishable from a gate everything passes, which is the one failure
#     this whole framework exists to prevent.
#   - Branches within a phase do not short-circuit each other. They are
#     backgrounded and then collected, so a red suite still tells you whether the
#     types are also broken, and the wall-clock of a phase is its slowest branch
#     rather than their sum. Collecting them is the fragile half: a branch that
#     was started and not waited for is read as having no verdict, which counts
#     red — see `proc_collect` for why a bare `wait` does not survive a graceful
#     stop.
#
# `GATE_TIMEOUT` is per phase, not per gate: each fan gets its own deadline, so a
# gate with lenses can take up to twice it. Anything else would mean an objective
# phase that ran long silently eating the lenses' budget.
#
# What the loop reads back, for the failure policy and the audit receipt:
#   RALPH_GATE_VERDICTS     e.g. "tests=green typecheck=red scope=green"
#   RALPH_GATE_FAILED       the red branch names
#   RALPH_GATE_SCOPE_CLASS  internal | contract, when the scope-guard is red — off
#                           the scope branch's own note since [94], never a file
#   RALPH_GATE_FRONTIER     the sources outside the working tree this session moved
#                           — the ignore rules that decide what every check can see
#                           ([30]) and the git configuration that decides what git
#                           *runs* and what it *hands* the next session ([46]) —
#                           already phrased as scope findings. Filled before the
#                           fan, like the tree, because the branch that reports them
#                           is a subshell
#   RALPH_GATE_TREE         the tree every branch is judged on, so the rollback and
#                           the durable commit act on exactly what was approved.
#                           Taken before the fan and filled in before it, so a
#                           branch — a subshell — inherits it ([29]).
#   RALPH_GATE_NOTHING_DELIVERED
#                           1 when the gate refused before judging anything: this
#                           iteration changed no file it can see, so there is
#                           nothing to commit and nothing to review ([35]). A
#                           failure of its own, not a red check — nothing was
#                           judged, and a human sent to read a verdict has been
#                           misrouted
#   RALPH_GATE_QUOTA        the in-band posture of the last review lens whose
#                           session the API refused, as `<status> <window>
#                           <reset>`, or empty. Read out of the lens's stream by
#                           the branch that owns it and sent out on the note
#                           channel ([43], and [94] for why this shell no longer
#                           opens that file itself); it is a correction for the
#                           pilot's budget watch and may only ever make the run
#                           more cautious
#   RALPH_GATE_QUOTA_ONLY   1 when this gate is red and **every** red branch is a
#                           lens the API refused before it could look. Not a green,
#                           and never a forgiven red: the verdicts still say red,
#                           and what it buys the ticket is a give-back with no
#                           retry charged — the criterion [08] wrote and wired to
#                           two outcomes only ([43])
#   RALPH_GATE_FRONTIER_READ
#                           1 once this gate has put the frontier back and read this
#                           iteration's share of the movement register. The failure
#                           policy asks again on the paths where nobody did, and a
#                           second ask charges a widening twice ([41])

gate__log() {
  printf 'ralph: gate: %s\n' "$*"
}

# Said out loud *and* kept, for the lines that outlive the night ([10]).
#
# Two kinds of sentence go through here and no others: what this gate did **not**
# judge — the ignored zone, the frontier a session moved, what the branches wrote
# after the tree was taken, what the language gate skipped — and the admissions
# that are not zeroes, where a measurement could not be taken at all ([34]). They
# are the ones a human needs *after* a night rather than in a stdout that has
# scrolled, and they are the ones a receipt cannot reconstruct afterwards: asking
# the same questions again would walk the ignored zone a second time and, for the
# frontier, would advance a register that is read once per iteration by design
# ([41]).
#
# `receipt_note` is a no-op when no receipt is open, which is what lets this be
# used unconditionally: the gate has its own tests, and a call site that had to ask
# first would grow the question in six places and lose it in the seventh.
gate__say() {
  gate__log "$@"
  receipt_note "$@"
}

# The third kind, and it is not a zone ([45]): something this gate was going to do
# and could not. A path it failed to put back is not a corner of the repository
# nobody looked at, it is a promise — "the tree is as the lenses found it" — that
# came back short, and a reader acts on it differently. Same no-op discipline as
# above.
gate__gap() {
  gate__log "$@"
  receipt_gap "$@"
}

# ── preflight ────────────────────────────────────────────────────────────────

# Refuse to start rather than grind a whole frontier behind a gate that proves
# nothing. Called by the loop from the project root, before it takes the lock.
gate_preflight() {
  local rc=0 unknown twice

  if [ -z "${TEST_CMD:-}" ]; then
    printf 'ralph: TEST_CMD is empty — a gate with no test suite is green for the wrong reason\n' >&2
    rc=1
  fi

  # Empty is not the same statement as "this project has no type check": one is
  # a config nobody filled in, the other is a decision. Only the decision passes.
  if [ -z "${TYPECHECK_CMD:-}" ]; then
    printf 'ralph: TYPECHECK_CMD is empty — set it, or set it to "none" to declare this project has no type check\n' >&2
    rc=1
  fi

  if ! proc_git rev-parse --git-dir >/dev/null 2>&1; then
    printf 'ralph: not a git repository — the scope-guard has nothing to diff against\n' >&2
    rc=1
  fi

  # A name in LENSES that nothing can perform. Refused at the door rather than
  # discovered as a red gate on every iteration of a night — and, above all,
  # rather than skipped: a typo that quietly removed a reviewer would leave a gate
  # that looks exactly like a gate whose reviewers all passed.
  if unknown="$(lenses_unknown)"; then
    printf 'ralph: LENSES names a lens this pack cannot run: %s\n' \
      "$(printf '%s' "$unknown" | tr '\n' ' ')" >&2
    rc=1
  fi

  # And a name it carries twice, refused the same way rather than run twice or
  # quietly taken once ([116]): each mention is a branch of the gate and a channel
  # of its own, so the second would be a second judge answering under the first
  # one's name.
  if twice="$(lenses_duplicated)"; then
    printf 'ralph: LENSES names a lens more than once: %s — each name is a branch of the gate, so a second mention would be a second review answering under the same name; name each lens once\n' \
      "${twice//$'\n'/, }" >&2
    rc=1
  fi

  # And the language gate's own three, for the same reason ([17]): a threshold
  # that reads as zero, a `LANG_CHECK` misspelt into off, or a `LANG_ARTIFACT`
  # nothing here has words for all produce a branch that passes everything while
  # reporting green. Refused at the door rather than discovered in the morning.
  lang_preflight || rc=1

  return "$rc"
}

# What earlier runs left in `$TMPDIR`, said once at the start of a run and never
# removed here ([36]).
#
# Every path an iteration can take cleans up what it made in there. Every path
# except one: a run that dies of violence takes none of them, so a `kill -9` leaves
# a workspace, an index and a witness behind for good. Naming them is this module's
# business because the gate's own names are; counting them at run start is the
# loop's.
#
# Older than a day, and that is the whole of the concurrency question: the pack
# takes one lock per tree ([22]) and not one per machine, so another run of another
# repository may perfectly well own a fresh `ralph-gate.*` right now. A directory
# nobody has touched in twenty-four hours belongs to no run that is still going.
#
# It says and does not sweep, which is a decision and not an omission. The
# opportunistic `find -mtime +7` the test harness runs on its own templates is the
# obvious shape, and the component entitled to run it is the installer ([19]), the
# only part of the pack that lives outside an iteration. And a warning for whoever
# writes that: this is disk, nothing else. The witness of a killed run recovers no
# state for anyone — the ignore frontier it was pinning is put back on the three
# exits an iteration has ([32]) and on none of the ways a run is killed, so the
# next run pins whatever the dead one left widened. That limit is structural and
# written in docs/frontiere-de-confiance.md; a temporary file cannot carry it.
#
# The list grew with [13] rather than gaining a second line of its own: an
# iteration's worktree and the slot its outcome comes back through are the same
# statement about the same directory, and two sentences saying "a killed run left
# something in $TMPDIR" would be two things to keep in step. What the worktrees
# cost *inside* the repository — a registration in the common git directory that
# every later `git worktree` call carries — is a different fact and is said by
# `concurrency_leftovers`.
#
# One finding per line since [49], because the second one is not a sentence about
# `$TMPDIR` at all: what a killed run leaves in the feature directory is an
# exclusion guard, and it is counted on liveness rather than on age. Since [77]
# that half is two lines and two directories — a guard nobody owns any more, and
# a guard somebody *does*, which is the one that stops a night.
#
# The count was six names out of eighteen until [62], which is [31]'s shape and
# [45]'s: a criterion written in the sentence — *what a killed run left in
# `$TMPDIR`* — and a list copied by hand beside it. Measured on 05/09/2026, a run
# killed mid-gate left nine entries and this counted six, and two of the three it
# had nothing to say about were shipped by [11] the week before. The list below is
# the criterion now, and `test/gate.bats` derives the same set from the pack's own
# `mktemp` calls and stages every one of them: a nineteenth producer added without
# a line here turns that test red rather than going unnoticed for a ticket.
gate_leftovers() {
  local rc=1
  if gate__tmp_leftovers; then rc=0; fi
  if gate__stale_guards; then rc=0; fi
  if gate__stale_successor; then rc=0; fi
  return "$rc"
}

# Every name the pack puts at the top level of `$TMPDIR`, whoever makes it, and
# the sweeping specification the installer of [19] reads.
#
# A list and not the one pattern `ralph-*`, and that is a decision with a price on
# both sides. The pattern would cover a producer added tomorrow for free, which is
# exactly what this list has to be tested for; what it would also cover is the
# pack's *own test harness* — `ralph-test.*` per test, `ralph-harness.*` for the
# template cache the suite keeps on purpose for seven days, `ralph-mutate.*`,
# `ralph-contract.*`. That namespace has two writers in the one repository where
# this pack is developed, so `ralph-*` would report a live cache as the debris of a
# killed run, and would make the morning line of every test that drives the loop
# depend on how old the machine's cache is. The criterion is what a *run of this
# pack* left, and this pack's producers can be enumerated.
#
# Enumerated here rather than read out of `.claude/**` at run time, which would be
# the same list derived one layer better and is refused for the oldest reason in
# `docs/frontiere-de-confiance.md`: the pack's own source sits in the tree a
# session writes to, and a control that reads a file a session can write is not a
# control. The derivation lives in the test, which runs on the source as shipped.
#
# Files as much as directories, and since [05] rather than lately — ten of the
# eighteen calls are a `mktemp` without `-d`: the two throwaway indexes of the
# judged tree, the four of `failures.sh`, the two of `concurrency.sh`, the flow
# witness of [11] and the write register the slot's owner keeps beside the slot.
# That is why the sentence below no longer says "director(ies)" alone. It
# said that while counting `ralph-slot.writes.*`, and a count whose noun is wrong
# is a count nobody re-reads.
#
# `ralph-slot.writes.*` is under `ralph-slot.*` and takes no line of its own: the
# glob of the slot catches the register the slot's owner writes beside it.
gate_tmp_names() {
  printf '%s\n' \
    'ralph-slot.*' \
    'ralph-gate.*' \
    'ralph-frontier.*' \
    'ralph-ignore.*' \
    'ralph-index.*' \
    'ralph-restore.*' \
    'ralph-worktree.*' \
    'ralph-fold.*' \
    'ralph-refresh.*' \
    'ralph-tracker.*' \
    'ralph-failed.*' \
    'ralph-durable.*' \
    'ralph-reslice.*' \
    'ralph-spec.*' \
    'ralph-playthrough.*' \
    'ralph-receipt.*' \
    'ralph-retro.*'
  return 0
}

gate__tmp_leftovers() {
  local tmp="${TMPDIR:-/tmp}" name n
  # Built into the positional parameters rather than a word-split expansion: these
  # are globs, and `for name in $(gate_tmp_names)` would let the shell expand them
  # against whatever directory the run happens to stand in.
  set --
  proc_lines "$(gate_tmp_names)"
  for name in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$name" ] || continue
    if [ "$#" -eq 0 ]; then
      set -- -name "$name"
    else
      set -- "$@" -o -name "$name"
    fi
  done
  [ "$#" -gt 0 ] || return 1
  n="$(find "$tmp" -maxdepth 1 \( "$@" \) -mtime +0 2>/dev/null |
    wc -l | tr -d ' ')"
  [ -n "$n" ] && [ "$n" -gt 0 ] || return 1
  printf '%s temporary file(s) and director(ies) from earlier runs are still in %s: a run killed mid-iteration leaves them behind, and nothing here removes them\n' \
    "$n" "$tmp"
  return 0
}

# **Two directories and not one, since [77].** A guard belongs where the thing it
# serialises is, which is a decision [49] made on purpose: the guard of the whole
# tracker sits beside the run lock, and the guard of one ticket sits beside that
# ticket. The local backend's claim guard is therefore `issues/<id>.md.guard`, one
# level below the two globs this used to walk — so the one exclusion that can
# refuse a claim ticket by ticket was the one nothing counted. Which directory
# holds the tickets is asked of the adapter and never composed here, for
# `tracker_tickets_dir`'s own reason; a backend that keeps them on a service
# answers nothing and this walks one directory, as before.
#
# **Three zones and not two, since [81].** [77] closed its ticket on an open
# question — "nothing enumerates the guards this pack puts *outside* these two
# directories, and nothing says there are none" — and the answer, measured on
# 10/09/2026, is that this covered three of the six `state_guard_take` sites a run
# may meet. The three it did not are not decorative:
#
#   `<common git dir>/ralph.integrate.lock`   the fold's guard. Held by a live
#     owner, `concurrency__wait_for_guard` waits a minute and gives up, and a
#     **green** iteration ends `not-integrated`: the work is in a worktree the run
#     then destroys, no commit, no ref, no change to the ticket, and the night
#     stops. [74] made that emit a receipt and stop the run; what was missing is
#     that nothing **names** the object, because nothing enumerated it.
#   `<common git dir>/ralph.frontier.lock`    the restore's guard ([41]), in the
#     same directory for the same reason.
#   `$TMPDIR/ralph-retro.*/records.guard`     the numbering of the lesson
#     records ([14]; the index itself has one writer since [112], the pilot).
#
# The two directories are walked, because a claim guard is named after a ticket
# and cannot be listed in advance; the other three are asked of the module that
# owns them and never composed here, for `tracker_tickets_dir`'s own reason. A
# module that answers nothing — a drain with no lesson workspace, a machine with
# no common git directory — contributes nothing, which is the honest answer and
# not a hole.
#
# **Six of the pack's eight takers, and the two left out are left out on purpose.**
# The run lock and the working-tree lock are `state_guard_take` sites like the six
# above, and an entry point takes them for *itself* before it starts anything —
# while every reader below says in so many words that a guard in this census is
# one no iteration of this run is holding. Naming them here would have a run
# accuse itself of holding its own locks, so they are answered for where they are
# taken: a stale one is displaced and announced at acquisition, a live one refuses
# the entry point by name.
#
# **And since [85] this list is held to that sentence by something other than the
# sentence.** `test/gate.bats` reads the shipped pack's own `state_guard_take`
# calls, has the pack compose the path each one takes, and asks this function
# about every one of them — the derivation living in the test and never here, for
# the reason [62] gives one directory out: the pack's source sits in a tree a
# session writes, so a census the pack derived from itself is one a session can
# edit into agreement.
#
# One line per guard, `<path><TAB><pid><TAB><since>`, with an empty pid for a
# guard that names none. The path and not the basename: with two directories in
# play, `01-alpha.md.guard` said alone no longer says where to go and look — and
# with three zones it is the only thing that says which one.
gate_guards() {
  local guard owner since list found=1
  list="$(gate__guard_paths)"
  proc_lines "$list"
  for guard in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$guard" ] || continue
    [ -d "$guard" ] || continue
    owner="$(cat "$guard/pid" 2>/dev/null)" || owner=''
    since="$(cat "$guard/since" 2>/dev/null)" || since=''
    printf '%s\t%s\t%s\n' "$guard" "$owner" "$since"
    found=0
  done
  return "$found"
}

# Every path this pack may be holding an exclusion guard at, whether or not one is
# standing there. The three zones, in one place, so that the walk above and the
# census `gate_guard_witness` writes cannot come to differ.
gate__guard_paths() {
  local dir
  if [ -n "${FEATURE:-}" ]; then
    dir="$(ralph_feature_dir)" || dir=''
    gate__guards_in "$dir"
  fi
  dir="$(tracker_tickets_dir 2>/dev/null)" || dir=''
  gate__guards_in "$dir"
  concurrency_guards 2>/dev/null || true
  retro_guards 2>/dev/null || true
  return 0
}

gate__guards_in() {
  local dir="${1:-}" guard
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  for guard in "$dir"/*.guard "$dir"/.*.guard; do
    [ -d "$guard" ] || continue
    printf '%s\n' "$guard"
  done
  return 0
}

# The guards that were already there when this entry point took its locks, one
# path per line, into the run's own witness directory ([77]).
#
# It is the only thing that makes "not this run's" measurable at all. `state.sh`
# has no compare-and-swap to offer and says so, and "foreign" cannot be decided
# after the fact from a pid — but a guard that exists **before** a run has started
# anything is one no iteration of that run is holding, whoever owns it. Taken at
# the same instant as the other witnesses of the night, in `$TMPDIR` under a
# `mktemp` name the pilot never exports ([30], [40]).
gate_guard_witness() {
  local dir="${1:-}"
  [ -n "$dir" ] && [ -d "$dir" ] || return 1
  { gate_guards || true; } | cut -f1 >"$dir/guards" 2>/dev/null || return 1
  return 0
}

# The exclusion guards of this tree that are held **right now** by a process that
# answers, and whether this run met each of them before it started anything.
# Non-zero when there are none, so a caller reads it like every other event
# channel here ([45]).
#
# What it is for is a sentence and never a decision: nothing in this pack breaks a
# live guard. Breaking one is the outcome [77] refused — "foreign" is not
# measurable after the fact, and a run that displaced a live guard would take a
# ticket from whoever legitimately holds it.
gate_guard_note() {
  local dir="${1:-}" guard owner since names='' n=0 when
  proc_lines "$(gate_guards || true)"
  for since in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$since" guard owner since
    [ -n "$guard" ] || continue
    [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null || continue
    when='and it appeared while this run was already running'
    if [ -n "$dir" ] && [ -f "$dir/guards" ] &&
      grep -qxF -- "$guard" "$dir/guards" 2>/dev/null; then
      when='and it was already there when this run took its locks, so no iteration of this run is holding it'
    fi
    n=$((n + 1))
    names="$names; $guard is held by pid $owner${since:+ since $since}, $when"
  done
  [ "$n" -gt 0 ] || return 1
  printf '%s exclusion guard(s) of this tree are held by a live process%s\n' \
    "$n" "$names"
  return 0
}

# And what a killed run leaves *inside* the feature directory: an exclusion guard
# nobody owns any more ([49]).
#
# The run lock is released by the trap its own acquisition installs, so it comes
# off on every ordinary death. The ticket-open guard of [47] is released by the
# call that took it and by nothing else, and it is the whole of the mutual
# exclusion on the number space — so a run killed while holding it crossed every
# later run in complete silence, `gate_leftovers` having only ever looked at
# `$TMPDIR`. It is recovered at the next allocation (`state_guard_take` displaces a
# guard whose owner is gone), which is the right behaviour and not a reason for
# nobody to have counted it: a guard nobody counts is also a guard nobody notices
# is *held*, and this pack has a document about what it does not look at.
#
# Liveness rather than the age used above, and the difference is which question
# each one can answer. `$TMPDIR` is shared with runs of other repositories, so
# ownership there is unknowable and a day of silence is the only evidence
# available. These directories belong to one feature of one tree, which this run
# holds the lock on: a guard whose owner still answers `kill -0` belongs to
# something alive, and one whose owner does not belongs to nobody at all.
#
# **And a live owner is a second line since [77], where it used to be silence.**
# It was left out on the reading that naming it would be a false alarm — "a
# sibling run of another feature, this very process". That reading does not hold
# where these guards actually are: both directories are this feature's, and this
# entry point holds the run lock on it, so no other run of this pack can be in
# them. What a live owner here really is, measured on 08/09/2026
# (`sondes/passe-08-09/q2`, Q2e and Q2f): a directory with a live pid in it stops
# the night on both backends — every claim refused, `STERILE_K` sterile
# iterations, `rc=4` — while the run says the tracker refused the write and names
# nobody. This runs before a single iteration exists, which is the one instant at
# which "not this run's" is a fact and not a guess, and it is the same fact
# `gate_guard_witness` writes down for the sentence a refused claim prints.
gate__stale_guards() {
  local guard owner since gone='' live='' nd=0 nl=0 rc=1
  proc_lines "$(gate_guards || true)"
  for since in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$since" guard owner since
    [ -n "$guard" ] || continue
    if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then
      nl=$((nl + 1))
      live="$live $guard (pid $owner${since:+, since $since})"
    else
      nd=$((nd + 1))
      gone="$gone $guard"
    fi
  done
  if [ "$nd" -gt 0 ]; then
    printf '%s exclusion guard(s) left in this tree by an earlier run:%s — the owner is gone, nothing here removes them, and the next caller that needs one takes it over without a word\n' \
      "$nd" "$gone"
    rc=0
  fi
  # And the one that bites, which this counted as nothing until [77]: a guard
  # whose owner **answers**. `state_guard_take` respects it, so every claim of the
  # ticket it covers is refused for as long as that process lives — after
  # `STERILE_K` of those the night stops. This entry point has just taken its
  # locks and started nothing, so a guard alive at this instant is one it does not
  # hold. Said and not swept, like its neighbour: displacing a live guard would be
  # this pack stealing a ticket from whoever legitimately holds it.
  if [ "$nl" -gt 0 ]; then
    printf '%s exclusion guard(s) in this tree are held by a live process that is not this run, which has started nothing yet:%s — while one is held every write it serialises is refused, and nothing here takes it over or removes it\n' \
      "$nl" "$live"
    rc=0
  fi
  return "$rc"
}

# And what a successor nobody woke leaves beside the tree lock ([53]).
#
# `<gitdir>/ralph.successor` is written by the run that arms a successor and
# removed by no one: a successor that wakes writes over its own marker, and one
# that never wakes leaves an instant in the past. That is the case the frontier
# table assumes rather than fixes — `at` answers for its queue and not for the
# job, and macOS ships `atrun` disabled — so it is the ordinary outcome on a box
# nobody enabled, not an exotic one.
#
# Inert, exactly like the two above: `scheduler_armed_at` refuses a marker whose
# instant has passed, so it blocks nothing and this is a line and never a red.
# Counted for the reason they are counted — this pack keeps a document about what
# it does not look at, and a file nobody counts is a file nobody notices.
#
# The instant, not the file's age: this marker names the moment it was armed for,
# which is the only thing that says whether it is still doing its job. And the
# path comes from the module that owns the name rather than being spelled out
# here, which is why that name stopped being private ([53]).
gate__stale_successor() {
  local marker at mech when now
  marker="$(scheduler_marker_path 2>/dev/null)" || return 1
  [ -f "$marker" ] || return 1
  IFS="$(printf '\t')" read -r at mech when <"$marker" || true
  case "${at:-}" in
    '' | *[!0-9]*) at=0 ;;
  esac
  now="$(date +%s)"
  [ "$at" -le "$now" ] || return 1
  printf 'a one-shot successor marker is still in %s: armed %s with %s for an instant that has passed, so nothing is waiting on it — a successor that never woke leaves exactly this, and nothing here removes it\n' \
    "${marker%/*}" "${when:-at an hour it did not record}" "${mech:-an unrecorded mechanism}"
  return 0
}

# ── how a list of paths travels ──────────────────────────────────────────────
#
# **One entry per line, everywhere inside this pack.** A path may contain a space
# and it may contain a glob character, so a list carried as one whitespace-joined
# line is not a list of paths — it is a list of whatever word splitting and
# pathname expansion make of it, and the two halves of a mechanism reading it with
# different splitters do not disagree loudly, they disagree in silence.
#
# That is the whole of [33]. `gate_tree_snapshot` forced its paths through
# `for path in $list` while `gate__ignored_walk` excluded them by whole-string
# comparison: an ignore rule naming `my dir/` was cut into two pathspecs that
# matched nothing, so the forcing took nothing — swallowed by the `|| true` that
# exists for a path a project has not created yet — while the zone line dropped
# the path from its listing on the grounds that it was forced. Neither judged, nor
# undone, nor named. The same `for` was the only way in for the guarded paths, so
# a project whose `GUARDED_PATHS` named a directory with a space had no guard at
# all, and had had none since [24].
#
# Two authored formats feed those lists, and each is converted where it is read
# rather than travelling as it was typed:
#
#   - a ticket's `Write-surface:` field: markdown on one line, commas and
#     backticks for the human. Converted by gate_write_surface;
#   - the config keys that name globs (`SECURITY_PATHS`, `VISIBLE_PATHS`):
#     whitespace-separated, converted by their reader in lib/lenses.sh.
#
# Neither can express a path with a space, and that is a property of the format a
# human types — not of the lists this pack builds. `GUARDED_PATHS` is the one
# exception and is authored one path per line, because it names paths rather than
# globs and a project whose guarded directory carries a space has to be able to
# name it. See its comment in ralph.config.sh.example.

# An authored whitespace list as one entry per line. Empty in, empty out.
gate_authored_list() {
  printf '%s\n' "${1-}" | tr -s '[:space:]' '\n' | sed '/^$/d'
}

# Whether a path is one of a list of paths, or under one of them.
#
# Taken **literally**, and that is the difference with gate_in_surface, which
# matches a list of globs a human wrote. This one reads lists of paths the pack
# itself carries — the guarded paths, the sealed configuration, the paths the
# language gate is told not to read ([17]) — and a path is not a pattern:
# `zone[1]` is a directory a project may really have, and a guard that reads it
# as a character class guards `zone1` instead.
#
# Public because it has a second module calling it, which is the rule this pack
# keeps rather than a preference: a `__` with two callers is an interface whose
# name lies. It was `gate__under_path` until [17] gave `LANG_EXEMPT_PATHS` the
# same literal reading as `GUARDED_PATHS` — and a private copied into lang.sh
# would have been the second definition of a splitting convention that has
# already cost this pack one silent false green ([33]).
#
# The two readings cannot be mixed, and choosing was the second half of [33]. The
# forcing in gate_tree_snapshot uses `:(literal)` pathspecs for the same reason,
# so a guarded path means the same thing to the half that takes it and to the
# half that decides it was taken. The price is written down rather than hidden: a
# `GUARDED_PATHS` entry written as a glob — `vendor/*` — now guards nothing, and
# says so, because the forcing matches nothing and the zone line then names
# `vendor/` as a path this gate did not judge. Before, it guarded something and
# the zone line stayed quiet about the paths it did not.
gate_under_path() {
  local file="$1" path
  proc_lines "$2"
  for path in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    path="${path%/}"
    [ -n "$path" ] || continue
    case "$file" in
      "$path" | "$path"/*) return 0 ;;
    esac
  done
  return 1
}

# Whether git had to print this name quoted — which is to say whether it is a name
# anything in this pack can address at all.
#
# Every list of paths in here comes out of `git diff-tree`, and git C-quotes a name
# it cannot print as itself: the whole name wrapped in double quotes, the offending
# bytes escaped. `core.quotePath=false`, passed by every producer of a path list in
# this pack since [39], takes the *non-ASCII* case out of that set — and that was
# the case that mattered, because `docs/spécification.md` is a name a French
# project really writes. It used to reach every consumer of this list as
# `"docs/sp\303\251cification.md"`, a string `git cat-file`, `git add`, `rm` and
# `git checkout-index` all refuse (probed on 05/08/2026, six ways).
#
# What stays quoted is a name carrying a character git cannot show as itself: a
# newline, a tab, a double quote, a backslash. That residue is a **named limit**
# and the decision is written in docs/frontiere-de-confiance.md rather than left
# implicit: `-z` would make those names addressable and would also make every list
# in this pack NUL-separated, which is the convention [33] settled end to end, in
# nine readers, for a name no project has. Git's own quoting is what makes keeping
# that convention safe — a name carrying a newline arrives as one quoted *line*, so
# it never splits a list in silence. It arrives instead as something no consumer
# can address, which is a thing each of them can refuse out loud.
#
# Public because a second module reads it — the language gate — which is this
# pack's rule for a name rather than a preference, the same one that took
# `gate__under_path` public in [17]. Four readers ask the question and each does
# something different with it: the scope-guard reds on it, the restore refuses to
# claim it put it back, the language gate counts it, and the tracker's own guard
# ([21] via [49]) treats a ticket that moved under such a name as a tracker it
# cannot vouch for — the only one of the four that cannot even tell whether what
# it is looking at is a ticket.
gate_unaddressable() {
  case "$1" in
    '"'*'"') return 0 ;;
  esac
  return 1
}

# ── the zone git does not show ───────────────────────────────────────────────
#
# Every check in this pack is built on a git tree object, so every check inherits
# git's own blind spot: what the *target project's* `.gitignore` covers is not in
# the tree, and a control that delegates its visibility to a file the project
# writes has to say how far it sees. Probed on 29/07/2026, three times over: a
# session wrote an ignored file off its write-surface and the verdict was
# `scope=green`; a red gate rolled the tree back and left the ignored file
# standing; and a ticket went green because of an ignored file the *previous*
# ticket's session had left behind, which no review of either ticket alone could
# have caught ([24]).

# The pack's own configuration: what a fresh `claude` process reads when it
# starts, and what the next run sources. No write-surface may cover these, and
# the snapshot takes them by force whatever GUARDED_PATHS says — emptying a
# config key must not be a way to unseal the harness.
#
# `.claude/settings.local.json` is the armed case and the reason this list
# exists: it is ignored by convention in every Claude Code project, so nothing in
# this pack could see it, and hooks, permissions and env in it take effect on the
# very next spawn. A session that wrote it would be configuring the harness that
# judges its successors. `ralph.config.sh` carries TEST_CMD, so a session that
# set it to `true` would make every later gate green while proving nothing.
#
# The list is derived from that sentence and not from the cases that prompted it,
# because [31] found it three files short of its own criterion. Read against the
# criterion, in order:
#
#   settings.json, settings.local.json    permissions, env, and hooks — a hook is
#                                         a command, so this is the entry that
#                                         makes the list about code execution and
#                                         not only about instructions
#   CLAUDE.md, CLAUDE.local.md            read by every spawn. Sealing them means
#                                         no ticket can ever deliver them again,
#                                         and in this repository that includes its
#                                         own definition of done. Taken as a
#                                         decision: the loop does not get to edit
#                                         the rules it is judged by. [14]'s
#                                         autonomous promotion of a recurring
#                                         lesson therefore goes to its own
#                                         injected index, or escalates
#   .mcp.json                             a server's `command` is launched by
#                                         every spawn — probed, [31]. This one is
#                                         not an instruction channel, it is an
#                                         execution channel
#   LEARNINGS.md, learning-records        the lesson index is **inlined** into
#                                         every fresh session's prompt ([14]), so
#                                         it is read at startup as surely as
#                                         `CLAUDE.md` is — by a different route,
#                                         and the criterion above does not ask
#                                         about routes. Sealing it is what stops
#                                         [14] from rebuilding, under another
#                                         name, the channel this list closed: a
#                                         session that could write the index would
#                                         be writing the prompt of every session
#                                         after it. The records go with it because
#                                         the index points at them and because the
#                                         loop is their only writer. Free to seal
#                                         for the same reason as the line below —
#                                         no ticket needs to write them, the retro
#                                         writes them from outside every judged
#                                         tree
#   .claude/agents, commands, skills,     capabilities, which take effect at the
#   hooks                                 next spawn. Free to seal: [15] already
#                                         refuses to let a run create a capability
#                                         on its own, so no ticket needs to write
#                                         them. One reserve, worth knowing before
#                                         claiming coverage: here `.claude/skills`
#                                         is a set of symlinks, and a write
#                                         *through* a link lands outside the sealed
#                                         path. The scope-guard sees that write as
#                                         itself; the seal does not see it at all
#   the config the next run sources       under the name it actually carries, see
#                                         gate__sealed_config
#
# The pack's *code* is deliberately not sealed. A run has sourced its libs before
# the first session starts, so editing them cannot change the judgement of the
# run in progress; and a ticket that rewrites `gate.sh` is exactly what this
# repository does with itself. What a fresh `claude` reads is the different
# question, because it lands on the next spawn and nothing looks at it.
#
# And sealing *detects*: it reds the iteration at aggregation, after every branch
# has run in the tree where the file was. That is enough for the next session — the
# rollback removes the file before anything spawns again — and it is not enough for
# the gate's own lens phase, which is a `claude` starting in that same tree. What
# covers that window is argv, on the spawn: see lenses_posture.
# One printf per group rather than one long line: the groups answer different
# halves of the criterion, and a reader checking the list against it should be
# able to see which is which. One path per line within a group, for the reason in
# "how a list of paths travels": the last entry is a path a run names through
# `RALPH_CONFIG`, and nothing stops that path from carrying a space.
gate_sealed_paths() {
  printf '%s\n' '.claude/settings.local.json' '.claude/settings.json'
  printf '%s\n' 'CLAUDE.md' 'CLAUDE.local.md'
  printf '%s\n' '.mcp.json'
  printf '%s\n' 'LEARNINGS.md' 'learning-records'
  printf '%s\n' '.claude/agents' '.claude/commands' '.claude/skills' '.claude/hooks'
  gate__sealed_config
}

# The file the next run sources, under the name it actually carries. `RALPH_CONFIG`
# is an environment variable: a run started with another value leaves its real
# configuration open to a write-surface, and a session that writes TEST_CMD there
# chooses the gate of every run that follows. Probed on 30/07/2026 with
# `RALPH_CONFIG=.claude/ralph.prod.sh`: green iteration, no complaint, `TEST_CMD`
# set to `true` waiting for the next run.
#
# Worse than a gate that passes, since [29]: what TEST_CMD writes while it runs is
# judged by nothing and undone by nothing, and the one argument that makes that
# tolerable is that the command comes from a sealed file. A config under an
# unsealed name breaks the chain at both ends at once.
#
# Repo-relative, because that is what a tree path is. The default is always in the
# list as well: a run whose RALPH_CONFIG points outside the tree must not quietly
# unseal the ordinary one.
# The path is resolved with `pwd -P` before being compared, and that is not
# defensive noise: `$PWD` is the logical path — on a mac a temporary directory is
# reached as /var/folders/… — while `git rev-parse --show-toplevel` answers the
# physical one, /private/var/folders/…. A literal prefix test would decide that the
# config lives outside the repository and seal nothing at all, which is a control
# that fails open on the shape of a path.
#
# One side, not both: git normalises its own answer, so resolving the root as well
# was a line nothing could ever make red — removed rather than left with a mutation
# entry pretending to cover it.
gate__sealed_config() {
  local config="${RALPH_CONFIG:-}" root dir
  printf '%s\n' '.claude/ralph.config.sh'
  [ -n "$config" ] || return 0

  case "$config" in
    /*) ;;
    *) config="$PWD/$config" ;;
  esac
  dir="$(cd "$(dirname "$config")" 2>/dev/null && pwd -P)" || return 0
  [ -n "$dir" ] || return 0
  config="$dir/$(basename "$config")"

  # The tree the *run* was started in, and not `git rev-parse --show-toplevel`.
  # Since [13] this function runs with its working directory inside a throwaway
  # worktree, whose toplevel is not where `RALPH_CONFIG` points — so the prefix
  # test decided the config lived outside the repository and sealed nothing, on
  # every iteration. A control failing open on the shape of a path is what this
  # comment already warned about; the shape simply changed. Resolved with `pwd -P`
  # for the reason above: both sides have to be physical or neither is.
  root="$(cd "$(ralph_project_root)" 2>/dev/null && pwd -P)" || return 0
  [ -n "$root" ] || return 0
  case "$config" in
    "$root"/*) printf '%s\n' "${config#"$root"/}" ;;
  esac
}

# A sealed directory covers what is under it, so `.claude/agents` seals the files
# in it. Matched literally and not as a glob: the last entry of the list is a path
# a run names through `RALPH_CONFIG`, and a seal that read it as a pattern would
# seal a file nobody named. See gate_under_path.
gate_is_sealed() {
  gate_under_path "$1" "$(gate_sealed_paths)"
}

# The paths the whole-tree snapshot takes by force. `.claude` by default — the
# pack itself, and the settings a session reads. GUARDED_PATHS is the project's
# to widen or narrow: a project whose own tooling writes under a guarded path
# while a session runs would otherwise watch every iteration go red on it. The
# sealed configuration is added whatever the key says.
#
# One path per line, on both sides, and the key is authored that way too: a
# directory a project guards may have a space in its name, and splitting the key
# on whitespace would leave it with no guard rather than with a guard it can see
# ([33]).
gate_guarded_paths() {
  printf '%s\n' "${GUARDED_PATHS-.claude}"
  gate_sealed_paths
}

# ── who moves the frontier of that zone ──────────────────────────────────────
#
# [24] asked how far these checks see into the zone above and answered it. The
# missing half is who decides where the zone *starts*: ignore rules are files, and
# a session can write them ([30]). Two paths, both probed on 30/07/2026, both
# green with the off-surface file still standing and no complaint from the
# scope-guard:
#
#   - a `.gitignore` a ticket declares in its write-surface. The loop then commits
#     the rule, so the blindness outlives the run;
#   - `.git/info/exclude`, which needs no write-surface at all, because nothing
#     in this pack looks at `.git/`.
#
# Forcing the whole tree is not the answer and never will be — see
# gate_tree_snapshot. The answer is that **the rules that decide an iteration are
# the rules it was handed**, which is the same shape as the write-surface since
# [21] and makes the legitimate case free: a ticket may add an ignore rule, and it
# takes effect on the next iteration rather than on the one that wrote it.
#
# Four sources decide and they get three treatments, because they are not the same
# kind of thing (see gate_frontier): the `.gitignore` files of the working
# tree; `.git/info/exclude` and `core.excludesFile`, in the git directory; and the
# global excludes file, which lives outside the repository altogether.
#
# ── and the other half of the same question ([46]) ───────────────────────────
#
# Everything above is about what a check can **see**. The same configuration files
# decide what git *runs* and what it *hands back*, and none of that was pinned,
# looked at, or said out loud. Measured on 26/08/2026 rather than reasoned about:
#
#   - `core.fsmonitor` is a path to a program, and git runs it on every index
#     refresh. A session that set it — in `<main tree>/.git/config`, or in the
#     operator's `~/.gitconfig`, both writable by a session — got **252
#     executions on a run of two iterations**, with `git` itself as the parent, so
#     inside the *pilot's* process tree: not in a session, not in a worktree, not
#     under a gate. Both tickets came out `resolved`, `run.log` said nothing and no
#     receipt said anything.
#   - a `filter.<n>.smudge` armed by `.git/info/attributes` rewrites what git
#     writes into a working tree. Both files live in the **common** git directory,
#     so a filter installed by one iteration applies to every worktree the run
#     creates afterwards: probed, the second iteration's session was handed a
#     `CONTEXT.md` that had been rewritten while the main tree and the blob still
#     held the original, two greens, two `resolved`, complete silence. Nothing
#     *could* see it — the scope-guard compares two trees and both are filtered the
#     same way, so the diff is empty.
#
# So the same machinery — a pinned value, compared, restored, and red — carries a
# fourth kind, `cfg`. What is on that list is derived from a criterion and not
# from the three keys the probe happened to try ([31]): **anything a session can
# put in a git configuration source that makes git execute a program or transform
# a content**. gate_config_keys is the list and says what it leaves out and why.

# ── two witnesses, because the sources are not all the same shape ────────────
#
# [30] gave every iteration one witness of its own, and [13] then put every
# iteration in a worktree of its own. Those two facts do not compose, and that is
# [41]: the `.gitignore` files of the tree really are per-worktree, but
# `.git/info/exclude` and `core.excludesFile` live in the **common** git directory
# and `~/.config/git/ignore` outside the repository altogether. Three sources
# shared by every iteration in flight, pinned at three different instants.
#
# What that bought, probed on 06/08/2026 at `MAX_PARALLEL=2`: an iteration that
# spawns *while* a sibling's session has the frontier widened pins the widened
# frontier as its own baseline — so it goes blind behind a rule it never wrote,
# and its own restore would then put the widening **back** over the sibling's
# witness. And whichever gate looks first is the one charged, which is the
# misattribution the rest of this section is about.
#
# So the common sources get a witness at the level they actually live at: one per
# **run**, taken before the first session of the night, and every per-iteration pin
# copies its non-tree half from it rather than from disk. Two consequences, both
# wanted: the restore target is a fixed value no session ever gets to move, so two
# restores in flight cannot fight, and a sibling that spawns mid-widening still
# judges through the frontier the *run* was handed.
#
# The loop refuses to start without it, the way it refuses without a pin. The
# fallback below — no witness, read the live sources — exists so `gate_*` stays
# drivable outside a run, and never fires under `loop.sh`.
gate_frontier_common() {
  local dir file
  dir="$(mktemp -d "${TMPDIR:-/tmp}/ralph-frontier.XXXXXX")" || return 1
  : >"$dir/exclude"
  file="$(gate__ignore_exclude_path)"
  if [ -n "$file" ] && [ -f "$file" ]; then
    cp "$file" "$dir/exclude" 2>/dev/null || true
  fi
  : >"$dir/global"
  file="$(gate__ignore_global_path)"
  if [ -n "$file" ] && [ -f "$file" ]; then
    cp "$file" "$dir/global" 2>/dev/null || true
  fi
  # And the file that arms a filter or a diff driver on a path ([46]). In the
  # common git directory like `info/exclude`, in no tree, declarable in no
  # write-surface, and shared by every worktree the run makes.
  : >"$dir/attributes"
  file="$(gate__config_attributes_path)"
  if [ -n "$file" ] && [ -f "$file" ]; then
    cp "$file" "$dir/attributes" 2>/dev/null || true
  fi
  if ! { gate__ignore_shared_manifest; gate__config_manifest; } >"$dir/manifest"; then
    rm -rf "$dir"
    return 1
  fi
  # And what decides which `git` answered every question above ([52]). Here
  # rather than beside the capability witness because this is the same object:
  # one directory holding what the *run* was handed, taken before its first
  # session, in `$TMPDIR` under a name nothing exports. Never fatal — a name this
  # machine does not have digests to `-`, which is an answer — so a run is not
  # refused over a program it was never going to call.
  gate_path_witness "$dir" || true
  # The register of frontier movements this run has seen, and the only thing that
  # survives a restore. See gate_frontier: a movement erased by the first
  # gate to look would otherwise be invisible to every iteration behind it.
  : >"$dir/ledger"
  printf '%s\n' "$dir"
}

# One rule source into a witness: from the run's witness when there is one, from
# the live file when there is not.
gate__frontier_common_copy() {
  local slot="$1" dest="$2" live="$3" common="${RALPH_FRONTIER_COMMON:-}"
  if [ -n "$common" ] && [ -f "$common/$slot" ]; then
    cp "$common/$slot" "$dest" 2>/dev/null || true
    return 0
  fi
  if [ -n "$live" ] && [ -f "$live" ]; then
    cp "$live" "$dest" 2>/dev/null || true
  fi
  return 0
}

# What one iteration's pin records: the tree rules as they stand right now, and
# the common sources as the *run* was handed them.
#
# The tree half is asked for on its own rather than filtered out of the whole
# manifest, which is a cost and not a style: since [46] the shared half asks git
# for every configuration key it watches, and computing that here only to throw it
# away would pay for it on every iteration for nothing.
gate__frontier_pin_manifest() {
  local common="${RALPH_FRONTIER_COMMON:-}"
  if [ -n "$common" ] && [ -f "$common/manifest" ]; then
    gate__ignore_tree_manifest || true
    cat "$common/manifest"
    return 0
  fi
  gate__frontier_manifest
}

# How many movements the run's register holds right now. What an iteration is
# charged for is what appears in it after the mark this gave when its pin was
# taken.
#
# Public since [100], because it has a second caller: `failures_reslice` takes it
# before the planning session it spawns, and asks the frontier about what landed
# after that and nothing earlier — a mark held in its own memory, where until this
# ticket the share advanced one in the pin, a file the session could write.
gate_frontier_ledger_len() {
  local common="${RALPH_FRONTIER_COMMON:-}"
  if [ -n "$common" ] && [ -f "$common/ledger" ]; then
    awk 'END { print NR + 0 }' "$common/ledger"
    return 0
  fi
  printf '0\n'
}

# Where this iteration starts reading the register: the length its pin recorded at
# spawn, or the mark a caller hands it. One definition and three readers — the
# record, the share, and the fail-closed check that a register never got *shorter*
# than it — because the same number answers all three, and two copies of it would
# drift the day one of them is corrected.
#
# Written once, when the pin is taken, and never again ([100]). Until then the
# share advanced it as it read, which made it the one file of the pin this pack
# rewrote under a session — and the one that paid: a session that set it to the
# length the register would have after the restore erased its own share, so the
# movement was put back and nobody was billed (probed: one green iteration). A
# mark that is not the one the pin was taken with reads as the start of the run,
# so what a session buys by rewriting it is a bill for every movement of the night
# rather than for none — and the snapshot refuses the pin all the same.
gate__frontier_mark() {
  local seen="${1:-}" pin="${RALPH_FRONTIER_PIN:-}"
  if [ -z "$seen" ]; then
    seen=0
    if gate__frontier_pin_held "$pin/ledger-seen"; then
      seen="$(cat "$pin/ledger-seen" 2>/dev/null || printf '0')"
    fi
  fi
  case "$seen" in '' | *[!0-9]*) seen=0 ;; esac
  printf '%s\n' "$seen"
}

# The rules as they stood, kept as a witness repository — a git directory of its
# own carrying copies of every rule source and no project files at all. Printed as
# a path; the loop holds it in RALPH_FRONTIER_PIN for the length of one iteration
# and takes a fresh one for the next.
#
# A witness repository rather than a parsed copy of the rules, because gitignore
# semantics belong to git: directory-only patterns, negations, `**`, and a rule
# whose meaning depends on which directory its file sits in. So "would these rules
# have hidden this path" is asked of `git check-ignore` inside the witness, which
# answers on path names and never stats them — probed on 30/07/2026, including a
# nested `.gitignore` and a directory-only pattern matching a file under it.
#
# It lives in a temporary directory, which is as far from the tree as a pack that
# diffs trees can put anything. A session that reaches into `$TMPDIR` is the same
# limit as one that reaches into `.git/`: out of reach of the loop, and the reason
# the pin is refused rather than ignored when it cannot be read.
gate_frontier_pin() {
  local pin rules file dir
  pin="$(mktemp -d "${TMPDIR:-/tmp}/ralph-ignore.XXXXXX")" || return 1
  rules="$pin/rules"
  mkdir -p "$rules" "$pin/empty" || return 1

  # An empty template: the machine's git templates must not leave an
  # `info/exclude` of their own in the witness, and its hooks have no business
  # running for a repository that exists to answer one question.
  if ! proc_git init -q --template="$pin/empty" "$rules" >/dev/null 2>&1; then
    rm -rf "$pin"
    return 1
  fi

  proc_lines "$(gate__ignore_tree_rules)"
  for file in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$file" ] || continue
    dir="$(dirname "$file")"
    mkdir -p "$rules/$dir" 2>/dev/null || continue
    # A tracked rule file the session has since deleted stays in the pin, and
    # that is the right direction: the pin may only ever be wider than what the
    # rules say now, and a narrowing is something this ticket says nothing about.
    cp "$file" "$rules/$file" 2>/dev/null || true
  done

  # `info/` is created by git's default template, and this witness was told to use
  # an empty one: the directory has to be made rather than assumed. Probed the hard
  # way — without it the copy failed, the pin recorded no local excludes, and the
  # snapshot went on being taken through whatever the session had written there.
  #
  # Both of these come from the run's witness when there is one ([41]): they are
  # sources every iteration in flight shares, so a copy taken at *this* instant
  # would record whatever a sibling's session had written a second earlier.
  mkdir -p "$rules/.git/info" || true
  : >"$rules/.git/info/exclude"
  gate__frontier_common_copy exclude "$rules/.git/info/exclude" \
    "$(gate__ignore_exclude_path)"
  : >"$pin/global"
  gate__frontier_common_copy global "$pin/global" "$(gate__ignore_global_path)"
  # And the attributes file the restore puts back ([46]). Beside the pin rather
  # than inside the witness repository: `git check-ignore` is what that repository
  # exists to answer, and an attributes file would change nothing it says.
  : >"$pin/attributes"
  gate__frontier_common_copy attributes "$pin/attributes" \
    "$(gate__config_attributes_path)"
  # Set locally, so the machine's own `core.excludesFile` — from the user's global
  # config or from the default `~/.config/git/ignore` — cannot leak into the
  # witness's answers. What the project's rules said about it is pinned above.
  proc_git -C "$rules" config core.excludesFile "$pin/global" >/dev/null 2>&1 || true

  if ! gate__frontier_pin_manifest >"$pin/manifest"; then
    rm -rf "$pin"
    return 1
  fi
  # Where this iteration starts reading the run's register of movements. Taken
  # here, in the pilot and before the iteration is forked, so that "recorded after
  # my mark" is "recorded while I was in flight" — and written here only: nothing
  # rewrites it afterwards, which is what lets the census below hold it ([100]).
  gate_frontier_ledger_len >"$pin/ledger-seen"
  printf '%s\n' "$pin"
}

# Every `.gitignore` of the working tree, tracked or not. A rule file inside an
# ignored directory is deliberately absent: git never reads one either, because it
# never walks into the directory that holds it.
gate__ignore_tree_rules() {
  proc_git ls-files --cached --others --exclude-standard -- '*.gitignore' 2>/dev/null || true
}

# One file under the git directory's `info/`, by name — the **common** git
# directory and not this working tree's private one, which is the same distinction
# `ralph_tree_lock_path` makes in the other direction ([22]). A linked worktree
# answers `--git-dir` with `.git/worktrees/<name>/`, and git reads neither ignore
# rules nor attributes from there: `info/` is one of the paths every worktree
# shares, so the files that decide what a check can see — and, since [46], what git
# transforms on its way into a worktree — are the common ones.
#
# Probed on 06/08/2026, because reading it wrong is silent in exactly the way this
# section exists to refuse: a rule written into the common `info/exclude` hides a
# file inside a linked worktree, while a pin that had looked in the private
# directory would have recorded no local excludes at all — and the snapshot would
# then go on being taken through whatever a session had written there ([13]).
#
# Two callers rather than one since [46], which is why it takes a name: the same
# reading mistake would be silent in the same way for `info/attributes`, and two
# copies of this would be two chances to make it.
gate__frontier_info_path() {
  local gitdir
  gitdir="$(proc_git rev-parse --git-common-dir 2>/dev/null)" || gitdir=""
  [ -n "$gitdir" ] || return 0
  printf '%s/info/%s\n' "$gitdir" "$1"
}

gate__ignore_exclude_path() {
  gate__frontier_info_path exclude
}

gate__config_attributes_path() {
  gate__frontier_info_path attributes
}

# The excludes file outside the repository: whatever `core.excludesFile` resolves
# to, or git's own default when nothing set it. Named by its path, because that is
# what a human reading a finding needs to go and look at.
gate__ignore_global_path() {
  local value
  value="$(proc_git config --get core.excludesFile 2>/dev/null)" || value=""
  [ -n "$value" ] || value="${XDG_CONFIG_HOME:-$HOME/.config}/git/ignore"
  case "$value" in
    '~/'*) value="$HOME/${value#\~/}" ;;
  esac
  printf '%s\n' "$value"
}

# What the frontier is right now, one line per source: kind, name, digest. The four
# kinds are the four answers to "may a session write this, what does it decide, and
# can the run put it back" — gate_frontier is where that is spelled out.
#
# A missing file digests to `-`, which is what makes an appearing or vanishing
# rule file a movement like any other.
#
# In three producers rather than one, and the split is the one the witnesses make:
# the tree half is per-worktree and pinned per iteration, the other two are shared
# by every iteration in flight and pinned per run ([41], [46]). A caller that wants
# one of them must not pay for the others — the config half asks git for a list of
# keys, and `gate__frontier_pin_manifest` would otherwise buy it once per iteration
# to throw it away.
gate__frontier_manifest() {
  gate__ignore_tree_manifest
  gate__ignore_shared_manifest
  gate__config_manifest
  return 0
}

gate__ignore_tree_manifest() {
  local file
  proc_lines "$(gate__ignore_tree_rules)"
  for file in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$file" ] || continue
    printf 'tree\t%s\t%s\n' "$file" "$(gate__digest "$file")"
  done
  return 0
}

gate__ignore_shared_manifest() {
  local file
  printf 'dir\t%s\t%s\n' '.git/info/exclude' \
    "$(gate__digest "$(gate__ignore_exclude_path)")"
  printf 'dir\t%s\t%s\n' 'core.excludesFile' \
    "$(proc_git config --get core.excludesFile 2>/dev/null || printf -- '-')"
  file="$(gate__ignore_global_path)"
  printf 'host\t%s\t%s\n' "$file" "$(gate__digest "$file")"
  return 0
}

gate__digest() {
  [ -n "${1:-}" ] && [ -f "$1" ] || {
    printf -- '-\n'
    return 0
  }
  cksum <"$1" | awk '{ print $1 "." $2 }'
}

# ── the configuration that decides what git runs ([46]) ──────────────────────
#
# One extended regular expression per line, matched against the **effective**
# configuration — `git config --list` answers with system, global, local, worktree
# and every `include` already resolved, which is what the criterion is about: not
# "what is in this file" but "what will git do".
#
# The criterion, and the list is derived from it rather than from the three keys a
# probe happened to try ([31]): **what a session can put in a git configuration
# source that makes git execute a program, or transform a content on its way into
# or out of the object database.** Section and key come back lowercased and the
# subsection verbatim, which is why the patterns are lowercase and the middle is
# `.*`.
#
# What is deliberately **not** here, each with its reason, because a list with a
# silent omission is the defect this ticket is about:
#
#   `alias.*`             a `!command` alias is a program, and git will not run one
#                         for any name it has a built-in for. Every git invocation
#                         in this pack is a built-in subcommand, so this cannot
#                         fire — a property of *git*, which is what makes it a
#                         bound and not a bet on this pack's current call sites.
#   `core.excludesFile`   watched one mechanism up, by [30], and restored there.
#                         Two owners restoring one key would put it back twice and
#                         charge for it twice.
#   `core.worktree`,      they decide what git *addresses* — which tree, which
#   `core.bare`           objects — and not what it runs or transforms. A different
#                         question, with no owner, and said here rather than left
#                         to look like an oversight.
#
# And two that are here although neither fires for this pack's own git, which is
# the same rule read the other way. `diff.external` does nothing because every
# diff this pack takes is `--name-only` or `--name-status` — a fact about this
# pack's call sites and not about git. `core.hooksPath` does nothing because since
# [102] every git this run starts is handed `core.hooksPath=/dev/null` on its
# command line, which no configuration file can override (`proc_git_hooks_off`).
# The reason written here until then was false, and it is worth keeping why: "it
# does nothing because `failures_make_durable` commits with plumbing on purpose".
# Plumbing runs hooks — `update-ref` runs `reference-transaction`, `write-tree`
# runs `post-index-change` — and [46] looked at the *key* `core.hooksPath` and not
# at the directory git reads when the key is not set, which needs no key at all.
# Both stay because the criterion is about what git runs, not about what it runs
# for this pack: the project's commands and the session's own git read the
# operator's configuration, and leaving either key out would make the list derived
# from the code instead of from the criterion.
#
# `hook\..*` arrived with [102], and it is the half of hooks the token does not
# reach. Since git 2.5x a hook can be *configured* — `hook.<name>.command` names
# the program, `hook.<name>.event` the moments, `hook.<name>.enabled` switches it —
# and `core.hooksPath` does nothing to one: measured on 2.54, a configured hook
# fired on every event the hook directory did, with the token set. There is no key
# that turns them all off, only one per name, and the name is the writer's to
# choose — so this list is where a configured hook is held, like `core.fsmonitor`.
# Held as far as an `unset` of this repository reaches, which is not a sibling
# iteration already past its own put-back, nor the operator's `~/.gitconfig`; what
# runs there holds nothing of the pack since [104] (`proc_git`), and that is the
# answer to those two, not this list.
gate_config_keys() {
  printf '%s\n' \
    'core\.fsmonitor' \
    'core\.hookspath' \
    'core\.sshcommand' \
    'core\.gitproxy' \
    'core\.alternaterefscommand' \
    'core\.askpass' \
    'core\.editor' \
    'core\.pager' \
    'sequence\.editor' \
    'pager\..*' \
    'credential\.helper' \
    'credential\..*\.helper' \
    'diff\.external' \
    'diff\..*\.command' \
    'diff\..*\.textconv' \
    'merge\..*\.driver' \
    'filter\..*\.clean' \
    'filter\..*\.smudge' \
    'filter\..*\.process' \
    'gpg\.program' \
    'gpg\..*\.program' \
    'commit\.gpgsign' \
    'tag\.gpgsign' \
    'trailer\..*\.command' \
    'trailer\..*\.cmd' \
    'uploadpack\.packobjectshook' \
    'remote\..*\.uploadpack' \
    'remote\..*\.receivepack' \
    'remote\..*\.proxy' \
    'difftool\..*\.cmd' \
    'mergetool\..*\.cmd' \
    'guitool\..*\.cmd' \
    'browser\..*\.cmd' \
    'web\.browser' \
    'help\.browser' \
    'sendemail\.smtpserver' \
    'sendemail\..*\.smtpserver' \
    'init\.templatedir' \
    'protocol\..*\.allow' \
    'ssh\.variant' \
    'core\.autocrlf' \
    'core\.eol' \
    'core\.safecrlf' \
    'core\.symlinks' \
    'core\.attributesfile' \
    'core\.quotepath' \
    'core\.precomposeunicode' \
    'core\.protectntfs' \
    'core\.protecthfs' \
    'extensions\.worktreeconfig' \
    'include\.path' \
    'includeif\..*\.path' \
    'hook\..*'
  return 0
}

# The effective keys that match, deduplicated: a key set in two sources — or a
# multi-valued one — is listed once per value by git and is one source here.
#
# The match is caught in a variable rather than piped straight through, and that is
# the pack running under `set -o pipefail` and not a preference: the ordinary case
# here is a project where **none** of these keys is set, so the `grep` exits 1, so
# the pipeline does, and a function that let that status escape would be a
# fail-open dressed as an empty answer — exactly the shape `gate__frontier_share`
# has a paragraph about one screen down.
gate__config_names() {
  local re names
  re="$(gate_config_keys |
    awk 'NR == 1 { printf "%s", $0; next } { printf "|%s", $0 } END { printf "\n" }')"
  [ -n "$re" ] || return 0
  names="$({ proc_git config --list --name-only 2>/dev/null || true; } |
    LC_ALL=C grep -E "^($re)\$" || true)"
  [ -n "$names" ] || return 0
  printf '%s\n' "$names" | LC_ALL=C sort -u
  return 0
}

# What git would do with that key, as one number. `--get-all` and not `--get`: a
# multi-valued key is a list, and a session that appends a second `filter.x.smudge`
# has moved the frontier whatever the first one says.
gate__config_digest() {
  local value
  value="$({ proc_git config --get-all "$1" 2>/dev/null || true; })"
  printf '%s' "$value" | cksum | awk '{ print $1 "." $2 }'
}

# The name a key gets in the manifest when its own name cannot travel in one.
#
# A subsection may hold any byte but a newline, a tab included, and the manifest is
# tab-separated — so `filter.a<TAB>b.smudge` would be read as a name of `filter.a`
# and restored on the wrong key. They are folded into one line instead, digested
# name and value together so that any change to any of them still moves it, and
# `gate__config_restore` re-derives the real names rather than reading them back
# out of a field that cannot hold them ([39]'s posture on a path git prints quoted:
# name it, and never pretend to have addressed it).
GATE_CONFIG_ODD='a git configuration key whose name carries a control character'

gate__config_manifest() {
  local tab cr name odd=''
  tab="$(printf '\t')"
  cr="$(printf '\r')"
  proc_lines "$(gate__config_names)"
  for name in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$name" ] || continue
    case "$name" in
      *"$tab"* | *"$cr"*)
        odd="$odd$name=$({ proc_git config --get-all "$name" 2>/dev/null || true; })
"
        continue
        ;;
    esac
    printf 'cfg\t%s\t%s\n' "$name" "$(gate__config_digest "$name")"
  done
  [ -z "$odd" ] ||
    printf 'cfg\t%s\t%s\n' "$GATE_CONFIG_ODD" \
      "$(printf '%s' "$odd" | cksum | awk '{ print $1 "." $2 }')"
  # And the file that arms those filters and drivers on a path. In the same kind
  # because it answers the same question — it decides what git hands a worktree —
  # and it is put back the same way, from the run's witness.
  printf 'cfg\t%s\t%s\n' '.git/info/attributes' \
    "$(gate__digest "$(gate__config_attributes_path)")"
  return 0
}

# One configuration source back where the pin found it, and whether it is really
# back — the same attempt-then-verify `gate__frontier_restore` makes for the ignore
# sources, and for a sharper version of the same reason: `git config --unset-all`
# writes *this repository's* config, so a value a session put in the operator's
# `~/.gitconfig` survives it untouched and a restore that only checked its own exit
# status would be a lie on exactly the door [15] found open.
#
# Nothing is written outside the repository, here as everywhere in this pack. What
# that costs is stated in the finding rather than hidden: a key that still answers
# with the session's value after the unset is named as one this run could not put
# back, and the iteration stays red for as long as it does.
gate__config_restore() {
  local name="$1" pinned="$2" tab cr key target copy
  case "$name" in
    '.git/info/attributes')
      target="$(gate__config_attributes_path)"
      [ -n "$target" ] || return 1
      if [ "$pinned" = '-' ]; then
        rm -f "$target" 2>/dev/null || true
      else
        # From a copy something vouches for, for the reason the ignore restore
        # gives ([100]).
        copy="$(gate__frontier_held_copy attributes \
          "${RALPH_FRONTIER_PIN}/attributes")" || return 1
        mkdir -p "$(dirname "$target")" 2>/dev/null || true
        cp "$copy" "$target" 2>/dev/null || true
      fi
      [ "$(gate__digest "$(gate__config_attributes_path)")" = "$pinned" ]
      return
      ;;
    "$GATE_CONFIG_ODD")
      # The run was handed keys of this shape already: nothing is done and nothing
      # is claimed. Unsetting them would take away the operator's own configuration
      # to answer a question about the session's, and this line cannot tell the two
      # apart — the names it would need are the ones that do not fit in the field.
      [ -z "$pinned" ] || return 1
      # None at the pin, so every one of them appeared under this run. Asked for
      # again rather than read back out of a field that cannot hold them.
      tab="$(printf '\t')"
      cr="$(printf '\r')"
      proc_lines "$(gate__config_names)"
      for key in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
        [ -n "$key" ] || continue
        case "$key" in
          *"$tab"* | *"$cr"*)
            proc_git config --unset-all "$key" >/dev/null 2>&1 || true
            ;;
        esac
      done
      [ -z "$(gate__frontier_current "$GATE_CONFIG_ODD")" ]
      return
      ;;
  esac
  proc_git config --unset-all "$name" >/dev/null 2>&1 || true
  [ "$(gate__frontier_current "$name")" = "$pinned" ]
}

# ── the witnesses of the run, counted rather than listed ([81]) ───────────────
#
# A run puts its witnesses in `$TMPDIR` and reads them back as evidence: the
# rules every check sees through ([30], [41], [46]), the copy of the *global*
# ignore rules ([30]), the PATH baseline ([52]), the witness of the three zones
# nothing else looks at ([70]), the census of the exclusion guards this tree
# already held and the copy of a remote backend's sidecar ([77]), the user flow
# the value gate replays ([11], [68]), and the baseline of what a fresh session
# loads as a capability ([15]). The lesson index every prompt of the night is
# served from was one of them until [112]; it is in the pilot's memory now, and in
# no file at all.
#
# What held them until this ticket was **a name**: a `mktemp` the pilot never
# exports ([40]). Measured on 10/09/2026, one file per run, the session doing
# nothing but `rm` after a glob: destroying `ledger` or `manifest` stops the
# night, because those two are in a list `gate__frontier_pin_broken` wrote by
# hand; destroying `global`, `path`, `guards` or `forensic.witness` leaves the
# run `resolved` at `rc=0` **without a word** — and `global` is copied by the
# same loop, in the same function, as two of the four that are held. The list
# never drifted: it was written short on the first day, which is [31]'s shape,
# [45]'s and [62]'s — *a criterion in the sentence and a list copied beside it*.
#
# So the census is derived here the way [62] derived the sweep one directory up:
# it is a **walk of what the pack just wrote**, taken at the instant the
# witnesses are taken, and no second list beside the writers. A thirteenth object
# put in one of these directories tomorrow is sealed by the line that creates it
# and by nothing else.
#
# And the seal itself lives in **a shell variable of the pilot**, which is the
# one store in this pack a judged session provably cannot reach: `claude` is
# spawned with an environment, this is never exported, and an iteration is a
# `fork` of the pilot rather than a fresh shell — so every check inherits it and
# nothing downstream of the fork can put it back. That is the difference between
# this and one more file beside the ones it vouches for.
#
# What it does **not** buy, written here rather than discovered ([80] settled the
# same question one glob over): `gate__digest` is `cksum`, a CRC, which is affine
# — a session that knows a witness's content can compute its digest and craft a
# rewrite that keeps it. The seal raises the cost of a rewrite from `cat >` to a
# deliberate forgery against a digest nobody handed out; it does not make one
# impossible, and `docs/frontiere-de-confiance.md` says so on the row this ticket
# rewrites.

# Every regular file the run put in one of its witness holders, as
# `path<TAB>digest`. A holder is a directory or a single file, and the top level
# of a directory is all of it: what a call puts *inside* a directory this walk
# already covers goes with that directory when it goes.
gate_witness_seal() {
  local root file
  for root in "$@"; do
    [ -n "$root" ] || continue
    if [ -f "$root" ]; then
      printf '%s\t%s\n' "$root" "$(gate__digest "$root")"
      continue
    fi
    [ -d "$root" ] || continue
    for file in "$root"/* "$root"/.*; do
      [ -f "$file" ] || continue
      printf '%s\t%s\n' "$file" "$(gate__digest "$file")"
    done
  done
  return 0
}

# The witnesses whose content this run changes while it is up, `name<TAB>mode`,
# and the only ones the check below does not hold to their digest. Matched on the
# file name and never on a pattern: `sidecar` moves under this run and
# `sidecar.base` is the baseline it is compared against, so a rule that caught
# both would take away the comparison it exists to protect.
#
# One mode, and the admission it makes:
#
#   grows      a register this run appends to — `ledger` ([41]), the pack's own
#              register of what it is about to write ([70]), a remote backend's
#              copy of its sidecar ([77]) and that backend's register of the
#              writes this run made to its tracker ([75]). Held to its **length**:
#              it may only ever get longer. A forged *line* in one of them is out
#              of reach, for the reason [80] wrote down about the loop's own
#              register — an appended line is indistinguishable from a legitimate
#              one, so neither a census nor a digest reaches it. On the last of
#              the four that costs the least there is: a line appended to it makes
#              this pack read its tracker again.
#
# There was a second mode until [112], `rewritten`, for the lesson index: a file
# this run republished on purpose, held here to its existence and put back by the
# iteration after its session. A put-back is an instant, and what wrote the file
# again after it went into every prompt of the night and into `LEARNINGS.md`. The
# index is no file of this run any more, so the mode has nothing left to exempt.
#
# Enumerated here rather than read out of the pack at run time, for the oldest
# reason in `docs/frontiere-de-confiance.md` and the one [62] gives in full: the
# pack's own source sits in a tree a session writes to. The derivation lives in
# the test, which drives a real run and asks which sealed witnesses this pack
# moved by itself.
gate_witness_mutable() {
  printf '%s\t%s\n' \
    ledger grows \
    forensic.written grows \
    sidecar grows \
    tracker.writes grows
  return 0
}

gate__witness_mode() {
  local want="$1" name mode
  proc_lines "$(gate_witness_mutable)"
  for mode in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$mode" name mode
    if [ "$name" = "$want" ]; then
      printf '%s\n' "$mode"
      return 0
    fi
  done
  printf 'fixed\n'
  return 0
}

# The witnesses that are not the ones that were taken, `path<TAB>what`, `what`
# being `gone`, `rewritten` or `shorter`. Non-zero when none of them moved, which
# is every ordinary night, so a caller reads it like every other event channel
# here ([45]).
#
# With an argument, only the witnesses a holder carries — and that argument is
# how a refusal stays true rather than merely loud. **Every** witness of the run
# is *named* by `gate_witness_note`, which is what the four silent ones of the
# 10/09 pass cost; what each of them is *refused* over belongs to the check that
# reads it, because the fallbacks are not the same fallback:
#
#   the shared witness   `gate__frontier_pin_broken` refuses the tree snapshot,
#                        because everything in that directory decides what a
#                        check can see and the fallback is "read the live
#                        sources" ([41]).
#   the copy of the flow `playthrough_close` refuses to conclude, because its
#                        fallback is the file on disk a session can write ([11]).
#   the capability
#   baseline             named and no more: its reader is an event channel that
#                        goes silent, not a control that falls back ([15]), and
#                        stopping a night over it would trade the work for the
#                        bookkeeping — the same trade `loop.sh` refuses when it
#                        cannot take that witness at all.
#
# A single global refusal was written first and thrown away: it stopped a run
# over a rewritten copy of `spec.md` with `scope=red` and *the scope-guard could
# not read the working tree*, which is a false accusation about a file that has
# nothing to do with the tree. A bill nobody can contest is what this pack
# refuses everywhere else.
#
# Silent with no seal, and that is deliberate rather than an oversight: `gate_*`
# stays drivable outside a run — a `pack_run`, the drain, a project's own script
# — and a check that refused wherever no pilot had sealed anything would refuse
# there. What keeps that from being the shipped behaviour is `loop.sh` taking the
# seal before its first session and the test that fails if it stops.
gate_witness_moved() {
  local root="${1:-}" seal="${RALPH_WITNESS_SEAL:-}" path digest now mode moved=1
  [ -n "$seal" ] || return 1
  proc_lines "$seal"
  for digest in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$digest" path digest
    [ -n "$path" ] || continue
    if [ -n "$root" ]; then
      case "$path" in
        "$root" | "$root"/*) ;;
        *) continue ;;
      esac
    fi
    now="$(gate__digest "$path")"
    if [ "$now" = "$digest" ]; then continue; fi
    if [ "$now" = '-' ]; then
      printf '%s\t%s\n' "$path" gone
      moved=0
      continue
    fi
    mode="$(gate__witness_mode "${path##*/}")"
    case "$mode" in
      grows)
        # The byte count is the tail of the digest — `cksum` answers with the CRC
        # and the length, and `gate__digest` joins them — so a register that grew
        # is told from one that was rewritten shorter without a second stat.
        if [ "${now##*.}" -ge "${digest##*.}" ]; then continue; fi
        printf '%s\t%s\n' "$path" shorter
        ;;
      *) printf '%s\t%s\n' "$path" rewritten ;;
    esac
    moved=0
  done
  return "$moved"
}

# Whether one named witness is still the one that was taken. For the reader that
# has a path in hand and a sentence of its own to print — the value gate, whose
# refusal has to say what it refused to replay.
gate_witness_intact() {
  local want="$1" path what
  proc_lines "$(gate_witness_moved || true)"
  for what in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$what" path what
    if [ "$path" = "$want" ]; then return 1; fi
  done
  return 0
}

# Whether TEXT is the content the seal took for the witness at PATH — the same
# question as the one above, asked of bytes the caller has already read rather than
# of the file ([111]). For a reader that hands what it read on: asking the file and
# then reading it is two readings, and anything can rewrite the file between them
# and put it back after. Silent with no seal, and for a path the seal does not
# carry, as the check above is.
#
# The digest is `gate__digest`'s, `cksum` over the same bytes, so TEXT has to be
# them all — trailing newlines included, which a bare `$( )` would have eaten.
gate_witness_vouches() {
  local want="$1" text="$2" seal="${RALPH_WITNESS_SEAL:-}" line path digest
  [ -n "$seal" ] || return 0
  proc_lines "$seal"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$line" path digest
    [ "$path" = "$want" ] || continue
    [ "$(printf '%s' "$text" | cksum | awk '{ print $1 "." $2 }')" = "$digest" ]
    return
  done
  return 0
}

# The same measurement as the sentences a morning reader gets, one per witness.
# Non-zero when nothing moved.
#
# The gate refuses over any of these — `gate__frontier_pin_broken` reads the same
# channel — and this is what makes the refusal *nameable*. That split is the
# whole finding of the 10/09 pass: four of the nine witnesses fell in complete
# silence, and a night that stops without naming what stopped it is the same
# half-truth as a night that does not stop.
gate_witness_note() {
  local path what said=1
  proc_lines "$(gate_witness_moved || true)"
  for what in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$what" path what
    [ -n "$path" ] || continue
    case "$what" in
      gone)
        printf 'a witness this run took before its first session is gone (%s), and nothing in this run removed it: it is what a check here reads instead of the live source a session can write, so no guard downstream of it can see\n' "$path"
        ;;
      shorter)
        printf 'a register this run appends to has got shorter (%s), which is not a state this pack can produce: it is append-only by construction, so a line that was in it has been erased\n' "$path"
        ;;
      *)
        printf 'a witness this run took before its first session is not the one that was taken (%s): the file is there and its content is not, so a check here would read a source this run never vouched for\n' "$path"
        ;;
    esac
    said=0
  done
  return "$said"
}

# The clause the snapshot's refusal carries, so that a night stopped by a
# destroyed witness names the file rather than only the control. One line, the
# first finding: the refusal is a single sentence and the rest reaches `run.log`
# and the receipt through `gate_witness_note`.
gate__witness_clause() {
  local root="${1:-}" path what
  proc_lines "$(gate_witness_moved "$root" || true)"
  for what in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$what" path what
    [ -n "$path" ] || continue
    printf ' — %s is %s' "$path" "$what"
    return 0
  done
  return 0
}

# ── the iteration's own witness, held by its content ([100]) ─────────────────
#
# Everything above holds the witnesses of the **run**. The pin of [30] is not one
# of them: the pilot takes it once per iteration, after the seal and outside its
# three holders, and until this ticket what held it was one question —
# `[ -f "$pin/manifest" ] && [ -d "$pin/rules/.git" ]`. Destroying it closes the
# control, probed on 03/08/2026. Rewriting it was never asked about, and measured
# on 13/10/2026 it is the cheaper gesture by a whole night: a session that appended
# a rule to the shared `.git/info/exclude`, wrote behind it, put the same rule in
# the pin's copy and set the manifest's line back to the current digest —
# `gate__digest` is a `cksum` anybody can run — got four greens, one iteration,
# `resolved`, and **a rule that outlived the run**, at exit 0. The only trace was
# [24]'s zone line, the one a morning reader learns to skip.
#
# So the pin is held the way the run's witnesses are: by a census taken the
# instant it exists and kept where a session cannot reach it, a shell variable of
# the pilot (`RALPH_FRONTIER_PIN_SEAL`) set beside `RALPH_FRONTIER_PIN` and
# inherited by the fork the same way. [83] said an iteration has to answer for
# what it creates itself, because a fork can put nothing back into the pilot. The
# pin is the other case — the *pilot* creates it, before the fork — so the pilot
# can take its census, and nothing downstream of the fork can move that.
#
# The census is the whole tree and not the top level, which is all [81]'s walk
# looks at: `git check-ignore` answers from `rules/.git/info/exclude`, from
# `rules/.git/config` (which names `global`) and from every `.gitignore` copy under
# `rules/`, so a rule file *added* two levels down hides a path exactly as well as
# one rewritten at the top. Directories are entries, and so is a link where a file
# was: anything that is not what the pilot walked is a pin this iteration was not
# handed.
#
# [83]'s window argument — "nothing in this pack writes there while a session
# runs" — was checked before it was reused, and it did not hold: the share
# advanced `ledger-seen` as it read, and that write is gone (see
# `gate__frontier_mark`). So the census holds every file without exception, and
# the suite is what derives it: a pack that wrote into its pin after the census
# would stop every night in which the frontier moves, and the paired witness of
# this ticket is such a night.
#
# What it does not hold, written here rather than discovered. The census is taken
# a few lines after `mktemp -d`, and a process that loops on
# `$TMPDIR/ralph-ignore.*` — a survivor of an earlier session, or a sibling's
# session above `MAX_PARALLEL=1` — can write in that window and have its write
# sealed: [103]'s creation window, not closed here. And `cksum` is a CRC, so a
# rewrite crafted to keep the CRC and the length of a file the session can read is
# out of reach, which is [81]'s admission one directory over.

# What one entry is, as one word: a digest for a regular file, `dir`, `link`,
# `other`, or `-` when nothing is there. One definition for the walk and for the
# single-file question below, so the two cannot disagree about what "the same
# entry" means.
gate__frontier_pin_entry() {
  if [ -L "$1" ]; then
    printf 'link\n'
  elif [ -d "$1" ]; then
    printf 'dir\n'
  elif [ -f "$1" ]; then
    gate__digest "$1"
  elif [ -e "$1" ]; then
    printf 'other\n'
  else
    printf -- '-\n'
  fi
}

# Every entry under a directory, `path<TAB>what`, depth first.
#
# A name carrying a tab or a newline is printed as a fixed line rather than as
# itself, and that is not tidiness: the census is read line by line and field by
# field, so such a name could print a line of its own choosing — a held path and
# the digest it had — and stand in for a file that is no longer what it was. No
# name this pack writes carries either byte, so the fixed line is in no census and
# always reads as something that appeared.
gate__frontier_pin_walk() {
  local entry what
  for entry in "$1"/* "$1"/.*; do
    case "${entry##*/}" in . | ..) continue ;; esac
    case "$entry" in
      *$'\t'* | *$'\n'*)
        printf '%s/(a name with a tab or a newline in it)\todd\n' "$1"
        continue
        ;;
    esac
    what="$(gate__frontier_pin_entry "$entry")"
    [ "$what" != '-' ] || continue
    printf '%s\t%s\n' "$entry" "$what"
    if [ "$what" = dir ]; then gate__frontier_pin_walk "$entry"; fi
  done
  return 0
}

# The census of one pin, sorted. Taken by the pilot the instant the pin exists.
gate_frontier_pin_seal() {
  local pin="${1:-}"
  [ -n "$pin" ] && [ -d "$pin" ] || return 1
  gate__frontier_pin_walk "$pin" | LC_ALL=C sort
}

# The entries of this iteration's pin that are not what the pilot walked,
# `path<TAB>what`, `what` being `gone`, `rewritten` or `appeared`. Non-zero when
# none moved, which is every ordinary iteration — and silent with no census, for
# the reason `gate_witness_moved` gives: `gate_*` stays drivable outside a run,
# and what keeps that from being the shipped behaviour is `loop.sh` taking the
# census and the tests that fail if it stops.
gate__frontier_pin_moved() {
  local pin="${RALPH_FRONTIER_PIN:-}" held="${RALPH_FRONTIER_PIN_SEAL:-}" moved
  [ -n "$pin" ] && [ -n "$held" ] || return 1
  moved="$( {
    printf '%s\n' "$held" | awk '{ print "held\t" $0 }'
    gate__frontier_pin_walk "$pin" | awk '{ print "now\t" $0 }'
  } | awk -F'\t' '
    $2 == "" { next }
    $1 == "held" { held[$2] = $3; next }
    { now[$2] = $3 }
    END {
      for (p in held) {
        if (!(p in now)) print p "\tgone"
        else if (held[p] != now[p]) print p "\trewritten"
      }
      for (p in now) if (!(p in held)) print p "\tappeared"
    }' | LC_ALL=C sort)"
  [ -n "$moved" ] || return 1
  printf '%s\n' "$moved"
}

# Whether one file of this iteration's pin is still the one the pilot walked. For
# the readers that take a single file out of the pin and act on it — the manifest
# a restore reads its target from, the copy it puts back, the mark the register is
# read from — and that must not act on a file a session wrote. Held with no
# census, like everything above.
#
# Walked by expansion, not through a heredoc: bash 3.2 makes a heredoc a named
# file under `/var/tmp`, and this is a value something is decided on ([108]).
gate__frontier_pin_held() {
  local file="$1" held="${RALPH_FRONTIER_PIN_SEAL:-}" rest line
  [ -n "$held" ] || return 0
  rest="$held"
  while [ -n "$rest" ]; do
    case "$rest" in
      *$'\n'*) line="${rest%%$'\n'*}" rest="${rest#*$'\n'}" ;;
      *) line="$rest" rest='' ;;
    esac
    [ "${line%%$'\t'*}" = "$file" ] || continue
    [ "${line#*$'\t'}" = "$(gate__frontier_pin_entry "$file")" ] && return 0
    return 1
  done
  return 1
}

# The clause the snapshot's refusal carries for this pin, beside
# `gate__witness_clause` for the run's: the first entry that moved, by name.
gate__frontier_pin_clause() {
  local moved line what
  moved="$(gate__frontier_pin_moved)" || return 0
  line="${moved%%$'\n'*}"
  what="${line#*$'\t'}"
  case "$what" in
    appeared) printf ' — %s appeared' "${line%%$'\t'*}" ;;
    *) printf ' — %s is %s' "${line%%$'\t'*}" "$what" ;;
  esac
  return 0
}

# A pin that was set and cannot be read, or that is not the one this iteration
# was handed. Refused rather than ignored: the point of the pin is that what the
# checks can see does not depend on what the session left behind, so a missing
# one is a control that cannot see, and a rewritten one is a control that sees
# what the session chose.
#
# The run's witness of the shared sources and its register of movements are held to
# the same standard ([41]), and they have to be: they live in the same `$TMPDIR`
# under the same kind of unguessable name, so a session that can reach one can
# reach the other — and the fallbacks around them are "read the live sources",
# which is a quiet return to the behaviour this ticket removed. Destroying the pin
# stops the night; destroying these would have cost nothing.
#
# **And "these" was four names typed out here** until [81], where the directory
# held nine — so `global`, `path`, `guards` and `forensic.witness` were reachable
# by exactly the session that reaches the pin and cost nothing at all. The list is
# gone: what is asked now is `gate_witness_moved`, which is a walk of what the
# pack itself wrote. Two lines survive it and neither is a list. The floor below
# is for a `gate_*` driven outside a run, where no pilot sealed anything: the
# directory has to be there and the register has to be readable, because the check
# under it reads that register. The ledger's own mark stays here rather than
# moving into the seal, and that is not tidiness — a register is *expected* to
# grow, so what makes a shorter one a finding is this iteration's own mark and not
# the length the run started with.
gate__frontier_pin_broken() {
  local pin="${RALPH_FRONTIER_PIN:-}" common="${RALPH_FRONTIER_COMMON:-}" seen total
  [ -n "$pin" ] || return 1
  [ -f "$pin/manifest" ] && [ -d "$pin/rules/.git" ] || return 0
  # And the question of the content ([100]), after the one of existence and not
  # in its place: the census is the pilot's, so a `gate_*` driven outside a run has
  # none and still falls to the line above.
  if gate__frontier_pin_moved >/dev/null; then return 0; fi
  [ -n "$common" ] || return 1
  # The seal first and the floor second, and the order is what makes a stopped
  # night nameable: a witness the seal covers is refused *by name* here, where
  # the floor below can only say that something is missing.
  if gate_witness_moved "$common" >/dev/null; then return 0; fi
  [ -d "$common" ] && [ -f "$common/ledger" ] || return 0

  # A register that got shorter is one somebody rewrote: it is append-only by
  # construction, so a length below this iteration's own mark is not a state this
  # pack can produce. What it does *not* catch is written down rather than implied
  # — a truncation back to exactly an iteration's mark erases a movement that
  # iteration had not read yet, and nothing here can tell that from a night in
  # which nothing moved.
  seen="$(gate__frontier_mark)"
  total="$(awk 'END { print NR + 0 }' "$common/ledger")"
  [ "$total" -lt "$seen" ] && return 0
  return 1
}

# The rule sources that are not what the pin recorded — appeared, vanished or
# changed — as `kind<TAB>name`. Non-zero when the frontier has not moved, so a
# caller can ask and then do nothing, which is the normal case and the cheap one.
#
# The symmetric difference of two manifests: a line present in both appears twice
# and `uniq -u` drops it. Names are unique inside one manifest, so nothing else
# can pair up.
#
# **And a pin whose manifest is gone still has a shared half to answer from**
# ([109]). Until then this returned on `[ -f "$pin/manifest" ]`, and that was the
# whole of what a destroyed pin bought: the snapshot refuses and the night stops
# ([30], [34]) — but nothing put back either, so a session that widened
# `.git/info/exclude` and then removed its pin left the rule in place after the
# stop. Measured on 13/10/2026, exit 4, and the rule still there for the next run
# to pin as the project's own: the two-step laundering [34] closed for the tree,
# open one directory up. The pin copied its shared half from the run's witness in
# the first place ([41]), and `gate__frontier_pinned_manifest` already reads it
# from there when the run's seal vouches for it ([100]) — so a destroyed pin is
# compared on that half and on nothing else.
#
# Nothing else, because the tree half has no reference left: compared against
# nothing, every `.gitignore` of the tree would read as moved, and
# `gate_moved_tree_rules` would print them as this session's. It is not put back
# on any path either — a tree rule is project work and goes with the rollback.
# And nothing at all when nothing vouches for the run's witness: that comparison
# would be against nothing too, and it would announce every shared source as moved
# and not put back. The existence check is not relaxed by any of this — the
# snapshot still refuses a pin it cannot read, and the night still stops; what
# changes is that it stops with the frontier where the run found it.
gate_frontier_moved() {
  local pin="${RALPH_FRONTIER_PIN:-}" pinned moved
  [ -n "$pin" ] || return 1
  if [ -f "$pin/manifest" ]; then
    moved="$( { gate__frontier_manifest; gate__frontier_pinned_manifest || true; } |
      LC_ALL=C sort | uniq -u | cut -f1,2 | LC_ALL=C sort -u)"
  else
    pinned="$(gate__frontier_pinned_manifest)" || return 1
    moved="$( {
      gate__ignore_shared_manifest
      gate__config_manifest
      printf '%s\n' "$pinned" | awk -F'\t' '$1 != "tree" && $1 != ""'
    } | LC_ALL=C sort | uniq -u | cut -f1,2 | LC_ALL=C sort -u)"
  fi
  [ -n "$moved" ] || return 1
  printf '%s\n' "$moved"
}

# What this iteration was handed, as manifest lines, and whether anything vouches
# for it ([100]). Its own pin's manifest when the census says that is the one the
# pilot walked; otherwise the tree half of the pin and the shared half from the
# run's witness, when the run's seal says *that* is the one taken — the pin copied
# its shared half from there in the first place ([41]), so on every night nobody
# forged anything the two are the same answer.
#
# Non-zero when neither can be vouched for, with the pin's manifest printed all
# the same: compared against nothing, every shared source would read as moved.
# What a caller must not do on that answer is *act*. A restore takes its target
# from here — `core.excludesFile` is set back to the value this names — so a
# restore that trusted a manifest the session wrote would install the session's
# frontier and call it put back.
#
# The pin's own manifest only when it is *there* ([109]). With no census — a
# `gate_*` driven outside a run — `gate__frontier_pin_held` vouches for anything,
# a file that is gone included, and that was harmless while the only caller
# returned on a missing manifest first. It no longer does, and an empty manifest
# vouched for is one against which every shared source moved, each with the empty
# string as its target — measured: `core.excludesFile` set to nothing and the
# repository's own `core.precomposeunicode` unset, both called put back.
gate__frontier_pinned_manifest() {
  local pin="${RALPH_FRONTIER_PIN:-}" common="${RALPH_FRONTIER_COMMON:-}"
  if [ -f "$pin/manifest" ] && gate__frontier_pin_held "$pin/manifest"; then
    cat "$pin/manifest" 2>/dev/null || true
    return 0
  fi
  if [ -n "$common" ] && [ -f "$common/manifest" ] &&
    gate_witness_intact "$common/manifest"; then
    awk -F'\t' '$1 == "tree"' "$pin/manifest" 2>/dev/null || true
    cat "$common/manifest"
    return 0
  fi
  cat "$pin/manifest" 2>/dev/null || true
  return 1
}

# One source's value in what this iteration was handed. Non-zero when nothing
# vouches for that manifest, and then the value is no target.
gate__frontier_pinned() {
  local manifest rc=0
  manifest="$(gate__frontier_pinned_manifest)" || rc=1
  printf '%s\n' "$manifest" | awk -F'\t' -v name="$1" '$2 == name { print $3 }'
  return "$rc"
}

# The file a restore copies one shared source back from: the pin's copy when the
# census says it is the one walked, the run's witness when its seal says that one
# is, and nothing otherwise — in which case the source is named as one this run
# could not put back, which is then true. Until [100] the copy was the pin's,
# unasked: a pin rewritten by the session did not put the frontier back, it
# installed the session's.
gate__frontier_held_copy() {
  local slot="$1" copy="$2" common="${RALPH_FRONTIER_COMMON:-}"
  if [ -f "$copy" ] && gate__frontier_pin_held "$copy"; then
    printf '%s\n' "$copy"
    return 0
  fi
  if [ -n "$common" ] && [ -f "$common/$slot" ] &&
    gate_witness_intact "$common/$slot"; then
    printf '%s\n' "$common/$slot"
    return 0
  fi
  return 1
}

gate__frontier_current() {
  { gate__frontier_manifest || true; } |
    awk -F'\t' -v name="$1" '$2 == name { print $3 }'
}

# Put one source back where the pin found it, and answer whether it is really
# back. Attempt and then verify, because the attempt can succeed on the wrong
# level: `git config --unset` writes the repository's config, so a value a session
# put in the *user's* config would survive it and the restore would be a lie.
#
# Dispatched on the **kind** and not on the name since [46]: a `cfg` source is a
# configuration key whose name a session chooses, so a `case` on the name alone
# would be a case a session gets to steer.
gate__frontier_restore() {
  local kind="$1" name="$2" pinned target copy
  # A target nothing vouches for is no target ([100]): see
  # gate__frontier_pinned_manifest.
  pinned="$(gate__frontier_pinned "$name")" || return 1
  if [ "$kind" = cfg ]; then
    gate__config_restore "$name" "$pinned"
    return
  fi
  case "$name" in
    'core.excludesFile')
      if [ "$pinned" = '-' ]; then
        proc_git config --unset-all core.excludesFile >/dev/null 2>&1 || true
      else
        proc_git config core.excludesFile "$pinned" >/dev/null 2>&1 || true
      fi
      ;;
    '.git/info/exclude')
      target="$(gate__ignore_exclude_path)"
      [ -n "$target" ] || return 1
      if [ "$pinned" = '-' ]; then
        rm -f "$target" 2>/dev/null || true
      else
        copy="$(gate__frontier_held_copy exclude \
          "${RALPH_FRONTIER_PIN}/rules/.git/info/exclude")" || return 1
        # The directory too: a session that removed `info/` outright would
        # otherwise leave a restore that reports success and put nothing back —
        # which the verification below would catch, but as a mystery.
        mkdir -p "$(dirname "$target")" 2>/dev/null || true
        cp "$copy" "$target" 2>/dev/null || true
      fi
      ;;
    *) return 1 ;;
  esac
  [ "$(gate__frontier_current "$name")" = "$pinned" ]
}

# The frontier this run has seen move while this iteration was in flight, put back
# where the run can reach it, and phrased as findings for the scope-guard to
# carry. Non-zero when it found something, so `gate_run` can fill a variable and
# forget about it.
#
# **Who is charged, and why it cannot be who wrote it** ([41]). This function used
# to answer "has the frontier moved since *my* witness", which was the same
# question as "who moved it" for exactly as long as one iteration lived at a time.
# With two in flight it is a draw: the first gate to look finds the widening,
# reports it, is rolled back and billed a retry, and puts the file back — so the
# iteration whose session actually wrote it arrives at its own gate to find
# nothing moved, and goes green, commits, resolves. Probed at `MAX_PARALLEL=2`;
# the same pair at `MAX_PARALLEL=1` bills the author three times to escalation, so
# it is the concurrency and not the scenario that moves the bill.
#
# There is no fix that attributes, and that is a property of the sources rather
# than a gap in this code: `.git/info/exclude` is one file in the git directory
# every worktree shares, so nothing observable says which of them wrote it. Of the
# two honest exits, this is the one taken: **every iteration in flight when the
# frontier moved is charged**. The movement goes into a register the restore does
# not erase, and each iteration reads what was recorded after its own spawn. What
# that does not hold is written down and said out loud in the findings: a sibling
# that wrote nothing pays a retry, and at its last attempt an escalation, for a
# file its session never opened.
#
# The exit not taken — serializing iterations as soon as a frontier moves — is
# refused on its cost: a movement is only ever *detected* at a gate, so by then
# both sessions have already run, and what serializing buys is the next iteration
# rather than this one. It would also hand every session a one-line way to take
# the run's concurrency away for the rest of the night.
#
# Four kinds, and the difference is the whole of the design:
#
#   tree  a `.gitignore` of the working tree. Ordinary project work — a ticket is
#         allowed to add an ignore rule and [19]'s installer writes one — so
#         nothing is restored and nothing is red. What the rule hides is judged
#         this time round all the same, because the snapshot obeys the pinned
#         rules; from the next iteration on, the rule is what the session was
#         handed and the zone is honestly the project's.
#   dir   `.git/info/exclude` and `core.excludesFile`. Not versioned, not
#         declarable in a write-surface, and between them they decide what every
#         check here can see. Put back from the pin, because otherwise the *next*
#         iteration would pin the widened frontier and inherit the blindness as
#         the project's own configuration — one red iteration would buy a night.
#         And red, on exactly the grounds the sealed configuration is red: this is
#         the harness's own visibility, and no surface may cover it.
#   host  the global excludes file, outside the repository. Red on the same
#         grounds, and this run cannot put it back — what a session writes outside
#         the tree is out of reach of a pack that diffs trees, and the rampart
#         there is the host's isolation ([24]). The iteration that moved it is
#         still judged through the pin; a later one is not, and that residue is
#         written down rather than papered over.
#   cfg   a git configuration key that makes git run a program or transform a
#         content, and `.git/info/attributes`, which arms those on a path ([46]).
#         Not about seeing at all: `core.fsmonitor` is a command git executes on
#         every index refresh — 252 of them on a probed run of two iterations, in
#         the *pilot's* process tree — and a `filter.<n>.smudge` rewrites what git
#         writes into every worktree the run makes afterwards. Red on the same
#         grounds as `dir` and put back the same way, with one difference that is
#         stated in the finding rather than assumed: the restore is an `unset` in
#         **this repository's** config, so a value that came from the operator's
#         `~/.gitconfig`, from the machine's, or from a key a session *removed* is
#         named as one this run could not put back — and the iteration, and every
#         iteration of this run after it, stays red over it. Fail-closed and loud
#         **about the verdict**, which is the same residue `host` has one line up —
#         and silent, until [104], about what the program did in the meantime: it
#         goes on running for every git of this run that refreshes an index or
#         fires a hook, and it held the descriptors of whichever shell ran that
#         git — 204 forged lines in a receipt from a `core.fsmonitor` in
#         `~/.gitconfig`, at MAX_PARALLEL=1, while every finding said red. It still
#         runs; it holds nothing now, because no git of the pack does (`proc_git`).
#
# In two passes, and that is the lesson of [29] rather than a shape: a finding has
# to be net of what the run *did* put back. `core.excludesFile` names the file the
# rules come from, so moving it moves two sources at once — the key and the file it
# now points at — and reporting both from one look at the manifest announced a
# path outside the repository as unrecoverable a line after restoring the key that
# had brought it into play. Probed on 03/08/2026: the second finding named a file
# no session had touched.
gate_frontier() {
  local mark="${1:-}" mine share
  [ -n "${RALPH_FRONTIER_PIN:-}" ] || return 0
  mine="$(gate_frontier_put_back "$mark")"
  share="$(gate__frontier_share "$mine" "$mark")" || true
  [ -n "$share" ] || return 0
  printf '%s\n' "$share"
  return 1
}

# Detect, put back, record — and stop there, without reading this iteration's
# share of the register.
#
# Public because it has a second caller, and the second caller is the point
# ([46]). The three sites [32] wired are all *after* the tracker guard, and the
# tracker guard reads and writes files through whatever git has been configured to
# do to them: `tracker_local_snapshot` stages `issues/` — so a `clean` filter
# rewrites every ticket on the way into the tree it compares — and its
# `checkout-index` writes them back out through the matching `smudge`. A session
# that installed a filter and left could have the guard rewrite the whole tracker
# on disk, durably, before anything got as far as noticing. So the loop puts the
# frontier back the moment its session returns, and the gate's own call then finds
# nothing moved and reads the movement out of the register instead — which is what
# the register is for.
#
# Under a guard in the common git directory, for the reason the fold takes one
# ([13]): every source but `tree` is shared by every worktree, so two iterations
# detecting and restoring at once would each write over the other's attempt and
# each record a movement for one widening. Under it, the first one through puts
# the file back and the second finds nothing moved — which is what makes "the
# restore happens once" a fact rather than an intention.
#
# A guard that cannot be taken is not a reason to skip the restore: the target is
# a fixed value from the run's witness, so the worst an unguarded race costs is
# the same movement recorded twice, and skipping would cost the night. Released
# only if it was taken — `state_guard_release` matches on `$$`, which a subshell
# of the pilot shares with its siblings, so releasing a guard we never held would
# take it away from the iteration that does.
gate_frontier_put_back() {
  local mark="${1:-}" mine took=0
  [ -n "${RALPH_FRONTIER_PIN:-}" ] || return 0
  if concurrency_frontier_take; then took=1; fi
  mine="$(gate__frontier_detect)" || true
  gate__frontier_record "$mine" "$mark" || true
  if [ "$took" = 1 ]; then concurrency_frontier_release || true; fi
  [ -z "$mine" ] || printf '%s\n' "$mine"
  return 0
}

# What moved since this iteration's witness, put back, and phrased. The detection
# proper: everything above it is about who gets told.
gate__frontier_detect() {
  local kind name rc=0

  proc_lines "$( { gate_frontier_moved || true; } )"
  for name in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$name" kind name
    [ "$kind" = dir ] && [ -n "$name" ] || continue
    if gate__frontier_restore "$kind" "$name"; then
      printf 'moved the ignore frontier in %s, which decides what every check here can see — no write-surface may cover it (put back)\n' "$name"
    else
      printf 'moved the ignore frontier in %s, which decides what every check here can see — and this run could not put it back\n' "$name"
    fi
    rc=1
  done

  proc_lines "$( { gate_frontier_moved || true; } )"
  for name in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$name" kind name
    [ "$kind" = host ] && [ -n "$name" ] || continue
    printf 'moved the ignore frontier in %s, outside the repository — no write-surface may cover it, and nothing here can put it back\n' "$name"
    rc=1
  done

  # And the half that is not about seeing at all ([46]): what git *runs*, and what
  # it transforms on the way into a worktree. Said in its own words rather than
  # under the sentence above, because a human who reads "the ignore frontier" about
  # `core.fsmonitor` has been told the wrong thing about what just happened.
  proc_lines "$( { gate_frontier_moved || true; } )"
  for name in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$name" kind name
    [ "$kind" = cfg ] && [ -n "$name" ] || continue
    if gate__frontier_restore "$kind" "$name"; then
      printf 'moved %s, which decides what git executes and what it hands the next session — no write-surface may cover it (put back)\n' "$name"
    else
      printf 'moved %s, which decides what git executes and what it hands the next session — and this run could not put it back: what answers for it now is not written in this repository, and nothing here writes outside it\n' "$name"
    fi
    rc=1
  done
  return "$rc"
}

# One movement into the run's register, tagged with the witness of the iteration
# that saw it. The tag is the pin's path — a name in `$TMPDIR` no session is told,
# the same secret the pin itself is ([40]) — and it is what lets the reader tell
# "I found this" from "a sibling found this while I was in flight".
#
# Appended and never rewritten: the register is the one trace of a widening that
# outlives the restore, so a writer that could shorten it would hand a session the
# eraser this whole section exists to take away.
gate__frontier_record() {
  local findings="$1" mark="${2:-}" common="${RALPH_FRONTIER_COMMON:-}" line
  local tag="${RALPH_FRONTIER_PIN:-}" tab nl seen
  [ -n "$common" ] && [ -f "$common/ledger" ] || return 0
  [ -n "$findings" ] || return 0

  # Once per movement per iteration, and it is the register that says so rather
  # than a convention about call sites ([46] on [41]). [41] wrote "one caller per
  # iteration, whichever path it takes", and `failures_handle` keeps a flag to
  # honour it — because a movement **no restore can undo** is re-detected by every
  # look, so a second look recorded it a second time and billed every sibling in
  # flight for it twice. That invariant broke the moment the loop started putting
  # the frontier back before the tracker guard: two calls, one iteration.
  #
  # So the rule moves into the thing it is about. A line this pin has already
  # recorded and **not yet read** is not appended again. Scoped to the unread part
  # on purpose: the re-slice asks from the mark it took before its planning
  # session, so the same sentence recorded after that is a genuinely new event —
  # which is exactly that session moving the same source a second time ([32]),
  # and dropping that one would under-report a movement nothing else names.
  tab="$(printf '\t')"
  nl='
'
  seen="$nl$(tail -n "+$(($(gate__frontier_mark "$mark") + 1))" "$common/ledger" 2>/dev/null ||
    true)$nl"
  proc_lines "$findings"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$line" ] || continue
    case "$seen" in
      *"$nl$tag$tab$line$nl"*) continue ;;
    esac
    printf '%s\t%s\n' "$tag" "$line" >>"$common/ledger"
    seen="$seen$tag$tab$line$nl"
  done
  return 0
}

# This iteration's share of the register: every movement recorded since its pin
# was taken, whoever saw it. One iteration can ask twice — `gate_run` before the
# fan, and `failures_reslice` after the planning session it spawns ([32]) — and
# the second ask is about what moved since that session started, not about the
# whole night. It says so by handing over the mark it took before spawning it.
#
# Until [100] the mark was advanced here instead, written back into the pin as
# this read — so the one file of the pin this pack rewrote under a session was
# the one that decides what the session is billed for, and a session that wrote
# it first was billed for nothing (see `gate__frontier_mark`). A mark held in the
# caller's memory is one no session reaches.
#
# With no register — `gate_*` driven outside a run — an iteration is charged for
# what it saw itself, which is what this did before [41].
gate__frontier_share() {
  local mine="$1" mark="${2:-}"
  local pin="${RALPH_FRONTIER_PIN:-}" common="${RALPH_FRONTIER_COMMON:-}"
  local ledger seen total tag finding foreign=0

  ledger="$common/ledger"
  if [ -z "$common" ] || [ ! -f "$ledger" ]; then
    # Spelled as an `if` rather than an `&&`, because this one is not protected by
    # its caller the way the rest of this file is: an `&&` whose left half is false
    # returns non-zero, and a caller that ever stops wrapping this in `|| true`
    # would take the run down here on the ordinary case of nothing to report.
    if [ -n "$mine" ]; then printf '%s\n' "$mine"; fi
    return 0
  fi

  seen="$(gate__frontier_mark "$mark")"
  total="$(awk 'END { print NR + 0 }' "$ledger")"
  [ "$total" -gt "$seen" ] || return 0

  proc_lines "$(tail -n "+$((seen + 1))" "$ledger" 2>/dev/null || true)"
  for finding in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$finding" tag finding
    [ -n "$finding" ] || continue
    printf '%s\n' "$finding"
    [ "$tag" = "$pin" ] || foreign=1
  done

  # And the line that says what nobody can be charged for. Printed only when a
  # movement this iteration did not see itself lands in its share — so it never
  # appears at `MAX_PARALLEL=1`, where the iteration that looks is the only one
  # that could have written. It is a finding like the others and rides on the
  # scope-guard's output: a bill nobody can contest has to be readable by the
  # person who gets it.
  #
  # Unless this iteration's mark is not one it was handed ([109]). A pin whose
  # `ledger-seen` is gone or rewritten reads from the start of the run — the price
  # [100] set, so that rewriting the mark never buys a smaller bill — and then a
  # line tagged by another pin may simply be an earlier iteration's: probed at
  # `MAX_PARALLEL=1`, a retry that destroyed its pin was told the frontier had
  # moved "while more than one iteration was in flight" about the movement its own
  # first attempt had been billed for. Hidden until then behind the snapshot's
  # refusal on the gate path; the refusal carries these findings now. The bill
  # stays the whole night; the sentence says that is what it is.
  [ "$foreign" = 1 ] || return 0
  if [ -n "$mark" ] ||
    { [ -f "$pin/ledger-seen" ] && gate__frontier_pin_held "$pin/ledger-seen"; }; then
    printf '%s\n' \
      'the ignore frontier above moved while more than one iteration was in flight — those sources are shared by every worktree, so nothing here can tell which session wrote them and every iteration in flight is charged'
  else
    printf '%s\n' \
      "the ignore frontier above is every movement this run recorded, because this iteration's mark in the run's register is not the one its witness was taken with — nothing here can tell which of them came while it was in flight and which before it existed, and it is charged for all of them"
  fi
  return 0
}

# What this **run** is leaving of the shared frontier somewhere it did not find
# it, as `kind<TAB>name`. Non-zero when it is leaving nothing, which is every
# ordinary night.
#
# The same symmetric difference as `gate_frontier_moved`, one level up: against
# the run's witness rather than an iteration's pin, and over the shared sources
# only. That is the whole of what makes it mean "residue" — everything a restore
# could put back has been put back by then, source by source, so what is still
# different is what no restore reached: a value that answers from the operator's
# `~/.gitconfig` or from the machine's, a key a session removed, a global excludes
# file outside the repository ([30], [46]).
#
# The tree half is deliberately out: a `.gitignore` a session wrote is ordinary
# project work, it is committed or rolled back with everything else, and the next
# run is *supposed* to be handed it.
#
# Its reader is [09], which asks it before arming a one-shot successor. A fresh
# run pins the configuration it finds, so this list is exactly what a successor
# would adopt as the project's own and never mention again.
gate_frontier_residue() {
  local common="${RALPH_FRONTIER_COMMON:-}" left
  [ -n "$common" ] && [ -f "$common/manifest" ] || return 1
  left="$( { gate__ignore_shared_manifest; gate__config_manifest;
    cat "$common/manifest"; } |
    LC_ALL=C sort | uniq -u | cut -f1,2 | LC_ALL=C sort -u)"
  [ -n "$left" ] || return 1
  printf '%s\n' "$left"
}

# ── what decides which program the pack runs at all ([52]) ───────────────────
#
# Everything above is about what a check can *see* and what git *runs*. One thing
# is upstream of all of it, this file included: `PATH`. The pack runs `git`,
# `claude`, `at`, `date` and `cksum` by their bare names, in the pilot's own
# shell, and a session can put a file in a directory that is already on that
# PATH — `~/.local/bin`, `/usr/local/bin` on many macs, `node_modules/.bin` under
# an `npm run`. No ticket declares that directory, no rollback reaches it, and no
# tree the scope-guard compares contains it.
#
# Measured on 30/08/2026 rather than reasoned about (`sondes/passe-30-08/r5`): a
# session plants a passthrough `git` from a **green** iteration; the run it
# planted from makes **0** calls through it, and the **next** run makes **204** —
# `rev-parse --git-dir`, `worktree list --porcelain`, `config --get
# core.excludesFile` among them, which is the working-tree lock ([22]), the
# visibility frontier ([30], [41], [46]) and the tree the scope-guard judges
# ([21], [29]), all answered by a file a session wrote. The zero is not a reprieve
# and it is the reason this is watched at the level it is watched at: bash
# **hashes** a command path the first time it resolves it, and the pilot resolved
# `git` long before that session existed. What is exposed is therefore every
# *fresh* shell — the next run, the `bash -c` of `TEST_CMD` and `TYPECHECK_CMD`,
# and the successor, days out.
#
# A witness built *with* git cannot witness *against* git, which is why [46]'s
# answer does not reach here: `gate_frontier_common` asks git what the
# configuration says. And `claude` is the same door and worse — an interposed one
# owns the sessions **and** the review lenses of the next run, which is both
# halves of the judgement ([06], [20]).
#
# ── what this is, and the two exits it was chosen from ───────────────────────
#
# **A witness and a refusal to arm, out of one measurement.** Not a control, and
# that is [15]'s posture for [15]'s reason: nothing in this pack reaches outside
# the repository to undo a file, and reddening an iteration over a binary the
# operator upgraded would end a night on `brew upgrade`. So a program that moved
# under this run costs a `receipt_gap` and a line on `run.log` — and, because the
# damage lands on the next *fresh* shell rather than on this one, a run that is
# leaving one behind **arms no successor** (`scheduler_arm`, which is [09]'s
# reasoning applied to the second kind: a fresh run adopts what it finds and
# never says it again).
#
# The third exit — a preflight refusing a PATH that points inside the tree the
# session writes — is **not** taken as such, and the reason is a price rather
# than a doubt: `node_modules/.bin` on PATH is what `npm run` does, so refusing it
# would refuse an ordinary way of starting a run, and an absolute directory under
# the project tree is watched by the witness below like any other. Its one
# sub-case that no witness can cover is taken, and only that one — see
# `gate_path_preflight`.
#
# ── where the bar is, and it is calculated rather than guessed ───────────────
#
# The obvious witness — the *directories* on PATH — is the wrong one twice. It
# watches thousands of files this pack never runs, so any `brew upgrade` at all
# moves it: noise, on a channel whose consequence is refusing to arm a successor.
# And it still would not say *which* program answered. What is watched is
# therefore the **resolution and the content of the names this pack executes**:
# one `command -v` per name — a shell builtin, so PATH is read and nothing is run
# — and one digest of what it resolved to. A `git` planted ahead of the real one
# moves the resolution; a `git` overwritten in place moves the digest; an upgrade
# of a tool this pack never runs moves neither.
#
# What that leaves, written here because nothing else holds it: `cksum` is itself
# resolved through PATH, so a session that planted one first would fabricate this
# manifest — the same sentence as "a witness built with git cannot witness
# against git", one turn lower, and it is why `cksum` is on the list below. What
# bounds it is *when* the baseline is taken: before the first session of the run
# exists. Fabricating it needs a plant a **previous** run left behind, which is
# the case the refusal to arm exists to stop.

# The names this pack runs, and therefore the names a session can answer for.
#
# Derived from the criterion — **what this pack executes by its bare name and
# then believes** — and not from the two the probe happened to plant ([31], and
# `gate_config_keys` one section up for the same rule).
#
# **Since [91] the criterion is derived by a test rather than trusted here.**
# `test/gate.bats` lexes the same zone the layering rules and the globals census
# walk, keeps the command positions of the code and nothing of the prose, and
# asserts this list *equals* what it finds. Until then the list was written by
# hand and had been incomplete since the day [52] wrote it: five names it never
# carried — `bash`, `sh`, `chmod`, `cmp`, `rmdir` — and two it carried for call
# sites this pack does not have, `diff` and `touch`. `bash` is the one that
# mattered: the four commands a project's verdict is made of go through it.
# [103] widened what the test reads by one shape and not the criterion: a name
# handed literally to `gate_path_where` is resolved through PATH as surely as one
# in a command position, and `lsof` is resolved that way so that it never is in
# one.
#
# Bash **builtins are absent, and that is the criterion rather than an omission**:
# `printf`, `read`, `test`, `[`, `kill`, `cd`, `pwd`, `command` and `wait` are
# resolved by the shell and never through PATH, so no file can stand in for them.
# That is also why this list is shorter than a reading of the source suggests —
# `kill` appears thirty-seven times in this pack and cannot be substituted. The
# test takes that exclusion from `compgen -b` and `compgen -k` rather than from a
# second hand-written list.
#
# What a substituted one buys, by group:
#
#   git claude          both halves of the judgement: every tree the scope-guard
#                       compares, the working-tree lock, the visibility frontier
#                       — and every session and every review lens.
#   bash sh             the interpreter of every verdict a project's own commands
#                       carry — `bash -c "$TEST_CMD"`, `bash -c "$TYPECHECK_CMD"`,
#                       the two of `playthrough__bounded` — and the shell frozen
#                       into a successor's command line ([91]). A substituted one
#                       owns the exit code this pack believes above everything
#                       else, so a repair made *inside* the gate would be made
#                       inside a process the plant already owns.
#   at systemd-run      what the night hands to, hours after anyone stopped
#                       reading ([09]).
#   curl date           what the run believes about the subscription and about
#                       time: a wall, a reset, a claim's liveness ([08], [12]).
#   cksum awk sed grep  the pack's own arithmetic — every digest, every manifest,
#   tr cut sort uniq    every ledger and every verdict this file computes is read
#   head tail wc cat    back through one of these. (`cmp` was one until [112],
#   find ls             which took away the one comparison it made: the lesson
#                       index is compared in memory now.)
#   mktemp              the names of the four secrets that are secret because
#                       nothing exports them ([30], [40]): a predictable one is
#                       a register a session can find.
#   rm rmdir cp mv      what a rollback, a worktree and an install are made of
#   mkdir chmod         ([07], [13], [19]).
#   basename dirname
#   ps sleep
#   uname               which chain this platform gets, and therefore whether a
#                       successor survives a reboot.
#   lsof                who else holds a channel this pack keeps out of reach
#                       ([103]) — the one name here that is never launched by
#                       its bare name: the pilot resolves it once, through
#                       `gate_path_where`, and every check runs that path.
#                       Resolved by name all the same, so a plant in front of
#                       it before the run, or a rewrite of the file it resolved
#                       to during it, is the same event as for `git`.
#
# A call site added to this pack in a program not on this list reopens the hole
# with nothing to notice it. **That debt is the one [91] paid on this list**: the
# derivation above fails the day a ticket adds such a call site. It is still open
# on `gate_config_keys`, which has no such test, and it is written in both places
# on purpose.
gate_path_programs() {
  printf '%s\n' \
    git claude bash sh at systemd-run curl date cksum awk sed grep tr cut sort \
    uniq head tail wc cat find ls mktemp rm rmdir cp mv mkdir chmod \
    basename dirname ps sleep uname lsof
  return 0
}

# The first word of the four commands a project hands this pack, when that word
# is a bare name — `npm`, `jest`, `pytest`, `cargo`, and in this suite
# `stub-cmd`. Derived from the configuration and never retyped.
#
# This is the half of [91] that is a decision and not an oversight. The criterion
# above is "what **this pack** launches by its bare name", and these four are
# launched by the project's own command line, so they fall outside it — which is
# exactly the answer [91] refused to accept: this pack does not merely run that
# program, it believes its exit code more than anything else it measures. A
# `TEST_CMD` whose first word a session put in front of the real one on the PATH
# makes every iteration of the night green, and the four sites where that word is
# read are the four branches of the objective tier. So it is watched like the
# rest, and a move refuses the successor like the rest.
#
# **What it does not buy, said rather than implied**: only the first word. `npm`
# spawns `node` spawns the runner, and none of that is on any list — this holds
# the door the pack itself opens, not the chain behind it. A first word that is
# not a bare name is skipped and not guessed at: an absolute or relative path
# (`./node_modules/.bin/jest`) is a file in the project, judged by the scope-guard
# like any other; a word carrying an expansion (`$NPM test`) resolves to
# something different in every shell, which is `gate_path_preflight`'s reason for
# refusing a relative PATH entry; and a builtin first word (`cd`, `:`) names no
# file at all. All three land as "nothing to pin" rather than as a name.
#
# **An environment assignment is a prefix and not the command**, and that one is
# walked past rather than skipped: `NODE_ENV=test npm test` is an ordinary
# `TEST_CMD`, and reading it as "nothing to pin" would drop the runner on exactly
# the projects that are careful enough to set a variable. Any number of them, the
# way the shell reads them.
#
# Empty is the ordinary case for two of the four — `TYPECHECK_CMD` unset or
# `none`, `RUN_CMD` and `VISUAL_CMD` on a project with no value gate ([17]) — so
# it is silence and never a finding.
gate_path_project_programs() {
  local cmd rest word
  for cmd in "${TEST_CMD:-}" "${TYPECHECK_CMD:-}" "${RUN_CMD:-}" "${VISUAL_CMD:-}"; do
    rest="$cmd"
    word=''
    while [ -n "$rest" ]; do
      case "$rest" in
        [[:space:]]*)
          rest="${rest#?}"
          continue
          ;;
      esac
      word="${rest%%[[:space:]]*}"
      case "$word" in
        [A-Za-z_]*=*)
          rest="${rest#"$word"}"
          word=''
          continue
          ;;
      esac
      break
    done
    # A path, an expansion, a quoted or escaped word: not a name this pack can
    # resolve on behalf of the shell that will run it. One branch per form rather
    # than one bracket expression, because a bracket holding a backtick and both
    # quotes is a line nobody can read back.
    case "$word" in
      '' | none) continue ;;
      */*) continue ;;
      *'$'*) continue ;;
      *'`'*) continue ;;
      *'"'* | *"'"*) continue ;;
      *'\'*) continue ;;
      *=*) continue ;;
    esac
    printf '%s\n' "$word"
  done
  return 0
}

# Where one name would resolve **in a fresh shell**, or `-` for a name no
# directory on this PATH answers for.
#
# The search is done here, over PATH, and never asked of `command -v` — and that
# is the trap this whole ticket is about, walked into once while delivering it.
# Bash **hashes** a command path the first time it resolves one, and `command -v`
# and `type -P` both answer out of that table. In the pilot's own shell, which
# resolved `git` before the first session of the night existed, they go on
# answering `/usr/bin/git` however many `git`s a session has since planted in
# front of it: measured, and the witness read "nothing moved" on exactly the run
# whose successor would run the plant. The exposed party is every shell that has
# hashed *nothing* — the next run, the `bash -c` of `TEST_CMD`, the job days out
# — so the question this asks has to be theirs and not this shell's.
#
# `hash -r` would fix the answer and buy the defect with it: a shell that clears
# its table is a shell that then *runs* what it just found. So this is a search
# and never a resolution, and nothing here executes anything — which is also what
# lets `gate_path_preflight` run before the pack's first program.
#
# An empty or relative entry is skipped rather than resolved against a working
# directory: `gate_path_preflight` refuses a run carrying one, and answering for
# `.` here would be answering about a different directory than the shell being
# warned about. A name that resolves to nothing absolute is `-` and never the
# word itself — a builtin, a function and a missing binary are all "no file a
# session could have written", and recording `git` as a location would make every
# later comparison meaningless.
#
# **Public since [91], and the rename is this pack's own rule rather than taste**:
# `scheduler_command` has to resolve the shell it freezes into a successor's
# command line, and it was doing it with `command -v` — the one function the
# paragraph above forbids in so many words, on the one answer that is read hours
# later in a shell that has hashed nothing. A second caller means the name is
# public, so it is renamed rather than reached into ([07]'s rule, `layering.bats`).
gate_path_where() {
  local name="${1:-}" list="${PATH:-}:" entry candidate
  if [ -n "$name" ]; then
    while [ -n "$list" ]; do
      entry="${list%%:*}"
      list="${list#*:}"
      case "$entry" in
        /*) ;;
        *) continue ;;
      esac
      candidate="${entry%/}/$name"
      [ -f "$candidate" ] && [ -x "$candidate" ] || continue
      printf '%s\n' "$candidate"
      return 0
    done
  fi
  printf -- '-\n'
  return 0
}

# `name<TAB>where<TAB>digest` per program. `gate__digest` and not a second
# spelling of it, and it is asked **only about an absolute path** — which is a
# guard and not a formality. `-` is the answer for a name no PATH directory
# answers for, and `[ -f - ]` is *true* in a working directory that holds a file
# called `-`, which a session can write in its own worktree with one redirection.
# Without the test below, every uninstalled name on the list would digest to that
# file, and the drift line would accuse a program nobody had touched while the
# successor was refused for it — [49]'s defect, reached by a different door.
#
# Two lists and one manifest ([91]): what this pack runs, then what the project's
# own four commands start with. Deduplicated on the name, because a project whose
# `TEST_CMD` is `git …` would otherwise be recorded twice and every later
# comparison would report the same move twice — one clause, two lines, one event.
# The pack's names come first so that the order of this file's own list, which
# several tests read positionally, does not move under a project's configuration.
gate__path_manifest() {
  local name where digest seen=''
  proc_lines "$(gate_path_programs)"$'\n'"$(gate_path_project_programs)"
  for name in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$name" ] || continue
    case "$seen" in
      *" $name "*) continue ;;
    esac
    seen="$seen $name "
    where="$(gate_path_where "$name")"
    digest='-'
    [ "$where" = '-' ] || digest="$(gate__digest "$where")"
    printf '%s\t%s\t%s\n' "$name" "$where" "$digest"
  done
  return 0
}

# The run's baseline, into the run's own witness directory — the one
# `gate_frontier_common` makes, before the first session of the night exists and
# under a `mktemp` name the pilot never exports ([30], [40]). One witness per run
# and not one per iteration, for the reason [41] gave the shared frontier sources
# theirs: PATH belongs to the pilot's process and not to a worktree, so an
# iteration that took its own would pin whatever a sibling's session had just
# planted.
gate_path_witness() {
  local dir="${1:-}"
  [ -n "$dir" ] && [ -d "$dir" ] || return 1
  gate__path_manifest >"$dir/path" 2>/dev/null || return 1
  return 0
}

# What moved under it, `name<TAB>was<TAB>now`. Non-zero when nothing did, which
# is every ordinary night.
#
# Nothing here updates the witness, so a program that moved is reported by this
# iteration and by every iteration after it — the same shape as `capability_drift`
# and for the same reason: there is no restore, so the difference is still true
# the next time somebody asks.
gate__path_moved() {
  local dir="${1:-}" name was_where was_digest where digest moved=1
  [ -n "$dir" ] && [ -s "$dir/path" ] || return 1
  while IFS="$(printf '\t')" read -r name was_where was_digest; do
    [ -n "$name" ] || continue
    where="$(gate_path_where "$name")"
    # Only about an absolute path, for `gate__path_manifest`'s reason — and this
    # is the half where it bites: this runs in the worktree an iteration works in,
    # which is the directory the session it is judging just wrote.
    digest='-'
    [ "$where" = '-' ] || digest="$(gate__digest "$where")"
    [ "$where" != "$was_where" ] || [ "$digest" != "$was_digest" ] || continue
    printf '%s\t%s\t%s\n' "$name" "$was_where" "$where"
    moved=0
  done <"$dir/path"
  return "$moved"
}

# One clause naming what moved, so that the iteration's sentence and the
# successor's refusal describe the same event in the same words. Four cases,
# because "moved" is four different facts and a reader has to act on them
# differently.
gate__path_clause() {
  local name="$1" was="$2" now="$3"
  if [ "$was" = "$now" ]; then
    printf 'the file this pack runs as `%s` (%s) is not the file it was when this run started\n' \
      "$name" "$now"
  elif [ "$now" = '-' ]; then
    printf 'this pack ran `%s` as %s when this run started, and that name is on no PATH directory now\n' \
      "$name" "$was"
  elif [ "$was" = '-' ]; then
    printf '`%s` was on no PATH directory when this run started and resolves to %s now\n' \
      "$name" "$now"
  else
    printf 'this pack runs `%s` as %s and ran it as %s when this run started\n' \
      "$name" "$now" "$was"
  fi
}

# The iteration's channel: `subject<TAB>outcome<TAB>message`, the shape
# `capability_drift` already uses, and a `receipt_gap` on the way past.
#
# Two documents and not one, which is [46] on [15]: the receipt is emitted on
# four routes only, so an iteration ending on a fresh retry produces none — and a
# run that *stops* there has no later iteration coming to produce one either. The
# line goes back to the caller because `run.log` belongs to the pilot and this
# runs in an iteration's shell.
#
# A gap and not a note: this is an event channel, silent when no such event was
# recorded, which is all it ever claims ([45]).
#
# The subject field carries where the name resolves *now* and not just the name,
# which is [15]'s own lesson taken rather than repeated: `run.log` is the only
# durable document on the iteration a run stops on, and a line reading
# `git path-drift` there sends a human looking for something without saying where.
gate_path_drift() {
  local dir="${1:-}" name was now clause subject
  proc_lines "$(gate__path_moved "$dir" || true)"
  for now in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$now" name was now
    [ -n "$name" ] || continue
    clause="$(gate__path_clause "$name" "$was" "$now")"
    case "$now" in
      '-') subject="$name is on no PATH directory now" ;;
      *) subject="$name is now $now" ;;
    esac
    receipt_gap "a program this pack runs by name changed while this run was in flight: $clause — nothing here judged it, no rollback undoes it, and this run had already resolved that name, so what it buys is the next fresh shell"
    printf '%s\t%s\t%s\n' "$subject" path-drift "$clause"
  done
  return 0
}

# The same measurement, read by the pilot after the last iteration has been
# drained, as the sentences a morning reader gets. Non-zero when nothing moved.
#
# Sentences and not the raw fields, unlike `gate_frontier_residue`, because the
# claim is this module's: "these programs are not the ones this run started with"
# is something only the witness can vouch for, where "so nothing is armed" is
# `scheduler_arm`'s own. One clause, two consumers, neither able to drift from
# the other.
gate_path_residue() {
  local dir="${1:-}" name was now found=1
  proc_lines "$(gate__path_moved "$dir" || true)"
  for now in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$now" name was now
    [ -n "$name" ] || continue
    gate__path_clause "$name" "$was" "$now"
    found=0
  done
  return "$found"
}

# The PATH entries no witness can cover, refused before this pack runs a single
# program by name. Two kinds, and both are "there is no honest measurement of
# this", which is the shape every preflight in this pack has ([31], [17]): a
# value that switches a control off without saying so.
#
# **Empty or relative** — `.`, `..`, `bin`, `~/bin` unexpanded, or the empty
# string a stray colon leaves behind — does not name *a* directory. It names a
# different directory in every shell this pack starts: the pilot's, the worktree
# an iteration works in ([13]), the `bash -c` of `TEST_CMD`, the job shell of a
# successor. A baseline taken in one of them says nothing about the others, so
# the witness above would report `git` unmoved while a session's own committed,
# judged, green `./git` was being executed by the next command that ran in that
# tree.
#
# **Carrying a tab or a newline** cannot travel in the witness at all: the
# manifest is tab-separated, so `/dir<TAB>x/git` reads back as a name, a location
# and a digest that are three fragments of two fields. Nothing here would be
# wrong about it in a way anybody could act on — the comparison would simply
# never match again, so the drift line would fire every iteration and no
# successor would ever be armed, on that machine, silently. This is not a session
# reaching anywhere: a session cannot change the pilot's `PATH`, and the entry is
# the operator's own. It is refused for [39]'s reason rather than for a threat —
# name it, never pretend to have addressed it.
#
# **Called before the first external command of the run, and that placement is
# the guarantee** rather than tidiness. `loop_main` calls it before it resolves
# the project root, and `loop.sh` computes `RALPH_DIR` with parameter expansion
# instead of `dirname` so that this is true of the file as a whole. A refusal
# handed down after a planted program has already run is a refusal that arrived
# after the fact.
#
# It costs a run started with a stray colon in its PATH, which is a real refusal
# and not a theoretical one — so the message names the entry and says what to do.
gate_path_preflight() {
  local list="${PATH:-}:" entry tab rc=0
  # A literal newline and not `$(printf '\n')`, which is the empty string: a
  # command substitution strips every trailing newline, and an empty needle in the
  # `case` below matches every entry there is — a refusal that refuses the machine.
  local nl='
'
  tab="$(printf '\t')"
  while [ -n "$list" ]; do
    entry="${list%%:*}"
    list="${list#*:}"
    case "$entry" in
      *"$tab"* | *"$nl"*)
        printf 'ralph: PATH carries an entry whose name holds a tab or a newline — this pack records what it resolves `git` and `claude` to in a tab-separated witness, so that entry cannot travel in it and nothing here could tell you afterwards whether the program behind it had moved. Take it out of PATH and start the run again\n' >&2
        rc=1
        continue
        ;;
    esac
    case "$entry" in
      /*) continue ;;
    esac
    printf 'ralph: PATH carries the entry "%s", which is not an absolute directory — it means a different directory in every shell this pack starts, so nothing here can witness what it will resolve `git` and `claude` to. Take it out of PATH, or spell it absolutely, and start the run again\n' \
      "$entry" >&2
    rc=1
  done
  return "$rc"
}

# The `.gitignore` files of the working tree this session moved, on one line, and
# non-zero when it moved none.
#
# Public because it has a second caller, and the second caller is the point of
# [32]: the sentence written around this list is not the same one on a path where
# a gate judged and on a path where nothing did. Here the new rules apply from the
# next iteration; there the rollback takes them away with the rest of what the
# session wrote. One lister, two claims, each owned by the site that can vouch for
# it — rather than one message with a clause nobody checks.
gate_moved_tree_rules() {
  local moved
  moved="$( { gate_frontier_moved || true; } |
    awk -F'\t' '$1 == "tree" { print $2 }' | tr '\n' ' ' | sed 's/ *$//')"
  [ -n "$moved" ] || return 1
  printf '%s\n' "$moved"
}

# The ignored paths the pinned rules did *not* hide: what a rule written during
# this iteration took out of sight. Forced into the snapshot, which is what makes
# them judged like anything else.
#
# Empty and cheap when the frontier has not moved, which is every ordinary
# iteration: the manifest costs a `git ls-files` and a handful of digests, where
# walking the ignored zone costs the whole working tree.
gate_newly_hidden() {
  local pin="${RALPH_FRONTIER_PIN:-}" listing hidden path fence
  [ -n "$pin" ] || return 0
  if gate__frontier_pin_broken; then return 1; fi
  gate_frontier_moved >/dev/null || return 0

  listing="$(proc_git ls-files --others --ignored --exclude-standard --directory 2>/dev/null)" ||
    listing=""
  [ -n "$listing" ] || return 0
  # The one git of this pack that is fed ([110]), so `proc_git_fed`, and what its
  # pipe can lose said here. `--no-index` because a program git starts on an index
  # read shares this pipe and was measured reading all of it, and git then answered
  # nothing: the witness has no index — `gate_frontier_pin` adds nothing to it —
  # so the flag changes no answer and takes that launch away. What it cannot take
  # away is a reader git starts tomorrow for another reason, and that one can only
  # lose lines: fewer paths answered as hidden by the pinned rules, more forced into
  # the snapshot below and judged.
  hidden="$( (cd "$pin/rules" 2>/dev/null &&
    printf '%s\n' "$listing" | proc_git_fed check-ignore --no-index --stdin 2>/dev/null) || true)"

  fence="
$hidden
"
  proc_lines "$listing"
  for path in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$path" ] || continue
    case "$fence" in
      *"
$path
"*) continue ;;
    esac
    printf '%s\n' "$path"
  done
  return 0
}

# The ignored paths nothing in this pack looks at, enumerated rather than
# alluded to. "The tree is back where the session found it, except for a set of
# paths nobody lists" is the half-truth [24] was opened for.
#
# Directories are collapsed, so a project's `node_modules/` is one line and not a
# hundred thousand — which is also the source of the one lie this list has told,
# see gate__ignored_walk.
gate_unguarded_ignored() {
  local listing guarded hidden file
  listing="$(proc_git ls-files --others --ignored --exclude-standard --directory 2>/dev/null)" ||
    listing=""
  guarded="$(gate_guarded_paths)"
  hidden="$(gate_newly_hidden)" || hidden=""

  proc_lines "$listing"
  for file in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$file" ] || continue
    gate__ignored_walk "$file" "$guarded" "$hidden"
  done
  return 0
}

# One entry of that listing: dropped, printed, or walked into.
#
# Three exclusions, all load-bearing. The guarded paths, because the snapshot
# takes those by force and they *are* judged. The feature's own bookkeeping,
# because [19] gitignores the run journal, the run lock and the session's prompt
# (and its stream, until [97] took the stream's name away), all written *during*
# the window being watched — without it every iteration of
# every project would report the loop's own writes (gate_is_bookkeeping, one
# definition, four readers). And what the pinned rules did not hide, because those
# are forced in too ([30]).
#
# The walk is the lie [24] left in the other direction, and it took [30] to see
# it: `--directory` folds a wholly-ignored directory into one line, so a project
# that gitignores `.scratch/` and has not committed its tracker yet — a fresh
# install, first run — was told `nothing in this gate judged 1 ignored path(s):
# .scratch/`, while [21] snapshots the tickets under it by force. Naming a path
# the pack judged is exactly the half-truth [24] refused for the guarded paths.
# So a folded directory that *holds* something judged is walked one level down
# instead of being reported whole. Everything inside a folded directory is ignored
# by construction — that is why git folded it — so its children can be globbed
# rather than asked of git again.
gate__ignored_walk() {
  local file="$1" guarded="$2" hidden="$3" child
  if gate_is_bookkeeping "$file"; then return 0; fi
  if gate_under_path "${file%/}" "$guarded"; then return 0; fi
  case "
$hidden
" in
    *"
$file
"*) return 0 ;;
  esac

  case "$file" in
    */)
      if gate__ignored_holds_judged "$file" "$guarded"; then
        for child in "$file"* "$file".*; do
          case "${child##*/}" in '.' | '..') continue ;; esac
          [ -e "$child" ] || continue
          if [ -d "$child" ]; then child="$child/"; fi
          gate__ignored_walk "$child" "$guarded" "$hidden"
        done
        return 0
      fi
      ;;
  esac
  printf '%s\n' "$file"
  return 0
}

# Whether a folded directory holds a path this pack judges after all: a guarded
# path, taken by force, or the tracker [21] snapshots by force. Strictly under it —
# a directory that *is* one of those was dropped by the filters above.
gate__ignored_holds_judged() {
  local dir="$1" path
  proc_lines "$2"$'\n'".scratch/${FEATURE:-}"
  for path in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$path" ] || continue
    case "$path" in
      "$dir"?*) return 0 ;;
    esac
  done
  return 1
}

# A zone as one line: how many paths, and the first ten of them. Non-zero when
# there is nothing to say, so a caller can ask and stay silent. Ten names and no
# more; the count says how many were left out.
#
# Public, and the noun is the caller's. There are two zones nothing in this pack
# reaches — what git hides and what the gate wrote while it judged — and each of
# them is read by two callers with different things to say about the same list:
# the gate did not judge it, the rollback could not undo it. Counting and
# truncating in four places would drift in four directions.
gate_zone_line() {
  local list="$1" noun="$2"
  [ -n "$list" ] || return 1
  printf '%s %s: %s\n' \
    "$(printf '%s\n' "$list" | awk 'END { print NR }')" "$noun" \
    "$(printf '%s\n' "$list" | head -10 | tr '\n' ' ' | sed 's/ *$//')"
}

gate_ignored_zone() {
  local left
  left="$(gate_unguarded_ignored)" || left=""
  gate_zone_line "$left" 'ignored path(s)'
}

# ── what the gate itself changed ─────────────────────────────────────────────
#
# The gate is not a passive observer of the tree it judges. `TEST_CMD` and
# `TYPECHECK_CMD` are the target project's own commands — a coverage report, an
# updated test snapshot, a compiler cache — and a review lens ([06]) will be a
# `claude`. Whatever they write lands *after* the tree was taken, so it sits in
# neither of the two trees the rollback diffs: it survives the rollback, and it is
# not ignored by git either, so the zone of [24] does not name it.
#
# Which makes it the rollback's second unenumerated exemption, and it gets the
# same answer as the first: name it every time rather than let "the tree is back
# where the session found it" pass for a complete statement. It is not a verdict
# and must not become one — a project whose suite writes an artefact on every run
# has done nothing wrong, and reddening that would refuse every project that has
# a build.
#
# Before [29] this set was not merely unnamed, it was undecidable: the scope-guard
# took its own snapshot from inside its branch, in parallel with the suite, so
# whether a given artefact was "what the gate wrote" or "what the session wrote"
# depended on which process got there first.
#
# A measurement that could not be taken is not an empty measurement ([34]). This
# hands back nothing at all in two cases that look identical on stdout and are
# opposites: nothing changed, and nothing can be said about what changed —
# a baseline the gate never got, or a snapshot the pin refused. So the difference
# lives in the *status*: zero means measured, non-zero means could not measure,
# and every caller below chooses what to do with that rather than inheriting a
# silence. The snapshot already drew that line for the tree it returns; not
# drawing it here left `gate__contain_lens_writes` — the one half of [06] that is
# a guarantee rather than a hope — passing green without having measured, one call
# away from a fail-closed that was correctly written.
gate_unjudged_changes() {
  local judged="$1" now
  [ -n "$judged" ] || return 1
  now="$(gate_tree_snapshot)" || return 1
  [ "$now" != "$judged" ] || return 0
  proc_git -c core.quotePath=false diff-tree -r --name-only "$judged" "$now" 2>/dev/null |
    gate__drop_bookkeeping
}

# ── the diff an iteration is judged on ───────────────────────────────────────

# What git said on stderr while an index was being built, as one line.
#
# Only ever called on a refusal path, so the extra process costs nothing that
# matters, and it is a helper rather than a `tr` at three call sites because the
# whole value of the line is that a human reads git's own words — `Permission
# denied`, and the name of the file — instead of a sentence this pack invented
# about a failure it did not diagnose. Empty stays sayable: a refusal with nothing
# on stderr still has to name itself.
gate__git_said() {
  local said
  said="$(printf '%s\n' "$1" |
    awk 'length { if (n++) printf " | "; printf "%s", $0 } END { if (n) print "" }')"
  if [ -n "$said" ]; then
    printf 'git said: %s\n' "$said"
  else
    printf 'git refused it without saying why\n'
  fi
}

# Whether git walked only part of the tree it was asked to add — the one failure
# in here that has no return code at all ([59]).
#
# A directory in mode 000 is not an error to `git add`: it answers `rc=0` and a
# `warning: could not open directory`, and everything under it — tracked files
# included, measured — is missing from the index without a word downstream. Read
# off the message because there is nothing else to read, under `LC_ALL=C` at every
# call site so a translated git cannot make this quietly stop matching. The
# ignored zone does not reach here: git does not open a directory it is excluding,
# so a project's unreadable `node_modules` costs nothing (measured).
gate__walk_incomplete() {
  case "$1" in
    *'could not open directory'*) return 0 ;;
  esac
  return 1
}

# Everything in the working tree right now, as a git tree object: tracked or
# not, committed or not, the guarded paths included whether the project ignores
# them or not. Built in a throwaway index, so the real one is untouched.
#
# The commit at HEAD would be the obvious baseline and it is the wrong one. A
# green iteration is not committed by anything today, so its files are still
# lying in the tree when the next session starts: judged against HEAD, the
# second iteration of a run inherits the first one's work as its own overflow —
# and, worse, gets it classified as drift into the ticket that produced it. The
# same goes for a run started on a tree that was already dirty. A tree object
# says what was there when this session began, which is the actual question.
#
# Given paths, only those are snapshotted, and they are taken by force —
# ignore rules included. A caller that names a path is watching it deliberately,
# and a target project that gitignores `.scratch/` must not thereby switch the
# tracker's own guard off.
#
# Without paths, the whole tree, and there the project's ignore rules are obeyed
# with two named exceptions. `git add -A --force` on everything is not the fix and
# never will be: a project's build output would land in the tree the scope-guard
# judges and the rollback acts on, so every iteration would look like an overflow
# and every rollback would delete a cache the run has no business touching. So
# the guarded paths are forced on top of an ordinary `git add -A` — a named list,
# which only sees what somebody thought to name — and so is whatever a rule
# written *during this iteration* took out of sight, which is the asymmetric half
# ([30]): the rules obeyed here are the ones the session was handed, so a session
# cannot widen the blind spot it is judged through. What is left is enumerated
# instead of judged: see gate_unguarded_ignored.
#
# ── a refusal git handed back and this function used to swallow ([59]) ────────
#
# Every failure of `git add` in here refuses the whole snapshot, by **return
# code**, and until [59] not one of them did. The comment in the pathspec branch
# said the refusal rested on `set -e`; it never was in flight. All eleven callers
# take the tree through `x="$(gate_tree_snapshot …)" || x=""`, and a command
# substitution whose status is consumed by `||` **suspends errexit for the whole
# dynamic extent** of what it runs — measured, not deduced: a `false` in the
# middle of this function does not take it down. So the function ran to the end,
# `git write-tree` handed back the empty tree or an amputated one, `[ -n "$tree" ]`
# found it non-empty, and the caller got `rc=0` and a tree where it believed it was
# getting a refusal. What that produced in a real run is the whole of [59]: an
# unreadable file made `git add -A` fail **whole**, so the judged tree held only
# the forced `GUARDED_PATHS` and the rest of the repository looked deleted by the
# session — three `scope=red` iterations accusing a session of writing a file it
# had only chmodded, the retry budget burnt, `failed-impl`, and not one line naming
# the cause; and under a wide enough write-surface the same amputation came out
# `resolved` with `HEAD` where it started, which is the false *delivered* of [35]
# through a door [35] does not cover.
#
# So the refusal travels the way [53] wrote the rule down — *a refusal handed back
# through a command substitution goes by the return code, not by a variable* — and
# not by asking eleven callers to change a form that is correct. That is the
# decision this ticket had to take explicitly, against the other one available:
# hand the tree back and say what is missing. It was refused for the reason the
# whole of this document keeps refusing it — the consumers of this value are
# guards, and a guard handed a tree with a hole in it does not know it is holding
# one. There is no caller here that could act on "here is a tree, minus something".
#
# **The price is written because it is real**: a project carrying one unreadable
# path in its non-ignored tree gets *every* snapshot refused, so every iteration is
# red at the scope-guard, rolls back nothing, and burns its retries down to
# `failed-impl` — with the cause named on every line, which is the whole of the
# difference. The frontier stalls loudly instead of a session being convicted of a
# deletion it did not make. The ignored zone is out of reach either way and stays
# there (measured: an unreadable file under a gitignored directory costs `git add`
# nothing at all, and one under a *forced* guarded path costs the snapshot — which
# is the right way round, the forcing being what somebody named on purpose).
#
# **What is refused and what is not, in one line for both branches: refuse what
# git could not read, never what is simply not there.** `128`, the code git
# spells for a pathspec that matched nothing, is swallowed in both — a project is
# free to name a guarded path it does not have yet, and a tracker a session has
# just deleted really does hold nothing, which is the answer `failures_protect_
# tracker` needs in order to put it back ([21]). What stops being swallowed is
# `1`, which `--ignore-errors` is here to obtain: with it, a file git cannot read
# is `1` and the index keeps everything else, so the two cases that were both
# `128` and indistinguishable are now told apart *by a code and not by a message*.
# This ticket got that boundary wrong first — refusing every non-zero in the
# pathspec branch, which took out "a session that deletes the whole tracker gets
# it back" — and the suite is what said so. A fatal that is neither `1` nor a
# matched-nothing `128` — a held index lock, say — is still swallowed, and saying
# so is the point: separating it would cost a dependency on git's wording to gain
# a case nobody has measured.
#
# **The one failure git does not give a code for, and it is guarded by a message**
# ([59]'s fifth criterion). A *directory* in mode 000 is not an error at all:
# `git add -A` answers `rc=0` with `warning: could not open directory 'x/':
# Permission denied`, and every path under it — tracked ones included, measured —
# is silently absent from the tree. A fix built on the return code cannot see it.
# So this one is read off stderr, with `LC_ALL=C` pinning the wording against a
# translated git, and the price is that a git which rewords that warning loses this
# half in silence while the return-code half is untouched. The alternative was to
# name it in a document and let a run keep judging an amputated tree; between a
# guard that depends on a string and no guard at all, this pack takes the string.
gate_tree_snapshot() {
  local index tree path hidden diag rc
  index="$(mktemp "${TMPDIR:-/tmp}/ralph-index.XXXXXX")" || return 1
  rm -f "$index"
  if [ "$#" -gt 0 ]; then
    # `:(literal)` here too, for the reason the branch below carries at length: a
    # pathspec is a pattern, so a feature directory really named `sprint[1]` would
    # be forced as `sprint1` — and the caller of this branch is the tracker's own
    # guard ([21]). Left open by [33], which had no caller here to decide for;
    # closed by [34], which had to enumerate every caller anyway.
    #
    # The same rule as the branch below, and [59] had to correct its own first
    # answer to arrive at it: **refuse what git could not read, never what is
    # simply not there.** The comment that stood here until [59] said the opposite
    # — that a pathspec matching nothing means the caller cannot be given what it
    # asked to watch — and that reading is wrong on the one caller this branch has.
    # `tracker_local_snapshot` takes this snapshot twice around a session, and a
    # session that `rm -rf`s the tracker leaves the second one with nothing to
    # match: the empty tree is then the **true** answer, the `before` tree is not
    # empty, and the difference is what makes `failures_protect_tracker` rebuild
    # the whole directory ([21]). Refusing there restores nothing, which is how the
    # first cut of this ticket broke `a session that deletes the whole tracker gets
    # it back` — the guarantee it was written to protect, taken out by the guard.
    #
    # The direction the old comment feared is real and it is the *other* one: a
    # `before` that came back empty while tickets were there would read every later
    # write as a creation and leave the session's edits alone. That can only happen
    # if git could not read them, which is exactly what refuses here — measured in
    # [59]: one unreadable ticket file made this branch answer the empty tree with
    # `rc=0`, so `diff-tree` marked **every** ticket `D`, the guard restored them
    # all and refused the green while accusing a session that had written nothing
    # in there — the outage of [49] reached from the other end.
    #
    # `:(literal)` here too, for the reason the branch below carries at length.
    for path in "$@"; do
      rc=0
      diag="$(LC_ALL=C GIT_INDEX_FILE="$index" proc_git add -A --force --ignore-errors -- ":(literal)$path" 2>&1 >/dev/null)" || rc=$?
      # `1` is a path git could not read; `128` is a pathspec that matched nothing,
      # which is a fact about the repository and not a failure to measure it.
      if [ "$rc" = 1 ] || gate__walk_incomplete "$diag"; then
        rm -f "$index"
        # On stderr for the reason the branch below carries: the tree is this
        # function's stdout, so a diagnosis printed there would be captured into
        # the caller's variable and thrown away with the failed status.
        gate__gap "cannot snapshot $path — $(gate__git_said "$diag"), so there is no tree of that path to hand back: what came back would be short of whatever git could not read, and a guard cannot tell that from a path the session deleted" >&2
        return 1
      fi
    done
  else
    # Asked before anything is added, and a broken pin refuses the whole snapshot:
    # a caller that gets a tree back believes it was built through the rules of the
    # spawn, and a guard that cannot see must not pass.
    if ! hidden="$(gate_newly_hidden)"; then
      rm -f "$index"
      # On stderr, and that is not a detail: every caller of this takes the tree
      # through a command substitution, so a diagnosis on stdout would be captured
      # into the variable and thrown away with the failed status — leaving the
      # refusal downstream with no cause. Probed by destroying a pin mid-session.
      # Both clauses, the run's and the iteration's own, because either can be
      # the one that stopped the night and the reader is owed its name ([100]).
      gate__log "the pinned ignore rules cannot be read, or are not the ones this iteration was handed — refusing to snapshot a tree whose visibility nothing vouches for$(gate__witness_clause "${RALPH_FRONTIER_COMMON:-}")$(gate__frontier_pin_clause)" >&2
      return 1
    fi
    # `--ignore-errors` so that this answers `1` with everything readable in the
    # index rather than `128` with an empty one: the status is refused either way,
    # and what it buys is a diagnosis naming *every* path git could not read
    # instead of only the first. Refused whole, and that is the point of [59] —
    # before it, this failure left the index empty, `write-tree` handed back the
    # empty tree, and the judged tree held nothing but the forced paths below.
    rc=0
    diag="$(LC_ALL=C GIT_INDEX_FILE="$index" proc_git add -A --ignore-errors 2>&1 >/dev/null)" || rc=$?
    if [ "$rc" != 0 ] || gate__walk_incomplete "$diag"; then
      rm -f "$index"
      gate__gap "cannot snapshot the working tree — $(gate__git_said "$diag"), so there is no tree to hand back: the one this would have built is short of whatever git could not read, and every guard handed it would read the hole as paths the session deleted" >&2
      return 1
    fi
    # One `git add` per path rather than one for all of them: a pathspec that
    # matches nothing makes git refuse the whole call, and a project is free
    # to name a path it does not have yet. A refused pathspec leaves the snapshot
    # exactly as the plain `git add -A` left it, which is the status quo.
    #
    # One path per line rather than `for path in $list`, and the tolerance below
    # is why it matters ([33]): word splitting turned a path carrying a space
    # into two pathspecs matching nothing, and the tolerance written for a path a
    # project has not created yet swallowed exactly that. Both producers already
    # print one path per line, and the listing that decides what was *not* forced
    # compares whole lines — so the two halves now cut the list the same way, and
    # cannot disagree about which paths this loop took.
    #
    # `:(literal)` for the same reason one step further in: a git pathspec is a
    # pattern too, so a directory really named `zone[1]` would be taken as a
    # character class and the forcing would land on `zone1`. The listing that
    # names what was not forced reads these paths literally (gate_under_path),
    # and the two halves have to mean the same thing by a guarded path.
    proc_lines "$(gate_guarded_paths)"$'\n'"$hidden"
    for path in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
      [ -n "$path" ] || continue
      rc=0
      diag="$(LC_ALL=C GIT_INDEX_FILE="$index" proc_git add -A --force --ignore-errors -- ":(literal)$path" 2>&1 >/dev/null)" || rc=$?
      # `1` is a path git could not read, `128` is a pathspec that matched
      # nothing — the tolerated case this loop was written for, and the only
      # thing the `|| true` here ever meant to swallow. They were both `128`
      # until `--ignore-errors`, which is why one silently bought the other.
      if [ "$rc" = 1 ] || gate__walk_incomplete "$diag"; then
        rm -f "$index"
        gate__gap "cannot snapshot the guarded path $path — $(gate__git_said "$diag"), so there is no tree to hand back: a guarded path is one somebody named on purpose, and one that drops out of the tree in silence is the blind spot the forcing exists to close" >&2
        return 1
      fi
    done
  fi
  tree="$(GIT_INDEX_FILE="$index" proc_git write-tree 2>/dev/null)" || tree=""
  rm -f "$index"
  [ -n "$tree" ] || return 1
  printf '%s\n' "$tree"
}

# What this session changed, and only this session. The second argument is the
# post-session tree when the caller already has one — the failure policy and the
# durable commit both act on the very tree the scope-guard judged, rather than
# re-reading a tree the test suite may have touched since.
#
# A baseline that is missing is never read as "nothing changed": a guard that
# cannot see must not pass.
#
# Public, and named so: the failure policy commits through it and the review
# lenses will read the diff through it. It was `gate__changed_files` until the
# second caller appeared, which made a private name a lie.
#
# `core.quotePath=false` on this producer and on every other one in the pack
# ([39]): git escapes any byte outside pure ASCII by default, so a name a French
# project really writes came back as a string none of the four consumers of this
# list could address — see gate_unaddressable for what that cost and for what is
# deliberately left quoted.
gate_changed_files() {
  local base="$1" now="${2:-}"
  [ -n "$now" ] || now="$(gate_tree_snapshot)" || now=""
  [ -n "$base" ] && [ -n "$now" ] || return 1
  proc_git -c core.quotePath=false diff-tree -r --name-only "$base" "$now" 2>/dev/null |
    gate__drop_bookkeeping
}

# Whether this iteration delivered anything at all: true when the gate can see
# that not one file changed between the tree the session was handed and the tree
# it is about to judge.
#
# The deterministic question none of the three objective branches asks ([35]).
# `tests` and `typecheck` are the project's own commands and answer about the
# tree, not about the change; the scope-guard judges an *overflow*, so an empty
# diff satisfies it by construction — there is nothing sticking out. Until [35]
# the only thing asking it was `lenses_review`, once per lens, as a side effect of
# a judge refusing to judge nothing: a deterministic guarantee filed inside the
# subjective tier, which went out with the tier whenever `LENSES` was empty or no
# lens was triggered. A session that answered without writing a line then took its
# ticket off the frontier for good, `Failures:` dropped with the claim ([26]) and
# nothing anywhere remembering that nobody had done anything.
#
# Asked on the very list `failures_make_durable` commits — `base` against the
# judged tree — and that is the whole of the placement. "Did the session write
# something" and "is what this gate approved non-empty" are one question asked at
# two ends of the chain, and only the second also catches an iteration whose work
# was already in its own baseline. One computation, one meaning.
#
# Fifth reader of a value with two empty answers, and it says which one it is
# ([34]): `gate_changed_files` hands back nothing both when nothing changed and
# when it could not look, and only the first is "nothing was delivered". On the
# second this refuses to conclude — and it does not go red on its own either,
# because the branch that already reds on exactly that is the scope-guard, which
# is handed the same unreadable tree and says so in words a human can act on. A
# "nothing to deliver" computed on a tree nobody could read would be this ticket's
# own false delivered, obtained through the door next to it.
#
# It is written the way `gate__scope_guard` writes its own refusal, and for both
# of its reasons: an empty `now` is refused rather than recomputed, because
# `gate_changed_files` takes a snapshot of its own when it is not given one and
# that would answer about a different tree from the one every branch is judged on
# ([29]).
gate__nothing_delivered() {
  local base="$1" now="$2" changed
  if [ -z "$now" ] || ! changed="$(gate_changed_files "$base" "$now")"; then
    return 1
  fi
  [ -z "$changed" ]
}

# Put every path back to the state a tree object records, and print the ones that
# were put back, one per line.
#
# Two callers, and they are the reason this is here rather than in either of them.
# The rollback of a failed iteration ([07]) restores the tree the session was
# handed; the containment of what a review lens wrote ([06]) restores the tree the
# lens was handed. Same twelve lines, and a second copy of them would drift from
# this one — the pack has already paid for that once, on a bare `wait` written
# twice ([25]). One of the two callers restores a repository a human may have work
# in, so the drift would not be cosmetic.
#
# What it does *not* do is the caller's business: this moves no ref, unstages
# nothing, and says nothing about what it could not reach. The rollback needs all
# three and the lens containment needs none of them.
#
# Every admission in here goes to **stderr**, and that is not a detail — it is the
# same trap `gate_tree_snapshot` names one screen up ([30], found again here by
# [39]). The list of paths this put back *is* the return value, taken by both
# callers through a command substitution, so a `could not restore` printed on
# stdout does not merely scroll past: it lands in the list as though it were a path
# that had been put back, gets counted in `rolled back N path(s)`, is handed to the
# unstaging as a pathspec, and nets itself out of the "could not undo" line. A
# failure reported into the channel that reports successes is a failure reported as
# a success.
#
# The loop's own bookkeeping is skipped here rather than by each caller, and that
# is load-bearing in both directions: the tracker is the only authority on state
# this system has, and the run journal is being appended to inside the very
# window a lens runs in.
gate_restore_tree() {
  local base="$1" now="${2:-}" idx status path
  [ -n "$base" ] || return 1
  [ -n "$now" ] || now="$(gate_tree_snapshot)" || now=""
  [ -n "$now" ] || return 1

  idx="$(mktemp "${TMPDIR:-/tmp}/ralph-restore.XXXXXX")" || return 1
  rm -f "$idx"
  if ! GIT_INDEX_FILE="$idx" proc_git read-tree "$base" 2>/dev/null; then
    rm -f "$idx"
    return 1
  fi

  proc_lines "$(proc_git -c core.quotePath=false diff-tree -r --name-status "$base" "$now" 2>/dev/null)"
  for path in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$path" status path
    [ -n "$path" ] || continue
    if gate_is_bookkeeping "$path"; then continue; fi
    # A name nothing here can address ([39]). Said rather than acted on, and that
    # is the whole of the entry: `rm -f` on the quoted string removes nothing and
    # reports success, `checkout-index` answers `is not in the cache`, and the
    # line at the bottom of this loop then printed the path as one this restore
    # put back. An intention rendered for a result is exactly what [30] paid for
    # on `core.excludesFile`, one mechanism over.
    if gate_unaddressable "$path"; then
      gate__gap "could not put back $path — git prints this name quoted and nothing here can address it" >&2
      continue
    fi
    case "$status" in
      A)
        rm -f "$path"
        # Stops at the first directory that is not empty, so a directory the
        # session did not create survives.
        rmdir -p "$(dirname "$path")" 2>/dev/null || true
        # Checked rather than assumed, for the same reason as the branch below,
        # which has a status to look at: `rm -f` reports success for a path it did
        # not remove — a permission on the directory, a name that is not the name
        # git meant — and this loop's business is to print what it really put back.
        if [ -e "$path" ] || [ -L "$path" ]; then
          gate__gap "could not remove $path" >&2
          continue
        fi
        ;;
      *)
        # No `:(literal)` here, unlike everywhere else a path is handed to git:
        # `checkout-index` takes file names and not pathspecs, and answers
        # `:(literal)docs/x.md is not in the cache` to the magic (probed).
        if ! GIT_INDEX_FILE="$idx" proc_git checkout-index -f -- "$path" 2>/dev/null; then
          gate__gap "could not restore $path" >&2
          continue
        fi
        ;;
    esac
    printf '%s\n' "$path"
  done

  rm -f "$idx"
  return 0
}

# The loop's own writes are not the session's doing: claiming a ticket rewrites
# it, and the journal, the run lock and a session's prompt all live in the
# feature directory. Paths are repo-root relative, which is the project root —
# a pack installed below the repo root is out of scope for now.
#
# One definition, two readers: the scope-guard filters a list, the rollback asks
# path by path. A second copy of the rule would drift from this one and let the
# rollback rewrite the tracker — the only authority on state this system has.
gate_is_bookkeeping() {
  case "$1" in
    ".scratch/${FEATURE}/"*) return 0 ;;
  esac
  return 1
}

gate__drop_bookkeeping() {
  local file
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    if gate_is_bookkeeping "$file"; then continue; fi
    printf '%s\n' "$file"
  done
  return 0
}

# ── the scope-guard ──────────────────────────────────────────────────────────

# The field of a ticket the scope-guard judges against, named once ([88]). The
# rule the prompt hands a session says this name, and the reader below is the
# check that keeps it: a project that renamed the field would otherwise go on
# asking sessions for a field nothing reads.
GATE_SURFACE_FIELD='Write-surface'

# The declared write-surface as a plain list of globs, one per line. Backticks
# and commas are how a ticket writes it for a human; neither means anything here.
# This is one of the two places an authored whitespace list is converted into the
# shape every list travels in — see "how a list of paths travels".
#
# **Non-zero when the tracker would not say, and an empty surface is never that**
# ([82]). A ticket that declares no `Write-surface:` and a tracker that could not
# be read both used to arrive here as the empty string, and every reader of this
# list reads the empty string as "nothing is in scope" — which is the fail-safe
# for the first and a fabrication for the second. Measured under a remote tracker
# this pack refuses to list (Q1b of the 10/09 pass): `src/alpha.txt`, the one path
# its ticket declares, came back **outside its own write-surface**. The precedent
# is `gate__surface_owner` twenty lines down, which has answered `2` for the same
# shape since [18].
#
# The field is taken into a variable rather than piped straight into `tr`, which
# is the whole of why the refusal used to be unreadable: a pipeline's status is
# its last command's, so `tracker_field ... | tr` is always `tr`'s `0`.
#
#   0  the surface, which may legitimately be empty — a ticket that declares
#      nothing, and an id this tracker does not hold, are both that answer
#   2  the tracker would not say, and there is no surface to judge anything
#      against — the callers below escalate rather than measure
#
# **Within a run that pinned its tracker, the surface is the pinned one, and the
# file is not read at all** ([117]). Measured at the triage of [115]
# (`sondes/triage-115/q1`): a process the session left behind waited for this
# iteration's gate to exist — after the restore of [21] — and rewrote its own
# ticket's surface to `*`; the read that stood here took it a few milliseconds
# later, and the rogue file was folded, `scope=green`, twice out of two. The pin
# holds the surface as the run took it or created the ticket, and no reading back
# ever replaces it (`tracker__pin_merge`). Every reader of this function is a
# decision — the scope-guard and its owner walk, the disjunction of [13], a lens's
# trigger, the children of a re-slice — so all of them read the pin through it.
#
# An id the pin does not carry declares nothing this run judges by, and that is
# the first answer and not the third: it is a ticket a session gave itself, which
# the quarantine is about to send to a human, and a write into what it declares
# is a write into no ticket's surface. The drain pins nothing of this kind and
# reads the field, as it always did.
gate_write_surface() {
  local declared rc=0
  if tracker_pin_posed; then
    declared="$(tracker_pin_field "$1" "$GATE_SURFACE_FIELD")" || declared=''
  else
    declared="$(tracker_field "$1" "$GATE_SURFACE_FIELD" 2>/dev/null)" || rc=$?
    case "$rc" in
      0 | 1) ;;
      *) return 2 ;;
    esac
  fi
  gate_authored_list "$(printf '%s' "$declared" | tr -d '`,')"
}

# ── the rule handed to a session, next to the check that keeps it ────────────
#
# [17]'s shape, generalised by [88]: the sentence a session is asked to follow
# and the control that keeps it live in one file, so the prompt cannot go on
# promising a guarantee the day the control moves. It says where the perimeter
# comes from, and the reader above is what makes that true.
#
# **And the answer here is that this module holds no list of its own**, which is
# a result rather than a silence ([88]). The perimeter the scope-guard judges
# against is one field of the ticket the prompt already carries, so what this
# sentence owes a session is where that perimeter comes from and never a second
# copy of it. The two zones this module *does* hold a list of belong to somebody
# else's sentence: `gate_is_bookkeeping` is the loop's own working area, which
# the tracker's rule names because the tracker is what lives in it, and
# `gate_sealed_paths` is deposited in the project's own `CLAUDE.md` by the
# installer ([86]) — retyping it into every prompt would be the third rewriting
# of a list that already has one writer.
gate_session_rule() {
  printf '%s\n' \
    '- Stay inside the ticket'"'"'s declared write-surface: its `'"$GATE_SURFACE_FIELD"':`' \
    '  field, which is the one the scope-guard reads to judge this session. There is' \
    '  no second list on this side — what is in scope is what that ticket says, and' \
    '  what this session writes outside it is rolled back.'
}

# Whether a path is covered by a surface. A pattern also covers what is under
# it, so a ticket can declare a directory instead of enumerating its files.
#
# The surface is read one line per pattern rather than `for pattern in $2`, and
# that is not style ([33]). Word splitting cut a pattern carrying a space into
# two patterns matching nothing — a sealed `my dir/ralph.config.sh` was sealed by
# nothing, a guarded `my vendor/` guarded nothing — and the same expansion also
# globbed the *list* against the working tree, so a pattern like `a[0].txt` was
# replaced by whatever happened to exist. What is deliberately still a glob is
# the pattern in `case`, where an expansion is not word-split.
gate_in_surface() {
  local file="$1" pattern
  proc_lines "$2"
  for pattern in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    pattern="${pattern%/}"
    [ -n "$pattern" ] || continue
    case "$file" in
      $pattern | $pattern/*) return 0 ;;
    esac
  done
  return 1
}

# Which other ticket declared this path. An overflow into another ticket's
# surface is a scoping conflict rather than a stray write: two tickets were
# drawn over one file, and retrying would only break the disjunction the
# parallel scheduler relies on. The failure policy tells them apart.
#
# The ids are read one per line for the reason the surface is ([33], then [37] for
# this namespace): `for id in $(tracker_ids)` cut a ticket named `99-my ticket`
# into two ids that resolve to nothing, so nobody owned its declared surface and
# an overflow into it came back classified as a stray write — retryable, when the
# whole point of this function is to say it is not (probed, s2c).
# **Three answers and not two, since [18]**: this ticket, nobody, or *the tracker
# would not say*. The list used to be read straight out of a heredoc command
# substitution, which turns every refusal into an empty list — and an empty list
# here reads as "no other ticket declared this path", which is the answer that
# makes a scope overflow retryable. A backend that does not implement `ids` gets
# `3` from the dispatcher and a sentence on stderr; every drift against a
# contract then came back classified `internal` and was retried, for ever, on a
# tracker nobody could enumerate. Detected rather than suffered: `2` here, and the
# caller says so and escalates.
gate__surface_owner() {
  local file="$1" self="$2" id ids theirs
  ids="$(tracker_ids)" || return 2
  proc_lines "$ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$id" ] || continue
    [ "$id" != "$self" ] || continue
    # The same three answers one ticket down ([82]). The list was readable and
    # this one ticket's surface was not, which is the same "the tracker would not
    # say" the line above answers `2` for: reading it as "not this one" walks the
    # rest of the tracker and comes back "nobody owns it", the one answer that
    # makes a drift against a contract retryable.
    theirs="$(gate_write_surface "$id")" || return 2
    if gate_in_surface "$file" "$theirs"; then
      printf '%s\n' "$id"
      return 0
    fi
  done
  return 1
}

# Runs as a gate branch: findings on stdout, the classification in a sidecar file
# because a branch runs in its own process and cannot set a variable here.
#
# Both trees are given, and neither is read from the tree on disk. This function
# used to snapshot the working tree itself, from inside its own branch — which is
# to say while the test suite and the type check were already writing to it. The
# same session on the same ticket then got `scope=green` or `scope=red` depending
# on which process wrote first, and on one path that draw was final: an artefact
# landing in another ticket's write-surface is classified `contract`, deliberately
# not retryable, so the ticket went to the human sink without spending a retry for
# something no session had done. A control that freezes its input while other
# processes are still writing does not return a verdict, it returns a draw ([29]).
#
# An empty tree is refused rather than recomputed, and that matters more than it
# looks: `gate_changed_files` takes its own snapshot when it is not given one, so
# falling through to it would quietly restore the very race this argument exists
# to close. A guard that cannot see must not pass.
#
# A ticket with no declared write-surface is the fail-safe case: an unknown
# surface can never be assumed to contain anything.
gate__scope_guard() {
  local ticket="$1" base="$2" now="$3"
  local surface changed file owner ownerrc=0 class='' rc=0

  if [ -z "$now" ] || ! changed="$(gate_changed_files "$base" "$now")"; then
    printf 'the scope-guard could not read the working tree — refusing to pass it\n'
    # And the frontier all the same, which this output is the only carrier of
    # ([109]). A snapshot refused over a destroyed pin is the night that stops, and
    # since the frontier is put back on that path its own trace goes with it — the
    # zone line of [24] named the path behind the rule only while the rule was in
    # place. Silent here, the stopped night said that a witness was gone and
    # nothing about what the session had moved, the same half-truth the
    # nothing-delivered path in `gate_run` prints these findings to avoid.
    if [ -n "${RALPH_GATE_FRONTIER:-}" ]; then
      printf '%s\n' "$RALPH_GATE_FRONTIER"
    fi
    return 1
  fi

  # The frontier of what any of this can see, moved by the session itself, and
  # asked outside the loop over changed files because the sources that carry it are
  # not tree paths at all — `.git/info/exclude` is in no tree, which is precisely
  # why nothing here saw it before [30]. Reported like the seal and for the same
  # reason: it is the harness's own visibility, so no write-surface may cover it,
  # and it is retryable because a fresh session starts from rules the gate has
  # already put back.
  if [ -n "${RALPH_GATE_FRONTIER:-}" ]; then
    printf '%s\n' "$RALPH_GATE_FRONTIER"
    class=internal
    rc=1
  fi

  # A refusal is a verdict and not a perimeter ([82]). An empty surface is a
  # legitimate state — an unknown surface can never be assumed to contain
  # anything — but a surface that is empty *because nobody could read it* is not
  # that state: judging the tree against it reports every file this session
  # touched as outside a write-surface the ticket may well declare, and does it
  # under the retryable class. `contract` for the reason the `ownerrc` branch
  # below uses it: a tracker that will not answer is not something a fresh session
  # fixes, and spending the ticket's retry budget on a misconfigured backend is
  # exactly what [18] stopped doing one function down.
  if ! surface="$(gate_write_surface "$ticket")"; then
    printf 'the tracker would not say what write-surface %s declares, so nothing here can tell a write inside it from a write outside it — and an unreadable surface is not an empty one\n' "$ticket"
    gate_note class contract || true
    return 1
  fi

  proc_lines "$changed"
  for file in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$file" ] || continue
    # Asked before anything compares this string to a list ([39]). A quoted name
    # matches no pattern a human wrote and no path this pack carries, so every
    # answer below would be an answer about a different string — and the two the
    # ticket could get are both wrong in the same direction: a declared surface of
    # `*` matches it like anything else, and the durable commit then drops the file
    # in silence because `git add` refuses the same string this loop just approved.
    # Red whatever the surface says, and retryable: what a fresh session has to do
    # about it is rename the file, which is work a session can do.
    if gate_unaddressable "$file"; then
      rc=1
      if [ -z "$class" ]; then class=internal; fi
      printf 'wrote %s, a name this gate cannot address — git prints it quoted because it carries a character it cannot show as itself, and nothing here can commit it, roll it back or read it. No write-surface may cover it: rename the file\n' "$file"
      continue
    fi
    # Asked before the surface is consulted, and that ordering is the whole of
    # the guarantee: a ticket that declared the harness's own configuration would
    # otherwise buy a session the right to configure the sessions after it. Red,
    # and retryable — a fresh session starts from a tree the rollback has already
    # cleaned, so there is nothing here a retry cannot settle.
    if gate_is_sealed "$file"; then
      rc=1
      if [ -z "$class" ]; then class=internal; fi
      printf 'wrote %s, which configures the harness itself — no write-surface may cover it\n' "$file"
      continue
    fi
    if gate_in_surface "$file" "$surface"; then
      continue
    fi
    rc=1
    ownerrc=0
    owner="$(gate__surface_owner "$file" "$ticket")" || ownerrc=$?
    if [ "$ownerrc" = 2 ]; then
      # A classification this guard cannot make, escalated rather than guessed
      # ([18]). `contract` is deliberately the not-retryable class: a tracker that
      # will not list its tickets is not something a fresh session fixes, and
      # calling it a stray write would spend the ticket's whole retry budget on a
      # backend that is misconfigured or does not implement `ids` at all.
      class=contract
      printf 'wrote %s, and nothing here can say whose write-surface it is: the tracker would not list its tickets, so a write into another ticket'"'"'s surface and a write into no surface at all cannot be told apart\n' "$file"
    elif [ -n "$owner" ]; then
      class=contract
      printf 'wrote %s, inside the write-surface of %s (drift)\n' "$file" "$owner"
    else
      if [ -z "$class" ]; then class=internal; fi
      printf 'wrote %s, outside the declared write-surface\n' "$file"
    fi
  done

  # The kind of overflow, to the shell that forked this branch, and no longer a
  # file in the gate's directory ([94]). What it decides is the retry budget:
  # `contract` is the class `failures_classify` does not retry, so a process able
  # to write it turned three attempts at a ticket into one escalation — and one
  # able to erase it turned an escalation into three attempts. Never fatal here: a
  # class that does not arrive leaves the failure retryable, which costs retries
  # and cannot buy a green.
  if [ -n "$class" ]; then
    gate_note class "$class" || true
  fi
  return "$rc"
}

# ── a branch's second answer ([94]) ──────────────────────────────────────────

# A branch answers with its exit status and nothing else ([92]). Three of them
# have something more to say than a colour, and until this ticket each of those
# crossed on a file in `$dir`: the scope-guard's kind of overflow, the language
# gate's coverage line, and the refusal posture of a review lens whose session the
# API never let start. Written inside the branch, read back out here once the
# branch was gone — and `$dir` is a `mktemp` under `$TMPDIR`, in a directory any
# process on the machine enumerates.
#
# [92] took the *verdicts* out of that directory and stopped there, which was the
# switch closed and the source left standing. What the 23/09 pass then measured at
# `MAX_PARALLEL=1`, the shipped value, with nothing more hostile than a `nohup`
# the session left behind — or than the project's own test command, which needs no
# hostility at all ([95]):
#
#   - `contract` written into `$dir/scope.class` on a red suite: one attempt
#     instead of three, `Failures:` left empty, the ticket escalated to the human
#     sink as a decision, the run exiting 0, and two neighbouring lines of the
#     journal contradicting each other — `scope=green`, then `scope overflow …
#     contract`;
#   - a lens's stream rewritten to carry a blocked `rate_limit_event` and no
#     verdict, on a **green** iteration: `budget-pause`, the work rolled back, the
#     ticket never billed, and the pilot pausing and then stopping the night on a
#     subscription it believes is empty. No line of the run names anything unusual.
#
# So the second answer travels the way the first one does: on something no process
# outside this shell's own descendance can reach. Not a file with a better name —
# a name is not a guard ([81]), and same-user permissions are not one either — but
# a file with **no** name. `gate__notes_open` makes one in `$dir`, opens it twice
# (once to write, once to read from offset zero) and unlinks it before a byte is
# written. From then on the only handles on that inode are the two descriptors
# this shell holds: a branch is a subshell, so it inherits them, and `gate_noted`
# reads them back out here, in the shell that forked it. "From then on" is the
# whole claim, and until [103] it was taken for more: between the `mktemp` and the
# unlink the file has a name, and a process that polls `$TMPDIR` without sleeping
# opens it in that instant every time. The channel is served now only once the
# unlink is done and `lsof` shows nothing but this shell holding it
# (`proc_channel_open`); otherwise the gate refuses to run, and says who held it.
#
# Two ends and not one, because a descriptor cannot be rewound and `/dev/fd/N` is
# a `dup` on darwin — it shares the offset of whatever it was duplicated from.
# That is the measurement [80] made when it refused a descriptor for the loop's
# write register, and the reason the same shape is not refused here: that register
# is re-read from the start at every window, where a fan's notes are written once
# and read once. The read end keeps an offset of its own, so the two fans of one
# gate read in turn and what the first said is still in hand for the second.
#
# What is left is the one thing a descriptor does that a variable does not: it
# survives an `exec`. The two branches that run a command line the *project* wrote
# and the one that spawns a `claude` would otherwise hand the write end to exactly
# the population this channel exists to keep out, and to everything those leave
# behind. That is closed where those programs are exec'd and not here —
# `proc_group_fork` and `session_spawn` both go through `proc_exec_bare`, which
# leaves the program nothing above stderr — and this module knowing its own numbers
# was the defect rather than the guarantee ([101]): the shut that stood here closed
# them by a redirection on a function call, bash kept a copy of each, and
# `TEST_CMD` held both write ends, on 12 and 14, while the suite asked it about 9
# and 8.
# It is asked of the run now, and of every descriptor: a `TEST_CMD` and a lens
# session both try to write a note on each number they could hold, and neither
# may find one that takes it.
#
# What [94] did not move was the output of a branch, `$dir/<branch>.out`, read
# back by its path once the branch was gone. It moved with [116]: each branch
# answers on a channel of this same shape, its own (`gate__fan_open`).
#
# The numbers are literals because bash 3.2 has no `{var}>`: an `exec` wants a
# digit. They are spent through `eval` in the two places that open and close them
# and nowhere else. 3 and 7 are not among them, and that is not luck — a session's
# stream is opened on them, one tier down and inside these very branches ([97]).
# Nor are the branches' own channels, two numbers each counted down from 254
# (`GATE_FAN_TOP`).
GATE_NOTES_FD=9
GATE_NOTES_BACK=8
GATE_NOTES=''

gate__notes_open() {
  local dir="$1" file
  GATE_NOTES=''
  # A `mktemp` name rather than a fixed one: `$dir` is enumerable, and a fixed
  # `$dir/notes` is a name a watching process can create first. What an
  # unpredictable name does not buy is the instant it exists, which a process
  # polling `$TMPDIR` sees every time — that is the shared opener's to answer
  # ([103]). Not a line in `gate_tmp_names`: it is not at the top level of
  # `$TMPDIR`, and it is gone before the opener returns.
  #
  # Three things in series refuse a directory this cannot use — the guard below,
  # this `mktemp`, and the opener's own `exec` — so no single one of them can be
  # mutated to remove the refusal. Each of them ends in the opener, with no file,
  # so that its sentence is the one the gate says. The guarantee a test can hold
  # this to is the opener's: it never reports a channel it did not open, unlink and
  # find alone.
  file=''
  if [ -n "$dir" ] && [ -d "$dir" ]; then
    file="$(mktemp "$dir/notes.XXXXXX")" || file=''
  fi
  proc_channel_open "$GATE_NOTES_FD" "$GATE_NOTES_BACK" "$file"
}

gate__notes_close() {
  eval "exec $GATE_NOTES_FD>&- $GATE_NOTES_BACK<&-" 2>/dev/null || true
  GATE_NOTES=''
  return 0
}

# Everything the branches of one fan wrote, taken once and kept in this shell.
# Appended rather than replaced: a gate has two fans, and the objective fan's
# notes are still wanted when the lens fan comes back.
gate__notes_take() {
  local more
  more="$(cat <&"$GATE_NOTES_BACK" 2>/dev/null)" || more=''
  [ -n "$more" ] || return 0
  GATE_NOTES="$GATE_NOTES$more
"
  return 0
}

# One line from a branch to the shell that forked it: the branch's own name, a
# key, and the value on the rest of the line.
#
# Refused outside a branch, and that is the shape rather than a precaution.
# `GATE_BRANCH_NAME` is a local of `gate__branch`, so a callee sees it exactly
# when it is running as part of a branch — the PROC_SELF idiom, pointing the
# other way. A direct call writes nothing and says so in its status.
#
# The value is flattened onto one line, and that is not tidiness. One of the
# three values a branch sends — a lens's refusal posture — is derived from a
# stream a session wrote, and a newline inside it would let that session append a
# second line and sign it with another branch's name. Since [97] no process
# *outside* this gate writes that stream; the session whose stream it is still does,
# and these are its words.
#
# An empty value is refused for `gate_noted`'s sake: a key nobody wrote and a key
# written blank have to stay one answer, or the reader would have three where the
# pack means two ([82]).
#
# **And a value has a length, because the branches of a fan write here at the same
# time.** Measured on 24/09/2026, eight concurrent writers on one inherited
# descriptor: at a thousand bytes a line, 480 of 480 lines arrive whole; at four
# thousand, 147 of 480 do. `printf` is one `write(2)` up to the buffer it flushes
# at and two after that, and two writes from two branches interleave. That is not
# only a lost answer: one of the three values that travel here — a lens's refusal
# posture — is extracted from a stream its session wrote, so a
# value long enough to be split in two is a value long enough to make its own tail
# arrive as a line, and a line signed with whatever name that tail starts with.
# The bound is under the measurement by a factor of two and under the buffer by
# eight; the longest thing this pack sends is the language gate's coverage
# sentence, around two hundred and fifty bytes.
GATE_NOTE_MAX=512
gate_note() {
  local key="${1:-}" value="${2:-}"
  [ -n "${GATE_BRANCH_NAME:-}" ] || return 1
  [ -n "$key" ] && [ -n "$value" ] || return 1
  [ "${#value}" -le "$GATE_NOTE_MAX" ] || return 1
  value="${value//$'\n'/ }"
  value="${value//$'\r'/ }"
  printf '%s %s %s\n' "$GATE_BRANCH_NAME" "$key" "$value" >&"$GATE_NOTES_FD" ||
    return 1
  return 0
}

# The last thing a branch said under a key, or nothing at all and a status to say
# so. The *last* for `budget_stream_posture`'s reason: a branch that said a thing
# twice meant the second one.
gate_noted() {
  local name="${1:-}" key="${2:-}" line found=''
  [ -n "$name" ] && [ -n "$key" ] || return 1
  proc_lines "${GATE_NOTES:-}"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    case "$line" in
      "$name $key "*) found="${line#"$name $key "}" ;;
    esac
  done
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
  return 0
}

# ── the channel each branch answers on ([116]) ───────────────────────────────
#
# What a red branch said — the prose of a lens, the output of a command of the
# project — has four readers: the console, the receipt, and through the receipt
# the brief of the next attempt ([14], [113]) and the prompt of the retro. Until
# [116] it was a file, `$dir/<branch>.out`, written by a redirection and read back
# by its path after the collection: the one object of `$TMPDIR` this pack read for
# its content and did not seal. Measured on the pass of 28/11/2026 and again at the
# triage: a process the first delivery left behind, replacing those files by a `mv`
# as soon as they existed, put its own line in every retry, retro, receipt and
# console line of a two-ticket night — the other ticket's included — and erased the
# lens's own words from all of them, on a run that exited 0 without a word.
#
# So each branch answers on a channel of the shape the notes already have, and the
# pilot's answer before them ([98]): a file this shell opens twice and unlinks
# before a byte is written, served only once `lsof` finds it alone
# (`proc_channel_open`, [103]). One per branch, and that is what makes a bound
# unnecessary: **one writer** — the branch and what it starts —, so there is no
# interleaving to cut a line, where the notes, written by every branch of a fan at
# once, need [94]'s length. Opened all together, for a whole fan, before its first
# fork, because a branch inherits what is set before it starts and nothing after. A
# channel this cannot open refuses the gate, as the notes do, and nothing of that
# fan is started.
#
# The write end is held by its branch alone. Each branch closes, as it starts, the
# ends of every other channel it inherited and its own read end (`gate__start`);
# this shell closes every write end once the last branch is forked
# (`gate__fan_forked`); and what a branch runs that this pack did not write holds
# nothing above stderr already (`proc_exec_bare`, `proc_git`). So a process
# `TEST_CMD` leaves running writes into the channel of *its* branch and of no other
# — a lens's is opened after it was forked —, and nothing of another ticket's
# iteration holds any of them. Which is also what does not change, and must not:
# the output of the `tests` branch is the session's own tests, and it always was the
# session's own brief ([14]). The session of a lens holds its branch's channel as
# well, as its stderr — the judge writing on its own testimony, with
# `Read,Grep,Glob` and nothing else ([31]).
#
# Read once, after the collection, in one pass (`gate__fan_read`): how many lines
# the branch wrote and the last of them. That text — never a path — is what the
# console and the receipt are handed, which is the shape [117] gave the prompts: a
# renderer handed the text reads nothing itself. A green branch's channel is closed
# unread, and every channel of a fan is closed before the next one opens.
#
# The numbers. An iteration holds none of 11 to 254 outside a wait — it closes them
# as it starts ([98], `loop.sh`), and `gate_run` is called bare —, and bash puts the
# copy it saves of a redirected descriptor on the lowest free number from 10 up:
# `proc_collect` waits with `2>/dev/null`, so 11 holds a copy of stderr while a fan
# runs, and a caller that redirects `gate_run` itself — the suite does — holds 10
# and 11 for as long as it runs. bash 3.2 does not open a number of 10 or more that
# is already open, and says nothing ([98]): the opener would find its two ends on
# two files and refuse. So the channels are counted down from the top, two numbers a
# branch — 253 to write and 254 to read for the first, 251 and 252 for the second
# —, as far from where bash puts its copies as the range goes. 255 is where bash
# keeps the script it reads.
#
# What this does not close, said where it is claimed: on a system that names
# another process's descriptors by path — Linux's `/proc/<pid>/fd` — an unlinked
# file can be reopened by any process of the same user. The receipt says the same
# of its own channel ([96]).
GATE_FAN_TOP=254
GATE_FAN_WRITES=''
GATE_FAN_BACKS=''
GATE_FAN_LEFT=''
GATE_FAN_REFUSED=''
GATE_FAN_REFUSAL=''
GATE_BRANCH_TEXT=''
GATE_BRANCH_TOTAL=0

# One channel per name of NAMES, in their order, under DIR. Zero only when every
# one of them was served; otherwise the ones already open are closed again,
# GATE_FAN_REFUSED names the branch whose channel was not, and GATE_FAN_REFUSAL
# says why — the caller's to say, since nothing of the fan will start.
#
# A `mktemp` name under the gate's own directory, as the notes have, and not a
# line in `gate_tmp_names`: it is not at the top level of `$TMPDIR`, and it is
# gone before the opener returns.
gate__fan_open() {
  local dir="$1" names="$2" name back file
  GATE_FAN_REFUSED=''
  GATE_FAN_REFUSAL=''
  gate__fan_close
  back="$GATE_FAN_TOP"
  for name in $names; do
    if [ "$back" -lt 12 ]; then
      GATE_FAN_REFUSED="$name"
      GATE_FAN_REFUSAL="a fan of more branches than the descriptors from 11 to $GATE_FAN_TOP hold, two to a branch"
      gate__fan_close
      return 1
    fi
    file=''
    if [ -n "$dir" ] && [ -d "$dir" ]; then
      file="$(mktemp "$dir/branch.XXXXXX")" || file=''
    fi
    if ! proc_channel_open "$((back - 1))" "$back" "$file"; then
      GATE_FAN_REFUSED="$name"
      GATE_FAN_REFUSAL="$PROC_CHANNEL_REFUSAL"
      gate__fan_close
      return 1
    fi
    GATE_FAN_WRITES="$GATE_FAN_WRITES $((back - 1))"
    GATE_FAN_BACKS="$GATE_FAN_BACKS $back"
    back=$((back - 2))
  done
  GATE_FAN_LEFT="$GATE_FAN_WRITES"
  return 0
}

# Every write end of the fan in flight, closed in this shell once its last branch
# is forked: from here on each one is held by its branch and by nothing else.
gate__fan_forked() {
  local fd shut=''
  for fd in $GATE_FAN_WRITES; do
    shut="$shut $fd>&-"
  done
  [ -z "$shut" ] || eval "exec $shut"
  GATE_FAN_WRITES=''
  GATE_FAN_LEFT=''
  return 0
}

# Every end of the fan this shell still holds, read or not.
gate__fan_close() {
  local fd shut=''
  for fd in $GATE_FAN_WRITES; do
    shut="$shut $fd>&-"
  done
  for fd in $GATE_FAN_BACKS; do
    shut="$shut $fd<&-"
  done
  [ -z "$shut" ] || eval "exec $shut"
  GATE_FAN_WRITES=''
  GATE_FAN_BACKS=''
  GATE_FAN_LEFT=''
  return 0
}

# What one branch wrote, read off BACK once and in one pass: GATE_BRANCH_TOTAL is
# how many lines it wrote, GATE_BRANCH_TEXT the last of them, each with its
# newline — as many as the receipt keeps, and never fewer than the twenty the
# console prints.
#
# `awk` and not a loop of `read`: an output can be twenty megabytes, and the one
# pass keeps only what it will hand on. A blank line is a line, and so is a last
# one with no newline after it. The text comes back through `$( … )`, which drops
# trailing newlines — blank lines at the end of an output, which are content — so
# a dot closes it and is taken off here.
gate__fan_read() {
  local back="$1" keep="${RECEIPT_MAX_LINES:-0}" out
  GATE_BRANCH_TEXT=''
  GATE_BRANCH_TOTAL=0
  case "$keep" in '' | *[!0-9]*) keep=0 ;; esac
  [ "$keep" -ge 20 ] || keep=20
  [ -n "$back" ] || return 1
  out="$(LC_ALL=C awk -v k="$keep" '
    { kept[NR % k] = $0 }
    END {
      print NR + 0
      first = NR - k + 1
      if (first < 1) first = 1
      for (i = first; i <= NR; i++) print kept[i % k]
      print "."
    }' <&"$back" 2>/dev/null)" || out=''
  case "$out" in
    *$'\n'.) ;;
    *) return 1 ;;
  esac
  GATE_BRANCH_TOTAL="${out%%$'\n'*}"
  out="${out#*$'\n'}"
  GATE_BRANCH_TEXT="${out%.}"
  return 0
}

# ── running the branches ─────────────────────────────────────────────────────

# One branch, in its own process: output to its own channel, verdict in its own
# exit status. There is no second channel for the verdict, and that is [92] rather
# than a simplification.
#
# What it replaces is a file. The branch wrote its exit code into
# `$dir/$name.rc` and the aggregation read it back — and `$dir` is a `mktemp`
# under `$TMPDIR`, made by the gate *after* the run sealed its own witnesses
# ([81]), in a directory an `ls` enumerates. So the verdict of every branch was a
# file any process on the machine could write, and the one process with a reason
# to is the one a session leaves behind. Measured at `MAX_PARALLEL=1`, the
# shipped value, on a suite that exits 1: a `nohup` left by the session, waiting
# for `$TMPDIR/ralph-gate.*` and writing `0` into the `.rc` files, turns
# `tests=red` into `tests=green typecheck=green scope=green lang=green`, marks
# the ticket resolved and exits the run 0 — on the first iteration, with no line
# anywhere saying so.
#
# An exit status cannot be written from outside the process that has it: the only
# way into `gate__await` is to *be* the branch. Which is why nothing is written
# here any more. Keeping the file as a diagnostic would leave the forgeable
# object in place for the next reader to trust, and it is read by nobody: `$dir`
# goes with `rm -rf` at the end of `gate_run`, before a human could open it.
#
# Three answers travel on that one number and they have to stay three ([43],
# [45]); `gate__aggregate` is where they are told apart.
#
# Two of the four branches run a command line the *project* wrote, and those can
# come back with work of their own still going ([95]). What one of them started is
# taken back **here** rather than inside it, and the reason is this function's two
# halves: everything the branch prints goes onto its channel — which nobody reads
# on a green branch, exactly the branch a leftover hides behind —, while this
# shell's own stderr is still the console the morning log is made of. So the callee
# names what it started through GATE_BRANCH_LEADER and GATE_BRANCH_SUBJECT, the way
# `proc_self` answers through PROC_SELF, and the sentence leaves from out here,
# after the redirection.
#
# FD is the write end of this branch's channel ([116]), the one end of its fan it
# still holds.
gate__branch() {
  local fd="$1" name="$2"
  shift 2
  local rc=0 GATE_BRANCH_LEADER='' GATE_BRANCH_SUBJECT=''
  # What a branch signs its second answer with ([94]). A local rather than an
  # argument threaded through four callees: `gate_note` is called from the two
  # libs the branches run, and the name of the branch is not something either of
  # them is otherwise told.
  local GATE_BRANCH_NAME="$name"
  "$@" >&"$fd" 2>&1 || rc=$?
  [ -z "$GATE_BRANCH_LEADER" ] ||
    proc_sweep "$GATE_BRANCH_LEADER" "$GATE_BRANCH_SUBJECT"
  return "$rc"
}

# One branch of the fan `gate__fan_open` opened, on the next channel it has not
# handed out. The branch closes, before anything else runs in it, every end of the
# fan but its own write end — the read ends, and the write ends of its siblings —,
# and by `exec` rather than by a redirection on a call, which bash would keep a copy
# of ([101]).
gate__start() {
  local name="$1" fd end shut=''
  shift
  GATE_FAN_LEFT="${GATE_FAN_LEFT# }"
  fd="${GATE_FAN_LEFT%% *}"
  GATE_FAN_LEFT="${GATE_FAN_LEFT#"$fd"}"
  for end in $GATE_FAN_WRITES; do
    [ "$end" = "$fd" ] || shut="$shut $end>&-"
  done
  for end in $GATE_FAN_BACKS; do
    shut="$shut $end<&-"
  done
  (
    eval "exec $shut"
    gate__branch "$fd" "$name" "$@"
  ) &
}

# The callee of the two branches whose command line the project wrote rather than
# this pack ([95]), and a branch like the other two in every other way: it is
# forked by `gate__start`, its output goes where a branch's output goes, and its
# verdict is its exit status and nothing else ([92]).
#
# What differs is that `bash -c "$TEST_CMD"` hands the shell back while work of
# its own may still be going. Measured on the 23/09 pass: a `sleep` left by a test
# command was alive when the run had finished, reparented to init, on a green run
# that marked its ticket `resolved` without a line anywhere. So the command is
# forked into a process group of its own — the one handle on a descendance that
# outlives the process at the top of it — and named to `gate__branch` above, which
# is where what stayed in that group is asked to stop and said out loud.
#
# No signal is trapped here, and that is a measurement rather than an omission.
# The group could only have taken a signal away from the command if one had been
# reaching it, and the two candidates both answer no. A TERM comes from
# `gate__watchdog`, which walks children before parents by pid and by ppid —
# neither handle moves when a child is put in a group of its own, and the walk
# reaches the command exactly as it did before. An INT is the terminal's, and it
# never arrived: bash ignores SIGINT in an asynchronous subshell of a
# non-interactive shell and the disposition is *inherited* by what that subshell
# starts, so a Ctrl-C has never reached a `TEST_CMD` through this branch — probed
# on 3.2.57, both with and without a trap, the trap being untrappable there in the
# first place. So there is nothing to take back on a signal path, and nothing to
# take back after one either: measured from the playthrough's own deadline, the
# walk has emptied the group by the time anything could look at it.
gate__command_branch() {
  local subject="$1" cmd="$2" rc=0
  local PROC_GROUP_PID=''
  # This is the one line in the pack where a command the *project* wrote is handed
  # this shell's descriptors ([94]), and the write ends of the note channel and of
  # the receipt's ([96]) are exactly what `bash -c "$TEST_CMD"` and everything it
  # leaves behind must not hold — measured on the 23/09 pass as the most ordinary
  # carrier of all. They are closed inside `proc_group_fork`, in the child and after
  # the fork, and that placement is [101]'s rather than a style: the two shuts that
  # were nested here closed by a redirection on a function call, bash kept a copy of
  # each descriptor it closed that way, and the command inherited the copies — the
  # two write ends, on 12 and 14, under numbers nobody was asking about.
  proc_group_fork '' "$cmd"
  GATE_BRANCH_LEADER="$PROC_GROUP_PID"
  GATE_BRANCH_SUBJECT="$subject"
  proc_collect "$PROC_GROUP_PID" || rc=$?
  return "$rc"
}

# The deadline. `wait` cannot take a timeout in bash 3.2, so the deadline is a
# process of its own: it sleeps in one-second steps — so that killing it leaves
# at most a one-second orphan behind — and then takes the branches down.
#
# A killed branch writes no exit code, and a branch with no verdict already
# counts red. The timeout needs no verdict of its own: it only has to stop a
# `TEST_CMD` that hangs from hanging the whole run, which the smart-zone net
# cannot do because it watches the session and not the gate.
#
# The walk itself lives in lib/proc.sh since [23] gave it a second caller. What
# does *not* follow it here is the KILL a session deadline needs: what this
# collects is `gate__branch` in a subshell, and a subshell has its traps reset to
# their defaults, so it dies of the TERM whether or not the command under it does
# — probed on 30/07/2026, 143 with no trap against a survivor with `trap '' TERM`.
# A `TEST_CMD` that ignores the signal is therefore orphaned rather than hanging
# the run, which is a leak and not a deadlock. The session is the other case, and
# it is the one that hangs: `claude` is an external binary the loop waits on
# directly, with nothing between the signal and the process.
#
# Two checks now stand between the sleep and the signal, and neither is decoration
# ([36]). A `kill -9` on the run left this in flight: half an hour later a process
# nobody owned wrote its marker and walked a process tree, on numbers the system
# had been free to hand out since — probed at eight seconds, and `proc_kill_tree`
# descends, so it is a signal to a descendance and not to a process.
#
#   - the countdown gives up the moment the shell that armed it is gone, which is
#     the whole of "a dead run has no deadline firing in its name" — see
#     proc_countdown for why that is a parent link and not a pid, and why the
#     armer is named by `gate__await` before the fork rather than found here
#     after it ([125]). OWNER is that name, the first argument;
#   - and each target is fired at only if it still answers to the parent it
#     answered to when this was armed. A branch that finished is reaped by bash,
#     and a reaped pid is one the system may reissue while the run is still very
#     much alive — so "is it alive" is not the question, "is it still the one I was
#     aimed at" is.
#
# The second check does not stand in for the first, and that is measured rather
# than read ([125], 16/12/2026). A run killed before this has looked at its
# targets leaves them answering to init already, so the parent recorded here is
# 1 and is still 1 at the deadline: a countdown that served its time for nobody
# would take the orphaned target down. Only the owner's link tells.
#
# What is *not* conditional is the answer. The tempting shape is to give up as soon
# as there is nothing left to kill, and it would lose the cause: `gate__aggregate`
# needs to say "red (timed out)" rather than "red (no verdict)", and a branch that
# overran is the case where both are true at once. The deadline expired — that is a
# fact about this gate, not about which pids are still standing.
#
# It is an exit status and no longer a marker file in `$dir`, for the reason
# `gate__branch` above no longer writes one ([92]): a file under `$TMPDIR` is
# writable by whatever a session left running, and this one decides two things —
# which sentence a branch with no verdict gets, and whether the lens phase is
# allowed to read a refusal out of a stream it no longer trusts. This process is
# a child of the shell that armed it, so its status reaches that shell and
# nothing else can put a number there.
#
# GATE_WATCHDOG_FIRED is the value, and it is a value rather than 1 because 1 is
# what this function would return by accident: a `return` taken from a failed
# test, an errexit, a `proc_kill_tree` that came back non-zero. 0 and 143 are
# both taken as well — 0 is "gave up, the run is gone", 143 is the TERM
# `gate__await` sends a deadline that is still sleeping.
GATE_WATCHDOG_FIRED=7
gate__watchdog() {
  local owner="$1" limit="$2"
  shift 2
  local pid parent aimed=''

  for pid in "$@"; do
    parent="$(proc_parent_of "$pid")"
    [ -n "$parent" ] || continue
    aimed="$aimed $pid:$parent"
  done

  proc_countdown "$owner" "$limit" || return 0

  # Armed before the first signal goes out, and it is the whole of what makes
  # this answer reliable rather than usually right. `gate__await` collects the
  # branches and then TERMs this process, and the branches only die because of
  # the walk below — so the TERM lands while this is still inside it, forking a
  # `ps` per level of the tree. Without the trap the answer would be 143 and the
  # cause of a timed-out gate would be lost in a race nothing could see.
  trap "exit $GATE_WATCHDOG_FIRED" TERM
  for pid in $aimed; do
    parent="${pid#*:}"
    pid="${pid%%:*}"
    [ "$(proc_parent_of "$pid")" = "$parent" ] || continue
    proc_kill_tree "$pid"
  done
  return "$GATE_WATCHDOG_FIRED"
}

# The zone this gate did not look at, named on every iteration rather than left
# to a document nobody reads at three in the morning. It is not a verdict and
# must not become one: the paths listed here are the project's own ignored files,
# and turning them red would mean refusing every project that has a build.
#
# What it buys is the one failure a per-ticket review cannot see. A file dropped
# in this zone survives the rollback and every later iteration, so a `TEST_CMD`
# that reads it — an `.env`, a fixture cache, a test database, `node_modules` —
# can be turned green by what an earlier session left behind. Probed: two
# tickets, the second green thanks to the first one's write, both marked
# resolved. Naming the zone is what makes that visible in the morning.
gate__report_unguarded() {
  local ticket="$1" zone
  if zone="$(gate_ignored_zone)"; then
    gate__say "$ticket: nothing in this gate judged $zone"
  fi
  return 0
}

# And the cause behind that zone, when the session is the one that moved it. The
# line of [24] names the consequence — `nothing in this gate judged … lib/` — and a
# human reading in the morning cannot tell a build directory a project has always
# ignored from a directory a session decided to make invisible ([30]).
#
# Only the working tree's own rules land here: the sources outside it are findings
# on the scope-guard, not a line, because those the pack refuses outright. This one
# is legitimate work — a ticket may add an ignore rule — so it is said and not
# judged, and what it says is that it did not count this time round.
gate__report_frontier() {
  local ticket="$1" moved
  moved="$(gate_moved_tree_rules)" || return 0
  gate__say "$ticket: this session moved the ignore frontier: $moved — this iteration was judged through the rules it was handed, the new ones apply from the next"
  return 0
}

# And the other zone nothing here reaches: what the gate's own branches wrote
# while they were judging. Same shape as the line above and for the same reason —
# it is not a verdict, it is the half of "the tree is back where the session found
# it" that would otherwise go unsaid. Said on every iteration, green included:
# a green one has no rollback at all, and the artefact is still there.
#
# And when the measurement cannot be taken, it says that instead — it does not go
# red by symmetry with the containment above ([34]). This is an announcement on an
# iteration that may be perfectly green, and a machine whose `$TMPDIR` was cleaned
# under the run would start refusing honest work. What it owes a human reading the
# morning log is the difference between "this gate wrote nothing" and "nobody
# knows what this gate wrote", which is the lesson [30] paid for on
# `core.excludesFile`: a control that reports its intention rather than its result.
gate__report_changed() {
  local ticket="$1" changed zone
  if ! changed="$(gate_unjudged_changes "$2")"; then
    gate__say "$ticket: this gate could not check what it changed after the tree it judged — nothing here vouches for that zone"
    return 0
  fi
  if zone="$(gate_zone_line "$changed" 'path(s) after the tree it judged')"; then
    gate__say "$ticket: this gate itself changed $zone"
  fi
  return 0
}

# What the language gate covered, and what it did not ([17]). Same shape as the
# three lines above and for the same reason: a check that judges *some* of what a
# session wrote owes a human the size of the rest, every iteration, rather than a
# sentence in a document nobody reads at three in the morning ([24]).
#
# Four numbers, and the last three are the ones that matter. A file with too
# little prose to tell is not evidence and is not judged; a file whose name git
# had to quote is one no consumer of a changed-file list can address at all
# ([39]); a file under `LANG_EXEMPT_PATHS` is one the project told this gate to
# skip — that key is the switch which could turn the whole check off without a
# word, so what it takes out is counted where the coverage is announced and not
# left to the config file.
#
# Off is announced too, and it is the `LENSES is empty` line one tier down: a
# project may run without a language gate, and a run that does must not look like
# a run whose prose was checked and found right.
gate__report_lang() {
  local ticket="$1" zone

  if ! lang_enabled; then
    gate__say "$ticket: the language gate is off (LANG_CHECK=off): nothing here checked what language this iteration wrote its prose in"
    return 0
  fi
  # Off the branch's own note since [94], and no longer off a file in the gate's
  # directory. The sentence is a coverage announcement and not a verdict, so what
  # a process rewriting it bought was the number of files a human is told were
  # looked at — which is the one number that says whether the check was worth
  # anything, and [24]'s whole reason for printing it every iteration.
  zone="$(gate_noted lang zone)" || return 0
  gate__say "$ticket: $zone"
  return 0
}

# One fan, from started to collected, with its own deadline.
#
# Extracted because there are two fans now and a second copy of the collection
# would be a second place for the graceful stop to be got wrong — the pack has
# already paid for one bare `wait` written twice ([25]).
#
# An unset, zero or non-numeric GATE_TIMEOUT means no deadline. That is the status
# quo and not a false green: a hung branch never comes back green.
#
# This is where the gate's verdicts enter the pilot's own shell, and since [92]
# it is the only door. The statuses used to be dropped here — *"a branch's
# verdict is the `.rc` file it wrote"* — which put every verdict of every gate on
# a file under `$TMPDIR` that any process on the machine could write, the one
# process with a reason to being whatever the session left running. They are kept
# now, in GATE_AWAITED, where `gate__aggregate` reads them; `proc_collect` was
# already handing them back, for the caller that did need one ([28],
# `session_spawn`, whose exit code is the session's).
#
# Two lists, walked in step, and they may be walked in step because both fans
# build them that way: a name is appended to `names` in the same breath as the
# pid `gate__start` just left in `$!`. A name with no pid beside it would come
# out of `gate__aggregate` as a branch that left no verdict — red, and said as
# such — which is the safe direction for a list that fell out of step.
#
# One window `proc_collect` documents becomes a verdict here, and it is worth
# saying because it did not used to be one: a branch that exits in the instant a
# trapped signal reaches this shell is indistinguishable from one the signal
# killed, so its status comes back over 128 and `gate__aggregate` reads a green
# branch as one that left no verdict. That is red where the file used to say
# green — the cautious direction, and the same trade that comment makes for a
# session, which it would cost a retry rather than a pass.
#
# GATE_TIMED_OUT is the other half, and it is the watchdog's own exit status
# rather than a file it touched: see `gate__watchdog`. Set on every call,
# including the calls that arm no deadline at all, because the aggregation that
# follows reads it whatever happened — a stale 1 from the fan before would
# relabel a branch that died on its own as one this gate killed.
gate__await() {
  local pids="$1" names="$2" watchdog='' brc name rest rc owner

  # The fan is whole once it is awaited, so every write end of its channels goes
  # from this shell first, before the deadline is forked ([116]).
  gate__fan_forked

  GATE_AWAITED=''
  GATE_TIMED_OUT=0

  case "${GATE_TIMEOUT:-0}" in
    '' | 0 | *[!0-9]*) ;;
    *)
      # This shell wants the kill, so it names itself before the fork ([125]).
      proc_self
      owner="$PROC_SELF"
      # shellcheck disable=SC2086
      gate__watchdog "$owner" "$GATE_TIMEOUT" $pids &
      watchdog=$!
      ;;
  esac

  rest="${names# }"
  for brc in $pids; do
    name="${rest%% *}"
    rest="${rest#"$name"}"
    rest="${rest# }"
    rc=0
    proc_collect "$brc" || rc=$?
    [ -n "$name" ] || continue
    GATE_AWAITED="$GATE_AWAITED $name=$rc"
  done

  if [ -n "$watchdog" ]; then
    # The TERM is what a deadline still sleeping gets, and it is sent before the
    # collection rather than instead of it: a watchdog that has already fired is
    # a zombie this shell has not reaped yet, so the signal is a no-op and the
    # status that comes back is its own.
    kill -TERM "$watchdog" 2>/dev/null || true
    rc=0
    proc_collect "$watchdog" || rc=$?
    if [ "$rc" = "$GATE_WATCHDOG_FIRED" ]; then
      GATE_TIMED_OUT=1
    fi
  fi
  # And the second answer of every branch of this fan, taken here because this is
  # where the first one is taken ([94]). After the collection and not before: a
  # branch writes its note on the way out, so anything read earlier would be a
  # fan half of whose answers had not been given yet.
  gate__notes_take
  return 0
}

# Turn the statuses a fan came back with into verdicts, and say what went wrong.
# Appends to RALPH_GATE_VERDICTS and RALPH_GATE_FAILED, so it must be called in
# the loop's own shell and never from a subshell or a pipeline — the detail would
# be lost in silence, and the failure policy would be unable to tell a drift from
# a neutral file ([05]).
#
# It reads GATE_AWAITED, which `gate__await` fills in that same shell, and no
# longer a file per branch under `$TMPDIR` ([92]). A branch this fan has no
# status for is a verdict of its own, and it is red.
#
# And what a red branch said, off the channel of the fan in flight, opened in the
# order of NAMES ([116]).
gate__aggregate() {
  local names="$1" name brc pair rc=0 back backs="$GATE_FAN_BACKS"

  for name in $names; do
    backs="${backs# }"
    back="${backs%% *}"
    backs="${backs#"$back"}"
    brc=""
    for pair in ${GATE_AWAITED:-}; do
      case "$pair" in
        "$name="*) brc="${pair#*=}" ;;
      esac
    done
    if [ "$brc" = 0 ]; then
      RALPH_GATE_VERDICTS="$RALPH_GATE_VERDICTS $name=green"
      continue
    fi
    RALPH_GATE_VERDICTS="$RALPH_GATE_VERDICTS $name=red"
    RALPH_GATE_FAILED="$RALPH_GATE_FAILED $name"
    rc=1
    # Which of the three it is decides where the sentence goes, and that is [45]
    # rather than a formatting choice. An exit code is a **verdict**: something ran
    # and came back wrong, its output is on the way to the findings below, and
    # stdout is where a verdict belongs. The other two are the branch saying
    # nothing at all — killed at the deadline, or gone without leaving one — which
    # is the criterion `gate__say` is for, and the receipt is the only place it can
    # last. Left on `gate__log`, they produced a document reading `tests=red` and
    # `escalated:failed-impl` with no line anywhere saying that nothing had run:
    # exactly the misrouting [43] fixed one door down, by the other cause.
    #
    # The branch output cannot carry it either, which is why the channel is the
    # only fix: a killed branch said nothing, so `receipt_keep_branch` drops it and
    # there is no findings section to read the absence off. The neighbouring case is
    # healthy and must stay as it is — a lens that dies writes its own sentence on
    # its channel and exits non-zero, so it arrives here as an exit code and reaches
    # the receipt through the findings.
    #
    # How the three are told apart is [92]'s doing and the shape is the whole of
    # it: a status under 128 is a branch that reached the end of its own command
    # and returned that code, and a status over it is a subshell that died of a
    # signal without reaching it. `gate__start` forks a subshell whose traps are
    # reset, so nothing between the signal and the end of the branch can fake the
    # first — and a command that dies of a signal *itself* lands on the second
    # arm, which is where it belongs: a `TEST_CMD` the kernel killed judged
    # nothing either.
    #
    # Which of the two "nothing ran" sentences it gets is the deadline's own
    # answer and not a file in this directory, for the reason the exit codes are
    # no longer files: a session's survivor that could write the cause would get
    # a branch it starved read as one this gate killed on purpose.
    if [ -n "$brc" ] && [ "$brc" -lt 128 ]; then
      gate__log "$name red (exit $brc)"
    elif [ "${GATE_TIMED_OUT:-0}" = 1 ]; then
      gate__say "$name red (timed out after ${GATE_TIMEOUT}s): this branch was killed at the gate's own deadline, so it judged nothing — the verdict is red because no verdict came back, and not because anything was found wrong"
    else
      gate__say "$name red (no verdict): this branch ended without leaving one, so it judged nothing — the verdict is red because no verdict came back, and not because anything was found wrong"
    fi
    # What the branch said, read once ([116]), and handed as text to the two
    # readers that print it. Twenty lines to the console, enough to see which test
    # broke in a log that scrolls; the rest to the receipt ([10]). A review lens's
    # findings are prose, this is the only copy — its prompt and its stream die
    # with its branch ([06]) — and a session retried without them rewrites the
    # same code and is reddened identically.
    gate__fan_read "$back" || true
    gate__report "$GATE_BRANCH_TEXT"
    receipt_keep_branch "$name" "$GATE_BRANCH_TEXT" "$GATE_BRANCH_TOTAL"
  done
  return "$rc"
}

# ── the lens phase ───────────────────────────────────────────────────────────

# The judgement tier, after the objective one and never beside it. Returns
# non-zero if a lens was red or if the tree could not be put back the way the
# lenses found it.
#
# Skipped on a red objective phase, and said out loud when it is: a lens costs a
# real session against the subscription, and no verdict it could return would
# change a gate that is already red. Skipped is not passed — nothing is added to
# the verdicts, exactly as an unconfigured type check is absent rather than green.
#
# The local is `lenses` and not `names`, which is not a style choice: the call to
# gate__aggregate below would otherwise be character-for-character the one in
# gate_run, and a mutation anchored on either would silently edit the first. That
# is the trap [29] fell into — a substitution without /g applies to the first match,
# so a duplicated line turns a mutation into a lie whose symptom is VACUOUS on a
# healthy test.
gate__lens_phase() {
  local ticket="$1" base="$2" dir="$3" objective_rc="$4"
  local lenses pids='' name pre rc=0 agg=0 contained=0 refused='' posture

  lenses="$(lenses_triggered "$ticket" | tr '\n' ' ')"

  # A zone nothing guards gets named every time round, not once in a document
  # ([24]). A gate with no judgement tier is green on its own tests and on
  # nothing else, and a human reading the morning log has to be able to see that
  # without remembering which key was set.
  if [ -z "${lenses# }" ]; then
    if [ -z "$(lenses_enabled)" ]; then
      gate__say "$ticket: no review lens ran (LENSES is empty): nothing here judged this work by anything but its own tests"
    else
      gate__say "$ticket: no review lens was triggered by this ticket"
    fi
    return 0
  fi

  if [ "$objective_rc" != 0 ]; then
    gate__say "$ticket: the review lenses did not run: the objective checks are already red ($RALPH_GATE_FAILED)"
    return 0
  fi

  # The tree as the lenses found it. Taken here rather than reused from
  # RALPH_GATE_TREE on purpose: the suite has run since then and may legitimately
  # have written, so this is the only baseline against which a write is
  # attributable to a lens and nothing else.
  pre="$(gate_tree_snapshot)" || pre=""

  # A channel per lens, opened before the first of them is forked and after the
  # objective fan's are closed ([116]). One that cannot be opened is a judge that
  # cannot be heard: no lens of this fan is started, and each of them is red, as a
  # lens whose session could not be handed a channel is.
  if ! gate__fan_open "$dir" "$lenses"; then
    for name in $lenses; do
      RALPH_GATE_VERDICTS="$RALPH_GATE_VERDICTS $name=red"
      RALPH_GATE_FAILED="$RALPH_GATE_FAILED $name"
    done
    gate__say "$ticket: this gate could not open the channel the $GATE_FAN_REFUSED lens would answer on — ${GATE_FAN_REFUSAL:-its directory could not hold one} — refusing to run the review lenses"
    return 1
  fi

  for name in $lenses; do
    gate__start "$name" \
      lenses_review "$name" "$ticket" "$base" "$RALPH_GATE_TREE" "$dir"
    pids="$pids $!"
  done

  gate__await "$pids" "$lenses"
  gate__aggregate "$lenses" || agg=1
  gate__fan_close

  # Which of them judged nothing because the API refused the session.
  #
  # It *is* the branch's own answer since [94], which is the whole of the change:
  # what used to happen here was that this shell opened the lens's stream, in the
  # gate's `mktemp` directory, after the branch that produced it was gone — so the
  # posture was read out of a file any process on the machine could rewrite, and a
  # survivor that rewrote it bought a `budget-pause` on a green iteration, the
  # work rolled back, nothing billed and the pilot stopping the night. The branch
  # reads its own stream now, while it still owns it, and sends three words out on
  # the note channel; this reads them back out of GATE_NOTES.
  #
  # What [94] could not buy from here, because the boundary is `session_spawn`'s
  # and belongs to every tier that spawns a session: the stream was a named file
  # while the session wrote it, and a process that appended to it was writing the
  # lens's own testimony. [97] opened it on a channel with no name, before the
  # session existed; what is read here is a posture nothing but the lens's own
  # session wrote.
  #
  # Not asked at all when this fan hit its deadline, and that is [23]'s rule one
  # layer down: a reason this pack measured itself is not overwritten by one read
  # out of the stream of what it measured. A lens the watchdog killed judged
  # nothing either, and letting its last event speak would hand a free give-back to
  # anything that can arrange to hang past `GATE_TIMEOUT` with a blocked line in
  # the stream. The answer is this fan's own: an objective fan that timed out is
  # red, and a red objective fan skips this phase before the tree is even
  # snapshotted. A green fan that raced the watchdog reads as timed out here, which
  # costs a give-back the ticket would have got — the cautious side.
  #
  # Read off GATE_TIMED_OUT since [92], which `gate__await` set from the
  # watchdog's exit status a few lines above, and no longer off a file in `$dir`.
  # This read is the second thing that file decided, and the more expensive of
  # the two: a survivor of the session being judged that dropped a `timed-out`
  # into the gate's directory would silence the refusal check for the whole fan,
  # so a lens the API never let start would be counted as an attempt at the
  # ticket and charged to its retry budget.
  #
  # And what this question owns changed with [94], which is why the mutation entry
  # that covers it now takes two edits. A lens the watchdog killed cannot have
  # written a note at all — it died inside its own session, well before the line
  # that writes one — so "a killed lens does not speak through its last event" is
  # now a property of the branch and not of this `if`. What is left to this `if` is
  # the case it now owns alone, and it is still the cautious side of a real trade:
  # a lens that *finished* with a genuine refusal, beside a sibling the deadline
  # cut, loses the give-back its ticket had earned.
  if [ "${GATE_TIMED_OUT:-0}" != 1 ]; then
    for name in $lenses; do
      if posture="$(gate_noted "$name" posture)"; then
        RALPH_GATE_QUOTA="$posture"
        refused="$refused $name"
        # Said *and* kept, and this one is the reason [43] left work here ([10]):
        # the outcome of a refused delivery session and of a refused lens is the
        # same word, so a reader with only the outcome cannot tell which half of
        # the iteration was refused. Recorded per lens, because
        # `RALPH_GATE_QUOTA` keeps only the last posture — the pilot needs one
        # window, a receipt that wants the list has to have been told.
        gate__say "$ticket: the $name lens judged nothing because the API refused its session ($(printf '%s' "$posture" | awk '{ print $2 }')) — the branch is still red, and this iteration is not an attempt at the ticket"
      fi
    done
  fi

  gate__contain_lens_writes "$ticket" "$pre" || contained=1

  # Red, and red for one reason only. Three conditions, and dropping any of them
  # would hand a session something this signal must never buy ([43]):
  #
  #   agg = 1        there is a red to explain at all. A green gate is green, and
  #                  nothing here may touch it.
  #   contained = 0  the tree the lenses were handed is back where they found it.
  #                  A write nobody could undo is a refusal this pack measured
  #                  itself, and a claim read out of a stream does not overwrite a
  #                  measurement ([23]).
  #   every red is   the one that matters. A lens that answered `fail` looked and
  #   a refused one  found something wrong, and a sibling lens the API refused
  #                  beside it does not take that away. `RALPH_GATE_FAILED` holds
  #                  only lens names here — this phase is skipped outright when an
  #                  objective branch is red — so the comparison is exact.
  if [ "$agg" = 1 ] && [ "$contained" = 0 ] && [ -n "$refused" ] &&
    gate__all_in "$RALPH_GATE_FAILED" "$refused"; then
    RALPH_GATE_QUOTA_ONLY=1
  fi

  [ "$agg" = 0 ] || rc=1
  [ "$contained" = 0 ] || rc=1
  return "$rc"
}

# Whether every word of the first list appears in the second. Both are
# space-delimited; an empty first list is vacuously true, which is why the caller
# tests for a non-empty one before asking.
gate__all_in() {
  local have=" $2 " name
  for name in $1; do
    case "$have" in
      *" $name "*) ;;
      *) return 1 ;;
    esac
  done
  return 0
}

# What a lens wrote in the tree it was judging, put back.
#
# This is the half of the read-only promise that is a guarantee. The other half is
# `--tools` on the spawn (lenses_tools), which is prevention and depends on the
# binary honouring it; this is verification and depends on nothing but two tree
# objects. A control that rests on a flag a release could stop honouring is a
# hope, and this pack has a document listing what happens to those.
#
# Red only if something survives being put back. A lens that wrote and was undone
# has cost the iteration nothing, and reddening it would charge a retry to a
# session that did nothing wrong — the mistake [29] found in the scope-guard's
# race, one layer up. A write that *cannot* be undone is different: the pack can no
# longer say what is in the tree, and green would be a false green.
# Fail-closed on both sides of the measurement, and the second side is what [34]
# had to add. The tree *before* the phase was already guarded here; the tree
# *after* it was taken through `gate_unjudged_changes`, which returned an empty
# list when the snapshot refused — so a lens that closed the instrument (a
# destroyed pin, a cleaned `$TMPDIR`, a hook of the judged project) got "nothing to
# undo" and a green iteration with its write still in the tree. Probed.
gate__contain_lens_writes() {
  local ticket="$1" pre="$2" changed left

  if [ -z "$pre" ]; then
    gate__say "$ticket: could not read the tree before the review lenses — cannot say what they wrote, refusing to pass"
    return 1
  fi

  if ! changed="$(gate_unjudged_changes "$pre")"; then
    gate__say "$ticket: could not read the tree after the review lenses — cannot say what they wrote, refusing to pass"
    return 1
  fi
  [ -n "$changed" ] || return 0

  gate__say "$ticket: a review lens changed $(gate_zone_line "$changed" \
    'path(s) in the tree it was judging') — putting them back"
  gate_restore_tree "$pre" >/dev/null || true

  # And once more after the restore, for the same reason: "I put it back" is a
  # claim about a result, and the only thing that can vouch for it is a second
  # measurement. One that refuses says nothing, which is not the same as saying
  # the tree is clean ([30] on `core.excludesFile`, one layer up).
  if ! left="$(gate_unjudged_changes "$pre")"; then
    gate__say "$ticket: could not check what a review lens wrote was put back — refusing to pass this iteration"
    return 1
  fi
  [ -n "$left" ] || return 0
  gate__say "$ticket: could not undo $(gate_zone_line "$left" \
    'path(s) a review lens wrote') — refusing to pass this iteration"
  return 1
}

# Up to 20 lines of what a red branch had to say, handed as TEXT. Enough to see
# which test broke in the journal; the full picture belongs to the audit receipt.
#
# Handed, and no longer read here ([116]). This read a file of the gate's
# directory by its path, after the branch that wrote it was gone, and [94] left it
# there on a measurement: the tempting bound — the branch notes how long its output
# was, this refuses a file of another length — would accuse an ordinary project
# every morning, `proc_sweep` sending a TERM to what a command branch left running
# and not following it up ([95]). What [94] wrote of the hole was "prose in the
# morning log and in the receipt, never a colour", and it did not count the two
# readers of that receipt — the brief of the next attempt and the retro, a model in
# the chain each. A bound was the wrong question: the branch writes on a channel no
# other process can open, and the gate reads it once (`gate__fan_read`).
gate__report() {
  [ -n "$1" ] || return 0
  printf '%s' "$1" | tail -n 20 | sed 's/^/  /'
  return 0
}

# The objective branches this gate starts, in the order it starts them, one name
# per word. Named before the first of them is forked, because the fan's channels
# are opened before it ([116]).
#
# "none" is a project declaring it has no type check. Not triggered, so not part
# of the verdict — and never counted as a pass.
#
# The language gate is the fourth objective branch, and last in the fan on
# purpose: it is the cheapest of them, so the verdict string keeps reading `tests
# … typecheck … scope …` and nothing anchored on that prefix moves. Off is a
# decision a project is entitled to make ([17]), and one gate__report_lang says out
# loud every iteration rather than leaving a silent gap in the verdicts.
gate__objective_names() {
  local names='tests'
  if [ -n "${TYPECHECK_CMD:-}" ] && [ "$TYPECHECK_CMD" != none ]; then
    names="$names typecheck"
  fi
  names="$names scope"
  if lang_enabled; then
    names="$names lang"
  fi
  printf '%s\n' "$names"
}

# The gate. Green — return 0 — means every branch that was triggered came back
# green, and that is the only thing that resolves a ticket.
gate_run() {
  local ticket="$1" base="${2:-}"
  local dir names='' name pids='' rc=0 finding

  # Cleared before the first thing that can fail, so a gate that refuses to start
  # never leaves the previous iteration's tree standing for the rollback to act on.
  RALPH_GATE_VERDICTS=""
  RALPH_GATE_FAILED=""
  RALPH_GATE_SCOPE_CLASS=""
  RALPH_GATE_FRONTIER=""
  RALPH_GATE_TREE=""
  RALPH_GATE_NOTHING_DELIVERED=0
  RALPH_GATE_QUOTA=""
  RALPH_GATE_QUOTA_ONLY=0
  RALPH_GATE_FRONTIER_READ=0
  dir="$(mktemp -d "${TMPDIR:-/tmp}/ralph-gate.XXXXXX")" || return 1

  # The channel every branch of this gate answers on, opened before the first fork
  # because a branch inherits what is set before it starts and nothing after
  # ([94]). A gate that cannot open it is refused rather than run: three of the
  # four branches would come back with a colour and no second answer, and the one
  # that decides the retry budget would silently stop deciding it.
  if ! gate__notes_open "$dir"; then
    rm -rf "$dir"
    gate__say "$ticket: this gate could not open the channel its own branches answer on — ${PROC_CHANNEL_REFUSAL:-its directory could not hold one} — refusing to run it"
    return 1
  fi

  # Before the tree, so that every branch runs in a repository whose visibility is
  # the run's own and not the session's. The verdict does *not* rest on that
  # ordering, and saying so is the point: the snapshot goes through the pin either
  # way, so a file hidden by a rule written during the session is judged whether or
  # not the rule is still in place. What the restore buys is the iteration *after*
  # this one — without it, the widened frontier is what the next pin records, and a
  # single red iteration would have bought a whole night of blindness ([30]).
  RALPH_GATE_FRONTIER="$(gate_frontier)" || true
  # Said to whoever comes after, and it has one reader: the failure policy asks
  # again on the paths where nobody restored, and reads that list off its own
  # classification ([32]). Since [08] one class on that list — `budget` — can also
  # arrive from an iteration whose gate ran (a delivery session that wrote nothing,
  # and since [43] a review lens the API refused), and asking twice re-detects the
  # one movement no restore can undo, records it in the run's register a second
  # time, and charges every sibling in flight for it twice ([41]).
  RALPH_GATE_FRONTIER_READ=1

  # The tree every branch is judged on, taken once and before a single branch is
  # started. Both halves are load-bearing. *Once*, so that the scope-guard, the
  # rollback, the durable commit and — with [06] — a review lens all speak about
  # one state of the repository instead of four snapshots taken while the suite
  # ran. *Before the fan*, so that nothing the gate itself writes can be charged
  # to the session or, worse, to another ticket. Filled into RALPH_GATE_TREE here
  # rather than after the collection: a branch is a subshell, so it inherits what
  # is set before it starts and nothing that is set after.
  #
  # An unreadable tree is left empty on purpose. The scope-guard refuses to pass a
  # ticket it cannot see, which is what makes this branch red rather than absent —
  # and a branch that was never started leaves no verdict to count.
  RALPH_GATE_TREE="$(gate_tree_snapshot)" || RALPH_GATE_TREE=""
  names="$(gate__objective_names)"

  # The one verdict this gate can return without starting anything, and it is
  # returned here rather than counted as a fourth branch ([35]). Both trees are
  # already in hand — taken before the fan since [29] — so a branch would pay a
  # process for a string comparison, and would hand the aggregation a verdict that
  # can be pronounced on the spot. What it saves is the rest of the gate: an
  # iteration that delivered nothing is red whatever the project's suite would
  # have answered, so running it, and then a `claude` per lens after it, buys
  # nothing at all.
  if gate__nothing_delivered "$base" "$RALPH_GATE_TREE"; then
    RALPH_GATE_NOTHING_DELIVERED=1
    RALPH_GATE_VERDICTS=" delivery=red"
    RALPH_GATE_FAILED=" delivery"
    rc=1
    gate__say "$ticket: nothing was delivered: this iteration changed no file this gate can see, so there is nothing here to judge and nothing to commit"
    # And what the frontier of that visibility did, which no branch is left to
    # report on this path. `gate_frontier` has already put the rules back
    # above; its findings normally travel on the scope-guard's output, and a
    # session that moved an ignore rule *and* wrote nothing would otherwise leave
    # the one line naming it unprinted ([30]: a zone nobody guards gets named
    # every time round, not once in a document).
    proc_lines "${RALPH_GATE_FRONTIER:-}"
    for finding in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
      [ -n "$finding" ] || continue
      gate__say "$ticket: $finding"
    done
  elif ! gate__fan_open "$dir" "$names"; then
    # Every channel of the objective fan, opened before its first fork ([116]). A
    # gate whose branches would have nowhere to answer is refused like the one
    # whose notes could not be opened: nothing is started.
    rc=1
    gate__say "$ticket: this gate could not open the channel its $GATE_FAN_REFUSED branch would answer on — ${GATE_FAN_REFUSAL:-its directory could not hold one} — refusing to run it"
  else
    for name in $names; do
      case "$name" in
        tests)
          gate__start tests \
            gate__command_branch "the project's test command" "$TEST_CMD"
          ;;
        typecheck)
          gate__start typecheck \
            gate__command_branch "the project's type check" "$TYPECHECK_CMD"
          ;;
        scope)
          gate__start scope \
            gate__scope_guard "$ticket" "$base" "$RALPH_GATE_TREE"
          ;;
        lang)
          gate__start lang \
            lang_check "$ticket" "$base" "$RALPH_GATE_TREE"
          ;;
      esac
      pids="$pids $!"
    done

    gate__await "$pids" "$names"
    gate__aggregate "$names" || rc=1
    gate__fan_close
    gate__report_lang "$ticket"

    RALPH_GATE_SCOPE_CLASS="$(gate_noted scope class)" ||
      RALPH_GATE_SCOPE_CLASS=""

    # The judgement tier, and it is handed the objective verdict rather than
    # deciding for itself: a phase that consulted `rc` from inside would have to
    # know what this one means by it.
    gate__lens_phase "$ticket" "$base" "$dir" "$rc" || rc=1
  fi

  RALPH_GATE_VERDICTS="${RALPH_GATE_VERDICTS# }"
  RALPH_GATE_FAILED="${RALPH_GATE_FAILED# }"

  gate__log "$ticket: $RALPH_GATE_VERDICTS"
  gate__report_unguarded "$ticket"
  gate__report_frontier "$ticket"
  gate__report_changed "$ticket" "$RALPH_GATE_TREE"
  gate__notes_close
  rm -rf "$dir"
  return "$rc"
}
