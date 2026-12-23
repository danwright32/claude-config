#!/usr/bin/env bash
# Tests for three more kinds of text in the payload write gate's table of text kinds
# (claude-config#5149, phase 3 of #5081).
#
# Each kind is the text form of a refusal on record, and each stands beside twins that stay refused:
#   1. the inside of a longer string of a Python file that cat writes and python3 then runs, on
#      the terms the script string row already holds an inline script to;
#   2. a heredoc body cat or tee copies to a file, where cat is named by its full path, or where
#      the file is afterwards only read (tail, head, cut, grep, cat, wc, bash -n);
#   3. the expression of sed -i, with every file it edits still judged, and the expression itself
#      still judged as the file a sed that takes it for one would open. A reader or a plain copy
#      may stand between two such sed -i (claude-config#5390), with every write of the call
#      still judged.
# Then the table itself, asked of the gate as it runs: with a row taken out the text of that row is
# read again, and a draft of a row that asks less than the row does lets a twin through.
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
. "$DIR/lib/payload-write-gate-text-forms-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/payload-write-gate-text-forms-harness.sh is missing, so there is no gate, fixture or watcher to run against. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "1. a Python file cat writes and python3 then runs"

runbash "$(filed "$B10")"
allowed "b10: a mkdir line and a payload path inside a longer string of a file cat writes and python3 runs"
runbash "cd $FIX/dev && $(filed "$B10")" "$FIX/elsewhere"
allowed "b10 after a cd to the checkout"
runbash "cat <<'PY' > $PYF"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $PYF"
allowed "b10 with the heredoc written before the file"
runbash "/bin/cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $PYF"
allowed "b10 with cat named by its full path"
body <<'PY'
p='tests/a.sh'
s=open(p).read()
new='  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"\n'
open(p,'w').write(s+new)
PY
runbash "$(filed "$BODY")"
allowed "a13 as a file: the path inside a longer string written in single quotes"
body <<'PY'
new = """echo x > "$TC/payload/skills/a17/SKILL.md"
"""
print(len(new))
PY
runbash "$(filed "$BODY")"
allowed "b02 as a file: a redirect line inside a longer string is not read as a redirect the shell makes"
body <<'PY'
p = 'tests/a.sh'
s = open(p).read()
new = """exec "$REALGIT" "\\$@"
"""
note = "see payload/skills for the fixture"
open(p, 'w').write(s + new)
PY
runbash "$(filed "$BODY")"
allowed "c02 as a file: an exec line inside a longer string is not read as a hand off to a shell"
body <<'PY'
p='tests/a.sh'
s=open(p).read()
open(p,'w').write(s + 'PUSH = "payload/hooks/test-merge-push-route.sh"\n')
PY
runbash "$(filed "$BODY")"
allowed "b19 as a file: a relative payload path inside a longer string, in the checkout itself"

echo "1a. its twins: where the script writes is still read"
body <<'PY'
p="$RA/payload/x"
open(p,'w').write('x')
PY
runbash "$(filed "$BODY")"
refused "twin b13: a string that is, whole, a payload path with a shell value stays refused"
says "twin b13: by that path" '$RA/payload/x'
body <<'PY'
open('payload/LESSONS.md','w').write('x')
PY
runbash "$(filed "$BODY")"
refused "twin a42: a string that is, whole, a payload path in the checkout stays refused"
says "twin a42: by the file it opens" "$FIX/dev/payload/LESSONS.md"
runbash "$(filed "$B10"$'\n''q="$RA/payload/y"')"
refused "twin: b10 with one more string that is, whole, a payload path"
says "twin: by that path and no other" '$RA/payload/y,'
runbash "$(filed "$MADE")"
refused "twin: a place the file puts together from words, beside a longer string that names payload"
says "twin: by the place it makes" "$FIX/dev/payload/hooks/x.sh"
body <<'PY'
note = 'see "$RA/payload/x" in the suite'
open('pay' + 'load/hooks/x.sh', 'w').write(note)
PY
runbash "$(filed "$BODY")"
refused "twin: a place joined by a plus sign, beside a longer string that names payload"
body <<'PY'
import os
note = 'see "$RA/payload/x" in the suite'
open(os.path.join(os.environ['RA'], 'payload', 'x'), 'w').write(note)
PY
runbash "$(filed "$BODY")"
refused "twin b21: a file that takes the place it opens from the environment keeps the old reading"
body <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
new = """mkdir -p "$TC/payload/skills/a17"
"""
open(p, 'w').write(s + new)
PY
runbash "$(filed "$BODY" " $FIX/dev/tests/a.sh && bash -n $FIX/dev/tests/a.sh && echo syntax-ok")"
refused "twin: a file handed the place it writes as a word of the command, with commands after it (a row on record that stays refused)"
body <<'PY'
import os
os.system('cp tests/a.sh "$RA/payload/x"')
PY
runbash "$(filed "$BODY")"
refused "twin a41: a line handed to os.system stays refused"
body <<'PY'
import subprocess
new = """TC="$WORK/clash"
mkdir -p "$TC/payload/skills/a17"
"""
print(len(new))
PY
runbash "$(filed "$BODY")"
refused "twin: a file that imports a module that runs commands keeps the old reading"
body <<'PY'
import os
new = """TC="$WORK/clash"
mkdir -p "$TC/payload/skills/a17"
"""
os.chdir('payload')
open('hooks/x.sh', 'w').write(new)
PY
runbash "$(filed "$BODY")"
refused "twin: a file that moves into the payload folder and opens a bare name there, beside a longer string"
body <<PY
import os
new = """TC="\$WORK/clash"
mkdir -p "\$TC/payload/skills/a17"
"""
os.chdir('$FIX/dev')
os.chdir('payload')
open('hooks/x.sh', 'w').write(new)
PY
runbash "$(filed "$BODY")" "$FIX/elsewhere"
refused "twin: a file that moves to the checkout and then into its payload folder, run from elsewhere"
body <<'PY'
import os
new = """TC="$WORK/clash"
mkdir -p "$TC/payload/skills/a17"
"""
os.chroot('payload')
open('hooks/x.sh', 'w').write(new)
PY
runbash "$(filed "$BODY")"
refused "twin: a file that makes the payload folder its root and opens a name there, beside a longer string"

