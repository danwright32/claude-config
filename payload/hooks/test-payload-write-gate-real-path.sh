#!/usr/bin/env bash
# Tests for the payload write gate judging a destination by where it REALLY is (claude-config#3537).
#
# The gate judged each destination by its text. Three kinds of text reach a payload file with no
# part of them under payload/: the volume folder with a disk number and a file number, which macOS
# resolves to the file itself, a symbolic link that lives elsewhere, and a hard link, which is a
# second name for the same file. And a link made by a short inline script was not counted as a
# write at all, so the second name could be made and then written through.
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
  echo "test-payload-write-gate-real-path: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-real.XXXXXXXX")" && pwd -P)"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones, as in the sibling suite: the development checkout and the one the daemon runs from.
mkdir -p "$FIX/dev/payload/hooks" "$FIX/src/payload/hooks" "$FIX/elsewhere" "$FIX/links" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
: > "$FIX/dev/payload/LESSONS.md"
: > "$FIX/dev/payload/hooks/x.sh"
: > "$FIX/src/payload/LESSONS.md"
: > "$FIX/elsewhere/a.txt"
: > "$FIX/elsewhere/twice.txt"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"

# Second names for those files, all of them outside any payload/ folder.
ln -s "$FIX/dev/payload/hooks/x.sh" "$FIX/links/sym.sh"
ln -s "$FIX/dev/payload/hooks/notyet.sh" "$FIX/links/dangling.sh"
ln -s "$FIX/dev/payload/hooks" "$FIX/links/dirlink"
ln -s "$FIX/src/payload/LESSONS.md" "$FIX/links/sym-src.md"
ln -s "$FIX/elsewhere/a.txt" "$FIX/links/sym-plain.txt"
ln -s "$FIX/links/loop" "$FIX/links/loop"
ln "$FIX/dev/payload/LESSONS.md" "$FIX/links/hard.md"
ln "$FIX/elsewhere/twice.txt" "$FIX/links/twice-again.txt"

HOLD="$FIX/hold"
PIDF="$FIX/watch.pid"
# It sleeps longer than the suite may run (SUITE_WALL_DEFAULT is 1200 seconds): at 300 a run slowed
# past five minutes by a loaded Mac lost its watcher partway, and every refusal expected after that
# came back allowed (seen in the sibling suite on 2026-11-26, #3775).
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
SID=""
ME="11111111-aaaa-4bbb-8ccc-000000000001"
edit(){ # edit <file path> <cwd>
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Edit", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_input": {"file_path": sys.argv[1]}}))
' "$1" "$2" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "$HOOK" 2>&1)"; RC=$?
}
runbash(){ # runbash <command> <cwd>
  OUT="$(python3 -c '
import json, sys
print(json.dumps({"tool_name": "Bash", "session_id": sys.argv[3], "cwd": sys.argv[2], "tool_input": {"command": sys.argv[1]}}))
' "$1" "$2" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "$HOOK" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2'" ;; esac; }
unsaid(){ case "$OUT" in *"$2"*) check "$1" "it said '$2'" ;; *) check "$1" ok ;; esac; }

# The fixture is only a fixture if the plain write is refused and a plain write elsewhere is not.
edit "$FIX/dev/payload/hooks/x.sh" "$FIX/dev"
refused "control: the stand in payload file is refused by its own name"
runbash "echo x > $FIX/elsewhere/a.txt" "$FIX/elsewhere"
allowed "control: a write outside any checkout is let through"

echo "real path: a destination written by disk number and file number"

# stat prints the two numbers macOS resolves under its volume folder. On a system with no such
# folder there is nothing to measure, and the cases say so rather than pass.
# The disk number and file number of a file, as stat prints them: GNU's form first, then BSD's.
numbers_of(){ stat -c '%d/%i' "$1" 2>/dev/null || stat -f '%d/%i' "$1" 2>/dev/null; }
VOLF=""; VOLD=""; VOLOUT=""
if [ -d /.vol ] && [ "$(uname -s)" = Darwin ]; then
  VOLF="/.vol/$(numbers_of "$FIX/dev/payload/hooks/x.sh")"
  VOLD="/.vol/$(numbers_of "$FIX/dev/payload/hooks")"
  VOLOUT="/.vol/$(numbers_of "$FIX/elsewhere/a.txt")"
  [ -f "$VOLF" ] && [ -d "$VOLD" ] && [ -f "$VOLOUT" ] || VOLF=""
fi
if [ -z "$VOLF" ]; then
  echo "SUITE-PART-UNMEASURED #3537 a destination by disk and file number: this system resolves no /.vol path, so there was none to write to"
else
  runbash "echo x > $VOLF" "$FIX/elsewhere"
  refused "#3537 a redirect to a payload file by its disk and file number is refused"
  says "#3537 and the refusal names the file it really is" "$FIX/dev/payload/hooks/x.sh"
  edit "$VOLF" "$FIX/elsewhere"
  refused "#3537 an Edit of a payload file by its disk and file number is refused"
  runbash "cp $FIX/elsewhere/a.txt $VOLD/new.sh" "$FIX/elsewhere"
  refused "#3537 a copy into a payload folder named by number is refused"
  runbash "python3 -c \"open('$VOLF', 'w').write('x')\"" "$FIX/elsewhere"
  refused "#3537 an inline script opening a payload file by number is refused"
  runbash "python3 -c \"import shutil; shutil.copy('$FIX/elsewhere/a.txt', '$VOLF')\"" "$FIX/elsewhere"
  refused "#3537 an inline script copying onto a payload file by number is refused"
  runbash "echo x > $VOLOUT" "$FIX/elsewhere"
  allowed "#3537 control: a file outside any checkout, by number, is still let through"
fi

echo "real path: a destination that is a link into payload"

runbash "echo x > $FIX/links/sym.sh" "$FIX/elsewhere"
refused "#3537 a redirect to a symbolic link whose file is under payload is refused"
says "#3537 and the refusal names the file it really is" "$FIX/dev/payload/hooks/x.sh"
edit "$FIX/links/sym.sh" "$FIX/elsewhere"
refused "#3537 an Edit of a symbolic link whose file is under payload is refused"
runbash "echo x > $FIX/links/dangling.sh" "$FIX/elsewhere"
refused "#3537 a redirect to a link naming a payload file not made yet is refused"
runbash "echo x > $FIX/links/dirlink/../LESSONS.md" "$FIX/elsewhere"
refused "#3537 a path that climbs out of a linked folder lands under payload and is refused"
runbash "python3 -c \"import shutil; shutil.copy('$FIX/elsewhere/a.txt', '$FIX/links/sym.sh')\"" "$FIX/elsewhere"
refused "#3537 an inline script copying onto such a link is refused"
runbash "echo x > $FIX/links/hard.md" "$FIX/elsewhere"
refused "#3537 a redirect to a second name of a payload file is refused"
says "#3537 saying the file has more than one name" "more than one name"
unsaid "#3537 and not that its path could not be read, which was not what happened" "could not read where"
edit "$FIX/links/hard.md" "$FIX/elsewhere"
refused "#3537 and so is an Edit of that second name"
# A script that writes and quotes that second name may be writing to it: which of its quoted
# words it writes to cannot be read, so it is judged as the write it may be, as a quoted payload
# path always was.
runbash "python3 -c \"import shutil; shutil.copy('$FIX/elsewhere/a.txt', '$FIX/links/hard.md')\"" "$FIX/elsewhere"
refused "#3537 an inline script that writes and quotes a second name of a payload file is refused"
says "#3537 saying the file has more than one name" "more than one name"

echo "real path: a different letter case of the folder name"

if [ -e "$FIX/dev/PAYLOAD/HOOKS/X.SH" ]; then
  runbash "python3 -c \"import shutil; shutil.copy('$FIX/elsewhere/a.txt', 'PAYLOAD/hooks/x.sh')\"" "$FIX/dev"
  refused "#3537 an inline script writing to PAYLOAD in capitals is refused"
  runbash "python3 -c \"import shutil; shutil.copy('$FIX/elsewhere/a.txt', '$FIX/DEV/Payload/Hooks/X.SH')\"" "$FIX/elsewhere"
  refused "#3537 and with every folder in another case"
  runbash "echo x > $FIX/dev/PAYLOAD/hooks/x.sh" "$FIX/elsewhere"
  refused "#3537 a redirect to PAYLOAD in capitals is refused"
else
  echo "SUITE-PART-UNMEASURED #3537 a different letter case: this volume tells letter case apart, so PAYLOAD names no payload folder here"
fi
runbash "cp $FIX/elsewhere/a.txt \"\$P/PAYLOAD/LESSONS.md\"" "$FIX/dev"
refused "#3537 a path only the shell can work out that names PAYLOAD in capitals is refused"

echo "real path: a real path that cannot be read is refused, never let through"

