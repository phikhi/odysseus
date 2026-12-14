# shellcheck shell=bash
# The tracker adapter interface.
#
# The loop never talks to a backend. It calls these operations, and the
# dispatcher routes each one to `tracker_<backend>_<op>` for the configured
# TRACKER_BACKEND. A new backend is a new lib/tracker-<name>.sh implementing
# the same operations under its own prefix — nothing here and nothing in the
# loop changes. Prefixing is also what lets every adapter be sourced at once
# without the last one silently winning.
#
#   tracker_frontier                  eligible ticket ids, min-NN first, one per line
#   tracker_ids                       every ticket id, whatever its state, min-NN
#                                     first, one per line
#   tracker_read_ticket ID            the ticket on stdout; `1` when there is
#                                     none, `2` when it could not be read
#   tracker_claim ID [OWNER]          take the ticket; non-zero if it was lost
#   tracker_unclaim ID                give it back to the frontier
#   tracker_mark_resolved ID          the gate came back green; clears the claim
#                                     and the retry counter
#   tracker_mark_escalated ID REASON  hand it to the human sink, with a reason —
#                                     or with none, when REASON is empty
#   tracker_mark_ready ID             re-inject (re-slice, human fix, wiring)
#   tracker_mark_wontfix ID           closed by a human, never to be ground
#   tracker_block_on ID DEPS          hold it until those tickets are resolved
#   tracker_bump_failures ID          count one failure; new count on stdout
#   tracker_clear_failures ID         give it its whole retry budget back
#   tracker_open_ticket SLUG TITLE    create a ticket from stdin; id on stdout
#   tracker_open_unique SLUG TITLE    the same, unless a ticket already carries
#                                     this slug; then nothing at all on stdout
#   tracker_renumber ID               give it an id no other ticket shares; the
#                                     id it now carries on stdout
#   tracker_append_note ID            append a comment from stdin
#   tracker_emit_receipt ID           write the audit receipt from stdin
#   tracker_receipt_path ID           where that receipt can be read, if it is
#                                     still there; non-zero when there is none
#   tracker_receipt_dir               the directory this backend keeps receipts
#                                     in; non-zero when it keeps them elsewhere
#   tracker_tickets_dir               the directory this backend keeps tickets
#                                     in; non-zero when it keeps them elsewhere
#   tracker_cache_open DIR            a directory of this run the backend may
#                                     keep its own state in; non-zero when it
#                                     keeps none
#   tracker_cache_prime               one reading of the tracker, taken now and
#                                     into this shell; non-zero when there is
#                                     none to take, which is never a reason to
#                                     stop
#   tracker_snapshot                  the whole tracker as it stands, opaque;
#                                     non-zero when this backend takes none
#   tracker_snapshot_moved SNAP       what moved since that snapshot, one
#                                     `outcome<TAB>name` per line
#   tracker_snapshot_restore ID SNAP  that ticket back to what the snapshot holds
#   tracker_session_rule              the rule the prompt hands a session about
#                                     this backend's tracker, in the shape
#                                     `lang_session_rules` has; non-zero when
#                                     this backend has no sentence of its own
#
# Marking is the loop's job, after the gate — never the session's.
#
# **One id per line is part of this interface and not a habit of the local
# backend** ([37]). Every consumer in the pack reads these lists line by line and
# compares whole lines, because an id is the name of a file a session — or a
# human — puts in the tracker: a backend that answered with a line of words would
# reopen four faults at once, none of which is cosmetic (a quarantine that
# announces having escalated a ticket still on the frontier, a register that
# exempts every word of an id, a scope overflow classified retryable, and a claim
# on a dead owner that is never swept). The limit of that convention is written
# down where it belongs, in `docs/frontiere-de-confiance.md`: a file name may
# contain a newline, and this transport cannot carry one.
#
# **So a backend never hands out an id carrying a newline, and it refuses out
# loud.** That is the other half of the convention, and it is a clause of this
# interface rather than a habit of one adapter ([48]). Dropping the name is not
# optional — a list carrying it breaks every consumer at once, which is the whole
# of [37]. Saying so is not optional either: a ticket nobody can reach is worse
# than a ticket nobody can grind if nothing names the file a human has to rename.
#
# **And where the voice goes, because that is the half a new backend has to be
# told.** It calls `tracker_refuse_name` below and prints no sentence of its own.
# The interface collects those names and turns them into findings of
# `tracker_preflight` — said **once**, at the start of a run and at the start of a
# drain, in `run.log` and in the journal, which are the artefacts a human reads in
# the morning. Measured on 05/09/2026, before this existed: the local backend's
# own `printf ... >&2` said it eight times on the console of an AFK run and zero
# times in `run.log`, in the audit receipt and in the playthrough, and three of its
# consumers read these lists as `$(tracker_ids 2>/dev/null)` and threw the line
# away. A `>&2` in a producer is not a channel: every consumer decides whether it
# is heard.

# **How an operation refuses, because that is the other half a new backend has to
# be told** ([71]). An operation answers a caller; it never ends one.
#
#   a refusal is a return code    non-zero, and the caller decides what it means.
#                                 `3` is taken: the dispatcher above returns it
#                                 for an operation a backend does not implement,
#                                 so a backend's own refusal starts at `1` or `2`.
#   never a shell exit            not `${N:?word}`, not `exit`, not an errexit
#                                 left to travel. Every one of those ends the
#                                 *caller's* process, and this interface has two
#                                 callers: `loop.sh` and `human-loop.sh`.
#   an empty value is a value     `mark_escalated ID ""` is a ticket in the sink
#                                 with no `Escalation:`, which is what
#                                 `capability_propose` writes and what the drain
#                                 has to be able to put back. A missing argument
#                                 is the caller bug; an empty one is a state.
#   a read has three answers      and not two, and the third is what a refusal of
#                                 `read_ticket` or `field` *is*. See below.
#
# **What a refusal of a *read* means, because one code for two facts sends a
# reader to two different places** ([82]). The clause above says *how* an
# operation refuses; this one says what the refusal of `read_ticket` and `field`
# means, and it belongs here rather than to whichever adapter was read last:
#
#   0 and the value   read. An empty value is a value here too, and it is how a
#                     ticket that carries no such field answers: a
#                     `Write-surface:` line that is not there, or is there with
#                     nothing after it, is a ticket that declared nothing, which
#                     is a fact — the fail-safe built on that fact is the
#                     caller's ([14], `router_may_reinject`).
#   1                 **an answer**: there is no such ticket. The id names
#                     nothing this tracker holds, which is also what an id no
#                     backend can address comes back as ([48]).
#   2                 **a refusal**: the backend could not tell. It reached no
#                     tracker, or the tracker would not answer.
#
# Every other non-zero code is read as `2` by this pack, `3` included — that one
# is the dispatcher's, for an operation a backend does not implement, and a
# caller that got it could not tell either.
#
# **What the missing third answer cost, measured rather than argued** (the pass of
# 10/09/2026, Q1a–Q1d). Under a tracker this pack refuses to list — a remote one
# that does not end within `FORGE_PAGES` — `tracker_field 1-alpha Status` on a
# ticket that exists and `tracker_field 999-nothing Status` on one that does not
# both answered `1` with an empty value. Twenty-eight sites read a field in this
# pack and all but one collapsed the two into the empty string (`|| status=''`,
# `2>/dev/null || true`, `[ "$(...)" = x ]`); three of them decide something on
# it, and all three decided it the wrong way round. The scope-guard judged a
# session against an empty write-surface, so the one path its ticket declares was
# outside its own surface. A lens gated on `Tags:` did not see a ticket carrying
# the tag. And the drain pinned an empty `Escalation:`, then accused the routed
# session of having written what the tracker simply ended up answering. The
# precedent was two lines away the whole time: `gate__surface_owner` has read the
# refusal of `ids` since [18] and answers `2`, which its caller escalates instead
# of retrying.
#
# **And this is also what a backend must not be made to invent.** The local
# backend has two refusals and both are *answers*: the file is not there, and the
# id is ambiguous (`tracker_local__path`, [27], [48]). It answers `1` for both, it
# is right to — an ambiguous id resolves to no ticket, which is the answer and not
# an uncertainty about the tracker — and asking it for a third state would be
# asking it to report one it has no way to be in. The obligation runs the other
# way — a backend that **cannot** tell says so, and a backend that knows there is
# nothing there answers.
#
# This is written here rather than left to each adapter because the price is paid
# one entry point over. The drain is the caller that costs the most: it has no
# iteration subshell and no `proc_collect` between it and these operations —
# exactly because [67] removed the last one, for the sound reason that a report
# written in a command substitution dies with it. Measured on the code delivered
# by [67]: `tracker_local_mark_escalated` refusing an empty reason by `${2:?}`
# ended the drain in the middle of putting a neighbour back, and the drain exited
# `0`, which its header documents as an emptied sink.
#
# What holds it: nothing on this side, and that is stated rather than implied. A
# backend is a file a project installs, and no test of this pack can read one that
# does not exist yet. What exists is the other end — `human-loop.sh` refuses to
# exit `0` from anywhere but its own last line, so a backend that breaks this
# clause costs a human a wrong diagnosis and never a false "everything was
# drained". `docs/frontiere-de-confiance.md` carries the row.

# The names this process has already put in front of a human, one per line. See
# `tracker_finding_said`.
#
# Unconditional since [89]: this is what *silences* the fallback of a finding
# ([64]), so a value inherited from a shell is a finding a human never sees.
RALPH_TRACKER_SAID=''

tracker__dispatch() {
  local op="$1"
  shift
  local backend="${TRACKER_BACKEND:-local}"
  local fn="tracker_${backend}_${op}"
  local out rc=0
  if ! declare -f "$fn" >/dev/null 2>&1; then
    printf 'tracker: backend "%s" does not implement %s\n' "$backend" "$op" >&2
    return 3
  fi
  case "$op" in
    # The four reads, and the one write that is not a write *of a ticket* ([10]).
    # The criterion this list is read against is not "does it touch the disk" but
    # the question the register answers: did the loop itself write the ticket a
    # guard over `issues/` is about to compare ([31] — derive the list from its
    # criterion, not from the operations that happen to exist). `emit_receipt`
    # writes a document *about* a ticket, under `receipts/`, which no snapshot of
    # `issues/` will ever see; noting it would hand the restore and the quarantine
    # an id to skip for a file they do not look at, and the skip would land on
    # whichever sibling iteration was in flight at the time.
    frontier | ids | read_ticket | field | receipt_path | receipt_dir | tickets_dir | session_rule | emit_receipt | sidecar_path | sidecar_witness | sidecar_drift | cache_open | cache_prime | snapshot | snapshot_moved)
      "$fn" "$@"
      ;;
    open_ticket | open_unique | renumber)
      # The operations whose *answer* is an id, and the register wants the id a
      # guard will meet in `issues/` rather than the argument. The two openings
      # take a slug, so noting the argument wrote a line naming no ticket at all
      # — a nuisance while only the restore read the register ([13]), and wrong
      # the moment the quarantine reads it ([42]): the one thing it asks is
      # whether an id that appeared is the loop's own creation. `renumber` needs
      # both, because it moves a file: the number that stopped existing and the
      # one that now does. An `open_unique` that opened nothing answers nothing,
      # and `tracker__note_write` writes no line for an empty id — which is right:
      # a creation that did not happen is not a write to exempt.
      case "$op" in
        open_ticket | open_unique) tracker__census "$op" ;;
        *)
          tracker__census "$op" "${1:-}"
          tracker__note_write "${1:-}"
          ;;
      esac
      out="$("$fn" "$@")" || rc=$?
      [ -z "$out" ] || printf '%s\n' "$out"
      tracker__note_write "$out"
      return "$rc"
      ;;
    *)
      # Every write of the loop is held before it and followed after it, in the
      # shell that persists ([115]); this is where one that was not gets said.
      tracker__census "$op" "${1:-}"
      tracker__note_write "${1:-}"
      "$fn" "$@"
      ;;
  esac
}

