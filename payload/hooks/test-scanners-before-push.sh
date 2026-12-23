#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/scanners-before-push.sh"

. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

checkout_parts(){
  local REAL _sel _unpublished _want _real_floor _real_n _lockers _ln _sf _code _reg _declared _onfail _default _cap
  REAL="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
  if [ -n "$REAL" ] && [ -f "$REAL/payload/hooks/run-all-tests.sh" ]; then
  _sel="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$REAL" \
          | SCANNERS_LIST=1 SCANNERS_FLOOR=1 WORK_NAMES_REGISTRY_READER="$WN_READER" bash "$H" 2>&1)"
  _real_floor="$(grep '^FLOOR-' <<< "$_sel" || true)"
  _sel="$(grep -v '^FLOOR-' <<< "$_sel" || true)"
  _unpublished=""
  case "$_sel" in
    *'PUSH BLOCKED: a commit this push adds names a work organisation or repository in its message.'*'Judged: every commit, since this repository knows no remote branch to compare against'*) _unpublished=1 ;;
  esac
  if [ -n "$_unpublished" ]; then
  printf 'SUITE-PART-UNMEASURED the checks of which real suites the gate selects in this repository: the checkout at %s knows no remote branch, so the gate took every commit in its history for one a push adds, refused on a message among them and listed no suite (%s); they run in a checkout that knows its remote, as a clone or a worktree of one does (claude-config#3312)\n' \
    "$REAL" "$(grep -m 1 '^work-names: checked ' <<< "$_sel" | sed 's/ for the work organisation names.*//' | cut -c1-80)"
  else
  [ "$(grep -c '^SUITE ' <<< "$_sel")" -ge 5 ] \
    && check "the real repo's standalone scanners are all selected" ok \
    || check "the real repo's standalone scanners are all selected" "got=$_sel"
  for _want in test-pipefail-shortcircuit.sh test-repo-files.sh; do
    grep -q "^SUITE payload/hooks/$_want\$" <<< "$_sel" \
      && check "and $_want is among them" ok \
      || check "and $_want is among them" "got=$_sel"
  done
  grep -q '^SUITE tests/test-payload-secret-scan\.sh$' <<< "$_sel" \
    && check "and the whole tree secret scan is among them" ok \
    || check "and the whole tree secret scan is among them" "got=$_sel"
  grep -q '^SUITE payload/hooks/test-check-home-paths\.sh$' <<< "$_sel" \
    && check "#1734 and the home path check is among them" ok \
    || check "#1734 and the home path check is among them" "got=$_sel"
  grep -q '^SUITE payload/hooks/test-settings-file\.sh$' <<< "$_sel" \
    && check "#3859 and the settings file suite, which reads every suite for a copy of the settings lookup, is among them" ok \
    || check "#3859 and the settings file suite, which reads every suite for a copy of the settings lookup, is among them" "got=$_sel"
  for _want in "SUITE payload/hooks/test-hook-coverage.sh" "SUITE tools/test-time-push-gates.sh" \
      "SUITE payload/skills/orchestrate/test-builder-type.sh" "SUITE payload/hooks/test-rule-file-budget.sh" \
      "SUITE payload/hooks/test-word-position-scan.sh" "AT-OPENING tests/test-sleep-silence.sh"; do
    grep -q -x -F "$_want" <<< "$_sel" \
      && check "#5161 the gate lists $_want" ok \
      || check "#5161 the gate lists $_want" "got=$_sel"
  done
  grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-scan-absence-needles.sh' <<< "$_sel" \
    && check "#3183 the real repo's absence needle scan is run when a push changes a suite" ok \
    || check "#3183 the real repo's absence needle scan is run when a push changes a suite" "got=$_sel"
  grep -q 'test-slack-drafts-only-gate-runners[.]sh' <<< "$_sel" \
    && check "#3662 the real repo's Slack gate runners suite, which walks nothing of the checkout, is not selected" "got=$_sel" \
    || check "#3662 the real repo's Slack gate runners suite, which walks nothing of the checkout, is not selected" ok
  _real_n="$(sed -n 's/^FLOOR-EQUAL \([0-9][0-9]*\)$/\1/p' <<< "$_real_floor")"
  [ "$_real_floor" = "FLOOR-EQUAL $_real_n" ] && [ "${_real_n:-0}" -ge 21 ] \
    && check "#1744 the repository's floor names exactly the $_real_n suites the gate selects" ok \
    || check "#1744 the repository's floor names exactly the suites the gate selects, 21 or more" "the gate says of its floor: $(tr '\n' ';' <<< "${_real_floor:-nothing}")"
  _lockers=""
  while IFS= read -r _ln; do
    case "$_ln" in AT-OPENING\ *) continue ;; esac
    _sf="$(awk '{ print $2 }' <<< "$_ln")"
    [ -n "$_sf" ] || continue
    _code="$(grep -v '^[[:space:]]*#' "$REAL/$_sf" 2>/dev/null)"
    case "$_code" in *'mkdir "$SUITE_LOCK"'*) _lockers="$_lockers $_ln;" ;; esac
  done <<< "$_sel"
  [ -z "$_lockers" ] \
    && check "#2033 no scanner the gate selects belongs to a suite that takes the machine wide suite lock" ok \
    || check "#2033 no scanner the gate selects belongs to a suite that takes the machine wide suite lock" "these wait on any full run:$_lockers"
  grep -q '^SUITE tests/test-undated-measurements\.sh$' <<< "$_sel" \
    && check "#2033 and the scan for undated numbers in comments and documents is selected as a suite of its own" ok \
    || check "#2033 and the scan for undated numbers in comments and documents is selected as a suite of its own" "got=$_sel"
  _drivers="$(grep -l -E '^[^#]*([.] "[$]DIR/lib/scanners-suite-harness[.]sh"|H="[$]DIR/scanners-before-push[.]sh")' "$DIR"/test-*.sh 2>/dev/null | sed -e 's#.*/##' -e 's/[.]/[.]/g' | paste -s -d '|' -)"
  if [ "$(tr '|' '\n' <<< "$_drivers" | grep -c .)" -lt 9 ]; then
    check "and the suites that source lib/scanners-suite-harness.sh (7) or set H to this gate (2) are found" "found: ${_drivers:-none}"
  elif grep -q -E "^[A-Z-]+ ([^ ]*/)?($_drivers)( |$)" <<< "$_sel"; then
    check "and no suite that sources the harness or sets H to this gate is one of its own subjects" "it selected one: $_sel"
  else
    check "and no suite that sources the harness or sets H to this gate is one of its own subjects" ok
  fi
  grep -q '^SUITE tests/test-claude-sync.sh$' <<< "$_sel" \
    && check "and the four minute suite is never selected whole" "it would run whole: $_sel" \
    || check "and the four minute suite is never selected whole" ok
  grep -q '^SUITE payload/hooks/test-run-all-tests\.sh$' <<< "$_sel" \
    && check "#1997 and the runner's own suite is never selected whole" "it would run whole, about 500 seconds against the budget: $_sel" \
    || check "#1997 and the runner's own suite is never selected whole" ok
  grep -q '^SUITE payload/hooks/test-run-all-tests-real-tree\.sh$' <<< "$_sel" \
    && check "#1997 and the runner suite's checks over this repository's files are selected" ok \
    || check "#1997 and the runner suite's checks over this repository's files are selected" "got=$_sel"
  fi
  else
  printf 'SUITE-PART-UNMEASURED the checks of which real suites the gate selects in this repository: %s is not the payload of a claude-config checkout (lib/checkout-root.sh), so there is no selection to read here; they run where the repository is\n' "$DIR/.."
  fi

  _reg=""
  . "$DIR/lib/settings-file.sh" 2>/dev/null && _reg="$(hook_settings_file "$DIR/..")"
  if [ -n "$_reg" ] && command -v jq >/dev/null 2>&1; then
    _declared="$(jq -r '[.hooks.PreToolUse[].hooks[] | select(.command | endswith("/scanners-before-push.sh"))][0].timeout // empty' "$_reg")"
    _onfail="$(jq -r '[.hooks.PreToolUse[].hooks[] | select(.command | endswith("/scanners-before-push.sh"))][0].onFailure // empty' "$_reg")"
    _default="$(sed -n 's/^_sc_budget_default=\([0-9][0-9]*\)$/\1/p' "$H")"
    if [ -n "$_declared" ] && [ -n "$_default" ] && [ "$_default" -lt "$_declared" ]; then
      check "#1881 the default budget sits below the declared hook timeout" ok
    else
      check "#1881 the default budget sits below the declared hook timeout" "budget=${_default:-unread} timeout=${_declared:-unread}"
    fi
    _cap="$(sed -n 's/^_sc_stop_cap=\([0-9][0-9]*\)$/\1/p' "$H")"
    if [ -n "$_declared" ] && [ -n "$_cap" ] && [ -n "$_default" ] && [ "$_default" -lt "$_cap" ] \
       && [ $(( _cap + 15 )) -le "$_declared" ]; then
      check "#3357 the hard stop sits above the budget and at least 15 seconds below the declared timeout" ok
    else
      check "#3357 the hard stop sits above the budget and at least 15 seconds below the declared timeout" "budget=${_default:-unread} stop=${_cap:-unread} timeout=${_declared:-unread}"
    fi
    [ "$_default" = 600 ] && check "#4359 the default budget is the ten minutes a push waits for its scanners" ok \
      || check "#4359 the default budget is the ten minutes a push waits for its scanners" "budget=${_default:-unread}"
    if [ -n "$_declared" ] && [ -n "$_cap" ] && [ $(( _cap + 20 )) -le "$_declared" ]; then
      check "#4359 the hard stop is 20 seconds or more before the declared timeout" ok
    else
      check "#4359 the hard stop is 20 seconds or more before the declared timeout" "stop=${_cap:-unread} timeout=${_declared:-unread}"
    fi
    [ "$_onfail" = "block" ] && check "#1881 the registration blocks the push if the gate is killed anyway" ok \
      || check "#1881 the registration blocks the push if the gate is killed anyway" "onFailure=${_onfail:-absent}"
  else
    if [ -z "$_reg" ]; then
      printf 'SUITE-PART-UNMEASURED the checks of the gate budget against its declared hook timeout: no settings.hooks.json or settings.json in %s to read the timeout from\n' "$DIR/.."
    else
      printf 'SUITE-PART-UNMEASURED the checks of the gate budget against its declared hook timeout: jq is not installed, so %s could not be read\n' "$_reg"
    fi
  fi
}

