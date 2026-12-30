#!/usr/bin/env bash
# The mods' tests on Claude Code in CI (claude-config#3297): tools/install-claude-code.sh, the one
# reader of .github/claude-code-version; tools/report-mods-on-newest-claude-code.sh, which tells Dan
# when the daily run on the newest release fails; and the two workflows that use them.
#
# npm and gh are fakes that log what they were asked, so nothing is downloaded and nothing is posted.
# Every refusal is reached on purpose, and each workflow rule is read from the real files with their
# comments stripped, so the prose explaining a rule can never be what satisfies it (L135).
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
INSTALL="$DIR/install-claude-code.sh"
REPORT="$DIR/report-mods-on-newest-claude-code.sh"
TESTS_WF="$ROOT/.github/workflows/tests.yml"
DAILY_WF="$ROOT/.github/workflows/mods-on-newest-claude-code.yml"

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/test-install-claude-code.XXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}") echo "FAIL: refusing to run: the throwaway directory came back as '$TMPROOT'."; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# ---------------------------------------------------------------------------
# The installer, against a fake npm.
# ---------------------------------------------------------------------------
NPM="$TMPROOT/npm"; NPM_LOG="$TMPROOT/npm.log"
cat > "$NPM" <<'STUB'
#!/bin/bash
echo "$*" >> "$NPM_LOG"
if [ "$1" = view ]; then
  [ -n "${STUB_VIEW_FAIL:-}" ] && { echo "npm error network" >&2; exit 1; }
  if [ "$3" = time ]; then printf '%s\n' "${STUB_TIMES:-}"; else echo "${STUB_NEWEST:-2.1.999}"; fi
  exit 0
fi
if [ "$1" = install ]; then
  [ -n "${STUB_INSTALL_FAIL:-}" ] && { echo "npm error 404 Not Found" >&2; exit 1; }
  prefix=""; spec=""
  while [ $# -gt 0 ]; do case "$1" in --prefix) prefix="$2"; shift 2 ;; @*) spec="$1"; shift ;; *) shift ;; esac; done
  mkdir -p "$prefix/node_modules/.bin"
  built="${STUB_BUILT_VERSION:-${spec##*@}}"
  printf '#!/bin/bash\necho "%s (Claude Code)"\n' "$built" > "$prefix/node_modules/.bin/claude"
  chmod +x "$prefix/node_modules/.bin/claude"
  exit 0
fi
exit 3
STUB
chmod +x "$NPM"
VF="$TMPROOT/claude-code-version"
inst(){   # the whole command, env words first -> out (stdout), err, code
  : > "$NPM_LOG"
  out="$("$@" 2>"$TMPROOT/inst.err")"; code=$?; err="$(cat "$TMPROOT/inst.err")"
}
run_install(){ inst env NPM_BIN="$NPM" NPM_LOG="$NPM_LOG" CLAUDE_CODE_VERSION_FILE="$VF" "$@"; }

printf '# a comment\n\n2.1.300\n' > "$VF"
run_install bash "$INSTALL" "$TMPROOT/cc1"
[ "$code" -eq 0 ] && [ "$out" = "$TMPROOT/cc1/node_modules/.bin/claude" ] && grep -q -- "--prefix $TMPROOT/cc1 .*@anthropic-ai/claude-code@2.1.300$" "$NPM_LOG" \
  && check "#3297 with no version given it installs the one in the file, exactly, and prints only the command's path" ok \
  || check "#3297 with no version given it installs the one in the file, exactly, and prints only the command's path" "exit=$code out=$out err=$err npm: $(cat "$NPM_LOG")"
run_install bash "$INSTALL" "$TMPROOT/cc1"
[ "$code" -eq 0 ] && [ ! -s "$NPM_LOG" ] && grep -q 'already in' <<< "$err" \
  && check "#3297 a folder already holding that version is used without asking npm" ok \
  || check "#3297 a folder already holding that version is used without asking npm" "exit=$code err=$err npm: $(cat "$NPM_LOG")"
printf '2.1.301\n' > "$VF"
run_install bash "$INSTALL" "$TMPROOT/cc1"
[ "$code" -eq 0 ] && grep -q '@anthropic-ai/claude-code@2.1.301$' "$NPM_LOG" \
  && check "#3297 a folder holding another version is installed over" ok \
  || check "#3297 a folder holding another version is installed over" "exit=$code err=$err npm: $(cat "$NPM_LOG")"
run_install bash "$INSTALL" "$TMPROOT/cc2" latest
[ "$code" -eq 2 ] && [ ! -s "$NPM_LOG" ] && [ -z "$out" ] \
  && check "#3297 a version given on the command line, latest included, is refused before npm is asked" ok \
  || check "#3297 a version given on the command line, latest included, is refused before npm is asked" "exit=$code out=$out npm: $(cat "$NPM_LOG")"
refused_all=ok
for bad in 'latest' '^2.1.300' '2.1' '2.1.300
2.1.301' ''; do
  printf '%s\n' "$bad" > "$VF"
  run_install bash "$INSTALL" "$TMPROOT/cc3"
  if [ "$code" -ne 2 ] || [ -s "$NPM_LOG" ] || [ -n "$out" ]; then
    refused_all="file '$(printf '%s' "$bad" | tr '\n' ' ')': exit=$code out=$out"; break
  fi
done
check "#3297 a version file not holding exactly one exact version is refused before npm is asked" "$refused_all"
rm -f "$VF"
run_install bash "$INSTALL" "$TMPROOT/cc3"
[ "$code" -eq 2 ] && grep -q 'is missing' <<< "$err" \
  && check "#3297 a missing version file is refused, saying so" ok || check "#3297 a missing version file is refused, saying so" "exit=$code err=$err"
printf '2.1.302\n' > "$VF"
run_install STUB_INSTALL_FAIL=1 bash "$INSTALL" "$TMPROOT/cc4"
[ "$code" -eq 1 ] && [ -z "$out" ] && grep -q '404 Not Found' <<< "$err" \
  && check "#3297 an npm failure fails with npm's words and prints no path" ok \
  || check "#3297 an npm failure fails with npm's words and prints no path" "exit=$code out=$out err=$err"
run_install STUB_BUILT_VERSION=2.1.250 bash "$INSTALL" "$TMPROOT/cc5"
[ "$code" -eq 1 ] && [ -z "$out" ] && grep -q 'not the build asked for' <<< "$err" \
  && check "#3297 a command answering another version than asked fails" ok \
  || check "#3297 a command answering another version than asked fails" "exit=$code out=$out err=$err"
run_install STUB_NEWEST=2.1.333 bash "$INSTALL" "$TMPROOT/cc6" --newest
[ "$code" -eq 0 ] && grep -q '^view @anthropic-ai/claude-code dist-tags.latest' "$NPM_LOG" && grep -q '@anthropic-ai/claude-code@2.1.333$' "$NPM_LOG" \
  && grep -q 'newest release of @anthropic-ai/claude-code is 2.1.333' <<< "$err" \
  && check "#3297 --newest installs the exact version npm names newest, and says which" ok \
  || check "#3297 --newest installs the exact version npm names newest, and says which" "exit=$code err=$err npm: $(cat "$NPM_LOG")"
run_install STUB_VIEW_FAIL=1 bash "$INSTALL" "$TMPROOT/cc7" --newest
[ "$code" -eq 1 ] && ! grep -q '^install' "$NPM_LOG" && [ -z "$out" ] \
  && check "#3297 --newest with npm not answering installs nothing and fails" ok \
  || check "#3297 --newest with npm not answering installs nothing and fails" "exit=$code out=$out npm: $(cat "$NPM_LOG")"
run_install STUB_NEWEST=2.1.333 STUB_TIMES='{
  "modified": "2026-12-20T01:00:00.000Z",
  "2.1.332": "2026-12-18T01:02:03.004Z",
  "2.1.333": "2026-12-19T05:06:07.008Z"
}' bash "$INSTALL" "$TMPROOT/cc9" --newest
[ "$code" -eq 0 ] && [ "$out" = "$TMPROOT/cc9/node_modules/.bin/claude" ] && [ "$(cat "$TMPROOT/cc9/released" 2>/dev/null)" = "2.1.333 2026-12-19T05:06:07.008Z" ] \
  && [ "$(grep '^view .* time' "$NPM_LOG")" = 'view @anthropic-ai/claude-code time --json --offline' ] \
  && check "#5162 --newest leaves when that release came out beside it, from what npm already holds" ok \
  || check "#5162 --newest leaves when that release came out beside it, from what npm already holds" "exit=$code out=$out released=$(cat "$TMPROOT/cc9/released" 2>/dev/null) npm: $(cat "$NPM_LOG")"
