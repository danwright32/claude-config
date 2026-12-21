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

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-config-scanner-gate.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-scanners-before-push: refusing to run: throwaway directory came back as '${TMPROOT}'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# Every run of the gate in this suite keeps its record of passed scans in the throwaway, never in
# the real ~/.claude/state/scanners-passed, where a test's pass would be trusted by a later real
# push (claude-config#789, L2). Exported once, here, so no case can forget it; the guard at the end
# checks no fixture's record reached the real folder anyway.
export SCANNERS_STATE_DIR="$TMPROOT/scanners-state"

# The messages of the commits a push adds are checked against the work repository list, read live
# through gh (claude-config#2111), so every push in a fixture with a commit to judge reads it. CI
# cannot read the real list, and no case may depend on what it holds, so gh is a fake for the whole
# suite, exported once here: it answers only the list, from $WN_FAKE_LIST, whose names are invented
# and are not the acme/widget the fixtures' messages name. A case points WN_FAKE_LIST elsewhere to
# make the list unreadable.
mkdir -p "$TMPROOT/ghbin"
cat > "$TMPROOT/ghbin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *contents/repos.json*)
    [ -f "${WN_FAKE_LIST:-}" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
    cat "$WN_FAKE_LIST"; exit 0 ;;
esac
echo "fake gh in test-scanners-before-push.sh: unexpected call: $*" >&2
exit 1
SH
chmod +x "$TMPROOT/ghbin/gh"
printf '{"repos":[{"owner":"Globex-Corp","name":"halcyon"}]}\n' > "$TMPROOT/wn-list.json"
export WN_FAKE_LIST="$TMPROOT/wn-list.json"
export PATH="$TMPROOT/ghbin:$PATH"
# The work MacBook's project list the message check also reads (claude-config#2184), one invented
# project on it, since the hooks this suite copies elsewhere have no CLAUDE.md two folders above.
printf '## Projects\n\nOn Dans-MacBook-Pro:\n- `~/Apps/Quillfeather`\n' > "$TMPROOT/wn-projects.md"
# The scanner reads a list named here only under the test marker (claude-config#2231), which the
# runner exports; it is set here too, so this suite run on its own reads the same list.
export HOOK_TESTS_RUNNING=1 WORK_NAMES_PROJECT_LIST="$TMPROOT/wn-projects.md"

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

# A repository shaped like this one: the marker the hook keys on, plus whatever scanners the test
# wants. Everything happens in a throwaway git repo, never against the real one (L2).
mkrepo(){            # $1 = name  -> prints the repo path
  local r="$TMPROOT/$1"
  mkdir -p "$r/payload/hooks" "$r/tests"
  git -C "$r" init -q
  git -C "$r" config user.email t@t; git -C "$r" config user.name t
  printf '#!/usr/bin/env bash\necho runner\n' > "$r/payload/hooks/run-all-tests.sh"
  chmod +x "$r/payload/hooks/run-all-tests.sh"
  printf '%s' "$r"
}

# A scanner suite: one that reads the repository's own tracked files, which is the property that
# makes it invisible to a gate reading the diff.
add_scanner(){       # $1 = repo  $2 = name  $3 = exit code
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo "scanner $2 ran"
exit $3
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}

# A suite that reads only what it was given, so it is NOT a scanner and must not be run here.
add_plain(){         # $1 = repo  $2 = name
  printf '#!/usr/bin/env bash\necho "plain %s ran"\nexit 0\n' "$2" > "$1/payload/hooks/test-$2.sh"
  chmod +x "$1/payload/hooks/test-$2.sh"
}

commit_all(){ git -C "$1" add -A >/dev/null 2>&1; git -C "$1" commit -q -m "fixture" >/dev/null 2>&1; }

# The hook reads a Claude Code PreToolUse payload on stdin.
#
# The exit code comes back as this function's OWN status, never through a variable: every call
# below is inside a command substitution, which is a subshell, so a variable set in here never
# reaches the caller and every exit code read that way was the previous one (measured: three
# checks passed against a stale 0).
#
# EVERY CALL HAS A DEADLINE OF ITS OWN (claude-config#1889). The gate starts and stops processes
# of its own, and on 2026-10-29 one of them outlived its kill on Linux CI, so a gate call waited out
# the gate's whole 150 second budget instead of about one second. Nothing failed: each call was
# merely slow, the suite ran into its 1200 second wall clock, and the flake recheck then ate the
# rest of the 40 minute CI job, so the only thing anybody saw was a cancelled job naming no test
# (L240, L313). So the gate runs in a process group of its own (lib/bounded-run.sh) and is killed,
# with everything it started, at FIRE_DEADLINE seconds. That call then exits 124, which every
# check on its exit code names, and it is written to FIRE_DEADLINE_LOG, which a check at the end
# names by fixture and command, so a hang fails by name rather than eating the job.
#
# 60 seconds, a setting rather than a measurement: well clear of a call that takes about a second
# on a quiet machine, and well inside the gate's own budget of 150, so a call that waits out that
# budget is caught here first.
. "$DIR/lib/bounded-run.sh" || {
  echo "FAIL: $(basename "$0"): lib/bounded-run.sh is missing, so the gate calls cannot be bounded. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
FIRE_DEADLINE="${SCANNERS_TEST_FIRE_DEADLINE:-60}"
# shellcheck source=lib/whole-number.sh
. "$DIR/lib/whole-number.sh"
if _wn_got="$(whole_above_zero "$FIRE_DEADLINE")"; then FIRE_DEADLINE="$_wn_got"; else
  echo "test-scanners-before-push: SCANNERS_TEST_FIRE_DEADLINE='$FIRE_DEADLINE' is not a whole number of seconds above zero. Refusing to run the gate calls unbounded." >&2
  exit 2
fi
FIRE_DEADLINE_LOG="$TMPROOT/fire-deadlines"
fire(){              # $1 = repo  $2 = the command  -> prints the hook's output, exits with its code
  local payload
  payload="$(printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$2" "$1")"
  bounded_run "$FIRE_DEADLINE" bash "$H" <<< "$payload"
  printf '%s' "$BOUNDED_OUT"
  if [ "$BOUNDED_RC" -eq 124 ]; then
    printf '%s: %s\n' "$(basename "$1")" "$2" >> "$FIRE_DEADLINE_LOG"
    printf '\nFIRE-DEADLINE: the gate did not return within %s seconds, so it and everything it started were killed\n' "$FIRE_DEADLINE"
  fi
  return "$BOUNDED_RC"
}

# The work names the commit message check reads (claude-config#1995), and the gate call that hands
# them over. Defined here, beside fire, because the parts that read the checkout use them too (their
# pretend push is handed WN_READER, claude-config#3312): the organisation is an invented one, handed
# to the scanner by hash, and the registry reader is a stub, so what this Mac's own registry holds
# cannot decide a case.
WN_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"
WN_READER="$TMPROOT/wn-registry-missing.js"
printf 'console.log(JSON.stringify({state: "missing", file: "/nowhere/repos.local.json"}))\n' > "$WN_READER"
wn_fire(){           # $1 = repo  $2 = command  [$3 = registry reader] -> output, the gate's exit code
  ( export HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$WN_HASH" WORK_NAMES_REGISTRY_READER="${3:-$WN_READER}"; fire "$1" "$2" )
}
# A repository published as main on a bare remote of its own, and a branch cut fresh from it, for a
# push the gate reads as the change it carries (lib/push-changes.sh).
pub_repo(){   # $1 = name -> prints the repo path, with a passing scanner and a README
  local r; r="$(mkrepo "$1")"; git init -q --bare "$TMPROOT/$1-remote.git"
  add_scanner "$r" alpha 0; printf 'readme\n' > "$r/README.md"; printf '%s' "$r"
}
pub_publish(){   # $1 = repo: commits everything and publishes it as main on its own bare remote
  commit_all "$1"; git -C "$1" branch -M main
  git -C "$1" remote add origin "$TMPROOT/$(basename "$1")-remote.git"
  git -C "$1" push -q origin main >/dev/null 2>&1; git -C "$1" fetch -q origin >/dev/null 2>&1
}
pub_branch(){ git -C "$1" checkout -q main; git -C "$1" checkout -q -B "$2"; }   # $1 = repo  $2 = a branch cut fresh from main

# Every helper the parts that read the checkout need is defined above, and no fixture has run yet,
# so SCANNERS_SUITE_PART=checkout runs those parts alone from here (claude-config#2232, #2914).
if [ "${SCANNERS_SUITE_PART:-}" = checkout ]; then
  checkout_parts
  echo "passed: $pass, failed: $fail"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]; exit $?
fi

# --- a repository with a passing scanner: the push goes through, and the gate says what it ran,
#     because a gate nobody can see the coverage of is one nobody can trust (L400, L557).
R1="$(mkrepo pass)"; add_scanner "$R1" alpha 0; add_plain "$R1" beta; commit_all "$R1"
o1="$(fire "$R1" "git push")"; c1=$?
[ "$c1" -eq 0 ] && check "a passing scanner lets the push through" ok \
                || check "a passing scanner lets the push through" "exit=$c1 out=$o1"

# --- a failing scanner blocks it, and says which one.
R2="$(mkrepo block)"; add_scanner "$R2" alpha 0; add_scanner "$R2" gamma 1; commit_all "$R2"
o2="$(fire "$R2" "git push")"; c2=$?
[ "$c2" -eq 2 ] && check "a failing scanner blocks the push" ok \
                || check "a failing scanner blocks the push" "exit=$c2 out=$o2"
grep -q 'gamma' <<< "$o2" \
  && check "and names the scanner that failed" ok || check "and names the scanner that failed" "out=$o2"
grep -q 'alpha' <<< "$o2" \
  && check "and does not accuse the one that passed" "it named alpha too: $o2" \
  || check "and does not accuse the one that passed" ok

# --- the same push typed from a subfolder is this repository's push too (claude-config#4050): the
#     marker is looked for at the top of the repository, not in the folder the command runs in.
o2s="$(fire "$R2/payload/hooks" "git push")"; c2s=$?
[ "$c2s" -eq 2 ] && check "#4050 a failing scanner blocks a push typed from a subfolder" ok \
                 || check "#4050 a failing scanner blocks a push typed from a subfolder" "exit=$c2s out=$o2s"
grep -q 'gamma' <<< "$o2s" \
  && check "#4050 and names the scanner that failed" ok || check "#4050 and names the scanner that failed" "out=$o2s"
# A commit and push typed there, adding a suite by a path written from that folder, is refused as it
# is at the top: the message of a commit the command has not made yet cannot be read. That refusal
# comes before the gate lists the push's files, so a path a git add names is never resolved by this
# gate; test-push-hooks-read-from-top.sh holds the gate to the folder it would be resolved in.
printf '#!/usr/bin/env bash\necho new\n' > "$R2/payload/hooks/test-x.sh"
o2c="$(fire "$R2/payload/hooks" "git add test-x.sh && git commit -q -m suite && git push")"; c2c=$?
[ "$c2c" -eq 2 ] && grep -q -F "commits before it pushes" <<< "$o2c" \
  && check "#4050 a commit and push typed from a subfolder, adding a suite by a path written from it, is refused before the push" ok \
  || check "#4050 a commit and push typed from a subfolder, adding a suite by a path written from it, is refused before the push" "exit=$c2c out=$o2c"
rm -f "$R2/payload/hooks/test-x.sh"
# A work tree whose top git cannot name: whether it is the repository whose scanners run cannot be
# told, so the push is let through and that is said. It read as some other repository, in silence.
. "$DIR/lib/test_push_hook_git.sh" || check "#4050 lib/test_push_hook_git.sh loads" "it is missing"
topless_git "$TMPROOT/topless-git" || check "#4050 the stand in for git is written" "it could not be"
o2t="$(PATH="$TMPROOT/topless-git:$PATH" fire "$R2" "git push")"; c2t=$?
[ "$c2t" -eq 0 ] && grep -q -F "git could not name the top of the repository" <<< "$o2t" \
  && check "#4050 a push in a work tree whose top git cannot name is let through, saying nothing was scanned" ok \
  || check "#4050 a push in a work tree whose top git cannot name is let through, saying nothing was scanned" "exit=$c2t out=$o2t"

# --- a suite that reads only its own fixtures is not a scanner and must not be run, or this gate
#     becomes the whole suite and costs what the whole suite costs.
grep -q 'plain beta ran' <<< "$o1" \
  && check "a suite that scans nothing is left alone" "it ran beta: $o1" \
  || check "a suite that scans nothing is left alone" ok

# --- a repository with the marker and NO scanners has measured nothing. It must say so rather
#     than pass silently, because reading nothing and reading everything green look identical
#     otherwise (L98).
R3="$(mkrepo empty)"; add_plain "$R3" beta; commit_all "$R3"
o3="$(fire "$R3" "git push")"; c3=$?
[ "$c3" -eq 0 ] && check "no scanners does not block the push" ok \
                || check "no scanners does not block the push" "exit=$c3 out=$o3"
grep -qiE 'no scanner|found none|nothing to scan' <<< "$o3" \
  && check "but it says it found none rather than reporting a clean run" ok \
  || check "but it says it found none rather than reporting a clean run" "out=$o3"
# ...and says it where the person sees it: Claude Code discards a PreToolUse hook's stderr on exit 0,
# so the notice is the systemMessage on stdout (claude-config#1906). stdout alone is read here.
. "$DIR/lib/hook-notice.sh"
fire_stdout(){       # $1 = repo  $2 = the command  [$3 = env assignment]  -> sets FS_OUT and FS_RC
  local payload
  payload="$(printf '{"tool_name":"Bash","tool_input":{"command":"%s"},"cwd":"%s"}' "$2" "$1")"
  bounded_run "$FIRE_DEADLINE" env -- ${3:+"$3"} bash -c 'bash "$0" 2>/dev/null' "$H" <<< "$payload"
  FS_OUT="$BOUNDED_OUT"; FS_RC="$BOUNDED_RC"
}
fire_stdout "$R3" "git push"
why="$(hook_notice_verdict "$FS_OUT" 'found no scanner')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 and says so as a systemMessage" ok \
  || check "#1906 and says so as a systemMessage" "exit=$FS_RC $why"
# A passing push says what it covered (L400), which only reaches the person as a systemMessage. $R1
# already passed above and the gate remembers it, so this push is the one that says every scan had
# already passed on this tree: the coverage line of a remembered pass.
fire_stdout "$R1" "git push"
why="$(hook_notice_verdict "$FS_OUT" 'nothing was scanned for this push. All [0-9]+ whole tree scan\(s\) had already passed')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 a push whose scans already passed says so, as a systemMessage" ok \
  || check "#1906 a push whose scans already passed says so, as a systemMessage" "exit=$FS_RC $why"
# A push started underneath the gate is not gated again, and says so the same way.
fire_stdout "$R3" "git push" SCANNERS_GATE_RUNNING=1
why="$(hook_notice_verdict "$FS_OUT" 'not gated again')"
[ "$FS_RC" -eq 0 ] && [ -z "$why" ] && check "#1906 a nested push says it was not gated, as a systemMessage" ok \
  || check "#1906 a nested push says it was not gated, as a systemMessage" "exit=$FS_RC $why"

# --- a repository that is not this one is left entirely alone, with nothing to say about it.
R4="$TMPROOT/notours"; mkdir -p "$R4"; git -C "$R4" init -q
git -C "$R4" config user.email t@t; git -C "$R4" config user.name t
printf 'x\n' > "$R4/file"; commit_all "$R4"
o4="$(fire "$R4" "git push")"; c4=$?
[ "$c4" -eq 0 ] && [ -z "$o4" ] \
  && check "a repository without the marker is not touched" ok \
  || check "a repository without the marker is not touched" "exit=$c4 out=$o4"

# --- anything that is not a push is none of this hook's business.
o5="$(fire "$R2" "git status")"; c5=$?
[ "$c5" -eq 0 ] && [ -z "$o5" ] \
  && check "a command that is not a push is ignored" ok \
  || check "a command that is not a push is ignored" "exit=$c5 out=$o5"

# --- a scanner that never RAN because another suite run held its lock is not a failing scanner
#     (claude-config#642). Twice on 2026-10-04 the gate blocked with "a scanner that reads the
#     WHOLE repository fails" and an empty detail, when tests/test-claude-sync.sh had refused to
#     start; alone a minute later it passed 71/0. The gate now waits for the lock, holding its
#     place, to a named deadline (L1012), and if the lock is still held it says THAT (L11).
#     The fixture prints the suite's own refusal line and exits 5, as the suite does. The sleep is
#     injected, so no test waits for real (L524).
add_locked_scanner(){   # $1 = repo  $2 = name  $3 = refusals before it runs  $4 = exit code once it runs
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
n="\$(cat "$TMPROOT/$2.tries" 2>/dev/null || echo 0)"; n=\$((n + 1)); echo "\$n" > "$TMPROOT/$2.tries"
if [ "\$n" -le $3 ]; then
  echo "test suite: another run is already going: a suite run, process 4242 on here, started 30s ago. Refusing rather than queueing behind it." >&2
  exit 5
fi
echo "scanner $2 ran"
[ $4 -eq 0 ] || echo "FAIL: scanner $2 found something"
exit $4
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
LOCKSTATE="$TMPROOT/lockstate"
# The injected sleep is honoured only under the test marker (claude-config#2399), so the cases that
# use it set the marker themselves rather than leaning on the export at the top.
lockfire(){ HOOK_TESTS_RUNNING=1 SCANNERS_STATE_DIR="$LOCKSTATE" SCANNERS_SLEEP=true SCANNERS_LOCK_WAIT_SECONDS=6 SCANNERS_LOCK_POLL_SECONDS=2 fire "$@"; }

R30="$(mkrepo lockheld)"; add_scanner "$R30" alpha 0; add_locked_scanner "$R30" sigma 99 0; commit_all "$R30"
o30="$(lockfire "$R30" "git push")"; c30=$?
[ "$c30" -eq 2 ] && check "a scanner whose lock is held to the deadline still blocks the push" ok \
  || check "a scanner whose lock is held to the deadline still blocks the push" "exit=$c30 out=$o30"
grep -q 'another test run' <<< "$o30" \
  && check "and says another test run held the lock" ok || check "and says another test run held the lock" "out=$o30"
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o30" \
  && check "and never reports it as a failing scanner" "out=$o30" || check "and never reports it as a failing scanner" ok
grep -q 'sigma' <<< "$o30" \
  && check "and names the scanner that could not run" ok || check "and names the scanner that could not run" "out=$o30"
grep -q '6s' <<< "$o30" \
  && check "and names how long it waited" ok || check "and names how long it waited" "out=$o30"
[ "$(cat "$TMPROOT/sigma.tries" 2>/dev/null)" = "4" ] \
  && check "and it tried once, then once per poll until the deadline" ok \
  || check "and it tried once, then once per poll until the deadline" "tries=$(cat "$TMPROOT/sigma.tries" 2>/dev/null)"

R31="$(mkrepo lockfreed)"; add_scanner "$R31" alpha 0; add_locked_scanner "$R31" tau 1 0; commit_all "$R31"
o31="$(lockfire "$R31" "git push")"; c31=$?
[ "$c31" -eq 0 ] && check "a scanner whose lock frees inside the deadline runs and the push goes through" ok \
  || check "a scanner whose lock frees inside the deadline runs and the push goes through" "exit=$c31 out=$o31"

R32="$(mkrepo lockthenfail)"; add_locked_scanner "$R32" upsilon 1 1; commit_all "$R32"
o32="$(lockfire "$R32" "git push")"; c32=$?
[ "$c32" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o32" && grep -q 'upsilon found something' <<< "$o32" \
  && check "a scanner that waits for the lock and then FAILS is reported as failing, with its detail" ok \
  || check "a scanner that waits for the lock and then FAILS is reported as failing, with its detail" "exit=$c32 out=$o32"

# A run that only REFUSED on the lock scanned nothing, so its seconds are not the scanner's time
# (claude-config#2033). They were written over the scanner's last duration all the same, so on
# 2026-11-01 a refusal for time quoted "its last run took 2s" for a scan that takes 12 to 18. sigma
# above refused on every try, so nothing may be recorded for it, while alpha, which scanned, is.
_slot_of(){ printf 'payload/hooks/test-%s.sh\n\n' "$1" | shasum -a 256 | awk '{ print substr($1, 1, 20) }'; }
_sigma_last="$(ls "$LOCKSTATE"/runs/*/"$(_slot_of sigma)-last" 2>/dev/null)"
_alpha_last="$(ls "$LOCKSTATE"/runs/*/"$(_slot_of alpha)-last" 2>/dev/null)"
[ -z "$_sigma_last" ] \
  && check "#2033 a run that only refused on the lock records no duration for its scanner" ok \
  || check "#2033 a run that only refused on the lock records no duration for its scanner" "recorded $(cat "$_sigma_last" 2>/dev/null)s in $_sigma_last"
[ -n "$_alpha_last" ] \
  && check "#2033 and a run that scanned still records one" ok \
  || check "#2033 and a run that scanned still records one" "nothing under $LOCKSTATE/runs"

# The budget running out while a scanner waits its turn on the lock (claude-config#2033) is checked
# further down, after the held scanners, whose hold and budget file its stand in shares (#3541).

# The lock wait's sleep names a command the gate runs, so it is honoured only under the test marker
# (claude-config#2399, the class #2317 closed for the gate settings): outside a test run the sleep
# on the PATH runs, whatever SCANNERS_SLEEP says. A sleep put first on the PATH records its seconds
# and returns at once, and the setting names a decoy that does the same, so neither waits for real
# (L524). The scanner refuses on the lock once and then passes, so the gate sleeps exactly once.
SLEEPBIN="$TMPROOT/sleepbin"; mkdir -p "$SLEEPBIN"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s"\n' "$TMPROOT/path-sleeps" > "$SLEEPBIN/sleep"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s"\n' "$TMPROOT/decoy-sleeps" > "$TMPROOT/decoy-sleep"
chmod +x "$SLEEPBIN/sleep" "$TMPROOT/decoy-sleep"
sleep_case(){   # $1 = the marker  $2 = its label
  rm -f "$TMPROOT/path-sleeps" "$TMPROOT/decoy-sleeps"
  local r; r="$(mkrepo "locksleep$2")"; add_locked_scanner "$r" "chi$2" 1 0; commit_all "$r"
  o2399="$(HOOK_TESTS_RUNNING="$1" PATH="$SLEEPBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/locksleep-state$2" \
           SCANNERS_SLEEP="$TMPROOT/decoy-sleep" SCANNERS_LOCK_WAIT_SECONDS=6 SCANNERS_LOCK_POLL_SECONDS=2 fire "$r" "git push")"; c2399=$?
}
for m in unset 0; do
  [ "$m" = unset ] && sleep_case "" "$m" || sleep_case "$m" "$m"
  [ "$c2399" -eq 0 ] \
    && check "#2399 outside a test run (marker $m) a scanner whose lock frees still runs and the push goes" ok \
    || check "#2399 outside a test run (marker $m) a scanner whose lock frees still runs and the push goes" "exit=$c2399 out=$o2399"
  [ ! -s "$TMPROOT/decoy-sleeps" ] \
    && check "#2399 outside a test run (marker $m) the sleep named in SCANNERS_SLEEP is never run" ok \
    || check "#2399 outside a test run (marker $m) the sleep named in SCANNERS_SLEEP is never run" "it ran for $(tr '\n' ' ' < "$TMPROOT/decoy-sleeps")"
  [ "$(cat "$TMPROOT/path-sleeps" 2>/dev/null)" = "2" ] \
    && check "#2399 outside a test run (marker $m) the sleep on the PATH waits the poll" ok \
    || check "#2399 outside a test run (marker $m) the sleep on the PATH waits the poll" "path sleeps: $(cat "$TMPROOT/path-sleeps" 2>/dev/null)"
done
# Control: under the marker the setting is the test's own, so the seam every case above uses works.
sleep_case 1 marked
[ "$c2399" -eq 0 ] && [ "$(cat "$TMPROOT/decoy-sleeps" 2>/dev/null)" = "2" ] && [ ! -s "$TMPROOT/path-sleeps" ] \
  && check "#2399 control: under the test marker the sleep named in SCANNERS_SLEEP is the one run" ok \
  || check "#2399 control: under the test marker the sleep named in SCANNERS_SLEEP is the one run" "exit=$c2399 decoy=$(cat "$TMPROOT/decoy-sleeps" 2>/dev/null) path=$(cat "$TMPROOT/path-sleeps" 2>/dev/null) out=$o2399"

# --- a scanner that RAN but could not read what it judges measured nothing, which is a fault in
#     this gate's run and not a finding about the push (claude-config#1146). On 2026-10-13 the
#     secret scan, run here, could not copy the tree it scans (a file listed and gone before tar
#     reached it), and the gate blocked with "a scanner that reads the WHOLE repository fails" over
#     "(0 files)". Such a scanner now prints SUITE-UNMEASURED with its reason and exits 3; the push
#     is still held, since nothing was checked, but the block says what happened, with the reason.
add_unmeasured_scanner(){   # $1 = repo  $2 = name  $3 = also print a FAIL line (1) or not (0)
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo "scanner $2 ran"
[ $3 -eq 0 ] || echo "FAIL: scanner $2 found something"
echo "SUITE-UNMEASURED scanner $2 could not copy the tree: tar: payload/gone.txt: Cannot stat"
exit 3
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R33="$(mkrepo unmeasured)"; add_scanner "$R33" alpha 0; add_unmeasured_scanner "$R33" omega 0; commit_all "$R33"
o33="$(fire "$R33" "git push")"; c33=$?
[ "$c33" -eq 2 ] && check "#1146 a scanner that could not read the tree still holds the push" ok \
  || check "#1146 a scanner that could not read the tree still holds the push" "exit=$c33 out=$o33"
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o33" \
  && check "#1146 and never reports it as a failing scanner" "out=$o33" || check "#1146 and never reports it as a failing scanner" ok
grep -q 'measured nothing' <<< "$o33" && grep -q "fault in this gate's own run" <<< "$o33" \
  && check "#1146 and says it measured nothing, as a fault in the gate's own run" ok \
  || check "#1146 and says it measured nothing, as a fault in the gate's own run" "out=$o33"
grep -q 'omega could not copy the tree: tar: payload/gone.txt: Cannot stat' <<< "$o33" \
  && check "#1146 and gives the scanner's own reason" ok || check "#1146 and gives the scanner's own reason" "out=$o33"
grep -q 'alpha' <<< "$o33" \
  && check "#1146 and does not name the scanner that passed" "out=$o33" || check "#1146 and does not name the scanner that passed" ok
# Beside a scanner that really failed, each is reported as what it is, and a scanner printing a
# FAIL line is judged by it even if it also said it could not measure something.
R34="$(mkrepo unmeasuredandfail)"; add_scanner "$R34" gamma 1; add_unmeasured_scanner "$R34" omega 0; add_unmeasured_scanner "$R34" psi 1; commit_all "$R34"
o34="$(fire "$R34" "git push")"; c34=$?
[ "$c34" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o34" \
  && check "#1146 a real failure beside an unmeasured scanner is still reported as failing" ok \
  || check "#1146 a real failure beside an unmeasured scanner is still reported as failing" "exit=$c34 out=$o34"
fail_part="$(sed -n '/WHOLE repository fails/,/measured nothing/p' <<< "$o34")"
grep -q 'gamma' <<< "$fail_part" && grep -q 'psi found something' <<< "$fail_part" && ! grep -q 'omega' <<< "$fail_part" \
  && check "#1146 and the failing part names the failures, a FAIL line outranking SUITE-UNMEASURED" ok \
  || check "#1146 and the failing part names the failures, a FAIL line outranking SUITE-UNMEASURED" "out=$o34"
grep -q 'omega could not copy the tree' <<< "$o34" && grep -q 'measured nothing' <<< "$o34" \
  && check "#1146 and the unmeasured one is named apart, with its reason" ok \
  || check "#1146 and the unmeasured one is named apart, with its reason" "out=$o34"

# --- a scanner STOPPED AT ITS DEADLINE on a machine busier than its cores measured nothing either
#     (claude-config#1333). Since #1330, lib/suite-deadline.sh says so in its own agreed line,
#     SUITE-DEADLINE-UNMEASURED, and exits 124 with no FAIL line. This gate matched only
#     SUITE-UNMEASURED, so such a scanner blocked the push under "exited 124 with no FAIL line" and
#     the tail of its output, a failure heading for a run that judged nothing (L11, L683). The push
#     is still held, since nothing was scanned; what changes is that the block says why. The lines
#     below are the ones the library prints, with figures of the 2026-10-18 run (load about 30 on 12).
add_deadline_scanner(){   # $1 = repo  $2 = name  $3 = also print a FAIL line first (1) or not (0)
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo "scanner $2 ran"
[ $3 -eq 0 ] || echo "FAIL: scanner $2 found something"
echo "STOPPED, UNMEASURED: test-$2.sh ran past its own wall clock of 600s and was stopped, at a load average of 30.12 on 12 cores (1 of it this suite's own share), more than the machine has cores beyond that share (claude-config#1330)."
echo "  Run it again on its own on a quieter machine to judge it."
echo "SUITE-DEADLINE-UNMEASURED stopped at its 600s wall clock at a load average of 30.12 on 12 cores, more than the machine has cores beyond its own share of 1"
exit 124
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R37="$(mkrepo deadlineunmeasured)"; add_scanner "$R37" alpha 0; add_deadline_scanner "$R37" chi 0; commit_all "$R37"
o37="$(fire "$R37" "git push")"; c37=$?
[ "$c37" -eq 2 ] && check "#1333 a scanner stopped at its deadline under load still holds the push" ok \
  || check "#1333 a scanner stopped at its deadline under load still holds the push" "exit=$c37 out=$o37"
if grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o37" || grep -q 'exited 124' <<< "$o37"; then
  check "#1333 and is never reported as a failing scanner that exited 124" "out=$o37"
else
  check "#1333 and is never reported as a failing scanner that exited 124" ok
fi
grep -q 'measured nothing' <<< "$o37" && grep -q "fault in this gate's own run" <<< "$o37" \
  && check "#1333 and says it measured nothing, in the gate's own words" ok \
  || check "#1333 and says it measured nothing, in the gate's own words" "out=$o37"
grep -q '^stopped at its 600s wall clock at a load average of 30.12 on 12 cores, more than the machine has cores beyond its own share of 1$' <<< "$o37" \
  && check "#1333 and gives the reason whole, without the marker" ok \
  || check "#1333 and gives the reason whole, without the marker" "out=$o37"
# The gate's own sentence, never the scanner's, whose tail also says "quieter machine".
grep -q 'retry the push when the machine is quieter' <<< "$o37" \
  && check "#1333 and says to retry on a quieter machine, the remedy for load" ok \
  || check "#1333 and says to retry on a quieter machine, the remedy for load" "out=$o37"
grep -q 'retry the push when the machine is quieter' <<< "$o33" \
  && check "#1333 and a scanner that could not read the tree is not told the machine was busy" "out=$o33" \
  || check "#1333 and a scanner that could not read the tree is not told the machine was busy" ok
# The same, end to end through the REAL library rather than lines copied from it (L48): a scanner
# that arms lib/suite-deadline.sh, starts past its deadline (SUITE_WALL_STARTED, the library's own
# seam, L524) and blocks on a child, on a load SET through lib/load-average.sh's seams to the
# 2026-10-18 figures rather than read off whatever this Mac is doing (L290).
printf '#!/bin/sh\necho 30.5\n' > "$TMPROOT/load-busy"; chmod +x "$TMPROOT/load-busy"
R39="$(mkrepo deadlinereal)"
cat > "$R39/payload/hooks/test-psi.sh" <<EOF
#!/usr/bin/env bash
. "$DIR/lib/suite-deadline.sh" || exit 1
suite_deadline_arm 60 || exit \$?
git ls-files '*.sh' >/dev/null
out="\$(sleep 30)"
echo "FAIL: scanner psi was never stopped"
EOF
chmod +x "$R39/payload/hooks/test-psi.sh"; commit_all "$R39"
o39="$(unset HOOK_TESTS_SLOTS
  export LOAD_AVERAGE_CMD="$TMPROOT/load-busy" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05
  fire "$R39" "git push")"; c39=$?
[ "$c39" -eq 2 ] && grep -q 'measured nothing' <<< "$o39" && grep -q '^stopped at its 60s wall clock at a load average of 30.5 on 12 cores' <<< "$o39" \
  && ! grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o39" \
  && check "#1333 a scanner the real library stopped under load is held as measuring nothing, with its reason" ok \
  || check "#1333 a scanner the real library stopped under load is held as measuring nothing, with its reason" "exit=$c39 out=$o39"

# --- each scanner is told its share of the machine, as run-all-tests.sh tells every suite
#     (claude-config#1333). The gate runs its scanners side by side and used to hand them no
#     HOOK_TESTS_SLOTS, so lib/suite-deadline.sh took a scanner's share as 1 and counted the
#     scanners this same push started beside it as load from elsewhere, which could excuse a stop as
#     a busy machine. Nothing bounds the gate's runs by a budget, so the share is every run in
#     flight at once. First what each one is handed: a scanner that records it.
add_slot_scanner(){   # $1 = repo  $2 = name
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
printf '%s' "\${HOOK_TESTS_SLOTS:-unset}" > "$TMPROOT/slots-$2"
exit 0
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R40="$(mkrepo slots)"; add_slot_scanner "$R40" s1; add_slot_scanner "$R40" s2; add_slot_scanner "$R40" s3; commit_all "$R40"
o40="$(unset HOOK_TESTS_SLOTS; fire "$R40" "git push")"; c40=$?
[ "$c40" -eq 0 ] && [ "$(cat "$TMPROOT/slots-s1" "$TMPROOT/slots-s2" "$TMPROOT/slots-s3" 2>/dev/null)" = "333" ] \
  && check "#1333 each of three scanners run at once is handed a share of 3" ok \
  || check "#1333 each of three scanners run at once is handed a share of 3" "exit=$c40 handed=$(cat "$TMPROOT"/slots-s* 2>/dev/null) out=$o40"
# Then what the share decides, through the real library: a load of 15 on 12 cores is busy for a
# suite whose own share is 1 (15 less 1 is more than 12) and not busy for one of four scanners run
# at once (15 less 4 is not). So the stop beside three siblings is the FAIL it is, and the push is
# held either way.
printf '#!/bin/sh\necho 15\n' > "$TMPROOT/load-fifteen"; chmod +x "$TMPROOT/load-fifteen"
R41="$(mkrepo deadlinesiblings)"; cp "$R39/payload/hooks/test-psi.sh" "$R41/payload/hooks/test-psi.sh"
add_slot_scanner "$R41" t1; add_slot_scanner "$R41" t2; add_slot_scanner "$R41" t3; commit_all "$R41"
o41="$(unset HOOK_TESTS_SLOTS
  export LOAD_AVERAGE_CMD="$TMPROOT/load-fifteen" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05
  fire "$R41" "git push")"; c41=$?
[ "$c41" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o41" && grep -q 'ran past its own wall clock of 60s' <<< "$o41" \
  && ! grep -q 'measured nothing' <<< "$o41" \
  && check "#1333 a stop whose load is the push's own scanners is a FAIL, not excused as a busy machine" ok \
  || check "#1333 a stop whose load is the push's own scanners is a FAIL, not excused as a busy machine" "exit=$c41 out=$o41"
# The control, so the case above is the share at work and not a load the library never excuses:
# the same scanner alone, at the same load, is UNMEASURED.
R42="$(mkrepo deadlinealone)"; cp "$R39/payload/hooks/test-psi.sh" "$R42/payload/hooks/test-psi.sh"; commit_all "$R42"
o42="$(unset HOOK_TESTS_SLOTS
  export LOAD_AVERAGE_CMD="$TMPROOT/load-fifteen" LOAD_AVERAGE_CORES=12 \
    SUITE_WALL_STARTED=$(( $(date +%s) - 1000 )) SUITE_WALL_POLL=0.05
  fire "$R42" "git push")"; c42=$?
[ "$c42" -eq 2 ] && grep -q 'measured nothing' <<< "$o42" && grep -q 'load average of 15 on 12 cores' <<< "$o42" \
  && check "#1333 and the same stop alone at the same load is held as UNMEASURED" ok \
  || check "#1333 and the same stop alone at the same load is held as UNMEASURED" "exit=$c42 out=$o42"
# A FAIL line printed before the stop outranks the deadline line, as it does SUITE-UNMEASURED: a
# scanner that found something is judged by what it found.
R38="$(mkrepo deadlineafterfail)"; add_deadline_scanner "$R38" phi 1; commit_all "$R38"
o38="$(fire "$R38" "git push")"; c38=$?
[ "$c38" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o38" && grep -q 'phi found something' <<< "$o38" \
  && check "#1333 a FAIL printed before the deadline stop is still reported as failing" ok \
  || check "#1333 a FAIL printed before the deadline stop is still reported as failing" "exit=$c38 out=$o38"
# The gate's OWN listing of the uncommitted files is the same kind of read: when it fails, the count
# is unknown, never zero, and with the uncommitted files unread there is no key a pass can be
# remembered on, or a later push would skip a scan over files nobody had read (#1146, L90). Run from
# a copy of the gate whose repo-files.sh refuses the listings of what is not committed, the count's
# and, since #1910, the key's, and nothing else.
FAKEHOOKS="$TMPROOT/fakehooks"; mkdir -p "$FAKEHOOKS/lib"
cp "$H" "$FAKEHOOKS/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$FAKEHOOKS/lib" push-scope.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js push-changes.sh suite-arms-check.sh || check "the install of the fake hooks' helpers" "the install refused"
cat > "$FAKEHOOKS/lib/repo-files.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in --uncommitted|--changed) echo "repo-files: git could not list the files under \$2 that are not committed." >&2; exit 1 ;; esac
exec bash "$DIR/lib/repo-files.sh" "\$@"
EOF
R36="$(mkrepo uncommittedunread)"; add_scanner "$R36" alpha 0; commit_all "$R36"
UNREAD_STATE="$TMPROOT/unread-state"
o36="$(H="$FAKEHOOKS/scanners-before-push.sh" SCANNERS_STATE_DIR="$UNREAD_STATE" fire "$R36" "git push")"; c36=$?
[ "$c36" -eq 0 ] && grep -q 'reading an unknown number of uncommitted file(s)' <<< "$o36" \
  && check "#1146 an uncommitted listing that fails is counted as unknown, never as zero" ok \
  || check "#1146 an uncommitted listing that fails is counted as unknown, never as zero" "exit=$c36 out=$o36"
# The record of runs without a key (#4809) is no pass, so its folder is left out of the look.
[ -z "$(ls -A "$UNREAD_STATE" 2>/dev/null | grep -v -x unkeyed)" ] \
  && check "#1146 and no pass is remembered while the uncommitted files went unread" ok \
  || check "#1146 and no pass is remembered while the uncommitted files went unread" "it wrote: $(cat "$UNREAD_STATE"/* 2>/dev/null)"

# A scanner that fails with no FAIL line and neither unmeasured line (SUITE-UNMEASURED, or
# SUITE-DEADLINE-UNMEASURED since #1333) is a failure, and its detail is the end of what it printed, never an empty one: the block over #642 had nothing under the name.
R35="$(mkrepo nofailline)"
printf '#!/usr/bin/env bash\ngit ls-files >/dev/null\necho "kappa broke: tar: x: Cannot stat" >&2\nexit 1\n' > "$R35/payload/hooks/test-kappa.sh"
commit_all "$R35"
o35="$(fire "$R35" "git push")"; c35=$?
[ "$c35" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o35" && grep -q 'kappa broke: tar: x: Cannot stat' <<< "$o35" \
  && check "#1146 a scanner failing with no FAIL line shows the end of what it printed" ok \
  || check "#1146 a scanner failing with no FAIL line shows the end of what it printed" "exit=$c35 out=$o35"

# --- the override, which exists for the same one time reason as every other gate here.
o6="$(fire "$R2" "SKIP_SCANNERS_CHECK=1 git push")"; c6=$?
[ "$c6" -eq 0 ] \
  && check "the override lets a blocked push through" ok \
  || check "the override lets a blocked push through" "exit=$c6 out=$o6"
grep -qi 'SKIP_SCANNERS_CHECK' <<< "$o2" \
  && check "and the block names the override" ok || check "and the block names the override" "out=$o2"

# --- a scanner that is TRACKED but only just written is still run: a gate that enumerates from
#     what git tracked at some earlier moment cannot see the file being added, which is the file
#     most likely to be wrong (L456).
R5="$(mkrepo fresh)"; add_scanner "$R5" delta 1; commit_all "$R5"
o7="$(fire "$R5" "git push")"; c7=$?
[ "$c7" -eq 2 ] && grep -q 'delta' <<< "$o7" \
  && check "a newly committed scanner is run like any other" ok \
  || check "a newly committed scanner is run like any other" "exit=$c7 out=$o7"

# --- a scanner that has NOT been committed is run too (claude-config#522). The gate used to pick its
#     subjects from what git tracks, so a scanner just written was not run until the push after the
#     one that added it, and a file just written was not read by the scanners that did run (L456).
R7="$(mkrepo uncommitted)"; add_scanner "$R7" alpha 0; commit_all "$R7"
add_scanner "$R7" epsilon 1
o9="$(fire "$R7" "git push")"; c9=$?
[ "$c9" -eq 2 ] && grep -q 'epsilon' <<< "$o9" \
  && check "a scanner not yet committed is run like any other" ok \
  || check "a scanner not yet committed is run like any other" "exit=$c9 out=$o9"
# A failing scanner is refused as a finding, in a finding's words, with nothing about time
# (claude-config#4359).
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o9" && ! grep -q -i 'out of time' <<< "$o9" \
  && check "#4359 a failing scanner is still refused as a finding, with nothing about time" ok \
  || check "#4359 a failing scanner is still refused as a finding, with nothing about time" "out=$o9"

# --- a scanner that lists the repository through lib/repo-files.sh, the one way scanners here do
#     it now, is recognised as a scanner. Keyed only on the git command, the gate would stop seeing
#     every suite that was converted.
R8="$(mkrepo lister)"
printf '#!/usr/bin/env bash\nbash "$LIB/repo-files.sh" . >/dev/null\necho "scanner zeta ran"\nexit 1\n' > "$R8/payload/hooks/test-zeta.sh"
commit_all "$R8"
o10="$(fire "$R8" "git push")"; c10=$?
[ "$c10" -eq 2 ] && grep -q 'zeta' <<< "$o10" \
  && check "a scanner that lists through repo-files.sh is recognised" ok \
  || check "a scanner that lists through repo-files.sh is recognised" "exit=$c10 out=$o10"

# --- and it says how many uncommitted files it read, because none and some are different
#     situations that a bare pass line would make look the same.
grep -q '0 uncommitted' <<< "$o1" \
  && check "a clean tree's pass line says no uncommitted file was read" ok \
  || check "a clean tree's pass line says no uncommitted file was read" "out=$o1"
R9="$(mkrepo counted)"; add_scanner "$R9" alpha 0; commit_all "$R9"
printf 'x\n' > "$R9/draft.sh"; printf 'x\n' > "$R9/draft2.sh"
o11="$(fire "$R9" "git push")"; c11=$?
[ "$c11" -eq 0 ] && grep -q '2 uncommitted' <<< "$o11" \
  && check "and says how many it read when there are some" ok \
  || check "and says how many it read when there are some" "exit=$c11 out=$o11"
grep -q '2 uncommitted' <<< "$o9" \
  && check "and a block says it too, so a draft can be told from committed work" "out=$o9" \
  || { grep -q '1 uncommitted' <<< "$o9" \
       && check "and a block says it too, so a draft can be told from committed work" ok \
       || check "and a block says it too, so a draft can be told from committed work" "out=$o9"; }

# --- a scanner whose COMMENT mentions this gate is still one of its subjects. Only a suite whose
#     code names the gate drives it; a mention in prose used to drop the scanner silently.
R11="$(mkrepo mentions)"
printf '#!/usr/bin/env bash\n# written after %s went in\ngit ls-files >/dev/null\necho "scanner theta ran"\nexit 1\n' "$(basename "$H")" > "$R11/payload/hooks/test-theta.sh"
commit_all "$R11"
o12="$(fire "$R11" "git push")"; c12=$?
[ "$c12" -eq 2 ] && grep -q 'theta' <<< "$o12" \
  && check "a scanner that only mentions this gate in a comment is still run" ok \
  || check "a scanner that only mentions this gate in a comment is still run" "exit=$c12 out=$o12"

# --- THE MARK IS READ FROM A SUITE'S CODE LINES, never from a comment (claude-config#3409). The gate
#     read the lister's name anywhere in a suite's text, so one comment quoting another suite's
#     command put a suite that lists nothing on every push (claude-config#3270), while the walker
#     rule and the exclusion above already read code lines only. A code line is what those two call
#     one: a line that does not begin, after any blanks, with a hash.
#
#     On a real push first. The quoted suite fails if it is run, and names the lister only in
#     comments, one of them indented; the called suite passes and really lists.
RMC="$(mkrepo markcode)"
printf '#!/usr/bin/env bash\n# the scan beside this one lists with lib/repo-files.sh\n  # and it used to ask: git ls-files\necho "quoted ran"\nexit 1\n' > "$RMC/payload/hooks/test-quoted.sh"
printf '#!/usr/bin/env bash\n# lists through lib/repo-files.sh\nbash "$LIB/repo-files.sh" . >/dev/null\necho "called ran"\nexit 0\n' > "$RMC/payload/hooks/test-called.sh"
commit_all "$RMC"
omc="$(fire "$RMC" "git push")"; cmc=$?
[ "$cmc" -eq 0 ] \
  && check "#3409 a suite that names the lister only in comments is not run before a push" ok \
  || check "#3409 a suite that names the lister only in comments is not run before a push" "exit=$cmc out=$omc"
# Every boundary, read from the listing, which runs none of them. Whatever is not plainly a comment
# line SELECTS the suite, because a scanner that is missed says nothing and one run needlessly costs
# seconds: a comment after code on the same line, the body of a heredoc, a quoted string, and a file
# holding a byte grep takes for binary (a NUL makes this Mac's grep print one line saying the file
# matched in place of its lines, L329, measured 2026-11-22, so the code lines are read as text).
printf '#!/usr/bin/env bash\ncount=0   # as git ls-files would count them\nexit 0\n' > "$RMC/payload/hooks/test-trailing.sh"
printf '#!/usr/bin/env bash\ncat > "$T/fake-git" <<FAKE\ncase "\\$1" in ls-files) exit 128 ;; esac\nFAKE\nexit 0\n' > "$RMC/payload/hooks/test-heredoc.sh"
printf '#!/usr/bin/env bash\necho "lib/repo-files.sh gave nothing, so nothing was read"\nexit 0\n' > "$RMC/payload/hooks/test-instring.sh"
printf '#!/usr/bin/env bash\nsep="\000"\ngit ls-files >/dev/null\nexit 0\n' > "$RMC/payload/hooks/test-nulbyte.sh"
# The one reading that leans the other way, said here so it is a decision somebody can see: a line
# beginning with a hash INSIDE a heredoc is read as a comment, exactly as the two other recognisers
# read it. In the shell, Python and awk the heredocs here hold, such a line is a comment too.
printf '#!/usr/bin/env bash\ncat > "$T/notes" <<NOTES\n# git ls-files\nNOTES\nexit 0\n' > "$RMC/payload/hooks/test-hashdoc.sh"
# A suite whose comment names the lister and whose code walks its checkout is a walker, run when a
# push changes a suite, and no longer a scanner every push runs.
printf '#!/usr/bin/env bash\n# git ls-files would miss the drafts\nROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\npython3 -c "import os, sys; list(os.walk(sys.argv[1]))" "$ROOT"\nexit 0\n' > "$RMC/payload/hooks/test-walknote.sh"
# Inside a suite that runs by section, a section is picked by the same code lines: the first holds
# the globbed listing only in a comment, the second really makes it. The variable is written in two
# pieces so this suite's own text does not hold it.
printf '#!/usr/bin/env bash\nonly="${SECTION_%s:-}"\nsection "talks about a scan"\n# it used to run: git ls-files '"'"'*.sh'"'"'\nsection "really scans"\ngit ls-files '"'"'*.sh'"'"' >/dev/null\nexit 0\n' ONLY > "$RMC/payload/hooks/test-parts.sh"
# Whether a suite runs by section is read from its code lines too. A scanner whose comment names
# that variable was taken for one that runs by section, and with no section making a globbed
# listing it was neither listed nor run, while the floor went on counting it as selected.
printf '#!/usr/bin/env bash\n# not run by section: SECTION_%s is only named here\ngit ls-files >/dev/null\nexit 0\n' ONLY > "$RMC/payload/hooks/test-secnote.sh"
commit_all "$RMC"
_ml="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$RMC" | SCANNERS_LIST=1 bash "$H" 2>&1)"
grep -q 'test-quoted[.]sh' <<< "$_ml" \
  && check "#3409 and the listing does not name it, as a scanner or as anything else" "got=$_ml" \
  || check "#3409 and the listing does not name it, as a scanner or as anything else" ok
grep -q -x 'SUITE payload/hooks/test-called.sh' <<< "$_ml" \
  && check "#3409 a suite whose code calls the lister is still selected, a comment beside the call or not" ok \
  || check "#3409 a suite whose code calls the lister is still selected, a comment beside the call or not" "got=$_ml"
for _mb in "trailing:a comment after code on the same line" "heredoc:the body of a heredoc" "instring:a quoted string" "nulbyte:a real call in a file holding a NUL byte"; do
  grep -q -x "SUITE payload/hooks/test-${_mb%%:*}.sh" <<< "$_ml" \
    && check "#3409 the lister named in ${_mb#*:} selects the suite" ok \
    || check "#3409 the lister named in ${_mb#*:} selects the suite" "got=$_ml"
done
grep -q 'test-hashdoc[.]sh' <<< "$_ml" \
  && check "#3409 a line beginning with a hash inside a heredoc is read as a comment, as the other recognisers read it" "got=$_ml" \
  || check "#3409 a line beginning with a hash inside a heredoc is read as a comment, as the other recognisers read it" ok
[ "$(grep 'test-walknote[.]sh' <<< "$_ml")" = 'WHEN-A-SUITE-CHANGES payload/hooks/test-walknote.sh' ] \
  && check "#3409 a suite naming the lister in a comment and walking its checkout in code is a walker, not a scanner" ok \
  || check "#3409 a suite naming the lister in a comment and walking its checkout in code is a walker, not a scanner" "got=$_ml"
grep -q -x 'SECTION payload/hooks/test-parts.sh really scans' <<< "$_ml" \
  && check "#3409 a section whose code makes the globbed listing is selected" ok \
  || check "#3409 a section whose code makes the globbed listing is selected" "got=$_ml"
grep -q 'talks about a scan' <<< "$_ml" \
  && check "#3409 and a section that holds the listing only in a comment is not" "got=$_ml" \
  || check "#3409 and a section that holds the listing only in a comment is not" ok
grep -q -x 'SUITE payload/hooks/test-secnote.sh' <<< "$_ml" \
  && check "#3409 a scanner whose comment names the section variable is listed as a whole suite" ok \
  || check "#3409 a scanner whose comment names the section variable is listed as a whole suite" "got=$_ml"
# And on a real push, since the listing and the run decide it in two places: it fails when run.
RSN="$(mkrepo secnote)"
printf '#!/usr/bin/env bash\n# not run by section: SECTION_%s is only named here\ngit ls-files >/dev/null\necho "secnote ran"\nexit 1\n' ONLY > "$RSN/payload/hooks/test-secnote.sh"
commit_all "$RSN"
osn="$(fire "$RSN" "git push")"; csn=$?
[ "$csn" -eq 2 ] && grep -q 'secnote' <<< "$osn" \
  && check "#3409 and it is run whole before a push, so its failure blocks" ok \
  || check "#3409 and it is run whole before a push, so its failure blocks" "exit=$csn out=$osn"

# --- listing the selection runs NONE of it. It used to be read after every scanner had already
#     run, so asking what the gate covers cost exactly what the gate costs (L102).
R10="$(mkrepo listonly)"
printf '#!/usr/bin/env bash\ngit ls-files >/dev/null\n: > "%s/ran"\nexit 0\n' "$R10" > "$R10/payload/hooks/test-eta.sh"
commit_all "$R10"
_l="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$R10" | SCANNERS_LIST=1 bash "$H" 2>&1)"
[ ! -e "$R10/ran" ] && grep -q '^SUITE payload/hooks/test-eta.sh$' <<< "$_l" \
  && check "listing the selection names it without running it" ok \
  || check "listing the selection names it without running it" "ran=$( [ -e "$R10/ran" ] && echo yes || echo no) out=$_l"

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

# --- scanners that do not finish inside the gate's own budget REFUSE the push (claude-config#1881).
#     On 2026-10-28 this gate was killed at its declared 180 second timeout on three of three cold
#     readings at a load average of about 145. Claude Code's hooks documentation says a PreToolUse
#     hook killed at its timeout "doesn't block the tool call", and a headless probe the same day
#     confirmed it: a hook that slept past a 3 second timeout and would then have refused let a
#     `touch` through. So a push under load went out with nothing scanned. The gate now enforces a
#     budget of its own below the declared timeout, and refuses when its scanners have not finished
#     inside it.
#
#     A SCANNER STILL RUNNING AT THE BUDGET IS LEFT RUNNING, ON ITS OWN (claude-config#1881 follow
#     up). #1889 killed it, and the whole repository suite, test-run-all-tests.sh, took about 410
#     seconds in CI and 444 on a busy Mac on 2026-10-29, so it could never finish inside 150: every push that
#     needed it was refused, and each retry started it again from nothing. Three of three pushes by
#     one builder were refused that way on 2026-10-29. So the gate now leaves such a run going in a
#     process group of its own, writing to a file, refuses saying so, and a later push of the SAME
#     tree and uncommitted files counts its verdict rather than running it again.
#
#     The budget is injected (SCANNERS_BUDGET_SECONDS), and ends once the held scanner is holding
#     (below), so these cases wait about 2 seconds rather than 150. A held scanner records its process id and each run it makes, so "still running", "not
#     run twice" and "stopped" are checked on the processes and the runs rather than believed from
#     the gate's message (L1). It holds while its hold file exists, for at most 60 seconds, so a
#     case can release it rather than sleep, and a leaked one ends on its own (L290).
#
#     THE BUDGET RUNS OUT ONLY ONCE THE HELD SCANNER IS HOLDING (claude-config#2206, L290). A
#     budget of 2 seconds counts from the gate's start, so on 2026-11-04, under load, it ran out
#     before a held scanner had even recorded its process id, and a case that checks what happens
#     to a scanner STILL RUNNING at the budget failed over one that had not started. So these cases
#     give the gate a budget of 20 seconds that ends sooner, once a file exists
#     (SCANNERS_BUDGET_ENDS_WHEN) and not before 2 seconds, and the held scanner writes that file
#     once it is holding, after the scanners named as its siblings have finished (their exit code is
#     in their run folder, where the gate reads it). The budget then ends at 2 seconds or once the
#     scanner is holding, whichever is later, at any load. Ending a budget sooner can only refuse
#     more, so the gate is never loosened for the case. Released, the scanner removes the file, so
#     the next run of that repository waits for a holding scanner of its own.
budget_ready(){   # $1 = repo -> the file its held scanner writes once holding
  printf '%s' "$TMPROOT/$(basename "$1").budget-ready"
}
add_held_scanner(){   # $1 = repo  $2 = name  $3 = the hold file  $4 = exit code once released  [$5 = siblings it waits for, by name]
  # The record of runs and the process id are kept by name, so a name given twice adds one case's
  # runs to another's count.
  grep -q -x -F -e "$2" "$TMPROOT/held-names" 2>/dev/null \
    && check "every held scanner in this suite has a name of its own" "$2 is already another case's held scanner, whose record of runs and process id this one would add to"
  printf '%s\n' "$2" >> "$TMPROOT/held-names"
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
[ -z "\${HELD_STARTS_LATE:-}" ] || sleep "\$HELD_STARTS_LATE"
git ls-files '*.sh' >/dev/null
echo ran >> "$TMPROOT/$2.runs"
echo "scanner $2 started"
echo \$\$ > "$TMPROOT/$2.pid"
runs="\${SCANNERS_STATE_DIR:-}/runs/\$(printf '%s' "\$(pwd -P)" | shasum -a 256 | awk '{print \$1}')"
sibling_done(){ local o; for o in "\$runs"/*/out; do grep -q -x "scanner \$1 ran" "\$o" 2>/dev/null && [ -f "\${o%/out}/rc" ] && return 0; done; return 1; }
for sib in ${5:-}; do
  n=0
  until sibling_done "\$sib" || [ "\$n" -ge 600 ]; do sleep 0.1; n=\$((n+1)); done
done
: > "$(budget_ready "$1")"
n=0
while [ -e "$3" ] && [ "\$n" -lt 600 ]; do sleep 0.1; n=\$((n+1)); done
rm -f "$(budget_ready "$1")"
echo "scanner $2 finished"
exit ${4:-0}
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
# The runs a held scanner has made, counted from its own record.
held_runs(){ grep -c . "$TMPROOT/$1.runs" 2>/dev/null || true; }
# Waits until the held scanner's recorded process has gone, with the shared ceiling only a hang
# reaches (lib/hang-wait.sh), never a short one a loaded Mac would. 0 when it has gone.
. "$DIR/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so the waits on a released scanner cannot be bounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
held_gone(){   # $1 = name
  local p
  p="$(cat "$TMPROOT/$1.pid" 2>/dev/null)"
  [ -n "$p" ] || return 1
  hang_wait '! kill -0 "$p" 2>/dev/null'
}
# Every held scanner this suite started, ended whatever state a failed case left it in, so none
# outlives the suite (L235). Called at the end and from the exit trap.
HELD_PIDS="$TMPROOT/held-pids"
note_held(){ cat "$TMPROOT/$1.pid" >> "$HELD_PIDS" 2>/dev/null; }
reap_held(){
  local p
  [ -f "$HELD_PIDS" ] || return 0
  for p in $(cat "$HELD_PIDS" 2>/dev/null); do kill -9 "$p" 2>/dev/null; done
  return 0
}
trap 'reap_held; rm -rf "$TMPROOT"' EXIT
BUDGETSTATE="$TMPROOT/budget-state"
budgetfire(){ SCANNERS_STATE_DIR="$BUDGETSTATE" SCANNERS_BUDGET_SECONDS=20 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$1")" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 fire "$@"; }

# THE BUDGET RUNNING OUT WHILE A SCANNER WAITS ITS TURN ON THE LOCK is a lock refusal, said as one
# (claude-config#2033, L11). On 2026-11-01 seven pushes were refused as "did not finish in 150
# seconds" over a run started again for the lock 1 or 2 seconds earlier, which read as a scanner too
# slow for the budget and sent the fix after the budget.
#
# THE CASE WAITS ON THE RETRY BEING IN FLIGHT, NOT ON TWO SLEEPS (claude-config#3541, L290). It gave
# the gate a budget of 2 seconds, counted from the gate's start, against a stand in whose retry slept
# 3, so the budget had to run out during the retry. On a busy Mac it ran out before the FIRST try had
# reported (2026-11-23 near 10:00 PM ET at a load average near 200; 2026-11-24 at 7:28 AM ET in a
# merge helper's run; 2 of 8 tries in a load window at a load average of 30 to 35 on 2026-11-25),
# and the case failed over a first try, never a retry. Now the stand in refuses at once on its first
# try and HOLDS its retry while a hold file exists, writing the budget file once it is holding, so
# the budget ends while the retry is in flight at any load. The budget of 40 is a ceiling only a
# hang reaches. The hold is at most 60 seconds, so a leaked stand in ends on its own.
add_held_locked_scanner(){   # $1 = repo  $2 = name  $3 = the hold file  $4 = the try it holds on (1 its first, 2 its first retry)  [$5 = once released, run and exit this code rather than refuse]
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
n="\$(cat "$TMPROOT/$2.tries" 2>/dev/null || echo 0)"; n=\$((n + 1)); echo "\$n" > "$TMPROOT/$2.tries"
if [ "\$n" -eq $4 ]; then
  echo \$\$ > "$TMPROOT/$2.pid"
  : > "$(budget_ready "$1")"
  i=0
  while [ -e "$3" ] && [ "\$i" -lt 600 ]; do sleep 0.1; i=\$((i+1)); done
  if [ -n "${5:-}" ]; then echo "scanner $2 ran"; exit ${5:-0}; fi
fi
echo "test suite: another run is already going: a suite run, process 4242 on here, started 30s ago. Refusing rather than queueing behind it." >&2
exit 5
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
R2033="$(mkrepo lockbudget)"; HOLD2033="$TMPROOT/hold-2033"; : > "$HOLD2033"
add_scanner "$R2033" alpha 0; add_held_locked_scanner "$R2033" phi "$HOLD2033" 2; commit_all "$R2033"
o2033="$(HOOK_TESTS_RUNNING=1 SCANNERS_STATE_DIR="$TMPROOT/lockbudget-state" SCANNERS_SLEEP=true SCANNERS_LOCK_WAIT_SECONDS=60 SCANNERS_LOCK_POLL_SECONDS=2 \
          SCANNERS_BUDGET_SECONDS=40 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$R2033")" fire "$R2033" "git push")"; c2033=$?
note_held phi; rm -f "$HOLD2033"
[ "$c2033" -eq 2 ] \
  && check "#2033 a scanner still waiting its turn on the lock when the budget runs out blocks the push" ok \
  || check "#2033 a scanner still waiting its turn on the lock when the budget runs out blocks the push" "exit=$c2033 out=$o2033"
grep -q 'another test run' <<< "$o2033" && grep -q 'phi' <<< "$o2033" \
  && check "#2033 and says another test run held the lock, naming the scanner" ok \
  || check "#2033 and says another test run held the lock, naming the scanner" "out=$o2033"
grep -q 'did not finish in' <<< "$o2033" \
  && check "#2033 and never calls it a scanner that did not finish in the budget" "out=$o2033" \
  || check "#2033 and never calls it a scanner that did not finish in the budget" ok
grep -q 'process 4242' <<< "$o2033" \
  && check "#2033 and names the run holding the lock, from the refusal before the retry" ok \
  || check "#2033 and names the run holding the lock, from the refusal before the retry" "out=$o2033"
# What the case is about, read from the stand in's own record rather than believed (L1): the budget
# ended on its first retry, not on a first try.
[ "$(cat "$TMPROOT/phi.tries" 2>/dev/null)" = "2" ] \
  && check "#3541 and the budget ended while the first retry was in flight" ok \
  || check "#3541 and the budget ended while the first retry was in flight" "tries=$(cat "$TMPROOT/phi.tries" 2>/dev/null)"
held_gone phi && check "#3541 and the held retry ends once released" ok \
  || check "#3541 and the held retry ends once released" "pid $(cat "$TMPROOT/phi.pid" 2>/dev/null) still running"

# A FIRST TRY THAT REFUSES ON THE LOCK JUST AFTER THE BUDGET RAN OUT is a lock refusal too
# (claude-config#3541, L11). The gate judged which runs had refused on the lock in one pass and read
# every exit code again in a second, so on a busy Mac a first try still starting when the budget ran
# out, whose refusal landed between the two passes, was read back as "a scanner that reads the WHOLE
# repository fails" and "it exited 5 with no FAIL line", quoting the refusal line itself. That is
# what the case above saw under load. Here the refusal lands at exactly that moment: the first try
# holds, the budget ends, and a stand in for head, which the read back calls for each scanner before
# it reads that scanner's exit code, releases the try and waits for its exit code before answering.
# It acts only while the hold and the budget file both exist, so every other call reaches head.
add_late_head(){   # $1 = repo  $2 = the hold file  $3 = the state folder  $4 = the line the released run prints -> the folder holding the stand in
  local bin="$TMPROOT/$(basename "$1").latebin"
  mkdir -p "$bin"
  cat > "$bin/head" <<EOF
#!/usr/bin/env bash
if [ -e "$(budget_ready "$1")" ] && [ -e "$2" ]; then
  rm -f "$2"
  i=0
  until [ "\$i" -ge 600 ]; do
    for o in "$3"/runs/*/*/out; do
      grep -q '$4' "\$o" 2>/dev/null && [ -f "\${o%/out}/rc" ] && break 2
    done
    sleep 0.1; i=\$((i+1))
  done
fi
exec /usr/bin/head "\$@"
EOF
  chmod +x "$bin/head"
  printf '%s' "$bin"
}
latefire(){   # $1 = repo  $2 = the folder holding the stand in for head  $3 = the state folder -> the gate's output and exit code
  PATH="$2:$PATH" HOOK_TESTS_RUNNING=1 SCANNERS_STATE_DIR="$3" SCANNERS_SLEEP=true SCANNERS_LOCK_WAIT_SECONDS=60 SCANNERS_LOCK_POLL_SECONDS=2 \
    SCANNERS_BUDGET_SECONDS=40 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$1")" fire "$1" "git push"
}
LOCKLINE_RE='^test suite: another run is already going'
R3541="$(mkrepo latelock)"; HOLD3541="$TMPROOT/hold-3541"; : > "$HOLD3541"; LATESTATE="$TMPROOT/latelock-state"
add_scanner "$R3541" alpha 0; add_held_locked_scanner "$R3541" late "$HOLD3541" 1; commit_all "$R3541"
LATEBIN="$(add_late_head "$R3541" "$HOLD3541" "$LATESTATE" "$LOCKLINE_RE")"
o3541="$(latefire "$R3541" "$LATEBIN" "$LATESTATE")"; c3541=$?
note_held late; rm -f "$HOLD3541"
[ "$c3541" -eq 2 ] && grep -q 'another test run' <<< "$o3541" && grep -q 'test-late.sh' <<< "$o3541" \
  && check "#3541 a first try that refuses on the lock just after the budget ran out is said as a lock refusal" ok \
  || check "#3541 a first try that refuses on the lock just after the budget ran out is said as a lock refusal" "exit=$c3541 out=$o3541"
grep -q -e 'reads the WHOLE repository fails' -e 'no FAIL line' <<< "$o3541" \
  && check "#3541 and is never reported as a failing scanner" "out=$o3541" \
  || check "#3541 and is never reported as a failing scanner" ok
grep -q 'tried again' <<< "$o3541" \
  && check "#3541 and never says a try that was never repeated was tried again" "out=$o3541" \
  || check "#3541 and never says a try that was never repeated was tried again" ok
[ "$(cat "$TMPROOT/late.tries" 2>/dev/null)" = "1" ] \
  && check "#3541 and the refusal came from the first try, the one in flight at the budget" ok \
  || check "#3541 and the refusal came from the first try, the one in flight at the budget" "tries=$(cat "$TMPROOT/late.tries" 2>/dev/null)"
held_gone late && check "#3541 and the held first try ends once released" ok \
  || check "#3541 and the held first try ends once released" "pid $(cat "$TMPROOT/late.pid" 2>/dev/null) still running"

# JUDGING EACH RUN ONCE MAY ONLY REFUSE AS MUCH AS BEFORE, AND SAY AS MUCH (claude-config#3541). An
# independent review of the first version of that change drove both gates through 31 pushes, each
# with a result landing just after the budget ended, and found three that changed more than words.
# Each is staged here the same way as the case above.
#
# A retry still in flight when the budget ended is refused whatever it reports afterwards. The gate
# judged it "waiting on the lock, whether it got the lock this time is not known" at the moment the
# budget ended and refused; reading its exit code only in the read back let a pass landing in
# between through, a refusal turned into a pass.
R3541a="$(mkrepo lateretrypass)"; HOLD3541a="$TMPROOT/hold-3541a"; : > "$HOLD3541a"; ST3541a="$TMPROOT/lateretrypass-state"
add_scanner "$R3541a" alpha 0; add_held_locked_scanner "$R3541a" rpass "$HOLD3541a" 2 0; commit_all "$R3541a"
o3541a="$(latefire "$R3541a" "$(add_late_head "$R3541a" "$HOLD3541a" "$ST3541a" '^scanner rpass ran')" "$ST3541a")"; c3541a=$?
note_held rpass; rm -f "$HOLD3541a"
[ "$c3541a" -eq 2 ] && grep -q 'another test run' <<< "$o3541a" && grep -q 'is not known' <<< "$o3541a" \
  && check "#3541 a retry in flight when the budget ended still refuses the push when it passes just after" ok \
  || check "#3541 a retry in flight when the budget ended still refuses the push when it passes just after" "exit=$c3541a out=$o3541a"
[ "$(cat "$TMPROOT/rpass.tries" 2>/dev/null)" = "2" ] && held_gone rpass \
  && check "#3541 and that retry was released and passed" ok \
  || check "#3541 and that retry was released and passed" "tries=$(cat "$TMPROOT/rpass.tries" 2>/dev/null)"

# A refusal for the lock still shows what FAILED beside it. Reported as a failing scanner, the late
# refusal used to come with its sibling's FAIL line; said as the lock, it came alone.
R3541b="$(mkrepo latefailsib)"; HOLD3541b="$TMPROOT/hold-3541b"; : > "$HOLD3541b"; ST3541b="$TMPROOT/latefailsib-state"
add_locked_scanner "$R3541b" gammab 0 1; add_held_locked_scanner "$R3541b" lateb "$HOLD3541b" 1; commit_all "$R3541b"
o3541b="$(latefire "$R3541b" "$(add_late_head "$R3541b" "$HOLD3541b" "$ST3541b" "$LOCKLINE_RE")" "$ST3541b")"; c3541b=$?
note_held lateb; rm -f "$HOLD3541b"
[ "$c3541b" -eq 2 ] && grep -q 'another test run' <<< "$o3541b" && grep -q 'test-lateb.sh' <<< "$o3541b" \
  && check "#3541 a late lock refusal beside a failing scanner is said as the lock" ok \
  || check "#3541 a late lock refusal beside a failing scanner is said as the lock" "exit=$c3541b out=$o3541b"
grep -q 'test-gammab.sh' <<< "$o3541b" && grep -q 'FAIL: scanner gammab found something' <<< "$o3541b" \
  && check "#3541 and still names the failing scanner with its FAIL line" ok \
  || check "#3541 and still names the failing scanner with its FAIL line" "out=$o3541b"
held_gone lateb && check "#3541 and that held first try ends once released" ok \
  || check "#3541 and that held first try ends once released" "pid $(cat "$TMPROOT/lateb.pid" 2>/dev/null) still running"

# A refusal for the lock still names what did NOT FINISH beside it, which the failure report did.
R3541c="$(mkrepo latebusysib)"; HOLD3541c="$TMPROOT/hold-3541c"; HOLDSIB3541c="$TMPROOT/hold-3541c-sib"; : > "$HOLD3541c"; : > "$HOLDSIB3541c"
ST3541c="$TMPROOT/latebusysib-state"
add_held_scanner "$R3541c" sibc "$HOLDSIB3541c" 0; add_held_locked_scanner "$R3541c" latec "$HOLD3541c" 1; commit_all "$R3541c"
o3541c="$(latefire "$R3541c" "$(add_late_head "$R3541c" "$HOLD3541c" "$ST3541c" "$LOCKLINE_RE")" "$ST3541c")"; c3541c=$?
note_held latec; note_held sibc; rm -f "$HOLD3541c" "$HOLDSIB3541c"
[ "$c3541c" -eq 2 ] && grep -q 'another test run' <<< "$o3541c" && grep -q 'test-latec.sh' <<< "$o3541c" \
  && check "#3541 a late lock refusal beside a scanner still running is said as the lock" ok \
  || check "#3541 a late lock refusal beside a scanner still running is said as the lock" "exit=$c3541c out=$o3541c"
grep -q 'test-sibc.sh: running for' <<< "$o3541c" \
  && check "#3541 and still names the scanner that did not finish" ok \
  || check "#3541 and still names the scanner that did not finish" "out=$o3541c"
held_gone latec && held_gone sibc && check "#3541 and both held scanners end once released" ok \
  || check "#3541 and both held scanners end once released" "pids $(cat "$TMPROOT/latec.pid" "$TMPROOT/sibc.pid" 2>/dev/null | tr '\n' ' ')"

# --- A PUSH WAITS FOR ITS SCANNERS AND GOES THROUGH ONCE THEY FINISH CLEAN (claude-config#4359).
#     With the budget the gate ships with, a scanner still running is waited for. The scanner is
#     held on a file and says, in a file of its own, once it is holding. The gate runs behind this
#     suite, and the suite lets the scanner go only once it holds and the gate has not answered.
#     Nothing waits a length of time (L290): the call's own deadline of 120 seconds is a setting
#     only a hang reaches, since the held scanner lets go by itself at 60 (both not measured).
R4359="$(mkrepo waitspass)"; HOLD4359="$TMPROOT/hold-4359"; : > "$HOLD4359"
add_scanner "$R4359" alpha 0; add_held_scanner "$R4359" omicron "$HOLD4359" 0 alpha; commit_all "$R4359"
READY4359="$(budget_ready "$R4359")"
printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$R4359" > "$TMPROOT/4359.payload"
rm -f "$TMPROOT/4359.rc" "$TMPROOT/4359.out" "$TMPROOT/4359.err"
( SCANNERS_STATE_DIR="$TMPROOT/waitspass-state" \
    bounded_run 120 bash -c 'bash "$1" < "$2" > "$3" 2> "$4"' _ "$H" "$TMPROOT/4359.payload" "$TMPROOT/4359.out" "$TMPROOT/4359.err"
  echo "$BOUNDED_RC" > "$TMPROOT/4359.rc.new"; mv "$TMPROOT/4359.rc.new" "$TMPROOT/4359.rc" ) &
_bg4359=$!
hang_wait '[ -s "$TMPROOT/4359.rc" ] || [ -e "$READY4359" ]' \
  || check "#4359 a push whose scanner is held reached that scanner, or answered" "neither came inside the hang ceiling"
if [ -e "$READY4359" ] && [ ! -e "$TMPROOT/4359.rc" ] && [ -e "$HOLD4359" ]; then
  check "#4359 a push whose scanner is still running waits for it, with no answer yet" ok
else
  check "#4359 a push whose scanner is still running waits for it, with no answer yet" "exit=$(cat "$TMPROOT/4359.rc" 2>/dev/null) said=$(head -c 600 "$TMPROOT/4359.err" 2>/dev/null)"
fi
note_held omicron; rm -f "$HOLD4359"
wait "$_bg4359" 2>/dev/null
[ "$(cat "$TMPROOT/4359.rc" 2>/dev/null)" = 0 ] \
  && check "#4359 and goes through once they finish clean, with no second push" ok \
  || check "#4359 and goes through once they finish clean, with no second push" "exit=$(cat "$TMPROOT/4359.rc" 2>/dev/null) out=$(_o4359="$(cat "$TMPROOT/4359.out" "$TMPROOT/4359.err" 2>/dev/null)"; printf '%s' "${_o4359:0:1200}")"
grep -q 'whole tree scan(s) passed before this push' "$TMPROOT/4359.out" 2>/dev/null \
  && check "#4359 saying what it scanned" ok \
  || check "#4359 saying what it scanned" "out=$(head -c 600 "$TMPROOT/4359.out" 2>/dev/null)"
[ "$(held_runs omicron)" = "1" ] && check "#4359 after one run of the scanner it waited for" ok \
  || check "#4359 after one run of the scanner it waited for" "omicron runs=$(held_runs omicron)"

R1881="$(mkrepo outoftime)"; HOLD1881="$TMPROOT/hold-1881"; : > "$HOLD1881"
add_scanner "$R1881" alpha 0; add_held_scanner "$R1881" omega "$HOLD1881" 0 alpha; commit_all "$R1881"
_t0="$(date +%s)"
o1881="$(budgetfire "$R1881" "git push")"; c1881=$?
_took=$(( $(date +%s) - _t0 ))
note_held omega
[ "$c1881" -eq 2 ] && check "#1881 a scanner still running when the gate's budget runs out blocks the push" ok \
  || check "#1881 a scanner still running when the gate's budget runs out blocks the push" "exit=$c1881 out=$o1881"
# The budget ended once omega was holding, no sooner than the floor this case sets, so the message
# names the time it really gave, never the budget it was set to (#2206, L11). Settings, not measured.
grep -q -E 'did not finish in ([2-9]|1[0-9]) seconds' <<< "$o1881" \
  && check "#1881 and says the scanners ran out of time, with the budget" ok \
  || check "#1881 and says the scanners ran out of time, with the budget" "out=$o1881"
grep -q '^PUSH BLOCKED: out of time, and not a finding\.' <<< "$o1881" \
  && check "#4359 and opens in the words for time that ran out, apart from a finding's" ok \
  || check "#4359 and opens in the words for time that ran out, apart from a finding's" "out=$o1881"
grep -q 'test-omega.sh' <<< "$o1881" && ! grep -q 'payload/hooks/test-alpha.sh' <<< "$o1881" \
  && check "#1881 and names the scanner that did not finish, not the one that passed" ok \
  || check "#1881 and names the scanner that did not finish, not the one that passed" "out=$o1881"
grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o1881" \
  && check "#1881 and does not call a scanner that never finished a failing one" "out=$o1881" \
  || check "#1881 and does not call a scanner that never finished a failing one" ok
grep -q 'still running in the background' <<< "$o1881" && grep -q 'push again once' <<< "$o1881" \
  && check "#1881 and says the scanner is still running in the background, and to push again once it finishes" ok \
  || check "#1881 and says the scanner is still running in the background, and to push again once it finishes" "out=$o1881"
# The file it names is where the scanner's own output went, read rather than believed (L1).
_outfile="$(awk '/output: / { sub(/^.*output: /, ""); print; exit }' <<< "$o1881")"
[ -n "$_outfile" ] && grep -q '^scanner omega started$' "$_outfile" 2>/dev/null \
  && check "#1881 and names the file the running scanner writes its output to" ok \
  || check "#1881 and names the file the running scanner writes its output to" "file=${_outfile:-none named} out=$o1881"
# The gate's whole output is read through a pipe, here a command substitution, which returns only
# when every process holding that pipe has closed it. The held scanner is still running and would
# hold it for up to 60 seconds, so returning in a few proves the left running scanner holds none of
# the hook's output (L235). 15 is a number set here, not measured.
[ "$_took" -lt 15 ] && check "#1881 and returns at its budget, the running scanner holding none of its output" ok \
  || check "#1881 and returns at its budget, the running scanner holding none of its output" "took ${_took}s"
_slowpid="$(cat "$TMPROOT/omega.pid" 2>/dev/null)"
_slowpg="$(ps -o pgid= -p "$_slowpid" 2>/dev/null | tr -d ' ')"
_mypg="$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')"
if [ -z "$_slowpid" ]; then
  check "#1881 and the scanner it left is still running, in a process group of its own" "the held scanner never recorded its process id"
elif kill -0 "$_slowpid" 2>/dev/null && [ -n "$_slowpg" ] && [ "$_slowpg" != "$_mypg" ]; then
  check "#1881 and the scanner it left is still running, in a process group of its own" ok
else
  check "#1881 and the scanner it left is still running, in a process group of its own" "pid=$_slowpid alive=$(kill -0 "$_slowpid" 2>/dev/null && echo yes || echo no) its group=${_slowpg:-none} this suite's=$_mypg"
fi

# A second push while it is still running is refused again, and does NOT start a second copy.
o1881r="$(budgetfire "$R1881" "git push")"; c1881r=$?
[ "$c1881r" -eq 2 ] && grep -q 'still running in the background' <<< "$o1881r" \
  && check "#1881 a push while the scanner still runs is refused again" ok \
  || check "#1881 a push while the scanner still runs is refused again" "exit=$c1881r out=$o1881r"
[ "$(held_runs omega)" = "1" ] && check "#1881 and does not start a second copy of the running scanner" ok \
  || check "#1881 and does not start a second copy of the running scanner" "omega runs=$(held_runs omega)"

# Once it has finished and passed, a push of the same tree counts that pass and goes through,
# without running it again. Counted by the runs the scanner records, not by the gate's words (L1).
rm -f "$HOLD1881"
held_gone omega || check "#1881 the held scanner finished once released" "it is still running"
o1881b="$(budgetfire "$R1881" "git push")"; c1881b=$?
[ "$c1881b" -eq 0 ] && check "#1881 a push after the scanner finished and passed in the background goes through" ok \
  || check "#1881 a push after the scanner finished and passed in the background goes through" "exit=$c1881b out=$o1881b"
[ "$(held_runs omega)" = "1" ] && grep -q '1 more were skipped' <<< "$o1881b" \
  && check "#1881 and counts the background pass rather than running it again, and skips the one that passed in time" ok \
  || check "#1881 and counts the background pass rather than running it again, and skips the one that passed in time" "omega runs=$(held_runs omega) out=$o1881b"
# And the pass it counted is remembered like any other, so the next push skips both.
o1881b2="$(budgetfire "$R1881" "git push")"; c1881b2=$?
[ "$c1881b2" -eq 0 ] && grep -q 'All 2 whole tree scan(s) had already passed' <<< "$o1881b2" && [ "$(held_runs omega)" = "1" ] \
  && check "#1881 and the background pass is remembered for the push after" ok \
  || check "#1881 and the background pass is remembered for the push after" "exit=$c1881b2 omega runs=$(held_runs omega) out=$o1881b2"

# Two pushes of the same tree AT ONCE, assume it runs twice: each looks for a run, and only one may
# start one. Both are refused, since the scanner is held, and it has run once.
R1881k="$(mkrepo bgtwice)"; HOLD1881k="$TMPROOT/hold-1881k"; : > "$HOLD1881k"
add_held_scanner "$R1881k" kappa "$HOLD1881k" 0; commit_all "$R1881k"
( budgetfire "$R1881k" "git push" > "$TMPROOT/twice-1.out"; echo $? > "$TMPROOT/twice-1.rc" ) &
_tw1=$!
( budgetfire "$R1881k" "git push" > "$TMPROOT/twice-2.out"; echo $? > "$TMPROOT/twice-2.rc" ) &
_tw2=$!
wait "$_tw1" "$_tw2"
note_held kappa
# On a failure each push's own account of kappa is shown, so a second copy names the path that
# started it (no key, stopped, or left running) rather than only a count (L177).
[ "$(cat "$TMPROOT/twice-1.rc" 2>/dev/null)" = "2" ] && [ "$(cat "$TMPROOT/twice-2.rc" 2>/dev/null)" = "2" ] && [ "$(held_runs kappa)" = "1" ] \
  && check "#1881 two pushes of one tree at once start the scanner once" ok \
  || check "#1881 two pushes of one tree at once start the scanner once" "exits=$(cat "$TMPROOT/twice-1.rc" "$TMPROOT/twice-2.rc" 2>/dev/null | tr '\n' ',') kappa runs=$(held_runs kappa); push 1: $(grep -m1 -e 'test-kappa' -e 'were stopped' -e 'still running' "$TMPROOT/twice-1.out" 2>/dev/null); push 2: $(grep -m1 -e 'test-kappa' -e 'were stopped' -e 'still running' "$TMPROOT/twice-2.out" 2>/dev/null)"
rm -f "$HOLD1881k"

# A run seen in the instant its process is still becoming the run: on Linux a process inside execve
# shows an EMPTY command line for that instant, and the check that a recorded pid is really this
# run reads the command line. The first push started a run and published its pid; a second push
# looking in that instant judged it gone and started a second copy, which is how the case above
# failed on Linux CI on 2026-10-29 (run 40877048627) while passing on this Mac. A stand in for ps
# that shows no command line plays that instant on any system, so the second push is made to look
# in it every time. A run started moments ago is never a recycled process id, so it must be adopted.
FAKEPS="$TMPROOT/fakeps"; mkdir -p "$FAKEPS"
_realps="$(command -v ps)"
cat > "$FAKEPS/ps" <<EOF
#!/usr/bin/env bash
case " \$* " in *" command= "*) exit 0 ;; esac
exec "$_realps" "\$@"
EOF
chmod +x "$FAKEPS/ps"
R1881x="$(mkrepo bgexec)"; HOLD1881x="$TMPROOT/hold-1881x"; : > "$HOLD1881x"
add_held_scanner "$R1881x" chi "$HOLD1881x" 0; commit_all "$R1881x"
budgetfire "$R1881x" "git push" >/dev/null
note_held chi
o1881x="$(PATH="$FAKEPS:$PATH" budgetfire "$R1881x" "git push")"; c1881x=$?
note_held chi
[ "$c1881x" -eq 2 ] && [ "$(held_runs chi)" = "1" ] && grep -q 'still running in the background' <<< "$o1881x" \
  && check "#1881 a run whose command line cannot be read yet, started moments ago, is adopted rather than started twice" ok \
  || check "#1881 a run whose command line cannot be read yet, started moments ago, is adopted rather than started twice" "exit=$c1881x chi runs=$(held_runs chi) out=$o1881x"
rm -f "$HOLD1881x"

# The other direction: a run folder from long ago whose recorded process id now belongs to a
# stranger is NOT that run. It is neither adopted nor stopped: a new run is started and the
# stranger is left alone (L1011).
R1881y="$(mkrepo bgstranger)"; HOLD1881y="$TMPROOT/hold-1881y"; : > "$HOLD1881y"
add_held_scanner "$R1881y" upsilon "$HOLD1881y" 0; commit_all "$R1881y"
o1881y="$(budgetfire "$R1881y" "git push")"
note_held upsilon
_ydir="$(awk '/output: / { sub(/^.*output: /, ""); sub(/\/out$/, ""); print; exit }' <<< "$o1881y")"
# The run's whole process group, so the process that records its exit code dies with the scanner
# and cannot write one after the folder is set up below.
_yleader="$(cat "$_ydir/pid" 2>/dev/null)"
[ -n "$_yleader" ] && kill -9 -- "-$_yleader" 2>/dev/null
held_gone upsilon
hang_wait '! kill -0 "${_yleader:-0}" 2>/dev/null'
# A stranger in a process group of its own, as a recycled id that is a group leader would be.
# Started by a subshell that ends at once and writes nowhere, its pid recorded, so it is never this
# suite's child: its thirty seconds running out while a check was printing would cut the line short
# on bash 3.2 (L1035, #2040). It is nobody's here, which is what a stranger is.
( perl -e 'setpgrp(0, 0); exec "sleep", "30"' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$TMPROOT/stranger.pid" ) </dev/null >/dev/null 2>&1
_stranger="$(cat "$TMPROOT/stranger.pid" 2>/dev/null)"
printf '%s' "$_stranger" > "$_ydir/pid"
rm -f "$_ydir/rc"
printf '%s\n' "$(( $(date +%s) - 3600 ))" > "$_ydir/started"
# The run killed above never released, so its holding file is still there; this push must wait for
# the new run to hold (#2206).
rm -f "$(budget_ready "$R1881y")"
o1881y2="$(budgetfire "$R1881y" "git push")"; c1881y2=$?
note_held upsilon
if [ -z "$_ydir" ]; then
  check "#1881 an old run folder whose process id now belongs to a stranger is not adopted, and the stranger is left alone" "the first push named no output file: $o1881y"
elif kill -0 "$_stranger" 2>/dev/null && [ "$(held_runs upsilon)" = "2" ] && [ "$c1881y2" -eq 2 ]; then
  check "#1881 an old run folder whose process id now belongs to a stranger is not adopted, and the stranger is left alone" ok
else
  check "#1881 an old run folder whose process id now belongs to a stranger is not adopted, and the stranger is left alone" "stranger alive=$(kill -0 "$_stranger" 2>/dev/null && echo yes || echo no) upsilon runs=$(held_runs upsilon) exit=$c1881y2"
fi
kill -9 "$_stranger" 2>/dev/null
rm -f "$HOLD1881y"

# --- the lock itself, lib/pid-lock.sh, which this gate and claude-sync share (PR #1897). Each
#     check runs it in a process of its own, so its pid file is that process's. A lock left by a
#     holder that has died is taken over; one whose holder is alive is not, and the wait gives up at
#     its deadline rather than going ahead.
PLDIR="$TMPROOT/pidlock"; mkdir -p "$PLDIR"
perl -e 'exit 0' & _deadpid=$!; wait "$_deadpid"
printf '%s\n' "$_deadpid" > "$PLDIR/dead.lock"
bash -c '. "$1/lib/pid-lock.sh" && take_pid_lock "$2" 3' _ "$DIR" "$PLDIR/dead.lock"; _plrc=$?
[ "$_plrc" -eq 0 ] && [ "$(cat "$PLDIR/dead.lock" 2>/dev/null)" != "$_deadpid" ] && [ ! -e "$PLDIR/dead.lock.break" ] \
  && check "#1897 pid-lock.sh takes over a lock whose holder has died" ok \
  || check "#1897 pid-lock.sh takes over a lock whose holder has died" "rc=$_plrc lock holds $(cat "$PLDIR/dead.lock" 2>/dev/null)"
printf '%s\n' "$$" > "$PLDIR/live.lock"
_t0="$(date +%s)"
bash -c '. "$1/lib/pid-lock.sh" && take_pid_lock "$2" 1' _ "$DIR" "$PLDIR/live.lock"; _plrc=$?
_took=$(( $(date +%s) - _t0 ))
[ "$_plrc" -eq 1 ] && [ "$(cat "$PLDIR/live.lock" 2>/dev/null)" = "$$" ] && [ "$_took" -lt 15 ] \
  && check "#1897 pid-lock.sh leaves a live holder's lock alone and gives up at its deadline" ok \
  || check "#1897 pid-lock.sh leaves a live holder's lock alone and gives up at its deadline" "rc=$_plrc took ${_took}s lock holds $(cat "$PLDIR/live.lock" 2>/dev/null)"

# A run left in the background that FAILS is reported as a failure by the next push, from its own
# result, and is not run again to find that out. The push after that runs it afresh, because only a
# pass is ever remembered.
R1881f="$(mkrepo bgfail)"; HOLD1881f="$TMPROOT/hold-1881f"; : > "$HOLD1881f"
add_held_scanner "$R1881f" sigma "$HOLD1881f" 1; commit_all "$R1881f"
o1881f="$(budgetfire "$R1881f" "git push")"; c1881f=$?
note_held sigma
rm -f "$HOLD1881f"
held_gone sigma || check "#1881 the failing held scanner finished once released" "it is still running"
o1881f2="$(budgetfire "$R1881f" "git push")"; c1881f2=$?
[ "$c1881f" -eq 2 ] && [ "$c1881f2" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o1881f2" \
  && grep -q 'test-sigma.sh' <<< "$o1881f2" && grep -q 'scanner sigma finished' <<< "$o1881f2" && [ "$(held_runs sigma)" = "1" ] \
  && check "#1881 a scanner that failed in the background is reported as failing, from its own run" ok \
  || check "#1881 a scanner that failed in the background is reported as failing, from its own run" "exits=$c1881f,$c1881f2 sigma runs=$(held_runs sigma) out=$o1881f2"
o1881f3="$(budgetfire "$R1881f" "git push")"; c1881f3=$?
[ "$c1881f3" -eq 2 ] && [ "$(held_runs sigma)" = "2" ] \
  && check "#1881 and the push after that runs it afresh, since a failure is never remembered" ok \
  || check "#1881 and the push after that runs it afresh, since a failure is never remembered" "exit=$c1881f3 sigma runs=$(held_runs sigma) out=$o1881f3"

# A pass made in the background and read by a push in which ANOTHER scanner failed is not
# remembered, by the gate's standing rule that a blocked push lets no sibling be skipped (#1146),
# so the push after that runs it again. Pinned here so that rule is a decision, not a side effect.
R1881s="$(mkrepo bgsibling)"; HOLD1881s="$TMPROOT/hold-1881s"; : > "$HOLD1881s"
add_scanner "$R1881s" gamma 1; add_held_scanner "$R1881s" rho "$HOLD1881s" 0 gamma; commit_all "$R1881s"
budgetfire "$R1881s" "git push" >/dev/null
note_held rho
rm -f "$HOLD1881s"
held_gone rho || check "#1881 the sibling case's held scanner finished once released" "it is still running"
o1881s2="$(budgetfire "$R1881s" "git push")"; c1881s2=$?
_rho_after_read="$(held_runs rho)"
o1881s3="$(budgetfire "$R1881s" "git push")"; c1881s3=$?
[ "$c1881s2" -eq 2 ] && [ "$c1881s3" -eq 2 ] && [ "$_rho_after_read" = "1" ] && [ "$(held_runs rho)" = "2" ] \
  && check "#1881 a background pass read beside a failing scanner is not remembered, so the next push runs it again" ok \
  || check "#1881 a background pass read beside a failing scanner is not remembered, so the next push runs it again" "exits=$c1881s2,$c1881s3 rho runs=$_rho_after_read then $(held_runs rho)"

# A run left in the background for a tree the checkout has since moved past is stopped, and a new
# one started for the tree now being pushed: its verdict would be about files this push does not
# carry.
R1881t="$(mkrepo bgtree)"; HOLD1881t="$TMPROOT/hold-1881t"; : > "$HOLD1881t"
add_held_scanner "$R1881t" tau "$HOLD1881t" 0; commit_all "$R1881t"
o1881t="$(budgetfire "$R1881t" "git push")"; c1881t=$?
note_held tau
_taupid1="$(cat "$TMPROOT/tau.pid" 2>/dev/null)"
echo "a change" > "$R1881t/changed.txt"; commit_all "$R1881t"
# The old run is still holding, and is stopped rather than released, so its holding file would end
# this push's budget before the new run starts (#2206).
rm -f "$(budget_ready "$R1881t")"
o1881t2="$(budgetfire "$R1881t" "git push")"; c1881t2=$?
note_held tau
_taupid2="$(cat "$TMPROOT/tau.pid" 2>/dev/null)"
if [ -n "$_taupid1" ] && kill -0 "$_taupid1" 2>/dev/null; then
  check "#1881 a changed tree stops the run left for the old one" "the old run $_taupid1 is still alive"
else
  check "#1881 a changed tree stops the run left for the old one" ok
fi
[ "$c1881t2" -eq 2 ] && [ "$(held_runs tau)" = "2" ] && [ -n "$_taupid2" ] && [ "$_taupid2" != "$_taupid1" ] \
  && kill -0 "$_taupid2" 2>/dev/null && grep -q 'still running in the background' <<< "$o1881t2" \
  && check "#1881 and starts one for the new tree, refusing until it finishes" ok \
  || check "#1881 and starts one for the new tree, refusing until it finishes" "exit=$c1881t2 tau runs=$(held_runs tau) pids=$_taupid1,$_taupid2 out=$o1881t2"
rm -f "$HOLD1881t"

# A scanner that finished and FAILED inside the budget is still reported as failing, with the one
# that ran out of time named beside it, since a finding outranks a missing verdict.
R1881c="$(mkrepo outoftimefail)"; HOLD1881c="$TMPROOT/hold-1881c"; : > "$HOLD1881c"
add_scanner "$R1881c" gamma 1; add_held_scanner "$R1881c" psi "$HOLD1881c" 0 gamma; commit_all "$R1881c"
o1881c="$(budgetfire "$R1881c" "git push")"; c1881c=$?
note_held psi; rm -f "$HOLD1881c"
[ "$c1881c" -eq 2 ] && grep -q 'a scanner that reads the WHOLE repository fails' <<< "$o1881c" \
  && grep -q 'test-gamma.sh' <<< "$o1881c" && grep -q 'test-psi.sh' <<< "$o1881c" \
  && grep -q -E 'did not finish in ([2-9]|1[0-9]) seconds' <<< "$o1881c" \
  && check "#1881 a failure inside the budget is reported as one, with the scanner that ran out of time named too" ok \
  || check "#1881 a failure inside the budget is reported as one, with the scanner that ran out of time named too" "exit=$c1881c out=$o1881c"

# The same budget with scanners that are fast lets the push through: the budget is not a refusal
# of every push (the control for the cases above).
R1881d="$(mkrepo intime)"; add_scanner "$R1881d" alpha 0; add_scanner "$R1881d" beta 0; commit_all "$R1881d"
o1881d="$(budgetfire "$R1881d" "git push")"; c1881d=$?
[ "$c1881d" -eq 0 ] && check "#1881 fast scanners inside the same budget let the push through" ok \
  || check "#1881 fast scanners inside the same budget let the push through" "exit=$c1881d out=$o1881d"

# A budget that is not a whole number of seconds is refused as unreadable and the default used,
# never read as zero, which would refuse every push, or as no budget, which would be the defect.
R1881e="$(mkrepo badbudget)"; add_scanner "$R1881e" alpha 0; commit_all "$R1881e"
o1881e="$(SCANNERS_STATE_DIR="$BUDGETSTATE" SCANNERS_BUDGET_SECONDS=soon fire "$R1881e" "git push")"; c1881e=$?
[ "$c1881e" -eq 0 ] && check "#1881 an unreadable budget falls back to the default rather than refusing every push" ok \
  || check "#1881 an unreadable budget falls back to the default rather than refusing every push" "exit=$c1881e out=$o1881e"
# (The default budget against the timeout the registration declares is read from the checkout's
# hooks block, so it is one of the checkout_parts near the top, claude-config#2232.)

# --- the gate's watchdog is gone when its scanners finish, even when it could not act on a plain
#     kill (claude-config#1889). The watchdog is started in the background and, on a push whose
#     scanners finish in time, stopped straight after. A plain kill sent before the background job
#     has finished starting is caught by the handler the gate's EXIT trap installs, and is lost when
#     the job becomes perl (L240). Measured 2026-10-29 with a bare loop of that shape: 1 in 40
#     starts under the Mac's bash 3.2 and 2 in 80 under bash 5.3 outlived the kill. On Linux CI two
#     runs of this suite were cancelled with a gate and its watchdog both still alive and all of
#     that gate's scanners gone, which is the state this race leaves: the gate waits for the
#     watchdog to sleep out the whole budget, so the push takes its full budget and still passes.
#
#     A race cannot be hit on demand, so the case below makes the plain kill fail EVERY time: the
#     gate runs with the termination signal ignored, which its watchdog inherits. Only a kill that
#     cannot be caught or ignored ends it, so the gate must return in about a second rather than at
#     its budget, and a gate that relies on the plain kill is stopped by the call deadline instead.
R1889="$(mkrepo watchdogkill)"; add_scanner "$R1889" alpha 0; commit_all "$R1889"
_t0="$(date +%s)"
o1889="$( trap '' TERM
          SCANNERS_STATE_DIR="$TMPROOT/watchdog-state" SCANNERS_BUDGET_SECONDS=100 FIRE_DEADLINE=20 \
            fire "$R1889" "git push")"; c1889=$?
_took=$(( $(date +%s) - _t0 ))
# Well under the call deadline of 20, which is itself well under the budget of 100: a gate that
# waited for its watchdog is cut off at 20 and exits 124.
[ "$c1889" -eq 0 ] && [ "$_took" -lt 15 ] \
  && check "#1889 the gate stops its watchdog with a kill that cannot be lost, and returns at once" ok \
  || check "#1889 the gate stops its watchdog with a kill that cannot be lost, and returns at once" "exit=$c1889 took ${_took}s out=$o1889"

# --- the call deadline itself, seen to fire (L1). A stand in for the gate ignores the termination
#     signal and waits on a child of its own, which is the shape of a hang the deadline exists for.
#     It must come back at the deadline with exit 124 and the line that names it, and leave
#     neither the stand in nor its child running. Its record goes to a log of its own, so the
#     check at the end, which reads the real log, is not tripped by this deliberate hang.
HANGHOOKS="$TMPROOT/hanghooks"; mkdir -p "$HANGHOOKS"
cat > "$HANGHOOKS/scanners-before-push.sh" <<EOF
#!/usr/bin/env bash
trap '' TERM
echo \$\$ > "$TMPROOT/hang.pid"
sleep 30 &
echo \$! > "$TMPROOT/hang-child.pid"
wait
EOF
chmod +x "$HANGHOOKS/scanners-before-push.sh"
_t0="$(date +%s)"
oHang="$(H="$HANGHOOKS/scanners-before-push.sh" FIRE_DEADLINE=2 FIRE_DEADLINE_LOG="$TMPROOT/selftest-deadlines" \
         fire "$R1889" "git push")"; cHang=$?
_took=$(( $(date +%s) - _t0 ))
[ "$cHang" -eq 124 ] && grep -q 'FIRE-DEADLINE: the gate did not return within 2 seconds' <<< "$oHang" && [ "$_took" -lt 15 ] \
  && check "#1889 a gate call that hangs is stopped at its own deadline and says so" ok \
  || check "#1889 a gate call that hangs is stopped at its own deadline and says so" "exit=$cHang took ${_took}s out=$oHang"
grep -q '^watchdogkill: git push$' "$TMPROOT/selftest-deadlines" 2>/dev/null \
  && check "#1889 and the call is recorded by fixture and command, for the check at the end" ok \
  || check "#1889 and the call is recorded by fixture and command, for the check at the end" "log=$(cat "$TMPROOT/selftest-deadlines" 2>/dev/null)"
_hangpid="$(cat "$TMPROOT/hang.pid" 2>/dev/null)"; _hangchild="$(cat "$TMPROOT/hang-child.pid" 2>/dev/null)"
if [ -z "$_hangpid" ] || [ -z "$_hangchild" ]; then
  check "#1889 and nothing the hung call started is still running" "the stand in never recorded its process ids"
elif kill -0 "$_hangpid" 2>/dev/null || kill -0 "$_hangchild" 2>/dev/null; then
  check "#1889 and nothing the hung call started is still running" "still alive: stand in $_hangpid or its child $_hangchild"
  kill -9 "$_hangpid" "$_hangchild" 2>/dev/null
else
  check "#1889 and nothing the hung call started is still running" ok
fi

# --- THE GATE STOPS ITSELF, WHATEVER IT WAS DOING, BEFORE CLAUDE CODE'S LIMIT (claude-config#3357).
#     On 2026-11-20, at load averages of 110 to 160, pushes were refused with only Claude Code's
#     "[command hook 23]: timed out; blocking because onFailure is "block"" (hook 23 is this gate,
#     counted as Claude Code 2.1.330 counts them), so the gate's own words never reached anyone. Its
#     budget bounded only the wait on its scanners; every step before that wait (the commit message
#     check and its live list, the listings, the key, a five second lock per scanner) and after it
#     ran unbounded. Here a stand in for shasum never returns, so the gate hangs while working out
#     its key, before any scanner starts, and FIRE_DEADLINE plays Claude Code's registered timeout:
#     the gate must refuse in its own words well before it, and leave nothing it started running.
SLOWBIN="$TMPROOT/slowbin"; mkdir -p "$SLOWBIN"
cat > "$SLOWBIN/shasum" <<EOF
#!/usr/bin/env bash
echo \$\$ >> "$TMPROOT/slowshim.pids"
sleep 120
EOF
chmod +x "$SLOWBIN/shasum"
R3357="$(mkrepo hardstop)"; add_scanner "$R3357" alpha 0; commit_all "$R3357"
_t0="$(date +%s)"
o3357="$(PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS=2 \
          SCANNERS_STOP_GRACE_SECONDS=2 FIRE_DEADLINE=40 FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
          fire "$R3357" "git push")"; c3357=$?
_took3357=$(( $(date +%s) - _t0 ))
echo "MEASURED #3357: a gate stuck working out its key, with a stop at 4 seconds, returned in ${_took3357}s (exit $c3357)"
[ "$c3357" -eq 2 ] && [ "$_took3357" -lt 30 ] \
  && check "#3357 a gate stuck before its scanners refuses in its own words before the registered timeout" ok \
  || check "#3357 a gate stuck before its scanners refuses in its own words before the registered timeout" "exit=$c3357 took ${_took3357}s out=$o3357"
grep -q 'PUSH BLOCKED' <<< "$o3357" && grep -q 'not scanned' <<< "$o3357" \
  && check "#3357 and says the push was not scanned, so nothing went out unscanned" ok \
  || check "#3357 and says the push was not scanned, so nothing went out unscanned" "out=$o3357"
grep -q '^PUSH BLOCKED: out of time, and not a finding\. The whole tree scanners gate stopped itself' <<< "$o3357" \
  && check "#4359 and opens in the words for time that ran out, apart from a finding's" ok \
  || check "#4359 and opens in the words for time that ran out, apart from a finding's" "out=$o3357"
grep -q 'working out what the scanners will read' <<< "$o3357" \
  && check "#3357 and names what it was doing when it stopped" ok \
  || check "#3357 and names what it was doing when it stopped" "out=$o3357"
grep -q 'Send the same push again' <<< "$o3357" \
  && check "#3357 and says the remedy is to send the same push again" ok \
  || check "#3357 and says the remedy is to send the same push again" "out=$o3357"
# With a key, a scanner already started is left going for the next push to count, and the stop says
# so; the case for a run WITHOUT a key, further down, checks this same sentence is then absent.
grep -q 'goes on in the background' <<< "$o3357" \
  && check "#3357 and, with a key, that a scanner it started goes on for the next push to count" ok \
  || check "#3357 and, with a key, that a scanner it started goes on for the next push to count" "out=$o3357"
_alive3357=""
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do
  [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null && { _alive3357="$_alive3357 $_p"; kill -9 "$_p" 2>/dev/null; }
done <<PIDS
$_pids3357
PIDS
[ -s "$TMPROOT/slowshim.pids" ] && [ -z "$_alive3357" ] \
  && check "#3357 and nothing it started before its scanners is left running" ok \
  || check "#3357 and nothing it started before its scanners is left running" "recorded: $(tr '\n' ' ' < "$TMPROOT/slowshim.pids" 2>/dev/null) still alive:${_alive3357:- none}"

# --- THE TIME BEFORE THE GATE'S CLOCK, said (claude-config#3357, open question 1). Claude Code's
#     limit runs from before it starts the hook's shell; the gate's clock starts at its first
#     line. Here the shell's start is held back three seconds by a BASH_ENV file that sleeps once,
#     the first time any bash reads it, which is the gate's own start, and the gate then hangs as
#     above. Its stop must say how long its clock started after its process did, so the next time
#     this happens on a loaded Mac the start up is measured rather than guessed at.
cat > "$TMPROOT/slowstart.sh" <<EOF
mkdir "$TMPROOT/slowstart.once" 2>/dev/null && sleep 3
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3357s="$(BASH_ENV="$TMPROOT/slowstart.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=2 SCANNERS_STOP_GRACE_SECONDS=2 FIRE_DEADLINE=40 \
           FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" fire "$R3357" "git push")"; c3357s=$?
_took3357s=$(( $(date +%s) - _t0 ))
echo "MEASURED #3357: with its start held 3 seconds, the gate returned in ${_took3357s}s (exit $c3357s)"
_lag3357="$(sed -n 's/.*[Ii]ts clock started \([0-9][0-9]*\) seconds after its process did.*/\1/p' <<< "$o3357s")"
_lag3357="${_lag3357%%$'\n'*}"
# And the refusal is the gate's words only: bash's own report of the run it stopped ("Killed: 9" and
# a line of source) reached it on 2026-11-20's first green run of this case.
grep -q 'Killed' <<< "$o3357$o3357s" \
  && check "#3357 the stop's refusal carries no shell report of the run it stopped" "out=$o3357s" \
  || check "#3357 the stop's refusal carries no shell report of the run it stopped" ok
[ "$c3357s" -eq 2 ] && [ -n "$_lag3357" ] && [ "$_lag3357" -ge 2 ] \
  && check "#3357 a held start up is measured and said in the stop" ok \
  || check "#3357 a held start up is measured and said in the stop" "exit=$c3357s took ${_took3357s}s lag=${_lag3357:-unsaid} out=$o3357s"
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS

# --- WHAT A GATE KILLED AT ITS CALL DEADLINE LEFT BEHIND, printed (claude-config#3333, L177). On
#     2026-11-21 the case further down for a run without a key ended at its 50 second call deadline
#     on GitHub's runner with nothing printed, and passed when run again, so nothing said where the
#     gate had been for the 27 seconds past its stop. A gate that ends by itself removes its own
#     folder; one killed from outside leaves it, holding what its supervising process was doing,
#     what its run was doing, and the run's output and errors so far. gate_left prints that folder,
#     for a call given a temporary folder of its own, so the next such failure names the step.
gate_left(){   # $1 = the TMPDIR the call was given -> what the gate's leftover folder holds, on one line
  local d f any=""
  for d in "$1"/scanners-gate.*; do
    [ -d "$d" ] || continue
    any=1
    for f in supervisor phase age out err; do
      if [ -f "$d/$f" ]; then printf ' [%s: %s]' "$f" "$(head -c 1500 "$d/$f" | tr '\n' '|')"
      else printf ' [%s: no such file]' "$f"; fi
    done
  done
  [ -n "$any" ] || printf ' [the gate left no folder, so it ended by itself and removed it]'
}
# It is seen to print further down, once the stand in for perl that makes a gate's pid known exists.

# --- A STOP SIGNAL THE GATE HANDLES BEFORE IT IS WAITING FOR IT is not the only one it gets
#     (claude-config#3333). The timer told the gate to stop with one signal. A signal bash handles
#     before `wait` has begun does not end that wait: measured on 2026-11-21 under bash 3.2, a wait
#     begun one second after the signal ran for the whole life of what it waited on. So a gate that
#     reached its wait after its stop time waited on its run with no stop at all, which is the hang
#     the stop exists to end. Staged with no setting in the gate: a BASH_ENV file gives the gate's
#     own shell, the first bash to read it, a function named wait that removes itself, sleeps three
#     seconds, and then calls wait, which is by then the real one. (Never `builtin wait`: measured
#     the same day, a wait reached through `builtin` is one no trapped signal ends at all, so it
#     would hold a gate that stops correctly.) The stop is at 2 seconds on a clock of whole seconds,
#     so its signal comes under 3 seconds after the gate's clock started, which is before that sleep
#     can end: it is always handled before the real wait begins. The run hangs on the stand in
#     shasum as above. The gate must still refuse in its own words; one that waits on is ended by
#     FIRE_DEADLINE.
cat > "$TMPROOT/earlysignal.sh" <<EOF
mkdir "$TMPROOT/earlysignal.once" 2>/dev/null && wait(){ unset -f wait; sleep 3; wait "\$@"; }
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3333e="$(BASH_ENV="$TMPROOT/earlysignal.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=1 SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE=40 \
           FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" fire "$R3357" "git push")"; c3333e=$?
_took3333e=$(( $(date +%s) - _t0 ))
echo "MEASURED #3333: with its stop signal handled before its wait began, the gate returned in ${_took3333e}s (exit $c3333e)"
[ -d "$TMPROOT/earlysignal.once" ] && [ "$c3333e" -eq 2 ] && grep -q 'PUSH BLOCKED' <<< "$o3333e" && grep -q 'not scanned' <<< "$o3333e" \
  && check "#3333 a stop signal handled before the gate's wait began still stops the gate, in its own words" ok \
  || check "#3333 a stop signal handled before the gate's wait began still stops the gate, in its own words" "exit=$c3333e took ${_took3333e}s out=$o3333e"
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS

# --- THE TIMER'S END IS NEVER IN THE REFUSAL, however late it comes (claude-config#3333). The stop
#     kills the timer and the run, and bash reports a child it finds killed ("Killed: 9", with a
#     line of source) on its own standard error at the next command it waits for, unless that child
#     was waited on with standard error closed. A stop that waited on the run alone left a timer
#     that was slow to die to be reported in the refusal itself: seen on 2026-11-21 on this Mac at a
#     load average above 100, where the check above for a shell report failed with the timer's line
#     in the refusal, once in 6 runs. Staged with no setting in the gate: a BASH_ENV file gives the
#     gate's own shell, the first bash to read it, a function named kill that hands the first
#     kill -9 it is asked for, which is the timer's, to a process that holds it back for as long as
#     the gate is still there, up to 3 seconds (a setting, not measured), and records which it was:
#     "waited" when the gate was still there at the end, "left" when the gate had gone on and ended
#     with its timer alive. A gate that waits for its timer is still there at the end whatever the
#     machine's load; load can only make a gate that does not wait look as if it did.
cat > "$TMPROOT/latekill.sh" <<EOF
mkdir "$TMPROOT/latekill.once" 2>/dev/null && kill(){
  if [ "\$1" = -9 ] && [ ! -e "$TMPROOT/latekill.asked" ]; then
    : > "$TMPROOT/latekill.asked"
    ( n=0; while builtin kill -0 "\$\$" 2>/dev/null && [ "\$n" -lt 30 ]; do sleep 0.1; n=\$((n + 1)); done
      if builtin kill -0 "\$\$" 2>/dev/null; then echo waited; else echo left; fi > "$TMPROOT/latekill.verdict"
      builtin kill -9 "\$2" ) </dev/null >/dev/null 2>&1 &
  else
    builtin kill "\$@"
  fi
}
EOF
: > "$TMPROOT/slowshim.pids"
_t0="$(date +%s)"
o3333k="$(BASH_ENV="$TMPROOT/latekill.sh" PATH="$SLOWBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" \
           SCANNERS_BUDGET_SECONDS=1 SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE=40 \
           FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" fire "$R3357" "git push")"; c3333k=$?
_took3333k=$(( $(date +%s) - _t0 ))
echo "MEASURED #3333: with the end of its timer held back, the gate returned in ${_took3333k}s (exit $c3333k)"
[ -e "$TMPROOT/latekill.asked" ] && hang_wait '[ -s "$TMPROOT/latekill.verdict" ]'
_v3333k="$(cat "$TMPROOT/latekill.verdict" 2>/dev/null)"
[ "$c3333k" -eq 2 ] && [ "$_v3333k" = waited ] && grep -q 'PUSH BLOCKED' <<< "$o3333k" && ! grep -q 'Killed' <<< "$o3333k" \
  && check "#3333 a stopped gate waits for its timer to be gone before it refuses, so the timer's end is never in the refusal" ok \
  || check "#3333 a stopped gate waits for its timer to be gone before it refuses, so the timer's end is never in the refusal" "exit=$c3333k took ${_took3333k}s the held kill recorded: ${_v3333k:-nothing, so the gate never asked for its timer to be killed} out=$o3333k"
_pids3357="$(cat "$TMPROOT/slowshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS

# --- A STOP THAT COMES BEFORE THE RUN HAS BECOME A PROCESS GROUP OF ITS OWN still ends the run
#     (claude-config#3333). The run is started by a perl that makes itself a group and then becomes
#     the run, and the stop killed that group and nothing else. Until perl has made the group there
#     is none to kill: the kill fails, and the gate then waited for the run to end by itself and
#     passed on its exit code as the verdict. Measured 2026-11-21 under bash 3.2 with a run that
#     never made a group: the kill failed, the wait ran the run's whole 6 seconds and gave 0. Staged
#     by a stand in for perl that, asked to start the run, records its pid and the gate's and sleeps
#     in the gate's own group, and is the real perl for every other call. The call deadline's own
#     perl is one of those, which is why the stand in matches the whole of the run's script and
#     nothing shorter; the check below fails if it never matched. The stand in sleeps for twice the
#     ceiling of hang_wait, so the wait for the run to be gone ends at once for a run the gate
#     stopped and runs out for one nobody stopped, whatever that ceiling is set to.
PERLBIN="$TMPROOT/perlbin"; mkdir -p "$PERLBIN"
REALPERL="$(command -v perl)"
cat > "$PERLBIN/perl" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -e ] && [ "\$2" = 'setpgrp(0, 0); exec @ARGV or exit 127' ]; then
  echo \$\$ >> "$TMPROOT/nogroup.pids"
  echo \$PPID > "$TMPROOT/nogroup.gate"
  exec sleep $(( HANG_S * 2 ))
fi
exec "$REALPERL" "\$@"
EOF
chmod +x "$PERLBIN/perl"
_t0="$(date +%s)"
o3333g="$(PATH="$PERLBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS=1 \
           SCANNERS_STOP_GRACE_SECONDS=1 FIRE_DEADLINE=40 FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
           fire "$R3357" "git push")"; c3333g=$?
_took3333g=$(( $(date +%s) - _t0 ))
echo "MEASURED #3333: with a run that had not become a group of its own, the gate returned in ${_took3333g}s (exit $c3333g)"
_pid3333g="$(sed -n 1p "$TMPROOT/nogroup.pids" 2>/dev/null)"
if [ "$c3333g" -eq 2 ] && grep -q 'PUSH BLOCKED' <<< "$o3333g" && [ -n "$_pid3333g" ] \
   && hang_wait '! kill -0 "$_pid3333g" 2>/dev/null'; then
  check "#3333 a stop that comes before the run is a group of its own still ends the run and refuses" ok
else
  check "#3333 a stop that comes before the run is a group of its own still ends the run and refuses" "exit=$c3333g took ${_took3333g}s run pid=${_pid3333g:-none recorded, so the stand in never matched} out=$o3333g"
fi
[ -n "$_pid3333g" ] && kill -9 "$_pid3333g" 2>/dev/null
# The same before a polite stop of the gate itself, which ends the run with it: the gate is fired
# in the background, told to end once its run has started, and the run must be gone. It is told
# only once it says it is waiting for its run (the record it leaves in a temporary folder of its
# own), since a gate told to end in the instant between starting its run and noting the run's pid
# has no pid to end. A gate that never says so runs to its call deadline, which ends the wait and
# fails the check on the exit code, and is then not signalled at all, its pid being nobody's.
gate_in_background(){   # $1 = a name for its files  $2 = the log its deadline goes to  [$3 = the folder of another stand in for perl, which records the same two files] -> starts a gate behind the stand in for perl
  : > "$TMPROOT/nogroup.pids"; rm -f "$TMPROOT/nogroup.gate" "$TMPROOT/$1.rc"
  mkdir -p "$TMPROOT/$1.tmp"
  ( TMPDIR="$TMPROOT/$1.tmp" PATH="${3:-$PERLBIN}:$PATH" SCANNERS_STATE_DIR="$TMPROOT/hardstop-state" SCANNERS_BUDGET_SECONDS=100 \
      FIRE_DEADLINE=40 FIRE_DEADLINE_LOG="$2" fire "$R3357" "git push" > "$TMPROOT/$1.out" 2>&1
    echo $? > "$TMPROOT/$1.rc" ) &
  _bg3333=$!
  _name3333="$1"
  # The gate says it is waiting as soon as it has started its run, which can be before the stand in
  # has recorded the run's pid and the gate's, so the wait is for all three (seen on 2026-11-21 with
  # the stand in held back 2 seconds: the gate was never told to end and ran to its call deadline).
  hang_wait '[ -s "$TMPROOT/$_name3333.rc" ] || { [ -s "$TMPROOT/nogroup.gate" ] && [ -s "$TMPROOT/nogroup.pids" ] && grep -q "waiting for its run" "$TMPROOT/$_name3333.tmp"/scanners-gate.*/supervisor 2>/dev/null; }'
  _gate3333="$(cat "$TMPROOT/nogroup.gate" 2>/dev/null)"; _run3333="$(sed -n 1p "$TMPROOT/nogroup.pids" 2>/dev/null)"
}
gate_in_background nogroup-term "$TMPROOT/hardstop-deadlines"
[ -s "$TMPROOT/nogroup-term.rc" ] || { [ -n "$_gate3333" ] && kill -TERM "$_gate3333" 2>/dev/null; }
wait "$_bg3333" 2>/dev/null
_pid3333t="$_run3333"
if [ "$(cat "$TMPROOT/nogroup-term.rc" 2>/dev/null)" = 2 ] && [ -n "$_pid3333t" ] \
   && hang_wait '! kill -0 "$_pid3333t" 2>/dev/null'; then
  check "#3333 and a gate told to end before its run is a group of its own takes the run with it" ok
else
  check "#3333 and a gate told to end before its run is a group of its own takes the run with it" "exit=$(cat "$TMPROOT/nogroup-term.rc" 2>/dev/null) run pid=${_pid3333t:-none recorded} out=$(cat "$TMPROOT/nogroup-term.out" 2>/dev/null)"
fi
[ -n "$_pid3333t" ] && kill -9 "$_pid3333t" 2>/dev/null

# gate_left, seen to print (L1; and L322: the folder is where the call's TMPDIR says only if the
# gate honours it). A gate started the same way is killed outright, its whole group, the moment it
# says it is waiting for its run, as a call deadline kills one. Nothing waits a fixed time: the
# stand in keeps the run at its first step, so what the folder holds is the same on any machine.
gate_in_background left-behind "$TMPROOT/selftest-deadlines"
[ -s "$TMPROOT/left-behind.rc" ] || { [ -n "$_gate3333" ] && kill -KILL -- "-$_gate3333" 2>/dev/null; }
wait "$_bg3333" 2>/dev/null
_left3333d="$(gate_left "$TMPROOT/left-behind.tmp")"
grep -q -F '[supervisor: waiting for its run to finish' <<< "$_left3333d" && grep -q -F '[phase: starting its run' <<< "$_left3333d" \
  && check "#3333 a gate killed from outside leaves what it and its run were doing, and the suite prints it" ok \
  || check "#3333 a gate killed from outside leaves what it and its run were doing, and the suite prints it" "exit=$(cat "$TMPROOT/left-behind.rc" 2>/dev/null) left behind:$_left3333d"
[ -n "$_run3333" ] && kill -9 "$_run3333" 2>/dev/null

# --- A RUN THAT ENDS BY ITSELF JUST AS THE STOP COMES is refused in words, never passed on under an
#     exit code bash made up (claude-config#3333, from the lessons review of pull request 3382). The
#     stop killed the run and waited for it a second time, and whatever that second wait gave was
#     the gate's exit code unless it was 137. Measured on 2026-11-21 on this Mac, bash 3.2, in 5
#     staged calls of 5: when the run has ended and the stop signal is waiting at the moment bash
#     comes back from its wait, bash leaves the wait for the signal and drops the exit code it had
#     just been handed. The second wait then finds no child and gives -1, and the gate exited 255
#     over a run that had printed a refusal and ended with 2. Staged with signals and no setting in
#     the gate, and nothing waits a fixed time: a stand in for perl is the run, which prints a
#     refusal, records its pid and the gate's, and ends with 2 once a file exists. The gate is held
#     (SIGSTOP) once it is asleep in its wait, the run is let go and seen to have ended, the stop
#     signal is sent, and the gate is let go on. Held like that, macOS finishes the wait inside the
#     kernel, so the run is gone from the process list; a system that leaves it there as a zombie
#     (Linux, as recalled and not measured here) may leave bash knowing its exit code. On either,
#     the gate must exit 2 and the run's own words must reach the reader. Which of its two routes
#     the gate took is printed as a note. A gate never seen held fails the check by name.
#
#     The staged run also leaves what a run without a key leaves in its work folder: a scanner in a
#     process group of its own, its pid recorded and no exit code beside it. A gate that refuses for
#     want of its run's exit code cannot know the run stopped that scanner itself, and no later
#     push could count it, so the gate must stop it and say so, as its refusal at the stop does
#     (from the lessons review of this case's own change, 2026-11-21).
OWNBIN="$TMPROOT/ownendbin"; mkdir -p "$OWNBIN"
cat > "$OWNBIN/perl" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -e ] && [ "\$2" = 'setpgrp(0, 0); exec @ARGV or exit 127' ]; then
  echo "PUSH BLOCKED: the staged run refused this push." >&2
  mkdir -p "\$_SC_WORK_PARENT/scanners-before-push.staged/runs/one"
  "$REALPERL" -e 'setpgrp(0, 0); open(my \$f, ">", \$ARGV[0]) or exit 1; print \$f \$\$; close \$f; rename \$ARGV[0], \$ARGV[1]; exec "sleep", \$ARGV[2]' \\
    "$TMPROOT/ownend.keyless.tmp" "$TMPROOT/ownend.keyless" $(( HANG_S * 2 )) </dev/null >/dev/null 2>&1 &
  n=0
  while [ ! -s "$TMPROOT/ownend.keyless" ] && [ "\$n" -lt $(( HANG_S * 10 )) ]; do sleep 0.1; n=\$((n + 1)); done
  cp "$TMPROOT/ownend.keyless" "\$_SC_WORK_PARENT/scanners-before-push.staged/runs/one/pid"
  echo \$\$ >> "$TMPROOT/nogroup.pids"
  echo \$PPID > "$TMPROOT/nogroup.gate"
  n=0
  while [ ! -e "$TMPROOT/ownend.release" ] && [ "\$n" -lt $(( HANG_S * 20 )) ]; do sleep 0.1; n=\$((n + 1)); done
  exit 2
fi
exec "$REALPERL" "\$@"
EOF
chmod +x "$OWNBIN/perl"
_state3333(){ ps -o stat= -p "$1" 2>/dev/null | tr -d ' '; }   # $1 = a pid -> its state as ps gives it, nothing once it has gone
rm -f "$TMPROOT/ownend.release"
gate_in_background ownend "$TMPROOT/hardstop-deadlines" "$OWNBIN"
_held3333o="no"
if [ ! -s "$TMPROOT/ownend.rc" ] && [ -n "$_gate3333" ] && [ -n "$_run3333" ]; then
  # Asleep, which is where a gate waiting for its run is; one still on its way there is running.
  hang_wait 'case "$(_state3333 "$_gate3333")" in S*|I*) true ;; *) false ;; esac'
  kill -STOP "$_gate3333" 2>/dev/null
  hang_wait 'case "$(_state3333 "$_gate3333")" in T*) true ;; *) false ;; esac' && _held3333o="yes"
  : > "$TMPROOT/ownend.release"
  hang_wait 'case "$(_state3333 "$_run3333")" in ""|Z*) true ;; *) false ;; esac' || _held3333o="yes, but its run was never seen to end"
  kill -USR1 "$_gate3333" 2>/dev/null
  kill -CONT "$_gate3333" 2>/dev/null
fi
: > "$TMPROOT/ownend.release"
wait "$_bg3333" 2>/dev/null
c3333o="$(cat "$TMPROOT/ownend.rc" 2>/dev/null)"; o3333o="$(cat "$TMPROOT/ownend.out" 2>/dev/null)"
if grep -q 'did not reach it' <<< "$o3333o"; then
  # What bash gave the gate for its run, as the refusal says it: -1 under bash 3.2 on 2026-11-21,
  # which is why the gate's test of it has an arm for below 0. Each machine's run prints its own.
  _gave3333o="$(sed -n 's/.*(bash gave \(-\{0,1\}[0-9][0-9]*\) for the run).*/\1/p' <<< "$o3333o")"
  _route3333o="refused in its own words, having lost the exit code of its run (bash gave ${_gave3333o:-an unread value} for it)"
else _route3333o="passed on what its run said"; fi
echo "SUITE-NOTE bash ${BASH_VERSION%%(*} on $(uname -s): a gate whose run ended by itself as its stop came ${_route3333o} (exit ${c3333o:-unread}) (#3333)"
if [ "$_held3333o" = yes ] && [ "$c3333o" = 2 ] && grep -q 'the staged run refused this push' <<< "$o3333o" && ! grep -q 'Killed' <<< "$o3333o"; then
  check "#3333 a run that ends by itself as the stop comes is refused with exit 2 and its own words, never passed on under a code bash made up" ok
else
  check "#3333 a run that ends by itself as the stop comes is refused with exit 2 and its own words, never passed on under a code bash made up" "exit=${c3333o:-unread} the gate was held: $_held3333o left behind:$(gate_left "$TMPROOT/ownend.tmp") out=$o3333o"
fi
# Judged only where the gate refused for want of the exit code; where bash still knew it, the gate
# passed on what its run said, as it does for any run that ends by itself, and that is said.
_keyless3333o="$(cat "$TMPROOT/ownend.keyless" 2>/dev/null)"
if ! grep -q 'did not reach it' <<< "$o3333o"; then
  printf 'SUITE-PART-UNMEASURED the check that a gate refusing for want of its run exit code stops the scanners that run started without a key: on this machine bash still knew the exit code, so the gate never refused that way (#3333)\n'
elif [ -n "$_keyless3333o" ] && hang_wait '! kill -0 "$_keyless3333o" 2>/dev/null' && grep -q 'were stopped too' <<< "$o3333o"; then
  check "#3333 and a gate refusing for want of its run's exit code stops the scanners that run started without a key, and says so" ok
else
  check "#3333 and a gate refusing for want of its run's exit code stops the scanners that run started without a key, and says so" "scanner pid=${_keyless3333o:-none recorded, so the staged run never started one} still there: $(kill -0 "$_keyless3333o" 2>/dev/null && echo yes || echo no) out=$o3333o"
fi
[ -n "$_keyless3333o" ] && kill -9 "$_keyless3333o" 2>/dev/null
[ -n "$_run3333" ] && kill -9 "$_run3333" 2>/dev/null

# How the gate names a repository in its state folder: its origin, or its path when it has none. The
# fixtures below that are given an origin are given their own path as one, so this names them too.
fx_key(){ printf '%s' "$(cd "$1" && pwd -P)" | shasum -a 256 | awk '{print $1}'; }

# --- the record of passes is kept PER TREE and MERGED, never rewritten whole (claude-config#1910).
#     It was one file per repository origin, rewritten on every push, so two worktrees of one
#     repository pushing in turn erased each other's passes and each ran again scans that had
#     already passed on its own tree. Worktrees share their origin, so each fixture here is given
#     one, and its second checkout is a real `git worktree` of it. Counted by the runs a scanner
#     records, never by the gate's words (L1).
TREESTATE="$TMPROOT/tree-state"
treefire(){ SCANNERS_STATE_DIR="$TREESTATE" fire "$@"; }
add_counting_scanner(){  # $1 = repo  $2 = name  $3 = the file each run appends a line to
  cat > "$1/payload/hooks/test-$2.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
echo ran >> "$3"
exit 0
EOF
  chmod +x "$1/payload/hooks/test-$2.sh"
}
counted(){ grep -c . "$1" 2>/dev/null || true; }
# Two worktrees on DIFFERENT trees, pushing in turn: each keeps its own passes.
R1910="$(mkrepo pertree)"; RAN1910="$TMPROOT/pertree-ran"
add_counting_scanner "$R1910" lambda "$RAN1910"; commit_all "$R1910"
git -C "$R1910" remote add origin "$(cd "$R1910" && pwd -P)"
W1910="$TMPROOT/pertree-wt"
git -C "$R1910" worktree add -q -b other "$W1910" >/dev/null 2>&1
echo "other" > "$W1910/other.txt"; commit_all "$W1910"
treefire "$R1910" "git push" >/dev/null
treefire "$W1910" "git push" >/dev/null
o1910="$(treefire "$R1910" "git push")"; c1910=$?
o1910w="$(treefire "$W1910" "git push")"; c1910w=$?
[ "$c1910" -eq 0 ] && [ "$c1910w" -eq 0 ] && [ "$(counted "$RAN1910")" = "2" ] \
  && grep -q 'had already passed' <<< "$o1910" && grep -q 'had already passed' <<< "$o1910w" \
  && check "#1910 two worktrees pushing different trees in turn keep each other's passes" ok \
  || check "#1910 two worktrees pushing different trees in turn keep each other's passes" "exits=$c1910,$c1910w lambda runs=$(counted "$RAN1910") out=$o1910"
# Two checkouts of the SAME tree with different uncommitted files share the tree's record, so the
# second's pass must be merged into it, not written over the first's.
R1910m="$(mkrepo pertreemerge)"; RAN1910m="$TMPROOT/pertreemerge-ran"
add_counting_scanner "$R1910m" mu "$RAN1910m"; commit_all "$R1910m"
git -C "$R1910m" remote add origin "$(cd "$R1910m" && pwd -P)"
W1910m="$TMPROOT/pertreemerge-wt"
git -C "$R1910m" worktree add -q --detach "$W1910m" HEAD >/dev/null 2>&1
echo "a" > "$R1910m/draft-a.txt"; echo "b" > "$W1910m/draft-b.txt"
treefire "$R1910m" "git push" >/dev/null
treefire "$W1910m" "git push" >/dev/null
o1910m="$(treefire "$R1910m" "git push")"; c1910m=$?
[ "$c1910m" -eq 0 ] && [ "$(counted "$RAN1910m")" = "2" ] && grep -q 'had already passed' <<< "$o1910m" \
  && check "#1910 a pass on one tree is merged into its record, beside another checkout's pass on it" ok \
  || check "#1910 a pass on one tree is merged into its record, beside another checkout's pass on it" "exit=$c1910m mu runs=$(counted "$RAN1910m") record: $(cat "$TREESTATE/$(fx_key "$R1910m")"/*.txt 2>/dev/null | tr '\n' ';')"
# The merge is made under the record's lock, so a writer at the same moment cannot lose a pass
# (L5). Seen here by holding that lock with a live process, this suite's own: the gate must not
# write the record past it, and must say the pass was not remembered rather than claim it was. It
# waits out the deadline the gate sets on that lock, not a measurement, which is the only wait here.
R1910l="$(mkrepo recordlock)"; RAN1910l="$TMPROOT/recordlock-ran"
add_counting_scanner "$R1910l" nu "$RAN1910l"; commit_all "$R1910l"
LOCK1910="$TMPROOT/recordlock-state"
_rec1910="$LOCK1910/$(fx_key "$R1910l")"; mkdir -p "$_rec1910"
printf '%s\n' "$$" > "$_rec1910/pidlock"
# Said where the person sees it (#1931): this push goes through, so the line is part of the
# systemMessage, and stdout alone is read. On stderr, which Claude Code discards on exit 0, it reached
# nobody.
fire_stdout "$R1910l" "git push" "SCANNERS_STATE_DIR=$LOCK1910"
why1910l="$(hook_notice_verdict "$FS_OUT" 'The scanners that passed were not remembered, because another push held its lock')"
[ "$FS_RC" -eq 0 ] && [ -z "$(cat "$_rec1910"/*.txt 2>/dev/null)" ] && [ -z "$why1910l" ] \
  && check "#1910 the record is written only under its lock, and a pass that could not be written is said, as a systemMessage (#1931)" ok \
  || check "#1910 the record is written only under its lock, and a pass that could not be written is said, as a systemMessage (#1931)" "exit=$FS_RC record: $(cat "$_rec1910"/*.txt 2>/dev/null | tr '\n' ';') $why1910l"
rm -f "$_rec1910/pidlock"
# Once the lock is free the pass is written, and the push after that skips it.
SCANNERS_STATE_DIR="$LOCK1910" fire "$R1910l" "git push" >/dev/null
o1910l3="$(SCANNERS_STATE_DIR="$LOCK1910" fire "$R1910l" "git push")"; c1910l3=$?
[ "$c1910l3" -eq 0 ] && [ "$(counted "$RAN1910l")" = "2" ] && grep -q 'had already passed' <<< "$o1910l3" \
  && check "#1910 and once the lock is free the pass is remembered" ok \
  || check "#1910 and once the lock is free the pass is remembered" "exit=$c1910l3 nu runs=$(counted "$RAN1910l") out=$o1910l3"
# Records do not pile up: one for a tree nobody has pushed in a day is removed by the next write,
# and so is the one file per repository the gate kept before, which nothing reads any more. The age
# is set on the file rather than waited for (L290).
_old1910="$TREESTATE/$(fx_key "$R1910")/0000000000000000000000000000000000000000.txt"
printf 'old line\n' > "$_old1910"; touch -t 202001010000 "$_old1910"
printf 'old layout\n' > "$TREESTATE/$(fx_key "$R1910").txt"
echo "again" > "$W1910/again.txt"; commit_all "$W1910"
treefire "$W1910" "git push" >/dev/null
[ ! -e "$_old1910" ] && [ ! -e "$TREESTATE/$(fx_key "$R1910").txt" ] \
  && [ -s "$TREESTATE/$(fx_key "$R1910")/$(git -C "$R1910" rev-parse 'HEAD^{tree}').txt" ] \
  && check "#1910 a record left a day ago, and the old single record, are removed; a recent one is kept" ok \
  || check "#1910 a record left a day ago, and the old single record, are removed; a recent one is kept" "left: $(ls "$TREESTATE" "$TREESTATE/$(fx_key "$R1910")" 2>/dev/null | tr '\n' ' ')"

# --- the key covers every file the scanners read, a TRACKED file edited and not committed included
#     (claude-config#1910). It was the commit tree plus the staged and untracked files only, while
#     the scanners read tracked files from disk, so a pass reached before such an edit let the next
#     push skip scanning the edited file. Each step is judged by the runs the scanner records.
R1910e="$(mkrepo trackededit)"; RAN1910e="$TMPROOT/trackededit-ran"
add_counting_scanner "$R1910e" xi "$RAN1910e"; printf 'one\n' > "$R1910e/tracked.sh"; commit_all "$R1910e"
treefire "$R1910e" "git push" >/dev/null
treefire "$R1910e" "git push" >/dev/null
_xi_control="$(counted "$RAN1910e")"
printf 'two\n' > "$R1910e/tracked.sh"
o1910e="$(treefire "$R1910e" "git push")"; c1910e=$?
_xi_edited="$(counted "$RAN1910e")"
treefire "$R1910e" "git push" >/dev/null
_xi_again="$(counted "$RAN1910e")"
[ "$_xi_control" = "1" ] && [ "$c1910e" -eq 0 ] && [ "$_xi_edited" = "2" ] && [ "$_xi_again" = "2" ] \
  && check "#1910 a tracked file edited after a pass makes the next push scan again, and that pass is then kept" ok \
  || check "#1910 a tracked file edited after a pass makes the next push scan again, and that pass is then kept" "xi runs: unchanged=$_xi_control edited=$_xi_edited again=$_xi_again exit=$c1910e out=$o1910e"
# Put back as it was committed, it is exactly what passed first, so nothing runs; deleted, it is not,
# since the scanners no longer read it.
printf 'one\n' > "$R1910e/tracked.sh"
treefire "$R1910e" "git push" >/dev/null
_xi_back="$(counted "$RAN1910e")"
rm -f "$R1910e/tracked.sh"
treefire "$R1910e" "git push" >/dev/null
[ "$_xi_back" = "2" ] && [ "$(counted "$RAN1910e")" = "3" ] \
  && check "#1910 the key follows what is on disk: put back it skips, deleted it scans" ok \
  || check "#1910 the key follows what is on disk: put back it skips, deleted it scans" "xi runs: put back=$_xi_back deleted=$(counted "$RAN1910e")"

# --- when a run cannot be left running, a scanner still running at the budget is STOPPED, and the
#     refusal says why, in words naming the cause (claude-config#1910, L11). With no key, left
#     running, its verdict could never be matched to what a later push carries, so it would be load with no
#     reader; stopped without a word, the slow scanner is refused on every retry and nobody is told
#     a retry cannot help. Each cause is played by a copy of the gate missing exactly one thing it
#     needs, and every library it loads is copied in otherwise: a copy missing a second one, as
#     happened when #1928 added lib/recorded-pid.sh to what the gate loads, names that cause instead.
#     So each case also checks that the refusal names none of the OTHER causes.
nokey_hooks(){   # $1 = folder  $2 = the one thing missing: listing (the listings of what is not committed fail), pidlock or recorded (that lock library is absent), or state (nothing; the state folder is made bad by the caller)
  mkdir -p "$1/lib"
  cp "$H" "$1/scanners-before-push.sh"
  python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$1/lib" push-scope.sh load-average.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js pid-lock.sh recorded-pid.sh repo-files.sh push-changes.sh suite-arms-check.sh || check "the install of the nokey hooks' helpers" "the install refused"
  # The one library this case is missing, removed on purpose after the install.
  [ "$2" = pidlock ] && rm -f "$1/lib/pid-lock.sh"
  [ "$2" = recorded ] && rm -f "$1/lib/recorded-pid.sh"
  # A listing that fails stands in for the real repo-files.sh; every other case keeps the installed one.
  if [ "$2" = listing ]; then
    cat > "$1/lib/repo-files.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in --uncommitted|--changed) echo "repo-files: git could not list the files under \$2 that are not committed." >&2; exit 1 ;; esac
exec bash "$DIR/lib/repo-files.sh" "\$@"
EOF
  fi
}
# What the refusal says for each cause, and so must not say for any other.
NOKEY_MARKS="repo-files.sh --changed
lib/pid-lock.sh could not be loaded
lib/recorded-pid.sh could not be loaded
could not be made"
nokey_case(){    # $1 = name  $2 = cause  $3 = what the refusal must name  [$4 = a state folder, whose runs folder it must name too]
  local hooks="$TMPROOT/nokey-$1-hooks" repo hold out rc pid mark others="" t0 took late=""
  nokey_hooks "$hooks" "$2"
  repo="$(mkrepo "nokey$1")"; hold="$TMPROOT/hold-nokey-$1"; : > "$hold"
  add_held_scanner "$repo" "nk$1" "$hold" 0; commit_all "$repo"
  # The budget ends once the scanner is holding (#2206), so a scanner that starts late is still the
  # running scanner this case is about, and the gate returns long before the 40 it was given. That
  # it ended early is read from the refusal, which names the seconds the gate really gave (L11),
  # never from this suite's own clock: on 2026-11-18, at a load average of 62 to 70, the whole call
  # took 15 seconds against a limit of under 15 with the early end working (#3256, L290). The 40 is
  # room for a loaded machine to start the scanner, under the 60 every gate call is bounded by.
  [ -z "${HELD_STARTS_LATE:-}" ] || late=", its scanner starting ${HELD_STARTS_LATE} seconds late"
  t0="$(date +%s)"
  out="$(H="$hooks/scanners-before-push.sh" SCANNERS_STATE_DIR="${4:-$TMPROOT/nokey-$1-state}" SCANNERS_BUDGET_SECONDS=40 \
         SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$repo")" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 fire "$repo" "git push")"; rc=$?
  took=$(( $(date +%s) - t0 ))
  note_held "nk$1"
  pid="$(cat "$TMPROOT/nk$1.pid" 2>/dev/null)"
  while IFS= read -r mark; do
    case "$3" in *"$mark"*) continue ;; esac
    grep -q -F "$mark" <<< "$out" && others="$others [$mark]"
  done <<< "$NOKEY_MARKS"
  if [ "$rc" -eq 2 ] && [ -n "$pid" ] && hang_wait '! kill -0 "$pid" 2>/dev/null' \
     && grep -q 'stopped rather than left running' <<< "$out" && grep -q -F "$3" <<< "$out" \
     && grep -q 'a retry stops them' <<< "$out" && [ -z "$others" ] \
     && { [ -z "${4:-}" ] || grep -q -F "$4/runs/" <<< "$out"; } \
     && grep -q -E 'did not finish in ([2-9]|[1-3][0-9]) seconds and were stopped' <<< "$out"; then
    check "#1910 when a run cannot be left running ($2$late), it is stopped at the budget and the refusal says why, naming $3 and no other cause" ok
  else
    check "#1910 when a run cannot be left running ($2$late), it is stopped at the budget and the refusal says why, naming $3 and no other cause" "exit=$rc pid=${pid:-none} took=${took}s other causes named:${others:- none} out=$out"
  fi
  rm -f "$hold"
}
# The case that failed on 2026-11-04 (#2206), made certain rather than left to the load: the held
# scanner starts 3 seconds after the gate, later than the 2 second budget the case used to give.
HELD_STARTS_LATE=3 nokey_case late pidlock 'lib/pid-lock.sh could not be loaded'
# The early end is a setting for this suite, honoured only under the hooks' test marker,
# HOOK_TESTS_RUNNING=1, which run-all-tests.sh exports to every suite and no real push carries
# (#2206, #2231, the one marker the work names gates read too). One push, the same scanner (it
# starts late by the delay this case sets, then passes) and the file already there with no floor,
# fired with the marker (set by the case itself, never left to the runner's export, #2399) and
# without it, each with a throwaway record of passes: honoured, the
# budget ends at once and the push is refused; ignored, the scanner finishes inside its budget and
# the push goes. The times are settings, not measured.
REE="$(mkrepo earlyend)"; add_held_scanner "$REE" eta "$TMPROOT/earlyend-never-held" 0; commit_all "$REE"
: > "$TMPROOT/earlyend-ready"
oEE1="$(HOOK_TESTS_RUNNING=1 HELD_STARTS_LATE=2 SCANNERS_STATE_DIR="$TMPROOT/earlyend-state" SCANNERS_BUDGET_SECONDS=20 \
        SCANNERS_BUDGET_ENDS_WHEN="$TMPROOT/earlyend-ready" fire "$REE" "git push")"; cEE1=$?