if [ "${SCANNERS_SUITE_PART:-}" = checkout ]; then
  checkout_parts
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]; exit $?
fi

add_rendezvous_scanner(){
  cat > "$1/payload/hooks/test-$3.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
sleep $5
: > "$2/$3"
deadline=\$(( SECONDS + $6 ))
while [ ! -e "$2/$4" ]; do
  if [ "\$SECONDS" -ge "\$deadline" ]; then
    echo "FAIL: $3 waited its whole ceiling of $6 seconds and $4 never started, so they ran one after another"
    exit 1
  fi
  sleep 0.05
done
exit 0
EOF
  chmod +x "$1/payload/hooks/test-$3.sh"
}
rendezvous_repo(){
  local r rv; r="$(mkrepo "$1")"; rv="$TMPROOT/rendezvous-$1"; mkdir -p "$rv"
  add_rendezvous_scanner "$r" "$rv" alpha beta 0 120
  add_rendezvous_scanner "$r" "$rv" beta alpha "$2" 120
  commit_all "$r"; printf '%s' "$r"
}
R6="$(rendezvous_repo concurrent 0)"
o8="$(fire "$R6" "git push")"; c8=$?
[ "$c8" -eq 0 ] \
  && check "the scanners run at once rather than in sequence" ok \
  || check "the scanners run at once rather than in sequence" "exit=$c8 out=$o8"

