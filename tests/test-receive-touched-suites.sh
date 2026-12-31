#!/usr/bin/env bash
# Which suites a receive runs (claude-config#4432).
#
# A whole run of the installed suites can outlast the receive's limit on a busy Mac (DESIGN.md), so a
# receive runs only the installed suites the files it wrote touch, picked by the rule the merge
# helper shares (lib/touched-suites.sh), and the nightly full run checks every suite.
#
# Everything runs as a fixture home: CLAUDE_HOME and SYNC_REPO are throwaways in WORK, the repository
# is a git repository so its list of files can be read, and the REAL runner and its library are
# installed by the pull.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../claude-sync"
PAY="$HERE/../payload/hooks"
. "$PAY/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2 = a command string that succeeds when the check holds  [$3 = output to show]
  if eval "$2"; then pass=$((pass + 1)); else
    fail=$((fail + 1)); echo "FAIL: $1"
    [ -n "${3:-}" ] && printf '%s\n' "$3" | sed -n '1,40p' | sed 's/^/    /'
  fi
  return 0
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/receive-touched.XXXXXX")"
WORK="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

export SYNC_SCRATCH_ROOT="$WORK/scratch-root"; mkdir -p "$SYNC_SCRATCH_ROOT"
export SYNC_MANAGED_SETTINGS="$WORK/managed-settings.json"
printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
export SYNC_CLAUDE_BIN="$WORK/no-such-claude" SYNC_GH="$WORK/no-such-gh" SYNC_RTK_BIN="$WORK/no-such-rtk"
export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
export SYNC_LOG_FILE="$WORK/sync.log"
export SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1

H="$WORK/home"; mkdir -p "$H/hooks"; echo '{"hooks":{}}' > "$H/settings.json"
R="$WORK/repo"; mkdir -p "$R/payload/hooks/lib"
T="$WORK/t"; mkdir -p "$T"
cp "$PAY/run-all-tests.sh" "$R/payload/hooks/run-all-tests.sh"
cp -R "$PAY/lib/." "$R/payload/hooks/lib/"

# Four suites. a names lib/ts-a.sh, b names ts-b.sh, c fails while $T/c-fails exists, d names
# nothing. Each appends its name to runs, so a check can say what ran.
for s in a b c d; do
  case "$s" in
    a) body='. "$(dirname "$0")/lib/ts-a.sh"' ;;
    b) body='. "$(dirname "$0")/ts-b.sh"' ;;
    c) body="if [ -e '$T/c-fails' ]; then echo 'FAIL: c fails on purpose'; echo 'SUITE-RESULT passed=0 failed=1'; exit 1; fi" ;;
    d) body=':' ;;
  esac
  printf '#!/usr/bin/env bash\necho %s >> "%s/runs"\n%s\necho "SUITE-RESULT passed=1 failed=0"\n' "$s" "$T" "$body" > "$R/payload/hooks/test-ts-$s.sh"
done
chmod +x "$R/payload/hooks/"test-ts-*.sh
printf ': a\n' > "$R/payload/hooks/lib/ts-a.sh"
printf ': b\n' > "$R/payload/hooks/ts-b.sh"
printf ': nobody names this\n' > "$R/payload/hooks/ts-unnamed.sh"
git -C "$R" init -q
git -C "$R" add -A
git -C "$R" -c user.name=t -c user.email=t@t commit -qm one
commit(){ git -C "$R" add -A && git -C "$R" -c user.name=t -c user.email=t@t commit -qm "$1"; }

ts_pull(){ # ts_pull [env assignments...] -> the pull's output
  rm -f "$T/runs"
  env -u SYNC_NO_HOOK_TESTS -u SYNC_NO_SEND_TESTS -u HOOK_TESTS_SLOT_WAIT -u HOOK_TESTS_SLOT_HOLD \
    -u HOOK_TESTS_SLOT_SLEEP -u CI -u HOOK_TESTS_RUNNING -u HOOK_TESTS_ROOT -u HOOK_TESTS_SLOT \
    -u HOOK_TESTS_DEADLINE -u HOOK_TESTS_DEADLINE_RESERVE -u HOOK_TESTS_JOB_STARTED -u HOOK_TESTS_NOW \
    -u HOOK_TESTS_LIVE_BRACKETED -u HOOK_TESTS_LIVE_BRACKETED_RUN -u HOOK_TESTS_DEAL -u HOOK_TESTS_DEALT \
    -u HOOK_TESTS_PART -u HOOK_TESTS_PARTS \
    CLAUDE_HOME="$H" SYNC_REPO="$R" SYNC_LOCK="$WORK/lock" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
    SYNC_POLL_INTERVAL=0.05 SYNC_HOOK_TESTS_TIMEOUT=600 SYNC_SUITE_STOP_GRACE=2 \
    LOAD_AVERAGE_CMD="echo 1" LOAD_AVERAGE_CORES=12 \
    HOOK_TESTS_SLOT_DIR="$WORK/slot" HOOK_TESTS_JOBS=2 HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKY_OUTPUT= \
    HOOK_TESTS_FLAKE_RECHECK=0 "$@" bash "$SCRIPT" pull 2>&1
}
ran(){ if [ -f "$T/runs" ]; then sort "$T/runs" | tr '\n' ' '; fi; }