# ── what the loop itself wrote, and when ─────────────────────────────────────
#
# The register [13] needed, and it is here rather than in the loop because this is
# the one place every tracker write goes through — a second list kept beside the
# call sites would be the [25] defect again, wrong the first time somebody adds an
# operation.
#
# What it is for. `failures_protect_tracker` ([21]) compares two tree objects of
# the whole tickets directory around one session and restores whatever moved. With
# one iteration in flight that is exactly "what the session wrote"; with two, the
# loop *legitimately* writes in `issues/` inside another iteration's window — a
# sibling's claim, its retry counter, its marking — and the first iteration to come
# back would restore them. Probed while delivering [13], and it is not theoretical:
# two disjoint tickets ground in parallel came out with one resolved and the other
# stuck `claimed`, its own marking undone by its neighbour's guard.
#
# So the guard is told which paths are **not the session's doing**, by id. It is
# the same pattern as `gate_is_bookkeeping` — one definition of "this is the loop's
# own work", read by the control that would otherwise judge it — applied to time
# rather than to path.
#
# **Every guard over `issues/` reads this, and that took a second ticket** ([42]).
# [13] wired the producer to one consumer: `failures_protect_tracker` as the loop
# calls it, and neither `failures_quarantine_strays` nor the same guard as
# `failures_reslice` calls it. Above `MAX_PARALLEL=1` the two undo each other — a
# re-slice restores a sibling's marking, a sibling quarantines the tickets a
# re-slice just created. The question a shared definition answers is never "where
# is the source" but "who reads it, and who should have": the guards ask
# `failures__register_since`, which asks here, and a third guard inherits the answer
# instead of keeping a list beside it.
#
# A file and not a variable, because the writers are different shells: the pilot
# claims, an iteration marks, and a value written in one is not visible in the
# other. It lives in `$TMPDIR` for the reason the ignore pin does ([30]): out of
# the tree, so no write-surface reaches it and no `git clean` takes it. One
# `printf` of one short line under `>>` is a single append and needs no lock.
#
# The *name* of that file travels by plain shell inheritance and is never
# exported, which is the correction [40] made to the sentence above. Both halves
# are needed and they are not the same half: a file, because these shells cannot
# see each other's variables; unexported, because every one of them is a
# descendant of the pilot and none of them needs an environment entry to get the
# path. The only process that an `export` ever reached was `claude` — and a
# session that is told this path appends its own id and walks straight past
# `failures_protect_tracker`. What keeps a secret is not where it lives but who
# is told its name.
#
# **And that sentence covers the telling, not the finding** ([80]). A session that
# globs `$TMPDIR` reads this file without being told anything, so the register is
# not a channel a session cannot write — it is one whose entries buy as little as
# they can be made to buy. Two clauses, both in `failures.sh` where the guards
# are: an entry naming the iteration's **own** ticket exempts nothing, and the
# register is not consulted at all by a run that can have no sibling in flight.
# Above `MAX_PARALLEL=1` a forged line still shields a *sibling's* ticket from the
# restore and a ticket a session created from the quarantine; that is written down
# in `docs/frontiere-de-confiance.md` and is not fixed here.
#
# Everything but the four read operations counts as a write, derived from the list
# rather than from the operations that happen to write today: an adapter that grows
# an operation must not be able to slip past this by being forgotten ([31] — read
# the list against its criterion, not against the cases that prompted it).
tracker__note_write() {
  local id="$1"
  [ -n "$id" ] || return 0
  [ -n "${RALPH_TRACKER_LOG:-}" ] || return 0
  printf '%s\n' "$id" >>"$RALPH_TRACKER_LOG" 2>/dev/null || true
  return 0
}

# Where the register stands now. An iteration takes this *before* it snapshots the
# tickets, so anything appended between the two is excluded rather than missed:
# over-excluding is a ticket the guard leaves alone, under-excluding is a
# sibling's claim destroyed.
tracker_write_mark() {
  [ -n "${RALPH_TRACKER_LOG:-}" ] && [ -f "$RALPH_TRACKER_LOG" ] || {
    printf '0\n'
    return 0
  }
  awk 'END { print NR + 0 }' "$RALPH_TRACKER_LOG"
}

# The ids the loop wrote since that mark, one per line — the pack's list
# convention since [33], and here for the reason [37] gives one layer up: an id is
# a **file name a session chooses**, so a fence of words answers "is this id in the
# register" by comparing something that is not an id. The register is written one
# id per line by `tracker__note_write`; joining those lines back with spaces threw
# that away and the reader compared `*" $id "*` against it, so an id carrying a
# space exempted every one of its own words. Reachable, and it is a quarantine
# bypass rather than a cosmetic one: the loop claims `99-my ticket.md` — a name a
# human may perfectly well give a ticket — the register fence reads ` 99-my ticket `,
# and a session that then writes itself `99-my.md` with the write-surface it likes
# is exempted by `failures__in_list` and walks onto the frontier (probed, s2b).
tracker_writes_since() {
  local mark="${1:-0}"
  [ -n "${RALPH_TRACKER_LOG:-}" ] && [ -f "$RALPH_TRACKER_LOG" ] || return 0
  awk -v m="$mark" 'NR > m' "$RALPH_TRACKER_LOG"
}

tracker_frontier() { tracker__dispatch frontier "$@"; }
tracker_ids() { tracker__dispatch ids "$@"; }
# The ticket on stdout. One of the two reads whose refusal has two meanings and
# three codes — see "what a refusal of a *read* means" at the top of this file
# ([82]). A body read as empty is a ticket with nothing in it, and a caller that
# takes one on a refusal digests the empty string: `router__ticket_digest` did,
# and a digest of nothing is a body that changed under whoever was last in the
# tree.
tracker_read_ticket() { tracker__dispatch read_ticket "$@"; }
tracker_claim() { tracker__dispatch claim "$@"; }
tracker_unclaim() { tracker__dispatch unclaim "$@"; }
tracker_mark_resolved() { tracker__dispatch mark_resolved "$@"; }
tracker_mark_escalated() { tracker__dispatch mark_escalated "$@"; }
tracker_mark_ready() { tracker__dispatch mark_ready "$@"; }
# Closed by a human, and only ever by a human ([16]). It is a state the local
# backend already names and no producer ever wrote: a drain that could only
# re-inject is not a drain, and a request the loop opened for itself — a rule the
# retro asked for, a capability [15] refused to build — has to be refusable
# somewhere. Nothing on the AFK path calls it, which is the point.
tracker_mark_wontfix() { tracker__dispatch mark_wontfix "$@"; }
tracker_block_on() { tracker__dispatch block_on "$@"; }
tracker_bump_failures() { tracker__dispatch bump_failures "$@"; }
# The counter back to zero without going through `resolved`, and the operation
# exists because the *decision* to clear it is not the backend's ([26] left it to
# each re-injection path, and [16] is the first one to take it).
#
# An operation and not a caller writing the field, for the reason every write in
# this interface is one: it goes through the dispatcher, so it lands in the
# register the two guards over `issues/` read ([13], [42]), and a backend that
# stores the retry budget somewhere other than a ticket field owes it an answer
# instead of inheriting one that happens to work on markdown.
tracker_clear_failures() { tracker__dispatch clear_failures "$@"; }
tracker_open_ticket() { tracker__dispatch open_ticket "$@"; }
# "Open this, unless one carrying the slug is already there." An operation and not
# a caller reading `tracker_ids` first, because the read and the write have to be
# on the same side of whatever serialises creation — a caller that looks and then
# opens has the race of [47] by its other end, and two proposals in flight both
# find nothing and both open. A backend whose creation is not serialised owes this
# question its own answer rather than inheriting one: unimplemented is a loud
# refusal here (`does not implement open_unique`), which is the outcome to prefer
# over a duplicate nobody notices.
tracker_open_unique() { tracker__dispatch open_unique "$@"; }
# Only the quarantine calls this, and only on what a session added. A backend
# whose ids cannot collide — one numbered server-side — returns the id unchanged
# and is done; it still owes its own ticket an answer to the question underneath
# ([27]): what does `tracker_ids` do when two tickets claim one identifier.
tracker_renumber() { tracker__dispatch renumber "$@"; }
tracker_append_note() { tracker__dispatch append_note "$@"; }
tracker_emit_receipt() { tracker__dispatch emit_receipt "$@"; }
# Where the receipt for this ticket can be read, if it is still there — a read,
# and therefore not noted in the register.
#
# It exists because the human sink is the receipt's reader ([10]) and the reader
# must not know how a backend stores one: on the local backend it is a file under
# `receipts/<feature>/`, on a remote one it is the pull request the loop opened.
# A drain that built the path itself would be a second author for that layout,
# wrong the first time a backend keeps receipts anywhere else — and it would
# answer "no receipt" on every backend that does not use files, which reads as
# "nothing was written about this ticket".
tracker_receipt_path() { tracker__dispatch receipt_path "$@"; }
# Where a backend keeps receipts, as a directory, or a refusal when it does not
# keep them in one — the pull request of a remote backend is not a path anybody
# can walk. A read, and therefore not noted in the register either.
#
# The one caller is the witness [70] takes before a run's first session, and it
# needs what `receipt_path` cannot give: the receipt of an id that does not exist
# yet, and every file under the directory rather than the ones a ticket names. A
# forgery under a name no ticket carries is exactly the kind of thing this exists
# to see, so a per-id question would have been narrower than its own criterion
# ([31], [45]).
#
# **A backend that refuses here is a backend whose receipts nothing witnesses**,
# and the run says so once rather than going quiet: see `forensic_uncovered`, and
# [18], which owes the question what attests the provenance of a receipt that is
# a pull request.
tracker_receipt_dir() { tracker__dispatch receipt_dir "$@"; }
# Where a backend keeps its **tickets**, as a directory, or a refusal when it does
# not keep them in one — the issues of a remote backend live on a service and are
# a path in no tree at all. A read, and therefore not noted in the register.
#
# It is here for the reason `receipt_dir` is, one zone over ([18] on [21]): the
# guard over the tracker used to compose this path itself, which made `failures.sh`
# a second author for a layout only the adapter knows — and on a backend that keeps
# no tickets in this tree the pathspec matched nothing, both snapshots were the
# empty tree, and the guard **returned zero without a word** about a tracker nobody
# had looked at. A silent vouch is the shape of false green this pack exists to
# refuse.
#
# **And the guard no longer asks this at all** ([73]): a snapshot is an operation
# of its own, opaque to every caller, so a backend whose tickets are issues is
# guarded without ever answering here. What is left asking is the question this
# really is — *which directory of this repository holds tickets* — and its one
# reader is a zone of the tree rather than a guard over the tracker:
# `gate__guard_paths`, which walks it for the exclusion guards a run leaves
# behind. A refusal is still an answer, and it no longer means the tracker is
# unguarded.
tracker_tickets_dir() { tracker__dispatch tickets_dir "$@"; }

