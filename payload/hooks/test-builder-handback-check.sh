#!/usr/bin/env bash
# Tests for builder-handback-check.sh: a repository's own fast check, run when a builder agent
# hands back (claude-config#5338).
#
# Every case drives the real hook with a hand back payload in the shape Claude Code sends, against
# throwaway git trees. scripts/check.sh in them is a stand in whose exit code a file in its tree
# chooses, and which writes the folder it ran in to a log, so "the script did not run" is read
# from the log and never from the hook saying nothing. The transcripts are built here in the shape
# test-agent-commit-folders.sh uses, since which tree is judged comes from them.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
HOOK="$DIR/builder-handback-check.sh"
# The hooks block beside this copy, by the one shared lookup: the repository's spelling in a
# checkout, settings.json once installed.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")" || SETTINGS=""
# The checkout, by the one shared test. Empty for an installed copy, which has no README.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
# The physical path, which is the one git names a tree by.
WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
. "$DIR/lib/hook-notice.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

export CLAUDE_ISSUE_SPOOL_DIR="$WORK/spool"
export HANDBACK_CHECK_STATE_DIR="$WORK/state"
export CHECK_LOG="$WORK/check.log"
export CHECK_ENV="$WORK/check.env"
export HOME="$WORK/home"
mkdir -p "$HOME"
: > "$CHECK_LOG"
unset HANDBACK_CHECK_MAX_REFUSALS BUILDER_HANDBACK_CHECK_LIMIT

# The stand in for a repository's scripts/check.sh.
cat > "$WORK/check.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$PWD" >> "$CHECK_LOG"
{ env | grep '^GIT_' | sort; printf 'kept HOME=%s KEEP_ME=%s PATH=%s\n' "${HOME:-}" "${KEEP_ME:-}" "${PATH:+set}"; } > "$CHECK_ENV"
case "$(cat .check-mode 2>/dev/null)" in
  green) echo "all green"; exit 0 ;;
  red)
    i=1; while [ "$i" -le 60 ]; do echo "noise line $i." >&2; i=$((i + 1)); done
    echo "FAILING: apps/web/totals.test.ts > adds the fees" >&2
    exit 2 ;;
  redquiet) echo "FAILING on standard output only"; exit 2 ;;
  norun) echo "check.sh: no install in this worktree" >&2; exit 3 ;;
  odd) echo "boom" >&2; exit 7 ;;
  slow) sleep 30; exit 2 ;;
  leftover) ( sleep 30 & ) ; echo "FAILING: and left a process" >&2; exit 2 ;;
esac
exit 9
SH
# tree <name> [<mode>]: a git tree, with the stand in script when a mode is given.
tree() {
  mkdir -p "$WORK/$1"
  git init -q "$WORK/$1" 2>/dev/null
  if [ -n "${2:-}" ]; then
    mkdir -p "$WORK/$1/scripts"
    cp "$WORK/check.sh" "$WORK/$1/scripts/check.sh"
    printf '%s\n' "$2" > "$WORK/$1/.check-mode"
  fi
}
mode() { printf '%s\n' "$2" > "$WORK/$1/.check-mode"; }

# transcript <file> <agent> <command>...: an agent's transcript holding those Bash calls, each run.
cat > "$WORK/mk.py" <<'PY'
import json, sys
path, agent, cwd = sys.argv[1:4]
with open(path, "w") as f:
    f.write(json.dumps({"type": "user", "agentId": agent, "cwd": cwd, "message": {"role": "user", "content": "the brief"}}) + "\n")
    for n, cmd in enumerate(sys.argv[4:]):
        f.write(json.dumps({"type": "assistant", "agentId": agent, "cwd": cwd, "message": {"role": "assistant", "content": [
            {"type": "tool_use", "id": "toolu_%d" % n, "name": "Bash", "input": {"command": cmd}}]}}, separators=(",", ":")) + "\n")
        f.write(json.dumps({"type": "user", "agentId": agent, "cwd": cwd, "message": {"role": "user", "content": [
            {"type": "tool_result", "tool_use_id": "toolu_%d" % n, "is_error": False, "content": "done"}]}}, separators=(",", ":")) + "\n")