run_install STUB_NEWEST=2.1.333 STUB_TIMES='{ "2.1.3330": "2026-12-19T05:06:07.008Z" }' bash "$INSTALL" "$TMPROOT/cc9" --newest
[ "$code" -eq 0 ] && [ ! -e "$TMPROOT/cc9/released" ] && grep -q 'does not say when 2.1.333 was released' <<< "$err" \
  && check "#5162 with no time for that release it says so, keeps no older answer and still installs" ok \
  || check "#5162 with no time for that release it says so, keeps no older answer and still installs" "exit=$code released=$(cat "$TMPROOT/cc9/released" 2>/dev/null) err=$err"
# The real file, read by the real parser: one exact version.
inst env NPM_BIN="$NPM" NPM_LOG="$NPM_LOG" bash "$INSTALL" "$TMPROOT/cc8"
real_version="$(sed -nE 's/.*@anthropic-ai\/claude-code@([0-9]+\.[0-9]+\.[0-9]+)$/\1/p' "$NPM_LOG")"
[ "$code" -eq 0 ] && [ -n "$real_version" ] \
  && check "#3297 the real .github/claude-code-version holds one exact version ($real_version)" ok \
  || check "#3297 the real .github/claude-code-version holds one exact version" "exit=$code err=$err"

# ---------------------------------------------------------------------------
# The report, against a fake gh.
# ---------------------------------------------------------------------------
GHD="$TMPROOT/gh-bin"; mkdir -p "$GHD"; GH_LOG="$TMPROOT/gh.log"
cat > "$GHD/gh" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "$GH_LOG"
# Under GH_DEBUG=api it logs the allowance GHA_FAKE_ALLOWANCE names, as gh does (gh-allowance.sh).
. "$GHA_FAKE_LOG_LIB" && gha_fake_log
case "$1 $2" in
  "issue list")
    [ "${STUB_GH_FAIL:-}" = list ] && exit 1
    jqx=""; while [ $# -gt 0 ]; do [ "$1" = --jq ] && jqx="$2"; shift; done
    printf '%s' "${STUB_LIST_JSON:-[]}" | jq -r "$jqx" ;;
  "issue comment")
    [ "${STUB_GH_FAIL:-}" = comment ] && exit 1
    while [ $# -gt 0 ]; do [ "$1" = --body-file ] && cp "$2" "$GH_LOG.comment"; shift; done ;;
  "issue create")
    [ "${STUB_GH_FAIL:-}" = create ] && exit 1
    while [ $# -gt 0 ]; do [ "$1" = --body-file ] && cp "$2" "$GH_LOG.body"; shift; done
    echo "https://github.com/o/r/issues/77" ;;
  *) exit 4 ;;
esac
STUB
chmod +x "$GHD/gh"
LOGS="$TMPROOT/logs"; mkdir -p "$LOGS"
printf '2.1.340\n' > "$LOGS/version"
cat > "$LOGS/test-mods.log" <<'LOG'
SUITE-NOTE Claude Code changed since the mods last passed on this Mac: they passed on Claude Code 2.1.328, and 2.1.340 is installed now.
FAIL: every mod in payload/mods passes Claude Code's own checks: exit=1 out=check-mods: 23 of 23 mods type checked
check-mods: secret-guard failed claude plugin test: 2 fail (load average 1.2)
check-mods: mod-kit refused by claude plugin validate: bad event (load average 1.2)
check-mods: goal-box ok (types checked)
SUITE-RESULT passed=500 failed=1
LOG
cat > "$LOGS/load-engine.log" <<'LOG'
FAIL: all: every mod given was seen loading (the control) (never seen loading: picker-manners)
SUITE-RESULT passed=3 failed=1
LOG
cat > "$LOGS/proofs.log" <<'LOG'
Proving on Claude Code 2.1.340: one headless session a proof, a stand in model and a 60s deadline each.
ok: hold and claim: a first change with no pass is refused
FAIL: the baseline: a change on the month old branch, which got no pass, is held (it ran)
SUITE-RESULT passed=48 failed=1
LOG
export GHA_FAKE_LOG_LIB="$ROOT/payload/hooks/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$TMPROOT/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true
report(){   # env words -> out, code; what gh was asked in GH_LOG, what it was given in GH_LOG.body or .comment
  : > "$GH_LOG"; rm -f "$GH_LOG.body" "$GH_LOG.comment"
  out="$(env PATH="$GHD:$PATH" GH_LOG="$GH_LOG" GH_REPO=o/r RUN_URL=https://example.invalid/run/1 "$@" bash "$REPORT" "$LOGS" 2>&1)"; code=$?
}
report RESULT=success
[ "$code" -eq 0 ] && [ ! -s "$GH_LOG" ] \
  && check "#3297 a passing day asks GitHub nothing and posts nothing" ok || check "#3297 a passing day asks GitHub nothing and posts nothing" "exit=$code gh: $(cat "$GH_LOG")"
