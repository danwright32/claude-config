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

reset_state
prv_push_fix

printf '{"number":7,"state":"OPEN","headRefOid":"%s","baseRefName":"main"}\n' "$PUSHED_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_create "git push" 0)"
check "a push to a branch with an open PR starts its review" "started" "$out"
wait_final "$PUSHED_SHA" && ok || bad "the pushed head was reviewed"
check_eq "and it is the pushed head that was reviewed" "$PUSHED_SHA" "$(meta "$(final_of "$PUSHED_SHA")" sha)"
out="$(fire_create "git push" 0)"
check "a second push of the same head starts nothing new" "already" "$out"
reset_state
out="$(fire_create "git push" 1)"
check_eq "a failed push starts nothing" "0" "$(calls)"
printf '{"number":7,"state":"MERGED","headRefOid":"%s","baseRefName":"main"}\n' "$PUSHED_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_create "git push" 0)"
check_eq "a push to a branch whose PR is merged starts nothing" "0" "$(calls)"
rm -f "$FAKE_LOG/pr-view.json"
out="$(fire_create "git push" 0)"
check_eq "a push to a branch with no PR starts nothing" "0" "$(calls)"
check_eq "and says nothing, since most pushes have no PR yet" "" "$out"

OTHER_1062="$WORKDIR/other-1062"; git init -q "$OTHER_1062"
reset_state
printf '{"number":7,"state":"OPEN","headRefOid":"%s","baseRefName":"main"}\n' "$PUSHED_SHA" > "$FAKE_LOG/pr-view.json"
out="$(fire_create "cd $OTHER_1062 && git push; cd $REPO && git push" 0)"
check "a push in two repositories starts the review where a pull request is open" "started" "$out"
check_not "and never says it could not tell which repository" "could not tell" "$out"
wait_final "$PUSHED_SHA" && ok || bad "the second repository's pushed head was reviewed"
reset_state
out="$(fire_create "cd $OTHER_1062 && gh pr create --fill; cd $REPO && gh pr create --fill" 0)"
check "a creation in two repositories starts the review of the one with a branch" "started" "$out"
check_not "and never says it could not tell which repository" "could not tell" "$out"
wait_final "$PUSHED_SHA" && ok || bad "the second repository's branch was reviewed"
rm -f "$FAKE_LOG/pr-view.json"

