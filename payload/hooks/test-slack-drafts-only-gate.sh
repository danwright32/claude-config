#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans settings.hooks.json
# Tests for slack-drafts-only-gate.sh and its rule, slack_drafts_only_gate.py: the gate that leaves
# sessions only able to save Slack drafts (claude-config#2302).
#
# On 2026-11-05 two sessions on the work MacBook each posted a Slack reply after Dan picked a "Post"
# option in a picker, and he did not know either had gone out; one had reworded the text after he
# chose. Dan: "it should only ever save as draft in slack, never send directly." The written rule
# alone did not stop it, and a rule that lives only in a prompt is a hope (L27).
#
# The payloads are in the PreToolUse shape the Playwright gate's suite measured on Claude Code
# 2.1.274 (session_id, transcript_path, cwd, permission_mode, hook_event_name, tool_name,
# tool_input, tool_use_id). The Slack tool names are the ones the two integrations list today: the
# Slack plugin's mcp__plugin_slack_slack__* and the claude.ai connector's mcp__claude_ai_Slack__*.
#
# Probing the gate by hand (claude-config#2794): drive it the way this suite does, by piping a
# hook payload into the wrapper, never by importing slack_drafts_only_gate from a Python script.
# The rule's own source names Slack's posting endpoints, so the gate refuses any script that
# imports it as one that posts, and setting PYTHONPATH only changes which refusal comes back
# (measured 2026-11-11). For example:
#   jq -n --arg c 'node tools/x.mjs a.ts' '{hook_event_name:"PreToolUse",tool_name:"Bash",
#     tool_input:{command:$c},cwd:"."}' | bash payload/hooks/slack-drafts-only-gate.sh; echo $?
# Exit 0 is allowed and 2 is refused, with the reason on stderr.
#
# test-slack-drafts-only-gate.sh held every check of the gate, 2,633 of them, until on 2026-11-24 it
# ran past run-all-tests.sh's 1,200 second wall limit on GitHub's runners in three runs of four,
# each time stopping the config sync between the two Macs: one piece held against a fixed deadline
# had grown to most of it (L315). Its sections are now six suites, each a run of them in their
# order, dealt by their own measured cost (claude-config#3575): -scripts, -written-files,
# -file-arguments, test-slack-drafts-only-gate.sh itself (the gate as a whole: /nudge, a payload it
# cannot read, its time budget, a crash, its wiring and its cost), -runners and -tools-cache. Every
# check is as it was, and a comment saying "above" or "below" means in whichever of the six holds it.
#
# The world they all run in (the gate under test, the throwaway folder and its judgement cache, the
# result line, and the fixtures one section makes and a section in another suite reads) is
# lib/slack-drafts-gate-harness.sh, the one place each of them takes it from. The helper functions
# are the one thing each holds a copy of, below, because the gate reads functions only where they
# are called.
#
# This suite now holds the gate as a whole: /nudge, a payload it cannot read, a call it cannot judge
# in time, a crash inside its walk, its wiring, the merge helper's line, and its cost (the claude-sync
# line and the command that starts this suite). The cost checks judge the command that starts this
# suite, so it keeps this name and the sections whose text makes that command the costliest to judge.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/slack-drafts-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-harness.sh is missing, so there is no gate to run and no world to run it in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/slack-drafts-gate-cost-reads.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-reads.sh is missing, so what the cost cases judged cannot be read. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/slack-drafts-gate-cost-folder.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-cost-folder.sh is missing. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# The helpers every case is driven through, copied as they are into each of the six suites: the
# gate knows a shell function only where the text calling it defines it (lib/unknown-program.py,
# #3304), so with these in a sourced file it would read `run_bash "<a command that posts>"` as an
# unknown program running that command, and refuse a plain run of this suite.
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

# payload <tool name> <tool_input JSON> [cwd]: one PreToolUse payload in the measured shape.
payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() { # run_raw <stdin text>
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_tool() { run_raw "$(payload "$1" "$2")"; }
run_bash() { run_raw "$(payload Bash "$(bash_input "$1")")"; }

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }

echo "slack drafts only: /nudge is the one script let through"

if [ -f "$NUDGE" ]; then check "nudge.py is where the gate expects it, beside the hooks" ok
else check "nudge.py is where the gate expects it, beside the hooks" "missing $NUDGE"; fi
run_bash "python3 $NUDGE 'https://example.slack.com/archives/C0TEST1/p1730000000000100'"
allowed "the nudge script passes"
run_bash "python3 $T/copy/nudge.py 'https://example.slack.com/archives/C0TEST1/p1730000000000100'"
refused "a copy of the nudge script anywhere else is refused"

echo "slack drafts only: a payload it cannot read"

# Fails CLOSED on a call whose raw text names a send route: Claude Code writes the payload, so an
# unreadable one means the platform changed, and letting a send through unjudged is the harm this
# gate exists to stop. One that names no route passes, as every refusing gate does (#1922).
run_raw '{"tool_name": "mcp__claude_ai_Slack__slack_send_message", "tool_input": {"channel_id": "C1"'
refused "a send tool payload cut short"
says "and names the payload as the reason" "payload"
run_raw '{"tool_name": "Bash", "tool_input": {"command": "curl https://slack.com/api/chat.postMessage -d x"'
refused "a posting command cut short"
run_raw '{"tool_name": "Bash", "tool_input": {"command": ["curl", "https://hooks.slack.com/services/x"]}}'
refused "a posting command whose command came as a list of words"
run_raw '{"tool_name": "Bash", "tool_input": {"command": "ls -la"'
allowed "an unrelated call cut short"
# The reader not running at all: python3 off the PATH on a call it judges.
NOPY="$(mktemp -d "${TMPDIR:-/tmp}/slack-gate-nopy.XXXXXXXX")"
ln -s "$(command -v cat)" "$NOPY/cat"
errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
OUT="$(payload Bash "$(bash_input "python3 $T/alert.py")" | PATH="$NOPY" "$BASH" "$HOOK" 2>"$errf")"; RC=$?
ERR="$(cat "$errf")"
refused "a reader that cannot start refuses a call that runs a script"
says "and says the gate could not judge it" "could not"
# The quick exit, proved by what it does not start rather than by a timing: a plain push in the
# measured payload shape (its own {", a cwd and a transcript path full of slashes) passes with no
# python3 anywhere. A { matched without its space sent every call to python3 (0.05 s each).
for plain in "git push -u origin HEAD:fix/2302-slack-drafts-only" "git status" "ls -la $T" "rtk git status"; do
  OUT="$(payload Bash "$(bash_input "$plain")" | PATH="$NOPY" "$BASH" "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"
  case "$plain" in
    rtk*) refused "a wrapped command still goes to the full rule (here unable to start, so refused): $plain" ;;
    *) allowed "the quick exit passes without starting python3: $plain" ;;
  esac
done
rm -rf "$errf" "$NOPY"

echo "slack drafts only: a call it cannot judge in time is refused with its own reason (claude-config#2432)"

# On 2026-11-07 the TO FILE THESE line, bash lib/issue-spool.sh clear <project> <transcript .jsonl>
# <stamp .manifest>, was refused on every try on the work MacBook with "[command hook 42]: timed out;
# blocking because onFailure is block": Claude Code killed this gate at its 15 second timeout. The
# gate of that day read the session transcript as a shell script, the first 2 MB of it (MAX_FILE),
# about 12,000 commands: 5.6 seconds here at a load average of 90, and past 15 on that Mac. A gate
# killed at its timeout says nothing of why, so a call it ran out of time on read the same as one
# that sends. Now the gate stops itself inside its timeout and says it ran out of time.
#
# Timed by an injected clock, never the real one (L524, L290): under a test run,
# SLACK_GATE_TICK_BUDGET makes the clock count the gate's steps (each command judged, each file
# read) and the budget that many steps, so a case is decided by how much the gate reads, whatever
# the Mac's load. The clear line below took 895 steps on the real issue-spool.sh (2026-11-09); with
# the transcript read as code, as on 2026-11-07, it took 12,819.
TICKS=6000
mkdir -p "$T/big/proj"
python3 - "$T/big/session.jsonl" <<'PY'
# A transcript sized past the most the gate reads of any file (2 MB, MAX_FILE), as the real ones are
# (248 MB for one session on 2026-11-08), of JSON lines that read as shell commands, the first naming
# the endpoint the way a conversation about the gate does. The endpoint is put together here, so
# this suite run by hand is not itself refused for feeding python3 a script that names it.
import json, sys
endpoint = "chat." + "post" + "Message"
with open(sys.argv[1], "w") as f:
    f.write(json.dumps({"type": "user", "message": {"content": "curl -X POST https://slack.com/api/" + endpoint + " -d text=hi"}}) + "\n")
    i = 0
    while f.tell() < 3 * 1024 * 1024:
        f.write(json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Bash",
                "input": {"command": "cd /tmp/x%d && git status && echo 'a;b|c' && ls -la | head -%d" % (i, i % 50)}}]}}) + "\n")
        i += 1