report RESULT=success STUB_LIST_JSON='[{"number":5,"body":"<!-- mods-on-newest-claude-code -->"}]'
[ "$code" -eq 0 ] && [ ! -s "$GH_LOG" ] \
  && check "#3297 and so does one with the issue still open" ok || check "#3297 and so does one with the issue still open" "exit=$code gh: $(cat "$GH_LOG")"
report RESULT=failure STUB_LIST_JSON='[{"number":9,"body":"something else"}]'
body="$(cat "$GH_LOG.body" 2>/dev/null)"; create="$(grep '^issue create' "$GH_LOG")"
[ "$code" -eq 0 ] && [ -n "$create" ] && ! grep -q '^issue comment' "$GH_LOG" \
  && check "#3297 a failing day with no report open opens one issue" ok || check "#3297 a failing day with no report open opens one issue" "exit=$code out=$out gh: $(cat "$GH_LOG")"
miss=""
for want in '--label priority-p1' '--label bug' '--label mods' '--milestone Ungrouped' '2.1.340'; do
  case "$create" in *"$want"*) ;; *) miss="$miss [$want]" ;; esac
done
[ -z "$miss" ] && check "#3297 labelled priority-p1, bug and mods, in Ungrouped, its title naming the version" ok \
  || check "#3297 labelled priority-p1, bug and mods, in Ungrouped, its title naming the version" "missing$miss in: $create"
miss=""
for want in '<!-- mods-on-newest-claude-code -->' '## Open questions' 'Claude Code: 2.1.340' 'Mods failing: bigger-is-better, mod-kit, picker-manners, secret-guard' 'https://example.invalid/run/1' 'secret-guard failed claude plugin test' \
  'proofs: FAIL: the baseline: a change on the month old branch, which got no pass, is held (it ran)' 'proofs: SUITE-RESULT passed=48 failed=1'; do
  case "$body" in *"$want"*) ;; *) miss="$miss [$want]" ;; esac
done
case "$body" in *goal-box*) miss="$miss [names goal-box, which passed]" ;; esac
[ -z "$miss" ] && check "#3297 its body names the version, each failing mod once, the run and what failed, and has its open questions" ok \
  || check "#3297 its body names the version, each failing mod once, the run and what failed, and has its open questions" "missing$miss in: $body"
case "$body" in *$'\u2014'*|*$'\u2013'*) check "#3297 the issue body uses no dash as punctuation" "$body" ;; *) check "#3297 the issue body uses no dash as punctuation" ok ;; esac
# The proofs on the pinned version beside the newest (#5079): the body names that version and shows
# their lines apart from the newest's, so a reader sees which of the two failed.
echo 2.1.335 > "$LOGS/pinned-version"
printf 'Proving on Claude Code 2.1.335: one headless session a proof.\nok: explain falls back: answered in that picker\nSUITE-RESULT passed=62 failed=0\n' > "$LOGS/proofs-pinned.log"
report RESULT=failure
body="$(cat "$GH_LOG.body" 2>/dev/null)"
miss=""
for want in 'pinned for pull requests, which the guard'"'"'s proofs also ran on: 2.1.335' 'proofs-pinned: SUITE-RESULT passed=62 failed=0' 'proofs: SUITE-RESULT passed=48 failed=1'; do
  case "$body" in *"$want"*) ;; *) miss="$miss [$want]" ;; esac
done
[ -z "$miss" ] && check "#5079 the body names the pinned version the proofs also ran on, with their lines apart from the newest's" ok \
  || check "#5079 the body names the pinned version the proofs also ran on, with their lines apart from the newest's" "missing$miss in: $body"
# Worded from which logs failed (#5079). The newest alone: pull requests are not affected.
create="$(grep '^issue create' "$GH_LOG")"; miss=""
case "$create" in *"Mods fail their tests on the newest Claude Code, 2.1.340"*) ;; *) miss="$miss [title: $create]" ;; esac
case "$body" in *"Pull requests are not affected"*) ;; *) miss="$miss [not affected]" ;; esac
[ -z "$miss" ] && check "#5079 a night failing on the newest alone says pull requests are not affected" ok \
  || check "#5079 a night failing on the newest alone says pull requests are not affected" "missing$miss in: $body"
# A proof failing on the pinned version: pull requests that touch the guard are affected, said in the
# title, the body and a later night's comment alike.
cp "$LOGS/proofs.log" "$TMPROOT/proofs.log.kept"
printf 'SUITE-RESULT passed=62 failed=0\n' > "$LOGS/proofs.log"
printf 'FAIL: explain falls back: answered in that picker\nSUITE-RESULT passed=61 failed=1\n' > "$LOGS/proofs-pinned.log"
report RESULT=failure
body="$(cat "$GH_LOG.body" 2>/dev/null)"
case "$body" in *"Mods failing: bigger-is-better,"*"proofs-pinned: FAIL: explain falls back"*) check "#5079 a proof failing on the pinned version alone still names the guard" ok ;;
  *) check "#5079 a proof failing on the pinned version alone still names the guard" "body: $body" ;; esac
