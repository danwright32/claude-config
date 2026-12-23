#!/usr/bin/env bash
# Tests for a push that lands another branch on the default branch (claude-config#3772). The shared
# reader (lib/merge-target.sh) reads a git push whose destination is the remote's default branch,
# and one that sends there what is not the default branch's own work is a merge whose pull request
# nothing can name, so every gate refuses it by the path it already has for an API merge it cannot
# name (mt_api_merge_untold). Work committed on the default branch itself is pushed as before.
#
# Run: bash ~/.claude/hooks/test-merge-push-route.sh
#
# The reader's answers, asked of the library itself in throwaway repositories with a bare
# repository standing in for the remote, with its tools on PATH and with nothing able to read the
# command. Each repository and script file is made by the harness function named where it is made,
# so the rows on either side of it read the state they always read.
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
if [ -n "$(git -C "$WORK/remote.git" rev-parse --verify -q refs/heads/main)" ]; then pass; else
  fail "control: the stand in remote holds no main, so no row below pushes anywhere"; fi

echo "merge-push-route: another branch pushed to the default branch (#3772)"

mpr_make_feat
lands "$FEAT" 'git push origin HEAD:main' 'feature' "the branch checked out pushed to main"
lands "$FEAT" 'git push origin feature:main' 'feature' "a named branch pushed to main"
lands "$FEAT" 'git push origin feature:refs/heads/main' 'feature' "a named branch pushed to main by its full name"
lands "$FEAT" 'git push origin feature:heads/main' 'feature' "a named branch pushed to main written heads/main"
lands "$FEAT" 'git push origin HEAD:heads/main' 'feature' "the branch checked out pushed to main written heads/main"
lands "$FEAT" 'git push origin +feature:main' 'feature' "a named branch forced onto main"
lands "$FEAT" 'git push -u origin HEAD:main' 'feature' "the same push with an option in front"
lands "$FEAT" 'git push origin feature:feature HEAD:main' 'feature' "a push to main beside a push to the branch's own name"
lands "$FEAT" 'echo start && git push origin HEAD:main' 'feature' "the push after another command"
lands "$FEAT" 'if true; then git push origin HEAD:main; fi' 'feature' "the push inside an if"
lands "$WORK" "git -C $FEAT push origin HEAD:main" 'feature' "the push with its repository named by git -C"
lands "$WORK" 'cd feat && git push origin HEAD:main' 'feature' "the push after a cd into the repository"
nomerge "$FEAT" 'git push origin feature' "a branch pushed to its own name"
nomerge "$FEAT" 'git push -u origin HEAD' "the branch checked out pushed to its own name"
nomerge "$FEAT" 'git push' "a push that names nothing, from a branch"
nomerge "$FEAT" 'git push origin HEAD:refs/heads/feature' "the branch pushed to its own name in full"
nomerge "$FEAT" 'git push --dry-run origin HEAD:main' "a dry run"
nomerge "$FEAT" 'git push -n origin feature:main' "a dry run by its short option"
nomerge "$FEAT" 'git push origin HEAD:refs/tags/v1' "a push to a tag"
nomerge "$FEAT" 'echo "git push origin HEAD:main"' "a push that is only written out"
nomerge "$FEAT" 'git commit -m "push origin HEAD:main later"' "a commit whose message names the push"
nomerge "$FEAT" 'git log --oneline origin/main..HEAD' "a command that only reads"
( MT_SESSION_DIR=""
  if mt_is_pr_merge "git -C $FEAT push origin HEAD:main" || mt_runs_merge "git -C $FEAT push origin HEAD:main"; then exit 1; fi ) \
  && pass || fail "a caller that hands no session directory had a push read for it"

# A detached checkout is no branch, and what it sends to main is not known to be main's own.
mpr_make_det
lands "$DET" 'git push origin HEAD:main' 'no branch' "a detached checkout pushed to main"

# Nothing new: a branch level with the remote's main sends it nothing.
mpr_make_level
nomerge "$LEVEL" 'git push origin HEAD:main' "a branch that holds nothing main lacks"

echo "merge-push-route: the default branch's own work (#3772)"

mpr_make_own
nomerge "$OWN" 'git push origin main' "main pushed from a checkout of main"
nomerge "$OWN" 'git push' "a push that names nothing, from main"
nomerge "$OWN" 'git push origin HEAD' "HEAD pushed from main"
nomerge "$OWN" 'git push origin HEAD:main' "HEAD pushed to main from main"
nomerge "$OWN" 'git push -u origin main' "main pushed with an option in front"
front "$OWN" 'git add own.txt && git commit -m more && git push origin main' "a commit and a push of main in one command"
front "$OWN" 'git merge --ff-only origin/main && git push origin main' "main brought level with the remote's main, then pushed"
front "$OWN" 'git pull --rebase origin main && git push origin main' "main rebased on the remote's main, then pushed"
front "$OWN" 'git pull && git push' "a pull and a push that name nothing"
front "$OWN" 'git merge FETCH_HEAD && git push origin main' "a merge of what was last fetched, which is read as the remote's main, then a push"
front "$OWN" 'git merge --ff-only FETCH_HEAD && git push' "the same with a fast forward and a push that names nothing"
# A branch made where main stands holds nothing of its own, and cannot be told from one main was
# fast forwarded to, so it is not refused: the limit this reading states.
mpr_stand_branch_on_own
nomerge "$OWN" 'git push origin main' "main pushed while a branch stands on its newest commit"

echo "merge-push-route: a branch merged into the default branch here, then pushed (#3772)"

mpr_make_merged
lands "$MERGED" 'git merge topic && git push origin main' "$TYPE_IT" "a merge and a push of main in one command"
lands "$MERGED" 'git merge --no-ff -m "land it" topic && git push' "$TYPE_IT" "the same with a message and a push that names nothing"
lands "$MERGED" 'git pull origin topic && git push origin main' "$TYPE_IT" "a pull of another branch and a push of main in one command"
nomerge "$MERGED" 'git merge topic' "a merge with no push"
mpr_land_topic_in_merged
lands "$MERGED" 'git push origin main' 'topic' "main pushed after a merge commit brought a branch in"
lands "$MERGED" 'git push' 'topic' "the same by a push that names nothing"
# A branch already on the remote under its own name, fast forwarded into main here.
mpr_make_ff
lands "$FF" 'git push origin main' 'origin/pushed' "main pushed after it was fast forwarded to a branch the remote holds"
# Pushes that send every branch send main its own name.
nomerge "$FEAT" 'git push --all origin' "every branch pushed, where main holds nothing new"
lands "$MERGED" 'git push --all origin' 'topic' "every branch pushed, where main holds a merged branch"

echo "merge-push-route: the command moves the checkout or a branch before its push (#3772)"

# A command in front of a push that can reach the default branch is refused unless it is of the
# harmless set, and what it would move is not read: the checkout as it stands when the gates run
# is not what the push will find.
# RB stands on main, level with the remote, beside a branch with a commit of its own and a branch
# the remote holds. FB stands on that branch.
mpr_make_moved
if [ -n "$(git -C "$RB" rev-parse --verify -q refs/remotes/origin/topic)" ]; then pass; else
  fail "control: the stand in clone holds no origin/topic, so the rows that name it measure nothing"; fi
