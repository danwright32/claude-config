#!/usr/bin/env bash
# Suite for lib/session_record.py: which file is the record of the session a hook's call belongs
# to, reading it as it grows, the one bounded wait for a call's line (claude-config#4585), and
# whether a record that does not hold a call has stopped being written (claude-config#4653).
#
# Every wait here is the library's own sleep handed in as a function that records the wait and,
# where the case needs it, writes the line being waited for, so no case waits for real.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-session-record.XXXXXX")"
case "${WORK%/}" in
  ''|/|"${HOME%/}")
    echo "FAIL: $(basename "$0"): refusing to run: the throwaway directory came back as '$WORK'."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1 ;;
esac
trap 'rm -rf "$WORK"' EXIT

# SESSION_RECORD_UNDER_TEST names another copy of the library, for seeing a case fail on a copy
# changed by hand.
LIB="${SESSION_RECORD_UNDER_TEST:-$DIR/lib/session_record.py}"
if [ ! -f "$LIB" ]; then
  echo "FAIL: $LIB is missing, so there is no shared reader to test."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

cat > "$WORK/cases.py" <<'PY'
import importlib.util, json, os, sys

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("session_record", sys.argv[1])
sr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sr)
WORK = sys.argv[2]
SID = "0f9d2c1e-5a4b-4c3d-9e8f-7a6b5c4d3e2f"
OTHER = "7b1e4d2a-9c3f-4e5d-8a6b-1f2e3d4c5b6a"
CALL = "toolu_01ownCallBeingJudged"
passed = failed = 0


def check(name, got, want=True):
    global passed, failed
    if got == want:
        passed += 1
    else:
        failed += 1
        print("FAIL: %s (expected %r, got %r)" % (name, want, got))


def raised(kind, act):
    """The message of the kind of error act raises, or None where it raises none."""
    try:
        act()
    except kind as err:
        return str(err) or type(err).__name__
    return None


def answer(act):
    """What act answers, or the error it raises as words, so a case that raises fails by name."""
    try:
        return act()
    except Exception as err:
        return "%s: %s" % (type(err).__name__, err)


def line(session=SID, **more):
    entry = {"type": "user", "sessionId": session, "message": {"role": "user", "content": "go"}}
    entry.update(more)
    return json.dumps(entry, separators=(",", ":")) + "\n"


def call_line(call=CALL, session=SID, name="Bash"):
    return line(session, type="assistant", message={"role": "assistant", "content": [
        {"type": "tool_use", "id": call, "name": name, "input": {"command": "gh pr create --fill"}}]})


def new(name, text="", session=SID):
    folder = os.path.join(WORK, name)
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, session + ".jsonl")
    with open(path, "w") as handle:
        handle.write(text)
    return path


def add(path, text):
    with open(path, "a") as handle:
        handle.write(text)


# ---- named(): the payload's path and session, checked one against the other ----
good = new("named", line())
check("named: a transcript named for the session is taken", sr.named({"transcript_path": good, "session_id": SID}), (good, SID))
why = raised(sr.NotTied, lambda: sr.named({"session_id": SID}))
check("named: no transcript is not tied", why, "the hook payload names no transcript")
why = raised(sr.NotTied, lambda: sr.named({"transcript_path": good})) or ""
check("named: no session id is not tied", "carries no session_id" in why)
check("named: and the refusal names the transcript", good in why)
why = raised(sr.NotTied, lambda: sr.named({"transcript_path": good, "session_id": OTHER})) or ""
check("named: a file named for another session is not tied", "is not named for the session it gives (%s)" % OTHER in why)
for odd in (7, None, "", [good], {"a": 1}):
    check("named: a transcript_path of %r is no transcript" % (odd,),
          raised(sr.NotTied, lambda: sr.named({"transcript_path": odd, "session_id": SID})), "the hook payload names no transcript")
    check("named: a session_id of %r is no session id" % (odd,),
          "carries no session_id" in (raised(sr.NotTied, lambda: sr.named({"transcript_path": good, "session_id": odd})) or ""))