create="$(grep '^issue create' "$GH_LOG")"; miss=""
case "$create" in *"The guard's proofs fail on the pinned Claude Code, 2.1.335, which pull requests use"*) ;; *) miss="$miss [title: $create]" ;; esac
case "$body" in *"so pull requests that touch the guard are affected"*) ;; *) miss="$miss [affected]" ;; esac
case "$body" in *"Pull requests are not affected"*) miss="$miss [still says not affected]" ;; esac
report RESULT=failure STUB_LIST_JSON='[{"number":12,"body":"<!-- mods-on-newest-claude-code -->"}]'
grep -q '^issue comment 12 ' "$GH_LOG" || miss="$miss [no comment on the open issue: $(cat "$GH_LOG")]"
case "$(cat "$GH_LOG.comment" 2>/dev/null)" in *"so pull requests that touch the guard are affected"*) ;; *) miss="$miss [comment: $(cat "$GH_LOG.comment" 2>/dev/null)]" ;; esac
[ -z "$miss" ] && check "#5079 a proof failing on the pinned version says pull requests that touch the guard are affected, in the title, body and comment" ok \
  || check "#5079 a proof failing on the pinned version says pull requests that touch the guard are affected, in the title, body and comment" "missing$miss in: $body"
# The pinned install did not finish: the tests job writes the line the workflow check below holds it
# to, and the report says the install is the cause, never that the proofs failed on it.
rm -f "$LOGS/pinned-version"
printf '%s\n' "FAIL: the guard's proofs ran on the pinned Claude Code (its install did not finish, so they did not run on it)" > "$LOGS/proofs-pinned.log"
report RESULT=failure
body="$(cat "$GH_LOG.body" 2>/dev/null)"; create="$(grep '^issue create' "$GH_LOG")"; miss=""
case "$create" in *"The daily mods run could not install the pinned Claude Code"*) ;; *) miss="$miss [title: $create]" ;; esac
for want in 'did not finish installing, so the guard'"'"'s proofs did not run on it' 'not recorded, so that install did not finish' \
  'proofs-pinned: FAIL: the guard'"'"'s proofs ran on the pinned Claude Code (its install did not finish'; do
  case "$body" in *"$want"*) ;; *) miss="$miss [$want]" ;; esac
done
case "$body" in *"Pull requests are not affected"*|*"touch the guard are affected"*) miss="$miss [worded as a proof failure]" ;; esac
# No proof ran on the pinned version and none failed on the newest, so the guard is not named failing.
case "$body" in *"Mods failing: mod-kit, picker-manners, secret-guard"$'\n'*) ;; *) miss="$miss [the guard named failing though no proof of it ran]" ;; esac
[ -z "$miss" ] && check "#5079 a pinned install that did not finish is named as the cause, in the title, body and lines" ok \
  || check "#5079 a pinned install that did not finish is named as the cause, in the title, body and lines" "missing$miss in: $body"
cp "$TMPROOT/proofs.log.kept" "$LOGS/proofs.log"; rm -f "$LOGS/pinned-version" "$LOGS/proofs-pinned.log"
report RESULT=failure STUB_LIST_JSON='[{"number":9,"body":"x"},{"number":12,"body":"intro\n<!-- mods-on-newest-claude-code -->\nmore"}]'
[ "$code" -eq 0 ] && grep -q '^issue comment 12 ' "$GH_LOG" && ! grep -q '^issue create' "$GH_LOG" \
  && grep -q 'Claude Code: 2.1.340' "$GH_LOG.comment" 2>/dev/null \
  && check "#3297 a failing day with the report open comments on it, naming the version, and opens no second" ok \
  || check "#3297 a failing day with the report open comments on it, naming the version, and opens no second" "exit=$code gh: $(cat "$GH_LOG")"
report RESULT=failure STUB_GH_FAIL=list
[ "$code" -ne 0 ] && ! grep -qE '^issue (create|comment)' "$GH_LOG" \
  && check "#3297 when the open issues cannot be listed it posts nothing and fails, rather than opening a second" ok \
  || check "#3297 when the open issues cannot be listed it posts nothing and fails, rather than opening a second" "exit=$code gh: $(cat "$GH_LOG")"
# The list goes through the allowance helper (#4841). Its own answer under the floor still posts the
# report, one write Dan needs; a run already held by an earlier call posts nothing and says why.
report RESULT=failure GHA_RUN=mods-low GHA_FAKE_ALLOWANCE="core 10 1000"
[ "$code" -eq 0 ] && grep -q '^issue create' "$GH_LOG" \
  && check "#4841 a list under the allowance floor still lets the failure be reported" ok \
  || check "#4841 a list under the allowance floor still lets the failure be reported" "exit=$code out=$out gh: $(cat "$GH_LOG")"
report RESULT=failure GHA_RUN=mods-low
[ "$code" -eq 75 ] && ! grep -qE '^issue (create|comment)' "$GH_LOG" && [ ! -s "$GH_LOG" ] \
  && case "$out" in *"STOPPED FOR THE GITHUB ALLOWANCE"*) true ;; *) false ;; esac \
  && check "#4841 a run already held at the floor asks nothing, posts nothing, exits 75 and says why" ok \
  || check "#4841 a run already held at the floor asks nothing, posts nothing, exits 75 and says why" "exit=$code out=$out gh: $(cat "$GH_LOG")"
report RESULT=failure STUB_GH_FAIL=create
[ "$code" -ne 0 ] && check "#3297 an issue that cannot be opened fails the run, so GitHub's own failure email goes out" ok \
  || check "#3297 an issue that cannot be opened fails the run, so GitHub's own failure email goes out" "exit=$code out=$out"
# The guard's proofs on the real Claude Code (#4185): a day they pass names the guard nowhere.
printf 'ok: hold and claim: a first change with no pass is refused\nSUITE-RESULT passed=49 failed=0\n' > "$LOGS/proofs.log"
report RESULT=failure
body="$(cat "$GH_LOG.body" 2>/dev/null)"
case "$body" in
  *"Mods failing: mod-kit, picker-manners, secret-guard"*"proofs: SUITE-RESULT passed=49 failed=0"*) check "#4185 a day the guard's proofs passed does not name the guard among the failing mods, and still shows their count" ok ;;
  *) check "#4185 a day the guard's proofs passed does not name the guard among the failing mods, and still shows their count" "body: $body" ;;
