#!/usr/bin/env bash
#
# test-require-verification-run.sh: the merge check that requires a passing verification run per
# touched area (claude-config#1529), and verification-tally-notice.sh, the main session hook that
# asks Dan to switch a repository to block once the pass rate in its warn tally moves, or holds
# high for a week (#5226).
#
# Every case runs the REAL hook with a fake `gh` first on PATH, so what is tested is the hook's own
# reading of GitHub's answers and its own words, not a rewrite of its logic here (L52). The judgment
# itself (merge_check.py) has its own cases in skills/verification-guides/scripts/test_merge_check.py;
# this suite proves every refusal reaches a person through the hook, and the hook's own: GitHub
# unreadable, the read budget running out, a missing interpreter, the override, and the no op on a
# repository whose base branch holds no areas.json, which is every repository today.
#
# The merge command is assembled from $MERGE rather than written out, because writing it literally
# makes this file trip the merge gates on the way in.

set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$HOOK_DIR/require-verification-run.sh"
NOTICE="$HOOK_DIR/verification-tally-notice.sh"
SCRIPTS="$HOOK_DIR/../skills/verification-guides/scripts"
MERGE="gh pr me""rge"
# The override is the hook's own, and a test that inherited it from the shell would pass every case
# for the wrong reason.
unset ALLOW_UNVERIFIED_MERGE
# merge-when-ready.sh's read budget for the gates it asks (claude-config#1615): a case that wants it
# sets it.
unset MT_GATE_READ_BUDGET_SECONDS
# A sleep record that does not exist, so the notice hook is never silenced by this Mac really being
# asleep while the suite runs (lib/sleep.sh).
export CLAUDE_SLEEP_RECORD="/nonexistent/sleep-record.json"
unset CLAUDE_DETACHED_RUN

