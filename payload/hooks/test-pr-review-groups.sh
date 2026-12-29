#!/usr/bin/env bash
# send-gate: scans hooks/lib/ai-review-run.py hooks/lib/ar-review-diff.sh hooks/lib/review-answered.py
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/pr-review-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/pr-review-harness.sh is missing, so there is no reviewer to stand in for claude and no repository to review. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

prv_later_state

reset_state
G checkout -q -b feat/groups main
for n in 1 2 3 4; do seq 1 120 | sed "s/^/func g${n}_/; s/\$/() {}/" > "$REPO/G$n.swift"; done
G add G1.swift G2.swift G3.swift G4.swift
G commit -q -m "four files"
GRP_SHA="$(G rev-parse HEAD)"
GRP_BASE="$(G rev-parse main)"
G checkout -q feat/sync
GCAP=6000
GF1='G1.swift:3: the first group finding (L1). Should be: x. [severity: major]'
GF2='G4.swift:5: the second group finding (L2). Should be: y. [severity: major]'
grp_parts(){ printf '%s/parts/%s-pr-%s.%s' "$AI_REVIEW_STATE_DIR" "$KEY" "$1" "${2:-t1}"; }
grp_runs(){ ls -d "$AI_REVIEW_STATE_DIR/parts/$KEY-pr-$1".* 2>/dev/null | grep -c . || true; }
rm -rf "$AI_REVIEW_STATE_DIR/warm"
out="$(PR_REVIEW_MAX_BYTES=$GCAP FAKE_GROUP_1_OUT="$GF1" FAKE_GROUP_2_OUT="$GF2" prr start --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"
check "#601 a branch over the cap that splits is reviewed, not refused" "started" "$out"
check "#601 in groups of files, said with how many" "in 2 groups" "$out"
check_not "#601 and is not called too large" "too large" "$out"
wait_final "$GRP_SHA" || bad "#601 the grouped review finished: $out"
F="$(final_of "$GRP_SHA")"
check_eq "#601 one reviewer per group, the same runner each time" "2" "$(calls)"
check_eq "#601 every group returned, so the branch review is ok" "ok" "$(meta "$F" status)"
check_eq "#601 its findings are every group's together" "2" "$(meta "$F" findings)"
check_eq "#601 it records how many groups read it" "2" "$(meta "$F" groups)"
gst="$(meta "$F" group_starts)"
check_eq "#1619 exactly one group went first" "1" "$(grep -o ' first' <<< "$gst" | grep -c .)"
if [[ "$gst" =~ ^[12]\ (first|followed|warm)\ after\ [0-9]+s,\ [12]\ (first|followed|warm)\ after\ [0-9]+s$ ]]; then ok
else bad "#1619 and the other followed it, each with its wait recorded (group_starts=$gst)"; fi
g1="$(cat "$FAKE_LOG/stdin.g1" 2>/dev/null)"; g2="$(cat "$FAKE_LOG/stdin.g2" 2>/dev/null)"
check "#601 group 1 reads its own files" "+func g1_1() {}" "$g1"
check_not "#601 and not another group's" "+func g3_1() {}" "$g1"
check "#601 group 2 reads its own files" "+func g4_1() {}" "$g2"
check_not "#601 and not another group's" "+func g1_1() {}" "$g2"
check "#601 every group is given the complete file list, saying where the rest are read" $'G3.swift\t(changed, reviewed in another group' "$g1"
check "#601 and is told it is one group of the branch" "THIS REVIEW IS GROUP 2 OF 2" "$g2"
check_not "#601 a group never carries another group's full text" "FULL FILE at ${GRP_SHA:0:7}: G3.swift" "$g1"
for g in 1 2; do
  [ "$(wc -c < "$FAKE_LOG/stdin.g$g")" -le "$GCAP" ] && ok || bad "#601 group $g fits under the cap ($(wc -c < "$FAKE_LOG/stdin.g$g") bytes)"
