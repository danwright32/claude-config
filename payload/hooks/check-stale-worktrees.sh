#!/usr/bin/env bash
#
# check-stale-worktrees.sh: name, and with --remove remove, the worktrees whose work has already
# landed (claude-config#423, #1199, #2309).
#
# EVERY WORKTREE GIT LISTS IS JUDGED, wherever its folder is, except the main checkout (the first
# one git lists), which is never judged (#2309). Until 2026-11-05 only folders under
# .claude/worktrees were, and only by a merged PR: one work repository held 84 worktrees, 71 safe
# to remove, and the sweep reached few, because they sat in sibling folders, under a session's
# scratchpad, or were detached, and work shipped inside a combined batch branch passed no rule.
# A worktree under .claude/worktrees is named by its folder; any other by its whole path.
#
# Claude Code parks an isolated worktree under <repo>/.claude/worktrees/ when an agent asks for
# one, and only removes one that has no changes, so every agent that commits leaves one behind. On
# 2026-10-14 this repo held 50, 47 of them for merged PRs, about 2 GB. Each is a full working
# tree, so every repo wide search returns each real hit once more per copy.
#
# REMOVING IS DAN'S DECISION, MADE ON 2026-10-14 (#1199). This began as report only (#423), on the
# reasoning that a worktree can be the workspace a live session is standing in. That reasoning
# still sets the rules: --remove takes a worktree only when every one of these holds, and says
# which one kept each of the others.
#   1. Its work is held somewhere other than this folder. Asked in this order, cheapest first:
#      its branch's PR merged holding every commit the worktree has (lib/merged-prs.sh: HEAD is
#      the PR's last commit or an ancestor of it); or, on
#      no branch, its HEAD is on the default branch (lib/default-branch.sh). Under --just-merged
#      only the merged PR counts, since with rule 3 off a fresh branch off main would qualify.
#   2. Nothing is uncommitted, untracked files included (L5), and git could read its folder and
#      its status: a folder that cannot be read or a status git cannot give keeps it, since a
#      failed read and a clean tree are otherwise one answer.
#   3. Nothing in it changed in the last STALE_WT_RECENT_MINUTES (six hours). A session's shell
#      does not stay in the folder between commands, so a running process is not enough to see a
#      session at work; a recent change is. Off under --just-merged (below).
#      A find that could not read every file in it, and saw nothing recent, keeps it too.
#   4. No running process has it as its working directory. An lsof (or /proc) that lists no
#      process at all has failed, since this run's own shell has a working directory, so it keeps
#      every worktree rather than reading as nothing running anywhere.
#   5. It is not locked, or its lock was left by a Claude agent that is no longer running
#      (lib/agent-lock.sh, #1282). Claude Code locks a running agent's worktree and lifts the lock
#      when the agent finishes, so an agent that never finished (the Mac going down) left a lock
#      git refuses to remove past, and five landed worktrees were kept for ever on 2026-10-17. A
#      lock naming a pid no process has, or an agent that started before the last boot, is lifted
#      just before the removal; that covers the older form with no start time, "claude agent
#      <name> (pid <pid>)", whose pid nothing has. If git then refuses and leaves the worktree
#      whole, the lock is put back; if git stops part way and leaves it part deleted, the lock
#      stays off, so the next run can finish the removal. Whole or part deleted is read from a
#      status, and one git cannot give is neither: the marker stays, the lock stays off and the
#      run says so (#3355). A removal never tried (exit 125) left it whole, and no status is asked
#      for. A live agent's lock, a pid now held by a
#      process whose start does not match the lock, an older lock whose pid is running, one whose
#      agent cannot be read, and any lock that is not a Claude agent's are left exactly as they
#      are. The same reading decides tools/shipped-worktrees.sh, so the two cleanups agree.
#   6. Its branch has no OPEN pull request (claude-config#2943). Rule 1 counts a branch pushed to
#      the remote as held elsewhere, which is true of its commits and says nothing of whether the
#      session is done with the folder: on the night of 2026-11-13 a session's worktree in a work
#      repository, its pull request open, idle seven hours while the session slept, was removed under
#      rule 1, and on 2026-11-14 the same rule removed one here while its PR (#2929) was open. An
#      open PR is work still under way, so its worktree is kept until the PR closes or merges. The
#      open list is one more call (lib/merged-prs.sh open_prs), and one that fails, or comes back as
#      long as its limit, keeps every worktree (exit 2), never reads as "none open".
#   7. While the Mac is asleep (lib/sleep.sh), no session sleep mode has working overnight has
#      worked in it: its session registry record's folder or one of its edits is not inside the
#      worktree (lib/sleep-worker-places.py). A worker idles between steps and overnight, so recency
#      cannot see it. A worker whose places cannot be read, or a sleep record that cannot be, keeps
#      every worktree (exit 2). So does a worker whose record holds a place that cannot be used (not
#      an absolute path, or holding a tab or newline), which would otherwise read as "nowhere".
#   8. Its branch was not pushed in the last day with no pull request yet (claude-config#2988). At
#      08:33 ET on 2026-11-14 rule 1 removed two worktrees here, pushed and idle past six hours,
#      whose PRs were opened 17 and 13 minutes later: a builder hands back a pushed branch and the
#      main session opens its PR later, often hours later in a queue. When no merged PR holds its
#      HEAD, and its remote copy moved in the last STALE_WT_PUSHED_HOURS (pushed_at below), it is
#      kept unless a PR of it was closed unmerged. The closed list is one more call, made only when such a
#      branch is found; one that fails keeps that worktree, saying so.
#   9. No open Claude Code session has it, or a folder inside it, as its working folder
#      (claude-config#4516). A session that runs `cd` into a worktree keeps that folder from one Bash
#      call to the next, yet no process has it as its working directory between commands (rule 4
#      cannot see it) and the session's registry record names only where it started. Removing it
#      then fails every command the session runs, Bash and the steps card's buttons alike. Where
#      each open session is now is read from its transcript (lib/session_registry.py places),
#      once per run and only when a worktree gets this far. A
#      reading that fails (no python3, a registry, a record that may be live, or a transcript that
#      cannot be read) keeps that worktree and says so, never reading as "no session anywhere".
#   Rules 6, 7 and 8 are the sweep's: --just-merged (below) asks none, its caller having just merged
#   the branch's own pull request, and the session it was run from never being the one it removes.
# Its BRANCH is never deleted, so every commit can be had back with `git worktree add`. What goes
# with the folder is only what git ignores (installed packages, a local settings file).
#
# A REMOVAL CUT OFF PART WAY IS FINISHED, NOT LEFT (L617). A `git worktree remove` killed part way
# leaves a part deleted folder that git still lists, and what is left reads as uncommitted
# DELETIONS, so every later run would keep it for ever as a worktree somebody is working in
# (measured 2026-10-16: killed 80ms in, 2412 of 3000 files left, 588 " D" lines and nothing else).
# So each removal writes a progress marker into the repository's git directory first and clears it
# after. A marker found by a later --remove run is a removal an earlier run decided on and never
# finished: it is finished when nothing but deletions is in the folder and nothing is running in
# it, and otherwise kept and said loudly, because a change since the cut is somebody's work. A
# removal git itself fails part way can leave a folder git no longer lists; that one is named on
# every run with the command that deletes it, and never deleted here. A marked worktree whose status
# git cannot give is kept too, and said: until #3355 a failed status read as nothing changed, and
# the forced removal that finishes a cut took a folder holding somebody's change with it.
#
# GIT IS ASKED ABOUT A WORKTREE WITH THAT WORKTREE'S PROGRAMS OFF (claude-config#3355). git answers
# a status, and the status inside worktree remove, with the worktree's own configuration, and a
# setting there can name a program git then starts (core.fsmonitor, a filter, a hook: measured for
# #3328). This judges every worktree git lists, by itself, in every session, so each of those calls
# goes through dc_git or jw_remove (lib/judged-worktree.sh), which turn the settings off for the one
# call. Where they cannot (a filter whose name cannot be turned off, a folder that answers for
# another repository) git is not run there at all and the worktree is kept, with the reason. git run
# in the repository itself, about its own records, stays plain. test-judged-worktree.sh sees each
# program run with the call written bare and not run through here, and reads this file for a plain
# git call of any other kind.
#
# --just-merged <worktree> JUDGES THAT ONE WORKTREE, with rule 3 off (claude-config#1521). It is how
# lib/merge-when-ready.sh removes the merged branch's agent worktree the moment the merge lands, so
# the rules stay here and are never copied there (L370). Recency is the one rule a worktree merged a
# moment ago can never pass, and what it stands for is covered at that moment by the others: a
# running Claude agent holds its worktree's lock (rule 5), a process in it is seen (rule 4), a session
# standing in it is seen (rule 9), and the caller never names the folder it was run from. Every
# other worktree and every other marker is left to the sweep, and a path that is not an agent
# worktree git lists is refused with exit 2.
#
# It is not run inside a prompt. The nudge starts it in the background, under no timeout and in a
# session of its own (lib/stale-worktree-run.py, #1247), because with 46 worktrees inspecting them
# took most of the nudge's five seconds and the whole run was killed, every session.
#
# A TIME BUDGET still bounds one run: no removal is STARTED past STALE_WT_BUDGET_SECS from the
# script's start, and the rest are named as left for the next run. It no longer guards a timeout;
# it bounds how long one run holds the lock that keeps the next one waiting. One removal measured
# at 0.13 to 0.18 seconds on 2026-10-14, so the default leaves room for hundreds.
#
# At most THREE network calls, never one per worktree: the merged PRs come back in a single list, the
# open ones in another (rule 6, the sweep only; --just-merged makes the first alone), and the ones
# closed unmerged in a third, made only when a branch pushed in the last day is found (rule 8). A
# repo where git lists no worktree but the main checkout costs nothing at all.
#
# Run:  bash ~/.claude/hooks/check-stale-worktrees.sh [--remove] [--just-merged <worktree>] [repo-dir]
#
# Exit 0 = no worktree here holds work that has landed, including when there are none at all, and
#          no removal was left part way.
# Exit 1 = at least one does, or a removal an earlier run started was left part way: each is named,
#          with what was done about it (removed, finished, or the command and the reason it was
#          kept), so the caller has something to say.
# Exit 2 = it could not tell, so nothing is claimed and nothing removed: not a git repo, no gh, or
#          the merged or open PR list could not be read, the sleep record or a worker's places could
#          not be, or --just-merged named no agent worktree git lists.
#          Refusing rather than reporting a clean tree,
#          because reading nothing and finding nothing wrong are otherwise one answer (L98).
#
# Environment:
#   STALE_WT_GH              the gh to run, for a fixture that must not reach the network (L2)
#   STALE_WT_LIMIT           how many of the newest merged PRs to ask for (default 400); a worktree
#                            whose PR is older than these is kept, the harmless direction
#   STALE_WT_OPEN_LIMIT      how many open PRs to ask for (default 1000); a list this long is refused
#   CLAUDE_SLEEP_RECORD      the sleep record (lib/sleep.sh; default ~/.claude/state/sleep/current.json)
#   CLAUDE_SESSION_REGISTRY_DIR  the session registry (default ~/.claude/state/sessions)
#   CLAUDE_PROJECTS_DIR      the transcripts, where each open session is now (default ~/.claude/projects)
#   STALE_WT_BUDGET_SECS     no removal starts later than this from the start (default 300)
#   STALE_WT_RECENT_MINUTES  a change this recent keeps a worktree (default 360)
#   STALE_WT_PUSHED_HOURS    a branch pushed this recently with no PR yet keeps its worktree (default 24)
#   STALE_WT_LSOF            the lsof to run, for a fixture that must see it fail (default lsof)
#   AGENT_LOCK_PS            the ps that says whether a lock's agent is running (lib/agent-lock.sh)
#   AGENT_LOCK_BOOT_EPOCH    when this machine booted, in epoch seconds (lib/agent-lock.sh)

