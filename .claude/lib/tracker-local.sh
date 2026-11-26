# shellcheck shell=bash
# The `local` tracker backend: markdown files under .scratch/<feature>/issues/.
#
# State lives in the ticket and nowhere else. Reading the directory rebuilds
# everything a run needs — which is what makes a fresh session possible, and
# what makes a crashed run recoverable.
#
# Fields, read tolerantly (`**Name:** v` or `Name: v`) and always written back
# in the bold form:
#
#   Status:         ready-for-agent | claimed | resolved | ready-for-human
#                   | needs-triage | needs-info | wontfix
#   Blocked by:     None, or ticket numbers — unblocked means all resolved
#   Claimed:        owner=<who> at=<iso8601>
#   Escalation:     why it went to the human sink
#   Failures:       how many fresh retries it has burned, since it was last
#                   delivered — a resolution clears it
#   Write-surface:  what it is allowed to touch

tracker_local__issues_dir() {
  printf '%s/issues\n' "$(ralph_feature_dir)"
}

# ── the one name that is not an id ───────────────────────────────────────────
#
# Unix lets a file name carry a newline. An id may not carry one: since [37]
# every list of ids in this pack travels one id per line and is compared whole
# lines, which is what closed the space and the glob metacharacter and is also
# what leaves this open — the convention *is* the separator. Those two facts meet
# in this directory, whose file names are chosen by a session or by a human, and
# the meeting used to be silent. `99-a<LF>b.md` came out of the scans below as
# **two** ids the tracker does not hold; both entered the frontier where neither
# could be claimed, so the run ground nothing and stopped sterile; and
# `failures_quarantine_strays` announced `quarantined 99-a, b` having escalated
# nothing at all, the file itself staying `ready-for-agent` with whatever
# write-surface the session gave it. A control that reports an action it never
# took is exactly what `docs/frontiere-de-confiance.md` exists to catch.
#
# **The decision is to refuse, and it is written down rather than implied** ([48]).
# Carrying the name instead needs a NUL-delimited transport — `read -d ''`,
# `find -print0` — in every reader of every id list, and it was probed before
# being refused (30/08/2026). The *git* reader of this directory is already
# correct: git quotes such a name whatever `core.quotePath` says, so it arrives as
# **one** line, and `failures_protect_tracker` names it and refuses to vouch for
# the tracker over it ([39] via [21], [49]) — an iteration that meets one cannot
# be green. Carrying it would therefore buy only the ability to grind a ticket
# another guard of the same run already refuses, at the price of making every list
# in the pack NUL-separated for a name no project has.
#
# So a name that is not one line is not an id here, and no operation of this
# backend hands one out (`frontier`, `ids`), resolves one (`__path`), or lets one
# decide the answer about a name that *is* an id (`__number_taken`,
# `__slug_taken`, the carrier count of a renumber). What that leaves is a file the
# pack cannot reach, named out loud rather than skipped in silence — as a finding
# of `tracker_preflight` since [64], and not on a console — and the trust table
# carries the line.
#
# The one place a name like this still moves something is `tracker_local__next_nn`,
# and it is left alone knowingly: that function reads `ls` output through a sed
# that matches `NN-slug.md` on a whole line, so `12<LF>99-x.md` offers it `99-x.md`
# as if it were a ticket and the next number jumps past 99. It costs skipped
# numbers and nothing else — the number is still checked against the directory
# before it is used, and `__path` no longer resolves to the file that suggested it.
tracker_local__addressable() {
  # `$'\n'` and not `$(printf '\n')`: a command substitution strips trailing
  # newlines, so the second spelling would compare against the empty string and
  # every name would match.
  case "$1" in
    *$'\n'*) return 1 ;;
  esac
  return 0
}

# The two scans that would otherwise hand the name out as an id call
# `tracker_refuse_name`, and this backend renders no sentence of its own. [48] put
# a `printf ... >&2` here, reasoning carefully about the command substitution
# every consumer reads these lists through and never about the redirection: said
# eight times on the console of an AFK run, zero times in `run.log`, in the
# receipt and in the playthrough, and swallowed outright by the three consumers
# that read `$(tracker_ids 2>/dev/null)`. The name goes up to the interface
# instead ([64]), which owns the shape of an id and says it once where a human
# reads it — and a second backend gets that for nothing rather than reimplementing
# eight `printf`s of its own.

# Accepts `01`, `01-alpha` or `01-alpha.md`.
#
# A bare number that matches more than one ticket is refused rather than
# resolved to whichever file sorts first: dependencies are written as bare
# numbers (`Blocked by: 01`), so a silent pick would block — or unblock — the
# wrong ticket, and nothing downstream would ever notice.
tracker_local__path() {
  local id="${1%.md}" dir file hit='' matches=0
  # Both halves of [48], and the second is the one that matters to a ticket that
  # did nothing wrong: an id nothing can address resolves to nothing, and a file
  # nothing can address is not one of the carriers that make a bare number
  # ambiguous. Without that, one `99-a<LF>b.md` in the directory took `99` — and
  # every ticket holding `Blocked by: 99` — out of the frontier for good ([27]),
  # over a file no scan sees and no quarantine can renumber.
  tracker_local__addressable "$id" || return 1
  dir="$(tracker_local__issues_dir)"
  if [ -f "$dir/$id.md" ]; then
    printf '%s\n' "$dir/$id.md"
    return 0
  fi
  for file in "$dir/$id"-*.md; do
    [ -e "$file" ] || continue
    tracker_local__addressable "$file" || continue
    hit="$file"
    matches=$((matches + 1))
  done
  if [ "$matches" -gt 1 ]; then
    printf 'tracker: "%s" matches %s tickets — an ambiguous id is never safe to resolve\n' \
      "$id" "$matches" >&2
    return 1
  fi
  [ "$matches" = 1 ] || return 1
  printf '%s\n' "$hit"
}