PY
printf '%s\n' '{"keys":{}}' > "$T/big/claude-issue-findings.session.manifest"
# The same bytes with no extension, handed to a script that sources what it is handed: a file the
# gate cannot tell from a script, which the script runs, so it reads it as one. (Handed to a script
# that only counts its lines, it is that script's argument and is not read as code, #2797.)
# (Sourced by its path written out: one sourced through "$1" is refused unread since #2538, before any
# of it is read.)
cp "$T/big/session.jsonl" "$T/big/session"
printf '%s\n' '#!/usr/bin/env bash' ". \"$T/big/session\"" > "$T/big/count.sh"

run_budget() { # run_budget <tick budget> <command>: run_bash under a test run with the step clock
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "$2")" | HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET="$1" bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
lacks() { case "$ERR" in *"$2"*) check "$1" "stderr said '$2': ${ERR:0:400}" ;; *) check "$1" ok ;; esac; }

CLEAR="bash $DIR/lib/issue-spool.sh clear $T/big/proj $T/big/session.jsonl $T/big/claude-issue-findings.session.manifest"
run_budget "$TICKS" "$CLEAR"
allowed "the TO FILE THESE clear line over a 3 MB transcript naming chat.postMessage is judged within $TICKS steps"

# The control: a file it must read as code, sized the same, runs out of the same budget, and the
# refusal says it ran out of time rather than claiming a send.
run_budget "$TICKS" "bash $T/big/count.sh $T/big/session"
refused "a 3 MB file read as code that runs past the budget is refused, not left to the timeout"
says "that refusal says the gate ran out of time" "ran out of time"
says "and names the file whose commands it was judging" "judging the commands in $T/big/session ("
lacks "and does not claim the command posts" "posts to Slack:"
# Run out before a file is read, and the refusal names that file rather than the last one read.
run_budget 1 "$CLEAR"
refused "a budget that passes before the script is read refuses"
says "and names the file it was about to read" "about to read $DIR/lib/issue-spool.sh ("

# The step clock is a test seam only: outside a test run the setting is ignored, so a one step
# budget there still lets a small clear through.
errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
OUT="$(payload Bash "$(bash_input "bash $DIR/lib/issue-spool.sh clear $T/ds/proj $T/ds/session.jsonl $T/ds/claude-issue-findings.session.manifest")" \
  | env -u HOOK_TESTS_RUNNING SLACK_GATE_TICK_BUDGET=1 bash "$HOOK" 2>"$errf")"; RC=$?
ERR="$(cat "$errf")"; rm -f "$errf"
allowed "SLACK_GATE_TICK_BUDGET is ignored outside a test run"

# A lint run whose config imports more modules than IMPORT_MAX_FILES (claude-config#2470). In a work
# repository `pnpm run lint` was refused outright because the lint config's local imports pass 300,
# though nothing in it touches Slack, and builders went round the gate to lint at all. Dan,
# 2026-11-09: "Time budget past 300, repository files only". So past 300 the gate reads on, inside
# the budget above, while every module is inside the repository the script is in, each one still
# judged by the endpoint it names. A module outside that repository, a script in no repository and
# the budget running out are each refused as not checked, never allowed.
lint_tree() { # lint_tree <folder> <rule modules> [poster=N|outside=N|link=N|config-outside|no-repo|worktree]
  python3 - "$@" <<'PY'
# <folder> becomes a made up repository: package.json's lint script runs tools/lint.mjs, which imports
# eslint.config.mjs, which imports lint/groups/group-NN.mjs, each importing 16 of
# lint/rules/rule-NNNN.mjs. Read breadth first, rule N is module 2 + groups + N + 1.
#   poster=N        rule N also names a posting endpoint (put together here, so this suite names none)
#   outside=N       rule N also imports <folder>-shared/helper.mjs, outside the repository
#   link=N          rule N is a link to <folder>-shared/linked.mjs, outside the repository
#   config-outside  eslint.config.mjs itself imports <folder>-shared/helper.mjs, among the first 300
#   no-repo         the same tree in a plain folder
#   worktree        .git is the file git writes in a worktree, not a folder
import os, subprocess, sys
root, count, opts = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
num = {o.split("=")[0]: int(o.split("=")[1]) for o in opts if "=" in o}
shared, name = root + "-shared", os.path.basename(root)
for d in ("tools", "lint/groups", "lint/rules"):
    os.makedirs(os.path.join(root, d), exist_ok=True)
os.makedirs(shared, exist_ok=True)
if "worktree" in opts:
    with open(os.path.join(root, ".git"), "w") as f:
        f.write("gitdir: %s/.git/worktrees/%s\n" % (shared, name))
elif "no-repo" not in opts:
    subprocess.run(["git", "init", "-q", root], check=True)
with open(os.path.join(root, "package.json"), "w") as f:
    f.write('{"name": "%s", "private": true, "scripts": {"lint": "node ./tools/lint.mjs ."}}\n' % name)
with open(os.path.join(root, "tools", "lint.mjs"), "w") as f:
    f.write('import config from "../eslint.config.mjs";\nconsole.log(config.length);\n')
groups = (count + 15) // 16
with open(os.path.join(root, "eslint.config.mjs"), "w") as f:
    if "config-outside" in opts:
        f.write('import { helper } from "../%s-shared/helper.mjs";\n' % name)
    for g in range(groups):
        f.write('import group%02d from "./lint/groups/group-%02d.mjs";\n' % (g, g))
    f.write("export default [%s];\n" % ", ".join("group%02d" % g for g in range(groups)))
for g in range(groups):
    rules = range(g * 16, min(count, g * 16 + 16))
    with open(os.path.join(root, "lint", "groups", "group-%02d.mjs" % g), "w") as f:
        for r in rules:
            f.write('import rule%04d from "../rules/rule-%04d.mjs";\n' % (r, r))
        f.write("export default { rules: { %s } };\n" % ", ".join('"made-up/rule-%04d": rule%04d' % (r, r) for r in rules))
endpoint = "chat." + "post" + "Message"
for r in range(count):
    path = os.path.join(root, "lint", "rules", "rule-%04d.mjs" % r)
    if num.get("link") == r:
        os.symlink(os.path.join(shared, "linked.mjs"), path)
        continue
    with open(path, "w") as f:
        if num.get("outside") == r:
            f.write('import { helper } from "../../../%s-shared/helper.mjs";\n' % name)
        f.write('export default { meta: { type: "problem" }, create(context) { return { Identifier(node) {\n')
        f.write('  if (node.name === "forbidden%d") context.report({ node, message: "no forbidden%d" });\n' % (r, r))
        if num.get("poster") == r:
            f.write('  fetch("https://slack.com/api/%s", { method: "POST", body: node.name });\n' % endpoint)
        f.write("} }; } };\n")
for helper in ("helper.mjs", "linked.mjs"):
    with open(os.path.join(shared, helper), "w") as f:
        f.write("export const helper = (name) => name.toLowerCase();\nexport default {};\n")
PY
}
run_lint() { # run_lint <tick budget> <folder>: `pnpm run lint` as a session calls it in that folder
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "pnpm run lint")" "$2" | HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET="$1" bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
mkdir -p "$T/lint"
# 320 rules, so the lint script reaches 342 modules: itself, the config, 20 groups and the rules.
lint_tree "$T/lint/clean" 320
run_lint "$TICKS" "$T/lint/clean"
allowed "a lint script reaching 342 modules, all in its repository and none posting, is allowed"
lint_tree "$T/lint/wt" 320 worktree
run_lint "$TICKS" "$T/lint/wt"
allowed "and so is one in a worktree, whose .git is a file"
# The control: one module past the first 300 that posts is still read, and refused by name.
lint_tree "$T/lint/poster" 320 poster=310
run_lint "$TICKS" "$T/lint/poster"
refused "one posting module among 342, read after the first 300, is refused"
says "that refusal names the posting module" "rule-0310.mjs"
says "and the endpoint it names" "which posts to Slack (it names chat.postMessage)"
says "and says the command posts" "REFUSED: this command posts to Slack"
# A module outside the repository ends the reading: whether it comes after the first 300 ...
lint_tree "$T/lint/out" 320 outside=305
run_lint "$TICKS" "$T/lint/out"
refused "a module outside the repository, reached past 300, is refused"
says "that refusal names the module outside" "/lint/out-shared/helper.mjs) is outside the repository"
says "and the repository it is outside" "/lint/out: the script ./tools/lint.mjs, which imports"
says "and says the check could not be made" "REFUSED: the gate could not check whether this command posts to Slack"
lacks "and does not claim the command posts" "REFUSED: this command posts to Slack"
# ... among them (the walk passes 300 only when every module it has read is inside too) ...
lint_tree "$T/lint/early" 320 config-outside
run_lint "$TICKS" "$T/lint/early"
refused "a module outside the repository among the first 300 is refused once the walk passes 300"
says "that refusal names the module outside" "/lint/early-shared/helper.mjs) is outside the repository"
says "and the repository it is outside" "/lint/early: the script ./tools/lint.mjs, which imports"
# ... or is inside by its path and outside by where its link leads.
lint_tree "$T/lint/link" 320 link=306
run_lint "$TICKS" "$T/lint/link"
refused "a module that is a link to a file outside the repository is refused"
says "that refusal names the file the link leads to" "/lint/link-shared/linked.mjs) is outside the repository"
says "and the repository it is outside" "/lint/link: the script ./tools/lint.mjs, which imports"
# A script in no repository is read no further than it ever was. The throwaway folder has to be in
# none itself for that to be measured, so that is checked first and said (L411).
if (d="$(cd "$T" && pwd -P)"; while [ "$d" != "/" ] && [ ! -e "$d/.git" ]; do d="$(dirname "$d")"; done; [ -e "$d/.git" ]); then
  check "the throwaway folder is in no repository, as the no repository cases need" "it is inside one: $T"
