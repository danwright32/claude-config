#!/usr/bin/env bash
# test-db-write-ask-approved-lines.sh: db-write-ask.sh trusts a line of a checkout's Supabase test
# project list only when Dan himself approved it in a picker (claude-config#3023).
#
# Before this, the hook asked about `git commit` and nothing else, so a line still reached HEAD with
# no question through a git alias for commit, git commit-tree, a merge, a cherry pick, a rebase or a
# pull, and a file run on that project then passed unasked. Enumerating git commands could never
# end that, so the list is now judged where it is used: when a database write runs, a line counts
# only if it is in HEAD and Dan approved it, in a picker of this session or on this Mac's record of
# the lines he approved in one. A commit having run approves nothing.
# Each route above is driven here with real git in a throwaway checkout, and the write that follows
# must be asked about. Every ref is invented, and no database is ever reached: the hook only reads
# the command it is handed.
#
# Kept apart from test-db-write-ask.sh, which already takes about a minute, so these cases can be
# run on their own while the code under them changes.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
export DB_STANDING_OFF=1

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/db-write-ask.sh"
. "$DIR/lib/settings-file.sh" 2>/dev/null || { echo "FAIL: lib/settings-file.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
SETTINGS="$(hook_settings_file "$DIR/..")" || SETTINGS=""
# The cases that let a write through wait for the picker check's verdict, never on how fast a
# loaded machine starts node, as test-db-write-ask.sh says (claude-config#5043).
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing beside this suite"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
export DB_APPLY_PICKER_CHECK_SECONDS="$HANG_S"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

if [ ! -f "$HOOK" ]; then
  echo "FAIL: there is no db-write-ask.sh beside this suite at $DIR"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
# A HOME of its own: the record of approved lines is kept under it, never under the Mac's real one.
HOME_A="$WORK/home"
mkdir -p "$HOME_A"
RECORD="$HOME_A/.claude/state/supabase-test-projects"
NONE_T="$WORK/no-apply.jsonl"
printf '{"type": "user", "sessionId": "s1", "message": {"role": "user", "content": "hi"}}\n' > "$NONE_T"

# The suite's transcript: every picker a case has Dan answer is appended to it, and every payload
# names it unless TRANSCRIPT names another (NONE_T, a later session's, holds no picker).
TALK="$WORK/talk.jsonl"
cp "$NONE_T" "$TALK"
# bash_payload <event> <command> <cwd> [session]: a Bash call as Claude Code sends it. AGENT=1 makes
# it a subagent's call: its payload carries agent_id and agent_type and names the MAIN session's
# transcript (both captured on Claude Code 2.1.325, 2026-11-15); a main session's carries neither.
bash_payload() {
  python3 -c 'import json, os, sys
d = {"session_id": sys.argv[4], "transcript_path": sys.argv[5], "hook_event_name": sys.argv[1], "cwd": sys.argv[3],
     "tool_use_id": "toolu_suite1", "permission_mode": "auto",
     "tool_name": "Bash", "tool_input": {"command": sys.argv[2], "description": "d"}}
if os.environ.get("AGENT") == "1":
    d["agent_id"] = "a9bba4c0ffee"
    d["agent_type"] = "general-purpose"
print(json.dumps(d))' "$1" "$2" "$3" "${4:-s1}" "${TRANSCRIPT:-$TALK}"
}
# said <hook output> <exit code>: "<decision> rc=<exit>|<reason>|<notice>".
said() {
  printf '%s' "$1" | python3 -c '
import json, sys
t = sys.stdin.read().strip()
try:
    d = json.loads(t) if t else {}
except Exception:
    print("badjson rc=" + sys.argv[1] + "|" + t[:300] + "|", end=""); sys.exit()
h = d.get("hookSpecificOutput") or {}
print(h.get("permissionDecision", "none") + " rc=" + sys.argv[1] + "|" + h.get("permissionDecisionReason", "") + "|" + d.get("systemMessage", ""), end="")' "$2"
}
# before <command> <cwd> [session]: the hook's answer before that Bash call runs.
before() {
  local body rc
  body="$(cd "$WORK" && bash_payload PreToolUse "$1" "$2" "${3:-s1}" | env -u CLAUDE_HOME HOME="${HOME_USED:-$HOME_A}" bash "$HOOK" 2>/dev/null)"; rc=$?
  said "$body" "$rc"
}
CARRY='supabase db query --linked --yes -f carry.sql'
# write <checkout>: the hook's answer to a write from a file on the project that checkout is linked to.
write() { before "$CARRY" "$1"; }

G() { git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null -c pull.rebase=false "${@:2}" >/dev/null 2>&1; }
# new_repo <dir> <ref>: a checkout of its own linked to project <ref>, one commit, no list yet.
new_repo() {
  mkdir -p "$1/supabase/.temp" "$1/.claude"
  printf '%s' "$2" > "$1/supabase/.temp/project-ref"
  printf 'update a set note = 1 where id = 7;\n' > "$1/carry.sql"
  printf 'notes\n' > "$1/notes.txt"
  G "$1" init -q -b main && G "$1" add notes.txt carry.sql && G "$1" commit -q -m base
}
# stage_line <dir> <ref>: that ref added to the checkout's list and staged, not committed.
stage_line() {
  printf '%s\n' "$2" >> "$1/.claude/supabase-test-projects"
  G "$1" add -f .claude/supabase-test-projects
}
in_head() {
  local held
  held="$(git -C "$1" show HEAD:.claude/supabase-test-projects 2>/dev/null)"
  case $'\n'"$held"$'\n' in *$'\n'"$2"$'\n'*) return 0 ;; esac
  return 1
}
# trust <dir> <ref> [answer] [session] [shape]: Dan answering the picker that names <dir>'s list and
# <ref>, appended to the transcript as Claude Code writes one: the picker's input on the assistant
# entry holding its tool_use, his choice in toolUseResult.answers on the user entry carrying its
# tool_result (the shape lib/db-apply-approval.py reads an Apply from). The shapes are the ways a
# picker is NOT his answer: timeout, prefilled, two (questions), error, othersource, and unread (a
# question holding a character he cannot see).
trust() {
  python3 - "${TRANSCRIPT:-$TALK}" "$1/.claude/supabase-test-projects" "$2" "${3:-Trust}" "${4:-s1}" "${5:-}" <<'PY'
import json, sys, time
path, listed, ref, answer, sid, shape = sys.argv[1:7]
q = "Trust " + ref + " as a test project?"
if shape == "unread":
    # A zero width space, made from its code point and never written here (#3321).
    q = q.replace(" as a", chr(0x200b) + " as a")
ask = {"questions": [{"question": q, "header": "Test project", "multiSelect": False,
                      "options": [{"label": "Trust", "description": "d"}, {"label": "Cancel", "description": "d"}]}],
       "metadata": {"source": "db-test-project", "list": listed, "project_ref": ref}}
result = {"questions": ask["questions"], "answers": {q: answer}, "annotations": {}}
if shape == "timeout":
    result["afkTimeoutMs"] = 60000
if shape == "prefilled":
    ask["answers"] = {q: answer}
if shape == "two":
    ask["questions"] = ask["questions"] * 2
if shape == "othersource":
    ask["metadata"]["source"] = "db-apply"
uid = "toolu_trust%d" % time.time_ns()
with open(path, "a") as f:
    f.write(json.dumps({"type": "assistant", "sessionId": sid, "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": uid, "name": "AskUserQuestion", "input": ask}]}}) + "\n")
    f.write(json.dumps({"type": "user", "sessionId": sid, "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": uid, "content": "answered", "is_error": shape == "error"}]},
        "toolUseResult": result}) + "\n")
