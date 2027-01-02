#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_locks_out.sh" || { echo "FAIL: lib/test_locks_out.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
READER="$DIR/lib/transcript_records.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/transcript-records.XXXXXX")" || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
pass=0; fail=0
out=""; rc=0
yes() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; echo "  output: ${out:0:2500}"; }
says() { if [[ "$out" == *"$2"* ]]; then yes; else no "$1"; fi; }
silent() { if [[ "$out" == *"$2"* ]]; then no "$1"; else yes; fi; }
exits() { if [ "$rc" -eq "$2" ]; then yes; else no "$1 (exit $rc)"; fi; }
same() { if [ "$2" = "$3" ]; then yes; else no "$1 (wanted: $2)"; fi; }

export TZ=America/New_York
NOON_ON_21_NOVEMBER_2026_IN_NEW_YORK=1795280400
NOW="$NOON_ON_21_NOVEMBER_2026_IN_NEW_YORK"
DAY=86400
H="$WORK/home"; P="$H/projects"; LOG="$H/state/keep-rules/removed.log"
OWN1="11111111-1111-4111-8111-111111111111"
OWN2="22222222-2222-4222-8222-222222222222"
RUN1="55555555-5555-4555-8555-555555555555"
RUN2="66666666-6666-4666-8666-666666666666"
RUNS="worktree and temporary folder runs"

cat > "$WORK/age.py" <<'PY'
import os, sys, time
if sys.argv[1] == "age":
    t = float(sys.argv[3])
    os.utime(sys.argv[2], (t, t))
else:
    print(time.strftime("%Y-%m-%dT%H:%M:%S%z", time.localtime(float(sys.argv[2]))))
PY
cat > "$WORK/kinds.py" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import transcript_records
r = transcript_records.read(days=14, now=float(sys.argv[2]))
print("all", len(r.paths()), "agents", len(r.paths("agents")), "sessions", len(r.paths("sessions")))
print(" ".join("%s=%d" % (k.key, len(k.files)) for k in r.kinds))
print("unread", len(r.unread))
print("older", " ".join(p.rsplit("/", 1)[1] for p in r.older()))
print("fields", " ".join(r.reach_fields()))
PY
cat > "$WORK/why.py" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import transcript_records
for path in sys.argv[3:]:
    print(transcript_records.why_unread(path))
PY
cat > "$WORK/nameless.py" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import transcript_records
print(transcript_records.read(days=14, now=float(sys.argv[2]), say=None).statement(name_folders=False))
PY
cat > "$WORK/since.py" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import transcript_records
now = float(sys.argv[2])
print(transcript_records.read(since=now - 5 * 86400, now=now, say=None).statement())
PY
cat > "$WORK/until.py" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import transcript_records
now = float(sys.argv[2])
first, last = (now - float(days) * 86400 for days in sys.argv[3].split(","))
print(transcript_records.read(since=first, until=last, now=now, say=None).statement())
PY
cat > "$WORK/missing.py" <<'PY'
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import transcript_records
print(len(transcript_records.read(root=sys.argv[3], now=float(sys.argv[2])).paths()))
PY

rec() { mkdir -p "$(dirname "$1")"; printf '{"invented":"%s"}\n' "$(basename "$1")" > "$1"; python3 -I "$WORK/age.py" age "$1" "$(( NOW - $2 * DAY ))"; }
stamp() { python3 -I "$WORK/age.py" stamp "$(( NOW - $1 * DAY ))"; }
reader() { CLAUDE_HOME="$H" python3 -I -B "$READER" "$@" --now "$NOW"; }
script() { CLAUDE_HOME="$H" python3 -I -B "$WORK/$1.py" "$DIR/lib" "$NOW" "${2:-}"; }

