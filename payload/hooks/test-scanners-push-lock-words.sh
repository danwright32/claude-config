#!/usr/bin/env bash
# Tests for what scanners-before-push.sh SAYS when it could not take one of its locks, and that the
# words never change what it decides (claude-config#3601).
#
# The gate takes a lock per scanner and one on its record of passes. A lock whose holder the shell
# could not read is left with that holder (lib/pid-lock.sh), and a message may claim only what was
# tested: of such a holder the gate says that whether it is running could not be told, and never
# that another push held the lock. The same holds for an empty lock file, for a lock that is a
# symbolic link with no process number behind it, and for a lock naming a process that has gone
# whose takeover is stopped by a folder left behind: none of them is another push.
# A holder seen running is still said to be another push.
#
# Each case has a row for the decision (the exit code, the lock, whether the scanner ran) and a
# separate row for the words, so a change to the words that moved a decision fails by name.
#
# A suite of its own, apart from test-scanners-before-push.sh: every case here waits out the
# deadline the gate sets on a lock, and that suite's wall clock has no room for more cases
# (claude-config#3926). The fixture helpers below repeat that suite's, because sharing them needs
# an edit of it, which waits on the same issue.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/scanners-before-push.sh"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

# What the EXIT trap removes must be a folder made for this suite, never nothing, the folder this
# suite was started from, the root, the home folder or the temporary folder itself, however that
# one is named. test-lock-suites-scratch-guard.sh runs this suite against each of those answers.
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-config-scanner-lock-words.XXXXXXXX")" || TMPROOT=""
_tmp="${TMPDIR:-/tmp}"
case "${TMPROOT%/}" in
  ''|.|/|"${HOME%/}"|"${_tmp%/}")
    echo "test-scanners-push-lock-words: refusing to run: throwaway directory came back as '${TMPROOT}'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# Every lock and record the gate writes here is in the throwaway, never in the real state folder,
# where a fixture's pass would be trusted by a real push.
STATE="$TMPROOT/state"
export SCANNERS_STATE_DIR="$STATE"

# The gate reads the work repository list through gh for the commits a push adds. No case here may
# depend on the real list, which CI cannot read, so gh is a stand in that answers only that list.
mkdir -p "$TMPROOT/ghbin"
cat > "$TMPROOT/ghbin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *contents/repos.json*) cat "$WN_FAKE_LIST"; exit 0 ;;
esac
echo "stand in gh in test-scanners-push-lock-words.sh: unexpected call: $*" >&2
exit 1
SH
chmod +x "$TMPROOT/ghbin/gh"
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"}]}\n' > "$TMPROOT/wn-list.json"
printf '## Projects\n\nOn Dans-MacBook-Pro:\n- `~/Apps/Quillfeather`\n' > "$TMPROOT/wn-projects.md"
export WN_FAKE_LIST="$TMPROOT/wn-list.json" PATH="$TMPROOT/ghbin:$PATH"
# The gate reads a project list named this way only under the marker the runner exports.
export HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_LIST="$TMPROOT/wn-projects.md"

