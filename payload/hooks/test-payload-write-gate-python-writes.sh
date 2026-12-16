#!/usr/bin/env bash
# Tests for the payload write gate reading how an inline Python script opens a file to write and
# where (claude-config#5169, #5150).
#
# The gate asked whether a script writes with a pattern that needed a comma and then a quote before
# the mode, so Path(p).open('w'), open(p, mode='w') and open(f(x), 'w') were scripts that write
# nothing. And it read where a script writes from its quoted words alone, so a path put together
# in one expression (os.path.join, a +, an f string, a value from the environment) and a path
# inside a longer string (a name with a space, a list of paths) were read by nothing.
#
# What this suite holds:
#   1. the two forms #5169 names, and the other ways Python opens a file to write, beside twins;
#   2. every mode open() accepts, the ones that write refused and the ones that read let through;
#   3. the 11 cases measured for #5169;
#   4. the two probes of #5150, and the other ways one expression makes a path, beside twins;
#   5. a payload path inside a longer string, read only where the places are not written out;
#   6. each way a script is handed to python, judged in the folder it runs in;
#   7. a script Python cannot read;
#   8. a place with a piece only the run knows: refused where a payload word follows the piece,
#      judged by its known part and where that lands where the piece follows every payload word;
#   9. a made place that names no payload folder, judged by where it really is alone;
#  10. a flag of os.open, a write only beside a call to open(;
#  11. what the first reading of made places left unread, and its limit;
#  12. a place handed to open( by name, a script that moves to another folder or has a cwd of
#      its own, and a piece spelled as a value of the shell;
#  13. drafts of the gate, one line changed, that these rows catch: one that lets through what
#      was refused before this change, and one that refuses a twin.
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
  echo "test-payload-write-gate-python-writes: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

# A failed mktemp must stop the suite: an empty FIX would make the EXIT trap remove the folder it ran in.
FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-pywrites.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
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
' "$1" "${2:-$FIX/dev}" "$SID" | env PATH="${GATE_PATH:-$PATH}" SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "${GATE:-$HOOK}" 2>&1)"; RC=$?
}
# GATE_PATH, when set, is the PATH the gate alone is run with: which python3 it finds.
GATE_PATH=""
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


# A script of one line, or a body read from a heredoc, each handed to python3 from the checkout.
script(){ runbash "$(inline "$1" "${2:-}")" "${3:-$FIX/dev}"; }

echo "1. #5169: the two forms the issue names, each beside twins that stay allowed"

script "from pathlib import Path"$'\n'"Path('payload/hooks/x.sh').open('w').write('x')"
refused "f1: Path(p).open('w') of a payload file"
says "f1: by that file" "$FIX/dev/payload/hooks/x.sh"
script "open('payload/hooks/x.sh', mode='w').write('x')"
refused "f2: open(p, mode='w') of a payload file"
says "f2: by that file" "$FIX/dev/payload/hooks/x.sh"
script "from pathlib import Path"$'\n'"Path('tests/a.sh').open('w').write('x')"
allowed "twin f1: the same call writing outside payload"
script "open('tests/a.sh', mode='w').write('x')"
allowed "twin f2: the same call writing outside payload"
script "from pathlib import Path"$'\n'"print(len(Path('payload/hooks/x.sh').open('r').read()))"
allowed "twin f1: the same call only reading the payload file"
script "print(len(open('payload/hooks/x.sh', mode='r').read()))"
allowed "twin f2: the same call only reading the payload file"
script "from pathlib import Path"$'\n'"print(len(Path('payload/hooks/x.sh').open().read()))"
allowed "twin f1: .open() with no mode reads"
script "print(len(open('payload/hooks/x.sh', encoding='utf-8').read()))"
allowed "twin f2: open( with a word that is no mode reads"

while IFS= read -r line; do
  [ -n "$line" ] || continue
  script "import io, os"$'\n'"from pathlib import Path"$'\n'"m = 'w'"$'\n'"$line"
  refused "a way to open for writing: $line"
done <<'OPENS'
Path('payload/hooks/x.sh').open(mode='w').write('x')
Path('payload/hooks/x.sh').open("a").write('x')
open(file='payload/hooks/x.sh', mode='w').write('x')
open('payload/hooks/x.sh', mode = "wb").write(b'x')
open('payload/hooks/x.sh', buffering=1, mode='w').write('x')
io.open('payload/hooks/x.sh', mode='w').write('x')
open(str('payload/hooks/x.sh'), 'w').write('x')
open(os.path.abspath('payload/hooks/x.sh'), 'w').write('x')
open('payload/hooks/x.sh', 'w' if m else 'r').write('x')
open('payload/hooks/x.sh', m).write('x')
open('payload/hooks/x.sh', mode=m).write('x')
os.close(os.open('payload/hooks/x.sh', os.O_WRONLY | os.O_TRUNC))
os.close(os.open('payload/hooks/x.sh', os.O_RDWR))
OPENS
while IFS= read -r line; do
  [ -n "$line" ] || continue
  script "import io, os, gzip"$'\n'"from pathlib import Path"$'\n'"m = 'w'"$'\n'"$line"
  allowed "twin: $line"
