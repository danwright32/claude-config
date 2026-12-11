#!/usr/bin/env bash
# Tests for the payload write gate judging a command whole when a quoted word of it holds a
# command separator (claude-config#4417).
#
# The gate cuts a command into segments at every separator, quoted or not, and judges each
# segment by its first word and the words after it. So sed -i 's|a|b|g' payload/x was read as a
# sed with no file and three segments that run nothing, and the write was let through. The shared
# reader (lib/shell-words.py) already reads such a command as one command. These cases hold the
# gate to judging that one command too, in the folder the shell runs it in, and to refusing
# nothing less than it did: every segment of the cut is still judged as it was.
#
# Every file here is a stand in under a temporary folder. The watcher is a real process with a
# real command line, for the reason test-payload-write-gate.sh gives (L52).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/payload-write-gate.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-quoted-separators: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-quoted.XXXXXXXX")" && pwd -P)"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones, as in the sibling suites: the development checkout and the one the daemon runs from.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/src/payload/hooks" "$FIX/elsewhere" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
: > "$FIX/dev/payload/hooks/x.sh"
: > "$FIX/elsewhere/a.txt"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
# It sleeps longer than lib/suite-deadline.sh lets this suite run, and the last check of the suite
# says so if it ever goes before the end (claude-config#3775).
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