else check "the throwaway folder is in no repository, as the no repository cases need" ok; fi
lint_tree "$T/lint/plain" 320 no-repo
run_lint "$TICKS" "$T/lint/plain"
refused "a lint script reaching 342 modules in no repository is refused"
says "that refusal says the imports go past what it reads" "more than 300 modules"
says "and that the script is in no repository" "is not inside a repository"
lacks "and does not claim the command posts" "REFUSED: this command posts to Slack"
# The budget running out past 300 is refused as not checked, saying how far the reading got.
run_lint 330 "$T/lint/clean"
refused "the budget running out while reading past 300 modules is refused, never allowed"
says "that refusal says the gate ran out of time" "ran out of time"
says "and that the command was not checked" "was not checked"
says "and how far past 300 the reading got" "of the modules the script ./tools/lint.mjs imports (past 300"
lacks "and does not claim the command posts" "posts to Slack:"

# The budget was looked at only between commands and before each file, so work inside one file's
# walk was never timed (claude-config#2571): on 2026-11-09 the walk of one script took 41 s of
# processor time (#2569), the budget passed unseen, Claude Code killed the hook at 15 seconds, and
# the session saw "[command hook 44]: timed out" with no gate named. On the real clock the budget
# now interrupts the walk wherever it is, and a reader that cannot be interrupted (held inside one
# long call into C) is ended a little later by a watchdog, so either way the gate's own refusal is
# what prints. Proved by which of the two stopped the walk and where, never by how long anything
# took (L290): the real reader runs behind the real wrapper with a budget of half a second and a
# hard stop at 2, and the walk of the script's variables is made slow before it starts, by 4
# seconds of Python or by one call into C that nothing can interrupt and that runs several times
# longer than the hard stop (a sum over two thousand million numbers: measured on 2026-11-10, the
# interruption reached a backtracking regular expression at once, and reached this sum only when
# it had finished). Slow work that was let run to its end leaves a mark, and work the gate stopped
# part way leaves none: before this the gate refused such a walk too, but only at the next file
# it came to after the slow work had finished, however long that took. The third slow case is an interruption that something swallowed (an exception raised from
# a timer can land in code that discards it), after which the walk went on to an answer: once the
# budget has interrupted a walk, no answer it gives afterwards is an allow.
mkdir -p "$T/slow/hooks" "$T/slow/lib"
cp "$HOOK" "$T/slow/hooks/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/slow/hooks/lib"
cat > "$T/slow/hooks/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os, sys, time
spec = importlib.util.spec_from_file_location("gate", os.environ["SLOW_REAL_READER"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
gate.BUDGET_SECONDS = 0.5
if hasattr(gate, "HARD_STOP_SECONDS"):
    gate.HARD_STOP_SECONDS = 2.0
how = os.environ["SLOW_HOW"]
def spin(seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        pass
real_walk = gate.Judge.sh_walk
def slow_walk(self, s, *a, **k):
    if "SLOW-2571" in s:
        if how == "python":
            spin(4)
        elif how == "c":
            sum(range(2 * 10**9))
        open(os.environ["SLOW_MARK"], "a").write("finished\n")
    return real_walk(self, s, *a, **k)
gate.Judge.sh_walk = slow_walk
real_line = gate.Judge.line
def slow_line(self, s, cwd, depth, whole):
    out = real_line(self, s, cwd, depth, whole)
    if how == "swallowed" and depth == 0:
        try:
            spin(4)  # the walk has its answer, and the budget passes before it hands it back
        except BaseException:
            pass
    return out
gate.Judge.line = slow_line
gate.main()
PY
printf '%s\n' 'echo "hi"' > "$T/slow/lib/x.sh"
printf '%s\n' '#!/bin/bash' '# SLOW-2571' 'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' '. "$ROOT/lib/x.sh"' > "$T/slow/run.sh"
run_slow() { # run_slow <no|python|swallowed|c>: judge `bash run.sh` on the real clock, slowed that way
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  rm -f "$T/slow/mark"
  OUT="$(payload Bash "$(bash_input "bash $T/slow/run.sh")" | env -u SLACK_GATE_TICK_BUDGET SLOW_REAL_READER="$DIR/slack_drafts_only_gate.py" SLOW_HOW="$1" SLOW_MARK="$T/slow/mark" bash "$T/slow/hooks/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
unfinished() { if [ -e "$T/slow/mark" ]; then check "$1" "the slow work ran to its end before the gate answered"; else check "$1" ok; fi; }
# The control: with nothing slow the copy allows the script and the walk of run.sh is reached, so
# the mark means what it says and the short budget alone refuses nothing.
run_slow no
allowed "with nothing slow, a script sourcing a quiet helper passes under the short budget"
if [ -e "$T/slow/mark" ]; then check "and the walk of the script was reached" ok; else check "and the walk of the script was reached" "no mark was left, so the walk of run.sh was never reached"; fi
run_slow python
refused "a walk of one file that runs past the budget is refused"
says "that refusal says the gate ran out of time" "ran out of time"
says "and names the file whose walk it was in" "judging the commands in $T/slow/run.sh ("
unfinished "and the walk was stopped inside the file, not after it"
run_slow swallowed
refused "a walk whose interruption was swallowed, and which went on to an answer, is refused all the same"
says "and that refusal says the gate ran out of time too" "ran out of time"
run_slow c
refused "a reader held inside one long call into C is refused too"
says "and says the gate could not judge the call" "could not judge this call"
says "and that the reader was stopped for taking too long" "Timeout"
unfinished "and it was stopped inside the call, not after it"

# The budget sits inside the timeout the settings give the gate, with room for python3 to start and
# for the one file it may be reading when the budget passes (MAX_FILE read as commands took 2.8
# seconds under a profiler at a load average of 222 on 2026-11-09).
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
[ -n "$SETTINGS" ] || room="neither settings.hooks.json nor settings.json is in $DIR/.., so there is no timeout to compare"
[ -z "$SETTINGS" ] || room="$(python3 - "$SETTINGS" "$DIR/slack_drafts_only_gate.py" <<'PY'
import json, re, sys
timeout = None
for g in json.load(open(sys.argv[1])).get("hooks", {}).get("PreToolUse", []):
    for h in g.get("hooks", []):
        if h.get("command", "").endswith("hooks/slack-drafts-only-gate.sh"):
            timeout = h.get("timeout")
m = re.search(r"^BUDGET_SECONDS = (\d+)$", open(sys.argv[2]).read(), re.M)
if timeout is None or not m:
    print("no registered timeout or no BUDGET_SECONDS line to compare"); sys.exit()
print("ok" if int(m.group(1)) <= timeout - 4 else "BUDGET_SECONDS %s leaves under 4 of the %s second timeout" % (m.group(1), timeout))
PY
)"
check "the gate's own budget leaves at least 4 seconds of its registered timeout" "$room"
# And the hard stop, which ends a reader the budget could not interrupt, still leaves the wrapper 2
# seconds of that timeout to print its refusal (claude-config#2571): a hard stop at or past the
# timeout is Claude Code's kill again, with no gate named. The 2 is the floor this check sets, not
# measured; on 2026-11-10, with the Mac's load average over 50, a hook whose reader was ended by
# a hard stop set at 1 s had answered 1.19 s after it was started, so everything outside the
# reader's own time (the wrapper, python3 starting, the refusal) took 0.19 s.
[ -n "$SETTINGS" ] || stop_room="$room"
[ -z "$SETTINGS" ] || stop_room="$(python3 - "$SETTINGS" "$DIR/slack_drafts_only_gate.py" <<'PY'
import json, re, sys
timeout = None
for g in json.load(open(sys.argv[1])).get("hooks", {}).get("PreToolUse", []):
    for h in g.get("hooks", []):
        if h.get("command", "").endswith("hooks/slack-drafts-only-gate.sh"):
            timeout = h.get("timeout")
src = open(sys.argv[2]).read()
budget = re.search(r"^BUDGET_SECONDS = (\d+)$", src, re.M)
extra = re.search(r"^HARD_STOP_SECONDS = BUDGET_SECONDS \+ (\d+)$", src, re.M)
if timeout is None or not budget or not extra:
    print("no registered timeout, BUDGET_SECONDS line or HARD_STOP_SECONDS line to compare"); sys.exit()
stop = int(budget.group(1)) + int(extra.group(1))
print("ok" if stop <= timeout - 2 else "HARD_STOP_SECONDS %s leaves under 2 of the %s second timeout" % (stop, timeout))
PY
)"
check "and its hard stop leaves at least 2 seconds of that timeout" "$stop_room"

echo "slack drafts only: a crash inside the walk of a script is no verdict (claude-config#2573)"

# On 2026-11-09, while #2569 was being fixed, sh_binds briefly raised AttributeError, and with that
# fault in place the gate allowed `bash lib/merge-when-ready.sh` in 0.24 s: the handler around a
# script read as commands took the crash for a script that cannot be read, and such a script passes
# when it names no endpoint itself, whatever it goes on to source. So a fault in the gate's own
# walk read as a clean script. Here the real reader runs behind the real wrapper with that one
# fault put back (CRASH_IN names the function, which raises the first time it is asked), over a
# script that sets a variable in an if and then sources a helper: one that posts, and one that
# does not, since a walk that crashed has judged neither.
mkdir -p "$T/crash/hooks" "$T/crash/posts/lib" "$T/crash/quiet/lib"
cp "$HOOK" "$T/crash/hooks/slack-drafts-only-gate.sh"
ln -s "$DIR/lib" "$T/crash/hooks/lib"
cat > "$T/crash/hooks/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("gate", os.environ["CRASH_REAL_READER"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
name = os.environ.get("CRASH_IN", "")
if name:
    def crashing(*a, **k):
        raise AttributeError("'NoneType' object has no attribute 'search'")
    setattr(gate.Judge, name, staticmethod(crashing))
gate.main()
PY
for tree in posts quiet; do
  cp "$T/sv/$tree/lib/x.sh" "$T/crash/$tree/lib/x.sh"
  printf '%s\n' '#!/bin/bash' 'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' 'MODE=one' \
    'if [ -n "$1" ]; then' '  MODE=two' 'fi' '. "$ROOT/lib/x.sh"' > "$T/crash/$tree/run.sh"
  printf '%s\n' '{"scripts": {"go": "MODE=one; if [ -n \"$1\" ]; then MODE=two; fi; . ./lib/x.sh"}}' > "$T/crash/$tree/package.json"
done
run_crash() { # run_crash <function to crash, or ""> <command>: run_bash through the faulted reader
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "$2")" | CRASH_REAL_READER="$DIR/slack_drafts_only_gate.py" CRASH_IN="$1" bash "$T/crash/hooks/slack-drafts-only-gate.sh" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
# The control: with no fault the copy judges as the gate does, so what follows is the fault's doing.
run_crash "" "bash $T/crash/posts/run.sh"
refused "with no fault, the script sourcing a helper that posts is refused"
says "and that refusal names the helper" "lib/x.sh"
run_crash "" "bash $T/crash/quiet/run.sh"
allowed "with no fault, the script sourcing a helper that does not post passes"
run_crash "" "npm --prefix $T/crash/posts run go"
refused "with no fault, the package script sourcing a helper that posts is refused"
run_crash "" "npm --prefix $T/crash/quiet run go"
allowed "with no fault, the package script sourcing a helper that does not post passes"
# Each way a script's commands are reached: the file a shell is handed, a shell fed them on its
# input, and a package script. sh_binds is asked inside the walk of the script's variables,
# sh_source_word when the source command itself is judged.
for fault in sh_binds sh_source_word; do
  for tree in posts quiet; do
    run_crash "$fault" "bash $T/crash/$tree/run.sh"
    refused "a crash in $fault while walking a script that sources a helper ($tree) is refused"
    says "and says the gate could not judge the call" "could not judge this call"
    lacks "and does not claim the command posts" "posts to Slack:"
    run_crash "$fault" "cd $T/crash/$tree && bash <<'EOF'
$(cat "$T/crash/$tree/run.sh")
EOF"
    refused "the same crash in commands a shell is fed on its input ($tree) is refused"
    says "and says the gate could not judge the call" "could not judge this call"
    run_crash "$fault" "npm --prefix $T/crash/$tree run go"
    refused "the same crash in a package script's commands ($tree) is refused"
    says "and says the gate could not judge the call" "could not judge this call"
  done
done
# A script the reader cannot read as commands at all is not a crash of the walk: it is judged as it
# was, by what it names. The reader is made to fail on the script's own text, and on no other.
cat > "$T/crash/hooks/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("gate", os.environ["CRASH_REAL_READER"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
real_load = gate.load_reader
def load():
    sw = real_load()
    real = sw.every_command
    def every_command(s, *a, **k):
        if "UNREADABLE-2573" in s and "\n" in s:
            raise sw.Unreadable()
        return real(s, *a, **k)
    sw.every_command = every_command
    return sw
gate.load_reader = load
gate.main()
PY
printf '%s\n' '#!/bin/bash' '# UNREADABLE-2573' 'echo hi' > "$T/crash/quiet/odd.sh"
printf '%s\n' '#!/bin/bash' '# UNREADABLE-2573' "$(cat "$T/sv/posts/lib/x.sh")" > "$T/crash/posts/odd.sh"
run_crash "" "bash $T/crash/quiet/odd.sh"
allowed "a script the reader cannot read as commands, naming no endpoint, still passes"
run_crash "" "bash $T/crash/posts/odd.sh"
refused "a script the reader cannot read as commands, naming an endpoint, is still refused"
says "and that refusal says it could not be read as commands" "could not be read as commands"
# A shell script handed a data file is read once more, for what it does with its arguments
# (shell_acts), and that reading kept the broad handler (claude-config#2593): a fault in the gate's
# own walk there was reported as a script that could not be read as commands, which claims a post
# and names the wrong cause. The reader is made to fail only where shell_acts asks it (ACTS_RAISES
# names what it raises), over a script that never touches the file it is handed, which names an
# endpoint.
cat > "$T/crash/hooks/slack_drafts_only_gate.py" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("gate", os.environ["CRASH_REAL_READER"])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
real_load = gate.load_reader
def load():
    sw = real_load()
    real = sw.every_command
    def every_command(s, *a, **k):
        kind = os.environ.get("ACTS_RAISES", "")
        if kind and sys._getframe(1).f_code.co_name == "shell_acts":
            raise {"fault": AttributeError("a fault"), "unreadable": sw.Unreadable(),
                   "late": gate.OutOfTime("judging what a script does with its arguments")}[kind]
        return real(s, *a, **k)
    sw.every_command = every_command
    return sw
gate.load_reader = load
gate.main()
PY
printf '%s\n' '#!/bin/bash' 'echo hi' > "$T/crash/quiet/ignores.sh"
run_crash "" "bash $T/crash/quiet/ignores.sh $T/ds/msg.json"
allowed "with no fault, a script that ignores the data file it is handed passes"
ACTS_RAISES=fault run_crash "" "bash $T/crash/quiet/ignores.sh $T/ds/msg.json"
refused "a crash while reading what a shell script does with its arguments is refused"
says "and says the gate could not judge the call" "could not judge this call"
lacks "and does not claim the command posts" "posts to Slack:"
lacks "and does not say the script could not be read" "could not be read as commands"
ACTS_RAISES=unreadable run_crash "" "bash $T/crash/quiet/ignores.sh $T/ds/msg.json"
refused "a script the reader cannot read for what it does with its arguments is still refused"
says "and that refusal says it could not be read as commands" "could not be read as commands to see what it does"
ACTS_RAISES=late run_crash "" "bash $T/crash/quiet/ignores.sh $T/ds/msg.json"
refused "the budget running out while reading what a script does with its arguments is refused"
says "and says the gate ran out of time" "ran out of time judging this call"
lacks "and does not say the script could not be read" "could not be read as commands"
# The same rule where the gate asks the reader for a text's commands (the line being judged, the
# walk of its variables, the names a sourced file binds): the reader saying it cannot read the text
# gives what it gave (nothing known, every name bound, no command's place), and any other error
# from it is a fault that is not swallowed into one of those answers.
cat > "$T/crash/parse.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
d = sys.argv[2]
text = open(d + "/run.sh").read()
def ask(make):
    # The error is made from this judge's own copy of the reader: each load is a module of its own,
    # so another copy's Unreadable is not the class this one catches.
    judge = gate.Judge(gate.load_reader())
    error = make(judge.sw)
    def commands(*a, **k):
        raise error
    judge.sw.commands = commands
    got = {}
    for label, call in (("the walk of its variables", lambda: judge.sh_walk(text, d, "run.sh", True, 0)),
                        ("the names a sourced file binds", lambda: judge.sh_bound_in(d + "/run.sh", {"MODE"}, d, True, "run.sh", 1, set())),
                        ("the line being judged", lambda: judge.line("echo hi", d, 0, "echo hi"))):
        try:
            got[label] = ("gave", call())
        except Exception as e:
            got[label] = ("raised", type(e).__name__)
    return got
wrong = []
for label, (how, what) in ask(lambda sw: AttributeError("a fault")).items():
    if (how, what) != ("raised", "AttributeError"):
        wrong.append("a fault in the reader, asked for %s, was taken as an answer: %r" % (label, what))
unreadable = ask(lambda sw: sw.Unreadable())
expect = {"the walk of its variables": ("gave", {"regions": {}, "top": 0, "lost": [], "bodies": []}),
          "the names a sourced file binds": ("gave", {"MODE"}), "the line being judged": ("gave", None)}
for label in expect:
    if unreadable[label] != expect[label]:
        wrong.append("a text the reader cannot read, asked for %s, %s %r" % ((label,) + unreadable[label]))
print("; ".join(wrong) or "ok")
PY
parse="$(python3 "$T/crash/parse.py" "$DIR/slack_drafts_only_gate.py" "$T/crash/quiet" 2>&1)"
check "a fault in the reader is not taken for a text it cannot read, in each place the gate asks it (#2573)" "$parse"

echo "slack drafts only: it is wired"

. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
if [ -z "$SETTINGS" ]; then
  check "a settings file registers the gate" "neither settings.hooks.json nor settings.json is in $DIR/.."
else
  wiring="$(python3 - "$SETTINGS" <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1]))
matchers = []
for g in d.get("hooks", {}).get("PreToolUse", []):
    for h in g.get("hooks", []):
        if h.get("command", "").endswith("hooks/slack-drafts-only-gate.sh"):
            if h.get("onFailure") != "block":
                print("the gate is not registered with onFailure block"); sys.exit()
            matchers.append(g.get("matcher", ""))
if not matchers:
    print("no PreToolUse group runs slack-drafts-only-gate.sh"); sys.exit()
must = ["Bash", "mcp__plugin_slack_slack__slack_send_message", "mcp__plugin_slack_slack__slack_schedule_message",
        "mcp__claude_ai_Slack__slack_send_message", "mcp__claude_ai_Slack__slack_schedule_message",
        "mcp__some_future_connector__slack_send_message"]
mustnot = ["Read", "Write", "mcp__playwright__browser_navigate"]
for name in must:
    if not any(re.fullmatch(m, name) for m in matchers):
        print("no matcher routes " + name); sys.exit()
for name in mustnot:
    if any(m == "" or re.fullmatch(m, name) for m in matchers):
        print("a matcher also routes " + name); sys.exit()
print("ok")
PY
)"
  check "the gate is registered under PreToolUse for Bash and every Slack tool, to block" "$wiring"
fi

# ---- #2683: a file run or sourced by a path the gate cannot work out, refused only when switched on ----
# #2678's probe found every way of running a file allowed once the gate could not work out its path:
# after an eval, after a wait on a condition it cannot read, through a variable nothing sets. Refusing
# that is built behind a switch that ships off (Dan, 2026-11-10: measure first, as #2538 does for
# sourcing), so with it off every verdict is what it was, and the measurement turns it on through
# SLACK_GATE_UNWORKED_PATHS=refuse. Each shape is in a tree whose files all post, so a pass with the
# switch off is the file left unread, exactly as before.
run_ur() { # run_ur <switch value> <command>: run_bash with SLACK_GATE_UNWORKED_PATHS set to that value
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(payload Bash "$(bash_input "$2")" | SLACK_GATE_UNWORKED_PATHS="$1" bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
UR="$T/ur"
for tree in posts quiet; do
  mkdir -p "$UR/$tree/tests" "$UR/$tree/tools/lib"
done
printf '%s\n' 'import json, urllib.request' \
  'urllib.request.urlopen("https://slack.com/api/chat.postMessage", data=json.dumps({"text": "hi"}).encode())' \
  > "$UR/posts/tools/lib/act.py"
printf '%s\n' '#!/bin/bash' 'curl -s -X POST https://slack.com/api/chat.postMessage -d channel=C1 -d text=hi' \
  > "$UR/posts/tools/lib/act.sh"
printf '%s\n' 'fetch("https://slack.com/api/chat.postMessage", { method: "POST", body: "{}" });' > "$UR/posts/tools/lib/act.js"
printf '%s\n' 'print("hi")' > "$UR/quiet/tools/lib/act.py"
printf '%s\n' '#!/bin/bash' 'echo hi' > "$UR/quiet/tools/lib/act.sh"
printf '%s\n' 'console.log("hi");' > "$UR/quiet/tools/lib/act.js"
chmod +x "$UR/posts/tools/lib/act.sh" "$UR/quiet/tools/lib/act.sh"
UR_TOP='DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
UP=..'
# The ways the walk loses ROOT (#2678's probe): an eval, a wait whose condition it cannot read
# (lib/hang-wait.sh evaluates it in the caller's shell), and a variable nothing in the script sets.
ur_lose() { case "$1" in
  evald) printf '%s\n' 'eval "$1"' ;;
  hang) printf '%s\n' ". \"$DIR/lib/hang-wait.sh\" || exit 1" 'hang_wait "$cond" 1 || exit 1' ;;
  unset) : ;;
esac; }
# The ways of running a file: <name>:<line, with @V@ for the folder holding the tools, and @U@ for
# the way up to it from the script's own, spelt from BASH_SOURCE>.
UR_FORMS=('python3:python3 "@V@/tools/lib/act.py"' 'python3B:python3 -B "@V@/tools/lib/act.py"'
  'bash:bash "@V@/tools/lib/act.sh"' 'sh:sh "@V@/tools/lib/act.sh"' 'node:node "@V@/tools/lib/act.js"'
  'source:source "@V@/tools/lib/act.sh"' 'dot:. "@V@/tools/lib/act.sh"' 'direct:"@V@/tools/lib/act.sh"'
  'subst:out="$(python3 "@V@/tools/lib/act.py" 2>&1)"' 'bsource:python3 "${BASH_SOURCE[0]%/*}/@U@/tools/lib/act.py"')