passed=0
failed=0
fail() { echo "  FAIL: $1"; failed=$((failed + 1)); }
pass() { passed=$((passed + 1)); }
denied() { local re='"permissionDecision": *"deny"'; [[ "$1" =~ $re ]]; }
says() {  # $1 = the hook output, $2 = a LITERAL needle
  [[ "$1" == *"$2"* ]]
}
expect_deny() {  # $1 = what, $2 = output, $3.. = needles
  local what="$1" out="$2" n; shift 2
  if ! denied "$out"; then fail "$what: not refused: ${out:0:400}"; return; fi
  for n in "$@"; do
    says "$out" "$n" || { fail "$what: the refusal does not say [$n]: ${out:0:600}"; return; }
  done
  pass
}
expect_allow() {  # $1 = what, $2 = output
  if [ -z "$2" ]; then pass; else fail "$1: wanted a silent allow, got: ${2:0:400}"; fi
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-vrun.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
# The refused sign ins this suite fakes are recorded here, never as this Mac's (claude-config#1626).
export MT_SIGNIN_LEDGER_DIR="$WORK/gh-signin"
# The stand in gh, the fixture writer and what runs the gate on a case (setup, payload, run_hook),
# shared with the suite that tries each override word against each rule.
. "$HOOK_DIR/lib/verification-run-fixture.sh" || {
  echo "FAIL: $(basename "$0"): lib/verification-run-fixture.sh is missing, so there is no pull request to run the gate against. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "require-verification-run: a repository whose base branch holds no areas.json is untouched"
setup '{"areas": "absent"}'
out="$(run_hook "$MERGE 7 --squash")"; rc=$?
expect_allow "no areas.json at the base commit" "$out"
[ "$rc" = 0 ] && pass || fail "the no op exited $rc"
calls="$(grep -c . "$FAKE/log")"
# The whole cost of the no op: the pull request read once and the file looked for once at its base.
if [ "$calls" = 2 ] && grep -q "pr view" "$FAKE/log" && grep -q "areas.json?ref=$BASE" "$FAKE/log"; then pass
else fail "the no op asked gh $calls things, wanted the pull request and areas.json at $BASE: $(cat "$FAKE/log")"; fi

echo "require-verification-run: what is not a merge, and the override"
setup '{}'
out="$(run_hook "git status")"; expect_allow "a command that is not a merge" "$out"
out="$(run_hook "ALLOW_UNVERIFIED_MERGE=1 $MERGE 7 --squash")"; expect_allow "the visible override" "$out"
[ ! -s "$FAKE/log" ] && pass || fail "the override still read GitHub: $(cat "$FAKE/log")"
out="$(run_hook "$MERGE 7 --squash && $MERGE 8 --squash")"
expect_deny "a command merging two pull requests" "$out" "Cannot judge"

echo "require-verification-run: GitHub unreadable"
setup '{}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$FAKE/view.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the pull request cannot be read" "$out" "HTTP 403" "ALLOW_UNVERIFIED_MERGE=1"
setup '{}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$FAKE/areas.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "areas.json at the base cannot be read" "$out" "areas.json" "HTTP 403"
setup '{}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$FAKE/comments.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the comments cannot be read, in block mode" "$out" "comments" "HTTP 403"

echo "require-verification-run: the read budget runs out (refuses)"
# The sleep is injected, so no case here waits on a real clock (L524), and the stub records every
# wait it was asked for, which a budget that has run out must never ask for.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s/slept"\n' "$WORK" > "$WORK/sleep-stub"; chmod +x "$WORK/sleep-stub"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.fail"
: > "$WORK/slept"
out="$(VR_READ_BUDGET_SECONDS=0 VR_READ_RETRY_SECONDS=5 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a transient failure with no budget left" "$out" "budget"
[ ! -s "$WORK/slept" ] && pass || fail "a retry was waited for past the budget: $(cat "$WORK/slept")"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/view.json.fail"
out="$(VR_READ_BUDGET_SECONDS=0 VR_READ_RETRY_SECONDS=5 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the pull request read times out with no budget left" "$out" "budget"
[ ! -s "$WORK/slept" ] && pass || fail "a retry was waited for past the budget: $(cat "$WORK/slept")"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.flaky"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a read that fails once inside the budget is asked again and answers" "$out"

echo "require-verification-run: a refused sign in is asked again, and said as one (claude-config#1615)"
# GitHub answering 401 to a request that carried no token, as it did to merge-when-ready.sh 1606 three
# times at a load average of 342 on 2026-10-23, is asked again; one that outlasts the tries refuses in
# its own words, never as GitHub being unreadable (L11), and never allows.
SIGNIN='HTTP 401: Requires authentication (https://api.github.com/graphql)'
setup '{}'
printf '%s\n' "$SIGNIN" > "$FAKE/areas.json.flaky"
: > "$WORK/slept"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "an areas.json read whose sign in is refused once is asked again and answers" "$out"
[ "$(grep -c . "$WORK/slept")" = 1 ] && pass || fail "the refused sign in was not waited for once: $(cat "$WORK/slept")"
setup '{}'
printf '%s\n' "$SIGNIN" > "$FAKE/view.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a pull request read refused on every try" "$out" "GitHub refused the sign in 3 times" "ALLOW_UNVERIFIED_MERGE=1"
case "$out" in *"could not be read"*) fail "a refused sign in was said as GitHub unreadable: $out" ;; *) pass ;; esac
setup '{}'
printf '%s\n' "$SIGNIN" > "$FAKE/areas.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "areas.json refused on every try" "$out" "GitHub refused the sign in 3 times reading .claude/verification/areas.json at the base commit"

