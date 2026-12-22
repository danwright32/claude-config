#!/usr/bin/env bash
# Tests for scanners-before-push.sh, which runs this repo's whole tree scanners before a push
# rather than leaving CI as the first place they speak (claude-config#518).
#
# The gap it closes was measured on 2026-09-20: two defects went to main in one evening and the
# build went red twice, an undated measured number in a new comment and six pipelines ending in a
# consumer that leaves early. Neither is visible to a gate that reads the DIFF, because both were
# caught by guards that read every tracked file in the repository. The pre push test gate asks a
# model whether each change carries a test and runs no suite at all.
#
# The checks below care about the two ways a gate like this is worse than useless. It must not
# report a clean run when it found nothing to run (L98), and it must not block a push over
# anything other than a scanner that actually ran and actually failed, because a gate that fails
# closed on a machine that cannot ask the question stops work for no reason (L42 cuts the other
# way here: this protects a build, not a person).
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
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

# --- THE PARTS OF THIS SUITE THAT READ THE CHECKOUT IT SITS IN, not a fixture (claude-config#2232).
#     A copy of this suite run from a folder that is no checkout, as a builder ran one for #2206,
#     cannot run them, and they said so only in a line the runner does not read, so their checks
#     fell out of the count with no failure (L288). Each part now says so in the runner's one agreed
#     line, SUITE-PART-UNMEASURED, which it counts and names. They are one function, ahead of every
#     fixture, so SCANNERS_SUITE_PART=checkout runs them alone, and the case after the call further
#     down runs them that way from a plain folder to see the lines.
checkout_parts(){
  local REAL _sel _unpublished _want _real_floor _real_n _lockers _ln _sf _code _reg _declared _onfail _default _cap
  # The selection against THIS repository, read rather than assumed. Fixtures can only confirm the
  # rule as written; what matters is which real suites it picks, and above all that it never picks
  # the four minute suite as a whole (measured 2026-09-21: the selection below runs in 27 seconds,
  # where running that suite whole would be 268).
  # Found by the one shared test, lib/checkout-root.sh (claude-config#1663): empty outside a checkout.
  REAL="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
  if [ -n "$REAL" ] && [ -f "$REAL/payload/hooks/run-all-tests.sh" ]; then
  # The gate reads the messages of the commits the pretend push adds before it lists anything, and
  # two things decide that reading which this suite does not own (claude-config#3312, the cases
  # after the plain folder one below). What this Mac's dev update registry holds is taken out of
  # it: the gate is handed the stub reader every fixture push gets (WN_READER, defined beside
  # wn_fire, before anything calls this function). Which commits count as added cannot be set from
  # here, since it is the checkout's own knowledge of its remote, so it is detected below.
  # Asked for what the floor comes to against that listing in the same call (SCANNERS_FLOOR=1), and
  # those lines are set apart, so every check below reads the listing alone.
  _sel="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$REAL" \
          | SCANNERS_LIST=1 SCANNERS_FLOOR=1 WORK_NAMES_REGISTRY_READER="$WN_READER" bash "$H" 2>&1)"
  _real_floor="$(grep '^FLOOR-' <<< "$_sel" || true)"
  _sel="$(grep -v '^FLOOR-' <<< "$_sel" || true)"
  _unpublished=""
  case "$_sel" in
    *'PUSH BLOCKED: a commit this push adds names a work organisation or repository in its message.'*'Judged: every commit, since this repository knows no remote branch to compare against'*) _unpublished=1 ;;
  esac
  if [ -n "$_unpublished" ]; then
  # A checkout that knows no remote branch has, as far as the gate can tell, published nothing, so
  # the gate judged every message in its history and refused on one before listing a suite. That
  # is a fact about where this suite was run, and no check below can say anything of the selection
  # from a refusal, so the part is said unmeasured on the runner's line (L411), with the gate's own
  # count, rather than failed once per check. The same refusal in a checkout that DOES know its
  # remote names a commit the branch itself adds, and is left to fail below.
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
  # The secret scan over every file a push publishes is a scanner by the same rule, and it is the
  # one check that stands between a credential anywhere in the tree and GitHub (claude-config#1128).
  # Nothing in this gate names it, so this is what says it is still picked.
  grep -q '^SUITE tests/test-payload-secret-scan\.sh$' <<< "$_sel" \
    && check "and the whole tree secret scan is among them" ok \
    || check "and the whole tree secret scan is among them" "got=$_sel"
  # The home path check reads every synced file, and on 2026-10-25 only CI ran it, so a fixture
  # naming one machine's home cost PR #1732 a whole CI round (claude-config#1734).
  grep -q '^SUITE payload/hooks/test-check-home-paths\.sh$' <<< "$_sel" \
    && check "#1734 and the home path check is among them" ok \
    || check "#1734 and the home path check is among them" "got=$_sel"
  # The settings file suite reads every suite the payload ships for a second copy of the settings
  # lookup, so a push carrying one is refused only while the gate selects it (claude-config#3859).
  grep -q '^SUITE payload/hooks/test-settings-file\.sh$' <<< "$_sel" \
    && check "#3859 and the settings file suite, which reads every suite for a copy of the settings lookup, is among them" ok \
    || check "#3859 and the settings file suite, which reads every suite for a copy of the settings lookup, is among them" "got=$_sel"
  # The recorded floor names exactly the suites selected here, so it can never again sit far below
  # the selection (claude-config#1744: on 2026-10-25 it recorded 6 while 21 were selected). A scanner added is
  # named in the same change; one removed on purpose is taken out.
  # The walkers a push changing a suite adds (claude-config#3183) are named in the floor too, on lines
  # of their own in the listing's form, `WHEN-A-SUITE-CHANGES <path>`; one that stops being recognised
  # is as silent as a scanner that does. The bare paths are compared with what every push runs, read
  # the way every gate before #3183 reads them, so a walker written there bare, which an older
  # installed gate takes for a scanner it does not select and blocks every push on, fails here.
  # The suites marked to run at the opening check only (claude-config#5161) are named the same way,
  # `AT-OPENING <path>`.
  # Each of these six lines must stay in the listing: a guard that loses its line is left to CI
  # alone (claude-config#5161). Each is placed by its time alone: under 10 seconds at the median
  # runs at every push, slower at the opening check (the 10 is a setting, not a measurement).
  for _want in "SUITE payload/hooks/test-hook-coverage.sh" "SUITE tools/test-time-push-gates.sh" \
      "SUITE payload/skills/orchestrate/test-builder-type.sh" "SUITE payload/hooks/test-rule-file-budget.sh" \
      "SUITE payload/hooks/test-word-position-scan.sh" "AT-OPENING tests/test-sleep-silence.sh"; do
    grep -q -x -F "$_want" <<< "$_sel" \
      && check "#5161 the gate lists $_want" ok \
      || check "#5161 the gate lists $_want" "got=$_sel"
  done
  # The suite whose miss raised #3183 is a walker the gate adds when a push changes a suite, read
  # from the real tree, so a change that moves it off what the gate recognises fails here by name.
  grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-scan-absence-needles.sh' <<< "$_sel" \
    && check "#3183 the real repo's absence needle scan is run when a push changes a suite" ok \
    || check "#3183 the real repo's absence needle scan is run when a push changes a suite" "got=$_sel"
  # The Slack gate's runners suite walks nothing of the checkout: it names the helper only in a
  # command it hands that gate, and the walk the old rule saw is that gate's own, in a lib program
  # the suite names in a heredoc (claude-config#3662, Dan's decision of 2026-11-25). If it ever does
  # walk the checkout, with the helper run in its own code, this check is the one to change.
  grep -q 'test-slack-drafts-only-gate-runners[.]sh' <<< "$_sel" \
    && check "#3662 the real repo's Slack gate runners suite, which walks nothing of the checkout, is not selected" "got=$_sel" \
    || check "#3662 the real repo's Slack gate runners suite, which walks nothing of the checkout, is not selected" ok
  # The comparison is the gate's own (SCANNERS_FLOOR=1, asked with the listing above), the one
  # lib/pr-opening-check.sh reads before a pull request opens (claude-config#5161), so this row and
  # that check read the same lines. Both fail on a difference and on a floor the gate could not
  # judge; the 21 is this row's alone.
  _real_n="$(sed -n 's/^FLOOR-EQUAL \([0-9][0-9]*\)$/\1/p' <<< "$_real_floor")"
  [ "$_real_floor" = "FLOOR-EQUAL $_real_n" ] && [ "${_real_n:-0}" -ge 21 ] \
    && check "#1744 the repository's floor names exactly the $_real_n suites the gate selects" ok \
    || check "#1744 the repository's floor names exactly the suites the gate selects, 21 or more" "the gate says of its floor: $(tr '\n' ';' <<< "${_real_floor:-nothing}")"
  # NO SCANNER WAITS ON ANOTHER SUITE RUN'S LOCK (claude-config#2033). Every refusal for time this
  # gate gave on 2026-11-01 after #1997, seven of them at load averages of 21 to 95, named one run
  # still going: the sync suite's section scanning comments for undated numbers, running for 1 or 2
  # seconds. That suite takes a machine wide lock, which every full run holds for minutes, and
  # builders run one just before they push, so the section refused on the lock and was started
  # again every few seconds until the budget ran out. The scan now lives in a suite of its own that
  # takes no lock, so it still runs before every push and nothing in the gate's path can be held up
  # by another run. A suite takes that lock when its code makes the lock's directory. Its code is
  # read into a variable and matched with case, never piped into grep -q, which leaves on its first
  # hit and under pipefail reports the match as a failure (L183).
  _lockers=""
  while IFS= read -r _ln; do
    # A suite run at the opening check only is never run by a push, so it waits on no push.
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
  grep -q "^SUITE .*$(basename "$H")$" <<< "$_sel" \
    && check "and the suite that drives this gate is not one of its own subjects" "it selected itself: $_sel" \
    || check "and the suite that drives this gate is not one of its own subjects" ok
  grep -q '^SUITE tests/test-claude-sync.sh$' <<< "$_sel" \
    && check "and the four minute suite is never selected whole" "it would run whole: $_sel" \
    || check "and the four minute suite is never selected whole" ok
  # The runner's own suite is the slowest whole suite there is: it starts the runner on dozens of
  # fixture trees, and on 2026-10-31 this gate recorded 510 seconds for it against a budget of 150,
  # so every push was refused once and waited for it (claude-config#1997). Only a few of its checks
  # read this repository's files, and those live in a scanner of their own, which IS selected, so
  # they still run before every push while the fixture runs do not.
  grep -q '^SUITE payload/hooks/test-run-all-tests\.sh$' <<< "$_sel" \
    && check "#1997 and the runner's own suite is never selected whole" "it would run whole, about 500 seconds against the budget: $_sel" \
    || check "#1997 and the runner's own suite is never selected whole" ok
  grep -q '^SUITE payload/hooks/test-run-all-tests-real-tree\.sh$' <<< "$_sel" \
    && check "#1997 and the runner suite's checks over this repository's files are selected" ok \
    || check "#1997 and the runner suite's checks over this repository's files are selected" "got=$_sel"
  fi
  else
  # The INSTALLED copy of these hooks sits in ~/.claude, where there is no repository and never
  # will be, so there is no selection to read and that is not a fault. Said on the runner's agreed
  # line rather than skipped in silence, because a suite that quietly checks less is how coverage
  # disappears (L98, #2232).
  printf 'SUITE-PART-UNMEASURED the checks of which real suites the gate selects in this repository: %s is not the payload of a claude-config checkout (lib/checkout-root.sh), so there is no selection to read here; they run where the repository is\n' "$DIR/.."
  fi

  # The default budget must sit below the timeout the registration declares, or Claude Code kills
  # the gate first and the push goes through unscanned, which is the defect. Both numbers are read
  # from their files, so moving either one without the other fails here. The registration also asks
  # Claude Code to BLOCK the call if the gate is killed anyway (onFailure, measured working on
  # 2.1.312 the same day), so a gate that overruns its own budget still cannot let a push through.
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
    # The hard stop over the whole run (claude-config#3357) must leave room inside the declared
    # timeout for the time before the gate's clock starts, which Claude Code's limit counts. The
    # floor of 15 is a setting, not a measurement: that time under load is not yet measured, and
    # the stop now prints it so it can be.
    _cap="$(sed -n 's/^_sc_stop_cap=\([0-9][0-9]*\)$/\1/p' "$H")"
    if [ -n "$_declared" ] && [ -n "$_cap" ] && [ -n "$_default" ] && [ "$_default" -lt "$_cap" ] \
       && [ $(( _cap + 15 )) -le "$_declared" ]; then
      check "#3357 the hard stop sits above the budget and at least 15 seconds below the declared timeout" ok
    else
      check "#3357 the hard stop sits above the budget and at least 15 seconds below the declared timeout" "budget=${_default:-unread} stop=${_cap:-unread} timeout=${_declared:-unread}"
    fi
    # The budget is the ten minutes a push waits for its scanners (claude-config#4359; settings,
    # not measured), and the
    # hard stop still leaves the 20 seconds before the declared timeout that the gate's own
    # comment gives the time before its clock starts.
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
    # No hooks block beside this copy of the hooks, or no jq to read it, so this is said on the
    # runner's agreed line rather than skipped in silence (L98, #2232).
    if [ -z "$_reg" ]; then
      printf 'SUITE-PART-UNMEASURED the checks of the gate budget against its declared hook timeout: no settings.hooks.json or settings.json in %s to read the timeout from\n' "$DIR/.."
    else
      printf 'SUITE-PART-UNMEASURED the checks of the gate budget against its declared hook timeout: jq is not installed, so %s could not be read\n' "$_reg"
    fi
  fi
}

