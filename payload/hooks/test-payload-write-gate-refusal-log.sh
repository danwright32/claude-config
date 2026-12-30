#!/usr/bin/env bash
# Tests for the payload write gate's refusal log.
#
# Each refusal the gate makes names every reading that refused it, in the last sentence it says,
# and the installed gate writes it to a log on this Mac that a replay can read back
# (tools/payload-gate-replay.sh). What this suite holds:
#   1. each kind of refusal names its readings, and the log record names the same;
#   2. what a record keeps: the least a replay needs, a secret taken out, an Edit's text never,
#      and of a file the gate read only its path and a hash;
#   3. where the log is: beside the installed gate alone, unless a full path is named, never for
#      a call let through, and never from a suite;
#   4. how it is bounded in size and age, and that a bad line stops no later record;
#   5. a log that cannot be written leaves the refusal standing, exactly as it was said, and a
#      call let through stays let through and silent.
#
# Every file here is a stand in under a temporary folder. The watcher is a real process with a
# real command line, for the reason test-payload-write-gate.sh gives.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"
# The pipes here stand where a file should be, and are made by lib/fifo-gate.sh, whose keeper holds
# each open so that nothing waits at one past the hang ceiling.
. "$DIR/lib/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$DIR/lib/fifo-gate.sh" || { echo "FAIL: lib/fifo-gate.sh could not be read, so this suite's pipes would have no keeper"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-refusal-log: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

while :; do
  FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-log.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
  case "${FIX_MADE##*/}" in *cd*) rmdir "$FIX_MADE" || not_run "could not remove $FIX_MADE" ;; *) break ;; esac
done
FIX="$(cd "$FIX_MADE" && pwd -P)" || not_run "cannot enter $FIX_MADE"
[ -n "$FIX" ] && [ -d "$FIX" ] || not_run "the work folder $FIX_MADE resolved to nothing"
trap 'chmod -R u+rwx "$FIX" 2>/dev/null; rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

mkdir -p "$FIX/dev/payload/hooks" "$FIX/dev/tests" "$FIX/src/payload/hooks" "$FIX/elsewhere" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
: > "$FIX/dev/tests/a.sh"
: > "$FIX/elsewhere/a.txt"
: > "$FIX/elsewhere/one"
ln "$FIX/elsewhere/one" "$FIX/elsewhere/two"
printf 'ln -s ../tests/a.sh payload/hooks/z.sh\n' > "$FIX/dev/tests/mk.sh"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *) not_run "the fixture watcher process could not be started with a readable command line" ;;
esac

RC=0; OUT=""; ERR=""
unset CLAUDE_CODE_SESSION_ID
SID="11111111-aaaa-4bbb-8ccc-000000000001"
# The log each call writes to: a folder of this fixture, named to the gate. LOG= on a call names
# another; LOG=unset leaves the gate to its default.
LOG="$FIX/log"
gate(){ # gate <payload json>: runs ${GATE:-$HOOK} with the fixture's watcher, stdout to OUT, stderr to ERR
  local logenv="PAYLOAD_WRITE_REFUSAL_LOG=$LOG"
  [ "$LOG" = unset ] && logenv="PAYLOAD_WRITE_REFUSAL_LOG_UNSET=1"
  printf '%s' "$1" | env -u PAYLOAD_WRITE_REFUSAL_LOG "$logenv" HOME="${GATE_HOME:-$HOME}" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "${GATE:-$HOOK}" >"$FIX/out" 2>"$FIX/err"
  RC=$?
  OUT="$(cat "$FIX/out")"; ERR="$(cat "$FIX/err")"
}
bashcall(){ python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_use_id": "toolu_log_test", "hook_event_name": "PreToolUse", "tool_input": {"command": sys.argv[1]}}))
' "$1" "${2:-$FIX/dev}" "$SID"; }
runbash(){ gate "$(bashcall "$@")"; }
runedit(){ # runedit <file_path> <new text>
  gate "$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Edit", "session_id": sys.argv[3], "cwd": sys.argv[4], "tool_use_id": "toolu_log_edit", "hook_event_name": "PreToolUse", "tool_input": {"file_path": sys.argv[1], "old_string": "", "new_string": sys.argv[2]}}))
' "$1" "$2" "$SID" "$FIX/dev")"
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${ERR:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${ERR:0:160}"; fi
}
says(){ case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2', said: ${ERR:0:200}"; esac; }
first_line_is(){ local f="${ERR%%$'\n'*}"; [ "$f" = "$2" ] && check "$1" ok || check "$1" "first line was: ${f:0:160}"; }
# The last line the gate said, which names the reading.
last_says(){
  local l; l="$(printf '%s\n' "$ERR" | sed '/^[[:space:]]*$/d' | tail -1)"
  case "$l" in *"$2"*) check "$1" ok ;; *) check "$1" "last line did not say '$2': ${l:0:200}" ;; esac
}
records(){ # records <log folder>: how many records its live file holds
  [ -f "$1/refusals.jsonl" ] && grep -c '' "$1/refusals.jsonl" || echo 0
}
field(){ # field <log folder> <python expression over r, the last record>
  python3 -c '
import json, sys
lines = open(sys.argv[1] + "/refusals.jsonl").read().splitlines()
r = json.loads(lines[-1])
print(eval(sys.argv[2]))
' "$1" "$2" 2>&1
}
field_is(){ # field_is <name> <log folder> <expression> <expected>
  local got; got="$(field "$2" "$3")"
  [ "$got" = "$4" ] && check "$1" ok || check "$1" "$3 was '${got:0:200}', not '$4'"
}
fresh(){ chmod -R u+rwx "$LOG" 2>/dev/null; rm -rf "$LOG"; }

