#!/usr/bin/env bash
# Tests that every merge gate the hooks block registers refuses what stands in front of a push that
# can reach the default branch, a push piped into what runs it, a push behind coproc and an option
# that makes a push send nothing where git does not read it so (claude-config#3772).
#
# Run: bash ~/.claude/hooks/test-merge-push-route-gates-front.sh
#
# Every merge gate the hooks block registers, handed such a push as a hook payload, in the world the
# rows of test-merge-push-route.sh leave (lib/merge-push-route-harness.sh, mpr_world).
#
# test-merge-push-route.sh held every case of this reading, 3,769 checks, until on 2026-12-04 it took
# 752 s on GitHub's runners (725 s on this Mac), past the 600 s line the suite cost guard draws at
# half of run-all-tests.sh's 1,200 second wall limit (claude-config#3575, L315). Its sections are now
# six suites, dealt by their measured cost: test-merge-push-route.sh itself (the reader's answers),
# -gates and -gates-front (the rows of every merge gate the hooks block registers), and -zsh,
# -zsh-gates and -zsh-gates-push (a word only zsh reads in front of a command; the last two hand
# every merge gate each form of it). Every check is as it was, and a comment saying "above" or
# "below" means in whichever of the six holds it. The world they all run in, the throwaway
# repositories and script files and the gates' stand ins, is lib/merge-push-route-harness.sh.

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HOOK_DIR/lib/merge-push-route-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-push-route-harness.sh is missing, so there are no throwaway repositories and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_world
mpr_gates

echo "merge-push-route: every merge gate the hooks block registers, what stands in front of a push (#3772)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
  # What stands in front of a push that can reach the default branch: the forms the fifth review
  # found passing every gate are refused, and a command of the harmless set there is not.
  while IFS='|' read -r repo cmd; do
    [ -n "$cmd" ] || continue
    case "$repo" in FB) repo="$FB" ;; RB) repo="$RB" ;; esac
    out="$(gate "$h" "$repo" "$cmd")"
    if as_merge "$out"; then pass; else fail "$h let through [$cmd]: $out"; fi
  done <<'FRONT'
RB|git reset --hard --pathspec-from-file=/dev/null feature && git push origin main
RB|git branch {-f,main,feature} && git push origin main
FB|git push origin feature:m{ai,xx}n
RB|git branch -u origin/topic && git pull && git push origin main
RB|git worktree add -B main ../wt feature && git push origin main
RB|git symbolic-ref refs/heads/main refs/heads/feature && git push origin main
RB|git -c alias.sync='branch -f main feature' sync && git push origin main
RB|git --attr-source HEAD branch -f main feature && git push origin main
RB|git -c remote.origin.fetch=+refs/heads/topic:refs/heads/main fetch origin && git push origin main
RB|./move.sh; git push origin main
RB|f() { git push origin main; }; git branch -f main feature; f
RB|trap 'git push origin main' EXIT; git branch -f main feature
RB|(sleep 1; git push origin main) & git branch -f main feature
RB|for i in 1; do git push origin main; git branch -f main feature; done
RB|git branch -f main feature && git push origin :
RB|git checkout main && git pull && git push
FRONT
  for c in 'git status && git push origin main' 'git fetch --prune && git push' "cd $OWN && git log --oneline -3 && git push origin HEAD"; do
    out="$(gate "$h" "$OWN" "$c")"
    if refused "$out"; then fail "control: $h refused a push of main behind a command of the harmless set: $c: $out"; else pass; fi
  done
  out="$(gate "$h" "$FB" 'git commit --allow-empty -m x && git push origin feature')"
  if refused "$out"; then fail "control: $h refused a commit in front of a branch pushed to its own name: $out"; else pass; fi
  # A push of main piped into readers of its output is judged by the checkout. Piped into anything
  # else, or with anything run beside it, it is refused.
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    out="$(gate "$h" "$OWN" "$cmd")"
    if refused "$out"; then fail "control: $h refused a push of main piped into readers of its output: [$cmd]: $out"; else pass; fi
  done <<'READERS'
git push origin main | tail -3
git push origin main | tail -n 5
git push origin main 2>&1 | tail -20
git push origin main | head -5
git push origin main | grep -v x
git push origin main | grep -E "a|b"
git push origin main | cat
git push origin main | grep x | tail -2
git push origin main | cut -c1-200
git push origin main | cut -d: -f1
git push origin main 2>&1 | cut -c1-300 | tail -5
git push origin main | wc -l
git push origin main | wc -c
READERS
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    out="$(gate "$h" "$OWN" "$cmd")"
    if as_merge "$out"; then pass; else fail "$h let through [$cmd]: $out"; fi
  done <<'NOREADER'
