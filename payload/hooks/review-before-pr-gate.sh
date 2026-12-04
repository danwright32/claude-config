#!/usr/bin/env bash
#
# review-before-pr-gate.sh
# Claude Code PreToolUse(Bash) hook.
#
# Refuse `gh pr create` while a review of the branch it opens on is still running, or has findings
# nobody has read (claude-config#4358; Dan's answer by picker on 2026-12-03: "Refuse"). A fix for
# what a review finds, pushed after the pull request opened, starts every check again, so every
# review a session runs on its own change finishes before the first push and the pull request
# opens on commits already reviewed. One rule for every change, with no size below which it does
# not apply (his second answer: "Review first for every change").
#
# TWO REVIEWS ARE READ, each from a record this hook does not write.
#   The lessons review of the head (lib/pr-review.sh). `check --gate push` is asked exactly as the
#     push gate asks it: exit 0 passes, exit 3 is a review not finished (one that did not exist is
#     started). Exit 1 is two things, told apart by the record's status (the `outcome` verb):
#     status ok is findings no push or merge has read; any other status is a review that did not
#     finish as a review (too large, failed, timed out), which is neither of the two cases, so the
#     pull request is not held for it and the hook says so. Findings are read where they always
#     were, by a push presenting their key, so a refusal here sends the session to the push.
#   The review agents the session declared for the branch (lib/review-agents.py), from the
#     session's own transcript. Nothing in an Agent call said which branch it reviews (measured on
#     2026-12-03 over 14 days of one Mac's session records: 354 of 1,669 Agent calls had "review"
#     in their description, builders of review work among them, and none named its branch in a
#     field), so a reviewer's brief carries the line `REVIEWS BRANCH: <branch>` and the reader
#     takes only that. Whether it has reported is read from the shapes measured the same day over
#     1,643 Agent calls: 1,580 launched in the background, 48 ran in the foreground, 15 never
#     launched, and 1,569 of the background ones had their task notification shown to the session.
#
# WHICH BRANCH. The pull request's own, never the folder's: 587 of 618 recorded openings named it
# with --head, most from a folder standing on another branch. --head is resolved in a checkout of
# the repository the command names (mt_review_checkout, the merge gate's own lookup), and with no
# --head the folder's branch is the one.
#
# THE ANSWERS, each in its own words:
#   STILL RUNNING      refused: a review has not finished
#   FINDINGS UNREAD    refused: a review finished and what it found has not been read
#   RECORD NOT READ    refused: this hook could not read what it judges by (the transcript, the
#                      lessons review's files, which branch or repository the command names, or a
#                      command opening more than one pull request). It never passes what it could
#                      not judge, and never calls that one of the two cases.
#   passed             everything else, in silence, unless a review ended without reporting
#
# There is no override. A review agent that will never report (the session was restarted under it)
# is ended with TaskStop and its id, which this hook reads as stopped.

set -uo pipefail
# Its own folder cut from its path in bash, never by dirname (claude-config#2081, #2130).
case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac
HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"
payload="$(cat)"

# It runs before EVERY Bash command, so the commonest case leaves before anything is loaded. The
# group word pr alone, never the action: `gh pr new` is gh pr create. A word written across a
# backslash and line break is in the payload in two pieces, so a payload that holds that pair, by
# any way JSON spells it, is not answered here (claude-config#3739).
named_whole() { case "$payload" in *gh*pr*) return 0 ;; esac; return 1; }
case "$payload" in
  *'\\\n'*|*'\\\u000'[aA]*|*'\u005'[cC]*) ;;
  *) named_whole || exit 0 ;;
esac

refuse() { printf '%s\n' "$1" >&2; exit 2; }
WHY="A fix pushed after a pull request opens starts every check again, so every review of a branch finishes before its pull request opens (claude-config#4358)."
not_read() { refuse "Refusing to open the pull request: RECORD NOT READ: $1 Whether a review of this branch is still running or has unread findings is therefore not known, and a pull request is not opened unjudged. $WHY"; }

# The libraries it reads through (merge-target.sh sources push-scope.sh). Missing, it cannot tell
# an opening from anything else, so it refuses only what could be one, by the cheap filter above.
if ! . "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null || ! declare -F ps_is_gh_pr_create >/dev/null \
  || ! declare -F mt_review_checkout >/dev/null || ! declare -F mt_command_segments >/dev/null; then
  named_whole || exit 0
  not_read "lib/merge-target.sh or lib/push-scope.sh is missing beside review-before-pr-gate.sh, so it cannot tell whether this command opens a pull request. Reinstall the hooks with claude-sync pull."
fi
if ps_reader_missing jq python3; then
  named_whole || exit 0
  refuse "Refusing to open the pull request: RECORD NOT READ: $(ps_reader_absent_why "neither jq nor python3 is on PATH" "review-before-pr-gate.sh reads the command with one of them, so it cannot tell an opening of a pull request from anything else." "jq or python3")"
fi