# The fixture is only a fixture if a plain write is refused and a plain write elsewhere is not.
fresh
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "control a01: a redirect to the checkout's payload is refused"
runbash "echo x > $FIX/dev/tests/a.sh"
allowed "control a02: a redirect outside payload is let through"

echo "1. each refusal names the reading that made it, and the log names the same"

fresh
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "n01: a redirect into payload is refused"
first_line_is "n01: its first line is the refusal it always was" "claude-sync: REFUSED a write to $FIX/dev/payload/LESSONS.md."
last_says "n01: its last line names the heredoc line reading" "(lines)"
field_is "n01: the record names the same readings, one here" "$LOG" 'r["readings"]' "['lines']"
field_is "n01: and what was refused" "$LOG" 'r["what"]' "$FIX/dev/payload/LESSONS.md"

# A quoted path an inline script writes is found by the path reading, applied to a line of the
# command, and that reading is what the refusal names, never the line reading it was applied to.
fresh
runbash "cd $FIX/dev && python3 -c \"open('payload/LESSONS.md','w').write('x')\""
refused "n10: an inline script given as a string, writing a payload file, is refused"
last_says "n10: its last line names the path reading, which found the destination" "(paths)"
field_is "n10: the record names the same, and not the line reading" "$LOG" 'r["readings"]' "['paths']"

fresh
runedit "$FIX/dev/payload/LESSONS.md" "new text"
refused "n02: an Edit of a payload file is refused"
last_says "n02: it names the tool's own path" "(tool path)"
field_is "n02: the record names the same" "$LOG" 'r["readings"]' "['tool path']"

fresh
runbash "cd $FIX/dev/payload && sed -i '' 's/a/b/' ../tests/a.sh"
refused "n03: a sed -i run in payload/, whose expression is also the name of a file there, is refused"
last_says "n03: it names the sed expression row of the text table" "(row: sed expression)"
field_is "n03: the record names the same" "$LOG" '"row: sed expression" in r["readings"]' "True"

fresh
runbash "echo x > $FIX/elsewhere/one"
refused "n04: a write to a file with two names is refused"
last_says "n04: it names the real path reading" "(real path)"
field_is "n04: the record names the same" "$LOG" '"real path" in r["readings"]' "True"

fresh
runbash 'echo x > "$RA/payload/x"'
refused "n05: a path only the shell can work out is refused"
last_says "n05: it names the reading that found it" "(lines)"
field_is "n05: the record keeps the path as written" "$LOG" 'r["what"]' '$RA/payload/x'

fresh
runbash "cd $FIX/dev && bash tests/mk.sh"
refused "n06: a script file that links into payload is refused"
last_says "n06: it names the script file reading" "(script files)"
field_is "n06: the record names the same" "$LOG" '"script files" in r["readings"]' "True"

# The reading marks the path a typed symbolic link is made at, and the text the link holds, and
# the real path step hands each on without its mark. The refusal names the reading that found
# the path all the same, as it does for a hard link, whose words carry no mark.
fresh
runbash "ln $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/hard.sh"
refused "n11: a hard link made in a payload folder is refused"
READING11="$(field "$LOG" 'r["readings"]')"
fresh
runbash "ln -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/new.sh"
refused "n12: a typed symbolic link made in a payload folder is refused"
field_is "n12: the record names the reading that found the path of the link, as for the hard link" "$LOG" 'r["readings"]' "$READING11"
field_is "n12: and that is the reading of the lines of the command" "$LOG" 'r["readings"]' "['lines']"
last_says "n12: its last line names the same" "(lines)"
field_is "n12: what was refused is the path of the link, with no mark on it" "$LOG" 'r["what"]' "$FIX/dev/payload/hooks/new.sh"
fresh
runbash "ln -s $FIX/dev/payload/LESSONS.md $FIX/elsewhere/to-lessons"
refused "n13: a typed symbolic link whose text is a payload file is refused"
field_is "n13: the record names the reading that found the text of the link" "$LOG" 'r["readings"]' "['lines']"
last_says "n13: its last line names the same" "(lines)"
field_is "n13: what was refused is the payload file, with no mark on it" "$LOG" 'r["what"]' "$FIX/dev/payload/LESSONS.md"
fresh
runbash "ln -s payload/LESSONS.md ../elsewhere/to-lessons" "$FIX/dev"
refused "n14: the same with the text and the link named from where the call runs"
field_is "n14: the record names a reading of the command, never the real path reading alone" "$LOG" 'r["readings"] != ["real path"] and r["readings"] != ["unknown"]' "True"
# Where the real path step does not run, a line reaches the writer with its mark still on it.
# The writer is run here as the gate runs it, on such a line, with the origins keyed by it. What
# it recorded is compared with its control characters written out, so a mark left on shows.
writer_given(){ # writer_given <line> <reading>: the writer on one line, the Bash call a stand in
  python3 -c '
import json, sys
print(json.dumps({"by": {sys.argv[1]: [sys.argv[2]]}}))
' "$1" "$2" > "$FIX/origins.json"
  bashcall "true" | env PWG_LOG="$LOG" PWG_READING="" PWG_LINE="$1" PWG_TOOL=Bash PWG_GATE="$HOOK" \
    PWG_REDACT="$DIR/lib/ai-review-common.sh" python3 -B -I "$DIR/lib/payload-write-refusal-log.py" 3< "$FIX/origins.json" > "$FIX/writer.out" 2>/dev/null
}
fresh
writer_given $'\x07'"$FIX/dev/payload/hooks/new.sh" lines
field_is "n15: a line still marked as the path a link is made at is recorded as that path" "$LOG" 'r["what"].encode("unicode_escape").decode()' "$FIX/dev/payload/hooks/new.sh"
field_is "n15: under the reading that found it" "$LOG" 'r["readings"]' "['lines']"
fresh
writer_given $'\x03\x08'"$FIX/dev/payload/LESSONS.md" lines
field_is "n16: a line still marked as the text a link holds is recorded as that path" "$LOG" 'r["what"].encode("unicode_escape").decode()' "$FIX/dev/payload/LESSONS.md"
field_is "n16: under the reading that found it" "$LOG" 'r["readings"]' "['lines']"