R6L="$(rendezvous_repo latepeer 10)"
o8l="$(fire "$R6L" "git push")"; c8l=$?
[ "$c8l" -eq 0 ] \
  && check "a scanner waits for a peer that starts later than a fixed spin would last" ok \
  || check "a scanner waits for a peer that starts later than a fixed spin would last" "exit=$c8l out=$o8l"

R6C="$(mkrepo nopeer)"; mkdir -p "$TMPROOT/rendezvous-nopeer"
add_rendezvous_scanner "$R6C" "$TMPROOT/rendezvous-nopeer" alpha beta 0 0
commit_all "$R6C"
o8c="$(fire "$R6C" "git push")"; c8c=$?
[ "$c8c" -eq 2 ] && grep -q 'alpha waited its whole ceiling of 0 seconds and beta never started' <<< "$o8c" \
  && check "a peer that never starts fails at the ceiling, and names it" ok \
  || check "a peer that never starts fails at the ceiling, and names it" "exit=$c8c out=$o8c"

R12="$(mkrepo floorshort)"; add_scanner "$R12" alpha 0; commit_all "$R12"
mkdir -p "$R12/.claude"; printf '3\n' > "$R12/.claude/scanners-floor.txt"
git -C "$R12" add -A >/dev/null 2>&1; git -C "$R12" commit -q -m floor >/dev/null 2>&1
o13="$(fire "$R12" "git push")"; c13=$?
[ "$c13" -eq 2 ] \
  && check "a selection below the recorded floor blocks the push" ok \
  || check "a selection below the recorded floor blocks the push" "exit=$c13 out=$o13"
