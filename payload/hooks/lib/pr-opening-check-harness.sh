#!/usr/bin/env bash

OC_LIB="${BASH_SOURCE[0]%/*}"; [ "$OC_LIB" != "${BASH_SOURCE[0]}" ] || OC_LIB=.; OC_LIB="$(cd "${OC_LIB:-/}" && pwd)"
. "$OC_LIB/hang-wait.sh" || { echo "FAIL: lib/hang-wait.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$OC_LIB/wall-yardstick.sh" || { echo "FAIL: lib/wall-yardstick.sh is missing"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
CHECK="$OC_LIB/pr-opening-check.sh"
DIRECT="$OC_LIB/ci-direct-checks.py"
W="$(mktemp -d)" || W=""
[ -n "$W" ] && [ -d "$W" ] && W="$(cd "$W" && pwd -P)" || W=""
case "${W%/}" in
  ''|/|"${HOME%/}")
    echo "FAIL: no throwaway folder could be made (it came back as '$W'). Refusing to run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1 ;;
esac
trap 'rm -rf "$W"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:1500}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }

unset PR_OPENING_CHECK_AHEAD PR_OPENING_CHECK_BEAT_SECONDS PR_OPENING_CHECK_CALL_SECONDS PR_OPENING_CHECK_CI_POLL_MAX_SECONDS PR_OPENING_CHECK_CI_POLL_SECONDS PR_OPENING_CHECK_CLOCK PR_OPENING_CHECK_DEADLINE_SECONDS PR_OPENING_CHECK_DIRECT PR_OPENING_CHECK_HOLD_LIST PR_OPENING_CHECK_KILL PR_OPENING_CHECK_LEFT_LOOK_SECONDS PR_OPENING_CHECK_LOCK_SECONDS PR_OPENING_CHECK_NOW PR_OPENING_CHECK_POLL_SECONDS PR_OPENING_CHECK_REVIEW PR_OPENING_CHECK_SLEEP PR_OPENING_CHECK_SUITE_SECONDS PR_OPENING_CHECK_VERDICT_GITHUB_SECONDS
export HOOK_TESTS_RUNNING=1
export AI_REVIEW_STATE_DIR="$W/state"
unset HOOK_TESTS_SLOT_HOLD HOOK_TESTS_SLOT_NOW HOOK_TESTS_SLOT_POLL HOOK_TESTS_SLOT_SAY_EVERY HOOK_TESTS_SLOT_SLEEP HOOK_TESTS_SLOT_STILL HOOK_TESTS_SLOT_WAIT
unset HOOK_TESTS_DEADLINE HOOK_TESTS_DEADLINE_RESERVE
export HOOK_TESTS_SLOT_DIR="$W/slot"
export PR_OPENING_CHECK_HOLD_LIST="$W/hold-none.tsv"; : > "$PR_OPENING_CHECK_HOLD_LIST"
export GIT_AUTHOR_DATE='@1767225600 +0000' GIT_COMMITTER_DATE='@1767225600 +0000'
export FAKE_HANG_S="$HANG_S"
mkdir -p "$W/bin"
printf '#!/usr/bin/env bash\nexec /bin/sleep 0.1\n' > "$W/bin/nap"; chmod +x "$W/bin/nap"
export PR_OPENING_CHECK_SLEEP="$W/bin/nap" PR_OPENING_CHECK_BEAT_SECONDS=0 PR_OPENING_CHECK_POLL_SECONDS=1

cat > "$W/review.sh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$REVIEW_DIR/calls"
case "$1" in
  check)
    if [ -n "${REVIEW_HOLD:-}" ] && [ -e "$REVIEW_HOLD" ] && mkdir "$REVIEW_HOLD.taken" 2>/dev/null; then
      t0=$SECONDS
      while [ -e "$REVIEW_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
    fi
    cat "$REVIEW_DIR/review-said" 2>/dev/null; exit "$(cat "$REVIEW_DIR/review-rc" 2>/dev/null || echo 0)" ;;
  outcome) printf 'finished\t%s\t-\t-\n' "$(cat "$REVIEW_DIR/review-status" 2>/dev/null || echo ok)"; exit 0 ;;