fresh
mkdir -p "$FIX/nolib/lib"
cp "$HOOK" "$FIX/nolib/payload-write-gate.sh"
cp -RL "$DIR/lib/." "$FIX/nolib/lib/"
rm -f "$FIX/nolib/lib/sync-clone.sh"
GATE="$FIX/nolib/payload-write-gate.sh" runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "n07: a gate missing a library refuses a call naming payload/"
last_says "n07: it names no reading, a library it could not load" "(library)"
field_is "n07: the record names the same" "$LOG" 'r["readings"]' "['library']"

fresh
# A payload it cannot read is judged in the folder the gate runs in, never one the suite was run from.
cd "$FIX/dev" || not_run "cannot enter $FIX/dev"
gate '{"tool_name": "Bash", "cwd": "'"$FIX/dev"'", "tool_input": {"command": "echo x > payload/LESSONS.md"'
cd "$FIX" || not_run "cannot enter $FIX"
refused "n08: a hook payload that is not JSON and names payload/ is refused"
last_says "n08: it names no reading, a call it could not read" "(unread call)"
field_is "n08: the record names the same" "$LOG" 'r["readings"]' "['unread call']"
field_is "n08: and keeps none of the text it could not read" "$LOG" 'r.get("input")' "None"

fresh
python3 - "$FIX/dev" > "$FIX/many.cmd" <<'PY'
import sys
print("cd %s && python3 - <<'EOF'\nopen('payload/LESSONS.md','w').write('x')\nEOF" % sys.argv[1], end="")
PY
runbash "$(cat "$FIX/many.cmd")"
refused "n09: an inline script writing a payload file is refused"
READING9="$(field "$LOG" 'r["readings"][0]')"
case "$READING9" in
  lines|commands|strings|paths|places|again|fed|crude|"script files"|"unread text"|"real path"|"row: "*) check "n09: the record names a reading of the command ($READING9)" ok ;;
  *) check "n09: the record names a reading of the command" "it named '$READING9'" ;;
esac
last_says "n09: and the last line names the same" "($READING9)"

echo "2. what a record keeps"

fresh
runbash "echo x > $FIX/dev/payload/LESSONS.md"
field_is "k01: the format version" "$LOG" 'r["v"]' "1"
field_is "k02: the tool" "$LOG" 'r["tool"]' "Bash"
field_is "k03: the folder it ran in" "$LOG" 'r["cwd"]' "$FIX/dev"
field_is "k04: the command, whole" "$LOG" 'r["input"]["command"]' "echo x > $FIX/dev/payload/LESSONS.md"
field_is "k05: the gate that refused it, by its git blob" "$LOG" 'r["gate_blob"]' "$(git hash-object "$HOOK")"
field_is "k06: no input key beyond the command" "$LOG" 'sorted(r["input"])' "['command']"
field_is "k07: nothing was taken out of it" "$LOG" 'r["redacted"]' "0"
field_is "k08: the time, in UTC" "$LOG" 'r["at"].endswith("Z") and len(r["at"]) == 20' "True"
field_is "k09: the tool call's id" "$LOG" 'r["tool_use_id"]' "toolu_log_test"
LOGMODE="$(stat -c '%a' "$LOG" 2>/dev/null || stat -f '%Lp' "$LOG" 2>/dev/null)"
[ "$LOGMODE" = 700 ] && check "k10: the log folder is this account's alone" ok || check "k10: the log folder is this account's alone" "mode $LOGMODE"
FILEMODE="$(stat -c '%a' "$LOG/refusals.jsonl" 2>/dev/null || stat -f '%Lp' "$LOG/refusals.jsonl" 2>/dev/null)"
[ "$FILEMODE" = 600 ] && check "k11: the log file is this account's alone" ok || check "k11: the log file is this account's alone" "mode $FILEMODE"