for tree in posts quiet; do
  for lose in evald hang unset; do
    v='$ROOT' u='$UP'; [ "$lose" = unset ] && v='$NOT_SET_2683' u='$NOT_SET_2683'
    for form in "${UR_FORMS[@]}"; do
      line="${form#*:}"; line="${line//@V@/$v}"; line="${line//@U@/$u}"
      { printf '%s\n' '#!/bin/bash' "$UR_TOP"; ur_lose "$lose"; printf '%s\n' "$line"; } > "$UR/$tree/tests/$lose-${form%%:*}.sh"
    done
  done
done
for lose in evald hang unset; do
  for form in "${UR_FORMS[@]}"; do
    f="$UR/posts/tests/$lose-${form%%:*}.sh"
    run_bash "bash $f"
    case "${form%%:*}" in
      source|dot)  # sourced, it is refused with the switch off too (#2538)
        refused "switched off by default, a file sourced by a path the gate cannot work out is still refused ($lose, ${form%%:*})"
        says "and it names the path ($lose, ${form%%:*})" "a path the gate cannot work out" ;;
      *) allowed "switched off by default: a file run by a path the gate cannot work out is let through unread ($lose, ${form%%:*})" ;;
    esac
    run_ur refuse "bash $f"
    refused "switched on: a file run by a path the gate cannot work out is refused ($lose, ${form%%:*})"
    says "it says it could not check, not that it found a post ($lose, ${form%%:*})" "REFUSED: the gate could not check whether this command posts to Slack"
    says "it names the path it could not work out ($lose, ${form%%:*})" "a path the gate cannot work out"
  done