esac
rm -f "$LOGS/version" "$LOGS/test-mods.log" "$LOGS/load-engine.log" "$LOGS/proofs.log"
report RESULT=failure
body="$(cat "$GH_LOG.body" 2>/dev/null)"
case "$body" in *"proofs.log: not written, so that suite did not run"*) check "#4185 a run that died before the guard's proofs says their log was not written" ok ;;
  *) check "#4185 a run that died before the guard's proofs says their log was not written" "body: $body" ;; esac
case "$body" in *"unknown, because the install did not finish"*"test-mods.log: not written"*)
  check "#3297 a run that died before the tests is still reported, saying the install did not finish" ok ;;
  *) check "#3297 a run that died before the tests is still reported, saying the install did not finish" "exit=$code body: $body" ;; esac

# ---------------------------------------------------------------------------
# The workflows.
# ---------------------------------------------------------------------------
code_of(){ sed 's/[[:space:]]#.*$//; s/^#.*$//' "$1"; }
job_of(){   # $1 = workflow  $2 = job id -> that job's code lines
  code_of "$1" | awk -v j="  $2:" '$0 == j { on = 1; next } on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { on = 0 } on'
}
tw="$(code_of "$TESTS_WF")"; dw="$(code_of "$DAILY_WF")"; parts="$(job_of "$TESTS_WF" parts)"
grep -qE 'bash tools/install-claude-code\.sh "\$HOME/claude-code-for-mods"\)"$' <<< "$parts" \
  && grep -q 'MODS_CLAUDE=' <<< "$parts" \
  && check "#3297 every part installs the version in the file, with no version or --newest given, and names it in MODS_CLAUDE" ok \
  || check "#3297 every part installs the version in the file, with no version or --newest given, and names it in MODS_CLAUDE" "not found in the parts job"
grep -qF "hashFiles('.github/claude-code-version')" <<< "$parts" \
  && check "#3297 the parts' Claude Code is cached on the version file" ok || check "#3297 the parts' Claude Code is cached on the version file" "no cache key on it"
grep -q 'GITHUB_PATH' <<< "$tw" \
  && check "#3297 the checks' Claude Code is kept off every suite's PATH" "tests.yml writes GITHUB_PATH" \
  || check "#3297 the checks' Claude Code is kept off every suite's PATH" ok
# The version is written once: no workflow installs the package itself, or names the pinned version.
bad=""
for wf in "$TESTS_WF" "$DAILY_WF"; do
  wcode="$(code_of "$wf")"
  grep -qE '@anthropic-ai/claude-code|claude-code@|npm (install|i) .*claude' <<< "$wcode" && bad="$bad ${wf##*/} installs the package itself;"
  [ -n "$real_version" ] && grep -qF "$real_version" <<< "$wcode" && bad="$bad ${wf##*/} names $real_version;"
done
[ -z "$bad" ] && check "#3297 neither workflow installs Claude Code but through the installer, or writes its version" ok \
  || check "#3297 neither workflow installs Claude Code but through the installer, or writes its version" "$bad"
