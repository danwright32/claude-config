#!/usr/bin/env bash
# Tests for the check that says which processes an agent's commands left running
# (claude-config#3561): bash-shell-mark.sh, lib/agent-leftovers.py and agent-leftovers-gate.sh.
#
# On 2026-11-24 a builder agent's harness started several thousand generated commands with no time
# limit. 19 never ended, the agent handed back, and the 19 shells ran on with no parent for about 90
# minutes. Nothing said so: the job watcher holds an agent's stop only for background work it knows
# of, and these were children of a foreground command that had already returned.
#
# A suite never leaves a real stray process behind, so every process table here is a stand in: a
# file in the shape `ps -axo pid=,ppid=,pgid=,lstart=,command=` prints, handed to the reader through
# AGENT_LEFTOVERS_PS. The one thing run for real is the marker line itself, in bash and in zsh, since
# what it writes and how it fails are properties of those shells (measured 2026-11-25).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MARK="$DIR/bash-shell-mark.sh"
GATE="$DIR/agent-leftovers-gate.sh"
READER="$DIR/lib/agent-leftovers.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
has() { # has <description> <text> <ERE>
  if grep -Eq -- "$3" <<< "$2"; then check "$1" ok; else check "$1" "wanted /$3/ in: ${2:0:400}"; fi
}
lacks() { # lacks <description> <text> <ERE>
  if grep -Eq -- "$3" <<< "$2"; then check "$1" "found /$3/ in: ${2:0:400}"; else check "$1" ok; fi
}
. "$DIR/lib/hook-notice.sh" 2>/dev/null || true
said() { # said <description> <stdout> <ERE>: one JSON object whose systemMessage says it
  local why; why="$(hook_notice_verdict "$2" "$3" 2>&1)"
  if [ -z "$why" ]; then check "$1" ok; else check "$1" "$why"; fi
}
silent() { # silent <description> <text>
  if [ -z "$(printf '%s' "$2" | tr -d '[:space:]')" ]; then check "$1" ok; else check "$1" "it said: ${2:0:300}"; fi
}

ROOT="$WORK/marks"
SPOOL="$WORK/spool"
for s in sess-one sess-two sess-other sess-say sess-nl sess-garbage sess-unrecorded sess-night-unrecorded; do
  mkdir -p "$WORK/scratch-tmp/claude-501/project/$s"
done
export AGENT_SCRATCH_TMP="$WORK/scratch-tmp/claude-501" AGENT_SCRATCH_STATE="$WORK/scratch-state"
printf '#!/bin/sh\nexit 0\n' > "$WORK/disk-ok"; chmod +x "$WORK/disk-ok"
export AGENT_SCRATCH_FREE_SPACE_CHECK="$WORK/disk-ok"
SESSION="sess-one"
NOW=1795620000   # a fixed instant: every time below is this plus or minus seconds
# The world a case stands in: fixture <name> then lines on stdin, each one of
#   proc <pid> <ppid> <pgid> <started, seconds from NOW> <command...>
#   mark <session> <pid> <made, seconds from NOW> [command...]   a shell that recorded itself: with a
#        command, its marker holds the start string of a Bash tool shell running that command; with
#        none it is empty, as a time limit runner's is and as every shell's was before commands
#        were recorded
#   raw  <session> <pid> <made> <text...>                  a marker holding that text and nothing else
#   bash <agent file> <tool id> <began> <ended or -> <command...>   a Bash call in a transcript
#   hook <agent file> <tool id> <at> <command...>          a hook rewrote that call to this command
fixture() {
  local name="$1"
  mkdir -p "$WORK/$name"
  python3 -c '
import json, os, sys, time
out, root, now = sys.argv[1], sys.argv[2], int(sys.argv[3])
iso = lambda t: time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(t)) + ".%03dZ" % int((t % 1) * 1000)
# The shape of a start string a real Bash tool shell recorded (Claude Code 2.1.337, zsh): the
# snapshot, the env file lines, the options, then the command as one quoted word after eval.
START = ("source /a-home/.claude/shell-snapshots/snapshot-zsh-1796443211867-ygiq4m.sh 2>/dev/null || true"
         " && export PATH=\"/a-home/.claude/hooks/bin:$PATH\"\n"
         "{ \\builtin printf \x27%%s\x27 \"${ZSH_EXECUTION_STRING-}${BASH_EXECUTION_STRING-}\" >| \x27/marks/sess/\x27$$; } 2>/dev/null\n"
         ": && \\builtin setopt NO_EXTENDED_GLOB NO_BARE_GLOB_QUAL NO_BRACE_CCL NO_MAGIC_EQUAL_SUBST NO_RC_QUOTES NO_EQUALS 2>/dev/null || true"
         " && { \\builtin unalias -- \x27which\x27; \\builtin unset -f -- \x27which\x27; } >/dev/null 2>&1 || true"
         " && eval %s < /dev/null && pwd -P >| /tmp/claude-5828-cwd")
quoted = lambda c: "\x27" + c.replace("\x27", "\x27\"\x27\"\x27") + "\x27"
table, scripts, environs, programs = [], {}, {}, {}
for line in sys.stdin:
    w = line.split()
    if not w:
        continue
    if w[0] == "proc":
        started = time.strftime("%a %b %e %H:%M:%S %Y", time.localtime(now + float(w[4])))
        table.append("%5s %5s %5s %s %s" % (w[1], w[2], w[3], started, " ".join(w[5:])))
    elif w[0] == "env":
        environs[w[1]] = w[2:]
    elif w[0] == "program":
        programs[w[1]] = " ".join(w[2:])
    elif w[0] in ("mark", "raw"):
        d =os.path.join(root, w[1])
        os.makedirs(d, exist_ok=True)
        p = os.path.join(d, w[2])
        text = " ".join(w[4:])
        with open(p, "w", encoding="utf-8", errors="replace") as f:
            f.write(START % quoted(text) if text and w[0] == "mark" else text)
        os.utime(p, (now + float(w[3]), now + float(w[3])))
    elif w[0] == "bash":
        rows = scripts.setdefault(w[1], [])
        rows.append({"type": "assistant", "timestamp": iso(now + float(w[3])), "message": {"content": [
            {"type": "tool_use", "id": w[2], "name": "Bash", "input": {"command": " ".join(w[5:])}}]}})
        if w[4] != "-":
            rows.append({"type": "user", "timestamp": iso(now + float(w[4])), "message": {"content": [
                {"type": "tool_result", "tool_use_id": w[2], "content": "ok"}]}})
    elif w[0] == "hook":
        said = json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": {
            "command": " ".join(w[4:]), "description": "x"}}}, indent=2)
        scripts.setdefault(w[1], []).append({"type": "attachment", "timestamp": iso(now + float(w[3])), "attachment": {
            "type": "hook_success", "hookName": "PreToolUse:Bash", "toolUseID": w[2], "hookEvent": "PreToolUse",
            "content": "", "stdout": said, "stderr": "", "exitCode": 0, "command": "command hook 1", "durationMs": 249}})
open(os.path.join(out, "ps.txt"), "w").write("\n".join(table) + "\n")
json.dump(environs, open(os.path.join(out, "ps.txt.environ"), "w"))
json.dump(programs, open(os.path.join(out, "ps.txt.programs"), "w"))
for name, rows in scripts.items():
    with open(os.path.join(out, name), "w") as f:
        f.write("not json at all\n[1, 2]\n")   # lines of another shape are skipped, never fatal
        for r in rows:
            f.write(json.dumps(r) + "\n")
