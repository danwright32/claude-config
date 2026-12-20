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
#      it read in that folder alone, whatever stands around the script file (a loop, a test, a
#      group in braces, a pipeline); what is read again for this is counted apart from what
#      section 7 reads again, and a call with more than is read again or followed is refused;
#   9. drafts of the gate, each one line different, which these rows catch;
#  10. a pushd, a popd and a cd - in front of a script file run by a relative name
#      (claude-config#5429): the shared reader follows cd alone, so the script file is read
#      again from each folder one of these may leave the shell in, beside the folder that
#      reader gives, with twins that stay let through and drafts of the gate for these rows;
#  11. the same for a pushd to a name the call sets, for a pushd, a popd and a cd back in the
#      text of a script file the call runs, and for a cd back written as a cd or a pushd to
#      $OLDPWD or to ~-, or to a folder named from one of them, for a pushd that only lists
#      its folder (-n) and for a popd that drops an entry by number, each with twins and
#      drafts; a script file that only names pushd in the words it hands on, as a suite of
#      tests does, stays let through.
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
says "m1: its last sentence says what a cd that may fail does" "a cd that may fail, one not joined to the command by &&, leaves the shell where it was"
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

# What is read again after a cd that may fail is counted apart from what is read again in a
# folder only the shell can work out, so neither takes a reading from the other, and one more
# than is read again after such a cd refuses the call.
AFTER=""
for k in 1 2 3 4 5 6 7 8; do AFTER="$AFTER; python3 $N/plain.py $E/out$k"; done
runbash "cd $E$AFTER; cd \"\$(pwd -P)\" && python3 $N/writes.py"
refused "n1: eight script files after a cd that may fail, then k6, which is still read from the starting folder"
says "n1: its reading" "$MOVED"
says "n1: by the checkout's payload folder" "REFUSED a write to $D/payload/hooks"
runbash "cd $E$AFTER; python3 $N/plain.py $E/out9"
refused "n2: a ninth script file after a cd that may fail is not read again, so the call is refused"
says "n2: what it could not tell" "more than 8 script files after a cd that may fail"
runbash "cd $E$AFTER"
allowed "twin: eight script files after a cd that may fail, none with a payload path in it"
runbash "cd $E$EIGHT && python3 $N/plain.py $E/out9"
allowed "twin: nine script files after a cd joined by &&"
runbash "cd \"\$(pwd -P)\"$EIGHT && python3 $N/writes.py"
allowed "twin: k9 is as it was, the ninth in a folder only the shell can work out"

# A command joined to a cd by && runs only where the cd worked, whatever stands around it: a
# word that runs it (time, !), a loop, a test, a case, a group in braces, a pipeline.
both(){ # both <what follows the cd> <its text>: let through after &&, refused after a semicolon
  runbash "cd $FIX/wt && $2"
  allowed "twin: a cd into a builder's worktree joined by && to $1"
  runbash "cd $FIX/wt; $2"
  same_refusal "p: a cd and a semicolon, then $1"
}
both "the script file behind time" "time python3 tests/probe.py $E/out"
both "the script file behind a !" "! python3 tests/probe.py $E/out"
both "a for loop that runs the script file" "for i in 1 2 3; do python3 tests/probe.py $E/out; done"
both "a for loop on lines of its own" "for i in 1 2 3"$'\n'"do"$'\n'"  python3 tests/probe.py $E/out"$'\n'"done"
both "an if that tests by the script file" "if python3 tests/probe.py $E/out; then echo ok; fi"
both "an if that runs the script file in its then branch" "if true; then python3 tests/probe.py $E/out; fi"
both "an if that runs the script file in its else branch" "if false; then echo no; else python3 tests/probe.py $E/out; fi"
both "a while loop that tests by the script file" "while python3 tests/probe.py $E/out; do sleep 1; done"
both "an until loop that tests by the script file" "until python3 tests/probe.py $E/out; do sleep 1; done"
both "the script file second in braces" "{ echo ready; python3 tests/probe.py $E/out; }"
both "the script file second in braces on lines of their own" "{"$'\n'"  echo ready"$'\n'"  python3 tests/probe.py $E/out"$'\n'"}"
both "a case that runs the script file" "case \$X in a) python3 tests/probe.py $E/out;; esac"
both "a loop in an if that runs the script file" "if true; then for i in 1 2; do python3 tests/probe.py $E/out; done; fi"
both "the script file at the head of a pipeline" "python3 tests/probe.py $E/out 2>&1 | tail -5"
both "the script file at the end of a pipeline" "cat $E/list | python3 tests/probe.py $E/out"
both "a loop fed by a pipeline that runs the script file" "cat $E/list | while read l; do python3 tests/probe.py $E/out; done"
both "braces at the head of a pipeline" "{ echo ready; python3 tests/probe.py $E/out; } | tail -5"
both "the script file in brackets in a loop" "for i in 1 2; do (python3 tests/probe.py $E/out); done"
both "the script file in brackets behind time" "time (python3 tests/probe.py $E/out)"
both "the script file in brackets in an else branch" "if false; then echo no; else (python3 tests/probe.py $E/out); fi"
both "the script file in brackets second in braces" "{ echo ready; (python3 tests/probe.py $E/out); }"

