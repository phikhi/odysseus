# shellcheck shell=bash
# The shared core of the two remote tracker backends ([18]).
#
# `tracker-github.sh` and `tracker-gitlab.sh` implement the adapter interface of
# `lib/tracker.sh`; everything they have in common is here, and what differs
# between two forges is a table each of them publishes as
# `tracker_<backend>_forge_spec KEY`. That split is the point: a reader comparing
# the two backends reads two short tables, and a reader asking what a remote
# backend *does* reads one file.
#
# Not called `tracker-remote.sh`, and the name is load-bearing: `tracker__dispatch`
# routes `TRACKER_BACKEND=<name>` to `tracker_<name>_<op>`, so a shared core whose
# functions were named `tracker_remote_*` would make `TRACKER_BACKEND=remote` a
# half-working backend that answers some operations and silently mis-answers the
# rest. `forge_` cannot be reached that way: `TRACKER_BACKEND=forge` finds no
# `tracker_forge_frontier` and the dispatcher refuses out loud.
#
# ## The state model, and why it is the same one
#
# A ticket is an issue. **The pack's fields live in the issue body**, exactly as
# they live in a markdown file on the local backend, read with the same tolerant
# form (`**Name:** v` or `Name: v`) and written back in the bold form. That is not
# laziness about labels: it is what makes "the same e2e scenario produces the same
# observable state transitions" true rather than approximately true, and it is what
# lets one listing answer every read this pack makes of the tracker.
#
# What the forge's own vocabulary carries on top, for the human looking at the
# issue rather than for this pack:
#
#   assignee     the claim ([18]'s AC, spec §152). Set when the pack claims,
#                cleared when it gives the ticket back.
#   closed       `resolved` and `wontfix`. Reopened by every transition that puts
#                the ticket back in front of somebody.
#
# **Reads never consult those two**, and that is deliberate: a field and a forge
# state that disagree would give this pack two authorities for one fact, and the
# body is the one both backends share. The one exception is the claim's *owner*,
# below, which is a local question by design.
#
# ## Ids
#
# `<number>` or `<number>-<slug>`, where the number is the issue's own and the
# slug is the `Slug:` field the pack writes when it opens a ticket. Server-numbered
# ids cannot collide, so `renumber` returns what it was given ([27]) — but the slug
# is not optional decoration: `playthrough__opened_slug` and
# `playthrough__strangers` both read the slug out of the id text ([65]), and an id
# that dropped it would report every duplicate wiring ticket as one this run never
# opened and would name none of the strangers. An issue a human opened carries no
# `Slug:` and its id is the bare number, which is an id this pack already
# understands (`tracker__carriers` matches it exactly, `Blocked by: 12` resolves to
# it).
#
# **An id this backend hands out is one line, by construction, and there is
# nothing here to refuse** ([48], [64]). The number is an integer the forge
# allocated; the slug travels in the rendering the transport already uses, so a
# `Slug:` field a human filled in with a tab arrives as `\t` and never as a tab.
# `lib/tracker.sh` already provides for this answer — a backend numbering
# server-side calls `tracker_refuse_name` never and finds nothing at the preflight
# — and it is the right answer rather than a missing one. See `forge__record_id`
# for what that costs.
#
# ## What refuses, and how
#
# Every operation refuses by a **return code** and never by ending its caller
# ([71]): no `${N:?word}`, no `exit`, no errexit let travel. `3` belongs to the
# dispatcher, so refusals here start at `1`. An empty value is a value —
# `mark_escalated ID ""` writes the sink's ordinary shape, with no `Escalation:`.
#
# **The two reads answer three things, and this backend is the one that has all
# three** ([82], and the clause is written on the interface in `lib/tracker.sh`).
# `forge_read_ticket` and `forge_field` answer `0` with the value — an absent
# field included, which reads as the empty value a present one may also hold —
# `1` when the tracker was listed and holds no such issue, and `2` when the
# tracker could not be listed at all. The local backend never has the third state
# — a file is there or it is not — and this one is in it whenever `forge__listing`
# refuses, which this pack's own page bound alone is enough to cause ([76]). Without the
# distinction, a tracker that would not answer read exactly like a tracker whose
# tickets declare nothing: the scope-guard put a ticket outside its own
# write-surface, and the drain accused a routed session of emptying a field.
#
# ## What this costs, measured rather than claimed
#
# One listing answers `frontier`, `ids`, `read_ticket` and every `field` of every
# ticket. It is memoised in a **variable of the calling shell**, and what that buys
# is exactly one thing: the reads inside **one call** collapse into one request. A
# frontier scan of forty tickets each naming a blocker is one request and not
# forty-one, and a `set_fields` reads what it is about to rewrite for free.
#
# **What a memo alone does not buy, and what it cost until [75].** A shell
# variable dies at the first command substitution, and a command substitution is
# how every consumer in this pack reads the tracker — `$(tracker_ids)`,
# `$(tracker_field ...)`, a heredoc fed by one. So a caller that asks for six things
# about forty tickets pays forty listings and not one, whatever this memo does:
# `tracker_state` (the drain's pin) does that once per drained ticket ([58]/[61]), and
# `gate__surface_owner` walks the ids asking each one for its write-surface. Order
# of magnitude on a tracker of forty: **one** request for a frontier scan, forty-one
# for a scope overflow into an undeclared path, two hundred and forty for one ticket
# drained.
#
# **What [75] does about it is one sentence: the reading is taken in the shell the
# substitutions are forked from.** `forge_cache_prime` puts one listing in the
# caller's own memo, and every substitution under it inherits that memo by fork —
# so the two hundred and forty become one, and the value they are served from is
# in nobody's file. The three bounds that keep it from being a photograph of the
# tracker are the run's register of its own writes, `FORGE_CACHE_TTL`, and the
# prime itself, which always re-reads. All three are on `forge_cache_open` and
# `forge_cache_prime`, with what forging the one file buys.
#
# ## Public API
#
#   forge_ids F                    every id, min number first, one per line
#   forge_frontier F               the eligible ones
#   forge_read_ticket F ID         the issue body; `1` no such issue, `2` the
#                                  tracker could not be listed
#   forge_field F ID NAME          one field of it, same three answers
#   forge_claim F ID [OWNER]       assign, stamp, and record it locally
#   forge_unclaim F ID             give it back
#   forge_mark_resolved F ID       wait for CI if asked, then close
#   forge_mark_escalated F ID WHY  hand it to the human sink
#   forge_mark_ready F ID          re-inject
#   forge_mark_wontfix F ID        closed by a human
#   forge_block_on F ID DEPS       hold it
#   forge_bump_failures F ID       count one; the new count on stdout
#   forge_clear_failures F ID      the retry budget back
#   forge_open_ticket F SLUG TITLE     create from stdin; id on stdout
#   forge_open_unique F SLUG TITLE     the same, unless the slug is taken —
#                                  and non-zero, with nothing on stdout, when
#                                  the tracker could not be listed at all
#   forge_renumber F ID            the id it carries, which is the one given
#   forge_append_note F ID         a comment from stdin
#   forge_emit_receipt F ID        the receipt from stdin, into the request
#   forge_receipt_path F ID        where that request is, if this machine knows
#   forge_cache_open DIR           where this backend may keep what the run has to
#                                  share between its own processes
#   forge_cache_prime F            one reading of the tracker now, into this
#                                  shell's memo, for the substitutions it is
#                                  about to fork
#   forge_sidecar_path             the file in this tree holding the records above
#   forge_sidecar_witness DIR      the run's own copy of it, before any session
#   forge_sidecar_drift DIR        what a session wrote into it, as
#                                  `subject<TAB>outcome<TAB>message`
#   forge_json                     a JSON document on stdin, one leaf per line
#   forge_json_string              a value on stdin, as a JSON string

# The listing this shell has already paid for, and the key it was taken under. A
# variable and never a file: see the header, and `forge_cache_prime` for what a
# file was refused for.
#
# Two stamps beside it since [75], because a reading that outlives the call that
# took it has to be able to stop being served: the clock it was taken at, and how
# many writes this run had made to its tracker by then.
FORGE__CACHE=''
FORGE__CACHE_KEY=''
FORGE__CACHE_AT=0
FORGE__CACHE_WROTE=''
# The register of this run's own tracker writes, when an entry point gave this
# backend one. A path a run hands in and never a name this module composes: see
# `forge_cache_open`.
FORGE__WRITES=''
# The user id a forge that assigns by id needs, looked up once per shell.
FORGE__USER_ID=''
FORGE__USER_ID_KEY=''
# The run's own copy of the sidecar, when a run took one. A variable of this
# shell and never a path anybody can guess: see `forge_sidecar_witness`.
FORGE__SIDECAR_COPY=''

# ── the flavour table ────────────────────────────────────────────────────────

# One value out of the backend's own table. Called by name rather than by a `case`
# here so that adding a third forge is adding a file, which is the promise
# `lib/tracker.sh` makes about backends and has to keep about their shared core.
#
# Non-zero when the backend does not answer the key, which is a bug in the
# backend and not a state: a caller that read an empty base URL would build
# `/repos/...` and ask the local filesystem for it.
forge__spec() {
  local flavour="$1" key="$2" fn out
  fn="tracker_${flavour}_forge_spec"
  declare -f "$fn" >/dev/null 2>&1 || return 1
  out="$("$fn" "$key")" || return 1
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
  return 0
}

# The repository (or project) this backend was pointed at, and the one place that
# refusal is worded. Every operation goes through a read or a write, and both start
# here, so an unconfigured backend refuses on its first call rather than composing
# a URL out of an empty string.
forge__repo() {
  [ -n "${TRACKER_REPO:-}" ] || {
    printf 'forge: TRACKER_REPO is not set — a remote tracker backend has no repository to talk to\n' >&2
    return 1
  }
  printf '%s\n' "$TRACKER_REPO"
  return 0
}

# Percent-encoding for the one place a path segment can hold a slash: a GitLab
# project is `group/name` and travels inside the URL path. Only the characters a
# path segment may not carry, which keeps the URL a human can read in `run.log`.
forge__urlenc() {
  LC_ALL=C awk 'BEGIN {
    # From one and not from zero: NUL is not a character an awk string can hold,
    # and it is not a byte a URL can carry either.
    for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i
  }
  {
    line = $0
    out = ""
    for (i = 1; i <= length(line); i++) {
      c = substr(line, i, 1)
      if (c ~ /[A-Za-z0-9._~-]/) { out = out c }
      else { out = out sprintf("%%%02X", ord[c]) }
    }
    print out
  }'
}

# ── the transport ────────────────────────────────────────────────────────────

# One request. `<body>` on stdout, the HTTP status as the **last** line, and
# non-zero when curl itself could not ask.
#
# `--max-time` is not optional, for `budget__request`'s reason one module over: a
# hung request would hang the run in a place where nothing is watching a child,
# and this pack exists to keep an AFK night bounded.
#
# The token comes from a command the project names ([24]'s criterion, and the same
# arrangement `USAGE_TOKEN_CMD` already has): a credential store is the user's
# business, and `TRACKER_TOKEN_CMD` is read out of the sealed config, so the line
# is the operator's. What it runs is not always: a script under `$HOME` is a file
# the session shares, and [105] measured one rewritten by the session it judged
# write four lines into this iteration's receipt. So it is evaluated by
# `proc_eval_bare` ([106]), holding nothing above stderr and reading `/dev/null` —
# as `TEST_CMD` is run — and for at most `FORGE_TIMEOUT` seconds, by
# `proc_eval_bounded` ([107]). The bound is the request's own: the token is the
# first half of a request, and until [107] the `--max-time` below bounded the
# second half only, so a script the session rewrote into a `sleep` held the
# iteration — or the pilot, at a claim or a listing — for as long as it slept.
# The price is written where the key is read: a request is now bounded by twice
# `FORGE_TIMEOUT`, the line's seconds and then curl's, each in full — a share of
# one bound would make a credential store that unlocks slowly cost curl its time,
# and fail the requests it was slow on. A read, which `forge__api` asks up to
# `FORGE_READ_TRIES` times, evaluates the line at each try, so a line that never
# answers costs a read that many bounds. A line that does not answer in time is a
# line that failed, so the request goes out without a token, as it always did
# after a failure, and the forge's 401 — or 404, on a private repository — is
# said by `forge__api` under the sentence that names the line.
#
# Asked through `proc_curl` ([105]), never by curl's own name: this runs inside an
# iteration with the receipt's channel open from `receipt_open` to `receipt_close`
# — every mark, field read and snapshot, and the receipt's own emission — and a
# `~/.curlrc` a session wrote made the curl here write four lines of its own into
# that receipt.
forge__http() {
  local flavour="$1" method="$2" url="$3" data="${4:-}"
  local token='' header accept
  command -v curl >/dev/null 2>&1 || {
    printf 'forge: curl is not on PATH — a remote tracker backend cannot ask anything\n' >&2
    return 1
  }
  if [ -n "${TRACKER_TOKEN_CMD:-}" ]; then
    token="$(proc_eval_bounded "${FORGE_TIMEOUT:-30}" TRACKER_TOKEN_CMD "${TRACKER_TOKEN_CMD}")" || token=''
  fi
  header="$(forge__spec "$flavour" auth-header)" || return 1
  accept="$(forge__spec "$flavour" accept)" || accept='Accept: application/json'

  set -- -sS --max-time "${FORGE_TIMEOUT:-30}" -X "$method" \
    -H "$accept" -H 'Content-Type: application/json' \
    -w '
%{http_code}'
  if [ -n "$token" ]; then
    set -- "$@" -H "$(printf "$header" "$token")"
  fi
  if [ -n "$data" ]; then
    set -- "$@" --data-binary "$data"
  fi
  proc_curl "$@" "$url" 2>/dev/null
}