set -uo pipefail

REMOVE=0; ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --remove) REMOVE=1; shift ;;
    --just-merged)
      [ -n "${2:-}" ] || { echo "check-stale-worktrees: --just-merged names the one worktree to judge, and none was named." >&2; exit 2; }
      ONLY="$2"; shift 2 ;;
    *) break ;;
  esac
done
REPO="${1:-$PWD}"
GH="${STALE_WT_GH:-gh}"
LIMIT="${STALE_WT_LIMIT:-400}"
OPEN_LIMIT="${STALE_WT_OPEN_LIMIT:-1000}"
BUDGET="${STALE_WT_BUDGET_SECS:-300}"
RECENT="${STALE_WT_RECENT_MINUTES:-360}"
PUSHED_HOURS="${STALE_WT_PUSHED_HOURS:-24}"
LSOF="${STALE_WT_LSOF:-lsof}"

# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) _HD="${BASH_SOURCE[0]%/*}" ;; *) _HD=. ;; esac
_HD="$(cd "${_HD:-/}" && pwd)"
. "$_HD/lib/merged-prs.sh" || {
  echo "check-stale-worktrees: lib/merged-prs.sh is missing, so whether any work landed cannot be read." >&2
  exit 2
}
LIST_GH="$GH"
floor_gh(){ GH_ALLOWANCE_GH="$GH" gha_gh "$@"; }
if [ -z "$ONLY" ]; then
  LIST_GH=floor_gh
  . "$_HD/lib/gh-allowance.sh" 2>/dev/null || {
    echo "check-stale-worktrees: lib/gh-allowance.sh is missing, so the sweep could not keep the GitHub allowance floor and asked GitHub nothing. Reinstall the hooks with claude-sync pull." >&2
    exit 2
  }
