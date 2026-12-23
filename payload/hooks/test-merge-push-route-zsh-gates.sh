#!/usr/bin/env bash
# Tests for a merge or a push behind a word only zsh reads in front of a command, through every
# merge gate: each form of ZSH_FORMS, its precommand modifiers, repeat and its count, and the head
# of a short form, in front of a merge and a merge by curl (claude-config#3772). The same in front
# of a merging script and a push to the default branch is test-merge-push-route-zsh-gates-push.sh.
#
# Run: bash ~/.claude/hooks/test-merge-push-route-zsh-gates.sh
#
# Every merge gate the hooks block registers, handed such a push as a hook payload, in the world the
# rows of test-merge-push-route.sh leave (lib/merge-push-route-harness.sh, mpr_world). The reader's
# own answers behind the same words are test-merge-push-route-zsh.sh.
#
# test-merge-push-route.sh held every case of this reading, 3,769 checks, until on 2026-12-04 it took
# 752 s on GitHub's runners (725 s on this Mac), past the 600 s line the suite cost guard draws at
# half of run-all-tests.sh's 1,200 second wall limit (claude-config#3575, L315). Its sections are now
# six suites, dealt by their measured cost: test-merge-push-route.sh itself (the reader's answers),
# -gates and -gates-front (the rows of every merge gate the hooks block registers, -gates-front
# dealt again into -gates-front, -gates-pipe and -gates-undone in claude-config#5662), and -zsh,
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
# ZSH_MODIFIERS, the reader's own list of zsh's precommand modifiers, and ZSH_FORMS, each of them
# and each kind of short form with @X@ where the command goes, as test-merge-push-route-zsh.sh
# asks the reader with them.
mpr_zsh_words
mpr_zsh_forms

echo "merge-push-route: each form of a word only zsh reads in front of a merge, through every merge gate (#3772)"

# Through every merge gate: a merge, a merge by curl, a merging script and a push to the default
# branch behind each form are answered as the same command typed bare. The merge and the merge by
# curl are asked here, the merging script and the push in test-merge-push-route-zsh-gates-push.sh.
# What merges nothing behind a word passing every gate is a row of test-merge-push-route-zsh.sh.
while IFS= read -r h; do
  [ -n "$h" ] || continue
  for x in 'gh pr merge 7 --squash' "$CURL_MERGE"; do
    out="$(gate "$h" "$FEAT" "$x")"
    if refused "$out"; then bare=refused; else bare=passed; fi
    # A merge of a pull request a gate can name is refused by the gates whose own check the stand in
    # pull request fails; each of the other three is refused by every gate.
    case "$x" in
      gh*) ;;
      *) if [ "$bare" = refused ]; then pass; else fail "control: $h passed [$x] typed bare: $out"; fi ;;
    esac
    while IFS= read -r form; do
      [ -n "$form" ] || continue
      cmd="${form//@X@/$x}"
      out="$(gate "$h" "$FEAT" "$cmd")"
      if refused "$out"; then got=refused; else got=passed; fi
      if [ "$got" = "$bare" ]; then pass; else fail "$h $got [$cmd] and $bare the same command typed bare: $out"; fi
    done <<< "$ZSH_FORMS"
  done
done <<< "$merge_gates"
out="$(gate block-red-merge.sh "$FEAT" 'gh pr merge 7 --squash')"
if refused "$out"; then pass; else fail "control: block-red-merge.sh passed a merge of a red pull request typed bare, so the rows above compare that merge with nothing: $out"; fi

mpr_harness_result