# Taken raw above so the commonest call leaves before anything loads, and cleaned here, before
# anything parses it: a lone surrogate escape made jq read nothing (claude-config#1944).
payload="$(ps_clean_payload "$payload")"
# What the segmented form hides is judged in a run of its own, in what is left of this hook's
# registered time limit, which is the number here (claude-config#3739).
ps_both_readings "$payload" 60
parsed="$(ps_parse_payload "$payload" segmented)" \
  || ps_unparsed_refuse "$payload" review-before-pr-gate.sh - "an opening of a pull request" '*gh*pr*'
command="${parsed%%$'\x1f'*}"
cwd="${parsed#*$'\x1f'}"
ps_is_gh_pr_create "$command" || exit 0

# shellcheck source=lib/hook-notice.sh
. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

# The opening's own words: the repository, the branch and the base it names. One opening a
# command, so each is judged against its own branch's reviews.
creates=0; repo_flag=""; head_flag=""; base_flag=""
while IFS= read -r seg; do
  [ -n "$seg" ] || continue
  case "$seg" in *pr*) ;; *) continue ;; esac
  ps_runs_gh "$seg" pr create </dev/null || continue
  creates=$((creates + 1))
  [ "$creates" -eq 1 ] || continue
  n="${#PS_RUN_ARGS[@]}"; i=0
  while [ "$i" -lt "$n" ]; do
    w="${PS_RUN_ARGS[$i]}"; next=""
    [ $((i + 1)) -lt "$n" ] && next="${PS_RUN_ARGS[$((i + 1))]}"
    case "$w" in
      -R|--repo) repo_flag="$next" ;;
      --repo=*) repo_flag="${w#--repo=}" ;;
      -H|--head) head_flag="$next" ;;
      --head=*) head_flag="${w#--head=}" ;;
      -B|--base) base_flag="$next" ;;
      --base=*) base_flag="${w#--base=}" ;;
    esac
    i=$((i + 1))
  done
done <<SEGMENTS
$(mt_command_segments "$command")
SEGMENTS
[ "$creates" -le 1 ] \
  || not_read "this command opens $creates pull requests, and each is judged against its own branch's reviews. Open one pull request per command."
repo_flag="${repo_flag//[\"\']/}"; head_flag="${head_flag//[\"\']/}"; base_flag="${base_flag//[\"\']/}"
# gh takes the repository as owner/name, with or without the host in front, and the branch as
# name or owner:name.
repo_flag="${repo_flag#https://github.com/}"; repo_flag="${repo_flag#github.com/}"; repo_flag="${repo_flag%.git}"
head_flag="${head_flag##*:}"

# The folder the command runs in, then a checkout of the repository it names.
dirs_out="$(ps_repo_dirs "$command" "$cwd" ps_is_gh_pr_create 2>&1)"; dirs_rc=$?
case "$dirs_rc" in
  0) run_dir="${dirs_out%%$'\n'*}" ;;
  1) run_dir="$cwd" ;;
  *) not_read "the folder this command opens the pull request from could not be told (${dirs_out%$'\n'})." ;;
esac
if ! mt_review_checkout "$run_dir" "$repo_flag" ""; then
  not_read "no checkout of $repo_flag is known on this Mac, so the branch this pull request opens on could not be read. Run gh pr create from a checkout of $repo_flag."
fi
top="$(git -C "$MT_REVIEW_DIR" rev-parse --show-toplevel 2>/dev/null)" \
  || not_read "$MT_REVIEW_DIR is not inside a git repository, so the branch this pull request opens on could not be read. Run gh pr create from the branch's own checkout, or name its repository with --repo."

if [ -n "$head_flag" ]; then
  branch="$head_flag"
  head="$(git -C "$top" rev-parse --verify -q "refs/heads/$branch^{commit}" 2>/dev/null)" \
    || head="$(git -C "$top" rev-parse --verify -q "refs/remotes/origin/$branch^{commit}" 2>/dev/null)" \
    || not_read "the branch $branch is not in the checkout at $top, as a local branch or as origin's, so the commit this pull request opens on could not be read. Fetch it there (git -C $top fetch origin $branch), then run this gh pr create again."
else
  branch="$(git -C "$top" symbolic-ref --quiet --short HEAD 2>/dev/null)" \
    || not_read "the checkout at $top is on no branch and the command names none with --head, so the branch this pull request opens on could not be read."
  head="$(git -C "$top" rev-parse --verify -q HEAD 2>/dev/null)" \
    || not_read "the checkout at $top has no commit, so there is nothing a review could have read."
fi
short="${head:0:7}"
label="$(basename "$top")"

held=""        # one line a held review, each beginning with its case
detail=""      # what the lessons review found, when that is the case
next=""        # what to do, one sentence a kind of hold
said=""        # reviews that ended without reporting: said, never held
hold() { held+="${held:+$'\n'}$1"; }
todo() { case "$next" in *"$1"*) ;; *) next+="${next:+ }$1" ;; esac; }

# --- the lessons review of the head ---
[ -f "$HOOK_DIR/lib/pr-review.sh" ] \
  || not_read "$HOOK_DIR/lib/pr-review.sh is missing, so the lessons review of $branch could not be asked. Reinstall the hooks with claude-sync pull."
