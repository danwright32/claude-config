#!/usr/bin/env bash
# Tests for claim-issue.sh, the claim an orchestrating session posts on an issue before a builder
# starts on it (claude-config#3317).
#
# On 2026-11-19 two sessions, one on each Mac, built the same fix for #3285: a branch that exists
# only in a local worktree is invisible to the other Mac, and nothing on the issue said it was taken.
# The script does the three reads (claims on the issue, open pull requests built for it, remote
# branches naming its number) and posts the claim in one step, so the skill's rule is "dispatch only
# on exit 0". A pull request that only mentions the issue is a note, never a hold (section 3b).
# A claim names the session that made it, so two sessions on one Mac under one branch name are two
# claimants, and a branch or pull request under the claimed name is the caller's only when its own
# claim accounts for it (section 11, claude-config#3804).
#
# A stand in gh on PATH answers from fixtures this suite writes, so no test reaches GitHub or posts a
# comment on a real issue. The stand in returns what the real gh prints AFTER the script's --jq
# filter, which is the boundary these tests hold; the filters themselves were checked against the
# real repository (see the pull request). The reads of a branch's last own work are the exception
# (claude-config#5110): there the stand in holds GitHub's own JSON and runs the script's filter
# over it with jq, so the filter that decides is under test.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${CLAIM_ISSUE_SCRIPT:-$DIR/claim-issue.sh}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# A session registry nobody writes, for every run of the script that names none of its own, so no
# run reads this Mac's real registry. run points each case at a folder of that case's own.
export CLAUDE_SESSION_REGISTRY_DIR="$TMP/no-registry" CLAUDE_PROCESS_SESSIONS_DIR="$TMP/process-sessions"
mkdir -p "$CLAUDE_PROCESS_SESSIONS_DIR"
export GHA_FAKE_LOG_LIB="$DIR/../../hooks/gh-allowance-fixtures/fake-log.sh"
export GH_ALLOWANCE_STATE_DIR="$TMP/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $1"; [ -n "${2:-}" ] && printf '  output: %s\n' "$2"; return 0; }
has() { # has <description> <expected substring> <actual>
  if [[ "$3" == *"$2"* ]]; then ok; else bad "$1 (no '$2')" "$3"; fi
}
lacks() { # lacks <description> <forbidden substring> <actual>
  if [[ "$3" != *"$2"* ]]; then ok; else bad "$1 (holds '$2')" "$3"; fi
}
is() { # is <description> <expected> <actual>
  if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi
}

# ---- the stand in gh ----
mkdir -p "$TMP/bin"
cat >"$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Answers from the fixture folder $FAKE, and records every call in $FAKE/calls.
printf '%s\n' "$*" >>"$FAKE/calls"
# Under GH_DEBUG=api it logs the allowance GHA_FAKE_ALLOWANCE names, as gh does (gh-allowance.sh),
# or, on the call whose number $FAKE/floor_on_call holds, an allowance under the floor.
# Counted with builtins alone: some cases put a broken tool first on PATH.
. "$GHA_FAKE_LOG_LIB"
floor_on=""; calls_made=0
[ ! -e "$FAKE/floor_on_call" ] || IFS= read -r floor_on <"$FAKE/floor_on_call"
while IFS= read -r _; do calls_made=$((calls_made + 1)); done <"$FAKE/calls"
if [ -n "$floor_on" ] && [ "$floor_on" = "$calls_made" ]; then gha_fake_log core 100; else gha_fake_log; fi
case "$1 $2" in
  "issue view")
    [ -e "$FAKE/fail_issue" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
    [ -e "$FAKE/empty_issue" ] && exit 0
    echo "STATE $(cat "$FAKE/state" 2>/dev/null || echo OPEN)"
    cat "$FAKE/markers" 2>/dev/null
    # A lagging read path: what was posted shows from the read after the first one.
    [ -e "$FAKE/pending" ] && { cat "$FAKE/pending" >>"$FAKE/markers"; rm -f "$FAKE/pending"; }
    exit 0 ;;
  "pr list")
    [ -e "$FAKE/fail_pr" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
    cat "$FAKE/prs" 2>/dev/null
    exit 0 ;;
  "issue list")
    # The search for open issues carrying a claim, as the lapsed read's filter prints it: an
    # "ISSUE <number> <comment count>" line, then that issue's marker lines.
    [ -e "$FAKE/fail_search" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
    cat "$FAKE/claimed" 2>/dev/null
    exit 0 ;;
  "pr comment")
    # A note on a pull request: its number and body, kept as pr_posted.<n>.
    [ -e "$FAKE/fail_pr_post" ] && { echo "gh: could not post, simulated" >&2; exit 1; }
    num="$3"; body=""
    while [ $# -gt 0 ]; do
      [ "$1" = "--body-file" ] && body="$2"
      shift
    done
    [ -n "$body" ] || { echo "stand in gh: no --body-file" >&2; exit 1; }
    k=1
    while [ -e "$FAKE/pr_posted.$k" ]; do k=$((k + 1)); done
    { echo "PR $num"; cat "$body"; } >"$FAKE/pr_posted.$k"
    exit 0 ;;
  "issue comment")
    [ -e "$FAKE/fail_post" ] && { echo "gh: could not post, simulated" >&2; exit 1; }
    dest="$FAKE/markers"
    [ -e "$FAKE/lag" ] && dest="$FAKE/pending"
    [ -e "$FAKE/drop" ] && dest=/dev/null
    body=""
    while [ $# -gt 0 ]; do
      [ "$1" = "--body-file" ] && body="$2"
      shift
    done
    [ -n "$body" ] || { echo "stand in gh: no --body-file" >&2; exit 1; }
    k=1
    while [ -e "$FAKE/posted.$k" ]; do k=$((k + 1)); done
    cp "$body" "$FAKE/posted.$k"
    # Another session's claim that reached GitHub a moment before this one.
    [ -e "$FAKE/race" ] && { cat "$FAKE/race" >>"$FAKE/markers"; rm -f "$FAKE/race"; }
    # GitHub stamps a comment with its own clock, which is not always this Mac's.
    stamp="$CLAIM_NOW"
    [ -e "$FAKE/stamp" ] && stamp="$(cat "$FAKE/stamp")"
    while IFS= read -r line; do
      case "$line" in "<!-- orchestrate-"*) echo "$stamp $line" >>"$dest" ;; esac
    done <"$body"
    # Another session's claim that reached GitHub a moment after this one.
    [ -e "$FAKE/late" ] && { cat "$FAKE/late" >>"$FAKE/markers"; rm -f "$FAKE/late"; }
    # A write that landed but answered with an error, as a timeout or a 5xx can.
    [ -e "$FAKE/landed_but_failed" ] && { echo "gh: HTTP 504 simulated" >&2; exit 1; }
    exit 0 ;;
esac
if [ "$1" = api ]; then
  path=""; method=GET; input=""; jqf=""
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      -X) method="$2"; shift ;;
      --input) input="$2"; shift ;;
      --jq) jqf="$2"; shift ;;
      repos/*) path="$1" ;;
    esac
    shift
  done
  # For the reads of a branch's last own work the answer is GitHub's own JSON and the script's
  # --jq filter is run over it, never stood in for, so a filter that reads the wrong field fails
  # the case that needs the field (claude-config#5110).
  filtered() { # filtered <json>: prints what gh prints for that answer, and ends the call
    if [ -z "$jqf" ]; then printf '%s\n' "$1"; exit 0; fi
    printf '%s\n' "$1" | jq -r "$jqf" 2>"$FAKE/filter.err" ||
      { echo "gh: the filter failed on the answer: $(head -c 200 "$FAKE/filter.err" | tr '\n' ' ')" >&2; exit 1; }
    exit 0
  }
  # A fixture's time is epoch seconds; anything else is passed on as the text GitHub would have sent.
  ISO='def iso: if test("^[0-9]+$") then (tonumber | todate) else . end; '
  # commit_json <sha> <epoch> <parents...>: a commit as GitHub's git commits API gives it. Its
  # committer and signature are "<name>|<email>|<verified>" from committer.<sha> when a case wrote
  # one; else GitHub's own for a sha listed in github_made, and an unsigned one made on a Mac.
  commit_json() {
    local c="$1" at="$2" who="A Builder|builder@example.com|false"
    shift 2
    grep -q -x -F -- "$c" "$FAKE/github_made" 2>/dev/null && who="GitHub|noreply@github.com|true"
    [ -e "$FAKE/committer.$c" ] && who="$(cat "$FAKE/committer.$c")"
    jq -n "$ISO"'($who | split("|")) as $w | {sha: $sha, committer: {name: $w[0], email: $w[1], date: ($at | iso)}, author: {name: "A Builder", email: "builder@example.com", date: ($at | iso)}, verification: {verified: ($w[2] == "true"), reason: (if $w[2] == "true" then "valid" else "unsigned" end)}, parents: ($ARGS.positional | map({sha: .})), message: "x"}' \
      --arg sha "$c" --arg at "$at" --arg who "$who" --args "$@"
  }
  case "$path" in
    repos/*/branches\?*)
      [ -e "$FAKE/fail_branches" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
      cat "$FAKE/branches" 2>/dev/null
      exit 0 ;;
    repos/*/activity\?*)
      # A branch's pushes as GitHub's API gives them: the recorded answer raw_activity.json when a
      # case wrote one, else an entry for each "<branch> <epoch> [<kind> <before> <after>]" line
      # in pushes. A line that names no kind is a plain push of commits no case names.
      [ -e "$FAKE/fail_activity" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
      b="${path#*ref=refs/heads/}"; b="${b%%&*}"
      [ -e "$FAKE/raw_activity.json" ] && filtered "$(cat "$FAKE/raw_activity.json")"
      filtered "$(awk -v b="$b" '$1 == b { print $2, ($3 == "" ? "push" : $3), ($4 == "" ? "b0b0" : $4), ($5 == "" ? "a0a0" : $5) }' "$FAKE/pushes" 2>/dev/null |
        jq -R -n "$ISO"'[inputs | select(length > 0) | split(" ") | {ref: "refs/heads/x", activity_type: .[1], timestamp: (.[0] | iso), before: .[2], after: .[3]}]')" ;;
    repos/*/branches/*)
      # One branch as GitHub's API gives it: the recorded answer raw_branch.json when a case wrote
      # one, else its newest commit from a "<branch> <epoch> [<sha> <parents...>]" line in
      # commits. A line that names no sha is a commit with one parent.
      [ -e "$FAKE/fail_branch" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
      b="${path#repos/*/*/branches/}"
      [ -e "$FAKE/raw_branch.json" ] && filtered "$(cat "$FAKE/raw_branch.json")"
      line="$(awk -v b="$b" '$1 == b { print; exit }' "$FAKE/commits" 2>/dev/null)"
      [ -n "$line" ] || { echo "gh: Branch not found (HTTP 404)" >&2; exit 1; }
      read -r _ at c parents <<<"$line"
      [ -n "$c" ] || { c=c0c0; parents=d0d0; }
      # shellcheck disable=SC2086
      filtered "$(commit_json "$c" "$at" $parents | jq --arg b "$b" '{name: $b, commit: {sha, parents, commit: {committer, verification, message: "x"}, committer: {login: "someone"}}}')" ;;
    repos/*/git/commits/*)
      # One commit by its sha as GitHub's API gives it: the recorded answer raw_commit.<sha>.json
      # when a case wrote one, else from the file commit.<sha>, which holds "<epoch> <parents...>".
      [ -e "$FAKE/fail_commit" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
      c="${path##*/}"
      [ -e "$FAKE/raw_commit.$c.json" ] && filtered "$(cat "$FAKE/raw_commit.$c.json")"
      [ -e "$FAKE/commit.$c" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
      read -r at parents <"$FAKE/commit.$c"
      # shellcheck disable=SC2086
      filtered "$(commit_json "$c" "$at" $parents)" ;;
    repos/*/compare/HEAD...*)
      # A commit against the default branch as GitHub's API gives it: the recorded answer
      # raw_compare.<sha>.json when a case wrote one, else ahead by none for a sha listed in
      # in_base and ahead by 3 for any other.
      [ -e "$FAKE/fail_compare" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
      c="${path##*...}"
      [ -e "$FAKE/raw_compare.$c.json" ] && filtered "$(cat "$FAKE/raw_compare.$c.json")"
      if grep -q -x -F -- "$c" "$FAKE/in_base" 2>/dev/null; then
        filtered '{"status": "behind", "ahead_by": 0, "behind_by": 7, "total_commits": 0}'
      fi
      filtered '{"status": "ahead", "ahead_by": 3, "behind_by": 0, "total_commits": 3}' ;;
    repos/*/issues/comments/*)
      # One comment, by id: the bodies are the posted.<n> files this stand in wrote and any
      # comment.<id> file a case wrote. A PATCH rewrites that file and passes the edited body's
      # marker lines on to the issue view, as GitHub's read of the comment would.
      id="${path##*/}"
      f="$FAKE/comment.$id"; [ -e "$f" ] || f="$FAKE/posted.$id"
      [ -e "$f" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
      if [ "$method" = PATCH ]; then
        [ -e "$FAKE/fail_edit" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
        jq -j .body "$input" >"$f" || exit 1
        cp "$f" "$FAKE/edited.$id"
        while IFS= read -r line; do
          case "$line" in "<!-- orchestrate-renewed "*) echo "$CLAIM_NOW $line" >>"$FAKE/markers" ;; esac
        done <"$f"
      fi
      cat "$f"
      exit 0 ;;
    repos/*/issues/*/comments*)
      # The ids of the comments whose body holds the string the script's filter looks for.
      [ -e "$FAKE/fail_list" ] && { echo "gh: HTTP 502 simulated" >&2; exit 1; }
      m="${jqf#*contains(\"}"; m="${m%%\")*}"
      for f in "$FAKE"/posted.* "$FAKE"/comment.*; do
        [ -e "$f" ] && grep -q -F -- "$m" "$f" && echo "${f##*.}"
      done | sort -n
      exit 0 ;;
  esac
fi
echo "stand in gh: unexpected call: $*" >&2
exit 1
STUB
chmod +x "$TMP/bin/gh"

NOW=1795105539 # 2026-11-19 16:25:39 UTC, 11:25 AM ET
REPO=danwright32/claude-config
MINE=fix/3317-claim-before-building
# Which session is calling (claude-config#3804). Claude Code gives every command a session runs its
# id in CLAUDE_CODE_SESSION_ID, and a claim carries a short name made from it. SID and OSID are the
# short names of the two stand in ids below, written out and not computed here, so a change to how
# the short name is made (which would turn every live claim into a stranger's) fails this suite.
SESSION=11111111-2222-4333-8444-555555555555
OTHER_SESSION=99999999-8888-4777-8666-555555555555
SID=cf4c4732fd3b
OSID=89d07480e9d0
THIS_MAC=Daniels-MacBook-Pro-2
# marker <seconds ago> <claim|release> <branch> <host word>: one marker line as the stand in gh
# returns it. The host word is the Mac alone on a claim posted before claims named their session,
# and "<Mac>,session=<short name>" since.
marker() { echo "$((NOW - $1)) <!-- orchestrate-$2 branch=$3 host=$4 -->"; }
mine() { marker "$1" "$2" "${3:-$MINE}" "$THIS_MAC,session=$SID"; }     # this session's
theirs() { marker "$1" "$2" "${3:-$MINE}" "$THIS_MAC,session=$OSID"; }  # another session's, this Mac
unnamed() { marker "$1" "$2" "${3:-$MINE}" "${4:-$THIS_MAC}"; }         # no session recorded
case_n=0
new_case() { # a fresh fixture folder for each case
  case_n=$((case_n + 1))
  FAKE="$TMP/case$case_n"
  mkdir -p "$FAKE"
  : >"$FAKE/calls"
}
run() { # run <args...>   sets out and code
  # The session registry is the case's own folder, absent unless the case writes one.
  out="$(PATH="$TMP/bin:$PATH" FAKE="$FAKE" CLAIM_NOW="${NOW_OVERRIDE:-$NOW}" CLAIM_READBACK_WAIT=0 CLAIM_HOST="${HOST_OVERRIDE:-$THIS_MAC}" CLAUDE_CODE_SESSION_ID="${SESSION_OVERRIDE:-$SESSION}" CLAUDE_SESSION_REGISTRY_DIR="$FAKE/registry" bash "$SCRIPT" "$@" 2>&1)"
  code=$?
}
posted_count() { local n=0 f; for f in "$FAKE"/posted.*; do [ -e "$f" ] && n=$((n + 1)); done; echo "$n"; }

[ -x "$SCRIPT" ] && ok || bad "claim-issue.sh exists and is executable" "$SCRIPT"

# ---- 1. nobody holds it: the claim is posted and says where, when and which branch ----
new_case
echo "fix/9999-other-thing" >"$FAKE/branches"
printf '4000\tfix/4000-unrelated\tSomething else\tCloses #4000\n' >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "free issue: exit 0" 0 "$code"
has "free issue: says it is claimed" "CLAIMED" "$out"
is "free issue: one comment posted" 1 "$(posted_count)"
body="$(cat "$FAKE/posted.1" 2>/dev/null)"
has "claim names the Mac as Dan names it" "the personal MacBook" "$body"
has "claim gives the time in ET" "11:25 AM ET on 2026-11-19" "$body"
has "claim names the branch" "$MINE" "$body"
has "claim carries the marker a later check reads, naming the session that made it" "<!-- orchestrate-claim branch=$MINE host=$THIS_MAC,session=$SID -->" "$body"
lacks "claim never carries a session link" "claude.ai/code/session" "$body"
lacks "#3804 the claim never carries the session's own id, only the short name made from it" "$SESSION" "$body"
is "#3804 the sentence a person reads stays plain: the session is named in the marker alone" \
  "Claimed for building by an orchestrating session on the personal MacBook at 11:25 AM ET on 2026-11-19, on branch \`$MINE\`. Another session should not start on this issue while the claim stands. If the work is dropped or handed back unfinished, a release is posted here; a claim with no release stops counting after 24 hours." \
  "$(sed -n 1p "$FAKE/posted.1" 2>/dev/null)"
# Every version of this script before #3804 reads a marker only when it is exactly six words, the
# fifth starting host=. The session rides inside that word, so a Mac still on the earlier script
# reads the claim as another Mac's and holds; a seventh word would have hidden the claim from it.
is "#3804 the marker is still the six words an earlier version of the script reads" 1 \
  "$(awk 'NF == 5 && $1 == "<!--" && $2 == "orchestrate-claim" && $3 ~ /^branch=/ && $4 ~ /^host=/ && $5 == "-->"' "$FAKE/posted.1" 2>/dev/null | wc -l | tr -d ' ')"

# The work MacBook is named as Dan names it too.
new_case
HOST_OVERRIDE=Dans-MacBook-Pro run claim "$REPO" 3317 "$MINE"
has "work Mac claim names the work MacBook" "the work MacBook" "$(cat "$FAKE/posted.1" 2>/dev/null)"

# ---- 2. a claim by another session: not started, and it says who holds it ----
new_case
echo "$((NOW - 3600)) <!-- orchestrate-claim branch=fix/3317-other-try host=Dans-MacBook-Pro -->" >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "claimed elsewhere: exit 1" 1 "$code"
has "claimed elsewhere: says held" "HELD" "$out"
has "claimed elsewhere: names the Mac holding it" "the work MacBook" "$out"
has "claimed elsewhere: names the holder's branch" "fix/3317-other-try" "$out"
has "claimed elsewhere: gives the claim time in ET" "10:25 AM ET on 2026-11-19" "$out"
is "claimed elsewhere: nothing posted" 0 "$(posted_count)"

# A released claim no longer holds the issue.
new_case
{
  echo "$((NOW - 7200)) <!-- orchestrate-claim branch=fix/3317-other-try host=Dans-MacBook-Pro -->"
  echo "$((NOW - 3600)) <!-- orchestrate-release branch=fix/3317-other-try host=Dans-MacBook-Pro -->"
} >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "released claim: exit 0" 0 "$code"
is "released claim: our claim posted" 1 "$(posted_count)"

# A claim past the stale window with no release does not block, and is reported.
new_case
echo "$((NOW - 25 * 3600)) <!-- orchestrate-claim branch=fix/3317-old-try host=Dans-MacBook-Pro -->" >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "stale claim: exit 0" 0 "$code"
has "stale claim: reported as stale" "stale" "$out"
has "stale claim: names the stale branch" "fix/3317-old-try" "$out"

# Our own live claim: nothing new posted.
new_case
mine 600 claim >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "own claim: exit 0" 0 "$code"
has "own claim: says already claimed" "ALREADY CLAIMED" "$out"
is "own claim: nothing posted" 0 "$(posted_count)"

# The same branch name claimed from the other Mac is someone else's.
new_case
echo "$((NOW - 600)) <!-- orchestrate-claim branch=$MINE host=Dans-MacBook-Pro -->" >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "same branch from the other Mac: exit 1" 1 "$code"