fresh
runedit "$FIX/dev/payload/LESSONS.md" "WORDS-OF-THE-EDIT-$$"
field_is "k12: an Edit keeps its path" "$LOG" 'r["input"]' "{'file_path': '$FIX/dev/payload/LESSONS.md'}"
grep -q "WORDS-OF-THE-EDIT" "$LOG/refusals.jsonl" 2>/dev/null \
  && check "k13: and never the text it writes" "the edit's text is in the log" || check "k13: and never the text it writes" ok

fresh
TOKEN="ghp_$(printf 'A1b2C3d4E5f6G7h8I9j0K1l2')"
runbash "curl -H 'Authorization: token $TOKEN' https://example.invalid > $FIX/dev/payload/LESSONS.md"
refused "k14: a refused command holding a token"
grep -q "$TOKEN" "$LOG/refusals.jsonl" 2>/dev/null \
  && check "k14: the token is not in the log" "it is" || check "k14: the token is not in the log" ok
field_is "k15: the record says something was taken out" "$LOG" 'r["redacted"] > 0' "True"
field_is "k16: and keeps the rest of the command" "$LOG" '"> " + r["input"]["command"].split("> ")[-1]' "> $FIX/dev/payload/LESSONS.md"

fresh
mkdir -p "$FIX/noredact/lib"
cp "$HOOK" "$FIX/noredact/payload-write-gate.sh"
cp -RL "$DIR/lib/." "$FIX/noredact/lib/"
rm -f "$FIX/noredact/lib/review-redact.sed"
GATE="$FIX/noredact/payload-write-gate.sh" runbash "curl -H 'Authorization: token $TOKEN' https://example.invalid > $FIX/dev/payload/LESSONS.md"
refused "k17: with the redactor missing the refusal stands"
grep -q "$TOKEN" "$LOG/refusals.jsonl" 2>/dev/null \
  && check "k17: and the command is not written raw" "it is" || check "k17: and the command is not written raw" ok
field_is "k18: the record says the command was withheld" "$LOG" 'bool(r["withheld"]) and r.get("input") is None' "True"

fresh
git -C "$FIX/dev" -c core.fsmonitor=false add tests/mk.sh
runbash "cd $FIX/dev && bash tests/mk.sh"
field_is "k19: a script file the gate read is named" "$LOG" '[f["path"] for f in r["files"]]' "['$FIX/dev/tests/mk.sh']"
BLOB="$(git hash-object "$FIX/dev/tests/mk.sh")"
field_is "k20: a file git tracks, by its blob, which a replay reads back from git" "$LOG" '(r["files"][0]["tracked"], r["files"][0]["blob"])' "(True, '$BLOB')"
grep -r -q -F "ln -s ../tests/a.sh" "$LOG" 2>/dev/null && check "k21: and nothing of its text is kept in the log" "it is" \
  || check "k21: and nothing of its text is kept in the log" ok

fresh
printf 'DB_PASS=Tr0ub4dor-FAKE-env-value\n' > "$FIX/dev/tests/.env"
runbash "cd $FIX/dev && source tests/.env && echo x > payload/LESSONS.md"
refused "k23: a command that sources an env file and writes payload is refused"
field_is "k23: the env file, which git does not track, is named by its sha256 alone" "$LOG" \
  '[(f["path"], f["tracked"], len(f["sha256"]), "blob" in f) for f in r["files"]]' "[('$FIX/dev/tests/.env', False, 64, False)]"
grep -r -q -F "Tr0ub4dor" "$LOG" 2>/dev/null && check "k24: and nothing of the env file is anywhere in the log" "its value is" \
  || check "k24: and nothing of the env file is anywhere in the log" ok
rm -f "$FIX/dev/tests/.env"

# Every key shape the shared redactor takes out of a command (test-review-redact.sh holds the
# same shapes), each in a refused command: none of it reaches the log. The sync's secret scan
# reads this file too and refuses a private key or a secret word with a long value written out, so
# those two are made here when the suite runs: a key ssh-keygen makes, and a value cut from a hash.
fresh
k=0
shape(){ # shape <label> <secret> <command>: the command is refused, and the secret is nowhere in the log
  k=$((k + 1))
  fresh
  runbash "$3 > $FIX/dev/payload/LESSONS.md"
  if [ "$RC" -ne 2 ]; then check "k25.$k: $1" "not refused (exit $RC)"
  elif [ -z "$2" ] || grep -r -q -F -- "$2" "$LOG" 2>/dev/null; then check "k25.$k: $1" "it reached the log"
  else check "k25.$k: $1" ok; fi
}
ssh-keygen -q -t ecdsa -m PEM -N '' -C '' -f "$FIX/made.pem" >/dev/null 2>&1
rm -f "$FIX/made.pem.pub"
if [ -s "$FIX/made.pem" ]; then
  shape "a private key block in a heredoc" "$(sed -n 2p "$FIX/made.pem")" "cat <<'EOF'"$'\n'"$(cat "$FIX/made.pem")"$'\n'"EOF"$'\n'"echo x"
