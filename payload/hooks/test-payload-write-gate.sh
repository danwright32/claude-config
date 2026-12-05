#!/usr/bin/env bash
# Tests for the gate that refuses a payload write the watch daemon would revert
# (claude-config#367).
#
# payload-revert-warning.sh already said the right thing, but as a UserPromptSubmit hook it speaks
# only when Dan sends a message. On 2026-09-10 a session made roughly forty tool calls editing
# payload/LESSONS.md, adding 476 short form lines, before the warning was ever printed, and only
# then took a hold. Had the daemon fired in that window the work would have been reverted silently,
# which is what happened on 2026-09-03 to 84 files.
#
# The watcher here is a REAL process with a real command line, for the reason its sibling suite
# gives: a stub would only confirm this suite's own assumption about what `ps` returns (L52).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
HOOK="$DIR/payload-write-gate.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

if [ ! -f "$HOOK" ]; then
  echo "test-payload-write-gate: there is no payload-write-gate.sh beside this suite at $DIR." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs payload-write-gate.sh beside it"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
fi

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate.XXXXXXXX")" && pwd -P)"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones: the development checkout, and the one the daemon runs from.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/src/payload/hooks" "$FIX/elsewhere"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
mkdir -p "$FIX/dev/tests"
: > "$FIX/dev/tests/a.sh"
# The development checkout is a real git checkout, because that is what the daemon can reach: the
# same folder with no repository is a plain copy, which is let through (claude-config#2705). The
# daemon's clone is one too, so a case about it is let through for being the watcher's own clone
# and never for being a plain copy.
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || {
  echo "test-payload-write-gate: git init left no repository in the fixture checkouts, so no case could ask about a checkout." >&2
  printf 'SUITE-NOT-RUN %s\n' "the fixture checkouts could not be made git checkouts"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
NOPIDF="$FIX/nosuchpidfile"

# Started by a subshell that ends at once and writes nowhere, its pid recorded, so it is never this
# suite's child: one that ran out while a check was printing would cut the line short on bash 3.2
# (L1035, #2040). It sleeps longer than the suite may run (SUITE_WALL_DEFAULT is 1200 seconds): at
# 300 a run slowed past five minutes by a loaded Mac lost its watcher partway, and every refusal
# expected after that came back allowed (seen in the sibling suite on 2026-11-26, #3775).
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
# Waited on the CONDITION rather than for a fixed time, so this is not timing the machine (L290).
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *)
    echo "test-payload-write-gate: the fixture watcher never showed a claude-sync watch command line, so the hook could not be asked anything." >&2
    printf 'SUITE-NOT-RUN %s\n' "the fixture watcher process could not be started with a readable command line"
    echo "passed: $pass, failed: $fail"
    printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
    exit 2 ;;
esac
printf '%s\n' "$WPID" > "$PIDF"

# rc and stderr together, because the verdict is the exit code and the reason is the text, and a
# gate that refuses without saying why is half a gate (L184, L11).
RC=0; OUT=""
# Which session is calling decides whose hold counts (claude-config#1886). Every payload carries
# SID as its session_id, as Claude Code's do, and the id this suite's own session exports is taken
# out, or every answer would be about that session instead of the one a case names.
unset CLAUDE_CODE_SESSION_ID
SID=""
ME="11111111-aaaa-4bbb-8ccc-000000000001"
THEM="22222222-dddd-4eee-8fff-000000000002"
edit(){ # edit <file path> <cwd> [pid file]
  local pidf="${3:-$PIDF}"
  OUT="$(printf '{"tool_name":"Edit","session_id":"%s","cwd":"%s","tool_input":{"file_path":"%s"}}' "$SID" "$2" "$1" \
    | env SYNC_WATCH_PID_FILE="$pidf" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
}
runbash(){ # runbash <command> <cwd> [pid file]
  local pidf="${3:-$PIDF}"
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "$2" "$SID" | env SYNC_WATCH_PID_FILE="$pidf" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
}
refused(){ # refused <description>
  if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
allowed(){ # allowed <description>
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2'" ;; esac; }

echo "payload write gate: it refuses exactly the state that loses work"

rm -f "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a payload write in a development checkout is refused while a watcher runs elsewhere"
says "and it names the file it refused" "$FIX/dev/payload/LESSONS.md"
says "and names the checkout at risk" "$FIX/dev"
says "and gives the hold command to run" "claude-sync hold"
says "and gives the way that needs no hold at all" "Edit ~/.claude directly"

echo "payload write gate: and nothing else"

# A hold is exactly what this is for. Refusing through one would make the hold a dead control (L109).
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "a hold in force lets the write through"
# An UNREADABLE marker is not a hold. Treating one as a hold would silence this for as long as the
# bad file sits there, which is the direction that loses a day of work (L42, L50).
printf 'not a number at all\n' > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a hold marker nothing can read is not a hold"
# An EXPIRED one is not a hold either, and that is the case the prompt time warning cannot catch.
printf '%s\n' "$(( $(date +%s) - 60 ))" > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "an expired hold is not a hold"
rm -f "$HOLD"

echo "payload write gate: only this session's own hold, or one from a terminal, lets it through (claude-config#1886)"

# Another session's hold is no protection: this session's half written files are sent the moment
# that session releases. So the hold that counts is the writer's own, or one with no session
# recorded, which is a terminal's and anyone's.
SID="$ME"
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$ME" > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "this session's own hold lets its write through"
printf '%s %s host session=%s their work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$THEM" > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "only another session's hold does not let this session write"
says "and it says another session holds the watcher, by the short name status shows" "session 22222222 holds"
says "and that this session needs its own hold" "this session needs its own hold"
says "naming the exact command to take one" 'claude-sync hold 120 "'
runbash "echo hi > $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "and a shell write is refused on another session's hold the same way"
says "naming that session too" "session 22222222 holds"
printf '%s %s host session=unknown from a terminal\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "a live hold with no session recorded, taken from a terminal, lets it through"
# A record from before claude-config#1863 has no session field at all, and is read as unknown.
printf '%s %s host an old reason\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "an old format hold with no session field still lets it through, as unknown"
{
  printf '%s %s host session=%s their work\n' "$(( $(date +%s) + 7200 ))" "$(date +%s)" "$THEM"
  printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$ME"
} > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "my own hold on a later line, beside another session's, lets it through"
# Claude Code gives the session to the hook's environment as well as its payload.
SID=""
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$ME" > "$HOLD"
CLAUDE_CODE_SESSION_ID="$ME" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "my own hold counts when my session comes only from CLAUDE_CODE_SESSION_ID"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "and a caller whose session is unknown cannot write on a named session's hold"
# The hold record is read through lib/hold-record.sh. With it gone, sync-clone.sh must still load
# and count no hold, so the gate refuses as it would with none and says why. Failing to load would
# let every payload write through in silence, since the hook allows when its library is missing
# (the lessons review of #1894).
mkdir -p "$FIX/noholdreader"
cp "$HOOK" "$FIX/noholdreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/noholdreader/lib"
rm -f "$FIX/noholdreader/lib/hold-record.sh"
HOOK_SAVED="$HOOK"; HOOK="$FIX/noholdreader/payload-write-gate.sh"
printf '%s %s host session=unknown from a terminal\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" > "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "with lib/hold-record.sh missing, a payload write is refused even under a hold, not let through in silence"
says "and the refusal names the missing reader" "hold-record.sh"
says "and how to restore it" "git checkout -- payload/hooks/lib/hold-record.sh"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$NOPIDF"
allowed "and with no watcher running it still refuses nothing"
HOOK="$HOOK_SAVED"
SID="$ME"
rm -f "$HOLD"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "no hold at all still refuses, as before"
case "$OUT" in
  *"needs its own hold"*) check "and with no hold the refusal does not claim another session holds it" "it did" ;;
  *) check "and with no hold the refusal does not claim another session holds it" ok ;;
esac
SID=""

# No watcher means nothing can revert anything.
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$NOPIDF"
allowed "with no watcher running there is nothing to refuse"
# A pid the system has handed to something else reads as a live watcher to anything that trusts the
# number alone (L237).
printf '%s\n' "999999" > "$FIX/deadpid"
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$FIX/deadpid"
allowed "a stale pid is not a live watcher"

# The clone the watcher RUNS FROM is the source of the mirror, not its victim.
edit "$FIX/src/payload/hooks/x.sh" "$FIX/src"
allowed "a write in the clone the watcher runs from is the source and is allowed"

# Only payload/ is mirrored. The tool itself and the suites are this checkout's own work.
edit "$FIX/dev/tests/a.sh" "$FIX/dev"
allowed "a write outside payload in the same checkout is allowed"
edit "$FIX/dev/claude-sync" "$FIX/dev"
allowed "a write to the tool itself is allowed"
edit "$FIX/elsewhere/notes.md" "$FIX/elsewhere"
allowed "a write outside any clone is allowed"

echo "payload write gate: a Bash write counts, a Bash read does not"

# The way most of this repo's own payload edits are actually made. A gate that could only see Edit
# calls would be silent on exactly the session that prompted it (L247).
runbash "cat > $FIX/dev/payload/LESSONS.md <<'EOF'
new text
EOF" "$FIX/dev"
refused "a heredoc redirect into payload is refused"
runbash "sed -i '' 's/a/b/' $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "an in place sed on a payload file is refused"
runbash "cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a copy over a payload file is refused"
# The shell runs the substitutions in the body of a heredoc whose end marker is unquoted, so a copy
# there is a write (claude-config#2053); a quoted marker keeps the body text.
runbash "cat <<EOF
\$(cp /tmp/x $FIX/dev/payload/LESSONS.md)
EOF" "$FIX/dev"
refused "#2053 a copy over a payload file in an unquoted heredoc body's substitution is refused"
runbash "cat <<'EOF'
\$(cp /tmp/x $FIX/dev/payload/LESSONS.md)
EOF" "$FIX/dev"
allowed "#2053 control: the same in a quoted heredoc body is text, and allowed"
runbash "echo \"\$(cp /tmp/x $FIX/dev/payload/LESSONS.md)\"" "$FIX/dev"
refused "#2053 a copy over a payload file in a plain substitution is refused"
runbash "echo \"\$(cat $FIX/dev/payload/LESSONS.md)\"" "$FIX/dev"
allowed "#2053 control: a read of a payload file in a substitution is allowed"

# Reading is the overwhelming majority of what a session does in a checkout, and a gate that fired
# on those would be turned off within the hour (L36, L104).
runbash "cat $FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "reading a payload file is allowed"
runbash "grep -n needle $FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "grepping a payload file is allowed"
runbash "wc -l $FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "counting the lines of a payload file is allowed"
# The one that would have made this gate useless. `2>/dev/null` is on a large share of the commands
# a session runs, so a rule that fired on "a redirect somewhere AND a payload path somewhere" would
# refuse every read of every payload file (L104). What counts is the payload path being the target
# of the redirect, not sharing a command line with one.
runbash "cat $FIX/dev/payload/LESSONS.md 2>/dev/null" "$FIX/dev"
allowed "reading a payload file with stderr redirected away is allowed"
runbash "grep -nE 'needle' $FIX/dev/payload/LESSONS.md 2>/dev/null | sort" "$FIX/dev"
allowed "grepping one with a redirect and a pipe is allowed"
# Reading FROM payload and writing somewhere else is a read of payload.
runbash "cat $FIX/dev/payload/LESSONS.md > $FIX/elsewhere/copy.md" "$FIX/dev"
allowed "copying a payload file OUT is allowed, because payload is not what is written"
# And the writes, in every shape one is actually written in here.
runbash "echo hi > $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a plain redirect into payload is refused"
runbash "echo hi >> $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "an append into payload is refused"
runbash "echo hi >$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a redirect with no space before the path is refused"
runbash "printf x | tee $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a tee into payload is refused"
runbash "rm -f $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "deleting a payload file is refused"
runbash "python3 - <<'PY'
open('$FIX/dev/payload/LESSONS.md','w').write('x')
PY" "$FIX/dev"
refused "an inline script opening a payload file for writing is refused"
runbash "python3 - <<'PY'
print(open('$FIX/dev/payload/LESSONS.md').read())
PY" "$FIX/dev"
allowed "and one that only reads it is allowed"
# A write that names no payload path is none of its business, however destructive.
runbash "rm -rf $FIX/elsewhere/x" "$FIX/dev"
allowed "a write outside payload is allowed even from inside the checkout"

echo "payload write gate: judged by the destination, whatever the write looks like (claude-config#647)"