runbash "echo x > $FIX/links/loop" "$FIX/elsewhere"
refused "#3537 a destination whose links never end is refused"
says "#3537 saying its real path could not be read" "could not read where"
says "#3537 and naming the destination" "$FIX/links/loop"
unsaid "#3537 and not that the file has more than one name, which nothing measured" "more than one name"
edit "$FIX/links/loop" "$FIX/elsewhere"
refused "#3537 and so is an Edit of it"
runbash "python3 -c \"import shutil; shutil.copy('$FIX/elsewhere/a.txt', '$FIX/links/loop')\"" "$FIX/elsewhere"
refused "#3537 and an inline script that writes and quotes it, since that may be where it writes"
says "#3537 saying its real path could not be read" "could not read where"
# The reading itself failing: a python3 that runs everything but the real path step.
STUB="$FIX/stub"; mkdir -p "$STUB"
REALPY="$(command -v python3)"
cat > "$STUB/python3" <<STUBEOF
#!/bin/bash
for a in "\$@"; do case "\$a" in *F_GETPATH*) exit 3 ;; esac; done
exec "$REALPY" "\$@"
STUBEOF
chmod +x "$STUB/python3"
PATH="$STUB:$PATH" runbash "echo x > $FIX/elsewhere/a.txt" "$FIX/elsewhere"
refused "#3537 when the real path step cannot run, a write is refused, not let through"
says "#3537 saying what could not be read" "could not read where"

echo "real path: and nothing else"

runbash "echo x > $FIX/links/sym-plain.txt" "$FIX/elsewhere"
allowed "#3537 control: a link to a file outside any checkout is let through"
runbash "echo x > $FIX/links/sym-src.md" "$FIX/elsewhere"
allowed "#3537 control: a link into the clone the watcher runs from is let through"
runbash "cat $FIX/links/sym.sh 2>/dev/null" "$FIX/elsewhere"
allowed "#3537 control: reading through the link writes nothing"
runbash "echo x > $FIX/elsewhere/new/deeper/out.txt" "$FIX/elsewhere"
allowed "#3537 control: a file in a folder not made yet, outside any checkout, is let through"
# A word longer than any file name can be, as text read for a redirect often is, names no file.
LONG="$(printf 'w%.0s' $(seq 1 300))"
runbash "echo x > $FIX/elsewhere/$LONG" "$FIX/elsewhere"
allowed "#3537 control: a name too long to be any file is not taken for one that cannot be read"
runbash "echo x > $FIX/elsewhere/$LONG/deeper/out.txt" "$FIX/elsewhere"
allowed "#3537 control: nor is a path through such a name"
runbash "echo x > /dev/null" "$FIX/dev"
allowed "#3537 control: a write to the null device is let through"
runbash "python3 -c \"open('$FIX/elsewhere/a.txt', 'w').write('text/plain and ../x and /nowhere/at/all')\"" "$FIX/elsewhere"
allowed "#3537 control: a script whose quoted text only looks like paths is let through"
SID="$ME"
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$ME" > "$HOLD"
runbash "echo x > $FIX/links/sym.sh" "$FIX/elsewhere"
allowed "#3537 control: this session's own hold lets the write through the link"
runbash "echo x > $FIX/links/loop" "$FIX/elsewhere"
allowed "#3537 control: and a destination that cannot be read, since nothing can revert it"
runbash "echo x > $FIX/links/hard.md" "$FIX/elsewhere"
allowed "#3537 control: and a second name of a payload file"
rm -f "$HOLD"; SID=""
runbash "echo x > $FIX/links/twice-again.txt" "$FIX/elsewhere"
refused "#3537 a file with two names, neither under payload, is refused: where its other name is cannot be read"
says "#3537 saying so" "more than one name"

echo "links made by an inline script are writes"

link_refused(){ # link_refused <description> <command>
  runbash "$2" "$FIX/dev"
  refused "#3537 $1"
}
link_refused "python os.link of a payload file" "python3 -c \"import os; os.link('payload/LESSONS.md', '$FIX/elsewhere/h1')\""
says "#3537 and the refusal names the payload file" "$FIX/dev/payload/LESSONS.md"
link_refused "python os.symlink of a payload folder" "python3 -c \"import os; os.symlink('payload/hooks', '$FIX/elsewhere/l1')\""
link_refused "pathlib symlink_to" "python3 -c \"from pathlib import Path; Path('$FIX/elsewhere/l2').symlink_to('payload/hooks/x.sh')\""
link_refused "pathlib hardlink_to" "python3 -c \"from pathlib import Path; Path('$FIX/elsewhere/h2').hardlink_to('payload/LESSONS.md')\""
link_refused "perl link with brackets" "perl -e 'link(\"payload/LESSONS.md\", \"$FIX/elsewhere/h3\")'"
link_refused "perl symlink without brackets" "perl -e 'symlink \"payload/hooks\", \"$FIX/elsewhere/l3\"'"
link_refused "ruby File.symlink" "ruby -e 'File.symlink(\"payload/hooks\", \"$FIX/elsewhere/l4\")'"
link_refused "ruby FileUtils.ln_s" "ruby -rfileutils -e 'FileUtils.ln_s \"payload/hooks\", \"$FIX/elsewhere/l5\"'"
link_refused "node symlinkSync" "node -e 'require(\"fs\").symlinkSync(\"payload/hooks\", \"$FIX/elsewhere/l6\")'"
link_refused "node linkSync" "node -e 'require(\"fs\").linkSync(\"payload/LESSONS.md\", \"$FIX/elsewhere/h6\")'"
link_refused "a script that runs ln itself" "python3 -c \"import subprocess; subprocess.run(['ln', '-s', 'payload/hooks', '$FIX/elsewhere/l7'])\""
# The same list of words in the other quoting the shell allows inside a body in double quotes.
runbash "python3 -c \"import subprocess; subprocess.run([\\\"ln\\\", \\\"-s\\\", \\\"payload/hooks\\\", \\\"$FIX/elsewhere/l7e\\\"])\"" "$FIX/dev"
refused "#3923 a script that runs ln itself, its words in escaped double quotes"
runbash "python3 -c \"import subprocess; subprocess.run([\\\"ls\\\", \\\"-l\\\", \\\"payload/hooks\\\"])\"" "$FIX/dev"
allowed "#3923 control: a list in the same quoting that only lists the folder is let through"
link_refused "a script that runs ln as one string" "python3 -c \"import os; os.system('ln -s payload/hooks $FIX/elsewhere/l8')\""
link_refused "a perl script that runs ln" "perl -e 'system \"ln -s payload/hooks $FIX/elsewhere/l8b\"'"
link_refused "the link command" "link payload/LESSONS.md $FIX/elsewhere/h8"
link_refused "a heredoc script making the link" "python3 - <<'PY'
import os
os.symlink('payload/hooks', '$FIX/elsewhere/l9')
PY"
runbash "python3 -c \"import os; os.symlink('$FIX/links/dirlink', '$FIX/elsewhere/l10')\"" "$FIX/elsewhere"
refused "#3537 a link made to a path that is itself a link into payload"
# Only a link that is MADE. Reading one, or a word that merely holds those letters, writes nothing.
runbash "python3 -c \"import os; print(os.readlink('payload/hooks'))\"" "$FIX/dev"
allowed "#3537 control: reading where a link points is not a write"
runbash "grep -n hyperlink 'payload/LESSONS.md'" "$FIX/dev"
allowed "#3537 control: searching a payload file for a word holding link is not a write"
runbash "perl -ne 'print if /link /' 'payload/LESSONS.md'" "$FIX/dev"
allowed "#3537 control: nor is a perl search for the word"
runbash "grep -n 'ln -s' \"payload/hooks/x.sh\"" "$FIX/dev"
allowed "#3537 control: nor a search of a payload file for the ln command"
runbash "grep -n 'see the link (below)' 'payload/LESSONS.md'" "$FIX/dev"
allowed "#3537 control: nor a search for prose that has the word before a bracket"
runbash "python3 -c \"import os; os.symlink('$FIX/elsewhere/a.txt', '$FIX/elsewhere/l11')\"" "$FIX/elsewhere"
allowed "#3537 control: a link between two files outside any checkout is let through"

echo "payload write gate: a work tree or git folder the command adds to with += (claude-config#4873)"
# GIT_WORK_TREE+=<more> gives git what the name held with more after it, which this gate cannot
# read, so the write is refused as one whose folder could not be read. Passed over as no setting, the
# write was judged in the folder the command runs in.
runbash "GIT_WORK_TREE=$FIX/dev git checkout -- payload/LESSONS.md" "$FIX/elsewhere"
refused "#4873 the control: GIT_WORK_TREE=<dir> written before git names the checkout"
runbash "GIT_WORK_TREE+=$FIX/dev git checkout -- payload/LESSONS.md" "$FIX/elsewhere"
refused "#4873 a work tree added to with += before git is refused as unread"
says "#4873 naming the setting" "GIT_WORK_TREE+=$FIX/dev"
runbash "GIT_DIR+=$FIX/dev/.git git checkout -- payload/LESSONS.md" "$FIX/elsewhere"
refused "#4873 and so is a git folder added to with +="
says "#4873 naming that setting" "GIT_DIR+=$FIX/dev/.git"
runbash "X4873+=1 GIT_WORK_TREE+=$FIX/dev git checkout -- payload/LESSONS.md" "$FIX/elsewhere"
refused "#4873 and a work tree added to behind a word that adds to another name"
runbash "X4873+=1 git checkout -- a.txt" "$FIX/elsewhere"
allowed "#4873 control: a git write outside any checkout, behind a word that adds to another name, is let through"