lands "$RB" 'git checkout feature && git push origin HEAD:main' "$TYPE_IT" "a checkout of a branch, then HEAD pushed to main"
lands "$RB" 'git switch feature; git push origin HEAD:main' "$TYPE_IT" "a switch to a branch, then HEAD pushed to main"
lands "$RB" 'git checkout -b side feature && git push origin HEAD:main' "$TYPE_IT" "a branch made from another and checked out, then HEAD pushed to main"
lands "$FB" 'git switch main && git merge feature && git push' "$TYPE_IT" "a switch to main, a merge, and a push that names nothing"
lands "$FB" 'git checkout main && git merge --ff-only feature && git push' "$TYPE_IT" "the same with a fast forward"
lands "$FB" 'git checkout main; git merge feature; git push origin HEAD' "$TYPE_IT" "the same with HEAD pushed"
lands "$FB" 'git checkout main && git merge feature && git push origin' "$TYPE_IT" "the same with only the remote named"
lands "$FB" 'git checkout main && git merge - && git push' "$TYPE_IT" "a merge of the branch checked out before, by its dash"
lands "$FB" 'git checkout main && git merge @{-1} && git push' "$TYPE_IT" "a merge of the branch checked out before, by its number"
lands "$FB" $'git checkout main\ngit merge feature\ngit push' "$TYPE_IT" "the three commands on lines of their own"
lands "$FB" 'git stash; git checkout main; git merge feature; git push; git checkout -' "$TYPE_IT" "the push between two checkouts"
lands "$WORK" 'cd fb && git checkout main && git merge feature && git push' "$TYPE_IT" "the same after a cd into the repository"
lands "$WORK" "git -C $FB checkout main && git -C $FB merge feature && git -C $FB push" "$TYPE_IT" "the same with the repository named by git -C"
# The local default branch moved onto another branch's commits, then pushed.
lands "$FB" 'git checkout main && git rebase feature && git push origin main' "$TYPE_IT" "main rebased onto a branch, then pushed"
lands "$FB" 'git checkout main && git reset --hard feature && git push origin main' "$TYPE_IT" "main reset to a branch, then pushed"
lands "$FB" 'git branch -f main feature && git push origin main' "$TYPE_IT" "main forced onto a branch, then pushed"
lands "$FB" 'git fetch . feature:main && git push origin main' "$TYPE_IT" "main fetched from a branch, then pushed"
lands "$FB" 'git checkout -B main feature && git push origin main' "$TYPE_IT" "main made again from a branch, then pushed"
lands "$FB" 'git update-ref refs/heads/main feature && git push origin main' "$TYPE_IT" "main written as a branch's commit, then pushed"
# The same with the short options written in one cluster, which git reads letter by letter, the
# letter that takes a value taking the rest of the cluster or the next word.
lands "$FB" 'git branch -fq main feature && git push origin main' "$TYPE_IT" "main forced onto a branch by -fq, then pushed"
lands "$FB" 'git branch -qf main feature && git push origin main' "$TYPE_IT" "main forced onto a branch by -qf, then pushed"
lands "$FB" 'git checkout -qB main feature && git push origin main' "$TYPE_IT" "main made again from a branch by -qB, then pushed"
lands "$FB" 'git checkout -fB main feature && git push origin main' "$TYPE_IT" "main made again from a branch by -fB, then pushed"
lands "$FB" 'git checkout -mB main feature && git push origin main' "$TYPE_IT" "main made again from a branch by -mB, then pushed"
lands "$FB" 'git checkout -qBmain feature && git push origin main' "$TYPE_IT" "main made again by -qB with its name in the cluster, then pushed"
# Where the name made decides the answer, so a name cut wrongly out of its cluster shows.
lands "$RB" 'git checkout -qbside feature && git push origin HEAD:main' "$TYPE_IT" "a branch made by -qb with its name in the cluster, then HEAD pushed to main"
lands "$RB" 'git switch -qcside feature && git push origin HEAD:main' "$TYPE_IT" "a branch made by switch -qc with its name in the cluster, then HEAD pushed to main"
# A branch made again is read as moved onto the branch named after it, so that branch is in the
# sentence, and with no branch after it HEAD pushed goes to the name cut out of the cluster.
lands "$RB" 'git checkout -qBside feature && git push origin HEAD:main' "$TYPE_IT" "a branch made again by -qB with its name in the cluster, then HEAD pushed to main"
lands "$RB" 'git switch -qCside feature && git push origin HEAD:main' "$TYPE_IT" "a branch made again by switch -qC with its name in the cluster, then HEAD pushed to main"
front "$RB" 'git checkout -qBside && git push origin HEAD' "a branch made again by -qB with its name in the cluster, then HEAD pushed to that name"
front "$RB" 'git switch -qCside && git push origin HEAD' "a branch made again by switch -qC with its name in the cluster, then HEAD pushed to that name"
lands "$FB" 'git switch -qC main feature && git push origin main' "$TYPE_IT" "main made again from a branch by switch -qC, then pushed"
lands "$FB" 'git switch -fC main feature && git push origin main' "$TYPE_IT" "main made again from a branch by switch -fC, then pushed"
lands "$FB" 'git switch --force-create=main feature && git push origin main' "$TYPE_IT" "main made again by --force-create=main, then pushed"
lands "$FB" 'git branch -fm feature main && git push origin main' "$TYPE_IT" "a branch renamed to main by -fm, then pushed"
lands "$FB" 'git branch -Mq feature main && git push origin main' "$TYPE_IT" "a branch renamed to main by -Mq, then pushed"
lands "$FB" 'git branch -cf feature main && git push origin main' "$TYPE_IT" "a branch copied to main by -cf, then pushed"
lands "$FB" 'git checkout -qB main && git push origin main' 'main' "main made again by -qB from the branch checked out, then pushed"
lands "$FB" 'git branch -qf main && git push origin main' 'main' "main forced by -qf onto the branch checked out, then pushed"
lands "$RB" 'git checkout --detach feature && git push origin HEAD:main' "$TYPE_IT" "a branch checked out detached, then HEAD pushed to main"
lands "$RB" 'git switch --detach feature && git push origin HEAD:main' "$TYPE_IT" "the same by git switch"
nomerge "$FB" 'git checkout -qf feature && git push origin feature' "a cluster of options that moves no branch, then a push of the branch"
nomerge "$FB" 'git branch -qd gone; git push origin feature' "a cluster that deletes a branch, then a push of the branch"
# The command in front is refused as a whole, so an option that only says more beside the one that
# moves the branch, in the cluster or apart, lets nothing through.
lands "$FB" 'git branch -fv main feature && git push origin main' "$TYPE_IT" "main forced onto a branch by -fv, then pushed"
lands "$FB" 'git branch -vf main feature && git push origin main' "$TYPE_IT" "main forced onto a branch by -vf, then pushed"
lands "$FB" 'git branch -fvv main feature && git push origin main' "$TYPE_IT" "main forced onto a branch by -fvv, then pushed"
lands "$FB" 'git branch -vM feature main && git push origin main' "$TYPE_IT" "a branch renamed to main by -vM, then pushed"
lands "$FB" 'git branch -fv main feature; git push origin main' "$TYPE_IT" "main forced by -fv, then pushed after a semicolon"
lands "$FB" 'git branch -f -v main feature && git push origin main' "$TYPE_IT" "main forced by -f with -v after it, then pushed"
lands "$FB" 'git branch -v --force main feature && git push origin main' "$TYPE_IT" "main forced by --force with -v before it, then pushed"
lands "$FB" 'git branch -f main feature -v && git push origin main' "$TYPE_IT" "main forced by -f with -v after the names, then pushed"
lands "$FB" 'git branch -v -M feature main && git push origin main' "$TYPE_IT" "a branch renamed to main by -M with -v before it, then pushed"
lands "$FB" 'git branch -M feature main -v && git push origin main' "$TYPE_IT" "a branch renamed to main by -M with -v after the names, then pushed"
lands "$FB" 'git fetch -fu . feature:main && git push origin main' "$TYPE_IT" "main fetched from a branch with a cluster of options, then pushed"
lands "$FB" 'git fetch --depth 1 . feature:main && git push origin main' "$TYPE_IT" "the same with an option whose value is the next word"
# An option nothing knows changes nothing either: the command in front is not of the harmless set
# with it or without it, and the sentence says to run the push apart. One for each git command
# that can move a branch or the checkout.
lands "$FB" 'git branch --forc main feature && git push origin main' "$TYPE_IT" "a branch option cut short, then main pushed"
lands "$FB" 'git branch -fz main feature && git push origin main' "$TYPE_IT" "a letter git branch does not have in a cluster with -f, then main pushed"
lands "$FB" 'git checkout --weird main && git push' "$TYPE_IT" "a checkout with an option nothing here knows, then a push that names nothing"
lands "$FB" 'git switch --weird main && git push origin HEAD' "$TYPE_IT" "a switch with an option nothing here knows, then HEAD pushed"
lands "$RB" 'git reset --weird=feature && git push origin main' "$TYPE_IT" "a reset with an option nothing here knows, then main pushed"
lands "$RB" 'git rebase --weird=feature && git push origin main' "$TYPE_IT" "a rebase with an option nothing here knows, then main pushed"
lands "$RB" 'git rebase --root --onto feature && git push origin main' "$TYPE_IT" "a rebase from the root, then main pushed"
lands "$FB" 'git fetch --refmap=refs/heads/feature:refs/heads/main . feature && git push origin main' "$TYPE_IT" "a fetch whose names are written by --refmap, then main pushed"
lands "$FB" 'git update-ref --weird refs/heads/main feature && git push origin main' "$TYPE_IT" "an update-ref with an option nothing here knows, then main pushed"
lands "$FB" 'git checkout --track origin/topic && git push' "$TYPE_IT" "a checkout that names its branch for the remote's, then a push that names nothing"
lands "$FB" 'git switch -t origin/topic && git push origin HEAD' "$TYPE_IT" "the same by git switch -t"
lands "$FB" 'git branch $FLAGS main feature && git push origin main' "$TYPE_IT" "a variable among the words of git branch, then main pushed"
lands "$FB" 'git fetch $HOW . feature && git push origin main' "$TYPE_IT" "a variable among the words of git fetch, then main pushed"
# Two options that git reads as two different commands are refused the same way.
lands "$FB" 'git branch -f --list main feature && git push origin main' "$TYPE_IT" "main forced with --list beside it, then pushed"
lands "$FB" 'git branch --show-current -f main feature && git push origin main' "$TYPE_IT" "main forced with --show-current before it, then pushed"
lands "$FB" 'git checkout -p -B main feature && git push origin main' "$TYPE_IT" "main made again with -p beside it, then pushed"
lands "$RB" 'git rebase --abort feature && git push origin main' "$TYPE_IT" "a rebase ended with a branch named beside it, then main pushed"
# What stands in front does not decide a push to a branch named in full that is not the default
# branch: it passes. In front of a push that can reach the default branch, an option git has makes
# a command no more harmless than one nothing knows: a fetch with options its row does not name is
# refused, and so is a rebase, a branch listing, a checkout, a reset or an update-ref.
nomerge "$FB" 'git checkout --weird feature && git push origin feature' "an option nothing here knows, then a branch pushed to its own name"
front "$FB" 'git fetch --weird origin && git push' "a fetch with an option nothing here knows, then a push that names nothing from a branch"
nomerge "$FB" 'git fetch --prune --tags -j 4 origin && git push origin feature' "a fetch with options git has, then a branch pushed to its own name"
front "$OWN" 'git fetch -p --jobs=4 --depth 1 origin && git push origin main' "a fetch with options git has, then main pushed from main"
front "$OWN" 'git rebase --autostash -Skey --strategy-option theirs origin/main && git push origin main' "main rebased on the remote's main with options git has, then pushed"
front "$OWN" 'git branch -vv --sort=-committerdate --contains HEAD && git push origin main' "branches listed with options git has, then main pushed"
front "$OWN" 'git checkout -q --no-guess --conflict diff3 main && git push' "main checked out with options git has, then a push that names nothing"
front "$OWN" 'git reset -q --mixed --no-refresh HEAD && git push origin main' "a reset to HEAD with options git has, then main pushed"
front "$OWN" 'git update-ref -m note --no-deref refs/heads/side origin/main && git push origin main' "another name written with options git has, then main pushed"
# Which word is git is the shared reading's to say, asked about the word alone: git behind a path,
# a wrapper or another program's name is no command of the harmless set, and the ask leaves the
# push's own words as they were read.
front "$OWN" '/usr/bin/git status && git push origin main' "git named by its path in front of a push of main"
front "$OWN" './git status && git push origin main' "a program named git in this folder in front of a push of main"
front "$OWN" 'env git log -1 && git push origin main' "git run through env in front of a push of main"
front "$OWN" 'legit status && git push origin main' "a program whose name only holds the letters git in front of a push of main"
nomerge "$OWN" '"git" status && git push origin main' "git written in quotes in front of a push of main"
lands "$FB" 'git push origin feature:main | git log -1' 'feature' "a branch pushed to main and piped into a git command that only reads"
# The ask itself, with a push's words held as a caller holds them and no answer kept yet.
PS_RUN_SUB=push; PS_RUN_ACT=""; PS_RUN_ARGS=(origin feature:main); MT__PUSH_GIT_WORD=""
if mt__push_is_git git && [ "$PS_RUN_SUB ${PS_RUN_ARGS[*]}" = "push origin feature:main" ]; then pass; else
  fail "asking whether a word is git did not answer yes, or did not put the caller's reading of its push back: $PS_RUN_SUB ${PS_RUN_ARGS[*]}"; fi
