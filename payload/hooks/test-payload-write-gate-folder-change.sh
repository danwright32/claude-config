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
#   6. a script file that runs the script file in turn, hands a shell a string that runs it, or
#      is larger than the shared reader takes, each behind a cd, and a script file that moved
#      itself, which stays let through;
#   7. a cd to a folder only the shell can work out, where the script file is read as run from
#      the starting folder too;
#   8. a cd that may fail, which leaves the shell in the folder it was in, and a cd to a folder
#      the shared reader cannot name (claude-config#5434): the script file is read as run from
#      every folder it could run from, and a cd joined by && to a folder written out still has
#      it read in that folder alone;
#   9. drafts of the gate, each one line different, which these rows catch.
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
# The same files in the checkout, by the names they have in the worktree: one relative name, two
# files. And a shell script file there whose text says the whole place it writes.
cp "$N/probe.py" "$D/tests/probe.py"
cp "$N/probe.sh" "$D/tests/probe.sh"
cp "$N/probe.sh" "$FIX/wt/tests/probe.sh"
cp "$N/plain.py" "$D/tests/plain.py"
cp "$N/writes.py" "$D/tests/writes.py"
printf 'echo x > %s\n' "payload/hooks/x.sh" > "$D/tests/writes.sh"
# Script files that run a script file in turn, each by its full path.
cat > "$N/outer.sh" <<SH
python3 $N/probe.py "\$1"
SH
cat > "$N/outer2.sh" <<SH
bash $N/probe.sh "\$1"
SH
cat > "$N/outer3.sh" <<SH
bash $N/outer.sh "\$1"
SH
# One that moves itself first to a folder written out in full, and one that moves beneath the
# folder it starts in. The folder written out is beneath one a call can move to first, and has
# the name the checkout has beneath the folder above it.
mkdir -p "$FIX/par/dev"
cat > "$N/outer-away.sh" <<SH
cd $FIX/par/dev && python3 $N/probe.py "\$1"
SH
cat > "$N/outer-down.sh" <<SH
cd dev && python3 $N/probe.py "\$1"
SH
# One that hands a shell a string which runs the script file.
cat > "$N/hands.sh" <<SH
bash -c "python3 $N/probe.py \\\$0" "\$1"
SH
# One whose string moves itself to a folder written out in full first.
cat > "$N/hands-away.sh" <<SH
bash -c "cd $FIX/par/dev && python3 $N/probe.py \\\$0" "\$1"
SH
# Two that run the harness with no payload path in it seven and eight times over.
for k in 1 2 3 4 5 6 7 8; do printf 'python3 %s %s\n' "$N/plain.py" "$E/out$k"; done > "$N/driver8.sh"
head -7 "$N/driver8.sh" > "$N/driver7.sh"
# A shell script file larger than the shared reader takes.
{ cat "$N/probe.sh"; python3 -c 'import sys; sys.stdout.write(("# " + "x" * 97 + "\n") * 2800)'; } > "$N/big.sh"
[ "$(wc -c < "$N/big.sh")" -gt 262144 ] || not_run "the large shell script file did not come out larger than the shared reader takes"
grep -q 'probe.py \\\$0" "\$1"' "$N/hands.sh" || not_run "the script file that hands a shell a string did not come out as written"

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

echo "6. a script file run by a script file"