# ── the local facts a backend keeps about tickets, in this tree ──────────────
#
# A third zone of the same family as the two above, and the one that had no
# question ([77]). A backend whose tickets live on a service still has to answer
# `Claimed:` in the shape `claim.sh` reads, and a pid means nothing on another
# host — so it keeps the liveness of a claim, and whatever else only this machine
# knows, in a file of this repository. That file is in `.scratch/<feature>/`,
# which `gate_is_bookkeeping` takes out of the scope-guard, which
# `failures_protect_tracker` does not restore, and which the witness of [70] does
# not know: what a session appends there decides who holds a ticket and which URL
# a human is sent to read.
#
# Three operations, all reads as far as the register of [13] is concerned — none
# of them writes a ticket:
#
#   sidecar_path       where those records are, so the human sink can name the
#                      file under the URL it shows. A refusal means this backend
#                      keeps no such file, and every caller reads it that way.
#   sidecar_witness D  the run's own copy of them, into the run's witness
#                      directory, before its first session exists. A backend that
#                      answers `sidecar_path` and refuses here is a run whose
#                      tracker's liveness nothing holds a copy of, and
#                      `forensic_witness` says so.
#   sidecar_drift D    what moved under that copy, `subject<TAB>outcome<TAB>message`
#                      — the shape `capability_drift`, `gate_path_drift` and
#                      `forensic_drift` already use. Silent when nothing did.
#
# **A backend that refuses `sidecar_path` is saying it keeps no local fact about a
# ticket outside the ticket**, which is what the local backend says: its claim is
# a field of the ticket file, restored around every session by [21]. The one
# thing it keeps beside a ticket is an exclusion guard, which is not a record —
# `gate__stale_guards` counts those, in both of the directories a backend of this
# pack puts one in.
tracker_sidecar_path() { tracker__dispatch sidecar_path "$@"; }
tracker_sidecar_witness() { tracker__dispatch sidecar_witness "$@"; }
tracker_sidecar_drift() { tracker__dispatch sidecar_drift "$@"; }

# ── what a backend may keep for the length of one run ────────────────────────
#
# The fourth zone of the same family, and the one that is about **cost** rather
# than about what a session can write ([75]). A backend whose tickets live on a
# service answers every read of this interface over the network, and this pack
# reads a tracker the way a shell reads anything — through a command
# substitution, which is a fork. So a caller that asks six questions about forty
# tickets asks the service two hundred and forty times, and the drain does that
# once per ticket it offers a human ([58], [61]).
#
# Two operations, both reads as far as the register of [13] is concerned — neither
# writes a ticket:
#
#   cache_open D       a directory of this run the backend may keep its own state
#                      in, handed in the way `sidecar_witness` is handed one and
#                      for the same reason: which temporary directory belongs to
#                      a run is the entry point's question. Taken once, after the
#                      locks and before the first session exists. A refusal means
#                      this backend keeps nothing of the sort — which is what the
#                      local backend says, its tracker being a directory of files
#                      this machine reads for nothing.
#   cache_prime        one reading of the tracker, taken **now**, into the calling
#                      shell, so that the substitutions that shell is about to
#                      fork are served from it.
#
# **A refusal of either is never a reason to stop**, and that is the one clause a
# caller has to know. The two refusals a caller cannot tell apart — a backend that
# keeps no such reading, and a tracker that would not answer — are the same
# instruction here: carry on and read the tracker the way this pack read it before
# [75]. The second one is not swallowed by that: the read that follows asks again
# and says what it could not do, in the sentence that belongs to it ([64] — a
# refusal said twice is a refusal a human learns to skip).
#
# **And neither call is one an entry point may skip on a hunch.** Every entry
# point that opens one of these has two moments where a reading taken earlier
# would be wrong, and it has to name **its own**: the drain is sequential and a
# run has iterations in flight, so the two are not the same two. The drain's are
# the top of a ticket and the return of the session it just opened. The run's are
# the top of a *pass* — its frontier is a scan with no memory ([04]), and its
# pilot collects, sweeps, scans and claims out of forks of one shell — and the
# return of a session, which happens in the **iteration** and never in the pilot,
# because a fork hands nothing back to the shell that forked it ([83], [84]).
#
# **And the clause is no longer this paragraph**, which is what [84] found out
# about it: `loop.sh` took the register — so the cost of feeding it at every write
# this run makes — and took no reading at all for a month, and an AFK night paid
# that invalidation for three percent of what it buys. `test/tracker-remote.bats`
# derives the entry points from the pack itself and fails on one that opens
# without ever priming.
tracker_cache_open() { tracker__dispatch cache_open "$@"; }
tracker_cache_prime() { tracker__dispatch cache_prime "$@"; }

# ── what a session wrote in the tracker, put back ────────────────────────────
#
# The fifth zone of the same family, and the one that is a **control** rather than
# a witness ([73] on [21], [18]). `failures_protect_tracker` takes the tracker as
# it stands before a session, compares it when that session returns and puts back
# what moved — which is what makes the write-surface the scope-guard judges
# against the contract as it stood at spawn time, and not one the session has
# just written for itself. It used to be written against two git tree objects of a directory,
# so on a backend whose tickets are not files in this tree the pathspec matched
# nothing, both trees were the empty tree, and the guard **vouched for a tracker
# nobody had looked at**. [18] turned that silence into a sentence; what is here
# is the other half — the transport is asked of the backend, the way the path
# already was.
#
# Three operations. The first two are reads as far as the register of [13] is
# concerned; the third writes a ticket and is noted like every other write:
#
#   snapshot            the whole tracker as this backend can take it **now**, on
#                       stdout and opaque to every caller — a git tree object on
#                       one backend, a listing on another. Non-zero means this
#                       backend takes none, which is a backend whose tracker
#                       nothing here guards: `forensic_uncovered` says so once a
#                       run and the guard passes rather than refusing (see below).
#   snapshot_moved SNAP what moved since SNAP, one `outcome<TAB>name` per line and
#                       nothing at all when nothing did. Three answers, the ones
#                       this interface already gives a read ([82]):
#                         0  and the records
#                         1  this backend takes no snapshot — there is nothing to
#                            compare, and that is an answer rather than a failure
#                         2  it does, and it could not tell what moved
#   snapshot_restore ID SNAP   that ticket back to what SNAP holds. Non-zero when
#                       it could not, and the caller says so and refuses the
#                       green: a guard that cannot see does not pass.
#
# **The four outcomes, because they are the vocabulary and not one backend's
# statuses.** A backend answers in these words whatever its storage is, and a
# caller acts on each of them differently — the local backend's `A`/`D`/`M` and
# its non-ticket transients are mapped onto them rather than leaking through:
#
#   edited <id>     a ticket that changed and that this backend can be asked to
#                   put back. The only one that leads to a write.
#   added <id>      a ticket that was not in the snapshot. Left exactly where it
#                   is: it belongs to the quarantine, which hands it to a human,
#                   and deleting it here would destroy the only copy of what it
#                   asked for ([21], [27]).
#   other <name>    something moved in this backend's storage that is not a
#                   ticket ([49]). Left, named, and not fatal on its own — the
#                   pack's own transients live beside the tickets of the local
#                   backend, and a lock put back is a ticket no iteration can
#                   claim again.
#   blind <name>    something moved under a name this backend cannot address
#                   ([39], [48]). Nothing can be put back for it, and the
#                   iteration cannot be green: a guard that cannot see does not
#                   pass.
#
# **Why a refusal of `snapshot` is zero and not red**, written here because the
# ticket that opened it left both doors open. Refusing on every window would make
# every iteration of such a backend red, which trades a false green for no green
# at all — the backend would be unusable rather than honest. So the posture is
# [70]'s for the zones nothing in this pack guards: it does not prevent, it does
# not restore, and the run says so **once**, at startup, in `forensic_uncovered`.
# What that leaves is a row of `docs/frontiere-de-confiance.md` and not a silence.
#
# **And the register is the caller's business and never the backend's.** Which
# ids the loop itself wrote inside the window ([13], [42]) is a fact about the
# loop, not about a transport: `snapshot_moved` names everything that moved, and
# `failures_protect_tracker` is the one place that decides what not to touch.
tracker_snapshot() { tracker__dispatch snapshot "$@"; }
tracker_snapshot_moved() { tracker__dispatch snapshot_moved "$@"; }
# The id first and the snapshot second, and the order is load-bearing rather than
# a style: `tracker__dispatch` notes `$1` in the register of [13], so a snapshot
# passed first would write a whole listing into it as though it were an id, and
# the entry naming the ticket this put back would never be written at all.
tracker_snapshot_restore() { tracker__dispatch snapshot_restore "$@"; }

# ── the rule handed to a session, next to the control that keeps it ──────────
#
# [17]'s shape, generalised by [88]. `$(lang_session_rules)` has put the language
# rules of the prompt in the module that checks them since [17]; this is the same
# operation for the tracker, and the perimeter is the **backend's** rather than
# this interface's — a tracker whose tickets are issues has no index of this
# repository for anything to be taken out of, and the pathspec the local backend
# de-indexes is a fact about how that one backend stores tickets.
#
# **What a backend that answers nothing gets, and why it is not a silence.** The
# prompt has to carry a rule about the tracker whatever the backend is: dropping
# the line would hand a session no sentence at all, which is worse than a narrow
# one. So what is printed here is the half this *interface* owes on every backend
# since [73] — the tickets are snapshotted before a session starts and whatever
# moved is put back — followed by the admission that the other half, what of the
# tracker lives in this repository, is a sentence this backend does not answer.
#
# **No backend this pack ships takes that branch, and a test refuses one that
# would** ([18]): every operation routed here is answered by all three, which is
# what makes a refusal mean "a project brought its own backend" rather than "we
# forgot one". It is still reachable, and it is still the right answer — a
# project's own adapter is exactly the reader who has not written the sentence
# yet, and it gets the half that is true of any backend of this interface instead
# of nothing.
#
# The dispatcher's own `does not implement` line is dropped rather than printed,
# for the reason `tracker_tickets_dir`'s callers drop it: a refusal that is a
# legitimate answer is not a finding, and this one would be printed once per
# iteration for the whole of a run.
tracker_session_rule() {
  local rule
  rule="$(tracker__dispatch session_rule 2>/dev/null)" || rule=''
  if [ -n "$rule" ]; then
    printf '%s\n' "$rule"
    return 0
  fi
  printf '%s\n' \
    "- Do not change the ticket's status, and do not edit any ticket at all." \
    '  The loop marks them, after the gate. Both are checked, not just asked: the' \
    '  tickets are snapshotted before this session starts, any ticket that moved is' \
    '  put back from that snapshot, and an iteration that edited one cannot be green.' \
    '- What of its tracker the `'"${TRACKER_BACKEND:-local}"'` backend keeps in this' \
    '  repository, and what staging it would cost, is a sentence it does not answer.' \
    "  Nothing here tells you, so treat the whole of it as somebody else's."
}

# Read one field of a ticket. Not part of the seven operations, but every
# backend needs it and the loop reads Failures:/Escalation:/Write-surface:.
#
# The other read whose refusal has two meanings and three codes: `0` and the
# value — a field the ticket does not carry included — `1` for "there is no such
# ticket", `2` for "I could not tell" —
# see "what a refusal of a *read* means" at the top of this file ([82]). The
# distinction is not decoration on three of this pack's callers: a
# `Write-surface:` nobody could read is not an empty perimeter, a `Tags:` nobody
# could read is not a ticket without the tag, and an `Escalation:` nobody could
# read is not a field a session emptied.
#
# Two fields carry an obligation the dispatcher cannot enforce, so they are written
# down here rather than left to whichever backend was read last.
#
# `Failures:` is a budget, not a history: `mark_resolved` clears it. A backend that
# keeps it re-creates [26]'s defect — a counter cumulative over the ticket's whole
# life, escalating `failed-impl` a ticket that was delivered green twice. Where it
# is *not* cleared is a decision each re-injection path owes its own ticket:
# `mark_ready` keeps it today, so a re-injected ticket is escalated on its first
# attempt (owned by [16] for the human sink, [11] for the wiring loop).
#
# One field's *shape* is part of this interface rather than a detail of the
# backend that writes it: `Claimed` reads `owner=<who> at=<iso8601>`, because the
# liveness policy (lib/claim.sh) is backend-agnostic and single-machine — it has
# to know who to ping and when the claim was taken. A remote backend stores the
# claim as an assignee and keeps liveness in a local sidecar (spec §152); it
# still has to render those two facts here. An owner not shaped `pid:<n>` is
# judged by CLAIM_TTL alone, so a backend that renders one is saying "do not ping
# this, wait it out" — and, since [26], "and do not charge the ticket a retry for
# having waited". The two go together: an owner the pack never pinged is not
# evidence that an attempt failed.
tracker_field() { tracker__dispatch field "$@"; }