MT__PUSH_GIT_WORD=""
if mt__push_is_git /usr/bin/git || mt__push_is_git gitk || mt__push_is_git env; then fail "a path to git, another program's name or a wrapper was taken for the program git"; else pass; fi
nomerge "$OWN" 'git checkout -b side --track origin/main && git push -u origin side' "a branch made with --track and its name, then pushed to its own name"
lands "$RB" 'git rebase feature && git push origin main' "$TYPE_IT" "from main: a rebase onto a branch, then a push"
lands "$RB" 'git reset --hard feature && git push' "$TYPE_IT" "from main: a reset to a branch, then a push that names nothing"
lands "$RB" 'git reset --hard origin/topic && git push' "$TYPE_IT" "from main: a reset to a branch the remote holds"
lands "$RB" 'git rebase origin/topic && git push' "$TYPE_IT" "from main: a rebase onto a branch the remote holds"
lands "$RB" 'git rebase --onto feature main && git push origin main' "$TYPE_IT" "from main: a rebase with --onto a branch"
lands "$RB" 'git branch -M feature main && git push origin main' "$TYPE_IT" "a branch renamed to main, then pushed"
# Where the words do not say which branch is checked out, or what a name will hold, nothing can be
# read before the command runs.
lands "$RB" 'git checkout - && git push origin HEAD:main' 'command of its own' "a checkout of the branch before, then HEAD pushed to main"
lands "$RB" 'git checkout - && git push' 'command of its own' "the same with a push that names nothing"
lands "$FB" 'git checkout - && git push' 'command of its own' "the same from a branch, where the branch before may be main"
lands "$RB" 'git switch "$B" && git push' 'command of its own' "a switch to a variable, then a push that names nothing"
lands "$RB" 'git branch landing feature && git push origin landing:main' 'command of its own' "a branch made in the command, then pushed to main"
lands "$RB" 'git checkout -b landing feature && git push origin landing:main' 'command of its own' "a branch made and checked out in the command, then pushed to main by its name"
lands "$RB" 'git checkout - && git branch -f main && git push origin main' "$TYPE_IT" "main forced onto a checkout the words do not name, then pushed"
lands "$RB" 'git fetch origin && git push origin origin/topic:main' 'topic' "a fetch, then a branch the remote holds pushed to main"
lands "$RB" 'git fetch origin && git push origin origin/later:main' 'command of its own' "a fetch, then a name that is no commit here yet pushed to main"
lands "$RB" 'git rebase --continue && git push' 'command of its own' "from main: a rebase finished, then a push"
lands "$RB" 'git fetch origin && git push origin origin/level:main' 'command of its own' "a fetch, then a branch the remote holds level with main pushed to main"
nomerge "$RB" 'git push origin origin/level:main' "a branch the remote holds level with main pushed to main, with no fetch before it"
# A push whose destination is plainly not the default branch stays allowed whatever came before it,
# and so does the default branch's own work.
front "$FB" 'git checkout main && git pull && git push' "a checkout of main, a pull, and a push that names nothing"
nomerge "$FB" 'git checkout -b side && git push -u origin side' "a branch made and pushed to its own name"
front "$FB" 'git checkout -b side && git push -u origin HEAD' "a branch made and HEAD pushed"
front "$FB" 'git switch -c side && git push' "a branch made by switch and a push that names nothing"
front "$FB" 'git rebase origin/main && git push --force-with-lease' "a branch rebased on the remote's main and pushed to its own name"
nomerge "$FB" 'git reset --soft HEAD~1 && git commit -m again && git push --force-with-lease origin feature' "a branch reset and pushed to its own name"
nomerge "$FB" 'git checkout main && git push origin feature' "a checkout of main, then a branch pushed to its own name"
nomerge "$FB" 'git checkout - && git push origin feature' "a checkout the words do not name, then a branch pushed to its own name"
front "$FB" 'git reset --hard origin/topic && git push --force origin HEAD' "a branch reset to another and HEAD pushed"
nomerge "$FB" 'git fetch origin && git push origin feature' "a fetch, then a branch pushed to its own name"
front "$OWN" 'git reset --hard origin/main && git push origin main' "main reset to the remote's main, then pushed"
front "$OWN" 'git rebase origin/main && git push origin main' "main rebased on the remote's main, then pushed"
nomerge "$OWN" 'git fetch origin && git push origin main' "a fetch, then main pushed from main"
front "$OWN" 'git checkout base.txt && git push origin main' "a file checked out, then main pushed"
front "$OWN" 'git checkout -- base.txt && git push' "a file checked out after two dashes, then a push"
front "$OWN" 'git checkout HEAD -- base.txt && git push origin HEAD:main' "a file checked out from HEAD, then HEAD pushed to main"
front "$OWN" 'git checkout -- standing && git push origin HEAD:main' "a file named as a branch is, checked out after two dashes, then HEAD pushed to main"
lands "$RB" 'git checkout feature -- && git push origin HEAD:main' "$TYPE_IT" "a checkout of a branch with two dashes after its name, then HEAD pushed to main"
front "$OWN" 'git reset base.txt && git push origin main' "a file taken out of the index, then main pushed"
front "$OWN" 'git reset --soft HEAD~1 && git commit -m again && git push origin main' "main's own commit made again, then pushed"
nomerge "$OWN" 'git push origin main && git checkout -' "a checkout after the push"
front "$OWN" 'git branch backup && git push origin main' "a branch made where main stands, then main pushed"
front "$OWN" 'git branch -d standing && git push origin main' "a branch deleted, then main pushed"
front "$OWN" 'git fetch origin main:refs/remotes/origin/main && git push origin main' "the remote's main fetched by a refspec, then main pushed"

echo "merge-push-route: a push built from a variable or a substitution (#3772)"

