#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="$DIR/scanners-before-push.sh"
. "$DIR/lib/scanners-suite-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/scanners-suite-harness.sh is missing, so there are no fixtures or gate calls to run the cases with. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

# A repository published as main on a bare remote of its own, and a branch cut fresh from it, for a
# push the gate reads as the change it carries (lib/push-changes.sh).
pub_repo(){   # $1 = name -> prints the repo path, with a passing scanner and a README
  local r; r="$(mkrepo "$1")"; git init -q --bare "$TMPROOT/$1-remote.git"
  add_scanner "$r" alpha 0; printf 'readme\n' > "$r/README.md"; printf '%s' "$r"
}
pub_publish(){   # $1 = repo: commits everything and publishes it as main on its own bare remote
  commit_all "$1"; git -C "$1" branch -M main
  git -C "$1" remote add origin "$TMPROOT/$(basename "$1")-remote.git"
  git -C "$1" push -q origin main >/dev/null 2>&1; git -C "$1" fetch -q origin >/dev/null 2>&1
}
pub_branch(){ git -C "$1" checkout -q main; git -C "$1" checkout -q -B "$2"; }   # $1 = repo  $2 = a branch cut fresh from main
# --- the messages of the commits a push adds name no work organisation (claude-config#1995). This
#     repository squash merges with the commit messages as the body, so a message naming one lands
#     in main without ever being a file the whole tree scan reads. The gate runs the same scanner,
#     lib/work-names.py, over the messages of exactly the commits the push adds: never one already
#     on the remote's default branch or already pushed to the branch's upstream. The organisation is
#     an invented one, handed to the scanner by hash; the registry reader is a stub, so what this
#     Mac's own registry holds cannot decide a case. WN_HASH, WN_READER and wn_fire are defined near
#     the top, beside fire, because the parts that read the checkout use them too.
WN_BROKEN="$TMPROOT/wn-registry-broken.js"
printf 'console.log("not json")\n' > "$WN_BROKEN"
wn_commit(){ git -C "$1" commit -q --allow-empty -m "$2" >/dev/null 2>&1; }
# A repository with a remote whose main holds one commit naming the organisation, already published,
# and a branch cut from it with no upstream yet.
WNB="$TMPROOT/wn-remote.git"; git init -q --bare "$WNB"
RW="$(mkrepo wnames)"; add_scanner "$RW" alpha 0; commit_all "$RW"
wn_commit "$RW" "Old history

quoted Acme-HQ/widget#1 before the scan existed"
git -C "$RW" branch -M main; git -C "$RW" remote add origin "$WNB"
git -C "$RW" push -q origin main >/dev/null 2>&1; git -C "$RW" fetch -q origin >/dev/null 2>&1
git -C "$RW" checkout -q -b feature
wn_commit "$RW" "Add the reader

refs widget#3"
out="$(wn_fire "$RW" "git push -u origin feature")"; rc=$?
[ "$rc" -eq 0 ] && check "#1995 (control) a branch whose new commits are clean is let through, the published one naming it is not judged" ok \
  || check "#1995 (control) a branch whose new commits are clean is let through, the published one naming it is not judged" "exit=$rc out=$out"
wn_commit "$RW" "Quote the refusal

it named acme-hq/widget#4 in the fixture"
named="$(git -C "$RW" rev-parse --short HEAD)"
out="$(wn_fire "$RW" "git push -u origin feature")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "commit $named:3: a work organisation name" <<< "$out" \
  && check "#1995 a new commit whose message names a work organisation stops the push, naming the commit and line" ok \
  || check "#1995 a new commit whose message names a work organisation stops the push, naming the commit and line" "exit=$rc out=$out"
grep -q -F "never write owner/name#123 or name#123" <<< "$out" \
  && check "#2111 and the refusal carries the message check's own remedy" ok \
  || check "#2111 and the refusal carries the message check's own remedy" "out=$out"
grep -q -F "git reset --soft" <<< "$out" \
  && check "#1995 and says how to reword a commit nobody has pushed" ok \
  || check "#1995 and says how to reword a commit nobody has pushed" "out=$out"
grep -q -i "acme-hq" <<< "$out" \
  && check "#1995 and never repeats the name" "out=$out" \
  || check "#1995 and never repeats the name" ok
grep -q "scanner alpha ran" <<< "$out" \
  && check "#1995 a refusal over a message comes before any scanner suite is spent" "out=$out" \
  || check "#1995 a refusal over a message comes before any scanner suite is spent" ok
# Once that commit is on the branch's upstream it has been pushed, and is not this gate's business.
git -C "$RW" push -q -u origin feature >/dev/null 2>&1
wn_commit "$RW" "Follow up

refs widget#5"
out="$(wn_fire "$RW" "git push")"; rc=$?
[ "$rc" -eq 0 ] && check "#1995 a commit already on the upstream is not judged again, only what the push adds" ok \
  || check "#1995 a commit already on the upstream is not judged again, only what the push adds" "exit=$rc out=$out"