echo "require-verification-run: a network to GitHub that failed every try is refused as that (claude-config#1728)"
# Since #1675 a failed connection is asked again, but once the tries ran out the refusal said GitHub
# "could not be read", which reads as GitHub refusing (L11). The dial failure is the one that stopped
# #1732 on 2026-10-25, word for word.
DIAL='Post "https://api.github.com/graphql": dial tcp 140.82.113.6:443: connect: can'"'"'t assign requested address'
setup '{}'
printf '%s\n' "$DIAL" > "$FAKE/view.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a pull request read whose network failed every try" "$out" "could not connect to GitHub 3 times reading the pull request #7" "ALLOW_UNVERIFIED_MERGE=1"
case "$out" in *"could not be read"*) fail "a failed connection was said as GitHub unreadable: $out" ;; *) pass ;; esac
setup '{}'
printf '%s\n' "$DIAL" > "$FAKE/areas.json.fail"
out="$(VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "areas.json whose network failed every try" "$out" "could not connect to GitHub 3 times reading .claude/verification/areas.json at the base commit"
case "$out" in *"could not be read"*) fail "a failed areas.json connection was said as GitHub unreadable: $out" ;; *) pass ;; esac

echo "require-verification-run: asked by merge-when-ready.sh, it takes the helper's read budget (claude-config#1615)"
# On 2026-10-23, at a load average of 342, its own 15 seconds were spent before it read areas.json, twice. Asked by
# merge-when-ready.sh it runs under no harness timeout, so the helper names a longer budget: a retry
# 20 seconds out is made inside 60 and refused inside the default 15. Either way nothing allows on a
# read that never answered.
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.flaky"
: > "$WORK/slept"
out="$(VR_READ_RETRY_SECONDS=20 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a retry past its own 15 seconds is not made" "$out" "budget"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/comments.json.flaky"
: > "$WORK/slept"
out="$(MT_GATE_READ_BUDGET_SECONDS=60 VR_READ_RETRY_SECONDS=20 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "the same retry is made inside the budget merge-when-ready.sh hands it" "$out"
[ "$(cat "$WORK/slept")" = 20 ] && pass || fail "the retry inside the helper's budget was not waited for once: $(cat "$WORK/slept")"
setup '{}'
printf 'Get "https://api.github.com/x": net/http: TLS handshake timeout\n' > "$FAKE/view.json.fail"
out="$(MT_GATE_READ_BUDGET_SECONDS=60 VR_READ_RETRY_SECONDS=20 VR_SLEEP="$WORK/sleep-stub" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a read that never answers still refuses inside the helper's budget" "$out" "ALLOW_UNVERIFIED_MERGE=1"

echo "require-verification-run: every refusal, in block mode"
setup '{}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a passing run at the head, clean egress, stamp and a drive" "$out"
setup '{"no_record": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "no record" "$out" "no verification-run record" "invoices" "ALLOW_UNVERIFIED_MERGE=1"
setup '{"fail": ["C2"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a failing record" "$out" "fails C2"
setup '{"no_receipt": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the receipt missing" "$out" "is not on this machine"
setup '{"record_machine": "Some-Other-Mac"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a receipt from another machine" "$out" "was run on Some-Other-Mac"
setup '{"files": ["src/invoices/list.ts", "src/billing/new.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "an unowned file" "$out" "src/billing/new.ts is owned by no area"
setup '{"older": true, "since": ["src/invoices/list.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a stale record" "$out" "since then this pull request changed src/invoices/list.ts"
grep -q "compare/$OLD...$HEAD" "$FAKE/log" && pass || fail "the compare was not asked from the record's commit to the head: $(cat "$FAKE/log")"
# With no merge since the record the change is the pull request's own, and that one compare is all.
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 1 ] && pass || fail "a stale record with no merge since asked GitHub for $compares compares, wanted 1: $(cat "$FAKE/log")"
setup '{"older": true, "files": ["src/invoices/list.ts", "docs/notes.md"], "since": ["docs/notes.md"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a record from an older commit whose later patch leaves the area alone" "$out"

