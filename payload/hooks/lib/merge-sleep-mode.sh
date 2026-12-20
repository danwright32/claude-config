#!/usr/bin/env bash
#
# merge-sleep-mode.sh: what sleep mode holds of a merge the merge helper is about to send: the
# bypass merge it does not allow tonight, and a merge after an overnight deploy that failed or is
# not yet confirmed (claude-config#4920).
#
# Sourced by merge-when-ready.sh only, and part of it: the functions read the helper's state and
# call its stop, its say and its bypass refusal at the time they run, so they work only inside the
# helper. The helper relies on two of them, bypass_sleep and deploy_stop: each returns 0 when the
# merge may be sent, and every other outcome stops the run.
# It sits in a file of its own because the command reader leaves a script over SCRIPT_MAX_BYTES
# (lib/shell-words.py) unread, and a script that runs a helper it cannot read is not seen to merge.
#
# Sourced. Defines functions and their settings, and runs nothing.
# shellcheck shell=bash disable=SC2034,SC2154

# SLEEP MODE OUTRANKS THE BYPASS (Dan, 2026-11-24: "Respect sleep mode first"). Overnight, sleep
# mode allows a typed `gh pr merge --admin` only in a repository whose entry in its lists, as
# settled at bedtime, is merge only and either says a merge there does not deploy and adminMerge
# green-pinned, or says a merge there deploys and deployingMerge green-pinned
# (mods/scope-modes/hooks/adminmerge.ts), and refuses it everywhere else. The bypass
# merge here is sent inside this run, where no hook sees it, so it asks the same question itself,
# twice, because a run started before bedtime can still be running after it. First as the last
# thing bypass_judge does, so a night that refuses stops before the checks gate is asked for
# nothing. Then again (`bypass_sleep again`) as the very last thing before the merge is sent, after
# the checks gate: that gate reads GitHub under a budget of its own (MWR_GATE_READ_BUDGET_SECONDS),
# so a sleep that began while it was asked would otherwise go unseen. The second ask is the one the
# merge rests on, and says nothing when it allows, the first having said it.
# Sleep mode is one record for the whole Mac and holds every session on it, so "on" here means
# what it means there: this Mac's record reads as asleep now.
# Nothing of the judgement is written here. lib/sleep-admin-merge.mjs, under node, hands the record
# to the mod's own readSleep and adminMergeNightRefusal, the function the mod's judge of a typed
# admin merge asks first, so the two cannot drift apart (L370). What this adds is only what to do
# with each answer: `awake` (no record, one that has ended, one from another boot) and `allowed`
# send the bypass merge; `refused` stops in sleep mode's words; a record that cannot be read, a
# node that is missing or cannot run the mod's files, and any answer that is none of those stop
# too, since none is permission and none is sleep mode being off (L42). No record at all is the
# mod's first answer and is settled before node is started, so a Mac that is awake runs nothing new.
# What the mod's judge also holds a typed admin merge to, and this does not ask of it: a squash, and
# a base branch that requires at least one check. Here the merge method is the caller's, judged
# against the ruleset above, and the checks are block-red-merge.sh's to judge, as for every merge.
SLEEP_ENTRY="$MWR_LIB/sleep-admin-merge.mjs"
BY_SLEEP_AGAIN=" Run the same command again once that can be read or sleep mode is off, or have it approved first."
bypass_sleep(){   # bypass_sleep [again]: returns 0 when the bypass merge may be sent; every other outcome stops
  local out rc verdict="" why="" flat
  [ -n "$SLEEP_RECORD" ] \
    || bypass_refuse "this run has no HOME folder to look for sleep mode's record under, so whether sleep mode allows a merge past that review in $slug tonight is not known, and $BY_UNREAD" "$BY_SLEEP_AGAIN"
  [ -e "$SLEEP_RECORD" ] || return 0
  out="$(node --experimental-strip-types --no-warnings "$SLEEP_ENTRY" "$SLEEP_RECORD" "$slug" "$(now)000" \
    "$(sysctl -n kern.boottime 2>/dev/null)" "$(sysctl -n kern.bootsessionuuid 2>/dev/null)" 2>&1 </dev/null)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    verdict="$(printf '%s' "$out" | jq -r 'if type == "object" then .verdict // "" | tostring else "" end' 2>/dev/null)" || verdict=""
    why="$(printf '%s' "$out" | jq -r '.why // "" | tostring | gsub("[[:cntrl:]]"; " ") | .[0:400]' 2>/dev/null)" || why=""
  fi
  case "$verdict" in
    awake) return 0 ;;
    allowed)
      [ "${1:-}" = again ] || say "Sleep mode is on, and it allows a merge past an approving review in $slug tonight (adminMerge or deployingMerge on its entry in sleep mode's lists, as settled at bedtime)."
      return 0 ;;
    refused) bypass_refuse "sleep mode is on and does not allow a merge past that review in $slug tonight (sleep mode will not ${why:-say why})" " Have it approved, or run the same command again once sleep mode is off." ;;
    unreadable) bypass_refuse "sleep mode's record on this Mac could not be read (${why:-it did not say why}), so whether it allows a merge past that review in $slug tonight is not known, and $BY_UNREAD" "$BY_SLEEP_AGAIN" ;;
  esac
  flat="${out//$'\n'/ }"
  bypass_refuse "what sleep mode allows in $slug tonight could not be asked of the scope modes mod (node exited $rc: ${flat:0:300}), and $BY_UNREAD" "$BY_SLEEP_AGAIN"
}
# ONE FAILED OVERNIGHT DEPLOY STOPS THE NIGHT'S MERGES THERE (claude-config#4920). Where tonight's
# lists say a merge deploys and may still merge (deployingMerge on the repository's mergeOnly
# entry), sleep mode keeps a record of each such merge it lets through and holds every later one in
# that repository while an earlier deploy has failed or is not yet confirmed, but for a pull
# request that reverts the failed one or names it as the failure it fixes
# (mods/scope-modes/hooks/deploynight.ts). The mod asks that of the command before it starts; a
# run of this can wait a long time after that, so it asks again here as the last thing before each
# merge it sends, the plain one and the bypass one, where no hook sees it.
# Nothing of the judgement is written here: lib/sleep-deploys.mjs, under node, hands the sleep
# record and the night's folder to the mod's own judgeDeployStop, which also writes this merge to
# the record before it answers `allowed`. What this adds is only what to do with each answer:
# `awake`, `not-held` (the repository is not such an entry tonight) and `allowed` send the merge;
# `refused` stops in the mod's words; a sleep record that cannot be read, a node that is missing or
# cannot run the mod's files, and any other answer stop too, since none is permission (L42).
# Only a sleep record that names this repository on such an entry starts node. A Mac with no sleep
# record, a record that cannot be read, a repository whose entry does not say deployingMerge and a
# run with no HOME to look for the record under all go on as before, running nothing new: the stop
# holds only the repositories a readable record names, as sleep mode's own check of a merge judges
# only a record it reads as asleep.
DEPLOYS_ENTRY="$MWR_LIB/sleep-deploys.mjs"
deploy_ask(){
  node --experimental-strip-types --no-warnings "$DEPLOYS_ENTRY" judge "$SLEEP_RECORD" "$slug" "$pr" "$(now)000" \
    "$(sysctl -n kern.boottime 2>/dev/null)" "$(sysctl -n kern.bootsessionuuid 2>/dev/null)" "${CLAUDE_CODE_SESSION_ID:-}" 2>&1 </dev/null
}
deploy_stop(){   # deploy_stop [again]: returns 0 when this merge may be sent; every other outcome stops
  local listed out rc verdict="" why="" next="" tok="" flat
  [ -n "$SLEEP_RECORD" ] && [ -e "$SLEEP_RECORD" ] || return 0
  listed="$(jq -r --arg r "$slug" '[.repos.mergeOnly[]? | select(type == "object" and ((.repo // "") | tostring | ascii_downcase) == ($r | ascii_downcase)) | has("deployingMerge")] | any' "$SLEEP_RECORD" 2>/dev/null)" || listed=""
  [ "$listed" = true ] || return 0
  # GitHub is read as the account this merge is made as, which is the one that can see the repository.
  [ -z "$account" ] || tok="$(gh auth token -u "$account" 2>/dev/null)" || tok=""
  if [ -n "$tok" ]; then out="$(GH_TOKEN="$tok" deploy_ask)"; rc=$?; else out="$(deploy_ask)"; rc=$?; fi
  if [ "$rc" -eq 0 ]; then
    verdict="$(printf '%s' "$out" | jq -r 'if type == "object" then .verdict // "" | tostring else "" end' 2>/dev/null)" || verdict=""
    why="$(printf '%s' "$out" | jq -r '.why // "" | tostring | gsub("[[:cntrl:]]"; " ") | .[0:900]' 2>/dev/null)" || why=""
    next="$(printf '%s' "$out" | jq -r '.next // "" | tostring | gsub("[[:cntrl:]]"; " ") | .[0:900]' 2>/dev/null)" || next=""
  fi
  case "$verdict" in
    awake|not-held) return 0 ;;
    allowed)
      [ "${1:-}" = again ] || say "Sleep mode is on, and this merge is in its record of tonight's deploys in $slug: how its deploy ends decides whether anything more merges there tonight."
      return 0 ;;
    refused) stop 1 "Stopped: sleep mode is on and holds the merge of #$pr in $slug: ${why:-it did not say why}. ${next:+$next }Nothing was merged." ;;
    unreadable) stop 1 "Stopped: sleep mode's record on this Mac could not be read (${why:-it did not say why}), so whether an earlier deploy in $slug failed tonight is not known. Nothing was merged. Run the same command again once that can be read or sleep mode is off." ;;
  esac
  flat="${out//$'\n'/ }"
  stop 1 "Stopped: whether sleep mode holds the merge of #$pr in $slug after an earlier deploy tonight could not be asked of the scope modes mod (node exited $rc: ${flat:0:300}). Nothing was merged. Run the same command again once that can be asked or sleep mode is off."
}