' "$WORK/$name" "$ROOT" "$NOW"
}
# gate <fixture> <event> <agent> [report]: runs the real gate on a hook payload; sets OUT, ERR, RC.
gate() {
  local name="$1" event="$2" agent="$3" report="${4-}" payload
  payload="$(python3 -c '
import json, sys
name, event, agent, report, session, work = sys.argv[1:7]
p = {"session_id": session, "hook_event_name": event, "agent_id": agent, "cwd": work,
     "transcript_path": work + "/parent.jsonl", "agent_transcript_path": work + "/" + name + "/" + agent + ".jsonl"}
if event == "PreToolUse":
    p["tool_name"] = "SubagentHandback"; p["tool_input"] = {"message": report}
print(json.dumps(p))' "$name" "$event" "$agent" "$report" "${GATE_SESSION:-$SESSION}" "$WORK")"
  if [ -n "${GATE_WALL_AHEAD+set}" ]; then
    OUT="$(printf '%s' "$payload" | env -u AGENT_LEFTOVERS_PS HOME="$WORK/home" AGENT_LEFTOVERS_ROOT="$ROOT" \
      PATH="$WORK/psbin:$PATH" STAND_IN_PS_TABLE="$WORK/$name/ps.txt" OS_CLOCK_NOW="${GATE_SYSTEM_CLOCK-$((NOW + 600))}" \
      AGENT_LEFTOVERS_NOW="$((NOW + GATE_WALL_AHEAD + 600))" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" \
      CLAUDE_SLEEP_RECORD="${GATE_SLEEP-$WORK/no-sleep-record.json}" bash "$GATE" 2>"$WORK/err")"; RC=$?
    ERR="$(cat "$WORK/err")"
    return
  fi
  OUT="$(printf '%s' "$payload" | env HOME="$WORK/home" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="${GATE_PS-$WORK/$name/ps.txt}" \
    AGENT_LEFTOVERS_NOW="$((NOW + 600))" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" \
    CLAUDE_SLEEP_RECORD="${GATE_SLEEP-$WORK/no-sleep-record.json}" bash "$GATE" 2>"$WORK/err")"; RC=$?
  ERR="$(cat "$WORK/err")"
}
spooled() { cat "$SPOOL"/*.jsonl 2>/dev/null || true; }
accepted() {
  printf '%s\n' '{"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "h1", "name": "SubagentHandback", "input": {"message": "Done."}}]}}' \
    '{"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": "h1", "content": "{\"success\":true}"}]}}' >> "$WORK/$1/$2.jsonl"
}

for f in "$MARK" "$GATE" "$READER"; do
  [ -f "$f" ] && check "${f##*/} exists" ok || check "${f##*/} exists" "missing: the leftover process check is not built"
done

echo "the marker line: every Bash tool shell records its own process id"
ENVF="$WORK/envfile"; : > "$ENVF"
sout="$(printf '{"session_id":"%s","hook_event_name":"SessionStart"}' "$SESSION" | env CLAUDE_ENV_FILE="$ENVF" AGENT_LEFTOVERS_ROOT="$ROOT" bash "$MARK" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && check "the SessionStart hook exits 0" ok || check "the SessionStart hook exits 0" "rc=$rc: $sout"
[ "$(wc -l < "$ENVF" | tr -d ' ')" = 1 ] && check "it writes one line into the session's env file" ok || check "it writes one line into the session's env file" "$(cat "$ENVF")"
[ -d "$ROOT/$SESSION" ] && check "and makes the session's marker folder" ok || check "and makes the session's marker folder" "no $ROOT/$SESSION"
printf '{"session_id":"%s","hook_event_name":"SessionStart"}' "$SESSION" | env CLAUDE_ENV_FILE="$ENVF" AGENT_LEFTOVERS_ROOT="$ROOT" bash "$MARK" >/dev/null 2>&1
[ "$(wc -l < "$ENVF" | tr -d ' ')" = 1 ] && check "a second SessionStart of the same session adds no second copy of the line" ok || check "a second SessionStart of the same session adds no second copy of the line" "$(wc -l < "$ENVF") lines"
for sh in /bin/bash /bin/zsh; do
  [ -x "$sh" ] || { echo "SUITE-PART-UNMEASURED the marker line in $sh, because $sh is not on this machine"; continue; }
  # As Claude Code runs it: the env file's lines, then a line that starts a new list, then the
  # command as one quoted word after eval, then the line that records the working folder.
  whole="set -o noclobber
$(cat "$ENVF")
: && eval 'echo \"it'\"'\"'s ran as \$\$\"' < /dev/null && pwd -P >| $WORK/cwd-of-$$"
  got="$("$sh" -c "$whole" 2>&1)"
  pid="${got##*ran as }"
  has "$sh: the command after the line still runs, and the line prints nothing" "$got" '^it.s ran as [0-9]+$'
  [ -e "$ROOT/$SESSION/$pid" ] && check "$sh: the shell left a marker named for its own process id" ok || check "$sh: the shell left a marker named for its own process id" "no $ROOT/$SESSION/$pid; got: $got"
  [ "$(cat "$ROOT/$SESSION/$pid" 2>/dev/null)" = "$whole" ] && check "$sh: the marker holds the string the shell was started with, whole" ok \
    || check "$sh: the marker holds the string the shell was started with, whole" "it holds: $(head -c 300 "$ROOT/$SESSION/$pid" 2>/dev/null)"
  ran="$(python3 "$READER" ran "$ROOT/$SESSION/$pid" 2>&1)"
  [ "$ran" = "echo \"it's ran as \$\$\"" ] && check "$sh: and the reader reads the command back from it, quotes and all" ok \
    || check "$sh: and the reader reads the command back from it, quotes and all" "it read: $ran"
done
# Each marker holds a command, so a marker folder that was already there, open to others, is closed.
mkdir -p "$ROOT/sess-loose"; chmod 755 "$ROOT/sess-loose"
printf '{"session_id":"sess-loose","hook_event_name":"SessionStart"}' | env CLAUDE_ENV_FILE="$WORK/envfile-loose" AGENT_LEFTOVERS_ROOT="$ROOT" bash "$MARK" >/dev/null 2>&1
mode="$(python3 -c 'import os, sys; print("%o" % (os.stat(sys.argv[1]).st_mode & 0o777))' "$ROOT/sess-loose")"
[ "$mode" = 700 ] && check "a marker folder already there and open to others is kept to this user alone" ok || check "a marker folder already there and open to others is kept to this user alone" "mode $mode"
# A session open when commands began to be recorded has the older line, which made an empty file,
# and gets this one after it at its next SessionStart.
ENVO="$WORK/envfile-older"
printf "{ : >| '%s/'\$\$; } 2>/dev/null\n" "$ROOT/$SESSION" > "$ENVO"
printf '{"session_id":"%s","hook_event_name":"SessionStart"}' "$SESSION" | env CLAUDE_ENV_FILE="$ENVO" AGENT_LEFTOVERS_ROOT="$ROOT" bash "$MARK" >/dev/null 2>&1
[ "$(wc -l < "$ENVO" | tr -d ' ')" = 2 ] && check "an env file holding the older line gets this one after it" ok || check "an env file holding the older line gets this one after it" "$(cat "$ENVO")"
for sh in /bin/bash /bin/zsh; do
  [ -x "$sh" ] || continue
  got="$("$sh" -c "$(cat "$ENVO")
: && eval 'echo after-both \$\$' < /dev/null" 2>&1)"
  ran="$(python3 "$READER" ran "$ROOT/$SESSION/${got##* }" 2>&1)"
  [ "$ran" = 'echo after-both $$' ] && check "$sh: with both lines the marker still holds the command" ok || check "$sh: with both lines the marker still holds the command" "got: $got; read: $ran"
done
: > "$WORK/empty-marker"
ran="$(python3 "$READER" ran "$WORK/empty-marker" 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && [ -z "$ran" ] && check "the reader reads no command from an empty marker, and says so by its exit" ok \
  || check "the reader reads no command from an empty marker, and says so by its exit" "rc=$rc out=$ran"
mv "$ROOT/$SESSION" "$ROOT/$SESSION.away" 2>/dev/null
for sh in /bin/bash /bin/zsh; do
  [ -x "$sh" ] || continue
  got="$("$sh" -c "$(cat "$ENVF")
: && echo still-runs" 2>&1)"
  [ -s "$ENVF" ] && [ "$got" = "still-runs" ] && check "$sh: with the marker folder gone the line fails in silence and the command still runs" ok || check "$sh: with the marker folder gone the line fails in silence and the command still runs" "$got"
done
rm -rf "$ROOT/$SESSION.away"
sout="$(printf '{"session_id":"%s"}' "$SESSION" | env -u CLAUDE_ENV_FILE AGENT_LEFTOVERS_ROOT="$ROOT" bash "$MARK" 2>&1)"
has "with no env file the hook says shells are not recorded this session" "$sout" 'not recorded'
sout="$(printf '{"session_id":"../../evil"}' | env CLAUDE_ENV_FILE="$WORK/envfile2" AGENT_LEFTOVERS_ROOT="$ROOT" bash "$MARK" 2>&1)"
[ ! -s "$WORK/envfile2" ] && check "a session id that is not a plain name writes no line" ok || check "a session id that is not a plain name writes no line" "$(cat "$WORK/envfile2")"
has "and the hook says so" "$sout" 'not recorded'

echo "the hook and the reader name one marker folder"
mkdir -p "$WORK/tmp"
for suite_run in "" "run 7/x"; do
  want="$(env -u AGENT_LEFTOVERS_ROOT TMPDIR="$WORK/tmp/" CLAUDE_SUITE_RUN_ID="$suite_run" python3 "$READER" dir sess-two 2>&1)"
  : > "$WORK/envfile3"
  printf '{"session_id":"sess-two"}' | env -u AGENT_LEFTOVERS_ROOT TMPDIR="$WORK/tmp/" CLAUDE_SUITE_RUN_ID="$suite_run" CLAUDE_ENV_FILE="$WORK/envfile3" bash "$MARK" >/dev/null 2>&1
  case "$(cat "$WORK/envfile3")" in
    *"'$want/'"*) [ -d "$want" ] && check "with the suite run id '${suite_run}' the line writes into the folder the reader reads" ok || check "with the suite run id '${suite_run}' the line writes into the folder the reader reads" "no folder $want" ;;
    *) check "with the suite run id '${suite_run}' the line writes into the folder the reader reads" "reader: $want; line: $(cat "$WORK/envfile3")" ;;
  esac
