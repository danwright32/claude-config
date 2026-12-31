#!/usr/bin/env bash
# Holds three decisions in .github/workflows/tests.yml that the September 2026 CI review made
# (claude-config#598), each of which a later edit could quietly undo:
#
#   #594 a run on main is never cancelled by the next push. 207 of 602 runs on main that month were
#        cancelled, and those were exactly the runs that would have said which commit turned main red.
#
#   #597 every action is pinned to a full commit hash on a runtime GitHub still supports, so the code
#        that runs cannot change under the same tag and a deprecated runtime cannot fail every run at
#        once on the day it is switched off.
#
#   #597 the runner image is named, never ubuntu-latest, so the image moving underneath (to Ubuntu 26
#        on 2026-10-19) cannot turn main red with no commit to blame. Moving to a new image is then a
#        commit somebody makes and CI judges, rather than a date.
#
# Each rule is a function over a workflow FILE, and each is run against a fixture that breaks it
# before it is believed about the real file. A check never seen to fail could be passing because it
# reads nothing (L1, L159).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKFLOWS="$DIR/../.github/workflows"
REAL="$WORKFLOWS/tests.yml"

pass=0; fail=0
check(){ if [[ "$2" == "ok" ]]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 ($2)"; fi; }

[ -f "$REAL" ] || { echo "test-ci-workflow: no workflow at $REAL, so nothing was checked." >&2; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.ciworkflow.XXXXXXXX")" || TMPROOT=""
case "${TMPROOT%/}" in
  ''|/|"${HOME%/}"|"${TMPDIR:-/tmp}"|"${TMPDIR:-/tmp}"/)
    echo "test-ci-workflow: refusing to run: the throwaway directory came back as '$TMPROOT'." >&2
    exit 2 ;;
esac
trap 'rm -rf "$TMPROOT"' EXIT

# Comments are stripped before anything is read, so the prose explaining a rule can never be what
# satisfies it (L135).
code_of(){ sed 's/[[:space:]]#.*$//; s/^#.*$//' "$1"; }

# ---------------------------------------------------------------------------
# #594: main is never cancelled.
# ---------------------------------------------------------------------------
# Answers "ok" or why not. Cancelling is still wanted on pull request branches, where a newer push
# really does supersede the old one, so what is required is a condition that is false on main, not
# the removal of cancelling altogether.
main_not_cancelled(){ # main_not_cancelled <workflow>
  local v
  v="$(code_of "$1" | sed -n 's/^[[:space:]]*cancel-in-progress:[[:space:]]*//p')"
  case "$v" in
    '') echo ok ;;
    true) echo "cancel-in-progress is plain true, so every run on main is cancelled by the next push" ;;
    false) echo ok ;;
    *"github.ref != 'refs/heads/main'"*) echo ok ;;
    *) echo "cancel-in-progress is '$v', which does not visibly exclude main" ;;
  esac
}
printf 'concurrency:\n  group: tests-${{ github.ref }}\n  cancel-in-progress: true # superseded\n' > "$TMPROOT/cancels.yml"
r="$(main_not_cancelled "$TMPROOT/cancels.yml")"
[ "$r" != ok ] \
  && check "#594 a workflow that cancels every superseded run is refused" ok \
  || check "#594 a workflow that cancels every superseded run is refused" "it passed"
printf 'concurrency:\n  # cancel-in-progress: ${{ github.ref != '"'"'refs/heads/main'"'"' }}\n  cancel-in-progress: true\n' > "$TMPROOT/comment-only.yml"
r="$(main_not_cancelled "$TMPROOT/comment-only.yml")"
[ "$r" != ok ] \
  && check "#594 and a comment holding the right expression does not satisfy it" ok \
  || check "#594 and a comment holding the right expression does not satisfy it" "it passed"
r="$(main_not_cancelled "$REAL")"
[ "$r" = ok ] \
  && check "#594 the real workflow never cancels a run on main" ok \
  || check "#594 the real workflow never cancels a run on main" "$r"
# Still cancelling on pull requests, which is the half that saves minutes for nothing lost.
grep -qE "^[[:space:]]*cancel-in-progress:[[:space:]]*\\$\\{\\{ github.ref != 'refs/heads/main' \\}\\}" "$REAL" \
  && check "#594 and still cancels a superseded run on a pull request branch" ok \
  || check "#594 and still cancels a superseded run on a pull request branch" "cancel-in-progress is no longer the main excluding expression"

# Turning cancel-in-progress off is NOT enough on its own. A concurrency group holds at most one
# running and one PENDING run, and a newer run queuing into the group cancels the pending one
# whatever cancel-in-progress says. So with one group per branch, three commits landing on main
# together still lost the middle verdict. On main the group must be one per commit.
group_per_commit_on_main(){ # group_per_commit_on_main <workflow>
  local g
  g="$(code_of "$1" | sed -n 's/^[[:space:]]*group:[[:space:]]*//p')"
  case "$g" in
    '') echo "no concurrency group, so nothing is ever cancelled" ;;
    *"github.ref == 'refs/heads/main' && github.sha"*) echo ok ;;
    *) echo "the group is '$g', which is shared by every commit on main, so a pending run there is cancelled by the next one queuing" ;;
  esac
}
printf 'concurrency:\n  group: tests-${{ github.ref }}\n  cancel-in-progress: false\n' > "$TMPROOT/shared-group.yml"
r="$(group_per_commit_on_main "$TMPROOT/shared-group.yml")"
[ "$r" != ok ] \
  && check "#594 a group shared by every commit on main is refused, even with cancelling off" ok \
  || check "#594 a group shared by every commit on main is refused, even with cancelling off" "it passed"
printf 'jobs:\n  suite:\n    runs-on: ubuntu-26.04\n' > "$TMPROOT/no-group.yml"
r="$(group_per_commit_on_main "$TMPROOT/no-group.yml")"
[ "$r" != ok ] \
  && check "#594 a workflow with no concurrency group at all is refused too" ok \
  || check "#594 a workflow with no concurrency group at all is refused too" "it passed"
# Strict about the real file: a deleted group would also stop pull requests cancelling a superseded
# run, which is the half of #594 that saves minutes, so it is refused rather than waved through.
r="$(group_per_commit_on_main "$REAL")"
[ "$r" = ok ] \
  && check "#594 on main each commit has its own group, so no pending run is displaced" ok \
  || check "#594 on main each commit has its own group, so no pending run is displaced" "$r"

# #4523 (L671): a superseded run is canceled only while nothing it does writes outside the run. What
# a run of this workflow writes is artifacts of its own and cache entries, which GitHub keeps only
# once a save completes and never overwrites, and the readers of both take a run only when it ended
# green; a run canceled part way leaves nothing anyone reads. Anything that writes elsewhere (a
# permission to write, a secret, a push, a write to GitHub's API) would be left half done by a
# cancel, so a workflow that cancels may hold none of them, and adding one means deciding again.
# Every workflow file is judged, since any of them may cancel. It reads the workflow file only: a
# script a step runs is judged by whoever reviews that script.
STATUS_STEP="Say on the head whether every suite part passed"
STATUS_POST='gh[[:space:]]+api[[:space:]]+-X[[:space:]]+POST[[:space:]]+"repos/\$REPO/statuses/\$SHA"'
ALARM_STEP="Say on main whether a cost trend alarm is red"
ALARM_POST='gh[[:space:]]+api[[:space:]]+-X[[:space:]]+POST[[:space:]]+"repos/\$REPO/statuses/\$MAIN_SHA"'
cancel_writes_nothing(){ # cancel_writes_nothing <workflow> -> ok, or what it could leave half done
  local code v out="" grants posts alarms
  code="$(code_of "$1")"
  v="$(sed -n 's/^[[:space:]]*cancel-in-progress:[[:space:]]*//p' <<< "$code")"
  case "$v" in ''|false) echo ok; return ;; esac
  grants="$(grep -cE '^[[:space:]]*statuses:[[:space:]]*write[[:space:]]*$' <<< "$code")"
  posts="$(grep -oE "$STATUS_POST" <<< "$code" | grep -c .)"
  alarms="$(grep -oE "$ALARM_POST" <<< "$code" | grep -c .)"
  if [ "$grants" -eq 1 ] && [ "$posts" -eq 1 ] && [ "$alarms" -le 1 ]; then
    code="$(sed -E "/^[[:space:]]*statuses:[[:space:]]*write[[:space:]]*\$/d; s|$STATUS_POST| |; s|$ALARM_POST| |" <<< "$code")"
  fi
  grep -qE '^[[:space:]]*(permissions:[[:space:]]*write-all|[a-z-]+:[[:space:]]*write)[[:space:]]*$|[{,][[:space:]]*[a-z-]+:[[:space:]]*write[[:space:]]*[,}]|permissions:[[:space:]]*write-all' <<< "$code" && out="$out a job may write through its token;"
  grep -qE 'secrets\.' <<< "$code" && out="$out it reads a secret, which can write somewhere else;"
  grep -qE 'git[[:space:]]+push' <<< "$code" && out="$out a step pushes;"
  grep -qE 'gh[[:space:]]+(pr|issue|release|run|workflow|secret|variable|label|repo|cache)[[:space:]]+(create|edit|close|comment|merge|delete|rerun|cancel|run|set|review|reopen|upload)' <<< "$code" && out="$out a step changes something through gh;"
  # gh api sends a POST whenever it is handed a field or a body, with no -X said.
  grep -qE '(-X|--method)[[:space:]]*(POST|PUT|PATCH|DELETE)|curl[^|]*(-d|--data)|gh[[:space:]]+api([[:space:]]|$).*[[:space:]](-f|-F|--field|--raw-field|--input)([[:space:]=]|$)' <<< "$code" && out="$out a step writes to an API;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
bad=""; seen=0
for wf in "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml; do
  [ -f "$wf" ] || continue
  seen=$((seen + 1))
  r="$(cancel_writes_nothing "$wf")"
  [ "$r" = ok ] || bad="$bad ${wf##*/}: $r"
done
[ "$seen" -ge 2 ] || bad="$bad only $seen workflow file(s) were found in $WORKFLOWS, so the sweep judged nearly nothing;"
[ -z "$bad" ] \
  && check "#4523 no workflow that cancels a superseded run writes anything outside the run a cancel could leave half done" ok \
  || check "#4523 no workflow that cancels a superseded run writes anything outside the run a cancel could leave half done" "${bad# }"
bad=""
sed 's/^\([[:space:]]*\)contents: read[[:space:]]*$/\1contents: write/' "$REAL" > "$TMPROOT/cancel-write.yml"
grep -q 'contents: write' "$TMPROOT/cancel-write.yml" || bad="$bad the control could not make a write permission;"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-write.yml")" != ok ] || bad="$bad a write permission passed;"
printf 'concurrency:\n  group: g\n  cancel-in-progress: true\njobs:\n  a:\n    steps:\n      - run: git push origin HEAD\n' > "$TMPROOT/cancel-push.yml"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-push.yml")" != ok ] || bad="$bad a push passed;"
printf 'concurrency:\n  group: g\n  cancel-in-progress: true\njobs:\n  a:\n    steps:\n      - run: echo "${{ secrets.TOKEN }}"\n' > "$TMPROOT/cancel-secret.yml"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-secret.yml")" != ok ] || bad="$bad a secret passed;"
printf 'concurrency:\n  group: g\n  cancel-in-progress: true\njobs:\n  a:\n    steps:\n      - run: gh api -X POST repos/o/r/issues\n' > "$TMPROOT/cancel-api.yml"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-api.yml")" != ok ] || bad="$bad a write to the API passed;"
printf 'concurrency:\n  group: g\n  cancel-in-progress: true\njobs:\n  a:\n    steps:\n      - run: gh pr comment 1 --body x\n' > "$TMPROOT/cancel-gh.yml"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-gh.yml")" != ok ] || bad="$bad a comment through gh passed;"
for how in '-f title=x' '-F n=1' '--field title=x' '--raw-field title=x' '--input body.json'; do
  printf 'concurrency:\n  group: g\n  cancel-in-progress: true\njobs:\n  a:\n    steps:\n      - run: gh api repos/o/r/issues %s\n' "$how" > "$TMPROOT/cancel-api-field.yml"
  [ "$(cancel_writes_nothing "$TMPROOT/cancel-api-field.yml")" != ok ] || bad="$bad gh api with $how and no -X passed;"
done
printf 'concurrency:\n  group: g\n  cancel-in-progress: true\njobs:\n  a:\n    steps:\n      - run: gh api "repos/o/r/actions/runs?per_page=100" --jq .total_count\n' > "$TMPROOT/cancel-api-read.yml"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-api-read.yml")" = ok ] || bad="$bad a read through gh api was refused;"
printf 'concurrency:\n  group: g\n  cancel-in-progress: true\npermissions: { contents: write }\n' > "$TMPROOT/cancel-flow.yml"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-flow.yml")" != ok ] || bad="$bad a write permission written on one line passed;"
printf 'concurrency:\n  group: g\n  cancel-in-progress: true\npermissions: { contents: read }\n' > "$TMPROOT/cancel-flow-read.yml"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-flow-read.yml")" = ok ] || bad="$bad a read permission written on one line was refused;"
sed 's/^\([[:space:]]*\)contents: read[[:space:]]*$/\1contents: write/' "$WORKFLOWS/account-limits-app.yml" > "$TMPROOT/cancel-app-write.yml"
grep -q 'contents: write' "$TMPROOT/cancel-app-write.yml" || bad="$bad the control could not make a write permission in account-limits-app.yml;"
[ "$(cancel_writes_nothing "$TMPROOT/cancel-app-write.yml")" != ok ] || bad="$bad account-limits-app.yml with a write permission passed;"
printf 'concurrency:\n  group: g\n  cancel-in-progress: false\npermissions:\n  contents: write\n' > "$TMPROOT/no-cancel-write.yml"
[ "$(cancel_writes_nothing "$TMPROOT/no-cancel-write.yml")" = ok ] || bad="$bad a workflow that never cancels was refused for writing;"
[ -z "$bad" ] \
  && check "#4523 a canceling workflow that may write through its token, a secret, a push or gh is refused, and one that never cancels is not" ok \
  || check "#4523 a canceling workflow that may write through its token, a secret, a push or gh is refused, and one that never cancels is not" "${bad# }"
status_fixture(){ # status_fixture <file> <permission lines of job a, | between them> <command of job a> [permission lines of job b]
  { printf 'concurrency:\n  group: g\n  cancel-in-progress: true\njobs:\n  a:\n'
    [ -z "$2" ] || { printf '    permissions:\n'; tr '|' '\n' <<< "$2" | sed 's/^/      /'; }
    printf '    steps:\n      - run: %s\n' "$3"
    [ -z "${4:-}" ] || { printf '  b:\n    permissions:\n'; tr '|' '\n' <<< "$4" | sed 's/^/      /'; printf '    steps:\n      - run: true\n'; }
  } > "$1"
}
SP='gh api -X POST "repos/$REPO/statuses/$SHA" -f state=success -f context=tested'
bad=""
status_fixture "$TMPROOT/status-pair.yml" 'contents: read|statuses: write' "$SP"
[ "$(cancel_writes_nothing "$TMPROOT/status-pair.yml")" = ok ] || bad="$bad the one grant with the one post to the head's statuses was refused: $(cancel_writes_nothing "$TMPROOT/status-pair.yml");"
status_fixture "$TMPROOT/status-grant-only.yml" 'statuses: write' 'true'
[ "$(cancel_writes_nothing "$TMPROOT/status-grant-only.yml")" != ok ] || bad="$bad a grant with no post passed;"
status_fixture "$TMPROOT/status-post-only.yml" 'contents: read' "$SP"
[ "$(cancel_writes_nothing "$TMPROOT/status-post-only.yml")" != ok ] || bad="$bad a post with no grant passed;"
status_fixture "$TMPROOT/status-two-grants.yml" 'statuses: write' "$SP" 'statuses: write'
[ "$(cancel_writes_nothing "$TMPROOT/status-two-grants.yml")" != ok ] || bad="$bad a second job granted the status write passed;"
status_fixture "$TMPROOT/status-other-grant.yml" 'statuses: write|contents: write' "$SP"
[ "$(cancel_writes_nothing "$TMPROOT/status-other-grant.yml")" != ok ] || bad="$bad another write permission beside the status one passed;"
status_fixture "$TMPROOT/status-two-posts.yml" 'statuses: write' "$SP && $SP"
[ "$(cancel_writes_nothing "$TMPROOT/status-two-posts.yml")" != ok ] || bad="$bad a second post passed;"
AP='gh api -X POST "repos/$REPO/statuses/$MAIN_SHA" -f state=failure -f context=trend'
status_fixture "$TMPROOT/status-and-alarm.yml" 'statuses: write' "$SP && $AP"
[ "$(cancel_writes_nothing "$TMPROOT/status-and-alarm.yml")" = ok ] || bad="$bad the one trend alarm post beside the head's status was refused: $(cancel_writes_nothing "$TMPROOT/status-and-alarm.yml");"
status_fixture "$TMPROOT/status-two-alarms.yml" 'statuses: write' "$SP && $AP && $AP"
[ "$(cancel_writes_nothing "$TMPROOT/status-two-alarms.yml")" != ok ] || bad="$bad a second trend alarm post passed;"
status_fixture "$TMPROOT/status-alarm-only.yml" 'statuses: write' "$AP"
[ "$(cancel_writes_nothing "$TMPROOT/status-alarm-only.yml")" != ok ] || bad="$bad a trend alarm post with no status on the head passed;"
status_fixture "$TMPROOT/status-and-issue.yml" 'statuses: write' "$SP && gh api -X POST repos/o/r/issues"
[ "$(cancel_writes_nothing "$TMPROOT/status-and-issue.yml")" != ok ] || bad="$bad another write on the status post's own line passed;"
status_fixture "$TMPROOT/status-and-comment.yml" 'statuses: write' "$SP && gh pr comment 1 --body x"
[ "$(cancel_writes_nothing "$TMPROOT/status-and-comment.yml")" != ok ] || bad="$bad a comment through gh beside the status post passed;"
status_fixture "$TMPROOT/status-elsewhere.yml" 'statuses: write' 'gh api -X POST "repos/$REPO/statuses/$OTHER" -f state=success'
[ "$(cancel_writes_nothing "$TMPROOT/status-elsewhere.yml")" != ok ] || bad="$bad a status posted on another commit than the head passed;"
sed -E "s|$STATUS_POST|gh api -X POST \"repos/\$REPO/issues\"|" "$REAL" > "$TMPROOT/status-real-issue.yml"
cmp -s "$TMPROOT/status-real-issue.yml" "$REAL" && bad="$bad the control could not point the real workflow's post somewhere else;"
[ "$(cancel_writes_nothing "$TMPROOT/status-real-issue.yml")" != ok ] || bad="$bad the real workflow posting to issues in place of the status passed;"
[ -z "$bad" ] \
  && check "#5018 the one write a canceling workflow may hold is one grant of statuses: write with one post to the head's statuses and at most one cost trend alarm post, and anything else beside or short of the pair is refused" ok \
  || check "#5018 the one write a canceling workflow may hold is one grant of statuses: write with one post to the head's statuses and at most one cost trend alarm post, and anything else beside or short of the pair is refused" "${bad# }"

# ---------------------------------------------------------------------------
# #597: every action is pinned to a commit, on a supported runtime.
# ---------------------------------------------------------------------------
# The oldest major of each action that runs on Node 24 rather than the deprecated Node 20, read off
# each action's action.yml (`runs.using`) on 2026-10-05. An action not listed here is refused rather
# than waved through, so adding one means checking its runtime and writing it down (L96).
min_major_for(){
  case "$1" in
    actions/checkout) echo 5 ;;
    actions/cache|actions/cache/restore|actions/cache/save) echo 5 ;;
    # The parts hand what they measured to the suite job as artifacts (#2463); both moved to Node 24
    # at these majors (upload v6, download v7), read from each pinned commit's action.yml.
    actions/upload-artifact) echo 6 ;;
    actions/download-artifact) echo 7 ;;
    *) echo "" ;;
  esac
}
actions_pinned(){ # actions_pinned <workflow> -> ok, or one line per offending step
  local out="" line ref action sha ver major min n=0
  while IFS= read -r line; do
    n=$((n + 1))
    ref="$(printf '%s\n' "$line" | sed -n 's/^[[:space:]-]*uses:[[:space:]]*\([^[:space:]]*\).*/\1/p')"
    action="${ref%@*}"; sha="${ref#*@}"
    ver="$(printf '%s\n' "$line" | sed -n 's/.*#[[:space:]]*\(v[0-9][0-9.]*\).*/\1/p')"
    if ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
      out="$out$action is referenced as '$sha', not a full commit hash
"
      continue
    fi
    if [ -z "$ver" ]; then
      out="$out$action is pinned with no version comment, so nobody can tell what it is
"
      continue
    fi
    major="${ver#v}"; major="${major%%.*}"
    min="$(min_major_for "$action")"
    if [ -z "$min" ]; then
      out="$out$action has no recorded runtime here, so whether it runs on a supported Node is unknown
"
    elif [ "$major" -lt "$min" ]; then
      out="$out$action $ver runs on the deprecated Node 20; v$min or later is needed
"
    fi
  done <<EOF
$(grep -E '^[[:space:]-]*uses:' "$1")
EOF
  if [ "$n" -eq 0 ] || [ -z "$(grep -E '^[[:space:]-]*uses:' "$1")" ]; then
    echo "no uses: line was found, so nothing was checked"
  elif [ -z "$out" ]; then
    echo ok
  else
    printf '%s' "$out"
  fi
}
printf 'steps:\n  - uses: actions/checkout@v4\n' > "$TMPROOT/tag.yml"
r="$(actions_pinned "$TMPROOT/tag.yml")"
grep -q 'not a full commit hash' <<< "$r" \
  && check "#597 an action referenced by tag is refused" ok \
  || check "#597 an action referenced by tag is refused" "got: $r"
printf 'steps:\n  - uses: actions/checkout@11bd71901bbe5b1630ceea73d27597364c9af683 # v4.2.2\n' > "$TMPROOT/node20.yml"
r="$(actions_pinned "$TMPROOT/node20.yml")"
grep -q 'deprecated Node 20' <<< "$r" \
  && check "#597 a pinned action still on Node 20 is refused" ok \
  || check "#597 a pinned action still on Node 20 is refused" "got: $r"
printf 'steps:\n  - uses: someone/else@3d3c42e5aac5ba805825da76410c181273ba90b1 # v9.0.0\n' > "$TMPROOT/unknown.yml"
r="$(actions_pinned "$TMPROOT/unknown.yml")"
grep -q 'no recorded runtime' <<< "$r" \
  && check "#597 an action whose runtime nobody recorded is refused" ok \
  || check "#597 an action whose runtime nobody recorded is refused" "got: $r"
printf 'steps:\n  - run: true\n' > "$TMPROOT/none.yml"
r="$(actions_pinned "$TMPROOT/none.yml")"
[ "$r" != ok ] \
  && check "#597 a file with no action in it reports that nothing was checked" ok \
  || check "#597 a file with no action in it reports that nothing was checked" "it passed"
r="$(actions_pinned "$REAL")"
[ "$r" = ok ] \
  && check "#597 every action in the real workflow is pinned to a commit on a supported runtime" ok \
  || check "#597 every action in the real workflow is pinned to a commit on a supported runtime" "$r"

# ---------------------------------------------------------------------------
# #597: the runner image is named.
# ---------------------------------------------------------------------------
image_named(){ # image_named <workflow>
  local r
  # Every job's line, and one image across them (#2463): the jobs that run the suites are several
  # now, and run-on-linux.sh reproduces CI in ONE container, so two images would leave one unchecked.
  r="$(code_of "$1" | sed -n 's/^[[:space:]]*runs-on:[[:space:]]*//p' | sort -u)"
  if [ -z "$r" ]; then echo "no runs-on line was found"; return; fi
  if [ "$(printf '%s\n' "$r" | grep -c .)" -gt 1 ]; then echo "its jobs run on different images ($(printf '%s' "$r" | tr '\n' ' ')), and run-on-linux.sh reproduces one"; return; fi
  case "$r" in
    *-latest*) echo "runs on '$r', which GitHub moves to a new image on a date of its choosing" ;;
    ubuntu-[0-9][0-9].[0-9][0-9]) echo ok ;;
    *) echo "runs on '$r', which is not a named Ubuntu image" ;;
  esac
}
printf 'jobs:\n  suite:\n    runs-on: ubuntu-latest\n' > "$TMPROOT/latest.yml"
r="$(image_named "$TMPROOT/latest.yml")"
[ "$r" != ok ] \
  && check "#597 a job on ubuntu-latest is refused" ok \
  || check "#597 a job on ubuntu-latest is refused" "it passed"
printf 'jobs:\n  a:\n    runs-on: ubuntu-26.04\n  b:\n    runs-on: ubuntu-24.04\n' > "$TMPROOT/two-images.yml"
r="$(image_named "$TMPROOT/two-images.yml")"
[ "$r" != ok ] \
  && check "#2463 jobs on two different images are refused" ok \
  || check "#2463 jobs on two different images are refused" "it passed"
r="$(image_named "$REAL")"
[ "$r" = ok ] \
  && check "#597 the real workflow names its runner image" ok \
  || check "#597 the real workflow names its runner image" "$r"
# The container that reproduces CI on a Mac derives its image from this same line and refuses one it
# has no mapping for. Asked directly, so a move to a new image cannot leave it refusing unnoticed.
runner="$(code_of "$REAL" | sed -n 's/^[[:space:]]*runs-on:[[:space:]]*//p' | sort -u | awk 'NR == 1')"
grep -qE "^[[:space:]]*(.*\\|)?$runner(\\|.*)?\\)[[:space:]]+IMAGE=" "$DIR/run-on-linux.sh" \
  && check "#597 run-on-linux.sh has an image for '$runner'" ok \
  || check "#597 run-on-linux.sh has an image for '$runner'" "no case arm names it"

# Every other workflow too (#3297 added the daily mods-on-newest-claude-code.yml): the reasons above
# hold for any file GitHub runs, and a second workflow is where an unpinned tag would go unread. Its
# image is the one tests.yml runs on, which the container above reproduces, or a numbered macOS image:
# Xcode runs only on macOS, so a workflow that needs it has no Linux image to run on, and its
# failures are reproduced on a Mac, never in the container. A macOS image carries its number for the
# reason the Ubuntu one does, and only the plain macos-NN label is taken, so a larger or an Intel
# runner never arrives under it.
image_beside_tests(){ # image_beside_tests <workflow> <the image tests.yml names> -> ok, or why not
  local r why
  r="$(code_of "$1" | sed -n 's/^[[:space:]]*runs-on:[[:space:]]*//p' | sort -u)"
  case "$r" in
    macos-[0-9][0-9]) echo ok ;;
    "$2") image_named "$1" ;;
    *)
      # Two images, a -latest one and no image at all are refused in image_named's own words.
      why="$(image_named "$1")"
      [ "$why" = ok ] && why="runs on '$r', a named Ubuntu image but not the one tests.yml names"
      echo "$why; a workflow beside tests.yml runs on '$2', as tests.yml does, or on a numbered macOS image (macos-NN)" ;;
  esac
}
# A hung job with no timeout-minutes holds its runner for GitHub's default of six hours. Read through
# the reader test-claude-sync.sh holds every job's minutes with (#210), which also holds each above
# its suite's own deadline; this asks only that there is one, in the file where the other rules are.
. "$DIR/../payload/hooks/lib/workflow-job-timeout.sh"
jobs_bounded(){ # jobs_bounded <workflow> -> ok, or each job with no timeout
  local out="" n=0 _file job limit
  while IFS="$(printf '\t')" read -r _file job limit; do
    [ -n "$job" ] || continue
    n=$((n + 1))
    [ "$limit" != NONE ] || out="$out job $job has no timeout-minutes;"
  done <<JOBS
$(workflow_job_timeouts "$1")
JOBS
  if [ "$n" -eq 0 ]; then echo "no job was found, so nothing was checked"; return; fi
  [ -z "$out" ] && echo ok || echo "${out# }"
}
# With no concurrency group nothing is canceled or made to wait, so every push to a pull request
# leaves the run before it holding a runner to its end.
has_group(){ # has_group <workflow> -> ok, or why not
  local g
  g="$(code_of "$1" | awk '/^concurrency:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s' | sed -n 's/^[[:space:]]*group:[[:space:]]*//p')"
  [ -n "$g" ] && echo ok || echo "no concurrency group, so a superseded run is never canceled or made to wait"
}
RULE_ACTIONS="#597 every action in it is pinned to a commit on a supported runtime"
RULE_IMAGE="#597 its image is the one tests.yml names, or a numbered macOS image"
RULE_TIMEOUT="#210 every job in it carries a timeout"
RULE_GROUP="#594 it has a concurrency group"
RULE_MAIN="#594 it never cancels a run on main"
# One line per rule, "<rule>\t<ok, or why not>", so the real files and the fixtures below are judged
# by the same rules and a fixture can be shown to break exactly one of them.
beside_tests_rules(){ # beside_tests_rules <workflow> <the image tests.yml names>
  local r
  r="$(actions_pinned "$1")"; printf '%s\t%s\n' "$RULE_ACTIONS" "${r//$'\n'/ }"
  r="$(image_beside_tests "$1" "$2")"; printf '%s\t%s\n' "$RULE_IMAGE" "${r//$'\n'/ }"
  r="$(jobs_bounded "$1")"; printf '%s\t%s\n' "$RULE_TIMEOUT" "$r"
  r="$(has_group "$1")"; printf '%s\t%s\n' "$RULE_GROUP" "$r"
  r="$(main_not_cancelled "$1")"; printf '%s\t%s\n' "$RULE_MAIN" "$r"
}

# A macOS workflow right in every way, then the same file with one thing wrong at a time. Each must
# be refused by the one rule it breaks and by no other, so accepting a macOS image is seen to change
# the image rule alone.
cat > "$TMPROOT/mac-ok.yml" <<'YML'
name: fixture
on:
  pull_request:
concurrency:
  group: fixture-${{ github.ref }}
  cancel-in-progress: ${{ github.ref != 'refs/heads/main' }}
jobs:
  app:
    runs-on: macos-26
    timeout-minutes: 30
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - run: true
YML
only_refusal(){ # only_refusal <workflow> -> "<rule>\t<why>" when exactly one rule refuses it, else how many did
  local bad n
  bad="$(beside_tests_rules "$1" "$runner" 2>&1 | awk -F'\t' '$2 != "ok"')"
  n="$(printf '%s\n' "$bad" | grep -c .)"
  if [ "$n" -eq 1 ]; then printf '%s\n' "$bad"; else printf '%s rules refused it: %s\n' "$n" "$(printf '%s' "$bad" | tr '\n\t' ';:')"; fi
}
expect_refusal(){ # expect_refusal <check name> <workflow> <rule> <words its reason must hold>
  local got; got="$(only_refusal "$2")"
  case "$got" in
    "$3$(printf '\t')"*"$4"*) check "$1" ok ;;
    *) check "$1" "got: $got" ;;
  esac
}
r="$(beside_tests_rules "$TMPROOT/mac-ok.yml" "$runner" 2>&1)"
[ "$(grep -c "$(printf '\t')ok\$" <<< "$r")" -eq 5 ] && [ "$(grep -c . <<< "$r")" -eq 5 ] \
  && check "#3981 a workflow on a numbered macOS image that keeps every other rule is accepted, by all five rules" ok \
  || check "#3981 a workflow on a numbered macOS image that keeps every other rule is accepted, by all five rules" "got: $(tr '\n\t' ';:' <<< "$r")"
sed 's/runs-on: macos-26/runs-on: macos-latest/' "$TMPROOT/mac-ok.yml" > "$TMPROOT/mac-latest.yml"
expect_refusal "#3981 a job on macos-latest is still refused, as ubuntu-latest is" "$TMPROOT/mac-latest.yml" "$RULE_IMAGE" "GitHub moves to a new image"
for img in macos macos-26-xlarge macos-26-intel mac-os-26; do
  sed "s/runs-on: macos-26/runs-on: $img/" "$TMPROOT/mac-ok.yml" > "$TMPROOT/mac-named-$img.yml"
  expect_refusal "#3981 a job on '$img', which is not a plain numbered macOS image, is refused" "$TMPROOT/mac-named-$img.yml" "$RULE_IMAGE" "numbered macOS image (macos-NN)"
done
{ cat "$TMPROOT/mac-ok.yml"; printf '  other:\n    runs-on: macos-15\n    timeout-minutes: 30\n    steps:\n      - run: true\n'; } > "$TMPROOT/mac-two.yml"
expect_refusal "#3981 jobs on two macOS images are refused" "$TMPROOT/mac-two.yml" "$RULE_IMAGE" "different images"
{ cat "$TMPROOT/mac-ok.yml"; printf '  other:\n    runs-on: %s\n    timeout-minutes: 30\n    steps:\n      - run: true\n' "$runner"; } > "$TMPROOT/mac-and-linux.yml"
expect_refusal "#3981 a workflow with one job on macOS and one on Linux is refused" "$TMPROOT/mac-and-linux.yml" "$RULE_IMAGE" "different images"
sed 's/runs-on: macos-26/runs-on: ubuntu-22.04/' "$TMPROOT/mac-ok.yml" > "$TMPROOT/other-ubuntu.yml"
expect_refusal "#3981 a named Ubuntu image other than the one tests.yml names is still refused" "$TMPROOT/other-ubuntu.yml" "$RULE_IMAGE" "tests.yml"
sed 's/checkout@[0-9a-f]* # v7.0.1/checkout@v7/' "$TMPROOT/mac-ok.yml" > "$TMPROOT/mac-tag.yml"
expect_refusal "#3981 an action referenced by tag is still refused on a macOS workflow" "$TMPROOT/mac-tag.yml" "$RULE_ACTIONS" "not a full commit hash"
sed '/timeout-minutes:/d' "$TMPROOT/mac-ok.yml" > "$TMPROOT/mac-no-timeout.yml"
expect_refusal "#3981 a job with no timeout is still refused on a macOS workflow" "$TMPROOT/mac-no-timeout.yml" "$RULE_TIMEOUT" "job app has no timeout-minutes"
sed '/^concurrency:/d; /^  group:/d; /^  cancel-in-progress:/d' "$TMPROOT/mac-ok.yml" > "$TMPROOT/mac-no-group.yml"
expect_refusal "#3981 a workflow with no concurrency group is still refused on macOS" "$TMPROOT/mac-no-group.yml" "$RULE_GROUP" "no concurrency group"
sed 's/cancel-in-progress: .*/cancel-in-progress: true/' "$TMPROOT/mac-ok.yml" > "$TMPROOT/mac-cancels.yml"
expect_refusal "#3981 a macOS workflow that would cancel a run on main is refused" "$TMPROOT/mac-cancels.yml" "$RULE_MAIN" "plain true"