done
check_eq "#601 the groups' own files are removed once the branch's review is written" "0" "$(grp_runs "$GRP_SHA")"
check_eq "#601 the outcome ledger counts the branch once, not once per group" "1" "$(grep -c "$GRP_SHA" "$AI_REVIEW_STATE_DIR/pr-reviews.tsv" 2>/dev/null)"
check "#601 the lessons each group cited reach the citation ledger" "L2" "$(cat "$AI_REVIEW_STATE_DIR/citations.tsv" 2>/dev/null)"
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 findings from the groups refuse until read" "1" "$rc"
check "#601 the refusal carries group 1's finding" "the first group finding" "$out"
check "#601 and group 2's" "the second group finding" "$out"
check "#601 each under its own group" "Group 2 of 2" "$out"
gk="$(key_in "$out")"
[ -n "$gk" ] && ok || bad "#601 one read key covers every group's findings: $out"
out="$(PR_REVIEW_READ="$gk" PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 and that one key allows the merge" "0" "$rc"

reset_state
out="$(PR_REVIEW_MAX_BYTES=$GCAP FAKE_GROUP_2_SLEEP=4 FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 a grouped review still running refuses as still to come" "3" "$rc"
check "#601 and says how many of its groups have returned" "of 2 groups" "$out"
wait_final "$GRP_SHA" || bad "#601 the slow grouped review finished"
check_eq "#601 two clean groups make a clean branch" "0" "$(meta "$(final_of "$GRP_SHA")" findings)"

reset_state
PR_REVIEW_DEADLINE_SECONDS=2 PR_REVIEW_MAX_BYTES=$GCAP FAKE_GROUP_1_OUT="$GF1" FAKE_GROUP_2_SLEEP=8 prr start --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE" >/dev/null
wait_final "$GRP_SHA" || bad "#601 the review with a slow group finished"
check_eq "#601 a group past its deadline makes the branch's review a timeout" "timeout" "$(meta "$(final_of "$GRP_SHA")" status)"
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 which refuses the merge" "1" "$rc"
check "#601 naming the group that did not finish" "Group 2 of 2" "$out"

reset_state
PR_REVIEW_MAX_BYTES=$GCAP FAKE_GROUP_1_OUT='I could not review this.' FAKE_GROUP_2_OUT="$GF2" prr start --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE" >/dev/null
wait_final "$GRP_SHA" || bad "#601 the review with an unparsed group finished"
check_eq "#601 an unparsed group makes the branch's review unparsed" "unparsed" "$(meta "$(final_of "$GRP_SHA")" status)"
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 and refuses the merge" "1" "$rc"
check "#601 naming that group" "Group 1 of 2" "$out"

reset_state
out="$(PR_REVIEW_MAX_BYTES=$GCAP PR_REVIEW_MAX_GROUPS=1 prr start --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"
check "#601 a branch needing more groups than PR_REVIEW_MAX_GROUPS is still too large" "too large" "$out"
check "#601 saying how many groups it would need" "2 groups" "$(cat "$(final_of "$GRP_SHA")")"

reset_state
GP="$(grp_parts "$GRP_SHA")"; mkdir -p "$GP"
now="$(date +%s)"
printf 'repo=repo\nbranch=feat/groups\nsha=%s\nstarted=%s\nmodel=sonnet\ndeadline=600\nkind=pr\nbase=%s\ndir=%s\ngroups=2\nrun=t1\n' "$GRP_SHA" "$now" "$GRP_BASE" "$REPO" > "$(final_of "$GRP_SHA").pending"
for g in 1 2; do
  printf 'repo=repo\nbranch=feat/groups\nsha=%s\nstarted=%s\nfinished=%s\nstatus=ok\nmodel=sonnet\ndeadline=600\nkind=pr\nbase=%s\nfindings=0\n\nNo issues found.\n' "$GRP_SHA" "$now" "$now" "$GRP_BASE" > "$GP/$KEY-pr-$GRP_SHA-g$g.txt"