PY
transcript() { local f="$1" a="$2" c="$3"; shift 3; python3 "$WORK/mk.py" "$f" "$a" "$c" "$@"; }

# payload <agent> <agent type, or - for none> <transcript, or - for none> <cwd> [<tool>]
payload() {
  python3 - "$@" <<'PY'
import json, sys
agent, kind, transcript, cwd = sys.argv[1:5]
tool = sys.argv[5] if len(sys.argv) > 5 else "SubagentHandback"
d = {"hook_event_name": "PreToolUse", "session_id": "s1", "cwd": cwd, "transcript_path": cwd + "/session.jsonl",
     "tool_name": tool, "tool_input": {"message": "Done. Branch item, last commit abc1234."}}
if agent != "-":
    d["agent_id"] = agent
if kind != "-":
    d["agent_type"] = kind
if transcript != "-":
    d["agent_transcript_path"] = transcript
print(json.dumps(d))
PY
}

FREE="$WORK/hold-free.sh"; printf '#!/bin/sh\necho FREE\nexit 0\n' > "$FREE"
HELD="$WORK/hold-held.sh"; printf '#!/bin/sh\necho "HOLD a merge is running its suites on this Mac until 11:59 PM ET at the latest"\nexit 3\n' > "$HELD"
UNREADHOLD="$WORK/hold-unread.sh"; printf '#!/bin/sh\necho "HOLD could not read what holds this Mac"\nexit 2\n' > "$UNREADHOLD"

# run <payload text> [VAR=value ...]: OUT, ERR, RC and how many times the script ran in this call.
run() {
  local p="$1" before after; shift
  before="$(wc -l < "$CHECK_LOG" 2>/dev/null | tr -d ' ')"; before="${before:-0}"
  OUT="$(printf '%s' "$p" | env BUILDER_HANDBACK_CHECK_HOLD="$FREE" "$@" bash "$HOOK" 2>"$WORK/err")"; RC=$?
  ERR="$(cat "$WORK/err")"
  after="$(wc -l < "$CHECK_LOG" 2>/dev/null | tr -d ' ')"; after="${after:-0}"
  RAN=$((after - before))
}
refused() { [ "$RC" -eq 2 ] && check "$1" ok || check "$1" "exit $RC, wanted 2. stderr: ${ERR:0:300} stdout: ${OUT:0:200}"; }
through() { [ "$RC" -eq 0 ] && check "$1" ok || check "$1" "exit $RC, wanted 0. stderr: ${ERR:0:300}"; }
silent() { [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ] && check "$1" ok || check "$1" "exit $RC, wanted 0 and nothing said. stdout: ${OUT:0:200} stderr: ${ERR:0:300}"; }
ran() { [ "$RAN" -eq "$2" ] && check "$1" ok || check "$1" "the script ran $RAN times in this call, wanted $2"; }
ran_in() { [ "$(tail -n 1 "$CHECK_LOG" 2>/dev/null)" = "$2" ] && check "$1" ok || check "$1" "the script last ran in '$(tail -n 1 "$CHECK_LOG" 2>/dev/null)', wanted '$2'"; }
errsays() { grep -Eq -- "$2" <<< "$ERR" && check "$1" ok || check "$1" "wanted /$2/ on stderr: ${ERR:0:400}"; }
notices() { local v; v="$(hook_notice_verdict "$OUT" "$2")"; [ -z "$v" ] && check "$1" ok || check "$1" "$v"; }
count_is() { local c; c="$(cat "$HANDBACK_CHECK_STATE_DIR/builder-check.$2" 2>/dev/null || echo none)"; [ "$c" = "$3" ] && check "$1" ok || check "$1" "the refusal count for $2 is $c, wanted $3"; }

tree main red          # where the session, and so the agent's working directory, is
tree bare              # a repository with no script
tree wt red
tree wt2 red
MAIN="$WORK/main"; WT="$WORK/wt"