plant() {
  rm -rf "$H"
  rec "$P/-Users-x-proj/$OWN1.jsonl" 1
  rec "$P/-Users-x-proj/$OWN2.jsonl" 29
  rec "$P/-Users-x-proj/$OWN1/subagents/agent-a1.jsonl" 2
  rec "$P/-Users-x-proj/$OWN1/subagents/agent-a1.meta.json" 2
  rec "$P/-Users-x-proj/$OWN2/subagents/workflows/w1/agent-a2.jsonl" 13
  rec "$P/-Users-x-proj/$OWN1/tool-results/r.txt" 1
  rec "$P/-Users-x-proj/memory/MEMORY.md" 1
  rec "$P/-Users-x-proj--claude-worktrees-w1/$RUN1.jsonl" 3
  rec "$P/-private-tmp-abc/$RUN2.jsonl" 12
  rec "$P/-Users-x-proj/made-up-plugin/injections.jsonl" 261
}

plant
out="$(reader window --days 30 2>&1)"; rc=$?
exits "window: exits 0" 0
says "window: the sessions run at the prompt are counted" "own sessions: 2 transcripts in the window"
says "window: and reach 29 days" "(29.0 days back); the window it really has is 29.0 days (30 asked)"
says "window: agent records, the agent of a workflow among them" "agent records: 2 transcripts in the window"
says "window: agent records reach 13 days" "the window it really has is 13.0 days (30 asked)"
says "window: worktree and temporary folder runs" "$RUNS: 2 transcripts in the window"
says "window: which reach 12 days" "the window it really has is 12.0 days (30 asked)"
says "window: says in words that the window asked for is longer than the records reach" "THE WINDOW ASKED FOR (30 days) IS LONGER THAN THE RECORDS REACH: "
says "window: and names each kind with its reach" "own sessions 29.0 days, agent records 13.0 days, $RUNS 12.0 days"
says "window: counts the plugin log apart, with its own age, as left out" "Left out of every count: 1 .jsonl file that is no transcript, the oldest 261.0 days back"
same "window: no line gives 261 days as the reach of a kind" 1 "$(printf '%s\n' "$out" | grep -c 261)"
says "window: says there is no removal log to read" "No removal log at $LOG"
out="$(reader window --days 10 2>&1)"
silent "a window every kind reaches: never called longer" "LONGER"
says "a window every kind reaches: said to be whole" "Every kind reaches back the 10 days asked for"
out="$(reader window 2>&1)"
says "no window asked for: how far each kind reaches is said all the same" "agent records: 2 transcripts; the oldest record was last written 2026-11-08"
silent "no window asked for: none is called longer" "LONGER"

out="$(reader paths --days 30 2>"$WORK/said")"; rc=$?
exits "paths: exits 0" 0
want="$P/-Users-x-proj--claude-worktrees-w1/$RUN1.jsonl
$P/-Users-x-proj/$OWN1.jsonl
$P/-Users-x-proj/$OWN2.jsonl
$P/-private-tmp-abc/$RUN2.jsonl
$P/-Users-x-proj/$OWN1/subagents/agent-a1.jsonl
$P/-Users-x-proj/$OWN2/subagents/workflows/w1/agent-a2.jsonl"
same "paths: exactly the six transcripts, main sessions first, with no plugin log, meta file or memory note" "$want" "$out"
out="$(cat "$WORK/said")"
says "paths: states the windows on standard error" "agent records: 2 transcripts in the window"
out="$(reader paths --days 5 --only sessions 2>/dev/null)"
want="$P/-Users-x-proj--claude-worktrees-w1/$RUN1.jsonl
$P/-Users-x-proj/$OWN1.jsonl"
same "paths --only sessions, 5 days: the two main sessions written since" "$want" "$out"
out="$(reader paths --only agents --kinds agent 2>/dev/null)"
want="$P/-Users-x-proj/$OWN1/subagents/agent-a1.jsonl
$P/-Users-x-proj/$OWN2/subagents/workflows/w1/agent-a2.jsonl"
same "paths --only agents: the two agent transcripts" "$want" "$out"
rec "$P/-Users-x-proj/a-name-of-another-shape.jsonl" 4
out="$(reader paths --days 30 2>&1)"
says "a transcript under a name no session has today is read, never dropped" "$P/-Users-x-proj/a-name-of-another-shape.jsonl"
says "and said" "Read too: 1 file in the place of a transcript under a name Claude Code gives none"
rec "$P/-Users-x-proj/an-old-export.jsonl" 200
out="$(reader window --days 30 2>&1)"
says "a file under such a name, older than the window: not among those read" "Read too: 1 file in the place"
out="$(reader window --days 30 --kinds agent 2>&1)"
silent "a file under such a name, of a kind not asked for: not said to be read" "Read too"
out="$(reader window --days 30 2>&1)"
says "a file under a name no session has does not set how far back its kind reaches" "(29.0 days back); the window it really has is 29.0 days (30 asked)"
silent "and its age is no kind's" "200.0 days back"
rm "$P/-Users-x-proj/$OWN1.jsonl" "$P/-Users-x-proj/$OWN2.jsonl"
out="$(reader window --days 30 2>&1)"
says "a kind with only such files: they are counted, and how far back it goes is not known" "own sessions: 1 transcript in the window, none under a name that tells how far back they go"
silent "a kind with only such files: never said to have none" "none at all"