# Every helper the parts that read the checkout need is defined above, and no fixture has run yet,
# so SCANNERS_SUITE_PART=checkout runs those parts alone from here (claude-config#2232, #2914).
if [ "${SCANNERS_SUITE_PART:-}" = checkout ]; then
  checkout_parts
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]; exit $?
fi

# --- the scanners run AT ONCE, not one after another. Five suites that share nothing are five
#     lots of wall clock a push waits through for no reason (L302). Measured on this Mac
#     2026-09-21: 27 seconds in sequence, of which 21 was those five, against 13 run at once.
#
#     Proved by RENDEZVOUS rather than by a stopwatch: each of the two fixture scanners raises its
#     own marker and then waits for the other's. Run at once they both see it and pass; run one
#     after another the first waits out its bound and fails, so the gate blocks. A timing
#     assertion here would be a claim about how busy the machine is (L290).
#
#     Each waits on the CONDITION, the other's marker, polled every twentieth of a second, under a
#     ceiling of 120 seconds by the clock (claude-config#1462). That is far above any start delay
#     seen: the old spin, which lasted from 3 seconds to a little over 5 (measured below), never
#     once ran out in over 4,000 runs at load averages up to 192 on 12 cores (#1454). A pair run in
#     sequence therefore costs the whole ceiling before it fails, which is the price of never
#     failing a pair that did run at once.
add_rendezvous_scanner(){   # $1 = repo  $2 = rendezvous folder  $3 = me  $4 = the other
                            # $5 = seconds before it starts  $6 = the ceiling on its wait, seconds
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
rendezvous_repo(){          # $1 = name  $2 = seconds beta starts late  -> prints the repo path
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

# --- and each waits for the OTHER TO START, not for a fixed stretch of its own (claude-config#1462).
#     The wait was once 400000 turns of a loop, which is a clock in disguise (L290), and how long it
#     lasted moved with the machine. Measured on this Mac 2026-10-21, load 5 to 10 on 12 cores: 3.0
#     seconds bare (five runs, 2.89 to 3.04), 3.75 when the file it looks for sits in a folder under
#     TMPDIR as here, 4.3 under the gate, and longer than 5 inside a run of this suite, where a peer
#     STAGED 5 seconds late still passed against it. No real run ever started a peer that late, but
#     one that did would have failed the check with both running at once. Here beta starts 10
#     seconds late, twice the longest spin seen, and the pair must still pass; against the old spin
#     it failed.
R6L="$(rendezvous_repo latepeer 10)"
o8l="$(fire "$R6L" "git push")"; c8l=$?
[ "$c8l" -eq 0 ] \
  && check "a scanner waits for a peer that starts later than a fixed spin would last" ok \
  || check "a scanner waits for a peer that starts later than a fixed spin would last" "exit=$c8l out=$o8l"

# --- the wait has a CEILING, and reaching it says which ceiling it was. A peer that never starts
#     is the serial case R6 exists to catch, so it must end in a FAIL naming the bound, never a
#     wait without end. The ceiling is handed in, so this costs no real wait (L524).
R6C="$(mkrepo nopeer)"; mkdir -p "$TMPROOT/rendezvous-nopeer"
add_rendezvous_scanner "$R6C" "$TMPROOT/rendezvous-nopeer" alpha beta 0 0
commit_all "$R6C"
o8c="$(fire "$R6C" "git push")"; c8c=$?
[ "$c8c" -eq 2 ] && grep -q 'alpha waited its whole ceiling of 0 seconds and beta never started' <<< "$o8c" \
  && check "a peer that never starts fails at the ceiling, and names it" ok \
  || check "a peer that never starts fails at the ceiling, and names it" "exit=$c8c out=$o8c"

# --- the FLOOR on how many scanners the selection holds (claude-config#530). The set is derived,
#     which is right, and it can shrink to nothing without a word: on 2026-09-21 a conversion moved
#     the scanners off the text the installed gate keyed on, it silently stopped selecting two of
#     them, and two defects both of them catch went to main. A smaller number reads exactly like a
#     healthy one (L98, L182).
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

# A selection that MEETS its floor runs as usual, and the pass line says the floor was met, so the
# number is visible rather than only checked.
R13="$(mkrepo floorok)"; add_scanner "$R13" alpha 0; add_scanner "$R13" beta2 0; commit_all "$R13"
mkdir -p "$R13/.claude"; printf '2\n' > "$R13/.claude/scanners-floor.txt"
git -C "$R13" add -A >/dev/null 2>&1; git -C "$R13" commit -q -m floor >/dev/null 2>&1
o14="$(fire "$R13" "git push")"; c14=$?
[ "$c14" -eq 0 ] && check "a selection that meets its floor lets the push through" ok \
  || check "a selection that meets its floor lets the push through" "exit=$c14 out=$o14"
case "$o14" in *"floor"*) check "and the pass line says the floor was met" ok ;;
  *) check "and the pass line says the floor was met" "out=$o14" ;; esac