# A work REPOSITORY named in a new commit's message, in plain prose, is published by the squash merge
# as surely as an organisation, so it stops the push too (claude-config#2111). The list is the suite's
# fake one, so the name is an invented one.
wn_commit "$RW" "Copy the fixture

from the Halcyon checkout"
named="$(git -C "$RW" rev-parse --short HEAD)"
out="$(wn_fire "$RW" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "commit $named:3: a work repository or owner name" <<< "$out" \
  && check "#2111 a new commit whose message names a listed work repository stops the push" ok \
  || check "#2111 a new commit whose message names a listed work repository stops the push" "exit=$rc out=$out"
grep -q -F "names a work organisation or repository" <<< "$out" \
  && check "#2111 and the refusal says repository" ok \
  || check "#2111 and the refusal says repository" "out=$out"
grep -q -i "halcyon" <<< "$out" \
  && check "#2111 and never repeats the repository" "out=$out" \
  || check "#2111 and never repeats the repository" ok
git -C "$RW" reset -q --hard HEAD~1
# Cannot tell is refused, never passed (L98, L345): the list unreadable stops a clean push.
out="$(WN_FAKE_LIST="$TMPROOT/wn-no-such-list.json" wn_fire "$RW" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "could not judge" <<< "$out" && grep -q -F "work repository list" <<< "$out" \
  && check "#2111 a work repository list that cannot be read stops the push, saying which" ok \
  || check "#2111 a work repository list that cannot be read stops the push, saying which" "exit=$rc out=$out"
# A repository with no remote at all: nothing is published, so every commit is one the push adds.
RN="$(mkrepo wnames-noremote)"; add_scanner "$RN" alpha 0; commit_all "$RN"
wn_commit "$RN" "First

from ACME-HQ/widget#6"
out="$(wn_fire "$RN" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "commit $(git -C "$RN" rev-parse --short HEAD):3:" <<< "$out" \
  && check "#1995 with no remote to compare against, every commit is judged, never none" ok \
  || check "#1995 with no remote to compare against, every commit is judged, never none" "exit=$rc out=$out"
# A command that commits before it pushes: the message it is about to write is not in git yet, so it
# cannot be read, and that is said, never passed.
RC2="$(mkrepo wnames-chain)"; add_scanner "$RC2" alpha 0; commit_all "$RC2"
out="$(wn_fire "$RC2" "git commit -q --allow-empty -m next && git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "not written yet" <<< "$out" \
  && check "#1995 a push chained after its commit is refused, saying the message could not be read yet" ok \
  || check "#1995 a push chained after its commit is refused, saying the message could not be read yet" "exit=$rc out=$out"
# A scanner that cannot judge (here, a registry it cannot read) is no clean push.
out="$(wn_fire "$RC2" "git push" "$WN_BROKEN")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "could not judge" <<< "$out" \
  && check "#1995 messages the scanner could not judge stop the push, saying so" ok \
  || check "#1995 messages the scanner could not judge stop the push, saying so" "exit=$rc out=$out"
# A copy of the gate without the library that reads the messages is no push with clean messages.
WN_NOLIB="$TMPROOT/wn-nolib-hooks"; mkdir -p "$WN_NOLIB/lib"
cp "$H" "$WN_NOLIB/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$WN_NOLIB/lib" push-scope.sh whole-number.sh >/dev/null \
  || check "#2204 push-scope.sh and whole-number.sh could be installed with what they source" "the install refused"
out="$(H="$WN_NOLIB/scanners-before-push.sh" wn_fire "$RC2" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "wn-nolib-hooks/lib/work-names-messages.sh, which reads the messages" <<< "$out" \
  && check "#1995 a gate that cannot load the message reader refuses the push, naming the file" ok \
  || check "#1995 a gate that cannot load the message reader refuses the push, naming the file" "exit=$rc out=$out"