# The same words do not hide a script file that runs where the cd failed.
runbash "cd $FIX/wt && { echo ready; }; python3 tests/probe.py $E/out"
same_refusal "q1: a cd joined by && to a group in braces that a semicolon ends"
runbash "cd $FIX/wt && for i in 1 2; do echo \$i; done; python3 tests/probe.py $E/out"
same_refusal "q2: a cd joined by && to a loop that a semicolon ends"
runbash "cd $FIX/wt && if true; then echo ok; fi; python3 tests/probe.py $E/out"
same_refusal "q3: a cd joined by && to an if that a semicolon ends"
runbash "cd $FIX/wt && { echo ready; } || python3 tests/probe.py $E/out"
same_refusal "q4: a cd joined by && to a group in braces joined by || to the script file"
runbash "for i in 1 2; do cd $FIX/wt; python3 tests/probe.py $E/out; done"
same_refusal "q5: a cd that may fail and the script file, both in a loop"
runbash "if cd $FIX/wt; then echo ok; else python3 tests/probe.py $E/out; fi"
same_refusal "q6: the script file in the else branch of an if that tests by the cd"
runbash "if cd $FIX/wt; then echo ok; fi; python3 tests/probe.py $E/out"
same_refusal "q7: the script file after an if that tests by the cd"
runbash "if cd $FIX/wt; then echo ok; elif true; then python3 tests/probe.py $E/out; fi"
same_refusal "q8: the script file behind an elif of an if that tests by the cd"
runbash "if cd $FIX/wt; then echo ok; else (python3 tests/probe.py $E/out); fi"
same_refusal "q9: the script file in brackets in the else branch of an if that tests by the cd"
runbash "cd $FIX/wt || { echo no; }; python3 tests/probe.py $E/out"
same_refusal "q10: a cd joined by || to a group in braces that does not leave the shell"
runbash "cd $FIX/wt || { echo no; exit 1 | cat; }; python3 tests/probe.py $E/out"
same_refusal "q11: an exit in a pipeline, which leaves a shell of its own"
runbash "die() { echo no; exit 1; }; cd $FIX/wt; python3 tests/probe.py $E/out"
same_refusal "q12: an exit in a function nothing runs"
runbash "die()"$'\n'"{"$'\n'"  exit 1"$'\n'"}"$'\n'"cd $FIX/wt; python3 tests/probe.py $E/out"
same_refusal "q13: the same function with its braces on lines of their own"
runbash "case \$X in a) cd $FIX/wt || exit 1;; esac; python3 tests/probe.py $E/out"
same_refusal "q14: a cd that leaves the shell where it fails, in a case that may not run it"
runbash "if ! cd $FIX/wt; then echo no; fi; python3 tests/probe.py $E/out"
same_refusal "q15: an if that tests by the cd behind a ! and does not leave the shell"
runbash "cd $FIX/wt || { echo no | exit 1; }; python3 tests/probe.py $E/out"
same_refusal "q20: an exit that ends a pipeline, which bash runs in a shell of its own"
runbash "cd $FIX/wt || { echo no; exit 1; } | cat; python3 tests/probe.py $E/out"
same_refusal "q21: an exit in a group in braces at the head of a pipeline, a shell of its own"
runbash "cd $FIX/wt || { echo no; exit 1; } & python3 tests/probe.py $E/out"
same_refusal "q22: an exit in a group in braces sent to the background"
runbash "if cd $FIX/wt; then echo ok; else echo \"\$(python3 tests/probe.py $E/out)\"; fi"
same_refusal "q23: the script file in a substitution in the else branch of an if that tests by the cd"
runbash "time cd $E && python3 tests/probe.py $E/out"
same_refusal "q24: a cd behind time, which zsh runs in a shell of its own, so it works and moves nothing"
runbash "time { echo ready; cd $E; } && python3 tests/probe.py $E/out"
same_refusal "q25: a cd in a group in braces behind time"
runbash "builtin cd $M; python3 tests/probe.py $E/out"
same_refusal "q16: a cd behind builtin to a missing folder, and a semicolon"
runbash "command cd $D; python3 tests/probe.py $E/out" "$E"
same_refusal "q17: a cd behind command, which the shared reader does not follow, from a session standing in no checkout"
runbash "cd ~2 && python3 tests/probe.py $E/out"
same_refusal "q18: a cd to ~2, a folder only the shell can name"
runbash "cd ~nobody-of-this-name && python3 tests/probe.py $E/out"
same_refusal "q19: a cd to the home of a name that is no user"

# A cd that leaves the shell where it fails, written the longer ways.
runbash "cd $FIX/wt || { echo no; exit 1; }; python3 tests/probe.py $E/out"
allowed "twin: a cd joined by || to a group in braces that leaves the shell"
runbash "cd $FIX/wt || {"$'\n'"  echo no"$'\n'"  exit 1"$'\n'"}"$'\n'"python3 tests/probe.py $E/out"
allowed "twin: the same on lines of their own"
runbash "if cd $FIX/wt; then python3 tests/probe.py $E/out; fi"
allowed "twin: the script file in the then branch of an if that tests by the cd"
runbash "if ! cd $FIX/wt; then exit 1; fi; python3 tests/probe.py $E/out"
allowed "twin: an if that tests by the cd behind a ! and leaves the shell"
runbash "if cd $FIX/wt; then echo ok; else exit 1; fi; python3 tests/probe.py $E/out"
allowed "twin: an if that tests by the cd and leaves the shell in its else branch"
runbash "builtin cd $FIX/wt && python3 tests/probe.py $E/out"
allowed "twin: a cd behind builtin joined by && to the script file"
runbash "if cd $FIX/wt; then echo \"\$(python3 tests/probe.py $E/out)\"; fi"
allowed "twin: the script file in a substitution in the then branch of an if that tests by the cd"
runbash "cd $FIX/wt && for i in 1 2; do x=\"\$(python3 tests/probe.py $E/out)\"; done"
allowed "twin: a cd joined by && to a loop that runs the script file in a substitution"
runbash "cd $FIX/wt && while read l; do echo \$l; done < <(python3 tests/probe.py $E/out)"
allowed "twin: a cd joined by && to a loop fed by the script file in a substitution"