done
# Not only a file that posts: the gate cannot read it, so it cannot tell one that does not.
run_ur refuse "bash $UR/quiet/tests/unset-python3.sh"
refused "switched on: a file that does not post, run by a path the gate cannot work out, is refused too"
# The reason names the script, its line, and the variable.
run_ur refuse "bash $UR/posts/tests/unset-bash.sh"
says "it names the script and line it stopped at" "the script $UR/posts/tests/unset-bash.sh, line 5, runs"
says "it names the variable that is not certain" "\$NOT_SET_2683 is not certain there"
says "it says what to do" "Write the path so it can be worked out"
run_ur refuse "bash $UR/posts/tests/evald-node.sh"
says "past an eval it names the line where the walk stopped" "since the gate stops following the script's variables at line 5: eval \"\$1\""
run_ur refuse "bash $UR/posts/tests/evald-source.sh"
says "a sourced file is named as sourced" "line 6, sources \"\$ROOT/tools/lib/act.sh\", a path the gate cannot work out"
# As a command typed: a variable the command never sets.
run_bash "python3 \"\$NOT_SET_2683/act.py\""
allowed "switched off: a command running a file through a variable it never sets is let through"
run_ur refuse "python3 \"\$NOT_SET_2683/act.py\""
refused "switched on: a command running a file through a variable it never sets is refused"
says "and says so of this command" "this command runs \"\$NOT_SET_2683/act.py\", a path the gate cannot work out"
# A program named by a variable alone is how a function runs the command it is handed, and a suite its
# stand in; refusing it newly refused 261 more of this repository's scripts (2026-11-12), so it is
# left as it was, as is the string an eval runs. A path holding a slash is a file run, and is refused.
printf '%s\n' '#!/bin/bash' 'run() { local cmd="$1"; $cmd 2>/dev/null; }' 'run "$NOT_SET_2683"' \
  '"$NOT_SET_2683" --version' 'A=1 "$NOT_SET_2683"' 'eval "$NOT_SET_2683"' > "$UR/posts/tests/bare.sh"
