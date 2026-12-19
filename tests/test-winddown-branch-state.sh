#!/usr/bin/env bash
# The branch state scope modes shows in the questions winding down asks Dan (claude-config#3966) is
# read from git and GitHub, never taken from the session's words. Each case here is a real branch in
# a repository this suite builds in a temporary folder and removes, with a bare repository beside it
# standing in for GitHub's copy. GitHub's pull requests are answered by the probe, never the network.
# With a file named as the first argument, every question drawn is also written there, to be read.
# git keeps every push of this suite on this machine. It stays the first line of code and the
# variable is named nowhere else, or the merge gates refuse the suite's run
# (payload/hooks/lib/merge-target.sh).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if ! command -v node >/dev/null 2>&1; then
  echo "SUITE-UNMEASURED node is not installed, so the question could not be drawn"
  exit 0
fi
pass=0; fail=0
check(){ if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
has(){ case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "wanted: $3 / got: $2" ;; esac; }
lacks(){ case "$2" in *"$3"*) check "$1" "did not want: $3 / got: $2" ;; *) check "$1" ok ;; esac; }
is(){ if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "wanted exactly: $3 / got: $2"; fi; }
PROBE="$DIR/winddown-branch-state-probe.ts"
W="$(mktemp -d "${TMPDIR:-/tmp}/winddown-branch-state.XXXXXX")" || exit 1
trap 'rm -rf "$W"' EXIT
# The probe is a .ts file run as it is, which only a Node that strips types can do.
printf 'const one: number = 1\nconsole.log(one)\n' > "$W/can-run.ts"
if [ "$(node "$W/can-run.ts" 2>/dev/null)" != 1 ]; then
  echo "SUITE-UNMEASURED this Node ($(node --version 2>&1)) cannot run a .ts file as it is, so the question could not be drawn"
  exit 0
fi
OUT="${1:-}"
[ -n "$OUT" ] && : > "$OUT"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# A repository on main, pushed, with the branch fix-a in a worktree of its own, pushed too.
ROOT="$W/work"; WT="$W/wt"
git init --quiet --bare --initial-branch=main "$W/origin.git"
git init --quiet --initial-branch=main "$ROOT"
git -C "$ROOT" remote add origin "$W/origin.git"
printf 'one\n' > "$ROOT/README.md"
git -C "$ROOT" add README.md
git -C "$ROOT" commit --quiet -m one
git -C "$ROOT" push --quiet origin main
git -C "$ROOT" worktree add --quiet -b fix-a "$WT"
printf 'a\n' > "$WT/a.txt"
git -C "$WT" add a.txt
git -C "$WT" commit --quiet -m a
git -C "$WT" push --quiet origin fix-a

# draw <title> <branch> <pull requests> <recommend> <reason>
draw(){
  q="$(node "$PROBE" "$ROOT" "$2" "$3" "$4" "$5" 2>&1)"
  [ -n "$OUT" ] && printf '== %s ==\n%s\n\n' "$1" "$q" >> "$OUT"
}

draw "committed and pushed, no pull request" fix-a none "Clean it up" "nothing is left to do on it"
has "a clean branch: the worktree on it is found" "$q" "- On this Mac: the branch is here, with a worktree at "
has "a clean branch: nothing is uncommitted" "$q" "- Not committed: nothing."
has "a clean branch: every commit is on GitHub" "$q" "- Not pushed: nothing, GitHub has every commit."
has "a clean branch: no pull request" "$q" "- Pull request: none."
has "the recommendation and its reason are shown" "$q" 'Claude recommends "Clean it up": nothing is left to do on it.'
lacks "a clean branch: deleting loses nothing, so no loss is claimed" "$q" "Deleting it loses"

printf 'n\n' > "$WT/notes.md"
draw "one file not committed" fix-a none "Leave it as it is" "the notes are not finished"
has "an uncommitted file is counted and named" "$q" "- Not committed: 1 file (notes.md)."
has "and cleaning up says it would be lost" "$q" "Deleting it loses the 1 file not committed, unless saved first."
rm "$WT/notes.md"