# More ways than are followed one by one: every folder the cds could leave the shell in is
# taken, and past the most of those the call is refused.
runbash "cd $D; cd x1; cd x2; cd x3; cd x4; python3 tests/probe.py $E/out" "$E"
same_refusal "r1: a cd that held and four that failed, more ways than are followed, from a session standing in no checkout"
runbash "cd $D; cd x1; cd x2; cd x3; cd x4; cd x5; cd x6; cd x7; python3 tests/plain.py $E/out" "$E"
refused "r2: more folders than are taken, so the call is refused"
says "r2: what it could not tell" "more folder changes than this gate follows"
runbash "cd $M; cd x1; cd x2; cd x3; cd dev; python3 tests/probe.py $E/out" "$FIX"
same_refusal "r3: four cds that failed and one that held from the starting folder, more ways than are followed"
runbash "cd $D && cd tests && cd .. && cd tests && cd .. && cd tests && cd .. && cd tests && python3 plain.py $E/out" "$E"
allowed "twin: eight cds, each joined by &&, and a script file with no payload path in it"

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
draft no-most-read-again '    if STAYS_AT[0] - OWN_READS >= FILES_MAX:' '    if False:'
draft no-cd-that-fails '                    if other != b and not file_found(path, other)[1]:' '                    if False:'
draft every-cd-may-fail '            on, by = status != 1, status != 0' '            on, by = True, False'
draft or-read-as-and '            on, by = status != 0, status != 1' '            on, by = status != 1, status != 0'
draft tilde-as-the-reader-names-it '                    if target.startswith("~") and not os.path.expanduser(target).startswith("/"):' '                    if False:'
draft exit-that-ends-nothing '                    if not (leaves and not way):' '                    if True:'
draft a-loop-that-always-runs '        top["wait"] += [(w[0], w[1], False) for w in f["worlds"]]' '        pass'
draft following-that-fails '    found = _sw.commands(text, start, parts=parts)' '    raise ValueError("a draft")'
draft a-not-that-turns-nothing '            went, failed = ((1, 0) if flags["not"] else (0, 1)) if sure else (EITHER, EITHER)' '            went, failed = (0, 1) if sure else (EITHER, EITHER)'
draft never-passes-over '        if by:' '        if False:'
draft group-joined-as-if-by-and '        f["worlds"], f["prev"] = apart(ran), joined.group(1) if joined else None' '        f["worlds"], f["prev"] = apart(ran), joined.group(1) if joined else "&&"'
draft group-joined-either-way '    joined = JOINED.match(gap)' '    joined = None'
draft string-only-where-the-reader-has-it '                stays(string[1], d, depth + 1, out, others)' '                stays(string[1], d, depth + 1, out)'
draft nothing-where-none-was-given '                    others = [x for x in here if x != d]' '                    others = []'
draft one-count-for-both '    if STAYS_AT[0] - OWN_READS >= FILES_MAX:' '    if len(SCRIPT_READS) - OWN_READS >= FILES_MAX:'
draft one-over-the-count-dropped 'if MORE_STAYS[0]:' 'if False:'
draft into-a-group-either-way '        f["worlds"], f["function"] = runs, False' '        f["worlds"], f["function"] = runs + passes, False'
draft then-either-way '        f["worlds"] = [w for w in f["worlds"] if w[1] != 1 or w[2]]' '        pass'
draft else-where-the-test-worked '        f["worlds"] = top["wait"] + [(w[0], EITHER, True) for w in f["worlds"] if w[2]]' '        f["worlds"] = [(w[0], EITHER, True) for w in f["worlds"] if w[2]]'
draft no-branch-taken-forgotten '        inside = f["worlds"] + top["wait"] + top["done"]' '        inside = f["worlds"] + top["done"]'
draft exit-in-a-pipeline '            leaves = not last and not unsure and not still' '            leaves = not last and not unsure and not aside and not flags["not"] and bool(LEAVES_SHELL.match(body))'
draft no-last-of-a-pipeline '            last = p["how"] != "|" and bool(blocks) and blocks[-1]["kind"] == "pipe"' '            last = False'
draft group-in-a-shell-of-its-own '        if how in ("|", "&"):' '        if False:'
draft no-cd-behind-command '            if target is None and plain and not still:' '            if False:'
draft pipeline-where-the-cd-failed '                f["worlds"], f["prev"] = runs, None' '                f["worlds"], f["prev"] = runs + passes, None'
draft no-words-before-a-group '                    elif w in OPENS or w in TURNS:' '                    elif False:'
draft no-words-before-a-substitution '                        above["led"] = (opener[2], led(above, text, at, opener[0], holder["how"], flags), flags)' '                        pass'
draft no-folder-a-cd-leads-to '                    here.extend(x for x in apart([goes(x, to) for x in here]) if x not in here)' '                    pass'
draft no-most-folders '                    spots_cut.add(depth)' '                    pass'
draft time-in-the-session-shell '            aside = flags["timed"] or bool(BEHIND_COMMAND.match(body))' '            aside = False'
draft group-behind-time-in-the-session-shell '                       "unsure": word == "case" or f["function"], "timed": timed})' '                       "unsure": word == "case" or f["function"], "timed": False})'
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
runbash "cd $FIX/wt || { echo no; exit 1; }; python3 tests/probe.py $E/out"
refused "the same draft refuses a twin: a group in braces that leaves the shell"
GATE="$DRAFTS/a-loop-that-always-runs/payload-write-gate.sh"
runbash "for f in \$LIST; do echo \$f; cd $FIX/wt || exit 1; done; python3 tests/probe.py $E/out"
allowed "a draft that takes a loop to run at least once lets m19 through"
GATE="$DRAFTS/following-that-fails/payload-write-gate.sh"
runbash "cd $M; python3 tests/probe.py $E/out"
refused "a draft that cannot follow the shell still refuses m1"
runbash "cd $FIX/wt && python3 tests/probe.py $E/out"
refused "the same draft refuses a twin, since it takes every folder the cds could leave the shell in"
runbash "cd $FIX/wt && python3 tests/plain.py $E/out"
allowed "the same draft lets through a script file with no payload path in it"
GATE="$DRAFTS/a-not-that-turns-nothing/payload-write-gate.sh"
runbash "! cd $M && python3 tests/probe.py $E/out"
allowed "a draft that takes a cd behind a ! to end as it went lets m9 through"
runbash "if ! cd $FIX/wt; then exit 1; fi; python3 tests/probe.py $E/out"
refused "the same draft refuses a twin: an if that tests by the cd behind a ! and leaves the shell"
GATE="$DRAFTS/never-passes-over/payload-write-gate.sh"
runbash "echo ready || cd $E && python3 tests/probe.py $E/out"
allowed "a draft that never has the shell pass a command over lets m17 through"
GATE="$DRAFTS/group-joined-as-if-by-and/payload-write-gate.sh"
runbash "cd $FIX/wt && (echo ready); python3 tests/probe.py $E/out"
allowed "a draft that joins the command after a group by && whatever stands there lets m21 through"
GATE="$DRAFTS/group-joined-either-way/payload-write-gate.sh"
runbash "cd $FIX/wt && (echo ready) && python3 tests/probe.py $E/out"
refused "a draft that reads no && after a group refuses a twin: a group in brackets joined by && to the script file"
GATE="$DRAFTS/string-only-where-the-reader-has-it/payload-write-gate.sh"
runbash "cd $M; bash -c \"python3 tests/probe.py $E/out\""
allowed "a draft that reads a string only in the folder the reader gives its shell lets m15 through"
GATE="$DRAFTS/nothing-where-none-was-given/payload-write-gate.sh"
runbash "cd $M; bash <<EOF"$'\n'"python3 tests/probe.py $E/out"$'\n'"EOF"
allowed "a draft that takes no folder for a command it was given none for lets m23 through"
runbash "cd $D; cd x1; cd x2; cd x3; cd x4; python3 tests/probe.py $E/out" "$E"
allowed "the same draft lets r1 through"
GATE="$DRAFTS/one-count-for-both/payload-write-gate.sh"
runbash "cd $E$AFTER; cd \"\$(pwd -P)\" && python3 $N/writes.py"
refused "a draft that counts both kinds of reading again as one refuses n1, since the reading over the count is never dropped"
says "the same draft: for the count alone, where n1 is refused by the checkout's payload folder" "REFUSED a command that runs more than 8 script files after a cd that may fail"
GATE="$DRAFTS/one-over-the-count-dropped/payload-write-gate.sh"
runbash "cd $E$AFTER; python3 $N/plain.py $E/out9"
allowed "a draft that drops the reading over the count lets n2 through"
GATE="$DRAFTS/into-a-group-either-way/payload-write-gate.sh"
runbash "cd $FIX/wt && { echo ready; python3 tests/probe.py $E/out; }"
refused "a draft that takes every way into a group refuses a twin: the script file second in braces"
runbash "cd $FIX/wt && for i in 1 2 3; do python3 tests/probe.py $E/out; done"
refused "the same draft refuses a twin: a for loop that runs the script file"
runbash "cd $FIX/wt && if true; then python3 tests/probe.py $E/out; fi"
refused "the same draft refuses a twin: an if that runs the script file in its then branch"
GATE="$DRAFTS/then-either-way/payload-write-gate.sh"
runbash "if cd $FIX/wt; then python3 tests/probe.py $E/out; fi"
refused "a draft that runs a then branch where the test failed refuses a twin: the script file in the then branch"
GATE="$DRAFTS/else-where-the-test-worked/payload-write-gate.sh"
runbash "if cd $FIX/wt; then echo ok; else python3 tests/probe.py $E/out; fi"
allowed "a draft that runs an else branch only where the test worked lets q6 through"
GATE="$DRAFTS/no-branch-taken-forgotten/payload-write-gate.sh"
runbash "if cd $FIX/wt; then echo ok; fi; python3 tests/probe.py $E/out"
allowed "a draft that forgets the ways that took no branch lets q7 through"
GATE="$DRAFTS/exit-in-a-pipeline/payload-write-gate.sh"
runbash "cd $FIX/wt || { echo no; exit 1 | cat; }; python3 tests/probe.py $E/out"
allowed "a draft that reads an exit in a pipeline as leaving the shell lets q11 through"
GATE="$DRAFTS/no-last-of-a-pipeline/payload-write-gate.sh"
runbash "cd $FIX/wt || { echo no | exit 1; }; python3 tests/probe.py $E/out"
allowed "a draft that takes the last of a pipeline to run in the session shell lets q20 through"
GATE="$DRAFTS/group-in-a-shell-of-its-own/payload-write-gate.sh"
runbash "cd $FIX/wt || { echo no; exit 1; } | cat; python3 tests/probe.py $E/out"
allowed "a draft that takes a group in a pipeline to run in the session shell lets q21 through"
runbash "cd $FIX/wt || { echo no; exit 1; } & python3 tests/probe.py $E/out"
allowed "the same draft lets q22 through"
GATE="$DRAFTS/no-cd-behind-command/payload-write-gate.sh"
runbash "command cd $D; python3 tests/probe.py $E/out" "$E"
allowed "a draft that follows no cd behind command lets q17 through"
GATE="$DRAFTS/pipeline-where-the-cd-failed/payload-write-gate.sh"
runbash "cd $FIX/wt && cat $E/list | python3 tests/probe.py $E/out"
refused "a draft that runs a pipeline where the cd failed refuses a twin: the script file at the end of a pipeline"
GATE="$DRAFTS/no-words-before-a-group/payload-write-gate.sh"
runbash "if cd $FIX/wt; then echo ok; else (python3 tests/probe.py $E/out); fi"
allowed "a draft that passes no word in front of a group in brackets lets q9 through"
GATE="$DRAFTS/no-words-before-a-substitution/payload-write-gate.sh"
runbash "if cd $FIX/wt; then echo ok; else echo \"\$(python3 tests/probe.py $E/out)\"; fi"
allowed "a draft that passes no word in front of a command that holds a substitution lets q23 through"
GATE="$DRAFTS/no-folder-a-cd-leads-to/payload-write-gate.sh"
runbash "cd $M; cd x1; cd x2; cd x3; cd dev; python3 tests/probe.py $E/out" "$FIX"
allowed "a draft that takes only the folders the shared reader gives lets r3 through"
GATE="$DRAFTS/no-most-folders/payload-write-gate.sh"
runbash "cd $D; cd x1; cd x2; cd x3; cd x4; cd x5; cd x6; cd x7; python3 tests/plain.py $E/out" "$E"
allowed "a draft that says nothing past the most folders it takes lets r2 through"
GATE="$DRAFTS/time-in-the-session-shell/payload-write-gate.sh"
runbash "time cd $E && python3 tests/probe.py $E/out"
allowed "a draft that takes a cd behind time to move the session shell lets q24 through"
GATE="$DRAFTS/group-behind-time-in-the-session-shell/payload-write-gate.sh"
runbash "time { echo ready; cd $E; } && python3 tests/probe.py $E/out"
allowed "a draft that takes a group behind time to run in the session shell lets q25 through"
GATE="$KEPT_GATE"