[ "$cEE1" -eq 2 ] && grep -q 'did not finish in' <<< "$oEE1" \
  && check "#2206 under the test marker, the early end is honoured and the budget ends once its file exists" ok \
  || check "#2206 under the test marker, the early end is honoured and the budget ends once its file exists" "exit=$cEE1 out=$oEE1"
# The refused push left its run going, as a push with a key does; it is let finish, so the second
# push's scanner is the only one running.
hang_wait 'ls "$TMPROOT"/earlyend-state/runs/*/*/rc >/dev/null 2>&1'
: > "$TMPROOT/earlyend-ready"
oEE2="$(HOOK_TESTS_RUNNING= HELD_STARTS_LATE=2 SCANNERS_STATE_DIR="$TMPROOT/earlyend-state-unmarked" SCANNERS_BUDGET_SECONDS=20 \
         SCANNERS_BUDGET_ENDS_WHEN="$TMPROOT/earlyend-ready" fire "$REE" "git push")"; cEE2=$?
[ "$cEE2" -eq 0 ] \
  && check "#2231 outside a test run, the early end is ignored and the scanner gets its whole budget, whatever record of passes is named" ok \
  || check "#2231 outside a test run, the early end is ignored and the scanner gets its whole budget, whatever record of passes is named" "exit=$cEE2 out=$oEE2"