case "$o13" in
  *"1"*"3"*) check "and says what it found against what it expects" ok ;;
  *) check "and says what it found against what it expects" "out=$o13" ;;
esac
case "$o13" in
  *scanners-floor.txt*) check "and names the file to lower when a scanner is deliberately removed" ok ;;
  *) check "and names the file to lower when a scanner is deliberately removed" "out=$o13" ;;
esac

R13="$(mkrepo floorok)"; add_scanner "$R13" alpha 0; add_scanner "$R13" beta2 0; commit_all "$R13"
mkdir -p "$R13/.claude"; printf '2\n' > "$R13/.claude/scanners-floor.txt"
git -C "$R13" add -A >/dev/null 2>&1; git -C "$R13" commit -q -m floor >/dev/null 2>&1
o14="$(fire "$R13" "git push")"; c14=$?
[ "$c14" -eq 0 ] && check "a selection that meets its floor lets the push through" ok \
  || check "a selection that meets its floor lets the push through" "exit=$c14 out=$o14"
case "$o14" in *"floor"*) check "and the pass line says the floor was met" ok ;;
  *) check "and the pass line says the floor was met" "out=$o14" ;; esac

R14="$(mkrepo floornone)"; add_scanner "$R14" alpha 0; commit_all "$R14"
o15="$(fire "$R14" "git push")"; c15=$?
[ "$c15" -eq 0 ] && check "no recorded floor does not block the push" ok \
  || check "no recorded floor does not block the push" "exit=$c15 out=$o15"
case "$o15" in *"no floor"*|*"not recorded"*) check "but it says no floor is recorded, and how to record one" ok ;;
  *) check "but it says no floor is recorded, and how to record one" "out=$o15" ;; esac