# ---- 3. an open pull request naming the issue ----
new_case
printf '4100\tfix/steps-pane\tFix the pane\tCloses #3317 and more\n' >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "open PR naming it: exit 1" 1 "$code"
has "open PR naming it: names the pull request" "#4100" "$out"
is "open PR naming it: nothing posted" 0 "$(posted_count)"

new_case
printf '4101\tfix/3317-elsewhere\tA title\tno reference\n' >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "open PR whose branch names the number: exit 1" 1 "$code"

new_case
printf '4102\tfix/33170-other\tTouches #33170\tRefs #33171\n%s\t%s\t%s\t%s\n' 4103 "$MINE" "Ours" "Closes #3317" >"$FAKE/prs"
mine 600 claim >"$FAKE/markers" # what makes the pull request on our branch ours (section 11)
run claim "$REPO" 3317 "$MINE"
is "a longer number and our own branch's PR do not block: exit 0" 0 "$code"

# ---- 3b. a pull request that only mentions the issue does not hold it (claude-config#3788) ----
# On 2026-11-26 three priority p1 issues could not be started: #3576 was held by pull request 3570
# (built for #3319), #3578 by 3734 and 3693 (built for #3561 and #3600) and #3602 by 3713 (built
# for #3620). Each only mentioned the issue. The head, the title, the built for line and the
# mentioning sentence of each row are those pull requests' own, read from GitHub on 2026-11-26.
pr_row() { printf '%s\t%s\t%s\t%s\n' "$@"; } # pr_row <number> <head> <title> <body>
seen_prs() {
  pr_row 3570 fix/3319-browser-ipv6-check \
    "Network check: refuse the helper browser's reachability probe so a browser run can end clean (#3319)" \
    "Main now holds pull request 3593, which reads a run as \`unmeasured\` when the Mac did not write every sandbox report the check asked for (#3576). Closes #3319"
  pr_row 3734 feat/3561-warning-names-orphan-process \
    "Low space warning: name a long running process with no parent (#3561)" \
    "Part of #3561. Left: the time limit runner for an agent's generated commands (#3578), and the agent rules' sentence requiring it, which waits on that runner."
  pr_row 3693 fix/3600-python-i-warnings-dash \
    "Read input run after -i, a PYTHONWARNINGS module and a dash named script in the Slack drafts gate (#3600)" \
    "The time limit wrapper for a suite run was refused the same way (claude-config#3578), so the suites ran plainly. Closes #3600"
  pr_row 3713 fix/3620-typed-escaped-substitution \
    "Stop the design round guard holding an escaped substitution typed whole on a command line" \
    "The script text case 3611 fixed still passes (in the first \`#3620\` test, and the #3602 tests are unchanged but for the lines that pinned the typed whole case as held). Closes #3620"
}

new_case
seen_prs >"$FAKE/prs"
run claim "$REPO" 3578 fix/3578-time-limit-runner
is "#3788 a pull request that mentions the issue in passing: exit 0" 0 "$code"
has "#3788 mentioned in passing: the issue is claimed" "CLAIMED" "$out"
lacks "#3788 mentioned in passing: never says held" "HELD" "$out"
is "#3788 mentioned in passing: the claim is posted" 1 "$(posted_count)"
has "#3788 mentioned in passing: a note names the first pull request" "mentioned, not held: pull request #3734" "$out"
has "#3788 mentioned in passing: a note names the second, which wrote the repository's name before the number" "mentioned, not held: pull request #3693" "$out"
lacks "#3788 mentioned in passing: a pull request that never names the issue is not printed" "#3570" "$out"

for seen in 3576:3570 3602:3713; do
  new_case
  seen_prs >"$FAKE/prs"
  run check "$REPO" "${seen%%:*}" "fix/${seen%%:*}-mine"
  is "#3788 #${seen%%:*} mentioned by ${seen##*:}: check exits 0" 0 "$code"
  has "#3788 #${seen%%:*} mentioned by ${seen##*:}: check says free" "FREE" "$out"
  has "#3788 #${seen%%:*} mentioned by ${seen##*:}: the note names it" "mentioned, not held: pull request #${seen##*:}" "$out"
done

# The same four pull requests still hold the issues they are built for, by each route alone: the
# branch's number is taken out of each row here, so only the title or the body is left to hold.
unnumbered() { seen_prs | awk -F '\t' -v OFS='\t' '{ $2 = "feat/no-number-" NR; print }'; }
for built in 3319:3570 3561:3734 3600:3693 3620:3713; do
  new_case
  unnumbered >"$FAKE/prs"
  run claim "$REPO" "${built%%:*}" "fix/${built%%:*}-mine"
  is "#3788 #${built%%:*} is what ${built##*:} is built for: exit 1" 1 "$code"
  has "#3788 #${built%%:*} is what ${built##*:} is built for: says held" "HELD" "$out"
  has "#3788 #${built%%:*} is what ${built##*:} is built for: names it as the holder" "pull request: #${built##*:}" "$out"
  lacks "#3788 #${built%%:*} is what ${built##*:} is built for: the holder is not also a note" "mentioned, not held" "$out"
  is "#3788 #${built%%:*} is what ${built##*:} is built for: nothing posted" 0 "$(posted_count)"
done

# A held issue still prints the pull requests that only mention it, under the one that holds it.
new_case
{ pr_row 4120 fix/steps-pane "Fix the pane" "Closes #3317"; pr_row 4121 fix/other "Another" "See #3317 for the measurement."; } >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "#3788 one holds and one mentions: exit 1" 1 "$code"
has "#3788 one holds and one mentions: the holder is named" "pull request: #4120" "$out"
has "#3788 one holds and one mentions: the mention is a note" "mentioned, not held: pull request #4121" "$out"

# Each word that means built for, alone in a body with no number in the title or the branch. "Refs"
# is the repository's own word for a pull request built for an issue it will not close: 9 lines in
# the 300 pull requests merged before 2026-11-26, each naming the issue its branch names (#3500's
# sentences are the two used here). A colon, capitals and the repository written out all count.
holds_body() { # holds_body <description> <body>
  new_case
  pr_row 4130 feat/no-number "A title" "$2" >"$FAKE/prs"
  run check "$REPO" 3317 "$MINE"
  is "#3788 built for, by its body: $1: exit 1" 1 "$code"
  has "#3788 built for, by its body: $1: names the pull request" "pull request: #4130" "$out"
}
for word in close closes closed fix fixes fixed resolve resolves resolved Closes CLOSES "Part of" "part of" Refs; do
  holds_body "$word" "Some lines first. $word #3317"
done
holds_body "a keyword and a colon" "Closes: #3317"
holds_body "the keyword mid sentence" "This closes #3317, and the suite is unchanged."
holds_body "the repository written out in full" "Closes danwright32/claude-config#3317."
holds_body "the repository's name alone" "Part of claude-config#3317."
holds_body "It refs" "Because that point is open, this does not close issue #3475. It refs #3317."
holds_body "a mention first and the built for line after it" "Follows #3317's design. Part of #3317."

new_case
pr_row 4131 feat/no-number "Fix the pane (#3317)" "no reference" >"$FAKE/prs"
run check "$REPO" 3317 "$MINE"
is "#3788 built for, by its title: exit 1" 1 "$code"
has "#3788 built for, by its title: names the pull request" "pull request: #4131" "$out"

# What does not mean built for: each is a note, never a hold. The sentences are shapes read from
# the repository's own pull requests (the first three from #3489, #3776 and #3209).
notes_body() { # notes_body <description> <body>
  new_case
  pr_row 4140 feat/no-number "A title" "$2" >"$FAKE/prs"
  run check "$REPO" 3317 "$MINE"
  is "#3788 only a mention: $1: exit 0" 0 "$code"
  has "#3788 only a mention: $1: says free" "FREE" "$out"
  has "#3788 only a mention: $1: the note names the pull request" "mentioned, not held: pull request #4140 (feat/no-number)" "$out"
}
notes_body "a fix for" "A small fix for #3317 inside the existing helper reading."
notes_body "the keyword after the number" "The cost: the hole #3317 closed is open again."
notes_body "follow up to" "Follow up to #3317 (pull request #3199)."
notes_body "stacked on" "This branch is stacked on #3317, which changes the same part."
notes_body "a keyword inside a longer word" "It prefixes #3317 with the name."
notes_body "a keyword before another issue only" "Closes #4000. See #3317."
notes_body "another repository's issue of the same number" "Closes other/tool#3317."
notes_body "a fork's issue of the same number" "Closes someone/claude-config#3317."

# A longer number is neither a hold nor a note.
new_case
pr_row 4150 feat/no-number "Touches #33170" "Closes #33171 and part of #33172." >"$FAKE/prs"
run check "$REPO" 3317 "$MINE"
is "#3788 a longer number after a keyword: exit 0" 0 "$code"
lacks "#3788 a longer number after a keyword: no note either" "#4150" "$out"

# The pull request read failing beside a pull request that only mentions the issue is still a
# failed read: the note must never stand in for the answer.
new_case
seen_prs >"$FAKE/prs"
: >"$FAKE/fail_pr"
run claim "$REPO" 3578 fix/3578-time-limit-runner
is "#3788 the pull request read fails: exit 2" 2 "$code"
has "#3788 the pull request read fails: says it could not check" "COULD NOT CHECK" "$out"
lacks "#3788 the pull request read fails: never says claimed" "CLAIMED" "$out"
is "#3788 the pull request read fails: nothing posted" 0 "$(posted_count)"

# ---- 4. a remote branch naming its number ----
new_case
printf 'main\nfix/3317-someone-else\n' >"$FAKE/branches"
run claim "$REPO" 3317 "$MINE"
is "remote branch naming it: exit 1" 1 "$code"
has "remote branch naming it: names the branch" "fix/3317-someone-else" "$out"
is "remote branch naming it: nothing posted" 0 "$(posted_count)"

new_case
printf 'main\nfix/13317-x\nfix/33171-y\n%s\n' "$MINE" >"$FAKE/branches"
mine 600 claim >"$FAKE/markers" # what makes the remote branch of our name ours (section 11)
run claim "$REPO" 3317 "$MINE"
is "longer numbers and our own branch do not block: exit 0" 0 "$code"

# ---- 5. gh failing must never read as nobody holds it ----
for which in fail_issue fail_pr fail_branches empty_issue; do
  new_case
  : >"$FAKE/$which"
  run claim "$REPO" 3317 "$MINE"
  is "$which: exit 2" 2 "$code"
  has "$which: says it could not check" "COULD NOT CHECK" "$out"
  lacks "$which: never says free" "CLAIMED" "$out"
  is "$which: nothing posted" 0 "$(posted_count)"
done

# Under the GitHub allowance floor (#4841) the reads stop at the next call: exit 75, which like 2
# means do not start it, saying why, and nothing posted.
new_case
echo "fix/9999-other-thing" >"$FAKE/branches"
GHA_FAKE_ALLOWANCE="graphql 200" run claim "$REPO" 3317 "$MINE"
is "#4841 under the allowance floor: exit 75" 75 "$code"
has "#4841 ... says it could not check" "COULD NOT CHECK" "$out"
has "#4841 ... says it stopped for the allowance" "STOPPED FOR THE GITHUB ALLOWANCE" "$out"
lacks "#4841 ... never says free" "CLAIMED" "$out"
is "#4841 ... nothing posted" 0 "$(posted_count)"
is "#4841 ... after the one call that read it" 1 "$(grep -c . "$FAKE/calls")"

# The allowance going under the floor on the last read before the post: the claim is posted, and its
# read back is this run's own write, not a bulk read, so it is made and the claim is seen.
new_case
echo "fix/9999-other-thing" >"$FAKE/branches"
run claim "$REPO" 3317 "$MINE"
last_read="$(( $(grep -n -m 1 '^issue comment ' "$FAKE/calls" | cut -d: -f1) - 1 ))"
is "#4841 control: a claim reads GitHub before it posts" 1 "$([ "$last_read" -ge 1 ] && echo 1 || echo 0)"
new_case
echo "fix/9999-other-thing" >"$FAKE/branches"
echo "$last_read" >"$FAKE/floor_on_call"
run claim "$REPO" 3317 "$MINE"
is "#4841 the floor reached on the last read before the post: the claim stands, exit 0" 0 "$code"
has "#4841 ... and is seen on reading it back" "CLAIMED: $REPO#3317" "$out"
is "#4841 ... posted once" 1 "$(posted_count)"
has "#4841 ... the read back was made, after the post" "issue view" "$(sed -n "$((last_read + 2)),\$p" "$FAKE/calls")"

# The shared branch reader failing (node missing or broken) is a read that failed too.
new_case
mkdir -p "$TMP/badnode"
printf '#!/usr/bin/env bash\necho "node: simulated failure" >&2\nexit 1\n' >"$TMP/badnode/node"
chmod +x "$TMP/badnode/node"
echo "fix/3317-someone-else" >"$FAKE/branches"
out="$(PATH="$TMP/badnode:$TMP/bin:$PATH" FAKE="$FAKE" CLAIM_NOW="$NOW" CLAIM_HOST="$THIS_MAC" CLAUDE_CODE_SESSION_ID="$SESSION" bash "$SCRIPT" claim "$REPO" 3317 "$MINE" 2>&1)"
code=$?
is "branch reader fails: exit 2" 2 "$code"
has "branch reader fails: says it could not check" "COULD NOT CHECK" "$out"
is "branch reader fails: nothing posted" 0 "$(posted_count)"

# ---- 5b. a tool that reads what gh returned failing is a failed read too (claude-config#3788) ----
# gh answering is half of a read: awk picks the live claims out of the issue's marker lines, sed its
# state, cut and cat the branch names, grep which of them name the issue. Each of these failing left
# its answer empty, and an empty answer read as nobody holding the issue.
# break_tool <tool> <case pattern> [<case pattern left working>]: a stand in for one tool, first on
# PATH for run_broken, that fails when its arguments match and is the real tool otherwise. With the
# file break_after_post in the case's folder it also works until the claim has been posted.
break_tool() {
  local real
  real="$(command -v "$1")"
  rm -rf "$TMP/broken"
  mkdir -p "$TMP/broken"
  cat >"$TMP/broken/$1" <<STUB
#!/bin/bash
if [ -e "\$FAKE/break_after_post" ] && [ ! -e "\$FAKE/posted.1" ]; then exec "$real" "\$@"; fi
case "\$*" in
  ${3:-__no_exception__}) ;;
  $2) echo "$1: simulated failure" >&2; exit 2 ;;
esac
exec "$real" "\$@"
STUB
  chmod +x "$TMP/broken/$1"
}
run_broken() { # run_broken <args...>   as run, with the broken tool first on PATH
  out="$(PATH="$TMP/broken:$TMP/bin:$PATH" FAKE="$FAKE" CLAIM_NOW="$NOW" CLAIM_READBACK_WAIT=0 CLAIM_HOST="$THIS_MAC" CLAUDE_CODE_SESSION_ID="$SESSION" bash "$SCRIPT" "$@" 2>&1)"
  code=$?
}
could_not_check() { # could_not_check <description>   after a claim or a check
  is "#3788 $1: exit 2" 2 "$code"
  has "#3788 $1: says it could not check" "COULD NOT CHECK" "$out"
  has "#3788 $1: prints the tool's own error" "simulated failure" "$out"
  lacks "#3788 $1: never says free" "FREE" "$out"
  lacks "#3788 $1: never says claimed" "CLAIMED" "$out"
  lacks "#3788 $1: never says closed" "CLOSED" "$out"
  is "#3788 $1: nothing posted" 0 "$(posted_count)"
}
other_claim() { echo "$((NOW - 3600)) <!-- orchestrate-claim branch=fix/3317-other-try host=Dans-MacBook-Pro -->" >"$FAKE/markers"; }

# awk failing while another session holds a live claim: the claim cannot be seen, so nothing is known.
break_tool awk '*'
for mode in check claim; do
  new_case
  other_claim
  run_broken "$mode" "$REPO" 3317 "$MINE"
  could_not_check "the claims reader fails on a $mode of an issue another session holds"
done

# awk failing only on the read back: our claim is up and cannot be seen, so the release is named.
new_case
: >"$FAKE/break_after_post"
run_broken claim "$REPO" 3317 "$MINE"
is "#3788 the claims reader fails on the read back: exit 2" 2 "$code"
has "#3788 the claims reader fails on the read back: says it could not check" "COULD NOT CHECK" "$out"
has "#3788 the claims reader fails on the read back: names the release command" "claim-issue.sh release $REPO 3317 $MINE" "$out"
has "#3788 the claims reader fails on the read back: prints the tool's own error" "simulated failure" "$out"
lacks "#3788 the claims reader fails on the read back: never says claimed" "CLAIMED:" "$out"

# awk failing on a release: our claim cannot be seen, which is not the same as there being none.
new_case
mine 600 claim >"$FAKE/markers"
run_broken release "$REPO" 3317 "$MINE" "handed back unfinished"
is "#3788 the claims reader fails on a release: exit 2" 2 "$code"
has "#3788 the claims reader fails on a release: says it could not release" "COULD NOT RELEASE" "$out"
lacks "#3788 the claims reader fails on a release: never says there was nothing to release" "NOTHING TO RELEASE" "$out"
is "#3788 the claims reader fails on a release: nothing posted" 0 "$(posted_count)"

# sed failing on the issue's state: an unread state is not a closed issue.
break_tool sed '*STATE*'
new_case
run_broken claim "$REPO" 3317 "$MINE"
could_not_check "the state reader fails"

# cut failing on the pull requests' branches: a pull request that holds by its branch alone.
break_tool cut '*'
new_case
pr_row 4101 fix/3317-elsewhere "A title" "no reference" >"$FAKE/prs"
run_broken check "$REPO" 3317 "$MINE"
could_not_check "the pull request branch reader fails"

# cat failing on the remote branches the script saved (the stand in gh's own cat is left working).
break_tool cat '*/branches' '*/case[0-9]*/branches'
new_case
printf 'main\nfix/3317-someone-else\n' >"$FAKE/branches"
run_broken check "$REPO" 3317 "$MINE"
could_not_check "the remote branch reader fails"

# grep failing on which branches name the issue: an error is not the same as no match.
break_tool grep '*"-x -F"*'
new_case
printf 'main\nfix/3317-someone-else\n' >"$FAKE/branches"
run_broken check "$REPO" 3317 "$MINE"
could_not_check "the naming lookup fails"

# Each of those tools working, on the same fixtures, still gives the ordinary answers.
rm -rf "$TMP/broken"
new_case
printf 'main\nfix/3317-someone-else\n' >"$FAKE/branches"
run_broken check "$REPO" 3317 "$MINE"
is "#3788 no tool broken, a remote branch names it: exit 1" 1 "$code"
new_case
run_broken check "$REPO" 3317 "$MINE"
is "#3788 no tool broken, nothing holds it: exit 0" 0 "$code"
has "#3788 no tool broken, nothing holds it: says free" "FREE" "$out"

# The post itself failing: the claim's state is unknown, so the release command is named.
new_case
: >"$FAKE/fail_post"
run claim "$REPO" 3317 "$MINE"
is "post fails: exit 2" 2 "$code"
lacks "post fails: never says claimed" "CLAIMED:" "$out"
has "post fails: says a claim may still have landed" "may still have landed" "$out"
has "post fails: names the release command" "claim-issue.sh release $REPO 3317 $MINE" "$out"

# A post that answered with an error but landed is found on reading back, and holds.
new_case
: >"$FAKE/landed_but_failed"
run claim "$REPO" 3317 "$MINE"
is "post errored but landed: exit 0" 0 "$code"
has "post errored but landed: says claimed" "CLAIMED:" "$out"

# A read path that lags the write: the claim shows on the second read back.
new_case
: >"$FAKE/lag"
run claim "$REPO" 3317 "$MINE"
is "lagging read back: exit 0" 0 "$code"
has "lagging read back: says claimed" "CLAIMED:" "$out"
is "lagging read back: one comment posted" 1 "$(posted_count)"

# A claim that never shows on reading back: not started, and the release command named.
new_case
: >"$FAKE/drop"
run claim "$REPO" 3317 "$MINE"
is "claim never seen: exit 2" 2 "$code"
has "claim never seen: says it could not be seen" "could not be seen on reading it back 3 times" "$out"
has "claim never seen: names the release command" "claim-issue.sh release $REPO 3317 $MINE" "$out"

# ---- 6. two sessions racing: the earlier claim wins and ours is released ----
new_case
echo "$((NOW - 1)) <!-- orchestrate-claim branch=fix/3317-racer host=Dans-MacBook-Pro -->" >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "lost race: exit 1" 1 "$code"
has "lost race: names the winner" "fix/3317-racer" "$out"
is "lost race: our claim and its release posted" 2 "$(posted_count)"
has "lost race: second post is a release" "<!-- orchestrate-release branch=$MINE host=$THIS_MAC,session=$SID -->" "$(cat "$FAKE/posted.2" 2>/dev/null)"