echo "require-verification-run: a merge of main after the run, where main changed a file the pull request changes (claude-config#3574)"
MB_THEN="4444444444444444444444444444444444444444"
MB_NOW="5555555555555555555555555555555555555555"
setup '{"older": true, "merged": "clean"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "#3574 the pull request's own patch is unchanged, so the record still describes the head" "$out"
# What it costs: three compares more than the one every older record takes, each asked once.
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 4 ] && pass || fail "#3574 the merged case asked GitHub for $compares compares, wanted 4: $(cat "$FAKE/log")"
for pair in "$OLD...$HEAD" "$BASE...$OLD" "$BASE...$HEAD" "$MB_THEN...$MB_NOW"; do
  [ "$(grep -c "compare/$pair" "$FAKE/log")" = 1 ] && pass || fail "#3574 the compare $pair was not asked exactly once: $(cat "$FAKE/log")"
done
# And one read more for the file's mode, which no compare shows: the four commits compared and the
# file, each sent as a variable of the query.
modes_asked="$(grep -c "^api graphql " "$FAKE/log")"
[ "$modes_asked" = 1 ] && pass || fail "#3574 the merged case asked GitHub for the modes $modes_asked times, wanted 1: $(cat "$FAKE/log")"
asked="$(jq -r '[.variables | to_entries[] | select(.key | test("^[cp][0-9]+$")) | .value] | sort | join(" ")' "$FAKE/modes.ask" 2>/dev/null)"
[ "$asked" = "$HEAD $OLD $MB_THEN $MB_NOW src/invoices/list.ts" ] && pass || fail "#3574 the modes were asked for [$asked], wanted the four commits compared and the file"
setup '{"older": true, "merged": "own"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3574 the pull request's own patch changed as well as the merge" "$out" "since then this pull request changed src/invoices/list.ts" "patch to it differs"
modes_asked="$(grep -c "^api graphql " "$FAKE/log")"
[ "$modes_asked" = 0 ] && pass || fail "#3574 a record that is stale anyway asked GitHub for the modes $modes_asked times, wanted 0: $(cat "$FAKE/log")"
# The pull request made the file executable after the run, and main, which changed the file
# elsewhere, was merged in: every compare reads as the clean merge's, and only the mode shows it.
setup '{"older": true, "merged": "clean", "modes": [33188, 33188, 33188, 33261]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3574 the pull request changed the file's mode after the run" "$out" "since then this pull request changed src/invoices/list.ts" "change to its mode is not the one the run saw" "Run it again there"
setup '{"older": true, "merged": "clean", "modes": [33188, 33188, 33261, 33261]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "#3574 a mode only main changed is main's change, so the record still describes the head" "$out"
# A read that fails is never a record that still describes the head, and says what to do next.
for pair in "$BASE...$OLD" "$BASE...$HEAD" "$MB_THEN...$MB_NOW"; do
  setup '{"older": true, "merged": "clean"}'
  printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/compare-$pair.json.fail"
  out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
  expect_deny "#3574 the compare $pair could not be read" "$out" "GitHub could not be read for the changes from ${pair:0:7} to" "HTTP 502" "Try the merge again, or run this area again at ${HEAD:0:7}" "ALLOW_UNVERIFIED_MERGE=1"
done
setup '{"older": true, "merged": "clean"}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/modes.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3574 the file's mode could not be read" "$out" "GitHub could not be read for the mode of src/invoices/list.ts" "HTTP 502" "Try the merge again, or run this area again at ${HEAD:0:7}" "ALLOW_UNVERIFIED_MERGE=1"

