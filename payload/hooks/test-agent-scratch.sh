#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GATE="$DIR/agent-leftovers-gate.sh"
READER="$DIR/lib/agent-scratch.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/agent-scratch-suite.XXXXXXXX")" || WORK=""
case "${WORK%/}" in ''|/|"${HOME%/}") echo "test-agent-scratch: refusing to run: work folder came back as '$WORK'." >&2; exit 2 ;; esac
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

pass=0
fail=0
check() {
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
has() {
  if grep -Eq -- "$3" <<< "$2"; then check "$1" ok; else check "$1" "wanted /$3/ in: ${2:0:600}"; fi
}
lacks() {
  if grep -Eq -- "$3" <<< "$2"; then check "$1" "found /$3/ in: ${2:0:600}"; else check "$1" ok; fi
}
is() {
  if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "got '$2', wanted '$3'"; fi
}

for f in "$GATE" "$READER"; do
  [ -f "$f" ] && check "${f##*/} exists" ok || check "${f##*/} exists" "missing: the scratchpad check is not built"
done

TMPROOT="$WORK/tmp/claude-501"
PROJ="$TMPROOT/-Users-someone-project"
SESSION="sess-4056"
SP="$PROJ/$SESSION/scratchpad"
STATE="$WORK/state"
HOMEDIR="$WORK/home"; mkdir -p "$HOMEDIR"
SPOOL="$WORK/spool"
NOW="$(date +%s)"

printf '#!/bin/sh\nexit 0\n' > "$WORK/disk-ok"
printf '#!/bin/sh\necho "claude-sync: only 9.1 GB free on /fixture, under the 21.5 GB floor."\nexit 3\n' > "$WORK/disk-low"
printf '#!/bin/sh\necho "claude-sync: could not read free space on /fixture."\nexit 2\n' > "$WORK/disk-unread"
chmod +x "$WORK/disk-ok" "$WORK/disk-low" "$WORK/disk-unread"

mkfolder() {
  local d="$SP/$1" kb="$2" shape="${3:-plain}"
  mkdir -p "$d"
  if [ "$shape" = copy ]; then
    mkdir -p "$d/tree/payload/hooks"
    head -c $(( kb * 1024 / 2 )) /dev/zero > "$d/tree/payload/hooks/a.sh"
    head -c $(( kb * 1024 / 2 )) /dev/zero > "$d/head.tar"
  else
    head -c $(( kb * 1024 )) /dev/zero > "$d/out.txt"
  fi
}
transcript() {
  local agent="$1"; shift
  python3 -c '
import json, sys, time
out, sp, now = sys.argv[1], sys.argv[2], int(sys.argv[3])
iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t))
with open(out, "w") as f:
    f.write("not json\n")
    for i, name in enumerate(sys.argv[4:]):
        f.write(json.dumps({"type": "assistant", "timestamp": iso(now - 3600 + i), "message": {"content": [
            {"type": "tool_use", "id": "t%d" % i, "name": "Bash",
             "input": {"command": "git archive HEAD | tar -x -C %s/%s/tree" % (sp, name)}}]}}) + "\n")
' "$WORK/$agent.jsonl" "$SP" "$NOW" "$@"
}
brief() {
  python3 -c '
import json, sys, time
out, text, now = sys.argv[1], sys.argv[2], int(sys.argv[3])
old = open(out).read()
with open(out, "w") as f:
    f.write(json.dumps({"type": "user", "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now - 3700)),
                        "message": {"role": "user", "content": text}}) + "\n" + old)' "$WORK/$1.jsonl" "$2" "$NOW"
}
used() {
  python3 -c '
import json, sys, time
out, tool, given, result, ago, now, cwd = sys.argv[1:8]
n = sum(1 for _ in open(out))
key = {"Bash": "command", "SubagentHandback": "message"}.get(tool, "file_path")
at = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime((int(now) if int(ago) >= 0 else int(time.time())) - int(ago)))
r = {"type": "tool_result", "tool_use_id": "u%d" % n, "content": [{"type": "text", "text": result}]}
if result != "ok" and not result.startswith("{"):
    r["is_error"] = True