echo "10. a pushd, a popd and a cd - in front of a script file run by a relative name"

# The shared reader follows cd alone, so after a pushd it still has the folder the shell was in.
# The shell stands in the folder pushd names, and a relative name is the file there.
runbash "pushd $D && bash tests/writes.sh" "$E"
same_refusal "u1: a pushd into the checkout, then its shell script file by a relative name"
runbash "pushd $D && python3 tests/probe.py $E/out" "$E"
same_refusal "u2: the same for a script file an interpreter is given"
runbash "cd $D && bash tests/writes.sh" "$E"
refused "u3: the same behind a cd, refused before this change and still"
runbash "pushd $D >/dev/null && bash tests/writes.sh" "$E"
same_refusal "u4: the pushd with its output sent away"
runbash "pushd $D; bash tests/writes.sh; popd" "$E"
same_refusal "u5: a pushd and its popd around the command"
runbash "pushd $D"$'\n'"bash tests/writes.sh" "$E"
same_refusal "u6: the pushd on a line of its own"
runbash "builtin pushd $D && bash tests/writes.sh" "$E"
same_refusal "u7: a pushd behind builtin"
runbash "pushd -q $D && bash tests/writes.sh" "$E"
same_refusal "u8: a pushd with an option in front of the folder"
runbash "pushd $D && { bash tests/writes.sh; }" "$E"
same_refusal "u9: the command in braces after the pushd"
runbash "pushd $D && bash tests/writes.sh | tail -3" "$E"
same_refusal "u10: the command at the head of a pipeline after the pushd"
runbash "(pushd $D && bash tests/writes.sh)" "$E"
same_refusal "u11: the pushd and the command in brackets"
runbash "bash -c \"pushd $D && bash tests/writes.sh\"" "$E"
same_refusal "u12: the pushd and the command in a string handed to a shell"
runbash "cd $E && pushd $D && bash tests/writes.sh" "$N"
same_refusal "u13: a cd, then a pushd"
runbash "pushd $FIX && cd dev && bash tests/writes.sh" "$E"
same_refusal "u14: a pushd, then a cd beneath the folder it moved to"
runbash "pushd $D || exit 1; bash tests/writes.sh" "$E"
same_refusal "u15: a pushd that ends the shell where it fails"
runbash "pushd $D && bash tests/writes.sh" "$FIX/wt"
same_refusal "u16: a pushd into the checkout from a session standing in a builder's worktree"
runbash "pushd $FIX; pushd dev; bash tests/writes.sh" "$E"
same_refusal "u17: two pushds, the second beneath the first"