# A lost race prints the pull requests that only mention the issue too (claude-config#3788).
new_case
echo "$((NOW - 1)) <!-- orchestrate-claim branch=fix/3317-racer host=Dans-MacBook-Pro -->" >"$FAKE/race"
pr_row 4160 fix/other "Another" "See #3317 for the measurement." >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "#3788 lost race beside a mention: exit 1" 1 "$code"
has "#3788 lost race beside a mention: the note is printed" "mentioned, not held: pull request #4160" "$out"

# ---- 7. a closed issue is not started ----
new_case
echo CLOSED >"$FAKE/state"
run claim "$REPO" 3317 "$MINE"
is "closed issue: exit 1" 1 "$code"
has "closed issue: says closed" "CLOSED" "$out"
is "closed issue: nothing posted" 0 "$(posted_count)"

# ---- 8. check posts nothing ----
new_case
run check "$REPO" 3317 "$MINE"
is "check on a free issue: exit 0" 0 "$code"
has "check on a free issue: says free" "FREE" "$out"
is "check: nothing posted" 0 "$(posted_count)"

# ---- 9. release ----
new_case
mine 600 claim >"$FAKE/markers"
run release "$REPO" 3317 "$MINE" "handed back at the context line"
is "release of our claim: exit 0" 0 "$code"
is "release of our claim: one comment posted" 1 "$(posted_count)"
rel="$(cat "$FAKE/posted.1" 2>/dev/null)"
has "release carries the marker" "<!-- orchestrate-release branch=$MINE host=$THIS_MAC,session=$SID -->" "$rel"
lacks "#3804 the release never carries the session's own id" "$SESSION" "$rel"
has "release gives the reason" "handed back at the context line" "$rel"
has "release gives the time in ET" "11:25 AM ET on 2026-11-19" "$rel"
lacks "release never carries a session link" "claude.ai/code/session" "$rel"

new_case
run release "$REPO" 3317 "$MINE" "dropped"
is "release with no claim of ours: exit 0" 0 "$code"
is "release with no claim of ours: nothing posted" 0 "$(posted_count)"

new_case
: >"$FAKE/fail_issue"
run release "$REPO" 3317 "$MINE" "dropped"
is "release when the read fails: exit 2" 2 "$code"
has "release when the read fails: says the claim still stands" "COULD NOT RELEASE" "$out"
lacks "release when the read fails: never says nothing was claimed" "nothing was claimed" "$out"

# ---- 10. bad arguments call nothing ----
new_case
run claim "$REPO" 33x7 "$MINE"
is "a bad issue number: exit 2" 2 "$code"
is "a bad issue number: gh never called" "" "$(cat "$FAKE/calls")"
new_case
run claim "$REPO" 3317 "has space"
is "a bad branch name: exit 2" 2 "$code"
new_case
run release "$REPO" 3317 "$MINE"
is "a release with no reason: exit 2" 2 "$code"

# ---- 11. two sessions on one Mac are two claimants (claude-config#3804) ----
# Until 2026-11-27 a claim was told from another session's by the Mac and the branch name alone, and
# branch names are written from the issue's title, so two sessions on one Mac reach the same name.
# Each case below was seen on the personal MacBook on 2026-11-26; the issue numbers, the branch name
# and the pull request number of the first are the real ones.

# 11a. #3674, about 8:25 PM ET: `claim` under another session's branch name, that session's claim
# live and its pull request 3701 open on the branch, answered ALREADY CLAIMED, exit 0, which the
# skill reads as "start the builder". That claim, like every claim posted before this change, named
# no session.
SEEN=fix/3674-launch-order-near-zero-swap
staged_3674() { # staged_3674 <marker line>: the issue as it stood, under the given claim
  new_case
  echo "$1" >"$FAKE/markers"
  pr_row 3701 "$SEEN" "Launch order: swap the near zero pair" "Closes #3674" >"$FAKE/prs"
  printf 'main\n%s\n' "$SEEN" >"$FAKE/branches"
}
for mode in claim check; do
  staged_3674 "$(unnamed $((23 * 3600)) claim "$SEEN")" # posted the day before, and still live
  run "$mode" "$REPO" 3674 "$SEEN"
  is "#3804 $mode under a branch another session claimed with no session recorded: exit 1" 1 "$code"
  has "#3804 $mode under a branch another session claimed with no session recorded: says held" "HELD" "$out"
  lacks "#3804 $mode under a branch another session claimed with no session recorded: never already claimed" "ALREADY CLAIMED" "$out"
  has "#3804 $mode under a branch another session claimed with no session recorded: says the claim names no session" "with no session recorded" "$out"
  has "#3804 $mode under a branch another session claimed with no session recorded: names its open pull request" "pull request: #3701" "$out"
  has "#3804 $mode under a branch another session claimed with no session recorded: says the pull request is not this session's" "which no claim of this session's accounts for" "$out"
  has "#3804 $mode under a branch another session claimed with no session recorded: says how to take it over on purpose" "claim-issue.sh takeover $REPO 3674 $SEEN \"<reason>\", then claim again" "$out"
  lacks "#3804 $mode under a branch another session claimed with no session recorded: never offers a plain release as the way" "claim-issue.sh release $REPO 3674" "$out"
  is "#3804 $mode under a branch another session claimed with no session recorded: nothing posted" 0 "$(posted_count)"
done

# The same with the other session named in its claim, as every claim is from now on. Its claim is
# its own to release, so no way to take it over is offered.
for mode in claim check; do
  staged_3674 "$(theirs 3600 claim "$SEEN")"
  run "$mode" "$REPO" 3674 "$SEEN"
  is "#3804 $mode under another session's branch name on this Mac: exit 1" 1 "$code"
  has "#3804 $mode under another session's branch name on this Mac: says held" "HELD" "$out"
  lacks "#3804 $mode under another session's branch name on this Mac: never already claimed" "ALREADY CLAIMED" "$out"
  has "#3804 $mode under another session's branch name on this Mac: says another session on this Mac holds it" "claim: another session on the personal MacBook claimed it at 10:25 AM ET on 2026-11-19, branch $SEEN" "$out"
  has "#3804 $mode under another session's branch name on this Mac: names its open pull request" "pull request: #3701" "$out"
  lacks "#3804 $mode under another session's branch name on this Mac: offers no take over" "then claim again" "$out"
  is "#3804 $mode under another session's branch name on this Mac: nothing posted" 0 "$(posted_count)"
done

# Another session's claim with nothing pushed yet holds as well: the claim alone is enough.
new_case
theirs 3600 claim >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "#3804 another session's claim on our branch name, nothing pushed: exit 1" 1 "$code"
lacks "#3804 another session's claim on our branch name, nothing pushed: never already claimed" "ALREADY CLAIMED" "$out"

# A claim from the other Mac that names no session is the other Mac's, and cannot be released from
# here, so no take over is offered.
new_case
unnamed 3600 claim "$MINE" Dans-MacBook-Pro >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "#3804 the other Mac's claim with no session recorded: exit 1" 1 "$code"
lacks "#3804 the other Mac's claim with no session recorded: offers no take over" "then claim again" "$out"

# 11b. The calling session's own claim, with its pull request open and its branch pushed: ALREADY
# CLAIMED, from `claim` and from `check`, and both are said to be its own.
for mode in claim check; do
  staged_3674 "$(mine 3600 claim "$SEEN")"
  run "$mode" "$REPO" 3674 "$SEEN"
  is "#3804 $mode by the session that holds the claim: exit 0" 0 "$code"
  has "#3804 $mode by the session that holds the claim: says already claimed" "ALREADY CLAIMED" "$out"
  has "#3804 $mode by the session that holds the claim: says the claim is this session's" "this session's claim on branch $SEEN" "$out"
  has "#3804 $mode by the session that holds the claim: says the pull request is its own" "this session's own, by its claim on the issue: pull request #3701 ($SEEN)" "$out"
  has "#3804 $mode by the session that holds the claim: says the remote branch is its own" "this session's own, by its claim on the issue: remote branch $SEEN" "$out"
  is "#3804 $mode by the session that holds the claim: nothing posted" 0 "$(posted_count)"
done

# A session is the same session after a compaction: Claude Code gives it the same id (measured, see
# the script's header, which also says what was and was not measured after a restart), so a second
# run of the script, which is a new process each time, finds the claim the first one posted.
new_case
run claim "$REPO" 3317 "$MINE"
has "#3804 first run: claimed" "CLAIMED:" "$out"
run claim "$REPO" 3317 "$MINE"
is "#3804 the same session, run again: exit 0" 0 "$code"
has "#3804 the same session, run again: says already claimed" "ALREADY CLAIMED" "$out"
is "#3804 the same session, run again: one comment posted in all" 1 "$(posted_count)"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "#3804 another session, same Mac and same branch name, after it: exit 1" 1 "$code"
has "#3804 another session, same Mac and same branch name, after it: says held" "HELD" "$out"
is "#3804 another session, same Mac and same branch name, after it: still one comment posted" 1 "$(posted_count)"

# This session's own claim under another branch name does not hold it: the claim call adds the
# branch to that claim (section 19, claude-config#4754).
new_case
mine 600 claim fix/3317-first-name >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "#4754 this session's claim under another branch name: exit 0" 0 "$code"
has "#4754 this session's claim under another branch name: the branch is claimed" "CLAIMED: $REPO#3317 for branch $MINE" "$out"
has "#4754 this session's claim under another branch name: says which claim it joined" "added to this session's claim on the issue, which now covers branches fix/3317-first-name and $MINE" "$out"

# 11c. #3546: `claim` under a branch name that already existed on GitHub (another session's pushed,
# unfinished build, with no pull request and no live claim) answered CLAIMED. A branch or a pull
# request under the name being claimed is this session's only when its own claim accounts for it.
for mode in claim check; do
  new_case
  printf 'main\nfix/3546-pushed-by-another\n' >"$FAKE/branches"
  run "$mode" "$REPO" 3546 fix/3546-pushed-by-another
  is "#3804 $mode under a branch name already on GitHub, no claim: exit 1" 1 "$code"
  has "#3804 $mode under a branch name already on GitHub, no claim: says held" "HELD" "$out"
  has "#3804 $mode under a branch name already on GitHub, no claim: names the branch as not this session's" "remote branch: fix/3546-pushed-by-another (the branch name being claimed, which no claim of this session's accounts for)" "$out"
  is "#3804 $mode under a branch name already on GitHub, no claim: nothing posted" 0 "$(posted_count)"
done

# The same when the name carries no issue number: a name already on GitHub that this session did
# not make is not a name to start a builder on.
new_case
printf 'main\nfeat/claim-names-session\n' >"$FAKE/branches"
run claim "$REPO" 3317 feat/claim-names-session
is "#3804 a claimed name with no number, already on GitHub: exit 1" 1 "$code"
has "#3804 a claimed name with no number, already on GitHub: names the branch" "remote branch: feat/claim-names-session" "$out"

new_case
pr_row 4170 feat/claim-names-session "A title" "no reference" >"$FAKE/prs"
run claim "$REPO" 3317 feat/claim-names-session
is "#3804 an open pull request on the claimed name, no claim: exit 1" 1 "$code"
has "#3804 an open pull request on the claimed name, no claim: names it as not this session's" "pull request: #4170 (feat/claim-names-session) A title (the branch name being claimed, which no claim of this session's accounts for)" "$out"
is "#3804 an open pull request on the claimed name, no claim: nothing posted" 0 "$(posted_count)"

# Another session's claim on the name went stale, with its branch pushed: the stale claim no longer
# holds, and the branch it pushed still does.
new_case
theirs $((25 * 3600)) claim >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
run claim "$REPO" 3317 "$MINE"
is "#3804 another session's stale claim and its pushed branch: exit 1" 1 "$code"
has "#3804 another session's stale claim and its pushed branch: the branch holds" "remote branch: $MINE (the branch name being claimed" "$out"
has "#3804 another session's stale claim and its pushed branch: the stale claim is printed" "stale claim" "$out"

# 11d. What accounts for a branch: this session's claim on that name, live or ended, when it was
# the one holding the issue. Its own stale claim, and its own released claim, still do.
new_case
mine $((25 * 3600)) claim >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
pr_row 4171 "$MINE" "Ours" "Closes #3317" >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "#3804 our own stale claim, our branch and pull request up: exit 0" 0 "$code"
has "#3804 our own stale claim, our branch and pull request up: a fresh claim is posted" "CLAIMED:" "$out"
is "#3804 our own stale claim, our branch and pull request up: one comment posted" 1 "$(posted_count)"

new_case
{ mine 7200 claim; mine 3600 release; } >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
run claim "$REPO" 3317 "$MINE"
is "#3804 our own released claim, our branch still up: exit 0" 0 "$code"
has "#3804 our own released claim, our branch still up: claimed again" "CLAIMED:" "$out"

# An earlier session claimed and released the name before this session claimed it: the later claim
# is the one that accounts for the branch.
new_case
{ theirs 90000 claim; theirs 89000 release; mine 88000 claim; } >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
run claim "$REPO" 3317 "$MINE"
is "#3804 an earlier session released the name before we claimed it: exit 0" 0 "$code"

# A claim that lost the race never held the issue, so it accounts for nothing: the winner's branch
# and pull request under the same name are still the winner's a day later, its claim gone stale.
new_case
{ theirs 90000 claim; mine 89999 claim; mine 89990 release; } >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
pr_row 4172 "$MINE" "The winner's" "Closes #3317" >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "#3804 the name's winner went stale, its pull request open: exit 1" 1 "$code"
has "#3804 the name's winner went stale, its pull request open: the pull request holds" "pull request: #4172" "$out"
is "#3804 the name's winner went stale, its pull request open: nothing posted" 0 "$(posted_count)"

# Losing the race to another session on this Mac under the same branch name: ours is released, by
# its session, and the winner's is left standing.
new_case
theirs 1 claim >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "#3804 lost race to a session on this Mac with the same branch name: exit 1" 1 "$code"
has "#3804 lost race to a session on this Mac with the same branch name: says held" "HELD" "$out"
is "#3804 lost race to a session on this Mac with the same branch name: our claim and its release posted" 2 "$(posted_count)"
has "#3804 lost race to a session on this Mac with the same branch name: the release names our session" "<!-- orchestrate-release branch=$MINE host=$THIS_MAC,session=$SID -->" "$(cat "$FAKE/posted.2" 2>/dev/null)"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 3317 "$MINE"
has "#3804 lost race to a session on this Mac with the same branch name: the winner still holds its claim" "ALREADY CLAIMED" "$out"

# 11e. A claim with no session recorded, and the two words that meet it. Nothing says whose such a
# claim is, and the skill's Finish step runs `release` for every claim a session believes it posted,
# so a plain `release` never ends one: until the review of this change it did, and a session that
# had wrongly been told ALREADY CLAIMED (the #3674 case) would have ended the other session's live
# claim with its routine release and been recorded as the one that took it over. Taking one over is
# a separate word, `takeover`, run on purpose by the session that knows the claim is its own.
staged_3674 "$(unnamed 3600 claim "$SEEN")"
run release "$REPO" 3674 "$SEEN" "the item ended without closing its issue"
is "#3804 a plain release under a claim with no session recorded: exit 1" 1 "$code"
has "#3804 a plain release under a claim with no session recorded: says not released" "NOT RELEASED:" "$out"
has "#3804 a plain release under a claim with no session recorded: says the claim records no session" "records no session" "$out"
has "#3804 a plain release under a claim with no session recorded: says that claim still stands" "that claim still stands" "$out"
has "#3804 a plain release under a claim with no session recorded: names the command, only if the claim is its own" "only if that claim is this session's own, posted before claims named their session, run: claim-issue.sh takeover $REPO 3674 $SEEN \"<reason>\"" "$out"
is "#3804 a plain release under a claim with no session recorded: nothing posted" 0 "$(posted_count)"
# The claim it did not end still holds, for the caller and for any other session.
run claim "$REPO" 3674 "$SEEN"
is "#3804 a plain release under a claim with no session recorded, the claim after it: exit 1" 1 "$code"
has "#3804 a plain release under a claim with no session recorded, the claim after it: the claim still holds" "with no session recorded" "$out"
is "#3804 a plain release under a claim with no session recorded, the claim after it: nothing posted" 0 "$(posted_count)"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 3674 "$SEEN"
is "#3804 a plain release under a claim with no session recorded, another session after it: exit 1" 1 "$code"
# The pull request and the branch in this fixture hold that session whatever became of the claim,
# so the exit code alone cannot fail for a claim the release wrongly ended. The line that names the
# claim can (second review of #3804, S3).
has "#3804 a plain release under a claim with no session recorded, another session after it: held by the claim" "branch $SEEN, with no session recorded, so it is not taken for this session's own" "$out"

# The take over, on purpose: `takeover`, then a claim.
staged_3674 "$(unnamed 3600 claim "$SEEN")"
run takeover "$REPO" 3674 "$SEEN" "taking over this session's own claim, posted before claims named their session"
is "#3804 take over: exit 0" 0 "$code"
has "#3804 take over: says taken over" "TAKEN OVER:" "$out"
has "#3804 take over: says the claim had no session recorded" "no session recorded" "$out"
has "#3804 take over: says the branch name passes to this session" "counts the branch and its pull request as its own" "$out"
is "#3804 take over: one comment posted" 1 "$(posted_count)"
rel="$(cat "$FAKE/posted.1" 2>/dev/null)"
has "#3804 take over: ends the claim in the words it was posted in" "<!-- orchestrate-release branch=$SEEN host=$THIS_MAC -->" "$rel"
has "#3804 take over: names the session that took it over" "<!-- orchestrate-release branch=$SEEN host=$THIS_MAC,session=$SID -->" "$rel"
has "#3804 take over: the comment gives the reason" "taking over this session's own claim" "$rel"
run claim "$REPO" 3674 "$SEEN"
is "#3804 take over, the claim after it: exit 0" 0 "$code"
has "#3804 take over, the claim after it: claimed" "CLAIMED:" "$out"
has "#3804 take over, the claim after it: the pull request is now this session's" "this session's own, by its claim on the issue: pull request #3701" "$out"
is "#3804 take over, the claim after it: the take over and the claim posted" 2 "$(posted_count)"
# Another session that did not take it over is still held, by the claim and by the pull request.
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3674 "$SEEN"
is "#3804 take over, a third session afterwards: exit 1" 1 "$code"

# The same claim gone stale: it no longer holds, the pull request under its name still does, the
# way to take it over is still said, a plain release still leaves it alone, and the take over
# still works.
staged_3674 "$(unnamed $((25 * 3600)) claim "$SEEN")"
run claim "$REPO" 3674 "$SEEN"
is "#3804 a stale claim with no session recorded, its pull request open: exit 1" 1 "$code"
has "#3804 a stale claim with no session recorded, its pull request open: the pull request holds" "pull request: #3701" "$out"
has "#3804 a stale claim with no session recorded, its pull request open: says how to take it over" "claim-issue.sh takeover $REPO 3674 $SEEN \"<reason>\", then claim again" "$out"
run release "$REPO" 3674 "$SEEN" "the item ended without closing its issue"
is "#3804 a plain release under a stale claim with no session recorded: exit 1" 1 "$code"
is "#3804 a plain release under a stale claim with no session recorded: nothing posted" 0 "$(posted_count)"
run claim "$REPO" 3674 "$SEEN"
is "#3804 a plain release under a stale claim with no session recorded, the claim after it: still exit 1" 1 "$code"
run takeover "$REPO" 3674 "$SEEN" "taking over this session's own claim"
is "#3804 a stale claim with no session recorded, the take over: exit 0" 0 "$code"
run claim "$REPO" 3674 "$SEEN"
is "#3804 a stale claim with no session recorded, taken over: exit 0" 0 "$code"

# `takeover` never ends another session's claim while it counts (it ends one that has lapsed, on Dan's
# decision, since #4598: section 17). Under a live claim that names another session it posts nothing,
# and says only that session can release it.
new_case
theirs 600 claim >"$FAKE/markers"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over under a claim that names another session: exit 1" 1 "$code"
has "#3804 take over under a claim that names another session: refused" "TAKE OVER REFUSED:" "$out"
has "#3804 take over under a claim that names another session: says only that session can release it" "another session on the personal MacBook holds a claim on that branch, and only that session can release it" "$out"
lacks "#3804 take over under a claim that names another session: never says taken over" "TAKEN OVER:" "$out"
is "#3804 take over under a claim that names another session: nothing posted" 0 "$(posted_count)"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 3317 "$MINE"
has "#3804 take over under a claim that names another session: that session still holds its claim" "ALREADY CLAIMED" "$out"

