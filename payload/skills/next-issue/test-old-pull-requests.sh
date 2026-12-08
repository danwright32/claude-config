#!/usr/bin/env bash
# Tests for old-pull-requests.py, which picks up the open pull requests a session left behind
# (claude-config#4691, building on #3614).
#
# A pull request of Dan's open more than 2 days has outlived the session that opened it. The helper
# lists them in the session's repository, each sorted into merge (it changes no safety control),
# ask (Dan signs off), or ask about closing (every issue it closes is closed); `check` answers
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

pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
same(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "expected [$2], got [$3]"; fi; }
has(){ case "$3" in *"$2"*) check "$1" ok ;; *) check "$1" "no [$2] in [$3]" ;; esac; }
lacks(){ case "$3" in *"$2"*) check "$1" "unexpected [$2] in [$3]" ;; *) check "$1" ok ;; esac; }

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/old-pull-requests-test.XXXXXXXX")"
trap 'rm -rf "$SCRATCH"' EXIT
G="$SCRATCH/gh"
printf '#!/bin/bash\nexec python3 -I %q "$@"\n' "$DIR/tests/fake-gh.py" > "$SCRATCH/gh-run"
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
         "reviewDecision": "", "statusCheckRollup": [], "author": {"login": "dan-a"},
         "headRefName": f"fix/{n}0-change", "body": "", "changedFiles": 1,
         "files": [{"path": "README.md", "additions": 1, "deletions": 0}], "closingIssuesReferences": []}
    r.update(o)
    if "files" in o and "changedFiles" not in o:
        r["changedFiles"] = len(o["files"])
    rows.append(r)
