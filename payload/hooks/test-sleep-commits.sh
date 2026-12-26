#!/usr/bin/env bash
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$DIR/lib/sleep-queue.sh"
WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check_eq(){ if [[ "$3" == "$2" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '${3:0:600}')"; fi; }
check_has(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected to contain '$2', got '${3:0:600}')"; fi; }

if [ ! -f "$LIB" ]; then
  echo "FAIL: $LIB does not exist"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

export HOME="$WORK/home"
mkdir -p "$HOME/.claude/state/sleep"
# shellcheck source=/dev/null
. "$LIB"

ROOT="$WORK/repo"
A="$WORK/a"; B="$WORK/b"; X="$WORK/x"
T=1790000000
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
at() { local when=$((T + $1)); shift; GIT_COMMITTER_DATE="$when +0000" git "$@"; }
commit() { at "$1" -C "$2" commit -q --allow-empty -m "at $1"; }
made() { printf 'commit\t%s' "$((T + $1))"; }
read_commits() { bash "$LIB" commits "$@" 2>&1; }

git -c init.defaultBranch=main init -q "$ROOT"
commit 0 "$ROOT"
at 10 -C "$ROOT" worktree add -q "$A" -b a
at 10 -C "$ROOT" worktree add -q "$B" -b b
check_eq "worktrees nobody has committed in hold no commit" "" "$(read_commits "$A" "$B")"

commit 100 "$A"
commit 200 "$B"
check_eq "the newest commit of all the worktrees is the answer" "$(made 200)" "$(read_commits "$A" "$B")"
check_eq "whatever order they are named in" "$(made 200)" "$(read_commits "$B" "$A")"
mkdir "$A/sub"
check_eq "a folder inside a worktree is not the worktree, so it is passed over" "" "$(read_commits "$A/sub")"

at 300 -C "$A" switch -q -c a2
check_eq "a branch switch is no commit" "$(made 100)" "$(read_commits "$A")"
at 400 -C "$A" reset -q --hard main
check_eq "nor is a reset" "$(made 100)" "$(read_commits "$A")"
at 500 -C "$A" merge -q --ff-only b
check_eq "the fast forward did land" "$(git -C "$B" rev-parse HEAD)" "$(git -C "$A" rev-parse HEAD)"
check_eq "a fast forward onto another's commits is no commit of this worktree's" "$(made 100)" "$(read_commits "$A")"
commit 600 "$B"
at 700 -C "$A" pull -q --ff-only "$ROOT" b
check_eq "the pull did bring the commit in" "$(git -C "$B" rev-parse HEAD)" "$(git -C "$A" rev-parse HEAD)"
check_eq "a pull that only moves forward is no commit either" "$(made 100)" "$(read_commits "$A")"
at 710 -C "$A" reset -q --hard main
at 712 -C "$A" branch -q --set-upstream-to=b
at 714 -C "$A" pull >/dev/null 2>&1
check_eq "a plain pull is recorded with no words of its own" "pull: Fast-forward" "$(git -C "$A" reflog show -1 --format=%gs HEAD)"
check_eq "nor is a plain pull that only moves forward" "$(made 100)" "$(read_commits "$A")"
at 716 -C "$A" reset -q --hard main
at 720 -C "$A" rebase -q b
check_eq "nor is a rebase with nothing of its own to replay" "$(made 100)" "$(read_commits "$A")"

at 800 -C "$A" merge -q --no-ff -m joined a
check_eq "a merge that makes a commit is one" "$(made 800)" "$(read_commits "$A")"
at 900 -C "$A" commit -q --amend --allow-empty -m reworded
check_eq "an amended commit is one" "$(made 900)" "$(read_commits "$A")"
echo one > "$B/file"
git -C "$B" add file
at 1000 -C "$B" commit -q -m "a file"
at 1100 -C "$A" cherry-pick b >/dev/null
check_eq "a cherry pick is one" "$(made 1100)" "$(read_commits "$A")"
git -C "$ROOT" worktree add -q "$WORK/ff" -b ff b~1
at 1150 -C "$WORK/ff" cherry-pick --ff b >/dev/null
check_eq "a cherry pick that only moves forward did move" "$(git -C "$B" rev-parse HEAD)" "$(git -C "$WORK/ff" rev-parse HEAD)"
check_eq "and is no commit" "" "$(read_commits "$WORK/ff")"
at 1200 -C "$A" revert --no-edit HEAD >/dev/null
check_eq "a revert is one" "$(made 1200)" "$(read_commits "$A")"
echo two > "$ROOT/other"
git -C "$ROOT" add other
at 1300 -C "$ROOT" commit -q -m "main moves"
at 1400 -C "$B" rebase -q main
check_eq "a rebase that replays this worktree's commits is one" "$(made 1400)" "$(read_commits "$B")"

P="$WORK/p"
git -C "$ROOT" worktree add -q "$P" -b p main~1
echo three > "$P/other"
git -C "$P" add other
at 1500 -C "$P" commit -q -m "a conflicting file"
at 1600 -C "$P" pull -q --rebase "$ROOT" main >/dev/null 2>&1
at 1610 -C "$P" rebase --abort
check_has "a pull that rebases did start and stop on a conflict" "(start)" "$(git -C "$P" reflog show --format=%gs HEAD)"
check_eq "and once aborted it is no commit" "$(made 1500)" "$(read_commits "$P")"
at 1620 -C "$P" reset -q --hard main~1
commit 1630 "$P"
at 1700 -C "$P" pull -q --rebase "$ROOT" main >/dev/null 2>&1
check_eq "a pull that rebases this worktree's commits onto another's is one" "$(made 1700)" "$(read_commits "$P")"
git -C "$B" format-patch -q -1 -o "$WORK/patches" b
at 1800 -C "$P" am -q "$WORK"/patches/*.patch
check_eq "a patch applied as a commit is one" "$(made 1800)" "$(read_commits "$P")"
at 1900 -C "$P" am -q "$WORK"/patches/*.patch >/dev/null 2>&1
at 1910 -C "$P" am --abort
check_eq "a patch that does not apply, given up, is none" "$(made 1800)" "$(read_commits "$P")"

check_eq "the primary checkout, which every session shares, is never one session's work" "" "$(read_commits "$ROOT")"

mkdir -p "$ROOT/.claude/worktrees/left-behind" "$WORK/no-repository"
out="$(read_commits "$WORK/gone" "$ROOT/.claude/worktrees/left-behind" "$WORK/no-repository" "$B")"; rc=$?
check_eq "a worktree that is gone, or a folder that is not one, is passed over" "$(made 1400)" "$out"
check_eq "and is no failure" 0 "$rc"
ln -s "$B" "$WORK/link"
check_eq "a worktree named through a link is read" "$(made 1400)" "$(read_commits "$WORK/link")"

git -C "$ROOT" worktree add -q "$X" -b x
commit 2000 "$X"
gitdir="$(git -C "$X" rev-parse --path-format=absolute --git-dir)"
unread="$(printf '%s\nunread\t%s' "$(made 1400)" "$X")"
sorted() { read_commits "$@" | sort; }
mv "$gitdir/logs/HEAD" "$WORK/kept-log"
check_eq "a worktree with no record of its own is named unread, never answered from its branch's record" "$unread" "$(sorted "$X" "$B")"
mv "$WORK/kept-log" "$gitdir/logs/HEAD"
check_eq "and is read again once its record is back" "$(made 2000)" "$(sorted "$X" "$B")"
cp "$gitdir/HEAD" "$WORK/kept-head"
echo garbled > "$gitdir/HEAD"
check_eq "a worktree git cannot open is named unread, never passed over as gone" "$unread" "$(sorted "$X" "$B")"
cp "$WORK/kept-head" "$gitdir/HEAD"
tip="$(git -C "$X" rev-parse HEAD)"
rm -f "$ROOT/.git/objects/${tip:0:2}/${tip:2}"
check_eq "a worktree whose record git fails to read is named unread" "$unread" "$(sorted "$X" "$B")"
check_eq "handed no folder it reads nothing" "" "$(read_commits)"
check_eq "a caller under set -e is never stopped by a worktree with no commit" 0 \
  "$(bash -c 'set -e; . "$1"; sleep_commits "$2" >/dev/null; echo $?' _ "$LIB" "$WORK/gone" 2>/dev/null)"

printf '\npassed: %s, failed: %s\n' "$pass" "$fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
