#!/usr/bin/env bash
# Tests for check-stale-worktrees.sh.
#
# A fake gh on PATH stands in for GitHub, so these cannot reach the network or read a real
# repository (L2). The fake records every call, which is what lets the test assert that the merged
# PR list is read ONCE for the whole run rather than once per worktree: a hook that runs on every
# prompt cannot pay a network call per worktree, and a count of calls is the only thing that can
# say which it does (L3).
#
# Every git call carries an identity, because a machine may have none configured and git then
# REFUSES to commit rather than defaulting, which fails on a fresh runner and nowhere else (L435).
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$DIR/check-stale-worktrees.sh"
TMP="$(mktemp -d)"
case "${TMP%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$TMP'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ # check <what> <expected substring> <actual>
  if [[ "$3" == *"$2"* ]]; then ok; else
    bad "$1"; echo "  expected to contain: $2"; echo "  actual: $3"
  fi
}
check_not(){ # check_not <what> <forbidden substring> <actual>
  if [[ "$3" != *"$2"* ]]; then ok; else bad "$1 (should not contain '$2')"; echo "  actual: $3"; fi
}
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi }

G(){ git -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }

# --- the fake gh -----------------------------------------------------------
# It answers the three questions the check asks: the merged pull request list, the open one
# (#2943), and the ones closed without merging (#2988), each already in the shape the check's --jq
# asks for.
mkdir -p "$TMP/bin"
cat >"$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$GH_CALLS"
if [ -n "${GH_FAIL:-}" ]; then echo "gh: simulated failure" >&2; exit 1; fi
case " $* " in
  *" --state open "*)
    if [ -n "${GH_OPEN_FAIL:-}" ]; then echo "gh: simulated failure reading open pull requests" >&2; exit 1; fi
    cat "$GH_OPEN" ;;
  *" --state closed "*)
    if [ -n "${GH_CLOSED_FAIL:-}" ]; then echo "gh: simulated failure reading closed pull requests" >&2; exit 1; fi
    cat "$GH_CLOSED" ;;
  *) cat "$GH_MERGED" ;;
esac
STUB
chmod +x "$TMP/bin/gh"
export GH_CALLS="$TMP/calls.log"
export GH_MERGED="$TMP/merged.tsv"
export GH_OPEN="$TMP/open.tsv"
export GH_CLOSED="$TMP/closed.tsv"
: >"$GH_MERGED"; : >"$GH_OPEN"; : >"$GH_CLOSED"
# The Mac's own sleep record and session registry are never read: a suite run on its own, outside
# the runner, would otherwise be judged by whatever the Mac is doing tonight (#2943).
export CLAUDE_SLEEP_RECORD="$TMP/sleep/current.json"
export CLAUDE_SESSION_REGISTRY_DIR="$TMP/sessions" CLAUDE_PROCESS_SESSIONS_DIR="$TMP/process-sessions"
# An empty registry and transcripts folder of its own, so no session is open unless a case writes one
# (#4516): a registry that is missing is one that cannot be read, which keeps every worktree.
export CLAUDE_PROJECTS_DIR="$TMP/projects"
mkdir -p "$CLAUDE_SESSION_REGISTRY_DIR" "$CLAUDE_PROJECTS_DIR" "$CLAUDE_PROCESS_SESSIONS_DIR"

OUT=""; RC=0
run(){ : >"$GH_CALLS"; OUT="$(STALE_WT_GH="$TMP/bin/gh" bash "$SCRIPT" "$@" 2>&1)"; RC=$?; }

# --- a directory that is not a repository ----------------------------------
# Refusing, rather than reporting nothing to remove: the two are indistinguishable to a reader and
# only one of them is true (L98).
mkdir -p "$TMP/notarepo"
run "$TMP/notarepo"
check_eq "a directory outside any repository exits 2" 2 "$RC"
check "and says why it could not judge" "not inside a git repository" "$OUT"

# --- a repository with no agent worktrees ----------------------------------
# The ordinary case in every project but this one, and a real answer rather than a refusal.
REPO="$TMP/repo"; mkdir -p "$REPO"; G -C "$REPO" init -q -b main
printf 'x\n' >"$REPO/f.txt"; G -C "$REPO" add f.txt; G -C "$REPO" commit -qm base
run "$REPO"
check_eq "a repository with no worktree directory exits 0" 0 "$RC"
check_eq "and says nothing at all" "" "$OUT"
check_eq "and asks GitHub nothing, so it costs nothing in the common case" "" "$(cat "$GH_CALLS")"

# --- every kind of worktree, in one repository -----------------------------
# All together, because what has to hold is that each is judged on its OWN facts: a run holding
# only the landed one could not show that a dirty, busy or newer one is left alone.
WT="$REPO/.claude/worktrees"; mkdir -p "$WT"
REPO_REAL="$(cd "$REPO" && pwd -P)"
merged(){ printf '%s\t%s\t%s\n' "$1" "$(G -C "$2" rev-parse "${3:-HEAD}")" "$4" >>"$GH_MERGED"; }
# Each branch carries one commit of its own, found on no other branch, as a real agent's does. A
# branch with none would be judged by what is on main instead (#2309), which is not what these
# cases are about.
add(){ G -C "$REPO" worktree add -q -b "$1" "$WT/$2" >/dev/null 2>&1; G -C "$WT/$2" commit -q --allow-empty -m "work on $1"; }
# Files written by the fixture are seconds old, and a worktree changed recently is kept, so every
# one is aged except the one whose recency is the point (the same check, with nothing faked).
age(){ find "$WT/$1" -exec touch -t 202601010000 {} + 2>/dev/null; }