with open(out, "a") as f:
    f.write(json.dumps({"type": "assistant", "timestamp": at, "cwd": cwd, "message": {"content": [
        {"type": "tool_use", "id": "u%d" % n, "name": tool, "input": {key: given}}]}}) + "\n")
    f.write(json.dumps({"type": "user", "timestamp": at, "message": {"content": [r]}}) + "\n")' \
    "$WORK/$1.jsonl" "$2" "$3" "${4-ok}" "${5:-1800}" "$NOW" "${6:-/nowhere}"
}
ACCEPTED='{"success":true,"message":"Report delivered"}'
sent() {
  python3 -c '
import json, os, sys, time
out, how, text, ago, now = sys.argv[1:6]
at = (int(now) if int(ago) >= 0 else int(time.time())) - int(ago)
o = {"timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(at))}
if how == "queued":
    o.update(type="attachment", attachment={"type": "queued_command", "prompt": text})
else:
    o.update(type="user", message={"role": "user", "content": text})
with open(out, "a") as f:
    f.write(json.dumps(o) + "\n")
if at > int(now):
    os.utime(out, (at, at))' "$WORK/$1.jsonl" "$2" "$3" "${4:-1800}" "$NOW"
}
with_lock_held() {
  python3 -c '
import fcntl, os, signal, subprocess, sys
os.makedirs(os.path.dirname(sys.argv[1]), exist_ok=True)
lock = open(sys.argv[1], "a")
fcntl.flock(lock, fcntl.LOCK_EX)
p = subprocess.Popen(sys.argv[2:], start_new_session=True)
try:
    sys.exit(p.wait(timeout=15))
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    p.wait()
    sys.exit(124)' "$STATE/$1.json.lock" "${@:2}"
}
scratch() {
  local event="$1" agent="$2" report="${3-}" disk="${4:-$WORK/disk-ok}" payload out
  shift 4 2>/dev/null || shift $#
  payload="$(python3 -c '
import json, sys
event, agent, report, session, work = sys.argv[1:6]
p = {"session_id": session, "hook_event_name": event, "agent_id": agent, "cwd": work, "transcript_path": work + "/parent.jsonl"}
if sys.argv[6] != "omitted":
    p["agent_transcript_path"] = work + "/" + agent + ".jsonl" if sys.argv[6] == "given" else sys.argv[6]
if event == "PreToolUse":
    p["tool_name"] = "SubagentHandback"; p["tool_input"] = {"message": report}
print(json.dumps(p))' "$event" "$agent" "$report" "${SCRATCH_SESSION:-$SESSION}" "$WORK" "${OWN_PATH:-given}")"
  out="$(printf '%s' "$payload" | ${HELD:+with_lock_held "$HELD"} env HOME="$HOMEDIR" AGENT_SCRATCH_TMP="${SCRATCH_TMP-$TMPROOT}" AGENT_SCRATCH_STATE="$STATE" \
    AGENT_SCRATCH_LIMIT_KB="${LIMIT_KB:-100}" AGENT_SCRATCH_LIST_KB="${LIST_KB:-1000}" \
    AGENT_SCRATCH_FREE_SPACE_CHECK="$disk" "$@" python3 "$READER" gate 2>"$WORK/err")"; RC=$?
  IFS=$'\x1f' read -r -d '' ACT TEXT NOTE <<< "$out" || true
  NOTE="${NOTE%$'\n'}"
}
snapshot() { python3 -c '
import os, sys
for d, ds, fs in sorted(os.walk(sys.argv[1])):
    for n in sorted(ds + fs):
        p = os.path.join(d, n); s = os.lstat(p)
        print(p, s.st_size, s.st_ino, int(s.st_mtime))' "$SP"; }

echo "a small scratchpad on a healthy disk: nothing said"
mkfolder 4056-small 8
transcript a-small 4056-small
scratch PreToolUse a-small "Done."
is "the reader answers" "$RC" 0
is "a hand back from a small folder goes through in silence" "$ACT" none

echo "an agent's own folder over the limit (R3, R1)"
mkfolder 4056-big 200 copy
transcript a-big 4056-big
before="$(snapshot)"
scratch PreToolUse a-big "Done, all green."
is "the hand back is refused" "$ACT" refuse
has "the refusal names the folder by its full path" "$TEXT" "$SP/4056-big"
has "and says how much it holds" "$TEXT" '[0-9]+(\.[0-9])? KB'
has "and that most of it is a copy of the repository" "$TEXT" 'cop(y|ies) of the repository'
has "and names the tar file kind" "$TEXT" 'archive'
has "and says nothing was removed for it" "$TEXT" 'Nothing was removed'
lacks "it never names another agent's folder as this one's" "$TEXT" '4056-small'
is "measuring removed, moved and changed nothing (R1)" "$(snapshot)" "$before"

echo "a hand back that carries only the session's transcript path (R3)"
mkfolder 4056-parent 200 copy
transcript a-parent 4056-parent
mkdir -p "$WORK/parent/subagents"
mv "$WORK/a-parent.jsonl" "$WORK/parent/subagents/agent-a-parent.jsonl"
OWN_PATH=omitted scratch PreToolUse a-parent "Done."
is "the agent's own transcript is found beside it, and its folder is refused" "$ACT" refuse
has "by name" "$TEXT" "$SP/4056-parent"
mkfolder 4056-flow 200 copy
transcript a-flow 4056-flow
mkdir -p "$WORK/parent/subagents/workflows/run-1"
mv "$WORK/a-flow.jsonl" "$WORK/parent/subagents/workflows/run-1/agent-a-flow.jsonl"
OWN_PATH=omitted scratch PreToolUse a-flow "Done."
is "and so is that of an agent a workflow started, in the workflow's folder below it" "$ACT" refuse
has "by its name too" "$TEXT" "$SP/4056-flow"
rm -rf "$SP/4056-flow"

echo "a report that names the folder goes through"
scratch PreToolUse a-big "Done. I kept $SP/4056-big because the next round reads its frozen tree."
is "naming the folder lets the hand back through" "$ACT" none

echo "an agent that names nothing is let through on the third attempt (R4)"
mkfolder 4056-stuck 200 copy
transcript a-stuck 4056-stuck
scratch PreToolUse a-stuck "Done."; first="$ACT"
scratch PreToolUse a-stuck "Done."; second="$ACT"
scratch PreToolUse a-stuck "Done."
is "first attempt refused" "$first" refuse
is "second attempt refused" "$second" refuse
is "third attempt goes through" "$ACT" notice
has "and what it left is spooled for the orchestrating session" "$NOTE" "4056-stuck"
has "with its size" "$NOTE" '[0-9]+(\.[0-9])? KB'
is "measuring still removed nothing" "$( [ -f "$SP/4056-stuck/head.tar" ] && echo kept)" kept

echo "at a stop nothing is refused, and what was left is said once"
mkfolder 4056-ended 200 copy
transcript a-ended 4056-ended
scratch SubagentStop a-ended
is "a stop is never refused" "$ACT" notice
has "it says the folder the agent left" "$NOTE" "4056-ended"
scratch SubagentStop a-ended
is "a second stop of the same agent says nothing more" "$ACT" none

echo "a session whose temp folder cannot be found says so, never zero (R2)"
SCRATCH_SESSION=sess-nowhere scratch PreToolUse a-small "Done."
is "it is a notice" "$ACT" notice
has "that says the scratchpad could not be measured" "$TEXT" 'COULD NOT MEASURE'
lacks "and claims no size" "$TEXT" '(^| )0(\.0)? ?(B|KB|MB|GB)'
SCRATCH_SESSION=sess-nowhere scratch PreToolUse a-small "Done."
is "and says it once a session" "$ACT" none
SCRATCH_TMP="" SCRATCH_SESSION=sess-noroot scratch PreToolUse a-small "Done."
has "an empty temp root list is said the same way, not read as nothing there" "$TEXT" 'COULD NOT MEASURE'

echo "a scratchpad whose path does not hold the session's id is found by what Claude Code recorded"
SP_SAVE="$SP"; SP="$TMPROOT/s/428106032148/scratchpad"
mkdir -p "$SP"
says_scratchpad() {
  python3 -c '
import json, sys
print(json.dumps({"type": "attachment", "attachment": {"type": "environment", "snapshot": {"platform": "darwin", "scratchpadDirectory": sys.argv[1]}}}))' "$2" >> "$WORK/$1.jsonl"
}
mkfolder short-big 200 copy
transcript a-short short-big
says_scratchpad a-short "$SP"
SCRATCH_SESSION=sess-short scratch PreToolUse a-short "Done."
is "its agent's folder over the limit is refused" "$ACT" refuse
has "by its full path" "$TEXT" "$SP/short-big \\(you wrote to it\\) holds"
transcript a-outside short-big
says_scratchpad a-outside "$WORK/elsewhere/scratchpad"
mkdir -p "$WORK/elsewhere/scratchpad"
SCRATCH_SESSION=sess-outside scratch PreToolUse a-outside "Done."
has "a recorded path outside the temp folder is not walked, and that is said" "$TEXT" 'COULD NOT MEASURE'
transcript a-unmade
says_scratchpad a-unmade "$TMPROOT/s/428106032149/scratchpad"
SCRATCH_SESSION=sess-unmade scratch PreToolUse a-unmade "Done."
is "a recorded scratchpad nobody has made yet holds nothing, and is quiet" "$ACT" none
SP="$SP_SAVE"

echo "a session with no scratchpad at all holds nothing, and is quiet"
mkdir -p "$PROJ/sess-noscratch"
SCRATCH_SESSION=sess-noscratch scratch PreToolUse a-small "Done."
is "a session that never made a scratchpad passes in silence" "$ACT" none
echo "a scratchpad that could not be looked up is never read as an empty one (claude-config#6050)"
mkdir -p "$PROJ/sess-cut" "$PROJ/sess-gone" "$PROJ/sess-cut-full/scratchpad" "$TMPROOT/s/428106032150/scratchpad/short-cut"
head -c 204800 /dev/zero > "$TMPROOT/s/428106032150/scratchpad/short-cut/out.txt"
transcript a-cut
says_scratchpad a-cut "$TMPROOT/s/428106032150/scratchpad"
SCRATCH_SESSION=sess-cut scratch PreToolUse a-cut "Done." "$WORK/disk-ok" AGENT_SCRATCH_READ_SECONDS=0
is "with no time to read where the scratchpad is, the hand back goes through with a notice" "$ACT" notice
has "that says it could not be measured, and why" "$TEXT" 'COULD NOT MEASURE what agent a-cut left: its transcript could not be read to its end'
SCRATCH_SESSION=sess-cut scratch PreToolUse a-cut "Done." "$WORK/disk-ok" AGENT_SCRATCH_READ_SECONDS=0
is "once a session" "$ACT" none
SCRATCH_SESSION=sess-gone scratch PreToolUse a-never "Done."
has "a transcript that cannot be opened is said the same way" "$TEXT" 'COULD NOT MEASURE what agent a-never left: its transcript could not be read to its end'
SCRATCH_SESSION=sess-cut-full scratch SubagentStop a-cut "" "$WORK/disk-ok" AGENT_SCRATCH_READ_SECONDS=0
lacks "where the folder named for the session does hold a scratchpad, that one is measured" "$TEXT" 'COULD NOT MEASURE'

echo "a folder that cannot be read is said, and the size is a floor (R2)"
mkdir -p "$PROJ/sess-locked/scratchpad/4056-locked/inner"
head -c 4096 /dev/zero > "$PROJ/sess-locked/scratchpad/4056-locked/inner/f"
chmod 000 "$PROJ/sess-locked/scratchpad/4056-locked/inner"
if [ -r "$PROJ/sess-locked/scratchpad/4056-locked/inner" ]; then
  echo "SUITE-PART-UNMEASURED an unreadable folder, because this user can read a folder with no permissions"
else
  SCRATCH_SESSION=sess-locked scratch PreToolUse a-small "Done."
  is "an unreadable folder is a notice" "$ACT" notice
  has "that says what could not be read" "$TEXT" 'could not be read'
  has "and gives the size as a floor" "$TEXT" 'at least'
fi
chmod 755 "$PROJ/sess-locked/scratchpad/4056-locked/inner"

echo "a measurement that runs out of time says so (R2)"
scratch PreToolUse a-small "Done." "$WORK/disk-ok" AGENT_SCRATCH_SECONDS=0
is "a walk stopped by its bound is a notice" "$ACT" notice
has "that says measuring stopped" "$TEXT" 'stopped'
has "and that the size is a floor" "$TEXT" 'at least'

echo "past the set size the orchestrator is told which finished folders hold it (R5)"
S2=sess-list
mkdir -p "$PROJ/$S2/scratchpad"
SP_SAVE="$SP"; SP="$PROJ/$S2/scratchpad"
mkfolder 3772-round-4 600 copy
mkfolder 4168-review-2 500 copy
mkfolder 4122-fixes-5 300 copy
mkfolder 4199-current 40
transcript a-r4 3772-round-4
transcript a-rv 4168-review-2
transcript a-f5 4122-fixes-5
transcript a-cur 4199-current
T5="$(date +%s)"
LIST_KB=100000 SCRATCH_SESSION=$S2 scratch PreToolUse a-r4 "Done. Kept $SP/3772-round-4." "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 + 5))
is "a hand back naming its folder below the set size goes through" "$ACT" none
LIST_KB=100000 SCRATCH_SESSION=$S2 scratch PreToolUse a-rv "Done. Kept $SP/4168-review-2." "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 + 5))
LIST_KB=100000 SCRATCH_SESSION=$S2 scratch PreToolUse a-f5 "Done. Kept $SP/4122-fixes-5." "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 - 100))
LIST_KB=100000 SCRATCH_SESSION=$S2 scratch SubagentStop a-r4 "" "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 + 5))
LIST_KB=100000 SCRATCH_SESSION=$S2 scratch SubagentStop a-rv "" "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 + 5))
LIST_KB=100000 SCRATCH_SESSION=$S2 scratch SubagentStop a-f5 "" "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 - 100))
SCRATCH_SESSION=$S2 scratch PreToolUse a-cur "Done." "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 + 10)) TZ=Asia/Tokyo
is "a hand back while the scratchpad is past the set size is refused until the report carries the line" "$ACT" refuse
has "the refusal gives the line to put in the report" "$TEXT" 'Scratchpad: [0-9.]+ (KB|MB|GB) in 4 folders'
has "it lists a finished folder with its size" "$TEXT" '3772-round-4 [0-9.]+ (KB|MB)'
has "and the other finished folder" "$TEXT" '4168-review-2 [0-9.]+ (KB|MB)'
round4_et="$(TZ=America/New_York python3 -c '
import os, sys, time
newest = max(os.lstat(os.path.join(d, n)).st_ctime for d, ds, fs in os.walk(sys.argv[1]) for n in ds + fs)
print(time.strftime("%b %-d, %-I:%M %p ET", time.localtime(newest)))' "$SP/3772-round-4")"
has "with the day and time it was last written in ET, whatever this Mac's own time zone" "$TEXT" "3772-round-4 [0-9.]+ (KB|MB) \(last written $round4_et\)"
line="$(grep -E '^Scratchpad:' <<< "$TEXT")"
lacks "a folder changed after its agent stopped is never listed as finished" "$line" '4122-fixes-5 [0-9]'
lacks "nor the folder of the agent handing back" "$line" '4199-current [0-9]'
has "it says how much is in folders not known to be finished" "$line" 'not known to be finished'
SCRATCH_SESSION=$S2 scratch PreToolUse a-cur "Done."$'\n'"$line" "$WORK/disk-ok" AGENT_SCRATCH_NOW=$((T5 + 10))
is "a report carrying the line goes through" "$ACT" none
SP="$SP_SAVE"

echo "a low disk puts the line in the report whatever the scratchpad's size (R6)"
scratch PreToolUse a-small "Done." "$WORK/disk-low"
is "a hand back on a low disk is refused until the report carries the line" "$ACT" refuse
has "the line carries the disk answer" "$TEXT" 'Disk: claude-sync: only 9.1 GB free on /fixture'
scratch PreToolUse a-small "Done."$'\n'"Scratchpad: 8 KB. Disk: low." "$WORK/disk-low"
is "and goes through once it does" "$ACT" none
scratch PreToolUse a-small "Done." "$WORK/disk-unread"
is "a disk the check could not read refuses nothing by itself" "$ACT" notice
has "and that it gave no measurement is said" "$TEXT" 'free space check gave no measurement.*exit 2.*could not read free space'
printf '#!/bin/sh\nexit 1\n' > "$WORK/disk-crash"
printf '#!/bin/sh\nexec sleep 5\n' > "$WORK/disk-slow"
printf '#!/bin/sh\necho "swap"\nexit 5\n' > "$WORK/disk-swap"
chmod +x "$WORK/disk-crash" "$WORK/disk-slow" "$WORK/disk-swap"
scratch PreToolUse a-small "Done." "$WORK/disk-crash"
has "so is a check that crashed" "$TEXT" 'free space check gave no measurement.*exit 1'
scratch PreToolUse a-small "Done." "$WORK/disk-slow" AGENT_SCRATCH_DISK_SECONDS=0.2
has "and one that never answered" "$TEXT" 'free space check gave no measurement.*TimeoutExpired'
scratch PreToolUse a-small "Done." "$WORK/disk-swap"
is "swap nearly full on a disk with room asks for nothing, and is a measurement" "$ACT" none
printf '#!/bin/sh\necho "claude-sync: only 9.1 GB free on /fixture, under the 21.5 GB floor."\nsleep "${FREE_SPACE_TOP_SECONDS:-20}"\nsleep "${FREE_SPACE_PS_SECONDS:-20}"\nexit 3\n' > "$WORK/disk-busy"
printf '#!/bin/sh\necho "vm.swapusage: total = 95232.00M  used = 94658.81M  free = 573.19M  (encrypted)"\n' > "$WORK/swap-big"
printf '#!/bin/sh\n: > "%s"\n' "$WORK/top-ran" > "$WORK/top-mark"
printf '#!/bin/sh\n: > "%s"\n' "$WORK/ps-ran" > "$WORK/ps-mark"
chmod +x "$WORK/disk-busy" "$WORK/swap-big" "$WORK/top-mark" "$WORK/ps-mark"
transcript a-busy 4056-small
scratch PreToolUse a-busy "Done." "$WORK/disk-busy" AGENT_SCRATCH_DISK_SECONDS=10
is "a check that gives its verdict and then stays busy with its side notes still counts" "$ACT" refuse
has "and its verdict is in the line" "$TEXT" 'Disk: claude-sync: only 9.1 GB free on /fixture'
transcript a-full 4056-small
scratch PreToolUse a-full "Done." "$DIR/check-free-space.sh" AGENT_SCRATCH_DISK_SECONDS=20 FREE_SPACE_BYTES=7516192768 \
  FREE_SPACE_DISK_BYTES=994662584320 FREE_SPACE_PATH=/fixture FREE_SPACE_STATE_DIR="$WORK/free-space" \
  FREE_SPACE_SYMBOL_CACHE="$WORK/no-symbol-cache" FREE_SPACE_SWAP_CMD="$WORK/swap-big" FREE_SPACE_TOP_CMD="$WORK/top-mark" FREE_SPACE_PS_CMD="$WORK/ps-mark"
has "the real check's verdict on a low disk with swap over its share is in the line" "$TEXT" 'Disk: claude-sync: only 7\.[0-9] GB free on /fixture'
is "and it is run without the two readings only its side notes use" "$(ls "$WORK" | grep -E '^(top|ps)-ran$')" ""

echo "the line is a line that begins Scratchpad:, never the word somewhere in the report"
transcript a-prose 4056-small
scratch PreToolUse a-prose "Done. I cleaned the scratchpad: removed the tar files." "$WORK/disk-low"
is "a sentence that mentions the scratchpad is not the line" "$ACT" refuse
scratch PreToolUse a-prose "Done. Scratchpad: 8 KB. Disk: low." "$WORK/disk-low"
is "nor is the word in the middle of a line" "$ACT" refuse
transcript a-indent 4056-small
scratch PreToolUse a-indent "Done."$'\n'"  Scratchpad: 8 KB. Disk: low." "$WORK/disk-low"
is "an indented line that begins with it is the line" "$ACT" none

echo "the session's record is locked only while it is read and written"
cat > "$WORK/disk-probe" <<PROBE
#!/bin/sh
python3 -c 'import fcntl, sys
f = open(sys.argv[1], "a")
try:
    fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB); print("free")
except OSError:
    print("held")' "$STATE/$SESSION.json.lock" > "$WORK/lock-probe"
exit 0
PROBE
chmod +x "$WORK/disk-probe"
scratch PreToolUse a-small "Done." "$WORK/disk-probe"
is "the lock is free while the free space check runs" "$(cat "$WORK/lock-probe" 2>/dev/null)" free

echo "a record another hand back holds past the deadline is said, never waited on and never read as nothing"
mkfolder 4056-held 200 copy
transcript a-held 4056-held
HELD=$SESSION scratch PreToolUse a-held "Done." "$WORK/disk-ok" AGENT_SCRATCH_LOCK_SECONDS=0
is "the reader answers while the record is held" "$RC" 0
is "with a notice, since it could not count a refusal" "$ACT" notice
has "that says in its own words what it could not tell" "$TEXT" 'COULD NOT TELL'
has "and names the deadline it waited" "$TEXT" 'longer than the 0s'
has "and still says what it measured" "$TEXT" "$SP/4056-held"
has "which is spooled for the orchestrating session" "$NOTE" '4056-held'
HELD=$SESSION scratch PreToolUse a-small "Done." "$WORK/disk-ok" AGENT_SCRATCH_LOCK_SECONDS=0.05
is "a hand back with nothing to refuse is told too, never passed in silence" "$ACT" notice
has "after waiting out its deadline" "$TEXT" 'COULD NOT TELL.*longer than the 0\.05s'
mkdir -p "$PROJ/sess-nosave/scratchpad" "$WORK/state-shut"
: > "$WORK/state-shut/sess-nosave.json.lock"
chmod 555 "$WORK/state-shut"
if [ -w "$WORK/state-shut" ]; then
  echo "SUITE-PART-UNMEASURED a record that cannot be written, because this user can write in a folder with no write permission"
else
  SCRATCH_SESSION=sess-nosave scratch PreToolUse a-small "Done." "$WORK/disk-ok" AGENT_SCRATCH_STATE="$WORK/state-shut"
  has "a record that cannot be written is said" "$TEXT" 'could not write its record'
  is "and leaves no half written copy of it behind" "$(ls -A "$WORK/state-shut")" "sess-nosave.json.lock"
fi
chmod 755 "$WORK/state-shut"

echo "a record that is there and cannot be read is kept as it is, never read as an empty one"
mkdir -p "$PROJ/sess-torn/scratchpad"
SP_SAVE="$SP"; SP="$PROJ/sess-torn/scratchpad"
mkfolder torn-big 200 copy
transcript a-torn torn-big
SP="$SP_SAVE"
for torn in '{"done": {"4000-x"' '{"done": [1], "refusals": 3}' '["a"]'; do
  printf '%s' "$torn" > "$STATE/sess-torn.json"
  SCRATCH_SESSION=sess-torn scratch PreToolUse a-torn "Done."
  is "a hand back over an unreadable record is told so ($torn)" "$ACT" notice
  has "naming the record" "$TEXT" "COULD NOT TELL.*$STATE/sess-torn.json.*could not be read"
  is "and the record is left as it was" "$(cat "$STATE/sess-torn.json")" "$torn"
done
printf '{"done": {"f\377": 1}, "stops": {}, "refusals": {}, "said": []}' > "$STATE/sess-torn.json"
cp "$STATE/sess-torn.json" "$WORK/bad-byte.json"
SCRATCH_SESSION=sess-torn scratch PreToolUse a-torn "Done."
is "a record with a byte that is not UTF-8 is told of too" "$ACT" notice
is "and is left as it was, byte for byte" "$(cmp "$STATE/sess-torn.json" "$WORK/bad-byte.json" 2>&1 && echo same)" same
scratch PreToolUse a-held "Done."; first="$ACT"
scratch PreToolUse a-held "Done."; second="$ACT"
scratch PreToolUse a-held "Done."
is "once the record is free the same hand back is refused" "$first" refuse
is "and refused a second time, so the attempt nothing could count took neither of its two" "$second" refuse
is "and let through on the one after, as any agent's is" "$ACT" notice

echo "two events about one folder: the second reads what the first recorded"
S3=sess-pairs
mkdir -p "$PROJ/$S3/scratchpad"
SP_SAVE="$SP"; SP="$PROJ/$S3/scratchpad"
pair() { LIST_KB="${PAIR_LIST_KB:-100000}" SCRATCH_SESSION=$S3 scratch "$@"; }
REPORT_CLAIM='report (does|did) not name'

echo "  a hand back that names its folder, then the stop"
mkfolder p-named 200 copy
transcript a-named p-named
pair PreToolUse a-named "Done. Kept $SP/p-named for the next round."
is "a hand back that names its folder goes through" "$ACT" none
used a-named SubagentHandback "Done. Kept $SP/p-named for the next round." "$ACCEPTED"
pair SubagentStop a-named
is "the stop after it says nothing, since the report told the orchestrating session" "$ACT" none

echo "  a hand back this check let through and another hook then refused, then the stop"
mkfolder p-blocked 200 copy
transcript a-blocked p-blocked
pair PreToolUse a-blocked "Done. Kept $SP/p-blocked."
is "a hand back that names its folder is let through by this check" "$ACT" none
used a-blocked SubagentHandback "Done. Kept $SP/p-blocked." "PreToolUse:SubagentHandback hook error: refused"
pair SubagentStop a-blocked
is "the stop says the folder, since that report never reached the orchestrating session" "$ACT" notice
has "by name" "$TEXT" "stopped leaving $SP/p-blocked "
transcript a-other3 p-blocked
used a-other3 SubagentHandback "Done." "$ACCEPTED"
pair SubagentStop a-other3
is "nor does an accepted report that names no folder answer for one" "$ACT" notice

echo "  the shared reading of accepted hand backs (lib/handbacks.py)"
transcript a-hands
used a-hands SubagentHandback "refused one" "PreToolUse:SubagentHandback hook error: refused"
used a-hands SubagentHandback "accepted one" "$ACCEPTED"
used a-hands SubagentHandback "answered with no success" '{"success":false}'
printf '%s\n' '{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "late", "name": "SubagentHandback", "input": {"message": "no answer yet"}}]}}' >> "$WORK/a-hands.jsonl"
is "only a hand back answered with success is accepted, one with no answer is waited on, and no transcript is told from none accepted" \
  "$(python3 -B -c '
import sys, time
sys.path.insert(0, sys.argv[1])
import handbacks
got = handbacks.read(sys.argv[2], time.monotonic() + 60)
print(got.reports, got.unanswered, handbacks.read(sys.argv[2] + ".gone", time.monotonic() + 60))' "$DIR/lib" "$WORK/a-hands.jsonl" 2>&1)" "['accepted one'] True None"

echo "  a stop that comes before the hand back's answer is written"
mkfolder p-late 200 copy
transcript a-late p-late
used a-late SubagentHandback "Done. Kept $SP/p-late." "$ACCEPTED"
cat > "$WORK/late.py" <<'PY'
import importlib.util, json, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("s", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
path, session, arrives = sys.argv[2], sys.argv[3], float(sys.argv[4])
lines = open(path).read().splitlines(True)
open(path, "w").writelines(lines[:-1])
waits, began = [], m.time.monotonic()
def sleep(seconds):
    before = sum(waits)
    waits.append(seconds)
    if before < arrives <= sum(waits):
        open(path, "a").write(lines[-1])
m.time.sleep = sleep
m.time.monotonic = lambda: began + sum(waits)
got = m.gate({"hook_event_name": "SubagentStop", "session_id": session, "agent_id": sys.argv[5], "agent_transcript_path": path})
print(got[0], "waited" if waits else "did not wait")
PY
late() {
  env HOME="$HOMEDIR" AGENT_SCRATCH_TMP="$TMPROOT" AGENT_SCRATCH_STATE="$STATE" AGENT_SCRATCH_LIMIT_KB=100 AGENT_SCRATCH_LIST_KB=100000 \
    AGENT_SCRATCH_READ_SECONDS="$3" python3 "$WORK/late.py" "$READER" "$WORK/$1.jsonl" "$S3" "$2" "$1" 2>&1
}
is "the stop waits for the answer, and finds the report was accepted" "$(late a-late 0.2 20)" 'none waited'
transcript a-late-2 p-late
used a-late-2 SubagentHandback "Done. Kept $SP/p-late." "$ACCEPTED"
is "and an answer written 2.4 seconds into its bound of 3 is still found" "$(late a-late-2 2.4 3)" 'none waited'
transcript a-never p-late
used a-never SubagentHandback "Done. Kept $SP/p-late." "$ACCEPTED"
is "and where no answer comes within its bound it says the folder" "$(late a-never inf 0.5)" 'notice waited'

echo "  a hand back let through without naming it, then the stop"
mkfolder p-unnamed 200 copy
transcript a-unnamed p-unnamed
pair PreToolUse a-unnamed "Done."
pair PreToolUse a-unnamed "Done."
pair PreToolUse a-unnamed "Done."
is "the third attempt goes through with a notice" "$ACT" notice
has "which says the report does not name the folder, as a hand back reads its report" "$TEXT" "handed back leaving $SP/p-unnamed .*its report does not name it"
pair SubagentStop a-unnamed
is "the stop after it does not say the same folder a second time" "$ACT" none

echo "  a refused hand back, then a stop with no retry"
mkfolder p-refused 200 copy
transcript a-refused p-refused
pair PreToolUse a-refused "Done."
is "the hand back is refused" "$ACT" refuse
pair SubagentStop a-refused
is "the stop says the folder, since no report reached the orchestrating session" "$ACT" notice
has "and that a hand back was refused over it, which the record holds" "$TEXT" 'refused over'
lacks "and nothing about what a report named, which a stop cannot read" "$TEXT" "$REPORT_CLAIM"
has "and it is spooled for the orchestrating session" "$NOTE" 'p-refused'

echo "  a stop with no hand back, then a later hand back of the same agent"
mkfolder p-alone 200 copy
transcript a-alone p-alone
pair SubagentStop a-alone
is "a stop with no hand back says the folder" "$ACT" notice
has "as what its transcript shows: no accepted hand back that named it" "$TEXT" 'transcript shows no accepted hand back'
lacks "never as what a report named" "$TEXT" "$REPORT_CLAIM"
pair PreToolUse a-alone "Done."; first="$ACT"
pair PreToolUse a-alone "Done."; second="$ACT"
pair PreToolUse a-alone "Done."
is "a later hand back that does not name it is refused, since the refusal is the agent's to answer" "$first" refuse
is "and refused a second time" "$second" refuse
is "and the third goes through without saying a folder the stop already said" "$ACT" none
mkfolder p-later 200 copy
transcript a-later p-later
pair SubagentStop a-later
pair PreToolUse a-later "Done. Kept $SP/p-later, the review reads it."
is "a later hand back that names the folder goes through" "$ACT" none
used a-later SubagentHandback "Done. Kept $SP/p-later, the review reads it." "$ACCEPTED"
pair SubagentStop a-later
is "and the stop after that stays quiet" "$ACT" none

echo "  a hand back that named it, then a later hand back that does not"
pair PreToolUse a-named "Done."
is "each hand back is judged by its own report" "$ACT" refuse
pair SubagentStop a-named
is "and a stop after it stays quiet, an earlier report having named the folder" "$ACT" none

echo "  two agents at once"
mkfolder p-held 200 copy
transcript a-heldname p-held
HELD=$S3 pair PreToolUse a-heldname "Done. Kept $SP/p-held." "$WORK/disk-ok" AGENT_SCRATCH_LOCK_SECONDS=0
is "a hand back that could not record what its report named is told so" "$ACT" notice
has "in the words of what it could not tell" "$TEXT" 'COULD NOT TELL'
lacks "and is not said to have left a folder its report named" "$TEXT" 'handed back leaving'
used a-heldname SubagentHandback "Done. Kept $SP/p-held." "$ACCEPTED"
pair SubagentStop a-heldname
is "its stop is quiet all the same, since the transcript shows the accepted report that named it" "$ACT" none
mkfolder p-shared 200 copy
transcript a-one p-shared
transcript a-two p-shared
pair PreToolUse a-one "Done. Kept $SP/p-shared."
pair PreToolUse a-two "Done."
is "one agent's report naming a shared folder does not answer for another agent's hand back" "$ACT" refuse
pair SubagentStop a-two
is "nor for the other agent's stop" "$ACT" notice

echo "  a refused hand back, then its retry"
mkfolder p-retry 200 copy
transcript a-retry p-retry
transcript a-other
pair PreToolUse a-retry "Done."
is "the first attempt is refused" "$ACT" refuse
PAIR_LIST_KB=100 pair PreToolUse a-other "Done."
line="$(grep -E '^Scratchpad:' <<< "$TEXT")"
has "a folder whose agent stopped is offered as finished" "$line" 'p-named [0-9.]+ (KB|MB)'
lacks "a folder whose hand back was refused is not, since its agent is still at work" "$line" 'p-retry [0-9]'
pair PreToolUse a-retry "Done. Kept $SP/p-retry."
is "the retry that names the folder goes through" "$ACT" none
transcript a-other2
PAIR_LIST_KB=100 pair PreToolUse a-other2 "Done."
lacks "a hand back this check let through is not yet a finished agent, since a later hook on the same event can refuse it" \
  "$(grep -E '^Scratchpad:' <<< "$TEXT")" 'p-retry [0-9]'
pair SubagentStop a-retry
PAIR_LIST_KB=100 pair PreToolUse a-other2 "Done."
has "and only once its agent stopped is its folder offered as finished" "$(grep -E '^Scratchpad:' <<< "$TEXT")" 'p-retry [0-9.]+ (KB|MB)'

echo "  a stop asks for no line, so it takes no disk reading"
printf '#!/bin/sh\n: > "%s"\nexit 0\n' "$WORK/disk-ran" > "$WORK/disk-mark"
chmod +x "$WORK/disk-mark"
PAIR_LIST_KB=100 pair SubagentStop a-other "" "$WORK/disk-mark"
is "a stop past the set size does not run the free space check" "$([ -e "$WORK/disk-ran" ] && echo ran || echo not-run)" not-run
PAIR_LIST_KB=100 pair PreToolUse a-other "Done." "$WORK/disk-mark"
is "a hand back does" "$([ -e "$WORK/disk-ran" ] && echo ran || echo not-run)" ran
echo "whose folder it is: evidence of a write, or the one folder the brief names (R3)"
S4=sess-whose
mkdir -p "$PROJ/$S4/scratchpad"
SP="$PROJ/$S4/scratchpad"
whose() { LIST_KB=100000 SCRATCH_SESSION=$S4 scratch "$@"; }
mkfolder w-theirs 200 copy
n=0
reads() {
  n=$((n + 1)); transcript "a-look$n"
  used "a-look$n" "$2" "$3" "${4-ok}"
  whose PreToolUse "a-look$n" "Done."
  is "$1 does not make another agent's folder this one's" "$ACT" none
}
writes() {
  n=$((n + 1)); transcript "a-made$n"
  used "a-made$n" "$2" "$3"
  whose PreToolUse "a-made$n" "Done."
  is "$1 makes the folder the agent's own" "$ACT" refuse
}
reads "a Read" Read "$SP/w-theirs/out.txt"
reads "an ls" Bash "ls -la $SP/w-theirs"
reads "a grep whose output goes elsewhere" Bash "grep -rn x $SP/w-theirs/tree 2>&1 | head -3 > /nowhere/out"
reads "a copy out of it" Bash "cp $SP/w-theirs/head.tar /nowhere/else/"
reads "listing its tar file" Bash "tar -tf $SP/w-theirs/head.tar"
reads "unpacking its tar file elsewhere" Bash "tar -xf $SP/w-theirs/head.tar -C /nowhere/else"
reads "removing a file in it" Bash "rm -f $SP/w-theirs/old.txt"
reads "a cd into it to read" Bash "cd $SP/w-theirs && git log --oneline"
reads "a mention in a message printed" Bash "echo 'see $SP/w-theirs'"
reads "a command a hook refused, which never ran," Bash "echo x > $SP/w-theirs/a" "PreToolUse:Bash hook error: refused"
reads "a write that failed" Write "$SP/w-theirs/a.txt" "File has not been read yet"
reads "a write to a folder whose name begins with its name" Write "$SP/w-theirs-too/a.txt"
reads "a log written to a path only the shell can finish, after a cd into it" Bash "cd $SP/w-theirs && git log > \"\$TMPDIR/log.txt\""
reads "a tar pipe out of it" Bash "(cd $SP/w-theirs && tar cf - .) | (cd /nowhere/else && tar xf -)"
writes "a Write" Write "$SP/w-theirs/a.txt"
writes "an Edit" Edit "$SP/w-theirs/a.txt"
writes "a redirection" Bash "bash /r/test.sh > $SP/w-theirs/tests.txt 2>&1"
writes "a mkdir" Bash "mkdir -p $SP/w-theirs/tree"
writes "a copy into it" Bash "cp -R /r/. $SP/w-theirs/"
writes "an archive unpacked into it" Bash "git -C /r archive HEAD | tar -x -C $SP/w-theirs/tree"
writes "a cd into it and an unpack there" Bash "(cd /r && git archive HEAD) | (cd $SP/w-theirs && tar xf -)"
writes "an archive written into it" Bash "git -C /r archive -o $SP/w-theirs/head.tar HEAD"
writes "a tar file made in it" Bash "tar -czf $SP/w-theirs/a.tgz /r"
writes "a clone" Bash "git clone --depth 1 /r $SP/w-theirs/r"
writes "a worktree" Bash "git -C /r worktree add --detach $SP/w-theirs/w HEAD"
writes "an rsync" Bash "rsync -a /r/ $SP/w-theirs/r/"
writes "a write through a name the call sets" Bash "N=$SP/w-theirs; mkdir -p \"\$N/a\""
has "the refusal says what makes it this agent's" "$TEXT" "$SP/w-theirs \(you wrote to it\) holds"

echo "a folder is an agent's only from a word that names a place outright"
cat > "$WORK/shapes.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("s", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
sp = sys.argv[2]
read, places = m.command_reader(), m.spellings(sp)
for line in sys.stdin.read().splitlines():
    want, command = line.split("|", 1)
    names = {m.folder_of(p, places) for p in read(command.replace("@", sp + "/theirs").replace("%", sp), "/nowhere")} - {None}
    print("%s|%s|%s" % (want, "theirs" if "theirs" in names else "none", command))
PY
cat > "$WORK/shapes.txt" <<'SHAPES'
none|cd @ && git log > `date +x`.txt
none|cd @ && cd "$OUT" && git log > log.txt
none|cd @ && ls | tee >(cat)
none|test -d @ && cd @; ls > out.txt
none|cd @ && cd /nowhere; ls > out.txt
none|[ -d @ ] || cd @ && ls > out.txt
none|if [ -d @ ]; then cd @; fi; ls > out.txt
none|cd @ && ls > "$(date +%s).txt"
none|cp /r/a "@/$NAME"
none|cd @ && curl -s -o - https://example.com/a
none|cd @ && wget -q -O - https://example.com/a
none|cd @ && git archive -o - HEAD
none|cd @ && git -C /r archive --output=- HEAD
none|cd @ && tar --create --file=- .
none|cd @ && tar cf host:/b/a.tar .
none|cd @ && ls | tee -
none|cd @ && ditto -c -k . -
none|git clone --depth 1 @/r
none|git clone -b main @/r
none|git clone --branch main -o up @/r
none|git clone --reference @/r https://example.com/a.git
none|git clone @/r /nowhere/r
none|cd % && git clone /r/other
none|cd % && git clone --bare /r/theirs
none|cd @ && git -C /r archive -o "out.tar" HEAD
none|cd @ && git -C /r -C sub worktree add w
none|git -C /r worktree add -b @/b /nowhere/w
none|git -C /r worktree add /nowhere/w @/b
none|cd @ && unzip -l a.zip
none|cd @ && unzip -t a.zip
none|cd @ && unzip -p a.zip b.txt > /nowhere/b.txt
none|cd @ && unzip -Z a.zip
none|cd @ && unzip -Z1 a.zip
none|cd @ && unzip -qql a.zip
none|unzip @/a.zip -d /nowhere/a
none|cd @ && unzip a.zip -d/nowhere/a
none|cd @ && tar -xOf a.tar b.txt
none|cd @ && tar -xf a.tar -C "$OUT"
none|cd @ && tar xfC a.tar /nowhere/a
none|tar -czf /nowhere/a.tgz -C @ .
none|tar -xf /r/a.tar -C /nowhere/a --exclude @/b
none|cp -rt /nowhere/else /r/a @/b
none|cp -t/nowhere/else /r/a @/b
none|cp --target-directory=/nowhere/else /r/a @/b
none|mv -vt /nowhere/else /r/a @/b
none|ln -st /nowhere/else @/a @/b
none|ln -s @/a
none|install -m 644 -t /nowhere/else @/a @/b
none|install -m 644 @/a /nowhere/a
none|rsync -t @/a /nowhere/a
none|rsync -at @/a /nowhere/a
none|rsync -a /r/ /nowhere/r --exclude @/b
none|rsync -an /r/ @/r
none|rsync -a --dry-run /r/ @/r
none|rsync -a --list-only @/r
none|cd @ && rsync -a ./ host:/b
none|rsync -a --frobnicate /r/ @/r
none|ditto /r /nowhere/r --bom @/bom
none|cd @ && curl -s -o a.txt --output-dir /nowhere/a https://example.com/a
none|curl -s -T @/a.txt https://example.com/a
none|wget -q -P @ -O /nowhere/a https://example.com/a
none|cd @ && mktemp -p /nowhere x.XXXX
none|mktemp -u @/x.XXXX
none|N=@; touch -r $N/a /nowhere/{b,c}
none|git bundle create /nowhere/a.bundle @/b
theirs|cd @ && git clone --depth 1 /r
theirs|cd % && git clone https://example.com/a/theirs.git
theirs|git clone -b main /r @/r
theirs|git -C @ clone /r
theirs|git clone --separate-git-dir @/g /r /nowhere/r
theirs|git -C @ archive -o out.tar HEAD
theirs|git -C /r worktree add -b x --no-checkout @/w origin/main
theirs|git -C /r bundle create @/a.bundle --all
theirs|cp -rt @ /r/a /r/b
theirs|cp -R "$SRC" @/r
theirs|cp /r/*.txt @/
theirs|mv /r/a "@/a b"
theirs|cd @ && ln -s /r/a
theirs|install -d @/a
theirs|install -m 755 /r/a @/a
theirs|rsync -az --delete --exclude .git -e ssh host:/r/ @/r
theirs|rsync -a --exclude="$X" /r/ @/r
theirs|ditto -x -k /r/a.zip @
theirs|ditto /r @/r
theirs|tar -xzf /r/a.tgz -C @ --strip-components 1
theirs|tar xfC /r/a.tar @
theirs|tar --extract --file /r/a.tar --directory=@
theirs|cd @ && tar xf /r/a.tar
theirs|cd /r && git archive HEAD > /nowhere/a.tar && cd @ && tar xf /nowhere/a.tar
theirs|cd @ || exit 1; ls > out.txt
theirs|tar -cf @/a.tar -C /r .
theirs|cd @ && unzip -q /r/a.zip
theirs|unzip -oq /r/a.zip 'b/*' -d @/a
theirs|curl -fsSLo @/a -H "Accept: x" https://example.com/a
theirs|curl -s -o a.txt --output-dir @ https://example.com/a
theirs|wget -qO @/a https://example.com/a
theirs|wget -q -P @ https://example.com/a
theirs|mktemp -d @/x.XXXX
theirs|mktemp -p @ x.XXXX
theirs|sed -i '' s/a/b/ @/a
SHAPES
python3 "$WORK/shapes.py" "$READER" "$SP" < "$WORK/shapes.txt" > "$WORK/shapes.out" 2>&1
while IFS='|' read -r want got shape; do
  is "$shape" "$got" "$want"
done < "$WORK/shapes.out"
is "every shape was read" "$(wc -l < "$WORK/shapes.out" | tr -d ' ')" "$(wc -l < "$WORK/shapes.txt" | tr -d ' ')"

echo "a write counts however the command comes to the scratchpad"
cat > "$WORK/ways.py" <<'PY'
import importlib.util, json, sys, time
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("s", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
sp, above, out = sys.argv[2], sys.argv[2].rsplit("/", 1)[0], sys.argv[3]
for line in sys.stdin.read().splitlines():
    want, cwd, command = [p.replace("%", sp).replace("^", above) for p in line.split("|", 2)]
    with open(out, "w") as f:
        f.write(json.dumps({"type": "assistant", "cwd": cwd, "message": {"content": [
            {"type": "tool_use", "id": "w1", "name": "Bash", "input": {"command": command}}]}}) + "\n")
    told = m.read_agent(out, sp, time.monotonic() + 60)
    print("%s|%s|%s" % (want, "theirs" if "theirs" in told.wrote else "none", line.split("|", 1)[1]))
PY
cat > "$WORK/ways.txt" <<'WAYS'
theirs|/nowhere|cd % && mkdir theirs
theirs|/nowhere|cd % && git clone /r theirs
theirs|/nowhere|cd "%" && cp -R /r theirs/
theirs|/nowhere|cd %; echo x > theirs/a
theirs|/nowhere|SP=%; mkdir $SP/theirs
theirs|/nowhere|SP=%; mkdir -p "$SP/theirs/a"
theirs|/nowhere|export SP=% && git -C /r worktree add --detach "$SP/theirs" HEAD
theirs|/nowhere|SP=%; cd "$SP" && mkdir theirs
theirs|/nowhere|mkdir "%"/theirs
theirs|/nowhere|git -C % clone /r theirs
theirs|/nowhere|curl -s -o theirs/a --output-dir % https://example.com/a
theirs|/nowhere|cd ^ && mkdir scratchpad/theirs
theirs|/nowhere|mkdir ^//scratchpad/theirs
theirs|/nowhere|mkdir ^/other/../scratchpad/theirs
theirs|/nowhere|mkdir ^/scratch"pad"/theirs
theirs|/nowhere|A=^; B=scratch; mkdir "$A/${B}pad/theirs"
theirs|%|mkdir theirs
theirs|%|git clone --depth 1 /r theirs
theirs|%/|echo x > theirs/a
theirs|%/theirs|git clone /r
theirs|%/theirs/tree|tar xf /r/a.tar
theirs|%/mine|cd .. && mkdir theirs
theirs|%/mine|mkdir ../theirs
theirs|^|mkdir -p scratchpad/theirs
none|%|ls theirs
none|%|mkdir /nowhere/theirs
none|%/theirs|git log --oneline
none|%/theirs|cd /nowhere && mkdir a
none|/nowhere|mkdir theirs
none|/nowhere|cd % && ls theirs
none|/nowhere|SP=%; ls "$SP/theirs" > /nowhere/out
none|/nowhere|echo % > theirs
WAYS
python3 "$WORK/ways.py" "$READER" "$SP" "$WORK/ways.jsonl" < "$WORK/ways.txt" > "$WORK/ways.out" 2>&1
while IFS='|' read -r want got way; do
  is "from <folder>|<command> $way" "$got" "$want"
done < "$WORK/ways.out"
is "every way was read" "$(wc -l < "$WORK/ways.out" | tr -d ' ')" "$(wc -l < "$WORK/ways.txt" | tr -d ' ')"
writes "a cd to the scratchpad and a mkdir there" Bash "cd $SP && mkdir -p w-theirs/a"
transcript a-given
brief a-given "Work the item. Your scratch folder is $SP/w-theirs/. Read $SP/w-notes/brief.txt first."
whose PreToolUse a-given "Done."
is "the one folder the brief names is the agent's" "$ACT" refuse
has "and the refusal says that is what it goes by" "$TEXT" "$SP/w-theirs \(your brief names it\) holds"
transcript a-told
brief a-told "Review the tree in $SP/w-theirs. Your own folder is $SP/w-review."
whose PreToolUse a-told "Done."
is "a brief that names two folders gives neither, since it cannot be told which is the agent's" "$ACT" none
transcript a-fileonly
brief a-fileonly "Read $SP/w-theirs/out.txt."
whose PreToolUse a-fileonly "Done."
is "a file a brief says to read does not give its folder" "$ACT" none
mkfolder pr 200 copy
transcript a-dotted
brief a-dotted "Read $SP/pr.42/notes.txt before you start."
whose PreToolUse a-dotted "Done."
is "a file in a dotted folder does not give the folder its name begins with" "$ACT" none
mkfolder pr.42 200 copy
transcript a-dotted2
brief a-dotted2 "Your own folder is $SP/pr.42."
whose PreToolUse a-dotted2 "Done."
has "a dotted folder named at the end of a sentence is read whole" "$TEXT" "$SP/pr\.42 \(your brief names it\) holds"
python3 -B "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WORK/lone/lib" agent-scratch.py >/dev/null
READER_SAVE="$READER"; READER="$WORK/lone/lib/agent-scratch.py"
whose PreToolUse "a-made$n" "Done."
READER="$READER_SAVE"
is "with no reader of commands beside it a hand back goes through" "$ACT" notice
has "and what could not be told is said" "$TEXT" 'call-reading.py could not be loaded'

echo "when a folder is finished: its agent stopped, all of it was read, and no agent at work names it (R5)"
S5=sess-when
mkdir -p "$PROJ/$S5/scratchpad"
SP="$PROJ/$S5/scratchpad"
again() {
  python3 -c '
import json, os, sys
if os.path.exists(sys.argv[1]):
    d = json.load(open(sys.argv[1])); d["refusals"] = {}; json.dump(d, open(sys.argv[1], "w"))' "$STATE/$1.json"
}
when() { LIST_KB=100 SCRATCH_SESSION=$S5 scratch "$@"; }
listed() {
  again "$S5"
  when PreToolUse a-asks "Done." "$WORK/disk-low" "$@"
  line="$(grep -E '^Scratchpad:' <<< "$TEXT")"
}
transcript a-asks
mkfolder f-done 200 copy
transcript a-done f-done
when SubagentStop a-done
listed
has "a folder whose agent stopped is listed" "$line" 'f-done [0-9]'
transcript a-looker
used a-looker Read "$SP/f-done/out.txt"
listed
lacks "not while an agent that has not stopped reads it" "$line" 'f-done [0-9]'
when SubagentStop a-looker
listed
has "and again once that agent stops, whose stop does not take the folder as its own" "$line" 'f-done [0-9]'
n=0
while IFS='|' read -r how cwd command; do
  n=$((n + 1))
  transcript "a-roams$n"
  command="${command//%/$SP}"; cwd="${cwd//%/$SP}"
  used "a-roams$n" Bash "${command//^/$PROJ/$S5}" ok 1800 "${cwd//^/$PROJ/$S5}"
  listed
  lacks "not while an agent at work reaches it by $how" "$line" 'f-done [0-9]'
  when SubagentStop "a-roams$n"
  listed
  has "and again once that agent stops ($how)" "$line" 'f-done [0-9]'
done <<'ROWS'
a cd to the scratchpad|/nowhere|cd % && git -C f-done/tree log
a name set to the scratchpad|/nowhere|SP=%; cat "$SP/f-done/out.txt"
a relative path from the scratchpad|%|cat f-done/out.txt
standing inside it|%/f-done/tree|git log
an option joined to it by an equals sign|/nowhere|cd % && git --git-dir=f-done/.git log
a name set to it from the scratchpad|/nowhere|cd % && D=f-done; git -C "$D" log
a cd to the session's temp folder|/nowhere|cd ^ && cat scratchpad/f-done/out.txt
a cd in two steps|/nowhere|cd ^; cd scratchpad; cat f-done/out.txt
standing in the session's temp folder|^|cat scratchpad/f-done/out.txt
a path put together from a name|/nowhere|T=^; cd "$T"/scratchpad && cat f-done/out.txt
a doubled slash|/nowhere|cd ^//scratchpad && cat f-done/out.txt
ROWS
transcript a-steps
used a-steps Bash "cd $SP"
used a-steps Bash "cat f-done/out.txt"
listed
lacks "not while an agent at work went to the scratchpad in one command and read it in the next" "$line" 'f-done [0-9]'
when SubagentStop a-steps
transcript a-elsewhere
used a-elsewhere Bash "grep -n f-done notes.txt"
listed
has "a command that only holds the folder's name, of an agent that never went to the scratchpad, holds nothing" "$line" 'f-done [0-9]'
when SubagentStop a-elsewhere
accent=$'f-\303\251'
mkfolder "$accent" 200 copy
transcript a-accent "$accent"
when SubagentStop a-accent
listed
has "a finished folder with an accent in its name is listed" "$line" "$accent [0-9]"
transcript a-accent-reader
used a-accent-reader Read "$SP/$accent/out.txt"
listed
lacks "not while an agent at work reads it" "$line" "$accent [0-9]"
when SubagentStop a-accent-reader
rm -rf "$SP/$accent"
used a-done Bash "ls $SP/f-done" ok -60
python3 -c 'import os, sys, time; os.utime(sys.argv[1], (time.time() + 60,) * 2)' "$WORK/a-done.jsonl"
listed
lacks "not once its own agent went back to work after the stop, as in a fix round or a stop another hook refused" "$line" 'f-done [0-9]'
when SubagentStop a-done "" "$WORK/disk-ok" AGENT_SCRATCH_NOW=$(($(date +%s) + 90))
listed
has "and again at its next stop" "$line" 'f-done [0-9]'
for how in message queued; do
  transcript "a-$how"
  brief "a-$how" "Review the change. Your folder is $SP/f-review."
  sent "a-$how" "$how" "Read $SP/f-done/out.txt next."
  listed
  lacks "not while an agent at work was given it in a later message ($how)" "$line" 'f-done [0-9]'
  when SubagentStop "a-$how"
  listed
  has "and again once that agent stops ($how)" "$line" 'f-done [0-9]'
  sent "a-$how" "$how" "One more round: read $SP/f-done/out.txt." -60
  listed
  lacks "not once an agent that stopped is sent on to it, before its first step ($how)" "$line" 'f-done [0-9]'
  when SubagentStop "a-$how" "" "$WORK/disk-ok" AGENT_SCRATCH_NOW=$(($(date +%s) + 90))
done
listed
has "and again once both have stopped" "$line" 'f-done [0-9]'
TREE="$WORK/tree/subagents"
mkdir -p "$TREE/workflows/run-1"
cp "$WORK/a-asks.jsonl" "$TREE/agent-a-asks.jsonl"
transcript a-flows
used a-flows Read "$SP/f-done/out.txt"
cp "$WORK/a-flows.jsonl" "$TREE/workflows/run-1/journal.jsonl"
OWN_PATH="$TREE/agent-a-asks.jsonl" listed
has "a workflow's journal, which is no agent, holds no folder" "$line" 'f-done [0-9]'
mv "$WORK/a-flows.jsonl" "$TREE/workflows/run-1/agent-a-flows.jsonl"
OWN_PATH="$TREE/agent-a-asks.jsonl" listed
lacks "not while an agent a workflow started, whose transcript is in a folder below, reads it" "$line" 'f-done [0-9]'
rm "$TREE/workflows/run-1/journal.jsonl"
mv "$TREE/workflows/run-1/agent-a-flows.jsonl" "$TREE/agent-a-flows.jsonl"
mv "$TREE/agent-a-asks.jsonl" "$TREE/workflows/run-1/agent-a-asks.jsonl"
OWN_PATH="$TREE/workflows/run-1/agent-a-asks.jsonl" listed
lacks "nor, asked by an agent a workflow started, while one the session started reads it" "$line" 'f-done [0-9]'
OWN_PATH="$TREE/agent-a-flows.jsonl" when SubagentStop a-flows
OWN_PATH="$TREE/workflows/run-1/agent-a-asks.jsonl" listed
has "and again once that one stops" "$line" 'f-done [0-9]'
mkfolder f-looked 200 copy
transcript a-reader
used a-reader Read "$SP/f-looked/out.txt"
when SubagentStop a-reader
listed
lacks "a folder an agent only read is never finished by its stop" "$line" 'f-looked [0-9]'
mkfolder f-given 200 copy
transcript a-briefed
brief a-briefed "Your folder is $SP/f-given."
when SubagentStop a-briefed
listed
lacks "nor is one only its brief names, since nothing shows the agent made it" "$line" 'f-given [0-9]'
listed AGENT_SCRATCH_SCAN_SECONDS=0
lacks "a search of the agents at work that ran out of time lists nothing" "$line" 'f-done [0-9]'
has "and the line says so" "$line" 'could not be told which folders agents still at work use'

echo "a folder that was not read to its end is never finished (R2, R5)"
listed AGENT_SCRATCH_SECONDS=0
lacks "one past the time bound" "$line" 'f-done [0-9]'
has "the count still names every folder there is" "$line" 'in 3 folders'
mkdir -p "$SP/f-done/shut"
when SubagentStop a-done "" "$WORK/disk-ok" AGENT_SCRATCH_NOW=$(($(date +%s) + 90))
chmod 000 "$SP/f-done/shut"
if [ -r "$SP/f-done/shut" ]; then
  echo "SUITE-PART-UNMEASURED a folder with an unreadable part, because this user can read a folder with no permissions"
else
  listed
  lacks "one with a part that cannot be read" "$line" 'f-done [0-9]'
fi
chmod 755 "$SP/f-done/shut"
SP="$PROJ/$S4/scratchpad"
transcript a-late w-theirs
whose PreToolUse a-late "Done." "$WORK/disk-ok" AGENT_SCRATCH_SECONDS=0
has "an agent's own folder the bound cut short is named" "$TEXT" "$SP/w-theirs could not be read to its end"

echo "two refusals belong to one hand back, and start again after one that went through (R4)"
S6=sess-rounds
mkdir -p "$PROJ/$S6/scratchpad"
SP="$PROJ/$S6/scratchpad"
round() { LIST_KB=100000 SCRATCH_SESSION=$S6 scratch "$@"; }
mkfolder r-one 200 copy
transcript a-round r-one
round PreToolUse a-round "Done."; round PreToolUse a-round "Done."
used a-round SubagentHandback "Done." "PreToolUse:SubagentHandback hook error: refused"
round PreToolUse a-round "Done."
is "a hand back refused twice goes through on the third" "$ACT" notice
round PreToolUse a-round "Done."
is "one another hook then refused is not refused by this one again" "$ACT" none
used a-round SubagentHandback "Done." "$ACCEPTED"
round SubagentStop a-round
round PreToolUse a-round "Done, second round."; first="$ACT"
round PreToolUse a-round "Done, second round."; second="$ACT"
round PreToolUse a-round "Done, second round."
is "in the next round the same agent is refused again" "$first" refuse
is "and a second time" "$second" refuse
lacks "and never a third" "$ACT" refuse
unread() { round PreToolUse "$1" "Done." "$WORK/disk-low" AGENT_SCRATCH_READ_SECONDS=0; }
transcript a-blind r-one
used a-blind SubagentHandback "Done." "$ACCEPTED"
round PreToolUse a-blind "Done."
unread a-blind
is "a low disk refuses an agent whose transcript could not be read in time" "$ACT" refuse
round PreToolUse a-blind "Done."
lacks "which counts as the second refusal, so the next attempt goes through" "$ACT" refuse
transcript a-blind2 r-one
used a-blind2 SubagentHandback "Done." "$ACCEPTED"
unread a-blind2; first="$ACT"
round PreToolUse a-blind2 "Done."; second="$ACT"
round PreToolUse a-blind2 "Done."
is "one refused first without its transcript" "$first" refuse
is "is refused a second time" "$second" refuse
lacks "and not a third, once the transcript is read" "$ACT" refuse
used a-blind2 SubagentHandback "Done." "$ACCEPTED"
round PreToolUse a-blind2 "Done."
is "and is asked again after its next accepted hand back" "$ACT" refuse
transcript a-blind3 r-one
used a-blind3 SubagentHandback "Done." "$ACCEPTED"
unread a-blind3; first="$ACT"
unread a-blind3; second="$ACT"
round PreToolUse a-blind3 "Done."
is "one refused twice without its transcript was refused" "$first $second" "refuse refuse"
lacks "goes through on the third" "$ACT" refuse
used a-blind3 SubagentHandback "Done." "$ACCEPTED"
round PreToolUse a-blind3 "Done."
is "and is asked again in its next round" "$ACT" refuse

echo "a report names a folder by one rule"
names() {
  round PreToolUse a-named6 "$2"
  is "$1" "$ACT" "$3"
  again "$S6"
}
mkfolder 4122-fixes 200 copy
transcript a-named6 4122-fixes
names "the full path of a longer name does not name a shorter one" "Kept $SP/4122-fixes-5." refuse
names "nor does a file whose name begins with it" "Kept $SP/4122-fixes.tar" refuse
names "a bare name at the end of a sentence does" "Kept 4122-fixes." none
names "so does the full path at the end of a sentence" "Kept $SP/4122-fixes." none
names "and a path into it" "Kept $SP/4122-fixes/tree for the review" none
mkfolder repo 200 copy
transcript a-named6 repo
names "a folder whose name is an ordinary word is not named by the word in prose" "I changed the repo and ran the tests." refuse
names "its path names it" "Kept scratchpad/repo for the review." none

echo "loose files and files that go away"
S7=sess-loose
mkdir -p "$PROJ/$S7/scratchpad"
SP="$PROJ/$S7/scratchpad"
loose() { SCRATCH_SESSION=$S7 scratch "$@"; }
head -c 204800 /dev/zero > "$SP/head.tar"
transcript a-loose
used a-loose Bash "git -C /r archive -o $SP/head.tar HEAD"
loose PreToolUse a-loose "Done."
is "an agent's own loose archive over the limit is refused" "$ACT" refuse
has "and counted as an archive" "$TEXT" 'head.tar .*archives 200\.0 KB'
loose SubagentStop a-loose
transcript a-loose2
LIST_KB=10 loose PreToolUse a-loose2 "Done."
line="$(grep -E '^Scratchpad:' <<< "$TEXT")"
has "a loose file is not counted as a folder" "$line" 'in 0 folders and 1 loose file\.'
lacks "nor listed as a finished one" "$line" 'head.tar [0-9]'
head -c 1024 /dev/zero > "$SP/one.txt"; head -c 1024 /dev/zero > "$SP/two.txt"
mkdir -p "$SP/aa-first" "$SP/zz-last"; head -c 1024 /dev/zero > "$SP/aa-first/f"
ln -s "$SP/zz-last" "$SP/link-to-folder"
transcript a-loose3
loose PreToolUse a-loose3 "Done." "$WORK/disk-low" AGENT_SCRATCH_SECONDS=0
line="$(grep -E '^Scratchpad:' <<< "$TEXT")"
has "past the time bound a loose file is still not called a folder (claude-config#6050)" "$line" 'in 2 folders and 4 loose files'
has "and the line says how many entries were not measured" "$line" '\(5 of these were not reached in the time allowed, so their sizes are not counted\)'
has "nor is what loose files hold given as a whole" "$line" 'Loose files hold at least '
loose SubagentStop a-loose3 "" "$WORK/disk-ok" AGENT_SCRATCH_SECONDS=0
has "the notice says how many too" "$TEXT" 'the 5 entries past that point were not measured'
rm -r "$SP/one.txt" "$SP/two.txt" "$SP/aa-first" "$SP/zz-last" "$SP/link-to-folder"
cat >"$WORK/going.py" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("s", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
sp = sys.argv[2]
import types
real_scan, real_walk = os.scandir, os.walk
gone = types.SimpleNamespace(name="gone-top", is_dir=lambda follow_symlinks: True)
os.makedirs(os.path.join(sp, "going"))
open(os.path.join(sp, "going", "f"), "w").close()
def walk(top, onerror=None):
    for d, ds, fs in list(real_walk(top)):
        yield d, ds, fs + ["gone-file"]
    onerror(FileNotFoundError(2, "gone"))
os.scandir = lambda p: [*real_scan(p), gone] if p == sp else real_scan(p)
os.walk = walk
got = m.measure(sp, float("inf"))
print("bad=%s folders=%s" % (got[1], ",".join(sorted(got[0]))))
PY
is "a file that went away while the folder was read is no failure to read" "$(python3 "$WORK/going.py" "$READER" "$SP" 2>&1)" 'bad=0 folders=going,head.tar'
SP="$SP_SAVE"

echo "through the real gate"
ROOT="$WORK/marks"; mkdir -p "$ROOT/$SESSION"
printf '    1     0     1 %s /sbin/launchd\n' "$(python3 -c 'import sys, time; print(time.strftime("%a %b %e %H:%M:%S %Y", time.localtime(int(sys.argv[1]) - 99999)))' "$NOW")" > "$WORK/ps-empty.txt"
is "the process listing the gate is given is one the process check can read" "$(AGENT_LEFTOVERS_PS="$WORK/ps-empty.txt" python3 -c '
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("p", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
rows, detail = m.read_table()
print(len(rows), int(detail([1])[1][0]) - int(sys.argv[2]))' "$DIR/lib/agent-leftovers.py" "$NOW" 2>&1 | tail -1)" '1 -99999'
mkfolder 4056-gate 200 copy
transcript a-gate 4056-gate
payload="$(python3 -c '
import json, sys
print(json.dumps({"session_id": sys.argv[1], "hook_event_name": "PreToolUse", "agent_id": "a-gate", "cwd": sys.argv[2],
                  "agent_transcript_path": sys.argv[2] + "/a-gate.jsonl", "tool_name": "SubagentHandback",
                  "tool_input": {"message": "Done."}}))' "$SESSION" "$WORK")"
gout="$(printf '%s' "$payload" | env HOME="$HOMEDIR" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/ps-empty.txt" \
  AGENT_SCRATCH_TMP="$TMPROOT" AGENT_SCRATCH_STATE="$STATE" AGENT_SCRATCH_LIMIT_KB=100 AGENT_SCRATCH_LIST_KB=100000 \
  AGENT_SCRATCH_FREE_SPACE_CHECK="$WORK/disk-ok" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" \
  CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record.json" bash "$GATE" 2>"$WORK/gerr")"; grc=$?
is "the gate refuses the hand back with exit 2" "$grc" 2
has "and its refusal is the scratchpad one" "$(cat "$WORK/gerr")" '4056-gate'
gout="$(printf '%s' "$payload" | with_lock_held "$SESSION" env HOME="$HOMEDIR" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/ps-empty.txt" \
  AGENT_SCRATCH_TMP="$TMPROOT" AGENT_SCRATCH_STATE="$STATE" AGENT_SCRATCH_LIMIT_KB=100 AGENT_SCRATCH_LIST_KB=100000 \
  AGENT_SCRATCH_FREE_SPACE_CHECK="$WORK/disk-ok" AGENT_SCRATCH_LOCK_SECONDS=0 CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" \
  CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record.json" bash "$GATE" 2>"$WORK/gerr")"; grc=$?
is "the gate lets a hand back through while the session's record is held" "$grc" 0
has "and shows what the scratchpad check could not tell" "$gout" 'systemMessage.*COULD NOT TELL'
gate_event() {
  local p
  p="$(python3 -c '
import json, sys
p = {"session_id": sys.argv[1], "hook_event_name": sys.argv[3], "agent_id": "a-gate", "cwd": sys.argv[2],
     "agent_transcript_path": sys.argv[2] + "/a-gate.jsonl"}
if sys.argv[3] == "PreToolUse":
    p["tool_name"] = "SubagentHandback"; p["tool_input"] = {"message": sys.argv[4]}
print(json.dumps(p))' "$SESSION" "$WORK" "$1" "${2-}")"
  gout="$(printf '%s' "$p" | env HOME="$HOMEDIR" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/ps-empty.txt" \
    AGENT_SCRATCH_TMP="$TMPROOT" AGENT_SCRATCH_STATE="$STATE" AGENT_SCRATCH_LIMIT_KB=100 AGENT_SCRATCH_LIST_KB=100000 \
    AGENT_SCRATCH_FREE_SPACE_CHECK="$WORK/disk-ok" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" \
    CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record.json" bash "$GATE" 2>"$WORK/gerr")"; grc=$?
}
gate_event PreToolUse "Done. Kept $SP/4056-gate for the review."
is "the gate lets a hand back that names its folder through" "$grc" 0
is "in silence" "$gout" ""
used a-gate SubagentHandback "Done. Kept $SP/4056-gate for the review." "$ACCEPTED"
gate_event SubagentStop
is "the gate lets the stop after it through" "$grc" 0
is "and says nothing of a folder the report named" "$gout" ""

echo "what the process check found is not lost behind a scratchpad refusal"
mkfolder 4056-both 200 copy
transcript a-both 4056-both
both() {
  python3 -c '
import json, sys
print(json.dumps({"session_id": sys.argv[1], "hook_event_name": "PreToolUse", "agent_id": "a-both", "cwd": sys.argv[2],
                  "agent_transcript_path": sys.argv[2] + "/a-both.jsonl", "tool_name": "SubagentHandback", "tool_input": {"message": "Done."}}))' "$SESSION" "$WORK" \
  | env HOME="$2" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/no-such-listing.txt" \
    AGENT_SCRATCH_TMP="$TMPROOT" AGENT_SCRATCH_STATE="$STATE" AGENT_SCRATCH_LIMIT_KB=100 AGENT_SCRATCH_LIST_KB=100000 \
    AGENT_SCRATCH_FREE_SPACE_CHECK="$WORK/disk-ok" CLAUDE_ISSUE_SPOOL_DIR="$1" \
    CLAUDE_SLEEP_RECORD="$WORK/no-sleep-record.json" bash "$GATE" >/dev/null 2>"$WORK/gerr"
}
mkdir -p "$WORK/home-a" "$WORK/home-b" "$WORK/spool-both"
both "$WORK/spool-both" "$WORK/home-a"
is "both at once is a refusal" "$?" 2
has "the process check's notice is spooled for the orchestrating session" "$(grep -rh 'PROCESS CHECK' "$WORK/spool-both")" 'could not be read'
lacks "a process notice that was spooled is not said in the refusal as well" "$(cat "$WORK/gerr")" 'PROCESS CHECK'
: > "$WORK/spool-is-a-file"
both "$WORK/spool-is-a-file" "$WORK/home-b"
is "both at once with no spool is a refusal too" "$?" 2
has "which carries the process check's notice, its only copy" "$(cat "$WORK/gerr")" 'PROCESS CHECK.*could not be spooled'

echo "a process notice that came with a scratchpad refusal is shown on the attempt that goes through (claude-config#6050)"
mkfolder 4056-held 200 copy
mkdir -p "$ROOT/$SESSION"
python3 -c '
import os, sys, time
out, root, now = sys.argv[1], sys.argv[2], int(sys.argv[3])
at = lambda t: time.strftime("%a %b %e %H:%M:%S %Y", time.localtime(t))
with open(out, "w") as f:
    f.write("1 0 1 %s /sbin/launchd\n" % at(now - 99999))
    for n, (pid, group) in enumerate(((6110, 6101), (6210, 6201), (6310, 6301), (6410, 6401),
                                         (6510, 6501), (6610, 6601), (6710, 6701), (6810, 6801))):
        f.write("%d 1 %d %s sleep 24%d\n" % (pid, group, at(now - 50), n))' "$WORK/ps-held.txt" "$ROOT" "$NOW"
held_mark() { : > "$ROOT/$SESSION/$1"; python3 -c 'import os, sys; os.utime(sys.argv[1], (int(sys.argv[2]) - 60,) * 2)' "$ROOT/$SESSION/$1" "$NOW"; }
held() {
  python3 -c '
import json, sys
event, agent, report, session, work = sys.argv[1:6]
p = {"session_id": session, "hook_event_name": event, "agent_id": agent, "cwd": work, "agent_transcript_path": work + "/" + agent + ".jsonl"}
if event == "PreToolUse":
    p["tool_name"] = "SubagentHandback"; p["tool_input"] = {"message": report}
print(json.dumps(p))' "$1" "$2" "$3" "$SESSION" "$WORK" \
  | env HOME="$WORK/home-held" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/ps-held.txt" \
    AGENT_SCRATCH_TMP="$TMPROOT" AGENT_SCRATCH_STATE="$STATE" AGENT_SCRATCH_LIMIT_KB=100 AGENT_SCRATCH_LIST_KB=100000 \
    AGENT_SCRATCH_FREE_SPACE_CHECK="$WORK/disk-ok" CLAUDE_ISSUE_SPOOL_DIR="$WORK/${HELD_SPOOL:-spool-held}" \
    CLAUDE_SLEEP_RECORD="${HELD_SLEEP:-$WORK/no-sleep-record.json}" bash "$GATE" >"$WORK/gout" 2>"$WORK/gerr"
  grc=$?; gout="$(cat "$WORK/gout")"
}
spool_count() { { grep -rh "pid $1" "$WORK/$2" 2>/dev/null || true; } | wc -l | tr -d ' '; }
mkdir -p "$WORK/home-held"
held_mark 6101
transcript a-held1 4056-held
held PreToolUse a-held1 "Done."
is "the scratchpad check refuses the attempt the notice came with" "$grc" 2
is "which puts the notice where the session reads it even if the agent dies here" "$(spool_count 6110 spool-held)" 1
held PreToolUse a-held1 "Done."
is "a second refusal" "$grc" 2
is "does not put it there again" "$(spool_count 6110 spool-held)" 1
held PreToolUse a-held1 "Done. Kept $SP/4056-held for the review."
is "the attempt that names the folder goes through" "$grc" 0
has "and shows the process notice" "$gout" 'systemMessage.*pid 6110'
is "once, and not put there a second time" "$(grep -o 'pid 6110' <<< "$gout" | wc -l | tr -d ' ')/$(spool_count 6110 spool-held)" 1/1
used a-held1 SubagentHandback "Done. Kept $SP/4056-held for the review." "$ACCEPTED"
held SubagentStop a-held1 ""
lacks "and once that hand back is accepted, the stop after it does not show it again" "$gout" '6110'
held_mark 6201
transcript a-held2 4056-held
held PreToolUse a-held2 "Done."
held SubagentStop a-held2 ""
has "an agent that stops instead of trying again has it shown at its stop" "$gout" 'systemMessage.*pid 6210'
held_mark 6301
transcript a-held3 4056-held
: > "$WORK/spool-held-file"
HELD_SPOOL=spool-held-file held PreToolUse a-held3 "Done."
has "one that could not be put there is in the refusal" "$(cat "$WORK/gerr")" 'pid 6310.*could not be spooled'
held PreToolUse a-held3 "Done. Kept $SP/4056-held for the review."
has "and is shown" "$gout" 'systemMessage.*pid 6310'
is "and put there by the attempt that goes through" "$(spool_count 6310 spool-held)" 1
held_mark 6401
transcript a-held4 4056-held
night="$(python3 -c '
import json, sys, time
now = int(time.time() * 1000)
print(json.dumps({"v": 1, "generation": "g", "since": now - 60000, "until": now + 3600000, "night": "2026-12-31", "bootTime": int(sys.argv[1]),
                  "report": "/r.md", "startedBy": {"sessionId": "s", "cwd": "/"}, "workers": [], "placeBefore": "home"}))' \
  "$(bash -c '. "$1" && sleep_boot_of "$(sysctl -n kern.boottime 2>/dev/null)"' _ "$DIR/lib/sleep.sh" | grep . || echo 1)")"
printf '%s\n' "$night" > "$WORK/night.json"
HELD_SLEEP="$WORK/night.json" held PreToolUse a-held4 "Done."
HELD_SLEEP="$WORK/night.json" held PreToolUse a-held4 "Done. Kept $SP/4056-held for the review."
is "while Dan is asleep nothing is shown" "$grc/$gout" "0/"
is "and it is where the session reads it once" "$(spool_count 6410 spool-held)" 1

echo "  another hook refuses the attempt this one let through"
OTHER_REFUSED="PreToolUse:SubagentHandback hook error: [handback-claims-gate.sh]: REFUSED"
held_mark 6501
transcript a-held5 4056-held
held PreToolUse a-held5 "Done. Kept $SP/4056-held for the review."
has "the attempt another hook refuses comes with the notice" "$gout" 'systemMessage.*pid 6510'
used a-held5 SubagentHandback "Done. Kept $SP/4056-held for the review." "$OTHER_REFUSED"
held PreToolUse a-held5 "Done. Kept $SP/4056-held for the review."
has "and the next attempt shows it again, since a refused one shows nothing" "$gout" 'systemMessage.*pid 6510'
is "with one copy for the session" "$(spool_count 6510 spool-held)" 1
used a-held5 SubagentHandback "Done. Kept $SP/4056-held for the review." "$ACCEPTED"
held SubagentStop a-held5 ""
lacks "once one is accepted, the stop says it no more" "$gout" '6510'
held PreToolUse a-held5 "Done. Kept $SP/4056-held for the review."
lacks "nor does a later hand back of the same agent" "$gout" '6510'
held_mark 6601
transcript a-held6 4056-held
held PreToolUse a-held6 "Done. Kept $SP/4056-held for the review."
used a-held6 SubagentHandback "Done. Kept $SP/4056-held for the review." "$OTHER_REFUSED"
held SubagentStop a-held6 ""
has "an agent that stops after such a refusal has it shown at its stop" "$gout" 'systemMessage.*pid 6610'
held SubagentStop a-held6 ""
lacks "once" "$gout" '6610'
held_mark 6701
rm -f "$WORK/a-held7.jsonl"
held PreToolUse a-held7 "Done."
has "an agent whose transcript cannot be read has it shown" "$gout" 'systemMessage.*pid 6710'
held SubagentStop a-held7 ""
lacks "once, since whether the hand back was accepted cannot be told" "$gout" '6710'
held_mark 6801
transcript a-held8 4056-held
held PreToolUse a-held8 "Done. Kept $SP/4056-held for the review."
used a-held8 SubagentHandback "Done. Kept $SP/4056-held for the review." "$ACCEPTED"
is "a stop that comes before the answer is written waits for it" \
  "$(env HOME="$WORK/home-held" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/ps-held.txt" \
     python3 "$WORK/late.py" "$DIR/lib/agent-leftovers.py" "$WORK/a-held8.jsonl" "$SESSION" 0.2 a-held8 2>&1)" 'none waited'

echo "the whole hook ends inside its registered timeout, with room left"
cat > "$WORK/bounds.py" <<'PY'
import importlib.util, json, re, sys
sys.dont_write_bytecode = True
hooks, settings = sys.argv[1:3]
def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), "%s/lib/%s.py" % (hooks, name))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m
scratch, process = load("agent-scratch"), load("agent-leftovers")
timeouts = [h["timeout"] for groups in json.load(open(settings))["hooks"].values()
            for g in groups for h in g["hooks"] if "agent-leftovers-gate.sh" in h["command"]]
listings = len(re.findall(r"run_ps\(\[", open(hooks + "/lib/agent-leftovers.py").read()))
bounds = sum(scratch.BOUNDS.values())
print("registered %d" % len(timeouts))
print("room %s" % ("yes" if min(timeouts) - scratch.ALL_SECONDS >= 5 else "no: %r with %r in all" % (timeouts, scratch.ALL_SECONDS)))
print("fits %s" % ("yes" if listings and listings * process.PS_SECONDS <= process.CHECK_SECONDS and process.CHECK_SECONDS + bounds <= scratch.ALL_SECONDS
                   else "no: %d listings of %r in %r and %r against %r" % (listings, process.PS_SECONDS, process.CHECK_SECONDS, bounds, scratch.ALL_SECONDS)))
spent = lambda seconds: setattr(process, "STARTED", process.time.monotonic() - seconds)
clock, unanswered = [1000.0], process.handbacks.HandBacks()
unanswered.sent["h1"] = "Done."
def read(transcript, deadline):
    clock[0] = max(clock[0], min(deadline, clock[0] + read.takes))
    return unanswered
process.handbacks.read = read
process.time.monotonic = lambda: clock[0]
process.time.sleep = lambda seconds: clock.__setitem__(0, clock[0] + seconds)
for read.takes, before in ((0.01, 0), (99, 0), (2, 0), (0.01, process.CHECK_SECONDS - 1), (99, process.CHECK_SECONDS + 5)):
    began = clock[0]
    spent(before)
    process.accepted_handbacks("t", True)
    took, room = clock[0] - began, max(0, min(process.ANSWER_SECONDS, process.CHECK_SECONDS - before))
    print("answer %s" % ("bounded" if took <= room + 0.011 else "over: %.1f seconds after %r, with %r left" % (took, before, room)))
used = set(re.findall(r"left\('(AGENT_SCRATCH_\w+)'\)", open(hooks + "/lib/agent-scratch.py").read()))
print("every bound %s" % ("used" if used == set(scratch.BOUNDS) else "differs: %r" % sorted(used ^ set(scratch.BOUNDS))))
PY
. "$DIR/lib/settings-file.sh"
bounds="$(python3 "$WORK/bounds.py" "$DIR" "$(hook_settings_file "$DIR/..")" 2>&1)"
has "the hook is registered on both events" "$bounds" '^registered 2$'
has "what it may spend in all leaves 5 seconds of its timeout" "$bounds" '^room yes$'
has "and holds the process check's own bound, its two listings inside it, and every bound of this check" "$bounds" '^fits yes$'
is "the process check's read of the accepted hand backs and its wait for one share what is left of that bound" \
  "$(grep '^answer' <<< "$bounds" | sort | uniq -c | tr -s ' ')" ' 5 answer bounded'
has "each of which the check waits by" "$bounds" '^every bound used$'
transcript a-spent 4056-big
scratch PreToolUse a-spent "Done." "$WORK/disk-ok" AGENT_GATE_SPENT=25
is "a check that starts with nothing left of that lets the hand back through" "$ACT" notice
has "saying what it could not tell" "$TEXT" 'could not read the transcript of agent a-spent'
cat > "$WORK/flat.py" <<'PY'
import importlib.util, itertools, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("s", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
os.makedirs(sys.argv[2] + "/flat")
for i in range(50):
    open("%s/flat/%d" % (sys.argv[2], i), "w").close()
ticks = itertools.count()
m.time.monotonic = lambda: next(ticks)
got = m.measure(sys.argv[2], 10)
print("stopped=%s partial=%s" % (got[2], got[0]["flat"]["partial"]))
PY
is "a walk stops inside one large flat folder, not only between folders" "$(python3 "$WORK/flat.py" "$READER" "$WORK/flat" 2>&1)" 'stopped=True partial=True'
mkdir -p "$WORK/slow/lib"
cp "$GATE" "$WORK/slow/agent-leftovers-gate.sh"
printf 'import time\ntime.sleep(1.1)\nprint("none\\x1f\\x1f", end="")\n' > "$WORK/slow/lib/agent-leftovers.py"
printf 'import os\nprint("notice\\x1fspent %%s\\x1f" %% os.environ.get("AGENT_GATE_SPENT"), end="")\n' > "$WORK/slow/lib/agent-scratch.py"
has "the gate tells this check what the process check has already spent" \
  "$(printf '{"agent_id": "a"}' | bash "$WORK/slow/agent-leftovers-gate.sh" 2>/dev/null)" 'spent [1-9]'

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