# A name the command sets to plain text is filled in and the push read as if it were written out.
lands "$FEAT" 'B=main; git push origin HEAD:$B' "$TYPE_IT" "the destination in a variable the command sets"
lands "$FEAT" 'B=main; git push origin "HEAD:${B}"' "$TYPE_IT" "the same in braces inside quotes"
lands "$FEAT" 'export B=main && git push origin HEAD:$B' "$TYPE_IT" "the same set with export"
lands "$FEAT" 'R=HEAD:main; git push origin $R' "$TYPE_IT" "the whole refspec in a variable the command sets"
lands "$FEAT" 'B=feature; git push origin $B:main' "$TYPE_IT" "the source in a variable the command sets"
lands "$FEAT" 'B=feature; B=main; git push origin HEAD:$B' "$TYPE_IT" "a destination set twice, one value of which is main"
lands "$FEAT" 'G=git; $G push origin HEAD:main' "$TYPE_IT" "the program in a variable the command sets"
lands "$FEAT" 'P=push; git $P origin HEAD:main' "$TYPE_IT" "the subcommand in a variable the command sets"
lands "$FEAT" 'G=git; P=push; B=main; $G $P origin HEAD:$B' "$TYPE_IT" "the program, the subcommand and the destination in three variables"
# A substitution that only names the commit checked out is that commit.
lands "$FEAT" 'git push origin "$(git rev-parse HEAD)":main' 'feature' "the source as the commit checked out, by a substitution"
lands "$FEAT" 'git push origin $(git rev-parse HEAD):main' 'feature' "the same with no quotes round it"
lands "$FEAT" 'git push origin feature^{commit}:main' 'feature' "the source written with a peel in braces"
# A program or subcommand that is a variable the command never sets is read as git and as push.
lands "$FEAT" '$G push origin HEAD:main' 'feature' "the program in a variable the command never sets"
lands "$FEAT" 'git $P origin HEAD:main # push' 'feature' "the subcommand in a variable the command never sets, beside the word push"
# A command that spells push nowhere is read by no part of the push route, and is refused by name
# as a git command whose subcommand nothing places (claude-config#5456, test-merge-unplaced-git.sh).
lands "$FEAT" 'git $P origin HEAD:main' 'not written as a plain word' "the subcommand in a variable the command never sets, in a command that spells push nowhere"
# What still cannot be read is refused where it may name the default branch.
lands "$FEAT" 'git push origin HEAD:$B' 'written out' "the destination in a variable the command never sets"
lands "$FEAT" 'git push origin "$R"' 'written out' "the whole refspec in a variable the command never sets"
lands "$FEAT" 'git push origin HEAD:"$(git config init.defaultBranch)"' 'written out' "the destination from a substitution"
lands "$FEAT" 'git push origin "$(cat branch.txt)":main' 'written out' "the source from a substitution, sent to main"
nomerge "$FEAT" 'B=feature; git push origin $B' "a branch in a variable pushed to its own name"
nomerge "$FEAT" 'B=feature; git push -u origin "$B":"$B"' "the same with both sides written"
front "$FEAT" 'git push origin "$(git branch --show-current)"' "the branch checked out, by a substitution, pushed to its own name"
lands "$FEAT" 'git push origin "$B":feature' 'cannot be read' "a source in a variable the command never sets, pushed to a branch that is not main"
nomerge "$FEAT" 'MSG="push to main"; git commit -m "$MSG" && git push origin feature' "a variable that only holds a message"
nomerge "$FEAT" 'X=echo; $X push origin HEAD:main' "a variable program that pushes nothing"
nomerge "$FEAT" 'X=echo; $X git push origin HEAD:main' "the same with the push only written out"
nomerge "$FEAT" 'git push origin feature 2>"$LOG"' "a push whose output goes to a file named by a variable"
front "$OWN" 'B=main; git push origin $B' "main in a variable, pushed from main"
lands "$OWN" 'git push origin "$(git rev-parse HEAD)":main' 'cannot be read' "the commit checked out pushed to main from main"

echo "merge-push-route: another repository, and a remote that is not origin (#3772)"

# A repository named by --git-dir, GIT_DIR, their work tree twins or pushd is followed by no gate,
# so a push in such a command is refused with the way to name the repository that is followed.
lands "$OWN" "git --git-dir=$FEAT/.git push origin HEAD:main" 'git -C' "a push in a repository named by --git-dir"
lands "$OWN" "git --git-dir $FEAT/.git --work-tree $FEAT push origin HEAD:main" 'git -C' "the same with --work-tree beside it"
lands "$OWN" "git --work-tree=$FEAT push origin HEAD:main" 'git -C' "a push with --work-tree alone"
lands "$OWN" "GIT_DIR=$FEAT/.git git push origin HEAD:main" 'git -C' "a push in a repository named by GIT_DIR in front of it"
lands "$OWN" "export GIT_DIR=$FEAT/.git; git push origin HEAD:main" 'git -C' "the same with GIT_DIR exported first"
lands "$OWN" "GIT_WORK_TREE=$FEAT GIT_DIR=$FEAT/.git git push origin feature" 'git -C' "the same pushing a branch that is not main here"
lands "$OWN" "pushd $FEAT && git push origin HEAD:main" 'git -C' "a push after a pushd into another repository"
lands "$OWN" "pushd $FEAT >/dev/null; git push origin HEAD:main; popd" 'git -C' "the same with a popd after it"
lands "$WORK" "GIT_DIR=$FEAT/.git git push origin HEAD:main" 'git -C' "a push named by GIT_DIR from a folder that is no repository" "$WORK"
front "$OWN" 'git commit -m "say GIT_DIR=x, pushd and --git-dir" && git push origin main' "a commit whose message only names them, then main pushed"
# A cd or a git -C whose folder is a variable or a substitution, is not there, or is no repository
# leaves the push's repository unnamed, and so do pushes in two repositories: the push is refused
# as one that cannot be read, never judged as no merge.
mpr_make_norepo
lands "$FEAT" 'cd "$(git rev-parse --show-toplevel)" && git push origin HEAD:main' 'written out' "a push after a cd to a substitution"
lands "$FEAT" 'cd "$PWD" && git push origin HEAD:main' 'written out' "a push after a cd to \$PWD"
lands "$FEAT" 'cd "$REPO_ROOT" && git push origin HEAD:main' 'written out' "a push after a cd to a variable"
lands "$FEAT" 'cd "${CLAUDE_PROJECT_DIR}" && git push origin HEAD:main' 'written out' "a push after a cd to a variable in braces"
lands "$FEAT" 'git -C "$(git rev-parse --show-toplevel)" push origin HEAD:main' 'written out' "a push with git -C to a substitution"
lands "$FEAT" 'git -C "$PWD" push origin HEAD:main' 'written out' "a push with git -C to a variable"
lands "$FEAT" "cd $WORK/no-such-folder; git push origin HEAD:main" 'written out' "a push after a cd to a folder that is not there"
lands "$FEAT" "false && cd $WORK/norepo; git push origin HEAD:main" 'written out' "a push after a cd that never runs, to a folder that is no repository"
lands "$FEAT" "mkdir -p $WORK/made-first && cd $WORK/made-first && git push origin HEAD:main" 'written out' "a push in a folder the command makes first"
lands "$FEAT" "cd $FEAT && git push origin feature; cd $OWN && git push origin HEAD:main" 'written out' "pushes in two repositories"
nomerge "$OWN" "cd $FEAT && git push origin feature" "a push of the branch after a cd that can be read"
nomerge "$OWN" "git -C $FEAT push origin feature" "a push of the branch with a git -C that can be read"
front "$OWN" 'GIT_AUTHOR_NAME=someone git commit -m more && git push origin main' "another git setting in front of a commit, then main pushed"
front "$OWN" 'git -c push.default=current push origin main' "a git option that names no repository"
# A clone whose one remote is not named origin: the remote the push names is the one read.
mpr_make_up
if [ -z "$(git -C "$UP" remote | grep -x origin)" ] && [ -n "$(git -C "$UP" rev-parse --verify -q refs/remotes/upstream/main)" ]; then pass; else
  fail "control: the stand in clone has an origin, or no upstream/main, so the rows below measure no other remote"; fi
lands "$UP" 'git push upstream HEAD:main' 'feature' "the branch checked out pushed to main of a remote named upstream"
lands "$UP" 'git push upstream feature:main' 'feature' "a named branch pushed to main of a remote named upstream"
lands "$UP" 'git checkout main && git merge feature && git push' "$TYPE_IT" "a checkout of main, a merge and a push, with no origin"
nomerge "$UP" 'git push upstream feature' "a branch pushed to its own name on a remote named upstream"
nomerge "$UP" 'git push -u upstream HEAD' "the branch checked out pushed to its own name there"
mpr_drop_up_head
lands "$UP" 'git push upstream HEAD:main' 'feature' "the same where the remote records no default branch and holds a main"
# Two remotes, neither named origin: the one the push names.
mpr_add_fork_to_up
lands "$UP" 'git push fork HEAD:main' 'feature' "the branch pushed to main of one of two remotes, neither named origin"
lands "$UP" 'git push upstream feature:main' 'feature' "the same to the other of the two"
nomerge "$UP" 'git push fork feature' "a branch pushed to its own name on one of the two"
# Another remote's default branch is the default branch's own line, never another branch brought
# in: main brought level with a second remote's main and pushed to origin is main's own work.
mpr_make_two
if [ "$(git -C "$TWO" rev-parse main)" = "$(git -C "$TWO" rev-parse --verify -q upstream/main)" ] \
  && [ "$(git -C "$TWO" rev-list --count origin/main..main)" = 1 ]; then pass; else
  fail "control: main does not stand one commit past origin's main at a second remote's main, so the row below measures no second remote"; fi
nomerge "$TWO" 'git push origin main' "main standing at a second remote's main, pushed to origin"
nomerge "$TWO" 'git push' "the same with a push that names nothing"

echo "merge-push-route: a push handed to rtk (#3772)"