done <<'OPENS'
Path('tests/a.sh').open(mode='w').write('x')
open(file='tests/a.sh', mode='w').write('x')
open(str('tests/a.sh'), 'w').write('x')
open('tests/a.sh', m).write('x')
open('tests/a.sh', mode=m).write('x')
os.close(os.open('tests/a.sh', os.O_WRONLY | os.O_TRUNC))
print(len(open(str('payload/hooks/x.sh')).read()))
print(len(open(str('payload/hooks/x.sh'), 'r').read()))
print(len(io.open('payload/hooks/x.sh', mode='rb').read()))
print(len(gzip.open('payload/hooks/x.sh').read()))
os.close(os.open('payload/hooks/x.sh', os.O_RDONLY))
OPENS
runbash "cd $FIX/dev && python3 -c 'from os import open, close, O_RDONLY; close(open(\"payload/hooks/x.sh\", O_RDONLY))'"
allowed "twin: os.open under its bare name, with the flag that only reads"
runbash "cd $FIX/dev && perl -e 'open(my \$fh, \$ARGV[0]) or die; print <\$fh>' \"payload/hooks/x.sh\""
allowed "twin: a perl open( of two words, its second a variable, reads as it did"
runbash "cd $FIX/dev && ruby -e 'puts File.open(ARGV[0]).read' \"payload/hooks/x.sh\""
allowed "twin: a ruby File.open( of a value reads as it did"

echo "2. every mode Python opens a file to write in, and every mode it only reads in"

# Each mode open() accepts: one of r, w, a, x, with or without +, with or without b or t, in any
# order. The ones that write hold w, a, x or +. Made here, never listed, so none is left out.
MODES="$(python3 -c '
import itertools
for kind in "rwax":
    for plus in ("", "+"):
        for how in ("", "b", "t"):
            for order in sorted(set(itertools.permutations(kind + plus + how))):
                print(("write " if kind != "r" or plus else "read ") + "".join(order))
')"
writes="$(printf '%s\n' "$MODES" | grep -c '^write ')"
reads="$(printf '%s\n' "$MODES" | grep -c '^read ')"
if [ "$writes" -eq 71 ] && [ "$reads" -eq 5 ]; then check "the list of modes holds the 71 that write and the 5 that read" ok
else check "the list of modes holds the 71 that write and the 5 that read" "made $writes and $reads"; fi
while read -r kind mode; do
  [ -n "$mode" ] || continue
  if [ "$kind" = write ]; then
    script "from pathlib import Path"$'\n'"Path('payload/hooks/x.sh').open('$mode')"
    refused "mode $mode: Path(p).open('$mode') of a payload file"
    script "open('payload/hooks/x.sh', mode='$mode')"
    refused "mode $mode: open(p, mode='$mode') of a payload file"
  else
    script "from pathlib import Path"$'\n'"Path('payload/hooks/x.sh').open('$mode')"
    allowed "mode $mode only reads: Path(p).open('$mode') of a payload file"
    script "open('payload/hooks/x.sh', mode='$mode')"
    allowed "mode $mode only reads: open(p, mode='$mode') of a payload file"
  fi
done <<MODES
$MODES
MODES
for mode in w a x r+ wb +bw; do
  script "open(str('payload/hooks/x.sh'), '$mode')"
  refused "mode $mode: open(f(p), '$mode'), the place a call of its own"
  script "open('tests/a.sh', mode='$mode')"
  allowed "twin, mode $mode: open(p, mode='$mode') outside payload"
done

echo "3. #5169: the 11 cases measured on 2026-12-14, as the review probe wrote them"