echo "a red script refuses a builder's hand back at most twice"
transcript "$WORK/r1.jsonl" r1 "$MAIN" "git -C $WT commit -F /n/msg.txt"
P="$(payload r1 builder "$WORK/r1.jsonl" "$MAIN")"
run "$P"
refused "a builder's first hand back on a red tree is refused"
ran "and the script ran once" 1
ran_in "from the root of the tree the agent committed in" "$WT"
errsays "the refusal names the hook" 'builder-handback-check\.sh'
errsays "and carries the failing line from the end of standard error" 'FAILING: apps/web/totals\.test\.ts > adds the fees'
errsays "and the last lines before it" 'noise line 60\.'
case "$ERR" in *"noise line 5."*) check "but only a bounded tail of what the script printed" "the refusal holds line 5 of 61" ;; *) check "but only a bounded tail of what the script printed" ok ;; esac
errsays "and says what to do: fix it, or name the failure in the report" 'report'
count_is "the refusal is counted" r1 1
run "$P"
refused "its second hand back is refused"
count_is "and counted" r1 2
run "$P"
through "its third hand back goes through, still red"
ran "the script still ran on the third" 1
notices "and says the check was still red after 2 refusals" 'still red.*after 2 refusals'
notices "naming the failing line" 'FAILING: apps/web/totals'
grep -rq "r1" "$CLAUDE_ISSUE_SPOOL_DIR" 2>/dev/null && check "and it is spooled for the orchestrating session" ok \
  || check "and it is spooled for the orchestrating session" "nothing under the spool names agent r1"
count_is "the count is not raised past the limit" r1 2
run "$P"
through "a fourth hand back goes through too"

transcript "$WORK/r2.jsonl" r2 "$MAIN" "git -C $WT commit -m x"
P="$(payload r2 builder "$WORK/r2.jsonl" "$MAIN")"
run "$P"; refused "another builder on the same red tree has its own count"
count_is "starting at one" r2 1
mode wt green
run "$P"
silent "once the script is green the hand back goes through in silence"
mode wt red

transcript "$WORK/r3.jsonl" r3 "$MAIN" "git -C $WT commit -m x"
run "$(payload r3 builder "$WORK/r3.jsonl" "$MAIN")" HANDBACK_CHECK_MAX_REFUSALS=1
refused "with the limit set to 1 the first is refused"
run "$(payload r3 builder "$WORK/r3.jsonl" "$MAIN")" HANDBACK_CHECK_MAX_REFUSALS=1
through "and the second goes through"

mode wt redquiet
transcript "$WORK/r4.jsonl" r4 "$MAIN" "git -C $WT commit -m x"
run "$(payload r4 builder "$WORK/r4.jsonl" "$MAIN")"
refused "a red script that printed only on standard output is still refused"
errsays "with the end of that output, and saying standard error was empty" 'FAILING on standard output only'
mode wt red

: > "$WORK/state-file"
transcript "$WORK/r5.jsonl" r5 "$MAIN" "git -C $WT commit -m x"
run "$(payload r5 builder "$WORK/r5.jsonl" "$MAIN")" HANDBACK_CHECK_STATE_DIR="$WORK/state-file/under-a-file"
through "a refusal that cannot be counted is not given"
notices "and the hand back says the check was red and could not be counted" 'could not keep count'

echo "a script that did not finish never refuses"
mode wt green
transcript "$WORK/g1.jsonl" g1 "$MAIN" "git -C $WT commit -m x"
run "$(payload g1 builder "$WORK/g1.jsonl" "$MAIN")"
silent "a green script lets the hand back through in silence"
ran "having run" 1
count_is "and nothing is counted" g1 none

unmeasured() { # unmeasured <mode> <agent> <ERE the notice must hold> <what the case is> [VAR=value]
  mode wt "$1"
  transcript "$WORK/$2.jsonl" "$2" "$MAIN" "git -C $WT commit -m x"
  run "$(payload "$2" builder "$WORK/$2.jsonl" "$MAIN")" ${5:+"$5"}
  through "$4: the hand back goes through"
  ran "$4: the script did run" 1
  notices "$4: saying the check was not measured" 'NOT MEASURED'
  notices "$4: and why" "$3"
  case "$OUT$ERR" in *REFUSED*|*"is red"*) check "$4: and it is never called red" "it said: ${OUT:0:300}" ;; *) check "$4: and it is never called red" ok ;; esac
  count_is "$4: and nothing is counted" "$2" none
}
unmeasured norun u1 'exit 3.*no install in this worktree' "a script that says it could not run (exit 3)"
unmeasured odd u2 'exit(ed)? 7' "a script that exits with any other code"
wall_begin handback-slow-script
unmeasured slow u3 'limit of 1 second' "a script still running at the hook's own limit" BUILDER_HANDBACK_CHECK_LIMIT=1
wall_within 5 30 && check "and the hook did not wait for the script's 30 seconds" ok \
  || check "and the hook did not wait for the script's 30 seconds" "it $WALL_SAID"
