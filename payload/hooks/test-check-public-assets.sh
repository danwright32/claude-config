#!/usr/bin/env bash
# Tests for check-public-assets.sh and its detector lib/public-assets.py (claude-config#429).
#
# Drives the REAL hook with a payload on stdin against fixture repositories built here, so the rule is
# exercised where it lives rather than re-implemented (L52). Every case is a push of one commit on
# top of a base that has already reached the fixture's origin, which is the ordinary shape of a push.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-public-assets.sh"
SCANNER="$DIR/lib/public-assets.py"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.publicassets.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "$(basename "${BASH_SOURCE[0]}"): refusing to run: throwaway directory came back as '$WORK'." >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }

# ---- fixtures -------------------------------------------------------------------------------
# A repo whose BASE holds src/page.tsx referencing /brand/logo.svg, public/brand/logo.svg, and
# public/old-dead.svg which nothing references (the pre-existing dead asset every real repo has).
# The base is pushed to a bare origin so the hook's merge-base is real. $1 = fixture name. Each
# fixture gets its own directory from mktemp: a counter would not survive the subshell these run in,
# and two fixtures sharing a directory re-init the second on top of the first's history.
mk_repo(){
  local root
  root="$(mktemp -d "$WORK/$1.XXXXXX")"
  git init -q --bare "$root/origin.git"
  git init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.name t; git config user.email t@t
    mkdir -p src public/brand
    printf 'export default function Page() {\n  return <img src="/brand/logo.svg" alt="" />;\n}\n' > src/page.tsx
    printf '<svg/>\n' > public/brand/logo.svg
    printf '<svg/>\n' > public/old-dead.svg
    echo baseline > README.md
    git add -A; git commit -qm base
    git remote add origin "$root/origin.git"
    git push -qu origin main
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
# A repo with NO asset directory at all.
mk_bare_repo(){
  local root
  root="$(mktemp -d "$WORK/noassets.XXXXXX")"
  git init -q --bare "$root/origin.git"
  git init -q -b main "$root/work"
  (
    cd "$root/work" || exit 1
    git config user.name t; git config user.email t@t
    echo baseline > README.md
    git add -A; git commit -qm base
    git remote add origin "$root/origin.git"
    git push -qu origin main
  ) >/dev/null 2>&1
  printf '%s' "$root/work"
}
commit_all(){ ( cd "$1" && git add -A && git commit -qm change ) >/dev/null 2>&1; }
# A file of exactly $2 bytes that starts like a PNG.
write_png(){ python3 -c 'import sys; p, size = sys.argv[1], int(sys.argv[2]); open(p, "wb").write(b"\x89PNG\r\n\x1a\n" + b"\0" * (size - 8))' "$1" "$2"; }

# ---- driving the hook -----------------------------------------------------------------------
CODE=0; ERR=""; OUT=""
run_hook(){  # $1 = cwd for the payload, $2 = command
  local p
  p="$(HK_CMD="$2" HK_CWD="$1" python3 -c 'import json, os, sys
sys.stdout.write(json.dumps({"tool_input": {"command": os.environ["HK_CMD"]}, "cwd": os.environ["HK_CWD"]}))')"
  ERR="$(printf '%s' "$p" | bash "$HOOK" 2>&1 >"$WORK/stdout")"; CODE=$?
  OUT="$(cat "$WORK/stdout")"
}
want_code(){ if [ "$CODE" = "$1" ]; then ok; else bad "$2: expected exit $1, got $CODE; stderr: $ERR; stdout: $OUT"; fi; }
says(){ case "$ERR$OUT" in *"$1"*) return 0 ;; *) return 1 ;; esac; }
want_says(){ if says "$1"; then ok; else bad "$2: expected to read [$1], got stderr: $ERR stdout: $OUT"; fi; }
want_silent_on(){ if says "$1"; then bad "$2: wrongly said [$1]"; else ok; fi; }
# A push the check could not measure is let through with exit 0 and its notice as the systemMessage
# on stdout (claude-config#1912): exit 1, its old channel, is what "onFailure": "block" refuses.
. "$DIR/lib/hook-notice.sh"
want_notice(){ local why; why="$(hook_notice_verdict "$OUT" "$1")"; if [ -z "$why" ]; then ok; else bad "#1912 $2: $why"; fi; }