# A repository with no floor recorded is not blocked, and is told what to record, because a gate
# that refuses a repo for lacking a file it never had stops work for no reason (L42).
R14="$(mkrepo floornone)"; add_scanner "$R14" alpha 0; commit_all "$R14"
o15="$(fire "$R14" "git push")"; c15=$?
[ "$c15" -eq 0 ] && check "no recorded floor does not block the push" ok \
  || check "no recorded floor does not block the push" "exit=$c15 out=$o15"
case "$o15" in *"no floor"*|*"not recorded"*) check "but it says no floor is recorded, and how to record one" ok ;;
  *) check "but it says no floor is recorded, and how to record one" "out=$o15" ;; esac

# The floor file carries a line saying what the number is for, because a bare number in a file
# nobody can read is one somebody lowers without knowing what it measured.
R16="$(mkrepo floorcomment)"; add_scanner "$R16" alpha 0; add_scanner "$R16" beta2 0; commit_all "$R16"
mkdir -p "$R16/.claude"; printf '# how many whole tree scanners this repo expects\n2\n' > "$R16/.claude/scanners-floor.txt"
git -C "$R16" add -A >/dev/null 2>&1; git -C "$R16" commit -q -m floor >/dev/null 2>&1
o17="$(fire "$R16" "git push")"; c17=$?
[ "$c17" -eq 0 ] && case "$o17" in *"floor of 2"*) true ;; *) false ;; esac \
  && check "a floor file may explain itself in a comment line" ok \
  || check "a floor file may explain itself in a comment line" "exit=$c17 out=$o17"

