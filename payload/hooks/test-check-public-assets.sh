#!/usr/bin/env bash
# Tests for check-public-assets.sh and its detector lib/public-assets.py (claude-config#429).
#
# Drives the REAL hook with a payload on stdin against fixture repositories built here, so the rule is
# exercised where it lives rather than re-implemented (L52). Every case is a push of one commit on
# top of a base that has already reached the fixture's origin, which is the ordinary shape of a push.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run (lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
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

# A push typed in a subfolder is judged at the top of the repository AND in that folder
# (claude-config#4050). The detector reads the folder it is handed, so handed the typed folder alone
# an app at the top went unjudged from docs/. An app that sits in a subfolder keeps public/ there,
# so that reading stays, and each finding is said under the folder it is in.
W="$(mk_repo subdocs)"
mkdir -p "$W/docs"; echo guide > "$W/docs/guide.md"
printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$W/docs" "git push"
want_code 2 "#4050 an app at the top is judged when the push is typed in docs/"
want_says "public/dead.svg: added in this push" "#4050 and the refusal names the file from the top"
want_says "At the top of the repository" "#4050 and says which folder the finding is in"
run_hook "$ELSEWHERE" "cd $W/docs && git push"
want_code 2 "#4050 a cd into docs/ then a push is judged the same way"

W="$(mk_repo subclean)"
mkdir -p "$W/docs"; echo guide > "$W/docs/guide.md"; commit_all "$W"
run_hook "$W/docs" "git push"
want_code 0 "#4050 a clean app at the top passes from docs/"
want_says "Checked 2 assets under public/" "#4050 and the pass carries the top's summary, so it was judged"
want_silent_on "ASSET CHECK SKIPPED" "#4050 and is not reported as skipped"

# The folder the push was typed in cannot be entered when the hook goes back for its name, so its
# own asset folders were never looked for. That is refused: read as a push typed at the top, the
# top alone was judged and the push went through with nothing said about the folder. The stand in
# for git takes the folder away once the hook has asked for the top.
. "$DIR/lib/test_push_hook_git.sh" || bad "#4050 lib/test_push_hook_git.sh is missing"
W="$(mk_repo subgone)"
mkdir -p "$W/docs"; echo guide > "$W/docs/guide.md"; commit_all "$W"
vanishing_folder_git "$WORK/vanish-git" "$W/docs" || bad "#4050 the stand in for git could not be written"
PATH="$WORK/vanish-git:$PATH" run_hook "$W/docs" "git push"
want_code 2 "#4050 a typed folder that cannot be entered again refuses the push"
want_says "/docs, the folder this push was typed in" "#4050 and the refusal names the folder"
want_says "SKIP_ASSET_CHECK=1" "#4050 and gives the override"
if [ -d "$W/docs.gone" ]; then ok; else bad "#4050 the stand in never took the folder away, so the rows above measured nothing"; fi

# Git cannot name the top of the work tree the push is in, so no asset folder can be read from it.
# The push is allowed with the line every reading this check could not make gets: it went through
# in silence. The fixture's dead asset is refused when git can name the top.
topless_git "$WORK/topless-git" || bad "#4050 the stand in for git could not be written"
W="$(mk_repo topless)"
printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$W" "git push"
want_code 2 "#4050 control: the fixture's dead asset is refused when git can name the top"
PATH="$WORK/topless-git:$PATH" run_hook "$W" "git push"
want_code 0 "#4050 a work tree whose top git cannot name lets the push through"
want_says "ASSET CHECK DID NOT RUN (git could not name the top of the repository" "#4050 and says the check did not run, and why"

# An app in a subfolder, with the push typed there: refused before this change, and still.
mk_pkg_app(){  # $1 = repo: adds pkg/, an app of its own with one referenced asset
  mkdir -p "$1/pkg/src" "$1/pkg/public"
  printf 'export const logo = "/mark.svg";\n' > "$1/pkg/src/logo.ts"
  printf '<svg/>\n' > "$1/pkg/public/mark.svg"
}
W="$(mk_bare_repo)"
mk_pkg_app "$W"; printf '<svg/>\n' > "$W/pkg/public/stray.svg"; commit_all "$W"
run_hook "$W/pkg" "git push"
want_code 2 "#4050 control: an app in a subfolder is still judged when the push is typed there"
want_says "public/stray.svg: added in this push" "#4050 control: and the refusal names the file from that folder"
want_says "each path below is written from pkg/" "#4050 and says which folder those paths are written from"
want_says "pkg/.claude/hygiene-allow.txt" "#4050 and names the allowlist that folder's findings read"

# Both at once: the top's finding and the typed folder's, each under its own folder.
W="$(mk_repo subboth)"
mk_pkg_app "$W"; printf '<svg/>\n' > "$W/pkg/public/stray.svg"
printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$W/pkg" "git push"
want_code 2 "#4050 a push typed in a package is refused for the top's assets and the package's"
want_says "public/dead.svg: added in this push" "#4050 and names the top's unreferenced asset"
want_says "public/stray.svg: added in this push" "#4050 and the package's own"
# Only the package's is clean: the top's finding still refuses, and the package is said as judged.
W="$(mk_repo subtoponly)"
mk_pkg_app "$W"; printf '<svg/>\n' > "$W/public/dead.svg"; commit_all "$W"
run_hook "$W/pkg" "git push"
want_code 2 "#4050 a finding at the top refuses a push typed in a clean package"
want_says "Checked 1 assets under public/" "#4050 and the package's own summary is still said"

# Neither place holds an asset folder: one skip line naming both.
W="$(mk_bare_repo)"
mkdir -p "$W/docs"; echo guide > "$W/docs/guide.md"; commit_all "$W"
run_hook "$W/docs" "git push"
want_code 0 "#4050 no asset folder at the top or in docs/ is allowed"
want_says "ASSET CHECK SKIPPED" "#4050 and says it skipped"
want_says "at the top of the repository or in docs/" "#4050 and names both folders it looked in"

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