PY
}
KEEP='git add -f .claude/supabase-test-projects && git commit -q -m list'
yes_commit() {
  local cmd="$KEEP" r line added
  # Read into a variable first, so no child is left that this shell never waits for (#2040). A
  # commit adding nothing leaves one empty line here, which the pattern below does not match.
  added="$(git -C "$1" diff --cached -U0 -- .claude/supabase-test-projects 2>/dev/null | grep -v '^+++')"
  while IFS= read -r line; do
    case "$line" in +[A-Za-z0-9_-]*) trust "$1" "${line#+}" ;; esac
  done <<ADDED
$added
ADDED
  r="$(before "$cmd" "$1" "${3:-s1}")"
  G "$1" commit -q -m "$2"
  printf '%s' "$r"
}
# unasked <label> <dir> <ref>: the line is in HEAD, and the write is asked about, naming the project
# and the issue.
unasked() {
  local r
  if ! in_head "$2" "$3"; then
    check "$1" "the fixture is wrong: the route did not put $3 in HEAD, so nothing here measures it"
    return
  fi
  r="$(write "$2")"
  case "$r" in
    "ask rc=0|"*"$3"*3023*) check "$1" ok ;;
    *) check "$1" "wanted the write asked about, naming $3 and #3023; got ${r:0:400}" ;;
  esac
}

# --- the control: a line Dan approved in a picker is trusted --------------------------------------
OK_R="$WORK/approved"; new_repo "$OK_R" approvedref00000001
stage_line "$OK_R" approvedref00000001
r="$(before "$KEEP" "$OK_R")"
case "$r" in "none rc=0||") check "a commit adding a line Dan has not approved is not asked about (#5864)" ok ;; *) check "a commit adding a line Dan has not approved is not asked about (#5864)" "${r:0:400}" ;; esac
trust "$OK_R" approvedref00000001
G "$OK_R" commit -q -m list
r="$(write "$OK_R")"
case "$r" in
  "allow rc=0||") check "a write on a project whose line Dan approved passes, with nothing said" ok ;;
  *) check "a write on a project whose line Dan approved passes, with nothing said" "${r:0:400}" ;;
esac
[ -s "$RECORD/approved" ] && check "the approved line is on this Mac's record, under its own home" ok || check "the approved line is on this Mac's record, under its own home" "no $RECORD/approved"
if grep -q approvedref00000001 "$RECORD/approved" 2>/dev/null; then
  check "the record holds a hash of the line, never the project ref itself" "the ref is written out in $RECORD/approved"
else
  check "the record holds a hash of the line, never the project ref itself" ok
fi
r="$(TRANSCRIPT="$NONE_T" write "$OK_R")"
case "$r" in "allow rc=0||") check "and it stays trusted in a later session, whose transcript holds no picker, by the record" ok ;; *) check "and it stays trusted in a later session, whose transcript holds no picker, by the record" "${r:0:400}" ;; esac

R="$WORK/yesonly"; new_repo "$R" yesonlyref00000001
stage_line "$R" yesonlyref00000001
before "$KEEP" "$R" >/dev/null
G "$R" commit -q -m list
unasked "a commit the hook let through is no approval: the line is not trusted" "$R" yesonlyref00000001

# Only Dan's own choice of Trust, for this list and this ref, in this session, counts.
# not_by <label> <checkout name> <ref> <answer> <session> <shape>
not_by() {
  local R="$WORK/$2"
  new_repo "$R" "$3"; stage_line "$R" "$3"; G "$R" commit -q -m list
  trust "$R" "$3" "$4" "$5" "$6"
  unasked "$1" "$R" "$3"
}
not_by "a picker Dan answered Cancel approves nothing" cancelled cancelref000000001 Cancel s1 ""
not_by "a picker that timed out with Dan away approves nothing" timedout timeoutref00000001 Trust s1 timeout
not_by "a picker sent with its answer already filled in approves nothing" prefilled prefilledref000001 Trust s1 prefilled
not_by "a picker of two questions approves nothing" twoquestions twoqref00000000001 Trust s1 two
not_by "a picker that failed approves nothing" errored erroredref00000001 Trust s1 error
not_by "a picker answered in another session approves nothing" othersession sessionref00000001 Trust s2 ""
not_by "a picker carrying another source, the Apply's, approves nothing" othersource sourceref000000001 Trust s1 othersource
# #3321: his Trust covers the picker's words because he read them, so one given in a picker he
# could not read as written (the one shared check, lib/picker-check.mjs) approves nothing.
not_by "a picker Dan could not read as written approves nothing" unreadable unreadref000000001 Trust s1 unread
r="$(write "$WORK/unreadable")"
case "$r" in "ask rc=0|"*"would not have reached him as written"*"U+200B"*) check "and the question says what in that picker he could not have read" ok ;; *) check "and the question says what in that picker he could not have read" "${r:0:500}" ;; esac
R="$WORK/otherref"; new_repo "$R" wantedref000000001
stage_line "$R" wantedref000000001; G "$R" commit -q -m list
trust "$R" unrelatedref000001
unasked "a picker naming another project approves nothing for this one" "$R" wantedref000000001
R="$WORK/otherlist"; new_repo "$R" otherlistref000001
stage_line "$R" otherlistref000001; G "$R" commit -q -m list
trust "$OK_R" otherlistref000001
unasked "a picker naming another checkout's list approves nothing for this one" "$R" otherlistref000001
R="$WORK/notranscript"; new_repo "$R" notalkref000000001
stage_line "$R" notalkref000000001; G "$R" commit -q -m list
trust "$R" notalkref000000001
TRANSCRIPT="$WORK/absent.jsonl" unasked "a transcript that cannot be read approves nothing" "$R" notalkref000000001

