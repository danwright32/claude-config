#!/usr/bin/env bash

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
mpr_tests_through "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/lib/settings-file.sh" "$HOOK_DIR/require-changelog-tag.sh"

echo "merge-push-route: every merge gate the hooks block registers, a push piped into what runs it and a push behind coproc (#3772)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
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
  while IFS= read -r form; do
    [ -n "$form" ] || continue
    cmd="${form//@X@/git push origin HEAD:main}"
    out="$(gate "$h" "$FEAT" "$cmd")"
    if as_merge "$out"; then pass; else fail "$h let through [$cmd]: $out"; fi
  done <<< "$COPROC_WORDS"
  out="$(gate "$h" "$FEAT" 'coproc git push origin feature')"
  if refused "$out"; then fail "control: $h refused a branch pushed to its own name by a coproc: $out"; else pass; fi
done <<< "$merge_gates"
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
out="$(gate block-red-merge.sh "$RB" 'git push origin main | tee sent.txt; git status')"
if refused "$out" && holds "$out" "a pipe out of the push"; then pass; else fail "block-red-merge.sh did not name the pipe a push of main runs into: $out"; fi
out="$(gate block-red-merge.sh "$FEAT" './push-cd-push.sh')"
if refused "$out" && holds "$out" "push-cd-push.sh" && holds "$out" "$UNPLACED"; then pass
else fail "block-red-merge.sh did not say, naming the script file, that no push of the script can be placed: $out"; fi

mpr_harness_result