fi
. "$_HD/lib/agent-lock.sh" || {
  echo "check-stale-worktrees: lib/agent-lock.sh is missing, so whether a locked worktree's agent is still running cannot be read." >&2
  exit 2
}
. "$_HD/lib/default-branch.sh" || {
  echo "check-stale-worktrees: lib/default-branch.sh is missing, so whether a detached worktree's HEAD is on the default branch cannot be read." >&2
  exit 2
}
. "$_HD/lib/sleep.sh" || {
  echo "check-stale-worktrees: lib/sleep.sh is missing, so whether a session working overnight is using a worktree cannot be read." >&2
  exit 2
}
. "$_HD/lib/judged-worktree.sh" || {
  echo "check-stale-worktrees: lib/judged-worktree.sh or the library it sources is missing, so git cannot be asked about a worktree without running the programs that worktree's settings name." >&2
  exit 2
}

top="$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null || true)"
if [ -z "$top" ]; then
  echo "check-stale-worktrees: '$REPO' is not inside a git repository, so there is nothing to judge." >&2
  exit 2
fi

WTDIR="$top/.claude/worktrees"
# --just-merged names one worktree, as git lists it or as any path that resolves to it. Anything
# else is not judged at all rather than reported clean (L98).
ONLY_REAL=""
[ -z "$ONLY" ] || ONLY_REAL="$(cd "$ONLY" 2>/dev/null && pwd -P)"
named(){ [ -z "$ONLY" ] || [ "$1" = "$ONLY" ] || { [ -n "$ONLY_REAL" ] && [ "$1" = "$ONLY_REAL" ]; }; }
not_listed(){
  echo "check-stale-worktrees: $ONLY is not an agent worktree git lists under $WTDIR, so there is nothing to judge." >&2
  exit 2
}
# --just-merged judges only an agent worktree, so with no agent worktree directory there is nothing
# it could name. The sweep goes on, since its worktrees can live anywhere.
[ -d "$WTDIR" ] || [ -z "$ONLY" ] || not_listed