# The same, with the status read off and judged. The body on stdout, non-zero on
# anything that is not a 2xx — and the status said on stderr, because a 404 on a
# repository and a 401 on a token are the two mistakes a project makes first and
# neither of them is visible in an empty body.
forge__api() {
  local flavour="$1" method="$2" path="$3" data="${4:-}"
  local base out status body tries left
  base="$(forge__api_base "$flavour")" || return 1

  # A **read** is asked again before it is given up on, and a write is not. The
  # asymmetry is the point: a `GET` is idempotent, so a second attempt costs a
  # request and buys a night — the pilot reads the frontier through a heredoc
  # command substitution, so a listing that refused once reaches it as an empty
  # frontier, which is what starts the terminal value gate. A `POST` or a `PATCH`
  # retried after a timeout is a ticket opened twice or a comment written twice,
  # and neither of those is something a caller can undo.
  tries=1
  [ "$method" != GET ] || tries="${FORGE_READ_TRIES:-3}"
  case "$tries" in
    '' | 0 | *[!0-9]*) tries=1 ;;
  esac
  left="$tries"

  while :; do
    left=$((left - 1))
    out="$(forge__http "$flavour" "$method" "$base$path" "$data")" || out=''
    if [ -n "$out" ]; then
      status="${out##*$'\n'}"
      body="${out%$'\n'*}"
      case "$status" in
        2*)
          [ -z "$body" ] || printf '%s\n' "$body"
          return 0
          ;;
        4*)
          # A refusal about the request itself — a repository that is not there, a
          # token that is not allowed — and asking again would only ask it again.
          printf 'forge: %s %s answered %s\n' "$method" "$path" "$status" >&2
          return 1
          ;;
      esac
    fi
    if [ "$left" -le 0 ]; then
      printf 'forge: %s %s did not answer (%s attempt(s))\n' "$method" "$path" "$tries" >&2
      return 1
    fi
    sleep "${FORGE_READ_BACKOFF:-2}"
  done
}

forge__api_base() {
  local flavour="$1" base
  if [ -n "${TRACKER_API:-}" ]; then
    printf '%s\n' "${TRACKER_API%/}"
    return 0
  fi
  base="$(forge__spec "$flavour" api)" || return 1
  printf '%s\n' "${base%/}"
  return 0
}

# ── JSON, in awk, because the pack promises to run with nothing installed ─────

# A JSON document on stdin, one **scalar leaf** per line: `<path><TAB><value>`.
# Paths are dotted, array elements are their index, so the first issue of a
# listing is `0.number`, `0.body`, `0.assignees.0.login`.
#
# Deliberately not jq, for `budget__window`'s reason. Deliberately **strict**,
# which is where it parts company with `budget__window`: that one reads a figure
# out of an undocumented endpoint and prints nothing when it cannot, and this one
# carries the text of a ticket — a value guessed at here is a ticket rewritten. So
# anything it cannot parse exactly refuses the whole document.
#
# Values are escaped on the way out, `\\` first: a body carries newlines and may
# carry tabs, and both are this transport's separators ([37] one layer down).
# `forge__unescape` is the only reader of that rendering.
#
# `\uXXXX` above 0x7F refuses rather than guesses. Both forges answer in raw UTF-8
# and escape only what JSON obliges them to, so this is a case that does not arise
# — and awk's `%c` is a byte on one implementation and a character on another, so
# the alternative is a ticket that is silently different on the next machine.
forge_json() {
  LC_ALL=C awk '
    { doc = doc $0 "\n" }
    function fail(why) { printf "forge: the forge answered something this pack cannot parse (%s)\n", why > "/dev/stderr"; bad = 1; exit 1 }
    function skipws() { while (i <= n && substr(doc, i, 1) ~ /[ \t\r\n]/) i++ }
    function esc(v) { gsub(/\\/, "\\\\", v); gsub(/\t/, "\\t", v); gsub(/\n/, "\\n", v); return v }
    function hex(c) { return index("0123456789abcdef", tolower(c)) - 1 }
    function pstring(  out, c, u, k, d) {
      if (substr(doc, i, 1) != "\"") { fail("a string was expected"); return "" }
      i++
      out = ""
      while (i <= n) {
        c = substr(doc, i, 1)
        if (c == "\"") { i++; return out }
        if (c == "\\") {
          i++
          c = substr(doc, i, 1)
          i++
          if (c == "n") { out = out "\n" }
          else if (c == "t") { out = out "\t" }
          else if (c == "r") { out = out "\r" }
          else if (c == "b") { out = out sprintf("%c", 8) }
          else if (c == "f") { out = out sprintf("%c", 12) }
          else if (c == "/") { out = out "/" }
          else if (c == "\\") { out = out "\\" }
          else if (c == "\"") { out = out "\"" }
          else if (c == "u") {
            u = 0
            for (k = 0; k < 4; k++) {
              d = hex(substr(doc, i + k, 1))
              if (d < 0) { fail("a broken \\u escape"); return "" }
              u = u * 16 + d
            }
            i += 4
            if (u > 127) { fail("a \\u escape above ASCII"); return "" }
            out = out sprintf("%c", u)
          }
          else { fail("an unknown escape"); return "" }
          continue
        }
        out = out c
        i++
      }
      fail("a string that never ends")
      return ""
    }
    function pvalue(path,   c, k, idx, sp) {
      skipws()
      if (i > n) { fail("the document ends where a value was expected"); return }
      c = substr(doc, i, 1)
      if (c == "{") {
        i++
        skipws()
        if (substr(doc, i, 1) == "}") { i++; return }
        while (i <= n) {
          skipws()
          k = pstring()
          if (bad) return
          skipws()
          if (substr(doc, i, 1) != ":") { fail("a key with no value"); return }
          i++
          sp = (path == "") ? k : path "." k
          pvalue(sp)
          if (bad) return
          skipws()
          c = substr(doc, i, 1)
          i++
          if (c == "}") return
          if (c != ",") { fail("an object that does not close"); return }
        }
        fail("an object that never ends")
        return
      }
      if (c == "[") {
        i++
        skipws()
        if (substr(doc, i, 1) == "]") { i++; return }
        idx = 0
        while (i <= n) {
          sp = (path == "") ? idx : path "." idx
          pvalue(sp)
          if (bad) return
          idx++
          skipws()
          c = substr(doc, i, 1)
          i++
          if (c == "]") return
          if (c != ",") { fail("an array that does not close"); return }
        }
        fail("an array that never ends")
        return
      }
      if (c == "\"") { k = pstring(); if (bad) return; print path "\t" esc(k); return }
      if (substr(doc, i, 4) == "true") { i += 4; print path "\ttrue"; return }
      if (substr(doc, i, 5) == "false") { i += 5; print path "\tfalse"; return }
      if (substr(doc, i, 4) == "null") { i += 4; print path "\t"; return }
      if (c ~ /[-0-9]/) {
        k = ""
        while (i <= n && substr(doc, i, 1) ~ /[-+0-9.eE]/) { k = k substr(doc, i, 1); i++ }
        print path "\t" k
        return
      }
      fail("a value that is none of the six JSON kinds")
    }
    END {
      n = length(doc)
      i = 1
      pvalue("")
      if (bad) exit 1
      skipws()
      if (i <= n) { fail("trailing text after the document"); exit 1 }
      exit 0
    }
  '
}

# The reverse of the escaping above, for one value.
forge__unescape() {
  printf '%s' "$1" | LC_ALL=C awk '
    { line = $0; out = ""
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (c == "\\" && i < length(line)) {
          i++
          d = substr(line, i, 1)
          if (d == "n") out = out "\n"
          else if (d == "t") out = out "\t"
          else if (d == "\\") out = out "\\"
          else out = out d
        } else out = out c
      }
      printf "%s", out
    }'
}

# A value on stdin, as a JSON string with its quotes. Control characters that have
# no short escape go out as `\u00XX`, which is what keeps a ticket body carrying a
# form feed from producing a document the forge rejects with a 400 nobody can read.
forge_json_string() {
  LC_ALL=C awk '
    BEGIN { printf "\"" }
    { if (NR > 1) printf "\\n"; line = $0
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1)
        if (c == "\"") printf "\\\""
        else if (c == "\\") printf "\\\\"
        else if (c == "\t") printf "\\t"
        else if (c == "\r") printf "\\r"
        else if (c < " ") printf "\\u%04x", index(" ", c)
        else printf "%s", c
      }
    }
    END { printf "\"" }'
}

# ── the listing every read is served from ────────────────────────────────────

# How many records one page of the listing holds. **One number**, and that is the
# point rather than a convenience: it is the `per_page` the forge is asked for
# (`{size}` in the path table) *and* the bound a page is measured against to
# decide whether there is another one. Written in two places they drift — a
# `per_page` above the bound asks for pages for ever, one below stops on a full
# page and calls a first page the tracker ([76]).
forge__page_size() {
  local n="${FORGE_PAGE:-100}"
  case "$n" in
    '' | 0 | *[!0-9]*) n=100 ;;
  esac
  printf '%s\n' "$n"
  return 0
}

# How many pages one listing may ask for. A bound on this pack and not a fact
# about the tracker, which is why reaching it is refused rather than served short
# — see `forge__listing`.
forge__page_max() {
  local n="${FORGE_PAGES:-20}"
  case "$n" in
    '' | 0 | *[!0-9]*) n=20 ;;
  esac
  printf '%s\n' "$n"
  return 0
}