# Trailing blanks are trimmed, and [[:space:]] covers the carriage return a
# CRLF file leaves behind. Without that trim, a tracker checked out on Windows —
# or a status line with one stray space after it — matches nothing, drops out of
# the frontier, and the run reports success having done nothing at all.
tracker_local__field_of_file() {
  sed -n "s/^\*\*$2:\*\*[[:space:]]*//p; s/^$2:[[:space:]]*//p" "$1" |
    awk 'NR == 1 { sub(/[[:space:]]+$/, ""); print }'
}

tracker_local__has_field() {
  grep -q -e "^\*\*$2:\*\*" -e "^$2:" "$1"
}

tracker_local_field() {
  local file
  file="$(tracker_local__path "$1")" || return 1
  tracker_local__field_of_file "$file" "$2"
}

tracker_local_read_ticket() {
  local file
  file="$(tracker_local__path "$1")" || return 1
  cat "$file"
}

# ── writing ──────────────────────────────────────────────────────────────────

# Set (or drop, with the value --drop) any number of fields, publishing the
# result in a single rename. Callers never see a half-updated ticket.
tracker_local__set_fields() {
  local id="$1"
  shift
  local file work
  file="$(tracker_local__path "$id")" || return 1
  work="$(mktemp "${file}.work.XXXXXX")" || return 1
  cp "$file" "$work"
  while [ "$#" -ge 2 ]; do
    if [ "$2" = "--drop" ]; then
      tracker_local__drop_field "$work" "$1"
    else
      tracker_local__patch_field "$work" "$1" "$2"
    fi || {
      rm -f "$work"
      return 1
    }
    shift 2
  done
  mv -f "$work" "$file"
}

tracker_local__patch_field() {
  local file="$1" name="$2" value="$3" tmp="$1.p"
  if tracker_local__has_field "$file" "$name"; then
    awk -v n="$name" -v v="$value" '
      !done && (index($0, "**" n ":**") == 1 || index($0, n ":") == 1) {
        print "**" n ":** " v
        done = 1
        next
      }
      { print }
    ' "$file" >"$tmp" || return 1
  else
    # A new field goes right below Status:, where a reader looks for it.
    awk -v n="$name" -v v="$value" '
      { print }
      !done && (index($0, "**Status:**") == 1 || index($0, "Status:") == 1) {
        print ""
        print "**" n ":** " v
        done = 1
      }
      END { if (!done) { print ""; print "**" n ":** " v } }
    ' "$file" >"$tmp" || return 1
  fi
  mv -f "$tmp" "$file"
}

tracker_local__drop_field() {
  local file="$1" name="$2" tmp="$1.p"
  awk -v n="$name" '
    index($0, "**" n ":**") == 1 || index($0, n ":") == 1 { skip = 1; next }
    skip == 1 && $0 == "" { skip = 0; next }
    { skip = 0; print }
  ' "$file" >"$tmp" || return 1
  mv -f "$tmp" "$file"
}

# ── the seven operations ─────────────────────────────────────────────────────