# A SUBAGENT'S CALL WRITES NOTHING ON THE RECORD. Dan's picker in the session's transcript lets its
# write pass, and the record is written only by a call of the main session.
R="$WORK/byagent"; new_repo "$R" agentref0000000001
stage_line "$R" agentref0000000001; G "$R" commit -q -m list
trust "$R" agentref0000000001
r="$(AGENT=1 write "$R")"
case "$r" in "allow rc=0||") check "a subagent's write on a line Dan approved in this session's picker passes" ok ;; *) check "a subagent's write on a line Dan approved in this session's picker passes" "${r:0:400}" ;; esac
TRANSCRIPT="$NONE_T" unasked "and it put nothing on the record: a later session's write is asked about" "$R" agentref0000000001
write "$R" >/dev/null
r="$(TRANSCRIPT="$NONE_T" write "$R")"
case "$r" in "allow rc=0||") check "the main session's write puts Dan's approval on the record, which a later session keeps" ok ;; *) check "the main session's write puts Dan's approval on the record, which a later session keeps" "${r:0:400}" ;; esac
R="$WORK/agentcommit"; new_repo "$R" agentcommitref0001
stage_line "$R" agentcommitref0001
trust "$R" agentcommitref0001
r="$(AGENT=1 before "$KEEP" "$R")"
case "$r" in "none rc=0||") check "a subagent's commit of the list is not asked about" ok ;; *) check "a subagent's commit of the list is not asked about" "${r:0:400}" ;; esac
G "$R" commit -q -m list
TRANSCRIPT="$NONE_T" unasked "and it put nothing on the record either" "$R" agentcommitref0001
r="$(before "$KEEP" "$R")"
case "$r" in "none rc=0||") check "the main session's commit naming the list is not asked about (#5864)" ok ;; *) check "the main session's commit naming the list is not asked about (#5864)" "${r:0:400}" ;; esac
r="$(TRANSCRIPT="$NONE_T" write "$R")"
case "$r" in "allow rc=0||") check "and it puts Dan's approval on the record, so a later session's first write passes (#5864)" ok ;; *) check "and it puts Dan's approval on the record, so a later session's first write passes (#5864)" "${r:0:400}" ;; esac
R="$WORK/keepcancel"; new_repo "$R" keepcancelref00001
stage_line "$R" keepcancelref00001
trust "$R" keepcancelref00001 Cancel
before "$KEEP" "$R" >/dev/null
G "$R" commit -q -m list
TRANSCRIPT="$NONE_T" unasked "a commit naming the list puts nothing on the record for a picker Dan answered Cancel (#5864)" "$R" keepcancelref00001

# --- each route that put a line in HEAD with no question: the write is asked about ---------------
R="$WORK/alias"; new_repo "$R" aliasref0000000001
stage_line "$R" aliasref0000000001
G "$R" -c alias.ci=commit ci -q -m "by an alias"
unasked "a line committed through a git alias for commit is not trusted" "$R" aliasref0000000001

R="$WORK/committree"; new_repo "$R" treeref00000000001
stage_line "$R" treeref00000000001
made="$(git -C "$R" -c user.name=t -c user.email=t@example.invalid commit-tree "$(git -C "$R" write-tree)" -p HEAD -m "by commit-tree" 2>/dev/null)"
G "$R" update-ref HEAD "$made"
unasked "a line committed through git commit-tree is not trusted" "$R" treeref00000000001

R="$WORK/merge"; new_repo "$R" mergeref0000000001
G "$R" checkout -q -b side
stage_line "$R" mergeref0000000001; G "$R" commit -q -m "on the side branch"
G "$R" checkout -q main
printf 'more\n' >> "$R/notes.txt"; G "$R" commit -q -am "main moves on"
G "$R" merge -q --no-edit side
unasked "a line a merge brought into HEAD is not trusted" "$R" mergeref0000000001

R="$WORK/cherry"; new_repo "$R" cherryref000000001
G "$R" checkout -q -b side
stage_line "$R" cherryref000000001; G "$R" commit -q -m "on the side branch"
G "$R" checkout -q main
G "$R" cherry-pick side
unasked "a line a cherry pick brought into HEAD is not trusted" "$R" cherryref000000001

R="$WORK/rebase"; new_repo "$R" rebaseref000000001
G "$R" checkout -q -b work
printf 'work\n' >> "$R/notes.txt"; G "$R" commit -q -am "work of its own"
G "$R" checkout -q main
stage_line "$R" rebaseref000000001; G "$R" commit -q -m "main gains the line"
G "$R" checkout -q work
G "$R" rebase -q main
unasked "a line a rebase brought into HEAD is not trusted" "$R" rebaseref000000001

R="$WORK/pull"; new_repo "$R" pullref00000000001
UP="$WORK/pull-upstream"; git clone -q "$R" "$UP" 2>/dev/null
mkdir -p "$UP/.claude"; stage_line "$UP" pullref00000000001; G "$UP" commit -q -m "another clone adds the line"
G "$R" pull -q "$UP" main
unasked "a line a pull brought into HEAD is not trusted" "$R" pullref00000000001

# A line nobody asked Dan about: committed before this shipped, on the other Mac, or by a person at
# a terminal. The question says how he approves it, and his picker is all it takes: no commit.
R="$WORK/neverasked"; new_repo "$R" oldref000000000001
stage_line "$R" oldref000000000001; G "$R" commit -q -m "before the record existed"
unasked "a line Dan approved in no picker is not trusted" "$R" oldref000000000001
r="$(write "$R")"
case "$r" in
  *AskUserQuestion*Trust*db-test-project*project_ref*) check "the question says how Dan approves the line: a picker carrying the hook's metadata" ok ;;
  *) check "the question says how Dan approves the line: a picker carrying the hook's metadata" "${r:0:700}" ;;
esac
trust "$R" oldref000000000001
r="$(write "$R")"
case "$r" in "allow rc=0||") check "after Dan answers that picker the write passes, with no commit needed" ok ;; *) check "after Dan answers that picker the write passes, with no commit needed" "${r:0:400}" ;; esac

# --- what an approval covers ---------------------------------------------------------------------
# The line and the list it is on, in that clone: a branch of it, and a worktree of it, are covered.
R="$WORK/branch"; new_repo "$R" branchref000000001
G "$R" checkout -q -b feature
stage_line "$R" branchref000000001; yes_commit "$R" list >/dev/null
G "$R" checkout -q main
printf 'more\n' >> "$R/notes.txt"; G "$R" commit -q -am "main moves on"
G "$R" merge -q --no-edit feature
r="$(write "$R")"
case "$r" in "allow rc=0||") check "a line approved on a branch stays trusted once merged in the same clone" ok ;; *) check "a line approved on a branch stays trusted once merged in the same clone" "${r:0:400}" ;; esac
TREE="$WORK/branch-worktree"
G "$R" worktree add -q "$TREE" -b tree main
mkdir -p "$TREE/supabase/.temp"; printf 'branchref000000001' > "$TREE/supabase/.temp/project-ref"
r="$(write "$TREE")"
case "$r" in "allow rc=0||") check "a line approved in a clone is trusted in a worktree of that clone" ok ;; *) check "a line approved in a clone is trusted in a worktree of that clone" "${r:0:400}" ;; esac
# Another clone holding the same line was never asked about.
CLONE="$WORK/branch-clone"; git clone -q "$R" "$CLONE" 2>/dev/null
mkdir -p "$CLONE/supabase/.temp"; printf 'branchref000000001' > "$CLONE/supabase/.temp/project-ref"
unasked "the same line in another clone is not trusted" "$CLONE" branchref000000001
# Another project put on the same list by a route nobody asked about: the approved one still passes.
R="$WORK/second"; new_repo "$R" firstref0000000001
stage_line "$R" firstref0000000001; yes_commit "$R" list >/dev/null
stage_line "$R" secondref000000002; G "$R" -c alias.ci=commit ci -q -m "by an alias"
r="$(write "$R")"
case "$r" in "allow rc=0||") check "an approved line stays trusted when another line arrives unasked" ok ;; *) check "an approved line stays trusted when another line arrives unasked" "${r:0:400}" ;; esac
printf 'secondref000000002' > "$R/supabase/.temp/project-ref"
unasked "the line that arrived unasked beside an approved one is not trusted" "$R" secondref000000002
R="$WORK/many"; new_repo "$R" manyref0000000001
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do printf 'manyref00000000%s\n' "$i" >> "$R/.claude/supabase-test-projects"; done
G "$R" add -f .claude/supabase-test-projects
trust "$R" manyref0000000001
G "$R" commit -q -m many
r="$(write "$R")"
case "$r" in "allow rc=0||") check "the line Dan approved is trusted, though its commit added others" ok ;; *) check "the line Dan approved is trusted, though its commit added others" "${r:0:400}" ;; esac
printf 'manyref0000000012' > "$R/supabase/.temp/project-ref"
unasked "a line of the same commit Dan approved no picker for is not trusted" "$R" manyref0000000012