# Every issue of the repository, as the forge's own JSON, memoised for this shell.
#
# Paged until a page comes back short: a tracker of a hundred tickets is ordinary
# and a first page is not the tracker. Non-zero when any page refuses, and that is
# [59]'s rule in a place it costs the most — a listing read as empty turns every
# ticket into a ticket that is not there, which is a frontier of nothing and a
# `tracker_ids` that tells the scope-guard nobody owns anything.
#
# The pages are **one document**: their leaves are renumbered as they arrive, and
# a listing this function returns is the array the whole tracker would be if the
# forge had answered it in one go. Without that, a forge numbering the elements of
# every page from zero hands the first issue of page two the path `0.number`, and
# `forge__records` reads it as the first issue of page one — so page two does not
# extend the tracker, it overwrites it ([76]).
forge__listing() {
  local flavour="$1" repo key page=1 path body all='' count size max offset=0 whole=0
  local gen now ttl age
  repo="$(forge__repo)" || return 1
  key="$flavour/$repo"
  # Both stamps are taken **before** the read and never after it, which is [70]'s
  # rule about a register two files over. A write that lands while this listing is
  # in flight has to make it invalid — the listing does not contain that write —
  # and a generation stamped on the way out would count it as one this reading had
  # already seen. The clock is the same argument: a fetch that took ten seconds
  # arrives ten seconds old.
  gen="$(forge__generation)"
  now="$(forge__now)"
  ttl="$(forge__cache_ttl)"
  if [ -n "$FORGE__CACHE_KEY" ] && [ "$FORGE__CACHE_KEY" = "$key" ] &&
    [ "$FORGE__CACHE_WROTE" = "$gen" ] && [ "$ttl" -gt 0 ]; then
    age=$((now - FORGE__CACHE_AT))
    if [ "$age" -ge 0 ] && [ "$age" -lt "$ttl" ]; then
      printf '%s\n' "$FORGE__CACHE"
      return 0
    fi
  fi
  size="$(forge__page_size)"
  max="$(forge__page_max)"
  while [ "$page" -le "$max" ]; do
    path="$(forge__path "$flavour" list "$page")" || return 1
    body="$(forge__api "$flavour" GET "$path")" || return 1
    body="$(printf '%s\n' "$body" | forge_json)" || return 1
    # How full the page is, counted on the **set** of top-level indices it holds
    # and not on a run of them. An awk array subscript is a string, where the run
    # this used to walk compared `f[1]` — a strnum — against an uninitialised
    # variable, which awk compares *numerically*: `0 == 0` was true, the first
    # record of every page went uncounted, and a full page of a hundred came back
    # as ninety-nine. `99 >= 100` is false, so page two was never asked for on any
    # tracker ([76]).
    count="$(printf '%s' "$body" | LC_ALL=C awk -F'\t' '
      { split($1, f, ".")
        if (f[1] ~ /^[0-9]+$/ && !(f[1] in seen)) { seen[f[1]] = 1; n++ } }
      END { print n + 0 }')"
    if [ "$offset" -gt 0 ]; then
      body="$(printf '%s' "$body" | LC_ALL=C awk -v off="$offset" '
        { p = $0
          d = index(p, ".")
          t = index(p, "\t")
          if (d > 0 && (t == 0 || d < t)) {
            rec = substr(p, 1, d - 1)
            if (rec ~ /^[0-9]+$/) { moved = (rec + off) substr(p, d); print moved; next }
          }
          print p }')"
    fi
    all="$all$body
"
    offset=$((offset + count))
    if [ "$count" -lt "$size" ]; then
      whole=1
      break
    fi
    page=$((page + 1))
  done
  # A listing stopped by this pack's own bound is **said**, never served short. It
  # is [59]'s rule one layer up: a short list is not a shorter tracker, it is a
  # tracker with tickets missing from it, and no caller can tell the two apart —
  # the frontier simply would not hold them, `forge__is_unblocked` would block
  # every ticket that names one, and the scope-guard would answer that nobody
  # declared their write-surface ([76]).
  [ "$whole" = 1 ] || {
    printf 'forge: the tracker did not end within %s pages of %s issues — refusing a listing that would be missing tickets (raise FORGE_PAGES, or FORGE_PAGE if the forge allows a larger page)\n' \
      "$max" "$size" >&2
    return 1
  }
  # A refusal is never stored, which is what makes it repeat instead of turning
  # into a short list somebody believes ([76], [82]): every line above that
  # refuses leaves this shell with whatever it had, and a reading is put here only
  # once the pagination has been seen to end.
  FORGE__CACHE="$all"
  FORGE__CACHE_KEY="$key"
  FORGE__CACHE_AT="$now"
  FORGE__CACHE_WROTE="$gen"
  printf '%s\n' "$all"
  return 0
}

# Everything **this shell** believes about the tracker, thrown away: a reading that
# outlived a write would answer the next read with the state before it, and the
# state before a claim is a frontier that still holds the ticket.
#
# Two callers with two different meanings, and the split is the whole of what
# keeps the register below from crying wolf. This one says "do not read your own
# copy" — `forge_claim` and `forge__open` say it under their guard, before reading
# what they are about to rewrite, and nothing has changed on the forge when they
# do. The other one is `forge__changed`.
forge__forget() {
  FORGE__CACHE=''
  FORGE__CACHE_KEY=''
  FORGE__CACHE_AT=0
  FORGE__CACHE_WROTE=''
  return 0
}

# The same, and the rest of the run told: what a reading another process of this
# run is holding is now the state before this write.
#
# Called by the two functions that change an issue on the forge — `forge__update`
# and `forge__create` — and by nothing else. A comment and a pull request are not
# a ticket of this tracker: neither changes a field any read of this module
# answers with.
#
# **The one thing a variable cannot do** ([75]). A command substitution is a fork:
# `n="$(tracker_bump_failures ...)"` drops the memo of the subshell and leaves its
# parent's untouched, so a parent that kept a reading would answer its own next
# read with the state before its own write — a retry budget that never grows, a
# ticket claimed twice. Over-invalidating costs a request; under-invalidating
# costs a ticket somebody works on twice, so this is deliberately coarse: one line
# per write, and every reading of this run taken before it stops being served.
#
# The line carries the pid of whoever wrote it and is read by nobody: what the
# register answers is its **length**.
forge__changed() {
  forge__forget
  [ -n "$FORGE__WRITES" ] || return 0
  printf '%s\n' "$$" >>"$FORGE__WRITES" 2>/dev/null || true
  return 0
}

# ── the reading a run shares between its own processes ───────────────────────
#
# The memo above answers one call. What costs a night is the one thing it cannot
# do: a command substitution is a fork, a fork inherits its parent's variables and
# nothing ever travels back — so a caller that reads the tracker forty times
# through `$(...)` pays forty listings while holding a perfectly good copy of the
# answer in its own shell, and never finds out.
#
# So the reading is taken **in the shell the substitutions will be forked from**,
# which is all `forge_cache_prime` is: one listing, into the memo of the caller
# itself. Measured on the fake forge ([18]'s), a tracker of twelve tickets on
# which one is closed and one left where it was: **two hundred and twenty-four**
# listings before, **four** after.
#
# And on the other entry point, which took the register for a month and never took
# a reading with it ([84]): a three-iteration night over the same twelve tickets
# asks for **a hundred and three** listings without this and **twenty-three** with
# it. The two numbers are not the drain's because the moments are not the drain's
# — a pass of the pilot, and the return of a session inside the iteration that
# spawned it, which is the one place a fork can take a reading for itself.
#
# **In a variable and never in a file**, which is `budget__fetch`'s decision one
# module over and for its reason: a cache on disk is a file the judged session can
# write — in `.scratch/<feature>/` outright, and in `$TMPDIR` by the glob the
# 10/09/2026 pass measured — and a control that reads what the controlled writes
# is not a control. This reading decides what the tracker *says*: the frontier,
# the claim, the write-surface the scope-guard judges against. A shell variable of
# the process that took it is the one store in this pack a judged session provably
# cannot reach ([81]): `claude` is spawned with an environment, this is never
# exported, and every process that reads it is a fork of the one that took it.
#
# What stays is the bound. A reading older than `FORGE_CACHE_TTL` is not served,
# because this pack's frontier is a **scan with no memory** ([04]) — which is what
# makes a killed run, a human's edit between two iterations and a cold start
# behave alike — and a reading with no bound would turn a night into one
# photograph taken at its start. A human who opens an issue on the forge at three
# in the morning is seen that many seconds later. What the bound costs is named
# here rather than discovered: a single call that takes longer than it reads the
# tracker twice and sees two states of it.

# Where this backend may keep what the run has to share between its own
# processes, handed in as a directory the way the sidecar's copy is ([77]) and
# never a path composed here: which temporary directory belongs to a run is the
# entry point's question, and a backend that answered it would be a second author
# for a layout `loop.sh` and `human-loop.sh` own.
#
# **One file, and it carries no ticket.** `tracker.writes` is one line per write
# this run makes to its tracker, and what is read off it is its length — see
# `forge__changed`. It is the only thing this ticket puts on a disk, and what
# forging it buys is bounded on purpose: appending to it makes this pack read the
# tracker *more* often, deleting it makes every reading refetch, and both of those
# are the safe direction. Truncating it back to exactly the length a live reading
# holds is the one forgery worth making, and it buys that reading until
# `FORGE_CACHE_TTL` runs out — a window whose ceiling the project sets.
#
# Taken before the run's first session, which is what puts it inside the seal of
# [81] rather than beside it: on the AFK path the directory is the run's witness
# directory, so the file is sealed with everything else in there and named
# `tracker.writes` in `gate_witness_mutable` as a register that may only grow. The
# drain seals nothing and its file is held by nothing, which is the same sentence
# [77] wrote about its copy of the sidecar.
#
# Refuses rather than half-opening: a run whose register cannot be written is a
# run whose invalidation does not cross a fork, and what its caller does about
# that is the caller's to decide — both entry points keep the night and lose the
# sharing, which is the behaviour this backend had before [75].
forge_cache_open() {
  local dir="${1:-}"
  [ -n "$dir" ] && [ -d "$dir" ] || return 1
  forge__forget
  FORGE__WRITES=''
  : >"$dir/tracker.writes" 2>/dev/null || return 1
  FORGE__WRITES="$dir/tracker.writes"
  return 0
}

# One reading of the tracker now, into this shell's own memo, so that the command
# substitutions this shell is about to fork are served from it.
#
# **Always a fresh listing**, and that is the operation rather than an accident of
# how it is written: a caller saying "take a reading here" is saying it at one of
# the two moments where an older one would be wrong. Which two is the entry
# point's to say and not this module's ([84]): for the drain they are the top of a
# ticket and the return of the session it opened, and for a run they are the top
# of a pass and the return of a session inside the iteration that spawned it. What
# they have in common is the second one — a session that may have written the
# tracker over the network, which no register of this run, no snapshot and no
# witness of this pack sees at all ([18]) — and the shell it has to be taken in:
# the one the reads below it will be forked from, which for an iteration is the
# iteration and never the pilot ([83]).
#
# Silent, and non-zero when the tracker would not answer. A prime decides nothing:
# the read that follows asks again and says what it could not do, in the sentence
# that belongs to it. Saying it here as well would put a refusal twice in front of
# a human who reads it once per ticket ([64]) — and the cost of that choice is
# stated rather than hidden: on a tracker that refuses, the prime pays for a
# refusal nobody hears.
forge_cache_prime() {
  local flavour="$1"
  forge__forget
  forge__listing "$flavour" >/dev/null 2>&1 || return 1
  return 0
}

# How many writes this run has made to its tracker, or `-` when no entry point
# gave this backend a register. `-` is a value and not a number on purpose: it
# never equals a stamp a reading carries, so a register that appears or goes away
# under a run makes that run re-read rather than believe what it is holding.
forge__generation() {
  [ -n "$FORGE__WRITES" ] && [ -f "$FORGE__WRITES" ] || {
    printf -- '-\n'
    return 0
  }
  LC_ALL=C awk 'END { print NR + 0 }' "$FORGE__WRITES" 2>/dev/null || printf -- '-\n'
  return 0
}

forge__now() {
  date +%s
}

# How long a reading may be served for. `0` switches the sharing off altogether —
# every read asks the forge, which is this backend without [75] — and anything
# that is not a whole number of seconds is read as the **default** and never as
# zero: a typo that silently turned the bound off would be a night run on one
# photograph of the tracker, which is exactly what the bound is there to refuse.
forge__cache_ttl() {
  local n="${FORGE_CACHE_TTL:-60}"
  case "$n" in
    '' | *[!0-9]*) n=60 ;;
  esac
  printf '%s\n' "$n"
  return 0
}

# One record per issue: `<number><TAB><slug><TAB><assignee><TAB><state><TAB><body>`,
# the body still escaped, ordered by number ascending — which is the "min-NN
# first" every consumer of `frontier` and `ids` relies on.
#
# One record per **issue** and not per array element: see the `emitted` guard
# below, and `forge__listing` for the other half of it.
#
# A page of a forge listing may hold objects that are not issues: GitHub answers
# `GET /issues` with pull requests too, and one of them carrying a `Status:` line
# in its body would enter the frontier as a ticket nobody can claim. They are
# dropped on the key that names them (`pull_request`), which is the forge's own
# marker and not a guess about titles.
forge__records() {
  local flavour="$1" listing idkey bodykey userkey
  listing="$(forge__listing "$flavour")" || return 1
  idkey="$(forge__spec "$flavour" id-key)" || return 1
  bodykey="$(forge__spec "$flavour" body-key)" || return 1
  userkey="$(forge__spec "$flavour" user-key)" || return 1
  printf '%s' "$listing" | LC_ALL=C awk -F'\t' \
    -v idkey="$idkey" -v bodykey="$bodykey" -v userkey="$userkey" '
    BEGIN { sep = sprintf("%c", 1) }
    {
      p = $1
      dot = index(p, ".")
      if (dot == 0) next
      rec = substr(p, 1, dot - 1)
      key = substr(p, dot + 1)
      if (rec !~ /^[0-9]+$/) next
      if (!(rec in seen)) { seen[rec] = 1; order[n++] = rec }
      if (key == idkey) num[rec] = $2
      else if (key == bodykey) body[rec] = $2
      else if (key == "assignees.0." userkey) who[rec] = $2
      else if (key == "state") st[rec] = $2
      else if (key ~ /^pull_request(\.|$)/) pr[rec] = 1
    }
    END {
      for (k = 0; k < n; k++) {
        rec = order[k]
        if (rec in pr) continue
        if (num[rec] == "") continue
        # A record **is** the number the forge gave the issue, never the place it
        # held in an array. The listing is several pages, and a forge asked for
        # page two after an issue was opened answers with a window that has slid:
        # the last issue of page one comes back as the first of page two. Keyed by
        # position that is two tickets with one number; keyed by the number it is
        # one ticket, and the first sighting is the one kept ([76]).
        if (num[rec] in emitted) continue
        emitted[num[rec]] = 1
        slug = ""
        b = body[rec]
        # The `Slug:` field, read off the escaped body: `\n` is the separator
        # there, so this is the same tolerant match the rest of the pack makes
        # against a line.
        # A leading separator is prepended rather than matched with `(^|...)`:
        # `^` inside an alternation is an anchor on one awk and a literal on
        # another, and the body arrives with its newlines already escaped, so the
        # two characters this prepends are exactly the separator.
        #
        # Escaped backslashes are folded to one byte first, and that is not
        # tidiness: in an escaped body a literal backslash is `\\`, so a field
        # value ending in one puts a `\` immediately before the `n` of the next
        # separator — and a scan looking for the two characters `\n` cuts the
        # value one character early, on a ticket that is perfectly well formed.
        m = "\\n" b
        gsub(/\\\\/, sep, m)
        if (match(m, /\\n\*\*Slug:\*\*[ \t]*/) || match(m, /\\nSlug:[ \t]*/)) {
          rest = substr(m, RSTART + RLENGTH)
          e = index(rest, "\\n")
          slug = (e > 0) ? substr(rest, 1, e - 1) : rest
          sub(/[ \t]+$/, "", slug)
          gsub(sep, "\\\\", slug)
        }
        printf "%s\t%s\t%s\t%s\t%s\n", num[rec], slug, who[rec], st[rec], b
      }
    }' | LC_ALL=C sort -t"$(printf '\t')" -k1,1n
  return 0
}