# A new folder is read as the finish check reads it: each file in it, never the folder as one file.
mkdir "$WT/drafts"
printf 'n\n' > "$WT/drafts/one.md"
printf 'n\n' > "$WT/drafts/two.md"
draw "a new folder holding two files" fix-a none "Leave it as it is" "the drafts are not finished"
has "each file of a new folder is counted and named" "$q" "- Not committed: 2 files (drafts/one.md, drafts/two.md)."
rm -r "$WT/drafts"

# git quotes a name holding a byte past ASCII, and shows a rename as "old -> new".
ACCENT="caf$(printf '\303\251').md"
printf 'n\n' > "$WT/$ACCENT"
git -C "$WT" mv a.txt renamed.txt
draw "a renamed file, and a file whose name git quotes" fix-a none "Leave it as it is" "the rename is not finished"
has "a rename is shown by its new name, and a quoted name as the file it is" "$q" "- Not committed: 2 files (renamed.txt, $ACCENT)."
git -C "$WT" mv renamed.txt a.txt
rm "$WT/$ACCENT"

for f in b.txt c.txt; do
  printf 'x\n' > "$WT/$f"
  git -C "$WT" add "$f"
  git -C "$WT" commit --quiet -m "$f"
done
draw "two commits not pushed, and a reason that says otherwise" fix-a none "Clean it up" "everything on it is pushed"
has "commits not on GitHub are counted, whatever the session's reason says" "$q" "- Not pushed: 2 commits."
has "and cleaning up says they would be lost" "$q" "Deleting it loses the 2 commits not pushed, unless saved first."
git -C "$WT" push --quiet origin fix-a

draw "an open pull request" fix-a open "Leave it as it is" "a reviewer has it"
has "an open pull request is read from GitHub" "$q" "- Pull request: #40, open."
has "leaving the branch settles nothing about that pull request, whose merge may still delete the branch on GitHub" "$q" "Leave it as it is: the branch and its worktree stay on this Mac. Winding down does not wait on the branch here. This answer settles nothing about pull request #40: once that is merged, Claude may still delete the branch on GitHub."
lacks "and never says nothing is deleted on GitHub" "$q" "nothing is deleted, on this Mac or on GitHub"

draw "a merged pull request" fix-a merged "Clean it up" "its pull request is merged"
has "a merged pull request is read from GitHub, not from the branch's history" "$q" "- Pull request: #40, merged."
has "leaving a merged branch does not keep it on GitHub" "$q" "Claude may still delete the branch on GitHub, as pull request #40 is merged."

MAIN="$(git -C "$ROOT" branch --show-current)"
draw "the repository's main folder is on the branch" "$MAIN" none "Leave it as it is" "another session stands on it"
has "the main folder is told from a worktree" "$q" "- On this Mac: the branch is here, checked out in the repository's main folder, "
has "cleaning up moves the main folder, since it cannot be removed" "$q" " to another branch, then deletes this branch on this Mac."
lacks "and never says a worktree is removed" "$q" "removes its worktree"

git -C "$ROOT" branch never-pushed
draw "a branch never pushed, with no worktree" never-pushed none "Leave it as it is" "it is a spare"
has "a branch GitHub does not have is said so" "$q" "- Not pushed: the whole branch, which is not on GitHub."
has "a branch with no worktree is said so" "$q" "- On this Mac: the branch is here, with no worktree."