# Under the other Mac's claim with no session recorded: nothing, since it is the other Mac's.
new_case
unnamed 600 claim "$MINE" Dans-MacBook-Pro >"$FAKE/markers"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over under the other Mac's claim with no session recorded: exit 1" 1 "$code"
is "#3804 take over under the other Mac's claim with no session recorded: nothing posted" 0 "$(posted_count)"
run release "$REPO" 3317 "$MINE" "dropped"
# The answer is asserted, not only that nothing was posted: a release that took the other Mac's
# claim for one of this Mac's would post nothing either, and answer NOT RELEASED, exit 1 (second
# review of #3804, S3).
is "#3804 a plain release under the other Mac's claim with no session recorded: exit 0" 0 "$code"
has "#3804 a plain release under the other Mac's claim with no session recorded: nothing to release" "NOTHING TO RELEASE" "$out"
lacks "#3804 a plain release under the other Mac's claim with no session recorded: never not released" "NOT RELEASED" "$out"
lacks "#3804 a plain release under the other Mac's claim with no session recorded: offers no take over" "takeover" "$out"
is "#3804 a plain release under the other Mac's claim with no session recorded: nothing posted" 0 "$(posted_count)"

# Under this session's own claim, which names it: nothing to take over, and the claim stands.
new_case
mine 600 claim >"$FAKE/markers"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over under this session's own named claim: exit 1" 1 "$code"
has "#3804 take over under this session's own named claim: says release is the word for it" "this session's own claim on that branch names it and still stands: release ends it" "$out"
is "#3804 take over under this session's own named claim: nothing posted" 0 "$(posted_count)"
run claim "$REPO" 3317 "$MINE"
has "#3804 take over under this session's own named claim: the claim still stands" "ALREADY CLAIMED" "$out"

# With no claim at all, and with a claim under another branch name: nothing.
new_case
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over with no claim on the issue: exit 1" 1 "$code"
is "#3804 take over with no claim on the issue: nothing posted" 0 "$(posted_count)"
new_case
unnamed 600 claim fix/3317-another-name >"$FAKE/markers"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over names one branch, and a claim under another is left alone: exit 1" 1 "$code"
is "#3804 take over names one branch, and a claim under another is left alone: nothing posted" 0 "$(posted_count)"

# A take over needs a reason, a readable session and a read that worked, like a release.
new_case
unnamed 600 claim >"$FAKE/markers"
run takeover "$REPO" 3317 "$MINE"
is "#3804 take over with no reason: exit 2" 2 "$code"
is "#3804 take over with no reason: gh never called" "" "$(cat "$FAKE/calls")"
new_case
unnamed 600 claim >"$FAKE/markers"
: >"$FAKE/fail_issue"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over when the read fails: exit 2" 2 "$code"
has "#3804 take over when the read fails: says it could not take over" "COULD NOT TAKE OVER" "$out"
is "#3804 take over when the read fails: nothing posted" 0 "$(posted_count)"
new_case
unnamed 600 claim >"$FAKE/markers"
: >"$FAKE/fail_post"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over when the post fails: exit 2" 2 "$code"
has "#3804 take over when the post fails: says the claim still stands" "COULD NOT TAKE OVER: the take over was not posted" "$out"
lacks "#3804 take over when the post fails: never says taken over" "TAKEN OVER:" "$out"

# This session's own claim beside a stale claim with no session recorded, both on one branch name
# (it claimed once that one stopped counting). A plain release ends its own and leaves the other
# standing, and says so; until the review of this change it ended both.
new_case
{ unnamed $((25 * 3600)) claim; mine 600 claim; } >"$FAKE/markers"
run release "$REPO" 3317 "$MINE" "dropped"
is "#3804 a plain release of our claim beside one with no session recorded: exit 0" 0 "$code"
has "#3804 a plain release of our claim beside one with no session recorded: says released" "RELEASED:" "$out"
has "#3804 a plain release of our claim beside one with no session recorded: says the other still stands" "a claim on that branch that records no session still stands" "$out"
rel="$(cat "$FAKE/posted.1" 2>/dev/null)"
has "#3804 a plain release of our claim beside one with no session recorded: ends our claim" "<!-- orchestrate-release branch=$MINE host=$THIS_MAC,session=$SID -->" "$rel"
lacks "#3804 a plain release of our claim beside one with no session recorded: never ends the other" "<!-- orchestrate-release branch=$MINE host=$THIS_MAC -->" "$rel"
# A take over there ends both, since the line that names this session is this session's release
# as well, and it says so. The branch name was this session's already.
new_case
{ unnamed $((25 * 3600)) claim; mine 600 claim; } >"$FAKE/markers"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over beside our own claim on the same branch: exit 0" 0 "$code"
has "#3804 take over beside our own claim on the same branch: says our own claim ended with it" "this session's own claim on that branch ended with it" "$out"
has "#3804 take over beside our own claim on the same branch: says the name was ours already" "The branch name was this session's already" "$out"
run check "$REPO" 3317 "$MINE"
has "#3804 take over beside our own claim on the same branch: nothing is left standing" "FREE" "$out"

# Taking over a claim that never held the issue passes no branch name, and the answer says so
# rather than promising the branch.
new_case
{ theirs 9000 claim fix/3317-other-name; unnamed 8000 claim; theirs 7000 release fix/3317-other-name; } >"$FAKE/markers"
run takeover "$REPO" 3317 "$MINE" "taking over"
is "#3804 take over of a claim that never held the issue: exit 0" 0 "$code"
has "#3804 take over of a claim that never held the issue: says taken over" "TAKEN OVER:" "$out"
has "#3804 take over of a claim that never held the issue: says the branch name was not that claim's" "The branch name was not that claim's to pass on" "$out"
lacks "#3804 take over of a claim that never held the issue: never promises the branch" "counts the branch and its pull request as its own" "$out"

# A claim with no session recorded that an earlier version of the script released is not taken
# over by a later release: there is nothing left to release, and the branch stays not ours.
new_case
{ unnamed 7200 claim; unnamed 3600 release; } >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
run release "$REPO" 3317 "$MINE" "dropped"
has "#3804 a released claim with no session recorded: nothing to release" "NOTHING TO RELEASE" "$out"
is "#3804 a released claim with no session recorded: nothing posted" 0 "$(posted_count)"
run claim "$REPO" 3317 "$MINE"
is "#3804 a released claim with no session recorded, its branch still up: exit 1" 1 "$code"

# Only a release that ended the claim takes it over. This session's release of its own claim, one
# that lost the race to a claim with no session recorded, takes over nothing: a day later that
# claim's branch is still not ours.
new_case
{ unnamed 90000 claim; mine 89999 claim; mine 89990 release; } >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
run claim "$REPO" 3317 "$MINE"
is "#3804 our release of our own claim beside a claim with no session recorded: exit 1" 1 "$code"
has "#3804 our release of our own claim beside a claim with no session recorded: its branch holds" "remote branch: $MINE (the branch name being claimed" "$out"

# Taking over a claim that itself never held the issue (it was posted under another session's live
# claim) gives the name to nobody, and must not stop the name passing later: this session's next
# claim on it holds the issue, so the branch its builder then pushes is its own.
new_case
{
  theirs 9000 claim fix/3317-other-name
  unnamed 8000 claim
  theirs 7000 release fix/3317-other-name
  unnamed 6000 release
  mine 6000 release
  mine 5000 claim
} >"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
run claim "$REPO" 3317 "$MINE"
is "#3804 a claim after taking over one that never held the issue: exit 0" 0 "$code"
has "#3804 a claim after taking over one that never held the issue: already claimed" "ALREADY CLAIMED" "$out"
has "#3804 a claim after taking over one that never held the issue: the branch is its own" "this session's own, by its claim on the issue: remote branch $MINE" "$out"

# A release never ends another session's claim, and says whose it is.
new_case
theirs 600 claim >"$FAKE/markers"
run release "$REPO" 3317 "$MINE" "dropped"
is "#3804 release under another session's claim: exit 0" 0 "$code"
has "#3804 release under another session's claim: nothing to release" "NOTHING TO RELEASE" "$out"
has "#3804 release under another session's claim: says another session holds one" "another session on the personal MacBook holds a claim on that branch" "$out"
is "#3804 release under another session's claim: nothing posted" 0 "$(posted_count)"

# 11f. A session id that cannot be read: the script stops before it reads or posts anything. It
# never claims as nobody, and never reads another's claim as its own.
no_session() { # no_session <description> <args...>   after a run with the id missing or unusable
  local what="$1"
  shift
  is "#3804 $what: exit 2" 2 "$code"
  has "#3804 $what: says the session's id could not be read" "this session's id could not be read" "$out"
  lacks "#3804 $what: never says claimed" "CLAIMED" "$out"
  lacks "#3804 $what: never says free" "FREE" "$out"
  lacks "#3804 $what: never says released" "RELEASED:" "$out"
  is "#3804 $what: gh never called" "" "$(cat "$FAKE/calls")"
  is "#3804 $what: nothing posted" 0 "$(posted_count)"
}
run_without() { # run_without <args...>   as run, with no CLAUDE_CODE_SESSION_ID at all
  out="$(PATH="$TMP/bin:$PATH" FAKE="$FAKE" CLAIM_NOW="$NOW" CLAIM_READBACK_WAIT=0 CLAIM_HOST="$THIS_MAC" env -u CLAUDE_CODE_SESSION_ID bash "$SCRIPT" "$@" 2>&1)"
  code=$?
}
for mode in claim check; do
  new_case
  unnamed 600 claim >"$FAKE/markers" # a claim it must not take for its own
  run_without "$mode" "$REPO" 3317 "$MINE"
  no_session "no session id, $mode"
  has "#3804 no session id, $mode: says it could not check" "COULD NOT CHECK" "$out"
  has "#3804 no session id, $mode: names what was missing" "CLAUDE_CODE_SESSION_ID is not set" "$out"
done
new_case
mine 600 claim >"$FAKE/markers"
run_without release "$REPO" 3317 "$MINE" "dropped"
no_session "no session id, release"
has "#3804 no session id, release: says it could not release" "COULD NOT RELEASE" "$out"
new_case
unnamed 600 claim >"$FAKE/markers"
run_without takeover "$REPO" 3317 "$MINE" "taking over"
no_session "no session id, take over"
has "#3804 no session id, take over: says it could not take over" "COULD NOT TAKE OVER" "$out"

for odd in "x" "not an id" "; rm -rf /"; do
  new_case
  SESSION_OVERRIDE="$odd" run claim "$REPO" 3317 "$MINE"
  no_session "a session id that is not one ('$odd')"
  has "#3804 a session id that is not one ('$odd'): says so" "does not hold a session id" "$out"
done

# The tool that makes the short name failing is an id that could not be read too: its empty answer
# must never become a name every session shares.
break_tool shasum '*'
new_case
run_broken claim "$REPO" 3317 "$MINE"
no_session "the short name cannot be made"
has "#3804 the short name cannot be made: prints the tool's own error" "simulated failure" "$out"
rm -rf "$TMP/broken"

# ---- 12. a claim posted again takes the place of its latest post (review of #3804, F1) ----
# A session whose claim went stale with no release posts it again. Until the review of this change
# the new claim kept the place in the list of the stale one, so it read as posted first when another
# session's claim had landed a moment before it, and both sessions were told CLAIMED, exit 0.
# 12a to 12d are that case. 12e to 12h are the other way a claim is posted twice, a second run that
# never saw the first post, where the first post keeps its place (second review of #3804, S1).

# 12a. Seen from the session posting again: the other session's claim landed first, so ours loses,
# is released, and the winner keeps the issue.
new_case
mine $((25 * 3600)) claim >"$FAKE/markers"
theirs 1 claim >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "F1 a claim posted again over its own stale one, another session's landing first: exit 1" 1 "$code"
has "F1 a claim posted again over its own stale one, another session's landing first: says held" "HELD: another session claimed" "$out"
lacks "F1 a claim posted again over its own stale one, another session's landing first: never claimed" "CLAIMED:" "$out"
is "F1 a claim posted again over its own stale one, another session's landing first: our claim and its release posted" 2 "$(posted_count)"
has "F1 a claim posted again over its own stale one, another session's landing first: the second post is our release" "<!-- orchestrate-release branch=$MINE host=$THIS_MAC,session=$SID -->" "$(cat "$FAKE/posted.2" 2>/dev/null)"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 3317 "$MINE"
is "F1 a claim posted again over its own stale one, another session's landing first: the winner, exit 0" 0 "$code"
has "F1 a claim posted again over its own stale one, another session's landing first: the winner still holds its claim" "ALREADY CLAIMED" "$out"
# The second half: the winner's builder pushes the branch and opens its pull request. Both are the
# winner's own, so it is not held by them, and the session that lost is.
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
pr_row 4173 "$MINE" "The winner's" "Closes #3317" >"$FAKE/prs"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "F1 the winner, its branch and pull request up: exit 0" 0 "$code"
has "F1 the winner, its branch and pull request up: already claimed" "ALREADY CLAIMED" "$out"
has "F1 the winner, its branch and pull request up: the branch is its own" "this session's own, by its claim on the issue: remote branch $MINE" "$out"
has "F1 the winner, its branch and pull request up: the pull request is its own" "this session's own, by its claim on the issue: pull request #4173" "$out"
run claim "$REPO" 3317 "$MINE"
is "F1 the session that lost, the winner's branch up: exit 1" 1 "$code"
has "F1 the session that lost, the winner's branch up: the branch is not its own" "remote branch: $MINE (the branch name being claimed" "$out"

# 12b. Seen from the other session: its claim landed first, and the claim posted again over a stale
# one a moment after it. The earlier post wins. Until the fix this session released and the one
# posting again won, when this read came after its post, and both won when it came before.
new_case
theirs $((25 * 3600)) claim >"$FAKE/markers"
theirs 0 claim >"$FAKE/late"
run claim "$REPO" 3317 "$MINE"
is "F1 our claim landing before another session's posted again over its stale one: exit 0" 0 "$code"
has "F1 our claim landing before another session's posted again over its stale one: claimed" "CLAIMED:" "$out"
is "F1 our claim landing before another session's posted again over its stale one: only the claim posted" 1 "$(posted_count)"

# 12c. The same race with GitHub's clock a little behind this Mac's (the gap is the one this
# fixture sets below, not measured). By this Mac's clock the earlier claim is stale, so it is
# posted again; by the times GitHub stamps, the new post is still inside the stale window of the
# old one. The place must not depend on that: a session posts again only once it has judged its
# earlier claim over, and the other session's claim still landed first.
new_case
mine $((24 * 3600 + 10)) claim >"$FAKE/markers"
theirs 21 claim >"$FAKE/race"
echo "$((NOW - 20))" >"$FAKE/stamp"
run claim "$REPO" 3317 "$MINE"
is "F1 posted again with GitHub's clock behind, another session's landing first: exit 1" 1 "$code"
lacks "F1 posted again with GitHub's clock behind, another session's landing first: never claimed" "CLAIMED:" "$out"
is "F1 posted again with GitHub's clock behind, another session's landing first: our claim and its release posted" 2 "$(posted_count)"
# The second half of 12c is a gap the script still has, written down so the suite says what happens
# there, not because it is wanted (second review of #3804, S2). The place goes by a claim's latest
# post and the branch name by the times GitHub stamps, and by those times the winner's claim was
# posted while the stale claim still counted, so the name stays with the session that lost. The
# winner's builder pushes the branch and opens its pull request, and the winner is then held by
# both. If a later change gives the winner the name, these lines are the ones to turn round.
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
pr_row 4173 "$MINE" "The winner's" "Closes #3317" >"$FAKE/prs"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 3317 "$MINE"
is "S2 the clock case, the winner with its branch and pull request up: held, exit 1" 1 "$code"
has "S2 the clock case, the winner with its branch and pull request up: held by its own pull request" "pull request: #4173" "$out"
has "S2 the clock case, the winner with its branch and pull request up: the name is not its own" "(the branch name being claimed, which no claim of this session's accounts for)" "$out"
lacks "S2 the clock case, the winner with its branch and pull request up: never already claimed" "ALREADY CLAIMED" "$out"
is "S2 the clock case, the winner with its branch and pull request up: nothing more posted" 2 "$(posted_count)"
# It fails closed for a day: the session that lost is held by the winner's claim meanwhile.
run claim "$REPO" 3317 "$MINE"
is "S2 the clock case, the session that lost, the winner's claim live: exit 1" 1 "$code"
has "S2 the clock case, the session that lost, the winner's claim live: held by that claim" "claim: another session on the personal MacBook claimed it at" "$out"
# A day and an hour later the winner's claim is stale, which it could not refresh (every `claim` it
# ran was held by its own branch), and the session that lost is let in over the winner's open pull
# request and told that pull request is its own.
echo "$((NOW + 25 * 3600 - 20))" >"$FAKE/stamp"
NOW=$((NOW + 25 * 3600)) run claim "$REPO" 3317 "$MINE"
is "S2 the clock case, the session that lost, a day later, the winner's pull request open: exit 0" 0 "$code"
has "S2 the clock case, the session that lost, a day later, the winner's pull request open: claimed" "CLAIMED:" "$out"
has "S2 the clock case, the session that lost, a day later, the winner's pull request open: the pull request reads as its own" "this session's own, by its claim on the issue: pull request #4173" "$out"

# 12d. Nobody racing: a claim posted again over its own stale one is still claimed (section 11d has
# the same with its branch and pull request up).
new_case
mine $((25 * 3600)) claim >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "F1 a claim posted again over its own stale one, nobody racing: exit 0" 0 "$code"
has "F1 a claim posted again over its own stale one, nobody racing: claimed" "CLAIMED:" "$out"

# 12e. One session whose two `claim` runs overlap (second review of #3804, S1). The second run read
# the issue before the first run's claim could be seen, so it posted the claim again, and another
# session's claim landed between the two. The first run had already been told CLAIMED, so the place
# stays with its post: a claim posted again within AGAIN seconds of its own unreleased post, by the
# times GitHub stamps, was never judged over (that takes the stale window on the Mac's clock), it
# was only not seen. While every claim posted again took the place of its latest post, the session
# between was told CLAIMED too, after the first run already had been.
AGAIN=600 # the script's AGAIN_SECONDS, written out here so that a change to it fails the edge in 12h
THIRD="$THIS_MAC,session=0f1e2d3c4b5a" # a third session's host word, only ever a line in a fixture
# Seen from the first run: nothing there when it read, the other session's claim a moment after it.
new_case
theirs 0 claim >"$FAKE/late"
run claim "$REPO" 3317 "$MINE"
is "S1 the first of two overlapping runs: exit 0" 0 "$code"
# Seen from the session between. Comment 1 is the first run's, not yet to be seen when this session
# read the issue; comment 2 is this session's; comment 3 is the second run's, a second after it.
new_case
mine 2 claim >"$FAKE/race"
echo "$((NOW - 1))" >"$FAKE/stamp"
mine 0 claim >"$FAKE/late"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "S1 a session claiming between another's two overlapping runs: exit 1" 1 "$code"
has "S1 a session claiming between another's two overlapping runs: says held" "HELD: another session claimed" "$out"
lacks "S1 a session claiming between another's two overlapping runs: never claimed" "CLAIMED:" "$out"
is "S1 a session claiming between another's two overlapping runs: its claim and its release posted" 2 "$(posted_count)"
has "S1 a session claiming between another's two overlapping runs: the second post is its release" "<!-- orchestrate-release branch=$MINE host=$THIS_MAC,session=$OSID -->" "$(cat "$FAKE/posted.2" 2>/dev/null)"
# Seen from the second run: both earlier comments landed after it read the issue.
new_case
{ mine 2 claim; theirs 1 claim; } >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "S1 the second of two overlapping runs, another session's claim between them: exit 0" 0 "$code"
has "S1 the second of two overlapping runs, another session's claim between them: claimed" "CLAIMED:" "$out"
is "S1 the second of two overlapping runs, another session's claim between them: only the claim posted" 1 "$(posted_count)"
# Afterwards the session between has released, and the builder's branch and pull request are up.
# The place and the branch name are with the same session, so it is not held by them.
theirs 0 release >>"$FAKE/markers"
printf 'main\n%s\n' "$MINE" >"$FAKE/branches"
pr_row 4173 "$MINE" "The first run's" "Closes #3317" >"$FAKE/prs"
run claim "$REPO" 3317 "$MINE"
is "S1 the session that ran twice, its branch and pull request up: exit 0" 0 "$code"
has "S1 the session that ran twice, its branch and pull request up: already claimed" "ALREADY CLAIMED" "$out"
has "S1 the session that ran twice, its branch and pull request up: the pull request is its own" "this session's own, by its claim on the issue: pull request #4173" "$out"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "S1 the session between, afterwards: exit 1" 1 "$code"
has "S1 the session between, afterwards: held by the claim" "claim: another session on the personal MacBook claimed it at" "$out"