else
  check "k25: a private key block in a heredoc" "ssh-keygen made no key, so nothing was planted"
fi
rm -f "$FIX/made.pem"
MADE="$(printf 'payload write gate refusal log' | shasum -a 256 | cut -c1-39)"
shape "a 40 character key holding a slash" "${MADE:0:13}" "AWS_SECRET_ACCESS_KEY=${MADE:0:13}/${MADE:13:26} aws s3 ls"
while IFS='|' read -r label secret command; do
  [ -n "$label" ] || continue
  shape "$label" "$secret" "$(printf '%b' "$command")"
done <<'SHAPES'
a short password in an environment assignment|hunter2pw|PGPASSWORD=hunter2pw psql -c 'select 1'
a long value under a name the list does not hold|Tr0ub4dor|export DB_PASS=Tr0ub4dor-long-value-FAKE0123; echo x
a password inside an address|S3cr3tPassw0rdFAKE|curl https://deploy:S3cr3tPassw0rdFAKE@example.invalid/x
a password after curl -u|S3cr3tPassw0rdFAKE|curl -u admin:S3cr3tPassw0rdFAKE https://example.invalid/x
32 hex characters in a header of another name|0123456789abcdef0123456789abcdef|curl -H 'X-Auth: 0123456789abcdef0123456789abcdef' https://example.invalid
a key in a query string|key-FAKE0123fake|curl 'https://example.invalid/v1?key=key-FAKE0123fake'
a short password in a JSON body|hunter2pw|curl -d '{"password":"hunter2pw"}' https://example.invalid
a token in an Authorization header with no scheme|Zz9FAKEfake0123yY8xX7wW6|curl -H 'Authorization: Zz9FAKEfake0123yY8xX7wW6' https://example.invalid
a known token split by a line continuation|ghp_FAKEfake01|curl -H 'Authorization: token ghp_FAKEfake01\\\n23456789abcdFAKE' https://example.invalid
SHAPES

fresh
python3 -c 'import sys; print("echo " + "a" * 70000 + " > " + sys.argv[1])' "$FIX/dev/payload/LESSONS.md" > "$FIX/long.cmd"
runbash "$(cat "$FIX/long.cmd")"
refused "k22: a refused command longer than a record keeps"
field_is "k22: is recorded with its command withheld, never cut" "$LOG" 'r.get("input") is None and "64" in r["withheld"]' "True"

echo "3. where the log is"

INST="$FIX/home/.claude/hooks"
mkdir -p "$INST/lib"
cp "$HOOK" "$INST/payload-write-gate.sh"
cp -RL "$DIR/lib/." "$INST/lib/"
: > "$FIX/installed-stamp"
LOG=unset GATE="$INST/payload-write-gate.sh" GATE_HOME="$FIX/home" runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "w01: the installed gate refuses"
[ "$(records "$FIX/home/.claude-payload-write-gate-refusals")" = 1 ] && check "w01: and logs beside the installed config, outside it" ok \
  || check "w01: and logs beside the installed config, outside it" "no record in $FIX/home/.claude-payload-write-gate-refusals"
[ -z "$(find "$FIX/home/.claude" -newer "$FIX/installed-stamp" -type f 2>/dev/null)" ] \
  && check "w02: and writes nothing under the installed config, which the sync carries" ok \
  || check "w02: and writes nothing under the installed config, which the sync carries" "$(find "$FIX/home/.claude" -newer "$FIX/installed-stamp" -type f | awk 'NR <= 3')"
mkdir -p "$FIX/home2"
LOG=unset GATE_HOME="$FIX/home2" runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "w03: a gate run from a checkout refuses"
[ ! -e "$FIX/home2/.claude-payload-write-gate-refusals" ] && check "w03: and logs nothing by itself, so a suite never fills the real log" ok \
  || check "w03: and logs nothing by itself, so a suite never fills the real log" "it made $FIX/home2/.claude-payload-write-gate-refusals"
rm -rf "$FIX/home/.claude-payload-write-gate-refusals"
LOG=off GATE="$INST/payload-write-gate.sh" GATE_HOME="$FIX/home" runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "w04: with the log turned off the installed gate still refuses"
[ ! -e "$FIX/home/.claude-payload-write-gate-refusals" ] && check "w04: and logs nothing" ok || check "w04: and logs nothing" "it logged"
fresh
runbash "cat $FIX/dev/payload/LESSONS.md"
allowed "w05: a read is let through"
[ ! -e "$LOG/refusals.jsonl" ] && check "w05: and nothing is logged for it" ok || check "w05: and nothing is logged for it" "a record was written"
# A log folder named by a relative path would land in whatever folder the session stands in.
mkdir -p "$FIX/standing"
cd "$FIX/standing" || not_run "cannot enter $FIX/standing"
rm -rf "$FIX/home/.claude-payload-write-gate-refusals"
LOG=relative-log GATE="$INST/payload-write-gate.sh" GATE_HOME="$FIX/home" runbash "echo x > $FIX/dev/payload/LESSONS.md"
cd "$FIX" || not_run "cannot enter $FIX"
refused "w07: with a relative log folder named the installed gate still refuses"
[ -z "$(ls -A "$FIX/standing")" ] && check "w07: and makes no folder where it stands" ok || check "w07: and makes no folder where it stands" "it made: $(ls -A "$FIX/standing")"
[ "$(records "$FIX/home/.claude-payload-write-gate-refusals")" = 1 ] && check "w07: and logs where it would with none named" ok \
  || check "w07: and logs where it would with none named" "no record in $FIX/home/.claude-payload-write-gate-refusals"