# rtk's err, test and summary hand their words, joined by blanks, to sh, and its proxy cuts a first
# word that holds blanks into the command's words (rtk 0.31.0, run on echo): the push each runs is
# read as a push written with no rtk is.
lands "$FEAT" 'rtk err git push origin HEAD:main' "$TYPE_IT" "a push to main through rtk err"
lands "$FEAT" 'rtk test git push origin HEAD:main' "$TYPE_IT" "a push to main through rtk test"
lands "$FEAT" 'rtk summary git push origin HEAD:main' "$TYPE_IT" "a push to main through rtk summary"
lands "$FEAT" "rtk -v err -u 'git push origin HEAD:main'" "$TYPE_IT" "a push to main in the one string rtk err hands sh, rtk's options around it,"
lands "$FEAT" "rtk proxy 'git push origin HEAD:main'" "$TYPE_IT" "a push to main in the one word rtk proxy cuts into a command"
nomerge "$FEAT" 'rtk err git push origin feature' "the branch pushed to its own name through rtk err"
nomerge "$FEAT" "rtk summary 'git push origin feature'" "the branch pushed to its own name in the one string rtk summary hands sh"
nomerge "$FEAT" 'rtk -vv --skip-env git push origin feature' "rtk's own options, each one read, in front of the branch pushed to its own name"
# An option of rtk's the reading does not know could take the next word as its value, so which
# word rtk runs is not what is read: in front of a push the command is refused as one that cannot
# be read, whatever the push sends.
rtk_unread "$FEAT" 'rtk --config x git push origin HEAD:main' "an option rtk does not have, with a word after it, in front of a push to main"
rtk_unread "$FEAT" 'rtk --config x err git push origin feature' "an option rtk does not have in front of rtk err and a push"
rtk_unread "$FEAT" "rtk test -q 'git push origin feature'" "a letter rtk test does not have in front of a push in one string"

echo "merge-push-route: a push inside a script file the command runs (#3772)"

# A script's commands are given the push reading a typed command gets, in the folder the script
# runs in: the refusal names the script file and says what the push does.
mpr_write_scripts
in_script "$FEAT" './pushmain.sh' 'feature' "a script that pushes the branch checked out to main, run by its path,"
in_script "$FEAT" 'bash pushmain.sh' 'pushmain.sh' "the same script handed to bash"
in_script "$FEAT" './pushmain.sh # merge' 'feature' "the same script beside the word merge"
in_script "$FEAT" 'echo start && source ./pushmain.sh' 'feature' "the same script sourced after another command"
in_script "$FEAT" './outer-push.sh' 'pushmain.sh' "a script that runs the script that pushes"
in_script "$FEAT" './pushdir.sh' 'GIT_DIR' "a script whose push names its repository by GIT_DIR"
# A script with a push whose folder cannot be read is refused whole, as the typed command is: no
# push of it can be placed, the readable one in front of the cd included. Real git moved the
# remote's main for each of the scripts below that pushes feature:main.
mpr_write_unplaced_scripts
in_script "$FEAT" './cdpush.sh' "$UNPLACED" "a script whose own push stands behind a cd nothing can read"
in_script "$FEAT" './push-cd-push.sh' "$UNPLACED" "a script that pushes to main, leaves the work tree and pushes again"
in_script "$FEAT" 'bash ./push-cd-push.sh' "$UNPLACED" "the same script handed to bash"
in_script "$FEAT" './cd-gone-push.sh' "$UNPLACED" "a script whose one push to main stands behind a cd to a folder that is not there"
in_script "$FEAT" './push-gone-push.sh' "$UNPLACED" "a script that pushes to main, then pushes behind a cd to a folder that is not there"
in_script "$FEAT" './push-norepo-push.sh' "$UNPLACED" "a script that pushes to main, then pushes in a folder that is no repository"
in_script "$FEAT" './push-dashc-gone.sh' "$UNPLACED" "a script that pushes to main, then pushes by git -C to a folder that is not there"
in_script "$FEAT" './cd-var-push.sh' "$UNPLACED" "a script whose push to main stands behind a cd through a variable"
in_script "$FEAT" './cd-out-push.sh' "$UNPLACED" "a script that leaves the work tree, then pushes to main"
in_script "$FEAT" './pushd-push.sh' 'pushd' "a script that pushes to main after a pushd and a popd"
nomerge "$FEAT" './cd-nopush.sh' "a script that changes into a folder that is no repository and pushes nothing"
nomerge "$FEAT" './cd-back-push.sh' "a script that leaves the work tree, comes back and pushes the branch to its own name"
# A script run in two folders is read in each: in the first its push sends main to main, in the
# second a branch.
in_script "$OWN" "cd $OWN && $FEAT/pushmain.sh; cd $FEAT && $FEAT/pushmain.sh" 'pushmain.sh' "a script run in two folders, landing a branch only in the second"
in_script "$WORK" 'cd feat && ./pushmain.sh' 'feature' "the script run after a cd into the repository"
in_script "$WORK" './into-feat.sh' 'feature' "a script that changes into the repository itself"
in_script "$RB" './switch-push.sh' "$TYPE_IT" "a script that checks a branch out, then pushes HEAD to main"
in_script "$FB" 'bash ./merge-push.sh' "$TYPE_IT" "a script that switches to main, merges and pushes"
nomerge "$FEAT" './pushown.sh' "a script that pushes the branch to its own name"
nomerge "$FEAT" 'bash ./pushtalk.sh' "a script that only writes the push out"
nomerge "$FEAT" 'cat ./pushmain.sh' "a command that only reads the script that pushes"
nomerge "$OWN" './pushmain.sh' "a script that pushes main from a checkout of main"
nomerge "$WORK" 'bash feat/pushmain.sh' "the script run from a folder that is no repository"
nomerge "$WORK" './aside.sh' "a script whose only change of folder is inside a subshell, run where there is no repository"
# A script's commands that hold a substitution and name a push, as a suite's rows do, are read
# several to a start of the word reader. What each of them does is read all the same: a push to
# main that stands inside one of the substitutions, and a push that follows them.
mpr_write_answer_scripts
in_script "$FEAT" './pushamong.sh' "$TYPE_IT" "a script whose push to main stands in a substitution, among lines that hold a substitution and only write a push out,"
in_script "$FEAT" './pushafter.sh' "$TYPE_IT" "a script that pushes to main after lines that hold a substitution and only write a push out"
nomerge "$FEAT" './pushwritten.sh' "a script whose lines hold a substitution and only write a push to main out, and which pushes the branch to its own name"
# The limit README states: a push in a script is read as it is written, so one whose words hold a
# variable is not read, where the same line typed is.
nomerge "$FEAT" './pushvar.sh' "a script whose push names main through a variable it sets, which is not read,"
lands "$FEAT" 'B=main; git push origin HEAD:$B' "$TYPE_IT" "the same lines typed"
# What stands beside the script, in the command that runs it, is in front of the script's push.
mpr_write_rb_script
front "$RB" 'git checkout feature && ./pushmain.sh' "a checkout in front of a script that pushes HEAD to main"

echo "merge-push-route: what stands in front of a push that can reach the default branch (#3772)"

# A push that can reach the default branch is judged by the checkout as the gates find it, so only
# the commands of the harmless set (MT_PUSH_HARMLESS) may stand in front of it in the same command.
# With anything else there it is refused as one that cannot be read, in words that say what to type
# (front, above).
# OWN stands on main with a commit of main's own, so each push of main below passes when it stands
# alone: what is refused is refused for what stands in front of it.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  nomerge "$OWN" "$c && git push origin main" "a command of the harmless set in front of a push of main ($c)"
done <<'HARMLESS'
cd .
git status
git status -sb
git log --oneline -3
git diff --stat
git show --stat HEAD
git rev-parse HEAD
git rev-list --count HEAD
git remote -v
git remote get-url origin
git fetch
git fetch origin
git fetch --prune origin
echo "about to push"
printf '%s\n' done
pwd
ls
ls -la
true
date
sleep 0
rtk git status
git -C . status
git status > /dev/null 2>&1
git log --format='%h %s' -3
HARMLESS
nomerge "$OWN" "cd $OWN && git status && git push" "a cd to a folder written out and a status in front of a push that names nothing"
nomerge "$OWN" $'git status\ngit push origin HEAD' "a status on the line before a push of HEAD"
nomerge "$OWN" 'if true; then git push origin main; fi' "a push of main inside a conditional whose test is harmless"
nomerge "$OWN" '{ git status; git push; }' "a push inside a group behind a status"
nomerge "$OWN" '(cd . && git push origin main)' "a push inside a subshell behind a cd"
nomerge "$OWN" 'SKIP_SOMETHING=1 git push origin main' "a push of main with a plain name set for it"
nomerge "$OWN" 'rtk git push origin main' "a push of main handed to rtk"
nomerge "$OWN" 'git push origin main && git checkout -b next' "a push of main with a checkout after it"
nomerge "$OWN" 'git push origin main; gh pr list' "a push of main with another program after it"
while IFS= read -r c; do
  [ -n "$c" ] || continue
  front "$OWN" "$c && git push origin main" "in front of a push of main: $c"