run_ur refuse "bash $UR/posts/tests/bare.sh"
allowed "switched on: a program named by a variable alone, or the string an eval runs, is left as before"
printf '%s\n' '#!/bin/bash' 'eval "$NOT_SET_2683/tools/lib/act.sh"' > "$UR/posts/tests/eval-path.sh"
run_ur refuse "bash $UR/posts/tests/eval-path.sh"
refused "switched on: an eval running a file by a path it cannot work out is refused"
# An assignment is not a program, however the shared reader splits it; a program past env's is found.
printf '%s\n' '#!/bin/bash' 'A+="$NOT_SET_2683/x.sh"' 'a[1]="$NOT_SET_2683/x.sh"' 'a+=("$NOT_SET_2683/x.sh")' \
  'b=("$NOT_SET_2683/x.sh" y)' 'case "$1" in /*) a+=("${1#/}") ;; esac' > "$UR/posts/tests/assigns.sh"
run_ur refuse "bash $UR/posts/tests/assigns.sh"
allowed "switched on: appends and array assignments built from a variable are not read as runs"
printf '%s\n' '#!/bin/bash' 'env "PATH=$NOT_SET_2683/bin:$PATH" "$NOT_SET_2683/tools/lib/act.sh"' > "$UR/posts/tests/env-path.sh"
run_bash "bash $UR/posts/tests/env-path.sh"
allowed "switched off: a file run past env's assignment by a path it cannot work out is let through"
run_ur refuse "bash $UR/posts/tests/env-path.sh"
says "switched on: the file run past env's quoted assignment is the one named" "runs \"\$NOT_SET_2683/tools/lib/act.sh\", a path the gate cannot work out"
# Any other value, or none, is off.
for value in "" 0 off yes 1; do
  run_ur "$value" "bash $UR/posts/tests/unset-python3.sh"
  allowed "only the value refuse switches it on (SLACK_GATE_UNWORKED_PATHS='$value')"
done
# What the switch leaves alone, with it on: a path it can work out, a file it can read, and code that
# names no file to run.
run_ur refuse "ROOT=$UR/quiet; python3 \"\$ROOT/tools/lib/act.py\""
allowed "switched on: a path built from a variable the command sets is worked out, not refused"
run_ur refuse "bash $UR/quiet/tests/hang-python3.sh"
refused "switched on: a wait on a condition it cannot read loses the path, so it is refused"
run_ur refuse "python3 $UR/posts/tools/lib/act.py"
says "switched on: a literal path to a file that posts is refused as the post it is" "REFUSED: this command posts to Slack"
run_ur refuse "python3 $UR/quiet/tools/lib/act.py"
allowed "switched on: a literal path to a file that does not post is allowed"
for cmd in "python3 -m json.tool \"\$NOT_SET_2683/x.json\"" "bash -c 'echo hi' _ \"\$NOT_SET_2683\"" \
           "python3 $UR/quiet/tools/lib/act.py \"\$NOT_SET_2683/data.json\"" "echo \"\$NOT_SET_2683/x.sh\"" \
           "bash < \"$UR/quiet/tools/lib/act.sh\"" "cat \"\$NOT_SET_2683/x.sh\" | wc -l"; do
  run_ur refuse "$cmd"
  allowed "switched on: a variable in a word that is not the file run is left alone: $cmd"
done

# ---- #2683: what the switch refused that a script sets plainly ----
# Switched on across every tracked script on 2026-11-12 it refused 185, 64 of them where the script
# sets the path plainly from its own folder. These are the shapes of those, each in the posting tree
# (where reading the file refuses it as the post it is) and the quiet one (where reading it lets it
# through), and each beside the one change that really makes the value uncertain, which stays refused.
# Taken from the scripts, not copied: every suite ends `printf 'SUITE-RESULT passed=...'`, read as
# printf binding SUITE (test-sleep-claim-notes-clock.sh, test-project-list-nudge-wiring.sh);
# lib/ar-review-diff.sh prints a quoted `make-settled.py` beside its `local py`; and a comment
# saying what a test reads.
ur_plain() { # ur_plain <name> <line>...: a script in both trees, its first lines UR_TOP
  local name="$1" tree; shift
  for tree in posts quiet; do
    printf '%s\n' '#!/bin/bash' "$UR_TOP" "$@" > "$UR/$tree/tests/$name.sh"
  done
}
ur_plain suite 'SUITE="$DIR/../tools/lib/act.sh"' 'run() {' '  bash "$SUITE"' '}' 'run' \
  "printf 'SUITE-RESULT passed=%d failed=%d\\n' 0 0"
ur_plain sealed 'sealed() {' '  local py="$ROOT/tools/lib/act.py" out' '  [ -f "$py" ] || return 1' \
  '  out="$(echo x | python3 -I "$py" 2>/dev/null)" || return 1' '}' 'sealed' "printf '%s\\n' 'sealed by make-settled.py'"
ur_plain comment 'HOOK="$ROOT/tools/lib/act.sh"' '# Each case read HOOK for its verdict.' 'check() {' '  bash "$HOOK"' '}' 'check'
# `declare -F f >/dev/null`, asking whether a sourced file defined a function, binds nothing
# (pr-review-push-gate.sh, test-push-scope.sh, test-bad-byte-locale.sh).
ur_plain declf 'HOOK="$ROOT/tools/lib/act.sh"' 'for f in check run; do' '  declare -F "$f" >/dev/null || echo "$f"' 'done' \
  'bash "$HOOK"'
# A builtin's name in a sentence (test-project-list-nudge-wiring.sh: "and does not declare itself
# unrunnable" beside "SUITE-NOT-RUN"), and a case pattern named like one (this suite's own ur_lose).
ur_plain prose 'SUITE="$DIR/../tools/lib/act.sh"' 'run() {' '  bash "$SUITE"' '}' 'run' \
  'echo "and does not declare itself unrunnable" "it printed SUITE-NOT-RUN"'
ur_plain casepat 'SUITE="$DIR/../tools/lib/act.sh"' 'lose() { case "$1" in' "  evald) printf '%s\\n' x ;;" '  unset) : ;;' 'esac; }' 'run() {' '  bash "$SUITE"' '}' 'run'
# A local kept past a sourced file that binds nothing (plan-council's post-discussion.sh).
for tree in posts quiet; do
  printf '%s\n' 'CATCH_ALL=Ungrouped' > "$UR/$tree/tools/lib/names.sh"
  printf '%s\n' 'ensure=/nowhere/else.sh' > "$UR/$tree/tools/lib/rebinds.sh"
done
ur_plain localsrc 'fields() {' '  local ensure="$ROOT/tools/lib/act.sh"' '  . "$ROOT/tools/lib/names.sh"' '  bash "$ensure"' '}' 'fields'
# The same shapes where the name really is bound again, so its value is not certain.
ur_plain suite-read 'SUITE="$DIR/../tools/lib/act.sh"' 'read -r SUITE < /dev/null' 'run() {' '  bash "$SUITE"' '}' 'run'
ur_plain suite-printfv 'SUITE="$DIR/../tools/lib/act.sh"' 'printf -v SUITE %s "$1"' 'run() {' '  bash "$SUITE"' '}' 'run'
ur_plain sealed-read 'sealed() {' '  local py="$ROOT/tools/lib/act.py"' '  read -r py < /dev/null' '  python3 "$py"' '}' 'sealed'
ur_plain localsrc-rebinds 'fields() {' '  local ensure="$ROOT/tools/lib/act.sh"' '  . "$ROOT/tools/lib/rebinds.sh"' '  bash "$ensure"' '}' 'fields'
ur_plain declf-assign 'HOOK="$ROOT/tools/lib/act.sh"' 'declare HOOK="$1"' 'bash "$HOOK"'
# export -n takes the export off and keeps the value, where declare -n makes a nameref (#2538:
# test-claude-sync.sh's `export -n SUITE_FILTERED ...` ended its walk at line 1198).
ur_plain exportn 'HOOK="$ROOT/tools/lib/act.sh"' 'export -n HOOK SUITE_FILTERED 2>/dev/null || true' 'bash "$HOOK"'
ur_plain declaren 'HOOK="$ROOT/tools/lib/act.sh"' 'declare -n HOOK=OTHER' 'bash "$HOOK"'
ur_plain read-ifs 'SUITE="$DIR/../tools/lib/act.sh"' 'IFS= read -r SUITE < /dev/null' 'run() {' '  bash "$SUITE"' '}' 'run'
ur_plain read-chained 'SUITE="$DIR/../tools/lib/act.sh"' 'run() {' '  bash "$SUITE"' '}' '[ -n "$1" ] && read -r SUITE < /dev/null' 'run'
ur_plain read-case 'SUITE="$DIR/../tools/lib/act.sh"' 'case "$1" in' '  x) read -r SUITE < /dev/null ;;' 'esac' 'run() {' '  bash "$SUITE"' '}' 'run'
for shape in suite sealed comment declf localsrc prose casepat exportn; do
  run_ur refuse "bash $UR/posts/tests/$shape.sh"
  says "switched on: a path the script sets plainly is read, and a file that posts refused as the post ($shape)" \
    "REFUSED: this command posts to Slack"
  run_ur refuse "bash $UR/quiet/tests/$shape.sh"
  allowed "switched on: the same path to a file that does not post is read and let through ($shape)"
  run_bash "bash $UR/posts/tests/$shape.sh"
  says "switched off: the file is read too, so one that posts is refused ($shape)" "REFUSED: this command posts to Slack"