echo "require-verification-run: a file the pull request changed at the run and no longer changes (claude-config#3838)"
# The record's commit held a change to a file the head's list of changed files does not name, and
# no merge came since: the pull request's own commits took it out, which that one compare shows.
setup '{"older": true, "since": ["src/invoices/other.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 a file dropped after the run" "$out" "since then src/invoices/other.ts changed and is no longer among the files this pull request changes" "Run it again there"
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 1 ] && pass || fail "#3838 a dropped file with no merge since asked GitHub for $compares compares, wanted 1: $(cat "$FAKE/log")"
# After a merge of main the same file may be one main alone changed. The pull request's patch at
# the record says which: it names a dropped file, and does not name main's.
setup '{"older": true, "merged": "clean", "gone": ["src/invoices/other.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 a file dropped after the run, with main merged in since" "$out" "since then src/invoices/other.ts changed and is no longer among the files this pull request changes" "GitHub lists it in this pull request's patch at the record and not in its files at the head"
[ "$(grep -c "compare/$BASE...$OLD" "$FAKE/log")" = 1 ] && pass || fail "#3838 the pull request's patch at the record was not asked for exactly once: $(cat "$FAKE/log")"
modes_asked="$(grep -c "^api graphql " "$FAKE/log")"
[ "$modes_asked" = 0 ] && pass || fail "#3838 a record that is stale anyway asked GitHub for the modes $modes_asked times, wanted 0: $(cat "$FAKE/log")"
setup '{"older": true, "merged": "clean", "mains": ["src/invoices/other.ts"]}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "#3838 a file main alone changed, which the pull request never listed, leaves the record standing" "$out"
compares="$(grep -c "/compare/" "$FAKE/log")"
[ "$compares" = 4 ] && pass || fail "#3838 the merged case with a file of main's asked GitHub for $compares compares, wanted 4: $(cat "$FAKE/log")"
# A read that failed says what to do next (#3838): a list every merge needs, and an older record's
# first compare, which a record made at the head would not need.
setup '{}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/comments.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 the comments could not be read" "$out" "GitHub could not be read for this pull request's comments" "HTTP 502" "Try the merge again: this is a read of GitHub that failed, and no new run replaces it"
setup '{"older": true, "since": ["src/invoices/list.ts"]}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/compare.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "#3838 the changes since an older record could not be read" "$out" "GitHub could not be read for the changes since its newest record at ${OLD:0:7}" "HTTP 502" "Try the merge again, or run this area again at ${HEAD:0:7}: a record made at the head needs none of these reads"
setup '{"unmeasured": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "unmeasured egress is never clean" "$out" "egress as unmeasured"
setup '{"unrendered": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a record record render never wrote" "$out" "record render"
setup '{"edited": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a record edited after render" "$out" "changed after it was rendered"
setup '{}'
out="$(run_hook "$MERGE 7 --squash")"
expect_deny "an unpinned merge" "$out" "does not pin" "--match-head-commit $HEAD"
setup '{"areas_text": "{\"schema\": \"verification-areas/1\"}"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a malformed areas.json on the base branch" "$out" "is malformed"

echo "require-verification-run: a missing interpreter is named"
. "$HOOK_DIR/lib/no-python-path.sh"
NOPY="$WORK/nopy"
npp_build_bin "$NOPY" jq
ln -s "$WORK/bin/gh" "$NOPY/gh"
if npp_reaches_python3 "$NOPY"; then fail "the premise: $NOPY still reaches python3"; else pass; fi
setup '{}'
# A repository's own merge tool, read by the shell, so nothing before the judge needs python3.
out="$(payload "./scripts/merge-when-green.sh 7" "$REPO" | ( cd "$REPO" && PATH="$NOPY" FAKE="$FAKE" VERIFICATION_HOME="$HOME_V" "$NOPY/bash" "$HOOK" ))"
expect_deny "no python3" "$out" "python3 is not on PATH"
setup '{}'
out="$(VR_SCRIPTS="$WORK/no-such-scripts" run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the judge itself missing" "$out" "$WORK/no-such-scripts/merge_check.py"