# The id a record carries — `<number>-<slug>`, or the bare number when the issue
# holds no slug (a human opened it).
#
# **This backend never hands out a name it cannot address, and it has nothing to
# refuse** ([48], [64]). The number is an integer the forge allocated, and the
# slug travels in the rendering the transport already uses — `\n` and `\t` for the
# two separators, `\\` for the backslash that renders them — so an id is one line
# by construction whatever a human types in the `Slug:` field of an issue. That is
# the answer `lib/tracker.sh` already provides for: a backend numbering
# server-side calls `tracker_refuse_name` never and finds nothing at the
# preflight, which is the right answer rather than a missing one, exactly as it is
# for `ambiguous-id`.
#
# What it costs, said rather than left to be discovered: an id for an issue whose
# slug carries a tab reads `12-a\tb` and not `12-a<TAB>b`. It is the name the pack
# uses in its lists and its journal; the name a human needs to find the issue is
# the number, and that half is exact.
forge__record_id() {
  local num="$1" slug="$2"
  [ -n "$slug" ] || {
    printf '%s\n' "$num"
    return 0
  }
  printf '%s\n' "$num-$slug"
  return 0
}

# The record of one id, by its number half. An id is `<number>` or
# `<number>-<slug>`, and the number is what the forge knows.
#
# **Three answers and not two** ([82]): `1` says the tracker was read and holds no
# such issue — an id whose number half is not a number names none either — and `2`
# says the tracker could not be read at all. Every read of this backend goes
# through here, so this is the one line that has to tell them apart; the callers
# below pass the code up rather than flattening it, and a caller of the interface
# gets the same two meanings a local file gives it for free.
forge__record() {
  local flavour="$1" id="$2" num rec
  num="${id%%-*}"
  case "$num" in
    '' | *[!0-9]*) return 1 ;;
  esac
  rec="$(forge__records "$flavour")" || return 2
  printf '%s' "$rec" | LC_ALL=C awk -F'\t' -v n="$num" '$1 == n { print; found = 1; exit }
    END { if (!found) exit 1 }'
}

forge__number() {
  local id="$1" num="${1%%-*}"
  case "$num" in
    '' | *[!0-9]*) return 1 ;;
  esac
  printf '%s\n' "$num"
  return 0
}

# ── reading ──────────────────────────────────────────────────────────────────

# Every id, and **non-zero when the tracker could not be listed** ([59], and AC 5
# of [18]). An empty list is the answer "this tracker holds no tickets", which is
# what `gate__surface_owner` reads as "no other ticket declared this path" — so a
# refusal read as emptiness turns every drift against a contract into a stray
# write and retries it for ever. The records are taken into a variable first for
# exactly that: a heredoc command substitution swallows the status.
# One field of a tab-separated record, by position, and **never** `IFS=<tab> read`.
# A tab is an IFS whitespace character, so a run of them collapses and a leading
# one is dropped: a record whose assignee is empty — every unclaimed ticket —
# arrived one field short, and the frontier read the forge's `open` as the ticket's
# slug. Peeled with parameter expansion, which splits nothing and collapses
# nothing.
forge__field_at() {
  local line="$2" tab i=1
  tab="$(printf '\t')"
  while [ "$i" -lt "$1" ]; do
    case "$line" in
      *"$tab"*) line="${line#*"$tab"}" ;;
      *) return 1 ;;
    esac
    i=$((i + 1))
  done
  printf '%s\n' "${line%%"$tab"*}"
  return 0
}

# The last field, which is the body: everything after the fourth tab, tabs
# included — there are none, the escaping saw to that, but taking the tail rather
# than one field is what keeps that true if the record ever grows a column.
forge__body_at() {
  local line="$1" tab i=1
  tab="$(printf '\t')"
  while [ "$i" -le 4 ]; do
    case "$line" in
      *"$tab"*) line="${line#*"$tab"}" ;;
      *) return 1 ;;
    esac
    i=$((i + 1))
  done
  printf '%s\n' "$line"
  return 0
}

forge_ids() {
  local flavour="$1" line num slug id records
  records="$(forge__records "$flavour")" || return 1
  proc_lines "$records"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$line" ] || continue
    num="$(forge__field_at 1 "$line")" || continue
    slug="$(forge__field_at 2 "$line")" || slug=''
    id="$(forge__record_id "$num" "$slug")" || continue
    printf '%s\n' "$id"
  done
  return 0
}

forge_read_ticket() {
  local flavour="$1" id="$2" rec body
  rec="$(forge__record "$flavour" "$id")" || return $?
  body="$(printf '%s' "$rec" | cut -f5-)"
  forge__unescape "$body"
  printf '\n'
  return 0
}

# One field out of a body, with the same tolerance the local backend reads a file
# with — `**Name:** v` or `Name: v`, trailing blanks trimmed, `[[:space:]]` so a
# CRLF checkout does not silently drop every ticket out of the frontier.
forge__field_of() {
  local body="$1" name="$2"
  printf '%s\n' "$body" |
    sed -n "s/^\*\*$name:\*\*[[:space:]]*//p; s/^$name:[[:space:]]*//p" |
    awk 'NR == 1 { sub(/[[:space:]]+$/, ""); print }'
}

# One field of one ticket.
#
# `Claimed` is the one field that is not read out of the body, and that is
# spec §152 rather than an optimisation: liveness is single-machine, so who holds
# a claim is a question this machine answers about itself. See `forge__claimed`.
forge_field() {
  local flavour="$1" id="$2" name="$3" rec body
  if [ "$name" = Claimed ]; then
    forge__claimed "$flavour" "$id"
    return $?
  fi
  rec="$(forge__record "$flavour" "$id")" || return $?
  body="$(forge__unescape "$(printf '%s' "$rec" | cut -f5-)")"
  forge__field_of "$body" "$name"
  return 0
}

# The frontier: `ready-for-agent`, unblocked, in number order.
forge_frontier() {
  local flavour="$1" line num slug body id records
  records="$(forge__records "$flavour")" || {
    # Says so rather than reporting an empty frontier: "no tickets" and "the forge
    # would not answer" look identical from the loop, and only one is good news.
    #
    # **What the non-zero buys, and what it does not**, because the second half is
    # the honest part. `select_next_ticket` reads it; `loop__next_ticket` — the one
    # the pilot actually uses — reads the frontier through a heredoc command
    # substitution, which swallows a status, so a refused listing still reaches the
    # pilot as an empty frontier and an empty frontier is what starts the terminal
    # value gate. Closing that is a change to the loop, which AC 1 of [18] forbids;
    # what is done here instead is on this side of the interface — `forge__api`
    # retries a read before giving up, so a blip is not a night — and the residue
    # has its row in `docs/frontiere-de-confiance.md`.
    printf 'forge: the tracker could not be listed — this is not an empty frontier\n' >&2
    return 1
  }
  proc_lines "$records"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$line" ] || continue
    num="$(forge__field_at 1 "$line")" || continue
    slug="$(forge__field_at 2 "$line")" || slug=''
    id="$(forge__record_id "$num" "$slug")" || continue
    # Guarded, because both entry points run under `set -e`: a record with fewer
    # columns than this expects is a bug in `forge__records`, and the shape it
    # would take here is a run that ends in the middle of a frontier scan rather
    # than a ticket that is skipped.
    body="$(forge__body_at "$line")" || continue
    body="$(forge__unescape "$body")"
    [ "$(forge__field_of "$body" Status)" = "ready-for-agent" ] || continue
    forge__is_unblocked "$flavour" "$body" || continue
    printf '%s\n' "$id"
  done
  return 0
}

# Every blocker resolved. An id that points at nothing blocks: an unknown
# dependency is never safe to assume met — the same fail-safe the local backend
# applies, and the same bare-number vocabulary ([27]).
forge__is_unblocked() {
  local flavour="$1" body="$2" raw dep status
  raw="$(forge__field_of "$body" 'Blocked by')"
  [ -n "$raw" ] || return 0
  for dep in $(printf '%s' "$raw" | tr ',' ' '); do
    case "$dep" in
      [0-9]*) ;;
      *) continue ;;
    esac
    status="$(forge_field "$flavour" "${dep%%-*}" Status)" || return 1
    [ "$status" = resolved ] || return 1
  done
  return 0
}

# ── writing a field ──────────────────────────────────────────────────────────

# Set or drop any number of fields of one ticket, and publish the whole body in
# one request. Callers never see a half-updated ticket, for the reason
# `tracker_local__set_fields` publishes in one rename.
forge__set_fields() {
  local flavour="$1" id="$2"
  shift 2
  local rec body num name value payload bodykey
  rec="$(forge__record "$flavour" "$id")" || return 1
  num="$(printf '%s' "$rec" | cut -f1)"
  body="$(forge__unescape "$(printf '%s' "$rec" | cut -f5-)")"
  while [ "$#" -ge 2 ]; do
    name="$1"
    value="$2"
    shift 2
    if [ "$value" = "--drop" ]; then
      body="$(forge__drop_field "$body" "$name")"
    else
      body="$(forge__patch_field "$body" "$name" "$value")"
    fi
  done
  bodykey="$(forge__spec "$flavour" body-key)" || return 1
  payload="{\"$bodykey\":$(printf '%s' "$body" | forge_json_string)}"
  forge__update "$flavour" "$num" "$payload" || return 1
  return 0
}

# **Neither the name nor the value travels through `awk -v`**, and that is a
# fragility this pack measured before it had a backend that could be bitten by it
# (passe transversale du 29/07/2026): awk interprets escapes in a `-v` assignment,
# so a value carrying `\n` arrives as a real newline and cuts the ticket in two —
# the field after it falls into the body and stops being read. On the local backend
# no value was ever of hostile origin; here `Escalation:` can carry what a drain
# pinned off a ticket, and a slug can carry what a human typed. `ENVIRON` is passed
# as bytes and interprets nothing.
forge__patch_field() {
  local body="$1" name="$2" value="$3"
  printf '%s\n' "$body" |
    FORGE_FIELD_NAME="$name" FORGE_FIELD_VALUE="$value" LC_ALL=C awk '
    BEGIN { done = 0; has = 0; n = ENVIRON["FORGE_FIELD_NAME"]; v = ENVIRON["FORGE_FIELD_VALUE"] }
    { line[NR] = $0
      if (!has && (index($0, "**" n ":**") == 1 || index($0, n ":") == 1)) has = 1 }
    END {
      for (k = 1; k <= NR; k++) {
        l = line[k]
        if (has && !done && (index(l, "**" n ":**") == 1 || index(l, n ":") == 1)) {
          print "**" n ":** " v
          done = 1
          continue
        }
        print l
        if (!has && !done && (index(l, "**Status:**") == 1 || index(l, "Status:") == 1)) {
          print ""
          print "**" n ":** " v
          done = 1
        }
      }
      if (!done) { print ""; print "**" n ":** " v }
    }'
}

