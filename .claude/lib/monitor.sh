# shellcheck shell=bash
# The smart-zone net, and the two deadlines beside it.
#
# Slicing tickets small enough is a design intention; this is the runtime
# guarantee behind it. A session whose context crosses the soft limit is sent
# SIGTERM before it can drift toward the ~200K dumb-zone frontier, where
# reasoning quality collapses and the work silently gets worse.
#
# The signal comes from the session's own stream: every `assistant` event
# carries message.usage, and the context at that call is
#
#   input_tokens + cache_creation_input_tokens + cache_read_input_tokens
#   + output_tokens
#
# Cache reads count — cached or not, those tokens are in the window. On a real
# session the system prompt alone puts the floor around 20K.
#
# No jq: the pack runs with nothing installed, and these are flat integers.
#
# Watching costs nothing per tick, and that is deliberate. Two earlier shapes
# were measured against a real-sized stream and both scaled with the session
# rather than with what it had just written: re-reading the file from the top on
# every tick (a line count plus `tail -n +N`) cost 0.36 s per tick on a 20 MB
# stream, and extracting each figure with `sed` forked four processes per event
# — 21 s of CPU for a single pass over that same stream. A session emits tens of
# megabytes and is watched for tens of minutes, so both costs are paid thousands
# of times, against the very session and test suite they are competing with.
#
# ── the two deadlines ────────────────────────────────────────────────────────
#
# The net above bounds a session's *context*. It does not bound its time, and
# what it watches is the stream: a `claude` that hangs without emitting a token
# is bounded by nothing at all, which for an AFK run is the most expensive
# failure there is — a night that grinds nothing and never gives the terminal
# back ([23]).
#
# So two, and one of them is not enough:
#
#   SESSION_STALL_TIMEOUT   the session wrote nothing at all for this long. Short,
#                           and it is the one that catches a hang.
#   SESSION_TIMEOUT         the session has been running this long, whatever it
#                           wrote. Generous, and it is the one that catches a
#                           session looping over an edit it cannot get right: a
#                           stream that progresses is not proof of progress.
#
# There is a second reason for the wall clock, and it is a trust boundary rather
# than a design taste. The stall deadline reads the session's own stream, and the
# session writes that stream: it is `claude`'s stdout, and whatever `claude` hands
# its stdout to writes it too. Since [97] nothing *else* can — the stream is a file
# with no name, opened by `session_spawn` before the session exists — but a session
# that emitted one byte a second would still defeat the stall and nothing else.
# The wall clock is measured from the spawn, so there is nothing a session can
# write that moves it.
#
# Both are measured with SECONDS, the shell's own clock. No fork per tick, and no
# drift either: counting ticks would have to assume every tick costs 0.1 s, which
# is exactly what stops being true on the 20 MB stream the loop above was
# rewritten for — a deadline that stretches with the size of the session is not a
# deadline. The price is granularity, and it is worth stating because a test has
# to live with it: SECONDS is an integer, so a deadline fires anywhere between
# limit-1 and limit+1 seconds. Noise against the shipped 1800 s; a constant of
# coverage in a test that measures seconds.
#
# What that band means at the bottom of its range was found the expensive way
# ([38]), and it is worth one more sentence because two tests of this file had
# already walked into it: at limit=1 the lower bound is *zero*. `idle` below is
# sampled at the spawn, so the very first tick to cross a second boundary already
# satisfies the comparison — measured on the machine this pack is written on, a
# stall of 1 fires within 0.3 s of silence 38 times out of 120. Nothing shipped is
# anywhere near that; the default is 1800. But a test that sets it to 1 to keep
# itself short is not measuring a hung session, it is measuring a session
# terminated before it wrote its first line, and the fake `claude` it thinks it is
# watching has not been `exec`ed yet.