others=0
for wf in "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml; do
  [ -f "$wf" ] && [ "$wf" != "$REAL" ] || continue
  others=$((others + 1))
  while IFS="$(printf '\t')" read -r rule verdict; do
    [ -n "$rule" ] || continue
    check "$rule (${wf##*/})" "$verdict"
  done <<RULES
$(beside_tests_rules "$wf" "$runner")
RULES
done
[ "$others" -ge 1 ] && check "#3297 the workflows beside tests.yml were found and read" ok \
  || check "#3297 the workflows beside tests.yml were found and read" "none found in $WORKFLOWS"

# ---------------------------------------------------------------------------
# #1901: the job's start is recorded first, and its limit is one the runner can read.
# ---------------------------------------------------------------------------
# run-all-tests.sh holds every flake recheck to end before the job is cancelled, reading the job's
# timeout-minutes through lib/workflow-job-timeout.sh and counting it from HOOK_TESTS_JOB_STARTED.
# Counted from the runner's own start instead, the minutes the steps before it took would be
# missing, which is the direction that lets the job be cancelled first. So the very first step
# records the start, before checkout or anything else that takes time.
#
# EVERY JOB THAT RUNS THE RUNNER is held to both, since #2463 split the suites across jobs: the
# runner reads the limit of whichever job it is in (GITHUB_JOB), so a check on one named job would
# go on passing while the job actually running the suites went unchecked (L220).
# shellcheck source=../payload/hooks/lib/whole-number.sh
. "$DIR/../payload/hooks/lib/whole-number.sh"
wf_job_block(){ # wf_job_block <workflow> <job> -> that job's lines, comments stripped
  code_of "$1" | awk -v j="$2" '$0 ~ "^  "j":[[:space:]]*$" { s = 1; next } s && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { s = 0 } s { print }'
}
start_recorded_first(){ # start_recorded_first <workflow> -> ok, or what is wrong with each runner job
  local job block first out="" n=0 _file _limit _m
  while IFS="$(printf '\t')" read -r _file job _limit; do
    [ -n "$job" ] || continue
    block="$(wf_job_block "$1" "$job")"
    case "$block" in *run-all-tests.sh*) ;; *) continue ;; esac
    n=$((n + 1))
    first="$(printf '%s\n' "$block" | awk '/^[[:space:]]*steps:[[:space:]]*$/ && !s { s = 1; next } s && /^[[:space:]]*- / { k++ } s && k == 1 { print }')"
    if ! [[ "$first" =~ HOOK_TESTS_JOB_STARTED=\$\(date\ \+%s\).*GITHUB_ENV ]]; then
      out="$out job $job: its first step does not write HOOK_TESTS_JOB_STARTED=\$(date +%s) to GITHUB_ENV;"
    fi
    _m="$(whole_above_zero "$(workflow_job_timeout_minutes "$1" "$job")")" \
      || out="$out job $job: no timeout-minutes the runner can read;"
  done <<JOBS
$(workflow_job_timeouts "$1")
JOBS
  if [ "$n" -eq 0 ]; then echo "no job runs run-all-tests.sh, so nothing was checked"; return; fi
  [ -z "$out" ] && echo ok || echo "${out# }"
}
# The second job is the one that runs the suites, so a check reading only the first is caught.
printf 'jobs:\n  deal:\n    runs-on: ubuntu-26.04\n    timeout-minutes: 5\n    steps:\n      - run: echo "HOOK_TESTS_JOB_STARTED=$(date +%%s)" >> "$GITHUB_ENV"\n  parts:\n    runs-on: ubuntu-26.04\n    timeout-minutes: 40\n    steps:\n      - uses: actions/checkout@abc\n      - run: echo "HOOK_TESTS_JOB_STARTED=$(date +%%s)" >> "$GITHUB_ENV"\n      - run: bash payload/hooks/run-all-tests.sh\n' > "$TMPROOT/start-late.yml"
r="$(start_recorded_first "$TMPROOT/start-late.yml")"
[ "$r" != ok ] \
  && check "#1901 a job running the suites that records its start after another step is refused, even when an earlier job is fine" ok \
  || check "#1901 a job running the suites that records its start after another step is refused, even when an earlier job is fine" "it passed"
printf 'jobs:\n  parts:\n    runs-on: ubuntu-26.04\n    timeout-minutes: ${{ inputs.m }}\n    steps:\n      - run: echo "HOOK_TESTS_JOB_STARTED=$(date +%%s)" >> "$GITHUB_ENV"\n      - run: bash payload/hooks/run-all-tests.sh\n' > "$TMPROOT/no-limit.yml"
r="$(start_recorded_first "$TMPROOT/no-limit.yml")"
[ "$r" != ok ] \
  && check "#1901 a job running the suites with no limit the runner can read is refused" ok \
  || check "#1901 a job running the suites with no limit the runner can read is refused" "it passed"
r="$(start_recorded_first "$REAL")"
[ "$r" = ok ] \
  && check "#1901 every job of the real workflow that runs the suites records its start first and has a readable limit" ok \
  || check "#1901 every job of the real workflow that runs the suites records its start first and has a readable limit" "$r"

# ---------------------------------------------------------------------------
# #2403: the environment step names the processor, not only how many cores there are.
# ---------------------------------------------------------------------------
# CI's runners come in two speeds, the slower about 27% slower on every suite (#1494, #2369), and
# the core count and image the step prints do not differ between the two (read from main's logs on
# 2026-11-07 for #2369), so the cores line cannot say which machine a run had. The processor model can, so the step prints it from /proc/cpuinfo (lscpu reads the same), and
# a run's log then names the hardware behind each group. Read from the step's code with comments
# stripped, so a comment naming the processor cannot satisfy it (L135).
env_step_code(){ # env_step_code <workflow>
  # Reads to the end rather than leaving at the next step, so the pipeline never ends early.
  code_of "$1" | awk '/name:[[:space:]]*Record the environment the suite is judged in/ && !done { s = 1; next } s && /^[[:space:]]*- (name|uses|run):/ { s = 0; done = 1 } s { print }'
}
processor_printed(){ # processor_printed <workflow>
  local step re='echo "processor: \$\(.*(/proc/cpuinfo|lscpu)'
  step="$(env_step_code "$1")"
  if [ -z "$step" ]; then echo "no environment step was found"; return; fi
  if [[ "$step" =~ $re ]]; then
    echo ok
  else
    echo "the environment step does not echo \"processor: \$(...)\" read from /proc/cpuinfo or lscpu"
  fi
}
printf 'jobs:\n  suite:\n    steps:\n      - name: Record the environment the suite is judged in\n        run: |\n          echo "cores: $(nproc)"\n          # echo "processor: $(lscpu)"\n      - name: Next\n        run: echo "processor: $(lscpu)"\n' > "$TMPROOT/no-processor.yml"
r="$(processor_printed "$TMPROOT/no-processor.yml")"
[ "$r" != ok ] \
  && check "#2403 an environment step printing cores but no processor is refused, whatever its comments or the next step say" ok \
  || check "#2403 an environment step printing cores but no processor is refused, whatever its comments or the next step say" "it passed"
r="$(processor_printed "$REAL")"
[ "$r" = ok ] \
  && check "#2403 the real environment step prints the processor model" ok \
  || check "#2403 the real environment step prints the processor model" "$r"

# ---------------------------------------------------------------------------
# #2463: the suites are dealt into parallel jobs by measured cost, and no suite is left out.
# ---------------------------------------------------------------------------
# One job ran every suite and took 30 to 40 minutes on main on 2026-11-09. The workflow now deals
# the suites into parts, one job per part, from what each suite last measured (L315), and the job
# named `suite` waits for all of them and holds the one verdict. Dealt from a list of suites, a
# suite left out of every part would run nowhere and read as a pass (L96, L98), so the runner both
# deals and refuses a deal that does not cover what it discovers, and both are driven here. The
# real tree's deal is held in tests/test-ci-parts-real-tree.sh, a suite of its own because reading
# what the repository tracks makes a suite one the push gate runs, and this one starts the runner on
# a fixture, which is a minute on a busy Mac (as #1997 did for the runner's own suite).
RUNNER="$DIR/../payload/hooks/run-all-tests.sh"

# A throwaway tree, so a deal and a part run can be driven to refuse without the real suites.
FX="$TMPROOT/deal-tree"
mkdir -p "$FX/t" "$FX/store"
# Each fails when it can see the part it was run in: those settings are the runner's alone, and a
# suite inheriting them would hand them to every runner it starts on a fixture of its own, which
# then refuses (the first CI run of the parts, test-fixture-runner-home.sh, 2026-11-09).
for s in a b c d; do
  printf '#!/usr/bin/env bash\nif [ -n "${HOOK_TESTS_PART:-}${HOOK_TESTS_PARTS:-}${HOOK_TESTS_DEALT:-}" ]; then echo "SUITE-RESULT passed=0 failed=1"; else echo "SUITE-RESULT passed=1 failed=0"; fi\n' > "$FX/t/test-$s.sh"
done
git -C "$FX" init -q && git -C "$FX" add t
# Measured cost, not count: a=100 b=60 c=50 d=10 into two parts puts a with d (110) and b with c
# (110). Dealt round robin in name order, as a count based split would, a goes with c and b with d.
printf '100\n' > "$FX/store/t%2Ftest-a.sh"; printf '60\n' > "$FX/store/t%2Ftest-b.sh"
printf '50\n' > "$FX/store/t%2Ftest-c.sh"; printf '10\n' > "$FX/store/t%2Ftest-d.sh"
deal2="$(HOOK_TESTS_ROOT="$FX" HOOK_TESTS_TIMINGS="$FX/store" HOOK_TESTS_DEAL=2 bash "$RUNNER" 2>/dev/null)"
p1="$(printf '%s\n' "$deal2" | awk -F'\t' '$1 == 1 { print $2 }' | sort | tr '\n' ' ')"
p2="$(printf '%s\n' "$deal2" | awk -F'\t' '$1 == 2 { print $2 }' | sort | tr '\n' ' ')"
[ "$p1" = "t/test-a.sh t/test-d.sh " ] && [ "$p2" = "t/test-b.sh t/test-c.sh " ] \
  && check "#2463 suites are dealt by their measured seconds, the longest first into the lightest part" ok \
  || check "#2463 suites are dealt by their measured seconds, the longest first into the lightest part" "part 1 '$p1', part 2 '$p2'"

part_run(){ # part_run <deal file> <part> <parts> -> the runner's output; its exit code in part_rc
  part_out="$(HOOK_TESTS_ROOT="$FX" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 \
    HOOK_TESTS_DEALT="$1" HOOK_TESTS_PART="$2" HOOK_TESTS_PARTS="$3" bash "$RUNNER" 2>&1)"; part_rc=$?
}
printf '%s\n' "$deal2" > "$FX/deal.tsv"
part_run "$FX/deal.tsv" 2 2
{ [ "$part_rc" -eq 0 ] && grep -q 'test-b.sh' <<< "$part_out" && grep -q 'test-c.sh' <<< "$part_out" \
    && ! grep -qE 'ok +test-(a|d)\.sh' <<< "$part_out"; } \
  && check "#2463 a part runs exactly the suites dealt to it, and none of them sees which part it is in" ok \
  || check "#2463 a part runs exactly the suites dealt to it, and none of them sees which part it is in" "rc=$part_rc: $(tail -3 <<< "$part_out" | tr '\n' ' ')"

# The tree a run is named (HOOK_TESTS_ROOT) and its slot choice (HOOK_TESTS_SLOT) are the run's own
# too (claude-config#5509): a suite inheriting them hands them to every runner it starts on a
# fixture, which then judges the fixture as if it sat in the outer run's checkout.
RTX="$TMPROOT/named-tree"
mkdir -p "$RTX/t"
printf '#!/usr/bin/env bash\nprintf "saw [%%s]\\n" "${HOOK_TESTS_ROOT:-}" > "%s"\nprintf "saw [%%s]\\n" "${HOOK_TESTS_SLOT:-}" > "%s"\necho "SUITE-RESULT passed=1 failed=0"\n' "$RTX/saw.txt" "$RTX/saw-slot.txt" > "$RTX/t/test-root.sh"
git -C "$RTX" init -q && git -C "$RTX" add t
rtx_out="$(HOOK_TESTS_ROOT="$RTX" HOOK_TESTS_TIMINGS= HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 bash "$RUNNER" 2>&1)"; rtx_rc=$?
{ [ "$rtx_rc" -eq 0 ] && grep -qE 'ok +test-root\.sh' <<< "$rtx_out" && [ -f "$RTX/saw.txt" ]; } \
  && check "#5509 (control) a run named a tree in HOOK_TESTS_ROOT runs that tree's suites" ok \
  || check "#5509 (control) a run named a tree in HOOK_TESTS_ROOT runs that tree's suites" "rc=$rtx_rc: $(tail -3 <<< "$rtx_out" | tr '\n' ' ')"
[ "$(cat "$RTX/saw.txt" 2>/dev/null)" = "saw []" ] \
  && check "#5509 and no suite it runs is handed that tree" ok \
  || check "#5509 and no suite it runs is handed that tree" "the suite saw: $(cat "$RTX/saw.txt" 2>&1)"
[ "$(cat "$RTX/saw-slot.txt" 2>/dev/null)" = "saw []" ] \
  && check "#5509 and no suite it runs is handed the run's slot choice (HOOK_TESTS_SLOT)" ok \
  || check "#5509 and no suite it runs is handed the run's slot choice (HOOK_TESTS_SLOT)" "the suite saw: $(cat "$RTX/saw-slot.txt" 2>&1)"

# THE GUARD THAT MATTERS MOST: a suite in no part. Added to the tree after the deal was made, it
# is in no line of it, and every part refuses rather than running without it.
printf '#!/usr/bin/env bash\necho "SUITE-RESULT passed=1 failed=0"\n' > "$FX/t/test-e.sh"
git -C "$FX" add t/test-e.sh
part_run "$FX/deal.tsv" 1 2
{ [ "$part_rc" -ne 0 ] && grep -q 'test-e.sh' <<< "$part_out" && ! grep -qE 'ok +test-a\.sh' <<< "$part_out"; } \
  && check "#2463 a suite dealt to no part makes every part refuse, naming it, and run nothing" ok \
  || check "#2463 a suite dealt to no part makes every part refuse, naming it, and run nothing" "rc=$part_rc: $(tail -2 <<< "$part_out" | tr '\n' ' ')"
git -C "$FX" rm -q --cached t/test-e.sh && rm -f "$FX/t/test-e.sh"

# A deal naming a suite the tree does not hold is from another commit, so it is refused too.
{ cat "$FX/deal.tsv"; printf '1\tt/test-gone.sh\t5\tmeasured\n'; } > "$FX/stale.tsv"
part_run "$FX/stale.tsv" 1 2
{ [ "$part_rc" -ne 0 ] && grep -q 'test-gone.sh' <<< "$part_out"; } \
  && check "#2463 a deal naming a suite the tree lacks is refused" ok \
  || check "#2463 a deal naming a suite the tree lacks is refused" "rc=$part_rc"
# A suite dealt to a part no job runs is as lost as one dealt to none.
awk -F'\t' -v OFS='\t' '$1 == 2 { $1 = 3 } { print }' "$FX/deal.tsv" > "$FX/high.tsv"
part_run "$FX/high.tsv" 1 2
{ [ "$part_rc" -ne 0 ] && grep -q 'part 3' <<< "$part_out"; } \
  && check "#2463 a deal into a part beyond the jobs that run is refused" ok \
  || check "#2463 a deal into a part beyond the jobs that run is refused" "rc=$part_rc: $(tail -2 <<< "$part_out" | tr '\n' ' ')"
# A part number that is not a whole number is refused, and the refusal names what it was given.
part_run "$FX/deal.tsv" 1x 2
{ [ "$part_rc" -ne 0 ] && grep -q "got part '1x' of '2'" <<< "$part_out"; } \
  && check "#2463 a part number that is not a whole number is refused, naming it" ok \
  || check "#2463 a part number that is not a whole number is refused, naming it" "rc=$part_rc: $(tail -2 <<< "$part_out" | tr '\n' ' ')"
part_run "$FX/absent.tsv" 1 2
[ "$part_rc" -ne 0 ] \
  && check "#2463 a deal file that is not there is refused" ok \
  || check "#2463 a deal file that is not there is refused" "it ran"
# A suite dealt to TWO parts would run twice, and its second run could pass where its first failed,
# so the count executed would exceed the count expected (L288). The duplicate goes into the other
# part, so a check reading only one part's lines could not see it.
{ cat "$FX/deal.tsv"; awk -F'\t' -v OFS='\t' '$1 == 1 { $1 = 2; print; exit }' "$FX/deal.tsv"; } > "$FX/twice.tsv"
dup="$(awk -F'\t' '$1 == 1 { print $2; exit }' "$FX/deal.tsv")"
part_run "$FX/twice.tsv" 2 2
{ [ -n "$dup" ] && [ "$part_rc" -ne 0 ] && grep -qF "$dup is dealt twice" <<< "$part_out" && ! grep -qE 'ok +test-[a-d]\.sh' <<< "$part_out"; } \
  && check "#2463 a suite dealt to two parts makes the part refuse, naming it, and run nothing" ok \
  || check "#2463 a suite dealt to two parts makes the part refuse, naming it, and run nothing" "rc=$part_rc, dup '$dup': $(tail -2 <<< "$part_out" | tr '\n' ' ')"

# ---------------------------------------------------------------------------
# #4355: the number of parts is worked out on each run from what the suites measured.
# ---------------------------------------------------------------------------
# A fixed number of parts lets each part grow with the suites (L315), so HOOK_TESTS_DEAL=auto deals
# into as many parts as keep each under a target of measured seconds (HOOK_TESTS_DEAL_PART_SECONDS),
# never more than a cap (HOOK_TESTS_DEAL_MAX_PARTS). The line it prints says every part is within
# the target, or names each limit that held: a suite that alone takes longer than the target, which
# no number of parts can bring under it, and the cap.
auto_deal(){ # auto_deal <store> <target> <cap> [tree] -> the deal in auto_out, what it said in auto_said, exit in auto_rc
  auto_out="$(HOOK_TESTS_ROOT="${4:-$FX}" HOOK_TESTS_TIMINGS="$1" HOOK_TESTS_DEAL=auto HOOK_TESTS_DEAL_PART_SECONDS="$2" \
    HOOK_TESTS_DEAL_MAX_PARTS="$3" bash "$RUNNER" 2> "$TMPROOT/auto.said")"; auto_rc=$?
  auto_said="$(cat "$TMPROOT/auto.said")"
}
# The parts used, the largest part's measured seconds, and how many lines and distinct suites, from
# the deal itself, so no figure here is taken from the line the runner prints about it.
auto_shape(){ # auto_shape -> "parts=<1 2 ..> max=<s> lines=<n> suites=<n>"
  printf '%s\n' "$auto_out" | awk -F'\t' 'NF >= 4 { load[$1] += $3; lines++; if (!($2 in s)) { s[$2] = 1; u++ } }
    END { m = 0; p = ""; for (i = 1; i in load; i++) { p = p (p == "" ? "" : " ") i; if (load[i] > m) m = load[i] }
      for (k in load) n++; if (n != i - 1) p = p " and parts out of order"
      printf "parts=%s max=%d lines=%d suites=%d", p, m, lines, u }'
}
# The fixture's costs, set above and not measured: a=100 b=60 c=50 d=10, 220 in all. Under a target
# of 120 two parts carry 110 each.
auto_deal "$FX/store" 120 8
[ "$auto_rc" -eq 0 ] && [ "$(auto_shape)" = "parts=1 2 max=110 lines=4 suites=4" ] && grep -q 'within the 120s target' <<< "$auto_said" \
  && check "#4355 the parts are as many as keep each within the target of measured seconds, and every suite is in one" ok \
  || check "#4355 the parts are as many as keep each within the target of measured seconds, and every suite is in one" "rc=$auto_rc, $(auto_shape): $auto_said"
# Four suites of 6 under a target of 9: the total says three parts, which deal 12, 6, 6, so the deal
# takes a fourth rather than hand one part more than the target.
mkdir -p "$FX/even"
for s in a b c d; do printf '6\n' > "$FX/even/t%2Ftest-$s.sh"; done
auto_deal "$FX/even" 9 8
[ "$auto_rc" -eq 0 ] && [ "$(auto_shape)" = "parts=1 2 3 4 max=6 lines=4 suites=4" ] \
  && check "#4355 a deal whose largest part is over the target takes one more part, until none is" ok \
  || check "#4355 a deal whose largest part is over the target takes one more part, until none is" "rc=$auto_rc, $(auto_shape): $auto_said"
# Under 70 the total asks for four parts, the cap allows two: two parts of 110, and the line says so.
auto_deal "$FX/store" 70 2
[ "$auto_rc" -eq 0 ] && [ "$(auto_shape)" = "parts=1 2 max=110 lines=4 suites=4" ] && grep -q 'AT THE CAP of 2 parts' <<< "$auto_said" \
  && check "#4355 a deal never uses more parts than the cap, and says when the cap held it over the target" ok \
  || check "#4355 a deal never uses more parts than the cap, and says when the cap held it over the target" "rc=$auto_rc, $(auto_shape): $auto_said"
# Under 70 with room for eight: a's 100, set in the fixture, is a part of its own, and over the target however
# many parts there are, so the deal stops at four and names it as the floor.
auto_deal "$FX/store" 70 8
[ "$auto_rc" -eq 0 ] && [ "$(auto_shape)" = "parts=1 2 3 4 max=100 lines=4 suites=4" ] && grep -q 't/test-a.sh alone takes 100s' <<< "$auto_said" \
  && check "#4355 a suite that alone takes longer than the target is named as the floor, and gets no extra parts" ok \
  || check "#4355 a suite that alone takes longer than the target is named as the floor, and gets no extra parts" "rc=$auto_rc, $(auto_shape): $auto_said"
# A floor must not stop the deal while another part is still over the target. The fixture's costs,
# set here and not measured: one suite of 2000 and ten of 400, under a target of 745. The total asks
# for nine parts, which leaves the 2000 alone and two parts of 800; the deal goes on to eleven, every
# 400 alone, and names only the floor. With a cap of ten one part of 800 is left, and the line says
# both: the floor, and the cap holding a part of several suites over the target.
FB="$TMPROOT/floor-tree"
mkdir -p "$FB/t" "$FB/store"
printf '#!/usr/bin/env bash\necho "SUITE-RESULT passed=1 failed=0"\n' > "$FB/t/test-big.sh"; printf '2000\n' > "$FB/store/t%2Ftest-big.sh"
for s in 01 02 03 04 05 06 07 08 09 10; do
  printf '#!/usr/bin/env bash\necho "SUITE-RESULT passed=1 failed=0"\n' > "$FB/t/test-s$s.sh"; printf '400\n' > "$FB/store/t%2Ftest-s$s.sh"
done
git -C "$FB" init -q && git -C "$FB" add t
auto_deal "$FB/store" 745 16 "$FB"
{ [ "$auto_rc" -eq 0 ] && [ "$(auto_shape)" = "parts=1 2 3 4 5 6 7 8 9 10 11 max=2000 lines=11 suites=11" ] \
    && grep -q 't/test-big.sh alone takes 2000s' <<< "$auto_said" && ! grep -q 'AT THE CAP' <<< "$auto_said"; } \
  && check "#4355 a suite alone over the target does not stop the deal while a part of several suites is still over it" ok \
  || check "#4355 a suite alone over the target does not stop the deal while a part of several suites is still over it" "rc=$auto_rc, $(auto_shape): $auto_said"
auto_deal "$FB/store" 745 10 "$FB"
{ [ "$auto_rc" -eq 0 ] && [ "$(auto_shape)" = "parts=1 2 3 4 5 6 7 8 9 10 max=2000 lines=11 suites=11" ] \
    && grep -q 't/test-big.sh alone takes 2000s' <<< "$auto_said" && grep -q 'AT THE CAP of 10 parts' <<< "$auto_said" && grep -q '800s' <<< "$auto_said"; } \
  && check "#4355 at the cap with a floor too, the line names both the floor and the part of several suites still over the target" ok \
  || check "#4355 at the cap with a floor too, the line names both the floor and the part of several suites still over the target" "rc=$auto_rc, $(auto_shape): $auto_said"

# Nothing measured: each suite costs the one second stand in, so one part holds all four.
auto_deal "" 120 8
[ "$auto_rc" -eq 0 ] && [ "$(auto_shape)" = "parts=1 max=4 lines=4 suites=4" ] \
  && check "#4355 a deal with nothing measured is one part holding every suite" ok \
  || check "#4355 a deal with nothing measured is one part holding every suite" "rc=$auto_rc, $(auto_shape): $auto_said"
# A target or a cap that is missing, zero or not a whole number deals nothing and says which.
bad=""
for args in "|8" "0|8" "12s|8" "120|" "120|0" "120|two"; do
  auto_deal "$FX/store" "${args%%|*}" "${args#*|}"
  { [ "$auto_rc" -ne 0 ] && [ -z "$auto_out" ] && grep -q 'HOOK_TESTS_DEAL_' <<< "$auto_said"; } || bad="$bad [$args: rc=$auto_rc]"
done
[ -z "$bad" ] \
  && check "#4355 a missing, zero or broken target or cap is refused by name, and nothing is dealt" ok \
  || check "#4355 a missing, zero or broken target or cap is refused by name, and nothing is dealt" "dealt anyway:$bad"
# An auto deal is run like any other: each part it made runs exactly its own suites.
auto_deal "$FX/store" 120 8
printf '%s\n' "$auto_out" > "$FX/auto.tsv"
ran_all=""
for p in 1 2; do
  part_run "$FX/auto.tsv" "$p" 2
  [ "$part_rc" -eq 0 ] || ran_all="$ran_all part $p rc=$part_rc;"
  ran_all="$ran_all$(grep -oE 'ok +test-[a-d]\.sh' <<< "$part_out" | awk '{ print $2 }' | tr '\n' ' ')"
done
[ "$(tr ' ' '\n' <<< "$ran_all" | grep . | sort | tr '\n' ' ')" = "test-a.sh test-b.sh test-c.sh test-d.sh " ] \
  && check "#4355 the parts of an auto deal between them run every suite once" ok \
  || check "#4355 the parts of an auto deal between them run every suite once" "ran: $ran_all"

CG="$TMPROOT/cost-tree"
mkdir -p "$CG/t" "$CG/hooks" "$CG/store"
cp "$RUNNER" "$CG/hooks/run-all-tests.sh"
cp -R "$DIR/../payload/hooks/lib" "$CG/hooks/lib"
sed 's/^SUITE_WALL_DEFAULT=[0-9][0-9]*$/SUITE_WALL_DEFAULT=4/' "$DIR/../payload/hooks/lib/suite-deadline.sh" > "$CG/hooks/lib/suite-deadline.sh"
printf '#!/usr/bin/env bash\nsleep "${COST_SLEEP:-3}"\necho "SUITE-RESULT passed=1 failed=0"\n' > "$CG/t/test-slow.sh"
printf '#!/usr/bin/env bash\necho "SUITE-RESULT passed=1 failed=0"\n' > "$CG/t/test-quick.sh"
# Slow too, but it leaves no result line, so the runner records no time for it: its cost is not
# known, and it is named as unmeasured rather than failed or passed as zero (L90, L411).
printf '#!/usr/bin/env bash\nsleep 3\necho "passed: 1, failed: 0"\n' > "$CG/t/test-prose.sh"
git -C "$CG" init -q && git -C "$CG" add t
cost_run(){ # cost_run <runner> <store, or empty> [deal file] -> output in cost_out, exit code in cost_rc
  if [ -n "${3:-}" ]; then
    cost_out="$(HOOK_TESTS_ROOT="$CG" HOOK_TESTS_TIMINGS="$2" HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 \
      HOOK_TESTS_DEALT="$3" HOOK_TESTS_PART=1 HOOK_TESTS_PARTS=1 bash "$1" 2>&1)"; cost_rc=$?
  else
    cost_out="$(HOOK_TESTS_ROOT="$CG" HOOK_TESTS_TIMINGS="$2" HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 bash "$1" 2>&1)"; cost_rc=$?
  fi
}
HOOK_TESTS_ROOT="$CG" HOOK_TESTS_TIMINGS= HOOK_TESTS_DEAL=1 bash "$CG/hooks/run-all-tests.sh" > "$CG/deal.tsv" 2>/dev/null
mkdir -p "$CG/seconds" && printf '3\n' > "$CG/seconds/t%2Ftest-slow.sh"
export WALL_YARDSTICK_UNIT=0.07 SUITE_WALL_TIMEOUT=5 HOOK_TESTS_SUITE_SECONDS="$CG/seconds" COST_SLEEP=0
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal.tsv"
{ [ "$cost_rc" -eq 0 ] && grep -qE 'over the 2s ceiling but inside the 4s it scales to on this run, which was 1\.75 times slower .* t/test-slow\.sh \(3s\)' <<< "$cost_out" \
    && ! grep -qE '^  t/test-slow\.sh took' <<< "$cost_out"; } \
  && check "#5677 a suite over half the wall limit on a run its yardstick reads as 1.75 times slower is judged against the ceiling scaled to it, and named" ok \
  || check "#5677 a suite over half the wall limit on a run its yardstick reads as 1.75 times slower is judged against the ceiling scaled to it, and named" "rc=$cost_rc: $(grep -iE 'ceiling|wall limit|SUITES|yardstick' <<< "$cost_out" | tr '\n' ' ')"
export WALL_YARDSTICK_UNIT=0.1
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal.tsv"
{ [ "$cost_rc" -eq 0 ] && grep -qF 'cost NOT MEASURED this run for the suites over the 2s ceiling: this run was 2.50 times slower' <<< "$cost_out" \
    && grep -qE '^  t/test-slow\.sh took 3s$' <<< "$cost_out"; } \
  && check "#5677 and on a run so slow the scaled ceiling reaches the wall limit, the suite is named as not measured, never failed or passed" ok \
  || check "#5677 and on a run so slow the scaled ceiling reaches the wall limit, the suite is named as not measured, never failed or passed" "rc=$cost_rc: $(grep -iE 'ceiling|wall limit|SUITES|yardstick|MEASURED' <<< "$cost_out" | tr '\n' ' ')"
unset SUITE_WALL_TIMEOUT HOOK_TESTS_SUITE_SECONDS COST_SLEEP
export WALL_YARDSTICK_UNIT=0.040
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal.tsv"
{ [ "$cost_rc" -ne 0 ] \
    && grep -qE '^  t/test-slow\.sh took [3-9]s, over the 2s ceiling' <<< "$cost_out" \
    && grep -qF 'half the 4s' <<< "$cost_out" \
    && ! grep -qE '^  t/test-quick\.sh took' <<< "$cost_out"; } \
  && check "#3575 a suite over half the wall limit turns its part red, naming it, its cost, the ceiling and the limit" ok \
  || check "#3575 a suite over half the wall limit turns its part red, naming it, its cost, the ceiling and the limit" "rc=$cost_rc: $(grep -iE 'ceiling|wall limit|SUITES' <<< "$cost_out" | tr '\n' ' ')"
{ grep -qE 'cost NOT MEASURED.*t/test-prose\.sh' <<< "$cost_out" && ! grep -qE '^  t/test-prose\.sh took' <<< "$cost_out"; } \
  && check "#3575 a suite this run measured no time for is named as unmeasured, never failed for its cost" ok \
  || check "#3575 a suite this run measured no time for is named as unmeasured, never failed for its cost" "$(grep -iE 'prose|NOT MEASURED' <<< "$cost_out" | tr '\n' ' ')"
git -C "$CG" mv t/test-slow.sh "t/test-slow two.sh"
HOOK_TESTS_ROOT="$CG" HOOK_TESTS_TIMINGS= HOOK_TESTS_DEAL=1 bash "$CG/hooks/run-all-tests.sh" > "$CG/deal-spaced.tsv" 2>/dev/null
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal-spaced.tsv"
{ [ "$cost_rc" -ne 0 ] && grep -qE '^  t/test-slow two\.sh took [3-9]s, over the 2s ceiling' <<< "$cost_out"; } \
  && check "#5677 a suite over the ceiling whose path holds a space is named whole, with its own time" ok \
  || check "#5677 a suite over the ceiling whose path holds a space is named whole, with its own time" "rc=$cost_rc: $(grep -iE 'ceiling|wall limit|SUITES|test-slow' <<< "$cost_out" | tr '\n' ' ')"
git -C "$CG" mv "t/test-slow two.sh" t/test-slow.sh
# A run on a Mac deals nothing, and its figures move with the machine's load, so it is never failed
# for a suite's cost: the same slow tree passes there.
cost_run "$CG/hooks/run-all-tests.sh" ""
{ [ "$cost_rc" -eq 0 ] && ! grep -qE 'took [0-9]+s, over the' <<< "$cost_out"; } \
  && check "#3575 a run that is not a dealt part is never failed for a suite's cost" ok \
  || check "#3575 a run that is not a dealt part is never failed for a suite's cost" "rc=$cost_rc: $(tail -3 <<< "$cost_out" | tr '\n' ' ')"
# A record planted here (set by this test, not measured) stands in for one restored from an older
# run, putting the quick suite far over the ceiling. The part judges what it measured now, so a
# store from before a split can never turn a part red.
git -C "$CG" rm -q --cached t/test-slow.sh && rm -f "$CG/t/test-slow.sh"
printf '999\n' > "$CG/store/t%2Ftest-quick.sh"
HOOK_TESTS_ROOT="$CG" HOOK_TESTS_TIMINGS= HOOK_TESTS_DEAL=1 bash "$CG/hooks/run-all-tests.sh" > "$CG/deal2.tsv" 2>/dev/null
cost_run "$CG/hooks/run-all-tests.sh" "$CG/store" "$CG/deal2.tsv"
{ [ "$cost_rc" -eq 0 ] && grep -qE 'cost ceiling 2s .*1 of 2 suite\(s\) of this part measured' <<< "$cost_out"; } \
  && check "#3575 a part judges the cost it measured, never a stale figure in the restored store" ok \
  || check "#3575 a part judges the cost it measured, never a stale figure in the restored store" "rc=$cost_rc: $(grep -iE 'ceiling|NOT MEASURED|FAILED' <<< "$cost_out" | tr '\n' ' ')"