esac
exit 9
EOS
export REVIEW_DIR="$W" PR_OPENING_CHECK_REVIEW="$W/review.sh"

runner_text(){ cat <<'EOS'
#!/usr/bin/env bash
root="${HOOK_TESTS_ROOT:-.}"
if [ -n "${HOOK_TESTS_DEAL:-}" ]; then
  (cd "$root" && find . -name 'test-*.sh' -not -path './.git/*' | sed 's|^\./||' | LC_ALL=C sort) | while IFS= read -r s; do
    cost="$(awk -F'\t' -v s="$s" '$1 == s { print $2 "\t" $3; exit }' "${FAKE_COSTS:-/dev/null}")"
    printf '1\t%s\t%s\n' "$s" "${cost:-$(printf '1\tmeasured')}"
  done
  exit 0
fi
t0=$SECONDS
[ -z "${RUNNER_SPAN_LOG:-}" ] || { printf 'began %s\n' "$root" >> "$RUNNER_SPAN_LOG"; trap 'printf "ended %s\n" "$root" >> "$RUNNER_SPAN_LOG"' EXIT; }
[ -z "${RUNNER_ENV_LOG:-}" ] || env | grep '^HOOK_TESTS_' | LC_ALL=C sort > "$RUNNER_ENV_LOG"
[ -z "${RUNNER_KILL_TREE:-}" ] || trap 'bash "$RUNNER_KILL_TREE" "$$" "$RUNNER_KILL_REPORT"; echo ran >> "$RUNNER_KILL_REPORT.ran"' EXIT
[ -z "${RUNNER_ROOT_LOG:-}" ] || printf '%s\n' "$root" >> "$RUNNER_ROOT_LOG"
[ -z "${RUNNER_PID_LOG:-}" ] || ps -o pgid= -p "$$" | tr -d ' ' >> "$RUNNER_PID_LOG"
total="$(awk -F'\t' -v p="$HOOK_TESTS_PART" '$1 == p' "$HOOK_TESTS_DEALT" | grep -c . || true)"
echo "run-all-tests: part $HOOK_TESTS_PART of ${HOOK_TESTS_PARTS:-1}: $total suite(s), as dealt in $HOOK_TESTS_DEALT"
ran=0; failed=0; unmeasured=0; notrun=0; notrun_names=""; table=""; guessed=""; failed_names=""
not_measured="UNMEASURED"
while IFS=$'\t' read -r part s; do
  [ "$part" = "$HOOK_TESTS_PART" ] || continue
  name="$(basename "$s")"
  if [ -f "$root/runner-leaves-out" ] && grep -qxF "$name" "$root/runner-leaves-out"; then continue; fi
  ran=$((ran + 1))
  out="$(bash "$root/$s" 2>&1)"; rc=$?
  sum="$(printf '%s\n' "$out" | sed -n 's/^SUITE-RESULT passed=\([0-9]*\) failed=\([0-9]*\)$/\1 passed, \2 failed/p')"
  stop="$(printf '%s\n' "$out" | sed -n 's/^SUITE-DEADLINE-UNMEASURED //p')"
  halted="$(printf '%s\n' "$out" | sed -n -E "s/^STOPPED BY THE RUN: $name was (still running|not started).*/\1/p" | tail -n 1)"; halted_note=""
  case "$halted" in
    "still running") echo "run-all-tests: BACKSTOP: $name was still running 150s before the deadline in HOOK_TESTS_DEADLINE, so it was stopped, and the run reports it as failed rather than being cancelled with no word."; halted_note=" (not rechecked: the run's backstop stopped it)" ;;
    "not started") halted_note=" (not run: the run's backstop had fired before it started)" ;;
  esac
  echo "run-all-tests progress: $ran of $total suite(s) finished, 0m 1s in, $name exited $rc"
  blind="$(printf '%s\n' "$out" | sed -n 's/^SUITE-UNMEASURED //p')"
  if [ -n "$stop" ]; then
    unmeasured=$((unmeasured + 1)); table+="$(printf '  %s %-34s %s (1s)' "$not_measured" "$name" "$stop")"$'\n'
  elif [ -n "$blind" ]; then
    notrun=$((notrun + 1)); notrun_names="$notrun_names $name"; table+="$(printf '  NOT RUN %-37s %s' "$name" "could not measure: $blind")"$'\n'
  elif [ "$rc" -eq 0 ]; then
    table+="$(printf '  ok    %-38s %-26s (1s)' "$name" "$sum")"$'\n'
  else
    failed=$((failed + 1)); failed_names="$failed_names $name"
    [ -n "$sum" ] || { sum="(no result line, and no tally could be read)"; guessed="$guessed $name"; }
    table+="$(printf '  FAIL  %-38s %-26s (1s)%s' "$name" "$sum" "$halted_note")"$'\n'
    table+="          load average 1.00 on 12 cores"$'\n'
    detail="$(printf '%s\n' "$out" | awk -v max="${FAKE_DETAIL_MAX:-40}" '
      /^ *(FAIL|not ok)/ { n++; if (n <= max) print "          " $0 }
      END { if (n > max) printf "          ...and %d more failure(s), %d line(s) in all, not shown\n", n - max, n - max }')"
    [ -n "$detail" ] || detail="$(printf '%s\n' "$out" | sed -n 's/^STOPPED BY THE RUN: /          &/p')"
    [ -z "$detail" ] || table+="$detail"$'\n'
  fi
  hold="${RUNNER_HOLD:-}"; [ "${root##*/}" != base ] || hold="${RUNNER_BASE_HOLD:-$hold}"
  while [ "$ran" -eq 1 ] && [ -n "$hold" ] && [ -e "$hold" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
done < "$HOOK_TESTS_DEALT"
[ -z "${RUNNER_ENDS_AT:-}" ] || [ "${root##*/}" = base ] || { printf '%s\n' "$RUNNER_ENDS_AT" > "$RUNNER_CLOCK.new" && mv -f "$RUNNER_CLOCK.new" "$RUNNER_CLOCK"; }
printf '%s' "$table"
[ -z "$guessed" ] || { echo "NO RESULT LINE from:$guessed"; echo "  Their scores were guessed from their prose."; }
said_ran="$(cat "$root/runner-says-ran" 2>/dev/null || echo "$ran")"
[ "$failed" -eq 0 ] || { echo "$failed of $said_ran SUITES FAILED:$failed_names"; exit "$(cat "$root/runner-exits" 2>/dev/null || echo 1)"; }
[ "$unmeasured" -eq 0 ] || { echo "$unmeasured of $ran suite(s) UNMEASURED, so this run did not measure everything it judges"; exit 1; }
[ "$notrun" -eq 0 ] || { echo "$notrun SUITE(S) COULD NOT RUN HERE:$notrun_names"; echo "ALL $((ran - notrun)) SUITES THAT COULD RUN PASSED, and $notrun could not run here"; exit 0; }
echo "ALL $ran SUITES PASSED"
EOS
}
gate_text(){ cat <<'EOS'
#!/usr/bin/env bash
payload="$(cat)"
[ "${SCANNERS_LIST:-}" = 1 ] || exit 0
case "$payload" in *'"cwd"'*) ;; *) echo "no folder named" >&2; exit 2 ;; esac
here="$(printf '%s' "$payload" | sed -n 's/.*"cwd": *"\([^"]*\)".*/\1/p')"
[ -d "$here/payload/hooks" ] || { echo "the folder named holds no payload/hooks" >&2; exit 2; }
[ ! -f "$here/list-refuses" ] || { echo "PUSH BLOCKED: the stand in refuses to list" >&2; exit 2; }
cat "$here/scanner-list.txt"
[ "${SCANNERS_FLOOR:-}" != 1 ] || [ ! -f "$here/floor-says.txt" ] || cat "$here/floor-says.txt"
EOS
}
suite_text(){ cat <<'EOS'
#!/usr/bin/env bash
me="${BASH_SOURCE[0]}"
if [ -f "$me.says" ]; then cat "$me.says"; exit "$(cat "$me.exit" 2>/dev/null || echo 1)"; fi
n=0
if [ -f "$me.names" ]; then
  here="${me%/*}"; [ "$here" != "$me" ] || here=.; here="$(cd "${here:-/}" && pwd -P)"
  while IFS= read -r nm; do
    [ -n "$nm" ] || continue
    n=$((n + 1)); echo "FAIL: ${nm//@ROOT@/$here}"
  done < "$me.names"
else
  want="$(cat "$me.fails" 2>/dev/null || echo 0)"
  while [ "$n" -lt "$want" ]; do n=$((n + 1)); echo "FAIL: check $n of $(basename "$me")"; done
fi
printf 'SUITE-RESULT passed=1 failed=%s\n' "$n"
[ "$n" -eq 0 ]
EOS
}
split_suite_text(){ cat <<'EOS'
#!/usr/bin/env bash
here="${BASH_SOURCE[0]%/*}/.."
says="${BASH_SOURCE[0]}.part${SUITE_PART:-1}.says"
if [ -f "$says" ]; then cat "$says"; exit 0; fi
n=0
case "${SUITE_PART:-1}" in
  2) grep -qxF "answer a" "$here/payload/hooks/lib/widget.sh" || { n=1; echo "FAIL: part 2: the row answer a"; } ;;
esac
printf 'SUITE-RESULT passed=1 failed=%s\n' "$n"
[ "$n" -eq 0 ]
EOS
}
split_part_text(){ cat <<'EOS'
#!/usr/bin/env bash
me="${BASH_SOURCE[0]##*/}"; me="${me#test-split-part}"
SUITE_PART="${me%.sh}" exec bash "${BASH_SOURCE[0]%/*}/test-split.sh"
EOS
}