# And the file is read by one place: every other code line naming it is a cache key, or the report's
# text to a reader.
other_readers(){   # $1 = a checkout -> every file there naming the version file outside a cache key or the report's text
  # Every text file in the working tree, staged or not and of any type, in one process (#3325): a
  # listing of tracked files of a few types missed a reader not yet added and a script with no
  # extension. Markdown alone is left out, as prose that names the file without reading it. The
  # installer is always among what it lists, so a listing that read nothing is refused, not passed.
  local listed named f bad=""
  listed="$(cd "$1" && git grep --untracked -I -l -F 'claude-code-version' -- ':!*.md' 2>/dev/null)"
  grep -qx 'tools/install-claude-code\.sh' <<< "$listed" \
    || { printf ' (nothing: the listing did not find tools/install-claude-code.sh itself, so it read nothing)'; return; }
  named="$(grep -v -e '^tools/test-install-claude-code\.sh$' -e '^tools/install-claude-code\.sh$' -e '^tools/report-mods-on-newest-claude-code\.sh$' <<< "$listed")"
  for f in $named; do
    case "$f" in
      .github/workflows/*) [ -n "$(code_of "$1/$f" | grep -F 'claude-code-version' | grep -vF "hashFiles('.github/claude-code-version')")" ] && bad="$bad $f" ;;
      *) bad="$bad $f" ;;
    esac
  done
  [ -n "$(grep -v '^[[:space:]]*#' "$1/tools/report-mods-on-newest-claude-code.sh" | grep -F 'claude-code-version' | grep -v '`')" ] && bad="$bad tools/report-mods-on-newest-claude-code.sh (outside its text)"
  printf '%s' "$bad"
}
# A copy git cannot read (a worktree copied without its repository, or one owned by another user) is
# said to be unmeasured rather than failed or passed: it is the machine, not the tree.
if git -C "$ROOT" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
  bad="$(other_readers "$ROOT")"
  [ -z "$bad" ] && check "#3297 .github/claude-code-version is read by tools/install-claude-code.sh alone" ok \
    || check "#3297 .github/claude-code-version is read by tools/install-claude-code.sh alone" "also named, outside a cache key, in:$bad"
else
  echo "SUITE-PART-UNMEASURED that .github/claude-code-version has one reader: git cannot read $ROOT as a checkout here, so its files cannot be listed"
fi
# The guard seen to fail (#3325), on a checkout holding the real readers, a cache key, prose naming the
# file, and then one second reader at a time: one not yet staged, and ones of file types a listing by
# type would skip (a script with no extension, as claude-sync itself is, and a JavaScript file).
OR="$TMPROOT/one-reader"
mkdir -p "$OR/tools" "$OR/.github/workflows"
for f in install-claude-code.sh report-mods-on-newest-claude-code.sh test-install-claude-code.sh; do cp "$DIR/$f" "$OR/tools/$f"; done
printf 'jobs:\n  a:\n    steps:\n      - with:\n          key: cc-${{ hashFiles('"'"'.github/claude-code-version'"'"') }}\n' > "$OR/.github/workflows/w.yml"
printf 'The version is in .github/claude-code-version.\n' > "$OR/README.md"
git -C "$OR" init -q && git -C "$OR" add -A && git -C "$OR" -c user.email=t@t -c user.name=t commit -q -m base
bad="$(other_readers "$OR")"
[ -z "$bad" ] && check "#3325 a checkout whose only reader is the installer passes, prose and a cache key included" ok \
  || check "#3325 a checkout whose only reader is the installer passes, prose and a cache key included" "named:$bad"
second_reader(){   # $1 = path in the fixture  $2 = staged or untracked -> did the guard name it
  printf 'v=$(cat .github/claude-code-version)\n' > "$OR/$1"
  [ "$2" = staged ] && git -C "$OR" add -- "$1"
  bad="$(other_readers "$OR")"
  case " $bad " in *" $1 "*) check "#3325 a second reader, $2, in $1, is named" ok ;;
    *) check "#3325 a second reader, $2, in $1, is named" "named:${bad:- nothing}" ;; esac
  git -C "$OR" rm -q --cached --ignore-unmatch -- "$1" > /dev/null; rm -f "$OR/$1"
}
second_reader tools/second-reader.py staged
second_reader tools/second-reader.sh untracked
second_reader tools/second-reader staged
second_reader tools/second-reader.js staged
# A folder that is no checkout at all lists nothing, which must never read as no second reader.
mkdir -p "$TMPROOT/not-a-checkout/tools"
cp "$DIR/install-claude-code.sh" "$DIR/report-mods-on-newest-claude-code.sh" "$TMPROOT/not-a-checkout/tools/"
case "$(other_readers "$TMPROOT/not-a-checkout")" in
  *"read nothing"*) check "#3325 a listing that read nothing is refused, not passed" ok ;;
  *) check "#3325 a listing that read nothing is refused, not passed" "it passed or named something else" ;;
esac
# The daily run: on a schedule and by hand only, the newest release, and only the job running no
# Claude Code may write.
on="$(printf '%s\n' "$dw" | awk '/^on:/ { on = 1; next } on && /^[A-Za-z]/ { on = 0 } on')"
# Its triggers are exactly these two, so any other (a push, a pull request, another workflow) fails.
triggers="$(sed -n 's/^  \([a-z_]*\):.*$/\1/p' <<< "$on" | LC_ALL=C sort | paste -sd' ' -)"
[ "$triggers" = "schedule workflow_dispatch" ] \
  && check "#3297 the daily run is on a schedule and never on a push or a pull request, so it cannot turn one red" ok \
  || check "#3297 the daily run is on a schedule and never on a push or a pull request, so it cannot turn one red" "on: $(printf '%s' "$on" | tr '\n' ' ')"
dtests="$(job_of "$DAILY_WF" tests)"; dreport="$(job_of "$DAILY_WF" report)"
grep -q 'bash tools/install-claude-code\.sh .* --newest)"$' <<< "$dtests" && grep -q 'bash tests/test-mods\.sh' <<< "$dtests" \
  && grep -q 'bash tests/test-mods-load-engine\.sh' <<< "$dtests" \
  && check "#3297 the daily run installs the newest release and runs the real tree and the load test on it" ok \
  || check "#3297 the daily run installs the newest release and runs the real tree and the load test on it" "not found in its tests job"
download_switch="$(sed -nE 's/^elif \[ "\$\{([A-Z_]+):-\}" = off \]; then$/\1/p' "$ROOT/tools/check-mods.sh")"
routes_step="$(awk '/^      - / { if (s ~ /bash tests\/test-mods\.sh/) printf "%s", s; s = "" } { s = s $0 "\n" } END { if (s ~ /bash tests\/test-mods\.sh/) printf "%s", s }' <<< "$dtests")"
grep -qE "^          CHECK_MODS_REQUIRE_ROUTES:[[:space:]]*'1'[[:space:]]*$" <<< "$routes_step" && [ -n "$download_switch" ] && ! grep -qF "$download_switch" <<< "$dtests" \
  && check "#5162 the daily run requires the security default's routes to be read, so a build nobody could read fails it" ok \
  || check "#5162 the daily run requires the security default's routes to be read, so a build nobody could read fails it" "step: $routes_step"
newest_step="$(awk '/^      - / { if (s ~ /install-claude-code\.sh .* --newest/) printf "%s", s; s = "" } { s = s $0 "\n" }' <<< "$dtests")"
grep -qF "printf 'CHECK_MODS_RELEASED=%s\\n' \"\$(cat \"\$RUNNER_TEMP/claude-code/released\" 2>/dev/null)\" >> \"\$GITHUB_ENV\"" <<< "$newest_step" \
  && check "#5162 the daily run hands on when the newest release came out, so a tag that is only late fails nothing" ok \
  || check "#5162 the daily run hands on when the newest release came out, so a tag that is only late fails nothing" "step: $newest_step"
cp "$LOGS/test-mods.log" "$TMPROOT/test-mods.log.kept"
unread_line="$(grep -oE 'echo "check-mods: FAILED: no security default route was found' "$ROOT/tools/check-mods.sh" | sed 's/^echo "//')"
printf "FAIL: every mod of part 1 of 7 in payload/mods passes Claude Code's own checks: exit=1 out=check-mods: 4 of 4 mods type checked\n%s in /x/claude, and GitHub answered HTTP 503\nSUITE-RESULT passed=0 failed=1\n" "$unread_line" > "$LOGS/test-mods.log"
report RESULT=failure
case "$(cat "$GH_LOG.body" 2>/dev/null)" in *'test-mods: check-mods: FAILED: no security default route was found in /x/claude, and GitHub answered HTTP 503'*)
  check "#5162 and the issue says so in the words check-mods.sh prints" ok ;;
  *) check "#5162 and the issue says so in the words check-mods.sh prints" "line: $unread_line body: $(cat "$GH_LOG.body" 2>/dev/null)" ;; esac
RF="$TMPROOT/routes-differ"; mkdir -p "$RF/mods/one/.claude-plugin" "$RF/mods/one/hooks"
printf '{ "name": "one", "version": "0.1.0", "description": "x" }\n' > "$RF/mods/one/.claude-plugin/plugin.json"
printf '{ "modules": ["./register.ts"] }\n' > "$RF/mods/one/hooks/hooks.json"
printf 'export const register = () => {}\n' > "$RF/mods/one/hooks/register.ts"
printf '{ "extends": "./.claude-plugin/types/tsconfig.json" }\n' > "$RF/mods/one/tsconfig.json"
printf '#!/bin/bash\nexit 0\n' > "$RF/tsc"
{ printf '#!/bin/bash\n[ "$1" = --version ] && echo "2.1.340 (Claude Code)"\nexit 0\n'
  sed -n '/^BYPASSED_ROUTES_SINCE="/,/"$/p' "$ROOT/tools/check-mods.sh" | sed 's/^BYPASSED_ROUTES_SINCE="//; s/"$//' | cut -f1 | grep -v '[{*]\|^session\.compact$' \
    | sed 's/.*/# e("&",(n,o,t)=>t.to(o,"append"))/'
  printf '# e("brand.new",(n,o,t)=>t.to(o,"append"))\n'; } > "$RF/claude"