add fix/415-landed agent-landed; merged fix/415-landed "$WT/agent-landed" HEAD 415
# Pushed to again after this worktree's last commit, from somewhere else: the PR's last commit is
# one this worktree never had, and every commit it does have was in the PR.
add fix/416-contained agent-contained
G -C "$WT/agent-contained" commit -q --allow-empty -m "pushed later from elsewhere"
merged fix/416-contained "$WT/agent-contained" HEAD 416
G -C "$WT/agent-contained" reset -q --hard HEAD~1
add fix/417-newer agent-newer; merged fix/417-newer "$WT/agent-newer" HEAD 417
G -C "$WT/agent-newer" commit -q --allow-empty -m "after the merge"
add fix/9999-open agent-open
add fix/382-dirty agent-dirty; merged fix/382-dirty "$WT/agent-dirty" HEAD 382
add fix/418-recent agent-recent; merged fix/418-recent "$WT/agent-recent" HEAD 418
add fix/419-busy agent-busy; merged fix/419-busy "$WT/agent-busy" HEAD 419
add fix/420-gone agent-gone
printf 'fix/420-gone\t1111111111111111111111111111111111111111\t420\n' >>"$GH_MERGED"
G -C "$REPO" worktree add -q --detach "$WT/agent-detached" >/dev/null 2>&1
G -C "$WT/agent-detached" commit -q --allow-empty -m "made on no branch"
for d in landed contained newer open dirty busy gone detached; do age "agent-$d"; done
# The dirty one's PR merged too, so this pins the ORDER of the rules: uncommitted work has to win,
# or the one worktree somebody is standing in is the one removed.
printf 'work in progress\n' >"$WT/agent-dirty/wip.txt"
# Started by a subshell that ends at once and writes nowhere, its pid recorded in a file, so the
# sleep is never this suite's child: one that ran out while a check below was printing would cut the
# line short on bash 3.2 (L1035, #2040). It still runs inside the folder, which is all that is asked.
( cd "$WT/agent-busy" || exit 1
  sleep 120 </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$TMP/busy.pid" ) </dev/null >/dev/null 2>&1
BUSY="$(cat "$TMP/busy.pid" 2>/dev/null)"
trap 'kill "$BUSY" 2>/dev/null; rm -rf "$TMP"' EXIT

# Whether anything running can be seen inside a folder depends on lsof or /proc, which this suite
# cannot install. Without either, the busy case is UNMEASURED rather than passed (L411).
CAN_SEE_USE=0
{ command -v lsof >/dev/null 2>&1 || [ -d /proc/self/cwd ]; } && CAN_SEE_USE=1

# REPORT, the default: it names what has landed and removes nothing.
run "$REPO"
check_eq "a repository holding landed worktrees exits 1" 1 "$RC"
check "a worktree at its merged PR's last commit is called stale, naming the PR" "STALE agent-landed [fix/415-landed]: PR #415 merged" "$OUT"
check "and carries the exact command that removes it" \
  "git -C $REPO_REAL worktree remove $REPO_REAL/.claude/worktrees/agent-landed" "$OUT"
check "a worktree its PR went past is stale too, every commit of it having merged" "STALE agent-contained" "$OUT"
check "a worktree with commits its PR never held is kept" "keeping agent-newer [fix/417-newer]: it has commits PR #417 never held" "$OUT"
check "a worktree with no merged PR is kept" "keeping agent-open [fix/9999-open]: no merged PR has this branch" "$OUT"
check "#2309 and says its own commit is on no remote branch, which is what keeps it" "keeping agent-open [fix/9999-open]: no merged PR has this branch, and 1 commit(s) on it are on no remote branch" "$OUT"
check "a worktree with uncommitted work is kept although its PR merged" "keeping agent-dirty" "$OUT"
check "and says that is why, in terms of what is in it" "uncommitted change(s)" "$OUT"
check "a worktree changed in the last six hours is kept although its PR merged" "keeping agent-recent [fix/418-recent]: something in it changed in the last 360 minutes" "$OUT"
check "a PR merged at a commit this repository lacks is kept, as unconfirmed" "keeping agent-gone [fix/420-gone]: PR #420 merged at a commit this repository does not have" "$OUT"
check "a worktree on no branch is kept" "keeping agent-detached" "$OUT"
check "the summary counts the landed against the total" "2 of 9 worktree(s)" "$OUT"
if [ "$CAN_SEE_USE" -eq 1 ]; then
  check "a worktree something is running in is kept although its PR merged" "keeping agent-busy [fix/419-busy]: a running process is working in it" "$OUT"
else
  echo "SUITE-PART-UNMEASURED neither lsof nor /proc here, so whether a busy worktree is seen cannot be tested"
fi
check_eq "the merged PRs are read once for the whole run, not once per worktree" \
  1 "$(grep -c 'pr list --state merged' "$GH_CALLS" || true)"
check_eq "#2943 and the open PRs once, not once per worktree" \
  1 "$(grep -c 'pr list --state open' "$GH_CALLS" || true)"
check_eq "it removes nothing without --remove, including the ones it called stale" 9 "$(ls "$WT" | wc -l | tr -d ' ')"

# What a worktree costs to inspect is paid only by one that could be removed (#1247). Asking git
# for its status walks the whole tree, so a worktree whose PR has not landed is settled by that
# alone and never asked. Counted through a git on PATH that logs each call, never timed (L224):
# the five whose PR landed are asked, and the four that did not (newer, open, gone, detached) are not.
REAL_GIT="$(command -v git)"
mkdir -p "$TMP/shim"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$GIT_LOG"\nexec "%s" "$@"\n' "$REAL_GIT" >"$TMP/shim/git"
chmod +x "$TMP/shim/git"
export GIT_LOG="$TMP/git.log"; : >"$GIT_LOG"
OUT="$(PATH="$TMP/shim:$PATH" STALE_WT_GH="$TMP/bin/gh" bash "$SCRIPT" "$REPO" 2>&1)"
check "the shimmed run still judges every worktree" "2 of 9 worktree(s)" "$OUT"
check_eq "only the worktrees whose PR landed are asked for their status" 5 "$(grep -c 'status --porcelain' "$GIT_LOG" || true)"

# REMOVE, with no time left: nothing is removed, and it says the rest wait for the next run.
: >"$GH_CALLS"
OUT="$(STALE_WT_GH="$TMP/bin/gh" STALE_WT_BUDGET_SECS=0 bash "$SCRIPT" --remove "$REPO" 2>&1)"; RC=$?
check_eq "a run out of time removes nothing" 9 "$(ls "$WT" | wc -l | tr -d ' ')"
check "and says the landed ones are left for the next run" "2 landed worktree(s) left for the next run" "$OUT"

# REMOVE: the two landed ones go, every other one stays, and each branch is kept.
run --remove "$REPO"
check_eq "a run that removed worktrees exits 1, so what it did is said" 1 "$RC"
check "the landed worktree is removed, and says why" "removed agent-landed [fix/415-landed]: PR #415 merged" "$OUT"
check "the one its PR went past is removed" "removed agent-contained" "$OUT"
check_eq "its folder is gone" "no" "$([ -e "$WT/agent-landed" ] && echo yes || echo no)"
check_eq "and git no longer lists it" 0 "$(git -C "$REPO" worktree list --porcelain | grep -c 'agent-landed' || true)"
check_eq "its branch is kept, so its commits can be had back" 0 "$(G -C "$REPO" rev-parse -q --verify fix/415-landed >/dev/null; echo $?)"
remaining=0
for d in newer open dirty recent busy gone detached; do [ -d "$WT/agent-$d" ] && remaining=$((remaining + 1)); done
check_eq "every worktree it kept is still there" 7 "$remaining"
check_eq "and the dirty one still holds its work" "work in progress" "$(cat "$WT/agent-dirty/wip.txt")"
check "the summary says how many were removed" "removed 2 of 9 worktree(s)" "$OUT"
MARKS="$(cd "$REPO" && cd "$(git rev-parse --git-common-dir)" && pwd -P)/claude-worktree-removing"
check_eq "a removal that finished leaves no progress marker behind" "" "$(ls "$MARKS" 2>/dev/null)"

# --- a removal cut off part way (L617) --------------------------------------
# A `git worktree remove` killed part way leaves a part deleted folder that git still lists, and
# what is left reads as uncommitted DELETIONS, so without a marker every later run keeps it for ever
# as a worktree somebody is working in. Measured 2026-10-16: killed 80ms in, 2412 of 3000 files were
# left and git status showed 588 " D" lines and nothing else. The marker is the check's own, written
# before each removal and cleared after it, so this fixture writes it the way the check does.
cut_off(){ # cut_off <name> <branch> <PR>: a landed worktree whose removal stopped part way
  add "$2" "$1"
  printf 'a\n' >"$WT/$1/a.txt"; printf 'b\n' >"$WT/$1/b.txt"
  G -C "$WT/$1" add a.txt b.txt; G -C "$WT/$1" commit -qm files
  merged "$2" "$WT/$1" HEAD "$3"
  mkdir -p "$MARKS"; printf '%s\n' "$REPO_REAL/.claude/worktrees/$1" >"$MARKS/$1"
  rm -f "$WT/$1/a.txt"
  age "$1"
}
cut_off agent-cut fix/500-cut 500
cut_off agent-cut-changed fix/501-cut 501
printf 'somebody wrote this since\n' >"$WT/agent-cut-changed/b.txt"
age agent-cut-changed
# A marker for a worktree git no longer lists is a removal that finished after all.
printf '%s\n' "$REPO_REAL/.claude/worktrees/agent-long-gone" >"$MARKS/agent-long-gone"

run "$REPO"
check "report mode names a removal that was cut off, with the command that finishes it" \
  "CUT OFF agent-cut [fix/500-cut]" "$OUT"
check_eq "and finishes nothing" yes "$([ -d "$WT/agent-cut" ] && echo yes || echo no)"
run --remove "$REPO"
check "a removal cut off with nothing but deletions in it is finished" "finished removing agent-cut [fix/500-cut]" "$OUT"
check_eq "its folder is gone" no "$([ -d "$WT/agent-cut" ] && echo yes || echo no)"
check_eq "and so is its marker" no "$([ -e "$MARKS/agent-cut" ] && echo yes || echo no)"
check_not "it is not also kept as holding uncommitted changes" "keeping agent-cut [" "$OUT"
check "one changed since the cut is not finished, and says so loudly" \
  "keeping agent-cut-changed [fix/501-cut]: an earlier removal of it was cut off part way, and something in it has changed since" "$OUT"
check_eq "its folder stays" yes "$([ -d "$WT/agent-cut-changed" ] && echo yes || echo no)"
check_eq "with the change in it" "somebody wrote this since" "$(cat "$WT/agent-cut-changed/b.txt")"
check_eq "a marker for a worktree git no longer lists is cleared" no "$([ -e "$MARKS/agent-long-gone" ] && echo yes || echo no)"
G -C "$REPO" worktree remove --force "$WT/agent-cut-changed" >/dev/null 2>&1; rm -f "$MARKS/agent-cut-changed"

# --- a removal git refuses, and one that fails part way --------------------
# A refusal before anything is deleted leaves nothing to finish, so its marker goes (the case is
# staged with a git that refuses, under the locks below). A lock that is not a Claude agent's is
# never put to git at all: it keeps the worktree before any removal starts, so no marker is written.
# A failure PART WAY is different, measured 2026-10-16 with one unwritable folder: git
# deleted the worktree's own files and its registration, stopped at that folder, and left a plain
# folder git no longer lists. Clearing the marker there would leave it unexplained for ever, so the
# marker stays and every later run names it as a folder to delete by hand.
add fix/510-locked agent-locked; merged fix/510-locked "$WT/agent-locked" HEAD 510; age agent-locked
G -C "$REPO" worktree lock "$WT/agent-locked"
add fix/511-unwritable agent-unwritable
mkdir -p "$WT/agent-unwritable/z"; printf 'z\n' >"$WT/agent-unwritable/z/z.txt"
G -C "$WT/agent-unwritable" add z; G -C "$WT/agent-unwritable" commit -qm z
merged fix/511-unwritable "$WT/agent-unwritable" HEAD 511; age agent-unwritable
chmod 555 "$WT/agent-unwritable/z"
trap 'chmod -R u+w "$TMP" 2>/dev/null; kill "$BUSY" 2>/dev/null; rm -rf "$TMP"' EXIT
CAN_DENY=1
# Braced, so the redirect's own refusal is silenced too: bash opens redirects left to right, and a
# trailing 2>/dev/null comes too late for the one before it.
{ : >"$WT/agent-unwritable/z/probe"; } 2>/dev/null && { CAN_DENY=0; rm -f "$WT/agent-unwritable/z/probe"; }
run --remove "$REPO"
check "a worktree locked with no reason is kept before any removal is tried" "keeping agent-locked [fix/510-locked]: git has it locked, and not by a Claude agent (no reason given), so the lock is left alone" "$OUT"
check_eq "and leaves no marker" no "$([ -e "$MARKS/agent-locked" ] && echo yes || echo no)"
if [ "$CAN_DENY" -eq 1 ]; then
  check "a removal that fails part way is said" "keeping agent-unwritable [fix/511-unwritable]: git would not remove it" "$OUT"
  check_eq "and its marker stays, since part of it is gone" yes "$([ -e "$MARKS/agent-unwritable" ] && echo yes || echo no)"
  run --remove "$REPO"
  check "the next run names what git left as a plain folder to delete by hand" \
    "keeping agent-unwritable: an earlier removal of it stopped part way after git had already let go of it" "$OUT"
  check "with the command that deletes it" "rm -rf $REPO_REAL/.claude/worktrees/agent-unwritable" "$OUT"
  check_eq "and deletes nothing itself" yes "$([ -d "$WT/agent-unwritable" ] && echo yes || echo no)"
else
  echo "SUITE-PART-UNMEASURED a folder made unwritable here can still be written (running as root?), so a removal failing part way cannot be staged"
fi
chmod -R u+w "$WT/agent-unwritable" 2>/dev/null; rm -rf "$WT/agent-unwritable"; rm -f "$MARKS/agent-unwritable"

# And when that plain folder is ALL that is left, git lists no worktree at all, which is the case
# the check answers "nothing here" to before it reads anything else. The marker has to be read
# first, or the one folder it exists to explain is never named.
if [ "$CAN_DENY" -eq 1 ]; then
  SOLO="$TMP/solo"; mkdir -p "$SOLO"; G -C "$SOLO" init -q -b main
  printf 'x\n' >"$SOLO/f.txt"; G -C "$SOLO" add f.txt; G -C "$SOLO" commit -qm base
  SOLO_WT="$SOLO/.claude/worktrees"; mkdir -p "$SOLO_WT"
  G -C "$SOLO" worktree add -q -b fix/520-solo "$SOLO_WT/agent-solo" >/dev/null 2>&1
  mkdir -p "$SOLO_WT/agent-solo/z"; printf 'z\n' >"$SOLO_WT/agent-solo/z/z.txt"
  G -C "$SOLO_WT/agent-solo" add z; G -C "$SOLO_WT/agent-solo" commit -qm z
  merged fix/520-solo "$SOLO_WT/agent-solo" HEAD 520
  find "$SOLO_WT/agent-solo" -exec touch -t 202601010000 {} + 2>/dev/null
  chmod 555 "$SOLO_WT/agent-solo/z"
  run --remove "$SOLO"
  check "a lone worktree whose removal fails part way is said" "keeping agent-solo [fix/520-solo]: git would not remove it" "$OUT"
  run --remove "$SOLO"
  check_eq "with no worktree left for git to list, the next run still has something to say" 1 "$RC"
  check "and names the plain folder left behind" "keeping agent-solo: an earlier removal of it stopped part way" "$OUT"
  chmod -R u+w "$SOLO_WT" 2>/dev/null
fi
G -C "$REPO" worktree unlock "$WT/agent-locked"; G -C "$REPO" worktree remove --force "$WT/agent-locked" >/dev/null 2>&1
G -C "$REPO" worktree prune

# --- a number that is a PREFIX of a merged branch is not merged -------------
add fix/41 agent-prefix; age agent-prefix
run "$REPO"
check "a branch that is only a prefix of a merged one is kept" "keeping agent-prefix [fix/41]: no merged PR has this branch" "$OUT"
G -C "$REPO" worktree remove --force "$WT/agent-prefix" >/dev/null 2>&1

# --- GitHub unreadable is not a clean tree ---------------------------------
# The same repository, and the one thing changed is that the answer cannot be had. Reporting them
# as fine here, or removing anything, is the failure this exit code exists to prevent (L98, L42).
add fix/421-later agent-later; merged fix/421-later "$WT/agent-later" HEAD 421; age agent-later
GH_FAIL=1 run --remove "$REPO"
check_eq "an unreadable merged PR list exits 2" 2 "$RC"
check "and says how many it therefore left unjudged" "8 worktree(s)" "$OUT"
check_eq "and removes nothing" "yes" "$([ -d "$WT/agent-later" ] && echo yes || echo no)"

# --- nothing merged yet ----------------------------------------------------
: >"$GH_MERGED"
run --remove "$REPO"
check_eq "a repo that has merged nothing exits 0" 0 "$RC"
check_not "and removes nothing" "removed" "$OUT"
check "while still saying what it kept and why" "keeping agent-later [fix/421-later]: no merged PR has this branch" "$OUT"

# --- a lock left by a Claude agent that is no longer running (#1282) --------
# Claude Code locks the worktree of a running agent with the reason
# "claude agent <name> (pid <pid> start <its start time>)", and git refuses to remove a locked
# worktree, so a lock outliving its agent kept a landed worktree for ever: on 2026-10-17 five of
# them, each locked for pid 95065, which died when the Mac went down the evening before. Which
# processes are running and when the machine booted are both injected (a fake ps reading a table,
# and a boot time), so nothing here depends on this machine's own processes, apart from the last
# case, which reads the real ps on purpose so the default lookup is proven too (L3, L411).
# Its own repository, so the counts the cases above assert are not disturbed.
LREPO="$TMP/locks"; mkdir -p "$LREPO"; G -C "$LREPO" init -q -b main
printf 'x\n' >"$LREPO/f.txt"; G -C "$LREPO" add f.txt; G -C "$LREPO" commit -qm base
LWT="$LREPO/.claude/worktrees"; mkdir -p "$LWT"
LREPO_REAL="$(cd "$LREPO" && pwd -P)"
ladd(){ # ladd <name> <branch> <PR> [lock reason]: a landed, clean, aged worktree, locked if given a reason
  G -C "$LREPO" worktree add -q -b "$2" "$LWT/$1" >/dev/null 2>&1
  merged "$2" "$LWT/$1" HEAD "$3"
  find "$LWT/$1" -exec touch -t 202601010000 {} + 2>/dev/null
  if [ -n "${4:-}" ]; then G -C "$LREPO" worktree lock --reason "$4" "$LWT/$1"; fi
}
lockof(){ # the lock git holds on one of these worktrees right now, or UNLOCKED
  git -C "$LREPO" worktree list --porcelain | awk -v p="worktree $LREPO_REAL/.claude/worktrees/$1" '
    $0 == p { f = 1; next } /^worktree / { f = 0 }
    f && /^locked/ { sub(/^locked ?/, ""); print; found = 1 }
    END { if (!found) print "UNLOCKED" }'
}
gone(){ [ -e "$LWT/$1" ] && echo no || echo yes; }

# The fake ps answers `ps -o lstart= -p <pid>` from a table of "pid<TAB>start", the way the real
# one does: the start on stdout and exit 0 for a running pid, nothing and exit 1 for one that is not.
cat >"$TMP/bin/ps" <<'STUB'
#!/usr/bin/env bash
pid=""; while [ $# -gt 0 ]; do [ "$1" = -p ] && { pid="$2"; shift; }; shift; done
printf '%s\n' "$pid" >>"$PS_CALLS"
if [ -n "${PS_FAIL:-}" ]; then echo "ps: simulated failure" >&2; exit 2; fi
line="$(awk -F'\t' -v p="$pid" '$1 == p { print $2; exit }' "$PS_TABLE")"
[ -n "$line" ] || exit 1
printf '%s\n' "$line"
STUB
chmod +x "$TMP/bin/ps"
export PS_CALLS="$TMP/ps-calls.log" PS_TABLE="$TMP/ps-table.tsv"
printf '4002\tThu Oct 15 12:00:00 2026\n4003\tFri Oct 16 08:30:00 2026\n' >"$PS_TABLE"
BOOT=1791590400   # Sat Oct 10 00:00:00 2026 UTC; every start below is days either side, so no time zone moves one across it

# A git on PATH that, when told to, refuses one removal (so the lock it lifted has to be put back)
# and, for another, has a new agent take the lock between the first look and the unlock (so the
# unlock has to see the lock it judged is no longer the one there).
mkdir -p "$TMP/lshim"
cat >"$TMP/lshim/git" <<STUB
#!/usr/bin/env bash
case " \$* " in
  *" worktree remove "*agent-lhalf*)
    if [ -n "\${SHIM_HALF:-}" ]; then rm -f "$LWT/agent-lhalf/f.txt"; echo "fatal: simulated stop part way" >&2; exit 128; fi ;;
  *" worktree remove "*agent-lrefused*)
    if [ -n "\${SHIM_REFUSE:-}" ]; then echo "fatal: simulated refusal" >&2; exit 128; fi ;;
  # A stop part way that also leaves the worktree with a status git cannot give (#3355).
  *" worktree remove "*agent-lunread*)
    if [ -n "\${SHIM_UNREAD:-}" ]; then
      rm -f "$LWT/agent-lunread/f.txt"; printf 'not an index\n' > "$LREPO/.git/worktrees/agent-lunread/index"
      echo "fatal: simulated stop part way" >&2; exit 128
    fi ;;
  # A filter that cannot be turned off, appearing at the last moment before one removal: when the
  # removal asks which repository answers in that worktree, after the status it was judged by.
  *agent-l125" "*" rev-parse --path-format=absolute --git-common-dir "*)
    if [ -n "\${SHIM_125:-}" ]; then "$REAL_GIT" -C "$LREPO" config 'filter.e=q.clean' cat; fi ;;
  # The status is asked through dc_git (#3355), which writes its settings between the folder and
  # the command, so the two are no longer side by side.
  *agent-lrace" "*" status --porcelain"*)
    if [ -n "\${SHIM_RACE:-}" ]; then
      "$REAL_GIT" -C "$LREPO" worktree unlock "$LWT/agent-lrace"
      "$REAL_GIT" -C "$LREPO" worktree lock --reason "claude agent agent-lrace (pid 4010 start Sat Oct 17 09:00:00 2026)" "$LWT/agent-lrace"
    fi ;;
