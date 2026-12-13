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

# THE ALLOWANCE FLOOR (gh-allowance.sh, #4841) is kept only for a caller that asks: a sweep sets
# MERGED_PRS_FLOOR=1 after sourcing this, and its lists then stop under the floor kept for merges,
# failing as could not ask, never as an empty list (as they do without the helper beside this file).
# A merge reads these lists too, for the worktree it has just landed, and the floor is kept for
# merges, so the lists are plain gh unless asked: sourcing this clears the setting, and nothing a
# caller's environment held can ask for it.
MERGED_PRS_FLOOR=""
_MP_DIR="${BASH_SOURCE[0]%/*}"; [ "$_MP_DIR" != "${BASH_SOURCE[0]}" ] || _MP_DIR=.
# shellcheck source=gh-allowance.sh
. "$_MP_DIR/gh-allowance.sh" 2>/dev/null || _MP_NO_ALLOWANCE=1
_mp_gh(){   # $1 = the gh to run, then its arguments
  local gh="$1"; shift
  [ -n "$MERGED_PRS_FLOOR" ] || { "$gh" "$@"; return; }
  [ -z "${_MP_NO_ALLOWANCE:-}" ] || return 1
  GH_ALLOWANCE_GH="$gh" gha_gh "$@"
}

# merged_prs <gh> <limit> [gh args...]: one line per merged PR, newest first, as
# "<branch><TAB><last commit><TAB><number>". ONE call however many branches are asked about. A
# failure returns non-zero with nothing printed, so a caller can never read "could not ask" as
# "nothing merged" (L98).
merged_prs(){
  local gh="$1" limit="$2" out
  shift 2
  out="$(_mp_gh "$gh" pr list --state merged --limit "$limit" "$@" --json headRefName,headRefOid,number \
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
  out="$(_mp_gh "$gh" pr list --state open --limit "$limit" "$@" --json headRefName,number \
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
  out="$(_mp_gh "$gh" pr list --state closed --limit "$limit" "$@" --json headRefName,number,state \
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
