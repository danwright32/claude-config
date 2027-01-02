#!/usr/bin/env bash
# Tests for tools/command-rules-replay.py (claude-config#5333): it replays the Bash commands
# recorded in session transcripts through the rules of check-command-rules.sh and prints tallies,
# never a command's text, so a session on either Mac can post what the rules would have refused
# there. Every fixture line is invented.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/../payload/hooks/lib/test_locks_out.sh" || { echo "FAIL: lib/test_locks_out.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
TOOL="$DIR/command-rules-replay.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
absent(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected NOT to contain: $2"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "test-command-rules-replay: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

# The fixture: two projects' transcripts, written by one python3 so the times are relative to now.
P="$WORK/projects"
python3 - "$P" "$WORK/site" <<'PY'
import datetime, json, os, sys
root, site = sys.argv[1:3]
now = datetime.datetime.now(datetime.timezone.utc)
recent = (now - datetime.timedelta(hours=2)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
old = (now - datetime.timedelta(days=90)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
os.makedirs(os.path.join(site, "scripts"))


def call(tid, command, when, tool="Bash", **more):
    record = {"type": "assistant", "timestamp": when, "cwd": site, "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": tid, "name": tool, "input": {"command": command}}]}}
    record.update(more)
    return json.dumps(record)


files = {
    "-Users-someone-Apps-alpha/11111111-1111-4111-8111-111111111111.jsonl": [
        call("t1", "rg -rl zebrawood .", recent),
        call("t2", "ls -la", recent),
        call("t3", "gh auth status", recent),
        call("t4", "git stash pop", recent),
        call("t7", "rg -n zebrawood -r scripts", recent),
        call("t8", "rg -n zebrawood -r elsewhere", recent),
        call("t9", "gh auth switch", recent, tool="Read"),
        json.dumps({"type": "user", "timestamp": recent, "message": {"role": "user", "content": "run rg -rl for me"}}),
        # A record Claude Code writes that repeats an earlier call under the same id, with no time.
        json.dumps({"type": "api-request-blob", "message": {"content": [
            {"type": "tool_use", "id": "t1", "name": "Bash", "input": {"command": "rg -rl zebrawood ."}}]}}),
        '{"type": "assistant", "timestamp": "' + recent + '", "message": {"content": [{"type": "tool_use", "name": "Bash", "inp',
    ],
    "-Users-someone-Apps-alpha/11111111-1111-4111-8111-111111111111/subagents/agent-a1.jsonl": [
        call("t5", "open quarterly-zebrawood.html", recent, isSidechain=True),
        call("t1", "rg -rl zebrawood .", recent, isSidechain=True),
    ],
    "-Users-someone-Apps-beta/sess2.jsonl": [
        call("t6", "gh auth switch -u zebrawood", old),
    ],
}
for name, lines in files.items():
    path = os.path.join(root, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write("\n".join(lines) + "\n")
PY
[ -d "$P" ] || { echo "FAIL: the fixture transcripts could not be written"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

run(){ out="$(python3 "$TOOL" "$@" 2>&1)"; rc=$?; }

mkdir -p "$P/-proj-shut"
if locks_out "a folder of records that cannot be listed" "$P/-proj-shut"; then
  run --root "$P"
  check "#5949 a folder of records that cannot be listed is said with the result" "1 folder of records could not be read" "$out"
fi
chmod 755 "$P/-proj-shut"; rmdir "$P/-proj-shut"
run --root "$P"
exits "#5333 a replay of the last 30 days ends well" 0 "$rc" "$out"
check "#5949 how far back each kind of record reaches is stated with the result" "; the oldest record was last written " "$(grep 'agent records: ' <<< "$out")"
check "#5333 it counts each Bash call once by its id, and no other tool's" "Bash calls, once by id: 7" "$out"
check "#5333 it says how many transcripts it read" "transcripts read: 3" "$out"
check "#5333 it counts the line that is not JSON" "lines that were not JSON: 1" "$out"
check "#5333 it totals the refusals" "refused by a rule: 4" "$out"
check "#5333 rg -rl and rg -r naming a folder that is there are the rg rule's" "rg-replace: 2" "$out"
check "#5333 the stash pop is the stash rule's" "git-stash: 1" "$out"
check "#5333 the bare open, run by an agent, is the open rule's" "open-app-named: 1 (main session 0, agents 1" "$out"
check "#5333 a rule that refused nothing is listed with its zero" "gh-account: 0" "$out"
check "#5333 every refusal is confirmed against the hook itself" "the hook refused 4 of those 4" "$out"
absent "#5333 no command's text is printed" "zebrawood" "$out"
absent "#5333 nor a path from one" "quarterly" "$out"

run --root "$P" --days 400
exits "#5333 a longer window ends well" 0 "$rc" "$out"
check "#5333 a longer window reaches the older call" "Bash calls, once by id: 8" "$out"
check "#5333 and its account switch" "gh-account: 1" "$out"

run --root "$P" --examples 2
exits "#5333 with examples asked for it ends well" 0 "$rc" "$out"
check "#5333 examples show the commands, for reading on this Mac" "rg -rl zebrawood ." "$out"
check "#5333 and say they are not for posting" "do not post" "$out"

# A hook that lets everything through: the judge and the hook then disagree, which is the hook's
# first test passing a command unread, and the replay fails saying so.
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'exit 0' > "$WORK/open-hook.sh"
run --root "$P" --hook "$WORK/open-hook.sh"
exits "#5333 a hook that refuses fewer commands than the judge fails the replay" 1 "$rc" "$out"
check "#5333 and the replay says how many the hook refused" "the hook refused 0 of those 4" "$out"
check "#5333 and that the two disagree" "DISAGREE" "$out"

# The commands the judge passed are confirmed too, a sample of them: with every one sampled, the
# fixture's two (the account status and the replacement that names no folder) reach the hook.
check "#5333 it says how many passed commands it put to the hook" "the hook passed 0 of the 0 commands sampled" "$out"
run --root "$P" --sample 1
exits "#5333 a replay that samples every passed command ends well" 0 "$rc" "$out"
check "#5333 and the hook passes each command the judge passed" "the hook passed 2 of the 2 commands sampled from those the judge passed (one in 1," "$out"
# A hook that refuses everything agrees on every refusal, and is caught by the passes alone.
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'exit 2' > "$WORK/shut-hook.sh"
run --root "$P" --sample 1 --hook "$WORK/shut-hook.sh"
exits "#5333 a hook that refuses a command the judge passed fails the replay" 1 "$rc" "$out"
check "#5333 though it refused every command the judge refused" "the hook refused 4 of those 4" "$out"
check "#5333 and the replay says how many it passed" "the hook passed 0 of the 2 commands sampled" "$out"
check "#5333 and that the two disagree over them" "DISAGREE" "$out"
# A hook that breaks answers neither way, which is never read as agreement.
printf '%s\n' '#!/bin/bash' 'cat >/dev/null' 'exit 1' > "$WORK/broken-hook.sh"
run --root "$P" --hook "$WORK/broken-hook.sh"
exits "#5333 a hook that neither passes nor refuses fails the replay" 1 "$rc" "$out"
check "#5333 and the replay counts the commands it gave no answer on" "the hook neither passed nor refused 4 of the commands put to it" "$out"
run --root "$P" --sample 0
exits "#5333 a sample of one in none is a usage error" 2 "$rc" "$out"

# Commands the judge cannot read word by word are the hook's crude reading's to decide, so the
# replay counts them apart: here two, of which the crude reading refuses the one naming a stash pop.
U="$WORK/unsure/-Users-someone-Apps-delta"
mkdir -p "$U"
python3 - "$U/sess4.jsonl" <<'PY'
import datetime, json, sys
recent = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=2)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
commands = ['git commit -m "note `x # y` z" -m "git stash pop"', 'echo "stash `x # y`" && ls', "ls -la"]
with open(sys.argv[1], "w") as f:
    for n, command in enumerate(commands):
        f.write(json.dumps({"type": "assistant", "timestamp": recent, "cwd": "/", "message": {"role": "assistant", "content": [
            {"type": "tool_use", "id": "u%d" % n, "name": "Bash", "input": {"command": command}}]}}) + "\n")
PY
run --root "$WORK/unsure" --examples 2
exits "#5333 a replay holding commands the judge cannot read ends well" 0 "$rc" "$out"
check "#5333 it counts the commands the judge could not read" "could not be read word by word by the judge: 2" "$out"
check "#5333 and how many of them the hook's crude reading refuses" "the hook, by its crude reading, refused 1 of those (main session 1, agents 0)" "$out"
check "#5333 none of them is counted as a rule's refusal" "refused by a rule: 0" "$out"
check "#5333 examples show the one the crude reading refused" 'not read word by word, and refused by the hook'"'"'s crude reading [main session' "$out"
run --root "$WORK/unsure" --hook "$WORK/open-hook.sh"
exits "#5333 a hook that passes what the judge cannot read is not a disagreement the replay can call" 0 "$rc" "$out"
check "#5333 and the count of crude refusals says so" "refused 0 of those" "$out"

S="$WORK/starts/-Users-someone-Apps-epsilon"
mkdir -p "$S"
python3 - "$S/sess5.jsonl" <<'PY'
import datetime, json, sys
recent = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=2)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
starts = [
    "claude -p zebrawood",
    "/opt/homebrew/bin/claude -p zebrawood",
    "env FOO=1 claude -p zebrawood",
    "FOO=1 claude -p zebrawood",
    "nohup claude -p zebrawood &",
    "script -q /dev/null claude -p zebrawood",
    "tmux new-session -d -s t 'claude'",
    "bash -c 'claude -p zebrawood'",
    "cd /x && claude -p zebrawood",
    '"claude" -p zebrawood',
    "X=$(claude -p zebrawood)",
]
safe = ["CLAUDE_DETACHED_RUN=1 claude -p zebrawood", "claude --version"]
never_handed = ["ls ~/.claude/hooks", "claude-sync pull", "cat /x/claude-config/notes.txt", "ls .claude/worktrees"]
with open(sys.argv[1], "w") as f:
    for n, command in enumerate(starts + safe + never_handed):
        f.write(json.dumps({"type": "assistant", "timestamp": recent, "cwd": "/", "message": {"role": "assistant", "content": [
            {"type": "tool_use", "id": "s%d" % n, "name": "Bash", "input": {"command": command}}]}}) + "\n")
