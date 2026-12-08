#!/usr/bin/env bash
# Tests for session-open-prs.sh, the end of turn check that tells a session which pull requests it
# opened are still open and Dan's, before it ends (claude-config#4691).
#
# A pull request counts as this session's only when the transcript holds its own `gh pr create`
# call with a result that is that pull request's link. One it only viewed, merged or was linked to
# is another session's to settle. What it is told to do with each is the sorter's answer
# (skills/next-issue/old-pull-requests.py): merge through the check, or ask Dan.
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
FAKE="$DIR/../skills/next-issue/tests/fake-gh.py"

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
pr(){ printf '{"number":%s,"title":"Change %s","state":"%s","author":{"login":"%s"},"createdAt":"2026-12-08T10:00:00Z","isDraft":false,"body":"","headRefName":"fix/x","changedFiles":1,"files":[{"path":"%s"}],"closingIssuesReferences":[]}' "$1" "$1" "$2" "$3" "${4:-README.md}"; }
listing(){ local f="$G/prs-$(printf '%s' "$1" | tr / _).json"; shift; local IFS=,; printf '[%s]\n' "$*" > "$f"; }
plain_diff(){ printf 'diff --git a/README.md b/README.md\n--- a/README.md\n+++ b/README.md\n@@ -1 +1,2 @@\n Old line\n+A new line.\n' > "$G/diff-$1.patch"; }

# fire [stop_hook_active]: runs the hook as Claude Code does at the end of a turn; sets out and code.
fire(){
  : > "$G/calls"
  out="$(printf '{"session_id":"%s","transcript_path":"%s","stop_hook_active":%s}' "${SID:-s1}" "$T" "${1:-false}" \
    | env CLAUDE_HOME="$S/home" CLAUDE_SLEEP_RECORD="$S/no-sleep.json" OLD_PRS_GH="$S/gh-run" FAKE_GH_DIR="$G" \
      ${DETACHED:+CLAUDE_DETACHED_RUN=1} ${GH_TIMEOUT:+OLD_PRS_GH_TIMEOUT=$GH_TIMEOUT} ${DEADLINE:+OLD_PRS_DEADLINE=$DEADLINE} \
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
plain_diff 5
fire
same "opened: the hook exits 0" 0 "$code"
has "opened: it blocks the stop so the session settles it" '"decision": "block"' "$out"
has "opened: naming the pull request and its title" "o/r#5 (Change 5)" "$out"
lacks "opened: and none it only looked at" "o/r#3" "$out"
has "opened: the merge goes through the sorter's check, in one command with the watcher" "old-pull-requests.py check 5 --own && bash ~/.claude/hooks/lib/merge-when-ready.sh 5 --repo o/r" "$out"
same "opened: no merge is told without the check before it" 1 "$(printf '%s' "$out" | grep -o 'merge-when-ready.sh' | wc -l | tr -d ' ')"
fire
same "opened: said once, so the next turn end is quiet" "" "$out"
same "opened: and asks GitHub nothing more about it" "" "$(cat "$G/calls")"
# Claude Code can write a call to the transcript a second time, after its result.
grep '"tool_use"' "$T" | tail -1 >> "$T"
fire
same "opened: a call written twice awaits no second result" "[]" "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["pending"])' "$S/home/state/session-open-prs/s1.json")"

# ==== one that waits on Dan is put to him, never merged ====
created o/r 6
listing o/r "$(pr 5 OPEN dan-a)" "$(pr 6 OPEN dan-a payload/hooks/thing.sh)"
fire
has "ask: says it waits on Dan, with the sorter's reason" "o/r#6 (Change 6) waits on Dan: it changes payload/hooks/thing.sh, code a hook runs" "$out"
has "ask: tells the session to ask him" "mcp__scope-modes__leave_pr_open" "$out"
has "ask: and never to merge or close it without his answer" "Never merge or close it without his answer" "$out"
lacks "ask: no merge command is given for it" "merge-when-ready.sh" "$out"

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
rm -f "$G/prs-o_x.json.fail"; listing o/x "$(pr 10 OPEN dan-a)"; plain_diff 10
fire
has "fail: once it can be read, an open one is told" "o/x#10 (Change 10)" "$out"

# ==== a GitHub that does not answer costs seconds, not the hook's whole minute ====
created o/x 11; created o/x 12; created o/x 13
listing o/x "$(pr 11 OPEN dan-a)" "$(pr 12 OPEN dan-a)" "$(pr 13 OPEN dan-a)"
printf '30\n' > "$G/slow"
SECONDS=0
GH_TIMEOUT=2 DEADLINE=4 fire
took=$SECONDS
if [ "$took" -le 25 ]; then check "slow: three unread pull requests end at the time allowed, not at three waits each (took ${took}s)" ok; else check "slow: three unread pull requests end at the time allowed, not at three waits each" "took ${took}s"; fi
has "slow: and it says it could not read" "could not read o/x#11" "$out"
has "slow: and how many it never reached, which is not a failed reading of them" "2 more were not reached in the time allowed" "$out"
GH_TIMEOUT=2 DEADLINE=4 fire
has "slow: the next turn end says so again" "could not read o/x#11" "$out"
rm -f "$G/slow"

# ==== the hook stands down ====
T="$S/t3.jsonl"; : > "$T"; SID=s2
created o/r 14; listing o/r "$(pr 14 OPEN dan-a)"; plain_diff 14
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

# ==== it is wired as a Stop hook ====
has "wired: registered under Stop" "session-open-prs.sh" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(d["hooks"]["Stop"]))' "$DIR/../settings.hooks.json")"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