# A popd goes back to where its pushd was made, and a pushd with no folder swaps the two.
runbash "pushd $D; pushd $E; popd; bash tests/writes.sh" "$E"
same_refusal "v1: a popd back to the folder the first pushd moved to"
runbash "pushd $D && pushd $E && pushd && bash tests/writes.sh" "$E"
same_refusal "v2: a pushd with no folder, which swaps back"
runbash "cd $D && cd $E && popd && bash tests/writes.sh" "$E"
same_refusal "v3: a popd after two cds, in a shell that keeps every cd on its list"
runbash "pushd $D && pushd $E && pushd $N && popd +0 && bash tests/writes.sh" "$E"
same_refusal "v4: a popd by number, read as any folder of the list"
runbash "pushd $D && pushd $E && popd +0 && bash tests/writes.sh" "$N"
same_refusal "v5: a popd of the first entry by its number, which goes to the next"

# A cd - goes back to the folder the shell was in before its last move.
runbash "pushd $D && cd $E && cd - && bash tests/writes.sh" "$E"
same_refusal "w1: a cd - after a pushd and a cd, back to the folder pushd moved to"
runbash "cd $D; cd $E; cd $M; cd -; bash tests/writes.sh" "$N"
same_refusal "w2: a cd - after a cd that failed, back to the folder before the last cd that worked"
runbash "pushd $D && pushd $E && cd - && bash tests/writes.sh" "$E"
same_refusal "w3: a cd - after two pushds"

# Refused before this change, each still refused: where the session stands is read as before.
runbash "pushd $E && bash tests/writes.sh"
refused "x1: a pushd away from the checkout, still read where the session stands as well"
runbash "cd $D && pushd $E && bash tests/writes.sh" "$N"
refused "x2: a cd into the checkout and a pushd away, still read where the cd names as well"
runbash "cd $M; pushd $E && bash tests/writes.sh"
refused "x3: a cd that fails and a pushd away, still read where the shell was as well"
runbash "cd $E && cd - && bash tests/writes.sh"
refused "x4: a cd - the shared reader follows"
runbash "cd $E; cd -; bash tests/writes.sh"
refused "x5: a cd - where the cd before it may have failed"

# Twins that stay let through.
runbash "pushd $N && python3 probe.py $E/out" "$E"
allowed "twin: a script named by a relative path after a pushd to its own folder, outside every checkout"
runbash "pushd $FIX/wt && python3 tests/probe.py $E/out" "$E"
allowed "twin: a script of a builder's worktree run by its relative name after a pushd into the worktree"
runbash "pushd $FIX/wt && bash tests/probe.sh $E" "$E"
allowed "twin: the same for a shell script file of the worktree"
runbash "pushd $D && popd && bash tests/writes.sh" "$E"
allowed "twin: a pushd and its popd in front, which leave the shell where it was"
runbash "pushd $D && cd $E && bash tests/writes.sh" "$N"
allowed "twin: a cd away after the pushd"
runbash "(pushd $D); bash tests/writes.sh" "$E"
allowed "twin: a pushd in brackets, which moves a shell of its own"
runbash "pushd $D | cat; bash tests/writes.sh" "$E"
allowed "twin: a pushd that does not end its pipeline, which moves no shell"
runbash "pushd $D & bash tests/writes.sh" "$E"
allowed "twin: a pushd sent to the background"
runbash "pushd $M && bash tests/writes.sh" "$E"
allowed "twin: a pushd to a folder that is not there"
runbash "pushd $D && python3 tests/plain.py $E/out" "$E"
allowed "twin: the checkout's harness with no payload path in it, after a pushd"
runbash "pushd $D && cd $E && cd - && python3 tests/plain.py $E/out" "$E"
allowed "twin: the same after a cd - back to the checkout"
runbash "echo pushd $D && bash tests/writes.sh" "$E"
allowed "twin: the word pushd printed, which moves nothing"
runbash "pushd $D && pushd $E && bash tests/writes.sh" "$N"
allowed "twin: a pushd away after the pushd into the checkout"
runbash "pushd $D && bash tests/writes.sh" "$E"
refused "the call of u1 again, before a hold"
printf '%s %s host session=%s my work\n' "$(( $(date +%s) + 3600 ))" "$(date +%s)" "$SID" > "$HOLD"
runbash "pushd $D && bash tests/writes.sh" "$E"
allowed "twin: the call of u1 under this session's hold"
rm -f "$HOLD"

