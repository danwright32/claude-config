# merged-prs.sh: whether a branch's work has landed, read from its merged pull request
# (claude-config#1198, #1199). Sourced, never run: by check-stale-worktrees.sh, which removes the
# agent worktrees whose work has landed, and by claude-sync, which stops telling a finished
# worktree to pull. One reading for both, so the tool that removes a worktree and the tool that
# calls it finished cannot disagree about which ones are finished (L261).
#
# WHY A MERGED PR AND NOT ANCESTRY. This repo squash merges, so no merged branch is ever an
# ancestor of main and every local way of asking reports every branch as unmerged (L642).
#
# WHY CONTAINMENT AND NOT EQUALITY. A worktree's HEAD is often an EARLIER commit than the one its
# PR merged at, because the PR was pushed to again from somewhere else (a fix from another session,
# a rebase). Measured on 2026-10-14: 28 of the 47 merged agent worktrees here were behind their
# PR's last commit, every one of them contained in it. So the question is whether every commit the
# worktree holds was in the PR, which is whether HEAD is the PR's last commit or an ancestor of it.

# merged_prs <gh> <limit> [gh args...]: one line per merged PR, newest first, as
# "<branch><TAB><last commit><TAB><number>". ONE call however many branches are asked about. A
# failure returns non-zero with nothing printed, so a caller can never read "could not ask" as
# "nothing merged" (L98).
merged_prs(){
  local gh="$1" limit="$2" out
  shift 2
  out="$("$gh" pr list --state merged --limit "$limit" "$@" --json headRefName,headRefOid,number \
    --jq '.[] | "\(.headRefName)\t\(.headRefOid)\t\(.number)"' 2>/dev/null)" || return 1
  [ -n "$out" ] && printf '%s\n' "$out"
  return 0
}

# open_prs <gh> <limit> [gh args...]: one line per OPEN pull request, as "<branch><TAB><number>"
# (claude-config#2943). ONE call. Returns 1 with nothing printed when gh fails, and 3 when the list
# came back as long as the limit asked for, since an open PR past the limit would read as none and
# the caller keeps a worktree only for an open PR it can see (L24). Missing an older MERGED PR keeps
# a worktree, the harmless direction, which is why merged_prs has no such refusal.
open_prs(){
  local gh="$1" limit="$2" out n
  shift 2
  out="$("$gh" pr list --state open --limit "$limit" "$@" --json headRefName,number \
    --jq '.[] | "\(.headRefName)\t\(.number)"' 2>/dev/null)" || return 1
  n="$(printf '%s' "$out" | grep -c . || true)"
  [ "${n:-0}" -lt "$limit" ] || return 3
  [ -n "$out" ] && printf '%s\n' "$out"
  return 0
}

# closed_prs <gh> <limit> [gh args...]: one line per pull request CLOSED WITHOUT MERGING, as
# "<branch><TAB><number>" (claude-config#2988). ONE call. gh's closed state holds the merged ones
# too, so they are filtered out here. Returns 1 with nothing printed when gh fails. A closed PR past
# the limit reads as none, which keeps a recently pushed branch's worktree a day at most, the
# harmless direction, so there is no refusal at the limit.
closed_prs(){
  local gh="$1" limit="$2" out
  shift 2
  out="$("$gh" pr list --state closed --limit "$limit" "$@" --json headRefName,number,state \
    --jq '.[] | select(.state == "CLOSED") | "\(.headRefName)\t\(.number)"' 2>/dev/null)" || return 1
  [ -n "$out" ] && printf '%s\n' "$out"
  return 0
}

# pr_landing <git dir> <branch> <head> <merged list>: prints "<verdict><TAB><PR number>", the
# number empty when there is no PR to name. The verdicts:
#   landed       a merged PR of this branch holds HEAD (its last commit, or an earlier one)
#   newer        a PR of this branch merged, but HEAD has commits no merged PR of it held
#   unconfirmed  a PR of this branch merged, at a commit this repository does not have, so
#                whether it holds HEAD cannot be read here
#   unmerged     no merged PR has this branch, among the ones listed
# A branch name can be reused by a later PR, so every merged PR of the branch is tried.
pr_landing(){
  local dir="$1" branch="$2" head="$3" list="$4" b oid n verdict="unmerged" num=""
  [ -n "$branch" ] && [ -n "$head" ] || { printf 'unmerged\t\n'; return 0; }
  while IFS=$'\t' read -r b oid n; do
    [ "$b" = "$branch" ] || continue
    if [ "$oid" = "$head" ] || { git -C "$dir" cat-file -e "${oid}^{commit}" 2>/dev/null \
        && git -C "$dir" merge-base --is-ancestor "$head" "$oid" 2>/dev/null; }; then
      printf 'landed\t%s\n' "$n"; return 0
    fi
    if git -C "$dir" cat-file -e "${oid}^{commit}" 2>/dev/null; then
      [ "$verdict" = "unmerged" ] && { verdict="newer"; num="$n"; }
    else
      [ "$verdict" = "unmerged" ] && { verdict="unconfirmed"; num="$n"; }
    fi
  done <<EOF
$list
EOF
  printf '%s\t%s\n' "$verdict" "$num"
}

merged_heads(){
  local dir="$1" list="$2" out b oid n line
  [ -n "$list" ] || return 0
  out="$(printf '%s\n' "$list" | awk -F '\t' '{ print $2 "^{commit}" }' | git -C "$dir" cat-file --batch-check 2>/dev/null)" || return 1
  [ "$(printf '%s\n' "$list" | grep -c '')" = "$(printf '%s\n' "$out" | grep -c '')" ] || return 1
  while IFS=$'\t' read -r b oid n <&3 && IFS= read -r line <&4; do
    case "$line" in
      "$oid commit "*) printf 'here\t%s\t%s\n' "$oid" "$n" ;;
      *) printf 'absent\t%s\t%s\n' "$oid" "$n" ;;
    esac
  done 3<<LIST 4<<OUT
$list
LIST
$out
OUT
}

pr_held(){
  local dir="$1" head="$2" heads="$3" n m st oid num at="" absent=0
  [ -n "$head" ] || { printf 'unread\t0\t\n'; return 0; }
  n="$(git -C "$dir" rev-list --count "$head" --not --remotes 2>/dev/null)" || n=""
  case "$n" in
    ""|*[!0-9]*) printf 'unread\t0\t\n'; return 0 ;;
    0) printf 'remote\t0\t\n'; return 0 ;;
  esac
  set --
  while IFS=$'\t' read -r st oid num; do
    case "$st" in
      here) set -- "$@" "$oid"; [ "$oid" = "$head" ] && [ -z "$at" ] && at="$num" ;;
      absent) absent=$((absent + 1)) ;;
    esac
  done <<HEADS
$heads
HEADS
  [ $# -gt 0 ] || { printf 'unheld\t%s\t%s\n' "$n" "$absent"; return 0; }
  m="$(git -C "$dir" rev-list --count "$head" --not --remotes "$@" 2>/dev/null)" || m=""
  case "$m" in
    ""|*[!0-9]*) printf 'unread\t0\t\n' ;;
    0) printf 'held\t%s\t%s\n' "$n" "$at" ;;
    *) printf 'unheld\t%s\t%s\n' "$m" "$absent" ;;
  esac
}