done
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 every group finished: the check writes the branch's review and allows" "0" "$rc"
check_eq "#601 as ok" "ok" "$(meta "$(final_of "$GRP_SHA")" status)"
check_eq "#2236 and the review written from its groups names the repository" "repo" "$(meta "$(final_of "$GRP_SHA")" repository)"
reset_state
GP="$(grp_parts "$GRP_SHA")"; mkdir -p "$GP"
printf 'repo=repo\nbranch=feat/groups\nsha=%s\nstarted=1\nmodel=sonnet\ndeadline=1\nkind=pr\nbase=%s\ndir=%s\ngroups=2\nrun=t1\n' "$GRP_SHA" "$GRP_BASE" "$REPO" > "$(final_of "$GRP_SHA").pending"
printf 'repo=repo\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nfindings=0\n\nNo issues found.\n' "$GRP_SHA" > "$GP/$KEY-pr-$GRP_SHA-g1.txt"
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 a group that never finished leaves the branch unreviewed" "1" "$rc"
check "#601 as abandoned" "never finished" "$out"
check "#601 naming the group" "group 2" "$(cat "$(final_of "$GRP_SHA")")"
check "#601 and the refusal itself names it" "no answer from group 2" "$out"
[ ! -e "$GP" ] && ok || bad "#601 an abandoned grouped review's files are removed"
reset_state
OLD="$(grp_parts "$GRP_SHA" old)"; mkdir -p "$OLD"
for g in 1 2; do
  printf 'repo=repo\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nfindings=1\n\nG1.swift:1: a stale finding (L1). Should be: x.\n' "$GRP_SHA" > "$OLD/$KEY-pr-$GRP_SHA-g$g.txt"
done
NEW="$(grp_parts "$GRP_SHA" t1)"; mkdir -p "$NEW"
printf 'repo=repo\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nfindings=0\n\nNo issues found.\n' "$GRP_SHA" > "$NEW/$KEY-pr-$GRP_SHA-g1.txt"
printf 'repo=repo\nbranch=feat/groups\nsha=%s\nstarted=%s\nmodel=sonnet\ndeadline=600\nkind=pr\nbase=%s\ndir=%s\ngroups=2\nrun=t1\n' "$GRP_SHA" "$(date +%s)" "$GRP_BASE" "$REPO" > "$(final_of "$GRP_SHA").pending"
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 an earlier run's answers do not count for this run" "3" "$rc"
check "#601 which has 1 of its 2 groups back" "1 of 2 groups returned" "$out"
PR_REVIEW_MAX_BYTES=$GCAP FAKE_CLAUDE_OUT='No issues found.' prr restart --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE" >/dev/null
check_eq "#601 a restart removes every earlier run's groups" "0" "$(ls -d "$OLD" "$NEW" 2>/dev/null | grep -c . || true)"
wait_final "$GRP_SHA" || bad "#601 the restarted review finished"
check_eq "#601 and the restarted review is its own" "0" "$(meta "$(final_of "$GRP_SHA")" findings)"
reset_state
GP="$(grp_parts "$GRP_SHA")"; mkdir -p "$GP/.writing"
printf 'repo=repo\nbranch=feat/groups\nsha=%s\nstarted=1\nmodel=sonnet\ndeadline=1\nkind=pr\nbase=%s\ndir=%s\ngroups=2\nrun=t1\n' "$GRP_SHA" "$GRP_BASE" "$REPO" > "$(final_of "$GRP_SHA").pending"
for g in 1 2; do
  printf 'repo=repo\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nfindings=0\n\nNo issues found.\n' "$GRP_SHA" > "$GP/$KEY-pr-$GRP_SHA-g$g.txt"