echo "require-verification-run: a redirection in front of gh is the shell's, never the command's name (claude-config#2235)"
# `2>/dev/null gh pr merge 7` merges. The reader took the redirection for the command's name, so the
# gate saw a command named 2>/dev/null and the unverified merge went through. Each case also runs
# through a copy of the hooks whose reader passes no redirection over, which must let it through (L1).
# The copy is the hooks folder alone, so VR_SCRIPTS names the real judge beside this suite.
if python3 -B "$HOOK_DIR/lib/loose-reader.py" "$HOOK_DIR" "$WORK/loose-redirects" redirects; then pass
else fail "#2235 the loose copy of the hooks is made"; fi
vr_redirected() {  # $1 = what, $2 = command
  setup '{"no_record": true}'
  out="$(run_hook "$2")"
  expect_deny "#2235 $1" "$out" "no verification-run record"
  out="$(payload "$2" "$REPO" | ( cd "$REPO" && PATH="$WORK/bin:$PATH" FAKE="$FAKE" VERIFICATION_HOME="$HOME_V" \
    VR_SLEEP=true VR_SCRIPTS="$SCRIPTS" bash "$WORK/loose-redirects/require-verification-run.sh" ))"
  expect_allow "#2235 the loose copy lets it through, so the case is one the fix decides: $1" "$out"
}
vr_redirected "a merge behind an error redirection" "2>/dev/null $MERGE 7 --squash --match-head-commit $HEAD"
vr_redirected "a merge behind an output redirection" "> /dev/null $MERGE 7 --squash --match-head-commit $HEAD"
vr_redirected "a merge behind input and an assignment" "</dev/null A=1 $MERGE 7 --squash --match-head-commit $HEAD"

echo "require-verification-run: the screenshots check (#2516) warns first, blocks when switched, and has its own override"
setup '{"screens": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
ctx="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
if denied "$out"; then fail "warn mode screenshots refused the merge: ${out:0:400}"
elif says "$ctx" "invoices list base 1440 light" && says "$ctx" "invoices list head 1280 dark" && says "$ctx" "warn mode"; then pass
else fail "a UI pull request with no pictures did not warn, naming each one, behind a passing block mode run: ${out:0:600}"; fi
setup '{"screens": true, "shots_mode": "block"}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "screenshots in block mode with none in the body" "$out" "invoices list head 1440 light" "ALLOW_NO_SCREENSHOTS=1"
out="$(run_hook "ALLOW_NO_SCREENSHOTS=1 $MERGE 7 --squash --match-head-commit $HEAD")"
ctx="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
if denied "$out"; then fail "ALLOW_NO_SCREENSHOTS=1 did not let the merge through: ${out:0:400}"
elif says "$ctx" "overridden"; then pass
else fail "the screenshots override was not said to the session: ${out:0:400}"; fi
setup '{"screens": true, "shots_mode": "block", "block": true}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "a rendered pictures block whose files the branch holds, in block mode" "$out"
grep -q "contents/pr-7/$HEAD?ref=cccccccccccccccccccccccccccccccccccccccc" "$FAKE/log" && grep -q " repos/acme/widget$" "$FAKE/log" \
  && pass || fail "the pictures folder and the repository's visibility were not read: $(cat "$FAKE/log")"
setup '{"screens": true, "shots_mode": "block", "block": true}'
printf '[]' > "$FAKE/listing.json"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "a pictures block whose files the branch does not hold" "$out" "do not resolve"
setup '{"screens": true, "shots_mode": "block", "block": true}'
printf 'gh: Server Error (HTTP 502)\n' > "$FAKE/listing.json.fail"
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_deny "the pictures folder cannot be listed" "$out" "HTTP 502"
setup '{}'
out="$(run_hook "$MERGE 7 --squash --match-head-commit $HEAD")"
expect_allow "block mode with no screens declared stays silent" "$out"