tracker_local_frontier() {
  local dir file id
  dir="$(tracker_local__issues_dir)"
  if [ ! -d "$dir" ]; then
    # Says so instead of reporting an empty frontier: "no tickets" and "no
    # tracker" look identical from the loop, and only one of them is good news.
    printf 'tracker: no issues directory at %s\n' "$dir" >&2
    return 0
  fi
  # The glob is lexical, and ids start with NN, so this is min-NN order.
  for file in "$dir"/*.md; do
    [ -e "$file" ] || continue
    id="$(basename "$file")"
    # Before the status is even read: a name this backend cannot hand out as an id
    # is not a ticket of this tracker whatever it says about itself ([48]).
    if ! tracker_local__addressable "$id"; then
      tracker_refuse_name "$id"
      continue
    fi
    [ "$(tracker_local__field_of_file "$file" Status)" = "ready-for-agent" ] || continue
    tracker_local__is_unblocked "$file" || continue
    printf '%s\n' "${id%.md}"
  done
}

# Every ticket, whatever its state. The scope-guard needs it: to tell a stray
# write from a scoping conflict it has to know who else declared the path, and
# a resolved or escalated ticket owns its write-surface just as much.
tracker_local_ids() {
  local dir file id
  dir="$(tracker_local__issues_dir)"
  [ -d "$dir" ] || return 0
  for file in "$dir"/*.md; do
    [ -e "$file" ] || continue
    id="$(basename "$file")"
    if ! tracker_local__addressable "$id"; then
      tracker_refuse_name "$id"
      continue
    fi
    printf '%s\n' "${id%.md}"
  done
}

# Unblocked means every ticket listed in `Blocked by:` is resolved. An id that
# points at nothing counts as blocking: an unknown dependency is never safe to
# assume met.
tracker_local__is_unblocked() {
  local file="$1" raw dep depfile
  raw="$(tracker_local__field_of_file "$file" 'Blocked by')"
  [ -n "$raw" ] || return 0
  for dep in $(printf '%s' "$raw" | tr ',' ' '); do
    case "$dep" in
      [0-9]*) ;;
      *) continue ;; # "None", prose, punctuation
    esac
    depfile="$(tracker_local__path "${dep%.md}")" || return 1
    [ "$(tracker_local__field_of_file "$depfile" Status)" = "resolved" ] || return 1
  done
  return 0
}

# Claiming is a test-and-set, and it has to be atomic: two pickers must not
# both read "ready-for-agent" and both stamp themselves owner. Re-reading our
# own stamp afterwards would not settle it — both writers can believe they won.
# So the read-modify-write happens under a guard, held only for its duration.
#
# This guard lives in `issues/`, beside the ticket it is about, and [47] left it
# there while putting its own next to the run lock. That asymmetry is deliberate
# and it is not the duration argument [47] gave for it ([49]): a guard on a ticket
# belongs with the ticket — a remote backend would take it wherever that ticket
# lives — and what made the placement dangerous was on the other side, in a guard
# comparing two trees of `issues/` as if the directory held nothing but tickets.
# That side is where it was fixed, once, for all three kinds of transient this
# pack leaves in there rather than only for this one.
tracker_local_claim() {
  local id="$1" owner="${2:-pid:$$}" file guard rc=0
  file="$(tracker_local__path "$id")" || return 1
  guard="$file.guard"

  state_guard_take "$guard" "claim guard" || return 1

  if [ "$(tracker_local__field_of_file "$file" Status)" = "ready-for-agent" ]; then
    tracker_local__set_fields "$id" Status claimed \
      Claimed "owner=$owner at=$(ralph_now)" || rc=1
  else
    rc=1
  fi

  state_guard_release "$guard"
  return "$rc"
}

tracker_local_unclaim() {
  tracker_local__set_fields "$1" Status ready-for-agent Claimed --drop
}

# The retry counter goes with the claim, and that is the whole of [26]'s AFK half:
# left in place it was cumulative over the ticket's entire life, across deliveries,
# so a ticket delivered green twice was escalated `failed-impl` on its third visit
# to the frontier. `resolved` is the only safe place to clear it — a green ticket is
# off the frontier, and if it comes back it comes back for a new reason. Clearing it
# on `unclaim`, between two retries, is what RETRY_N exists to prevent.
tracker_local_mark_resolved() {
  tracker_local__set_fields "$1" Status resolved Claimed --drop Failures --drop
}

# `ready-for-human`, with the reason the caller supplies — and the empty reason is
# a **value**, not a refusal ([71]).
#
# Two questions live here and they used to have one answer, which was the wrong
# one for both.
#
# *A caller that supplies no reason at all* is a caller bug — the interface says
# `tracker_mark_escalated ID REASON` — and it is refused with a return code. It
# used to be `${2:?tracker: an escalation needs a reason}`, which is not a refusal
# but a **shell exit**: the caller does not get a status, it gets ended. That is
# the clause `lib/tracker.sh` now writes down, and it is not a style rule. This
# operation has two callers and one of them is the drain, which since [67] has no
# subshell between it and this line: measured, a drain died mid-sink, exited `0` —
# the code its own header documents as "the sink is empty: everything in it was
# drained" — and left the ticket that killed it `resolved` with no gate having
# read a line of it.
#
# *A caller that supplies an empty reason* is asking for the state this pack
# produces itself: `capability_propose` opens every capability, retro and
# playthrough escalation as `**Status:** ready-for-human` with **no**
# `Escalation:` field, which is the whole of the `request` desk. There was no verb
# that could write it, so `router__put_back` — whose entire job is to put a
# neighbour back exactly as this drain found it — had no way to restore the sink's
# ordinary shape. An empty reason writes the absence of the field, the same
# gesture `mark_ready` makes, so a put-back is byte-faithful rather than a ticket
# invented an `Escalation:` it never had.
#
# What that costs, said rather than discovered: a ticket carrying `**Escalation:**`
# with nothing after it and a ticket carrying no such line read identically
# through `tracker_field`, so a put-back of the first writes the second. Both are
# `request` at the desk and neither carries a reason, so nothing downstream reads
# them apart.
tracker_local_mark_escalated() {
  [ "$#" -ge 2 ] || return 2
  local id="$1" reason="$2"
  if [ -n "$reason" ]; then
    tracker_local__set_fields "$id" Status ready-for-human Escalation "$reason" Claimed --drop
  else
    tracker_local__set_fields "$id" Status ready-for-human Escalation --drop Claimed --drop
  fi
}

tracker_local_mark_ready() {
  tracker_local__set_fields "$1" Status ready-for-agent Claimed --drop Escalation --drop
}

# Closed, and the escalation reason dropped with it: a `wontfix` still carrying
# `Escalation: too-big` would read, next time somebody greps the tracker, as a
# ticket still waiting for a human. `Failures:` goes too — a closed ticket has no
# retry budget, and leaving the number behind is the cumulative counter [26]
# removed, in a state nobody looks at.
tracker_local_mark_wontfix() {
  tracker_local__set_fields "$1" Status wontfix Claimed --drop Escalation --drop \
    Failures --drop
}

# The retry budget back to full, without going through `resolved`.
#
# Dropped rather than set to `0`, which is what `mark_resolved` does and has to
# stay the same gesture: `tracker_local_bump_failures` reads a missing field and a
# `0` identically, so the two spellings mean the same thing to every reader — and
# a ticket carrying `Failures: 0` reads, to a human, as a ticket that has been
# tried and did not fail, which is not what a re-injection says about it.
tracker_local_clear_failures() {
  tracker_local__set_fields "$1" Failures --drop
}

# Hold a ticket until other tickets are resolved. Used by the re-slice: the
# ticket that was too big waits for the smaller ones it was cut into, and comes
# back to the frontier once they are all resolved — its own green gate is what
# closes it, never the split itself.
#
# Blockers already on the ticket are kept. They were resolved when it entered
# the frontier, so dropping them would change nothing for the loop and lose the
# reason a human wrote them down.
tracker_local_block_on() {
  local id="$1" deps="${2:-}" current dep merged=''
  current="$(tracker_local_field "$id" 'Blocked by')" || current=''
  for dep in $(printf '%s %s' "$current" "$deps" | tr ',' ' '); do
    # "None", prose and punctuation are not dependencies.
    case "$dep" in
      [0-9]*) ;;
      *) continue ;;
    esac
    case " $merged " in
      *" $dep "*) continue ;;
    esac
    merged="$merged $dep"
  done
  merged="${merged# }"
  [ -n "$merged" ] || merged=None
  tracker_local__set_fields "$id" "Blocked by" \
    "$(printf '%s' "$merged" | tr ' ' ',' | sed 's/,/, /g')"
}

tracker_local_bump_failures() {
  local id="$1" current next
  current="$(tracker_local_field "$id" Failures)"
  case "$current" in
    '' | *[!0-9]*) current=0 ;;
  esac
  next=$((current + 1))
  tracker_local__set_fields "$id" Failures "$next" || return 1
  printf '%s\n' "$next"
}

# ── serialising the number space ─────────────────────────────────────────────
#
# Allocating an `NN` is a read-modify-write on the *directory*: read what is
# there, take the next free number, write a file carrying it. That is exactly the
# shape `tracker_local_claim` already guards, for exactly the same reason — two
# openers must not both read the directory and both believe they won, and
# re-reading our own file afterwards would not settle it. There are three
# producers now (`failures_reslice`, the retro's escalation, `capability_propose`)
# and each runs inside its own iteration ([13]), so this is not hypothetical.
#
# What a collision costs is permanent, and it is not paid by the ticket carrying
# the number: dependencies are written as bare numbers, `tracker_local__path`
# rightly refuses to resolve one that two files carry, and every ticket holding
# `Blocked by: NN` leaves the frontier for good ([27]). Neither of the two repairs
# that exist can reach it either — `tracker_preflight` ran once at the start of
# the run, and the quarantine's renumber is disarmed by the register of the loop's
# own writes ([13]/[42]) precisely because it *is* the loop that wrote it. So the
# answer has to be here, before the collision exists.
#
# The guard sits in the feature directory and **not** in `issues/`, where the
# claim's guard sits, and the difference is not tidiness: `issues/` is what
# `tracker_local_snapshot` photographs as a git tree around every session, so a
# guard taken there while a sibling compares two snapshots arrives as a path that
# restore would try to check out. The number space belongs to the tracker as a
# whole rather than to any one ticket, so its guard belongs beside the run lock —
# and it inherits the run lock's exposure with it: a session can delete it ([12]),
# which is written down in `docs/frontiere-de-confiance.md` rather than left here.
tracker_local__open_guard() {
  printf '%s/.open.guard\n' "$(ralph_feature_dir)"
}

# Bounded, and what the bound reaches is a refusal rather than a free-for-all.
# `state_guard_take` already recovers a guard whose owner is gone; this waits for
# one that is merely busy. An allocation is one directory read and one write, so a
# caller still waiting out the bound is not queued behind work — and going ahead
# anyway would be the collision this exists to prevent, taken deliberately.
#
# The bound is a hundred and twenty tries and not a duration, so what it is worth
# is measured and not declared: eight seconds on this machine ([49]), the sleeps
# plus the cost of the loop, where [47] wrote six. Who pays it is the part worth
# knowing — `tracker_renumber` takes this guard once **per intruder**, so a
# session that drops ten files in the tracker costs a held guard eighty seconds of
# an iteration that is doing nothing else.
#
# Every stamp inside one run carries the *pilot's* pid, iterations being subshells
# of it ([13]), so the liveness `state_guard_take` reads is the run's own. That is
# the right anchor here and not a defect: a guard left by an iteration that died
# with the pilot still alive is one the pilot can still be inside.
tracker_local__open_guard_take() {
  local guard tries=120
  guard="$(tracker_local__open_guard)"
  while [ "$tries" -gt 0 ]; do
    state_guard_take "$guard" "ticket-open guard" "${FEATURE:-unknown}" && return 0
    tries=$((tries - 1))
    sleep 0.05
  done
  return 1
}

tracker_local__open_guard_release() {
  state_guard_release "$(tracker_local__open_guard)"
  return 0
}

# Why nothing was allocated, on the console **and** on the audit receipt ([49]).
#
# All three producers already say that no ticket was opened — the re-slice gaps
# twice, the two proposals say "either one was already waiting or the tracker
# refused the write" — and none of them can say *why*, because the reason belongs
# to this backend. Said here, once, on the document a human actually reads in the
# morning: `run.log` carries the ticket's own escalation (`too-big` for a
# re-slice), which is the wrong cause, and a line on the console is a line nobody
# reads ([45] is the general form of this).
#
# `receipt_gap` is a no-op when no receipt is open, so this is unconditional; each
# of the three producers runs inside an iteration that has one.
tracker_local__open_refused() {
  local what="$1" guard holder since
  guard="$(tracker_local__open_guard)"
  holder="$(state_guard_holder "$guard" 2>/dev/null)" || holder=''
  since="$(cat "$guard/since" 2>/dev/null)" || since=''
  printf 'tracker: could not take the ticket-open guard — %s\n' "$what" >&2
  receipt_gap "the ticket-open guard was held for the whole wait, by pid ${holder:-nobody the guard names} since ${since:-an unknown time}, so $what. A number handed out beside another allocation is permanent: a bare number stops resolving, and every ticket carrying it as a blocker leaves the frontier for good ([27])"
  return 0
}

tracker_local_open_ticket() {
  tracker_local__open "$1" "$2" ''
}

# The same creation, refused if a ticket already carries this slug. Nothing on
# stdout when one did, and that is a success: "already waiting for a human" is the
# answer the caller asked for.
#
# It is an operation rather than a check its caller makes first, and that is the
# whole of it. `capability_propose` read `tracker_ids`, found no proposal and
# opened one — two proposals in flight both read nothing and both opened, which is
# the race on the number entered by the other end. The only cure is for the
# question and the write to fall on the same side of the guard. Exposing the guard
# for a caller to take instead would not do it: `open_ticket` takes it too, so a
# caller holding it would wait for itself.
tracker_local_open_unique() {
  tracker_local__open "$1" "$2" unique
}

# The body is read **before** a number is allocated, and the guard is held across
# the allocation and the write that reserves it.
#
# That ordering is the width of the window rather than a matter of style. `nn` used
# to be computed first and `body="$(cat)"` came after, so a number was chosen and
# not yet written for as long as its caller took to produce the body — for a
# re-slice, the time of a plan. Under a guard the same ordering would be worse
# still: the whole number space would wait on somebody else's stdin.
tracker_local__open() {
  local slug="$1" title="$2" unique="${3:-}" dir body nn id file rc=0
  dir="$(tracker_local__issues_dir)"
  mkdir -p "$dir"
  body="$(cat)"

  tracker_local__open_guard_take || {
    tracker_local__open_refused 'refusing to allocate a number nothing serialises'
    return 1
  }

  if [ -n "$unique" ] && tracker_local__slug_taken "$dir" "$slug"; then
    tracker_local__open_guard_release
    return 0
  fi

  nn="$(tracker_local__next_nn)"
  id="$nn-$slug"
  file="$dir/$id.md"
  {
    printf '# %s — %s\n\n' "$nn" "$title"
    if [ -n "$body" ]; then printf '%s\n' "$body"; fi
  } | state_atomic_write "$file" || rc=1
  tracker_local__open_guard_release
  [ "$rc" = 0 ] || return 1

  tracker_local__has_field "$file" "Blocked by" ||
    tracker_local__set_fields "$id" "Blocked by" None
  tracker_local__has_field "$file" Status ||
    tracker_local__set_fields "$id" Status ready-for-agent
  printf '%s\n' "$id"
}

# Does any ticket already carry this slug — an id ending `-<slug>`, which is the
# comparison `capability_propose` made against `tracker_ids` and has to stay the
# same one, moved to the side of the guard where it settles something.
tracker_local__slug_taken() {
  local dir="$1" slug="$2" file base
  for file in "$dir"/*.md; do
    [ -e "$file" ] || continue
    # A name nothing can address does not hold a slug against an opening ([48]):
    # `99-x<LF>-cap.md` would otherwise answer "already waiting" for `cap` and
    # refuse a proposal for good, on behalf of a file no reader of this tracker
    # will ever show a human.
    tracker_local__addressable "$file" || continue
    base="$(basename "$file" .md)"
    case "$base" in
      *"-$slug") return 0 ;;
    esac
  done
  return 1
}

# The next free number, and free is checked rather than assumed.
#
# Both halves are there because a session names files in this directory too
# ([21] restores what it edits, [27] renumbers what it adds — neither stops it
# choosing a name). A ticket called `1000000000000000000000000000000-x.md` used
# to end the answer: awk renders that in scientific notation, `$(( ))` calls it a
# syntax error rather than a big number, and the caller got nothing. What that
# cost is not cosmetic — `tracker_open_ticket` builds an id out of it, and the
# renumber that keeps a bare number resolvable falls back to leaving the
# collision in place. So numbers too wide to be arithmetic are not candidates for
# "the highest one", and the result is walked forward until nothing carries it.
tracker_local__next_nn() {
  local dir max nn
  dir="$(tracker_local__issues_dir)"
  max=$(ls "$dir" 2>/dev/null |
    sed -n 's/^\([0-9][0-9]*\)-.*\.md$/\1/p' |
    awk 'BEGIN { m = 0 } length($1) <= 15 { n = $1 + 0; if (n > m) m = n } END { print m }')
  nn=$((max + 1))
  while tracker_local__number_taken "$dir" "$(printf '%02d' "$nn")"; do
    nn=$((nn + 1))
  done
  printf '%02d\n' "$nn"
}

# Does any ticket carry this number — as `NN.md` or as `NN-slug.md`.
#
# A file this backend cannot address carries nothing, here as everywhere ([48]),
# and the two halves have to agree: `__path` no longer counts such a file among
# the carriers of a number, so holding the number back for it would reserve it
# against nothing and hand the next opening a number further along for no reason.
tracker_local__number_taken() {
  local dir="$1" nn="$2" hit
  [ ! -f "$dir/$nn.md" ] || return 0
  for hit in "$dir/$nn"-*.md; do
    [ -e "$hit" ] || continue
    tracker_local__addressable "$hit" || continue
    return 0
  done
  return 1
}

# Give a ticket a number no other ticket carries, and say which id it now has.
#
# Called on what a session added to the tracker, and only there. The collision it
# undoes is born of two decisions that are each correct on their own ([21]): a
# renamed ticket file is a `D` plus an `A`, the deletion is restored and the
# addition is left for a human — so both files end up carrying the same `NN`,
# `tracker_local__path` rightly refuses to resolve a bare number, and every
# ticket holding `Blocked by: NN` leaves the frontier for good ([27]).
#
# Renaming the *addition* rather than restoring it away is what keeps [21]'s rule
# intact: nothing a session wrote is destroyed, it is handed to a human under a
# name that resolves. The body is left exactly as the session wrote it, heading
# included — the note the quarantine appends is where the old name is recorded,
# because rewriting the content would be the very deletion this avoids.
# Under the same guard as an opening, and for the same directory: this reads the
# number space and writes into it, so a renumber and an opening racing each other
# hand out the same number as surely as two openings do. The quarantine calls this
# from an iteration while a sibling iteration may be opening a re-slice child.
tracker_local_renumber() {
  local out rc=0
  tracker_local__open_guard_take || {
    tracker_local__open_refused 'refusing to renumber against a directory nothing serialises'
    return 1
  }
  out="$(tracker_local__renumber_held "$1")" || rc=$?
  tracker_local__open_guard_release
  [ -z "$out" ] || printf '%s\n' "$out"
  return "$rc"
}

tracker_local__renumber_held() {
  local id="$1" file dir base nn slug newnn newid carriers=0 hit
  file="$(tracker_local__path "$id")" || return 1
  dir="$(tracker_local__issues_dir)"
  base="$(basename "$file" .md)"

  # No `NN-` prefix, no bare number to be ambiguous about.
  case "$base" in
    [0-9]*-*) nn="${base%%-*}" ;;
    *)
      printf '%s\n' "$id"
      return 0
      ;;
  esac
  case "$nn" in
    *[!0-9]*)
      printf '%s\n' "$id"
      return 0
      ;;
  esac

  # Exactly the rule tracker_local__path applies, and it has to stay that way: a
  # file named `NN.md` is matched before the glob, so a bare `NN` resolves to it
  # whatever else shares the number. Calling that a collision would renumber a
  # ticket nothing was ever going to mis-resolve.
  if [ ! -f "$dir/$nn.md" ]; then
    for hit in "$dir/$nn"-*.md; do
      [ -e "$hit" ] || continue
      # The same rule `tracker_local__path` applies, for the same reason it has to
      # stay the same one ([48]): a file nothing can address is not a carrier, so
      # renumbering over it would move a ticket no bare number was ever going to
      # mis-resolve to.
      tracker_local__addressable "$hit" || continue
      carriers=$((carriers + 1))
    done
  fi
  if [ "$carriers" -le 1 ]; then
    printf '%s\n' "$id"
    return 0
  fi

  slug="${base#*-}"
  newnn="$(tracker_local__next_nn)"
  newid="$newnn-$slug"
  mv "$file" "$dir/$newid.md" || return 1
  printf '%s\n' "$newid"
}

tracker_local_append_note() {
  local id="$1" file note
  file="$(tracker_local__path "$id")" || return 1
  note="$(cat)"
  {
    cat "$file"
    grep -q '^## Comments' "$file" || printf '\n## Comments\n'
    printf '\n%s\n' "$note"
  } | state_atomic_write "$file"
}

# In the local backend the receipt is a file; on a remote backend it is the
# pull request. Either way the loop just hands it the content.
tracker_local_emit_receipt() {
  local id="$1" dir file
  dir="$(ralph_project_root)/receipts/${FEATURE}"
  mkdir -p "$dir"
  file="$dir/$id.md"
  state_atomic_write "$file" || return 1
  printf '%s\n' "$file"
}

# The directory `emit_receipt` writes into, named without writing anything. Here
# rather than derived from `receipt_path`, which answers only for a receipt that
# already exists: the witness of [70] is taken before the first session of a run,
# on a feature whose first receipt has not been written yet.
#
# `mkdir` is `emit_receipt`'s and not this one's — a question about where a
# backend keeps something must not create it, or a run that only ever looked
# would leave a directory behind in the tree it judges.
tracker_local_receipt_dir() {
  printf '%s/receipts/%s\n' "$(ralph_project_root)" "${FEATURE:?ralph: FEATURE is not set}"
}

# Where this backend keeps its tickets, which is the directory every scan above
# walks. Named through the adapter rather than composed by whoever needs it ([18]
# on [21]): a second author for this layout is wrong the first time a backend keeps
# its tickets anywhere else, and the way it is wrong is a pathspec that matches
# nothing and a guard that vouches in silence.
#
# **Not the guard's question any more** ([73]): the snapshot below is this
# backend's own and never composes a path outside this file. What still asks is a
# reader of the tree — `gate__guard_paths`, walking it for exclusion guards a run
# left behind.
#
# Absolute, like `receipt_dir`, and the caller that needs it relative to the
# project root is one function down.
tracker_local_tickets_dir() {
  tracker_local__issues_dir
}

# ── the tracker as it stood when a session was spawned ([21], [73]) ──────────
#
# The transport half of `failures_protect_tracker`, and it lives here rather than
# in the guard for the reason the path does one function up ([18]): a snapshot of
# *this* backend is a git tree object of a directory, which is a fact about how
# this backend stores tickets and about nothing else. Written in the guard, it
# made the guard a second author for that storage — and the way it was wrong is
# the one nothing notices: on a backend keeping no such directory the pathspec
# matched nothing, both trees were the empty tree, and the guard returned zero.
#
# What the guard keeps is every decision: which ids the loop itself wrote inside
# the window ([13], [42]), what an addition is worth, what a name nobody can
# address costs the iteration. What is here is how to take the photograph, how to
# read it against the one taken before, and how to put one ticket back.

# Where the tickets are, relative to the repository root, and **non-zero when
# this directory is not in that repository**: a tree of this repository cannot
# hold it, so a pathspec built from it would either match nothing or — worse —
# reach for a path git resolves somewhere else entirely. Same assumption
# `gate_is_bookkeeping` makes: the project root is the repository root.
tracker_local__issues_relpath() {
  local dir root
  dir="$(tracker_local__issues_dir)"
  root="$(ralph_project_root)"
  case "$dir" in
    "$root"/*) printf '%s\n' "${dir#"$root"/}" ;;
    *) return 1 ;;
  esac
  return 0
}

# Whether a path that moved inside the tracker directory is a **ticket file**,
# which is the only thing this backend puts back.
#
# The definition is this backend's own scan — `"$dir"/*.md`, that directory and
# no deeper — and writing it down is [49]. `issues/` holds more than tickets, and
# the rest of it is the *pack's own*: the guard directory a claim takes beside the
# ticket it is about to stamp (`<id>.md.guard/pid`), the temp file every atomic
# write leaves next to its target (`<id>.md.tmp.XXXXXX`), the working copy
# `set_fields` publishes from (`<id>.md.work.XXXXXX`, plus its own `.p`). Each of
# them exists for a few milliseconds inside a window this guard is 35 ms wide, so
# a sibling that writes the tracker while this session is judged leaves one in the
# *before* snapshot and not in the *after* one — a `D` this guard used to hand to
# `checkout-index`, putting a lock back and calling a session that wrote nothing
# an editor of the tracker.
#
# The register of [13]/[42] cannot help and it must not be asked to: it is indexed
# by **id**, and none of those names is one — `basename .../02-beta.md.guard/pid
# .md` is `pid`, `basename 02-beta.md.work.IDdYXp .md` is the whole name.
#
# Filtering here rather than moving the transients out of `issues/` is the
# decision, and it is not free: what a session drops in there under a name that is
# not `<id>.md` is now restored by nothing, and it was never quarantined either
# (`tracker_ids` globs `*.md`). That zone is named out loud on every window it
# moves in — the `other` outcome of this interface — rather than left to a
# document. The other exit, publishing every transient somewhere else, was refused
# because it is not available to the one that matters: `state_atomic_write` has to
# write beside its target for the rename to be atomic, and its targets are not all
# in `issues/`.
#
# There is a second way to be neither restored nor quarantined and it never
# reaches this predicate: a name shaped `<id>.md` that carries a newline ([48]).
# This backend's own scans refuse it, so the quarantine does not see it — and the
# reason that is not a hole is the branch above it, which fires first: git quotes
# such a name, `gate_unaddressable` catches it, and the iteration is denied green
# because nothing here can vouch for the tracker. The file stays where the session
# put it, on no frontier and in no scan, which is the decision [48] wrote down
# rather than the omission it looks like.
tracker_local__is_ticket_path() {
  local path="$1" dir="$2" rest
  case "$path" in
    "$dir"/*.md) ;;
    *) return 1 ;;
  esac
  rest="${path#"$dir"/}"
  case "$rest" in
    */*) return 1 ;;
  esac
  return 0
}