ELSEWHERE="$WORK/elsewhere"; mkdir -p "$ELSEWHERE"

# ============================================================================================
# Positive controls (L1): the two defects the guard exists for, each seen to fail.
# ============================================================================================

W="$(mk_repo dead)"
printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "positive control: an unreferenced asset added by the push blocks it"
want_says "public/dead.svg: added in this push" "the refusal names the file and says it was added"
want_says 'not by path "dead.svg"' "the refusal says what it looked for"
want_says "SKIP_ASSET_CHECK=1" "the refusal names the override"
want_says "explain to the user" "the refusal says to explain first"
want_says "hygiene-allow.txt" "the refusal names the allowlist"
want_silent_on "over the 250 KB cap" "a dead asset alone does not claim an oversized image"
want_silent_on "public/old-dead.svg" "the pre-existing dead asset is not blamed on this push"

W="$(mk_repo big)"
write_png "$W/public/brand/hero.png" 300000
printf 'export const hero = "/brand/hero.png";\n' > "$W/src/hero.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "positive control: a 300 KB png added by the push blocks it"
want_says "public/brand/hero.png: 300 KB, over the 250 KB cap" "the refusal names the image, its size and the cap"
want_says "re-encode" "the refusal says what to do about the image"
want_silent_on "nothing in the repo references" "an oversized referenced image does not claim it is unreferenced"

# Both at once: the headline says both, because each was measured (L11).
W="$(mk_repo both)"
printf '<svg/>\n' > "$W/public/dead.svg"
write_png "$W/public/brand/hero.png" 300000
printf 'export const hero = "/brand/hero.png";\n' > "$W/src/hero.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "both defects block"
want_says "nothing references, and carries an" "the headline names both kinds of finding"

# ============================================================================================
# The skip line, the escape hatch, and not-a-push.
# ============================================================================================

W="$(mk_bare_repo)"
echo more >> "$W/README.md"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "a repo with no asset directory is allowed"
want_says "ASSET CHECK SKIPPED" "and says out loud that it skipped"
want_notice "ASSET CHECK SKIPPED" "where the person sees it, as a systemMessage (#1906)"
want_says "no assets to judge" "and why"

W="$(mk_repo skip)"
printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$W" "SKIP_ASSET_CHECK=1 git push"
want_code 0 "the escape hatch allows the push"

W="$(mk_repo notpush)"
printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$W" "git status"
want_code 0 "a command that is not a push is not judged"
if [ -z "$ERR$OUT" ]; then ok; else bad "not a push: expected silence, got: $ERR$OUT"; fi

# A session rooted elsewhere reaching the repo through the command is still judged.
W="$(mk_repo cdpush)"
printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$ELSEWHERE" "cd $W && git push"
want_code 2 "cd-then-push from a non-repo cwd is judged"
run_hook "$ELSEWHERE" "git -C $W push"
want_code 2 "git -C push from a non-repo cwd is judged"

# ============================================================================================
# What counts as a reference.
# ============================================================================================

W="$(mk_repo refpath)"
printf '<svg/>\n' > "$W/public/brand/hero.svg"
printf 'export const hero = "/brand/hero.svg";\n' > "$W/src/hero.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "an asset referenced by its served path passes"
want_says "Checked 3 assets under public/" "and the clean run says what it scanned"
want_notice "Checked 3 assets under public/" "as a systemMessage (#1906)"
want_says "1 already unreferenced before this push and left alone" "and counts the pre-existing dead asset"

W="$(mk_repo refname)"
printf '<svg/>\n' > "$W/public/brand/mark.svg"
printf 'export const icon = "mark.svg";\n' > "$W/src/icon.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "an asset referenced by its bare basename passes"