# The same for a record that names the share it was measured at (#3388). A part that grants a suite
# more slots than its record names ranks it by a figure bounded from BOTH readings, which is right
# for the launch order and is not what the suite took: here the planted record (set by this test,
# not measured) says 999 seconds at 1 slot, the part grants 8, and the ranked figure for a suite that
# took no time at all is 8 seconds, four times the ceiling. The part judges the wall clock it read.
printf '999 1 1\n' > "$CG/store/t%2Ftest-quick.sh"
cost_out="$(HOOK_TESTS_ROOT="$CG" HOOK_TESTS_TIMINGS="$CG/store" HOOK_TESTS_FLAKY_OUTPUT= HOOK_TESTS_SLOT=0 \
  HOOK_TESTS_JOBS=1 HOOK_TESTS_BUDGET=8 \
  HOOK_TESTS_DEALT="$CG/deal2.tsv" HOOK_TESTS_PART=1 HOOK_TESTS_PARTS=1 bash "$CG/hooks/run-all-tests.sh" 2>&1)"; cost_rc=$?
{ [ "$cost_rc" -eq 0 ] && ! grep -qE '^  t/test-quick\.sh took' <<< "$cost_out" \
    && grep -qE 'cost ceiling 2s .*1 of 2 suite\(s\) of this part measured, the slowest t/test-quick\.sh at [0-2]s' <<< "$cost_out"; } \
  && check "#3575 a part judges the wall clock it read, never a figure ranked up from an older record's share" ok \
  || check "#3575 a part judges the wall clock it read, never a figure ranked up from an older record's share" "rc=$cost_rc: $(grep -iE 'ceiling|took|NOT MEASURED|FAILED' <<< "$cost_out" | tr '\n' ' ')"
# #4987: SUITE_WALL_TIMEOUT arms every suite with one raised limit for one run, as a run by hand may
# set it; no workflow sets it (wall_set_by below refuses one that does), and the nightly run at a
# shifted clock raises its limits with SUITE_WALL_SCALE instead, tested after these. The ceiling is
# half the limit the suites were armed with, so it judges that raised limit; one that is not a whole
# number above zero leaves nothing to judge against, and that is a red.
printf '#!/usr/bin/env bash\nsleep 3\necho "SUITE-RESULT passed=1 failed=0"\n' > "$CG/t/test-slow.sh"
git -C "$CG" add t
HOOK_TESTS_ROOT="$CG" HOOK_TESTS_TIMINGS= HOOK_TESTS_DEAL=1 bash "$CG/hooks/run-all-tests.sh" > "$CG/deal3.tsv" 2>/dev/null
# The ceiling set here sits far above the stand in suite's sleep, so a loaded runner cannot push
# it over.
export SUITE_WALL_TIMEOUT=30
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal3.tsv"
{ [ "$cost_rc" -eq 0 ] && grep -qF 'cost ceiling 15s (half the 30s wall limit SUITE_WALL_TIMEOUT sets for this run)' <<< "$cost_out" \
    && ! grep -qE '^  t/test-slow\.sh took' <<< "$cost_out"; } \
  && check "#4987 a run whose wall limit SUITE_WALL_TIMEOUT raised is judged against the raised limit" ok \
  || check "#4987 a run whose wall limit SUITE_WALL_TIMEOUT raised is judged against the raised limit" "rc=$cost_rc: $(grep -iE 'ceiling|took|FAILED' <<< "$cost_out" | tr '\n' ' ')"
export SUITE_WALL_TIMEOUT=4
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal3.tsv"
{ [ "$cost_rc" -ne 0 ] && grep -qE '^  t/test-slow\.sh took [3-9]s, over the 2s ceiling' <<< "$cost_out"; } \
  && check "#4987 and a suite over half of that raised limit still turns its part red" ok \
  || check "#4987 and a suite over half of that raised limit still turns its part red" "rc=$cost_rc: $(grep -iE 'ceiling|took|FAILED' <<< "$cost_out" | tr '\n' ' ')"
for _sw in abc 0; do
  export SUITE_WALL_TIMEOUT="$_sw"
  cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal3.tsv"
  { [ "$cost_rc" -ne 0 ] && grep -qF "SUITE COST NOT JUDGED: SUITE_WALL_TIMEOUT='$_sw'" <<< "$cost_out"; } \
    && check "#4987 a raised limit of '$_sw' fails rather than judging nothing" ok \
    || check "#4987 a raised limit of '$_sw' fails rather than judging nothing" "rc=$cost_rc: $(grep -iE 'ceiling|JUDGED|FAILED' <<< "$cost_out" | tr '\n' ' ')"
done
unset SUITE_WALL_TIMEOUT
# SUITE_WALL_SCALE, which the nightly run at a shifted clock sets, multiplies every suite's limit,
# the default included, so the ceiling takes the same factor. A factor of 10 here: this copy's
# default is a few seconds, and the stand in suite's sleep must sit far under half the product.
export SUITE_WALL_SCALE=10
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal3.tsv"
_cg_default="$(sed -n 's/^SUITE_WALL_DEFAULT=\([0-9][0-9]*\)$/\1/p' "$CG/hooks/lib/suite-deadline.sh")"
{ [ "$cost_rc" -eq 0 ] && grep -qF "cost ceiling $(( 5 * ${_cg_default:-0} ))s (half the $(( 10 * ${_cg_default:-0} ))s wall limit, the default ${_cg_default}s times the SUITE_WALL_SCALE of 10 this run sets)" <<< "$cost_out"; } \
  && check "#4987 a factor multiplies the default limit a part is judged against, exactly" ok \
  || check "#4987 a factor multiplies the default limit a part is judged against, exactly" "rc=$cost_rc: $(grep -iE 'ceiling|took|FAILED' <<< "$cost_out" | tr '\n' ' ')"
export SUITE_WALL_SCALE=2
export SUITE_WALL_TIMEOUT=2
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal3.tsv"
{ [ "$cost_rc" -ne 0 ] && grep -qF "cost ceiling 2s (half the 4s wall limit, SUITE_WALL_TIMEOUT's 2s times the SUITE_WALL_SCALE of 2 this run sets)" <<< "$cost_out" \
    && grep -qE '^  t/test-slow\.sh took [3-9]s, over the 2s ceiling' <<< "$cost_out"; } \
  && check "#4987 ... and a limit SUITE_WALL_TIMEOUT sets, so a suite over half the product still turns its part red" ok \
  || check "#4987 ... and a limit SUITE_WALL_TIMEOUT sets, so a suite over half the product still turns its part red" "rc=$cost_rc: $(grep -iE 'ceiling|took|FAILED' <<< "$cost_out" | tr '\n' ' ')"
unset SUITE_WALL_TIMEOUT
for _sw in abc 0 1.5; do
  export SUITE_WALL_SCALE="$_sw"
  cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal3.tsv"
  { [ "$cost_rc" -ne 0 ] && grep -qF "SUITE COST NOT JUDGED: SUITE_WALL_SCALE='$_sw'" <<< "$cost_out"; } \
    && check "#4987 a factor of '$_sw' fails rather than judging nothing" ok \
    || check "#4987 a factor of '$_sw' fails rather than judging nothing" "rc=$cost_rc: $(grep -iE 'ceiling|JUDGED|FAILED' <<< "$cost_out" | tr '\n' ' ')"
done
unset SUITE_WALL_SCALE
unset WALL_YARDSTICK_UNIT
# The limit has ONE home. A copy of the deadline library that no longer says it leaves the part
# unable to judge anything, and that is a red, never a quiet pass (L98).
grep -v '^SUITE_WALL_DEFAULT=' "$DIR/../payload/hooks/lib/suite-deadline.sh" > "$CG/hooks/lib/suite-deadline.sh"
cost_run "$CG/hooks/run-all-tests.sh" "" "$CG/deal3.tsv"
{ [ "$cost_rc" -ne 0 ] && grep -qF 'wall limit could not be read' <<< "$cost_out"; } \
  && check "#3575 a part that cannot read the wall limit fails rather than judging nothing" ok \
  || check "#3575 a part that cannot read the wall limit fails rather than judging nothing" "rc=$cost_rc: $(tail -3 <<< "$cost_out" | tr '\n' ' ')"

# The fan in's verdict, RUN rather than read: the body of the step that decides it is taken from the
# workflow as it stands and executed with each result a part job can end in, so a red part is
# proved to make a red `suite`, the one check every merge waits on (L305). A grep for its wording
# would pass a body that tested the wrong variable or never exited non zero. Both helpers read
# only the `suite` job, so a step of the same name in another job cannot stand in for it.
suite_job_raw(){ # suite_job_raw <workflow> -> the suite job's lines as written, comments kept
  awk '/^  suite:[[:space:]]*$/ { s = 1; next } s && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { s = 0 } s { print }' "$1"
}
# Each reads the job into a variable first: an awk that exits early at the end of a pipe would kill
# its producer, which pipefail reports as a failure that never happened.
fanin_verdict_body(){ # fanin_verdict_body <workflow> -> the run: body of the fan in's verdict step, unindented
  local job; job="$(suite_job_raw "$1")"
  awk '
    /^[[:space:]]*- name:[[:space:]]*The deal and every part passed[[:space:]]*$/ { s = 1; next }
    s && !inrun && /^[[:space:]]*- / { exit }
    s && !inrun && /^[[:space:]]*run:[[:space:]]*\|[[:space:]]*$/ { inrun = 1; match($0, /^[[:space:]]*/); ind = RLENGTH; next }
    inrun { match($0, /^[[:space:]]*/); if ($0 !~ /^[[:space:]]*$/ && RLENGTH <= ind) exit; print substr($0, ind + 3) }
  ' <<< "$job"
}
fanin_verdict_env(){ # fanin_verdict_env <workflow> -> the env: lines of that step, comments stripped
  local job; job="$(wf_job_block "$1" suite)"
  awk '
    /- name:[[:space:]]*The deal and every part passed[[:space:]]*$/ { s = 1; next }
    s && /^[[:space:]]*(- |run:)/ { exit }
    s { print }' <<< "$job"
}
fanin_rc(){ # fanin_rc <body> <deal result> <parts result> -> sets fanin_rc to the body's exit code
  DEAL="$2" PARTS="$3" bash -c "$1" > /dev/null 2>&1; fanin_rc=$?
}
verdict="$(fanin_verdict_body "$REAL")"
venv="$(fanin_verdict_env "$REAL")"
grep -qE 'DEAL:[[:space:]]*\$\{\{[[:space:]]*needs\.deal\.result[[:space:]]*\}\}' <<< "$venv" \
  && grep -qE 'PARTS:[[:space:]]*\$\{\{[[:space:]]*needs\.parts\.result[[:space:]]*\}\}' <<< "$venv" \
  && check "#2463 the fan in's verdict reads the deal's and the parts' own results" ok \
  || check "#2463 the fan in's verdict reads the deal's and the parts' own results" "env is: $(tr '\n' ' ' <<< "$venv")"
if [ -z "$verdict" ]; then
  check "#2463 the fan in's verdict step was found to run" "no run body under 'The deal and every part passed'"
else
  fanin_rc "$verdict" success success
  [ "$fanin_rc" -eq 0 ] \
    && check "#2463 the fan in is green when the deal and every part passed" ok \
    || check "#2463 the fan in is green when the deal and every part passed" "rc=$fanin_rc"
  bad=""
  for pr in failure cancelled skipped ""; do
    fanin_rc "$verdict" success "$pr"; [ "$fanin_rc" -ne 0 ] || bad="$bad parts '$pr' passed;"
  done
  for dr in failure cancelled; do
    fanin_rc "$verdict" "$dr" skipped; [ "$fanin_rc" -ne 0 ] || bad="$bad deal '$dr' passed;"
  done
  [ -z "$bad" ] \
    && check "#2463 a part that failed, was cancelled or never ran, or a failed deal, turns the fan in red" ok \
    || check "#2463 a part that failed, was cancelled or never ran, or a failed deal, turns the fan in red" "${bad# }"
  # Red only because a part failed, the fan in says so under the title the merge helper reads
  # (lib/suites-failed-note.sh), so its red is read as the part's (#4777). A deal that failed, or a
  # part cancelled, is not that, and carries no such note.
  sf_title="$(. "$DIR/../payload/hooks/lib/suites-failed-note.sh" 2>/dev/null && printf '%s' "$SUITES_FAILED_ELSEWHERE_TITLE")"
  bad=""
  [ -n "$sf_title" ] || bad=" lib/suites-failed-note.sh gave no title;"
  sf_out="$(DEAL=success PARTS=failure bash -c "$verdict" 2>/dev/null)"
  case "$sf_out" in *"::error title=$sf_title::"*) ;; *) bad="$bad parts 'failure' carried no note;" ;; esac
  for pair in "failure skipped" "success cancelled" "success success"; do
    read -r sf_d sf_p <<< "$pair"
    sf_out="$(DEAL="$sf_d" PARTS="$sf_p" bash -c "$verdict" 2>/dev/null)"
    case "$sf_out" in *"title=$sf_title::"*) bad="$bad deal '$sf_d' parts '$sf_p' carried the note;" ;; esac
  done
  [ -z "$bad" ] \
    && check "#4777 the fan in red only because a part failed says so under the helper's title, and only then" ok \
    || check "#4777 the fan in red only because a part failed says so under the helper's title, and only then" "${bad# }"
  bad=""
  for cs in red green unmeasured ""; do
    COLD_STREAK="$cs" COLD_STREAK_WHY=why DEAL=success PARTS=success bash -c "$verdict" > /dev/null 2>&1 || bad="$bad streak '$cs' failed;"
    COST_DRIFT="$cs" COST_DRIFT_WHY=why DEAL=success PARTS=success bash -c "$verdict" > /dev/null 2>&1 || bad="$bad drift '$cs' failed;"
    COLD_STREAK="$cs" COST_DRIFT="$cs" DEAL=success PARTS=failure bash -c "$verdict" > /dev/null 2>&1 && bad="$bad a failed part beside '$cs' passed;"
    COLD_STREAK="$cs" COST_DRIFT="$cs" DEAL=failure PARTS=skipped bash -c "$verdict" > /dev/null 2>&1 && bad="$bad a failed deal beside '$cs' passed;"
  done
  [ -z "$bad" ] \
    && check "#5725 a cost trend alarm never turns the fan in red, and never hides a failed deal or part" ok \
    || check "#5725 a cost trend alarm never turns the fan in red, and never hides a failed deal or part" "${bad# }"
  bad=""
  both="$(COLD_STREAK=red COLD_STREAK_WHY=the-streak-why COST_DRIFT=red COST_DRIFT_WHY=the-drift-why DEAL=success PARTS=success bash -c "$verdict" 2>&1)" || bad="$bad both red failed;"
  case "$both" in *"::error"*the-streak-why*"::error"*the-drift-why*) ;; *) bad="$bad with both red it said only: $(tr '\n' '|' <<< "$both" | cut -c1-300);" ;; esac
  said="$(COST_DRIFT=unmeasured COST_DRIFT_WHY=the-drift-why DEAL=success PARTS=success bash -c "$verdict" 2>&1)"
  case "$said" in *"::warning"*the-drift-why*) ;; *) bad="$bad an unmeasured second check is not a warning naming why;" ;; esac
  [ -z "$bad" ] \
    && check "#3863 the fan in's log names each red cost trend, both where both are red, and warns of one not measured" ok \
    || check "#3863 the fan in's log names each red cost trend, both where both are red, and warns of one not measured" "${bad# }"
  # The runner wait over main's last runs (#4523): slow is a warning in the log and a line on the
  # summary page and never turns the fan in red, unmeasured is a warning saying why, and beside a
  # red cost rows answer both are said.
  bad=""
  for cs in slow green unmeasured ""; do
    RUNNER_WAIT="$cs" RUNNER_WAIT_WHY=why DEAL=success PARTS=success bash -c "$verdict" > /dev/null 2>&1 || bad="$bad '$cs' failed;"
  done
  : > "$TMPROOT/wait-summary"
  said="$(GITHUB_STEP_SUMMARY="$TMPROOT/wait-summary" RUNNER_WAIT=slow RUNNER_WAIT_WHY=the-wait-why DEAL=success PARTS=success bash -c "$verdict" 2>&1)"
  case "$said" in *"::warning title=Runs waited too long for a runner"*the-wait-why*) ;; *) bad="$bad a slow runner wait is not a warning naming why: $(tr '\n' '|' <<< "$said" | cut -c1-300);" ;; esac
  grep -qF 'the-wait-why' "$TMPROOT/wait-summary" || bad="$bad a slow runner wait left no line on the summary page;"
  both="$(COST_DRIFT=red COST_DRIFT_WHY=the-drift-why RUNNER_WAIT=slow RUNNER_WAIT_WHY=the-wait-why DEAL=success PARTS=success bash -c "$verdict" 2>&1)" || bad="$bad a red cost rows answer beside a slow wait failed;"
  case "$both" in *the-drift-why*the-wait-why*) ;; *) bad="$bad beside a red cost rows answer it said only: $(tr '\n' '|' <<< "$both" | cut -c1-300);" ;; esac
  said="$(RUNNER_WAIT=unmeasured RUNNER_WAIT_WHY=the-wait-why DEAL=success PARTS=success bash -c "$verdict" 2>&1)"
  case "$said" in *"::warning"*the-wait-why*) ;; *) bad="$bad an unmeasured runner wait is not a warning naming why;" ;; esac
  [ -z "$bad" ] \
    && check "#4523 runs that waited too long for a runner over main's last runs warn in the log and on the summary page and never turn the fan in red" ok \
    || check "#4523 runs that waited too long for a runner over main's last runs warn in the log and on the summary page and never turn the fan in red" "${bad# }"
fi
miss=""
for want in 'RUNNER_WAIT:[[:space:]]*\$\{\{ needs\.deal\.outputs\.runner-wait \}\}' 'RUNNER_WAIT_WHY:[[:space:]]*\$\{\{ needs\.deal\.outputs\.runner-wait-why \}\}'; do
  grep -qE "$want" <<< "$venv" || miss="$miss the verdict has no $want;"
done
for want in 'runner-wait:[[:space:]]*\$\{\{ steps\.cold-streak\.outputs\.runner-wait \}\}' 'runner-wait-why:[[:space:]]*\$\{\{ steps\.cold-streak\.outputs\.runner-wait-why \}\}'; do
  grep -qE "$want" <<< "$(wf_job_block "$REAL" deal)" || miss="$miss the deal job has no $want;"
done
[ -z "$miss" ] && check "#4523 the deal job hands the runner wait answer from the walk to the fan in's verdict" ok \
  || check "#4523 the deal job hands the runner wait answer from the walk to the fan in's verdict" "${miss# }"
deal_code="$(wf_job_block "$REAL" deal)"
miss=""
for want in 'COLD_STREAK:[[:space:]]*\$\{\{ needs\.deal\.outputs\.cold-streak \}\}' 'COLD_STREAK_WHY:[[:space:]]*\$\{\{ needs\.deal\.outputs\.cold-streak-why \}\}'; do
  grep -qE "$want" <<< "$venv" || miss="$miss the verdict has no $want;"
done
for want in 'cold-streak:[[:space:]]*\$\{\{ steps\.cold-streak\.outputs\.cold-streak \}\}' 'cold-streak-why:[[:space:]]*\$\{\{ steps\.cold-streak\.outputs\.cold-streak-why \}\}' \
  "if:[[:space:]]*github\.event_name == 'push' && github\.ref == 'refs/heads/main'" 'bash tools/ci-cold-cost-streak\.sh' 'STREAK_REPO:[[:space:]]*\$\{\{ github\.repository \}\}'; do
  grep -qE "$want" <<< "$deal_code" || miss="$miss the deal job has no $want;"
done
[ -z "$miss" ] && check "#3406 the deal job asks tools/ci-cold-cost-streak.sh on a push to main and hands its answer to the fan in" ok \
  || check "#3406 the deal job asks tools/ci-cold-cost-streak.sh on a push to main and hands its answer to the fan in" "${miss# }"
# The second check's answer (#3863) takes the same road. The walk's exit status is handed to the
# tool's settle mode, which words a walk that exited non zero or ran past its time and counts it;
# the cases that run the step are below, with the cold reading's.
miss=""
for want in 'COST_DRIFT:[[:space:]]*\$\{\{ needs\.deal\.outputs\.cost-drift \}\}' 'COST_DRIFT_WHY:[[:space:]]*\$\{\{ needs\.deal\.outputs\.cost-drift-why \}\}'; do
  grep -qE "$want" <<< "$venv" || miss="$miss the verdict has no $want;"
done
for want in 'cost-drift:[[:space:]]*\$\{\{ steps\.cold-streak\.outputs\.cost-drift \}\}' 'cost-drift-why:[[:space:]]*\$\{\{ steps\.cold-streak\.outputs\.cost-drift-why \}\}' \
  'timeout 150 bash tools/ci-cold-cost-streak\.sh > "\$RUNNER_TEMP/cold-walk\.out"' \
  'bash tools/ci-cold-cost-streak\.sh settle "\$RUNNER_TEMP/cold-walk\.out" "\$rc" > "\$RUNNER_TEMP/cold-streak\.out"'; do
  grep -qE "$want" <<< "$deal_code" || miss="$miss the deal job has no $want;"
done
[ -z "$miss" ] && check "#3863 the deal job hands the second check's answer to the fan in, settled from the walk's answers and its exit status" ok \
  || check "#3863 the deal job hands the second check's answer to the fan in, settled from the walk's answers and its exit status" "${miss# }"

# The workflow: the parts' matrix comes from the deal job's own count, the part number reaches the
# runner, and the job named `suite`, the check every merge reads (block-red-merge.sh and
# merge-when-ready.sh read the whole rollup, so a new job name changes nothing they decide, L305),
# waits for every part and runs even when one failed, so a red part is a red `suite`.
fanin="$(wf_job_block "$REAL" suite)"; parts_job="$(wf_job_block "$REAL" parts)"; deal_job="$(wf_job_block "$REAL" deal)"
[ -n "$fanin" ] && [ -n "$parts_job" ] && [ -n "$deal_job" ] \
  && check "#2463 the workflow has the deal, parts and suite jobs" ok \
  || check "#2463 the workflow has the deal, parts and suite jobs" "missing one of them"
grep -qE 'needs:[[:space:]]*\[[[:space:]]*deal,[[:space:]]*parts[[:space:]]*\]' <<< "$fanin" && grep -qE 'if:[[:space:]]*\$\{\{[[:space:]]*always\(\)' <<< "$fanin" \
  && check "#2463 the suite job waits for the deal and every part, and runs whatever they did" ok \
  || check "#2463 the suite job waits for the deal and every part, and runs whatever they did" "needs or always() missing"
grep -qE 'fromJSON\(needs\.deal\.outputs\.parts\)' <<< "$parts_job" && grep -qE 'HOOK_TESTS_PART:[[:space:]]*\$\{\{[[:space:]]*matrix\.part' <<< "$parts_job" \
  && check "#2463 the parts matrix is the deal's own list, and each job runs its own part" ok \
  || check "#2463 the parts matrix is the deal's own list, and each job runs its own part" "not wired"
# A branch can be run by hand with no pull request open, which is how a change to this file is
# measured before review; read from the trigger block with comments stripped.
triggers="$(code_of "$REAL" | awk '/^on:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s')"
grep -qE '^[[:space:]]+workflow_dispatch:' <<< "$triggers" \
  && check "#2463 the workflow can be started by hand on a branch" ok \
  || check "#2463 the workflow can be started by hand on a branch" "no workflow_dispatch trigger"
grep -qE 'HOOK_TESTS_DEAL:' <<< "$deal_job" \
  && check "#2463 the deal job deals with the runner itself" ok \
  || check "#2463 the deal job deals with the runner itself" "no HOOK_TESTS_DEAL in it"

# #4355: the deal job deals by measured cost into as many parts as the target asks, up to the cap,
# and the number of part jobs is read from the deal it made, never from a second setting.
deal_setting(){ # deal_setting <name> -> its value in the deal job, comments stripped
  awk -v k="$1" '{ l = $0; sub(/^[[:space:]]+/, "", l) } index(l, k ":") == 1 { v = substr(l, length(k) + 2); gsub(/[[:space:]]/, "", v); print v; exit }' <<< "$deal_job"
}
wf_target="$(deal_setting HOOK_TESTS_DEAL_PART_SECONDS)"; wf_cap="$(deal_setting HOOK_TESTS_DEAL_MAX_PARTS)"
# Each read through the helper into a temporary, so a value that fails is still the one quoted.
wf_target_n="$(whole_above_zero "$wf_target")" || wf_target_n=""
wf_cap_n="$(whole_above_zero "$wf_cap")" || wf_cap_n=""
{ [ "$(deal_setting HOOK_TESTS_DEAL)" = auto ] && [ -n "$wf_target_n" ] && [ -n "$wf_cap_n" ]; } \
  && check "#4355 the deal job deals into parts worked out from the target ($wf_target s) up to the cap ($wf_cap)" ok \
  || check "#4355 the deal job deals into parts worked out from the target up to the cap" "HOOK_TESTS_DEAL '$(deal_setting HOOK_TESTS_DEAL)', target '$wf_target', cap '$wf_cap'"
# The cap is held under the one page of 100 the helpers read a run's jobs and artifacts in: a green
# run uploads up to four artifacts per part (part-unmeasured, part-timings, part-cold-cost, part-cost-rows),
# its runner-wait record and its green-tree record, and merge-when-ready.sh looks for that record, and
# ci-cold-cost-streak.sh counts part-unmeasured records against part jobs, in that one page. Each page size is read from the file.
# The reads are the helper's of the run a reuse stood on ($from, in ut_follow_reuse) and the walk's of
# each run that proved a tree ($run_id); a read of none is a page of 0, which fails.
pages=""
for fv in "$DIR/../payload/hooks/lib/merge-when-ready.sh|from" "$DIR/../tools/ci-cold-cost-streak.sh|run_id"; do
  for what in jobs artifacts; do
    pp="$(grep -oE "actions/runs/\\\$${fv#*|}/$what\\?per_page=[0-9]+" "${fv%|*}" | grep -oE '[0-9]+$' | sort -n)"
    pp="${pp%%$'\n'*}"
    pages="$pages ${pp:-0}"
  done
done
least_page="$(tr ' ' '\n' <<< "$pages" | grep . | sort -n)"
least_page="${least_page%%$'\n'*}"
{ [ -n "$wf_cap_n" ] && [ "${least_page:-0}" -gt 0 ] && [ $(( wf_cap_n * 4 + 2 )) -le "$least_page" ]; } \
  && check "#4355 the cap's jobs and artifacts fit the one page the merge helper and the cold cost walk read ($wf_cap parts, page $least_page)" ok \
  || check "#4355 the cap's jobs and artifacts fit the one page the merge helper and the cold cost walk read" "cap '$wf_cap', pages read:$pages"

# ---------------------------------------------------------------------------
# #2690: a pull request run whose exact tree already passed reuses that run instead of running again,
# and #2717: a push to main may stand on a pull request run of its exact tree (the deal passes the ref).
# ---------------------------------------------------------------------------
# Dan's choice, 2026-11-10: keep the merge gate as it is and make the repeat run cheap. The deal job
# asks tools/ci-reuse-green-tree.sh (tested on its own in tools/test-ci-reuse-green-tree.sh); on a
# reuse every job still reports under its own name (L305), each says in its log which run and commit
# it stood on, and the work is skipped step by step. A FULL green run records its tree for the next.
#
# One line per step of a job: its name (or what it uses), a tab, its if: condition.
steps_of(){ # steps_of <workflow> <job>
  local block; block="$(wf_job_block "$1" "$2")"
  awk '
    function out() { if (seen) printf "%s\t%s\n", label, cond }
    /^      - / { out(); seen = 1; label = ""; cond = ""; line = $0; sub(/^      - /, "        ", line); $0 = line }
    seen && /^        name:/ { l = $0; sub(/^        name:[[:space:]]*/, "", l); label = l }
    seen && /^        uses:/ && label == "" { l = $0; sub(/^        uses:[[:space:]]*/, "", l); label = l }
    seen && /^        if:/ { c = $0; sub(/^        if:[[:space:]]*/, "", c); cond = c }
    END { out() }' <<< "$block"
}
REUSED="needs.deal.outputs.reused-run"
reuse_gated(){ # reuse_gated <workflow> -> ok, or each step that is wrong
  local job label cond js out="" n=0
  for job in parts suite; do
    while IFS="$(printf '\t')" read -r label cond; do
      [ -n "$label$cond" ] || continue
      n=$((n + 1))
      case "$label" in
        "Record when the job started"|"The deal and every part passed"|"$STATUS_STEP"|"$ALARM_STEP")
          case "$cond" in *"$REUSED"*) out="$out $job/$label is conditional on the reuse, but must run on both;" ;; esac ;;
        "Reused a green run of this exact tree")
          case "$cond" in *"$REUSED != ''"*) ;; *) out="$out $job/$label does not run only on a reuse ($cond);" ;; esac ;;
        *)
          case "$cond" in *"$REUSED == ''"*) ;; *) out="$out $job/$label runs on a reuse too (if: '${cond}');" ;; esac ;;
      esac
    done <<STEPS
$(steps_of "$1" "$job")
STEPS
  done
  [ "$n" -gt 0 ] || { echo "no steps were read from the parts and suite jobs"; return; }
  for job in parts suite; do
    js="$(steps_of "$1" "$job")"
    grep -q "^Reused a green run of this exact tree	" <<< "$js" || out="$out $job has no step naming the reused run;"
  done
  [ -z "$out" ] && echo ok || echo "${out# }"
}
# Right in every way but one part step with no condition, so only that step may be named.
cat > "$TMPROOT/ungated.yml" <<'YML'
jobs:
  parts:
    steps:
      - name: Record when the job started
        run: true
      - name: Reused a green run of this exact tree
        if: needs.deal.outputs.reused-run != ''
        run: true
      - uses: actions/checkout@abc
        if: needs.deal.outputs.reused-run == ''
      - name: Install the pinned TypeScript compiler
        run: true
  suite:
    steps:
      - name: Record when the job started
        run: true
      - name: The deal and every part passed
        run: true
      - name: Reused a green run of this exact tree
        if: needs.deal.outputs.reused-run != ''
        run: true
YML
r="$(reuse_gated "$TMPROOT/ungated.yml")"
[ "$r" = "parts/Install the pinned TypeScript compiler runs on a reuse too (if: '');" ] \
  && check "#2690 a part step left running on a reuse is refused, by name, and only it" ok \
  || check "#2690 a part step left running on a reuse is refused, by name, and only it" "got: $r"
r="$(reuse_gated "$REAL")"
[ "$r" = ok ] \
  && check "#2690 on a reuse every part and suite step is skipped but the start, the verdict, the two statuses and the notice naming the run" ok \
  || check "#2690 on a reuse every part and suite step is skipped but the start, the verdict, the two statuses and the notice naming the run" "$r"

# The deal job asks the helper, with what it needs to judge, and may read the Actions API for it:
# the workflow's own token is contents: read only, so actions: read is granted to the deal job alone.
deal_raw="$(code_of "$REAL" | awk '/^  deal:[[:space:]]*$/ { s = 1; next } s && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { s = 0 } s { print }')"
miss=""
for want in 'bash tools/ci-reuse-green-tree\.sh' 'REUSE_EVENT:[[:space:]]*\$\{\{ github\.event_name \}\}' 'REUSE_REPO:[[:space:]]*\$\{\{ github\.repository \}\}' \
  'REUSE_REF:[[:space:]]*\$\{\{ github\.ref \}\}' \
  'REUSE_RUN_ID:[[:space:]]*\$\{\{ github\.run_id \}\}' 'GH_TOKEN:[[:space:]]*\$\{\{ github\.token \}\}' 'reused-run:[[:space:]]*\$\{\{ steps\.reuse\.outputs\.reused-run \}\}' \
  'tree:[[:space:]]*\$\{\{ steps\.reuse\.outputs\.tree \}\}' 'actions:[[:space:]]*read'; do
  grep -qE -- "$want" <<< "$deal_raw" || miss="$miss [$want]"
done
[ -z "$miss" ] \
  && check "#2690 the deal job asks the reuse helper with the event, repository, run and token, may read Actions, and passes the answer on" ok \
  || check "#2690 the deal job asks the reuse helper with the event, repository, run and token, may read Actions, and passes the answer on" "missing:$miss"
top_perms="$(code_of "$REAL" | awk '/^permissions:/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s')"
grep -q 'actions:' <<< "$top_perms" \
  && check "#2690 and the workflow wide token is not widened" "the top level permissions grant actions" \
  || check "#2690 and the workflow wide token is not widened" ok

step_lines(){ # step_lines <workflow> <job> <step name> -> that step's lines, comments stripped
  local block; block="$(wf_job_block "$1" "$2")"
  awk -v want="$3" '
    /^      - / { s = 0 }
    /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); s = (l == want) }
    s { print }' <<< "$block"
}

# The deal's decision step, RUN: a helper that answers reuse is passed on, and one that exits non
# zero after printing a reuse is discarded, so a crash in the helper can only ever be a full run.
deal_step_body(){ # deal_step_body <workflow> <step name> -> that step's run: body, unindented
  awk -v want="$2" '
    /^[[:space:]]*- name:/ { l = $0; sub(/^[[:space:]]*- name:[[:space:]]*/, "", l); s = (l == want); inrun = 0; next }
    s && !inrun && /^[[:space:]]*run:[[:space:]]*\|[[:space:]]*$/ { inrun = 1; match($0, /^[[:space:]]*/); ind = RLENGTH; next }
    s && inrun { match($0, /^[[:space:]]*/); if ($0 !~ /^[[:space:]]*$/ && RLENGTH <= ind) { s = 0; inrun = 0; next } print substr($0, ind + 3) }
  ' <<< "$deal_raw"
}
rbody="$(deal_step_body "$REAL" "A green run of this exact tree")"
if [ -z "$rbody" ]; then
  check "#2690 the deal's reuse step was found to run" "no run body under 'A green run of this exact tree'"