# ── the state of a ticket, as a decision reads it ────────────────────────────
#
# One line per ticket — `status<TAB>escalation<TAB>failures<TAB>blocked<TAB>
# surface<TAB>digest<TAB>id` — with the id last and never first, for the reason
# `router_sink` puts the id after the field it sorts on ([37]): an id is a file
# name a session chooses, so everything past the sixth tab is the id, tabs
# included, and only the fields this pack reads by position come before it, each
# one flattened.
#
# The drain's baseline since [58]/[61], which lived in `router.sh` as
# `router__tracker_state` until the AFK run needed one of its own ([115]): a `__`
# name with a second caller is a public one, and the second caller is not in
# `router.sh`. `Write-surface` joined the four fields on the way. The digest
# already moved when it did, but the contract the scope-guard judges is the
# field the run's pin exists for, and a line saying "it reads differently" is
# not one a human can act on.
#
# Every read goes through the dispatcher, so this is the same line on every
# backend, and its refusal is [82]'s: non-zero when any one of the six could not
# be read, and the caller pins nothing. A baseline is whole or it is not a
# baseline — one field filled in with the empty string on a refusal is a ticket
# that reads as emptied by whoever was last in the tree.

# One value on one line, whatever a session put in it.
#
# The positional reads above are only sound if a value cannot carry the
# separator, and three of these fields are values anybody can write. Flattened
# rather than trusted: a tab in `Blocked by:` would otherwise shift every column
# after it and the id would come out of the wrong place. Nothing is lost — the
# digest is taken on the ticket as it is, so an edit that is *only* whitespace
# still moves it. Without a fork and not through `tr`: the run's pin reads six of
# these per ticket per comparison, and a fork each is the whole of its cost.
#
# **A run of tabs and newlines is one space, and there is none at either end**
# ([126]). It was one space per separator, by a substitution per separator — and
# bash 3.2 pays each occurrence of a substitution by the length of the value: ten
# thousand tabs in one field took 64 s, at every reading of that ticket, the run's
# pin taken included (`sondes/triage-126/q5`). Split on them and joined on a space
# instead, which is linear; nothing a judge decides on is lost, for the reason
# above. The router compares a value flattened here with a value the pin flattened,
# and both come out of this one function — which is the only reason two readings
# of the same field agree.
tracker_flat() {
  local flat
  tracker__flatten flat "${1:-}"
  printf '%s' "$flat"
}

# VALUE flattened into the caller's NAME. The locals start with two underscores
# because NAME is the caller's (`proc_split`'s reason); `set -f` because a split
# word is also a glob, and a `*` in a field is a `*`.
tracker__flatten() {
  local IFS=$'\t\n' __parts
  set -f
  __parts=($2)
  set +f
  IFS=' '
  printf -v "$1" '%s' "${__parts[*]-}"
}

# The whole of one ticket, as a digest, so that everything nobody named by field
# is still noticed.
#
# `cksum` for the reason every other digest in this pack uses it ([15], [30]): it
# is arithmetic on bytes and it is on the PATH the preflight witnesses. It is
# not hard to forge, and what that costs is written where it is paid: a decision
# that reads the pin reads the pinned *fields*, never this number ([117]).
#
# Non-zero when the ticket could not be read, and never a digest of the empty
# string ([82]). The read has three answers and a pipeline has one status — its
# last command's — so a tracker that would not answer used to hand this nothing
# and get back the perfectly good digest of nothing, which is a body that
# changed under whoever was last in the tree. A ticket that is genuinely not
# there is the other answer and keeps its digest of nothing: every caller asks
# the list of ids before it asks whether a ticket is gone.
tracker_digest() {
  local id="${1:-}" body rc=0
  [ -n "$id" ] || return 2
  body="$(tracker_read_ticket "$id" 2>/dev/null)" || rc=$?
  case "$rc" in
    0 | 1) ;;
    *) return 1 ;;
  esac
  printf '%s\n' "$body" | cksum | awk '{ print $1 "." $2 }'
}

# One field, or a refusal: `0` and `1` are both values here — a field the ticket
# does not carry, a ticket that is not there — and anything else is "nothing
# here could tell" ([82]).
tracker__known() {
  local value rc=0
  value="$(tracker_field "$1" "$2" 2>/dev/null)" || rc=$?
  case "$rc" in
    0 | 1) ;;
    *) return 1 ;;
  esac
  printf '%s' "$value"
}

# The state line of one ticket.
tracker_state_of() {
  local id="${1:-}" status escalation failures blocked surface digest
  [ -n "$id" ] || return 1
  tracker__state_values "$id" status escalation failures blocked surface digest || return 1
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$status" "$escalation" "$failures" \
    "$blocked" "$surface" "$digest" "$id"
}

# The six values of a state line, read through the dispatcher and each flattened,
# into the caller's names: STATUS ESCALATION FAILURES BLOCKED SURFACE DIGEST. Non-zero
# when any one of them could not be read ([82]).
tracker__state_values() {
  local __id="$1" __v
  __v="$(tracker__known "$__id" Status)" || return 1
  tracker__flatten "$2" "$__v"
  __v="$(tracker__known "$__id" Escalation)" || return 1
  tracker__flatten "$3" "$__v"
  __v="$(tracker__known "$__id" Failures)" || return 1
  tracker__flatten "$4" "$__v"
  __v="$(tracker__known "$__id" 'Blocked by')" || return 1
  tracker__flatten "$5" "$__v"
  __v="$(tracker__known "$__id" 'Write-surface')" || return 1
  tracker__flatten "$6" "$__v"
  __v="$(tracker_digest "$__id")" || return 1
  printf -v "$7" '%s' "$__v"
}

# Every ticket's state line, in the order the backend lists them. The list itself
# is refused rather than read as empty ([59], [18]): a tracker that would not
# list its tickets gave an empty baseline, which pins as "no tickets" — and every
# ticket afterwards reads as one that appeared.
tracker_state() {
  local ids id
  ids="$(tracker_ids)" || return 1
  proc_lines "$ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$id" ] || continue
    tracker_state_of "$id" || return 1
  done
  return 0
}

# ── the tracker this run judges, pinned once ([115]) ─────────────────────────
#
# The snapshot of [21] is taken before a session and put back after it, so it
# holds what a session writes **during its window** and nothing of what is
# written **between two**. Measured by the pass of 28/11/2026: a process left
# behind by one session rewrote the `Write-surface:` of the next ticket after the
# first window closed and before the second opened, and the second ticket was
# judged against `*`, folded and resolved without a word (O2); a `Status:
# resolved` written the same way took a ticket nobody had attempted off the
# frontier for good (O3). The drain had the missing shape the whole time —
# `router_pin` — and the AFK run never had a pin wider than one session.
#
# So the run takes one, once, in the pilot: every ticket's state line, and the
# snapshot that holds them, in variables of the pilot that every iteration
# inherits at the fork and no session is ever handed. Never a file: a file under
# `$TMPDIR` is one a session enumerates ([80]).
#
# What keeps it true is two operations and one rule.
#
#   hold IDS    before the loop writes a ticket: what it says now is compared to
#               what this run pinned, and a divergence is put back — from the
#               snapshot that holds the pinned state, by the verb of [73], which
#               invents nothing — and said, field by field, both values cited.
#               Before and not after, because every write of an adapter is a
#               read, a change and a write: the loop's own write would otherwise
#               carry somebody else's edit into what it then pins as its own.
#   follow IDS  after the loop wrote them: they are read again, one snapshot is
#               taken that holds them, and the pin follows. The ids the loop
#               itself created ride in it too, and nothing else does.
#
#   The rule: **nothing but a session runs between a hold and its follow**, and
#   no session either. What a process writes in between is absorbed — a race on
#   a write of the loop, milliseconds wide, and never a window. A bracket that
#   spanned a session would turn the race back into the window this closes, so
#   the brackets are where the writes are and nowhere wider: the re-slice holds
#   its parent after its planning session, the retro around each proposal after
#   its own session.
#
# **Why the brackets are at the call sites and the dispatcher only counts them.**
# The dispatcher is the one place every write goes through, and it was the place
# the triage of this ticket chose. It cannot be the place a write is *followed*:
# a fork hands nothing back but what it prints, and a third of the loop's writes
# happen in one — `count="$(tracker_bump_failures …)"`, `printf … |
# tracker_append_note` — so a pin refreshed in there dies with the subshell, and
# the next hold, in the shell that forked it, reads the loop's own bump as
# somebody else's edit and puts it back. Measured on the first draft. So the
# hold and the follow are in the shell that persists — the pilot, or the
# iteration — and the dispatcher keeps the half it can keep: every write of the
# loop that is not inside a bracket, or that touches a pinned ticket the bracket
# did not hold, is **said** (`tracker__census`). A write said there is one the pin
# will not follow, and the next comparison will put it back.
#
# **Two shells, one pin.** The pilot holds the copy the night decides on. An
# iteration holds the copy it was forked with, brackets its own writes in it,
# and hands back what it wrote in its answer ([98]): the state lines of the
# tickets it wrote or created and the one snapshot that holds them, landed by the
# pilot (`tracker_pin_land`) through a function that touches nothing
# (`tracker__pin_merge`). A ticket in flight is held by its own iteration and by
# nothing else — the pilot leaves it alone until the answer is in, and the
# collision of [113] makes sure there is never a second iteration on it. An id
# the pin does not carry is either one an iteration in flight is about to hand
# back or one nobody of this run wrote; the pilot waits for the answers before it
# decides which.
#
# **What is deliberately not read.** The register of [13] — the `mktemp` [80]
# measured forgeable — is read by none of this. The guard of [21] keeps it for
# what it does today.

TRACKER__PIN=''
TRACKER__PIN_POSED=0
# The snapshots, by key, in two arrays because a listing is many lines. One empty
# slot each at source time and not an empty array: on bash 3.2 an empty array
# named indirectly is unbound under `set -u`, and every global of this pack is
# read by name once a shell has sourced it ([89]'s census, `test/smoke.bats`).
# No key is ever the empty string, so the slot is never found, and the first
# sweep drops it.
TRACKER__SNAP_KEYS=('')
TRACKER__SNAP_TEXTS=('')
TRACKER__HELD=''
TRACKER__OPEN=0
TRACKER__WROTE=''
# What the comparisons said, one `subject<TAB>outcome<TAB>sentence` per line, for
# the caller to put on the run's output and in its journal. Appended to and never
# printed here: a hold runs in the shell that persists, and a line printed from
# there is a line its caller would have to capture in a subshell — which is the
# one thing a hold may not be called in.
TRACKER_PIN_SAID=''
# What an iteration hands back, set by `tracker_pin_answer`.
TRACKER_PIN_LINES=''
TRACKER_PIN_SNAP=''
# The ids the tracker holds and the pin does not carry, set by
# `tracker_pin_hold_all` for the pilot to decide on.
TRACKER_PIN_UNKNOWN=''
# The one reading of a ticket a prompt is made of, set by `tracker_pin_read` ([117]).
TRACKER_PIN_TEXT=''

# The key a snapshot is filed under: its own digest, so that two readings of an
# unchanged tracker are one entry and a pin line can name the snapshot it was
# taken with without carrying it.
tracker__snap_key() {
  printf '%s\n' "$1" | cksum | awk '{ print $1 "." $2 }'
}