done
has "under a suite run the folder is never this Mac's real one" "$want" 'claude-shell-marks-[0-9]+-suite-run7x/sess-two$'

echo "a child that outlives its command is listed for the agent whose command started it"
# Agent a1's Bash call ran from -100 to -90 in shell 7318, which has gone; its children 7322 and 7323
# run on under launchd in the dead shell's group. Another session's shell 8100 left 8101 at the very
# same second, a sibling agent a2's later call left 9001, and a1's own call in shell 7400 still runs.
fixture one <<'EOF'
proc 1 0 1 -99999 /sbin/launchd
proc 2068 727 2068 -5000 claude
proc 7322 1 7318 -99 sleep 240
proc 7323 1 7318 -98 bash -c while-true
proc 8101 1 8100 -99 sleep 999
proc 9001 1 9000 -50 sleep 555
proc 7400 2068 7400 -20 /bin/zsh -c still-running-call
proc 7401 7400 7400 -19 sleep 30
mark sess-one 7318 -99.6 python3 harness.py --all
mark sess-one 9000 -50.5 nohup sleep 555
mark sess-one 7400 -20.2 sleep 30
mark sess-other 8100 -99.5 python3 other-harness.py
bash a1.jsonl t1 -100 -90 python3 harness.py --all
bash a1.jsonl t2 -21 - sleep 30
bash a2.jsonl t3 -51 -49 nohup sleep 555
bash o1.jsonl t9 -100 -90 python3 other-harness.py
EOF
gate one PreToolUse a1 "All done, nothing left running."
[ "$RC" -eq 2 ] && check "the hand back is refused while its children run" ok || check "the hand back is refused while its children run" "rc=$RC out=$OUT err=$ERR"
has "the refusal names the first child's process id" "$ERR" 'pid 7322'
has "and the second's" "$ERR" 'pid 7323'
has "with its command" "$ERR" 'sleep 240'
has "and when it started" "$ERR" 'started [0-9]{1,2}:[0-9]{2}:[0-9]{2} [AP]M ET'
has "and the command of the agent's own that started it" "$ERR" 'harness\.py'
has "it tells the agent how to stop one by its process id" "$ERR" 'kill 7322'
has "and that nothing was stopped for it" "$ERR" '[Nn]othing was stopped'
lacks "a process another session started at the same second is never listed" "$ERR" '8101|sleep 999'
lacks "nor a sibling agent's child" "$ERR" '9001|sleep 555'
lacks "nor the agent's own command that is still running" "$ERR" '7401|7400|sleep 30'
silent "a refusal prints nothing on stdout" "$OUT"
# The control, both ways: the same table read as the other session, by an agent of its own whose
# command ran in that same second. Which session's folder holds the marker is all that differs.
GATE_SESSION="sess-other" gate one PreToolUse o1 "Done."
has "read as the other session, that same table lists the other session's process" "$ERR" 'pid 8101.*sleep 999'
lacks "and none of this session's" "$ERR" '7322|7323|sleep 240'
GATE_SESSION="sess-one" gate one PreToolUse a2 "Done."
has "and the sibling agent's own hand back lists the sibling's child" "$ERR" 'pid 9001.*sleep 555'
lacks "and not the first agent's" "$ERR" '7322|7323'

gate one PreToolUse a1 "Done. I left pid 7322 and pid 7323 running on purpose: they serve the next step."
[ "$RC" -eq 0 ] && [ -f "$GATE" ] && check "a report that names each process id goes through" ok || check "a report that names each process id goes through" "rc=$RC err=$ERR"
silent "in silence, since the report itself tells the orchestrating session" "$OUT$ERR"
gate one SubagentStop a1
silent "and the stop after it says nothing more of processes the report named" "$OUT$ERR"

echo "an agent that neither stops them nor names them is let through, and it is said"
fixture two <<'EOF'
proc 7322 1 7318 -99 sleep 240
mark sess-one 7318 -99.6 python3 harness.py
bash b1.jsonl t1 -100 -90 python3 harness.py
EOF
gate two PreToolUse b1 "Done."; r1=$RC
gate two PreToolUse b1 "Done."; r2=$RC
gate two PreToolUse b1 "Done."; r3=$RC
[ "$r1/$r2/$r3" = "2/2/0" ] && check "refused twice, let through on the third hand back" ok || check "refused twice, let through on the third hand back" "$r1/$r2/$r3"
said "the third says to Dan what the agent left, by process id" "$OUT" 'pid 7322'
has "and spools it for the orchestrating session's review" "$(spooled)" '7322'
accepted two b1
gate two SubagentStop b1
[ -f "$GATE" ] && silent "the stop after it does not say the same processes again" "$OUT$ERR" || check "the stop after it does not say the same processes again" "no gate"
[ -f "$WORK/home/.claude/state/agent-leftovers/agents/$SESSION.b1.json" ] && check "what was said is kept in this Mac's own state folder" ok || check "what was said is kept in this Mac's own state folder" "no file for agent b1 under $WORK/home/.claude/state/agent-leftovers/agents"
[ -z "$(ls -A "$ROOT/$SESSION" | grep -v '^[0-9]*$')" ] && check "and the gate writes nothing into the marker folder, which only a session's shells write" ok || check "and the gate writes nothing into the marker folder, which only a session's shells write" "$(ls -A "$ROOT/$SESSION")"
# A state folder that cannot be written must never become a refusal at every attempt.
mkdir -p "$WORK/rohome/.claude/state"; : > "$WORK/rohome/.claude/state/agent-leftovers"
rogate() { OUT="$(printf '{"session_id":"%s","hook_event_name":"PreToolUse","tool_name":"SubagentHandback","tool_input":{"message":"Done."},"agent_id":"b9","agent_transcript_path":"%s"}' "$SESSION" "$WORK/two/b1.jsonl" \
  | env HOME="$WORK/rohome" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/two/ps.txt" AGENT_LEFTOVERS_NOW="$((NOW + 600))" CLAUDE_ISSUE_SPOOL_DIR="$SPOOL" bash "$GATE" 2>"$WORK/err")"; RC=$?; }
rogate
[ "$RC" -eq 0 ] && check "with nowhere to keep count the hand back is let through, never refused for ever" ok || check "with nowhere to keep count the hand back is let through, never refused for ever" "rc=$RC $(cat "$WORK/err")"
said "and what the agent left is still said" "$OUT" 'pid 7322.*could not keep count'

