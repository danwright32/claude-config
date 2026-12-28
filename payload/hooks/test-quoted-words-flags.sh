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
. "$DIR/lib/quoted-words-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/quoted-words-harness.sh is missing, so there is no table of hooks and nothing to ask them by. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

. "$DIR/lib/hooks-without.sh" || {
  echo "FAIL: $(basename "$0"): lib/hooks-without.sh is missing, so no copy of the hooks can be made without a library. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

echo "a cut flag, a cut word beside one, a cut word in a substitution a string holds and a judged value in a dollar quote are answered as the plain command is"
while IFS='|' read -r hook who plain cmd; do
  [ -n "$hook" ] || continue
  base="$(answer "$hook" "$who" "$plain")"
  if [ "$base" = "$(answer "$hook" "$who" "uptime")" ]; then
    check "control: $hook reads [$plain]" "it answers [$base], as it does for a command naming nothing"
    continue
  fi
  check_eq "$hook answers [$cmd] as it answers [$plain]" "$base" "$(answer "$hook" "$who" "$cmd")"
done <<'FLAGS'
no-verify-gate.sh|agent|git commit -n -m x|git c\ommit -\n -m x
no-verify-gate.sh|agent|git commit -n -m x|git "c"'ommit' "-"'n' -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git commit --no-verif\y -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git c\ommit --no-verif\y -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git c"om"mit "--no"'-verify' -m x
no-verify-gate.sh|agent|git commit --no-verify -m x|git c\ommit $'--no-verify' -m x
no-verify-gate.sh|agent|git push --no-verify origin feature|git pu\sh --n\o-verify origin feature
no-verify-gate.sh|agent|git push --no-verify origin feature|git 'pu'"sh" \--no-verify origin feature
amend-force-push-gate.sh|agent|git push --force origin main|git push --for\ce origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push "-"'-force' origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push '--for'"ce" origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push \--force origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push $'--force' origin main
amend-force-push-gate.sh|agent|git push --force origin main|git push $'--f\x6frce' origin main
amend-force-push-gate.sh|agent|git push -f origin main|git push -\f origin main
amend-force-push-gate.sh|agent|git push -f origin main|git push "-"'f' origin main
amend-force-push-gate.sh|agent|git commit --amend -m x|git commit --am\end -m x
amend-force-push-gate.sh|agent|git commit --amend -m x|git commit "--"'amend' -m x
amend-force-push-gate.sh|agent|echo "$(git push --force origin main)"|echo "$(g\it pu\sh --f\orce origin main)"
no-verify-gate.sh|agent|echo "$(git commit -n -m x)"|echo "$(git c\ommit -\n -m x)"
env-print-gate.sh|agent|echo "$(env)"|echo "$(e\nv)"
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch 123 --interval $'30'
check-gh-watch-interval.sh|main|gh run watch 123 -i 30|gh run watch 123 -i $'30'
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch 123 --interval $'\x33\x30'
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch 123 --interval 3$'0'
check-gh-watch-interval.sh|main|gh pr checks 7 --watch --interval 30|gh pr checks 7 --watch --interval $'30'
check-gh-watch-interval.sh|main|gh run watch 123 --interval 30|gh run watch $'30' --interval $'30'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f $'state=closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f state=$'closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f $'state=clo\x73ed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 --field state=closed|gh api -X PATCH repos/o/r/issues/7 --field $'state=closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/milestones/7 -f state=closed|gh api -X PATCH repos/o/r/milestones/7 -f $'state=closed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 --field=state=closed|gh api -X PATCH repos/o/r/issues/7 --field=$'state=closed'
design-score-gate.sh|main|gh api repos/o/r/issues/7 -f state=closed|gh api repos/o/r/issues/7 -f $'state=clo\x73ed'
design-score-gate.sh|main|gh api -X PATCH repos/o/r/issues/7 -f state=closed|gh api -X PATCH repos/o/r/issues/7 -f state=closed -f $'state_reason=not_planned'
FLAGS
WATCH='gh run watch 123 --interval'
check_eq "control: check-gh-watch-interval.sh passes an interval of 90 seconds in a dollar quote, as it does plain" \
  "$(answer check-gh-watch-interval.sh main "$WATCH 90")" "$(answer check-gh-watch-interval.sh main "$WATCH \$'90'")"
check_eq "control: check-gh-watch-interval.sh refuses an interval of 30 seconds and passes one of 90" "differ" \
  "$([ "$(answer check-gh-watch-interval.sh main "$WATCH 30")" != "$(answer check-gh-watch-interval.sh main "$WATCH 90")" ] && echo differ || echo same)"
check_eq "control: check-gh-watch-interval.sh leaves an interval held in a variable to run" \
  "$(answer check-gh-watch-interval.sh main "$WATCH 90")" "$(answer check-gh-watch-interval.sh main "$WATCH \$N")"
check_eq "control: check-gh-watch-interval.sh leaves an interval of \$30 to run where a dollar quote stands in another word" \
  "$(answer check-gh-watch-interval.sh main "$WATCH 90")" "$(answer check-gh-watch-interval.sh main "gh run watch \$'30' --interval \$30")"
PATCH='gh api -X PATCH repos/o/r/issues/7 -f'
check_eq "control: design-score-gate.sh passes a state that is not closed in a dollar quote, as it does plain" \
  "$(answer design-score-gate.sh main "$PATCH state=open")" "$(answer design-score-gate.sh main "$PATCH \$'state=open'")"
check_eq "control: design-score-gate.sh denies a close and passes a state that is not closed" "differ" \
  "$([ "$(answer design-score-gate.sh main "$PATCH state=closed")" != "$(answer design-score-gate.sh main "$PATCH state=open")" ] && echo differ || echo same)"
while IFS='|' read -r typed word want; do
  [ -n "$typed" ] || continue
  check_eq "the reader gives [$word] of [$typed] as [$want]" "$want" \
    "$(printf '%s' "$typed" | "$REAL_PY" "$DIR/lib/shell-words.py" dollar-word "$word")"
done <<'TYPED'
gh run watch 1 --interval $'30'|$30|30
gh run watch 1 --interval $'\x33\x30'|$\x33\x30|30
gh run watch 1 --interval $'\063\060'|$\063\060|30
gh run watch 1 --interval 3$'0'|3$0|30
gh run watch $'30' --interval $30|$30|$30
gh run watch $30 --interval $'30'|$30|30
gh run watch 1 --interval "$'30'"|$'30'|$'30'
gh run watch 1 --interval $30|$30|
gh run watch 1 --interval $'30'|$31|
gh api x -f $'state=closed'|$state=closed|state=closed
gh api x -f state=$'closed'|state=$closed|state=closed
gh api x -f $'state=clo\x73ed'|$state=clo\x73ed|state=closed
gh api x -f $'a b'|$a b|a b
gh api x -f $'it\'s'|$it\'s|
TYPED

echo "a gate whose lib/brace-pair.sh is gone or cut short answers for a cut word as it does with it"
for bp_how in gone cut; do
  hooks_without "$TMPROOT/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$TMPROOT/bp-$bp_how"
  check_eq "amend-force-push-gate.sh with lib/brace-pair.sh $bp_how refuses [g\\it push --force origin main]" \
    "$(answer amend-force-push-gate.sh agent 'git push --force origin main')" "$(answer_at "$TMPROOT/bp-$bp_how/amend-force-push-gate.sh" agent 'g\it push --force origin main')"
  check_eq "amend-force-push-gate.sh with lib/brace-pair.sh $bp_how refuses [git \"pu\"sh --force origin main]" \
    "$(answer amend-force-push-gate.sh agent 'git push --force origin main')" "$(answer_at "$TMPROOT/bp-$bp_how/amend-force-push-gate.sh" agent 'git "pu"sh --force origin main')"
  check_eq "no-verify-gate.sh with lib/brace-pair.sh $bp_how refuses [git c\\ommit -n -m x]" \
    "$(answer no-verify-gate.sh agent 'git commit -n -m x')" "$(answer_at "$TMPROOT/bp-$bp_how/no-verify-gate.sh" agent 'git c\ommit -n -m x')"
  check_eq "check-wrapped-commands.sh with lib/brace-pair.sh $bp_how refuses [bash /tmp/quoted-words.sh && g\\it status]" \
    "$(answer check-wrapped-commands.sh main 'bash /tmp/quoted-words.sh && git status')" "$(answer_at "$TMPROOT/bp-$bp_how/check-wrapped-commands.sh" main 'bash /tmp/quoted-words.sh && g\it status')"
  check_eq "check-wrapped-commands.sh with lib/brace-pair.sh $bp_how refuses [ba'sh' /tmp/quoted-words.sh && git status]" \
    "$(answer check-wrapped-commands.sh main 'bash /tmp/quoted-words.sh && git status')" "$(answer_at "$TMPROOT/bp-$bp_how/check-wrapped-commands.sh" main "ba'sh' /tmp/quoted-words.sh && git status")"
  check_eq "db-write-ask.sh with lib/brace-pair.sh $bp_how asks about [ps\\ql -c 'delete from t']" \
    "$(answer db-write-ask.sh main "psql -c 'delete from t'")" "$(answer_at "$TMPROOT/bp-$bp_how/db-write-ask.sh" main "ps\\ql -c 'delete from t'")"
  check_eq "db-write-ask.sh with lib/brace-pair.sh $bp_how asks about [mon'go'sh --eval x]" \
    "$(answer db-write-ask.sh main "mongosh --eval x")" "$(answer_at "$TMPROOT/bp-$bp_how/db-write-ask.sh" main "mon'go'sh --eval x")"
  ds_plain="$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main 'gh issue close 7')"
  check_eq "control: design-score-gate.sh with lib/brace-pair.sh $bp_how hands [gh issue close 7] to its judge" "differ" \
    "$([ "$ds_plain" != "$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main uptime)" ] && echo differ || echo same)"
  check_eq "design-score-gate.sh with lib/brace-pair.sh $bp_how answers [gh issue c\\lose 7] as the plain close" \
    "$ds_plain" "$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main 'gh issue c\lose 7')"
  check_eq "design-score-gate.sh with lib/brace-pair.sh $bp_how answers [gh issue \"de\"lete 7] as the plain close" \
    "$ds_plain" "$(answer_at "$TMPROOT/bp-$bp_how/design-score-gate.sh" main 'gh issue "de"lete 7')"