R16="$(mkrepo floorcomment)"; add_scanner "$R16" alpha 0; add_scanner "$R16" beta2 0; commit_all "$R16"
mkdir -p "$R16/.claude"; printf '# how many whole tree scanners this repo expects\n2\n' > "$R16/.claude/scanners-floor.txt"
git -C "$R16" add -A >/dev/null 2>&1; git -C "$R16" commit -q -m floor >/dev/null 2>&1
o17="$(fire "$R16" "git push")"; c17=$?
[ "$c17" -eq 0 ] && case "$o17" in *"floor of 2"*) true ;; *) false ;; esac \
  && check "a floor file may explain itself in a comment line" ok \
  || check "a floor file may explain itself in a comment line" "exit=$c17 out=$o17"

R15="$(mkrepo floorjunk)"; add_scanner "$R15" alpha 0; commit_all "$R15"
mkdir -p "$R15/.claude"; printf 'lots\n' > "$R15/.claude/scanners-floor.txt"
git -C "$R15" add -A >/dev/null 2>&1; git -C "$R15" commit -q -m floor >/dev/null 2>&1
o16="$(fire "$R15" "git push")"; c16=$?
case "$o16" in *"not a number"*) check "a floor that is not a number is said, not read as zero" ok ;;
  *) check "a floor that is not a number is said, not read as zero" "exit=$c16 out=$o16" ;; esac

R17="$(mkrepo floornames)"; add_scanner "$R17" alpha 0; add_scanner "$R17" beta2 0; commit_all "$R17"
mkdir -p "$R17/.claude"
printf '# the whole tree scanners this repo expects\npayload/hooks/test-alpha.sh\npayload/hooks/test-beta2.sh\n' > "$R17/.claude/scanners-floor.txt"
git -C "$R17" add -A >/dev/null 2>&1; git -C "$R17" commit -q -m floor >/dev/null 2>&1
o18="$(fire "$R17" "git push")"; c18=$?
[ "$c18" -eq 0 ] && case "$o18" in *"floor of 2"*) true ;; *) false ;; esac \
  && check "#1744 a floor naming every suite it selects lets the push through, saying the floor was met" ok \
  || check "#1744 a floor naming every suite it selects lets the push through, saying the floor was met" "exit=$c18 out=$o18"
add_scanner "$R17" gamma3 0; commit_all "$R17"
o19="$(fire "$R17" "git push")"; c19=$?
[ "$c19" -eq 0 ] \
  && check "#1744 a scanner the floor does not name yet does not block the push" ok \
  || check "#1744 a scanner the floor does not name yet does not block the push" "exit=$c19 out=$o19"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R17/payload/hooks/test-beta2.sh"; commit_all "$R17"
o20="$(fire "$R17" "git push")"; c20=$?
[ "$c20" -eq 2 ] && grep -q 'payload/hooks/test-beta2.sh' <<< "$o20" && ! grep -q 'no longer selected.*test-alpha' <<< "$o20" \
  && check "#1744 a named suite that is no longer selected blocks the push, naming it" ok \
  || check "#1744 a named suite that is no longer selected blocks the push, naming it" "exit=$c20 out=$o20"
case "$o20" in
  *"scanners-floor.txt"*) check "#1744 and says to take it out of the floor if it was removed on purpose" ok ;;
  *) check "#1744 and says to take it out of the floor if it was removed on purpose" "out=$o20" ;;
esac

SKIPSTATE="$TMPROOT/skip-state"
fire_skip(){
  SCANNERS_STATE_DIR="$SKIPSTATE" fire "$1" "$2"
}
R17="$(mkrepo unchanged)"
RAN="$TMPROOT/unchanged-ran"
cat > "$R17/payload/hooks/test-iota.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo ran >> "$RAN"
exit 0
EOF
chmod +x "$R17/payload/hooks/test-iota.sh"
commit_all "$R17"
o18="$(fire_skip "$R17" "git push")"
o19="$(fire_skip "$R17" "git push")"
[ "$(grep -c . "$RAN" 2>/dev/null || echo 0)" = "1" ] \
  && check "a scanner is not run again when nothing it reads has changed" ok \
  || check "a scanner is not run again when nothing it reads has changed" "it ran $(grep -c . "$RAN" 2>/dev/null || echo 0) time(s)"
