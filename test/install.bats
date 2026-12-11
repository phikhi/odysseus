#!/usr/bin/env bats
#
# The installer: the one component of the pack that lives outside a run.
#
# Everything here drives the real `init.sh` as a process against a throwaway
# project that has *nothing* — a git repository with one commit, the way a
# developer's repository looks the minute before they install this — and asserts
# on what the project has afterwards.
#
# Two properties of this file are load-bearing rather than incidental.
#
# It runs under the harness's PATH, where `node`, `npm` and `npx` are shadowed by
# a hard failure. So every install below is an install on a machine without node,
# which is the "pure bash engine, node fallback" story checked by exercise rather
# than by reading the script.
#
# And it never installs into `$PROJECT_DIR`. The harness's project already *has*
# the pack, so an installer tested there would be tested against a project where
# every assertion is already true before it runs.

load helpers/harness
load helpers/assert

INIT_SH=""

setup() {
  harness_setup
  INIT_SH="$RALPH_PACK_ROOT/init.sh"
  install_target
}

teardown() {
  harness_teardown
}

# A project the minute before the pack arrives: a git repository, one commit, no
# `.claude`, no `.gitignore`, no `CLAUDE.md`.
install_target() {
  TARGET="$RALPH_TEST_DIR/target"
  mkdir -p "$TARGET"
  git -c init.defaultBranch=main init -q "$TARGET"
  git -C "$TARGET" config user.name "ralph test"
  git -C "$TARGET" config user.email "ralph@test.invalid"
  git -C "$TARGET" config commit.gpgsign false
  printf 'a project that existed first\n' >"$TARGET/README.md"
  git -C "$TARGET" add -A
  git -C "$TARGET" commit -q -m "fixture: the project before the pack"
}

# Off a terminal the forced confirmations have to be spelt on the command line,
# so every one of them is passed here. A test that means to leave one out calls
# `bash "$INIT_SH"` itself.
run_init() {
  run env \
    FEATURE="${I_FEATURE-demo}" \
    TEST_CMD="${I_TEST_CMD-stub-cmd tests}" \
    TYPECHECK_CMD="${I_TYPECHECK_CMD-none}" \
    LANG_ARTIFACT="${I_LANG_ARTIFACT-en}" \
    LANG_CHECK="${I_LANG_CHECK-on}" \
    SCHEDULER="${I_SCHEDULER-none}" \
    VISUAL_REAL_ASSETS="${I_VISUAL_REAL_ASSETS-1}" \
    RUN_CMD="${I_RUN_CMD-stub-cmd run}" \
    VISUAL_CMD="${I_VISUAL_CMD-stub-cmd visual}" \
    WORKTREE_PROVISION="${I_WORKTREE_PROVISION-}" \
    TMPDIR="${I_TMPDIR-$TMPDIR}" \
    bash "${I_INIT-$INIT_SH}" --yes --no-sweep \
    --target "${I_TARGET-$TARGET}" --from "${I_FROM-$RALPH_PACK_ROOT}" "$@"
}

# A pack source of its own, so that a test may break one piece of it without
# touching the repository the suite is running from.
fake_pack_source() {
  local dest="$RALPH_TEST_DIR/pack-source"
  mkdir -p "$dest/.claude" "$dest/docs"
  cp -R "$RALPH_PACK_ROOT/.claude/lib" "$dest/.claude/lib"
  cp -RL "$RALPH_PACK_ROOT/.claude/skills" "$dest/.claude/skills"
  cp "$RALPH_PACK_ROOT/.claude/loop.sh" "$RALPH_PACK_ROOT/.claude/human-loop.sh" \
    "$RALPH_PACK_ROOT/.claude/settings.json" \
    "$RALPH_PACK_ROOT/.claude/ralph.config.sh.example" "$dest/.claude/"
  cp "$RALPH_PACK_ROOT/skills-lock.json" "$dest/skills-lock.json"
  cp "$RALPH_PACK_ROOT/package.json" "$dest/package.json"
  cp -R "$RALPH_PACK_ROOT/docs/agents" "$dest/docs/agents"
  printf '%s\n' "$dest"
}

# ── the whole thing, against the world as it is ──────────────────────────────

@test "a repository that had nothing runs the loop once the installer has been through it" {
  run_init
  assert_success

  # Not "the installer exited 0", which two bugs of this repository have already
  # lived behind: the pack it deposited is started, as a process, and answers
  # the one thing a freshly installed project can answer — an empty frontier.
  run env TMPDIR="$TMPDIR" bash "$TARGET/.claude/loop.sh"
  assert_failure 5
  assert_output_contains "run start (feature=demo backend=local"
  assert_output_contains "nothing to grind"
}

@test "the installer reports that every refusal loop.sh checks passes" {
  run_init
  assert_success
  assert_output_contains "every refusal \`loop.sh\` checks at startup passes on this project"
}

@test "a config the loop would refuse is reported at install time, not at three in the morning" {
  I_SCHEDULER="whenever" run_init
  # The pack is installed either way — the refusal is about the config, and the
  # human is here to read it. What must not happen is silence.
  assert_success
  assert_output_contains 'SCHEDULER is "whenever"'
  assert_output_contains "what \`loop.sh\` would exit 2 on"
}