runbash "bash $N/outer.sh $E/out"
same_refusal "g1: a shell script file that runs the script file, where the session stands" "$STOOD"
runbash "cd $E && bash $N/outer.sh $E/out"
same_refusal "g2: a cd in front of it"
runbash "bash $N/outer2.sh $E"
same_refusal "g3: a shell script file that runs the shell script file, where the session stands" "$STOOD"
runbash "cd $E && bash $N/outer2.sh $E"
same_refusal "g4: a cd in front of it"
runbash "cd $E && bash $N/outer3.sh $E/out"
same_refusal "g5: a cd in front of a script file that runs one that runs the script file"
runbash "bash $N/hands.sh $E/out"
same_refusal "g6: a shell script file that hands a shell a string which runs the script file, where the session stands" "$STOOD"
runbash "cd $E && bash $N/hands.sh $E/out"
same_refusal "g7: a cd in front of it"
runbash "bash $N/big.sh $E"
same_refusal "g8: a shell script file larger than the shared reader takes, where the session stands" "$STOOD"
runbash "cd $E && bash $N/big.sh $E"
same_refusal "g9: a cd in front of it"
runbash "bash $N/outer-down.sh $E/out" "$FIX"
same_refusal "g10: a script file that moves beneath the folder it starts in, run by a session standing above the checkout" "$STOOD"
runbash "cd $E && bash $N/outer-down.sh $E/out" "$FIX"
same_refusal "g11: a cd in front of it"
runbash "bash -c \"cd $E && python3 $N/probe.py $E/out\""
same_refusal "g12: the cd and the command in a string handed to a shell"
runbash "cd $E && bash -c \"python3 $N/probe.py $E/out\""
same_refusal "g13: a cd in front of a string handed to a shell"
runbash "cd $D && bash $N/outer.sh $E/out" "$E"
same_refusal "g14: a cd into the checkout from a session standing outside it" "$STOOD"
runbash "bash $N/outer-away.sh $E/out" "$FIX"
allowed "twin: a script file that moves itself to a folder written out in full before it runs the script file"
runbash "cd $FIX/par && bash $N/outer-away.sh $E/out" "$FIX"
allowed "twin: the same behind a cd to the folder above that one, which is in the same folder either way"
runbash "cd $FIX/par && bash $N/hands-away.sh $E/out" "$FIX"
allowed "twin: a string a script file hands a shell that moves itself so, behind the same cd"
runbash "cd $FIX/wt && bash tests/probe.sh $E"
allowed "twin: a shell script file of a builder's worktree run by its relative name, with a file of that name in the checkout"
runbash "cd $E && bash $N/outer.sh $E/out" "$E"
allowed "twin: a script file that runs the script file, run by a session standing in no checkout"

echo "7. a folder only the shell can work out"

runbash "python3 tests/probe.py $E/out"
same_refusal "k1: the checkout's script file by its relative name, where the session stands" "$STOOD"
runbash "cd \"\$(pwd -P)\" && python3 tests/probe.py $E/out"
same_refusal "k2: a cd in front to a folder only the shell can work out"
runbash "bash tests/writes.sh"
refused "k3: a shell script file by its relative name whose text says the whole place, where the session stands"
runbash "cd \"\$(pwd -P)\" && bash tests/writes.sh"
refused "k4: a cd in front to a folder only the shell can work out"
says "k4: its reading" "$MOVED"
runbash "python3 $N/writes.py"
refused "k5: a script file by its full path whose text says the whole place, where the session stands"
runbash "cd \"\$(pwd -P)\" && python3 $N/writes.py"
refused "k6: a cd in front to a folder only the shell can work out"
says "k6: its reading" "$MOVED"
runbash "cd \"\$(pwd -P)\" && bash $N/outer.sh $E/out"
same_refusal "k7: a script file that runs the script file, behind a cd to a folder only the shell can work out"
EIGHT=""
for k in 1 2 3 4 5 6 7 8; do EIGHT="$EIGHT && python3 $N/plain.py $E/out$k"; done
runbash "cd \"\$(pwd -P)\"$EIGHT && python3 $N/plain.py $E/out9; ls payload/hooks"
refused "k8: more script files in a folder only the shell can work out than are read again, beside a payload word"
says "k8: what it could not tell" "more than 8 script files in a folder only the shell can work out"
runbash "cd \"\$(pwd -P)\"$EIGHT && python3 $N/writes.py"
allowed "k9: the ninth is not read again, as the ninth script file of a call is not read, and no payload word stands beside it"
runbash "cd \"\$(pwd -P)\" && python3 $N/writes.py; F=$D/payload/LESSONS.md; echo x > \"\$F\""
refused "k10: a write through a name the call sets, after the script file's run in such a folder"
says "k10: by the destination it was refused for before, since what is read again is named last" "REFUSED a write to $D/payload/LESSONS.md"
runbash "cd \"\$(pwd -P)\" && bash $N/driver7.sh && python3 tests/probe.py $E/out"
same_refusal "k11: after a script file that runs a script file seven times, in such a folder"
runbash "cd \"\$(pwd -P)\" && bash $N/driver8.sh && python3 tests/probe.py $E/out"
same_refusal "k12: after a script file that runs one eight times"
runbash "T=$FIX/wt; cd \"\$T\" && python3 tests/probe.py $E/out"
allowed "twin: a cd to a name the call sets, and a script of a builder's worktree by its relative name"
runbash "T=$FIX/wt; cd \"\$T\" && bash tests/probe.sh $E"
allowed "twin: the same for a shell script file of the worktree"
runbash "cd \"\$(pwd -P)\" && python3 tests/plain.py $E/out"
allowed "twin: a script file with no payload path in it, in a folder only the shell can work out"
runbash "cd \"\$(pwd -P)\" && python3 tests/nothere.py $E/out"
allowed "twin: a relative name that is no file from the starting folder"
runbash "cd \"\$(pwd -P)\" && python3 tests/probe.py $E/out" "$E"
allowed "twin: the same call from a session standing in no checkout"
runbash "cd \"\$(pwd -P)\" && python3 $N/writes.py" "$E"
allowed "twin: a script whose text says the whole place, from a session standing in no checkout"

