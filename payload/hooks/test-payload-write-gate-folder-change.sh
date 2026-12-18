#!/usr/bin/env bash
# Tests for the payload write gate reading a script file the same way with a folder change in
# front of the command that runs it (claude-config#5388).
#
# A quoted payload path in a script file that makes a link is a guess at where the script writes:
# the gate cannot tell what the script joins the words to, so it places them in the folder the
# script is run in. A cd in front of the same command moved that folder, and the same file with
# the same text was let through.
#
# What this suite holds:
#   1. the run on record: a script file refused where the session stands, and the same command
#      behind a cd, a pushd and a bracketed cd, each refused as the run without it is;
#   2. the other ways a call changes folder before the same command;
#   3. the same for a shell script file and for a script file run by its own name;
#   4. twins that stay let through: a write typed after the cd, a script named by a relative
#      path (the cd decides which file runs), a write whose whole place the script's text says,
#      a script that names no payload path, a session standing in no checkout, a hold, and a
#      suite run by its relative name from a builder's worktree;
#   5. what was refused before this change and still is;
#   6. a draft of the gate with the added reading taken out, which these rows catch.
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
  echo "test-payload-write-gate-folder-change: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"

# A failed mktemp must stop the suite: an empty FIX would make the EXIT trap remove the folder it ran in.
FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-write-gate-folder.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
FIX="$(cd "$FIX_MADE" && pwd -P)" || not_run "cannot enter $FIX_MADE"
[ -n "$FIX" ] && [ -d "$FIX" ] || not_run "the work folder $FIX_MADE resolved to nothing"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

# Two clones, as in the sibling suites: the development checkout and the one the daemon runs from.
# N stands for a session notes folder, where the script files are, and E for a scratch folder.
D="$FIX/dev"; N="$FIX/notes"; E="$FIX/elsewhere"
mkdir -p "$D/payload/hooks" "$D/tests" "$FIX/src/payload/hooks" "$E/sub" "$N" "$FIX/state"
: > "$D/claude-sync"
: > "$FIX/src/claude-sync"
: > "$D/payload/LESSONS.md"
: > "$D/payload/hooks/x.sh"
: > "$D/tests/a.sh"
git init -q "$D" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
# A builder's worktree of the checkout, on a branch of its own. Each git command is written out,
# so a gate reading this suite before it runs can see that none of them pushes.
git -C "$D" symbolic-ref HEAD refs/heads/main
git -C "$D" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m seed 2>/dev/null
git -C "$D" worktree add -q -b a-builder-branch "$FIX/wt" 2>/dev/null
[ -e "$D/.git" ] && [ -e "$FIX/src/.git" ] && [ -e "$FIX/wt/.git" ] || not_run "the fixture checkouts could not be made git checkouts"
mkdir -p "$FIX/wt/payload/hooks" "$FIX/wt/tests"
: > "$FIX/wt/claude-sync"

