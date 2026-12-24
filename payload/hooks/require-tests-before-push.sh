#!/usr/bin/env bash
#
# require-tests-before-push.sh
# Claude Code PreToolUse(Bash) hook.
#
# Goal: every `git push` must carry a test for each DISTINCT logical change in
# it. Not one-test-per-file and not one-test-per-push: a single sweeping change
# across many files (e.g. deleting em dashes from 10 files, a figure invented for the example
# and not measured) needs one test, but
# two unrelated bug fixes need two. That judgment is semantic, so when tests are
# present this hook asks a model (sonnet, via the local `claude` CLI) to grade
# whether each distinct change is covered, and blocks if any is not.
#
# Pipeline (cheap to expensive):
#   1. Not a `git push`, or SKIP_TEST_CHECK=1 override .......... allow
#   2. No source files changed in the pushed commits ........... allow
#   3. Source changed but ZERO tests in the push and none pushed
#      earlier on the branch since it left the default branch .. BLOCK (no model)
#   4. Source + some tests -> model grades per-change coverage . allow / BLOCK
#      The tests the branch pushed earlier count beside the push's own (#2153, step 4b below),
#      except on a stacked branch judged from its base (#3444), which counts no earlier tests, in
#      step 3 or here.
#      Test changes too large for one call are read in further calls, PARTS_AT_ONCE at a time and
#      at most 1 + TEST_PARTS_MAX (41) in all, so no refusal rests on a test the model was not
#      shown (#1998, #2153, step 6 below). Every call is shown the code whole when it is no larger
#      than CODE_WHOLE_MAX (#4555).
#      A commit this gate passed on an earlier push of the same branch is not judged again: the
#      range starts after it, from the record lib/push-changes.sh keeps (#4555, step 3 below).
#
# Override: SKIP_TEST_CHECK=1 git push ...   (docs/config/copy-only, or a
# refactor already covered by existing tests; state why).
#
# Fails OPEN, but never quietly: any parse/git/model error allows the push (the
# floor in step 3 still guarantees at least one test accompanies source changes)
# AND says why, via fail_open() below. Blocking on infrastructure trouble is
# worse than allowing, but a push that was never gated must not look identical
# to a push the gate approved. (#735)
# Two exceptions refuse, as could not judge. A further call reading tests past the first call's
# cut refuses when it fails: at once, with no second try, when it timed out, found no claude to run
# or could not start, and after READ_TRIES tries (fewer when the time runs out) when its answer
# could not be read (#3327). The first call has already called a change untested by then, and
# before #1998 that alone refused the push, so failing open there would loosen the gate. And the
# first call refuses when too little time is left to start it, or when it runs to a timeout the
# deadline shortened (#2249): the hook used to be killed there, which refused with no reason.
# One more refuses before anything is read: a lib/push-scope.sh that is missing, or in place and
# leaving a function this gate calls undefined, empty or cut short, where the gate cannot tell a
# push from any other command. A command naming a push is refused then, naming the file, with no
# override (#4117). Any other library missing is still let through saying so.
#
# Every push it reaches is recorded, override included, in the ledger the simplify gate writes too
# (claude-config#1075, #1077): lib/push-gate-report.py reads it.

JUDGE_MODEL="sonnet"
JUDGE_TIMEOUT=90       # seconds for the model call
DIFF_BUDGET=60000      # max bytes of diff sent to the model in one call
# Code of up to this many bytes is shown whole in every call, the tests taking what is left of the
# budget (claude-config#4555). Three quarters of the budget is a setting, not measured: past it
# the tests' parts would be under a quarter of a call each and a large push would need more
# readings than TEST_PARTS_MAX allows.
CODE_WHOLE_MAX=$(( DIFF_BUDGET * 3 / 4 ))
# Test changes past the first call's cut go to further calls (claude-config#1998), each within
# DIFF_BUDGET. At most this many, so a push's judge cost is bounded at 1 + TEST_PARTS_MAX calls.
# It was 3 until claude-config#2153, when a 436 KB batch needed 15 and its tested changes were
# refused; 40 parts is about 2.3 MB of test changes. REQUIRE_TESTS_MAX_PARTS can only lower it.
TEST_PARTS_MAX=40
# Further calls run this many at once, in waves, so the parts a push needs fit the deadline below.
# In the gate's record on 2026-11-03 (1,836 judged rows) a judge call took a median of 9 seconds,
# 16 at the 90th percentile and at most 58. Nearly every row overlapped one other call (this gate
# and the simplify gate judge each push side by side), and 57 overlapped two to five others (up to
# 6 at once) with a median of 10 and a maximum of 26 seconds, so calls side by side were not seen
# to slow down; nothing in the record ran more than 6 at once, so the time at 16 is unmeasured.
# So the width is set to hold if every reading takes the 58 second maximum: after the first call
# only one wave fits for certain, and 16 puts the 15 further readings of the 436 KB batch that
# raised #2153 in that one wave. A push needing more relies on a second wave fitting, and when it
# does not, it is refused as could not judge, never allowed unread.
PARTS_AT_ONCE=16
CODE_PARTS_MAX=32
FILES_NAMED_MAX=12
PART_OVERLAP=4096      # bytes of a file repeated at the start of the next part, so a test cut in two is whole in one
# The hook's own finish line, inside the 120 seconds its registration in settings.hooks.json sets
# (a setting, not measured; these two are settings too): any call, the first included (#2249), is
# started only with PART_MIN_SECONDS left, and its timeout never runs past this. A hook killed at
# its timeout refuses with no reason ("onFailure": "block"), so the gate stops first and says why.
# REQUIRE_TESTS_DEADLINE_SECONDS sets another, for the suite; it can only end the readings sooner.
TESTS_DEADLINE=110
PART_MIN_SECONDS=20
# A reading whose answer could not be read (no single JSON object, an error envelope, nothing at
# all, or an object without the list asked for) is asked again, up to this many times in all, and
# only while PART_MIN_SECONDS are left (claude-config#3327). Never a pass: a reading still
# unreadable after the last try refuses as before, naming its files and how many times it was asked.
# There is no wait between tries: a wait would spend the time the next try needs. In the judge
# transcripts on this Mac to 2026-11-20, 5 of 199 further readings and 12 of 1,629 first readings
# were unreadable; the five further ones were all the brace fault fixed in lib/push-changes.sh by the
# same issue, and the twelve first ones held two different answers or a spend limit message. Whether
# a second try on the same input misses again is not measured, so three is a setting.
READ_TRIES=3

# The notice library, loaded first because every allow below speaks through it.
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) TG_DIR="${BASH_SOURCE[0]%/*}" ;; *) TG_DIR=. ;; esac
TG_DIR="$(cd "${TG_DIR:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$TG_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Allow the push, but surface WHY the gate did not run.
#
# The channel is load-bearing. Claude Code discards a PreToolUse hook's stderr
# entirely on exit 0, so a notice printed only there would vanish and this whole
# function would be theatre. #735 said it with exit 1, the non-blocking error
# whose first stderr line the transcript shows; but "onFailure": "block" (#1899)
# refuses the call on exit 1, which would turn "allowed ungated" into a refusal
# saying the push was allowed. So it is exit 0 with the notice as a JSON
# systemMessage, which the person is shown (lib/hook-notice.sh, #1912). One line,
# reason first, as before.
#
# Reserve this for paths where the gate wanted to decide and could not. The
# ordinary silent allows (not a push, SKIP_TEST_CHECK, no source touched,
# docs-only) are correct verdicts, not failures: making them talk would train
# everyone to tune the notice out. Recorded first once the command is known to be a push.
fail_open() {   # $1 = why  $2 = judged, when a judge was called
  if [ "${PC_PUSH:-0}" = 1 ]; then pc_record failopen "$1" "${2:-}" || :; fi
  hook_allow_notice "TEST GATE DID NOT RUN ($1). Push allowed ungated."
}

with_left_out() {
  local detail="$1"
  [ -z "${comment_list:-}" ] || detail="${detail:+$detail; }left out for only removing comment or blank lines: $(printf '%s' "$comment_list" | sed 's/^  - //' | paste -sd ',' -)"
  printf '%s' "$detail"
}
allow() {   # $1 = outcome  $2 = detail  $3 = judged
  local passed_written=1 detail
  detail="$(with_left_out "${2:-}")"
  if declare -F pc_passed_record >/dev/null 2>&1; then
    pc_passed_record "$1" || passed_written=0
  fi
  if pc_record "$1" "$detail" "${3:-}"; then
    [ "$1" = pass ] && [ -n "${PC_NOTE_OFF:-}" ] && [ "${PC_NOTE_FAULT:-0}" -eq 1 ] \
      && hook_allow_notice "TEST GATE judged this push with no note on how to read its commit subjects ($PC_NOTE_OFF). The judge passed it, so the push is allowed."
    [ "$passed_written" -eq 1 ] \
      || hook_allow_notice "TEST GATE allowed this push ($1), but could not write its record of passed pushes to $(pc_passed_path), so the next push of this branch is judged in full."
    exit 0
  fi
  hook_allow_notice "TEST GATE allowed this push ($1), but its record could not be written to $(pc_ledger_path)."
}

# A refusal, recorded, its message on stdin. A record that could not be written is added to the
# message rather than lost. A judge that read the subjects with no note is said under the message.
refuse() {   # $1 = outcome  $2 = detail  $3 = judged
  cat >&2
  if [ -n "${PC_NOTE_OFF:-}" ]; then
    echo "Note: the judge was shown this push's commit subjects with no note on how to read them" >&2
    echo "and no list of the paths changed in the range this gate judges, because $PC_NOTE_OFF." >&2
  fi
  pc_record "$1" "$(with_left_out "${2:-}")" "${3:-}" || echo "(This refusal could not be written to the gate's record, $(pc_ledger_path).)" >&2
  exit 2
}

# Push detection, the inline-override check and the chain/base questions are
# shared with the other push hooks, so they live in one library rather than a
# copy per hook. Deliberately NOT shared: what an empty range means. This gate
# treats it as blindness and says so (see step 3); an advisory hook cannot.
HOOK_DIR="$TG_DIR"
# What the push carries, the judge call and the record, shared with simplify-before-push.sh
# (claude-config#1076): the two gates each kept a copy, and the copies had drifted. Loaded first
# because it holds PC_PS_NEEDS, the functions of lib/push-scope.sh this gate reaches, which the
# load of that library asks for. Asked with no names, declare -F answers yes, so a copy of this
# library that holds no such list is said and let through, as with the file missing.
# shellcheck source=lib/push-changes.sh
. "$HOOK_DIR/lib/push-changes.sh" 2>/dev/null || fail_open "shared push-changes library missing"
PC_GATE=tests
[ -n "${PC_PS_NEEDS+set}" ] || fail_open "shared push-changes library is older than this gate, or cut short, and holds no list of the push-scope functions to ask for"
# shellcheck source=lib/push-scope.sh
{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F "${PC_PS_NEEDS[@]}" >/dev/null; } || {
  # Unlike the other libraries this gate loads, this one is not let through when it is gone.
  # Missing, or in place and leaving a function this gate calls undefined, it is not a push with
  # nothing to check (claude-config#4117): the gate can then not tell a push from any other
  # command, so a command naming one is refused, naming the file, and any other passes. No override
  # is read: the raw text cannot say where in the command one stands, and an override is recorded,
  # which takes this library.
  payload="$(cat)"
  case "$payload" in *push*) ;; *) exit 0 ;; esac
  if [ ! -e "$HOOK_DIR/lib/push-scope.sh" ]; then
    echo "BLOCKED: require-tests-before-push.sh has no $HOOK_DIR/lib/push-scope.sh beside it. The file is missing, and this gate reads whether a command pushes and what the push carries with it, so this command could not be checked for tests. A library that is not there is not a push with nothing to check. Put the file back by copying payload/hooks/lib/push-scope.sh to that path from the clone claude-sync runs from (~/claude-config-sync), in a terminal of your own: from Claude, a command naming this file is refused as this one was." >&2
    exit 2
  fi
  lacks=""
  for needed in "${PC_PS_NEEDS[@]}"; do declare -F "$needed" >/dev/null || lacks="$lacks $needed"; done
  # With every name defined the load itself ended in an error, which a cut below them all does.
  if [ -n "$lacks" ]; then why="loading that file did not define$lacks, which this gate calls to read whether this command pushes and what the push carries"
  else why="loading that file ended in an error, so what it defines cannot be relied on to read whether this command pushes and what the push carries"; fi
  echo "BLOCKED: require-tests-before-push.sh has $HOOK_DIR/lib/push-scope.sh beside it, and $why. The file is empty, cut short or not the one this gate reads with, so this command could not be checked for tests. A library this gate cannot rely on is not a push with nothing to check. Put the file back by copying payload/hooks/lib/push-scope.sh over it from the clone claude-sync runs from (~/claude-config-sync), in a terminal of your own: from Claude, a command naming this file is refused as this one was. A claude-sync pull can leave the file as it is, since it takes a file changed on this Mac for an edit made here." >&2
  exit 2
}
# is_test / is_source: the file classifier, shared with simplify-before-push.sh so the two gates
# cannot drift over what counts as source (L263). It moved to the lib verbatim from here.
# shellcheck source=lib/source-class.sh
. "$HOOK_DIR/lib/source-class.sh" 2>/dev/null || fail_open "shared source-class library missing"
# Whether a file's added code handles failure: the one predicate the lessons advisory and the
# lessons review read too (claude-config#1477). It tells the judge's failure path SPECIAL CASE which
# files it applies to, so a label reading "Fail the run" is not error handling.
# shellcheck source=lib/failure-handling.sh
. "$HOOK_DIR/lib/failure-handling.sh" 2>/dev/null || fail_open "shared failure-handling library missing"
# The one reader of a number above zero (claude-config#1948), for the deadline setting only. Missing,
# whole_above_zero is not found, which reads as a value that failed, so the default deadline stands.
# shellcheck source=lib/whole-number.sh
. "$HOOK_DIR/lib/whole-number.sh" 2>/dev/null || true
TESTS_DEADLINE="$(whole_above_zero "${REQUIRE_TESTS_DEADLINE_SECONDS:-}" 2>/dev/null)" || :
[ "$TESTS_DEADLINE" -le 110 ] 2>/dev/null || TESTS_DEADLINE=110
# The cap on further readings, lowered for the suite; a value above 40 or one that fails leaves 40.
parts_setting=""
parts_setting="$(whole_above_zero "${REQUIRE_TESTS_MAX_PARTS:-}" 2>/dev/null)" || parts_setting=""
[ -n "$parts_setting" ] && [ "$parts_setting" -lt "$TEST_PARTS_MAX" ] 2>/dev/null && TEST_PARTS_MAX=$parts_setting
code_parts_setting=""
code_parts_setting="$(whole_above_zero "${REQUIRE_TESTS_MAX_CODE_PARTS:-}" 2>/dev/null)" || code_parts_setting=""
[ -n "$code_parts_setting" ] && [ "$code_parts_setting" -lt "$CODE_PARTS_MAX" ] 2>/dev/null && CODE_PARTS_MAX=$code_parts_setting
at_once_setting=""
at_once_setting="$(whole_above_zero "${REQUIRE_TESTS_PARTS_AT_ONCE:-}" 2>/dev/null)" || at_once_setting=""
[ -n "$at_once_setting" ] && [ "$at_once_setting" -lt "$PARTS_AT_ONCE" ] 2>/dev/null && PARTS_AT_ONCE=$at_once_setting
# The gate's deadline and its refusal for time, shared with simplify-before-push.sh. The clock adds
# what REQUIRE_TESTS_CLOCK_FILE holds when the suite names one, so a case can move it past a
# deadline while a reading runs, with no real wait (claude-config#3327, L524). It only ever moves
# the clock FORWARD, so like REQUIRE_TESTS_DEADLINE_SECONDS it can only end the readings sooner.
# shellcheck source=lib/gate-deadline.sh
. "$HOOK_DIR/lib/gate-deadline.sh" 2>/dev/null || fail_open "shared gate-deadline library missing"
GD_DEADLINE=$TESTS_DEADLINE
GD_CLOCK_FILE="${REQUIRE_TESTS_CLOCK_FILE:-}"
GD_WHO="the test gate"
GD_OVERRIDE=SKIP_TEST_CHECK
gate_clock() {
  gate_now
  printf '%s' "$GATE_NOW"
}