# One throwaway repository shaped like this one (the marker the gate keys on), with one scanner
# that records each run, so whether it was started is counted and never read from the gate's words.
REPO="$TMPROOT/repo"; RAN="$TMPROOT/ran"
: > "$RAN"
mkdir -p "$REPO/payload/hooks"
git -C "$REPO" init -q
git -C "$REPO" config user.email t@t; git -C "$REPO" config user.name t
printf '#!/usr/bin/env bash\necho runner\n' > "$REPO/payload/hooks/run-all-tests.sh"
cat > "$REPO/payload/hooks/test-kappa.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo ran >> "$RAN"
exit 0
EOF
chmod +x "$REPO/payload/hooks/run-all-tests.sh" "$REPO/payload/hooks/test-kappa.sh"
git -C "$REPO" add -A >/dev/null 2>&1; git -C "$REPO" commit -q -m "fixture" >/dev/null 2>&1
# Every case fires a push that carries nothing new, so that only the locks decide it. The gate reads
# a repository holding no remote tracking reference as one that has pushed nothing and judges its
# whole history (claude-config#3906), test-kappa.sh with it, so the repository is given the
# reference a fetch would have left: the current branch's, on the commit.
git -C "$REPO" update-ref "refs/remotes/origin/$(git -C "$REPO" symbolic-ref --quiet --short HEAD)" HEAD >/dev/null 2>&1 || {
  echo "FAIL: $(basename "$0"): the fixture's remote tracking reference could not be made, so its push would not be one that carries nothing new."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
runs(){ grep -c . "$RAN" 2>/dev/null || true; }

# Each gate call runs in a process group of its own and is stopped, with whatever it started, at
# CALL_DEADLINE seconds, so a gate that hangs fails its row by name (exit 124) and leaves nothing.
. "$DIR/lib/bounded-run.sh" || {
  echo "FAIL: $(basename "$0"): lib/bounded-run.sh is missing, so the gate calls cannot be bounded. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/hook-notice.sh"
CALL_DEADLINE="${SCANNERS_TEST_FIRE_DEADLINE:-60}"
PAYLOAD="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$REPO")"
# How long the gate waits for a lock in the calls below. Empty leaves the gate's own five seconds,
# which every case that sets nothing waits out in full; the other cases set a shorter wait, so the
# deadline still passes in each and the suite does not spend five seconds on every one (L290, L524).
LOCK_WAIT=""
push(){          # -> sets OUT to everything the gate printed and RC to its exit code
  bounded_run "$CALL_DEADLINE" env SCANNERS_PIDLOCK_WAIT_SECONDS="$LOCK_WAIT" bash "$H" <<< "$PAYLOAD"
  OUT="$BOUNDED_OUT"; RC="$BOUNDED_RC"
}
push_stdout(){   # -> the same, with standard output alone, which is all a push let through shows
  bounded_run "$CALL_DEADLINE" env SCANNERS_PIDLOCK_WAIT_SECONDS="$LOCK_WAIT" bash -c 'bash "$0" 2>/dev/null' "$H" <<< "$PAYLOAD"
  OUT="$BOUNDED_OUT"; RC="$BOUNDED_RC"
}

# Where the gate keeps the two locks for this repository and this scanner.
KEY="$(printf '%s' "$(cd "$REPO" && pwd -P)" | shasum -a 256 | awk '{print $1}')"
SLOT="$STATE/runs/$KEY/$(printf 'payload/hooks/test-kappa.sh\n\n' | shasum -a 256 | awk '{ print substr($1, 1, 20) }')-pidlock"
RECORD="$STATE/$KEY/pidlock"
mkdir -p "$STATE/runs/$KEY" "$STATE/$KEY"
holds(){ cat "$1" 2>/dev/null || true; }

# Pid 1 is running on every machine and belongs to another account, so this account's kill -0 of
# it is refused: a holder the shell could not read. Where this account may signal it, no such
# holder can be made, and the cases that need one say so on the runner's agreed line.
UNREAD=1
kill -0 1 2>/dev/null && UNREAD=""

echo "scanner lock: a holder that could not be read"
if [ -z "$UNREAD" ]; then
  echo "SUITE-PART-UNMEASURED the scanner lock whose holder could not be read: this account may signal pid 1, so no unread holder could be made"
else
  printf '1\n' > "$SLOT"
  t0="$(date +%s)"
  push
  waited=$(( $(date +%s) - t0 ))
  [ "$RC" -eq 2 ] && [ "$(holds "$SLOT")" = "1" ] && [ "$(runs)" = "0" ] \
    && check "(decision) a scanner whose lock names a process that could not be read is not started, the lock is left, and the push is refused" ok \
    || check "(decision) a scanner whose lock names a process that could not be read is not started, the lock is left, and the push is refused" "exit=$RC lock holds '$(holds "$SLOT")' kappa runs=$(runs) out=$OUT"
  [ "$waited" -ge 5 ] \
    && check "(decision) and with no deadline set by a test, the gate waited its own five seconds for that lock" ok \
    || check "(decision) and with no deadline set by a test, the gate waited its own five seconds for that lock" "the push took $waited seconds"
  line="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
  case "$line" in
    *"its lock, $SLOT, was not taken in 5 seconds"*'could not be told'*'kill -0 1 was refused'*'ps -ww -o command= -p 1 '*"names no scanners-before-push.sh, remove it with  rm $SLOT  and, if $SLOT.break is there, remove that folder with  rmdir $SLOT.break"*) said=1 ;;
    *) said="" ;;
  esac
  [ -n "$said" ] && ! grep -q 'another push held its lock' <<< "$OUT" \
    && check "(words) the refusal says whether the holder is running could not be told, why, the step and the lock, never that another push held it" ok \
    || check "(words) the refusal says whether the holder is running could not be told, why, the step and the lock, never that another push held it" "out=$OUT"
  # The step is safe to follow where ps answers badly: a line cut at the window's width can end
  # before the program's name, and a ps that cannot start names nothing for a holder that is running.
  case "$line" in
    *'an error or nothing'*'could not look'*'leave the lock'*) said=1 ;;
    *) said="" ;;
  esac
  # The row below passes on a search that finds nothing, so the same search is first shown to
  # find the plain form in a sentence that holds it.
  grep -q 'ps -p 1 ' <<< "delete the lock once  ps -p 1  shows no scanners-before-push.sh there" \
    && check "(fixture) the search for the plain ps finds it in a sentence that gives it" ok \
    || check "(fixture) the search for the plain ps finds it in a sentence that gives it" "the search did not find the plain form in its own example"
  [ -n "$said" ] && ! grep -q 'ps -p 1 ' <<< "$OUT" \
    && check "(words) and the step gives the ps that prints the whole command line, and says an error or an empty answer leaves the lock where it is" ok \
    || check "(words) and the step gives the ps that prints the whole command line, and says an error or an empty answer leaves the lock where it is" "out=$OUT"
fi

LOCK_WAIT=1

echo "scanner lock: a holder seen running (the control)"
printf '%s\n' "$$" > "$SLOT"
push
[ "$RC" -eq 2 ] && [ "$(holds "$SLOT")" = "$$" ] && [ "$(runs)" = "0" ] \
  && check "(decision) a scanner whose lock is held by a running process is not started, the lock is left, and the push is refused" ok \
  || check "(decision) a scanner whose lock is held by a running process is not started, the lock is left, and the push is refused" "exit=$RC lock holds '$(holds "$SLOT")' kappa runs=$(runs) out=$OUT"