# What the command after the pushd runs in turn, and a call with more ways than are followed.
printf 'bash tests/writes.sh\n' > "$N/outer-rel.sh"
runbash "pushd $D && bash -c \"bash tests/writes.sh\"" "$E"
same_refusal "u18: a pushd in front of a string handed to a shell"
runbash "pushd $D && bash $N/outer-rel.sh" "$E"
same_refusal "u19: a pushd in front of a script file that runs the checkout's script file by a relative name"
runbash "cd $D; cd $M; cd $E && cd - && bash tests/writes.sh" "$N"
same_refusal "w4: a cd - back to the folder a cd left that the shared reader took to have moved on"
runbash "pushd $FIX; cd x1; cd x2; cd x3; cd dev; bash tests/writes.sh" "$E"
same_refusal "y1: a pushd in a call with more ways than are followed one by one"

# Drafts of the gate for this section, each one line different.
draft no-pushd-followed '            shift = stack_change(BEHIND_A_WORD.sub("", body, 1)) if tracked and target is None and not still else None' '            shift = None'
draft pushd-in-a-pipeline-moves '            shift = stack_change(BEHIND_A_WORD.sub("", body, 1)) if tracked and target is None and not still else None' '            shift = stack_change(BEHIND_A_WORD.sub("", body, 1)) if tracked and target is None else None'
draft no-popd '        to(pile[-1], None if left is None else rest, None if kept is None else rest, went)' '        pass'
draft no-list-kept-by-cd '    return Stood(str(at), str(at), at.left, longer(at.kept, at), at.made) if isinstance(at, Stood) else at' '    return Stood(str(at), str(at), at.left, at.kept, at.made) if isinstance(at, Stood) else at'
draft no-cd-back '                    new.append((Stood(back, str(at), at.left, longer(at.kept, at)), went, False))' '                    pass'
draft no-cd-back-after-a-pushd '    to = at.back if target == "-" and at.made and at.back is not None else goes(at, target)' '    to = goes(at, target)'
draft pushd-ended-either-way '            moved, stopped = ((1, 0) if flags["not"] else (0, 1)) if told else (EITHER, EITHER)' '            moved, stopped = EITHER, EITHER'
draft every-way-stays '    if not at.made:' '    if True:'
draft no-pushd-in-the-wider-reading '                    here.extend(x for x in apart([goes(x, pushes[1]) for x in here]) if x not in here)' '                    pass'
draft no-list-by-number '            to(folder, longer(at.left, at), longer(at.kept, at), EITHER)' '            pass'
GATE="$DRAFTS/no-pushd-followed/payload-write-gate.sh"
runbash "pushd $D && bash tests/writes.sh" "$E"
allowed "a draft that follows no pushd lets u1 through"
runbash "pushd $D; pushd $E; popd; bash tests/writes.sh" "$E"
allowed "the same draft lets v1 through"
runbash "cd $D && bash tests/writes.sh" "$E"
refused "the same draft still refuses u3"
GATE="$DRAFTS/pushd-in-a-pipeline-moves/payload-write-gate.sh"
runbash "pushd $D | cat; bash tests/writes.sh" "$E"
refused "a draft that takes a pushd inside a pipeline to move the shell refuses a twin"
GATE="$DRAFTS/no-popd/payload-write-gate.sh"
runbash "pushd $D; pushd $E; popd; bash tests/writes.sh" "$E"
allowed "a draft that follows no popd lets v1 through"
runbash "pushd $D && pushd $E && pushd && bash tests/writes.sh" "$E"
allowed "the same draft lets v2 through"
GATE="$DRAFTS/no-list-kept-by-cd/payload-write-gate.sh"
runbash "cd $D && cd $E && popd && bash tests/writes.sh" "$E"
allowed "a draft that keeps no list for a shell that keeps every cd lets v3 through"
GATE="$DRAFTS/no-cd-back/payload-write-gate.sh"
runbash "cd $D; cd $M; cd $E && cd - && bash tests/writes.sh" "$N"
allowed "a draft that takes a cd - only where it was read before lets w4 through"
GATE="$DRAFTS/no-cd-back-after-a-pushd/payload-write-gate.sh"
runbash "pushd $D && cd $E && cd - && bash tests/writes.sh" "$E"
allowed "a draft that takes no cd - back after a pushd lets w1 through"
GATE="$DRAFTS/pushd-ended-either-way/payload-write-gate.sh"
runbash "pushd $D && pushd $E && bash tests/writes.sh" "$N"
refused "a draft that takes a pushd to have ended either way refuses a twin: a pushd away after the pushd"
GATE="$DRAFTS/every-way-stays/payload-write-gate.sh"
runbash "pushd $D && popd && bash tests/writes.sh" "$E"
refused "a draft that leaves a shell where a pushd took it past its popd refuses a twin"
GATE="$DRAFTS/no-pushd-in-the-wider-reading/payload-write-gate.sh"
runbash "pushd $FIX; cd x1; cd x2; cd x3; cd dev; bash tests/writes.sh" "$E"
allowed "a draft whose wider reading takes no pushd lets y1 through"
GATE="$DRAFTS/no-list-by-number/payload-write-gate.sh"
runbash "pushd $D && pushd $E && popd +0 && bash tests/writes.sh" "$N"
allowed "a draft that reads no popd by number lets v5 through"
GATE="$KEPT_GATE"

echo "11. a pushd to a name the call sets, a pushd inside a script file, and a cd back by its other spellings"

# A pushd to a name the call sets once is the folder the name holds, as a cd to it is.
runbash "X=$D; cd \"\$X\" && bash tests/writes.sh" "$E"
refused "z1: a cd to a name the call sets, refused before this change and still"
runbash "X=$D; pushd \"\$X\" && bash tests/writes.sh" "$E"
same_refusal "z2: a pushd to a name the call sets"
runbash "X=$D; pushd \$X && bash tests/writes.sh" "$E"
same_refusal "z3: the same name outside quotes"
runbash "X=$D; pushd \"\${X}\" && bash tests/writes.sh" "$E"
same_refusal "z4: the same name in braces"
runbash "X=$E; pushd \"\$X\" && bash tests/writes.sh" "$E"
allowed "twin: a pushd to a name the call sets to a folder with no such script file"