# ---------------------------------------------------------------------------
# 1. Parse the hook payload (JSON on stdin) -> command + cwd.
# ---------------------------------------------------------------------------
payload="$(ps_read_payload)"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 120

parsed="$(ps_parse_payload "$payload" segmented)" || fail_open "hook payload did not parse"
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
# An empty command is a malformed payload too: a real Bash tool call always has
# one. A payload that parsed as JSON but carried no command means the gate saw
# nothing to inspect, which is not the same as approving the push.
[ -n "$cmd" ] || fail_open "hook payload carried no command"
PC_CALL_ID="$(pc_call_id "$payload")"

# ---------------------------------------------------------------------------
# 2. Act only on a `git push`, in the repository it runs in; honor the override.
# ---------------------------------------------------------------------------
ps_is_git_push "$cmd" || exit 0
# Only a push is recorded: a payload that did not parse, or any other command, is not one.
PC_PUSH=1

# The repo is resolved from the COMMAND first and the payload cwd second. The
# cwd is the SESSION's directory, so a session rooted outside the project reaches
# it as `cd <repo> && git push`, and reading the cwd alone let every one of those
# pushes past the gate while looking exactly like a push it had approved.
# Exit 2 here is ps_repo_dir refusing: the command pushes from more than one repository, or names a
# directory it could not resolve. Standing down on it says nothing to the session (stderr is shown
# only on a nonzero exit), and that is deliberate: push-scope-notice.sh refuses the same push, once,
# for every gate, with the reason and the remedy, so a second message here would only repeat it.
# test-push-scope-notice.sh drives this gate beside that hook and fails if the two stop agreeing
# (claude-config#1122).
repo_dir="$(ps_repo_dir "$cmd" "$cwd")" || exit 0
[ -n "$repo_dir" ] || exit 0
cd "$repo_dir" 2>/dev/null || exit 0

# ---------------------------------------------------------------------------
# 3. The files the push carries: the committed range plus, when the command commits before it
# pushes, what that commit will take (lib/push-changes.sh, from lib/push-scope.sh's contract).
# ---------------------------------------------------------------------------
# An empty file list has two very different causes, and only one is benign.
#
# With an upstream, empty means the gate compared against the real remote tip
# and this push genuinely adds nothing. Correct verdict, stay quiet.
#
# Without one, the base fell back through origin/HEAD, origin/main, origin/master,
# main, master. On an unpushed branch that can land on the CURRENT branch, so
# merge-base is HEAD, the diff is empty, and the hook sees nothing to gate while
# real commits are about to ship. That is the trap that fake-greened the #733
# scratch scripts. "I saw nothing" is not "there is nothing to see". (#736)
#
# The pending files are folded in before that decision: a no-upstream
# `add && commit && push` chain still has visible staged work, so the gate is
# not blind there and must judge it rather than cry blindness.
# "stacked": a branch cut from another open branch is judged from that branch's head, when that is
# established and this gate judged the base's own push (lib/push-changes.sh, pc__stacked_start;
# claude-config#3444). Otherwise the range starts where it always did.
# "passed": the range starts after the last commit of it this gate passed on an earlier push of
# the same branch, from the gate's record of passed pushes (lib/push-changes.sh, pc__passed_start;
# claude-config#4555). A head already passed, sent again, then carries nothing and is let through
# as empty. Every doubt about the record leaves the range where it was.
pc_resolve "$cmd" stacked passed
resolved=$?
# An override is recorded with the tree it lets through, read after the resolve because a command
# that commits first delivers a tree no commit holds yet, so it can be matched to a refusal of it.
ps_has_override "$cmd" SKIP_TEST_CHECK && allow override
case $resolved in
  1) allow empty ;;
  2) fail_open "no upstream branch: cannot tell what this push adds" ;;
  # A listing git failed is not an empty push (#2349): the files read are only part of it, if any.
  3) fail_open "could not list the files this push carries: git failed reading $PC_LIST_FAILED" ;;
esac

# When the add could not be read, every change in the working tree was counted, and a refusal has
# to say its file list came from that wider reading rather than from what the commit will carry.
widened_note() {
  [ "$PC_WIDENED" -eq 1 ] || return 0
  echo "Note: the git add in this command could not be read, so every change in the"
  echo "working tree was counted as part of the commit it is about to make."
  echo ""
}

# When the push merges commits in and the gate could not set apart what the merge brought from what
# the branch did (lib/push-changes.sh, claude-config#2028), the whole range was judged, and a
# refusal has to say part of it may be somebody else's already judged work.
merge_note() {
  [ -n "${PC_MERGE_UNSPLIT:-}" ] || return 0
  echo "Note: this push merges commits in, and the gate could not set apart what the"
  echo "merge brought from what this branch changed, so it judged both:"
  echo "$PC_MERGE_UNSPLIT."
  echo ""
}

# When the branch is stacked on another open branch and was judged from that branch's head
# (claude-config#3444), a refusal says so, since the base's own changes are not in what it judged.
stacked_note() {
  # Another branch lies under this one and was not taken as its base: its changes are in what was
  # judged, and the reason is what the person refused can act on (L11).
  if [ -z "${PC_STACKED:-}" ] && [ -n "${PC_STACKED_WHY:-}" ]; then
    echo "Note: another branch on origin lies under this one, and the gate still judged this"
    echo "branch from ${PC_BASE:-its base}, that branch's changes included, because:"
    echo "$PC_STACKED_WHY."
    echo ""
    return 0
  fi
  [ -n "${PC_STACKED:-}" ] || return 0
  echo "Note: this branch is stacked on $PC_STACKED, so the gate judged only what it"
  echo "adds to that branch's head; that branch's own changes were judged at its own push."
  echo ""
}

# When the range starts after a commit this gate passed on an earlier push of the branch
# (claude-config#4555), a refusal says so: the changes it names are all in the commits after it.
#
# When it passed such a commit and judged the whole range anyway, because what comes after changes
# or removes lines of a test, a refusal says that instead: the changes it names can be ones an
# earlier push was let through with, and the person refused has to be able to tell why they are back.
passed_note() {
  if [ -n "${PC_PASSED:-}" ]; then
    echo "Note: the commits of this branch up to ${PC_PASSED:0:9} were passed on an earlier push of it,"
    echo "so the gate judged only the commits after that one."
    echo ""
  elif [ -n "${PC_PASSED_WHY:-}" ]; then
    echo "Note: the gate judged every commit of this branch again, because"
    echo "$PC_PASSED_WHY."
    echo "A pass rests on the tests as they stood then, so the gate relies on it only while it"
    echo "can see that no line of them was changed or removed since."
    echo ""
  fi
}

# ---------------------------------------------------------------------------
# 4. Classify: did the push change source? did it touch any test?
# is_test / is_source now live in lib/source-class.sh, sourced above, so this gate and
# simplify-before-push.sh share one classifier (L263). test-source-class.sh owns their cases.
# ---------------------------------------------------------------------------

# Comment style for a source file, by extension. Hash-comment languages use
# '#'; everything else in is_source() is a slash/star family (//, /*, *).
docs_style_for() {
  case "$1" in
    *.py|*.rb|*.ex|*.exs) echo hash ;;
    *) echo slash ;;
  esac
}