line="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
case "$line" in
  *'another push held its lock for 1 second'*"if this repeats, remove it with  rm $SLOT  and, if $SLOT.break is there, remove that folder with  rmdir $SLOT.break"*) said=1 ;;
  *) said="" ;;
esac
[ -n "$said" ] && ! grep -q 'could not be told' <<< "$OUT" \
  && check "(words) a holder seen running is still said to be another push holding the lock" ok \
  || check "(words) a holder seen running is still said to be another push holding the lock" "out=$OUT"
rm -f "$SLOT"

# Locks no push was seen holding. None is another push, so none may be said to be one.
( exit 0 ) & GONE=$!
wait "$GONE"

echo "scanner lock: an empty file"
: > "$SLOT"; before="$(runs)"
push
[ "$RC" -eq 2 ] && [ -f "$SLOT" ] && [ ! -s "$SLOT" ] && [ "$(runs)" = "$before" ] \
  && check "(decision) a scanner whose lock is an empty file is not started, the lock is left, and the push is refused" ok \
  || check "(decision) a scanner whose lock is an empty file is not started, the lock is left, and the push is refused" "exit=$RC lock holds '$(holds "$SLOT")' kappa runs=$(runs), $before before, out=$OUT"
line="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
case "$line" in
  *"its lock, $SLOT, was not taken in 1 second"*'is an empty file'*'no push holds'*"rm $SLOT"*) said=1 ;;
  *) said="" ;;
esac
[ -n "$said" ] && ! grep -q 'another push held its lock' <<< "$OUT" \
  && check "(words) the refusal says the lock is an empty file no push holds, and the command that removes it, never that another push held it" ok \
  || check "(words) the refusal says the lock is an empty file no push holds, and the command that removes it, never that another push held it" "out=$OUT"
rm -f "$SLOT"

# No push makes a symbolic link, and every read of one sees what it points to, never the link. With
# no process number behind it, nothing was seen holding it, so it is said to be a link.
link_said(){     # $1 = the words  $2 = the lock -> 0 when they say it is a link no push makes and how to remove it, and nothing that was not seen
  case "$1" in *'is a symbolic link'*'no push makes'*"rm $2"*) ;; *) return 1 ;; esac
  ! grep -q -E 'another push held its lock|is an empty file' <<< "$1"
}
for aim in "an empty file" "nothing"; do
  echo "scanner lock: a symbolic link to $aim"
  rm -f "$TMPROOT/aim"; [ "$aim" = nothing ] || : > "$TMPROOT/aim"
  ln -s "$TMPROOT/aim" "$SLOT"; before="$(runs)"
  push
  [ "$RC" -eq 2 ] && [ -L "$SLOT" ] && [ "$(readlink "$SLOT")" = "$TMPROOT/aim" ] && [ ! -s "$TMPROOT/aim" ] && [ ! -e "$SLOT.break" ] && [ "$(runs)" = "$before" ] \
    && check "(decision) a scanner whose lock is a symbolic link to $aim is not started, the link is left as it was, and the push is refused" ok \
    || check "(decision) a scanner whose lock is a symbolic link to $aim is not started, the link is left as it was, and the push is refused" "exit=$RC lock: $(ls -l "$SLOT" 2>&1) kappa runs=$(runs), $before before, out=$OUT"
  line="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
  case "$line" in *"its lock, $SLOT, was not taken in 1 second"*) said=1 ;; *) said="" ;; esac
  [ -n "$said" ] && link_said "$line" "$SLOT" \
    && check "(words) the refusal says the lock is a symbolic link to $aim, which no push makes, and the command that removes the link, never that another push held it" ok \
    || check "(words) the refusal says the lock is a symbolic link to $aim, which no push makes, and the command that removes the link, never that another push held it" "out=$OUT"
  rm -f "$SLOT" "$TMPROOT/aim"
done

echo "scanner lock: a holder that has gone, with a takeover's folder left behind"
printf '%s\n' "$GONE" > "$SLOT"; mkdir "$SLOT.break"; before="$(runs)"
push
[ "$RC" -eq 2 ] && [ "$(holds "$SLOT")" = "$GONE" ] && [ -d "$SLOT.break" ] && [ "$(runs)" = "$before" ] \
  && check "(decision) a scanner whose lock names a process that has gone, with a takeover's folder left, is not started, both are left, and the push is refused" ok \
  || check "(decision) a scanner whose lock names a process that has gone, with a takeover's folder left, is not started, both are left, and the push is refused" "exit=$RC lock holds '$(holds "$SLOT")' kappa runs=$(runs), $before before, out=$OUT"
line="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
case "$line" in
  *"its lock, $SLOT, was not taken in 1 second"*"rocess $GONE, which it names, has gone"*"$SLOT.break is there"*"rmdir $SLOT.break"*) said=1 ;;
  *) said="" ;;
esac
[ -n "$said" ] && ! grep -q 'another push held its lock' <<< "$OUT" \
  && check "(words) the refusal says the holder has gone, what stops the takeover, and the command that removes that folder, never that another push held it" ok \
  || check "(words) the refusal says the holder has gone, what stops the takeover, and the command that removes that folder, never that another push held it" "out=$OUT"