# The sentence the terminal value gate renders for the configuration deposited in
# the target, asked of that pack's own public definition and never retyped here: a
# copy of it in this file is the second definition [123] exists to remove.
deposited_unclosable() {
  run env RALPH_CONFIG="$TARGET/.claude/ralph.config.sh" bash -c '
    set -euo pipefail
    RALPH_DIR="$1"
    export RALPH_DIR
    . "$RALPH_CONFIG"
    for lib in "$RALPH_DIR"/lib/*.sh; do
      . "$lib"
    done
    playthrough_closable && exit 1
    printf "%s" "$PLAYTHROUGH_UNCLOSABLE"
  ' _ "$TARGET/.claude"
}

@test "a configuration on which no feature can close is said at install time, and installed all the same" {
  # [123]. Measured on a real run: the installer said every refusal passed, and the
  # night delivered every ticket green and exited 4 on a value gate it could never
  # have satisfied. Not a refusal — installing first and wiring the commands later
  # is allowed — but a fact known at install time, said while a human is there.
  I_RUN_CMD= run_init
  assert_success
  installed="$output"

  deposited_unclosable
  assert_success
  sentence="$output"
  [ -n "$sentence" ] || fail "the deposited pack refused this configuration with no sentence"

  output="$installed"
  assert_output_contains "$sentence"
  assert_output_contains "every refusal \`loop.sh\` checks at startup passes on this project"
  assert_file_exists "$TARGET/.claude/loop.sh"
}

@test "RUN_CMD without VISUAL_CMD is a configuration that closes, and the installer says nothing of it" {
  # The configuration of the real run that found [123]: a command-line tool with a
  # way to play its feature and nothing to render. Empty is an answer for
  # `VISUAL_CMD`, and it is not one a human has to be warned about.
  I_VISUAL_CMD= run_init
  assert_success
  refute_output_contains "no feature can be closed"
  assert_output_contains "every refusal \`loop.sh\` checks at startup passes on this project"
  assert_file_exists "$TARGET/.claude/loop.sh"
}

@test "the set of refusals is derived from loop.sh and not retyped" {
  # Both sides derive; only the derivations are compared. A copy of the list in
  # this file would be [28]'s defect one directory further out — and the list has
  # grown by four entries since it was first written.
  run bash "$INIT_SH" --from "$RALPH_PACK_ROOT" --print-refusals
  assert_success
  local derived="$output"

  local expected
  expected="$(grep -oE '^ *[a-z_]+_preflight \|\|' "$RALPH_PACK_ROOT/.claude/loop.sh" |
    sed 's/^ *//; s/ *||$//' | grep -v '^loop_preflight$' | LC_ALL=C sort -u)"

  [ -n "$expected" ] || fail "no refusal found in loop.sh at all"
  assert_equal "$derived" "$expected"
}

# ── idempotence, and the two files a project owns ────────────────────────────

@test "installing twice leaves one block, one config and one set of markers" {
  run_init
  assert_success
  printf '\n# a line a human added\n' >>"$TARGET/.claude/ralph.config.sh"

  run_init
  assert_success

  assert_equal "$(grep -c 'ralph pack ── managed by init.sh' "$TARGET/.gitignore")" "1"
  assert_equal "$(grep -c 'end ralph pack' "$TARGET/.gitignore")" "1"
  assert_equal "$(grep -c 'ralph pack: start' "$TARGET/CLAUDE.md")" "1"
  assert_file_contains "$TARGET/.claude/ralph.config.sh" "a line a human added"
  assert_output_contains "kept the existing .claude/ralph.config.sh"
  # The same answers as the config they were written into: nothing to say about a
  # difference, and a complete config lacks no key ([127]).
  refute_output_contains "was given; the kept"
  refute_output_contains "is not set by .claude/ralph.config.sh"
}

@test "an existing CLAUDE.md is merged and never overwritten" {
  printf '# Acme\n\nOur own rule: never touch vendor/.\n' >"$TARGET/CLAUDE.md"
  run_init
  assert_success
  assert_output_contains "merged a block into the existing CLAUDE.md"

  assert_file_contains "$TARGET/CLAUDE.md" "Our own rule: never touch vendor/."
  assert_file_contains "$TARGET/CLAUDE.md" "The loop marks tickets, never the session"
}

@test "an existing .gitignore keeps its own rules" {
  printf 'dist/\n.env\n' >"$TARGET/.gitignore"
  run_init
  assert_success
  assert_file_contains "$TARGET/.gitignore" "dist/"
  assert_file_contains "$TARGET/.gitignore" ".scratch/*/run.log"
}

@test "a CLAUDE.md that does not exist is created" {
  refute_file_exists "$TARGET/CLAUDE.md"
  run_init
  assert_success
  assert_output_contains "created CLAUDE.md"
  assert_file_contains "$TARGET/CLAUDE.md" "The tracker"
}

# ── what the block says, asked of the pack ───────────────────────────────────
#
# The block is the one thing a delivery session of the installed project ever
# reads about what no write-surface can cover: `loop_session_prompt` names not a
# single sealed path. So what is checked here is not that the prose is pretty but
# that it is *derived* — the sentence the operator was shown and the sentence the
# project keeps are the same one, and the list of paths is the pack's answer and
# not a copy of it made on the day the block was written ([86]).

# The list the block deposits, one path per line. Read out of the backticks and
# not split on the commas: a path is allowed to carry a comma, and this file is
# the place that has to know it.
claude_sealed_paths() {
  sed -n 's/^Sealed paths: //p' "$TARGET/CLAUDE.md" |
    grep -o '`[^`]*`' | tr -d '`' | LC_ALL=C sort -u
}

# The tracker paragraph of the deposited block: the first non-empty line under
# its heading, which is one line by construction. Read out of the file rather
# than spelt here — a copy of the sentence in this file would be the third
# rewriting of the fact the ticket exists to stop rewriting.
claude_tracker_paragraph() {
  awk '/^## The tracker$/ { grab = 1; next } grab && NF { print; exit }' \
    "$TARGET/CLAUDE.md"
}

@test "the sealed paths the block names are the ones the pack seals, and no others" {
  run_init
  assert_success

  local named sealed
  named="$(claude_sealed_paths)"
  pack_run gate_sealed_paths
  assert_success
  sealed="$(printf '%s\n' "$output" | LC_ALL=C sort -u)"
  [ -n "$sealed" ] || fail "the pack sealed nothing, so this comparison proves nothing"

  # One equality for both directions, and both have been wrong here: the block
  # named five of the twelve paths as they are spelt, three by a basename the
  # pack does not seal, and left four out — among them the lesson index and its
  # records, sealed precisely because they are read into the prompt of every
  # session after this one.
  assert_equal "$named" "$sealed"
}

@test "a path added to the seal reaches the block with nobody editing init.sh" {
  # A copy of the pack with a thirteenth path in the list, because the property
  # is the derivation and not today's twelve: a hand-written list that happens to
  # be right is green on the test above and red here.
  local src
  src="$(fake_pack_source)"
  perl -0pi -e 's{\n  gate__sealed_config\n}{\n  printf "%s\\n" "a-path-only-this-copy-seals"\n  gate__sealed_config\n}' \
    "$src/.claude/lib/gate.sh"
  grep -q 'a-path-only-this-copy-seals' "$src/.claude/lib/gate.sh" ||
    fail "the probe planted nothing: the list this test widens has moved"

  I_FROM="$src" run_init
  assert_success
  assert_file_contains "$TARGET/CLAUDE.md" "a-path-only-this-copy-seals"
}

