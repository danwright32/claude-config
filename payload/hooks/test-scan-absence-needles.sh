#!/usr/bin/env bash
# Tests for the scan that finds an absence assertion nothing can satisfy (claude-config#371).
#
# A `! grep -q 'NEEDLE'` assertion is satisfied by ABSENCE, so a needle that can never match is
# indistinguishable from the behaviour being correct (L159, L100). On 2026-09-11 a fixture's sample
# text was reworded and two assertions were left matching the old wording: the positive one failed
# honestly, and the negative one passed while searching for a string that existed nowhere in the
# run.
#
# Driven against fixtures FIRST, so every outcome the scan can report is produced rather than
# merely reachable (L151), and against the real tree at the end, because a scan proven only over
# files this suite wrote says nothing about the one anybody runs (L52).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$DIR/scan-absence-needles.py"
# WHERE THIS IS RUNNING. Two copies of these hooks exist: the repo's payload/hooks, which sits
# beside a claude-sync and a payload/, and the INSTALLED copy under the config root, which does
# not. `$DIR/../..` is the repo in the first and the HOME DIRECTORY in the second, so a suite that
# assumes the first walks all of $HOME in the second. Measured 2026-09-11: that is what made
# `claude-sync recheck` exceed its 30 minute ceiling and report the whole config unverified.
#
# Said in the one agreed shape the runner reads, so it is reported as NOT RUN rather than as broken
# code, and never as a pass: this suite is about the repo, and the installed copy is not one.
# The checkout is found by the one shared test, lib/checkout-root.sh (claude-config#1567, #1663),
# which prints nothing for an installed copy or a copy inside some other repository.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
if [ -z "$REPO" ]; then
  echo "test-scan-absence-needles: $DIR/.. is not the payload of a claude-config checkout, so there was nothing here to scan." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the repository above it, and $DIR/.. is not the payload of one"
  echo "passed: 0, failed: 0"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 2
fi

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
says(){ case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "did not say '$3'" ;; esac; }
silentabout(){ case "$2" in *"$3"*) check "$1" "it named '$3'" ;; *) check "$1" ok ;; esac; }

[ -f "$SCAN" ] || { echo "FAIL: no scan at $SCAN"; echo "passed: 0, failed: 1"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

FIX="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/scan-absence.XXXXXXXX")" && pwd -P)"
trap 'rm -rf "$FIX"' EXIT

RC=0; OUT=""
run(){ OUT="$(python3 "$SCAN" --root "$FIX" --baseline "$FIX/baseline.txt" 2>&1)"; RC=$?; }

echo "scan absence needles: the fault it was written for"

# The incident, in miniature: a fixture reworded, a negative assertion left behind. The needle it
# searches for exists nowhere in the file, so it can never match and asserts nothing.
cat > "$FIX/test-drifted.sh" <<'EOF'
out="$(printf 'this entry publishes normally\n')"
check "the positive twin"      "grep -q 'publishes normally' <<< \"$out\""
check "the absence assertion"  "! grep -q 'is NOT published' <<< \"$out\""
EOF
printf '# empty\n' > "$FIX/baseline.txt"
run
check "a needle that appears nowhere else is reported" "$([ "$RC" -ne 0 ] && echo ok || echo "exit $RC")"
says "and the finding names the file and the line" "$OUT" "test-drifted.sh:3"
says "and quotes the needle, so it can be found" "$OUT" "is NOT published"

echo "scan absence needles: and nothing it should leave alone"

# A needle the fixture DOES contain is the ordinary, correct case: the assertion is about text the
# run really can produce. A scan that fired on those would report every suite in the repo (L104).
cat > "$FIX/test-drifted.sh" <<'EOF'
out="$(printf 'this entry publishes normally\n')"
check "the positive twin"      "grep -q 'publishes normally' <<< \"$out\""
check "the absence assertion"  "! grep -q 'publishes normally' <<< \"$out2\""
EOF
run
check "a needle the file does contain is not reported" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"

# A needle built at RUN TIME is a different question and this one does not answer it. Guessing
# what it will hold would be a finding about the scanner rather than about the assertion.
cat > "$FIX/test-drifted.sh" <<'EOF'
check "a constructed needle" "! grep -q \"$wanted\" <<< \"$out\""
check "another"              "! grep -q \"${prefix}-suffix\" <<< \"$out\""
EOF
run
check "a needle built at run time is not judged" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
silentabout "and is not named in the report either" "$OUT" "suffix"

# An ANCHORED pattern can never appear mid line in the file that writes it, so judging it whole
# would report every anchored assertion in the repo. It is judged on its literal runs.
cat > "$FIX/test-drifted.sh" <<'EOF'
printf 'skills: one file differs\n' > "$out"
check "the absence assertion" "! grep -qE '^skills: .*differs' \"$out\""
EOF
run
check "an anchored pattern is judged on its literal parts, not whole" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"

echo "scan absence needles: the baseline is a ratchet in both directions"