# Read a git diff on stdin, return 0 (docs-only) iff every ADDED/REMOVED content
# line is blank or a comment for the given style. Conservative: a line it cannot
# confidently call a comment counts as CODE, so the push still blocks (author can
# override). That is why '#' is a comment ONLY for hash-style files -- in JS/TS
# '#foo' is a private field, i.e. real code, and a bare '*ptr' in C is a deref.
#
# A '*'-leading line is a block comment continuation only when its own file has a
# '/*' open above it and no '*/' between (claude-config#1238). Leading-operator code
# ("const a = b" / "  * 2;") starts with '*' too, so a real behavior change (2 to 3)
# must not pass as documentation. Deciding that from the diff alone meant trusting
# '*' lines only when the diff itself opened a '/*', which blocked every wording
# fix inside a comment that already existed. So the gate reads each source file's
# diff with the whole file around it (DOCS_ONLY_CONTEXT below), and this tracks
# whether each line sits inside a block comment, separately for the old image
# (context and removed lines) and the new one (context and added lines). Where the
# lines above were not shown (a hunk not starting at line 1, a gap between hunks,
# a bare @@), that state is unknown and a '*' line is code, as before. A line with
# code beside a comment ('/* a */ y = 2;') is code. A string is skipped whole, so
# a "/*" inside one opens nothing.
#
# Zero changed content lines (a permission/mode change such as chmod +x, or a pure
# rename) means we can SEE no documentation change. "I saw nothing" is not "there
# is nothing to see": treating it as docs-only let a chmod on a source file pass
# untested, which the pre-#733 gate blocked. That fails CLOSED: the zero-test floor
# below is the hard floor and must not be softened by a diff we could not read.
diff_docs_only() {
  LC_ALL=C awk -v style="$1" '
    function reset() { ost = "unknown"; nst = "unknown"; on = -1; nn = -1 }
    # One line read in state st (out, in, unknown): sets CODE when anything on it
    # sits outside a comment, and returns the state after it.
    function lex(s, st,    i, j, n, c, two, q) {
      CODE = 0; i = 1; n = length(s)
      while (i <= n) {
        if (st == "in") {
          j = index(substr(s, i), "*/")
          if (!j) return "in"
          i += j + 1; st = "out"; continue
        }
        c = substr(s, i, 1); two = substr(s, i, 2)
        if (c == " " || c == "\t" || c == "\r") { i++; continue }
        if (two == "//") return st
        if (two == "/*") { st = "in"; i += 2; continue }
        if (st == "unknown" && two == "*/") { st = "out"; i += 2; continue }
        CODE = 1
        if (c == "\"" || c == "'\''" || c == "`") {
          q = c; i++
          while (i <= n && substr(s, i, 1) != q) { if (substr(s, i, 1) == "\\") i++; i++ }
        }
        i++
      }
      return st
    }
    function hash_code(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s != "" && s !~ /^#/ }
    BEGIN { reset(); changed = 0; bad = 0 }
    /^diff --git / { reset(); next }
    /^(\+\+\+|---)([ \t]|$)/ { next }
    /^@@/ {
      # Where each image resumes. Contiguous with what was read, the state carries
      # on; starting at line 1 it is out; anywhere else it is unknown.
      if (match($0, /^@@ -[0-9]+(,[0-9]+)? \+[0-9]+/)) {
        split(substr($0, 5, RLENGTH - 4), p, " ")
        a = p[1]; sub(/,.*/, "", a); c = substr(p[2], 2); a += 0; c += 0
        if (a == 0) a = 1
        if (c == 0) c = 1
        if (on == -1 && a == 1) ost = "out"; else if (on != a) ost = "unknown"
        if (nn == -1 && c == 1) nst = "out"; else if (nn != c) nst = "unknown"
        on = a; nn = c
      } else { ost = "unknown"; nst = "unknown"; on = -2; nn = -2 }
      next
    }
    /^\+/ {
      changed++; s = substr($0, 2)
      if (style == "hash") { if (hash_code(s)) bad = 1 }
      else { nst = lex(s, nst); if (CODE) bad = 1 }
      if (nn > 0) nn++
      next
    }
    /^-/ {
      changed++; s = substr($0, 2)
      if (style == "hash") { if (hash_code(s)) bad = 1 }
      else { ost = lex(s, ost); if (CODE) bad = 1 }
      if (on > 0) on++
      next
    }
    /^ / || /^$/ {
      s = substr($0, 2)
      if (style != "hash") { nst = lex(s, nst); ost = lex(s, ost) }
      if (on > 0) on++
      if (nn > 0) nn++
      next
    }
    END { exit (changed == 0 || bad) ? 1 : 0 }
  '
}

# Lines of context the docs-only check reads around each change: the whole file, so a
# '*' line can be placed inside or outside the block comment it sits in, and a Python
# line inside or outside a docstring.
DOCS_ONLY_CONTEXT=1000000

# A mod's copy of a mod-kit helper, tested by mod-kit's own tests (claude-config#2258). Every mod
# keeps copies of mod-kit's helpers at payload/mods/<mod>/hooks/mod-kit/<name>, and
# tools/check-mod-shared-parts.sh fails when one differs from payload/mods/mod-kit/hooks/<name>, yet
# this gate refused a new mod for the copies alone: on 2026-11-04 a new guard's first push was
# refused for hold.ts and skew.ts, and got through only once mod-kit's tests were copied into the
# mod with their imports repointed. A copy counts as tested, and is left out of the source judged,
# only when ALL of these hold in the tree the push delivers (pc_push_tree), never in a list or in
# the base: the mod is not mod-kit itself; payload/mods/mod-kit/hooks/<name> is there as a regular
# file of the same mode and the same bytes (the same blob); and a test file under
# payload/mods/mod-kit/tests/ imports ../hooks/<name>, with or without its extension. Anything short
# of that is judged exactly as before. No tree, or git failing, counts nothing. A change to the
# mod-kit helper itself is still source here and still needs its own test.
MODKIT_TREE=""; modkit_tree_read=0; modkit_list=""; MODKIT_EXCLUDES=()
modkit_copy_tested() {   # $1 = a path the push carries
  local f="$1" mod rel stem src copy_meta src_meta hits
  [[ "$f" =~ ^payload/mods/([^/]+)/hooks/mod-kit/(.+)$ ]] || return 1
  mod="${BASH_REMATCH[1]}"; rel="${BASH_REMATCH[2]}"
  [ "$mod" != mod-kit ] || return 1
  src="payload/mods/mod-kit/hooks/$rel"
  if [ "$modkit_tree_read" -eq 0 ]; then MODKIT_TREE="$(pc_push_tree)"; modkit_tree_read=1; fi
  [ -n "$MODKIT_TREE" ] || return 1
  # "<mode> <type> <blob>" of each, cut at the tab before the path.
  copy_meta="$(git ls-tree "$MODKIT_TREE" -- "$f" 2>/dev/null)" || return 1
  src_meta="$(git ls-tree "$MODKIT_TREE" -- "$src" 2>/dev/null)" || return 1
  copy_meta="${copy_meta%%$'\t'*}"; src_meta="${src_meta%%$'\t'*}"
  case "$src_meta" in "100644 blob "*|"100755 blob "*) ;; *) return 1 ;; esac
  [ "$copy_meta" = "$src_meta" ] || return 1
  stem="${rel%.*}"
  hits="$(git grep -l -F \
      -e "../hooks/$rel'" -e "../hooks/$rel\"" \
      -e "../hooks/$stem'" -e "../hooks/$stem\"" \
      "$MODKIT_TREE" -- payload/mods/mod-kit/tests/ 2>/dev/null)" || return 1
  # Every path under a tests/ folder is a test to is_test, so a hit there needs no second check.
  [ -n "$hits" ]
}

# Said in a refusal when copies were counted, so the reader knows they were left out on purpose.
modkit_note() {
  [ -n "$modkit_list" ] || return 0
  echo "Note: these copies of mod-kit's helpers are byte identical to mod-kit's own,"
  echo "which mod-kit's tests import, so they were counted as tested and not judged:"
  printf '%s' "$modkit_list"
  echo ""
}

# A Python file's diff on stdin, written back with each changed line lying wholly inside a
# docstring turned into a '#' comment, so diff_docs_only reads it as the documentation it is
# (claude-config#2247). lib/py-docstring-lines.py decides, with Python's own parser over both
# images of the file, and leaves alone anything it cannot place: an ordinary string, code on a
# docstring's line, a file that does not parse. It rewrites line for line, so any other line count
# (no python3, the helper missing or dying part way) means the diff goes on exactly as git gave
# it, and the file is judged as it was before. The diff is held in files rather than a shell
# variable, so the raw diff passed on is byte for byte what git wrote. Where no scratch file can be
# made, the diff passes straight through untouched; where the diff cannot be written to one, nothing
# is passed on, which diff_docs_only reads as not documentation, so the gate fails closed.
py_docstrings_as_comments() {
  local in="" out=""
  { in="$(mktemp)" && out="$(mktemp)"; } || { rm -f "$in"; cat; return 0; }
  if ! cat > "$in"; then
    rm -f "$in" "$out"
    return 0
  fi
  if python3 "$HOOK_DIR/lib/py-docstring-lines.py" < "$in" > "$out" 2>/dev/null \
      && [ -s "$out" ] && [ "$(wc -l < "$out")" -eq "$(wc -l < "$in")" ]; then
    cat "$out"
  else
    cat "$in"
  fi
  rm -f "$in" "$out"
}

source_changed=0
test_changed=0
source_list=""
source_paths=""
test_list=""
TEST_PATHSPEC=()
while IFS= read -r f; do
  [ -z "$f" ] && continue
  gate_over && time_cut "reading the files this push carries"
  # A test file counts the same whether it is brand-new or an existing file with
  # added/changed cases (PC_FILES holds added, copied, modified and renamed files, so M is included).
  if is_test "$f"; then
    test_changed=1
    test_list="${test_list}  - ${f}"$'\n'
    TEST_PATHSPEC+=("$f")
    continue
  fi
  if is_source "$f" && modkit_copy_tested "$f"; then
    modkit_list="${modkit_list}  - ${f}"$'\n'
    MODKIT_EXCLUDES+=(":(exclude)$f")
    continue
  fi
  if is_source "$f"; then
    source_changed=1
    source_list="${source_list}  - ${f}"$'\n'
    source_paths="${source_paths}${f}"$'\n'
  fi
done <<EOF
$PC_FILES
EOF

# No source touched -> nothing to gate. The record names any mod-kit copies counted (#2258), so a
# push let through for them reads apart from one that carried no source at all.
[ "$source_changed" -eq 1 ] || allow nosource \
  "$([ -n "$modkit_list" ] && printf 'mod-kit copies counted as tested: %s' "$(printf '%s' "$modkit_list" | sed 's/^  - //' | paste -sd ',' -)")"

COMMENT_EXCLUDES=(); comment_list=""; COMMENT_UNREAD=""
leave_out_comment_removals() {
  local every names f f_diff rc kept_list="" kept_paths=""
  local -a paths=()
  while IFS= read -r f; do
    [ -n "$f" ] && paths+=(":(literal)$f")
  done <<SOURCE_PATHS_EOF
$source_paths
SOURCE_PATHS_EOF
  every="$(pc_diff "${paths[@]}")" || return 0
  names="$(printf '%s' "$every" | python3 "$HOOK_DIR/lib/comment-removals.py" candidates 2>/dev/null)" || return 0
  [ -n "$names" ] || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    gate_over && time_cut "checking which files only remove comments"
    case $'\n'"$source_paths" in *$'\n'"$f"$'\n'*) ;; *) continue ;; esac
    f_diff="$(PC_DIFF_CONTEXT="$DOCS_ONLY_CONTEXT" pc_diff ":(literal)$f")" || {
      rc=$?
      COMMENT_UNREAD="${COMMENT_UNREAD}Note: the gate could not check whether $f only removes comment or blank lines, because"$'\n'"git failed reading $(pc_diff_failure "$rc"), so the file was judged as code."$'\n\n'
      continue
    }
    printf '%s' "$f_diff" | python3 "$HOOK_DIR/lib/comment-removals.py" check "$f" 2>/dev/null || continue
    COMMENT_EXCLUDES+=(":(exclude,literal)$f")
    comment_list="${comment_list}  - ${f}"$'\n'
  done <<CANDIDATES_EOF
$names
CANDIDATES_EOF
  [ -n "$comment_list" ] || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case $'\n'"$comment_list" in *$'\n'"  - $f"$'\n'*) continue ;; esac
    kept_list="${kept_list}  - ${f}"$'\n'
    kept_paths="${kept_paths}${f}"$'\n'
  done <<SOURCE_PATHS_EOF
