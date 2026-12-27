#!/usr/bin/env bash
# Tests for old-pull-requests.py, which picks up the open pull requests a session left behind
# (claude-config#4691, building on #3614).
#
# A pull request of Dan's open more than 2 days has outlived the session that opened it. The helper
# lists them in the session's repository, each sorted into merge (no draft, no conflict, every check green),
# ask (anything short of that), or ask about closing (every issue it closes is closed); `check` answers
# whether one may be merged now; nothing in it closes or merges a pull request; and `count` counts
# them per repository for the scheduled count, writing the alert it raises.
#
# gh is tests/fake-gh.py, answering from files this suite writes, so nothing reaches GitHub. The
# pull requests are synthetic, each built to carry one fact the helper decides on.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$DIR/old-pull-requests.py"
SKILL="$DIR/SKILL.md"
CHECKER="$DIR/../slack-alerts/check_alert.py"
. "$DIR/../../hooks/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/../../hooks/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
same(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected [$2], got [$3]"; fi; }
has(){ case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in [$3]" ;; esac; }
lacks(){ case "$3" in *"$2"*) check "$1" "unexpected [$2] in [$3]" ;; *) check "$1" ok ;; esac; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/old-pull-requests-test.XXXXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
G="$SCRATCH/gh"
# Under GH_DEBUG=api it logs the allowance GHA_FAKE_ALLOWANCE names, as gh does (gh-allowance.sh).
printf '#!/bin/bash\n. %q && gha_fake_log\nexec python3 -I %q "$@"\n' \
  "$DIR/../../hooks/gh-allowance-fixtures/fake-log.sh" "$DIR/tests/fake-gh.py" > "$SCRATCH/gh-run"
export GH_ALLOWANCE_STATE_DIR="$SCRATCH/allowance"; mkdir -p "$GH_ALLOWANCE_STATE_DIR"
unset GHA_RUN GHA_FAKE_ALLOWANCE GH_ALLOWANCE_FLOOR 2>/dev/null || true
chmod +x "$SCRATCH/gh-run"
NOW=2026-12-08T12:00:00Z

# A fresh fake GitHub, Dan's two accounts and nothing else, and no list kept from an earlier read.
LISTS="$SCRATCH/lists"
reset(){ rm -rf "$G" "$LISTS"; mkdir -p "$G"; printf '["dan-a","dan-b"]\n' > "$G/accounts.json"; }

# prs <file> <spec>...: writes the listing. Each spec is a JSON object of the fields that differ
# from an old, mergeable pull request of Dan's that changes README.md.
prs(){
  local file="$1"; shift
  python3 -I - "$G/$file" "$@" <<'PY'
import json, sys
out, specs = sys.argv[1], sys.argv[2:]
rows = []
for s in specs:
    o = json.loads(s)
    n = o["number"]
    r = {"number": n, "title": f"Change {n}", "url": f"https://github.com/o/r/pull/{n}",
         "createdAt": "2026-12-01T12:00:00Z", "isDraft": False, "mergeable": "MERGEABLE",
         "reviewDecision": "", "statusCheckRollup": [{"__typename": "CheckRun", "name": "tests", "status": "COMPLETED", "conclusion": "SUCCESS"}], "author": {"login": "dan-a"},
         "headRefName": f"fix/{n}0-change", "baseRefName": "main", "isCrossRepository": False,
         "body": "", "changedFiles": 1,
         "files": [{"path": "README.md", "additions": 1, "deletions": 0}], "closingIssuesReferences": []}
    r.update(o)
    if "files" in o and "changedFiles" not in o:
        r["changedFiles"] = len(o["files"])
    rows.append(r)
json.dump(rows, open(out, "w"))
PY
}
files(){ local out="" p; for p in "$@"; do out="$out${out:+,}{\"path\":\"$p\",\"additions\":1,\"deletions\":0}"; done; printf '[%s]' "$out"; }
issue(){ printf '{"number":%s,"state":"%s","stateReason":"%s","closedByPullRequestsReferences":%s}\n' "$1" "$2" "$3" "${4:-[]}" > "$G/issue-$1.json"; }

# No run waits on a real clock: each wait the helper would sleep is written to $G/slept instead,
# and the helper's clock moves on by it. The polling policy's state is the suite's own, cleared
# for each run so one run's looks never hold back the next, and its rate limit probe never reaches
# GitHub.
printf '#!/bin/bash\nprintf "%%s\\n" "$1" >> "$FAKE_GH_DIR/slept"\n' > "$SCRATCH/sleep-rec"
printf '#!/bin/bash\nprintf "HTTP/2.0 403 Forbidden\\r\\nRetry-After: 90\\r\\n\\r\\n{}\\n"\n' > "$SCRATCH/probe"
chmod +x "$SCRATCH/sleep-rec" "$SCRATCH/probe"
export OLD_PRS_SLEEP="$SCRATCH/sleep-rec" GH_POLL_STATE_DIR="$SCRATCH/poll" GH_POLL_PROBE="$SCRATCH/probe" GH_POLL_LOCK_SLEEP=true
export CLAUDE_CODE_SESSION_ID=old-prs-suite
unset GH_POLL_PER_MINUTE OLD_PRS_POLL_LIB 2>/dev/null || true

# run [helper args...]: sets out, err, code.
run(){
  : > "$G/calls"; : > "$G/slept"; rm -rf "$GH_POLL_STATE_DIR"
  OLD_PRS_GH="$SCRATCH/gh-run" FAKE_GH_DIR="$G" OLD_PRS_LISTS="$LISTS" python3 "$HELPER" "$@" > "$SCRATCH/out" 2> "$SCRATCH/err"
  code=$?
  out="$(cat "$SCRATCH/out")"; err="$(cat "$SCRATCH/err")"
}
row(){ printf '%s\n' "$out" | grep "^OLD PR #$1 " ; }
calls(){ cat "$G/calls"; }

# ==== 1. which pull requests are old, and whose ====
reset
prs prs.json '{"number":11}' '{"number":12,"author":{"login":"dan-b"}}' '{"number":13,"author":{"login":"teammate"}}' \
  '{"number":14,"createdAt":"2026-12-07T12:00:00Z"}' '{"number":15,"createdAt":"2026-12-06T12:00:00Z"}' \
  '{"number":16,"createdAt":"2026-12-06T11:59:00Z"}'
run list --now "$NOW"
same "list: exits 0" 0 "$code"
has "list: a pull request of Dan's older than 2 days is listed" "OLD PR #11 [7 days, " "$out"
has "list: one opened under his other account is listed too" "OLD PR #12 " "$out"
lacks "list: a teammate's pull request is not Dan's to settle" "OLD PR #13 " "$out"
lacks "list: one a day old still has its session" "OLD PR #14 " "$out"
lacks "list: exactly 2 days is not older than 2 days" "OLD PR #15 " "$out"
has "list: a minute past 2 days is" "OLD PR #16 [2 days, " "$out"
same "list: oldest first" "11 12 16" "$(printf '%s\n' "$out" | grep '^OLD PR #' | awk '{print substr($3,2)}' | tr '\n' ' ' | sed 's/ $//')"
has "list: the count line says how many of each" "OLD PRS 3 of 6 open pull requests here are Dan's and older than 2 days: 3 to merge, 0 to ask Dan about, 0 to ask him about closing" "$out"
lst="$(grep '^pr list' "$G/calls")"
lacks "list: reads only the repository it runs in" "--repo" "$lst"
lacks "list: filters authors itself, since @me is one account of several" "--author" "$lst"
has "list: reads Dan's accounts from gh" "auth status" "$(calls)"

reset
prs prs.json '{"number":14,"createdAt":"2026-12-07T12:00:00Z"}'
run list --now "$NOW"
same "list: none old exits 0" 0 "$code"
same "list: none old prints nothing, so the picker holds only issues" "" "$out"

# ==== 2. the three buckets ====
# What a pull request changes is not judged. One that is no draft, has no conflict and has every
# check green merges; anything short of that is a question to Dan, and so is any he may want closed.
reset
green='{"__typename":"CheckRun","name":"tests","status":"COMPLETED","conclusion":"SUCCESS"}'
prs prs.json \
  '{"number":21}' \
  "{\"number\":22,\"files\":$(files payload/hooks/test-thing.sh tests/test-other.sh payload/hooks/thing.sh .secret-allowlist CLAUDE.md)}" \
  "{\"number\":23,\"statusCheckRollup\":[$green,{\"__typename\":\"CheckRun\",\"name\":\"lint\",\"status\":\"IN_PROGRESS\",\"conclusion\":\"\"}]}" \
  '{"number":24,"mergeable":"CONFLICTING"}' \
  "{\"number\":25,\"statusCheckRollup\":[$green,{\"__typename\":\"CheckRun\",\"name\":\"build\",\"status\":\"COMPLETED\",\"conclusion\":\"FAILURE\"}]}" \
  '{"number":26,"statusCheckRollup":[{"__typename":"StatusContext","context":"ci/deploy","state":"PENDING"}]}' \
  '{"number":27,"isDraft":true}' \
  '{"number":28,"body":"Held for Dan'"'"'s sign off: it changes what the push gate refuses."}' \
  '{"number":29,"headRefName":"fix/2901-thing"}' \
  '{"number":30,"headRefName":"sleep/3001"}' \
  '{"number":31,"statusCheckRollup":[]}' \
  '{"number":32,"mergeable":"UNKNOWN"}' \
  '{"number":33,"reviewDecision":"CHANGES_REQUESTED"}' \
  '{"number":34,"reviewDecision":"REVIEW_REQUIRED"}' \
  "{\"number\":35,\"statusCheckRollup\":[$green,{\"__typename\":\"CheckRun\",\"name\":\"docs\",\"status\":\"COMPLETED\",\"conclusion\":\"SKIPPED\"},{\"__typename\":\"StatusContext\",\"context\":\"ci/deploy\",\"state\":\"SUCCESS\"}]}" \
  '{"number":36,"headRefName":"fix/3601-thing"}' \
  '{"number":37,"headRefName":"fix/3701-thing","closingIssuesReferences":[{"number":3702}]}' \
  '{"number":38,"statusCheckRollup":[{"__typename":"StatusContext","context":"ci/deploy","state":"ERROR"}]}' \
  '{"number":39,"isDraft":true,"mergeable":"CONFLICTING","headRefName":"fix/3001-again"}' \
  '{"number":40,"statusCheckRollup":[{"__typename":"CheckRun","name":"build","status":"COMPLETED","conclusion":"STALE"},{"__typename":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"CANCELLED"}]}'
issue 2901 CLOSED COMPLETED '[{"number":29},{"number":44}]'
printf '{"44":{"number":44,"state":"MERGED","mergedAt":"2026-12-04T10:00:00Z"}}\n' > "$G/others.json"
issue 3001 CLOSED NOT_PLANNED
touch "$G/issue-3601.fail"
issue 3701 OPEN ""
issue 3702 OPEN ""
run list --now "$NOW"
same "buckets: exits 0" 0 "$code"
has "merge: no draft, no conflict and every check green" "OLD PR #21 [7 days, waiting] merge: it has no conflict and every check on it is green" "$(row 21)"
has "merge: what it changes is not judged, a test, a hook, an allowlist and the rules included" "] merge: " "$(row 22)"
has "ask: a check still running" "OLD PR #23 [7 days, checks running] ask: 1 check has not finished (lint)" "$(row 23)"
has "ask: a conflict with its base" "OLD PR #24 [7 days, conflicting] ask: it conflicts with its base" "$(row 24)"
has "ask: a failed check, named" "OLD PR #25 [7 days, checks red] ask: 1 check did not pass (build)" "$(row 25)"
has "ask: a status still pending" "] ask: 1 check has not finished (ci/deploy)" "$(row 26)"
has "ask: a draft is put to Dan" "] ask: it is a draft" "$(row 27)"
has "ask: a description holding it for sign off" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 28)"
has "closing: its issue closed and another pull request merged for it" "] ask about closing: issue #2901 is closed and another pull request merged for it" "$(row 29)"
lacks "closing: the other pull request goes unnumbered, so a question quoting the row names one pull request" "#44" "$(row 29)"
has "closing: its issue closed as not planned, named by a branch that is its number alone" "] ask about closing: issue #3001 was closed as not planned" "$(row 30)"
has "ask: no check reported is not every check green" "] ask: no check has reported on it, so none is known to be green" "$(row 31)"
has "ask: a conflict GitHub has not worked out is not read as none" "] ask: GitHub has not said whether it conflicts with its base" "$(row 32)"
has "ask: a reviewer asked for changes" "] ask: a reviewer asked for changes" "$(row 33)"
has "ask: a review it needs and does not have" "] ask: it waits on a required review" "$(row 34)"
has "merge: a skipped check and a green status are green" "] merge: " "$(row 35)"
has "ask: an issue that could not be read is never read as open" "] ask: issue #3601 could not be read" "$(row 36)"
has "merge: open issues by branch and by closing keyword leave it as it was" "] merge: " "$(row 37)"
has "ask: a status in error" "] ask: 1 check did not pass (ci/deploy)" "$(row 38)"
has "closing: one Dan may want closed is asked about closing, a draft with a conflict or not" "] ask about closing: issue #3001 was closed as not planned" "$(row 39)"
has "ask: checks that ended neither green nor red are not green" "] ask: 2 checks did not pass (build, lint)" "$(row 40)"
has "buckets: the count line" "4 to merge, 13 to ask Dan about, 3 to ask him about closing" "$out"
lacks "buckets: what a pull request changes is never read" "pr diff" "$(calls)"
lacks "buckets: no row is a bare close, which reads as an instruction" "] close: " "$out"