esac
exec "$REAL_GIT" "\$@"
STUB
chmod +x "$TMP/lshim/git"

lrun(){ : >"$PS_CALLS"; OUT="$(PATH="$TMP/lshim:$PATH" STALE_WT_GH="$TMP/bin/gh" AGENT_LOCK_PS="$TMP/bin/ps" AGENT_LOCK_BOOT_EPOCH="$BOOT" bash "$SCRIPT" "$@" "$LREPO" 2>&1)"; RC=$?; }

R_DEAD="claude agent agent-ldead (pid 4001 start Thu Oct 15 12:00:00 2026)"
R_LIVE="claude agent agent-llive (pid 4002 start Thu Oct 15 12:00:00 2026)"
R_REUSED="claude agent agent-lreused (pid 4003 start Thu Oct 15 12:00:00 2026)"
# ctime pads a one digit day with a second space, which a lock copied from it keeps.
R_PREBOOT="claude agent agent-lpreboot (pid 4004 start Mon Oct  5 12:00:00 2026)"
R_OTHER="kept on an external disk"
R_REFUSED="claude agent agent-lrefused (pid 4005 start Thu Oct 15 12:00:00 2026)"
R_RACE="claude agent agent-lrace (pid 4006 start Thu Oct 15 12:00:00 2026)"
ladd agent-ldead fix/601-dead 601 "$R_DEAD"
ladd agent-llive fix/602-live 602 "$R_LIVE"
ladd agent-lreused fix/603-reused 603 "$R_REUSED"
ladd agent-lpreboot fix/604-preboot 604 "$R_PREBOOT"
ladd agent-lother fix/605-other 605 "$R_OTHER"
ladd agent-lrefused fix/606-refused 606 "$R_REFUSED"
ladd agent-lrace fix/607-race 607 "$R_RACE"
R_HALF="claude agent agent-lhalf (pid 4007 start Thu Oct 15 12:00:00 2026)"
ladd agent-lhalf fix/610-half 610 "$R_HALF"
# The older format, with no start time: a pid nothing has is gone, a running one cannot be told
# from a reuse.
R_OLDDEAD="claude agent agent-lolddead (pid 4008)"
R_OLDLIVE="claude agent agent-loldlive (pid 4002)"
ladd agent-lolddead fix/611-olddead 611 "$R_OLDDEAD"
ladd agent-loldlive fix/612-oldlive 612 "$R_OLDLIVE"

# REPORT: a stale agent lock is no reason to keep a landed worktree, so it is called stale with the
# unlock in its commands; a live agent's lock keeps its worktree; and nothing is unlocked, since a
# mode that reads like an inspection must change nothing (L206).
lrun
check "report mode calls a landed worktree whose agent is gone stale" "STALE agent-ldead [fix/601-dead]" "$OUT"
check "and says the lock was left by an agent that is gone, naming the pid" "pid 4001 is no longer running" "$OUT"
check "and carries the command that lifts the lock" "git -C $LREPO_REAL worktree unlock $LREPO_REAL/.claude/worktrees/agent-ldead" "$OUT"
check "a live agent's lock keeps its worktree, naming the pid" "keeping agent-llive [fix/602-live]: a Claude agent that is still running holds its lock (pid 4002" "$OUT"
check_not "and the live one is never called stale" "STALE agent-llive" "$OUT"
check_not "nor is one whose lock is not a Claude agent's, which --remove would not take" "STALE agent-lother" "$OUT"
check "a reused pid's lock keeps its worktree, since a start that does not match cannot prove the agent gone" \
  "keeping agent-lreused [fix/603-reused]: its lock names a pid now held by another process" "$OUT"
check "an older lock with no start time whose pid nothing has is called stale" "STALE agent-lolddead [fix/611-olddead]" "$OUT"
check "an older lock whose pid is running keeps its worktree, since a reuse cannot be ruled out" \
  "keeping agent-loldlive [fix/612-oldlive]: its lock names pid 4002, which is running, and records no start time" "$OUT"
for n in ldead lreused lpreboot lolddead; do
  check_eq "report mode leaves the lock on agent-$n alone" "claude agent agent-$n" "$(lockof "agent-$n" | cut -d' ' -f1-3)"
done

# REMOVE with neither the processes nor the boot time readable: nothing can say a lock is stale,
# so every agent lock is kept, and says why, rather than read as gone (L10, L11).
PS_FAIL=1 BOOT=unknown lrun --remove
for n in ldead lreused lpreboot llive lolddead; do
  check "an unreadable process list keeps agent-$n, saying so" "keeping agent-$n" "$OUT"
  check_eq "with agent-$n still there" no "$(gone "agent-$n")"
done
check "and the reason given is that it could not be read, with what ps said" \
  "whether that agent is still running could not be read (pid 4001, and ps said: ps: simulated failure)" "$OUT"
check_eq "and the lock it could not judge is left exactly as it was" "$R_DEAD" "$(lockof agent-ldead)"

# REMOVE with only the processes unreadable: a lock whose agent started before the machine last
# booted is stale without asking ps at all, since no process survives a boot.
PS_FAIL=1 lrun --remove
check "an agent started before the last boot has its worktree removed although ps cannot be read" \
  "removed agent-lpreboot [fix/604-preboot]" "$OUT"
check "and says the agent started before the machine last booted" "pid 4004 started Mon Oct 5 12:00:00 2026, before this machine last booted" "$OUT"
check_eq "its folder is gone" yes "$(gone agent-lpreboot)"
check_eq "and its branch is kept" 0 "$(G -C "$LREPO" rev-parse -q --verify fix/604-preboot >/dev/null; echo $?)"
check_eq "ps was never asked about the agent the boot already settled" 0 "$(grep -cx 4004 "$PS_CALLS" || true)"
check "while one started since the boot is kept, ps being unreadable" "keeping agent-ldead [fix/601-dead]: it is locked by a Claude agent" "$OUT"

