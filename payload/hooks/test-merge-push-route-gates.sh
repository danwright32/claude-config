#!/usr/bin/env bash
# Tests that every merge gate the hooks block registers refuses a push that lands another branch on
# the default branch, and passes work committed on the default branch itself (claude-config#3772).
#
# Run: bash ~/.claude/hooks/test-merge-push-route-gates.sh
#
# Every merge gate the hooks block registers, handed such a push as a hook payload, in the world the
# rows of test-merge-push-route.sh leave (lib/merge-push-route-harness.sh, mpr_world).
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

echo "merge-push-route: every merge gate the hooks block registers (#3772)"

case "$merge_gates" in *block-red-merge.sh*) pass ;; *) fail "control: the hooks block lists no block-red-merge.sh as a merge gate: [$merge_gates]" ;; esac
# A script written by a heredoc and run, whose functions push in throwaway repositories named by
# their own arguments. Every push of it stands in a folder nothing can read, and the command
# merges no pull request (claude-config#5151).
# Read outside a command substitution: bash 3.2 cannot parse a heredoc inside one once its body
# holds an unpaired quote.
IFS= read -r -d '' BUILDER_SHAPE <<OUTER || true
mkdir -p $WORK/scratch && cat > $WORK/scratch/probe.sh <<'EOF'
#!/usr/bin/env bash
W="\$(mktemp -d $WORK/scratch/probe.XXXXXX)"
mk(){ git init -q --bare -b main "\$1/bare.git"; git clone -q "\$1/bare.git" "\$1/A" 2>/dev/null; git -C "\$1/A" push -q origin main
}
pub(){ git -C "\$1/A" commit -q --allow-empty -m "\$2"; git -C "\$1/A" push -q origin main; git -C "\$1/A" rev-parse HEAD
}
d="\$W/one"; mk "\$d"; pub "\$d" a >/dev/null
git -C "\$d/A" reset -q --hard HEAD~1; git -C "\$d/A" push -q -f origin main
EOF
bash $WORK/scratch/probe.sh 2>&1 | tail -30
OUTER
BUILDER_SHAPE="${BUILDER_SHAPE%$'\n'}"
UNREAD_CD='behind a cd that cannot be read before the command runs'
UNREAD_PUSH='pushes with its repository named by a cd or a git -C that cannot be read before the command runs'
# The changelog gate refuses every merge before it reads the command when this Mac's dev update
# registry is missing, as it is in the scratch home, so a row about its reading of a command hands
# it a registry that gates no repository.
printf '%s\n' '{"repos":[]}' > "$WORK/registry-none.json"
gate_past_registry() {  # as gate
  ( export CHANGELOG_REGISTRY="$WORK/registry-none.json"; gate "$@" )
}
gate_count=0
while IFS= read -r h; do
  [ -n "$h" ] || continue
  gate_count=$((gate_count + 1))
  out="$(gate "$h" "$FEAT" 'git push origin HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a branch pushed to the default branch: $out"; fi
  out="$(gate "$h" "$FEAT" 'git push origin feature')"
  if refused "$out"; then fail "control: $h refused a branch pushed to its own name: $out"; else pass; fi
  out="$(gate "$h" "$OWN" 'git push origin main')"
  if refused "$out"; then fail "control: $h refused main pushed from a checkout of main: $out"; else pass; fi
  out="$(gate "$h" "$RB" 'git checkout feature && git push origin HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a checkout of a branch then HEAD pushed to the default branch: $out"; fi
  out="$(gate "$h" "$FB" 'git switch main && git merge feature && git push')"
  if as_merge "$out"; then pass; else fail "$h let through a switch to the default branch, a merge and a push: $out"; fi
  out="$(gate "$h" "$FB" 'git checkout main && git reset --hard feature && git push origin main')"
  if as_merge "$out"; then pass; else fail "$h let through the default branch reset to a branch and pushed: $out"; fi
  out="$(gate "$h" "$FEAT" 'B=main; git push origin HEAD:$B')"
  if as_merge "$out"; then pass; else fail "$h let through a push to the default branch named by a variable the command sets: $out"; fi
  out="$(gate "$h" "$FEAT" 'G=git; $G push origin HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a push to the default branch by a program in a variable: $out"; fi
  out="$(gate "$h" "$OWN" "GIT_DIR=$FEAT/.git git push origin HEAD:main")"
  if as_merge "$out"; then pass; else fail "$h let through a push in a repository named by GIT_DIR: $out"; fi
  out="$(gate "$h" "$UP" 'git push upstream HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a branch pushed to main of a remote named upstream: $out"; fi
  out="$(gate "$h" "$UP" 'git push upstream feature')"
  if refused "$out"; then fail "control: $h refused a branch pushed to its own name on a remote named upstream: $out"; else pass; fi
  out="$(gate "$h" "$FEAT" 'B=feature; git push origin $B')"
  if refused "$out"; then fail "control: $h refused a branch in a variable pushed to its own name: $out"; else pass; fi
  out="$(gate "$h" "$FB" 'git checkout -b side && git push -u origin side')"
  if refused "$out"; then fail "control: $h refused a branch made and pushed to its own name: $out"; else pass; fi
  out="$(gate "$h" "$FEAT" './pushmain.sh')"
  if as_merge "$out"; then pass; else fail "$h let through a script that pushes the branch checked out to the default branch: $out"; fi
  out="$(gate "$h" "$FEAT" 'bash pushmain.sh')"
  if as_merge "$out"; then pass; else fail "$h let through the same script handed to bash: $out"; fi
  out="$(gate "$h" "$FEAT" './pushown.sh')"
  if refused "$out"; then fail "control: $h refused a script that pushes the branch to its own name: $out"; else pass; fi
  # A script with a push whose folder cannot be read is refused whole.
  for c in './push-cd-push.sh' 'bash ./push-cd-push.sh' './cd-gone-push.sh' './push-gone-push.sh' './push-norepo-push.sh' \
    './push-dashc-gone.sh' './cd-var-push.sh' './cd-out-push.sh' './pushd-push.sh' './cdpush.sh'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if as_merge "$out"; then pass; else fail "$h let through a script with a push whose folder cannot be read: $c: $out"; fi
  done
  for c in './cd-nopush.sh' './cd-back-push.sh'; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "control: $h refused a script that changes folder and lands nothing: $c: $out"; else pass; fi
  done
  # A push whose folder cannot be read before the command runs.
  out="$(gate "$h" "$FEAT" 'cd "$(git rev-parse --show-toplevel)" && git push origin HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a push to the default branch after a cd to a substitution: $out"; fi
  out="$(gate "$h" "$FEAT" 'cd "$REPO_ROOT" && git push origin HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a push to the default branch after a cd to a variable: $out"; fi
  out="$(gate "$h" "$FEAT" 'git -C "$PWD" push origin HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a push to the default branch with git -C to a variable: $out"; fi
  out="$(gate "$h" "$FEAT" "cd $WORK/no-such-folder; git push origin HEAD:main")"
  if as_merge "$out"; then pass; else fail "$h let through a push to the default branch after a cd to a folder that is not there: $out"; fi
  out="$(gate "$h" "$FEAT" "cd $FEAT && git push origin feature; cd $OWN && git push origin HEAD:main")"
  if as_merge "$out"; then pass; else fail "$h let through pushes in two repositories: $out"; fi
  out="$(gate "$h" "$OWN" "cd $FEAT && git push origin feature")"
  if refused "$out"; then fail "control: $h refused a branch pushed to its own name after a cd that can be read: $out"; else pass; fi
  # Several pushes whose folder cannot be read are refused as that, never as several pull requests
  # of the session's folder (claude-config#5151).
  # Asked past the registry (gate_past_registry), so the changelog gate's answer is its reading of
  # the command and not the registry's.
  for c in "$BUILDER_SHAPE" \
    'd="$(mktemp -d)"; git -C "$d/A" push -q origin main; git -C "$d/A" push -q origin main' \
    'd="$(mktemp -d)"; git -C "$d/A" push -q origin main; git -C "$d/B" push -q origin main; git -C "$d/A" push -q -f origin main'; do
    out="$(gate_past_registry "$h" "$FEAT" "$c")"
    if refused "$out" && holds "$out" "$UNREAD_PUSH" && ! holds "$out" "more than one pull request"; then pass
    else fail "#5151 $h did not refuse pushes whose folder cannot be read as that: [${c:0:90}]: $out"; fi
  done
  # A merge behind a cd nothing can read is refused as that, never judged as the session's pull request.
  for c in 'cd "$X" && gh pr merge 7 --squash' 'cd "$X" && gh pr merge --squash' "cd $WORK/no-such-folder && gh pr merge 7 --squash"; do
    out="$(gate_past_registry "$h" "$FEAT" "$c")"
    if refused "$out" && holds "$out" "$UNREAD_CD"; then pass
    else fail "#5151 $h did not refuse a merge behind a cd nothing can read as that: [$c]: $out"; fi
  done
  # The registry above gates nothing, so a merge in the session's folder is the changelog gate's to
  # let through: the refusals above are of the commands, not of every merge.
  if [ "$h" = require-changelog-tag.sh ]; then
    out="$(gate_past_registry "$h" "$FEAT" 'gh pr merge 7 --squash')"
    if refused "$out"; then fail "control: #5151 $h refused a plain merge in a repository its registry does not gate: $out"; else pass; fi
  fi
  # Short options written in one cluster on the command that moves the default branch.
  out="$(gate "$h" "$FB" 'git branch -fq main feature && git push origin main')"
  if as_merge "$out"; then pass; else fail "$h let through the default branch forced onto a branch by -fq and pushed: $out"; fi
  out="$(gate "$h" "$FB" 'git checkout -qB main feature && git push origin main')"
  if as_merge "$out"; then pass; else fail "$h let through the default branch made again from a branch by -qB and pushed: $out"; fi
  # The option that moves the default branch beside one that only says more, and an option nothing
  # knows on each git command that can move a branch or the checkout.
  while IFS='|' read -r repo cmd; do
    [ -n "$cmd" ] || continue
    case "$repo" in FB) repo="$FB" ;; RB) repo="$RB" ;; esac
    out="$(gate "$h" "$repo" "$cmd")"
    if as_merge "$out"; then pass; else fail "$h let through [$cmd]: $out"; fi
  done <<'FORMS'
