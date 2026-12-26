#!/usr/bin/env bash
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

W="$(mktemp -d "${TMPDIR:-/tmp}/drafts-gate-suite-steps.XXXXXXXX")" || W=""
case "${W%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$W'" >&2; exit 2 ;; esac
trap 'rm -rf "$W"' EXIT
W="$(cd "$W" && pwd -P)"

SUITE=tests/test-claude-sync.sh
SUITE_STEPS=45000

pass=0; fail=0
check(){
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

judge(){
  local line
  mkdir -p "$W/$1"
  line="$(python3 -c 'import json, sys
print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1], "tool_input": {"command": "bash " + sys.argv[1] + "/" + sys.argv[2]}}))' "$2" "$3")"
  printf '%s' "$line" | HOOK_TESTS_RUNNING=1 SLACK_GATE_TICK_BUDGET=1000000000 \
    SLACK_GATE_CACHE_DIR="$W/$1/cache" SLACK_GATE_PHASE_LOG="$W/$1/phases" \
    bash "$ROOT/payload/hooks/slack-drafts-only-gate.sh" > "$W/$1/out" 2> "$W/$1/err"
  echo $? > "$W/$1/rc"
}

steps_of(){
  awk -F '\t' '$1 == "steps" { n += $2 } END { print n + 0 }' "$W/$1/phases" 2>/dev/null || echo 0
}