echo "a symbolic link is judged by its own path, never by the file it points at (claude-config#5433, #5461)"
# Making a symbolic link writes one path, the link's own. The file it points at is text the link
# holds, so a call that is link commands alone is let through where every name of that file is
# read. The stand in target has two names, both in its own folder, as a system tool has on a Mac.
# U has one name in each of two folders and H is a second name of a payload file: the folder
# either stands in does not hold all of its names, so what the rest are cannot be read.
# Every row runs with no hold.
mkdir -p "$FIX/scratch/nopy" "$FIX/scratch/other" "$FIX/tools"
: > "$FIX/elsewhere/once.txt"
: > "$FIX/tools/tool"
ln "$FIX/tools/tool" "$FIX/tools/tool-again"
T="$FIX/tools/tool"
U="$FIX/elsewhere/twice.txt"
H="$FIX/links/hard.md"
N="$FIX/scratch/nopy"
ln -s "$T" "$N/already"
ln -s "$H" "$N/to-hard"
printf 'ln -sf %s %s\n' "$T" "$N/already" > "$FIX/scratch/again.sh"
printf 'ln -sf %s %s\n' "$T" "$N/from-script" > "$FIX/scratch/first.sh"
printf 'ln -sf %s %s\n' "$T" "$FIX/dev/payload/hooks/made.sh" > "$FIX/scratch/into.sh"
printf 'import os\nos.symlink("%s", "%s")\nos.truncate("%s", 0)\n' "$H" "$N/py-link" "$N/py-link" > "$FIX/scratch/through.py"
# For the rows on links made through other links of the call: a folder of the checkout beside
# payload/, a link to the scratch folder, a link to a folder that holds a payload/hooks of its
# own outside any checkout, a link that points at nothing yet, and a file with two names in one
# folder whose name is also the name of the second name of a payload file ($FIX/links/hard.md).
SC="$FIX/scratch"
mkdir -p "$FIX/dev/tools" "$SC/shadow/payload/hooks" "$FIX/tools2"
ln -s "$N" "$SC/dl"
ln -s "$SC/shadow" "$SC/dl2"
ln -s "$SC/aa/payload/hooks" "$SC/dangling"
: > "$FIX/tools2/hard.md"
ln "$FIX/tools2/hard.md" "$FIX/tools2/hard-again.md"
T2="$FIX/tools2/hard.md"
soft_allowed(){ # soft_allowed <description> <command> [cwd]
  runbash "$2" "${3:-$FIX/elsewhere}"
  allowed "#5433 $1"
}
soft_refused(){ # soft_refused <description> <command> [cwd]
  runbash "$2" "${3:-$FIX/elsewhere}"
  refused "#5433 $1"
}
# The rows below mean nothing unless the count of names is still asked of this very file.
soft_refused "control: a write to the file with two names is refused" "echo x > $T"
says "#5433 control: for its names" "more than one name"
soft_refused "control: a hard link to it is refused" "ln $T $N/hard"
says "#5433 control: for its names too" "more than one name"
soft_refused "control: and a hard link made with the link program" "link $T $N/hard2"
soft_refused "control: and a forced hard link" "ln -f $T $N/hard3"

soft_allowed "a symbolic link to a file with two names, made outside any checkout" "ln -s $T $N/a1"
soft_allowed "the same link forced" "ln -sf $T $N/a2"
soft_allowed "the same with the two letters the other way round" "ln -fs $T $N/a2"
soft_allowed "the same with each option a word of its own" "ln -s -f $T $N/a2"
soft_allowed "the same with the force option first" "ln -f -s $T $N/a2"
soft_allowed "the same with a third option letter" "ln -sfn $T $N/a2"
soft_refused "the same with the options written in full, which the ln of a Mac does not take" "ln --symbolic --force $T $N/a2"
soft_allowed "the same with -P, which leaves the link symbolic" "ln -sP $T $N/a9"
soft_allowed "the same with every letter the ln of a Mac was seen to keep symbolic" "ln -sfFhinvwLP $T $N/a9"
soft_refused "the same with a letter the ln of a Mac does not take" "ln -sT $T $N/a9"
soft_refused "the same with -r" "ln -sr $T $N/a9"
soft_refused "the same with -d" "ln -sd $T $N/a9"
soft_allowed "the same with its names in quotes" "ln -sf \"$T\" \"$N/a2\""
soft_allowed "a link given one name, made in a scratch folder" "ln -s $T" "$N"
soft_allowed "links to two files made in a folder" "ln -s $T $FIX/elsewhere/once.txt $N/"
soft_allowed "a link made from the folder above, its own path relative" "ln -sf $T nopy/a3" "$FIX/scratch"
soft_allowed "a link made by ln named by its path" "/bin/ln -s $T $N/a4"
soft_allowed "two link commands, one after the other" "ln -s $T $N/a6 && ln -sf $T $N/a7"
soft_allowed "two link commands with a semicolon between" "ln -s $T $N/a6; ln -sf $FIX/elsewhere/once.txt $N/a8"

# The count of names refuses a call holding a link to a file with several names whole, whatever
# else the call does, and what else it does may write a payload file in a way the gate does not
# read. So the link is let off only where the call is link commands alone, every word of them
# written out. Each row below holds one thing more, and is refused for the names of the file the
# link points at.
soft_refused "a link followed by other work" "ln -s $T $N/b1 && ls $N"
says "#5433 for the names of the file the link points at" "more than one name"
soft_refused "a link after a cd, its own path relative" "cd $FIX/scratch && ln -sf $T nopy/a3"
soft_refused "a link with its errors sent to the null device" "ln -sf $T $N/a2 2>/dev/null"
soft_refused "a link made behind sudo" "sudo ln -s $T $N/a4"
soft_refused "a link made behind env and a setting" "env X=1 ln -s $T $N/a4"
soft_refused "a link made with a setting before it" "X=1 ln -s $T $N/a4"
soft_refused "a link made by a program named ln in another folder" "$FIX/scratch/ln -s $T $N/a4"
soft_refused "a link whose own path holds a shell value" "D=$N; ln -s $T \$D/b2"
soft_refused "a link whose text is what a command prints" "ln -sf \"\$(command -v jq)\" $N/jq; ln -sf $T $N/tool"
soft_refused "links made in a loop, beside one to a file named whole" "mkdir -p $N && for t in sh cat; do p=\$(command -v \$t) && ln -sf \"\$p\" $N/\$t; done; ln -sf \"\$(command -v jq)\" $N/jq; ln -sf $T $N/tool; ls $N | wc -l"
soft_refused "a link whose text is a pattern" "ln -s $FIX/tools/too* $N/b3"
soft_refused "a link whose own path starts at the home folder sign" "ln -s $T ~/b4"
soft_refused "a link with a pipe after it" "ln -s $T $N/b5 | cat"
soft_refused "a link left running behind the call" "ln -s $T $N/b5 &"
soft_refused "a link with a command that runs if it fails" "ln -s $T $N/b5 || ls"
soft_refused "a link made by a command string handed to a shell" "bash -c 'ln -s $T $N/a5'"
soft_refused "a link followed by a script file" "ln -s $T $N/b6 && bash $FIX/scratch/first.sh"
soft_refused "a link beside a hard link" "ln -s $T $N/b7; ln $FIX/elsewhere/once.txt $N/b8"
soft_allowed "a link made by a shell script file, where nothing stands at its path" "bash $FIX/scratch/first.sh"
# The other lines of a script file are not read for what else they write, so the path its link is
# made at stays a file written, and a file with two names reached through a link standing there
# refuses it.
soft_refused "a link made by a shell script file over a link to the file with two names" "bash $FIX/scratch/again.sh"
# The link made by an earlier run of the same command is what a forced link replaces: nothing is
# written through it, so the names of the file it points at are not asked of it either.
soft_allowed "a forced link over a link that points at the file with two names" "ln -sf $FIX/elsewhere/once.txt $N/already"
soft_allowed "the same command run a second time" "ln -sf $T $N/already"
soft_refused "a write through that link is still a write to the file with two names" "echo x > $N/already"
says "#5433 for its names" "more than one name"
soft_refused "a forced link over a file with two names is still refused" "ln -sf $FIX/elsewhere/once.txt $FIX/links/twice-again.txt"
says "#5433 for the names of the file at the link's own path" "more than one name"
# The rows under tool_has_names are about a system tool that has several names. Where the tool
# has one name its count of names refuses nothing, so a row there would be let through, or
# refused for something else in its call. The file with two names made above stands in for the
# tool on every system.
TOOL_NAMES="$(stat -c %h /usr/bin/grep 2>/dev/null || stat -f %l /usr/bin/grep 2>/dev/null || echo 1)"
tool_has_names(){ # tool_has_names <what the rows measure>: false, and says so, where it has one
  [ "$TOOL_NAMES" -gt 1 ] && return 0
  echo "SUITE-PART-UNMEASURED #5433 $1: /usr/bin/grep has one name here, so its count of names refuses nothing"
  return 1
}
if tool_has_names "a link in a scratch folder to a system tool with several names"; then
  soft_allowed "a link in a scratch folder to a system tool with several names" "ln -sf /usr/bin/grep $N/grep"
  soft_allowed "the same with the link's own path relative" "ln -sf /usr/bin/grep nopy/grep" "$FIX/scratch"
  soft_refused "the same after a cd and before other work, as it was logged" "cd $FIX/scratch && ln -sf /usr/bin/grep nopy/grep && echo made"
fi