echo "8. a cd that may fail, and a folder the shared reader cannot name"

# A folder that is never made: a cd to it fails, and the shell stays where it was.
M="$FIX/missing"
[ ! -e "$M" ] || not_run "the folder a cd is to fail on is there"

runbash "cd $M; python3 tests/probe.py $E/out"
same_refusal "m1: a cd to a missing folder and a semicolon, then the checkout's script file by its relative name"
runbash "cd $M || python3 tests/probe.py $E/out"
same_refusal "m2: the same cd joined by ||, which runs the script file only where the cd failed"
runbash "cd $M"$'\n'"python3 tests/probe.py $E/out"
same_refusal "m3: the same cd on a line of its own"
runbash "cd $E; python3 tests/probe.py $E/out"
same_refusal "m4: a cd to a folder that is there, joined by a semicolon: it can still fail"
runbash "cd $E || python3 tests/probe.py $E/out"
same_refusal "m5: a cd to a folder that is there, joined by ||"
runbash "cd $FIX/wt; python3 tests/probe.py $E/out"
same_refusal "m6: a cd into a builder's worktree joined by a semicolon, with a file of that name in the checkout"
runbash "cd $FIX/wt && echo ready; python3 tests/probe.py $E/out"
same_refusal "m7: a cd joined by && to a command that a semicolon ends, so the script file runs either way"
runbash "cd $FIX/wt && echo ready || python3 tests/probe.py $E/out"
same_refusal "m8: a cd joined by && to a command joined by || to the script file"
runbash "! cd $M && python3 tests/probe.py $E/out"
same_refusal "m9: a cd behind a ! joined by &&, which runs the script file where the cd failed"
runbash "cd $D && cd nothere; python3 tests/probe.py $E/out" "$E"
same_refusal "m10: a cd that held and a later one that failed, from a session standing in no checkout"
runbash "cd $M; python3 $N/writes.py"
refused "m11: a script whose text says the whole place, after a cd that may fail"
says "m11: its reading" "$MOVED"
runbash "cd $E; python3 $N/writes.py"
refused "m12: the same after a cd to a folder that is there, joined by a semicolon"
runbash "cd $M || bash tests/writes.sh"
refused "m13: a shell script file by its relative name whose text says the whole place, after a cd joined by ||"
says "m13: its reading" "$MOVED"
runbash "bash -c \"cd $M; python3 tests/probe.py $E/out\""
same_refusal "m14: the cd that may fail and the script file in a string handed to a shell"
runbash "cd $M; bash -c \"python3 tests/probe.py $E/out\""
same_refusal "m15: a cd that may fail in front of a string handed to a shell"
runbash "cd $M; bash -c \"cd $M; python3 tests/probe.py $E/out\""
same_refusal "m16: a cd that may fail in front of a string that holds another"
runbash "echo ready || cd $E && python3 tests/probe.py $E/out"
same_refusal "m17: a cd the shell passes over, joined by && to the script file"
runbash "cd $D || cd $M; python3 tests/probe.py $E/out" "$E"
same_refusal "m18: a cd that held, so the one after its || is passed over, from a session standing in no checkout"
runbash "for f in \$LIST; do echo \$f; cd $FIX/wt || exit 1; done; python3 tests/probe.py $E/out"
same_refusal "m19: a cd that leaves the shell where it fails, in a loop that may not run"
runbash "(cd $M; python3 tests/probe.py $E/out)"
same_refusal "m20: the cd that may fail and the script file, both in brackets"
runbash "cd $FIX/wt && (echo ready); python3 tests/probe.py $E/out"
same_refusal "m21: a cd joined by && to a group in brackets that a semicolon ends"
runbash "cd $M || (echo no) || exit 1; python3 tests/probe.py $E/out"
same_refusal "m22: a cd joined by || to a group in brackets joined by || to an exit, which the group passes over"
runbash "cd $M; bash <<EOF"$'\n'"python3 tests/probe.py $E/out"$'\n'"EOF"
same_refusal "m23: a cd that may fail in front of a shell handed the script file in a heredoc"
runbash "echo ready | cd $E; python3 tests/probe.py $E/out"
same_refusal "m24: a cd that ends a pipeline, which bash runs in a shell of its own"