done <<'NOTKNOWN'
git commit --allow-empty -m more
git add own.txt
git checkout main
git pull
git merge --ff-only origin/main
git fetch origin feature:main
git fetch --refmap=x origin
git fetch -u origin
git fetch --set-upstream origin
git remote set-url origin /tmp/elsewhere
git remote set-head origin -a
git status --weird
git diff --output=.git/config
git diff "--output=.git/config"
git log '--output=a b'
git log > .git/x
git status > out.txt
git status >> out.txt
FOO=1 git status
X=1
env git status
command git status
builtin echo hi
exec git status
time git status
nice git status
xargs git status
git -c alias.status=x status
git --attr-source HEAD status
echo $(date)
echo `date`
echo "$HOME"
echo $HOME
echo {a,b}
ls *.txt
ls ?.txt
ls =git
printf -v GIT_DIR x
./move.sh
sh ./move.sh
source ./move.sh
git worktree add -B main ../wt feature
git symbolic-ref refs/heads/main refs/heads/feature
git branch -u origin/topic
git branch {-f,main,feature}
git reset --hard --pathspec-from-file=/dev/null feature
git checkout --pathspec-from-file=/dev/null feature
git config branch.main.merge refs/heads/topic
git -c alias.sync='branch -f main feature' sync
git -c remote.origin.fetch=+refs/heads/topic:refs/heads/main fetch origin
gh pr list
npm test
cat own.txt
git push origin feature
NOTKNOWN
# Refused before the rule is asked, each in its own words: a repository named by GIT_DIR, and a cd
# whose folder cannot be read.
lands "$OWN" 'GIT_DIR=.git git status && git push origin main' 'cannot be read' "a status with GIT_DIR set for it in front of a push of main"
lands "$OWN" 'cd - && git push origin main' 'cannot be read' "a cd to the folder before in front of a push of main"
front "$RB" 'git checkout main && git pull && git push' "the everyday line: a checkout and a pull in front of a push that names nothing"
front "$OWN" 'git branch -u origin/topic && git pull && git push origin main' "an upstream set and a pull in front of a push of main"
front "$OWN" 'git status; git commit --allow-empty -m x; git push origin HEAD' "a commit in front of a push of HEAD"
front "$OWN" $'git stash\ngit push' "a stash on the line before a push that names nothing"
front "$OWN" 'if git checkout feature; then git push origin HEAD; fi' "a checkout as the test of the conditional a push stands in"
front "$OWN" 'echo $(git branch -f main feature) && git push origin main' "a move inside a substitution in front of a push"
# The push written before what runs in front of it.
front "$OWN" 'f() { git push origin main; }; git branch -f main feature; f' "a push inside a function called after a move"
front "$OWN" 'function f { git push origin main; }; f' "a push inside a function"
front "$OWN" 'for i in 1 2; do git push origin main; git branch -f main feature; done' "a push inside a loop with a move after it"
front "$OWN" 'while true; do git push origin main; break; done' "a push inside a while loop"
front "$OWN" 'case x in x) git push origin main ;; esac' "a push inside a case"
front "$OWN" '(sleep 1; git push origin main) & git branch -f main feature' "a push in a subshell put in the background, with a move after it"
front "$OWN" 'git push origin main & git branch -f main feature' "a push put in the background"
front "$OWN" 'git push origin main | git branch -f main feature' "a push piped into a move"
nomerge "$OWN" 'git push origin main 2>&1 | echo sent' "a push piped into a command of the harmless set"
# What a push is piped into runs while the push does. A reader of its output (MT_PUSH_READERS:
# tail, head, grep, cat, cut, wc) writes nothing when it carries only the options its row names and no
# redirect to a file, so a push piped into readers alone is judged by the checkout.
while IFS= read -r c; do
  [ -n "$c" ] || continue
  nomerge "$OWN" "$c" "a push that can reach main piped into readers of its output ($c)"
done <<'READERS'
git push origin main | tail -3
git push origin main | tail -n 5
git push origin main 2>&1 | tail -20
git push origin main | head -5
git push origin main | head -n 5
git push origin main | grep -v x
git push origin main | grep -E "a|b"
git push origin main | cat
git push origin main | grep x | tail -2
git push origin main 2>&1 | grep -iE 'error|rejected' | head -n 3
git push origin main 2>&1 | tail -n5
git push origin main 2>&1 | cat -n
git push origin main 2>&1 | cat own.txt
git push origin main 2>&1 | tail -3 2>/dev/null
git push origin main 2>&1 | grep -c x > /dev/null
git push 2>&1 | tail -3
git push origin HEAD 2>&1 | tail -3
git push origin main |& tail -3
(git push origin main) 2>&1 | tail -3
git push origin main 2>&1 | tail -3; git status
git push origin main 2>&1 | tail -3 && echo sent
git push origin main && git log --oneline | head -3
sleep 1 | git push origin main | tail -3
git push origin main | cut -c1-200
git push origin main | cut -c 1-200
git push origin main | cut -d: -f1
git push origin main | cut -d ' ' -f 2
git push origin main | cut -d' ' -f1,3
git push origin main | cut -f2-
git push origin main | cut -b1-9
git push origin main | cut --delimiter=: --fields=1
git push origin main | cut -sf2
git push origin main 2>&1 | cut -c1-300 | tail -5
git push origin main | wc -l
git push origin main | wc -c
git push origin main | wc -lc
git push origin main 2>&1 | grep x | wc -l
git push origin main | wc
READERS
while IFS= read -r c; do
  [ -n "$c" ] || continue
  front "$OWN" "$c" "a push that can reach main beside what is no reader of its output ($c)"
done <<'NOREADER'
git push origin main | cut -c1-9 > .git/refs/heads/main
git push origin main | cut -c1-9 > out.txt
git push origin main | cut --weird
git push origin main | cut -x1
git push origin main | cut -c1-$N
git push origin main | cut -cx
git push origin main | cut -dab -f1
git push origin main | wc -l > out.txt
git push origin main | wc --files0-from=own.txt
git push origin main | wc --weird
git push origin main | wc -lx
git push origin main | tail -c1-200
git push origin main | grep -d: x
cut -c1-9 own.txt | git push origin main
wc -l own.txt | git push origin main
git push origin main | tail -3 > .git/refs/heads/main
git push origin main | tail -3 > out.txt
git push origin main | tail -3 >> out.txt
git push origin main | cat > out.txt
git push origin main | tee x
git push origin main | tee
git push origin main |& tee x
git push origin main | xargs git branch -f main
git push origin main | (sleep 1; git branch -f main feature)
git push origin main | tail -3 | git update-ref refs/heads/main feature
git push origin main & tail -3
git push origin main | tail -3 & git branch -f main feature
git push origin main | tail -f
git push origin main | tail --weird
git push origin main | grep --weird x
git push origin main | grep -f pats.txt
git push origin main | sed -n 1p
git push origin main | awk '{print}'
git push origin main | less
git push origin main | tail -$N
git push origin main | grep "$X"
git push origin main | grep $(cat own.txt)
git push origin main | env tail -3
git push origin main | command cat
git push origin main | X=1 tail -3
tail -3 own.txt | git push origin main
cat own.txt | git push origin main
(git push origin main; true) | git branch -f main feature
(sleep 1; git push origin main; true) | cp .git/refs/heads/feature .git/refs/heads/main
if true; then git push origin main; fi | git branch -f main feature
(sleep 1; git push origin main; true) & git branch -f main feature
{ git push origin main; echo sent; } & git branch -f main feature
NOREADER
# A value written against an option is read only for an option the row names.
if mt__push_listed -c1-9 "-b -c -f -d" && mt__push_listed -d: "-b -c -f -d"; then pass
else fail "a list or a delimiter written against an option its row names was not read"; fi
if mt__push_listed -c1-9 "-b -f -d" || mt__push_listed -d: "-b -c -f"; then fail "a value written against an option its row does not name was read"
else pass; fi
# A shell on the far side of the pipe is refused before the push is read, as a shell that takes
# its commands on its input.
for c in 'git push origin main | sh' 'git push origin main |& sh' 'if true; then git push origin main; fi | sh'; do
  if mt_is_pr_merge "$c" "$OWN" && mt_api_merge_untold "$c" && [ "$MT_API_ROUTE" = untold ]; then pass
  else fail "a push of main piped into a shell was not refused: $c"; fi
done
# A fetch is of the harmless set in front of a push, where the reading knows it ran. On the far
# side of a pipe it runs while the push does, and moves what the remote's branches hold here.
front "$RB" 'git push origin origin/level:main | git fetch origin' "a branch the remote holds pushed to main and piped into a fetch"
front "$RB" '(sleep 1; git push origin origin/level:main) | git fetch origin' "the same with the push held back in a subshell"
nomerge "$OWN" 'git push origin main || echo failed' "a push with a command behind two bars"
lands "$OWN" "trap 'git push origin main' EXIT; git branch -f main feature" 'command of its own' "a push inside a trap"
# The push itself run through another program, or with a setting of git's in front of its name.
front "$OWN" "bash -c 'git push origin main'" "a push of main handed to a shell"
front "$OWN" 'timeout 60 git push origin main' "a push of main run through timeout"
front "$OWN" 'env git push origin main' "a push of main run through env"
front "$OWN" 'git -c push.default=matching push origin' "a push with a setting of git's in front of its name"
front "$OWN" 'GIT_SSH_COMMAND=x git push origin main' "a push with a GIT_ name set for it"
front "$OWN" 'PATH=/tmp/elsewhere git push origin main' "a push with PATH set for it"
# The push's own words: a brace, a star, or no branch behind the colon.
for c in 'git push origin feature:m{ai,xx}n' 'git push origin {feature:main,}' 'git push origin HEAD:{main,x}' 'git push origin :' \
  "git push origin 'refs/heads/*:refs/heads/*'" 'git {push,origin,feature:main}'; do
  lands "$FB" "$c" 'cannot be read' "a push whose words the shell fills in as it runs ($c)"