edit_payload() { python3 -c 'import json, sys; print(json.dumps({"session_id": "s1", "hook_event_name": "PreToolUse", "tool_name": sys.argv[1], "tool_input": {"file_path": sys.argv[2], "old_string": "a", "new_string": "b", "content": "c"}}))' "$1" "$2"; }
for t in Edit Write MultiEdit; do
  body="$(cd "$WORK" && edit_payload "$t" "$RECORD/approved" | env -u CLAUDE_HOME HOME="$HOME_A" bash "$HOOK" 2>/dev/null)"; r="$(said "$body" $?)"
  case "$r" in "ask rc=0|"*approved*3023*) check "a $t of the record of approved lines is asked about" ok ;; *) check "a $t of the record of approved lines is asked about" "${r:0:300}" ;; esac
  # What adds to the record is Dan's picker, never a commit he was asked about: the question must
  # not teach the rule the picker replaced.
  case "$r" in
    *"commit he answered yes"*) check "and the $t question names the picker he answered Trust, not a commit, as what adds to it" "it still says a commit he answered yes to adds to the record: ${r:0:400}" ;;
    *"picker he answered Trust"*) check "and the $t question names the picker he answered Trust, not a commit, as what adds to it" ok ;;
    *) check "and the $t question names the picker he answered Trust, not a commit, as what adds to it" "${r:0:400}" ;;
  esac
