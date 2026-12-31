#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -f "$DIR/lib/wall-yardstick.sh" ] || {
  echo "FAIL: $(basename "$0"): lib/wall-yardstick.sh is missing, so this suite cannot time what it waits for. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
. "$DIR/lib/wall-yardstick.sh"
HOOK="$DIR/superseded-rerun-gate.sh"
WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }

REAL_PY="$(command -v python3 || true)"
[ -n "$REAL_PY" ] || { echo "test-superseded-rerun-gate: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

FX="$WORK/fx"
BIN="$WORK/bin"
REPO="$WORK/repo"
OTHER="$WORK/other"
EMPTY="$WORK/empty"
mkdir -p "$BIN" "$REPO" "$OTHER" "$EMPTY" "$WORK/home" "$WORK/tmp"

cat > "$BIN/gh" <<'GH'
#!/bin/bash
D="$FAKE_GH_DIR"
MADE_UP="SECRET""VALUE-"
tok="${GH_TOKEN-${GITHUB_TOKEN-}}"
case "$tok" in "$MADE_UP"*) mark="${tok#"$MADE_UP"}" ;; "") mark=none ;; *) mark=other ;; esac
printf '%s\tPWD=%s\tGH_REPO=%s\tGH_HOST=%s\tTOKEN=%s\n' "${*//$MADE_UP/}" "$PWD" "${GH_REPO-}" "${GH_HOST-}" "$mark" >> "$D/calls"
if [ "$1 ${2-} ${3-}" = "auth token -u" ]; then
  [ "${4-}" = missing-acct ] && { echo "no oauth token found for github.com account missing-acct" >&2; exit 1; }
  printf '%s%s\n' "$MADE_UP" "${4-}"
  exit 0
