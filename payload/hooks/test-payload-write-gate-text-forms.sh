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
HOOK="$DIR/payload-write-gate.sh"
# Started from a git hook the suite inherits git's own variables, and a GIT_DIR there outranks
# the -C its fixture checkouts are made with: the init, commit and worktree add below would land
# in the repository the hook belongs to. So none of them is carried.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_NAMESPACE GIT_CONFIG_PARAMETERS \
  GIT_CONFIG_COUNT

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){ # not_run <why>
  echo "test-payload-write-gate-text-forms: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

# A failed mktemp must stop the suite: an empty FIX would make the EXIT trap remove the folder it ran in.
FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-forms.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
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

# A command read from a heredoc of this suite, so its quotes need no escaping. @DEV@ stands for
# the development checkout and @ELSE@ for a folder outside every checkout.
cmd(){ CMD="$(cat)"; CMD="${CMD//@DEV@/$FIX/dev}"; CMD="${CMD//@ELSE@/$FIX/elsewhere}"; }
# The text of a Python script, read the same way.
body(){ BODY="$(cat)"; }
# The call on record: cat writes the script to a file outside every checkout, and python3 runs
# that file as the next command. $2 is what follows the file name on the python3 line.
PYF="$FIX/elsewhere/t3.py"
filed(){ printf 'cat > %s <<\x27PY\x27\n%s\nPY\npython3 %s%s' "$PYF" "$1" "$PYF" "${2:-}"; }

# The fixture is only a fixture if a plain write is refused and a plain write elsewhere is not.
runbash "echo x > $FIX/dev/payload/LESSONS.md"
refused "control a01: a redirect to the checkout's payload is refused"
runbash "echo x > $FIX/dev/tests/a.sh"
allowed "control a02: a redirect outside payload is let through"

echo "1. a Python file cat writes and python3 then runs"

body <<'PY'
p = 'tests/a.sh'
s = open(p).read()
new = """TC="$WORK/clash"
mkdir -p "$TC/payload/skills/a17"
"""
open(p, 'w').write(s + new)
PY
B10="$BODY"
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
body <<'PY'
import os
note = 'see "$RA/payload/x" in the suite'
open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write(note)
PY
MADE="$BODY"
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

echo "2. a body cat copies by its full path, or into a file that is afterwards only read"

NOTE='| `bash <head>/payload/hooks/lib/push-scope.sh` (3,166 lines) |'
RUNS='echo x > "$FIX/dev/payload/LESSONS.md"'
cmd <<C
/bin/cat >> @DEV@/tests/a.sh <<'EOF'
$NOTE
EOF
C
runbash "$CMD"
allowed "b06: a body /bin/cat copies into a file"
cmd <<C
/bin/cat > @ELSE@/n.md <<'EOF'
$NOTE
EOF
C
runbash "$CMD"
allowed "a body /bin/cat writes into a new file outside every checkout"
# b07 and b07b copy into a file under a value. No reading judges that file with the value put
# in, so each is refused as on main, and passes with the file written out.
cmd <<C
N="@DEV@/tests"; /bin/cat >> "\$N/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "\$N/a.sh" | cut -c1-80
C
runbash "$CMD"
refused "b07: /bin/cat into a file under a value, then tail and cut read it"
cmd <<C
N="@DEV@/tests"; cat >> "\$N/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "\$N/a.sh" | cut -c1-80
C
runbash "$CMD"
refused "b07b: the same with cat by its bare name"
cmd <<C
/bin/cat >> "@DEV@/tests/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "@DEV@/tests/a.sh" | cut -c1-80
C
runbash "$CMD"
allowed "b07 with the file written out: /bin/cat into it, then tail and cut read it"
cmd <<C
cat >> "@DEV@/tests/a.sh" <<'EOF'
$NOTE
EOF
tail -3 "@DEV@/tests/a.sh" | cut -c1-80
C
runbash "$CMD"
allowed "b07b with the file written out: the same with cat by its bare name"
cmd <<'C'
cat >> @ELSE@/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n @ELSE@/m2.sh && grep -c "" @ELSE@/m2.sh
C
runbash "$CMD"
allowed "b09 with nothing before the copy and the file written out: cat adds to it, then bash -n and grep read it"
cmd <<'C'
cat >> @ELSE@/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n @ELSE@/m2.sh && grep -c "" @ELSE@/m2.sh; grep -n 'case "$MT__SHARE_DIR" in' $HOME/a.txt
C
runbash "$CMD"
allowed "the same, then grep reads another file under a value for a pattern that holds a dollar sign in single quotes"
cmd <<'C'
cat >> @ELSE@/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n @ELSE@/m2.sh
C
runbash "$CMD"
allowed "b09b: cat into a file written out in full, then bash -n"
# A body under an end marker with no quotes is worked out by the shell as cat copies it, and
# a flag of zsh runs a substitution written with an escaped dollar sign. So the row takes a
# call only where every heredoc in it has a quoted end marker.
WORKED='${(e)${:-\$(touch @DEV@/payload/hooks/x.sh)}}'
for copy in 'cat >' '/bin/cat >' 'cat >>'; do
  cmd <<C
$copy @ELSE@/n.txt <<EOF
$WORKED
EOF
bash -n @ELSE@/n.txt
C
  runbash "$CMD"
  refused "twin: a body under an end marker with no quotes, holding a flag zsh works out, then bash -n: $copy"
done
cmd <<C
cat > @ELSE@/n.txt <<EOF
$WORKED
EOF
tail -1 @ELSE@/n.txt
bash -n @ELSE@/n.txt
C
runbash "$CMD"
refused "twin: the same, read by tail and then bash -n"
cmd <<C
cat > @ELSE@/n.txt <<'A' <<B
hi
A
$WORKED
B
bash -n @ELSE@/n.txt
C
runbash "$CMD"
refused "twin: two heredocs on one cat, the first with a quoted end marker and the second without"
cmd <<C
cat > @ELSE@/n.txt <<A <<'B'
$WORKED
A
hi
B
bash -n @ELSE@/n.txt
C
runbash "$CMD"
refused "twin: two heredocs on one cat, the first without a quoted end marker and the second with"
for reader in "tail -3" "head -5" "cut -c1-80" "grep -n payload" "cat" "wc -l"; do
  cmd <<C
cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
$reader @ELSE@/n.md
C
  runbash "$CMD"
  allowed "a body cat copies, then read by: $reader"
done
cmd <<C
tee @ELSE@/n.md <<'EOF'
$RUNS
EOF
head -2 @ELSE@/n.md
C
runbash "$CMD"
allowed "a body tee copies, then read by head"
cmd <<C
cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
wc -l @ELSE@/n.md | cat; grep -c x @ELSE@/n.md
C
runbash "$CMD"
allowed "two reads of the file, one of them a pipeline of two readers"
cmd <<C
cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
wc -l @ELSE@/n.md | cat; grep -c x @ELSE@/n.md && echo done
C
runbash "$CMD"
refused "twin: two reads of the file, then an echo that does not name it"

echo "2a. its twins: a file that is run, or that anything but a reader names"
for runner in "bash" "sh" "zsh" "." "source" "bash -x" "bash -n -x" "chmod +x" "env bash" "exec bash" "command bash" \
              "perl" "python3" "awk -f" "make -f" "osascript" "xargs -n1 sh -c" "ssh host sh" "patch -p1 -i"; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$runner @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: the file then handed to: $runner"
done
cmd <<C
cat >> @DEV@/tests/a.sh <<'EOF'
$RUNS
EOF
bash @DEV@/tests/a.sh note . "words" "who"
C
runbash "$CMD"
refused "twin b08: the file run by bash with words after it"
for after in 'bash -n @ELSE@/n.sh && bash @ELSE@/n.sh' 'bash -n @ELSE@/n.sh extra' 'bash @ELSE@/n.sh -n' \
             'cat @ELSE@/n.sh | sh' 'head -5 @ELSE@/n.sh | bash' 'grep . @ELSE@/n.sh | xargs -I{} sh -c {}' \
             'bash -n @ELSE@/n.sh | sh' 'cat @ELSE@/n.sh > @ELSE@/g.sh; bash @ELSE@/g.sh' \
             'eval "$(cat @ELSE@/n.sh)"' 'bash -c "$(cat @ELSE@/n.sh)"' 'bash <(cat @ELSE@/n.sh)' \
             'head -$(sh @ELSE@/n.sh) @ELSE@/n.sh' 'LC_ALL=C grep -c x @ELSE@/n.sh' '/usr/bin/tail -3 @ELSE@/n.sh' \
             'tail -3 @ELSE@/n.sh 2>&1 | sh' 'tail -3 @ELSE@/n.sh; F=@ELSE@/n.sh; bash "$F"'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: after the copy, ${after//@ELSE@/<folder>}"
done
# A reader's words hold a value only where the word is the file, spelled as the copy spells it.
for after in 'tail -3 @ELSE@/n.sh${X}' 'tail -3 @ELSE@/n.sh$X' 'tail -n $K @ELSE@/n.sh' 'cat @ELSE@/n.sh $OTHER' \
             'tail -3 @ELSE@/n.sh | head -$K' "tail -3 '@ELSE@/n.sh'" 'bash -n @ELSE@/n.sh${X}'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: a reader word with a value, or the file spelled another way: ${after//@ELSE@/<folder>}"
done
for after in 'tail -3 "$M/n.sh"' 'tail -3 $N/n.sh' 'tail -3 "$N/n.sh"$X' 'tail -3 "${N}/n.sh"'; do
  cmd <<C
N=@ELSE@; cat >> "\$N/n.sh" <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: a file copied under a value and read under another spelling: $after"
done
# After the copy, nothing but commands that read. The shell keeps the last word of a reader,
# which is the file, and a pattern or a split quote names the file without holding its name.
for run in 'chmod +x $_ && $_' '$_' '"$_"' '${_}' 'env $_' 'nice $_' 'command $_' 'nohup $_' 'time $_' '( $_ )' '$_ &' \
           'echo $_ | xargs sh' 'xargs sh <<< $_' 'find $_ -exec {} \;' 'cat $_ | python3' 'cat $_ | xargs -I{} sh -c {}' \
           'awk -f $_' 'make -f $_' 'osascript $_' 'fish $_' 'open $_' 'git apply $_' 'patch -p0 < $_' 'patch -p0 -i $_' \
           'awk -f @ELSE@/n.s?' 'make -f @ELSE@/n.s?' "awk -f @ELSE@/n.s''h" 'cp $_ @ELSE@/m.sh' 'echo done'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
head -1 @ELSE@/n.sh
$run
C
  runbash "$CMD"
  refused "twin: after a reader, a command that is no reader: ${run//@ELSE@/<folder>}"
done
for after in 'tail @ELSE@/n.sh; $_' 'tail @ELSE@/n.sh && $_' 'tail @ELSE@/n.sh || $_' 'tail @ELSE@/n.sh & $_' \
             'bash -n @ELSE@/n.sh && chmod +x $_ && $_' 'bash -n @ELSE@/n.sh; $_'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: the file run through the last word of its reader, on the reader's line: ${after//@ELSE@/<folder>}"
done
# A reader of some other file may hold a plain value and no word that gives a name a value.
for reader in 'cat ${path::=@ELSE@/bin}' 'grep -c x ${PATH::=@ELSE@/bin}/a.txt' 'wc -l @ELSE@/a.txt${x:=1}' 'head -1 ${(e)x}'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$reader
tail @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: before the read, a reader of another file whose word may give a name a value: ${reader//@ELSE@/<folder>}"
done
# zsh works a subscript out as arithmetic, and the value of a name met there is worked out
# again, so a substitution written inside a value runs. No subscript on a value in a reader.
for reader in 'wc -l $PWD[x]' 'wc -l "$PWD[x]"' 'head -1 $_[x]' 'grep -c x $HOME[x]' 'wc -l ${PWD}[x]' 'wc -l $PWD:t[x]' \
              'wc -l $PWD[1]'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
$reader
C
  runbash "$CMD"
  refused "twin: after the read, a reader of another file with a subscript on a value: $reader"
done
# Nothing stands before the copy, a value given to a name included: the copy and its readers
# are written out, so no value has a use there, and a value may hold a substitution that a
# later word works out.
Q="'"
for value in 'x=1' 'N=@ELSE@' 'x=1 &&' 'x=1;' "x=${Q}PWD[\$(sh @ELSE@/n.s?)1]${Q}" "x=${Q}\$(sh @ELSE@/n.s?)${Q}" \
             "x=${Q}\`sh @ELSE@/n.sh\`${Q}" 'x="$HOME"' "x=${Q}\$HOME${Q}"; do
  cmd <<C
$value
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: before the copy, a value given to a one letter name: ${value//@ELSE@/<folder>}"
done
cmd <<C
x=1; /bin/cat > @ELSE@/n.sh <<'EOF'
$RUNS
EOF
C
runbash "$CMD"
refused "twin: a value given to a one letter name, then a copy by /bin/cat on the same line, nothing after"
cmd <<C
x=${Q}PWD[\$(sh @ELSE@/n.s?)1]${Q}
cat > @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
wc -l \$PWD[x]
C
runbash "$CMD"
refused "twin: a value that holds a substitution, a copy, a read, then a reader whose subscript works the value out"
cmd <<C
x=${Q}a[\$(sh @ELSE@/n.s?)1]${Q}
/bin/cat > @ELSE@/n.sh <<'EOF'
$RUNS
EOF
cat \$PWD[x]
C
runbash "$CMD"
refused "twin: the same after a copy by /bin/cat"
# Nothing judges the file a copy goes into with a value put in, so a name set to the payload
# folder, or to a piece of its name, would carry the copy into payload. The file a copy goes
# into holds no dollar sign and no backquote.
under_value(){ # under_value <lines before the copy, or none> <cat> <its redirection> <the file> [the line after]
  cmd <<C
${1:+$1
}$2 $3 $4 <<'EOF'
$RUNS
EOF
${5:-}
C
  runbash "$CMD"
}
under_value 'N=@DEV@/payload' cat '>>' '"$N/hooks/x.sh"' 'tail -3 "$N/hooks/x.sh" | cut -c1-80'
refused "twin: a one letter name set to the payload folder, cat adds to a file under it, then tail and cut read it"
under_value 'N=@DEV@/payload' /bin/cat '>>' '"$N/hooks/x.sh"' 'tail -3 "$N/hooks/x.sh" | cut -c1-80'
refused "twin: the same with /bin/cat"
under_value 'N=@DEV@/pay' cat '>' '${N}load/hooks/x.sh' 'tail ${N}load/hooks/x.sh'
refused "twin: a name set to the first half of the payload folder, the other half written after it"
under_value 'N=@DEV@/pay' cat '>' '"${N}load/hooks/x.sh"' 'tail "${N}load/hooks/x.sh"'
refused "twin: the same in double quotes"
under_value 'N=@DEV@/pay' /bin/cat '>' '${N}load/hooks/x.sh' 'tail ${N}load/hooks/x.sh'
refused "twin: the same with /bin/cat"
under_value 'N=@DEV@/pay' cat '>' '${N}load/hooks/x.sh' 'bash -n ${N}load/hooks/x.sh'
refused "twin: the same, then bash -n"
under_value 'N=pay' cat '>' '@DEV@/${N}load/hooks/x.sh' 'tail @DEV@/${N}load/hooks/x.sh'
refused "twin: a name set to the first half of the word payload alone"
under_value 'N=load' cat '>' '@DEV@/pay$N/hooks/x.sh' 'tail @DEV@/pay$N/hooks/x.sh'
refused "twin: a name set to the second half of the word payload"
under_value 'N=@DEV@/pay
M=load' cat '>' '$N$M/hooks/x.sh' 'tail $N$M/hooks/x.sh'
refused "twin: the payload folder in two names, one after the other"
under_value 'N=@DEV@/payload/hooks/x.sh' cat '>' '$N' 'tail $N'
refused "twin: a name set to a payload file, cat writes the name, then tail reads it"
under_value 'N=@DEV@/payload/hooks/x.sh' /bin/cat '>' '$N'
refused "twin: a name set to a payload file, /bin/cat writes the name, nothing after"
under_value 'N=@ELSE@' cat '>>' '$N/n.sh' 'tail -3 $N/n.sh'
refused "twin: a name set to a folder outside every checkout, cat adds to a file under it, then tail"
under_value '' cat '>' '"$OLDPWD/hooks/x.sh"' 'tail "$OLDPWD/hooks/x.sh"'
refused "twin: nothing before the copy, a file under a value the shell holds already"
under_value '' /bin/cat '>' '$OLDPWD/hooks/x.sh'
refused "twin: the same with /bin/cat, nothing after"
under_value '' cat '>' '@ELSE@/`echo n`.sh' 'tail @ELSE@/n.sh'
refused "twin: a backquote in the file a copy goes into"
# The gate finds a payload path by its word. The folder spelled in pieces, or by a word the
# shell works out with no dollar sign in it, is refused on main only for the body beside it.
# So every word of the copy is a place written out: plain characters, bare or inside one
# pair of quotes, with a tilde only bare and in front, as the home folder.
for file in "@DEV@/'pay'load/hooks/x.sh" '@DEV@/pay\load/hooks/x.sh' '@DEV@/pay""load/hooks/x.sh' '"@DEV@/pay"load/hooks/x.sh' \
            '=x.sh' '~OLDPWD/hooks/x.sh' '@DEV@/^tests/hooks/x.sh'; do
  under_value '' /bin/cat '>' "$file"
  refused "twin: /bin/cat into a file the shell works out, nothing after: ${file//@DEV@/<checkout>}"
done
under_value 'N=@DEV@/payload' cat '>' '~N/hooks/x.sh' 'tail ~N/hooks/x.sh'
refused "twin: a one letter name set to the payload folder and named after a tilde, which zsh reads as its value"
under_value 'N=@DEV@/payload/hooks/x.sh' /bin/cat '>' '~N'
refused "twin: the same with a payload file and /bin/cat, nothing after"
under_value '' cat '>' '@ELSE@/n.sh 2> @DEV@/pay""load/hooks/x.sh' 'tail @ELSE@/n.sh'
refused "twin: the errors of the copy sent to a payload file spelled in pieces"
under_value '' tee '' '@ELSE@/n.sh @DEV@/pay""load/hooks/x.sh' 'tail @ELSE@/n.sh'
refused "twin: tee into a second file, a payload file spelled in pieces"
under_value '' cat '>>' '"@ELSE@/n.sh"' 'tail -3 "@ELSE@/n.sh"'
allowed "a file written out inside one pair of double quotes, then read under the same spelling"
under_value '' cat '>>' '~/.n5149.md' 'tail -3 ~/.n5149.md'
allowed "a file under the home folder by a bare tilde, then read"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
grep -c "x\|y" @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: after a copy, a reader whose pattern holds a bar, which only a reader after a sed may hold"
cmd <<C
tee @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
\$_
C
runbash "$CMD"
refused "twin: a file tee copies, a reader, then the last word of the reader run"
cmd <<C
echo start > @ELSE@/n.sh
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.sh && grep -c '' @ELSE@/n.sh
\$_
C
runbash "$CMD"
refused "twin: a file a redirect made and cat adds to, two readers, then the last word run"
for after in "awk -f @ELSE@/n.s''h" 'make -f @ELSE@/n.s?' 'chmod +x @ELSE@/n.s? && $_' ': @ELSE@/n.s? && chmod +x $_ && $_' \
             'echo done'; do
  cmd <<C
/bin/cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$after
C
  runbash "$CMD"
  refused "twin: after a copy by /bin/cat, a command that is no reader: ${after//@ELSE@/<folder>}"
done
# Before the copy, nothing: any command there may give a reader, cat or bash another meaning,
# or start something the gate does not read.
for before in "functions+=(tail 'chmod +x \$1 && \$1')" "aliases+=(tail 'chmod +x')" 'path[1,0]=(@ELSE@/bin)' 'cd @ELSE@' \
              '"tail"() { chmod +x $1 && $1 }' '\tail () { chmod +x $1 && $1 }' 'typeset -f tail' 'autoload tail' \
              'set -A path @ELSE@/bin' 'fpath=(@ELSE@ $fpath)' 'setopt aliases' 'emulate sh' 'IFS=/' 'PS4=x' \
              'NOTES=@ELSE@' 'mkdir -p @ELSE@/d' 'sleep 1 &'; do
  cmd <<C
$before
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: before the copy, a command that may set something up: ${before//@ELSE@/<folder>}"
done
# A program that writes the file before the copy is not read: it may leave something running
# that runs the file after the readers, put a stand in for a reader on the path, or write a
# payload file by an option of its own.
cmd <<'C'
S=@ELSE@; sed -n '1,29p' $S/m.sh | sed 's#a#b#' > $S/m2.sh; cat >> $S/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n $S/m2.sh && grep -c "" $S/m2.sh
C
runbash "$CMD"
refused "b09: a file a pipeline of programs wrote before the copy, cat adds to it, then bash -n and grep read it"
cmd <<'C'
S=@ELSE@; sed -n '1,29p' $S/m.sh | sed 's#a#b#' > $S/m2.sh; cat >> $S/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n $S/m2.sh && grep -c "" $S/m2.sh; grep -n 'case "$MT__SHARE_DIR" in' @DEV@/tests/a.sh
C
runbash "$CMD"
refused "on record: the same, then grep reads another file"
LATER='(sleep 1; sh @ELSE@/n.s?) >/dev/null 2>&1 &'
for before in "awk 'BEGIN{system(\"$LATER\")}'" "perl -e 'system(\"$LATER\")'" \
              "python3 -c 'import subprocess; subprocess.Popen(\"sleep 1; sh @ELSE@/n.s?\", shell=True)'" \
              "ruby -e 'spawn(\"sleep 1; sh @ELSE@/n.s?\")'" "nohup awk 'BEGIN{system(\"sleep 1; sh @ELSE@/n.s?\")}'" \
              'make -f @ELSE@/Makefile' "xargs -I{} sh -c {} <<< '$LATER'" 'cp /bin/sh @ELSE@/bin/tail' \
              'ln -s /bin/sh @ELSE@/bin/tail' 'install -m 755 /bin/sh @ELSE@/bin/tail' "sed -n 'w @ELSE@/bin/tail' /bin/sh" \
              'cp /bin/sh @ELSE@/bin/tail | cat' 'sleep 0' "sed -n '1,29p' @ELSE@/a.txt" \
              'sort -o @DEV@/payload/hooks/x.sh @DEV@/tests/a.sh' "sed -n 'w @DEV@/payload/hooks/x.sh' @DEV@/tests/a.sh" \
              'tar -xf @ELSE@/x.tar -C @DEV@/payload' 'curl -s -o @DEV@/payload/hooks/x.sh file:///etc/hosts' \
              'unzip -o @ELSE@/x.zip -d @DEV@/payload' 'xargs touch < @ELSE@/list.txt'; do
  cmd <<C
$before > @ELSE@/n.sh
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail @ELSE@/n.sh
C
  runbash "$CMD"
  before="${before//@ELSE@/<folder>}"
  refused "twin: the file written before the copy by a program the gate does not read: ${before//@DEV@/<checkout>}"
done
# Nor is a word the shell keeps for itself read: it may give a value to a name the shell reads.
for before in 'echo @ELSE@/bin | read path > @ELSE@/n.sh' 'printf -v PATH %s @ELSE@/bin > @ELSE@/n.sh' \
              'C=read; echo @ELSE@/bin | $C path > @ELSE@/n.sh' 'PATH=@ELSE@/bin ls > @ELSE@/n.sh' \
              'typeset -g path > @ELSE@/n.sh' 'command ls > @ELSE@/n.sh' 'print -v PATH @ELSE@/bin > @ELSE@/n.sh' \
              '"read" PATH < @ELSE@/a.txt > @ELSE@/n.sh' '$C > @ELSE@/n.sh'; do
  cmd <<C
$before
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: the file written before the copy by a word of the shell itself: ${before//@ELSE@/<folder>}"
done
cmd <<C
echo start > @ELSE@/n.sh
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.sh && grep -c '' @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: a file echo starts, a word of the shell itself, and cat adds to, then bash -n and grep"
cmd <<C
functions+=(bash 'chmod +x \$2 && \$2')
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: bash given another meaning before the copy, then bash -n"
cmd <<C
sed -n 1p @ELSE@/a.txt > @ELSE@/n.sh &
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: the command that writes the file before the copy put in the background"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
bash <<'B'
bash @ELSE@/n.sh
B
C
runbash "$CMD"
refused "twin: the file run from the body of a heredoc a shell is given"
cmd <<C
chmod +x @ELSE@/n.sh; cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: the file named before the copy by a command that is no redirect"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
echo done > @ELSE@/n.sh
C
runbash "$CMD"
refused "twin: the file written again after the copy, which only a redirect before the copy may do"
for defined in 'tail(){ sh "$2"; }' 'function tail { sh "$2"; }' 'hash -p /bin/sh tail' 'PATH=@ELSE@:$PATH' 'cat(){ sh; }'; do
  cmd <<C
$defined; cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -1 @ELSE@/n.sh
C
  runbash "$CMD"
  refused "twin: a reader that may be something else: ${defined//@ELSE@/<folder>}"
done
for copier in "./cat" "bin/cat" "/tmp/cat" "/usr/bin/tee" "/usr/bin/cat" "/usr/local/bin/cat" "command cat"; do
  case "$copier" in */tee) to="" ;; *) to=">>" ;; esac
  cmd <<C
$copier $to @ELSE@/n.md <<'EOF'
$RUNS
EOF
bash -n @ELSE@/n.md
C
  runbash "$CMD"
  refused "twin: a copy made by $copier is no copy by cat's full path"
done
cmd <<C
/bin/cat(){ sh; }; /bin/cat >> @ELSE@/n.md <<'EOF'
$RUNS
EOF
C
runbash "$CMD"
refused "twin: a function given the name /bin/cat"
cmd <<C
/bin/cat >> @ELSE@/n.md <<EOF
\$(echo x > @DEV@/payload/LESSONS.md)
EOF
C
runbash "$CMD"
refused "twin: a substitution in a body the shell expands still runs"
cmd <<C
/bin/cat >> @ELSE@/n.md <<'EOF' | sh
$RUNS
EOF
C
runbash "$CMD"
refused "twin: /bin/cat piped on to a shell"
cmd <<C
/bin/cat >> @DEV@/payload/hooks/x.sh <<'EOF'
some text
EOF
C
runbash "$CMD"
refused "twin: /bin/cat into a file of the checkout's payload"
says "twin: by the file it writes" "$FIX/dev/payload/hooks/x.sh"
cmd <<C
cat >> @DEV@/payload/LESSONS.md <<'EOF'
some text
EOF
tail -1 @DEV@/payload/LESSONS.md
C
runbash "$CMD"
refused "twin: cat into a payload file that is then read"
says "twin: by the file it writes" "$FIX/dev/payload/LESSONS.md"

echo "3. the expression of sed -i"

cmd <<'C'
sed -i '' 's#^src="$W/payload/hooks/t.sh"#src="$S8/trees/hd/payload/hooks/t.sh"#' @DEV@/tests/a.sh
C
A30="$CMD"
runbash "$A30"
allowed "a30: an expression that names a payload path under a value, the file edited elsewhere"
cmd <<'C'
cd @DEV@ && sed -i '' 's#sf_title="$(. "$ROOT/payload/hooks/lib/n.sh"#sf_title="$(. "$DIR/../payload/hooks/lib/n.sh"#' tests/a.sh && grep -n 'sf_title="' tests/a.sh && head -35 tests/a.sh | tail -11
C
runbash "$CMD" "$FIX/elsewhere"
allowed "after a cd, an expression holding a substitution's text, then two reads by readers"
cmd <<'C'
cd @ELSE@ && sed -i '' 's#^real=.*#real="${MA_REAL:-@DEV@/payload/hooks/lib/m.sh}"#; s#^log=.*#log="${MA_LOG:-@ELSE@/ma.log}"#' a.txt && head -5 a.txt
C
runbash "$CMD"
allowed "on record: two s commands in one expression, one naming a payload file written out in full"
cmd <<'C'
sed -i '' 's#bash "\$ROOT/payload/hooks/run-all-tests.sh" "\$FX/suites" 2>&1#bash "$HERE/run-all-tests.sh" "$FX/suites" 2>\&1#' @DEV@/tests/a.sh; head -212 @DEV@/tests/a.sh | tail -1
C
runbash "$CMD"
allowed "an expression holding a redirection's text, then a read by readers"
cmd <<'C'
cd @DEV@/tests && sed -i '' -e 's|^EXPECTED=20$|EXPECTED=22|' -e 's|^out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" 2>&1)"; rc=$?$|out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" "$ROOT/payload/mods/b/tests/p.ts" 2>\&1)"; rc=$?|' a.sh && grep -n "EXPECTED=\|casesPath" a.sh | cut -c1-220
C
runbash "$CMD"
allowed "on record: expressions given by -e, one holding a pipe, a semicolon and a substitution's text"
cmd <<'C'
cd @DEV@/tests && sed -i '' -e 's|^EXPECTED=20$|EXPECTED=22|' -e "s|^import { a, b } from 'node:fs'$|import { a, b, c } from 'node:fs'|" -e 's|^const R = await import(recordsPath)$|const R = await import(recordsPath)\
// The cases the world'"'"'s stand ins are held to.\
const F = await import(casesPath)|' -e 's|^out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" 2>&1)"; rc=$?$|out="$(node "$TMP/run.mjs" "$ROOT/payload/mods/b/hooks/records.ts" "$TMP" "$ROOT/payload/mods/b/tests/p.ts" 2>\&1)"; rc=$?|' a.sh && grep -n "EXPECTED=\|casesPath" a.sh | cut -c1-220
C
runbash "$CMD"
allowed "on record: the same beside an expression in double quotes the shell changes nothing in and one of three lines put together from pieces"
cmd <<'C'
cd @ELSE@ && sed -i '' 's|^cd @DEV@/payload/hooks|cd "${2:-@DEV@/payload/hooks}"|' a.txt && sed -i '' 's|^# \$1 = output folder.*|# $1 = output folder, $2 = the hooks folder.|' a.txt && cat a.txt
C
runbash "$CMD"
allowed "on record: two sed -i commands, then a read"
cmd <<'C'
sed -n -i '' -E 's#^(src)="$W/payload/hooks/t.sh"#\1="x"#gp' @DEV@/tests/a.sh @ELSE@/a.txt
C
runbash "$CMD"
allowed "with -n and -E, flags on the s command and two files"

echo "3a. its twins: every file sed edits is still judged"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the file after the expression is a payload file"
says "twin: by that file" "$FIX/dev/payload/hooks/x.sh"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the second file is a payload file"
says "twin: by that file" "$FIX/dev/payload/hooks/x.sh"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e 's#c#d#' @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the file after two -e expressions is a payload file"
cmd <<'C'
sed -i '' 's#a#b#' "$W/payload/hooks/x.sh"
C
runbash "$CMD"
refused "twin: the file is a payload path under a value"
says "twin: by that path" '$W/payload/hooks/x.sh'
cmd <<'C'
sed -i '' 's#a#b#' '$W/payload/hooks/x.sh'
C
runbash "$CMD"
refused "twin: the file is a payload path in single quotes"
cmd <<'C'
cd @DEV@ && sed -i '' 's#a#"$W/payload/b"#' payload/hooks/x.sh
C
runbash "$CMD" "$FIX/elsewhere"
refused "twin: the file is a payload path read from the folder a cd leaves"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' x.sh
C
runbash "$CMD" "$FIX/dev/payload/hooks"
refused "twin: the file is a bare name in a payload folder"
cmd <<'C'
sed -i '' 'payload/hooks/x.sh' tests/a.sh
C
runbash "$CMD"
refused "twin: a payload file where the expression stands, which a sed that takes no word after -i edits"
says "twin: by that file" "$FIX/dev/payload/hooks/x.sh"
cmd <<'C'
sed -i '' 's#x#/../payload/hooks/x.sh#' tests/a.sh
C
runbash "$CMD"
refused "twin: an expression that is also the name of a file under the checkout's payload"
says "twin: by the file that name is" "$FIX/dev/payload/hooks/x.sh#"
# A file of the sed is judged by the word payload in it, so the folder spelled in pieces is
# found only while the expression beside it is read. Every file, and the folder of a cd, is
# plain characters, bare or inside one pair of quotes.
for file in "@DEV@/'pay'load/hooks/x.sh" '@DEV@/pay""load/hooks/x.sh' '"@DEV@/pay"load/hooks/x.sh' '=x.sh' '@DEV@/^tests/hooks/x.sh'; do
  cmd <<C
sed -i '' 's#^src="\$W/payload/hooks/t.sh"#src="x"#' $file
C
  runbash "$CMD"
  refused "twin: a file of the sed the shell works out: ${file//@DEV@/<checkout>}"
done
cmd <<'C'
cd @DEV@/'pay'load/hooks && sed -i '' 's#^src="$W/payload/hooks/t.sh"#src="x"#' x.sh
C
runbash "$CMD"
refused "twin: a cd into the payload folder spelled in pieces, then the sed on a bare name"
cmd <<'C'
sed -i '' 's#^src="$W/payload/hooks/t.sh"#src="x"#' "@DEV@/tests/a.sh"
C
runbash "$CMD"
allowed "a file of the sed written out inside one pair of double quotes"
cmd <<'C'
cd "$D" && sed -i '' 's#a#x/payload/b#' tests/a.sh
C
runbash "$CMD"
refused "twin: an expression read as a file from a folder only the shell knows"

echo "3b. its twins: an expression that can write or run, and a sed that may be something else"
for expr in 'w payload/hooks/x.sh' 's#a#b#w payload/hooks/x.sh' 's#a#b#;w payload/hooks/x.sh' 's#a#echo x > payload/hooks/x.sh#e' \
            '1w payload/hooks/x.sh' '/a/s#a#"$W/payload/b"#' 's#[#]#"$W/payload/b"#' '1d;s#a#"$W/payload/b"#' \
            'e echo x > payload/hooks/x.sh' 'r payload/hooks/x.sh' '$!N;s#a#"$W/payload/b"#' 's#a#"$W/payload/b"#M'; do
  runbash "sed -i '' '$expr' $FIX/dev/tests/a.sh"
  refused "twin: the expression $expr"
done
# A delimiter of more than one byte is several characters to a sed that reads bytes, so where
# the s command ends is then not known.
D1=$'\xc2\xa7'; D2=$'\xc2\xa9'
runbash "sed -i '' 's${D1}a${D2}b${D2}w $FIX/dev/payload/hooks/x.sh${D1}c${D1}' $FIX/dev/tests/a.sh"
refused "twin: an s command whose delimiter is a character of two bytes, with a w and a payload file behind another such character"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#
w payload/hooks/x.sh' @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression of two lines, the second a write"
cmd <<'C'
sed -i '' "s#a#$W/payload/b#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression in double quotes, which the shell fills in"
cmd <<'C'
sed -i '' 's#a#'"$W"'/payload/b#' @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression put together from quoted pieces and a value"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "s#c#$D#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: beside an expression in double quotes that holds a value, no expression of the command is text"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "s#c#$(echo d)$|#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: the same where it holds a substitution"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "s#c#${D}$|#" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: the same where it holds a value in braces"
cmd <<'C'
sed -i '' -e 's#a#"$W/payload/b"#' -e "w payload/hooks/x.sh" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression in double quotes that writes a payload file, beside one that is text"
cmd <<'C'
sed -i '' -e 's#a#b$|#' -e "s#c#d$|#;w $FIX/dev/payload/hooks/x.sh" @DEV@/tests/a.sh
C
runbash "$CMD"
refused "twin: an expression in double quotes is never text itself, so the file its w names under a value is read"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh -e 'w payload/hooks/x.sh'
C
runbash "$CMD"
refused "twin: a second expression after the file, which one sed reads as the only expression"
for form in "sed -i" "sed -i.bak" "sed -i -e" "sed -i '' -f" "sed -i '' --" "sed -i '' -s" \
            "/usr/bin/sed -i ''" "sudo sed -i ''" "env sed -i ''" "command sed -i ''" "X=1 sed -i ''" "xargs sed -i ''"; do
  runbash "$form 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh"
  refused "twin: the form $form keeps the old reading"
done
for after in "-e 'p'" "-f s.sed" "--expression=p" "''" "-n" "-s" "&" "& wait" "| cat" "| tee /dev/null"; do
  runbash "sed -i '' 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh $after"
  refused "twin: sed -i with $after after its file keeps the old reading"
done
for before in 'echo x |' 'cat /dev/null |' 'echo $(date) |' 'echo x | cat |' 'echo x |&' '( echo x ) |' '{ echo x; } |'; do
  runbash "$before sed -i '' 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh"
  refused "twin: sed -i with $before in front of it keeps the old reading"
done
for defined in 'sed(){ sh -c "$3"; }' 'function sed { sh -c "$3"; }' 'hash -p /bin/sh sed' 'PATH=@ELSE@:$PATH' \
               'eval "$X"' '. @ELSE@/defs.sh' 'source @ELSE@/defs.sh'; do
  cmd <<C
$defined; sed -i '' 's#a#"\$W/payload/b"#' @DEV@/tests/a.sh
C
  runbash "$CMD"
  refused "twin: a sed that may be something else: ${defined//@ELSE@/<folder>}"
done
# Before the sed, nothing but a cd and another sed -i of this kind: any other command may give
# sed another meaning, in a spelling no list of them would hold.
for before in "functions+=(sed 'p=\${3#*,*,}; echo hi > \${p%,}')" '"sed"() { p=${3#*,*,}; echo hi > ${p%,} }' \
              '\sed () { p=${3#*,*,}; echo hi > ${p%,} }' 'aliases+=(sed @ELSE@/bin/mysed)' 'path[1,0]=(@ELSE@/bin)' \
              'typeset -f sed' 'autoload sed' 'set -A path @ELSE@/bin' 'fpath=(@ELSE@ $fpath)' 'W=@ELSE@' 'echo x' \
              'mkdir -p @ELSE@/d' 'sleep 1 &'; do
  cmd <<C
$before
sed -i '' 's#a#"\$W/payload/b"#' @DEV@/tests/a.sh
C
  runbash "$CMD"
  refused "twin: before the sed, a command that may set something up: ${before//@ELSE@/<folder>}"
done
for joined in 'echo x &&' 'echo x ;' 'echo x ||' 'true &'; do
  runbash "$joined sed -i '' 's#a#\"\$W/payload/b\"#' $FIX/dev/tests/a.sh"
  refused "twin: sed -i with $joined in front of it keeps the old reading"
done
# After the sed, nothing but a reader, a plain copy and another sed -i of this kind: a write the
# gate does not read when it stands alone was refused beside the expression, and stays refused.
for after in 'sort -o @DEV@/payload/hooks/x.sh @DEV@/tests/a.sh' 'curl -s -o @DEV@/payload/hooks/x.sh file:///etc/hosts' \
             "sed -n 'w @DEV@/payload/hooks/x.sh' @DEV@/tests/a.sh" 'tar -xf @ELSE@/x.tar -C @DEV@/payload' \
             'unzip -o @ELSE@/x.zip -d @DEV@/payload' 'xargs touch < @ELSE@/list.txt' 'sed -n 2p @DEV@/tests/a.sh' \
             'echo done' 'sh @DEV@/tests/a.sh' 'grep -c x @DEV@/tests/a.sh | sh' 'wc -l $PWD[x]'; do
  cmd <<C
sed -i '' 's#a#"\$W/payload/b"#' @DEV@/tests/a.sh; $after
C
  runbash "$CMD"
  after="${after//@ELSE@/<folder>}"
  refused "twin: after the sed, a command that is no reader: ${after//@DEV@/<checkout>}"
done
cmd <<'C'
cd @DEV@ && sed -i '' 's#sf_title="$(. "$ROOT/payload/hooks/lib/n.sh"#sf_title="x"#' tests/a.sh && grep -n 'sf_title="' tests/a.sh && sed -n 25,35p tests/a.sh
C
runbash "$CMD" "$FIX/elsewhere"
refused "on record: after a cd, an expression holding a substitution's text, then grep and a sed -n that prints"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh && grep -c x @DEV@/tests/a.sh | cat; wc -l @DEV@/tests/a.sh
C
runbash "$CMD"
allowed "the sed, then a pipeline of readers and a reader"
cmd <<'C'
( sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh )
C
runbash "$CMD"
refused "twin: sed -i in brackets"
cmd <<'C'
x=$(sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh)
C
runbash "$CMD"
refused "twin: sed -i in a substitution"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh | sh
C
runbash "$CMD"
refused "twin: sed -i piped on to a shell"
cmd <<'C'
bash -c "sed -i '' 's#a#\$W/payload/b#' @DEV@/tests/a.sh"
C
runbash "$CMD"
refused "twin: sed -i inside a string handed to a shell"
cmd <<'C'
sed -i '' 's#a#"$W/payload/b"#' @DEV@/tests/a.sh > "$W/payload/out"
C
runbash "$CMD"
refused "twin: sed -i with its output sent to a payload path under a value"
cmd <<'C'
sed 's#a#b#' @DEV@/tests/a.sh > "$W/payload/hooks/x.sh"
C
runbash "$CMD"
refused "twin: a sed that edits nothing in place, its output sent to a payload path under a value"

echo "3c. a reader or a plain copy between two sed -i of this kind (claude-config#5390)"

# A builder's worktree inside the checkout, on a branch of its own: the daemon never writes
# there. The session stands in the checkout, as a builder's does. Each git command is written
# out, so a gate reading this suite before it runs can see that none of them pushes.
WT="$FIX/dev/.claude/worktrees/fix-x"
git -C "$FIX/dev" symbolic-ref HEAD refs/heads/main
git -C "$FIX/dev" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m seed 2>/dev/null
git -C "$FIX/dev" worktree add -q -b a-builder-branch "$WT" 2>/dev/null
[ -e "$WT/.git" ] || not_run "the fixture worktree could not be made"
mkdir -p "$WT/payload/hooks" "$FIX/elsewhere/bin" "$FIX/elsewhere/src"
: > "$WT/claude-sync"
: > "$WT/payload/hooks/x.sh"
: > "$FIX/elsewhere/bin/sed"
: > "$FIX/elsewhere/src/sed"
: > "$FIX/elsewhere/plain.sh"
ln -s "$FIX/elsewhere/bin/sed" "$FIX/elsewhere/tool"
ln -s "$FIX/elsewhere/bin" "$FIX/elsewhere/tools"
ln -s "$FIX/dev/payload/hooks" "$FIX/elsewhere/tolink"
[ -L "$FIX/elsewhere/tool" ] && [ -L "$FIX/elsewhere/tools" ] && [ -L "$FIX/elsewhere/tolink" ] || not_run "the fixture links could not be made"
# A command of this section: @WT@ is the worktree's payload file, @STAR@ a sed -i of this kind
# whose expression holds a star with a blank on each side. Read as words, that star is a
# pattern, and in the checkout it matches the payload folder.
STAR="sed -i '' 's/asked\\[name\\] \\* 100 <= words/asked[name] * 1000000 <= words/' $WT/payload/hooks/x.sh"
cmd3(){ cmd; CMD="${CMD//@STAR@/$STAR}"; CMD="${CMD//@WT@/$WT/payload/hooks/x.sh}"; CMD="${CMD//@WTDIR@/$WT}"; }
by_the_star(){ refused "$1"; says "$1: by the star of the expression" "REFUSED a write to $FIX/dev/payload."; }

runbash "echo x > $WT/payload/hooks/x.sh"
allowed "control: a redirect into the worktree's payload is let through"
runbash "$STAR"
allowed "control: the sed -i alone is let through, by the row as it was"
runbash "sed -i '' 's/a/b/' $WT/payload/hooks/* $FIX/dev/*"
by_the_star "control: a star the shell does fill in, in the checkout, is refused"

cmd3 <<'C'
sed -i '' 's/\[ "\$pass" -ge 9 \] || check "the comparison checked its rows" "only \$pass checks passed, of the 9 the suite makes"/[ "$pass" -ge 11 ] || check "the comparison checked its rows" "only $pass checks passed, of the 11 the suite makes"/' @WT@ && grep -n "ge 11" @WT@ && cp @WT@ @ELSE@/suite-good.sh && @STAR@ && grep -c 1000000 @WT@
C
runbash "$CMD"
allowed "on record: two sed -i in a worktree, a grep and a copy to a scratch folder between them, run from the checkout"
runbash "$CMD" "$WT"
allowed "the same call run from the worktree"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -n b @WT@ && @STAR@
C
runbash "$CMD"
allowed "a sed -i, a reader, then a sed -i of this kind"
cmd3 <<'C'
@STAR@ && cp @WT@ @ELSE@/suite-good.sh
C
runbash "$CMD"
allowed "a sed -i of this kind, then a copy of the file to a scratch folder"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@; cp "@WT@" '@ELSE@/suite-good.sh'
@STAR@ && grep -c b @WT@ | cat
C
runbash "$CMD"
allowed "the same joined by a semicolon and a line break, each word of the copy in one pair of quotes"
cmd3 <<'C'
@STAR@ && cp @WT@ @ELSE@/plain.sh
C
runbash "$CMD"
allowed "a sed -i of this kind, then a copy onto a file already there that has one name"

echo "3d. its twins: every write of such a call is still judged"
cmd3 <<'C'
@STAR@ && cp @WT@ @DEV@/payload/hooks/n.sh
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload"
says "twin: the copy goes into the checkout's payload: by the file it writes" "REFUSED a write to $FIX/dev/payload/hooks/n.sh"
cmd3 <<'C'
@STAR@ && cp @WT@ @DEV@/payload/hooks
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload folder, named as a folder"
cmd3 <<'C'
@STAR@ && cp @WT@ @ELSE@/tolink/n.sh
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload through a link to its folder"
cmd3 <<'C'
@STAR@ && cp @WT@ @WTDIR@/../../../payload/hooks/n.sh
C
runbash "$CMD"
refused "twin: the copy goes into the checkout's payload by two dots from the worktree"
says "twin: the copy goes into the checkout's payload by two dots from the worktree: by the file it writes" "REFUSED a write to $FIX/dev/payload/hooks/n.sh"
cmd3 <<'C'
@STAR@ && cp @DEV@/payload/hooks/x.sh @ELSE@/suite-good.sh
C
runbash "$CMD"
refused "twin: the copy names a file of the checkout's payload, as a copy alone does"
cmd3 <<'C'
sed -i '' 's/a * b/c/' @DEV@/payload/hooks/x.sh && cp @WT@ @ELSE@/suite-good.sh
C
runbash "$CMD"
refused "twin: the sed -i edits a file of the checkout's payload, a copy after it"
says "twin: the sed -i edits a file of the checkout's payload: by that file" "REFUSED a write to $FIX/dev/payload/hooks/x.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -n b @WT@ && cp @WT@ @ELSE@/suite-good.sh && sed -i '' 's/a * b/c/' @DEV@/payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the second sed -i edits a file of the checkout's payload, after a reader and a copy"
says "twin: the second sed -i edits a file of the checkout's payload: by that file" "REFUSED a write to $FIX/dev/payload/hooks/x.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/suite-good.sh && sed -i '' 's/a * b/c/' payload/hooks/x.sh
C
runbash "$CMD"
refused "twin: the second sed -i edits a payload file by a relative name, run from the checkout"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/suite-good.sh && cd @DEV@ && sed -i '' 's/a * b/c/' payload/hooks/x.sh
C
runbash "$CMD" "$WT"
refused "twin: the same behind a cd to the checkout, run from the worktree"
cmd3 <<'C'
sed -i '' 's#x#/../payload/hooks/x.sh#' tests/a.sh && cp @WT@ @ELSE@/suite-good.sh
C
runbash "$CMD"
refused "twin: an expression that is also the name of a payload file, a copy after it"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/suite-good.sh && sed -i '' 'w payload/hooks/x.sh' @WT@
C
runbash "$CMD"
refused "twin: after a copy, a sed -i whose expression writes a payload file"

echo "3e. its twins: a copy that is not two full paths written out, or that may give a program another meaning"
# A copy into a folder lands under the name of its source, a name the second place does not
# spell. Here that name is, in one folder, a link to a file named sed, and in the worktree a
# link to a payload file of the checkout and a second name of one. Made here and not with the
# fixture above, so the controls of 3c read the worktree as it was.
mkdir -p "$FIX/elsewhere/into"
: > "$FIX/elsewhere/src/second.sh"
: > "$FIX/dev/payload/hooks/landed.sh"
ln -s "$FIX/elsewhere/bin/sed" "$FIX/elsewhere/into/plain.sh"
ln -s "$FIX/dev/payload/hooks/landed.sh" "$WT/payload/hooks/plain.sh"
ln "$FIX/dev/payload/hooks/landed.sh" "$WT/payload/hooks/second.sh"
[ -L "$FIX/elsewhere/into/plain.sh" ] && [ -L "$WT/payload/hooks/plain.sh" ] \
  && [ "$WT/payload/hooks/second.sh" -ef "$FIX/dev/payload/hooks/landed.sh" ] || not_run "the fixture links and the second name could not be made"
for copy in "cp @ELSE@/plain.sh @ELSE@/into" "cp @ELSE@/plain.sh @ELSE@/into/" "cp @ELSE@/plain.sh @ELSE@/nofolder/" \
            "cp @ELSE@/plain.sh @ELSE@/tools" "cp @ELSE@/plain.sh @WTDIR@/payload/hooks" "cp @ELSE@/src/second.sh @WTDIR@/payload/hooks" \
            "cp -p @WT@ @ELSE@/g.sh" "cp -R @WT@ @ELSE@/g.sh" "cp -f @WT@ @ELSE@/g.sh" "cp @WT@ @ELSE@/plain.sh @ELSE@/bin" \
            "cp @WT@" "cp @WT@ g.sh" "cp .claude/worktrees/fix-x/payload/hooks/x.sh @ELSE@/g.sh" 'cp @WT@ $S/g.sh' \
            "cp @WT@ ~/g.sh" "cp @WT@ @ELSE@/g*.sh" "cp @WT@ @ELSE@/'g'.sh" 'cp @WT@ @ELSE@/g\ .sh' "cp @WT@ @ELSE@/{g,h}.sh" \
            "cp @WT@ =g" "/bin/cp @WT@ @ELSE@/g.sh" "command cp @WT@ @ELSE@/g.sh" "X=1 cp @WT@ @ELSE@/g.sh" \
            "sudo cp @WT@ @ELSE@/g.sh" '\cp @WT@ @ELSE@/g.sh' "cp @WT@ @ELSE@/g.sh 2>/dev/null" "cp @WT@ @ELSE@/g.sh > @ELSE@/out" \
            "cp @WT@ @ELSE@/g.sh | cat" "cp @WT@ @ELSE@/g.sh &" "( cp @WT@ @ELSE@/g.sh )" "{ cp @WT@ @ELSE@/g.sh; }" \
            'cp @WT@ @ELSE@/g.sh$(true)' "mv @WT@ @ELSE@/g.sh" "ln @WT@ @ELSE@/g.sh" "install @WT@ @ELSE@/g.sh" \
            "rsync @WT@ @ELSE@/g.sh" "ditto @WT@ @ELSE@/g.sh" "cp @ELSE@/plain.sh @ELSE@/bin/sed" "cp @ELSE@/plain.sh @ELSE@/bin/SED" \
            "cp @ELSE@/plain.sh @ELSE@/bin/grep" "cp @ELSE@/plain.sh @ELSE@/bin/cp" "cp @ELSE@/plain.sh @ELSE@/bin/cd" \
            "cp @ELSE@/plain.sh @ELSE@/bin/wc" "cp @ELSE@/src/sed @ELSE@/bin" "cp @ELSE@/src/sed/ @ELSE@/bin" \
            "cp @ELSE@/plain.sh @ELSE@/tool" "cp @ELSE@/plain.sh @ELSE@/tools/sed" "cp @ELSE@/plain.sh @ELSE@/bin/sed/"; do
  cmd3 <<C
sed -i '' 's/a/b/' @WT@ && $copy && @STAR@
C
  runbash "$CMD"
  copy="${copy//@ELSE@/<folder>}"
  copy="${copy//@WTDIR@/<worktree>}"
  by_the_star "twin: between two sed -i, ${copy//@WT@/<worktree file>}"
done
for joined in '||' '|' '|&' '&'; do
  cmd3 <<C
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/g.sh $joined @STAR@
C
  runbash "$CMD"
  refused "twin: the copy joined to the sed -i after it by $joined"
done
cmd3 <<'C'
grep -c b @WT@ | cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: a copy that a reader is piped into, before the first sed -i"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -c b @WT@ | cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: a copy that a reader is piped into"
cmd3 <<'C'
cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: a copy before the first sed -i"
cmd3 <<'C'
grep -n b @WT@ && @STAR@
C
runbash "$CMD"
by_the_star "twin: a reader before the first sed -i"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && echo done && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a command that is no reader and no copy"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && bash -n @WT@ && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a bash -n"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -c b @WT@ | sh && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a reader piped on to a shell"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -c b @WT@ > @ELSE@/out && @STAR@
C
runbash "$CMD"
by_the_star "twin: between two sed -i, a reader with its output sent to a file"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && grep -n b @WT@ | @STAR@
C
runbash "$CMD"
by_the_star "twin: the second sed -i with a reader piped into it"

echo "4. the table, asked of the gate as it runs"

# A copy of the gate with one row of its table taken out, or with one line of a row's reading
# changed, beside the same lib folder. A copy that did not come out changed in exactly the place
# asked for proves nothing, so that is checked first.
G4="$FIX/gates"
variant(){ # variant <name> drop <kind of the row to take out>, or: variant <name> swap <text> <text to put in its place> [<text> <text>]
  mkdir -p "$G4/$1"
  ln -s "$DIR/lib" "$G4/$1/lib"
  python3 -c '
import sys
gate, copy, how = sys.argv[1:4]
s = open(gate).read()
if how == "drop":
    old = sys.argv[4]
    t = "".join(l for l in s.splitlines(True) if not l.startswith("    {\"kind\": \"" + old + "\","))
    changed = s.count("\n") - t.count("\n") == 1
else:
    t, changed = s, len(sys.argv) >= 6 and len(sys.argv) % 2 == 0
    for old, new in zip(sys.argv[4::2], sys.argv[5::2]):
        changed = changed and t.count(old) == 1 and old != new
        t = t.replace(old, new, 1)
open(copy, "w").write(t)
sys.exit(0 if changed else 1)
' "$HOOK" "$G4/$1/payload-write-gate.sh" "${@:2}" 2>/dev/null \
    || not_run "the copy of the gate named $1 did not come out changed in each place asked for"
}
variant no-file-script drop "file script string"
variant no-copied-read drop "copied and read"
variant no-parsed drop "parsed only"
variant no-sed drop "sed expression"

cmd <<C
/bin/cat >> @DEV@/tests/a.sh <<'EOF'
$NOTE
EOF
C
B06="$CMD"
cmd <<'C'
S=@ELSE@; sed -n '1,29p' $S/m.sh | sed 's#a#b#' > $S/m2.sh; cat >> $S/m2.sh <<'EOF'
cp "$ROOT/payload/hooks/t.sh" "$SUITE"
EOF
bash -n $S/m2.sh && grep -c "" $S/m2.sh
C
B09="$CMD"
GATE="$G4/no-file-script/payload-write-gate.sh"
runbash "$(filed "$B10")"
refused "with the file script string row out, b10 is read as it was"
runbash "$B06"
allowed "and b06 still passes, by its own row"
runbash "$A30"
allowed "and a30 still passes, by its own row"
GATE="$G4/no-copied-read/payload-write-gate.sh"
runbash "$B06"
refused "with the copied and read row out, b06 is read as shell again"
runbash "$(filed "$B10")"
allowed "and b10 still passes, by its own row"
GATE="$G4/no-parsed/payload-write-gate.sh"
runbash "$B09"
refused "with the parsed only row out, b09 is read as a file bash runs again"
runbash "$B06"
allowed "and b06 still passes, by its own row"
GATE="$G4/no-sed/payload-write-gate.sh"
runbash "$A30"
refused "with the sed expression row out, a30 is read as a file sed edits again"
runbash "$B06"
allowed "and b06 still passes, by its own row"
unset GATE

echo "4a. a draft of each row that asks less lets a twin through, so each twin can fail"
variant draft-unplaced swap "FILE_SCRIPTS.append(spans[0])" "pass"
GATE="$G4/draft-unplaced/payload-write-gate.sh"
runbash "$(filed "$MADE")"
allowed "a draft that does not read the places the file makes lets through the place joined from words"
variant draft-any-follower swap "kind = names_reader(words)" "kind = \"reads\""
GATE="$G4/draft-any-follower/payload-write-gate.sh"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
perl @ELSE@/n.sh
C
runbash "$CMD"
allowed "a draft that takes any command for a reader lets through the file run by perl"
variant draft-any-script swap "if not only_substitutes(value):" "if not value:"
GATE="$G4/draft-any-script/payload-write-gate.sh"
runbash "sed -i '' 'w payload/hooks/x.sh' $FIX/dev/tests/a.sh"
allowed "a draft that asks nothing of the expression lets through a w command into payload"
variant draft-unjudged swap "SED_WORDS.add(value)" "pass"
GATE="$G4/draft-unjudged/payload-write-gate.sh"
runbash "sed -i '' 's#x#/../payload/hooks/x.sh#' tests/a.sh"
allowed "a draft that does not judge the expression as a file lets through one that names a payload file"
variant draft-copy-any-place swap 'if not w.startswith("/"):' 'if not w:'
GATE="$G4/draft-copy-any-place/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ g.sh && @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy to a relative place lets through the copy to g.sh"
variant draft-copy-any-name swap ' or n.casefold() in TAKEN_AT_THEIR_WORD for n in names' ' for n in names'
GATE="$G4/draft-copy-any-name/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/bin/sed && @STAR@
C
runbash "$CMD"
allowed "a draft that asks nothing of the names of a copy lets through a copy to a file named sed"
variant draft-copy-as-spelled swap 'os.path.basename(os.path.realpath(w)))' 'os.path.basename(w.rstrip("/")))'
GATE="$G4/draft-copy-as-spelled/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/tool && @STAR@
C
runbash "$CMD"
allowed "a draft that reads a place of a copy by its spelling alone lets through a copy to a link to a file named sed"
variant draft-copy-joined swap ' or p["how"] not in ("&&", ";", "\n", "end"):' ':'
GATE="$G4/draft-copy-joined/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @WT@ @ELSE@/g.sh & @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy however it is joined lets through one sent to the background"
variant draft-aside-first swap '(of_this_kind and q["start"] > of_this_kind[0]["start"] and set_aside(q))' 'set_aside(q)' \
                               'if q["start"] < first or not set_aside(q):' 'if not set_aside(q):'
GATE="$G4/draft-aside-first/payload-write-gate.sh"
cmd3 <<'C'
cp @WT@ @ELSE@/g.sh && @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy before the first sed -i lets it through"
cmd3 <<'C'
grep -n b @WT@ && @STAR@
C
runbash "$CMD"
allowed "and a reader before the first sed -i"
variant draft-copy-into-folder swap 'return not (w.endswith("/") or os.path.isdir(w))' 'return not w.endswith("/")'
GATE="$G4/draft-copy-into-folder/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/into && @STAR@
C
runbash "$CMD"
allowed "a draft that takes a copy into a folder lets through one that lands there on a link to a file named sed"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @WTDIR@/payload/hooks && @STAR@
C
runbash "$CMD"
allowed "and one that lands in the worktree on a link to a payload file of the checkout"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/src/second.sh @WTDIR@/payload/hooks && @STAR@
C
runbash "$CMD"
allowed "and one that lands in the worktree on a second name of a payload file of the checkout"
variant draft-copy-spelled-folder swap 'return not (w.endswith("/") or os.path.isdir(w))' 'return not os.path.isdir(w)'
GATE="$G4/draft-copy-spelled-folder/payload-write-gate.sh"
cmd3 <<'C'
sed -i '' 's/a/b/' @WT@ && cp @ELSE@/plain.sh @ELSE@/nofolder/ && @STAR@
C
runbash "$CMD"
allowed "a draft that asks only whether a folder is there lets through a copy to a place spelled as a folder"
unset GATE

echo "4b. each condition another reading also refuses, asked alone (claude-config#5288)"
# Four conditions of rows 2 and 3 refuse only commands another reading of the gate refuses as well,
# so taking one out of the gate as it is changes no answer. Each is asked of a copy with that other
# reading taken out, where the condition is all that refuses the command, and of a copy with the
# condition taken out too, where the command must pass: if it does not, something else refuses it
# as well and the row no longer measures its condition.
ANY_READER=('kind = names_reader(words)' 'kind = "reads"')
NO_COMPOUND=('if any(p["how"] == "case" or COMPOUND.match' 'if False and any(p["how"] == "case" or COMPOUND.match')
ARROWS_IN_WORDS=('READER_WORD_RUNS = re.compile(r"[`();&|<>]|' 'READER_WORD_RUNS = re.compile(r"[`();&|]|')
NO_REDIRECTION=('isinstance(w, _sw.Redirection) or ("$" in w' 'False or ("$" in w')
# The shared reader stands in for one that does not see inside a substitution.
NO_INNER=($'_sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans)\n        # The shell works out'
          $'_sw.commands(cmd, heredocs=heredocs, parts=parts, spans=spans)\n        parts[:] = [dict(p, inner=[]) for p in parts if p["scope"] == (0,)]\n        # The shell works out')
NO_SUBSTITUTION=('READER_WORD_RUNS = re.compile(r"[`();&|<>]|' 'READER_WORD_RUNS = re.compile(r"[;&|<>]|')
FILLED_IN_AS_WRITTEN=('if j < 0 or NOT_AS_WRITTEN.search(text[i + 1:j]):' 'if j < 0:')
NOT_SINGLE=('if not single or CONTROL.search(value):' 'if CONTROL.search(value):')
variant lone-compound swap "${ANY_READER[@]}"
variant no-compound swap "${ANY_READER[@]}" "${NO_COMPOUND[@]}"
variant lone-redirection swap "${ARROWS_IN_WORDS[@]}"
variant no-redirection swap "${ARROWS_IN_WORDS[@]}" "${NO_REDIRECTION[@]}"
variant lone-substitution swap "${NO_INNER[@]}"
variant no-substitution swap "${NO_INNER[@]}" "${NO_SUBSTITUTION[@]}"
variant lone-single swap "${FILLED_IN_AS_WRITTEN[@]}"
variant no-single swap "${FILLED_IN_AS_WRITTEN[@]}" "${NOT_SINGLE[@]}"
alone(){ # alone <condition> <what is refused>: CMD asked of lone-<condition> and of no-<condition>
  GATE="$G4/lone-$1/payload-write-gate.sh"
  runbash "$CMD"
  refused "$2"
  GATE="$G4/no-$1/payload-write-gate.sh"
  runbash "$CMD"
  allowed "and with that condition out too it passes, so nothing else refuses it: $2"
  unset GATE
}
for line in 'for i in 1 2; do tail -3 @ELSE@/n.sh; done' 'if true; then tail -3 @ELSE@/n.sh; fi'; do
  cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
$line
C
  alone compound "with any command taken for a reader, a reader in a loop or a test: ${line//@ELSE@/<folder>}"
done
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -3 @ELSE@/n.sh >> ~/.zshrc
C
alone redirection "with < and > let into a reader's words, a reader whose output goes to a file zsh runs at start"
cmd <<C
cat >> @ELSE@/n.sh <<'EOF'
$RUNS
EOF
tail -3 @ELSE@/n.sh
head -\`echo 1\` @ELSE@/a.txt
C
alone substitution "with no command seen inside a substitution, a reader whose words hold one in backquotes"
cmd <<'C'
sed -i '' "s#a#$W/payload/b#" @DEV@/tests/a.sh
C
alone single "with what the shell fills in inside double quotes read as written, an expression in double quotes"

echo "5. what passed before still passes"
cmd <<C
cat > @DEV@/tests/a.sh <<'EOF'
mkdir -p "\$FIX/dev/payload/hooks"
$RUNS
EOF
C
runbash "$CMD"
allowed "a20: a body cat copies, its file named nowhere else (#2722)"
runbash "printf '%s\\n' 'a finding:"$'\n'"> payload/hooks/x.sh is read' >> $FIX/elsewhere/notes.md"
allowed "a36: text printed in single quotes (#3152)"
runbash "sed -i '' 's#a#b#' $FIX/dev/tests/a.sh"
allowed "a sed -i whose expression names no payload path"
runbash "sed -n '1,5p' $FIX/dev/payload/hooks/x.sh"
allowed "a sed that only reads a payload file"
body <<'PY'
p='tests/a.sh'
s=open(p).read()
new="""  mkskill "$RA/payload/skills/$1/SKILL.md" "$2"
"""
open(p,'w').write(s+new)
PY
runbash "$(printf 'cd %s && python3 - <<\x27EOF\x27\n%s\nEOF' "$FIX/dev" "$BODY")"
allowed "a10: the inline script of the script string row (#5081)"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