echo "an agent that ends without handing back: the stop is never refused, and it is said once"
fixture three <<'EOF'
proc 7322 1 7318 -99 sleep 240
mark sess-one 7318 -99.6 python3 harness.py
bash c1.jsonl t1 -100 -90 python3 harness.py
EOF
gate three SubagentStop c1
[ "$RC" -eq 0 ] && check "the stop goes ahead" ok || check "the stop goes ahead" "rc=$RC err=$ERR"
said "and says what the agent left" "$OUT" 'pid 7322.*sleep 240'
gate three SubagentStop c1
[ -f "$GATE" ] && silent "a second stop of the same agent does not repeat it" "$OUT$ERR" || check "a second stop of the same agent does not repeat it" "no gate"

echo "nothing left running is silence"
fixture clean <<'EOF'
proc 2068 727 2068 -5000 claude
proc 8101 1 8100 -99 sleep 999
mark sess-one 7318 -99.6 make test
bash d1.jsonl t1 -100 -90 make test
EOF
gate clean PreToolUse d1 "Done."
[ "$RC" -eq 0 ] && check "a clean agent's hand back goes through" ok || check "a clean agent's hand back goes through" "rc=$RC err=$ERR"
silent "and nothing is said" "$OUT$ERR"
out="$(printf '{"session_id":"%s","hook_event_name":"PreToolUse","tool_name":"SubagentHandback","tool_input":{"message":"x"}}' "$SESSION" | env AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/one/ps.txt" bash "$GATE" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && silent "a call that is not from an agent is passed in silence" "$out" || check "a call that is not from an agent is passed in silence" "rc=$rc $out"

echo "a process id used again is not taken for the shell that had it before"
# Shell 7318 of agent e1 ran and ended clean; much later something else's shell got the same number
# and left a child. Its child started long after the agent's call ended, so it is not the agent's.
fixture reuse <<'EOF'
proc 7999 1 7318 -10 sleep 777
mark sess-one 7318 -99.6 make test
bash e1.jsonl t1 -100 -90 make test
EOF
gate reuse PreToolUse e1 "Done."
[ "$RC" -eq 0 ] && check "the hand back is not refused over it" ok || check "the hand back is not refused over it" "rc=$RC err=$ERR"
said "it is said as one that could not be told" "$OUT" 'could not be told.*7999|7999.*could not be told'
lacks "and never as one the agent left" "$OUT$ERR" 'agent e1 left|your commands started'

echo "a process settled once does not settle a later one given the same number"
# Agent j1's first hand back named pid 7650 and passed this check, but the agent carried on (another
# hook refused that hand back). 7650 ended, and a later command of j1's left a child that was given
# 7650 again (on 2026-11-25 a measurement sleep's number was given to another process within the hour,
# one sample). That later child is j1's and unnamed, so it is said.
fixture againa <<'EOF'
proc 7650 1 7610 -99 sleep 240
mark sess-one 7610 -99.6 python3 harness.py
bash j1.jsonl t1 -100 -90 python3 harness.py
EOF
fixture againb <<'EOF'
proc 7650 1 7620 -39 sleep 888
mark sess-one 7620 -40.2 python3 second.py
bash j1.jsonl t1 -100 -90 python3 harness.py
bash j1.jsonl t2 -40 -30 python3 second.py
EOF
gate againa PreToolUse j1 "Done. I left pid 7650 running on purpose."
[ "$RC" -eq 0 ] && check "the first hand back, naming pid 7650, goes through" ok || check "the first hand back, naming pid 7650, goes through" "rc=$RC err=$ERR"
gate againb PreToolUse j1 "Done."
[ "$RC" -eq 2 ] && check "a later process given the same number is refused like any other" ok || check "a later process given the same number is refused like any other" "rc=$RC out=$OUT err=$ERR"
has "and the refusal names it with its own command" "$ERR" 'pid 7650.*sleep 888'

echo "a process that could not be told is still said when the same hand back is refused"
# Agent l1's call left 7710 (its own) and, in a group a time limit runner recorded during that call,
# 7730. The runner's marker holds no command, so nothing shows whose 7730 is. The refusal is about
# 7710 only, so 7730 must still be said at a later pass.
fixture mixed <<'EOF'
proc 7710 1 7700 -99 sleep 240
proc 7730 1 7720 -10 sleep 666
mark sess-one 7700 -99.6 python3 mixed.py
mark sess-one 7720 -95.2
bash l1.jsonl t1 -100 -90 python3 mixed.py
EOF
gate mixed PreToolUse l1 "Done."
[ "$RC" -eq 2 ] && check "the hand back is refused over the agent's own process" ok || check "the hand back is refused over the agent's own process" "rc=$RC out=$OUT err=$ERR"
gate mixed PreToolUse l1 "Done. pid 7710 stays on purpose: it serves the next step."
[ "$RC" -eq 0 ] && check "the next hand back, naming it, goes through" ok || check "the next hand back, naming it, goes through" "rc=$RC err=$ERR"
said "and says the process that could not be told, which the refusal left unsaid" "$OUT" '7730.*could not be told|could not be told.*7730'

echo "two agents at once: a finishing agent is not blamed for what another agent's command started"
# Builder m1's call ran from -100 to -90 in shell 8300. While it ran, reviewer m2's call started
# shell 8200, whose long job runs on in that dead shell's group and is still in use (8210, 8211).
# Both shells started inside m1's call, so the time cannot tell them apart (claude-config#4004);
# each shell's own record of the command it was started to run can.
fixture other <<'EOF'
proc 8210 1 8200 -99 bash bar.sh
proc 8211 1 8200 -60 bash bar.sh
mark sess-one 8200 -99.5 ( while true; do bash bar.sh; done ) &
mark sess-one 8300 -99.7 python3 build.py
bash m1.jsonl t1 -100 -90 python3 build.py
bash m2.jsonl t1 -99.8 -95 ( while true; do bash bar.sh; done ) &
EOF
gate other PreToolUse m1 "Done."
[ "$RC" -eq 0 ] && check "the finishing agent's hand back is not refused over the other agent's processes" ok \
  || check "the finishing agent's hand back is not refused over the other agent's processes" "rc=$RC err=$ERR"
lacks "and they are not named to it or to Dan as its own, or at all" "$OUT$ERR" '8210|8211|bar\.sh'
lacks "nor spooled against it" "$(spooled)" '8210|8211'
gate other SubagentStop m1
lacks "nor said at its stop" "$OUT$ERR" '8210|8211|bar\.sh'
gate other PreToolUse m2 "Done."
[ "$RC" -eq 2 ] && check "the agent whose command did start them is still refused at its own hand back (the control)" ok \
  || check "the agent whose command did start them is still refused at its own hand back (the control)" "rc=$RC out=$OUT err=$ERR"
has "and its refusal names them" "$ERR" 'pid 8210.*bash bar\.sh'
has "with the command of its own that started them" "$ERR" 'while true; do bash bar\.sh; done'
# The same two agents, where the finishing one did leave something of its own.
fixture both <<'EOF'
proc 8215 1 8205 -99 bash bar.sh
proc 8315 1 8305 -98 sleep 240
mark sess-one 8205 -99.5 bash bar.sh --loop
mark sess-one 8305 -99.7 python3 build-both.py
bash m3.jsonl t1 -100 -90 python3 build-both.py
bash m4.jsonl t1 -99.8 -95 bash bar.sh --loop
EOF
gate both PreToolUse m3 "Done."
[ "$RC" -eq 2 ] && check "its own leftover is still refused at its hand back" ok || check "its own leftover is still refused at its hand back" "rc=$RC out=$OUT err=$ERR"
has "naming its own process" "$ERR" 'pid 8315.*sleep 240'
lacks "and not the other agent's" "$ERR" '8215|bar\.sh'
gate both PreToolUse m3 "Done. pid 8315 stays on purpose: it serves the next step."
[ "$RC" -eq 0 ] && check "and a report naming its own process goes through" ok || check "and a report naming its own process goes through" "rc=$RC err=$ERR"
silent "with nothing said of the other agent's" "$OUT$ERR"