unmeasured leftover u4 'left a process' "a script that leaves a process running"

mode wt red
transcript "$WORK/u5.jsonl" u5 "$MAIN" "git -C $WT commit -m x"
run "$(payload u5 builder "$WORK/u5.jsonl" "$MAIN")" BUILDER_HANDBACK_CHECK_LIMIT=soon
through "a limit that is no number of seconds runs nothing and refuses nothing"
notices "and says the check was not measured" 'NOT MEASURED'

echo "while the Mac is held the script is not run"
transcript "$WORK/h1.jsonl" h1 "$MAIN" "git -C $WT commit -m x"
run "$(payload h1 builder "$WORK/h1.jsonl" "$MAIN")" BUILDER_HANDBACK_CHECK_HOLD="$HELD"
through "a hand back during a hold goes through"
ran "the script did not run" 0
notices "and it says the check was skipped, with what holds the Mac" 'NOT MEASURED.*HOLD a merge is running its suites'
count_is "and nothing is counted" h1 none
run "$(payload h1 builder "$WORK/h1.jsonl" "$MAIN")" BUILDER_HANDBACK_CHECK_HOLD="$UNREADHOLD"
through "a hold that could not be read is a hold"
ran "so the script did not run" 0
run "$(payload h1 builder "$WORK/h1.jsonl" "$MAIN")" BUILDER_HANDBACK_CHECK_HOLD="$WORK/no-such-reader.sh"
through "a hold reader that is missing is a hold"
ran "so the script did not run then either" 0
notices "and it says so" 'NOT MEASURED'
run "$(payload h1 builder "$WORK/h1.jsonl" "$MAIN")"
refused "with the Mac free the same hand back is judged"

echo "an agent that is not a builder is never touched"
transcript "$WORK/n1.jsonl" n1 "$MAIN" "git -C $WT commit -m x"
run "$(payload n1 general-purpose "$WORK/n1.jsonl" "$MAIN")"
silent "a general purpose agent on a red tree hands back in silence"
ran "and the script did not run" 0
run "$(payload n1 reader "$WORK/n1.jsonl" "$MAIN")"
silent "so does a reader"
ran "with no script run" 0
run "$(payload - - - "$MAIN")"
silent "a call from the session itself is not this hook's"
ran "and runs nothing" 0
run "$(payload n1 builder "$WORK/n1.jsonl" "$MAIN" Bash)"
silent "a builder's call of another tool is not this hook's"
ran "and runs nothing either" 0
printf '{"agentType": "reader"}\n' > "$WORK/n2.meta.json"
transcript "$WORK/n2.jsonl" n2 "$MAIN" "git -C $WT commit -m x"
run "$(payload n2 - "$WORK/n2.jsonl" "$MAIN")"
silent "with no agent type on the payload, the record beside the transcript says it is no builder"
printf '{"agentType": "builder"}\n' > "$WORK/n3.meta.json"
transcript "$WORK/n3.jsonl" n3 "$MAIN" "git -C $WT commit -m x"
run "$(payload n3 - "$WORK/n3.jsonl" "$MAIN")"
refused "and the same record naming a builder has it judged"
transcript "$WORK/n4.jsonl" n4 "$MAIN" "git -C $WT commit -m x"
run "$(payload n4 - "$WORK/n4.jsonl" "$MAIN")"
through "an agent whose type cannot be told is not refused"
ran "and no script is run for it" 0
notices "and it says the check did not run" 'DID NOT RUN.*agent type'

