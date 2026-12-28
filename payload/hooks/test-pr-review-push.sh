#!/usr/bin/env bash
# Tests for the lessons review BEFORE a push (claude-config#599): pr-review-push-gate.sh (PreToolUse
# on a push), the commit time start in ai-review-on-pr.sh (PostToolUse on a commit), the push mode
# of lib/pr-review.sh check, and what the merge gate (pr-review-gate.sh) makes of a review a push
# already ran.
#
# Every outcome the push gate names is PRODUCED here (L151): findings not yet read (refused, then
# allowed on their key), 0 findings (allowed), a review that cannot run (refused in its own words),
# still running past the push's wait (refused with the time waited), the override, a push of the
# default branch, and a commit and push in one command. And the merge gate stays exactly as strict:
# a key presented to a PUSH does not read the findings for a MERGE, the merge reuses the push's
# review rather than starting a second, and a review whose range does not cover the pull request's
# is run again rather than reused.
#
# A fake claude and a fake gh on PATH stand in for the real ones, the state directory is the scratch
# directory's, the repository is a throwaway with a bare origin, and the push gate's sleep and clock
# are injected, so nothing here waits for real or reaches the network or Dan's reviews (L2, L524).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/pr-review.sh"
# Every wait on a condition gives up at the one ceiling only a hang reaches (claude-config#1620),
# handed to the stand ins this suite writes as FAKE_HANG_S, since they run as processes of their own.
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
export FAKE_HANG_S="$HANG_S"
PUSH_GATE="$DIR/pr-review-push-gate.sh"
COMMIT_HOOK="$DIR/ai-review-on-pr.sh"
MERGE_GATE="$DIR/pr-review-gate.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

export AI_REVIEW_STATE_DIR="$WORKDIR/state"
export PR_REVIEW_DEADLINE_SECONDS=30
export AI_REVIEW_HOST="Daniels-MacBook-Pro-2"
unset AI_REVIEW_HOSTS SKIP_PR_REVIEW PR_REVIEW_READ 2>/dev/null || true

# --- the fake claude: records each call, answers from the environment the test sets ---
FAKEBIN="$WORKDIR/bin"; mkdir -p "$FAKEBIN"
export FAKE_LOG="$WORKDIR/fakelog"; mkdir -p "$FAKE_LOG"
export FAKE_STREAM="$DIR/lib/fake-claude-stream.py"
cat > "$FAKEBIN/claude" <<'EOS'
#!/usr/bin/env bash
# The reviewer is asked for the stream (claude-config#1619): the text below is wrapped in its
# events by the one converter, lib/fake-claude-stream.py.
for a in "$@"; do
  if [ "$a" = stream-json ] && [ -z "${FAKE_STREAM_INNER:-}" ]; then
    FAKE_STREAM_INNER=1 "$0" "$@" | python3 "$FAKE_STREAM"; exit "${PIPESTATUS[0]}"
  fi
done
printf 'called\n' >> "$FAKE_LOG/calls"
cat > "$FAKE_LOG/stdin"
# A review that is still running for as long as a case needs it to be: held while the named file
# is there, up to twice the hang ceiling, so no case rests on how long a review takes (L290).
if [ -n "${FAKE_CLAUDE_HOLD:-}" ]; then
  t0=$SECONDS
  while [ -e "$FAKE_CLAUDE_HOLD" ] && [ $((SECONDS - t0)) -lt "$((${FAKE_HANG_S:-300} * 2))" ]; do /bin/sleep 0.1; done
fi
sleep "${FAKE_CLAUDE_SLEEP:-0}"
if [ -n "${FAKE_CLAUDE_OUT:-}" ]; then printf '%s\n' "$FAKE_CLAUDE_OUT"; exit 0; fi
printf 'App/Sync.swift:3: deleteEvent still swallows the error createEvent now reports (L215). Should be: report it the same way. [severity: major]\n'
EOS
chmod +x "$FAKEBIN/claude"
cat > "$FAKEBIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG/gh-calls"
case "$*" in
  "auth status"*) exit 0 ;;
  "pr view"*) [ -f "$FAKE_LOG/pr-view.json" ] && { cat "$FAKE_LOG/pr-view.json"; exit 0; }
              echo "no pull requests found for branch" >&2; exit 1 ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 3 ;;
esac
EOS
chmod +x "$FAKEBIN/gh"
export PATH="$FAKEBIN:$PATH"
calls(){ if [ -f "$FAKE_LOG/calls" ]; then grep -c . "$FAKE_LOG/calls"; else echo 0; fi; }