reset_state
G checkout -q -b feat/gen main
printf 'App.pbxproj merge=overture-generated\nvendor.txt linguist-generated\nCHANGES.md merge=union\n' > "$REPO/.gitattributes"
seq 1 200 | sed 's/^/genline /' > "$REPO/App.pbxproj"
seq 1 200 | sed 's/^/vendline /' > "$REPO/vendor.txt"
seq 1 200 | sed 's/^/handline /' > "$REPO/Hand.swift"
seq 1 200 | sed 's/^/changeline /' > "$REPO/CHANGES.md"
G add .gitattributes App.pbxproj vendor.txt Hand.swift CHANGES.md
G commit -q -m "gen base"
GEN_BASE="$(G rev-parse HEAD)"
G push -q origin feat/gen 2>/dev/null
sed -i.bak 's/^genline 100$/genline 100 CHANGED/' "$REPO/App.pbxproj"
sed -i.bak 's/^vendline 100$/vendline 100 CHANGED/' "$REPO/vendor.txt"
sed -i.bak 's/^handline 100$/handline 100 CHANGED/' "$REPO/Hand.swift"
sed -i.bak 's/^changeline 100$/changeline 100 CHANGED/' "$REPO/CHANGES.md"
rm -f "$REPO"/*.bak
G commit -q -am "gen change"
GEN_SHA="$(G rev-parse HEAD)"
G checkout -q feat/sync
out="$(prr start --dir "$REPO" --sha "$GEN_SHA" --base-ref "$GEN_BASE")"
wait_final "$GEN_SHA" && ok || bad "the branch with generated files was reviewed: $out"
stdin="$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
check "the generated file's change is in the diff" "+genline 100 CHANGED" "$stdin"
check_not "but none of its context lines are" " genline 95" "$stdin"
check "a linguist-generated file's change is in the diff" "+vendline 100 CHANGED" "$stdin"
check_not "but none of its context lines are" " vendline 95" "$stdin"
check "a hand written file keeps its twenty lines of context" " handline 95" "$stdin"
check "and a union merged file is hand written, so it keeps its context too" " changeline 95" "$stdin"
check_not "the generated file's full text is not appended" "FULL FILE at ${GEN_SHA:0:7}: App.pbxproj" "$stdin"
check "while a hand written file's still is" "FULL FILE at ${GEN_SHA:0:7}: Hand.swift" "$stdin"
check "and the review says which files were treated as generated" "GENERATED" "$stdin"
check "naming them" "App.pbxproj" "$(printf '%s\n' "$stdin" | grep GENERATED)"
QREPO="$WORKDIR/quoted"; git init -q "$QREPO"
QG(){ git -C "$QREPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
QNAME="$(printf 'caf\303\251.gen')"
printf '*.gen linguist-generated\n' > "$QREPO/.gitattributes"; printf 'a\n' > "$QREPO/$QNAME"
QG add -A; QG commit -q -m base; QB="$(QG rev-parse HEAD)"
printf 'b\n' > "$QREPO/$QNAME"; QG commit -q -am change; QH="$(QG rev-parse HEAD)"
qgen="$(cd "$QREPO" && bash -c '. "$1"; ar_generated_paths "$2" "$3"' _ "$DIR/lib/ar-review-diff.sh" "$QB" "$QH")"
check_eq "#591 a generated file with a non-ASCII name is found by its real name" "$QNAME" "$qgen"
REAL_GIT="$(command -v git)"
mkdir -p "$WORKDIR/oldgit"
printf '%s\n' '#!/bin/sh' \
  'case " $* " in *" --source "*) echo "error: unknown option source" >&2; exit 129 ;; esac' \
  "exec '$REAL_GIT' \"\$@\"" > "$WORKDIR/oldgit/git"
chmod +x "$WORKDIR/oldgit/git"
qold="$(cd "$QREPO" && PATH="$WORKDIR/oldgit:$PATH" bash -c '. "$1"; ar_generated_paths "$2" "$3"' _ "$DIR/lib/ar-review-diff.sh" "$QB" "$QH")"
check_eq "#591 and on a git with no check-attr --source, the working tree's attributes still find it" "$QNAME" "$qold"

reset_state
G checkout -q -b other/session-work
out="$(FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$HEAD_SHA" --base-ref origin/main)"
check_not "#852 a review of another head is not labelled with the branch this checkout is on" "other/session-work" "$out"
check "#852 with no branch named, it is labelled by its own commit" "whole branch repo ${HEAD_SHA:0:7} (" "$out"
wait_final "$HEAD_SHA" || bad "#852 the unnamed review finished"
check_eq "#852 and the review file records the commit, not the checkout's branch" "${HEAD_SHA:0:7}" "$(meta "$(final_of "$HEAD_SHA")" branch)"
reset_state
out="$(FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$HEAD_SHA" --base-ref origin/main --branch feat/sync)"
check "#852 a branch named by the caller is the label" "whole branch repo feat/sync (" "$out"
wait_final "$HEAD_SHA" || bad "#852 the named review finished"
reset_state
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/pr-head-name"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"
HOLD="$WORKDIR/hold-852"; rm -f "$HOLD"
out="$(FAKE_CLAUDE_HOLD="$HOLD" FAKE_CLAUDE_OUT='No issues found.' fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#852 the gate still refuses while the review it started runs" "2" "$rc"
check "#852 the gate labels the review with the pull request's own head branch" "feat/pr-head-name" "$out"
check_not "#852 never with the branch the merging checkout is on" "other/session-work" "$out"
: > "$HOLD"
wait_final "$HEAD_SHA" || bad "#852 the gate's review finished"
reset_state
printf '{"number":7,"headRefOid":"%s","baseRefName":"main","headRefName":"feat/pr-head-name"}\n' "$HEAD_SHA" > "$FAKE_LOG/pr-view.json"
printf '%s\n' '#!/bin/bash' 't0=$SECONDS' \
  'until [ -e "$PRR_TEST_FINAL" ] && [ ! -e "$PRR_TEST_FINAL.pending" ]; do [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ] || exit 0; sleep 0.1; done' \
  > "$WORKDIR/start-sleep-until-final"
chmod +x "$WORKDIR/start-sleep-until-final"
out="$(PRR_TEST_FINAL="$(final_of "$HEAD_SHA")" PR_REVIEW_START_SLEEP="$WORKDIR/start-sleep-until-final" FAKE_CLAUDE_OUT='No issues found.' fire_gate "gh pr merge 7 --squash")"; rc=$?
check_eq "#5410 a review the merge gate started that finished clean inside its wait lets the merge through" "0" "$rc"
check "#5410 and the gate says the review finished with 0 findings" "finished with 0 findings" "$out"
G checkout -q feat/sync
G branch -q -D other/session-work
reset_state
CUR_SHA="$(G rev-parse HEAD)"
out="$(FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --base-ref origin/main)"
check "#852 the checkout's branch labels a review of its own head" "whole branch repo feat/sync (" "$out"
wait_final "$CUR_SHA" || bad "#852 the own head review finished"

reset_state
prv_move_origin_main

OG checkout -q -b feat/fresh
printf 'fresh\n' > "$OTHER/Fresh.md"; OG add Fresh.md; OG commit -q -m fresh
OG push -q origin feat/fresh 2>/dev/null
FRESH="$(OG rev-parse HEAD)"
STALE_MAIN="$(G rev-parse origin/main)"
[ "$STALE_MAIN" != "$NEW_MAIN" ] && ok || bad "#852 fixture: this checkout's origin/main is stale"
out="$(FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$FRESH" --base-ref origin/main)"
check "#852 the diff starts at the base branch's real tip on origin" "${NEW_MAIN:0:7}..${FRESH:0:7}" "$out"
wait_final "$FRESH" || bad "#852 the fresh review finished"
check_eq "#852 and the review records that tip as its base" "$NEW_MAIN" "$(meta "$(final_of "$FRESH")" base)"
check_not "#852 the review never reads Moved.md, which main already holds" "Moved.md" "$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
reset_state
G update-ref refs/remotes/origin/main "$STALE_MAIN"
mv "$ORIGIN" "$ORIGIN.away"
out="$(FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$HEAD_SHA" --base-ref origin/main)"
mv "$ORIGIN.away" "$ORIGIN"
check "#852 an unreachable origin still starts the review" "started" "$out"
check "#852 and says the base came from this checkout's copy, which may be stale" "could not fetch origin/main" "$out"
wait_final "$HEAD_SHA" || bad "#852 the offline review finished: $out"

reset_state
G checkout -q -b feat/data main
mkdir -p "$REPO/payload/mods/mod-kit/hooks" "$REPO/scripts/fixtures"
seq 1 600 | sed 's/^/reader line /' > "$REPO/payload/mods/mod-kit/hooks/reader.ts"
printf 'export const drift = 1\n' > "$REPO/payload/mods/mod-kit/hooks/drift.ts"
G add payload/mods/mod-kit/hooks/reader.ts payload/mods/mod-kit/hooks/drift.ts
printf 'gen.txt linguist-generated\n' > "$REPO/.gitattributes"; G add .gitattributes
G commit -q -m "data base"
DATA_BASE="$(G rev-parse HEAD)"
mkdir -p "$REPO/payload/mods/demo/tests/mod-kit/hooks" "$REPO/payload/mods/other/tests/mod-kit/hooks"
cp "$REPO/payload/mods/mod-kit/hooks/reader.ts" "$REPO/payload/mods/demo/tests/mod-kit/hooks/reader.ts"
printf 'export const drift = 2  // drifted copy\n' > "$REPO/payload/mods/other/tests/mod-kit/hooks/drift.ts"
seq 1 600 | sed 's/^/bigdata /' > "$REPO/scripts/fixtures/big.json"
printf 'smalldata 1\n' > "$REPO/scripts/fixtures/small.json"
printf 'echo fixture helper code\n' > "$REPO/scripts/fixtures/helper.sh"
seq 1 600 | sed 's/^/genwritten /' > "$REPO/gen.txt"
printf 'func codeChange() {}\n' > "$REPO/Code.swift"
mkdir -p "$REPO/scripts/fixtures/many"
for n in 01 02 03 04 05 06 07 08 09 10 11 12; do seq 1 300 | sed "s/^/md$n /" > "$REPO/scripts/fixtures/many/f$n.json"; done
G add payload/mods/demo/tests/mod-kit/hooks/reader.ts payload/mods/other/tests/mod-kit/hooks/drift.ts \
  scripts/fixtures/big.json scripts/fixtures/small.json scripts/fixtures/helper.sh gen.txt Code.swift scripts/fixtures/many
G commit -q -m "data change"
DATA_SHA="$(G rev-parse HEAD)"
G checkout -q feat/sync
DCAP=6000

out="$(FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE")"
wait_final "$DATA_SHA" || bad "#583 the branch under the cap was reviewed: $out"
stdin="$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
check "#583 under the cap a fixture is still read" "+bigdata 600" "$stdin"
check "#583 under the cap a copy is still read" "b/payload/mods/demo/tests/mod-kit/hooks/reader.ts" "$stdin"
check_not "#583 and nothing is said to be left out" "left out of this review" "$out"

reset_state
out="$(PR_REVIEW_MAX_BYTES=$DCAP FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE")"
start_out="$out"
check "#583 a branch over the cap only because of data and copies is reviewed" "started" "$out"
check_not "#583 and is not refused as too large" "too large" "$out"
wait_final "$DATA_SHA" || bad "#583 the branch with data left out was reviewed: $out"
stdin="$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
check "#583 the code is read" "+func codeChange" "$stdin"
check "#583 code under a fixtures folder is read: only data is left out there" "+echo fixture helper code" "$stdin"
check "#583 a copy that DIFFERS from mod-kit's is read" "+export const drift = 2" "$stdin"
check "#583 a small fixture that fits beside the code is still read" "+smalldata 1" "$stdin"
check_not "#583 the large fixture is not in the diff" "+bigdata 1" "$stdin"
check_not "#583 the identical copy is not in the diff" "b/payload/mods/demo/tests/mod-kit/hooks/reader.ts" "$stdin"
check_not "#583 the generated file is not in the diff" "+genwritten 1" "$stdin"
check "#583 the reviewer's file list says which files were left out" $'scripts/fixtures/big.json\tleft out' "$stdin"
for f in scripts/fixtures/big.json payload/mods/demo/tests/mod-kit/hooks/reader.ts gen.txt; do
  check "#583 the start line names $f as left out" "$f" "$(printf '%s\n' "$out" | grep -i 'left out')"
done
check "#583 with the reason a copy needs no reading" "identical to payload/mods/mod-kit/hooks/reader.ts" "$out"
check "#583 and each one's size" "KB" "$(printf '%s\n' "$out" | grep -i 'left out')"
check_not "#583 the drifted copy is not called left out" "other/tests/mod-kit/hooks/drift.ts (" "$out"
check_not "#583 nor the helper code" "helper.sh (" "$out"
out="$(PR_REVIEW_MAX_BYTES=$DCAP prr check --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE")"; rc=$?
check_eq "#583 the clean review of the rest allows the merge" "0" "$rc"
check "#583 and the verdict names every file left out, so none is silently unreviewed" "scripts/fixtures/big.json" "$out"
check "#583 the copy too" "payload/mods/demo/tests/mod-kit/hooks/reader.ts" "$out"
check "#583 and the generated file" "gen.txt" "$out"
note="$(printf '%s\n' "$out" | grep 'Not read by this review')"
check "#583 the verdict says how many more were left out and where they are all listed" "more, all listed in $(final_of "$DATA_SHA").leftout" "$note"
named="$(printf '%s\n' "$note" | grep -o 'many/f[0-9]*\.json' | sort -u | wc -l | tr -d '[:space:]')"
[ "$named" -lt 12 ] && ok || bad "#583 the verdict does not name every one of the 12 small fixtures ($named named)"
check "#583 the largest are the ones named" "payload/mods/demo/tests/mod-kit/hooks/reader.ts" "$note"
[ "${#note}" -lt 2500 ] && ok || bad "#583 the left out note stays short (${#note} chars)"
check "#583 the start line is capped the same way" "more, all listed in" "$start_out"
nout="$(printf '{"session_id":"lo1","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"hi"}' "$REPO" | bash "$NUDGE" 2>/dev/null)"
check_eq "#583 the nudge says nothing of the review, left out files included" "" "$nout"
reset_state
PR_REVIEW_MAX_BYTES=$DCAP prr start --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE" >/dev/null
wait_final "$DATA_SHA" || bad "#583 the review with findings finished"
out="$(PR_REVIEW_MAX_BYTES=$DCAP prr check --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE")"; rc=$?
check_eq "#583 findings on the rest still refuse" "1" "$rc"
check "#583 and that refusal names what was left out" "scripts/fixtures/big.json" "$out"
reset_state
out="$(PR_REVIEW_MAX_BYTES=300 prr start --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE")"
out="$(PR_REVIEW_MAX_BYTES=300 prr check --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE")"; rc=$?
check_eq "#583 code over the cap with the data left out is still refused" "1" "$rc"
check "#583 as too large" "too large" "$out"
check "#583 saying how large the rest still was" "proven to need no reading still leaves" "$out"
check "#583 and naming, uncut, what it would have left out" "scripts/fixtures/big.json (fixture data" "$(printf '%s\n' "$out" | grep 'Would have been left out')"
check_not "#583 never saying a review left them out, since none ran" "Not read by this review" "$out"
check_eq "#583 and no reviewer ran" "0" "$(calls)"
cand="$(cd "$REPO" && bash -c '. "$1"; ar_left_out_candidates "$2" "$3"' _ "$DIR/lib/ar-review-diff.sh" "$DATA_BASE" "$DATA_SHA")"
check "#583 the identical copy is a candidate" "payload/mods/demo/tests/mod-kit/hooks/reader.ts" "$cand"
check_not "#583 the drifted copy is not" "drift.ts" "$cand"
check_not "#583 code under fixtures is not" "helper.sh" "$cand"
check_not "#583 hand written code is not" "Code.swift" "$cand"
MREPO="$WORKDIR/marked"; git init -q "$MREPO"
MG(){ git -C "$MREPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
printf 'old.gen linguist-generated\n' > "$MREPO/.gitattributes"; printf 'a\n' > "$MREPO/old.gen"; printf 'a\n' > "$MREPO/new.gen"
MG add .gitattributes old.gen new.gen; MG commit -q -m base; MB="$(MG rev-parse HEAD)"
printf 'old.gen linguist-generated\nnew.gen linguist-generated\n' > "$MREPO/.gitattributes"
printf 'b\n' > "$MREPO/old.gen"; printf 'b\n' > "$MREPO/new.gen"
MG commit -q -am change; MH="$(MG rev-parse HEAD)"
mcand="$(cd "$MREPO" && bash -c '. "$1"; ar_left_out_candidates "$2" "$3"' _ "$DIR/lib/ar-review-diff.sh" "$MB" "$MH")"
check "#583 a file the base already marked generated is a candidate" "old.gen" "$mcand"
check_not "#583 a file marked generated only by this branch is not" "new.gen" "$mcand"

seal_page(){
  python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import design_file
page = "<html><body><p>" + sys.argv[2] + "</p>\n" \
  + "<script type=\"application/json\" id=\"decision-map\">{\"decisions\": []}</script>\n" \
  + "<script type=\"application/json\" id=\"design-frames\">{\"frames\": []}</script>\n" \
  + "<script>try { load() } catch (e) { return [] }</script></body></html>\n"
sys.stdout.write(design_file.seal(page))' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../skills/design-rounds" "$1"
}
DREPO="$WORKDIR/design"; git init -q "$DREPO"
DG(){ git -C "$DREPO" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
printf 'base\n' > "$DREPO/README.md"; DG add README.md; DG commit -q -m base; DB="$(DG rev-parse HEAD)"
mkdir -p "$DREPO/docs/design/older" "$DREPO/src"
seal_page "the picker" > "$DREPO/docs/design/picker.html"
seal_page "an older round" > "$DREPO/docs/design/older/round.HTML"
seal_page "the edited one" | sed 's/the edited one/the edited one, by hand/' > "$DREPO/docs/design/edited.html"
seal_page "unsealed" | sed '$d' > "$DREPO/docs/design/unsealed.html"
seal_page "outside docs/design" > "$DREPO/src/page.html"
DG add docs src; DG commit -q -m pages; DH="$(DG rev-parse HEAD)"
dcand="$(cd "$DREPO" && bash -c '. "$1"; ar_left_out_candidates "$2" "$3"' _ "$DIR/lib/ar-review-diff.sh" "$DB" "$DH")"
check "#1696 a sealed design round page is a candidate" $'docs/design/picker.html\tdesign\t' "$dcand"
check "#1696 named as a settled design round page in the left out note" "settled design round page" "$dcand"
check "#1696 one in a folder under docs/design, of any case, too" "docs/design/older/round.HTML" "$dcand"
check_not "#1696 a page edited by hand after its seal is not" "edited.html" "$dcand"
check_not "#1696 a page with no seal is not" "unsealed.html" "$dcand"
check_not "#1696 a sealed page outside docs/design is not" "src/page.html" "$dcand"
design_tree(){
  local t="$WORKDIR/designtree/$1"
  mkdir -p "$t/hooks" "$t/skills/design-rounds"
  cp -RL "$DIR/lib" "$t/hooks/lib"
  [ -z "$2" ] || cp "$2" "$t/skills/design-rounds/design_file.py"
  printf '%s\n' '. "${BASH_SOURCE[0]%/*}/ar-review-diff.sh" || exit' '"$@"' > "$t/hooks/lib/drive-copy.sh"
  printf '%s' "$t/hooks/lib"
}
DLIB="$(design_tree none "")"
dcand="$(cd "$DREPO" && bash "$DLIB/drive-copy.sh" ar_left_out_candidates "$DB" "$DH")"
check_not "#1696 with no design_file.py to check the seal, no page is" "docs/design" "$dcand"
printf 'import sys\nsys.exit(0)\n' > "$WORKDIR/silent_design_file.py"
DLIB="$(design_tree silent "$WORKDIR/silent_design_file.py")"
dcand="$(cd "$DREPO" && bash "$DLIB/drive-copy.sh" ar_left_out_candidates "$DB" "$DH")"
check_not "#1696 nor with an older design_file.py that exits 0 saying nothing" "docs/design" "$dcand"
printf 'import sys\nsys.stdin.read()\nprint("sealed")\n' > "$WORKDIR/always_sealed.py"
DLIB="$(design_tree always "$WORKDIR/always_sealed.py")"
dcand="$(cd "$DREPO" && bash "$DLIB/drive-copy.sh" ar_left_out_candidates "$DB" "$DH")"
check "#1696 the checker beside the lib copy decides (control)" "docs/design/unsealed.html" "$dcand"
dcand="$(cd "$DREPO" && AR_DESIGN_FILE_PY="$WORKDIR/always_sealed.py" CLAUDE_SUITE_RUN_ID="${CLAUDE_SUITE_RUN_ID:-test-pr-review.$$}" bash -c '. "$1"; ar_left_out_candidates "$2" "$3"' _ "$DIR/lib/ar-review-diff.sh" "$DB" "$DH")"
check_not "#1696 an exported AR_DESIGN_FILE_PY does not change the verdict, so an unsealed page is still read" "unsealed.html" "$dcand"
check_not "#1696 and a page edited after its seal is still read" "edited.html" "$dcand"
check "#1696 while the installed check still leaves out the sealed page" "docs/design/picker.html" "$dcand"
reset_state
G checkout -q -b feat/design main
mkdir -p "$REPO/docs/design"
seal_page "$(seq 1 600 | sed 's/^/drawn /' | tr '\n' ' ')" > "$REPO/docs/design/round.html"
printf 'func designCode() {}\n' > "$REPO/Design.swift"
G add docs/design/round.html Design.swift
G commit -q -m "a settled round and its code"
DSN_SHA="$(G rev-parse HEAD)"; DSN_BASE="$(G rev-parse main)"
G checkout -q feat/sync
out="$(PR_REVIEW_MAX_BYTES=$DCAP FAKE_CLAUDE_OUT='No issues found.' prr start --dir "$REPO" --sha "$DSN_SHA" --base-ref "$DSN_BASE")"
check "#1696 a branch over the cap only because of a settled page is reviewed" "started" "$out"
check_not "#1696 and is not refused as too large" "too large" "$out"
wait_final "$DSN_SHA" || bad "#1696 the branch with its settled page left out was reviewed: $out"
stdin="$(cat "$FAKE_LOG/stdin" 2>/dev/null)"
check "#1696 its code is read" "+func designCode" "$stdin"
check_not "#1696 the settled page is not in the diff" "drawn 1 drawn 2" "$stdin"
out="$(PR_REVIEW_MAX_BYTES=$DCAP prr check --dir "$REPO" --sha "$DSN_SHA" --base-ref "$DSN_BASE")"; rc=$?
check_eq "#1696 the clean review of the rest allows the merge" "0" "$rc"
check "#1696 and the verdict names the page and why it was not read" "docs/design/round.html (a settled design round page, sealed by make-settled.py" "$out"

reset_state
G worktree add -q --detach "$WORKDIR/agent-pr-wt" "$HEAD_SHA" 2>/dev/null
FAKE_CLAUDE_OUT="No issues found." prr start --dir "$WORKDIR/agent-pr-wt" --sha "$HEAD_SHA" --branch feat/sync >/dev/null
wait_final "$HEAD_SHA" && ok || bad "#2236 the worktree's pull request review finishes"
check_eq "#2236 its record keeps the worktree's folder as the label" "agent-pr-wt" "$(meta "$(final_of "$HEAD_SHA")" repo)"
check_eq "#2236 and names the main checkout as the repository" "repo" "$(meta "$(final_of "$HEAD_SHA")" repository)"
G worktree remove --force "$WORKDIR/agent-pr-wt" 2>/dev/null
runners_done || bad "#2236 a runner was still going at the end"

REAL_GIT="$(command -v git)"; export REAL_GIT
HOLDBIN="$WORKDIR/holdbin"; mkdir -p "$HOLDBIN"
cat > "$HOLDBIN/git" <<'EOS'
#!/usr/bin/env bash
case " $* " in
  *" -U20 "*" :(literal)scripts/fixtures/"*)
    if [ -n "${PRR_TEST_HOLD:-}" ] && [ -e "$PRR_TEST_HOLD" ]; then
      printf 'held %s\n' "$$" >> "$PRR_TEST_HOLD_LOG"
      t0=$SECONDS
      while [ -e "$PRR_TEST_HOLD" ] && [ $((SECONDS - t0)) -lt "${FAKE_HANG_S:-300}" ]; do /bin/sleep 0.1; done
      printf 'ended %s\n' "$$" >> "$PRR_TEST_HOLD_LOG"
    fi ;;
esac
exec "$REAL_GIT" "$@"
EOS
chmod +x "$HOLDBIN/git"
export PRR_TEST_HOLD="$WORKDIR/git-hold" PRR_TEST_HOLD_LOG="$WORKDIR/git-hold.log"
held_check(){ PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=$DCAP FAKE_CLAUDE_OUT='No issues found.' bash "$LIB" check "$@" --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE" 2>&1; }
held_count(){ if [ -f "$PRR_TEST_HOLD_LOG" ]; then grep -c '^held' "$PRR_TEST_HOLD_LOG"; else echo 0; fi; }
DF="$(final_of "$DATA_SHA")"

reset_state; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
out="$(held_check --within 0)"; rc=$?
check_eq "#5410 a check given no time to wait answers at once while the start is held" "3" "$rc"
check "#5410 saying a review was started now in the background" "so one was started now in the background" "$out"
check "#5410 and that it is still preparing what the reviewer reads" "still preparing what the reviewer reads" "$out"
check_eq "#5410 its pending marker is written before any of the start's own work" "starting" "$(meta "$DF.pending" phase)"
if [ "$rc" -eq 3 ]; then
  hang_wait '[ "$(held_count)" -ge 1 ]'
  out="$(held_check --within 0)"; rc=$?
  check_eq "#5410 a second check while the start is held is refused as not finished" "3" "$rc"
  check "#5410 said as still starting" "is still starting in the background" "$out"
  check_eq "#5410 and the second check starts nothing more" "1" "$(held_count)"
fi
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_SHA" && ok || bad "#5410 once let go, the start went on to the review, which finished"
check_eq "#5410 one reviewer ran" "1" "$(calls)"
out="$(held_check --within 0)"; rc=$?
check_eq "#5410 and the next check reads that review's verdict" "0" "$rc"

reset_state; rm -f "$PRR_TEST_HOLD_LOG"; : > "$PRR_TEST_HOLD"
PATH="$HOLDBIN:$PATH" PR_REVIEW_MAX_BYTES=$DCAP FAKE_CLAUDE_OUT='No issues found.' \
  perl -e 'setpgrp(0, 0); exec @ARGV or exit 127' bash "$LIB" check --dir "$REPO" --sha "$DATA_SHA" --base-ref "$DATA_BASE" >/dev/null 2>&1 &
kpid=$!
hang_wait '[ "$(held_count)" -ge 1 ]'
kill -KILL "$kpid" 2>/dev/null; kill -HUP -- "-$kpid" 2>/dev/null; kill -CONT -- "-$kpid" 2>/dev/null
wait "$kpid" 2>/dev/null
check "#5410 a check stopped mid start leaves its pending marker behind" "phase=starting" "$(cat "$DF.pending" 2>/dev/null)"
out="$(held_check --within 0)"; rc=$?
check_eq "#5410 so the next try is refused as not finished" "3" "$rc"
check "#5410 finding the start still under way rather than beginning again" "is still starting in the background" "$out"
rm -f "$PRR_TEST_HOLD"
wait_final "$DATA_SHA" && ok || bad "#5410 the start outlived the stop, and its review finished"
check_eq "#5410 and the branch was started once" "1" "$(held_count)"

reset_state
out="$(PATH="$(path_without noclaude5410 claude)" bash "$LIB" check --within "$HANG_S" --dir "$REPO" --sha "$HEAD_SHA" 2>&1)"; rc=$?
check_eq "#5410 a start that cannot run, answered inside --within, refuses in the same check" "1" "$rc"
check "#5410 saying it could not run" "could not run" "$out"
check_eq "#5410 leaving no pending marker" "no" "$([ -e "$(final_of "$HEAD_SHA").pending" ] && echo yes || echo no)"

reset_state; mkdir -p "$AI_REVIEW_STATE_DIR"
printf 'repo=repo\nbranch=feat/sync\nsha=%s\nstarted=%s\ndeadline=%s\nkind=pr\nphase=starting\n' \
  "$HEAD_SHA" "$(( $(date +%s) - PR_REVIEW_DEADLINE_SECONDS - 61 ))" "$PR_REVIEW_DEADLINE_SECONDS" > "$(final_of "$HEAD_SHA").pending"
HOLD="$WORKDIR/hold-5410-again"; rm -f "$HOLD"
out="$(FAKE_CLAUDE_HOLD="$HOLD" FAKE_CLAUDE_OUT='No issues found.' prr check --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "#5410 a start that died long ago refuses as not finished" "3" "$rc"
check "#5410 having started it again" "It was started again now in the background" "$out"
check "#5410 saying why the start before was taken down" "ran past its" "$out"
check_not "#5410 never as abandoned" "started and never finished" "$out"
: > "$HOLD"
wait_final "$HEAD_SHA" && ok || bad "#5410 the start begun again finished its review"

reset_state
prr skipped --dir "$REPO" --sha "$HEAD_SHA" >/dev/null
check_eq "#5410 a head whose push skipped the review reads as skipped" "skipped	-	-	-" "$(prr outcome --dir "$REPO" --sha "$HEAD_SHA")"
check_eq "#5410 control: a head with no mark reads as none" "none" "$(prr outcome --dir "$REPO" --sha "$DATA_SHA" | cut -f1)"
out="$(FAKE_CLAUDE_OUT='No issues found.' prr check --within 0 --dir "$REPO" --sha "$HEAD_SHA")"; rc=$?
check_eq "#5410 the mark allows nothing: a check of that head starts a review and refuses" "3" "$rc"
check_eq "#5410 which then reads as running, not skipped" "running" "$(prr outcome --dir "$REPO" --sha "$HEAD_SHA" | cut -f1)"
wait_final "$HEAD_SHA" && ok || bad "#5410 the review the check started finished"
runners_done || bad "#5410 a runner was still going at the end"

prv_result