# The snapshot filed under KEY, on stdout; non-zero when this shell holds none.
tracker__snap_text() {
  local key="$1" i=0 n="${#TRACKER__SNAP_KEYS[@]}"
  while [ "$i" -lt "$n" ]; do
    if [ "${TRACKER__SNAP_KEYS[$i]}" = "$key" ]; then
      printf '%s\n' "${TRACKER__SNAP_TEXTS[$i]}"
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}

tracker__snap_add() {
  local key="$1" text="$2"
  [ "$key" != - ] || return 0
  tracker__snap_text "$key" >/dev/null && return 0
  TRACKER__SNAP_KEYS+=("$key")
  TRACKER__SNAP_TEXTS+=("$text")
}

# Every snapshot no pin line names any more, dropped. A night of a remote
# backend takes one listing per bracket, and a listing is every body of the
# tracker.
tracker__snap_sweep() {
  local keys=() texts=() i=0 n="${#TRACKER__SNAP_KEYS[@]}"
  while [ "$i" -lt "$n" ]; do
    case $'\n'"$TRACKER__PIN" in
      *$'\n'"${TRACKER__SNAP_KEYS[$i]}"$'\t'*)
        keys+=("${TRACKER__SNAP_KEYS[$i]}")
        texts+=("${TRACKER__SNAP_TEXTS[$i]}")
        ;;
    esac
    i=$((i + 1))
  done
  TRACKER__SNAP_KEYS=(${keys[@]+"${keys[@]}"})
  TRACKER__SNAP_TEXTS=(${texts[@]+"${texts[@]}"})
}

# A pin line is the key of its snapshot, then the seven fields of the state, each
# behind a `=` and all eight separated by a tab: `key<TAB>=status<TAB>=escalation
# <TAB>=failures<TAB>=blocked<TAB>=surface<TAB>=digest<TAB>=id`.
#
# **Why the `=`** ([126]). Every field of a pin line used to be peeled off by an
# expansion — `${line#*$'\t'}` to drop one, `${line%%$'\t'*}` to keep one — and on
# bash 3.2 each of those pays the square of what it crosses: one ticket out of ten
# carrying a `Write-surface:` of 100 Ko, which a session can write into a ticket it
# creates, took a pass of the pilot from 0.7 s to 212 s (`sondes/triage-126/q2`).
# A split on the tab is linear, but a tab is a blank to IFS, and a run of them
# closes an empty field ([112]) — and four of these seven are empty on most
# tickets. Behind a `=`, none ever is. The format is this module's own: both shells
# that read a pin read it through the functions below, and what an iteration hands
# back is pin lines, landed by the same.
#
# The state line a caller outside this module sees — `tracker_state_of`,
# `tracker_pin_line` — keeps its seven fields bare: the drain reads it by column.

# The state of ID in the form a pin line carries it, into the caller's NAME.
tracker__state_pinned() {
  local __s __e __f __b __w __d
  tracker__state_values "$1" __s __e __f __b __w __d || return 1
  printf -v "$2" '=%s\t=%s\t=%s\t=%s\t=%s\t=%s\t=%s' "$__s" "$__e" "$__f" "$__b" "$__w" "$__d" "$1"
}

# A pin line split into the caller's NAMEs, in order — the key, then the seven
# fields of the state with their `=` taken off — and as many as are named: `-` skips
# one. Non-zero, with nothing assigned, when LINE is not a pin line. One split on
# the tab and one copy per field, linear in the line; `set -f` because a word of a
# split is also a glob, and a surface of `*` is a `*`. Its locals are spelled so
# that no caller of this module names one of them ([112]'s reason for `__`).
tracker__pin_split() {
  local IFS=$'\t' __pin_f __pin_i=1 __pin_n
  set -f
  __pin_f=($1)
  set +f
  [ "${#__pin_f[@]}" = 8 ] || return 1
  while [ "$__pin_i" -lt 8 ]; do
    case "${__pin_f[__pin_i]}" in
      =*) ;;
      *) return 1 ;;
    esac
    __pin_i=$((__pin_i + 1))
  done
  shift
  __pin_i=0
  for __pin_n in "$@"; do
    if [ "$__pin_n" != - ]; then
      if [ "$__pin_i" = 0 ]; then
        printf -v "$__pin_n" '%s' "${__pin_f[0]}"
      else
        printf -v "$__pin_n" '%s' "${__pin_f[__pin_i]#=}"
      fi
    fi
    __pin_i=$((__pin_i + 1))
  done
  return 0
}

# The id of the pin line LINE, into the caller's NAME; non-zero when LINE is not one.
tracker__pin_line_id() {
  tracker__pin_split "$1" - - - - - - - "$2"
}

# The pin line of one ticket in PIN: into the caller's NAME when one is given, on
# stdout otherwise; non-zero when PIN carries none.
#
# PIN is cut once into its lines, and each line is asked whether it ends in that id
# ([126]). It used to be walked by expansion — `${rest#*$'\n'}` a line at a time —
# and every step copied what was left of the pin: one search was the square of the
# pin, and the pilot's comparison, a search per ticket, its cube. 57 s a pass at
# 125 tickets, 387 s at 250, on odysseus' own tracker (`sondes/passe-10-12/q1`).
# The id is in quotes in the pattern, so a `*` or a `[` in it is itself; it is the
# last field and behind its `=`, so `01-a` is never found at the end of `101-a`.
#
# Into an array of its own, never `PROC_LINES`: the dispatcher asks this on every
# write (`tracker__census`), and a caller walking a `PROC_LINES` of its own around
# a write would find the list replaced under it. Nothing is called from in here,
# which is what makes the `IFS` of this function nobody else's.
tracker__pin_find() {
  local __want="$2" __line __lines IFS=$'\n'
  set -f
  __lines=($1)
  set +f
  for __line in ${__lines[@]+"${__lines[@]}"}; do
    case "$__line" in
      *$'\t='"$__want")
        if [ -n "${3:-}" ]; then
          printf -v "$3" '%s' "$__line"
        else
          printf '%s\n' "$__line"
        fi
        return 0
        ;;
    esac
  done
  return 1
}

# PIN with every line of LINES put in: a ticket it already carries is replaced in
# place, a new one is added at the end. Pure — it reads nothing but its two
# arguments and writes nothing but its answer — because two shells apply it, and
# a test can then hold it to exactly what it is.
#
# **A ticket it already carries keeps the `Write-surface` it was pinned with**
# ([117]). No write of the loop touches that field of a ticket that exists — a
# claim, a marking, a counter, a note, a `Blocked by:` all leave it — so a reading
# that says otherwise read somebody else's write, and the one place such a write
# lands is the race between a write of the loop and its reading back. Measured on
# the branch of [115]: the process of `sondes/passe-28-11/o2`, which writes again
# within 5 ms of each remise, lands between the claim's hold and its follow, and
# the follow pinned `*` — so a scope-guard reading the pin would have read the
# forgery all the same. The surface is the contract of a ticket as this run took
# it or created it, and only that; what the follow saw instead is said there.
#
# Without a fork per line ([126]): ~2–3 ms each, at every follow and every landing.
tracker__pin_merge() {
  local pin="$1" new="$2" line id ids=$'\n' used=$'\n' out='' put
  proc_lines "$new"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    tracker__pin_line_id "$line" id || continue
    ids="$ids$id"$'\n'
  done
  proc_lines "$pin"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    tracker__pin_line_id "$line" id || continue
    case "$ids" in
      *$'\n'"$id"$'\n'*)
        case "$used" in
          *$'\n'"$id"$'\n'*) ;;
          *)
            tracker__pin_find "$new" "$id" put || put="$line"
            tracker__pin_surface_kept "$line" "$put" put || :
            out="$out$put"$'\n'
            used="$used$id"$'\n'
            continue
            ;;
        esac
        ;;
    esac
    out="$out$line"$'\n'
  done
  proc_lines "$new"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    tracker__pin_line_id "$line" id || continue
    case "$used" in
      *$'\n'"$id"$'\n'*) ;;
      *)
        out="$out$line"$'\n'
        used="$used$id"$'\n'
        ;;
    esac
  done
  printf '%s' "$out"
}

# The pin line NEW with the `Write-surface` of the pin line WAS, into the caller's
# NAME; non-zero, with nothing assigned, when either is not a pin line.
tracker__pin_surface_kept() {
  local __k __s __e __f __b __w __d __i __was
  tracker__pin_split "$1" - - - - - __was || return 1
  tracker__pin_split "$2" __k __s __e __f __b __w __d __i || return 1
  printf -v "$3" '%s\t=%s\t=%s\t=%s\t=%s\t=%s\t=%s\t=%s' "$__k" "$__s" "$__e" "$__f" "$__b" "$__was" "$__d" "$__i"
}

# One finding, kept for the caller to say.
tracker__pin_say() {
  TRACKER_PIN_SAID="$TRACKER_PIN_SAID$1"$'\t'"$2"$'\t'"$3"$'\n'
}

# Whether a pin of this run is posed in this shell. The drain never poses one —
# `router_pin` is its own — so nothing below changes a thing on that path.
tracker_pin_posed() {
  [ "$TRACKER__PIN_POSED" = 1 ]
}

# The pinned state line of a ticket — the access [117]'s readers use, and never
# the variable.
tracker_pin_line() {
  local line s e f b w d id
  tracker_pin_posed || return 1
  tracker__pin_find "$TRACKER__PIN" "${1:-}" line || return 1
  tracker__pin_split "$line" - s e f b w d id || return 1
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$s" "$e" "$f" "$b" "$w" "$d" "$id"
}

# One pinned field of a ticket, by the name `tracker_field` takes. Non-zero when
# nothing pinned it, which a reader must not read as an empty field.
tracker_pin_field() {
  local line value
  tracker_pin_posed || return 1
  tracker__pin_find "$TRACKER__PIN" "${1:-}" line || return 1
  case "${2:-}" in
    Status) tracker__pin_split "$line" - value ;;
    Escalation) tracker__pin_split "$line" - - value ;;
    Failures) tracker__pin_split "$line" - - - value ;;
    'Blocked by') tracker__pin_split "$line" - - - - value ;;
    Write-surface) tracker__pin_split "$line" - - - - - value ;;
    *) return 1 ;;
  esac || return 1
  printf '%s\n' "$value"
}

# The ids the pin carries, one per line.
tracker_pin_ids() {
  local line id
  tracker_pin_posed || return 0
  proc_lines "$TRACKER__PIN"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    tracker__pin_line_id "$line" id || continue
    printf '%s\n' "$id"
  done
}

# ── what reads the pin ([117]) ───────────────────────────────────────────────
#
# [115] made the pin true and left it unread: an iteration still took the
# `Write-surface:` it is judged against, the `Status:` and `Blocked by:` that make
# the frontier, the `Failures:` it is counted on and the whole body four prompts
# are made of off the file, **after** the restore of [21] and a few milliseconds
# before using them. Measured at the triage of [115] (`sondes/triage-115/q1`): a
# process a session left behind waited for the gate of that very iteration and
# rewrote its ticket's surface to `*` — `scope=green`, the rogue file folded, the
# run `0`, not a word, twice out of two. No comparison placed at the edges of an
# iteration sees it; only a decision that does not read the file does.
#
# So the decisions read the pin (`tracker_pin_field`, `tracker_pin_frontier`) and
# every prompt is made of one reading that was compared with it
# (`tracker_pin_read`). What none of them reads is `TRACKER__PIN` itself.