# git matches a branch name against the tail of every reference, so GitHub holding only
# feature/fix-a answers a question about fix-a unless the whole reference is asked for.
MAIN_ROOT="$ROOT"; ROOT="$W/tail"
git init --quiet --bare --initial-branch=main "$W/tail-origin.git"
git init --quiet --initial-branch=main "$ROOT"
git -C "$ROOT" remote add origin "$W/tail-origin.git"
printf 'one\n' > "$ROOT/README.md"
git -C "$ROOT" add README.md
git -C "$ROOT" commit --quiet -m one
git -C "$ROOT" push --quiet origin main:refs/heads/feature/fix-a
git -C "$ROOT" branch fix-a
draw "GitHub holds only feature/fix-a, and the branch asked about is fix-a" fix-a none "Leave it as it is" "it was never pushed"
has "a branch never pushed under its own name is not on GitHub, whatever other branch ends with its name" "$q" "- Not pushed: the whole branch, which is not on GitHub."
lacks "and is never given that other branch's commit" "$q" "nothing, GitHub has every commit"
# The finish check asks GitHub through the same reader, by origin or by the repository's address.
on_github(){ node "$PROBE" --on-github "$ROOT" "$1" "$2" 2>&1; }
is "asked of origin, fix-a is not on GitHub where only feature/fix-a is" "$(on_github origin fix-a)" "not on GitHub"
is "asked by the repository's address, the same" "$(on_github "$W/tail-origin.git" fix-a)" "not on GitHub"
has "feature/fix-a itself is found there, with its commit" "$(on_github origin feature/fix-a)" "commit $(git -C "$ROOT" rev-parse HEAD)"
has "a repository that cannot be reached is not read, never not on GitHub" "$(on_github "$W/no-such.git" fix-a)" "not read: "
ROOT="$MAIN_ROOT"

# GitHub's fix-a gains a commit this Mac never fetched, so the commits only here cannot be counted.
git clone --quiet --branch fix-a "$W/origin.git" "$W/elsewhere"
printf 'e\n' > "$W/elsewhere/e.txt"
git -C "$W/elsewhere" add e.txt
git -C "$W/elsewhere" commit --quiet -m e
git -C "$W/elsewhere" push --quiet origin fix-a
draw "GitHub's branch holds a commit this Mac lacks" fix-a none "Clean it up" "everything on it is pushed"
has "a commit only GitHub holds is said with what deleting GitHub's copy loses, and nothing is counted from a commit this Mac lacks" "$q" "- Not pushed: not counted, as GitHub's copy has at least one commit this Mac lacks: deleting that copy loses what only it holds, unless saved first."
has "and cleaning up, which deletes the branch on GitHub, points at that loss" "$q" "so Claude also deletes the branch on GitHub, with the loss said above, or opens and merges a pull request for it."
has "and says that the commits only here were not counted" "$q" "Commits only here were not counted, so deleting it may lose some."
lacks "and gives no number for a commit it did not read" "$q" " 1 commit"

draw "the same, with a merged pull request" fix-a merged "Clean it up" "its pull request is merged"
has "with a merged pull request the loss is said once, in the line of the commits it is about" "$q" "- Not pushed: not counted, as GitHub's copy has at least one commit this Mac lacks: deleting that copy loses what only it holds, unless pull request #40 merged it."
has "leaving a merged branch points at what Claude deleting it on GitHub loses" "$q" "Claude may still delete the branch on GitHub, with the loss said above, as pull request #40 is merged."
has "and so does cleaning it up" "$q" "The branch on GitHub is deleted too, with the loss said above. Commits only here were not counted, so deleting it may lose some."

# Fetched, GitHub's commit is on this Mac, so the commits each side alone holds are counted.
git -C "$ROOT" fetch --quiet origin
draw "fetched: the branch here is one commit behind GitHub's, merged pull request" fix-a merged "Clean it up" "its pull request is merged"
has "a branch behind GitHub's has nothing to push, and GitHub's commit is counted with what deleting GitHub's copy loses" "$q" "- Not pushed: nothing. GitHub's copy has 1 commit the branch here lacks: deleting that copy loses what only it holds, unless pull request #40 merged it."
has "leaving it points at what Claude deleting the branch on GitHub loses" "$q" "Claude may still delete the branch on GitHub, with the loss said above, as pull request #40 is merged."
has "and so does cleaning it up" "$q" "The branch on GitHub is deleted too, with the loss said above."