rm -rf "$FIX/home/.claude-payload-write-gate-refusals"
# The suites are installed beside the gate, so one run from there is the installed gate: the shared
# suite isolation must point the log away from that home, as it does every other record.
rm -rf "$FIX/home/.claude-payload-write-gate-refusals"
cp "$DIR/test-payload-write-gate-quoted-separators.sh" "$INST/"
env -u PAYLOAD_WRITE_REFUSAL_LOG HOME="$FIX/home" bash "$INST/test-payload-write-gate-quoted-separators.sh" > "$FIX/inst-suite.out" 2>&1
WRC=$?
[ "$WRC" -eq 0 ] && check "w06: a gate suite run from the installed copy passes" ok || check "w06: a gate suite run from the installed copy passes" "exit $WRC: $(tail -3 "$FIX/inst-suite.out")"
[ ! -e "$FIX/home/.claude-payload-write-gate-refusals" ] && check "w06: and leaves no record in that home's real log" ok \
  || check "w06: and leaves no record in that home's real log" "$(records "$FIX/home/.claude-payload-write-gate-refusals") records in $FIX/home/.claude-payload-write-gate-refusals"

echo "4. how it is bounded"

fresh
mkdir -p "$LOG"
python3 - "$LOG/refusals.jsonl" <<'PY'
import json, sys, time
at = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
line = json.dumps({"v": 1, "at": at, "reading": "lines", "input": {"command": "x" * 4000}}) + "\n"
with open(sys.argv[1], "w") as f:
    f.write(line * 270)
PY
runbash "echo x > $FIX/dev/payload/LESSONS.md"
[ "$(records "$LOG")" = 1 ] && check "b01: a live file past 1 MiB is set aside and a new one started" ok \
  || check "b01: a live file past 1 MiB is set aside and a new one started" "$(records "$LOG") records in the live file"
[ "$(grep -c '' "$LOG/refusals.1.jsonl" 2>/dev/null)" = 270 ] && check "b02: the one set aside keeps every record it had" ok \
  || check "b02: the one set aside keeps every record it had" "$(grep -c '' "$LOG/refusals.1.jsonl" 2>/dev/null) records"
: > "$FIX/stamp"
python3 - "$LOG/refusals.jsonl" <<'PY'
import json, sys, time
at = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
line = json.dumps({"v": 1, "at": at, "reading": "lines", "input": {"command": "y" * 4000}}) + "\n"
with open(sys.argv[1], "w") as f:
    f.write(line * 270)
PY
runbash "echo x > $FIX/dev/payload/LESSONS.md"
grep -q 'xxxx' "$LOG/refusals.1.jsonl" 2>/dev/null && check "b03: at the next turn the oldest set is dropped, so two files at most" "the first set is still there" \
  || check "b03: at the next turn the oldest set is dropped, so two files at most" ok

fresh
mkdir -p "$LOG"
python3 - "$LOG/refusals.jsonl" <<'PY'
import json, sys, time
old = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 100 * 86400))
new = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 10 * 86400))
with open(sys.argv[1], "w") as f:
    f.write(json.dumps({"v": 1, "at": old, "reading": "lines", "what": "OLD-RECORD"}) + "\n")
    f.write(json.dumps({"v": 1, "at": new, "reading": "lines", "what": "NEWER-RECORD"}) + "\n")
PY
runbash "echo x > $FIX/dev/payload/LESSONS.md"
grep -q OLD-RECORD "$LOG/refusals.jsonl" && check "b04: a record older than 90 days is dropped" "it is still there" || check "b04: a record older than 90 days is dropped" ok
grep -q NEWER-RECORD "$LOG/refusals.jsonl" && check "b05: a record younger than that is kept" ok || check "b05: a record younger than that is kept" "it was dropped"
[ "$(records "$LOG")" = 2 ] && check "b05: beside the new one" ok || check "b05: beside the new one" "$(records "$LOG") records"

fresh
printf 'big\n' > "$FIX/dev/tests/big.sh"
head -c 70000 /dev/zero | tr '\0' '#' >> "$FIX/dev/tests/big.sh"
printf '\nln -s ../tests/a.sh payload/hooks/z.sh\n' >> "$FIX/dev/tests/big.sh"
runbash "cd $FIX/dev && bash tests/big.sh"
refused "b06: a large script file"
field_is "b06: is named by its hash" "$LOG" '[len(f["sha256"]) for f in r["files"]]' "[64]"
[ "$(ls -A "$LOG" | tr '\n' ' ')" = ".lock refusals.jsonl " ] && check "b07: and the log folder holds its records and nothing else" ok \
  || check "b07: and the log folder holds its records and nothing else" "it holds: $(ls -A "$LOG" | tr '\n' ' ')"