# ==== 2b. which pull requests Dan is asked about closing ====
# Only a number named by a closing keyword, or one the shared reader finds in its branch, is read; each is
# confirmed an issue, since GitHub answers a pull request's number with the pull request; and every
# issue named has to be closed.
reset
prs prs.json \
  '{"number":61,"body":"Fixes #4363 review points."}' \
  '{"number":62,"body":"Fixes #4100 and fixes #4101."}' \
  '{"number":63,"headRefName":"sleep/2026-12-05"}' \
  '{"number":64,"body":"Closes #4100. Resolves: #4102."}' \
  '{"number":65,"title":"Follow up (#4100)"}' \
  '{"number":66,"headRefName":"4100-thing"}' \
  '{"number":67,"body":"Fixes #4999."}' \
  '{"number":68,"body":"Fixes #4100.","closingIssuesReferences":[{"number":4101}]}' \
  '{"number":69,"body":"Fixes #4100, after #4101 and #4363."}' \
  '{"number":70,"headRefName":"redo-4100"}'
printf '{"4363":{"number":4363,"state":"CLOSED"}}\n' > "$G/others.json"
issue 4100 CLOSED NOT_PLANNED
issue 4101 OPEN ""
issue 4102 CLOSED COMPLETED
issue 2026 CLOSED COMPLETED
run list --now "$NOW"
same "closing: exits 0" 0 "$code"
has "closing: a closing keyword naming a closed pull request is no closed issue" "] merge: " "$(row 61)"
has "closing: one issue closed and one open is not asked about closing" "] merge: " "$(row 62)"
has "closing: a date in a branch name is no issue number" "] merge: " "$(row 63)"
lacks "closing: and the year is never read from GitHub" "2026" "$(calls)"
has "closing: every issue it closes closed is asked about, each named" "] ask about closing: issue #4100 was closed as not planned; issue #4102 was closed as completed without this pull request" "$(row 64)"
has "closing: a number in the title alone is no closing reference" "] merge: " "$(row 65)"
has "closing: the number a branch starts with is read" "] ask about closing: issue #4100 was closed as not planned" "$(row 66)"
has "closing: a number that is nothing on GitHub is no closed issue" "] merge: " "$(row 67)"
has "closing: an open issue GitHub itself links keeps it out" "] merge: " "$(row 68)"
has "closing: numbers named without a closing keyword are not read" "] ask about closing: issue #4100 was closed as not planned" "$(row 69)"
has "closing: an issue named later in the branch is read, as the one shared reader of a branch reads it" "] ask about closing: issue #4100 was closed as not planned" "$(row 70)"
has "closing: the count line counts them apart" "6 to merge, 0 to ask Dan about, 4 to ask him about closing" "$out"
has "closing: each number is confirmed an issue at the issues endpoint" "api repos/{owner}/{repo}/issues/4363" "$(calls)"

reset
prs prs.json '{"number":71}'
OLD_PRS_NODE="$SCRATCH/no-node" run list --now "$NOW"
has "closing: a branch whose issues could not be read is said and waits on Dan, never read as naming none" "] ask: which issues its branch names could not be read" "$(row 71)"

# ==== 2c. which descriptions hold it for Dan's sign off ====
# Every mention of a sign off, signed off included, holds it, however the sentence around it reads.
# The one mention that does not is on a record line, a line that is exactly "Dan's sign off: given
# on <date>", and that line clears only its own mention. One that mentions no sign off is not held
# (#4718). Each body is worded as descriptions in this repository word it.
reset
prs prs.json \
  $'{"number":52,"body":"Reversing this is a one line change if you prefer the old behavior."}' \
  $'{"number":53,"body":"Dan signed off this merge on 2026-12-07, after both MacBooks\' counts: it reverses the #3772 scope decision."}' \
  $'{"number":54,"body":"## Dan\'s sign-off\\n\\nThis reverses two decisions recorded in DESIGN.md. Dan approved both on 2026-12-09."}' \
  $'{"number":50,"body":"The merge waits for CI. Dan\'s sign off was given in the picker."}' \
  $'{"number":55,"body":"This changes what a safety control decides, so it waits for Dan\'s sign off before merging."}' \
  $'{"number":56,"body":"It changes what guards decide, so it waits for the count on both Macs and for Dan\'s sign off."}' \
  $'{"number":57,"body":"## For Dan to sign off\\n\\nThese change what a safety control decides."}' \
  $'{"number":58,"body":"**Waiting for Dan\\u2019s sign-off before merge:** this changes what two guards decide."}' \
  $'{"number":59,"body":"That is outside what he approved, so it needs his sign off before it merges."}' \
  $'{"number":60,"body":"Awaiting Dan\'s sign off before merge."}' \
  $'{"number":61,"body":"This awaits Dan\'s sign off."}' \
  $'{"number":62,"body":"Do not merge without Dan\'s sign off."}' \
  $'{"number":63,"body":"Do not merge until Dan signs off."}' \
  $'{"number":64,"body":"Requires Dan\'s sign off."}' \
  $'{"number":65,"body":"Pending Dan\'s sign off."}' \
  $'{"number":66,"body":"Merge is blocked on Dan\'s sign off."}' \
  $'{"number":67,"body":"Dan\'s sign off is needed before merge."}' \
  $'{"number":68,"body":"Dan\'s sign off is required."}' \
  $'{"number":69,"body":"Needs sign off from Dan."}' \
  $'{"number":70,"body":"It waits for the count. See README.md. Then Dan\'s sign off."}' \
  $'{"number":71,"body":"Dan approved the plan on 2026-12-03. This changes a safety control, so it waits for Dan\'s sign off before merging."}' \
  $'{"number":72,"body":"## Sign off\\n\\nDan chose Redraw it in a picker."}' \
  $'{"number":73,"body":"## The sign off\\n\\nNothing joins the list without Dan\'s sign off. He signed off this one name on 2026-12-06 in a picker."}' \
  $'{"number":82,"body":"He signed off this one name on 2026-12-06 in a picker. Nothing joins the list without Dan\'s sign off."}' \
  $'{"number":74,"body":"Dan\'s request and his approval of the plan on 2026-12-03 are the sign off."}' \
  $'{"number":75,"body":"## The sign off\\n\\nHe approved it on 2026-12-06."}' \
  $'{"number":76,"body":"Dan chose option A. This still needs sign off before merge."}' \
  $'{"number":77,"body":"Dan chose option A. Awaiting sign-off on the gate change."}' \
  $'{"number":78,"body":"Dan chose option A. Pending sign off."}' \
  $'{"number":79,"body":"Dan approved the design in #12. This changes a gate, so sign off is needed before merge."}' \
  $'{"number":80,"body":"Dan chose option A. Dan approved the design in #12. This changes a gate, so sign off is needed before merge."}' \
  $'{"number":81,"body":"Dan approved the design in #12. The gate change goes to Dan for sign off."}' \
  $'{"number":83,"body":"Dan approved the plan, and Dan\'s sign off is still to come."}' \
  $'{"number":84,"body":"Dan has not signed off yet."}' \
  $'{"number":85,"body":"Dan hasn\'t signed off."}' \
  $'{"number":86,"body":"Dan signed off on 2026-12-01."}' \
  $'{"number":87,"body":"## Sign off\\n\\nDan\'s sign off: approved."}' \
  $'{"number":88,"body":"## Dan\'s sign-off\\n\\nDan signed off on 2026-12-09 in a picker."}' \
  $'{"number":89,"body":"Dan signed off on the plan but not on this merge."}' \
  $'{"number":90,"body":"Dan signed off on the plan, and a second sign off on the code is outstanding."}' \
  $'{"number":91,"body":"Here is the sign off request for Dan."}' \
  $'{"number":92,"body":"This changes a guard.\\n\\nDan\'s sign off: given on 2026-12-09"}' \
  $'{"number":93,"body":"Dan\'s sign off: given on 2026-12-09\\n\\nA second sign off on the code is outstanding."}' \
  $'{"number":94,"body":"Dan\'s sign off: given on 2026-12-09 for the plan only"}' \
  $'{"number":95,"body":"Dan\'s sign off: not given"}' \
  $'{"number":96,"body":"- **Dan\\u2019s sign-off:** given 2026-12-09.\\r\\n* Dan\'s signoff: given on 2026-12-09\\r\\n**Dan\'s sign off**: given on 2026-12-09"}' \
  $'{"number":97,"body":"It changes a guard. Dan\'s sign off: given on 2026-12-09"}' \
  $'{"number":98,"body":"Dan\'s sign off: given on 2026-13-40"}' \
  $'{"number":99,"body":"## Dan\'s sign off\\n\\nDan\'s sign off: given on 2026-12-09"}' \
  $'{"number":100,"body":"Dan\'s sign off: given on 2026-12-09\\nIt waits for Dan\'s sign\\noff on the code."}'