done
out="$(PR_REVIEW_MAX_BYTES=$GCAP prr check --dir "$REPO" --sha "$GRP_SHA" --base-ref "$GRP_BASE")"; rc=$?
check_eq "#601 every group answered, though a dead writer left its lock: the review is written and allows" "0" "$rc"
check_eq "#601 as ok, not abandoned" "ok" "$(meta "$(final_of "$GRP_SHA")" status)"
reset_state
GP="$(grp_parts "$GRP_SHA")"; mkdir -p "$GP"
printf 'repo=repo\nbranch=feat/groups\nsha=%s\nstarted=1\nmodel=sonnet\ndeadline=1\nkind=pr\nbase=%s\ndir=%s\ngroups=2\nrun=t1\n' "$GRP_SHA" "$GRP_BASE" "$REPO" > "$(final_of "$GRP_SHA").pending"
for g in 1 2; do
  printf 'repo=repo\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nfindings=0\n\nNo issues found.\n' "$GRP_SHA" > "$GP/$KEY-pr-$GRP_SHA-g$g.txt"
done
printf '{"session_id":"gn1","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
check_eq "#601 the nudge has a review in groups whose groups all answered written up from them" "ok" "$(meta "$(final_of "$GRP_SHA")" status)"
check_eq "#601 labelled with the pull request's own branch its pending marker records, never the checkout's" "feat/groups" "$(meta "$(final_of "$GRP_SHA")" branch)"
[ ! -e "$(final_of "$GRP_SHA").pending" ] && ok || bad "#601 and its pending marker is gone"
reset_state
GP="$(grp_parts "$GRP_SHA")"; mkdir -p "$GP"
printf 'repo=repo\nbranch=feat/groups\nsha=%s\nstarted=1\nmodel=sonnet\ndeadline=1\nkind=pr\nbase=%s\ndir=%s\ngroups=2\nrun=t1\n' "$GRP_SHA" "$GRP_BASE" "$REPO" > "$(final_of "$GRP_SHA").pending"
printf 'repo=repo\nsha=%s\nstarted=1\nfinished=2\nstatus=ok\nkind=pr\nfindings=0\n\nNo issues found.\n' "$GRP_SHA" > "$GP/$KEY-pr-$GRP_SHA-g1.txt"
printf '{"session_id":"gn2","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" >/dev/null 2>&1
check_eq "#601 one whose group never answered is recorded abandoned" "abandoned" "$(meta "$(final_of "$GRP_SHA")" status)"
check "#601 naming that group" "no answer from group 2" "$(cat "$(final_of "$GRP_SHA")" 2>/dev/null)"
[ ! -e "$(final_of "$GRP_SHA").pending" ] && ok || bad "#601 and its pending marker is gone too"
reset_state
mkdir -p "$AI_REVIEW_STATE_DIR/parts/old-pr-dead"; touch -t 202601010000 "$AI_REVIEW_STATE_DIR/parts/old-pr-dead"
mkdir -p "$AI_REVIEW_STATE_DIR/parts/new-pr-live"
FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
wait_final "$HEAD_SHA" || bad "#601 the review beside the sweep finished"
[ ! -e "$AI_REVIEW_STATE_DIR/parts/old-pr-dead" ] && ok || bad "#601 a stale group folder is swept"
[ -e "$AI_REVIEW_STATE_DIR/parts/new-pr-live" ] && ok || bad "#601 and a recent one is left alone"