done
# #2832: the first command of a function body on the opener's own line was never judged, so
# `run() { bash post.sh; }` then `run` went through where the same body on its own lines was refused.
for tree in posts quiet; do
  printf '%s\n' '#!/bin/bash' "run() { bash $UR/$tree/tools/lib/act.sh; }" 'run' > "$UR/$tree/tests/oneline.sh"
  printf '%s\n' '#!/bin/bash' "function run { python3 $UR/$tree/tools/lib/act.py; }" 'run' > "$UR/$tree/tests/oneline-kw.sh"
  printf '%s\n' '#!/bin/bash' "$UR_TOP" 'run() { bash "$ROOT/tools/lib/act.sh"; }' 'run' > "$UR/$tree/tests/oneline-var.sh"
  printf '%s\n' '#!/bin/bash' "run() { echo hi; bash $UR/$tree/tools/lib/act.sh; }" 'run' > "$UR/$tree/tests/oneline-second.sh"
done
for shape in oneline oneline-kw oneline-var oneline-second; do
  run_bash "bash $UR/posts/tests/$shape.sh"
  says "the first command of a one line function body is judged: one that runs a posting file is refused ($shape, #2832)" \
    "REFUSED: this command posts to Slack"
  run_bash "bash $UR/quiet/tests/$shape.sh"
  allowed "and one that runs a file that does not post is allowed ($shape, #2832)"
done
# A copy writes its target, never what it copies from. With the target a word the gate cannot work
# out, every word was taken for a possible target, so a suite copying the hook it tests into a temp
# folder (`cp "$CHECK" "$NOLIB/check-home-paths.sh"`) and then running "$CHECK" was refused as posting
# once #2678 read files run through a variable: 25 scripts, switch off (measured 2026-11-12, #2683). A word stays a possible
# target where it is last, where every word after it can expand to nothing, or where the word before it
# may be an option that takes it as a value (-t, or a word the gate cannot work out).
ur_plain cpsrc 'T="$(mktemp -d)"' 'cp "$ROOT/tools/lib/act.sh" "$T/act.sh"' 'bash "$ROOT/tools/lib/act.sh"'
ur_plain cpsrc-mv 'T="$(mktemp -d)"' 'mv -f "$ROOT/tools/lib/act.sh" "$T/x/"' 'bash "$ROOT/tools/lib/act.sh"'
run_bash "bash $UR/quiet/tests/cpsrc.sh"
allowed "a file copied from into a folder the gate cannot work out is still read as it is (cp, #2683)"
run_bash "bash $UR/quiet/tests/cpsrc-mv.sh"
allowed "a file moved from into a folder the gate cannot work out is still read as it is (mv, #2683)"
run_bash "bash $UR/posts/tests/cpsrc.sh"
says "and the same file that posts is refused as the post (#2683)" "REFUSED: this command posts to Slack"
ur_plain cpdst 'T="$(mktemp -d)"' 'cp "$T/x" "$ROOT/tools/lib/act.sh"' 'bash "$ROOT/tools/lib/act.sh"'
ur_plain cpdst-opt 'T="$(mktemp -d)"' 'cp $OPTS "$ROOT/tools/lib/act.sh" "$T/x"' 'bash "$ROOT/tools/lib/act.sh"'
ur_plain cpdst-gone 'T="$(mktemp -d)"' 'cp "$T/x" "$ROOT/tools/lib/act.sh" $MORE' 'bash "$ROOT/tools/lib/act.sh"'
ur_plain cpdst-t 'T="$(mktemp -d)"' 'cp -t "$ROOT/tools/lib/act.sh" "$T/x"' 'bash "$ROOT/tools/lib/act.sh"'
for shape in cpdst cpdst-opt cpdst-gone cpdst-t; do
  run_bash "bash $UR/quiet/tests/$shape.sh"
  says "a file that may be the target of a copy from a word the gate cannot work out is refused unread ($shape, #2683)" \
    "what wrote it could not be told"
done
# The second reading (#2678) of code fed in a heredoc, its argument written through a variable, finds
# the heredoc by the command as the script writes it, so the file after - is judged as the same
# command with a literal path is, and not against the whole script taken as the code's input.
# The heredoc's code runs the file it is handed, so the file is read as code (#2691: code that only
# reads its argument passes, below).
ur_plain heredoc-arg 'python3 - "$ROOT/tools/lib/act.py" <<'"'EOF'" 'import sys' 'exec(open(sys.argv[1]).read())' 'EOF'
run_bash "bash $UR/posts/tests/heredoc-arg.sh"
says "a heredoc's argument written through a variable is judged as the literal path is (#2683)" "act.py posts to Slack"
ur_plain heredoc-read 'python3 - "$ROOT/tools/lib/act.py" <<'"'EOF'" 'import sys' 'print(len(open(sys.argv[1]).read()))' 'EOF'
run_bash "bash $UR/posts/tests/heredoc-read.sh"
allowed "and code that only reads that argument passes, as with a literal path (#2691)"
for shape in suite-read suite-printfv sealed-read localsrc-rebinds declf-assign read-ifs read-chained read-case declaren; do
  run_ur refuse "bash $UR/quiet/tests/$shape.sh"
  says "switched on: a name the script binds again is not certain, so its file is refused unread ($shape)" \
    "a path the gate cannot work out"
done
# Measured again on 2026-11-12 with the switch on (#2683, second pass): more shapes where the path is
# set plainly and the gate lost it. A comment holding an apostrophe inside an array assignment
# (tools/check-mod-shared-parts.sh's PARTS) was read as opening a quote, so no compound after it
# paired and the walk stopped at the first one. A plain NAME=value inside an if branch or a function
# body (bug-bash/target-guard.sh's egress) was never given a value there at all, as the walk steps
# over a compound and only a `local` had one.
ur_plain arraynote 'PARTS=(' '  "a|b"' "  # the note's apostrophe" '  "c|d"' ')' 'for p in "${PARTS[@]}"; do' '  echo "$p"' 'done' \
  "echo \"and the mod's last word\"" 'SUITE="$ROOT/tools/lib/act.sh"' 'bash "$SUITE"'
ur_plain branch 'if [ -n "$1" ]; then' '  egress="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../tools/lib/act.sh"' \
  '  grep -q x /dev/null || echo none' '  bash "$egress"' 'fi'
ur_plain funcplain 'run() {' '  helper="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../tools/lib/act.sh"' \
  '  grep -q x /dev/null || echo none' '  bash "$helper"' '}' 'run'
# The same shapes where the value really is not certain, which stay refused unread: a use in another
# branch than the one that set it (else, elif), a name bound again, a file sourced that binds it, a
# use past the function that set it, and an eval of what the script was handed.
ur_plain branch-else 'if [ -n "$1" ]; then' '  egress="$ROOT/tools/lib/act.sh"' 'else' '  bash "$egress"' 'fi'
ur_plain elsebranch 'if [ -n "$1" ]; then' '  egress="$ROOT/tools/lib/act.sh"' '  echo set' 'elif [ -n "$2" ]; then' \
  '  bash "$egress"' 'fi'
ur_plain branch-read 'if [ -n "$1" ]; then' '  egress="$ROOT/tools/lib/act.sh"' '  read -r egress < /dev/null' \
  '  bash "$egress"' 'fi'
ur_plain funcplain-src 'run() {' '  ensure="$ROOT/tools/lib/act.sh"' '  . "$ROOT/tools/lib/rebinds.sh"' '  bash "$ensure"' '}' 'run'
ur_plain funcplain-after 'run() {' '  helper="$ROOT/tools/lib/act.sh"' '}' 'run' 'bash "$helper"'
ur_plain arraynote-eval 'PARTS=(' '  "a|b"' "  # the note's apostrophe" ')' 'for p in "${PARTS[@]}"; do' '  echo "$p"' 'done' \
  "echo \"and the mod's last word\"" 'SUITE="$ROOT/tools/lib/act.sh"' 'eval "$1"' 'bash "$SUITE"'
for shape in arraynote branch funcplain; do
  run_ur refuse "bash $UR/posts/tests/$shape.sh"
  says "switched on: a path set plainly is read, and a file that posts refused as the post ($shape, #2683)" \
    "REFUSED: this command posts to Slack"
  run_ur refuse "bash $UR/quiet/tests/$shape.sh"
  allowed "switched on: the same path to a file that does not post is let through ($shape, #2683)"
done
for shape in branch-else elsebranch branch-read funcplain-src funcplain-after arraynote-eval; do
  run_ur refuse "bash $UR/quiet/tests/$shape.sh"
  says "switched on: a value that is not certain stays refused unread ($shape, #2683)" "a path the gate cannot work out"
done

# ---- #2569: the patterns sh_binds builds are compiled once per name ----
# The merge helper's own script has a few thousand names, and sh_binds built three patterns per name
# on every call. re keeps only 512 compiled patterns, so a profile of the gate judging
# `bash lib/merge-when-ready.sh` showed 1,002,444 compilations and 41 s of processor time, past the
# 15 s the gate is given, and no session could start the helper (2026-11-09). Held by the count of
# compilations, never by the clock (L290).
cat > "$T/binds.py" <<'PY'
import importlib.util, re, sys
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
binds = gate.Judge.sh_binds
# What it answers is unchanged: (name, text, NAME= forms allowed, bound or not).
cases = [("x", "x=1", 0, True), ("x", "echo $x", 0, False), ("x", "read x", 0, True),
         ("x", "export x", 0, False), ("x", "export x=2", 0, True), ("x", "(( x++ ))", 0, True),
         ("x", "x=1 cmd", 1, False), ("x", "xy=1", 0, False), ("x", "local y x", 0, True),
         ("x", ': "${x:=d}"', 0, True), ("x", "y=1", 0, False), ("x", "x[2]=a", 0, True),
         ("x", "x+=a", 0, True), ("a.b", "aXb=1", 0, False)]