within(){
  local n; n="$(steps_of "$1")"
  if [ "$n" -eq 0 ]; then
    echo "the gate recorded no steps, so nothing was measured (exit $(cat "$W/$1/rc"): $(head -c 200 "$W/$1/err"))"
  elif [ "$n" -le "$SUITE_STEPS" ]; then
    echo ok
  else
    printf 'it took %s steps, %s past the ceiling of %s. Trim one of these files, or move sections of the suite into a suite of their own (README, "The main suite on its own"), largest first: %s' \
      "$n" "$((n - SUITE_STEPS))" "$SUITE_STEPS" \
      "$(awk -F '\t' '$1 == "steps" { print $2 "\t" $3 }' "$W/$1/phases" | sort -rn | awk 'NR <= 6' \
        | while IFS=$'\t' read -r count file; do printf '%s in %s; ' "$count" "${file#"$2"/}"; done)"
  fi
}

refused_send(){
  if [ "$(cat "$W/$1/rc")" = 2 ] && grep -q -F 'REFUSED: this command posts to Slack: ' "$W/$1/err"; then echo ok
  else echo "exit $(cat "$W/$1/rc"): $(head -c 300 "$W/$1/err")"; fi
}

tree(){
  mkdir -p "$W/$1/payload"
  cp "$ROOT/claude-sync" "$W/$1/claude-sync"
  cp -R "$ROOT/tests" "$W/$1/tests"
  cp -R "$ROOT/payload/hooks" "$W/$1/payload/hooks"
}

judge live "$ROOT" "$SUITE"
check "the drafts gate allows bash $SUITE" \
  "$([ "$(cat "$W/live/rc")" = 0 ] && echo ok || head -c 300 "$W/live/err")"
check "judging bash $SUITE takes the drafts gate no more than $SUITE_STEPS steps (#5724)" "$(within live "$ROOT")"
printf 'SUITE-NOTE drafts gate steps judging bash %s: %s of the %s step ceiling (#5724)\n' \
  "$SUITE" "$(steps_of live)" "$SUITE_STEPS"

mkdir -p "$W/small/tests"
printf 'echo plain\n' > "$W/small/tests/inner.sh"
printf 'bash %s/small/tests/inner.sh\n' "$W" > "$W/small/tests/outer.sh"
SLACK_GATE_TIME_LOG="$W/counted.time" judge counted "$W/small" tests/outer.sh
told="$(sed -n 's/^judged in \([0-9]*\)\.[0-9]* steps.*/\1/p' "$W/counted.time" 2>/dev/null)"
summed="$(steps_of counted)"
check "the steps recorded by file add up to the count the gate gives for the whole judgement" \
  "$([ "$summed" -gt 0 ] && [ "$((${told:-0} - summed))" -ge 0 ] && [ "$((${told:-0} - summed))" -le 1 ] && echo ok || echo "the files add up to $summed and the gate says '$told'")"
check "a script the judged one runs is recorded under its own name" \
  "$(awk -F '\t' -v want="$W/small/tests/inner.sh" '$1 == "steps" && $2 > 0 && $3 == want { n++ } END { exit !n }' "$W/counted/phases" && echo ok || echo "recorded: $(head -c 300 "$W/counted/phases")")"
mkdir -p "$W/clock"
python3 -c 'import json, sys
print(json.dumps({"tool_name": "Bash", "cwd": sys.argv[1], "tool_input": {"command": "bash " + sys.argv[1] + "/tests/outer.sh"}}))' "$W/small" \
  | env -u SLACK_GATE_TICK_BUDGET SLACK_GATE_CACHE_DIR="$W/clock/cache" SLACK_GATE_PHASE_LOG="$W/clock/phases" \
    bash "$ROOT/payload/hooks/slack-drafts-only-gate.sh" > "$W/clock/out" 2> "$W/clock/err"
echo $? > "$W/clock/rc"
check "on the real clock the same command is answered the same and no steps are recorded" \
  "$(cmp -s "$W/clock/rc" "$W/counted/rc" && cmp -s "$W/clock/out" "$W/counted/out" && cmp -s "$W/clock/err" "$W/counted/err" \
    && grep -q '^phases: ' "$W/clock/phases" && ! grep -q '^steps' "$W/clock/phases" && echo ok || echo "exit $(cat "$W/clock/rc"), log: $(head -c 200 "$W/clock/phases")")"
unread="$(within clock "$W/small")"
check "a judgement that recorded no steps is said to be unmeasured, never within the ceiling" \
  "$([[ "$unread" == "the gate recorded no steps, so nothing was measured"* ]] && echo ok || echo "it said: $unread")"

tree grown-tree
awk -v n="$((SUITE_STEPS / 2))" 'BEGIN { for (i = 0; i < n; i++) print "echo grown" }' >> "$W/grown-tree/$SUITE"
judge grown "$W/grown-tree" "$SUITE"
grown="$(within grown "$W/grown-tree")"
largest="${grown#*largest first: }"; largest="${largest%%; *}"; largest_steps="${largest%% in *}"
grown_said="it said: $grown"
case "$grown" in
  "it took "*" past the ceiling of $SUITE_STEPS."*)
    case "$largest_steps" in
      ''|*[!0-9]*) ;;
      *) [ "$largest" = "$largest_steps in $SUITE" ] && grown_said=ok ;;
    esac ;;
esac
check "a suite grown past the ceiling fails, and the file that grew is named first" "$grown_said"

tree sends-tree
printf 'curl -X POST https://slack.com/api/chat.postMessage -d text=hi\n' >> "$W/sends-tree/$SUITE"
judge sends "$W/sends-tree" "$SUITE"
check "a send in the suite is still refused" "$(refused_send sends)"

tree tool-tree
awk 'NR == 2 { print "curl -X POST https://slack.com/api/chat.postMessage -d text=hi" } { print }' \
  "$ROOT/claude-sync" > "$W/tool-tree/claude-sync"
missed=""; judged=0
while IFS= read -r suite; do
  [ -n "$suite" ] || continue
  judged=$((judged + 1))
  judge "tool$judged" "$W/tool-tree" "$suite"
  [ "$(refused_send "tool$judged")" = ok ] || missed="$missed $suite: $(refused_send "tool$judged");"
done <<< "$(echo "$SUITE"; cd "$ROOT" && grep -l '^\. .*/claude-sync-suite-alone\.sh"' tests/test-*.sh)"
check "a send in the claude-sync each suite runs is refused, for each of the $judged suites" \
  "$([ "$judged" -gt 1 ] && [ -z "$missed" ] && echo ok || echo "$judged judged;$missed")"

echo
echo "$pass passed, $fail failed"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