case "$o19" in
  *skip*|*"already passed"*) check "and the gate says so rather than reporting a scan it did not make" ok ;;
  *) check "and the gate says so rather than reporting a scan it did not make" "out=$o19" ;;
esac

case "$o19" in
  *"nothing was scanned"*|*"scanned nothing"*) check "a push where every scanner was skipped says nothing was scanned now" ok ;;
  *) check "a push where every scanner was skipped says nothing was scanned now" "out=$o19" ;;
esac

printf 'x\n' > "$R17/newfile.sh"; commit_all "$R17"
o20="$(fire_skip "$R17" "git push")"
[ "$(grep -c . "$RAN" 2>/dev/null || echo 0)" = "2" ] \
  && check "a commit makes it run again" ok \
  || check "a commit makes it run again" "it ran $(grep -c . "$RAN" 2>/dev/null || echo 0) time(s)"

printf 'y\n' > "$R17/draft.sh"
o21="$(fire_skip "$R17" "git push")"
[ "$(grep -c . "$RAN" 2>/dev/null || echo 0)" = "3" ] \
  && check "an uncommitted file makes it run again" ok \
  || check "an uncommitted file makes it run again" "it ran $(grep -c . "$RAN" 2>/dev/null || echo 0) time(s)"

R18="$(mkrepo failsagain)"
FRAN="$TMPROOT/fails-ran"
cat > "$R18/payload/hooks/test-kappa.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo ran >> "$FRAN"
echo "FAIL: kappa says no"
exit 1
EOF
chmod +x "$R18/payload/hooks/test-kappa.sh"
commit_all "$R18"
o22="$(fire_skip "$R18" "git push")"
o23="$(fire_skip "$R18" "git push")"
[ "$(grep -c . "$FRAN" 2>/dev/null || echo 0)" = "2" ] \
  && check "a scanner that failed is run again on the next push" ok \
  || check "a scanner that failed is run again on the next push" "it ran $(grep -c . "$FRAN" 2>/dev/null || echo 0) time(s)"
case "$o23" in *kappa*) check "and still blocks the push" ok ;;
  *) check "and still blocks the push" "out=$o23" ;; esac

R1734="$(mkrepo homepath1734)"
: > "$R1734/claude-sync"
cp "$DIR/check-home-paths.sh" "$DIR/test-check-home-paths.sh" "$R1734/payload/hooks/"
cp -RL "$DIR/lib" "$R1734/payload/hooks/lib"
find "$R1734/payload/hooks/lib" -name __pycache__ -type d -prune -exec rm -rf {} +
printf '#!/usr/bin/env bash\necho quoted\n' > "$R1734/payload/hooks/quoted-refusal.sh"
commit_all "$R1734"
o1734c="$(fire "$R1734" "git push")"; c1734c=$?
[ "$c1734c" -eq 0 ] && grep -q '1 whole tree scan(s) passed' <<< "$o1734c" \
  && check "#1734 control: the checkout without the line runs the home path check and pushes" ok \
  || check "#1734 control: the checkout without the line runs the home path check and pushes" "exit=$c1734c out=$o1734c"
printf 'hook error: [%s/.claude/hooks/handback-claims-gate.sh]: REFUSED (handback-claims-gate.sh): your report contradicts your own commands.\n' \
  "$HOME" >> "$R1734/payload/hooks/quoted-refusal.sh"
commit_all "$R1734"
o1734="$(fire "$R1734" "git push")"; c1734=$?
[ "$c1734" -eq 2 ] && grep -q 'test-check-home-paths' <<< "$o1734" \
  && check "#1734 a fixture naming this machine's own home blocks the push, named by the home path check" ok \
  || check "#1734 a fixture naming this machine's own home blocks the push, named by the home path check" "exit=$c1734 out=$o1734"