else
  RT="$TMPROOT/reuse-step"; mkdir -p "$RT/tools" "$RT/tmp"
  git -C "$RT" init -q && git -C "$RT" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x
  want_tree="$(git -C "$RT" rev-parse 'HEAD^{tree}')"
  reuse_step(){ # reuse_step <helper exit code> -> sets ro to what reached GITHUB_OUTPUT
    printf '#!/usr/bin/env bash\nprintf "reused-run=5\\nreused-sha=%%s\\nreused-url=u\\n" "$(printf a%%.0s $(seq 40))"\nexit %s\n' "$1" > "$RT/tools/ci-reuse-green-tree.sh"
    : > "$RT/out"
    (cd "$RT" && GITHUB_OUTPUT="$RT/out" RUNNER_TEMP="$RT/tmp" bash -e -o pipefail -c "$rbody" > /dev/null 2>&1)
    ro="$(cat "$RT/out")"
  }
  reuse_step 0
  grep -q '^reused-run=5$' <<< "$ro" && grep -q "^tree=$want_tree$" <<< "$ro" \
    && check "#2690 the deal's reuse step passes a reuse on, with the tree it tested" ok \
    || check "#2690 the deal's reuse step passes a reuse on, with the tree it tested" "output: $(tr '\n' ' ' <<< "$ro")"
  reuse_step 1
  ! grep -q '^reused-run=' <<< "$ro" && grep -q "^tree=$want_tree$" <<< "$ro" \
    && check "#2690 a reuse helper that fails is a full run, whatever it printed" ok \
    || check "#2690 a reuse helper that fails is a full run, whatever it printed" "output: $(tr '\n' ' ' <<< "$ro")"
  # #4771: the helper is told the Node this run has, read from the runner at the moment of asking.
  mkdir -p "$RT/bin"
  printf '#!/usr/bin/env bash\necho v99.1.2\n' > "$RT/bin/node"; chmod +x "$RT/bin/node"
  printf '#!/usr/bin/env bash\nprintf "%%s" "${REUSE_NODE-not passed}" > "$SEEN"\n' > "$RT/tools/ci-reuse-green-tree.sh"
  (cd "$RT" && PATH="$RT/bin:$PATH" SEEN="$RT/node-seen" GITHUB_OUTPUT="$RT/out" RUNNER_TEMP="$RT/tmp" bash -e -o pipefail -c "$rbody" > /dev/null 2>&1)
  [ "$(cat "$RT/node-seen" 2>/dev/null)" = v99.1.2 ] \
    && check "#4771 the deal's reuse step tells the helper which Node this run has" ok \
    || check "#4771 the deal's reuse step tells the helper which Node this run has" "the helper saw: '$(cat "$RT/node-seen" 2>/dev/null)'"
  # #5018: the helper is handed a base only by the step's own env line, so the body is run with one
  # only when that line names it, and the body must then leave it as it was given.
  base_env=(-u REUSE_BASE)
  grep -qE '^[[:space:]]+REUSE_BASE:[[:space:]]*[^[:space:]]' <<< "$(step_lines "$REAL" deal "A green run of this exact tree")" \
    && base_env=(REUSE_BASE=the-base-it-was-given)
  printf '#!/usr/bin/env bash\nprintf "%%s" "${REUSE_BASE-not passed}" > "$SEEN"\n' > "$RT/tools/ci-reuse-green-tree.sh"
  (cd "$RT" && env "${base_env[@]}" SEEN="$RT/base-seen" GITHUB_OUTPUT="$RT/out" RUNNER_TEMP="$RT/tmp" bash -e -o pipefail -c "$rbody" > /dev/null 2>&1)
  [ "$(cat "$RT/base-seen" 2>/dev/null)" = the-base-it-was-given ] \
    && check "#5018 the deal's reuse step hands the helper the base its own env line names" ok \
    || check "#5018 the deal's reuse step hands the helper the base its own env line names" "the helper saw: '$(cat "$RT/base-seen" 2>/dev/null)'"
fi

# #5018: the reuse step hands the helper this run's base, and it is the base the step that runs each
# changed suite section alone reads, taken in the same order: the pull request's base, then what
# the branch was at before the push. The helper stands on a run started ahead only when that run's
# first parent holds this base's tree, so the two steps must never come to read different commits.
base_handed(){ # base_handed <workflow> -> ok, or each thing that is wrong
  local reuse alone out=""
  reuse="$(step_lines "$1" deal "A green run of this exact tree")"
  alone="$(step_lines "$1" parts "Each changed suite section, run on its own")"
  [ -n "$reuse" ] || out="$out no step named 'A green run of this exact tree' was read;"
  [ -n "$alone" ] || out="$out no step named 'Each changed suite section, run on its own' was read;"
  grep -qE '^[[:space:]]+REUSE_BASE:[[:space:]]*\$\{\{ github\.event\.pull_request\.base\.sha \|\| github\.event\.before \}\}[[:space:]]*$' <<< "$reuse" \
    || out="$out the reuse step does not hand over the pull request's base, then the push's before, as REUSE_BASE;"
  grep -qE '^[[:space:]]+PR_BASE:[[:space:]]*\$\{\{ github\.event\.pull_request\.base\.sha \}\}[[:space:]]*$' <<< "$alone" \
    || out="$out the step running each changed section alone does not read the pull request's base as PR_BASE;"
  grep -qE '^[[:space:]]+PUSH_BEFORE:[[:space:]]*\$\{\{ github\.event\.before \}\}[[:space:]]*$' <<< "$alone" \
    || out="$out the step running each changed section alone does not read the push's before as PUSH_BEFORE;"
  { grep -qE '^[[:space:]]+base="\$PR_BASE"[[:space:]]*$' <<< "$alone" && grep -qE '^[[:space:]]+\[ -n "\$base" \] \|\| base="\$PUSH_BEFORE"[[:space:]]*$' <<< "$alone"; } \
    || out="$out the step running each changed section alone does not take the pull request's base first and the push's before second;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
r="$(base_handed "$REAL")"
check "#5018 the reuse step hands the helper this run's base, the one the step running each changed section alone reads, in the same order" "$r"
# The same reading, seen to refuse a workflow with one thing wrong in each.
base_refuses(){ # base_refuses <name> <sed script that breaks a copy of tests.yml> <words the fault must hold>
  local f="$TMPROOT/base-broken.yml" got
  sed -E "$2" "$REAL" > "$f"
  if cmp -s "$f" "$REAL"; then check "$1" "the sed script changed nothing in tests.yml, so nothing was judged"; return; fi
  got="$(base_handed "$f")"
  case "$got" in *"$3"*) check "$1" ok ;; *) check "$1" "expected a fault holding '$3', got: $got" ;; esac
}
base_refuses "#5018 a reuse step that hands over no base is refused" '/^[[:space:]]+REUSE_BASE:/d' "does not hand over the pull request's base"
base_refuses "#5018 a reuse step that takes the push's before ahead of the pull request's base is refused" \
  's/(REUSE_BASE:[[:space:]]*)\$\{\{ github\.event\.pull_request\.base\.sha \|\| github\.event\.before \}\}/\1${{ github.event.before || github.event.pull_request.base.sha }}/' "does not hand over the pull request's base"
base_refuses "#5018 a reuse step handed the head in place of the base is refused" \
  's/(REUSE_BASE:[[:space:]]*)\$\{\{ github\.event\.pull_request\.base\.sha \|\|/\1${{ github.event.pull_request.head.sha ||/' "does not hand over the pull request's base"
base_refuses "#5018 a step running each changed section alone that reads another base than the reuse step hands over is refused" \
  's/(PR_BASE:[[:space:]]*)\$\{\{ github\.event\.pull_request\.base\.sha \}\}/\1${{ github.event.pull_request.head.sha }}/' "does not read the pull request's base as PR_BASE"
base_refuses "#5018 a step running each changed section alone that takes the push's before first is refused" \
  's/^([[:space:]]+)base="\$PR_BASE"[[:space:]]*$/\1base="$PUSH_BEFORE"/' "does not take the pull request's base first"

# The deal step, RUN with a runner that deals three parts: the matrix is the deal's own parts, the
# summary page carries what the deal said, a deal past the cap is refused, and a run whose tree
# already passed starts one part job, which says so.
dbody="$(deal_step_body "$REAL" "Deal the suites into parts by what they measured")"
if [ -z "$dbody" ]; then
  check "#4355 the deal step was found to run" "no run body under 'Deal the suites into parts by what they measured'"
else
  DS="$TMPROOT/deal-step"; mkdir -p "$DS/payload/hooks" "$DS/tmp"
  deal_step(){ # deal_step <parts the stub deals> <reused run, or empty> -> output in dso, summary in dss, exit in dsrc
    printf '#!/usr/bin/env bash\nfor i in $(seq 1 %s); do printf "%%s\\tt/test-%%s.sh\\t5\\tmeasured\\n" "$i" "$i"; done\necho "run-all-tests: dealt %s suite(s) into %s part(s), as a stand in" >&2\n' "$1" "$1" "$1" > "$DS/payload/hooks/run-all-tests.sh"
    : > "$DS/out"; : > "$DS/summary"
    (cd "$DS" && GITHUB_OUTPUT="$DS/out" GITHUB_STEP_SUMMARY="$DS/summary" RUNNER_TEMP="$DS/tmp" HOOK_TESTS_DEAL=auto \
      HOOK_TESTS_DEAL_PART_SECONDS=100 HOOK_TESTS_DEAL_MAX_PARTS=4 REUSED_RUN="$2" bash -e -o pipefail -c "$dbody" > "$DS/log" 2>&1); dsrc=$?
    dso="$(cat "$DS/out")"; dss="$(cat "$DS/summary")"
  }
  deal_step 3 ""
  { [ "$dsrc" -eq 0 ] && grep -qx 'count=3' <<< "$dso" && grep -qx 'parts=\[1,2,3\]' <<< "$dso" && grep -q 'dealt 3 suite(s) into 3 part(s)' <<< "$dss"; } \
    && check "#4355 the deal step starts one part job per part the deal made, and puts what it said on the summary page" ok \
    || check "#4355 the deal step starts one part job per part the deal made, and puts what it said on the summary page" "rc=$dsrc, output: $(tr '\n' ' ' <<< "$dso" | cut -c1-200), summary: $dss"
  deal_step 5 ""
  { [ "$dsrc" -ne 0 ] && ! grep -q '^parts=' <<< "$dso"; } \
    && check "#4355 a deal into more parts than the cap starts no part job" ok \
    || check "#4355 a deal into more parts than the cap starts no part job" "rc=$dsrc, output: $(tr '\n' ' ' <<< "$dso" | cut -c1-200)"
  deal_step 3 41
  { [ "$dsrc" -eq 0 ] && grep -qx 'count=1' <<< "$dso" && grep -qx 'parts=\[1\]' <<< "$dso" && grep -q 'run 41' "$DS/log"; } \
    && check "#4355 a run whose tree already passed starts one part job, and says which run it stands on" ok \
    || check "#4355 a run whose tree already passed starts one part job, and says which run it stands on" "rc=$dsrc, output: $(tr '\n' ' ' <<< "$dso" | cut -c1-200)"

  # #4523: the deal is made at the cap, the read of the runners other runs hold
  # (tools/ci-free-runners.sh, tested on its own in tools/test-ci-free-runners.sh) is handed the
  # measured seconds it dealt, and the deal is made again only where the read answers fewer parts
  # than it used. Run here with a stand in for that tool, a `timeout` that runs what it is given, and
  # a runner that deals up to the cap it is handed and records each cap. Every read that fails deals
  # the cap, as before, and says so in the log, on the summary page and as a warning.
  mkdir -p "$DS/bin" "$DS/tools"
  printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' > "$DS/bin/timeout"; chmod +x "$DS/bin/timeout"
  runners_step(){ # runners_step <the most parts the stub deals> <reused run, or empty> <the stand in: absent, fail, or a number it answers> [stubborn]
    rm -f "$DS/cap-seen" "$DS/runners-ran" "$DS/tools/ci-free-runners.sh"
    case "$3" in
      absent) ;;
      fail) printf '#!/usr/bin/env bash\necho "$RUNNERS_DEALT_SECONDS" > runners-ran\necho "went wrong" >&2\nexit 3\n' > "$DS/tools/ci-free-runners.sh" ;;
      *) printf '#!/usr/bin/env bash\necho "$RUNNERS_DEALT_SECONDS" > runners-ran\nprintf "max-parts=%%s\\nrunners-said=Free runners: a stand in said %%s.\\n" %s %s\n' "$3" "$3" > "$DS/tools/ci-free-runners.sh" ;;
    esac
    # Deals min(n, cap) parts of one made up 5 second suite each (not measured), or n whatever the cap
    # with stubborn.
    printf '#!/usr/bin/env bash\nprintf "%%s " "$HOOK_TESTS_DEAL_MAX_PARTS" >> cap-seen\nn=%s\n[ "%s" = stubborn ] || [ "$n" -le "$HOOK_TESTS_DEAL_MAX_PARTS" ] || n="$HOOK_TESTS_DEAL_MAX_PARTS"\ni=0; while [ "$i" -lt "$n" ]; do i=$((i + 1)); printf "%%s\\tt/test-%%s.sh\\t5\\tmeasured\\n" "$i" "$i"; done\necho "run-all-tests: dealt $n suite(s) into $n part(s), as a stand in" >&2\n' "$1" "${4:-}" > "$DS/payload/hooks/run-all-tests.sh"
    : > "$DS/out"; : > "$DS/summary"
    (cd "$DS" && PATH="$DS/bin:$PATH" GITHUB_OUTPUT="$DS/out" GITHUB_STEP_SUMMARY="$DS/summary" RUNNER_TEMP="$DS/tmp" HOOK_TESTS_DEAL=auto \
      HOOK_TESTS_DEAL_PART_SECONDS=100 HOOK_TESTS_DEAL_MAX_PARTS=4 REUSED_RUN="$2" bash -e -o pipefail -c "$dbody" > "$DS/log" 2>&1); dsrc=$?
    dso="$(cat "$DS/out")"; dss="$(cat "$DS/summary")"; dcap="$(cat "$DS/cap-seen" 2> /dev/null)"; dcap="${dcap% }"
  }
  runners_step 4 "" 2
  { [ "$dsrc" -eq 0 ] && [ "$dcap" = "4 2" ] && [ "$(cat "$DS/runners-ran" 2> /dev/null)" = 20 ] && grep -qx 'count=2' <<< "$dso" && grep -qF 'Free runners: a stand in said 2.' <<< "$dss" \
      && grep -qF 'Dealt again at 2 parts, fewer than the cap of 4, because the read of the free runners chose 2: where the deal'"'"'s line says AT THE CAP, the cap it means is that choice, not a fault.' <<< "$dss"; } \
    && check "#4523 the deal at the cap hands its measured seconds to the read, is made again at the parts it answers, and the summary page says what it found" ok \
    || check "#4523 the deal at the cap hands its measured seconds to the read, is made again at the parts it answers, and the summary page says what it found" "rc=$dsrc, caps handed: '$dcap', seconds handed: '$(cat "$DS/runners-ran" 2>&1)', output: $(tr '\n' ' ' <<< "$dso" | cut -c1-200), summary: $dss"
  runners_step 2 "" 3
  { [ "$dsrc" -eq 0 ] && [ "$dcap" = 4 ] && grep -qx 'count=2' <<< "$dso" && ! grep -qF 'Dealt again' <<< "$dss"; } \
    && check "#4523 a deal at the cap that already fits the parts the read answers is not made again" ok \
    || check "#4523 a deal at the cap that already fits the parts the read answers is not made again" "rc=$dsrc, caps handed: '$dcap', output: $(tr '\n' ' ' <<< "$dso" | cut -c1-200)"
  runners_step 3 "" 2 stubborn
  { [ "$dsrc" -ne 0 ] && ! grep -q '^parts=' <<< "$dso"; } \
    && check "#4523 a deal into more parts than the free runners allow starts no part job" ok \
    || check "#4523 a deal into more parts than the free runners allow starts no part job" "rc=$dsrc, output: $(tr '\n' ' ' <<< "$dso" | cut -c1-200)"
  bad=""
  for how in fail absent 9 0 x; do
    runners_step 3 "" "$how"
    { [ "$dsrc" -eq 0 ] && [ "$dcap" = 4 ] && grep -qx 'count=3' <<< "$dso" && grep -qF 'Free runners: NOT MEASURED' <<< "$dss" \
        && grep -qF 'Free runners: NOT MEASURED' "$DS/log" && grep -qF '::warning title=Free runners not measured::Free runners: NOT MEASURED' "$DS/log"; } \
      || bad="$bad a read that answered '$how' gave rc=$dsrc, caps '$dcap', summary: $(tr '\n' ' ' <<< "$dss" | cut -c1-300);"
  done
  [ -z "$bad" ] \
    && check "#4523 a read of the free runners that fails, is missing or answers outside 1 to the cap deals the cap and says NOT MEASURED in the log, on the summary page and as a warning" ok \
    || check "#4523 a read of the free runners that fails, is missing or answers outside 1 to the cap deals the cap and says NOT MEASURED in the log, on the summary page and as a warning" "${bad# }"
  runners_step 3 41 2
  { [ "$dsrc" -eq 0 ] && [ ! -e "$DS/runners-ran" ] && grep -qx 'count=1' <<< "$dso"; } \
    && check "#4523 a run whose tree already passed does not read the free runners" ok \
    || check "#4523 a run whose tree already passed does not read the free runners" "rc=$dsrc, read ran: $([ -e "$DS/runners-ran" ] && echo yes || echo no)"
fi
# The read is handed what it needs: the token this job's actions: read allows, the run it must not
# count, and the branch whose older runs this run's concurrency group cancels, which is none on main.
dlines="$(wf_job_block "$REAL" deal)"
miss=""
for want in 'GH_TOKEN:[[:space:]]*\$\{\{ github\.token \}\}' 'RUNNERS_REPO:[[:space:]]*\$\{\{ github\.repository \}\}' \
  'RUNNERS_RUN_ID:[[:space:]]*\$\{\{ github\.run_id \}\}' 'RUNNERS_EVENT:[[:space:]]*\$\{\{ github\.event_name \}\}' \
  "RUNNERS_BRANCH:[[:space:]]*\\$\\{\\{ github\\.ref != 'refs/heads/main' && \\(github\\.head_ref \\|\\| github\\.ref_name\\) \\|\\| '' \\}\\}" \
  'timeout [0-9]+ bash tools/ci-free-runners\.sh'; do
  grep -qE "$want" <<< "$dlines$(printf '\n')$dbody" || miss="$miss no $want;"
done
grep -qE 'actions:[[:space:]]*read' <<< "$(wf_job_block "$REAL" deal)" || miss="$miss the deal job may not read the Actions API;"
[ -z "$miss" ] \
  && check "#4523 the deal step hands the free runners read its token, this run, its event and the branch it cancels, with main never named" ok \
  || check "#4523 the deal step hands the free runners read its token, this run, its event and the branch it cancels, with main never named" "${miss# }"

# A FULL green run records the tree it proved, after every step of the fan in but the status
# main's rule requires (#5018), so only a run whose every other step passed can upload it, and
# never from a run that itself reused (no chains of reuse). A run the status step turned red has
# uploaded its record and is still never stood on: the helper takes only a run that ended in
# success (tools/test-ci-reuse-green-tree.sh, "a red run runs the full suite").
suite_steps="$(steps_of "$REAL" suite)"
last="$(grep -v -F -e "$STATUS_STEP"$'\t' <<< "$suite_steps" | tail -1)"
before_end="$(awk '{ prev = cur; cur = $0 } END { print prev }' <<< "$suite_steps")"
[ "$(grep -c -F -e "$STATUS_STEP"$'\t' <<< "$suite_steps")" = 1 ] && [ "$before_end" = "$last" ] \
  && check "#5018 the one step after the tree's record is the status" ok \
  || check "#5018 the one step after the tree's record is the status" "the fan in's last two steps are: $(tail -2 <<< "$suite_steps" | tr '\n' '|')"
suite_code="$(wf_job_block "$REAL" suite)"
case "$last" in
  "Record that this tree passed	"*"$REUSED == ''"*)
    grep -qE 'name:[[:space:]]*green-tree-\$\{\{ needs\.deal\.outputs\.tree \}\}' <<< "$suite_code" \
      && check "#2690 the step just before the status post records the tree, only on a full run, under the name the helper looks for" ok \
      || check "#2690 the step just before the status post records the tree, only on a full run, under the name the helper looks for" "no green-tree-<tree> artifact name" ;;
  *) check "#2690 the step just before the status post records the tree, only on a full run, under the name the helper looks for" "last step is: $last" ;;
esac
grep -q 'green-tree-' "$DIR/../tools/ci-reuse-green-tree.sh" \
  && check "#2690 the helper looks for the same green-tree- name" ok \
  || check "#2690 the helper looks for the same green-tree- name" "the name differs"

# ---------------------------------------------------------------------------
# #3312: every run says which parts of the suites it did not test, with the reasons the suites gave.
# ---------------------------------------------------------------------------
# Each part's runner writes its record (HOOK_TESTS_UNMEASURED_FILE), each part hands it on even when
# it failed, and the fan in lists them on the summary and as notices, compares them with main's last
# full run, and keeps main's own record only from a green run on main. All of it reports: every new
# step continues on an error, so it can never turn a green check red.
step_run_body(){ # step_run_body <workflow> <job> <step name> -> its run: body, unindented
  local job; job="$(awk -v j="$2" '$0 ~ "^  "j":[[:space:]]*$" { s = 1; next } s && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { s = 0 } s { print }' "$1")"
  awk -v want="$3" '
    /^[[:space:]]*- name:/ { l = $0; sub(/^[[:space:]]*- name:[[:space:]]*/, "", l); s = (l == want); inrun = 0; next }
    s && !inrun && /^[[:space:]]*run:[[:space:]]*\|[[:space:]]*$/ { inrun = 1; match($0, /^[[:space:]]*/); ind = RLENGTH; next }
    s && inrun { match($0, /^[[:space:]]*/); if ($0 !~ /^[[:space:]]*$/ && RLENGTH <= ind) { s = 0; inrun = 0; next } print substr($0, ind + 3) }
  ' <<< "$job"
}
# #4934: a suite whose seconds grew by more than half against its own recent median is named on the
# run, by tools/ci-suite-growth.py (tested in tools/test-ci-suite-growth.sh). Each part hands back its
# suites' raw seconds, read from the runner's results folder, beside what it measured; the fan in
# judges them against the history in the store before saving it, so this run's readings are kept
# for the next. It reports only, so it can never turn a run red.
gr_env="$(step_lines "$REAL" parts "Every suite of this part")"
gr_col="$(step_run_body "$REAL" parts "Collect what this part measured")"
gr_up="$(step_lines "$REAL" parts "Hand what this part measured to the suite job")"
gr="$(step_lines "$REAL" suite "Name any suite that slowed by more than half")"
gr_order="$(wf_job_block "$REAL" suite | sed -n 's/^[[:space:]]*- name:[[:space:]]*//p' | grep -n -e '^Merge every part' -e '^Name any suite that slowed' -e '^Save the merged store' | cut -d: -f2- | tr '\n' '|')"
miss=""
grep -qE 'HOOK_TESTS_RESULTS:[[:space:]]*\$\{\{ runner\.temp \}\}/suite-results' <<< "$gr_env" || miss="$miss the runner keeps no results to read;"
grep -qE 'ci-suite-growth\.py collect --results "\$RUNNER_TEMP/suite-results"' <<< "$gr_col" || miss="$miss no part collects its suites' seconds;"
grep -qE 'ci-suite-growth\.py collect .*\|\|' <<< "$(tr -d '\\\n' <<< "$gr_col")" || miss="$miss a part whose seconds cannot be read fails;"
# The collect names the tool by a path from the checkout, and its failure only reports, so a cd
# earlier in the step that outlasts its block would make it fail on every run and read as success.
! grep -qE '^[[:space:]]*cd[[:space:]]' <<< "$gr_col" || miss="$miss a cd outlasts its block, so the collect runs outside the checkout;"
grep -qE 'suite-seconds\.tsv' <<< "$gr_up" || miss="$miss the seconds never reach the fan in;"
grep -qE "if:.*$REUSED == ''" <<< "$gr" || miss="$miss it runs on a reuse too;"
grep -qE 'continue-on-error:[[:space:]]*true' <<< "$gr" || miss="$miss it can fail the run;"
grep -qE 'ci-suite-growth\.py judge --parts "\$RUNNER_TEMP/parts" --store "\$HOME/\.cache/claude-config"' <<< "$gr" || miss="$miss it does not judge the parts against the store;"
grep -qE 'GITHUB_STEP_SUMMARY' <<< "$gr" || miss="$miss nothing reaches the summary page;"
[ "$gr_order" = "Merge every part's records into the store|Name any suite that slowed by more than half|Save the merged store for the next run|" ] || miss="$miss it is not between the merge and the save ($gr_order);"
[ -z "$miss" ] \
  && check "#4934 the fan in names any suite that slowed by more than half, keeps this run's readings for the next, and can never fail for it" ok \
  || check "#4934 the fan in names any suite that slowed by more than half, keeps this run's readings for the next, and can never fail for it" "${miss# }"

# #4355: how long each job of a full run waited for a runner is said on the run's summary page, by
# tools/ci-queue-wait.sh (tested in tools/test-ci-queue-wait.sh), from this attempt's jobs. It reads
# the Actions API, so the fan in alone is granted actions: read, and it reports only: it continues on
# an error, so GitHub's queue can never turn a run red.
qw="$(step_lines "$REAL" suite "How long each job waited for a runner")"
qbody="$(step_run_body "$REAL" suite "How long each job waited for a runner")"
fanin_perms="$(wf_job_block "$REAL" suite | awk '/^    permissions:/ { s = 1; next } s && /^    [a-z-]+:/ { s = 0 } s')"
miss=""
grep -qE "if:.*$REUSED == ''" <<< "$qw" || miss="$miss it runs on a reuse too;"
grep -qE 'continue-on-error:[[:space:]]*true' <<< "$qw" || miss="$miss it can fail the run;"
grep -qE 'GH_TOKEN:[[:space:]]*\$\{\{ github\.token \}\}' <<< "$qw" || miss="$miss no token;"
grep -qE 'actions/runs/\$RUN_ID/attempts/\$RUN_ATTEMPT/jobs\?per_page=100' <<< "$qbody" || miss="$miss it does not read this attempt's jobs;"
grep -qE 'bash tools/ci-queue-wait\.sh' <<< "$qbody" || miss="$miss it does not run the tool;"
grep -qE 'GITHUB_STEP_SUMMARY' <<< "$qbody" || miss="$miss nothing reaches the summary page;"
grep -qE 'actions:[[:space:]]*read' <<< "$fanin_perms" || miss="$miss the fan in may not read the Actions API;"
[ -z "$miss" ] \
  && check "#4355 the fan in says on the summary page how long each job of a full run waited for a runner, and can never fail for it" ok \
  || check "#4355 the fan in says on the summary page how long each job of a full run waited for a runner, and can never fail for it" "${miss# }"

# #4523: the same step keeps the slowest job's wait, and the step after it hands that record on as
# the runner-wait artifact tools/ci-cold-cost-streak.sh downloads. The step's own script is run with
# a stand in gh answering made up jobs and the real tool, and the record must land at the path the
# upload names.
WAIT_UP_STEP="Hand this run's slowest runner wait to the check over main's last runs"
wup="$(step_lines "$REAL" suite "$WAIT_UP_STEP")"
miss=""
if [ -z "$wup" ]; then miss=" the fan in has no step '$WAIT_UP_STEP';"
else
  grep -qE "if:.*!cancelled\(\).*$REUSED == ''" <<< "$wup" || miss="$miss the upload does not run on a full run whatever the parts did;"
  grep -qE 'continue-on-error:[[:space:]]*true' <<< "$wup" || miss="$miss the upload can fail the run;"
  grep -qE 'uses:[[:space:]]*actions/upload-artifact@' <<< "$wup" || miss="$miss it is not an upload;"
  grep -qE 'name:[[:space:]]*runner-wait[[:space:]]*$' <<< "$wup" || miss="$miss it is not named runner-wait;"
  grep -qE 'path:[[:space:]]*\$\{\{ runner\.temp \}\}/runner-wait/runner-wait\.txt[[:space:]]*$' <<< "$wup" || miss="$miss it does not upload runner-wait/runner-wait.txt;"
  grep -qE 'retention-days:[[:space:]]*7[[:space:]]*$' <<< "$wup" || miss="$miss it is not kept the 7 days the tree's green record is;"
  grep -qE 'if-no-files-found:[[:space:]]*ignore' <<< "$wup" || miss="$miss a run that kept no wait does not pass over the upload quietly;"
fi
order="$(wf_job_block "$REAL" suite | sed -n 's/^      - name:[[:space:]]*//p' | grep -xF -A 1 -e "How long each job waited for a runner" | tr '\n' '|')"
[ "$order" = "How long each job waited for a runner|$WAIT_UP_STEP|" ] || miss="$miss the upload is not the step straight after the wait is read (from there: $order);"
QW="$TMPROOT/queue-wait-step"; mkdir -p "$QW/checkout/tools" "$QW/bin" "$QW/rt"
cp "$DIR/../tools/ci-queue-wait.sh" "$QW/checkout/tools/"
cat > "$QW/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '{"jobs":[{"name":"deal","created_at":"2026-12-03T12:00:00Z","started_at":"2026-12-03T12:00:02Z","completed_at":"2026-12-03T12:00:20Z"},{"name":"suites part 1","created_at":"2026-12-03T12:00:21Z","started_at":"2026-12-03T12:01:44Z","completed_at":"2026-12-03T12:09:00Z"}]}\n'
GH
chmod +x "$QW/bin/gh"
: > "$QW/summary"
( cd "$QW/checkout" && PATH="$QW/bin:$PATH" RUNNER_TEMP="$QW/rt" GITHUB_STEP_SUMMARY="$QW/summary" REPO=o/r RUN_ID=1 RUN_ATTEMPT=1 bash -e -c "$qbody" > /dev/null 2>&1 ) \
  || miss="$miss the step's script failed with a stand in gh;"
[ "$(sed -n 's/^slowest-wait=//p' "$QW/rt/runner-wait/runner-wait.txt" 2> /dev/null)" = 83 ] \
  || miss="$miss the step left no record of the slowest wait (83 s) at the path the upload names (it holds: $(tr '\n' '|' < "$QW/rt/runner-wait/runner-wait.txt" 2>&1 | cut -c1-200));"
grep -qF 'is kept for the check over main' "$QW/summary" || miss="$miss the summary page does not say the wait was kept;"
[ -z "$miss" ] \
  && check "#4523 the fan in keeps the slowest job's wait where its next step hands it on as runner-wait, reporting only" ok \
  || check "#4523 the fan in keeps the slowest job's wait where its next step hands it on as runner-wait, reporting only" "${miss# }"

UPLOAD_STEP="Hand what this part did not test to the suite job"
FETCH_STEP="Fetch what each part did not test"
RESTORE_STEP="Restore what main's last run did not test"
SAY_STEP="Say which parts the checks did not test"
CHECKOUT_STEP="Check out the tool that says what was not tested"
KEEP_STEP="Keep what main did not test for the next comparison"
untested_wiring(){ # untested_wiring <workflow> -> ok, or each thing missing
  local out="" parts up s st
  parts="$(wf_job_block "$1" parts)"
  grep -qE 'HOOK_TESTS_UNMEASURED_FILE:[[:space:]]*\$\{\{ runner\.temp \}\}/unmeasured\.tsv' <<< "$parts" \
    || out="$out the parts' suite step does not name the record;"
  up="$(step_lines "$1" parts "$UPLOAD_STEP")"
  if [ -z "$up" ]; then out="$out no part step hands its record on;"
  else
    grep -qE 'name:[[:space:]]*part-unmeasured-\$\{\{ matrix\.part \}\}' <<< "$up" && grep -qE 'path:[[:space:]]*\$\{\{ runner\.temp \}\}/unmeasured\.tsv' <<< "$up" \
      || out="$out the upload is not part-unmeasured-<part> of the record;"
    grep -qF '!cancelled()' <<< "$up" || out="$out a failing part does not hand its record on;"
    grep -qE 'continue-on-error:[[:space:]]*true' <<< "$up" || out="$out the upload can fail the part;"
  fi
  for s in "$FETCH_STEP" "$RESTORE_STEP" "$SAY_STEP" "$KEEP_STEP"; do
    st="$(step_lines "$1" suite "$s")"
    [ -n "$st" ] || { out="$out the fan in has no step '$s';"; continue; }
    grep -qE 'continue-on-error:[[:space:]]*true' <<< "$st" || out="$out '$s' can turn the run red;"
    case "$s" in
      "$KEEP_STEP")
        grep -qF "github.ref == 'refs/heads/main'" <<< "$st" || out="$out '$s' is not on main only;"
        grep -qE 'always\(\)|cancelled\(\)' <<< "$st" && out="$out '$s' keeps a record from a run that was not green;" ;;
      *) grep -qF '!cancelled()' <<< "$st" || out="$out '$s' does not run when a part failed;" ;;
    esac
  done
  grep -qE 'pattern:[[:space:]]*part-unmeasured-\*' <<< "$(step_lines "$1" suite "$FETCH_STEP")" || out="$out the fan in does not fetch part-unmeasured-*;"
  grep -qF 'bash tools/ci-unmeasured-summary.sh' <<< "$(step_lines "$1" suite "$SAY_STEP")" || out="$out the fan in does not run tools/ci-unmeasured-summary.sh;"
  # The tool is a file of the repository, and the fan in job holds it only when a step before the
  # one that runs it checked the repository out. The first real run, on 2026-11-20, had no such
  # step: the runner said "tools/ci-unmeasured-summary.sh: No such file or directory" and the run
  # stayed green with no list. The step test below runs from this checkout, where the file always
  # is, so only this reads what the runner will have.
  awk -v say="$SAY_STEP" '
    /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); if (l == say) exit !co }
    /uses:[[:space:]]*actions\/checkout@/ { co = 1 }' <<< "$(wf_job_block "$1" suite)" \
    || out="$out the fan in runs the tool with no checkout before it;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