# Sets MONITOR_INT to the integer value of a flat JSON key, or to nothing if the
# key is absent. The opening quote is what makes a key never match a longer one:
# "input_tokens" must not be found inside "cache_read_input_tokens", and there
# the preceding character is an underscore rather than a quote.
#
# The match is the *last* occurrence, so a key quoted inside a tool result
# cannot shadow the real field — and being inside a string, its quotes are
# escaped anyway, which is why anchoring on `{` or `,` as well was unreachable
# defense: no test could distinguish it, so it is gone.
#
# Parameter expansion, not sed: this runs once per key per stream line.
monitor__int() {
  local line="$1" rest
  rest="${line##*\"$2\":}"
  if [ "$rest" = "$line" ]; then
    MONITOR_INT=""
    return 0
  fi
  MONITOR_INT="${rest%%[!0-9]*}"
}

# Sets MONITOR_TOKENS to the context size one stream event reports, or to
# nothing when it reports none. A setter rather than an echo for the same
# reason: `$(...)` on every line is a forked subshell on every line.
monitor__tokens_of() {
  local line="$1" total=0 found=0 key
  MONITOR_TOKENS=""
  case "$line" in
    *'"usage"'*) ;;
    *) return 0 ;;
  esac
  for key in input_tokens cache_creation_input_tokens cache_read_input_tokens output_tokens; do
    monitor__int "$line" "$key"
    if [ -n "$MONITOR_INT" ]; then
      total=$((total + MONITOR_INT))
      found=1
    fi
  done
  [ "$found" = 1 ] || return 0
  MONITOR_TOKENS="$total"
}

# The same answer on stdout, for callers that want a value rather than a
# variable.
monitor_context_tokens() {
  monitor__tokens_of "$1"
  [ -n "$MONITOR_TOKENS" ] && printf '%s\n' "$MONITOR_TOKENS"
  return 0
}

# A deadline read the way GATE_TIMEOUT reads one: zero, empty or non-numeric is
# no deadline at all. A project that could not say "off" would have to write a
# huge number instead, and then a typo would be a deadline nobody chose.
monitor__deadline() {
  case "${1:-0}" in
    '' | *[!0-9]*) printf '0\n' ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# Terminating a session, which is one act in two halves.
#
# TERM to the whole process tree and not to `claude` alone: a session runs tool
# processes of its own, and a dev server or a build a Bash tool started outlives
# the session killed above it. Same walk as the gate's deadline, one primitive
# since [23] gave it a second caller.
#
# Then the half a TERM cannot promise. A TERM is a request — `claude` honours it
# and shuts down — and a session that does not honour it hangs the run, because
# the collection in `session_spawn` waits for the exit status of a child that
# never exits ([28]). Without the KILL that follows, a deadline bounds the moment
# the loop *asks* a session to stop and not the moment it gets it back, which is
# half of the guarantee this whole file claims to give.
#
# The reaper is a process of its own, and that is load-bearing twice over. `wait`
# takes no timeout on bash 3.2, and this function has to return *now*: what
# follows it in `session_spawn` is the one collection a graceful stop has to
# survive ([25], [28]), and doing the grace inline here would move that window
# somewhere no test of [28] is looking. Its pid is left in MONITOR_REAPER, and
# whoever spawned the session collects it.
monitor__terminate() {
  local pid="$1" grace owner
  grace="$(monitor__deadline "${SESSION_KILL_GRACE:-30}")"
  proc_kill_tree "$pid"
  [ "$grace" -gt 0 ] || return 0
  # This shell wants the KILL, so it names itself before the fork ([125]).
  proc_self
  owner="$PROC_SELF"
  monitor__reaper "$owner" "$pid" "$grace" &
  MONITOR_REAPER=$!
  return 0
}