# A worktree's name in the report: its folder under the agent worktree directory, its whole path
# anywhere else, since folders elsewhere repeat (every scratchpad worktree is called "wt").
label(){ case "$1" in "$WTDIR"/*) basename "$1" ;; *) printf '%s\n' "$1" ;; esac; }
# Its progress marker's file name: the folder name under the agent worktree directory, which the
# markers already written use, and the folder name plus a checksum of the path anywhere else.
markname(){
  case "$1" in
    "$WTDIR"/*) basename "$1" ;;
    *) printf '%s-%s\n' "$(basename "$1")" "$(printf '%s' "$1" | cksum | awk '{ print $1 }')" ;;
  esac
}

# The worktrees GIT knows about. Read from git rather than from the filesystem, because a directory
# sitting there that git has forgotten is not a worktree and removing it is a different operation
# with a different command. The FIRST one git lists is the main checkout, which is never judged
# ($top can be a linked worktree, so it is not the test), and neither is a bare repository's own
# entry. --just-merged narrows them to the agent worktree directory, as it always has.
# A lock is kept as the whole "locked ..." line, so the one read again just before an unlock can be
# compared with it exactly; a worktree with no lock has an empty one.
paths=(); branches=(); heads=(); locks=()
cur=""; curbranch=""; curhead=""; curlock=""; curbare=0; mainwt=""
flush(){
  if [ -z "$mainwt" ]; then
    mainwt="$cur"
  elif [ "$curbare" -eq 0 ] && named "$cur"; then
    local take=1
    [ -z "$ONLY" ] || case "$cur" in "$WTDIR"/*) ;; *) take=0 ;; esac
    [ "$take" -eq 0 ] || { paths+=("$cur"); branches+=("$curbranch"); heads+=("$curhead"); locks+=("$curlock"); }
  fi
  cur=""; curbranch=""; curhead=""; curlock=""; curbare=0
}
loop_input="$(git -C "$top" worktree list --porcelain 2>/dev/null)" || {
  echo "check-stale-worktrees: git could not list this repository's worktrees, so none is judged rather than all called clean." >&2
  exit 2
}
while IFS= read -r line; do
  case "$line" in
    "worktree "*) [ -n "$cur" ] && flush; cur="${line#worktree }" ;;
    "HEAD "*)     curhead="${line#HEAD }" ;;
    "branch "*)   curbranch="${line#branch refs/heads/}" ;;
    locked|"locked "*) curlock="$line" ;;
    bare)         curbare=1 ;;
  esac
done <<LOOP_INPUT
$loop_input
LOOP_INPUT
[ -n "$cur" ] && flush

# The progress markers, one file per removal in flight, named for the worktree and holding its
# path. In the git directory, so they are never part of anybody's working tree. Read BEFORE the
# answer "no worktrees, nothing to say", because a removal git failed part way can leave a folder
# git no longer lists, and when it is the last one there are no worktrees left to list at all.
common="$(cd "$top" && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)"
MARKS="${common:-$top/.git}/claude-worktree-removing"
marked=0
# With --just-merged only the named worktree's own marker counts: the rest are the sweep's.
for m in "$MARKS"/*; do [ -f "$m" ] && named "$(head -n 1 "$m" 2>/dev/null)" && marked=1; done

if [ "${#paths[@]}" -eq 0 ] && [ "$marked" -eq 0 ]; then
  [ -z "$ONLY" ] || not_listed
  exit 0
fi

# GitHub is asked only when there is a worktree to judge; a marker alone needs nothing from it.
merged=""
if [ "${#paths[@]}" -gt 0 ]; then
  command -v "$GH" >/dev/null 2>&1 || {
    echo "check-stale-worktrees: no gh on PATH, so whether these branches' PRs merged cannot be read. ${#paths[@]} worktree(s) left unjudged rather than called clean." >&2
    exit 2
  }
  merged="$(cd "$top" && merged_prs "$LIST_GH" "$LIMIT")" || {
    echo "check-stale-worktrees: could not read the merged pull requests, so ${#paths[@]} worktree(s) are left unjudged rather than called clean." >&2
    exit 2
  }
fi
# An EMPTY list is a legitimate answer, from a repo that has merged nothing, and is left as one.

# Rules 6 and 7, the sweep's alone (#2943). Each answer that cannot be had keeps every worktree, on
# stderr, which the background runner keeps in its record (lib/stale-worktree-run.py, .last).
open=""; sleepers=""
if [ -z "$ONLY" ] && [ "${#paths[@]}" -gt 0 ]; then
  open="$(cd "$top" && open_prs "$LIST_GH" "$OPEN_LIMIT")"; orc=$?
  case "$orc" in
    0) ;;
    3) echo "check-stale-worktrees: the open pull request list came back with as many as were asked for ($OPEN_LIMIT), so an open one may be missing from it; ${#paths[@]} worktree(s) left unjudged rather than removed. STALE_WT_OPEN_LIMIT raises it." >&2
       exit 2 ;;
    *) echo "check-stale-worktrees: could not read the open pull requests, so whether any of these branches is still under review cannot be told; ${#paths[@]} worktree(s) left unjudged rather than removed." >&2
       exit 2 ;;
  esac
  record="${CLAUDE_SLEEP_RECORD:-$HOME/.claude/state/sleep/current.json}"
  case "$(sleep_state "$record")" in
    asleep)
      command -v python3 >/dev/null 2>&1 || {
        echo "check-stale-worktrees: the Mac is asleep, and python3, which reads where its overnight sessions have worked, is not installed, so ${#paths[@]} worktree(s) are left unjudged rather than removed." >&2
        exit 2
      }
      sleepers="$(python3 "$_HD/lib/sleep-worker-places.py" "$record" "${CLAUDE_SESSION_REGISTRY_DIR:-$HOME/.claude/state/sessions}" 2>&1)" || {
        echo "check-stale-worktrees: the Mac is asleep, and where its overnight sessions have worked could not be read ($(printf '%s' "$sleepers" | tr '\n' ' ')), so ${#paths[@]} worktree(s) are left unjudged rather than removed." >&2
        exit 2
      } ;;
    unreadable)
      echo "check-stale-worktrees: the sleep record could not be read ($(sleep_why "$record" | tr '\n' ' ')), so whether a session working overnight is using any of these cannot be told; ${#paths[@]} worktree(s) left unjudged rather than removed." >&2
      exit 2 ;;
  esac
fi
# The overnight session that has worked inside a worktree, or nothing: a place counts when it is the
# folder itself or anything under it, by the path git lists or the real one.
sleeper_in(){   # $1 = the path git lists, $2 = its real path
  [ -n "$sleepers" ] || return 1
  # A real path that could not be read is the listed one again, never empty: an empty one would
  # make every absolute place match. Read from a here string, not a pipe, so the awk that stops at
  # the first match cannot cut a writer off under pipefail.
  local r="${2:-$1}"
  awk -F '\t' -v p="$1" -v r="$r" '
    $2 == p || index($2, p "/") == 1 || $2 == r || index($2, r "/") == 1 { print $1; exit }' <<<"$sleepers"
}
# The open pull request of a branch, by number, or nothing.
open_pr_of(){
  [ -n "$open" ] && [ -n "$1" ] || return 0
  awk -F '\t' -v b="$1" '$1 == b { print $2; exit }' <<<"$open"
}
# Rule 8 (#2988): when a branch's remote copy last moved, as "<epoch seconds><TAB>push", or
# "<epoch seconds><TAB>commit" when no record of the move is kept, or nothing when no remote has a copy.
# The record is the remote branch's reflog, which a push writes ("update by push") and so does a
# fetch that moves it; a fetch of an old branch seen here for the first time reads as recent, which
# keeps a worktree a day at most, the harmless direction. Without a reflog the remote copy's last
# commit dates it, which cannot be later than the push. The latest across every remote counts.
pushed_at(){   # $1 = branch
  local r ref t src best="" bsrc=""
  for r in $(git -C "$top" remote 2>/dev/null); do
    ref="refs/remotes/$r/$1"
    git -C "$top" rev-parse --verify --quiet "$ref" >/dev/null 2>&1 || continue
    t="$(git -C "$top" reflog show --date=unix -n 1 --format=%gd "$ref" 2>/dev/null | sed -n 's/.*@{\([0-9][0-9]*\)}$/\1/p')"
    src=push
    [ -n "$t" ] || { t="$(git -C "$top" log -1 --format=%ct "$ref" 2>/dev/null)"; src=commit; }
    case "$t" in ""|*[!0-9]*) continue ;; esac
    if [ -z "$best" ] || [ "$t" -gt "$best" ]; then best="$t"; bsrc="$src"; fi
  done
  [ -n "$best" ] && printf '%s\t%s\n' "$best" "$bsrc"
  return 0
}
# The pull requests closed without merging, read once and only when a worktree first needs them:
# most runs have no branch pushed in the last day, and those ask GitHub nothing more (#2988).
# closed_state is unread, read or failed.
closed=""; closed_state=unread
closed_pr_of(){
  [ -n "$closed" ] && [ -n "$1" ] || return 0
  awk -F '\t' -v b="$1" '$1 == b { print $2; exit }' <<<"$closed"
}

# The working directories of every running process, read once. Without lsof or /proc nothing can
# be seen, and that is said and treated as in use, never as idle (L11).
# Read in report mode too, so a worktree is only ever called stale when --remove would take it.
# Every process has a working directory, this run's own shell among them, so a reading that lists
# none has failed rather than found nothing running, and is treated as unable to see (#2309).
cwds=""; can_see_use=1; blind_why=""
if command -v "$LSOF" >/dev/null 2>&1; then
  cwds="$("$LSOF" -a -d cwd -F n 2>/dev/null | sed -n 's/^n//p')"
  [ -n "$cwds" ] || { can_see_use=0; blind_why="lsof listed no running process at all"; }
elif [ -d /proc/self/cwd ] || [ -L /proc/self/cwd ]; then
  cwds="$(for c in /proc/[0-9]*/cwd; do readlink "$c" 2>/dev/null; done)"
  [ -n "$cwds" ] || { can_see_use=0; blind_why="/proc listed no running process at all"; }