rmdir "$SLOT.break" 2>/dev/null; rm -f "$SLOT"

# The folder left behind says nothing of the holder: one seen running is another push with or
# without it, and is never said to have gone.
echo "scanner lock: a holder seen running, with a takeover's folder left behind"
printf '%s\n' "$$" > "$SLOT"; mkdir "$SLOT.break"; before="$(runs)"
push
[ "$RC" -eq 2 ] && [ "$(holds "$SLOT")" = "$$" ] && [ -d "$SLOT.break" ] && [ "$(runs)" = "$before" ] \
  && check "(decision) a scanner whose lock is held by a running process, with a takeover's folder left, is not started, both are left, and the push is refused" ok \
  || check "(decision) a scanner whose lock is held by a running process, with a takeover's folder left, is not started, both are left, and the push is refused" "exit=$RC lock holds '$(holds "$SLOT")' kappa runs=$(runs), $before before, out=$OUT"
line="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
case "$line" in
  *'another push held its lock for 1 second'*"rmdir $SLOT.break"*) said=1 ;;
  *) said="" ;;
esac
[ -n "$said" ] && ! grep -q -E 'has gone|could not be told|was not taken in' <<< "$OUT" \
  && check "(words) a holder seen running with a takeover's folder left is still another push holding the lock, never a process that has gone" ok \
  || check "(words) a holder seen running with a takeover's folder left is still another push holding the lock, never a process that has gone" "out=$OUT"
rmdir "$SLOT.break" 2>/dev/null; rm -f "$SLOT"

echo "record lock: a holder that could not be read"
if [ -z "$UNREAD" ]; then
  echo "SUITE-PART-UNMEASURED the record lock whose holder could not be read: this account may signal pid 1, so no unread holder could be made"
else
  printf '1\n' > "$RECORD"
  push_stdout
  [ "$RC" -eq 0 ] && [ "$(holds "$RECORD")" = "1" ] && [ "$(runs)" = "1" ] && [ -z "$(cat "$STATE/$KEY"/*.txt 2>/dev/null)" ] \
    && check "(decision) with the record lock naming a process that could not be read, the scanner runs, the push goes through, the lock is left and no pass is written" ok \
    || check "(decision) with the record lock naming a process that could not be read, the scanner runs, the push goes through, the lock is left and no pass is written" "exit=$RC lock holds '$(holds "$RECORD")' kappa runs=$(runs) record: $(cat "$STATE/$KEY"/*.txt 2>/dev/null | tr '\n' ';') out=$OUT"
  why="$(hook_notice_verdict "$OUT" 'The scanners that passed were not remembered, because its lock, .* was not taken in 1 second, so a retry runs them again[.] Whether process 1, .*could not be told.*kill -0 1 was refused.*ps -ww -o command= -p 1 .*names no scanners-before-push[.]sh, remove it with  rm .* remove that folder with  rmdir .*an error or nothing.*leave the lock')"
  [ -z "$why" ] && grep -q -F -- "$RECORD" <<< "$OUT" && ! grep -q 'another push held its lock' <<< "$OUT" \
    && check "(words) the pass not remembered says whether the record lock's holder is running could not be told, why, the step and the lock" ok \
    || check "(words) the pass not remembered says whether the record lock's holder is running could not be told, why, the step and the lock" "$why out=$OUT"
  rm -f "$RECORD"
fi

echo "record lock: an empty file"
: > "$RECORD"; before="$(runs)"
push_stdout
[ "$RC" -eq 0 ] && [ -f "$RECORD" ] && [ ! -s "$RECORD" ] && [ "$(( $(runs) - before ))" -eq 1 ] && [ -z "$(cat "$STATE/$KEY"/*.txt 2>/dev/null)" ] \
  && check "(decision) with the record lock an empty file, the scanner runs, the push goes through, the lock is left and no pass is written" ok \
  || check "(decision) with the record lock an empty file, the scanner runs, the push goes through, the lock is left and no pass is written" "exit=$RC lock holds '$(holds "$RECORD")' kappa runs=$(runs), $before before, record: $(cat "$STATE/$KEY"/*.txt 2>/dev/null | tr '\n' ';') out=$OUT"
why="$(hook_notice_verdict "$OUT" 'The scanners that passed were not remembered, because its lock, .* was not taken in 1 second, so a retry runs them again[.] It is an empty file.*no push holds.* rm ')"
[ -z "$why" ] && grep -q -F -- "$RECORD" <<< "$OUT" && ! grep -q 'another push held its lock' <<< "$OUT" \
  && check "(words) the pass not remembered says the record lock is an empty file no push holds, and the command that removes it" ok \
  || check "(words) the pass not remembered says the record lock is an empty file no push holds, and the command that removes it" "$why out=$OUT"
# A command to copy ends its line: a full stop or a comma straight after it is copied with it.
ends_line(){     # $1 = what the gate printed  $2 = a pattern -> nothing when a line of its systemMessage ends on it
  hook_notice_verdict "$1" "(?m)$2\$"
}
why="$(ends_line "$OUT" 'It is an empty file.* Remove it with  rm [^ ]+/pidlock')"
[ -z "$why" ] \
  && check "(words) and the command that removes it ends its line, with no full stop or comma after it to be copied with it" ok \
  || check "(words) and the command that removes it ends its line, with no full stop or comma after it to be copied with it" "$why"