# --- every suite a push adds or changes arms its own wall clock (claude-config#2330). That rule was
#     enforced only by test-suite-deadline.sh, which runs in the full suite, so on 2026-11-05 a suite
#     shipped without it and the miss surfaced in CI about 40 minutes later. The gate asks the same
#     question, through the same lib/suite-arms-check.sh, of each test-*.sh the push adds or
#     changes, as the push delivers it, and of nothing already on the remote's default branch.
DLB="$TMPROOT/dl-remote.git"; git init -q --bare "$DLB"
RD="$(mkrepo deadline)"; add_scanner "$RD" alpha 0
# A suite already published that does not arm: not this push's business until a push changes it.
printf '#!/usr/bin/env bash\necho old\n' > "$RD/tests/test-old.sh"
printf 'readme\n' > "$RD/README.md"
commit_all "$RD"
git -C "$RD" branch -M main; git -C "$RD" remote add origin "$DLB"
git -C "$RD" push -q origin main >/dev/null 2>&1; git -C "$RD" fetch -q origin >/dev/null 2>&1
dl_branch(){ git -C "$RD" checkout -q main; git -C "$RD" checkout -q -B "$1"; }   # $1 = a branch cut fresh from main
dl_armed(){ printf '#!/usr/bin/env bash\n. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || exit 1\nsuite_deadline_arm || exit $?\necho %s\n' "$2" > "$1"; }
DL_WHY="do not source lib/suite-deadline.sh and call suite_deadline_arm"
# Control: a push touching no suite is judged as before, with the unarmed published one left alone.
dl_branch docs; printf 'more\n' >> "$RD/README.md"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin docs")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 whole tree scan(s) passed" <<< "$out" && ! grep -q -F "$DL_WHY" <<< "$out" \
  && check "#2330 (control) a push touching no test suite is let through, the unarmed one already published not judged" ok \
  || check "#2330 (control) a push touching no test suite is let through, the unarmed one already published not judged" "exit=$rc out=$out"
# A push adding a suite that does not arm is refused, naming it, before any scanner is spent.
dl_branch add-unarmed; printf '#!/usr/bin/env bash\necho new\n' > "$RD/payload/hooks/test-new.sh"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin add-unarmed")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-new.sh" <<< "$out" && grep -q -F "$DL_WHY" <<< "$out" \
  && check "#2330 a push adding a suite that does not arm its deadline is refused, naming the suite" ok \
  || check "#2330 a push adding a suite that does not arm its deadline is refused, naming the suite" "exit=$rc out=$out"
grep -q -F "tests/test-old.sh" <<< "$out" \
  && check "#2330 and names only the suites the push adds, never one already published" "out=$out" \
  || check "#2330 and names only the suites the push adds, never one already published" ok
grep -q -F "scan(s) passed" <<< "$out" \
  && check "#2330 and refuses before any scanner suite is spent" "out=$out" \
  || check "#2330 and refuses before any scanner suite is spent" ok
# The same suite, armed, goes through.
dl_branch add-armed; dl_armed "$RD/tests/test-armed.sh" armed; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin add-armed")"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q -F "$DL_WHY" <<< "$out" \
  && check "#2330 a push adding a suite that arms its deadline is let through" ok \
  || check "#2330 a push adding a suite that arms its deadline is let through" "exit=$rc out=$out"
# A push CHANGING a published suite that does not arm is judged too: it is in the push.
dl_branch change-old; printf 'echo changed\n' >> "$RD/tests/test-old.sh"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin change-old")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-old.sh" <<< "$out" \
  && check "#2330 a push changing a suite that does not arm its deadline is refused, naming it" ok \
  || check "#2330 a push changing a suite that does not arm its deadline is refused, naming it" "exit=$rc out=$out"
# The suite is judged as the push DELIVERS it, never as the working copy holds it: arming it in the
# working copy after the commit does not arm what the push carries.
dl_branch tree-only; printf '#!/usr/bin/env bash\necho late\n' > "$RD/tests/test-late.sh"; commit_all "$RD"
dl_armed "$RD/tests/test-late.sh" late
out="$(wn_fire "$RD" "git push -u origin tree-only")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-late.sh" <<< "$out" \
  && check "#2330 the suite is judged as the push delivers it, not as the working copy holds it" ok \
  || check "#2330 the suite is judged as the push delivers it, not as the working copy holds it" "exit=$rc out=$out"
git -C "$RD" checkout -q -- tests/test-late.sh
# A suite that only MENTIONS the deadline in a comment is refused here as the full suite refuses it.
dl_branch comment-only; printf '#!/usr/bin/env bash\n# . lib/suite-deadline.sh\n# suite_deadline_arm\n' > "$RD/tests/test-talk.sh"; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin comment-only")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-talk.sh" <<< "$out" \
  && check "#2330 a suite that only mentions the deadline in comments is refused, as the full suite refuses it" ok \
  || check "#2330 a suite that only mentions the deadline in comments is refused, as the full suite refuses it" "exit=$rc out=$out"
# A push that only DELETES a suite has nothing to judge: the suite is not in the tree it delivers,
# so it can neither arm nor fail to. The push's file list must leave deletions out, or the gate
# fails to read the deleted file and refuses the push as unread (#2341 review). Asked here of a
# committed deletion of an unarmed and of an armed suite. A deletion the command itself commits never
# reaches this check (the work names check above refuses every push chained after its commit), so
# that listing is asked of lib/push-changes.sh directly, in test-push-changes.sh.
dl_branch del-unarmed; git -C "$RD" rm -q tests/test-old.sh; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin del-unarmed")"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q -F "tests/test-old.sh" <<< "$out" && ! grep -q -F "could not be read from the tree" <<< "$out" \
  && check "#2330 a push that only deletes an unarmed suite is let through, the deleted suite not judged" ok \
  || check "#2330 a push that only deletes an unarmed suite is let through, the deleted suite not judged" "exit=$rc out=$out"