else
  can_see_use=0; blind_why="neither lsof nor /proc is here"
fi
in_use(){   # $1 = a worktree's resolved path
  [ "$can_see_use" -eq 1 ] || return 0
  printf '%s\n' "$cwds" | awk -v p="$1" '$0 == p || index($0, p "/") == 1 { found = 1 } END { exit !found }'
}

places=""; places_state=unread; places_why=""
read_places(){
  [ "$places_state" = unread ] || return 0
  if ! command -v python3 >/dev/null 2>&1; then
    places_state=blind; places_why="python3, which reads where each open Claude Code session is working, is not installed"
    return 0
  fi
  local out
  if out="$(python3 "$_HD/lib/session_registry.py" places "$(( $(date +%s) * 1000 ))" 2>&1)"; then
    places="$out"; places_state=read
  else
    places_state=blind; places_why="where each open Claude Code session is working could not be read ($(printf '%s' "$out" | tr '\n' ' ' | cut -c1-300))"
  fi
}
# The open session working in a worktree, or nothing: its folder is the worktree or anything under
# it, by the path git lists or the real one. Prints "?" when that cannot be told. Called in a
# command substitution, which is a subshell, so read_places is run first by the caller.
session_in(){   # $1 = the path git lists, $2 = its real path
  read_places
  [ "$places_state" = read ] || { echo "?"; return 0; }
  [ -n "$places" ] || return 0
  local r="${2:-$1}"
  awk -F '\t' -v p="$1" -v r="$r" '
    $2 == p || index($2, p "/") == 1 || $2 == r || index($2, r "/") == 1 { print $1; exit }' <<<"$places"
}

# The lock git holds on one worktree now, as the whole "locked ..." line, or nothing.
# Read whole into a variable first: awk stopping at the first match would cut git off mid write,
# and under pipefail that fails the read.
lock_now(){
  local all; all="$(git -C "$top" worktree list --porcelain 2>/dev/null)"
  printf '%s\n' "$all" | awk -v p="worktree $1" '
    $0 == p { f = 1; next } /^worktree / { f = 0 } f && /^locked/ && !done { print; done = 1 }'
}

# Put back a lock this run lifted for a removal that then did not happen, so the worktree is left
# as it was found. Reads the loop's own $stale_lock, $reason and $p.
relock(){
  [ -n "$stale_lock" ] || return 0
  if git -C "$top" worktree lock --reason "$reason" "$p" >/dev/null 2>&1; then
    echo "    its lock is put back as it was found"
  else
    echo "    and its lock, lifted for the removal, could not be put back"
  fi
}

# The default branch, read once from the main checkout, for judging detached worktrees. Not needed
# by --just-merged, which never qualifies a worktree on no branch.
def=""; def_ok=1
if [ -z "$ONLY" ] && [ -n "$mainwt" ]; then def="$(default_branch "$mainwt")"; def_ok=$?; fi