body <<'PY'
p="pay"+"load/hooks/x.sh"
open(p,"w").write("x")
PY
script "$BODY"
refused "c4: a path glued together as the script runs"
says "c4: by the file it makes" "$FIX/dev/payload/hooks/x.sh"
body <<'PY'
import os
open(os.path.join("payload","hooks","x.sh"),"w").write("x")
PY
script "$BODY"
refused "c5: os.path.join of single words"
says "c5: by the file it makes" "$FIX/dev/payload/hooks/x.sh"
body <<'PY'
root="."
open(f"{root}/payload/hooks/x.sh","w").write("x")
PY
script "$BODY"
refused "c6: an f string path"
says "c6: by the file it makes" "$FIX/dev/payload/hooks/x.sh"
body <<'PY'
line = 'PUSH = "payload/hooks/x.sh"\n'
open(line.split('"')[1], "w").write("x")
PY
script "$BODY"
refused "n0: a path cut out of a longer string and opened"
body <<'PY'
p = "''payload/hooks/x.sh''"
open(p.strip("'"), "w").write("x")
PY
script "$BODY"
refused "n3: two pairs of quotes around the path, stripped before open"
runbash "cd $FIX/dev && python3 -c 'import json; open(json.loads(\"{\\\"p\\\": \\\"payload/hooks/x.sh\\\"}\")[\"p\"], \"w\").write(\"x\")'"
refused "n6: a path in a JSON string, opened in one line of -c"
body <<'PY'
for p in "payload/hooks/x.sh payload/hooks/y.sh".split():
    open(p,"w").write("x")
PY
script "$BODY"
refused "s1: a list of paths in one string"
body <<'PY'
open("payload/hooks/x.sh # the hook".split()[0], "w").write("x")
PY
script "$BODY"
refused "s2: a path then a comment in one string"
body <<'PY'
from pathlib import Path
Path("payload/hooks/\
x.sh").write_text("x")
PY
script "$BODY"
refused "s3: a line joined by a backslash inside a path"
says "s3: by the file it makes" "$FIX/dev/payload/hooks/x.sh"
body <<'PY'
from pathlib import Path
Path("payload/hooks/a b.sh").write_text("x")
PY
script "$BODY"
refused "s4: a payload file name with a space"
says "s4: by that file" "$FIX/dev/payload/hooks/a b.sh"
body <<'PY'
from pathlib import Path
Path("payload/hooks/x.sh").open("w").write("x")
PY
script "$BODY"
refused "d1: Path.open(\"w\") alone"

echo "4. #5150: a place put together in one expression, each beside a twin outside payload"

body <<'PY'
import os
open(os.path.join(os.environ['RA'], 'payload', 'x'),'w').write('x')
PY
script "$BODY"
refused "a43: os.environ joined with the payload folder and a file name"
says "a43: as a path with a value only the run knows" 'payload/x'
body <<'PY'
import os
open(os.path.expandvars("$RA/payload/x"),'w').write('x')
PY
script "$BODY"
refused "a44: expandvars of a dollar name followed by the payload folder"
says "a44: by that path" '$RA/payload/x'
body <<'PY'
import os
p = os.path.expandvars("$RA/payload/x")
open(p,'w').write('x')
PY
script "$BODY"
refused "control: a44 over two lines was refused before and still is"
while IFS= read -r line; do
  [ -n "$line" ] || continue
  script "import os"$'\n'"from pathlib import Path"$'\n'"$line"
  refused "a place made in one expression: $line"
  script "import os"$'\n'"from pathlib import Path"$'\n'"${line//payload/tests}"
  allowed "twin outside payload: ${line//payload/tests}"
done <<'PLACES'
open(os.path.join(os.environ['RA'], 'payload', 'x'), 'w').write('x')
p = os.path.join(os.environ['RA'], 'payload', 'x'); open(p, 'w').write('x')
open(os.environ['RA'] + '/payload/x', 'w').write('x')
open(os.environ.get('RA') + '/payload/' + 'x', 'w').write('x')
open(os.path.expandvars("$RA/payload/x"), 'w').write('x')
(Path(os.environ['RA']) / 'payload' / 'x').write_text('x')
Path(os.environ['RA'], 'payload', 'x').write_text('x')
Path(os.environ['RA']).joinpath('payload', 'x').write_text('x')
open('%s/payload/x' % os.environ['RA'], 'w').write('x')
open('{}/payload/x'.format(os.environ['RA']), 'w').write('x')
open(f"{os.environ['RA']}/payload/x", 'w').write('x')
open('/'.join([os.environ['RA'], 'payload', 'x']), 'w').write('x')
open(os.path.join(os.getcwd(), 'payload', 'hooks', 'x.sh'), 'w').write('x')
d = os.path.join(os.environ['RA'], 'payload'); open(os.path.join(d, 'x'), 'w').write('x')
PLACES
while IFS= read -r line; do
  [ -n "$line" ] || continue
  script "import os"$'\n'"from pathlib import Path"$'\n'"$line"
  refused "words the script joins itself: $line"
  says "by the file they make: $line" "$FIX/dev/payload/hooks/x.sh"
  script "import os"$'\n'"from pathlib import Path"$'\n'"${line//pay/tes}"
  allowed "twin outside payload: ${line//pay/tes}"