FB|git branch -fv main feature && git push origin main
FB|git branch -vf main feature && git push origin main
FB|git branch -fvv main feature && git push origin main
FB|git branch -vM feature main && git push origin main
FB|git branch -f -v main feature && git push origin main
FB|git branch --forc main feature && git push origin main
FB|git checkout --weird main && git push
FB|git switch --weird main && git push origin HEAD
RB|git reset --weird=feature && git push origin main
RB|git rebase --weird=feature && git push origin main
FB|git fetch --refmap=refs/heads/feature:refs/heads/main . feature && git push origin main
FB|git update-ref --weird refs/heads/main feature && git push origin main
FORMS
  out="$(gate "$h" "$FB" 'git checkout --weird feature && git push origin feature')"
  if refused "$out"; then fail "control: $h refused a branch pushed to its own name after an option nothing here knows: $out"; else pass; fi
  # A payload that names no folder is read from the folder the gate runs in.
  out="$(gate_bare "$h" "$FEAT" 'git push origin HEAD:main')"
  if as_merge "$out"; then pass; else fail "$h let through a branch pushed to the default branch when the payload held no cwd: $out"; fi
  out="$(gate_bare "$h" "$FEAT" 'git push origin feature')"
  if refused "$out"; then fail "control: $h refused a branch pushed to its own name when the payload held no cwd: $out"; else pass; fi
  # A push handed to rtk's err, test or summary, or to its proxy as one word.
  for c in 'rtk err git push origin HEAD:main' 'rtk test git push origin HEAD:main' 'rtk summary git push origin HEAD:main' "rtk proxy 'git push origin HEAD:main'"; do
    out="$(gate "$h" "$FEAT" "$c")"
    if as_merge "$out"; then pass; else fail "$h let through a push to the default branch handed to rtk: $c: $out"; fi
  done
  out="$(gate "$h" "$FEAT" 'rtk --config x err git push origin HEAD:main')"
  if refused "$out" && { holds "$out" "an option of rtk's" || holds "$out" "dev update registry"; }; then pass
  else fail "$h let through a push behind an option rtk does not have: $out"; fi
  for c in 'rtk err git push origin feature' "rtk test 'git push origin feature'"; do
    out="$(gate "$h" "$FEAT" "$c")"
    if refused "$out"; then fail "control: $h refused a branch pushed to its own name through rtk: $c: $out"; else pass; fi
  done
done <<< "$merge_gates"
if [ "$gate_count" -ge 2 ]; then pass; else fail "control: fewer than two merge gates were found to ask, so the rows above are about one gate: [$merge_gates]"; fi

mpr_harness_result