# --- the injected sleep and clock (L524): the clock is a number in a file, and a sleep moves it on
#     by what it was asked for. With FAKE_SLEEP_WAITS set the sleep also waits, bounded, for every
#     running review to finish, so "the review finished while the push waited" is produced on a
#     condition rather than a guess at how long a review takes (L290). With FAKE_SLEEP_RELEASES
#     naming a reviewer's hold file, the sleep lets that reviewer go first, so a reviewer that would
#     answer at once is still running when the push first looks. ---
export FAKE_CLOCK_FILE="$WORKDIR/clock"
cat > "$FAKEBIN/fake-clock" <<'EOS'
#!/usr/bin/env bash
cat "$FAKE_CLOCK_FILE" 2>/dev/null || echo 1000
EOS
cat > "$FAKEBIN/fake-sleep" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$FAKE_LOG/sleeps"
now="$(cat "$FAKE_CLOCK_FILE" 2>/dev/null || echo 1000)"
echo $((now + ${1%.*})) > "$FAKE_CLOCK_FILE"
[ -n "${FAKE_SLEEP_RELEASES:-}" ] && rm -f "$FAKE_SLEEP_RELEASES"
if [ -n "${FAKE_SLEEP_WAITS:-}" ]; then
  t0=$SECONDS
  while ls "$AI_REVIEW_STATE_DIR"/*.pending >/dev/null 2>&1 && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
fi
exit 0
EOS
chmod +x "$FAKEBIN/fake-clock" "$FAKEBIN/fake-sleep"
export PR_REVIEW_PUSH_CLOCK="$FAKEBIN/fake-clock"
export PR_REVIEW_PUSH_SLEEP="$FAKEBIN/fake-sleep"
export PR_REVIEW_PUSH_POLL_SECONDS=3
export PR_REVIEW_PUSH_WAIT_SECONDS=9
sleeps(){ if [ -f "$FAKE_LOG/sleeps" ]; then grep -c . "$FAKE_LOG/sleeps"; else echo 0; fi; }

# --- fixture: a bare origin, main, and a feature branch ---
ORIGIN="$WORKDIR/origin.git"
git init -q --bare "$ORIGIN"
REPO="$WORKDIR/repo"
mkdir -p "$REPO/App"
git init -q "$REPO"
G(){ git -C "$REPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
G symbolic-ref HEAD refs/heads/main
printf 'func createEvent() {}\nfunc deleteEvent() {}\n' > "$REPO/App/Sync.swift"
G add App/Sync.swift
G commit -q -m seed
G remote add origin "$ORIGIN"
G push -q -u origin main 2>/dev/null
git -C "$ORIGIN" symbolic-ref HEAD refs/heads/main
G remote set-head origin main 2>/dev/null || true
G checkout -q -b feat/sync
printf 'func createEvent() throws {}\nfunc deleteEvent() {}\n' > "$REPO/App/Sync.swift"
G commit -q -am "one"
HEAD_SHA="$(G rev-parse HEAD)"
BASE_SHA="$(G merge-base origin/main HEAD)"

KEY="$(bash -c ". '$DIR/lib/ai-review-common.sh'; ar_repo_key '$REPO'")"
final_of(){ printf '%s/%s-pr-%s.txt' "$AI_REVIEW_STATE_DIR" "$KEY" "$1"; }
wait_final(){ # on the condition (L290), with the hang ceiling: it was 40 s (#1620)
  local f; f="$(final_of "$1")"
  hang_wait '[ -e "$f" ] || [ ! -e "$f.pending" ]'   # written out: one built from a value is unreadable to the Slack drafts gate (#2538)
  [ -e "$f" ]
}
# A runner from the case before, still finishing, would write into the next case's fresh state, so
# the wipe waits for every runner input to be gone (claude-config#1122, the shape #1097 fixed in
# test-pr-review.sh; the story is in the library both suites share).
. "$DIR/lib/review-runners-done.sh"
reset_state(){
  runners_done || bad "a reviewer runner from the case before was still running ${HANG_S}s later, the hang ceiling, so this case could read its answer"
  rm -rf "$AI_REVIEW_STATE_DIR" "$FAKE_LOG"; mkdir -p "$FAKE_LOG"; echo 1000 > "$FAKE_CLOCK_FILE"
}
meta(){ awk -v k="$2=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit } /^$/ { exit }' "$1"; }
key_in(){ [[ "$1" =~ PR_REVIEW_READ=([a-f0-9]+) ]] && printf '%s' "${BASH_REMATCH[1]}"; }
pre_payload(){ python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$1" "$2"; }
fire_push(){ pre_payload "$REPO" "$1" | bash "$PUSH_GATE" 2>&1; }
fire_merge(){ pre_payload "$REPO" "$1" | bash "$MERGE_GATE" 2>&1; }
fire_commit(){ # fire_commit <command> <exit code>
  python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]},"tool_response":{"exit_code":int(sys.argv[3])}}))' "$REPO" "$1" "$2" \
    | bash "$COMMIT_HOOK" 2>&1
}

# ===========================================================================================
# 1. Recognising a commit in command position, never a mention of one (L673).
# ===========================================================================================
is_commit(){ bash -c ". \"$DIR/lib/push-scope.sh\"; ps_is_git_commit \"\$1\"" _ "$1"; }
for c in 'git commit -m x' 'git -C /a/b commit -F msg.txt' 'rtk git commit --amend --no-edit' \
         'cd /tmp/x && git commit -q -m y' 'GIT_AUTHOR_NAME=a git commit -m z' '(git commit -m w)'; do
  is_commit "$c" && ok || bad "a commit is recognised: $c"
done
for c in 'echo "git commit -m x"' 'git log --grep commit' 'git status' \
         $'cat <<EOF > notes.md\ngit commit -m x\nEOF' 'git push origin feat'; do
  is_commit "$c" && bad "a command that only mentions a commit is not one: $c" || ok
done
# The push recogniser still answers as before after sharing its walker with the commit one.
is_push(){ bash -c ". \"$DIR/lib/push-scope.sh\"; ps_is_git_push \"\$1\"" _ "$1"; }
is_push 'git push -u origin feat' && ok || bad "a push is still a push"
is_push '(cd x && git push)' && ok || bad "a push closing a subshell is still a push"
is_push 'git commit -m push' && bad "a commit whose message says push is not a push" || ok

# A reviewer runner from one case, still finishing, must not have the state folder wiped under it,
# or its answer lands in the next case's fresh state (claude-config#1122, the shape #1097 fixed in
# test-pr-review.sh). reset_state waits on runners_done: no runner input (.diff) left, bounded.
mkdir -p "$AI_REVIEW_STATE_DIR"; : > "$AI_REVIEW_STATE_DIR/held.diff"
RUNNERS_DONE_BOUND=1 runners_done; rc=$?
check_eq "#1122 a runner input still held means the runners are not done" "1" "$rc"
# Removed by another process once this one is waiting: the wait ends on the condition, not a sleep.
rm -f "$WORKDIR/wait-started"
( hang_wait "[ -e '$WORKDIR/wait-started' ]" 0.05
  rm -f "$AI_REVIEW_STATE_DIR/held.diff" ) &
_releaser=$!
: > "$WORKDIR/wait-started"
runners_done; rc=$?
wait "$_releaser" 2>/dev/null
check_eq "#1122 and they are done once the last input is removed" "0" "$rc"
rm -f "$WORKDIR/wait-started"
grep -q 'runners_done' <<< "$(declare -f reset_state)" && ok \
  || bad "#1122 reset_state waits on runners_done before wiping the state folder"

# ===========================================================================================
# 2. A push with findings nobody has read is refused, with the findings and their key; the same
#    push with the key goes through. The push waited for the review rather than refusing at once.
# ===========================================================================================
reset_state
out="$(fire_push "echo hello")"; rc=$?
check_eq "a command that pushes nothing passes" "0" "$rc"
check_eq "and says nothing" "" "$out"
check_eq "and starts no review" "0" "$(calls)"

# The reviewer is held until the push's first sleep: a check waits for the start it hands off, and
# a reviewer that answers at once can finish inside that wait, leaving nothing to wait for.
: > "$WORKDIR/hold-2"
out="$(FAKE_CLAUDE_HOLD="$WORKDIR/hold-2" FAKE_SLEEP_RELEASES="$WORKDIR/hold-2" FAKE_SLEEP_WAITS=1 fire_push "git push -u origin feat/sync")"; rc=$?
rm -f "$WORKDIR/hold-2"
check_eq "a push whose review has unread findings is refused" "2" "$rc"
check "the refusal is about the push" "Refusing to push" "$out"
check "and carries the finding itself" "deleteEvent still swallows" "$out"
pk="$(key_in "$out")"
[ -n "$pk" ] && ok || bad "the refusal names a read key to push with: $out"
check "and tells the session to push with the key" "PR_REVIEW_READ=$pk <the push command>" "$out"
check_eq "one review ran" "1" "$(calls)"
[ "$(sleeps)" -ge 1 ] && ok || bad "the push waited for the review it started rather than refusing at once"
F="$(final_of "$HEAD_SHA")"
check_eq "the review is the whole branch's, from the merge base" "$BASE_SHA" "$(meta "$F" base)"

out="$(fire_push "git push -u origin feat/sync")"; rc=$?
check_eq "a second push without the key is refused again, the first refusal may have been hidden" "2" "$rc"
check "carrying the findings again" "deleteEvent still swallows" "$out"
# The word push written across a backslash and line break is in the payload in two pieces, and
# the shell that reads the string or the backquotes runs a push all the same (claude-config#3739).
out="$(fire_push "bash -c 'git pu\\
sh -u origin feat/sync'")"; rc=$?
check_eq "#3739 a push whose word is split by a backslash and line break inside a wrapper's string is refused" "2" "$rc"
check "#3739 with the findings" "deleteEvent still swallows" "$out"
out="$(fire_push "echo \`git pu\\
sh -u origin feat/sync\`")"; rc=$?
check_eq "#3739 and inside backquotes" "2" "$rc"
# Behind coproc the hidden push is found by a reader asked to pass coproc over, so the run that
# judges it must be handed its text by a reader asked the same (claude-config#3772).
out="$(fire_push "coproc bash -c 'git pu\\
sh -u origin feat/sync'")"; rc=$?
check_eq "#3772 a push split the same way in a string a coproc hands a shell is refused" "2" "$rc"
check "#3772 with the findings, as the same push with no coproc in front gives them" "deleteEvent still swallows" "$out"
out="$(fire_push "git pu\\
sh -u origin feat/sync")"; rc=$?
check_eq "#3739 and in the open" "2" "$rc"
out="$(fire_push "echo one \\
two")"; rc=$?
check_eq "#3739 control: a command continued over a line that pushes nothing passes" "0" "$rc"
check_eq "#3739 and says nothing" "" "$out"
out="$(fire_push "echo PR_REVIEW_READ=$pk && git push -u origin feat/sync")"; rc=$?
check_eq "a key only mentioned in another command does not count" "2" "$rc"
out="$(fire_push "PR_REVIEW_READ=$pk git push -u origin feat/sync")"; rc=$?
check_eq "the push carrying the key is allowed" "0" "$rc"
check "and says the findings were read" "this push presented their key" "$out"
out="$(fire_push "git push")"; rc=$?
check_eq "once read for a push, a later push of the same head is allowed" "0" "$rc"
check_eq "and no second review ran" "1" "$(calls)"
# A push acknowledgement or a read key written by hand counts for nothing (claude-config#1719): both
# held only what a session's shell could compute, the finish time and a key's plain sha256.
Ffin="$(meta "$F" finished)"
cp "$F.push-acknowledged" "$WORKDIR/real-push-ack"
printf 'finished=%s\n' "$Ffin" > "$F.push-acknowledged"
out="$(fire_push "git push")"; rc=$?
check_eq "#1719 a push acknowledgement written by hand does not read the review" "2" "$rc"
rm -f "$F.push-acknowledged"
made=5eed5eed5eed5eed
printf '%s\n' "$(printf '%s' "$made" | shasum -a 256 | awk '{ print $1 }')" >> "$F.readkeys-$Ffin"
out="$(fire_push "PR_REVIEW_READ=$made git push")"; rc=$?
check_eq "#1719 a key whose plain hash was appended by hand does not let a push through" "2" "$rc"
cp "$WORKDIR/real-push-ack" "$F.push-acknowledged"
out="$(fire_push "git push")"; rc=$?
check_eq "#1719 the acknowledgement the real key recorded still lets a later push through" "0" "$rc"

# ===========================================================================================
# 3. The merge gate is exactly as strict, and reuses the push's review rather than starting one.
# ===========================================================================================
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_merge "gh pr merge 7 --squash")"; rc=$?
check_eq "a key presented to a PUSH does not read the findings for a MERGE" "2" "$rc"
check "the merge is refused with the findings" "deleteEvent still swallows" "$out"
check "in the merge's own words" "Refusing to merge until these are read" "$out"
check_eq "and the merge gate started no second review for the head the push reviewed" "1" "$(calls)"
out="$(fire_merge "PR_REVIEW_READ=$pk gh pr merge 7 --squash")"; rc=$?
check_eq "the key the push was shown is a key to this same review, so the merge accepts it" "0" "$rc"
check_eq "still one review" "1" "$(calls)"

# A review whose range does not cover the pull request's is not reused: a branch pushed while its
# pull request targets an older base was reviewed from main's merge base, and the merge must read
# everything the pull request brings (the push gate starts from the default branch).
reset_state
G branch -f release "$BASE_SHA"
printf 'more\n' > "$REPO/App/Other.swift"; G checkout -q main; G add App/Other.swift; G commit -q -m "main moves"
G push -q origin main 2>/dev/null
G push -q origin release 2>/dev/null
G checkout -q feat/sync
G merge -q --no-edit main 2>/dev/null
MERGED="$(G rev-parse HEAD)"
NEW_BASE="$(G merge-base origin/main HEAD)"
FAKE_CLAUDE_OUT='No issues found.' FAKE_SLEEP_WAITS=1 fire_push "git push origin feat/sync" >/dev/null
check_eq "the push reviewed from main's merge base" "$NEW_BASE" "$(meta "$(final_of "$MERGED")" base)"
check_eq "one review" "1" "$(calls)"
out="$(FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" check --dir "$REPO" --sha "$MERGED" --base-ref origin/main 2>&1)"; rc=$?
check_eq "a merge into main reuses it" "0" "$rc"
check_eq "without a second review" "1" "$(calls)"
: > "$WORKDIR/hold-older-base"
out="$(FAKE_CLAUDE_HOLD="$WORKDIR/hold-older-base" FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" check --dir "$REPO" --sha "$MERGED" --base-ref origin/release 2>&1)"; rc=$?
check_eq "a merge into an older base does not reuse a review that left part of it unread" "3" "$rc"
check "and says why it is reviewing again" "does not cover" "$out"
rm -f "$WORKDIR/hold-older-base"
wait_final "$MERGED" || bad "the wider review finished"
check_eq "the wider review reads from the older base" "$BASE_SHA" "$(meta "$(final_of "$MERGED")" base)"
check_eq "and it was a second review" "2" "$(calls)"
G checkout -q feat/sync; G reset -q --hard "$HEAD_SHA"

# ===========================================================================================
# 4. The other outcomes, each produced.
# ===========================================================================================
# 4a. 0 findings: allowed, saying so.
reset_state
out="$(FAKE_CLAUDE_OUT='No issues found.' FAKE_SLEEP_WAITS=1 fire_push "git push")"; rc=$?
check_eq "a push whose review found nothing is allowed" "0" "$rc"
check "and says it found nothing" "0 findings" "$out"

# 4b. still running past the push's wait: refused with how long it waited and the review's time,
#     after waiting no longer than the wait it was given, measured on the injected clock.
reset_state
: > "$WORKDIR/hold-4b"
out="$(FAKE_CLAUDE_HOLD="$WORKDIR/hold-4b" fire_push "git push")"; rc=$?
check_eq "a push whose review is still running when its wait ends is refused" "2" "$rc"
check "saying the review is still running" "still running" "$out"
check "and how long this push waited for it" "waited 9s" "$out"
check "#4359 in words of its own for time that ran out, apart from a finding's" "Out of time, and not a finding: this push waited 9s for the lessons review" "$out"
check "#4359 saying nothing was found" "so nothing has been found" "$out"
check_not "#4359 and it carries no finding" "deleteEvent still swallows" "$out"
check_eq "it slept on the injected sleep, no further than its wait" "3" "$(sleeps)"
check_eq "and the clock it read moved by exactly that" "1009" "$(cat "$FAKE_CLOCK_FILE")"
rm -f "$WORKDIR/hold-4b"
wait_final "$HEAD_SHA" || bad "the slow review finished afterwards"
out="$(fire_push "git push")"; rc=$?
check_eq "the push after it finishes meets the findings" "2" "$rc"
check "carrying them" "deleteEvent still swallows" "$out"
check_eq "#4359 at once: a finished review's findings are refused with no wait" "3" "$(sleeps)"
check_not "#4359 and in a finding's words, with nothing about time" "Out of time" "$out"

# 4b2. the longest a push waits is 10 minutes when nothing sets it (claude-config#4359; a setting,
#      not measured), counted
#      on the injected clock: the review is held on a file, the sleep between two looks moves the
#      clock a minute, and the push is refused once ten have gone, as out of time. The review it
#      was waiting for goes on, and the next push reads its answer.
reset_state
: > "$WORKDIR/review-hold"
out="$(unset PR_REVIEW_PUSH_WAIT_SECONDS
  PR_REVIEW_PUSH_POLL_SECONDS=60 PR_REVIEW_DEADLINE_SECONDS=$((HANG_S * 2)) FAKE_CLAUDE_HOLD="$WORKDIR/review-hold" FAKE_CLAUDE_OUT='No issues found.' fire_push "git push")"; rc=$?
check_eq "#4359 a push whose review is still running ten minutes on is refused" "2" "$rc"
check "#4359 as out of time, after the ten minutes a push waits" "Out of time, and not a finding: this push waited 600s for the lessons review" "$out"
check "#4359 naming the setting and its value" "PR_REVIEW_PUSH_WAIT_SECONDS=600" "$out"
check_eq "#4359 having looked once a minute for ten" "10" "$(sleeps)"
check_eq "#4359 on the injected clock, which moved by exactly that" "1600" "$(cat "$FAKE_CLOCK_FILE")"
rm -f "$WORKDIR/review-hold"
wait_final "$HEAD_SHA" || bad "#4359 the review that push waited for finished once let go"
out="$(fire_push "git push")"; rc=$?
check_eq "#4359 and the push after it reads the answer and goes through" "0" "$rc"
check "#4359 which found nothing" "0 findings" "$out"

# 4b3. a push waits for a review still running and goes through once it finishes clean
#      (claude-config#4359). The review is held on a file; the gate runs behind this suite, and
#      the suite lets the review go only once the gate is inside the wait between two looks, which
#      the injected sleep records as it begins and then holds until no review is running. Nothing
#      waits a length of time.
reset_state
: > "$WORKDIR/review-hold"; rm -f "$WORKDIR/waits.rc" "$WORKDIR/waits.out" "$WORKDIR/waits.err"
pre_payload "$REPO" "git push" > "$WORKDIR/waits.payload"
( unset PR_REVIEW_PUSH_WAIT_SECONDS
  PR_REVIEW_DEADLINE_SECONDS=$((HANG_S * 2)) FAKE_CLAUDE_HOLD="$WORKDIR/review-hold" \
    FAKE_CLAUDE_OUT='No issues found.' FAKE_SLEEP_WAITS=1 bash "$PUSH_GATE" < "$WORKDIR/waits.payload" > "$WORKDIR/waits.out" 2> "$WORKDIR/waits.err"
  echo $? > "$WORKDIR/waits.rc.new"; mv "$WORKDIR/waits.rc.new" "$WORKDIR/waits.rc" ) &
waits_gate=$!
if hang_wait '[ -s "$WORKDIR/waits.rc" ] || [ "$(sleeps)" -ge 1 ]'; then ok
else bad "#4359 a push whose review is still running neither began a wait nor answered"; fi
if [ "$(sleeps)" -ge 1 ] && [ ! -e "$WORKDIR/waits.rc" ] && [ -e "$WORKDIR/review-hold" ]; then ok
else bad "#4359 a push whose review is still running is waiting for it, with no answer yet (exit '$(cat "$WORKDIR/waits.rc" 2>/dev/null)', said: $(head -c 600 "$WORKDIR/waits.err" 2>/dev/null))"; fi
rm -f "$WORKDIR/review-hold"
wait "$waits_gate" 2>/dev/null
check_eq "#4359 and goes through once the review finishes clean, with no second push" "0" "$(cat "$WORKDIR/waits.rc" 2>/dev/null)"
check "#4359 saying the review found nothing" "0 findings" "$(cat "$WORKDIR/waits.out" "$WORKDIR/waits.err" 2>/dev/null)"
check_eq "#4359 after one review" "1" "$(calls)"

# 4c. a review that cannot run: refused, in its own words, never as findings and never allowed (L42).
reset_state
NOCLAUDE="$WORKDIR/noclaude"; mkdir -p "$NOCLAUDE"
for d in /bin /usr/bin /usr/local/bin /opt/homebrew/bin "$FAKEBIN"; do
  [ -d "$d" ] || continue
  for t in "$d"/*; do
    b="$(basename "$t")"
    [ "$b" = claude ] && continue
    [ -e "$NOCLAUDE/$b" ] || ln -s "$t" "$NOCLAUDE/$b" 2>/dev/null
  done
done
out="$(pre_payload "$REPO" "git push" | PATH="$NOCLAUDE" bash "$PUSH_GATE" 2>&1)"; rc=$?
check_eq "a push whose review cannot run is refused" "2" "$rc"
check "saying the review could not run" "could not run" "$out"
check "and naming what is missing" "claude" "$out"
check "and the override, explained to Dan first" "SKIP_PR_REVIEW=1 <the push command>" "$out"
check_not "never as findings" "until these are read" "$out"

# 4d. the review's own checker missing: refused, never waved through (L42, L488).
reset_state
HOOKCOPY="$WORKDIR/hookcopy"; mkdir -p "$HOOKCOPY/lib"
cp "$PUSH_GATE" "$HOOKCOPY/"
# Everything but the checker itself. merge-target.sh arrives with every helper it sources (#1948),
# so one it starts sourcing is in the copy on the day it does.
said="$(python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$HOOKCOPY/lib" merge-target.sh ai-review-common.sh shell-words.py gate-budget.sh 2>&1)"; rc=$?
check_eq "the push gate's libraries install into the copy, the checker left out" "0 absent" \
  "$rc $([ -e "$HOOKCOPY/lib/pr-review.sh" ] && echo present || echo absent)${said:+ said: $said}"
out="$(pre_payload "$REPO" "git push" | bash "$HOOKCOPY/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "a push gate without its checker refuses" "2" "$rc"
check "and says what is missing" "pr-review.sh" "$out"
# The half of the reader that asks GitHub missing: refused, and the file is among those named.
# This copy holds the checker, so the file taken away is all it lacks: a refusal for the missing
# checker cannot stand in for the one asked about. With the file still there the gate names no
# library of the reader.
NOREAD="$WORKDIR/noread"; mkdir -p "$NOREAD"; cp "$PUSH_GATE" "$NOREAD/"; cp -R "$HOOKCOPY/lib" "$NOREAD/lib"
said="$(python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOREAD/lib" pr-review.sh 2>&1)"; rc=$?
check_eq "the checker installs into the second copy, the reader's half still there" "0 present present" \
  "$rc $([ -e "$NOREAD/lib/pr-review.sh" ] && echo present || echo absent) $([ -e "$NOREAD/lib/merge-read.sh" ] && echo present || echo absent)${said:+ said: $said}"
out="$(pre_payload "$REPO" "git push" | bash "$NOREAD/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_not "control: a push gate whose reader is whole names no library of the reader" "lib/merge-read.sh" "$out"
check_not "control: nor the checker" "pr-review.sh is missing" "$out"
rm -f "$NOREAD/lib/merge-read.sh"
out="$(pre_payload "$REPO" "git push" | bash "$NOREAD/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "a push gate whose reader cannot load the half that asks GitHub refuses" "2" "$rc"
check "and names that file among those that may be missing" "lib/merge-read.sh" "$out"
# Its libraries missing: nothing can join the pieces of a word, so only a push named whole is
# refused, and a command continued over a line that names none passes as any other command does.
NOLIB="$WORKDIR/nolib"; mkdir -p "$NOLIB"; cp "$PUSH_GATE" "$NOLIB/"
out="$(pre_payload "$REPO" "git push" | bash "$NOLIB/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "a push gate without its libraries refuses a push named whole" "2" "$rc"
check "and says which are missing" "lib/merge-target.sh" "$out"
out="$(pre_payload "$REPO" "echo one \\
two" | bash "$NOLIB/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "#3739 and passes a command continued over a line that names no push" "0" "$rc"
check_eq "#3739 saying nothing" "" "$out"
# Quoting can cut the word too, and most commands hold a quote: with no library to say which
# quoting cuts a word, a quote is no reason to refuse (claude-config#5179).
out="$(pre_payload "$REPO" "grep -n 'foo' \"a b\"" | bash "$NOLIB/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "#5179 and passes a command that holds quotes and names no push, saying nothing" "0|" "$rc|$out"
# A pair of braces can make the word, and nothing here can write the pair out, so a command
# holding one gets the answer a push named whole gets (claude-config#5178).
out="$(pre_payload "$REPO" "ls src/{a,b}" | bash "$NOLIB/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "#5178 a push gate without its libraries refuses a command holding a pair of braces, as it does a push named whole" "2" "$rc"
check "#5178 and says which are missing" "lib/merge-target.sh" "$out"
out="$(pre_payload "$REPO" "ls -la src" | bash "$NOLIB/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "#5178 control: and passes a command holding neither, saying nothing" "0|" "$rc|$out"
# Neither reader on PATH: the same.
NOREADER="$WORKDIR/noreader"; cp -R "$NOCLAUDE" "$NOREADER"; rm -f "$NOREADER"/jq "$NOREADER"/python3*
out="$(pre_payload "$REPO" "git push" | PATH="$NOREADER" bash "$PUSH_GATE" 2>&1)"; rc=$?
check_eq "a push gate with neither jq nor python3 refuses a push named whole" "2" "$rc"
check "and says a reader is missing" "neither jq nor python3" "$out"
out="$(pre_payload "$REPO" "echo one \\
two" | PATH="$NOREADER" bash "$PUSH_GATE" 2>&1)"; rc=$?
check_eq "#3739 and passes a command continued over a line that names no push" "0" "$rc"
check_eq "#3739 saying nothing" "" "$out"
out="$(pre_payload "$REPO" "ls src/{a,b}" | PATH="$NOREADER" bash "$PUSH_GATE" 2>&1)"; rc=$?
check_eq "#5178 a push gate with neither jq nor python3 refuses a command holding a pair of braces, as it does a push named whole" "2" "$rc"
check "#5178 and says a reader is missing" "neither jq nor python3" "$out"
out="$(pre_payload "$REPO" "echo {a b}" | PATH="$NOREADER" bash "$PUSH_GATE" 2>&1)"; rc=$?
check_eq "#5178 control: and passes a command whose braces are no pair, saying nothing" "0|" "$rc|$out"

# 4e. the override: allowed, with a line saying it was skipped.
reset_state
out="$(fire_push "SKIP_PR_REVIEW=1 git push")"; rc=$?
check_eq "the one command override lets the push through" "0" "$rc"
check "and says to tell Dan" "Tell Dan" "$out"
check_eq "without starting a review" "0" "$(calls)"
# #5410: it leaves a mark of the skip for the head it pushed, which the pull request gate reads only
# for its words, and which no gate reads as a review.
skip_head="$(G rev-parse HEAD)"
check "#5410 the skipped push leaves a mark for its head" "skipped=" "$(cat "$(final_of "$skip_head").skipped" 2>/dev/null)"
check_eq "#5410 which outcome reads as skipped" "skipped" "$(bash "$DIR/lib/pr-review.sh" outcome --dir "$REPO" --sha "$skip_head" 2>/dev/null | cut -f1)"
out="$(fire_push "git push")"; rc=$?
check_eq "#5410 control: and a push of that head without the override is still held for its review" "2" "$rc"
runners_done || bad "#5410 the review that push started was still going"
# As one JSON object on stdout: plain stdout from a PreToolUse hook on exit 0 goes to the debug log
# (hooks documentation), so neither Dan nor the session it addresses read it (claude-config#1906).
. "$DIR/lib/hook-notice.sh"
reset_state
skip_json="$(pre_payload "$REPO" "SKIP_PR_REVIEW=1 git push" | bash "$PUSH_GATE" 2>/dev/null)"
check_eq "#1906 the skip is said to Dan as a systemMessage" "" "$(hook_notice_verdict "$skip_json" 'SKIP_PR_REVIEW=1 was set')"
check_eq "#1906 and to the session as PreToolUse context" "PreToolUse" "$(printf '%s' "$skip_json" | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["hookSpecificOutput"]["hookEventName"])
except Exception as e: print("broken: %s" % e)')"

# 4f. a push of the default branch is not a branch push: no review, no wait.
reset_state
G checkout -q main
out="$(fire_push "git push origin main")"; rc=$?
check_eq "a push of the default branch is not gated" "0" "$rc"
check_eq "and starts no review" "0" "$(calls)"
G checkout -q feat/sync

# 4f2. a push whose word a pair of braces makes is the push both shells run, in a payload that
# holds the word nowhere (claude-config#5178).
reset_state
FAKE_CLAUDE_OUT='No issues found.' FAKE_SLEEP_WAITS=1 fire_push "git -cx.y=push push origin feat/sync" >/dev/null
plain5178="$(calls)"
reset_state
FAKE_CLAUDE_OUT='No issues found.' FAKE_SLEEP_WAITS=1 fire_push "git {-cx.y=pu,pu}sh origin feat/sync" >/dev/null
check_eq "#5178 control: the plain push the shells make starts a review" "1" "$plain5178"
check_eq "#5178 a push whose word a pair of braces makes starts the review the plain one does" "$plain5178" "$(calls)"
reset_state
fire_push "ls src/{a,b}" >/dev/null
check_eq "#5178 control: braces that make no push start no review" "0" "$(calls)"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_PUSH_GATE="$PUSH_GATE"
for bp_how in gone cut; do
  hooks_without "$WORKDIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORKDIR/bp-$bp_how"
  PUSH_GATE="$WORKDIR/bp-$bp_how/pr-review-push-gate.sh"
  reset_state
  FAKE_CLAUDE_OUT='No issues found.' FAKE_SLEEP_WAITS=1 fire_push "git {-cx.y=pu,pu}sh origin feat/sync" >/dev/null
  check_eq "#5178 a push whose word a pair of braces makes starts the review the plain one does, with lib/brace-pair.sh $bp_how" "$plain5178" "$(calls)"
  reset_state
  out="$(fire_push "ls src/{a,b}")"; rc=$?
  check_eq "#5178 control: braces that make no push pass in silence and start no review, with lib/brace-pair.sh $bp_how" "0||0" "$rc|$out|$(calls)"
done
PUSH_GATE="$KEPT_PUSH_GATE"

# 4g. a commit and a push in one command: the head being pushed does not exist yet, so nothing can
#     have reviewed it. Refused, asking for the commit first, never judged on the old head.
reset_state
out="$(fire_push "git commit -m x && git push")"; rc=$?
check_eq "a commit chained to a push is refused" "2" "$rc"
check "asking for the commit on its own first" "commit first" "$out"
check_eq "and no review of the old head was started" "0" "$(calls)"

# 4h. a delete push sends no commits. Judged on the push's OWN segment: a delete flag anywhere else
#     in the command (another push, an rm) must not wave a real push through (L673; lessons review).
out="$(fire_push "git push origin --delete feat/old")"; rc=$?
check_eq "a push that only deletes a branch is not gated" "0" "$rc"
out="$(FAKE_SLEEP_WAITS=1 fire_push "git push -d origin feat/old; git push origin feat/sync")"; rc=$?
check_eq "a delete beside a real push does not exempt the real push" "2" "$rc"
check "the real push meets the findings" "deleteEvent still swallows" "$out"
out="$(fire_push "rm -d /tmp/nothing-here && git push origin feat/sync")"; rc=$?
check_eq "an rm -d before a push does not exempt it" "2" "$rc"

# 4i. the gate's own time (claude-config#4715). It ends its own run before the limit its
#     registration gives it and says what it was doing, where Claude Code's limit says nothing of
#     why. A step that does not come back is stood in for by the sleep between two looks at the
#     review, held until this suite lets it go, and the stop is asked for the moment that sleep is
#     holding (PR_REVIEW_PUSH_STOP_WHEN), so the case does not rest on how fast this Mac is (L290).
reset_state
cat > "$FAKEBIN/held-sleep" <<EOS
#!/usr/bin/env bash
# The injected sleep, which also holds once, while the suite's file is there, up to twice the hang
# ceiling, so one that outlived the gate's stop is still there when the suite stops looking, and
# says so if it gave up. Its process id is in the file that says it is holding, whole from the
# moment the file is there.
printf '%s\n' "\$1" >> "\$FAKE_LOG/sleeps"
now="\$(cat "\$FAKE_CLOCK_FILE" 2>/dev/null || echo 1000)"
echo \$((now + \${1%.*})) > "\$FAKE_CLOCK_FILE"
[ -e "$WORKDIR/sleep-holding" ] && exit 0
echo \$\$ > "$WORKDIR/sleep-holding.new"; mv "$WORKDIR/sleep-holding.new" "$WORKDIR/sleep-holding"
t0=\$SECONDS
while [ -e "$WORKDIR/sleep-hold" ] && [ \$((SECONDS - t0)) -lt "\$((\${FAKE_HANG_S:-300} * 2))" ]; do /bin/sleep 0.1; done
[ -e "$WORKDIR/sleep-hold" ] && : > "$WORKDIR/sleep-gave-up"
exit 0
EOS
chmod +x "$FAKEBIN/held-sleep"
: > "$WORKDIR/sleep-hold"; rm -f "$WORKDIR/sleep-holding" "$WORKDIR/sleep-gave-up"
# The reviewer is held too, so the push has a running review to sleep on whatever the machine's speed.
: > "$WORKDIR/hold-4i"
out="$(HOOK_TESTS_RUNNING=1 FAKE_CLAUDE_HOLD="$WORKDIR/hold-4i" PR_REVIEW_PUSH_STOP_WHEN="$WORKDIR/sleep-holding" PR_REVIEW_PUSH_SLEEP="$FAKEBIN/held-sleep" fire_push "git push")"; rc=$?
gave_up=no; [ -e "$WORKDIR/sleep-gave-up" ] && gave_up=yes
# Looked for while its file still holds it: the step the stopped run was waiting on is ended with
# the run, while the review that run started goes on (it is waited for below).
held_step="$(cat "$WORKDIR/sleep-holding" 2>/dev/null)"
if [ -n "$held_step" ] && hang_wait '! kill -0 "$held_step" 2>/dev/null'; then ok
else bad "#4715 the step the stopped run was waiting on is ended with it (pid '${held_step:-none}' is still running)"; fi
rm -f "$WORKDIR/sleep-hold"
check_eq "#4715 a push gate whose step does not come back answers by itself, and refuses" "2" "$rc"
check_eq "#4715 while the step was still held, not once it had given up at the hang ceiling" "no" "$gave_up"
check "#4715 in its own words, as time that ran out" "Out of time, and not a finding: pr-review-push-gate.sh stopped itself" "$out"
check_not "#4359 and not in the words of a run whose answer was lost" "Refusing to push: pr-review-push-gate.sh" "$out"
check "#4715 naming what it was doing" "while it was waiting for the lessons review of" "$out"
[[ "$out" =~ stopped\ itself\ [0-9]+s\ after\ it\ started ]] && ok || bad "#4715 and how long it had waited: ${out:0:600}"
check "#4715 and the limit it stays inside" "the 650s Claude Code gives it" "$out"
check "#4715 saying the review goes on" "goes on in the background, so push again in a while" "$out"
check "#4715 with the override" "SKIP_PR_REVIEW=1" "$out"
rm -f "$WORKDIR/hold-4i"
wait_final "$HEAD_SHA" || bad "#4715 the review that push started finished afterwards"
# The wait for a review still running gets only what is left of the time the gate gives its
# waits. With none left the push is refused at the first look, having slept on nothing. The time
# is ended by a setting read only under the hooks' test marker.
reset_state
: > "$WORKDIR/hold-budget"
out="$(HOOK_TESTS_RUNNING=1 PR_REVIEW_PUSH_BUDGET_SECONDS=0 FAKE_CLAUDE_HOLD="$WORKDIR/hold-budget" fire_push "git push")"; rc=$?
check_eq "#4715 with its time for waits gone, a push whose review is still running is refused" "2" "$rc"
check "#4715 saying the review it started has not finished" "started in the background" "$out"
check "#4715 and that the gate's own time for waits ended the wait" "this push waited 0s for the lessons review and stopped there, because pr-review-push-gate.sh gives its waits" "$out"
check "#4359 in the words for time that ran out" "Out of time, and not a finding:" "$out"
check "#4715 and the limit that sets it" "the 650s Claude Code gives it" "$out"
check_eq "#4715 having slept on nothing" "0" "$(sleeps)"
rm -f "$WORKDIR/hold-budget"
wait_final "$HEAD_SHA" || bad "#4715 the review that push started finished afterwards"
# Outside the hooks' tests the setting is not read.
reset_state
out="$(HOOK_TESTS_RUNNING="" PR_REVIEW_PUSH_BUDGET_SECONDS=0 FAKE_CLAUDE_OUT='No issues found.' FAKE_SLEEP_WAITS=1 fire_push "git push")"; rc=$?
check_eq "#4715 without the test marker the setting is not read, and the push waits for its review" "0" "$rc"
check "#4715 which found nothing" "0 findings" "$out"
# The numbers, held against the limit the registration gives the gate.
gate_number(){ sed -n "s/^$1=\([0-9][0-9]*\)\$/\1/p" "$PUSH_GATE"; }
B_LIMIT="$(gate_number GB_LIMIT)"; B_STOP="$(gate_number GB_STOP)"; B_BUDGET="$(gate_number GB_BUDGET)"
B_REG=""
# shellcheck source=/dev/null
. "$DIR/lib/settings-file.sh" 2>/dev/null && B_REG="$(hook_settings_file "$DIR/..")"
if command -v jq >/dev/null 2>&1 && [ -n "$B_REG" ]; then
  b_declared="$(jq -r '[.hooks[][].hooks[]? | select((.command // "") | endswith("/pr-review-push-gate.sh")) | (.timeout // "none") | tostring] | unique | join(" ")' "$B_REG" 2>/dev/null)"
  check_eq "#4715 the limit the push gate says is the one its registration gives it" "$b_declared" "$B_LIMIT"
else
  echo "SUITE-PART-UNMEASURED the push gate's limit against its registration: jq is not on PATH, or no settings.hooks.json or settings.json is in $DIR/.. to read"
fi
case "$B_LIMIT:$B_STOP:$B_BUDGET" in
  *[!0-9:]*|:*|*::*|*:) bad "#4715 the push gate states its limit, its stop and the time it gives its waits as whole seconds (got '$B_LIMIT', '$B_STOP', '$B_BUDGET')" ;;
  *) [ "$B_BUDGET" -lt "$B_STOP" ] && [ "$B_STOP" -lt "$B_LIMIT" ] && ok \
       || bad "#4715 the time for waits ($B_BUDGET) ends before the stop ($B_STOP), and the stop before the registered limit ($B_LIMIT)" ;;
esac
# The ten minutes a push waits (claude-config#4359; settings, not measured) fit inside the time
# the gate gives its waits,
# and the stop leaves the 20 seconds before the registered limit that the gate's header gives the
# time before its own clock starts, so Claude Code never ends the gate in the middle of a wait.
B_WAIT="$(sed -n 's/^WAIT="\${PR_REVIEW_PUSH_WAIT_SECONDS:-\([0-9][0-9]*\)}"$/\1/p' "$PUSH_GATE")"
check_eq "#4359 the longest a push waits for its review, when nothing sets it, is ten minutes" "600" "$B_WAIT"
case "$B_WAIT:$B_LIMIT:$B_STOP:$B_BUDGET" in
  *[!0-9:]*|:*|*::*|*:) bad "#4359 the push gate's wait and its three numbers are whole seconds (got '$B_WAIT', '$B_LIMIT', '$B_STOP', '$B_BUDGET')" ;;
  *) [ "$B_WAIT" -le "$B_BUDGET" ] && [ $(( B_STOP + 20 )) -le "$B_LIMIT" ] && ok \
       || bad "#4359 the wait ($B_WAIT) fits the time for waits ($B_BUDGET), and the stop ($B_STOP) is 20 seconds or more before the registered limit ($B_LIMIT)" ;;
esac
# The library that keeps the time, gone: a push is refused naming it, never run unbounded.
NO_BUDGET="$WORKDIR/no-budget"; mkdir -p "$NO_BUDGET"
cp "$PUSH_GATE" "$NO_BUDGET/"; cp -RL "$DIR/lib" "$NO_BUDGET/lib"; rm -f "$NO_BUDGET/lib/gate-budget.sh"
reset_state
out="$(pre_payload "$REPO" "git push" | bash "$NO_BUDGET/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "#4715 a push gate with lib/gate-budget.sh gone refuses a push" "2" "$rc"
check "#4715 naming the library" "lib/gate-budget.sh is missing" "$out"
check_eq "#4715 and starts no review it could not wait for in time" "0" "$(calls)"
# There the override is read as everywhere else, as an assignment in front of the push: its words
# anywhere else in the command do not pass the push, and the override itself passes it with the
# notice to Dan.
reset_state
out="$(pre_payload "$REPO" 'echo "SKIP_PR_REVIEW=1 is the override" && git push' | bash "$NO_BUDGET/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "#4715 with the library gone, a push that only quotes the override's words is refused" "2" "$rc"
check "#4715 naming the library" "lib/gate-budget.sh is missing" "$out"
reset_state
out="$(pre_payload "$REPO" "SKIP_PR_REVIEW=1 git push" | bash "$NO_BUDGET/pr-review-push-gate.sh" 2>&1)"; rc=$?
check_eq "#4715 with the library gone, the override in front of the push still passes it" "0" "$rc"
check "#4715 and says so to Dan" "SKIP_PR_REVIEW=1 was set, so this push was NOT held for the lessons review" "$out"
check "#5410 and leaves the same mark of the skip as with the library there" "skipped=" "$(cat "$(final_of "$(G rev-parse HEAD)").skipped" 2>/dev/null)"

# ===========================================================================================
# 5. The commit starts the review, so it has usually finished by the push.
# ===========================================================================================
reset_state
out="$(fire_commit "git commit -m two" 1)"
check_eq "a failed commit starts nothing" "0" "$(calls)"
check_eq "and says nothing" "" "$out"
out="$(fire_commit "git commit -m two" 0)"
check "a commit on a branch starts the review of its head" "started" "$out"
wait_final "$HEAD_SHA" && ok || bad "the commit's review finished"
check_eq "one review" "1" "$(calls)"
out="$(FAKE_SLEEP_WAITS=1 fire_push "git push")"; rc=$?
check_eq "the push meets the commit's findings" "2" "$rc"
check_eq "without a second review" "1" "$(calls)"
check_eq "and without waiting" "0" "$(sleeps)"
reset_state
G checkout -q main
out="$(fire_commit "git commit -m on-main" 0)"
check_eq "a commit on the default branch starts no review" "0" "$(calls)"
G checkout -q feat/sync
out="$(fire_commit "echo 'git commit -m x'" 0)"
check_eq "a command that only mentions a commit starts no review" "0" "$(calls)"

# ===========================================================================================
# 6. The gate judges the repository the push runs in, read from the LAST cd before it on any line,
#    and never fires on a push that is only text (claude-config#1017). On 2026-10-09 a push from one
#    worktree, its cd on a line after a heredoc, was refused twice with another repository's
#    findings, and a read only command naming the push verb inside quoted test strings was refused
#    too. OTHER is a checkout standing on the default branch, which the gate does not hold, so a
#    push judged in the wrong one of the two repositories shows as the wrong exit code.
# ===========================================================================================
OTHER="$WORKDIR/other"
git clone -q "$ORIGIN" "$OTHER" 2>/dev/null
fire_push_in(){ pre_payload "$1" "$2" | bash "$PUSH_GATE" 2>&1; }

reset_state
out="$(FAKE_SLEEP_WAITS=1 fire_push_in "$OTHER" $'cat > /dev/null <<\'EOF\'\nit\'s a note\nEOF\ncd '"$REPO"' && git push -u origin feat/sync')"; rc=$?
check_eq "a push whose cd follows a heredoc is judged in the cd's repository, not the session's" "2" "$rc"
check "and meets that branch's findings" "deleteEvent still swallows" "$out"
check_eq "one review, of that branch" "1" "$(calls)"

reset_state
out="$(fire_push_in "$REPO" $'cd '"$REPO"$' && git status\ncd '"$OTHER"' && git push origin main')"; rc=$?
check_eq "of two cds before a push, the last one names the repository judged" "0" "$rc"
check_eq "so the default branch push it really is starts no review" "0" "$(calls)"

reset_state
out="$(fire_push_in "$REPO" $'# don\'t push from here\nbash t.sh \'cd /x && git push origin main\' "git push -u origin feat"')"; rc=$?
check_eq "a read only command naming the push verb only in a comment and quoted strings is not held" "0" "$rc"
check_eq "and the gate says nothing" "" "$out"
check_eq "and starts no review" "0" "$(calls)"

out="$(fire_push_in "$REPO" $'git commit -m "$(cat <<\'EOF\'\nfix: the gate read "cd /x; git push origin " as a push\nEOF\n)"')"; rc=$?
check_eq "a commit whose message quotes a push is not refused as a commit and a push" "0" "$rc"
check_eq "and the gate says nothing about it" "" "$out"

# A push after a reserved word was seen by no push gate; it is held now (#1017).
reset_state
out="$(FAKE_SLEEP_WAITS=1 fire_push_in "$OTHER" "cd $REPO; if true; then git push -u origin feat/sync; fi")"; rc=$?
check_eq "a push right after an if's then is held" "2" "$rc"
check "and meets the branch's findings" "deleteEvent still swallows" "$out"
out="$(fire_push_in "$OTHER" "for r in a; do git -C $REPO push origin feat/sync; done")"; rc=$?
check_eq "a git -C push inside a loop is held in the -C repository" "2" "$rc"

# Nothing the gate held before is let through: the plain shapes, from a session in another checkout.
for c in "cd $REPO && git push" "(cd $REPO && git push origin feat/sync)" "git -C $REPO push" \
         $'git status\ncd '"$REPO"$'\ngit push'; do
  out="$(fire_push_in "$OTHER" "$c")"; rc=$?
  check_eq "still held: $c" "2" "$rc"
done

# The commit time start asks where the COMMIT runs, not where a push later in the command does.
reset_state
out="$(python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]},"tool_response":{"exit_code":0}}))' \
  "$OTHER" $'cd '"$REPO"$' && git commit -m two\ncd '"$OTHER"$'\ngit status' | bash "$COMMIT_HOOK" 2>&1)"
check "a commit's review starts in the repository the commit's cd names, from a session elsewhere" "started" "$out"
wait_final "$HEAD_SHA" && ok || bad "the commit's review of its own branch finished"

# ===========================================================================================
# 7. EVERY push in a command is judged, not only the first (claude-config#1062). The gate judged the
#    first push's repository, so with OTHER's default branch push first (which the gate does not
#    hold) the push of REPO's branch, whose review has unread findings, went out unjudged. A command
#    pushing from more than one repository is refused now, naming them.
# ===========================================================================================
reset_state
out="$(fire_push_in "$OTHER" "cd $OTHER && git push origin main; cd $REPO && git push -u origin feat/sync")"; rc=$?
check_eq "a second push, into a repository with unread findings, is no longer passed over" "2" "$rc"
check "and the refusal says the command pushes from more than one repository" "more than one repository" "$out"
check "naming the second" "$REPO" "$out"
out="$(fire_push_in "$OTHER" "git push origin main && git -C $REPO push origin feat/sync")"; rc=$?
check_eq "the same with the second push named by git -C" "2" "$rc"
out="$(fire_push_in "$OTHER" "cd $OTHER && git push origin main; cd $OTHER && git push origin main:other")"; rc=$?
check_eq "control: two pushes from one repository on its default branch are still not held" "0" "$rc"

# The commit time start acts on EVERY repository a command commits in, since starting a review is
# something it can do for each: OTHER's commit first used to be the only one looked at, and OTHER
# stands on its default branch, so REPO's commit started nothing.
reset_state
out="$(python3 -c 'import json,sys; print(json.dumps({"session_id":"s1","cwd":sys.argv[1],"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":sys.argv[2]},"tool_response":{"exit_code":0}}))' \
  "$OTHER" "cd $OTHER && git commit -m a; cd $REPO && git commit -m two" | bash "$COMMIT_HOOK" 2>&1)"
check "commits in two repositories start the review in the second too" "started" "$out"
wait_final "$HEAD_SHA" && ok || bad "the second repository's review finished"
check_eq "one review, of the branch that is not a default branch" "1" "$(calls)"

# The merge gate judged the FIRST merge in a command, and read the key from the first merge carrying
# one, so a merge presenting the key followed by a merge of another pull request went through on the
# first one's reading (claude-config#1062). It refuses a command merging more than one now.
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/sync"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_merge "gh pr merge 7 --squash")"; rc=$?
check_eq "the commit's findings hold the merge" "2" "$rc"
mk="$(key_in "$out")"
out="$(fire_merge "PR_REVIEW_READ=$mk gh pr merge 7 --squash")"; rc=$?
check_eq "control: one merge presenting its key goes through" "0" "$rc"
out="$(fire_merge "PR_REVIEW_READ=$mk gh pr merge 7 --squash && gh pr merge 8 --squash")"; rc=$?
check_eq "a second merge, of another pull request, no longer goes through on the first one's key" "2" "$rc"
check "and the refusal says the command merges more than one pull request" "more than one pull request" "$out"

# Minor findings are advisory (claude-config#1356): a push whose review found only minor ones goes
# through with no read key, and the findings reach the session as additionalContext and Dan as a
# systemMessage, since a PreToolUse hook's plain stdout on an allow reaches neither. A major one
# beside them still holds the push.
PM1='App/Sync.swift:1: the comment says seconds but the value is milliseconds (L118). Should be: say milliseconds. [severity: minor]'
PMJ='App/Sync.swift:2: deleteEvent swallows the error createEvent reports (L215). Should be: report it the same way. [severity: major]'
json_field(){ python3 -c 'import json,sys
try:
    v = json.loads(sys.stdin.read())
except ValueError:
    v = {}
for k in sys.argv[1].split("."):
    v = v.get(k, "") if isinstance(v, dict) else ""
print(v)' "$1"; }
G checkout -q feat/sync
HEAD_SHA="$(G rev-parse HEAD)"
reset_state
mkdir -p "$AI_REVIEW_STATE_DIR"
printf 'repo=repo\nbranch=feat/sync\nsha=%s\nstarted=1\nfinished=11\nstatus=ok\nkind=pr\nfindings=1\n\n%s\n' "$HEAD_SHA" "$PM1" > "$(final_of "$HEAD_SHA")"
out="$(fire_push "git push -u origin feat/sync")"; rc=$?
check_eq "#1356 a push whose review found only minor findings is allowed" "0" "$rc"
check "#1356 handing them to the session as advisory" "$PM1" "$(json_field hookSpecificOutput.additionalContext <<<"$out")"
check "#1356 saying they need no fix round" "need no fix round" "$(json_field hookSpecificOutput.additionalContext <<<"$out")"
check "#1356 and showing them to Dan" "$PM1" "$(json_field systemMessage <<<"$out")"
check_not "#1356 with no read key" "PR_REVIEW_READ=" "$out"
printf 'repo=repo\nbranch=feat/sync\nsha=%s\nstarted=1\nfinished=12\nstatus=ok\nkind=pr\nfindings=2\n\n%s\n%s\n' "$HEAD_SHA" "$PM1" "$PMJ" > "$(final_of "$HEAD_SHA")"
out="$(fire_push "git push -u origin feat/sync")"; rc=$?
check_eq "#1356 a major finding beside a minor one still holds the push" "2" "$rc"
check "#1356 listing the minor one apart as advisory" "Advisory, minor findings" "$out"

# After three rounds of findings, step back (claude-config#1358): the third push whose review's
# findings stop it carries, in the push gate's own refusal, the request to step back and reconsider
# the approach, with the findings and their key as before. Each round here is a real review of a new
# head, started by the push and waited for, never a hand written file.
G checkout -q feat/sync
reset_state
printf 'func roundOne() {}\n' >> "$REPO/App/Sync.swift"; G commit -q -am "round one"
out="$(FAKE_SLEEP_WAITS=1 fire_push "git push -u origin feat/sync")"; rc=$?
check_eq "#1358 the first push with findings is refused" "2" "$rc"
check_not "#1358 without asking to step back" "Step back" "$out"
printf 'func roundTwo() {}\n' >> "$REPO/App/Sync.swift"; G commit -q -am "round two"
out="$(FAKE_SLEEP_WAITS=1 fire_push "git push -u origin feat/sync")"; rc=$?
check_eq "#1358 the second is refused" "2" "$rc"
check_not "#1358 still without asking to step back" "Step back" "$out"
printf 'func roundThree() {}\n' >> "$REPO/App/Sync.swift"; G commit -q -am "round three"
out="$(FAKE_SLEEP_WAITS=1 fire_push "git push -u origin feat/sync")"; rc=$?
check_eq "#1358 the third is refused as a round always is" "2" "$rc"
check "#1358 and the push gate's refusal asks to step back" "Step back: this is round 3 of" "$out"
check "#1358 to reconsider the approach" "reconsider the approach" "$out"
pk="$(key_in "$out")"
[ -n "$pk" ] && ok || bad "#1358 the refusal still names a read key: $out"
out="$(fire_push "PR_REVIEW_READ=$pk git push -u origin feat/sync")"; rc=$?
check_eq "#1358 and the key still lets the push through: no new block" "0" "$rc"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