runbash "cd ~+ && python3 tests/probe.py $E/out"
same_refusal "t1: a cd to ~+, the folder the shell is in, joined by &&"
runbash "cd ~+; python3 tests/probe.py $E/out"
same_refusal "t2: a cd to ~+ and a semicolon"
runbash "cd ~+ || python3 tests/probe.py $E/out"
same_refusal "t3: a cd to ~+ joined by ||"
runbash "cd ~- && python3 tests/probe.py $E/out"
same_refusal "t4: a cd to ~-, the folder the shell was in before"
runbash "cd ~+ && bash tests/writes.sh"
refused "t5: a shell script file by its relative name whose text says the whole place, after a cd to ~+"
runbash "cd ~+ && python3 $N/writes.py"
refused "t6: a script file by its full path whose text says the whole place, after a cd to ~+"

runbash "cd $M && python3 tests/probe.py $E/out"
allowed "twin: a cd to a missing folder joined by &&, which runs the script file nowhere when it fails"
runbash "cd $E && python3 tests/probe.py $E/out"
allowed "twin: a cd joined by && to a folder written out, where that relative name is no file"
runbash "cd $FIX/wt && echo ready && python3 tests/probe.py $E/out"
allowed "twin: a cd into a builder's worktree joined by && to a command joined by && to the script file"
runbash "cd $FIX/wt || exit 1; python3 tests/probe.py $E/out"
allowed "twin: a cd into a builder's worktree that leaves the shell where it fails"
runbash "cd $FIX/wt || exit 1"$'\n'"python3 tests/probe.py $E/out"
allowed "twin: the same with the script file on a line of its own"
runbash "bash -c \"cd $FIX/wt && python3 tests/probe.py $E/out\""
allowed "twin: a cd into a builder's worktree joined by && to the script file, in a string handed to a shell"
runbash "cd $FIX/wt && bash -c \"python3 tests/probe.py $E/out\""
allowed "twin: the same cd joined by && to a string handed to a shell"
runbash "cd $FIX/wt && (echo ready) && python3 tests/probe.py $E/out"
allowed "twin: the same cd joined by && to a group in brackets joined by && to the script file"
runbash "cd $FIX/wt && echo \"\$(date)\" && python3 tests/probe.py $E/out"
allowed "twin: the same cd joined by && to a command that holds a substitution, joined by && to the script file"
runbash "cd $FIX/wt && { python3 tests/probe.py $E/out; }"
allowed "twin: the same cd joined by && to the script file in braces"
runbash "cd $E && python3 $N/writes.py"
allowed "twin: a script whose text says the whole place, behind a cd joined by &&, which writes in the folder moved to"
runbash "cd $M; python3 tests/plain.py $E/out"
allowed "twin: a script file with no payload path in it, after a cd that may fail"
runbash "cd $M; python3 tests/nothere.py $E/out"
allowed "twin: a relative name that is no file from the starting folder, after a cd that may fail"
runbash "cd $M; python3 tests/probe.py $E/out" "$E"
allowed "twin: a cd that may fail from a session standing in no checkout"
runbash "cd ~+ && python3 tests/probe.py $E/out" "$E"
allowed "twin: a cd to ~+ from a session standing in no checkout"
runbash "cd ~+ && python3 tests/probe.py $E/out" "$FIX/wt"
allowed "twin: a cd to ~+ from a session standing in a builder's worktree"