# A longer name that merely ENDS with the asset's name is not a reference to it.
W="$(mk_repo suffix)"
printf '<svg/>\n' > "$W/public/brand/mark.svg"
printf 'export const icon = "checkmark.svg";\n' > "$W/src/icon.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "a name that only ends with the asset's name does not count"

# A reference from a doc counts, as the issue asks (source, docs, scripts or config).
W="$(mk_repo docref)"
printf '<svg/>\n' > "$W/public/brand/diagram.svg"
mkdir -p "$W/docs"; printf 'See /brand/diagram.svg for the flow.\n' > "$W/docs/flow.md"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "a reference from a doc counts"

# A mention inside .claude/ does not count: a plan that says to copy a file is not a load. This is
# the exclusion that decides the Slate case (see the detector's docstring).
W="$(mk_repo claude)"
printf '<svg/>\n' > "$W/public/brand/plan.svg"
mkdir -p "$W/.claude"; printf 'Copy plan.svg into public/brand/plan.svg.\n' > "$W/.claude/notes.md"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "a mention only inside .claude/ is not a reference"

# A mention from another file INSIDE the asset directory does not count either.
W="$(mk_repo inside)"
printf '<svg/>\n' > "$W/public/brand/inner.svg"
printf '<html><img src="/brand/inner.svg"></html>\n' > "$W/public/demo.html"
printf 'export const demo = "/demo.html";\n' > "$W/src/demo.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "a reference from another file inside the asset directory does not count"
want_says "public/brand/inner.svg" "and it is the inner asset that is named"

# Names a browser fetches on its own need no reference.
W="$(mk_repo wellknown)"
printf 'ico\n' > "$W/public/favicon.ico"
printf 'User-agent: *\n' > "$W/public/robots.txt"
mkdir -p "$W/public/.well-known"; printf '{}\n' > "$W/public/.well-known/assetlinks.json"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "favicon.ico, robots.txt and .well-known/ pass with no reference"

# static/ and assets/ are asset directories too.
W="$(mk_bare_repo)"
mkdir -p "$W/static"; printf '<svg/>\n' > "$W/static/dead.svg"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "static/ is judged like public/"
W="$(mk_bare_repo)"
mkdir -p "$W/assets"; printf '<svg/>\n' > "$W/assets/dead.svg"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "assets/ is judged like public/"

# ============================================================================================
# The merge-base comparison: fail on what THIS push did, never on what was already there.
# ============================================================================================

W="$(mk_repo existing)"
echo more >> "$W/README.md"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "a pre-existing dead asset never fails an unrelated push"
want_says "1 already unreferenced before this push and left alone" "and the summary counts it"

W="$(mk_repo lastref)"
printf 'export default function Page() {\n  return null;\n}\n' > "$W/src/page.tsx"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "removing the last reference to an asset blocks the push"
want_says "public/brand/logo.svg: nothing references it now" "the refusal names the orphaned asset"
want_says "before this push it was referenced by src/page.tsx:2" "and names the file and line that used to reference it"

W="$(mk_repo delboth)"
rm "$W/public/brand/logo.svg"
printf 'export default function Page() {\n  return null;\n}\n' > "$W/src/page.tsx"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "deleting the asset along with its reference is clean"

W="$(mk_repo deldead)"
rm "$W/public/old-dead.svg"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "deleting a dead asset is clean"
want_silent_on "already unreferenced" "and there is nothing left to count"

# An asset moved to a name nothing references is a new dead asset.
W="$(mk_repo rename)"
git -C "$W" mv public/brand/logo.svg public/brand/logo-old.svg >/dev/null 2>&1; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "renaming an asset away from its references blocks"
want_says "public/brand/logo-old.svg: added in this push" "and names the new name"

# ============================================================================================
# Images: only added or changed ones, only under the asset directories, only over the cap.
# ============================================================================================