echo "a tree with no script is never touched"
transcript "$WORK/b1.jsonl" b1 "$MAIN" "git -C $WORK/bare commit -m x"
run "$(payload b1 builder "$WORK/b1.jsonl" "$MAIN")"
silent "a builder that committed in a repository with no script hands back in silence"
ran "though its working directory holds a red one, which did not run" 0
transcript "$WORK/b2.jsonl" b2 "$WORK/bare"
run "$(payload b2 builder "$WORK/b2.jsonl" "$WORK/bare")"
silent "a builder with no commit, in a repository with no script, hands back in silence"
run "$(payload b3 builder "$WORK/no-such-transcript.jsonl" "$WORK/bare")"
silent "and so does one whose transcript cannot be read there"

echo "the hook never judges a tree the agent did not commit in"
mode wt green
mode main red
transcript "$WORK/t1.jsonl" t1 "$MAIN" "git -C $WT commit -m x"
run "$(payload t1 builder "$WORK/t1.jsonl" "$MAIN")"
silent "a builder whose own tree is green is not refused over its working directory's red one"
ran_in "the script ran in the tree it committed in" "$WT"

# A hook started inside a git operation inherits variables that aim every git read at that
# operation's repository, whatever folder the read is made in.
: > "$CHECK_ENV"
run "$(payload t1 builder "$WORK/t1.jsonl" "$MAIN")" GIT_DIR="$MAIN/.git" GIT_WORK_TREE="$MAIN" GIT_INDEX_FILE="$MAIN/.git/index" GIT_PREFIX=apps/ KEEP_ME=kept
silent "a hook started with GIT_DIR naming the red tree still judges the green one the agent committed in"
ran "and runs the script once" 1
ran_in "in the tree the agent committed in" "$WT"
[ "$(cat "$CHECK_ENV")" = "kept HOME=$HOME KEEP_ME=kept PATH=set" ] && check "the script sees no GIT_ variable, and keeps PATH, HOME and the rest" ok \
  || check "the script sees no GIT_ variable, and keeps PATH, HOME and the rest" "its environment held: $(tr '\n' ' ' < "$CHECK_ENV" | cut -c1-300)"
mode wt red
mkdir -p "$WT/apps/web"
transcript "$WORK/t2.jsonl" t2 "$MAIN" "git -C $WT/apps/web commit -m x" "cd $WT && git commit -m y"
run "$(payload t2 builder "$WORK/t2.jsonl" "$MAIN")"
refused "a commit from a folder inside the tree, and one after cd, are one tree"
ran_in "and the script runs from that tree's root" "$WT"
transcript "$WORK/t3.jsonl" t3 "$MAIN" "git -C $WORK/removed-since commit -m x" "git -C $WT commit -m y"
run "$(payload t3 builder "$WORK/t3.jsonl" "$MAIN")"
refused "a commit folder that is no git tree now leaves the one that is"

transcript "$WORK/t4.jsonl" t4 "$MAIN"
run "$(payload t4 builder "$WORK/t4.jsonl" "$MAIN")"
through "a builder that ran no commit is not refused"
ran "no script runs, the red one in its working directory included" 0
notices "and it says the check was not measured, and why" 'NOT MEASURED.*no commit'

transcript "$WORK/t5.jsonl" t5 "$MAIN" "git -C $WT commit -m x" "git -C $WORK/wt2 commit -m y"
run "$(payload t5 builder "$WORK/t5.jsonl" "$MAIN")"
through "a builder that committed in two trees is not refused"
ran "and neither tree's script runs" 0
notices "saying it committed in more than one tree" 'NOT MEASURED.*2 trees'

transcript "$WORK/t5b.jsonl" t5b "$MAIN" "git -C $WT commit -m x" "git -C $WORK/wt2 commit -m y" "git -C $WORK/wt2/scripts commit -m z" "git -C $WT/scripts commit -m w"
run "$(payload t5b builder "$WORK/t5b.jsonl" "$MAIN")"
notices "a tree is counted once however many of its folders were committed from" 'NOT MEASURED.* in 2 trees'

run "$(payload t5 builder "$WORK/t5.jsonl" "$WORK/bare")"
ran "a builder that committed in two trees, working in a repository with no script, runs no script" 0
notices "and is still told the check was not measured, since its own trees have one" 'NOT MEASURED.* in 2 trees'