# 12f. Three sessions. Two claim between the overlapping runs: both are held by the first post.
new_case
mine 3 claim >"$FAKE/race"
echo "$((NOW - 2))" >"$FAKE/stamp"
{ marker 1 claim "$MINE" "$THIRD"; mine 0 claim; } >"$FAKE/late"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "S1 three sessions, the first of two claiming between the overlapping runs: exit 1" 1 "$code"
is "S1 three sessions, the first of two claiming between the overlapping runs: its claim and its release posted" 2 "$(posted_count)"
new_case
{ mine 3 claim; theirs 2 claim; marker 1 claim "$MINE" "$THIRD"; } >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "S1 three sessions, the second of the overlapping runs: exit 0" 0 "$code"
is "S1 three sessions, the second of the overlapping runs: only the claim posted" 1 "$(posted_count)"
# A third session's claim that landed before both runs is first, whatever the two runs do.
new_case
{ marker 3 claim "$MINE" "$THIRD"; mine 2 claim; } >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "S1 three sessions, another's claim before both overlapping runs: exit 1" 1 "$code"
has "S1 three sessions, another's claim before both overlapping runs: says held" "HELD: another session claimed" "$out"

# 12g. A release between the two posts ends the first, so the second is a new claim and takes its
# own place: a place is kept only for a claim no release has ended.
new_case
{ mine 3 claim; mine 2 release; } >"$FAKE/markers"
echo "$((NOW - 1))" >"$FAKE/stamp"
mine 0 claim >"$FAKE/late"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "S1 a release between the two posts, the session claiming after it: exit 0" 0 "$code"
has "S1 a release between the two posts, the session claiming after it: claimed" "CLAIMED:" "$out"
is "S1 a release between the two posts, the session claiming after it: only the claim posted" 1 "$(posted_count)"
new_case
{ mine 3 claim; mine 2 release; } >"$FAKE/markers"
theirs 1 claim >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "S1 a release between the two posts, the session posting again: exit 1" 1 "$code"
is "S1 a release between the two posts, the session posting again: its claim and its release posted" 2 "$(posted_count)"
# The same with the release landing after the other session's claim and before the second post.
new_case
mine 3 claim >"$FAKE/race"
echo "$((NOW - 2))" >"$FAKE/stamp"
{ mine 1 release; mine 0 claim; } >"$FAKE/late"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "S1 a release after the other session's claim and before the second post: exit 0" 0 "$code"
is "S1 a release after the other session's claim and before the second post: only the claim posted" 1 "$(posted_count)"

# 12h. The edge. AGAIN seconds apart, the second post keeps the first one's place. One second more
# and it takes its own, as a claim posted again over a stale one does (12a to 12c).
new_case
mine "$AGAIN" claim >"$FAKE/race"
echo "$((NOW - 1))" >"$FAKE/stamp"
mine 0 claim >"$FAKE/late"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "S1 the two posts $AGAIN seconds apart, the session between: exit 1" 1 "$code"
new_case
{ mine "$AGAIN" claim; theirs 1 claim; } >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "S1 the two posts $AGAIN seconds apart, the session posting again: exit 0" 0 "$code"
new_case
mine $((AGAIN + 1)) claim >"$FAKE/race"
echo "$((NOW - 1))" >"$FAKE/stamp"
mine 0 claim >"$FAKE/late"
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 3317 "$MINE"
is "S1 the two posts $((AGAIN + 1)) seconds apart, the session between: exit 0" 0 "$code"
new_case
{ mine $((AGAIN + 1)) claim; theirs 1 claim; } >"$FAKE/race"
run claim "$REPO" 3317 "$MINE"
is "S1 the two posts $((AGAIN + 1)) seconds apart, the session posting again: exit 1" 1 "$code"

# ---- 13. a session part that is not 12 hex digits names no session (review of #3804, F6) ----
# A host word is a Mac's name alone, or a Mac's name, ",session=" and exactly 12 lower case hex
# digits. Anything else is read whole as a Mac nobody is. Each word below is a near miss built from
# this session's own short name, so a reader that took the first 12 digits, or matched without
# anchoring or without minding case, would read the claim as this session's own or as one of this
# Mac's, and the release as ending this session's claim.
SID_CAPS="$(printf '%s' "$SID" | tr 'a-f' 'A-F')"
odd_words=(
  "$THIS_MAC,session=${SID}0"
  "$THIS_MAC,session=${SID:0:11}"
  "$THIS_MAC,session=$SID,session=$OSID"
  "$THIS_MAC,session=$OSID,session=$SID"
  ",session=$SID"
  "$THIS_MAC,session=$SID_CAPS"
  "$THIS_MAC,session="
  "$THIS_MAC,x,session=$SID"
)
odd_names=(
  "13 hex digits"
  "11 hex digits"
  "two session parts, ours first"
  "two session parts, ours last"
  "an empty Mac name"
  "capital hex"
  "an empty session"
  "a comma in the Mac name"
)
[ "$SID_CAPS" != "$SID" ] && ok || bad "F6 the capital form of the short name differs from it" "$SID_CAPS"
i=0
while [ "$i" -lt "${#odd_words[@]}" ]; do
  word="${odd_words[$i]}"
  what="F6 a session part that is ${odd_names[$i]}"
  i=$((i + 1))

  # As a claim: it holds, as a Mac nobody here is, and is never this session's own.
  new_case
  marker 600 claim "$MINE" "$word" >"$FAKE/markers"
  run claim "$REPO" 3317 "$MINE"
  is "$what, claim under it: exit 1" 1 "$code"
  has "$what, claim under it: says held" "HELD" "$out"
  lacks "$what, claim under it: never already claimed" "ALREADY CLAIMED" "$out"
  has "$what, claim under it: read whole, as a Mac nobody is" "claim: the Mac named $word claimed it at" "$out"
  lacks "$what, claim under it: offers no take over" "then claim again" "$out"
  is "$what, claim under it: nothing posted" 0 "$(posted_count)"

  # As a claim: neither a release nor a take over from this session ends it.
  run release "$REPO" 3317 "$MINE" "dropped"
  is "$what, release under it: exit 0" 0 "$code"
  has "$what, release under it: nothing to release" "NOTHING TO RELEASE" "$out"
  lacks "$what, release under it: not read as a session on this Mac" "another session on" "$out"
  is "$what, release under it: nothing posted" 0 "$(posted_count)"
  run takeover "$REPO" 3317 "$MINE" "taking over"
  is "$what, take over under it: exit 1" 1 "$code"
  is "$what, take over under it: nothing posted" 0 "$(posted_count)"

  # As a release: it does not end this session's claim, which still stands.
  new_case
  { mine 600 claim; marker 300 release "$MINE" "$word"; } >"$FAKE/markers"
  run claim "$REPO" 3317 "$MINE"
  is "$what, as a release beside our claim: exit 0" 0 "$code"
  has "$what, as a release beside our claim: our claim still stands" "ALREADY CLAIMED" "$out"
  is "$what, as a release beside our claim: nothing posted" 0 "$(posted_count)"
  # Nor a claim from this Mac with no session recorded, which still holds.
  new_case
  { unnamed 600 claim; marker 300 release "$MINE" "$word"; } >"$FAKE/markers"
  run check "$REPO" 3317 "$MINE"
  is "$what, as a release beside a claim with no session recorded: exit 1" 1 "$code"
  has "$what, as a release beside a claim with no session recorded: that claim still holds" "with no session recorded" "$out"
done

# ---- 14. a claim renewed by its own session counts from the renewal (claude-config#4040) ----
# renewed <seconds ago the claim was posted> <seconds ago it was renewed> <host word> [branch]: the
# marker line a renewal adds to the claim comment, as the stand in gh returns it.
renewed() { echo "$((NOW - $1)) <!-- orchestrate-renewed branch=${4:-$MINE} host=$3 at=$((NOW - $2)) -->"; }
OTHER_MAC_WORD="Dans-MacBook-Pro,session=$OSID"

# 14a. Read: posted 30 hours ago and renewed 2 hours ago, it holds for another session. The times
# in section 14 are fixture times this suite sets, not measured.
new_case
{ marker 108000 claim "$MINE" "$OTHER_MAC_WORD"; renewed 108000 7200 "$OTHER_MAC_WORD"; } >"$FAKE/markers"
run check "$REPO" 3317 fix/3317-second-try
is "#4040 a claim posted 30 hours ago and renewed 2 hours ago: exit 1" 1 "$code"
has "#4040 a claim posted 30 hours ago and renewed 2 hours ago: held" "HELD" "$out"
has "#4040 a renewed claim says when it was renewed" "renewed at 9:25 AM ET on 2026-11-19" "$out"
lacks "#4040 a renewed claim is not printed stale" "stale claim" "$out"
# The same claim, never renewed, is stale and does not hold: the control for 14a.
new_case
marker 108000 claim "$MINE" "$OTHER_MAC_WORD" >"$FAKE/markers"
run check "$REPO" 3317 fix/3317-second-try
is "#4040 the same claim never renewed: exit 0" 0 "$code"
has "#4040 the same claim never renewed: stale" "stale claim" "$out"
# A renewal older than the window is stale too.
new_case
{ marker 108000 claim "$MINE" "$OTHER_MAC_WORD"; renewed 108000 90000 "$OTHER_MAC_WORD"; } >"$FAKE/markers"
run check "$REPO" 3317 fix/3317-second-try
is "#4040 a claim renewed 25 hours ago: exit 0" 0 "$code"
has "#4040 a claim renewed 25 hours ago: stale" "stale claim" "$out"
# A renewal names its claim: one naming another session, or another branch, renews nothing.
new_case
{ marker 108000 claim "$MINE" "$OTHER_MAC_WORD"; renewed 108000 7200 "Dans-MacBook-Pro,session=$SID"; renewed 108000 7200 "$OTHER_MAC_WORD" fix/3317-elsewhere; } >"$FAKE/markers"
run check "$REPO" 3317 fix/3317-second-try
is "#4040 a renewal naming another claim renews nothing: exit 0" 0 "$code"
has "#4040 a renewal naming another claim renews nothing: stale" "stale claim" "$out"
# A released claim stays released, whatever renewal it carried.
new_case
{ marker 108000 claim "$MINE" "$OTHER_MAC_WORD"; renewed 108000 7200 "$OTHER_MAC_WORD"; marker 3600 release "$MINE" "$OTHER_MAC_WORD"; } >"$FAKE/markers"
run check "$REPO" 3317 fix/3317-second-try
is "#4040 a renewed claim then released: exit 0" 0 "$code"
has "#4040 a renewed claim then released: free" "FREE" "$out"

# 14b. Write then read: the session posts its claim 30 hours ago, runs claim again 10 hours ago
# while that claim is live, and another session checking now is held by it (fixture times, not
# measured).
new_case
NOW_OVERRIDE=$((NOW - 108000)) run claim "$REPO" 3317 "$MINE"
has "#4040 claim posted 30 hours ago" "CLAIMED:" "$out"
first_line="$(sed -n 1p "$FAKE/posted.1")"
NOW_OVERRIDE=$((NOW - 36000)) run claim "$REPO" 3317 "$MINE"
is "#4040 claim run again on its own live claim: exit 0" 0 "$code"
has "#4040 claim run again on its own live claim: renewed" "RENEWED" "$out"
has "#4040 the renewal says when the claim now counts from" "counts from 1:25 AM ET on 2026-11-19" "$out"
is "#4040 a renewal posts no new comment" 1 "$(posted_count)"
is "#4040 a renewal edits the claim comment" 1 "$(ls "$FAKE"/edited.* 2>/dev/null | wc -l | tr -d ' ')"
edited="$(cat "$FAKE/edited.1" 2>/dev/null)"
has "#4040 the edited comment keeps the claim marker" "<!-- orchestrate-claim branch=$MINE host=$THIS_MAC,session=$SID -->" "$edited"
has "#4040 the edited comment carries the renewal marker" "<!-- orchestrate-renewed branch=$MINE host=$THIS_MAC,session=$SID at=$((NOW - 36000)) -->" "$edited"
is "#4040 the edited comment keeps the sentence the claim was posted with" "$first_line" "$(sed -n 1p "$FAKE/edited.1")"
has "#4040 the edited comment says in words when it was renewed" "Renewed by the same session" "$edited"
# Every earlier version of this script reads a marker only when it is six words with the timestamp
# GitHub adds; the renewal line is not, so those versions pass over it and keep the claim's own time.
is "#4040 the renewal marker is never the six words an earlier version reads as a claim" 0 \
  "$(awk 'NF == 5 && $1 == "<!--" && $3 ~ /^branch=/ && $4 ~ /^host=/ && $5 == "-->" && $2 == "orchestrate-renewed"' "$FAKE/edited.1" | wc -l | tr -d ' ')"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 3317 fix/3317-second-try
is "#4040 another session, now, under the claim renewed 10 hours ago: exit 1" 1 "$code"
has "#4040 another session, now, under the claim renewed 10 hours ago: held" "HELD" "$out"
# Renewed again, the comment still carries one renewal and one sentence about it.
NOW_OVERRIDE=$((NOW - 3600)) run claim "$REPO" 3317 "$MINE"
has "#4040 renewed a second time" "RENEWED" "$out"
is "#4040 a second renewal leaves one renewal marker" 1 "$(grep -c 'orchestrate-renewed' "$FAKE/edited.1")"
is "#4040 a second renewal leaves one sentence about it" 1 "$(grep -c 'Renewed by the same session' "$FAKE/edited.1")"
has "#4040 a second renewal carries its own time" "at=$((NOW - 3600)) -->" "$(cat "$FAKE/edited.1")"
# The control for 14b: with no renewal, the claim posted 30 hours ago no longer holds (fixture
# times, not measured).
new_case
NOW_OVERRIDE=$((NOW - 108000)) run claim "$REPO" 3317 "$MINE"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 3317 fix/3317-second-try
is "#4040 the claim posted 30 hours ago, never renewed: another session is free" 0 "$code"

# 14c. A renewal that fails leaves the claim as it was, counted from its own time, and says so.
new_case
mine 3600 claim >"$FAKE/markers"
printf 'Claimed for building.\n\n%s\n' "<!-- orchestrate-claim branch=$MINE host=$THIS_MAC,session=$SID -->" >"$FAKE/comment.9001"
touch "$FAKE/fail_edit"
run claim "$REPO" 3317 "$MINE"
is "#4040 a renewal whose edit fails: exit 0, the claim still stands" 0 "$code"
has "#4040 a renewal whose edit fails: says not renewed" "NOT RENEWED" "$out"
has "#4040 a renewal whose edit fails: says the claim counts from its own time" "counts from 10:25 AM ET on 2026-11-19" "$out"
has "#4040 a renewal whose edit fails: gives gh's reason" "HTTP 502 simulated" "$out"
lacks "#4040 a renewal whose edit fails: never says renewed" ": RENEWED" "$out"
# No comment found carrying this session's claim: nothing edited, and it says so.
new_case
mine 3600 claim >"$FAKE/markers"
run claim "$REPO" 3317 "$MINE"
is "#4040 a renewal finding no claim comment: exit 0" 0 "$code"
has "#4040 a renewal finding no claim comment: says not renewed" "NOT RENEWED" "$out"
# The listing failing is a renewal that did not happen, never one that did.
new_case
mine 3600 claim >"$FAKE/markers"
printf 'Claimed.\n\n%s\n' "<!-- orchestrate-claim branch=$MINE host=$THIS_MAC,session=$SID -->" >"$FAKE/comment.9001"
touch "$FAKE/fail_list"
run claim "$REPO" 3317 "$MINE"
has "#4040 a renewal whose comment listing fails: says not renewed" "NOT RENEWED" "$out"
is "#4040 a renewal whose comment listing fails: nothing edited" 0 "$(ls "$FAKE"/edited.* 2>/dev/null | wc -l | tr -d ' ')"

# 14d. check never renews.
new_case
mine 3600 claim >"$FAKE/markers"
printf 'Claimed.\n\n%s\n' "<!-- orchestrate-claim branch=$MINE host=$THIS_MAC,session=$SID -->" >"$FAKE/comment.9001"
run check "$REPO" 3317 "$MINE"
has "#4040 check on its own claim: already claimed" "ALREADY CLAIMED" "$out"
lacks "#4040 check on its own claim: never renews" "RENEWED" "$out"
is "#4040 check on its own claim: nothing edited" 0 "$(ls "$FAKE"/edited.* 2>/dev/null | wc -l | tr -d ' ')"

# ---- 15. a claim whose session has closed on this Mac does not hold (claude-config#4040) ----
# reg <session id> <ms before NOW it was last seen> [closed]: one session registry record.
reg() {
  mkdir -p "$FAKE/registry"
  local closed=null
  [ "${3:-}" = closed ] && closed=$((NOW * 1000 - $2))
  printf '{"sessionId":"%s","lastSeen":%s,"closedAt":%s}\n' "$1" "$((NOW * 1000 - $2))" "$closed" >"$FAKE/registry/$1.json"
}
new_case
reg "$SESSION" 10000
reg "$OTHER_SESSION" 600000
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#6115 no process record of the session asking: a claim whose session has gone quiet holds, exit 1" 1 "$code"
has "#6115 no process record of the session asking: says what the records lack" "name no running process for session" "$out"
lacks "#6115 no process record of the session asking: never stale" "stale claim" "$out"
printf '{"pid":%s,"sessionId":"%s"}\n' "$$" "$SESSION" >"$CLAUDE_PROCESS_SESSIONS_DIR/$$.json"
new_case
reg "$SESSION" 10000
reg "$OTHER_SESSION" 60000 closed
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 another session's claim on this Mac, that session closed: exit 0" 0 "$code"
has "#4040 another session's claim on this Mac, that session closed: free" "FREE" "$out"
has "#4040 another session's claim on this Mac, that session closed: printed stale with the reason" "its session has closed on this Mac" "$out"
has "#4040 another session's claim on this Mac, that session closed: names the claim" "fix/3317-their-try" "$out"
run claim "$REPO" 3317 "$MINE"
is "#4040 claim under a claim whose session closed: exit 0" 0 "$code"
has "#4040 claim under a claim whose session closed: claimed" "CLAIMED:" "$out"
new_case
reg "$SESSION" 10000
reg "$OTHER_SESSION" 600000
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 the session behind the claim silent for ten minutes: exit 0" 0 "$code"
has "#4040 the session behind the claim silent for ten minutes: says so" "silent for 10 minutes" "$out"
# Its record moved to the archive, which the registry does an hour after a session ends.
new_case
reg "$SESSION" 10000
mkdir -p "$FAKE/sessions-archive/2026-11-19"
printf '{"sessionId":"%s","lastSeen":1,"closedAt":1}\n' "$OTHER_SESSION" >"$FAKE/sessions-archive/2026-11-19/$OTHER_SESSION.json"
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 the session behind the claim archived: exit 0" 0 "$code"
has "#4040 the session behind the claim archived: says so" "its record was archived" "$out"
lacks "#4040 the reason never prints a session id" "$OTHER_SESSION" "$out"
# In neither the registry nor its archive: nothing says it ended (a session that never registered
# is still running), so it holds.
new_case
reg "$SESSION" 10000
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 the session behind the claim found nowhere: exit 1" 1 "$code"
has "#4040 the session behind the claim found nowhere: says why it counts" "not in the session registry or its archive" "$out"
# Open: it holds.
new_case
reg "$SESSION" 10000
reg "$OTHER_SESSION" 10000
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 the session behind the claim open: exit 1" 1 "$code"
lacks "#4040 the session behind the claim open: not stale" "stale claim" "$out"
# The registry cannot be read: the claim holds as it always did, and it says so.
new_case
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 no session registry to read: exit 1" 1 "$code"
has "#4040 no session registry to read: says the registry could not be read" "could not be read" "$out"
lacks "#4040 no session registry to read: never stale" "stale claim" "$out"
# A registry that does not show the calling session open is not believed about any other.
new_case
reg "$OTHER_SESSION" 60000 closed
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 a registry that does not show this session open: exit 1" 1 "$code"
has "#4040 a registry that does not show this session open: says so" "does not show this session open" "$out"
# A record that cannot be read is unknown, and the claim holds.
new_case
reg "$SESSION" 10000
mkdir -p "$FAKE/registry"; echo "{not json" >"$FAKE/registry/$OTHER_SESSION.json"
theirs 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 the record behind the claim unreadable: exit 1" 1 "$code"
# The registry is this Mac's own: a claim from the other Mac keeps today's behavior.
new_case
reg "$SESSION" 10000
reg "$OTHER_SESSION" 60000 closed
marker 600 claim fix/3317-their-try "$OTHER_MAC_WORD" >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 the other Mac's claim, whatever this Mac's registry says: exit 1" 1 "$code"
# A claim from this Mac that records no session cannot be looked up, and holds.
new_case
reg "$SESSION" 10000
unnamed 600 claim fix/3317-their-try >"$FAKE/markers"
run check "$REPO" 3317 "$MINE"
is "#4040 a claim with no session recorded, registry readable: exit 1" 1 "$code"