W="$(mk_repo small)"
write_png "$W/public/brand/hero.png" 100000
printf 'export const hero = "/brand/hero.png";\n' > "$W/src/hero.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "a 100 KB png passes"
want_says "1 raster images added or changed" "and the summary counts it"

W="$(mk_repo exact)"
write_png "$W/public/brand/hero.png" 250000
printf 'export const hero = "/brand/hero.png";\n' > "$W/src/hero.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "exactly 250 KB is not over the cap"

# Over the cap but already at the base: not this push's doing.
W="$(mk_repo oldbig)"
write_png "$W/public/brand/hero.png" 300000
printf 'export const hero = "/brand/hero.png";\n' > "$W/src/hero.ts"; commit_all "$W"
( cd "$W" && git push -q origin main ) >/dev/null 2>&1
echo more >> "$W/README.md"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "an oversized image already at the base does not fail an unrelated push"

# Modified from under to over the cap: this push's doing.
W="$(mk_repo grew)"
write_png "$W/public/brand/hero.png" 100000
printf 'export const hero = "/brand/hero.png";\n' > "$W/src/hero.ts"; commit_all "$W"
( cd "$W" && git push -q origin main ) >/dev/null 2>&1
write_png "$W/public/brand/hero.png" 300000; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "an image grown over the cap by this push blocks"

# A large raster OUTSIDE the asset directories is not served and not judged.
W="$(mk_repo outside)"
mkdir -p "$W/design"; write_png "$W/design/master.png" 1200000; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "a large image outside the asset directories is not judged"

# An SVG is not a raster, so its size is not capped.
W="$(mk_repo bigsvg)"
python3 -c 'open(__import__("sys").argv[1], "w").write("<svg>" + "a" * 400000 + "</svg>\n")' "$W/public/brand/big.svg"
printf 'export const big = "/brand/big.svg";\n' > "$W/src/big.ts"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "a large SVG is not capped"

# ============================================================================================
# The allowlist.
# ============================================================================================

W="$(mk_repo allow)"
printf '<svg/>\n' > "$W/public/widget.svg"
mkdir -p "$W/.claude"; printf 'public/widget.svg # loaded by partner pages, never referenced here\n' > "$W/.claude/hygiene-allow.txt"
commit_all "$W"
run_hook "$W" "git push"
want_code 0 "an allowlisted asset with a reason passes"

W="$(mk_repo allowimg)"
write_png "$W/public/brand/hero.png" 300000
printf 'export const hero = "/brand/hero.png";\n' > "$W/src/hero.ts"
mkdir -p "$W/.claude"; printf 'public/brand/*.png # photography, sized for the retina hero\n' > "$W/.claude/hygiene-allow.txt"
commit_all "$W"
run_hook "$W" "git push"
want_code 0 "an allowlist glob with a reason exempts an oversized image"

W="$(mk_repo noreason)"
printf '<svg/>\n' > "$W/public/widget.svg"
mkdir -p "$W/.claude"; printf 'public/widget.svg\n' > "$W/.claude/hygiene-allow.txt"
commit_all "$W"
run_hook "$W" "git push"
want_code 2 "an allowlist line with no reason does not exempt"
want_says "has no reason after a #" "and the refusal says so"

# An allowlist line does not turn a reference INTO one: the file is not a reference source.
W="$(mk_repo allowother)"
printf '<svg/>\n' > "$W/public/dead.svg"
mkdir -p "$W/.claude"; printf 'public/other.svg # some other guard entry\n' > "$W/.claude/hygiene-allow.txt"
commit_all "$W"
run_hook "$W" "git push"
want_code 2 "an allowlist entry for a different path exempts nothing"

# ============================================================================================
# The detector on its own: the outcomes the hook cannot reach through a real push.
# ============================================================================================

W="$(mk_repo direct)"
python3 "$SCANNER" --repo "$W" --head no-such-rev >"$WORK/direct" 2>&1; rc=$?
if [ "$rc" = 3 ]; then ok; else bad "detector: an unreadable tree exits 3, got $rc"; fi
case "$(cat "$WORK/direct")" in *"Could not measure"*) ok ;; *) bad "detector: an unreadable tree says it could not measure, said: $(cat "$WORK/direct")" ;; esac