# ---- Record: tied by a line that carries the session's id as its sessionId ----
record = sr.Record(good, SID)
record.read()
check("tied: a line carrying the session's id ties the record", record.tied)
check("tied: and must_be_tied says nothing", raised(sr.NotTied, record.must_be_tied), None)
prose = new("prose", line(OTHER, note="the session %s is only named here" % SID))
record = sr.Record(prose, SID)
record.read()
check("tied: the id in a line's words alone does not tie it", record.tied, False)
why = raised(sr.NotTied, record.must_be_tied) or ""
check("tied: and must_be_tied says no line of the session", "holds no line of the session %s" % SID in why)
empty = new("empty")
record = sr.Record(empty, SID)
record.read()
check("tied: an empty file is not tied", record.tied, False)
broken = new("broken", '{"sessionId":"%s"\n' % SID + "not json at all\n")
record = sr.Record(broken, SID)
record.read()
check("tied: a line that will not parse ties nothing", record.tied, False)
by_hand = sr.Record(good)
by_hand.read()
check("tied: a record named by hand, with no session, is tied to none", by_hand.tied, False)
check("read: a record that is not there raises OSError", raised(OSError, lambda: sr.Record(os.path.join(WORK, "none", SID + ".jsonl"), SID).read()) is not None)

# ---- Record.read(): whole lines, each handed once, as the file grows ----
grows = new("grows", line() + line()[:-1])
seen = []
record = sr.Record(grows, SID)
record.read(lambda number, raw: seen.append(number), last=False)
check("read: a last line still being written is left for the next read", seen, [1])
add(grows, "\n" + line())
record.read(lambda number, raw: seen.append(number), last=False)
check("read: and handed once it is whole, with what came after, each line once", seen, [1, 2, 3])
record.read(lambda number, raw: seen.append(number))
check("read: nothing added hands nothing again", seen, [1, 2, 3])
add(grows, line()[:-1])
record.read(lambda number, raw: seen.append(number))
check("read: on the last read a line still being written is handed as it stands", seen, [1, 2, 3, 4])

# ---- read_to_call(): the one bounded wait for the call's line ----
def waits():
    made = []
    return made, made.append


there = new("there", line() + call_line())
made, sleep = waits()
check("call: a record that holds the call is read up to it", sr.read_to_call(sr.Record(there, SID, CALL), sleep=sleep))
check("call: with no wait at all", made, [])

late = new("late", line())
made = []
fed = []


def writes_on_second(wait):
    made.append(wait)
    if len(made) == 2:
        add(late, call_line("toolu_01reviewerStartedBefore", name="Agent") + call_line())


record = sr.Record(late, SID, CALL)
check("call: a call written while it is waited for is read up to",
      sr.read_to_call(record, lambda number, raw: fed.append(raw), sleep=writes_on_second))
check("call: after the waits it took and no more", made, list(sr.WAITS[:2]))
check("call: and the call written just before it was handed to the reader", any(b"toolu_01reviewerStartedBefore" in raw for raw in fed))
check("call: every line was handed once", len(fed), 3)

never = new("never", line())
made, sleep = waits()
record = sr.Record(never, SID, CALL)
check("call: a call never written is answered False, and nothing is raised", answer(lambda: sr.read_to_call(record, sleep=sleep)), False)
check("call: after every wait, each once", made, list(sr.WAITS))
check("call: and the record is still the session's", record.tied)
# The waits cover the latest a call was measured to arrive while its hook still ran, 1.118 s
# (measured 2026-12-07).
check("call: the waits add up to more than the latest arrival measured while a hook ran", sum(sr.WAITS) > 1.118)
check("call: and to less than the two seconds a person would feel on every opening", sum(sr.WAITS) < 2)

forged = new("forged", line(OTHER) + call_line(session=OTHER))
made, sleep = waits()
why = raised(sr.NotTied, lambda: sr.read_to_call(sr.Record(forged, SID, CALL), sleep=sleep)) or ""
check("call: a record that holds the call and no line of the session is not tied", "holds no line of the session" in why)
made, sleep = waits()
why = raised(sr.NotTied, lambda: sr.read_to_call(sr.Record(empty, SID, CALL), sleep=sleep)) or ""
check("call: an empty record is not tied, whatever was waited", "holds no line of the session" in why)