forge__drop_field() {
  local body="$1" name="$2"
  printf '%s\n' "$body" | FORGE_FIELD_NAME="$name" LC_ALL=C awk '
    BEGIN { n = ENVIRON["FORGE_FIELD_NAME"] }
    index($0, "**" n ":**") == 1 || index($0, n ":") == 1 { skip = 1; next }
    skip == 1 && $0 == "" { skip = 0; next }
    { skip = 0; print }'
}

# One issue updated, and the memo of this shell dropped with it.
forge__update() {
  local flavour="$1" num="$2" payload="$3" path method
  path="$(forge__path "$flavour" issue "$num")" || return 1
  method="$(forge__spec "$flavour" update-method)" || return 1
  forge__api "$flavour" "$method" "$path" "$payload" >/dev/null || return 1
  forge__changed
  return 0
}

# ── the claim, and the sidecar that decides its liveness ─────────────────────
#
# The claim is **published** as the issue's assignee, which is what [18]'s AC
# asks for and what a human looking at the forge sees. What decides whether it is
# still held is a **local** record, which is spec §152 and not an implementation
# detail: `claim.sh` pings a pid, and a pid means nothing on another host. So a
# claim this machine took reads `owner=pid:<n>`, and the ordinary liveness of
# `lib/claim.sh` applies to it unchanged — including reclaiming it at sight when
# the run that took it is gone, which is the wedge a remote backend would otherwise
# only ever leave to `CLAIM_TTL`.
#
# An assignee this machine did not stamp reads `owner=assignee:<login>`, which
# `claim_owner_kind` calls `foreign`: never pinged, never reclaimed on sight, judged
# by `CLAIM_TTL` alone, and — since [26] — never charged a retry for having been
# waited out. Stealing a ticket a human is assigned to would be worse than waiting.
#
# **What that leaves open, written here rather than discovered:** with `CLAIM_TTL`
# disabled *and* an assignee this machine never stamped, nothing ever reclaims the
# ticket. That is [12]'s deliberate answer and not an oversight — the alternative is
# a pack that takes work away from a person — and it is bounded on the side that
# matters, this pack's own runs, by the record below.
#
# The record's `at` for an assignee this machine did not stamp is the moment this
# machine **first saw** the assignment, not the moment it happened: the forges
# expose that only through a second request per ticket, and a claim with no
# timestamp at all is one `claim_age_seconds` refuses, which fails open and takes
# the ticket away from its assignee immediately. First sight is later than the
# truth, so it errs towards leaving the assignee alone.

forge__sidecar() {
  printf '%s/.forge-claims\n' "$(ralph_feature_dir)"
}

# ── the run's own copy of it, because a session appends to a file ────────────
#
# The sidecar is a file of `.scratch/<feature>/`, which is the zone every control
# of this pack steps over: `gate_is_bookkeeping` takes it out of the scope-guard,
# `failures_protect_tracker` looks at tickets and at nothing else — this file is
# not one, on either backend ([73] guards the issues of this one and still not
# this) — and the witness of [70] knows refs, receipt **files** and the
# playthrough. Append-only with the last line winning means one line from a
# session is the whole of what it takes to change a record. Measured on
# 08/09/2026 (`sondes/passe-08-09/q2-*.bats`): one line with a live pid silences
# `claim_reclaim_stale`, leaves the ticket `claimed` and empties the frontier; one
# `receipt` line makes the drain's dossier send a human to a request of the
# session's choosing.
#
# **So a run reads its own copy, and what it did not write it names** ([77]). The
# copy is taken before the first session of the night, into the run's own witness
# directory — `$TMPDIR` under a `mktemp` name the pilot never exports ([30],
# [40]) — and every record this backend writes goes into it as well as into the
# file. That is the **remise** half: for the length of the run, a line a session
# appends changes nothing this pack reads. It is not a restore — nothing is put
# back, the file on disk keeps the forged line — and the naming half is
# `forge_sidecar_drift`, which reaches `run.log` and the receipt through
# `forensic_drift`.
#
# What that does **not** buy, written here rather than discovered:
#
#   - a run is the unit. A line appended when no run is up is in the next run's
#     baseline, exactly as [70]'s witness is, and nothing here can tell it from a
#     record an earlier run wrote.
#   - the drain has no copy. `human-loop.sh` takes no witness directory, so
#     `router_dossier` reads the file — which is why the reserve it prints for a
#     remote receipt names this file by its path.
#   - `forge__sidecar` is still the only durable copy, and it has to be: the
#     liveness of a claim is what one run tells the next, so a sidecar that lived
#     in `$TMPDIR` would give every run a tracker with no memory.

# The file itself, for the one reader outside this module that has to name it:
# the reserve `router_dossier` prints under the URL of a remote receipt. Public
# for that reason and not as a convenience — a drain that composed this path
# would be a second author for a layout only this backend knows.
forge_sidecar_path() {
  forge__sidecar
}

# The run's copy, and the baseline beside it. Two files rather than one because
# they answer two different questions, and the second one is what keeps a
# concurrent write from being read as a forgery: `sidecar` is everything this run
# holds — the baseline plus every record it has written since — and
# `sidecar.base` is the baseline alone, so a key that is missing from the file on
# disk can be told apart from a key this run is in the middle of appending.
#
# Refuses rather than writes half a copy: a run reading a truncated copy of its
# own tracker's liveness would reclaim tickets nobody abandoned.
forge_sidecar_witness() {
  local dir="${1:-}" file
  [ -n "$dir" ] && [ -d "$dir" ] || return 1
  file="$(forge__sidecar)" || return 1
  : >"$dir/sidecar.base" 2>/dev/null || return 1
  if [ -f "$file" ]; then
    cat "$file" >"$dir/sidecar.base" 2>/dev/null || return 1
  fi
  cat "$dir/sidecar.base" >"$dir/sidecar" 2>/dev/null || return 1
  FORGE__SIDECAR_COPY="$dir/sidecar"
  return 0
}

# What every read of this module goes through: the run's copy when it has one,
# the file otherwise. The fallback is the whole of what a drain and a `pack_run`
# outside a run get, and it is the behaviour this backend had before [77].
forge__reading() {
  if [ -n "$FORGE__SIDECAR_COPY" ] && [ -f "$FORGE__SIDECAR_COPY" ]; then
    printf '%s\n' "$FORGE__SIDECAR_COPY"
    return 0
  fi
  forge__sidecar
}

# The last record for an id, or nothing. Append-only with the last line winning:
# every writer here appends one short line, which a POSIX filesystem does not
# interleave, so two iterations recording two tickets never need a lock for this.
forge__local_record() {
  local id="$1" kind="$2" file value
  file="$(forge__reading)"
  [ -f "$file" ] || return 1
  # `ENVIRON` and not `-v`, for `forge__patch_field`'s reason: awk interprets the
  # escapes of a `-v` assignment, and an id may carry the `\\` this transport
  # renders a backslash with — which would look up a key one character shorter
  # than the one that was written.
  value="$(FORGE_ID="$id" FORGE_KIND="$kind" LC_ALL=C awk -F'\t' '
    BEGIN { id = ENVIRON["FORGE_ID"]; k = ENVIRON["FORGE_KIND"] }
    $1 == id && $2 == k { v = $3 }
    END { if (v == "" || v == "-") exit 1; print v }' "$file")" || return 1
  printf '%s\n' "$value"
  return 0
}

# The copy first and the file second, and the order is the guarantee rather than
# a preference. A sibling iteration comparing between the two writes has to find
# the value it reads on disk somewhere in this run's copy: written the other way
# round, the window between them is one in which a legitimate record is on disk
# and not yet in the copy, and the comparison below would accuse this run of what
# it is doing legally. It is [70]'s register rule — entered before the write and
# never after — one file over.
#
# And a copy that cannot be appended to refuses the whole write, which is the safe
# side and not an oversight: this run reads the copy, so a record that reached the
# file and not the copy is one the run would go on not knowing about — a claim it
# holds and cannot see, which is worse than a claim it failed to take.
forge__record_local() {
  local id="$1" kind="$2" value="$3" file dir
  file="$(forge__sidecar)"
  dir="$(dirname "$file")"
  mkdir -p "$dir" 2>/dev/null || return 1
  if [ -n "$FORGE__SIDECAR_COPY" ] && [ -f "$FORGE__SIDECAR_COPY" ]; then
    printf '%s\t%s\t%s\n' "$id" "$kind" "$value" \
      >>"$FORGE__SIDECAR_COPY" 2>/dev/null || return 1
  fi
  printf '%s\t%s\t%s\n' "$id" "$kind" "$value" >>"$file" 2>/dev/null || return 1
  return 0
}

# Every record whose value on disk is not one this run wrote or was handed,
# `id<TAB>kind<TAB>was<TAB>now`, sorted so two readings say things in the same
# order. Non-zero when nothing moved, which is every ordinary night.
#
# Membership in the **set** of values this run holds for a key, and not equality
# with the last one: two iterations write the sidecar, so the last value this run
# wrote for a key is a moving target and a record a sibling has just superseded
# is not a forgery.
#
# A key the copy has and the file does not is only reported when it was in the
# **baseline**: a key this run added and the file does not carry yet is the
# window `forge__record_local` opens on purpose, and reporting it would make an
# ordinary claim accuse the run that took it.
forge__sidecar_moved() {
  local dir="$1" file moved
  file="$(forge__sidecar)" || return 1
  [ -f "$file" ] || file=/dev/null
  moved="$(LC_ALL=C awk -F'\t' -v OFS='\t' \
    -v base="$dir/sidecar.base" -v copy="$dir/sidecar" '
    function take(   k) {
      if (NF < 3) return ""
      k = $1 SUBSEP $2
      id[k] = $1; kind[k] = $2; val = $3
      return k
    }
    FILENAME == base { k = take(); if (k != "") had[k] = val; next }
    FILENAME == copy {
      k = take()
      if (k != "") { ours[k SUBSEP val] = 1; wrote[k] = val }
      next
    }
    { k = take(); if (k != "") now[k] = val }
    END {
      for (k in now) {
        if ((k SUBSEP now[k]) in ours) continue
        print id[k], kind[k], ((k in wrote) ? wrote[k] : "-"), now[k]
      }
      for (k in had) {
        if (k in now) continue
        print id[k], kind[k], ((k in wrote) ? wrote[k] : had[k]), "-"
      }
    }' "$dir/sidecar.base" "$dir/sidecar" "$file" | LC_ALL=C sort)" || return 1
  [ -n "$moved" ] || return 1
  printf '%s\n' "$moved"
  return 0
}

# One clause naming what moved and what it costs. Three kinds of record times
# three directions, because a reader acts on each of them differently — and the
# kind matters more here than anywhere else in this pack: the three records of
# this file decide who holds a ticket, which request gets rewritten, and which
# URL a human is sent to.
forge__sidecar_clause() {
  local id="$1" kind="$2" was="$3" now="$4" what where
  where="$(forge__sidecar)"
  case "$kind" in
    claim)
      what="the \`Claimed:\` this backend answers for \`$id\`, which is the whole of its liveness: an owner this pack can ping keeps the ticket out of the frontier for as long as that process lives, and with CLAIM_TTL disabled for good"
      ;;
    receipt)
      what="where the audit receipt of \`$id\` is, which is the URL the human sink shows as its verdicts, its findings and the zones nothing judged"
      ;;
    request)
      what="which request of the forge this pack rewrites with the receipt of \`$id\`"
      ;;
    *)
      what="a \`$kind\` record of \`$id\`, which this pack does not write and does not read"
      ;;
  esac
  case "$was:$now" in
    -:*) printf '%s appeared in %s while this run was in flight, and no iteration of this run wrote it. It is %s\n' "$kind" "$where" "$what" ;;
    *:-) printf '%s is gone from %s, and this run did not remove it. It said `%s`, and it was %s\n' "$kind" "$where" "$was" "$what" ;;
    *) printf '%s in %s says `%s` and this run wrote `%s`. It is %s\n' "$kind" "$where" "$now" "$was" "$what" ;;
  esac
  return 0
}

# The iteration's channel, in the shape `forensic_drift` passes on:
# `subject<TAB>outcome<TAB>message`. The subject is the file and not the record,
# because a subject is what sends somebody somewhere ([15]) and the record is in
# the sentence.
forge_sidecar_drift() {
  local dir="${1:-}" id kind was now clause
  [ -n "$dir" ] || return 1
  [ -f "$dir/sidecar" ] && [ -f "$dir/sidecar.base" ] || return 1
  proc_lines "$(forge__sidecar_moved "$dir" || true)"
  for now in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$now" id kind was now
    [ -n "$kind" ] || continue
    clause="$(forge__sidecar_clause "$id" "$kind" "$was" "$now")"
    printf '%s\t%s\t%s\n' "$(forge__sidecar)" sidecar-drift \
      "the local record this backend keeps about a ticket moved while this run was in flight: $clause — this run read its own copy, so nothing it decided came from that line, and nothing here puts the file back or refuses over it"
  done
  return 0
}