# THE COST READINGS EACH PART KEEPS (#3863, #4370). tools/ci-cold-cost-streak.sh holds every drafts
# gate cost row over main's last nine runs, and a run's readings are in its part's log and nowhere
# else. So each part keeps its cost lines and hands them on as part-cost-rows-<part>, and the part
# that ran the drafts gate's cost sync suite also its cold line alone as part-cold-cost-<part>, which is
# all a run from before #4370 has, each kept as long as the green record of the tree. Each step's
# own script is run here, from the checkout's root as the job runs it, on a log holding the cold
# note and a note that is not a cost row, and on one holding only the latter: a part with no cost
# line must hand on nothing, never an empty record.
COLD_KEEP_STEP="Keep this part's cold cost reading"
COLD_UPLOAD_STEP="Hand this part's cold cost reading to the check over main's last runs"
ROWS_KEEP_STEP="Keep this part's cost rows"
ROWS_UPLOAD_STEP="Hand this part's cost rows to the check over main's last runs"
kept_and_handed(){ # kept_and_handed <workflow> <keep step> <upload step> <artifact name> <file> -> ok, or each thing missing
  local out="" keep up body d s
  keep="$(step_lines "$1" parts "$2")"; up="$(step_lines "$1" parts "$3")"
  [ -n "$keep" ] || out="$out no part step keeps the reading;"
  if [ -z "$up" ]; then out="$out no part step hands the reading on;"
  else
    grep -qE "name:[[:space:]]*$4-\\\$\{\{ matrix\.part \}\}" <<< "$up" && grep -qE "path:[[:space:]]*\\\$\{\{ runner\.temp \}\}/${5//./\\.}" <<< "$up" \
      || out="$out the upload is not $4-<part> of the kept $5;"
    grep -qE 'retention-days:[[:space:]]*7[[:space:]]*$' <<< "$up" || out="$out the reading is not kept the 7 days the tree's green record is;"
    grep -qE 'if-no-files-found:[[:space:]]*ignore' <<< "$up" || out="$out a part with no reading does not pass over the upload quietly;"
  fi
  for s in "$keep" "$up"; do
    [ -z "$s" ] && continue
    grep -qE 'continue-on-error:[[:space:]]*true' <<< "$s" || out="$out a step of it can turn the part red;"
    grep -qF "needs.deal.outputs.reused-run == ''" <<< "$s" || out="$out a step of it runs where no suite ran;"
  done
  body="$(step_run_body "$1" parts "$2")"
  if [ -n "$body" ]; then
    d="$TMPROOT/kept-$4"; rm -rf "$d"; mkdir -p "$d/with" "$d/frozen" "$d/without"
    printf '%s\n' "PASS test-a.sh" \
      "          note: drafts gate on Linux, bash tests/test-claude-sync.sh from an empty cache: at 68.4 (10.66 s of processor time, unit 0.156 s, ceiling 80.0, samples 68.4) (#3167)" \
      "          note: drafts gate phases on Linux, bash tests/test-claude-sync.sh cold (#3170): 6.884 s" > "$d/with/run-all-tests.log"
    # The note as it reads where both gates judge the reference commit's copy of the suite (#4870).
    printf '%s\n' "PASS test-a.sh" \
      "          note: drafts gate on Linux, bash tests/test-claude-sync.sh as it stands at e360e95f9 from an empty cache: at 68.4 (10.66 s of processor time, unit 0.156 s, ceiling 80.0, samples 68.4) (#3167)" \
      "          note: drafts gate phases on Linux, bash tests/test-claude-sync.sh as it stands at e360e95f9 cold (#3170): 6.884 s" > "$d/frozen/run-all-tests.log"
    printf '%s\n' "PASS test-a.sh" "          note: drafts gate phases on Linux, bash tests/test-claude-sync.sh cold (#3170): 6.884 s" > "$d/without/run-all-tests.log"
    for s in with frozen; do
      (cd "$DIR/.." && RUNNER_TEMP="$d/$s" bash -e -c "$body") > /dev/null 2>&1 || out="$out the keep step failed on a log holding the $s note;"
      [ "$(cat "$d/$s/$5" 2>/dev/null)" = "$(sed -n 2p "$d/$s/run-all-tests.log")" ] \
        || out="$out from a log holding the $s note it kept '$(head -c 200 "$d/$s/$5" 2>&1)';"
    done
    (cd "$DIR/.." && RUNNER_TEMP="$d/without" bash -e -c "$body") > /dev/null 2>&1 || out="$out the keep step failed on a log without the note;"
    [ ! -e "$d/without/$5" ] || out="$out from a log without the note it still left a record;"
  else
    [ -z "$keep" ] || out="$out the keep step has no run: | script to try;"
  fi
  [ -z "$out" ] && echo ok || echo "${out# }"
}
r="$(kept_and_handed "$REAL" "$COLD_KEEP_STEP" "$COLD_UPLOAD_STEP" part-cold-cost cold-cost.txt)"
[ "$r" = ok ] \
  && check "#3863 the part that ran the drafts gate's suite keeps its cold reading and hands it on, and a part with none hands on nothing" ok \
  || check "#3863 the part that ran the drafts gate's suite keeps its cold reading and hands it on, and a part with none hands on nothing" "$r"
r="$(kept_and_handed "$REAL" "$ROWS_KEEP_STEP" "$ROWS_UPLOAD_STEP" part-cost-rows cost-rows.txt)"
[ "$r" = ok ] \
  && check "#4370 each part keeps the cost lines tools/gate-cost-rows.py picks out of its log and hands them on, and a part with none hands on nothing" ok \
  || check "#4370 each part keeps the cost lines tools/gate-cost-rows.py picks out of its log and hands them on, and a part with none hands on nothing" "$r"
# A reader that could not read the part's log is not a part with no rows: the step warns, and still
# hands nothing on and stays green.
body="$(step_run_body "$REAL" parts "$ROWS_KEEP_STEP")"
d="$TMPROOT/kept-unreadable"; rm -rf "$d"; mkdir -p "$d"
said="$(cd "$DIR/.." && RUNNER_TEMP="$d" bash -e -c "$body" 2>&1)"; rc=$?
[ "$rc" = 0 ] && [[ "$said" == *"::warning::"*"could not be read"* ]] && [[ "$said" != *"holds no drafts gate cost row, so"* ]] && [ ! -e "$d/cost-rows.txt" ] \
  && check "#4370 a part whose log the reader cannot read warns that its rows went unread, never that it holds none" ok \
  || check "#4370 a part whose log the reader cannot read warns that its rows went unread, never that it holds none" "exit $rc: ${said:0:300}"
grep -qF -- "-p 'part-cost-rows-*'" "$DIR/../tools/ci-cold-cost-streak.sh" \
  && check "#4370 the walk over main's runs downloads the record the parts hand on" ok \
  || check "#4370 the walk over main's runs downloads the record the parts hand on" "tools/ci-cold-cost-streak.sh asks for no part-cost-rows-* artifact"

# THE PARTS JOB CHECKS OUT THE WHOLE HISTORY (#4054). The drafts gate's four cold cost cases are
# held to a share over the gate of one pinned commit, unpacked from the checkout, and the list of
# what a change touches is made against the commit it left main at. A shallow checkout holds
# neither commit: the cases then fall back to their limits in units, which read up to 30 percent
# apart by the runner's processor, and say so only in an unmeasured line under a passing suite.
whole_history(){ # whole_history <workflow> -> ok, or why not
  wf_job_block "$1" parts | awk '
    function close_step() { if (co && !deep) bad = 1; co = 0; deep = 0 }
    /^[[:space:]]*- / { close_step() }
    /uses:[[:space:]]*actions\/checkout@/ { co = 1; seen = 1 }
    co && /^[[:space:]]*fetch-depth:[[:space:]]*0[[:space:]]*$/ { deep = 1 }
    END {
      close_step()
      if (!seen) print "the parts job has no actions/checkout step to read the depth of"
      else if (bad) print "a checkout step of the parts job is not fetch-depth: 0, so the suites run without the pinned reference commit and without the commit a change left main at"
      else print "ok"
    }'
}
r="$(whole_history "$REAL")"
check "#4054 the parts job checks out the whole history, which the drafts gate's cost cases take their reference gate and their list of changes from" "$r"
grep -v '^[[:space:]]*fetch-depth:' "$REAL" > "$TMPROOT/shallow.yml"
case "$(whole_history "$TMPROOT/shallow.yml")" in
  *"is not fetch-depth: 0"*) check "#4054 a parts job whose checkout names no depth is refused" ok ;;
  *) check "#4054 a parts job whose checkout names no depth is refused" "it answered: $(whole_history "$TMPROOT/shallow.yml")" ;;
esac
sed 's/^\([[:space:]]*fetch-depth:\)[[:space:]]*0[[:space:]]*$/\1 50/' "$REAL" > "$TMPROOT/depth-50.yml"
case "$(grep -c 'fetch-depth: 50' "$TMPROOT/depth-50.yml")/$(whole_history "$TMPROOT/depth-50.yml")" in
  0/*) check "#4054 a parts job whose checkout takes 50 commits is refused" "the real workflow has no fetch-depth: 0 line to turn into 50" ;;
  */*"is not fetch-depth: 0"*) check "#4054 a parts job whose checkout takes 50 commits is refused" ok ;;
  *) check "#4054 a parts job whose checkout takes 50 commits is refused" "it answered: $(whole_history "$TMPROOT/depth-50.yml")" ;;
esac

# THE SECOND CHECK, UNANSWERED TOO LONG (#3863):
# the deal job counts the pushes to main in a row that had one, in a file the cache carries from
# push to push, and the tool's settle mode answers red at its DRIFT_UNANSWERED setting. Held here:
# the three steps are wired to one folder, in order, and the step's own script, run push after push
# with a walk its clock stopped, goes red at the setting and not one push before.
COLD_STEP="Was main's cold cost case measured lately"
COLD_FETCH_STEP="Fetch how many pushes in a row the second cold cost check went unanswered"
COLD_SAVE_STEP="Keep that count for the next push to main"
cold_count_wiring(){ # cold_count_wiring <workflow> -> ok, or each thing missing
  local out="" fetch save run s order
  fetch="$(step_lines "$1" deal "$COLD_FETCH_STEP")"; save="$(step_lines "$1" deal "$COLD_SAVE_STEP")"; run="$(step_lines "$1" deal "$COLD_STEP")"
  [ -n "$fetch" ] || out="$out no deal step fetches the count;"
  [ -n "$save" ] || out="$out no deal step keeps the count;"
  for s in "$fetch" "$save"; do
    [ -z "$s" ] && continue
    grep -qE 'continue-on-error:[[:space:]]*true' <<< "$s" || out="$out a cache step of the count can fail the deal job;"
    grep -qF "if: github.event_name == 'push' && github.ref == 'refs/heads/main'" <<< "$s" || out="$out a cache step of the count runs where the check does not;"
    grep -qE 'path:[[:space:]]*~/\.cache/claude-config-cold-drift[[:space:]]*$' <<< "$s" || out="$out a cache step of the count names another folder;"
  done
  if [ -n "$fetch" ]; then
    grep -qE 'uses:[[:space:]]*actions/cache/restore@' <<< "$fetch" && grep -qE 'restore-keys:[[:space:]]*claude-config-cold-drift-main-[[:space:]]*$' <<< "$fetch" \
      || out="$out the fetch does not take the newest count main saved;"
  fi
  if [ -n "$save" ]; then
    grep -qE 'uses:[[:space:]]*actions/cache/save@' <<< "$save" && grep -qE 'key:[[:space:]]*claude-config-cold-drift-main-\$\{\{ github\.run_id \}\}-\$\{\{ github\.run_attempt \}\}[[:space:]]*$' <<< "$save" \
      || out="$out the count is not saved under a key of its own run and attempt;"
  fi
  # shellcheck disable=SC2016
  grep -qF 'STREAK_RECORD="$HOME/.cache/claude-config-cold-drift/unanswered.txt"' <<< "$run" || out="$out the step counts into a file the cache does not carry;"
  # The deal job's steps by name, in order: the three must stand together, fetch, check, keep.
  order="$(wf_job_block "$1" deal | sed -n 's/^      - name:[[:space:]]*//p' | grep -xF -A 2 -e "$COLD_FETCH_STEP" | tr '\n' '|')"
  [ "$order" = "$COLD_FETCH_STEP|$COLD_STEP|$COLD_SAVE_STEP|" ] \
    || out="$out the count is not fetched just before the check and kept just after it (from the fetch on, the steps are: $order);"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
r="$(cold_count_wiring "$REAL")"
[ "$r" = ok ] \
  && check "#3863 the deal job fetches the count of unanswered pushes before the check and keeps it straight after, in one folder, and neither cache step can fail the job" ok \
  || check "#3863 the deal job fetches the count of unanswered pushes before the check and keeps it straight after, in one folder, and neither cache step can fail the job" "$r"
# The control: the same workflow with the step that keeps the count gone, which must be named.
awk -v drop="$COLD_SAVE_STEP" '/^      - / { s = 0 } /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); s = (l == drop) } !s' "$REAL" > "$TMPROOT/no-count-kept.yml"
r="$(cold_count_wiring "$TMPROOT/no-count-kept.yml")"
case "$r" in
  "no deal step keeps the count;"*) check "#3863 a workflow that never keeps the count is refused, naming it" ok ;;
  *) check "#3863 a workflow that never keeps the count is refused, naming it" "got: $r" ;;
esac

# The step's own script, as a push to main runs it: in a folder standing for the checkout, with the
# real tool, a throwaway home for the folder the cache carries, and a `timeout` that stands for the
# runner's. cold_push <name> <home> <the folder holding that timeout> [<checkout>]: one push; prints
# what the step wrote to GITHUB_OUTPUT, then "exit <the step's code>".
cold_body="$(step_run_body "$REAL" deal "$COLD_STEP")"
COLD_TOOL="$DIR/../tools/ci-cold-cost-streak.sh"
COLD_MAX="$(sed -n 's/^DRIFT_UNANSWERED=\([0-9][0-9]*\)$/\1/p' "$COLD_TOOL")"
CP="$TMPROOT/cold-push"; mkdir -p "$CP/checkout/tools" "$CP/broken/tools" "$CP/past" "$CP/runs" "$CP/rt"
cp "$COLD_TOOL" "$DIR/../tools/gate-cost-rows.py" "$CP/checkout/tools/"
printf '#!/usr/bin/env bash\nexit 124\n' > "$CP/past/timeout"
printf '#!/usr/bin/env bash\nshift\nexec "$@"\n' > "$CP/runs/timeout"
printf '#!/usr/bin/env bash\n[ "${1:-}" = settle ] && exit 3\nexit 0\n' > "$CP/broken/tools/ci-cold-cost-streak.sh"
chmod +x "$CP/past/timeout" "$CP/runs/timeout"
cold_push(){
  local rc
  : > "$CP/out-$1"
  ( cd "${4:-$CP/checkout}" && HOME="$2" RUNNER_TEMP="$CP/rt" GITHUB_OUTPUT="$CP/out-$1" PATH="$3:$PATH" STREAK_REPO="" bash -e -c "$cold_body" > /dev/null 2> "$CP/err-$1" ); rc=$?
  cat "$CP/out-$1"; echo "exit $rc"
}
if [ -z "$cold_body" ] || ! [[ "$COLD_MAX" =~ ^[0-9]+$ ]] || [ "$COLD_MAX" -lt 2 ]; then
  check "#3863 the step's script and the tool's setting can be read, so the count can be driven" "the step's script is $(grep -c . <<< "$cold_body") line(s) and the tool's DRIFT_UNANSWERED read as '$COLD_MAX'"
else
  bad=""; k=0
  while [ "$k" -lt $((COLD_MAX - 1)) ]; do
    k=$((k + 1))
    got="$(cold_push past "$CP/home-past" "$CP/past")"
    case "$got" in
      "cold-streak=unmeasured"$'\n'"cold-streak-why=the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit 124)"*$'\n'"cost-drift=unmeasured"$'\n'"cost-drift-why=the walk over main's recent runs ran past the seconds the workflow gives it and was stopped (exit 124)"*" That is $k push(es) to main in a row"*$'\n'"exit 0") ;;
      *) bad="$bad push $k: $(tr '\n' '|' <<< "$got" | cut -c1-400);" ;;
    esac
  done
  [ -z "$bad" ] \
    && check "#3863 a walk the step's clock stopped is an unmeasured answer on each push up to one short of the setting, counted in the folder the cache carries" ok \
    || check "#3863 a walk the step's clock stopped is an unmeasured answer on each push up to one short of the setting, counted in the folder the cache carries" "${bad# }"
  got="$(cold_push past "$CP/home-past" "$CP/past")"
  case "$got" in
    "cold-streak=unmeasured"$'\n'*$'\n'"cost-drift=red"$'\n'"cost-drift-why=this check has given no green or red answer on $COLD_MAX pushes to main in a row"*"ran past the seconds the workflow gives it and was stopped (exit 124)"*$'\n'"exit 0")
      check "#3863 and on the push that reaches the setting the step hands the fan in a red second answer, saying the walk ran past its seconds" ok ;;
    *) check "#3863 and on the push that reaches the setting the step hands the fan in a red second answer, saying the walk ran past its seconds" "$(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
  esac
  [ "$(sed -n 's/^unanswered-in-a-row=//p' "$CP/home-past/.cache/claude-config-cold-drift/unanswered.txt" 2> /dev/null)" = "$COLD_MAX" ] \
    && check "#3863 the count is left in the folder the cache step saves" ok \
    || check "#3863 the count is left in the folder the cache step saves" "the folder holds: $(ls "$CP/home-past/.cache/claude-config-cold-drift" 2>&1 | tr '\n' ' ')"
  # A cache that handed nothing back: the folder is not there, and the count starts again.
  rm -rf "$CP/home-past/.cache"
  got="$(cold_push past "$CP/home-past" "$CP/past")"
  case "$got" in
    *$'\n'"cost-drift=unmeasured"$'\n'"cost-drift-why="*" That is 1 push(es) to main in a row"*"Nothing was kept from an earlier push"*$'\n'"exit 0")
      check "#3863 where the cache handed back nothing the step starts the count at one and says nothing was kept" ok ;;
    *) check "#3863 where the cache handed back nothing the step starts the count at one and says nothing was kept" "$(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
  esac
  # A walk that ran and answered unmeasured (no repository is named here) is counted the same way.
  cold_push runs "$CP/home-runs" "$CP/runs" > /dev/null
  got="$(cold_push runs "$CP/home-runs" "$CP/runs")"
  case "$got" in
    "cold-streak=unmeasured"$'\n'"cold-streak-why=no repository was named"*$'\n'"cost-drift=unmeasured"$'\n'"cost-drift-why=no repository was named"*" That is 2 push(es) to main in a row"*$'\n'"exit 0")
      check "#3863 a walk that ran and answered unmeasured is counted through the same step" ok ;;
    *) check "#3863 a walk that ran and answered unmeasured is counted through the same step" "$(tr '\n' '|' <<< "$got" | cut -c1-500) stderr: $(tr '\n' '|' < "$CP/err-runs" | cut -c1-300)" ;;
  esac
  # The count itself failing: nothing counted this push, so the answer is red at once, in words.
  got="$(cold_push broken "$CP/home-broken" "$CP/runs" "$CP/broken")"
  case "$got" in
    "cold-streak=unmeasured"$'\n'"cold-streak-why=the count of main's unanswered pushes itself exited 3 after a walk that exited 0"*$'\n'"cost-drift=red"$'\n'"cost-drift-why=the count of main's unanswered pushes itself exited 3 after a walk that exited 0, so this push was not counted"*$'\n'"exit 0")
      check "#3863 a count that itself exits non zero is a red second answer at once, naming both exits, and the step still passes" ok ;;
    *) check "#3863 a count that itself exits non zero is a red second answer at once, naming both exits, and the step still passes" "$(tr '\n' '|' <<< "$got" | cut -c1-500)" ;;
  esac
  case "$got" in
    *$'\n'"runner-wait=unmeasured"$'\n'"runner-wait-why=the count of main's unanswered pushes itself exited 3 after a walk that exited 0"*) check "#4523 and the runner wait is unmeasured beside it, naming both exits" ok ;;
    *) check "#4523 and the runner wait is unmeasured beside it, naming both exits" "$(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
  esac
  got="$(cold_push runs "$CP/home-runs" "$CP/runs")"
  case "$got" in
    *$'\n'"runner-wait=unmeasured"$'\n'"runner-wait-why=no repository was named"*) check "#4523 a walk that ran hands the fan in its runner wait answer through the same step" ok ;;
    *) check "#4523 a walk that ran hands the fan in its runner wait answer through the same step" "$(tr '\n' '|' <<< "$got" | cut -c1-700)" ;;
  esac
fi
r="$(untested_wiring "$REAL")"
[ "$r" = ok ] \
  && check "#3312 every part records and hands on what it did not test, and the fan in says it, reporting only" ok \
  || check "#3312 every part records and hands on what it did not test, and the fan in says it, reporting only" "$r"
# The control: the same workflow with the part's upload gone, which must be named.
awk -v drop="$UPLOAD_STEP" '/^      - / { s = 0 } /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); s = (l == drop) } !s' "$REAL" > "$TMPROOT/no-upload.yml"
r="$(untested_wiring "$TMPROOT/no-upload.yml")"
[ "$r" = "no part step hands its record on;" ] \
  && check "#3312 a workflow whose parts do not hand on their record is refused, naming it" ok \
  || check "#3312 a workflow whose parts do not hand on their record is refused, naming it" "got: $r"
# The second control: the same workflow with the fan in's checkout gone, which must be named.
awk -v drop="$CHECKOUT_STEP" '/^      - / { s = 0 } /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); s = (l == drop) } !s' "$REAL" > "$TMPROOT/no-checkout.yml"
r="$(untested_wiring "$TMPROOT/no-checkout.yml")"
[ "$r" = "the fan in runs the tool with no checkout before it;" ] \
  && check "#3312 a fan in that runs the tool with no checkout before it is refused, naming it" ok \
  || check "#3312 a fan in that runs the tool with no checkout before it is refused, naming it" "got: $r"

# The fan in's step, RUN against records as download-artifact lays them out.
say_body="$(step_run_body "$REAL" suite "$SAY_STEP")"
if [ -z "$say_body" ]; then
  check "#3312 the fan in's summary step was found to run" "no run body under '$SAY_STEP'"
else
  US="$TMPROOT/untested-step"
  say_run(){ # say_run: runs the step from the repository root; sets say_rc
    : > "$US/summary"
    (cd "$DIR/.." && RUNNER_TEMP="$US/rt" HOME="$US/home" GITHUB_STEP_SUMMARY="$US/summary" COUNT=2 bash -e -o pipefail -c "$say_body" > "$US/stdout" 2>&1)
    say_rc=$?
  }
  mkdir -p "$US/rt/parts-unmeasured/part-unmeasured-1" "$US/rt/parts-unmeasured/part-unmeasured-2" "$US/home/.cache/claude-config-untested"
  printf 'test-a.sh\tno claude here\n' > "$US/rt/parts-unmeasured/part-unmeasured-1/unmeasured.tsv"
  : > "$US/rt/parts-unmeasured/part-unmeasured-2/unmeasured.tsv"
  : > "$US/home/.cache/claude-config-untested/main.tsv"
  say_run
  [ "$say_rc" -eq 0 ] \
    && [ "$(head -1 "$US/summary")" = "**More left untested than main's last run:** test-a.sh 1 part, none on main." ] \
    && grep -qF '::notice title=Not tested by the checks::1 part in 1 suite was not tested on the runner' "$US/stdout" \
    && [ "$(cat "$US/home/.cache/claude-config-untested/main.tsv")" = "$(printf 'test-a.sh\tno claude here')" ] \
    && check "#3312 the fan in's step writes the summary, prints the notices and keeps this run's record for main" ok \
    || check "#3312 the fan in's step writes the summary, prints the notices and keeps this run's record for main" "exit $say_rc, summary: $(head -3 "$US/summary"), out: $(head -5 "$US/stdout")"
  rm -rf "$US/rt/parts-unmeasured/part-unmeasured-2"
  say_run
  [ "$say_rc" -eq 0 ] && [ ! -e "$US/home/.cache/claude-config-untested" ] \
    && grep -qF 'Part 2 handed back no record' "$US/summary" \
    && check "#3312 a part with no record is named, and nothing is kept as main's baseline" ok \
    || check "#3312 a part with no record is named, and nothing is kept as main's baseline" "exit $say_rc, kept: $(ls "$US/home/.cache" 2>&1), summary: $(head -5 "$US/summary")"
fi

# ---------------------------------------------------------------------------
# #3325: a failing mod's whole output never rides into the timings store.
# ---------------------------------------------------------------------------
# tools/check-mods.sh keeps a failing mod's output under the same cache folder the parts' collect
# step copies from, and what that step keeps is merged into the store every later run restores. The
# step is RUN here against a home holding one fresh timing record and one fresh kept failure: the
# record must be handed on, so a step that keeps nothing cannot pass, and the failure must not be.
# The folder's name is read from check-mods.sh itself, so renaming it there cannot leave this
# checking a folder nothing writes.
COLLECT_STEP="Collect what this part measured"
kept_rel="$(sed -n 's|^KEPT_DIR=.*/claude-config/\([^}"]*\)}.*$|\1|p' "$DIR/../tools/check-mods.sh")"
collect_body="$(step_run_body "$REAL" parts "$COLLECT_STEP")"
if [ -z "$kept_rel" ] || [ -z "$collect_body" ]; then
  check "#3325 the collect step and the folder check-mods.sh keeps failures in were both found" "folder: '$kept_rel', step body: $(wc -l <<< "$collect_body") line(s)"
else
  CS="$TMPROOT/collect-step"
  mkdir -p "$CS/rt" "$CS/bin" "$CS/home/.cache/claude-config/suite-timings" "$CS/home/.cache/claude-config/$kept_rel" "$CS/probe/p"
  # The runner's cp is GNU's, which has --parents; a Mac's has not. Stood in for only where the real
  # one lacks it, so on the runner the step runs exactly as written.
  : > "$CS/probe/p/f"
  if ! (cd "$CS/probe" && cp --parents p/f "$CS/rt/" 2>/dev/null && [ -f "$CS/rt/p/f" ]); then
    printf '#!/usr/bin/env bash\nif [ "$1" = --parents ]; then mkdir -p "$3/$(dirname "$2")" && exec /bin/cp "$2" "$3/$(dirname "$2")/"; fi\nexec /bin/cp "$@"\n' > "$CS/bin/cp"
    chmod +x "$CS/bin/cp"
  fi
  rm -rf "$CS/rt/p"
  # The step names the Node it ran on (#4771), so a machine with none still runs it here.
  command -v node > /dev/null 2>&1 || { printf '#!/usr/bin/env bash\necho v0.0.0\n' > "$CS/bin/node"; chmod +x "$CS/bin/node"; }
  touch -t 202001010000 "$CS/rt/before-suites"
  printf 'tests/test-mods.sh\t715\n' > "$CS/home/.cache/claude-config/suite-timings/runner.tsv"
  printf 'the whole output of a failing mod\n' > "$CS/home/.cache/claude-config/$kept_rel/some-mod.log"
  (cd "$DIR/.." && PATH="$CS/bin:$PATH" RUNNER_TEMP="$CS/rt" HOME="$CS/home" bash -e -o pipefail -c "$collect_body" > "$CS/stdout" 2>&1)
  collect_rc=$?
  handed="$(tar -tf "$CS/rt/measured.tar" 2>/dev/null | sed 's|^\./||' | grep -v '/$')"
  [ "$collect_rc" -eq 0 ] && grep -qx 'suite-timings/runner.tsv' <<< "$handed" \
    && check "#3325 the collect step hands on a timing record its part wrote" ok \
    || check "#3325 the collect step hands on a timing record its part wrote" "exit $collect_rc, handed on: $(tr '\n' ' ' <<< "$handed"), out: $(head -3 "$CS/stdout" | tr '\n' ' ')"
  grep -q "^$kept_rel/" <<< "$handed" \
    && check "#3325 a failing mod's kept output is not handed on to the timings store" "handed on: $(grep "^$kept_rel/" <<< "$handed" | tr '\n' ' ')" \
    || check "#3325 a failing mod's kept output is not handed on to the timings store" ok
fi

# ---------------------------------------------------------------------------
# #4771: a run started ahead of the merge line says so, in its title and in its record.
# ---------------------------------------------------------------------------
# A run by hand takes an `ahead` input. A run object carries no inputs, so the run's name carries
# the word and the branch, and the record a full green run leaves carries ahead=, the ref and who
# started it, beside the Node its parts ran the suites on. No second trigger and no new job: the
# input rides on the one workflow_dispatch the file already had.
ahead_input(){ # ahead_input <workflow> -> ok, or each thing wrong
  local on keys input out=""
  on="$(code_of "$1" | awk '/^on:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s')"
  keys="$(awk '/^  [A-Za-z_]+:/ { k = $1; sub(/:.*$/, "", k); printf "%s ", k }' <<< "$on")"
  [ "$keys" = "push pull_request workflow_dispatch " ] || out="$out the triggers are '$keys', not push, pull_request and one workflow_dispatch;"
  input="$(awk '/^  workflow_dispatch:/ { s = 1; next } s && /^  [^[:space:]]/ { s = 0 } s' <<< "$on" \
    | awk '/^    inputs:[[:space:]]*$/ { i = 1; next } i && /^    [^[:space:]]/ { i = 0 } i' \
    | awk '/^      ahead:[[:space:]]*$/ { a = 1; next } a && /^      [^[:space:]]/ { a = 0 } a')"
  grep -qE '^        type:[[:space:]]*boolean[[:space:]]*$' <<< "$input" || out="$out workflow_dispatch has no boolean input named ahead;"
  grep -qE '^        default:[[:space:]]*false[[:space:]]*$' <<< "$input" || out="$out the ahead input does not default to false;"
  echo "${out:-ok}"
}
# The name is held to the letter, because an expression cannot be evaluated here: empty for every
# run but one started ahead, so a push and a pull request keep the title GitHub gives them, and
# "ahead <branch>" for that one, the words a reader of the run compares with its branch.
AHEAD_RUN_NAME="\${{ format('{0}', inputs.ahead) == 'true' && format('ahead {0}', github.ref_name) || '' }}"
ahead_run_name(){ # ahead_run_name <workflow> -> ok, or why not
  local names n
  names="$(code_of "$1" | sed -n 's/^run-name:[[:space:]]*//p')"
  n="$(grep -c . <<< "$names")"
  [ "$n" -eq 1 ] || { echo "the file has $n top level run-name lines, not one"; return 0; }
  [ "$names" = "$AHEAD_RUN_NAME" ] && echo ok || echo "run-name is: $names"
}
r="$(ahead_input "$REAL")"
check "#4771 a run by hand takes a boolean ahead input, false unless given, on the one workflow_dispatch" "$r"
awk '{ print } /^  pull_request:[[:space:]]*$/ { print "  workflow_call:" }' "$REAL" > "$TMPROOT/ahead-second-trigger.yml"
sed 's/^        type: boolean$/        type: string/' "$REAL" > "$TMPROOT/ahead-not-boolean.yml"
sed 's/^        default: false$/        default: true/' "$REAL" > "$TMPROOT/ahead-default-true.yml"
for fx in "ahead-second-trigger.yml|the triggers are" "ahead-not-boolean.yml|no boolean input" "ahead-default-true.yml|does not default to false"; do
  r="$(ahead_input "$TMPROOT/${fx%|*}")"
  case "$r" in
    *"${fx#*|}"*) check "#4771 ${fx%|*} is refused" ok ;;
    *) check "#4771 ${fx%|*} is refused" "got: $r" ;;
  esac
done
r="$(ahead_run_name "$REAL")"
check "#4771 the run's name is 'ahead <branch>' for a run started ahead and GitHub's own for every other" "$r"
grep -v '^run-name:' "$REAL" > "$TMPROOT/ahead-no-run-name.yml"
sed "s/^run-name:.*$/run-name: ahead \${{ github.ref_name }}/" "$REAL" > "$TMPROOT/ahead-always-named.yml"
for fx in "ahead-no-run-name.yml|0 top level run-name" "ahead-always-named.yml|run-name is:"; do
  r="$(ahead_run_name "$TMPROOT/${fx%|*}")"
  case "$r" in
    *"${fx#*|}"*) check "#4771 ${fx%|*} is refused" ok ;;
    *) check "#4771 ${fx%|*} is refused" "got: $r" ;;
  esac
done

# Each part says which Node ran its suites, in the step that collects what it measured, and hands
# that on beside its timings, so no part uploads one artifact more.
if [ -n "$collect_body" ]; then
  NS="$TMPROOT/node-step"; mkdir -p "$NS/rt" "$NS/bin" "$NS/home/.cache/claude-config/suite-timings"
  [ -x "${CS:-$NS/none}/bin/cp" ] && cp "$CS/bin/cp" "$NS/bin/cp"
  printf '#!/usr/bin/env bash\necho v99.1.2\n' > "$NS/bin/node"; chmod +x "$NS/bin/node"
  touch -t 202001010000 "$NS/rt/before-suites"
  printf 'tests/test-mods.sh\t715\n' > "$NS/home/.cache/claude-config/suite-timings/runner.tsv"
  (cd "$DIR/.." && PATH="$NS/bin:$PATH" RUNNER_TEMP="$NS/rt" HOME="$NS/home" bash -e -o pipefail -c "$collect_body" > "$NS/stdout" 2>&1); ns_rc=$?
  [ "$ns_rc" -eq 0 ] && [ "$(cat "$NS/rt/node-version.txt" 2>/dev/null)" = v99.1.2 ] \
    && check "#4771 each part writes down the Node its suites ran on" ok \
    || check "#4771 each part writes down the Node its suites ran on" "exit $ns_rc, wrote: '$(cat "$NS/rt/node-version.txt" 2>/dev/null)', out: $(tail -2 "$NS/stdout" | tr '\n' ' ')"
else
  check "#4771 each part writes down the Node its suites ran on" "no run body under '$COLLECT_STEP'"
fi
hand="$(step_lines "$REAL" parts "Hand what this part measured to the suite job")"
grep -qF '${{ runner.temp }}/measured.tar' <<< "$hand" && grep -qF '${{ runner.temp }}/node-version.txt' <<< "$hand" \
  && check "#4771 a part hands its Node to the fan in beside what it measured" ok \
  || check "#4771 a part hands its Node to the fan in beside what it measured" "the step is: $(tr '\n' ' ' <<< "$hand")"

# The record step, RUN: what a later run reads back is written from this run's own facts.
RECORD_STEP="Write down the tree this run proved"
rec_body="$(step_run_body "$REAL" suite "$RECORD_STEP")"
rec_lines="$(step_lines "$REAL" suite "$RECORD_STEP")"
miss=""
for want in "AHEAD: \${{ github.event_name == 'workflow_dispatch' && format('{0}', inputs.ahead) == 'true' }}" \
  'REF: ${{ github.ref }}' 'ACTOR: ${{ github.actor }}' 'COUNT: ${{ needs.deal.outputs.count }}'; do
  grep -qF "$want" <<< "$rec_lines" || miss="$miss no $want;"
done
[ -z "$miss" ] \
  && check "#4771 the record step is handed whether the run was started ahead, its ref, who started it and how many parts ran" ok \
  || check "#4771 the record step is handed whether the run was started ahead, its ref, who started it and how many parts ran" "${miss# }"