# With no base at all, every asset counts as added and the summary says so.
python3 "$SCANNER" --repo "$W" --base "" >"$WORK/direct" 2>&1; rc=$?
if [ "$rc" = 1 ]; then ok; else bad "detector: no base names the existing dead asset, exit $rc"; fi
case "$(cat "$WORK/direct")" in *"public/old-dead.svg: nothing in the repo references it"*"no base commit, so every asset counts as added"*) ok ;; *) bad "detector: no base wording, got: $(cat "$WORK/direct")" ;; esac

# ============================================================================================
# The hook's own arms for a detector that could not measure or crashed: one line, exit 0 with a
# systemMessage (#1912), never a pass and never a refusal it did not measure.
# Reached through a stub detector, because a real repository the shared helpers accept as a work
# tree gives the real detector nothing it cannot read (L151: every enumerated outcome gets a case
# that produces it).
# ============================================================================================
STUB="$WORK/stub-detector.py"
W="$(mk_repo stubbed)"
echo more >> "$W/README.md"; commit_all "$W"

printf 'import sys\nprint("Could not measure: git ls-tree failed: bad object")\nsys.exit(3)\n' > "$STUB"
run_stub(){ ERR="$(printf '%s' "$1" | PUBLIC_ASSETS_SCANNER="$STUB" bash "$HOOK" 2>&1 >"$WORK/stdout")"; CODE=$?; OUT="$(cat "$WORK/stdout")"; }
PAYLOAD="$(HK_CWD="$W" python3 -c 'import json, os, sys
sys.stdout.write(json.dumps({"tool_input": {"command": "git push"}, "cwd": os.environ["HK_CWD"]}))')"
run_stub "$PAYLOAD"
want_code 0 "a detector that could not measure lets the push through"
want_notice "ASSET CHECK DID NOT RUN \(Could not measure: git ls-tree failed: bad object\)" "and says so where the person sees it"
want_says "ASSET CHECK DID NOT RUN (Could not measure: git ls-tree failed: bad object)" "and the one line carries the detector's reason"
want_silent_on "PUSH BLOCKED" "and it is not a refusal"

# A crash is exit 1 too, the same code as findings. Without the summary line a judged run always
# ends with, it must not become a refusal about a finding nobody measured.
printf 'import sys\nraise RuntimeError("boom")\n' > "$STUB"
run_stub "$PAYLOAD"
want_code 0 "a detector that crashed is reported the same way"
want_notice "ASSET CHECK DID NOT RUN \(detector exited 1 without a summary" "as a systemMessage"
want_says "ASSET CHECK DID NOT RUN (detector exited 1 without a summary: RuntimeError: boom)" "and names the crash rather than claiming a finding"
want_silent_on "PUSH BLOCKED" "and a crash is never a refusal"

# Findings the hook does not recognise are not a refusal either.
printf 'import sys\nprint("public/x.svg: something new this hook has never heard of.")\nprint("Checked 1 assets under public/ against 1 files; 0 raster images added or changed in this push.")\nsys.exit(1)\n' > "$STUB"
run_stub "$PAYLOAD"
want_code 0 "a finding of an unknown kind is not turned into a refusal"
want_notice "ASSET CHECK DID NOT RUN.*could not read" "and says so as a systemMessage"
want_says "could not read" "and says so"

# The same stub exit codes the real detector uses, so the mapping is pinned in both directions.
printf 'import sys\nprint("No public/, static/ or assets/ directory at the root of this repo, so there were no assets to judge.")\nsys.exit(2)\n' > "$STUB"
run_stub "$PAYLOAD"
want_code 0 "exit 2 from the detector is the skip"
want_says "ASSET CHECK SKIPPED: No public/" "and is said"
want_notice "ASSET CHECK SKIPPED: No public/" "as a systemMessage (#1906)"