echo "require-verification-run: warn mode allows, says the verdict, and tallies it by pull request"
for pr in 1 2 3 4 5; do
  setup "{\"mode\": \"warn\", \"unmeasured\": true, \"pr\": $pr}"
  # One receipt home across the five, as on a real Mac.
  rm -rf "$HOME_V"; HOME_V="$WORK/warn-home"
  SCRIPTS="$SCRIPTS" python3 "$WORK/fixture.py" "$FAKE" "$HOME_V" "{\"mode\": \"warn\", \"unmeasured\": true, \"pr\": $pr}"
  out="$(run_hook "$MERGE $pr --squash --match-head-commit $HEAD")"
  if denied "$out"; then fail "warn mode refused PR $pr: ${out:0:300}"; continue; fi
  ctx="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
  if says "$ctx" "warn mode" && says "$ctx" "would be refused" && says "$ctx" "egress as unmeasured"; then pass
  else fail "warn mode's verdict for PR $pr did not reach the session: ${out:0:400}"; fi
done
lines="$(cat "$HOME_V/merge-tally/acme/widget.jsonl" 2>/dev/null | grep -c .)"
[ "$lines" = 5 ] && pass || fail "the tally holds $lines lines, wanted 5"
says "$ctx" "5 pull requests judged" && pass || fail "the last verdict does not count the tally: $ctx"

echo "verification-tally-notice: a moved pass rate raises the switch to block picker, in the main session only"
notice() {  # $1 = extra payload JSON or empty
  # A guard that leaves before reading stdin closes the pipe on the writer, which is the hook doing
  # its job, so the writer's broken pipe is not reported.
  payload "ls" "$REPO" "${1:-}" 2>/dev/null | VERIFICATION_HOME="$HOME_V" bash "$NOTICE"
}
# Five pull requests judged is fewer than the window, so there is no pass rate yet, and a count alone
# never asks (claude-config#5226).
out="$(notice)"
expect_allow "five pull requests judged, with no pass rate yet, ask nothing" "$out"
# Grown to the window, every one refused for unmeasured egress, after Dan was last asked at 50%: the
# rate has moved 50 points.
# The scripts folder is spelt from HOOK_DIR as an argument, as the notice spells it, so the Slack
# drafts gate can place the import.
VERIFICATION_HOME="$HOME_V" python3 -B -c '
import json, sys
sys.path.insert(0, sys.argv[1])
import verification as v
for pr in range(100, 100 + v.TALLY_WINDOW - 5):
    v.tally_append("acme/widget", pr, "1" * 40, False, ["egress-unmeasured"])
with open(v.tally_file("acme/widget")[:-len(".jsonl")] + ".asked", "w") as f:
    f.write(json.dumps({"schema": v.TALLY_ASKED_SCHEMA, "rate": 0.5, "at": "2026-11-01T00:00:00Z", "prs": 40}))