plant
printf '{"invented":"kept elsewhere"}\n' > "$WORK/kept-elsewhere.jsonl"
ln -s "$WORK/kept-elsewhere.jsonl" "$P/-Users-x-proj/77777777-7777-4777-8777-777777777777.jsonl"
mkdir "$P/-Users-x-proj/88888888-8888-4888-8888-888888888888.jsonl"
out="$(reader window 2>&1)"
silent "a link and a folder with a session's own name: no name Claude Code gives none" "under a name Claude Code gives none"
says "and said to be a link or a folder" "Handed over but not counted above: 2 links or folders in the place of a transcript"

plant
rec "$P/-Users-x-proj/$OWN2/subagents/workflows/w1/journal.jsonl" 20
rec "$P/-Users-x-proj/$OWN2/subagents/model-calls/calls.jsonl" 21
rec "$P/-Users-x-proj--claude-worktrees-w1/$RUN1/subagents/workflows/w1/journal.jsonl" 22
rec "$P/-Users-x-proj--claude-worktrees-w1/$RUN1/subagents/agent-a5.jsonl" 3
rec "$P/-Users-x-proj--claude-worktrees-w1/$RUN1/tool-results/r.txt" 3
out="$(reader paths --days 30 2>"$WORK/said")"
silent "a workflow's journal is no agent's transcript" "journal.jsonl"
silent "nor is any other log beside the agents" "calls.jsonl"
says "an agent of a worktree run still is one" "$RUN1/subagents/agent-a5.jsonl"
out="$(cat "$WORK/said")"
says "a workflow's journal does not lengthen what agent records reach" "agent records: 2 transcripts in the window; the oldest record was last written 2026-11-08"
says "nor what worktree runs reach" "$RUNS 12.0 days"
says "a tool result in a run's folder is no transcript, so it is not in the number" "$RUNS: 3 transcripts in the window"
says "and all of them are counted as left out" "Left out of every count: 4 .jsonl files that are no transcripts, the oldest 261.0 days back"
silent "and none is called a transcript under another name" "Read too"

plant
out="$(script until 10,9 2>&1)"
says "a window that ended before now: its own length and both its ends" "Window asked for: 1 day, from 2026-11-11 12:00 EST to 2026-11-12 12:00 EST."
says "a window that ended before now: reached by every kind" "Every kind reaches back to the start of that window"
says "a window that ended before now: what is in hand was written since it began" "agent records: 1 transcript last written since it began"
out="$(script until 20,5 2>&1)"
says "a window that ended before now, begun before the records: the part each kind has" "the window it really has is 8.0 days (15 asked)"
says "a window that ended before now, begun before the records: said in words" "THE WINDOW ASKED FOR BEGINS BEFORE THE RECORDS DO: agent records from 2026-11-08 12:00 EST, $RUNS from 2026-11-09 12:00 EST"
out="$(script until 28,27 2>&1)"
says "a window that ended before the records began: none of it is here" "it has none of that window"