@test "a project whose tracker is a forge is not told its tickets are markdown files" {
  # TRACKER_REPO and TRACKER_TOKEN_CMD with the backend, or what is measured is
  # a report about a configuration nobody finished rather than the block.
  run env \
    FEATURE=demo TEST_CMD="stub-cmd tests" TYPECHECK_CMD=none LANG_ARTIFACT=en \
    LANG_CHECK=on SCHEDULER=none VISUAL_REAL_ASSETS=1 RUN_CMD="stub-cmd run" \
    VISUAL_CMD="stub-cmd visual" WORKTREE_PROVISION= TRACKER_BACKEND=github \
    TRACKER_REPO=acme/demo TRACKER_TOKEN_CMD="printf token" \
    bash "$INIT_SH" --yes --no-sweep --target "$TARGET" --from "$RALPH_PACK_ROOT"
  assert_success
  local report="$output"

  assert_file_contains "$TARGET/CLAUDE.md" "Tickets are issues on the github repository"
  refute_file_contains "$TARGET/CLAUDE.md" "one file per ticket in"

  # The directory that goes with the sentence, in both directions. The feature's
  # own is the run's bookkeeping and `loop_preflight` refuses to start without
  # it; `issues/` is the local backend's storage and an empty one on a
  # forge-backed project is a phantom tracker with nobody to notice.
  [ -d "$TARGET/.scratch/demo" ] ||
    fail "the feature directory a run refuses to start without was not provisioned"
  [ ! -d "$TARGET/.scratch/demo/issues" ] ||
    fail "an issues/ directory was provisioned for a backend that will never read it"

  printf '%s\n' "$report" | grep -qF "  · $(claude_tracker_paragraph)" ||
    fail "the report printed something other than the sentence the block deposits"
}

@test "what the block says about the tracker is the sentence the operator was shown" {
  run_init
  assert_success
  local report paragraph
  report="$output"
  paragraph="$(claude_tracker_paragraph)"

  [ -n "$paragraph" ] || fail "the block deposited no tracker paragraph at all"
  # Byte for byte, and with no copy of the sentence in this file: two wordings of
  # one fact drift, and the one nobody rereads is the one that lies.
  printf '%s\n' "$report" | grep -qF "  · $paragraph" ||
    fail "the report never printed the sentence the block deposits"
}

# ── what the ignore block decides ────────────────────────────────────────────

@test "the ignore block covers exactly the bookkeeping, and not the artefacts a project keeps" {
  run_init
  assert_success

  # Asked of git rather than read off the block: what matters is what the rule
  # *does* to a path the pack will really write, and a pattern that reads right
  # and matches nothing is the shape of half the defects in this repository.
  local hidden
  for hidden in \
    ".scratch/demo/run.log" \
    ".scratch/demo/.run.lock/pid" \
    ".scratch/demo/successor.log" \
    ".scratch/demo/.forge-claims" \
    ".scratch/demo/.forge.guard/pid" \
    "receipts/demo/01-alpha.md"; do
    git -C "$TARGET" check-ignore -q "$hidden" ||
      fail "the installed .gitignore does not cover $hidden"
  done

  # And the other half, which is the decision and not the mechanism: the lesson
  # index and its records are sealed, so committing them is what puts them under
  # guard ([14]); a playthrough is the proof a feature closed.
  local kept
  for kept in \
    "docs/playthroughs/demo.md" \
    "docs/adr/0001-a-decision.md" \
    "LEARNINGS.md" \
    "learning-records/2026-09-14.md"; do
    if git -C "$TARGET" check-ignore -q "$kept"; then
      fail "the installed .gitignore hides $kept, which this project has to be able to commit"
    fi
  done
}

@test "the tracker and the durable directories have a place before the first run" {
  run_init
  assert_success
  local dir
  for dir in ".scratch/demo/issues" "docs/adr" "docs/playthroughs" "receipts"; do
    [ -d "$TARGET/$dir" ] || fail "$dir was not provisioned"
  done
}

# ── the one file whose name belongs to Claude Code ───────────────────────────

@test "a project with no settings.json gets the headless posture" {
  run_init
  assert_success
  assert_file_contains "$TARGET/.claude/settings.json" '"autoCompactEnabled": false'
  assert_file_contains "$TARGET/.claude/settings.json" "DISABLE_AUTO_COMPACT"
}

@test "a project's own settings.json is kept whole, and the posture it lacks is named" {
  # The file every other piece of the deposit is not: the name is Claude Code's,
  # so what is in it is the project's permissions, hooks and MCP servers — and a
  # deposit that replaced it would take all of that away to add two keys.
  mkdir -p "$TARGET/.claude"
  printf '%s\n' '{ "permissions": { "allow": ["Bash(make release)"] } }' \
    >"$TARGET/.claude/settings.json"

  run_init
  assert_success
  assert_file_contains "$TARGET/.claude/settings.json" "Bash(make release)"
  refute_file_contains "$TARGET/.claude/settings.json" "autoCompactEnabled"

  # Kept is not enough: a session that auto-compacts mid-ticket loses the ticket,
  # so the posture it does not have has to be said rather than assumed.
  assert_output_contains "autoCompactEnabled"
  assert_output_contains "DISABLE_AUTO_COMPACT"
}

@test "a project's settings.json that already has the posture is kept without a lecture" {
  mkdir -p "$TARGET/.claude"
  printf '%s\n' '{ "autoCompactEnabled": false, "env": { "DISABLE_AUTO_COMPACT": "1" }, "permissions": { "allow": ["Bash(make release)"] } }' \
    >"$TARGET/.claude/settings.json"

  run_init
  assert_success
  assert_file_contains "$TARGET/.claude/settings.json" "Bash(make release)"
  assert_output_contains "already carries the headless posture"
}

# ── a path with a space in it ────────────────────────────────────────────────

@test "a project whose path holds a space is installed like any other" {
  # [33]'s rule, applied to the installer's own bookkeeping: a list of paths
  # carried as one whitespace-joined line is not a list of paths. A project
  # directory may hold a space, and this is the shape that found the defect.
  local spaced="$RALPH_TEST_DIR/a project/with a name"
  mkdir -p "$spaced"
  git -c init.defaultBranch=main init -q "$spaced"
  git -C "$spaced" config user.name "ralph test"
  git -C "$spaced" config user.email "ralph@test.invalid"
  git -C "$spaced" config commit.gpgsign false
  printf 'a project that existed first\n' >"$spaced/README.md"
  git -C "$spaced" add -A
  git -C "$spaced" commit -q -m "fixture: the project before the pack"

  I_TARGET="$spaced" run_init
  assert_success
  assert_file_exists "$spaced/.claude/loop.sh"
  assert_file_exists "$spaced/.claude/skills/to-tickets/SKILL.md"
  assert_file_contains "$spaced/.gitignore" ".scratch/*/run.log"
  [ -d "$spaced/.scratch/demo/issues" ] || fail "the tracker was not provisioned"

  run env TMPDIR="$TMPDIR" bash "$spaced/.claude/loop.sh"
  assert_failure 5
  assert_output_contains "nothing to grind"
}