git -C "$RD" checkout -q main; dl_armed "$RD/tests/test-keep.sh" keep; commit_all "$RD"
git -C "$RD" push -q origin main >/dev/null 2>&1; git -C "$RD" fetch -q origin >/dev/null 2>&1
dl_branch del-armed; git -C "$RD" rm -q tests/test-keep.sh; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin del-armed")"; rc=$?
[ "$rc" -eq 0 ] && ! grep -q -F "tests/test-keep.sh" <<< "$out" && ! grep -q -F "could not be read from the tree" <<< "$out" \
  && check "#2330 a push that only deletes an armed suite is let through, the deleted suite not judged" ok \
  || check "#2330 a push that only deletes an armed suite is let through, the deleted suite not judged" "exit=$rc out=$out"
# A RENAME is a deletion plus an addition: the old name drops out, and the new one, still unarmed,
# is judged and refused under its new name.
dl_branch rename-unarmed; git -C "$RD" mv tests/test-old.sh tests/test-renamed.sh; commit_all "$RD"
out="$(wn_fire "$RD" "git push -u origin rename-unarmed")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "tests/test-renamed.sh" <<< "$out" && grep -q -F "$DL_WHY" <<< "$out" \
  && ! grep -q -F "tests/test-old.sh" <<< "$out" && ! grep -q -F "could not be read from the tree" <<< "$out" \
  && check "#2330 a push renaming an unarmed suite is refused under its new name, the old name not read" ok \
  || check "#2330 a push renaming an unarmed suite is refused under its new name, the old name not read" "exit=$rc out=$out"
# A listing of the push that git FAILED refuses it (claude-config#2349). lib/push-changes.sh once
# answered it as a push carrying nothing, so this check judged no suite and an unarmed one went on to
# CI. git is a stand in here that fails only that listing; the same push with the real git is the
# add-unarmed case above, refused for the suite itself.
. "$DIR/lib/test_failing_git_listing.sh" || check "#2349 lib/test_failing_git_listing.sh loads" "it is missing"
DL_GITFAIL="$TMPROOT/dl-gitfail"
failing_git_listing "$DL_GITFAIL" committed || check "#2349 the failing git listing stand in is written" "it could not be"
dl_branch list-fails; printf '#!/usr/bin/env bash\necho new\n' > "$RD/payload/hooks/test-new.sh"; commit_all "$RD"
out="$(PATH="$DL_GITFAIL:$PATH" wn_fire "$RD" "git push -u origin list-fails")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "could not list the files this push carries" <<< "$out" && ! grep -q -F "scan(s) passed" <<< "$out" \
  && check "#2349 a push whose file listing git failed is refused, saying the listing failed, before any scanner" ok \
  || check "#2349 a push whose file listing git failed is refused, saying the listing failed, before any scanner" "exit=$rc out=$out"
# A copy of the gate without the shared check refuses the push, naming the file, rather than pass a
# suite nobody judged.
DL_NOLIB="$TMPROOT/dl-nolib-hooks"; mkdir -p "$DL_NOLIB/lib"
cp "$H" "$DL_NOLIB/scanners-before-push.sh"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$DL_NOLIB/lib" push-scope.sh whole-number.sh work-names-messages.sh work-names.py dev-update-registry.js push-changes.sh >/dev/null \
  || check "#2330 the gate's other libraries could be installed for the missing check case" "the install refused"
rm -f "$DL_NOLIB/lib/suite-arms-check.sh"
dl_branch docs
out="$(H="$DL_NOLIB/scanners-before-push.sh" wn_fire "$RD" "git push -u origin docs")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "dl-nolib-hooks/lib/suite-arms-check.sh" <<< "$out" \
  && check "#2330 a gate that cannot load the shared deadline check refuses the push, naming the file" ok \
  || check "#2330 a gate that cannot load the shared deadline check refuses the push, naming the file" "exit=$rc out=$out"
git -C "$RD" checkout -q main

