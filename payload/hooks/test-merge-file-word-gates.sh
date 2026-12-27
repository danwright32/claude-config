#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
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
. "$HOOK_DIR/lib/merge-file-word-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/merge-file-word-harness.sh is missing, so there is no world of scripts and no reader to ask. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
mpr_tests_through "$HOOK_DIR/lib/shell-words.py" "$HOOK_DIR/lib/merge-target.sh" "$HOOK_DIR/lib/push-scope.sh" "$HOOK_DIR/lib/merge-first-words.sh" "$HOOK_DIR/lib/script-run-words.sh" "$HOOK_DIR/lib/merge-gates.sh" "$HOOK_DIR/block-red-merge.sh" "$HOOK_DIR/lib/settings-file.sh"
mfw_world

echo "merge-file-word: every merge gate, handed the word as a hook payload (#5403)"

while IFS= read -r h; do
  [ -n "$h" ] || continue
  out="$(gate "$h" "$FEAT" 'git push origin HEAD:main')"
  if refused "$out"; then pass; else fail "control: $h passed the push typed: $out"; fi
  out="$(gate "$h" "$FEAT" 'cat base.txt')"
  if refused "$out"; then fail "control: $h refused a file only read: $out"; else pass; fi
  for cmd in 'bash =(echo git push origin HEAD:main)' 'bash =(echo "git push origin HEAD:main")' 'zsh =(echo git push origin HEAD:main)' \
      'source =(echo git push origin HEAD:main)' '. =(echo git push origin HEAD:main)' 'bash < =(echo git push origin HEAD:main)' \
      'bash <=(echo git push origin HEAD:main)' 'bash =(echo "git pu\x73h origin HEAD:main")' 'bash =(cat push.sh)' \
      'bash ${:-=(echo git push origin HEAD:main)}' 'source ${x:+=(echo git push origin HEAD:main)}' 'bash < ${x/a/=(echo git push origin HEAD:main)}' \
      'cat ${:-=(git push origin HEAD:main)}' 'eval "bash \${:-=(echo git push origin HEAD:main)}"' 'zsh -c "cat \${:-=(git push origin HEAD:main)}"' \
      '( : ${x:-=(echo a } ); git push origin HEAD:main # } )' '( : ${x:-<(echo a } ); git push origin HEAD:main # } )' \
      'x==(git push origin HEAD:main)' 'eval "cat \${(f):-=(git push origin HEAD:main)}"' \
      '( : ${x:-<(echo a } ); echo git push origin HEAD:main | bash # }'; do
    out="$(gate "$h" "$FEAT" "$cmd")"
    if refused "$out"; then pass; else fail "$h passed [$cmd] and refused the same push typed: $out"; fi
  done
  for cmd in 'cat =(echo git push origin HEAD:main)' 'bash plain.sh =(echo data)' 'diff =(sort a.txt) =(sort b.txt)' \
      'cat ${:-=(echo git push origin HEAD:main)}' '( : ${x:-<(echo a } ); git status # } )' '( : ${x:-<(echo a } ); git status # }'; do
    out="$(gate "$h" "$FEAT" "$cmd")"
    if refused "$out"; then fail "$h refused [$cmd], where no shell runs the word: $out"; else pass; fi
  done
done <<< "$merge_gates"

mpr_harness_result