b64run(){ awk -v n="$1" 'BEGIN { a = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"; for (i = 0; i < n; i++) printf "%s", substr(a, i % 64 + 1, 1) }'; }
B64_SLICE="$(b64run 128)"
SHORT_RUN="$(printf 'QUJD%.0s' $(seq 1 50))"
reset_state
G checkout -q -b feat/embedded main
mkdir -p "$REPO/docs"
{
  printf '<img src="data:image/png;base64,%s">\n' "$(b64run 20000)"
  printf '<script>function pageCode() { return 1 }</script>\n'
  printf 'const blob = "%s";\n' "$(b64run 1500)"
  printf '<link href="data:font/woff2;base64,bm90IGEgZm9udA==">\n'
  printf 'const id = "%s";\n' "$SHORT_RUN"
} > "$REPO/docs/page.html"
G add docs/page.html
G commit -q -m "a page with embedded image data"
EMB_SHA="$(G rev-parse HEAD)"; EMB_BASE="$(G rev-parse main)"
G checkout -q feat/sync
ECAP=6000
out="$(PR_REVIEW_MAX_BYTES=$ECAP FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$EMB_SHA" --base-ref "$EMB_BASE")"
check "#2307 a branch over the cap only because of embedded base64 is reviewed" "started" "$out"
check_not "#2307 and is not refused as too large" "too large" "$out"
check_not "#2307 nor split into groups: what is left fits one review" "groups of files" "$out"
check "#2307 the start line names each run left out, with its file, line and size" "docs/page.html line 1 (19.5 KB)" "$out"
check "#2307 the plain long run too" "docs/page.html line 3 (1.4 KB)" "$out"
check "#2307 saying what was left out" "embedded base64" "$out"
wait_final "$EMB_SHA" || bad "#2307 the branch with its base64 left out was reviewed: $out"
stdin="$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
check "#2307 the code around the data is read" "+<script>function pageCode() { return 1 }</script>" "$stdin"
check "#2307 a data URI keeps its type and loses only its payload, named by file, line and size" '+<img src="data:image/png;base64,[base64 left out of this review: 19.5 KB, docs/page.html line 1]">' "$stdin"
check "#2307 an unbroken run of 1,000 or more is replaced the same way" '+const blob = "[base64 left out of this review: 1.4 KB, docs/page.html line 3]";' "$stdin"
check_not "#2307 no run of the data is read anywhere, the full file text included" "$B64_SLICE" "$stdin"
check "#2307 a short data URI (a test fixture's few bytes) is still read" "bm90IGEgZm9udA==" "$stdin"
check "#2307 and a 200 character run, under the minimum, is read" "$SHORT_RUN" "$stdin"
check "#2307 the file's full text is still added, with its data left out" "FULL FILE at ${EMB_SHA:0:7}: docs/page.html" "$stdin"
[ "$(wc -c < "$FAKE_LOG/stdin")" -le "$ECAP" ] && ok || bad "#2307 the review input fits under the cap ($(wc -c < "$FAKE_LOG/stdin") bytes)"
out="$(PR_REVIEW_MAX_BYTES=$ECAP prr check --dir "$REPO" --sha "$EMB_SHA" --base-ref "$EMB_BASE")"; rc=$?
check_eq "#2307 the clean review allows the merge" "0" "$rc"
check "#2307 and the verdict names what it did not read" "docs/page.html line 1 (19.5 KB)" "$out"
reset_state
out="$(FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$EMB_SHA" --base-ref "$EMB_BASE")"
wait_final "$EMB_SHA" || bad "#2307 the review under the cap finished: $out"
check_not "#2307 under the cap no run is read either" "$B64_SLICE" "$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
check "#2307 and the start line still names it" "docs/page.html line 1 (19.5 KB)" "$out"

EMB_LOG="$WORKDIR/embedded.log"; rm -f "$EMB_LOG"
filt="$(printf '%s\n' 'diff --git a/x.txt b/x.txt' '--- a/x.txt' '+++ b/x.txt' '@@ -5,3 +5,3 @@ head' ' keep' "-$(b64run 1200)" "--- a/not-a-header $(b64run 1100)" '+++ b/also-content' "+$(b64run 1300)" \
  | AR_EMBEDDED_LOG="$EMB_LOG" bash -c '. "$1"; ar_elide_embedded' _ "$DIR/lib/ar-review-diff.sh")"
check "#2307 a removed run is named by its line in the base" "-[base64 left out of this review: 1.1 KB, x.txt line 6 of the base]" "$filt"
check "#2307 a removed line that looks like a header is still content" "--- a/not-a-header [base64 left out of this review: 1.0 KB, x.txt line 7 of the base]" "$filt"
check "#2307 an added run is named by its line in the head" "+[base64 left out of this review: 1.2 KB, x.txt line 7]" "$filt"
check "#2307 the file's own header is untouched" $'--- a/x.txt\n+++ b/x.txt\n@@ -5,3 +5,3 @@ head\n keep' "$filt"
check_eq "#2307 every replacement is recorded for the start line and the verdict" "3" "$(grep -c . "$EMB_LOG" 2>/dev/null)"