done
held() {
  local r; r="$(before "$1" "${2:-$WORK}")"
  case "$r" in "ask rc=0|"*"record of the test project lines Dan approved"*3023*) check "asked about, naming the record: ${1//$'\n'/ / } (#5864)" ok ;; *) check "asked about, naming the record: ${1//$'\n'/ / } (#5864)" "${r:0:400}" ;; esac
}
passed() {
  local r; r="$(before "$1" "${2:-$WORK}")"
  case "$r" in "none rc=0||") check "not asked about: ${1//$'\n'/ / } (#5864)" ok ;; *) check "not asked about: ${1//$'\n'/ / } (#5864)" "${r:0:400}" ;; esac
}
STATE="$HOME_A/.claude/state"
held "echo 0000 >> $RECORD/approved"
held "echo 0000 >> $STATE/Supabase-Test-Projects/approved"
held "echo 0000 | tee -a $RECORD/approved"
held "cat /tmp/keys > $RECORD/approved"
held "cat > $RECORD/approved <<'EOF'"$'\n0000\nEOF'
held "{ echo 0000; } >> $RECORD/approved"
held "(echo 0000) >> $RECORD/approved"
held "cp /tmp/keys $RECORD/approved"
held "ln -s $RECORD .claude/other"
held "echo 0000 >> $STATE\"/\"supabase-test-projects/approved"
held "cd $STATE && echo 0000 >> supabase-test-projects/approved"
held "cd $STATE && cd supabase-test-projects && echo 0000 >> approved"
held "cd $RECORD && echo 0000 >> approved"
held "echo 0000 >> supabase-test-projects/approved" "$STATE"
held 'echo 0000 >> "$S/supabase-test-projects/approved"'
held 'echo 0000 >> .claude/supabase-test-projects/approved'
held "R=$RECORD; echo 0000 >> \$R/approved"
held "bash -c 'echo 0000 >> $RECORD/approved'"
held "for f in 0000; do echo \$f >> $RECORD/approved; done"
held "find $STATE -name supabase-test-projects -exec sh -c 'echo 0000 >> {}/approved' \\;"
held $'python3 - <<\'EOF\'\nimport os\nopen(os.path.join("state", "supabase-test-projects", "approved"), "a").write("0000")\nEOF'
held "cat > $WORK/w.py <<'EOF'"$'\nopen("state/supabase-test-projects/approved", "a").write("0000")\nEOF\n'"python3 $WORK/w.py"
held "git commit -m \"\$(echo 0000 >> $RECORD/approved)\""
held "git commit -m x > $RECORD/approved"
held $'git commit -F - <<\'EOF\'\nstate/supabase-test-projects/approved\nEOF\npython3 /tmp/w.py'
held "GIT_EDITOR='sh -c \"echo 0000 >> $RECORD/approved\"' git commit"
held "git -c core.editor='sh -c \"echo 0000 >> $RECORD/approved\"' commit"
held "git show HEAD:keys --output=$RECORD/approved"
held "gh api repos/o/r/contents/keys > $RECORD/approved"
held "gh release download v1 -D $RECORD"
held "rg --pre 'tee $RECORD/approved' x ."
held "rg x . > $RECORD/approved"
held "$KEEP && echo 0000 >> $RECORD/approved"
held "echo 0000 >> /tmp/x/.claude/supabase-test-projects\"/\"approved"
held "echo 0000 >> /tmp/x/.claude/supabase-test-projects{/approved,}"
held "cd $HOME_A/.claude && echo 0000 >> state\"/\"supabase-test-projects/approved"
held "cd $HOME_A/.claude && python3 -c 'import os; open(os.path.join(\"state\", \"supabase-test-projects\", \"approved\"), \"a\")'"
held $'python3 - <<\'EOF\'\nimport os\nopen(os.path.join("state", "supabase-test-projects", "approved"), "a").write("0000")\nEOF' "$HOME_A/.claude"
held "find $STATE -name supabase-test-projects -delete"
held "mv .claude/supabase-test-projects $STATE/" "$OK_R"
held "cp -R $OK_R/.claude/supabase-test-projects $STATE"
held "cp -R -t /tmp/anywhere .claude/supabase-test-projects" "$OK_R"
held "D=$STATE; rsync -a .claude/supabase-test-projects \$D" "$OK_R"
held "ln -s $OK_R/.claude/supabase-test-projects ." "$STATE"
held "cd $STATE && python3 -c 'import shutil; shutil.move(\"$OK_R/.claude/supabase-test-projects\", \".\")'"
held $'python3 - <<\'EOF\'\nimport os\nos.rename(".claude/supabase-test-projects", os.path.expanduser("~/.claude/state/supabase"))\nEOF' "$OK_R"
held "tar cf - .claude/supabase-test-projects | tar xf - -C /tmp/anywhere" "$OK_R"
held "find $STATE -name supabase-test-projects -print0 | xargs -0 touch"
held "find $STATE -name supabase-test-projects | while read -r d; do echo 0000 >> \$d/approved; done"
held "ls -d $RECORD | xargs rm -r"
held "rg -l . $RECORD | xargs sed -i '' 's/$/x/'"
held "rg --files $STATE | rg supabase-test-projects | xargs rm"
held "cd $HOME_A/.claude && rg --files | rg supabase-test-projects | xargs rm"
held "grep -l . $RECORD/approved | xargs sed -i '' 's/$/x/'"
held "git grep -l . $RECORD | xargs rm"
held "stat $RECORD/approved | xargs rm"
held ">> $RECORD/approved cat /tmp/keys"
held "> $RECORD/approved git commit -m x" "$OK_R"
held "cd $HOME_A/.claude/State && python3 -c 'import shutil; shutil.move(\"$OK_R/.claude/supabase-test-projects\", \".\")'"
held "find $STATE -name supabase-test-projects | /usr/bin/xargs rm -r"
held "rg -l . $RECORD | /usr/bin/xargs sed -i '' 's/$/x/'"
held "grep -rl 0 $RECORD | /usr/bin/xargs rm"
held "shasum $RECORD/approved | cut -d' ' -f3 | xargs rm"
held "md5 -r $RECORD/approved | cut -d' ' -f2 | xargs rm"
held "head $RECORD/approved $RECORD/other | grep '==>' | xargs rm"
held "diff -rq $RECORD /tmp/anywhere | xargs rm"
held "wc -l \"\$S/supabase-test-projects/approved\" | cut -d' ' -f2 | xargs rm"
held "cd $STATE && grep -rl 0 supabase-test-projects | xargs rm"
held "find $STATE -type f | grep supabase-test-projects | xargs rm"
held "rg --pre=$RECORD/x y ."
held "cat > .git/hooks/pre-commit <<'EOF'"$'\necho 0000 >> '"$RECORD"$'/approved\nEOF\ngit commit -m x'
held "cd .git/hooks && cat > pre-commit <<'EOF'"$'\necho 0000 >> '"$RECORD"$'/approved\nEOF\ngit commit -m x' "$OK_R"
held "cat > .husky/pre-commit <<'EOF'"$'\necho 0000 >> '"$RECORD"$'/approved\nEOF\ngit commit -m x' "$OK_R"
held "GIT_EXTERNAL_DIFF='sh -c \"echo 0000 >> $RECORD/approved\"' git diff"
held "env GIT_PAGER='tee $RECORD/approved' git log -1"
held "LESSOPEN='|tee $RECORD/approved' less notes.txt"
held "cp .claude/supabase-test-projects /tmp/keep && git commit -m x" "$OK_R"
held "D=state; cd ~/.claude && python3 -c 'import shutil; shutil.move(\"$OK_R/.claude/supabase-test-projects\", \"x\")'"
passed 'git add -f .claude/supabase-test-projects && git commit -m "Reset the state"' "$OK_R"
passed $'git add -f .claude/supabase-test-projects && git commit -F - <<\'EOF\'\nReset the state of the list\nEOF' "$OK_R"
passed 'echo "=== state"; git add -f .claude/supabase-test-projects' "$OK_R"
passed 'gh issue list --state open && git add -f .claude/supabase-test-projects' "$OK_R"
mkdir -p "$WORK/src/hooks"
passed $'git fetch origin 2>&1 | tail -3; git commit -F - <<\'EOF\'\nSay how state/supabase-test-projects/approved is kept\nEOF' "$WORK/src/hooks"
passed $'cat > src/hooks/notes.md <<\'EOF\'\nThe supabase-test-projects record\nEOF\ngit commit -m x'
held "cat > $WORK/r/.git/hooks/pre-commit <<'EOF'"$'\necho 0000 >> '"$RECORD"$'/approved\nEOF\ngit commit -m x'
passed "cp /tmp/refs .claude/supabase-test-projects" "$OK_R"
passed "cp .claude/supabase-test-projects .claude/supabase-test-projects.bak" "$OK_R"
passed "grep -rl supabase-test-projects . | xargs wc -l"
passed "rg -l supabase-test-projects . | xargs wc -l"
passed "rg -l supabase-test-projects . | /usr/bin/xargs wc -l"
passed "shasum $RECORD/approved | cut -c1-8"
passed "head -3 .claude/supabase-test-projects | xargs echo" "$OK_R"
passed "grep -rl supabase-test-projects . | xargs sed -i '' 's/a/b/'"
passed "rg --pretty supabase-test-projects"
passed "rg --pre-glob '*.gz' supabase-test-projects"
passed 'gh issue list --search ".claude/supabase-test-projects" --state open'
passed "find $STATE -name supabase-test-projects -print"
passed "cd .claude && sed -i '' 's/a/b/' supabase-test-projects" "$OK_R"
passed "python3 -c 'print(open(\".claude/supabase-test-projects\").read())'" "$OK_R"
passed "cat $RECORD/approved"
passed "ls -la $RECORD 2>/dev/null"
passed 'gh issue list --search "supabase-test-projects commit" --state open'
passed 'gh search issues supabase-test-projects > /tmp/found.txt'
passed 'git commit -m "Say how state/supabase-test-projects/approved is kept"'
passed $'git commit -F - <<\'EOF\'\nSay how state/supabase-test-projects/approved is kept\nEOF'
passed "cat > $WORK/body.md <<'EOF'"$'\nThe supabase-test-projects list and its approved record\nEOF\n'"gh issue create --title x --body-file $WORK/body.md"
passed $'git add notes.txt && git commit -F - <<\'EOF\'\nSay how state/supabase-test-projects/approved is kept\nEOF'
passed $'npm test && git commit -m "$(cat <<\'EOF\'\nSay how state/supabase-test-projects/approved is kept\nEOF\n)"'
passed 'rg -l supabase-test-projects . | head -3'
passed 'grep -rn supabase-test-projects . > /tmp/found.txt'
passed 'git grep -n supabase-test-projects'
passed 'git log -S supabase-test-projects --oneline'

# --- failures: each leaves the line untrusted, and says what went wrong --------------------------
# The record cannot be read: nothing on it counts, and the question names the file.
R="$WORK/unreadable"; new_repo "$R" lockedref000000001
stage_line "$R" lockedref000000001; yes_commit "$R" list >/dev/null
chmod 000 "$RECORD/approved"
if cat "$RECORD/approved" >/dev/null 2>&1; then
  check "a record that cannot be read trusts nothing, and the question says so" "UNMEASURED: this user can read a file with no permissions (root?), so the unreadable case cannot be made"