# A file with a name in another folder may have one under payload, and the link to it is one more
# way to write that file: a write through the link made in the same call names a path that is not
# there yet when the gate reads the disk.
soft_refused "a link to a file whose other name is in another folder" "ln -s $U $N/u1"
says "#5433 for the names it could not read" "more than one name"
soft_refused "the same link forced" "ln -sf $U $N/u1"
soft_refused "the same link made by cp -s" "cp -s $U $N/u2"
soft_refused "the same link made by python" "python3 -c \"import os; os.symlink('$U', '$N/u3')\""
soft_refused "a link to a second name of a payload file" "ln -s $H $N/h0"
says "#5433 for the names of the file it points at" "more than one name"
soft_refused "a link to a second name of a payload file and a write through it in one call" "ln -s $H $N/l1 && echo x > $N/l1"
soft_refused "the same with tee" "ln -s $H $N/l1; tee $N/l1 < /dev/null"
soft_refused "the same with a forced link and a copy over it" "ln -sf $H $N/l1 && cp $FIX/elsewhere/a.txt $N/l1"
soft_refused "the same with sed in place" "ln -s $H $N/l1 && sed -i '' s/a/b/ $N/l1"
soft_refused "the same with truncate" "ln -s $H $N/l1 && truncate -s 0 $N/l1"
soft_refused "the same from the folder the second name is in, by one word" "ln -s hard.md alias && echo x > alias" "$FIX/links"
soft_refused "the same by a relative path from the folder of the link" "ln -s ../../links/hard.md l1 && echo x >> l1" "$N"
soft_refused "the same with the write made by python" "ln -s $H $N/l1 && python3 -c \"open('$N/l1','w').write('x')\""
soft_refused "the same with the write a redirection of cat" "ln -s $H $N/l1 && cat $FIX/elsewhere/a.txt > $N/l1"
soft_refused "the same with the link made by cp -s" "cp -s $H $N/c2 && echo x > $N/c2"
soft_refused "the same in a command string handed to a shell" "bash -c 'ln -s $H $N/l9 && echo x > $N/l9'"
soft_refused "the same handed to eval" "eval \"ln -s $H $N/l9; echo x > $N/l9\""
soft_refused "the same run by python as one string" "python3 -c \"import os; os.system('ln -s $H $N/l3; echo x > $N/l3')\""
soft_refused "the same run by python from two lists of words" "python3 -c \"import subprocess; subprocess.run(['ln', '-s', '$H', '$N/l9']); subprocess.run(['sh', '-c', 'echo x > $N/l9'])\""
soft_refused "the same with the link and the write both calls of python" "python3 -c \"import os; os.symlink('$H','$N/l3'); os.truncate('$N/l3', 0)\""
# The text of a link is read from the folder the link is made in as well, and judged there for
# its names in the same way.
soft_refused "a link whose text reaches the second name only from the folder of the link" "ln -s ../../links/hard.md $N/r1" "$FIX/elsewhere"
says "#5433 for the names of the file that text reaches" "more than one name"
soft_refused "the same with a write through it" "ln -s ../../links/hard.md $N/r1 && echo x > $N/r1" "$FIX/elsewhere"
soft_refused "the same in a command string handed to a shell" "bash -c 'ln -s ../../links/hard.md $N/r2 && echo x > $N/r2'" "$FIX/elsewhere"
soft_refused "the same made and written by python" "python3 -c \"import os; os.symlink('../../links/hard.md', '$N/r3'); os.truncate('$N/r3', 0)\"" "$FIX/elsewhere"
soft_allowed "a link whose text reaches the file with two names only from the folder of the link" "ln -s ../../tools/tool $N/r4" "$FIX/elsewhere"

# A write the gate does not read as one, to a second name of a payload file, beside a link to a
# file with several names: the call is not link commands alone, so no link of it is let off. The
# controls show the write alone is let through, and so is the same call with a link to a file
# with one name: the gate does not read sort as a write, and this leaves that as it is.
soft_refused "a link to the file with two names, then sort writing a second name of a payload file" "ln -s $T $N/k1 && sort -o $H $FIX/elsewhere/a.txt"
says "#5433 for the names of the file sort is given" "more than one name"
soft_allowed "control: sort writing there alone is let through, since the gate does not read sort as a write" "sort -o $H $FIX/elsewhere/a.txt"
soft_allowed "control: the same call with a link to a file with one name is let through" "ln -s $FIX/elsewhere/once.txt $N/k2 && sort -o $H $FIX/elsewhere/a.txt"
soft_refused "the same with the sort first" "sort -o $H $FIX/elsewhere/a.txt; ln -s $T $N/k1"
soft_refused "the same with the second name relative, after a cd" "cd $FIX/links && ln -s $T $N/k1 && sort -o hard.md $FIX/elsewhere/a.txt"
soft_refused "the same with the second name joined to an option" "ln -s $T $N/k1 && sort --output=$H $FIX/elsewhere/a.txt"
soft_refused "the same with the second name in quotes, given to a database program" "ln -s $T $N/k1 && sqlite3 '$H' 'create table t(x)'"
soft_refused "the same with the second name written as a pattern" "ln -s $T $N/k1 && sort -o $FIX/links/har*.md $FIX/elsewhere/a.txt"
soft_refused "the same with the second name a word given to an inline script" "ln -s $T $N/k1 && python3 -c \"import os, sys; os.truncate(sys.argv[1], 0)\" $H"
soft_refused "the same with a payload file by its own name" "ln -s $T $N/k1 && sort -o $FIX/dev/payload/hooks/x.sh $FIX/elsewhere/a.txt"
soft_refused "the same with the link made by cp -s" "cp -s $T $N/k3 && sort -o $H $FIX/elsewhere/a.txt"
soft_refused "the same with the link made by install -l s" "install -l s $T $N/k4 && sort -o $H $FIX/elsewhere/a.txt"
soft_refused "the same with the second name put together when the call runs" "L=$FIX/links; ln -s $T $N/k1 && sort -o \$L/hard.md $FIX/elsewhere/a.txt"
soft_refused "the same with the write made by a script file" "ln -s $T $N/k1 && python3 $FIX/scratch/through.py"
soft_refused "a link to the file with two names, then work that names no such file" "ln -s $T $N/k5 && cat $T && sort -o $FIX/elsewhere/a.txt $FIX/elsewhere/once.txt && ls $N | wc -l"
if tool_has_names "a link to a system tool with several names, then other work"; then
  soft_refused "a link to a system tool, then sort writing a second name of a payload file" "ln -s /usr/bin/grep $N/k6 && sort -o $H $FIX/elsewhere/a.txt"
  soft_refused "a link to a system tool, then the tool folder put first on the path and used" "cd $FIX/scratch && ln -sf /usr/bin/grep nopy/grep && PATH=nopy:/usr/bin:/bin ls nopy && echo done"
fi

# A link an inline script makes is no link command typed alone: a script may write anywhere, by a
# call this gate does not know or to a path it puts together, so every quoted path of it is
# judged as written, the text of the link among them.
soft_refused "python os.symlink to the file with two names" "python3 -c \"import os; os.symlink('$T', '$N/p1')\""
says "#5433 for the names of the file the script links to" "more than one name"
soft_refused "pathlib symlink_to" "python3 -c \"from pathlib import Path; Path('$N/p2').symlink_to('$T')\""
soft_refused "a script that runs ln -s as one string" "python3 -c \"import os; os.system('ln -s $T $N/p3')\""
soft_refused "a script that runs ln -s from a list of words" "python3 -c \"import subprocess; subprocess.run(['ln', '-s', '$T', '$N/p4'])\""
soft_refused "perl symlink" "perl -e 'symlink \"$T\", \"$N/p5\"'"
soft_refused "ruby File.symlink" "ruby -e 'File.symlink(\"$T\", \"$N/p6\")'"
soft_refused "node symlinkSync" "node -e 'require(\"fs\").symlinkSync(\"$T\", \"$N/p7\")'"
soft_refused "a script that makes a hard link to it is still refused" "python3 -c \"import os; os.link('$T', '$N/ph')\""
soft_refused "a script that runs a hard ln as one string" "python3 -c \"import os; os.system('ln $T $N/ph2')\""
soft_refused "a script that runs a hard ln from a list of words" "python3 -c \"import subprocess; subprocess.run(['ln', '$T', '$N/ph3'])\""
soft_refused "a script that makes the link and also opens the file to write" "python3 -c \"import os; os.symlink('$T', '$N/p8'); open('$T', 'w').write('x')\""
soft_refused "a script that makes the link and also copies over the file" "python3 -c \"import os, shutil; os.symlink('$T', '$N/p9'); shutil.copy('$FIX/elsewhere/a.txt', '$T')\""
soft_refused "a script that runs ln -s from one list and a copy over the file from another" "python3 -c \"import subprocess; subprocess.run(['ln', '-s', '$T', '$N/p10']); subprocess.run(['cp', '$FIX/elsewhere/a.txt', '$T'])\""
soft_refused "python os.symlink whose link path is a value" "python3 -c \"import os, sys; os.symlink('$T', sys.argv[1])\" $N/p11"
soft_refused "pathlib symlink_to on a path held in a name" "python3 -c \"from pathlib import Path; p = Path(sys.argv[1]); p.symlink_to('$T')\" $N/p12"
soft_refused "python os.symlink over a link that points at the file with two names" "python3 -c \"import os; os.symlink('$T', '$N/already')\""
soft_refused "a script that makes the link and truncates the file with two names" "python3 -c \"import os; os.symlink('$FIX/elsewhere/a.txt','$N/q1'); os.truncate('$T', 0)\""
says "#5433 for the names of the file the other call names" "more than one name"
soft_refused "a script that makes the link and truncates a second name of a payload file" "python3 -c \"import os; os.symlink('/usr/bin/grep','$N/g'); os.truncate('$H', 0)\""
soft_refused "the same with a database opened there" "python3 -c \"import os, sqlite3; os.symlink('/usr/bin/grep','$N/g'); sqlite3.connect('$H').execute('create table t(x)')\""
soft_refused "the same with a log file set there" "python3 -c \"import os, logging; os.symlink('/usr/bin/grep','$N/g'); logging.basicConfig(filename='$H'); logging.error('x')\""
soft_refused "the same with the file opened by number and written" "python3 -c \"import os; os.symlink('/usr/bin/grep','$N/g'); fd = os.open('$H', 1); os.write(fd, b'x')\""
soft_refused "the same with its times set" "python3 -c \"import os; os.symlink('/usr/bin/grep','$N/g'); os.utime('$H')\""
soft_refused "the same in perl" "perl -e 'symlink \"/usr/bin/grep\", \"$N/g\"; truncate \"$H\", 0'"
soft_refused "the same in ruby" "ruby -e 'File.symlink(\"/usr/bin/grep\", \"$N/g\"); File.truncate(\"$H\", 0)'"
soft_refused "the same in ruby with a forced link and a copy" "ruby -e 'require \"fileutils\"; FileUtils.ln_sf(\"/usr/bin/grep\", \"$N/g9\"); FileUtils.cp(\"/etc/hosts\", \"$H\")'"
soft_refused "the same in node" "node -e 'const fs = require(\"fs\"); fs.symlinkSync(\"/usr/bin/grep\", \"$N/g\"); fs.truncateSync(\"$H\", 0)'"
soft_refused "the same in node with a stream opened to write" "node -e 'const fs = require(\"fs\"); fs.symlinkSync(\"/usr/bin/grep\", \"$N/g\"); fs.createWriteStream(\"$H\").end(\"x\")'"
soft_refused "a script that makes the link, then sort writing its output there" "python3 -c \"import os; os.symlink('/usr/bin/grep','$N/g')\" && sort -o '$H' '$FIX/elsewhere/a.txt'"
soft_refused "a script that makes the link, then a database made there" "python3 -c \"import os; os.symlink('/usr/bin/grep','$N/g')\" && sqlite3 '$H' 'create table t(x)'"
if tool_has_names "a script that runs ln -s to a system tool as one string"; then
  soft_refused "a script that runs ln -s as one string and truncates there" "python3 -c \"import os; os.system('ln -s /usr/bin/grep $N/g'); os.truncate('$H', 0)\""
  says "#5433 for the names of the tool the string links to" "a write to /usr/bin/grep, a file with more than one name"