cat > "$FIX/test-drifted.sh" <<'EOF'
check "the absence assertion" "! grep -q 'a string written nowhere else at all' <<< \"$out\""
EOF
printf 'test-drifted.sh: 1\n' > "$FIX/baseline.txt"
run
check "a finding the baseline already records does not fail the scan" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
printf 'test-drifted.sh: 2\n' > "$FIX/baseline.txt"
run
check "a baseline claiming more than the file has is refused" "$([ "$RC" -ne 0 ] && echo ok || echo "exit $RC")"
says "and says the number is stale" "$OUT" "stale"

echo "scan absence needles: a heredoc ends where bash ends it"

# The end marker is the whole word with its quotes taken out (claude-config#2080): <<'E'OF and
# <<E"OF" end at EOF, <<END-OF at END-OF. A pattern of its own ended them at E, E and END, which no
# line is, so every assertion after the first such heredoc went unjudged and the scan passed a file
# it had never read. A heredoc opener written inside a quoted string opens nothing.
for _m in "'E'OF:EOF" 'E"OF":EOF' 'END-OF:END-OF' "\"x <<EOF\\\\nhi\\\\nEOF\":"; do
  _open="${_m%:*}"; _end="${_m##*:}"
  {
    if [ -n "$_end" ]; then
      printf 'cat > f %s%s\n' '<''<' "$_open"
      printf '%s\n' "check \"fixture\" \"! grep -q 'inside the body only' <<< \\\"\$o\\\"\"" "$_end"
    else
      printf 'printf %s > f\n' "$_open"
    fi
    printf '%s\n' "check \"after\" \"! grep -q 'a needle written once after the body' <<< \\\"\$o\\\"\""
  } > "$FIX/test-drifted.sh"
  printf '# none\n' > "$FIX/baseline.txt"
  run
  check "#2080 the assertion after a heredoc opened with $_open is judged" "$([ "$RC" -eq 1 ] && echo ok || echo "exit $RC: $OUT")"
  says "#2080 and named, after $_open" "$OUT" "a needle written once after the body"
  silentabout "#2080 while the body of $_open is fixture text" "$OUT" "inside the body only"
done

# A run that scanned NOTHING passes every comparison at once and reads exactly like a clean tree
# (L98), so it refuses instead.
# A file this cannot OPEN is not a file with nothing in it. Returning "nothing judged, no
# findings" would make an unreadable file indistinguishable from a clean one, and the count it
# feeds is the whole verdict (L10, L11, L215).
UNREAD="$FIX/unreadable"; mkdir -p "$UNREAD"
printf 'echo hi\n' > "$UNREAD/test-x.sh"
chmod 000 "$UNREAD/test-x.sh"
printf '# empty\n' > "$UNREAD/baseline.txt"
OUT="$(python3 "$SCAN" --root "$UNREAD" --baseline "$UNREAD/baseline.txt" 2>&1)"; RC=$?
chmod 644 "$UNREAD"/*.sh 2>/dev/null || true
check "a file it cannot read is a finding, not a clean result" "$([ "$RC" -ne 0 ] && echo ok || echo "exit $RC: $OUT")"
says "and it says the file could not be read" "$OUT" "could not be read"

EMPTY="$FIX/empty"; mkdir -p "$EMPTY"
OUT="$(python3 "$SCAN" --root "$EMPTY" --baseline "$FIX/baseline.txt" 2>&1)"; RC=$?
check "a run that found no suites refuses rather than passing" "$([ "$RC" -eq 2 ] && echo ok || echo "exit $RC")"
# And a missing baseline is not an empty one: with nothing to compare against, nothing was verified.
OUT="$(python3 "$SCAN" --root "$FIX" --baseline "$FIX/no-such-baseline.txt" 2>&1)"; RC=$?
check "a missing baseline refuses rather than treating every finding as new" "$([ "$RC" -eq 2 ] && echo ok || echo "exit $RC")"
# Where a heredoc ends is lib/shell-words.py's answer, read through lib/shell_code_lines.py, and the
# scan keeps no reading of its own to fall back on (claude-config#2080). Without it nothing was
# judged, which is said, and never reported as a tree agreeing with its baseline.
NOREADER="$FIX/noreader"; mkdir -p "$NOREADER/lib" "$NOREADER/tree"
cp "$SCAN" "$NOREADER/"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$NOREADER/lib" ratchet.py shell_code_lines.py \
  || check "#2147 the hook helpers install into $NOREADER/lib" "the install refused"
printf 'echo hi\n' > "$NOREADER/tree/test-x.sh"
printf '# none\n' > "$NOREADER/baseline.txt"
OUT="$(python3 "$NOREADER/scan-absence-needles.py" --root "$NOREADER/tree" --baseline "$NOREADER/baseline.txt" 2>&1)"; RC=$?
check "#2080 without the shared reader the scan refuses" "$([ "$RC" -eq 2 ] && echo ok || echo "exit $RC: $OUT")"
says "#2080 and names the reader it could not load" "$OUT" "lib/shell-words.py could not be loaded"
rm -rf "$NOREADER"

# The scan leaves no bytecode in lib (#2600). Its ratchet and shell_code_lines imports left
# lib/__pycache__ behind, which failed test-work-names.sh's #2444 check beside this suite in CI. Run
# in a private copy of lib with the environment's bytecode switches cleared, as
# test-scan-subshell-globals.sh measures its sibling (#2076, L322).
PYC="$FIX/pyc2600"; mkdir -p "$PYC/lib" "$PYC/tree"
cp "$SCAN" "$PYC/"
python3 -B "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$PYC/lib" ratchet.py shell_code_lines.py shell-words.py \
  || check "#2600 the hook helpers install into $PYC/lib" "the install refused"
printf 'echo hi\n' > "$PYC/tree/test-x.sh"
printf '# none\n' > "$PYC/baseline.txt"
OUT="$(env -u PYTHONDONTWRITEBYTECODE -u PYTHONPYCACHEPREFIX python3 "$PYC/scan-absence-needles.py" --root "$PYC/tree" --baseline "$PYC/baseline.txt" 2>&1)"; RC=$?
check "#2600 control: the copied scan ran and judged its tree" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
_pyc="$(find "$PYC/lib" -name '*.pyc' 2>/dev/null | sed 's#.*/##' | tr '\n' ' ')"
check "#2600 the scan leaves no bytecode in lib" "$([ -z "$_pyc" ] && echo ok || echo "it wrote [$_pyc]")"
rm -rf "$PYC"