run "$(payload t6 builder "$WORK/no-such-transcript.jsonl" "$MAIN")"
through "a builder whose transcript cannot be read is not refused"
ran "and no script runs" 0
notices "saying the transcript was not read" 'NOT MEASURED.*transcript'

transcript "$WORK/t7.jsonl" t7 "$MAIN" 'git -C "$W" commit -m x'
run "$(payload t7 builder "$WORK/t7.jsonl" "$MAIN")"
through "a builder whose commit folder is a variable is not refused"
ran "and no script runs for it" 0
notices "saying why the tree could not be told" 'NOT MEASURED.*variable'

transcript "$WORK/t8.jsonl" other "$MAIN" "git -C $WT commit -m x"
run "$(payload t8 builder "$WORK/t8.jsonl" "$MAIN")"
through "a transcript that is another agent's is not read as this builder's"
ran "so no script runs" 0
notices "and it says so" 'NOT MEASURED.*agent'

# With no agent_transcript_path, the agent's own transcript is the one Claude Code writes beside
# the session's, never the session's own.
mkdir -p "$MAIN/session/subagents"
transcript "$MAIN/session/subagents/agent-t9.jsonl" t9 "$MAIN" "git -C $WT commit -m x"
python3 "$WORK/mk.py" "$MAIN/session.jsonl" t9 "$MAIN" "git -C $WORK/wt2 commit -m parent"
run "$(payload t9 builder - "$MAIN")"
refused "with no transcript named, the one beside the session's is read"
ran_in "and the tree is the one that transcript names, not the session's" "$WT"

echo "a payload that cannot be read"
run '{"hook_event_name":"PreToolUse","tool_name":"SubagentHandback","agent_id":"x1","agent_type":"builder","tool_input":{"message":"Done'
through "a hand back whose payload cannot be parsed is not refused"
ran "and nothing runs" 0
notices "and it says the check did not run" 'DID NOT RUN.*payload'
run '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls'
silent "an unrelated call that cannot be parsed passes in silence"

echo "registration"
[ -n "$SETTINGS" ] || check "a hooks block is beside this copy of the hooks" "no settings.hooks.json or settings.json in $DIR/.."
reg="$(python3 - "${SETTINGS:-/dev/null}" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8", errors="replace"))
except ValueError:
    d = {}
for group in d.get("hooks", {}).get("PreToolUse", []):
    if group.get("matcher") != "SubagentHandback":
        continue
    for h in group.get("hooks", []):
        if h.get("command", "").endswith("/hooks/builder-handback-check.sh"):
            print(h.get("timeout"), h.get("onFailure"))
PY
)"
limit="$(sed -n 's/^DEFAULT_LIMIT=\([0-9][0-9]*\).*/\1/p' "$HOOK" 2>/dev/null)"; limit="${limit%%$'\n'*}"
case "$reg" in
  *" block") check "the hook is registered on the hand back tool, to block when it fails" ok ;;
  *) check "the hook is registered on the hand back tool, to block when it fails" "found: '${reg:-nothing}'" ;;
esac
t="${reg%% *}"
case "$t" in ''|*[!0-9]*) t=0 ;; esac
case "$limit" in ''|*[!0-9]*) limit=0 ;; esac
# Claude Code ending the hook at its registered timeout is a refusal nobody counted, so the
# registered timeout stays a minute or more above the hook's own limit on the script.
[ "$limit" -gt 240 ] && [ "$t" -ge $((limit + 60)) ] \
  && check "its own limit is above the script's 4 minutes and its registered timeout a minute or more above that" ok \
  || check "its own limit is above the script's 4 minutes and its registered timeout a minute or more above that" "limit $limit, registered timeout $t"
if [ -n "$REPO" ]; then
  grep -q 'builder-handback-check\.sh' "$REPO/README.md" && check "the README describes the hook" ok \
    || check "the README describes the hook" "README.md does not name builder-handback-check.sh"
else
  echo "SUITE-PART-UNMEASURED $DIR/.. is not the payload of a claude-config checkout, so the README was not read for the hook"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