RC=0; OUT=""
unset CLAUDE_CODE_SESSION_ID
runbash(){ # runbash <command> <cwd>
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": "", "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "$2" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "$HOOK" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2'" ;; esac; }

# The fixture is only a fixture if the same edit with no separator in its quotes is refused and
# the same edit of a file outside any checkout is not.
runbash "sed -i 's/a/b/g' payload/LESSONS.md" "$FIX/dev"
refused "control: the in place sed with no separator in its quoted word is refused"
runbash "sed -i 's|a|b|g' $FIX/elsewhere/a.txt" "$FIX/elsewhere"
allowed "control: the in place sed with a bar in its quoted word, on a file outside any checkout, is let through"

echo "a separator inside a quoted word of a command that writes"

runbash "sed -i 's|a|b|g' payload/LESSONS.md" "$FIX/dev"
refused "#4417 an in place sed whose single quoted pattern holds a bar is refused"
says "#4417 and the refusal names the file it writes" "$FIX/dev/payload/LESSONS.md"
runbash "sed -i '' 's|a|b|g' $FIX/dev/payload/LESSONS.md" "$FIX/elsewhere"
refused "#4417 the same by the file's full path, from outside the checkout"
runbash "sed -i \"s|a|b|g\" payload/LESSONS.md" "$FIX/dev"
refused "#4417 the same with the pattern in double quotes"
runbash "sed -i 's;a;b;g' payload/LESSONS.md" "$FIX/dev"
refused "#4417 an in place sed whose quoted pattern holds a semicolon is refused"
runbash "sed -i s\\|a\\|b\\|g payload/LESSONS.md" "$FIX/dev"
refused "#4417 an in place sed whose pattern holds a bar behind a backslash is refused"
runbash "perl -pi -e 's/a&&b||c/d/' payload/LESSONS.md" "$FIX/dev"
refused "#4417 an in place perl whose quoted program holds && and || is refused"
runbash "sed -i 's/a/b/
s/c/d/' payload/LESSONS.md" "$FIX/dev"
refused "#4417 an in place sed whose quoted program holds a line break is refused"
runbash "cp '$FIX/elsewhere/a;b.txt' payload/hooks/new.sh" "$FIX/dev"
refused "#4417 a copy from a quoted name holding a semicolon into a payload file is refused"
runbash "rm -f 'x|y' payload/LESSONS.md" "$FIX/dev"
refused "#4417 a remove of a payload file named after a quoted word holding a bar is refused"
runbash "printf x | tee 'a;b' payload/LESSONS.md" "$FIX/dev"
refused "#4417 a tee, in a pipeline, into a payload file named after a quoted word holding a semicolon is refused"
runbash "sed -i 's|a|b|g' 'payload/LESSONS.md'" "$FIX/dev"
refused "#4417 the sed with the file name in quotes too is refused"
runbash "env X=1 sed -i 's|a|b|g' payload/LESSONS.md" "$FIX/dev"
refused "#4417 the sed run through env is refused"
runbash "if true; then sed -i 's|a|b|g' payload/LESSONS.md; fi" "$FIX/dev"
refused "#4417 the sed inside an if is refused"

echo "a separator the shell reads as part of a word some other way"

# The cut splits these the same way, and the shared reader reads each as one command.
runbash "cp \"\$(ls | head -1)\" payload/hooks/new.sh" "$FIX/dev"
refused "#4417 a copy into a payload file whose first word is a substitution holding a bar is refused"
runbash "sed -i 's/a/b/g' \\
  payload/LESSONS.md" "$FIX/dev"
refused "#4417 an in place sed continued onto a second line with a backslash is refused"

echo "judged in the folder the shell runs it in"

runbash "echo hi; sed -i 's|a|b|g' payload/LESSONS.md" "$FIX/dev"
refused "#4417 the sed after another command on the line is refused"
runbash "cd $FIX/dev && sed -i 's|a|b|g' payload/LESSONS.md" "$FIX/elsewhere"
refused "#4417 the sed after a cd into the checkout from outside it is refused"
says "#4417 and the refusal names the file where the shell finds it" "$FIX/dev/payload/LESSONS.md"
runbash "(cd $FIX/elsewhere); sed -i 's|a|b|g' payload/LESSONS.md" "$FIX/dev"
refused "#4417 the sed after a cd in brackets, which moves nothing for it, is refused where the session is"
runbash "pushd $FIX/elsewhere; popd; sed -i 's|a|b|g' payload/LESSONS.md" "$FIX/dev"
refused "#4417 the sed after a pushd and a popd is refused where the session is"
runbash "cd $FIX/elsewhere && sed -i 's|a|b|g' a.txt" "$FIX/dev"
allowed "#4417 the sed after a cd out of the checkout, on a file there, is let through"
runbash "sed -i 's;cd $FIX/elsewhere;x;' payload/LESSONS.md" "$FIX/dev"
refused "#4417 a cd that is only text inside the quoted pattern moves nothing: the sed is refused where it runs"

echo "a command a shell is handed"

runbash "bash -c \"sed -i 's|a|b|g' payload/LESSONS.md\"" "$FIX/dev"
refused "#4417 the sed in a string handed to bash -c is refused"
runbash "bash <<'EOF'
sed -i 's|a|b|g' payload/LESSONS.md
EOF" "$FIX/dev"
refused "#4417 the sed in a heredoc bash reads its commands from is refused"
# An operator split by a backslash and a line break is one the shared reader reads with a doubt,
# so the reading of where each command runs gives up, and the string is read by the other one.
runbash "bash -c \"sed -i 's|a|b|g' payload/LESSONS.md\"
echo \$\\
(echo hi)" "$FIX/dev"
refused "#4417 the sed in a string handed to bash -c, in a command the reader reads with a doubt, is refused"
runbash "sed -i 's|a|b|g' payload/LESSONS.md
echo \$\\
(echo hi)" "$FIX/dev"
refused "#4417 the sed typed on a line of such a command is refused"

echo "what is let through, and what is refused, as it was"

runbash "grep -E 'a|b' payload/LESSONS.md" "$FIX/dev"
allowed "#4417 a search of a payload file for a quoted pattern holding a bar is let through"
runbash "sed -n 's|a|b|gp' payload/LESSONS.md" "$FIX/dev"
allowed "#4417 a sed that prints and edits nothing is let through"
runbash "git log --format='%h|%s;' -- payload/LESSONS.md" "$FIX/dev"
allowed "#4417 a git log of a payload file with a quoted format holding a bar and a semicolon is let through"
runbash "echo 'a; b | c' && cat payload/LESSONS.md" "$FIX/dev"
allowed "#4417 an echo of quoted separators beside a read of a payload file is let through"
runbash "awk -F'|' '{print \$1; print \$2}' payload/LESSONS.md | sort" "$FIX/dev"
allowed "#4417 an awk that reads a payload file with a quoted bar and semicolon is let through"
runbash "echo 'x; rm payload/LESSONS.md'" "$FIX/dev"
allowed "#4417 an echo of single quoted words that read as a remove of a payload file is let through, as it was"
# The cut at every separator is still made and every piece of it still judged, so a command
# refused for one of its pieces before this reading was added is refused now.
runbash "grep 'x; rm payload/LESSONS.md' notes.txt" "$FIX/dev"
refused "#4417 a search for quoted words that read as a remove of a payload file is refused, as it was"
runbash "cd payload && sed -i 's|a|b|g' LESSONS.md" "$FIX/dev"
refused "#4417 the sed after a cd into the payload folder is refused, as it was"
# The whole command is judged by its words at each blank, as every piece is, so a quoted word
# holding a separator and then a payload path reads as a payload path to a command that writes.
# The file it names is not under payload: this refusal is the known cost of judging the whole.
runbash "rm -f /tmp/x 'note; payload/x'" "$FIX/dev"
refused "#4417 a remove of a file whose quoted name holds a semicolon and then a payload path is refused, which it was not"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