nokey_case listing listing 'repo-files.sh --changed'
nokey_case pidlock pidlock 'lib/pid-lock.sh could not be loaded'
nokey_case recorded recorded 'lib/recorded-pid.sh could not be loaded'
# The state folder is a path under a FILE, so it can never be made. The message names the runs
# folder inside it and says it could not be made.
: > "$TMPROOT/nokey-notafolder"
nokey_case state state 'could not be made' "$TMPROOT/nokey-notafolder/state"

# --- a run without a key is stopped at the HARD stop too (claude-config#3357, from its lessons
#     review). Each run leads a session of its own, so stopping the gate's own group does not reach
#     it, and with no key no later push could count it. Here the gate cannot load its pid lock, so
#     it has no key, its held scanner is running, and a stand in for ps never returns, so the gate
#     hangs where it stops that run at its budget, and the hard stop is what ends it. The scanner
#     must be gone afterwards, and the refusal must not promise a later push will count it.
#
#     The stand in for ps never returns for the gate's own call either, the one that asks how old
#     the gate's process is. That reader used to be a child of the gate, so in this case alone the
#     gate had a third child that outlived the stop, and any wait of the gate's that bash could not
#     settle from the run and the timer was held until that child ended (claude-config#3333; the
#     reading of the failure of 2026-11-21 is at the stop, in the gate). So the stand in also says
#     whether the gate is still its ancestor: asked for an age, it looks up its own ancestors with
#     the real ps for up to 10 seconds and records "apart" the moment the process it was asked
#     about is not among them, or "child" if it still is at the end.
NK3357="$TMPROOT/nokey-3357-hooks"; nokey_hooks "$NK3357" pidlock
PSBIN="$TMPROOT/psbin"; mkdir -p "$PSBIN"
REALPS="$(command -v ps)"
cat > "$PSBIN/ps" <<EOF
#!/usr/bin/env bash
echo \$\$ >> "$TMPROOT/psshim.pids"
case " \$* " in *" etime= "*)
  asked="\${@: -1}"; verdict=child; n=0
  while [ "\$n" -lt 100 ]; do
    p=\$\$; found=""; hops=0
    while [ "\$hops" -lt 8 ]; do
      p="\$("$REALPS" -o ppid= -p "\$p" 2>/dev/null | tr -d ' ')"
      [ "\$p" -gt 1 ] 2>/dev/null || break
      [ "\$p" = "\$asked" ] && { found=1; break; }
      hops=\$((hops + 1))
    done
    [ -z "\$found" ] && { verdict=apart; break; }
    sleep 0.1; n=\$((n + 1))
  done
  echo "\$verdict" >> "$TMPROOT/psshim.age" ;;