# A floor that is not a number is a refusal to judge rather than a silent zero, which would exempt
# the repository from the check it recorded (L257).
R15="$(mkrepo floorjunk)"; add_scanner "$R15" alpha 0; commit_all "$R15"
mkdir -p "$R15/.claude"; printf 'lots\n' > "$R15/.claude/scanners-floor.txt"
git -C "$R15" add -A >/dev/null 2>&1; git -C "$R15" commit -q -m floor >/dev/null 2>&1
o16="$(fire "$R15" "git push")"; c16=$?
case "$o16" in *"not a number"*) check "a floor that is not a number is said, not read as zero" ok ;;
  *) check "a floor that is not a number is said, not read as zero" "exit=$c16 out=$o16" ;; esac

# --- A floor that NAMES its suites (claude-config#1744). A count can say only that fewer were
#     selected, so on 2026-10-25 the floor recorded 6 while 21 were selected, 15 free to leave (L98,
#     L182). Recorded as the suites' paths, a suite that stops being selected is named.
R17="$(mkrepo floornames)"; add_scanner "$R17" alpha 0; add_scanner "$R17" beta2 0; commit_all "$R17"
mkdir -p "$R17/.claude"
printf '# the whole tree scanners this repo expects\npayload/hooks/test-alpha.sh\npayload/hooks/test-beta2.sh\n' > "$R17/.claude/scanners-floor.txt"
git -C "$R17" add -A >/dev/null 2>&1; git -C "$R17" commit -q -m floor >/dev/null 2>&1
o18="$(fire "$R17" "git push")"; c18=$?
[ "$c18" -eq 0 ] && case "$o18" in *"floor of 2"*) true ;; *) false ;; esac \
  && check "#1744 a floor naming every suite it selects lets the push through, saying the floor was met" ok \
  || check "#1744 a floor naming every suite it selects lets the push through, saying the floor was met" "exit=$c18 out=$o18"