G(){ git -C "$REPO" -c commit.gpgsign=false "$@"; }
mk(){
  REPO="$W/$1"; ORIGIN="$W/$1-origin.git"
  git init -q "$REPO"
  G config user.name t; G config user.email t@t; G config commit.gpgsign false
  G symbolic-ref HEAD refs/heads/main
  printf 'seed\n' > "$REPO/notes.txt"
  if [ "${2:-}" != bare ]; then
    mkdir -p "$REPO/payload/hooks" "$REPO/tests" "$REPO/tools" "$REPO/.github/workflows"
    runner_text > "$REPO/payload/hooks/run-all-tests.sh"
    gate_text > "$REPO/payload/hooks/scanners-before-push.sh"
    suite_text > "$REPO/tests/test-alpha.sh"; suite_text > "$REPO/tests/test-beta.sh"; suite_text > "$REPO/tests/test-unlisted.sh"
    printf 'SUITE tests/test-alpha.sh\nWHEN-A-SUITE-CHANGES tests/test-beta.sh\n' > "$REPO/scanner-list.txt"
    printf '5\n' > "$REPO/tests/test-unlisted.sh.fails"
    printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" "$1" "$2" >> "$DIRECT_LOG"\nps -o pgid= -p "$$" | tr -d " " >> "$DIRECT_LOG.pids"\n[ ! -f direct-fails ]\n' > "$REPO/tools/ci-direct.sh"
    cat > "$REPO/.github/workflows/tests.yml" <<'YML'
on:
  pull_request:
jobs:
  deal:
    steps:
      - name: A step that reads the pull request
        if: github.event_name == 'pull_request'
        run: |
          set -- a b
          bash tools/ci-direct.sh "$1" "$2"
YML
  fi
  G add -A; G commit -q -m seed
  git clone -q --bare "$REPO" "$ORIGIN" 2>/dev/null
  G remote add origin "$ORIGIN"
  G fetch -q origin 2>/dev/null
  G remote set-head origin main 2>/dev/null || true
  G checkout -q -b feat/x
  printf 'work\n' >> "$REPO/notes.txt"; G commit -q -am "work"
  rm -f "$W/review-rc" "$W/review-said" "$W/review-status" "$W/calls"
  export DIRECT_LOG="$W/$1-direct.log"; : > "$DIRECT_LOG"; : > "$DIRECT_LOG.pids"
}
main_moves(){
  local other="$W/other.$RANDOM"
  git clone -q "$ORIGIN" "$other" 2>/dev/null
  mkdir -p "$other/$(dirname "$1")"
  printf '%s\n' "$2" > "$other/$1"
  git -C "$other" -c user.name=t -c user.email=t@t -c commit.gpgsign=false add -A
  git -C "$other" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m "main moves"
  git -C "$ORIGIN" fetch -q "$other" main:main 2>/dev/null
  rm -rf "$other"
}
mk_split(){
  mk "$1"
  main_moves payload/hooks/lib/widget.sh "answer a"
  main_moves tests/test-split.sh "$(split_suite_text)"
  main_moves tests/test-split-part2.sh "$(split_part_text)"
  main_moves tests/test-split-part3.sh "$(split_part_text)"
  G fetch -q origin; G checkout -q -B feat/x origin/main
}
widget_answers(){ printf '%s\n' "$@" > "$REPO/payload/hooks/lib/widget.sh"; }
in_repo(){
  local key
  key="$(bash -c '. "$1"; ar_repo_key "$2"' _ "$OC_LIB/ai-review-common.sh" "$REPO")" || return 0
  [ -n "$key" ] || return 0
  find "$W/state" -type f -path "*/$key/$1" 2>/dev/null | sed -n 1p
}
aged(){ python3 -c 'import os, sys, time; t = time.time() - float(sys.argv[2]) * 86400; os.utime(sys.argv[1], (t, t))' "$1" "$2"; }
run(){ OUT="$(bash "$CHECK" --dir "$REPO" "$@" 2>&1)"; RC=$?; }
verdict(){ VOUT="$(PATH="$W/ghbin:$PATH" bash "$CHECK" verdict --dir "$REPO" --sha "$(G rev-parse HEAD)" "$@" 2>&1)"; VRC=$?; }