esac
exec sleep 120
EOF
chmod +x "$PSBIN/ps"
R3357k="$(mkrepo hardstopnokey)"; HOLD3357k="$TMPROOT/hold3357k"; : > "$HOLD3357k"
add_held_scanner "$R3357k" lam3357 "$HOLD3357k" 0; commit_all "$R3357k"
# A temporary folder of its own, so that what a gate killed at the call deadline left is this
# call's and no other's, and the time the call took, both printed when the check fails (L177).
TMP3357k="$TMPROOT/tmp3357k"; mkdir -p "$TMP3357k"
_t0="$(date +%s)"
o3357k="$(TMPDIR="$TMP3357k" H="$NK3357/scanners-before-push.sh" PATH="$PSBIN:$PATH" SCANNERS_STATE_DIR="$TMPROOT/nokey-3357-state" \
           SCANNERS_BUDGET_SECONDS=20 SCANNERS_BUDGET_ENDS_WHEN="$(budget_ready "$R3357k")" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 \
           SCANNERS_STOP_GRACE_SECONDS=3 FIRE_DEADLINE=50 FIRE_DEADLINE_LOG="$TMPROOT/hardstop-deadlines" \
           fire "$R3357k" "git push")"; c3357k=$?
_took3357k=$(( $(date +%s) - _t0 ))
echo "MEASURED #3357: a gate stuck stopping a run without a key, with a stop at 23 seconds, returned in ${_took3357k}s (exit $c3357k)"
note_held lam3357
_pid3357k="$(cat "$TMPROOT/lam3357.pid" 2>/dev/null)"
if [ "$c3357k" -eq 2 ] && [ -n "$_pid3357k" ] && hang_wait '! kill -0 "$_pid3357k" 2>/dev/null' \
   && grep -q 'were stopped too' <<< "$o3357k" && ! grep -q 'goes on in the background' <<< "$o3357k"; then
  check "#3357 a run without a key is stopped at the hard stop, and the refusal says so" ok