done
# A push that names another branch as where it goes, written out, cannot reach the default branch,
# whatever stands in front of it.
nomerge "$FB" 'git checkout -b side && git commit --allow-empty -m x && git push -u origin side' "a branch made, a commit and a push of that branch"
nomerge "$FB" 'git merge main && git push origin feature' "a merge in front of a push of the branch to its own name"
nomerge "$FB" 'npm test && git push origin feature:feature' "another program in front of a push written src:dst to another branch"
nomerge "$FB" './move.sh; git push origin feature' "a script in front of a push of another branch"
nomerge "$FB" 'git commit --allow-empty -m x && git push origin HEAD:refs/heads/feature' "a commit in front of HEAD pushed to another branch in full"
# These pass for another reason, the first two with the default branch named: a dry run sends
# nothing, a push that only deletes sends no commit, and a push of tags moves no branch.
nomerge "$FB" 'git commit --allow-empty -m x && git push --dry-run origin main' "a commit in front of a dry run"
nomerge "$FB" 'git commit --allow-empty -m x && git push origin --delete main' "a commit in front of a push that only deletes"
nomerge "$FB" 'git commit --allow-empty -m x && git push origin --tags' "a commit in front of a push of tags"
# The words: what to type, and nothing of the command but the kind of thing found.
if mt_is_pr_merge 'git commit -m "s3cr3t-token-value in a message" && git push origin main' "$OWN" && mt_api_merge_untold 'git commit -m "s3cr3t-token-value in a message" && git push origin main'; then
  if holds "$MT_API_WHY" "$TYPE_IT" && holds "$MT_API_WHY" "git commit" && holds "$MT_API_WHY" "git status" && ! holds "$MT_API_WHY" "s3cr3t"; then pass
  else fail "the refusal for a commit in front of a push does not say what to type, or repeats the command: $MT_API_WHY"; fi
else fail "a commit in front of a push of main was not refused"; fi
if mt_is_pr_merge 'TOKEN=s3cr3t-token-value ./deploy.sh && git push' "$OWN" && mt_api_merge_untold 'TOKEN=s3cr3t-token-value ./deploy.sh && git push'; then
  if holds "$MT_API_WHY" "$TYPE_IT" && ! holds "$MT_API_WHY" "s3cr3t" && ! holds "$MT_API_WHY" "deploy"; then pass
  else fail "the refusal for a program in front of a push repeats the command: $MT_API_WHY"; fi
else fail "a program with a name set for it in front of a push was not refused"; fi
if mt_is_pr_merge 'git push origin main | tee s3cr3t-file' "$OWN" && mt_api_merge_untold 'git push origin main | tee s3cr3t-file'; then
  if holds "$MT_API_WHY" "$TYPE_IT" && holds "$MT_API_WHY" "a pipe out of the push" && holds "$MT_API_WHY" "tail, head, grep, cat, cut, wc" && ! holds "$MT_API_WHY" "s3cr3t"; then pass
  else fail "the refusal for a push piped into a program does not name the pipe and the readers a push may be piped into, or repeats the command: $MT_API_WHY"; fi
else fail "a push of main piped into tee was not refused"; fi
# A script's own push is read the same way: by what stands in front of it in the script, and by
# what stands beside the script in the command that runs it.
mpr_write_own_scripts
in_script "$OWN" './push-after.sh' 'command of its own' "a script whose push of main stands behind a checkout"
nomerge "$OWN" './push-bare.sh' "a script whose push of main stands behind a status"
in_script "$OWN" 'git checkout main && ./push-bare.sh' 'command of its own' "a checkout in front of a script that pushes main"
in_script "$OWN" './move.sh; ./push-bare.sh' 'command of its own' "a script in front of a script that pushes main"
nomerge "$OWN" 'cd . && ./push-bare.sh' "a cd in front of a script that pushes main"

echo "merge-push-route: with nothing able to read the command (#3772)"

mpr_make_nopy
if PATH="$NOPY" "$NOPY/bash" -c 'command -v python3 >/dev/null 2>&1'; then
  fail "the bare directory still reaches a python3, so nothing here measures its absence"
else pass; fi
for c in 'git push origin HEAD:main' 'git push origin feature:main' 'echo start && git push origin +feature:main'; do
  out="$(nopy_answer "$FEAT" "$c")"
  case "$out" in
    "untold "*"the default branch"*) pass ;;
    *) fail "with no python3, a branch pushed to main was not refused: $c: $out" ;;
  esac
done
for c in 'git push origin feature' 'git push'; do
  out="$(nopy_answer "$FEAT" "$c")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, a branch pushed to its own name was refused: $c: $out"; fi
done
out="$(nopy_answer "$OWN" 'git push origin main')"
if [ "$out" = passed ]; then pass; else fail "with no python3, main pushed from main was refused: $out"; fi
# What stands in front of a push that can reach the default branch is read from the crude cut too.
out="$(nopy_answer "$OWN" 'git branch merge standing && git push origin main')"
case "$out" in "untold "*"$TYPE_IT"*) pass ;; *) fail "with no python3, a branch made in front of a push of main was not refused for what stands in front: $out" ;; esac
for c in 'git status && git push origin main' 'echo start; git push' $'git log --oneline -3\ngit push origin HEAD'; do
  out="$(nopy_answer "$OWN" "$c")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, a command of the harmless set in front of a push of main was refused: $c: $out"; fi
done
out="$(nopy_answer "$OWN" 'git push origin main | tail -3')"
if [ "$out" = passed ]; then pass; else fail "with no python3, a push of main piped into a reader of its output was refused: $out"; fi
for c in 'git commit --allow-empty -m x && git push origin main' 'git push origin main | tee x' 'git push origin main | sh' \
  'git push origin main | tail -3 | git update-ref refs/heads/main feature' \
  'for i in 1 2; do git push origin main; done' 'npm test; git push' 'git rebase origin/main && git push --force-with-lease'; do
  out="$(nopy_answer "$OWN" "$c")"
  case "$out" in "untold "*"$TYPE_IT"*) pass ;; *) fail "with no python3, a push of main with something not of the harmless set in front of it or beside it was not refused: $c: $out" ;; esac
done
# The crude cut reads plain text only (claude-config#5347). A command that names git and holds a
# redirection, a bracket, a lone &, a brace, a quote or a $ is refused as one nothing could read,
# the harmless ones among them too: a push of main piped into readers behind 2>&1, and a push of
# a branch to its own name written with a variable.
UNREAD='could not be read: python3 is not on PATH'
for c in 'git push origin main 2>&1 | grep -v x | head -n 5' 'git push 2>&1 | cat; git status' 'git push origin main | tail -3 > out.txt' \
  '(git push origin main; true) | git branch -f main feature' 'git push origin main & tail -3' \
  'git push origin main & git branch -f main feature' 'f() { git push origin main; }; f' \
  "trap 'git push origin main' EXIT; git branch -f main feature"; do
  out="$(nopy_answer "$OWN" "$c")"
  case "$out" in "untold "*"$UNREAD"*) pass ;; *) fail "with no python3, a push of main in a command that is not plain text was read, or refused in words that do not say python3 is missing: $c: $out" ;; esac
done
out="$(nopy_answer "$MERGED" 'git push origin main')"
case "$out" in "untold "*"topic"*) pass ;; *) fail "with no python3, main pushed after a merge commit brought a branch in was not refused: $out" ;; esac
# A command in front that moves the checkout or the default branch is refused there as one not of
# the harmless set: what its words would move is not read.
for c in 'git switch main && git merge feature && git push' 'git checkout main && git reset --hard feature && git push origin main' \
  'git branch -f main feature && git push origin main' 'git checkout - && git push'; do
  out="$(nopy_answer "$FB" "$c")"
  case "$out" in
    "untold "*"the default branch"*) pass ;;
    *) fail "with no python3, a command that moves the checkout or main before its push was not refused: $c: $out" ;;
  esac
done
out="$(nopy_answer "$RB" 'git checkout feature && git push origin HEAD:main')"
case "$out" in "untold "*"$TYPE_IT"*) pass ;; *) fail "with no python3, a checkout of a branch then HEAD pushed to main was not refused: $out" ;; esac
for c in 'B=main; git push origin HEAD:$B' 'G=git; $G push origin HEAD:main' 'git push origin HEAD:$B' 'R=HEAD:main; git push origin $R'; do
  out="$(nopy_answer "$FEAT" "$c")"
  case "$out" in
    "untold "*"$UNREAD"*) pass ;;
    *) fail "with no python3, a push built from a variable was read, or refused in words that do not say python3 is missing: $c: $out" ;;
  esac
done
for c in "GIT_DIR=$FEAT/.git git push origin HEAD:main" "pushd $FEAT && git push origin HEAD:main" "git --git-dir=$FEAT/.git push origin HEAD:main"; do
  out="$(nopy_answer "$OWN" "$c")"
  case "$out" in
    "untold "*"git -C"*) pass ;;
    *) fail "with no python3, a push in a repository no gate follows was not refused: $c: $out" ;;
  esac