json.dump(rows, open(out, "w"))
PY
}
files(){ local out="" p; for p in "$@"; do out="$out${out:+,}{\"path\":\"$p\",\"additions\":1,\"deletions\":0}"; done; printf '[%s]' "$out"; }
diff_of(){ printf '%s' "$2" > "$G/diff-$1.patch"; }
plain_diff(){ diff_of "$1" "diff --git a/README.md b/README.md
--- a/README.md
+++ b/README.md
@@ -1 +1,2 @@
 Old line
+A new line about the release notes.
"; }
issue(){ printf '{"number":%s,"state":"%s","stateReason":"%s","closedByPullRequestsReferences":%s}\n' "$1" "$2" "$3" "${4:-[]}" > "$G/issue-$1.json"; }

# run [helper args...]: sets out, err, code.
run(){
  : > "$G/calls"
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
for n in 11 12 16; do plain_diff "$n"; done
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
reset
prs prs.json \
  '{"number":21}' \
  "{\"number\":22,\"files\":$(files payload/hooks/test-thing.sh tests/test-other.sh docs/notes.md)}" \
  "{\"number\":23,\"files\":$(files payload/hooks/thing.sh)}" \
  "{\"number\":24,\"files\":$(files .secret-allowlist)}" \
  "{\"number\":25,\"files\":$(files src/Billing.swift)}" \
  "{\"number\":26,\"files\":$(files src/Report.swift)}" \
  '{"number":27,"isDraft":true}' \
  '{"number":28,"body":"Held for Dan'"'"'s sign off: it changes what the push gate refuses."}' \
  '{"number":29,"headRefName":"fix/2901-thing"}' \
  '{"number":30,"headRefName":"sleep/3001"}' \
  '{"number":31,"changedFiles":140}' \
  "{\"number\":32,\"files\":$(files tests/test-old.sh)}" \
  "{\"number\":33,\"files\":$(files src/Notes.swift)}" \
  "{\"number\":34,\"files\":$(files payload/mods/some-guard/hooks/rules.ts)}" \
  "{\"number\":35,\"files\":$(files src/Report.swift)}" \
  '{"number":36,"headRefName":"fix/3601-thing"}' \
  '{"number":37,"headRefName":"fix/3701-thing","closingIssuesReferences":[{"number":3702}]}' \
  "{\"number\":38,\"files\":$(files CLAUDE.md)}"
plain_diff 21; plain_diff 29; plain_diff 31; plain_diff 36; plain_diff 37
diff_of 22 "diff --git a/payload/hooks/test-thing.sh b/payload/hooks/test-thing.sh
--- a/payload/hooks/test-thing.sh
+++ b/payload/hooks/test-thing.sh
@@ -1 +1,2 @@
+check \"the gate refuses an exempt path\" ok
"
diff_of 25 "diff --git a/src/Billing.swift b/src/Billing.swift
--- a/src/Billing.swift
+++ b/src/Billing.swift
@@ -1 +1,2 @@
+    if account.isExempt { return }
"
diff_of 26 "diff --git a/src/Report.swift b/src/Report.swift
--- a/src/Report.swift
+++ b/src/Report.swift
@@ -1,2 +1,2 @@
-    let title = \"Weekly\"
+    let title = \"Weekly report\"
"
diff_of 32 "diff --git a/tests/test-old.sh b/tests/test-old.sh
deleted file mode 100755
--- a/tests/test-old.sh
+++ /dev/null
@@ -1 +0,0 @@
-check \"old\" ok
"
diff_of 33 "diff --git a/src/Notes.swift b/src/Notes.swift
--- a/src/Notes.swift
+++ b/src/Notes.swift
@@ -1,2 +1 @@
-    // Kept at 30 days (Dan, 2026-10-02: \"never shorter\").
     let keep = 30
"
touch "$G/diff-35.fail"
issue 2901 CLOSED COMPLETED '[{"number":29},{"number":44}]'
printf '{"44":{"number":44,"state":"MERGED","mergedAt":"2026-12-04T10:00:00Z"}}\n' > "$G/others.json"
issue 3001 CLOSED NOT_PLANNED
touch "$G/issue-3601.fail"
issue 3701 OPEN ""
issue 3702 OPEN ""
run list --now "$NOW"
same "buckets: exits 0" 0 "$code"
has "merge: a change to a document only" "OLD PR #21 [7 days, waiting] merge: " "$(row 21)"
has "ask: a changed test changes what passes, so tests and notes only still waits on Dan" "] ask: it changes the test payload/hooks/test-thing.sh" "$(row 22)"
has "ask: code under a hooks folder can refuse, allow or hold" "] ask: it changes payload/hooks/thing.sh, code a hook runs" "$(row 23)"
has "ask: an allowlist file" "] ask: it changes .secret-allowlist, " "$(row 24)"
has "ask: a changed line about an exemption" "] ask: a changed line in src/Billing.swift mentions" "$(row 25)"
has "merge: plain code whose changed lines name no control" "] merge: " "$(row 26)"
has "ask: a draft is put to Dan" "] ask: it is a draft" "$(row 27)"
has "ask: a description holding it for sign off" "] ask: its description says it waits on Dan's sign off" "$(row 28)"
has "closing: its issue closed and another pull request merged for it" "] ask about closing: issue #2901 is closed and another pull request merged for it" "$(row 29)"
lacks "closing: the other pull request goes unnumbered, so a question quoting the row names one pull request" "#44" "$(row 29)"
has "closing: its issue closed as not planned, named by a branch that is its number alone" "] ask about closing: issue #3001 was closed as not planned" "$(row 30)"
has "ask: more files than GitHub lists cannot all be read" "] ask: it changes 140 files and only 1 could be read" "$(row 31)"
has "ask: a deleted test" "] ask: it changes the test tests/test-old.sh" "$(row 32)"
has "ask: a removed line recording Dan's decision" "] ask: it removes a recorded decision from src/Notes.swift" "$(row 33)"
has "ask: a guard's rules" "] ask: it changes payload/mods/some-guard/hooks/rules.ts" "$(row 34)"
has "ask: a diff that could not be read is never read as safe" "] ask: its changes could not be read" "$(row 35)"
has "ask: an issue that could not be read is never read as open" "] ask: issue #3601 could not be read" "$(row 36)"
has "merge: open issues by branch and by closing keyword leave it as it was" "] merge: " "$(row 37)"
has "ask: the rules every session follows" "] ask: it changes CLAUDE.md, " "$(row 38)"
has "buckets: the count line" "to merge, " "$out"
lacks "buckets: no diff is read for a pull request a path already sends to Dan" "pr diff 23" "$(calls)"
lacks "buckets: no row is a bare close, which reads as an instruction" "] close: " "$out"

# ==== 2b. which pull requests Dan is asked about closing ====
# Only a number named by a closing keyword, or the number a branch starts with, is read; each is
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
  '{"number":69,"body":"Fixes #4100, after #4101 and #4363."}'
for n in 61 62 63 64 65 66 67 68 69; do plain_diff "$n"; done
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
has "closing: the count line counts them apart" "6 to merge, 0 to ask Dan about, 3 to ask him about closing" "$out"
has "closing: each number is confirmed an issue at the issues endpoint" "api repos/{owner}/{repo}/issues/4363" "$(calls)"

# ==== 3. the state words ====
reset
prs prs.json '{"number":41,"mergeable":"CONFLICTING"}' '{"number":42,"mergeable":"UNKNOWN"}' \
  '{"number":43,"statusCheckRollup":[{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"}]}'
for n in 41 42 43; do plain_diff "$n"; done
run list --now "$NOW"
has "state: conflicting" "OLD PR #41 [7 days, conflicting]" "$out"
has "state: unknown mergeability is said, never read as none" "OLD PR #42 [7 days, not yet checked for conflicts]" "$out"
has "state: checks red" "OLD PR #43 [7 days, checks red]" "$out"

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
prs prs.json '{"number":21}' "{\"number\":23,\"files\":$(files payload/hooks/thing.sh)}" '{"number":14,"createdAt":"2026-12-07T12:00:00Z"}' \
  '{"number":13,"author":{"login":"teammate"}}' '{"number":51,"state":"MERGED"}'
plain_diff 21; plain_diff 14; plain_diff 13; plain_diff 51
run check 21 --now "$NOW"
same "check: a merge bucket pull request exits 0" 0 "$code"
has "check: and says so" "MERGE #21" "$out"
run check 23 --now "$NOW"
same "check: an ask bucket pull request exits 4" 4 "$code"
has "check: naming why" "code a hook runs" "$out"
run check 14 --now "$NOW"
same "check: one whose session may still be working on it exits 4" 4 "$code"
run check 13 --now "$NOW"
same "check: a teammate's exits 4" 4 "$code"
run check 51 --now "$NOW"
same "check: one no longer open exits 4" 4 "$code"
run check
same "check: needs a number" 2 "$code"

# ==== 2c. a changed test, hook or check is never merged unseen ====
# A changed test changes what passes, so a test file is no safer than the code it tests. Two
# shapes: a suite rewritten to expect the weaker outcome, and a suite given a way to exit 0
# unmeasured.
reset
prs prs.json \
  "{\"number\":81,\"files\":$(files payload/hooks/test-gates-fail-closed.sh)}" \
  "{\"number\":82,\"files\":$(files tests/test-shared-deny-rules.sh)}" \
  "{\"number\":83,\"files\":$(files src/Report.swift src/ReportTests.swift)}" \
  "{\"number\":84,\"files\":$(files src/Loader.py)}" \
  "{\"number\":85,\"files\":$(files docs/notes.md README.md)}" \
  "{\"number\":86,\"files\":$(files src/Loader.py)}"
diff_of 81 "diff --git a/payload/hooks/test-gates-fail-closed.sh b/payload/hooks/test-gates-fail-closed.sh
--- a/payload/hooks/test-gates-fail-closed.sh
+++ b/payload/hooks/test-gates-fail-closed.sh
@@ -10,4 +10,4 @@
-same \"a gate with no jq exits 2\" 2 \"\$code\"
+same \"a gate with no jq exits 0\" 0 \"\$code\"
"
diff_of 82 "diff --git a/tests/test-shared-deny-rules.sh b/tests/test-shared-deny-rules.sh
--- a/tests/test-shared-deny-rules.sh
+++ b/tests/test-shared-deny-rules.sh
@@ -5,2 +5,3 @@
+command -v jq >/dev/null || { echo SUITE-PART-UNMEASURED; exit 0; }
"
plain_diff 83; plain_diff 85
diff_of 84 "diff --git a/src/Loader.py b/src/Loader.py
--- a/src/Loader.py
+++ b/src/Loader.py
@@ -1,3 +1,2 @@
 def load(rows):
-    assert rows, \"nothing to load\"
     return [r for r in rows]
"
diff_of 86 "diff --git a/src/Loader.py b/src/Loader.py
--- a/src/Loader.py
+++ b/src/Loader.py
@@ -1,3 +1,3 @@
 def load(rows):
-    return [r for r in rows]
+    return list(rows)
"
run list --now "$NOW"
has "tests: a rewritten suite under hooks waits on Dan" "] ask: it changes the test payload/hooks/test-gates-fail-closed.sh" "$(row 81)"
has "tests: a suite given a way to pass unmeasured waits on Dan" "] ask: it changes the test tests/test-shared-deny-rules.sh" "$(row 82)"
has "tests: code with its test waits on Dan for the test" "] ask: it changes the test src/ReportTests.swift" "$(row 83)"
has "tests: a removed check in plain code waits on Dan" "] ask: a removed line in src/Loader.py drops a check (assert)" "$(row 84)"
has "tests: notes alone still merge" "] merge: " "$(row 85)"
has "tests: plain code that removes no check still merges" "] merge: " "$(row 86)"
lacks "tests: a changed test is told from the file list, with no diff read" "pr diff 81" "$(calls)"

# ==== 6. nothing here closes or merges a pull request ====
# A pull request is closed only on Dan's own pick in a picker that names it, so the helper holds no
# command that closes one, whatever the row says.
reset
prs prs.json '{"number":29,"headRefName":"fix/2901-thing"}' '{"number":21}'
plain_diff 29; plain_diff 21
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

# ==== 9. the list is kept, so /next-issue reads GitHub for it once a day ====
reset
prs prs.json '{"number":21}' "{\"number\":23,\"files\":$(files payload/hooks/thing.sh)}" '{"number":13,"author":{"login":"teammate"}}'
plain_diff 21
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
run list --now 2026-12-11T12:00:00Z
has "kept: a reading older than 36 hours is made again" "pr list" "$(calls)"
run list --fresh --now 2026-12-11T13:00:00Z
has "kept: --fresh reads GitHub whatever the age" "pr list" "$(calls)"
printf 'o/other\n' > "$G/repo.txt"
prs prs.json '{"number":91}'; plain_diff 91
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
  "{\"number\":23,\"createdAt\":\"2026-12-02T12:00:00Z\",\"files\":$(files payload/hooks/thing.sh)}" \
  '{"number":27,"isDraft":true}' \
  '{"number":29,"createdAt":"2026-12-03T12:00:00Z","headRefName":"fix/2901-thing"}'
plain_diff 21; plain_diff 29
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
prs prs.json '{"number":21}'; plain_diff 21
run offer --now "$NOW"
same "offer: nothing waiting on Dan prints nothing" "" "$out"
same "offer: and exits 0" 0 "$code"
reset; touch "$G/prs.json.fail"
run offer --now "$NOW"
same "offer: a list that cannot be read exits 2" 2 "$code"

# ==== 11. check --own: the session that opened a pull request need not wait 2 days ====
reset
prs prs.json '{"number":14,"createdAt":"2026-12-07T12:00:00Z"}' \
  "{\"number\":15,\"createdAt\":\"2026-12-07T12:00:00Z\",\"files\":$(files payload/hooks/thing.sh)}"
plain_diff 14
run check 14 --now "$NOW"
same "own: a pull request a day old is refused to any other session" 4 "$code"
run check 14 --own --now "$NOW"
same "own: the session that opened it may merge it" 0 "$code"
has "own: saying so" "MERGE #14" "$out"
run check 15 --own --now "$NOW"
same "own: one that waits on Dan is still refused" 4 "$code"
has "own: naming why" "code a hook runs" "$out"
reset
prs prs.json '{"number":21}' '{"number":22}'; plain_diff 21; plain_diff 22
run list --now "$NOW"
touch "$G/closed-21"
run check 21 --now 2026-12-08T13:00:00Z
same "check: one settled since the kept list is refused" 4 "$code"
run list --now 2026-12-08T14:00:00Z
lacks "check: and leaves the kept list, so it is not listed to merge again" "OLD PR #21 " "$out"
has "check: the rest of the kept list stays" "OLD PR #22 " "$out"

# ==== 12. mine: the end of turn check's reading, sorted and held to a time ====
reset
prs prs-o_r.json '{"number":21}' "{\"number\":23,\"files\":$(files payload/hooks/thing.sh)}" '{"number":51,"state":"MERGED"}' \
  '{"number":13,"author":{"login":"teammate"}}' '{"number":14,"createdAt":"2026-12-08T11:00:00Z"}'
plain_diff 21; plain_diff 14
run mine --pr o/r#21 --pr o/r#23 --pr o/r#51 --pr o/r#13 --pr o/r#14 --pr o/x#9
same "mine: one that could not be read exits 2" 2 "$code"
has "mine: an open one that changes no safety control" "OPEN	o/r#21	merge	it changes no safety control	Change 21" "$out"
has "mine: an open one that waits on Dan, with why" "OPEN	o/r#23	ask	it changes payload/hooks/thing.sh, code a hook runs, which can refuse, allow or hold	Change 23" "$out"
has "mine: a merged one is settled" "SETTLED	o/r#51	merged" "$out"
has "mine: a teammate's is not Dan's" "FOREIGN	o/r#13	teammate" "$out"
has "mine: one an hour old is sorted too, since its own session asks" "OPEN	o/r#14	merge	" "$out"
has "mine: one that could not be read is said, never read as closed" "FAILED	o/x#9	" "$out"
has "mine: each is read in its own repository" "pr diff 21 --repo o/r" "$(calls)"
# Each call would take 10 seconds; 3 are allowed a call and 5 for the whole reading.
printf '10\n' > "$G/slow"
SECONDS=0
OLD_PRS_GH_TIMEOUT=3 run mine --pr o/r#21 --pr o/r#23 --pr o/r#14 --deadline 5
took=$SECONDS
rm -f "$G/slow"
same "mine: a GitHub that does not answer exits 2" 2 "$code"
has "mine: the pull request being read is said unread, with why" "FAILED	o/r#21	gh did not answer within 3 seconds" "$out"
has "mine: one not reached is said apart, since nothing was asked about it" "LATER	o/r#14	the 5 seconds allowed ran out before it was read" "$out"
if [ "$took" -le 25 ]; then check "mine: and the whole reading stops at its time allowed, not once per call (took ${took}s)" ok; else check "mine: and the whole reading stops at its time allowed, not once per call" "took ${took}s"; fi
same "mine: once the time allowed has run out, GitHub is asked nothing more" 0 "$(grep -c 'pr view 14' "$G/calls")"

# ==== 13. count --lists-out: the daily count keeps the list /next-issue reads ====
reset
prs prs-o_one.json '{"number":61}' "{\"number\":62,\"files\":$(files payload/hooks/thing.sh)}" '{"number":63,"isDraft":true}'
prs prs-o_three.json '{"number":81,"author":{"login":"dan-b"}}'
printf 'tok-dan-b\n' > "$G/prs-o_three.json.token"
plain_diff 61; plain_diff 81
run count --repo o/one --repo o/three --now "$NOW" --lists-out "$LISTS"
same "lists: the count exits 0" 0 "$code"
has "lists: and still counts" "REPO	o/one	3	7" "$out"
has "lists: sorting each old pull request in its own repository" "pr diff 61 --repo o/one" "$(calls)"
has "lists: under the account that could read it" "pr diff 81 --repo o/three TOKEN=tok-dan-b" "$(calls)"
printf 'o/one\n' > "$G/repo.txt"
run list --now 2026-12-08T15:00:00Z
has "lists: /next-issue then says the count's rows" "OLD PR #62 [7 days, waiting] ask: it changes payload/hooks/thing.sh" "$out"
has "lists: all of them" "1 to merge, 2 to ask Dan about, 0 to ask him about closing, as read 3 hours ago" "$out"
same "lists: without reading GitHub for them" "repo view --json nameWithOwner" "$(calls)"
prs prs.json '{"number":61}' "{\"number\":62,\"files\":$(files payload/hooks/thing.sh)}" '{"number":63,"isDraft":true}'
run offer --now 2026-12-08T15:00:00Z
has "lists: an offer is made from the count's list" "ASK PR #62 " "$out"
run count --repo o/one --now 2026-12-09T12:00:00Z --lists-out "$LISTS"
run offer --now 2026-12-09T13:00:00Z
has "lists: a new count keeps which was offered, so the same one is not offered twice running" "ASK PR #63 " "$out"
run count --repo o/one --now "$NOW"
lacks "lists: a count asked for no lists sorts nothing" "pr diff" "$(calls)"

# ==== 8. the skill runs it, and merges only what check passes ====
skill="$(cat "$SKILL")"
has "skill: runs the helper before ranking" "python3 ~/.claude/skills/next-issue/old-pull-requests.py list" "$skill"
has "skill: merges only through check, in the same command as the watcher" "old-pull-requests.py check <n> && bash ~/.claude/hooks/lib/merge-when-ready.sh <n>" "$skill"
lacks "skill: no row is closed by a command" "old-pull-requests.py close" "$skill"
has "skill: a pull request is closed only on Dan's pick" "Never close a pull request without his pick" "$skill"
has "skill: the answer that closes is the one the scope modes mod records as his" "Close it unmerged" "$skill"
has "skill: the question names the pull request as one" "pull request <n>" "$skill"
has "skill: an ask row is a question to Dan, never merged without his answer" "Never merge an ask row without his answer" "$skill"
has "skill: the one old pull request to ask about is the helper's choice" "python3 ~/.claude/skills/next-issue/old-pull-requests.py offer" "$skill"
has "skill: old pull requests take one question of a picker, so the issues always have theirs" "At most one old pull request is put to Dan in a picker" "$skill"
lacks "skill: the ask rows no longer go ahead of the issues" "The ask rows of section 3 come first" "$skill"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
