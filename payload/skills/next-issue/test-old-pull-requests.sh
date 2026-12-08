#!/usr/bin/env bash
# Tests for old-pull-requests.py, which picks up the open pull requests a session left behind
# (claude-config#4691, building on #3614).
#
# A pull request of Dan's open more than 2 days has outlived the session that opened it. The helper
# lists them in the session's repository, each sorted into merge (it changes no safety control),
# ask (Dan signs off), or close (its issue is closed); `check` answers whether one may be merged
# now; `close` closes one whose issue is closed, with a comment naming what replaced it; and
# `count` counts them per repository for the scheduled count, writing the alert it raises.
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

# A fresh fake GitHub: Dan's two accounts, and nothing else.
reset(){ rm -rf "$G"; mkdir -p "$G"; printf '["dan-a","dan-b"]\n' > "$G/accounts.json"; }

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
  OLD_PRS_GH="$SCRATCH/gh-run" FAKE_GH_DIR="$G" python3 "$HELPER" "$@" > "$SCRATCH/out" 2> "$SCRATCH/err"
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
has "list: the count line says how many of each" "OLD PRS 3 of 6 open pull requests here are Dan's and older than 2 days: 3 to merge, 0 to ask Dan about, 0 to close" "$out"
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
has "merge: tests and notes only, whatever words the tests use" "OLD PR #22 " "$(row 22)"
has "merge: tests and notes only is merge" "] merge: " "$(row 22)"
has "ask: code under a hooks folder can refuse, allow or hold" "] ask: it changes payload/hooks/thing.sh, code a hook runs" "$(row 23)"
has "ask: an allowlist file" "] ask: it changes .secret-allowlist, " "$(row 24)"
has "ask: a changed line about an exemption" "] ask: a changed line in src/Billing.swift mentions" "$(row 25)"
has "merge: plain code whose changed lines name no control" "] merge: " "$(row 26)"
has "ask: a draft is put to Dan" "] ask: it is a draft" "$(row 27)"
has "ask: a description holding it for sign off" "] ask: its description says it waits on Dan's sign off" "$(row 28)"
has "close: its issue closed and another pull request merged for it" "] close: issue #2901 is closed and pull request #44 merged for it" "$(row 29)"
has "close: its issue closed as not planned" "] close: issue #3001 was closed as not planned" "$(row 30)"
has "ask: more files than GitHub lists cannot all be read" "] ask: it changes 140 files and only 1 could be read" "$(row 31)"
has "ask: a deleted test" "] ask: it deletes the test tests/test-old.sh" "$(row 32)"
has "ask: a removed line recording Dan's decision" "] ask: it removes a recorded decision from src/Notes.swift" "$(row 33)"
has "ask: a guard's rules" "] ask: it changes payload/mods/some-guard/hooks/rules.ts" "$(row 34)"
has "ask: a diff that could not be read is never read as safe" "] ask: its changes could not be read" "$(row 35)"
has "ask: an issue that could not be read is never read as open" "] ask: issue #3601 could not be read" "$(row 36)"
has "merge: open issues by branch and by closing keyword leave it as it was" "] merge: " "$(row 37)"
has "ask: the rules every session follows" "] ask: it changes CLAUDE.md, " "$(row 38)"
has "buckets: the count line" "to merge, " "$out"
lacks "buckets: no diff is read for a pull request a path already sends to Dan" "pr diff 23" "$(calls)"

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

# ==== 6. close: only a close bucket pull request, once, with what replaced it ====
reset
prs prs.json '{"number":29,"headRefName":"fix/2901-thing"}' '{"number":21}'
plain_diff 29; plain_diff 21
issue 2901 CLOSED COMPLETED '[{"number":29},{"number":44}]'
printf '{"44":{"number":44,"state":"MERGED","mergedAt":"2026-12-04T10:00:00Z"}}\n' > "$G/others.json"
run close 21 --now "$NOW"
same "close: refuses a merge bucket pull request" 4 "$code"
lacks "close: and closes nothing" "pr close" "$(calls)"
run close 29 --now "$NOW"
same "close: closes a close bucket pull request" 0 "$code"
has "close: with a comment naming what replaced it" "Closing: issue #2901 is closed and pull request #44 merged for it." "$(grep '^pr close 29' "$G/calls")"
test -f "$G/closed-29" && check "close: it is closed" ok || check "close: it is closed" "no close"
has "close: says it confirmed the close" "CLOSED #29" "$out"
run close 29 --now "$NOW"
same "close: run again, it is already closed" 0 "$code"
lacks "close: run again, it comments nothing" "pr close" "$(calls)"
rm -f "$G/closed-29"
run close 29 --now "$NOW"
same "close: the comment already there (another Mac commented first)" 0 "$code"
same "close: closes without a second comment" "pr close 29" "$(grep '^pr close' "$G/calls")"
reset
prs prs.json '{"number":29,"headRefName":"fix/2901-thing"}'; plain_diff 29
issue 2901 CLOSED COMPLETED '[{"number":29}]'
touch "$G/close-29.fail"
run close 29 --now "$NOW"
same "close: a close that fails exits 2" 2 "$code"
has "close: a close with no other pull request says the issue was closed without it" "issue #2901 was closed as completed without this pull request" "$(grep '^pr close 29' "$G/calls")"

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

# ==== 8. the skill runs it, and merges only what check passes ====
skill="$(cat "$SKILL")"
has "skill: runs the helper before ranking" "python3 ~/.claude/skills/next-issue/old-pull-requests.py list" "$skill"
has "skill: merges only through check, in the same command as the watcher" "old-pull-requests.py check <n> && bash ~/.claude/hooks/lib/merge-when-ready.sh <n>" "$skill"
has "skill: closes only through the helper" "old-pull-requests.py close <n>" "$skill"
has "skill: an ask row is a question to Dan, never merged without his answer" "Never merge an ask row without his answer" "$skill"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