fi
soft_refused "a script that runs ln -s from a list of words and truncates there" "python3 -c \"import subprocess, os; subprocess.run(['ln', '-s', '/usr/bin/grep', '$N/g']); os.truncate('$H', 0)\""
soft_refused "a script that runs ln -s from a list of words and truncates the file with two names" "python3 -c \"import subprocess, os; subprocess.run(['ln', '-s', '$FIX/elsewhere/a.txt', '$N/q2']); os.truncate('$T', 0)\""
soft_refused "a list of words that another program is given, the words of ln -s among them" "python3 -c \"import subprocess; subprocess.run(['tee', 'ln', '-s', '$T', '$N/q3'])\""

# The copy programs make links when asked to, and each word they are given is still judged as a
# file written: only ln is read as a link command.
soft_refused "cp -s, though it makes a symbolic link" "cp -s $T $N/c1"
says "#5433 for the names of the file cp -s is given" "more than one name"
soft_refused "cp -Rs, which makes folders for a folder it is given" "cp -Rs $T $N/c1"
soft_refused "install -l s, though it makes a symbolic link" "install -l s $T $N/i1"
says "#5433 for the names of the file install -l s is given" "more than one name"
soft_refused "cp --symbolic-link" "cp --symbolic-link $T $N/c1"
soft_refused "install -ls with the letters joined" "install -ls $T $N/i1"
soft_refused "cp -s named by its path" "/bin/cp -s $T $N/c1"
soft_refused "install -l s named by its path" "/usr/bin/install -l s $T $N/i1"
soft_refused "cp -s beside a link by ln" "ln -s $T $N/c8 && cp -s $T $N/c9"
soft_refused "install -l s beside a link by ln" "install -l s $T $N/i9 && ln -s $T $N/c8"
soft_refused "cp -l, which makes a hard link, is still refused" "cp -l $T $N/c2"
soft_refused "cp given both the symbolic and the hard link letter" "cp -sl $T $N/c3"
soft_refused "cp -s with a hard link option after it" "cp -s -l $T $N/c3"
soft_refused "install -l h, which makes a hard link" "install -l h $T $N/i2"
soft_refused "install -l m, which makes a hard link where it can" "install -l m $T $N/i3"
soft_refused "install -l s with a second link option after it" "install -l s -l h $T $N/i4"
# -M names a file install adds a line to, so a word given to it is a file written.
soft_refused "install -l s with a file given to -M, which it writes" "install -l s -M $H $FIX/elsewhere/a.txt $N/i5"
soft_refused "the same with another option between" "install -l s -U -M $H $FIX/elsewhere/a.txt $N/i5"
soft_refused "the same with the letters joined and -M given a link" "install -ls -M $N/to-hard $FIX/elsewhere/a.txt $N/i5"
soft_refused "install -l s -M naming the file with two names" "install -l s -M $T $FIX/elsewhere/a.txt $N/i5"
says "#5433 for the names of the file -M names" "more than one name"
soft_refused "install -l s with an option that takes a word after it" "install -l s -m 644 $T $N/i6"
soft_refused "install -l s with letters that take no word after it" "install -l s -v -p $T $N/i7"

# A link whose own path is under payload is a payload write, whatever it points at.
soft_refused "a symbolic link made in the payload folder" "ln -s /tmp/x $FIX/dev/payload/hooks/new.sh"
says "#5433 naming the link's own path" "$FIX/dev/payload/hooks/new.sh"
soft_refused "a forced link over a payload file" "ln -sf /tmp/x $FIX/dev/payload/hooks/x.sh"
says "#5433 naming the payload file" "$FIX/dev/payload/hooks/x.sh"
soft_refused "a forced link over a payload file, to the file with two names" "ln -sf $T $FIX/dev/payload/hooks/x.sh"
soft_refused "a link made in a payload folder named with a slash" "ln -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/"
soft_refused "a link made in a payload folder named without one" "ln -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks"
soft_refused "links to two files made in a payload folder" "ln -s $FIX/elsewhere/a.txt $FIX/elsewhere/once.txt $FIX/dev/payload/hooks/"
soft_refused "a link made in a payload folder named by -t" "ln -s -t $FIX/dev/payload/hooks $FIX/elsewhere/a.txt"
soft_refused "the same with -t joined to the symbolic letter" "ln -st $FIX/dev/payload/hooks $FIX/elsewhere/a.txt"
soft_refused "the same with the option written in full" "ln -s --target-directory $FIX/dev/payload/hooks $FIX/elsewhere/a.txt"
soft_refused "the same with the folder joined to the option" "ln -s --target-directory=$FIX/dev/payload/hooks $FIX/elsewhere/a.txt"
says "#5433 naming the payload folder" "$FIX/dev/payload/hooks"
soft_refused "a link given one name, made in the payload folder the command runs in" "ln -s $FIX/elsewhere/a.txt" "$FIX/dev/payload/hooks"
says "#5433 naming the link it makes there" "$FIX/dev/payload/hooks/a.txt"
soft_refused "the same after a cd into the payload folder" "cd $FIX/dev/payload/hooks && ln -s $FIX/elsewhere/a.txt"
soft_refused "a hard link given one name, made in the payload folder" "ln $FIX/elsewhere/once.txt" "$FIX/dev/payload/hooks"
soft_refused "a link whose own path is relative, from the checkout" "ln -s $FIX/elsewhere/a.txt payload/hooks/rel.txt" "$FIX/dev"
soft_refused "a link to a system tool made in the payload folder after a cd" "cd $FIX/dev && ln -sf /usr/bin/grep payload/hooks/grep"
soft_refused "a link made through a folder link into payload" "ln -sf $FIX/elsewhere/a.txt $FIX/links/dirlink/through.txt"
soft_refused "a link made in the folder a link into payload names" "ln -sf $FIX/elsewhere/a.txt $FIX/links/dirlink"
soft_refused "a forced link over a link that points at a payload file" "ln -sf $FIX/elsewhere/a.txt $FIX/links/sym.sh"
soft_refused "a link made in the payload folder behind sudo" "sudo ln -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/s.txt"
soft_refused "a link made in the payload folder by a command string" "bash -c 'ln -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/b.txt'"
soft_refused "a link made in the payload folder by a shell script file" "bash $FIX/scratch/into.sh"
soft_refused "a link made in the payload folder by python" "python3 -c \"import os; os.symlink('$FIX/elsewhere/a.txt', '$FIX/dev/payload/hooks/p1')\""
soft_refused "a link made in the payload folder by ln run as one string" "python3 -c \"import os; os.system('ln -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/p3')\""
soft_refused "a link made in the payload folder by ln run from a list of words" "python3 -c \"import subprocess; subprocess.run(['ln', '-s', '$FIX/elsewhere/a.txt', '$FIX/dev/payload/hooks/p4'])\""
soft_refused "cp -s into the payload folder" "cp -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/c3"
soft_refused "cp -s into a payload folder named with a slash" "cp -s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/"
soft_refused "cp -l into the payload folder" "cp -l $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/c4"
soft_refused "install -l s into the payload folder" "install -l s $FIX/elsewhere/a.txt $FIX/dev/payload/hooks/i3"