git push origin main | cut -c1-9 > .git/refs/heads/main
git push origin main | cut --weird
git push origin main | wc --files0-from=own.txt
git push origin main | tail -3 > .git/refs/heads/main
git push origin main | tee x
git push origin main | xargs git branch -f main
git push origin main | (sleep 1; git branch -f main feature)
git push origin main | tail -3 | git update-ref refs/heads/main feature
git push origin main & tail -3
(git push origin main; true) | git branch -f main feature
(sleep 1; git push origin main; true) & git branch -f main feature
if true; then git push origin main; fi | git branch -f main feature
NOREADER
  out="$(gate "$h" "$OWN" 'git push origin main | sh')"
  if refused "$out"; then pass; else fail "$h let through a push of main piped into a shell: $out"; fi
  # A push to the default branch behind coproc, in each form the shell reads it.
  while IFS= read -r form; do
    [ -n "$form" ] || continue
    cmd="${form//@X@/git push origin HEAD:main}"
    out="$(gate "$h" "$FEAT" "$cmd")"
    if as_merge "$out"; then pass; else fail "$h let through [$cmd]: $out"; fi
  done <<< "$COPROC_WORDS"
  out="$(gate "$h" "$FEAT" 'coproc git push origin feature')"
  if refused "$out"; then fail "control: $h refused a branch pushed to its own name by a coproc: $out"; else pass; fi
  # An option that makes a push send nothing, where git does not read it so: taken back by its
  # --no- form, beside a cut short spelling of that form, beside a word the shell fills in, or on
  # a push handed a setting of git's. Real git moved the remote's main for each of the first nine.
  while IFS='|' read -r repo cmd; do
    [ -n "$cmd" ] || continue
    case "$repo" in FEAT) repo="$FEAT" ;; MERGED) repo="$MERGED" ;; esac
    out="$(gate "$h" "$repo" "$cmd")"
    if as_merge "$out"; then pass; else fail "$h let through [$cmd]: $out"; fi
  done <<'UNDONE'
FEAT|git push --dry-run --no-dry-run origin HEAD:main
FEAT|git push -n --no-dry-run origin HEAD:main
FEAT|git push --dry-run --no-dry origin HEAD:main
FEAT|git push --dry-run --no-dr origin HEAD:main
FEAT|git push --dry-run origin HEAD:main --no-dry-run
FEAT|git push --delete --no-delete origin HEAD:main
FEAT|git push -d --no-delete origin HEAD:main
FEAT|git push --delete --no-del origin HEAD:main
MERGED|git push --tags --no-tags
FEAT|git push --dry-run $(echo --no-dry-run) origin HEAD:main
FEAT|git -c x.y=z push --dry-run origin HEAD:main
UNDONE
  # The last of an option and its --no- form decides, so these send nothing and pass as before.
  while IFS='|' read -r repo cmd; do
    [ -n "$cmd" ] || continue
    case "$repo" in FEAT) repo="$FEAT" ;; MERGED) repo="$MERGED" ;; esac
    out="$(gate "$h" "$repo" "$cmd")"
    if refused "$out"; then fail "control: $h refused a push that sends nothing: [$cmd]: $out"; else pass; fi
  done <<'QUIET'
FEAT|git push --dry-run origin HEAD:main
FEAT|git push -n origin feature:main
FEAT|git push --no-dry-run --dry-run origin HEAD:main
FEAT|git push origin HEAD:main --no-dry-run --dry-run
FEAT|git push origin --delete main
FEAT|git push --no-delete --delete origin main
MERGED|git push --tags
MERGED|git push --no-tags --tags
QUIET
done <<< "$merge_gates"
# A merge of a pull request behind each word in front, through the gate that reads its checks: the
# stand in pull request is red, so a merge that is read is refused.
out="$(gate block-red-merge.sh "$FEAT" 'gh pr view 7')"
if refused "$out"; then fail "control: block-red-merge.sh refused a command that only reads the pull request: $out"; else pass; fi
while IFS= read -r form; do
  [ -n "$form" ] || continue
  cmd="${form//@X@/gh pr merge 7 --squash}"
  out="$(gate block-red-merge.sh "$FEAT" "$cmd")"
  if refused "$out"; then pass; else fail "block-red-merge.sh let through a merge of a red pull request: [$cmd]: $out"; fi
done <<< "$FRONT_WORDS"
# The long tail through one gate: the refusal reaches the person in the words that say what to type.
while IFS= read -r cmd; do
  [ -n "$cmd" ] || continue
  out="$(gate block-red-merge.sh "$RB" "$cmd")"
  if refused "$out" && holds "$out" "$TYPE_IT"; then pass; else fail "block-red-merge.sh did not refuse, in the words that say what to type, [$cmd]: $out"; fi