# ── the substrate ────────────────────────────────────────────────────────────

@test "the substrate lands as files, never as links into a directory the project has not got" {
  run_init
  assert_success

  # The measured defect of [07]: `cp -R .claude` deposited twenty-two links into
  # `.agents/`, which does not exist at the host, and every one of them arrived
  # dangling.
  local links
  links="$(find "$TARGET/.claude" -type l | wc -l | tr -d ' ')"
  assert_equal "$links" "0"

  assert_file_exists "$TARGET/.claude/skills/to-tickets/SKILL.md"
  assert_file_exists "$TARGET/.claude/skills/implement/SKILL.md"
  # Pinned: the lock the copy was taken at travels with the copy.
  assert_file_exists "$TARGET/.claude/skills-lock.json"
  assert_file_contains "$TARGET/.claude/skills-lock.json" "computedHash"
}

@test "a substrate link that resolves to nothing is refused rather than deposited" {
  local src
  src="$(fake_pack_source)"
  rm -rf "$src/.claude/skills/tdd"
  ln -s "../../.agents/skills/tdd" "$src/.claude/skills/tdd"

  I_FROM="$src" run_init
  assert_failure 2
  assert_output_contains "links that resolve to nothing"
  assert_output_contains "tdd"
  refute_file_exists "$TARGET/.claude/loop.sh"
}