FREPO="$WORKDIR/fullfail"; rm -rf "$FREPO"; git init -q "$FREPO"
git -C "$FREPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m base
printf 'small\n' > "$FREPO/a.txt"; git -C "$FREPO" add a.txt
git -C "$FREPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m add
ffok="$(cd "$FREPO" && bash -c '. "$1"; ar_append_full_files "$2" HEAD~1 HEAD 100000' _ "$DIR/lib/ar-review-diff.sh" "$WORKDIR/ff-ok.txt")"
check_eq "#2307 a full file that reads cleanly is counted as read" "1 0" "$ffok"
mkdir -p "$WORKDIR/noshowgit"
printf '%s\n' '#!/bin/sh' '[ "$1" = show ] && exit 128' "exec '$(command -v git)' \"\$@\"" > "$WORKDIR/noshowgit/git"
chmod +x "$WORKDIR/noshowgit/git"
ffout="$(cd "$FREPO" && PATH="$WORKDIR/noshowgit:$PATH" bash -c '. "$1"; ar_append_full_files "$2" HEAD~1 HEAD 100000' _ "$DIR/lib/ar-review-diff.sh" "$WORKDIR/ff-fail.txt")"
check_eq "#2307 a full file git could not show is left out and named, never counted as read" "0 1 a.txt" "$ffout"
ffout="$(cd "$FREPO" && bash -c 'out="$2"; . "$1"; ar_elide_embedded(){ cat >/dev/null; return 1; }; ar_append_full_files "$out" HEAD~1 HEAD 100000' _ "$DIR/lib/ar-review-diff.sh" "$WORKDIR/ff-fail2.txt")"
check_eq "#2307 and so is one the filter failed on" "0 1 a.txt" "$ffout"

reset_state
G checkout -q -b feat/parts main
seq 1 400 | sed 's/^/func p_/; s/$/() {}/' > "$REPO/Big.swift"
printf 'func small() {}\n' > "$REPO/Small.swift"
G add Big.swift Small.swift
G commit -q -m "one file too large for a group"
PRT_SHA="$(G rev-parse HEAD)"; PRT_BASE="$(G rev-parse main)"
G checkout -q feat/sync
PCAP=4000
out="$(PR_REVIEW_MAX_BYTES=$PCAP FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$PRT_SHA" --base-ref "$PRT_BASE")"
check "#2307 a branch with one file over what a group holds is reviewed, not refused" "started" "$out"
check_not "#2307 and is not called too large" "too large" "$out"
wait_final "$PRT_SHA" || bad "#2307 the review in parts finished: $out"
F="$(final_of "$PRT_SHA")"
pn="$(meta "$F" groups)"; case "$pn" in ''|*[!0-9]*) pn=0 ;; esac
[ "$pn" -ge 3 ] && ok || bad "#2307 the big file is read in at least two parts beside the small file's group (groups=$pn)"
check_eq "#2307 every part returned, so the branch review is ok" "ok" "$(meta "$F" status)"
check_eq "#2307 one reviewer per part and group" "$pn" "$(calls)"
q=$((pn - 1))
check_eq "#2307 every line of the big file is read" "400" "$(cat "$FAKE_LOG"/stdin.g* 2>/dev/null | grep '^+func p_[0-9]*() {}$' | sort -u | grep -c .)"
check_eq "#2307 and read once, never in two parts" "400" "$(cat "$FAKE_LOG"/stdin.g* 2>/dev/null | grep -c '^+func p_[0-9]*() {}$')"
check "#2307 the first part starts at the file's first line" "+func p_1() {}" "$(cat "$FAKE_LOG/stdin.g1" 2>/dev/null)"
check "#2307 the last part ends at its last" "+func p_400() {}" "$(cat "$FAKE_LOG/stdin.g$q" 2>/dev/null)"
check "#2307 a part's file list says which part is shown" $'Big.swift\t(changed, part 1 of '"$q" "$(cat "$FAKE_LOG/stdin.g1" 2>/dev/null)"
check "#2307 and the part is told the rest of the file is read elsewhere" "part 2 of $q of Big.swift" "$(cat "$FAKE_LOG/stdin.g2" 2>/dev/null)"
check "#2307 still opening with the group it is" "THIS REVIEW IS GROUP 2 OF $pn" "$(cat "$FAKE_LOG/stdin.g2" 2>/dev/null)"
hdr="$(grep -m1 '^@@ ' "$FAKE_LOG/stdin.g2" 2>/dev/null)"
if [[ "$hdr" =~ ^@@\ -0,0\ \+([0-9]+),([0-9]+)\ @@ ]] && [ "${BASH_REMATCH[1]}" -gt 1 ]; then ok
else bad "#2307 a later part's hunk header gives the lines it really holds ($hdr)"; fi
check "#2307 the small file is read in a group of its own" "+func small() {}" "$(cat "$FAKE_LOG/stdin.g$pn" 2>/dev/null)"
for g in $(seq 1 "$pn"); do
  [ "$(wc -c < "$FAKE_LOG/stdin.g$g")" -le "$PCAP" ] && ok || bad "#2307 group $g fits under the cap ($(wc -c < "$FAKE_LOG/stdin.g$g") bytes)"
