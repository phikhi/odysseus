#!/usr/bin/env bash
# Passe du 10/12/2026. The REAL installer on a project it already installed — the
# upgrade path (`init.sh` keeps `.claude/ralph.config.sh`, "never overwritten").
# Non-interactive, so every forced value must be spelt again on the command line,
# and those answers are in the environment of everything the installer runs —
# including its validation of the config it keeps, which reads its keys as
# `${KEY:-default}`.
#
#   R1. installed with RUN_CMD empty (the [123] sentence is said), then
#       reinstalled spelling RUN_CMD → what the installer says, and what the
#       kept config gives a run launched later without those answers
#   R2. installed with FEATURE=demo, reinstalled spelling FEATURE=autre → which
#       tracker the installer names and provisions, and which one a run reads
#   R0. without any answer → rc 3 (the forced values, for a config it keeps)
#
#   bash q2-la-reinstallation.sh [pack path]   (default: this repository)
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
pack="${1:-$(cd "$here/../../../.." && pwd)}"
work="$(mktemp -d "${TMPDIR:-/tmp}/passe-10-12.XXXXXX")"
trap 'rm -rf "$work"' EXIT

projet() {
  local t="$work/$1"
  mkdir -p "$t"
  git -c init.defaultBranch=main init -q "$t"
  git -C "$t" config user.name sonde
  git -C "$t" config user.email sonde@test.invalid
  git -C "$t" config commit.gpgsign false
  printf 'import sys\nprint("convertit", *sys.argv[1:])\n' >"$t/cli.py"
  printf '__pycache__/\n' >"$t/.gitignore"
  git -C "$t" add -A
  git -C "$t" commit -q -m "projet jetable"
  printf '%s\n' "$t"
}

# init NAME TARGET [KEY=VALUE…] — the answers of the first install, overridden by
# the KEY=VALUE given.
init() {
  local nom="$1" t="$2" rc=0
  shift 2
  env FEATURE=demo TEST_CMD="python3 -m unittest" TYPECHECK_CMD=none \
    LANG_ARTIFACT=fr LANG_CHECK=on SCHEDULER=none WORKTREE_PROVISION= \
    VISUAL_REAL_ASSETS=1 RUN_CMD="python3 -u cli.py demo" VISUAL_CMD= \
    TMPDIR="$work" "$@" \
    bash "$pack/init.sh" --yes --no-sweep --target "$t" --from "$pack" \
    >"$work/$nom.out" 2>&1 || rc=$?
  printf '== %s : rc=%s\n' "$nom" "$rc"
  grep -E 'no feature can be closed|kept the existing|provisioned|Issues and specs are|cannot be confirmed' \
    "$work/$nom.out" | cut -c1-200 | sed 's/^/   /'
}

# What a run launched later reads from the kept config: sourced with none of
# the installer's answers in its environment.
lu() {
  env -i HOME="$HOME" PATH="$PATH" bash -c '
    . "$1/.claude/ralph.config.sh"
    printf "   lu par un run : FEATURE=[%s] RUN_CMD=[%s] VISUAL_REAL_ASSETS=[%s]\n" \
      "$FEATURE" "$RUN_CMD" "$VISUAL_REAL_ASSETS"' _ "$1"
}

t="$(projet r1)"
init r1-premiere "$t" RUN_CMD=
git -C "$t" add -A >/dev/null 2>&1 && git -C "$t" commit -q -m "pack installé" >/dev/null 2>&1
init r1-reinstallation "$t"
lu "$t"

t="$(projet r2)"
init r2-premiere "$t"
git -C "$t" add -A >/dev/null 2>&1 && git -C "$t" commit -q -m "pack installé" >/dev/null 2>&1
init r2-reinstallation "$t" FEATURE=autre
lu "$t"
printf '   trackers sur disque : %s\n' "$(ls "$t/.scratch" | tr '\n' ' ')"

t="$(projet r0)"
init r0-premiere "$t"
git -C "$t" add -A >/dev/null 2>&1 && git -C "$t" commit -q -m "pack installé" >/dev/null 2>&1
rc=0
env -u FEATURE -u RUN_CMD TMPDIR="$work" bash "$pack/init.sh" --yes --no-sweep --target "$t" --from "$pack" \
  </dev/null >"$work/r0.out" 2>&1 || rc=$?
printf '== r0-reinstallation-sans-reponse : rc=%s\n' "$rc"
cut -c1-200 "$work/r0.out" | head -2 | sed 's/^/   /'