REC_TREE="1111111111111111111111111111111111111111"; REC_SHA="aaaa000000000000000000000000000000000001"
rec_n=0
record_run(){ # record_run <AHEAD> <part 1's Node> <part 2's Node, or - for a part that handed none> -> the record in rec, the log in rec_out, exit in rec_rc
  rec_n=$((rec_n + 1))
  local d="$TMPROOT/record-step/$rec_n"
  mkdir -p "$d/parts/part-timings-1" "$d/parts/part-timings-2"
  printf '%s\n' "$2" > "$d/parts/part-timings-1/node-version.txt"
  [ "$3" = - ] || printf '%s\n' "$3" > "$d/parts/part-timings-2/node-version.txt"
  (cd "$d" && RUNNER_TEMP="$d" GITHUB_RUN_ID=4242 TREE="$REC_TREE" SHA="$REC_SHA" AHEAD="$1" REF=refs/heads/merge-line/x ACTOR=someone COUNT=2 \
    bash -e -o pipefail -c "$rec_body" > "$d/out" 2>&1); rec_rc=$?
  rec="$(cat "$d/green-tree/tested.txt" 2>/dev/null)"; rec_out="$(cat "$d/out")"
}
record_is(){ # record_is <ahead> <node> -> the record expected, line for line
  printf 'sha=%s\ntree=%s\nrun=4242\nahead=%s\nref=refs/heads/merge-line/x\nactor=someone\nnode=%s' "$REC_SHA" "$REC_TREE" "$1" "$2"
}
if [ -z "$rec_body" ]; then
  check "#4771 the record step was found to run" "no run body under '$RECORD_STEP'"
else
  record_run true v24.1.0 v24.1.0
  [ "$rec_rc" -eq 0 ] && [ "$rec" = "$(record_is true v24.1.0)" ] \
    && check "#4771 a run started ahead records ahead=true, its ref, who started it and its parts' Node" ok \
    || check "#4771 a run started ahead records ahead=true, its ref, who started it and its parts' Node" "exit $rec_rc, record: $(tr '\n' ' ' <<< "$rec")"
  record_run false v24.1.0 v24.1.0
  [ "$rec_rc" -eq 0 ] && [ "$rec" = "$(record_is false v24.1.0)" ] \
    && check "#4771 every other run records ahead=false" ok \
    || check "#4771 every other run records ahead=false" "exit $rec_rc, record: $(tr '\n' ' ' <<< "$rec")"
  record_run "" v24.1.0 v24.1.0
  [ "$rec_rc" -eq 0 ] && [ "$rec" = "$(record_is false v24.1.0)" ] \
    && check "#4771 an ahead value that is not the word true is recorded as false" ok \
    || check "#4771 an ahead value that is not the word true is recorded as false" "exit $rec_rc, record: $(tr '\n' ' ' <<< "$rec")"
  record_run true v24.1.0 v26.0.0
  [ "$rec_rc" -eq 0 ] && [ "$rec" = "$(record_is true "")" ] && grep -q 'Node' <<< "$rec_out" \
    && check "#4771 parts that ran on two Nodes record none, and the log says so" ok \
    || check "#4771 parts that ran on two Nodes record none, and the log says so" "exit $rec_rc, record: $(tr '\n' ' ' <<< "$rec"), log: $(tail -2 <<< "$rec_out" | tr '\n' ' ')"
  record_run true v24.1.0 -
  [ "$rec_rc" -eq 0 ] && [ "$rec" = "$(record_is true "")" ] && grep -q 'Node' <<< "$rec_out" \
    && check "#4771 a part that handed back no Node leaves the record naming none" ok \
    || check "#4771 a part that handed back no Node leaves the record naming none" "exit $rec_rc, record: $(tr '\n' ' ' <<< "$rec"), log: $(tail -2 <<< "$rec_out" | tr '\n' ' ')"
  record_run true "not a version" "not a version"
  [ "$rec_rc" -eq 0 ] && [ "$rec" = "$(record_is true "")" ] \
    && check "#4771 a Node that is not a version is not recorded" ok \
    || check "#4771 a Node that is not a version is not recorded" "exit $rec_rc, record: $(tr '\n' ' ' <<< "$rec")"
fi

# ---------------------------------------------------------------------------
# #3170: a flaky suite's first output is kept as a download.
# ---------------------------------------------------------------------------
# A suite that fails and then passes its recheck still ends red (#245, L293), and run-all-tests keeps
# its first, failing output (#1788). On a runner that copy was in ~/.cache, thrown away with the
# runner, so the FAIL line named a path nobody could open, and the drafts gate's cost readings in it
# (every one the suite took) were lost with it. So the parts job points HOOK_TESTS_FLAKY_OUTPUT at a
# folder of the runner's own and, when the part failed, uploads exactly that folder, kept 14 days.
# A fresh folder per job holds only this run's copies, never one restored from an earlier run.
FLAKY_STEP="Keep the first output of each suite that failed and then passed"
flaky_kept(){ # flaky_kept <workflow> -> ok, or each thing missing
  local out="" suite up dir path days names
  suite="$(step_lines "$1" parts "Every suite of this part")"
  up="$(step_lines "$1" parts "$FLAKY_STEP")"
  [ -n "$suite" ] || { echo "the parts job has no step named 'Every suite of this part'"; return; }
  [ -n "$up" ] || { echo "the parts job has no step named '$FLAKY_STEP'"; return; }
  dir="$(sed -n 's/^[[:space:]]*HOOK_TESTS_FLAKY_OUTPUT:[[:space:]]*//p' <<< "$suite" | sed 's/[[:space:]]*$//')"
  path="$(sed -n 's/^[[:space:]]*path:[[:space:]]*//p' <<< "$up" | sed 's/[[:space:]]*$//')"
  days="$(sed -n 's/^[[:space:]]*retention-days:[[:space:]]*//p' <<< "$up" | sed 's/[[:space:]]*$//')"
  names="$(sed -n 's/^[[:space:]]*name:[[:space:]]*//p' <<< "$up" | sed -n 1p)"
  case "$dir" in '${{ runner.temp }}/'?*) ;; *) out="$out the suites step does not set HOOK_TESTS_FLAKY_OUTPUT to a folder under runner.temp ('$dir');" ;; esac
  [ -n "$dir" ] && [ "$path" = "$dir" ] || out="$out the upload's path ('$path') is not the folder the runner keeps flaky output in ('$dir');"
  grep -q 'uses:[[:space:]]*actions/upload-artifact@' <<< "$up" || out="$out the step does not upload an artifact;"
  grep -qE '^[[:space:]]*if:.*failure\(\)' <<< "$up" || out="$out the upload does not run when the part failed;"
  case "$days" in [1-9]|1[0-4]) ;; *) out="$out its retention-days is '$days', not 1 to 14;" ;; esac
  case "$names" in *'matrix.part'*'github.run_attempt'*) ;; *) out="$out its artifact name ('$names') does not carry the part and the attempt;" ;; esac
  awk -v a="Every suite of this part" -v b="$FLAKY_STEP" '$0 ~ "- name: "a"$" { sa = NR } $0 ~ "- name: "b"$" { sb = NR } END { exit !(sa && sb && sa < sb) }' <<< "$(wf_job_block "$1" parts)" \
    || out="$out the upload comes before the suites run;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
cat > "$TMPROOT/flaky-ok.yml" <<'YML'
jobs:
  parts:
    steps:
      - name: Every suite of this part
        env:
          HOOK_TESTS_FLAKY_OUTPUT: ${{ runner.temp }}/flaky-first-output
        run: bash payload/hooks/run-all-tests.sh
      - name: Keep the first output of each suite that failed and then passed
        if: ${{ failure() && needs.deal.outputs.reused-run == '' }}
        uses: actions/upload-artifact@abc
        with:
          name: flaky-first-output-${{ matrix.part }}-attempt-${{ github.run_attempt }}
          path: ${{ runner.temp }}/flaky-first-output
          retention-days: 14
YML
r="$(flaky_kept "$TMPROOT/flaky-ok.yml")"
[ "$r" = ok ] && check "#3170 a parts job that keeps a flaky suite's first output is accepted" ok \
  || check "#3170 a parts job that keeps a flaky suite's first output is accepted" "$r"
sed '/HOOK_TESTS_FLAKY_OUTPUT/d; /^        env:$/d' "$TMPROOT/flaky-ok.yml" > "$TMPROOT/flaky-cache.yml"
r="$(flaky_kept "$TMPROOT/flaky-cache.yml")"
[ "$r" != ok ] && check "#3170 one that leaves the flaky output in the runner's cache, uploading another folder, is refused" ok \
  || check "#3170 one that leaves the flaky output in the runner's cache, uploading another folder, is refused" "it passed"
sed 's/retention-days: 14/retention-days: 90/' "$TMPROOT/flaky-ok.yml" > "$TMPROOT/flaky-long.yml"
r="$(flaky_kept "$TMPROOT/flaky-long.yml")"
[ "$r" = "its retention-days is '90', not 1 to 14;" ] && check "#3170 one kept 90 days is refused, for that alone" ok \
  || check "#3170 one kept 90 days is refused, for that alone" "got: $r"
sed 's/failure() && //' "$TMPROOT/flaky-ok.yml" > "$TMPROOT/flaky-green.yml"
r="$(flaky_kept "$TMPROOT/flaky-green.yml")"
[ "$r" = "the upload does not run when the part failed;" ] && check "#3170 one that uploads only from a passing part, when no suite can have flaked, is refused" ok \
  || check "#3170 one that uploads only from a passing part, when no suite can have flaked, is refused" "got: $r"
r="$(flaky_kept "$REAL")"
[ "$r" = ok ] && check "#3170 the real parts job keeps a flaky suite's first output as a download for 14 days at most" ok \
  || check "#3170 the real parts job keeps a flaky suite's first output as a download for 14 days at most" "$r"

# ---------------------------------------------------------------------------
# #3981: the account limits app is built and its Swift tests run on a Mac runner, for the pull
# requests that can break them and for no others.
# ---------------------------------------------------------------------------
# tests.yml runs on Linux, where tests/test-account-limits-app.sh can only name the Swift tests
# unmeasured, so this workflow is the one place GitHub runs them. block-red-merge.sh and
# merge-when-ready.sh wait for every check a pull request HAS and for none by name, so a workflow
# its paths alone start gates exactly the pull requests that touch them. Any trigger besides
# pull_request would put its runs on commits no merge reads them for.
APPWF="$WORKFLOWS/account-limits-app.yml"
APP_STEP="The Swift tests, run and counted"
app_triggers="$(code_of "$APPWF" 2>/dev/null | awk '/^on:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s')"
r="$(sed -n 's/^  \([A-Za-z_]*\):.*$/\1/p' <<< "$app_triggers" | sort | tr '\n' ' ')"
[ "$r" = "pull_request " ] \
  && check "#3981 the app workflow runs on pull requests and on nothing else" ok \
  || check "#3981 the app workflow runs on pull requests and on nothing else" "its triggers are: '$r'"
# What starts it: the app, the helper the app starts, the fixtures its Swift tests decode, the
# design score capture its tests compile from the design rounds skill, the two suites it runs, and
# itself. A path left out is a change that can break the Swift tests with no run to say so, and a
# skipped job reads as a passing one.
app_paths="$(sed -n "s/^      - '\\(.*\\)'[[:space:]]*\$/\\1/p" <<< "$app_triggers" | sort)"
want_paths="$(printf '%s\n' '.github/workflows/account-limits-app.yml' 'apps/account-limits/**' 'payload/mods/account-room/**' \
  'payload/skills/design-rounds/score/swiftui/DesignScoreTests/DesignScoreCapture.swift' \
  'tests/fixtures/account-limits-board/**' 'tests/test-account-limits-app-scan.sh' 'tests/test-account-limits-app.sh' | sort)"
[ "$app_paths" = "$want_paths" ] \
  && check "#3981 the app workflow starts on the app, its helper, its fixtures, the capture its tests compile, its two suites and itself" ok \
  || check "#3981 the app workflow starts on the app, its helper, its fixtures, the capture its tests compile, its two suites and itself" "its paths are: $(tr '\n' ' ' <<< "$app_paths")"
# A source the project compiles from outside the app's folder changes the app's tests as surely as
# one inside it, so each such source is held to the filter by what the project itself names.
# An entry of the filter covers a source as GitHub reads the entry: ** is any run of characters, *
# any run inside one folder's name, ? one character of it. Each row below is the check it belongs
# to, whether the entries should cover the path, the path, and the entries with a space between
# them. The first rows are made up, to hold the matching itself; a row is then added for each
# source the project names, against the workflow's own entries. The shell matches them itself: a
# path handed to a function reads, to the design round guard, as a file that function may write.
outside_sources="$(sed -n 's|.*path = "\.\./\.\./\([^"]*\)";.*|\1|p' "$DIR/../apps/account-limits/AccountLimits.xcodeproj/project.pbxproj" 2>/dev/null | sort -u)"
cover_rows="glob yes top/mid/low/leaf.txt top/mid/low/leaf.txt
glob yes top/mid/low/leaf.txt other/x/** top/mid/**
glob yes top/mid/low/leaf.txt top/*/low/*.txt
glob yes top/mid/low/leaf.txt top/mid/low/lea?.txt
glob no top/mid/low/leaf.txt top/*
glob no top/mid/low/leaf.txt other/x/** top/else/**
glob no top/mid/low/leafXtxt top/mid/low/leaf.txt"
while IFS= read -r outside; do
  [ -z "$outside" ] || cover_rows="$cover_rows
source yes $outside $(tr '\n' ' ' <<< "$app_paths")"
done <<< "$outside_sources"
glob_bad="" unfiltered=""
cover_dot='\.' cover_plus='\+' cover_name='[^/]' cover_any="$(printf '\001')"
while read -r cover_kind cover_want cover_path cover_entries; do
  IFS=' ' read -r -a cover_list <<< "$cover_entries"
  covered=no
  for cover_entry in "${cover_list[@]}"; do
    cover_re=${cover_entry//./$cover_dot}
    cover_re=${cover_re//+/$cover_plus}
    cover_re=${cover_re//\*\*/$cover_any}
    cover_re=${cover_re//\*/$cover_name*}
    cover_re=${cover_re//\?/$cover_name}
    cover_re=${cover_re//$cover_any/.*}
    [[ "$cover_path" =~ ^${cover_re}$ ]] && covered=yes
  done
  [ "$covered" = "$cover_want" ] && continue
  case "$cover_kind" in
    glob) glob_bad="$glob_bad the entries '$cover_entries' read as covering $cover_path: $covered, and it should be $cover_want;" ;;
    source) unfiltered="$unfiltered $cover_path" ;;
  esac
done <<< "$cover_rows"
check "#5278 a path filter entry covers a path as GitHub reads it: by name, by **, by * and by ?, and no further" "${glob_bad:-ok}"
[ -n "$outside_sources" ] && [ -z "$unfiltered" ] \
  && check "#5278 every source the app's project compiles from outside its folder starts the app workflow" ok \
  || check "#5278 every source the app's project compiles from outside its folder starts the app workflow" "the project names '$(tr '\n' ' ' <<< "$outside_sources")', and the filter lacks:${unfiltered:- (the project named none)}"
# The fixtures entry is held to what the app's own sources name, in both directions, so a second
# fixtures folder the Swift tests come to read cannot stay out of the filter.
named_fixtures="$(grep -rhoE 'tests/fixtures/[A-Za-z0-9_-]+' "$DIR/../apps/account-limits" 2>/dev/null | sort -u)"
filter_fixtures="$(sed -n 's|^\(tests/fixtures/[A-Za-z0-9_-]*\)/\*\*$|\1|p' <<< "$app_paths" | sort -u)"
[ -n "$named_fixtures" ] && [ "$named_fixtures" = "$filter_fixtures" ] \
  && check "#3981 the fixtures the app's sources name are the fixtures that start the app workflow" ok \
  || check "#3981 the fixtures the app's sources name are the fixtures that start the app workflow" "the sources name '$(tr '\n' ' ' <<< "$named_fixtures")', the filter '$(tr '\n' ' ' <<< "$filter_fixtures")'"

# The step that judges the Swift tests, RUN with each thing the suite can say. On a Mac runner the
# suite leaving them unmeasured, or printing no count of them, is a failure of the job: a green
# there would say the tests passed when none ran.
app_body="$(step_run_body "$APPWF" app "$APP_STEP" 2>/dev/null)"
if [ -z "$app_body" ]; then
  check "#3981 the step that judges the Swift tests was found to run" "no run body under '$APP_STEP' in ${APPWF##*/}"
else
  AS="$TMPROOT/app-step"; mkdir -p "$AS/tests" "$AS/rt"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$STUB_SAYS"\nexit "$STUB_RC"\n' > "$AS/tests/test-account-limits-app.sh"
  app_step(){ # app_step <what the suite prints> <the suite's exit code> -> sets app_out and app_rc
    app_out="$(cd "$AS" && STUB_SAYS="$1" STUB_RC="$2" RUNNER_TEMP="$AS/rt" bash -e -c "$app_body" 2>&1)"; app_rc=$?
  }
  app_step "$(printf 'Swift tests: 55 passed, 0 failed\nSUITE-RESULT passed=9 failed=0')" 0
  { [ "$app_rc" -eq 0 ] && grep -q '^Swift tests: 55 passed, 0 failed$' <<< "$app_out"; } \
    && check "#3981 the step is green when the suite passed and counted its Swift tests, and shows what it said" ok \
    || check "#3981 the step is green when the suite passed and counted its Swift tests, and shows what it said" "rc=$app_rc: $(tail -3 <<< "$app_out" | tr '\n' ' ')"
  app_step "$(printf 'SUITE-PART-UNMEASURED the Swift tests: there is no working Xcode at /nowhere\nSUITE-RESULT passed=2 failed=0')" 0
  { [ "$app_rc" -ne 0 ] && grep -q 'left the Swift tests unmeasured' <<< "$app_out"; } \
    && check "#3981 the step is red when the suite left the Swift tests unmeasured, though the suite itself passed" ok \
    || check "#3981 the step is red when the suite left the Swift tests unmeasured, though the suite itself passed" "rc=$app_rc: $(tail -3 <<< "$app_out" | tr '\n' ' ')"
  app_step "$(printf 'SUITE-DEADLINE-UNMEASURED stopped at its 1200s wall clock\n')" 0
  { [ "$app_rc" -ne 0 ] && grep -q 'left the Swift tests unmeasured' <<< "$app_out"; } \
    && check "#3981 the step is red when the suite was stopped at its wall clock as unmeasured" ok \
    || check "#3981 the step is red when the suite was stopped at its wall clock as unmeasured" "rc=$app_rc: $(tail -3 <<< "$app_out" | tr '\n' ' ')"
  app_step "SUITE-RESULT passed=2 failed=0" 0
  { [ "$app_rc" -ne 0 ] && grep -q 'no count of the Swift tests' <<< "$app_out"; } \
    && check "#3981 the step is red when the suite passed but printed no count of the Swift tests" ok \
    || check "#3981 the step is red when the suite passed but printed no count of the Swift tests" "rc=$app_rc: $(tail -3 <<< "$app_out" | tr '\n' ' ')"
  app_step "$(printf 'FAIL: no Swift test failed\nSwift tests: 54 passed, 1 failed\nSUITE-RESULT passed=8 failed=1')" 1
  { [ "$app_rc" -ne 0 ] && grep -q '^Swift tests: 54 passed, 1 failed$' <<< "$app_out"; } \
    && check "#3981 the step is red when the suite failed, and still shows what it said" ok \
    || check "#3981 the step is red when the suite failed, and still shows what it said" "rc=$app_rc: $(tail -3 <<< "$app_out" | tr '\n' ' ')"
fi
# The count line the step looks for is the one the suite prints, read from the suite itself, so a
# reworded line there fails here on any machine and not only on the Mac runner.
grep -qF 'echo "Swift tests: $passed passed, $failed failed"' "$DIR/test-account-limits-app.sh" \
  && check "#3981 the app suite prints the count line the step reads" ok \
  || check "#3981 the app suite prints the count line the step reads" "tests/test-account-limits-app.sh no longer echoes 'Swift tests: N passed, N failed'"
# A build that fails on the runner is read only from what the suite prints, so a failed xcodebuild
# must show its errors even when the result bundle holds counts that are all zero, as it does when
# the test bundle never compiled. The app suite runs here against stand ins for uname, xcodebuild and
# xcrun that start nothing. The stub's log is longer than the tail the suite prints, so its error
# line is seen once, from the distinct list, and its last line from the log's end.
SB="$TMPROOT/app-suite-stubs"; mkdir -p "$SB"
printf '#!/usr/bin/env bash\necho Darwin\n' > "$SB/uname"
cat > "$SB/xcodebuild" <<'STUB'
#!/usr/bin/env bash
case " $* " in
  *" -version "*) echo "Xcode 0.0"; exit 0 ;;
  *" -configuration Debug "*)
    printf '    PRODUCT_BUNDLE_IDENTIFIER = stub.app.debug\n    ACCOUNT_LIMITS_RUNS_LOOKUPS = NO\n'; exit 0 ;;
  *" -configuration Release "*)
    printf '    PRODUCT_BUNDLE_IDENTIFIER = stub.app\n    ACCOUNT_LIMITS_RUNS_LOOKUPS = YES\n'; exit 0 ;;
  *" test "*)
    printf 'Stub.swift:3:9: error: the stub test bundle did not compile\nStub.swift:3:9: error: the stub test bundle did not compile\n'
    for i in $(seq 1 25); do echo "stub log line $i"; done
    echo "The stub log ends here"; exit 65 ;;
esac
exit 1
STUB
cat > "$SB/xcrun" <<'STUB'
#!/usr/bin/env bash
echo '{"failedTests":0,"finishTime":1,"passedTests":0,"result":"Failed"}'
STUB
chmod +x "$SB/uname" "$SB/xcodebuild" "$SB/xcrun"
suite_out="$(PATH="$SB:$PATH" ACCOUNT_LIMITS_DERIVED_DATA="$TMPROOT/app-suite-dd" bash "$DIR/test-account-limits-app.sh" 2>&1)"; suite_rc=$?
{ [ "$suite_rc" -ne 0 ] && [ "$(grep -c 'error: the stub test bundle did not compile' <<< "$suite_out")" = 1 ] \
    && grep -q '^The stub log ends here$' <<< "$suite_out"; } \
  && check "#4165 the app suite prints a failed build's distinct errors and the log's end, though the bundle counted zero" ok \
  || check "#4165 the app suite prints a failed build's distinct errors and the log's end, though the bundle counted zero" "rc=$suite_rc: $(tail -6 <<< "$suite_out" | tr '\n' ' ')"
app_job="$(wf_job_block "$APPWF" app 2>/dev/null)"
grep -qE -- '-configuration Release .*CODE_SIGNING_ALLOWED=NO build|CODE_SIGNING_ALLOWED=NO .*-configuration Release' <<< "$(tr '\n' ' ' <<< "$app_job")" \
  && check "#3981 the job builds the app in Release with signing off" ok \
  || check "#3981 the job builds the app in Release with signing off" "no Release build with CODE_SIGNING_ALLOWED=NO in the app job"
# The step is cut off later than the suite stops itself, so the suite's own message, which says
# where it hung, is the one that reaches the log. The suite's limit is read from where it is set.
app_step_min="$(step_lines "$APPWF" app "$APP_STEP" 2>/dev/null | sed -n 's/^[[:space:]]*timeout-minutes:[[:space:]]*\([0-9][0-9]*\)[[:space:]]*$/\1/p' | sed -n 1p)"
suite_wall="$(sed -n 's/^SUITE_WALL_DEFAULT=\([0-9][0-9]*\)$/\1/p' "$DIR/../payload/hooks/lib/suite-deadline.sh")"
{ [ -n "$app_step_min" ] && [ -n "$suite_wall" ] && [ $((app_step_min * 60)) -gt "$suite_wall" ]; } \
  && check "#3981 the step that runs the Swift tests outlasts the suite's own wall clock" ok \
  || check "#3981 the step that runs the Swift tests outlasts the suite's own wall clock" "the step's limit is '${app_step_min}' minutes and the suite's wall clock '${suite_wall}' seconds"
grep -qF 'bash tests/test-account-limits-app-scan.sh' <<< "$app_job" \
  && check "#3981 the job runs the scan of the app folder too" ok \
  || check "#3981 the job runs the scan of the app folder too" "the app job does not run tests/test-account-limits-app-scan.sh"
# The Xcode is named by its version for the reason the image is: the image's default Xcode moves on
# a date GitHub chooses, and a compiler that changed underneath is a red with no commit to blame.
grep -qE '^[[:space:]]+DEVELOPER_DIR:[[:space:]]*/Applications/Xcode_[0-9][0-9.]*\.app/Contents/Developer[[:space:]]*$' <<< "$app_job" \
  && check "#3981 the job names its Xcode by version, never the image's default" ok \
  || check "#3981 the job names its Xcode by version, never the image's default" "no DEVELOPER_DIR naming /Applications/Xcode_<version>.app in the app job"

# ---------------------------------------------------------------------------
# #4173: a pull request whose commits credit Claude as an author is red, wherever they were made.
# ---------------------------------------------------------------------------
# One step of the deal job, the one job that runs in full on every pull request run: the parts and
# the fan in skip their work when the tree already passed, and a tree says nothing about what its
# commits' messages hold. So the step's only condition is the event, and it can fail the job.
CREDIT_STEP="No commit of this pull request credits Claude as an author"
credit_wiring(){ # credit_wiring <workflow> -> ok, or each thing wrong
  local out="" s
  s="$(step_lines "$1" deal "$CREDIT_STEP")"
  [ -n "$s" ] || { echo "no deal step named '$CREDIT_STEP';"; return; }
  { [ "$(grep -cE '^[[:space:]]*if:' <<< "$s")" -eq 1 ] && grep -qE "^[[:space:]]*if:[[:space:]]*github\.event_name == 'pull_request'[[:space:]]*$" <<< "$s"; } \
    || out="$out the step's condition is not the pull request event alone, so some pull request run would go unread;"
  grep -qE '^[[:space:]]*continue-on-error:' <<< "$s" && out="$out the step can fail without failing its job;"
  grep -qE '^[[:space:]]*bash tools/ci-commit-credit\.sh ' <<< "$s" || out="$out the step does not run tools/ci-commit-credit.sh;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
r="$(credit_wiring "$REAL")"
[ "$r" = ok ] \
  && check "#4173 the deal job reads every pull request run's commits for credit to Claude, a run standing on an earlier green tree included" ok \
  || check "#4173 the deal job reads every pull request run's commits for credit to Claude, a run standing on an earlier green tree included" "$r"
# The controls: the step gone, the step skipped on a reuse, and the step unable to fail its job.
awk -v drop="$CREDIT_STEP" '/^      - / { s = 0 } /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); s = (l == drop) } !s' "$REAL" > "$TMPROOT/no-credit-step.yml"
r="$(credit_wiring "$TMPROOT/no-credit-step.yml")"
case "$r" in
  "no deal step named"*) check "#4173 a workflow without the credit step is refused, naming it" ok ;;
  *) check "#4173 a workflow without the credit step is refused, naming it" "got: $r" ;;
esac
awk -v at="$CREDIT_STEP" '
  /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); s = (l == at) }
  s && /^        if:/ { sub(/[[:space:]]*$/, ""); $0 = $0 " && steps.reuse.outputs.reused-run == \047\047" }
  { print }' "$REAL" > "$TMPROOT/credit-skipped-on-reuse.yml"
r="$(credit_wiring "$TMPROOT/credit-skipped-on-reuse.yml")"
case "$r" in
  *"not the pull request event alone"*) check "#4173 a credit step skipped on a reused tree is refused" ok ;;
  *) check "#4173 a credit step skipped on a reused tree is refused" "got: $r" ;;
esac
awk -v at="$CREDIT_STEP" '
  { print }
  /^      - name:/ { l = $0; sub(/^      - name:[[:space:]]*/, "", l); if (l == at) print "        continue-on-error: true" }' "$REAL" > "$TMPROOT/credit-cannot-fail.yml"
r="$(credit_wiring "$TMPROOT/credit-cannot-fail.yml")"
case "$r" in
  *"can fail without failing its job"*) check "#4173 a credit step that cannot fail its job is refused" ok ;;
  *) check "#4173 a credit step that cannot fail its job is refused" "got: $r" ;;
esac

# The step's own script, as a pull request run runs it: in a checkout one commit deep of GitHub's
# merge of the pull request into its base, fetched from a repository standing for GitHub, with the
# real tool. The base holds an old credited commit, which is main's and never the pull request's.
credit_body="$(step_run_body "$REAL" deal "$CREDIT_STEP")"
CREDIT_TOOL="$DIR/../tools/ci-commit-credit.sh"
CW="Clau""de"; CT="Co-authored""-by"
cr_git(){ GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=Dan GIT_AUTHOR_EMAIL=dan@example.invalid GIT_COMMITTER_NAME=Dan GIT_COMMITTER_EMAIL=dan@example.invalid git "$@"; }
CO="$TMPROOT/credit-origin"; mkdir -p "$CO"
cr_git -C "$CO" init -q -b main
cr_git -C "$CO" config uploadpack.allowFilter true
cr_git -C "$CO" config uploadpack.allowAnySHA1InWant true
cr_git -C "$CO" commit -q --allow-empty -m "Start"
cr_git -C "$CO" commit -q --allow-empty -m "Old, on main before the rule"$'\n\n'"$CT: $CW <old@example.invalid>"
credit_old="$(cr_git -C "$CO" rev-parse HEAD)"
cr_git -C "$CO" branch clean; cr_git -C "$CO" branch credited; cr_git -C "$CO" branch lone
cr_git -C "$CO" commit -q --allow-empty -m "Main moves on"
# credit_pull <branch> <number> <message of its second commit>: two commits on the branch, then the
# merge GitHub would make of it into main, under the ref GitHub keeps it at.
credit_pull(){
  cr_git -C "$CO" checkout -q "$1"
  cr_git -C "$CO" commit -q --allow-empty -m "First of $1"$'\n\n'"$CW-Session: https://example.invalid/code/session_1"
  cr_git -C "$CO" commit -q --allow-empty -m "$3"
  cr_git -C "$CO" checkout -q --detach main
  cr_git -C "$CO" merge -q --no-ff -m "Merge $1 into main" "$1"
  cr_git -C "$CO" update-ref "refs/pull/$2/merge" HEAD
}
credit_pull clean 1 "Second of clean"
credit_pull credited 2 "Second of credited"$'\n\n'"$CT: $CW <new@example.invalid>"
credit_new="$(cr_git -C "$CO" rev-parse credited)"
# credit_run <name> <ref to check out, one commit deep>: sets credit_out and credit_rc.
credit_run(){
  local c="$TMPROOT/credit-$1"
  mkdir -p "$c/tools" && cp "$CREDIT_TOOL" "$c/tools/" 2>/dev/null
  cr_git -C "$c" init -q
  cr_git -C "$c" remote add origin "file://$CO"
  cr_git -C "$c" fetch -q --no-tags --depth=1 origin "$2" && cr_git -C "$c" checkout -q --detach FETCH_HEAD
  credit_out="$(cd "$c" && GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GITHUB_ACTIONS="" bash -e -c "$credit_body" 2>&1)"; credit_rc=$?
}
if [ -z "$credit_body" ]; then
  check "#4173 the credit step was found to run" "no run body under '$CREDIT_STEP'"
else
  credit_run clean refs/pull/1/merge
  [ "$credit_rc" -eq 0 ] && grep -q '2 commit(s)' <<< "$credit_out" \
    && check "#4173 from a checkout one commit deep the step reads the pull request's two commits, and a session line passes" ok \
    || check "#4173 from a checkout one commit deep the step reads the pull request's two commits, and a session line passes" "exit $credit_rc: $credit_out"
  credit_run credited refs/pull/2/merge
  if [ "$credit_rc" -ne 0 ] && grep -qF "commit ${credit_new:0:12} " <<< "$credit_out" && grep -qF "$CT: $CW <new@example.invalid>" <<< "$credit_out" && ! grep -qF "${credit_old:0:12}" <<< "$credit_out"; then
    check "#4173 a pull request with a credited commit fails the step, naming that commit and line and not main's old one" ok
  else
    check "#4173 a pull request with a credited commit fails the step, naming that commit and line and not main's old one" "exit $credit_rc: $credit_out"
  fi
  # A checkout that is no merge of two parents names no pull request's commits, and is never a pass.
  credit_run lone refs/heads/lone
  [ "$credit_rc" -ne 0 ] && grep -qi 'nothing was checked' <<< "$credit_out" \
    && check "#4173 a checkout that is not a pull request's merge fails the step, saying nothing was checked" ok \
    || check "#4173 a checkout that is not a pull request's merge fails the step, saying nothing was checked" "exit $credit_rc: $credit_out"
fi