$source_paths
SOURCE_PATHS_EOF
  source_list="$kept_list"; source_paths="$kept_paths"
}
leave_out_comment_removals
[ -n "$source_paths" ] || allow docsonly

comment_note() {
  if [ -n "$comment_list" ]; then
    echo "Note: these files only remove comment or blank lines, which needs no test, so they were"
    echo "left out of what the reviewer was shown and asked about:"
    printf '%s' "$comment_list"
    echo ""
  fi
  printf '%s' "$COMMENT_UNREAD"
}

# ---------------------------------------------------------------------------
# 4b. The tests this branch already pushed (claude-config#2153).
# ---------------------------------------------------------------------------
# A branch that pushes its failing tests first and the code after was refused, because only the
# pushed commits were read: on 2026-11-03 a work branch's migration and code came in two pushes
# after its database tests, and each was called untested. So the test files the branch changed
# since it left the default branch (their merge base), and this push does not carry, count as tests
# too, and their diffs follow the push's own in what the judge is shown. The source judged is still
# only the push's. Where that base cannot be worked out (no default branch known, no merge base, a
# git call that fails), no earlier test is counted and the push is judged as before on its own
# tests, the conservative side, with BRANCH_NOTE saying why for a refusal to carry. A stacked
# branch judged from its base (claude-config#3444) counts no earlier tests at all: its range
# already starts at the base's head, and the base's test files are the base's, not this branch's.
EARLIER_TESTS=(); earlier_list=""; EARLIER_DIFF=""; BRANCH_BASE=""; BRANCH_NOTE=""; BRANCH_DEF=""
branch_tests() {
  local names f
  # A stacked branch judged from its base (claude-config#3444) left that base, not the default
  # branch: the range the push carries already starts there, so nothing earlier is this branch's,
  # and the base's own test files are never counted as tests this branch pushed.
  if [ -n "${PC_STACKED:-}" ]; then
    BRANCH_DEF="$PC_BASE"; BRANCH_BASE="$PC_MB"; return 0
  fi
  BRANCH_DEF="$(ps__default_ref)" || BRANCH_DEF=""
  if [ -z "$BRANCH_DEF" ]; then
    BRANCH_NOTE="this checkout knows no default branch for origin (no origin/HEAD, origin/main or origin/master)"; return 0
  fi
  # The shared reading (#457), never a hook's own: it prints nothing when there is no merge base.
  BRANCH_BASE="$(ps__base_merge_base "$BRANCH_DEF")" || BRANCH_BASE=""
  if [ -z "$BRANCH_BASE" ]; then
    BRANCH_NOTE="git found no point where this branch left $BRANCH_DEF"; return 0
  fi
  if ! names="$(pc_files_since "$BRANCH_BASE")"; then
    BRANCH_BASE=""; BRANCH_NOTE="git could not list what this branch changed since it left $BRANCH_DEF"; return 0
  fi
  local pushed=$'\n'"$PC_FILES"$'\n'
  while IFS= read -r f; do
    gate_over && time_cut "reading the tests this branch pushed earlier"
    [ -n "$f" ] && is_test "$f" || continue
    # A file this push carries, matched as a whole line of PC_FILES and taken literally.
    case "$pushed" in *$'\n'"$f"$'\n'*) continue ;; esac
    EARLIER_TESTS+=("$f")
    earlier_list="${earlier_list}  - ${f}"$'\n'
  done <<NAMES_EOF
$names
NAMES_EOF
  [ "${#EARLIER_TESTS[@]}" -gt 0 ] || return 0
  # Read here, before the zero test floor, so an earlier test whose diff cannot be shown (git
  # failing, or every one of them generated content the judge is never shown) counts for nothing
  # rather than sending the judge a push with no test in front of it.
  if ! EARLIER_DIFF="$(git diff "$BRANCH_BASE" HEAD -- "${EARLIER_TESTS[@]}" "${PC_EXCLUDES[@]}" 2>/dev/null)" \
     || [ -z "$EARLIER_DIFF" ]; then
    EARLIER_TESTS=(); earlier_list=""; EARLIER_DIFF=""; BRANCH_BASE=""
    BRANCH_NOTE="git could not show the diff of the tests this branch changed since it left $BRANCH_DEF"
  fi
  return 0
}
branch_tests

# Said in a refusal when the branch's earlier tests could not be counted.
branch_note() {
  [ -n "$BRANCH_NOTE" ] || return 0
  echo "Note: tests pushed earlier on this branch were not counted, because"
  echo "$BRANCH_NOTE, so only this push's own tests were read."
  echo ""
}

# Source touched but not a single test in the push -> block without a model.
if [ "$test_changed" -eq 0 ]; then
  # Documentation-only change: if EVERY changed line in EVERY source file that
  # tripped the gate is blank or a comment, there is no behavior to test -> pass.
  # Mirrors the model rubric's needsTest=false for comments; this path exists
  # because the zero-test floor below never reaches the model. (#733)
  # A diff git failed to show is not docs only either (#2349 review): it fails closed onto the floor
  # below like any diff it cannot see, and the refusal says why the exemption was not given. The
  # diff is captured before it is classified, so git's failure is its own status, never lost on the
  # left of a pipe whose classifier also answers "not docs only" for an empty stream.
  docs_only=1; examined=0; DOCS_UNREAD=""
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    gate_over && time_cut "checking whether this push changes only comments"
    examined=$((examined+1))
    style="$(docs_style_for "$f")"
    f_diff="$(PC_DIFF_CONTEXT="$DOCS_ONLY_CONTEXT" pc_diff "$f")" \
      || { rc=$?; DOCS_UNREAD="git failed reading $(pc_diff_failure "$rc") for $f"; docs_only=0; break; }
    case "$f" in
      *.py) py_docstrings_as_comments <<< "$f_diff" | diff_docs_only "$style" ;;
      *) diff_docs_only "$style" <<< "$f_diff" ;;
    esac || { docs_only=0; break; }
  done <<DOCS_ONLY_EOF
$source_paths
DOCS_ONLY_EOF
  [ "$examined" -ge 1 ] && [ "$docs_only" -eq 1 ] && allow docsonly
fi

# Said in a refusal when the docs only check could not read a diff, so a comment only change refused
# here is seen to be refused for that, not judged to be code (#2349 review).
docs_note() {
  [ -n "${DOCS_UNREAD:-}" ] || return 0
  echo "Note: the gate could not check whether this push changes only comments, because"
  echo "$DOCS_UNREAD, so it was counted as a code change."
  echo ""
}

# Source touched and no test in the push or anywhere else on the branch -> block without a model.
# With a test the branch pushed earlier, the judge decides whether it covers this push (#2153).
if [ "$test_changed" -eq 0 ] && [ "${#EARLIER_TESTS[@]}" -eq 0 ]; then
  refuse untested "$(printf '%s' "$source_list" | sed 's/^  - //' | paste -sd ',' -)" <<REFUSAL
PUSH BLOCKED: this push changes source code but adds or modifies no tests.

Source files in this push:
${source_list}$( [ -n "$BRANCH_BASE" ] && printf '%s\n' "No earlier push of this branch changed a test either, since it left $BRANCH_DEF.")
Add a test for each distinct change, then push again.
$(widened_note; merge_note; stacked_note; passed_note; branch_note; modkit_note; comment_note; docs_note)
OVERRIDE: if a test genuinely does not apply (docs / config / copy only,
or a refactor already covered by existing tests), or the gate missed a
test that IS in this push (false positive), re-run with:
    SKIP_TEST_CHECK=1 <your original git push command>
BEFORE overriding you MUST explain to the user, in plain non-technical
language, WHY skipping is legitimate here -- what changed, and why no
test is needed or where the existing test already covers it -- so they
can judge whether it makes sense. Never override silently.
REFUSAL
fi

# ---------------------------------------------------------------------------
# 5. Tests are present. Ask the model whether every distinct change is covered.
# ---------------------------------------------------------------------------
msgs="$(pc_messages)"

# The judge once blocked pushes that DID edit an existing test, because the test
# file's hunk fell past the 60 KB budget (git orders the diff by path) and the
# model never saw it. Pull the test files' diffs out separately and place them
# first, untruncated, so an edit to an existing test is always visible. A test
# file new in this very command is in them too, as a diff against nothing (#1076).
# Either diff git failed to show is not an empty one (#2349 review): the judge was shown the push with
# its tests, or its code, missing, and a pass on the half it saw let the push through silently.
diff_tests=""
if [ "${#TEST_PATHSPEC[@]}" -gt 0 ]; then
  diff_tests="$(pc_diff "${TEST_PATHSPEC[@]}")" \
    || { rc=$?; fail_open "could not read the diff of the tests this push carries: git failed reading $(pc_diff_failure "$rc")"; }
fi
# Then the tests the branch pushed earlier (step 4b), after the push's own so those are what the
# first call is shown first, under a heading the rubric names. Their diff is the branch's whole
# change to each since it left the default branch, which this push does not touch.
if [ "${#EARLIER_TESTS[@]}" -gt 0 ]; then
  diff_tests="${diff_tests:+$diff_tests
}TESTS ALREADY ON THIS BRANCH (pushed earlier, changed since the branch left $BRANCH_DEF; they count as tests for this push):
$EARLIER_DIFF"
fi

# Everything that is NOT a test file, so the budget is not spent showing the tests twice.
TEST_EXCLUDES=()
for tp in "${TEST_PATHSPEC[@]}"; do TEST_EXCLUDES+=(":(exclude)$tp"); done
# The mod-kit copies counted as tested (#2258) are left out too: they are not judged.
diff_code="$(pc_diff . "${TEST_EXCLUDES[@]}" ${MODKIT_EXCLUDES[@]+"${MODKIT_EXCLUDES[@]}"} ${COMMENT_EXCLUDES[@]+"${COMMENT_EXCLUDES[@]}"})" \
  || { rc=$?; fail_open "could not read the diff of the code this push carries: git failed reading $(pc_diff_failure "$rc")"; }

source_files_first() {
  local dir f n=0 first="" rest=""
  dir="$(mktemp -d)" || return 0
  if printf '%s' "$diff_code" | python3 -c '
import sys
out = sys.argv[1]
sections = []
for line in sys.stdin.buffer.read().splitlines(keepends=True):
    if line.startswith(b"diff --git ") or not sections:
        sections.append([])
    sections[-1].append(line)
names = []
for n, lines in enumerate(sections, 1):
    name = lines[0].split()[-1] if lines[0].split() else b""
    for line in lines[1:]:
        if line.startswith(b"@@"):
            break
        if line.startswith(b"+++ b/") or (line.startswith(b"--- a/") and name.startswith(b"b/")):
            name = line[4:].rstrip(b"\r\n")
        if line.startswith(b"+++ b/"):
            break
    if name.startswith((b"a/", b"b/")):
        name = name[2:]
    names.append(name)
    body = b"".join(lines)
    with open("%s/section.%d" % (out, n), "wb") as f:
        f.write(body if body.endswith(b"\n") else body + b"\n")
sys.stdout.buffer.write(b"".join(name + b"\n" for name in names))
' "$dir" > "$dir/names" 2>/dev/null; then
    while IFS= read -r f; do
      n=$((n + 1))
      if is_source "$f"; then first="$first $n"; else rest="$rest $n"; fi
    done < "$dir/names"
    if [ -n "$first" ] && [ -n "$rest" ]; then
      diff_code="$(for n in $first $rest; do cat "$dir/section.$n"; done)"
    fi
  fi
  rm -rf "$dir"
}
source_files_first