checkout_parts
PLAIN="$TMPROOT/plain-folder"; mkdir -p "$PLAIN/hooks"
if ! { cp "$H" "$DIR/test-scanners-before-push.sh" "$PLAIN/hooks/" && cp -RL "$DIR/lib" "$PLAIN/hooks/lib"; }; then
  check "#2232 a copy of this suite could be made in a plain folder" "the copy into $PLAIN failed"
elif _plain_top="$(git -C "$PLAIN" rev-parse --show-toplevel 2>/dev/null)"; then
  printf 'SUITE-PART-UNMEASURED #2232 the parts that read the checkout, run from a plain folder: this temporary folder sits inside the git repository at %s, so no plain folder could be made here\n' "$_plain_top"
else
  _plain_out="$(SCANNERS_SUITE_PART=checkout bash "$PLAIN/hooks/test-scanners-before-push.sh" 2>&1)"; _plain_rc=$?
  _plain_lines="$(grep -c '^SUITE-PART-UNMEASURED ' <<< "$_plain_out")"
  [ "$_plain_rc" -eq 0 ] && [ "$_plain_lines" -eq 2 ] && grep -q -x 'SUITE-RESULT passed=0 failed=0' <<< "$_plain_out" \
    && check "#2232 run from a plain folder, each part that reads the checkout says on its own line that it was not measured" ok \
    || check "#2232 run from a plain folder, each part that reads the checkout says on its own line that it was not measured" "exit=$_plain_rc lines=$_plain_lines out=$_plain_out"
  grep -q '^SUITE-PART-UNMEASURED .*selects in this repository' <<< "$_plain_out" \
    && grep -q '^SUITE-PART-UNMEASURED .*declared hook timeout' <<< "$_plain_out" \
    && check "#2232 and each line names its part" ok \
    || check "#2232 and each line names its part" "out=$_plain_out"
fi

U3312="$(mkrepo unpublished3312)"; : > "$U3312/claude-sync"
cp "$H" "$DIR/test-scanners-before-push.sh" "$U3312/payload/hooks/" && cp -RL "$DIR/lib" "$U3312/payload/hooks/lib" \
  || check "#3312 a copy of this suite could be made in a fixture checkout" "the copy into $U3312 failed"
find "$U3312/payload/hooks/lib" -name __pycache__ -type d -prune -exec rm -rf {} +
git -C "$U3312" add -A >/dev/null 2>&1
git -C "$U3312" commit -q -m "an old commit, published long ago, naming Globex-Corp/halcyon#12" >/dev/null 2>&1
u3312_parts(){ SCANNERS_SUITE_PART=checkout bash "$U3312/payload/hooks/test-scanners-before-push.sh" 2>&1; }
_u_out="$(u3312_parts)"; _u_rc=$?
[ "$_u_rc" -eq 0 ] && ! grep -q '^FAIL' <<< "$_u_out" \
  && grep -q '^SUITE-PART-UNMEASURED .*selects in this repository.*knows no remote branch' <<< "$_u_out" \
  && check "#3312 where the checkout knows no remote branch and the gate refuses on its history, the selection is said unmeasured, and nothing fails" ok \
  || check "#3312 where the checkout knows no remote branch and the gate refuses on its history, the selection is said unmeasured, and nothing fails" "exit=$_u_rc out=$(cut -c1-400 <<< "$_u_out" | sed -n '1,12p')"
grep -q -x 'SUITE-RESULT passed=0 failed=0' <<< "$_u_out" \
  && check "#3312 and no check of the selection is counted as passed there (L98)" ok \
  || check "#3312 and no check of the selection is counted as passed there (L98)" "out=$(grep '^SUITE-RESULT' <<< "$_u_out")"