echo "a command a hook rewrote is still tied to the agent that asked for it"
# The shell ran the rewritten command; the transcript holds the command as asked and, beside it, the
# hook's answer naming the rewritten one.
fixture rewritten <<'EOF'
proc 8710 1 8700 -99 sleep 240
mark sess-one 8700 -99.6 rtk ls -R /big
bash r1.jsonl t1 -100 -90 ls -R /big
hook r1.jsonl t1 -99.9 rtk ls -R /big
EOF
gate rewritten PreToolUse r1 "Done."
[ "$RC" -eq 2 ] && check "the hand back is refused over a child of the rewritten command" ok || check "the hand back is refused over a child of the rewritten command" "rc=$RC out=$OUT err=$ERR"
has "naming it" "$ERR" 'pid 8710'

echo "a process nothing ties to the agent is said as unplaced, never as the agent's and never passed over"
# n1's call was running when shells 8400 and 8450 started. 8400's marker holds no command, as every
# shell's did before commands were recorded and as a time limit runner's does; 8450's holds text
# that is no start string.
fixture noproof <<'EOF'
proc 8410 1 8400 -99 sleep 240
proc 8460 1 8450 -98 sleep 241
mark sess-one 8400 -99.6
raw sess-one 8450 -98.6 this is no 'start string
bash n1.jsonl t1 -100 -90 python3 noproof.py
EOF
gate noproof PreToolUse n1 "Done."
[ "$RC" -eq 0 ] && check "the hand back is not refused over a process nothing ties to the agent" ok || check "the hand back is not refused over a process nothing ties to the agent" "rc=$RC err=$ERR"
said "it is said as one that could not be placed, by process id" "$OUT" 'could not be placed.*pid 8410'
said "and so is one whose marker holds text that is no start string" "$OUT" 'could not be placed.*pid 8460'
said "with why: the shell recorded no command" "$OUT" 'recorded no command'
lacks "never as one the agent left" "$OUT$ERR" 'agent n1 left|your commands started'
has "and it is spooled for the orchestrating session's review, so it is not lost" "$(spooled)" '8410'
accepted noproof n1
gate noproof SubagentStop n1
[ -f "$GATE" ] && silent "and not said again at the stop after it" "$OUT$ERR" || check "and not said again at the stop after it" "no gate"
# p1 and p2 each ran the same command at once, and one of the two shells left 8510.
fixture shared <<'EOF'
proc 8510 1 8500 -99 sleep 240
mark sess-one 8500 -99.6 make shared-test
mark sess-one 8520 -99.4 make shared-test
bash p1.jsonl t1 -100 -90 make shared-test
bash p2.jsonl t1 -100 -90 make shared-test
EOF
gate shared PreToolUse p1 "Done."
[ "$RC" -eq 0 ] && check "the same command started in two shells at once: neither agent is refused over one shell's child" ok \
  || check "the same command started in two shells at once: neither agent is refused over one shell's child" "rc=$RC err=$ERR"
said "it is said as one that could not be placed" "$OUT" 'could not be placed.*pid 8510'
said "with why: more shells ran that command than the agent's own calls of it" "$OUT" 'same command'
# u1's shell 8800 recorded u1's command, but the marker folder can be entered and not listed, so
# the other shells started with that command cannot be counted.
fixture unlisted <<'EOF'
proc 8810 1 8800 -99 sleep 240
proc 8830 1 8820 -98 sleep 241
mark sess-list 8800 -99.6 make unlisted-test
mark sess-list 8820 -98.6 make something-else
bash u1.jsonl t1 -100 -90 make unlisted-test
bash u2.jsonl t1 -100 -90 make unlisted-test
EOF
if [ "$(id -u)" -eq 0 ]; then
  echo "SUITE-PART-UNMEASURED a marker folder that cannot be listed, because the suite is running as root, which can list any folder"
else
  chmod 300 "$ROOT/sess-list"
  GATE_SESSION="sess-list" gate unlisted PreToolUse u1 "Done."
  chmod 700 "$ROOT/sess-list"
  [ "$RC" -eq 0 ] && check "a marker folder that cannot be listed never refuses over a count it could not make" ok \
    || check "a marker folder that cannot be listed never refuses over a count it could not make" "rc=$RC err=$ERR"
  said "the process is said as one that could not be placed" "$OUT" 'could not be placed.*pid 8810'
  said "with why: the folder could not be listed" "$OUT" 'could not be listed'
  said "and so is one whose shell recorded another command, since the match could not be checked either" "$OUT" 'could not be placed.*pid 8830'
  lacks "never with a claim that none of the agent's commands matched, which was not measured" "$OUT" 'none of agent'
  # The control: the same world read through u2's identical transcript once the folder can be listed.
  GATE_SESSION="sess-list" gate unlisted PreToolUse u2 "Done."
  [ "$RC" -eq 2 ] && check "and with the folder listed again the same process is refused as the agent's own (the control)" ok \
    || check "and with the folder listed again the same process is refused as the agent's own (the control)" "rc=$RC out=$OUT err=$ERR"
  lacks "and the one whose shell recorded another command is passed over as another agent's" "$OUT$ERR" '8830'
fi
# w1 asked for the same command twice running, so two shells a moment apart recorded it, and both
# are w1's own.
fixture twice <<'EOF'
proc 8910 1 8900 -99 sleep 240
mark sess-one 8900 -99.6 make twice-test
mark sess-one 8920 -89.4 make twice-test
bash w1.jsonl t1 -100 -90 make twice-test
bash w1.jsonl t2 -89.5 -80 make twice-test
EOF
gate twice PreToolUse w1 "Done."
[ "$RC" -eq 2 ] && check "the same command asked for twice running is still the agent's own, and refused" ok \
  || check "the same command asked for twice running is still the agent's own, and refused" "rc=$RC out=$OUT err=$ERR"
has "naming its process" "$ERR" 'pid 8910'
# q1's call was running when shell 8600 started. 8600 recorded a command q1's transcript does not
# show, and no shell recorded any command of q1's either, so the match itself may not be working:
# 8610 is not passed over as another agent's.
fixture untied <<'EOF'
proc 8610 1 8600 -99 sleep 240
mark sess-one 8600 -99.6 python3 untied.py --as-the-shell-saw-it
bash q1.jsonl t1 -100 -90 python3 untied.py
EOF
gate untied PreToolUse q1 "Done."
[ "$RC" -eq 0 ] && check "an agent none of whose commands matches any shell is not refused" ok || check "an agent none of whose commands matches any shell is not refused" "rc=$RC err=$ERR"
said "and a process in a shell started during its call is said as one that could not be placed" "$OUT" 'could not be placed.*pid 8610'
said "with why: none of the agent's commands could be matched to a shell" "$OUT" 'none of agent q1.s (own )?commands'

echo "an id ending in a line break is not a plain name"
out="$(AGENT_LEFTOVERS_ROOT="$ROOT" python3 "$READER" dir "$(printf 'sess-two\nx')" 2>/dev/null)"; rc=$?
[ "$rc" -ne 0 ] && check "the reader names no folder for a session id holding a line break" ok || check "the reader names no folder for a session id holding a line break" "rc=$rc out=$out"
out="$(AGENT_LEFTOVERS_ROOT="$ROOT" python3 "$READER" dir "sess-two
" 2>/dev/null)"; rc=$?
[ "$rc" -ne 0 ] && [ -z "$out" ] && check "nor for one ending in a line break, which bash-shell-mark.sh refuses too" ok || check "nor for one ending in a line break, which bash-shell-mark.sh refuses too" "rc=$rc out=$out"
GATE_SESSION="sess-nl
" gate two PreToolUse k1 "Done."
said "the gate says it did not run for a session id ending in a line break" "$OUT" 'DID NOT RUN'