t_len=${#diff_tests}; c_len=${#diff_code}
if [ $(( t_len + c_len )) -le "$DIFF_BUDGET" ]; then
  t_budget=$t_len
else
  t_budget=$(( DIFF_BUDGET - c_len ))
  [ "$c_len" -gt "$CODE_WHOLE_MAX" ] && [ "$t_budget" -lt $(( DIFF_BUDGET - CODE_WHOLE_MAX )) ] && t_budget=$(( DIFF_BUDGET - CODE_WHOLE_MAX ))
  [ "$t_budget" -gt "$t_len" ] && t_budget=$t_len
fi
c_budget=$(( DIFF_BUDGET - t_budget ))
test_diff="$(printf '%s' "$diff_tests" | head -c "$t_budget")"
code_diff="$(printf '%s' "$diff_code" | head -c "$c_budget")"

# Which files a cut reaches: the one it lands in and every one after it, read from the
# `diff --git` headers by byte offset, so a cut is reported by NAME (L11). One a line.
files_past_cut() {   # $1 = the cut's byte offset; the diff on stdin
  LC_ALL=C awk -v cut="$1" '
    /^diff --git / { if (name != "" && end > cut) print name; name = $NF; sub(/^b\//, "", name) }
    { end += length($0) + 1 }
    END { if (name != "" && end > cut) print name }' | sort -u
}
tests_cut=""
if [ "$t_len" -gt "$t_budget" ]; then
  tests_cut="$(printf '%s' "$diff_tests" | files_past_cut "$t_budget" | tr '\n' ' ')"
  tests_cut="${tests_cut% }"
  [ -n "$tests_cut" ] || tests_cut="(a test file past the cut)"
fi
if [ -z "$tests_cut" ]; then
  t_label="TEST FILE CHANGES (new OR modified existing tests in this push, every one of them shown whole):"
else
  # The rest of the tests is shown to further calls (#1998), so this one is asked to judge only what
  # it was shown. It was told a change whose test might be in the unseen files could not be called
  # untested, which invited a pass resting on tests nobody had read.
  t_label="TEST FILE CHANGES (TRUNCATED: the first $t_budget of $t_len bytes. Cut partway or not shown at all: $tests_cut. The gate shows the rest of the test changes to further reviewers, so judge only from the test changes shown here: a change that nothing shown here tests is untested here):"
fi
c_label="THE REST OF THE DIFF (everything that is not a test file, shown whole):"
[ -n "$diff_code$test_diff" ] || allow empty

# Read from the WHOLE diff, before the budget cut, so a file past the cut is still named.
# fh_files asks gate_over before each file and stops with status 3 once the deadline has gone.
gate_over && time_cut "reading the diff of this push"
failure_files="$(printf '%s\n%s\n' "$diff_tests" "$diff_code" | FH_STOP=gate_over fh_files)"
[ $? -ne 3 ] || { gate_now; time_cut "scanning the files this push carries for error handling"; }
failure_files="$(printf '%s' "$failure_files" | sed 's/^/  - /')"
[ -n "$failure_files" ] || failure_files="  none: no file in this push adds error handling or retry code"

RUBRIC="$(cat <<'EOF'
You are a strict test-coverage gate for a git push. You are given the commit
messages and the code diff being pushed (the diff includes any test files).

Identify the DISTINCT logical changes in this push:
- Group edits that are the same mechanical or thematic change across many files
  into ONE change (e.g. removing em dashes from 10 files is one change).
- Split UNRELATED bug fixes or features into separate changes, even if each
  touches only a file or two.

For each distinct change, decide:
- needsTest: true if it changes runtime/library/UI behavior or fixes a bug.
  false for pure formatting, comments, copy/text, docs, config, or type-only
  edits.
- hasTest: true only if THIS diff (the tests already on this branch included)
  adds or modifies a test that would fail if
  that specific change were reverted or broken. A MODIFIED existing test file
  counts exactly the same as a brand-new test file -- judge by whether the test
  change exercises the behavior, NOT by whether the test file is new. The test
  files in this push are listed explicitly below; trust that list even if a
  given test diff hunk looks truncated. Tests this branch pushed earlier,
  shown under TESTS ALREADY ON THIS BRANCH and listed as TEST FILES ALREADY ON
  THIS BRANCH, count exactly like tests in this push: a change they would catch
  if reverted has a test. The changes to judge are still only those in this push.
  SPECIAL CASE: if the change touches error handling or a retry, or a background
  or scheduled job, or a call to an external API/service, hasTest is true ONLY if
  at least one of the tests exercises a failure or edge case for that change
  (a rejected/erroring call, a timeout, a duplicate/concurrent invocation, a
  malformed response) -- a test that only exercises the happy path does not
  satisfy hasTest for that change, even if a happy-path test exists.
  Which files add error handling or a retry is decided from the code, not by
  you: it is the FAILURE HANDLING FILES list in the input, read with string
  literals and comments removed. A word such as fail, error or retry in a
  string, a label, a test name, fixture data or a comment
  never makes a change error handling. A background or scheduled job or an
  external call is still judged from the diff.

Output STRICT JSON on a single line, no prose and no code fence:
{"verdict":"pass"|"block","changes":[{"summary":"...","needsTest":true,"hasTest":false}],"missing":["..."]}
Set verdict to "block" if any change has needsTest true and hasTest false.
"missing" lists the summaries of those uncovered changes.
EOF
)"

test_list_str="$test_list"; [ -n "$test_list_str" ] || test_list_str="  none"
source_list_str="$source_list"; [ -n "$source_list_str" ] || source_list_str="  none"
# The tests the branch pushed earlier (step 4b) are named apart from the push's own, so the judge
# can tell which changes it is judging (only the push's) from which tests it may count (both).
earlier_str=""
[ -n "$earlier_list" ] && earlier_str="$(printf 'TEST FILES ALREADY ON THIS BRANCH, pushed earlier (they count as tests too):\n%s' "$earlier_list")"$'\n'
# The note on how to read the subjects sits right under them, with the list of every path it rests
# on (lib/push-changes.sh, #3901). Only this first reading names changes, so the further readings,
# which judge its numbered list, do not carry it. Where the list could not be built whole and true
# (pc_paths says when: among them a push holding a copy counted as tested, which is never named to
# the judge), or the library beside this gate is older than the gate and has no note, the judge is
# shown neither, and PC_NOTE_OFF says why: every record and refusal after this carries it, and a
# pass says it too when it is a fault (PC_NOTE_FAULT).
PC_NOTE_BLOCK=""; PC_NOTE_FAULT=1
PC_NOTE_OFF="lib/push-changes.sh beside this gate is older than the gate and holds no note"
if declare -F pc_subjects_note_set >/dev/null 2>&1; then
  pc_subjects_note_set "$(printf '%s' "$modkit_list" | sed 's/^  - //')"
fi
if [ -n "$comment_list" ] && [ -n "$PC_NOTE_BLOCK" ]; then
  PC_NOTE_BLOCK=""; PC_NOTE_FAULT=0
  PC_NOTE_OFF="this push holds a file the gate does not show the judge, because its only change removes comment or blank lines"
fi
set_judge_input() {
  diff="$(printf '%s\n%s\n\n%s\n%s\n' "$t_label" "$test_diff" "$c_label" "$code_diff")"
  judge_input="$(printf 'COMMIT MESSAGES:\n%s\n%s\nTEST FILES CHANGED IN THIS PUSH, new OR modified existing -- all count as tests:\n%s\n%sSOURCE FILES CHANGED IN THIS PUSH:\n%s\nFAILURE HANDLING FILES (their added code catches, raises, branches on an error or status, or retries):\n%s\nDIFF:\n%s\n' \
  "$msgs" "$PC_NOTE_BLOCK" "$test_list_str" "$earlier_str" "$source_list_str" "$failure_files" "$diff")"
}
set_judge_input

# ---------------------------------------------------------------------------
# 6. The rest of the tests, when the first call was cut short of them (claude-config#1998).
# ---------------------------------------------------------------------------
# A cut used to end the judging: a "no test" verdict over tests the reviewer was not shown all of
# was refused as COULD NOT JUDGE, so a push whose test sat past the cut (34,407 bytes of test
# changes on 2026-10-31) could only get through one commit at a time. Now the test changes past the
# cut are split into parts, each shown to a further call beside the code the first call saw and the
# changes it found untested, and a change stays untested only if no part tests it. So a refusal
# for a missing test rests on every test change having been in front of a reviewer (L11), and
# whatever could not be shown, past TEST_PARTS_MAX parts or the deadline, or a part whose call
# failed, is still refused as could not judge, naming its files: this path refused before #1998
# and must not start letting pushes through unjudged.
#
# Per file pairs (each source file with the tests that name it) were the other way the issue named.
# They were not chosen: a test that reaches a file through another (an index, a script run by path)
# names nothing, so the pair leaves it out and the refusal rests on a test the reviewer never saw.
#
# Cost. The limit: at most 1 + TEST_PARTS_MAX calls for any push, each of at most DIFF_BUDGET bytes
# of diff, the further ones made only when the first call says untested. The issue's push, as the
# issue recorded it on 2026-10-31, carried 34,407 bytes of test changes beside more than DIFF_BUDGET
# / 2 of code, so the first call shows half the budget of each and the test bytes past that, plus up
# to PART_OVERLAP repeated, fit one further call. Measured on 2026-11-01 with the suite's stub judge
# on a push of that shape (35,072 bytes of test changes, about 31 KB of code): two calls, sent
# 60,781 and 39,788 bytes.
#
# The cap was 3 further calls until claude-config#2153, when a 436 KB batch needed 15 and four tested
# issues in it were refused as untested. It is now 40 (about 2.3 MB of test changes), read in waves
# of PARTS_AT_ONCE made at once so they fit the deadline, and no further wave starts once every
# change is found tested, so the larger cap costs only the pushes that need it. Judging such a batch
# once per merged branch, the issue's other way, was not chosen: a batch push carries no record of
# which commits came from which branch that the gate could rely on, and reading every part already
# answers for all of them.

split_diff() {
  python3 -c '
import sys
cut, limit, out = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
overlap = min(int(sys.argv[4]), limit // 4)
data = sys.stdin.buffer.read()
piece = max(limit // 2, 1)
lines = []
for l in data.splitlines(keepends=True):
    while len(l) > piece:
        lines.append(l[:piece]); l = l[piece:]
    lines.append(l)
hdr, cur = [], None
for i, l in enumerate(lines):
    if l.startswith(b"diff --git "):
        cur = i
    hdr.append(cur)
def name(h):
    rest = lines[h][len(b"diff --git "):].rstrip(b"\r\n")
    half = (len(rest) - 5) // 2
    if len(rest) == 2 * half + 5 and rest[:2] == b"a/" and rest[2 + half:5 + half] == b" b/" and rest[2:2 + half] == rest[5 + half:]:
        return rest[2:2 + half].decode("utf-8", "replace")
    w = lines[h].split()[-1].decode("utf-8", "replace")
    return w[2:] if w.startswith("b/") else w
whole = sys.argv[5] == "files"
ends = {}
last = None
for i, l in enumerate(lines):
    if l.startswith(b"diff --git "):
        last = i; ends[last] = 0
    if last is not None:
        ends[last] += len(l)
off, s = 0, len(lines)
for i, l in enumerate(lines):
    if off + len(l) > cut:
        s = i; break
    off += len(l)
back = 0
while s < len(lines) and hdr[s] is not None and s > hdr[s] + 1 and back + len(lines[s - 1]) <= overlap:
    s -= 1; back += len(lines[s])
if s < len(lines) and hdr[s] is not None and s == hdr[s] + 1:
    s = hdr[s]
NOTE = b"(this file continues from the reading before)\n"
def opening(i, repeat):
    h = hdr[i]
    if h is None or i == h:
        return [], set()
    pre, j, got = [], i - 1, 0
    while repeat and j > h and got + len(lines[j]) <= overlap:
        pre.insert(0, lines[j]); got += len(lines[j]); j -= 1
    return [lines[h], NOTE] + pre, {name(h)}
parts = []
i = s
body, files = opening(i, False)
size, real = sum(map(len, body)), 0
while i < len(lines):
    l = lines[i]
    if real and (size + len(l) > limit or (whole and i in ends and size + ends[i] > limit >= ends[i])):
        parts.append((body, files))
        body, files = opening(i, True)
        size, real = sum(map(len, body)), 0
    if l.startswith(b"diff --git "):
        files.add(name(i))
    body.append(l); size += len(l); real += 1; i += 1
if real:
    parts.append((body, files))
for n, (body, files) in enumerate(parts, 1):
    with open("%s/part.%d" % (out, n), "wb") as f:
        f.write(b"".join(body))
    with open("%s/part.%d.files" % (out, n), "w", encoding="utf-8", errors="replace") as f:
        f.write("".join(x + "\n" for x in sorted(files)))
print(len(parts))
' "$1" "$2" "$3" "$PART_OVERLAP" "${4:-}"
}

# What every call cost, summed into the PC_JUDGE_* values the record reads, so the row for the push
# carries all of its calls rather than the last one.
J_BYTES=0; J_MS=""; J_COST=""; J_START=""; J_END=""
add_call_cost() {
  # Readings made at once are added in part order, not the order they ended, so the end kept is the
  # latest seen and the start the earliest.
  case "$PC_JUDGE_START" in ''|*[!0-9]*) ;; *) { [ -z "$J_START" ] || [ "$PC_JUDGE_START" -lt "$J_START" ]; } && J_START="$PC_JUDGE_START" ;; esac
  case "$PC_JUDGE_END" in ''|*[!0-9]*) ;; *) { [ -z "$J_END" ] || [ "$PC_JUDGE_END" -gt "$J_END" ]; } && J_END="$PC_JUDGE_END" ;; esac
  J_BYTES=$(( J_BYTES + ${PC_JUDGE_BYTES:-0} ))
  case "$PC_JUDGE_MS" in ''|*[!0-9]*) ;; *) J_MS=$(( ${J_MS:-0} + PC_JUDGE_MS )) ;; esac
  case "$PC_JUDGE_COST" in ''|*[!0-9.eE-]*) ;; *) J_COST="$(awk -v a="${J_COST:-0}" -v b="$PC_JUDGE_COST" 'BEGIN { printf "%.6f", a + b }')" ;; esac
}
use_call_costs() {
  PC_JUDGE_MODEL="$JUDGE_MODEL"; PC_JUDGE_START="$J_START"; PC_JUDGE_END="$J_END"
  PC_JUDGE_BYTES="$J_BYTES"; PC_JUDGE_MS="$J_MS"; PC_JUDGE_COST="$J_COST"
}