# ---- 16. a held pull request or branch says how long ago its last commit was (claude-config#4040) ----
new_case
printf '4100\tfix/steps-pane\tFix the pane\tCloses #3317\n' >"$FAKE/prs"
echo "fix/steps-pane $((NOW - 3 * 86400))" >"$FAKE/commits"
run check "$REPO" 3317 "$MINE"
is "#4040 a held pull request: exit 1" 1 "$code"
has "#4040 a held pull request names its last commit's age" "pull request: #4100 (fix/steps-pane) Fix the pane, last commit 3 days ago" "$out"
new_case
echo "fix/3317-left-behind" >"$FAKE/branches"
echo "fix/3317-left-behind $((NOW - 5 * 3600))" >"$FAKE/commits"
run check "$REPO" 3317 "$MINE"
is "#4040 a held remote branch: exit 1" 1 "$code"
has "#4040 a held remote branch names its last commit's age" "remote branch: fix/3317-left-behind, last commit 5 hours ago" "$out"
# The branch under the very name being claimed, which no claim of this session's accounts for.
new_case
echo "$MINE" >"$FAKE/branches"
echo "$MINE $((NOW - 1800))" >"$FAKE/commits"
run check "$REPO" 3317 "$MINE"
has "#4040 a held branch under the claimed name names its last commit's age" "last commit 30 minutes ago" "$out"
# The time cannot be read: still held, and it says the time is unknown.
new_case
echo "fix/3317-left-behind" >"$FAKE/branches"
run check "$REPO" 3317 "$MINE"
is "#4040 a held branch whose last commit cannot be read: still exit 1" 1 "$code"
has "#4040 a held branch whose last commit cannot be read: says so" "last commit time could not be read" "$out"

# ---- 17. taking over another session's lapsed claim and its open pull request (claude-config#4598) ----
# On 2026-12-07 Dan chose to take over PR #4300 for #4036, on branch sleep/4036, whose claim another
# session posted on 2026-12-03 and never renewed. claim and check answered HELD for any branch name,
# and takeover answered NOTHING TO TAKE OVER, since it ended only a claim that records no session.
# The issue, branch and pull request numbers here are the real ones.
LAPSED=sleep/4036
staged_4036() { # staged_4036 <marker lines>: the issue under the given claims, its pull request open
  new_case
  printf '%s\n' "$1" >"$FAKE/markers"
  pr_row 4300 "$LAPSED" "Point program settings at a script that runs no git" "Closes #4036" >"$FAKE/prs"
  printf 'main\n%s\n' "$LAPSED" >"$FAKE/branches"
  echo "$LAPSED $((NOW - 4 * 86400))" >"$FAKE/commits"
  echo "$LAPSED $((NOW - 4 * 86400))" >"$FAKE/pushes"
}
pr_posted_count() { local n=0 f; for f in "$FAKE"/pr_posted.*; do [ -e "$f" ] && n=$((n + 1)); done; echo "$n"; }
WHY="Dan decided to take over this pull request"

# 17a. A stale claim by another session, with its pull request open and nothing pushed for days: the
# take over ends it, names this session, says so on the pull request, and the next claim is CLAIMED.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
run claim "$REPO" 4036 "$LAPSED"
is "#4598 before the take over: the pull request holds" 1 "$code"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 take over of a lapsed claim: exit 0" 0 "$code"
has "#4598 take over of a lapsed claim: says taken over" "TAKEN OVER:" "$out"
has "#4598 take over of a lapsed claim: says the claim lapsed" "no release or renewal for more than 24 hours" "$out"
has "#4598 take over of a lapsed claim: says the branch name passes to this session" "counts the branch and its pull request as its own" "$out"
has "#4598 take over of a lapsed claim: says the pull request was told" "pull request #4300" "$out"
is "#4598 take over of a lapsed claim: one comment on the issue" 1 "$(posted_count)"
rel="$(cat "$FAKE/posted.1" 2>/dev/null)"
has "#4598 take over of a lapsed claim: ends that session's claim in the words a release uses" "<!-- orchestrate-release branch=$LAPSED host=$THIS_MAC,session=$OSID -->" "$rel"
has "#4598 take over of a lapsed claim: a line names this session as the one that took it over, and whose it was" "<!-- orchestrate-takeover branch=$LAPSED host=$THIS_MAC,session=$SID from=$THIS_MAC,session=$OSID -->" "$rel"
has "#4598 take over of a lapsed claim: the comment reads as a release" "Released by a session on the personal MacBook at 11:25 AM ET on 2026-11-19" "$rel"
has "#4598 take over of a lapsed claim: the comment gives the reason" "$WHY" "$rel"
has "#4598 take over of a lapsed claim: the comment names this session" "session $SID" "$rel"
lacks "#4598 take over of a lapsed claim: the comment never carries a session link" "claude.ai/code/session" "$rel"
lacks "#4598 take over of a lapsed claim: the comment never carries the session's own id" "$SESSION" "$rel"
# An earlier version of the script reads a marker only when it is six words with the time, and its
# renewal rule only when the seventh is a renewal's, so the take over line is passed over there.
is "#4598 the take over line is seven words with the time, which an earlier version passes over" 1 \
  "$(awk 'NF == 6 && $1 == "<!--" && $2 == "orchestrate-takeover" && $6 == "-->"' "$FAKE/posted.1" 2>/dev/null | wc -l | tr -d ' ')"
is "#4598 take over of a lapsed claim: one note on the pull request" 1 "$(pr_posted_count)"
note="$(cat "$FAKE/pr_posted.1" 2>/dev/null)"
has "#4598 the pull request note is on that pull request" "PR 4300" "$note"
has "#4598 the pull request note names the issue whose claim was taken over" "#4036" "$note"
has "#4598 the pull request note says why" "$WHY" "$note"
has "#4598 the pull request note says the claim lapsed" "no release or renewal for more than 24 hours" "$note"
lacks "#4598 the pull request note never carries a session link" "claude.ai/code/session" "$note"
run claim "$REPO" 4036 "$LAPSED"
is "#4598 the claim after the take over: exit 0" 0 "$code"
has "#4598 the claim after the take over: claimed" "CLAIMED:" "$out"
has "#4598 the claim after the take over: the pull request is now this session's" "this session's own, by its claim on the issue: pull request #4300" "$out"
has "#4598 the claim after the take over: the branch is now this session's" "this session's own, by its claim on the issue: remote branch $LAPSED" "$out"
# The session whose claim was taken over is held by the new claim, like any other session.
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 4036 "$LAPSED"
is "#4598 the session taken over from, afterwards: held" 1 "$code"

# The other Mac's lapsed claim is another session's too, and is taken over the same way.
staged_4036 "$(marker $((30 * 3600)) claim "$LAPSED" "Dans-MacBook-Pro,session=$OSID")"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 take over of the other Mac's lapsed claim: exit 0" 0 "$code"
has "#4598 take over of the other Mac's lapsed claim: ends it in its own words" "<!-- orchestrate-release branch=$LAPSED host=Dans-MacBook-Pro,session=$OSID -->" "$(cat "$FAKE/posted.1" 2>/dev/null)"
run claim "$REPO" 4036 "$LAPSED"
is "#4598 the claim after taking over the other Mac's: exit 0" 0 "$code"

# A post on the pull request that fails leaves the take over done, and says so.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
: >"$FAKE/fail_pr_post"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 the pull request note fails: the take over still stands, exit 0" 0 "$code"
has "#4598 the pull request note fails: says taken over" "TAKEN OVER:" "$out"
has "#4598 the pull request note fails: says the note was not posted" "the note on pull request #4300 could not be posted" "$out"
# A post on the issue that fails takes nothing over and tells the pull request nothing.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
: >"$FAKE/fail_post"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 the issue post fails: exit 2" 2 "$code"
has "#4598 the issue post fails: says so" "COULD NOT TAKE OVER" "$out"
is "#4598 the issue post fails: nothing on the pull request" 0 "$(pr_posted_count)"

# 17b. A live claim by another session is never taken over: inside the stale window, or renewed since.
staged_4036 "$(theirs 3600 claim "$LAPSED")"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 take over of a live claim: exit 1" 1 "$code"
has "#4598 take over of a live claim: says it is still live" "TAKE OVER REFUSED:" "$out"
lacks "#4598 take over of a live claim: never the words that say it was taken over" "TAKEN OVER:" "$out"
has "#4598 take over of a live claim: says when it stops counting" "stops counting at 10:25 AM ET on 2026-11-20" "$out"
has "#4598 take over of a live claim: says only that session can release it" "only that session can release it" "$out"
is "#4598 take over of a live claim: nothing posted" 0 "$(posted_count)"
is "#4598 take over of a live claim: nothing on the pull request" 0 "$(pr_posted_count)"
staged_4036 "$(theirs $((30 * 3600)) claim "$LAPSED"; echo "$((NOW - 2 * 3600)) <!-- orchestrate-renewed branch=$LAPSED host=$THIS_MAC,session=$OSID at=$((NOW - 2 * 3600)) -->")"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 take over of a claim renewed 2 hours ago: exit 1" 1 "$code"
has "#4598 take over of a claim renewed 2 hours ago: says it is still live" "TAKE OVER REFUSED:" "$out"
is "#4598 take over of a claim renewed 2 hours ago: nothing posted" 0 "$(posted_count)"

# 17c. A lapsed claim whose branch had a push inside the stale window is not taken over: its work
# may be under way under a session that did not renew.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
echo "$LAPSED $((NOW - 5 * 3600))" >>"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 a lapsed claim, its pull request pushed 5 hours ago: exit 1" 1 "$code"
has "#4598 a lapsed claim, its pull request pushed 5 hours ago: not taken over" "TAKE OVER REFUSED:" "$out"
lacks "#4598 a lapsed claim, its pull request pushed 5 hours ago: never the words that say it was taken over" "TAKEN OVER:" "$out"
has "#4598 a lapsed claim, its pull request pushed 5 hours ago: says when" "last push 5 hours ago" "$out"
is "#4598 a lapsed claim, its pull request pushed 5 hours ago: nothing posted" 0 "$(posted_count)"
is "#4598 a lapsed claim, its pull request pushed 5 hours ago: nothing on the pull request" 0 "$(pr_posted_count)"
# A commit made inside the window counts the same, whatever the push record says.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
echo "$LAPSED $((NOW - 3 * 3600))" >"$FAKE/commits"
: >"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 a lapsed claim, a commit 3 hours ago and no push recorded: exit 1" 1 "$code"
has "#4598 a lapsed claim, a commit 3 hours ago and no push recorded: says when" "last commit 3 hours ago" "$out"
# The branch alone, with no pull request, pushed inside the window: not taken over either.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
: >"$FAKE/prs"
echo "$LAPSED $((NOW - 3600))" >"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 a lapsed claim, its branch pushed an hour ago, no pull request: exit 1" 1 "$code"
# A push record that cannot be read is no answer: nothing is taken over.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
: >"$FAKE/fail_activity"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 the push record cannot be read: exit 2" 2 "$code"
has "#4598 the push record cannot be read: says it could not take over" "COULD NOT TAKE OVER" "$out"
is "#4598 the push record cannot be read: nothing posted" 0 "$(posted_count)"
# Nor is a pull request list that cannot be read.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
: >"$FAKE/fail_pr"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 the pull requests cannot be read: exit 2" 2 "$code"
is "#4598 the pull requests cannot be read: nothing posted" 0 "$(posted_count)"
# A lapsed claim whose branch is gone and whose pull request is not open: nothing was pushed, and the
# take over goes ahead with no note to post.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
: >"$FAKE/prs"; printf 'main\n' >"$FAKE/branches"; : >"$FAKE/commits"; : >"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#4598 a lapsed claim with nothing up: exit 0" 0 "$code"
is "#4598 a lapsed claim with nothing up: no note on any pull request" 0 "$(pr_posted_count)"

# 17d. A claim with no session recorded behaves as it did: taken over by the session that says it is
# its own, with no push check and no note on the pull request.
staged_4036 "$(unnamed $((25 * 3600)) claim "$LAPSED")"
echo "$LAPSED $((NOW - 3600))" >"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "taking over this session's own claim"
is "#4598 a claim with no session recorded, pushed an hour ago: taken over as before, exit 0" 0 "$code"
has "#4598 a claim with no session recorded: the comment it always posted" "Taken over by a session on the personal MacBook" "$(cat "$FAKE/posted.1" 2>/dev/null)"
is "#4598 a claim with no session recorded: no note on the pull request" 0 "$(pr_posted_count)"
lacks "#4598 a claim with no session recorded: never the take over line" "orchestrate-takeover" "$(cat "$FAKE/posted.1" 2>/dev/null)"

# ---- 18. the issues held only by a lapsed claim, for the morning report (claude-config#4598) ----
# claim-issue.sh lapsed <owner/repo> reads every open issue carrying a claim in one search, and the
# open pull requests and remote branches once, and prints one row for each lapsed claim whose branch
# is up with nothing live on the issue. It needs no session: it judges claims by their age alone.
# Dan narrowed it (2026-12-07, "Narrow, then wire it"): only a claim that names its session, and only
# one that lapsed within the last 7 days. A row is LAPSED, the issue, the branch, when it lapsed (its
# post or renewal plus 24 hours, epoch seconds) and a sentence.
claimed_issue() { # claimed_issue <issue> <marker lines>: one issue as the search's filter prints it
  printf 'ISSUE %s %s\n%s\n' "$1" "$(printf '%s\n' "$2" | wc -l | tr -d ' ')" "$2"
}
lapsed_run() { # as run, with no session id at all
  out="$(PATH="$TMP/bin:$PATH" FAKE="$FAKE" CLAIM_NOW="$NOW" CLAIM_HOST="$THIS_MAC" env -u CLAUDE_CODE_SESSION_ID bash "$SCRIPT" "$@" 2>&1)"
  code=$?
}
new_case
{
  claimed_issue 4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"                     # lapsed, pull request open
  claimed_issue 4100 "$(theirs 3600 claim fix/4100-live)"                            # live, pull request open
  claimed_issue 4200 "$(theirs $((30 * 3600)) claim fix/4200-nothing-up)"            # lapsed, nothing up
  claimed_issue 4250 "$(theirs $((30 * 3600)) claim fix/4250-gone; theirs $((29 * 3600)) release fix/4250-gone)" # released
  claimed_issue 4260 "$(theirs $((30 * 3600)) claim fix/4260-branch; mine 3600 claim fix/4260-mine)" # lapsed, and a live claim
  claimed_issue 4270 "$(unnamed $((40 * 3600)) claim fix/4270-old)"                  # lapsed, no session recorded, branch up
  claimed_issue 4280 "$(theirs $((3 * 86400)) claim fix/4280-two-days)"              # lapsed 2 days ago, branch up
  claimed_issue 4290 "$(theirs $((10 * 86400)) claim fix/4290-nine-days)"            # lapsed 9 days ago, pull request open
} >"$FAKE/claimed"
{
  pr_row 4300 "$LAPSED" "Point program settings" "Closes #4036"
  pr_row 4301 fix/4100-live "Live work" "Closes #4100"
  pr_row 4302 fix/4250-gone "Released work" "Closes #4250"
  pr_row 4303 fix/4260-branch "Older try" "Closes #4260"
  pr_row 4304 fix/4290-nine-days "Old work" "Closes #4290"
} >"$FAKE/prs"
printf 'main\n%s\nfix/4270-old\nfix/4280-two-days\n' "$LAPSED" >"$FAKE/branches"
lapsed_run lapsed "$REPO"
is "#4598 lapsed: exit 0, with no session id" 0 "$code"
is "#4598 lapsed: one row for each issue held only by a session's claim that lapsed in the last 7 days, with something up" "4036|4280" \
  "$(printf '%s\n' "$out" | awk -F '\t' '$1 == "LAPSED" { print $2 }' | tr '\n' '|' | sed 's/|$//')"
lacks "#4598 lapsed: a claim lapsed 9 days ago is not listed" "fix/4290-nine-days" "$out"
lacks "#4598 lapsed: a claim with no session recorded is not listed" "fix/4270-old" "$out"
is "#4598 lapsed: the row gives the branch" "$LAPSED" "$(printf '%s\n' "$out" | awk -F '\t' '$1 == "LAPSED" && $2 == 4036 { print $3 }')"
is "#4598 lapsed: the row gives when the claim lapsed, its post plus 24 hours" "$((NOW - 3600))" "$(printf '%s\n' "$out" | awk -F '\t' '$1 == "LAPSED" && $2 == 4036 { print $4 }')"
is "#4598 lapsed: a claim lapsed 2 days ago gives that time" "$((NOW - 2 * 86400))" "$(printf '%s\n' "$out" | awk -F '\t' '$1 == "LAPSED" && $2 == 4280 { print $4 }')"
row="$(printf '%s\n' "$out" | awk -F '\t' '$1 == "LAPSED" && $2 == 4036 { print $5 }')"
has "#4598 lapsed: the row says when the claim was posted, in ET" "10:25 AM ET on 2026-11-18" "$row"
has "#4598 lapsed: the row names the branch" "branch $LAPSED" "$row"
has "#4598 lapsed: the row names the open pull request" "pull request #4300" "$row"
has "#4598 lapsed: the row names the command that takes it over, on Dan's decision" "claim-issue.sh takeover $REPO 4036 $LAPSED \"<reason>\"" "$row"
is "#4598 lapsed: nothing posted" 0 "$(posted_count)"
lacks "#4598 lapsed: never reads an issue one at a time when the search carried its comments" "issue view" "$(cat "$FAKE/calls")"

# An issue with 100 comments may have more than the search carried, so it is read whole by itself.
new_case
claimed_issue 4036 "$(theirs 600 claim fix/4036-other)" | sed '1s/ 1$/ 100/' >"$FAKE/claimed"
theirs $((25 * 3600)) claim "$LAPSED" >"$FAKE/markers"
pr_row 4300 "$LAPSED" "Point program settings" "Closes #4036" >"$FAKE/prs"
lapsed_run lapsed "$REPO"
is "#4598 lapsed: an issue with 100 comments is read whole: exit 0" 0 "$code"
has "#4598 lapsed: an issue with 100 comments is read whole: by its own read" "issue view 4036" "$(cat "$FAKE/calls")"
has "#4598 lapsed: an issue with 100 comments is judged by that read" "$(printf 'LAPSED\t4036\t')" "$out"

# A read that fails is never an empty list.
for f in fail_search fail_pr fail_branches; do
  new_case
  claimed_issue 4036 "$(theirs $((25 * 3600)) claim "$LAPSED")" >"$FAKE/claimed"
  : >"$FAKE/$f"
  lapsed_run lapsed "$REPO"
  is "#4598 lapsed, $f: exit 2" 2 "$code"
  has "#4598 lapsed, $f: says it could not check" "COULD NOT CHECK" "$out"
  lacks "#4598 lapsed, $f: never a row" "LAPSED" "$out"
done
# Something from the search that is not what the filter prints is a failed read too.
new_case
echo '[{"number":1}]' >"$FAKE/claimed"
lapsed_run lapsed "$REPO"
is "#4598 lapsed: an answer the filter never prints: exit 2" 2 "$code"
# A search that returned as many issues as it asks for may have left some out, and says so.
new_case
seq 1 300 | sed 's/^/ISSUE /; s/$/ 0/' >"$FAKE/claimed"
lapsed_run lapsed "$REPO"
is "#4598 lapsed: a full search: exit 0" 0 "$code"
has "#4598 lapsed: a full search says some may be missing" "$(printf 'PARTIAL\t')" "$out"
# Bad arguments call nothing.
new_case
lapsed_run lapsed "not a repo"
is "#4598 lapsed with a bad repository: exit 2" 2 "$code"
is "#4598 lapsed with a bad repository: gh never called" "" "$(cat "$FAKE/calls")"

# ---- 19. a second branch joins this session's claim by its own claim call (claude-config#4754) ----
# A session can build one issue on several branches. A claim call for another branch adds it to the
# session's claim, so the session is not held by its own claim, pull requests or branches. A branch
# never joins from its name alone, and whatever another session holds still holds. Branch names and
# pull request numbers are fixtures.
BR_A=fix/4754-claim-every-branch
BR_B=fix/4754-second-part
BR_C=fix/4754-never-claimed
own_pr="this session's own, by its claim on the issue: pull request"
own_branch="this session's own, by its claim on the issue: remote branch"

# 19a. Write then read: claim A, then B, with the pull request and branch of each up as its builder
# pushes them. Every answer is exit 0, and each is told the other's pull request is its own.
new_case
run claim "$REPO" 4754 "$BR_A"
has "#4754 the first branch: claimed" "CLAIMED: $REPO#4754 for branch $BR_A" "$out"
pr_row 4801 "$BR_A" "Claim every branch, part one" "Part of #4754" >"$FAKE/prs"
printf 'main\n%s\n' "$BR_A" >"$FAKE/branches"
for mode in check claim; do
  run "$mode" "$REPO" 4754 "$BR_B"
  is "#4754 $mode of a second branch under this session's claim: exit 0" 0 "$code"
  lacks "#4754 $mode of a second branch under this session's claim: not held" "HELD" "$out"
  has "#4754 $mode of a second branch under this session's claim: the first branch's pull request is its own" "$own_pr #4801 ($BR_A)" "$out"
  has "#4754 $mode of a second branch under this session's claim: the first branch is its own" "$own_branch $BR_A" "$out"
  if [ "$mode" = check ]; then
    has "#4754 check of a second branch: free" "FREE" "$out"
    has "#4754 check of a second branch: names the branch already claimed" "this session's own claim on the issue also covers branch $BR_A" "$out"
    has "#4754 check of a second branch: says only a claim call adds it" "branch $BR_B is not in that claim until a claim call adds it" "$out"
    is "#4754 check of a second branch: nothing posted" 1 "$(posted_count)"
  fi