# A pushd, a popd and a cd back in the text of a script file the call runs: the script file it
# then runs by a relative name is the one in the folder its shell stands in.
printf '%s\n' "cd $D && bash tests/writes.sh" > "$N/inner-cd.sh"
printf '%s\n' "pushd $D && bash tests/writes.sh" > "$N/inner-pushd.sh"
printf '%s\n' "pushd $D" "bash tests/writes.sh" "popd" > "$N/inner-pushd-lines.sh"
printf '%s\n' "pushd $D" "pushd $E" "popd" "bash tests/writes.sh" > "$N/inner-popd.sh"
printf '%s\n' "cd $D" "cd $E" "cd -" "bash tests/writes.sh" > "$N/inner-back.sh"
printf '%s\n' "cd $D" "cd $E" 'cd "$OLDPWD"' "bash tests/writes.sh" > "$N/inner-oldpwd.sh"
printf '%s\n' "cd $D" "cd $E" "cd ~-" "bash tests/writes.sh" > "$N/inner-tilde.sh"
printf '%s\n' "pushd $E && bash tests/writes.sh" > "$N/inner-pushd-twin.sh"
printf '%s\n' "pushd $D >/dev/null" "ls" "popd >/dev/null" > "$N/inner-pushd-reads.sh"
runbash "bash $N/inner-cd.sh" "$E"
refused "z5: a cd inside a script file, refused before this change and still"
runbash "bash $N/inner-pushd.sh" "$E"
same_refusal "z6: a pushd inside a script file, then a script file by a relative name"
runbash "bash $N/inner-pushd-lines.sh" "$E"
same_refusal "z7: the same on lines of their own, with its popd behind"
runbash "bash $N/inner-popd.sh" "$E"
same_refusal "z8: two pushds and a popd inside a script file"
runbash "bash $N/inner-back.sh" "$FIX"
refused "z9: a cd - inside a script file, refused before this change and still"
runbash "bash $N/inner-oldpwd.sh" "$FIX"
same_refusal "z10: a cd to \$OLDPWD inside a script file"
runbash "bash $N/inner-tilde.sh" "$FIX"
same_refusal "z11: a cd to ~- inside a script file"
runbash "bash $N/inner-pushd-twin.sh" "$E"
allowed "twin: a pushd inside a script file to a folder with no such script file"
runbash "bash $N/inner-pushd-reads.sh" "$E"
allowed "twin: a script file that only lists the folder it pushes to"
# A word a command of a script file hands on is no pushd of the file: a suite of tests names
# these words in strings, as bare words and in here documents, and is read as a file with no
# pushd is.
{
  printf '%s\n' "note 'a pushd in front'" "note pushd 'popd && x'" 'for n in HOME PWD OLDPWD; do :; done'
  printf '%s\n' "note <<'EOF'" 'pushd "$X" && cd -' "EOF"
  for k in 1 2 3 4 5 6 7 8; do printf '%s\n' "note 'first && cd rel$k && last'"; done
} > "$N/inner-says.sh"
{ cat "$N/inner-says.sh"; printf '%s\n' "pushd $D" "bash tests/writes.sh"; } > "$N/inner-says-then-pushd.sh"
printf '%s\n' "bash tests/writes.sh" >> "$N/inner-says.sh"
runbash "bash $N/inner-says.sh" "$E"
allowed "twin: a script file that names pushd and cd only in words it hands on"
runbash "bash $N/inner-says-then-pushd.sh" "$E"
same_refusal "z26: the same words, then a pushd of the file's own"
# The same held to what would cost a refusal: a file that goes on by eight cds, each to a folder
# under the last, is one with more folders than are followed once it is taken for a file that
# moved by pushd, and so is a file with a pushd whose strings are taken for cds.
{
  printf '%s\n' "note pushd popd" 'for n in HOME PWD OLDPWD; do :; done'
  for k in 1 2 3 4 5 6 7 8; do printf '%s\n' "cd rel$k"; done
  printf '%s\n' "bash tests/writes.sh"
} > "$N/inner-names-then-cds.sh"
{
  printf '%s\n' "pushd $N"
  for k in 1 2 3 4 5 6 7 8; do printf '%s\n' "note 'first && cd rel$k && last'"; done
  printf '%s\n' "bash tests/writes.sh"
} > "$N/inner-pushd-then-says.sh"
runbash "bash $N/inner-names-then-cds.sh" "$E"
allowed "twin: a script file that names pushd as a bare word, then changes folder eight times"
runbash "bash $N/inner-pushd-then-says.sh" "$E"
allowed "twin: a script file with a pushd elsewhere whose strings then say cd eight times"

# The folder before the last move by its other spellings goes where a cd - goes.
runbash "cd $D && cd $E && cd - && bash tests/writes.sh" "$FIX"
refused "z12: a cd -, refused before this change and still"
runbash "cd $D && cd $E && cd \"\$OLDPWD\" && bash tests/writes.sh" "$FIX"
same_refusal "z13: a cd to \$OLDPWD in quotes"
runbash "cd $D && cd $E && cd \$OLDPWD && bash tests/writes.sh" "$FIX"
same_refusal "z14: a cd to \$OLDPWD outside quotes"
runbash "cd $D && cd $E && cd \"\${OLDPWD}\" && bash tests/writes.sh" "$FIX"
same_refusal "z15: a cd to \$OLDPWD in braces"
runbash "cd $D && cd $E && cd ~- && bash tests/writes.sh" "$FIX"
same_refusal "z16: a cd to ~-"
runbash "cd $D && cd $E && pushd ~- && bash tests/writes.sh" "$FIX"
same_refusal "z17: a pushd to ~-"
runbash "cd $D && cd $E && pushd \"\$OLDPWD\" && bash tests/writes.sh" "$FIX"
same_refusal "z18: a pushd to \$OLDPWD"
runbash "pushd $D && cd $E && cd \"\$OLDPWD\" && bash tests/writes.sh" "$FIX"
same_refusal "z19: a cd to \$OLDPWD after a pushd and a cd"
runbash "cd $E && cd $N && cd \"\$OLDPWD\" && bash tests/writes.sh" "$FIX"
allowed "twin: a cd to \$OLDPWD back to a folder with no such script file"
runbash "cd $E && cd $N && cd ~- && bash tests/writes.sh" "$FIX"
allowed "twin: a cd to ~- back to a folder with no such script file"
runbash "cd $E && cd $N && pushd ~- && bash tests/writes.sh" "$FIX"
allowed "twin: a pushd to ~- back to a folder with no such script file"