else
  check "#3357 a run without a key is stopped at the hard stop, and the refusal says so" "exit=$c3357k took=${_took3357k}s scanner pid=${_pid3357k:-none} left behind:$(gate_left "$TMP3357k") out=$o3357k"
fi
_age3357k="$(tr '\n' ' ' < "$TMPROOT/psshim.age" 2>/dev/null)"
[ "$_age3357k" = "apart " ] \
  && check "#3333 the reader of the gate's age is no child of the gate, so no wait of the gate's can be held by it" ok \
  || check "#3333 the reader of the gate's age is no child of the gate, so no wait of the gate's can be held by it" "the stand in for ps recorded: ${_age3357k:-nothing, so the gate never asked its age}"
rm -f "$HOLD3357k"
_pids3357="$(cat "$TMPROOT/psshim.pids" 2>/dev/null)"
while IFS= read -r _p; do [ -n "$_p" ] && kill -9 "$_p" 2>/dev/null; done <<PIDS
$_pids3357
PIDS

# --- MEASURED HERE, NEVER JUDGED: whether bash on this machine drops a child's exit when the child
#     signals it and exits in the same breath (claude-config#3333, L177). That is the reading of
#     the failure of 2026-11-21 that fits what was seen and could not be reproduced on a Mac: the
#     timer signalled the gate and exited at once, bash 5.2's waitchld leaves for a trapped signal
#     after waitpid has returned and before it records the child it was handed, and Linux (as
#     recalled, not read) hands a waiter a finished child even when a signal is waiting too, so on
#     a busy runner the gate could lose its timer's exit and then wait on a timer that had gone for
#     as long as any other child lived. Forty children each signal a bash that is waiting on them
#     and exit with 7. The first wait is cut short by the signal; the second gives 7 when bash
#     still knows the child and 127 when it dropped it. On this Mac, bash 3.2, 2026-11-21: 0 of
#     300 dropped. The count goes in a note, so each run on GitHub's runner says what its bash
#     does. No check reads it: the gate no longer depends on the answer, since its timer no longer
#     exits after signalling and the gate has no third child.
_lost3333="$(bash -c '
  trap ":" USR1; lost=0; cut=0; i=0
  while [ "$i" -lt 40 ]; do
    i=$((i + 1))
    perl -e "select(undef, undef, undef, 0.02); kill q(USR1), getppid; exit 7" </dev/null >/dev/null 2>&1 &
    t=$!
    wait "$t" 2>/dev/null; r1=$?
    wait "$t" 2>/dev/null; r2=$?
    [ "$r1" -gt 128 ] && { cut=$((cut + 1)); [ "$r2" -eq 127 ] && lost=$((lost + 1)); }
  done
  echo "$lost of $cut"' 2>/dev/null)"