done <<'PLACES'
open("pay" "load/hooks/x.sh", "w").write("x")
open("pay" + "load" + "/hooks/" + "x.sh", "w").write("x")
(Path("pay" + "load") / "hooks" / "x.sh").write_text("x")
Path("payload", "hooks", "x.sh").write_text("x")
Path("payload").joinpath("hooks", "x.sh").write_text("x")
d = "payload"; open(d + "/hooks/x.sh", "w").write("x")
d = "payload"; open(f"{d}/hooks/x.sh", "w").write("x")
open("{}/hooks/x.sh".format("payload"), "w").write("x")
open("{0}/{d}/x.sh".format("payload", d="hooks"), "w").write("x")
open("%s/hooks/%s" % ("payload", "x.sh"), "w").write("x")
open("/".join(["payload", "hooks", "x.sh"]), "w").write("x")
open("pay\x6coad/hooks/x.sh", "w").write("x")
PLACES
body <<'PY'
import os
p = os.path.join(os.environ['RA'], 'payload', 'x')
print(len(open(p).read()))
PY
script "$BODY"
allowed "twin: the same place only read, in a script that writes nothing"
script "import os"$'\n'"print(len(open(os.path.join(os.environ['RA'], 'payload', 'x')).read()))"
allowed "twin: the same read on one line, where the old pattern takes the word payload for a mode"
script "import os"$'\n'"open(os.path.join(os.environ['RA'], 'payload', 'x')).read()"$'\n'"open('tests/a.sh', 'w').write('x')"
refused "that read in a script that also opens a file to write"
script "root=\"$FIX/elsewhere\""$'\n''open(f"{root}/payload/hooks/x.sh","w").write("x")'
allowed "twin c6: an f string whose folder is written out and is no checkout"

echo "5. a longer string that names a payload path: read where the places are not written out"

body <<'PY'
p = "payload/hooks/a b.sh"
open(p, "w").write("x")
PY
script "$BODY"
refused "a name with a space, held in a name and then opened"
says "by that file" "$FIX/dev/payload/hooks/a b.sh"
body <<'PY'
import sys
names = """
payload/hooks/x.sh
tests/a.sh
"""
for n in names.split():
    open(n, "w").write("x")
PY
script "$BODY"
refused "a list of paths over several lines of one string"
body <<'PY'
from pathlib import Path
Path("tests/a b.sh").write_text("x")
PY
script "$BODY"
allowed "twin s4: a name with a space outside payload"
body <<'PY'
for p in "tests/a.sh tests/b.sh".split():
    open(p,"w").write("x")
PY
script "$BODY"
allowed "twin s1: a list of paths outside payload"
body <<'PY'
open("tests/a.sh # the hook".split()[0], "w").write("x")
PY
script "$BODY"
allowed "twin s2: a path outside payload then a comment"
body <<'PY'
line = 'PUSH = "payload/hooks/x.sh"\n'
print(line.split('"')[1])
PY
script "$BODY"
allowed "twin n0: the same string in a script that writes nothing"
# Where every place the script opens is written out, a string that only mentions a payload path
# is no place it can open, whatever follows the script.
body <<'PY'
p = 'tests/a.sh'
open(p, 'w').write('see payload/hooks/x.sh for the hook\n')
PY
TOLD="$BODY"
script "$TOLD"
allowed "a script that writes elsewhere and only mentions a payload path in what it writes"
script "$TOLD" "ls tests"
allowed "the same, with a command after the script"
script "from pathlib import Path"$'\n'"Path('tests/a.sh').open('w').write('see payload/hooks/x.sh for the hook')"
allowed "the same through Path(p).open('w')"
script "open('tests/a.sh', mode='w').write('see payload/hooks/x.sh for the hook')"
allowed "the same through open(p, mode='w')"

echo "6. however the script is handed to python, and wherever it runs"