# ---- a merge of main does not make the branch answer for main's assets (claude-config#3054) ----
# A branch pushed once merges main in after main gained a served asset nothing references. From the
# upstream, that asset was new in the pushed tree, so the branch was refused for a file it never
# added. The base is now what merging that main commit into the start gives, the shared answer every
# push gate reads (ps_merged_apart, #3015), which is a TREE id, not a commit, so the detector has to
# take one as its base; an asset the branch adds after the merge is still the branch's.
. "$DIR/lib/merged-main-fixture.sh"
mk_merged(){ mmf_repo "$(mktemp -d "$WORK/merged-$1.XXXXXX")" clean public/unused.svg $'<svg/>\n'; }
W="$(mk_merged mm1)"
if mmf_built "$W" public/unused.svg; then ok; else bad "#3054 the fixture did not build: the branch must track origin/feat and hold main's asset through one merge"; fi
run_hook "$W" "git push"
want_code 0 "#3054 an asset already on main, arriving only through a merge of main, is not this push's"
want_says "Checked 1 assets" "#3054 and the asset was still measured, not skipped"
want_silent_on "no base commit" "#3054 and the merged tree was taken as the base, not dropped as unreadable"

W="$(mk_merged mm2)"
( cd "$W" && printf '<svg/>\n' > public/mine.svg && git add public/mine.svg && git -c user.name=t -c user.email=t@t commit -qm mine ) >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#3054 an asset the branch adds after the merge is still the branch's, and refused"
want_says "public/mine.svg" "#3054 the refusal names the branch's asset"
want_silent_on "public/unused.svg" "#3054 and not main's asset beside it"

# Nothing set in the checkout answers for git in that merge (claude-config#3908). An asset is
# referenced from line 3 of src/shared.ts, a file the pushed commit and main each changed, and a
# commit of the branch's own that was never pushed takes that reference away. A merge driver in
# the repository's own settings that writes the pushed file made the set apart merge already lack
# the reference, so the asset read as dead before the push and the gate said nothing.
W="$(mmf_repo "$(mktemp -d "$WORK/merged-mm3908.XXXXXX")" both public/unused.svg $'<svg/>\n' src/shared.ts 'const logo = "none";' 'const logo = "/logo.svg";' public/logo.svg $'<svg/>\n')"
if mmf_built "$W" public/unused.svg && [ -f "$W/public/logo.svg" ] && ! grep -q "logo.svg" "$W/src/shared.ts"; then ok
else bad "#3908 the fixture did not build: the branch's own unpushed commit must take away the only reference to public/logo.svg, in a file both sides changed"; fi
run_hook "$W" "git push"
want_code 2 "#3908 control: an asset the branch's own unpushed commit stopped referencing is refused"
want_says "public/logo.svg: nothing references it now" "#3908 control: the refusal names the asset"
want_says "src/shared.ts:3" "#3908 control: and the line that referenced it before this push"
mmf_pushed_file_driver "$W" src/shared.ts
if mmf_driver_answers "$W" src/shared.ts; then ok; else bad "#3908 fixture: the merge driver must make git's plain merge hold the pushed file"; fi
run_hook "$W" "git push"
want_code 2 "#3908 the same push is refused with a merge driver set that writes the pushed file into the merge"
# The checkout's merge is then not the one worked out alone, so the gate judges from neither: it
# refuses outright and names the setting (claude-config#3939). No start with files left out is
# built, which this gate would read as the state before the push and find nothing taken away in.
want_says "PUSH BLOCKED: A local git setting changes how this checkout merges" "#3939 and the refusal says a local git setting changes the merge"
want_says "a merge driver (merge.pushedfile.driver)" "#3939 and names the merge driver"
want_says "Files the two merges give differently: src/shared.ts" "#3939 and the file the two merges give differently"
want_says "then push again" "#3939 and what to do"
want_silent_on "nothing references it now" "#3939 and judges nothing from either merge"
want_silent_on "public/unused.svg" "#3908 and main's asset is still set apart"
# The same refusal where the checkout's merge cannot be asked: never read as no difference.
mkdir -p "$WORK/here-fails"
printf '#!/bin/sh\ncase "${GIT_DIR:-}" in */ps-merge.*) ;; *) for a in "$@"; do [ "$a" = merge-tree ] && exit 128; done ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$WORK/here-fails/git"; chmod +x "$WORK/here-fails/git"
git -C "$W" config --unset merge.pushedfile.driver
run_hook "$W" "git push"
want_code 2 "#3939 control: with the driver gone the branch's own edit is judged again"
want_says "public/logo.svg: nothing references it now" "#3939 control: and the refusal names the asset"
PATH="$WORK/here-fails:$PATH" run_hook "$W" "git push"
want_code 2 "#3939 the push is refused where the checkout's merge cannot be asked"
want_says "could not be compared" "#3939 and the refusal says the two merges could not be compared"
want_silent_on "nothing references it now" "#3939 and judges nothing there either"

