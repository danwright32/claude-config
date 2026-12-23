#!/usr/bin/env bash
MA="${MERGE_AHEAD_UNDER_TEST:-$DIR/lib/merge-ahead.sh}"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1"; echo "  expected: $2"; echo "  actual:   ${3:0:2000}"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then ok; else bad "$1"; echo "  must not contain: $2"; echo "  actual: ${3:0:2000}"; fi; }

# --- the fake gh. "gh api [-X M] [-H h] [-f k=v]... <endpoint>" is answered from $FX/<M>_<endpoint>,
# every character but letters and digits made _, the method GET unless named (a call with fields and
# no method is a POST, as gh makes it). <key>.<n> answers the nth call of that key, before <key>.
# <key>.status makes it fail with that HTTP status, printing <key> first when there is one. A graphql
# call's key carries its p= field, the pull request it asks about.
BIN="$WORKDIR/bin"; mkdir -p "$BIN"
export FX="$WORKDIR/fx"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FX/gh-calls"
[ "${1:-}" = api ] || { echo "fake gh: only api is faked" >&2; exit 3; }
shift
ep=""; m=""; fields=""; p=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) m="$2"; shift 2 ;;
    -H) shift 2 ;;
    -f|-F) fields=1; case "$2" in p=*) p="${2#p=}" ;; esac; shift 2 ;;
    *) [ -z "$ep" ] && ep="$1"; shift ;;
  esac