run list --now "$NOW"
same "sign off: exits 0" 0 "$code"
has "sign off: a description that only mentions a reversal is not held" "OLD PR #52 [7 days, waiting] merge: " "$(row 52)"
has "sign off: a sentence saying Dan signed off this merge is no record line, so it is asked" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 53)"
has "sign off: a heading over an approval alone is asked, since approved clears nothing" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 54)"
has "sign off: a sentence saying the sign off was given is no record line, so it is asked" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 50)"
has "sign off: waits for Dan's sign off holds it" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 55)"
has "sign off: waits for a count and for Dan's sign off holds it" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 56)"
has "sign off: a For Dan to sign off heading holds it" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 57)"
has "sign off: a curly apostrophe holds it as a straight one does" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 58)"
has "sign off: needs his sign off holds it" "] ask: its description mentions Dan's sign off and has no line recording it as given" "$(row 59)"
held="] ask: its description mentions Dan's sign off and has no line recording it as given"
has "sign off: awaiting Dan's sign off holds it" "$held" "$(row 60)"
has "sign off: awaits Dan's sign off holds it" "$held" "$(row 61)"
has "sign off: do not merge without Dan's sign off holds it" "$held" "$(row 62)"
has "sign off: until Dan signs off holds it" "$held" "$(row 63)"
has "sign off: requires Dan's sign off holds it" "$held" "$(row 64)"
has "sign off: pending Dan's sign off holds it" "$held" "$(row 65)"
has "sign off: blocked on Dan's sign off holds it" "$held" "$(row 66)"
has "sign off: Dan's sign off is needed holds it" "$held" "$(row 67)"
has "sign off: Dan's sign off is required holds it" "$held" "$(row 68)"
has "sign off: needs sign off from Dan holds it" "$held" "$(row 69)"
has "sign off: a wait in one sentence and the sign off in a later one holds it" "$held" "$(row 70)"
has "sign off: a wait for it holds it though an earlier approval is named" "$held" "$(row 71)"
has "sign off: a heading over Dan chose is asked, since a choice clears nothing" "$held" "$(row 72)"
has "sign off: a sign off named in a sentence that says none was given is asked, heading or not" "$held" "$(row 73)"
has "sign off: a sign off he gave in another sentence clears no mention, so it is asked" "$held" "$(row 82)"
has "sign off: are the sign off is asked, since it does not say the sign off happened" "$held" "$(row 74)"
has "sign off: a heading over he approved is asked" "$held" "$(row 75)"
has "sign off: an approval and a sign off still to come holds it" "$held" "$(row 83)"
has "sign off: has not signed off yet holds it" "$held" "$(row 84)"
has "sign off: hasn't signed off holds it" "$held" "$(row 85)"
has "sign off: Dan signed off with a date, in prose, is asked" "$held" "$(row 86)"
has "sign off: a sign off heading over sign off: approved is asked, since approved is no record" "$held" "$(row 87)"
has "sign off: a sign off heading over Dan signed off is asked" "$held" "$(row 88)"
has "sign off: signed off on something else but not this merge holds it" "$held" "$(row 89)"
has "sign off: still needs sign off, beside an earlier choice, holds it" "$held" "$(row 76)"
has "sign off: awaiting sign-off, beside an earlier choice, holds it" "$held" "$(row 77)"
has "sign off: pending sign off, beside an earlier choice, holds it" "$held" "$(row 78)"
has "sign off: sign off is needed, after an approval of something else, holds it" "$held" "$(row 79)"
has "sign off: and the same after a choice and an approval" "$held" "$(row 80)"
has "sign off: an approval in another sentence does not clear a sign off mention" "$held" "$(row 81)"
has "sign off: signed off on the plan with a second sign off outstanding holds it" "$held" "$(row 90)"
has "sign off: a sign off request for Dan holds it" "$held" "$(row 91)"
has "sign off: a record line is not held" "OLD PR #92 [7 days, waiting] merge: " "$(row 92)"
# The orchestrate skill tells a session the record line to write once Dan signs off: its example
# must be one this check clears, or every pull request it was written on is still asked about.
example="$(grep -o -m1 "\`Dan's sign off: given on [0-9-]*\`" "$DIR/../orchestrate/SKILL.md" | tr -d '\`')"
cleared="$(python3 -I -B - "$HELPER" "$example" <<'PYCHECK' 2>&1
import importlib.util, sys
spec = importlib.util.spec_from_file_location("opr", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
print("cleared" if sys.argv[2] and not mod.waits_on_sign_off(sys.argv[2]) else "held")
PYCHECK
)"
same "sign off: the record line the orchestrate skill tells sessions to write is one this check clears [$example]" "cleared" "$cleared"
has "sign off: a record line clears only itself, so a second sign off outstanding holds it" "$held" "$(row 93)"
has "sign off: a record line with words after the date holds it" "$held" "$(row 94)"
has "sign off: sign off not given holds it" "$held" "$(row 95)"
has "sign off: record lines with a list marker, bold, a curly apostrophe, no on and a period are not held" "OLD PR #96 [7 days, waiting] merge: " "$(row 96)"
has "sign off: a record that is not a line of its own holds it" "$held" "$(row 97)"
has "sign off: a record whose date is no date holds it" "$held" "$(row 98)"
has "sign off: a sign off heading over a record line holds it, since the heading is a mention" "$held" "$(row 99)"
has "sign off: a sign off broken across two lines holds it" "$held" "$(row 100)"
has "sign off: the count line" "3 to merge, 47 to ask Dan about, 0 to ask him about closing" "$out"

# ==== 3. the state words ====
reset
prs prs.json '{"number":41,"mergeable":"CONFLICTING"}' '{"number":42,"mergeable":"UNKNOWN"}' \
  '{"number":43,"statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"}]}'
run list --now "$NOW"
has "state: conflicting" "OLD PR #41 [7 days, conflicting]" "$out"
has "state: unknown mergeability is said, never read as none" "OLD PR #42 [7 days, not yet checked for conflicts]" "$out"
has "state: checks red" "OLD PR #43 [7 days, checks red]" "$out"

# GitHub works out whether a pull request conflicts only after it is first asked, so a listing
# answers UNKNOWN for many and a second reading has the answer.
reset
prs prs.json '{"number":44,"mergeable":"UNKNOWN"}' '{"number":45,"mergeable":"UNKNOWN"}' '{"number":46,"mergeable":"UNKNOWN"}' '{"number":47}'
printf '{"mergeable":"MERGEABLE"}\n' > "$G/seen-44.json"
printf '{"mergeable":"CONFLICTING"}\n' > "$G/seen-45.json"
run list --now "$NOW"
has "unknown: one GitHub had no answer for is read once more, and merges when the answer is no conflict" "OLD PR #44 [7 days, waiting] merge: " "$(row 44)"
has "unknown: a conflict found on the second reading is said" "OLD PR #45 [7 days, conflicting] ask: it conflicts with its base" "$(row 45)"
has "unknown: one still unanswered waits on Dan, never read as no conflict" "] ask: GitHub has not said whether it conflicts with its base" "$(row 46)"
same "unknown: each is read once more, not again and again" 1 "$(grep -c '^pr view 46 ' "$G/calls")"
lacks "unknown: one GitHub answered for in the listing is not read again" "pr view 47" "$(calls)"
same "unknown: and the listing waits for none of them" "" "$(cat "$G/slept")"

# ==== 3b. settle: one reader of whether a pull request conflicts (#5098) ====
# GitHub works out mergeable only after it is asked, so check and offer ask again over a bounded
# wait, timed by the shared polling policy (hooks/lib/gh-poll.sh, through gh_poll.py), before an
# unsaid answer makes a pull request a question for Dan. Never a merge on an answer not given.
views(){ grep -c "^pr view $1 " "$G/calls"; }
slept(){ tr '\n' ' ' < "$G/slept" | sed 's/ $//'; }
reset
prs prs.json '{"number":61}' '{"number":63}' '{"number":64}' '{"number":65}' '{"number":66}' '{"number":67}'
printf '[{"mergeable":"UNKNOWN"},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-61.json"
wall_begin old-prs-settle
run check 61 --now "$NOW"
same "settle: UNKNOWN then MERGEABLE merges" 0 "$code"
has "settle: saying so" "MERGE #61 it has no conflict and every check on it is green" "$out"
same "settle: asked once more" 2 "$(views 61)"
same "settle: after the policy's first wait" "2" "$(slept)"

printf '[{"mergeable":"UNKNOWN"}]\n' > "$G/replies-63.json"
run check 63 --now "$NOW"
same "settle: UNKNOWN every time is a question for Dan" 4 "$code"
has "settle: saying GitHub has not said" "NOT MERGED #63 is in the ask bucket: GitHub has not said whether it conflicts with its base" "$out"
has "settle: and how hard it was asked" "though it was asked again 4 times over 22 seconds" "$out"
same "settle: asked at most 4 more times" 5 "$(views 63)"
same "settle: each wait twice the last, up to the ceiling, inside the budget" "2 4 8 8" "$(slept)"
if wall_within 5 22; then check "settle: no test waits on a real clock ($WALL_SAID)" ok; else check "settle: no test waits on a real clock" "$WALL_SAID"; fi

printf '[{"mergeable":"UNKNOWN"},{"mergeable":"UNKNOWN"},{"mergeable":"CONFLICTING"}]\n' > "$G/replies-64.json"
run check 64 --now "$NOW"
same "settle: UNKNOWN then CONFLICTING is refused" 4 "$code"
has "settle: as a conflict" "it conflicts with its base" "$out"
same "settle: stopping once GitHub has said" 3 "$(views 64)"

# One look a minute: the first look is taken, and the next would be a minute away.
printf '[{"mergeable":"UNKNOWN"},{"mergeable":"UNKNOWN"},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-65.json"
GH_POLL_PER_MINUTE=1 run check 65 --now "$NOW"
same "settle: a policy wait longer than the budget stops asking, and asks Dan" 4 "$code"
has "settle: saying the polling policy held it" "the shared polling policy held the next look for" "$out"
same "settle: never waits out the policy past the budget" "2 4" "$(slept)"
same "settle: and never asks GitHub past it" 2 "$(views 65)"

printf '[{"mergeable":"UNKNOWN"},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-66.json"
OLD_PRS_POLL_LIB="$SCRATCH/no-such-gh-poll.sh" run check 66 --now "$NOW"
same "settle: a polling policy that cannot be run fails toward asking, never merging" 4 "$code"
has "settle: saying why" "the shared polling policy could not be read" "$out"
same "settle: and GitHub is not asked again without it" 1 "$(views 66)"

# A wait that cannot be made is an error, never a wait made: the asking stops toward Dan.
printf '[{"mergeable":"UNKNOWN"},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-69.json"
prs prs.json '{"number":61}' '{"number":63}' '{"number":64}' '{"number":65}' '{"number":66}' '{"number":67}' '{"number":69}'
OLD_PRS_SLEEP=false run check 69 --now "$NOW"
same "settle: a sleep stand in that fails asks Dan, never merges" 4 "$code"
has "settle: saying the wait could not be made" "the wait of 2 seconds could not be made" "$out"
same "settle: and GitHub is not asked again" 1 "$(views 69)"

printf '[{"mergeable":"UNKNOWN"},{"__fail":"GraphQL: API rate limit exceeded for user ID 1."},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-67.json"
run check 67 --now "$NOW"
same "settle: a rate limit answer stops asking, and asks Dan" 4 "$code"
has "settle: saying GitHub paused it" "GitHub's rate limit paused" "$out"
same "settle: never asks through the pause" 2 "$(views 67)"

# offer: an unsaid row is asked about only once GitHub still has not said after the wait.
reset
prs prs.json '{"number":62,"mergeable":"UNKNOWN"}'
printf '[{"mergeable":"UNKNOWN"},{"mergeable":"UNKNOWN"},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-62.json"
run list --now "$NOW"
has "settle: the listing reads it once more without waiting" "OLD PR #62 [7 days, not yet checked for conflicts] ask: GitHub has not said" "$(row 62)"
run offer --now "$NOW"
same "settle: offer exits 0" 0 "$code"
same "settle: offer never asks Dan about one GitHub then says merges" "" "$out"
has "settle: offer asked GitHub again over the wait" "2" "$(slept)"
reset
prs prs.json '{"number":62,"mergeable":"UNKNOWN"}'
printf '[{"mergeable":"UNKNOWN"},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-62.json"
run offer --now "$NOW"
same "settle: an offer that reads the list itself reads an unsaid row again too" "" "$out"
reset
prs prs.json '{"number":62,"mergeable":"UNKNOWN"}'
printf '[{"mergeable":"UNKNOWN"}]\n' > "$G/replies-62.json"
run offer --now "$NOW"
has "settle: one GitHub never says is still offered to Dan" "ASK PR #62 " "$out"
has "settle: saying it was asked again" "though it was asked again 4 times" "$out"

# mine, the end of turn check: one more read without waiting, and the words never claim no conflict.
reset
prs prs-o_r.json '{"number":68,"mergeable":"UNKNOWN"}'
run mine --pr o/r#68
has "settle: mine keeps its own pull request mergeable by the watcher" "OPEN	o/r#68	merge	GitHub has not said whether it conflicts with its base" "$out"
lacks "settle: mine never says no conflict when GitHub has not said" "has no conflict" "$out"
same "settle: mine reads it once more" 2 "$(views 68)"
same "settle: mine waits for nothing at the end of a turn" "" "$(slept)"

# Every reading of mergeable is settle's: no other function reads the field. Read from the code
# itself, with a control that a second reader is found.
mergeable_readers(){
  python3 -I - "$1" <<'PY'
import ast, sys
tree = ast.parse(open(sys.argv[1]).read())
out = []
def walk(node, fn):
    for child in ast.iter_child_nodes(node):
        name = child.name if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)) else fn
        if isinstance(child, ast.Constant) and child.value == "mergeable" and name != "settle":
            out.append(f"{name or 'module'}:{child.lineno}")
        walk(child, name)
walk(tree, None)
print(" ".join(out))
PY
}
same "settle: every read of mergeable in the helper goes through settle()" "" "$(mergeable_readers "$HELPER")"
python3 -I -c 'import sys; s = open(sys.argv[1]).read(); d = "def bucket(pr, where=HERE, own=False, under=(), patience=NOW):\n"; assert d in s; open(sys.argv[2], "w").write(s.replace(d, d + "    pr.get(\"mergeable\")\n"))' "$HELPER" "$SCRATCH/helper-copy.py"
has "settle: control, a second reader of mergeable is found" "bucket:" "$(mergeable_readers "$SCRATCH/helper-copy.py")"
# And a pull request settle() never read is refused by the sorter, not sorted.
unsettled="$(python3 -I -B - "$HELPER" <<'PY' 2>&1
import importlib.util, sys
spec = importlib.util.spec_from_file_location("opr", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
try:
    m.bucket({"number": 1, "mergeable": "MERGEABLE", "statusCheckRollup": [], "body": ""}, own=True)
    print("SORTED")
except m.Unsettled as e:
    print("REFUSED", e)
PY
)"
has "settle: the sorter refuses a pull request settle() never read" "REFUSED" "$unsettled"

# ==== 4. a read that fails is never read as none ====
reset; touch "$G/prs.json.fail"
run list --now "$NOW"
same "fail: a listing that fails exits 2" 2 "$code"
same "fail: and prints nothing on stdout" "" "$out"
has "fail: naming why" "HTTP 502" "$err"
reset; touch "$G/accounts.fail"; prs prs.json '{"number":11}'
run list --now "$NOW"
same "fail: accounts that cannot be read exit 2" 2 "$code"
has "fail: saying whose pull requests could not be told" "which accounts are Dan's" "$err"
reset; prs prs.json '{"number":11}' '{"number":12}'
run list --now "$NOW" --limit 2
same "fail: a listing as long as its limit exits 3" 3 "$code"

# ==== 5. check: may this one be merged now ====
reset
prs prs.json '{"number":21}' "{\"number\":23,\"mergeable\":\"CONFLICTING\"}" '{"number":14,"createdAt":"2026-12-07T12:00:00Z"}' \
  '{"number":13,"author":{"login":"teammate"}}' '{"number":51,"state":"MERGED"}'
run check 21 --now "$NOW"
same "check: a merge bucket pull request exits 0" 0 "$code"
has "check: and says so" "MERGE #21" "$out"
run check 23 --now "$NOW"
same "check: an ask bucket pull request exits 4" 4 "$code"
has "check: naming why" "it conflicts with its base" "$out"
run check 14 --now "$NOW"
same "check: one whose session may still be working on it exits 4" 4 "$code"
run check 13 --now "$NOW"
same "check: a teammate's exits 4" 4 "$code"
run check 51 --now "$NOW"
same "check: one no longer open exits 4" 4 "$code"
run check
same "check: needs a number" 2 "$code"
# The single pull request check reads without the allowance floor (Dan, 2026-12-10, #4841): a merge
# offered in /next-issue is what the floor keeps room for.
GHA_FAKE_ALLOWANCE="graphql 100" run check 21 --now "$NOW"
same "check: under the allowance floor still answers" 0 "$code"
has "check: with its own answer" "MERGE #21" "$out"
lacks "check: and never says it stopped for the allowance" "STOPPED FOR THE GITHUB ALLOWANCE" "$out$err"

# ==== 6. nothing here closes or merges a pull request ====
# A pull request is closed only on Dan's own pick in a picker that names it, so the helper holds no
# command that closes one, whatever the row says.
reset
prs prs.json '{"number":29,"headRefName":"fix/2901-thing"}' '{"number":21}'
issue 2901 CLOSED COMPLETED '[{"number":29},{"number":44}]'
printf '{"44":{"number":44,"state":"MERGED","mergedAt":"2026-12-04T10:00:00Z"}}\n' > "$G/others.json"
run close 29 --now "$NOW"
same "close: refuses even a pull request whose every issue is closed" 4 "$code"
has "close: saying it is Dan's pick to make" "NOT CLOSED" "$out"
has "close: and where he is asked" "picker" "$out"
same "close: and asks GitHub nothing" "" "$(calls)"
run close 21 --now "$NOW"
same "close: refuses any other pull request the same way" 4 "$code"
same "close: the helper's source runs no gh command that closes or merges" "" "$(grep -nE '"(close|merge|reopen|ready)"[],]' "$HELPER" | grep -v '^[0-9]*:[[:space:]]*#' | grep -E '\["pr"|gh\(' || true)"

# ==== 7. count, for the scheduled count, and the alert it writes ====
reset
prs prs-o_one.json '{"number":61,"createdAt":"2026-11-28T12:00:00Z"}' '{"number":62}' '{"number":63,"author":{"login":"teammate"}}'
prs prs-o_two.json '{"number":71,"createdAt":"2026-12-07T12:00:00Z"}'
prs prs-o_three.json '{"number":81,"author":{"login":"dan-b"}}'
printf 'tok-dan-b\n' > "$G/prs-o_three.json.token"
ALERT="$SCRATCH/alert.txt"
run count --repo o/one --repo o/two --repo o/three --now "$NOW" --alert-out "$ALERT"
same "count: every repository read exits 0" 0 "$code"
has "count: a repository with old pull requests, how many and the oldest" "REPO	o/one	2	10" "$out"
has "count: a repository with none is counted as none" "REPO	o/two	0	-" "$out"
has "count: a repository only another account can read is read with that account's token" "REPO	o/three	1	7" "$out"
has "count: the retry ran under the other account's token" "TOKEN=tok-dan-b" "$(calls)"
alert="$(cat "$ALERT" 2>/dev/null)"
same "count: the alert's first line" "*3 pull requests are older than 2 days in 2 repositories*" "${alert%%$'\n'*}"
has "count: one line per repository with any, linking its old pull requests" "• <https://github.com/o/one/pulls?q=is%3Apr+is%3Aopen+created%3A%3C2026-12-06|o/one>: 2, the oldest 10 days" "$alert"
lacks "count: a repository with none is left off the alert" "o/two" "$alert"
if [ -f "$CHECKER" ]; then
  python3 "$CHECKER" --kind alert --app claude-sync "$ALERT" > "$SCRATCH/chk" 2>&1
  same "count: the alert passes the Slack alert standard ($(tr '\n' ' ' < "$SCRATCH/chk"))" 0 "$?"
fi
prs prs-o_one.json '{"number":62,"createdAt":"2026-12-07T12:00:00Z"}'
rm -f "$G/prs-o_three.json"; prs prs-o_three.json
run count --repo o/one --repo o/two --repo o/three --now "$NOW" --alert-out "$ALERT"
same "count: none old exits 0" 0 "$code"
test ! -e "$ALERT" && check "count: none old leaves no alert, since nothing needs looking into" ok || check "count: none old leaves no alert, since nothing needs looking into" "alert still there"
touch "$G/prs-o_two.json.fail"
run count --repo o/one --repo o/two --now "$NOW" --alert-out "$ALERT"
same "count: a repository that cannot be read exits 2" 2 "$code"
has "count: names it and why" "FAILED	o/two	" "$out"
has "count: the others are still counted" "REPO	o/one	0	-" "$out"
alert="$(cat "$ALERT" 2>/dev/null)"
same "count: the failure alert's first line" "*The count of old pull requests could not read 1 repository*" "${alert%%$'\n'*}"
has "count: the failure alert carries what GitHub answered" "HTTP 502" "$alert"
if [ -f "$CHECKER" ]; then
  python3 "$CHECKER" --kind alert --app claude-sync "$ALERT" > "$SCRATCH/chk" 2>&1
  same "count: the failure alert passes the standard ($(tr '\n' ' ' < "$SCRATCH/chk"))" 0 "$?"
fi
run count --now "$NOW"
same "count: no repository at all is refused, never counted as none" 2 "$code"
# Under the allowance floor kept for merges (gh-allowance.sh, #4841) nothing more is asked: each
# repository not read says why, and the exit is the stop's own.
rm -f "$G/prs-o_two.json.fail"
GHA_FAKE_ALLOWANCE="graphql 100" run count --repo o/one --repo o/two --now "$NOW"
same "count: a run stopped at the allowance floor exits 75" 75 "$code"
has "count: says it stopped for the allowance" "STOPPED FOR THE GITHUB ALLOWANCE" "$err"
has "count: a repository not read is FAILED, naming the allowance" "FAILED	o/two	STOPPED FOR THE GITHUB ALLOWANCE" "$out"
lacks "count: never counted as none" "REPO	o/two" "$out"
# gh's own words about the accounts signed in on this Mac ask GitHub nothing, so they are not counted.
same "count: GitHub is asked once, the answer that showed the floor" 1 "$(grep -c -v '^auth ' "$G/calls")"
has "count: the accounts are still read from this Mac, which spends none of the allowance" "auth status" "$(calls)"

# ==== 9. the list is kept, so /next-issue reads GitHub for it once a day ====
reset
prs prs.json '{"number":21}' "{\"number\":23,\"mergeable\":\"CONFLICTING\"}" '{"number":13,"author":{"login":"teammate"}}'
run list --now "$NOW"
first="$(printf '%s\n' "$out" | grep '^OLD PR #')"
has "kept: the first list reads GitHub" "pr list" "$(calls)"
has "kept: and says so" "1 to merge, 1 to ask Dan about, 0 to ask him about closing, read from GitHub just now" "$out"
run list --now 2026-12-08T15:00:00Z
same "kept: three hours on, the same rows are said" "$first" "$(printf '%s\n' "$out" | grep '^OLD PR #')"
same "kept: asking GitHub only which repository this is" "repo view --json nameWithOwner" "$(calls)"
has "kept: with the age of the reading stated" "as read 3 hours ago" "$out"
has "kept: and how to read GitHub now" "list --fresh" "$out"
run list --now 2026-12-09T18:00:00Z
has "kept: a row's age is counted to now, not to the reading" "OLD PR #21 [8 days, " "$out"
same "kept: a reading 30 hours old is still said" "repo view --json nameWithOwner" "$(calls)"
kept_file="$(find "$LISTS" -type f -name '*.json' -print -quit)"
python3 -I -c 'import sys; p = sys.argv[1]; b = open(p, "rb").read(); open(p, "wb").write(b.replace(b"Change 21", b"Change 21 \xff", 1))' "$kept_file"
LC_ALL=C run list --now 2026-12-09T19:00:00Z
same "kept: a list holding a byte that is not UTF-8 is still read, not taken for none" "repo view --json nameWithOwner" "$(calls)"
has "kept: and its row is said" "OLD PR #21 " "$out"
run list --now 2026-12-11T12:00:00Z
has "kept: a reading older than 36 hours is made again" "pr list" "$(calls)"
run list --fresh --now 2026-12-11T13:00:00Z
has "kept: --fresh reads GitHub whatever the age" "pr list" "$(calls)"
printf 'o/other\n' > "$G/repo.txt"
prs prs.json '{"number":91}'
run list --now 2026-12-11T14:00:00Z
lacks "kept: another repository is never said from this one's list" "OLD PR #21 " "$out"
has "kept: it is read for itself" "OLD PR #91 " "$out"
rm -f "$G/repo.txt"; touch "$G/repo.fail"
run list --now 2026-12-11T15:00:00Z
same "kept: which repository this is unread exits 2, never a kept list" 2 "$code"
same "kept: and prints nothing on stdout" "" "$out"
rm -f "$G/repo.fail"
reset
prs prs.json '{"number":14,"createdAt":"2026-12-07T12:00:00Z"}'
run list --now "$NOW"
run list --now 2026-12-08T13:00:00Z
same "kept: a reading that found none old is kept too" "" "$out"
same "kept: and asks GitHub only which repository this is" "repo view --json nameWithOwner" "$(calls)"

# ==== 10. offer: the one old pull request put to Dan in this picker ====
reset
prs prs.json '{"number":21}' \
  "{\"number\":23,\"createdAt\":\"2026-12-02T12:00:00Z\",\"mergeable\":\"CONFLICTING\"}" \
  '{"number":27,"isDraft":true}' \
  '{"number":29,"createdAt":"2026-12-03T12:00:00Z","headRefName":"fix/2901-thing"}'
issue 2901 CLOSED NOT_PLANNED
run list --now "$NOW"
run offer --now "$NOW"
same "offer: exits 0" 0 "$code"
has "offer: the oldest pull request waiting on Dan" "ASK PR #27 [7 days, draft] ask: it is a draft | Change 27" "$out"
has "offer: and how many more wait" "ASK MORE 2 more of Dan's old pull requests here wait on his answer" "$out"
same "offer: one pull request a picker, never more" 1 "$(printf '%s\n' "$out" | grep -c '^ASK PR ')"
has "offer: it is read from GitHub again before Dan is asked" "pr view 27" "$(calls)"
run offer --now 2026-12-08T13:00:00Z
has "offer: the next run offers the next one, so no pull request holds the slot" "ASK PR #23 " "$out"
run offer --now 2026-12-08T14:00:00Z
has "offer: one Dan may want closed is offered as that" "ASK PR #29 [5 days, waiting] ask about closing: issue #2901 was closed as not planned | Change 29" "$out"
run offer --now 2026-12-08T15:00:00Z
has "offer: once each has been offered, the one offered longest ago comes round" "ASK PR #27 " "$out"
lacks "offer: a pull request that merges unasked is never put to Dan" "ASK PR #21 " "$out"
touch "$G/closed-23"
run offer --now 2026-12-08T16:00:00Z
has "offer: one settled since the list is passed over" "ASK PR #29 " "$out"
has "offer: and no longer counted as waiting" "ASK MORE 1 more" "$out"
run list --now 2026-12-08T17:00:00Z
lacks "offer: and it leaves the kept list" "OLD PR #23 " "$out"
reset
prs prs.json '{"number":21}'
run offer --now "$NOW"
same "offer: nothing waiting on Dan prints nothing" "" "$out"
same "offer: and exits 0" 0 "$code"
reset; touch "$G/prs.json.fail"
run offer --now "$NOW"
same "offer: a list that cannot be read exits 2" 2 "$code"

# ==== 11. check --own: the session that opened a pull request need not wait 2 days ====
reset
prs prs.json '{"number":14,"createdAt":"2026-12-07T12:00:00Z"}' \
  "{\"number\":15,\"createdAt\":\"2026-12-07T12:00:00Z\",\"mergeable\":\"CONFLICTING\"}"
run check 14 --now "$NOW"
same "own: a pull request a day old is refused to any other session" 4 "$code"
run check 14 --own --now "$NOW"
same "own: the session that opened it may merge it" 0 "$code"
has "own: saying so" "MERGE #14" "$out"
run check 15 --own --now "$NOW"
same "own: one that waits on Dan is still refused" 4 "$code"
has "own: naming why" "it conflicts with its base" "$out"
reset
prs prs.json '{"number":21}' '{"number":22}'
run list --now "$NOW"
touch "$G/closed-21"
run check 21 --now 2026-12-08T13:00:00Z
same "check: one settled since the kept list is refused" 4 "$code"
run list --now 2026-12-08T14:00:00Z
lacks "check: and leaves the kept list, so it is not listed to merge again" "OLD PR #21 " "$out"
has "check: the rest of the kept list stays" "OLD PR #22 " "$out"

# The session that opened a pull request hands it to the watcher, which waits for its checks, so
# checks still running, none reported yet and a conflict not yet worked out do not refuse it.
reset
prs prs.json \
  '{"number":18,"createdAt":"2026-12-08T11:00:00Z","mergeable":"UNKNOWN","statusCheckRollup":[{"__typename":"CheckRun","name":"tests","status":"QUEUED","conclusion":""}]}' \
  '{"number":19,"createdAt":"2026-12-08T11:00:00Z","statusCheckRollup":[]}' \
  '{"number":20,"createdAt":"2026-12-08T11:00:00Z","statusCheckRollup":[{"__typename":"CheckRun","name":"tests","status":"COMPLETED","conclusion":"FAILURE"}]}' \
  '{"number":24,"statusCheckRollup":[{"__typename":"CheckRun","name":"tests","status":"QUEUED","conclusion":""}]}'
run check 18 --own --now "$NOW"
same "own: checks still running are the watcher's to wait on" 0 "$code"
has "own: saying what was read" "MERGE #18 GitHub has not said whether it conflicts with its base" "$out"
has "own: and that no check failed" "and none of its checks has failed" "$out"
lacks "own: a conflict state GitHub has not said is never told as no conflict (#5098)" "has no conflict" "$out"
run check 19 --own --now "$NOW"
same "own: so are checks that have not reported yet" 0 "$code"
run check 20 --own --now "$NOW"
same "own: a failed check still refuses it" 4 "$code"
has "own: naming the check" "1 check did not pass (tests)" "$out"
run check 24 --now "$NOW"
same "check: an old pull request whose checks have not finished is refused to another session" 4 "$code"

# ==== 11b. check --repo: the named repository's pull request, wherever the command runs ====
# The folder's repository (prs.json) and the named one (prs-x_y.json) each hold a #12 and a #16,
# sorted opposite ways, so a reading of the wrong one shows.
reset
prs prs.json '{"number":12}' '{"number":16,"mergeable":"CONFLICTING"}'
prs prs-x_y.json '{"number":12,"mergeable":"CONFLICTING"}' '{"number":16}' '{"number":17,"headRefName":"fix/900-thing"}'
issue 900 CLOSED COMPLETED
run check 12 --repo x/y --now "$NOW"
same "repo: the folder's mergeable #12 does not answer for the named repository's" 4 "$code"
has "repo: the refusal is the named repository's reason" "it conflicts with its base" "$out"
has "repo: and names the repository" "x/y#12" "$out"
run check 16 --repo x/y --now "$NOW"
same "repo: the named repository's mergeable #16 passes though the folder's has a conflict" 0 "$code"
has "repo: saying which repository's" "MERGE x/y#16" "$out"
has "repo: the pull request is read from the named repository" "pr view 16 --repo x/y" "$(calls)"
lacks "repo: nothing is read from the folder's repository" "pr view 16 --json" "$(calls)"
run check 17 --repo x/y --now "$NOW"
same "repo: one whose issue is closed there is refused" 4 "$code"
has "repo: its issues are read in the named repository" "api repos/x/y/issues/900" "$(calls)"
printf 'tok-dan-b\n' > "$G/prs-x_y.json.token"
run check 16 --repo x/y --now "$NOW"
same "repo: a repository only Dan's other account reads is read with that account's token" 0 "$code"
has "repo: and its issues with the same token" "api repos/x/y/issues/160 TOKEN=tok-dan-b" "$(calls)"
rm -f "$G/prs-x_y.json.token"
run check 16 --repo x/y --repo o/r --now "$NOW"
same "repo: check takes one repository, never the first of two" 2 "$code"
run list --repo x/y --now "$NOW"
same "repo: list reads the folder's repository only, and refuses a name it would ignore" 2 "$code"
run offer --repo x/y --now "$NOW"
same "repo: offer refuses one too" 2 "$code"
run check 16 --now "$NOW"
same "repo: with no repository named, the folder's is read" 4 "$code"

# ==== 12. mine: the end of turn check's reading, sorted and held to a time ====
reset
prs prs-o_r.json '{"number":21}' "{\"number\":23,\"mergeable\":\"CONFLICTING\"}" '{"number":51,"state":"MERGED"}' \
  '{"number":13,"author":{"login":"teammate"}}' '{"number":14,"createdAt":"2026-12-08T11:00:00Z"}'
run mine --pr o/r#21 --pr o/r#23 --pr o/r#51 --pr o/r#13 --pr o/r#14 --pr o/x#9
same "mine: one that could not be read exits 2" 2 "$code"
has "mine: an open one with no conflict and every check green" "OPEN	o/r#21	merge	it has no conflict and every check on it is green	Change 21" "$out"
has "mine: an open one that waits on Dan, with why" "OPEN	o/r#23	ask	it conflicts with its base	Change 23" "$out"
has "mine: a merged one is settled" "SETTLED	o/r#51	merged" "$out"
has "mine: a teammate's is not Dan's" "FOREIGN	o/r#13	teammate" "$out"
has "mine: one an hour old is sorted too, since its own session asks" "OPEN	o/r#14	merge	" "$out"
has "mine: one that could not be read is said, never read as closed" "FAILED	o/x#9	" "$out"
has "mine: each is read in its own repository" "pr view 21 --repo o/r" "$(calls)"
# Set here, not measured: each call would take 10 seconds, 3 are allowed a call and 5 the whole reading.
printf '10\n' > "$G/slow"
wall_begin old-prs-mine-deadline
OLD_PRS_GH_TIMEOUT=3 run mine --pr o/r#21 --pr o/r#23 --pr o/r#14 --deadline 5
wall_within 25 30; mine_in_rc=$?; mine_said="$WALL_SAID"
rm -f "$G/slow"
same "mine: a GitHub that does not answer exits 2" 2 "$code"
has "mine: the pull request being read is said unread, with why" "FAILED	o/r#21	gh did not answer within 3 seconds" "$out"
has "mine: one not reached is said apart, since nothing was asked about it" "LATER	o/r#14	the 5 seconds allowed ran out before it was read" "$out"
if [ "$mine_in_rc" = 0 ]; then check "mine: and the whole reading stops at its time allowed, not once per call ($mine_said)" ok; else check "mine: and the whole reading stops at its time allowed, not once per call" "$mine_said"; fi
same "mine: once the time allowed has run out, GitHub is asked nothing more" 0 "$(grep -c 'pr view 14' "$G/calls")"
# Whether the pull request's base branch asks for verification runs (claude-config#5284), so the
# end of turn check can name the step that asks whether this one needs a run.
run mine --pr o/r#21
has "mine: a base branch with no areas.json asks for no verification runs" "Change 21	no-runs" "$out"
has "mine: asked of the pull request's own base branch" "contents/.claude/verification/areas.json?ref=main" "$(calls)"
touch "$G/areas-o_r"
run mine --pr o/r#21 --pr o/r#23
has "mine: a base branch holding areas.json asks for verification runs" "Change 21	runs" "$out"
has "mine: said of one that waits on Dan too" "Change 23	runs" "$out"
touch "$G/areas-o_r.fail"
run mine --pr o/r#21
has "mine: an areas.json GitHub did not answer for is said unread, never as none" "Change 21	unread" "$out"
same "mine: and the pull request is still told, since it was read" 0 "$code"
rm -f "$G/areas-o_r" "$G/areas-o_r.fail"

# ==== 13. count --lists-out: the daily count keeps the list /next-issue reads ====
reset
prs prs-o_one.json '{"number":61}' "{\"number\":62,\"mergeable\":\"CONFLICTING\"}" '{"number":63,"isDraft":true}'
prs prs-o_three.json '{"number":81,"author":{"login":"dan-b"}}'
printf 'tok-dan-b\n' > "$G/prs-o_three.json.token"
run count --repo o/one --repo o/three --now "$NOW" --lists-out "$LISTS"
same "lists: the count exits 0" 0 "$code"
has "lists: and still counts" "REPO	o/one	3	7" "$out"
has "lists: sorting each old pull request in its own repository" "api repos/o/one/issues/610" "$(calls)"
has "lists: under the account that could read it" "api repos/o/three/issues/810 TOKEN=tok-dan-b" "$(calls)"
printf 'o/one\n' > "$G/repo.txt"
run list --now 2026-12-08T15:00:00Z
has "lists: /next-issue then says the count's rows" "OLD PR #62 [7 days, conflicting] ask: it conflicts with its base" "$out"
has "lists: all of them" "1 to merge, 2 to ask Dan about, 0 to ask him about closing, as read 3 hours ago" "$out"
same "lists: without reading GitHub for them" "repo view --json nameWithOwner" "$(calls)"
prs prs.json '{"number":61}' "{\"number\":62,\"mergeable\":\"CONFLICTING\"}" '{"number":63,"isDraft":true}'
run offer --now 2026-12-08T15:00:00Z
has "lists: an offer is made from the count's list" "ASK PR #62 " "$out"
run count --repo o/one --now 2026-12-09T12:00:00Z --lists-out "$LISTS"
run offer --now 2026-12-09T13:00:00Z
has "lists: a new count keeps which was offered, so the same one is not offered twice running" "ASK PR #63 " "$out"
run count --repo o/one --now "$NOW"
lacks "lists: a count asked for no lists sorts nothing" "issues/" "$(calls)"

# ==== 13. a pull request stacked on another's branch (#5106, #5207) ====
# On 2026-12-15 #3490, based on the branch of #3489, was put in the merge bucket while #3489
# conflicted with main, and the watcher then waited 93 minutes on #3489. A pull request whose base is
# another open pull request's branch merges only once that one would.
reset
prs prs.json \
  '{"number":71,"title":"Trap runs variable text","headRefName":"fix/3460-trap-runs-variable-text","mergeable":"CONFLICTING"}' \
  '{"number":72,"title":"Stacked on a conflict","baseRefName":"fix/3460-trap-runs-variable-text"}' \
  '{"number":73,"headRefName":"fix/73-ready"}' \
  '{"number":74,"baseRefName":"fix/73-ready"}' \
  '{"number":75,"baseRefName":"fix/76-young"}' \
  '{"number":76,"title":"Young draft","headRefName":"fix/76-young","isDraft":true,"createdAt":"2026-12-07T12:00:00Z"}' \
  '{"number":77,"baseRefName":"feat/shared-a"}' \
  '{"number":78,"headRefName":"feat/shared-a","isCrossRepository":true,"mergeable":"CONFLICTING","author":{"login":"stranger"}}' \
  '{"number":67,"title":"Fork draft","headRefName":"feat/shared-b","isCrossRepository":true,"isDraft":true,"author":{"login":"stranger"}}' \
  '{"number":68,"title":"Own base","headRefName":"feat/shared-b"}' \
  '{"number":69,"baseRefName":"feat/shared-b"}' \
  '{"number":79,"baseRefName":"fix/72-on-top","headRefName":"fix/79-top"}' \
  '{"number":80,"title":"Middle","headRefName":"fix/72-on-top","baseRefName":"fix/73-ready"}'
run list --now "$NOW"
same "stacked: exits 0" 0 "$code"
has "stacked: one based on a conflicting pull request's branch is asked about, naming it by number and title" \
  'OLD PR #72 [7 days, waiting] ask: it is stacked on pull request 71, "Trap runs variable text", which is not ready to merge: it conflicts with its base' "$out"
has "stacked: one based on a branch whose pull request merges, merges" "OLD PR #74 [7 days, waiting] merge: " "$out"
has "stacked: the base need not be old or in the list to hold it back" \
  'OLD PR #75 [7 days, waiting] ask: it is stacked on pull request 76, "Young draft", which is not ready to merge: it is a draft' "$out"
# A fork's pull request is never the one a row is stacked on: alone on the branch, the branch is one
# no open pull request of this repository merges; beside one of this repository's, that one is it.
has "stacked: a fork's pull request alone on the base branch is no pull request it is stacked on" \
  "OLD PR #77 [7 days, waiting] ask: it is based on the branch feat/shared-a, not on main, and no open pull request merges that branch" "$out"
has "stacked: beside a lower numbered fork's on the same branch, this repository's pull request is the base" "OLD PR #69 [7 days, waiting] merge: " "$out"
has "stacked: a stack two deep merges when every pull request under it would" "OLD PR #79 [7 days, waiting] merge: " "$out"
lacks "stacked: the base is named without a hash, so a question quoting the row names one pull request with one" "#71" "$(row 72)"
lacks "stacked: the listing is read once, never once a branch" "--head" "$(calls)"

# check reads the base branch's pull request from GitHub, since it reads no listing.
run check 72 --now "$NOW"
same "stacked: check refuses one based on a conflicting pull request" 4 "$code"
has "stacked: saying which and why" 'NOT MERGED #72 is in the ask bucket: it is stacked on pull request 71, "Trap runs variable text", which is not ready to merge: it conflicts with its base' "$out"
has "stacked: having read the pull requests for its base branch" "pr list --head fix/3460-trap-runs-variable-text --state open" "$(calls)"
run check 74 --now "$NOW"
same "stacked: check passes one whose base pull request is ready" 0 "$code"
touch "$G/heads.fail"
run check 74 --now "$NOW"
same "stacked: whether it is stacked unread is never a merge" 4 "$code"
has "stacked: saying what could not be read" "whether it is stacked on another pull request could not be read" "$out"
rm -f "$G/heads.fail"
run check 77 --now "$NOW"
has "stacked: at check too, a fork's pull request alone on the branch is none" "it is based on the branch feat/shared-a, not on main, and no open pull request merges that branch" "$out"
run check 69 --now "$NOW"
same "stacked: at check too, this repository's pull request is the base, never the fork's beside it" 0 "$code"

# The question names the pull request a row is stacked on, whatever puts the row in front of Dan,
# and quotes the first sentence of a section of its description that holds it. Its base is too young
# to be asked about itself, so the row is the bottom of its stack among those waiting on Dan (#5256).
reset
held_body=$'Moves the cover drill.\n\n## Held as a draft\n\nThis waits for the migration\nDan applies by hand. Then two guard sign offs.\n\n## Tests\n\nAll green.'
prs prs.json \
  '{"number":71,"title":"Trap runs variable text","headRefName":"fix/71-base","mergeable":"CONFLICTING","createdAt":"2026-12-07T12:00:00Z"}' \
  "$(python3 -c 'import json,sys; print(json.dumps({"number":81,"title":"Third in the stack","baseRefName":"fix/71-base","isDraft":True,"createdAt":"2026-11-30T12:00:00Z","body":sys.argv[1]}))' "$held_body")" \
  '{"number":84,"isDraft":true,"createdAt":"2026-12-02T12:00:00Z"}'
run offer --now "$NOW"
same "stacked offer: exits 0" 0 "$code"
has "stacked offer: the row is the draft's own" "ASK PR #81 [8 days, draft] ask: it is a draft | Third in the stack" "$out"
has "stacked offer: and names the pull request it is stacked on, by number and title" \
  'ASK STACKED It is stacked on pull request 71, "Trap runs variable text", which has to merge first.' "$out"
has "stacked offer: and quotes the first sentence of its held section, wrapped lines joined" \
  'ASK HELD Its description says why it is held: "This waits for the migration Dan applies by hand."' "$out"
run offer --now 2026-12-08T13:00:00Z
has "stacked offer: the next one is offered" "ASK PR #84 " "$out"
lacks "stacked offer: one on the default branch names no stack" "ASK STACKED" "$out"
lacks "stacked offer: one with no held section quotes nothing" "ASK HELD" "$out"
# From a kept list the row is read from GitHub again, and still names both.
run list --now 2026-12-08T14:00:00Z
run offer --now 2026-12-08T15:00:00Z
has "stacked offer: from a kept list it still names the stack" 'ASK STACKED It is stacked on pull request 71, ' "$out"
has "stacked offer: and still quotes the held section" 'ASK HELD Its description says why it is held: "This waits' "$out"

# Which headings are a held section: one saying the pull request is held or what it waits on before
# it merges, never one that only uses the word.
heldtry(){ # heldtry <body> -> the ASK HELD line, or nothing
  reset
  prs prs.json "$(python3 -c 'import json,sys; print(json.dumps({"number":82,"isDraft":True,"body":sys.argv[1]}))' "$1")"
  run offer --now "$NOW"
  printf '%s\n' "$out" | grep '^ASK HELD' || true
}
same "held: a bold line heading" 'ASK HELD Its description says why it is held: "Needs the migration first."' \
  "$(heldtry $'**Held for Dan**\nNeeds the migration first. And more.')"
same "held: why this is a draft" 'ASK HELD Its description says why it is held: "It waits on #12."' \
  "$(heldtry $'### Why this is a draft\n\n- It waits on #12.\n- More.')"
same "held: before merging" 'ASK HELD Its description says why it is held: "Apply 0042_cover.sql to production."' \
  "$(heldtry $'## Before merging\nApply 0042_cover.sql to production.')"
same "held: a heading that only uses the word is not one" "" "$(heldtry $'## What stays held\nThe guard still holds pushes.')"
same "held: a section with no words under it quotes nothing" "" "$(heldtry $'## Held as a draft\n\n## Tests\nGreen.')"
long="$(python3 -c 'print("word " * 120)')"
heldline="$(heldtry "## Held as a draft"$'\n'"$long")"
same "held: a long first sentence is cut, so the question stays readable" 1 "$( [ "${#heldline}" -lt 400 ] && printf 1 || printf 0)"
has "held: and says it was cut" '..."' "$heldline"

# A list kept before rows carried these is still read whole.
reset
mkdir -p "$LISTS"
printf '{"repo":"o/r","read":"2026-12-08T11:00:00Z","days":2,"open":1,"rows":[{"number":21,"created":"2026-12-01T12:00:00+00:00","state":"waiting","bucket":"merge","why":"it has no conflict and every check on it is green","title":"Change 21"}],"left_out":{},"offered":{}}\n' > "$LISTS/o__r.json"
prs prs.json '{"number":21}'
run list --now "$NOW"
has "stacked: an older kept list is still said" "OLD PR #21 [7 days, waiting] merge: " "$out"
same "stacked: without reading GitHub for it" "repo view --json nameWithOwner" "$(calls)"

# ==== 13b. what is and is not a stack, and what the question then says (#5106 review) ====
# The default branch is never a stack, though an open pull request has it as its branch (a release
# from main to production): merge-when-ready.sh waits only on a base that is not the default branch.
reset
prs prs.json \
  '{"number":90,"title":"Release to production","headRefName":"main","baseRefName":"production","isDraft":true}' \
  '{"number":91}' \
  '{"number":92,"baseRefName":"fix/gone"}' \
  '{"number":93,"baseRefName":null}'
run list --now "$NOW"
has "not stacked: a pull request on the default branch merges though another pull request is from it" "OLD PR #91 [7 days, waiting] merge: " "$out"
has "not stacked: a base branch no open pull request merges is asked about, as the watcher stops on it" \
  "OLD PR #92 [7 days, waiting] ask: it is based on the branch fix/gone, not on main, and no open pull request merges that branch" "$out"
has "not stacked: a base GitHub did not name is never read as no stack" "OLD PR #93 [7 days, waiting] ask: whether it is stacked on another pull request could not be read" "$out"
same "not stacked: the default branch is read once a listing" 1 "$(grep -c 'repo view --json defaultBranchRef' "$G/calls")"
touch "$G/default.fail"
run list --fresh --now "$NOW"
has "not stacked: a default branch that cannot be read makes every row unsure" "OLD PR #91 [7 days, waiting] ask: whether it is stacked on another pull request could not be read" "$out"
same "not stacked: and is asked for once a run, not once a row" 1 "$(grep -c 'repo view --json defaultBranchRef' "$G/calls")"
rm -f "$G/default.fail"
run check 91 --now "$NOW"
same "not stacked: check passes one on the default branch" 0 "$code"
lacks "not stacked: and asks nothing about the pull requests from the default branch" "--head main" "$(calls)"
touch "$G/default.fail"
run check 91 --now "$NOW"
same "not stacked: a default branch that cannot be read is never a merge" 4 "$code"
has "not stacked: saying so" "whether it is stacked on another pull request could not be read" "$out"
printf 'trunk' > "$G/default.txt"; rm -f "$G/default.fail"
run check 91 --now "$NOW"
same "not stacked: the default branch is GitHub's, never assumed to be main" 4 "$code"
has "not stacked: so main is then the branch of the pull request from it" 'it is stacked on pull request 90, "Release to production"' "$out"

# A base whose conflict GitHub had not said on the first reading is read again as the row itself is,
# before the stack is called not ready.
reset
prs prs.json '{"number":50,"title":"Base","headRefName":"fix/50-base","mergeable":"UNKNOWN"}' '{"number":51,"baseRefName":"fix/50-base"}'
printf '[{"mergeable":"UNKNOWN"},{"mergeable":"MERGEABLE"}]\n' > "$G/replies-50.json"
run check 51 --now "$NOW"
same "base unsaid: check waits for GitHub to say, then merges" 0 "$code"
has "base unsaid: having asked again" "pr view 50" "$(calls)"
reset
prs prs.json '{"number":50,"title":"Base","headRefName":"fix/50-base","mergeable":"UNKNOWN"}' '{"number":51,"baseRefName":"fix/50-base"}'
printf '[{"mergeable":"MERGEABLE"}]\n' > "$G/replies-50.json"
run list --now "$NOW"
has "base unsaid: a list asks once more and sorts the stack on that" "OLD PR #51 [7 days, waiting] merge: " "$out"

# Stacked on a pull request another account opened, however green: nothing here merges that one, so
# it is a question for Dan, and the watcher stops rather than wait on someone else's merge (Dan, 2026-12-15).
reset
prs prs.json '{"number":60,"title":"Teammate base","headRefName":"fix/60-base","author":{"login":"teammate"}}' '{"number":61,"baseRefName":"fix/60-base"}'
run list --now "$NOW"
has "teammate base: a green stack on a teammate's pull request is asked about, naming it and who opened it" \
  'OLD PR #61 [7 days, waiting] ask: it is stacked on pull request 60, "Teammate base", which teammate opened, not dan-a, so it merges only when they merge it' "$out"
run check 61 --now "$NOW"
same "teammate base: check refuses it" 4 "$code"

# A base whose issues are all closed: its why speaks of that pull request by number, never as this one.
reset
prs prs.json '{"number":62,"title":"Done base","headRefName":"fix/2902-base"}' '{"number":63,"baseRefName":"fix/2902-base"}'
issue 2902 CLOSED COMPLETED
run list --now "$NOW"
has "closing base: named by number in the stacked one's why" "without pull request 62" "$(row 63)"
lacks "closing base: never as this pull request" "without this pull request" "$(row 63)"

# Three deep with the bottom not ready: the why names each step down.
reset
prs prs.json '{"number":64,"title":"Bottom","headRefName":"fix/64","isDraft":true}' \
  '{"number":65,"title":"Middle","headRefName":"fix/65","baseRefName":"fix/64"}' '{"number":66,"baseRefName":"fix/65"}'
run list --now "$NOW"
has "deep stack: the top is asked about through the middle to the bottom" \
  'ask: it is stacked on pull request 65, "Middle", which is not ready to merge: it is stacked on pull request 64, "Bottom", which is not ready to merge: it is a draft' "$(row 66)"
cp "$G/prs.json" "$G/prs-o_r.json"
run mine --pr o/r#66
has "deep stack: the end of turn check sorts it the same way" 'OPEN	o/r#66	ask	it is stacked on pull request 65' "$out"

# The question says each fact once: with the stack as the why, no ASK STACKED line repeats it, and
# every offer gives the close answer's words, naming the one asked about, as the scope modes mod reads them.
reset
prs prs.json '{"number":71,"title":"Trap","headRefName":"fix/71-base","mergeable":"CONFLICTING","createdAt":"2026-12-07T12:00:00Z"}' \
  '{"number":72,"baseRefName":"fix/71-base","createdAt":"2026-11-30T12:00:00Z"}'
run offer --now "$NOW"
has "once: the stack is the why" 'ASK PR #72 [8 days, waiting] ask: it is stacked on pull request 71, "Trap"' "$out"
lacks "once: and no ASK STACKED line repeats it" "ASK STACKED" "$out"
has "close words: the offer gives the close answer, naming the pull request asked about" "ASK CLOSE Close pull request 72 unmerged" "$out"
# The scope modes mod's own tests hold these words as recorded under a question naming other pull
# requests (mods/scope-modes/tests/closedecision.test.ts), so the two cannot drift apart unseen.
has "close words: the mod's tests record the same words" "answered(question, 'Close pull request 81 unmerged')" "$(cat "$DIR/../../mods/scope-modes/tests/closedecision.test.ts")"

# A held section is quoted, and makes no ready pull request a question (Dan, 2026-12-15).
reset
prs prs.json "$(python3 -c 'import json,sys; print(json.dumps({"number":83,"body":sys.argv[1]}))' $'## Held as a draft\nWaits for the migration.')"
run list --now "$NOW"
has "held: a ready pull request with a held section still merges" "OLD PR #83 [7 days, waiting] merge: " "$out"
same "held: bullets are sentences of their own" 'ASK HELD Its description says why it is held: "Apply migration 0042."' \
  "$(heldtry $'## Held as a draft\n- Apply migration 0042\n- Two guard sign offs')"

# ==== 13c. one question per stack, about the pull request at its bottom (#5256) ====
# Measured in the #5106 investigation: 6 old pull requests in two stacks, #3719 > #3722 > #3729 and
# #3751 under both #3777 and #3796, were 6 questions, one each. Nothing above the bottom of a stack
# can merge before it does, so the stack is one question, about the bottom, saying what waits on it.
stack6(){
  prs prs.json \
    '{"number":3719,"title":"Bottom","headRefName":"fix/3719-bottom","mergeable":"CONFLICTING","createdAt":"2026-11-20T12:00:00Z"}' \
    '{"number":3722,"title":"Middle","headRefName":"fix/3722-middle","baseRefName":"fix/3719-bottom","createdAt":"2026-11-21T12:00:00Z"}' \
    '{"number":3729,"title":"Top","headRefName":"fix/3729-top","baseRefName":"fix/3722-middle","isDraft":true,"createdAt":"2026-11-19T12:00:00Z"}' \
    '{"number":3751,"title":"Second base","headRefName":"fix/3751-base","isDraft":true,"createdAt":"2026-11-25T12:00:00Z"}' \
    '{"number":3777,"title":"Left","headRefName":"fix/3777-left","baseRefName":"fix/3751-base","createdAt":"2026-11-18T12:00:00Z"}' \
    '{"number":3796,"title":"Right","headRefName":"fix/3796-right","baseRefName":"fix/3751-base","createdAt":"2026-11-26T12:00:00Z"}'
}
asked_over(){ # asked_over <runs> -> the distinct pull requests offer asked about, one run an hour
  local i nums=""
  for i in $(seq 1 "$1"); do
    run offer --now "2026-12-08T$(printf '%02d' $((11 + i))):00:00Z"
    nums="$nums $(printf '%s\n' "$out" | sed -n 's/^ASK PR #\([0-9]*\) .*/\1/p')"
  done
  printf '%s\n' $nums | sort -un | tr '\n' ' ' | sed 's/ $//'
}
reset; stack6
run list --now "$NOW"
same "one per stack: the list still sorts every row" 6 "$(printf '%s\n' "$out" | grep -c '^OLD PR #')"
reset; stack6
same "one per stack: 6 stacked pull requests are 2 questions, each about the bottom of its stack" "3719 3751" "$(asked_over 6)"
reset; stack6
run offer --now "$NOW"
has "one per stack: the bottom is asked about, though a pull request stacked on it is older" "ASK PR #3719 [18 days, conflicting] ask: it conflicts with its base | Bottom" "$out"
has "one per stack: saying which stacked pull requests wait on its answer, through the whole chain" \
  'ASK WAITING 2 of Dan'"'"'s old pull requests here are stacked on this one and wait on this answer: pull request 3722, "Middle"; pull request 3729, "Top"' "$out"
has "one per stack: and how many others wait, the other stack's included" "ASK MORE 3 more of Dan's old pull requests here wait on his answer" "$out"
has "one per stack: the close answer still names only the bottom" "ASK CLOSE Close pull request 3719 unmerged" "$out"
run offer --now 2026-12-08T13:00:00Z
has "one per stack: two stacked on one base are one question about it" "ASK PR #3751 " "$out"
has "one per stack: naming both" 'are stacked on this one and wait on this answer: pull request 3777, "Left"; pull request 3796, "Right"' "$out"
# Once the bottom is closed, the next one up is the bottom, asked about with what still waits on it.
python3 -I - "$G/prs.json" "$G/others.json" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
gone = [dict(r, state="CLOSED") for r in rows if r["number"] == 3719]
json.dump([r for r in rows if r["number"] != 3719], open(sys.argv[1], "w"))
json.dump({"3719": gone[0]}, open(sys.argv[2], "w"))
PY
run offer --now 2026-12-08T14:00:00Z
same "one per stack: a closed bottom read again exits 0" 0 "$code"
has "one per stack: once the bottom has gone, the one above it is asked about" "ASK PR #3722 " "$out"
has "one per stack: with what still waits on it" 'is stacked on this one and waits on this answer: pull request 3729, "Top"' "$out"
lacks "one per stack: the closed bottom is never asked about" "ASK PR #3719 " "$out"
# A bottom that would merge is no question: the lowest one that would not is asked about.
reset
prs prs.json \
  '{"number":3719,"title":"Bottom","headRefName":"fix/3719-bottom"}' \
  '{"number":3722,"title":"Middle","headRefName":"fix/3722-middle","baseRefName":"fix/3719-bottom","isDraft":true}' \
  '{"number":3729,"title":"Top","baseRefName":"fix/3722-middle"}'
same "one per stack: the lowest pull request that would not merge is the one asked about" "3722" "$(asked_over 3)"
# A stack that comes back round has no bottom, so each of its pull requests is asked about as itself,
# and none is passed over for ever.
reset
prs prs.json '{"number":41,"headRefName":"fix/41-a","baseRefName":"fix/42-b"}' '{"number":42,"headRefName":"fix/42-b","baseRefName":"fix/41-a"}'
same "one per stack: a stack that comes back round asks about each of its pull requests" "41 42" "$(asked_over 2)"
# A stack 52 deep runs past the walk's bound (STACK_DEPTH, 50 steps): the top is 51 steps above the
# bottom, so it finds no bottom and is asked about as itself, and the bottom names the 50 within
# reach, the first five by name and then how many more. Branch names carry no digits, so no row
# names an issue to read.
reset
deep=()
python3 -I -c '
import json
name = lambda i: "deep-" + chr(97 + i // 26) + chr(97 + i % 26)
for i in range(52):
    r = {"number": 1001 + i, "title": f"Level {i}", "headRefName": name(i), "createdAt": f"2026-11-{29 - i // 4:02d}T12:00:00Z"}
    if i:
        r["baseRefName"] = name(i - 1)
    else:
        r["isDraft"] = True
    if i == 51:
        r["createdAt"] = "2026-11-01T12:00:00Z"
    print(json.dumps(r))' > "$SCRATCH/deep-specs"
while IFS= read -r spec; do deep+=("$spec"); done < "$SCRATCH/deep-specs"
prs prs.json "${deep[@]}"
run offer --now "$NOW"
has "deep stack: a row past the walk's bound finds no bottom and is asked about as itself" "ASK PR #1052 " "$out"
run offer --now 2026-12-08T13:00:00Z
has "deep stack: the bottom is asked about too" "ASK PR #1001 " "$out"
has "deep stack: naming the first five that wait on it, then how many more" \
  'ASK WAITING 50 of Dan'"'"'s old pull requests here are stacked on this one and wait on this answer: pull request 1002, "Level 1"; pull request 1003, "Level 2"; pull request 1004, "Level 3"; pull request 1005, "Level 4"; pull request 1006, "Level 5"; and 45 more.' "$out"
has "deep stack: the row past the bound is counted as waiting apart" "ASK MORE 1 more of Dan's old pull requests here waits on his answer" "$out"
# A list kept before rows named what they are stacked on is still read whole, each row its own question.
reset
mkdir -p "$LISTS"
printf '{"repo":"o/r","read":"2026-12-08T11:00:00Z","days":2,"open":2,"rows":[{"number":45,"created":"2026-12-01T12:00:00+00:00","state":"draft","bucket":"ask","why":"it is a draft","title":"Change 45"}],"offered":{}}\n' > "$LISTS/o__r.json"
prs prs.json '{"number":45,"isDraft":true}'
run offer --now "$NOW"
has "one per stack: a list kept before this change is still offered from" "ASK PR #45 " "$out"
lacks "one per stack: without reading GitHub's whole listing again" "pr list --state open --limit" "$(calls)"

# ==== 8. the skill runs it, and merges only what check passes ====
skill="$(cat "$SKILL")"
has "skill: runs the helper before ranking" "python3 ~/.claude/skills/next-issue/old-pull-requests.py list" "$skill"
has "skill: merges only through check, in the same command as the watcher" "old-pull-requests.py check <n> && bash ~/.claude/hooks/lib/merge-when-ready.sh <n>" "$skill"
lacks "skill: no row is closed by a command" "old-pull-requests.py close" "$skill"
has "skill: a pull request is closed only on Dan's pick" "Never close a pull request without his pick" "$skill"
has "skill: the answer that closes is the helper's ASK CLOSE words, which the scope modes mod records as his" "The \`ASK CLOSE\` line's words, \`Close pull request <n> unmerged\`, exactly" "$skill"
lacks "skill: never the unnumbered close answer, which a question naming a second pull request leaves unrecorded" "\`Close it unmerged\`" "$skill"
has "skill: a held section makes no ready pull request a question" "does not make a ready pull request an ask row" "$skill"
has "skill: the question names the pull request as one" "pull request <n>" "$skill"
has "skill: an ask row is a question to Dan, never merged without his answer" "Never merge an ask row without his answer" "$skill"
has "skill: the merge rule is in Dan's words" "if it's ready to merge and all checks are green, it can merge" "$skill"
lacks "skill: what a pull request changes is no longer judged" "safety control" "$skill"
has "skill: the one old pull request to ask about is the helper's choice" "python3 ~/.claude/skills/next-issue/old-pull-requests.py offer" "$skill"
has "skill: old pull requests take one question of a picker, so the issues always have theirs" "At most one old pull request is put to Dan in a picker" "$skill"
lacks "skill: the ask rows no longer go ahead of the issues" "The ask rows of section 3 come first" "$skill"
has "skill: the question says the pull request it is stacked on, as the helper words it" "ASK STACKED" "$skill"
has "skill: and quotes its held section, as the helper words it" "ASK HELD" "$skill"
has "skill: a stack is one question, saying what waits on its answer, as the helper words it" "ASK WAITING" "$skill"
has "skill: a question naming a second pull request names the one to close in the close answer" 'Close pull request <n> unmerged' "$skill"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