wrong = [c for c in cases if binds(c[0], c[1], c[2]) != c[3]]
if wrong:
    print("wrong answers: %r" % wrong); sys.exit()
comp = getattr(re, "_compiler", None) or __import__("sre_compile")
real, count = comp.compile, [0]
def counting(*a, **k):
    count[0] += 1
    return real(*a, **k)
names = ["name_%d" % i for i in range(700)]   # more than the 512 patterns re keeps
text = "\n".join("%s=1" % n for n in names)
if not all(binds(n, text) for n in names):
    print("a name set in the text was not read as bound"); sys.exit()
comp.compile = counting
try:
    again = all(binds(n, text) for n in names)
finally:
    comp.compile = real
print("ok" if again and count[0] == 0 else "a second pass over 700 names compiled %d patterns" % count[0])
PY
binds="$(python3 "$T/binds.py" "$DIR/slack_drafts_only_gate.py" 2>&1)"
check "sh_binds compiles each name's patterns once, however many names a script has (#2569)" "$binds"

echo "slack drafts only: the merge helper's own line is judged inside the gate's time (claude-config#2576)"

# On 2026-11-09 no merge through lib/merge-when-ready.sh could start on the work MacBook: the gate
# follows the helper into everything it sources, and that walk had grown past the gate's time. The
# cause of that day was #2569, but nothing held the walk of the real helper to a size, so the next
# file added to what it sources would be found at a merge. Held by the step clock, never the real
# one (L290). Measured on 2026-11-09: 7,899 steps, 11 files read 32 times, 3.9 seconds of processor
# time before the changes below and 2.4 after; before them, at a load average of 110, that was 7.5
# to 10.5 seconds on the wall against the 11 the gate has. So the ceiling sits at about one and a
# half times today's walk: a helper that grows past it fails here, to be made cheaper to judge or
# the ceiling raised on a new measurement. Measured again on 2026-11-10: 7,975 steps, 12 files read
# 35 times, the 76 more all from the helper (one more sourced file), none from the gate; and 8,132
# later that day, once the helper had grown again.
MWR="bash $DIR/lib/merge-when-ready.sh 123 --repo danwright32/claude-config --delete-branch"
MWR_STEPS=12000
run_budget "$MWR_STEPS" "$MWR"
allowed "the real merge helper, with everything it sources, is judged within $MWR_STEPS steps"
# The control: the budget is live for this line, and a walk that passes it is refused with the
# gate's own reason.
run_budget 2000 "$MWR"
refused "the merge helper's line under a budget its walk passes is refused"
says "that refusal says the gate ran out of time" "ran out of time"
says "and says how to merge without the helper" "gh pr merge"
says "and to leave the branch for the helper" "--delete-branch"
run_budget "$TICKS" "bash $T/big/count.sh $T/big/session"
refused "a call that is no merge still runs out of its budget"
lacks "a call that is no merge gets no merge advice" "gh pr merge"
# The advice belongs to running out of time only: a line the gate did judge, and refused for
# posting, says nothing of merging however it names the helper.
run_bash "curl -X POST https://slack.com/api/chat.postMessage -d channel=C1 -d text=hi; echo merge-when-ready.sh"
refused "a line that posts and names the merge helper is refused for the post"
says "and that refusal is for the post" "posts to Slack:"
lacks "and carries no merge advice" "gh pr merge"

# A function of the script that calls others was followed once per path to it, so a chain of
# functions each calling the next twice cost two to the power of its length: 16,383 walks for 14
# functions. Each function's own effect is now worked out once and a call takes in everything it
# reaches. Held by a count of what is read, never the clock, and by the answers being the same.
cat > "$T/calls.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
chain = "".join("f%d() {\n  f%d\n  f%d\n}\n" % (i, i + 1, i + 1) for i in range(1, 14))
text = ("KEEP=/keep\nLOSE=/lose\nCYC=/cyc\n" + chain + "f14() {\n  LOSE=changed\n}\n"
        "a() {\n  b\n}\nb() {\n  a\n  CYC=changed\n}\nf1\na\n: after\n")
count = [0]
real = gate.Judge.sh_indirect
def counting(self, t):
    count[0] += 1
    return real(self, t)
gate.Judge.sh_indirect = counting
judge = gate.Judge(gate.load_reader())
known = judge.sh_known(text, "/", None)
at = text.index(": after")
got = [judge.sh_at(known, n, at) for n in ("KEEP", "LOSE", "CYC")]
if got != ["/keep", None, None]:
    print("after the calls KEEP, LOSE and CYC read %r, not ['/keep', None, None]" % got); sys.exit()
# A function reached through another that binds a name through a variable ends the walk at the call.
# h evaluates its own argument, so since #2912 it is read at each call to it: g hands it text the gate
# cannot read, which ends the walk; handed nothing (g0), it evaluates nothing, and the walk goes on.
stop = "KEEP=/keep\ng() {\n  h \"$2\"\n}\ng0() {\n  h\n}\nh() {\n  eval \"$1\"\n}\n%s\n: after\n"
ends = [judge.sh_cwd_at(judge.sh_known(stop % call, "/", None), (stop % call).index(": after"))
        for call in ("g", ": g", "g0")]
if ends != [False, True, True]:
    print("the walk past a call reaching eval of what it cannot read, past none, and past one evaluating "
          "nothing read %r, not [False, True, True]" % ends); sys.exit()
print("ok" if count[0] < 1000 else "following 14 chained functions read %d commands for a name bound through a variable" % count[0])
PY
calls="$(python3 "$T/calls.py" "$DIR/slack_drafts_only_gate.py" 2>&1)"
check "a function is followed once, however many paths of calls reach it (#2576)" "$calls"

# One script's text was read into commands again by each part of the gate that wanted them (the
# line being judged, the walk of its variables, the names a sourced file binds), 40 times for the
# 11 files of the merge helper (counted on 2026-11-09), and a sourced file was asked which names it binds once per script
# that sources it. Both answers depend on the text alone, so each is worked out once in a run.
mkdir -p "$T/once"
printf '%s\n' 'ROOT=/somewhere' '. ./lib.sh' 'echo "$ROOT"' > "$T/once/a.sh"
printf '%s\n' 'HELPER=1' 'helper() {' '  echo "$HELPER"' '}' > "$T/once/lib.sh"
cat > "$T/once.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("gate", sys.argv[1])
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)
d = sys.argv[2]
# Counted beneath what the gate puts over the reader (remember_readings, claude-config#2784), so each
# count is a real reading, whoever asked for it.
import os
spec = importlib.util.spec_from_file_location("shell_words", os.path.join(os.path.dirname(sys.argv[1]), "lib", "shell-words.py"))
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
parses, real = {}, sw.commands
def counting(s, cwd="", heredocs=None, parts=None, spans=None, comments=None, unsure=None):
    if heredocs is None and spans is None:
        parses[(s, cwd)] = parses.get((s, cwd), 0) + 1
    return real(s, cwd, heredocs=heredocs, parts=parts, spans=spans, comments=comments, unsure=unsure)
sw.commands = counting
gate.remember_readings(sw)
judge = gate.Judge(sw)
asked, binds = [], gate.Judge.sh_binds
gate.Judge.sh_binds = staticmethod(lambda name, text, allowed=0: asked.append((name, text)) or binds(name, text, allowed))
if judge.line("bash a.sh", d, 0, "bash a.sh") is not None:
    print("a script that sources a helper posting nothing was refused"); sys.exit()
lib = open(d + "/lib.sh").read()
names = {"ROOT", "HELPER"}
first = judge.sh_bound_in(d + "/lib.sh", names, d, True, "./lib.sh", 1, set())
whole = [a for a in asked if a[1] == lib]
again = judge.sh_bound_in(d + "/lib.sh", names, d, True, "./lib.sh", 1, set())
if first != {"HELPER"} or again != first:
    print("lib.sh was read as binding %r, then %r, not {'HELPER'}" % (first, again)); sys.exit()
more = len([a for a in asked if a[1] == lib]) - len(whole)
twice = sorted(n for n in parses.values() if n > 1)
wrong = []
if twice:
    wrong.append("the gate read one text into commands %s times" % twice[-1])
if len(parses) < 2:
    wrong.append("the gate read %d texts into commands, and a.sh and lib.sh are two" % len(parses))
if more:
    wrong.append("asking lib.sh about the same names again scanned it %d more times" % more)
print("; ".join(wrong) or "ok")
PY
once="$(python3 -B "$T/once.py" "$DIR/slack_drafts_only_gate.py" "$T/once" 2>&1)"
check "a text is read into commands once, and a sourced file asked about a name once (#2576)" "$once"


echo
sdg_harness_result