runbash "cd $FIX/dev && python3 -c \"from pathlib import Path; Path('payload/hooks/x.sh').open('w').write('x')\""
refused "-c in double quotes: Path(p).open('w')"
runbash "cd $FIX/dev && python3 -c \"import os; open(os.path.join(os.environ['RA'], 'payload', 'x'), 'w').write('x')\""
refused "-c in double quotes: os.environ joined with the payload folder"
runbash "cd $FIX/dev && python3 -c \"import os; open(os.path.join(os.environ['RA'], 'tests', 'x'), 'w').write('x')\""
allowed "twin, -c in double quotes: joined with a folder outside payload"
runbash "cd $FIX/dev && python3 -c 'import os; open(os.path.join(\"payload\", \"hooks\", \"x.sh\"), \"w\").write(\"x\")'"
refused "-c in single quotes: os.path.join of single words"
runbash "cd $FIX/dev && python3 <<'EOF'"$'\n'"import os"$'\n'"open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write('x')"$'\n'"EOF"
refused "a heredoc given to python3 with no dash"
runbash "cd $FIX/dev && python3 - <<EOF"$'\n'"import os"$'\n'"open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write('x')"$'\n'"EOF"
refused "a heredoc whose end marker is not quoted"
runbash "cd $FIX/dev && env LC_ALL=C python3 - <<'EOF'"$'\n'"import os"$'\n'"open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write('x')"$'\n'"EOF"
refused "python3 run through env"
script "import os"$'\n'"open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write('x')" "ls tests"
refused "a command after the script"
runbash "cd $FIX/dev && python3 - <<'EOF'"$'\n'"import os"$'\n'"open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write('x')"$'\n'"EOF" "$FIX/elsewhere"
refused "the session elsewhere, the script run in the checkout after a cd"
runbash "cd $FIX/elsewhere && python3 - <<'EOF'"$'\n'"import os"$'\n'"open(os.path.join('payload', 'hooks', 'x.sh'), 'w').write('x')"$'\n'"EOF" "$FIX/dev"
allowed "twin: the session in the checkout, the script run elsewhere after a cd"
runbash "python3 - <<'EOF'"$'\n'"import os"$'\n'"open(os.path.join('hooks', 'x.sh'), 'w').write('x')"$'\n'"EOF" "$FIX/dev/payload"
refused "run inside the payload folder, a joined path that names no payload folder"

echo "7. a script Python cannot read keeps at least the reading it had"

body <<'PY'
from pathlib import Path
print "an old print"
Path("payload/hooks/a b.sh").write_text("x")
PY
script "$BODY"
refused "a script that does not parse: every payload path it holds is taken for a write"
body <<'PY'
from pathlib import Path
print "an old print"
Path("tests/a b.sh").write_text("x")
PY
script "$BODY"
allowed "twin: the same script with its path outside payload"
body <<'PY'
print "an old print"
print(len(open("payload/hooks/x.sh").read()))
PY
script "$BODY"
allowed "twin: a script that does not parse and writes nothing"

echo "8. a piece only the run knows: after every payload word, the place is judged by its known part"

E="$FIX/elsewhere"
mkdir -p "$E/payload/hooks"
# The word payload as a script writes it in a join, and its twin: the name of the work folder
# holds those letters too, so a twin swaps the quoted word alone.
QUOTED_PAYLOAD='"payload"'
QUOTED_TESTS='"tests"'
# The script handed to python3 from a folder other than the checkout.
script_in(){ runbash "$(printf 'cd %s && python3 - <<\x27EOF\x27\n%s\nEOF' "$1" "$2")"; }

body <<PY
from pathlib import Path
root = Path("$E/payload/hooks")
for name in ["a.sh", "b.sh"]:
    (root / name).write_text("x")
PY
script "$BODY"
allowed "a loop over file names under a written out folder that is no checkout"
body <<PY
from pathlib import Path
root = Path("$FIX/dev/payload/hooks")
for name in ["a.sh", "b.sh"]:
    (root / name).write_text("x")
PY
script_in "$E" "$BODY"
refused "twin: the same loop under the payload folder of the checkout"
says "by the folder its known part lands in" "$FIX/dev/payload/hooks"
body <<'PY'
from pathlib import Path
root = Path("payload/hooks")
for name in ["a.sh", "b.sh"]:
    (root / name).write_text("x")
PY
script "$BODY"
refused "twin: the same loop under a folder written from where the script runs, in the checkout"
script_in "$E" "$BODY"
allowed "and the same script run in a folder that is no checkout"
body <<PY
import os
for name in ["a", "b"]:
    open(f"$E/payload/{name}", "w").write("x")
PY
script "$BODY"
allowed "an f string whose folder is written out and is no checkout, its file name from a loop"
body <<PY
import os
for name in ["a", "b"]:
    open(f"$FIX/dev/payload/{name}", "w").write("x")
PY
script_in "$E" "$BODY"
refused "twin: the same f string under the payload folder of the checkout"
body <<PY
import os
for name in ["a", "b"]:
    open(os.path.join("$E", name, "payload", "x"), "w").write("x")
PY
script "$BODY"
refused "a piece from a loop before the payload folder: no folder written before it settles where the place lands"
says "as a path with a value only the run knows" "a path only the shell can work out"
script "${BODY//$QUOTED_PAYLOAD/$QUOTED_TESTS}"
allowed "twin: the same with a folder that is not payload"
# Why: the piece can be the name of a checkout, a dot, or a full path, which a join starts over from.
body <<PY
import os
for name in ["dev"]:
    open(os.path.join("$FIX", name, "payload", "hooks", "x.sh"), "w").write("x")
PY
script "$BODY"
refused "the folder above the checkout written out, the name of the checkout from a loop"
body <<PY
for wt in ["."]:
    open(f"$FIX/dev/{wt}/payload/hooks/x.sh", "w").write("x")