# Adding a scanner never fails a push.
add_scanner "$R17" gamma3 0; commit_all "$R17"
o19="$(fire "$R17" "git push")"; c19=$?
[ "$c19" -eq 0 ] \
  && check "#1744 a scanner the floor does not name yet does not block the push" ok \
  || check "#1744 a scanner the floor does not name yet does not block the push" "exit=$c19 out=$o19"
# A named suite that stops reading the repository's files drops out of the selection: blocked, by name.
printf '#!/usr/bin/env bash\nexit 0\n' > "$R17/payload/hooks/test-beta2.sh"; commit_all "$R17"
o20="$(fire "$R17" "git push")"; c20=$?
[ "$c20" -eq 2 ] && grep -q 'payload/hooks/test-beta2.sh' <<< "$o20" && ! grep -q 'no longer selected.*test-alpha' <<< "$o20" \
  && check "#1744 a named suite that is no longer selected blocks the push, naming it" ok \
  || check "#1744 a named suite that is no longer selected blocks the push, naming it" "exit=$c20 out=$o20"
case "$o20" in
  *"scanners-floor.txt"*) check "#1744 and says to take it out of the floor if it was removed on purpose" ok ;;
  *) check "#1744 and says to take it out of the floor if it was removed on purpose" "out=$o20" ;;