done <<'TAIL'
git commit --allow-empty -m more && git push origin main
git add own.txt && git push
git checkout --pathspec-from-file=/dev/null feature && git push origin HEAD:main
git checkout -B {main,feature} && git push origin main
git switch -C {main,feature} && git push origin main
git branch --set-upstream-to=origin/topic main && git merge && git push origin main
git branch -u origin/topic && git rebase && git push origin main
git config branch.main.merge refs/heads/topic && git pull && git push origin main
git config alias.sync 'branch -f main feature' && git sync && git push origin main
git br -f main feature && git push origin main
sh ./move.sh && git push origin main
source ./move.sh && git push origin main
git fetch origin feature:main && git push origin main
git fetch -u origin && git push
git remote set-head origin -a && git push
git diff --output=.git/config && git push origin main
git status > .git/x && git push origin main
env git status && git push origin main
echo $(git branch -f main feature) && git push origin main
ls *.txt; git push
X=1; git push origin main
while true; do git push origin main; break; done
git push origin main | git branch -f main feature
git push origin main 2>&1 | tail -3 > out.txt
bash -c 'git push origin main'
timeout 60 git push origin main
git -c push.default=matching push origin
git stash && git push origin HEAD
git branch origin/main feature && git push origin origin/main:main
TAIL
# The long tail of an option that makes a push send nothing, through one gate. A push whose
# options are not every one written out in full and known is no dry run and no deletion.
while IFS='|' read -r repo cmd; do
  [ -n "$cmd" ] || continue
  case "$repo" in FEAT) repo="$FEAT" ;; MERGED) repo="$MERGED" ;; esac
  out="$(gate block-red-merge.sh "$repo" "$cmd")"
  if refused "$out" && holds "$out" "the default branch"; then pass; else fail "block-red-merge.sh let through [$cmd]: $out"; fi
done <<'UNDONE_TAIL'
FEAT|git push --dry-run ${X:---no-dry-run} origin HEAD:main
FEAT|git push --dry-run '--no-dry-run' origin HEAD:main
FEAT|git push --dry-run "--no-dry-run" origin HEAD:main
FEAT|git push --dry-run --no-dry-ru{n,n} origin HEAD:main
FEAT|git push --dry-run origin HEAD:main$(echo " --no-dry-run")
FEAT|git push --del --no-delete origin HEAD:main
FEAT|git push -nd --no-delete --no-dry-run origin HEAD:main
FEAT|git push --dry-run --no-dry-run --dry origin HEAD:main
FEAT|git push --rep -n origin HEAD:main
FEAT|X=--no-dry-run; git push --dry-run $X origin HEAD:main
FEAT|GIT_CONFIG_COUNT=0 git push --dry-run origin HEAD:main
FEAT|git --config-env=x.y=Z push -n origin HEAD:main
MERGED|git push --tags --no-tag
MERGED|git push --tags origin --no-tags
MERGED|git push --tags $X
FEAT|git push --dry-run origin "$BRANCH"
FEAT|git push --dry origin HEAD:main
UNDONE_TAIL
out="$(gate block-red-merge.sh "$FEAT" 'git -c x.y=z push --dry-run origin HEAD:main')"
if refused "$out" && holds "$out" "a setting handed to git on the same push"; then pass; else fail "block-red-merge.sh did not name the setting beside a dry run: $out"; fi
while IFS='|' read -r repo cmd; do
  [ -n "$cmd" ] || continue
  case "$repo" in FEAT) repo="$FEAT" ;; MERGED) repo="$MERGED" ;; esac
  out="$(gate block-red-merge.sh "$repo" "$cmd")"
  if refused "$out"; then fail "control: block-red-merge.sh refused a push that sends nothing: [$cmd]: $out"; else pass; fi
done <<'QUIET_TAIL'
FEAT|git push --dry-run --no-verify origin HEAD:main
FEAT|git push --dry-run -o --no-dry-run origin HEAD:main
FEAT|git push --dry-run -- origin HEAD:main
FEAT|git push -nv origin HEAD:main
FEAT|git push --dry-run --verbose --force-with-lease origin HEAD:main
FEAT|git push --dry-run --recurse-submodules no origin HEAD:main
FEAT|git push -d origin main
MERGED|git push origin --tags
FEAT|B=main; git push --dry-run origin HEAD:$B
FEAT|git push --dry-run --no-dry-run origin feature
FEAT|git push --dry-run origin "$(git branch --show-current)"
FEAT|FOO=1 git push --dry-run origin HEAD:main
FEAT|git -C . push --dry-run origin HEAD:main
FEAT|git commit --allow-empty -m x && git push --dry-run origin HEAD:main
QUIET_TAIL
out="$(gate block-red-merge.sh "$RB" 'git push origin main | tee sent.txt; git status')"
if refused "$out" && holds "$out" "a pipe out of the push"; then pass; else fail "block-red-merge.sh did not name the pipe a push of main runs into: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" './push-cd-push.sh')"
if refused "$out" && holds "$out" "push-cd-push.sh" && holds "$out" "$UNPLACED"; then pass
else fail "block-red-merge.sh did not say, naming the script file, that no push of the script can be placed: $out"; fi

mpr_harness_result