# ---- 0. the first pull installs everything, so every suite's own file is new: every suite runs ----
out0="$(ts_pull)"
check "(fixture) the first pull runs every suite and passes" \
  "[ \"\$(ran)\" = 'a b c d ' ] && grep -q '^outcome=passed' '$R/.hook-tests'" "$out0
$(cat "$R/.hook-tests" 2>&1)"

# ---- 1. one library changed: only the suite naming it runs ----
printf ': a, changed\n' > "$R/payload/hooks/lib/ts-a.sh"; commit two
out1="$(ts_pull)"; rec1="$(cat "$R/.hook-tests" 2>/dev/null)"
check "a pull changing one library runs only the suite that names it" "[ \"\$(ran)\" = 'a ' ]" "ran: $(ran)
$out1"
check "the record says it ran that one of the four suites, chosen by what landed" \
  "head -1 '$R/.hook-tests' | grep -q '	scope=some	chosen=1	of=4'" "$rec1"
check "and lists that suite as passed" "grep -qE '^suite	test-ts-a\\.sh	ok	[0-9]+s\$' <<< \"\$rec1\"" "$rec1"
check "the closing line says it ran 1 of the 4 suites, which one, and that the nightly full run checks every suite" \
  "grep -F 'passed here' <<< \"\$out1\" | grep -F '1 of the 4 suites' | grep -F 'test-ts-a.sh' | grep -qF 'nightly full run'" "$out1"
check "a run of a few suites leaves the folder a full run holds the slot for as the full run left it" \
  "[ \"\$(grep -c . '$R/.hook-tests-suites/suites' 2>/dev/null)\" = 4 ]" \
  "$(ls -la "$R/.hook-tests-suites" 2>&1; cat "$R/.hook-tests-suites/suites" 2>&1)"
check "and leaves none of its own results behind in the scratch folder" \
  "[ -z \"\$(find '$SYNC_SCRATCH_ROOT' -name '*.pick' 2>/dev/null)\" ]" "$(find "$SYNC_SCRATCH_ROOT" 2>&1 | head)"
st1="$(env -u SYNC_NO_HOOK_TESTS CLAUDE_HOME="$H" SYNC_REPO="$R" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 SYNC_LOCK="$WORK/lock" \
  bash "$SCRIPT" status 2>&1)"
check "status says the last run covered only 1 of the 4 suites, and that the nightly full run checks every suite" \
  "grep -F 'hook suite: passed' <<< \"\$st1\" | grep -F 'running only the 1 of the 4 suites' | grep -qF 'nightly full run'" \
  "$(grep -F 'hook suite' <<< "$st1")"

# ---- 2. a file the config does not list: every suite runs ----
printf ': not in the list of files\n' > "$R/payload/hooks/ts-untracked.sh"
out2="$(ts_pull)"
check "a pull writing a file missing from the config's list of files runs every suite" \
  "[ \"\$(ran)\" = 'a b c d ' ]" "ran: $(ran)
$out2"
check "and the record says why it ran every suite, naming the file" \
  "head -1 '$R/.hook-tests' | grep -q '	scope=all	scope_why=.*ts-untracked.sh'" "$(head -1 "$R/.hook-tests")"
rm -f "$R/payload/hooks/ts-untracked.sh"

# ---- 3. a suite the last run did not pass runs again, whatever the next pull touches ----
: > "$T/c-fails"
printf '# changed\n' >> "$R/payload/hooks/test-ts-c.sh"
commit three
out3a="$(ts_pull)"
check "(fixture) a pull changing c runs c, which fails" \
  "grep -q 'c' <<< \"\$(ran)\" && grep -q '^outcome=failed' '$R/.hook-tests' && grep -qE '^suite	test-ts-c\\.sh	FAIL' '$R/.hook-tests'" "ran: $(ran)
$out3a
$(cat "$R/.hook-tests")"
printf ': b, changed\n' > "$R/payload/hooks/ts-b.sh"; commit four
out3="$(ts_pull)"
check "the next pull, which touches only b, runs b and the suite the last run failed" \
  "[ \"\$(ran)\" = 'b c ' ]" "ran: $(ran)
$out3"
check "and the closing line names the failed suite as run again for that reason" \
  "grep -F 'test-ts-c.sh' <<< \"\$out3\" | grep -qF 'last run did not pass'" "$out3"
