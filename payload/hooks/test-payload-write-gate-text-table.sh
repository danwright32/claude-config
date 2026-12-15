#!/usr/bin/env bash
# Tests for the payload write gate's one table of the text a command only writes (claude-config#5081).
#
# Several readings of a Bash call (the gate's READINGS) refused text that an inline Python script only holds in a string:
# the reading of a quoted payload path in a script that writes, the reading of every heredoc line
# as shell, and the reading of a command string handed to a shell. The gate now decides once, in
# one table every reading consults, which parts of a command are text.
#
# What this suite holds:
#   1. each case the new row lets through, beside a twin that stays refused;
#   2. each case recorded as one that keeps refusing, still refused;
#   3. each term of the new row: where it does not hold, the reading is the one the gate had;
#   4. the table itself, asked of the gate as it runs: with a row taken out, the text of that row
#      is read again by every reading, and a table that is wrong refuses;
#   5. where a script writes must be written out, and the ways round the row a review found;
#   6. the reading still starts where one argument of a program is held to the length Linux gives it.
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

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-text-table: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

# A failed mktemp must stop the suite: an empty FIX would make the EXIT trap remove the folder it ran in.
FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-text.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
FIX="$(cd "$FIX_MADE" && pwd -P)" || not_run "cannot enter $FIX_MADE"
[ -n "$FIX" ] && [ -d "$FIX" ] || not_run "the work folder $FIX_MADE resolved to nothing"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones, as in the sibling suites: the development checkout and the one the daemon runs from.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/dev/tests" "$FIX/src/payload/hooks" "$FIX/elsewhere" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
: > "$FIX/dev/payload/hooks/x.sh"
: > "$FIX/dev/tests/a.sh"
: > "$FIX/elsewhere/a.txt"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
# It sleeps longer than this suite is allowed to run, and the last check says so if it ever goes.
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
SID="11111111-aaaa-4bbb-8ccc-000000000001"
runbash(){ # runbash <command> [cwd, the development checkout when left out]
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "${2:-$FIX/dev}" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "${GATE:-$HOOK}" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2', said: ${OUT:0:160}"; esac; }

# The text of a Python script, read from a heredoc of this suite, so its quotes need no escaping.
body(){ BODY="$(cat)"; }
# The call a session makes: a cd to the checkout, then the script handed to python3 as a heredoc
# whose end marker is quoted. $2 is what follows the closing line, when anything does.
inline(){
  printf 'cd %s && python3 - <<\x27EOF\x27\n%s\nEOF' "$FIX/dev" "$1"
  [ -z "${2:-}" ] || printf '\n%s' "$2"
}

# The fixture is only a fixture if a plain write is refused and a plain write elsewhere is not.
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "control a01: a redirect to the checkout's payload is refused"
runbash "echo x > $FIX/dev/tests/a.sh"
allowed "control a02: a redirect outside payload is let through"

echo "1. what the new row lets through, each beside a twin that stays refused"

body <<'PY'
p='tests/a.sh'
s=open(p).read()
new="""  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"
"""
open(p,'w').write(s+new)
PY
A10="$BODY"
runbash "$(inline "$A10")"
allowed "a10: a path with a shell value inside a longer string of a script that writes elsewhere"
body <<'PY'
p="$RA/payload/x"
open(p,'w').write('x')
PY
runbash "$(inline "$BODY")"
refused "twin b13: a string that is, whole, a payload path with a shell value stays refused"
says "twin b13: by that path" '$RA/payload/x'
runbash "$(inline "$A10"$'\n''q="$RA/payload/y"')"
refused "twin: the same script, with one more string that is, whole, a payload path"
says "twin: by that path and no other" '$RA/payload/y,'

body <<'PY'
p='tests/a.sh'
s=open(p).read()
new="""  git -C "$RA" add "payload/skills/$1/SKILL.md"
"""
open(p,'w').write(s+new)
PY
runbash "$(inline "$BODY")"
allowed "a11: a git add line inside a longer string"
body <<'PY'
import os
os.system('cp tests/a.sh "$RA/payload/x"')
PY
runbash "python3 - <<'EOF'"$'\n'"$BODY"$'\n'"EOF"
refused "twin a41: the same kind of line handed to os.system stays refused"
says "twin a41: by the path the copy writes" '$RA/payload/x'

body <<'PY'
p='tests/a.sh'
s=open(p).read()
new='  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"\n'
open(p,'w').write(s+new)
PY
A13="$BODY"
runbash "$(inline "$A13")"
allowed "a13: the path inside a longer string written in single quotes"
runbash "cd $FIX/dev && python3 - <<EOF"$'\n'"$A13"$'\n'"EOF"
refused "twin: the same script in a heredoc the shell expands (its end marker unquoted)"
body <<'PY'
p="$RA/payload/x"
open(p,'w').write('x')
PY
runbash "cd $FIX/dev && python3 - <<EOF"$'\n'"$BODY"$'\n'"EOF"
refused "twin b03: a script the shell expands first stays refused"

runbash "cd $FIX/dev && python3 -c 'p=\"tests/a.sh\"; s=open(p).read(); open(p,\"w\").write(s+\"mkskill \\\"\$RA/payload/skills/\$1/SKILL.md\\\"\\n\")'"
allowed "a14: the same inside a script given to -c in single quotes"
runbash "cd $FIX/dev && python3 -c \"open('\$RA/payload/x','w').write('x')\""
refused "twin b04: a script given to -c in double quotes, which the shell expands, stays refused"
runbash "cd $FIX/dev && python3 -c 'p=\"\$RA/payload/x\"; open(p,\"w\").write(\"x\")'"
refused "twin: a whole payload path in a script given to -c in single quotes stays refused"

body <<'PY'
new = """TC="$WORK/clash"
mkdir -p "$TC/payload/skills/a17"
"""
print(len(new))
PY
B01="$BODY"
runbash "$(inline "$B01")"
allowed "b01: a mkdir line inside a longer string is not read as a mkdir the shell runs"
runbash "bash <<'EOF'"$'\n''TC="$WORK/clash"'$'\n''mkdir -p "$TC/payload/skills/a17"'$'\n'"EOF"
refused "twin: the same two lines as the body of a heredoc a shell runs"
runbash "bash <<'EOF'"$'\n'"RA=$FIX/dev"$'\n''echo x > "$RA/payload/LESSONS.md"'$'\n'"EOF"
refused "twin a40: a bash heredoc that writes stays refused"

body <<'PY'
new = """echo x > "$TC/payload/skills/a17/SKILL.md"
"""
print(len(new))
PY
runbash "$(inline "$BODY")"
allowed "b02: a redirect line inside a longer string is not read as a redirect the shell makes"
body <<'PY'
open('tests/x.sh','w').write('echo x > "$RA/payload/y"\n')
PY
B18="$BODY"
runbash "$(inline "$B18" "bash tests/x.sh")"
refused "twin b18: a script that writes such a line to a file the same call then runs"
runbash "$(inline "$B18")"
allowed "and b18's script alone, with nothing run after it, is let through"

body <<'PY'
new = """exec "$REALGIT" "\\$@"
"""
note = "see payload/skills for the fixture"
print(len(new), note)
PY
runbash "$(inline "$BODY")"
allowed "c01: an exec line inside a longer string is not read as a hand off to a shell"
body <<'PY'
import os
cmd = 'cp tests/a.sh "$RA/payload/x"'
os.system(cmd)
PY
runbash "$(inline "$BODY")"
refused "twin b14: a script that runs a value and names a payload path stays refused"

body <<'PY'
p = 'tests/a.sh'
s = open(p).read()
new = """exec "$REALGIT" "\\$@"
"""
note = "see payload/skills for the fixture"
open(p, 'w').write(s + new)
PY
runbash "$(inline "$BODY")"
allowed "c02: the same in a script that writes elsewhere"
body <<'PY'
import subprocess
subprocess.run(["cp", "tests/a.sh", "$RA/payload/x"])
PY
runbash "$(inline "$BODY")"
refused "twin b15: a list of words handed to a command stays refused"

body <<'PY'
p='tests/a.sh'
s=open(p).read()
open(p,'w').write(s + 'PUSH = "payload/hooks/test-merge-push-route.sh"\n')
PY
runbash "$(inline "$BODY")"
allowed "b19: a relative payload path with no shell value, inside a longer string, in the checkout itself"
body <<'PY'
open('payload/LESSONS.md','w').write('x')
PY
runbash "$(inline "$BODY")"
refused "twin a42: a string that is, whole, a payload path in the checkout stays refused"
says "twin a42: by the file it opens" "$FIX/dev/payload/LESSONS.md"

body <<'PY'
import os
note = 'see "$RA/payload/x" in the suite'
open(os.path.join(os.environ['RA'], 'payload', 'x'), 'w').write(note)
PY
runbash "$(inline "$BODY")"
refused "b21: a script that builds the path it opens as it runs keeps the old reading, so text that names payload still refuses it"
body <<'PY'
import os
p = os.path.expandvars("$RA/payload/x")
open(p, 'w').write('x')
PY
runbash "$(inline "$BODY")"
refused "twin b20: a whole payload path handed to expandvars stays refused"

echo "2. what keeps refusing"

runbash "D=$FIX/dev; echo x > \"\$D/payload/LESSONS.md\""
refused "a03: a redirect to a payload path under a variable"
runbash 'cp tests/a.sh "$RA/payload/skills/x/SKILL.md"'
refused "a04: a copy to a payload path under a variable"
runbash "cat > $FIX/dev/tests/a.sh <<'EOF'"$'\n''mkdir -p "$FIX/dev/payload/hooks"'$'\n'"EOF"$'\n'"bash $FIX/dev/tests/a.sh"
refused "a22: a script written by cat and then run in the same call"
runbash "cd $FIX/dev && node -e 'require(\"fs\").writeFileSync(\"tests/a.sh\", \"mk \\\"\$RA/payload/x\\\"\\n\")'"
refused "b05: a node script is read as it was, the new row is for Python alone"
TEXTLINE='| `bash <head>/payload/hooks/lib/push-scope.sh` (3,166 lines) |'
runbash "/bin/cat >> $FIX/dev/tests/a.sh <<'EOF'"$'\n'"$TEXTLINE"$'\n'"EOF"
refused "b06: a body copied by cat named by its full path"
runbash "N=\"$FIX/dev/tests\"; /bin/cat >> \"\$N/a.sh\" <<'EOF'"$'\n'"$TEXTLINE"$'\n'"EOF"$'\n''tail -3 "$N/a.sh" | cut -c1-80'
refused "b07: the same, the file then read by tail"
runbash "N=\"$FIX/dev/tests\"; cat >> \"\$N/a.sh\" <<'EOF'"$'\n'"$TEXTLINE"$'\n'"EOF"$'\n''tail -3 "$N/a.sh" | cut -c1-80'
refused "b07b: a body copied by cat, the file then read by tail"
runbash "cat >> $FIX/dev/tests/a.sh <<'EOF'"$'\n''   push-scope.sh > <scratch>/3772-round-8/x5/payload/hooks/lib/push-scope.sh` (a control)'$'\n'"EOF"$'\n'"bash $FIX/dev/tests/a.sh note . \"words\" \"who\""
refused "b08: a body copied by cat, the file then run by bash"
runbash "S=$FIX/elsewhere; sed -n '1,29p' \$S/m.sh | sed 's#a#b#' > \$S/m2.sh; cat >> \$S/m2.sh <<'EOF'"$'\n''cp "$ROOT/payload/hooks/t.sh" "$SUITE"'$'\n'"EOF"$'\n''bash -n $S/m2.sh && grep -c "" $S/m2.sh'
refused "b09: a body copied by cat after a pipeline, the file then checked by bash -n"
runbash "cat >> $FIX/elsewhere/m2.sh <<'EOF'"$'\n''cp "$ROOT/payload/hooks/t.sh" "$SUITE"'$'\n'"EOF"$'\n'"bash -n $FIX/elsewhere/m2.sh"
refused "b09b: the same with the file named plainly"
runbash "cat > $FIX/elsewhere/t3.py <<'PY'"$'\n'"$B01"$'\n'"PY"$'\n'"python3 $FIX/elsewhere/t3.py"
refused "b10: a Python file written by cat and then run by python3"
runbash "sed -i '' 's#^src=\"\$W/payload/hooks/t.sh\"#src=\"\$S8/trees/hd/payload/hooks/t.sh\"#' $FIX/dev/tests/a.sh"
refused "a30: a sed -i expression that names a payload path"
runbash "S=$FIX/elsewhere; cp \"\$W/payload/hooks/t.sh\" \"\$S/a/t.sh\""
refused "a32: a copy whose source is a payload path under a variable"
runbash "cp \"\$W/payload/hooks/t.sh\" $FIX/elsewhere/t.sh"
refused "a33: the same with the destination named plainly"
runbash "cp $FIX/dev/payload/hooks/x.sh $FIX/elsewhere/x.sh"
refused "b11: a copy whose source is a payload file of the checkout"
runbash "W=$FIX/dev; cd \$W/payload/hooks; grep -n '\\.claude/state\\|>> \\|HOME' a.sh | cut -c1-220"
refused "b16: a search pattern holding a redirect sign, after a cd to a variable"
runbash "cd $FIX/dev && gh pr comment 1 --repo o/r --body \"Lessons review at 4c6c758"$'\n\n'"> payload/hooks/free-space-nudge.sh:65: a finding\""
refused "b17: a quoted finding in a comment body"

echo "3. each term of the new row: where it does not hold, the reading the gate had stands"

# Whether a call that goes on to only read the edited file counts as running nothing is a question
# left open (claude-config#5081): until it is answered, anything after the script keeps the old reading.
for after in "grep -n mkskill tests/a.sh" "sed -n 1,5p tests/a.sh" "cut -c1-80 tests/a.sh" "cat tests/a.sh" \
    "head -5 tests/a.sh" "awk 'NR<3' tests/a.sh" "git diff --stat" "bash -n tests/a.sh" "chmod +x tests/a.sh"; do
  runbash "$(inline "$A10" "$after")"
  refused "a command after the script keeps the old reading: $after"
done
runbash "cd $FIX/dev && python3 - <<'EOF' | sh"$'\n'"$A10"$'\n'"EOF"
refused "the script's output piped to a shell"
runbash "cd $FIX/dev && python3 - <<'EOF' &"$'\n'"$A10"$'\n'"EOF"
refused "the script sent to the background"
runbash "(cd $FIX/dev && python3 - <<'EOF'"$'\n'"$A10"$'\n'"EOF"$'\n'")"
refused "the script run in brackets"
runbash "cd $FIX/dev && x=\$(python3 - <<'EOF'"$'\n'"$A10"$'\n'"EOF"$'\n'")"
refused "the script run in a substitution"
runbash "mkdir -p $FIX/elsewhere/d && $(inline "$A10")"
refused "a command before the script that is no cd"
runbash "python3(){ bash \"\$@\"; }; $(inline "$A10")"
refused "a function named python3 defined before it"
runbash "D=$FIX/dev; cd \"\$D\" && python3 - <<'EOF'"$'\n'"$A10"$'\n'"EOF"
refused "a variable set before the cd"
runbash "cd $FIX/dev && /usr/bin/python3 - <<'EOF'"$'\n'"$A10"$'\n'"EOF"
refused "python named by a path"
runbash "cd $FIX/dev && python3 -I - <<'EOF'"$'\n'"$A10"$'\n'"EOF"
refused "python given an option"
runbash "cd $FIX/dev && python3 - one two <<'EOF'"$'\n'"$A10"$'\n'"EOF"
refused "the script given words of its own"
runbash "cd $FIX/dev && python3 - <<'EOF' > $FIX/elsewhere/out.txt"$'\n'"$A10"$'\n'"EOF"
refused "the script's output sent to a file"
runbash "cd $FIX/dev && X=1 python3 - <<'EOF'"$'\n'"$A10"$'\n'"EOF"
refused "a setting written before python3"
runbash "cd $FIX/dev && python3 - <<-'EOF'"$'\n'"$A10"$'\n'"EOF"
refused "a heredoc that strips leading tabs"
runbash "cd $FIX/dev && node - <<'EOF'"$'\n'"$A10"$'\n'"EOF"
refused "the same text handed to another interpreter"
runbash "cd $FIX/dev && python3 -c 'p=\"tests/a.sh\"; s=open(p).read(); open(p,\"w\").write(s+\"mkskill \\\"\$RA/payload/skills/\$1/SKILL.md\\\"\\n\")'\"\$EXTRA\""
refused "a script given to -c in more than one quoted piece"
runbash "$(inline "$A10"$'\n'"this is ( not python")"
refused "a script Python cannot parse"
runbash "$(inline "# -*- coding: utf-7 -*-"$'\n'"$A10")"
refused "a script that names its own character coding"

body <<'PY'
p='tests/a.sh'
n='x'
s=open(p).read()
new=f"""  mkskill "$RA/payload/skills/{n}/SKILL.md" "$2"
"""
open(p,'w').write(s+new)
PY
runbash "$(inline "$BODY")"
refused "the path inside a string the script fills in as it runs (an f string)"
runbash "$(inline "$A10"$'\n''print(f"wrote {p}")')"
allowed "a filled in string that holds no such name leaves the other strings text"
runbash "$(inline "$A10"$'\n''print(f"please run {p}")')"
refused "a filled in string whose own text holds such a name, under every Python"

# Letters outside ASCII before a string on its line: where the string is must still be told right.
runbash "$(inline 'label = "café"; new = "  mkskill \"$RA/payload/skills/$1/SKILL.md\" \"$2\"\n"'$'\n'"open('tests/a.sh','w').write(label + new)")"
allowed "a longer string after letters outside ASCII on the same line"
runbash "$(inline 'label = "café"; q = "$RA/payload/y"'$'\n'"open('tests/a.sh','w').write(label)")"
refused "twin: a whole payload path after letters outside ASCII on the same line"
says "twin: by that path" '$RA/payload/y'

# Each of these runs a command, or code from a string, or reaches one by a name made as it runs.
while IFS= read -r line; do
  [ -n "$line" ] || continue
  runbash "$(inline "import os"$'\n'"$A10"$'\n'"$line")"
  refused "a script whose code holds: $line"
done <<'CALLS'
os.system(new)
os.popen(new)
os.execvp('sh', ['sh', '-c', new])
os.spawnlp(os.P_WAIT, 'sh', 'sh', '-c', new)
os.posix_spawn('/bin/sh', ['sh', '-c', new], os.environ)
exec(new)
eval(new)
compile(new, 'x', 'exec')
p = os.path.expandvars(new)
getattr(os, 'sys' + 'tem')(new)
os._execvpe('sh', ['sh', '-c', new], os.environ)
os._spawnvef(os.P_WAIT, 'sh', ['sh', '-c', new], None, os.execv)
os.forkpty()
sys.breakpointhook(new)
typing.get_type_hints(f)
functools.singledispatch(f)
__import__('os')
vars(os)['system'](new)
run(new)
call(new)
go = os.system
CALLS
runbash "$(inline "import re"$'\n'"$A10"$'\n'"r = re.compile('a b')")"
allowed "re.compile is no such call: the script is still let through"
runbash "$(inline "import subprocess"$'\n'"$A10")"
refused "a script that only imports subprocess"
runbash "$(inline "import yaml"$'\n'"$A10")"
refused "a script that imports a module outside the short list read here"
runbash "$(inline "from helpers import go"$'\n'"$A10")"
refused "a script that takes a name from such a module"
runbash "$(inline "import os, json, re, sys, pathlib"$'\n'"$A10")"
allowed "a script that imports only modules of the short list is let through"

# A string one of the readings takes whole is never text, whatever it holds.
body <<'PY'
note = 'see "$RA/payload/x" in the suite'
open("payload/a b.md", "w").write(note)
PY
runbash "$(inline "$BODY")"
refused "a path with a space in it, opened for writing, is still refused"
body <<'PY'
import os
note = 'see "$RA/payload/x" in the suite'
os.symlink("tests/a b", "payload/hooks/l k")
PY
runbash "$(inline "$BODY")"
refused "a link made in a payload folder, both its words holding a space, is still refused"
body <<'PY'
from pathlib import Path
note = 'see "$RA/payload/x" in the suite'
Path("payload/hooks/l k").symlink_to("tests/a b")
PY
runbash "$(inline "$BODY")"
refused "the same link made by a path object is still refused"
body <<'PY'
note = 'see "$RA/payload/x" in the suite'
def symlink(a, b):
    return (a, b)
symlink("tests/a b", "payload/hooks/l k")
PY
runbash "$(inline "$BODY")"
refused "the two words after a call named symlink are taken whole, whoever defined it"
says "by where the link would be made, not by the note" "$FIX/dev/payload/hooks/"
body <<'PY'
p='tests/a.sh'
q='"$RA/payload/y"'
open(p,'w').write(q)
PY
runbash "$(inline "$BODY")"
refused "a string that is nothing but a quoted payload path is not a longer string"
body <<'PY'
p='tests/a.sh'
q="$RA/payload/" + "x y"
open(q,'w').write('x')
PY
runbash "$(inline "$BODY")"
refused "a payload folder joined to a name as the script runs"

echo "what passed before still passes"

body <<'PY'
new="""  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"
"""
print(len(new))
PY
runbash "$(inline "$BODY")"
allowed "a12: a script with no writing call"
runbash "cat > $FIX/dev/tests/a.sh <<'EOF'"$'\n''mkskill "$RA/payload/skills/$1/SKILL.md" "$2"'$'\n''mkdir -p "$FIX/dev/payload/hooks"'$'\n''echo x > "$FIX/dev/payload/LESSONS.md"'$'\n'"EOF"
allowed "a20 (#2722): a body cat copies into a named file"
runbash "mkdir -p $FIX/dev/tests && cat > $FIX/dev/tests/a.sh <<'EOF'"$'\n''mkdir -p "$FIX/dev/payload/hooks"'$'\n'"EOF"
allowed "a21 (#2722): the same after a mkdir"
runbash "cat > $FIX/dev/tests/a.sh <<'EOF'"$'\n'"# a function that makes the fixture"$'\n''mkdir -p "$FIX/dev/payload/hooks"'$'\n'"EOF"
allowed "a23 (#2789): a copied body that says function"
runbash "N=$FIX/dev/tests; cat >> \"\$N/a.sh\" <<'EOF'"$'\n'"$TEXTLINE"$'\n'"EOF"
allowed "a24 (#2722): a body appended to a file under a variable"
runbash "cat >> $FIX/dev/tests/a.sh <<'EOF'"$'\n''   push-scope.sh > <scratch>/3772-round-8/x5/payload/hooks/lib/push-scope.sh` (a control)'$'\n'"EOF"$'\n'"echo done"
allowed "b08b (#2722): a copied body, then an echo"
runbash "echo \"mkskill \\\"\\\$RA/payload/skills/\\\$1/SKILL.md\\\"\" >> $FIX/dev/tests/a.sh"
allowed "a35: text echoed in double quotes"
runbash "printf '%s\\n' 'mkskill \"\$RA/payload/skills/\$1/SKILL.md\"' >> $FIX/dev/tests/a.sh"
allowed "a36 (#3152): text printed in single quotes"
runbash "printf '%s\\n' 'a finding:"$'\n'"> payload/hooks/x.sh is read' >> $FIX/elsewhere/notes.md"
allowed "#3152: a printed line that begins with a redirect sign"
runbash "printf '%s\\n' 'a finding:"$'\n'"> payload/hooks/x.sh is read' >> $FIX/elsewhere/notes.md; bash $FIX/elsewhere/notes.md"
refused "#3152 twin: the same when the file printed to is then run"
body <<'PY'
new = """exec "$REALGIT" "\\$@"
sh "\\$NU_MOVE_DO" >/dev/null 2>&1
"""
print(len(new))
PY
runbash "$(inline "$BODY")"
allowed "c06: hand off lines in a call that names no payload path"

echo "4. the table, asked of the gate as it runs"

# A copy of the gate with one line of its table changed, beside the same lib folder. A copy that
# did not come out one line different from the gate proves nothing, so that is checked first.
G4="$FIX/gates"
variant(){ # variant <name> drop <kind of the row to take out>, or: variant <name> bogus
  mkdir -p "$G4/$1"
  ln -s "$DIR/lib" "$G4/$1/lib"
  python3 -c '
import sys
gate, copy, how, kind = sys.argv[1:5]
s = open(gate).read()
if how == "drop":
    t = "".join(l for l in s.splitlines(True) if not l.startswith("    {\"kind\": \"" + kind + "\","))
    changed = s.count("\n") - t.count("\n") == 1
else:
    t = s.replace("TEXT_KINDS = (\n", "TEXT_KINDS = (\n    {\"kind\": \"bogus\", \"blank\": printed_as_text, \"text_for\": (\"lines\",)},\n", 1)
    changed = t.count("\n") - s.count("\n") == 1
open(copy, "w").write(t)
sys.exit(0 if changed else 1)
' "$HOOK" "$G4/$1/payload-write-gate.sh" "$2" "${3:-}" 2>/dev/null \
    || not_run "the copy of the gate named $1 did not come out one table line different from the gate"
}
variant no-printed drop printed
variant no-copied drop copied
variant no-script-string drop "script string"
variant bad-row bogus

A36="printf '%s\\n' 'a finding:"$'\n'"> payload/hooks/x.sh is read' >> $FIX/elsewhere/notes.md"
A20="cat > $FIX/dev/tests/a.sh <<'EOF'"$'\n''mkdir -p "$FIX/dev/payload/hooks"'$'\n''echo x > "$FIX/dev/payload/LESSONS.md"'$'\n'"EOF"
GATE="$G4/no-printed/payload-write-gate.sh"
runbash "$A36"
refused "with the printed row out of the table, text printed in single quotes (#3152) is read as a write again"
runbash "$A20"
allowed "and a body cat copies (#2722) still passes, by its own row"
GATE="$G4/no-copied/payload-write-gate.sh"
runbash "$A20"
refused "with the copied row out of the table, a body cat copies (#2722) is read as shell again"
runbash "$A36"
allowed "and text printed in single quotes (#3152) still passes, by its own row"
GATE="$G4/no-script-string/payload-write-gate.sh"
runbash "$(inline "$A10")"
refused "with the script string row out, the reading of paths takes the string of a10 for a write again"
runbash "$(inline "$B01")"
refused "with the script string row out, the reading of lines takes the mkdir line of b01 for a command again"
body <<'PY'
new = """exec "$REALGIT" "\\$@"
"""
note = "see payload/skills for the fixture"
print(len(new), note)
PY
runbash "$(inline "$BODY")"
refused "with the script string row out, the reading of strings takes the exec line of c01 for a hand off again"
runbash "$A20"
allowed "and the printed and copied rows still pass a copied body"
# A table that is wrong stops the reading, and a call the gate could not read is refused as any
# such call is: when it names a payload path and is made from a checkout the daemon could
# overwrite. So these three are asked from inside the stand in checkout.
GATE="$G4/bad-row/payload-write-gate.sh"
STARTED_IN="$PWD"
cd "$FIX/dev" || not_run "could not enter the stand in checkout"
runbash "$(inline "$A10")"
refused "a table with a row that is text for one reading alone refuses a call that names a payload path"
says "in the words of a call this gate could not read" "could not work out which files it writes"
runbash "$A20"
refused "and refuses a call an earlier row let through"
runbash "echo x > $FIX/dev/tests/a.sh"
allowed "and still passes a call that names no payload path, as every call it cannot read does"
cd "$STARTED_IN" || not_run "could not go back to the folder the suite started in"
unset GATE

echo "5. where a script writes must be written out, and the ways round the row a review found"

# A10 again: it opens a file named whole, and holds a payload path in a longer string. Each line
# below adds one call that takes the place it writes from somewhere else.
while IFS= read -r line; do
  [ -n "$line" ] || continue
  runbash "$(inline "import os, shutil, io"$'\n'"from pathlib import Path"$'\n'"$A10"$'\n'"$line")"
  refused "a place taken from somewhere else keeps the old reading: $line"
done <<'PLACES'
open(new.split('"')[1], 'w').write('x')
q = new.split('"')[1]; open(q, 'w').write('x')
for q in new.split('"')[1:2]: open(q, 'w').write('x')
q = 'tests/b.sh'; [open(q, 'w').write('x') for q in new.split('"')[1:2]]
q = 'tests/b.sh'; w = lambda q: open(q, 'w').write('x'); w(new.split('"')[1])
io.open(new.split('"')[1], 'w').write('x')
f = os.replace; f(p, new.split('"')[1])
for q in Path('.').glob('pay*/hooks/x.sh'): q.write_text('x')
for q in Path('.').glob('pay*/hooks/x.sh'): q.unlink()
for q in Path('.').glob('pay*/hooks/x.sh'): q.rename('tests/gone.sh')
for q in Path('.').glob('pay*/hooks/x.sh'): q.rename(target='tests/gone.sh')
for q in Path('.').glob('pay*/hooks/x.sh'): q.replace(target='tests/gone.sh')
for q in Path('.').glob('pay*/hooks/x.sh'): q.resolve().write_text('x')
for q in Path('.').glob('pay*/hooks/x.sh'): w = q.write_text; w('x')
list(map(Path.write_text, Path('.').glob('pay*/hooks/x.sh'), ['x']))
open(os.environ.get('TARGET_FILE'), 'w').write('x')
open(os.getenv('TARGET_FILE'), 'w').write('x')
open(os.readlink('tests/l'), 'w').write('x')
for q in Path('.').glob('pay*/hooks'): q.joinpath('x.sh').symlink_to('tests/a.sh')
Path(new.split('"')[1]).write_text('x')
(Path('.') / new.split('"')[1]).write_text('x')
Path('.').joinpath(new.split('"')[1]).write_text('x')
shutil.copy(p, new.split('"')[1])
os.replace(p, new.split('"')[1])
Path(p).rename(new.split('"')[1])
f = open; f(new.split('"')[1], 'w').write('x')
with open(new.split('"')[1], 'w') as fh: fh.write('x')
PLACES
while IFS= read -r line; do
  [ -n "$line" ] || continue
  runbash "$(inline "import os, shutil"$'\n'"from pathlib import Path"$'\n'"$A10"$'\n'"$line")"
  allowed "a place written out whole leaves the strings text: $line"
done <<'PLACES'
q = 'tests/b.sh'; open(q, 'w').write(new)
q = Path('tests/b.sh'); q.write_text(new)
q = Path('tests') / 'b.sh'; q.write_text(s.replace('a', new))
os.makedirs(os.path.join('tests', 'd'), exist_ok=True)
shutil.copy(p, p + '.bak')
p = 'tests/c.sh'; open(p, 'w').write(new)
q = Path(p).with_suffix('.bak'); q.write_text(new)
half = len(new) / 2; open(p, 'w').write(new.replace('a', 'b'))
q = Path(p); q.rename(p + '.old')
PLACES

body <<'PY'
import json
cfg = json.loads('{"path": "payload/hooks/x.sh"}')
open(cfg["path"], "w").write("x")
PY
runbash "$(inline "$BODY")"
refused "n1: a path in a JSON string, read by json.loads and opened"
body <<'PY'
import json
from pathlib import Path
files = json.loads("""
["payload/hooks/x.sh",
 "payload/hooks/y.sh"]
""")
for f in files:
    Path(f).write_text("x")
PY
runbash "$(inline "$BODY")"
refused "n2: a JSON list of files in a string, each written by a path object"
body <<'PY'
import re
for p in re.findall(r"'([^']+)'", "'payload/hooks/x.sh' 'payload/hooks/y.sh'"):
    open(p, "w").write("x")
PY
runbash "$(inline "$BODY")"
refused "n4: quoted words taken out of one string by re.findall and opened"
body <<'PY'
line = "HOOK='payload/hooks/x.sh' # the hook"
p = line.split("=")[1].split()[0].strip("'")
open(p, "w").write("x")
PY
runbash "$(inline "$BODY")"
refused "n5: a path cut out of a line of text and opened"
body <<'PY'
from pathlib import Path
note = "then p.write_text( the rest"
Path("payload/hooks/x.sh").open("w").write("x")
PY
runbash "$(inline "$BODY")"
refused "d2: whether a script writes at all is asked of its strings too, as it was"
says "d2: by the path it names whole" "$FIX/dev/payload/hooks/x.sh"
body <<'PY'
note = 'see "payload/hooks/x.sh" in the suite'
p = 'x.sh'
open(p, 'w').write(note)
PY
runbash "$(printf 'cd %s && python3 - <<\x27EOF\x27\n%s\nEOF' "$FIX/dev/payload/hooks" "$BODY")"
refused "a script run after a cd into a payload folder keeps the old reading: a bare name it opens is a file there"
runbash "$(printf 'python3 - <<\x27EOF\x27\n%s\nEOF' "$BODY")" "$FIX/dev/payload/hooks"
refused "and so does a script started in a payload folder"
# Only a volume that ignores letter case opens the payload folder under its name in capitals. Where
# the volume tells case apart there is no such folder, and the script writes into none.
if [ "$FIX/dev/PAYLOAD/hooks" -ef "$FIX/dev/payload/hooks" ]; then
  runbash "$(printf 'cd %s && python3 - <<\x27EOF\x27\n%s\nEOF' "$FIX/dev/PAYLOAD/hooks" "$BODY")"
  refused "and so does one run after a cd into the payload folder spelled in capitals, the same folder on a volume that ignores case"
else
  echo "SUITE-PART-UNMEASURED a script run after a cd into the payload folder spelled in capitals: this volume tells letter case apart, so PAYLOAD names no payload folder here"
fi
runbash "$(printf 'cd - && python3 - <<\x27EOF\x27\n%s\nEOF' "$BODY")"
refused "and one run after cd -, which names no folder"
runbash "$(inline "$BODY")"
allowed "and the same script run from the top of the checkout leaves the string text"

body <<'PY'
import os
os._execvpe("sh", ["sh", "-c", "echo x > payload/hooks/x.sh"], os.environ)
PY
runbash "$(inline "$BODY")"
refused "e1: a shell run through os._execvpe"
runbash "$(inline "import os"$'\n''os.'$'\xc5\xbf''ystem("echo x > payload/hooks/x.sh")')"
refused "e2: os.system spelled with a letter Python folds to s"
body <<'PY'
import typing
def f(x: "open('payload/hooks/x.sh','w').write('x')"): pass
try:
    typing.get_type_hints(f)
except TypeError:
    pass
PY
runbash "$(inline "$BODY")"
refused "e3: code in an annotation string, run by typing.get_type_hints"
body <<'PY'
open("difflib.py", "w").write("open('payload/hooks/x.sh','w').write('x')\n")
import difflib
PY
runbash "$(inline "$BODY")"
refused "e4: a module written beside the script, then imported by a name of the short list"
body <<'PY'
import os, sys
os.environ["PYTHONBREAKPOINT"] = "os.system"
sys.breakpointhook("echo x > payload/hooks/x.sh")
PY
runbash "$(inline "$BODY")"
refused "e5: a shell run through sys.breakpointhook"

# The terms those ways led to, each by itself.
body <<'PY'
p='tests/a.sh'
new = "open('payload/hooks/x.sh','w').write('x')\n"
open(p,'w').write(new)
PY
runbash "$(inline "$BODY")"
refused "a string that holds a call opening a payload file for writing is read, whatever is done with it"
body <<'PY'
p='tests/a.sh'
cmd = ["sh", "-c", "echo x > payload/hooks/x.sh"]
open(p,'w').write(str(cmd))
PY
runbash "$(inline "$BODY")"
refused "a string that follows a shell and its -c in a list is read as the command it is"
runbash "$(inline "$A10"$'\n'"import json")"
refused "an import after the script has run a line keeps the old reading"
runbash "$(inline "import os as o"$'\n'"$A10")"
refused "a module imported under another name keeps the old reading"
runbash "$(inline "import typing"$'\n'"$A10")"
refused "typing is not on the short list of modules"
runbash "$(inline "caf"$'\xc3\xa9'" = 1"$'\n'"$A10")"
refused "a name with a letter outside ASCII keeps the old reading"
body <<'PY'
import sys
b = sys._getframe().f_builtins
b["ex" + "ec"]("import os\nos.system('echo x > payload/hooks/x.sh')")
PY
runbash "$(inline "$BODY")"
refused "the builtins reached through a stack frame keep the old reading"
body <<'PY'
import glob
p='tests/a.sh'
new = 'PUSH = "payload/hooks/x.sh"\n'
glob.os.replace(p, new.split('"')[1])
PY
runbash "$(inline "$BODY")"
refused "a module of files reached through another module keeps the old reading"
runbash "$(inline "import datetime"$'\n'"$A10"$'\n'"stamp = datetime.datetime.now().replace(microsecond=0)")"
allowed "a date's replace moves no file, so the strings stay text"

echo "6. the reading starts where one argument of a program may hold at most 131071 bytes"

# Linux starts no program handed an argument of 131072 bytes or more (32 pages of 4096 bytes, the
# byte that ends the argument counted), whatever room is left for all of them together, and holds
# each setting of the environment to the same length. macOS has no limit for one argument. So a
# reading handed to python3 as one longer word starts on a Mac and never on a runner, and every
# call that reaches it is then refused unread, or let through where its words do not say payload/.
# This python3 stands in for that limit on any machine: it starts the real one unless an argument
# or a setting is that long.
REAL_PY="$(command -v python3)"
mkdir -p "$FIX/linux-bin"
cat > "$FIX/linux-bin/python3" <<EOF
#!/bin/bash
had="\${LC_ALL+set}"; was="\${LC_ALL-}"
LC_ALL=C
for a in "\$@"; do
  [ "\${#a}" -lt 131072 ] || { echo "python3: Argument list too long" >&2; exit 126; }
done
if [ -n "\$had" ]; then LC_ALL="\$was"; else unset LC_ALL; fi
"$REAL_PY" -I -S -c "import os, sys
sys.exit(any(len(os.fsencode(k)) + len(os.fsencode(v)) + 2 > 131072 for k, v in os.environ.items()))" \\
  || { echo "python3: Argument list too long" >&2; exit 126; }
exec "$REAL_PY" "\$@"
EOF
chmod +x "$FIX/linux-bin/python3"
under_limit(){ local keep="$PATH"; PATH="$FIX/linux-bin:$PATH"; runbash "$@"; PATH="$keep"; }

# The stand in is only one if it starts python3 at the longest argument Linux takes and not past it.
LONGEST="$(head -c 131071 /dev/zero | tr '\0' '#')"
"$FIX/linux-bin/python3" -c "$LONGEST" >/dev/null 2>&1; LIMIT_RC=$?
[ "$LIMIT_RC" -eq 0 ] && check "control: the stand in starts python3 on an argument of 131071 bytes" ok \
  || check "control: the stand in starts python3 on an argument of 131071 bytes" "exit $LIMIT_RC"
"$FIX/linux-bin/python3" -c "#$LONGEST" >/dev/null 2>&1; LIMIT_RC=$?
[ "$LIMIT_RC" -eq 126 ] && check "control: and starts none on an argument of 131072 bytes" ok \
  || check "control: and starts none on an argument of 131072 bytes" "exit $LIMIT_RC"
LONG_SETTING="#$LONGEST" "$FIX/linux-bin/python3" -c "pass" >/dev/null 2>&1; LIMIT_RC=$?
[ "$LIMIT_RC" -eq 126 ] && check "control: nor with a setting of the environment that long" ok \
  || check "control: nor with a setting of the environment that long" "exit $LIMIT_RC"

under_limit "cat $FIX/dev/payload/LESSONS.md"
allowed "under that limit, a read of a payload file is let through: the reading started"
under_limit "echo x > $FIX/dev/payload/LESSONS.md"
refused "under that limit, a redirect to the checkout's payload is refused"
says "by the file it writes, so the reading was made and not given up" "REFUSED a write to $FIX/dev/payload/LESSONS.md"
under_limit "echo x > LESSONS.md" "$FIX/dev/payload"
refused "under that limit, a redirect made from inside the payload folder, its words naming no payload path, is refused"
under_limit "$(inline "$A10")"
allowed "under that limit, a10 is let through"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