echo "what cannot be read is said as not told, never as nothing left"
GATE_PS="$WORK/no-such-table" gate two PreToolUse f1 "Done."
[ "$RC" -eq 0 ] && check "an unreadable process table never refuses the hand back" ok || check "an unreadable process table never refuses the hand back" "rc=$RC err=$ERR"
said "and says the check could not tell" "$OUT" 'COULD NOT TELL what agent f1 left running: the process table could not be read'
lacks "never that nothing is left" "$OUT" '[Nn]othing (is )?left|no process'
printf 'this is not a process table\n' > "$WORK/garbage.txt"
GATE_SESSION="sess-garbage" GATE_PS="$WORK/garbage.txt" gate two PreToolUse f2 "Done."
said "a table that does not parse is said the same way" "$OUT" 'COULD NOT TELL what agent f2 left running'
fixture norec <<'EOF'
proc 7322 1 7318 -99 sleep 240
bash g1.jsonl t1 -100 -90 python3 harness.py
EOF
GATE_SESSION="sess-unrecorded" gate norec PreToolUse g1 "Done."
[ "$RC" -eq 0 ] && check "a session whose shells are not recorded never refuses" ok || check "a session whose shells are not recorded never refuses" "rc=$RC err=$ERR"
said "and says that it cannot tell what an agent leaves" "$OUT" 'not recorded'
accepted norec g1
GATE_SESSION="sess-unrecorded" gate norec PreToolUse g1 "Done."
[ -f "$GATE" ] && silent "the same session is not told again at every hand back" "$OUT$ERR" || check "the same session is not told again at every hand back" "no gate"
fixture notranscript <<'EOF'
proc 7322 1 7318 -99 sleep 240
mark sess-one 7318 -99.6
EOF
gate notranscript PreToolUse h1 "Done."
[ "$RC" -eq 0 ] && check "an agent whose transcript cannot be read is never refused" ok || check "an agent whose transcript cannot be read is never refused" "rc=$RC err=$ERR"
said "and the process is said as this session's, whose agent could not be told" "$OUT" '7322.*could not be told|could not be told.*7322'

out="$(printf '[{"agent_id":"x1","hook_event_name":"PreToolUse"}]' | env HOME="$WORK/home" AGENT_LEFTOVERS_ROOT="$ROOT" AGENT_LEFTOVERS_PS="$WORK/two/ps.txt" bash "$GATE" 2>/dev/null)"; rc=$?
[ "$rc" -eq 0 ] && check "a payload the reader cannot read as a hook payload never refuses" ok || check "a payload the reader cannot read as a hook payload never refuses" "rc=$rc"
said "and says the check did not run" "$out" 'DID NOT RUN'

echo "an installed app's own helper, in a group given a number a shell had, is not a session's (claude-config#4557)"
APP="/Applications/Some Mail.app/Contents"
HELPED="$APP/Frameworks/Electron Framework.framework/Helpers/chrome_crashpad_handler"
HELPER="$HELPED --monitor-self"
mkdir -p "$ROOT/sess-app"
app_case() { # app_case <name> : the lines of its world on stdin; an agent with no transcript stops
  local lines; lines="$(cat)"
  fixture "$1" <<< "$lines"
  GATE_SESSION="sess-app" gate "$1" SubagentStop "agent-$1"
}
app_case helper <<EOF
proc 7410 1 7401 -50 $HELPER
program 7410 $HELPED
env 7410 PATH=/usr/bin XPC_SERVICE_NAME=application.mail __CFBundleIdentifier=com.example.mail
mark sess-app 7401 -99.6 make test
EOF
lacks "a helper whose environment shows an app started it, and no session, is passed over" "$RC$OUT$ERR" '^[^0]|PROCESS CHECK|7410'
app_case ours <<EOF
proc 7411 1 7402 -50 $HELPER
program 7411 $HELPED
env 7411 PATH=/usr/bin XPC_SERVICE_NAME=application.term __CFBundleIdentifier=com.example.term CLAUDE_CODE_SESSION_ID=sess-app
mark sess-app 7402 -99.6 make test
EOF
said "the same program started by a session, whose environment names one, is still said" "$OUT" 'could not be placed.*pid 7411'
app_case bare <<EOF
proc 7412 1 7403 -50 $HELPER
program 7412 $HELPED
env 7412 PATH=/usr/bin
mark sess-app 7403 -99.6 make test
EOF
said "and so is one whose environment shows neither" "$OUT" 'could not be placed.*pid 7412'
app_case closed <<EOF
proc 7390 1 7390 -52 $APP/MacOS/Some Mail
program 7390 $APP/MacOS/Some Mail
proc 7413 1 7404 -50 $HELPER
program 7413 $HELPED
mark sess-app 7404 -99.6 make test
EOF
lacks "a helper whose environment cannot be read, started as its app was opened by the system, is passed over" "$RC$OUT$ERR" '^[^0]|PROCESS CHECK|7413'
app_case script <<EOF
proc 7391 1 7391 -900 $APP/MacOS/Some Mail
program 7391 $APP/MacOS/Some Mail
proc 7414 1 7405 -50 $HELPER
program 7414 $HELPED
mark sess-app 7405 -99.6 make test
EOF
said "one started long after its app was opened, as by a script, is still said" "$OUT" 'could not be placed.*pid 7414'
app_case second <<EOF
proc 7392 1 7392 -52 $APP/MacOS/Some Mail
program 7392 $APP/MacOS/Some Mail
proc 7415 1 7406 -50 $APP/MacOS/Some Mail --background
program 7415 $APP/MacOS/Some Mail
mark sess-app 7406 -99.6 make test
EOF
said "a second copy of the app itself is still said, whatever was opened just before it" "$OUT" 'could not be placed.*pid 7415'
app_case shellapp <<EOF
proc 7393 7300 7393 -52 $APP/MacOS/Some Mail
program 7393 $APP/MacOS/Some Mail
proc 7416 1 7407 -50 $HELPER
program 7416 $HELPED
mark sess-app 7407 -99.6 make test
EOF
said "a helper whose app the system did not open is still said" "$OUT" 'could not be placed.*pid 7416'
app_case beside <<EOF
proc 7417 1 7408 -50 $HELPER
env 7417 PATH=/usr/bin XPC_SERVICE_NAME=application.mail __CFBundleIdentifier=com.example.mail
proc 7418 1 7408 -50 sleep 240
program 7417 $HELPED
program 7418 /bin/sleep
mark sess-app 7408 -99.6 make test
EOF
said "a group that holds anything besides the app's own is said whole" "$OUT" 'pid 7417.*pid 7418'
app_case argument <<EOF
proc 7441 1 7440 -50 /bin/bash $APP/Resources/run.sh
program 7441 /bin/bash
env 7441 PATH=/usr/bin XPC_SERVICE_NAME=application.term __CFBundleIdentifier=com.example.term
mark sess-app 7440 -99.6 make test
EOF
said "another program given a file inside an app is still said, whatever app started it" "$OUT" 'could not be placed.*pid 7441'
app_case argopened <<EOF
proc 7394 1 7394 -52 /bin/bash $APP/MacOS/start
program 7394 /bin/bash
proc 7443 1 7442 -50 /bin/bash $APP/Resources/run.sh
program 7443 /bin/bash
mark sess-app 7442 -99.6 make test
EOF
said "and so is one whose environment cannot be read, beside another given a file of the same app" "$OUT" 'could not be placed.*pid 7443'
app_case noprogram <<EOF
proc 7445 1 7444 -50 $HELPER
env 7445 PATH=/usr/bin XPC_SERVICE_NAME=application.mail __CFBundleIdentifier=com.example.mail
mark sess-app 7444 -99.6 make test
EOF
said "and so is a helper whose program cannot be read apart from its arguments" "$OUT" 'could not be placed.*pid 7445'
fixture appmine <<EOF
proc 7395 1 7395 -98 $APP/MacOS/Some Mail
program 7395 $APP/MacOS/Some Mail
proc 7419 1 7409 -97 $HELPER
program 7419 $HELPED
mark sess-app 7409 -99.6 python3 start-helper.py
bash am.jsonl t1 -100 -90 python3 start-helper.py
EOF
GATE_SESSION="sess-app" gate appmine PreToolUse am "Done."
[ "$RC" -eq 2 ] && check "a helper the agent's own command started is refused as any other leftover is" ok \
  || check "a helper the agent's own command started is refused as any other leftover is" "rc=$RC out=$OUT err=$ERR"
real="$(CLAUDE_CODE_SESSION_ID=sess-real python3 -c '
import importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("p", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
got = m.environ_names(os.getpid())
print("unread" if got is None else "named" if "CLAUDE_CODE_SESSION_ID" in got and "sess-real" not in repr(got) else repr(sorted(got))[:200])' "$READER" 2>&1)"
case "$real" in
  unread) echo "SUITE-PART-UNMEASURED a live process's environment, because this machine lets none be read for $(command -v python3)" ;;
  *) check "a live process's environment is read from the system as names, never values" "$([ "$real" = named ] && echo ok || echo "$real")" ;;