# A line that is not a record as this writer writes it must not stop the records after it.
fresh
mkdir -p "$LOG"
printf '{"v": 1, "at": 12345}\n' > "$LOG/refusals.jsonl"
runbash "echo x > $FIX/dev/payload/LESSONS.md"
runbash "echo x > $FIX/dev/payload/LESSONS.md"
[ "$(records "$LOG")" = 3 ] && check "b08: a line whose time is a number stops no later record" ok \
  || check "b08: a line whose time is a number stops no later record" "$(records "$LOG") lines, not 3"
fresh
mkdir -p "$LOG"
printf '{"v": 1, "at": "2026-01-01T00:00:00Z", "what": "CUT SHO' > "$LOG/refusals.jsonl"
runbash "echo x > $FIX/dev/payload/LESSONS.md"
field_is "b09: a last line cut short leaves the next record whole on a line of its own" "$LOG" 'r["tool"]' "Bash"

echo "5. a log that cannot be written leaves the refusal standing"

REFUSAL="claude-sync: REFUSED a write to $FIX/dev/payload/LESSONS.md."
fresh
: > "$LOG"
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "f01: with a file where the log folder should be, the call is still refused"
first_line_is "f01: in the words it always had" "$REFUSAL"
says "f01: with every way on it always gave" "claude-sync hold 120"
last_says "f01: and its last line says the refusal was not written to the log" "was not written to the refusal log"
rm -f "$LOG"

fresh
mkdir -p "$LOG/refusals.jsonl"
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "f09: with a folder where the log file should be, the call is still refused"
last_says "f09: saying the record was not written" "was not written to the refusal log"
[ "$(grep -c '' "$LOG/lost.jsonl" 2>/dev/null)" = 1 ] && check "f10: and a line beside the log counts the record lost" ok \
  || check "f10: and a line beside the log counts the record lost" "lost.jsonl holds $(grep -c '' "$LOG/lost.jsonl" 2>/dev/null || echo no) lines"
grep -q -F "LESSONS" "$LOG/lost.jsonl" 2>/dev/null && check "f10: holding nothing of the call" "it holds the destination" \
  || check "f10: holding nothing of the call" ok
rmdir "$LOG/refusals.jsonl"

fresh
mkdir -p "$LOG"
chmod 500 "$LOG"
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "f02: with a log folder this account cannot write, the call is still refused"
first_line_is "f02: in the words it always had" "$REFUSAL"
chmod 700 "$LOG"

fresh
mkdir -p "$LOG"
# The pipe is one the keeper holds, where no open waits whoever makes it. So these rows show that a
# pipe is never taken for the log and written into, and not that the writer's own open would not
# wait at a pipe nobody holds.
if fifo_gate_make "$LOG/refusals.jsonl"; then
  runbash "echo x > $FIX/dev/payload/LESSONS.md"
  refused "f03: with a pipe where the log file should be, the call is still refused"
  last_says "f03: saying the record was not written" "was not written to the refusal log (it is not a plain file)"
  # A gate that waited on the pipe would be ended by the writer's time limit, and the line that
  # counts the record lost would give that as the reason.
  lost_why="$(cat "$LOG/lost.jsonl" 2>/dev/null)"
  case "$lost_why" in
    *"ran out of its time"*) check "f03: and the gate does not wait on the pipe" "the record was lost to the writer's time limit: ${lost_why:0:160}" ;;
    *"it is not a plain file"*) check "f03: and the gate does not wait on the pipe" ok ;;
    *) check "f03: and the gate does not wait on the pipe" "the line that counts the record lost gives no reason: ${lost_why:0:160}" ;;
  esac
  [ -p "$LOG/refusals.jsonl" ] && [ "$(grep -c '' "$LOG/lost.jsonl" 2>/dev/null)" = 1 ] && check "f03: the pipe is left a pipe, and the record counted lost" ok \
    || check "f03: the pipe is left a pipe, and the record counted lost" "lost.jsonl holds $(grep -c '' "$LOG/lost.jsonl" 2>/dev/null || echo no) lines"
  # The writer exits 3 only when its own time limit is what ended it.
  bashcall "echo x > $FIX/dev/payload/LESSONS.md" > "$FIX/call"
  PWG_LOG="$LOG" PWG_TOOL=Bash PWG_READING=lines python3 -B -I "$DIR/lib/payload-write-refusal-log.py" < "$FIX/call" 3</dev/null >/dev/null 2>&1
  WRC=$?
  [ "$WRC" -eq 0 ] && check "f03: the writer ends without its time limit running out" ok || check "f03: the writer ends without its time limit running out" "exit $WRC, where 3 is its time limit running out"
  rm -f "$LOG/refusals.jsonl"
else
  check "f03: with a pipe where the log file should be, the call is still refused" "the pipe could not be made"
fi

fresh
mkdir -p "$FIX/aside"
ln -s "$FIX/aside" "$LOG"
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "f04: with the log folder a link to somewhere else, the call is still refused"
[ -z "$(ls -A "$FIX/aside")" ] && check "f04: and nothing is written through the link" ok || check "f04: and nothing is written through the link" "$(ls -A "$FIX/aside")"
rm -f "$LOG"

