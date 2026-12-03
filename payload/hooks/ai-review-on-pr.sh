#!/usr/bin/env bash
#
# ai-review-on-pr.sh
# Claude Code PostToolUse(Bash) hook.
#
# When a `gh pr create` has just succeeded, a push has landed on a branch whose pull request is
# already open (claude-config#577), or a commit has just been made on a branch other than the
# default one (claude-config#599, so the push gate finds it running or done), start the lessons
# review of the whole branch
# (lib/pr-review.sh start), detached, so the merge gate (pr-review-gate.sh) finds it running or done
# rather than starting it then (claude-config#560). Recognised in COMMAND POSITION only, with
# environment prefixes such as `GH_TOKEN=$(gh auth token -u name)` stripped, never a mention of one
# in an argument or a heredoc (ps_is_gh_pr_create, L673).
#
# Runs on EVERY computer, unlike the push review, which AI_REVIEW_HOSTS confines to the work Mac.
# Never blocks: the pull request already exists, and every path exits 0 with one line saying what
# happened. The base is the pull request's --base/-B when the command names one, else origin's
# default branch. A review started at a commit reads from the head of the branch this one is
# stacked on, when that is established (lib/stacked-base.sh, claude-config#3444), and a review
# started at a push from the open pull request's own base.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# Taken raw, before the libraries load, so a library that will not load can still be told apart
# from a call this never acts on.
payload="$(cat)"

# A library this hook cannot load is said once, as a systemMessage (claude-config#1922): it printed a
# plain line on every call, which Claude Code sends to the debug log on exit 0, so nobody saw it
# (#1906). Only on a call whose raw text names one this starts a review for.
did_not_run() {   # $1 = the library, $2 = who acts instead
  case "$payload" in
    *"pr create"*|*push*|*commit*)
      hook_allow_notice "pr-review DID NOT RUN: ai-review-on-pr.sh could not load lib/$1 (reinstall the hooks with claude-sync pull), so no lessons review was started; $2." PostToolUse ;;
  esac
  exit 0
}
# shellcheck source=lib/push-scope.sh
. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null || did_not_run push-scope.sh "the merge gate will start one"
# shellcheck source=lib/two-base-readings.sh
{ . "$HOOK_DIR/lib/two-base-readings.sh" 2>/dev/null && declare -F ps_two_readings_whole >/dev/null; } || did_not_run two-base-readings.sh "the merge gate will start one"
# shellcheck source=lib/ai-review-common.sh
. "$HOOK_DIR/lib/ai-review-common.sh" 2>/dev/null || did_not_run ai-review-common.sh "the merge gate will say why"

# Cleaned before anything parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here. This hook runs after the command, and says
# so, so that it is never told the command was refused or should be sent again (claude-config#3739).
ps_both_readings "$payload" 30 after
parsed="$(ps_parse_payload "$payload" segmented)" || exit 0
cmd="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
[ -n "$cmd" ] || exit 0
# Two events start a review: a pull request OPENED, and a push to a branch that already has an OPEN
# one (claude-config#577). Without the second, a fix pushed after the PR opened had no review until
# the merge gate started one, and the merge then waited about five minutes (#575, 2026-09-24).
# A third, claude-config#599: a COMMIT on a branch, so the review of the new head is usually done by
# the time the push gate (pr-review-push-gate.sh) asks for it, instead of starting when the push does
# and holding the push for its whole run. A commit is seldom pushed straight away here: the suites
# run between the two.
# action: the predicate ps_repo_dir reads the cd in force for, so the repository is the one this
# mode's own command runs in (claude-config#1017).
mode=""
if ps_is_gh_pr_create "$cmd"; then mode=create; action=ps_is_gh_pr_create
elif ps_is_git_push "$cmd"; then mode=push; action=ps_is_git_push
elif ps_is_git_commit "$cmd"; then mode=commit; action=ps_is_git_commit
else exit 0
fi

say() { printf 'pr-review: %s\n' "$1"; exit 0; }

fields="$(ar_payload_fields "$payload")" || fields=""
rest="${fields#*$'\x1f'}"; rest="${rest#*$'\x1f'}"
create_exit="${rest%%$'\x1f'*}"
create_interrupted="${rest#*$'\x1f'}"
case "$create_exit" in
  ''|0|null) : ;;
  *) [ "$mode" = create ] || exit 0
     say "the pull request creation did not succeed (exit $create_exit), so no lessons review was started." ;;
esac
if [ "$create_interrupted" = "true" ]; then
  [ "$mode" = create ] || exit 0
  say "the pull request creation was interrupted, so no lessons review was started."
fi

# This hook runs after the command, so it has nothing left to refuse and makes no second run: it
# reads the base by full names, and says so here where the gates judge a push under each reading
# (claude-config#3906). ps_on_default_branch, asked below at a commit, is the exception: in a run
# that is neither reading it asks both, and says yes only when both do.
ps_base_readings "$payload" 30 after

