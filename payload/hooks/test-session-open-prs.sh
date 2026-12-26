#!/usr/bin/env bash
# Tests for session-open-prs.sh, the end of turn check that tells a session which pull requests it
# opened are still open and Dan's, before it ends (claude-config#4691).
#
# A pull request counts as this session's only when the transcript holds its own `gh pr create`
# call with a result that is that pull request's link. One it only viewed, merged or was linked to
# is another session's to settle. What it is told to do with each is the sorter's answer
# (skills/next-issue/old-pull-requests.py): merge through the check, or what keeps it from merging.
#
# gh is the next-issue skill's fake (skills/next-issue/tests/fake-gh.py), so nothing reaches
# GitHub; CLAUDE_HOME and the sleep record are throwaways, so nothing touches the real ~/.claude.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/session-open-prs.sh"
HELPER="$DIR/../skills/next-issue/old-pull-requests.py"
FAKE="$DIR/../skills/next-issue/tests/fake-gh.py"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
same(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected [$2], got [$3]"; fi; }
has(){ case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in [$3]" ;; esac; }
lacks(){ case "$3" in *"$2"*) check "$1" "unexpected [$2] in [$3]" ;; *) check "$1" ok ;; esac; }

S="$(mktemp -d "${TMPDIR:-/tmp}/session-open-prs-test.XXXXXXXX")"
trap 'rm -rf "$S"' EXIT
G="$S/gh"; mkdir -p "$G"
printf '#!/bin/bash\nexec python3 -I %q "$@"\n' "$FAKE" > "$S/gh-run"; chmod +x "$S/gh-run"
printf '["dan-a","dan-b"]\n' > "$G/accounts.json"
T="$S/t.jsonl"; : > "$T"
ids=0