done
out="$(nopy_answer "$UP" 'git push upstream HEAD:main')"
case "$out" in "untold "*"feature"*) pass ;; *) fail "with no python3, a branch pushed to main of a remote named upstream was not refused: $out" ;; esac
out="$(nopy_answer "$UP" 'git push upstream feature')"
if [ "$out" = passed ]; then pass; else fail "with no python3, a branch pushed to its own name on a remote named upstream was refused: $out"; fi
# Neither of these pushes to main, and the reading with python3 passes both. A $ can make the word
# git, so with no python3 neither is read.
for c in 'B=feature; git push origin $B' 'X=echo; $X push origin HEAD:main'; do
  out="$(nopy_answer "$FEAT" "$c")"
  case "$out" in "untold "*"$UNREAD"*) pass ;; *) fail "with no python3, a command that holds a variable beside the word push was read, or refused in words that do not say python3 is missing: $c: $out" ;; esac
done
for c in 'git checkout -b side && git push -u origin side' 'git checkout main && git push origin feature' \
  'git checkout -b merge && git push -u origin merge' 'git log --oneline pull && git push -u origin HEAD'; do
  out="$(nopy_answer "$FB" "$c")"
  if [ "$out" = passed ]; then pass; else fail "with no python3, a push that is plainly not to main was refused: $c: $out"; fi
done
# A script's push is read there too, from the file the command's first words name.
for c in './pushmain.sh' 'bash pushmain.sh' 'echo start && source ./pushmain.sh'; do
  out="$(nopy_answer "$FEAT" "$c")"
  case "$out" in
    "untold "*"script file"*"the default branch"*) pass ;;
    *) fail "with no python3, a script that pushes a branch to main was not refused: $c: $out" ;;
  esac
done
out="$(nopy_answer "$FEAT" './pushown.sh')"
if [ "$out" = passed ]; then pass; else fail "with no python3, a script that pushes nothing to main was refused: ./pushown.sh: $out"; fi
# With no python3 nothing says which word of a command runs a file, so a command that only names
# an executable file is read as running it, in a sentence that says the file was found by name.
out="$(nopy_answer "$FEAT" 'cat ./pushmain.sh')"
case "$out" in
  "untold "*"script file"*"pushmain.sh, which pushes to main"*"The file was found by its name standing in the command: python3 is not on PATH"*) pass ;;
  *) fail "with no python3, a command naming a script that pushes to main was let through, or refused in a sentence that does not say the file was found by its name: cat ./pushmain.sh: $out" ;;
esac
# pushvar.sh names main through a variable it sets. The reading with python3 does not fill a
# script's variable in and passes it; with no python3 its text is not plain, so it is not read.
out="$(nopy_answer "$FEAT" './pushvar.sh')"
case "$out" in "untold "*"script file"*"pushvar.sh, which $UNREAD"*) pass ;; *) fail "with no python3, a script that holds a variable was read, or refused in words that do not name the file and say python3 is missing: $out" ;; esac
# pushtalk.sh only writes the push out, in a comment and an echo. The crude cut cannot tell either
# from a command, so there the script is refused: more scripts than push.
out="$(nopy_answer "$FEAT" 'bash ./pushtalk.sh')"
case "$out" in "untold "*"script file"*) pass ;; *) fail "with no python3, a script that writes a push to main out was passed on its words: $out" ;; esac
out="$(nopy_answer "$OWN" './pushmain.sh')"
if [ "$out" = passed ]; then pass; else fail "with no python3, a script that pushes main from main was refused: $out"; fi

echo "merge-push-route: a merge or a push behind a word the shell lets stand in front of a command (#3772)"

# The words are FRONT_WORDS and COPROC_WORDS, in lib/merge-push-route-harness.sh.
while IFS= read -r form; do
  [ -n "$form" ] || continue
  for x in 'gh pr merge 7 --squash' 'git push origin HEAD:main'; do
    cmd="${form//@X@/$x}"
    if mt_is_pr_merge "$cmd" "$FEAT" && mt_runs_merge "$cmd" "$FEAT"; then pass; else fail "not read as a merge by both questions: [$cmd]"; fi
  done
done <<< "$FRONT_WORDS"
# The other routes to a merge behind coproc: curl, a word from a variable, rtk.
for c in 'coproc curl -X PUT https://api.github.com/repos/acme/widget/pulls/7/merge' 'M=merge; coproc gh pr $M 7' \
  'coproc rtk err git push origin HEAD:main' 'coproc rtk proxy gh pr merge 7 --squash' 'coproc ./pushmain.sh'; do
  if mt_is_pr_merge "$c" "$FEAT" && mt_runs_merge "$c" "$FEAT"; then pass; else fail "not read as a merge by both questions: [$c]"; fi
done
# The word in front is read through, never taken for the whole command: a command that merges and
# pushes nothing is no merge behind it, and a coproc's cd moves no later command.
nomerge "$FEAT" 'coproc git push origin feature' "a branch pushed to its own name by a coproc"
nomerge "$FEAT" 'coproc P { git status; }' "a named coproc that only reads"
nomerge "$FEAT" 'coproc gh pr view 7' "a coproc that only reads a pull request"
lands "$FEAT" "coproc cd $OWN; git push origin HEAD:main" 'the default branch' "a branch pushed to main after a coproc that changes folder to a checkout of main"
# The reader itself: a cd behind coproc is no cd, so the commands after it are read in the folder
# they run in, and the name between coproc and a compound is no word of the command. Asked for
# nothing it reads so for every caller (claude-config#4597), and a caller that judges coproc
# itself asks for it as the command's name.
cat > "$WORK/coproc-words.py" <<'PY'
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("shell_words", sys.argv[1])
sw = importlib.util.module_from_spec(spec)
if sys.argv[2] == "past":
    sw.COPROC_PAST = True
if sys.argv[2] == "name":
    sw.COPROC_PAST = False
spec.loader.exec_module(sw)
print(sw.cd_target("coproc cd /x"), sw.cd_target("then cd /x"), sw.command_words("coproc P { git push")[:2], sw.command_words("coproc ls"))
PY
out="$(python3 "$WORK/coproc-words.py" "$HOOK_DIR/lib/shell-words.py" past 2>&1)"
if [ "$out" = "None /x ['git', 'push'] ['ls']" ]; then pass; else fail "the reader, told to pass coproc over, did not read a cd behind it as no cd and the words behind its name: $out"; fi
out="$(python3 "$WORK/coproc-words.py" "$HOOK_DIR/lib/shell-words.py" nothing 2>&1)"
if [ "$out" = "None /x ['git', 'push'] ['ls']" ]; then pass; else fail "#4597 the reader, asked for nothing, did not pass coproc over: $out"; fi
out="$(python3 "$WORK/coproc-words.py" "$HOOK_DIR/lib/shell-words.py" name 2>&1)"
if [ "$out" = "None /x ['coproc', 'P'] ['coproc', 'ls']" ]; then pass; else fail "the reader, asked for coproc as a name, did not read coproc as the command's own name: $out"; fi
# Only a caller can ask, never the environment: a variable a session carried would change what
# every other program that loads the reader decides, and no cached answer is keyed on it.
out="$(SHELL_WORDS_COPROC=name COPROC_PAST=0 MODIFIERS_NAME=1 python3 "$WORK/coproc-words.py" "$HOOK_DIR/lib/shell-words.py" nothing 2>&1)"
if [ "$out" = "None /x ['git', 'push'] ['ls']" ]; then pass; else fail "the reader read coproc as a name for a variable in the environment: $out"; fi
# Run as a program, the reader is asked by its first argument, which is no word of the mode.
out="$(printf '%s' 'coproc ls' | python3 "$HOOK_DIR/lib/shell-words.py" --coproc=past words 2>&1 | tr '\037' ' ')"
if [ "$out" = "ls" ]; then pass; else fail "the reader run with --coproc=past did not pass coproc over: $out"; fi
out="$(printf '%s' 'coproc ls' | python3 "$HOOK_DIR/lib/shell-words.py" --coproc=name words 2>&1 | tr '\037' ' ')"
if [ "$out" = "coproc ls" ]; then pass; else fail "the reader run with --coproc=name did not read coproc as the command's name: $out"; fi
out="$(printf '%s' 'coproc ls' | COPROC_PAST=0 python3 "$HOOK_DIR/lib/shell-words.py" words 2>&1 | tr '\037' ' ')"
if [ "$out" = "ls" ]; then pass; else fail "#4597 the reader run with no argument did not pass coproc over, or took a name asking from the environment: $out"; fi
# The shell side asks for nothing either, so a hook that loads lib/push-scope.sh alone, as the
# gates that judge a push do, reads the push behind coproc, behind repeat and behind the head of a
# short loop (claude-config#4597).
for behind in "coproc git push origin main" "repeat 2 git push origin main" "for x (1) git push origin main"; do
  out="$(bash -c '. "$1" || exit 1; if ps_runs_git "$2" push; then echo push; else echo none; fi' _ "$HOOK_DIR/lib/push-scope.sh" "$behind" 2>&1)"
  if [ "$out" = push ]; then pass; else fail "#4597 lib/push-scope.sh, loaded alone, did not read the push in [$behind]: $out"; fi
done
out="$(bash -c '. "$1" || exit 1; if ps_runs_git "$2" push; then echo push; else echo none; fi' _ "$HOOK_DIR/lib/push-scope.sh" "coproc echo git push origin main" 2>&1)"
if [ "$out" = none ]; then pass; else fail "#4597 lib/push-scope.sh read an echo behind coproc as a push: $out"; fi

mpr_harness_result