git init -q --bare "$TMPROOT/unpublished3312-remote.git"
git -C "$U3312" branch -M main
git -C "$U3312" remote add origin "$TMPROOT/unpublished3312-remote.git"
git -C "$U3312" push -q origin main >/dev/null 2>&1; git -C "$U3312" fetch -q origin >/dev/null 2>&1
_u_out="$(u3312_parts)"; _u_rc=$?
! grep -q 'knows no remote branch' <<< "$_u_out" && ! grep -q 'PUSH BLOCKED' <<< "$_u_out" \
  && grep -q "^FAIL: the real repo's standalone scanners are all selected" <<< "$_u_out" \
  && check "#3312 control: once the checkout knows its remote branch the selection is read, not said unmeasured" ok \
  || check "#3312 control: once the checkout knows its remote branch the selection is read, not said unmeasured" "exit=$_u_rc out=$(cut -c1-400 <<< "$_u_out" | sed -n '1,12p')"
U3312_READER="$TMPROOT/wn-registry-3312.js"
printf 'console.log(JSON.stringify({state: "ok", file: "/nowhere/repos.local.json", repos: ["Initech-Labs/falconry"]}))\n' > "$U3312_READER"
git -C "$U3312" commit -q --allow-empty -m "a commit not pushed yet, naming Initech-Labs/falconry#4" >/dev/null 2>&1
_u_out="$(WORK_NAMES_REGISTRY_READER="$U3312_READER" u3312_parts)"; _u_rc=$?
! grep -q 'PUSH BLOCKED' <<< "$_u_out" && grep -q "^FAIL: the real repo's standalone scanners are all selected" <<< "$_u_out" \
  && check "#3312 what this Mac's registry holds does not decide which suites the pretend push selects" ok \
  || check "#3312 what this Mac's registry holds does not decide which suites the pretend push selects" "exit=$_u_rc out=$(cut -c1-400 <<< "$_u_out" | sed -n '1,12p')"
git -C "$U3312" commit -q --allow-empty -m "a commit not pushed yet, naming Globex-Corp/halcyon#13" >/dev/null 2>&1
_u_out="$(u3312_parts)"; _u_rc=$?
[ "$_u_rc" -ne 0 ] && ! grep -q 'knows no remote branch' <<< "$_u_out" \
  && grep -q "^FAIL: the real repo's standalone scanners are all selected (got=PUSH BLOCKED" <<< "$_u_out" \
  && check "#3312 a refusal on a commit the branch itself adds stays a failure where the remote branch is known" ok \
  || check "#3312 a refusal on a commit the branch itself adds stays a failure where the remote branch is known" "exit=$_u_rc out=$(cut -c1-400 <<< "$_u_out" | sed -n '1,12p')"

RK="$(mkrepo keyprobe)"; add_scanner "$RK" alpha 0; commit_all "$RK"
PROBE_STATE="$TMPROOT/probe-state"
SCANNERS_STATE_DIR="$PROBE_STATE" fire "$RK" "git push" >/dev/null
[ -f "$PROBE_STATE/$(fx_key "$RK")/$(git -C "$RK" rev-parse 'HEAD^{tree}').txt" ] && check "the leak guard names records the way the gate writes them" ok \
  || check "the leak guard names records the way the gate writes them" "gate wrote: $(cd "$PROBE_STATE" 2>/dev/null && find . -type f | tr '\n' ' ')"
FAKEHOME="$TMPROOT/fakehome"; mkdir -p "$FAKEHOME"
RK2="$(mkrepo keyprobe2)"; add_scanner "$RK2" alpha 0; commit_all "$RK2"
( unset SCANNERS_STATE_DIR; HOME="$FAKEHOME" fire "$RK2" "git push" >/dev/null )
[ -f "$FAKEHOME/$state_rel/$(fx_key "$RK2")/$(git -C "$RK2" rev-parse 'HEAD^{tree}').txt" ] && check "the leak guard watches the folder the gate writes to by default" ok \
  || check "the leak guard watches the folder the gate writes to by default" "gate wrote: $(cd "$FAKEHOME" && find . -type f | tr '\n' ' ')"

scanners_harness_result