# --- claude-config#3183: a push that adds or changes a test suite also runs the suites that WALK
#     the checkout they sit in, which list no file through git and so were never selected. On
#     2026-11-17 PR #3177 added two absence checks to a suite, this gate let the push through, and
#     CI failed on test-scan-absence-needles.sh, which walks the tree with os.walk. A walker here is
#     a suite whose code finds its checkout through lib/checkout-root.sh and walks a tree, itself or
#     through a program beside it (or in its lib/) that its code names. Every walker in these
#     fixtures FAILS when run, so a run of one is a refusal naming it and never a quiet pass.
add_walker(){   # $1 = repo  $2 = name  $3 = how it walks: named (a program beside it) or inline
  local f="$1/payload/hooks/test-$2.sh"
  printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null)"\n' > "$f"
  if [ "$3" = named ]; then
    printf 'import os\nfor b, d, n in os.walk("."):\n    pass\n' > "$1/payload/hooks/walk-$2.py"
    printf 'python3 "$DIR/walk-%s.py" >/dev/null 2>&1\n' "$2" >> "$f"
  else
    printf 'python3 - <<PY\nimport os\nfor b, d, n in os.walk("."):\n    pass\nPY\n' >> "$f"
  fi
  printf 'echo "walker %s ran"\nexit 1\n' "$2" >> "$f"
  chmod +x "$f"
}
RW="$(pub_repo walkers)"
add_walker "$RW" needles named
add_walker "$RW" inwalk inline
# Controls, each failing if run: one that finds its checkout and walks nothing, one that walks and
# finds no checkout (a suite walking a scratch home of its own), and one that names both only in
# comments, which are not code.
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\necho "rootonly ran"\nexit 1\n' > "$RW/payload/hooks/test-rootonly.sh"
printf '#!/usr/bin/env bash\npython3 -c "import os; list(os.walk(\\"/tmp/x\\"))"\necho "walkonly ran"\nexit 1\n' > "$RW/payload/hooks/test-walkonly.sh"
printf '#!/usr/bin/env bash\n# lib/checkout-root.sh\n# os.walk(\necho "commented ran"\nexit 1\n' > "$RW/payload/hooks/test-commented.sh"
# A walk is a walk however it is spelled (L247): test-bad-byte-locale.sh reads every suite with a find
# over the checkout that prunes .git, and was missed while os.walk was the only spelling read. A find
# over a scratch folder of the suite's own, which prunes no .git, is not a walk of the checkout.
printf '#!/usr/bin/env bash\nROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\nfind "$ROOT" \\( -name .git -o -name worktrees \\) -prune -o -type f -name "test-*.sh" -print >/dev/null\necho "findwalk ran"\nexit 1\n' > "$RW/payload/hooks/test-findwalk.sh"
printf '#!/usr/bin/env bash\nROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\nfind "$STATE" -name "*.txt" -type f >/dev/null\necho "findscratch ran"\nexit 1\n' > "$RW/payload/hooks/test-findscratch.sh"
# A published suite that arms its deadline, for a push that changes it.
dl_armed "$RW/tests/test-published.sh" published
pub_publish "$RW"
# The listing says which walkers a push changing a suite would add, in a line of their own, so the
# floor above (which names the scanners every push runs) is not read as covering them.
_wl="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$RW" | SCANNERS_LIST=1 bash "$H" 2>&1)"
grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-needles.sh' <<< "$_wl" \
  && grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-inwalk.sh' <<< "$_wl" \
  && check "#3183 the listing names each walker, through a program it names and inline, as run when a suite changes" ok \
  || check "#3183 the listing names each walker, through a program it names and inline, as run when a suite changes" "got=$_wl"
grep -q -x 'WHEN-A-SUITE-CHANGES payload/hooks/test-findwalk.sh' <<< "$_wl" \
  && check "#3183 and a walker whose walk is a find over the checkout, pruning .git" ok \
  || check "#3183 and a walker whose walk is a find over the checkout, pruning .git" "got=$_wl"
grep -q -E 'test-(rootonly|walkonly|commented|findscratch)[.]sh' <<< "$_wl" \
  && check "#3183 and none that only finds its checkout, only walks, names both in comments, or finds in a scratch folder" "got=$_wl" \
  || check "#3183 and none that only finds its checkout, only walks, names both in comments, or finds in a scratch folder" ok
grep -q -E '^SUITE payload/hooks/test-(needles|inwalk)[.]sh$' <<< "$_wl" \
  && check "#3183 and never lists a walker among the scanners every push runs" "got=$_wl" \
  || check "#3183 and never lists a walker among the scanners every push runs" ok
# Control: a push changing no suite runs no walker, so each one failing changes nothing.
pub_branch "$RW" docs; printf 'more\n' >> "$RW/README.md"; commit_all "$RW"
out="$(wn_fire "$RW" "git push -u origin docs")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 whole tree scan(s) passed" <<< "$out" \
  && check "#3183 (control) a push changing no suite runs no walker" ok \
  || check "#3183 (control) a push changing no suite runs no walker" "exit=$rc out=$out"
# A push ADDING a suite runs both walkers, and their failure refuses it, naming each.
pub_branch "$RW" add-suite; dl_armed "$RW/tests/test-added.sh" added; commit_all "$RW"
out="$(wn_fire "$RW" "git push -u origin add-suite")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-needles.sh" <<< "$out" && grep -q -F "payload/hooks/test-inwalk.sh" <<< "$out" \
  && grep -q -F "payload/hooks/test-findwalk.sh" <<< "$out" \
  && check "#3183 a push adding a suite runs every walker, and one failing refuses it by name" ok \
  || check "#3183 a push adding a suite runs every walker, and one failing refuses it by name" "exit=$rc out=$out"