echo "9. drafts of the gate these rows would catch"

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
draft any-file-of-the-name '    return not why_there and not why_here and there == here' '    return not why_there and not why_here'
draft only-the-calls-own-file '            body_sf = sf if sf and same_from(path, b, sf) else None' '            body_sf = sf if is_own and sf and same_from(path, b, sf) else None'
draft only-the-calls-own-shell-file '                    start_of[depth + 1] = (as_read, sf) if sf and same_from(_sw.script_file(why), b, sf) else None' '                    start_of[depth + 1] = (as_read, sf) if is_own and sf and same_from(_sw.script_file(why), b, sf) else None'
draft no-string-of-a-file '                    start_of[depth + 1] = (as_read, sf) if sf and not is_own else None' '                    start_of[depth + 1] = None'
draft no-large-shell-file '                        start_guesses(body, False, body_sf)' '                        pass'
draft file-that-moved-itself '    if any(at == x or at.startswith(x.rstrip("/") + "/") for x in own_cds):' '    if False:'
draft string-that-moved-itself '                if went and went.group(1).strip("\"\x27").startswith(("/", "~")):' '                if False:'
draft only-where-it-began '    if at.startswith(moved_to.rstrip("/") + "/"):' '    if False:'
draft no-unknown-folder '            if is_own and sf and b.startswith(UNKNOWN) and not file_found(path, sf)[1]:' '            if False:'
draft counts-what-a-script-file-runs '            if is_own and sf and b.startswith(UNKNOWN) and not file_found(path, sf)[1]:' '            if sf and b.startswith(UNKNOWN) and not file_found(path, sf)[1]:'
draft adds-from-the-call-as-typed '                if read_at == OWN_READS - 1:' '                if True:'
draft guesses-that-fail '        script_guesses(_text, _start, _bare)' '        raise ValueError("a draft")'
draft named-where-it-is-read 'if AGAIN_FROM[0] is not None:' 'if False:'
draft no-word-of-the-most 'if MORE_AGAIN[0]:' 'if False:'
draft no-most-read-again '    if len(SCRIPT_READS) - OWN_READS >= FILES_MAX:' '    if False:'
draft no-cd-that-fails '                    if other != b and not file_found(path, other)[1]:' '                    if False:'
draft every-cd-may-fail '        return [w[1] != 1 for w in f["worlds"]]' '        return [True for _ in f["worlds"]]'
draft or-read-as-and '        return [w[1] != 0 for w in f["worlds"]]' '        return [w[1] != 1 for w in f["worlds"]]'
draft tilde-as-the-reader-names-it '                    if target.startswith("~") and not os.path.expanduser(target).startswith("/"):' '                    if False:'
draft exit-that-ends-nothing '            elif leaves and not w[2]:' '            elif False:'
draft exit-in-a-loop '        leaves = f["simple"] and f["cd"] and f["prev"] == "||"' '        leaves = f["cd"] and f["prev"] == "||" and not piped and p["how"] != "&" and bool(LEAVES_SHELL.match(body))'
draft following-that-fails '    found = _sw.commands(text, start, parts=parts)' '    raise ValueError("a draft")'
draft any-cd-trusted '        trusted = target is not None and not either_way' '        trusted = target is not None'
draft pipeline-end-as-zsh-runs-it '        target = None if p["how"] in ("|", "&") else _sw.cd_target(t)' '        target = None if piped or p["how"] == "&" else _sw.cd_target(t)'
draft never-passes-over '                for x in ([(w[0], runs_it, w[2]), (w[0], passes_it, False)] if w[1] == EITHER else [w]):' '                for x in [w]:'
draft only-the-way-the-reader-follows '                new.append((w[0], w[1], False))' '                pass'
draft group-joined-as-the-last-command '                    above["group"] = run if above["group"] is None else "more"' '                    pass'
draft group-joined-either-way '            if joined and f["group"] != "more":' '            if False:'
draft string-only-where-the-reader-has-it '                    stays(string[1], d, depth + 1, out, others)' '                    stays(string[1], d, depth + 1, out)'
draft nothing-where-none-was-given '                    others = ([began[depth]] if d != began[depth] else []) + over.get(depth, [])' '                    others = []'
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
GATE="$DRAFTS/any-file-of-the-name/payload-write-gate.sh"
runbash "cd $FIX/wt && python3 tests/probe.py $E/out"
refused "a draft that takes any file of the same relative name for the same file refuses a twin: a script of a builder's worktree"
runbash "cd $FIX/wt && bash tests/probe.sh $E"
refused "the same draft refuses a twin: a shell script file of a builder's worktree"
runbash "cd $N && python3 probe.py $E/out"
allowed "the same draft lets through a relative name that is no file from the starting folder"
GATE="$DRAFTS/only-the-calls-own-file/payload-write-gate.sh"
runbash "cd $E && bash $N/outer.sh $E/out"
allowed "a draft that reads from the start only a file the call itself runs lets g2 through"
runbash "cd $E && python3 $N/probe.py $E/out"
refused "the same draft still refuses c1"
GATE="$DRAFTS/only-the-calls-own-shell-file/payload-write-gate.sh"
runbash "cd $E && bash $N/outer2.sh $E"
allowed "a draft that follows only a shell script file the call itself runs lets g4 through"
runbash "cd $E && bash $N/probe.sh $E"
refused "the same draft still refuses e2"
GATE="$DRAFTS/no-string-of-a-file/payload-write-gate.sh"
runbash "cd $E && bash $N/hands.sh $E/out"
allowed "a draft that does not follow a string a script file hands a shell lets g7 through"
GATE="$DRAFTS/no-large-shell-file/payload-write-gate.sh"
runbash "cd $E && bash $N/big.sh $E"
allowed "a draft that keeps no start reading of a large shell script file lets g9 through"
GATE="$DRAFTS/file-that-moved-itself/payload-write-gate.sh"
runbash "cd $FIX/par && bash $N/outer-away.sh $E/out" "$FIX"
refused "a draft that forgets a script file moved itself refuses a twin: the same folder either way"
GATE="$DRAFTS/string-that-moved-itself/payload-write-gate.sh"
runbash "cd $FIX/par && bash $N/hands-away.sh $E/out" "$FIX"
refused "a draft that forgets a string moved itself refuses a twin: the same folder either way"
runbash "cd $FIX/par && bash $N/outer-away.sh $E/out" "$FIX"
allowed "the same draft still lets through the script file that moved itself"
GATE="$DRAFTS/only-where-it-began/payload-write-gate.sh"
runbash "cd $E && bash $N/outer-down.sh $E/out" "$FIX"
allowed "a draft that follows no move beneath the folder a script file began in lets g11 through"
GATE="$DRAFTS/no-unknown-folder/payload-write-gate.sh"
runbash "cd \"\$(pwd -P)\" && python3 tests/probe.py $E/out"
allowed "a draft that reads nothing again from the starting folder lets k2 through"
runbash "cd \"\$(pwd -P)\" && bash tests/writes.sh"
allowed "the same draft lets k4 through"
GATE="$DRAFTS/counts-what-a-script-file-runs/payload-write-gate.sh"
runbash "cd \"\$(pwd -P)\" && bash $N/driver7.sh && python3 tests/probe.py $E/out"
allowed "a draft that counts what a script file runs toward the most read again lets k11 through"
runbash "cd \"\$(pwd -P)\" && python3 tests/probe.py $E/out"
refused "the same draft still refuses k2"
GATE="$DRAFTS/adds-from-the-call-as-typed/payload-write-gate.sh"
runbash "T=$FIX/wt; cd \"\$T\" && python3 tests/probe.py $E/out"
refused "a draft that reads again from the call as typed refuses a twin: a cd to a name the call sets"
runbash "T=$FIX/wt; cd \"\$T\" && bash tests/probe.sh $E"
refused "the same draft refuses the twin for a shell script file"
GATE="$DRAFTS/guesses-that-fail/payload-write-gate.sh"
runbash "cd \"\$(pwd -P)\" && python3 $N/writes.py"
refused "a draft whose guesses from the starting folder fail still refuses k6"
says "the same draft: by what was read again" "REFUSED a write to $D/payload"
GATE="$DRAFTS/named-where-it-is-read/payload-write-gate.sh"
runbash "cd \"\$(pwd -P)\" && python3 $N/writes.py; F=$D/payload/LESSONS.md; echo x > \"\$F\""
says "a draft that names what is read again where it is read refuses k10 for another destination" "REFUSED a write to $D/payload/hooks"
GATE="$DRAFTS/no-word-of-the-most/payload-write-gate.sh"
runbash "cd \"\$(pwd -P)\"$EIGHT && python3 $N/plain.py $E/out9; ls payload/hooks"
allowed "a draft that says nothing of the ones it does not read again lets k8 through"
GATE="$DRAFTS/no-most-read-again/payload-write-gate.sh"
runbash "cd \"\$(pwd -P)\"$EIGHT && python3 $N/writes.py"
refused "a draft that reads every one of them again refuses k9"
GATE="$DRAFTS/no-cd-that-fails/payload-write-gate.sh"
runbash "cd $M; python3 tests/probe.py $E/out"
allowed "a draft that reads nothing again where a cd may have failed lets m1 through"
runbash "cd ~+ && python3 tests/probe.py $E/out"
allowed "the same draft lets t1 through"
runbash "python3 tests/probe.py $E/out"
refused "the same draft still refuses k1"
GATE="$DRAFTS/every-cd-may-fail/payload-write-gate.sh"
runbash "cd $FIX/wt && python3 tests/probe.py $E/out"
refused "a draft that takes a command after && to run where the cd failed refuses a twin: a script of a builder's worktree"
GATE="$DRAFTS/or-read-as-and/payload-write-gate.sh"
runbash "cd $M || python3 tests/probe.py $E/out"
allowed "a draft that reads || as && lets m2 through"
runbash "cd $M; python3 tests/probe.py $E/out"
refused "the same draft still refuses m1"
GATE="$DRAFTS/tilde-as-the-reader-names-it/payload-write-gate.sh"
runbash "cd ~+ && python3 tests/probe.py $E/out"
allowed "a draft that takes ~+ for the folder the shared reader names lets t1 through"
runbash "cd ~+; python3 tests/probe.py $E/out"
refused "the same draft still refuses t2"
GATE="$DRAFTS/exit-that-ends-nothing/payload-write-gate.sh"
runbash "cd $FIX/wt || exit 1; python3 tests/probe.py $E/out"
refused "a draft that reads no exit as leaving the shell refuses a twin: a cd that leaves the shell where it fails"
GATE="$DRAFTS/exit-in-a-loop/payload-write-gate.sh"
runbash "for f in \$LIST; do echo \$f; cd $FIX/wt || exit 1; done; python3 tests/probe.py $E/out"
allowed "a draft that reads an exit in a loop as leaving the shell lets m19 through"
GATE="$DRAFTS/following-that-fails/payload-write-gate.sh"
runbash "cd $M; python3 tests/probe.py $E/out"
refused "a draft that cannot follow the shell still refuses m1"
runbash "cd $FIX/wt && python3 tests/probe.py $E/out"
refused "the same draft refuses a twin, since it takes the folder the commands began in for one"
runbash "cd $FIX/wt && python3 tests/plain.py $E/out"
allowed "the same draft lets through a script file with no payload path in it"
GATE="$DRAFTS/any-cd-trusted/payload-write-gate.sh"
runbash "! cd $M && python3 tests/probe.py $E/out"
allowed "a draft that trusts a cd behind a ! to end as it went lets m9 through"
GATE="$DRAFTS/pipeline-end-as-zsh-runs-it/payload-write-gate.sh"
runbash "echo ready | cd $E; python3 tests/probe.py $E/out"
allowed "a draft that takes a cd that ends a pipeline to move the shell, as zsh runs it, lets m24 through"
GATE="$DRAFTS/never-passes-over/payload-write-gate.sh"
runbash "echo ready || cd $E && python3 tests/probe.py $E/out"
allowed "a draft that never has the shell pass a command over lets m17 through"
GATE="$DRAFTS/only-the-way-the-reader-follows/payload-write-gate.sh"
runbash "cd $D || cd $M; python3 tests/probe.py $E/out" "$E"
allowed "a draft that follows a cd the shell passes over lets m18 through"
GATE="$DRAFTS/group-joined-as-the-last-command/payload-write-gate.sh"
runbash "cd $FIX/wt && (echo ready); python3 tests/probe.py $E/out"
allowed "a draft that joins the command after a group as the one before it was joined lets m21 through"
GATE="$DRAFTS/group-joined-either-way/payload-write-gate.sh"
runbash "cd $FIX/wt && (echo ready) && python3 tests/probe.py $E/out"
refused "a draft that reads no && after a group refuses a twin: a group in brackets joined by && to the script file"
GATE="$DRAFTS/string-only-where-the-reader-has-it/payload-write-gate.sh"
runbash "cd $M; bash -c \"python3 tests/probe.py $E/out\""
allowed "a draft that reads a string only in the folder the reader gives its shell lets m15 through"
GATE="$DRAFTS/nothing-where-none-was-given/payload-write-gate.sh"
runbash "cd $M; bash <<EOF"$'\n'"python3 tests/probe.py $E/out"$'\n'"EOF"
allowed "a draft that takes no folder for a command it was given none for lets m23 through"
GATE="$KEPT_GATE"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
