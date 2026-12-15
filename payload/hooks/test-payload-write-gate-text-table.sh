#!/usr/bin/env bash
# Tests for the payload write gate's one table of the text a command only writes (claude-config#5081).
#
# Three readings of a Bash call refused text that an inline Python script only holds in a string:
# the reading of a quoted payload path in a script that writes, the reading of every heredoc line
# as shell, and the reading of a command string handed to a shell. The gate now decides once, in
# one table every reading consults, which parts of a command are text.
#
# What this suite holds:
#   1. each case the new row lets through, beside a twin that stays refused;
#   2. each case recorded as one that keeps refusing, still refused;
#   3. each term of the new row: where it does not hold, the reading is the one the gate had;
#   4. the rows signed earlier (#2722, #2789, #3152) reached through the table and nowhere else.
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

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-text.XXXXXXXX")" && pwd -P)"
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
' "$1" "${2:-$FIX/dev}" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "$HOOK" 2>&1)"; RC=$?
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
allowed "b21: a script that builds its path as it runs is no longer refused for unrelated text (left to the check after the call)"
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
refused "a path with a space in it, opened for writing, is still judged"
says "by that path" "payload/a b.md"
body <<'PY'
import os
note = 'see "$RA/payload/x" in the suite'
os.symlink("tests/a b", "payload/hooks/l k")
PY
runbash "$(inline "$BODY")"
refused "a link made in a payload folder, both its words holding a space, is still judged"
says "by where the link is made" "$FIX/dev/payload/hooks/"
body <<'PY'
from pathlib import Path
note = 'see "$RA/payload/x" in the suite'
Path("payload/hooks/l k").symlink_to("tests/a b")
PY
runbash "$(inline "$BODY")"
refused "the same link made by a path object is still judged"
says "by where that link is made" "$FIX/dev/payload/hooks/"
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

echo "4. one table, and the rows signed earlier reached through it alone"

count(){ grep -c -- "$1" "$HOOK" 2>/dev/null || true; }
if [ "$(count '^TEXT_KINDS = ')" = "1" ]; then check "the gate holds one table of text kinds" ok
else check "the gate holds one table of text kinds" "found $(count '^TEXT_KINDS = ') lines that start TEXT_KINDS ="; fi
for fn in printed_as_text copied_as_text script_strings_as_text; do
  # Its definition, and its row in the table: called from nowhere else.
  uses="$(grep -n -- "$fn" "$HOOK" 2>/dev/null | grep -v -- "^[0-9]*:def $fn(" | grep -v -- "^[0-9]*:#" | grep -c -- "$fn" || true)"
  if [ "$uses" = "1" ]; then check "$fn is reached through the table alone" ok
  else check "$fn is reached through the table alone" "named on $uses lines besides its definition and comments"; fi
done
for reading in commands lines paths strings; do
  if [ "$(count "as_read(\"$reading\")")" -ge 1 ]; then check "the reading named $reading takes its text from the table" ok
  else check "the reading named $reading takes its text from the table" "no as_read(\"$reading\") in the gate"; fi
done
if [ "$(count 'shell_text')" = "0" ]; then check "no reading keeps a text of its own beside the table" ok
else check "no reading keeps a text of its own beside the table" "shell_text is still named on $(count 'shell_text') lines"; fi

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