done
check_eq "control: db-write-ask.sh leaves on its screen for [echo 'go' sh], which cuts no word" \
  "$(answer db-write-ask.sh main uptime)" "$(answer db-write-ask.sh main "echo 'go' sh")"

echo "a gate with no library and no reader beside it answers a command that holds quoting as it did"

for alone in announce-label-ask.sh check-rtk-init.sh check-work-names-publish.sh check-wrapped-commands.sh \
  db-write-ask.sh no-session-link-in-comments.sh pr-review-push-gate.sh review-before-pr-gate.sh; do
  mkdir -p "$TMPROOT/alone/${alone%.sh}" && cp "$DIR/$alone" "$TMPROOT/alone/${alone%.sh}/"
  idle="$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main uptime)"
  check_eq "control: $alone alone is there and runs" "ran" "$([ "${idle%% *}" != 127 ] && echo ran || echo "answered $idle")"
  check_eq "$alone alone answers [grep -n 'foo' \"a b\"] as it answers uptime" \
    "$idle" "$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main "grep -n 'foo' \"a b\"")"
  check_eq "$alone alone answers a command of two lines as it answers uptime" \
    "$idle" "$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main "echo one${NL}echo two")"
  check_eq "$alone alone answers [printf 'a\\tb'] as it answers uptime" \
    "$idle" "$(answer_at "$TMPROOT/alone/${alone%.sh}/$alone" main "printf 'a\\tb'")"
done
alone_braced="$(answer_at "$TMPROOT/alone/pr-review-push-gate/pr-review-push-gate.sh" main 'ls src/{a,b}')"
check_eq "control: pr-review-push-gate.sh alone still refuses a command holding a pair of braces" "2 -- said" "$alone_braced"

qw_result