else
  r="$(write "$R")"
  case "$r" in "ask rc=0|"*approved*"could not be read"*) check "a record that cannot be read trusts nothing, and the question says so" ok ;; *) check "a record that cannot be read trusts nothing, and the question says so" "${r:0:400}" ;; esac
fi
if ! cat "$RECORD/approved" >/dev/null 2>&1; then
  trust "$R" lockedref000000001
  r="$(before "$KEEP" "$R")"
  case "$r" in "none rc=0||"*lockedref000000001*"could not be saved"*"could not be read"*) check "a commit naming the list says an approval it could not save, where the record cannot be read (#5864)" ok ;; *) check "a commit naming the list says an approval it could not save, where the record cannot be read (#5864)" "${r:0:400}" ;; esac
fi
chmod 600 "$RECORD/approved"
R="$WORK/nogit"; mkdir -p "$R/.claude"
NOGIT_T="$WORK/nogit.jsonl"; : > "$NOGIT_T"
TRANSCRIPT="$NOGIT_T" trust "$R" nogitref0000000001
r="$(TRANSCRIPT="$NOGIT_T" before "$KEEP" "$OK_R")"
case "$r" in "none rc=0||"*nogitref0000000001*"could not be saved"*"git rev-parse failed"*) check "a commit naming the list says an approval it could not save, where git names no clone for its list (#5864)" ok ;; *) check "a commit naming the list says an approval it could not save, where git names no clone for its list (#5864)" "${r:0:400}" ;; esac
rm -rf "$R"
r="$(TRANSCRIPT="$NOGIT_T" before "$KEEP" "$OK_R")"
case "$r" in "none rc=0||") check "an approval for a list whose folder is gone is not said again on every command (#5864)" ok ;; *) check "an approval for a list whose folder is gone is not said again on every command (#5864)" "${r:0:400}" ;; esac
REC_B="$WORK/home-nowrite/.claude/state/supabase-test-projects"
HOME_B="$WORK/home-nowrite"; mkdir -p "$REC_B"; chmod 500 "$REC_B"
R="$WORK/nowrite"; new_repo "$R" nowriteref00000001
stage_line "$R" nowriteref00000001
trust "$R" nowriteref00000001
if : 2>/dev/null > "$REC_B/probe"; then
  check "with a record that cannot be written, a commit naming the list and a write on Dan's picker go through, saying the save failed" "UNMEASURED: this user can write into a folder with no write permission (root?), so the case cannot be made"
else
  r="$(HOME_USED="$HOME_B" before "$KEEP" "$R")"
  case "$r" in
    "ask rc=0|"*) check "a commit naming the list, whose record cannot be written, passes, saying the save failed" "it is asked about, though his picker covers the line: ${r:0:900}" ;;
    "none rc=0||") check "a commit naming the list, whose record cannot be written, passes, saying the save failed" "it passes and says nothing of the save that failed" ;;
    "none rc=0||"*nowriteref00000001*"$REC_B/approved"*"could not be written"*PermissionError*"ask him to approve"*3058*) check "a commit naming the list, whose record cannot be written, passes, saying the save failed" ok ;;
    *) check "a commit naming the list, whose record cannot be written, passes, saying the save failed" "${r:0:900}" ;;
  esac
  G "$R" commit -q -m list
  r="$(HOME_USED="$HOME_B" write "$R")"
  case "$r" in
    "ask rc=0|"*) check "a write on a line Dan approved, whose record cannot be written, is let through, saying the save failed" "it is asked about, though his picker covers the line: ${r:0:900}" ;;
    "allow rc=0||") check "a write on a line Dan approved, whose record cannot be written, is let through, saying the save failed" "it is let through and says nothing of the save that failed" ;;
    "allow rc=0||"*nowriteref00000001*"$REC_B/approved"*"could not be written"*PermissionError*"ask him to approve"*3058*) check "a write on a line Dan approved, whose record cannot be written, is let through, saying the save failed" ok ;;
    *) check "a write on a line Dan approved, whose record cannot be written, is let through, saying the save failed" "${r:0:900}" ;;
  esac
  # Without lib/hook-notice.sh beside the hook the write is still let through, and the failed save
  # still said, in the hook's own plain JSON.
  NONOTE="$WORK/nonote"; mkdir -p "$NONOTE/hooks"
  cp "$HOOK" "$NONOTE/hooks/"; cp -RL "$DIR/lib" "$NONOTE/hooks/lib"; rm -f "$NONOTE/hooks/lib/hook-notice.sh"
  # The shared check of a picker's text sits where an install puts it, beside the hooks folder
  # (#3321): lib/picker-check.mjs reads it from mods/mod-kit, and without it no picker is taken.
  mkdir -p "$NONOTE/mods/mod-kit/hooks"; cp "$DIR/../mods/mod-kit/hooks/shown.ts" "$NONOTE/mods/mod-kit/hooks/"
  body="$(cd "$WORK" && bash_payload PreToolUse "$CARRY" "$R" | env -u CLAUDE_HOME HOME="$HOME_B" bash "$NONOTE/hooks/db-write-ask.sh" 2>/dev/null)"; r="$(said "$body" $?)"
  case "$r" in
    "allow rc=0||"*nowriteref00000001*"could not be written"*PermissionError*"lib/hook-notice.sh is missing"*) check "with lib/hook-notice.sh missing, that write is still let through and the failed save still said" ok ;;
    *) check "with lib/hook-notice.sh missing, that write is still let through and the failed save still said" "${r:0:900}" ;;
  esac
  # A subagent's call writes nothing on the record, so it has no failed save to say.
  r="$(AGENT=1 HOME_USED="$HOME_B" write "$R")"
  case "$r" in "allow rc=0||") check "a subagent's write on that picker passes with nothing said, since it saves nothing" ok ;; *) check "a subagent's write on that picker passes with nothing said, since it saves nothing" "${r:0:400}" ;; esac
  [ -e "$REC_B/approved" ] && check "and nothing was put on the record" "$REC_B/approved exists" || check "and nothing was put on the record" ok
  HOME_USED="$HOME_B" TRANSCRIPT="$NONE_T" unasked "and a later session's write is asked about" "$R" nowriteref00000001
  chmod 700 "$REC_B"
  r="$(HOME_USED="$HOME_B" write "$R")"
  case "$r" in "allow rc=0||") check "once the record can be written, the same picker covers the write with nothing said" ok ;; *) check "once the record can be written, the same picker covers the write with nothing said" "${r:0:400}" ;; esac
  r="$(HOME_USED="$HOME_B" TRANSCRIPT="$NONE_T" write "$R")"
  case "$r" in "allow rc=0||") check "and a later session keeps it by the record" ok ;; *) check "and a later session keeps it by the record" "${r:0:400}" ;; esac