# The frontier as this run pinned it: every ticket the pin carries whose pinned
# `Status:` is `ready-for-agent` and whose pinned `Blocked by:` names only tickets
# the pin carries as `resolved`, in the order the pin carries them. Non-zero when
# no pin is posed — the caller asks the backend then, as it always did.
#
# **Derived from the pin, and not the backend's frontier intersected with it.** The
# triage left the two open. Intersecting keeps the backend's word on who enters and
# needs a second answer for who leaves: a ticket the pin says eligible and the file
# excludes is a divergence to put back, and then the frontier is read again — and a
# process that writes again whenever its forgery is gone (`sondes/passe-28-11/o2` as
# it is, every 5 ms) wins every one of those readings, so the run either loops or
# concludes on a frontier it does not have (O3: a ticket nobody attempted, gone,
# run `0`). Deriving reads nothing that a process can write between two lines of
# the pilot. What it costs is the rule, written a third time — both adapters apply
# it (`tracker_local__is_unblocked`, `forge__is_unblocked`): a status, and every
# blocker named by a bare number resolved. It is the rule of the `frontier`
# operation as this interface states it (lib/select.sh), not one of a backend's.
#
# **The order is the backend's and is not re-derived**: the pin carries its tickets
# in the order `tracker_ids` listed them when this run took it — min-NN on both
# backends of this pack — and what the loop created since at the end, where the
# next number puts it anyway.
#
# A blocker resolves the way the local backend resolves one: the ticket of that
# exact id, or the one ticket named `<dep>-…`. None, or more than one, blocks — an
# unknown dependency is never safe to assume met, and an ambiguous one is refused
# for [27]'s reason. The forge resolves `01-wrong` to ticket 01 where this blocks;
# stricter, and written here rather than discovered.
tracker_pin_frontier() {
  local line status blocked id ids=$'\n' resolved=$'\n' k=0 n=0
  local f_status f_blocked f_id
  tracker_pin_posed || return 1
  # Cut once, and each line split once ([126]): it was walked by expansion, twice,
  # and every step copied what was left of the pin. The fields are kept by index
  # for the second half, so no line is split twice.
  proc_lines "$TRACKER__PIN"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    tracker__pin_split "$line" - status - - blocked - - id || continue
    [ -n "$id" ] || continue
    ids="$ids$id"$'\n'
    # Only whether a blocker is resolved is ever asked, so only those are kept:
    # a status is a field a session can lengthen, and every blocker is looked up here.
    [ "$status" != resolved ] || resolved="$resolved"resolved$'\t'"$id"$'\n'
    f_status[k]="$status" f_blocked[k]="$blocked" f_id[k]="$id"
    k=$((k + 1))
  done
  while [ "$n" -lt "$k" ]; do
    if [ "${f_status[n]}" = ready-for-agent ] &&
      tracker__pin_unblocked "${f_blocked[n]}" "$ids" "$resolved"; then
      printf '%s\n' "${f_id[n]}"
    fi
    n=$((n + 1))
  done
  return 0
}

# Whether every dependency BLOCKED names is one of IDS that STATUSES
# (`status<TAB>id` lines) carries as resolved. Split on commas and blanks, as both
# adapters split it — once, into an array of its own ([126]: it was a walk by
# expansion, and a `Blocked by:` is a field a session can lengthen) — with `set -f`:
# a `*` in that field would otherwise be a glob against the pilot's working
# directory. Nothing is called from in here, so the `IFS` is nobody else's.
#
# A dependency is looked up by patterns against the whole lists, never by walking
# them: an exact id; or two ids named `<dep>-…`, which is ambiguous and blocks; or
# one, which is the one `resolved<TAB><dep>-` can then only be about.
tracker__pin_unblocked() {
  local ids=$'\n'"$2"$'\n' statuses=$'\n'"$3"$'\n' dep want deps IFS=$', \t\n'
  set -f
  deps=($1)
  set +f
  for dep in ${deps[@]+"${deps[@]}"}; do
    case "$dep" in
      [0-9]*) ;;
      *) continue ;; # "None", prose, punctuation
    esac
    case "$dep" in
      *.md) dep="${dep%.md}" ;;
    esac
    case "$ids" in
      *$'\n'"$dep"$'\n'*) want="$dep"$'\n' ;;
      *$'\n'"$dep"-*$'\n'"$dep"-*) return 1 ;;
      *$'\n'"$dep"-*) want="$dep"- ;;
      *) return 1 ;;
    esac
    case "$statuses" in
      *$'\n'resolved$'\t'"$want"*) ;;
      *) return 1 ;;
    esac
  done
  return 0
}

# One ticket, read **once**, and whether what was read is what this run pinned —
# the "digest of what was read" of [111], for the four readers that make a prompt
# out of a ticket. The text is left in `TRACKER_PIN_TEXT` and is the one thing a
# caller renders: nothing reads the ticket again between this comparison and the
# prompt, so there is no window between the two.
#
#   0  the text is the one this run pinned — or no pin is posed (the drain, a bare
#      `pack_run`), and the text is simply the tracker's
#   1  it reads differently from what this run pinned, or this run pinned nothing
#      for it: `TRACKER_PIN_TEXT` is left empty, and nothing may be made of it.
#      Not put back here — this may run in a substitution, and a remise has to be
#      said by the shell that persists: the caller holds the ticket
#      (`tracker_pin_hold`) where it can, or the next bracket of the iteration does
#   2  the tracker would not hand it over
#
# The comparison is of a `cksum`, the pin's digest, and that is the one place a
# reader of the pin compares a digest rather than fields: a prompt is the whole
# text. `cksum` is arithmetic on bytes and anybody who can write the ticket can
# make a text with the digest the pin holds; that is written at its row in
# `docs/frontiere-de-confiance.md`.
tracker_pin_read() {
  local id="${1:-}" body rc=0 line pinned digest
  TRACKER_PIN_TEXT=''
  [ -n "$id" ] || return 2
  body="$(tracker_read_ticket "$id" 2>/dev/null)" || rc=$?
  case "$rc" in
    0 | 1) ;;
    *) return 2 ;;
  esac
  if tracker_pin_posed; then
    tracker__pin_find "$TRACKER__PIN" "$id" line || return 1
    tracker__pin_split "$line" - - - - - - pinned || return 1
    digest="$(printf '%s\n' "$body" | cksum | awk '{ print $1 "." $2 }')"
    [ "$digest" = "$pinned" ] || return 1
  fi
  TRACKER_PIN_TEXT="$body"
  return 0
}

# One field out of a ticket's text, read the way both adapters read it out of a
# body (`tracker_local__field_of_file`, `forge__field_of`): the first `**Name:**`
# or `Name:` line, trailing blanks trimmed. For a predicate that has to be decided
# on the text a reader compared, and not on a second reading of the tracker.
tracker_text_field() {
  printf '%s\n' "$1" |
    sed -n "s/^\*\*$2:\*\*[[:space:]]*//p; s/^$2:[[:space:]]*//p" |
    awk 'NR == 1 { sub(/[[:space:]]+$/, ""); print }'
}

# The pin of this run, taken once by the pilot ([115]): after the preflight and
# before the first session, freshly — `tracker_cache_prime` first, because a
# reading served from a cache sees nothing move ([73]'s first trap) — and through
# the dispatcher, so that it means the same on every backend.
#
# Non-zero when any read refused, and then nothing is pinned: the caller says so
# and does not grind, for `router_pin`'s reason since [82]. A pin is never a
# field read as empty on a refusal.
#
# The snapshot first and the states after: a write landing between the two is
# then in the states and not in the snapshot, which costs a remise that cannot
# reach it later — said when it happens — rather than a remise that would put
# back the write itself. A backend that takes no snapshot ([73]) is pinned all
# the same, under the key `-`: its divergences are named and nothing can be put
# back, which is the posture [70] settled for a zone nothing here guards.
#
# It opens a bracket on every ticket it pinned: the sweep of [12] writes next, and
# it writes what this just read.
tracker_pin_take() {
  local snap key id line pin='' ids
  TRACKER__PIN_POSED=0
  tracker_cache_prime 2>/dev/null || true
  snap="$(tracker_snapshot 2>/dev/null)" || snap=''
  # `tracker_state`'s refusals, kept: a listing refused, or any one read.
  ids="$(tracker_ids)" || return 1
  key=-
  [ -z "$snap" ] || key="$(tracker__snap_key "$snap")"
  proc_lines "$ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$id" ] || continue
    tracker__state_pinned "$id" line || return 1
    pin="$pin$key"$'\t'"$line"$'\n'
  done
  TRACKER__PIN="$pin"
  TRACKER__SNAP_KEYS=()
  TRACKER__SNAP_TEXTS=()
  tracker__snap_add "$key" "$snap"
  TRACKER__WROTE=''
  TRACKER__PIN_POSED=1
  ids="$(tracker_pin_ids)"
  TRACKER__HELD="$ids"$'\n'
  TRACKER__OPEN=1
  return 0
}

# A shell that was just forked starts with nothing held and nothing written: an
# iteration inherits the pilot's pin and none of the pilot's bookkeeping.
tracker_pin_fresh() {
  TRACKER__HELD=''
  TRACKER__OPEN=0
  TRACKER__WROTE=''
  TRACKER_PIN_SAID=''
  TRACKER_PIN_LINES=''
  TRACKER_PIN_SNAP=''
}

# Hold IDS before the loop writes them: compared to the pin, put back where they
# diverge, said. An id the pin does not carry has nothing to be compared to and
# is held all the same — a ticket a session created, which the quarantine is
# about to write. Must run in the shell that persists, never in a substitution:
# what it holds is what the dispatcher counts against.
tracker_pin_hold() {
  local id now_ids
  tracker_pin_posed || return 0
  tracker_cache_prime 2>/dev/null || true
  TRACKER__OPEN=1
  TRACKER__HELD=''
  [ "$#" -gt 0 ] || return 0
  now_ids="$(tracker_ids 2>/dev/null)" || now_ids=''
  for id in "$@"; do
    [ -n "$id" ] || continue
    TRACKER__HELD="$TRACKER__HELD$id"$'\n'
    tracker__pin_keep "$id" "$now_ids"
  done
  return 0
}

# The same for every ticket the pin carries but SKIP (one id per line: the
# tickets in flight, which their own iterations hold), and the ids the tracker
# holds that the pin does not carry, in `TRACKER_PIN_UNKNOWN`. The pilot's
# comparison, once a pass, before the frontier is read. Non-zero when the tracker
# would not list its tickets: nothing was compared, and that is said.
tracker_pin_hold_all() {
  local skip=$'\n'"${1:-}"$'\n' now_ids id ids=$'\n' line
  TRACKER_PIN_UNKNOWN=''
  tracker_pin_posed || return 0
  tracker_cache_prime 2>/dev/null || true
  TRACKER__OPEN=1
  TRACKER__HELD=''
  if ! now_ids="$(tracker_ids 2>/dev/null)"; then
    tracker__pin_say - tracker-drift 'the tracker would not list its tickets, so nothing this run pinned could be compared with what it says now — in particular, not that it says what this run pinned'
    return 1
  fi
  # The pin cut once, and each ticket compared with the line it was found on
  # ([126]): a search of the pin per ticket was the cube of the tracker. The `for`
  # has its words before the first comparison, so the `PROC_LINES` a comparison
  # replaces is not the one this walks.
  proc_lines "$TRACKER__PIN"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    tracker__pin_line_id "$line" id || continue
    ids="$ids$id"$'\n'
    case "$skip" in *$'\n'"$id"$'\n'*) continue ;; esac
    TRACKER__HELD="$TRACKER__HELD$id"$'\n'
    tracker__pin_keep "$id" "$now_ids" "$line"
  done
  proc_lines "$now_ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    case "$skip" in *$'\n'"$id"$'\n'*) continue ;; esac
    case "$ids" in *$'\n'"$id"$'\n'*) continue ;; esac
    TRACKER__HELD="$TRACKER__HELD$id"$'\n'
    TRACKER_PIN_UNKNOWN="$TRACKER_PIN_UNKNOWN$id"$'\n'
  done
  return 0
}