# ---- a subagent's call is looked for in the agent's own record ----
main = new("agent", line())
own = os.path.join(main[:-len(".jsonl")], "subagents")
os.makedirs(os.path.join(own, "group-a"))
check("agent: the agent's record is looked for beside the session's",
      sr.agent_records(main, "zz9"), [os.path.join(own, "agent-zz9.jsonl")])
made, sleep = waits()
check("agent: a call in no record of the agent is answered False",
      answer(lambda: sr.read_to_call(sr.Record(main, SID, CALL, "zz9"), sleep=sleep)), False)
check("agent: after every wait", made, list(sr.WAITS))
with open(os.path.join(own, "group-a", "agent-zz9.jsonl"), "w") as handle:
    handle.write(call_line())
made, sleep = waits()
check("agent: a call in the agent's record under a group folder is found", sr.read_to_call(sr.Record(main, SID, CALL, "zz9"), sleep=sleep))
check("agent: with no wait", made, [])
check("agent: and in a group folder under it",
      sr.agent_records(main, "zz9"), [os.path.join(own, "agent-zz9.jsonl"), os.path.join(own, "group-a", "agent-zz9.jsonl")])
made, sleep = waits()
check("agent: the session's own record holding the id does not stand for the agent's",
      answer(lambda: sr.read_to_call(sr.Record(new("agent2", line() + call_line()), SID, CALL, "zz9"), sleep=sleep)), False)
os.makedirs(os.path.join(own, "agent-dir.jsonl"))
check("agent: an agent's record that cannot be opened raises OSError, since it may hold the call",
      raised(OSError, lambda: sr.read_to_call(sr.Record(main, SID, CALL, "dir"), sleep=lambda wait: None)) is not None)

# ---- call_block(): the call's own words, never waited for ----
block = sr.call_block(there, SID, CALL)
check("block: the call's block is answered as the record holds it", (block or {}).get("input"), {"command": "gh pr create --fill"})
check("block: a record that does not hold the call answers None", sr.call_block(good, SID, CALL), None)
check("block: a call on another session's line answers None", sr.call_block(forged, SID, CALL), None)
check("block: the id in a line's words alone answers None", sr.call_block(new("words", line(note=CALL)), SID, CALL), None)
check("block: a record that is not there raises OSError", raised(OSError, lambda: sr.call_block(os.path.join(WORK, "none", "x.jsonl"), SID, CALL)) is not None)

# ---- newest_message() and stopped_since(): a record Claude Code has stopped writing calls to ----
T0 = 1796000000.0   # the moment the newest line of the conversation was written, in every case here