grep -q -E 'test-(rootonly|walkonly|commented|findscratch)[.]sh' <<< "$out" \
  && check "#3183 and runs none of the controls" "out=$out" \
  || check "#3183 and runs none of the controls" ok
# A push CHANGING a published suite runs them too: it is the case #3177 was.
pub_branch "$RW" change-suite; printf 'echo more\n' >> "$RW/tests/test-published.sh"; commit_all "$RW"
out="$(wn_fire "$RW" "git push -u origin change-suite")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-needles.sh" <<< "$out" \
  && check "#3183 a push changing a published suite runs the walkers too" ok \
  || check "#3183 a push changing a published suite runs the walkers too" "exit=$rc out=$out"
git -C "$RW" checkout -q main
# A walker the floor names is held to it like a scanner (#1744): one that stops being recognised as
# walking the checkout drops out of what a suite changing push runs, and nothing else would say so.
RFW="$(mkrepo floorwalk)"; add_scanner "$RFW" alpha 0
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\npython3 - <<PY\nimport os\nfor b, d, n in os.walk("."):\n    pass\nPY\nexit 0\n' > "$RFW/payload/hooks/test-pwalk.sh"
chmod +x "$RFW/payload/hooks/test-pwalk.sh"
mkdir -p "$RFW/.claude"
printf '# the whole tree scanners this repo expects\npayload/hooks/test-alpha.sh\nWHEN-A-SUITE-CHANGES payload/hooks/test-pwalk.sh\n' > "$RFW/.claude/scanners-floor.txt"
commit_all "$RFW"
out="$(fire "$RFW" "git push")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "floor of 2" <<< "$out" \
  && check "#3183 a floor naming a walker the gate selects lets the push through" ok \
  || check "#3183 a floor naming a walker the gate selects lets the push through" "exit=$rc out=$out"
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\nexit 0\n' > "$RFW/payload/hooks/test-pwalk.sh"; commit_all "$RFW"
out="$(fire "$RFW" "git push")"; rc=$?
[ "$rc" -eq 2 ] && grep -q -F "payload/hooks/test-pwalk.sh" <<< "$out" \
  && check "#3183 a named walker that stops walking the checkout blocks the push, naming it" ok \
  || check "#3183 a named walker that stops walking the checkout blocks the push, naming it" "exit=$rc out=$out"
# The refusal says how a walker is recognised in the words the rule now has (claude-config#3662), and
# names the one way out a branch has when main stopped selecting the suite after the branch was cut:
# its floor still names the suite, and taking main in removes the line.
grep -q -F "its own code runs lib/checkout-root.sh" <<< "$out" \
  && check "#3662 the refusal says a walker is a suite whose own code runs the helper" ok \
  || check "#3662 the refusal says a walker is a suite whose own code runs the helper" "exit=$rc out=$out"
grep -q -F "bring main into this branch" <<< "$out" \
  && check "#3662 and tells a branch cut before main stopped selecting a suite to bring main in" ok \
  || check "#3662 and tells a branch cut before main stopped selecting a suite to bring main in" "exit=$rc out=$out"
# A walker that already passed on this exact tree is skipped like a scanner, and the line saying what
# ran counts only the walkers that ran: a retry that ran none must not say it included them.
RWP="$(pub_repo walkpass)"
printf '#!/usr/bin/env bash\nREPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/..")"\npython3 - <<PY\nimport os\nfor b, d, n in os.walk("."):\n    pass\nPY\nexit 0\n' > "$RWP/payload/hooks/test-pwalk.sh"
chmod +x "$RWP/payload/hooks/test-pwalk.sh"
pub_publish "$RWP"
pub_branch "$RWP" add-suite; dl_armed "$RWP/tests/test-added.sh" added; commit_all "$RWP"
WPSTATE="$TMPROOT/walkpass-state"
out="$(SCANNERS_STATE_DIR="$WPSTATE" wn_fire "$RWP" "git push -u origin add-suite")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 of those walk the checkout" <<< "$out" \
  && check "#3183 a push adding a suite says the walker it ran" ok \
  || check "#3183 a push adding a suite says the walker it ran" "exit=$rc out=$out"
out="$(SCANNERS_STATE_DIR="$WPSTATE" wn_fire "$RWP" "git push -u origin add-suite")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "nothing was scanned" <<< "$out" && ! grep -q -F "walk the checkout" <<< "$out" \
  && check "#3183 and a retry that skipped it, having passed on this tree, does not say it was included" ok \
  || check "#3183 and a retry that skipped it, having passed on this tree, does not say it was included" "exit=$rc out=$out"