# ---------------------------------------------------------------------------
# #4987: every suite runs each night with the clock moved, one way a night.
# ---------------------------------------------------------------------------
# A test that passes only while the real date stays near a date it pinned turns main red with no
# commit to blame once the date moves (#4985). shifted-clock.yml deals every suite into parts with the
# runner's own deal, as the pull request checks do, and runs them through tools/shifted-clock.sh with
# the clock a year ahead on one night and a day behind on the next (L497), so such a test fails
# within two nights of merging. Each rule below is what keeps that true, and each is seen to fail on
# a fixture that breaks it.
SHIFTED="$WORKFLOWS/shifted-clock.yml"
# How much slower every suite runs under the preload, measured on 2026-12-11 in a Linux VM: the
# heaviest 28 suites took 33 minutes a year ahead against 17 at the real clock.
SHIFT_SLOWDOWN=2
wf_number(){ # wf_number <lines> <name> -> the whole number a `name: N` line sets, or nothing
  grep -E "^[[:space:]]*$2:[[:space:]]*'?[0-9]+'?[[:space:]]*\$" <<< "$1" | grep -oE '[0-9]+' | sed -n 1p
}
group_for(){
  python3 -I -c '
import re, sys
line, event, ref, run_id, suites = sys.argv[1:6]
values = {"github.event_name": event, "github.ref": ref, "github.run_id": run_id, "inputs.suites": suites}
def result(match):
    said = re.sub(r"\b(?:github|inputs)\.[a-z_]+", lambda name: repr(values[name.group(0)]), match.group(1))
    return str(eval(said.replace("&&", " and ").replace("||", " or ").strip(), {"__builtins__": {}}))
print(re.sub(r"\$\{\{(.*?)\}\}", result, line))
' "$@" 2>/dev/null
}
shifted_clock_rules(){ # shifted_clock_rules <workflow> <tests.yml> -> "<rule>\t<ok, or why not>" per rule
  local code deal parts triggers missing="" line first secs cap mins scale wall wall_default st stall rst rstall o
  local sc_copy_suffix="\${{ matrix.copy > 1 && format('-copy-{0}', matrix.copy) || '' }}"
  code="$(code_of "$1")"
  deal="$(wf_job_block "$1" deal)"
  parts="$(wf_job_block "$1" parts)"
  # Every suite on a schedule and by hand only, so the night's run can only ever report, never hold a
  # merge. A pull request that changes this file or the tool runs the probe job alone: GitHub's own
  # runner image is the one place the shift can be measured before the change merges.
  local probe prpaths g c
  probe="$(wf_job_block "$1" probe)"
  triggers="$(awk '/^on:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s && /^  [a-z_]+:/ { sub(/^  /, ""); sub(/:.*/, ""); print }' <<< "$code" | sort | tr '\n' ' ')"
  prpaths="$(awk '/^on:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s && /^  pull_request:/ { p = 1; next } s && /^  [a-z_]+:/ { p = 0 } s && p && /^[[:space:]]+- / { sub(/^[[:space:]]+- /, ""); gsub(/'"'"'/, ""); print }' <<< "$code" | sort | tr '\n' ' ')"
  if [ "$triggers" = "pull_request schedule workflow_dispatch " ] && [[ "$code" =~ cron:[[:space:]]*\' ]] \
     && [ "$prpaths" = ".github/workflows/shifted-clock.yml tools/shifted-clock.sh " ] \
     && grep -qF "if: github.event_name != 'pull_request'" <<< "$deal"; then
    printf '#4987 every suite runs on a schedule and by hand, and a pull request changing the run gets the probe alone\tok\n'
  else
    printf '#4987 every suite runs on a schedule and by hand, and a pull request changing the run gets the probe alone\ttriggers [%s], pull request paths [%s], or the deal is not kept off a pull request\n' "$triggers" "$prpaths"
  fi
  # The probe, each way, on the runner image the night runs on, then the two suites the issue named.
  if grep -qF "if: github.event_name == 'pull_request'" <<< "$probe" \
     && grep -qF "direction: ['a year ahead', 'a day behind']" <<< "$probe" \
     && grep -qF 'bash tools/shifted-clock.sh direction "$(date -u +%s)" "$DIRECTION" >> "$GITHUB_OUTPUT"' <<< "$probe" \
     && grep -qF 'DIRECTION: ${{ matrix.direction }}' <<< "$probe" \
     && grep -qF 'bash tools/shifted-clock.sh build "$RUNNER_TEMP/libfaketime"' <<< "$probe" \
     && grep -qF 'CLOCK_SHIFT: ${{ steps.direction.outputs.faketime }}' <<< "$probe" \
     && grep -qF 'CLOCK_SHIFT_SECONDS: ${{ steps.direction.outputs.seconds }}' <<< "$probe" \
     && grep -qF 'bash tools/shifted-clock.sh suites payload/hooks/test-lesson-fanout.sh payload/hooks/test-gh-allowance-checkpoint.sh' <<< "$probe"; then
    printf '#4987 a pull request changing the run proves the shift on the runner both ways, and runs the named suites at it\tok\n'
  else
    printf '#4987 a pull request changing the run proves the shift on the runner both ways, and runs the named suites at it\tthe probe job, a direction, its build, its shift or its suites are missing\n'
  fi
  g="$(sed -n 's/^[[:space:]]*group:[[:space:]]*//p' <<< "$code")"
  c="$(sed -n 's/^[[:space:]]*cancel-in-progress:[[:space:]]*//p' <<< "$code")"
  local night hand named_a named_b probe_group
  night="$(group_for "$g" schedule refs/heads/main 10 '')"
  hand="$(group_for "$g" workflow_dispatch refs/heads/main 11 '')"
  named_a="$(group_for "$g" workflow_dispatch refs/heads/b 12 'tests/test-a.sh')"
  named_b="$(group_for "$g" workflow_dispatch refs/heads/b 13 'tests/test-a.sh')"
  probe_group="$(group_for "$g" pull_request refs/pull/7/merge 14 '')"
  [ -n "$night" ] && [ "$hand" = "$night" ] && [ -n "$named_a" ] && [ "$named_a" != "$night" ] \
    && [ -n "$named_b" ] && [ "$named_b" != "$night" ] && [ "$named_a" != "$named_b" ] \
    && [ -n "$probe_group" ] && [ "$probe_group" != "$night" ] \
    && printf '#5699 only whole runs share the night'"'"'s group, so a run of named suites cancels no night that is waiting\tok\n' \
    || printf '#5699 only whole runs share the night'"'"'s group, so a run of named suites cancels no night that is waiting\tthe schedule is in [%s], a whole run by hand in [%s], two runs of named suites in [%s] and [%s], a probe in [%s]\n' "$night" "$hand" "$named_a" "$named_b" "$probe_group"
  grep -qF '"$GITHUB_STEP_SUMMARY"' <<< "$deal" && ! grep -F '"$GITHUB_STEP_SUMMARY"' <<< "$deal" | grep -i 'every suite' > /dev/null \
    && printf '#5699 the summary claims no more suites than a run of named suites runs\tok\n' \
    || printf '#5699 the summary claims no more suites than a run of named suites runs\tthe deal writes no summary, or says every suite runs\n'
  [[ "$g" == *"github.event_name == 'pull_request' && github.ref ||"* ]] && [[ "$c" == *"github.event_name == 'pull_request' && github.ref != 'refs/heads/main'"* ]] \
    && printf '#4987 a probe never waits behind a night'"'"'s run and never cancels one\tok\n' \
    || printf '#4987 a probe never waits behind a night'"'"'s run and never cancels one\tthe group is [%s] and cancel-in-progress [%s]\n' "$g" "$c"
  # One way a night, chosen by the tool from the date (or by hand), and every part runs that one.
  grep -qF 'bash tools/shifted-clock.sh direction "$(date -u +%s)" "$DIRECTION" > "$RUNNER_TEMP/direction"' <<< "$deal" \
    && grep -qF 'cat "$RUNNER_TEMP/direction" >> "$GITHUB_OUTPUT"' <<< "$deal" \
    && grep -qF 'DIRECTION: ${{ inputs.direction }}' <<< "$deal" \
    && grep -qF 'CLOCK_SHIFT: ${{ needs.deal.outputs.faketime }}' <<< "$parts" \
    && grep -qF 'CLOCK_SHIFT_SECONDS: ${{ needs.deal.outputs.seconds }}' <<< "$parts" \
    && printf '#4987 the tool chooses the night'"'"'s direction from the date, and every part runs it\tok\n' \
    || printf '#4987 the tool chooses the night'"'"'s direction from the date, and every part runs it\tthe direction step, its input or a part'"'"'s shift settings are missing\n'
  o="$(awk '/^on:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s' <<< "$code")"
  for line in 'by the date' 'a year ahead' 'a day behind'; do
    grep -qE "^[[:space:]]*- '?$line'?[[:space:]]*\$" <<< "$o" || missing="$missing [$line]"
  done
  [ -z "$missing" ] \
    && printf '#4987 run by hand it offers each direction the tool accepts\tok\n' \
    || printf '#4987 run by hand it offers each direction the tool accepts\tmissing:%s\n' "$missing"
  missing=""
  # The runner's own deal, with parts small enough to finish well inside their job at the slowdown.
  secs="$(wf_number "$deal" HOOK_TESTS_DEAL_PART_SECONDS)"; cap="$(wf_number "$deal" HOOK_TESTS_DEAL_MAX_PARTS)"
  mins="$(wf_number "$parts" timeout-minutes)"
  if ! grep -qF 'bash tools/shifted-clock.sh deal "$RUNNER_TEMP/deal.tsv"' <<< "$deal" || [ -z "$secs" ] || [ -z "$cap" ] || [ -z "$mins" ]; then
    printf '#4987 the parts are dealt small enough to fill at most half their job at the measured slowdown\tthe deal, its part seconds, its cap or the parts'"'"' timeout is missing\n'
  elif [ "$cap" -gt 20 ] || [ $(( SHIFT_SLOWDOWN * secs * 2 )) -gt $(( mins * 60 )) ]; then
    printf '#4987 the parts are dealt small enough to fill at most half their job at the measured slowdown\t%ss a part at %sx is over half of %s minutes, or the cap of %s is over 20 jobs\n' "$secs" "$SHIFT_SLOWDOWN" "$mins" "$cap"
  else
    printf '#4987 the parts are dealt small enough to fill at most half their job at the measured slowdown\tok\n'
  fi
  grep -qE '^[[:space:]]*fail-fast:[[:space:]]*false[[:space:]]*$' <<< "$parts" \
    && grep -qF 'part: ${{ fromJSON(needs.deal.outputs.parts) }}' <<< "$parts" \
    && grep -qF 'HOOK_TESTS_PART: ${{ matrix.part }}' <<< "$parts" \
    && grep -qF 'HOOK_TESTS_PARTS: ${{ needs.deal.outputs.count }}' <<< "$parts" \
    && grep -qF 'printf '"'"'%s\n'"'"' "$DEALT" > "$HOOK_TESTS_DEALT"' <<< "$parts" \
    && printf '#4987 each part runs its own share of the deal, and one failing never cancels another\tok\n' \
    || printf '#4987 each part runs its own share of the deal, and one failing never cancels another\tthe matrix, fail-fast: false or the part settings are missing\n'
  first="$(printf '%s\n' "$parts" | awk '/^[[:space:]]*steps:[[:space:]]*$/ && !s { s = 1; next } s && /^[[:space:]]*- / { k++ } s && k == 1 { print }')"
  [[ "$first" =~ HOOK_TESTS_JOB_STARTED=\$\(date\ \+%s\).*GITHUB_ENV ]] \
    && printf '#4987 a part'"'"'s first step records when the job started, for the runner deadline\tok\n' \
    || printf '#4987 a part'"'"'s first step records when the job started, for the runner deadline\tthe first step does not\n'
  grep -qF 'bash tools/shifted-clock.sh build "$RUNNER_TEMP/libfaketime"' <<< "$parts" \
    && grep -qF 'bash tools/shifted-clock.sh run' <<< "$parts" \
    && printf '#4987 each part builds the pinned libfaketime and runs its suites through tools/shifted-clock.sh\tok\n' \
    || printf '#4987 each part builds the pinned libfaketime and runs its suites through tools/shifted-clock.sh\tthe build or the run is missing\n'
  # The whole history, as tests.yml's parts check out: the drafts gate's cost cases are held to a share
  # over the gate at a reference commit, run in the same job, so under the preload both readings pay
  # its cost; shallow, that commit is missing and they fall back to fixed limits the preload's cost
  # alone pushes past.
  local parts_checkout
  parts_checkout="$(grep -A2 'uses: actions/checkout@' <<< "$parts")"
  grep -qE '^[[:space:]]*fetch-depth: 0[[:space:]]*$' <<< "$parts_checkout" \
    && printf '#4987 each part checks out the whole history, as tests.yml'"'"'s parts do\tok\n' \
    || printf '#4987 each part checks out the whole history, as tests.yml'"'"'s parts do\tits checkout has no fetch-depth: 0 under it\n'
  # AppArmor lets the programs it confines map libraries only from the system's folders, so a preload
  # left in the workspace is refused in them, and the loader's refusal lands in suites' output.
  grep -qF 'sudo bash tools/shifted-clock.sh place "$lib" /usr/lib/shifted-clock' <<< "$probe" \
    && grep -qF 'sudo bash tools/shifted-clock.sh place "$lib" /usr/lib/shifted-clock' <<< "$parts" \
    && printf '#4987 the probe and each part places the preload under /usr/lib, where AppArmor lets confined programs load it\tok\n' \
    || printf '#4987 the probe and each part places the preload under /usr/lib, where AppArmor lets confined programs load it\tthe probe or the parts leave it elsewhere\n'
  # Every tool the pull request checks install before the suites, installed the same way, read from
  # the parts job of tests.yml so a tool added there and not here is named (L96).
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    grep -qF -- "$line" <<< "$parts" || missing="$missing [$line]"
  done <<< "$(wf_job_block "$2" parts | awk '/^[[:space:]]*- name: Install / { s = 1; next } /^[[:space:]]*- / { s = 0 } s && /run:/ { sub(/^[[:space:]]*run:[[:space:]]*/, ""); if ($0 != "|") print } s && /^[[:space:]]+[a-z_]+=.*install-claude-code/ { sub(/^[[:space:]]*/, ""); print }')"
  [ -z "$missing" ] \
    && printf '#4987 it installs every tool the pull request checks install before the suites, the same way\tok\n' \
    || printf '#4987 it installs every tool the pull request checks install before the suites, the same way\tmissing:%s\n' "$missing"
  # Every suite's own limits multiplied by the measured slowdown and no further, through
  # SUITE_WALL_SCALE: the default, a number a suite arms itself, and the sync suite's two deadlines,
  # which the night gives as the pull request checks do and the factor doubles. SUITE_WALL_SCALE is
  # the setting checked because it multiplies each suite's own limit, keeping it in proportion to
  # that suite; SUITE_WALL_TIMEOUT would replace every one with a single flat limit, so the limits
  # suites arm for themselves would no longer apply. The job outlasts the longest of them, so a suite that hangs is stopped and named
  # before its job is canceled.
  scale="$(wf_number "$parts" SUITE_WALL_SCALE)"; wall="$(wf_number "$parts" SUITE_WALL_TIMEOUT)"
  wall_default="$(sed -n 's/^SUITE_WALL_DEFAULT=\([0-9][0-9]*\)$/\1/p' "$DIR/../payload/hooks/lib/suite-deadline.sh")"
  st="$(wf_number "$parts" SUITE_TIMEOUT)"; stall="$(wf_number "$parts" SUITE_STALL_TIMEOUT)"
  rst="$(wf_number "$(wf_job_block "$2" parts)" SUITE_TIMEOUT)"; rstall="$(wf_number "$(wf_job_block "$2" parts)" SUITE_STALL_TIMEOUT)"
  if [ "${scale:-}" = "$SHIFT_SLOWDOWN" ] && ! grep -q 'SUITE_WALL_TIMEOUT' <<< "$parts" && [ -n "$wall_default" ] \
     && [ -n "$st" ] && [ "$st" = "$rst" ] && [ -n "$stall" ] && [ "$stall" = "$rstall" ] \
     && [ -n "$mins" ] && [ $(( mins * 60 )) -gt $(( scale * wall_default )) ] && [ $(( mins * 60 )) -gt $(( scale * (st + 60) )) ]; then
    printf '#4987 each suite'"'"'s wall limit is raised by the measured slowdown alone, under the job'"'"'s own\tok\n'
  else
    printf '#4987 each suite'"'"'s wall limit is raised by the measured slowdown alone, under the job'"'"'s own\tfactor %s against the slowdown %s, a flat SUITE_WALL_TIMEOUT %s, SUITE_TIMEOUT %s against %s, stall %s against %s, job %s minutes against the longest doubled limit\n' \
      "${scale:-unset}" "$SHIFT_SLOWDOWN" "${wall:-not set}" "${st:-unset}" "${rst:-unset}" "${stall:-unset}" "${rstall:-unset}" "${mins:-unset}"
  fi
  # Shifted timings must never reach the store the pull request checks deal from: every step on that
  # store only restores it. The tool caches (Chrome, Claude Code) save as the pull request checks do,
  # since what they hold does not depend on the clock.
  local timings_uses not_restores
  timings_uses="$(awk '/^[[:space:]]*- / { if (b ~ /path: ~\/\.cache\/claude-config/) print u; b = ""; u = "" } /uses:/ { u = $0 } { b = b "\n" $0 } END { if (b ~ /path: ~\/\.cache\/claude-config/) print u }' <<< "$code")"
  # How many steps on the store use anything but a restore, counted rather than asked of a quiet
  # inverted grep, which a grep standing in for grep can answer as "the pattern matched". An empty
  # list is one empty line here, counted as one: no step restoring the store is refused too.
  not_restores="$(grep -c -v -F 'actions/cache/restore@' <<< "$timings_uses")"
  if grep -qF 'actions/cache/save@' <<< "$code" || [ "${not_restores:-0}" -gt 0 ]; then
    printf '#4987 it reads the measured timings and never saves them\ta step saves the timings store\n'
  elif ! grep -qF 'key: ${{ needs.deal.outputs.timings-key }}' <<< "$parts"; then
    printf '#4987 it reads the measured timings and never saves them\tthe parts do not restore the store the deal was made from\n'
  else
    printf '#4987 it reads the measured timings and never saves them\tok\n'
  fi
  grep -qF 'bash tools/shifted-clock.sh named "$RUNNER_TEMP/deal.tsv" "$COPIES"' <<< "$deal" \
    && grep -qF 'SUITES: ${{ inputs.suites }}' <<< "$deal" && grep -qF 'COPIES: ${{ inputs.copies }}' <<< "$deal" \
    && grep -qF 'copies: ${{ steps.deal.outputs.copies }}' <<< "$deal" \
    && grep -qF 'copy: ${{ fromJSON(needs.deal.outputs.copies) }}' <<< "$parts" \
    && [ "$(grep -cF -e "$sc_copy_suffix" <<< "$parts")" -ge 3 ] \
    && grep -qE '^[[:space:]]+suites:[[:space:]]*$' <<< "$o" && grep -qE '^[[:space:]]+copies:[[:space:]]*$' <<< "$o" \
    && printf '#5699 run by hand it runs the named suites alone as one part, in as many copies as asked\tok\n' \
    || printf '#5699 run by hand it runs the named suites alone as one part, in as many copies as asked\tthe suites or copies input, the named deal, or the copy in the matrix is missing\n'
  grep -qF 'if [ "$GITHUB_REF" = refs/heads/main ]; then' <<< "$deal" \
    && grep -qF 'runs on a branch, never on main' <<< "$deal" \
    && [ "$(awk '/refs\/heads\/main \]; then/ { on = 1; next } on && /^[[:space:]]*(fi|else|elif .*)$/ { exit } on && /^[[:space:]]*exit 1$/ { print "stops"; exit }' <<< "$deal")" = stops ] \
    && printf '#5699 a run of named suites is refused on main, whose runs are the night'"'"'s alone\tok\n' \
    || printf '#5699 a run of named suites is refused on main, whose runs are the night'"'"'s alone\tthe deal does not refuse named suites on main\n'
  local named_title night_title report_if
  named_title="$(sed -n "s/^run-name: \${{ inputs\.suites && '\([^']*\)' || '[^']*' }}\$/\1/p" <<< "$code")"
  night_title="$(sed -n "s/^run-name: \${{ inputs\.suites && '[^']*' || '\([^']*\)' }}\$/\1/p" <<< "$code")"
  report_if="$(wf_job_block "${4:-$WORKFLOWS/shifted-clock-report.yml}" report 2>/dev/null | sed -n 's/^    if: //p')"
  [ -n "$named_title" ] && [ -n "$night_title" ] && [ "$named_title" != "$night_title" ] \
    && grep -qF "&& github.event.workflow_run.display_title != '$named_title'" <<< "$report_if" \
    && printf '#5699 a run of named suites refused on main is never reported as a failed night\tok\n' \
    || printf '#5699 a run of named suites refused on main is never reported as a failed night\tthe run of named suites is titled [%s], a whole run [%s], and the report runs if [%s]\n' "$named_title" "$night_title" "$report_if"
  [ "$(awk '/shifted-clock\.sh named / { named = 1 } named && /^[[:space:]]*else$/ { on = 1; next } on && /^[[:space:]]*if \[ -n "\$COPIES" \] && \[ "\$COPIES" != 1 \]; then$/ { asked = 1; next } asked && /^[[:space:]]*fi$/ { exit } asked && /::warning title=Copies not used::/ { print "said"; exit }' <<< "$deal")" = said ] \
    && printf '#5699 copies asked for with no suite named are said not to be used\tok\n' \
    || printf '#5699 copies asked for with no suite named are said not to be used\tthe whole deal never says the copies input is not used\n'
  [ "$(grep -cF "if: always() && steps.suites.outcome != 'success'" <<< "$parts")" -ge 2 ] \
    && grep -qF 'HOOK_TESTS_RESULTS: ${{ runner.temp }}/suite-output' <<< "$parts" \
    && grep -qF 'bash tools/shifted-clock.sh left "$RUNNER_TEMP/suite-output"' <<< "$parts" \
    && grep -qF 'path: ${{ runner.temp }}/suite-output' <<< "$parts" \
    && printf '#5699 a part that did not pass keeps every suite'"'"'s output and what was still running\tok\n' \
    || printf '#5699 a part that did not pass keeps every suite'"'"'s output and what was still running\tthe results folder, the step reading what was left, or its upload on a part that did not pass is missing\n'
  # The shift is the tool's to apply, to the suites alone: in a step's env or GITHUB_ENV it would
  # reach the actions' own steps too, whose certificate checks would then read a year ahead.
  grep -qE 'LD_PRELOAD|FAKETIME=' <<< "$code" \
    && printf '#4987 the preload is set by the tool, never in the workflow\tthe workflow sets it\n' \
    || printf '#4987 the preload is set by the tool, never in the workflow\tok\n'
  # It writes nowhere and reads no secret: the write that reports a night is shifted-clock-report.yml's,
  # since a workflow that cancels may hold none (#4523).
  if grep -qiE 'secrets\.|slack|:[[:space:]]*write[[:space:]]*$' <<< "$code"; then
    printf '#4987 it reads no secret and writes nowhere: its report is another workflow'"'"'s\tit names a secret, Slack or a write permission\n'
  else
    printf '#4987 it reads no secret and writes nowhere: its report is another workflow'"'"'s\tok\n'
  fi
  # A night on main that fails is reported into one issue (tools/report-shifted-clock.sh), from the
  # summary each part kept, by a workflow that runs once the night's run ends, never cancels, runs
  # no suite and may write to issues alone. A run of a branch, a pull request's probe included, is
  # not reported there.
  local rcode rjob rwrites
  rcode="$(code_of "${4:-$WORKFLOWS/shifted-clock-report.yml}" 2>/dev/null)"
  rjob="$(wf_job_block "${4:-$WORKFLOWS/shifted-clock-report.yml}" report 2>/dev/null)"
  rwrites="$(grep -E ':[[:space:]]*write[[:space:]]*$' <<< "$rcode" | sed 's/^[[:space:]]*//')"
  if grep -qF "workflows: ['$(sed -n 's/^name:[[:space:]]*//p' <<< "$code")']" <<< "$rcode" \
     && grep -qF 'types: [completed]' <<< "$rcode" && grep -qF 'branches: [main]' <<< "$rcode" \
     && grep -qF "if: github.event.workflow_run.event != 'pull_request'" <<< "$rjob" \
     && grep -qE '^  cancel-in-progress:[[:space:]]*false[[:space:]]*$' <<< "$rcode" \
     && [ "$rwrites" = 'issues: write' ] && grep -qE '^      issues:[[:space:]]*write[[:space:]]*$' <<< "$rjob" \
     && ! grep -qiE 'secrets\.|slack' <<< "$rcode" \
     && grep -qF 'run-id: ${{ github.event.workflow_run.id }}' <<< "$rjob" \
     && grep -qF 'CONCLUSION: ${{ github.event.workflow_run.conclusion }}' <<< "$rjob" \
     && grep -qF 'RUN_ID: ${{ github.event.workflow_run.id }}' <<< "$rjob" \
     && grep -qF 'bash tools/report-shifted-clock.sh failed "$RUNNER_TEMP/shifted-clock-report"' <<< "$rjob" \
     && ! grep -qE 'shifted-clock\.sh (run|suites|build)|run-all-tests|tests/test-|/test-' <<< "$rcode" \
     && grep -qF 'SHIFTED_CLOCK_REPORT: ${{ runner.temp }}/shifted-clock-report/part-${{ matrix.part }}${{ matrix.copy > 1 && format('"'"'-copy-{0}'"'"', matrix.copy) || '"''"' }}.md' <<< "$parts" \
     && grep -qF 'name: shifted-clock-report-${{ matrix.part }}' <<< "$parts"; then
    printf '#4987 a failing night on main is reported into one issue, by a workflow that writes to issues alone and runs no suite\tok\n'
  else
    printf '#4987 a failing night on main is reported into one issue, by a workflow that writes to issues alone and runs no suite\tshifted-clock-report.yml'"'"'s trigger, condition, concurrency, permissions, conclusion, run id or command, or the parts'"'"' summaries it reads, are missing, or it runs a suite\n'
  fi
  # A night that did not run is said by the daily mods run, on a schedule that is not this one's
  # (L13, L71), whatever that run's own tests did.
  local mods_report absent_step
  mods_report="$(wf_job_block "${3:-$WORKFLOWS/mods-on-newest-claude-code.yml}" report)"
  absent_step="$(awk '/^      - / { if (s ~ /report-shifted-clock\.sh absent/) print s; s = "" } { s = s "\n" $0 } END { if (s ~ /report-shifted-clock\.sh absent/) print s }' <<< "$mods_report")"
  if grep -qF 'run: bash tools/report-shifted-clock.sh absent' <<< "$absent_step" \
     && grep -qE '^        if: always\(\)[[:space:]]*$' <<< "$absent_step" \
     && grep -qE '^      actions:[[:space:]]*read[[:space:]]*$' <<< "$mods_report"; then
    printf '#4987 a night that did not run is said by the daily mods run\tok\n'
  else
    printf '#4987 a night that did not run is said by the daily mods run\tits report job does not run tools/report-shifted-clock.sh absent always, with actions: read\n'
  fi
  # The report names a part that left no summary by its job's name, so the name the parts job
  # gives itself and the one the report matches must be one name.
  local part_name report_code
  part_name="$(sed -n 's/^    name: \(.*\)\${{ matrix\.part }}.*$/\1/p' <<< "$parts" | sed -n 1p)"
  report_code="$(cat "${5:-$DIR/../tools/report-shifted-clock.sh}" 2>/dev/null)"
  if [ -n "$part_name" ] && grep -qF "startswith(\"$part_name\")" <<< "$report_code" \
     && grep -qF "capture(\"^$part_name(?<n>" <<< "$report_code"; then
    printf '#4987 the report finds each part by the name its job gives itself\tok\n'
  else
    printf '#4987 the report finds each part by the name its job gives itself\tthe parts job is named [%s] before its number, and tools/report-shifted-clock.sh does not match jobs by that name\n' "$part_name"
  fi
}
if [ ! -f "$SHIFTED" ]; then
  check "#4987 the nightly run at a shifted clock exists" "no $SHIFTED"
else
  while IFS="$(printf '\t')" read -r rule verdict; do
    [ -n "$rule" ] || continue
    check "$rule" "$verdict"
  done <<< "$(shifted_clock_rules "$SHIFTED" "$REAL")"
  # Each rule, seen to fail on the real file broken in exactly its way.
  sc_refuses(){ # sc_refuses <what the fixture breaks> <fixture> <rule's words>
    local v
    v="$(shifted_clock_rules "$2" "$REAL" | grep -F "$3" | cut -f2)"
    [ -n "$v" ] && [ "$v" != ok ] && check "#4987 refused: $1" ok || check "#4987 refused: $1" "the rule [$3] said: ${v:-nothing}"
  }
  sed '/shifted-clock.sh named /d' "$SHIFTED" > "$TMPROOT/sc-nonamed.yml"
  sc_refuses "a run by hand with no named deal" "$TMPROOT/sc-nonamed.yml" "runs the named suites alone"
  sed "s/\${{ matrix.copy > 1 && format('-copy-{0}', matrix.copy) || '' }}//" "$SHIFTED" > "$TMPROOT/sc-samecopy.yml"
  sc_refuses "copies whose summaries and outputs share one name" "$TMPROOT/sc-samecopy.yml" "runs the named suites alone"
  sed '/refs\/heads\/main ]; then/d' "$SHIFTED" > "$TMPROOT/sc-namedmain.yml"
  sc_refuses "named suites let run on main" "$TMPROOT/sc-namedmain.yml" "is refused on main"
  awk '/refs\/heads\/main \]; then/ { on = 1 } on && /^[[:space:]]*exit 1$/ { next } /^[[:space:]]*fi$/ { on = 0 } { print }' "$SHIFTED" > "$TMPROOT/sc-mainwarned.yml"
  sc_refuses "named suites on main warned about and then run" "$TMPROOT/sc-mainwarned.yml" "is refused on main"
  sed '/^run-name:/d' "$SHIFTED" > "$TMPROOT/sc-untitled.yml"
  sc_refuses "a run of named suites titled as the night is" "$TMPROOT/sc-untitled.yml" "never reported as a failed night"
  sed '/title=Copies not used/d' "$SHIFTED" > "$TMPROOT/sc-copiesquiet.yml"
  sc_refuses "copies left unused with nothing said" "$TMPROOT/sc-copiesquiet.yml" "said not to be used"
  sed '/shifted-clock.sh left /d' "$SHIFTED" > "$TMPROOT/sc-noleft.yml"
  sc_refuses "a part that keeps nothing of what was left running" "$TMPROOT/sc-noleft.yml" "keeps every suite's output"
  awk '{ print } /^on:[[:space:]]*$/ { print "  push:" }' "$SHIFTED" > "$TMPROOT/sc-push.yml"
  sc_refuses "a push trigger" "$TMPROOT/sc-push.yml" "gets the probe alone"
  sed 's/CLOCK_SHIFT: \${{ needs.deal.outputs.faketime }}/CLOCK_SHIFT: +1d/' "$SHIFTED" > "$TMPROOT/sc-fixed.yml"
  sc_refuses "a shift not read from the night's direction" "$TMPROOT/sc-fixed.yml" "chooses the night's direction"
  sed '/shifted-clock.sh direction/d' "$SHIFTED" > "$TMPROOT/sc-nodir.yml"
  sc_refuses "no direction chosen" "$TMPROOT/sc-nodir.yml" "chooses the night's direction"
  sed "/^[[:space:]]*- 'a day behind'/d" "$SHIFTED" > "$TMPROOT/sc-option.yml"
  sc_refuses "a direction missing from the choice by hand" "$TMPROOT/sc-option.yml" "offers each direction"
  sed 's/HOOK_TESTS_DEAL_PART_SECONDS: [0-9]*/HOOK_TESTS_DEAL_PART_SECONDS: 2000/' "$SHIFTED" > "$TMPROOT/sc-big.yml"
  sc_refuses "parts too big for their job at the slowdown" "$TMPROOT/sc-big.yml" "small enough"
  sed 's/HOOK_TESTS_DEAL_MAX_PARTS: [0-9]*/HOOK_TESTS_DEAL_MAX_PARTS: 40/' "$SHIFTED" > "$TMPROOT/sc-cap.yml"
  sc_refuses "a cap over twenty jobs" "$TMPROOT/sc-cap.yml" "small enough"
  sed 's/fail-fast: false/fail-fast: true/' "$SHIFTED" > "$TMPROOT/sc-failfast.yml"
  sc_refuses "fail-fast" "$TMPROOT/sc-failfast.yml" "never cancels another"
  sed 's/part: \${{ fromJSON(needs.deal.outputs.parts) }}/part: [1, 2]/' "$SHIFTED" > "$TMPROOT/sc-matrix.yml"
  sc_refuses "a matrix not read from the deal" "$TMPROOT/sc-matrix.yml" "never cancels another"
  sed '/HOOK_TESTS_JOB_STARTED=/d' "$SHIFTED" > "$TMPROOT/sc-start.yml"
  sc_refuses "no recorded start" "$TMPROOT/sc-start.yml" "first step records"
  sed '/shifted-clock.sh build/d' "$SHIFTED" > "$TMPROOT/sc-build.yml"
  sc_refuses "no libfaketime built" "$TMPROOT/sc-build.yml" "builds the pinned libfaketime"
  sed '/fetch-depth: 0/d' "$SHIFTED" > "$TMPROOT/sc-shallow.yml"
  sc_refuses "a part checked out without the history the cost cases' reference gate is read from" "$TMPROOT/sc-shallow.yml" "checks out the whole history"
  sed '/shifted-clock.sh place/d' "$SHIFTED" > "$TMPROOT/sc-place.yml"
  sc_refuses "the preload left in the workspace, where AppArmor refuses it" "$TMPROOT/sc-place.yml" "places the preload under /usr/lib"
  sed 's#place "$lib" /usr/lib/shifted-clock#place "$lib" "$RUNNER_TEMP/placed"#' "$SHIFTED" > "$TMPROOT/sc-place-where.yml"
  sc_refuses "the preload placed outside /usr/lib" "$TMPROOT/sc-place-where.yml" "places the preload under /usr/lib"
  awk '/shifted-clock.sh place/ && !d { d = 1; next } { print }' "$SHIFTED" > "$TMPROOT/sc-place-one.yml"
  sc_refuses "the preload placed by one job and not the other" "$TMPROOT/sc-place-one.yml" "places the preload under /usr/lib"
  sed '/npm ci --prefix tools\/typescript/d' "$SHIFTED" > "$TMPROOT/sc-tsc.yml"
  sc_refuses "the TypeScript compiler not installed" "$TMPROOT/sc-tsc.yml" "installs every tool"
  sed '/install-claude-code/d' "$SHIFTED" > "$TMPROOT/sc-claude.yml"
  sc_refuses "Claude Code not installed" "$TMPROOT/sc-claude.yml" "installs every tool"
  sed 's/SUITE_WALL_SCALE: [0-9]*/SUITE_WALL_SCALE: 3/' "$SHIFTED" > "$TMPROOT/sc-wall.yml"
  sc_refuses "a wall limit raised past the slowdown" "$TMPROOT/sc-wall.yml" "wall limit is raised"
  sed '/SUITE_WALL_SCALE: /d' "$SHIFTED" > "$TMPROOT/sc-noscale.yml"
  sc_refuses "no factor at all, so no suite's limit is raised" "$TMPROOT/sc-noscale.yml" "wall limit is raised"
  awk '{ print } /^[[:space:]]*SUITE_WALL_SCALE:/ { print "          SUITE_WALL_TIMEOUT: 1200" }' "$SHIFTED" > "$TMPROOT/sc-flat.yml"
  sc_refuses "one flat limit over every suite's own" "$TMPROOT/sc-flat.yml" "wall limit is raised"
  awk '/^  parts:/ { p = 1 } p && /^    timeout-minutes:/ { print "    timeout-minutes: 62"; next } { print }' "$SHIFTED" > "$TMPROOT/sc-62.yml"
  sc_refuses "a part's job no longer than the sync suite's doubled limit" "$TMPROOT/sc-62.yml" "wall limit is raised"
  sed 's/SUITE_TIMEOUT: [0-9]*/SUITE_TIMEOUT: 3600/' "$SHIFTED" > "$TMPROOT/sc-ceiling.yml"
  sc_refuses "the sync suite's ceiling moved from the pull request checks'" "$TMPROOT/sc-ceiling.yml" "wall limit is raised"
  awk '/^  parts:/ { p = 1 } p && /^    timeout-minutes:/ { print "    timeout-minutes: 40"; next } { print }' "$SHIFTED" > "$TMPROOT/sc-short.yml"
  sc_refuses "a part's job no longer than a suite's raised limit" "$TMPROOT/sc-short.yml" "wall limit is raised"
  sed 's#actions/cache/restore@#actions/cache@#' "$SHIFTED" > "$TMPROOT/sc-save.yml"
  sc_refuses "a cache step that saves the shifted timings" "$TMPROOT/sc-save.yml" "never saves them"
  awk '{ print } /^[[:space:]]*CLOCK_SHIFT_SECONDS:/ { print "          LD_PRELOAD: /x.so" }' "$SHIFTED" > "$TMPROOT/sc-preload.yml"
  sc_refuses "a preload in a step's env" "$TMPROOT/sc-preload.yml" "never in the workflow"
  awk '{ print } /^[[:space:]]*CLOCK_SHIFT_SECONDS:/ { print "          HOOK: ${{ secrets.ANY_TOKEN }}" }' "$SHIFTED" > "$TMPROOT/sc-secret.yml"
  sc_refuses "a secret" "$TMPROOT/sc-secret.yml" "reads no secret"
  awk '{ print } /^[[:space:]]*- .tools\/shifted-clock\.sh.[[:space:]]*$/ { print "      - '"'"'payload/**'"'"'" }' "$SHIFTED" > "$TMPROOT/sc-prpaths.yml"
  sc_refuses "a pull request trigger wider than the run's own two files" "$TMPROOT/sc-prpaths.yml" "gets the probe alone"
  sed "/if: github.event_name != 'pull_request'/d" "$SHIFTED" > "$TMPROOT/sc-dealpr.yml"
  sc_refuses "every suite run on a pull request" "$TMPROOT/sc-dealpr.yml" "gets the probe alone"
  sed "s/direction: \['a year ahead', 'a day behind'\]/direction: ['a year ahead']/" "$SHIFTED" > "$TMPROOT/sc-probeone.yml"
  sc_refuses "a probe of one direction" "$TMPROOT/sc-probeone.yml" "proves the shift on the runner"
  sed '/shifted-clock.sh suites /d' "$SHIFTED" > "$TMPROOT/sc-probesuites.yml"
  sc_refuses "a probe without the named suites" "$TMPROOT/sc-probesuites.yml" "proves the shift on the runner"
  sed "s/group: .*/group: shifted-clock/" "$SHIFTED" > "$TMPROOT/sc-group.yml"
  sc_refuses "one group for the probe and the night" "$TMPROOT/sc-group.yml" "never waits behind"
  sed "s/ || inputs.suites && github.run_id//" "$SHIFTED" > "$TMPROOT/sc-namednight.yml"
  sc_refuses "a run of named suites in the night's group" "$TMPROOT/sc-namednight.yml" "only whole runs share the night"
  sed 's/^\(.*\)This run moves the clock\(.*\)$/\1Tonight every suite runs with the clock\2/' "$SHIFTED" > "$TMPROOT/sc-everysuite.yml"
  sc_refuses "a summary that says every suite runs" "$TMPROOT/sc-everysuite.yml" "claims no more suites"
  awk '{ print } /^    needs: deal$/ { print "    permissions:"; print "      issues: write" }' "$SHIFTED" > "$TMPROOT/sc-partswrite.yml"
  sc_refuses "a part that may write" "$TMPROOT/sc-partswrite.yml" "writes nowhere"
  sed '/SHIFTED_CLOCK_REPORT:/d' "$SHIFTED" > "$TMPROOT/sc-nosummary.yml"
  sc_refuses "parts that keep no summary for the report" "$TMPROOT/sc-nosummary.yml" "reported into one issue"
  sc_report_refuses(){ # sc_report_refuses <what the fixture breaks> <report workflow fixture>
    local v
    v="$(shifted_clock_rules "$SHIFTED" "$REAL" "$WORKFLOWS/mods-on-newest-claude-code.yml" "$2" | grep -F "reported into one issue" | cut -f2)"
    [ -n "$v" ] && [ "$v" != ok ] && check "#4987 refused: $1" ok || check "#4987 refused: $1" "the rule said: ${v:-nothing}"
  }
  SC_REPORT="$WORKFLOWS/shifted-clock-report.yml"
  sed '/^    branches: \[main\]$/d' "$SC_REPORT" > "$TMPROOT/sc-anybranch.yml"
  sc_report_refuses "a branch's run reported as a night" "$TMPROOT/sc-anybranch.yml"
  sed "s/workflows: \['suites at a shifted clock'\]/workflows: ['tests']/" "$SC_REPORT" > "$TMPROOT/sc-otherwf.yml"
  sc_report_refuses "a report of another workflow" "$TMPROOT/sc-otherwf.yml"
  sed '/report-shifted-clock.sh failed/d' "$SC_REPORT" > "$TMPROOT/sc-noreport.yml"
  sc_report_refuses "no report of a failing night" "$TMPROOT/sc-noreport.yml"
  awk '{ print } /report-shifted-clock\.sh failed/ { print "          bash tools/shifted-clock.sh run" }' "$SC_REPORT" > "$TMPROOT/sc-reportruns.yml"
  sc_report_refuses "a report that runs suites" "$TMPROOT/sc-reportruns.yml"
  sed 's/^      contents: read$/      contents: write/' "$SC_REPORT" > "$TMPROOT/sc-reportcontents.yml"
  sc_report_refuses "a report that may write to the repository" "$TMPROOT/sc-reportcontents.yml"
  sed 's/^  cancel-in-progress: false$/  cancel-in-progress: true/' "$SC_REPORT" > "$TMPROOT/sc-reportcancel.yml"
  sc_report_refuses "a report a newer one may cancel" "$TMPROOT/sc-reportcancel.yml"
  sc_report_refuses "no report workflow at all" "$TMPROOT/no-such-report.yml"
  sed "s/ && github\.event\.workflow_run\.display_title != '[^']*'//" "$SC_REPORT" > "$TMPROOT/sc-reportnamed.yml"
  v="$(shifted_clock_rules "$SHIFTED" "$REAL" "$WORKFLOWS/mods-on-newest-claude-code.yml" "$TMPROOT/sc-reportnamed.yml" | grep -F "never reported as a failed night" | cut -f2)"
  [ -n "$v" ] && [ "$v" != ok ] && check "#5699 refused: a report that reads a refused run of named suites as a night" ok || check "#5699 refused: a report that reads a refused run of named suites as a night" "the rule said: ${v:-nothing}"
  sc_mods_refuses(){ # sc_mods_refuses <what the fixture breaks> <mods workflow fixture>
    local v
    v="$(shifted_clock_rules "$SHIFTED" "$REAL" "$2" | grep -F "said by the daily mods run" | cut -f2)"
    [ -n "$v" ] && [ "$v" != ok ] && check "#4987 refused: $1" ok || check "#4987 refused: $1" "the rule said: ${v:-nothing}"
  }
  MODS_WF="$WORKFLOWS/mods-on-newest-claude-code.yml"
  sed '/report-shifted-clock.sh absent/d' "$MODS_WF" > "$TMPROOT/sc-noabsent.yml"
  sc_mods_refuses "no watch for a night that did not run" "$TMPROOT/sc-noabsent.yml"
  sed '/^      actions: read$/d' "$MODS_WF" > "$TMPROOT/sc-noactions.yml"
  sc_mods_refuses "a watch that cannot read the runs" "$TMPROOT/sc-noactions.yml"
  awk '/^      - / { if (s ~ /report-shifted-clock\.sh absent/) gsub(/\n        if: always\(\)/, "", s); printf "%s", s; s = "" } { s = s $0 "\n" } END { if (s ~ /report-shifted-clock\.sh absent/) gsub(/\n        if: always\(\)/, "", s); printf "%s", s }' "$MODS_WF" > "$TMPROOT/sc-notalways.yml"
  sc_mods_refuses "a watch skipped when the mods' own report fails" "$TMPROOT/sc-notalways.yml"
  sed 's/^    name: suites part \${{ matrix\.part }}/    name: part ${{ matrix.part }}/' "$SHIFTED" > "$TMPROOT/sc-renamed.yml"
  sc_refuses "parts renamed without the report" "$TMPROOT/sc-renamed.yml" "by the name its job gives itself"
  sed 's/startswith("suites part ")/startswith("part ")/' "$DIR/../tools/report-shifted-clock.sh" > "$TMPROOT/sc-report-renamed.sh"
  v="$(shifted_clock_rules "$SHIFTED" "$REAL" "$MODS_WF" "$SC_REPORT" "$TMPROOT/sc-report-renamed.sh" | grep -F "by the name its job gives itself" | cut -f2)"
  [ -n "$v" ] && [ "$v" != ok ] && check "#4987 refused: a report matching parts by another name" ok || check "#4987 refused: a report matching parts by another name" "the rule said: ${v:-nothing}"
fi
# The cost ceiling of a dealt part is half the wall limit its suites were armed with, and
# SUITE_WALL_SCALE multiplies that limit (#4987), as SUITE_WALL_TIMEOUT replaces it. Only the
# night's run at a shifted clock may set the factor, and no workflow sets the flat limit: set by the
# pull request checks, either would raise their ceiling too.
wall_set_by(){ # wall_set_by <workflow> -> ok, or the line that sets SUITE_WALL_SCALE or SUITE_WALL_TIMEOUT
  local l; l="$(code_of "$1" | grep -n -E 'SUITE_WALL_(SCALE|TIMEOUT)' | sed -n 1p)"
  [ -z "$l" ] && echo ok || echo "line $l"
}
bad=""
for wf in "$WORKFLOWS"/*.yml "$WORKFLOWS"/*.yaml; do
  [ -f "$wf" ] && [ "$wf" != "$SHIFTED" ] || continue
  r="$(wall_set_by "$wf")"; [ "$r" = ok ] || bad="$bad ${wf##*/}: $r;"