def at(seconds):
    import datetime
    return datetime.datetime.fromtimestamp(seconds, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def meta(kind, **more):
    """A line that is no line of the conversation, as Claude Code writes them between and after."""
    entry = {"type": kind, "sessionId": SID}
    entry.update(more)
    return json.dumps(entry, separators=(",", ":")) + "\n"


def told(act):
    return hasattr(sr, "newest_message") and hasattr(sr, "stopped_since") and act()


TAIL = (meta("last-prompt", lastPrompt="open it") + meta("custom-title", customTitle="Sync fix") + meta("cost-state")
        + meta("attachment", timestamp=at(T0 + 9000), attachment={"type": "hook_success"})
        + meta("api-request", timestamp=at(T0 + 9001)))
old = new("stopped", line(timestamp=at(T0 - 500)) + line(type="assistant", timestamp=at(T0), message={"role": "assistant", "content": [
    {"type": "tool_use", "id": "toolu_last", "name": "Bash", "input": {"command": "ls"}}]}) + TAIL)
check("newest: the last line of the conversation is the newest, whatever was written after it",
      told(lambda: sr.newest_message(old)), (at(T0), T0))
check("newest: a block smaller than a line reads the same", told(lambda: sr.newest_message(old, block=7)), (at(T0), T0))
nested = new("nested", line(timestamp=at(T0)) + meta("progress", timestamp=at(T0 + 60), data={"message": {"type": "assistant", "timestamp": at(T0 + 60)}})
             + meta("system", timestamp=at(T0 + 61), content='{"type":"user","timestamp":"%s"}' % at(T0 + 61)))
check("newest: a line of another type that holds a message inside it is no line of the conversation",
      told(lambda: sr.newest_message(nested)), (at(T0), T0))
check("newest: a line with no timestamp, or one that is no time, is passed over for the one before",
      told(lambda: sr.newest_message(new("unstamped", line(timestamp=at(T0)) + line() + line(timestamp="yesterday") + line(timestamp=7)))), (at(T0), T0))
check("newest: a last line still being written is passed over",
      told(lambda: sr.newest_message(new("partial", line(timestamp=at(T0)) + line(timestamp=at(T0 + 5))[:-9]))), (at(T0), T0))
check("newest: a last line written whole with no line break after it is read",
      told(lambda: sr.newest_message(new("whole", line(timestamp=at(T0 - 5)) + line(timestamp=at(T0)).rstrip("\n")))), (at(T0), T0))
check("newest: a record with no line of the conversation answers None", told(lambda: sr.newest_message(new("none-yet", TAIL)) is None))
check("newest: an empty record answers None", told(lambda: sr.newest_message(new("empty-newest")) is None))
check("newest: a record that is not there raises OSError",
      told(lambda: raised(OSError, lambda: sr.newest_message(os.path.join(WORK, "none", "x.jsonl"))) is not None))
after = getattr(sr, "STALLED_AFTER", None)
check("stopped: the margin is a number of seconds", isinstance(after, int) and after > 0)
after = after if isinstance(after, int) else 1
check("stopped: a newest line older than the margin is a record that has stopped, with the line's time and its age",
      told(lambda: sr.stopped_since(old, now=T0 + after + 1)), (at(T0), float(after + 1)))
check("stopped: a newest line just inside the margin is a record that is only behind", told(lambda: sr.stopped_since(old, now=T0 + after - 1) is None))
check("stopped: at the margin itself it is only behind", told(lambda: sr.stopped_since(old, now=T0 + after) is None))
check("stopped: a newest line stamped after now is only behind", told(lambda: sr.stopped_since(old, now=T0 - 3600) is None))
for endless in (float("inf"), float("-inf"), float("nan")):
    check("stopped: a now of %r is no moment, and says nothing" % endless, told(lambda: sr.stopped_since(old, now=endless) is None))
check("stopped: a margin handed in is the one used", told(lambda: sr.stopped_since(old, now=T0 + 61, after=60)), (at(T0), 61.0))
check("stopped: a record with no line of the conversation is never called stopped",
      told(lambda: sr.stopped_since(new("none-yet-2", TAIL), now=T0 + 10 * after) is None))
check("stopped: with no now handed in the clock is asked", told(lambda: sr.stopped_since(old) is not None))

# ---- waited(): the wait itself ----
asked = []
made, sleep = waits()
check("waited: seen coming true ends the wait with True",
      sr.waited(lambda last: asked.append(last) or len(asked) == 2, (0, 0.5, 1, 2), sleep))
check("waited: a turn of 0 is asked at once, and the later turns are not reached", made, [0.5])
asked = []
made, sleep = waits()
check("waited: seen never coming true ends with False", sr.waited(lambda last: asked.append(last), (0, 0.5, 1), sleep), False)
check("waited: after each wait once", made, [0.5, 1])
check("waited: and only the final asking is told it is the last", asked, [False, False, True])
check("waited: with no turns nothing is asked", sr.waited(lambda last: asked.append("asked"), (), sleep), False)
check("waited: nor recorded as asked", "asked" in asked, False)

print("SUITE-RESULT passed=%d failed=%d" % (passed, failed))
sys.exit(1 if failed else 0)
PY
out="$(python3 "$WORK/cases.py" "$LIB" "$WORK/records")"; rc=$?
printf '%s\n' "$out"
# A run that died before its tally (a syntax error, a crash in a case) is a failure, never a pass
# with nothing counted.
case "$out" in
  *"SUITE-RESULT passed="*) exit "$rc" ;;
esac
echo "FAIL: the cases ended with exit $rc before printing a tally"
printf 'SUITE-RESULT passed=0 failed=1\n'
exit 1