git -C "$RWP" checkout -q main

# --- claude-config#3662: a suite FINDS its checkout only when its own code RUNS lib/checkout-root.sh.
#     The helper's name inside text the suite hands to something else is not a run. Until
#     2026-11-25 any code line naming the helper counted, and the gate took
#     test-slack-drafts-only-gate-runners.sh for a walker on two mentions that are both text: a
#     fixture command it hands the Slack gate names the helper, and a heredoc names a lib program
#     holding that gate's own walk of a folder a command names. It walks nothing of the checkout,
#     and it was the slowest suite the gate ran (85 to 89 seconds of processor time alone, 3 runs
#     on 2026-11-25).
#     Measured 2026-11-25 on main: of the 68 suites whose code names the helper, 66 run it inside a
#     command substitution, and the 2 that never run it are that suite and the sync suite, which
#     copies the helper into a scratch lib by name.
#     One stand in per way the recogniser knows a suite reads the whole tree, so a tightening that
#     drops a real kind fails here by name (L247), beside the shapes that are only text.
RK="$(mkrepo kinds)"; mkdir -p "$RK/payload/hooks/lib"
printf 'import os\nfor b, d, n in os.walk("."):\n    pass\n' > "$RK/payload/hooks/kwalk-beside.py"
printf 'import pathlib\nfor p in pathlib.Path(".").rglob("*.sh"):\n    pass\n' > "$RK/payload/hooks/lib/kwalk-inlib.py"
kind(){   # $1 = name, then the suite's lines, one per argument
  local f="$RK/payload/hooks/test-k-$1.sh"; shift
  { printf '#!/usr/bin/env bash\n'; printf '%s\n' "$@"; printf 'exit 0\n'; } > "$f"; chmod +x "$f"
}
K_RUN='REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"'
K_WALK='python3 -c "import os, sys; list(os.walk(sys.argv[1]))" "$REPO"'
# Every way a walk is spelled, with the helper run inside a command substitution, as the real
# walkers run it.
kind oswalk "$K_RUN" "$K_WALK"
kind rglob "$K_RUN" 'python3 -c "import pathlib, sys; list(pathlib.Path(sys.argv[1]).rglob(sys.argv[2]))" "$REPO" "*.sh"'
kind find "$K_RUN" 'find "$REPO" \( -name .git -o -name worktrees \) -prune -o -type f -print >/dev/null'
kind beside "$K_RUN" 'SCAN="$DIR/kwalk-beside.py"' 'python3 "$SCAN" "$REPO" >/dev/null'
kind inlib "$K_RUN" 'AUDIT="$DIR/lib/kwalk-inlib.py"' 'python3 "$AUDIT" "$REPO" >/dev/null'
# Every way the helper is run: behind a default, in backticks, inside another substitution, as a
# command of its own (alone, after another command, as a condition, on the line after the
# substitution opens), sourced, and through a variable holding its path.
kind default 'REPO="${KIND_ROOT:-$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)}"' "$K_WALK"
kind backtick 'REPO=`bash "$DIR/lib/checkout-root.sh" "$DIR/.."`' "$K_WALK"
kind nested 'REPO="$(bash "$(dirname "$HOOK")/lib/checkout-root.sh" "$(dirname "$HOOK")")"' "$K_WALK"
kind ownline 'bash "$DIR/lib/checkout-root.sh" "$DIR/.." > "$T/root" 2>/dev/null' 'read -r REPO < "$T/root"' "$K_WALK"
kind chained 'cd "$DIR" && bash lib/checkout-root.sh "$DIR/.." > "$T/root"' 'read -r REPO < "$T/root"' "$K_WALK"
kind tested 'if ! bash "$DIR/lib/checkout-root.sh" "$DIR/.." > "$T/root" 2>/dev/null; then exit 0; fi' 'read -r REPO < "$T/root"' "$K_WALK"
kind split 'REPO="$(' '  bash "$DIR/lib/checkout-root.sh" "$DIR/.."' ')"' "$K_WALK"
kind sourced '. "$DIR/lib/checkout-root.sh"' "$K_WALK"
kind heldvar 'HELPER="$DIR/lib/checkout-root.sh"' 'REPO="$(bash "$HELPER" "$DIR/..")"' "$K_WALK"
# The two ways a suite lists the repository's files, which every push runs.
kind lsfiles 'git ls-files "*.sh" >/dev/null'
kind repofiles 'bash "$DIR/lib/repo-files.sh" . "*.sh" >/dev/null'
# Text only. The first is the runners suite's own shape, its line naming the helper copied from
# that suite: commands in a list handed to another gate, and a lib program that walks named in a
# heredoc. The second names the helper every other way that is not a run: among the lib files it
# copies to a scratch folder, in a pattern, and in two messages, and it walks that scratch folder.
kind fixturetext \
  'for c in "bash $T/plain.sh" \' \
  "         \"cat > \$T/h.py <<'EOF'" \
  'print(2)' \
  'EOF' \
  'python3 $T/h.py" "bash $DIR/lib/checkout-root.sh $DIR/.." "source $DIR/lib/checkout-root.sh; ls" \' \
  '         "curl -s https://example.invalid/x"; do' \
  '  run_bash "$c"' \
  'done' \
  "cat > \"\$T/where.py\" <<'PY'" \
  'print("ok" if where == {"kwalk-inlib.py"} else "no")' \
  'PY'