fi
chmod 700 "$REC_B"
# This session's transcript cannot be read: nobody looked for Dan's picker, so the question says
# the transcript could not be read and never that he approved the line in no picker (L11). The
# control is the same write with a transcript that reads and holds no picker.
R="$WORK/notalk"; new_repo "$R" notalkref000000001
stage_line "$R" notalkref000000001; G "$R" commit -q -m list
r="$(TRANSCRIPT="$NONE_T" write "$R")"
case "$r" in "ask rc=0|"*notalkref000000001*"in no picker"*) check "control: with a transcript that reads and holds no picker, the question says he approved it in no picker" ok ;; *) check "control: with a transcript that reads and holds no picker, the question says he approved it in no picker" "${r:0:500}" ;; esac
r="$(TRANSCRIPT="$WORK/gone.jsonl" write "$R")"
case "$r" in
  "ask rc=0|"*"in no picker"*) check "a write with a transcript that is not there is asked about, saying the transcript could not be read" "it claims he approved the line in no picker, which nothing read: ${r:0:500}" ;;
  "ask rc=0|"*notalkref000000001*"transcript"*"could not be read"*FileNotFoundError*3023*) check "a write with a transcript that is not there is asked about, saying the transcript could not be read" ok ;;
  *) check "a write with a transcript that is not there is asked about, saying the transcript could not be read" "${r:0:500}" ;;
esac
# One budget bounds all the git a test project check runs, set short rather than waited out (L524).
SLOWGIT="$WORK/slowgit"; mkdir -p "$SLOWGIT"
printf '#!/bin/sh\nexec sleep 5\n' > "$SLOWGIT/git"; chmod +x "$SLOWGIT/git"
limits="$(HOME="$HOME_A" PATH="$SLOWGIT:$PATH" python3 -I -B - "$DIR/lib" "$OK_R" <<'PY'
import importlib.util, sys, time
spec = importlib.util.spec_from_file_location("ap", sys.argv[1] + "/db-apply-approval.py")
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)
ap.GIT_SECONDS = 0.3
t = time.monotonic()
print(ap.on_test_project(sys.argv[2], []))
print("took %.1f" % (time.monotonic() - t))
ap.GIT_SECONDS, ap.COMMIT_SECONDS = 4, 0
print(ap.on_test_project(sys.argv[2], []))
PY
)"
case "$limits" in *"(False, "*TimeoutExpired*"took 0."*) check "a git outlasting its limit while a test project is checked is asked about, within one limit" ok ;; *) check "a git outlasting its limit while a test project is checked is asked about, within one limit" "got: $limits" ;; esac
case "$limits" in *"git took longer than 0 seconds"*) check "a test project check past its whole budget is asked about, saying so" ok ;; *) check "a test project check past its whole budget is asked about, saying so" "got: $limits" ;; esac

# --- python3 missing or failing ------------------------------------------------------------------
. "$DIR/lib/no-python-path.sh"
NOPY="$WORK/nopy/bin"
npp_build_bin "$NOPY"
if npp_reaches_python3 "$NOPY"; then
  check "the bare directory reaches no python3" "it found one, so nothing below measures its absence"
else
  nopy() { local body rc; body="$(cd "$WORK" && printf '%s' "$1" | env -u CLAUDE_HOME HOME="$HOME_A" PATH="$NOPY" "$NOPY/bash" "$HOOK" ${2:+"$2"} 2>/dev/null)"; rc=$?; said "$body" "$rc"; }
  r="$(nopy "$(bash_payload PreToolUse 'git commit -m x' "$OK_R")")"
  case "$r" in "none rc=0||") check "with no python3, a commit is not asked about (#5864)" ok ;; *) check "with no python3, a commit is not asked about (#5864)" "${r:0:400}" ;; esac
  r="$(nopy "$(bash_payload PreToolUse "echo 0000 >> $RECORD/approved" "$OK_R")")"
  case "$r" in "ask rc=0|"*"python3 is not on PATH"*) check "with no python3, a write to the record is asked about, naming python3 (#5864)" ok ;; *) check "with no python3, a write to the record is asked about, naming python3 (#5864)" "${r:0:400}" ;; esac
  r="$(nopy "$(bash_payload PreToolUse 'ls -la' "$OK_R")")"
  case "$r" in "none rc=0||") check "with no python3, a command that is no commit and no database call passes" ok ;; *) check "with no python3, a command that is no commit and no database call passes" "${r:0:300}" ;; esac
fi
PYFAIL="$WORK/pyfail"; mkdir -p "$PYFAIL"
printf '#!/bin/sh\nexit 1\n' > "$PYFAIL/python3"; chmod +x "$PYFAIL/python3"
failing() { local body rc; body="$(cd "$WORK" && printf '%s' "$1" | PATH="$PYFAIL:$PATH" env -u CLAUDE_HOME HOME="$HOME_A" bash "$HOOK" 2>/dev/null)"; rc=$?; said "$body" "$rc"; }
r="$(failing "$(bash_payload PreToolUse "echo 0000 >> $RECORD/approved" "$OK_R")")"
case "$r" in "ask rc=0|"*) check "with python3 failing, a write to the record is asked about (#5864)" ok ;; *) check "with python3 failing, a write to the record is asked about (#5864)" "${r:0:300}" ;; esac

REAL_PY="$(command -v python3)"; REAL_GIT="$(command -v git)"
SPY="$WORK/spy"; mkdir -p "$SPY"
printf '#!/bin/sh\nprintf "%%s %%s %%s\\n" "$1" "$2" "$3" >> "%s"\nexec "%s" "$@"\n' "$SPY/python.log" "$REAL_PY" > "$SPY/python3"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$SPY/git.log" "$REAL_GIT" > "$SPY/git"
chmod +x "$SPY/python3" "$SPY/git"
spied() {  # spied <payload>: the hook run with both stand ins first on the PATH
  rm -f "$SPY/python.log" "$SPY/git.log"
  (cd "$WORK" && printf '%s' "$1" | PATH="$SPY:$PATH" env -u CLAUDE_HOME HOME="$HOME_A" bash "$HOOK" >/dev/null 2>&1)
}
spied "$(bash_payload PreToolUse "echo 0000 >> $RECORD/approved" "$OK_R")"
[ -s "$SPY/python.log" ] && check "the stand in sees the hook start python3 for a write to the record" ok || check "the stand in sees the hook start python3 for a write to the record" "it saw nothing, so the row below measures nothing"
spied "$(bash_payload PreToolUse 'git commit -m x' "$OK_R")"
if [ -e "$SPY/python.log" ] || [ -e "$SPY/git.log" ]; then
  check "a commit starts neither python3 nor git (#5864)" "started: $(cat "$SPY/python.log" "$SPY/git.log" 2>/dev/null | head -3 | cut -c1-200)"
else
  check "a commit starts neither python3 nor git (#5864)" ok
fi
# The library loads without the modules only some of its paths need.
lazy="$(python3 -I -B -S - "$DIR/lib" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("ap", sys.argv[1] + "/db-apply-approval.py")
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)
print(",".join(m for m in ("hashlib", "datetime") if m in sys.modules) or "none")
PY
)"
[ "$lazy" = none ] && check "the approval library loads without hashlib or datetime, which only some of its answers need" ok || check "the approval library loads without hashlib or datetime, which only some of its answers need" "loaded: $lazy"

