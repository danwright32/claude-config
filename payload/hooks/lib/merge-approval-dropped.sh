#!/usr/bin/env bash
#
# merge-approval-dropped.sh: how merge-when-ready.sh stops at once when an update it made has
# dropped an approval only a new review restores (claude-config#4868).
#
# Sourced by merge-when-ready.sh only, which it is part of: its functions read the helper's state
# (head, base, pr, view, account) and call the helper's own readers and writers (with_retries,
# bypass_token, bypass_user_read, who_is, signin_or_unread, say_once, stop) at the time they run. It
# sits in a file of its own because the command reader leaves a script over SCRIPT_MAX_BYTES
# (lib/shell-words.py) unread, and a script that runs a helper it cannot read is not seen to merge.
#
#   approval_arm     after each update the helper makes, with view the read it was made from.
#   approval_check   at each look: 0 to go on, 5 when GitHub paused this session's reads, or a stop.
#
# Sourced. Defines functions and their state, and runs nothing.

# An update makes GitHub drop the approvals a pull request had wherever its policy dismisses stale
# reviews, and a pull request someone else opened then cannot merge until it is approved again,
# however long the line and the checks are waited out. So each update is armed with the review
# decision read just before it, and the looks that show the head it made judge the decision there:
#   APPROVED before, REVIEW_REQUIRED after, and opened by someone else: it stops at once, naming the
#     new head. The helper's EXIT trap then gives up its place in the merge line (turn_leave).
#   Opened by the account the merge is made as: it goes on, since the bypass merge (bypass_judge)
#     may still take that one past the review, and a stop here would refuse what the merge allows.
#   A decision, an author or a login that cannot be read is unknown, said once for the head, and
#     stops nothing; it is read again at the next look (L345).
# Not armed when the decision before the update was anything but APPROVED: a pull request that had
# no approval to lose is left to the merge, as before.
ad_from=""; ad_head=""
approval_arm(){
  ad_from=""; ad_head=""
  [ "$(printf '%s' "$view" | jq -r '.reviewDecision // ""' 2>/dev/null)" = "APPROVED" ] && ad_from="$head"
  return 0
}
ad_said(){ printf 'GitHub reads its review as REVIEW_REQUIRED at its new head %s, where it read APPROVED before this run updated it with %s' "${head:0:7}" "$base"; }
ad_unknown(){ say_once "ad:$head:$1" "$2 It goes on, and reads it again at the next look."; return 0; }
approval_stop(){ stop 1 "Stopped: $(ad_said): the update dropped the approval $base's branch policy asks for, and $1, so it cannot merge without a new approval. Its place in the merge line is given up. Have it approved again, then run the same command again. Nothing was merged."; }
approval_check(){
  local rd kind opened shown who login rrc what
  [ -n "$ad_from" ] && [ "$head" != "$ad_from" ] || return 0
  # Only the head the update made: once another push moves it, the update is not what it shows.
  if [ -z "$ad_head" ]; then ad_head="$head"
  elif [ "$head" != "$ad_head" ]; then ad_from=""; ad_head=""; return 0; fi
  rd="$(printf '%s' "$view" | jq -r 'if type == "object" and has("reviewDecision")
    then (.reviewDecision // "" | if type == "string" then . else "?" end) else "?" end' 2>/dev/null)" || rd="?"
  case "$rd" in
    REVIEW_REQUIRED) ;;
    # Still approved, changes asked for (the merge's own to refuse), or no rule asking for a review.
    APPROVED|CHANGES_REQUESTED|"") return 0 ;;
    *) ad_unknown decision "GitHub's answer for #$pr at its new head ${head:0:7} did not say how it reads the review, so whether this run's update dropped the approval it had is unknown."; return 0 ;;
  esac
  who="$(who_is "$account")"
  kind="$(printf '%s' "$view" | jq -r '.author | if type == "object" and (.login | type) == "string" and .login != "" and (.is_bot | type) == "boolean"
    then (if .is_bot then "bot" else "person" end) else "unsaid" end' 2>/dev/null)" || kind="unsaid"
  opened="$(printf '%s' "$view" | jq -r '.author.login // ""' 2>/dev/null)" || opened=""
  shown="$(printf '%s' "$view" | jq -r ".author.login | $BY_SHOWN_JQ" 2>/dev/null)" || shown=""
  case "$kind" in
    bot) approval_stop "#$pr was opened by $shown, a bot" ;;
    person) ;;
    *) ad_unknown author "$(ad_said), but GitHub's answer did not say who opened #$pr, so whether #$pr was opened by the account this merge is made as is unknown."; return 0 ;;
  esac
  # Who merges is GitHub's answer for the token the merge would be sent with, read as bypass_author
  # reads it, and only after a drop, so an ordinary update costs no call.
  by_tok="$(bypass_token)" || by_tok=""
  if [ -z "$by_tok" ]; then
    ad_unknown login "$(ad_said), but gh gave no token for $who, so whether #$pr was opened by the account this merge is made as is unknown."; return 0
  fi
  what="GitHub's login for $who"
  with_retries "$what" bypass_user_read; rrc=$?
  by_tok=""
  [ "$rrc" -eq 5 ] && return 5
  login=""
  [ "$rrc" -ne 0 ] || login="$(printf '%s' "$ut_ans" | jq -r 'if type == "object" and (.login | type) == "string" then .login else "" end' 2>/dev/null)" || login=""
  if [ -z "$login" ]; then
    if [ "$rrc" -ne 0 ]; then what="$(signin_or_unread "$what" "$rrc")"; else what="GitHub's answer for $who named no login"; fi
    ad_unknown login "$(ad_said), but $what, so whether #$pr was opened by the account this merge is made as is unknown."; return 0
  fi
  if [ "$login" = "$opened" ]; then
    say_once "ad:$head:own" "$(ad_said), and #$pr was opened by $who this merge is made as, so the bypass merge may still take it past that review. It goes on."
    ad_from=""; ad_head=""; return 0
  fi
  approval_stop "#$pr was opened by $shown, not by $who this merge is made as"
}