' "$HOOK_DIR/../skills/verification-guides/scripts" || fail "the tally could not be grown to the window"
out="$(notice '{"agent_id": "abc"}')"
expect_allow "a subagent is never asked to raise a picker" "$out"
out="$(CLAUDE_DETACHED_RUN=1 notice)"
expect_allow "a headless run has nobody to ask" "$out"
# Run by its bare name from its own folder, BASH_SOURCE holds no slash. The folder the hook hands its
# inline python was cut with %/*, which leaves a bare name whole, so the folder was not found and the
# notice ended with nothing said (the lessons review of claude-config#2678). On a copy of the tally,
# so the asked once mark it leaves does not reach the checks below.
cp -R "$HOME_V" "$WORK/home-bare"
out="$(payload "ls" "$REPO" "" 2>/dev/null | (cd "$HOOK_DIR" && VERIFICATION_HOME="$WORK/home-bare" bash verification-tally-notice.sh))"
if [ "$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null)" = block ] && says "$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)" "Switch to block"; then pass
else fail "run by its bare name from its own folder, the notice did not ask for the picker: ${out:0:300}"; fi
# A rate that held at 90% or more for a week asks without having moved, so the question says it held
# and never that it changed. Fifty passes ten days ago and ten since, on a tally never asked about.
mkdir -p "$WORK/home-held"
VERIFICATION_HOME="$WORK/home-held" python3 -B -c '
import json, os, sys, time
sys.path.insert(0, sys.argv[1])
import verification as v
path = v.tally_file("acme/widget")
os.makedirs(os.path.dirname(path), exist_ok=True)
now = int(time.time())
stamps = [now - 10 * 86400 + 60 * i for i in range(50)] + [now - 86400 + 60 * i for i in range(10)]
with open(path, "w") as f:
    for pr, t in enumerate(stamps, 100):
        f.write(json.dumps({"schema": v.TALLY_SCHEMA, "repo": "acme/widget", "pr": pr, "head_sha": "1" * 40,
                            "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t)), "passed": True, "kinds": []}) + "\n")
' "$HOOK_DIR/../skills/verification-guides/scripts" || fail "the held tally could not be written"
held="$(payload "ls" "$REPO" "" 2>/dev/null | VERIFICATION_HOME="$WORK/home-held" bash "$NOTICE" | jq -r '.reason // ""' 2>/dev/null)"
if says "$held" "has held at 90% or more" && ! says "$held" "has changed"; then pass
else fail "a held pass rate was not asked about as held, or was said to have changed: ${held:0:300}"; fi
# Asleep nobody is there to answer the picker, so the notice stands down. In the session Dan took
# out of the night with /wake-here (claude-config#4437) it asks again, and in no other session.
# Each on a copy of the tally, as above.
boot="$(sysctl -n kern.boottime 2>/dev/null | sed -n -E 's/^\{ sec = ([0-9]+).*/\1/p')"
mkdir -p "$WORK/night/awake/g-test"
printf '{"v":1,"generation":"g-test","until":%s000,"bootTime":%s}\n' "$(( $(date +%s) + 3600 ))" "${boot:-0}" > "$WORK/night/current.json"
notice_at_night() {  # $1 = a name for its copy of the tally, $2 = the session the payload names
  cp -R "$HOME_V" "$WORK/home-$1"
  payload "ls" "$REPO" "{\"session_id\": \"$2\"}" 2>/dev/null | CLAUDE_SLEEP_RECORD="$WORK/night/current.json" VERIFICATION_HOME="$WORK/home-$1" bash "$NOTICE"
}
out="$(notice_at_night asleep s1)"
expect_allow "asleep, the notice stands down" "$out"
printf '{"v":1,"generation":"g-test","session":"s1","at":0}\n' > "$WORK/night/awake/g-test/s1.json"
out="$(notice_at_night left s1)"
if [ "$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null)" = block ] && says "$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)" "Switch to block"; then pass
else fail "in the session Dan took out of the night, the notice did not ask for the picker: ${out:0:300}"; fi
out="$(notice_at_night other s2)"
expect_allow "with only another session out of the night, the notice still stands down" "$out"
out="$(notice)"
reason="$(printf '%s' "$out" | jq -r '.reason // ""' 2>/dev/null)"
if [ "$(printf '%s' "$out" | jq -r '.decision // ""' 2>/dev/null)" = block ] && says "$reason" "AskUserQuestion" \
   && says "$reason" "acme/widget" && says "$reason" "Switch to block" && says "$reason" "egress-unmeasured"; then pass
else fail "the notice did not ask for the picker with the tally: ${out:0:500}"; fi
says "$reason" "Recommended: Keep warn" && pass || fail "with every refusal unmeasured egress, keeping warn is not what it recommends: $reason"
says "$reason" "moved from 50% (when Dan was last asked" && says "$reason" "to 0%" && pass \
  || fail "the question does not say how the pass rate moved: $reason"
out="$(notice)"
expect_allow "asked once, then quiet until the pass rate moves again" "$out"
rm -rf "$WORK/empty-home"; mkdir -p "$WORK/empty-home"
out="$(payload "ls" "$REPO" "" | VERIFICATION_HOME="$WORK/empty-home" bash "$NOTICE")"
expect_allow "no tally at all" "$out"

echo "  $passed passed, $failed failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