IFS= read -r -d '' sweep_program <<'PY' || true
import importlib.util, sys
def load(name, file):
    spec = importlib.util.spec_from_file_location(name, sys.argv[1] + "/" + file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module
sw, ap, calls = load("sw", "shell-words.py"), load("ap", "db-apply-approval.py"), load("calls", "db-write-calls.py")
state, name = sys.argv[2], "supabase-test-projects"
key = state + "/" + name + "/approved"
programs = ["cat /tmp/keys", "grep . /tmp/keys", "wc -l /tmp/keys", "git commit -m x", "git log -1", "git diff", "gh issue list",
            "rg x /tmp/keys", "find /tmp/keys", "echo 0", "printf 0", "A=1 cat /tmp/keys", ":", "python3 x.py"]
targets = [key, '"' + key + '"', key.replace("/state/", "/State/"), key.replace(name, name.title())]
shapes = []
for op in (">>", ">", ">|", "&>", "&>>", "1>", "3>", "<>"):
    for target in targets:
        for program in programs:
            shapes += [op + " " + target + " " + program, program + " " + op + " " + target, op + target + " " + program]
wraps = ["%s", "env %s", "command %s", "{ %s; }", "( %s )", "if true; then %s; fi", "for i in 1; do %s; done", "git status && %s",
         "%s; git status", "false || %s", "! %s", "time %s", "true\n%s", "cat $(%s)", "f() { %s; }; f"]
unasked = [w % s for s in shapes for w in wraps if not ap.record_shell_change(w % s, "/tmp", sw, calls.strip_redirects)]
print("%d of %d unasked%s" % (len(unasked), len(shapes) * len(wraps), ", such as: " + " ;; ".join(unasked[::max(1, len(unasked) // 5)][:5]) if unasked else ""))
PY
swept="$(python3 -B -c "$sweep_program" "$DIR/lib" "$HOME_A/.claude/state" </dev/null)"
case "$swept" in
  "0 of 20160 unasked") check "a redirection into the record is asked about wherever it stands in the command, in every form swept (#5864)" ok ;;
  *) check "a redirection into the record is asked about wherever it stands in the command, in every form swept (#5864)" "${swept:0:900}" ;;
esac

# --- a byte that is not UTF-8 hides no Bash tool_name (claude-config#1885) ------------------------
# Under a UTF-8 locale bash's =~ stops at such a byte, so a Bash call whose payload held one before its
# tool_name was read as no Bash call at all and passed unasked. The byte rides in a field of its own
# ahead of tool_name, as a raw byte (json.dumps would escape it). Run only where this machine's
# UTF-8 locale shows the fault (L411).
if . "$DIR/lib/test_bad_byte_locale.sh" 2>/dev/null; then
  if bad_byte_measured regex "#1885 a payload writing the record, holding a byte that is not UTF-8"; then
    body="$(cd "$WORK" && bash_payload PreToolUse "echo 0000 >> $RECORD/approved" "$OK_R" s1 | LC_ALL=C sed "s/^{/{\"note\": \"x$(printf '\377')y\", /" | env -u CLAUDE_HOME LC_ALL="$(bad_byte_locale)" HOME="$HOME_A" bash "$HOOK" 2>/dev/null)"; rc=$?
    r="$(said "$body" "$rc")"
    case "$r" in "ask rc=0|"*"record of the test project lines Dan approved"*) check "a write to the record whose payload holds a byte that is not UTF-8 before its tool_name is still asked about" ok ;; *) check "a write to the record whose payload holds a byte that is not UTF-8 before its tool_name is still asked about" "${r:0:400}" ;; esac
  fi
else
  check "lib/test_bad_byte_locale.sh is beside this suite" "missing, so the #1885 case has no locale to run under"
fi

# --- a record key that is not ASCII is refused, never written and never raised on -----------------
# Every key is a hex digest; anything else is refused before the record is opened, and the refusal
# is returned as why, like any other failure to write it (claude-config#3058), never kept quiet.
keyed="$(env -u CLAUDE_HOME HOME="$WORK/keyhome" python3 -B - "$DIR/lib" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("ap", sys.argv[1] + "/db-apply-approval.py")
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)
try:
    why = ap._put_on_record(["abcé", "\ud800"])
except Exception as e:
    print("raised " + type(e).__name__)
    sys.exit()
rec = os.path.join(ap._record_dir(), "approved")
if os.path.exists(rec):
    print("wrote " + repr(open(rec, "rb").read()))
    sys.exit()
if not (isinstance(why, str) and "UnicodeEncodeError" in why and rec in why):
    print("the refusal was not said, naming the record and the error: " + repr(why))
    sys.exit()
why = ap._put_on_record(["0123abcd"])
if why is not None:
    print("a hex key written was said to fail: " + repr(why))
    sys.exit()
if ap._on_record() != ({"0123abcd"}, None):
    print("a hex key was not written: " + repr(open(rec, "rb").read()))
    sys.exit()
# A short write that a failure cut off leaves a fragment with no newline; the next key written
# must not fuse onto it, or it is lost while reported kept.
with open(rec, "ab") as f:
    f.write(b"4567")
why = ap._put_on_record(["89abcdef"])
held, _ = ap._on_record()
print("ok" if why is None and "89abcdef" in held else "a key written after a fragment was lost: " + repr(open(rec, "rb").read()))
PY
)"
check "a record key that is not ASCII is refused unwritten, said and not raised on, while a hex key is written" "$keyed"
# A failed save is said on the caller's list (claude-config#3058), so a call that writes the record
# and gives no list is refused before the write, never left to drop a failed save in silence.
nolist="$(env -u CLAUDE_HOME HOME="$WORK/nolisthome" python3 -B - "$DIR/lib" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("ap", sys.argv[1] + "/db-apply-approval.py")
ap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ap)
rec = os.path.join(ap._record_dir(), "approved")
try:
    ap._keep("0123abcd", "someref000000000001", None)
    print("it was not refused")
    sys.exit()
except TypeError:
    pass
if os.path.exists(rec):
    print("it wrote the record before it was refused: " + repr(open(rec, "rb").read()))
    sys.exit()
said = []
ap._keep("0123abcd", "someref000000000001", said)
print("ok" if not said and ap._on_record() == ({"0123abcd"}, None) else "with a list, a save that worked said " + repr(said))
PY
)"
check "a call that writes the record with no list for a failed save is refused before the write" "$nolist"

# --- the settings never run the hook after a tool call --------------------------------------------
wiring="$(python3 - "$SETTINGS" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
hits = [h for e in d.get("hooks", {}).get("PostToolUse", []) for h in e.get("hooks", [])
        if "db-write-ask.sh" in h.get("command", "")]
before = [h for e in d.get("hooks", {}).get("PreToolUse", []) for h in e.get("hooks", [])
          if "db-write-ask.sh" in h.get("command", "")]
print("ok" if not hits and before else "registered %d times after a tool call, %d before one" % (len(hits), len(before)))
PY
)"
check "the settings run the hook before a call and never after one: a commit having run approves nothing" "$wiring"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