esac

# --- a scanner whose INPUTS have not changed since it passed is not run again (claude-config#531).
#     Measured 2026-09-21: the scanners are 15.3 of the 20.1 seconds a push waits, and they re-read
#     the whole repository on every push even when nothing they read has changed, which is most
#     pushes. Proved by a scanner that APPENDS a line every time it actually runs, so a skip is a
#     line that did not appear rather than a message that says one did not (L1).
SKIPSTATE="$TMPROOT/skip-state"
fire_skip(){ # $1 = repo  $2 = command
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

# When EVERY scanner is skipped, nothing was scanned at this moment, and the line must say that
# rather than "0 scans passed", which reads as a clean run over nothing (L98).
case "$o19" in
  *"nothing was scanned"*|*"scanned nothing"*) check "a push where every scanner was skipped says nothing was scanned now" ok ;;
  *) check "a push where every scanner was skipped says nothing was scanned now" "out=$o19" ;;
esac

# A COMMIT changes what the scanners read, so they run again.
printf 'x\n' > "$R17/newfile.sh"; commit_all "$R17"
o20="$(fire_skip "$R17" "git push")"
[ "$(grep -c . "$RAN" 2>/dev/null || echo 0)" = "2" ] \
  && check "a commit makes it run again" ok \
  || check "a commit makes it run again" "it ran $(grep -c . "$RAN" 2>/dev/null || echo 0) time(s)"

# So does a file that is written and NOT committed, which is the file most likely to be wrong and
# the one the scanners were taught to read in #522.
printf 'y\n' > "$R17/draft.sh"
o21="$(fire_skip "$R17" "git push")"
[ "$(grep -c . "$RAN" 2>/dev/null || echo 0)" = "3" ] \
  && check "an uncommitted file makes it run again" ok \
  || check "an uncommitted file makes it run again" "it ran $(grep -c . "$RAN" 2>/dev/null || echo 0) time(s)"