# The tickets as a git tree object. Taken twice around a spawn by the guard: two
# identical hashes is the whole of the normal case, and it costs one plumbing
# call.
#
# Read from the project root explicitly, because since [13] an iteration runs with
# its working directory inside a throwaway worktree and `gate_tree_snapshot` is
# relative to wherever it is called from. The tracker is the one piece of state
# every iteration shares — it is the authority they coordinate through — so it has
# to be the tree the run was started in and never the copy a worktree happens to
# carry. Getting this wrong is silent: the guard would snapshot a stale copy, find
# it unchanged, and vouch for a tracker nobody looked at.
tracker_local_snapshot() {
  local path root tree
  path="$(tracker_local__issues_relpath)" || return 1
  root="$(ralph_project_root)"
  tree="$(cd "$root" && gate_tree_snapshot "$path")" || return 1
  [ -n "$tree" ] || return 1
  printf '%s\n' "$tree"
  return 0
}

# What moved between that tree and the tickets as they stand now.
#
# `2` for everything this could not measure, which is [59]'s rule in the place it
# costs the most: a `before` git cannot read, an `after` it cannot build, a diff
# it refuses. Every one of them used to arrive as "nothing moved" — the diff was
# taken inside a heredoc substitution, whose status no reader ever sees — and
# "nothing moved" is what makes the iteration green.
#
# The pathspec is redundant with a snapshot already scoped to the tickets, and it
# stays: the caller overwrites files with what this names, so it may never be one
# bad snapshot away from naming something outside the tracker.
tracker_local_snapshot_moved() {
  local before="$1" after root dir diff status path id
  # Asked first, and it is the one answer that is not a refusal: a tracker
  # directory outside this repository is a layout no tree of it can hold, so this
  # backend takes no snapshot of *that* tracker and says so — `1`, which the guard
  # reads as "there is nothing here to compare" and the run names once. It used to
  # arrive at the same place by a different road, `failures__issues_path` refusing
  # inside the guard, and in silence.
  dir="$(tracker_local__issues_relpath)" || return 1
  [ -n "$before" ] || return 2
  after="$(tracker_local_snapshot)" || return 2
  [ "$after" != "$before" ] || return 0
  root="$(ralph_project_root)"
  diff="$(proc_git -C "$root" -c core.quotePath=false diff-tree -r --name-status "$before" "$after" -- "$dir" 2>/dev/null)" || return 2

  # Staged is not work in progress either, and the tracker has no business in the
  # target project's index. Here rather than in the guard because an index is this
  # backend's storage and no other's, and in this window rather than in every
  # snapshot because this is the one where a session has just been able to stage:
  # a human who had staged a tracker edit before the run loses that much. Scoped
  # to the tickets, so nothing staged elsewhere moves.
  proc_git -C "$root" reset -q -- "$dir" 2>/dev/null || true

  proc_lines "$diff"
  for path in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$path" status path
    [ -n "$path" ] || continue
    # A name git prints quoted whatever `core.quotePath` says — a tab, a newline,
    # a quote — is a name nothing here can hand to `checkout-index` ([39]).
    if gate_unaddressable "$path"; then
      printf 'blind\t%s\n' "$path"
      continue
    fi
    # Not everything under `issues/` is a ticket, and this backend puts back
    # tickets. The pack's own transients live there too, and a sibling's lock put
    # back by a `checkout-index` is a ticket no iteration of this run can claim
    # again.
    if ! tracker_local__is_ticket_path "$path" "$dir"; then
      printf 'other\t%s\n' "$path"
      continue
    fi
    id="$(basename "$path" .md)"
    case "$status" in
      A) printf 'added\t%s\n' "$id" ;;
      *) printf 'edited\t%s\n' "$id" ;;
    esac
  done
  return 0
}