# ── the rule the prompt hands a session about a tracker that is not here ─────
#
# [17]'s shape and [88]'s generalisation of it, on the transport where the local
# backend's sentence would be a fiction. There is no directory of this repository
# holding tickets, so there is nothing here to take out of an index and a rule
# telling a session not to stage the tracker would be naming nothing. What the
# two forges owe a session is the other half — the issues are listed before it
# starts and one that moved is put back over the network ([73]) — and then the
# one zone of *this* repository they really do write, which is the sidecar above:
# `gate_is_bookkeeping` takes it out of the scope-guard, `failures_protect_tracker`
# looks at tickets and this is not one, and nothing puts it back ([77]).
#
# The sidecar is named by asking for it rather than by composing the path a second
# time, for `forge_sidecar_path`'s own reason: a layout only this backend knows
# must not have a second author — and here the second author would be the sentence
# a session is asked to obey.
#
# Non-zero when this backend keeps no sidecar, which no shipped forge does: the
# dispatcher's own answer is what a backend with nothing to say gets.
forge_session_rule() {
  local flavour="$1" sidecar root
  sidecar="$(forge_sidecar_path)" || return 1
  root="$(ralph_project_root)"
  case "$sidecar" in
    "$root"/*) sidecar="${sidecar#"$root"/}" ;;
  esac
  printf '%s\n' \
    "- Do not change the ticket's status, and do not edit any ticket at all." \
    '  The loop marks them, after the gate. Both are checked, not just asked: the' \
    '  issues are listed before this session starts, any one that moved is put back' \
    '  over the network from that listing, and an iteration that edited one cannot be' \
    '  green.' \
    '- There is nothing of this tracker in this repository to stage or commit. The' \
    '  tickets of this project are issues of the `'"$flavour"'` repository named by' \
    '  `TRACKER_REPO`, and no tree of this repository holds them.' \
    '- What does live here is `'"$sidecar"'`, where this backend keeps what only this' \
    '  machine knows about a ticket: who holds a claim and since when, and which' \
    '  request carries its receipt. Nothing takes it out of the index and nothing puts' \
    '  it back — a line appended there is what the next run starts from. Leave it' \
    '  alone; no control here would notice.'
}

# ── what a session wrote in this tracker, put back ([73] on [21], [18]) ──────
#
# The half [18] named and did not take. A session of a remote backend writes this
# tracker **over the network**: no tree object of this repository sees it, no
# scope-guard, no rollback, no witness — and the ticket it is most likely to write
# is its own, whose `Write-surface:` is the contract the gate is about to judge it
# against. Until this existed the guard had no transport here at all and said so
# once a run; what it says now is what it put back.
#
# **A snapshot is the listing, which is what makes it affordable** — one request
# renders every body, so the whole tracker is one photograph and not one request
# per ticket. It lives in a variable of the shell that took it and never in a file
# ([75], [81]): a snapshot is exactly the object whose content decides a **write**,
# and a file under `$TMPDIR` is one the judged session enumerates (the pass of
# 10/09/2026).
#
# **Keyed on the number and never on the id**, and that is not a detail of the
# implementation — it is the one thing this backend can do that the local one
# cannot. An id here is `<number>-<slug>` and the slug is read out of the **body**,
# so a session that rewrites the `Slug:` line of its own ticket changes its id
# without changing the ticket: keyed on ids, the same issue reads as one that
# vanished and one that appeared, and the quarantine escalates the ticket the loop
# was working on. The number is what the forge allocated and what nothing in a
# body can move.
#
# What the record carries is compared whole — body, state and assignee — because
# each of the three decides something: the body is every field this pack reads,
# the state is what a human sees as open or closed, and the assignee is the
# published half of a claim, which `forge__claimed` falls back to when this
# machine holds no local record and which reads as `foreign` — never pinged, never
# reclaimed on sight, out of the frontier for as long as `CLAIM_TTL` allows.

# The whole tracker as it stands, one escaped record per line. Non-zero when the
# listing refuses, which is [59]'s rule in the place it costs the most: a snapshot
# read as empty is a tracker in which every later ticket is a creation.
forge_snapshot() {
  local flavour="$1"
  forge__records "$flavour" || return 1
  return 0
}

# What moved since that snapshot, in the vocabulary `lib/tracker.sh` fixes:
# `edited <id>` and `added <id>`, one per line. This backend has no `other` and no
# `blind` — an issue is not a file, its number is an integer the forge allocated,
# and there is nothing beside a ticket in this storage to move.
#
# `2` and never a short answer when the tracker could not be listed: a comparison
# against nothing is "nothing moved", which is what makes an iteration green.
#
# The comparison is one pass of `awk` over the two listings rather than a lookup
# per ticket, and the ids are composed afterwards for the records it emitted —
# which is none on an ordinary night. `forge__record_id` is asked rather than
# rebuilt here: how an id is made of a number and a slug is one line of this file
# and must stay one.
#
# The two are handed to it as one stream with a line between them, and that line
# can never be one of theirs: a record starts with the number the forge allocated
# and carries four separators, so no line of either listing is a lone `\001`. A
# body that holds that byte travels inside field five and is compared there, which
# is what it is for.
forge_snapshot_moved() {
  local flavour="$1" before="$2" now moved sep outcome num slug id
  [ -n "$before" ] || return 2
  now="$(forge__records "$flavour")" || return 2
  sep="$(printf '\001')"
  moved="$(printf '%s\n' "$before" "$sep" "$now" | LC_ALL=C awk -F'\t' -v OFS='\t' -v sep="$sep" '
    $0 == sep { half = 1; next }
    half == 0 {
      if ($1 != "") { was[$1] = $0; slug[$1] = $2; had[$1] = 1 }
      next
    }
    {
      if ($1 == "") next
      here[$1] = 1
      if (!($1 in had)) { print "added", $1, $2; next }
      if ($0 != was[$1]) print "edited", $1, slug[$1]
    }
    # A number the snapshot held and the listing no longer does. `edited` and not
    # a word of its own: the caller asks for it back, this backend cannot recreate
    # an issue somebody deleted, and what a human then reads is the sentence for a
    # ticket that could not be put back — which is exactly what happened.
    END { for (k in had) if (!(k in here)) print "edited", k, slug[k] }
  ' | LC_ALL=C sort -t"$(printf '\t')" -k2,2n
  )" || return 2

  proc_lines "$moved"
  for slug in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    proc_split $'\t' "$slug" outcome num slug
    [ -n "$num" ] || continue
    id="$(forge__record_id "$num" "$slug")" || continue
    printf '%s\t%s\n' "$outcome" "$id"
  done
  return 0
}

# One ticket back to what that snapshot holds, and non-zero when any part of it
# could not be.
#
# Three writes at most and none of them unconditional: a restore that rewrote a
# body nobody touched would move the ticket by this guard's own hand, and would
# cost a request per window on the ordinary path.
#
# **The assignee is put back only towards nobody**, and the asymmetry is the
# router's argument one module over: `forge__assign` writes `TRACKER_USER` and
# nothing else, so handing an issue back to a login this pack never stamped means
# writing a claim nobody measured — a restore that invents is worse than the
# silence it replaces. The direction that matters is covered: an assignee a
# session **added** takes a ticket out of the frontier, and that one is removed.
# The other direction refuses, which the caller says out loud and pays for with
# the iteration.
forge_snapshot_restore() {
  local flavour="$1" id="$2" before="$3"
  local num rec_b rec_n was_body now_body was_state now_state was_who now_who
  local body bodykey payload
  [ -n "$before" ] || return 1
  num="$(forge__number "$id")" || return 1
  rec_b="$(printf '%s\n' "$before" |
    LC_ALL=C awk -F'\t' -v n="$num" '$1 == n { print; found = 1; exit }
      END { if (!found) exit 1 }')" || return 1
  # Read before anything is written, and refused rather than filled in ([82]):
  # `forge__record` answers `1` for an issue that is not there and `2` for a
  # tracker it could not read, and a restore that took either as "it says nothing"
  # would rewrite a ticket with what it never read.
  rec_n="$(forge__record "$flavour" "$id")" || return 1

  was_body="$(printf '%s' "$rec_b" | cut -f5-)"
  now_body="$(printf '%s' "$rec_n" | cut -f5-)"
  if [ "$was_body" != "$now_body" ]; then
    body="$(forge__unescape "$was_body")"
    bodykey="$(forge__spec "$flavour" body-key)" || return 1
    payload="{\"$bodykey\":$(printf '%s' "$body" | forge_json_string)}"
    forge__update "$flavour" "$num" "$payload" || return 1
  fi

  was_state="$(printf '%s' "$rec_b" | cut -f4)"
  now_state="$(printf '%s' "$rec_n" | cut -f4)"
  if [ "$was_state" != "$now_state" ]; then
    case "$was_state" in
      closed) forge__close "$flavour" "$id" || return 1 ;;
      *) forge__reopen "$flavour" "$id" || return 1 ;;
    esac
  fi

  was_who="$(printf '%s' "$rec_b" | cut -f3)"
  now_who="$(printf '%s' "$rec_n" | cut -f3)"
  if [ "$was_who" != "$now_who" ]; then
    [ -z "$was_who" ] || return 1
    forge__unassign "$flavour" "$num" || return 1
  fi
  return 0
}

# The `Claimed:` record of a ticket, in the shape the interface fixes:
# `owner=<who> at=<iso8601>`. Empty when nothing holds it.
forge__claimed() {
  local flavour="$1" id="$2" rec who record now
  record="$(forge__local_record "$id" claim)" || record=''
  if [ -n "$record" ]; then
    printf '%s\n' "$record"
    return 0
  fi
  rec="$(forge__record "$flavour" "$id")" || return $?
  who="$(printf '%s' "$rec" | cut -f3)"
  [ -n "$who" ] || return 0
  now="$(ralph_now)"
  record="owner=assignee:$who at=$now"
  # First sight, stamped so that the backstop counts from something. Recorded and
  # not recomputed: a timestamp recomputed on every read is a claim that is never
  # older than a second, which is a backstop that never fires.
  forge__record_local "$id" claim "$record" || true
  printf '%s\n' "$record"
  return 0
}

# The guard that serialises what this machine does to the tracker: taking a claim,
# and opening a ticket under a slug nobody else has taken. Beside the run lock and
# not on a ticket, for [49]'s rule — a guard about the tracker as a whole belongs
# where the run lock is.
#
# **It serialises this machine and nothing more, and that is the honest limit of a
# remote backend here.** Neither forge offers a compare-and-swap on an issue, so
# two runs on two hosts can both read `ready-for-agent` and both stamp themselves.
# That is spec §213 — liveness is single-machine, there is no distributed
# orchestration — said in the one place where somebody would otherwise assume the
# forge provides it.
forge__guard() {
  printf '%s/.forge.guard\n' "$(ralph_feature_dir)"
}

forge__guard_take() {
  local tries=120
  while [ "$tries" -gt 0 ]; do
    state_guard_take "$(forge__guard)" "forge guard" "${FEATURE:-unknown}" && return 0
    tries=$((tries - 1))
    sleep 0.05
  done
  return 1
}

forge__guard_release() {
  state_guard_release "$(forge__guard)"
  return 0
}

forge_claim() {
  local flavour="$1" id="$2" owner="${3:-pid:$$}" rec num status rc=0
  num="$(forge__number "$id")" || return 1

  forge__guard_take || return 1
  forge__forget
  rec="$(forge__record "$flavour" "$id")" || {
    forge__guard_release
    return 1
  }
  status="$(forge__field_of "$(forge__unescape "$(printf '%s' "$rec" | cut -f5-)")" Status)"
  if [ "$status" = ready-for-agent ]; then
    if forge__set_fields "$flavour" "$id" Status claimed; then
      forge__record_local "$id" claim "owner=$owner at=$(ralph_now)" || rc=1
      forge__assign "$flavour" "$num" || true
    else
      rc=1
    fi
  else
    rc=1
  fi
  forge__guard_release
  return "$rc"
}

# The claim as the forge tells it. A failure here is **not** a failed claim: the
# ticket is already `claimed` in the body, which is what every read of this pack
# goes through, and refusing would leave a ticket marked and unowned. Said, and
# carried on.
forge__assign() {
  local flavour="$1" num="$2" payload
  [ -n "${TRACKER_USER:-}" ] || return 0
  payload="$(forge__assign_payload "$flavour")" || return 0
  forge__update "$flavour" "$num" "$payload" || {
    printf 'forge: %s could not be assigned to %s — the claim stands in the ticket, and the forge does not show it\n' \
      "$num" "$TRACKER_USER" >&2
    return 1
  }
  return 0
}

forge__unassign() {
  local flavour="$1" num="$2" payload
  payload="$(forge__spec "$flavour" unassign)" || return 0
  forge__update "$flavour" "$num" "$payload" || return 1
  return 0
}

# What to send to hand the issue to `TRACKER_USER`. One forge names the login,
# the other wants a numeric id — looked up once per shell, because a lookup per
# claim is a request per ticket for an answer that does not change.
forge__assign_payload() {
  local flavour="$1" how uid
  how="$(forge__spec "$flavour" assign-by)" || return 1
  case "$how" in
    login) printf '{"assignees":["%s"]}\n' "$TRACKER_USER" ;;
    id)
      uid="$(forge__user_id "$flavour")" || return 1
      printf '{"assignee_ids":[%s]}\n' "$uid"
      ;;
    *) return 1 ;;
  esac
  return 0
}

forge__user_id() {
  local flavour="$1" path body uid
  if [ "$FORGE__USER_ID_KEY" = "$flavour/$TRACKER_USER" ] && [ -n "$FORGE__USER_ID" ]; then
    printf '%s\n' "$FORGE__USER_ID"
    return 0
  fi
  path="$(forge__path "$flavour" user "$TRACKER_USER")" || return 1
  body="$(forge__api "$flavour" GET "$path")" || return 1
  uid="$(printf '%s\n' "$body" | forge_json | LC_ALL=C awk -F'\t' '$1 == "0.id" { print $2; exit }')" || return 1
  [ -n "$uid" ] || return 1
  FORGE__USER_ID="$uid"
  FORGE__USER_ID_KEY="$flavour/$TRACKER_USER"
  printf '%s\n' "$uid"
  return 0
}

# Every transition that stops this machine holding the ticket drops the local
# record with it. A record left behind is a claim this pack would go on believing
# it holds, on a ticket somebody else has since taken.
forge__drop_claim() {
  local flavour="$1" id="$2" num
  forge__record_local "$id" claim '-' || true
  num="$(forge__number "$id")" || return 0
  forge__unassign "$flavour" "$num" || true
  return 0
}

# ── the transitions ──────────────────────────────────────────────────────────

forge_unclaim() {
  local flavour="$1" id="$2"
  forge__set_fields "$flavour" "$id" Status ready-for-agent Claimed --drop || return 1
  forge__drop_claim "$flavour" "$id"
  return 0
}

# The gate came back green — and on this backend that is not the last word, when
# the project asked for one ([18]'s AC on `wait_ci`).
#
# The order is the guarantee: the request is opened and its CI is waited on
# **before** anything is closed, so a ticket whose pipeline goes red is never
# `resolved` for a moment. On red, on a timeout, or when the request could not be
# opened at all, this escalates instead and refuses.
#
# **What that refusal costs, said here because nothing else says it.** `loop.sh`
# does not read this operation's status — it journals `resolved` and moves on —
# so a red pipeline leaves `run.log` saying `resolved` while the tracker says
# `ready-for-human`. The tracker is right: it is the authority every later scan,
# the drain included, reads. The journal records this run's own verdict, which was
# the gate's, and the forge's verdict arrives after it. Making the loop read the
# status is a change to the loop's control flow, which [18] is explicitly not
# allowed to make; it is written down in `docs/frontiere-de-confiance.md` and owned
# by a ticket of its own.
forge_mark_resolved() {
  local flavour="$1" id="$2" verdict
  if forge__wait_ci_wanted; then
    verdict="$(forge__integrate "$flavour" "$id")" || {
      forge_mark_escalated "$flavour" "$id" "${verdict:-ci-unreachable}" || true
      return 1
    }
  fi
  forge__set_fields "$flavour" "$id" Status resolved Claimed --drop Failures --drop || return 1
  forge__drop_claim "$flavour" "$id"
  forge__close "$flavour" "$id" || true
  return 0
}

forge_mark_escalated() {
  local flavour="$1" id="$2"
  [ "$#" -ge 3 ] || return 2
  local reason="$3"
  if [ -n "$reason" ]; then
    forge__set_fields "$flavour" "$id" Status ready-for-human Escalation "$reason" Claimed --drop || return 1
  else
    forge__set_fields "$flavour" "$id" Status ready-for-human Escalation --drop Claimed --drop || return 1
  fi
  forge__drop_claim "$flavour" "$id"
  forge__reopen "$flavour" "$id" || true
  return 0
}

forge_mark_ready() {
  local flavour="$1" id="$2"
  forge__set_fields "$flavour" "$id" Status ready-for-agent Claimed --drop Escalation --drop || return 1
  forge__drop_claim "$flavour" "$id"
  forge__reopen "$flavour" "$id" || true
  return 0
}

forge_mark_wontfix() {
  local flavour="$1" id="$2"
  forge__set_fields "$flavour" "$id" Status wontfix Claimed --drop Escalation --drop \
    Failures --drop || return 1
  forge__drop_claim "$flavour" "$id"
  forge__close "$flavour" "$id" || true
  return 0
}

forge_clear_failures() {
  local flavour="$1" id="$2"
  forge__set_fields "$flavour" "$id" Failures --drop
}

forge_bump_failures() {
  local flavour="$1" id="$2" current next
  current="$(forge_field "$flavour" "$id" Failures)" || current=''
  case "$current" in
    '' | *[!0-9]*) current=0 ;;
  esac
  next=$((current + 1))
  forge__set_fields "$flavour" "$id" Failures "$next" || return 1
  printf '%s\n' "$next"
  return 0
}

# Hold a ticket until other tickets are resolved, keeping the blockers already
# there — the same merge the local backend makes, and for the same reason: they
# were resolved when it entered the frontier, so dropping them loses what a human
# wrote and changes nothing for the loop.
forge_block_on() {
  local flavour="$1" id="$2" deps="${3:-}" current dep merged=''
  current="$(forge_field "$flavour" "$id" 'Blocked by')" || current=''
  for dep in $(printf '%s %s' "$current" "$deps" | tr ',' ' '); do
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
  forge__set_fields "$flavour" "$id" "Blocked by" \
    "$(printf '%s' "$merged" | tr ' ' ',' | sed 's/,/, /g')"
}

forge__close() {
  local flavour="$1" id="$2" num payload
  num="$(forge__number "$id")" || return 1
  payload="$(forge__spec "$flavour" close)" || return 1
  forge__update "$flavour" "$num" "$payload"
}

forge__reopen() {
  local flavour="$1" id="$2" num payload
  num="$(forge__number "$id")" || return 1
  payload="$(forge__spec "$flavour" reopen)" || return 1
  forge__update "$flavour" "$num" "$payload"
}

# ── creating ─────────────────────────────────────────────────────────────────

# The slug as this backend will hand it out. Normalised **before** it becomes part
# of an id and never after it has been read back ([48]): a title is prose and a
# caller's slug is prose too, and an id is a line in every list this pack carries.
forge__slug() {
  local slug
  slug="$(printf '%s' "$1" | tr 'A-Z' 'a-z' |
    tr -c 'a-z0-9-' '-' | sed -e 's/-\{1,\}/-/g' -e 's/^-//' -e 's/-$//' |
    cut -c1-60 | sed 's/-$//')" || slug=''
  printf '%s\n' "$slug"
  return 0
}

forge_open_ticket() {
  forge__open "$1" "$2" "$3" ''
}

forge_open_unique() {
  forge__open "$1" "$2" "$3" unique
}

# The body is read before the guard is taken, for the reason the local backend
# reads it before allocating a number: under the guard, the whole creation path
# would wait on somebody else's stdin.
forge__open() {
  local flavour="$1" slug="$2" title="$3" unique="${4:-}" body payload num id records rc=0
  body="$(cat)"
  slug="$(forge__slug "$slug")"
  [ -n "$slug" ] || slug=ticket

  forge__guard_take || {
    printf 'forge: refusing to open a ticket against a tracker nothing serialises\n' >&2
    return 1
  }
  forge__forget

  # The listing is taken **here**, on a statement of its own, and the scan below
  # is handed records rather than a flavour ([78]). `forge__slug_taken` used to
  # read `forge__records` inside the heredoc that feeds it, where a status cannot
  # survive: a listing that refused arrived as an empty list, an empty list reads
  # "no ticket carries this slug", and this function opened. That is [59]'s rule
  # in the one place where the answer is a **write** — and since [76] the refusal
  # needs no outage to happen, because a tracker that does not end within
  # `FORGE_PAGES` refuses every listing of every run. Each `retro-*` and each
  # `capability-*` meant to exist once was reopened at every pass, on a human's
  # tracker, with nothing saying so.
  #
  # **A refusal is not "the slug is free", and it is not "the slug is taken"
  # either.** The signature of `open_unique` says an empty stdout means "one is
  # already waiting", and that is a success; there is no third thing it can print
  # without becoming a different operation. So the third answer goes on the
  # channel that is left — a non-zero status, which `tracker__dispatch` carries
  # back to the caller, and a sentence saying which slug and why.
  if [ -n "$unique" ]; then
    records="$(forge__records "$flavour")" || {
      forge__guard_release
      printf 'forge: the tracker could not be listed — refusing to open "%s", because a listing that refused does not say the slug is free\n' \
        "$slug" >&2
      return 1
    }
    if forge__slug_taken "$records" "$slug"; then
      forge__guard_release
      return 0
    fi
  fi

  # The slug is a field of the body and not a decoration of the title, because it
  # has to come back in the **listing** — one request for the whole tracker — and
  # because a title is what a human renames.
  body="$(forge__patch_field "$body" Slug "$slug")"
  payload="$(forge__create_payload "$flavour" "$title" "$body")" || rc=1
  if [ "$rc" = 0 ]; then
    num="$(forge__create "$flavour" "$payload")" || rc=1
  fi
  forge__guard_release
  [ "$rc" = 0 ] || return 1
  id="$num-$slug"
  printf '%s\n' "$id"
  return 0
}

forge__create_payload() {
  local flavour="$1" title="$2" body="$3" bodykey
  bodykey="$(forge__spec "$flavour" body-key)" || return 1
  printf '{"title":%s,"%s":%s}\n' \
    "$(printf '%s' "$title" | forge_json_string)" "$bodykey" \
    "$(printf '%s' "$body" | forge_json_string)"
  return 0
}

forge__create() {
  local flavour="$1" payload="$2" path body idkey num
  path="$(forge__path "$flavour" create)" || return 1
  idkey="$(forge__spec "$flavour" id-key)" || return 1
  body="$(forge__api "$flavour" POST "$path" "$payload")" || return 1
  num="$(printf '%s\n' "$body" | forge_json |
    LC_ALL=C awk -F'\t' -v k="$idkey" '$1 == k { print $2; exit }')" || return 1
  [ -n "$num" ] || return 1
  forge__changed
  printf '%s\n' "$num"
  return 0
}

# Does any ticket already carry this slug — asked of records the caller already
# holds, and that argument is the whole of [78]. Reading the tracker here would
# put the read back inside the heredoc, where the only two answers are "a line
# matched" and "no line matched": a listing that refused has no way to be either,
# so it was the second one. The caller reads the listing on its own line and
# decides; this stays a scan over lines, which is all it ever settled.
forge__slug_taken() {
  local records="$1" slug="$2" line s
  proc_lines "$records"
  for line in ${PROC_LINES[@]+"${PROC_LINES[@]}"}; do
    [ -n "$line" ] || continue
    s="$(forge__field_at 2 "$line")" || continue
    [ "$s" = "$slug" ] || continue
    return 0
  done
  return 1
}

# An id no other ticket shares, which on a forge is the id it already has: numbers
# are allocated server-side, so the collision `tracker_renumber` exists to undo
# cannot happen here. Written down rather than deduced from the fact that it works
# ([27]) — and the question underneath still has an answer: `forge__record` matches
# on the number, and a number is unique in a repository, so two tickets never claim
# one identifier.
forge_renumber() {
  printf '%s\n' "$2"
  return 0
}

forge_append_note() {
  local flavour="$1" id="$2" num note path payload
  num="$(forge__number "$id")" || return 1
  note="$(cat)"
  path="$(forge__path "$flavour" note "$num")" || return 1
  payload="{\"body\":$(printf '%s' "$note" | forge_json_string)}"
  forge__api "$flavour" POST "$path" "$payload" >/dev/null || return 1
  return 0
}

# ── the receipt, which is the request ────────────────────────────────────────
#
# On this backend the audit receipt is the pull (or merge) request of the
# iteration ([10], spec §52). The document arrives on stdin and a location goes
# back on stdout, exactly as it does for a file.
#
# **What becomes of the git references the receipt carries**, which [10] left to
# this ticket. The receipt sends a reader to `git show <sha>` and
# `git log -p failed/<id>`, and those are objects of the repository the run was
# started in — a sentence that references nothing for somebody who does not have
# it. The answer is not to inline the diff, which [10] refused and for a reason
# that has not changed: a receipt is not a second copy of the repository. The
# answer is that **this backend pushes the branch it is talking about**. The
# request carries the tree, the reader is looking at the diff while reading the
# receipt, and the shas resolve for anybody who fetched. What is still local is
# `failed/<id>`, and the receipt already says so in its own words.
#
# **What attests it, and what does not** ([70]). Nothing here does. A file receipt
# lives in the main working tree, which is a zone this pack witnesses; a request
# lives on a service a session reaches over the network, and no scope-guard, no
# rollback and no witness of this pack sees a write made there. `tracker_receipt_dir`
# refuses on this backend, the run says so once at startup (`forensic_uncovered`),
# and `router_dossier` prints the reserve written for it rather than the one written
# for a file. What does attest it is the forge's own record of who wrote what,
# which this pack neither reads nor checks.
#
# **It writes no ticket**, and that is a decision rather than a limitation ([10]):
# an adapter that wrote a link, a label or a comment onto the issue while emitting
# a receipt would have to note the id in the register of [13] itself, and the
# register belongs to the dispatcher — which exempts `emit_receipt` precisely
# because it writes a document *about* a ticket. So the link between the two is
# made by the forge, out of the `#<number>` the request's body carries, and the
# only thing this machine writes down is where the request is.
forge_emit_receipt() {
  local flavour="$1" id="$2" doc url
  doc="$(cat)"
  url="$(forge__request "$flavour" "$id" "$doc")" || return 1
  printf '%s\n' "$url"
  return 0
}

# Where the request for this ticket is, as this machine recorded it. Non-zero and
# silent when there is none — which on this backend also covers "this machine has
# never emitted a receipt for it", and that is the contract ([16]): the answer is
# "there is nothing to read", never a URL that resolves to nothing.
forge_receipt_path() {
  forge__local_record "$2" receipt
}

# The request, opened **or updated**, with the receipt as its body. The URL on
# stdout.
#
# Opened once per ticket and rewritten afterwards, which is not an optimisation: a
# second `POST` for a head branch that already has a request is a 422 on one forge
# and a duplicate on the other, and this is called twice on an ordinary green
# iteration — once by `mark_resolved`, which needs the request to exist before it
# can wait for its pipeline, and once by `emit_receipt`, which has the document.
# Which of the two happened is remembered where every other local fact about a
# ticket is, in the sidecar.
forge__request() {
  local flavour="$1" id="$2" doc="$3"
  local num branch head base payload path method body url urlkey idkey reqid bodykey
  num="$(forge__number "$id")" || return 1
  reqid="$(forge__local_record "$id" request)" || reqid=''
  head="$(forge__spec "$flavour" branch-prefix)" || head='ralph-'
  head="$head$id"

  branch="$(forge__push "$id" "$head")" || return 1

  if [ -n "$reqid" ]; then
    path="$(forge__path "$flavour" request-one "$reqid")" || return 1
    method="$(forge__spec "$flavour" update-method)" || return 1
    bodykey="$(forge__spec "$flavour" request-body-key)" || return 1
    payload="{\"$bodykey\":$(forge__receipt_text "$num" "$doc" | forge_json_string)}"
  else
    base="$(forge__base_branch)" || return 1
    path="$(forge__path "$flavour" request)" || return 1
    method=POST
    payload="$(forge__request_payload "$flavour" "$id" "$num" "$head" "$base" "$doc")" || return 1
  fi

  body="$(forge__api "$flavour" "$method" "$path" "$payload")" || return 1
  urlkey="$(forge__spec "$flavour" request-url-key)" || return 1
  idkey="$(forge__spec "$flavour" id-key)" || return 1
  url="$(printf '%s\n' "$body" | forge_json |
    LC_ALL=C awk -F'\t' -v k="$urlkey" '$1 == k { print $2; exit }')" || url=''
  [ -n "$url" ] || return 1
  if [ -z "$reqid" ]; then
    reqid="$(printf '%s\n' "$body" | forge_json |
      LC_ALL=C awk -F'\t' -v k="$idkey" '$1 == k { print $2; exit }')" || reqid=''
    [ -z "$reqid" ] || forge__record_local "$id" request "$reqid" || true
  fi
  forge__record_local "$id" receipt "$url" || true
  forge__record_local "$id" branch "$branch" || true
  printf '%s\n' "$url"
  return 0
}

# The issue number in the body, and it is the only link this adapter makes: both
# forges cross-reference an issue a request mentions, so a human sees the two
# together without this pack writing a word on the ticket ([10]).
forge__receipt_text() {
  printf 'Audit receipt for #%s.\n\n%s\n' "$1" "$2"
}

forge__request_payload() {
  local flavour="$1" id="$2" num="$3" head="$4" base="$5" doc="$6" headkey basekey
  headkey="$(forge__spec "$flavour" head-key)" || return 1
  basekey="$(forge__spec "$flavour" base-key)" || return 1
  doc="$(forge__receipt_text "$num" "$doc")"
  printf '{"title":%s,"%s":%s,"%s":%s,"%s":%s}\n' \
    "$(printf 'ralph: %s' "$id" | forge_json_string)" \
    "$headkey" "$(printf '%s' "$head" | forge_json_string)" \
    "$basekey" "$(printf '%s' "$base" | forge_json_string)" \
    "$(forge__spec "$flavour" request-body-key)" \
    "$(printf '%s' "$doc" | forge_json_string)"
  return 0
}

# The tree this iteration left, pushed under a name the request can point at. The
# name of the ref that was pushed, on stdout.
#
# `failed/<id>` when the attempt was rolled back and that ref exists, and `HEAD`
# otherwise: those are the two trees a receipt is ever about, and reading the
# repository for it rather than an environment variable keeps this adapter out of
# the loop's own vocabulary.
forge__push() {
  local id="$1" head="$2" src='HEAD'
  if proc_git rev-parse --verify --quiet "refs/heads/failed/$id" >/dev/null 2>&1; then
    src="refs/heads/failed/$id"
  fi
  proc_git push --force "${RECEIPT_REMOTE:-origin}" "$src:refs/heads/$head" >/dev/null 2>&1 || {
    printf 'forge: could not push %s to %s — there is no request to write the receipt into\n' \
      "$src" "${RECEIPT_REMOTE:-origin}" >&2
    return 1
  }
  printf '%s\n' "$src"
  return 0
}

# What the request is opened against. Configured, or the remote's own default
# branch, and refused when neither answers — a request opened against a guess is a
# diff nobody asked for.
forge__base_branch() {
  local ref
  if [ -n "${RECEIPT_BASE:-}" ]; then
    printf '%s\n' "$RECEIPT_BASE"
    return 0
  fi
  ref="$(proc_git symbolic-ref --quiet "refs/remotes/${RECEIPT_REMOTE:-origin}/HEAD" 2>/dev/null)" || ref=''
  if [ -n "$ref" ]; then
    printf '%s\n' "${ref##*/}"
    return 0
  fi
  printf 'forge: RECEIPT_BASE is not set and %s has no default branch — nothing says what this request is against\n' \
    "${RECEIPT_REMOTE:-origin}" >&2
  return 1
}