# What Claude Code writes when a session touches a pull request in any way, a view included.
link(){ printf '{"type":"pr-link","prNumber":%s,"prRepository":"%s"}\n' "$2" "$1" >> "$T"; }
# bash_call <command> <result> [is_error]: one Bash call of the session's own, and its result.
bash_call(){
  ids=$((ids + 1))
  python3 -I -c '
import json, sys
cmd, result, err, n = sys.argv[1], sys.argv[2], sys.argv[3] == "true", sys.argv[4]
print(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "toolu_" + n, "name": "Bash", "input": {"command": cmd}}]}}))
print(json.dumps({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "toolu_" + n, "content": result, "is_error": err}]}}))
' "$1" "$2" "${3:-false}" "$ids" >> "$T"
}
# created <owner/name> <n>: the session opened this pull request itself.
created(){ bash_call "cd /repo && GH_TOKEN=\"\$(gh auth token -u dan-a)\" gh pr create --title 'Change $2' --body-file /tmp/b.md" "Creating pull request for fix/x into main in $1

https://github.com/$1/pull/$2"; link "$1" "$2"; }
# pr <n> <state> <login> [more fields, each written ,"key":value]: one pull request as gh answers it.
pr(){ printf '{"number":%s,"title":"Change %s","state":"%s","author":{"login":"%s"},"createdAt":"2026-12-08T10:00:00Z","body":"","headRefName":"fix/x","baseRefName":"main","isCrossRepository":false,"closingIssuesReferences":[]%s}' "$1" "$1" "$2" "$3" "${4:-}"; }
listing(){ local f="$G/prs-$(printf '%s' "$1" | tr / _).json"; shift; local IFS=,; printf '[%s]\n' "$*" > "$f"; }

# On a loaded Mac the stand in gh (a Python process behind the allowance helper) can outrun the
# hook's own limits on a gh call and on its reading, so a case reading an answer would fail on the
# clock, not on the hook. A case not about those limits waits for the answer, bounded only by these
# and the suite's own wall clock; the slow cases set GH_TIMEOUT and DEADLINE to test the limits.
WAIT_GH=300; WAIT_ALL=600
# fire [stop_hook_active]: runs the hook as Claude Code does at the end of a turn; sets out and code.
fire(){
  : > "$G/calls"
  out="$(printf '{"session_id":"%s","transcript_path":"%s","stop_hook_active":%s}' "${SID:-s1}" "$T" "${1:-false}" \
    | env CLAUDE_HOME="$S/claude" CLAUDE_SLEEP_RECORD="$S/no-sleep.json" OLD_PRS_GH="$S/gh-run" FAKE_GH_DIR="$G" \
      ${DETACHED:+CLAUDE_DETACHED_RUN=1} OLD_PRS_GH_TIMEOUT="${GH_TIMEOUT:-$WAIT_GH}" OLD_PRS_DEADLINE="${DEADLINE:-$WAIT_ALL}" \
      bash "$HOOK" 2>"$S/err")"
  code=$?
}

# ==== a pull request the session only looked at is not its to settle ====
link o/r 3
bash_call "gh pr view 3 --repo o/r --json url --jq .url" "https://github.com/o/r/pull/3"
bash_call "echo 'next: gh pr create for the follow up'; gh pr view 4 --repo o/r --json url --jq .url" "next: gh pr create for the follow up
https://github.com/o/r/pull/4"
link o/r 4
bash_call "gh pr create --title again --body x" "a pull request for branch \"fix/x\" into branch \"main\" already exists:
https://github.com/o/r/pull/2" true
link o/r 2
listing o/r "$(pr 2 OPEN dan-a)" "$(pr 3 OPEN dan-a)" "$(pr 4 OPEN dan-a)"
fire
same "viewed: the hook exits 0" 0 "$code"
same "viewed: a pull request it viewed, named beside a create it only wrote about, or failed to open says nothing" "" "$out"
same "viewed: and GitHub is asked nothing" "" "$(cat "$G/calls")"

# ==== one it opened that may merge is handed to the sorter's check, once ====
created o/r 5
listing o/r "$(pr 2 OPEN dan-a)" "$(pr 3 OPEN dan-a)" "$(pr 4 OPEN dan-a)" "$(pr 5 OPEN dan-a)"
fire
same "opened: the hook exits 0" 0 "$code"
has "opened: it blocks the stop so the session settles it" '"decision": "block"' "$out"
has "opened: naming the pull request and its title" "o/r#5 (Change 5)" "$out"
lacks "opened: and none it only looked at" "o/r#3" "$out"
has "opened: the merge goes through the sorter's check, in one command with the watcher" "old-pull-requests.py check 5 --own --repo o/r && bash ~/.claude/hooks/lib/merge-when-ready.sh 5 --repo o/r" "$out"
same "opened: no merge is told without the check before it" 1 "$(printf '%s' "$out" | grep -o 'merge-when-ready.sh' | wc -l | tr -d ' ')"
lacks "opened: a repository whose base branch holds no areas.json is handed no verification step" "merge_check.py need" "$out"
# The command as handed over, run from the folder of another repository whose own #5 has a conflict.
printf '[%s]\n' "$(pr 5 OPEN dan-a ',"mergeable":"CONFLICTING"')" > "$G/prs.json"
handed=""; [[ "$out" =~ (check\ 5\ --own[^\&]*) ]] && handed="${BASH_REMATCH[1]}"
: > "$G/calls"
(cd "$S" && OLD_PRS_GH="$S/gh-run" FAKE_GH_DIR="$G" OLD_PRS_LISTS="$S/lists" OLD_PRS_GH_TIMEOUT="$WAIT_GH" python3 "$HELPER" $handed > "$S/handed.out" 2>&1)
same "opened: that check, run from another repository's folder, passes on the named repository's pull request" 0 "$?"
has "opened: reading the named repository, not the folder's" "pr view 5 --repo o/r" "$(cat "$G/calls")"
rm -f "$G/prs.json"
fire
same "opened: said once, so the next turn end is quiet" "" "$out"
same "opened: and asks GitHub nothing more about it" "" "$(cat "$G/calls")"
# Claude Code can write a call to the transcript a second time, after its result.
grep '"tool_use"' "$T" | tail -1 >> "$T"
fire
same "opened: a call written twice awaits no second result" "[]" "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["pending"])' "$S/claude/state/session-open-prs/s1.json")"

# ==== one that is not ready to merge is said, and is Dan's to answer where the session cannot fix it ====
created o/r 6
listing o/r "$(pr 5 OPEN dan-a)" "$(pr 6 OPEN dan-a ',"mergeable":"CONFLICTING"')"
fire
has "ask: says it is not ready to merge, with the sorter's reason" "o/r#6 (Change 6) is not ready to merge: it conflicts with its base" "$out"
has "ask: tells the session to ask Dan when it is not the session's to put right" "mcp__scope-modes__leave_pr_open" "$out"
has "ask: and never to close it without his answer" "Never close it without his answer" "$out"
has "ask: its merge still goes through the check, which refuses it until it is ready" "check 6 --own --repo o/r && bash ~/.claude/hooks/lib/merge-when-ready.sh 6 --repo o/r" "$out"

# ==== merged, closed, someone else's, or put to Dan: nothing to say ====
created o/r 7; created o/r 8; created o/r 9
listing o/r "$(pr 7 MERGED dan-a)" "$(pr 8 OPEN teammate)" "$(pr 9 OPEN dan-b)"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_l","name":"mcp__scope-modes__leave_pr_open","input":{"pr":9,"recommend":"Leave it open","reason":"r"}}]}}\n' >> "$T"
fire
same "settled: a merged one, a teammate's and one put to Dan say nothing" "" "$out"
fire
lacks "settled: a merged one is not asked about again" "pr view 7" "$(cat "$G/calls")"

# ==== a read that fails is said in one line each time, never read as closed ====
created o/x 10
touch "$G/prs-o_x.json.fail"
fire
has "fail: says the pull request could not be read" "could not read o/x#10" "$out"
has "fail: with GitHub's answer" "HTTP 502" "$out"
same "fail: in one line" 1 "$(printf '%s\n' "$out" | wc -l | tr -d ' ')"
fire
has "fail: said again at the next turn end, never gone quiet while it still cannot read" "could not read o/x#10" "$out"
rm -f "$G/prs-o_x.json.fail"; listing o/x "$(pr 10 OPEN dan-a)"
fire
has "fail: once it can be read, an open one is told" "o/x#10 (Change 10)" "$out"

# ==== a GitHub that does not answer costs seconds, not the hook's whole minute ====
created o/x 11; created o/x 12; created o/x 13
listing o/x "$(pr 11 OPEN dan-a)" "$(pr 12 OPEN dan-a)" "$(pr 13 OPEN dan-a)"
printf '30\n' > "$G/slow"
wall_begin open-prs-slow
GH_TIMEOUT=2 DEADLINE=4 fire
if wall_within 25 30; then check "slow: three unread pull requests end at the time allowed, not at three waits each ($WALL_SAID)" ok; else check "slow: three unread pull requests end at the time allowed, not at three waits each" "$WALL_SAID"; fi
has "slow: and it says it could not read" "could not read o/x#11" "$out"
has "slow: and how many it never reached, which is not a failed reading of them" "2 more were not reached in the time allowed" "$out"
GH_TIMEOUT=2 DEADLINE=4 fire
has "slow: the next turn end says so again" "could not read o/x#11" "$out"
rm -f "$G/slow"

# ==== the hook stands down ====
T="$S/t3.jsonl"; : > "$T"; SID=s2
created o/r 14; listing o/r "$(pr 14 OPEN dan-a)"
fire true
same "stand down: on its own continuation" "" "$out"
DETACHED=1 fire
same "stand down: in a detached run" "" "$out"
touch "$T.skip-stop-hooks"; fire; rm -f "$T.skip-stop-hooks"
same "stand down: with the conversation's skip file" "" "$out"
fire
has "stand down: none of those used up the telling" "o/r#14" "$out"

# ==== nothing opened asks GitHub nothing ====
T="$S/t2.jsonl"; : > "$T"; SID=s3
bash_call "ls" "README.md"
fire
same "none: no pull request opened says nothing" "" "$out"
same "none: and runs no gh" "" "$(cat "$G/calls")"

# ==== its own pull request waits for its checks through the watcher, and a failed check is said ====
T="$S/t5.jsonl"; : > "$T"; SID=s5
created o/v 41; created o/v 42; created o/v 43
listing o/v \
  "$(pr 41 OPEN dan-a ',"mergeable":"UNKNOWN","statusCheckRollup":[{"__typename":"CheckRun","name":"tests","status":"IN_PROGRESS","conclusion":""}]')" \
  "$(pr 42 OPEN dan-a ',"mergeable":"MERGEABLE","statusCheckRollup":[{"__typename":"CheckRun","name":"tests","status":"COMPLETED","conclusion":"FAILURE"}]')" \
  "$(pr 43 OPEN dan-a ',"isDraft":true')"
fire
has "own: checks still running are the watcher's to wait on" "o/v#41 (Change 41) may merge: " "$out"
# GitHub had not said whether #41 conflicts, so its words say so and never claim no conflict (#5098).
has "own: a conflict state GitHub has not said is told as that" "o/v#41 (Change 41) may merge: GitHub has not said whether it conflicts with its base, and none of its checks has failed" "$out"
has "own: a failed check is said, by name" "o/v#42 (Change 42) is not ready to merge: 1 check did not pass (tests)" "$out"
has "own: a draft is said" "o/v#43 (Change 43) is not ready to merge: it is a draft" "$out"
lacks "own: what a pull request changes is never read" "pr diff" "$(cat "$G/calls")"

# ==== every way a session writes gh pr create counts as its own ====
T="$S/t4.jsonl"; : > "$T"; SID=s4
opened(){ bash_call "$1" "https://github.com/o/w/pull/$2"; }
opened 'GH_TOKEN=$(gh auth token -u dan-a) gh pr create --title T --body B' 31
opened 'cd /repo && GH_TOKEN=$(gh auth token -u dan-a) GH_PAGER= gh pr create --fill' 32
opened "git push -u origin fix/x && gh pr create --title 'T' --body-file /tmp/b.md" 33
opened 'env GH_TOKEN=abc gh pr create --fill' 34
opened 'rtk gh pr create --fill --draft' 35
opened 'GH_TOKEN=`gh auth token -u dan-a` /opt/homebrew/bin/gh pr create --fill' 36
opened "GH_TOKEN='a b' GH_HOST=\"github.com\" gh pr create --fill" 37
bash_call 'echo "$(gh auth token -u dan-a | wc -c) then gh pr create"; gh pr view 38 --repo o/w --json url --jq .url' "5 then gh pr create
https://github.com/o/w/pull/38"
opened "bash -c 'gh pr create --fill'" 51
opened 'gh -R o/w pr create --fill' 52
opened 'noglob gh pr create --fill' 53
bash_call "# gh pr create
gh pr view 54 --repo o/w --json url --jq .url" "https://github.com/o/w/pull/54"
bash_call "cat <<'EOF' > next.md
gh pr create
EOF
gh pr view 55 --repo o/w --json url --jq .url" "https://github.com/o/w/pull/55"
listing o/w "$(pr 31 OPEN dan-a)" "$(pr 32 OPEN dan-a)" "$(pr 33 OPEN dan-a)" "$(pr 34 OPEN dan-a)" "$(pr 35 OPEN dan-a)" \
  "$(pr 36 OPEN dan-a)" "$(pr 37 OPEN dan-a)" "$(pr 38 OPEN dan-a)" "$(pr 51 OPEN dan-a)" "$(pr 52 OPEN dan-a)" \
  "$(pr 53 OPEN dan-a)" "$(pr 54 OPEN dan-a)" "$(pr 55 OPEN dan-a)"
fire
has "create: a token from an unquoted command substitution" "o/w#31 (" "$out"
has "create: after cd, with a second variable, and --fill" "o/w#32 (" "$out"
has "create: after a push, with --body-file" "o/w#33 (" "$out"
has "create: under env" "o/w#34 (" "$out"
has "create: through rtk" "o/w#35 (" "$out"
has "create: a token in backticks, and gh by its path" "o/w#36 (" "$out"
has "create: values in quotes" "o/w#37 (" "$out"
lacks "create: the words in a string, beside a view, open nothing" "o/w#38" "$out"
has "create: in a string handed to a shell" "o/w#51 (" "$out"
has "create: with gh's own flag before the subcommand" "o/w#52 (" "$out"
has "create: behind a zsh precommand word" "o/w#53 (" "$out"
lacks "create: the words in a comment, beside a view, open nothing" "o/w#54" "$out"
lacks "create: the words in a heredoc's body, beside a view, open nothing" "o/w#55" "$out"

# ==== a reader that cannot be loaded is said, and the command is read again once it can be ====
# lib/session-open-prs.py run from a folder without lib/shell-words.py beside it.
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$S/alone" session-open-prs.py >/dev/null
T="$S/t6.jsonl"; : > "$T"
created o/w 61
listing o/w "$(pr 61 OPEN dan-a)"
lone(){ out="$(env OLD_PRS_GH="$S/gh-run" FAKE_GH_DIR="$G" OLD_PRS_GH_TIMEOUT="$WAIT_GH" OLD_PRS_DEADLINE="$WAIT_ALL" python3 "$1/session-open-prs.py" --transcript "$T" --session s6 \
  --state-dir "$S/claude/state/session-open-prs" --helper "$HELPER" 2>"$S/err")"; code=$?; }
lone "$S/alone"
same "no reader: the check exits 0" 0 "$code"
has "no reader: it says it could not read whether a command opened a pull request" "could not read whether this session's commands opened a pull request" "$out"
has "no reader: naming what could not be loaded" "shell-words.py could not be loaded" "$out"
lone "$DIR/lib"
has "no reader: once the reader is there, the command left unread is read and told" "o/w#61 (Change 61)" "$out"

# ==== a sorter's answer holding a byte that is not UTF-8 is read, never a crash ====
printf '#!/usr/bin/env python3\nimport sys\nsys.stdout.buffer.write(b"OPEN\\to/w#71\\tmerge\\tready to merge\\tChange 71 \\xff\\n")\n' > "$S/bad-helper.py"
T="$S/t7.jsonl"; : > "$T"
created o/w 71
out="$(LC_ALL=C python3 "$DIR/lib/session-open-prs.py" --transcript "$T" --session s7 \
  --state-dir "$S/claude/state/session-open-prs" --helper "$S/bad-helper.py" 2>"$S/err")"; code=$?
same "bad byte from the sorter: the check exits 0" 0 "$code"
has "bad byte from the sorter: the pull request is still told" "o/w#71 (Change 71" "$out"
lacks "bad byte from the sorter: and nothing raised" "Traceback" "$(cat "$S/err")"

# ==== a check that fails unexpectedly says so in its block, and still lets the turn go on ====
# Its state folder cannot be made, because a file stands where the folder would go (#4718).
T="$S/t8.jsonl"; : > "$T"
created o/w 81
listing o/w "$(pr 81 OPEN dan-a)"
printf 'not a folder\n' > "$S/home-file"
mkdir -p "$S/tmp"
# crash <session> <home>: the hook at a turn end whose state folder sits under <home>; sets out and code.
crash(){
  out="$(printf '{"session_id":"%s","transcript_path":"%s","stop_hook_active":false}' "$1" "$T" \
    | env CLAUDE_HOME="$2" TMPDIR="$S/tmp" CLAUDE_SLEEP_RECORD="$S/no-sleep.json" OLD_PRS_GH="$S/gh-run" FAKE_GH_DIR="$G" \
      OLD_PRS_GH_TIMEOUT="$WAIT_GH" OLD_PRS_DEADLINE="$WAIT_ALL" bash "$HOOK" 2>"$S/err")"; code=$?
}
crash s8 "$S/home-file"
same "crash: the hook still exits 0, so the turn is not stopped by an error" 0 "$code"
same "crash: what it prints is the block's JSON" "block" "$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("decision"))' 2>&1)"
has "crash: the block says the open pull request check could not run" "OPEN PULL REQUESTS: this check could not run" "$out"
has "crash: naming the exception's type" "NotADirectoryError" "$out"
has "crash: and its message" "home-file/state" "$out"
lacks "crash: never the traceback" "Traceback" "$out"
crash s8 "$S/home-file"
same "crash: the same fault is said once a session, so a lasting one does not hold every turn end" "" "$out"
same "crash: and the hook still exits 0 when it says nothing" 0 "$code"
crash s9 "$S/home-file"
has "crash: another session is told the same fault" "OPEN PULL REQUESTS: this check could not run" "$out"
long="$S/$(printf 'x%.0s' $(seq 1 240))"
printf 'not a folder\n' > "$long"
crash s8 "$long"
has "crash: a different fault in the same session is said" "OPEN PULL REQUESTS: this check could not run" "$out"
same "crash: the exception's words are cut to 200 characters" "200 ..." \
  "$(printf '%s' "$out" | python3 -c 'import json,re,sys; w=re.search(r"could not run \((.*)\), so whether", json.load(sys.stdin)["reason"]).group(1); print(len(w), w[-3:])' 2>&1)"

# ==== a repository that asks for verification runs is handed the step that asks whether this one needs a run ====
# The merge check refuses a merge with no run attempted at its head (claude-config#5284), so the
# command a session is handed here must not lead it straight into that refusal.
T="$S/t10.jsonl"; : > "$T"; SID=s10
created o/v 90; created o/v 91
listing o/v "$(pr 90 OPEN dan-a)" "$(pr 91 OPEN dan-a ',"mergeable":"CONFLICTING"')"
touch "$G/areas-o_v"
fire
has "runs: one that may merge is told to ask whether it needs a run first" "python3 ~/.claude/skills/verification-guides/scripts/merge_check.py need --repo o/v --pr 90" "$out"
has "runs: and what to do where the answer is run" "RUN step" "$out"
has "runs: before the same check and watcher as any other" "old-pull-requests.py check 90 --own --repo o/v && bash ~/.claude/hooks/lib/merge-when-ready.sh 90 --repo o/v" "$out"
has "runs: one not ready to merge is told the same step for when it is" "merge_check.py need --repo o/v --pr 91" "$out"
has "runs: read at the pull request's base branch" "contents/.claude/verification/areas.json?ref=main" "$(cat "$G/calls")"
T="$S/t11.jsonl"; : > "$T"; SID=s11
created o/u 92
listing o/u "$(pr 92 OPEN dan-a)"
touch "$G/areas-o_u.fail"
fire
has "runs: where GitHub did not answer for areas.json the pull request is still told" "o/u#92 (Change 92)" "$out"
has "runs: with the step, since the need command answers for a repository that asks for none" "merge_check.py need --repo o/u --pr 92" "$out"
has "runs: and says that it could not be read" "could not be read" "$out"
unset SID

# ==== it is wired as a Stop hook ====
. "$DIR/lib/settings-file.sh"
has "wired: registered under Stop" "session-open-prs.sh" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(d["hooks"]["Stop"]))' "$(hook_settings_file "$DIR/..")")"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