rm -f "$T/c-fails"
printf ': b, changed again\n' > "$R/payload/hooks/ts-b.sh"; commit five
out3c="$(ts_pull)"
check "once c passes again, the next pull touching only b runs b and c (c was still failed on record), then the record passes" \
  "[ \"\$(ran)\" = 'b c ' ] && grep -q '^outcome=passed' '$R/.hook-tests'" "ran: $(ran)
$out3c"

# ---- 4. a pull no suite names runs nothing and leaves the record ----
before4="$(cat "$R/.hook-tests")"
printf ': still nobody\n' > "$R/payload/hooks/ts-unnamed.sh"; commit six
out4="$(ts_pull)"
check "a pull that writes a file no suite names runs no suite" "[ -z \"\$(ran)\" ]" "ran: $(ran)
$out4"
check "and says so, naming the nightly full run as what checks it" \
  "grep -F 'no hook suite was run here' <<< \"\$out4\" | grep -F 'none of the 4 suites' | grep -qF 'nightly full run'" "$out4"
check "and leaves the record as it was" "[ \"\$(cat '$R/.hook-tests')\" = \"\$before4\" ]" "$(cat "$R/.hook-tests")"

printf ': lost\n' > "$R/payload/hooks/lib/ts-lost.sh"
printf '#!/usr/bin/env bash\necho e >> "%s/runs"\n. "$(dirname "$0")/lib/ts-lost.sh"\necho "SUITE-RESULT passed=1 failed=0"\n' "$T" > "$R/payload/hooks/test-ts-e.sh"
chmod +x "$R/payload/hooks/test-ts-e.sh"; commit seven
out5a="$(ts_pull)"
check "(fixture) a pull bringing suite e and the library it loads runs e alone" "[ \"\$(ran)\" = 'e ' ]" "ran: $(ran)
$out5a"
rm -f "$R/payload/hooks/lib/ts-lost.sh"
ts_pull > /dev/null
check "(fixture) the library is gone from this Mac while the config still lists it" \
  "[ ! -e '$H/hooks/lib/ts-lost.sh' ] && git -C '$R' ls-files | grep -q 'lib/ts-lost.sh'"
printf ': b, once more\n' > "$R/payload/hooks/ts-b.sh"
out5="$(ts_pull)"
check "a pull that cannot read a library a suite loads runs every suite (#5690)" "[ \"\$(ran)\" = 'a b c d e ' ]" "ran: $(ran)
$out5"
check "and the record says which suite and which library (#5690)" \
  "head -1 '$R/.hook-tests' | grep -q '	scope=all	scope_why=.*test-ts-e.sh.*lib/ts-lost.sh'" "$(head -1 "$R/.hook-tests")"

printf ': found again\n' > "$R/payload/hooks/lib/ts-lost.sh"
printf '#!/usr/bin/env bash\necho "p${SUITE_PART:-1}" >> "%s/runs"\ncase "${SUITE_PART:-1}" in 2) . "$(dirname "$0")/lib/ts-p.sh" ;; esac\necho "SUITE-RESULT passed=1 failed=0"\n' "$T" > "$R/payload/hooks/test-ts-p.sh"
printf '#!/usr/bin/env bash\nSUITE_PART=2 exec bash "$(dirname "$0")/test-ts-p.sh"\n' > "$R/payload/hooks/test-ts-p-part2.sh"
chmod +x "$R/payload/hooks/test-ts-p.sh" "$R/payload/hooks/test-ts-p-part2.sh"
printf ': p\n' > "$R/payload/hooks/lib/ts-p.sh"; commit eight
out6a="$(ts_pull)"
check "(fixture) a pull that adds a suite run in two parts, and brings back the lost library, runs both parts and suite e, and passes" \
  "[ \"\$(ran)\" = 'e p1 p2 ' ] && grep -q '^outcome=passed' '$R/.hook-tests'" "ran: $(ran)
$out6a"
printf ': p, changed\n' > "$R/payload/hooks/lib/ts-p.sh"; commit nine
out6="$(ts_pull)"
check "#5668 a pull changing a library only the suite file names runs every part of that suite" "[ \"\$(ran)\" = 'p1 p2 ' ]" "ran: $(ran)
$out6"
check "#5668 and the record says it ran two of the seven suites" \
  "head -1 '$R/.hook-tests' | grep -q '	scope=some	chosen=2	of=7'" "$(head -1 "$R/.hook-tests")"
check "#5668 and lists the second part as passed" "grep -qE '^suite	test-ts-p-part2\\.sh	ok	[0-9]+s\$' '$R/.hook-tests'" "$(cat "$R/.hook-tests")"
printf ': after the hand over\n' >> "$R/payload/hooks/test-ts-p-part2.sh"; commit ten
out7="$(ts_pull)"
check "#5668 a pull changing one part of that suite runs the suite file and the part" "[ \"\$(ran)\" = 'p1 p2 ' ]" "ran: $(ran)
$out7"

echo ""
echo "PASS=$pass FAIL=$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