done
[ -n "$m" ] || { if [ -n "$fields" ]; then m=POST; else m=GET; fi; }
[ "$ep" = graphql ] && ep="graphql_$p"
key="$(printf '%s_%s' "$m" "$ep" | tr -c 'A-Za-z0-9' '_')"
n=$(( $(cat "$FX/$key.count" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$FX/$key.count"
# <key>.snap names a file copied to <key>.snapped as it stood when this call came: what was on disk
# before the write.
[ -e "$FX/$key.snap" ] && cp "$(cat "$FX/$key.snap")" "$FX/$key.snapped" 2>/dev/null
if [ -e "$FX/$key.status" ]; then
  [ -e "$FX/$key" ] && cat "$FX/$key"
  echo "gh: error (HTTP $(cat "$FX/$key.status"))" >&2; exit 1
fi
[ -e "$FX/$key.$n" ] && { cat "$FX/$key.$n"; exit 0; }
[ -e "$FX/$key" ] && { cat "$FX/$key"; exit 0; }
echo "fake gh: unexpected call $m $ep" >&2; exit 3
EOS
chmod +x "$BIN/gh"
export PATH="$BIN:$PATH"
# The allowance floor's state is this suite's own, never the Mac's or a run the shell carries.
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true
key(){ printf '%s_%s' "$1" "$2" | tr -c 'A-Za-z0-9' '_'; }
put(){ printf '%s' "$3" > "$FX/$(key "$1" "$2")"; }      # put <method> <endpoint> <answer>
putn(){ printf '%s' "$4" > "$FX/$(key "$1" "$2").$3"; }  # putn <method> <endpoint> <nth call> <answer>
status(){ printf '%s' "$3" > "$FX/$(key "$1" "$2").status"; }
unstatus(){ rm -f "$FX/$(key "$1" "$2").status"; }
callsof(){ grep -c -e "$1" "$FX/gh-calls" 2>/dev/null || true; }
export MWR_LINE_DIR="$WORKDIR/line"
export MERGE_AHEAD_FIND_WAIT=0
LD="$MWR_LINE_DIR/acme/widget"

R=acme/widget
sha(){ printf '%040d' "$1" | tr 0 "$2"; }
T="$(sha 0 a)"; T2="$(sha 0 b)"; H1="$(sha 0 1)"; H2="$(sha 0 2)"; H2B="$(sha 0 3)"; M="$(sha 0 4)"; W="$(sha 0 5)"
TREE_A="$(sha 0 6)"; TREE_B="$(sha 0 7)"; MSQ="$(sha 0 8)"
NOW=2000000000
# The queue clause's reads: runs queued since an hour before NOW (recent) and those queued before it (old).
CUT="$(jq -rn --argjson n "$NOW" '$n - 3600 | strftime("%Y-%m-%dT%H:%M:%SZ")')"
recentq(){ printf 'repos/%s/actions/runs?status=queued&created=%%3E%%3D%s%s&per_page=1' "$1" "$CUT" "${2:+&head_sha=$2}"; }
oldq(){ printf 'repos/%s/actions/runs?status=queued&created=%%3C%s&per_page=1' "$1" "$CUT"; }
SWITCH='{"enabled":true,"testAhead":true,"depth":2,"workflows":["tests.yml"],"accounts":["helper"],"reuse_inputs":[".github/workflows/*","tools/ci-reuse-green-tree.sh"]}'
WF_YAML='name: tests
on:
  pull_request:
  workflow_dispatch:
    inputs:
      ahead:
        description: started by the merge line
        type: boolean
jobs: {}
'
WF_NO_AHEAD='name: tests
on:
  pull_request:
  workflow_dispatch:
jobs: {}
'
# The branch and ledger name of a tree: the base, the ordered pull requests and heads, the workflows
# and their folder's hash.
tree_h(){ printf '%s 1@%s 2@%s tests.yml %s' "$1" "$2" "$3" "$W" | shasum -a 256 | cut -d ' ' -f 1; }
pull(){ # pull <number> <head> [login] [base] [user type]
  jq -nc --arg h "$2" --arg l "${3:-helper}" --arg b "${4:-main}" --arg t "${5:-User}" \
    '{head: {sha: $h, repo: {full_name: "acme/widget"}}, user: {login: $l, type: $t}, base: {ref: $b}, draft: false, state: "open", changed_files: 1}'
}
world(){ # main at T, PR1 (#1) at H1 holding T, PR2 (#2) at H2, both by helper, eligible, nothing queued
  rm -rf "$FX" "$MWR_LINE_DIR"; mkdir -p "$FX"
  put GET "repos/$R/contents/.claude/merge-ahead.json" "$SWITCH"
  put GET "repos/$R" '{"default_branch":"main","private":true,"owner":{"type":"Organization","login":"acme"}}'
  main_at "$T"
  put GET "repos/$R/pulls/1" "$(pull 1 "$H1")"
  put GET "repos/$R/pulls/2" "$(pull 2 "$H2")"
  put GET "repos/$R/compare/$T...$H1" '{"behind_by":0}'
  put GET "repos/$R/pulls/1/files?per_page=100&page=1" '[{"filename":"a.sh"}]'
  put GET "repos/$R/pulls/2/files?per_page=100&page=1" '[{"filename":"b.sh"}]'
  put GET "repos/$R/rules/branches/main" '[]'
  put POST graphql_1 '{"data":{"repository":{"pullRequest":{"closingIssuesReferences":{"totalCount":0,"nodes":[]}}}}}'
  put POST graphql_2 '{"data":{"repository":{"pullRequest":{"closingIssuesReferences":{"totalCount":0,"nodes":[]}}}}}'
  put GET "orgs/acme/repos?sort=pushed&per_page=5" '[{"full_name":"acme/widget"},{"full_name":"acme/other"}]'
  put GET "$(recentq acme/widget)" '{"total_count":0}'
  put GET "$(recentq acme/widget "$H1")" '{"total_count":0}'
  put GET "$(recentq acme/other)" '{"total_count":0}'
  put GET "$(oldq acme/widget)" '{"total_count":0}'
  put GET "$(oldq acme/other)" '{"total_count":0}'
  workflows_at "$T"
  built "$T" "$H1" "$H2" "$M"
}
main_at(){ put GET "repos/$R/git/ref/heads/main" "{\"object\":{\"sha\":\"$1\"}}"; }
workflows_at(){
  put GET "repos/$R/contents/.github?ref=$1" "[{\"name\":\"workflows\",\"type\":\"dir\",\"sha\":\"$W\"}]"
  put GET "repos/$R/contents/.github/workflows/tests.yml?ref=$1" "$WF_YAML"
}
# built <base> <head 1> <head 2> <merge commit>: GitHub's answers for building that tree, its run 501
# shown at the second look for it, after the dispatch.
built(){
  local h b
  h="$(tree_h "$1" "$2" "$3")"; b="merge-line/${h:0:16}"
  put POST "repos/$R/git/refs" '{}'
  put POST "repos/$R/merges" "{\"sha\":\"$4\",\"parents\":[{\"sha\":\"$2\"},{\"sha\":\"$3\"}]}"
  putn GET "repos/$R/actions/workflows/tests.yml/runs?branch=$b&event=workflow_dispatch&head_sha=$4&per_page=5" 1 '{"workflow_runs":[]}'
  put GET "repos/$R/actions/workflows/tests.yml/runs?branch=$b&event=workflow_dispatch&head_sha=$4&per_page=5" "{\"workflow_runs\":[{\"id\":${5:-501},\"head_sha\":\"$4\"}]}"
  put POST "repos/$R/actions/workflows/tests.yml/dispatches" ''
  run_is "${5:-501}" in_progress null "$4"; put POST "repos/$R/actions/runs/${5:-501}/cancel" ''
  put DELETE "repos/$R/git/refs/heads/$b" ''
}
run_is(){ # run_is <id> <status> <conclusion> <head>
  put GET "repos/$R/actions/runs/$1" "{\"id\":$1,\"status\":\"$2\",\"conclusion\":$( [ "$3" = null ] && echo null || echo "\"$3\""),\"html_url\":\"https://github.com/$R/actions/runs/$1\",\"created_at\":\"2033-05-18T03:30:00Z\",\"head_sha\":\"$4\"}"
}
H="$(tree_h "$T" "$H1" "$H2")"; B="merge-line/${H:0:16}"
tick(){ bash "$MA" tick --repo "$R" --pr 2 --holder-pr 1 --ticket 5 --pid "${TICK_PID:-$$}" --account helper --now "${TICK_NOW:-$NOW}" 2>"$WORKDIR/stderr"; }
entry(){ cat "$LD/ahead/$1.json" 2>/dev/null; }

H_T2="$(tree_h "$T2" "$H1" "$H2")"
merges(){ local i; mkdir -p "$LD"; for i in $(seq 1 "$1"); do printf '{"v":1,"pr":%s,"recorded":%s}\n' "$((100 + i))" "$((NOW - 50))" >> "$LD/merged.jsonl"; done; }
# The tree's merge commit holds TREE_A, whose reuse record is stored, and one earlier ahead run passed
# in 10m 00s.
AHEAD_RUNS_EP="repos/$R/actions/workflows/tests.yml/runs?event=workflow_dispatch&status=success&per_page=30"
ART_EP="repos/$R/actions/artifacts?name=green-tree-$TREE_A&per_page=20"
ahead_runs(){ put GET "$AHEAD_RUNS_EP" "$1"; }
turn_world(){
  world; tick >/dev/null; main_at "$MSQ"; put GET "repos/$R/git/commits/$MSQ" "{\"tree\":{\"sha\":\"$TREE_A\"}}"; put GET "repos/$R/git/commits/$H1" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "repos/$R/git/commits/$M" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "$ART_EP" "{\"total_count\":1,\"artifacts\":[{\"name\":\"green-tree-$TREE_A\",\"expired\":false}]}"
  ahead_runs '{"workflow_runs":[{"head_branch":"merge-line/aaaa","run_attempt":1,"created_at":"2033-05-17T03:00:00Z","updated_at":"2033-05-17T03:10:00Z"}]}'
}
at_turn(){ bash "$MA" at-turn --repo "$R" --pr 2 --now "$NOW" 2>"$WORKDIR/stderr"; }
NH="$(sha 0 d)"
job_json(){ jq -nc --arg s "2033-05-18T03:00:00Z" --arg c "$1" '{total_count: 1, jobs: [{id: 701, status: "completed", started_at: $s, completed_at: $c, labels: ["ubuntu-latest"], runner_group_name: "GitHub Actions", runner_name: "GitHub Actions 2"}]}'; }
upd_world(){
  turn_world; run_is 501 completed success "$M"
  put GET "repos/$R/actions/runs?head_sha=$NH&event=pull_request&per_page=30" '{"workflow_runs":[{"id":601,"status":"completed","path":".github/workflows/tests.yml"}]}'
  put GET "repos/$R/git/commits/$NH" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "repos/$R/git/commits/$M" "{\"tree\":{\"sha\":\"$TREE_A\"}}"
  put GET "repos/$R/actions/runs/601/jobs?per_page=100" '{"jobs":[{"id":701}]}'
  put GET "repos/$R/actions/jobs/701/logs" "x NOT RUN AGAIN. Tree $TREE_A already passed in run https://github.com/$R/actions/runs/501 on commit $M y"
  put GET "repos/$R/actions/runs/501/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:10:00Z)"
  put GET "repos/$R/actions/runs/601/jobs?filter=all&per_page=100&page=1" "$(job_json 2033-05-18T03:02:00Z)"
}
after(){ bash "$MA" after-update --repo "$R" --pr 2 --head "$NH" --now "$NOW" 2>"$WORKDIR/stderr"; }
sweep(){ bash "$MA" sweep --repo "$R" --now "${SWEEP_NOW:-$NOW}" --turn-dir "$WORKDIR/turns" --orphan-age 30000 --retention 7200 2>"$WORKDIR/stderr"; }
refs(){ put GET "repos/$R/git/matching-refs/heads/merge-line/?per_page=100" "$1"; }
DEAD=99999999
consumed(){ upd_world; after >/dev/null; bash "$MA" record-merge --repo "$R" --pr 2 --head "$NH" --now "$NOW" --sha "$MSQ" --merged-at 2033-05-18T04:00:00Z >/dev/null
  refs "[{\"ref\":\"refs/heads/$B\",\"object\":{\"sha\":\"$M\"}}]"; entry_holder_gone; }
entry_holder_gone(){ local f="$LD/ahead/$H.json"; jq -c --argjson d "$DEAD" '.holder.pid = $d' "$f" > "$f.t" && mv "$f.t" "$f"; }

ahead_line_result(){
echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
}
# kill_each <label> <setup> <step> <state>: <state> and the answer after <setup> and one whole <step>;
# then, for each write in turn, <setup>, <step> killed just after that write, <step> again, whose
# answer must be the whole run's, and <state>, which must read as the whole run left it. The caller
# acts on the answer, so a rerun that leaves the ledger whole and answers none still loses the
# outcome. It goes on until a kill point lies past the step's last write, so every write the step
# makes is reached, and sets kills to how many it killed.
# answer_of: an answer without its calls= count, which counts this run's own GitHub requests: a run
# again reads what the killed run wrote instead of making it, so it asks GitHub less.
answer_of(){ sed -E 's/ calls=[0-9]+//'; }
# A fifth argument says how many of the step's writes come after its answer is printed (the sweep's
# clear of what its answer carried, default none). A kill after one of those drops an answer already
# whole, which the caller throws away as a killed run's; the script's comment on that order says why.
kill_each(){
  local label="$1" setup="$2" step="$3" state="$4" after="${5:-0}" want said out rc=0 n late=0
  kills=0
  "$setup"; said="$("$step" | answer_of)"; want="$("$state")"
  check_eq "#4976 $label run whole answers one line" "1" "$(printf '%s\n' "$said" | grep -c .)"
  for n in $(seq 1 40); do
    "$setup"
    # A killed run skips its exit trap, so its temp folders go under WORKDIR, which the suite removes.
    mkdir -p "$WORKDIR/killed"
    out="$(TMPDIR="$WORKDIR/killed" MERGE_AHEAD_KILL_AT="$n" "$step")"; rc=$?
    [ "$rc" -eq 137 ] || break
    kills=$((kills + 1))
    if [ -n "$out" ]; then
      late=$((late + 1))
      check_eq "#4976 $label killed after write $n, past its answer, had printed the whole answer" "$said" "$(printf '%s\n' "$out" | answer_of)"
      # Every write was made, so it already reads as one whole run; a run again would be the next
      # step, which a world moved on since (a canceled run ended) lets go further.
      check_eq "#4976 $label killed after write $n, past its answer, reads as one whole run" "$want" "$("$state")"
      continue
    fi
    check_eq "#4933 $label killed after write $n has answered nothing" "" "$out"
    check_eq "#4976 $label killed after write $n, then run again, answers as one whole run" "$said" "$("$step" | answer_of)"
    check_eq "#4933 $label killed after write $n, then run again, reads as one whole run" "$want" "$("$state")"
  done
  check_eq "#4933 $label with a kill point past its last write runs to its answer" "0" "$rc"
  check_eq "#4976 $label writes after its answer only what it is said to" "$after" "$late"
}
both_entries(){ entry "$H"; entry "${H_T2:-none}"; printf 'unsaid: %s\n' "$(cat "$LD/sweep-unsaid" 2>/dev/null)"; }