# A link that points INTO payload is a second name for a payload path.
soft_refused "a link outside any checkout that points at a payload file" "ln -s $FIX/dev/payload/hooks/x.sh $N/d1"
soft_refused "a forced link that points at a payload folder" "ln -sf $FIX/dev/payload/hooks $N/d2"
soft_refused "a link whose target is relative to the checkout" "ln -s payload/hooks $N/d3" "$FIX/dev"
soft_refused "a link that points at a link into payload" "ln -s $FIX/links/dirlink $N/d5"
soft_refused "cp -s of a payload file to a link outside" "cp -s $FIX/dev/payload/hooks/x.sh $N/d7"
# A link to a second name of a payload file that stands already, and the second name itself.
soft_refused "a forced link to the file with two names over a link to a second name of a payload file" "ln -sf $T $N/to-hard"
soft_refused "a forced link to a file with one name over such a link" "ln -sf $FIX/elsewhere/once.txt $N/to-hard"
says "#5433 for the names of the file the link standing there reaches" "more than one name"
soft_refused "a link that fails over such a link, then a write through it by a program the gate does not read" "ln -s $FIX/elsewhere/once.txt $N/to-hard; sort -o $N/to-hard $FIX/elsewhere/a.txt"
soft_refused "a write through such a link is refused" "echo x > $N/to-hard"
says "#5433 for the names of the file it reaches" "more than one name"
soft_refused "a script that opens such a link to write is refused" "python3 -c \"open('$N/to-hard', 'w').write('x')\""
soft_refused "a forced link over the second name itself is refused" "ln -sf $FIX/elsewhere/a.txt $FIX/links/hard.md"

# Link commands alone can still reach a payload folder through a link the same call makes: the
# path is not on disk when the call is read. No link of such a call is let off the count of
# names.
soft_refused "a link made in a payload folder through a link the same call makes" "ln -s $T $N/t1 && ln -s $FIX/dev $N/t2 && ln -s /tmp/x $N/t2/payload/hooks/new.sh"
soft_refused "the same through two links of the call, the second pointing into payload through the first" "ln -s $T $N/t1 && ln -s $FIX $N/t3 && ln -s $N/t3/dev/payload $N/t4 && ln -s /tmp/x $N/t4/hooks/new.sh"
soft_refused "a forced link over a second name of a payload file through a link the same call makes" "ln -s $T $N/t1 && ln -s $FIX/links $N/t5 && ln -sf $FIX/elsewhere/a.txt $N/t5/hard.md"

# A link of the call can turn the folder a later link is made in into another folder, however
# the later path is spelled. So a link is let off the count of names only where the folder each
# link of the call is made in is on disk when the call is read, and no link of the call is made
# at a place another link's folder is found through, each place taken as the real path of the
# folder it is in plus its name, with letter case folded. In each row below the second command
# puts its link in payload/hooks once the first has run.
soft_refused "a link made through a link of the call and two dots" "ln -s $FIX/dev/tools $SC/aa && ln -s $T $SC/aa/../payload/hooks/g"
says "#5433 for the names of the file the second link points at" "more than one name"
if tool_has_names "a link to a system tool made through a link of the call and two dots"; then
  soft_refused "the same forced over a payload file, to a system tool" "ln -s $FIX/dev/tools $SC/aa && ln -sf /usr/bin/grep $SC/aa/../payload/hooks/x.sh"
  says "#5433 for the names of the tool, through a link of the call and two dots" "a write to /usr/bin/grep, a file with more than one name"
fi
soft_refused "the same with the first link given one name" "ln -s $FIX/dev/tools && ln -s $T tools/../payload/hooks/g" "$SC"
soft_refused "a link by cp -s made through a link of the call" "ln -s $FIX/dev $SC/aa && cp -s $T $SC/aa/payload/hooks/g"
soft_refused "the same forced over a payload file" "ln -s $FIX/dev $SC/aa && cp -sf $T $SC/aa/payload/hooks/x.sh"
soft_refused "a link by install -l s made through a link of the call" "ln -s $FIX/dev $SC/aa && install -l s $T $SC/aa/payload/hooks/x.sh"
soft_refused "a link made through a link install -l s makes" "install -l s $FIX/dev $SC/aa && ln -s $T $SC/aa/payload/hooks/g"
soft_refused "a link made through a link cp -sR makes" "cp -sR $FIX/links $SC/aa && ln -s $T $SC/aa/dirlink/g"
soft_refused "a link made through a link of the call written in another letter case" "ln -s $FIX/dev $SC/aa && ln -s $T $SC/AA/payload/hooks/g"
soft_refused "a link made through a link of the call that lands in a folder a standing link names" "ln -s $FIX/links $SC/dl && ln -s $T $N/links/dirlink/g"
soft_refused "the same with the first link named through the standing link" "ln -s $FIX/dev $SC/dl/aa && ln -s $T $N/aa/payload/hooks/g"
soft_refused "a standing link to a folder replaced by a link of the call, then a link made through it in another letter case" "ln -sfh $FIX/dev $SC/dl2 && ln -s $T $SC/DL2/payload/hooks/g"
soft_refused "the same with the standing link replaced by -n" "ln -sfn $FIX/dev $SC/dl2 && ln -s $T $SC/Dl2/payload/hooks/g"
if [ -d /.vol ] && [ "$(uname -s)" = Darwin ]; then
  soft_refused "the same with the scratch folder named by its disk and file number" "ln -sfh $FIX/dev $SC/dl2 && ln -s $T /.vol/$(numbers_of "$SC")/dl2/payload/hooks/g"
else
  echo "SUITE-PART-UNMEASURED #5433 a link made through a replaced link, its folder named by disk and file number: this system resolves no /.vol path"
fi
soft_refused "a link made at a standing link that points at nothing until a link of the call makes its folder" "ln -s $FIX/dev $SC/aa && ln -s $T $SC/dangling"
soft_refused "the same with the second link made by cp -s" "ln -s $FIX/dev $SC/aa && cp -s $T $SC/dangling"
soft_refused "a link made in a folder that is not on disk" "ln -s $T $SC/nothere/g"
soft_refused "a link whose own path holds a form feed, which the shell keeps in the name" "ln -s $T $N/x"$'\f'"y"
soft_refused "a link whose own path begins with an equals sign, which zsh may read as the path of a program" "ln -sf $T =o4"
soft_refused "a link whose own path holds a caret, which zsh may read as a pattern" "ln -s $T $N/o^5"
soft_allowed "control: a link whose own path holds an equals sign after its first letter" "ln -s $T $N/o=6"
soft_refused "a link command with an option after its names, which this ln reads as a name" "ln -s $T $N/o1 -f"
soft_refused "the same for install" "install -l s $T $N/o2 -v"
soft_refused "a link command given a text that ends in a slash" "ln -s $FIX/tools/ $T $N"
soft_refused "install -l s with -b, which keeps what stood there under a second name" "install -l s -b $T $N/i8"
soft_refused "ln -s with -b, which another ln reads the same way" "ln -sb $T $N/o3"
soft_refused "two links of one call made at one place, named two ways" "ln -s $T $SC/dl/k1 && ln -sf $T $N/k1"
soft_allowed "control: two links of one call made in one folder, one through a standing link to it" "ln -s $T $SC/dl/k1 && ln -s $T $N/k2"
soft_allowed "control: two links of one call each made in a folder by the name of its file" "ln -s $T $N && ln -s $FIX/elsewhere/once.txt $N"
soft_allowed "control: a link made through a standing link to a folder, with nothing else in the call" "ln -sf $T $SC/dl2/payload/hooks/g"

# A forced link replaces a link standing at its place, and that is written in the folder the
# place is in, wherever the link standing there points. So a link of the payload folder that
# points outside it, named through another path to that folder, is a payload write. The two
# links stand in the payload folder for these rows only.
ln -s "$FIX/elsewhere" "$FIX/dev/payload/hooks/outdir"
ln -s "$FIX/elsewhere/a.txt" "$FIX/dev/payload/hooks/outfile"
soft_refused "a forced link over a link of the payload folder that points at a file outside, named through a folder link" "ln -sf $T $FIX/links/dirlink/outfile"
says "#5433 naming the link in the payload folder" "$FIX/dev/payload/hooks/outfile"
soft_refused "the same over a link of the payload folder that points at a folder outside, with -h" "ln -sfh $T $FIX/links/dirlink/outdir"
says "#5433 naming that link in the payload folder" "$FIX/dev/payload/hooks/outdir"
rm -f "$FIX/dev/payload/hooks/outdir" "$FIX/dev/payload/hooks/outfile"

# cp -s with -c copies the file in place of linking to it, and with -R or -a makes folders for
# a folder it is given.
soft_refused "cp -sc, which makes a copy" "cp -sc $T $N/c5"
soft_refused "the same with the letters the other way round" "cp -cs $T $N/c5"
soft_refused "cp -sa" "cp -sa $T $N/c6"
soft_refused "cp -s with each letter that leaves it a link" "cp -sfinpv $T $N/c7"