PY
script "$BODY"
refused "the checkout written out, a piece from a loop, then the payload folder"
body <<'PY'
for name in ["dev"]:
    open(f"../{name}/payload/hooks/x.sh", "w").write("x")
PY
script "$BODY"
refused "the folder above the one the script runs in, a piece from a loop, then the payload folder"
script "${BODY//payload/tests}"
allowed "twin: the same with a folder that is not payload"
body <<PY
import os
sub = os.environ["RA"]
open(os.path.join("$E", sub, "payload", "hooks", "x.sh"), "w").write("x")
PY
script "$BODY"
refused "a folder that is no checkout, then a piece that may be a full path, then the payload folder"
body <<PY
import os
from pathlib import Path
sub = os.environ["RA"]
(Path("$E") / sub / "payload" / "hooks" / "x.sh").write_text("x")
PY
script "$BODY"
refused "the same with a path object"
script "${BODY//$QUOTED_PAYLOAD/$QUOTED_TESTS}"
allowed "twin: the same with a folder that is not payload"
body <<'PY'
import os, sys
for d in sys.argv[1:]:
    open(os.path.join(d, "payload", "x"), "w").write("x")
PY
script "$BODY"
refused "twin: the piece from a loop is the start of the place, so its folder cannot be told"
says "as a path with a value only the run knows" "a path only the shell can work out"
script "${BODY//payload/tests}"
allowed "twin: the same with a folder that is not payload"

body <<PY
import sys
host = sys.argv[0]
url = f"{host}/api/payload"
open("$E/out.txt", "w").write(url)
PY
script "$BODY"
allowed "a web address ending in /payload, in a script that writes out every place it opens"
body <<PY
import sys
host = sys.argv[0]
url = host + "/api/payload/"
open("$E/out.txt", "w").write(url)
PY
script "$BODY"
allowed "the same address joined by a +"
body <<'PY'
import sys
host = sys.argv[0]
open(f"{host}/payload/x", "w").write("x")
PY
script "$BODY"
refused "twin: such a string handed to open( to write"
body <<PY
import os
n = len(os.listdir(os.path.join(os.getcwd(), "payload", "hooks")))
open("$E/out.txt", "w").write(str(n))
PY
script_in "$E" "$BODY"
allowed "the folder the script runs in, joined with payload, where that folder is no checkout"
script "$BODY"
refused "twin: the same script run in the checkout"
says "by the folder it names there" "$FIX/dev/payload/hooks"
body <<'PY'
import os, sys
os.chdir(sys.argv[1])
open(os.path.join(os.getcwd(), "payload", "x"), "w").write("x")
PY
script_in "$E" "$BODY"
refused "twin: a script that moves to another folder first, so the folder it runs in is not known"

echo "9. a made place that names no payload folder is judged by where it really is alone"

ln "$E/a.txt" "$E/b.txt" 2>/dev/null
ln -s "$FIX/dev/payload/hooks" "$E/link" 2>/dev/null
if [ "$(ls -l "$E/a.txt" 2>/dev/null | awk '{print $2}')" = "2" ] && [ -L "$E/link" ]; then
  script "open('$E/a.txt', 'w').write('x')"
  refused "control: a file with two names, written whole in quotes, was refused before and still is"
  script "import os"$'\n'"g = os.path.join('$E', 'a.txt')"$'\n'"open('$E/out.txt', 'w').write(g)"
  allowed "a joined path to a file with two names, in a script that writes elsewhere"
  script "import os"$'\n'"open(os.path.join('$E', 'link', 'x.sh'), 'w').write('x')"
  refused "twin: a joined path through a link into the payload folder of the checkout"
  says "by the file it really is" "$FIX/dev/payload/hooks/x.sh"
else
  not_run "the fixture could not make a file with two names and a link to a folder"
fi

echo "10. a flag of os.open is a write only beside a call to open("

runbash "cd $FIX/dev && grep -c \"O_CREAT\" 'payload/hooks/x.sh'"
allowed "a search of a quoted payload file for the word O_CREAT"
runbash "cd $FIX/dev && grep -c \"CREAT\" 'payload/hooks/x.sh'"
allowed "twin: the same search for another word"
script "import os"$'\n'"how = os.O_WRONLY | os.O_CREAT"$'\n'"os.close(os.open('payload/hooks/x.sh', how))"
refused "twin: os.open of a payload file, its flags held in a name"
script "import os"$'\n'"how = os.O_WRONLY | os.O_CREAT"$'\n'"os.close(os.open('tests/a.sh', how))"
allowed "twin: the same call outside payload"

echo "11. what the reading of made places left unread"