plant
rec "$P/-Users-x-proj/$OWN1/subagents/agent-old.jsonl" 25
mkdir -p "$H/state/keep-rules"
{
  printf '%s\tremoved\ttranscripts: subagent\t4096\t%s\n' "$(stamp 9)" "$P/-Users-x-proj/$OWN2/subagents/agent-g1.jsonl"
  printf '%s\tremoved\ttranscripts: subagent\t4096\t%s\n' "$(stamp 9)" "$P/-Users-x-proj/$OWN2/subagents/agent-g1.meta.json"
  printf '%s\tremoved\ttranscripts: subagent\t4096\t%s\n' "$(stamp 3)" "$P/-Users-x-proj/$OWN2/subagents/agent-g2.jsonl"
  printf '%s\tremoved\ttranscripts: subagent\t4096\t%s\n' "$(stamp 2)" "$P/-Users-x-proj/$OWN2/subagents/agent-g2.meta.json"
  printf '%s\tremoved\tsession notes: folder\t4096\t%s\n' "$(stamp 1)" "/invented/notes"
  printf '%s\trun\tok\t0\t3 items\t-\n' "$(stamp 1)"
} > "$LOG"
for gone in "$RUN1.jsonl" "$RUN1/tool-results/r.txt" "$RUN1/subagents/agent-g3.meta.json"; do
  printf '%s\tremoved\ttranscripts: temp folder run\t4096\t%s\n' "$(stamp 20)" "$P/-private-tmp-gone/$gone"
done > "$LOG.1"
out="$(reader window --days 30 2>&1)"
says "removal log: the old agent record left behind is still counted" "agent records: 3 transcripts in the window; the oldest record was last written 2026-10-27"
says "removal log: but agent records reach 16 days, removed 2 days ago at 14 days old, not its 25" "the window it really has is 16.0 days (30 asked)"
says "removal log: says how many transcripts were removed, no meta file among them, when it last removed any record, and what that rules out" "2 transcripts removed by the daily cleanup, which last removed a record on 2026-11-19 12:00 EST, so records last written before 2026-11-05 12:00 EST are not all here"
says "removal log: the rotated half of the log is read too, and the other files of a run are no transcripts" "1 transcript removed by the daily cleanup, which last removed a record on 2026-11-01"
silent "removal log: a removed notes folder is no record of any kind" "2026-11-20 12:00 EST, so records"
says "removal log: a removal long ago does not lengthen a reach, runs still reach 12 days" "the window it really has is 12.0 days (30 asked)"
out="$(reader window --days 10 2>&1)"
says "removal log: read whole, every kind is said to reach a window no removal cuts into" "Every kind reaches back the 10 days asked for"
out="$(reader window 2>&1)"
says "removal log: with no window asked for, a kind whose older records were removed says how far back it really reaches" "agent records: 3 transcripts; the oldest record was last written 2026-10-27 13:00 EDT (25.0 days back), but it really reaches back 16.0 days"
silent "removal log: with no window asked for, a kind no removal cuts into gives one figure" "(12.0 days back), but"
printf 'a line cut sho\n' >> "$LOG"
out="$(reader window 2>&1)"
says "removal log: with a line unread and no window asked for, that figure is the most it can be" "(25.0 days back), but it really reaches back 16.0 days at most, since what was removed is not all known"
out="$(reader window --days 30 2>&1)"
says "removal log: a line that cannot be read is said" "1 line of the removal log could not be read"
says "removal log: with a line unread, a window longer than a kind reaches is given as the most it can be" "the window it really has is 16.0 days at most (30 asked), since what was removed is not all known"
out="$(reader window --days 10 2>&1)"
silent "removal log: with a line unread, no kind is said to have the whole window" "the window it really has is 10 days"
says "removal log: with a line unread, a kind says only how far its oldest record goes back" "(12.0 days back); the oldest record goes back the 10 days asked for, and what was removed since is not all known"
silent "removal log: with a line unread, no kind is said to reach the whole window" "Every kind reaches back"
says "removal log: with a line unread, only what the oldest records show is said" "The oldest record of every kind goes back the 10 days asked for, and what was removed since is not all known"
out="$(script kinds 2>/dev/null)"
says "removal log: a line that cannot be read is said among the bare numbers too" "removal_log_unread=0 removal_log_bad_lines=1"
if locks_out "a removal log that cannot be opened" "$LOG"; then
  out="$(reader window --days 5 2>&1)"
  silent "removal log that cannot be opened: no kind is said to reach the whole window" "Every kind reaches back"
  says "removal log that cannot be opened: said, never taken for no removals" "The removal log at $LOG could not be read"
  out="$(script kinds 2>/dev/null)"
  chmod 600 "$LOG"
  says "removal log that cannot be opened: said among the bare numbers too" "folders_unread=0 removal_log_unread=1"
