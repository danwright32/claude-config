#!/usr/bin/env bash
#
# review-timeout-marker.sh: the file feature-issue-review.sh keeps while it runs, and the reading of
# what a run that did not finish left in it (claude-config#4357). Sourced, never run: by that hook,
# which writes the file, and by sync-stuck-notice.sh, which says what was left at the session's next
# prompt and removes it. One place for the path and the wording, so the writer and the reader cannot
# drift apart. test-feature-issue-review.sh and test-sync-stuck-notice.sh drive both.
#
# Claude Code stops waiting for a Stop hook at the limit settings.hooks.json gives it and shows
# nothing, so a review that ran out of time and a turn with nothing to file look the same. The hook
# writes this file as each of its steps starts and removes it when it ends inside its limit. A file
# still there at the next prompt is a run that was stopped, or one that ended past its limit.
#
# The file holds one field per line:
#   started=<epoch seconds the run began>
#   pid=<the hook's pid>
#   step=<the step it was in, or had last started>
#   unit=s | ms (milliseconds, when CLAUDE_ISSUE_REVIEW_TIMING asked for them)
#   steps=<each finished step and its time in that unit, "name=n" separated by spaces>
#   state=running | killed (a signal ended it) | late (it ended, past the limit)
#   elapsed=<whole seconds, once it ended>
#
#   rtm_session <payload>       sets RTM_SESSION from the payload's session_id, else its
#                               transcript_path, the way sync-stuck-notice.sh reads its session
#   rtm_path <session>          sets RTM_FILE, empty for an empty session
#   rtm_take <session> <now>    sets RTM_SAID to the sentence for a run that did not finish and
#                               removes the file, or leaves RTM_SAID empty. A run still inside its
#                               limit is left alone. With no file it starts no process, since the
#                               reader runs on every prompt.

# The limit payload/settings.hooks.json gives feature-issue-review.sh, which
# test-feature-issue-review.sh holds equal to the registration. CLAUDE_ISSUE_REVIEW_LIMIT stands in
# for it in a test.
RTM_LIMIT_SECONDS=15
case "${CLAUDE_ISSUE_REVIEW_LIMIT:-}" in ''|*[!0-9]*) ;; *) RTM_LIMIT_SECONDS="$CLAUDE_ISSUE_REVIEW_LIMIT" ;; esac

rtm_session() {
  local re_sid='"session_id"[[:space:]]*:[[:space:]]*"([^"]+)"'
  local re_tp='"transcript_path"[[:space:]]*:[[:space:]]*"([^"]+)"'
  RTM_SESSION=""
  if _rtm_match "$1" "$re_sid"; then RTM_SESSION="${BASH_REMATCH[1]}"
  elif _rtm_match "$1" "$re_tp"; then RTM_SESSION="${BASH_REMATCH[1]}"
  fi
}
# Under a UTF-8 locale bash's =~ stops at a byte that is not UTF-8, so each is also looked for in the
# C locale, as sync-stuck-notice.sh does (claude-config#1885).
_rtm_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

rtm_path() {
  local key="${1//[^A-Za-z0-9_-]/_}" dir="${TMPDIR:-/tmp}"
  RTM_FILE=""
  [ -n "$key" ] || return 0
  [ "${#key}" -le 120 ] || key="${key: -120}"
  RTM_FILE="${dir%/}/claude-issue-review-running.$key"
}

rtm_take() {
  local session="$1" now="$2" t line started="" step="" steps="" state="" elapsed="" unit="s" at how
  RTM_SAID=""
  rtm_path "$session"
  [ -n "$RTM_FILE" ] && [ -e "$RTM_FILE" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      started=*) started="${line#started=}" ;;
      step=*) step="${line#step=}" ;;
      steps=*) steps="${line#steps=}" ;;
      state=*) state="${line#state=}" ;;
      elapsed=*) elapsed="${line#elapsed=}" ;;
      unit=ms) unit=ms ;;
    esac
  done < "$RTM_FILE"
  case "$started" in ''|*[!0-9]*) started="" ;; esac
  case "$now" in ''|*[!0-9]*) now="" ;; esac
  # A run still inside its limit is running, not stopped.
  if [ "$state" = running ] && [ -n "$started" ] && [ -n "$now" ] && [ $(( now - started )) -lt "$RTM_LIMIT_SECONDS" ]; then
    return 0
  fi
  t="$RTM_FILE.taking.$$"
  mv -f "$RTM_FILE" "$t" 2>/dev/null || return 0   # another prompt of this session took it first
  rm -f "$t" 2>/dev/null
  at=""
  [ -n "$started" ] && at=" that began at $(TZ=America/New_York date -r "$started" '+%-I:%M %p' 2>/dev/null) ET"
  case "$state" in
    late) how="it ended after ${elapsed:-an unknown number of} seconds, so its answer came too late to be used" ;;
    killed) how="it was stopped in its ${step:-unknown} step${elapsed:+ after $elapsed seconds}" ;;
    *) how="it was still in its ${step:-unknown} step when it was stopped" ;;
  esac
  [ "$unit" = ms ] && unit="Milliseconds" || unit="Whole seconds"
  RTM_SAID="The end of turn issue review${at} did not finish within its ${RTM_LIMIT_SECONDS} second limit: ${how}. No issue review started at that turn end, and any subagent findings are still waiting for the next one.${steps:+ ${unit} each step took before that: ${steps}.}"
}