@test "what was deposited is pinned to a version and to the checkout it came from" {
  run_init
  assert_success
  assert_file_exists "$TARGET/.claude/pack.version"
  assert_file_contains "$TARGET/.claude/pack.version" \
    "$(sed -n 's/^ *"version" *: *"\([^"]*\)".*/\1/p' "$RALPH_PACK_ROOT/package.json" | head -1)"
  assert_file_contains "$TARGET/.claude/pack.version" \
    "$(git -C "$RALPH_PACK_ROOT" rev-parse HEAD)"
}

@test "a pack source missing a piece is named as missing, not as a copy that failed" {
  local src
  src="$(fake_pack_source)"
  rm -f "$src/.claude/human-loop.sh"

  I_FROM="$src" run_init
  assert_failure 2
  assert_output_contains "is missing .claude/human-loop.sh"
}

@test "a bootstrap payload missing a piece is caught by what landed" {
  # The one branch where nothing is copied at all: source and destination are the
  # same tree, so a check on the copy has nothing to look at and the only honest
  # question is whether the project has the piece.
  run_init
  assert_success

  local boot="$RALPH_TEST_DIR/half-bootstrapped"
  cp -R "$TARGET" "$boot"
  cp "$INIT_SH" "$boot/init.sh"
  rm -f "$boot/.claude/skills-lock.json" "$boot/.claude/ralph.config.sh"

  run env \
    FEATURE=demo TEST_CMD="stub-cmd tests" TYPECHECK_CMD=none LANG_ARTIFACT=en \
    LANG_CHECK=on SCHEDULER=none VISUAL_REAL_ASSETS=1 RUN_CMD="stub-cmd run" \
    VISUAL_CMD="stub-cmd visual" WORKTREE_PROVISION= \
    bash "$boot/init.sh" --yes --no-sweep --target "$boot"
  assert_failure 2
  assert_output_contains "is not in the project after the deposit"
}

# ── the config ───────────────────────────────────────────────────────────────

@test "the config carries the answers and an exported value still wins over the file" {
  run_init
  assert_success

  # The example's whole contract: `KEY="${KEY:-default}"`, so a run is scriptable
  # from its environment — a CI, a test, the one-shot successor of [09]. A flat
  # assignment would read the same in the file and take that away.
  run env -i "$(command -v bash)" -c '. "$1"; printf "%s|%s\n" "$FEATURE" "$TEST_CMD"' \
    _ "$TARGET/.claude/ralph.config.sh"
  assert_success
  assert_output_contains "demo|stub-cmd tests"

  run env -i FEATURE=elsewhere "$(command -v bash)" -c '. "$1"; printf "%s\n" "$FEATURE"' \
    _ "$TARGET/.claude/ralph.config.sh"
  assert_success
  assert_output_contains "elsewhere"
}

@test "an answer carrying a quote and a brace arrives in the config as it was typed" {
  I_TEST_CMD="awk '{print}' && it's fine" run_init
  assert_success

  run env -i "$(command -v bash)" -c '. "$1"; printf "%s\n" "$TEST_CMD"' \
    _ "$TARGET/.claude/ralph.config.sh"
  assert_success
  assert_equal "$output" "awk '{print}' && it's fine"
}

@test "the config written for a project declares the same keys as the example, both ways" {
  run_init
  assert_success

  # The third copy of the configuration surface. `test/smoke.bats` holds the
  # example against its own list in both directions; this holds what a project
  # actually installs against the example, in both directions too — a key the
  # installer dropped on the way is a key that falls back to a default nobody
  # chose, and a key it invented is a key nobody reads inside a file that reads
  # like a contract.
  local written declared
  written="$(sed -n 's/^\([A-Z_][A-Z0-9_]*\)=.*/\1/p' \
    "$TARGET/.claude/ralph.config.sh" | LC_ALL=C sort -u)"
  declared="$(sed -n 's/^\([A-Z_][A-Z0-9_]*\)=.*/\1/p' \
    "$TARGET/.claude/ralph.config.sh.example" | LC_ALL=C sort -u)"
  assert_equal "$written" "$declared"
}

# ── the forced confirmations ─────────────────────────────────────────────────

@test "a forced confirmation that was not given stops the install before it writes anything" {
  run env FEATURE=demo TEST_CMD="stub-cmd tests" \
    bash "$INIT_SH" --yes --no-sweep --target "$TARGET" --from "$RALPH_PACK_ROOT"
  assert_failure 3
  assert_output_contains "TYPECHECK_CMD"
  assert_output_contains "LANG_CHECK"
  assert_output_contains "VISUAL_REAL_ASSETS"
  assert_output_contains "WORKTREE_PROVISION"
  refute_file_exists "$TARGET/.claude/loop.sh"
  refute_file_exists "$TARGET/CLAUDE.md"
}

@test "a TEST_CMD that is a no-op is refused, and the refusal says what it does not catch" {
  I_TEST_CMD="true" run_init
  assert_failure 3
  assert_output_contains "which is a no-op"
  assert_output_contains "catches the spelling and not the property"
  refute_file_exists "$TARGET/.claude/loop.sh"
}

@test "a RUN_CMD that is a no-op is refused the same way, and says what it does not catch" {
  # [123]: the value gate's commands are the workaround a project reaches for when
  # it wants a feature closed and has nothing to show — the green that proves
  # nothing, one gate further up.
  I_RUN_CMD="true" run_init
  assert_failure 3
  assert_output_contains 'RUN_CMD is "true"'
  assert_output_contains "catches the spelling and not the property"
  refute_file_exists "$TARGET/.claude/loop.sh"
}

@test "a VISUAL_CMD that is a no-op is refused too, where an empty one is an answer" {
  I_VISUAL_CMD=":" run_init
  assert_failure 3
  assert_output_contains 'VISUAL_CMD is ":"'
  assert_output_contains "catches the spelling and not the property"
  refute_file_exists "$TARGET/.claude/loop.sh"
}

@test "a GUARDED_PATHS written wide is refused: it would commit the whole ignored zone" {
  run env \
    FEATURE=demo TEST_CMD="stub-cmd tests" TYPECHECK_CMD=none LANG_ARTIFACT=en \
    LANG_CHECK=on SCHEDULER=none VISUAL_REAL_ASSETS=1 RUN_CMD="stub-cmd run" \
    VISUAL_CMD="stub-cmd visual" WORKTREE_PROVISION= GUARDED_PATHS=. \
    bash "$INIT_SH" --yes --no-sweep --target "$TARGET" --from "$RALPH_PACK_ROOT"
  assert_failure 3
  assert_output_contains "GUARDED_PATHS"
  assert_output_contains "would enter this project's history"
}

@test "a remote backend is not presented as an equivalent option with another name" {
  run env \
    FEATURE=demo TEST_CMD="stub-cmd tests" TYPECHECK_CMD=none LANG_ARTIFACT=en \
    LANG_CHECK=on SCHEDULER=none VISUAL_REAL_ASSETS=1 RUN_CMD="stub-cmd run" \
    VISUAL_CMD="stub-cmd visual" WORKTREE_PROVISION= TRACKER_BACKEND=github \
    bash "$INIT_SH" --yes --no-sweep --target "$TARGET" --from "$RALPH_PACK_ROOT"
  assert_success
  assert_output_contains "nothing in this pack attests its provenance"
  assert_output_contains "ci-unreachable"
}

# ── a reinstall reads the config it keeps ([127]) ────────────────────────────
#
# Run on a project that already has `.claude/ralph.config.sh`, the installer keeps
# the file and writes none of the answers it is given — that is the upgrade path.
# What it says and what it provisions therefore has to come from the kept file, read
# the way a run reads it: sourced alone, with no answer in the environment. Measured
# before [127]: a reinstall that was given `FEATURE=autre` provisioned
# `.scratch/autre/` and rewrote the block of `CLAUDE.md` with it while the config
# kept `demo`; one given a `RUN_CMD` said every refusal passed on a config whose
# `RUN_CMD` was empty; one that swept deleted a receipt the config said to keep.
# Every test below but the sweep without a config was red on that code.

# The first install, committed, so that what a reinstall changes is a diff.
installed_and_committed() {
  run_init
  assert_success
  git -C "$TARGET" add -A
  git -C "$TARGET" commit -q -m "fixture: the pack installed"
}

# A key of the kept config edited by hand **in the form the installer wrote it**,
# `KEY=${KEY:-'…'}`. A bare `KEY=''` is not covered by the environment at all, so a
# test written on one would say nothing about the answers — the first version of the
# probe that found [127] made that mistake and measured the right answer.
kept_config_set() {
  local key="$1" value="$2" cfg="$TARGET/.claude/ralph.config.sh"
  awk -v k="$key=" -v line="$key=\${$key:-'$value'}" \
    'index($0, k) == 1 { print line; next } { print }' "$cfg" >"$cfg.edit" &&
    mv "$cfg.edit" "$cfg"
  grep -qxF "$key=\${$key:-'$value'}" "$cfg" ||
    fail "the kept config was not edited: $(grep "^$key=" "$cfg")"
}

# A receipt of the feature, `days` old.
aged_receipt() {
  local name="$1" days="$2" when
  when="$(date -v-"$days"d +%Y%m%d%H%M 2>/dev/null ||
    date -d "$days days ago" +%Y%m%d%H%M)"
  mkdir -p "$TARGET/receipts/demo"
  printf 'receipt\n' >"$TARGET/receipts/demo/$name.md"
  touch -t "$when" "$TARGET/receipts/demo/$name.md"
}

@test "a reinstall off a terminal needs no answer, and shows the ten values the kept config holds" {
  installed_and_committed

  # Not one key of the configuration on the command line: they would be written
  # nowhere, so demanding them was demanding values to throw away.
  run env TMPDIR="$TMPDIR" \
    bash "$INIT_SH" --yes --no-sweep --target "$TARGET" --from "$RALPH_PACK_ROOT"
  assert_success
  refute_output_contains "cannot be confirmed by a human"
  assert_output_contains "kept the existing .claude/ralph.config.sh"
  assert_output_contains "deposited"
  assert_output_contains "FEATURE=[demo]"
  assert_output_contains "TEST_CMD=[stub-cmd tests]"
  assert_output_contains "TYPECHECK_CMD=[none]"
  assert_output_contains "LANG_ARTIFACT=[en]"
  assert_output_contains "LANG_CHECK=[on]"
  assert_output_contains "SCHEDULER=[none]"
  assert_output_contains "VISUAL_REAL_ASSETS=[1]"
  assert_output_contains "RUN_CMD=[stub-cmd run]"
  assert_output_contains "VISUAL_CMD=[stub-cmd visual]"
  assert_output_contains "WORKTREE_PROVISION=[]"
}

@test "a multi-line value of the kept config is compared whole with the one given" {
  # `WORKTREE_PROVISION` is one path per line by contract. Each record of the
  # environment and of the kept config holds one line, so a value that held two was
  # compared by its first and reported as an answer that differs.
  run_init
  assert_success
  local cfg="$TARGET/.claude/ralph.config.sh" q="'"
  awk -v first="WORKTREE_PROVISION=\${WORKTREE_PROVISION-$q.env" -v second="node_modules$q}" \
    'index($0, "WORKTREE_PROVISION=") == 1 { print first; print second; next } { print }' \
    "$cfg" >"$cfg.edit" && mv "$cfg.edit" "$cfg"
  run env -i "$(command -v bash)" -c '. "$1"; printf "%s|" "$WORKTREE_PROVISION"' _ "$cfg"
  assert_equal "$output" ".env
node_modules|"

  I_WORKTREE_PROVISION=$'.env\nnode_modules' run_init
  assert_success
  refute_output_contains "was given; the kept"
  assert_output_contains 'WORKTREE_PROVISION=[.env\nnode_modules]'

  I_WORKTREE_PROVISION=.env run_init
  assert_success
  assert_output_contains 'WORKTREE_PROVISION=".env" was given'
}

@test "a reinstall at a terminal asks no question" {
  script -q /dev/null true </dev/null >/dev/null 2>&1 ||
    skip "no BSD script(1) here to hand the installer a terminal"
  installed_and_committed

  # The precondition, checked rather than assumed: off a terminal a reinstall asks
  # nothing either, so a `script` that handed over no terminal would leave this
  # test green for the wrong reason.
  run script -q /dev/null bash -c '[ -t 0 ] && [ -t 1 ] && printf "a terminal\n"' </dev/null
  assert_output_contains "a terminal"

  # Bounded twice, because the installer this test exists to catch is one that asks,
  # and one that asks waits. `script` hands the terminal a single end-of-file when its
  # own input runs out, so with nothing else a second question waits for ever —
  # measured: three hours, on the code before [127], inside the very `run` below. So
  # the terminal is given more empty answers than there are questions, which ends a
  # questioning installer on "FEATURE was left empty", and a deadline stands behind
  # that for whatever a later question would do instead.
  run bash -c 'i=0; while [ "$i" -lt 40 ]; do printf "\n"; i=$((i + 1)); done |
    env TMPDIR="$1" perl -e "alarm shift; exec @ARGV" 120 \
      script -q /dev/null bash "$2" --no-sweep --target "$3" --from "$4"' \
    _ "$TMPDIR" "$INIT_SH" "$TARGET" "$RALPH_PACK_ROOT"
  assert_success
  output="$(printf '%s' "$output" | tr -d '\r')"
  assert_output_contains "kept the existing .claude/ralph.config.sh"
  refute_output_contains "  FEATURE ["
}

@test "a reinstall given another FEATURE keeps the tracker, the block and the note on the kept one" {
  installed_and_committed

  I_FEATURE=autre run_init
  assert_success
  [ ! -e "$TARGET/.scratch/autre" ] ||
    fail "the reinstall provisioned a tracker for a FEATURE no run reads"
  git -C "$TARGET" diff --quiet -- CLAUDE.md ||
    fail "the reinstall rewrote the block every session reads:
$(git -C "$TARGET" diff -- CLAUDE.md)"
  assert_output_contains 'under `.scratch/demo/`'
  assert_output_contains 'FEATURE="autre" was given; the kept .claude/ralph.config.sh says "demo"'
}

@test "a reinstall judges the kept RUN_CMD and not the one typed on the command line" {
  I_RUN_CMD= installed_and_committed

  run_init
  assert_success
  installed="$output"

  deposited_unclosable
  assert_success
  sentence="$output"
  [ -n "$sentence" ] || fail "the deposited pack refused this configuration with no sentence"

  output="$installed"
  assert_output_contains "$sentence"
}

@test "a reinstall judges the kept TYPECHECK_CMD and not the one typed on the command line" {
  run_init
  assert_success
  kept_config_set TYPECHECK_CMD ''

  run_init
  assert_success
  assert_output_contains "TYPECHECK_CMD is empty — set it"
  assert_output_contains "the refusals above are what"
  refute_output_contains "every refusal \`loop.sh\` checks at startup passes"
}

@test "a reinstall says USAGE_TOKEN_CMD is empty only when the kept config leaves it empty" {
  USAGE_TOKEN_CMD="printf token" run_init
  assert_success

  run_init
  assert_success
  refute_output_contains "USAGE_TOKEN_CMD is empty"

  kept_config_set USAGE_TOKEN_CMD ''
  run_init
  assert_success
  assert_output_contains "USAGE_TOKEN_CMD is empty"
}

@test "a reinstall that sweeps prunes receipts on the retention the kept config says" {
  RECEIPTS_RETENTION_DAYS=365 run_init
  assert_success
  aged_receipt 01-sixty-days 60
  aged_receipt 02-four-hundred-days 400
  sweep_tmp >/dev/null

  # Every answer given, so that what goes red before [127] is the receipt and not a
  # missing answer.
  run env \
    FEATURE=demo TEST_CMD="stub-cmd tests" TYPECHECK_CMD=none LANG_ARTIFACT=en \
    LANG_CHECK=on SCHEDULER=none VISUAL_REAL_ASSETS=1 RUN_CMD="stub-cmd run" \
    VISUAL_CMD="stub-cmd visual" WORKTREE_PROVISION= TMPDIR="$SWEEP_TMP" \
    bash "$INIT_SH" --yes --target "$TARGET" --from "$RALPH_PACK_ROOT"
  assert_success
  # Both, or a sweep that stopped pruning anything would pass.
  assert_file_exists "$TARGET/receipts/demo/01-sixty-days.md"
  refute_file_exists "$TARGET/receipts/demo/02-four-hundred-days.md"
  assert_output_contains "RECEIPTS_RETENTION_DAYS=365"
}

@test "init.sh sweep prunes receipts on the retention the kept config says" {
  RECEIPTS_RETENTION_DAYS=365 run_init
  assert_success
  aged_receipt 01-sixty-days 60
  aged_receipt 02-four-hundred-days 400
  sweep_tmp >/dev/null

  run_sweep
  assert_success
  assert_file_exists "$TARGET/receipts/demo/01-sixty-days.md"
  refute_file_exists "$TARGET/receipts/demo/02-four-hundred-days.md"
  assert_output_contains "RECEIPTS_RETENTION_DAYS=365"
}

@test "init.sh sweep on a project with no config prunes on the shipped retention, and says it" {
  run_init
  assert_success
  rm "$TARGET/.claude/ralph.config.sh"
  aged_receipt 01-ten-days 10
  aged_receipt 02-sixty-days 60
  sweep_tmp >/dev/null

  run_sweep
  assert_success
  assert_file_exists "$TARGET/receipts/demo/01-ten-days.md"
  refute_file_exists "$TARGET/receipts/demo/02-sixty-days.md"
  assert_output_contains "RECEIPTS_RETENTION_DAYS=30"
}

@test "a no-op the kept config spells is said at a reinstall whatever was typed, and the install goes on" {
  run_init
  assert_success
  kept_config_set TEST_CMD true

  run_init
  assert_success
  assert_output_contains 'TEST_CMD is "true", which is a no-op'
}

@test "a key the kept config does not set is named with the line to copy, and nothing is written for it" {
  run_init
  assert_success
  local cfg="$TARGET/.claude/ralph.config.sh" line
  line="$(grep '^RECEIPT_MAX_LINES=' "$TARGET/.claude/ralph.config.sh.example")"
  [ -n "$line" ] || fail "the example no longer declares RECEIPT_MAX_LINES, so this test proves nothing"
  grep -v '^RECEIPT_MAX_LINES=' "$cfg" >"$cfg.edit" && mv "$cfg.edit" "$cfg"

  run_init
  assert_success
  assert_output_contains "RECEIPT_MAX_LINES is not set by .claude/ralph.config.sh"
  assert_output_contains "$line"
  run grep -c '^RECEIPT_MAX_LINES=' "$cfg"
  assert_equal "$output" "0"
}

@test "a kept config that does not source stops the reinstall before it writes anything" {
  run_init
  assert_success
  printf 'if then\n' >>"$TARGET/.claude/ralph.config.sh"
  rm "$TARGET/CLAUDE.md"

  run_init
  assert_failure 2
  assert_output_contains "the kept .claude/ralph.config.sh does not source"
  refute_file_exists "$TARGET/CLAUDE.md"
}

# ── what a tree has to be before any of this ─────────────────────────────────

@test "a target that is not a git repository is told so, and not told a run holds it" {
  mkdir -p "$RALPH_TEST_DIR/bare"
  I_TARGET="$RALPH_TEST_DIR/bare" run_init
  assert_failure 2
  assert_output_contains "is not a git repository"
  # The diagnosis the ordering exists for: the tree lock lives in the git
  # directory, so a lock taken first fails for want of one and blames a run that
  # has never existed here.
  refute_output_contains "a run holds this working tree"
}

@test "a repository with no commit is refused, because a worktree cannot be made out of nothing" {
  mkdir -p "$RALPH_TEST_DIR/fresh"
  git -c init.defaultBranch=main init -q "$RALPH_TEST_DIR/fresh"
  I_TARGET="$RALPH_TEST_DIR/fresh" run_init
  assert_failure 2
  assert_output_contains "has no commit yet"
}

@test "an install refuses while a run holds this working tree, and writes nothing" {
  # A live owner: this very test process, which the guard's `kill -0` can see.
  mkdir -p "$TARGET/.git/ralph.tree.lock"
  printf '%s\n' "$$" >"$TARGET/.git/ralph.tree.lock/pid"

  run_init
  assert_failure 1
  assert_output_contains "a run holds this working tree"
  refute_file_exists "$TARGET/.claude/loop.sh"
  refute_file_exists "$TARGET/.gitignore"
}

@test "the pack's own repository is refused as a destination" {
  run bash "$INIT_SH" --yes --no-sweep \
    --target "$RALPH_PACK_ROOT" --from "$RALPH_PACK_ROOT"
  assert_failure 2
  assert_output_contains "the pack's own repository"
  # The footgun this guard exists for, checked rather than described.
  assert_file_exists "$RALPH_PACK_ROOT/init.sh"
}

# ── the bootstrap copy ───────────────────────────────────────────────────────

@test "the bootstrap copy removes itself, and a copy run from the pack does not" {
  # Flow one: run from a checkout, installing elsewhere. Nothing is deleted —
  # removing the source's own init.sh would be a bootstrap that breaks the next.
  #
  # Through a *copy* of the pack and not through this repository, so that the
  # mutation which removes the guard deletes a throwaway and not the file the
  # suite is testing. A restore would put the bytes back and not the exec bit.
  local src
  src="$(fake_pack_source)"
  cp "$INIT_SH" "$src/init.sh"
  I_FROM="$src" I_INIT="$src/init.sh" run_init
  assert_success
  assert_file_exists "$src/init.sh"
  refute_output_contains "has nothing left to do here"

  # Flow two: the payload and the script travelled into the project together,
  # which is what the `npx` wizard leaves behind.
  local boot="$RALPH_TEST_DIR/bootstrapped"
  cp -R "$TARGET" "$boot"
  rm -rf "$boot/.claude/ralph.config.sh" "$boot/CLAUDE.md" "$boot/.gitignore"
  cp "$INIT_SH" "$boot/init.sh"
  cp "$RALPH_PACK_ROOT/package.json" "$boot/package.json"

  # Run through the copy that is standing in the project, which is the whole
  # question: `run_init` would start the pack's own script and prove nothing.
  run env \
    FEATURE=demo TEST_CMD="stub-cmd tests" TYPECHECK_CMD=none LANG_ARTIFACT=en \
    LANG_CHECK=on SCHEDULER=none VISUAL_REAL_ASSETS=1 RUN_CMD="stub-cmd run" \
    VISUAL_CMD="stub-cmd visual" WORKTREE_PROVISION= \
    bash "$boot/init.sh" --yes --no-sweep --target "$boot"
  assert_success
  assert_output_contains "has nothing left to do here"
  refute_file_exists "$boot/init.sh"
  assert_file_exists "$boot/.claude/loop.sh"
  assert_file_exists "$boot/CLAUDE.md"
}

# ── the sweep ────────────────────────────────────────────────────────────────

sweep_tmp() {
  SWEEP_TMP="$RALPH_TEST_DIR/sweep-tmp"
  mkdir -p "$SWEEP_TMP"
  printf '%s\n' "$SWEEP_TMP"
}

run_sweep() {
  run env TMPDIR="$SWEEP_TMP" FEATURE=demo \
    bash "$INIT_SH" sweep --target "$TARGET" --from "$RALPH_PACK_ROOT" "$@"
}

@test "the sweep takes what gate_tmp_names names, and leaves the harness's own namespace alone" {
  run_init
  assert_success
  sweep_tmp >/dev/null

  # Derived from the pack, not retyped: one stale directory per name the pack
  # publishes, and the sweep has to take every one of them.
  local name stale
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    stale="$SWEEP_TMP/${name%\*}stale"
    mkdir -p "$stale"
    touch -t 202001010000 "$stale"
  done <<NAMES
$(env TMPDIR="$SWEEP_TMP" bash -c '. "$1"; gate_tmp_names' _ "$RALPH_PACK_ROOT/.claude/lib/gate.sh")
NAMES

  # Two that must survive, and they are the reason `ralph-*` was refused as a
  # pattern: the suite's own template cache is kept seven days on purpose, and a
  # run of another repository legitimately owns a brand-new gate directory.
  mkdir -p "$SWEEP_TMP/ralph-harness.1234" "$SWEEP_TMP/ralph-test.1234"
  touch -t 202001010000 "$SWEEP_TMP/ralph-harness.1234" "$SWEEP_TMP/ralph-test.1234"
  mkdir -p "$SWEEP_TMP/ralph-gate.fresh"

  run_sweep
  assert_success

  while IFS= read -r name; do
    [ -n "$name" ] || continue
    stale="$SWEEP_TMP/${name%\*}stale"
    if [ -e "$stale" ]; then
      fail "the sweep left $stale, which $name names"
    fi
  done <<NAMES
$(env TMPDIR="$SWEEP_TMP" bash -c '. "$1"; gate_tmp_names' _ "$RALPH_PACK_ROOT/.claude/lib/gate.sh")
NAMES

  [ -d "$SWEEP_TMP/ralph-harness.1234" ] ||
    fail "the sweep took the suite's template cache, which is kept seven days on purpose"
  [ -d "$SWEEP_TMP/ralph-test.1234" ] ||
    fail "the sweep took a ralph-test.* of the pack's own harness"
  [ -d "$SWEEP_TMP/ralph-gate.fresh" ] ||
    fail "the sweep took a gate directory another repository's run may still own"
  assert_output_contains "ralph-test.*, ralph-harness.*"
}

@test "the sweep names what it found in the same words the two entry points use" {
  run_init
  assert_success
  sweep_tmp >/dev/null
  mkdir -p "$SWEEP_TMP/ralph-gate.stale"
  touch -t 202001010000 "$SWEEP_TMP/ralph-gate.stale"

  run_sweep
  assert_success
  # `gate_leftovers`' own sentence, which `loop.sh` and `human-loop.sh` both
  # print. Two truths about one disk is what a sweeper of its own invention would
  # produce ([69]).
  assert_output_contains "from earlier runs are still in"
  assert_output_contains "exclusion guards"
}

@test "the sweep removes a successor marker whose instant has passed and keeps one that has not" {
  run_init
  assert_success
  sweep_tmp >/dev/null
  local marker="$TARGET/.git/ralph.successor"

  printf '%s\t%s\t%s\n' "1" "at" "long ago" >"$marker"
  run_sweep
  assert_success
  refute_file_exists "$marker"

  printf '%s\t%s\t%s\n' "$(($(date +%s) + 86400))" "at" "tomorrow" >"$marker"
  run_sweep
  assert_success
  assert_file_exists "$marker"
}

@test "the sweep prunes the worktree registrations a killed run left in the git directory" {
  run_init
  assert_success
  sweep_tmp >/dev/null

  git -C "$TARGET" worktree add --detach -q "$RALPH_TEST_DIR/gone" HEAD
  rm -rf "$RALPH_TEST_DIR/gone"
  git -C "$TARGET" worktree list --porcelain | grep -q "$RALPH_TEST_DIR/gone" ||
    fail "the fixture did not leave a registration to prune"

  run_sweep
  assert_success
  run git -C "$TARGET" worktree list --porcelain
  refute_output_contains "$RALPH_TEST_DIR/gone"
}

@test "the sweep refuses while a run holds this working tree" {
  run_init
  assert_success
  sweep_tmp >/dev/null
  mkdir -p "$SWEEP_TMP/ralph-gate.stale"
  touch -t 202001010000 "$SWEEP_TMP/ralph-gate.stale"

  mkdir -p "$TARGET/.git/ralph.tree.lock"
  printf '%s\n' "$$" >"$TARGET/.git/ralph.tree.lock/pid"

  run_sweep
  assert_failure 1
  [ -d "$SWEEP_TMP/ralph-gate.stale" ] ||
    fail "the sweep swept while a run held the tree"
}

# ── the shape of the two halves of the front door ────────────────────────────

@test "the installer puts no temporary at the top level of TMPDIR" {
  # [62]'s trap, and it is this ticket's alone: the derivation that keeps
  # `gate_tmp_names` honest scans `.claude/**`, and this file is outside it. A
  # `mktemp "$TMPDIR/ralph-install.XXXX"` here would be counted by no control and
  # reported by no derivation. So there is none, and that is checked rather than
  # remembered.
  run bash -c 'grep -n "mktemp" "$1" | grep -v ":[[:space:]]*#"' _ "$INIT_SH"
  assert_failure
}

@test "the node wrapper execs the bash engine and carries no decisions of its own" {
  local wrapper="$RALPH_PACK_ROOT/bin/ralph-init.js"
  assert_file_exists "$wrapper"
  assert_file_contains "$wrapper" "init.sh"
  assert_file_contains "$wrapper" "spawnSync"

  # A front door that decided anything would be a second installer, and the bash
  # fallback would not have whatever it decided. Nothing may write, copy or
  # prompt on this side of the seam.
  local word
  for word in writeFileSync mkdirSync copyFileSync appendFileSync readline; do
    if grep -q "$word" "$wrapper"; then
      fail "the npx wrapper uses $word: the engine is bash, and a machine without node has to install the same way"
    fi
  done
}

@test "the package ships every source the deposit names" {
  run bash "$INIT_SH" --from "$RALPH_PACK_ROOT" --print-payload
  assert_success
  local payload="$output"

  local src covered entry
  while IFS="$(printf '\t')" read -r src _; do
    [ -n "$src" ] || continue
    covered=no
    while IFS= read -r entry; do
      case "$src/" in
        "$entry"*) covered=yes ;;
      esac
      [ "$src" = "$entry" ] && covered=yes
    done <<FILES
$(sed -n 's/^ *"\([^"]*\)",*$/\1/p' "$RALPH_PACK_ROOT/package.json")
FILES
    [ "$covered" = yes ] ||
      fail "the deposit needs $src and package.json does not ship it"
  done <<PAYLOAD
$payload
PAYLOAD

  # The substrate is symlinks in this repository, so the package has to carry the
  # directory they point into or `npx` would publish twenty-two dangling names.
  assert_file_contains "$RALPH_PACK_ROOT/package.json" ".agents/skills/"
}

@test "the engine names no node, npm or npx" {
  # The suite already runs with all three shadowed by a hard failure, so every
  # install above is the proof by exercise. This is the proof by reading, and it
  # is the one that catches a call added on a path no test walks.
  # A command position — start of a line, or after a `;`, `|`, `&&` or `$(` —
  # and not the word in a sentence: the note about `npm run` putting a directory
  # on PATH is prose this file is allowed to carry.
  run bash -c 'grep -nE "(^|[;&|(])[[:space:]]*(node|npm|npx)[[:space:]]" "$1" |
    grep -v ":[[:space:]]*#"' _ "$INIT_SH"
  assert_failure
}