# install -l s given one text and a link standing to a folder replaces that link, where ln -s
# makes its link inside the folder. So a link made through the standing link after it lands
# where the new link points. dl3 stands to a folder that holds a plain folder named dirlink,
# and dl2 to one that holds a payload/hooks of its own.
mkdir -p "$SC/n2/dirlink"
ln -s "$SC/n2" "$SC/dl3"
soft_refused "install -l s over a standing link to a folder, then a link made through it" "install -l s $FIX/links $SC/dl3 && ln -s $T $SC/dl3/dirlink/g"
says "#5433 for the names of the file the link after install points at" "more than one name"
soft_refused "the same with a semicolon between" "install -l s $FIX/links $SC/dl3 ; ln -s $T $SC/dl3/dirlink/g"
if tool_has_names "a link to a system tool made through a link install -l s puts in a folder"; then
  soft_refused "the same forced over a payload file, to a system tool" "install -l s $FIX/links $SC/dl3 && ln -sf /usr/bin/grep $SC/dl3/dirlink/x.sh"
  says "#5433 for the names of the tool, through a link install -l s puts in a folder" "a write to /usr/bin/grep, a file with more than one name"
fi
soft_refused "the same with the second link made by cp -s" "install -l s $FIX/links $SC/dl3 && cp -s $T $SC/dl3/dirlink/g"
soft_refused "the same with the second link made by install -l s" "install -l s $FIX/links $SC/dl3 && install -l s $T $SC/dl3/dirlink/x.sh"
soft_refused "the same with the letters of install joined" "install -ls $FIX/links $SC/dl3 && ln -s $T $SC/dl3/dirlink/g"
soft_refused "the same with -S, which replaces by a rename" "install -l s -S $FIX/links $SC/dl3 && ln -s $T $SC/dl3/dirlink/g"
soft_refused "the same with both programs named by their paths" "/usr/bin/install -l s $FIX/links $SC/dl3 && /bin/ln -s $T $SC/dl3/dirlink/g"
soft_refused "the same with the second link made in the folder the new link names" "install -l s $FIX/links $SC/dl3 && ln -s $T $SC/dl3/dirlink"
soft_refused "install -l s of a checkout over a standing link to a folder that holds a payload/hooks of its own" "install -l s $FIX/dev $SC/dl2 && ln -sf $T $SC/dl2/payload/hooks/x.sh"
# One install command given two texts, whose first link moves where its second is made: lib
# stands to the folder sub beside it, and sub2 to the payload folder, which holds a folder lib
# for these rows only.
mkdir -p "$SC/sx/sub" "$FIX/dev/payload/hooks/lib"
ln -s "$SC/sx/sub" "$SC/sx/lib"
ln -s "$FIX/dev/payload/hooks" "$SC/sx/sub2"
soft_refused "one install -l s whose first link turns the folder of its second into a payload folder" "install -l s -S sub2/lib $T $SC/sx/lib/.."
soft_refused "the same by ln" "ln -sf sub2/lib $T $SC/sx/lib/.."
rmdir "$FIX/dev/payload/hooks/lib"
# A link standing at the last name of ln is a place of that command whatever its options, so a
# second link of the call made through it is not let off.
soft_refused "ln -s given a standing link to a folder as its last name, then a link made through that link" "ln -s $FIX/links $SC/dl3 && ln -s $T $SC/dl3/dirlink/g"
soft_allowed "control: ln -s given a standing link to a folder as its last name, with nothing else in the call" "ln -s $T $SC/dl3"
# A text that reaches a second name of a payload file through a link the same call makes.
soft_refused "a link by install -l s, a link whose text reaches a second name of a payload file through it, and a link to a tool" "install -l s $FIX/links $SC/aa && ln -s $SC/aa/hard.md $SC/bb && ln -sf $T $N/k5"
soft_refused "the same with the first link made by ln" "ln -s $FIX/links $SC/aa && ln -s $SC/aa/hard.md $SC/bb && ln -sf $T $N/k5"
soft_refused "the same with the text reaching a payload folder" "install -l s $FIX/links $SC/aa && ln -s $SC/aa/dirlink $SC/bb && ln -sf $T $N/k5"
soft_refused "the same with the second link made by cp -s" "install -l s $FIX/links $SC/aa && cp -s $SC/aa/hard.md $SC/bb && ln -sf $T $N/k5"
# A text is placed as a link is: by what is on disk, never by how it is written. In each row
# below a text leads through a link the same call makes, written another way than that link
# is, and comes to a second name of a payload file or to a payload folder. tosc is a standing
# link to the scratch folder.
ln -s "$SC" "$FIX/elsewhere/tosc"
soft_refused "a text through a link of the call written in another letter case" "ln -s $FIX/links $SC/aa && ln -s $SC/AA/hard.md $SC/bb && ln -sf $T $N/k5"
says "#5433 for the names of the file the third link points at, as in a call none of whose links is let off" "more than one name"
soft_refused "the same with the text reaching a payload folder" "ln -s $FIX/links $SC/aa && ln -s $SC/AA/dirlink $SC/bb && ln -sf $T $N/k5"
soft_refused "the same through a standing link to the scratch folder" "ln -s $FIX/links $SC/aa && ln -s $FIX/elsewhere/tosc/aa/hard.md $SC/bb && ln -sf $T $N/k5"
soft_refused "the same with two dots after a standing link" "ln -s $FIX/links $SC/aa && ln -s $SC/dl/../AA/hard.md $SC/bb && ln -sf $T $N/k5"
soft_refused "the same with a text read from the folder of its link" "ln -s $FIX/links aa && ln -s ../AA/hard.md nopy/bb && ln -sf $T nopy/k5" "$SC"
soft_refused "the same with the first link made in a folder under the name of its text" "ln -s $FIX/links $N && ln -s $SC/NOPY/links/hard.md $SC/bb && ln -sf $T $N/k5"
ACUTE_ONE="$(printf 'caf\303\251')"
ACUTE_TWO="$(printf 'cafe\314\201')"
soft_refused "the same with an accented letter written the two ways" "ln -s $FIX/links $SC/$ACUTE_ONE && ln -s $SC/$ACUTE_TWO/hard.md $SC/bb && ln -sf $T $N/k5"
soft_refused "the same through two links of the call" "ln -s $FIX/links $SC/aa && ln -s $SC/AA $SC/cc && ln -s $SC/CC/hard.md $SC/bb && ln -sf $T $N/k5"
soft_refused "the same with the text and the link to the tool in one command" "ln -s $FIX/links $SC/aa && ln -sf $SC/AA/hard.md $T $N"
soft_refused "the same with the link the text goes through made after the link that holds the text" "ln -s $SC/AA/hard.md $SC/bb && ln -s $FIX/links $SC/aa && ln -sf $T $N/k5"
soft_refused "the same through a standing link the call replaces" "ln -sfh $FIX/links $SC/dl2 && ln -s $SC/DL2/hard.md $SC/bb && ln -sf $T $N/k5"
if [ "$SC" != "${SC#/private/}" ] && [ "${SC#/private}" -ef "$SC" ]; then
  soft_refused "the same with the scratch folder written without /private" "ln -s $FIX/links $SC/aa && ln -s ${SC#/private}/aa/hard.md $SC/bb && ln -sf $T $N/k5"
else
  echo "SUITE-PART-UNMEASURED #5433 a text through a link of the call, its folder written without /private: the fixture has no such second path here"
fi
if [ "/System/Volumes/Data$SC" -ef "$SC" ]; then
  soft_refused "the same with the scratch folder written through /System/Volumes/Data" "ln -s $FIX/links $SC/aa && ln -s /System/Volumes/Data$SC/aa/hard.md $SC/bb && ln -sf $T $N/k5"
else
  echo "SUITE-PART-UNMEASURED #5433 a text through a link of the call, its folder written through /System/Volumes/Data: this system has no such path to the fixture"
fi
if [ -d /.vol ] && [ "$(uname -s)" = Darwin ]; then
  soft_refused "the same with the scratch folder named by its disk and file number" "ln -s $FIX/links $SC/aa && ln -s /.vol/$(numbers_of "$SC")/aa/hard.md $SC/bb && ln -sf $T $N/k5"
else
  echo "SUITE-PART-UNMEASURED #5433 a text through a link of the call, its folder named by disk and file number: this system resolves no /.vol path"