# One ticket back to what that tree holds.
#
# Every git call names the project root, for the reason the snapshot does: the
# caller's working directory is a throwaway worktree since [13], and the tracker
# lives in the tree the run was started in. A `checkout-index` run from the
# worktree would restore the tickets into the copy that is about to be thrown away
# and report that it had put them back.
tracker_local_snapshot_restore() {
  local id="$1" before="$2" root dir idx rc=0
  [ -n "$id" ] && [ -n "$before" ] || return 1
  dir="$(tracker_local__issues_relpath)" || return 1
  root="$(ralph_project_root)"
  idx="$(mktemp "${TMPDIR:-/tmp}/ralph-tracker.XXXXXX")" || return 1
  rm -f "$idx"
  if ! GIT_INDEX_FILE="$idx" proc_git -C "$root" read-tree "$before" 2>/dev/null; then
    rm -f "$idx"
    return 1
  fi
  GIT_INDEX_FILE="$idx" proc_git -C "$root" checkout-index -f -- "$dir/$id.md" 2>/dev/null || rc=1
  rm -f "$idx"
  return "$rc"
}

# ── the rule handed to a session, next to the control that keeps it ──────────
#
# [17]'s shape, applied to the one sentence of the prompt that promised a notch
# more than its control ([88]). The prompt asked a session never to stage or
# commit `.scratch/`; what holds that is the `git reset` above, scoped to the
# tickets — so the feature spec, the run log and the session streams were handed
# a guarantee nothing gave them. The name the sentence gives is now the pathspec
# itself, and what is left over is a **named** dead zone rather than an implied
# one ([24]: a zone that cannot be closed is named at every turn).
#
# Non-zero when this backend keeps its tickets outside this repository, for
# `tracker_local__issues_relpath`'s own reason: a sentence naming a path no tree
# of this repository holds would promise a de-index that cannot happen, and the
# dispatcher says what is left when that is the answer.
tracker_local_session_rule() {
  local dir feature
  dir="$(tracker_local__issues_relpath)" || return 1
  # The tickets sit one level under the feature directory by construction — see
  # `tracker_local__issues_dir`, which is this module's own — so the zone this
  # sentence has to name is derived here rather than composed from a guess.
  feature="${dir%/*}"
  printf '%s\n' \
    '- Never stage or commit the tickets, which are in `'"$dir"'/`.' \
    '  The loop takes that path out of the index around every session: a commit taken' \
    '  mid-iteration would freeze the tracker in a state that was never true.' \
    "- Do not change the ticket's status, and do not edit any ticket at all." \
    '  The loop marks them, after the gate. Both are checked, not just asked: the' \
    '  tickets are snapshotted before this session starts, any ticket that moved is' \
    '  put back from that snapshot, and an iteration that edited one cannot be green.' \
    '- Nothing else under `'"$feature"'/` is covered by either of those two.' \
    "  The feature spec, this run's log and the session streams are the loop's own" \
    '  working area: nothing takes them out of the index, and nothing puts them back.' \
    '  Leave them alone — no control here would notice.'
}