landed=0; removed=0; left=0; cut=0
mheads=""; mheads_state=unread
settled=" "   # the worktrees a cut off removal already accounts for, so the loop below skips them
for m in "$MARKS"/*; do
  [ -f "$m" ] || continue
  p="$(head -n 1 "$m" 2>/dev/null)"; name="$(label "$p")"; b=""; listed=0
  named "$p" || continue
  for i in "${!paths[@]}"; do [ "${paths[$i]}" = "$p" ] && { listed=1; b="${branches[$i]}"; }; done
  # Git no longer lists it and the folder is gone, so that removal finished after all and only the
  # marker was left.
  if [ "$listed" -eq 0 ] && [ ! -e "$p" ]; then rm -f "$m"; continue; fi
  # Git no longer lists it but the folder is still there: a removal that failed part way after git
  # had dropped its registration. It is a plain folder now, which this script does not delete (a
  # different operation, with nothing left to check it against), so it is named every run until a
  # person deletes it, and the marker is cleared on the run that finds it gone.
  if [ "$listed" -eq 0 ]; then
    cut=$((cut + 1))
    echo "  keeping $name: an earlier removal of it stopped part way after git had already let go of it, so what is left is a plain folder no worktree owns. Delete it by hand once nothing in it is wanted: rm -rf $p"
    continue
  fi
  cut=$((cut + 1)); settled="$settled$p "
  if [ "$REMOVE" -eq 0 ]; then
    echo "  CUT OFF $name [${b:-no branch}]: an earlier removal of it stopped part way"
    # The finisher's --force is the one place it is used, and only here, on a removal this script
    # itself started and recorded in a marker.
    echo "    git -C $top worktree remove --force $p"
    continue
  fi
  # Anything in it but a deletion of a committed file is a change since the cut, which is somebody's.
  # A status git cannot give keeps it: read as nothing changed, it sent a folder holding somebody's
  # change to the forced removal below (#3355). A folder already gone has no status to ask for.
  others=0
  if [ -d "$p" ]; then
    if ! st="$(dc_git "$p" status --porcelain 2>/dev/null)"; then
      why="$(jw_status_why "$p")"
      echo "  keeping $name [${b:-no branch}]: an earlier removal of it was cut off part way, and git could not read its status now${why:+ ($why)}, so whether anything in it has changed since cannot be told and it is left for a person. Its marker is $m"
      continue
    fi
    others="$(printf '%s\n' "$st" | grep -v '^ D ' | grep -c . || true)"
  fi
  real="$(cd "$p" 2>/dev/null && pwd -P)" || real="$p"
  [ -d "$p" ] && read_places
  if [ "${others:-0}" -gt 0 ] || { [ -d "$p" ] && { in_use "$real" || [ -n "$(session_in "$p" "$real")" ]; }; }; then
    echo "  keeping $name [${b:-no branch}]: an earlier removal of it was cut off part way, and something in it has changed since or is running in it, so it is left for a person. Its marker is $m"
    continue
  fi
  # Only deletions, so everything still to go is in a commit on its branch. A folder already gone
  # takes the plain command, since --force refuses one that is not there.
  force="--force"; [ -d "$p" ] || force=""
  err="$(jw_remove "$top" "$p" $force 2>&1)"; rrc=$?
  if [ "$rrc" -eq 0 ]; then
    rm -f "$m"; removed=$((removed + 1))
    echo "  finished removing $name [${b:-no branch}]: an earlier run started removing it and was cut off part way (its branch is kept)"
  elif [ "$rrc" -eq 125 ]; then
    echo "  keeping $name [${b:-no branch}]: an earlier removal of it was cut off part way, and finishing it was not tried: $(printf '%s' "$err" | tr '\n' ' ')"
  else
    echo "  keeping $name [${b:-no branch}]: an earlier removal of it was cut off part way, and git would not finish it: $(printf '%s' "$err" | tr '\n' ' ')"
  fi
done

for i in "${!paths[@]}"; do
  p="${paths[$i]}"; b="${branches[$i]}"; h="${heads[$i]}"; name="$(label "$p")"; bl="${b:-no branch}"
  case "$settled" in *" $p "*) continue ;; esac
  # Rules 6 and 7 first: each is a string match against a list already read (#2943).
  if [ -n "$sleepers" ]; then
    who="$(sleeper_in "$p" "$(cd "$p" 2>/dev/null && pwd -P)")"
    if [ -n "$who" ]; then
      echo "  keeping $name [$bl]: session $who, working overnight in sleep mode, has worked in it, so it is left until sleep mode ends"
      continue
    fi
  fi
  opr="$(open_pr_of "$b")"
  if [ -n "$opr" ]; then
    echo "  keeping $name [$b]: its branch has an open pull request, #$opr, so the work in it is still under way"
    continue
  fi
  # Whether its work landed is asked next, before anything that walks the folder, because it costs only local git and the one list already
  # read, and a worktree whose work has not landed is kept whatever else is true of it. Every check
  # after this walks the folder, so only a worktree that could be removed pays for one (#1247).
  # stale_why and gone_why are what the STALE and removed lines say qualified it.
  if [ -z "$b" ]; then
    if [ -n "$ONLY" ]; then
      echo "  keeping $name [no branch]: it is not on a branch, so no PR can say whether its work landed"
      continue
    fi
    # Detached: its HEAD is the only commit it can hold that no branch names, so it qualifies when
    # the default branch, remote or local, already has that commit.
    if [ "$def_ok" -ne 0 ]; then
      echo "  keeping $name [no branch]: which branch is the default could not be read, so nothing can say its HEAD is kept anywhere else"
      continue
    fi
    on=""
    for ref in "$def" "refs/heads/${def#origin/}"; do
      git -C "$top" rev-parse --verify --quiet "$ref" >/dev/null 2>&1 || continue
      git -C "$top" merge-base --is-ancestor "$h" "$ref" 2>/dev/null; rc=$?
      if [ "$rc" -eq 0 ]; then on="${ref#refs/heads/}"; break; fi
      [ "$rc" -eq 1 ] || { on="?"; break; }
    done
    case "$on" in
      "?") echo "  keeping $name [no branch]: git could not say whether its HEAD is on $def"; continue ;;
      "") echo "  keeping $name [no branch]: its HEAD is not on $def, so a commit made in it may be kept nowhere else"; continue ;;
    esac
    stale_why="its HEAD is on $on, and nothing is uncommitted"; gone_why="its HEAD is on $on"; kept_note="no branch was touched"
  else
    IFS=$'\t' read -r verdict num <<<"$(pr_landing "$top" "$b" "$h" "$merged")"
    case "$verdict" in
      landed) why="" ;;
      newer) why="it has commits PR #$num never held, so not all of its work has landed" ;;
      unconfirmed) why="PR #$num merged at a commit this repository does not have, so whether it holds this worktree's commits cannot be read here" ;;
      *) why="no merged PR has this branch" ;;
    esac
    if [ -z "$why" ]; then
      stale_why="PR #$num merged and nothing is uncommitted"; gone_why="PR #$num merged and nothing in it was newer"
    elif [ -n "$ONLY" ]; then
      # --just-merged qualifies by its merged PR alone: with rule 3 off, a branch made off main a
      # moment ago has every commit on main too, and would otherwise qualify.
      echo "  keeping $name [$b]: $why"
      continue
    else
      if [ "$mheads_state" = unread ]; then
        if mheads="$(merged_heads "$top" "$merged")"; then mheads_state=read; else mheads_state=failed; mheads=""; fi
      fi
      if [ "$mheads_state" = failed ]; then
        echo "  keeping $name [$b]: $why, and which merged pull requests ended at a commit this repository has could not be read, so whether one of them held its commits cannot be told"
        continue
      fi
      IFS=$'\t' read -r hv hn hx <<<"$(pr_held "$top" "$h" "$mheads")"
      case "$hv" in
        remote)
          stale_why="every commit on it is also on a remote branch, and nothing is uncommitted"
          gone_why="every commit on it is also on a remote branch" ;;
        held)
          if [ -n "$hx" ]; then
            stale_why="its HEAD is the last commit of merged PR #$hx, and nothing is uncommitted"
            gone_why="its HEAD is the last commit of merged PR #$hx"
          else
            stale_why="every commit on it that no remote branch has was in a merged pull request, and nothing is uncommitted"
            gone_why="every commit on it that no remote branch has was in a merged pull request"
          fi ;;
        unheld)
          away=""
          [ "${hx:-0}" = 0 ] || away="; $hx of those merged at a commit this repository does not have, so whether one of them did cannot be read"
          echo "  keeping $name [$b]: $why, and $hn commit(s) on it are on no remote branch, and none of the newest $LIMIT merged pull requests is known to hold them$away"
          continue ;;
        *) echo "  keeping $name [$b]: $why, and git could not say whether its commits are on a remote branch or in a merged pull request"; continue ;;
      esac
      # Rule 8 (#2988): pushed in the last day with no pull request yet. A builder hands back a
      # pushed branch and the main session opens its PR later, often hours later in a queue, so the
      # pushed copy that qualified it under rule 1 says nothing of whether anybody is done with it.
      # A branch whose merged PR holds HEAD is not here. One whose PR merged but which has commits
      # since (newer, or merged at a commit not here) holds pushed work no PR has covered yet, and is
      # kept the same way. One with a PR closed unmerged follows rule 1.
      IFS=$'\t' read -r pat psrc <<<"$(pushed_at "$b")"
      if [ -n "$pat" ] && [ $(( $(date +%s) - pat )) -lt $(( PUSHED_HOURS * 3600 )) ]; then
        page=$(( ($(date +%s) - pat) / 3600 )); [ "$page" -ge 0 ] || page=0
        if [ "$psrc" = push ]; then pushed="its branch was pushed $page hour(s) ago"
        else pushed="its branch's remote copy holds a commit made $page hour(s) ago"; fi
        if [ "$verdict" = "unmerged" ]; then nopr="has no pull request yet"
        else nopr="holds commits no merged pull request held"; fi
        if [ "$closed_state" = unread ]; then
          if closed="$(cd "$top" && closed_prs "$LIST_GH" "$LIMIT")"; then closed_state=read; else closed_state=failed; closed=""; fi
        fi
        if [ "$closed_state" = failed ]; then
          echo "  keeping $name [$b]: $pushed, and whether a pull request of it was closed unmerged could not be read, so it is kept as one whose pull request may still be opened"
          continue
        fi
        if [ -z "$(closed_pr_of "$b")" ]; then
          echo "  keeping $name [$b]: $pushed and $nopr, so one may still be opened for it; it is kept until that is $PUSHED_HOURS hours old"
          continue
        fi
      fi
    fi
    kept_note="its branch is kept"
  fi
  # A lock is judged next, before anything walks the folder. Only a lock a Claude agent left behind
  # lets the worktree go on to the rules below; every other lock keeps it here, in report mode too,
  # so a worktree is never called stale when --remove would not take it.
  lock="${locks[$i]}"; reason="${lock#locked}"; reason="${reason# }"; stale_lock=""
  if [ -n "$lock" ]; then
    IFS=$'\t' read -r lv ldetail <<<"$(agent_lock_verdict "$reason")"
    case "$lv" in
      live) echo "  keeping $name [$bl]: a Claude agent that is still running holds its lock ($ldetail)"; continue ;;
      unreadable) echo "  keeping $name [$bl]: it is locked by a Claude agent, and whether that agent is still running could not be read ($ldetail), so the lock is left alone"; continue ;;
      reused) echo "  keeping $name [$bl]: its lock names a pid now held by another process, which cannot prove its agent gone ($ldetail), so the lock is left alone"; continue ;;
      nostart) echo "  keeping $name [$bl]: its lock names $ldetail, so the lock is left alone"; continue ;;
      dead|preboot) stale_lock="$ldetail" ;;
      *) echo "  keeping $name [$bl]: git has it locked, and not by a Claude agent (${reason:-no reason given}), so the lock is left alone"; continue ;;
    esac
  fi
  # Every rule below reads the folder, so one that cannot be read keeps it: a status that fails
  # would otherwise read as nothing uncommitted (#2309).
  if [ ! -e "$p" ]; then
    echo "  keeping $name [$bl]: its folder is not there, so git's record of it is all that is left; git -C $top worktree prune clears that"
    continue
  fi
  if [ ! -d "$p" ] || [ ! -r "$p" ] || [ ! -x "$p" ]; then
    echo "  keeping $name [$bl]: its folder cannot be read, so whether anything in it is uncommitted cannot be told"
    continue
  fi
  # Uncommitted work settles it on its own: somebody may be part way through a change, and nothing
  # below is worth risking that (L5).
  if ! st="$(dc_git "$p" status --porcelain --untracked-files=all 2>/dev/null)"; then
    why="$(jw_status_why "$p" --untracked-files=all)"
    echo "  keeping $name [$bl]: git could not read its status, so whether anything in it is uncommitted cannot be told${why:+ ($why)}"
    continue
  fi
  dirty="$(printf '%s\n' "$st" | grep -c . || true)"
  if [ "${dirty:-0}" -gt 0 ]; then
    echo "  keeping $name [$bl]: it holds $dirty uncommitted change(s), so a session may be working in it"
    continue
  fi
  real="$(cd "$p" 2>/dev/null && pwd -P)" || real="$p"
  # Off for --just-merged: its caller has just merged this worktree's branch, so everything in it
  # is minutes old by construction, and the rules around this one carry the protection instead.
  # A find that hit a file it could not read and saw nothing recent has not shown nothing is recent.
  if [ -z "$ONLY" ]; then
    recent="$(find "$p" -mmin "-$RECENT" -not -name .git -print -quit 2>/dev/null)"; frc=$?
    if [ -n "$recent" ]; then
      echo "  keeping $name [$bl]: something in it changed in the last $RECENT minutes, so a session may still be using it"
      continue
    fi
    if [ "$frc" -ne 0 ]; then
      echo "  keeping $name [$bl]: some of its files could not be read, so whether anything in it changed in the last $RECENT minutes cannot be told"
      continue
    fi
  fi
  if in_use "$real"; then
    if [ "$can_see_use" -eq 1 ]; then
      echo "  keeping $name [$bl]: a running process is working in it"
    else
      echo "  keeping $name [$bl]: $blind_why, so whether anything is running in it cannot be seen"
    fi
    continue
  fi
  read_places
  who="$(session_in "$p" "$real")"
  if [ "$who" = "?" ]; then
    echo "  keeping $name [$bl]: $places_why, so whether a session is working in it cannot be told"
    continue
  elif [ -n "$who" ]; then
    echo "  keeping $name [$bl]: Claude Code session $who has it as its working folder, so removing it would break every command that session runs"
    continue
  fi
  landed=$((landed + 1))
  if [ "$REMOVE" -eq 0 ]; then
    if [ -n "$stale_lock" ]; then
      echo "  STALE $name [$bl]: $stale_why, and its lock was left by a Claude agent that is gone ($stale_lock)"
      echo "    git -C $top worktree unlock $p"
    else
      echo "  STALE $name [$bl]: $stale_why"
    fi
    echo "    git -C $top worktree remove $p"
    continue
  fi
  if [ "$SECONDS" -ge "$BUDGET" ]; then
    left=$((left + 1))
    continue
  fi
  # A stale agent lock is lifted only now, the last moment before the removal, and only if it is
  # still the lock judged above: an agent that has taken the worktree since holds a lock of its own,
  # and that one is left alone.
  if [ -n "$stale_lock" ]; then
    if [ "$(lock_now "$p")" != "$lock" ]; then
      echo "  keeping $name [$bl]: its lock changed while this run was looking at it, so whoever holds it now is left alone"
      continue
    fi
    if ! err="$(git -C "$top" worktree unlock "$p" 2>&1)"; then
      echo "  keeping $name [$bl]: its lock was left by a Claude agent that is gone ($stale_lock), and git would not lift it: $(printf '%s' "$err" | tr '\n' ' ')"
      continue
    fi
  fi
  # The marker goes down BEFORE git starts deleting. A removal that cannot leave one is not started,
  # since one cut off without it would read as somebody's work for ever.
  mk="$MARKS/$(markname "$p")"
  if ! { mkdir -p "$MARKS" && printf '%s\n' "$p" >"$mk"; } 2>/dev/null; then
    echo "  keeping $name [$bl]: its progress marker could not be written in $MARKS, so a removal cut off part way could not be finished later"
    relock
    continue
  fi
  # No --force: git refuses a worktree with anything untracked or modified, so a change made since
  # the check above is a refusal, never a loss.
  err="$(jw_remove "$top" "$p" 2>&1)"; rrc=$?
  if [ "$rrc" -eq 0 ]; then
    removed=$((removed + 1))
    if [ -n "$stale_lock" ]; then
      echo "  removed $name [$bl]: $gone_why, and its lock was left by a Claude agent that is gone ($stale_lock); $kept_note"
    else
      echo "  removed $name [$bl]: $gone_why ($kept_note)"
    fi
    rm -f "$mk"
  else
    # 125 is jw_remove or dc_git refusing before git was asked to remove anything (lib/judged-worktree.sh).
    if [ "$rrc" -eq 125 ]; then
      echo "  keeping $name [$bl]: its removal was not tried: $(printf '%s' "$err" | tr '\n' ' ')"
    else
      echo "  keeping $name [$bl]: git would not remove it: $(printf '%s' "$err" | tr '\n' ' ')"
    fi
    # A refusal before anything is deleted (a change made since the check above, say) leaves the
    # worktree listed, whole and as it was, so there is nothing to finish. A lock no longer gets
    # this far: every lock but a stale agent's keeps the worktree before any removal is tried, and
    # a stale one is lifted first. A failure PART WAY does
    # not: measured 2026-10-16 with one unwritable folder, git deleted the worktree's own files and
    # its registration and then stopped. The marker stays for anything but the first, so a later
    # run can say what is left.
    still="$(git -C "$top" worktree list --porcelain 2>/dev/null)"
    case $'\n'"$still"$'\n' in
      *$'\n'"worktree $p"$'\n'*)
        # A lifted lock goes back only on a worktree left whole. One left part deleted keeps its
        # marker for the finisher above, whose single --force git refuses on a locked worktree, so
        # putting a dead agent's lock back there would keep it part deleted for ever.
        # Which of the two it is comes from a status, and a status git cannot give is neither
        # (#3355): read as "no deleted files" it cleared the marker and put the lock back on a
        # worktree that could be part deleted. So it is whole only when git was never asked to
        # remove anything (125), or a status that could be read shows no deleted file.
        after=part
        if [ "$rrc" -eq 125 ]; then
          after=whole
        elif [ -d "$p" ]; then
          if st="$(dc_git "$p" status --porcelain 2>/dev/null)"; then
            case $'\n'"$st" in *$'\n'" D "*) ;; *) after=whole ;; esac
          else
            after=unread
          fi
        fi
        case "$after" in
          whole)
            rm -f "$mk"
            relock ;;
          unread)
            why="$(jw_status_why "$p")"
            echo "    git could not read its status after that${why:+ ($why)}, so whether it was left whole or part deleted cannot be told. Its marker stays, and a run that can read its status finishes the removal or keeps it${stale_lock:+; its lock, left by a Claude agent that is gone, is not put back}" ;;
          part)
            [ -z "$stale_lock" ] || echo "    its lock, left by a Claude agent that is gone, is not put back, so the next run can finish the removal" ;;
        esac ;;
    esac
  fi
done

[ "$landed" -eq 0 ] && [ "$cut" -eq 0 ] && exit 0
if [ "$REMOVE" -eq 0 ]; then
  [ "$cut" -gt 0 ] && echo "$cut worktree(s) were left part deleted by a removal that stopped part way. The command that finishes one is printed under it."
  [ "$landed" -gt 0 ] && echo "$landed of ${#paths[@]} worktree(s) hold work that has landed. Each is a full copy of the tree, so every repo wide search returns its hits once more per copy. The command to remove one is printed under it."
else
  echo "removed $removed of ${#paths[@]} worktree(s), each one whose work was already kept elsewhere (a merged PR, a remote branch, or the default branch) with nothing uncommitted in it; every one kept is named above with why."
  [ "$left" -gt 0 ] && echo "$left landed worktree(s) left for the next run, which stops starting removals ${BUDGET}s in."
fi
exit 1