# Read outside a command substitution: macOS bash 3.2 refuses a quoted heredoc inside one the day
# its body gains an unpaired apostrophe (#1690).
PART_RUBRIC=""
IFS= read -r -d '' PART_RUBRIC <<'EOF' || true
You are a further reader for a strict test-coverage gate on a git push. The push's test changes
were too large to show in one reading. A first reader was shown the code being pushed and the
first part of the test changes, and found that the numbered changes listed in the input have no
test in that part. You are shown the code again and ANOTHER part of the push's test changes, one
the first reader was not shown in full.

For each numbered change, decide whether THESE test changes add or modify a test that would fail if
that specific change were reverted or broken. A MODIFIED existing test counts exactly the same as a
brand-new test. Test changes under TESTS ALREADY ON THIS BRANCH were pushed earlier on this
branch and count exactly the same as the push's own. Judge only the numbered changes, and only
from the test changes shown to you.
SPECIAL CASE: if the change touches error handling or a retry, or a background or scheduled job, or
a call to an external API/service, it is covered ONLY if these test changes exercise a failure or
edge case for it (a rejected/erroring call, a timeout, a duplicate/concurrent invocation, a
malformed response). Which files add error handling or a retry is the FAILURE HANDLING FILES list
in the input, decided from the code; a word such as fail, error or retry in a string, a label, a
test name, fixture data or a comment never makes a change error handling.

Output STRICT JSON on a single line, no prose and no code fence:
{"covered":[1,3]}
"covered" lists the numbers of the changes these test changes cover, and is [] when they cover none.
EOF

# Sets RT_STATE to pass (every change found tested), block (every part read, some change in none of
# them) or cantjudge (stopped before every part was read, RT_WHY saying why and RT_UNSEEN naming the
# test files no reading was shown in full), RT_MISSING to the changes still untested, one per line,
# and RT_READINGS to the readings made, the first call and every try included. For cantjudge,
# RT_CAUSE says which kind of stop it was, since each needs different advice (#3327): unreadable (a
# reading asked READ_TRIES times never answered readably), notime (one unreadable with no time left
# to ask again), failed (a reading that timed out or could not start, which is not asked again),
# time (no time to start the next wave), cap (more parts than TEST_PARTS_MAX) or split (the gate's
# own scratch work failed). $1 = the first call's missing changes, one per line.
judge_rest_of_tests() {
  local dir n k i left t nums part_in list obj answer covered x
  local -a miss=()
  RT_STATE=cantjudge; RT_WHY=""; RT_CAUSE=""; RT_UNSEEN=""; RT_MISSING="$1"; RT_READINGS=1
  i=0
  while IFS= read -r x; do [ -n "$x" ] || continue; i=$((i+1)); miss[i]="$x"; nums="${nums:+$nums }$i"; done <<MISSING_EOF
$1
MISSING_EOF
  dir="$(mktemp -d)" || { RT_CAUSE=split; RT_WHY="the gate could not make a scratch directory to split the test changes in"; RT_UNSEEN="$tests_cut"; return 0; }
  n="$(printf '%s' "$diff_tests" | split_diff "$t_budget" "$(( DIFF_BUDGET - ${#code_diff} ))" "$dir" 2>/dev/null)"
  if ! [ "$n" -ge 1 ] 2>/dev/null; then
    rm -rf "$dir"; RT_CAUSE=split; RT_WHY="the gate could not split the rest of the test changes into parts"; RT_UNSEEN="$tests_cut"; return 0
  fi
  # The parts are read in waves of up to PARTS_AT_ONCE readings made at once (#2153), each in its
  # own subshell writing what it got to files in $dir, since a background call cannot set this
  # shell's variables. A wave is started only inside the cap and with PART_MIN_SECONDS left, and
  # every reading in it is given at most the time that is left, so the wave ends by the deadline.
  # A reading whose answer could not be read (not JSON, an error envelope, nothing returned, no list
  # of covered changes, or no result file left at all) is asked again with the rest of its wave's
  # such readings, up to READ_TRIES times in all and only while PART_MIN_SECONDS are left (#3327);
  # one still unreadable after that ends the judging as unreadable, or as notime when the clock
  # stopped the asking, and its part counts as unseen. A reading that timed out, found no claude to
  # run or could not start is not asked again, since it would only fail the same way: its part
  # counts as unseen at once and the judging ends with its wave, as failed (RT_CAUSE) unless an
  # unreadable reading of that wave also ran out of tries or time. No change left untested, nothing
  # is asked again.
  local last j fj p pids failed covered_all meta todo again tries how why
  local -a part_err=()
  failed=""
  k=1
  while [ "$k" -le "$n" ] && [ -n "$nums" ]; do
    if [ "$k" -gt "$TEST_PARTS_MAX" ]; then
      RT_CAUSE=cap
      RT_WHY="the test changes needed $((n + 1)) readings and the gate makes at most $((TEST_PARTS_MAX + 1)) for one push"; break
    fi
    left=$(( TESTS_DEADLINE - $(gate_clock) ))
    if [ "$left" -lt "$PART_MIN_SECONDS" ]; then
      RT_CAUSE=time
      RT_WHY="it ran out of time: $(gate_clock) seconds had gone and the hook must finish inside 120"; break
    fi
    t=$JUDGE_TIMEOUT; [ "$left" -lt "$t" ] && t=$left
    last=$(( k + PARTS_AT_ONCE - 1 ))
    [ "$last" -gt "$n" ] && last=$n
    [ "$last" -gt "$TEST_PARTS_MAX" ] && last=$TEST_PARTS_MAX
    todo=""
    j=$k
    while [ "$j" -le "$last" ]; do todo="$todo $j"; j=$((j + 1)); done
    covered_all=" "
    tries=1
    while :; do
      list=""
      for x in $nums; do list="${list}${x}. ${miss[x]}"$'\n'; done
      pids=""
      for j in $todo; do
        # A try's results replace the last try's, so a reading that dies leaves no stale answer.
        rm -f "$dir/obj.$j" "$dir/err.$j" "$dir/meta.$j" "$dir/rc.$j"
        part_in="$(printf 'COMMIT MESSAGES:\n%s\n\nCHANGES THE FIRST READER FOUND NO TEST FOR:\n%s\nFAILURE HANDLING FILES (their added code catches, raises, branches on an error or status, or retries):\n%s\n\n%s\n%s\n\nMORE TEST FILE CHANGES (reading %s of %s of the test changes the first reader was not shown in full):\n%s\n' \
          "$msgs" "$list" "$failure_files" "$c_label" "$code_diff" "$j" "$n" "$(cat "$dir/part.$j")")"
        (
          if pc_judge "$JUDGE_MODEL" "$t" "$PART_RUBRIC" "$part_in"; then rc=0; else rc=1; fi
          printf '%s' "$PC_JUDGE_OBJ" > "$dir/obj.$j"
          printf '%s' "$PC_JUDGE_ERR" > "$dir/err.$j"
          printf '%s|%s|%s|%s|%s\n' "$PC_JUDGE_START" "$PC_JUDGE_END" "$PC_JUDGE_BYTES" "$PC_JUDGE_MS" "$PC_JUDGE_COST" > "$dir/meta.$j"
          printf '%s' "$rc" > "$dir/rc.$j"
        ) >/dev/null 2>&1 &
        pids="$pids $!"
      done
      for p in $pids; do wait "$p" 2>/dev/null || :; done
      # The results, in part order, so the first failure named is the earliest part's.
      again=""
      for j in $todo; do
        RT_READINGS=$((RT_READINGS + 1))
        meta=""; [ -f "$dir/meta.$j" ] && IFS= read -r meta < "$dir/meta.$j"
        # Split on a pipe, never a tab: a tab is whitespace to IFS, so empty fields would collapse.
        IFS='|' read -r PC_JUDGE_START PC_JUDGE_END PC_JUDGE_BYTES PC_JUDGE_MS PC_JUDGE_COST <<META_EOF
$meta
META_EOF
        add_call_cost
        if [ "$(cat "$dir/rc.$j" 2>/dev/null)" != 0 ]; then
          PC_JUDGE_ERR="$(cat "$dir/err.$j" 2>/dev/null)"
          [ -n "$PC_JUDGE_ERR" ] || PC_JUDGE_ERR="the reading left no result behind"
          part_err[j]="$PC_JUDGE_ERR"
          # Asked again only for the failures first_reading asks again for, and a reading that left
          # nothing behind; a timeout or a missing claude would only fail the same way again.
          case "$PC_JUDGE_ERR" in
            "judge verdict was not readable JSON"|"judge returned an error envelope"|"judge unreachable"*|"the reading left no result behind")
              again="$again $j" ;;
            *) failed="$failed $j"; [ -n "$RT_WHY" ] || { RT_CAUSE=failed; RT_WHY="reading $j of the rest failed: $PC_JUDGE_ERR"; } ;;
          esac
          continue
        fi
        PC_JUDGE_OBJ="$(cat "$dir/obj.$j" 2>/dev/null)"
        answer="$(printf '%s' "$PC_JUDGE_OBJ" | python3 -c '
import sys, json
sys.stdout.reconfigure(errors="replace")
try:
    obj = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    cov = obj.get("covered")
    if not isinstance(cov, list) or any(isinstance(x, bool) or not isinstance(x, int) for x in cov):
        print("ERR")
    else:
        print("OK " + " ".join(str(x) for x in cov))
except Exception:
    print("ERR")
' 2>/dev/null)"
        case "$answer" in
          OK*) covered_all="${covered_all}${answer#OK} " ;;
          *) part_err[j]="it answered without a list of covered changes, so its answer could not be read"
             again="$again $j" ;;
        esac
      done
      local still=""
      for x in $nums; do case "$covered_all" in *" $x "*) ;; *) still="${still:+$still }$x" ;; esac; done
      nums="$still"
      todo="$again"
      # Nothing left to ask, or every change already found tested by the readings that answered.
      { [ -n "$todo" ] && [ -n "$nums" ]; } || { todo=""; break; }
      [ "$tries" -lt "$READ_TRIES" ] || { RT_CAUSE=unreadable; break; }
      left=$(( TESTS_DEADLINE - $(gate_clock) ))
      [ "$left" -ge "$PART_MIN_SECONDS" ] || { RT_CAUSE=notime; break; }
      t=$JUDGE_TIMEOUT; [ "$left" -lt "$t" ] && t=$left
      tries=$((tries + 1))
    done
    if [ -n "$todo" ]; then
      failed="$failed $todo"
      fj="${todo# }"; fj="${fj%% *}"
      how="time"; [ "$tries" -gt 1 ] && how="times"
      case "$todo" in
        " $fj") why="reading $fj of the rest was asked $tries $how and never answered in a form the gate could read: ${part_err[fj]}" ;;
        *) why="readings$todo of the rest were each asked $tries $how and never answered in a form the gate could read (reading $fj: ${part_err[fj]})" ;;
      esac
      [ "$RT_CAUSE" = notime ] && why="$why; there was no time to ask again: $(gate_clock) seconds had gone and the hook must finish inside 120"
      RT_WHY="${RT_WHY:+$RT_WHY, and }$why"
    fi
    k=$((last + 1))
    [ -z "$RT_WHY" ] || break
  done
  RT_MISSING=""
  for x in $nums; do RT_MISSING="${RT_MISSING}  - ${miss[x]}"$'\n'; done
  if [ -z "$nums" ]; then
    RT_STATE=pass
  elif [ -z "$RT_WHY" ]; then
    RT_STATE=block
  else
    # Unseen: the parts whose reading failed, and every part no reading was started for.
    RT_UNSEEN="$( { for i in $failed; do cat "$dir/part.$i.files"; done; i=$k; while [ "$i" -le "$n" ]; do cat "$dir/part.$i.files"; i=$((i + 1)); done; } | awk 'NF && !seen[$0]++' | tr '\n' ' ')"
    RT_UNSEEN="${RT_UNSEEN% }"
    [ -n "$RT_UNSEEN" ] || RT_UNSEEN="$tests_cut"
  fi
  rm -rf "$dir"
  return 0
}