# A folder named from the one before the last move is that folder with the rest behind it.
printf '%s\n' "cd $D/tests" "cd $E" 'cd "$OLDPWD/.."' "bash tests/writes.sh" > "$N/inner-under.sh"
runbash "cd $D/tests && cd $E && cd \"\$OLDPWD/..\" && bash tests/writes.sh" "$FIX"
same_refusal "z20: a cd to the folder above \$OLDPWD"
runbash "cd $D/tests && cd $E && cd ~-/.. && bash tests/writes.sh" "$FIX"
same_refusal "z21: a cd to the folder above ~-"
runbash "cd $D/tests && cd $E && pushd \"\$OLDPWD\"/.. && bash tests/writes.sh" "$FIX"
same_refusal "z22: a pushd to the folder above \$OLDPWD"
runbash "bash $N/inner-under.sh" "$FIX"
same_refusal "z23: a cd to the folder above \$OLDPWD inside a script file"
runbash "cd $D && cd $E && cd \"\$OLDPWD/tests\" && bash tests/writes.sh" "$FIX"
allowed "twin: a cd to a folder under \$OLDPWD with no such script file"

# What bash does with the folder list where it differs from a plain pushd and popd: -n puts the
# folder on the list and stays, so the popd behind it goes there, and a popd by number may drop
# an entry and stay, so a plain popd behind it finds the list one shorter.
runbash "pushd -n $D; popd && bash tests/writes.sh" "$E"
same_refusal "z24: a pushd that only lists a folder, then a popd to it"
runbash "pushd -n $N; popd && bash tests/writes.sh" "$E"
allowed "twin: a pushd that only lists a folder with no such script file"
runbash "pushd $D && popd -0; popd; popd || true; bash tests/writes.sh" "$E"
same_refusal "z25: a popd that drops an entry by number, then two that find the list empty"
runbash "pushd $N && popd -0; popd; popd || true; bash tests/writes.sh" "$E"
allowed "twin: the same from a folder with no such script file"

# Drafts of the gate for this section, each one line different.
draft pushd-to-a-name-as-typed '    SCRIPT_CMD = re.sub(r"((?:^|[\s;&|(])(?:cd|pushd)\s+' '    SCRIPT_CMD = re.sub(r"((?:^|[\s;&|(])cd\s+(?:--\s+)?)(\"?)\$(?:\{(" + SCRIPT_NAME + r")\}|(" + SCRIPT_NAME + r"))(?![A-Za-z0-9_\[:])",'
draft no-pushd-inside-a-file '            if in_file:' '            if False:'
draft no-other-spelling-of-back '            spelled = tracked and target is not None' '            spelled = False'
draft no-pushd-back '        if BACK_SPELLED.match(dest) and at.back is not None:' '        if False:'
draft back-with-nothing-behind-it '    return os.path.normpath(os.path.join(back, under)) if under else back' '    return back'
draft a-string-that-says-cd-is-a-cd '                seen = raw if is_own else outside_strings(raw)' '                seen = raw'
draft a-word-handed-on-is-a-pushd '                           and (depth in stacked or moves_the_list(text)))' '                           and (depth in stacked or STACK_WORDS.search(text)))'
draft a-pushd-always-goes '        if listed:' '        if False:'
draft a-drop-by-number-keeps-the-list '        for short in shorter(at) if what == "popd" else ():' '        for short in ():'
GATE="$DRAFTS/pushd-to-a-name-as-typed/payload-write-gate.sh"
runbash "X=$D; pushd \"\$X\" && bash tests/writes.sh" "$E"
allowed "a draft that writes a name out for cd alone lets z2 through"
runbash "X=$D; cd \"\$X\" && bash tests/writes.sh" "$E"
refused "the same draft still refuses z1"
GATE="$DRAFTS/no-pushd-inside-a-file/payload-write-gate.sh"
runbash "bash $N/inner-pushd-lines.sh" "$E"
allowed "a draft that follows no pushd inside a script file lets z7 through"
GATE="$DRAFTS/no-other-spelling-of-back/payload-write-gate.sh"
runbash "cd $D && cd $E && cd \"\$OLDPWD\" && bash tests/writes.sh" "$FIX"
allowed "a draft that reads cd - alone as a cd back lets z13 through"
runbash "cd $D && cd $E && cd ~- && bash tests/writes.sh" "$FIX"
allowed "the same draft lets z16 through"
runbash "cd $D && cd $E && cd - && bash tests/writes.sh" "$FIX"
refused "the same draft still refuses z12"
GATE="$DRAFTS/no-pushd-back/payload-write-gate.sh"
runbash "cd $D && cd $E && pushd ~- && bash tests/writes.sh" "$FIX"
allowed "a draft that takes a pushd to ~- for a folder of that name lets z17 through"
GATE="$DRAFTS/back-with-nothing-behind-it/payload-write-gate.sh"
runbash "cd $D/tests && cd $E && cd \"\$OLDPWD/..\" && bash tests/writes.sh" "$FIX"
allowed "a draft that takes a folder named from \$OLDPWD for \$OLDPWD lets z20 through"
runbash "cd $D && cd $E && cd \"\$OLDPWD/tests\" && bash tests/writes.sh" "$FIX"
refused "the same draft refuses the twin of z20"
GATE="$DRAFTS/a-word-handed-on-is-a-pushd/payload-write-gate.sh"
runbash "bash $N/inner-names-then-cds.sh" "$E"
refused "a draft that takes the word pushd anywhere for a pushd refuses the twin with eight cds"
says "the same draft: for more folder changes than are followed" "after more folder changes than this gate follows"
GATE="$DRAFTS/a-string-that-says-cd-is-a-cd/payload-write-gate.sh"
runbash "bash $N/inner-pushd-then-says.sh" "$E"
refused "a draft that takes a cd a string says for a cd of the file refuses the twin with eight strings"
says "the same draft, the twin with eight strings: for more folder changes than are followed" "after more folder changes than this gate follows"
GATE="$DRAFTS/a-pushd-always-goes/payload-write-gate.sh"
runbash "pushd -n $D; popd && bash tests/writes.sh" "$E"
allowed "a draft that takes every pushd to go to its folder lets z24 through"
GATE="$DRAFTS/a-drop-by-number-keeps-the-list/payload-write-gate.sh"
runbash "pushd $D && popd -0; popd; popd || true; bash tests/writes.sh" "$E"
allowed "a draft whose popd by number leaves the list as long lets z25 through"
GATE="$KEPT_GATE"

case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) check "the stand in watcher lived to the end of the suite" ok ;;
  *) check "the stand in watcher lived to the end of the suite" "it had gone, so every answer after that was given with no watcher and proves nothing" ;;
esac

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