done
[ -z "$bad" ] \
  && check "#4987 no workflow but the night's run sets SUITE_WALL_SCALE, and none SUITE_WALL_TIMEOUT, so the pull request checks' cost ceiling stays half the default limit" ok \
  || check "#4987 no workflow but the night's run sets SUITE_WALL_SCALE, and none SUITE_WALL_TIMEOUT, so the pull request checks' cost ceiling stays half the default limit" "${bad# }"
for _wv in 'SUITE_WALL_SCALE: 2' 'SUITE_WALL_TIMEOUT: 2400'; do
  awk -v l="          $_wv" '{ print } /^[[:space:]]*SUITE_TIMEOUT:/ { print l }' "$REAL" > "$TMPROOT/tests-wall.yml"
  [ "$(wall_set_by "$TMPROOT/tests-wall.yml")" != ok ] \
    && check "#4987 refused: the pull request checks raising the wall limit with ${_wv%%:*}" ok \
    || check "#4987 refused: the pull request checks raising the wall limit with ${_wv%%:*}" "it passed"
done

# ---------------------------------------------------------------------------
# #5018: a draft runs nothing, and the fan in says on the head whether the suites passed.
# ---------------------------------------------------------------------------
# GitHub counts a job its own condition skipped as passing, a required check included, so a rule
# on main that required the `suite` check would be satisfied by a draft's skipped one. What main's
# rule requires is therefore a commit status only the fan in posts (tools/main-requires-ci.sh, held
# to this step's name for it by tests/test-main-requires-ci.sh): a head whose suites never ran
# carries none, and GitHub holds it. Three things are held here. Every job is skipped on a draft,
# since a workflow that skipped only some of its jobs reads to the merge gates as one that ran
# (mt_skipped_said). The status is the fan in's last step and cannot fail quietly, so a green
# `suite` and a passing status are one fact. And the step is RUN, with each ending a run can come
# to, against a stand in gh. STATUS_STEP, the step's name, is set above with the canceling rule.
NOT_DRAFT="github.event_name != 'pull_request' || !github.event.pull_request.draft"
job_ids(){ # job_ids <workflow> -> each job's id, one a line
  code_of "$1" | awk '/^jobs:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { sub(/^  /, ""); sub(/:.*/, ""); print }'
}
draft_runs_nothing(){ # draft_runs_nothing <workflow> -> ok, or each thing wrong
  local out="" job cond n=0 types t
  types="$(code_of "$1" | awk '/^on:[[:space:]]*$/ { s = 1; next } s && /^[^[:space:]]/ { s = 0 } s && /^  pull_request:/ { p = 1; next } s && /^  [a-z_]+:/ { p = 0 } s && p && /^    types:/ { sub(/^    types:[[:space:]]*/, ""); print }')"
  for t in opened synchronize reopened ready_for_review; do
    grep -qE "[[ ]$t[],]" <<< "$types" || out="$out a pull request's run does not start on $t;"
  done
  while read -r job; do
    [ -n "$job" ] || continue
    n=$((n + 1))
    cond="$(wf_job_block "$1" "$job" | sed -n 's/^    if:[[:space:]]*//p')"
    case "$cond" in
      "\${{ $NOT_DRAFT }}"|"\${{ always() && ($NOT_DRAFT) }}") ;;
      *) out="$out the job $job runs on a draft (if: '$cond');" ;;
    esac
  done <<< "$(job_ids "$1")"
  [ "$n" -ge 3 ] || out="$out only $n job(s) were read;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
status_wired(){ # status_wired <workflow> -> ok, or each thing wrong
  local out="" last lines perms want
  last="$(steps_of "$1" suite | tail -1)"
  [ "$last" = "$STATUS_STEP"$'\t''${{ !cancelled() }}' ] \
    || out="$out the fan in's last step is not the status, run whenever the job was not canceled (it is: $last);"
  lines="$(step_lines "$1" suite "$STATUS_STEP")"
  grep -q 'continue-on-error' <<< "$lines" && out="$out a status that could not be posted would leave the fan in green;"
  for want in 'JOB: ${{ job.status }}' 'DEAL: ${{ needs.deal.result }}' 'PARTS: ${{ needs.parts.result }}' \
    'SHA: ${{ github.event.pull_request.head.sha || github.sha }}' 'GH_TOKEN: ${{ github.token }}' \
    'REPO: ${{ github.repository }}' 'REUSED_RUN: ${{ needs.deal.outputs.reused-run }}' \
    'RUN_URL: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}'; do
    grep -qF -- "$want" <<< "$lines" || out="$out no $want;"
  done
  grep -qE '^[[:space:]]+CONTEXT:[[:space:]]*[a-z][a-z /-]*[[:space:]]*$' <<< "$lines" || out="$out the status has no fixed name;"
  perms="$(wf_job_block "$1" suite | awk '/^    permissions:/ { s = 1; next } s && /^    [a-z-]+:/ { s = 0 } s')"
  grep -qE '^      statuses:[[:space:]]*write[[:space:]]*$' <<< "$perms" || out="$out the fan in may not write a commit status;"
  [ "$(code_of "$1" | grep -cE '^[[:space:]]*[a-z-]+:[[:space:]]*write[[:space:]]*$')" = 1 ] \
    || out="$out the file grants a write other than the fan in's one status write, or none;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
# wf_refuses <name> <rule> <sed script that breaks a copy of tests.yml> <words the fault must hold>
wf_refuses(){
  local f="$TMPROOT/5018-broken.yml" got
  sed -E "$3" "$REAL" > "$f"
  if cmp -s "$f" "$REAL"; then check "$1" "the sed script changed nothing in tests.yml, so nothing was judged"; return; fi
  got="$("$2" "$f")"
  case "$got" in *"$4"*) check "$1" ok ;; *) check "$1" "expected a fault holding '$4', got: $got" ;; esac
}
check "#5018 every job of the tests workflow is skipped on a draft, and marking it ready starts the run" "$(draft_runs_nothing "$REAL")"
wf_refuses "#5018 refused: a workflow that deals a draft's suites" draft_runs_nothing \
  '/^  deal:/,/^    runs-on:/{/^    if:/d;}' "the job deal runs on a draft"
wf_refuses "#5018 refused: a fan in that runs on a draft, where it would be red on every one" draft_runs_nothing \
  's/^    if: \$\{\{ always\(\) && \(.*\) \}\}$/    if: ${{ always() }}/' "the job suite runs on a draft"
wf_refuses "#5018 refused: a workflow no run of which starts when a draft is marked ready" draft_runs_nothing \
  's/, ready_for_review\]/]/' "does not start on ready_for_review"
check "#5018 the fan in's last step posts the status, with the one write the file grants, and cannot fail quietly" "$(status_wired "$REAL")"
wf_refuses "#5018 refused: a status the fan in posts whatever became of the job" status_wired \
  's/^        if: \$\{\{ !cancelled\(\) \}\}$/        if: ${{ always() }}/' "is not the status"
wf_refuses "#5018 refused: a status on the commit GitHub merged for the run, which is not the head" status_wired \
  's/(SHA:[[:space:]]*)\$\{\{ github\.event\.pull_request\.head\.sha \|\| github\.sha \}\}/\1${{ github.sha }}/' "no SHA:"
wf_refuses "#5018 refused: a status step with no word of the parts' own result" status_wired \
  '/^          PARTS: \$\{\{ needs\.parts\.result \}\}$/d' "no PARTS:"
wf_refuses "#5018 refused: a status step that may fail and leave the fan in green" status_wired \
  's/^(          )JOB: \$\{\{ job\.status \}\}$/\1JOB: ${{ job.status }}\
        continue-on-error: true/' "would leave the fan in green"
wf_refuses "#5018 refused: a fan in with no leave to write a status" status_wired \
  '/^      statuses: write$/d' "may not write a commit status"
wf_refuses "#5018 refused: a second job given leave to write" status_wired \
  's/^(      )actions: read$/\1actions: write/' "a write other than the fan in's one status write"

# The step's body, RUN. A stand in gh records each call and fails when told to.
st_lines="$(step_lines "$REAL" suite "$STATUS_STEP")"
st_body="$(step_run_body "$REAL" suite "$STATUS_STEP")"
st_ctx="$(sed -n 's/^[[:space:]]*CONTEXT:[[:space:]]*//p' <<< "$st_lines" | sed 's/[[:space:]]*$//')"
ST="$TMPROOT/status-step"; mkdir -p "$ST/bin"
ST_SHA="bbbb000000000000000000000000000000000002"
cat > "$ST/bin/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$ST/calls"
[ -z "\${FAKE_GH_FAIL:-}" ] || { echo "HTTP 403: Resource not accessible by integration (stand in)" >&2; exit 1; }
printf '{"state":"posted"}\n'
EOF
chmod +x "$ST/bin/gh"
status_run(){ # status_run <job> <deal> <parts> [reused run] [sha] -> st_rc, st_out, st_calls, and the calls in $ST/calls
  : > "$ST/calls"
  st_out="$(cd "$ST" && PATH="$ST/bin:$PATH" JOB="$1" DEAL="$2" PARTS="$3" REUSED_RUN="${4:-}" SHA="${5-$ST_SHA}" REPO=acme/widget GH_TOKEN=stand-in \
    RUN_URL=https://github.com/acme/widget/actions/runs/4242 CONTEXT="$st_ctx" bash -e -c "$st_body" 2>&1)"; st_rc=$?
  st_calls="$(grep -c . "$ST/calls")"
}
posted(){ # posted <state> -> whether the one call made posts that state, under the name, on the head
  [ "$st_calls" -eq 1 ] && grep -qF -- "api -X POST repos/acme/widget/statuses/$ST_SHA " "$ST/calls" \
    && grep -qF -- "-f state=$1 " "$ST/calls" && grep -qF -- "-f context=$st_ctx " "$ST/calls" \
    && grep -qF -- "-f target_url=https://github.com/acme/widget/actions/runs/4242" "$ST/calls"
}
if [ -z "$st_body" ] || [ -z "$st_ctx" ]; then
  check "#5018 the status step was found to run, under a fixed name" "no run body or no CONTEXT under '$STATUS_STEP'"
else
  status_run success success success
  { [ "$st_rc" -eq 0 ] && posted success; } \
    && check "#5018 a fan in whose every step passed, after the deal and every part did, posts a passing status on the head" ok \
    || check "#5018 a fan in whose every step passed, after the deal and every part did, posts a passing status on the head" "rc=$st_rc calls=[$(cat "$ST/calls")] $st_out"
  status_run success success success 4141
  { [ "$st_rc" -eq 0 ] && posted success && grep -qF 'run 4141' "$ST/calls"; } \
    && check "#5018 a run that stood on an earlier green run of its tree posts a passing status that names that run" ok \
    || check "#5018 a run that stood on an earlier green run of its tree posts a passing status that names that run" "rc=$st_rc calls=[$(cat "$ST/calls")] $st_out"
  bad=""
  for trio in "failure|success|failure" "failure|failure|skipped" "failure|success|success" "failure|success|skipped" "failure|success|"; do
    IFS='|' read -r sj sd sp <<< "$trio"
    status_run "$sj" "$sd" "$sp"
    { posted failure && [ "$st_rc" -eq 0 ]; } || bad="$bad job '$sj' deal '$sd' parts '$sp': rc=$st_rc calls=[$(cat "$ST/calls")];"
  done
  [ -z "$bad" ] \
    && check "#5018 a failed part, a failed deal, a part that never ran or a fan in step that failed posts a failing status, which replaces an earlier pass on that head" ok \
    || check "#5018 a failed part, a failed deal, a part that never ran or a fan in step that failed posts a failing status, which replaces an earlier pass on that head" "${bad# }"
  # A pass is never posted on fewer than all three readings. The job's own word beside a part or
  # a deal that did not pass cannot happen while the verdict step stands, and the step is red if
  # it does, since a green fan in with no passing status is the one state that must not exist.
  bad=""
  for trio in "success|success|failure" "success|failure|success" "success|success|skipped" "success|skipped|skipped" "success||success" "|success|success" "weird|success|success" \
    "success|success|cancelled" "success|cancelled|skipped" "cancelled|success|success"; do
    IFS='|' read -r sj sd sp <<< "$trio"
    status_run "$sj" "$sd" "$sp"
    grep -qF -- "-f state=success" "$ST/calls" && bad="$bad job '$sj' deal '$sd' parts '$sp' posted a pass;"
    [ "$st_rc" -ne 0 ] || bad="$bad job '$sj' deal '$sd' parts '$sp' left the step green;"
  done
  [ -z "$bad" ] \
    && check "#5018 a pass is posted only on all three readings, the job's, the deal's and the parts', and a fan in that reads green without them is turned red" ok \
    || check "#5018 a pass is posted only on all three readings, the job's, the deal's and the parts', and a fan in that reads green without them is turned red" "${bad# }"
  # GitHub reports a job it stopped at its own time limit as cancelled, the word it uses for a job
  # of a canceled run, and the fan in's steps run after both. Neither is told from the other
  # here, and both post a failure: a part that ran out of time must not leave an earlier pass
  # standing on the head, and a canceled run's failure lands on the head that run was for.
  status_run failure success cancelled
  { posted failure && [ "$st_rc" -eq 0 ] && grep -qF 'the parts cancelled' "$ST/calls"; } \
    && check "#5018 a part GitHub stopped at its time limit, which reads as cancelled, posts a failing status that says so" ok \
    || check "#5018 a part GitHub stopped at its time limit, which reads as cancelled, posts a failing status that says so" "rc=$st_rc calls=[$(cat "$ST/calls")] $st_out"
  bad=""
  for trio in "failure|cancelled|skipped" "failure|cancelled|cancelled" "failure|failure|cancelled"; do
    IFS='|' read -r sj sd sp <<< "$trio"
    status_run "$sj" "$sd" "$sp"
    { posted failure && [ "$st_rc" -eq 0 ]; } || bad="$bad job '$sj' deal '$sd' parts '$sp': rc=$st_rc calls=[$(cat "$ST/calls")];"
  done
  [ -z "$bad" ] \
    && check "#5018 a deal that reads as cancelled, with parts that never ran or were cancelled too, posts a failing status" ok \
    || check "#5018 a deal that reads as cancelled, with parts that never ran or were cancelled too, posts a failing status" "${bad# }"
  bad=""
  for trio in "failure|skipped|skipped" "failure|skipped|"; do
    IFS='|' read -r sj sd sp <<< "$trio"
    status_run "$sj" "$sd" "$sp"
    [ "$st_calls" -eq 0 ] || bad="$bad job '$sj' deal '$sd' parts '$sp' called gh [$(cat "$ST/calls")];"
    grep -q 'No status' <<< "$st_out" || bad="$bad job '$sj' deal '$sd' parts '$sp' did not say it posts nothing;"
  done
  [ -z "$bad" ] \
    && check "#5018 a run whose deal was skipped posts nothing and says so" ok \
    || check "#5018 a run whose deal was skipped posts nothing and says so" "${bad# }"
  FAKE_GH_FAIL=1 status_run success success success
  { [ "$st_rc" -ne 0 ] && [ "$st_calls" -eq 1 ] && grep -q '::error title=' <<< "$st_out" && grep -q '403' <<< "$st_out"; } \
    && check "#5018 a passing status GitHub refuses turns the fan in red and says what GitHub said, so a green suite always has its status" ok \
    || check "#5018 a passing status GitHub refuses turns the fan in red and says what GitHub said, so a green suite always has its status" "rc=$st_rc calls=$st_calls $st_out"
  FAKE_GH_FAIL=1 status_run failure success failure
  { [ "$st_rc" -ne 0 ] && grep -q '403' <<< "$st_out"; } \
    && check "#5018 a failing status GitHub refuses is said too" ok \
    || check "#5018 a failing status GitHub refuses is said too" "rc=$st_rc $st_out"
  bad=""
  for sha in "" "refs/pull/7/merge" "BBBB000000000000000000000000000000000002" "bbbb0000"; do
    status_run success success success "" "$sha"
    { [ "$st_rc" -ne 0 ] && [ "$st_calls" -eq 0 ]; } || bad="$bad head '$sha': rc=$st_rc calls=$st_calls;"
  done
  [ -z "$bad" ] \
    && check "#5018 a head that is not a whole commit id is posted on nowhere, and the fan in is red" ok \
    || check "#5018 a head that is not a whole commit id is posted on nowhere, and the fan in is red" "${bad# }"
fi

alarm_wired(){
  local out="" lines want cond
  cond="$(steps_of "$1" suite | awk -F '\t' -v n="$ALARM_STEP" '$1 == n { print $2 }')"
  for want in '!cancelled()' "github.event_name == 'push'" "github.ref == 'refs/heads/main'" \
    "needs.deal.outputs.cold-streak != ''" "needs.deal.outputs.cost-drift != ''"; do
    grep -qF -- "$want" <<< "$cond" || out="$out it does not run on [$want];"
  done
  lines="$(step_lines "$1" suite "$ALARM_STEP")"
  grep -q 'continue-on-error' <<< "$lines" && out="$out an alarm that could not be posted would leave the fan in green;"
  for want in 'MAIN_SHA: ${{ github.sha }}' 'GH_TOKEN: ${{ github.token }}' 'REPO: ${{ github.repository }}' \
    'COLD_STREAK: ${{ needs.deal.outputs.cold-streak }}' 'COST_DRIFT: ${{ needs.deal.outputs.cost-drift }}' \
    'RUN_URL: ${{ github.server_url }}/${{ github.repository }}/actions/runs/${{ github.run_id }}'; do
    grep -qF -- "$want" <<< "$lines" || out="$out no $want;"
  done
  [ "$(grep -oE "$ALARM_POST" <<< "$lines" | grep -c .)" = 1 ] || out="$out the step does not make the one alarm post;"
  [ -z "$out" ] && echo ok || echo "${out# }"
}
check "#5725 a push to main posts its cost trend alarm on its own commit, and cannot fail quietly" "$(alarm_wired "$REAL")"
wf_refuses "#5725 refused: a trend alarm that a run off main could post" alarm_wired \
  "s/ && github\.ref == 'refs\/heads\/main'//" "it does not run on [github.ref"
wf_refuses "#5725 refused: a trend alarm step that may fail and leave the fan in green" alarm_wired \
  's/^(          )MAIN_SHA: (.*)$/\1MAIN_SHA: \2\
        continue-on-error: true/' "would leave the fan in green"

al_lines="$(step_lines "$REAL" suite "$ALARM_STEP")"
al_body="$(step_run_body "$REAL" suite "$ALARM_STEP")"
al_ctx="$(sed -n 's/^[[:space:]]*CONTEXT:[[:space:]]*//p' <<< "$al_lines" | sed 's/[[:space:]]*$//')"
alarm_run(){
  : > "$ST/calls"
  al_out="$(cd "$ST" && PATH="$ST/bin:$PATH" COLD_STREAK="$1" COST_DRIFT="$2" MAIN_SHA="${3-$ST_SHA}" REPO=acme/widget GH_TOKEN=stand-in \
    RUN_URL=https://github.com/acme/widget/actions/runs/4242 CONTEXT="$al_ctx" bash -e -c "$al_body" 2>&1)"; al_rc=$?
  al_calls="$(grep -c . "$ST/calls")"
}
alarmed(){
  local want="$1" w; shift
  [ "$al_rc" -eq 0 ] && [ "$al_calls" -eq 1 ] || return 1
  for w in "api -X POST repos/acme/widget/statuses/$ST_SHA " "-f state=$want " "-f context=$al_ctx " \
    "-f target_url=https://github.com/acme/widget/actions/runs/4242" "$@"; do
    grep -qF -- "$w" "$ST/calls" || return 1
  done
}
COLD_WORDS="the cold cost case went unmeasured too long"
DRIFT_WORDS="the drafts gate cost check is red, and its run says why"
if [ -z "$al_body" ] || [ -z "$al_ctx" ]; then
  check "#5725 the trend alarm step was found to run, under a fixed name" "no run body or no CONTEXT under '$ALARM_STEP'"
else
  [ "$al_ctx" != "$st_ctx" ] \
    && check "#5725 the trend alarm has a name of its own, so it never replaces the status main's rule requires" ok \
    || check "#5725 the trend alarm has a name of its own, so it never replaces the status main's rule requires" "both are '$al_ctx'"
  bad=""
  alarm_run red green; alarmed failure "$COLD_WORDS" || bad="$bad a red streak: rc=$al_rc calls=[$(cat "$ST/calls")] $al_out;"
  grep -qF "$DRIFT_WORDS" "$ST/calls" && bad="$bad a red streak alone named the cost rows;"
  alarm_run green red; alarmed failure "$DRIFT_WORDS" || bad="$bad a red drift: rc=$al_rc calls=[$(cat "$ST/calls")] $al_out;"
  alarm_run red red; alarmed failure "$COLD_WORDS" "$DRIFT_WORDS" || bad="$bad both red: rc=$al_rc calls=[$(cat "$ST/calls")] $al_out;"
  desc="$(sed -n 's/.*-f description=\(.*\) -f target_url=.*/\1/p' "$ST/calls")"
  { [ -n "$desc" ] && [ "${#desc}" -le 140 ]; } || bad="$bad the longest description is ${#desc} characters, and GitHub takes 140;"
  alarm_run unmeasured red; alarmed failure "$DRIFT_WORDS" || bad="$bad red beside unmeasured: rc=$al_rc calls=[$(cat "$ST/calls")] $al_out;"
  [ -z "$bad" ] \
    && check "#5725 either cost trend alarm is posted red on main's commit, naming each one that is red" ok \
    || check "#5725 either cost trend alarm is posted red on main's commit, naming each one that is red" "${bad# }"
  bad=""
  alarm_run green green; alarmed success || bad="$bad both green: rc=$al_rc calls=[$(cat "$ST/calls")] $al_out;"
  [ -z "$bad" ] \
    && check "#5725 a run with both trends green posts a pass, which replaces a red one an earlier run of that commit left" ok \
    || check "#5725 a run with both trends green posts a pass, which replaces a red one an earlier run of that commit left" "${bad# }"
  bad=""
  for pair in "unmeasured|green" "green|unmeasured" "unmeasured|unmeasured" "|green" "green|"; do
    IFS='|' read -r cs cd <<< "$pair"
    alarm_run "$cs" "$cd"
    { [ "$al_rc" -eq 0 ] && [ "$al_calls" -eq 0 ] && grep -q 'not measured' <<< "$al_out"; } || bad="$bad streak '$cs' drift '$cd': rc=$al_rc calls=[$(cat "$ST/calls")] $al_out;"
  done
  [ -z "$bad" ] \
    && check "#5725 a run that did not measure both trends posts nothing and says so, so it never reads as an alarm that ended" ok \
    || check "#5725 a run that did not measure both trends posts nothing and says so, so it never reads as an alarm that ended" "${bad# }"
  FAKE_GH_FAIL=1 alarm_run green red
  { [ "$al_rc" -ne 0 ] && grep -q '::error title=' <<< "$al_out" && grep -q '403' <<< "$al_out" && grep -qF "$DRIFT_WORDS" <<< "$al_out"; } \
    && check "#5725 a red alarm GitHub refuses turns the fan in red, naming the alarm and what GitHub said" ok \
    || check "#5725 a red alarm GitHub refuses turns the fan in red, naming the alarm and what GitHub said" "rc=$al_rc $al_out"
  FAKE_GH_FAIL=1 alarm_run green green
  { [ "$al_rc" -eq 0 ] && grep -q '::warning title=' <<< "$al_out" && grep -q '403' <<< "$al_out"; } \
    && check "#5725 a pass GitHub refuses is a warning, since no alarm was lost" ok \
    || check "#5725 a pass GitHub refuses is a warning, since no alarm was lost" "rc=$al_rc $al_out"
  bad=""
  for sha in "" "refs/heads/main" "bbbb0000"; do
    alarm_run green red "$sha"
    { [ "$al_rc" -ne 0 ] && [ "$al_calls" -eq 0 ]; } || bad="$bad commit '$sha': rc=$al_rc calls=$al_calls;"
  done
  [ -z "$bad" ] \
    && check "#5725 a commit that is not a whole commit id gets no alarm, and the fan in is red" ok \
    || check "#5725 a commit that is not a whole commit id gets no alarm, and the fan in is red" "${bad# }"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
