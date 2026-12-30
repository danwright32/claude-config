#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/merge-when-ready-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-when-ready-harness.sh is missing, so there is no world to run the helper in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mwr_harness_build
mwr_other_mac "$WORKDIR/offline/acme/widget.git"

WORK_REPO="$WORKDIR/suites-work"
git init -q "$WORK_REPO"
mkdir -p "$WORK_REPO/hooks"
printf '#!/usr/bin/env bash\necho a\n' > "$WORK_REPO/hooks/test-a.sh"
git -C "$WORK_REPO" add hooks; git -C "$WORK_REPO" commit -qm base
git -C "$WORK_REPO" checkout -q -b feat/x
printf 'echo more\n' >> "$WORK_REPO/hooks/test-a.sh"
git -C "$WORK_REPO" add hooks; git -C "$WORK_REPO" commit -qm "change a suite"
git -C "$LEASE_REPO" fetch -q "$WORK_REPO" main:main feat/x:refs/pull/7/head
SUITES_HEAD="$(git -C "$WORK_REPO" rev-parse feat/x)"

RUNNER="$WORKDIR/suites-runner.sh"
printf '#!/usr/bin/env bash\n. %q\n' "$DIR/lib/hang-wait.sh" > "$RUNNER"
cat >> "$RUNNER" <<'EOS'
if [ -n "${HOOK_TESTS_DEAL:-}" ]; then
  [ ! -s "$ST/on-runner-deal" ] || . "$ST/on-runner-deal" >/dev/null
  printf '1\thooks/test-a.sh\t1\tmedian\n'
  exit 0
fi
c0="$(cat "$ST/clock")"; lasts="$(cat "$ST/runner-lasts" 2>/dev/null || echo 0)"
printf 'started %s\n' "$c0" >> "$ST/runner-calls"
printf '%s\n' "$$" > "$ST/runner-pid"
hang_wait '[ "$(cat "$ST/clock")" -ge $(( c0 + lasts )) ]'
printf 'ended %s\n' "$(cat "$ST/clock")" >> "$ST/runner-calls"
printf '  ok    test-a.sh passed 1s\nALL 1 SUITES PASSED\n'
EOS
chmod +x "$RUNNER"
ROLLUP='[{"__typename":"CheckRun","name":"suite","workflowName":"tests","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-11-20T10:00:00Z","detailsUrl":"https://github.com/acme/widget/actions/runs/900/job/501"}]'
suites_fresh(){
  fresh "$SUITES_HEAD" 0 "$ROLLUP"; other_fresh; rm -rf "$WORKDIR/suites-passed"
  printf '%s' "$DUT_ON" > "$ST/dut"; : > "$ST/has-untested-tool"
  jq -nc '[{path:".github",annotation_level:"notice",title:"Not tested by the checks",message:"1 part in 1 suite was not tested on the runner, so these checks do not cover it:\ntest-a.sh: no Chrome"}]' > "$ST/annotations-501"
  mkdir -p "$ST/artifacts-900/part-unmeasured-1"
  printf 'test-a.sh\tno Chrome\n' > "$ST/artifacts-900/part-unmeasured-1/unmeasured.tsv"
}
suites_run(){ MWR_UNTESTED_RUNNER="$RUNNER" MWR_UNTESTED_DIR="$WORKDIR/suites-passed" run 7 --squash; }
idle(){ local i; for ((i = 0; i < $1; i++)); do echo ":"; done >> "$ST/on-sleep"; }
after_leave(){
  local l
  l="$(awk '$1 == "leave" { print $2 }' "$ST/other-log")"
  if [ -n "$1" ] && [ -n "$l" ] && [ "$1" -ge "$l" ]; then echo yes; else echo "no: at ${1:-never}, given back at ${l:-never}"; fi
}

suites_fresh; printf 800 > "$ST/runner-lasts"
on_sleep "$OTHER take >/dev/null"; idle 128; on_sleep "$OTHER take >/dev/null"; idle 19; on_sleep "$OTHER take >/dev/null"
out="$(MWR_MAX_POLLS=3 MWR_UNTESTED_MAX_SECONDS=1000000 suites_run)"; rc=$?
check_eq "#6032 (fixture) the suites ran for 800 s or more, past the 600 s a lease lasts" "yes" "$(awk '$1 == "started" { s = $2 } $1 == "ended" { print ($2 - s >= 800) ? "yes" : "no" }' "$ST/runner-calls")"
check_eq "#6032 R1: the other Mac, asking 5 s, 650 s and 750 s into them, never gets the turn" "1 1 1" "$(other_got take)"
check_eq "#6032 R1: they ran once and the pull request merged" "1 0 1" "$(count runner-calls started) $rc $(count gh-calls 'pr merge')"
check_eq "#6032 and the turn is given back after the merge" "" "$(lease_tip)"