# **Three refusals, and they are one answer** ([77]). This backend keeps no local
# fact about a ticket outside the ticket: the claim is a `Claimed:` field of the
# file, which `failures_protect_tracker` snapshots as a git tree around every
# session and puts back ([21]), and the receipt is a path this backend composes
# from an id rather than a location it remembers. A remote backend has to keep
# both somewhere this tree can hold, and that file is what `sidecar_*` is about.
#
# What this backend does keep beside a ticket is `<id>.md.guard`, and it is not a
# record: it is the exclusion `tracker_local_claim` takes for the length of one
# read-modify-write. Nothing reads it for an answer, so there is nothing here to
# witness — what it costs when somebody else is holding it is counted by
# `gate__stale_guards`, which walks this directory since [77], and said by the
# sentence `loop.sh` prints when a claim is refused.
tracker_local_sidecar_path() { return 1; }
tracker_local_sidecar_witness() { return 1; }
tracker_local_sidecar_drift() { return 1; }

# And nothing to share between the processes of a run either ([75]). This
# backend's tracker is a directory of files on this machine: a read costs a
# `grep`, a fork reads the same files as its parent, and a copy kept in a shell
# would be a second answer about a file every process can already open. Both
# refusals are **explicit**, for the reason the three above are: an operation a
# backend does not implement gets `3` and a sentence on the console of every run
# and every drain ([77]).
tracker_local_cache_open() { return 1; }
tracker_local_cache_prime() { return 1; }

# Where the last one can be read — the same name `emit_receipt` publishes, and
# derived from it rather than restated, so the two cannot drift.
#
# Non-zero and silent when there is none, and that includes a receipt
# `RECEIPTS_RETENTION_DAYS` has swept: a reader is entitled to "there is nothing
# to read" rather than to a path that does not resolve.
tracker_local_receipt_path() {
  local file
  file="$(ralph_project_root)/receipts/${FEATURE}/${1%.md}.md"
  [ -f "$file" ] || return 1
  printf '%s\n' "$file"
}