# A scanner that FAILED is never skipped: only a pass is worth remembering, or a failure would be
# skipped past on the very next push (L98).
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

# --- the line PR #1732 took to CI holds the push here (claude-config#1734). A checkout carrying the
#     real home path check and its suite, plus a fixture quoting a refusal whose hook path names
#     THIS machine's own config directory: the shape that reads as fine on the Mac that wrote it
#     (L177). The path is assembled from the running home, so this file names no machine. The same
#     checkout without that line is the control, so a block can only be the line.
R1734="$(mkrepo homepath1734)"
: > "$R1734/claude-sync"
cp "$DIR/check-home-paths.sh" "$DIR/test-check-home-paths.sh" "$R1734/payload/hooks/"
cp -RL "$DIR/lib" "$R1734/payload/hooks/lib"
# A suite run earlier leaves lib/__pycache__ behind, ignored by the real repository but committed by
# this one, which the home path check skips: a file listed and never read fails it (PR #1741's CI, 2026-10-25).
find "$R1734/payload/hooks/lib" -name __pycache__ -type d -prune -exec rm -rf {} +
printf '#!/usr/bin/env bash\necho quoted\n' > "$R1734/payload/hooks/quoted-refusal.sh"
commit_all "$R1734"
o1734c="$(fire "$R1734" "git push")"; c1734c=$?
# Passing because the home path check RAN and passed, never because nothing was selected (L98).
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

# --- the parts of this suite that read the checkout (defined near the top), then the same parts run
#     from a copy in a plain folder, where none of them can run: each must say so on its own
#     SUITE-PART-UNMEASURED line, which the runner counts, and add no pass and no failure
#     (claude-config#2232). Their old spelling, an indented line in brackets, the runner read as
#     nothing, and the suite as a plain pass with those checks missing.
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

# --- the same parts in a checkout whose git state they cannot set (claude-config#3312). They ask the
#     gate which suites a pretend push selects, and the gate reads the messages of the commits that
#     push adds before it lists anything. On 2026-11-21 the merge helper ran this suite in a clone
#     that knew no remote branch, so the gate judged all 3347 messages of the history, with that Mac's
#     own dev update registry, refused on one from 2026-10-29, and nine checks of the selection failed
#     on a pull request that touched none of it. Two things there were state these parts do not set:
#       which commits count as added. With no remote branch known and the gate refusing on the
#         history, the selection was not measured, and that is said on the runner's line (L411),
#         never failed. Where the checkout knows its remote, the same refusal is about the commits
#         the branch itself adds, and stays a failure.
#       what this Mac's registry holds. The pretend push hands the gate the suite's own stub, as
#         every fixture push above does, so the registry cannot decide which suites are selected.
#     The checkout is a fixture shaped like one (claude-sync and payload/ at its top), holding a copy
#     of this suite and the gate. It has no scanners, so where the selection IS read its checks
#     fail, in the child's output only: that failure is how the cases below see it was read.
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
# Control: the same history once the checkout knows it is published. The push adds nothing, the
# gate lists, and the selection is read (and fails, the fixture holding no scanners).
git init -q --bare "$TMPROOT/unpublished3312-remote.git"
git -C "$U3312" branch -M main
git -C "$U3312" remote add origin "$TMPROOT/unpublished3312-remote.git"
git -C "$U3312" push -q origin main >/dev/null 2>&1; git -C "$U3312" fetch -q origin >/dev/null 2>&1
_u_out="$(u3312_parts)"; _u_rc=$?
! grep -q 'knows no remote branch' <<< "$_u_out" && ! grep -q 'PUSH BLOCKED' <<< "$_u_out" \
  && grep -q "^FAIL: the real repo's standalone scanners are all selected" <<< "$_u_out" \
  && check "#3312 control: once the checkout knows its remote branch the selection is read, not said unmeasured" ok \
  || check "#3312 control: once the checkout knows its remote branch the selection is read, not said unmeasured" "exit=$_u_rc out=$(cut -c1-400 <<< "$_u_out" | sed -n '1,12p')"