suites_fresh; printf 1000000 > "$ST/runner-lasts"
on_sleep "git -C '$LEASE_REPO' for-each-ref --format='%(refname)' refs/merge-turn/lease > \"\$ST/held-before\"" ":"
on_sleep "$OTHER steal >/dev/null"; idle 11
on_sleep "kill -0 \"\$(cat \"\$ST/runner-pid\")\" 2>/dev/null && echo alive > \"\$ST/runner-after\" || echo gone > \"\$ST/runner-after\"; $OTHER renew >/dev/null" "$OTHER renew >/dev/null" "$OTHER leave >/dev/null; echo 0 > \"\$ST/runner-lasts\""
out="$(MWR_UNTESTED_MAX_SECONDS=300 suites_run)"; rc=$?
check_eq "#6032 (fixture) the run held the turn as its suites started" "refs/merge-turn/lease" "$(cat "$ST/held-before")"
check "#6032 suites running when the turn is lost are stopped, and it says so" "Stopped the suites the checks left untested at ${SUITES_HEAD:0:7}" "$out"
check_eq "#6032 at its next renewal, long before their bound" "gone" "$(cat "$ST/runner-after")"
check_eq "#6032 R2: the suites run again once the turn is its own again, only those reach their end, and it merges" "2 1 0 1" "$(count runner-calls started) $(count runner-calls ended) $rc $(count gh-calls 'pr merge')"
check_eq "#6032 R2: nothing having merged before the other Mac gave the turn back" "yes" "$(after_leave "$(first_merge_at)")"

PICK_BIN="$WORKDIR/pick-bin"; mkdir -p "$PICK_BIN"
printf '#!/bin/sh\nexport ST=%q\nreal=%q\n' "$ST" "$(command -v awk)" > "$PICK_BIN/awk"
cat >> "$PICK_BIN/awk" <<'EOS'
step=""
case "$*" in
  *'$2 == "" { print $1 }') step="$ST/on-clone" ;;
  *'why=changed by this pull request'*) step="$ST/on-pick" ;;
esac
if [ -n "$step" ] && [ -s "$step" ]; then mv "$step" "$step.now"; sh "$step.now" >/dev/null 2>&1 </dev/null; fi
exec "$real" "$@"
EOS
chmod +x "$PICK_BIN/awk"
later_take(){ printf '%s; %s take\n' "$(clock_on 400)" "$OTHER" > "$ST/$1"; }

suites_fresh; rm -f "$ST/on-pick.now"
printf '%s' "$OTHER take;$(clock_on 400)" > "$ST/on-verify-gate"
later_take on-pick
out="$(PATH="$PICK_BIN:$PATH" MWR_MAX_POLLS=3 suites_run)"; rc=$?
check_eq "#6032 (fixture) the pick took 400 s" "yes" "$([ -e "$ST/on-pick.now" ] && echo yes || echo no)"
check_eq "#6032 R1: a last gate of 400 s and then 400 s picking the suites never cost the run its turn" "1 1" "$(other_got take)"
check_eq "#6032 R1: and it merges" "0 1" "$rc $(count gh-calls 'pr merge')"

suites_fresh
printf '%s' "$OTHER take;$(clock_on 400)" > "$ST/on-verify-gate"
later_take on-download; later_take on-clone; later_take on-pick; later_take on-runner-deal
out="$(PATH="$PICK_BIN:$PATH" MWR_MAX_POLLS=3 suites_run)"; rc=$?
check_eq "#6032 R1: nor do 400 s each of the last gate, the download, the clone, the pick and the deal, one after another" "1 1 1 1 1" "$(other_got take)"
check_eq "#6032 R1: and it merges" "0 1" "$rc $(count gh-calls 'pr merge')"

suites_fresh
printf '%s' "$OTHER steal" > "$ST/on-verify-gate"
printf '%s; : > "$ST/on-runner-deal"\n' "$(clock_on 70)" > "$ST/on-runner-deal"
printf 60 > "$ST/runner-lasts"; idle 8; on_sleep "$OTHER leave >/dev/null"
out="$(suites_run)"; rc=$?
check "#6032 (fixture) the turn was found lost" "is no longer #7's" "$out"
check_eq "#6032 a turn found lost just before the suites start starts none of them until the other Mac has given it back" "yes" "$(after_leave "$(awk '$1 == "started" { print $2; exit }' "$ST/runner-calls")")"
check_eq "#6032 and then they run once and it merges" "1 1 0 1" "$(count runner-calls started) $(count runner-calls ended) $rc $(count gh-calls 'pr merge')"
check_eq "#6032 R2: only after the other Mac gave the turn back" "yes" "$(after_leave "$(first_merge_at)")"

echo; mwr_harness_result