# One isolated model call, shared with the simplify gate (lib/push-changes.sh, which carries the
# measurement behind its flags). It names a judge that was missing, timed out (they have different
# fixes from one that is down), returned nothing, an error envelope or no JSON object, and this gate
# fails open on each, saying which.
#
# It keeps to the hook's deadline like the further readings (claude-config#2249): everything above,
# the failure handling scan of a large push most of all, takes time before it starts, and a call
# given the full JUDGE_TIMEOUT that late ran past the 120 second hook limit, so the hook was killed
# and the push refused with no reason. So it is not started with less than PART_MIN_SECONDS left,
# its timeout is what is left when that is shorter, and a call that ran to that SHORTENED limit is
# refused as could not judge. Each changed outcome is a refusal where the old one was a kill or a
# call answering in the hook's last seconds; a full length call that fails still fails open. Every
# number in this paragraph is a setting, not measured.
# What the gate reads, said in every could not judge refusal, because the advice it gave before
# #3327, to push fewer commits, did nothing: pc_resolve reads from where the CHECKED OUT commit
# leaves its base up to that commit, whatever commits the push command names, and a branch whose in
# between commits are red cannot be pushed one at a time past the whole repository scanners anyway.
range_note() {
  local after=""
  [ -n "${PC_PASSED:-}" ] && after=" after those it passed on an earlier push"
  printf 'The gate reads every commit the checked out commit adds to %s%s, whichever commits\nthe push command names, so pushing one commit at a time does not make it read less.\n' "${PC_BASE:-its base}" "$after"
}
first_cut() {   # $1 = why the reading was not made or not finished
  refuse cantjudge "$1" "${2:-}" <<REFUSAL
PUSH BLOCKED: the test gate could not judge this push.

$1, so the reviewer never answered. A gate that could not read the push does
not approve it. Nothing in the push needs to change for this: how long the gate takes
depends on how busy the Mac is, so send the same push again, when fewer test suites are
running if you can.
$(range_note)
$(widened_note; merge_note; stacked_note; passed_note; branch_note; modkit_note; comment_note)
OVERRIDE: if you have checked that every change in this push IS tested, re-run with:
    SKIP_TEST_CHECK=1 <your original git push command>
BEFORE overriding you MUST explain to the user, in plain non-technical
language, WHY skipping is legitimate here so they can judge whether it
makes sense. Never override silently.
REFUSAL
}
judge_code() {
first_left=$(( TESTS_DEADLINE - $(gate_clock) ))
first_t=$JUDGE_TIMEOUT; [ "$first_left" -lt "$first_t" ] && first_t=$first_left
if [ "$first_left" -lt "$PART_MIN_SECONDS" ]; then
  first_cut "The gate ran out of time before its first reading: $(gate_clock) seconds had gone reading the push, and the hook must finish inside 120"
fi
# The first reading, asked again while its answer could not be read (no single JSON object, an
# error envelope, or nothing at all), up to READ_TRIES times in all and only with PART_MIN_SECONDS
# left (#3327). A reading that timed out is not asked again: the deadline checks below decide it.
# Every try but the last is added to the record's cost here; first_t and first_left are the last
# try's, which the deadline checks read.
FIRST_TRIES=0
first_reading() {
  while :; do
    FIRST_TRIES=$((FIRST_TRIES + 1))
    pc_judge "$JUDGE_MODEL" "$first_t" "$RUBRIC" "$judge_input" && return 0
    case "$PC_JUDGE_ERR" in
      "judge verdict was not readable JSON"|"judge returned an error envelope"|"judge unreachable"*) ;;
      *) return 1 ;;
    esac
    [ "$FIRST_TRIES" -lt "$READ_TRIES" ] || return 1
    first_left=$(( TESTS_DEADLINE - $(gate_clock) ))
    [ "$first_left" -ge "$PART_MIN_SECONDS" ] || return 1
    add_call_cost
    first_t=$JUDGE_TIMEOUT; [ "$first_left" -lt "$first_t" ] && first_t=$first_left
  done
}
if ! first_reading; then
  # The last try's own times, before the record's sum over every try replaces them.
  last_start="$PC_JUDGE_START"; last_end="$PC_JUDGE_END"
  if [ "$FIRST_TRIES" -gt 1 ]; then
    add_call_cost; use_call_costs
    PC_JUDGE_ERR="$PC_JUDGE_ERR, asked $FIRST_TRIES times"
  fi
  if [ "$first_t" -lt "$JUDGE_TIMEOUT" ]; then
    case "$PC_JUDGE_ERR" in
      "judge timed out"*) first_cut "The first reading was cut short at the gate's deadline: it started ${first_left} seconds before it, short of the ${JUDGE_TIMEOUT} a reading may take, and the hook must finish inside 120" judged ;;
    esac
    if [ -n "$last_start" ] && [ -n "$last_end" ] && [ $(( last_end - last_start )) -ge "$first_t" ]; then
      first_cut "The first reading ran to the gate's deadline without an answer ($PC_JUDGE_ERR), and the hook must finish inside 120" judged
    fi
  fi
  fail_open "$PC_JUDGE_ERR" judged
fi
add_call_cost
if [ "$FIRST_TRIES" -gt 1 ]; then use_call_costs; fi

verdict="$(printf '%s' "$PC_JUDGE_OBJ" | python3 -c '
import sys, json
sys.stdout.reconfigure(errors="replace")
try:
    obj = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    missing = obj.get("missing") or []
    if obj.get("verdict") == "block" and missing:
        print("BLOCK")
        for x in missing:
            print("  - " + str(x))
    else:
        print("PASS")
except Exception:
    print("ERR_VERDICT")
' 2>/dev/null)"

case "$verdict" in
  BLOCK*)
    missing_detail="$(printf '%s\n' "$verdict" | sed '1d; s/^  - //' | paste -sd '|' -)"
    missing_shown="$(printf '%s\n' "$verdict" | sed '1d')"
    parts_note=""
    # A "no test" verdict over test changes the reviewer could not see all of is not a finding
    # that tests are missing: a test past the cut reads to it exactly like no test (#723, L11). So
    # the rest of the tests is read in further calls (#1998, step 6 above). What those calls could
    # not read is refused as COULD NOT JUDGE, naming its files, rather than waved through: a gate
    # that could not read the push does not approve it (L42). A reading that could not be read was
    # first asked again (#3327), and the refusal's advice depends on why the gate stopped.
    if [ -n "$tests_cut" ]; then
      judge_rest_of_tests "$(printf '%s\n' "$verdict" | sed '1d; s/^  - //')"
      use_call_costs
      missing_detail="$(printf '%s' "$RT_MISSING" | sed 's/^  - //' | paste -sd '|' -)"
      missing_shown="${RT_MISSING%$'\n'}"
      case "$RT_STATE" in
        pass) allow pass "test changes read in $RT_READINGS readings" judged ;;
        block) parts_note="The push's test changes ($t_len bytes) were too many for one reading, so the
reviewer read them in $RT_READINGS parts, every byte of them, and no part held a test
for the changes above."$'\n\n' ;;
        *)
      # Earlier tests are read whatever the push's size (#2153), so a smaller push does not make
      # them fit, and the cap's advice below would not work alone; say so. Only for the cap
      # (#3333): the other stops are the reviewer, the clock or the gate's own scratch work, which
      # splitting the branch does not get past, and the same push sent again can.
      earlier_fit=""
      [ "$RT_CAUSE" = cap ] && [ "${#EARLIER_TESTS[@]}" -gt 0 ] && earlier_fit="The tests this branch pushed earlier are read with every push of it, so a smaller
push does not make them smaller; if they alone are too many, split the branch."$'\n'
      # What to do, by why the gate stopped (#3327). Only the cap is about the push's size; the rest
      # are the reviewer or the clock, which the same push sent again can get past.
      case "$RT_CAUSE" in
        cap) rt_advice="The branch's test changes are more than the gate reads for one push. Move a self
contained part of the work to its own branch cut from ${PC_BASE:-its base} and push that first." ;;
        time|notime) rt_advice="Nothing in the push needs to change for this: how long the readings take depends on
how busy the Mac is, so send the same push again, when fewer test suites are running if you can." ;;
        split) rt_advice="That was the gate's own scratch work failing, not a finding about the push. Nothing
in it needs to change: send the same push again." ;;
        failed) rt_advice="A reading failed rather than answered, for the reason above, which is not a finding
about the push. Nothing in it needs to change: once that reason is cleared, send the same push again." ;;
        *) rt_advice="This was the reviewer failing to answer, not a finding about the push. Nothing in it
needs to change: send the same push again, and every reading is asked afresh." ;;
      esac
      refuse cantjudge "$RT_WHY; called untested: $missing_detail" judged <<REFUSAL
PUSH BLOCKED: the test gate could not judge this push in full.

The reviewer said these changes have no test:
$missing_shown

The push's test changes are $t_len bytes, too many for one reading. The first reading
was shown $t_budget bytes of them and the rest was split into further readings, but
the gate stopped after $RT_READINGS readings, because
$RT_WHY.
These test files were not shown in full to any reading that answered:
    $RT_UNSEEN
A test in one of them reads to the reviewer exactly like no test, so this is not a
finding that tests are missing.
$rt_advice
$(range_note)
${earlier_fit}$(widened_note; merge_note; stacked_note; passed_note; branch_note; modkit_note; comment_note)
OVERRIDE: if you have checked that each change named above IS tested, re-run with:
    SKIP_TEST_CHECK=1 <your original git push command>
BEFORE overriding you MUST explain to the user, in plain non-technical
language, WHY skipping is legitimate here so they can judge whether it
makes sense. Never override silently.
REFUSAL
          ;;
      esac
    fi
    refuse block "$missing_detail" judged <<REFUSAL
PUSH BLOCKED: some changes in this push have no test covering them.