chmod +x "$RF/tsc" "$RF/claude"
{ echo "FAIL: every mod of part 1 of 7 in payload/mods passes Claude Code's own checks: exit=1 out=check-mods: 1 of 1 mods type checked"
  CHECK_MODS_LAST_PASSED= CHECK_MODS_FAILURE_OUTPUT= CLAUDE_BIN="$RF/claude" TSC_BIN="$RF/tsc" bash "$ROOT/tools/check-mods.sh" "$RF/mods" 2>&1; } > "$LOGS/test-mods.log"
report RESULT=failure
body="$(cat "$GH_LOG.body" 2>/dev/null)"
grep '^test-mods: check-mods: ' <<< "$body" | grep 'routes past the user tier:' | grep 'not listed: brand\.new' | grep -q 'no longer routed: .*session\.compact' \
  && grep '^test-mods: check-mods: ' <<< "$body" | grep -q 'routes past the user tier for some of their calls:.*no longer routed: ' \
  && check "#5162 the issue says which routes were added and which were dropped, for either list" ok \
  || check "#5162 the issue says which routes were added and which were dropped, for either list" "body: $body log: $(cat "$LOGS/test-mods.log")"
grep '^test-mods: check-mods: ' <<< "$body" | grep -q 'the documentation names session\.compact as a route' \
  && check "#5162 and which documented route the reading did not find" ok \
  || check "#5162 and which documented route the reading did not find" "body: $body"
cp "$TMPROOT/test-mods.log.kept" "$LOGS/test-mods.log"
# The real tree is checked in parts (#3622): each suite sourcing tests/mods-real-tree.sh is a part, and
# a part the daily run left out would leave its mods untried on the newest release with nothing red.
# Each writes into the one test-mods.log the report reads: test-mods.sh starts it, and every other part
# adds to it, so no part's lines are written over.
rt_missing=""
while IFS= read -r p; do
  [ -n "$p" ] || continue
  rt_to='>>'; [ "${p##*/}" = test-mods.sh ] && rt_to='>'
  grep -qF "bash tests/${p##*/} $rt_to \"\$RUNNER_TEMP/mods-logs/test-mods.log\" 2>&1" <<< "$dtests" || rt_missing="$rt_missing tests/${p##*/}"
done <<< "$(grep -l -E '^[[:space:]]*(\.|source)[[:space:]].*mods-real-tree\.sh' "$ROOT"/tests/test-*.sh 2>/dev/null)"
[ -n "$(grep -l -E '^[[:space:]]*(\.|source)[[:space:]].*mods-real-tree\.sh' "$ROOT"/tests/test-*.sh 2>/dev/null)" ] && [ -z "$rt_missing" ] \
  && check "#3622 the daily run runs every part of the real tree into test-mods.log" ok \
  || check "#3622 the daily run runs every part of the real tree into test-mods.log" "not run into test-mods.log:${rt_missing:- no part found}"
# The guard's proofs run there too. They are real sessions, so a pull request runs them only when it
# touches what they exercise, and this run is the one place they meet a release nobody pinned. It
# asks for them by name, since on main the suite would otherwise skip itself, and a run of them that
# measured nothing must fail there, since nothing else would say so.
grep -qF 'BIB_PROOFS_ALWAYS=1 BIB_PROOFS_MUST_MEASURE=1 bash tests/test-bigger-is-better-proofs.sh > "$RUNNER_TEMP/mods-logs/proofs.log" 2>&1; proofs_rc=$?' <<< "$dtests" \
  && check "#4185 the daily run runs the guard's proofs on the newest release, asked for by name, where an unmeasured run fails, into a log of their own" ok \
  || check "#4185 the daily run runs the guard's proofs on the newest release, asked for by name, where an unmeasured run fails, into a log of their own" "not found in its tests job"
last_test="$(grep -E '^[[:space:]]*\[ "\$mods_rc" -eq 0 \]' <<< "$dtests" | tail -1)"
case "$last_test" in *'[ "$proofs_rc" -eq 0 ]'*) check "#4185 and the step fails when the proofs did" ok ;;
  *) check "#4185 and the step fails when the proofs did" "the step's last line: $last_test" ;; esac
# The proofs run on the pinned version too, in the same job (#5079), so a night red on the newest
# beside green on the pinned names the release, with nothing else different between the two runs.
grep -qE '^[[:space:]]*pinned_bin="\$\(bash tools/install-claude-code\.sh "\$RUNNER_TEMP/claude-code-pinned"\)"$' <<< "$dtests" \
  && grep -qF 'echo "PINNED_CLAUDE=$pinned_bin" >> "$GITHUB_ENV"' <<< "$dtests" \
  && grep -qF 'BIB_PROOFS_ALWAYS=1 BIB_PROOFS_MUST_MEASURE=1 BIB_PROOFS_CLAUDE="$PINNED_CLAUDE" bash tests/test-bigger-is-better-proofs.sh > "$RUNNER_TEMP/mods-logs/proofs-pinned.log" 2>&1; pinned_rc=$?' <<< "$dtests" \
  && check "#5079 the daily run also runs the guard's proofs on the pinned version, installed from the file with no --newest, into proofs-pinned.log" ok \
  || check "#5079 the daily run also runs the guard's proofs on the pinned version, installed from the file with no --newest, into proofs-pinned.log" "not found in its tests job"
case "$last_test" in *'[ "$pinned_rc" -eq 0 ]'*) check "#5079 and the step fails when the proofs on the pinned version did" ok ;;
  *) check "#5079 and the step fails when the proofs on the pinned version did" "the step's last line: $last_test" ;; esac