done
has "#4754 the second branch: claimed" "CLAIMED: $REPO#4754 for branch $BR_B" "$out"
has "#4754 the second branch: the answer lists every branch in the claim" "added to this session's claim on the issue, which now covers branches $BR_A and $BR_B" "$out"
is "#4754 the second branch: its own comment is posted" 2 "$(posted_count)"
body="$(cat "$FAKE/posted.2" 2>/dev/null)"
has "#4754 the second branch's comment carries its own marker" "<!-- orchestrate-claim branch=$BR_B host=$THIS_MAC,session=$SID -->" "$body"
lacks "#4754 the second branch's comment carries no marker for the first" "orchestrate-claim branch=$BR_A " "$body"
has "#4754 the second branch's comment lists every branch in the claim" "which now covers branches \`$BR_A\` and \`$BR_B\`" "$body"
has "#4754 the second branch's comment opens with the sentence the lapsed search finds" "Claimed for building by an orchestrating session" "$(sed -n 1p "$FAKE/posted.2" 2>/dev/null)"
{ pr_row 4801 "$BR_A" "Claim every branch, part one" "Part of #4754"; pr_row 4802 "$BR_B" "Claim every branch, part two" "Closes #4754"; } >"$FAKE/prs"
printf 'main\n%s\n%s\n' "$BR_A" "$BR_B" >"$FAKE/branches"
run claim "$REPO" 4754 "$BR_A"
is "#4754 the first branch again, both pull requests open: exit 0" 0 "$code"
has "#4754 the first branch again, both pull requests open: renewed" "ALREADY CLAIMED: RENEWED" "$out"
has "#4754 the first branch again: its own pull request is its own" "$own_pr #4801 ($BR_A)" "$out"
has "#4754 the first branch again: the second branch's pull request is its own" "$own_pr #4802 ($BR_B)" "$out"
has "#4754 the first branch again: the second branch is its own" "$own_branch $BR_B" "$out"
has "#4754 the first branch again: names the other branch in the claim" "this session's own claim on the issue also covers branch $BR_B" "$out"
has "#4754 the first branch again: the renewed comment lists every branch in the claim" "This session's claim on this issue covers branches \`$BR_A\` and \`$BR_B\`." "$(cat "$FAKE/edited.1" 2>/dev/null)"
run claim "$REPO" 4754 "$BR_B"
is "#4754 the second branch again, both pull requests open: exit 0" 0 "$code"
has "#4754 the second branch again, both pull requests open: renewed" "ALREADY CLAIMED: RENEWED" "$out"
has "#4754 the second branch again: the first branch's pull request is its own" "$own_pr #4801 ($BR_A)" "$out"
is "#4754 two branches claimed: two comments posted in all" 2 "$(posted_count)"
# Any other session is held by both claims and both pull requests, under any name it tries.
for name in "$BR_A" "$BR_B" fix/4754-a-third-session; do
  SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 4754 "$name"
  is "#4754 another session under $name: exit 1" 1 "$code"
  has "#4754 another session under $name: held" "HELD" "$out"
  has "#4754 another session under $name: held by the claim on the first branch" "claimed it at 11:25 AM ET on 2026-11-19, branch $BR_A" "$out"
  has "#4754 another session under $name: held by the claim on the second branch" "claimed it at 11:25 AM ET on 2026-11-19, branch $BR_B" "$out"
  has "#4754 another session under $name: held by the first pull request" "pull request: #4801 ($BR_A)" "$out"
  has "#4754 another session under $name: held by the second pull request" "pull request: #4802 ($BR_B)" "$out"
  lacks "#4754 another session under $name: nothing is called its own" "this session's own" "$out"
done
# The same session id on the other Mac is another claimant, as it always was.
HOST_OVERRIDE=Dans-MacBook-Pro run claim "$REPO" 4754 "$BR_B"
is "#4754 the same session id on the other Mac: exit 1" 1 "$code"
has "#4754 the same session id on the other Mac: held" "HELD" "$out"
is "#4754 no other session posted anything" 2 "$(posted_count)"
# A third branch: its comment and the answer list all three.
run claim "$REPO" 4754 fix/4754-third-part
has "#4754 a third branch: the answer lists all three" "which now covers branches $BR_A, $BR_B and fix/4754-third-part" "$out"
has "#4754 a third branch: its comment lists all three" "which now covers branches \`$BR_A\`, \`$BR_B\` and \`fix/4754-third-part\`." "$(cat "$FAKE/posted.3" 2>/dev/null)"

# 19b. A branch never joins from its name alone: a pull request on a branch this session never
# claimed holds the issue against every claim of its, the claim on that very name included.
for name in "$BR_A" "$BR_B" "$BR_C"; do
  new_case
  mine 3600 claim "$BR_A" >"$FAKE/markers"
  pr_row 4803 "$BR_C" "Never claimed" "Closes #4754" >"$FAKE/prs"
  printf 'main\n%s\n' "$BR_C" >"$FAKE/branches"
  run claim "$REPO" 4754 "$name"
  is "#4754 a pull request on a branch never claimed, claiming $name: exit 1" 1 "$code"
  has "#4754 a pull request on a branch never claimed, claiming $name: held" "HELD" "$out"
  has "#4754 a pull request on a branch never claimed, claiming $name: the pull request holds" "pull request: #4803 ($BR_C)" "$out"
  has "#4754 a pull request on a branch never claimed, claiming $name: the branch holds" "remote branch: $BR_C" "$out"
  is "#4754 a pull request on a branch never claimed, claiming $name: nothing posted" 0 "$(posted_count)"
done

# 19c. Another session's live claim beside this session's own still holds a second branch.
new_case
{ mine 3600 claim "$BR_A"; theirs 1800 claim fix/4754-their-try; } >"$FAKE/markers"
run claim "$REPO" 4754 "$BR_B"
is "#4754 a second branch under another session's live claim: exit 1" 1 "$code"
has "#4754 a second branch under another session's live claim: held by that claim" "claim: another session on the personal MacBook claimed it at 10:55 AM ET on 2026-11-19, branch fix/4754-their-try" "$out"
is "#4754 a second branch under another session's live claim: nothing posted" 0 "$(posted_count)"

# 19d. Racing another session while adding a branch. A claim of theirs that reached GitHub before
# the added branch's wins, though this session's first claim is older than both: the added branch
# is released and the first claim left standing. One that landed after it loses, as it always did.
new_case
mine 3600 claim "$BR_A" >"$FAKE/markers"
theirs 1 claim fix/4754-their-try >"$FAKE/race"
run claim "$REPO" 4754 "$BR_B"
is "#4754 adding a branch, another session's claim landed first: exit 1" 1 "$code"
has "#4754 adding a branch, another session's claim landed first: held" "HELD: another session claimed" "$out"
is "#4754 adding a branch, another session's claim landed first: the claim and its release posted" 2 "$(posted_count)"
has "#4754 adding a branch, another session's claim landed first: the release is the added branch's" "<!-- orchestrate-release branch=$BR_B host=$THIS_MAC,session=$SID -->" "$(cat "$FAKE/posted.2" 2>/dev/null)"
lacks "#4754 adding a branch, another session's claim landed first: the first branch's claim is not released" "orchestrate-release branch=$BR_A " "$(cat "$FAKE/markers")"
new_case
mine 3600 claim "$BR_A" >"$FAKE/markers"
theirs 0 claim fix/4754-their-try >"$FAKE/late"
run claim "$REPO" 4754 "$BR_B"
is "#4754 adding a branch, another session's claim landed after it: exit 0" 0 "$code"
has "#4754 adding a branch, another session's claim landed after it: claimed" "CLAIMED: $REPO#4754 for branch $BR_B" "$out"
SESSION_OVERRIDE="$OTHER_SESSION" run check "$REPO" 4754 fix/4754-their-try
is "#4754 adding a branch, another session's claim landed after it: that session is held" 1 "$code"

# 19e. A release ends the one branch it names, as it always did. The other branch's claim stands,
# and the released branch's pull request holds the issue for as long as it is open.
new_case
{ mine 7200 claim "$BR_A"; mine 3600 claim "$BR_B"; } >"$FAKE/markers"
{ pr_row 4801 "$BR_A" "Part one" "Part of #4754"; pr_row 4802 "$BR_B" "Part two" "Closes #4754"; } >"$FAKE/prs"
run release "$REPO" 4754 "$BR_B" "handed back unfinished"
is "#4754 release of one of two branches: exit 0" 0 "$code"
has "#4754 release of one of two branches: released" "RELEASED: $REPO#4754, branch $BR_B." "$out"
is "#4754 release of one of two branches: one comment posted" 1 "$(posted_count)"
has "#4754 release of one of two branches: the release names that branch" "<!-- orchestrate-release branch=$BR_B host=$THIS_MAC,session=$SID -->" "$(cat "$FAKE/posted.1" 2>/dev/null)"
lacks "#4754 release of one of two branches: the other branch is not released" "branch=$BR_A " "$(cat "$FAKE/posted.1" 2>/dev/null)"
run check "$REPO" 4754 "$BR_A"
is "#4754 after the release, the released branch's pull request still open: exit 1" 1 "$code"
has "#4754 after the release, the released branch's pull request still open: it holds" "pull request: #4802 ($BR_B)" "$out"
pr_row 4801 "$BR_A" "Part one" "Part of #4754" >"$FAKE/prs"
run check "$REPO" 4754 "$BR_A"
is "#4754 after the release, the released branch's pull request closed: exit 0" 0 "$code"
has "#4754 after the release, the released branch's pull request closed: the other claim stands" "ALREADY CLAIMED" "$out"
lacks "#4754 after the release, the released branch is no longer listed in the claim" "also covers branch $BR_B" "$out"
SESSION_OVERRIDE="$OTHER_SESSION" run release "$REPO" 4754 "$BR_A" "not mine"
has "#4754 another session cannot release either branch" "NOTHING TO RELEASE" "$out"
is "#4754 another session cannot release either branch: nothing posted" 1 "$(posted_count)"

# 19f. Both claims lapsed with both pull requests open. The session claims again and is not held by
# its own pull requests, as one branch never was (section 11d); any other session still is.
lapsed_pair() {
  new_case
  { mine $((26 * 3600)) claim "$BR_A"; mine $((25 * 3600)) claim "$BR_B"; } >"$FAKE/markers"
  { pr_row 4801 "$BR_A" "Part one" "Part of #4754"; pr_row 4802 "$BR_B" "Part two" "Closes #4754"; } >"$FAKE/prs"
  printf 'main\n%s\n%s\n' "$BR_A" "$BR_B" >"$FAKE/branches"
}
lapsed_pair
run claim "$REPO" 4754 "$BR_A"
is "#4754 both claims lapsed, the session claims the first again: exit 0" 0 "$code"
has "#4754 both claims lapsed, the session claims the first again: claimed" "CLAIMED: $REPO#4754 for branch $BR_A" "$out"
has "#4754 both claims lapsed: the other branch's pull request is its own" "$own_pr #4802 ($BR_B)" "$out"
run claim "$REPO" 4754 "$BR_B"
is "#4754 both claims lapsed, then the second again: exit 0" 0 "$code"
has "#4754 both claims lapsed, then the second again: claimed" "CLAIMED: $REPO#4754 for branch $BR_B" "$out"
lapsed_pair
SESSION_OVERRIDE="$OTHER_SESSION" run claim "$REPO" 4754 "$BR_A"
is "#4754 both claims lapsed, another session: exit 1" 1 "$code"
has "#4754 both claims lapsed, another session: held by the first pull request" "pull request: #4801 ($BR_A)" "$out"
has "#4754 both claims lapsed, another session: held by the second pull request" "pull request: #4802 ($BR_B)" "$out"
is "#4754 both claims lapsed, another session: nothing posted" 0 "$(posted_count)"

# 19g. What is up under another branch of the claim is this session's only when that branch's name
# is its own. Its claim on the second branch was posted under another session's live claim and so
# never held the issue: the pull request under that name is the other session's, and holds.
new_case
{ theirs 90000 claim "$BR_B"; mine 89999 claim "$BR_B"; mine 600 claim "$BR_A"; } >"$FAKE/markers"
pr_row 4804 "$BR_B" "The other session's" "Closes #4754" >"$FAKE/prs"
printf 'main\n%s\n' "$BR_B" >"$FAKE/branches"
run claim "$REPO" 4754 "$BR_A"
is "#4754 a second branch whose name is another session's: exit 1" 1 "$code"
has "#4754 a second branch whose name is another session's: its pull request holds" "pull request: #4804 ($BR_B)" "$out"
has "#4754 a second branch whose name is another session's: its branch holds" "remote branch: $BR_B" "$out"
lacks "#4754 a second branch whose name is another session's: nothing under it is called its own" "this session's own, by its claim" "$out"
# Taken over by another session, a branch leaves the claim: the name and what is up under it pass
# to the session that took it over.
new_case
{
  mine $((30 * 3600)) claim "$BR_A"
  mine $((29 * 3600)) claim "$BR_B"
  mine 3600 release "$BR_B"
  echo "$((NOW - 3600)) <!-- orchestrate-takeover branch=$BR_B host=$THIS_MAC,session=$OSID from=$THIS_MAC,session=$SID -->"
} >"$FAKE/markers"
pr_row 4802 "$BR_B" "Part two" "Closes #4754" >"$FAKE/prs"
run claim "$REPO" 4754 "$BR_A"
is "#4754 a second branch another session took over: exit 1" 1 "$code"
has "#4754 a second branch another session took over: its pull request holds" "pull request: #4802 ($BR_B)" "$out"

# 19h. Two claims that record no session are never taken for one session's. The second was posted
# under the first, live, so it never held the issue and has no branch name to pass on.
new_case
{ unnamed 7200 claim "$BR_A"; unnamed 3600 claim "$BR_B"; } >"$FAKE/markers"
run takeover "$REPO" 4754 "$BR_B" "this session posted it before claims named their session"
has "#4754 a claim with no session recorded, posted under another such claim: taken over" "TAKEN OVER" "$out"
has "#4754 a claim with no session recorded, posted under another such claim: it had no name to pass on" "The branch name was not that claim's to pass on" "$out"

# ---- 20. a claim says how a peer reaches its session (claude-config#4515) ----
# The short name in the marker matches nothing ListAgents prints, so a session that needed the
# claimant guessed a session and messaged the wrong one. A claim made with the ref ListAgents shows
# for the claiming session (the "[aad18f]" of its "This session is" line) carries it; one made
# without says its session cannot be messaged, so a peer comments on the issue instead.
REF=aad18f
reach() { echo "$((NOW - $1)) <!-- orchestrate-reach branch=${3:-$MINE} host=$2 ref=$4 -->"; }

# 20a. With a ref: the comment says which ListAgents row to message, and a hidden line carries it.
new_case
run claim "$REPO" 4515 "$MINE" "$REF"
is "#4515 a claim with a ref: exit 0" 0 "$code"
body="$(cat "$FAKE/posted.1" 2>/dev/null)"
has "#4515 a claim with a ref names the ListAgents row to message" "message the session ListAgents shows with the ref \`[$REF]\`" "$body"
has "#4515 a claim with a ref says another Mac lists that row only under Remote Control" "elsewhere it is listed only while the session is on Remote Control" "$body"
has "#4515 a claim with a ref says which Mac lists it to every session" "Sessions on the personal MacBook see it listed" "$body"
has "#4515 a claim with a ref says what to do when no row carries it" "Where no row carries that ref, comment on this issue instead." "$body"
has "#4515 a claim with a ref carries it in a hidden line beside the claim" "<!-- orchestrate-reach branch=$MINE host=$THIS_MAC,session=$SID ref=$REF -->" "$body"
is "#4515 the claim marker is still the six words every earlier version reads" 1 \
  "$(awk 'NF == 5 && $1 == "<!--" && $2 == "orchestrate-claim" && $3 ~ /^branch=/ && $4 ~ /^host=/ && $5 == "-->"' "$FAKE/posted.1" 2>/dev/null | wc -l | tr -d ' ')"
# Every earlier version reads a seven word marker only when its second word is takeover or
# renewed, so the reach line is passed over there and changes nothing an earlier version decides.
is "#4515 the reach line is seven words, a shape no earlier version takes for a claim, release, renewal or take over" 1 \
  "$(awk 'NF == 6 && $1 == "<!--" && $2 == "orchestrate-reach" && $6 == "-->"' "$FAKE/posted.1" 2>/dev/null | wc -l | tr -d ' ')"
is "#4515 the first line a person reads is unchanged by the ref" \
  "Claimed for building by an orchestrating session on the personal MacBook at 11:25 AM ET on 2026-11-19, on branch \`$MINE\`. Another session should not start on this issue while the claim stands. If the work is dropped or handed back unfinished, a release is posted here; a claim with no release stops counting after 24 hours." \
  "$(sed -n 1p "$FAKE/posted.1" 2>/dev/null)"

# 20b. Without a ref: the comment says plainly that its session cannot be messaged.
new_case
run claim "$REPO" 4515 "$MINE"
is "#4515 a claim with no ref: exit 0" 0 "$code"
body="$(cat "$FAKE/posted.1" 2>/dev/null)"
has "#4515 a claim with no ref says its session cannot be messaged, and to comment instead" "This claim carries no ListAgents ref, so the session holding it cannot be found to message: to reach it, comment on this issue." "$body"
lacks "#4515 a claim with no ref carries no reach line" "orchestrate-reach" "$body"

# 20c. A ref that is not a ListAgents ref is refused before anything is read or posted: only hex
# digits go into the public comment, never a session's title or name.
for bad_ref in "Project notes/ops" "AAD18F" "aad18f extra" "[aad18f]" "abc" "aad18faad18faad18f"; do
  new_case
  run claim "$REPO" 4515 "$MINE" "$bad_ref"
  is "#4515 a ref that is not one ('$bad_ref'): exit 2" 2 "$code"
  is "#4515 a ref that is not one ('$bad_ref'): nothing posted" 0 "$(posted_count)"
  has "#4515 a ref that is not one ('$bad_ref'): says what a ref is" "is not a ListAgents ref" "$out"
done

# 20d. A peer held by a claim that carries a ref is told which row to message.
new_case
{ theirs 3600 claim; reach 3600 "$THIS_MAC,session=$OSID" "$MINE" "$REF"; } >"$FAKE/markers"
run claim "$REPO" 4515 "$MINE"
is "#4515 held by a claim with a ref: exit 1" 1 "$code"
has "#4515 held by a claim with a ref: names the row to message" "to reach its session, message the session ListAgents shows with the ref [$REF]" "$out"
# The same from the other Mac's claim, read by check.
new_case
{ marker 3600 claim "$MINE" "Dans-MacBook-Pro,session=$OSID"; reach 3600 "Dans-MacBook-Pro,session=$OSID" "$MINE" "$REF"; } >"$FAKE/markers"
run check "$REPO" 4515 "$MINE"
is "#4515 the other Mac's claim with a ref: exit 1" 1 "$code"
has "#4515 the other Mac's claim with a ref: names the row and Remote Control" "message the session ListAgents shows with the ref [$REF], listed on this Mac only while it is on Remote Control" "$out"

# 20e. Claims made before refs, or without one, still hold and say to comment on the issue.
for fixture in theirs unnamed other_mac; do
  new_case
  case "$fixture" in
    theirs) theirs 3600 claim >"$FAKE/markers" ;;
    unnamed) unnamed 3600 claim "$MINE" Dans-MacBook-Pro >"$FAKE/markers" ;;
    other_mac) marker 3600 claim "$MINE" "Dans-MacBook-Pro,session=$OSID" >"$FAKE/markers" ;;
  esac
  run claim "$REPO" 4515 "$MINE"
  is "#4515 held by a claim with no ref ($fixture): exit 1" 1 "$code"
  has "#4515 held by a claim with no ref ($fixture): says to comment on the issue" "it carries no ListAgents ref, so its session cannot be messaged: comment on the issue to reach it" "$out"
done

# 20f. A ref belongs to the claim it was posted with: a claim the session released and posted again
# without one carries none, and a reach line naming another session gives this claim nothing.
new_case
{
  theirs 7200 claim; reach 7200 "$THIS_MAC,session=$OSID" "$MINE" "$REF"
  theirs 5400 release
  theirs 3600 claim
} >"$FAKE/markers"
run claim "$REPO" 4515 "$MINE"
is "#4515 a claim posted again without its ref: exit 1" 1 "$code"
lacks "#4515 a claim posted again without its ref: the released claim's ref is not shown" "[$REF]" "$out"
has "#4515 a claim posted again without its ref: says to comment on the issue" "comment on the issue to reach it" "$out"
new_case
{ theirs 3600 claim; reach 3600 "$THIS_MAC,session=$SID" "$MINE" "$REF"; } >"$FAKE/markers"
run claim "$REPO" 4515 "$MINE"
lacks "#4515 a reach line naming another session gives the claim no ref" "[$REF]" "$out"