# A commit the branch adds names a repository only this Mac's registry holds, stood in for by a
# reader answering one invented name. The pretend push does not consult it.
U3312_READER="$TMPROOT/wn-registry-3312.js"
printf 'console.log(JSON.stringify({state: "ok", file: "/nowhere/repos.local.json", repos: ["Initech-Labs/falconry"]}))\n' > "$U3312_READER"
git -C "$U3312" commit -q --allow-empty -m "a commit not pushed yet, naming Initech-Labs/falconry#4" >/dev/null 2>&1
_u_out="$(WORK_NAMES_REGISTRY_READER="$U3312_READER" u3312_parts)"; _u_rc=$?
! grep -q 'PUSH BLOCKED' <<< "$_u_out" && grep -q "^FAIL: the real repo's standalone scanners are all selected" <<< "$_u_out" \
  && check "#3312 what this Mac's registry holds does not decide which suites the pretend push selects" ok \
  || check "#3312 what this Mac's registry holds does not decide which suites the pretend push selects" "exit=$_u_rc out=$(cut -c1-400 <<< "$_u_out" | sed -n '1,12p')"
# And a commit the branch adds that names a listed repository is refused as before: the checkout
# knows what is published, so the refusal is about the change, and it stays a failure.
git -C "$U3312" commit -q --allow-empty -m "a commit not pushed yet, naming Globex-Corp/halcyon#13" >/dev/null 2>&1
_u_out="$(u3312_parts)"; _u_rc=$?
[ "$_u_rc" -ne 0 ] && ! grep -q 'knows no remote branch' <<< "$_u_out" \
  && grep -q "^FAIL: the real repo's standalone scanners are all selected (got=PUSH BLOCKED" <<< "$_u_out" \
  && check "#3312 a refusal on a commit the branch itself adds stays a failure where the remote branch is known" ok \
  || check "#3312 a refusal on a commit the branch itself adds stays a failure where the remote branch is known" "exit=$_u_rc out=$(cut -c1-400 <<< "$_u_out" | sed -n '1,12p')"

# --- no fixture reached the REAL pass cache (claude-config#789). The gate keys its record of passed
#     scans by the repository's origin, or its path when it has none, as the fixtures do, so a
#     fixture's record in the real folder would be a test result a later real push trusts (L2).
#     Judged by each fixture's OWN key, never by whether the folder changed, because other
#     sessions' real pushes write there during this run (L375).
#
#     The guard derives each fixture's record name itself, so it is first CALIBRATED against the
#     gate: one passing run into a private folder must leave a record under exactly that name, or
#     the guard below would look for names the gate never writes and pass whatever leaked (L1).
#     Since #1910 a repository's record is a folder, one file per tree.
RK="$(mkrepo keyprobe)"; add_scanner "$RK" alpha 0; commit_all "$RK"
PROBE_STATE="$TMPROOT/probe-state"
SCANNERS_STATE_DIR="$PROBE_STATE" fire "$RK" "git push" >/dev/null
[ -f "$PROBE_STATE/$(fx_key "$RK")/$(git -C "$RK" rev-parse 'HEAD^{tree}').txt" ] && check "the leak guard names records the way the gate writes them" ok \
  || check "the leak guard names records the way the gate writes them" "gate wrote: $(cd "$PROBE_STATE" 2>/dev/null && find . -type f | tr '\n' ' ')"
# ...and the FOLDER: run with no SCANNERS_STATE_DIR under a fake home, and the record must land
# where the guard below looks, relative to that home, or a change to the gate's default would
# leave the guard watching a folder nothing writes.
FAKEHOME="$TMPROOT/fakehome"; mkdir -p "$FAKEHOME"
RK2="$(mkrepo keyprobe2)"; add_scanner "$RK2" alpha 0; commit_all "$RK2"
( unset SCANNERS_STATE_DIR; HOME="$FAKEHOME" fire "$RK2" "git push" >/dev/null )
[ -f "$FAKEHOME/$state_rel/$(fx_key "$RK2")/$(git -C "$RK2" rev-parse 'HEAD^{tree}').txt" ] && check "the leak guard watches the folder the gate writes to by default" ok \
  || check "the leak guard watches the folder the gate writes to by default" "gate wrote: $(cd "$FAKEHOME" && find . -type f | tr '\n' ' ')"

scanners_harness_result