Distinct changes still needing a test:
$missing_shown

${parts_note}Add a test for each, then push again.
$(widened_note; merge_note; stacked_note; passed_note; branch_note; modkit_note; comment_note)
OVERRIDE: if the gate is wrong (the change is genuinely test-exempt,
or an existing test already covers it), re-run with:
    SKIP_TEST_CHECK=1 <your original git push command>
BEFORE overriding you MUST explain to the user, in plain non-technical
language, WHY skipping is legitimate here so they can judge whether it
makes sense. Never override silently.
REFUSAL
    ;;
  PASS)
    allow pass "" judged
    ;;
  ERR_VERDICT|"")
    # The judge answered a JSON object this gate could not read, or this parser itself threw.
    fail_open "judge verdict was not readable JSON" judged
    ;;
  *)
    fail_open "judge returned an unrecognized verdict" judged
    ;;
esac
}

if [ "$c_len" -le "$c_budget" ]; then
  judge_code
fi

part_files() {
  local names
  names="$(tr '\n' ' ' < "$CP_DIR/part.$1.files")"
  printf '%s' "${names% }"
}
only_in_part() {
  local line
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    grep -Fxq -- "${line#  - }" "$CP_DIR/part.$CP_I.files" && printf '%s\n' "$line"
  done <<LIST_EOF
$1
LIST_EOF
}
leave_part() {
  local state="$1" why="$2" judged="$3" readings=${FIRST_TRIES:-0}
  [ -z "${RT_READINGS:-}" ] || readings=$(( readings + RT_READINGS - 1 ))
  printf '%s\n' "$readings" > "$CP_DIR/readings.$CP_I"
  printf '%s|%s|%s|%s|%s\n' "${PC_JUDGE_START:-}" "${PC_JUDGE_END:-}" "${PC_JUDGE_BYTES:-0}" "${PC_JUDGE_MS:-}" "${PC_JUDGE_COST:-}" > "$CP_DIR/meta.$CP_I"
  printf '%s' "$why" > "$CP_DIR/why.$CP_I"
  printf '%s' "$judged" > "$CP_DIR/judged.$CP_I"
  printf '%s' "$state" > "$CP_DIR/state.$CP_I"
  exit 0
}
judge_code_part() {
  CP_I="$1"
  local wave_size="$2"
  code_diff="$(cat "$CP_DIR/part.$CP_I")"
  c_label="THE REST OF THE DIFF (everything that is not a test file; part $CP_I of $code_parts: the code this push changes is too large for one reading, so the gate shows it to $code_parts reviewers, a part each, and this part holds changes to $(part_files "$CP_I"). Judge only the changes shown in this part: a change that the commit messages or the lists above name and this part does not show is judged by the reviewer who is shown it):"
  source_list_str="$(only_in_part "$source_list")"
  [ -n "$source_list_str" ] || source_list_str="  none"
  failure_files="$(only_in_part "$failure_files")"
  [ -n "$failure_files" ] || failure_files="  none: no file in this part adds error handling or retry code"
  set_judge_input
  PARTS_AT_ONCE=$(( PARTS_AT_ONCE / wave_size )); [ "$PARTS_AT_ONCE" -ge 1 ] || PARTS_AT_ONCE=1
  RT_READINGS=""; RT_WHY=""; RT_UNSEEN=""; missing_shown=""
  allow() { leave_part pass "" "${3:-}"; }
  refuse() {
    cat > /dev/null
    printf '%s' "$missing_shown" > "$CP_DIR/missing.$CP_I"
    printf '%s' "$RT_UNSEEN" > "$CP_DIR/unseen.$CP_I"
    leave_part "$1" "${RT_WHY:-${2:-}}" "${3:-}"
  }
  fail_open() {
    case "$1" in
      "judge timed out"*) leave_part cantjudge "its reading had no answer in time ($1)" "${2:-}" ;;
      *) leave_part failopen "$1" "${2:-}" ;;
    esac
  }
  judge_code
}
refuse_unread() {
  local stopped="$1" advice="$2" missing="$3" judged="$4"
  refuse cantjudge "$(printf '%s' "$stopped" | tr '\n' ' ')" "$judged" <<REFUSAL
PUSH BLOCKED: the test gate could not judge this push in full.

The code this push changes is $c_len bytes, more than one reading holds beside the tests, so
the gate reads it in parts, source files first, each part beside the tests. It stopped short:
$stopped
The changes in the files named above were in front of no reading that finished, so they were
not judged. A gate that could not read the push does not approve it.
$( [ -z "$missing" ] || printf 'In the parts it did read, the reviewer said these changes have no test:\n%s\n' "$missing" )
$advice
$(range_note)
$(widened_note; merge_note; stacked_note; passed_note; branch_note; modkit_note; comment_note)
OVERRIDE: if you have checked that every change in this push IS tested, re-run with:
    SKIP_TEST_CHECK=1 <your original git push command>
BEFORE overriding you MUST explain to the user, in plain non-technical
language, WHY skipping is legitimate here so they can judge whether it
makes sense. Never override silently.
REFUSAL
}

CP_DIR="$(mktemp -d)" || CP_DIR=""
code_parts=0
[ -z "$CP_DIR" ] || code_parts="$(printf '%s' "$diff_code" | split_diff 0 "$c_budget" "$CP_DIR" files 2>/dev/null)"
if ! [ "$code_parts" -ge 1 ] 2>/dev/null; then
  [ -z "$CP_DIR" ] || rm -rf "$CP_DIR"
  refuse_unread "  - every file of this push that is not a test: the gate could not split the code into parts" \
    "That was the gate's own scratch work failing, not a finding about the push. Nothing in it
needs to change: send the same push again." "" ""
fi
files_of_parts() {
  local i="$1" names count shown
  names="$(while [ "$i" -le "$2" ]; do cat "$CP_DIR/part.$i.files"; i=$((i + 1)); done | awk 'NF && !seen[$0]++')"
  count="$(printf '%s\n' "$names" | awk 'NF { n++ } END { print n + 0 }')"
  shown="$(printf '%s\n' "$names" | head -n "$FILES_NAMED_MAX" | tr '\n' ' ')"
  shown="${shown% }"
  [ "$count" -le "$FILES_NAMED_MAX" ] || shown="$shown and $(( count - FILES_NAMED_MAX )) more"
  printf '%s' "$shown"
}
if [ "$code_parts" -gt "$CODE_PARTS_MAX" ]; then
  past_cap="$(files_of_parts "$((CODE_PARTS_MAX + 1))" "$code_parts")"
  rm -rf "$CP_DIR"
  refuse_unread "  - the code needs $code_parts readings and the gate makes at most $CODE_PARTS_MAX of them for one push, so it made none. Past that many readings: $past_cap" \
    "The branch changes more code than the gate reads for one push. Move a self contained part
of the work to its own branch cut from ${PC_BASE:-its base} and push that first." "" ""
fi

i=1
while [ "$i" -le "$code_parts" ]; do
  [ $(( TESTS_DEADLINE - $(gate_clock) )) -ge "$PART_MIN_SECONDS" ] || break
  wave_last=$(( i + PARTS_AT_ONCE - 1 )); [ "$wave_last" -le "$code_parts" ] || wave_last=$code_parts
  wave_size=$(( wave_last - i + 1 ))
  wave_pids=""
  while [ "$i" -le "$wave_last" ]; do
    ( judge_code_part "$i" "$wave_size" ) >/dev/null 2>&1 &
    wave_pids="$wave_pids $!"
    i=$((i + 1))
  done
  for p in $wave_pids; do wait "$p" 2>/dev/null || :; done
done
parts_started=$(( i - 1 ))

J_BYTES=0; J_MS=""; J_COST=""; J_START=""; J_END=""
parts_readings=0; parts_judged=""; parts_failopen=0; parts_stopped=""; parts_missing=""; parts_first_why=""
if [ "$parts_started" -lt "$code_parts" ]; then
  parts_stopped="  - parts $((parts_started + 1)) to $code_parts of $code_parts ($(files_of_parts "$((parts_started + 1))" "$code_parts")): the gate ran out of time before their wave started, $(gate_clock) seconds having gone and the hook having to finish inside 120"$'\n'
  parts_first_why="the gate ran out of time before a wave of the code was read"
fi
i=1
while [ "$i" -le "$parts_started" ]; do
  part_state="$(cat "$CP_DIR/state.$i" 2>/dev/null)"
  part_why="$(cat "$CP_DIR/why.$i" 2>/dev/null)"
  [ "$(cat "$CP_DIR/judged.$i" 2>/dev/null)" = judged ] && parts_judged=judged
  part_meta=""; [ -f "$CP_DIR/meta.$i" ] && IFS= read -r part_meta < "$CP_DIR/meta.$i"
  IFS='|' read -r PC_JUDGE_START PC_JUDGE_END PC_JUDGE_BYTES PC_JUDGE_MS PC_JUDGE_COST <<META_EOF
$part_meta
META_EOF
  add_call_cost
  part_readings="$(cat "$CP_DIR/readings.$i" 2>/dev/null)"
  case "$part_readings" in ''|*[!0-9]*) part_readings=0 ;; esac
  parts_readings=$(( parts_readings + part_readings ))
  part_missing="$(cat "$CP_DIR/missing.$i" 2>/dev/null)"
  [ -z "$part_missing" ] || parts_missing="${parts_missing}${part_missing}"$'\n'
  [ "$part_state" != block ] || [ -n "$part_missing" ] || { part_state=""; part_why="its reading called a change untested and left no list of which"; }
  case "$part_state" in
    pass|block) ;;
    *)
      [ "$part_state" = failopen ] && parts_failopen=$(( parts_failopen + 1 ))
      [ -n "$part_state$part_why" ] || part_why="its reading left no result behind"
      part_unseen="$(cat "$CP_DIR/unseen.$i" 2>/dev/null)"
      parts_stopped="${parts_stopped}  - part $i of $code_parts ($(part_files "$i")): ${part_why}${part_unseen:+; test files not shown in full to a reading that answered beside it: $part_unseen}"$'\n'
      [ -n "$parts_first_why" ] || parts_first_why="$part_why" ;;
  esac
  i=$((i + 1))
done
rm -rf "$CP_DIR"
use_call_costs
parts_missing="$(printf '%s' "$parts_missing" | awk 'NF && !seen[$0]++')"

if [ "$parts_failopen" -eq "$code_parts" ]; then
  fail_open "$parts_first_why" "$parts_judged"
fi
if [ -n "$parts_stopped" ]; then
  parts_advice="Nothing in the push needs to change for a reading that failed or ran out of time: send the
same push again, when fewer test suites are running if you can, and every part is read afresh."
  case "$parts_stopped" in *"and the gate makes at most"*) parts_advice="The branch's test changes are more than the gate reads beside one part of the code. Move a
self contained part of the work to its own branch cut from ${PC_BASE:-its base} and push that first." ;; esac
  refuse_unread "${parts_stopped%$'\n'}" "$parts_advice" "$parts_missing" "$parts_judged"
fi
if [ -n "$parts_missing" ]; then
  refuse block "$(printf '%s\n' "$parts_missing" | sed 's/^  - //' | paste -sd '|' -)" judged <<REFUSAL
PUSH BLOCKED: some changes in this push have no test covering them.

Distinct changes still needing a test:
$parts_missing

The code this push changes ($c_len bytes) is more than one reading holds beside the tests, so the
reviewer read it in $code_parts parts, source files first, every byte of it, each part beside the
tests. A change that reaches across two parts can be listed twice above.

Add a test for each, then push again.
$(widened_note; merge_note; stacked_note; passed_note; branch_note; modkit_note; comment_note)
OVERRIDE: if the gate is wrong (the change is genuinely test-exempt,
or an existing test already covers it), re-run with:
    SKIP_TEST_CHECK=1 <your original git push command>
BEFORE overriding you MUST explain to the user, in plain non-technical
language, WHY skipping is legitimate here so they can judge whether it
makes sense. Never override silently.
REFUSAL
fi
allow pass "code read in $code_parts parts, $parts_readings readings" judged