rm -f "$RECORD"

echo "record lock: a symbolic link to an empty file"
: > "$TMPROOT/aim"; ln -s "$TMPROOT/aim" "$RECORD"; before="$(runs)"
push_stdout
[ "$RC" -eq 0 ] && [ -L "$RECORD" ] && [ "$(readlink "$RECORD")" = "$TMPROOT/aim" ] && [ ! -s "$TMPROOT/aim" ] && [ "$(( $(runs) - before ))" -eq 1 ] && [ -z "$(cat "$STATE/$KEY"/*.txt 2>/dev/null)" ] \
  && check "(decision) with the record lock a symbolic link to an empty file, the scanner runs, the push goes through, the link is left as it was and no pass is written" ok \
  || check "(decision) with the record lock a symbolic link to an empty file, the scanner runs, the push goes through, the link is left as it was and no pass is written" "exit=$RC lock: $(ls -l "$RECORD" 2>&1) kappa runs=$(runs), $before before, record: $(cat "$STATE/$KEY"/*.txt 2>/dev/null | tr '\n' ';') out=$OUT"
why="$(hook_notice_verdict "$OUT" 'The scanners that passed were not remembered, because its lock, .* was not taken in 1 second, so a retry runs them again[.] It is a symbolic link.*no push makes.* rm ')"
[ -z "$why" ] && link_said "$OUT" "$RECORD" \
  && check "(words) the pass not remembered says the record lock is a symbolic link, which no push makes, and the command that removes the link" ok \
  || check "(words) the pass not remembered says the record lock is a symbolic link, which no push makes, and the command that removes the link" "$why out=$OUT"
why="$(ends_line "$OUT" 'It is a symbolic link.* Remove it with  rm [^ ]+/pidlock')"
[ -z "$why" ] \
  && check "(words) and the command that removes the link ends its line, with no full stop or comma after it to be copied with it" ok \
  || check "(words) and the command that removes the link ends its line, with no full stop or comma after it to be copied with it" "$why"
rm -f "$RECORD" "$TMPROOT/aim"

echo "record lock: a holder that has gone, with a takeover's folder left behind"
printf '%s\n' "$GONE" > "$RECORD"; mkdir "$RECORD.break"; before="$(runs)"
push_stdout
[ "$RC" -eq 0 ] && [ "$(holds "$RECORD")" = "$GONE" ] && [ -d "$RECORD.break" ] && [ "$(( $(runs) - before ))" -eq 1 ] && [ -z "$(cat "$STATE/$KEY"/*.txt 2>/dev/null)" ] \
  && check "(decision) with the record lock naming a process that has gone and a takeover's folder left, the scanner runs, the push goes through, both are left and no pass is written" ok \
  || check "(decision) with the record lock naming a process that has gone and a takeover's folder left, the scanner runs, the push goes through, both are left and no pass is written" "exit=$RC lock holds '$(holds "$RECORD")' kappa runs=$(runs), $before before, record: $(cat "$STATE/$KEY"/*.txt 2>/dev/null | tr '\n' ';') out=$OUT"
why="$(hook_notice_verdict "$OUT" "The scanners that passed were not remembered, because its lock, .* was not taken in 1 second, so a retry runs them again[.] Process $GONE, which it names, has gone.*[.]break is there.* rmdir ")"
[ -z "$why" ] && grep -q -F -- "$RECORD.break" <<< "$OUT" && ! grep -q 'another push held its lock' <<< "$OUT" \
  && check "(words) the pass not remembered says the record lock's holder has gone, what stops the takeover, and the command that removes that folder" ok \
  || check "(words) the pass not remembered says the record lock's holder has gone, what stops the takeover, and the command that removes that folder" "$why out=$OUT"
why="$(ends_line "$OUT" 'remove that folder with  rmdir [^ ]+[.]break')"
[ -z "$why" ] \
  && check "(words) and the command that removes the folder ends its line, with no full stop or comma after it to be copied with it" ok \
  || check "(words) and the command that removes the folder ends its line, with no full stop or comma after it to be copied with it" "$why"
rmdir "$RECORD.break" 2>/dev/null; rm -f "$RECORD"

echo "record lock: a holder seen running"
printf '%s\n' "$$" > "$RECORD"; before="$(runs)"
push_stdout
[ "$RC" -eq 0 ] && [ "$(holds "$RECORD")" = "$$" ] && [ ! -e "$RECORD.break" ] && [ "$(( $(runs) - before ))" -eq 1 ] && [ -z "$(cat "$STATE/$KEY"/*.txt 2>/dev/null)" ] \
  && check "(decision) with the record lock held by a process seen running, the scanner runs, the push goes through, the lock is left and no pass is written" ok \
  || check "(decision) with the record lock held by a process seen running, the scanner runs, the push goes through, the lock is left and no pass is written" "exit=$RC lock holds '$(holds "$RECORD")' kappa runs=$(runs), $before before, record: $(cat "$STATE/$KEY"/*.txt 2>/dev/null | tr '\n' ';') out=$OUT"