done
check "#2307 the branch's review names each part" "(part 1 of $q)" "$(cat "$F" 2>/dev/null)"
out="$(PR_REVIEW_MAX_BYTES=$PCAP prr check --dir "$REPO" --sha "$PRT_SHA" --base-ref "$PRT_BASE")"; rc=$?
check_eq "#2307 every part clean allows the merge" "0" "$rc"
reset_state
PR_REVIEW_MAX_BYTES=$PCAP FAKE_GROUP_2_OUT='I could not review this.' FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$PRT_SHA" --base-ref "$PRT_BASE" >/dev/null
wait_final "$PRT_SHA" || bad "#2307 the review with an unparsed part finished"
check_eq "#2307 an unparsed part makes the branch's review unparsed" "unparsed" "$(meta "$(final_of "$PRT_SHA")" status)"
out="$(PR_REVIEW_MAX_BYTES=$PCAP prr check --dir "$REPO" --sha "$PRT_SHA" --base-ref "$PRT_BASE")"; rc=$?
check_eq "#2307 and refuses the merge" "1" "$rc"
check "#2307 naming that part's group" "Group 2 of" "$out"
reset_state
out="$(PR_REVIEW_MAX_BYTES=$PCAP PR_REVIEW_MAX_GROUPS=2 prr start --dir "$REPO" --sha "$PRT_SHA" --base-ref "$PRT_BASE")"
check "#2307 parts past PR_REVIEW_MAX_GROUPS are still refused as too large" "too large" "$out"
check "#2307 saying how many groups, parts included, it would need" "groups, more than the 2 (PR_REVIEW_MAX_GROUPS)" "$(cat "$(final_of "$PRT_SHA")" 2>/dev/null)"
check_eq "#2307 and no reviewer ran" "0" "$(calls)"

reset_state
G checkout -q -b feat/longline main
printf 'let s = "%s"\n' "$(printf 'word %.0s' $(seq 1 1000))" > "$REPO/Long.swift"
G add Long.swift
G commit -q -m "one line too long for any part"
LNG_SHA="$(G rev-parse HEAD)"; LNG_BASE="$(G rev-parse main)"
G checkout -q feat/sync
out="$(PR_REVIEW_MAX_BYTES=$PCAP prr start --dir "$REPO" --sha "$LNG_SHA" --base-ref "$LNG_BASE")"
check "#2307 one line longer than a part is still refused as too large" "too large" "$out"
check "#2307 naming the file and the line" "Long.swift line 1" "$(cat "$(final_of "$LNG_SHA")" 2>/dev/null)"
check "#2307 and saying sizes are measured with embedded base64 already left out" "embedded base64" "$(cat "$(final_of "$LNG_SHA")" 2>/dev/null)"
check_eq "#2307 and no reviewer ran" "0" "$(calls)"

prv_result