echo "SUITE-NOTE bash ${BASH_VERSION%%(*} on $(uname -s) dropped the exit of ${_lost3333:-an unread number} children that signalled it and exited at once (#3333)"

# --- the messages of the commits a push adds name no work organisation (claude-config#1995). This
#     repository squash merges with the commit messages as the body, so a message naming one lands
#     in main without ever being a file the whole tree scan reads. The gate runs the same scanner,
#     lib/work-names.py, over the messages of exactly the commits the push adds: never one already
#     on the remote's default branch or already pushed to the branch's upstream. The organisation is
#     an invented one, handed to the scanner by hash; the registry reader is a stub, so what this
#     Mac's own registry holds cannot decide a case. WN_HASH, WN_READER and wn_fire are defined near
#     the top, beside fire, because the parts that read the checkout use them too.
WN_BROKEN="$TMPROOT/wn-registry-broken.js"
printf 'console.log("not json")\n' > "$WN_BROKEN"
wn_commit(){ git -C "$1" commit -q --allow-empty -m "$2" >/dev/null 2>&1; }
# A repository with a remote whose main holds one commit naming the organisation, already published,
# and a branch cut from it with no upstream yet.
WNB="$TMPROOT/wn-remote.git"; git init -q --bare "$WNB"
RW="$(mkrepo wnames)"; add_scanner "$RW" alpha 0; commit_all "$RW"
wn_commit "$RW" "Old history

quoted Acme-HQ/widget#1 before the scan existed"
git -C "$RW" branch -M main; git -C "$RW" remote add origin "$WNB"
git -C "$RW" push -q origin main >/dev/null 2>&1; git -C "$RW" fetch -q origin >/dev/null 2>&1
git -C "$RW" checkout -q -b feature
wn_commit "$RW" "Add the reader

refs widget#3"
out="$(wn_fire "$RW" "git push -u origin feature")"; rc=$?
[ "$rc" -eq 0 ] && check "#1995 (control) a branch whose new commits are clean is let through, the published one naming it is not judged" ok \
  || check "#1995 (control) a branch whose new commits are clean is let through, the published one naming it is not judged" "exit=$rc out=$out"
wn_commit "$RW" "Quote the refusal

it named acme-hq/widget#4 in the fixture"
named="$(git -C "$RW" rev-parse --short HEAD)"
out="$(wn_fire "$RW" "git push -u origin feature")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "commit $named:3: a work organisation name" <<< "$out" \
  && check "#1995 a new commit whose message names a work organisation stops the push, naming the commit and line" ok \
  || check "#1995 a new commit whose message names a work organisation stops the push, naming the commit and line" "exit=$rc out=$out"
grep -q -F "never write owner/name#123 or name#123" <<< "$out" \
  && check "#2111 and the refusal carries the message check's own remedy" ok \
  || check "#2111 and the refusal carries the message check's own remedy" "out=$out"
grep -q -F "git reset --soft" <<< "$out" \
  && check "#1995 and says how to reword a commit nobody has pushed" ok \
  || check "#1995 and says how to reword a commit nobody has pushed" "out=$out"
grep -q -i "acme-hq" <<< "$out" \
  && check "#1995 and never repeats the name" "out=$out" \
  || check "#1995 and never repeats the name" ok
grep -q "scanner alpha ran" <<< "$out" \
  && check "#1995 a refusal over a message comes before any scanner suite is spent" "out=$out" \
  || check "#1995 a refusal over a message comes before any scanner suite is spent" ok
# Once that commit is on the branch's upstream it has been pushed, and is not this gate's business.
git -C "$RW" push -q -u origin feature >/dev/null 2>&1
wn_commit "$RW" "Follow up

refs widget#5"
out="$(wn_fire "$RW" "git push")"; rc=$?
[ "$rc" -eq 0 ] && check "#1995 a commit already on the upstream is not judged again, only what the push adds" ok \
  || check "#1995 a commit already on the upstream is not judged again, only what the push adds" "exit=$rc out=$out"
# A work REPOSITORY named in a new commit's message, in plain prose, is published by the squash merge
# as surely as an organisation, so it stops the push too (claude-config#2111). The list is the suite's
# fake one, so the name is an invented one.
wn_commit "$RW" "Copy the fixture

from the Halcyon checkout"
named="$(git -C "$RW" rev-parse --short HEAD)"
out="$(wn_fire "$RW" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "commit $named:3: a work repository or owner name" <<< "$out" \
  && check "#2111 a new commit whose message names a listed work repository stops the push" ok \
  || check "#2111 a new commit whose message names a listed work repository stops the push" "exit=$rc out=$out"
grep -q -F "names a work organisation or repository" <<< "$out" \
  && check "#2111 and the refusal says repository" ok \
  || check "#2111 and the refusal says repository" "out=$out"
grep -q -i "halcyon" <<< "$out" \
  && check "#2111 and never repeats the repository" "out=$out" \
  || check "#2111 and never repeats the repository" ok
git -C "$RW" reset -q --hard HEAD~1
# Cannot tell is refused, never passed (L98, L345): the list unreadable stops a clean push.
out="$(WN_FAKE_LIST="$TMPROOT/wn-no-such-list.json" wn_fire "$RW" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "could not judge" <<< "$out" && grep -q -F "work repository list" <<< "$out" \
  && check "#2111 a work repository list that cannot be read stops the push, saying which" ok \
  || check "#2111 a work repository list that cannot be read stops the push, saying which" "exit=$rc out=$out"
# A repository with no remote at all: nothing is published, so every commit is one the push adds.
RN="$(mkrepo wnames-noremote)"; add_scanner "$RN" alpha 0; commit_all "$RN"
wn_commit "$RN" "First

from ACME-HQ/widget#6"
out="$(wn_fire "$RN" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "commit $(git -C "$RN" rev-parse --short HEAD):3:" <<< "$out" \
  && check "#1995 with no remote to compare against, every commit is judged, never none" ok \
  || check "#1995 with no remote to compare against, every commit is judged, never none" "exit=$rc out=$out"
# A command that commits before it pushes: the message it is about to write is not in git yet, so it
# cannot be read, and that is said, never passed.
RC2="$(mkrepo wnames-chain)"; add_scanner "$RC2" alpha 0; commit_all "$RC2"
out="$(wn_fire "$RC2" "git commit -q --allow-empty -m next && git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "not written yet" <<< "$out" \
  && check "#1995 a push chained after its commit is refused, saying the message could not be read yet" ok \
  || check "#1995 a push chained after its commit is refused, saying the message could not be read yet" "exit=$rc out=$out"
# A scanner that cannot judge (here, a registry it cannot read) is no clean push.
out="$(wn_fire "$RC2" "git push" "$WN_BROKEN")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "could not judge" <<< "$out" \
  && check "#1995 messages the scanner could not judge stop the push, saying so" ok \
  || check "#1995 messages the scanner could not judge stop the push, saying so" "exit=$rc out=$out"
# A copy of the gate without the library that reads the messages is no push with clean messages.
WN_NOLIB="$TMPROOT/wn-nolib-hooks"; mkdir -p "$WN_NOLIB/lib"
cp "$H" "$WN_NOLIB/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WN_NOLIB/lib" push-scope.sh whole-number.sh >/dev/null \
  || check "#2204 push-scope.sh and whole-number.sh could be installed with what they source" "the install refused"
out="$(H="$WN_NOLIB/scanners-before-push.sh" wn_fire "$RC2" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "wn-nolib-hooks/lib/work-names-messages.sh, which reads the messages" <<< "$out" \
  && check "#1995 a gate that cannot load the message reader refuses the push, naming the file" ok \
  || check "#1995 a gate that cannot load the message reader refuses the push, naming the file" "exit=$rc out=$out"

# --- every suite a push adds or changes arms its own wall clock (claude-config#2330). That rule was
#     enforced only by test-suite-deadline.sh, which runs in the full suite, so on 2026-11-05 a suite
#     shipped without it and the miss surfaced in CI about 40 minutes later. The gate asks the same
#     question, through the same lib/suite-arms-check.sh, of each test-*.sh the push adds or
#     changes, as the push delivers it, and of nothing already on the remote's default branch.
DLB="$TMPROOT/dl-remote.git"; git init -q --bare "$DLB"
RD="$(mkrepo deadline)"; add_scanner "$RD" alpha 0
# A suite already published that does not arm: not this push's business until a push changes it.
printf '#!/usr/bin/env bash\necho old\n' > "$RD/tests/test-old.sh"
printf 'readme\n' > "$RD/README.md"
commit_all "$RD"
git -C "$RD" branch -M main; git -C "$RD" remote add origin "$DLB"
git -C "$RD" push -q origin main >/dev/null 2>&1; git -C "$RD" fetch -q origin >/dev/null 2>&1
dl_branch(){ git -C "$RD" checkout -q main; git -C "$RD" checkout -q -B "$1"; }   # $1 = a branch cut fresh from main
dl_armed(){ printf '#!/usr/bin/env bash\n. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || exit 1\nsuite_deadline_arm || exit $?\necho %s\n' "$2" > "$1"; }
DL_WHY="do not source lib/suite-deadline.sh and call suite_deadline_arm"
# Control: a push touching no suite is judged as before, with the unarmed published one left alone.
dl_branch docs; printf 'more\n' >> "$RD/README.md"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin docs")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 whole tree scan(s) passed" <<< "$out" && ! grep -q -F "$DL_WHY" <<< "$out" \
  && check "#2330 (control) a push touching no test suite is let through, the unarmed one already published not judged" ok \
  || check "#2330 (control) a push touching no test suite is let through, the unarmed one already published not judged" "exit=$rc out=$out"
# A push adding a suite that does not arm is refused, naming it, before any scanner is spent.
dl_branch add-unarmed; printf '#!/usr/bin/env bash\necho new\n' > "$RD/payload/hooks/test-new.sh"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin add-unarmed")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-new.sh" <<< "$out" && grep -q -F "$DL_WHY" <<< "$out" \
  && check "#2330 a push adding a suite that does not arm its deadline is refused, naming the suite" ok \
  || check "#2330 a push adding a suite that does not arm its deadline is refused, naming the suite" "exit=$rc out=$out"
grep -q -F "tests/test-old.sh" <<< "$out" \
  && check "#2330 and names only the suites the push adds, never one already published" "out=$out" \
  || check "#2330 and names only the suites the push adds, never one already published" ok
grep -q -F "scan(s) passed" <<< "$out" \
  && check "#2330 and refuses before any scanner suite is spent" "out=$out" \
  || check "#2330 and refuses before any scanner suite is spent" ok
# The same suite, armed, goes through.
dl_branch add-armed; dl_armed "$RD/tests/test-armed.sh" armed; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin add-armed")"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q -F "$DL_WHY" <<< "$out" \
  && check "#2330 a push adding a suite that arms its deadline is let through" ok \
  || check "#2330 a push adding a suite that arms its deadline is let through" "exit=$rc out=$out"
# A push adding a suite that arms, but runs git before it does, is refused naming the suite and the
# line, as test-suite-deadline.sh refuses it in the full suite (claude-config#5058); with the git
# moved below the arm it goes through.
DL_GIT_WHY="before they call suite_deadline_arm"
dl_branch add-git-early
printf '#!/usr/bin/env bash\ngit init -q fx\n. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || exit 1\nsuite_deadline_arm || exit $?\n' > "$RD/tests/test-git-early.sh"
commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin add-git-early")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-git-early.sh line 2" <<< "$out" && grep -q -F "$DL_GIT_WHY" <<< "$out" \
  && check "#5058 a push adding a suite that runs git before it arms is refused, naming the suite and line" ok \
  || check "#5058 a push adding a suite that runs git before it arms is refused, naming the suite and line" "exit=$rc out=$out"
dl_branch add-git-late
printf '#!/usr/bin/env bash\n. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || exit 1\nsuite_deadline_arm || exit $?\ngit init -q fx\n' > "$RD/tests/test-git-late.sh"
commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin add-git-late")"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q -F "$DL_GIT_WHY" <<< "$out" \
  && check "#5058 a push adding a suite that runs git only after it arms is let through" ok \
  || check "#5058 a push adding a suite that runs git only after it arms is let through" "exit=$rc out=$out"