fi
if locks_out "a rotated removal log that cannot be opened" "$LOG.1"; then
  out="$(script nameless 2>&1)"
  chmod 600 "$LOG.1"
  says "rotated removal log that cannot be opened: a page others read says so" "The removal log could not be read"
  silent "rotated removal log that cannot be opened: and holds no piece of its name" "log.1"
fi
out="$(chmod() { [ "$1" = 000 ] || command chmod "$@"; }; locks_out "an invented case" "$LOG" "$P")"; rc=$?
exits "a user permissions do not stop: the cases that need them are skipped" 1
says "and said to be unmeasured, with which" "SUITE-PART-UNMEASURED an invented case: "
mkdir -p "$WORK/there"
out="$(locks_out "an invented case" "$WORK/there" "$WORK/not-there" 2>&1)"; rc=$?
exits "a fixture path that is not there: the cases that need it are not run as if it were locked" 1
says "a fixture path that is not there: said, with which" "SUITE-PART-UNMEASURED an invented case: "
out="$(ls -ld "$WORK/there")"
says "a fixture path that is not there: the one beside it is not left locked" "drwx"

plant
mkdir -p "$WORK/elsewhere/subagents"
ln -s "$WORK/elsewhere" "$P/-Users-x-linked"
ln -s "$WORK/elsewhere" "$P/-Users-x-proj/77777777-7777-4777-8777-777777777777"
ln -s "$WORK/elsewhere" "$P/-Users-x-proj/$OWN1/tool-results/other"
out="$(reader paths --days 10 2>&1)"; rc=$?
exits "a linked project or session folder: the command gives nothing to count" 1
says "a linked project or session folder: said, with why" "2 folders of records could not be read (2 of them links, which are never followed)"
says "a linked project folder: named" "$P/-Users-x-linked"
says "a linked session folder: named" "$P/-Users-x-proj/77777777-7777-4777-8777-777777777777"
silent "a link deeper in a session's folder is no folder of records" "tool-results/other"
out="$(script nameless 2>&1)"
says "a linked folder, on a page others read: counted" "2 of them links"
silent "a linked folder, on a page others read: not named" "-Users-x-linked"
mkdir -p "$P/-Users-x-shut"
if locks_out "why a folder that is not a link was not read" "$P/-Users-x-shut"; then
  out="$(python3 -I -B "$WORK/why.py" "$DIR/lib" "$NOW" "$P/-Users-x-linked" "$P/-Users-x-shut" "$P" 2>&1)"
  chmod 755 "$P/-Users-x-shut"
  same "why a folder was not read: a link, one that cannot be listed with the reason given, and one that can be by now" \
    "folder is a link, which is never followed;folder cannot be listed: Permission denied;folder could not be listed" \
    "$(printf '%s' "$out" | tr '\n' ';')"
fi