opening_ci_stand_ins(){
mkdir -p "$W/ghbin"
cat > "$W/ghbin/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_DIR/calls"
[ ! -f "$GH_DIR/gh-takes" ] || cat "$GH_DIR/gh-takes" >> "$GH_DIR/sleeps"
case "$1 ${2:-}" in
  "auth status") cat "$GH_DIR/auth-status" 2>/dev/null; exit 0 ;;
  "auth token") [ ! -f "$GH_DIR/token-sleep" ] || sleep "$(cat "$GH_DIR/token-sleep")"; printf 'token-of-%s\n' "$4"; exit 0 ;;
esac
if [ -f "$GH_DIR/only-account" ] && [ "${GH_TOKEN:-}" != "token-of-$(cat "$GH_DIR/only-account")" ]; then
  echo "gh: Not Found (HTTP 404)" >&2; exit 1
fi
[ ! -f "$GH_DIR/gh-sleep" ] || sleep "$(cat "$GH_DIR/gh-sleep")"
case "$1 ${2:-}" in
  "api repos/acme/widget")
    if [ -f "$GH_DIR/probe-fails" ]; then cat "$GH_DIR/probe-fails" >&2; exit 1; fi
    if [ -f "$GH_DIR/probe-fails-once" ]; then cat "$GH_DIR/probe-fails-once" >&2; rm -f "$GH_DIR/probe-fails-once"; exit 1; fi
    printf '{"full_name":"acme/widget","default_branch":"%s"}\n' "$(cat "$GH_DIR/default-branch" 2>/dev/null || echo main)"; exit 0 ;;
  "api repos/acme/widget/contents/.github/workflows?ref="*)
    if [ -f "$GH_DIR/contents-fails" ]; then cat "$GH_DIR/contents-fails" >&2; exit 1; fi
    [ ! -f "$GH_DIR/contents-empty" ] || exit 0
    names="$(git --git-dir="$GH_ORIGIN" ls-tree --name-only "refs/heads/${2##*ref=}:.github/workflows" 2>/dev/null)" || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    printf '%s\n' "$names" | jq -R -s -c 'split("\n") | map(select(length > 0) | {name: ., type: "file"})'; exit 0 ;;
  "api "*"/jobs"*) cat "$GH_DIR/jobs.json" 2>/dev/null || printf '{"jobs":[]}\n'; exit 0 ;;