# Where git cannot be asked alone for the merge (claude-config#3939). Eighteen pushes: three
# shapes of the same change in six states. Each merges main and takes away the only reference to
# public/logo.svg in work of the branch's own that was never pushed, and main's hooks refuse all
# eighteen. Handed a start with the file both sides changed left out, this gate read the asset as
# unreferenced before the push and allowed four of them. No such start is built now: with git as
# installed (norm) the asset is named, and in the five other states the push is refused before the
# gate reads anything, in words that name the state.
#   only       the reference is in src/only.ts, which only the branch ever changes
#   both       the reference is line 3 of src/shared.ts, which the pushed commit and main each changed
#   mergeheld  as both, and the own edit is made in the merge commit itself
ua_nine(){  # <line 1> <line 3> <line 9>, each empty for the line as first written
  local i l
  for i in 1 2 3 4 5 6 7 8 9; do
    l="const line$i = $i;"
    [ "$i" = 1 ] && [ -n "$1" ] && l="$1"
    [ "$i" = 3 ] && [ -n "$2" ] && l="$2"
    [ "$i" = 9 ] && [ -n "$3" ] && l="$3"
    printf '%s\n' "$l"
  done
}
UA_REF='const logo = "/logo.svg";'
UA_GONE='const logo = "none";'
mk_unasked(){  # <name> <shape> -> the work tree
  local root="$WORK/unasked-$1" w="$WORK/unasked-$1/work" v="$2" r3=""
  [ "$v" = only ] || r3="$UA_REF"
  mkdir -p "$root"
  (
    git init -q --bare "$root/origin.git" && git init -q -b main "$w" && cd "$w" || exit 1
    git config user.name t; git config user.email t@t.t; git config commit.gpgsign false
    mkdir -p src public
    printf '<svg/>\n' > public/logo.svg; printf 'baseline\n' > README.md
    ua_nine "" "$r3" "" > src/shared.ts
    if [ "$v" = only ]; then printf '%s\n' "$UA_REF" > src/only.ts; else printf 'export const x = 1;\n' > src/only.ts; fi
    git add -A && git commit -qm first
    git remote add origin "$root/origin.git" && git push -qu origin main && git remote set-head origin main
    git checkout -qb feat
    ua_nine "const line1 = 11;" "$r3" "" > src/shared.ts
    git add -A && git commit -qm "feat, pushed" && git push -qu origin feat
    git checkout -q main
    ua_nine "" "$r3" "const line9 = 99;" > src/shared.ts
    git add -A && git commit -qm "main moves" && git push -q origin main
    git checkout -q feat
    if [ "$v" = mergeheld ]; then
      git merge -q --no-commit origin/main
      ua_nine "const line1 = 11;" "$UA_GONE" "const line9 = 99;" > src/shared.ts
      git add -A && git commit -q --no-edit
    else
      git merge -q --no-edit origin/main
      if [ "$v" = only ]; then printf 'export const x = 2;\n' > src/only.ts
      else ua_nine "const line1 = 11;" "$UA_GONE" "const line9 = 99;" > src/shared.ts; fi
      git add -A && git commit -qm "own: the reference goes"
    fi
  ) >"$root/build.log" 2>&1
  printf '%s' "$w"
}
ua_built(){  # <work> : one merge in the range, a clean tree, the asset there and nothing naming it
  [ "$(git -C "$1" rev-list --merges --count '@{u}..HEAD' 2>/dev/null)" = 1 ] || return 1
  [ -z "$(git -C "$1" status --porcelain 2>/dev/null)" ] || return 1
  [ -f "$1/public/logo.svg" ] || return 1
  case "$(cat "$1/src/shared.ts" "$1/src/only.ts" 2>/dev/null)" in *logo.svg*) return 1 ;; esac
  return 0
}
for ua_shape in only both mergeheld; do
  for ua_state in norm $MMF_UNASKED_STATES sha256; do
    if [ "$ua_state" = sha256 ]; then W="$(GIT_DEFAULT_HASH=sha256 mk_unasked "$ua_shape-$ua_state" "$ua_shape")"
    else W="$(mk_unasked "$ua_shape-$ua_state" "$ua_shape")"; fi
    ua_what="#3939 $ua_shape, $ua_state"
    ua_format=sha1; [ "$ua_state" = sha256 ] && ua_format=sha256
    if ua_built "$W" && [ "$(git -C "$W" rev-parse --show-object-format 2>/dev/null)" = "$ua_format" ]; then ok
    else bad "$ua_what fixture: the push must merge main once and take away the only reference to public/logo.svg (see $WORK/unasked-$ua_shape-$ua_state/build.log)"; fi
    case "$ua_state" in
      norm|sha256) run_hook "$W" "git push" ;;
      *) ua_bin="$(mmf_unasked_bin "$ua_state" "$WORK/unasked-bin")"
         if [ -n "$ua_bin" ]; then ok; else bad "$ua_what fixture: the stand in for the state could not be made"; fi
         PATH="$ua_bin:$PATH" run_hook "$W" "git push" ;;
    esac
    want_code 2 "$ua_what: the push is refused, as main's hooks refuse it"
    want_silent_on "already unreferenced before this push" "$ua_what: the asset is not read as dead before the push"
    if [ "$ua_state" = norm ]; then
      want_says "public/logo.svg: nothing references it now" "$ua_what: the refusal names the asset"
      want_silent_on "PUSH BLOCKED: This push merges" "$ua_what: and it is the gate's own refusal, with git as installed"
    else
      want_says "PUSH BLOCKED: This push merges" "$ua_what: the refusal is the one for a merge git could not be asked alone for"
      want_says "$(mmf_unasked_words "$ua_state")" "$ua_what: and it names the state"
      want_says "then push again" "$ua_what: and says what to do"
      want_silent_on "nothing references it now" "$ua_what: and the gate judges nothing from a start it was not given"
      want_silent_on "added in this push" "$ua_what: and reads no asset as added by the push"
    fi
  done
done

# When the merge cannot be set apart (no default branch known), the range is judged whole as
# before, never not at all, and the refusal says part of it came in through the merge (L93).
W="$(mk_merged mm3)"
git -C "$W" update-ref -d refs/remotes/origin/main >/dev/null 2>&1
run_hook "$W" "git push"
want_code 2 "#3054 with no default branch known the merge is not set apart, so main's asset is judged as before"
want_says "could not be told from the branch's" "#3054 and the refusal says why the merge was not set apart"

# The real detector on a real repo, driven the same way, still reaches the real arm.
W="$(mk_repo real)"
echo more >> "$W/README.md"; commit_all "$W"
run_hook "$W" "git push"
want_code 0 "control: the real detector through the same hook is clean on a clean push"
want_says "Checked 2 assets" "and reports what it checked"
want_notice "Checked 2 assets" "as a systemMessage (#1906)"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