# Sleeps in one-second steps, so killing it leaves at most a one-second orphan
# behind, and gives up the moment the session is gone — which is what makes the
# ordinary case free: `session_spawn` kills this the instant the session is
# collected, and a TERM that was honoured means that is immediately.
#
# Both halves of that sentence moved into `proc_countdown` in [36], where the
# gate's watchdog answers the same requirement: a deadline may only fire while the
# shell that armed it is still there to want the kill, and only at a target that
# still answers to the parent it answered to when the deadline was armed.
#
# The gap between the two deadlines was never about care, and writing it down is
# half of what [36] delivers. This one already gave up on a dead target, which
# bounded how stale its pid could be to a second; the watchdog checked nothing at
# all and slept for GATE_TIMEOUT, which is 1800 by default. Same fault, two orders
# of magnitude apart — and the reason the same fix is worth its lines here is the
# case this one cannot bound on its own: a run killed while the grace is running
# leaves this holding a pid for up to SESSION_KILL_GRACE with nobody left to want
# it dead.
#
# What that costs, written as a choice: a session that was sent a TERM in the
# instant before its run was killed is no longer KILLed thirty seconds later, so it
# stays alive, orphaned, spending subscription quota — which is exactly what
# happens at every *other* instant a run is killed, there being no reaper in flight
# then. The KILL was an accident of timing rather than a promise, and the trade for
# keeping it would be a signal sent to a process tree on behalf of a run that no
# longer exists.
monitor__reaper() {
  local owner="$1" pid="$2" grace="$3" parent
  parent="$(proc_parent_of "$pid")"
  [ -n "$parent" ] || return 0
  proc_countdown "$owner" "$grace" "$pid" || return 0
  [ "$(proc_parent_of "$pid")" = "$parent" ] || return 0
  proc_kill_tree "$pid" KILL
  return 0
}