esac
real="$(python3 -c '
import importlib.util, os, subprocess, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("p", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
child = subprocess.Popen(["/Applications/Some Mail.app/Contents/MacOS/Some Mail", "60"], executable="/bin/sleep")
try:
    got = m.program_of(child.pid)
finally:
    child.kill()
    child.wait()
print("its own" if got == os.path.realpath("/bin/sleep") else repr(got), "and", repr(m.program_of(child.pid)))' "$READER" 2>&1)"
check "a live process's program is read from the system, never from the name it was given, and none for one that has ended" \
  "$([ "$real" = "its own and None" ] && echo ok || echo "${real##*$'\n'}")"

echo "a process that could not be placed is said once in a session, whichever agent finishes (claude-config#6050)"
fixture again <<'EOF'
proc 7430 1 7420 -50 sleep 240
mark sess-app 7420 -99.6 make test
EOF
GATE_SESSION="sess-app" gate again SubagentStop g-first
said "the first agent to finish has it said" "$OUT" 'could not be placed.*pid 7430'
GATE_SESSION="sess-app" gate again SubagentStop g-second
lacks "the second does not" "$RC$OUT$ERR" '^[^0]|PROCESS CHECK|7430'
fixture again <<'EOF'
proc 7430 1 7420 -20 sleep 241
mark sess-app 7420 -99.6 make test
EOF
GATE_SESSION="sess-app" gate again SubagentStop g-third
said "a later process given the same number is another process, and is said" "$OUT" 'could not be placed.*pid 7430.*sleep 241'
fixture againmine <<'EOF'
proc 7430 1 7420 -20 sleep 241
mark sess-app 7420 -20.6 make own
bash g-owner.jsonl t1 -21 -10 make own
EOF
GATE_SESSION="sess-app" gate againmine PreToolUse g-owner "Done."
[ "$RC" -eq 2 ] && check "the agent whose command did start it is still asked" ok || check "the agent whose command did start it is still asked" "rc=$RC out=$OUT err=$ERR"
fixture named <<'EOF'
proc 7432 1 7421 -99 sleep 240
proc 7433 1 7421 -50 sleep 241
mark sess-app 7421 -99.6 make named-test
bash g-named.jsonl t1 -100 -90 make named-test
EOF
GATE_SESSION="sess-app" gate named PreToolUse g-named "Done. Left 7432 and 7433 running for the next step."
[ "$RC$OUT" = 0 ] && check "a report that names both processes of a command is let through with nothing said" ok \
  || check "a report that names both processes of a command is let through with nothing said" "rc=$RC out=$OUT err=$ERR"
fixture named <<'EOF'
proc 7433 1 7421 -50 sleep 241
mark sess-app 7421 -99.6 make named-test
bash g-named.jsonl t1 -100 -90 make named-test
EOF
GATE_SESSION="sess-app" gate named SubagentStop g-named
lacks "and once the first has ended, the other is not said at the stop as one nothing ties to the agent" "$RC$OUT$ERR" '^[^0]|PROCESS CHECK|7433'
GATE_SESSION="sess-app" gate named SubagentStop g-named-not
said "while an agent that never named it has it said (the control)" "$OUT" 'could not be placed.*pid 7433'

echo "the reader's cost is bounded: it reads the transcript only when something is tied"
fixture big <<'EOF'
proc 2068 727 2068 -5000 claude
mark sess-one 7318 -99.6
bash i1.jsonl t1 -100 -90 make test
EOF
chmod 000 "$WORK/big/i1.jsonl"
gate big PreToolUse i1 "Done."
chmod 600 "$WORK/big/i1.jsonl"
[ -f "$GATE" ] && lacks "with nothing tied to the session, an unreadable transcript is never even opened" "$RC$OUT$ERR" '^[^0]|PROCESS CHECK' || check "with nothing tied to the session, an unreadable transcript is never even opened" "no gate"

echo "while Dan is asleep: a refusal still goes to the agent, and a notice is spooled, never shown"
# Dan's choice on 2026-11-25 (tests/test-sleep-silence.sh): asleep, nothing is said to him, but what
# an agent left is still kept for the orchestrating session's review, and a hand back naming nothing
# is still refused. Asleep and awake are each a real sleep record judged by lib/sleep.sh's
# sleep_active, never a stand in flag; awake is a record that is not there.
BOOT="$(bash -c '. "$1" && sleep_boot_of "$(sysctl -n kern.boottime 2>/dev/null)"' _ "$DIR/lib/sleep.sh")"
[ -n "$BOOT" ] || BOOT=1   # no sysctl (Linux CI): sleep.sh skips the boot check, so any boot will do
NOW_MS="$(( $(date +%s) * 1000 ))"
ASLEEP="$WORK/asleep-record.json"
printf '{"v":1,"generation":"g-test","since":%s,"until":%s,"night":"2026-11-25","bootTime":%s,"report":"%s/r.md","startedBy":{"sessionId":"s0","cwd":"/"},"workers":[],"placeBefore":"home"}\n' \
  "$((NOW_MS - 60000))" "$((NOW_MS + 3600000))" "$BOOT" "$WORK" > "$ASLEEP"
CLAUDE_SLEEP_RECORD="$ASLEEP" bash -c '. "$1" && sleep_active' _ "$DIR/lib/sleep.sh" >/dev/null 2>&1 \
  && check "the asleep record reads as asleep to lib/sleep.sh (the control)" ok \
  || check "the asleep record reads as asleep to lib/sleep.sh (the control)" "sleep_active says awake, so the cases below prove nothing"
fixture sleepy <<'EOF'
proc 7522 1 7518 -99 sleep 241
proc 7622 1 7618 -59 sleep 242
proc 7722 1 7718 -29 sleep 243
proc 7822 1 7818 -9 sleep 244
mark sess-one 7518 -99.6 python3 night-harness.py
mark sess-one 7618 -59.6 python3 day-harness.py
mark sess-one 7718 -29.6 python3 night-stop.py
mark sess-one 7818 -9.6 python3 day-stop.py
bash z1.jsonl t1 -100 -90 python3 night-harness.py
bash z2.jsonl t1 -60 -50 python3 day-harness.py
bash z3.jsonl t1 -30 -20 python3 night-stop.py
bash z4.jsonl t1 -10 -5 python3 day-stop.py
EOF
GATE_SLEEP="$ASLEEP" gate sleepy PreToolUse z1 "Done."; r1=$RC; e1="$ERR"
GATE_SLEEP="$ASLEEP" gate sleepy PreToolUse z1 "Done."; r2=$RC
GATE_SLEEP="$ASLEEP" gate sleepy PreToolUse z1 "Done."; r3=$RC
[ "$r1/$r2/$r3" = "2/2/0" ] && check "asleep, a hand back naming nothing is still refused twice and let through on the third" ok \
  || check "asleep, a hand back naming nothing is still refused twice and let through on the third" "$r1/$r2/$r3"
has "and the refusal still names the process to the agent" "$e1" 'pid 7522'
silent "asleep, the third shows Dan nothing" "$OUT$ERR"
has "and what the agent left is still spooled for the orchestrating session's review" "$(spooled)" '7522'
GATE_SLEEP="$ASLEEP" gate sleepy SubagentStop z3
[ "$RC" -eq 0 ] && check "asleep, an agent's stop still goes ahead" ok || check "asleep, an agent's stop still goes ahead" "rc=$RC err=$ERR"
silent "and shows Dan nothing" "$OUT$ERR"
has "and what it left is spooled" "$(spooled)" '7722'
GATE_SLEEP="$ASLEEP" GATE_SESSION="sess-night-unrecorded" gate norec PreToolUse g9 "Done."
silent "asleep, a session whose shells are not recorded shows Dan nothing" "$OUT$ERR"
has "and that the check could not tell is spooled instead, so it is not lost" "$(spooled)" 'agent g9 left running: this session'
# The awake control, same fixture: what is silent asleep is said awake.
gate sleepy PreToolUse z2 "Done."; gate sleepy PreToolUse z2 "Done."; gate sleepy PreToolUse z2 "Done."
said "awake, the third hand back says to Dan what the agent left (the control)" "$OUT" 'pid 7622'
gate sleepy SubagentStop z4
said "awake, an agent's stop says what it left (the control)" "$OUT" 'pid 7822'

echo "a notice holding a line break, a tab, a double quote or a backslash reaches Dan whole, as valid JSON"
# The gate's own say(), run as installed, beside a stand in reader that answers with that notice:
# a systemMessage built by hand breaks on each of these (claude-config#1906). Every other library is
# the real one, so the sleep record and the spool are judged as they are above.
SAY_DIR="$WORK/say-hooks"
mkdir -p "$SAY_DIR/lib"
cp "$GATE" "$SAY_DIR/agent-leftovers-gate.sh"
for f in "$DIR"/lib/*; do [ "${f##*/}" = agent-leftovers.py ] || ln -s "$f" "$SAY_DIR/lib/${f##*/}"; done
HARD="$(printf 'LEFTOVER PROCESS CHECK: agent q1 left\tpid 7900: sh -c "echo \\\\ done"\nsecond line')"
printf 'import sys\nsys.stdin.read()\nsys.stdout.write("notice\\x1f" + %s + "\\x1f" + %s)\n' \
  "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$HARD")" \
  "$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$HARD")" > "$SAY_DIR/lib/agent-leftovers.py"
saygate() { # saygate [<sleep record>]: the copied gate on a stand in payload; sets OUT, ERR, RC
  : > "$WORK/say-agent.jsonl"
  OUT="$(printf '{"session_id":"sess-say","hook_event_name":"SubagentStop","agent_id":"q1","cwd":"%s","transcript_path":"%s/parent.jsonl","agent_transcript_path":"%s/say-agent.jsonl"}' "$WORK" "$WORK" "$WORK" \
    | env HOME="$WORK/home" CLAUDE_ISSUE_SPOOL_DIR="$WORK/say-spool" CLAUDE_SLEEP_RECORD="${1:-$WORK/no-sleep-record.json}" \
      bash "$SAY_DIR/agent-leftovers-gate.sh" 2>"$WORK/err")"; RC=$?
  ERR="$(cat "$WORK/err")"
}
saygate
[ "$RC" -eq 0 ] && check "awake, the stop with that notice goes ahead" ok || check "awake, the stop with that notice goes ahead" "rc=$RC err=$ERR"
got="$(HARD="$HARD" python3 -c '
import json, os, sys
raw = sys.stdin.read()
try:
    d = json.loads(raw)
except ValueError as e:
    print("not valid JSON (%s): %r" % (e, raw[:300])); sys.exit()
if not isinstance(d, dict) or d.get("systemMessage") != os.environ["HARD"]:
    print("the systemMessage was not the notice whole: %r" % (d,))
else:
    print("ok")' <<< "$OUT")"
check "awake, it is one valid JSON object whose systemMessage is the notice, line break, tab, quote and backslash intact" "$got"
saygate "$ASLEEP"
silent "asleep, that notice shows Dan nothing" "$OUT$ERR"
got="$(HARD="$HARD" python3 -c '
import json, os, sys
texts = []
for line in sys.stdin:
    try:
        texts += json.loads(line).get("findings") or []
    except (ValueError, AttributeError):
        pass
print("ok" if os.environ["HARD"] in texts else "no spooled record holds the notice whole: %r" % texts[:6])' <<< "$(cat "$WORK/say-spool"/*.jsonl 2>/dev/null)")"
check "and it is spooled whole for the orchestrating session's review" "$got"

echo "registration"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
reg() { # reg <event> <matcher or -> <script>
  python3 -c '
import json, sys
s = json.load(open(sys.argv[1])); event, matcher, script = sys.argv[2:5]
for group in s.get("hooks", {}).get(event, []):
    if matcher != "-" and group.get("matcher") != matcher:
        continue
    for h in group.get("hooks", []):
        if h.get("command", "").endswith("/hooks/" + script) and h.get("timeout"):
            sys.exit(0)
sys.exit(1)' "$SETTINGS" "$1" "$2" "$3"
}
reg SessionStart - bash-shell-mark.sh && check "bash-shell-mark.sh runs at every session start" ok || check "bash-shell-mark.sh runs at every session start" "not registered with a timeout"
reg PreToolUse SubagentHandback agent-leftovers-gate.sh && check "agent-leftovers-gate.sh runs before every hand back" ok || check "agent-leftovers-gate.sh runs before every hand back" "not registered with a timeout"
reg SubagentStop - agent-leftovers-gate.sh && check "agent-leftovers-gate.sh runs at every agent stop" ok || check "agent-leftovers-gate.sh runs at every agent stop" "not registered with a timeout"

echo "a wall clock set apart from the system's clock changes no answer (claude-config#5625)"
mkdir -p "$WORK/psbin"
cat > "$WORK/psbin/ps" <<'EOS'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "-axo pid=,ppid=,pgid=") awk '{ print $1, $2, $3 }' "$STAND_IN_PS_TABLE" ;;
  "-o pid=,lstart=,command=")
    awk -v want=",${4:-}," '{ if (index(want, "," $1 ",")) { out = $1; for (i = 4; i <= NF; i++) out = out " " $i; print out } }' "$STAND_IN_PS_TABLE" ;;
  *) exit 3 ;;