# REMOVE, everything readable.
SHIM_REFUSE=1 SHIM_RACE=1 SHIM_HALF=1 lrun --remove
check "a landed worktree whose agent's pid is no longer running is removed" "removed agent-ldead [fix/601-dead]" "$OUT"
check_eq "its folder is gone" yes "$(gone agent-ldead)"
check "one whose pid is now held by a process started at another time is kept" "keeping agent-lreused [fix/603-reused]" "$OUT"
check "and says when the process holding the pid now started" "pid 4003 is now a different process, started Fri Oct 16 08:30:00 2026" "$OUT"
check_eq "its folder stays" no "$(gone agent-lreused)"
check_eq "and its lock is left exactly as it was" "$R_REUSED" "$(lockof agent-lreused)"
check "a live agent's worktree is kept" "keeping agent-llive [fix/602-live]: a Claude agent that is still running holds its lock" "$OUT"
check_eq "and its lock is left exactly as it was" "$R_LIVE" "$(lockof agent-llive)"
check "a lock that is not a Claude agent's keeps its worktree, naming the lock" "keeping agent-lother [fix/605-other]: git has it locked, and not by a Claude agent (kept on an external disk), so the lock is left alone" "$OUT"
check_eq "and that lock is left exactly as it was" "$R_OTHER" "$(lockof agent-lother)"
check "a removal git refuses after the stale lock is lifted is said" "keeping agent-lrefused [fix/606-refused]: git would not remove it" "$OUT"
check_eq "and the lock is put back exactly as it was found" "$R_REFUSED" "$(lockof agent-lrefused)"
LMARKS="$(cd "$LREPO" && cd "$(git rev-parse --git-common-dir)" && pwd -P)/claude-worktree-removing"
check_eq "and a refusal, nothing having been deleted, leaves no marker" no "$([ -e "$LMARKS/agent-lrefused" ] && echo yes || echo no)"
check "a lock that changed hands while the run was looking is not lifted" "keeping agent-lrace [fix/607-race]: its lock changed while this run was looking at it" "$OUT"
check_eq "and the new holder's lock is left in place" "claude agent agent-lrace (pid 4010 start Sat Oct 17 09:00:00 2026)" "$(lockof agent-lrace)"
check "an older lock whose pid nothing has has its worktree removed" "removed agent-lolddead [fix/611-olddead]" "$OUT"
check_eq "its folder is gone" yes "$(gone agent-lolddead)"
check "an older lock whose pid is running keeps its worktree" "keeping agent-loldlive [fix/612-oldlive]" "$OUT"
check_eq "and its lock is left exactly as it was" "$R_OLDLIVE" "$(lockof agent-loldlive)"
check "the summary counts the removals" "removed 2 of 9 worktree(s)" "$OUT"
# A removal that stops part way with the worktree still listed leaves it part deleted. Its marker
# stays for the next run to finish, and that finish (one --force) is refused on a locked worktree,
# so the dead agent's lock must NOT be put back there.
check "a removal stopped part way after the lock was lifted is said" "keeping agent-lhalf [fix/610-half]: git would not remove it" "$OUT"
check "and says the lock is not put back, so the next run can finish it" "is not put back, so the next run can finish the removal" "$OUT"
check_eq "the part deleted worktree is left unlocked" UNLOCKED "$(lockof agent-lhalf)"
check_eq "with its marker kept" yes "$([ -e "$LMARKS/agent-lhalf" ] && echo yes || echo no)"
lrun --remove
check "and the next run finishes that removal" "finished removing agent-lhalf [fix/610-half]" "$OUT"
check_eq "its folder is gone" yes "$(gone agent-lhalf)"
# A removal that stops part way and leaves a status git cannot give (#3355). Whether the worktree is
# whole or part deleted cannot be told, and until #3355 a failed status read as "no deleted files":
# the marker was cleared and the dead agent's lock put back, on a worktree that could be part
# deleted, which the finisher's one --force can then never take. So the marker stays and the lock
# stays off, as for one known to be part deleted, and the run says the status could not be read.
R_UNREAD="claude agent agent-lunread (pid 4009 start Thu Oct 15 12:00:00 2026)"
ladd agent-lunread fix/613-unread 613 "$R_UNREAD"
SHIM_UNREAD=1 lrun --remove
check "a removal stopped part way that leaves a status git cannot give is said" "keeping agent-lunread [fix/613-unread]: git would not remove it: fatal: simulated stop part way" "$OUT"
check "and says its status could not be read after that, so what was left cannot be told" "git could not read its status after that" "$OUT"
check_eq "its marker is kept, since it may be part deleted" yes "$([ -e "$LMARKS/agent-lunread" ] && echo yes || echo no)"
check_eq "and the dead agent's lock is not put back on it" UNLOCKED "$(lockof agent-lunread)"
check_eq "its folder is still there" no "$(gone agent-lunread)"
lrun --remove
check "the next run does not force it either, its status still unreadable" "keeping agent-lunread [fix/613-unread]: an earlier removal of it was cut off part way, and git could not read its status now" "$OUT"
check_eq "and its folder is still there" no "$(gone agent-lunread)"
# A removal refused before git was asked to remove anything (exit 125), whose status cannot be asked
# for afterwards either: git deleted nothing, so the worktree is whole whatever its status would say.
# Its marker is cleared and its lock put back as found, never left as one that may be part deleted.
R_125="claude agent agent-l125 (pid 4011 start Thu Oct 15 12:00:00 2026)"
ladd agent-l125 fix/614-not-tried 614 "$R_125"
SHIM_125=1 lrun --remove
git -C "$LREPO" config --unset 'filter.e=q.clean'
check "a removal refused before git was asked is said as not tried, with why" "keeping agent-l125 [fix/614-not-tried]: its removal was not tried: dc_git: refused" "$OUT"
check_eq "nothing having been deleted, its marker is cleared though its status cannot be asked for" no "$([ -e "$LMARKS/agent-l125" ] && echo yes || echo no)"
check_eq "and its lock is put back exactly as it was found" "$R_125" "$(lockof agent-l125)"
check_eq "its folder is whole" no "$(gone agent-l125)"

# The REAL ps, and the real boot time, on a process this suite started: its lock, written the way
# Claude Code writes one (its start time as ps gives it under UTC), keeps its worktree, and the same
# pid with another start time does not.
(cd "$TMP" && exec sleep 120) &
LIVE=$!
trap 'kill "$LIVE" 2>/dev/null; chmod -R u+w "$TMP" 2>/dev/null; kill "$BUSY" 2>/dev/null; rm -rf "$TMP"' EXIT
LIVE_START="$(TZ=UTC ps -o lstart= -p "$LIVE" 2>/dev/null | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')"
if [ -n "$LIVE_START" ]; then
  ladd agent-lreal fix/608-real 608 "claude agent agent-lreal (pid $LIVE start $LIVE_START)"
  ladd agent-lrealold fix/609-realold 609 "claude agent agent-lrealold (pid $LIVE start Thu Jan  1 00:00:00 2026)"
  : >"$PS_CALLS"
  OUT="$(STALE_WT_GH="$TMP/bin/gh" bash "$SCRIPT" --remove "$LREPO" 2>&1)"; RC=$?
  check "the real ps sees a running agent's lock, and keeps its worktree" "keeping agent-lreal [fix/608-real]: a Claude agent that is still running holds its lock (pid $LIVE" "$OUT"
  check_eq "with its lock in place" "claude agent agent-lreal (pid $LIVE start $LIVE_START)" "$(lockof agent-lreal)"
  check "and the same pid in a lock from before the real boot is stale, so its worktree goes" "removed agent-lrealold [fix/609-realold]" "$OUT"
else
  echo "SUITE-PART-UNMEASURED ps here gave no start time for a process this suite started, so the real lookup cannot be tested"
fi
kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null

# --- every worktree git lists, wherever it lives (claude-config#2309) ---------
# On 2026-11-05 one work repository held 84 worktrees, 71 of them safe to remove by hand, and the
# sweep reached few: 23 sat in sibling folders made with `git worktree add`, 8 under a session's
# scratchpad, 9 inside .claude/worktrees under a name the session chose, and 9 were detached. Work
# that shipped inside a combined batch branch, its own PR closed or never opened, passed no rule at
# all. Rules 2 to 5 are unchanged, so every case kept below would also have been kept.
# Its own repository, with a remote, so the counts the cases above assert are not disturbed.
NAPPS="$TMP/apps"; NREPO="$NAPPS/proj"; mkdir -p "$NREPO"; G -C "$NREPO" init -q -b main
printf 'x\n' >"$NREPO/f.txt"; G -C "$NREPO" add f.txt; G -C "$NREPO" commit -qm base
G init -q --bare "$TMP/remote.git"
G -C "$NREPO" remote add origin "$TMP/remote.git"
G -C "$NREPO" push -q origin main >/dev/null 2>&1
G -C "$NREPO" remote set-head origin main >/dev/null 2>&1
NWT="$NREPO/.claude/worktrees"; mkdir -p "$NWT"
SCR="$TMP/private/claude-501/proj/sess/scratchpad"; mkdir -p "$SCR/task"
nwt(){ # nwt <branch> <folder>: a worktree on a new branch from main, with one commit of its own
  G -C "$NREPO" worktree add -q -b "$1" "$2" main >/dev/null 2>&1
  G -C "$2" commit -q --allow-empty -m "work on $1"
}
ngone(){ [ -e "$1" ] && echo yes || echo no; }

# Removed: each has every commit somewhere other than its own branch, or is detached on main.
nwt feat/600-sib "$NAPPS/proj-wt-1"                     # a sibling folder, merged into main
G -C "$NREPO" merge -q --no-ff -m "merge sib" feat/600-sib >/dev/null 2>&1
nwt feat/551-send-to "$NWT/send-to"                     # a session's own name; its PR was closed, its work
G -C "$NREPO" branch batch/combined feat/551-send-to    # shipped inside a batch merged into main
G -C "$NREPO" merge -q --no-ff -m "merge batch" batch/combined >/dev/null 2>&1
G -C "$NREPO" push -q origin main >/dev/null 2>&1
: >"$GH_MERGED"; merged batch/combined "$NREPO" batch/combined 560
nwt build/b-figures "$NAPPS/proj-7"                     # no PR at all, its commits pushed to a remote branch
# Pushed long ago: a branch pushed within the last day is kept for the PR that may follow (#2988).
npush(){ GIT_COMMITTER_DATE="2026-01-01T00:00:00 +0000" G -C "$1" push -q origin "$2" >/dev/null 2>&1; }
npush "$NAPPS/proj-7" build/b-figures

# Kept.
nwt build/a-told-lines "$SCR/task/wt"                   # a scratchpad worktree, carried by a local batch branch
G -C "$NREPO" branch batch/abc build/a-told-lines
nwt feat/601-unique "$NAPPS/proj-wt-2"                  # a commit found nowhere else
for k in c-dirty d-untracked e-recent f-busy g-locked h-broken; do
  nwt "build/$k" "$NAPPS/proj-$k"; npush "$NAPPS/proj-$k" "build/$k"   # each would otherwise qualify
done
G -C "$NREPO" worktree add -q --detach "$NAPPS/proj-detached-own" main >/dev/null 2>&1
G -C "$NAPPS/proj-detached-own" commit -q --allow-empty -m "made on no branch"   # a detached commit on no branch
G -C "$NREPO" worktree add -q --detach "$NAPPS/proj-detached-side" batch/abc >/dev/null 2>&1   # on a branch, not on main
if [ "$CAN_DENY" -eq 1 ]; then nwt build/i-unreadable "$NAPPS/proj-i-unreadable"; npush "$NAPPS/proj-i-unreadable" build/i-unreadable; fi
G -C "$NREPO" commit -q --allow-empty -m "on main here and not pushed"
G -C "$NREPO" worktree add -q --detach "$NAPPS/proj-sql" main >/dev/null 2>&1   # detached, for running SQL from main
for d in "$NAPPS"/proj-* "$SCR/task/wt" "$NWT/send-to"; do
  case "$d" in */proj-e-recent) ;; *) find "$d" -exec touch -t 202601010000 {} + 2>/dev/null ;; esac