PY
out="$(env -u CLAUDE_DETACHED_RUN python3 "$TOOL" --root "$WORK/starts" --sample 1 2>&1)"; rc=$?
exits "#6159 a replay holding starts of a session ends well" 0 "$rc" "$out"
check "#6159 every spelling of a start the rule refuses reaches the judge" "hidden-session: 11 (main session 11, agents 0" "$out"
check "#6159 and the hook refuses each one too" "the hook refused 11 of those 11" "$out"
check "#6159 a path that only holds the word is never handed to the judge" "holding a word a rule is about: 13 " "$out"
check "#6159 the starts that say they are a test, or only tell, pass the hook" "the hook passed 2 of the 2 commands sampled" "$out"
out="$(CLAUDE_DETACHED_RUN=1 python3 "$TOOL" --root "$WORK/starts" --sample 1 2>&1)"; rc=$?
exits "#6159 a replay run from a session that carries the mark ends well" 0 "$rc" "$out"
check "#6159 and counts what a session without the mark would be refused" "hidden-session: 11 (main session 11, agents 0" "$out"
check "#6159 with the hook agreeing" "the hook refused 11 of those 11" "$out"

# Nothing to replay is not a clean result (L98).
mkdir -p "$WORK/empty"
run --root "$WORK/empty"
exits "#5333 a folder holding no transcript fails" 1 "$rc" "$out"
check "#5333 and says nothing was replayed" "no transcript" "$out"
run --root "$WORK/not-there"
exits "#5333 a folder that is not there fails" 1 "$rc" "$out"
check "#5949 and says there is none" "there is no records folder at the path given" "$out"
ln -s "$P" "$WORK/linked"
run --root "$WORK/linked"
exits "#5949 a folder that is a link fails" 1 "$rc" "$out"
check "#5949 and says it is a link" "the records folder at the path given is a link" "$out"
printf 'x\n' > "$WORK/a-file"
run --root "$WORK/a-file"
exits "#5949 a file in the folder's place fails" 1 "$rc" "$out"
check "#5949 and says it is not a folder" "the path given is not a folder" "$out"
for root in not-there linked a-file; do
  run --root "$WORK/$root"
  absent "#5949 the path is not printed ($root)" "$WORK" "$out"
done
mkdir -p "$WORK/talk/-Users-someone-Apps-gamma"
printf '%s\n' '{"type": "user", "timestamp": "2026-01-01T00:00:00.000Z", "message": {"role": "user", "content": "hello"}}' > "$WORK/talk/-Users-someone-Apps-gamma/sess3.jsonl"
run --root "$WORK/talk" --days 100000
exits "#5333 transcripts holding no Bash call fail" 1 "$rc" "$out"
check "#5333 and the replay says no Bash call was found" "no Bash call" "$out"
run --no-such-flag
exits "#5333 an unknown flag is a usage error" 2 "$rc" "$out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