# A pinned install that fails stops nothing else, and is never run as some other claude: with no
# PINNED_CLAUDE the step writes the one line the report reads as that cause, and fails.
pinned_step="$(awk '/^      - / { if (s ~ /claude-code-pinned/) printf "%s", s; s = "" } { s = s $0 "\n" } END { if (s ~ /claude-code-pinned/) printf "%s", s }' <<< "$dtests")"
miss=""
grep -qE '^        continue-on-error:[[:space:]]*true[[:space:]]*$' <<< "$pinned_step" || miss="$miss [the pinned install is not continue-on-error]"
grep -qF 'if [ -n "${PINNED_CLAUDE:-}" ]; then' <<< "$dtests" || miss="$miss [the pinned proofs are not run only when PINNED_CLAUDE is set]"
grep -qF "echo \"FAIL: the guard's proofs ran on the pinned Claude Code (its install did not finish, so they did not run on it)\" > \"\$RUNNER_TEMP/mods-logs/proofs-pinned.log\"; pinned_rc=1" <<< "$dtests" \
  || miss="$miss [no line the report reads when the pinned install did not finish]"
[ -z "$miss" ] && check "#5079 a pinned install that fails stops no other suite, and its proofs then fail saying the install did not finish" ok \
  || check "#5079 a pinned install that fails stops no other suite, and its proofs then fail saying the install did not finish" "${miss# }"
# A failing proof's whole session folder is kept for a week, and only on a failing run: the proofs
# write it where BIB_PROOFS_KEEP_FAILED says, less any file holding a secret. The guard's records sit
# in hidden folders, which the upload leaves out unless told otherwise.
keep_sessions_says(){   # keep_sessions_says <workflow> -> ok, or what its kept sessions lack
  local job up days out=""
  job="$(job_of "$1" tests)"
  grep -qF 'BIB_PROOFS_KEEP_FAILED: ${{ runner.temp }}/proof-sessions' <<< "$job" || out="$out the proofs are not told where to keep a failing session;"
  up="$(awk '/^      - / { if (s ~ /path: \$\{\{ runner\.temp \}\}\/proof-sessions/) printf "%s", s; s = "" } { s = s $0 "\n" } END { if (s ~ /path: \$\{\{ runner\.temp \}\}\/proof-sessions/) printf "%s", s }' <<< "$job")"
  [ -n "$up" ] || { printf '%s' "$out no step uploads the kept sessions;"; return; }
  grep -qE '^        uses:[[:space:]]*actions/upload-artifact@' <<< "$up" || out="$out the step does not upload an artifact;"
  grep -qE '^        if:[[:space:]]*failure\(\)[[:space:]]*$' <<< "$up" || out="$out it does not run only on failure;"
  grep -qE '^          include-hidden-files:[[:space:]]*true[[:space:]]*$' <<< "$up" || out="$out it leaves out the hidden folders the guard's records are in;"
  days="$(sed -n 's/^[[:space:]]*retention-days:[[:space:]]*//p' <<< "$up" | sed 's/[[:space:]]*$//')"
  case "$days" in [1-7]) ;; *) out="$out its retention-days is '$days', not 1 to 7;" ;; esac
  printf '%s' "${out:-ok}"
}
r="$(keep_sessions_says "$DAILY_WF")"
[ "$r" = ok ] && check "#5079 a failing night keeps each failing proof's sessions, on failure alone, hidden folders included, for at most 7 days" ok \
  || check "#5079 a failing night keeps each failing proof's sessions, on failure alone, hidden folders included, for at most 7 days" "$r"
# Seen to fail, one fault at a time, on copies of the workflow.
for broken in 's/^        if: failure()$/        if: always()/|kept on a passing run too|not run only on failure' \
  's/^          retention-days: 7$/          retention-days: 30/|kept 30 days|not 1 to 7' \
  '/^          include-hidden-files: true$/d|kept without its hidden folders|hidden folders'; do
  IFS='|' read -r edit what want <<< "$broken"
  sed "$edit" "$DAILY_WF" > "$TMPROOT/daily-broken.yml"
  case "$(keep_sessions_says "$TMPROOT/daily-broken.yml")" in
    *"$want"*) check "#5079 refused: sessions $what" ok ;;
    *) check "#5079 refused: sessions $what" "it said: $(keep_sessions_says "$TMPROOT/daily-broken.yml")" ;;
  esac
done
top_perm="$(printf '%s\n' "$dw" | awk '/^permissions:/ { on = 1; next } on && /^[A-Za-z]/ { on = 0 } on')"
! grep -qE ':[[:space:]]*write' <<< "$top_perm
$dtests" &&grep -qE '^      issues:[[:space:]]*write' <<< "$dreport" \
  && ! grep -qE 'install-claude-code|tests/test-' <<< "$dreport" \
  && check "#3297 only the report job may write, and it runs no Claude Code and no suite" ok \
  || check "#3297 only the report job may write, and it runs no Claude Code and no suite" "permissions or steps are not split that way"
grep -q 'needs: tests' <<< "$dreport" && grep -q 'if: always()' <<< "$dreport" \
  && grep -qF 'RESULT: ${{ needs.tests.result }}' <<< "$dreport" \
  && check "#3297 the report runs whatever the tests did, and is handed their result" ok \
  || check "#3297 the report runs whatever the tests did, and is handed their result" "needs, always() or RESULT missing"
missing=""
for j in tests report; do grep -qE '^    timeout-minutes: [0-9]+$' <<< "$(job_of "$DAILY_WF" "$j")" || missing="$missing $j"; done
[ -z "$missing" ] && check "#3297 every job of the daily run has a timeout" ok || check "#3297 every job of the daily run has a timeout" "none on:$missing"
grep -q '^  cancel-in-progress: false' <<< "$dw" \
  && check "#3297 two daily runs never overlap or cancel each other, so one failure is one issue" ok \
  || check "#3297 two daily runs never overlap or cancel each other, so one failure is one issue" "no uncancelled concurrency group"

for t in "$INSTALL" "$REPORT"; do
  [ -x "$t" ] && check "${t#"$ROOT"/} is executable" ok || check "${t#"$ROOT"/} is executable" "not executable"
done

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