args=(--dir "$top" --sha "$head")
check_args=(check --gate push "${args[@]}" --branch "$branch")
[ -n "$base_flag" ] && check_args+=(--base-ref "origin/$base_flag")
verdict="$(PR_REVIEW_READ="" bash "$HOOK_DIR/lib/pr-review.sh" "${check_args[@]}" 2>&1 </dev/null)"; vrc=$?
facts="$(bash "$HOOK_DIR/lib/pr-review.sh" outcome "${args[@]}" 2>/dev/null </dev/null)"; frc=$?
IFS=$'\t' read -r r_state r_status r_seconds r_deadline <<< "$facts" || true
span() { if [ "$1" -ge 60 ] 2>/dev/null; then printf '%dm %02ds' "$(($1 / 60))" "$(($1 % 60))"; else printf '%ss' "$1"; fi; }
case "$vrc" in
  0) ;;
  3)
    if [ "$frc" -eq 0 ] && [ "$r_state" = running ] && [ "${r_seconds:--}" != - ] && [ "${r_deadline:--}" != - ]; then
      hold "STILL RUNNING: the lessons review of $label $branch at $short is still running ($(span "$r_seconds") of its $(span "$r_deadline") deadline)."
    else
      hold "STILL RUNNING: the lessons review of $label $branch at $short has not finished."
    fi
    todo "Wait for the lessons review to finish, then run this gh pr create again." ;;
  1)
    if [ "$frc" -ne 0 ] || [ "$r_state" != finished ] || [ "${r_status:--}" = - ]; then
      not_read "the lessons review of $label $branch at $short refused and its record could not be read back (lib/pr-review.sh outcome answered '${facts:-nothing}'), so which refusal it was is not known. What it said: ${verdict:0:600}"
    fi
    if [ "$r_status" = ok ]; then
      hold "FINDINGS UNREAD: the lessons review of $label $branch at $short finished with findings no push or merge has read."
      detail="What the push gate says of this head, the findings and their read key included:"$'\n'"$verdict"
      todo "Fix each lessons review finding that is real and commit, then push the branch: a push is where a new head's review is waited for and where findings are read, by the read key shown above in front of the push command. Run this gh pr create again once that push has gone through."
    else
      said+="${said:+ }The lessons review of $label $branch at $short did not finish as a review (it is recorded as $r_status), which is neither still running nor unread findings, so the pull request was not held for it. The merge gate will ask for it again."
    fi ;;
  *) not_read "lib/pr-review.sh answered the question about $label $branch at $short with exit $vrc, which is none of its answers. What it said: ${verdict:0:600}" ;;
esac

# --- the review agents this session declared for the branch ---
[ -f "$HOOK_DIR/lib/review-agents.py" ] \
  || not_read "$HOOK_DIR/lib/review-agents.py is missing, so the review agents this session declared for $branch could not be read. Reinstall the hooks with claude-sync pull."
command -v python3 >/dev/null 2>&1 \
  || not_read "python3 is not on PATH, and lib/review-agents.py reads the session's transcript with it, so the review agents this session declared for $branch could not be read. Install python3."
agents="$(printf '%s' "$payload" | python3 "$HOOK_DIR/lib/review-agents.py" judge --branch "$branch" 2>&1)"; arc=$?
case "$arc" in
  0|3) ;;
  4) not_read "${agents%$'\n'}." ;;
  *) not_read "lib/review-agents.py ended with exit $arc, which is none of its answers, so the review agents this session declared for $branch could not be read. What it said: ${agents:0:400}" ;;
esac
while IFS=$'\t' read -r a_state a_desc a_id a_when; do
  [ -n "$a_state" ] || continue
  [ "$a_id" = - ] && a_id=""
  [ "$a_when" = - ] && a_when=""
  case "$a_state" in
    running)
      hold "STILL RUNNING: the review agent \"$a_desc\"${a_when:+, started at $a_when,} has not reported${a_id:+ (agent id $a_id)}."
      todo "For a review agent still running: wait for its report, which arrives in this session as a task notification, fix what it finds with new commits, then run this gh pr create again. If the agent is gone and will never report (the session was restarted under it), stop it with TaskStop and its agent id: a stop made after its start ends this wait." ;;
    unread)
      hold "FINDINGS UNREAD: the review agent \"$a_desc\" finished${a_when:+ at $a_when} and its report has not been shown to this session yet${a_id:+ (agent id $a_id)}."
      todo "For a review agent that has finished: read its report, which is queued for this session and arrives with this refusal or just after it, fix what it found with new commits, then run this gh pr create again." ;;
    stopped)
      said+="${said:+ }The review agent \"$a_desc\"${a_id:+ ($a_id)} was stopped before it reported, so the pull request was not held for it." ;;
  esac
done <<< "$agents"

if [ -n "$held" ]; then
  refuse "Refusing to open the pull request for $branch: its review is not done.
$held${detail:+
$detail}
What to do next: $next
$WHY"
fi
[ -n "$said" ] && hook_allow_notice "review-before-pr-gate: $said" PreToolUse
exit 0
