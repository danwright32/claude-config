#!/usr/bin/env bash
# Tests for session-open-prs.sh, the end of turn check that tells a session which pull requests it
# touched are still open and Dan's, before it ends (claude-config#4691).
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

link(){ printf '{"type":"pr-link","prNumber":%s,"prRepository":"%s"}\n' "$2" "$1" >> "$T"; }
work(){ printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"x"}}]}}\n' >> "$T"; }
pr(){ printf '{"number":%s,"title":"Change %s","state":"%s","author":{"login":"%s"},"createdAt":"2026-12-08T10:00:00Z"}' "$1" "$1" "$2" "$3"; }
listing(){ local f="$G/prs-$(printf '%s' "$1" | tr / _).json"; shift; local IFS=,; printf '[%s]\n' "$*" > "$f"; }

# fire [extra json]: runs the hook as Claude Code does at the end of a turn; sets out and code.
fire(){
  : > "$G/calls"
  out="$(printf '{"session_id":"s1","transcript_path":"%s","stop_hook_active":%s}' "$T" "${1:-false}" \
    | env CLAUDE_HOME="$S/home" CLAUDE_SLEEP_RECORD="$S/no-sleep.json" OLD_PRS_GH="$S/gh-run" FAKE_GH_DIR="$G" \
      ${DETACHED:+CLAUDE_DETACHED_RUN=1} bash "$HOOK" 2>"$S/err")"
  code=$?
}

# ==== a pull request this session left open is told, once ====
work; link o/r 5
listing o/r "$(pr 5 OPEN dan-a)"
fire
same "open: the hook exits 0" 0 "$code"
has "open: it blocks the stop so the session settles it" '"decision": "block"' "$out"
has "open: naming the pull request and its title" "o/r#5 (Change 5)" "$out"
has "open: naming the three ways to settle it" "merge-when-ready.sh" "$out"
has "open: asking Dan is one of them" "mcp__scope-modes__leave_pr_open" "$out"
fire
same "open: said once, so the next turn end is quiet" "" "$out"
same "open: and asks GitHub nothing more about it" "" "$(cat "$G/calls")"

# ==== merged, closed, someone else's, or put to Dan: nothing to say ====
link o/r 6; link o/r 7; link o/r 8
listing o/r "$(pr 5 OPEN dan-a)" "$(pr 6 MERGED dan-a)" "$(pr 7 OPEN teammate)" "$(pr 8 OPEN dan-b)"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__scope-modes__leave_pr_open","input":{"pr":8,"recommend":"Leave it open","reason":"r"}}]}}\n' >> "$T"
fire
same "settled: a merged one, a teammate's and one put to Dan say nothing" "" "$out"
fire
lacks "settled: a merged one is not asked about again" "pr view 6" "$(cat "$G/calls")"

# ==== a read that fails is said, once, never read as closed ====
link o/x 9
touch "$G/prs-o_x.json.fail"
fire
has "fail: says the pull request could not be read" "could not be read: o/x#9" "$out"
has "fail: with GitHub's answer" "HTTP 502" "$out"
fire
same "fail: said once a session" "" "$out"
rm -f "$G/prs-o_x.json.fail"; listing o/x "$(pr 9 OPEN dan-a)"
fire
has "fail: once it can be read, an open one is told" "o/x#9 (Change 9)" "$out"

# ==== the hook stands down ====
link o/r 10; listing o/r "$(pr 10 OPEN dan-a)"
fire true
same "stand down: on its own continuation" "" "$out"
DETACHED=1 fire
same "stand down: in a detached run" "" "$out"
touch "$T.skip-stop-hooks"; fire; rm -f "$T.skip-stop-hooks"
same "stand down: with the conversation's skip file" "" "$out"
fire
has "stand down: none of those used up the telling" "o/r#10" "$out"

# ==== nothing linked asks GitHub nothing ====
T="$S/t2.jsonl"; work > /dev/null; : > "$T"; work
fire
same "none: no pull request touched says nothing" "" "$out"
same "none: and runs no gh" "" "$(cat "$G/calls")"

# ==== it is wired as a Stop hook ====
has "wired: registered under Stop" "session-open-prs.sh" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(d["hooks"]["Stop"]))' "$DIR/../settings.hooks.json")"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