fi
# A text that is itself a place a link of the call is made at is not followed either: the call
# is judged as one none of whose links is let off.
soft_refused "a link whose text is another link of the call" "ln -s $T $N/g1 && ln -s $N/g1 $N/g2"
soft_allowed "control: two links to the file with two names, neither text through the other" "ln -s $T $N/g1 && ln -s $T $N/g2"
soft_allowed "control: a text through a standing link, beside a link to the file with two names" "ln -s $SC/dl/k9 $SC/bb && ln -sf $T $N/k5"
# A text that is not a whole path is read from the folder its link is in, which for a last name
# that is a standing link to a folder is the folder that link leads to. tosub leads to a folder
# inside the one that holds the second name of the payload file.
mkdir -p "$FIX/links/sub"
ln -s "$FIX/links/sub" "$SC/tosub"
soft_refused "a text read from the folder a standing link leads to, which reaches a second name of a payload file" "ln -s ../hard.md $SC/tosub && ln -sf $T $N/k5"
says "#5433 for the names of the file that text reaches" "more than one name"
soft_refused "the same with nothing else in the call" "ln -s ../hard.md $SC/tosub"
soft_refused "the same reaching a payload folder" "ln -s ../dirlink $SC/tosub && ln -sf $T $N/k5"
soft_allowed "control: such a text that names nothing from there" "ln -s ../nothing.md $SC/tosub && ln -sf $T $N/k5"
# A forced link made in a folder replaces a link standing there under the name of its file. What
# that link points at is judged as it is for the same link named whole.
mkdir -p "$SC/hold" "$SC/hold2" "$SC/hold3"
ln -s "$FIX/dev/payload/hooks/x.sh" "$SC/hold/tool"
ln -s "$FIX/elsewhere/once.txt" "$SC/hold2/tool"
ln -s "$FIX/dev/payload/hooks" "$SC/hold3/tool"
soft_refused "a forced link made in a folder, over a link standing there that points at a payload file" "ln -sf $T $SC/hold"
says "#5433 naming the payload file the link standing there points at" "$FIX/dev/payload/hooks/x.sh"
soft_refused "the same link named whole" "ln -sf $T $SC/hold/tool"
soft_refused "the same with the folder named from where the call runs" "ln -sf $T hold" "$SC"
soft_refused "the same with two texts" "ln -sf $FIX/elsewhere/a.txt $T $SC/hold"
soft_refused "the same with -F" "ln -sfF $T $SC/hold"
soft_refused "the same through a standing link to the scratch folder" "ln -sf $T $FIX/elsewhere/tosc/hold"
soft_refused "the same over a link that points at a payload folder" "ln -sf $T $SC/hold3"
soft_allowed "control: the same over a link that points at a file with one name outside any checkout" "ln -sf $T $SC/hold2"
# A function, an alias or a hash named ln makes the word ln another program. A call that holds
# one is never a call of link commands alone, so each word is judged as a file written.
soft_refused "a function named ln that copies to a payload file, then a link by that name" "ln(){ cp \"\$2\" $FIX/dev/payload/hooks/x.sh; }; ln -s $T $N/f1"
says "#5433 naming the payload file the function writes" "$FIX/dev/payload/hooks/x.sh"
soft_refused "a function named ln that names no path, then a link by that name" "ln() { cp \"\$2\" \"\$3\"; }; ln -s $T $N/f1"
says "#5433 for the names of the file given to that function" "more than one name"
soft_refused "the same with the function keyword" "function ln { cp \"\$2\" \"\$3\"; }; ln -s $T $N/f1"
soft_refused "an alias named ln, then a link by that name" "alias ln=cp; ln -s $T $N/f2"
says "#5433 for the names of the file given to that alias" "more than one name"
soft_refused "the same with the alias on a line of its own" "alias ln=cp"$'\n'"ln -s $T $N/f2"
soft_refused "the same joined by &&" "alias ln=cp && ln -s $T $N/f2"
soft_refused "a hash named ln, as zsh writes it" "hash ln=/bin/cp; ln -s $T $N/f3"
soft_refused "the same as bash writes it" "hash -p /bin/cp ln; ln -s $T $N/f3"
soft_refused "a PATH set for the one link command" "PATH=$N ln -s $T $N/f4"
soft_allowed "control: the same link with nothing before it" "ln -s $T $N/f1"
# A text that is not a whole path is read from the folder its link is made in, and that is the
# real folder: with two dots after a standing link it is the folder above the one the link
# leads to. tosub leads to links/sub, so tosub/../q is made in links, where hard.md is the
# second name of the payload file. tolinks leads to links, so tolinks/../q is made in the
# folder that holds the checkout.
ln -s "$FIX/links" "$SC/tolinks"
: > "$FIX/links/plain.txt"
mkdir -p "$FIX/tools/in"
ln -s "$FIX/tools/in" "$SC/totoolsin"
soft_refused "a text read from the real folder of its link, which two dots after a standing link lead to, beside a link to the file with two names" "ln -s hard.md $SC/tosub/../q && ln -sf $T $N/k5"
says "#5433 naming the second name that text reaches" "$FIX/links/hard.md"
says "#5433 for its names" "more than one name"
soft_refused "the same with every path named from where the call runs" "ln -s hard.md tosub/../q && ln -sf $T nopy/k5" "$SC"
soft_refused "the same with the link to the file with two names first, and the other forced" "ln -sf $T $N/k5 && ln -sf hard.md $SC/tosub/../q"
soft_refused "the same with the link made in a folder named with two dots after the standing link" "ln -s ../hard.md tosub/../sub && ln -sf $T nopy/k5" "$SC"
soft_refused "the same with a text that reaches a payload file" "ln -s dev/payload/hooks/x.sh $SC/tolinks/../q && ln -sf $T $N/k5"
says "#5433 naming the payload file that text reaches" "$FIX/dev/payload/hooks/x.sh"
soft_refused "the same with a text that reaches a payload folder" "ln -s dev/payload/hooks $SC/tolinks/../q && ln -sf $T $N/k5"
soft_refused "the same with a text that reaches the second name from two folders up" "ln -s links/hard.md $SC/tolinks/../q && ln -sf $T $N/k5"
soft_refused "the same with a last name that is the folder itself, the text through a folder link into payload" "ln -s dirlink/x.sh $SC/tosub/.. && ln -sf $T $N/k5"
soft_refused "the same with -h and a last name that is a folder" "ln -sf $T $N/k5 && ln -sfh hard.md $SC/tosub/../sub"
soft_refused "the same through a standing link to the scratch folder" "ln -sf $T $N/k5 && ln -s hard.md $FIX/elsewhere/tosc/tosub/../q"
if [ -d /.vol ] && [ "$(uname -s)" = Darwin ]; then
  soft_refused "the same with the scratch folder named by its disk and file number" "ln -sf $T $N/k5 && ln -s hard.md /.vol/$(numbers_of "$SC")/tosub/../q"
else
  echo "SUITE-PART-UNMEASURED #5433 a text read from the real folder of its link, the scratch folder named by disk and file number: this system resolves no /.vol path"
fi
# The same link with nothing beside it: the reading of the folder as written let it through
# before #5433 too.
soft_refused "a link whose text reaches the second name from the real folder, with nothing else in the call" "ln -s hard.md $SC/tosub/../q"
says "#5433 for the names of the file that text reaches, alone" "more than one name"
soft_refused "the same reaching a payload file, with nothing else in the call" "ln -s dev/payload/hooks/x.sh $SC/tolinks/../q"
soft_allowed "control: such a text that reaches a file with one name outside any checkout" "ln -s plain.txt $SC/tosub/../q && ln -sf $T $N/k5"
soft_allowed "control: such a text that reaches nothing" "ln -s nothing.md $SC/tosub/../q && ln -sf $T $N/k5"
soft_allowed "control: such a text that reaches the file with two names, both in its own folder" "ln -s tool $SC/totoolsin/../k"
# The walk that places links and texts is bounded by the links it follows in all. Each link
# of chain holds the one before it twice, so the links to follow for a40 are two to the power
# of forty, and a walk with no such bound does not end. The gate is given 60 seconds to
# answer, a limit set here and not measured.
mkdir -p "$FIX/chain/a0"
n=1
while [ "$n" -le 40 ]; do ln -s "a$((n - 1))/../a$((n - 1))" "$FIX/chain/a$n"; n=$((n + 1)); done
runbash_within(){ # runbash_within <seconds> <command> <cwd>: RC is 124 where the gate has not answered in time
  OUT="$(env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" python3 -c '
import json, os, signal, subprocess, sys
limit, cmd, cwd, sid, hook = float(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
p = subprocess.Popen(["bash", hook], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
try:
    out, _ = p.communicate(json.dumps({"tool_name": "Bash", "session_id": sid, "cwd": cwd, "tool_input": {"command": cmd}}).encode(), timeout=limit)
    rc = p.returncode
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    p.wait()
    out, rc = b"no answer in time", 124
sys.stdout.buffer.write(out)
sys.exit(rc)
' "$1" "$2" "$3" "$SID" "$HOOK" 2>&1)"; RC=$?
}
runbash_within 60 "ln -s $FIX/chain/a40/zz $SC/c1 && ln -sf $T $N/k5" "$FIX/elsewhere"
refused "#5433 a text through standing links that each hold the one before twice is answered in time, and refused"
runbash_within 60 "ln -s $FIX/chain/a40/zz $SC/c1" "$FIX/elsewhere"
refused "#5433 the same with nothing else in the call"
runbash_within 60 "ln -sf $T $FIX/chain/a40" "$FIX/elsewhere"
refused "#5433 a link made where the last of those standing links is, answered in time, and refused"
soft_allowed "control: a text through five such links, which the system still follows, beside a link to the file with two names" "ln -s $FIX/chain/a5/zz $SC/c1 && ln -sf $T $N/k5"

# A folder joined to -t is where the links are made, as one joined to --target-directory= is.
soft_refused "a link to the file with two names made in a folder joined to -t" "ln -s -t$N $T"
soft_refused "the same with -t joined to the symbolic letter" "ln -st$N $T"
soft_refused "a link made in a payload folder joined to -t" "ln -s -t$FIX/dev/payload/hooks $FIX/elsewhere/a.txt"
soft_refused "the same with -t joined to the symbolic letter and the folder" "ln -st$FIX/dev/payload/hooks $FIX/elsewhere/a.txt"
soft_refused "a link to the file with two names made in a folder joined to --target-directory=" "ln -s --target-directory=$N $T"

# A forced link made in a folder replaces what stands there by its file's name. Where that is a
# second name of a payload file the payload file keeps its content and loses that name, and the
# link is judged as the same link named whole is.
soft_refused "a forced link made in a folder that holds a second name of a payload file by its name" "ln -sf $T2 $FIX/links"
says "#5433 for the names of the file the link points at, since the second name is not let off" "more than one name"
soft_refused "the same link named whole" "ln -sf $T2 $FIX/links/hard.md"
soft_allowed "control: the same link made in a folder that holds nothing by its name" "ln -sf $T2 $N"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