# ── waiting for the forge's own verdict ──────────────────────────────────────

# Whether this run waits for CI. `off` never, `on` always, `auto` when the forge
# reports a pipeline for the branch — which is the default, and the only reading
# of "on by default if CI is detected" that does not block a project that has none.
forge__wait_ci_wanted() {
  case "${WAIT_CI:-auto}" in
    off | 0 | no) return 1 ;;
    *) return 0 ;;
  esac
}

# Open the request for this iteration and wait for its pipeline. Empty on stdout
# and zero when the forge said green (or had nothing to say and `WAIT_CI=auto`);
# a reason on stdout and non-zero otherwise, which is what `mark_resolved`
# escalates with.
forge__integrate() {
  local flavour="$1" id="$2" branch status waited=0 step limit
  limit="${WAIT_CI_TIMEOUT:-${GATE_TIMEOUT:-1800}}"
  case "$limit" in
    '' | *[!0-9]*) limit=1800 ;;
  esac
  step="${FORGE_CI_POLL:-10}"
  case "$step" in
    '' | *[!0-9]*) step=10 ;;
  esac

  forge__request "$flavour" "$id" "$(forge__pending_note "$id")" >/dev/null || {
    printf 'ci-unreachable\n'
    return 1
  }
  branch="$(forge__spec "$flavour" branch-prefix)" || branch='ralph/'
  branch="$branch$id"

  while [ "$waited" -le "$limit" ]; do
    status="$(forge__ci_status "$flavour" "$branch")" || status='unknown'
    case "$status" in
      success)
        return 0
        ;;
      none)
        # No pipeline at all. `auto` reads that as "this project has no CI", which
        # is the whole of the opt-in; `on` is a project that said it has one, and
        # a missing pipeline is then a fact worth escalating rather than passing.
        case "${WAIT_CI:-auto}" in
          on | 1 | yes)
            printf 'ci-absent\n'
            return 1
            ;;
          *) return 0 ;;
        esac
        ;;
      failed)
        printf 'ci-red\n'
        return 1
        ;;
      unknown)
        printf 'ci-unreachable\n'
        return 1
        ;;
    esac
    sleep "$step"
    waited=$((waited + step))
  done
  printf 'ci-timeout\n'
  return 1
}