# A push CHANGING a published suite that does not arm is judged too: it is in the push.
dl_branch change-old; printf 'echo changed\n' >> "$RD/tests/test-old.sh"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin change-old")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-old.sh" <<< "$out" \
  && check "#2330 a push changing a suite that does not arm its deadline is refused, naming it" ok \
  || check "#2330 a push changing a suite that does not arm its deadline is refused, naming it" "exit=$rc out=$out"
# The suite is judged as the push DELIVERS it, never as the working copy holds it: arming it in the
# working copy after the commit does not arm what the push carries.
dl_branch tree-only; printf '#!/usr/bin/env bash\necho late\n' > "$RD/tests/test-late.sh"; commit_all "$RD"
dl_armed "$RD/tests/test-late.sh" late
out="$(wn_fire "$RD" "git push -u origin tree-only")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-late.sh" <<< "$out" \
  && check "#2330 the suite is judged as the push delivers it, not as the working copy holds it" ok \
  || check "#2330 the suite is judged as the push delivers it, not as the working copy holds it" "exit=$rc out=$out"
git -C "$RD" checkout -q -- tests/test-late.sh
# A suite that only MENTIONS the deadline in a comment is refused here as the full suite refuses it.
dl_branch comment-only; printf '#!/usr/bin/env bash\n# . lib/suite-deadline.sh\n# suite_deadline_arm\n' > "$RD/tests/test-talk.sh"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin comment-only")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-talk.sh" <<< "$out" \
  && check "#2330 a suite that only mentions the deadline in comments is refused, as the full suite refuses it" ok \
  || check "#2330 a suite that only mentions the deadline in comments is refused, as the full suite refuses it" "exit=$rc out=$out"
# A push that only DELETES a suite has nothing to judge: the suite is not in the tree it delivers,
# so it can neither arm nor fail to. The push's file list must leave deletions out, or the gate
# fails to read the deleted file and refuses the push as unread (#2341 review). Asked here of a
# committed deletion of an unarmed and of an armed suite. A deletion the command itself commits never
# reaches this check (the work names check above refuses every push chained after its commit), so
# that listing is asked of lib/push-changes.sh directly, in test-push-changes.sh.
dl_branch del-unarmed; git -C "$RD" rm -q tests/test-old.sh; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin del-unarmed")"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q -F "tests/test-old.sh" <<< "$out" && ! grep -q -F "could not be read from the tree" <<< "$out" \
  && check "#2330 a push that only deletes an unarmed suite is let through, the deleted suite not judged" ok \
  || check "#2330 a push that only deletes an unarmed suite is let through, the deleted suite not judged" "exit=$rc out=$out"
git -C "$RD" checkout -q main; dl_armed "$RD/tests/test-keep.sh" keep; commit_all "$RD"
git -C "$RD" push -q origin main >/dev/null 2>&1; git -C "$RD" fetch -q origin >/dev/null 2>&1
dl_branch del-armed; git -C "$RD" rm -q tests/test-keep.sh; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin del-armed")"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q -F "tests/test-keep.sh" <<< "$out" && ! grep -q -F "could not be read from the tree" <<< "$out" \
  && check "#2330 a push that only deletes an armed suite is let through, the deleted suite not judged" ok \
  || check "#2330 a push that only deletes an armed suite is let through, the deleted suite not judged" "exit=$rc out=$out"
# A RENAME is a deletion plus an addition: the old name drops out, and the new one, still unarmed,
# is judged and refused under its new name.
dl_branch rename-unarmed; git -C "$RD" mv tests/test-old.sh tests/test-renamed.sh; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin rename-unarmed")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-renamed.sh" <<< "$out" && grep -q -F "$DL_WHY" <<< "$out" \
  && ! grep -q -F "tests/test-old.sh" <<< "$out" && ! grep -q -F "could not be read from the tree" <<< "$out" \
  && check "#2330 a push renaming an unarmed suite is refused under its new name, the old name not read" ok \
  || check "#2330 a push renaming an unarmed suite is refused under its new name, the old name not read" "exit=$rc out=$out"
# A listing of the push that git FAILED refuses it (claude-config#2349). lib/push-changes.sh once
# answered it as a push carrying nothing, so this check judged no suite and an unarmed one went on to
# CI. git is a stand in here that fails only that listing; the same push with the real git is the
# add-unarmed case above, refused for the suite itself.
. "$DIR/lib/test_failing_git_listing.sh" || check "#2349 lib/test_failing_git_listing.sh loads" "it is missing"
DL_GITFAIL="$TMPROOT/dl-gitfail"
failing_git_listing "$DL_GITFAIL" committed || check "#2349 the failing git listing stand in is written" "it could not be"
dl_branch list-fails; printf '#!/usr/bin/env bash\necho new\n' > "$RD/payload/hooks/test-new.sh"; commit_all "$RD"
out="$(PATH="$DL_GITFAIL:$PATH" wn_fire "$RD" "git push -u origin list-fails")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "could not list the files this push carries" <<< "$out" && ! grep -q -F "scan(s) passed" <<< "$out" \
  && check "#2349 a push whose file listing git failed is refused, saying the listing failed, before any scanner" ok \
  || check "#2349 a push whose file listing git failed is refused, saying the listing failed, before any scanner" "exit=$rc out=$out"
# A copy of the gate without the shared check refuses the push, naming the file, rather than pass a
# suite nobody judged.
DL_NOLIB="$TMPROOT/dl-nolib-hooks"; mkdir -p "$DL_NOLIB/lib"
cp "$H" "$DL_NOLIB/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$DL_NOLIB/lib" push-scope.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js push-changes.sh >/dev/null \
  || check "#2330 the gate's other libraries could be installed for the missing check case" "the install refused"
rm -f "$DL_NOLIB/lib/suite-arms-check.sh"
dl_branch docs
out="$(H="$DL_NOLIB/scanners-before-push.sh" wn_fire "$RD" "git push -u origin docs")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "dl-nolib-hooks/lib/suite-arms-check.sh" <<< "$out" \
  && check "#2330 a gate that cannot load the shared deadline check refuses the push, naming the file" ok \
  || check "#2330 a gate that cannot load the shared deadline check refuses the push, naming the file" "exit=$rc out=$out"
git -C "$RD" checkout -q main

# --- claude-config#3183: a push that adds or changes a test suite also runs the suites that WALK
#     the checkout they sit in, which list no file through git and so were never selected. On
#     2026-11-17 PR #3177 added two absence checks to a suite, this gate let the push through, and
#     CI failed on test-scan-absence-needles.sh, which walks the tree with os.walk. A walker here is
#     a suite whose code finds its checkout through lib/checkout-root.sh and walks a tree, itself or
#     through a program beside it (or in its lib/) that its code names. Every walker in these
#     fixtures FAILS when run, so a run of one is a refusal naming it and never a quiet pass.
add_walker(){   # $1 = repo  $2 = name  $3 = how it walks: named (a program beside it) or inline
  local f="$1/payload/hooks/test-$2.sh"
  printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null)"\n' > "$f"
  if [ "$3" = named ]; then
    printf 'import os\nfor b, d, n in os.walk("."):\n    pass\n' > "$1/payload/hooks/walk-$2.py"
    printf 'python3 "$DIR/walk-%s.py" >/dev/null 2>&1\n' "$2" >> "$f"
  else
    printf 'python3 - <<PY\nimport os\nfor b, d, n in os.walk("."):\n    pass\nPY\n' >> "$f"
  fi
  printf 'echo "walker %s ran"\nexit 1\n' "$2" >> "$f"
  chmod +x "$f"
}
RW="$(pub_repo walkers)"
add_walker "$RW" needles named
add_walker "$RW" inwalk inline
# Controls, each failing if run: one that finds its checkout and walks nothing, one that walks and
# finds no checkout (a suite walking a scratch home of its own), and one that names both only in
# comments, which are not code.
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\necho "rootonly ran"\nexit 1\n' > "$RW/payload/hooks/test-rootonly.sh"
printf '#!/usr/bin/env bash\npython3 -c "import os; list(os.walk(\\"/tmp/x\\"))"\necho "walkonly ran"\nexit 1\n' > "$RW/payload/hooks/test-walkonly.sh"
printf '#!/usr/bin/env bash\n# lib/checkout-root.sh\n# os.walk(\necho "commented ran"\nexit 1\n' > "$RW/payload/hooks/test-commented.sh"
# A walk is a walk however it is spelled (L247): test-bad-byte-locale.sh reads every suite with a find
# over the checkout that prunes .git, and was missed while os.walk was the only spelling read. A find
# over a scratch folder of the suite's own, which prunes no .git, is not a walk of the checkout.
printf '#!/usr/bin/env bash\nROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\nfind "$ROOT" \\( -name .git -o -name worktrees \\) -prune -o -type f -name "test-*.sh" -print >/dev/null\necho "findwalk ran"\nexit 1\n' > "$RW/payload/hooks/test-findwalk.sh"
printf '#!/usr/bin/env bash\nROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\nfind "$STATE" -name "*.txt" -type f >/dev/null\necho "findscratch ran"\nexit 1\n' > "$RW/payload/hooks/test-findscratch.sh"
# A published suite that arms its deadline, for a push that changes it.
dl_armed "$RW/tests/test-published.sh" published
pub_publish "$RW"
# The listing says which walkers a push changing a suite would add, in a line of their own, so the
# floor above (which names the scanners every push runs) is not read as covering them.
_wl="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$RW" | SCANNERS_LIST=1 bash "$H" 2>&1)"
grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-needles.sh' <<< "$_wl" \
  && grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-inwalk.sh' <<< "$_wl" \
  && check "#3183 the listing names each walker, through a program it names and inline, as run when a suite changes" ok \
  || check "#3183 the listing names each walker, through a program it names and inline, as run when a suite changes" "got=$_wl"
grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-findwalk.sh' <<< "$_wl" \
  && check "#3183 and a walker whose walk is a find over the checkout, pruning .git" ok \
  || check "#3183 and a walker whose walk is a find over the checkout, pruning .git" "got=$_wl"
grep -q -E 'test-(rootonly|walkonly|commented|findscratch)[.]sh' <<< "$_wl" \
  && check "#3183 and none that only finds its checkout, only walks, names both in comments, or finds in a scratch folder" "got=$_wl" \
  || check "#3183 and none that only finds its checkout, only walks, names both in comments, or finds in a scratch folder" ok
grep -q -E '^SUITE payload/hooks/test-(needles|inwalk)[.]sh$' <<< "$_wl" \
  && check "#3183 and never lists a walker among the scanners every push runs" "got=$_wl" \
  || check "#3183 and never lists a walker among the scanners every push runs" ok
# Control: a push changing no suite runs no walker, so each one failing changes nothing.
pub_branch "$RW" docs; printf 'more\n' >> "$RW/README.md"; commit_all "$RW"
out="$(wn_fire "$RW" "git push -u origin docs")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 whole tree scan(s) passed" <<< "$out" \
  && check "#3183 (control) a push changing no suite runs no walker" ok \
  || check "#3183 (control) a push changing no suite runs no walker" "exit=$rc out=$out"
# A push ADDING a suite runs both walkers, and their failure refuses it, naming each.
pub_branch "$RW" add-suite; dl_armed "$RW/tests/test-added.sh" added; commit_all "$RW"
out="$(wn_fire "$RW" "git push -u origin add-suite")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-needles.sh" <<< "$out" && grep -q -F "payload/hooks/test-inwalk.sh" <<< "$out" \
  && grep -q -F "payload/hooks/test-findwalk.sh" <<< "$out" \
  && check "#3183 a push adding a suite runs every walker, and one failing refuses it by name" ok \
  || check "#3183 a push adding a suite runs every walker, and one failing refuses it by name" "exit=$rc out=$out"
grep -q -E 'test-(rootonly|walkonly|commented|findscratch)[.]sh' <<< "$out" \
  && check "#3183 and runs none of the controls" "out=$out" \
  || check "#3183 and runs none of the controls" ok
# A push CHANGING a published suite runs them too: it is the case #3177 was.
pub_branch "$RW" change-suite; printf 'echo more\n' >> "$RW/tests/test-published.sh"; commit_all "$RW"
out="$(wn_fire "$RW" "git push -u origin change-suite")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-needles.sh" <<< "$out" \
  && check "#3183 a push changing a published suite runs the walkers too" ok \
  || check "#3183 a push changing a published suite runs the walkers too" "exit=$rc out=$out"
git -C "$RW" checkout -q main
# A walker the floor names is held to it like a scanner (#1744): one that stops being recognised as
# walking the checkout drops out of what a suite changing push runs, and nothing else would say so.
RFW="$(mkrepo floorwalk)"; add_scanner "$RFW" alpha 0
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\npython3 - <<PY\nimport os\nfor b, d, n in os.walk("."):\n    pass\nPY\nexit 0\n' > "$RFW/payload/hooks/test-pwalk.sh"
chmod +x "$RFW/payload/hooks/test-pwalk.sh"
mkdir -p "$RFW/.claude"
printf '# the whole tree scanners this repo expects\npayload/hooks/test-alpha.sh\nWHEN-A-SUITE-CHANGES payload/hooks/test-pwalk.sh\n' > "$RFW/.claude/scanners-floor.txt"
commit_all "$RFW"
out="$(fire "$RFW" "git push")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "floor of 2" <<< "$out" \
  && check "#3183 a floor naming a walker the gate selects lets the push through" ok \
  || check "#3183 a floor naming a walker the gate selects lets the push through" "exit=$rc out=$out"
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\nexit 0\n' > "$RFW/payload/hooks/test-pwalk.sh"; commit_all "$RFW"
out="$(fire "$RFW" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-pwalk.sh" <<< "$out" \
  && check "#3183 a named walker that stops walking the checkout blocks the push, naming it" ok \
  || check "#3183 a named walker that stops walking the checkout blocks the push, naming it" "exit=$rc out=$out"
# The refusal says how a walker is recognised in the words the rule now has (claude-config#3662), and
# names the one way out a branch has when main stopped selecting the suite after the branch was cut:
# its floor still names the suite, and taking main in removes the line.
grep -q -F "its own code runs lib/checkout-root.sh" <<< "$out" \
  && check "#3662 the refusal says a walker is a suite whose own code runs the helper" ok \
  || check "#3662 the refusal says a walker is a suite whose own code runs the helper" "exit=$rc out=$out"
grep -q -F "bring main into this branch" <<< "$out" \
  && check "#3662 and tells a branch cut before main stopped selecting a suite to bring main in" ok \
  || check "#3662 and tells a branch cut before main stopped selecting a suite to bring main in" "exit=$rc out=$out"
# A walker that already passed on this exact tree is skipped like a scanner, and the line saying what
# ran counts only the walkers that ran: a retry that ran none must not say it included them.
RWP="$(pub_repo walkpass)"
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\npython3 - <<PY\nimport os\nfor b, d, n in os.walk("."):\n    pass\nPY\nexit 0\n' > "$RWP/payload/hooks/test-pwalk.sh"
chmod +x "$RWP/payload/hooks/test-pwalk.sh"
pub_publish "$RWP"
pub_branch "$RWP" add-suite; dl_armed "$RWP/tests/test-added.sh" added; commit_all "$RWP"
WPSTATE="$TMPROOT/walkpass-state"
out="$(SCANNERS_STATE_DIR="$WPSTATE" wn_fire "$RWP" "git push -u origin add-suite")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 of those walk the checkout" <<< "$out" \
  && check "#3183 a push adding a suite says the walker it ran" ok \
  || check "#3183 a push adding a suite says the walker it ran" "exit=$rc out=$out"
out="$(SCANNERS_STATE_DIR="$WPSTATE" wn_fire "$RWP" "git push -u origin add-suite")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "nothing was scanned" <<< "$out" && ! grep -q -F "walk the checkout" <<< "$out" \
  && check "#3183 and a retry that skipped it, having passed on this tree, does not say it was included" ok \
  || check "#3183 and a retry that skipped it, having passed on this tree, does not say it was included" "exit=$rc out=$out"
git -C "$RWP" checkout -q main

# --- claude-config#3662: a suite FINDS its checkout only when its own code RUNS lib/checkout-root.sh.
#     The helper's name inside text the suite hands to something else is not a run. Until
#     2026-11-25 any code line naming the helper counted, and the gate took
#     test-slack-drafts-only-gate-runners.sh for a walker on two mentions that are both text: a
#     fixture command it hands the Slack gate names the helper, and a heredoc names a lib program
#     holding that gate's own walk of a folder a command names. It walks nothing of the checkout,
#     and it was the slowest suite the gate ran (85 to 89 seconds of processor time alone, 3 runs
#     on 2026-11-25).
#     Measured 2026-11-25 on main: of the 68 suites whose code names the helper, 66 run it inside a
#     command substitution, and the 2 that never run it are that suite and the sync suite, which
#     copies the helper into a scratch lib by name.
#     One stand in per way the recogniser knows a suite reads the whole tree, so a tightening that
#     drops a real kind fails here by name (L247), beside the shapes that are only text.
RK="$(mkrepo kinds)"; mkdir -p "$RK/payload/hooks/lib"
printf 'import os\nfor b, d, n in os.walk("."):\n    pass\n' > "$RK/payload/hooks/kwalk-beside.py"
printf 'import pathlib\nfor p in pathlib.Path(".").rglob("*.sh"):\n    pass\n' > "$RK/payload/hooks/lib/kwalk-inlib.py"
kind(){   # $1 = name, then the suite's lines, one per argument
  local f="$RK/payload/hooks/test-k-$1.sh"; shift
  { printf '#!/usr/bin/env bash\n'; printf '%s\n' "$@"; printf 'exit 0\n'; } > "$f"; chmod +x "$f"
}
K_RUN='REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"'
K_WALK='python3 -c "import os, sys; list(os.walk(sys.argv[1]))" "$REPO"'
# Every way a walk is spelled, with the helper run inside a command substitution, as the real
# walkers run it.
kind oswalk "$K_RUN" "$K_WALK"
kind rglob "$K_RUN" 'python3 -c "import pathlib, sys; list(pathlib.Path(sys.argv[1]).rglob(sys.argv[2]))" "$REPO" "*.sh"'
kind find "$K_RUN" 'find "$REPO" \( -name .git -o -name worktrees \) -prune -o -type f -print >/dev/null'
kind beside "$K_RUN" 'SCAN="$DIR/kwalk-beside.py"' 'python3 "$SCAN" "$REPO" >/dev/null'
kind inlib "$K_RUN" 'AUDIT="$DIR/lib/kwalk-inlib.py"' 'python3 "$AUDIT" "$REPO" >/dev/null'
# Every way the helper is run: behind a default, in backticks, inside another substitution, as a
# command of its own (alone, after another command, as a condition, on the line after the
# substitution opens), sourced, and through a variable holding its path.
kind default 'REPO="${KIND_ROOT:-$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)}"' "$K_WALK"
kind backtick 'REPO=`bash "$DIR/lib/checkout-root.sh" "$DIR/.."`' "$K_WALK"
kind nested 'REPO="$(bash "$(dirname "$HOOK")/lib/checkout-root.sh" "$(dirname "$HOOK")")"' "$K_WALK"
kind ownline 'bash "$DIR/lib/checkout-root.sh" "$DIR/.." > "$T/root" 2>/dev/null' 'read -r REPO < "$T/root"' "$K_WALK"
kind chained 'cd "$DIR" && bash lib/checkout-root.sh "$DIR/.." > "$T/root"' 'read -r REPO < "$T/root"' "$K_WALK"
kind tested 'if ! bash "$DIR/lib/checkout-root.sh" "$DIR/.." > "$T/root" 2>/dev/null; then exit 0; fi' 'read -r REPO < "$T/root"' "$K_WALK"
kind split 'REPO="$(' '  bash "$DIR/lib/checkout-root.sh" "$DIR/.."' ')"' "$K_WALK"
kind sourced '. "$DIR/lib/checkout-root.sh"' "$K_WALK"
kind heldvar 'HELPER="$DIR/lib/checkout-root.sh"' 'REPO="$(bash "$HELPER" "$DIR/..")"' "$K_WALK"
# The two ways a suite lists the repository's files, which every push runs.
kind lsfiles 'git ls-files "*.sh" >/dev/null'
kind repofiles 'bash "$DIR/lib/repo-files.sh" . "*.sh" >/dev/null'
# Text only. The first is the runners suite's own shape, its line naming the helper copied from
# that suite: commands in a list handed to another gate, and a lib program that walks named in a
# heredoc. The second names the helper every other way that is not a run: among the lib files it
# copies to a scratch folder, in a pattern, and in two messages, and it walks that scratch folder.
kind fixturetext \
  'for c in "bash $T/plain.sh" \' \
  "         \"cat > \$T/h.py <<'EOF'" \
  'print(2)' \
  'EOF' \
  'python3 $T/h.py" "bash $DIR/lib/checkout-root.sh $DIR/.." "source $DIR/lib/checkout-root.sh; ls" \' \
  '         "curl -s https://example.invalid/x"; do' \
  '  run_bash "$c"' \
  'done' \
  "cat > \"\$T/where.py\" <<'PY'" \
  'print("ok" if where == {"kwalk-inlib.py"} else "no")' \
  'PY'
kind nametext \
  'python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$T/lib" kill-tree.sh whole-number.sh \' \
  '  load-average.sh checkout-root.sh >/dev/null' \
  'cp "$DIR/lib/checkout-root.sh" "$T/lib/"' \
  'case "$body" in *"lib/checkout-root.sh"*) uses=yes ;; *) uses=no ;; esac' \
  'no_checkout="this suite is not in a checkout (lib/checkout-root.sh found none above $DIR)"' \
  'check_eq "each suite asks lib/checkout-root.sh" \' \
  '  "yes" "$uses"' \
  'python3 -c "import os, sys; list(os.walk(sys.argv[1]))" "$T/lib"'
commit_all "$RK"
_kl="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$RK" | SCANNERS_LIST=1 bash "$H" 2>&1)"
for _k in oswalk rglob find beside inlib; do
  grep -q -x "WHEN-A-SUITE-CHANGES payload/hooks/test-k-$_k.sh" <<< "$_kl" \
    && check "#3662 a suite that runs the helper and walks the tree ($_k) is still a walker" ok \
    || check "#3662 a suite that runs the helper and walks the tree ($_k) is still a walker" "got=$_kl"
done
for _k in default backtick nested ownline chained tested split sourced heldvar; do
  grep -q -x "WHEN-A-SUITE-CHANGES payload/hooks/test-k-$_k.sh" <<< "$_kl" \
    && check "#3662 a suite that runs the helper another way ($_k) and walks is still a walker" ok \
    || check "#3662 a suite that runs the helper another way ($_k) and walks is still a walker" "got=$_kl"
done
for _k in lsfiles repofiles; do
  grep -q -x "SUITE payload/hooks/test-k-$_k.sh" <<< "$_kl" \
    && check "#3662 a suite that lists the repository's files ($_k) is still a scanner every push runs" ok \
    || check "#3662 a suite that lists the repository's files ($_k) is still a scanner every push runs" "got=$_kl"
done
grep -q 'test-k-fixturetext[.]sh' <<< "$_kl" \
  && check "#3662 a suite naming the helper only in a command it hands another gate is not taken for a walker" "got=$_kl" \
  || check "#3662 a suite naming the helper only in a command it hands another gate is not taken for a walker" ok
grep -q 'test-k-nametext[.]sh' <<< "$_kl" \
  && check "#3662 nor one naming it only as a file to copy, in a pattern and in messages, while walking a scratch folder" "got=$_kl" \
  || check "#3662 nor one naming it only as a file to copy, in a pattern and in messages, while walking a scratch folder" ok
# The stand ins are 16 selected and 2 not, so a listing that came back empty or refused cannot pass
# the two absence checks above unseen (L98).
[ "$(grep -c 'test-k-' <<< "$_kl")" -eq 16 ] \
  && check "#3662 and the listing those were read from names all 16 stand ins that read the tree" ok \
  || check "#3662 and the listing those were read from names all 16 stand ins that read the tree" "got=$_kl"

# --- claude-config#3160: the Slack alert guard is retired, and with it the step that ran its suite
#     before any push changing a file in its folder (#2834). A branch cut before the retirement can
#     still carry such a file; the gate now judges it with the scanners alone, never refusing the
#     push for a guard suite the tree no longer holds. Whether the file belongs is the sync's
#     question (a deletion is not undone by a stale copy), not this gate's.
RG="$(pub_repo retired-guard)"
pub_publish "$RG"
pub_branch "$RG" stale; mkdir -p "$RG/payload/mods/slack-alert-guard/hooks"
printf 'export const x = 1\n' > "$RG/payload/mods/slack-alert-guard/hooks/x.ts"; commit_all "$RG"
out="$(wn_fire "$RG" "git push -u origin stale")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 whole tree scan(s) passed" <<< "$out" \
  && check "#3160 a push carrying a file in the retired guard's folder runs no guard suite and is judged by the scanners alone" ok \
  || check "#3160 a push carrying a file in the retired guard's folder runs no guard suite and is judged by the scanners alone" "exit=$rc out=$out"
git -C "$RG" checkout -q main

# --- PUSHES TAKE TURNS AT THE SCAN (claude-config#3536). Every push started every scanner at once,
#     and nothing spaced two pushes apart, so several agents pushing on a loaded Mac each ran the
#     whole selection beside the others' and every one of them was starved: on the night of
#     2026-11-23 seven pushes from five agents were stopped at the hard stop of 160 seconds, and two
#     more on 2026-11-25. Now one push at a time on this Mac scans, through the queue the full suite
#     runs already take turns in (lib/merge-turn.sh), and a push waits its turn inside the time the
#     gate has. Proved by condition, never a stopwatch (L290): the first push's scanner holds until
#     this suite releases it, and the second push's budget is made to end, by the file this suite
#     writes, while the first still holds the turn. Today the second push starts its own scanner at
#     once beside the first's; it must instead start nothing and refuse, saying it waited.
TURNSTATE="$TMPROOT/turn-state"
RTA="$(mkrepo turn-first)"; HOLDTA="$TMPROOT/hold-3536a"; : > "$HOLDTA"
add_held_scanner "$RTA" lambda "$HOLDTA" 0; commit_all "$RTA"
RTB="$(mkrepo turn-second)"; MU_COUNT="$TMPROOT/mu-3536.count"
add_counting_scanner "$RTB" mu "$MU_COUNT"; commit_all "$RTB"
TURN_B_ENDS="$TMPROOT/turn-b-ends"; : > "$TURN_B_ENDS"
turnfire_b(){ SCANNERS_STATE_DIR="$TURNSTATE" SCANNERS_BUDGET_SECONDS=20 SCANNERS_BUDGET_ENDS_WHEN="$TURN_B_ENDS" SCANNERS_BUDGET_ENDS_NOT_BEFORE=2 fire "$@"; }
# A push that must go through gets the gate's own budget, as every passing case here does, never an
# early end: that would fail a slow machine as out of time (L290).
turnfire_ok(){ SCANNERS_STATE_DIR="$TURNSTATE" fire "$@"; }
( SCANNERS_STATE_DIR="$TURNSTATE" SCANNERS_BUDGET_SECONDS=50 fire "$RTA" "git push" > "$TMPROOT/turn-a.out"; echo $? > "$TMPROOT/turn-a.rc" ) &
_turn_a=$!
if hang_wait '[ -s "$TMPROOT/lambda.pid" ]'; then
  note_held lambda
  o3536b="$(turnfire_b "$RTB" "git push")"; c3536b=$?
  # A scanner that never ran wrote no count file at all, which counted reads as nothing.
  _mu="$(counted "$MU_COUNT")"
  [ "$c3536b" -eq 2 ] && [ "${_mu:-0}" = "0" ] \
    && check "#3536 a push while another push's scan holds the turn starts no scanner of its own and is refused" ok \
    || check "#3536 a push while another push's scan holds the turn starts no scanner of its own and is refused" "exit=$c3536b mu runs=$(counted "$MU_COUNT") out=$o3536b"
  grep -q '^PUSH BLOCKED: out of time, and not a finding\. This push waited ' <<< "$o3536b" \
    && check "#4359 and opens in the words for time that ran out, apart from a finding's" ok \
    || check "#4359 and opens in the words for time that ran out, apart from a finding's" "out=$o3536b"
  grep -q 'waited .* for its turn behind another push' <<< "$o3536b" && grep -q 'turn-first' <<< "$o3536b" \
    && grep -q 'Send the same push again' <<< "$o3536b" && ! grep -q 'did not finish in' <<< "$o3536b" \
    && check "#3536 and says it waited its turn behind the named checkout's push, and that the push can be sent again" ok \
    || check "#3536 and says it waited its turn behind the named checkout's push, and that the push can be sent again" "out=$o3536b"
  # A listing runs no scanner, so it takes no turn: with the turn held and the same early end, a
  # listing that waited would be refused at it.
  o3536l="$(SCANNERS_LIST=1 turnfire_b "$RTB" "git push")"; c3536l=$?
  [ "$c3536l" -eq 0 ] && grep -q '^SUITE .*test-mu.sh' <<< "$o3536l" \
    && check "#3536 a listing of the scanners takes no turn and answers while another push scans" ok \
    || check "#3536 a listing of the scanners takes no turn and answers while another push scans" "exit=$c3536l out=$o3536l"
