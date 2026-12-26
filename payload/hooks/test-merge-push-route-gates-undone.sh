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

echo "merge-push-route: every merge gate the hooks block registers, an option that makes a push send nothing (#3772)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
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

mpr_harness_result