why="$(ends_line "$OUT" 'The scanners that passed were not remembered, because another push held its lock for 1 second, so a retry runs them again[.] If this repeats, remove it with  rm [^ ]+  and, if [^ ]+[.]break is there, remove that folder with  rmdir [^ ]+[.]break')"
[ -z "$why" ] && grep -q -F -- "rm $RECORD " <<< "$OUT" && ! grep -q -E 'could not be told|was not taken in' <<< "$OUT" \
  && check "(words) the pass not remembered says another push held the record lock, then the commands that remove it, which end the line with no full stop or comma after either" ok \
  || check "(words) the pass not remembered says another push held the record lock, then the commands that remove it, which end the line with no full stop or comma after either" "$why out=$OUT"
rm -f "$RECORD"

echo "the wait the gate hands the lock helper"
# Whether the setting reaches the wait is asked of the take, never of the clock around a push,
# which on a busy machine says more of the machine than of the gate. A copy of the gate is given a
# lock helper that is the real one with its take recording, per call, the seconds it was handed,
# what it answered and how long it took. Two settings are then compared with each other: each must
# be handed on as it was set, and named in its refusal. These pushes come before the control that
# writes a pass, after which a push of this tree has no scanner to start and takes no scanner lock.
REC="$TMPROOT/rec"; WAITS="$TMPROOT/waits"
mkdir -p "$REC/lib"
cp "$H" "$REC/scanners-before-push.sh"
for f in "$DIR"/lib/*; do
  [ "$(basename "$f")" = pid-lock.sh ] || ln -s "$f" "$REC/lib/$(basename "$f")"
done
cat > "$REC/lib/pid-lock.sh" <<EOF
. "$DIR/lib/pid-lock.sh"
eval "real_\$(declare -f take_pid_lock)"
take_pid_lock(){
  local rc=0 t0
  t0="\$(date +%s)"
  real_take_pid_lock "\$@" || rc=\$?
  printf '%s %s %s\n' "\$2" "\$rc" "\$(( \$(date +%s) - t0 ))" >> "$WAITS"
  return "\$rc"
}
EOF
push_rec(){      # $1 = the seconds to set -> OUT and RC as push gives them, and the takes in $WAITS
  : > "$WAITS"
  bounded_run "$CALL_DEADLINE" env SCANNERS_PIDLOCK_WAIT_SECONDS="$1" bash "$REC/scanners-before-push.sh" <<< "$PAYLOAD"
  OUT="$BOUNDED_OUT"; RC="$BOUNDED_RC"
}
handed(){ awk '{ print $1 }' "$WAITS" | sort -u | tr '\n' ' '; }
gave_up(){ awk '$2 == 1' "$WAITS" | grep -c . || true; }
gave_up_handed(){ awk '$2 == 1 { print $1 }' "$WAITS" | sort -u | tr '\n' ' '; }
says(){          # $1 = seconds -> the gate's words for them
  if [ "$1" = 1 ]; then printf '1 second'; else printf '%s seconds' "$1"; fi
}
# A take that gave up before the seconds it was handed had passed.
cut_short(){ awk '$2 == 1 && $3 < $1' "$WAITS" | grep -c . || true; }
printf '%s\n' "$$" > "$SLOT"; before="$(runs)"
push_rec 1
rc1="$RC"; handed1="$(handed)"; gave1="$(gave_up)"; short1="$(cut_short)"; line1="$(grep 'test-kappa.sh' <<< "$OUT" || true)"; out1="$OUT"
waited1="$(gave_up_handed)"; waited1="${waited1% }"
push_rec 2
rc2="$RC"; handed2="$(handed)"; gave2="$(gave_up)"; short2="$(cut_short)"; line2="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
waited2="$(gave_up_handed)"; waited2="${waited2% }"
[ "$rc1" -eq 2 ] && [ "$rc2" -eq 2 ] && [ "$(holds "$SLOT")" = "$$" ] && [ "$(runs)" = "$before" ] && [ "$gave1" -ge 1 ] && [ "$gave2" -ge 1 ] \
  && check "(fixture) the gate with the recording helper refuses a push on a held lock as the gate does, and a take that gave up was recorded each time" ok \
  || check "(fixture) the gate with the recording helper refuses a push on a held lock as the gate does, and a take that gave up was recorded each time" "exits $rc1 and $rc2, lock holds '$(holds "$SLOT")', kappa runs=$(runs), $before before, takes that gave up: $gave1 and $gave2, out=$out1"
[ "$handed1" = "1 " ] && [ "$handed2" = "2 " ] \
  && check "(decision) the gate hands the lock helper the seconds its setting gives: one when set to one, two when set to two" ok \
  || check "(decision) the gate hands the lock helper the seconds its setting gives: one when set to one, two when set to two" "handed '$handed1' when set to 1 and '$handed2' when set to 2"
[ "$short1" = 0 ] && [ "$short2" = 0 ] \
  && check "(decision) and no take gave up before the seconds it was handed had passed" ok \
  || check "(decision) and no take gave up before the seconds it was handed had passed" "takes cut short: $short1 when set to 1, $short2 when set to 2; the last push's takes (handed, answer, seconds): $(tr '\n' ';' < "$WAITS")"
# Each refusal is held to what its own take was handed, whatever the setting was, so words that
# name the setting while the take waited something else fail here too.
case "$line1" in *"another push held its lock for $(says "$waited1") while"*) said=1 ;; *) said="" ;; esac
case "$line2" in *"another push held its lock for $(says "$waited2") while"*) ;; *) said="" ;; esac
[ -n "$said" ] && [ -n "$waited1" ] && [ -n "$waited2" ] && [ "$waited1" != "$waited2" ] \
  && check "(words) and each refusal names the seconds the take that gave up was handed, which differ between the two" ok \
  || check "(words) and each refusal names the seconds the take that gave up was handed, which differ between the two" "handed '$waited1': $line1 | handed '$waited2': $line2"
# With nothing set, the gate's own five seconds are asked of the take as well, and the refusal is
# held to them: a gate that hands its helper fewer seconds than its words name fails here on any
# machine, where the clock around a push says so only on a fast one.
push_rec_unset(){   # -> OUT and RC as push gives them, and the takes in $WAITS
  : > "$WAITS"
  bounded_run "$CALL_DEADLINE" env -u SCANNERS_PIDLOCK_WAIT_SECONDS bash "$REC/scanners-before-push.sh" <<< "$PAYLOAD"
  OUT="$BOUNDED_OUT"; RC="$BOUNDED_RC"
}
push_rec_unset
rc3="$RC"; handed3="$(handed)"; gave3="$(gave_up)"; line3="$(grep 'test-kappa.sh' <<< "$OUT" || true)"
waited3="$(gave_up_handed)"; waited3="${waited3% }"
[ "$rc3" -eq 2 ] && [ "$(holds "$SLOT")" = "$$" ] && [ "$(runs)" = "$before" ] && [ "$gave3" -ge 1 ] && [ "$handed3" = "5 " ] \
  && check "(decision) with no deadline set by a test, the gate hands the lock helper five seconds on every take, and refuses the push on the held lock" ok \
  || check "(decision) with no deadline set by a test, the gate hands the lock helper five seconds on every take, and refuses the push on the held lock" "handed '$handed3' with nothing set, exit $rc3, lock holds '$(holds "$SLOT")', kappa runs=$(runs), $before before, takes that gave up: $gave3, out=$OUT"
case "$line3" in *"another push held its lock for $(says "$waited3") while"*) said=1 ;; *) said="" ;; esac
[ -n "$said" ] && [ -n "$waited3" ] \
  && check "(words) and its refusal names the seconds the take that gave up was handed" ok \
  || check "(words) and its refusal names the seconds the take that gave up was handed" "handed '$waited3': $line3"
rm -f "$SLOT"

echo "no lock held (the control)"
before="$(runs)"
push
[ "$RC" -eq 0 ] && [ ! -e "$SLOT" ] && [ ! -e "$RECORD" ] && [ "$(( $(runs) - before ))" -eq 1 ] && [ -n "$(cat "$STATE/$KEY"/*.txt 2>/dev/null)" ] \
  && check "(decision) with neither lock held the push goes through, the pass is written and no lock is left" ok \
  || check "(decision) with neither lock held the push goes through, the pass is written and no lock is left" "exit=$RC slot lock: '$(holds "$SLOT")' record lock: '$(holds "$RECORD")' kappa runs=$(runs), $before before, out=$OUT"
! grep -q -E 'could not be told|held its lock' <<< "$OUT" \
  && check "(words) and nothing is said of a lock" ok \
  || check "(words) and nothing is said of a lock" "out=$OUT"

echo "the words for a lock other pushes let go of and take while the gate looks at it"
# The gate chooses its words from looks at the lock, and other pushes go on meanwhile: a holder
# lets go of its lock, and a push takes one that is not there, which then appears already holding
# its number. Neither leaves an empty file. So the words are asked for from a lock a running
# process holds, with the next of those moves made, or not, before each step the gate takes on the
# way to calling a lock empty, in every combination: none may call it an empty file no push holds.
# The steps are counted from the gate as it is read, so the moves reach every look it takes.
WORDS_FN="$(sed -n '/^_sc_lock_unread_words(){/,/^}$/p' "$H")"
words_sched(){   # $1 = the schedule, bit i set = a move before step i+1  $2 = held|empty -> the words
  (
    L="$TMPROOT/sched-pidlock"; PID_LOCK_UNREAD=""
    command rm -f "$L"
    case "$2" in held) printf '%s\n' "$$" > "$L" ;; empty) : > "$L" ;; esac
    . "$DIR/lib/pid-lock.sh"
    eval "$WORDS_FN"
    n=0; sched="$1"; depth="$BASH_SUBSHELL"; was_cmd=""; was_fn=""
    words_move(){
      local fn="${FUNCNAME[1]:-}" entry=0
      # Entering a function fires once more for the call that entered it, which is no step of its own.
      [ "$BASH_COMMAND" != "$was_cmd" ] || [ "$fn" = "$was_fn" ] || entry=1
      was_cmd="$BASH_COMMAND"; was_fn="$fn"
      [ "$entry" -eq 0 ] || return 0
      # The gate's one look at the lock is the library's, so its steps are counted as well.
      case "$fn" in _sc_lock_unread_words|pid_lock_is_empty_file) ;; *) return 0 ;; esac
      # A step inside a command substitution is part of the step that holds it.
      [ "$BASH_SUBSHELL" = "$depth" ] || return 0
      n=$(( n + 1 )); echo "$n" > "$TMPROOT/sched.steps"
      [ $(( (sched >> (n - 1)) & 1 )) -eq 1 ] || return 0
      if [ -s "$L" ]; then command rm -f "$L"; echo let-go >> "$TMPROOT/sched.moves"
      elif [ ! -e "$L" ]; then printf '%s\n' "$$" > "$L"; echo taken >> "$TMPROOT/sched.moves"; fi
    }
    set -T
    trap words_move DEBUG
    _sc_lock_unread_words "$L"
    trap - DEBUG
  )
}
rm -f "$TMPROOT/sched.steps" "$TMPROOT/sched.moves"
got="$(words_sched 0 empty)"
# The steps the gate took to call an empty lock empty: the schedules below make moves up to the last.
steps="$(cat "$TMPROOT/sched.steps" 2>/dev/null || true)"
case "$steps" in ''|*[!0-9]*) steps=0 ;; esac
case "$got" in *'is an empty file'*'no push holds'*) said=1 ;; *) said="" ;; esac
[ -n "$WORDS_FN" ] && [ -n "$said" ] && [ "$steps" -ge 1 ] && [ "$steps" -le 9 ] \
  && check "(fixture) the gate's words for a lock were found, call an empty lock empty, and take few enough steps to run every schedule of them" ok \
  || check "(fixture) the gate's words for a lock were found, call an empty lock empty, and take few enough steps to run every schedule of them" "steps=$steps words=$got"
[ "$steps" -le 9 ] || steps=0
bad=""; s=0
while [ "$s" -lt $(( 1 << steps )) ]; do
  case "$(words_sched "$s" held)" in *'empty file'*|*'no push holds'*) bad="$bad $s" ;; esac
  s=$(( s + 1 ))
done
grep -q let-go "$TMPROOT/sched.moves" 2>/dev/null && grep -q taken "$TMPROOT/sched.moves" 2>/dev/null \
  && check "(fixture) the schedules made both moves between the gate's steps" ok \
  || check "(fixture) the schedules made both moves between the gate's steps" "moves made: $(sort "$TMPROOT/sched.moves" 2>&1 | uniq -c | tr '\n' ';')"
[ -z "$bad" ] \
  && check "(words) a lock its holder lets go of, or a push takes, while the gate looks at it is never called an empty file that no push holds" ok \
  || check "(words) a lock its holder lets go of, or a push takes, while the gate looks at it is never called an empty file that no push holds" "schedules (the moves as a bit mask) that called it one:$bad"
rm -f "$TMPROOT/sched-pidlock" "$TMPROOT/sched.steps" "$TMPROOT/sched.moves"

echo "the lock deadline a test may set"
# The lines of the gate that read the setting, run alone with each value, so the rule is asked of
# the gate's own text without a push that would wait the deadline out for every value.
SEAM="$(sed -n '/^_sc_pidlock_wait=5$/,/^fi$/p' "$H")"
seam_gives(){   # $1 = the hooks' test marker, or empty for none  $2 = the value asked -> the seconds the gate would wait
  env -u HOOK_TESTS_RUNNING -u SCANNERS_PIDLOCK_WAIT_SECONDS ${1:+HOOK_TESTS_RUNNING="$1"} SCANNERS_PIDLOCK_WAIT_SECONDS="$2" \
    bash -c 'eval "$1"; printf %s "${_sc_pidlock_wait:-unset}"' _ "$SEAM"
}
got="$(seam_gives 1 1) $(seam_gives 1 4)"
[ -n "$SEAM" ] && [ "$got" = "1 4" ] \
  && check "(fixture) the gate's reading of the setting was found, and gives one and four seconds when asked" ok \
  || check "(fixture) the gate's reading of the setting was found, and gives one and four seconds when asked" "got '$got' from: $SEAM"
# A wait longer than the gate's own could carry a push past a lock that today's push stops at, so
# the setting may only shorten it.
got="$(seam_gives 1 5) $(seam_gives 1 6) $(seam_gives 1 9) $(seam_gives 1 60) $(seam_gives 1 0) $(seam_gives 1 04) $(seam_gives 1 1.5) $(seam_gives 1 abc) $(seam_gives 1 '')"
[ "$got" = "5 5 5 5 5 5 5 5 5" ] \
  && check "(decision) a deadline set by a test can only shorten the gate's five seconds: five and above, zero and anything that is no whole number leave it at five" ok \
  || check "(decision) a deadline set by a test can only shorten the gate's five seconds: five and above, zero and anything that is no whole number leave it at five" "got '$got', wanted nine fives"
got="$(seam_gives '' 1) $(seam_gives 0 1) $(seam_gives yes 1)"
[ "$got" = "5 5 5" ] \
  && check "(decision) and without the hooks' test marker set to 1 the setting is not read at all" ok \
  || check "(decision) and without the hooks' test marker set to 1 the setting is not read at all" "got '$got', wanted three fives"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