fi
[ -e "$D/slow" ] && sleep "$(cat "$D/slow")"
[ -e "$D/fail" ] && { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
[ -e "$D/leak" ] && { echo "HTTP 401: Bad credentials for $tok" >&2; exit 1; }
case "$1 ${2-}" in
  "run view")
    [ -f "$D/run-$3.json" ] || { echo "could not find any workflow run with ID $3" >&2; exit 1; }
    cat "$D/run-$3.json" ;;
  "run list")
    wf=""; br=""; st=""
    while [ $# -gt 0 ]; do
      case "$1" in --workflow) wf="$2"; shift ;; --branch) br="$2"; shift ;; --status) st="-$2"; shift ;; esac
      shift
    done
    f="$D/list-$wf-${br//\//_}$st.json"
    if [ -f "$f" ]; then cat "$f"; else echo "[]"; fi ;;
  "run rerun") echo "$*" >> "$D/writes"; exit 99 ;;
  "api "*)
    case " $* " in *" -X "*|*" --method"*|*" -f "*|*" -F "*|*" --field"*|*" --raw-field"*|*" --input"*) echo "$*" >> "$D/writes"; exit 99 ;; esac
    id="${2##*/}"
    case "$id" in "runs?check_suite_id="*) id="${id#*=}"; [ -f "$D/suite-$id" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }; cat "$D/suite-$id"; exit 0 ;; esac
    case "$2" in
      */check-runs/*) [ -f "$D/check-$id" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }; cat "$D/check-$id"; exit 0 ;;
      */check-suites/*) [ -f "$D/csuite-$id" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }; cat "$D/csuite-$id"; exit 0 ;;
    esac
    [ -f "$D/job-$id" ] || { echo "HTTP 404: Not Found" >&2; exit 1; }
    cat "$D/job-$id" ;;
  *) echo "unexpected gh call: $*" >&2; exit 98 ;;
esac
GH
chmod +x "$BIN/gh"

run_json(){
  "$REAL_PY" -c '
import json, sys
i, n, wf, name, branch, status, conclusion = sys.argv[1:8]
print(json.dumps({"databaseId": int(i), "number": int(n), "workflowDatabaseId": int(wf), "workflowName": name,
                  "headBranch": branch, "headSha": "%040x" % int(n), "status": status, "conclusion": conclusion,
                  "url": "https://github.example/o/r/actions/runs/" + i}))' "$@"
}
list_json(){
  "$REAL_PY" -c '
import json, sys
rows = []
for word in sys.argv[1:]:
    n, status, conclusion = word.split(":")
    rows.append({"databaseId": 9000 + int(n), "number": int(n), "headSha": "%040x" % int(n), "status": status,
                 "conclusion": conclusion, "url": "https://github.example/o/r/actions/runs/%d" % (9000 + int(n))})
print(json.dumps(rows))' "$@"
}

scenario(){
  rm -rf "$FX"; mkdir -p "$FX"; : > "$FX/calls"
  run_json 100 40 111 "Deploy production" main completed failure > "$FX/run-100.json"
  printf '100\n' > "$FX/job-700"
  printf '100\n' > "$FX/suite-900"
  printf 'github-actions\n' > "$FX/check-700"
  printf 'github-actions\n' > "$FX/csuite-900"
  printf 'some-ci\n' > "$FX/check-701"
  printf 'some-ci\n' > "$FX/csuite-901"
  printf 'github-actions\n' > "$FX/csuite-902"
  printf '\n' > "$FX/suite-902"
  case "$1" in
    shell-branch)
      run_json 100 40 111 "Deploy production" 'feat/a;b$c' completed failure > "$FX/run-100.json"
      list_json 42:completed:success 40:completed:failure > "$FX/list-111-feat_a;b\$c.json" ;;
    success)     list_json 42:completed:success 41:completed:failure 40:completed:failure > "$FX/list-111-main.json" ;;
    in-progress) list_json 41:in_progress: 40:completed:failure > "$FX/list-111-main.json" ;;
    queued)      list_json 41:queued: 40:completed:failure > "$FX/list-111-main.json" ;;
    later-failure) list_json 42:completed:failure 41:completed:cancelled 40:completed:failure > "$FX/list-111-main.json" ;;
    newest)      list_json 40:completed:failure 39:completed:success 38:completed:success > "$FX/list-111-main.json" ;;
    newest-succeeded)
      run_json 100 40 111 "Deploy production" main completed success > "$FX/run-100.json"
      list_json 40:completed:success 39:completed:success > "$FX/list-111-main.json" ;;
    newest-running)
      run_json 100 40 111 "Deploy production" main in_progress "" > "$FX/run-100.json"
      list_json 40:in_progress: 39:completed:success > "$FX/list-111-main.json" ;;
    other-branch)
      run_json 100 40 111 "Deploy production" release/2 completed failure > "$FX/run-100.json"
      list_json 40:completed:failure > "$FX/list-111-release_2.json"
      list_json 42:completed:success 41:in_progress: > "$FX/list-111-main.json" ;;
    other-workflow)
      list_json 40:completed:failure > "$FX/list-111-main.json"
      list_json 90:completed:success 89:in_progress: > "$FX/list-222-main.json" ;;
    not-deploy)
      run_json 100 40 111 "tests" main completed failure > "$FX/run-100.json"
      list_json 42:completed:success 41:in_progress: 40:completed:failure > "$FX/list-111-main.json" ;;
    deploy-any-case)
      run_json 100 40 111 "Release and DEPLOY" main completed failure > "$FX/run-100.json"
      list_json 42:completed:success 40:completed:failure > "$FX/list-111-main.json" ;;
    past-the-page)
      "$REAL_PY" -c '
import json
print(json.dumps([{"databaseId": 9000 + n, "number": n, "headSha": "%040x" % n, "status": "completed",
                   "conclusion": "failure", "url": "u"} for n in range(240, 140, -1)]))' > "$FX/list-111-main.json"
      list_json 60:completed:success > "$FX/list-111-main-success.json" ;;
    past-the-page-clean)
      "$REAL_PY" -c '
import json
print(json.dumps([{"databaseId": 9000 + n, "number": n, "headSha": "%040x" % n, "status": "completed",
                   "conclusion": "failure", "url": "u"} for n in range(240, 140, -1)]))' > "$FX/list-111-main.json"
      list_json 39:completed:success > "$FX/list-111-main-success.json" ;;
    *) echo "no scenario $1" >&2; exit 2 ;;
  esac
}

payload_for(){
  "$REAL_PY" -c 'import json, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2], "session_id": "s"}))' "$1" "$2"
}
run_hook(){
  payload_for "$1" "${2:-$REPO}" > "$WORK/in.json"
  OUT="$(cd "$REPO" && env -u GH_REPO -u GH_HOST -u GH_TOKEN -u GITHUB_TOKEN HOME="$WORK/home" TMPDIR="$WORK/tmp" PATH="$BIN:$PATH" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 SUPERSEDED_RERUN_SECONDS="${SECONDS_GIVEN:-}" bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
}
no_value(){
  case "$OUT" in *SECRETVALUE*) bad "$1: the token's value is in what the gate said: ${OUT:0:400}"; return ;; esac
  local held
  held="$(grep -rl SECRETVALUE "$WORK" 2>/dev/null | grep -v -x -F "$WORK/in.json")"
  if [ -z "$held" ]; then ok; else bad "$1: the token's value was written to: $held"; fi
}
no_write(){ [ ! -e "$FX/writes" ] || bad "$1: the gate itself ran a gh call that writes: $(head -3 "$FX/writes")"; }
refused(){
  local label="$1" command="$2"; shift 2
  run_hook "$command"
  if [ "$RC" -ne 2 ]; then bad "$label: expected a refusal (exit 2), got exit $RC: ${OUT:0:300}"; return; fi
  local word
  for word in "BLOCKED" "claude-config#5210" "$@"; do
    case "$OUT" in *"$word"*) ;; *) bad "$label: the refusal does not say '$word': ${OUT:0:600}"; return ;; esac
  done
  no_write "$label"
  ok
}
passed(){
  run_hook "$2"
  if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then no_write "$1"; ok; else bad "$1: expected a silent pass, got exit $RC: ${OUT:0:300}"; fi
}
asked(){
  case "$(cat "$FX/calls")" in *"$2"*) ok ;; *) bad "$1: GitHub was not asked '$2'. It was asked: $(tr '\n' '|' < "$FX/calls" | cut -c1-600)" ;; esac
}
never_asked(){ if [ -s "$FX/calls" ]; then bad "$1: GitHub was asked, and should not have been: $(head -2 "$FX/calls")"; else ok; fi; }

echo "rule 1: a rerun of a deploy run never goes ahead while a newer run of that workflow on the same branch has succeeded"
scenario success
refused "RULE 1 superseded by a success" "gh run rerun 100" "number 42" "has succeeded" "gh workflow run" "main" "Deploy production"
asked "RULE 1 superseded by a success" "--workflow 111 --branch main"

echo "a newer run still in progress blocks the rerun too"
scenario in-progress
refused "superseded by a run in progress" "gh run rerun 100" "number 41" "in progress" "gh workflow run"
scenario queued
refused "superseded by a run waiting to start" "gh run rerun 100" "number 41" "in progress"

echo "rule 2: a rerun of the newest deploy run, or of one nothing newer superseded, is never refused"
scenario newest
passed "RULE 2 the newest run" "gh run rerun 100"
asked "RULE 2 the newest run" "run view 100"
asked "RULE 2 the newest run" "--workflow 111 --branch main"
scenario newest-succeeded
passed "RULE 2 the newest run, which succeeded, is not newer than itself" "gh run rerun 100"
asked "RULE 2 the newest run, which succeeded, is not newer than itself" "--workflow 111 --branch main"
scenario newest-running
passed "RULE 2 the newest run, still running, is not newer than itself" "gh run rerun 100"
scenario later-failure
passed "RULE 2 newer runs that all failed or were canceled" "gh run rerun 100"
asked "RULE 2 newer runs that all failed or were canceled" "--workflow 111 --branch main"
scenario other-branch
passed "RULE 2 a newer success on another branch" "gh run rerun 100"
asked "RULE 2 a newer success on another branch" "--workflow 111 --branch release/2"
scenario other-workflow
passed "RULE 2 a newer success of another workflow" "gh run rerun 100"
asked "RULE 2 a newer success of another workflow" "--workflow 111 --branch main"

echo "a workflow whose name does not hold deploy is never refused, and one that holds it in any case is"
scenario not-deploy
passed "a workflow not named deploy" "gh run rerun 100"
passed "a workflow not named deploy, its failed jobs" "gh run rerun 100 --failed"
scenario deploy-any-case
refused "deploy in capitals" "gh run rerun 100" "number 42" "Release and DEPLOY"

echo "more newer runs than one page holds"
scenario past-the-page
refused "a success older than the newest 100 runs and newer than the rerun" "gh run rerun 100" "number 60" "has succeeded"
scenario past-the-page-clean
passed "100 newer failures and no newer success" "gh run rerun 100"
asked "100 newer failures and no newer success" "--status success"

echo "each form of the command, superseded and not"
forms(){
  local want="$1" label="$2" command="$3" ask="${4:-}"
  if [ "$want" = refuse ]; then refused "$label (superseded)" "$command" "number 42"; else passed "$label (newest)" "$command"; fi
  [ -z "$ask" ] || asked "$label" "$ask"
}
for want in refuse pass; do
  each(){ if [ "$want" = refuse ]; then scenario success; else scenario newest; fi; forms "$want" "$@"; }
  each "--failed" "gh run rerun 100 --failed"
  each "--debug" "gh run rerun 100 -d"
  each "--job" "gh run rerun --job 700" "actions/jobs/700"
  each "--job=" "gh run rerun --job=700 --failed" "actions/jobs/700"
  each "-j" "gh run rerun -j 700" "actions/jobs/700"
  each "-R" "gh run rerun 100 -R o/r" "run view 100 -R o/r"
  each "-R in front" "gh -R o/r run rerun 100" "run view 100 -R o/r"
  each "--repo" "gh run rerun --repo o/r 100" "run view 100 -R o/r"
  each "--repo=" "gh run rerun 100 --repo=o/r" "run view 100 -R o/r"
  each "--job with -R" "gh run rerun --job 700 -R o/r" "repos/o/r/actions/jobs/700"
  each "GH_REPO" "GH_REPO=o/r gh run rerun 100" "GH_REPO=o/r"
  each "GH_REPO exported" "export GH_REPO=o/r; gh run rerun 100" "GH_REPO=o/r"
  each "env GH_REPO" "env GH_REPO=o/r gh run rerun 100 --failed" "GH_REPO=o/r"
  each "a cd in front" "cd $OTHER && gh run rerun 100" "PWD=$OTHER"
  each "a runner in front" "rtk gh run rerun 100"
  each "a path to gh" "/opt/homebrew/bin/gh run rerun 100"
  each "inside bash -c" "bash -c 'gh run rerun 100'"
  each "in a chain" "git status && gh run rerun 100 2>&1 | tail -3"
  each "quoted apart" 'gh run re"run" 100'
  each "gh api rerun" "gh api -X POST repos/o/r/actions/runs/100/rerun" "run view 100 -R o/r"
  each "gh api rerun, placeholders" "gh api --method POST repos/{owner}/{repo}/actions/runs/100/rerun" "run view 100 --json"
  each "gh api rerun, method glued and lower case" "gh api --method=post /repos/o/r/actions/runs/100/rerun"
  each "gh api rerun-failed-jobs" "gh api -X POST repos/o/r/actions/runs/100/rerun-failed-jobs"
  each "gh api rerun, method implied by a field" "gh api repos/o/r/actions/runs/100/rerun -f enable_debug_logging=true"
  each "gh api a job's rerun" "gh api -X POST /repos/o/r/actions/jobs/700/rerun" "repos/o/r/actions/jobs/700"
  each "gh api a full address" "gh api -X POST https://api.github.com/repos/o/r/actions/runs/100/rerun" "run view 100 -R github.com/o/r"
  each "FINDING 2 gh api -iX POST" "gh api -iX POST repos/o/r/actions/runs/100/rerun" "run view 100 -R o/r"
  each "FINDING 2 gh api -iXPOST" "gh api -iXPOST repos/o/r/actions/runs/100/rerun" "run view 100 -R o/r"
  each "FINDING 2 gh api -iX=post -fa=b" "gh api -iX=post -fa=b repos/o/r/actions/runs/100/rerun"
  each "FINDING 3 the method in front of api" "gh -X POST api repos/o/r/actions/runs/100/rerun" "run view 100 -R o/r"
  each "FINDING 4 -Ro/r" "gh run rerun 100 -Ro/r" "run view 100 -R o/r"
  each "FINDING 4 -j700" "gh run rerun -j700" "actions/jobs/700"
  each "FINDING 4 -dj700" "gh run rerun -dj700" "actions/jobs/700"
  each "FINDING 4 -dR o/r" "gh run rerun -dR o/r 100" "run view 100 -R o/r"
  each "the run behind --" "gh run rerun --failed -- 100"
  each "FINDING 1 an account named on the command" 'GH_TOKEN=$(gh auth token -u other-acct) gh run rerun 100' "TOKEN=other-acct"
  asked "FINDING 1 the account's token is asked for" "auth token -u other-acct"
  each "FINDING 1 an account named in GITHUB_TOKEN" 'GITHUB_TOKEN=$(gh auth token -u other-acct) gh run rerun 100 --failed' "TOKEN=other-acct"
  each "FINDING 1 an account by env" 'env GH_TOKEN=$(gh auth token -u other-acct) gh run rerun --job 700' "TOKEN=other-acct"
  each "FINDING 1 a token written out" 'GH_TOKEN=SECRETVALUE-lit gh run rerun 100' "TOKEN=lit"
  no_value "FINDING 1 a token written out ($want)"
  each "TRIED a check suite asked for again" "gh api -X POST repos/o/r/check-suites/900/rerequest" "check_suite_id=900"
  each "TRIED a check run asked for again" "gh api -X POST repos/o/r/check-runs/700/rerequest" "actions/jobs/700"
done

echo "the fresh deploy the refusal names runs as printed: the same repository, account and folder, the branch quoted"
scenario success
refused "FINDING 5 the fresh deploy, plain" "gh run rerun 100" ": gh workflow run 111 --ref main, or"
refused "FINDING 5 the fresh deploy, -R" "gh run rerun 100 -R o/r" ": gh workflow run 111 --ref main -R o/r, or"
refused "FINDING 5 the fresh deploy, GH_REPO" "GH_REPO=o/r gh run rerun 100" ": GH_REPO=o/r gh workflow run 111 --ref main, or"
refused "FINDING 5 the fresh deploy, GH_REPO exported" "export GH_REPO=o/r; gh run rerun 100" ": GH_REPO=o/r gh workflow run 111 --ref main, or"
refused "FINDING 5 the fresh deploy, GH_HOST" "GH_HOST=gh.example GH_REPO=o/r gh run rerun 100" ": GH_HOST=gh.example GH_REPO=o/r gh workflow run 111 --ref main, or"
refused "FINDING 5 the fresh deploy, a cd in front" "cd $OTHER && gh run rerun 100" ": cd $OTHER && gh workflow run 111 --ref main, or"
refused "FINDING 5 the fresh deploy, an account" 'GH_TOKEN=$(gh auth token -u other-acct) gh run rerun 100' ': GH_TOKEN=$(gh auth token -u other-acct) gh workflow run 111 --ref main, or'
no_value "FINDING 5 the fresh deploy, an account"
refused "FINDING 5 the fresh deploy, a token written out" 'GH_TOKEN=SECRETVALUE-lit gh run rerun 100' ": gh workflow run 111 --ref main, or" "with the same GH_TOKEN"
no_value "FINDING 5 the fresh deploy, a token written out"
scenario shell-branch
refused "FINDING 5 the fresh deploy, a branch holding shell characters" "gh run rerun 100" ": gh workflow run 111 --ref 'feat/a;b\$c', or"

echo "an account or a token the gate cannot read is refused by name, and no token's value is ever said or written"
scenario newest
refused "FINDING 1 a token in a variable" 'GH_TOKEN=$TOK gh run rerun 100' "GH_TOKEN" "cannot be read before the command runs"
never_asked "FINDING 1 a token in a variable"
refused "FINDING 1 a token from another command" 'GITHUB_TOKEN=$(cat ~/.tok) gh run rerun 100' "GITHUB_TOKEN" "cannot be read before the command runs"
refused "FINDING 1 an account exported earlier, which the reader gives in another shape" 'export GH_TOKEN=$(gh auth token -u other-acct); gh run rerun 100' "GH_TOKEN" "cannot be read before the command runs"
refused "FINDING 1 a token added to" 'GH_TOKEN+=x gh run rerun 100' "GH_TOKEN" "cannot be read before the command runs"
refused "FINDING 1 a repository added to" 'GH_REPO+=x gh run rerun 100' "GH_REPO" "cannot be read before the command runs"
never_asked "FINDING 1 forms that cannot be read"
refused "FINDING 1 an account with no token on this Mac" 'GH_TOKEN=$(gh auth token -u missing-acct) gh run rerun 100' "missing-acct" "GitHub could not be read" "no token"
scenario success
: > "$FX/leak"
refused "FINDING 1 gh repeating the account's token in its error" 'GH_TOKEN=$(gh auth token -u other-acct) gh run rerun 100' "GitHub could not be read" "Bad credentials"
no_value "FINDING 1 gh repeating the account's token in its error"
refused "FINDING 1 gh repeating a written token in its error" 'GH_TOKEN=SECRETVALUE-lit gh run rerun 100' "GitHub could not be read" "Bad credentials"
no_value "FINDING 1 gh repeating a written token in its error"
scenario newest
refused "TRIED GH_REPO set on a line of its own" "GH_REPO=o/r; export GH_REPO; gh run rerun 100" "GH_REPO" "line of its own"
refused "TRIED GH_REPO exported with no value" "export GH_REPO; gh run rerun 100" "GH_REPO" "line of its own"
refused "TRIED a token set on a line of its own" 'GH_TOKEN=SECRETVALUE-lit; gh run rerun 100' "GH_TOKEN" "line of its own"
no_value "TRIED a token set on a line of its own"
never_asked "TRIED settings on a line of their own"

echo "the review of aed39bfe6 and of 7dab0118f"
scenario success
refused "ROUND 3 a cd to a folder in a variable" 'cd "$DIR" && gh run rerun 100' "cd" "--repo" "cannot be read before the command runs"
refused "ROUND 3 a cd to a folder that is not there" "cd /nonexistent-5210 && gh run rerun 100" "cd" "--repo"
refused "ROUND 3 a cd to a folder in a variable, placeholders in the address" 'cd "$DIR" && gh api -X POST repos/{owner}/{repo}/actions/runs/100/rerun' "cd" "--repo"
never_asked "ROUND 3 a cd that cannot be read"
refused "ROUND 3 a cd that cannot be read, the repository named" 'cd "$DIR" && gh run rerun 100 -R o/r' ": gh workflow run 111 --ref main -R o/r, or"
refused "ROUND 3 a cd that cannot be read, GH_REPO named" 'cd "$DIR" && GH_REPO=o/r gh run rerun 100' ": GH_REPO=o/r gh workflow run 111 --ref main, or"
scenario success
refused "ROUND 3 a run in a substitution holding a space" 'gh api -X POST repos/o/r/actions/runs/$(cat id)/rerun' "cannot be read before the command runs"
refused "ROUND 3 a method in a substitution holding a space" 'gh api -X $(echo POST) repos/o/r/actions/runs/100/rerun' "cannot be read before the command runs"
refused "ROUND 3 a GraphQL rerequest" "gh api graphql -f query='mutation { rerequestCheckSuite(input: {}) { clientMutationId } }'" "GraphQL"
never_asked "ROUND 3 calls that cannot be read"
passed "ROUND 3 a GraphQL read" "gh api graphql -f query='query { viewer { login } }'"
refused "ROUND 3 the fresh deploy names the variable the token was written as" 'GITHUB_TOKEN=SECRETVALUE-lit gh run rerun 100' "with the same GITHUB_TOKEN"
no_value "ROUND 3 the fresh deploy names the variable the token was written as"
refused "ROUND 3 an exported account is told where to write it" 'export GH_TOKEN=$(gh auth token -u other-acct); gh run rerun 100' "on the rerun command itself"
scenario success
passed "ROUND 3 a check run of another app" "gh api -X POST repos/o/r/check-runs/701/rerequest"
asked "ROUND 3 a check run of another app" "check-runs/701"
scenario success
passed "ROUND 3 a check suite of another app" "gh api -X POST repos/o/r/check-suites/901/rerequest"
asked "ROUND 3 a check suite of another app" "check-suites/901"
scenario success
passed "ROUND 3 an Actions check suite with no run" "gh api -X POST repos/o/r/check-suites/902/rerequest"
refused "ROUND 3 a check run GitHub does not find" "gh api -X POST repos/o/r/check-runs/702/rerequest" "GitHub could not be read"
scenario success
refused "ROUND 4 an address held whole in a variable" 'URL=repos/o/r/actions/runs/100/rerun; gh api -X POST "$URL"' "cannot be read before the command runs"
refused "ROUND 4 an address held whole in a substitution" 'gh api -X POST "$(gh api repos/o/r/actions/runs/100 --jq .rerun_url)"' "cannot be read before the command runs"
refused "ROUND 4 an address in a variable, the post implied by a field" 'URL=repos/o/r/actions/runs/100/rerun; gh api "$URL" -f enable_debug_logging=true' "cannot be read before the command runs"
passed "ROUND 4 a comment that says rerun and holds one backtick" "gh api -X POST repos/o/r/issues/5/comments -f body='please rerun the \` job'"
passed "ROUND 4 a comment that says rerun and opens a substitution it never closes" "gh api -X POST repos/o/r/issues/5/comments -f body='rerun with \$( once'"
passed "ROUND 5 a comment that says rerun, gh's own placeholders in the address" "gh api repos/{owner}/{repo}/issues/5/comments -f body='please rerun the job'"
passed "ROUND 5 a comment that says rerun, the issue in a variable" "gh api repos/o/r/issues/\$N/comments -f body='please rerun the job'"
refused "ROUND 5 the run and the last part of the address in variables" 'WHAT=rerun; gh api -X POST repos/o/r/actions/runs/$ID/$WHAT' "cannot be read before the command runs"
passed "ROUND 6 a comment that says rerun, the first part of the address in a variable" "gh api -X POST \"\$API/repos/o/r/issues/5/comments\" -f body='please rerun the job'"
refused "ROUND 6 a first part in a variable, a written rerun at the end" 'gh api -X POST "$API/repos/o/r/actions/runs/$ID/rerun"' "cannot be read before the command runs"
refused "ROUND 6 a first part and a last part in variables" 'WHAT=rerun; gh api -X POST "$API/repos/o/r/issues/$WHAT"' "cannot be read before the command runs"
passed "ROUND 4 a read of an address in a variable" 'URL=repos/o/r/actions/runs/100; gh api "$URL" --jq .rerun_url'
passed "ROUND 4 a read cut into words" 'gh api repos/o/r/actions/runs/$(cat id) --jq .rerun_url'
passed "ROUND 4 a post to an address in a variable that names no rerun" 'gh api -X POST "$URL" -f body=hello'
refused "ROUND 3 a check suite GitHub does not find" "gh api -X POST repos/o/r/check-suites/903/rerequest" "GitHub could not be read"

echo "a form the gate cannot settle is refused in words that say so"
scenario newest
refused "no run id" "gh run rerun" "names no run" "prompt"
never_asked "no run id"
refused "no run id, only --failed" "gh run rerun --failed" "names no run"
refused "a run id in a variable" 'gh run rerun $RUN' 'cannot be read before the command runs' '$RUN'
refused "a job id in a substitution" 'gh run rerun --job "$(cat id)"' 'cannot be read before the command runs'
refused "a repository in a variable" 'gh run rerun 100 -R "$R"' 'cannot be read before the command runs'
refused "GH_REPO in a variable" 'GH_REPO=$R gh run rerun 100' 'cannot be read before the command runs'
refused "an API rerun with its run in a variable" 'gh api -X POST repos/o/r/actions/runs/$RUN/rerun' 'cannot be read before the command runs'
refused "an API rerun with its method in a variable" 'gh api -X "$M" repos/o/r/actions/runs/100/rerun' 'cannot be read before the command runs'
refused "a run id that is no number" "gh run rerun latest" "names no run by its number"

echo "what only reads or asks for help passes without asking GitHub"
scenario success
passed "help" "gh run rerun --help"
never_asked "help"
passed "an API read of a rerun address" "gh api repos/o/r/actions/runs/100/rerun"
never_asked "an API read of a rerun address"
passed "gh run view" "gh run view 100 --log-failed"
passed "gh run list" "gh run list --workflow deploy.yml --limit 5"
passed "gh run watch" "gh run watch 100"
passed "a fresh deploy" "gh workflow run deploy.yml --ref main"
passed "a read of a check suite" "gh api repos/o/r/check-suites/900/rerequest"
never_asked "reads and a fresh deploy"

echo "a mention passes without asking GitHub"
passed "an echo" "echo gh run rerun 100"
passed "a grep" "grep -rn 'gh run rerun' payload/hooks"
passed "a commit message" "git commit -m 'Refuse gh run rerun 100 of a superseded deploy'"
passed "a heredoc no shell reads" "cat > notes.txt <<'EOF'
gh run rerun 100
EOF"
never_asked "a mention"

echo "rule 3: when GitHub cannot be read the gate refuses and says so"
scenario newest
: > "$FX/fail"
refused "RULE 3 gh failing" "gh run rerun 100" "GitHub could not be read" "HTTP 502" "not judged"
refused "RULE 3 gh failing, a job" "gh run rerun --job 700" "GitHub could not be read"
refused "RULE 3 gh failing, the API form" "gh api -X POST repos/o/r/actions/runs/100/rerun" "GitHub could not be read"
scenario not-deploy
: > "$FX/fail"
refused "RULE 3 gh failing on a run that is no deploy" "gh run rerun 100" "GitHub could not be read"
scenario newest
rm -f "$FX/run-100.json"
refused "RULE 3 a run GitHub does not find" "gh run rerun 100" "GitHub could not be read" "could not find"
scenario newest
printf 'not json\n' > "$FX/run-100.json"
refused "RULE 3 an answer that is not JSON" "gh run rerun 100" "GitHub could not be read"
scenario newest
printf 'not json\n' > "$FX/list-111-main.json"
refused "RULE 3 a list that is not JSON" "gh run rerun 100" "GitHub could not be read"
scenario newest
printf '{"number": "forty", "workflowName": "Deploy", "headBranch": "main", "workflowDatabaseId": 111}\n' > "$FX/run-100.json"
refused "RULE 3 a run number that is no number" "gh run rerun 100" "GitHub could not be read"
scenario newest
printf 'x\n' > "$FX/job-700"
refused "RULE 3 a job whose run is no number" "gh run rerun --job 700" "GitHub could not be read"
scenario newest
EMPTYBIN="$WORK/nogh"; mkdir -p "$EMPTYBIN"
ln -s "$REAL_PY" "$EMPTYBIN/python3"
payload_for "gh run rerun 100" "$REPO" > "$WORK/in.json"
OUT="$(cd "$REPO" && PATH="$EMPTYBIN" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 /bin/bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
if [ "$RC" -eq 2 ] && [[ "$OUT" == *"GitHub could not be read"* ]]; then ok; else bad "RULE 3 gh not installed: expected a refusal saying GitHub could not be read, got exit $RC: ${OUT:0:300}"; fi

echo "GitHub slow: the gate refuses in its own words inside its time limit"
scenario newest
printf '8\n' > "$FX/slow"
wall_begin gh-slow
SECONDS_GIVEN=1 refused "RULE 3 gh slow" "gh run rerun 100" "did not answer" "not judged"
if wall_within 4 8; then ok; else bad "GitHub slow: with a limit of 1 second and a gh that answers after 8, the refusal $WALL_SAID, so the gate waited for gh"; fi
scenario newest
passed "the same rerun once gh answers" "gh run rerun 100"

echo "a call naming no rerun is answered with bash builtins alone"
scenario success
payload_for "ls -la" "$REPO" > "$WORK/in.json"
OUT="$(cd "$REPO" && PATH="$EMPTY" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 /bin/bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then ok; else bad "a call naming no rerun, with nothing on PATH: expected a silent pass, got exit $RC: ${OUT:0:300}"; fi
payload_for "git push origin main" "$REPO" > "$WORK/in.json"
OUT="$(cd "$REPO" && PATH="$EMPTY" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 /bin/bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then ok; else bad "a push, with nothing on PATH: expected a silent pass, got exit $RC: ${OUT:0:300}"; fi
never_asked "a call naming no rerun"

echo "a rerun the gate cannot read word by word is refused, and a mention it cannot read passes"
payload_for "gh run rerun 100" "$REPO" > "$WORK/in.json"
OUT="$(cd "$REPO" && PATH="$EMPTY" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 /bin/bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
if [ "$RC" -eq 2 ] && [[ "$OUT" == *"could not be read word by word"* ]] && [[ "$OUT" == *"python3"* ]]; then ok; else bad "python3 missing: expected a refusal saying the command could not be read, got exit $RC: ${OUT:0:300}"; fi
printf '{"tool_name": "Bash", "tool_input": {"command": "gh run rerun 100 && echo \\"cut' > "$WORK/in.json"
OUT="$(cd "$REPO" && PATH="$BIN:$PATH" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
if [ "$RC" -eq 2 ] && [[ "$OUT" == *"could not be read word by word"* ]]; then ok; else bad "a payload cut short: expected a refusal saying the command could not be read, got exit $RC: ${OUT:0:300}"; fi
payload_for "ls rerun-notes.txt" "$REPO" > "$WORK/in.json"
OUT="$(cd "$REPO" && PATH="$EMPTY" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 /bin/bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ]; then ok; else bad "python3 missing and no gh named: expected a pass, got exit $RC: ${OUT:0:300}"; fi
printf '%s' '{"hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": {"file_path": "/x/notes.md", "old_string": "a", "new_string": "gh run rerun 100"}, "cwd": "/x"}' > "$WORK/in.json"
OUT="$(cd "$REPO" && PATH="$BIN:$PATH" FAKE_GH_DIR="$FX" HOOK_TIME_OFF=1 bash "$HOOK" < "$WORK/in.json" 2>&1)"; RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then ok; else bad "an Edit that writes the words: expected a silent pass, got exit $RC: ${OUT:0:300}"; fi
never_asked "unread calls"

echo "a rerun whose word only a pair of braces makes is judged, with lib/brace-pair.sh there, gone and cut short"
scenario success
refused "a rerun whose word a pair of braces makes" "gh run {--repo=o/r,rer}un 100" "number 42" "has succeeded"
scenario success
passed "control: a pair that makes no rerun" "ls src/{a,b}"
never_asked "control: a pair that makes no rerun"
. "$DIR/lib/hooks-without.sh" || bad "lib/hooks-without.sh is missing beside this suite"
KEPT_HOOK="$HOOK"
for bp_how in gone cut; do
  hooks_without "$WORK/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORK/bp-$bp_how"
  HOOK="$WORK/bp-$bp_how/superseded-rerun-gate.sh"
  scenario success
  refused "a rerun whose word a pair of braces makes, with lib/brace-pair.sh $bp_how" "gh run {--repo=o/r,rer}un 100" "number 42" "has succeeded"
  scenario success
  passed "control: a pair that makes no rerun, with lib/brace-pair.sh $bp_how" "ls src/{a,b}"
  never_asked "control: a pair that makes no rerun, with lib/brace-pair.sh $bp_how"
done
HOOK="$KEPT_HOOK"

echo "the judge superseded_rerun_gate.py answers by its exit code: 0 a pass, 3 a refusal, 4 a command it could not read"
JUDGE="$DIR/superseded_rerun_gate.py"
judge_exit(){
  local want="$1" label="$2"
  OUT="$(cd "$REPO" && env -u GH_REPO -u GH_HOST PATH="$BIN:$PATH" FAKE_GH_DIR="$FX" "$REAL_PY" "$JUDGE" < "$WORK/in.json" 2>&1)"; RC=$?
  if [ "$RC" -eq "$want" ]; then ok; else bad "the judge on $label: expected exit $want, got $RC: ${OUT:0:300}"; fi
}
scenario success
payload_for "gh run rerun 100" "$REPO" > "$WORK/in.json"
judge_exit 3 "a superseded rerun"
case "$OUT" in *"number 42"*"has succeeded"*) ok ;; *) bad "the judge's refusal does not name the newer run: ${OUT:0:300}" ;; esac
scenario newest
payload_for "gh run rerun 100" "$REPO" > "$WORK/in.json"
judge_exit 0 "the newest run"
payload_for "echo gh run rerun 100" "$REPO" > "$WORK/in.json"
judge_exit 0 "a mention"
printf 'not json' > "$WORK/in.json"
judge_exit 4 "a payload that is not JSON"
printf '{"tool_name": "Bash", "tool_input": {"command": ["gh", "run", "rerun", "100"]}}' > "$WORK/in.json"
judge_exit 4 "a command sent as a list"

echo "the judge leaves no bytecode beside the hooks, by its own line and not by the suite's setting"
OWN_LINE='sys.dont_write_bytecode = True'
judge_from_a_copy(){
  local copy="$WORK/$1" how="$2"
  mkdir -p "$copy/lib"
  "$REAL_PY" -B "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$copy/lib" shell-words.py unsure-reading.py > /dev/null \
    || bad "the judge's readers install into a copy of the hooks ($1): lib/install-hook-libs.py refused them"
  if [ "$how" = without-its-line ]; then
    grep -v -x -F -- "$OWN_LINE" "$JUDGE" > "$copy/superseded_rerun_gate.py"
  else
    cp "$JUDGE" "$copy/superseded_rerun_gate.py"
  fi
  OUT="$(cd "$REPO" && env -u GH_REPO -u GH_HOST -u PYTHONDONTWRITEBYTECODE PATH="$BIN:$PATH" FAKE_GH_DIR="$FX" "$REAL_PY" "$copy/superseded_rerun_gate.py" < "$WORK/in.json" 2>&1)"; RC=$?
  LEFT="$(find "$copy" -name '__pycache__' | wc -l | tr -d ' ')"
}
scenario success
payload_for "gh run rerun 100" "$REPO" > "$WORK/in.json"
judge_from_a_copy judge-as-written as-written
if [ "$RC" -eq 3 ]; then ok; else bad "the judge run from a copy of the hooks, with bytecode allowed: expected exit 3, got $RC: ${OUT:0:300}"; fi
if [ "$LEFT" -eq 0 ]; then ok; else bad "running the judge left bytecode beside the hooks ($LEFT folders of it)"; fi
judge_from_a_copy judge-without-its-line without-its-line
if cmp -s "$JUDGE" "$WORK/judge-without-its-line/superseded_rerun_gate.py"; then bad "the judge holds no line reading '$OWN_LINE', so the control took nothing out"; else ok; fi
if [ "$RC" -eq 3 ]; then ok; else bad "the judge with its own line taken out: expected exit 3, got $RC: ${OUT:0:300}"; fi
if [ "$LEFT" -gt 0 ]; then ok; else bad "the judge with its own line taken out left no bytecode either, so the check above cannot fail"; fi

echo "registered once on Bash, blocking on failure"
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
wired="$("$REAL_PY" -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(sum(1 for m in d["hooks"].get("PreToolUse", []) if m.get("matcher") == "Bash"
          for h in m["hooks"] if h.get("command", "").endswith("/hooks/superseded-rerun-gate.sh")
          and h.get("onFailure") == "block" and h.get("timeout") == 30))' "${SETTINGS:-/dev/null}" 2>/dev/null)"
if [ "$wired" = 1 ]; then ok; else bad "superseded-rerun-gate.sh is not registered once as a PreToolUse hook on Bash, blocking on failure, with a limit of 30 seconds (found ${wired:-none})"; fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