# One ticket, compared with the pin and put back. Every divergence is a line,
# field by field and both values cited — a human who edited that ticket in the
# night finds what they wrote there, and nowhere else, since the ticket itself
# is put back. WAS is its pin line when the caller already has it in hand
# (`tracker_pin_hold_all`), and is looked up otherwise.
tracker__pin_keep() {
  local id="$1" now_ids="$2" was="${3:-}" key now rc=0 said=0
  local w_status w_esc w_fail w_block w_surface w_digest
  local n_status n_esc n_fail n_block n_surface n_digest
  [ -n "$was" ] || tracker__pin_find "$TRACKER__PIN" "$id" was || return 0
  tracker__pin_split "$was" key w_status w_esc w_fail w_block w_surface w_digest || return 0

  case $'\n'"$now_ids"$'\n' in
    *$'\n'"$id"$'\n'*) ;;
    *) rc=1 ;;
  esac
  if [ "$rc" = 1 ]; then
    tracker__pin_say "$id" 'tracker-drift gone' "$id is gone from the tracker, and it was there when this run pinned it. Put back from what this run pinned where the backend can recreate a ticket — a ticket that left the tracker this way was judged by nothing."
    tracker__pin_put_back "$id" "$key" "$was" || true
    return 0
  fi

  if ! tracker__state_pinned "$id" now; then
    tracker__pin_say "$id" 'tracker-drift unreadable' "$id could not be read from the tracker, so nothing here can say whether it still reads as this run pinned it — and nothing is put back on a state nobody read."
    return 0
  fi
  now="$key"$'\t'"$now"
  [ "$now" != "$was" ] || return 0

  tracker__pin_split "$now" - n_status n_esc n_fail n_block n_surface n_digest
  tracker__pin_named "$id" status Status "$w_status" "$n_status" && said=1
  tracker__pin_named "$id" escalation Escalation "$w_esc" "$n_esc" && said=1
  tracker__pin_named "$id" failures Failures "$w_fail" "$n_fail" && said=1
  tracker__pin_named "$id" blocked 'Blocked by' "$w_block" "$n_block" && said=1
  tracker__pin_named "$id" write-surface Write-surface "$w_surface" "$n_surface" && said=1
  if [ "$said" = 0 ] && [ "$n_digest" != "$w_digest" ]; then
    tracker__pin_say "$id" 'tracker-drift body' "$id reads differently from what this run pinned, and none of the fields it decides on moved: what changed is the rest of the ticket, which is a prompt. Put back from what this run pinned."
  fi
  tracker__pin_put_back "$id" "$key" "$was" || true
}

# Said when the field moved; non-zero when it did not.
tracker__pin_named() {
  local id="$1" word="$2" field="$3" was="$4" now="$5"
  [ "$now" != "$was" ] || return 1
  tracker__pin_say "$id" "tracker-drift $word" "$id reads \`$field: ${now:-nothing}\` where this run pinned \`${was:-nothing}\`, and no write of this run put it there. Put back to what this run pinned: the loop decides on the tracker as it took it, and what was written in its place is in this line and nowhere else."
  return 0
}

# Put one ticket back from the snapshot its pin line WAS names (KEY), and check
# that it now reads as pinned. Said when it could not be.
tracker__pin_put_back() {
  local id="$1" key="$2" was="$3" snap after=''
  if [ "$key" = - ] || ! snap="$(tracker__snap_text "$key")"; then
    tracker__pin_say "$id" 'tracker-drift restore-failed' "$id could not be put back: this backend took no snapshot this run could restore it from, so it is where it was left, and nothing judged what it says."
    return 1
  fi
  if ! tracker_snapshot_restore "$id" "$snap" >/dev/null 2>&1; then
    tracker__pin_say "$id" 'tracker-drift restore-failed' "$id could not be put back to what this run pinned — the backend refused the restore. It is where it was left, and nothing judged what it says."
    return 1
  fi
  tracker__state_pinned "$id" after || after=''
  if [ "$key"$'\t'"$after" != "$was" ]; then
    tracker__pin_say "$id" 'tracker-drift restore-failed' "$id was put back from what this run pinned and still does not read as pinned — something wrote it again in between, or the snapshot did not hold what the pin says. It is where it was left."
    return 1
  fi
  return 0
}

# Follow IDS after the loop wrote them: one snapshot, then their state lines,
# into the pin; and into what this shell wrote, for an iteration's answer.
# Closes the bracket whatever it is handed — with nothing, it reads nothing.
#
# The snapshot first, for `tracker_pin_take`'s reason. A ticket that cannot be
# read keeps the line it had: the pin then reads the loop's own write as a
# divergence at the next comparison and says so, which is loud and wrong, and is
# what a tracker that stopped answering in the middle of a write costs.
tracker_pin_follow() {
  local id snap key state line lines='' seen=$'\n' was pinned now
  tracker_pin_posed || return 0
  TRACKER__OPEN=0
  TRACKER__HELD=''
  [ "$#" -gt 0 ] || return 0
  snap="$(tracker_snapshot 2>/dev/null)" || snap=''
  key=-
  [ -z "$snap" ] || key="$(tracker__snap_key "$snap")"
  for id in "$@"; do
    [ -n "$id" ] || continue
    case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
    seen="$seen$id"$'\n'
    if ! tracker__state_pinned "$id" state; then
      tracker__pin_say "$id" 'tracker-drift unreadable' "$id could not be read back after this run wrote it, so this run's pin still holds what it said before — and the next comparison will read this run's own write as somebody else's."
      continue
    fi
    line="$key"$'\t'"$state"
    # A surface that moved between the hold and here is not this run's write
    # ([117]): the merge keeps the pinned one, and this says what was read instead.
    # The tracker keeps it — the snapshot just taken holds it, so no remise can
    # reach it — and every comparison of this ticket after this one says it again.
    if tracker__pin_find "$TRACKER__PIN" "$id" was && tracker__pin_split "$was" - - - - - pinned; then
      tracker__pin_split "$line" - - - - - now || now=''
      if [ "$now" != "$pinned" ]; then
        tracker__pin_say "$id" 'tracker-drift write-surface' "$id reads \`Write-surface: ${now:-nothing}\` where this run pinned \`${pinned:-nothing}\`, and it moved between a write of this run and its reading back — no write of this run touches that field. This run goes on judging $id against what it pinned; the tracker keeps what was written there, and the next comparison of $id says so again."
      fi
    fi
    lines="$lines$line"$'\n'
    case $'\n'"$TRACKER__WROTE" in
      *$'\n'"$id"$'\n'*) ;;
      *) TRACKER__WROTE="$TRACKER__WROTE$id"$'\n' ;;
    esac
  done
  [ -n "$lines" ] || return 0
  tracker__snap_add "$key" "$snap"
  TRACKER__PIN="$(tracker__pin_merge "$TRACKER__PIN" "$lines")"
  tracker__snap_sweep
  return 0
}

# What an iteration hands back ([98]): every ticket it wrote, held and followed
# once more as one reading, so that the lines it returns all name one snapshot —
# `TRACKER_PIN_LINES` and `TRACKER_PIN_SNAP`, empty when it wrote nothing. The
# hold is not a formality: the retro runs a session after the last write of the
# failure policy, and a ticket written during it is put back here, before the
# answer carries it.
tracker_pin_answer() {
  local line id lines='' key this
  TRACKER_PIN_LINES=''
  TRACKER_PIN_SNAP=''
  tracker_pin_posed || return 0
  [ -n "$TRACKER__WROTE" ] || return 0
  proc_lines "$TRACKER__WROTE"
  set -- ${PROC_LINES[@]+"${PROC_LINES[@]}"}
  tracker_pin_hold "$@"
  tracker_pin_follow "$@"
  key=''
  for id in "$@"; do
    tracker__pin_find "$TRACKER__PIN" "$id" line || continue
    tracker__pin_split "$line" this || continue
    [ -n "$key" ] || key="$this"
    [ "$this" = "$key" ] || continue
    lines="$lines$line"$'\n'
  done
  [ -n "$lines" ] || return 0
  TRACKER_PIN_LINES="$lines"
  if [ "$key" != - ]; then
    TRACKER_PIN_SNAP="$(tracker__snap_text "$key")" || TRACKER_PIN_SNAP=''
  fi
  return 0
}

# The pilot lands what an iteration on TICKET handed back: LINES, every one of
# them naming the snapshot SNAP. Two refusals, both said and neither guessed
# around. An answer whose lines do not name the snapshot it carries does not hold
# together, and none of it is landed. A line about a ticket that is neither the
# iteration's own nor one the pin does not carry is not one a fork writes ([115]:
# a fork writes its ticket and the ids it creates), and it alone is refused.
tracker_pin_land() {
  local ticket="$1" lines="$2" snap="${3:-}" key line id ok='' this
  tracker_pin_posed || return 0
  [ -n "$lines" ] || return 0
  key=-
  [ -z "$snap" ] || key="$(tracker__snap_key "$snap")"
  proc_lines "$lines"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    if ! tracker__pin_split "$line" this || [ "$this" != "$key" ]; then
      tracker__pin_say "$ticket" 'tracker-drift answer' "the iteration on $ticket handed back a reading of the tracker that does not hold together, so none of it is pinned: what it wrote reads as somebody else's at the next comparison, and is put back there."
      return 1
    fi
  done
  proc_lines "$lines"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    tracker__pin_line_id "$line" id || continue
    if [ "$id" != "$ticket" ] && tracker__pin_find "$TRACKER__PIN" "$id" >/dev/null; then
      tracker__pin_say "$id" 'tracker-drift answer' "the iteration on $ticket handed back $id, a ticket this run had pinned and that iteration was not on — a fork writes its own ticket and the ones it creates — so that line is not pinned."
      continue
    fi
    ok="$ok$line"$'\n'
  done
  [ -n "$ok" ] || return 0
  tracker__snap_add "$key" "$snap"
  TRACKER__PIN="$(tracker__pin_merge "$TRACKER__PIN" "$ok")"
  tracker__snap_sweep
  return 0
}

# The dispatcher's half ([115]): a write of the loop that no bracket held, said.
# Only while a pin of this run is posed, so the drain and a bare `pack_run` never
# hear it. The verb of the remise itself is the one write that is never counted:
# it writes what a snapshot holds, which is what a pin is made of.
tracker__census() {
  local op="$1" id="${2:-}"
  tracker_pin_posed || return 0
  case "$op" in snapshot_restore) return 0 ;; esac
  if [ "$TRACKER__OPEN" = 1 ]; then
    case "$op" in open_ticket | open_unique) return 0 ;; esac
    tracker__pin_find "$TRACKER__PIN" "$id" >/dev/null || return 0
    case $'\n'"$TRACKER__HELD" in *$'\n'"$id"$'\n'*) return 0 ;; esac
  fi
  printf 'tracker: %s on %s is a write of this run that no bracket held — the pin of this run will not follow it, and the next comparison puts it back\n' \
    "$op" "${id:-a new ticket}" >&2
  return 0
}