# ---- 21. GitHub's update of a branch from the default branch is not the branch's own work (claude-config#5110) ----
# The take over and the age on a hold line read one thing, the branch's last own work: its newest
# commit that is not GitHub's merge of the default branch into it, and its latest push that added
# more than such merges. Only a merge GitHub itself committed is passed over; one made on a Mac
# counts as work, clean or not. A merge the merge helper has GitHub make to bring a pull request
# up to date must not shut the take over out.
OWN=c1c1; MERGE=e1e1; BASE=d1d1
# updated_branch <branch> <merge age> <own commit age> [<what the push stood on>]: the branch's
# newest commit is GitHub's merge of the default branch's commit BASE over its own commit OWN,
# pushed when it was made on top of what was there (OWN unless named), which the branch was
# created at.
updated_branch() {
  local before="${4:-$OWN}"
  echo "$1 $((NOW - $2)) $MERGE $OWN $BASE" >"$FAKE/commits"
  echo "$((NOW - $3)) c0c0" >"$FAKE/commit.$OWN"
  echo "$MERGE" >"$FAKE/github_made"
  echo "$BASE" >"$FAKE/in_base"
  {
    echo "$1 $((NOW - $2)) push $before $MERGE"
    echo "$1 $((NOW - 6 * 86400)) branch_creation 0000 $before"
  } >"$FAKE/pushes"
}
updated_4036() { # updated_4036 <merge age> <own commit age> [<what the push stood on>]
  staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
  updated_branch "$LAPSED" "$@"
}
calls_to() { grep -c -- "$1" "$FAKE/calls" || true; } # calls_to <pattern>: how many gh calls match
UPDATE_WORDS="GitHub's update of the branch from the default branch"

# 21a. The newest commit and the newest push are GitHub's merge, made inside the window over an
# own commit from before it. The claim is taken over, and every comment says what was left out.
updated_4036 1800 $((5 * 86400))
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 the newest commit and push are GitHub's merge of the default branch over an old own commit: exit 0" 0 "$code"
has "#5110 the newest commit and push are GitHub's merge of the default branch over an old own commit: taken over" "TAKEN OVER:" "$out"
has "#5110 the take over says which push and commit it left out" "no push or commit in that time, other than $UPDATE_WORDS" "$out"
is "#5110 the take over of an updated branch: one comment on the issue" 1 "$(posted_count)"
has "#5110 the take over's comment says which push it left out" "no push in that time, other than $UPDATE_WORDS" "$(cat "$FAKE/posted.1" 2>/dev/null)"
has "#5110 the take over's note on the pull request says which push it left out" "no push in that time, other than $UPDATE_WORDS" "$(cat "$FAKE/pr_posted.1" 2>/dev/null)"
# A branch with no such merge is described as it always was.
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
lacks "#5110 a take over that left nothing out never says it did" "other than" "$out$(cat "$FAKE/posted.1" "$FAKE/pr_posted.1" 2>/dev/null)"

# The day's own case, from what GitHub's API answered about it (recorded 2026-12-13, cut down to the
# fields read and a few beside them, the own commit's committer replaced): the branch of #4597,
# whose newest commit 9b0ed1366 is GitHub's merge of main, pushed at 6:46 PM ET on Dec 13, over
# the own commit 95a143316 of Dec 8.
RECORDED="$DIR/fixtures/own-work"
LIVE=fix/4597-wrapper-forms-every-gate
LIVE_NOW=1797209174 # an hour after that merge
live_4597() { # the claim on #4597 as it stood: posted on Dec 7, never renewed, its pull request open
  new_case
  echo "$((LIVE_NOW - 6 * 86400)) <!-- orchestrate-claim branch=$LIVE host=$THIS_MAC,session=$OSID -->" >"$FAKE/markers"
  pr_row 4668 "$LIVE" "Read every wrapper form at every gate" "Closes #4597" >"$FAKE/prs"
  printf 'main\n%s\n' "$LIVE" >"$FAKE/branches"
  cp "$RECORDED/branch.json" "$FAKE/raw_branch.json"
  cp "$RECORDED/commit-under-the-merge.json" "$FAKE/raw_commit.95a143316efd2e635752d3798cc76540d222e095.json"
  cp "$RECORDED/compare-merged-commit.json" "$FAKE/raw_compare.86c9a1f607a229d40e0b4bdef11809a4b180c29d.json"
  cp "$RECORDED/activity.json" "$FAKE/raw_activity.json"
}
live_4597
NOW_OVERRIDE="$LIVE_NOW" run takeover "$REPO" 4597 "$LIVE" "$WHY"
is "#5110 the branch of #4597 as GitHub recorded it, an hour after its merge of main: exit 0" 0 "$code"
has "#5110 the branch of #4597 as GitHub recorded it, an hour after its merge of main: taken over" "TAKEN OVER:" "$out"
has "#5110 the branch of #4597 as GitHub recorded it: says what it left out" "other than $UPDATE_WORDS" "$out"
# The same answers with that merge committed on a Mac: it is work, an hour old.
live_4597
jq '.commit.commit.committer.name = "A Builder" | .commit.commit.committer.email = "builder@example.com" | .commit.commit.verification = {verified: false, reason: "unsigned"}' \
  "$RECORDED/branch.json" >"$FAKE/raw_branch.json"
NOW_OVERRIDE="$LIVE_NOW" run takeover "$REPO" 4597 "$LIVE" "$WHY"
is "#5110 the branch of #4597 had its merge of main been made on a Mac: exit 1" 1 "$code"
has "#5110 the branch of #4597 had its merge of main been made on a Mac: the merge is the last commit" "its last commit 60 minutes ago" "$out"
has "#5110 the branch of #4597 had its merge of main been made on a Mac: its push counts" "its last push 60 minutes ago" "$out"
# On a hold line the recorded branch gives the own commit's age.
new_case
echo "$LIVE" >"$FAKE/branches"
cp "$RECORDED/branch.json" "$FAKE/raw_branch.json"
cp "$RECORDED/commit-under-the-merge.json" "$FAKE/raw_commit.95a143316efd2e635752d3798cc76540d222e095.json"
cp "$RECORDED/compare-merged-commit.json" "$FAKE/raw_compare.86c9a1f607a229d40e0b4bdef11809a4b180c29d.json"
NOW_OVERRIDE="$LIVE_NOW" run check "$REPO" 4597 fix/4597-another-try
has "#5110 the branch of #4597 as GitHub recorded it, on a hold line: the own commit's age and the merge's" \
  "remote branch: $LIVE, last commit 5 days ago ($UPDATE_WORDS, 60 minutes ago, is not counted)" "$out"

# Two such merges, one on the other, each pushed alone, and then both in one push.
two_merges_4036() { # two_merges_4036 <what the newest push stood on>
  updated_4036 $((3 * 3600)) $((5 * 86400))
  echo "$LAPSED $((NOW - 600)) e2e2 $MERGE d2d2" >"$FAKE/commits"
  echo "$((NOW - 3 * 3600)) $OWN $BASE" >"$FAKE/commit.$MERGE"
  echo "e2e2" >>"$FAKE/github_made"
  echo "d2d2" >>"$FAKE/in_base"
  echo "$LAPSED $((NOW - 600)) push $1 e2e2" >>"$FAKE/pushes"
}
two_merges_4036 "$MERGE"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 two of GitHub's merges of the default branch, each pushed alone, over an old own commit: exit 0" 0 "$code"
two_merges_4036 "$OWN"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 a push that added two of GitHub's merges of the default branch and nothing else: exit 0" 0 "$code"
# The same two merges over an own commit made inside the window: the commit under both is read.
two_merges_4036 "$MERGE"
echo "$((NOW - 3 * 3600)) c0c0" >"$FAKE/commit.$OWN"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 two of GitHub's merges over an own commit 3 hours ago: exit 1" 1 "$code"
has "#5110 two of GitHub's merges over an own commit 3 hours ago: names the own commit" "its last commit 3 hours ago" "$out"
# GitHub's merge over a merge of the default branch made on a Mac inside the window: the walk
# stops there.
two_merges_4036 "$MERGE"
echo "e2e2" >"$FAKE/github_made"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 GitHub's merge over a merge made on a Mac 3 hours ago: exit 1" 1 "$code"
has "#5110 GitHub's merge over a merge made on a Mac 3 hours ago: the Mac's merge is the last commit" "its last commit 3 hours ago" "$out"

# 21b. Own work inside the window still refuses, under a merge or not.
updated_4036 1800 $((3 * 3600)) c0c0
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 an own commit 3 hours ago under GitHub's merge: exit 1" 1 "$code"
has "#5110 an own commit 3 hours ago under GitHub's merge: not taken over" "TAKE OVER REFUSED:" "$out"
has "#5110 an own commit 3 hours ago under GitHub's merge: the commit it names is the own one" "its last commit 3 hours ago" "$out"
has "#5110 an own commit 3 hours ago under GitHub's merge: the push that carried it counts" "its last push 30 minutes ago" "$out"
is "#5110 an own commit 3 hours ago under GitHub's merge: nothing posted" 0 "$(posted_count)"
# An own commit made days ago and first pushed with the merge: the push added more than the merge.
updated_4036 1800 $((5 * 86400)) c0c0
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 an old own commit first pushed with the merge 30 minutes ago: exit 1" 1 "$code"
has "#5110 an old own commit first pushed with the merge 30 minutes ago: the push counts" "the branch had its last push 30 minutes ago, inside" "$out"
is "#5110 an old own commit first pushed with the merge 30 minutes ago: nothing posted" 0 "$(posted_count)"
# A forced push is never left out, whatever it left at the head.
updated_4036 1800 $((5 * 86400))
{
  echo "$LAPSED $((NOW - 1800)) force_push $OWN $MERGE"
  echo "$LAPSED $((NOW - 6 * 86400)) branch_creation 0000 $OWN"
} >"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 a forced push that left the merge at the head: exit 1" 1 "$code"
has "#5110 a forced push that left the merge at the head: the push counts" "its last push 30 minutes ago" "$out"
# Nor is the push that created the branch at such a merge.
updated_4036 1800 $((5 * 86400))
echo "$LAPSED $((NOW - 1800)) branch_creation 0000 $MERGE" >"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 a branch created 30 minutes ago at the merge: exit 1" 1 "$code"
# What GitHub records on a branch that is not a push (a pull request merged into it) is not one.
updated_4036 1800 $((5 * 86400))
echo "$LAPSED $((NOW - 900)) pr_merge $MERGE $MERGE" >>"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 an entry in the branch's record that is no push, 15 minutes ago: exit 0" 0 "$code"

# 21c. Every other merge is the branch's work.
# A merge of the default branch made on a Mac, clean or not, and it costs no read to say so.
updated_4036 1800 $((5 * 86400))
: >"$FAKE/github_made"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 a merge of the default branch made on a Mac: exit 1" 1 "$code"
has "#5110 a merge of the default branch made on a Mac: not taken over" "TAKE OVER REFUSED:" "$out"
has "#5110 a merge of the default branch made on a Mac: the merge is the last commit" "its last commit 30 minutes ago" "$out"
has "#5110 a merge of the default branch made on a Mac: its push counts" "its last push 30 minutes ago" "$out"
is "#5110 a merge of the default branch made on a Mac: nothing posted" 0 "$(posted_count)"
is "#5110 a merge of the default branch made on a Mac: no read past the branch's newest commit" "0 0" "$(calls_to '/compare/') $(calls_to '/git/commits/')"
# A committer that only says it is GitHub: each of the name, the address and the signature is needed.
for who in "GitHub|noreply@github.com|false" "GitHub|builder@example.com|true" "A Builder|noreply@github.com|true" "A Builder|builder@example.com|true"; do
  updated_4036 1800 $((5 * 86400))
  echo "$who" >"$FAKE/committer.$MERGE"
  run takeover "$REPO" 4036 "$LAPSED" "$WHY"
  is "#5110 a merge whose committer, address and signature are $who: exit 1" 1 "$code"
  has "#5110 a merge whose committer, address and signature are $who: the merge is the last commit" "its last commit 30 minutes ago" "$out"
done
# What GitHub merged in is not in the default branch: another branch's work, a pull request merged into this one.
updated_4036 1800 $((5 * 86400))
: >"$FAKE/in_base"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 GitHub's merge of a commit the default branch does not hold: exit 1" 1 "$code"
has "#5110 GitHub's merge of a commit the default branch does not hold: the merge is the last commit" "its last commit 30 minutes ago" "$out"
# It has three parents.
updated_4036 1800 $((5 * 86400))
echo "$LAPSED $((NOW - 1800)) $MERGE $OWN $BASE f1f1" >"$FAKE/commits"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 a merge with three parents: exit 1" 1 "$code"
# No more than 10 merges are passed over: the eleventh from the head counts as the branch's work.
stacked_4036() { # stacked_4036 <merges>: that many of GitHub's merges of the default branch, one on the other, 30 minutes old
  local i below
  staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
  : >"$FAKE/in_base"; : >"$FAKE/github_made"
  below="$OWN"
  for i in $(seq 1 "$1"); do
    echo "$((NOW - 1800)) $below ba$i" >"$FAKE/commit.ee$i"
    echo "ba$i" >>"$FAKE/in_base"
    echo "ee$i" >>"$FAKE/github_made"
    below="ee$i"
  done
  echo "$LAPSED $((NOW - 1800)) ee$1 $(cut -d ' ' -f 2- "$FAKE/commit.ee$1")" >"$FAKE/commits"
  echo "$((NOW - 5 * 86400)) c0c0" >"$FAKE/commit.$OWN"
  {
    echo "$LAPSED $((NOW - 1800)) push $OWN ee$1"
    echo "$LAPSED $((NOW - 6 * 86400)) branch_creation 0000 $OWN"
  } >"$FAKE/pushes"
}
stacked_4036 10
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 ten of GitHub's merges of the default branch over an old own commit: exit 0" 0 "$code"
stacked_4036 11
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 eleven of GitHub's merges of the default branch over an old own commit: exit 1" 1 "$code"
has "#5110 eleven of GitHub's merges of the default branch over an old own commit: the eleventh is the last commit" "its last commit 30 minutes ago" "$out"

# 21d. A read that fails is no answer: nothing is taken over.
updated_4036 1800 $((5 * 86400))
: >"$FAKE/fail_compare"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 whether the merged commit is in the default branch cannot be read: exit 2" 2 "$code"
has "#5110 whether the merged commit is in the default branch cannot be read: says it could not take over" "COULD NOT TAKE OVER" "$out"
is "#5110 whether the merged commit is in the default branch cannot be read: nothing posted" 0 "$(posted_count)"
# The commit under the merge is not found, which is not the branch being gone.
updated_4036 1800 $((5 * 86400))
rm -f "$FAKE/commit.$OWN"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 the commit under the merge cannot be read: exit 2" 2 "$code"
has "#5110 the commit under the merge cannot be read: says it could not take over" "COULD NOT TAKE OVER" "$out"
is "#5110 the commit under the merge cannot be read: nothing posted" 0 "$(posted_count)"
updated_4036 1800 $((5 * 86400))
echo "soon c0c0" >"$FAKE/commit.$OWN"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 the commit under the merge has no time: exit 2" 2 "$code"
is "#5110 the commit under the merge has no time: nothing posted" 0 "$(posted_count)"
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
: >"$FAKE/fail_branch"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 the branch's newest commit cannot be read: exit 2" 2 "$code"
is "#5110 the branch's newest commit cannot be read: nothing posted" 0 "$(posted_count)"
staged_4036 "$(theirs $((25 * 3600)) claim "$LAPSED")"
echo "$LAPSED sometime push $OWN $MERGE" >"$FAKE/pushes"
run takeover "$REPO" 4036 "$LAPSED" "$WHY"
is "#5110 a push with no time: exit 2" 2 "$code"
has "#5110 a push with no time: says it could not take over" "COULD NOT TAKE OVER" "$out"
is "#5110 a push with no time: nothing posted" 0 "$(posted_count)"

# 21e. The age on a hold line is the own commit's, and it says what it left out.
new_case
echo "fix/3317-left-behind" >"$FAKE/branches"
updated_branch fix/3317-left-behind 1800 $((5 * 86400))
run check "$REPO" 3317 "$MINE"
is "#5110 a held branch whose newest commit is GitHub's merge of the default branch: exit 1" 1 "$code"
has "#5110 a held branch whose newest commit is GitHub's merge of the default branch: the age is the own commit's" \
  "remote branch: fix/3317-left-behind, last commit 5 days ago ($UPDATE_WORDS, 30 minutes ago, is not counted)" "$out"
is "#5110 a held branch whose newest commit is such a merge: one more read for what it merged in" 1 "$(calls_to '/compare/')"
is "#5110 a held branch whose newest commit is such a merge: one more read for the commit under it" 1 "$(calls_to '/git/commits/')"
new_case
printf '4100\tfix/steps-pane\tFix the pane\tCloses #3317\n' >"$FAKE/prs"
updated_branch fix/steps-pane 1800 $((5 * 86400))
run check "$REPO" 3317 "$MINE"
has "#5110 a held pull request whose newest commit is GitHub's merge of the default branch: the age is the own commit's" \
  "pull request: #4100 (fix/steps-pane) Fix the pane, last commit 5 days ago ($UPDATE_WORDS, 30 minutes ago, is not counted)" "$out"
# A pull request and its own branch both hold, on two lines: the branch is read once for the two.
new_case
printf '4100\tfix/3317-left-behind\tFix the pane\tCloses #3317\n' >"$FAKE/prs"
echo "fix/3317-left-behind" >"$FAKE/branches"
updated_branch fix/3317-left-behind 1800 $((5 * 86400))
run check "$REPO" 3317 "$MINE"
has "#5110 a pull request and its branch both hold: the pull request's line gives the age" "pull request: #4100 (fix/3317-left-behind) Fix the pane, last commit 5 days ago ($UPDATE_WORDS" "$out"
has "#5110 a pull request and its branch both hold: the branch's line gives the age" "remote branch: fix/3317-left-behind, last commit 5 days ago ($UPDATE_WORDS" "$out"
is "#5110 a pull request and its branch both hold: the branch's newest commit is read once" 1 "$(calls_to '/branches/fix/3317-left-behind')"
is "#5110 a pull request and its branch both hold: what it merged in and the commit under it are read once" "1 1" "$(calls_to '/compare/') $(calls_to '/git/commits/')"
# A merge made on a Mac is the last commit, and nothing is said to be left out.
new_case
echo "fix/3317-left-behind" >"$FAKE/branches"
updated_branch fix/3317-left-behind 1800 $((5 * 86400))
: >"$FAKE/github_made"
run check "$REPO" 3317 "$MINE"
has "#5110 a held branch whose newest commit is a merge made on a Mac: the age is the merge's" "remote branch: fix/3317-left-behind, last commit 30 minutes ago" "$out"
lacks "#5110 a held branch whose newest commit is a merge made on a Mac: nothing left out" "is not counted" "$out"
# The merge cannot be judged: still held, and the time is unknown, never the merge's or the own commit's.
new_case
echo "fix/3317-left-behind" >"$FAKE/branches"
updated_branch fix/3317-left-behind 1800 $((5 * 86400))
: >"$FAKE/fail_compare"
run check "$REPO" 3317 "$MINE"
is "#5110 a held branch whose merge cannot be judged: still exit 1" 1 "$code"
has "#5110 a held branch whose merge cannot be judged: says the time is unknown" "last commit time could not be read (gh: HTTP 502 simulated" "$out"
lacks "#5110 a held branch whose merge cannot be judged: never the merge's age" "last commit 30 minutes ago" "$out"
lacks "#5110 a held branch whose merge cannot be judged: never the own commit's age" "last commit 5 days ago" "$out"
# A branch whose newest commit is its own costs the one read it always did.
new_case
echo "fix/3317-left-behind" >"$FAKE/branches"
echo "fix/3317-left-behind $((NOW - 5 * 3600))" >"$FAKE/commits"
run check "$REPO" 3317 "$MINE"
has "#5110 a held branch whose newest commit is its own: the age as before" "remote branch: fix/3317-left-behind, last commit 5 hours ago" "$out"
lacks "#5110 a held branch whose newest commit is its own: nothing left out" "is not counted" "$out"
is "#5110 a held branch whose newest commit is its own: one read of the branch" 1 "$(calls_to '/branches/fix/3317-left-behind')"
is "#5110 a held branch whose newest commit is its own: no read of a merge" "0 0" "$(calls_to '/compare/') $(calls_to '/git/commits/')"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