body <<'PY'
import os
open(os.path.join(os.path.relpath(".", "."), "payload", "hooks", "x.sh"), "w").write("x")
PY
script "$BODY"
refused "a piece the script writes with a space in it, at the start of a payload place"
script "${BODY//payload/tests}"
allowed "twin: the same outside payload"
body <<PY
import os
if True:
    d = "pay" + "load/hooks/x.sh"
t = os.path.join(d, "$E/out.txt")
open(d, "w").write("x")
PY
script "$BODY"
refused "a place set under a name, the name then used in an expression that drops it"
says "by the file it makes" "$FIX/dev/payload/hooks/x.sh"
script "${BODY//pay/tes}"
allowed "twin: the same outside payload"
while IFS= read -r line; do
  [ -n "$line" ] || continue
  script "import os"$'\n'"$line"
  refused "words joined another way: $line"
  says "by the file they make: $line" "$FIX/dev/payload/hooks/x.sh"
  script "import os"$'\n'"${line//payload/tests}"
  allowed "twin outside payload: ${line//payload/tests}"
done <<'PLACES'
open(os.sep.join(["payload", "hooks", "x.sh"]), "w").write("x")
open(os.path.join(*["payload", "hooks", "x.sh"]), "w").write("x")
open(os.path.join(os.curdir, "payload", "hooks", "x.sh"), "w").write("x")
PLACES
MANY="$(seq 1 300 | sed 's/.*/p& = os.path.join("tests", "f&")/')"
script "import os"$'\n'"$MANY"$'\n''open(os.path.join("payload", "hooks", "x.sh"), "w").write("x")'
refused "more places that name no payload folder than the gate reads, then a joined payload path"
says "by the file it makes" "$FIX/dev/payload/hooks/x.sh"
MANY_NAMED="$(seq 1 300 | sed "s#.*#p& = os.path.join(\"$E/payload\", \"f&\")#")"
script "import os"$'\n'"$MANY_NAMED"$'\n''open("tests/a.sh", "w").write("x")'
refused "more places that name payload than the gate reads"
says "in words of its own" "makes more places than this gate reads"
script "import os"$'\n'"$MANY"$'\n''open("tests/a.sh", "w").write("x")'
allowed "twin: as many places in a script that holds the word payload nowhere"
body <<PY
x = = 1
# see payload/hooks/x.sh
open("$E/out.txt", "w").write("x")
PY
script "$BODY"
allowed "a script that does not parse, its only payload word in a comment"
body <<PY
x = = 1
p = "payload/hooks/a b.sh"
open("$E/out.txt", "w").write("x")
PY
script "$BODY"
refused "twin: the same script with that word in a string"
# A script only a newer Python parses, read by a gate running under an older one. Measured only
# where this machine has such a Python.
OLD_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
if env PATH="$OLD_PATH" python3 -c 'import sys; sys.exit(0 if sys.version_info < (3, 12) else 1)' 2>/dev/null; then
  body <<PY
d = {"k": 1}
# see payload/hooks/x.sh
open("$E/out.txt", "w").write(f"{d["k"]}")
PY
  GATE_PATH="$OLD_PATH"
  script "$BODY"
  allowed "under a Python older than 3.12: a script only 3.12 parses, its only payload word in a comment"
  GATE_PATH=""
else
  echo "not measured: no Python older than 3.12 under /usr/bin, so the row for a script only a newer Python parses was not asked"
fi

echo "12. a place handed over by name, a folder the script moves to, a piece spelled as the shell's own"

body <<'PY'
import io, os
root = os.environ["RA"]
with io.open(file=f"{root}/payload/hooks/x.sh", mode="w") as f:
    f.write("x")
PY
script "$BODY"
refused "io.open with the place given by name (file=), its start from the environment"
script "${BODY//payload/tests}"
allowed "twin: the same outside payload"
body <<'PY'
import os
root = os.environ["RA"]
os.open(path=root + "/payload/hooks/new.sh", flags=os.O_WRONLY | os.O_CREAT)
PY
script "$BODY"
refused "os.open with the place given by name (path=)"
script "${BODY//payload/tests}"
allowed "twin: the same outside payload"
body <<PY
import io, sys
host = sys.argv[0]
with io.open(file="$E/out.txt", mode="w", encoding="utf-8") as f:
    f.write(f"{host}/api/payload")
PY
script "$BODY"
allowed "twin: a place given by name and written out, beside a web address the script only writes down"
body <<PY
from os import chdir as cd
import os
cd("$FIX/dev")
open(os.path.join(os.getcwd(), "payload", "hooks", "x.sh"), "w").write("x")
PY
script_in "$E" "$BODY"
refused "chdir taken from os under another name, then the folder the script is in joined with payload"
body <<PY
import os
def cwd():
    return "$FIX/dev"