plant
out="$(script kinds 2>"$WORK/said")"
says "import: the transcripts, and the two halves of them" "all 5 agents 2 sessions 3"
says "import: the files by kind" "own=1 agent=3 run=2"
says "import: the transcripts older than the window, for a count that says how many it passed over" "older $OWN2.jsonl"
says "import: the reach of each kind as bare numbers, for a line only numbers may stand on" "fields own_days=29.0 agent_days=13.0 run_days=12.0 folders_unread=0 removal_log_unread=0 removal_log_bad_lines=0"
out="$(cat "$WORK/said")"
says "import: the windows are stated with nothing asked for" "agent records: 2 transcripts in the window"
out="$(script since 2>"$WORK/said")"
says "import: a since in place of days" "Window asked for: 5 days"
same "import: a caller that prints the statement itself has it printed once" "" "$(cat "$WORK/said")"
out="$(script missing "$WORK/not-there" 2>&1)"; rc=$?
exits "import: a folder that is not there raises, never an empty count" 1
says "import: and says which folder" "there is no records folder at $WORK/not-there"

if locks_out "a project folder that cannot be listed" "$P/-Users-x-proj--claude-worktrees-w1"; then
  out="$(reader paths --days 30 2>&1)"; rc=$?
  exits "unreadable folder, command line: exits 1" 1
  says "unreadable folder, command line: says so" "could not be read"
  says "unreadable folder, command line: names it" "-Users-x-proj--claude-worktrees-w1"
  silent "unreadable folder, command line: prints no path" "$OWN1"
  out="$(script kinds 2>&1)"
  says "unreadable folder, import: handed to the caller" "unread 1"
  says "unreadable folder, import: among the bare numbers too" "folders_unread=1"
  says "unreadable folder, import: the statement says what is missing" "1 folder of records could not be read"
  out="$(script nameless 2>&1)"
  chmod 755 "$P/-Users-x-proj--claude-worktrees-w1"
  says "a statement for a page others read: says what is missing" "1 folder of records could not be read"
  says "a statement for a page others read: and how far back each kind reaches" "agent records: 2 transcripts in the window; the oldest record was last written "
  silent "a statement for a page others read: names no folder" "$WORK"
  silent "a statement for a page others read: nor a project" "-Users-x-proj"
fi
rec "$P/-Users-x-proj/another-shape/subagents/agent-a9.jsonl" 1
if locks_out "the folder of a session under a name no session has today, when it cannot be listed" "$P/-Users-x-proj/another-shape"; then
  out="$(reader paths --days 30 2>&1)"; rc=$?
  chmod 755 "$P/-Users-x-proj/another-shape"
  exits "unreadable folder of a session under a name no session has today: exits 1" 1
  says "unreadable folder of a session under a name no session has today: named" "$P/-Users-x-proj/another-shape"
fi
if locks_out "a memory folder that cannot be listed" "$P/-Users-x-proj/memory"; then
  out="$(reader paths --days 30 2>&1)"; rc=$?
  chmod 755 "$P/-Users-x-proj/memory"
  exits "an unreadable memory folder holds no record, so the count goes on" 0
fi
rm -rf "$H"; mkdir -p "$H"; ln -s "$WORK" "$P"
out="$(reader window --days 5 2>&1)"; rc=$?
exits "a records folder that is a link: exits 1" 1
says "a records folder that is a link: says it is not followed" "a link is never followed"
rm -f "$P"
out="$(reader window --days 5 2>&1)"; rc=$?
exits "no records folder: exits 1" 1
says "no records folder: says so" "no records folder"

plant
bad() {
  out="$(reader paths "$@" 2>&1)"; rc=$?
  exits "a call it cannot read ($*): exits 2" 2
  silent "a call it cannot read ($*): no traceback" "Traceback"
  silent "a call it cannot read ($*): no path" "$OWN1"
}
bad --days 0
bad --days nan
bad --days inf
bad --days x
bad --kinds own,every
bad --only some
bad --what 1
out="$(CLAUDE_HOME="$H" python3 -I -B "$READER" paths --days 5 --now 1e300 2>&1)"; rc=$?
exits "a time no clock can show: exits 2" 2
out="$(CLAUDE_HOME="$H" python3 -I -B "$READER" paths --days 2>&1)"; rc=$?
exits "an option with no value: exits 2" 2

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