echo "scan absence needles: and the real tree it ships to guard"

OUT="$(cd "$REPO" && python3 "$SCAN" --root . 2>&1)"; RC=$?
check "the real tree agrees with its own baseline" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
# A scan that judged nothing would agree with any baseline at all (L98).
_judged="$(printf '%s\n' "$OUT" | sed -n 's/^scan-absence-needles: \([0-9]*\) absence assertion.*/\1/p')"
check "and it really judged the repo's assertions, rather than none" "$([ "${_judged:-0}" -gt 50 ] && echo ok || echo "judged ${_judged:-0}")"
# One tree, one verdict, whichever folder of it --root names (claude-config#443). Findings were
# keyed relative to --root while the baseline is written relative to the checkout, so the sibling
# scan went red on `--root payload` over a tree `--root .` passed. This one shared the keying.
OUT="$(cd "$REPO" && python3 "$SCAN" --root payload 2>&1)"; RC=$?
check "the real tree scanned as payload/ alone agrees with the baseline" "$([ "$RC" -eq 0 ] && echo ok || echo "exit $RC: $OUT")"
# The entry for tests/, which that scan never read, is said to be not judged rather than stale.
case "$OUT" in
  *"not judged: "*"tests/test-claude-sync.sh"*) check "and it names the entry it did not judge" ok ;;
  *) check "and it names the entry it did not judge" "did not say it: $OUT" ;;
esac

echo
# A NESTED CHECKOUT IS A SECOND COPY OF THE SAME TREE (claude-config#504, L234). This walk prunes
# .git, node_modules and __pycache__ and nothing else, so a worktree under .claude/worktrees is
# counted as though its files were the repository's own. Measured 2026-09-19 with two worktrees
# open: 166 shell files became 498, every tree wide count roughly tripled, and both ratchets went
# red on a tree nobody had changed. That is what made `claude-sync recheck` record this Mac as
# broken from one checkout and healthy from another, because only one of them had worktrees in it.
NEST="$FIX/nested"
mkdir -p "$NEST/payload/hooks" "$NEST/.claude/worktrees/copy/payload/hooks"
cat > "$NEST/payload/hooks/test-outer.sh" <<'NESTEOF'
#!/usr/bin/env bash
out="$(some_command)"
! grep -q 'a needle that is present here' <<< "$out" && echo ok
echo 'a needle that is present here'
NESTEOF
cp "$NEST/payload/hooks/test-outer.sh" "$NEST/.claude/worktrees/copy/payload/hooks/test-outer.sh"
nest_out="$(python3 "$SCAN" --root "$NEST" --baseline /dev/null 2>&1 || true)"
# Parameter expansion, not a pipeline: a short circuiting consumer like `head -1` kills the
# producer feeding it under pipefail, and the pipeline then reports a failure that never happened
# (L183). test-pipefail-shortcircuit.sh caught this exact line, and it is the second time today.
nest_n="${nest_out#*across }"
nest_n="${nest_n%% *}"
case "$nest_n" in ''|*[!0-9]*) nest_n=0 ;; esac
[ "$nest_n" = "1" ] \
  && check "a nested checkout is not scanned as part of the tree above it" ok \
  || check "a nested checkout is not scanned as part of the tree above it" "it counted $nest_n file(s), so the copy under .claude/worktrees was counted too: $nest_out"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