esac
EOS
chmod +x "$WORK/psbin/ps"
for apart in "the same as the system's:0" "a year ahead:31536000" "a day behind:-86400"; do
  words="${apart%%:*}"; ahead="${apart##*:}"; sess="sess-wall-${ahead#-}"
  fixture "wall$ahead" <<EOF
proc 1 0 1 -99999 /sbin/launchd
proc 2068 727 2068 -5000 claude
proc 7322 1 7318 -99 sleep 240
proc 7323 1 7318 -98 bash -c while-true
mark $sess 7318 $((ahead - 99)) python3 harness.py --all
bash w1.jsonl t1 $((ahead - 100)) $((ahead - 90)) python3 harness.py --all
EOF
  GATE_SESSION="$sess" GATE_WALL_AHEAD="$ahead" gate "wall$ahead" PreToolUse w1 "All done, nothing left running."
  [ "$RC" -eq 2 ] && check "with the wall clock $words, the hand back is refused while its children run" ok \
    || check "with the wall clock $words, the hand back is refused while its children run" "rc=$RC out=$OUT err=$ERR"
  has "with the wall clock $words, the refusal names the child read through ps" "$ERR" 'pid 7322'
done

echo "a system clock that cannot be read is said as not told (claude-config#5625)"
fixture wallunread <<'EOF'
proc 1 0 1 -99999 /sbin/launchd
proc 2068 727 2068 -5000 claude
proc 7322 1 7318 -99 sleep 240
proc 7323 1 7318 -98 bash -c while-true
mark sess-wall-unread 7318 -99 python3 harness.py --all
bash u1.jsonl t1 -100 -90 python3 harness.py --all
EOF
GATE_SESSION="sess-wall-unread" GATE_WALL_AHEAD=0 GATE_SYSTEM_CLOCK="no clock" gate wallunread PreToolUse u1 "All done, nothing left running."
[ "$RC" -eq 0 ] && check "a system clock that cannot be read never refuses the hand back" ok \
  || check "a system clock that cannot be read never refuses the hand back" "rc=$RC out=$OUT err=$ERR"
said "and says the check could not tell, with what the clock said" "$OUT" "COULD NOT TELL what agent u1 left running: OS_CLOCK_NOW is 'no clock', not a time in epoch seconds"
lacks "never that nothing is left" "$OUT" '[Nn]othing (is )?left|no process'
lacks "and names no process as the agent's to stop" "$OUT$ERR" 'pid 732[23]|Traceback'
accepted wallunread u1
GATE_SESSION="sess-wall-unread" GATE_WALL_AHEAD=0 GATE_SYSTEM_CLOCK="no clock" gate wallunread SubagentStop u1
[ "$RC" -eq 0 ] && check "nor does it hold the agent's stop" ok || check "nor does it hold the agent's stop" "rc=$RC out=$OUT err=$ERR"
[ -z "$OUT" ] && check "and it is said once a session, so the stop says nothing more" ok || check "and it is said once a session, so the stop says nothing more" "out=$OUT"
lacks "with no traceback from the reader" "$ERR" 'Traceback'

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