# The script files. probe.py is the shape on record: a harness that makes a link in a stand in
# tree of its own and holds, as text, a command that copies into a payload path.
cat > "$N/probe.py" <<'PY'
"""Asks a gate about stand in files it makes under the folder it is given."""
import os, sys
ROOT = sys.argv[1]
os.makedirs(ROOT + "/tests", exist_ok=True)
os.symlink(ROOT + "/tests/real.sh", ROOT + "/tests/l.sh")
ROWS = ['cp tests/a.sh "payload/hooks/y.sh"']
PY
cp "$N/probe.py" "$FIX/wt/tests/probe.py"
{ printf '#!/usr/bin/env python3\n'; cat "$N/probe.py"; } > "$N/probe-run"
chmod +x "$N/probe-run"
# A shell script file whose one command is an inline script of the same shape.
cat > "$N/probe.sh" <<'SH'
python3 -c 'import os, sys; os.symlink(sys.argv[1], sys.argv[2]); ROWS = ["payload/hooks/y.sh"]' "$1/real.sh" "$1/l.sh"
SH
# The whole place in the script's own text: it lands in the folder the script is run in.
printf '%s\n' "open('payload/hooks/x.sh', 'w').write('x')" > "$N/writes.py"
# The same harness with no payload path in it.
sed 's|payload/hooks/y.sh|tests/y.sh|' "$N/probe.py" > "$N/plain.py"
# A payload path in quotes and no call that makes a link: the gate reads no write from it.
printf '%s\n' "print(len(open('payload/hooks/x.sh').read()))" > "$N/reads.py"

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
' "$1" "${2:-$D}" "$SID" | env SYNC_WATCH_PID_FILE="$PIDF" SYNC_HOLD_FILE="$HOLD" PAYLOAD_WRITE_STATE_DIR="$FIX/state" bash "${GATE:-$HOOK}" 2>&1)"; RC=$?
}
refused(){ if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, said: ${OUT:0:160}"; fi; }
allowed(){
  if [ "$RC" -eq 0 ] && [ -z "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then check "$1" ok
  else check "$1" "exit $RC, said: ${OUT:0:160}"; fi
}
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2', said: ${OUT:0:160}"; esac; }
# The refusal the run without a folder change gets: by the checkout's payload folder, in the
# words of a write. Its last sentence names the reading: of script files where the file is run
# in the folder the session stands in, and of script files in the folder the call started in
# where the call moved first.
STOOD="(script files)"
MOVED="(script files at start)"
same_refusal(){ # same_refusal <row> [the reading it names, MOVED when left out]
  refused "$1"
  says "$1: by the checkout's payload folder" "REFUSED a write to $D/payload/hooks"
  says "$1: its reading" "${2:-$MOVED}"
}

# The fixture is only a fixture if a plain write is refused and a plain write elsewhere is not.
runbash "echo x > $D/payload/LESSONS.md"
refused "control a01: a redirect to the checkout's payload is refused"
runbash "echo x > $D/tests/a.sh"
allowed "control a02: a redirect outside payload is let through"

echo "1. the run on record, and the same command behind a folder change"

runbash "python3 $N/probe.py $E/out"
same_refusal "b1: the script file run where the session stands" "$STOOD"
runbash "cd $E && python3 $N/probe.py $E/out"
same_refusal "c1: a cd in front of the same command"
runbash "pushd $E && python3 $N/probe.py $E/out"
same_refusal "c2: a pushd in front of the same command" "$STOOD"
runbash "(cd $E && python3 $N/probe.py $E/out)"
same_refusal "c3: the same command behind a cd, both in brackets"
runbash "cd $E && python3 $N/probe.py $N/n1.py fix1 > $N/n1.out 2>&1"
same_refusal "c4: the call on record, its output sent to a file"

echo "2. the other ways a call changes folder before the same command"

runbash "cd $E; python3 $N/probe.py $E/out"
same_refusal "d1: a cd and a semicolon"
runbash "cd $E"$'\n'"python3 $N/probe.py $E/out"
same_refusal "d2: a cd on a line of its own"
runbash "cd $E && cd sub && python3 $N/probe.py $E/out"
same_refusal "d3: two cds"
runbash "pushd $E >/dev/null; python3 $N/probe.py $E/out; popd"
same_refusal "d4: a pushd and its popd around the command" "$STOOD"
runbash "T=$E; cd \"\$T\" && python3 $N/probe.py $E/out"
same_refusal "d5: a cd to a name the call sets"
runbash "cd \"\$(mktemp -d)\" && python3 $N/probe.py $E/out"
same_refusal "d6: a cd to a folder only the shell can work out"
runbash "cd $E && { python3 $N/probe.py $E/out; }"
same_refusal "d7: the command in braces after the cd"
runbash "cd $E && python3 $N/probe.py $E/out | tail -3"
same_refusal "d8: the command at the head of a pipeline after the cd"

echo "3. a shell script file, and a script file run by its own name"

runbash "bash $N/probe.sh $E"
same_refusal "e1: a shell script file whose inline script makes a link, where the session stands" "$STOOD"
runbash "cd $E && bash $N/probe.sh $E"
same_refusal "e2: a cd in front of it"
runbash "$N/probe-run $E/out"
same_refusal "e3: a script file run by its own name, where the session stands" "$STOOD"
runbash "cd $E && $N/probe-run $E/out"
same_refusal "e4: a cd in front of it"
runbash "cd $FIX/wt && python3 $FIX/wt/tests/probe.py $E/out"
same_refusal "e5: a cd into a builder's worktree, and the file there by its full path"

echo "4. twins that stay let through"

runbash "cd $E && echo x > payload/hooks/y.sh"
allowed "twin: a write typed after the cd lands in the folder moved to"
runbash "cd $N && python3 probe.py $E/out"
allowed "twin: the script named by a relative path, which the cd decides the file of"
runbash "cd $FIX/wt && python3 tests/probe.py $E/out"
allowed "twin: a script of a builder's worktree run by its relative name from the worktree"
runbash "python3 $N/writes.py"
refused "twin: a script whose text says the whole place, run where the session stands"
runbash "cd $E && python3 $N/writes.py"
allowed "twin: the same script behind a cd, which writes in the folder moved to"
runbash "cd $E && python3 $N/plain.py $E/out"
allowed "twin: the harness with no payload path in it, behind a cd"
runbash "cd $E && python3 $N/reads.py"
allowed "twin: a script that makes no link, behind a cd"
runbash "python3 $N/probe.py $E/out" "$E"
allowed "twin: the script file run by a session standing in no checkout"
runbash "cd $N && python3 $N/probe.py $E/out" "$E"
allowed "twin: the same session with a cd in front"
runbash "cd $N && python3 $N/probe.py $E/out" "$FIX/wt"
allowed "twin: a session standing in a builder's worktree, with a cd in front"
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$SID" > "$HOLD"
runbash "cd $E && python3 $N/probe.py $E/out"
allowed "twin: a cd in front of the same command under this session's hold"
rm -f "$HOLD"
runbash "cd $E && python3 $N/probe.py $E/out"
refused "the same call once the hold is gone"

echo "5. refused before this change and still"

runbash "cd $D && python3 $N/probe.py $E/out" "$E"
same_refusal "f1: a cd into the checkout from a session standing outside it" "$STOOD"
runbash "cd $E && echo x > $D/payload/hooks/y.sh"
refused "f2: a write typed by its full path after a cd"
runbash "cd $E && cd $D && python3 $N/writes.py"
refused "f3: a script whose text says the whole place, behind a cd away and a cd back"
runbash "cd $E && python3 $N/probe.py $E/out && echo x > $D/payload/LESSONS.md"
refused "f4: a write typed after the script file's run, behind a cd"
says "f4: by the destination it was refused for before, since the added reading is read last" "REFUSED a write to $D/payload/LESSONS.md"

echo "6. drafts of the gate these rows would catch"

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
draft never-from-start '    return not why_there and not why_here and there == here' '    return False'
draft always-from-start '    return not why_there and not why_here and there == here' '    return True'
KEPT_GATE="${GATE:-}"
GATE="$DRAFTS/never-from-start/payload-write-gate.sh"
runbash "cd $E && python3 $N/probe.py $E/out"
allowed "a draft that never reads a script file from the starting folder lets c1 through"
runbash "cd $E && bash $N/probe.sh $E"
allowed "the same draft lets e2 through"
runbash "python3 $N/probe.py $E/out"
refused "the same draft still refuses b1"
GATE="$DRAFTS/always-from-start/payload-write-gate.sh"
runbash "cd $N && python3 probe.py $E/out"
refused "a draft that reads every script file from the starting folder refuses a twin: the script named by a relative path"
runbash "cd $FIX/wt && python3 tests/probe.py $E/out"
refused "the same draft refuses a twin: a script of a builder's worktree run by its relative name"
GATE="$KEPT_GATE"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