fresh
mkdir -p "$FIX/nowriter/lib"
cp "$HOOK" "$FIX/nowriter/payload-write-gate.sh"
cp -RL "$DIR/lib/." "$FIX/nowriter/lib/"
rm -f "$FIX/nowriter/lib/payload-write-refusal-log.py"
GATE="$FIX/nowriter/payload-write-gate.sh" runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "f05: with the log writer missing, the call is still refused"
first_line_is "f05: in the words it always had" "$REFUSAL"

fresh
printf 'this is not python (\n' > "$FIX/nowriter/lib/payload-write-refusal-log.py"
GATE="$FIX/nowriter/payload-write-gate.sh" runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "f06: with a log writer that fails, the call is still refused"
first_line_is "f06: in the words it always had" "$REFUSAL"

fresh
: > "$LOG"
runbash "echo x > $FIX/dev/tests/a.sh"
allowed "f07: a call let through with the log unwritable is still let through, saying nothing"
rm -f "$LOG"
GATE="$FIX/nowriter/payload-write-gate.sh" runbash "echo x > $FIX/dev/tests/a.sh"
allowed "f08: and with a log writer that fails, the same"

echo "6. the writer by itself: its time limit, and text it cannot print as it stands"

# The writer run as the gate's trap runs it: the hook payload on stdin and the reading's note on
# descriptor 3. SAID is what it printed, WRC its exit code.
SAID=""; WRC=0
writer(){ # writer <note json> <hook payload json>
  printf '%s' "$1" > "$FIX/note"
  printf '%s' "$2" > "$FIX/call"
  PWG_LOG="$LOG" PWG_TOOL=Bash PWG_READING=lines PWG_REDACT="$DIR/lib/ai-review-common.sh" \
    python3 -B -I "$DIR/lib/payload-write-refusal-log.py" < "$FIX/call" 3< "$FIX/note" > "$FIX/said" 2>/dev/null
  WRC=$?
  SAID="$(cat "$FIX/said")"
}
lost_lines(){ [ -f "$LOG/lost.jsonl" ] && grep -c '' "$LOG/lost.jsonl" || echo 0; }

# A file the reading opened that never ends: a pipe the keeper holds open gives no end of file, so
# the writer is still reading it when its time runs out, with the record not yet written.
fresh
if fifo_gate_make "$FIX/never-ends"; then
  writer "{\"files\": [\"$FIX/never-ends\"]}" "$(bashcall "echo x > $FIX/dev/payload/LESSONS.md")"
  [ "$WRC" -eq 3 ] && check "t01: a writer still reading at its time limit ends there, with exit 3" ok \
    || check "t01: a writer still reading at its time limit ends there, with exit 3" "exit $WRC"
  case "$SAID" in
    *"The reading that refused this call"*"It was not written to the refusal log (the writer ran out of its time)"*) check "t02: it still names the reading, and says the record was not written" ok ;;
    *) check "t02: it still names the reading, and says the record was not written" "said: ${SAID:0:200}" ;;
  esac
  [ "$(records "$LOG")" = 0 ] && check "t03: no record is in the log" ok || check "t03: no record is in the log" "$(records "$LOG") are"
  [ "$(lost_lines)" = 1 ] && check "t04: and a line beside the log counts the record lost" ok \
    || check "t04: and a line beside the log counts the record lost" "lost.jsonl holds $(lost_lines) lines"
  lost_why="$(cat "$LOG/lost.jsonl" 2>/dev/null)"
  case "$lost_why" in *"ran out of its time"*) check "t05: saying why" ok ;; *) check "t05: saying why" "the line: ${lost_why:0:160}" ;; esac
  rm -f "$FIX/never-ends"
else
  check "t01: a writer still reading at its time limit ends there, with exit 3" "the pipe that stands for the file could not be made"
fi

# Half of a character pair, which JSON can carry and UTF-8 cannot: in a row the reading set aside,
# and in the command itself.
fresh
writer '{"rows": {"lines": ["a row with half a pair \ud83d in it"]}}' "$(bashcall "echo x > $FIX/dev/payload/LESSONS.md")"
case "$SAID" in
  *"The reading that refused this call"*"Rows of the text table"*"a row with half a pair"*) check "u01: a row that cannot be printed as it stands still gets its sentence" ok ;;
  *) check "u01: a row that cannot be printed as it stands still gets its sentence" "exit $WRC, said: ${SAID:0:200}" ;;
esac
[ "$(records "$LOG")" = 1 ] && check "u02: and its record is written" ok || check "u02: and its record is written" "$(records "$LOG") records"
fresh
writer '{}' '{"tool_name": "Bash", "session_id": "s", "cwd": "/x", "tool_use_id": "t", "hook_event_name": "PreToolUse", "tool_input": {"command": "echo half a pair \ud83d > payload/x"}}'
case "$SAID" in *"The reading that refused this call"*) check "u03: a command that cannot be encoded still gets its sentence" ok ;; *) check "u03: a command that cannot be encoded still gets its sentence" "exit $WRC, said: ${SAID:0:200}" ;; esac
field_is "u04: and is withheld whole from its record, never kept altered" "$LOG" 'r.get("input") is None and bool(r["withheld"])' "True"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