kind nametext \
  'python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$T/lib" kill-tree.sh whole-number.sh \' \
  '  load-average.sh checkout-root.sh >/dev/null' \
  'cp "$DIR/lib/checkout-root.sh" "$T/lib/"' \
  'case "$body" in *"lib/checkout-root.sh"*) uses=yes ;; *) uses=no ;; esac' \
  'no_checkout="this suite is not in a checkout (lib/checkout-root.sh found none above $DIR)"' \
  'check_eq "each suite asks lib/checkout-root.sh" \' \
  '  "yes" "$uses"' \
  'python3 -c "import os, sys; list(os.walk(sys.argv[1]))" "$T/lib"'
commit_all "$RK"
_kl="$(printf '{"tool_name":"Bash","tool_input":{"command":"git push"},"cwd":"%s"}' "$RK" | SCANNERS_LIST=1 bash "$H" 2>&1)"
for _k in oswalk rglob find beside inlib; do
  grep -q -x "WHEN-A-SUITE-CHANGES payload/hooks/test-k-$_k.sh" <<< "$_kl" \
    && check "#3662 a suite that runs the helper and walks the tree ($_k) is still a walker" ok \
    || check "#3662 a suite that runs the helper and walks the tree ($_k) is still a walker" "got=$_kl"
done
for _k in default backtick nested ownline chained tested split sourced heldvar; do
  grep -q -x "WHEN-A-SUITE-CHANGES payload/hooks/test-k-$_k.sh" <<< "$_kl" \
    && check "#3662 a suite that runs the helper another way ($_k) and walks is still a walker" ok \
    || check "#3662 a suite that runs the helper another way ($_k) and walks is still a walker" "got=$_kl"
done
for _k in lsfiles repofiles; do
  grep -q -x "SUITE payload/hooks/test-k-$_k.sh" <<< "$_kl" \
    && check "#3662 a suite that lists the repository's files ($_k) is still a scanner every push runs" ok \
    || check "#3662 a suite that lists the repository's files ($_k) is still a scanner every push runs" "got=$_kl"
done
grep -q 'test-k-fixturetext[.]sh' <<< "$_kl" \
  && check "#3662 a suite naming the helper only in a command it hands another gate is not taken for a walker" "got=$_kl" \
  || check "#3662 a suite naming the helper only in a command it hands another gate is not taken for a walker" ok
grep -q 'test-k-nametext[.]sh' <<< "$_kl" \
  && check "#3662 nor one naming it only as a file to copy, in a pattern and in messages, while walking a scratch folder" "got=$_kl" \
  || check "#3662 nor one naming it only as a file to copy, in a pattern and in messages, while walking a scratch folder" ok
# The stand ins are 16 selected and 2 not, so a listing that came back empty or refused cannot pass
# the two absence checks above unseen (L98).
[ "$(grep -c 'test-k-' <<< "$_kl")" -eq 16 ] \
  && check "#3662 and the listing those were read from names all 16 stand ins that read the tree" ok \
  || check "#3662 and the listing those were read from names all 16 stand ins that read the tree" "got=$_kl"

# --- claude-config#3160: the Slack alert guard is retired, and with it the step that ran its suite
#     before any push changing a file in its folder (#2834). A branch cut before the retirement can
#     still carry such a file; the gate now judges it with the scanners alone, never refusing the
#     push for a guard suite the tree no longer holds. Whether the file belongs is the sync's
#     question (a deletion is not undone by a stale copy), not this gate's.
RG="$(pub_repo retired-guard)"
pub_publish "$RG"
pub_branch "$RG" stale; mkdir -p "$RG/payload/mods/slack-alert-guard/hooks"
printf 'export const x = 1\n' > "$RG/payload/mods/slack-alert-guard/hooks/x.ts"; commit_all "$RG"
out="$(wn_fire "$RG" "git push -u origin stale")"; rc=$?
[ "$rc" -eq 0 ] && grep -q -F "1 whole tree scan(s) passed" <<< "$out" \
  && check "#3160 a push carrying a file in the retired guard's folder runs no guard suite and is judged by the scanners alone" ok \
  || check "#3160 a push carrying a file in the retired guard's folder runs no guard suite and is judged by the scanners alone" "exit=$rc out=$out"
git -C "$RG" checkout -q main

scanners_harness_result