echo "1b. its twins: the call is those two commands and nothing else"
runbash "$(filed "$B10" $'\n'"bash -n $FIX/dev/tests/a.sh")"
refused "twin: a command after the python3 line"
runbash "$(filed "$B10" " && echo done")"
refused "twin: an echo after the python3 line"
runbash "$(filed "$B10" " | sh")"
refused "twin: the python3 line piped to a shell"
runbash "$(filed "$B10" " &")"
refused "twin: the python3 line sent to the background"
runbash "$(filed "$B10" " > $FIX/elsewhere/out.txt")"
refused "twin: the python3 line with its output sent to a file"
runbash "$(filed "$B10" " one")"
refused "twin: the file given a word"
runbash "$(filed "$B10" $'\n'"python3 $PYF")"
refused "twin: the file run twice"
runbash "cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $FIX/elsewhere/other.py"
refused "twin: python3 runs another file than the one cat wrote"
runbash "cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $FIX/elsewhere/./t3.py"
refused "twin: the file named another way on the python3 line"
runbash "cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 -I $PYF"
refused "twin: python3 given an option"
runbash "cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"/usr/bin/python3 $PYF"
refused "twin: python3 named by a path"
runbash "cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"X=1 python3 $PYF"
refused "twin: a setting before python3"
runbash "cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"bash $PYF"
refused "twin a22: the file run by a shell"
runbash "cat > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"node $PYF"
refused "twin: the file run by another interpreter"
runbash "cat > $PYF <<PY"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $PYF"
refused "twin: a heredoc the shell expands (its end marker unquoted)"
runbash "cat > $PYF <<-'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $PYF"
refused "twin: a heredoc whose leading tabs are taken off"
runbash "cat >> $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $PYF"
refused "twin: the script added to the end of a file that may hold more"
runbash "cat -n > $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $PYF"
refused "twin: cat given an option"
runbash "tee $PYF <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $PYF"
refused "twin: the file written by tee"
runbash "cat > $FIX/elsewhere/t3.txt <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $FIX/elsewhere/t3.txt"
refused "twin: a file whose name does not end in .py"
runbash "true; $(filed "$B10")"
refused "twin: a command that is no cd before the two"
runbash "D=$FIX/dev; cd \"\$D\" && $(filed "$B10")"
refused "twin: a cd to a value before the two"
runbash "( $(filed "$B10")"$'\n'")"
refused "twin: the two in brackets"
runbash "$(filed "$B10")" "$FIX/dev/payload/hooks"
refused "twin: the two run inside a payload folder"
runbash "cat > $FIX/dev/payload/hooks/t3.py <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $FIX/dev/payload/hooks/t3.py"
refused "twin: the file itself written into the checkout's payload"
says "twin: by the file cat writes" "$FIX/dev/payload/hooks/t3.py"
# The gate finds that file by the word payload, so a name spelled in pieces is found only while
# the strings beside it are read. The name is plain characters, bare or in one pair of quotes.
for name in "$FIX/dev/'pay'load/hooks/t3.py" "$FIX/dev/pay\\load/hooks/t3.py" "$FIX/dev/pay\"\"load/hooks/t3.py" "=t3.py"; do
  runbash "cat > $name <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 $name"
  refused "twin: the file itself written under a name the shell works out: ${name//$FIX/<fixture>}"
done
runbash "cd ~OLDPWD"$'\n'"cat > t3.py <<'PY'"$'\n'"$B10"$'\n'"PY"$'\n'"python3 t3.py"
refused "twin: a cd to a folder the shell works out, then the two on a bare name"

text_forms_result