# Watch a session's stream while it runs. Returns 0 if it finished on its own,
# non-zero if the monitor terminated it.
#
# Two outputs beside the return code, both read by `session_spawn` in the shell
# that called this: MONITOR_STOPPED says *why* the session was terminated, and
# MONITOR_REAPER holds the process that will KILL it if the TERM goes unanswered.
# Why the reason cannot be the return code: a child killed by a signal answers
# 143 whatever it was killed for, and a `claude` that traps TERM and shuts down
# cleanly answers 0 — so the exit status of a terminated session says nothing at
# all about the deadline that terminated it ([28]).
#
# The stream is read forward from FD, the read end of a file `session_spawn`
# opened and unlinked before the session existed ([97]), so each tick picks up
# exactly where the last one stopped and costs only what the session has written
# since.
#
# **And this is the stream's only reader**, which is the half of [97] that is not
# about the name. Four tiers draw an answer out of a session's stream, the retro
# a dozen of them, and each used to `grep` the file from its first byte. A file
# with no name gives no way back to its first byte: a descriptor does not rewind,
# `/dev/fd/N` is a `dup` of it on darwin — offset and all — and nothing this pack
# promises to run with can `lseek`. So every line read here is also kept, in
# MONITOR_LINES, in the memory of the shell that asked for the session, and that
# copy is what every later reading reads (`session_stream`). What it costs is the
# size of the stream, once, in that shell; the copies a reader makes are in its own
# pipeline and gone with it. The peak context is kept the same way, in
# MONITOR_PEAK: it used to be written beside the stream, to a file named
# `<stream>.tokens` that any process could rewrite before the journal read it.
monitor_watch() {
  local fd="$1" pid="$2" limit="${3:-${SOFT_LIMIT_TOKENS:-150000}}"
  local line alive rc=0
  local stall wall started idle

  MONITOR_STOPPED=''
  MONITOR_REAPER=''
  monitor_forget
  stall="$(monitor__deadline "${SESSION_STALL_TIMEOUT:-0}")"
  wall="$(monitor__deadline "${SESSION_TIMEOUT:-0}")"

  started=$SECONDS
  idle=$SECONDS

  while :; do
    if kill -0 "$pid" 2>/dev/null; then alive=1; else alive=0; fi

    # A tick can land in the middle of a write, so a trailing partial line is
    # carried over to the next one instead of being parsed as if it were whole.
    # Half a line is still the session writing, and the stall deadline has to
    # count it as one: a stream that arrives in slow halves would otherwise look
    # exactly like silence, and the session would be killed for writing.
    while IFS= read -r -u "$fd" line ||
      { MONITOR__PARTIAL="$MONITOR__PARTIAL$line"; [ -z "$line" ] || idle=$SECONDS; false; }; do
      line="$MONITOR__PARTIAL$line"
      MONITOR__PARTIAL=''
      idle=$SECONDS
      MONITOR_LINES[${#MONITOR_LINES[@]}]="$line"
      monitor__tokens_of "$line"
      [ -n "$MONITOR_TOKENS" ] || continue
      if [ "$MONITOR_TOKENS" -gt "$MONITOR_PEAK" ]; then
        MONITOR_PEAK="$MONITOR_TOKENS"
      fi
      if [ "$MONITOR_TOKENS" -ge "$limit" ]; then
        # Graceful: the session gets a chance to stop cleanly, and the loop
        # treats the iteration as a non-success rather than a resolution.
        MONITOR_STOPPED=soft-limit
        break
      fi
    done

    # Asked after the read and not before it: a tick that has just picked up a
    # line has, by definition, seen the session write. And asked only of a session
    # that was still running when this tick began — a deadline bounds something
    # that is still going, so a session which finished during its last silent
    # second is finished and not hung. The soft limit above is deliberately not
    # under the same condition: crossing it is a property of what the session
    # wrote, not of when it died. What is left is one tick of window, the process
    # dying between the check at the top of the loop and this line; it is the same
    # window `proc_collect` documents and the same trade — it would cost a green
    # session a retry, never a red one a pass, and no test can pin it down.
    if [ "$alive" = 1 ] && [ -z "$MONITOR_STOPPED" ] && [ "$stall" -gt 0 ] &&
      [ "$((SECONDS - idle))" -ge "$stall" ]; then
      MONITOR_STOPPED=stall
    fi
    if [ "$alive" = 1 ] && [ -z "$MONITOR_STOPPED" ] && [ "$wall" -gt 0 ] &&
      [ "$((SECONDS - started))" -ge "$wall" ]; then
      MONITOR_STOPPED=wall
    fi
    if [ -n "$MONITOR_STOPPED" ]; then
      monitor__terminate "$pid"
      rc=1
      break
    fi

    # Read once more after noticing the process was gone: nothing is missed.
    [ "$alive" = 1 ] || break
    sleep 0.1
  done

  return "$rc"
}

# What the session wrote after this monitor stopped watching: the lines of a
# graceful shutdown after a TERM, and anything still arriving when a session it
# did not stop was found gone. Called by `session_spawn` once the session has
# been collected and its group swept, so that the copy every reader reads is the
# whole stream and not the part that came while somebody was looking — a lens the
# watchdog cut short still speaks through its last event ([43]).
#
# An unterminated last line is kept as a line. `grep` read the file that way when
# the stream had a name, and a session killed in the middle of its last write
# must not lose the half it wrote.
monitor_drain() {
  local fd="$1" line
  while IFS= read -r -u "$fd" line; do
    MONITOR_LINES[${#MONITOR_LINES[@]}]="$MONITOR__PARTIAL$line"
    MONITOR__PARTIAL=''
  done
  line="$MONITOR__PARTIAL$line"
  MONITOR__PARTIAL=''
  [ -z "$line" ] || MONITOR_LINES[${#MONITOR_LINES[@]}]="$line"
  return 0
}

# No stream at all, which is what a session that was never spawned has — and not
# the stream of the session before it, which is what a refused spawn would
# otherwise leave every reader reading. Called by `monitor_watch` and by
# `session_spawn` before it opens anything. Never assigned when this file is
# sourced, for MONITOR_LINES: an array of no elements is a name `set -u` calls
# unbound in this shell, and the pack's census of its globals reads each one.
monitor_forget() {
  MONITOR_LINES=()
  MONITOR_PEAK=0
  MONITOR__PARTIAL=''
  return 0
}

# The half line a tick found at the end of what had been written so far, carried
# to the next tick and from the last one to `monitor_drain`.
MONITOR__PARTIAL=''

# The largest context the session's stream reported, for the journal and the
# audit receipt. Zero when nothing reported one.
MONITOR_PEAK=0

monitor_peak_tokens() {
  printf '%s\n' "${MONITOR_PEAK:-0}"
}