printf 'm\n' > "$WT/m.txt"
git -C "$WT" add m.txt
git -C "$WT" commit --quiet -m m
draw "diverged: one commit only here, one only on GitHub, merged pull request" fix-a merged "Clean it up" "its pull request is merged"
has "a diverged branch shows both sides, and what deleting GitHub's copy loses" "$q" "- Not pushed: 1 commit. GitHub's copy has 1 commit the branch here lacks: deleting that copy loses what only it holds, unless pull request #40 merged it."
has "and cleaning up points at the loss on GitHub and names the loss here" "$q" "The branch on GitHub is deleted too, with the loss said above. Deleting it loses the 1 commit not pushed, unless saved first."
draw "diverged, with an open pull request" fix-a open "Clean it up" "its checks pass"
has "an open pull request is merged first, so only the commit here is at risk" "$q" "Pull request #40 is merged first, and the branch on GitHub is deleted too. Deleting it loses the 1 commit not pushed, unless saved first."
has "and GitHub's commit is still shown" "$q" "- Not pushed: 1 commit. GitHub's copy has 1 commit the branch here lacks."
lacks "and no commit on GitHub is said to be lost" "$q" "deleting that copy loses"
lacks "and no answer points at a loss that is not said" "$q" "the loss said above"

# GitHub's "Update branch" merges main into a branch's copy there. The commits GitHub's copy then
# holds that the branch here lacks are the merge and main's own, and main's stay on main whatever
# becomes of the branch: the line says what deleting loses without claiming every commit counted.
UP="$W/up"
git -C "$ROOT" worktree add --quiet -b updated "$UP"
printf 'u\n' > "$UP/u.txt"
git -C "$UP" add u.txt
git -C "$UP" commit --quiet -m u
git -C "$UP" push --quiet origin updated
for f in two.txt three.txt; do
  printf 'x\n' > "$ROOT/$f"
  git -C "$ROOT" add "$f"
  git -C "$ROOT" commit --quiet -m "$f"
done
git -C "$ROOT" push --quiet origin "$MAIN"
git -C "$W/elsewhere" fetch --quiet origin
git -C "$W/elsewhere" checkout --quiet -b updated origin/updated
git -C "$W/elsewhere" merge --quiet --no-ff -m "Merge branch 'main' into updated" "origin/$MAIN"
git -C "$W/elsewhere" push --quiet origin updated
git -C "$ROOT" fetch --quiet origin
is "the fixture: GitHub's copy holds 3 commits the branch here lacks" "$(git -C "$ROOT" rev-list --count updated..origin/updated)" 3
is "the fixture: only 1 of them, the merge, is on no other branch" "$(git -C "$ROOT" rev-list --count updated..origin/updated "^origin/$MAIN")" 1
draw "GitHub's copy was updated from main: 3 commits there, 2 of them main's own" updated none "Clean it up" "nothing is left to do on it"
has "the commits GitHub's copy holds are counted as read, and deleting it is said to lose only what no other branch holds" "$q" "- Not pushed: nothing. GitHub's copy has 3 commits the branch here lacks: deleting that copy loses what only it holds, unless saved first."
lacks "and never that all 3 are lost" "$q" "loses them"
has "and cleaning up points at that line" "$q" "so Claude also deletes the branch on GitHub, with the loss said above, or opens and merges a pull request for it."

git -C "$ROOT" remote set-url origin "$W/gone.git"
draw "GitHub cannot be reached" fix-a fails "Leave it as it is" "it cannot be checked now"
has "an unreachable origin is said as not read, with what deleting the branch on GitHub loses" "$q" "). Deleting it on GitHub loses every commit that is only there."
has "which is in the line of the commits not pushed" "$q" "- Not pushed: could not be read ("
has "and cleaning up says commits here may be lost, since none could be counted" "$q" "Its commits not pushed could not be read, so deleting it may lose some."
has "and points at the loss on GitHub" "$q" "The branch on GitHub may be deleted too, if it is there, with the loss said above, as its pull request could not be read."
has "and leaving points at what Claude deleting the branch on GitHub would lose" "$q" "Claude may still delete the branch on GitHub if it is there, with the loss said above, as its pull request could not be read."
has "an unreadable pull request is said as not read" "$q" "- Pull request: could not be read (error connecting to api.github.com)."
lacks "a failed read is never shown as nothing to push" "$q" "nothing, GitHub has every commit"
lacks "a failed read is never shown as no pull request" "$q" "Pull request: none"
has "what this Mac holds is still read" "$q" "- Not committed: nothing."

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