# What a request says while its receipt is not written yet. The receipt replaces
# it the moment the iteration has one, and a request whose body was empty until
# then would be a review surface that says nothing during the only window somebody
# might be watching it.
forge__pending_note() {
  printf 'Opened by ralph for %s. The audit receipt replaces this text when the iteration has one.\n' "$1"
}

# `success`, `failed`, `pending`, `none` or `unknown` for a branch. `unknown` is a
# forge that would not answer, and it is deliberately not `none`: read as "there is
# no CI" it would pass a green through a network that said nothing ([59]'s rule,
# one module over).
forge__ci_status() {
  local flavour="$1" branch="$2" path body raw cikey
  path="$(forge__path "$flavour" ci "$branch")" || return 1
  body="$(forge__api "$flavour" GET "$path")" || {
    printf 'unknown\n'
    return 0
  }
  cikey="$(forge__spec "$flavour" ci-key)" || cikey=''
  raw="$(printf '%s\n' "$body" | forge_json |
    LC_ALL=C awk -F'\t' -v k="$cikey" '$1 == k { print $2; exit }')" || raw=''
  forge__ci_normalise "$raw"
  return 0
}

# The two forges name the same three outcomes differently, and one of them uses a
# word the other uses for something else. Mapped in one place so that a reader
# comparing the backends reads a table rather than two dialects.
forge__ci_normalise() {
  case "${1:-}" in
    '') printf 'none\n' ;;
    success | passed | completed | neutral | skipped) printf 'success\n' ;;
    failure | failed | error | canceled | cancelled | timed_out | action_required) printf 'failed\n' ;;
    pending | running | queued | created | waiting_for_resource | preparing | scheduled | manual | in_progress) printf 'pending\n' ;;
    *) printf 'unknown\n' ;;
  esac
  return 0
}

# ── paths ────────────────────────────────────────────────────────────────────

# One endpoint of one forge, with the repository and the argument already in it.
#
# `{repo}` and `{arg}` and never a `printf` format, which is not a matter of
# taste: `printf` reuses its format while arguments remain, so a template naming
# the repository and not the argument would print the path **twice** — and a
# template built out of a value the project configured is a format string the
# project writes. Parameter expansion has neither behaviour.
#
# `{size}` is the third, and it is substituted here rather than written into each
# table so that the `per_page` a forge is asked for and the bound `forge__listing`
# measures a page against cannot be two numbers ([76]).
forge__path() {
  local flavour="$1" which="$2" arg="${3:-}" tmpl repo enc path
  tmpl="$(forge__spec "$flavour" "path-$which")" || return 1
  repo="$(forge__repo)" || return 1
  enc="$(printf '%s' "$repo" | forge__urlenc)"
  path="${tmpl//\{repo\}/$enc}"
  path="${path//\{arg\}/$(printf '%s' "$arg" | forge__urlenc)}"
  path="${path//\{size\}/$(forge__page_size)}"
  printf '%s\n' "$path"
  return 0
}