done
printf 'changed\n' >"$NAPPS/proj-c-dirty/f.txt"; touch -t 202601010000 "$NAPPS/proj-c-dirty/f.txt"
printf 'new\n' >"$NAPPS/proj-d-untracked/new.txt"; touch -t 202601010000 "$NAPPS/proj-d-untracked/new.txt"
G -C "$NREPO" worktree lock --reason "watching a release" "$NAPPS/proj-g-locked"
# A worktree git cannot read: its .git file points nowhere, so `git status` fails in it.
cp "$NAPPS/proj-h-broken/.git" "$TMP/h-broken.git"
printf 'gitdir: %s/nowhere\n' "$TMP" >"$NAPPS/proj-h-broken/.git"
( cd "$NAPPS/proj-f-busy" || exit 1
  sleep 120 </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$TMP/nbusy.pid" ) </dev/null >/dev/null 2>&1
NBUSY="$(cat "$TMP/nbusy.pid" 2>/dev/null)"
trap 'kill "$NBUSY" 2>/dev/null; kill "$LIVE" 2>/dev/null; chmod -R u+w "$TMP" 2>/dev/null; kill "$BUSY" 2>/dev/null; rm -rf "$TMP"' EXIT
[ "$CAN_DENY" -eq 1 ] && chmod 000 "$NAPPS/proj-i-unreadable"

# An lsof that answers nothing has not shown that nothing runs there: every process has a working
# directory, this run's own shell included, so an empty answer is a failed one, and it keeps.
printf '#!/usr/bin/env bash\nexit 1\n' >"$TMP/bin/lsof-empty"; chmod +x "$TMP/bin/lsof-empty"
OUT="$(STALE_WT_LSOF="$TMP/bin/lsof-empty" STALE_WT_GH="$TMP/bin/gh" bash "$SCRIPT" --remove "$NREPO" 2>&1)"; RC=$?
check "#2309 an lsof that lists no process at all keeps the worktree, saying why" "proj-wt-1 [feat/600-sib]: lsof listed no running process at all, so whether anything is running in it cannot be seen" "$OUT"
check_eq "#2309 and removes nothing" yes "$(ngone "$NAPPS/proj-wt-1")"

run "$NREPO"
check "#2309 a landed sibling folder worktree is called stale in report mode" "STALE $(cd "$NAPPS" && pwd -P)/proj-wt-1 [feat/600-sib]: every commit on it is also on a remote branch" "$OUT"
check_eq "#2309 report mode removes nothing" yes "$(ngone "$NAPPS/proj-wt-1")"

run --remove "$NREPO"
check_eq "#2309 a run that removed worktrees exits 1" 1 "$RC"
check "#2309 a sibling folder worktree merged into main is removed" "removed $(cd "$NAPPS" && pwd -P)/proj-wt-1 [feat/600-sib]: every commit on it is also on a remote branch" "$OUT"
check_eq "#2309 its folder is gone" no "$(ngone "$NAPPS/proj-wt-1")"
check_eq "#2309 its branch is kept" 0 "$(G -C "$NREPO" rev-parse -q --verify feat/600-sib >/dev/null; echo $?)"
check "#6045 a scratchpad worktree whose commits only a local batch branch holds is kept" "scratchpad/task/wt [build/a-told-lines]: no merged PR has this branch, and 1 commit(s) on it are on no remote branch, and none of the newest 400 merged pull requests is known to hold them" "$OUT"
check_eq "#6045 and is still there" yes "$(ngone "$SCR/task/wt")"
check "#2309 a batch carried branch with a closed PR, on main by another route, is removed" "removed send-to [feat/551-send-to]: every commit on it is also on a remote branch" "$OUT"
check_eq "#2309 its folder is gone" no "$(ngone "$NWT/send-to")"
check "#2309 a branch with no PR whose commits are on a remote branch is removed" "proj-7 [build/b-figures]: every commit on it is also on a remote branch" "$OUT"
check_eq "#2309 its folder is gone" no "$(ngone "$NAPPS/proj-7")"
check "#2309 a detached worktree at a main commit is removed" "proj-sql [no branch]: its HEAD is on main" "$OUT"
check_eq "#2309 its folder is gone" no "$(ngone "$NAPPS/proj-sql")"
check "#2309 the summary counts the removed" "removed 4 of" "$OUT"

check "#2309 a branch with a commit found nowhere else is kept" "proj-wt-2 [feat/601-unique]: no merged PR has this branch, and 1 commit(s) on it are on no remote branch, and none of the newest 400 merged pull requests is known to hold them" "$OUT"
check "#2309 uncommitted changes keep a worktree whose work landed" "proj-c-dirty [build/c-dirty]: it holds 1 uncommitted change(s)" "$OUT"
check "#2309 an untracked file keeps it too" "proj-d-untracked [build/d-untracked]: it holds 1 uncommitted change(s)" "$OUT"
check_eq "#2309 with the untracked file still there" new "$(cat "$NAPPS/proj-d-untracked/new.txt")"
check "#2309 a recent change keeps it" "proj-e-recent [build/e-recent]: something in it changed in the last 360 minutes" "$OUT"
if [ "$CAN_SEE_USE" -eq 1 ]; then
  check "#2309 a process inside keeps it" "proj-f-busy [build/f-busy]: a running process is working in it" "$OUT"
else
  echo "SUITE-PART-UNMEASURED neither lsof nor /proc here, so a busy sibling worktree cannot be tested"
fi
check "#2309 a worktree git marks locked is kept" "proj-g-locked [build/g-locked]: git has it locked, and not by a Claude agent (watching a release)" "$OUT"
check "#2309 a worktree git cannot read is kept, saying why" "proj-h-broken [build/h-broken]: git could not read its status, so whether anything in it is uncommitted cannot be told" "$OUT"
check "#2309 a detached HEAD on no branch is kept" "proj-detached-own [no branch]: its HEAD is not on origin/main" "$OUT"
check "#2309 a detached HEAD on another branch but not on main is kept" "proj-detached-side [no branch]: its HEAD is not on origin/main" "$OUT"
if [ "$CAN_DENY" -eq 1 ]; then
  check "#2309 a worktree whose folder cannot be read is kept" "proj-i-unreadable [build/i-unreadable]: its folder cannot be read, so whether anything in it is uncommitted cannot be told" "$OUT"
  chmod 755 "$NAPPS/proj-i-unreadable"
  check_eq "#2309 and is still there" yes "$(ngone "$NAPPS/proj-i-unreadable/.git")"
else
  echo "SUITE-PART-UNMEASURED this user can read a folder it denied itself, so an unreadable worktree cannot be tested"
fi
for k in wt-2 c-dirty d-untracked e-recent f-busy g-locked h-broken detached-own detached-side; do
  check_eq "#2309 kept proj-$k is still there" yes "$(ngone "$NAPPS/proj-$k")"
done
check_not "#2309 the main checkout is never judged" "proj [main]" "$OUT"
check_eq "#2309 and is still there, whole" x "$(cat "$NREPO/f.txt")"
check_eq "#2309 no branch is deleted" 0 "$(for b in feat/600-sib build/a-told-lines feat/551-send-to build/b-figures; do G -C "$NREPO" rev-parse -q --verify "$b" >/dev/null || echo "$b"; done | grep -c . || true)"
cp "$TMP/h-broken.git" "$NAPPS/proj-h-broken/.git"
kill "$NBUSY" 2>/dev/null

# A repository whose default branch cannot be read keeps every detached worktree, since nothing can
# say its HEAD is saved anywhere.
DREPO="$TMP/nodefault"; mkdir -p "$DREPO"; G -C "$DREPO" init -q -b trunk
printf 'x\n' >"$DREPO/f.txt"; G -C "$DREPO" add f.txt; G -C "$DREPO" commit -qm base
G -C "$DREPO" worktree add -q --detach "$TMP/nodefault-sql" trunk >/dev/null 2>&1
find "$TMP/nodefault-sql" -exec touch -t 202601010000 {} + 2>/dev/null
run --remove "$DREPO"
check "#2309 with no default branch to read, a detached worktree is kept, saying why" "nodefault-sql [no branch]: which branch is the default could not be read" "$OUT"
check_eq "#2309 and is still there" yes "$(ngone "$TMP/nodefault-sql")"

# --just-merged is not widened: it still judges only an agent worktree under .claude/worktrees, and
# by its merged PR alone, since with the six hour rule off a fresh branch off main would qualify.
G -C "$NREPO" worktree add -q -b fix/602-jsib "$NAPPS/proj-jsib" main >/dev/null 2>&1
run --remove --just-merged "$NAPPS/proj-jsib" "$NREPO"
check_eq "#2309 --just-merged still refuses a worktree outside .claude/worktrees" 2 "$RC"
check_eq "#2309 and leaves it" yes "$(ngone "$NAPPS/proj-jsib")"
G -C "$NREPO" worktree add -q -b fix/603-jreach "$NWT/agent-jreach" main >/dev/null 2>&1
run --remove --just-merged "$NWT/agent-jreach" "$NREPO"
check "#2309 --just-merged keeps a worktree with no merged PR even when main holds its commits" "keeping agent-jreach [fix/603-jreach]: no merged PR has this branch" "$OUT"
check_eq "#2309 and leaves it" yes "$(ngone "$NWT/agent-jreach")"

UREPO="$TMP/urepo"; mkdir -p "$UREPO"; G -C "$UREPO" init -q -b main
printf 'x\n' >"$UREPO/f.txt"; G -C "$UREPO" add f.txt; G -C "$UREPO" commit -qm base
G init -q --bare "$TMP/uorigin.git"; G -C "$UREPO" remote add origin "$TMP/uorigin.git"
G -C "$UREPO" push -q origin main >/dev/null 2>&1
UWT="$UREPO/.claude/worktrees"; mkdir -p "$UWT"
UWT_REAL="$(cd "$UREPO" && pwd -P)/.claude/worktrees"
uadd(){ G -C "$UREPO" worktree add -q -b "$1" "$UWT/$2" main >/dev/null 2>&1; G -C "$UWT/$2" commit -q --allow-empty -m "work on $1"; }
ucopy(){ G -C "$UREPO" worktree add -q -b "$1" "$UWT/$2" "$3" >/dev/null 2>&1; }
udrop(){ G -C "$UREPO" worktree remove --force "$UWT/$1" >/dev/null 2>&1; G -C "$UREPO" branch -q -D "$2" >/dev/null 2>&1; }
ugone(){ [ -e "$UWT/$1" ] && echo no || echo yes; }
cp "$GH_MERGED" "$TMP/merged.before-6045"; : >"$GH_MERGED"
UNHELD="1 commit(s) on it are on no remote branch, and none of the newest 400 merged pull requests is known to hold them"
UNREAD="1 of those merged at a commit this repository does not have, so whether one of them did cannot be read"

uadd fix/6045-unpushed builder
ucopy review/6045-unpushed reviewer fix/6045-unpushed

uadd fix/714-elsewhere away-builder
printf 'fix/714-elsewhere\t2222222222222222222222222222222222222222\t714\n' >>"$GH_MERGED"
ucopy review/714-elsewhere away-review fix/714-elsewhere

uadd fix/713-mainin mainin-builder; merged fix/713-mainin "$UWT/mainin-builder" HEAD 713
ucopy review/713-mainin mainin-review fix/713-mainin
G -C "$UREPO" commit -q --allow-empty -m "main moves on"; G -C "$UREPO" push -q origin main >/dev/null 2>&1
G -C "$UWT/mainin-review" merge -q --no-ff -m "the reviewer merges main in" main >/dev/null 2>&1

uadd fix/712-own own-builder; merged fix/712-own "$UWT/own-builder" HEAD 712
ucopy review/712-own own-review fix/712-own
G -C "$UWT/own-review" commit -q --allow-empty -m "the reviewer's own commit"

uadd fix/711-behind behind-builder
ucopy review/711-behind behind-review fix/711-behind
G -C "$UWT/behind-builder" commit -q --allow-empty -m "a fix pushed after the review began"
merged fix/711-behind "$UWT/behind-builder" HEAD 711
udrop behind-builder fix/711-behind

uadd fix/710-merged done-builder; merged fix/710-merged "$UWT/done-builder" HEAD 710
ucopy review/710-merged done-review fix/710-merged
udrop done-builder fix/710-merged

uadd build/715-pushed pushed
GIT_COMMITTER_DATE="2026-01-01T00:00:00 +0000" G -C "$UWT/pushed" push -q origin build/715-pushed >/dev/null 2>&1
uadd build/716-ahead ahead
GIT_COMMITTER_DATE="2026-01-01T00:00:00 +0000" G -C "$UWT/ahead" push -q origin build/716-ahead >/dev/null 2>&1
G -C "$UWT/ahead" commit -q --allow-empty -m "made after the push"
find "$UWT" -exec touch -t 202601010000 {} + 2>/dev/null

grep -v "$(printf '\t710$')" "$GH_MERGED" >"$TMP/merged.cut"
GH_MERGED="$TMP/merged.cut" STALE_WT_LIMIT=4 run "$UREPO"
check "#6045 a review copy whose pull request is past the end of the merged list is kept, naming how many were read" \
  "keeping done-review [review/710-merged]: no merged PR has this branch, and 1 commit(s) on it are on no remote branch, and none of the newest 4 merged pull requests is known to hold them; $UNREAD" "$OUT"
check_not "#6045 and is not called stale" "STALE done-review" "$OUT"

mkdir -p "$TMP/shim-nobatch"
printf '#!/bin/sh\ncase " $* " in *" cat-file --batch-check "*) exit 1 ;; esac\nexec "%s" "$@"\n' "$REAL_GIT" >"$TMP/shim-nobatch/git"
chmod +x "$TMP/shim-nobatch/git"
OUT="$(PATH="$TMP/shim-nobatch:$PATH" STALE_WT_GH="$TMP/bin/gh" bash "$SCRIPT" --remove "$UREPO" 2>&1)"
check "#6045 when git cannot say which merged pull requests ended at a commit here, a review copy is kept, saying so" \
  "keeping done-review [review/710-merged]: no merged PR has this branch, and which merged pull requests ended at a commit this repository has could not be read" "$OUT"
check_eq "#6045 and is still there" no "$(ugone done-review)"
check "#6045 while a branch whose own pull request merged is still removed" "removed mainin-builder [fix/713-mainin]: PR #713 merged" "$OUT"

GH_FAIL=1 run --remove "$UREPO"
check_eq "#6045 a merged list that cannot be read exits 2" 2 "$RC"
check "#6045 and says so" "could not read the merged pull requests" "$OUT"
check_eq "#6045 and the review copy a merged pull request held is still there" no "$(ugone done-review)"

run "$UREPO"
check "#6045 report mode calls a review copy at its merged pull request's last commit stale, naming the pull request" \
  "STALE done-review [review/710-merged]: its HEAD is the last commit of merged PR #710, and nothing is uncommitted" "$OUT"
check_eq "#6045 and removes nothing" no "$(ugone done-review)"

run --remove --just-merged "$UWT_REAL/done-review" "$UREPO"
check "#6045 --just-merged still asks only for a merged pull request of the branch itself" "keeping done-review [review/710-merged]: no merged PR has this branch" "$OUT"
check_eq "#6045 and leaves the copy another branch's pull request held" no "$(ugone done-review)"

run --remove "$UREPO"
check "#6045 an unpushed branch with no pull request is kept though a review branch holds the same commit" \
  "keeping builder [fix/6045-unpushed]: no merged PR has this branch, and $UNHELD" "$OUT"
check "#6045 and so is the review copy cut from it" "keeping reviewer [review/6045-unpushed]: no merged PR has this branch, and $UNHELD" "$OUT"
check_eq "#6045 both are still there" "no no" "$(ugone builder) $(ugone reviewer)"
check "#6045 a review copy at its merged pull request's last commit is removed, its builder's branch gone" \
  "removed done-review [review/710-merged]: its HEAD is the last commit of merged PR #710 (its branch is kept)" "$OUT"
check_eq "#6045 its folder is gone, and its branch is kept" "yes 0" "$(ugone done-review) $(G -C "$UREPO" rev-parse -q --verify review/710-merged >/dev/null; echo $?)"
check "#6045 a review copy cut before the pull request's last commit is removed too" \
  "removed behind-review [review/711-behind]: every commit on it that no remote branch has was in a merged pull request (its branch is kept)" "$OUT"
check_eq "#6045 its folder is gone" yes "$(ugone behind-review)"
check "#6045 a review copy holding a commit of the reviewer's own is kept" "keeping own-review [review/712-own]: no merged PR has this branch, and $UNHELD" "$OUT"
check "#6045 and so is one the reviewer merged main into, the merge being a commit no pull request held" \
  "keeping mainin-review [review/713-mainin]: no merged PR has this branch, and $UNHELD" "$OUT"
check_eq "#6045 both are still there" "no no" "$(ugone own-review) $(ugone mainin-review)"
check "#6045 a branch whose pull request merged at a commit not here is kept though a review branch holds its commit" \
  "keeping away-builder [fix/714-elsewhere]: PR #714 merged at a commit this repository does not have, so whether it holds this worktree's commits cannot be read here, and $UNHELD; $UNREAD" "$OUT"
check "#6045 and so is its review copy, saying a pull request ended at a commit not here" \
  "keeping away-review [review/714-elsewhere]: no merged PR has this branch, and $UNHELD; $UNREAD" "$OUT"
check_eq "#6045 both are still there" "no no" "$(ugone away-builder) $(ugone away-review)"
check "#6045 a branch pushed long ago with no pull request is removed, as before" \
  "removed pushed [build/715-pushed]: every commit on it is also on a remote branch (its branch is kept)" "$OUT"
check_eq "#6045 its folder is gone" yes "$(ugone pushed)"
check "#6045 a pushed branch with a commit made since is kept" "keeping ahead [build/716-ahead]: no merged PR has this branch, and $UNHELD" "$OUT"
check_eq "#6045 and is still there" no "$(ugone ahead)"
check "#6045 the summary counts the three removed" "removed 3 of 10 worktree(s)" "$OUT"
cp "$TMP/merged.before-6045" "$GH_MERGED"

# --- one named worktree, just merged (claude-config#1521) --------------------
# merge-when-ready.sh asks about the one worktree of the branch it has just merged, the moment the
# merge lands, so the six hour recency rule is off: every file in that worktree is minutes old by
# construction. Every other rule still holds, and they are this script's, never a copy (L370). The
# worktrees here are NOT aged, which is the point: the sweep would keep every one of them.
JREPO="$TMP/justmerged"; mkdir -p "$JREPO"; G -C "$JREPO" init -q -b main
printf 'x\n' >"$JREPO/f.txt"; G -C "$JREPO" add f.txt; G -C "$JREPO" commit -qm base
JWT="$JREPO/.claude/worktrees"; mkdir -p "$JWT"
JREPO_REAL="$(cd "$JREPO" && pwd -P)"
jadd(){ G -C "$JREPO" worktree add -q -b "$1" "$JWT/$2" >/dev/null 2>&1; merged "$1" "$JWT/$2" HEAD "$3"; }
jadd fix/700-fresh agent-fresh 700
jadd fix/701-other agent-other 701; find "$JWT/agent-other" -exec touch -t 202601010000 {} + 2>/dev/null
jadd fix/702-jdirty agent-jdirty 702; printf 'half done\n' >"$JWT/agent-jdirty/wip.txt"
jadd fix/703-jnewer agent-jnewer 703; G -C "$JWT/agent-jnewer" commit -q --allow-empty -m "after the merge"
jadd fix/704-jbusy agent-jbusy 704
(cd "$JWT/agent-jbusy" && exec sleep 120) &
JBUSY=$!
trap 'kill "$JBUSY" 2>/dev/null; kill "$NBUSY" 2>/dev/null; kill "$LIVE" 2>/dev/null; chmod -R u+w "$TMP" 2>/dev/null; kill "$BUSY" 2>/dev/null; rm -rf "$TMP"' EXIT
jgone(){ [ -e "$JWT/$1" ] && echo no || echo yes; }

# Control: the sweep keeps a worktree this fresh, so what removes it below is the mode, not the age.
# In report mode, so the aged one beside it is still there for the case after.
run "$JREPO"
check "control: the sweep keeps a just merged worktree for its recency" "keeping agent-fresh [fix/700-fresh]: something in it changed in the last 360 minutes" "$OUT"
check_eq "control: and it is still there" no "$(jgone agent-fresh)"

run --remove --just-merged "$JREPO_REAL/.claude/worktrees/agent-fresh" "$JREPO"
check "#1521 a just merged, clean worktree is removed although every file in it is new" "removed agent-fresh [fix/700-fresh]: PR #700 merged" "$OUT"
check_eq "#1521 its folder is gone" yes "$(jgone agent-fresh)"
check_eq "#1521 its branch is kept" 0 "$(G -C "$JREPO" rev-parse -q --verify fix/700-fresh >/dev/null; echo $?)"
check_not "#1521 no other worktree is judged, so none is named" "agent-other" "$OUT"
check_eq "#1521 and the other landed one, aged and removable by the sweep, is left for the sweep" no "$(jgone agent-other)"
check_eq "#1521 the merged pull requests are read once" 1 "$(grep -c 'pr list --state merged' "$GH_CALLS" || true)"
check_eq "#2943 and the open ones not at all: the caller has just merged this branch's own" 0 "$(grep -c 'pr list --state open' "$GH_CALLS" || true)"
check "#1521 the summary counts the one worktree judged" "removed 1 of 1 worktree(s)" "$OUT"

run --remove --just-merged "$JWT/agent-jdirty" "$JREPO"
check "#1521 a just merged worktree holding uncommitted work is kept, saying so" "keeping agent-jdirty [fix/702-jdirty]: it holds 1 uncommitted change(s)" "$OUT"
check_eq "#1521 with its work still in it" "half done" "$(cat "$JWT/agent-jdirty/wip.txt")"
run --remove --just-merged "$JWT/agent-jnewer" "$JREPO"
check "#1521 a worktree with commits its pull request never held is kept" "keeping agent-jnewer [fix/703-jnewer]: it has commits PR #703 never held" "$OUT"
check_eq "#1521 and is still there" no "$(jgone agent-jnewer)"
run --remove --just-merged "$JWT/agent-jbusy" "$JREPO"
if [ "$CAN_SEE_USE" -eq 1 ]; then
  check "#1521 a just merged worktree a running process stands in is kept" "keeping agent-jbusy [fix/704-jbusy]: a running process is working in it" "$OUT"
  check_eq "#1521 and is still there" no "$(jgone agent-jbusy)"
else
  echo "SUITE-PART-UNMEASURED neither lsof nor /proc here, so a busy just merged worktree cannot be tested"
fi
kill "$JBUSY" 2>/dev/null; wait "$JBUSY" 2>/dev/null

# The allowance floor kept for merges (#4841) holds the sweep, a bulk reader, and never the look at
# the one worktree a merge has just landed: here the run they are part of is already stopped.
mkdir -p "$TMP/allowance"
printf '9999999999\tthe graphql allowance has 100 of 5000 left this hour\n' >"$TMP/allowance/gh-allowance-stop.stopped-run"
export GH_ALLOWANCE_STATE_DIR="$TMP/allowance"
GHA_RUN=stopped-run run "$JREPO"
check "#4841 the sweep is held under the allowance floor" "could not read the merged pull requests" "$OUT"
check_eq "#4841 ... and asks GitHub nothing" 0 "$(grep -c . "$GH_CALLS" || true)"
GHA_RUN=stopped-run run --remove --just-merged "$JWT/agent-other" "$JREPO"
check "#4841 a just merged worktree is judged under the floor all the same" "removed agent-other [fix/701-other]: PR #701 merged" "$OUT"
check_eq "#4841 ... from the merged list, read as ever" 1 "$(grep -c 'pr list --state merged' "$GH_CALLS" || true)"
unset GH_ALLOWANCE_STATE_DIR
mkdir -p "$TMP/no-floor"; cp "$SCRIPT" "$TMP/no-floor/"; cp -RL "$DIR/lib" "$TMP/no-floor/lib"; rm "$TMP/no-floor/lib/gh-allowance.sh"
SCRIPT="$TMP/no-floor/check-stale-worktrees.sh" run "$JREPO"
check_eq "#5757 a sweep that cannot load the floor is refused" 2 "$RC"
check "#5757 ... naming the missing file, never GitHub" "lib/gh-allowance.sh is missing" "$OUT"
check_eq "#5757 ... and asks GitHub nothing" 0 "$(grep -c . "$GH_CALLS" || true)"

# A folder that is not one of the repository's agent worktrees is refused, not reported clean (L98).
run --remove --just-merged "$JREPO_REAL" "$JREPO"
check_eq "#1521 a folder that is not an agent worktree exits 2" 2 "$RC"
check "#1521 and says why nothing was judged" "is not an agent worktree git lists under" "$OUT"
run --remove --just-merged "$JWT/agent-nothing-here" "$JREPO"
check_eq "#1521 so does a worktree git does not list" 2 "$RC"
run --just-merged
check_eq "#1521 --just-merged with no folder named is refused" 2 "$RC"

# --- #2943: an open pull request, or a session working overnight, keeps its worktree ----------
# What happened in a work repository on the night of 2026-11-13: a session's worktree, its branch
# pushed and its pull request open, untouched for seven hours while the session slept, was removed
# by the sweep under "every commit on it is also on another branch", the pushed copy being that
# other branch. The same rule removed agent-a881fb0ec22bfa0f7 here at 08:33 ET on 2026-11-14 while
# its PR, #2929, was open. Each worktree below is pushed, clean, aged and idle, so every one of them
# passes every rule the sweep had before #2943: only the open PR or the sleeping worker keeps it.
SREPO="$TMP/srepo"; mkdir -p "$SREPO"; G -C "$SREPO" init -q -b main
printf 'x\n' >"$SREPO/f.txt"; G -C "$SREPO" add f.txt; G -C "$SREPO" commit -qm base
G init -q --bare "$TMP/sorigin.git"; G -C "$SREPO" remote add origin "$TMP/sorigin.git"
G -C "$SREPO" push -q origin main >/dev/null 2>&1
SWT="$SREPO/.claude/worktrees"; mkdir -p "$SWT"
SWT_REAL="$(cd "$SREPO" && pwd -P)/.claude/worktrees"
# Pushed long ago unless PUSHED_AT says when: git dates the push's record of the remote branch by
# GIT_COMMITTER_DATE, the same record a real push leaves, and a branch pushed within the last day is
# kept for the pull request that may follow (#2988), which is not what these cases are about.
sadd(){
  G -C "$SREPO" worktree add -q -b "$1" "$SWT/$2" >/dev/null 2>&1
  G -C "$SWT/$2" commit -q --allow-empty -m "work on $1"
  GIT_COMMITTER_DATE="${PUSHED_AT:-2026-01-01T00:00:00 +0000}" G -C "$SWT/$2" push -q origin "$1" >/dev/null 2>&1
  find "$SWT/$2" -exec touch -t 202601010000 {} + 2>/dev/null
}
sgone(){ [ -e "$SWT/$1" ] && echo no || echo yes; }
: >"$GH_MERGED"; : >"$GH_OPEN"

sadd fix/800-open-pr agent-openpr
sadd fix/801-pushed agent-pushed
printf 'fix/800-open-pr\t800\n' >"$GH_OPEN"
run --remove "$SREPO"
check "#2943 a worktree whose branch has an open pull request is kept, naming it" "keeping agent-openpr [fix/800-open-pr]: its branch has an open pull request, #800" "$OUT"
check_eq "#2943 and is still there" no "$(sgone agent-openpr)"
check "#2943 control: a pushed worktree with no open pull request is still removed" "removed agent-pushed [fix/801-pushed]: every commit on it is also on a remote branch" "$OUT"
check_eq "#2943 control: and is gone" yes "$(sgone agent-pushed)"
check_eq "#2988 control: no branch pushed in the last day, so the closed pull requests are never asked" \
  0 "$(grep -c 'pr list --state closed' "$GH_CALLS" || true)"

# The open pull requests cannot be read: nothing is removed, and the log the runner keeps (the
# check's stderr, in its .last record) says why.
sadd fix/802-unread agent-unread
GH_OPEN_FAIL=1 run --remove "$SREPO"
check_eq "#2943 an unreadable open pull request list exits 2" 2 "$RC"
check "#2943 and says so" "could not read the open pull requests" "$OUT"
check_eq "#2943 and removes nothing" no "$(sgone agent-unread)"
# A page as full as the limit asked may have left an open one out, which would read as none (L24).
STALE_WT_OPEN_LIMIT=1 run --remove "$SREPO"
check_eq "#2943 an open pull request list as long as its limit exits 2" 2 "$RC"
check "#2943 and says the list may be cut short" "as many as were asked for" "$OUT"
check_eq "#2943 and removes nothing" no "$(sgone agent-unread)"

# Sleep mode: a worker session the record names has edited a file in a worktree whose branch has no
# pull request yet. The record is valid for this boot: its boot time is this boot's where sysctl
# can read it, and with no boot session the time decides (lib/sleep.sh).
mkdir -p "$TMP/sleep" "$TMP/sessions"
BOOT_NOW="$(sysctl -n kern.boottime 2>/dev/null | sed -n '1s/^[^0-9]*sec *= *\([0-9][0-9]*\).*/\1/p')"
NOW_MS="$(( $(date +%s) * 1000 ))"
sleep_record(){ # sleep_record <until ms> <workers as a JSON list>
  printf '{"v":1,"generation":"g1","since":%s,"until":%s,"night":"2026-11-13","bootTime":%s,"report":"/dev/null","startedBy":{"sessionId":"s-bed","cwd":"%s"},"workers":%s,"placeBefore":"home"}\n' \
    "$NOW_MS" "$1" "${BOOT_NOW:-0}" "$SREPO" "$2" >"$CLAUDE_SLEEP_RECORD"
}
sadd fix/803-sleeper agent-sleeper
printf '{"v":1,"sessionId":"s-worker","cwd":"%s","repoRoot":"%s","startedAt":%s,"lastSeen":%s,"closedAt":null,"edits":["%s/agent-sleeper/notes.txt"]}\n' \
  "$SREPO" "$SREPO" "$NOW_MS" "$NOW_MS" "$SWT" >"$TMP/sessions/s-worker.json"
sleep_record "$((NOW_MS + 3600000))" '["s-worker"]'
run --remove "$SREPO"
check "#2943 a worktree a session working overnight has edited in is kept while sleep mode holds" "keeping agent-sleeper [fix/803-sleeper]: session s-worker, working overnight in sleep mode, has worked in it" "$OUT"
check_eq "#2943 and is still there" no "$(sgone agent-sleeper)"
check "#2943 control: the other one, no worker's, is removed the same night" "removed agent-unread [fix/802-unread]" "$OUT"
# The record's paths and git's can differ by a symlink (/var and /private/var here), so a worker
# naming the real path counts too.
printf '{"v":1,"sessionId":"s-worker","cwd":"%s/agent-sleeper","repoRoot":"%s","startedAt":%s,"lastSeen":%s,"closedAt":null,"edits":[]}\n' \
  "$SWT_REAL" "$SREPO" "$NOW_MS" "$NOW_MS" >"$TMP/sessions/s-worker.json"
run --remove "$SREPO"
check "#2943 a worker whose folder is the worktree, by its real path, keeps it too" "keeping agent-sleeper [fix/803-sleeper]: session s-worker" "$OUT"

# A worker the registry has no record of: where it worked cannot be read, so nothing is removed.
sadd fix/804-unknown agent-unknown
sleep_record "$((NOW_MS + 3600000))" '["s-worker","s-nowhere"]'
run --remove "$SREPO"
check_eq "#2943 a worker the session registry cannot place exits 2" 2 "$RC"
check "#2943 and names the worker" "s-nowhere" "$OUT"
check_eq "#2943 and removes nothing" no "$(sgone agent-unknown)"
# One the registry moved to its archive is still read there.
mkdir -p "$TMP/sessions-archive/2026-11-13"
printf '{"v":1,"sessionId":"s-nowhere","cwd":"%s","startedAt":1,"lastSeen":1,"closedAt":2,"edits":[]}\n' "$SREPO" \
  >"$TMP/sessions-archive/2026-11-13/s-nowhere.json"
run --remove "$SREPO"
check "#2943 a worker found in the registry's archive is read there" "removed agent-unknown [fix/804-unknown]" "$OUT"
check "#2943 and the sleeper is still kept" "keeping agent-sleeper [fix/803-sleeper]" "$OUT"
# A folder that has gone has no real path to read. It must not be matched as "/", which every
# worker's absolute place is under, and be credited to a worker that never touched it.
sadd fix/805-vanished agent-vanished
rm -rf "$SWT/agent-vanished"
run --remove "$SREPO"
check_not "#2943 a worktree whose folder has gone is not credited to a worker" "keeping agent-vanished [fix/805-vanished]: session" "$OUT"
check "#2943 it is kept for the folder being gone instead" "keeping agent-vanished [fix/805-vanished]: its folder is not there" "$OUT"
G -C "$SREPO" worktree prune

# lib/sleep-worker-places.py on its own: the shapes it refuses rather than reading as "nowhere".
PLACES="$DIR/lib/sleep-worker-places.py"
printf '{"v":1,"workers":"s-worker"}\n' >"$TMP/bad-workers.json"
POUT="$(python3 "$PLACES" "$TMP/bad-workers.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2943 sleep-worker-places.py refuses workers that are not a list of session ids" 1 "$PRC"
check "#2943 and says so" "in a shape this reader does not know" "$POUT"
printf '{"v":1,"sessionId":"s-bad","cwd":"/x","edits":"not a list"}\n' >"$TMP/sessions/s-bad.json"
printf '{"v":1,"workers":["s-bad"]}\n' >"$TMP/bad-edits.json"
POUT="$(python3 "$PLACES" "$TMP/bad-edits.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2943 sleep-worker-places.py refuses a worker whose edits are not a list" 1 "$PRC"
rm -f "$TMP/sessions/s-bad.json"
POUT="$(python3 "$PLACES" "$TMP/no-such-record.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2943 sleep-worker-places.py refuses a sleep record it cannot read" 1 "$PRC"
printf '{"v":1,"workers":[]}\n' >"$TMP/no-workers.json"
POUT="$(python3 "$PLACES" "$TMP/no-workers.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2943 and answers a record with no workers with no places at all" "0 []" "$PRC [$POUT]"
# A place it cannot use (a tab or newline in it, or not an absolute path) is dropped by nothing: a
# worker whose only places were like that would print no line, which the sweep reads as having
# worked nowhere, and its worktree would go (#2988). It is refused like a record it cannot read.
printf '{"v":1,"sessionId":"s-odd","cwd":"%s/agent-sleeper\\tx","edits":[]}\n' "$SWT" >"$TMP/sessions/s-odd.json"
printf '{"v":1,"workers":["s-odd"]}\n' >"$TMP/odd-workers.json"
POUT="$(python3 "$PLACES" "$TMP/odd-workers.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2988 sleep-worker-places.py refuses a worker whose folder holds a tab" 1 "$PRC"
check "#2988 and names the worker and why" "session s-odd's registry record holds a place this reader cannot use" "$POUT"
printf '{"v":1,"sessionId":"s-odd","cwd":"%s","edits":["%s/agent-sleeper/a.txt","relative/notes.txt"]}\n' "$SREPO" "$SWT" >"$TMP/sessions/s-odd.json"
POUT="$(python3 "$PLACES" "$TMP/odd-workers.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2988 and one with a usable place beside one that is not an absolute path" 1 "$PRC"
check "#2988 naming that place as the one it cannot use" 'cannot use ("relative/notes.txt")' "$POUT"
printf '{"v":1,"sessionId":"s-odd","cwd":"%s","edits":["%s/agent-sleeper/\\n"]}\n' "$SREPO" "$SWT" >"$TMP/sessions/s-odd.json"
POUT="$(python3 "$PLACES" "$TMP/odd-workers.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2988 and one with a newline closing an edit, a shape this Mac's registry held on 2026-11-14" 1 "$PRC"
check "#2988 naming that place as the one it cannot use" 'agent-sleeper/\n")' "$POUT"
printf '{"v":1,"sessionId":"s-odd","edits":[]}\n' >"$TMP/sessions/s-odd.json"
POUT="$(python3 "$PLACES" "$TMP/odd-workers.json" "$TMP/sessions" 2>&1)"; PRC=$?
check_eq "#2988 and one whose record names no folder at all" 1 "$PRC"
check "#2988 naming the missing folder as the place it cannot use" "cannot use (null)" "$POUT"
# The sweep, on a night that worker is working: nothing is removed, and it says why.
printf '{"v":1,"sessionId":"s-odd","cwd":"%s/agent-sleeper\\tx","edits":[]}\n' "$SWT" >"$TMP/sessions/s-odd.json"
sleep_record "$((NOW_MS + 3600000))" '["s-odd"]'
run --remove "$SREPO"
check_eq "#2988 a worker whose only place cannot be used makes the sweep exit 2" 2 "$RC"
check "#2988 and it says where the overnight sessions worked could not be read" "where its overnight sessions have worked could not be read" "$OUT"
check_eq "#2988 and removes nothing, the worker's worktree included" no "$(sgone agent-sleeper)"
rm -f "$TMP/sessions/s-odd.json"

# Sleep mode over (the record past its end): the worker's worktree goes like any other. The worker's
# session is back in the main checkout, since an open session still in the worktree keeps it (#4516).
printf '{"v":1,"sessionId":"s-worker","cwd":"%s","repoRoot":"%s","startedAt":%s,"lastSeen":%s,"closedAt":null,"edits":[]}\n' \
  "$SREPO" "$SREPO" "$NOW_MS" "$NOW_MS" >"$TMP/sessions/s-worker.json"
sleep_record "$((NOW_MS - 1000))" '["s-worker"]'
run --remove "$SREPO"
check "#2943 once sleep mode has ended the worker's worktree is removed" "removed agent-sleeper [fix/803-sleeper]" "$OUT"
check_eq "#2943 and the open pull request's is still kept" no "$(sgone agent-openpr)"
rm -f "$CLAUDE_SLEEP_RECORD"

# --- #2988: a branch pushed in the last day with no pull request yet keeps its worktree ----------
# What happened here at 08:33 ET on 2026-11-14: the sweep removed fix/2909-work-name-path and
# worktree-agent-a8e6cf22ad2eff717, pushed and idle past six hours, whose PRs #2941 and #2940 were
# opened 17 and 13 minutes later. A builder hands back a pushed branch and the main session opens the
# PR, often hours later in a queue. Each worktree below is pushed now, clean, aged and idle.
FRESH="$(date +%s) +0000"
PUSHED_AT="$FRESH" sadd fix/806-fresh agent-fresh
PUSHED_AT="$FRESH" sadd fix/807-closed agent-closed
PUSHED_AT="$FRESH" sadd fix/808-merged agent-fmerged
merged fix/808-merged "$SWT/agent-fmerged" HEAD 808
# A branch whose PR merged, with a commit made since and pushed now: work no PR has covered yet.
G -C "$SREPO" worktree add -q -b fix/810-again "$SWT/agent-again" >/dev/null 2>&1
G -C "$SWT/agent-again" commit -q --allow-empty -m "work on fix/810-again"
merged fix/810-again "$SWT/agent-again" HEAD 810
G -C "$SWT/agent-again" commit -q --allow-empty -m "a follow up after the merge"
GIT_COMMITTER_DATE="$FRESH" G -C "$SWT/agent-again" push -q origin fix/810-again >/dev/null 2>&1
find "$SWT/agent-again" -exec touch -t 202601010000 {} + 2>/dev/null
printf 'fix/807-closed\t807\n' >"$GH_CLOSED"
run --remove "$SREPO"
check "#2988 a branch whose PR merged, with a commit since pushed in the last day, is kept too" \
  "keeping agent-again [fix/810-again]: its branch was pushed 0 hour(s) ago and holds commits no merged pull request held" "$OUT"
check_eq "#2988 and is still there" no "$(sgone agent-again)"
check "#2988 a worktree whose branch was pushed in the last day with no pull request yet is kept" \
  "keeping agent-fresh [fix/806-fresh]: its branch was pushed 0 hour(s) ago and has no pull request yet" "$OUT"
check_eq "#2988 and is still there" no "$(sgone agent-fresh)"
check "#2988 one pushed as recently whose pull request was closed unmerged follows the rules before it" \
  "removed agent-closed [fix/807-closed]: every commit on it is also on a remote branch" "$OUT"
check_eq "#2988 and is gone" yes "$(sgone agent-closed)"
check "#2988 one pushed as recently whose pull request merged is removed" "removed agent-fmerged [fix/808-merged]: PR #808 merged" "$OUT"
check_eq "#2988 the closed pull requests are read once, not once per worktree" \
  1 "$(grep -c 'pr list --state closed' "$GH_CALLS" || true)"
PUSHED_AT="$FRESH" sadd fix/809-remote-gone agent-rgone
G -C "$SREPO" branch keep/809 fix/809-remote-gone
G -C "$SREPO" push -q origin --delete fix/809-remote-gone >/dev/null 2>&1
run --remove "$SREPO"
check "#6045 one whose remote branch is gone, its commits on another local branch alone, is kept" \
  "keeping agent-rgone [fix/809-remote-gone]: no merged PR has this branch, and 1 commit(s) on it are on no remote branch" "$OUT"
check_eq "#6045 and is still there" no "$(sgone agent-rgone)"
# The closed pull requests cannot be read: whether this branch's was closed cannot be told, so it is
# kept, and the line says that is why rather than claiming it has no pull request.
GH_CLOSED_FAIL=1 run --remove "$SREPO"
check "#2988 an unreadable closed pull request list keeps the recently pushed one, saying so" \
  "keeping agent-fresh [fix/806-fresh]: its branch was pushed 0 hour(s) ago, and whether a pull request of it was closed unmerged could not be read" "$OUT"
check_eq "#2988 and is still there" no "$(sgone agent-fresh)"
# A remote copy with no record of when it moved (a repository keeping no reflog for it) is dated by its
# last commit instead, which cannot be later than the push.
G -C "$SREPO" reflog expire --expire=all refs/remotes/origin/fix/806-fresh
run --remove "$SREPO"
check "#2988 with no record of the push, a remote copy whose last commit is recent keeps it" \
  "keeping agent-fresh [fix/806-fresh]: its branch's remote copy holds a commit made 0 hour(s) ago and has no pull request yet" "$OUT"
# Past the window, nothing keeps it.
STALE_WT_PUSHED_HOURS=0 run --remove "$SREPO"
check "#2988 once the push is older than the window it is removed" "removed agent-fresh [fix/806-fresh]: every commit on it is also on a remote branch" "$OUT"

# --- #4516: a worktree an open Claude Code session is working in ------------
LREPO="$TMP/lrepo"; mkdir -p "$LREPO"; G -C "$LREPO" init -q -b main
printf 'x\n' >"$LREPO/f.txt"; G -C "$LREPO" add f.txt; G -C "$LREPO" commit -qm base
LWT="$LREPO/.claude/worktrees"; mkdir -p "$LWT"
ladd(){ # ladd <branch> <folder> <PR>: a landed, clean, aged worktree with an empty sub folder
  G -C "$LREPO" worktree add -q -b "$1" "$LWT/$2" >/dev/null 2>&1
  G -C "$LWT/$2" commit -q --allow-empty -m "work on $1"
  merged "$1" "$LWT/$2" HEAD "$3"
  mkdir -p "$LWT/$2/sub"
  find "$LWT/$2" -exec touch -t 202601010000 {} + 2>/dev/null
}
lgone(){ [ -e "$LWT/$1" ] && echo no || echo yes; }
: >"$GH_OPEN"; : >"$GH_CLOSED"
LREG="$TMP/lsessions"; LPROJ="$TMP/lprojects"; LSTART="$TMP/elsewhere"
LFOLD="$(printf '%s' "$LSTART" | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$LREG" "$LPROJ/$LFOLD" "$LSTART"
NOW_MS="$(( $(date +%s) * 1000 ))"
live_record(){ # live_record <closedAt>: s-live, started in $LSTART, seen just now
  printf '{"v":1,"sessionId":"s-live","cwd":"%s","repoRoot":null,"startedAt":%s,"lastSeen":%s,"closedAt":%s,"edits":[]}\n' \
    "$LSTART" "$NOW_MS" "$NOW_MS" "$1" >"$LREG/s-live.json"
}
live_record null
# Its transcript, where Claude Code keeps it: it moved into agent-live/sub, and the entries after
# that move record no folder, or are a subagent's (isSidechain), which is not where the session is.
{
  printf '{"type":"user","cwd":"%s","isSidechain":false}\n' "$LSTART"
  printf '{"type":"assistant","cwd":"%s/agent-live/sub","isSidechain":false}\n' "$LWT"
  printf '{"type":"assistant","cwd":"%s","isSidechain":true}\n' "$LSTART"
  printf '{"type":"last-prompt"}\n'
} >"$LPROJ/$LFOLD/s-live.jsonl"
lrun(){ CLAUDE_SLEEP_RECORD="$TMP/l-no-sleep.json" CLAUDE_SESSION_REGISTRY_DIR="${LREG_AT:-$LREG}" CLAUDE_PROJECTS_DIR="$LPROJ" run "$@"; }
ladd fix/900-live agent-live 900
ladd fix/901-stale agent-stale 901
lrun --remove "$LREPO"
check "#4516 a worktree an open session has moved into is kept, naming the session" \
  "keeping agent-live [fix/900-live]: Claude Code session s-live has it as its working folder" "$OUT"
check_eq "#4516 and is still there" no "$(lgone agent-live)"
check "#4516 control: a landed worktree no session is in is removed in the same run" "removed agent-stale [fix/901-stale]: PR #901 merged" "$OUT"
check_eq "#4516 control: and is gone" yes "$(lgone agent-stale)"
# The merge's own removal asks the same rule.
lrun --remove --just-merged "$LWT/agent-live" "$LREPO"
check "#4516 the removal a merge asks for keeps it too" \
  "keeping agent-live [fix/900-live]: Claude Code session s-live has it as its working folder" "$OUT"
check_eq "#4516 and is still there" no "$(lgone agent-live)"

sleep 600 &
awake_pid=$!
printf '{"pid":%s,"sessionId":"s-live","cwd":"%s","procStart":"%s"}\n' "$awake_pid" "$LSTART" \
  "$(TZ=UTC0 LC_ALL=C ps -o lstart= -p "$awake_pid" | awk '{$1 = $1; print}')" >"$CLAUDE_PROCESS_SESSIONS_DIR/$awake_pid.json"
sed "s/\"lastSeen\":$NOW_MS/\"lastSeen\":$((NOW_MS - 1200000))/" "$LREG/s-live.json" >"$LREG/s-live.new" && mv "$LREG/s-live.new" "$LREG/s-live.json"
check "#4564 the live session's record reads as silent for twenty minutes, as it does when the Mac has slept" "\"lastSeen\":$((NOW_MS - 1200000))" "$(cat "$LREG/s-live.json")"
lrun --remove "$LREPO"
check "#4564 a worktree a session silent since the Mac slept is in is kept while its process runs" \
  "keeping agent-live [fix/900-live]: Claude Code session s-live has it as its working folder" "$OUT"
check_eq "#4564 and is still there" no "$(lgone agent-live)"
{ kill "$awake_pid"; wait "$awake_pid"; } 2>/dev/null
rm -f "$CLAUDE_PROCESS_SESSIONS_DIR/$awake_pid.json"
live_record null

# Where sessions are cannot be read: the worktree is kept, and the line says why, never that no
# session is in it.
LREG_AT="$TMP/l-no-registry" lrun --remove "$LREPO"
check "#4516 a session registry that cannot be read keeps the worktree, saying so" \
  "keeping agent-live [fix/900-live]: where each open Claude Code session is working could not be read (the session registry $TMP/l-no-registry could not be read" "$OUT"
check "#4516 and says what that leaves untold" "so whether a session is working in it cannot be told" "$OUT"
check_eq "#4516 and is still there" no "$(lgone agent-live)"
ladd fix/902-unjudged agent-unjudged 902
printf '{"v":1,"sessionId":"s-broken",' >"$LREG/s-broken.json"
lrun --remove "$LREPO"
check "#4516 a registry record written in the last five minutes that cannot be read keeps a worktree no session is known to be in" \
  "keeping agent-unjudged [fix/902-unjudged]: where each open Claude Code session is working could not be read (s-broken.json in the session registry may be a live session's record and cannot be read" "$OUT"
check_eq "#4516 and is still there" no "$(lgone agent-unjudged)"
rm -f "$LREG/s-broken.json"
# A live record that names no session is never taken for the asker's own and dropped: no session
# asks here, so it reaches the check that refuses a record it cannot name.
printf '{"v":1,"cwd":"%s","repoRoot":null,"startedAt":%s,"lastSeen":%s,"closedAt":null,"edits":[]}\n' \
  "$LSTART" "$NOW_MS" "$NOW_MS" >"$LREG/s-noid.json"
lrun --remove "$LREPO"
check "#4516 a live registry record naming no session keeps a worktree no session is known to be in" \
  "keeping agent-unjudged [fix/902-unjudged]: where each open Claude Code session is working could not be read (an open session's registry record names no session id this reader accepts" "$OUT"
check_eq "#4516 and is still there" no "$(lgone agent-unjudged)"
rm -f "$LREG/s-noid.json"
chmod 000 "$LPROJ/$LFOLD/s-live.jsonl"
if [ -r "$LPROJ/$LFOLD/s-live.jsonl" ]; then
  echo "SUITE-PART-UNMEASURED this user can read a file with no read permission, so a transcript that cannot be read cannot be made"
else
  lrun --remove "$LREPO"
  check "#4516 a transcript that cannot be read keeps the worktree, saying so" \
    "keeping agent-unjudged [fix/902-unjudged]: where each open Claude Code session is working could not be read (session s-live's transcript" "$OUT"
  check_eq "#4516 and is still there" no "$(lgone agent-unjudged)"
fi
chmod 644 "$LPROJ/$LFOLD/s-live.jsonl"
# Once the session has ended, nothing keeps either.
live_record "$NOW_MS"
lrun --remove "$LREPO"
check "#4516 once the session has ended the worktree it was in is removed" "removed agent-live [fix/900-live]: PR #900 merged" "$OUT"
check "#4516 and so is the one no session could be told to be in" "removed agent-unjudged [fix/902-unjudged]: PR #902 merged" "$OUT"
check_eq "#4516 and both are gone" "yes yes" "$(lgone agent-live) $(lgone agent-unjudged)"

kill "$BUSY" 2>/dev/null
echo
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