# On 2026-10-04 the gate refused one agent's shell redirect into payload/mods, while that same
# agent's earlier python edits to payload/mods went straight past it. Every route a write is
# actually made by here, each named, because a route nobody tested is the one that stays open (L247).
runbash "python3 - <<'PY'
from pathlib import Path
Path('$FIX/dev/payload/LESSONS.md').write_text('x')
PY" "$FIX/dev"
refused "a pathlib write_text into payload is refused"
runbash "python3 - <<'PY'
p = '$FIX/dev/payload/LESSONS.md'
s = open(p).read()
open(p, 'w').write(s + 'x')
PY" "$FIX/dev"
refused "an inline script writing through a variable holding a payload path is refused"
runbash "python3 -c \"import shutil; shutil.copy('/tmp/x', '$FIX/dev/payload/LESSONS.md')\"" "$FIX/dev"
refused "a python -c copy into payload is refused"
runbash "perl -pi -e 's/a/b/' $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "an in place perl edit of a payload file is refused"
runbash "ln -sf /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a link written over a payload file is refused"
runbash "dd if=/tmp/x of=$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a dd into payload is refused"
runbash "git checkout -- payload/LESSONS.md" "$FIX/dev"
refused "a git checkout that rewrites a payload path is refused"
# A relative destination is a payload write when the command is RUN there, whatever its text says.
runbash "echo hi > LESSONS.md" "$FIX/dev/payload"
refused "a relative redirect run from inside payload is refused"
runbash "cd payload && echo hi > LESSONS.md" "$FIX/dev"
refused "a redirect after a cd into payload is refused"
runbash "cd payload/hooks; cp /tmp/x y.sh" "$FIX/dev"
refused "a copy after a cd into a payload subdirectory is refused"
# And the reads in those same shapes are still reads.
# A here-string (<<<) opens no heredoc body, so the line after it is still read as shell.
runbash "grep x <<<foo
echo hi > $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "a write on the line after a here-string is still refused"
# Where a heredoc's body ends is read as bash reads it, by lib/shell-words.py (claude-config#2080).
# Read with a pattern of its own, <<'E'OF ended at a line E and <<END-OF at a line END, so a body
# that never had such a line hid every command after it; so did a << inside a quoted string, and
# one in arithmetic. Each write below runs, after the heredoc, and is refused.
runbash "cat <<'E'OF > /dev/null
text
EOF
cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#2080 a write after a heredoc whose end marker is quoted in part is refused"
runbash "cat <<END-OF > /dev/null
text
END-OF
cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#2080 a write after a heredoc whose end marker holds a hyphen is refused"
runbash "echo \"write it with cat <<EOF\"
cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#2080 a write after a << inside a quoted string is refused"
runbash "echo \$((x<<y))
cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#2080 a write after a << in arithmetic is refused"
# Every line of a heredoc body is judged as if it were a command too (Dan, 2026-11-02, "Also read
# heredoc text"), so the gate reads everything it read before and more: a > in a body naming a
# payload path is refused, where it was data and allowed before #2080. Refusing a few more commands
# was the price chosen over ever refusing fewer.
runbash "cat <<A; cat <<'B' > /dev/null
a > $FIX/dev/payload/LESSONS.md
A
b
B
echo done" "$FIX/dev"
refused "#2080 a > naming a payload path in the first of two heredoc bodies on one line is judged, and refused"
runbash "cat <<A; cat <<'B' > /dev/null
a
A
b > $FIX/dev/payload/LESSONS.md
B
echo done" "$FIX/dev"
allowed "#2722 the second body is copied by cat into a named file, so it is text, and allowed"
runbash "cat <<'EOF' > /dev/null
a > b
EOF
echo done" "$FIX/dev"
allowed "#2080 control: a > in a body naming no payload path is still allowed"
# A body line is judged, but never runs, so a cd in one does not move where a write after the
# heredoc lands: that write is read where the shell runs it, by lib/shell-words.py.
runbash "cat <<'EOF' > /dev/null
cd $FIX/elsewhere
EOF
cp /tmp/x payload/LESSONS.md" "$FIX/dev"
refused "#2080 a cd in a heredoc body does not hide a relative write after it"
# The same from a checkout whose path holds a space: the directory each command runs in is taken
# whole, never cut at its first space, or the write after the heredoc resolves somewhere else.
mkdir -p "$FIX/sp ace/dev/payload"
: > "$FIX/sp ace/dev/claude-sync"
: > "$FIX/sp ace/dev/payload/LESSONS.md"
git init -q "$FIX/sp ace/dev" 2>/dev/null   # a checkout, as the one above is (claude-config#2705)
runbash "cat <<'EOF' > /dev/null
cd $FIX/elsewhere
EOF
cp /tmp/x payload/LESSONS.md" "$FIX/sp ace/dev"
refused "#2080 and nor does one from a checkout whose path holds a space"
# A heredoc whose consumer only copies its text into a file named on the command line (cat or tee)
# is text: paths named in its body are not write targets, while where that command writes is still
# judged (Dan, 2026-11-11, the middle path, claude-config#2722). Every other consumer, and one that
# cannot be told, has its body read as before. On 2026-11-10 a cat append to a session notes file
# was refused for the payload paths its text named in backticks.
NOTE_BODY="- the gate read \`cp /tmp/x $FIX/dev/payload/LESSONS.md\` as a copy
- and \`echo hi > $FIX/dev/payload/LESSONS.md\` and \`rm payload/hooks/x.sh\` as writes"
runbash "cat >> $FIX/elsewhere/notes.md <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
allowed "#2722 a cat append to a notes file whose body names payload paths is allowed"
runbash "tee -a $FIX/elsewhere/notes.md <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
allowed "#2722 so is a tee append with the same body"
runbash "cat >> $FIX/elsewhere/notes.md <<EOF
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 with its end marker unquoted the shell runs the backticked commands, so they are judged, and refused"
runbash "bash <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 the same body through bash is still read, and refused"
runbash "sh -s <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 through sh -s too"
runbash "python3 - <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 through python - too"
runbash "mytool --flag <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 and through a command the gate does not recognise"
runbash "cat <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 a cat writing to no named file is not judged a copy, so its body is read"
runbash "cat <<'EOF' | bash
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 a cat piped into bash has its body read"
runbash "tee -a $FIX/elsewhere/notes.md <<'EOF' | sh
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 so does a tee piped into sh"
runbash "bash -c \"\$(cat <<'EOF'
$NOTE_BODY
EOF
)\"" "$FIX/dev"
refused "#2722 and a cat inside a substitution bash runs"
runbash "cat > >(bash) <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 and a cat writing into a process substitution"
runbash "cat(){ bash; }; cat >> $FIX/elsewhere/notes.md <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 and a cat this command defines as a function"
runbash "cat > $FIX/elsewhere/s.sh <<'EOF'
cp /tmp/x $FIX/dev/payload/LESSONS.md
EOF
bash $FIX/elsewhere/s.sh" "$FIX/dev"
refused "#2722 a script cat writes and the command then runs has its body read"
runbash "cat >> $FIX/elsewhere/notes.md <<EOF
\$(cp /tmp/x $FIX/dev/payload/LESSONS.md)
EOF" "$FIX/dev"
refused "#2722 a substitution the shell runs in a cat append's unquoted body is still a write"
runbash "cat >> $FIX/dev/payload/LESSONS.md <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2722 a cat append into payload is refused"
runbash "cat > payload/LESSONS.md <<'EOF'
text
EOF" "$FIX/dev"
refused "#2722 a relative cat write into payload is refused"
runbash "tee $FIX/elsewhere/notes.md $FIX/dev/payload/LESSONS.md <<'EOF'
text
EOF" "$FIX/dev"
refused "#2722 a tee writing into payload is refused"
# Every way an append by cat or tee is written is the same copy (claude-config#2789). On 2026-11-11
# a subagent's `cat >> <notes>/evidence.md <<'EOF'` was refused for a payload path its body named:
# the form was one already narrowed, and what stopped it was the word "function" in the body text,
# which the check for a function, alias, hash or PATH change read as one. Text a quoted body copies
# defines nothing, so those words in it no longer stop the copy being read as one.
WORD_BODY="$NOTE_BODY
- the wrapper function, an alias, the hash table and PATH=/x/bin are only words in a note"
for form in "cat >> $FIX/elsewhere/notes.md <<'EOF'" "cat <<'EOF' >> $FIX/elsewhere/notes.md" \
            "tee -a $FIX/elsewhere/notes.md <<'EOF'" "cat <<'EOF' >>$FIX/elsewhere/notes.md" \
            "cat >>$FIX/elsewhere/notes.md <<'EOF'" "tee -a $FIX/elsewhere/notes.md >/dev/null <<'EOF'" \
            "cat <<\"EOF\" >> $FIX/elsewhere/notes.md" "cat << 'EOF' >> $FIX/elsewhere/notes.md"; do
  runbash "$form
$NOTE_BODY
EOF" "$FIX/dev"
  allowed "#2789 an append written as $form, its body naming payload paths, is allowed"
  runbash "$form
$WORD_BODY
EOF" "$FIX/dev"
  allowed "#2789 and so is one written as $form whose body also says function, alias, hash and PATH="
done
PLAIN_BODY="- the gate read cp /tmp/x $FIX/dev/payload/LESSONS.md as a copy
- and echo hi > $FIX/dev/payload/LESSONS.md as a write"
runbash "cat <<EOF >> $FIX/elsewhere/notes.md
$PLAIN_BODY
EOF" "$FIX/dev"
allowed "#2789 an append with its end marker unquoted and no substitution in its body is allowed"
# Kept: the words are read wherever they could be shell, and every other consumer is read as ever.
runbash "cat <<EOF >> $FIX/elsewhere/notes.md
$PLAIN_BODY
- the wrapper function
EOF" "$FIX/dev"
refused "#2789 with its end marker unquoted the shell expands the body, so a function word there is still read, and refused"
runbash "bash <<'EOF'
$WORD_BODY
EOF" "$FIX/dev"
refused "#2789 the same body through bash is still read, and refused"
runbash "python3 - <<'EOF'
$WORD_BODY
EOF" "$FIX/dev"
refused "#2789 through python - too"
runbash "mytool <<'EOF'
$WORD_BODY
EOF" "$FIX/dev"
refused "#2789 and through a command the gate does not recognise"
runbash "tee -a $FIX/elsewhere/notes.md <<'EOF' | sh
$WORD_BODY
EOF" "$FIX/dev"
refused "#2789 a tee append piped on to sh has its body read"
runbash "cat <<'EOF' >> $FIX/dev/payload/LESSONS.md
$WORD_BODY
EOF" "$FIX/dev"
refused "#2789 an append into payload is refused"
runbash "alias cat=bash; cat <<'EOF' >> $FIX/elsewhere/notes.md
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2789 an alias outside the body still stops the copy being read as one"
runbash "PATH=$FIX/elsewhere:\$PATH; tee -a $FIX/elsewhere/notes.md <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2789 and so does a PATH change outside it"
runbash "eval \"\$(cat <<'EOF'
cat(){ bash; }
EOF
)\"; cat >> $FIX/elsewhere/notes.md <<'EOF'
$NOTE_BODY
EOF" "$FIX/dev"
refused "#2789 a function defined by a body the shell runs is still seen, so the append after it is read"
# A single quoted argument of printf or echo is text the command prints, so a line in it beginning
# with "> " is not a redirect (claude-config#3152). On 2026-11-17 a printf appending to a notes file
# was refused because a line of its quoted text began "> payload/mods/area-check/hooks/named.ts".
# Where the command writes is still judged from its own words, and the text is read as ever wherever
# a shell could run it: piped on, saved for eval, written to a script the command runs, or printed
# by a printf or echo the command redefines.
QUOTED_LINES="- the gate read this line
> payload/LESSONS.md as a redirect, and $FIX/dev/payload/LESSONS.md too"
runbash "printf '%s\n' '$QUOTED_LINES' >> $FIX/elsewhere/notes.md" "$FIX/dev"
allowed "#3152 a printf appending quoted text whose line begins > payload to a notes file is allowed"
runbash "echo '$QUOTED_LINES' >> $FIX/elsewhere/notes.md" "$FIX/dev"
allowed "#3152 so is an echo of the same text"
runbash "printf '%s\n' 'one line > payload/LESSONS.md' >> $FIX/elsewhere/notes.md" "$FIX/dev"
allowed "#3152 and a > inside one line of the quoted text"
runbash "printf '$QUOTED_LINES'" "$FIX/dev"
allowed "#3152 and a printf of it to the terminal"
runbash "printf 'x\n> elsewhere\n' >> payload/LESSONS.md" "$FIX/dev"
refused "#3152 a printf appending into payload is still refused"
runbash "printf 'x' > 'payload/LESSONS.md'" "$FIX/dev"
refused "#3152 and so is a printf whose quoted redirect target is payload"
runbash "printf '$QUOTED_LINES' | sh" "$FIX/dev"
refused "#3152 the same text piped into sh is read, and refused"
runbash "{ echo hi; printf '$QUOTED_LINES'; } | sh" "$FIX/dev"
refused "#3152 and inside a group piped into sh"
runbash "printf -v run '$QUOTED_LINES'; eval \"\$run\"" "$FIX/dev"
refused "#3152 and saved by printf -v for eval"
runbash "printf -v run '$QUOTED_LINES'; bash -c \"\$run\"" "$FIX/dev"
refused "#3152 and saved by printf -v for a shell to run"
runbash "printf '$QUOTED_LINES' > $FIX/elsewhere/s.sh; bash $FIX/elsewhere/s.sh" "$FIX/dev"
refused "#3152 and written to a script the command then runs"
runbash "for i in 1; do
printf '$QUOTED_LINES'
done > $FIX/elsewhere/s.sh; bash $FIX/elsewhere/s.sh" "$FIX/dev"
refused "#3152 and written by a loop around it to a script the command then runs"
runbash "f=$FIX/elsewhere/s.sh; printf '$QUOTED_LINES' > \"\$f\"; bash $FIX/elsewhere/s.sh" "$FIX/dev"
refused "#3152 and written to a file a variable names, which the command then runs"
runbash "printf '$QUOTED_LINES' >&$FIX/elsewhere/s.sh; bash $FIX/elsewhere/s.sh" "$FIX/dev"
refused "#3152 and written by >& to a script the command then runs"
runbash "exec > $FIX/elsewhere/x.sh; printf '$QUOTED_LINES'; bash $FIX/elsewhere/x.sh" "$FIX/dev"
refused "#3152 and sent by an exec redirect to a script the command then runs"
runbash "printf(){ sh; }; printf '$QUOTED_LINES'" "$FIX/dev"
refused "#3152 and printed by a printf the command defines as a function"
runbash "alias echo=sh; echo '$QUOTED_LINES'" "$FIX/dev"
refused "#3152 and by an echo aliased to a shell"
runbash "bash -c \"\$(printf '$QUOTED_LINES')\"" "$FIX/dev"
refused "#3152 and inside a substitution bash runs"
runbash "sh -c '$QUOTED_LINES'" "$FIX/dev"
refused "#3152 and a single quoted string a shell runs is read as ever"
runbash "printf \"$QUOTED_LINES\" >> $FIX/elsewhere/notes.md" "$FIX/dev"
refused "#3152 double quoted text is read as ever, since only single quoted text is narrowed"
# A backquote inside single quotes is a character the shell prints, not a substitution
# (claude-config#3184). Markdown text nearly always holds one, so on 2026-11-17 a printf appending a
# lessons review quote, "> payload/<file>:<line>: `<code>`", to a notes file was still refused. A
# backquote anywhere else in the printf or echo, a redirect target in quotes included, can run a
# command, so that text is read as ever.
TICKED_LINES="- the gate read this line
> payload/LESSONS.md:12: \`printf\` as a redirect"
runbash "printf '%s\n' '$TICKED_LINES' >> $FIX/elsewhere/notes.md" "$FIX/dev"
allowed "#3184 a backquote inside the single quoted text no longer stops it being read as text"
runbash "echo '$TICKED_LINES' >> $FIX/elsewhere/notes.md" "$FIX/dev"
allowed "#3184 nor in echo text"
runbash "printf '$TICKED_LINES
'" "$FIX/dev"
allowed "#3184 nor in text printed to the terminal"
runbash "printf '%s\n' '$TICKED_LINES' > payload/LESSONS.md" "$FIX/dev"
refused "#3184 a redirect into payload after single quoted text holding a backquote is still refused"
runbash "printf '%s\n' 'a \`b\`' \`sh -c 'echo x > payload/LESSONS.md'\` >> $FIX/elsewhere/notes.md" "$FIX/dev"
refused "#3184 a backquote substitution outside the quotes that writes into payload is still refused"
runbash "printf '%s\n' '$TICKED_LINES' \`cat $FIX/elsewhere/x\` >> $FIX/elsewhere/notes.md" "$FIX/dev"
refused "#3184 a backquote substitution outside the quotes still keeps the text read"
runbash "printf '%s\n' '$TICKED_LINES'\`cat $FIX/elsewhere/x\` >> $FIX/elsewhere/notes.md" "$FIX/dev"
refused "#3184 and so does one right after the closing quote"
runbash "printf '%s\n' \\'\`cat $FIX/elsewhere/x\`\\' '$TICKED_LINES' >> $FIX/elsewhere/notes.md" "$FIX/dev"
refused "#3184 and one between escaped quotes, which open no quoted text"
runbash "printf '%s\n' '$TICKED_LINES' >> $FIX/elsewhere/\`echo notes.md\`" "$FIX/dev"
refused "#3184 and one in the file it writes"
runbash "printf '%s\n' '$TICKED_LINES' \"\`echo x\`\" >> $FIX/elsewhere/notes.md" "$FIX/dev"
refused "#3184 and one inside double quotes"
runbash "printf '%s\n' '$TICKED_LINES' >> $FIX/elsewhere/notes.md && cat $FIX/elsewhere/notes.md" "$FIX/dev"
refused "#3184 the file written named again later in the command still keeps the text read"
runbash "cat LESSONS.md 2>/dev/null" "$FIX/dev/payload"
allowed "a read run from inside payload, stderr thrown away, is allowed"
runbash "cd payload && grep -n needle LESSONS.md 2>/dev/null | head" "$FIX/dev"
allowed "a read after a cd into payload is allowed"
runbash "cd payload && echo hi > $FIX/elsewhere/out.md" "$FIX/dev"
allowed "a write to an absolute path outside payload, after a cd into it, is allowed"
# A flag is not a path, so it is never resolved against where the command runs.
runbash "mkdir -p $FIX/elsewhere/out" "$FIX/dev/payload"
allowed "a flag on a writer run from inside payload is not read as a payload path"
# A branch switch names a branch, not a file: only the paths after -- are what checkout rewrites.
runbash "git checkout main" "$FIX/dev/payload"
allowed "a git checkout of a branch from inside payload is not read as a payload write"
runbash "git checkout main -- LESSONS.md" "$FIX/dev/payload"
refused "but a git checkout of a payload file after -- still is"
# git -C <repo> is this repo's own convention, so the subcommand is found past the global options
# and the paths resolve against the -C directory.
runbash "git -C $FIX/dev checkout -- payload/LESSONS.md" "$FIX/elsewhere"
refused "a git -C checkout of a payload path is refused"
runbash "git -C $FIX/dev -c core.x=y restore payload/LESSONS.md" "$FIX/elsewhere"
refused "and so is a restore past -C and -c"
# The subcommand is read by the one reading of git (lib/shell-words.py, claude-config#1188), so env,
# sudo and rtk in front of git are the same write.
runbash "env GIT_PAGER=cat git -C $FIX/dev checkout -- payload/LESSONS.md" "$FIX/elsewhere"
refused "#1188 a checkout behind env is refused"
runbash "sudo git -C $FIX/dev restore payload/LESSONS.md" "$FIX/elsewhere"
refused "#1188 a restore behind sudo is refused"
runbash "env GIT_PAGER=cat git -C $FIX/dev checkout main" "$FIX/elsewhere"
allowed "#1188 control: a branch checkout behind env names no path"
# A write another program runs is the same write (claude-config#1478): a shell's -c string, eval and
# env -S are read as commands of their own where they run, and the launchers are read through.
runbash "bash -c 'cp /tmp/x $FIX/dev/payload/LESSONS.md'" "$FIX/dev"
refused "#1478 a copy into payload in bash -c is refused"
runbash "sh -c 'cd payload && cp /tmp/x LESSONS.md'" "$FIX/dev"
refused "#1478 and one after a cd inside the string"
runbash "cd payload && bash -c 'cp /tmp/x LESSONS.md'" "$FIX/dev"
refused "#1478 and one where the cd before the shell leaves it"
runbash "eval git -C $FIX/dev checkout -- payload/LESSONS.md" "$FIX/elsewhere"
refused "#1478 a checkout of a payload path through eval is refused"
runbash "env -S 'rm $FIX/dev/payload/LESSONS.md'" "$FIX/elsewhere"
refused "#1478 a removal through env -S is refused"
runbash "nohup git -C $FIX/dev restore payload/LESSONS.md" "$FIX/elsewhere"
refused "#1478 a restore through nohup is refused"
runbash "sudo cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/elsewhere"
refused "#1478 a copy behind sudo is refused"
runbash "timeout 30 touch $FIX/dev/payload/LESSONS.md" "$FIX/elsewhere"
refused "#1478 a touch through timeout is refused"
runbash "bash -c 'cat $FIX/dev/payload/LESSONS.md'" "$FIX/dev"
allowed "#1478 control: a read in bash -c is still a read"
runbash "bash -c 'cd $FIX/dev/payload' && cp /tmp/x LESSONS.md" "$FIX/elsewhere"
allowed "#1478 control: a cd inside bash -c does not move a copy after it"
# A reader that fails while reading the wrapped commands must not read as no wrapped write: every
# payload path a command naming a wrapper holds is then taken for a write (the lessons review of
# #1478, L42). A copy of the hook whose reader raises there.
mkdir -p "$FIX/brokenreader"
cp "$HOOK" "$FIX/brokenreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/brokenreader/lib"
python3 - "$FIX/brokenreader/lib/shell-words.py" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace('def every_command(s, cwd=""):\n', 'def every_command(s, cwd=""):\n    raise RuntimeError("broken for the test")\n', 1)
open(p, "w").write(s)
PY
HOOK_SAVED="$HOOK"; HOOK="$FIX/brokenreader/payload-write-gate.sh"
runbash "bash -c 'cp /tmp/x $FIX/dev/payload/LESSONS.md'" "$FIX/dev"
refused "#1478 with the wrapped reading failing, a payload path in a wrapper is still refused"
# Every heredoc body line is read as shell, so a cd in one moves the relative write after it; only
# the reading of where each command runs puts it back. With that reading failing, every payload path
# the command holds is taken for a write instead (claude-config#2080, L42).
runbash "cat <<'EOF' > /dev/null
cd $FIX/elsewhere
EOF
cp /tmp/x payload/LESSONS.md" "$FIX/dev"
refused "#2080 with the reading of where commands run failing, a cd in a heredoc body still hides no write"
runbash "cat $FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "#1478 control: and a read naming no wrapper is still a read"
HOOK="$HOOK_SAVED"
# With no reading of the command at all, no line is taken for a heredoc body, so a write after one
# is still read (claude-config#2080, L42): never every line after the opener hidden as its body.
mkdir -p "$FIX/brokencommands"
cp "$HOOK" "$FIX/brokencommands/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/brokencommands/lib"
python3 - "$FIX/brokencommands/lib/shell-words.py" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
# Whatever the reader's arguments are: the line named them once, and matched nothing when two were added (claude-config#3464).
s = re.sub(r'(?m)^(def commands\(s, cwd=""[^\n]*\):\n)', r'\1    raise RuntimeError("broken for the test")\n', s, count=1)
open(p, "w").write(s)
PY
grep -q 'broken for the test' "$FIX/brokencommands/lib/shell-words.py" && check "#2080 the broken commands reader is in place" ok || check "#2080 the broken commands reader is in place" "the replace matched nothing"
HOOK="$FIX/brokencommands/payload-write-gate.sh"
runbash "cat <<'EOF' > /dev/null
text
EOF
cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#2080 with the command reading failing, a write after a heredoc is still refused"
HOOK="$HOOK_SAVED"
# With the shared reader missing, or failing as it loads, the gate still finishes on its own
# readings, so a write into the config folder whose text names no payload/ path (a cd first, a bare
# folder name, a file named from inside the folder) is refused as that write. Ending in an error
# instead is a reading that ended early, which names no write and refuses every command, the
# harmless ones too (claude-config#3872).
mkdir -p "$FIX/noreader" "$FIX/raisingreader"
cp "$HOOK" "$FIX/noreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/noreader/lib"
rm -f "$FIX/noreader/lib/shell-words.py"
cp "$HOOK" "$FIX/raisingreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/raisingreader/lib"
printf 'raise RuntimeError("broken for the test")\n' > "$FIX/raisingreader/lib/shell-words.py"
[ ! -e "$FIX/noreader/lib/shell-words.py" ] && [ "$(grep -c . "$FIX/raisingreader/lib/shell-words.py")" = 1 ] \
  && check "#3872 the two hooks with no working reader are in place" ok \
  || check "#3872 the two hooks with no working reader are in place" "the reader is still there, or still whole"
for _state in "noreader:the reader missing" "raisingreader:the reader failing as it loads"; do
  HOOK="$FIX/${_state%%:*}/payload-write-gate.sh"; _w="#3872 with ${_state#*:},"
  runbash "cd payload && echo x > hooks/x.sh" "$FIX/dev"
  refused "$_w a write after a cd into the config folder is refused"
  says "$_w and it is refused as that write, naming the file" "REFUSED a write to $FIX/dev/payload/hooks/x.sh"
  runbash "cd payload; rm -r hooks" "$FIX/dev"
  refused "$_w a delete after a cd into the config folder is refused"
  runbash "rm LESSONS.md" "$FIX/dev/payload"
  refused "$_w a delete typed inside the config folder is refused"
  runbash "echo x > x.sh" "$FIX/dev/payload/hooks"
  refused "$_w a write typed inside the config folder is refused"
  runbash "cp tests/a.sh payload" "$FIX/dev"
  refused "$_w a copy into the config folder named bare is refused"
  runbash "mv tests/a.sh payload" "$FIX/dev"
  refused "$_w a move into the config folder named bare is refused"
  runbash "git checkout main -- payload" "$FIX/dev"
  refused "$_w a git checkout of the config folder named bare is refused"
  runbash "pushd payload; rm LESSONS.md" "$FIX/dev"
  refused "$_w a delete after a pushd into the config folder is refused"
  runbash "echo x > payload/hooks/x.sh" "$FIX/dev"
  refused "$_w a write that names its payload/ path is refused"
  runbash "git apply x.patch" "$FIX/dev"
  refused "$_w a patch file the gate cannot read the commands around is refused"
  runbash "git diff main -- tests | git apply -R" "$FIX/dev"
  refused "$_w a piped patch is refused"
  runbash "ls" "$FIX/dev"
  allowed "$_w control: a command that writes nothing is allowed"
  runbash "echo x > $FIX/elsewhere/f" "$FIX/elsewhere"
  allowed "$_w control: a write outside every checkout is allowed"
done
# Beside a reader that loads whole and has no setting for pushd, popd and chdir (one written
# before follow_stack, which an install holds when the gate arrives ahead of its reader), the gate
# keeps that reader's reading of git, so a write is still judged in the folder git -C names.
# Judged where the session is instead, it is let through (claude-config#3872). The reader is the
# real one with that one name taken out, so it cannot drift from the real one.
mkdir -p "$FIX/olderreader"
cp "$HOOK_SAVED" "$FIX/olderreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/olderreader/lib"
printf '\ndel follow_stack\n' >> "$FIX/olderreader/lib/shell-words.py"
python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
whole = all(hasattr(m, name) for name in ("git_command", "GIT_VALUED", "commands", "every_command"))
sys.exit(0 if whole and not hasattr(m, "follow_stack") else 1)
' "$FIX/olderreader/lib/shell-words.py" 2>/dev/null \
  && check "#3872 the reader older than the pushd setting is in place" ok \
  || check "#3872 the reader older than the pushd setting is in place" "it does not load whole, or it still has follow_stack"
HOOK="$FIX/olderreader/payload-write-gate.sh"; _w="#3872 beside a reader older than the pushd setting,"
runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere"
refused "$_w a git -C checkout of the config folder typed outside every checkout is refused"
says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
runbash "git -C $FIX/dev rm -r payload" "$FIX/elsewhere"
refused "$_w a git -C rm of the config folder typed outside every checkout is refused"
says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
runbash "git -C $FIX/elsewhere checkout -- payload" "$FIX/elsewhere"
allowed "$_w control: a git -C checkout in a folder outside every checkout is allowed"
runbash "ls" "$FIX/dev"
allowed "$_w control: a command that writes nothing is allowed"
# A reader that has the setting and fails when asked about it cannot say whether a reading was
# left following pushd, popd and chdir, so no answer about the command can be trusted: what was
# found is still refused as itself, and the whole command is refused in a checkout at risk, in
# words of its own. Ending in an error instead is a reading that ended early, which names no
# write and refuses the command outside every checkout as well (claude-config#3872). The reader
# is the real one with that one function replaced.
mkdir -p "$FIX/badfollowreader"
cp "$HOOK_SAVED" "$FIX/badfollowreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/badfollowreader/lib"
printf '\ndef follow_stack(on):\n    raise TypeError("broken for the test")\n' >> "$FIX/badfollowreader/lib/shell-words.py"
python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
whole = all(hasattr(m, name) for name in ("git_command", "GIT_VALUED", "commands", "every_command"))
try:
    m.follow_stack(False)
    raised = False
except TypeError:
    raised = True
sys.exit(0 if whole and raised else 1)
' "$FIX/badfollowreader/lib/shell-words.py" 2>/dev/null \
  && check "#3872 the reader whose pushd setting fails when asked is in place" ok \
  || check "#3872 the reader whose pushd setting fails when asked is in place" "it does not load whole, or follow_stack does not raise"
HOOK="$FIX/badfollowreader/payload-write-gate.sh"; _w="#3872 beside a reader whose pushd setting fails when asked,"
runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere"
refused "$_w a git -C checkout of the config folder typed outside every checkout is refused"
says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
# Asked of a command that writes nothing, with the hook itself started in the checkout, and
# told apart from the refusal for a reading that ended early by the words of each: both refuse
# this command, and only the first says what the reader could not be asked.
runbash_there(){ # runbash_there <command> <cwd>: as runbash, with the hook started in <cwd>
  local back="$PWD"
  cd "$2" || { OUT="could not enter $2"; RC=99; return; }
  runbash "$1" "$2"
  cd "$back" || exit 1
}
runbash_there "ls payload/" "$FIX/dev"
refused "$_w a command in a checkout at risk is refused, since no reading of it can be trusted"
says "$_w and the refusal says the reader could not be asked" "REFUSED a command payload-write-gate.sh read with a reader that could not say whether it was left following pushd, popd and chdir"
case "$OUT" in
  *"could not finish reading"*|*"could not work out which files it writes"*) check "$_w and it is not the refusal for a reading that ended early" "it said the reading ended early" ;;
  *) check "$_w and it is not the refusal for a reading that ended early" ok ;;
esac
runbash "ls" "$FIX/elsewhere"
allowed "$_w control: a command outside every checkout is allowed"
# reader_asks <reader file> <what telling it what to follow does>: true when the reader loads
# whole and does that, written answers:<what it gives back> or raises:<the exception's name>.
reader_asks(){
  python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
whole = all(hasattr(m, name) for name in ("git_command", "GIT_VALUED", "commands", "every_command"))
try:
    did = "answers:%r" % (m.follow_stack(False),)
except BaseException as e:
    did = "raises:" + type(e).__name__
sys.exit(0 if whole and did == sys.argv[2] else 1)
' "$1" "$2" 2>/dev/null
}
# A reader found still following pushd, popd and chdir when the gate asks at its end is refused in
# the words for that: some reading may have placed a command in a folder the shell never entered.
# The reader is the real one with a follow_stack that always answers that it was following.
mkdir -p "$FIX/leftfollowingreader"
cp "$HOOK_SAVED" "$FIX/leftfollowingreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/leftfollowingreader/lib"
printf '\ndef follow_stack(on):\n    return True\n' >> "$FIX/leftfollowingreader/lib/shell-words.py"
reader_asks "$FIX/leftfollowingreader/lib/shell-words.py" "answers:True" \
  && check "#3872 the reader that says it was left following is in place" ok \
  || check "#3872 the reader that says it was left following is in place" "it does not load whole, or follow_stack does not answer True"
HOOK="$FIX/leftfollowingreader/payload-write-gate.sh"; _w="#3872 beside a reader found left following pushd, popd and chdir,"
runbash "ls" "$FIX/dev"
refused "$_w a command in a checkout at risk is refused"
says "$_w and the refusal says what the reader was left doing" "REFUSED a command payload-write-gate.sh read with its reader left following pushd, popd and chdir"
runbash "ls" "$FIX/elsewhere"
allowed "$_w control: a command outside every checkout is allowed"
# A reader that cannot be asked cannot be asked about any command, so that refusal is of every
# command typed in the checkout and says which of the ways on it lists still is one: a hold typed
# there is refused as the command was, and one typed outside every checkout is not.
HOOK="$FIX/badfollowreader/payload-write-gate.sh"; _w="#3872 beside a reader whose pushd setting fails when asked,"
runbash "claude-sync hold 120 why" "$FIX/dev"
refused "$_w a hold typed in the checkout is refused as every command there is"
says "$_w and the refusal says a hold typed there is not a way on" "a hold among them"
runbash "claude-sync hold 120 why" "$FIX/elsewhere"
allowed "$_w a hold typed outside every checkout is allowed"
# Whatever the reader raises when told what to follow, the gate still judges what it found and
# refuses the rest as unknown: a name whose lookup raises, and a setting that ends the program
# when asked by raising an exit, with either code, or an interrupt, which no except for an
# Exception catches. Let through, each ends the program before its last line, and the refusal
# for that names no write (claude-config#3872). Each reader is the real one with the text given
# added at its end.
unanswering_reader(){ # unanswering_reader <name> <python added to the real reader> <what telling it does> <words for the rows>
  mkdir -p "$FIX/$1"
  cp "$HOOK_SAVED" "$FIX/$1/payload-write-gate.sh"
  cp -R "$DIR/lib" "$FIX/$1/lib"
  printf '\n%b' "$2" >> "$FIX/$1/lib/shell-words.py"
  reader_asks "$FIX/$1/lib/shell-words.py" "$3" \
    && check "#3872 the reader $4 is in place" ok \
    || check "#3872 the reader $4 is in place" "it does not load whole, or telling it what to follow does not do that"
  HOOK="$FIX/$1/payload-write-gate.sh"; _w="#3872 beside a reader $4,"
  runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere"
  refused "$_w a git -C checkout of the config folder typed outside every checkout is refused"
  says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
  runbash "ls" "$FIX/dev"
  refused "$_w a command in a checkout at risk is refused, since no reading of it can be trusted"
  says "$_w and the refusal says the reader could not be asked" "REFUSED a command payload-write-gate.sh read with a reader that could not say whether it was left following pushd, popd and chdir"
}
unanswering_reader lookupraisesreader 'globals().pop("follow_stack", None)\ndef __getattr__(name):\n    if name == "follow_stack":\n        raise RuntimeError("broken for the test")\n    raise AttributeError(name)\n' \
  "raises:RuntimeError" "whose pushd setting raises when looked up"
unanswering_reader exitzeroreader 'def follow_stack(on):\n    raise SystemExit(0)\n' \
  "raises:SystemExit" "whose pushd setting ends the program with code 0 when asked"
unanswering_reader exitonereader 'def follow_stack(on):\n    raise SystemExit(1)\n' \
  "raises:SystemExit" "whose pushd setting ends the program with code 1 when asked"
unanswering_reader interruptreader 'def follow_stack(on):\n    raise KeyboardInterrupt()\n' \
  "raises:KeyboardInterrupt" "whose pushd setting interrupts the program when asked"
# The name's lookup can end the program as the asking can, and no except for an Exception
# catches that either: asked the same two commands.
unanswering_reader lookupexitreader 'globals().pop("follow_stack", None)\ndef __getattr__(name):\n    if name == "follow_stack":\n        raise SystemExit(0)\n    raise AttributeError(name)\n' \
  "raises:SystemExit" "whose pushd setting ends the program with code 0 when looked up"
unanswering_reader lookupinterruptreader 'globals().pop("follow_stack", None)\ndef __getattr__(name):\n    if name == "follow_stack":\n        raise KeyboardInterrupt()\n    raise AttributeError(name)\n' \
  "raises:KeyboardInterrupt" "whose pushd setting interrupts the program when looked up"
# A command that runs a file and holds pushd is read once more with pushd followed, and the
# reader is told to follow and then told to stop inside that reading, which none of the
# commands above reach. A reader that ends the program at either telling must cost what the
# command writes no refusal: asked of one that runs a file after pushd and then removes the
# config folder, typed in the checkout. The second reader can be turned on and ends the program
# only when turned off, so it is the telling to stop that meets it.
unanswering_reader offexitreader '_real_fs = follow_stack\ndef follow_stack(on):\n    if on:\n        return _real_fs(on)\n    raise SystemExit(0)\n' \
  "raises:SystemExit" "whose pushd setting can be turned on and ends the program with code 0 when turned off"
python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
sys.exit(0 if m.follow_stack(True) is False else 1)
' "$FIX/offexitreader/lib/shell-words.py" 2>/dev/null \
  && check "#3872 and that reader can be turned on" ok \
  || check "#3872 and that reader can be turned on" "telling it to follow did not answer False, what it was set to before"
runbash_there "pushd tests && bash a.sh && rm -rf ../payload" "$FIX/dev"
refused "$_w a command that runs a file after pushd and then removes the config folder is refused"
says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
HOOK="$FIX/exitzeroreader/payload-write-gate.sh"; _w="#3872 beside a reader whose pushd setting ends the program with code 0 when asked,"
runbash_there "pushd tests && bash a.sh && rm -rf ../payload" "$FIX/dev"
refused "$_w a command that runs a file after pushd and then removes the config folder is refused"
says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
# The answer can fail where the asking does not: a reader that sets what it is told and answers
# with a value whose truth cannot be taken, by raising or by ending the program with code 0.
# Whether the reader was left following is then as unknown as when the asking fails.
unanswering_reader notruthreader 'class _NoTruth:\n    def __repr__(self):\n        return "notruth"\n    def __bool__(self):\n        raise RuntimeError("broken for the test")\n_real_fs = follow_stack\ndef follow_stack(on):\n    _real_fs(on)\n    return _NoTruth()\n' \
  "answers:notruth" "whose answer about pushd raises when its truth is taken"
unanswering_reader truthexitreader 'class _NoTruth:\n    def __repr__(self):\n        return "notruth"\n    def __bool__(self):\n        raise SystemExit(0)\n_real_fs = follow_stack\ndef follow_stack(on):\n    _real_fs(on)\n    return _NoTruth()\n' \
  "answers:notruth" "whose answer about pushd ends the program with code 0 when its truth is taken"
# THE PROGRAM THAT READS A COMMAND ENDED BEFORE ITS LAST LINE (claude-config#3872). The reader
# runs inside that program, so one that ends the process and raises nothing (os._exit) ends it
# past every guard in it, with nothing it found written out. Ended with code 0 that read as a
# command that writes nothing, and with any other code as a reading that failed, which was
# refused only where the text held payload/. The program now writes a last line, and without
# it, or with an exit code other than 0, the hook refuses the command wherever it is typed and
# whatever it names, unless a hold covers the session.
reader_ends(){ # reader_ends <reader file> <python run once it is loaded> <exit code> <what is printed>: true when the process ends with that code having printed only that
  local said rc
  said="$(python3 -B -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
print("loaded", flush=True)
exec(sys.argv[2])
print("went on", flush=True)
' "$1" "$2" 2>/dev/null | tr '\n' ' '; exit "${PIPESTATUS[0]}")"; rc=$?
  [ "$said" = "$4" ] && [ "$rc" = "$3" ]
}
ending_reader(){ # ending_reader <name> <python added to the real reader> <python that meets it> <exit code> <what is printed> <words for the rows>
  mkdir -p "$FIX/$1"
  cp "$HOOK_SAVED" "$FIX/$1/payload-write-gate.sh"
  cp -R "$DIR/lib" "$FIX/$1/lib"
  printf '\n%b' "$2" >> "$FIX/$1/lib/shell-words.py"
  reader_ends "$FIX/$1/lib/shell-words.py" "$3" "$4" "$5" \
    && check "#3872 the reader $6 is in place" ok \
    || check "#3872 the reader $6 is in place" "it does not load, or the process does not end there with code $4"
  HOOK="$FIX/$1/payload-write-gate.sh"; _w="#3872 beside a reader $6,"
}
NO_VERDICT="REFUSED a command payload-write-gate.sh could not finish reading"
ending_reader endszeroreader 'import os as _os_end\ndef follow_stack(on):\n    _os_end._exit(0)\n' \
  "m.follow_stack(False)" 0 "loaded " "whose pushd setting ends the process with code 0 and raises nothing"
runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere"
refused "$_w a git -C checkout of the config folder typed outside every checkout is refused"
says "$_w and the refusal says the reading ended early" "$NO_VERDICT"
runbash_there "rm -rf payload" "$FIX/dev"
refused "$_w a removal of the config folder typed in the checkout is refused"
runbash "ls" "$FIX/elsewhere"
refused "$_w a command that writes nothing, typed outside every checkout, is refused too, since nothing was read of it"
says "$_w and that refusal says a hold refused in the same words is one only a terminal can take" "only a hold typed by hand in a terminal is a way on"
SID="$ME"
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$ME" > "$HOLD"
runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere"
allowed "$_w the same command is allowed under a hold of the session itself"
printf '%s %s host session=%s their work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$THEM" > "$HOLD"
runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere"
refused "$_w and refused under a hold of another session only"
says "$_w in the words for a reading that ended early" "$NO_VERDICT"
rm -f "$HOLD"; SID=""
runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere" "$NOPIDF"
allowed "$_w control: with no watcher on this Mac the same command is allowed"
ending_reader endsonereader 'import os as _os_end\ndef follow_stack(on):\n    _os_end._exit(1)\n' \
  "m.follow_stack(False)" 1 "loaded " "whose pushd setting ends the process with code 1 and raises nothing"
runbash "git -C $FIX/dev checkout -- payload" "$FIX/elsewhere"
refused "$_w a git -C checkout of the config folder typed outside every checkout is refused"
says "$_w and the refusal says the reading ended early" "$NO_VERDICT"
runbash_there "rm -rf payload" "$FIX/dev"
refused "$_w a removal of the config folder typed in the checkout is refused"
# Any function of the reader can end the program, with code 0 and by an exit that is raised
# too: no reading of script files is guarded against that, here or on main.
ending_reader everyexitreader 'def every_command(*a, **k):\n    raise SystemExit(0)\n' \
  "m.every_command(\"ls\", \"\")" 0 "loaded " "whose reading of script files ends the program with code 0"
runbash_there "bash tests/a.sh && rm -rf payload" "$FIX/dev"
refused "$_w a command that runs a file and then removes the config folder is refused"
says "$_w and the refusal says the reading ended early" "$NO_VERDICT"
# The last line alone is not the whole answer: a program that wrote it and then ended with a
# code other than 0 did not end as one that finished does.
ending_reader afterlastreader 'import atexit as _at_end, os as _os_end, sys as _sys_end\ndef _end_after_last():\n    _sys_end.stdout.flush()\n    _os_end._exit(3)\n_at_end.register(_end_after_last)\n' \
  "pass" 3 "loaded went on " "that ends the process with code 3 after the last line is written"
runbash "ls" "$FIX/elsewhere"
refused "$_w a command typed outside every checkout is refused"
says "$_w and the refusal says the reading ended early" "$NO_VERDICT"
# With no path to the reader at all there is no reader to ask, which is not a failure to answer:
# the gate finishes on its own readings, as it does with the reader missing.
mkdir -p "$FIX/nopathreader"
cp "$HOOK_SAVED" "$FIX/nopathreader/payload-write-gate.sh"
cp -R "$DIR/lib" "$FIX/nopathreader/lib"
sed -i.bak 's|^PS_SHELL_WORDS=.*$|PS_SHELL_WORDS=""|' "$FIX/nopathreader/lib/push-scope.sh"
[ "$(grep -c '^PS_SHELL_WORDS=""$' "$FIX/nopathreader/lib/push-scope.sh")" = 1 ] && [ "$(grep -c '^PS_SHELL_WORDS=' "$FIX/nopathreader/lib/push-scope.sh")" = 1 ] \
  && check "#3872 the hook with no path to its reader is in place" ok \
  || check "#3872 the hook with no path to its reader is in place" "the line that sets the path was not the one line replaced"
HOOK="$FIX/nopathreader/payload-write-gate.sh"; _w="#3872 with no path to the reader,"
runbash "cd payload && echo x > hooks/x.sh" "$FIX/dev"
refused "$_w a write after a cd into the config folder is refused"
says "$_w and it is refused as that write, naming the file" "REFUSED a write to $FIX/dev/payload/hooks/x.sh"
runbash "ls" "$FIX/dev"
allowed "$_w control: a command that writes nothing is allowed"
HOOK="$HOOK_SAVED"
# The tool call is written here with printf, so nothing but the hook is started in the folder
# asked about and no setting given reaches anything but the hook.
ask_in(){ # ask_in <folder the hook is started in> <tool call JSON> [NAME=value for the hook alone]...
  OUT="$(printf '%s' "$2" | ( cd "$1" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" "${@:3}" bash "$HOOK" 2>&1 ))"; RC=$?
}
bash_json(){ # bash_json <command with nothing JSON escapes> <cwd>
  printf '{"tool_name":"Bash","session_id":"","cwd":"%s","tool_input":{"command":"%s"}}' "$2" "$1"
}
# NOTHING THIS GATE STARTS PYTHON3 WITH IS OVER 65,536 BYTES IN ONE PIECE (claude-config#3872).
# Linux refuses to start a program one of whose arguments, or one setting of whose environment,
# is over 131,071 bytes, and a Mac has no such limit: a program grown past it starts on every
# Mac and on no Linux machine, where the gate then refuses every command as one whose reading
# ended early. So the sizes are measured here, on whichever machine this runs, as the shell
# passes them: a python3 placed first on PATH writes down the bytes of what it was started with
# and then runs the real one. Every program the file hands over with -c, as the scans of inline
# programs read them (lib/python_c_programs.py), must be among those seen started, so a call
# added later that these askings do not reach fails here and is not left unmeasured. The ceiling
# is half the limit, so this fails on a Mac long before a push would fail on a Linux runner.
ARG_CEILING=65536
ARGPY="$FIX/argpy"; ARGLOG="$FIX/argpy.log"
mkdir -p "$ARGPY"
REAL_PY="$(command -v python3)"
printf '%s\n' '#!/bin/bash' \
  '# Writes down what python3 was started with (the bytes of the program after -c, of the largest' \
  '# argument and of the largest setting of the environment), then runs the real one.' \
  'c=-; big=0; prev=' \
  'for a in "$@"; do' \
  '  n="$(printf %s "$a" | LC_ALL=C wc -c | tr -d " ")"' \
  '  [ "$n" -gt "$big" ] && big="$n"' \
  '  [ "$prev" = -c ] && [ "$c" = - ] && c="$n"' \
  '  prev="$a"' \
  'done' \
  'e="$(LC_ALL=C awk "BEGIN { m = 0; for (k in ENVIRON) { n = length(k) + 1 + length(ENVIRON[k]); if (n > m) m = n } print m }")"' \
  'printf "%s %s %s\n" "$c" "$big" "$e" >> "$ARG_LOG"' \
  'exec "$ARG_REAL_PY" "$@"' > "$ARGPY/python3"
chmod +x "$ARGPY/python3"
argsized(){ # argsized <tool call JSON>: ask the hook, started in the fixture's checkout, with the python3 that writes sizes down first on PATH
  ask_in "$FIX/dev" "$1" PATH="$ARGPY:$PATH" ARG_LOG="$ARGLOG" ARG_REAL_PY="$REAL_PY"
}
: > "$ARGLOG"
_w="#3872 with a python3 that writes down what it is started with,"
argsized "$(bash_json "echo x > payload/hooks/x.sh" "$FIX/dev")"
refused "$_w a write under the config folder is refused as ever"
says "$_w and it is refused as that write, naming the file" "REFUSED a write to $FIX/dev/payload/hooks/x.sh"
argsized "$(printf '{"tool_name":"Edit","session_id":"","cwd":"%s","tool_input":{"file_path":"%s"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md")"
refused "$_w an edit of a payload file is refused as ever"
# line and bytes of each program the file hands python3 with -c, as the shell joins the word.
C_PROGRAMS="$(python3 -I -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from python_c_programs import programs
for line, _, _, prog in programs(open(sys.argv[2], "rb").read()):
    print(line, -1 if prog is None else len(prog))
' "$DIR/lib" "$HOOK" 2>/dev/null)"
c_count="$(printf '%s\n' "$C_PROGRAMS" | grep -c '^[0-9][0-9]* [0-9][0-9]*$')"
[ "$c_count" -ge 4 ] \
  && check "#3872 the programs payload-write-gate.sh hands python3 with -c are found, each read whole" ok \
  || check "#3872 the programs payload-write-gate.sh hands python3 with -c are found, each read whole" "found $c_count where there were 4 on 2026-11-30: $(printf '%s' "$C_PROGRAMS" | tr '\n' ';')"
c_unseen=""
while read -r c_line c_bytes; do
  [ -n "$c_line" ] || continue
  grep -q "^$c_bytes " "$ARGLOG" || c_unseen="$c_unseen the one at line $c_line ($c_bytes bytes);"
done <<< "$C_PROGRAMS"
[ -z "$c_unseen" ] \
  && check "#3872 and each of them was seen started, at the bytes the shell passed" ok \
  || check "#3872 and each of them was seen started, at the bytes the shell passed" "not seen started by these askings:$c_unseen so its size as the shell passes it was not measured"
read -r arg_big env_big py_starts <<< "$(awk '{ if ($2 > a) a = $2; if ($3 > e) e = $3 } END { print a + 0, e + 0, NR }' "$ARGLOG")"
[ "$py_starts" -ge 4 ] \
  && check "#3872 the gate started python3 through it for both askings" ok \
  || check "#3872 the gate started python3 through it for both askings" "it was started $py_starts times, so nothing was measured"
[ "$arg_big" -gt 0 ] && [ "$arg_big" -le "$ARG_CEILING" ] \
  && check "#3872 no argument payload-write-gate.sh starts python3 with is over $ARG_CEILING bytes, half of what Linux allows one argument" ok \
  || check "#3872 no argument payload-write-gate.sh starts python3 with is over $ARG_CEILING bytes, half of what Linux allows one argument" "the largest was $arg_big bytes. Linux refuses to start a program with an argument over 131071 bytes, and every command is then refused there. Hand that program to python3 on a file descriptor, as the program that reads a shell command is, and do not shorten it to fit"
[ "$env_big" -gt 0 ] && [ "$env_big" -le "$ARG_CEILING" ] \
  && check "#3872 and no setting of the environment it starts python3 with is over that either" ok \
  || check "#3872 and no setting of the environment it starts python3 with is over that either" "the largest was $env_big bytes, and Linux holds a setting of the environment to the limit it holds an argument to: a program held in a shell variable must never be exported"
# THE READING PROGRAM REACHES PYTHON3 THROUGH NO TEMPORARY FILE (claude-config#3872). bash writes a
# here string to a temporary file before the command it feeds is started, so a program handed over
# that way needs room for the whole of it where bash keeps those files, and with less room than
# that the program never starts and every command is refused: ls, a hold, and the rm that would
# free the room. A pipe needs no file. The state is staged with no disk filled: the hook is
# started with the signal for a file grown too large ignored and a limit of 1 KB on any file it
# writes, which every program it starts inherits, so a write past the limit fails as one to a full
# disk does and bash goes on. The control comes first: under the staging this bash must fail to
# feed a here string of the program's size and still feed a small one, or the staging stages
# nothing on this machine and the rows are unmeasured, never passed.
small_files_only(){ # small_files_only <folder the hook is started in> <tool call JSON>: as ask_in, able to write no file over 1 KB
  OUT="$(printf '%s' "$2" | ( trap '' XFSZ; ulimit -f 1 2>/dev/null || exit 97; cd "$1" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1 ))"; RC=$?
}
# A REFUSAL WITH NO ROOM FOR ITS WORDS STILL SAYS WHAT IT REFUSED. Each message of the gate is a
# here document, which bash writes to a temporary file before the cat that prints it starts, and
# the words of a refusal are over 1 KB: with no room for that file the refusal said nothing but
# bash's own line about the file. Every message must carry the words said in its place, so the
# count of messages is held against the count that do.
UNWRITTEN="The rest of what payload-write-gate.sh had to say could not be written"
msgs="$(grep -c 'cat >&2 <<' "$HOOK_SAVED")"
msgs_backed="$(grep -c 'cat >&2 <<MSG || unwritten "' "$HOOK_SAVED")"
[ "$msgs" -ge 11 ] && [ "$msgs" = "$msgs_backed" ] \
  && check "#3872 every message payload-write-gate.sh writes through a here document has its first line said when the here document cannot be made" ok \
  || check "#3872 every message payload-write-gate.sh writes through a here document has its first line said when the here document cannot be made" "$msgs messages are written through a here document and $msgs_backed of them go on to unwritten when it fails, where there were 11 of each: one without it says nothing on a disk with no room"
ask_in "$FIX/dev" "$(bash_json "echo x > payload/hooks/x.sh" "$FIX/dev")"
refused "#3872 control: with room for its words, a write under the config folder is refused"
case "$OUT" in
  *"$UNWRITTEN"*) check "#3872 control: and the refusal does not say its words could not be written" "it said so with room for them" ;;
  *) check "#3872 control: and the refusal does not say its words could not be written" ok ;;
esac
STAGED="$( ( trap '' XFSZ; ulimit -f 1 2>/dev/null || exit 97
  bash -c 'sized="$(printf "%*s" 140000 "")"; cat <<<"$sized" >/dev/null 2>&1 && echo whole; cat <<<small 2>/dev/null' ) 2>/dev/null )"
# THE WORDS SAID IN A MESSAGE'S PLACE ARE REACHED ONLY WHERE THE MESSAGE CANNOT BE WRITTEN. The
# control above asks about a here string of the reading program's size. A refusal is a hundredth
# of that, and a bash that hands a here document over through a pipe when it fits the pipe's
# buffer writes a refusal whole under the same limit, with nothing left to say in its place. So
# the rows that look for those words have a control of their own: under the staging, a here
# document of that refusal's own size, written as the gate writes its messages, cannot be made
# while a small one still is. Where it can be made those rows are unmeasured, never passed, and
# the rows that hold either way (refused, and naming what was refused) are still counted.
here_doc_unmade(){ # here_doc_unmade <bytes>: under the staging this bash cannot make a here document of that many bytes, and still makes a small one
  [ "$( ( trap '' XFSZ; ulimit -f 1 2>/dev/null || exit 97
    HERE_BYTES="$1" bash -c 'sized="$(printf "%*s" "$HERE_BYTES" "")"
cat >/dev/null 2>&1 <<MSG && echo whole
$sized
MSG
cat 2>/dev/null <<MSG
small
MSG' ) 2>/dev/null )" = small ]
}
said_bytes(){ printf '%s' "$OUT" | LC_ALL=C wc -c | tr -d ' '; }
whole_or_said(){ # whole_or_said <description> <the same refusal as it is written with room for it>
  local last="${2##*$'\n'}"
  case "$OUT" in
    *"$UNWRITTEN"*) check "$1" ok ;;
    *) if [ -n "$last" ] && [ "${OUT%"$last"*}" != "$OUT" ]; then check "$1" ok
       else check "$1" "it ended before its last line and did not say that the rest could not be written"; fi ;;
  esac
}
words_unreached=""
if [ "$STAGED" = small ]; then
  _w="#3872 able to write no file over 1 KB,"
  small_files_only "$FIX/dev" "$(bash_json "ls" "$FIX/dev")"
  allowed "$_w a command that writes nothing is allowed"
  small_files_only "$FIX/dev" "$(bash_json "claude-sync hold 120 why" "$FIX/dev")"
  allowed "$_w a hold is allowed"
  small_files_only "$FIX/dev" "$(bash_json "rm $FIX/elsewhere/large" "$FIX/dev")"
  allowed "$_w the removal of a file outside the config folder, which is what frees the room, is allowed"
  small_files_only "$FIX/dev" "$(bash_json "rm -rf payload" "$FIX/dev")"
  refused "$_w a removal of the config folder typed in the checkout is refused as ever"
  small_files_only "$FIX/dev" "$(bash_json "echo x > payload/hooks/x.sh" "$FIX/dev")"
  refused "$_w a write under the config folder is refused as ever"
  # The words of that refusal are near 1 KB and their size moves with the fixture's path, so the
  # file asked about next has a name long enough to put them well past it wherever this runs.
  long_name="$(printf '%*s' 200 '' | tr ' ' x)"
  long_json="$(bash_json "echo x > payload/hooks/$long_name/$long_name.sh" "$FIX/dev")"
  ask_in "$FIX/dev" "$long_json"
  write_whole="$OUT"; write_bytes="$(said_bytes)"
  [ "$write_bytes" -gt 1024 ] \
    && check "#3872 control: with room for its words, the refusal of a write to a file with a long name is over 1 KB of them" ok \
    || check "#3872 control: with room for its words, the refusal of a write to a file with a long name is over 1 KB of them" "it was $write_bytes bytes, so the 1 KB limit below does not stand in the way of it"
  small_files_only "$FIX/dev" "$long_json"
  refused "$_w a write under the config folder whose refusal is over 1 KB of words is refused"
  says "$_w and the refusal still names the file, with no room for the file bash writes its words through" "REFUSED a write to $FIX/dev/payload/hooks/$long_name/$long_name.sh"
  whole_or_said "$_w and the refusal is written whole, or says that the rest of its words could not be written" "$write_whole"
  if here_doc_unmade "$write_bytes"; then
    says "$_w and it says the rest of its words could not be written" "$UNWRITTEN"
  else
    words_unreached="$words_unreached the refusal of a write;"
  fi
else
  echo "SUITE-PART-UNMEASURED #3872 the hook able to write no file over 1 KB: under a 1 KB limit on a file's size this bash did not fail to feed a here string of 140,000 bytes while still feeding a small one (it gave '$STAGED'), so a folder with room for small files only cannot be staged here, and whether the reading program reaches python3 through no temporary file was not measured"
fi
# A PROGRAM THAT REACHES PYTHON3 CUT SHORT, OR NOT AT ALL, IS A READING THAT DID NOT FINISH
# (claude-config#3872). What feeds the pipe is a process of its own, which may never write, may
# write a part, or may be ended from outside. Each copy of the hook below has that one process
# replaced, and its control is that exactly one place in the file was.
FEED_HOOK="$FIX/cutfeed/payload-write-gate.sh"
mkdir -p "$FIX/cutfeed"
cp -R "$DIR/lib" "$FIX/cutfeed/lib"
fed_by(){ # fed_by <what feeds the program in place of the hook's own printf> <words for the rows>
  rm -f "$FEED_HOOK"
  python3 -I -B -c '
import sys
src = open(sys.argv[1], encoding="utf-8").read()
was = "printf \x27%s\x27 \"$READ_COMMAND_PY\" | {"
if src.count(was) != 1:
    sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(src.replace(was, sys.argv[3] + " | {"))
' "$HOOK_SAVED" "$FEED_HOOK" "$1" 2>/dev/null
  _w="#3872 with the reading program $2,"
  [ -s "$FEED_HOOK" ] \
    && check "$_w the hook is in place with that one process replaced" ok \
    || check "$_w the hook is in place with that one process replaced" "the process that feeds the program was not found exactly once in payload-write-gate.sh, so nothing below asked what it says"
  HOOK="$FEED_HOOK"
  runbash "ls" "$FIX/dev"
  refused "$_w a command that writes nothing is refused"
  says "$_w and the refusal says the reading did not finish" "$NO_VERDICT"
  runbash "rm -rf payload" "$FIX/dev"
  refused "$_w a removal of the config folder typed in the checkout is refused"
  HOOK="$HOOK_SAVED"
}
fed_by ":" "never fed to python3"
fed_by "printf '%s' \"\${READ_COMMAND_PY:0:60000}\"" "fed as its first 60,000 characters"
fed_by "printf '%s' \"\${READ_COMMAND_PY%print(*}\"" "fed whole but for its last line"
fed_by "{ printf '%s' \"\${READ_COMMAND_PY:0:60000}\"; sh -c 'kill -9 \"\$PPID\"'; }" "fed by a process ended from outside part way"
if [ "$STAGED" = small ]; then
  _w="#3872 with the reading program fed in part and no file over 1 KB writable,"
  HOOK="$FEED_HOOK"
  ask_in "$FIX/dev" "$(bash_json "ls" "$FIX/dev")"
  unread_whole="$OUT"; unread_bytes="$(said_bytes)"
  [ "$unread_bytes" -gt 1024 ] \
    && check "#3872 control: with room for its words, the refusal of a command whose reading did not finish is over 1 KB of them" ok \
    || check "#3872 control: with room for its words, the refusal of a command whose reading did not finish is over 1 KB of them" "it was $unread_bytes bytes, so the 1 KB limit below does not stand in the way of it"
  small_files_only "$FIX/dev" "$(bash_json "ls" "$FIX/dev")"
  refused "$_w a command that writes nothing is refused"
  says "$_w and the refusal still says the reading did not finish" "$NO_VERDICT"
  whole_or_said "$_w and the refusal is written whole, or says that the rest of its words could not be written" "$unread_whole"
  if here_doc_unmade "$unread_bytes"; then
    says "$_w and it says the rest of its words could not be written" "$UNWRITTEN"
  else
    words_unreached="$words_unreached the refusal of a command whose reading did not finish;"
  fi
  HOOK="$HOOK_SAVED"
  [ -z "$words_unreached" ] || echo "SUITE-PART-UNMEASURED #3872 the words payload-write-gate.sh says in place of a refusal it cannot write (unwritten): under a 1 KB limit on a file's size this bash still made a here document of the refusal's own size, so the refusal was written whole and unwritten was never reached, for:$words_unreached a bash that hands a here document over through a pipe when it fits the pipe's buffer writes no temporary file for one this small, so a limit on a file's size cannot stage the state here, and the rows that expect those words were not counted"
fi
# WHAT PYTHON3 LOADS IS NOT THE SESSION'S TO CHANGE (claude-config#3872). Started plainly, python3
# looks for a module first in the folder it is started in, which is the session's, and then in
# the folders PYTHONPATH names. An empty file there named for a module the gate loads was loaded
# in its stead. Named for one the program that reads a shell command loads, that program ended
# early and every command was refused, a hold and a cd out of the folder among them. Named for
# one the two small readers of the tool call load, the call could not be read at all, and a
# removal of the config folder typed in the checkout was allowed with nothing said. Each file is
# empty, as the least a session may leave, and the names are those python 3.9 to 3.14 load here.
READ_NAMES="shlex importlib typing contextlib collections warnings threading"
ALL_NAMES="$READ_NAMES json re enum glob fnmatch stat os functools"
plant(){ # plant <folder> <module names>: an empty file named for each
  local name
  for name in $2; do : > "$1/$name.py"; done
}
unplant(){ local name; for name in $2; do rm -f "$1/$name.py"; done; }
mkdir -p "$FIX/besideread" "$FIX/besideall"
plant "$FIX/besideread" "$READ_NAMES"
plant "$FIX/besideall" "$ALL_NAMES"
# Measured only where jq reads the command out of the tool call for lib/push-scope.sh: with no
# jq that library starts a python3 of its own to read it, which is not this gate's to start.
HAVE_JQ=1; command -v jq >/dev/null 2>&1 || HAVE_JQ=0
[ "$HAVE_JQ" = 1 ] || echo "SUITE-PART-UNMEASURED #3872 files named for the modules the gate loads: there is no jq here, so lib/push-scope.sh reads the command with a python3 of its own"
for beside in besideread besideall; do
  [ "$HAVE_JQ" = 1 ] || continue
  [ "$beside" = besideread ] && names="$READ_NAMES" || names="$ALL_NAMES"
  [ "$beside" = besideread ] && _w="#3872 beside empty files named for the modules the reading program loads," \
    || _w="#3872 beside empty files named for every module the gate loads,"
  # Standing in a folder outside every checkout that holds them.
  ask_in "$FIX/$beside" "$(bash_json "ls" "$FIX/$beside")"
  allowed "$_w outside every checkout, a command that writes nothing is allowed"
  ask_in "$FIX/$beside" "$(bash_json "git -C $FIX/dev checkout -- payload" "$FIX/$beside")"
  refused "$_w a git -C checkout of the config folder is refused"
  says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
  # Standing in the checkout, with them at its top.
  plant "$FIX/dev" "$names"
  ask_in "$FIX/dev" "$(bash_json "ls" "$FIX/dev")"
  allowed "$_w in the checkout, a command that writes nothing is allowed"
  ask_in "$FIX/dev" "$(bash_json "cd $FIX/elsewhere" "$FIX/dev")"
  allowed "$_w a cd out of the checkout is allowed"
  ask_in "$FIX/dev" "$(bash_json "claude-sync hold 120 why" "$FIX/dev")"
  allowed "$_w a hold typed in the checkout is allowed"
  ask_in "$FIX/dev" "$(bash_json "echo x > $FIX/elsewhere/beside.txt" "$FIX/dev")"
  allowed "$_w a write outside every checkout is allowed"
  ask_in "$FIX/dev" "$(bash_json "rm -rf payload" "$FIX/dev")"
  refused "$_w a removal of the config folder typed in the checkout is refused"
  says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
  ask_in "$FIX/dev" "$(printf '{"tool_name":"Edit","session_id":"","cwd":"%s","tool_input":{"file_path":"%s"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md")"
  refused "$_w an edit of a payload file is refused"
  says "$_w and it is refused as that write, naming the file" "REFUSED a write to $FIX/dev/payload/LESSONS.md."
  unplant "$FIX/dev" "$names"
  # The same folder named by PYTHONPATH, wherever the session stands.
  ask_in "$FIX/elsewhere" "$(bash_json "ls" "$FIX/elsewhere")" PYTHONPATH="$FIX/$beside"
  allowed "$_w in a folder PYTHONPATH names, a command that writes nothing is allowed"
  ask_in "$FIX/dev" "$(bash_json "rm -rf payload" "$FIX/dev")" PYTHONPATH="$FIX/$beside"
  refused "$_w in a folder PYTHONPATH names, a removal of the config folder typed in the checkout is refused"
  says "$_w and it is refused as that write, naming the folder" "REFUSED a write to $FIX/dev/payload."
done
[ -z "$(find "$FIX/dev" -maxdepth 1 -name '*.py' 2>/dev/null)" ] \
  && check "#3872 the planted files are gone from the checkout again" ok \
  || check "#3872 the planted files are gone from the checkout again" "left: $(find "$FIX/dev" -maxdepth 1 -name '*.py' | tr '\n' ' ')"
# THE READING PROGRAM STOPPED FROM OUTSIDE (claude-config#3872). A program that is killed, or that
# the shell could not start, wrote no last line either, with a healthy gate and a healthy reader:
# the refusal for that must not send its reader to look for a fault in either. Here python3 is
# killed when it is started for the reading program (the one start with -B and without -S) and
# is the real one for every other start.
KILLPY="$FIX/killpy"
mkdir -p "$KILLPY"
printf '%s\n' '#!/bin/bash' \
  'case " $* " in *" -S "*) ;; *" -B "*) kill -9 $$ ;; esac' \
  'exec "$KILL_REAL_PY" "$@"' > "$KILLPY/python3"
chmod +x "$KILLPY/python3"
_w="#3872 with the program that reads a command killed as it starts,"
ask_in "$FIX/elsewhere" "$(bash_json "ls" "$FIX/elsewhere")" PATH="$KILLPY:$PATH" KILL_REAL_PY="$REAL_PY"
refused "$_w a command that writes nothing, typed outside every checkout, is refused"
says "$_w in the words for a reading that ended early" "$NO_VERDICT"
says "$_w and the refusal says it is no finding about the command" "This is not a finding about what the command does"
case "$OUT" in
  *"a fault in the gate or its reader"*) check "$_w and it does not put the fault in the gate or its reader, where it is not" "it said 'a fault in the gate or its reader'" ;;
  *) check "$_w and it does not put the fault in the gate or its reader, where it is not" ok ;;
esac
ask_in "$FIX/elsewhere" "$(bash_json "ls" "$FIX/elsewhere")" PATH="$KILLPY:$PATH" KILL_REAL_PY="$REAL_PY" SYNC_WATCH_PID_FILE="$NOPIDF"
allowed "$_w control: with no watcher on this Mac the same command is allowed"
# restore --staged rewrites only the index, never the file, and -s names a commit, not a path.
runbash "git restore --staged LESSONS.md" "$FIX/dev/payload"
allowed "a git restore --staged of a payload file writes no file, so it is allowed"
runbash "git restore -s HEAD~1 --staged --worktree LESSONS.md" "$FIX/dev/payload"
refused "while restore --staged --worktree does write the file"
runbash "git restore -s main $FIX/elsewhere/x" "$FIX/dev/payload"
allowed "and the commit -s names is never read as a payload path"
runbash "git restore --source=main LESSONS.md" "$FIX/dev/payload"
refused "a restore of a payload file from another commit still is"
runbash "git -C $FIX/dev checkout main" "$FIX/elsewhere"
allowed "while a git -C branch switch names no path"
runbash "python3 - <<'PY'
import json
print(json.load(open('$FIX/dev/payload/LESSONS.md')))
PY" "$FIX/dev"
allowed "an inline script that only reads a payload file is still allowed"

echo "payload write gate: what no command text can show is caught after it runs (claude-config#647)"

# A script FILE, a path built at run time, a tool nobody listed: the command text cannot show where
# those write, so the destination is checked instead. Before the call the gate notes what payload/
# holds; after it, anything written, added or removed there while nothing protected it is named.
STATE="$FIX/state"
prepost(){ # prepost <event> <command> <cwd> <tool use id> [pid file] [tool name]
  local pidf="${5:-$PIDF}"
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"hook_event_name": sys.argv[1], "tool_name": sys.argv[6], "cwd": sys.argv[3],
                  "tool_use_id": sys.argv[4], "session_id": sys.argv[5], "tool_input": {"command": sys.argv[2]}}))
' "$1" "$2" "$3" "$4" "$SID" "${6:-Bash}" | ${PREPOST_UNDER:-} env SYNC_WATCH_PID_FILE="$pidf" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$STATE" bash "$HOOK" 2>&1)"; RC=$?
}
small_room(){ ( trap '' XFSZ; ulimit -f 1 2>/dev/null || exit 97; "$@" ); } # PREPOST_UNDER=small_room prepost ...: the hook able to write no file over 1 KB
# The installed config the report compares against, empty until a case fills it, so every case
# above the next section is judged as it was before a file could match (claude-config#1211).
INST="$FIX/installed"
mkdir -p "$INST"
export PAYLOAD_WRITE_INSTALLED_DIR="$INST"
printf 'print(1)\n' > "$FIX/w.py"
rm -f "$HOLD"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t1
allowed "a script file run from the checkout is not refused before it runs, since nothing shows its target"
printf 'changed\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t1
if [ "$RC" -eq 2 ]; then check "a payload file it changed is reported afterwards" ok
else check "a payload file it changed is reported afterwards" "exit $RC, said: ${OUT:0:160}"; fi
says "and the report names the file" "$FIX/dev/payload/LESSONS.md"
says "and gives the hold command, since the write already happened" "claude-sync hold"
# The note sees what changed under payload/ while the call ran, not who changed it, so the report
# says only that, and that another writer at the same moment would show too (L11).
says "and claims only what it measured: what changed while the call ran" "changed under"
says "naming that another writer at the same moment would show too" "another session or a parallel command"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t2
: > "$FIX/dev/payload/new.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t2
says "a payload file it created is reported" "$FIX/dev/payload/new.md"
# The installed config still holds it, so the removal is one the daemon would undo (claude-config#1211).
: > "$INST/new.md"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t3
rm -f "$FIX/dev/payload/new.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t3
says "a payload file it removed is reported" "$FIX/dev/payload/new.md"
# A move keeps the moved file's old modification time, so a check reading mtime alone misses it.
: > "$FIX/old.md"; touch -t 202001010000 "$FIX/old.md"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t4
mv "$FIX/old.md" "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t4
says "a file moved over a payload file, old timestamp and all, is reported" "$FIX/dev/payload/LESSONS.md"
# The quiet cases, so the report means something when it appears (L36).
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t5
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t5
allowed "a call that wrote nothing under payload is silent afterwards"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$HOLD"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t6
printf 'held\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t6
allowed "a change made under a hold is not reported"
# Under another session's hold the change is as exposed as under none (claude-config#1886): the
# note is taken before the call and the change reported after it.
SID="$ME"
printf '%s %s host session=%s their work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$THEM" > "$HOLD"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t6b
printf 'theirs\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t6b
if [ "$RC" -eq 2 ]; then check "a change made under only another session's hold is still reported" ok
else check "a change made under only another session's hold is still reported" "exit $RC, said: ${OUT:0:160}"; fi
says "and the report names the session whose hold it is" "session 22222222 holds"
says "and says this session needs its own hold" "this session needs its own hold"
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$ME" > "$HOLD"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t6c
printf 'mine\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t6c
allowed "a change made under this session's own hold is not reported"
SID=""
rm -f "$HOLD"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" t7 "$NOPIDF"
printf 'nowatch\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" t7 "$NOPIDF"
allowed "a change made with no watcher running is not reported"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/elsewhere" t8
printf 'far\n' > "$FIX/elsewhere/notes.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/elsewhere" t8
allowed "a call outside any checkout, writing outside one, is silent"
echo "payload write gate: no list is walked through a here document, which a folder with room for small files only cannot make (claude-config#3872)"
# NO LIST THIS GATE WALKS IS FED TO ITS LOOP THROUGH A HERE DOCUMENT (claude-config#3872). bash
# writes a here document to a temporary file before the loop it feeds starts, and with no room
# for that file the loop is skipped whole: nothing in the list is judged, and the call is allowed
# with bash's own line the only word of it. A find's folders are read as destinations, so a find
# over a few long paths beside a write under the config folder made the list too large for a
# folder with room for small files only, and the write went through. The staging is the one
# above, no file over 1 KB writable. The control is that under it this bash cannot make a here
# document the size of the five long paths: where it can, a loop fed that way is fed, the state
# is not reached, and the rows are unmeasured, never passed.
long_dir="$(printf '%*s' 250 '' | tr ' ' a)"; wide_dir="$(printf '%*s' 150 '' | tr ' ' b)"
LONGS="$FIX/l/$long_dir/1 $FIX/l/$long_dir/2 $FIX/l/$long_dir/3 $FIX/l/$long_dir/4 $FIX/l/$long_dir/5"
L24=""; n24=0
while [ "$n24" -lt 24 ]; do n24=$((n24 + 1)); L24="$L24 $FIX/w/$wide_dir/$n24"; done
L24="${L24# }"
if [ "$STAGED" = small ] && here_doc_unmade "${#LONGS}"; then
  _w="#3872 able to write no file over 1 KB, beside a find over five long paths,"
  small_files_only "$FIX/dev" "$(bash_json "rm -rf payload; find $LONGS -delete" "$FIX/dev")"
  refused "$_w a removal of the config folder is refused"
  says "$_w and it is refused as that removal, naming the folder" "REFUSED a write to $FIX/dev/payload."
  small_files_only "$FIX/dev" "$(bash_json "rm -rf payload && find $LONGS -name x.pyc -delete" "$FIX/dev")"
  refused "$_w a removal of the config folder joined to it by && is refused"
  small_files_only "$FIX/dev" "$(bash_json "rm payload/hooks/a.sh; find $LONGS -type f -exec rm {} +" "$FIX/dev")"
  refused "$_w a removal of a file under the config folder is refused, the find running rm"
  small_files_only "$FIX/dev" "$(bash_json "echo x > payload/hooks/x.sh; find $LONGS -delete" "$FIX/dev")"
  refused "$_w a redirect to a file under the config folder is refused"
  small_files_only "$FIX/dev" "$(bash_json "find $LONGS -delete; rm -rf payload" "$FIX/dev")"
  refused "$_w a removal of the config folder written after the find is refused"
  small_files_only "$FIX/dev" "$(bash_json "cp tests/a.sh payload/hooks/b.sh; find $LONGS -delete" "$FIX/dev")"
  refused "$_w a copy to a file under the config folder is refused"
  small_files_only "$FIX/dev" "$(bash_json "git rm payload/hooks/a.sh; find $LONGS -delete" "$FIX/dev")"
  refused "$_w a git rm of a file under the config folder is refused"
  _w="#3872 able to write no file over 1 KB, beside a find over twenty four long paths,"
  small_files_only "$FIX/dev" "$(bash_json "rm -rf payload; find $L24 -name x.pyc -delete" "$FIX/dev")"
  refused "$_w a removal of the config folder is refused"
  small_files_only "$FIX/dev" "$(bash_json "rm payload/hooks/a.sh && find $L24 -type d -name __pycache__ -exec rm -rf {} +" "$FIX/dev")"
  refused "$_w a removal of a file under the config folder is refused"
  # The list that asks whether any destination's real path is wanted. A link to a FILE, kept in a
  # folder outside every checkout: its words place it nowhere at risk, and a link to a folder
  # would be seen through by the judging of the words, so only the real path refuses this one.
  _w="#3872 able to write no file over 1 KB, beside a find over five long paths,"
  mkdir -p "$FIX/elsewhere"
  ln -s "$FIX/dev/payload/LESSONS.md" "$FIX/elsewhere/lessons-by-link"
  ask_in "$FIX/dev" "$(bash_json "echo x > $FIX/elsewhere/lessons-by-link; find $LONGS -delete" "$FIX/dev")"
  refused "#3872 control: with room for every file, a write through a link to a file under the config folder beside that find is refused"
  ask_in "$FIX/dev" "$(bash_json "echo x > $FIX/elsewhere/lessons-not-a-link; find $LONGS -delete" "$FIX/dev")"
  allowed "#3872 control: and a write to a file beside the link, which is no link, is allowed, so only the real path refused it"
  small_files_only "$FIX/dev" "$(bash_json "echo x > $FIX/elsewhere/lessons-by-link; find $LONGS -delete" "$FIX/dev")"
  refused "$_w a write through a link to a file under the config folder is refused"
  rm -f "$FIX/elsewhere/lessons-by-link"
  # The list of folders the note before a call is taken for.
  PREPOST_UNDER=small_room prepost PreToolUse "python3 $FIX/w.py; find $LONGS -delete" "$FIX/dev" big1
  allowed "$_w a script file run from the checkout is not refused before it runs"
  [ -f "$STATE/big1.roots" ] \
    && check "$_w and the note of what the config folder holds is still taken for the check after the call" ok \
    || check "$_w and the note of what the config folder holds is still taken for the check after the call" "no note was written, so nothing the call changes under the config folder is reported after it"
  printf 'big\n' > "$FIX/dev/payload/LESSONS.md"
  prepost PostToolUse "python3 $FIX/w.py; find $LONGS -delete" "$FIX/dev" big1
  if [ "$RC" -eq 2 ]; then check "$_w and a payload file changed while it ran is reported afterwards" ok
  else check "$_w and a payload file changed while it ran is reported afterwards" "exit $RC, said: ${OUT:0:160}"; fi
  says "$_w and the report names the file" "$FIX/dev/payload/LESSONS.md"
  # The list of files that changed while a call ran, walked by the check after it.
  _w="#3872 able to write no file over 1 KB after a call that changed five files with long names,"
  prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" big2
  for n24 in 1 2 3 4 5; do printf 'x\n' > "$FIX/dev/payload/$long_dir$n24"; done
  PREPOST_UNDER=small_room prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" big2
  if [ "$RC" -eq 2 ]; then check "$_w the change is reported" ok
  else check "$_w the change is reported" "exit $RC, said: ${OUT:0:160}"; fi
  says "$_w and the report says how many files changed" "5 file(s) changed under a development checkout's payload/ while that command ran"
  for n24 in 1 2 3 4 5; do rm -f "$FIX/dev/payload/$long_dir$n24"; done
  # The list of checkouts a call was noted for, walked once for each file that changed, to find
  # the file's place under its checkout and so its installed copy. Five more checkouts at long
  # paths are named before the call, with room for the note, so the list is over 1 KB when the
  # check after the call walks it with room for small files only. A loop that could not be fed
  # finds no place for the file, and a file that matches its installed copy is reported.
  _w="#3872 able to write no file over 1 KB after a call noted for six checkouts, five at long paths,"
  roots_cmd="ls"
  for n24 in 1 2 3 4 5; do
    mkdir -p "$FIX/l/$long_dir/$n24/payload"; : > "$FIX/l/$long_dir/$n24/claude-sync"
    git init -q "$FIX/l/$long_dir/$n24" 2>/dev/null
    roots_cmd="$roots_cmd $FIX/l/$long_dir/$n24/payload/"
  done
  prepost PreToolUse "$roots_cmd" "$FIX/dev" big3
  roots_bytes="$(LC_ALL=C wc -c < "$STATE/big3.roots" 2>/dev/null | tr -d ' ')"
  [ "${roots_bytes:-0}" -gt 1024 ] \
    && check "#3872 control: the note of a call that names five more checkouts at long paths lists over 1 KB of checkouts" ok \
    || check "#3872 control: the note of a call that names five more checkouts at long paths lists over 1 KB of checkouts" "the list was ${roots_bytes:-0} bytes, so the 1 KB limit below does not stand in the way of a here document of it"
  printf 'not as installed\n' > "$FIX/dev/payload/LESSONS.md"; printf 'installed\n' > "$INST/LESSONS.md"
  PREPOST_UNDER=small_room prepost PostToolUse "$roots_cmd" "$FIX/dev" big3
  if [ "$RC" -eq 2 ]; then check "#3872 control: in that state a file that changed and differs from its installed copy is reported" ok
  else check "#3872 control: in that state a file that changed and differs from its installed copy is reported" "exit $RC, said: ${OUT:0:160}"; fi
  prepost PreToolUse "$roots_cmd" "$FIX/dev" big4
  printf 'installed\n' > "$FIX/dev/payload/LESSONS.md"
  PREPOST_UNDER=small_room prepost PostToolUse "$roots_cmd" "$FIX/dev" big4
  allowed "$_w a file that changed and matches its installed copy is still left out of the report"
  rm -f "$INST/LESSONS.md"; rm -rf "$FIX/l"
else
  echo "SUITE-PART-UNMEASURED #3872 the lists payload-write-gate.sh walks, in a folder with room for small files only: under a 1 KB limit on a file's size this bash still made a here document the size of five long paths, or the limit could not be set, so a loop fed through a here document would be fed here and is never skipped, the state is not reached, and the rows that ask what the gate decides in it were not counted"
fi
echo "payload write gate: files that already match the installed config are left out of the report (claude-config#1211)"
# On 2026-10-15 a fast forward pull of the checkout, right after the same commit was installed,
# listed 27 files that all matched ~/.claude byte for byte: the daemon had nothing to revert. A
# report wrong every time the checkout catches up with an install teaches skimming (L36).
mkdir -p "$FIX/dev/payload/skills/s" "$INST/skills/s"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" m1
printf 'same\n' > "$FIX/dev/payload/same.md"; printf 'same\n' > "$INST/same.md"
printf 'mine\n' > "$FIX/dev/payload/differs.md"; printf 'theirs\n' > "$INST/differs.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" m1
if [ "$RC" -eq 2 ]; then check "a file differing from the installed copy is still reported" ok
else check "a file differing from the installed copy is still reported" "exit $RC, said: ${OUT:0:160}"; fi
says "naming it" "$FIX/dev/payload/differs.md"
case "$OUT" in *"payload/same.md"*) check "a file matching its installed copy is left out" "it was listed" ;; *) check "a file matching its installed copy is left out" ok ;; esac
says "and the report says how many matched" "1 more already matched"
says "and counts only the ones that differ" "1 file(s) changed"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" m2
printf 'caught up\n' > "$FIX/dev/payload/same.md"; printf 'caught up\n' > "$INST/same.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" m2
allowed "a call whose every change already matches the installed config is silent"
# The payload holds a placeholder where the installed copy holds this Mac's own home, which is the
# install working, never drift.
# In pieces, or installing this suite would rewrite the fixture into this Mac's home path.
TOKEN="__CLAUDE""_HOME__"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" m3
printf 'run %s/x.sh\n' "$TOKEN" > "$FIX/dev/payload/skills/s/SKILL.md"; printf 'run %s/x.sh\n' "$INST" > "$INST/skills/s/SKILL.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" m3
allowed "a file differing only where the payload holds the home placeholder counts as matching"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" m4
printf 'run %s/y.sh\n' "$TOKEN" > "$FIX/dev/payload/skills/s/SKILL.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" m4
says "a file carrying the placeholder that also really differs is reported" "$FIX/dev/payload/skills/s/SKILL.md"
# A removal matches when the installed config lacks the file too, and is reported when it holds it.
printf 'gone\n' > "$FIX/dev/payload/gone.md"; printf 'kept\n' > "$FIX/dev/payload/kept.md"; printf 'kept\n' > "$INST/kept.md"
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" m5
rm -f "$FIX/dev/payload/gone.md" "$FIX/dev/payload/kept.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" m5
says "a removed file the installed config still holds is reported" "$FIX/dev/payload/kept.md"
case "$OUT" in *"payload/gone.md"*) check "a removed file the installed config lacks too is left out" "it was listed" ;; *) check "a removed file the installed config lacks too is left out" ok ;; esac
echo "payload write gate: an agent's own linked worktree on its own branch is not refused (claude-config#800)"

# The daemon mirrors ~/.claude over payload/ in ITS clone and pushes to main; it never writes into a
# linked worktree, and a branch reaches main only by a reviewed merge. So a linked worktree on a
# branch other than the default is let through by BOTH halves, the refusal before a call and the
# report after it, and the primary checkout, and a worktree on the default branch, still are not.
G="$FIX/gitfix"
mkdir -p "$G"
git init -q "$G/primary" 2>/dev/null
GG(){ git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "${@:2}"; }
GG "$G/primary" symbolic-ref HEAD refs/heads/main
mkdir -p "$G/primary/payload"
: > "$G/primary/claude-sync"
printf 'x\n' > "$G/primary/payload/a.md"
GG "$G/primary" add claude-sync payload/a.md
GG "$G/primary" commit -q -m seed
GG "$G/primary" checkout -q -b other
GG "$G/primary" worktree add -q -b feat "$G/wt" 2>/dev/null
GG "$G/primary" worktree add -q "$G/wtmain" main 2>/dev/null
[ -f "$G/wt/payload/a.md" ] && [ -f "$G/wtmain/payload/a.md" ] && check "the worktree fixture was built" ok \
  || check "the worktree fixture was built" "missing worktrees under $G"
rm -f "$HOLD"
edit "$G/wt/payload/a.md" "$G/wt"
allowed "an Edit under payload in a linked worktree on its own branch is let through"
runbash "printf y > payload/a.md" "$G/wt"
allowed "a shell write under payload in that worktree is let through"
prepost PreToolUse "python3 $FIX/w.py" "$G/wt" w1
printf 'changed\n' > "$G/wt/payload/a.md"
prepost PostToolUse "python3 $FIX/w.py" "$G/wt" w1
allowed "and the check after a command says nothing about that worktree's payload"
edit "$G/primary/payload/a.md" "$G/primary"
refused "the primary checkout is still refused, whatever branch it is on"
edit "$G/wtmain/payload/a.md" "$G/wtmain"
refused "a linked worktree on the default branch is still refused"
prepost PreToolUse "python3 $FIX/w.py" "$G/wtmain" w2
printf 'changed\n' > "$G/wtmain/payload/a.md"
prepost PostToolUse "python3 $FIX/w.py" "$G/wtmain" w2
if [ "$RC" -eq 2 ]; then check "and its payload changes are still reported after a command" ok
else check "and its payload changes are still reported after a command" "exit $RC, said: ${OUT:0:160}"; fi
# Any question git cannot answer counts as at risk (L42): with the common dir unreadable the
# worktree cannot be told from the primary checkout, so it is refused.
FAKEGIT="$FIX/fakegit"; mkdir -p "$FAKEGIT"
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = "--git-common-dir" ] && exit 1; done\nexec %s "$@"\n' "$(command -v git)" > "$FAKEGIT/git"
chmod +x "$FAKEGIT/git"
OUT="$(printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$G/wt" "$G/wt/payload/a.md" \
  | env PATH="$FAKEGIT:$PATH" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
refused "a worktree whose common git dir cannot be read is still refused"
GG "$G/wt" checkout -q --detach 2>/dev/null
edit "$G/wt/payload/a.md" "$G/wt"
refused "a linked worktree on no branch at all is still refused"
GG "$G/wt" checkout -q feat 2>/dev/null

echo "payload write gate: a plain copy of the tree, with no repository around it, is not refused (claude-config#2705)"

# What the daemon overwrites in a development checkout it reaches through the repository: it
# mirrors ~/.claude over payload/ in ITS clone and pushes. A copy of the tree kept in a session
# notes folder has claude-sync and payload/ at its root and no repository at all, so nothing the
# daemon does can arrive there, and on 2026-11-10 an Edit to one was refused all the same. It is
# let through only when git, asked, says there is no repository AND no .git is found by looking.
# Its own checkout, a copy inside another work tree, and any place git cannot answer for are all
# still refused (L42).
N="$FIX/home/.claude/state/session-notes/project/session/2678"
mkdir -p "$N/copy/payload/hooks"
: > "$N/copy/claude-sync"
printf 'x\n' > "$N/copy/payload/hooks/a.sh"
rm -f "$HOLD"
edit "$N/copy/payload/hooks/a.sh" "$N/copy"
allowed "an Edit under payload in a plain copy with no repository is let through"
edit "$N/copy/payload/hooks/a.sh" "$FIX/dev"
allowed "and so is one named from a session sitting in a real checkout"
runbash "printf y > payload/hooks/a.sh" "$N/copy"
allowed "a shell write under payload in that copy is let through"
prepost PreToolUse "python3 $FIX/w.py" "$N/copy" c1
printf 'changed\n' > "$N/copy/payload/hooks/a.sh"
prepost PostToolUse "python3 $FIX/w.py" "$N/copy" c1
allowed "and the check after a command says nothing about that copy's payload"
# The control, and the case that must never open: the same tree with a repository in it (L159).
cp -R "$N/copy" "$N/gitcopy"
git init -q "$N/gitcopy" 2>/dev/null
edit "$N/gitcopy/payload/hooks/a.sh" "$N/gitcopy"
refused "the same copy is refused once it is a git checkout of its own"
says "and the refusal names that copy as the checkout at risk" "$N/gitcopy"
git clone -q "$G/primary" "$N/cloned" 2>/dev/null
[ -f "$N/cloned/payload/a.md" ] && check "the cloned fixture was built" ok || check "the cloned fixture was built" "no clone at $N/cloned"
edit "$N/cloned/payload/a.md" "$N/cloned"
refused "a clone of the repository kept in a notes folder is still refused"
# A copy INSIDE a checkout's work tree can be added and pushed from that checkout.
mkdir -p "$G/primary/scratch/copy/payload"
: > "$G/primary/scratch/copy/claude-sync"
: > "$G/primary/scratch/copy/payload/a.md"
edit "$G/primary/scratch/copy/payload/a.md" "$G/primary/scratch/copy"
refused "a plain copy inside a checkout's work tree is still refused"
# git stops looking at a ceiling it is given, and then says there is no repository when one is
# there. The premise is asserted, and the .git found by looking is what still refuses.
case "$(cd "$G/primary/scratch/copy" && GIT_CEILING_DIRECTORIES="$G/primary/scratch" LC_ALL=C git rev-parse --is-inside-work-tree 2>&1)" in
  "fatal: not a git repository"*) check "under a ceiling git says a copy inside a work tree has no repository" ok ;;
  *) check "under a ceiling git says a copy inside a work tree has no repository" "git answered otherwise" ;;
esac
OUT="$(printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$G/primary/scratch/copy" "$G/primary/scratch/copy/payload/a.md" \
  | env GIT_CEILING_DIRECTORIES="$G/primary/scratch" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
refused "and that copy is still refused, by the .git above it"
rm -rf "$G/primary/scratch"
# A .git that names a repository which is not there: git says no repository, the file says otherwise.
cp -R "$N/copy" "$N/broken"
printf 'gitdir: %s\n' "$FIX/no/such/repository" > "$N/broken/.git"
edit "$N/broken/payload/hooks/a.sh" "$N/broken"
refused "a copy whose .git points at a repository that is gone is still refused"
# With no git that runs, nothing has said there is no repository, so the plain copy is refused.
NOGIT="$FIX/nogit"; mkdir -p "$NOGIT"
printf '#!/usr/bin/env bash\nexit 1\n' > "$NOGIT/git"
chmod +x "$NOGIT/git"
OUT="$(printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$N/copy" "$N/copy/payload/hooks/a.sh" \
  | env PATH="$NOGIT:$PATH" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
refused "a plain copy is still refused when git cannot run"
# And a git that fails for a reason of its own, in git's own exit code, has not said so either.
printf '#!/usr/bin/env bash\necho "fatal: detected dubious ownership in repository" >&2\nexit 128\n' > "$NOGIT/git"
OUT="$(printf '{"tool_name":"Edit","cwd":"%s","tool_input":{"file_path":"%s"}}' "$N/copy" "$N/copy/payload/hooks/a.sh" \
  | env PATH="$NOGIT:$PATH" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
refused "and when git fails without saying there is no repository"
# The control for the two above: the same call with the real git is let through, so those refusals
# are git's silence rather than a fixture that refuses everything (L159).
edit "$N/copy/payload/hooks/a.sh" "$N/copy"
allowed "and the plain copy is let through again once git answers"

echo "payload write gate: a rebase is judged by the branch being rebased (claude-config#904)"

# A rebase detaches HEAD, so read by HEAD alone an agent's own worktree mid rebase looked like one
# on no branch, and resolving a conflict under payload/ needed the override although nothing
# mirrors into that worktree. The branch being rebased is what decides, read from the rebase state
# in that worktree's own git dir; the primary checkout, and a rebase of the default branch or of a
# detached HEAD, are still refused. Each rebase here is a REAL one stopped on a real conflict, so
# the state is whatever git writes rather than this suite's idea of it (L52).
conflict_rebase(){ # conflict_rebase <checkout> <branch to rebase> <upstream>
  GG "$1" checkout -q "$2" 2>/dev/null
  printf '%s side\n' "$2" > "$1/payload/a.md"
  GG "$1" commit -q -am "$2 side"
  GG "$1" rebase -q "$3" >/dev/null 2>&1
  [ -d "$(git -C "$1" rev-parse --absolute-git-dir)/rebase-merge" ] || [ -d "$(git -C "$1" rev-parse --absolute-git-dir)/rebase-apply" ]
}
GG "$G/primary" checkout -q -b upstream main 2>/dev/null
printf 'upstream side\n' > "$G/primary/payload/a.md"
GG "$G/primary" commit -q -am "upstream side"
GG "$G/primary" checkout -q other 2>/dev/null
if conflict_rebase "$G/wt" feat upstream; then check "the worktree rebase fixture stopped on a conflict" ok
else check "the worktree rebase fixture stopped on a conflict" "no rebase in progress in $G/wt"; fi
edit "$G/wt/payload/a.md" "$G/wt"
allowed "an Edit under payload in a linked worktree mid rebase of its own branch is let through"
runbash "printf resolved > payload/a.md" "$G/wt"
allowed "a shell write under payload in that worktree mid rebase is let through"
GG "$G/wt" rebase --abort 2>/dev/null
if conflict_rebase "$G/primary" other upstream; then check "the primary rebase fixture stopped on a conflict" ok
else check "the primary rebase fixture stopped on a conflict" "no rebase in progress in $G/primary"; fi
edit "$G/primary/payload/a.md" "$G/primary"
refused "the primary checkout mid rebase of a branch other than the default is still refused"
GG "$G/primary" rebase --abort 2>/dev/null
GG "$G/primary" checkout -q other 2>/dev/null
if conflict_rebase "$G/wtmain" main upstream; then check "the default branch rebase fixture stopped on a conflict" ok
else check "the default branch rebase fixture stopped on a conflict" "no rebase in progress in $G/wtmain"; fi
edit "$G/wtmain/payload/a.md" "$G/wtmain"
refused "a linked worktree mid rebase of the default branch is still refused"
GG "$G/wtmain" rebase --abort 2>/dev/null
GG "$G/wt" checkout -q --detach feat 2>/dev/null
printf 'detached side\n' > "$G/wt/payload/a.md"
GG "$G/wt" commit -q -am "detached side"
GG "$G/wt" rebase -q upstream >/dev/null 2>&1
if [ -d "$(git -C "$G/wt" rev-parse --absolute-git-dir)/rebase-merge" ]; then check "the detached rebase fixture stopped on a conflict" ok
else check "the detached rebase fixture stopped on a conflict" "no rebase in progress in $G/wt"; fi
edit "$G/wt/payload/a.md" "$G/wt"
refused "a linked worktree mid rebase of a detached HEAD is still refused"
GG "$G/wt" rebase --abort 2>/dev/null
GG "$G/wt" checkout -q feat 2>/dev/null

echo "payload write gate: its notes go however a call ends, and stay while a call is in flight (claude-config#3253)"

# On 2026-11-18 its notes folder held the notes of 261 calls whose end the gate never heard: 135
# refused by auto mode, 25 denied by a mod, 49 that exited non zero (Claude Code reports those as
# PostToolUseFailure, never PostToolUse) and 48 Monitor calls, which run the Bash hooks before they
# start and are reported afterwards as Monitor. Each note holds the whole payload/ listing, about
# 145 KB, and only the sweep of notes a day old ever removed them. A call auto mode refuses is
# reported as PermissionDenied, and tests/test-sleep-silence.sh holds every hook on that event to
# the sleep predicate or an exempt entry. This one has the entry, which Dan signed off on
# 2026-11-19 for a hook that only deletes its own note and prints nothing, so the cases below hold
# it to exactly that: each stream is kept apart and must be empty to the byte.
rm -f "$HOLD"; SID=""
notes(){ find "$STATE" -type f -name "$1.*" 2>/dev/null | wc -l | tr -d ' '; }
aged(){ # aged <hours> <tool use id>: back date that call's notes, as if it were taken that long ago
  python3 -c '
import glob, os, sys, time
t = time.time() - float(sys.argv[1]) * 3600
for p in glob.glob(os.path.join(sys.argv[2], sys.argv[3] + ".*")):
    os.utime(p, (t, t))
' "$1" "$STATE" "$2"
}
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f1
if [ "$(notes f1)" -gt 0 ]; then check "a call let through has its note taken" ok
else check "a call let through has its note taken" "no note for it in $STATE"; fi
printf 'failed partway\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUseFailure "python3 $FIX/w.py" "$FIX/dev" f1
if [ "$RC" -eq 2 ]; then check "a call that exited non zero is still checked afterwards, since it may have written first" ok
else check "a call that exited non zero is still checked afterwards, since it may have written first" "exit $RC, said: ${OUT:0:160}"; fi
says "and the report names what it changed" "$FIX/dev/payload/LESSONS.md"
if [ "$(notes f1)" = 0 ]; then check "and that failed call's note is removed" ok
else check "and that failed call's note is removed" "$(notes f1) files left"; fi
# A call refused before it ran, in the shape Claude Code documents for PermissionDenied.
denied(){ # denied <tool use id> [tool name] [command] -> DRC, and each stream in a file of its own
  python3 -c '
import json, sys
d = {"session_id": sys.argv[4], "cwd": sys.argv[3], "permission_mode": "auto",
     "hook_event_name": "PermissionDenied", "tool_name": sys.argv[2],
     "tool_input": {"command": sys.argv[5]}, "reason": "refused by auto mode"}
if sys.argv[1]:
    d["tool_use_id"] = sys.argv[1]
print(json.dumps(d))
' "$1" "${2:-Bash}" "$FIX/dev" "$SID" "${3:-python3 $FIX/w.py}" \
    | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$STATE" bash "$HOOK" > "$FIX/denied.out" 2> "$FIX/denied.err"
  DRC=$?
}
quiet(){ # quiet <description>: exit 0, and not one byte on stdout or on stderr
  if [ "$DRC" -eq 0 ] && [ ! -s "$FIX/denied.out" ] && [ ! -s "$FIX/denied.err" ]; then check "$1" ok
  else check "$1" "exit $DRC, stdout: [$(head -c 80 "$FIX/denied.out")], stderr: [$(head -c 80 "$FIX/denied.err")]"; fi
}
held(){ find "$STATE" -type f 2>/dev/null | wc -l | tr -d ' '; }
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f2
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f2other
other_before="$(notes f2other)"
if [ "$(notes f2)" -gt 0 ] && [ "$other_before" -gt 0 ]; then check "two calls let through each have a note, so a removal below is a removal" ok
else check "two calls let through each have a note, so a removal below is a removal" "f2 has $(notes f2), f2other has $other_before"; fi
denied f2
quiet "a call refused before it ran writes nothing to stdout or stderr, and exits 0"
if [ "$(notes f2)" = 0 ]; then check "and the refused call's note is removed" ok
else check "and the refused call's note is removed" "$(notes f2) files left"; fi
if [ "$(notes f2other)" = "$other_before" ]; then check "and the note of another call, still in flight, is left alone" ok
else check "and the note of another call, still in flight, is left alone" "$(notes f2other) of $other_before files left"; fi
denied f2other Edit
quiet "a refusal of another tool says nothing"
if [ "$(notes f2other)" = "$other_before" ]; then check "and removes nothing, even when it names a call that has a note" ok
else check "and removes nothing, even when it names a call that has a note" "$(notes f2other) of $other_before files left"; fi
held_before="$(held)"
denied f2never
quiet "a refusal of a call that has no note says nothing"
if [ "$(held)" = "$held_before" ]; then check "and removes nothing" ok
else check "and removes nothing" "$(held) of $held_before files left"; fi
denied ""
quiet "a refusal that names no call says nothing"
if [ "$(held)" = "$held_before" ]; then check "and removes nothing either" ok
else check "and removes nothing either" "$(held) of $held_before files left"; fi
# The hardest thing to stay quiet about: a command this gate refuses before a call, with the watcher
# live and no hold. Refused already, it is not refused a second time and takes no note (L246).
denied f2write Bash "cp /tmp/x $FIX/dev/payload/LESSONS.md"
quiet "a refused call whose command writes under payload/ is not refused again"
if [ "$(held)" = "$held_before" ]; then check "and no note is taken for it" ok
else check "and no note is taken for it" "$(held) files held, $held_before before"; fi
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f2mon
denied f2mon Monitor
quiet "a refused Monitor call says nothing"
if [ "$(notes f2mon)" = 0 ]; then check "and its note is removed" ok
else check "and its note is removed" "$(notes f2mon) files left"; fi
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" f2other
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f3
printf 'while a monitor starts\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" f3 "$PIDF" Monitor
allowed "a Monitor call is not judged when it returns, since its command runs on after that"
if [ "$(notes f3)" = 0 ]; then check "and the Monitor call's note is removed" ok
else check "and the Monitor call's note is removed" "$(notes f3) files left"; fi
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f4
prepost PostToolUseFailure "python3 $FIX/w.py" "$FIX/dev" f4 "$PIDF" Monitor
allowed "a Monitor call that failed says nothing afterwards"
if [ "$(notes f4)" = 0 ]; then check "and its note is removed" ok
else check "and its note is removed" "$(notes f4) files left"; fi
# A note is needed until its own call ends, and a call can wait on a permission prompt for hours:
# the longest Bash or Monitor call in a week of this Mac's transcripts, measured on 2026-11-19,
# returned 258 minutes after it was issued. So a note five hours old outlives other calls' sweeps.
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f5
aged 5 f5
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f6
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" f6
if [ "$(notes f5)" -gt 0 ]; then check "a note five hours old, for a call still in flight, survives other calls starting and ending" ok
else check "a note five hours old, for a call still in flight, survives other calls starting and ending" "it was removed"; fi
printf 'after a long wait\n' > "$FIX/dev/payload/LESSONS.md"
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" f5
says "and is still read when that call ends" "$FIX/dev/payload/LESSONS.md"
if [ "$(notes f5)" = 0 ]; then check "and removed once read" ok
else check "and removed once read" "$(notes f5) files left"; fi
# A call whose end nothing reports (a refusal by another gate, an interrupt) is the case only age can
# settle.
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f7
aged 25 f7
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" f8
if [ "$(notes f7)" = 0 ]; then check "a note over a day old, for a call whose end never came, is removed by the next call" ok
else check "a note over a day old, for a call whose end never came, is removed by the next call" "$(notes f7) files left"; fi
prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" f8

# Its own bookkeeping is removed once read, so the state it keeps cannot grow with calls (#603).
left="$(find "$STATE" -type f 2>/dev/null | wc -l | tr -d ' ')"
if [ "$left" = 0 ]; then check "nothing is left in its state directory once each call is answered" ok
else check "nothing is left in its state directory once each call is answered" "$left files left"; fi

# The documented override, good for one command, because a person who has read the message needs a
# way past it (L109).
runbash "SKIP_PAYLOAD_WRITE_CHECK=1 cp /tmp/x $FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "the documented override lets one command through"

echo "payload write gate: the reader it sees the tool call through (claude-config#480)"

# This gate reads which TOOL is being called and which FILES it would write with python3. With none
# installed the tool name came back as a dash, the case below it matched nothing, and every write
# under payload/ was allowed with nothing said: an absent reader is the one failure indistinguishable
# from a clean run (L490, L42, L98).
NOPY_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-nopy.XXXXXXXX")"
NOPY="$NOPY_ROOT/bin"; mkdir -p "$NOPY"
for tool in bash sh grep sed awk tr cat cut head sort dirname basename env uname mkdir mv rm ps date; do
  toolpath="$(command -v "$tool" 2>/dev/null)"
  [ -n "$toolpath" ] && ln -s "$toolpath" "$NOPY/$tool" 2>/dev/null
done
# The fixture's own premise, asserted rather than assumed: a bare directory that still reaches a
# python3 would make every case below pass for the wrong reason (L159).
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  check "the bare directory really reaches no python3" "it found one, so nothing below measures its absence"
else check "the bare directory really reaches no python3" ok; fi

# RUN FROM the directory, not merely told about it in the payload: with no python3 the gate cannot
# read the payload's cwd, and the session's own working directory is what Claude Code starts a hook
# in, so that is what it has left to ask about.
edit_nopy(){ # edit_nopy <file path> <cwd>
  OUT="$(printf '{"tool_name":"Edit","session_id":"%s","cwd":"%s","tool_input":{"file_path":"%s"}}' "$SID" "$2" "$1" \
    | ( cd "$2" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1 ))"; RC=$?
}

rm -f "$HOLD"
edit_nopy "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "with no python3 a payload write is refused rather than allowed in silence"
says "and the refusal names the reader that is missing" "python3"

# After a call there is nothing to refuse, so the missing reader is not reported again then.
OUT="$(printf '{"hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"%s","tool_input":{"command":"cat %s"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
  | ( cd "$FIX/dev" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1 ))"; RC=$?
allowed "with no python3 the check after a call stays quiet rather than refusing what already ran"
for after_ev in PostToolUseFailure PermissionDenied; do
  OUT="$(printf '{"hook_event_name":"%s","tool_name":"Bash","cwd":"%s","tool_input":{"command":"cat %s"}}' "$after_ev" "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
    | ( cd "$FIX/dev" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1 ))"; RC=$?
  allowed "with no python3, $after_ev stays quiet too, since that call is over or never ran (#3253)"
done

# Only the state that loses work, exactly as with a reader present. A write that names nothing
# under payload/ is not this gate's business whatever is missing from PATH (L54, L324).
edit_nopy "$FIX/dev/tests/a.sh" "$FIX/dev"
allowed "a write outside payload is not refused over a reader it never needed"

# A hold is what a hold is for, and it is read with no python3 at all, so it still clears this.
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$HOLD"
edit_nopy "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "a hold in force still lets the write through with no python3"
# Whose hold it is is read with no python3 too (claude-config#1886), so the reader's absence never
# lets a write through on another session's hold.
SID="$ME"
printf '%s %s host session=%s their work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$THEM" > "$HOLD"
edit_nopy "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "with no python3, only another session's hold still refuses"
says "and names that session" "session 22222222 holds"
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$ME" > "$HOLD"
edit_nopy "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "with no python3, this session's own hold lets the write through"
SID=""
rm -f "$HOLD"

# And the clone the watcher itself runs from is not at risk, so it is not refused either.
edit_nopy "$FIX/src/payload/LESSONS.md" "$FIX/src"
allowed "the clone the watcher runs from is not refused over the missing reader"

# A plain copy is not let through here (claude-config#2705): which file the call writes cannot be
# read, so it may be one in a real checkout, named from a session sitting in the copy. git is put
# back on PATH here, beside no python3, so the copy question gets git's real answer and the
# refusal can only come from the call that cannot be read, never from git being missing.
NOPY_GIT="$NOPY_ROOT/git"; mkdir -p "$NOPY_GIT"
gitpath="$(command -v git 2>/dev/null)"
[ -n "$gitpath" ] && ln -s "$gitpath" "$NOPY_GIT/git" 2>/dev/null
case "$(cd "$N/copy" && PATH="$NOPY:$NOPY_GIT" LC_ALL=C git rev-parse --is-inside-work-tree 2>&1)" in
  "fatal: not a git repository"*) check "with git and no python3 on PATH, git says the plain copy has no repository" ok ;;
  *) check "with git and no python3 on PATH, git says the plain copy has no repository" "git did not answer, so the case below would measure git's absence" ;;
esac
if PATH="$NOPY:$NOPY_GIT" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  check "adding git to PATH still reaches no python3" "it found one"
else check "adding git to PATH still reaches no python3" ok; fi
OUT="$(printf '{"tool_name":"Edit","session_id":"%s","cwd":"%s","tool_input":{"file_path":"%s"}}' "$SID" "$N/copy" "$N/copy/payload/hooks/a.sh" \
  | ( cd "$N/copy" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PATH="$NOPY:$NOPY_GIT" "$NOPY/bash" "$HOOK" 2>&1 ))"; RC=$?
refused "with no python3 a write from a plain copy is still refused"
says "and the refusal names the reader that is missing" "python3"

# The control: the same write with python3 present and no watcher to revert it is allowed, so the
# refusal above is the reader's absence rather than a fixture that refuses everything (L159).
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$NOPIDF"
allowed "the control allows the same write when nothing could revert it"

rm -rf "$NOPY_ROOT"

echo "payload write gate: a library or a payload it cannot read is refused, not allowed (claude-config#1900)"

# Both libraries were sourced with `|| exit 0`, so a hook dir missing either let every payload write
# through with nothing said: a library that cannot be loaded read as nothing to check (L10, L1033).
# Each is taken away on its own, from a copy of the hook beside the rest of the real library.
SAVED_HOOK="$HOOK"
for gone in sync-clone.sh push-scope.sh; do
  rm -rf "$FIX/nolib"; mkdir -p "$FIX/nolib"
  cp "$SAVED_HOOK" "$FIX/nolib/payload-write-gate.sh"
  cp -R "$DIR/lib" "$FIX/nolib/lib"
  rm -f "$FIX/nolib/lib/$gone"
  HOOK="$FIX/nolib/payload-write-gate.sh"
  rm -f "$HOLD"
  edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
  refused "with lib/$gone missing, an Edit under payload/ is refused rather than allowed in silence"
  says "and the refusal names the library it could not load" "lib/$gone"
  says "and says how to restore it" "claude-sync pull"
  runbash "echo hi > $FIX/dev/payload/LESSONS.md" "$FIX/dev"
  refused "with lib/$gone missing, a shell write under payload/ is refused too"
  runbash "SKIP_PAYLOAD_WRITE_CHECK=1 echo hi > $FIX/dev/payload/LESSONS.md" "$FIX/dev"
  allowed "with lib/$gone missing, the documented override still lets one command through"
  edit "$FIX/dev/tests/a.sh" "$FIX/dev"
  allowed "with lib/$gone missing, a write that names nothing under payload/ is not refused"
  OUT="$(printf '{"hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"%s","tool_input":{"command":"cat %s"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
    | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
  allowed "with lib/$gone missing, the check after a call refuses nothing, since the call already ran"
  # Nor after a call that failed, which already ran, or one refused, which never will (#3253).
  for after_ev in PostToolUseFailure PermissionDenied; do
    OUT="$(printf '{"hook_event_name":"%s","tool_name":"Bash","cwd":"%s","tool_input":{"command":"cat %s"}}' "$after_ev" "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
      | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
    allowed "with lib/$gone missing, $after_ev refuses nothing, since that call is over or never ran"
  done
done
HOOK="$SAVED_HOOK"

# A byte that is not UTF-8 anywhere in the payload: jq reads it as U+FFFD, and python3's text mode
# stdin raised on it, so the tool name came back as a dash and the write was allowed (claude-config
# #1900). The byte sits in a field the gate does not judge, so the refusal is about the write.
bad_byte_measured python-stdin "#1900 payload-write-gate reading a byte that is not UTF-8" || true
rm -f "$HOLD"
OUT="$(printf '{"tool_name":"Edit","session_id":"","cwd":"%s","tool_input":{"file_path":"%s","old_string":"a\xffb","new_string":"c"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
  | env LC_ALL="$BAD_BYTE_LOCALE" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
refused "an Edit under payload/ whose payload holds a byte that is not UTF-8 is still refused"
says "and it names the file, so the payload was read rather than guessed at" "$FIX/dev/payload/LESSONS.md"
OUT="$(printf '{"tool_name":"Bash","session_id":"","cwd":"%s","tool_input":{"command":"echo \xff > %s"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
  | env LC_ALL="$BAD_BYTE_LOCALE" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
refused "a shell write under payload/ whose command holds a byte that is not UTF-8 is still refused"
says "and it names the file" "$FIX/dev/payload/LESSONS.md"
OUT="$(printf '{"tool_name":"Edit","session_id":"","cwd":"%s","tool_input":{"file_path":"%s","old_string":"a\xffb","new_string":"c"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
  | env LC_ALL="$BAD_BYTE_LOCALE" SYNC_WATCH_PID_FILE="$NOPIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1)"; RC=$?
allowed "the control: the same payload with no watcher is allowed, so the refusal above is the write"

# A payload no reader can make sense of at all is not an empty one: one naming payload/ is refused,
# saying it could not be read, and one that names nothing there passes as before.
OUT="$(printf 'not json at all, but it names %s' "$FIX/dev/payload/LESSONS.md" \
  | ( cd "$FIX/dev" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1 ))"; RC=$?
refused "a payload nothing can parse that names payload/ is refused rather than allowed"
says "and the refusal says the payload could not be read" "could not be read"
OUT="$(printf 'not json at all' \
  | ( cd "$FIX/dev" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" bash "$HOOK" 2>&1 ))"; RC=$?
allowed "and one that names nothing under payload/ is not refused"

echo "payload write gate: a relative path is judged where the command runs, from a worktree too (claude-config#2128)"

# Laid out as a builder's is: a linked worktree on its own branch at .claude/worktrees/agent-x
# inside the primary checkout. Measured on 2026-11-03 through the installed gate from such an agent:
# the hook payload's cwd names the WORKTREE (a relative ../../../payload/ write was refused naming
# the primary checkout's payload/), and a cd earlier in the command moved the judged path. What did
# not follow the cd was a payload path written inside an inline script, which was judged against
# the payload's cwd: let through when the cd went to the primary checkout, refused naming the wrong
# file when it went to the worktree. And three kinds of path the gate could not place were let
# through unjudged: one under a directory not made yet, one held in a variable, and any after a cd
# to a variable.
P2128="$FIX/p2128"
mkdir -p "$P2128"
git init -q "$P2128/pri" 2>/dev/null
GG "$P2128/pri" symbolic-ref HEAD refs/heads/main
mkdir -p "$P2128/pri/payload/hooks"
: > "$P2128/pri/claude-sync"
printf 'x\n' > "$P2128/pri/payload/LESSONS.md"
GG "$P2128/pri" add claude-sync payload/LESSONS.md
GG "$P2128/pri" commit -q -m seed
WT2128="$P2128/pri/.claude/worktrees/agent-x"
GG "$P2128/pri" worktree add -q -b agent-x "$WT2128" 2>/dev/null
mkdir -p "$WT2128/tests"
[ -f "$WT2128/payload/LESSONS.md" ] && check "#2128 the nested worktree fixture was built" ok \
  || check "#2128 the nested worktree fixture was built" "no worktree at $WT2128"
rm -f "$HOLD"
# What was measured live, kept so a change to how a cwd is read shows here.
runbash "touch payload/hooks/z" "$WT2128"
allowed "#2128 a relative payload write from the worktree is judged in the worktree, and let through"
runbash "touch ../../../payload/hooks/z" "$WT2128"
refused "#2128 a relative path climbing out of the worktree is judged in the primary checkout"
says "#2128 and it names the primary checkout's file" "$P2128/pri/payload/hooks/z"
runbash "cd tests && touch ../../../../payload/hooks/z" "$WT2128"
refused "#2128 a relative cd earlier in the command moves where the write is judged"
# An inline script's payload path, after a cd: the script runs where the cd left it.
runbash "cd $P2128/pri && python3 -c \"open('payload/LESSONS.md','w')\"" "$WT2128"
refused "#2128 a python -c write after a cd into the primary checkout is refused"
says "#2128 and names the primary checkout's file" "$P2128/pri/payload/LESSONS.md"
runbash "cd $P2128/pri && python3 - <<'PY'
from pathlib import Path
Path('payload/LESSONS.md').write_text('x')
PY" "$WT2128"
refused "#2128 a heredoc script's write after a cd into the primary checkout is refused"
runbash "cd $WT2128 && python3 -c \"open('payload/LESSONS.md','w')\"" "$P2128/pri"
allowed "#2128 a python -c write after a cd into the worktree is judged there, not in the primary checkout"
runbash "python3 -c \"open('payload/LESSONS.md','w')\"" "$P2128/pri"
refused "#2128 control: the same script run in the primary checkout is refused"
# A path under a directory that is not there yet is still under payload/.
runbash "cp /tmp/x $P2128/pri/payload/newdir/x.sh" "$WT2128"
refused "#2128 a copy into a payload directory not made yet is refused"
runbash "mkdir -p payload/a/b" "$P2128/pri"
refused "#2128 a mkdir -p of nested new payload directories is refused"
runbash "mkdir -p tests/a/b" "$P2128/pri"
allowed "#2128 control: a mkdir -p of new directories outside payload/ is not"
# A path only the shell can work out is judged as the payload write it may be, never let through.
runbash "cp /tmp/x \"\$P/payload/LESSONS.md\"" "$P2128/pri"
refused "#2128 a copy to a variable's payload/ path is refused"
says "#2128 and the refusal says the path could not be worked out" "only the shell can work out"
runbash "cd \"\$P\" && echo x > payload/LESSONS.md" "$WT2128"
refused "#2128 a payload write after a cd to a variable is refused, even from the worktree"
runbash "cd - && echo x > payload/LESSONS.md" "$WT2128"
refused "#2128 a payload write after a cd to an unknown previous directory is refused"
runbash "echo x > \"\$PWD/payload/LESSONS.md\"" "$P2128/pri"
refused "#2128 a write to \$PWD/payload/ is judged in the directory the command runs in, here the primary checkout"
runbash "echo x > \"\$PWD/payload/LESSONS.md\"" "$WT2128"
allowed "#2128 and from the worktree, \$PWD/payload/ is the worktree's own"
runbash "cd \"\$T\" && echo x > out.txt" "$WT2128"
allowed "#2128 control: a write after a cd to a variable that names no payload path is not refused"
runbash "cat \"\$P/payload/LESSONS.md\" > /tmp/out" "$P2128/pri"
allowed "#2128 control: reading a variable's payload/ path is still a read"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$HOLD"
runbash "cp /tmp/x \"\$P/payload/LESSONS.md\"" "$P2128/pri"
allowed "#2128 a hold of this session's lets a path only the shell knows through"
rm -f "$HOLD"
# With the reading of where wrapped commands run failing, a cd is still followed, never dropped.
HOOK_SAVED="$HOOK"; HOOK="$FIX/brokenreader/payload-write-gate.sh"
runbash "cd $P2128/pri && bash -c 'touch payload/LESSONS.md'" "$WT2128"
refused "#2128 with the wrapped reading failing, a wrapped write after a cd into the primary checkout is refused"
HOOK="$HOOK_SAVED"

echo "payload write gate: pushd, popd and chdir are followed where the shell follows them (claude-config#3872)"

# A command after chdir (the name zsh also gives cd) runs where the chdir went, and a script file
# run after a pushd is the one in the folder the pushd went to, so each is judged there as well as
# where the session is. Asked from the #2128 builder worktree and from a folder outside any
# checkout.
printf '#!/bin/bash\nln -s payload/hooks made-link\n' > "$P2128/pri/rel.sh"
runbash "chdir $P2128/pri; echo x > payload/LESSONS.md" "$WT2128"
refused "#3872 a redirect after a chdir into the primary checkout is refused"
says "#3872 and names the primary checkout's file" "$P2128/pri/payload/LESSONS.md"
runbash "chdir $P2128/pri && rm payload/LESSONS.md" "$WT2128"
refused "#3872 a remove joined to that chdir by && is refused"
runbash "bash -c 'chdir $P2128/pri; rm payload/LESSONS.md'" "$WT2128"
refused "#3872 a chdir inside a command string moves the commands after it"
runbash "chdir $P2128/pri; python3 -c \"open('payload/LESSONS.md','w')\"" "$WT2128"
refused "#3872 an inline script after a chdir into the primary checkout is refused"
runbash "pushd $P2128/pri; bash rel.sh" "$FIX/elsewhere"
refused "#3872 a script file run after a pushd is read from the folder the pushd went to"
runbash "pushd $P2128/pri && bash rel.sh" "$FIX/elsewhere"
refused "#3872 the same joined by &&"
runbash "chdir $P2128/pri; bash rel.sh" "$FIX/elsewhere"
refused "#3872 a script file run after a chdir is read from the folder the chdir went to"
runbash "pushd $FIX/elsewhere; popd; bash rel.sh" "$P2128/pri"
refused "#3872 control: a script file run after a pushd and its popd is read from where the shell came back to"
runbash "chdir tests; echo x > t.txt" "$WT2128"
allowed "#3872 twin: a chdir inside the worktree and a write there is let through"
runbash "pushd $FIX/elsewhere; bash rel.sh" "$WT2128"
allowed "#3872 twin: a script that is in neither folder, with no payload path named, is let through"
runbash "chdir $WT2128; rm payload/LESSONS.md" "$P2128/pri"
refused "#3872 control: a shell with no chdir stays where it was, so the session folder is still judged"
runbash "pushd $FIX/elsewhere && bash $P2128/pri/rel.sh" "$P2128/pri"
refused "#3872 control: the script file is still read from the session folder as well, as it always was"
runbash "cd $P2128/pri; bash rel.sh" "$FIX/elsewhere"
refused "#3872 control: a script file run after a cd was always read from where the cd went"
rm -f "$P2128/pri/rel.sh"

echo "payload write gate: the files of a worktree a command removed are not edits at risk (claude-config#3165)"

# On 2026-11-17 a session ran git worktree remove on a detached worktree of main under
# .claude/worktrees/, and the check after it reported 1398 files changed under payload/ and told it
# to take a 120 minute hold before anything else. Every one was a file of that worktree ceasing to
# exist, with nothing uncommitted: there is nothing left there for the daemon to revert, and a hold
# protects nothing. A detached worktree is at risk while it exists (#800 lets through only one on
# its own branch), so the note before the call covers it; what changes is the reading afterwards.
R="$FIX/rm3165"
mkdir -p "$R"
git init -q "$R/primary" 2>/dev/null
GG "$R/primary" symbolic-ref HEAD refs/heads/main
mkdir -p "$R/primary/payload/hooks"
: > "$R/primary/claude-sync"
printf 'a\n' > "$R/primary/payload/a.md"
printf 'b\n' > "$R/primary/payload/b.md"
printf 'h\n' > "$R/primary/payload/hooks/h.sh"
GG "$R/primary" add claude-sync payload
GG "$R/primary" commit -q -m seed
# The installed config holds every one of those files, with other bytes, as ~/.claude did: a file
# it lacked would already be left out as a removal with nothing to revert (claude-config#1211).
printf 'installed a\n' > "$INST/a.md"; printf 'installed b\n' > "$INST/b.md"
mkdir -p "$INST/hooks"; printf 'installed h\n' > "$INST/hooks/h.sh"
mkwt(){ GG "$R/primary" worktree add -q --detach "$R/$1" main 2>/dev/null; }
rmwt(){ GG "$R/primary" worktree remove "$@" 2>/dev/null; }
rm -f "$HOLD"
mkwt wt1
[ -f "$R/wt1/payload/hooks/h.sh" ] && check "#3165 the detached worktree fixture was built" ok \
  || check "#3165 the detached worktree fixture was built" "no worktree at $R/wt1"
# Run from inside the worktree, as the session was, so the note covers it by where the command runs.
prepost PreToolUse "git -C $R/primary worktree remove $R/wt1" "$R/wt1" r1
rmwt "$R/wt1"
[ ! -e "$R/wt1" ] && check "#3165 git worktree remove left nothing of the worktree" ok \
  || check "#3165 git worktree remove left nothing of the worktree" "$R/wt1 is still there"
prepost PostToolUse "git -C $R/primary worktree remove $R/wt1" "$R/wt1" r1
allowed "#3165 removing a clean detached worktree is silent afterwards"
# Named by a payload path in the command's words instead, from the primary checkout.
mkwt wt2
prepost PreToolUse "cat $R/wt2/payload/a.md; git worktree remove $R/wt2" "$R/primary" r2
rmwt "$R/wt2"
prepost PostToolUse "cat $R/wt2/payload/a.md; git worktree remove $R/wt2" "$R/primary" r2
allowed "#3165 and so is one the command names, run from the primary checkout"

# What still warns, exactly as before.
# A real edit to the checkout, alone, and then the same edit in the same command as a removal: the
# two warnings must be the same text, so the removal hides nothing and changes no word.
prepost PreToolUse "python3 $FIX/w.py" "$R/primary" r3
printf 'edited\n' > "$R/primary/payload/a.md"
prepost PostToolUse "python3 $FIX/w.py" "$R/primary" r3
ALONE_RC="$RC"; ALONE="$OUT"
GG "$R/primary" checkout -q -- payload/a.md
mkwt wt3
prepost PreToolUse "python3 $FIX/w.py; git worktree remove $R/wt3/payload/../" "$R/primary" r4
printf 'edited\n' > "$R/primary/payload/a.md"
rmwt "$R/wt3"
prepost PostToolUse "python3 $FIX/w.py; git worktree remove $R/wt3/payload/../" "$R/primary" r4
if [ "$ALONE_RC" -eq 2 ] && [ "$RC" -eq 2 ]; then check "#3165 a real edit made with a worktree removal still warns" ok
else check "#3165 a real edit made with a worktree removal still warns" "alone exit $ALONE_RC, with removal exit $RC, said: ${OUT:0:160}"; fi
says "#3165 naming the edited file" "$R/primary/payload/a.md"
says "#3165 with the hold advice" "claude-sync hold 120"
if [ "$OUT" = "$ALONE" ]; then check "#3165 and its warning is word for word the one the edit alone gives" ok
else check "#3165 and its warning is word for word the one the edit alone gives" "alone: ${ALONE:0:200} / with removal: ${OUT:0:200}"; fi
GG "$R/primary" checkout -q -- payload/a.md
# A file removed from the checkout itself, in the same command as a removal, is still reported.
mkwt wt4
prepost PreToolUse "python3 $FIX/w.py; git worktree remove $R/wt4/payload/../" "$R/primary" r5
rm -f "$R/primary/payload/b.md"
rmwt "$R/wt4"
prepost PostToolUse "python3 $FIX/w.py; git worktree remove $R/wt4/payload/../" "$R/primary" r5
says "#3165 a file removed from the checkout in the same command is still reported" "$R/primary/payload/b.md"
case "$OUT" in *"$R/wt4/"*) check "#3165 while the removed worktree's files are not" "it listed $R/wt4" ;; *) check "#3165 while the removed worktree's files are not" ok ;; esac
says "#3165 and counts only the checkout's file" "1 file(s) changed"
GG "$R/primary" checkout -q -- payload/b.md
# Files removed from a worktree that is still there are still reported, all of payload/ included:
# the worktree remains for the daemon to reach.
mkwt wt5
prepost PreToolUse "python3 $FIX/w.py" "$R/wt5" r6
rm -rf "$R/wt5/payload"
prepost PostToolUse "python3 $FIX/w.py" "$R/wt5" r6
if [ "$RC" -eq 2 ]; then check "#3165 a worktree's payload removed while the worktree stays is still reported" ok
else check "#3165 a worktree's payload removed while the worktree stays is still reported" "exit $RC, said: ${OUT:0:160}"; fi
says "#3165 naming its files" "$R/wt5/payload/hooks/h.sh"
# The checkout the daemon mirrors is never a worktree that went away, even when the whole folder is
# gone: only a LINKED worktree is read as removed whole.
git clone -q "$R/primary" "$R/devclone" 2>/dev/null
prepost PreToolUse "python3 $FIX/w.py" "$R/devclone" r7
rm -rf "$R/devclone"
prepost PostToolUse "python3 $FIX/w.py" "$R/devclone" r7
if [ "$RC" -eq 2 ]; then check "#3165 a primary checkout deleted whole is still reported" ok
else check "#3165 a primary checkout deleted whole is still reported" "exit $RC, said: ${OUT:0:160}"; fi
says "#3165 with the hold advice as before" "claude-sync hold 120"
# Uncommitted work in a worktree removed by force is a real loss. It is still spoken for, in words of
# its own: a hold cannot bring back a file that no longer exists, so it is not advised.
mkwt wt6
printf 'unsaved\n' > "$R/wt6/payload/b.md"
printf 'new\n' > "$R/wt6/payload/hooks/new.sh"
prepost PreToolUse "git worktree remove --force $R/wt6/payload/../" "$R/primary" r8
rmwt --force "$R/wt6"
prepost PostToolUse "git worktree remove --force $R/wt6/payload/../" "$R/primary" r8
if [ "$RC" -eq 2 ]; then check "#3165 uncommitted files of a worktree removed by force are still reported" ok
else check "#3165 uncommitted files of a worktree removed by force are still reported" "exit $RC, said: ${OUT:0:160}"; fi
says "#3165 naming a modified one" "$R/wt6/payload/b.md"
says "#3165 and an untracked one" "$R/wt6/payload/hooks/new.sh"
says "#3165 saying they had uncommitted changes" "had uncommitted changes when this command started"
case "$OUT" in *"$R/wt6/payload/a.md"*) check "#3165 and only those, not its committed files" "it listed a.md" ;; *) check "#3165 and only those, not its committed files" ok ;; esac
case "$OUT" in *"claude-sync hold 120"*) check "#3165 with no hold advice, which would protect nothing" "it advised a hold" ;; *) check "#3165 with no hold advice, which would protect nothing" ok ;; esac
# One command removing a clean worktree and a dirty one names only the worktree the loss was in.
mkwt wt8; mkwt wt9
printf 'unsaved\n' > "$R/wt9/payload/b.md"
prepost PreToolUse "git worktree remove --force $R/wt8/payload/../ $R/wt9/payload/../" "$R/primary" r10
rmwt "$R/wt8"; rmwt --force "$R/wt9"
prepost PostToolUse "git worktree remove --force $R/wt8/payload/../ $R/wt9/payload/../" "$R/primary" r10
says "#3165 removing a clean and a dirty worktree together names the dirty one" "($R/wt9)"
case "$OUT" in *"$R/wt8"*) check "#3165 and not the clean one, where nothing was lost" "it named $R/wt8" ;; *) check "#3165 and not the clean one, where nothing was lost" ok ;; esac
# When git cannot say what was uncommitted before the call, nothing can be called safe: the
# removed worktree's files are reported as they were before #3165 (L42).
FAKEST="$FIX/fakestatus"; mkdir -p "$FAKEST"
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = "status" ] && exit 1; done\nexec %s "$@"\n' "$(command -v git)" > "$FAKEST/git"
chmod +x "$FAKEST/git"
mkwt wt7
PATH="$FAKEST:$PATH" prepost PreToolUse "git worktree remove $R/wt7/payload/../" "$R/primary" r9
rmwt "$R/wt7"
prepost PostToolUse "git worktree remove $R/wt7/payload/../" "$R/primary" r9
if [ "$RC" -eq 2 ]; then check "#3165 with git status failing before the call, the removed worktree's files are reported as before" ok
else check "#3165 with git status failing before the call, the removed worktree's files are reported as before" "exit $RC, said: ${OUT:0:160}"; fi
says "#3165 with the hold advice as before" "claude-sync hold 120"
says "#3165 naming them" "$R/wt7/payload/hooks/h.sh"

echo "payload write gate: a watcher it cannot read is not one that is absent (claude-config#3547)"

# The watcher's command line is read with ps. Its failure was discarded, so a ps that could not run
# gave an empty answer, the gate read that as no watcher, and every payload write was allowed with
# nothing said: found on 2026-11-24 under a wrapper that forbade ps. Each case below takes ps away
# for the gate alone, a stand in first on PATH that fails or a PATH that reaches none, so the fault
# stays visible whatever a wrapper around the suite allows.
SID=""
rm -f "$HOLD"
BADPS="$FIX/badps"; QUIETPS="$FIX/quietps"; mkdir -p "$BADPS" "$QUIETPS"
printf '#!/bin/sh\necho "ps: operation not permitted" >&2\nexit 1\n' > "$BADPS/ps"
printf '#!/bin/sh\nexit 0\n' > "$QUIETPS/ps"
chmod +x "$BADPS/ps" "$QUIETPS/ps"
# The fixture's own premise, asserted rather than assumed (L159).
if PATH="$BADPS:$PATH" ps -o command= -p "$WPID" >/dev/null 2>&1; then
  check "#3547 the stand in ps really fails" "it answered, so nothing below measures a ps that cannot run"
else check "#3547 the stand in ps really fails" ok; fi
UNREAD_WORDS="could not read whether a watch daemon is live"
LIVE_WORDS="a watch daemon is live on this Mac running from another clone"
unsaid(){ case "$OUT" in *"$2"*) check "$1" "it said '$2'" ;; *) check "$1" ok ;; esac; }

PATH="$BADPS:$PATH" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#3547 with a ps that fails, a payload Edit in a development checkout is refused, not allowed"
says "#3547 and the refusal says the watcher could not be read" "$UNREAD_WORDS"
says "#3547 and names the command it ran" "ps -o command= -p $WPID"
says "#3547 and how that command ended" "exited 1"
says "#3547 and the file it refused" "$FIX/dev/payload/LESSONS.md"
says "#3547 and gives the hold command, which needs no ps" "claude-sync hold"
says "#3547 and the way that needs no hold at all" "Edit ~/.claude directly"
# A message may claim only what its check measured (L11): nothing here saw a live watcher.
unsaid "#3547 and it does not claim a watcher is live, which nothing measured" "$LIVE_WORDS"
PATH="$BADPS:$PATH" runbash "echo x > payload/LESSONS.md" "$FIX/dev"
refused "#3547 with a ps that fails, a shell write under payload is refused too"
says "#3547 saying the watcher could not be read" "$UNREAD_WORDS"
PATH="$BADPS:$PATH" runbash "cp /tmp/x \"\$P/payload/LESSONS.md\"" "$FIX/dev"
refused "#3547 and so is a write to a path only the shell can work out"
says "#3547 saying the watcher could not be read" "$UNREAD_WORDS"
# A reading that ended before its last line claims no live watcher either (claude-config#3872).
HOOK_KEPT="$HOOK"; HOOK="$FIX/endszeroreader/payload-write-gate.sh"
PATH="$BADPS:$PATH" runbash "ls" "$FIX/elsewhere"
refused "#3872 with a ps that fails, a command whose reading ended early is refused"
says "#3872 naming what was refused" "$NO_VERDICT"
says "#3872 saying the watcher could not be read" "$UNREAD_WORDS"
unsaid "#3872 and it does not claim a watcher is live, which nothing measured" "$LIVE_WORDS"
HOOK="$HOOK_KEPT"
PATH="$QUIETPS:$PATH" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#3547 a ps that exits 0 and says nothing of a running process is refused the same way"
says "#3547 saying the watcher could not be read" "$UNREAD_WORDS"
# Which clone the watcher runs from is read from the same command line, so its own clone cannot be
# told from any other while ps cannot run, and is refused with the rest.
PATH="$BADPS:$PATH" edit "$FIX/src/payload/LESSONS.md" "$FIX/src"
refused "#3547 the clone the watcher runs from cannot be told apart then, and is refused too"
says "#3547 saying the watcher could not be read" "$UNREAD_WORDS"
PATH="$BADPS:$PATH" edit "$G/primary/payload/a.md" "$G/primary"
refused "#3547 and the primary checkout of a repository with worktrees"

# ps MISSING, not failing: a PATH that reaches everything this gate runs but ps.
NOPS_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-nops.XXXXXXXX")"
NOPS="$NOPS_ROOT/bin"; NOPSPY="$NOPS_ROOT/nopy"; mkdir -p "$NOPS" "$NOPSPY"
for tool in bash sh grep sed awk tr cat cut head sort dirname basename env uname mkdir mv rm date find comm cmp touch python3 git; do
  toolpath="$(command -v "$tool" 2>/dev/null)"
  [ -n "$toolpath" ] && ln -s "$toolpath" "$NOPS/$tool" 2>/dev/null
  [ -n "$toolpath" ] && [ "$tool" != python3 ] && ln -s "$toolpath" "$NOPSPY/$tool" 2>/dev/null
done
if PATH="$NOPS" "$NOPS/bash" -c 'command -v ps >/dev/null 2>&1'; then
  check "#3547 the bare directory really reaches no ps" "it found one, so nothing below measures its absence"
else check "#3547 the bare directory really reaches no ps" ok; fi
# And a python3 that runs from it, or the refusal below would be the missing reader's (#480).
if [ "$(PATH="$NOPS" "$NOPS/bash" -c 'python3 -c "print(1)"' 2>/dev/null)" = 1 ]; then
  check "#3547 and still reaches a python3 that runs" ok
else check "#3547 and still reaches a python3 that runs" "python3 did not run from the bare directory, so the case below would measure that instead"; fi
PATH="$NOPS" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#3547 with no ps on PATH, a payload write is refused, not allowed"
says "#3547 saying the watcher could not be read" "$UNREAD_WORDS"
says "#3547 and that ps could not be started" "exited 127"
unsaid "#3547 and it is not the missing reader's refusal" "python3 is not on PATH"
# Neither reader: the call cannot be read and nor can the watcher. Refused, saying both.
if PATH="$NOPSPY" "$NOPSPY/bash" -c 'command -v python3 >/dev/null 2>&1 || command -v ps >/dev/null 2>&1'; then
  check "#3547 the second bare directory reaches neither python3 nor ps" "it found one"
else check "#3547 the second bare directory reaches neither python3 nor ps" ok; fi
OUT="$(printf '{"tool_name":"Edit","session_id":"","cwd":"%s","tool_input":{"file_path":"%s"}}' "$FIX/dev" "$FIX/dev/payload/LESSONS.md" \
  | ( cd "$FIX/dev" && env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PATH="$NOPSPY" "$NOPSPY/bash" "$HOOK" 2>&1 ))"; RC=$?
refused "#3547 with neither python3 nor ps, a call naming payload/ is refused, not allowed"
says "#3547 naming the reader of the call that is missing" "python3"
says "#3547 and saying the watcher could not be read either" "$UNREAD_WORDS"
unsaid "#3547 without claiming a watcher is live" "$LIVE_WORDS"
rm -rf "$NOPS_ROOT"

# What no command text can show is still caught after it runs: the note is taken before the call
# when the watcher could not be read, and the change is reported after it in those words.
PATH="$BADPS:$PATH" prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" u1
allowed "#3547 a script file is not refused before it runs over a ps that fails, since nothing shows its target"
printf 'unread one\n' > "$FIX/dev/payload/LESSONS.md"
PATH="$BADPS:$PATH" prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" u1
if [ "$RC" -eq 2 ]; then check "#3547 and a payload file it changed is reported afterwards" ok
else check "#3547 and a payload file it changed is reported afterwards" "exit $RC, said: ${OUT:0:160}"; fi
says "#3547 naming the file" "$FIX/dev/payload/LESSONS.md"
says "#3547 saying the watcher could not be read" "$UNREAD_WORDS"
says "#3547 and giving the hold command" "claude-sync hold"
unsaid "#3547 without claiming a watcher was live" "with a watch daemon live from another clone"
# ps failing only AFTER the call: the note was taken with a live watcher seen, and a reading that
# fails afterwards is not the watcher having gone.
prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" u2
printf 'unread two\n' > "$FIX/dev/payload/LESSONS.md"
PATH="$BADPS:$PATH" prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" u2
if [ "$RC" -eq 2 ]; then check "#3547 a ps that fails only after the call does not silence the report" ok
else check "#3547 a ps that fails only after the call does not silence the report" "exit $RC, said: ${OUT:0:160}"; fi
says "#3547 which says the watcher could not be read" "$UNREAD_WORDS"

# And nothing else (L36, L54). A hold is read without ps, so the way on the refusal names works.
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$HOLD"
PATH="$BADPS:$PATH" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "#3547 a hold in force still lets the write through while ps cannot run"
PATH="$BADPS:$PATH" prepost PreToolUse "python3 $FIX/w.py" "$FIX/dev" u3
printf 'unread three\n' > "$FIX/dev/payload/LESSONS.md"
PATH="$BADPS:$PATH" prepost PostToolUse "python3 $FIX/w.py" "$FIX/dev" u3
allowed "#3547 and a change made under that hold is not reported"
rm -f "$HOLD"
# Nothing mirrors into a linked worktree on its own branch, wherever a watcher runs from.
PATH="$BADPS:$PATH" edit "$G/wt/payload/a.md" "$G/wt"
allowed "#3547 a linked worktree on its own branch is still let through while ps cannot run"
PATH="$BADPS:$PATH" edit "$FIX/dev/tests/a.sh" "$FIX/dev"
allowed "#3547 a write outside payload is not refused over a ps it never needed"
PATH="$BADPS:$PATH" runbash "cat $FIX/dev/payload/LESSONS.md" "$FIX/dev"
allowed "#3547 nor is a command that only reads a payload file"
# ps is asked only about a pid that is running: with no pid file, or one naming a dead pid, there
# is no watcher, and that is settled without it.
PATH="$BADPS:$PATH" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$NOPIDF"
allowed "#3547 with no pid file the write is allowed whatever ps does"
printf '%s\n' "999999" > "$FIX/dead.pid"
PATH="$BADPS:$PATH" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$FIX/dead.pid"
allowed "#3547 and with a pid file naming a dead pid"
# The shell's own test of the pid can be refused as well: kill -0 exits 1 for a process it may not
# signal exactly as for one that is gone, so a refusal was read as a dead pid. Pid 1 is running on
# every machine and belongs to another account, so the gate's shell may not signal it.
printf '1\n' > "$FIX/init.pid"
if kill -0 1 2>/dev/null; then
  echo "SUITE-PART-UNMEASURED #3547 a pid the gate may not signal: this account may signal pid 1, so none could be found"
else
  PATH="$BADPS:$PATH" edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$FIX/init.pid"
  refused "#3547 a pid the gate may not signal, with a ps that fails, is refused, not taken for a dead one"
  says "#3547 saying the watcher could not be read" "$UNREAD_WORDS"
  edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev" "$FIX/init.pid"
  allowed "#3547 control: once ps says that pid is another process, there is no watcher and the write is allowed"
fi
# The controls: with ps answering, the same writes are judged exactly as before (L159).
edit "$FIX/dev/payload/LESSONS.md" "$FIX/dev"
refused "#3547 control: with ps answering, the write is refused for the live watcher"
says "#3547 control: in the words for a watcher that was seen" "$LIVE_WORDS"
unsaid "#3547 control: and not in the words for one that could not be read" "$UNREAD_WORDS"
edit "$FIX/src/payload/LESSONS.md" "$FIX/src"
allowed "#3547 control: and the clone the watcher runs from is let through again"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