# ── the name a backend has to refuse, and where it says so ───────────────────
#
# Called by an adapter that has just met a name it can never hand out as an id,
# with the name exactly as the tracker holds it. Not dispatched, and not a
# per-backend sentence: the shape of an id belongs to this interface, so the
# rendering and the destination do too.
#
# Two destinations, one rendering. When `tracker_preflight` is listening — which
# is the start of a run and the start of a drain — the name is collected and comes
# back out as a finding, in `run.log` and in the journal. When nothing is
# listening, the sentence goes to stderr as it always did: a name that appears
# *after* a preflight, written into `issues/` by a session or by a human while the
# run is grinding, is seen by no preflight of this run, and going silent there
# would trade a real witness for a tidier console.
#
# **What the fallback still costs, measured rather than assumed** (06/09/2026): a
# session dropping such a file in the middle of a run gets the sentence repeated
# once per scan that meets it — thirteen times over three iterations — because a
# `>&2` in a producer has no memory a subshell can keep. Left as it is, and here
# is why that is not the defect [64] was opened on: that run is not silent about
# it anywhere else. `failures_protect_tracker` sees the file arrive under a name
# it cannot address, says so, and refuses to vouch for the tracker ([39], [49]), so
# the iteration is red and `run.log` carries its outcome. The case with no second
# witness at all is the file that was **already there** at the start, which is
# precisely the one the preflight now names once, in the file a human opens.
tracker_refuse_name() {
  local name="$1"
  # Both separators of a finding, escaped before the name goes anywhere. The
  # newline is [48]'s reason — a message printing the raw name arrives as two
  # lines and reproduces the very defect it reports — and the tab is this
  # ticket's: a finding is `subject <TAB> outcome <TAB> sentence`, read back by
  # `read -r subject outcome message`, so a name carrying a tab would shift every
  # field one place along and hand a human the sentence in pieces. A file name may
  # carry either.
  name="${name//$'\n'/\\n}"
  name="${name//$'\t'/\\t}"
  if [ -n "${RALPH_TRACKER_REFUSED:-}" ]; then
    printf '%s\n' "$name" >>"$RALPH_TRACKER_REFUSED" 2>/dev/null || true
    return 0
  fi
  case $'\n'"$RALPH_TRACKER_SAID" in
    *$'\n'"$name"$'\n'*) return 0 ;;
  esac
  tracker__refuse_sentence "$name" >&2
}

# ── what a reader has already been given ─────────────────────────────────────
#
# Called by an entry point for every finding it has just put in front of a human,
# and it is what turns "said out loud" into "said once". The measurement [64] was
# opened on is eight identical lines on the console of one AFK run: the preflight
# says the finding, and then every later scan that meets the same name says it
# again through the fallback above, at a reader who has already read it. Eight of
# anything identical teaches a reader to skip the ninth.
#
# Generic on purpose. The entry points hand over `subject` and `outcome` without
# knowing which findings have a producer that also speaks — `loop.sh` and
# `human-loop.sh` log whatever `tracker_preflight` returns and special-case
# nothing — and this function decides what is worth remembering. A finding with no
# second voice costs one comparison.
#
# A variable of the entry point's own shell, never a file and never exported. Both
# readers run their loop on a heredoc rather than a pipe, so what they record here
# is recorded in the process that goes on to grind the night, and every scan of
# every iteration runs in a subshell of it — which inherits it, the way
# `RALPH_TRACKER_LOG` is inherited and for the reason [40] paid for: what a session
# is never told the name of, a session cannot switch off. Delimited by newlines
# because a refused name is escaped before it gets here, so it holds none.
tracker_finding_said() {
  local subject="$1" outcome="$2"
  [ "$outcome" = unaddressable-name ] || return 0
  [ -n "$subject" ] || return 0
  case $'\n'"$RALPH_TRACKER_SAID" in
    *$'\n'"$subject"$'\n'*) return 0 ;;
  esac
  RALPH_TRACKER_SAID="$RALPH_TRACKER_SAID$subject
"
  return 0
}

# The one rendering of that finding, escaped name in, one line out. One place and
# not two: the drain says of a duplicate id exactly what the run says, and this
# has to hold for the second finding as much as for the first.
tracker__refuse_sentence() {
  printf 'tracker: "%s" carries a newline in its name — that is not an id this backend hands out and nothing in the pack can address it, so it is on no frontier and no scan of the tracker sees it. Rename it.\n' \
    "$1"
}

# ── what is wrong with this tracker before the run starts ────────────────────
#
# One scan, at the preflight, of the state no per-ticket read would ever surface.
# Two findings, and they are the same kind of thing: a tracker whose *ids* are
# wrong, which no ticket read tells anybody about because the ticket that pays is
# never the ticket that is wrong.
#
# **`unaddressable-name`**, since [64]. A name a backend cannot hand out as an id
# — in the local backend, a file name carrying a newline — is on no frontier, in
# no scan, moved by no guard and renumbered by no quarantine ([48]). The names
# come from the backends themselves through `tracker_refuse_name` above, collected
# while this function takes the id list and rendered here: the shape of an id is
# the interface's question, so a backend that numbers server-side finds nothing
# here, and that is the right answer rather than a missing one — exactly as it is
# for the duplicate below.
#
# **`ambiguous-id`**: two tickets carrying one number. Dependencies are written as
# bare numbers
# (`Blocked by: 01`), so a duplicate does not break the ticket that carries it —
# it breaks every ticket that *points* at it, silently and permanently, by
# keeping them out of a frontier that is a memoryless scan ([27]).
#
# A session can no longer create one (the quarantine renumbers what it adds), so
# what is left is a human editing the directory by hand, and finding that ticket
# by ticket in the middle of a night is exactly what this avoids.
#
# Not dispatched: the question is about the *shape* of ids, which the interface
# owns, not about how a backend stores them. A backend numbering server-side
# finds nothing here, which is the right answer rather than an unimplemented one.
#
# **Both entry points say both findings, and that is chosen rather than
# inherited.** `human_loop_preflight` does not call `loop_preflight` — a decision
# written down where it is taken, because a drain refused for an empty `TEST_CMD`
# would be a refusal protecting nothing — so nothing here reaches the drain by
# inheritance. It calls this function itself, and it should: a duplicate number is
# a thing only a human may fix, an unaddressable name is a file only a human can
# rename, and the drain is the one entry point with a human already reading. The
# alternative — leaving the drain to meet these on a console, scan by scan — is
# the shape [55]/[56]/[57] were opened for, one entry point holding a guarantee
# the other never inherited.
#
# **The collection is a file, and it exists only here.** A shell variable cannot
# carry it: every caller takes the id list out of a command substitution, so a
# name refused inside that subshell is gone the moment it returns — [48] said this
# about a "say it once" flag and it is just as true of a collector. So the
# temporary is made here, named to the backends through a variable that is
# **never exported** — the lesson [40] paid for, applied to a path a session must
# not be able to write ([21]'s corollary: a control reading a file the session can
# write is not a control) — and removed before this function returns, well before
# a session is spawned.
#
# Findings are `subject <TAB> outcome <TAB> sentence`, one per line, and non-zero
# means there was at least one. Reporting, not refusing: a duplicate costs the
# tickets that name it and nothing else, and a run that refuses to start over it
# trades a night of work for a warning a human can read in the morning either way.
# Ids are read one per line here and everywhere below ([37]). `for id in $ids` cut
# `99-my ticket` into two ids no ticket carries and replaced `99-a[0]` by whatever
# the current directory happened to hold — and the id namespace is file names a
# session chooses, so neither is hypothetical.
#
# `Blocked by:` is the one list on this page that stays a line of words, and that
# is a decision rather than an omission. It is **prose a human writes** in a
# ticket, like `Write-surface:`, and [33] left the written formats alone by
# converting them at the point of reading. What makes the answer the same here and
# not merely similar: a dependency is a bare *number* ([27]), the loop already
# drops every word that does not start with a digit, and a dependency resolving to
# nothing already blocks fail-safe — so `Blocked by: 99-my ticket` holds the ticket
# out of the frontier, which is the safe verdict and the one a human can read.
tracker_preflight() {
  local ids nn dep found=0 ambiguous=0 carriers raw id sink name
  sink="$(mktemp "${TMPDIR:-/tmp}/ralph-tracker.refused.XXXXXX")" || sink=''
  RALPH_TRACKER_REFUSED="$sink"
  # And not `|| return 0`: a backend that answered nothing may still have refused
  # a name on the way, and returning here would drop the finding that the tracker
  # holds *only* files nobody can address — the one case where the run has no work
  # and no idea why.
  ids="$(tracker_ids)" || ids=''
  RALPH_TRACKER_REFUSED=''

  if [ -n "$sink" ]; then
    proc_lines "$(LC_ALL=C sort -u "$sink")"
    for name in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
      [ -n "$name" ] || continue
      printf '%s\tunaddressable-name\t%s\n' "$name" "$(tracker__refuse_sentence "$name")"
      found=1
    done
    rm -f "$sink"
  fi

  [ -n "$ids" ] || return "$found"

  proc_lines "$(tracker__ambiguous_numbers "$ids")"
  for nn in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$nn" ] || continue
    carriers="$(tracker__carriers "$ids" "$nn")"
    printf '%s\tambiguous-id\ttwo or more tickets carry the number %s (%s): a bare "%s" is never safe to resolve, so anything blocked on it can never enter the frontier\n' \
      "$nn" "$nn" "$(tracker__commas "$carriers")" "$nn"
    found=1
    ambiguous=1
  done
  [ "$ambiguous" = 1 ] || return "$found"

  proc_lines "$ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$id" ] || continue
    raw="$(tracker_field "$id" 'Blocked by')" || continue
    for dep in $(printf '%s' "$raw" | tr ',' ' '); do
      case "$dep" in
        [0-9]*) ;;
        *) continue ;;
      esac
      tracker__is_ambiguous "$ids" "$dep" || continue
      printf '%s\tblocked-on-ambiguous-id\t%s is blocked on %s, which %s tickets carry (%s): it stays out of the frontier until a human renames one of them\n' \
        "$id" "$id" "$dep" \
        "$(tracker__count "$(tracker__carriers "$ids" "$dep")")" \
        "$(tracker__commas "$(tracker__carriers "$ids" "$dep")")"
    done
  done
  return 1
}

# Every id shaped `NN-slug` for this NN, one per line. An id that is *exactly* the
# number is not one of them and settles the question on its own: a backend
# resolving a bare number matches the exact id before anything else, so `01.md`
# beside `01-alpha.md` is unambiguous — and renumbering over it would move a ticket
# nobody could have mis-resolved.
tracker__carriers() {
  local ids="$1" nn="$2" id
  if tracker__holds_exactly "$ids" "$nn"; then return 0; fi
  proc_lines "$ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$id" ] || continue
    case "$id" in
      "$nn"-*) printf '%s\n' "$id" ;;
    esac
  done
  return 0
}

# Does any of these ids read exactly as this number.
tracker__holds_exactly() {
  local ids="$1" nn="$2" id
  proc_lines "$ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    if [ "$id" = "$nn" ]; then return 0; fi
  done
  return 1
}

# How many entries in a one-per-line list. `wc -w` counted *words*, which is the
# whole of [37]: one ticket named `99-my ticket.md` was two carriers of 99, so a
# number nothing was ambiguous about was reported as ambiguous — and the report is
# read by a human who then goes looking for a ticket called `99-my`.
tracker__count() {
  printf '%s\n' "$1" | awk 'length { n++ } END { print n + 0 }'
}

tracker__is_ambiguous() {
  local n
  n="$(tracker__count "$(tracker__carriers "$1" "$2")")"
  [ "$n" -gt 1 ]
}

# The numbers carried by more than one ticket, one per line. `seen` stays a fence
# of words on purpose: what it holds are the `NN` halves, filtered to digits two
# lines above, and a digit string has no space to lose.
tracker__ambiguous_numbers() {
  local ids="$1" id nn seen=' '
  proc_lines "$ids"
  for id in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$id" ] || continue
    case "$id" in
      [0-9]*-*) nn="${id%%-*}" ;;
      *) continue ;;
    esac
    case "$nn" in *[!0-9]*) continue ;; esac
    case "$seen" in *" $nn "*) continue ;; esac
    seen="$seen$nn "
    tracker__is_ambiguous "$ids" "$nn" || continue
    printf '%s\n' "$nn"
  done
  return 0
}

# A one-per-line list rendered for a human. Joined line by line and never by
# `tr '\n' ' '` then `s/ /, /g`, which turned one id carrying a space into two
# names, in the very message a human reads to go find the file.
tracker__commas() {
  printf '%s\n' "$1" | awk 'length { if (n++) printf ", "; printf "%s", $0 } END { if (n) print "" }'
}