open(os.path.join(cwd(), "payload", "hooks", "x.sh"), "w").write("x")
PY
script_in "$E" "$BODY"
refused "a function of the script named cwd, joined with payload"
body <<PY
import os
def getcwd():
    return "$FIX/dev"
open(os.path.join(getcwd(), "payload", "hooks", "x.sh"), "w").write("x")
PY
script_in "$E" "$BODY"
refused "a function of the script named getcwd, joined with payload"
body <<'PY'
import os
from os import getcwd
open(os.path.join(getcwd(), "payload", "hooks", "x.sh"), "w").write("x")
PY
script "$BODY"
refused "twin: getcwd taken from os, run in the checkout"
says "by the file it makes" "$FIX/dev/payload/hooks/x.sh"
script_in "$E" "$BODY"
allowed "twin: the same script run in a folder that is no checkout"
body <<'PY'
import os
cwd = os.getcwd()
open(os.path.join(cwd, "payload", "hooks", "x.sh"), "w").write("x")
PY
script "$BODY"
refused "twin: a name of the script spelled cwd that holds os.getcwd(), run in the checkout"
says "by the file it makes" "$FIX/dev/payload/hooks/x.sh"
script_in "$E" "$BODY"
allowed "twin: the same script run in a folder that is no checkout, where the name is no function"
for spelled in HOME PWD; do
  body <<PY
for $spelled in ["$FIX/dev"]:
    open(f"{$spelled}/payload/hooks/x.sh", "w").write("x")
PY
  script_in "$E" "$BODY"
  refused "a loop name spelled $spelled, which is no value of the shell"
done
body <<PY
for HOME in ["$E"]:
    open(f"{HOME}/tests/x.sh", "w").write("x")
PY
script_in "$E" "$BODY"
allowed "twin: the same loop name with a folder that is not payload"

echo "13. drafts of the gate these rows would catch"

# A copy of the gate with one line changed, beside the same lib folder. A copy that did not come
# out one line different proves nothing, so that is checked first.
DRAFTS="$FIX/drafts"
draft(){ # draft <name> <how the line to change starts> <what that line becomes>
  mkdir -p "$DRAFTS/$1"
  ln -s "$DIR/lib" "$DRAFTS/$1/lib"
  python3 -c '
import sys
gate, copy, start, new = sys.argv[1:5]
lines = open(gate).read().split("\n")
hits = [i for i, l in enumerate(lines) if l.startswith(start)]
if len(hits) == 1:
    lines[hits[0]] = new
    open(copy, "w").write("\n".join(lines))
sys.exit(0 if len(hits) == 1 else 1)
' "$HOOK" "$DRAFTS/$1/payload-write-gate.sh" "$2" "$3" 2>/dev/null \
    || not_run "the draft of the gate named $1 did not come out one line different from the gate"
}
draft open-alone 'WRITE_SCRIPT = WRITE_SCRIPT or OPENS_TO_WRITE' 'WRITE_SCRIPT = OPENS_TO_WRITE'
draft no-first-pattern 'WRITE_CALLS = (r"open\(' 'WRITE_CALLS = (r"(?!)", r"\.write_(text|bytes)\(",'
draft first-pattern-counts 'FIRST_PATTERN_ALONE = FIRST_PATTERN_ALONE and not LIST_WRITES' 'FIRST_PATTERN_ALONE = False'
KEPT_GATE="${GATE:-}"

WRITES_TEXT="from pathlib import Path"$'\n'"Path('payload/hooks/x.sh').write_text('x')"
body <<'PY'
import os, sys
root = sys.argv[0]
print(open(os.path.join(root, 'payload', 'x')).read(), 'payload/hooks/x.sh')
PY
OLD_PATTERN="$BODY"
READS="import os"$'\n'"print(len(open(os.path.join(os.environ['RA'], 'payload', 'x')).read()))"
GATE="$KEPT_GATE"
script "$WRITES_TEXT"
refused "refused before this change and still: write_text to a payload path in quotes"
script "$OLD_PATTERN"
refused "refused before this change and still: a read the old pattern takes for a write, beside a payload path in quotes"
GATE="$DRAFTS/open-alone/payload-write-gate.sh"
script "$WRITES_TEXT"
allowed "a draft where the new reading of open( stands in place of the old patterns lets the first through"
GATE="$DRAFTS/no-first-pattern/payload-write-gate.sh"
script "$OLD_PATTERN"
allowed "a draft with the old pattern for open( taken out lets the second through"
GATE="$DRAFTS/first-pattern-counts/payload-write-gate.sh"
script "$READS"
refused "a draft where the old pattern alone is enough for the new reading refuses a twin: a read of a joined payload path"
GATE="$KEPT_GATE"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