esac
echo "gh stand in: no answer for: $*" >&2; exit 9
EOS
cat > "$W/bin/ahead" <<'EOS'
#!/usr/bin/env bash
[ "${1:-}" != declares-ahead ] || exec bash "$REAL_AHEAD" "$@"
printf '%s\n' "$*" >> "$GH_DIR/ahead-calls"
[ -z "${GH_TOKEN:-}" ] || printf '%s\t%s\n' "$GH_TOKEN" "$1" >> "$GH_DIR/asked-as"
case "${1:-}" in
  sweep) cat "$GH_DIR/sweep" 2>/dev/null || printf 'sweep: clean calls=0\n'; exit 0 ;;
  opening)
    n=$(( $(cat "$GH_DIR/looks" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$GH_DIR/looks"
    [ ! -f "$GH_DIR/ahead-sleep" ] || sleep "$(cat "$GH_DIR/ahead-sleep")"
    [ ! -f "$GH_DIR/ahead-exit.$n" ] || exit "$(cat "$GH_DIR/ahead-exit.$n")"
    if [ -f "$GH_DIR/ahead.$n" ]; then cat "$GH_DIR/ahead.$n"; else cat "$GH_DIR/ahead" 2>/dev/null; fi
    exit 0 ;;
esac
exit 9
EOS
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "$GH_DIR/sleeps"\n' > "$W/bin/vsleep"
printf '#!/usr/bin/env bash\nawk -v t="$VCLOCK_BASE" '"'"'{ t += $1 } END { printf "%%d\\n", t }'"'"' "$GH_DIR/sleeps"\n' > "$W/bin/vclock"
printf '#!/usr/bin/env bash\nprintf "2\\n" >> "$GH_DIR/sleeps"\nexec "%s"\n' "$W/bin/vclock" > "$W/bin/vtick"
chmod +x "$W/ghbin/gh" "$W/bin/ahead" "$W/bin/vsleep" "$W/bin/vclock" "$W/bin/vtick"
export REAL_AHEAD="$OC_LIB/merge-ahead.sh"
ci_workflow(){ printf 'name: CI\non:\n  push:\n    branches: [main]\n  pull_request:\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\n        default: false\njobs: {}\n'; }
ci_workflow_plain(){ printf 'name: CI\non:\n  pull_request:\n  workflow_dispatch:\njobs: {}\n'; }
ci_workflow_paths(){ printf 'name: DB\non:\n  pull_request:\n    paths: ["db/**"]\n  workflow_dispatch:\n    inputs:\n      ahead:\n        type: boolean\njobs: {}\n'; }
mk_ci(){
  mk "$1" bare
  mkdir -p "$REPO/.github/workflows"
  ci_workflow > "$REPO/.github/workflows/ci.yml"
  G add -A; G commit -q -m "its workflows"
  G remote set-url origin https://github.com/acme/widget.git
  G config "url.$ORIGIN.insteadOf" https://github.com/acme/widget.git
  GH_DIR="$W/$1-gh"; mkdir -p "$GH_DIR"; : > "$GH_DIR/calls"; : > "$GH_DIR/sleeps"; : > "$GH_DIR/ahead-calls"
  export GH_DIR VCLOCK_BASE; VCLOCK_BASE="$(date +%s)"
  export GH_ORIGIN="$ORIGIN"
  export GH_POLL_STATE_DIR="$W/$1-ghpoll" GH_ALLOWANCE_STATE_DIR="$W/$1-gha" GHA_RUN="t$1"
  on_base
}
on_base(){
  G push -q origin HEAD:main 2>/dev/null
  printf 'more\n' >> "$REPO/notes.txt"; G commit -q -am "more work"
  HEAD_NOW="$(G rev-parse HEAD)"; SHORT_NOW="${HEAD_NOW:0:7}"
}
answer(){ printf 'opening: %s calls=3\n' "$1"; }
ci_run(){
  OUT="$(PATH="$W/ghbin:$PATH" CLAUDE_CODE_SESSION_ID=t5640 GH_ALLOWANCE_SLEEP="$W/bin/vsleep" PR_OPENING_CHECK_AHEAD="${AHEAD_IS:-$W/bin/ahead}" \
    PR_OPENING_CHECK_SLEEP="$W/bin/vsleep" PR_OPENING_CHECK_CLOCK="$W/bin/vclock" bash "$CHECK" --dir "$REPO" "$@" 2>&1)"; RC=$?
}
starts(){ grep -c '^opening ' "$GH_DIR/ahead-calls" || true; }
slept(){ awk '{ t += $1 } END { printf "%d\n", t }' "$GH_DIR/sleeps"; }
}

opening_result(){
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  [ "$fail" -eq 0 ]
}