if [ "$mode" = commit ]; then
  # Quiet unless it starts something: most commands that commit are not worth a line, and a commit
  # this cannot place leaves the push gate to start the review, so nothing goes unreviewed.
  #
  # EVERY repository the command commits in, not only the first (claude-config#1062): starting a
  # review is something this can do for each, so a second commit in another repository is not left
  # for the push gate to start from cold.
  repo_dirs="$(ps_repo_dirs "$cmd" "$cwd" "$action" 2>/dev/null)" || exit 0
  said=""
  while IFS= read -r repo_dir; do
    [ -n "$repo_dir" ] || continue
    top="$(git -C "$repo_dir" rev-parse --show-toplevel 2>/dev/null)" || continue
    head="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)"
    [ -n "$head" ] || continue
    # The default branch is not reviewed as a branch, by the push gate either.
    ps_on_default_branch "$top" && continue
    branch="$(git -C "$top" symbolic-ref --quiet --short HEAD 2>/dev/null)"
    args=(start --gate push --dir "$top" --sha "$head")
    [ -n "$branch" ] && args+=(--branch "$branch")
    # A stacked branch is read from its base's head, the range the push gate will ask about
    # (lib/stacked-base.sh, the one answer both read; claude-config#3444). Read from the default
    # branch here, the review would cover the push gate's question and be reused with the base
    # branch's findings in it, which is the refusal that issue records.
    # shellcheck source=lib/stacked-base.sh
    if . "$HOOK_DIR/lib/stacked-base.sh" 2>/dev/null && declare -F sb_stacked_base >/dev/null; then
      stacked_ref="$(sb_field "$(sb_stacked_base "$top")" ref)" && args+=(--base-ref "$stacked_ref")
    fi
    said+="${said:+ }$(bash "$HOOK_DIR/lib/pr-review.sh" "${args[@]}" 2>&1 </dev/null)"
  done <<< "$repo_dirs"
  [ -n "$said" ] && say "$said"
  exit 0
fi

# EVERY repository this mode's command acts in, as commit mode reads them (claude-config#1062, merge
# time lessons review of #1072): ps_repo_dir refuses a command acting in more than one, and answering
# that refusal with "could not tell which repository" hid the real reason (L11). Starting a review is
# something this can do for each. One capture: on exit 0 it holds the directories, on exit 2 the
# sentence saying why none could be told, which the line below then carries.
repos_out="$(ps_repo_dirs "$cmd" "$cwd" "$action" 2>&1; printf '\035%s' "$?")"
repos_rc="${repos_out##*$'\035'}"; repo_dirs="${repos_out%$'\035'*}"
if [ "$repos_rc" != 0 ]; then
  why=""
  [ "$repos_rc" = 2 ] && [ -n "$repo_dirs" ] && why=" (${repo_dirs%$'\n'})"
  say "could not tell which repository this pull request is in$why, so no lessons review was started; the merge gate will start one."
fi
[ -n "$repo_dirs" ] || exit 0

if [ "$mode" = push ]; then
  # Only a branch whose pull request is OPEN. Most pushes have no pull request yet, so a push with
  # none, or one gh cannot answer about, says nothing: the merge gate starts the review of whatever
  # head it is asked to merge, so nothing can merge unreviewed through this staying quiet.
  said=""
  while IFS= read -r repo_dir; do
    [ -n "$repo_dir" ] || continue
    top="$(git -C "$repo_dir" rev-parse --show-toplevel 2>/dev/null)" || continue
    head="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)"
    [ -n "$head" ] || continue
    view="$(cd "$top" && gh pr view --json state,baseRefName 2>/dev/null </dev/null)" || continue
    case "$view" in *'"state":"OPEN"'*|*'"state": "OPEN"'*) ;; *) continue ;; esac
    base="$(printf '%s' "$view" | sed -n 's/.*"baseRefName": *"\([^"]*\)".*/\1/p')"
    args=(start --dir "$top" --sha "$head")
    [ -n "$base" ] && args+=(--base-ref "origin/$base")
    said+="${said:+ }$(bash "$HOOK_DIR/lib/pr-review.sh" "${args[@]}" 2>&1 </dev/null)"
  done <<< "$repo_dirs"
  [ -n "$said" ] && say "$said"
  exit 0
fi

base=""
read -r -a words <<< "$cmd"
for ((i = 0; i < ${#words[@]}; i++)); do
  case "${words[$i]}" in
    --base|-B) base="${words[$((i + 1))]:-}" ;;
    --base=*) base="${words[$i]#--base=}" ;;
  esac
done
base="${base//[\"\']/}"
# The URL gh printed belongs to ONE creation. With creations in several repositories the output
# cannot say which is which, so none is recorded rather than the wrong one on each.
url="$(ar_payload_pr_url "$payload")"
case "$repo_dirs" in *$'\n'?*) url="" ;; esac
said=""
while IFS= read -r repo_dir; do
  [ -n "$repo_dir" ] || continue
  top="$(git -C "$repo_dir" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$repo_dir")"
  ar_pr_opened "$(basename "$top")" "$top" "$(git -C "$top" rev-parse HEAD 2>/dev/null)" "$url"
  args=(start --dir "$repo_dir")
  [ -n "$base" ] && args+=(--base-ref "origin/$base")
  said+="${said:+ }$(bash "$HOOK_DIR/lib/pr-review.sh" "${args[@]}" 2>&1 </dev/null)"
done <<< "$repo_dirs"
[ -n "$said" ] && say "$said"
exit 0