else
  check "#3536 the first push's scanner started" "it never recorded its process id; first push: $(cat "$TMPROOT/turn-a.out" 2>/dev/null)"
fi
rm -f "$HOLDTA"
wait "$_turn_a"
[ "$(cat "$TMPROOT/turn-a.rc" 2>/dev/null)" = "0" ] \
  && check "#3536 the push holding the turn goes through once its scan finishes" ok \
  || check "#3536 the push holding the turn goes through once its scan finishes" "exit=$(cat "$TMPROOT/turn-a.rc" 2>/dev/null) out=$(cat "$TMPROOT/turn-a.out" 2>/dev/null)"
# Once the turn is free the same push takes it and is scanned.
rm -f "$TURN_B_ENDS"
o3536b2="$(turnfire_ok "$RTB" "git push")"; c3536b2=$?
[ "$c3536b2" -eq 0 ] && [ "$(counted "$MU_COUNT")" = "1" ] \
  && check "#3536 once the turn is free the waiting push takes it and is scanned" ok \
  || check "#3536 once the turn is free the waiting push takes it and is scanned" "exit=$c3536b2 mu runs=$(counted "$MU_COUNT") out=$o3536b2"

# A HOLDER THAT DIED NEVER BLOCKS THE NEXT (L409, L617). Proved by killing a real holder rather
# than by a ticket written by hand: a push holding the turn has its whole run killed, as the hard stop
# does, and leaves its ticket behind; the next push passes over it and is scanned.
RTC="$(mkrepo turn-killed)"; HOLDTC="$TMPROOT/hold-3536c"; : > "$HOLDTC"
add_held_scanner "$RTC" nu "$HOLDTC" 0; commit_all "$RTC"
( SCANNERS_STATE_DIR="$TURNSTATE" SCANNERS_BUDGET_SECONDS=50 fire "$RTC" "git push" > /dev/null; echo $? > "$TMPROOT/turn-c.rc" ) &
_turn_c=$!
_tc_pid=""
if hang_wait '[ -s "$TMPROOT/nu.pid" ]'; then
  note_held nu
  for _tf in "$TURNSTATE"/turn/*/[0-9]*; do
    case "$_tf" in *.head) continue ;; esac
    _tc_pid="$(awk '$1 == "pid" { print $2; exit }' "$_tf" 2>/dev/null)"
  done
fi
if [ -n "$_tc_pid" ] && kill -0 "$_tc_pid" 2>/dev/null; then
  kill -KILL -- "-$_tc_pid" 2>/dev/null || kill -KILL "$_tc_pid" 2>/dev/null
  wait "$_turn_c"
  printf 'changed\n' > "$RTB/payload/hooks/changed-3536.sh"; commit_all "$RTB"
  o3536d="$(turnfire_ok "$RTB" "git push")"; c3536d=$?
  [ "$c3536d" -eq 0 ] && [ "$(counted "$MU_COUNT")" = "2" ] \
    && check "#3536 a push whose holder was killed mid scan is not blocked by the ticket it left" ok \
    || check "#3536 a push whose holder was killed mid scan is not blocked by the ticket it left" "exit=$c3536d mu runs=$(counted "$MU_COUNT") out=$o3536d"
else
  check "#3536 a push holding the turn left a ticket naming its run" "no live pid found in $(ls -R "$TURNSTATE/turn" 2>/dev/null | tr '\n' ' ')"
  wait "$_turn_c"
fi
rm -f "$HOLDTC"

# A GATE KILLED OUTRIGHT DOES NOT LEAVE ITS RUN HOLDING THE TURN (claude-config#4359). The gate's
# own process is killed with a signal it cannot act on, while its run waits on a held scanner with
# the budget the gate ships with. The run is found by the process id on the turn's ticket and the
# gate by being that run's parent. The gate's timer must then end the run. That it was ended, and
# did not end because its scan finished, is read from the file the held scanner keeps for as long
# as it holds and removes when it finishes. State and temporary folders of its own, since a gate
# killed this way leaves its ticket and its folder behind.
RTK="$(mkrepo gate-killed)"; HOLDTK="$TMPROOT/hold-4359k"; : > "$HOLDTK"
add_held_scanner "$RTK" xi "$HOLDTK" 0; commit_all "$RTK"
READYTK="$(budget_ready "$RTK")"
mkdir -p "$TMPROOT/gate-killed-tmp"
( TMPDIR="$TMPROOT/gate-killed-tmp" SCANNERS_STATE_DIR="$TMPROOT/gate-killed-state" fire "$RTK" "git push" > /dev/null; echo $? > "$TMPROOT/gate-killed.rc" ) &
_gk_bg=$!
_gk_run=""; _gk_gate=""
if hang_wait '[ -e "$READYTK" ]'; then
  note_held xi
  for _tf in "$TMPROOT"/gate-killed-state/turn/*/[0-9]*; do
    case "$_tf" in *.head) continue ;; esac
    _gk_run="$(awk '$1 == "pid" { print $2; exit }' "$_tf" 2>/dev/null)"
  done
  [ -n "$_gk_run" ] && _gk_gate="$(ps -o ppid= -p "$_gk_run" 2>/dev/null | tr -d ' ')"
fi
# Pid 1 is launchd, which a gate whose parent has gone is handed to, so it is never the gate.
if _wn_got="$(whole_above_zero "$_gk_gate")" && [ "$_wn_got" != 1 ]; then _gk_gate="$_wn_got"; else _gk_gate=""; fi
if [ -n "$_gk_run" ] && [ -n "$_gk_gate" ] && kill -0 "$_gk_run" 2>/dev/null; then
  kill -KILL "$_gk_gate" 2>/dev/null
  if hang_wait '! kill -0 "$_gk_run" 2>/dev/null' && [ -e "$READYTK" ] && [ -e "$HOLDTK" ]; then
    check "#4359 a gate killed outright has its run ended by its timer, while the scanner it waited on still holds" ok
  else
    check "#4359 a gate killed outright has its run ended by its timer, while the scanner it waited on still holds" "run pid $_gk_run still running: $(kill -0 "$_gk_run" 2>/dev/null && echo yes || echo no), its scanner still holding: $([ -e "$READYTK" ] && echo yes || echo no)"
    kill -KILL -- "-$_gk_run" 2>/dev/null || kill -KILL "$_gk_run" 2>/dev/null
  fi
else
  check "#4359 a push waiting on a held scanner left a ticket naming its run, whose parent is its gate" "run='${_gk_run:-none}' gate='${_gk_gate:-none}' in $(ls -R "$TMPROOT/gate-killed-state/turn" 2>/dev/null | tr '\n' ' ')"
fi
rm -f "$HOLDTK"
wait "$_gk_bg" 2>/dev/null
held_gone xi || check "#4359 and the scanner that gate had started ends once it is let go" "pid $(cat "$TMPROOT/xi.pid" 2>/dev/null) still running"

# A GATE KILLED OUTRIGHT LEAVES NO SCANNER WITHOUT A KEY RUNNING INTO THE NEXT PUSH (claude-config#4809).
# Without a key for what its scanners read, a gate's scanners are its own to stop, and a gate killed
# outright stops nothing. Staged with a copy of the gate whose listing of the files that differ from
# the commit fails, so it has no key, carrying the libraries a real push loads, and a held scanner
# that writes down, as it starts, whether the copy an earlier push started is still running. The gate
# is killed as in the case above; the next push must have stopped that copy before it starts its own.
F4809="$TMPROOT/fakehooks-4809"; mkdir -p "$F4809/lib"
cp "$H" "$F4809/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$F4809/lib" push-scope.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js push-changes.sh suite-arms-check.sh hook-notice.sh load-average.sh merge-turn.sh pid-lock.sh recorded-pid.sh \
  || check "#4809 the install of the keyless gate's helpers" "the install refused"
cat > "$F4809/lib/repo-files.sh" <<EOF
#!/usr/bin/env bash
case "\$1" in --uncommitted|--changed) echo "repo-files: git could not list the files under \$2 that are not committed." >&2; exit 1 ;; esac
exec bash "$DIR/lib/repo-files.sh" "\$@"
EOF
S4809="$TMPROOT/keyless-killed-state"; mkdir -p "$TMPROOT/keyless-killed-tmp"
R4809="$(mkrepo keyless-killed)"; HOLD4809="$TMPROOT/hold-4809"; : > "$HOLD4809"; READY4809="$TMPROOT/keyless-killed.ready"
cat > "$R4809/payload/hooks/test-rho.sh" <<EOF
#!/usr/bin/env bash
git ls-files '*.sh' >/dev/null
prev="\$(cat "$TMPROOT/rho.pid" 2>/dev/null)"
if [ -n "\$prev" ] && kill -0 "\$prev" 2>/dev/null; then echo beside >> "$TMPROOT/rho.starts"; else echo alone >> "$TMPROOT/rho.starts"; fi
echo \$\$ > "$TMPROOT/rho.pid"
echo \$\$ >> "$HELD_PIDS"
: > "$READY4809"
n=0
while [ -e "$HOLD4809" ] && [ "\$n" -lt 1200 ]; do sleep 0.1; n=\$((n+1)); done
rm -f "$READY4809"
exit 0
EOF
chmod +x "$R4809/payload/hooks/test-rho.sh"; commit_all "$R4809"
fire4809(){ TMPDIR="$TMPROOT/keyless-killed-tmp" SCANNERS_STATE_DIR="$S4809" H="$F4809/scanners-before-push.sh" fire "$@"; }
( fire4809 "$R4809" "git push" > /dev/null ) &
_kk_bg=$!
_kk_run=""; _kk_gate=""; _kk_scan=""
if hang_wait '[ -e "$READY4809" ]'; then
  _kk_scan="$(cat "$TMPROOT/rho.pid" 2>/dev/null)"
  for _tf in "$S4809"/turn/*/[0-9]*; do
    case "$_tf" in *.head) continue ;; esac
    _kk_run="$(awk '$1 == "pid" { print $2; exit }' "$_tf" 2>/dev/null)"
  done
  [ -n "$_kk_run" ] && _kk_gate="$(ps -o ppid= -p "$_kk_run" 2>/dev/null | tr -d ' ')"
fi
if _wn_got="$(whole_above_zero "$_kk_gate")" && [ "$_wn_got" != 1 ]; then _kk_gate="$_wn_got"; else _kk_gate=""; fi
if [ -n "$_kk_run" ] && [ -n "$_kk_gate" ] && [ -n "$_kk_scan" ]; then
  grep -q -x "owner $_kk_run" "$S4809"/unkeyed/* 2>/dev/null \
    && check "#4809 a scanner started without a key is recorded under a run key naming the gate run that started it" ok \
    || check "#4809 a scanner started without a key is recorded under a run key naming the gate run that started it" "run=$_kk_run records: $(cat "$S4809"/unkeyed/* 2>/dev/null | tr '\n' ' ')"
  kill -KILL "$_kk_gate" 2>/dev/null
  hang_wait '! kill -0 "$_kk_run" 2>/dev/null' \
    || check "#4809 the killed gate's run is ended by its timer" "run pid $_kk_run still running"
  wait "$_kk_bg" 2>/dev/null
  # Seen running once its gate and run have gone, so the stop below can only be the next push's.
  kill -0 "$_kk_scan" 2>/dev/null \
    && check "#4809 the scanner a killed gate started without a key is still running once that gate has gone" ok \
    || check "#4809 the scanner a killed gate started without a key is still running once that gate has gone" "pid $_kk_scan had already ended"
  ( fire4809 "$R4809" "git push" > "$TMPROOT/keyless-killed.out2"; echo $? > "$TMPROOT/keyless-killed.rc2" ) &
  _kk_bg2=$!
  hang_wait '[ "$(grep -c . "$TMPROOT/rho.starts" 2>/dev/null)" -ge 2 ]'
  [ "$(sed -n 2p "$TMPROOT/rho.starts" 2>/dev/null)" = alone ] \
    && check "#4809 the next push stops the scanner a killed gate started without a key before it starts its own" ok \
    || check "#4809 the next push stops the scanner a killed gate started without a key before it starts its own" "its scanner started $(sed -n 2p "$TMPROOT/rho.starts" 2>/dev/null || echo never) the earlier one, pid $_kk_scan running now: $(kill -0 "$_kk_scan" 2>/dev/null && echo yes || echo no)"
  rm -f "$HOLD4809"
  wait "$_kk_bg2" 2>/dev/null
  [ "$(cat "$TMPROOT/keyless-killed.rc2" 2>/dev/null)" = 0 ] && grep -q 'stopped 1 scanner(s) an earlier push had started without a key' "$TMPROOT/keyless-killed.out2" \
    && check "#4809 and the push goes through saying what it stopped" ok \
    || check "#4809 and the push goes through saying what it stopped" "exit=$(cat "$TMPROOT/keyless-killed.rc2" 2>/dev/null) out=$(head -c 900 "$TMPROOT/keyless-killed.out2" 2>/dev/null)"
  [ -z "$(ls -A "$S4809/unkeyed" 2>/dev/null)" ] \
    && check "#4809 and no record of a run without a key is left once both pushes have gone" ok \
    || check "#4809 and no record of a run without a key is left once both pushes have gone" "left: $(cat "$S4809"/unkeyed/* 2>/dev/null | tr '\n' ' ')"
else
  check "#4809 a keyless push waiting on a held scanner left a ticket naming its run, whose parent is its gate" "run='${_kk_run:-none}' gate='${_kk_gate:-none}' scanner='${_kk_scan:-none}'"
  rm -f "$HOLD4809"; wait "$_kk_bg" 2>/dev/null
fi
rm -f "$HOLD4809"
[ -n "$_kk_scan" ] && { hang_wait '! kill -0 "$_kk_scan" 2>/dev/null' || kill -KILL "$_kk_scan" 2>/dev/null; }

# THE RUNS OF A GATE RUN STILL GOING ARE NEVER STOPPED (claude-config#4809). Staged as a record whose
# gate run is this suite's own shell, alive, and whose run is a held process leading a session of its
# own, its command line naming its folder as a gate's run does. A push must leave both alone.
LIVE4809="$TMPROOT/keyless-live-run"; HOLDL4809="$TMPROOT/hold-4809-live"; mkdir -p "$LIVE4809" "$S4809/unkeyed"; : > "$HOLDL4809"
_kl_pid="$(perl -e 'use POSIX (); my $pid = fork(); exit 1 unless defined $pid;
  if ($pid == 0) { POSIX::setsid(); open(STDIN, "<", "/dev/null"); open(STDOUT, ">", "/dev/null"); open(STDERR, ">", "/dev/null");
    exec("bash", "-c", q{n=0; while [ -e "$1" ] && [ "$n" -lt 1200 ]; do sleep 0.1; n=$((n+1)); done}, "staged-run", @ARGV); exit 127 }
  print $pid' "$HOLDL4809" "$LIVE4809")"
printf '%s' "$_kl_pid" > "$LIVE4809/pid"; date +%s > "$LIVE4809/started"; echo "$_kl_pid" >> "$HELD_PIDS"
printf 'owner %s\nstartc %s\nrun %s\n' "$$" "$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$$" | sed -e 's/^ *//' -e 's/ *$//')" "$LIVE4809" > "$S4809/unkeyed/live.staged"
fire4809 "$R4809" "git push" > "$TMPROOT/keyless-live.out"; _kl_rc=$?
if [ -n "$_kl_pid" ] && kill -0 "$_kl_pid" 2>/dev/null && [ -f "$S4809/unkeyed/live.staged" ]; then
  check "#4809 a push leaves the runs of a gate run still going, and their record" ok
else
  check "#4809 a push leaves the runs of a gate run still going, and their record" "exit=$_kl_rc staged run pid ${_kl_pid:-none} running: $(kill -0 "$_kl_pid" 2>/dev/null && echo yes || echo no) record there: $([ -f "$S4809/unkeyed/live.staged" ] && echo yes || echo no)"
fi
rm -f "$HOLDL4809"
[ -n "$_kl_pid" ] && { hang_wait '! kill -0 "$_kl_pid" 2>/dev/null' || kill -KILL -- "-$_kl_pid" 2>/dev/null; }

# A PUSH REFUSED AFTER IT STOPPED AN EARLIER PUSH'S SCANNER SAYS SO TOO (claude-config#4809). Staged
# as a record whose gate run has ended (a process this suite started and waited for) over a held
# run, and a push whose own scanner fails.
DEAD4809="$TMPROOT/keyless-dead-run"; HOLDD4809="$TMPROOT/hold-4809-dead"; mkdir -p "$DEAD4809"; : > "$HOLDD4809"
_kd_pid="$(perl -e 'use POSIX (); my $pid = fork(); exit 1 unless defined $pid;
  if ($pid == 0) { POSIX::setsid(); open(STDIN, "<", "/dev/null"); open(STDOUT, ">", "/dev/null"); open(STDERR, ">", "/dev/null");
    exec("bash", "-c", q{n=0; while [ -e "$1" ] && [ "$n" -lt 1200 ]; do sleep 0.1; n=$((n+1)); done}, "staged-run", @ARGV); exit 127 }
  print $pid' "$HOLDD4809" "$DEAD4809")"
printf '%s' "$_kd_pid" > "$DEAD4809/pid"; date +%s > "$DEAD4809/started"; echo "$_kd_pid" >> "$HELD_PIDS"
: & _kd_owner=$!; wait "$_kd_owner"
printf 'owner %s\nstartc \nrun %s\n' "$_kd_owner" "$DEAD4809" > "$S4809/unkeyed/dead.staged"
RF4809="$(mkrepo keyless-refused)"; add_scanner "$RF4809" sigma 1; commit_all "$RF4809"
o4809f="$(fire4809 "$RF4809" "git push" 2>&1)"; c4809f=$?
if [ "$c4809f" -eq 2 ] && grep -q 'stopped 1 scanner(s) an earlier push had started without a key' <<< "$o4809f" \
   && hang_wait '! kill -0 "$_kd_pid" 2>/dev/null'; then
  check "#4809 a push refused after it stopped an earlier push's scanner says it stopped it" ok
else
  check "#4809 a push refused after it stopped an earlier push's scanner says it stopped it" "exit=$c4809f staged run running: $(kill -0 "$_kd_pid" 2>/dev/null && echo yes || echo no) out=${o4809f:0:900}"
fi
rm -f "$HOLDD4809" "$S4809/unkeyed/dead.staged"
[ -n "$_kd_pid" ] && { hang_wait '! kill -0 "$_kd_pid" 2>/dev/null' || kill -KILL -- "-$_kd_pid" 2>/dev/null; }

# A SCANNER RUN THAT COULD NOT BE RECORDED STILL RUNS, AND THE PUSH SAYS SO (claude-config#4809). The
# folder for the records is a plain file here, so nothing can be written into it.
S4809u="$TMPROOT/keyless-unrecorded-state"; mkdir -p "$S4809u"; : > "$S4809u/unkeyed"
RU4809="$(mkrepo keyless-unrecorded)"; add_scanner "$RU4809" tau 0; commit_all "$RU4809"
o4809u="$(TMPDIR="$TMPROOT/keyless-killed-tmp" SCANNERS_STATE_DIR="$S4809u" H="$F4809/scanners-before-push.sh" fire "$RU4809" "git push" 2>&1)"; c4809u=$?
[ "$c4809u" -eq 0 ] && grep -q '1 whole tree scan(s) passed' <<< "$o4809u" \
  && grep -q "could not be recorded in ${S4809u}/unkeyed" <<< "$o4809u" \
  && check "#4809 a scanner run that could not be recorded still runs, and the push names the folder it could not write" ok \
  || check "#4809 a scanner run that could not be recorded still runs, and the push names the folder it could not write" "exit=$c4809u out=${o4809u:0:900}"

# A LIVE HOLDER STUCK PAST THE HARD STOP is passed over (L523): no gate run lives past the hard
# stop's cap from its start (a setting the gate sets, not a measurement), so a ticket that has held
# the turn longer is not a push being scanned. Staged with a live process this suite owns and a mark
# saying it took the turn long before.
sleep 300 </dev/null >/dev/null 2>&1 &
_stuck=$!
_stuck_dir=""
for _sd in "$TURNSTATE"/turn/*/; do [ -d "$_sd" ] && { _stuck_dir="$_sd"; break; }; done
if [ -n "$_stuck_dir" ]; then
  printf 'pr %s\npid %s\nstart %s\njoined %s\norder 2\n' "stuck-checkout" "$_stuck" "$(ps -o lstart= -p "$_stuck" | sed -e 's/^ *//' -e 's/ *$//')" "$(( $(date +%s) - 1000 ))" > "${_stuck_dir}999"
  printf '%s %s\n' "$(( $(date +%s) - 1000 ))" "$_stuck" > "${_stuck_dir}999.head"
  printf 'changed again\n' > "$RTB/payload/hooks/changed-3536.sh"; commit_all "$RTB"
  o3536s="$(turnfire_ok "$RTB" "git push")"; c3536s=$?
  [ "$c3536s" -eq 0 ] && [ "$(counted "$MU_COUNT")" = "3" ] && [ ! -e "${_stuck_dir}999" ] \
    && check "#3536 a live holder that has held the turn past the hard stop is passed over, and its ticket removed" ok \
    || check "#3536 a live holder that has held the turn past the hard stop is passed over, and its ticket removed" "exit=$c3536s mu runs=$(counted "$MU_COUNT") ticket left=$([ -e "${_stuck_dir}999" ] && echo yes || echo no) out=$o3536s"
  grep -q 'stuck-checkout' <<< "$o3536s" \
    && check "#3536 and the push says which holder it passed over" ok \
    || check "#3536 and the push says which holder it passed over" "out=$o3536s"
else
  check "#3536 the gate keeps its turn in a folder under its state folder" "found none under $TURNSTATE/turn"
fi
kill -9 "$_stuck" 2>/dev/null; wait "$_stuck" 2>/dev/null

# --- a push carrying a second copy of the settings lookup is refused (claude-config#3859). The scan
#     that keeps lib/settings-file.sh the only lookup reads every suite the payload ships, so a copy
#     in any one of them fails it. The fixture holds the real suite, the shell libraries it loads,
#     and plain suites enough to clear that suite's own floor on how many it must have read, so the
#     planted copy is all that differs between the two pushes. The first push must say a scan RAN:
#     going through is also what a gate that never selected the suite does (L98).
R3859="$(mkrepo settingscopy)"
: > "$R3859/claude-sync"
mkdir -p "$R3859/payload/hooks/lib"
cp "$DIR"/lib/*.sh "$R3859/payload/hooks/lib/"
cp "$DIR/test-settings-file.sh" "$R3859/payload/hooks/test-settings-file.sh"
_i3859=1
while [ "$_i3859" -le 55 ]; do add_plain "$R3859" "pad$_i3859"; _i3859=$(( _i3859 + 1 )); done
commit_all "$R3859"
o3859a="$(fire "$R3859" "git push")"; c3859a=$?
[ "$c3859a" -eq 0 ] && grep -q -F '1 whole tree scan(s) passed' <<< "$o3859a" \
  && check "#3859 with every suite asking the shared settings lookup, the settings file suite is run and the push goes through" ok \
  || check "#3859 with every suite asking the shared settings lookup, the settings file suite is run and the push goes through" "exit=$c3859a out=$o3859a"
# The spelling is handed to printf apart from the path before it, so no line of this suite holds
# the copy it plants, which the real scan would report here.
printf '#!/usr/bin/env bash\nSETTINGS="$DIR/../%s"\necho "plain ownlookup ran"\nexit 0\n' "settings.hooks.json" > "$R3859/payload/hooks/test-ownlookup.sh"
commit_all "$R3859"
o3859b="$(fire "$R3859" "git push")"; c3859b=$?
[ "$c3859b" -eq 2 ] && check "#3859 a push carrying a second copy of the settings lookup is refused" ok \
  || check "#3859 a push carrying a second copy of the settings lookup is refused" "exit=$c3859b out=$o3859b"
grep -q -F '=== payload/hooks/test-settings-file.sh ' <<< "$o3859b" && grep -q -F 'its own copy of the settings lookup' <<< "$o3859b" \
  && check "#3859 and the refusal names the settings file suite and the copy it found" ok \
  || check "#3859 and the refusal names the settings file suite and the copy it found" "out=$o3859b"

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
state_rel=".claude/state/scanners-passed"
[ -f "$FAKEHOME/$state_rel/$(fx_key "$RK2")/$(git -C "$RK2" rev-parse 'HEAD^{tree}').txt" ] && check "the leak guard watches the folder the gate writes to by default" ok \
  || check "the leak guard watches the folder the gate writes to by default" "gate wrote: $(cd "$FAKEHOME" && find . -type f | tr '\n' ' ')"
REAL_STATE="$HOME/$state_rel"
_leaked=""
for _fx in "$TMPROOT"/*/; do
  [ -e "$_fx/.git" ] || continue
  _fx_key="$(fx_key "$_fx")"
  # The folder a record is kept in since #1910, and the single file it was before, both looked for.
  [ -e "$REAL_STATE/$_fx_key.txt" ] && { _leaked="$_leaked $(basename "$_fx")"; rm -f "$REAL_STATE/$_fx_key.txt"; }
  [ -d "$REAL_STATE/$_fx_key" ] && { _leaked="$_leaked $(basename "$_fx")"; rm -rf "${REAL_STATE:?}/${_fx_key:?}"; }
done
[ -z "$_leaked" ] && check "no fixture wrote a pass record into the real state folder" ok \
  || check "no fixture wrote a pass record into the real state folder" "these did, and were removed:$_leaked"

# --- no gate call ran into its call deadline (claude-config#1889). Each one that did has already
#     failed its own exit code check; this names them together, by fixture and command, so a gate
#     that has started to hang is one line to read rather than a scatter of exit=124.
[ ! -s "$FIRE_DEADLINE_LOG" ] && check "no gate call ran past its ${FIRE_DEADLINE} second call deadline" ok \
  || check "no gate call ran past its ${FIRE_DEADLINE} second call deadline" "these were stopped there: $(tr '\n' ';' < "$FIRE_DEADLINE_LOG")"

reap_held
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
