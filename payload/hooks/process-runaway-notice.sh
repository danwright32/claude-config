#!/usr/bin/env bash
#
# process-runaway-notice.sh: say in the session when the resident process counter
# (lib/process_counter.py, claude-config#4036) has written a runaway warning, and say once when it
# ends. Registered at session start and on each prompt.
#
# The counter runs under launchd and writes files; it cannot speak in a session. This reads its
# warning file and history and nothing else, so it is one file test on an ordinary prompt and starts
# nothing until there is something to say.
#
#   warning standing   said once per session
#   warning ended      said once in each session that heard it begin, with the peak and whether the
#                      table filled
#   episode unheard    an episode that ended in the last 7 days that this session never heard is
#                      said once on this Mac, so a runaway that silenced every hook is still told
#   warning unreadable said as a fault, once per session
#   nothing on record  silence
#
# A counter that is not installed, never ran or stopped polling is said by `claude-sync stuck`
# through sync-stuck-notice.sh, not here.
#
# Env: CLAUDE_PROCESS_COUNT_DIR (the counter's folder), CLAUDE_PROCESS_NOTICE_STATE_DIR (where what
# was said is remembered, default TMPDIR), CLAUDE_PROCESS_NOTICE_NOW (the time, for tests).
set -uo pipefail

case "${BASH_SOURCE[0]}" in */*) PRN_DIR="${BASH_SOURCE[0]%/*}" ;; *) PRN_DIR=. ;; esac
. "$PRN_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

COUNT_DIR="${CLAUDE_PROCESS_COUNT_DIR:-${CLAUDE_HOME:-$HOME/.claude}/state/process-count}"
WARNING="$COUNT_DIR/warning"
HISTORY="$COUNT_DIR/history"
# The ordinary prompt: nothing on record, nothing read, nothing started.
[ -e "$WARNING" ] || [ -s "$HISTORY" ] || exit 0

IFS= read -r -d '' input || true
# Under a UTF-8 locale =~ stops at a byte that is not UTF-8, so the C locale is tried as well.
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }
session=""
re_sid='"session_id"[[:space:]]*:[[:space:]]*"([^"]+)"'
re_event='"hook_event_name"[[:space:]]*:[[:space:]]*"([A-Za-z]+)"'
payload_match "$input" "$re_sid" && session="${BASH_REMATCH[1]}"
event=""
payload_match "$input" "$re_event" && event="${BASH_REMATCH[1]}"
key="${session//[^A-Za-z0-9_-]/_}"
[ "${#key}" -le 120 ] || key="${key: -120}"
STATE_DIR="${CLAUDE_PROCESS_NOTICE_STATE_DIR:-${TMPDIR:-/tmp}}"
TOLD="$STATE_DIR/claude-process-runaway-${key:-no-session}.told"
MAC_TOLD="$STATE_DIR/claude-process-runaway-mac.told"
# The ordinary prompt once an episode has been and gone: nothing stands, and the history has not
# changed since this Mac and this session last dealt with it, so nothing is read and nothing starts.
if [ ! -e "$WARNING" ] && [ -e "$MAC_TOLD" ] && [ ! "$HISTORY" -nt "$MAC_TOLD" ] \
  && { [ ! -e "$TOLD" ] || [ ! "$HISTORY" -nt "$TOLD" ]; }; then
  exit 0
fi
now="${CLAUDE_PROCESS_NOTICE_NOW:-}"
case "$now" in ''|*[!0-9]*) now="$(date +%s)" ;; esac

told(){ [ -n "$session" ] && grep -qxF -- "$2" "$1" 2>/dev/null; }
remember(){ [ -n "$session" ] || [ "$1" = "$MAC_TOLD" ] || return 0; mkdir -p "$STATE_DIR" 2>/dev/null; printf '%s\n' "$2" >> "$1" 2>/dev/null || true; }
et(){   # epoch -> "12:45 AM ET on Dec 3"
  case "$1" in ''|*[!0-9]*) printf 'an unknown time'; return 0 ;; esac
  TZ=America/New_York date -r "$1" '+%-I:%M %p ET on %b %-d' 2>/dev/null \
    || TZ=America/New_York date -d "@$1" '+%-I:%M %p ET on %b %-d' 2>/dev/null || printf 'epoch %s' "$1"
}
num(){ case "$1" in ''|*[!0-9]*) return 1 ;; esac; }
what(){ if [ "${2:--}" = "-" ]; then printf '%s' "$1"; else printf '%s %s' "$1" "$2"; fi; }

msg=""
if [ -e "$WARNING" ]; then
  episode=""; why=""; total=""; limit=""; threshold=""; count=""; prog=""; first=""; lid=""; oldest=""; opid=""; nstate=""; ndetail=""; lines=0
  unread=""; peak=""; pprog=""; pfirst=""; plid=""; pnow=""; ptotal=""; lids=""
  if [ -r "$WARNING" ]; then
    while IFS=$'\t' read -r k a b c d e f; do
      case "$k" in
        episode) episode="$a" ;;
        why) why="$a" ;;
        total) total="$a"; limit="$b"; threshold="$c" ;;
        unread) unread="$a" ;;
        peak) peak="$a"; pprog="$b"; pfirst="$c"; plid="$d"; pnow="$e"; ptotal="$f" ;;
        line) lines=$((lines + 1)); lids="$lids $d "; [ "$lines" -eq 1 ] && { count="$a"; prog="$b"; first="$c"; lid="$d"; oldest="$e"; opid="$f"; } ;;
        notified) nstate="$a"; ndetail="$b" ;;
      esac
    done < "$WARNING"
  fi
  readable=yes
  num "$episode" && num "$total" && num "$limit" && num "$threshold" || readable=no
  if [ -n "$count" ]; then num "$count" || readable=no
  else num "$unread" && [ "$unread" -gt 0 ] || readable=no; fi
  if [ "$readable" = no ]; then
    if ! told "$TOLD" "fault"; then
      msg="Process counter: its warning file $WARNING is there but could not be read, so whether a command is running away cannot be told from it. The counter rewrites it on its next poll; 'claude-sync status' says how the counter is doing. This is said once in this session."
      remember "$TOLD" "fault"
    fi
  elif ! told "$TOLD" "begin $episode"; then
    case "$nstate" in
      posted) note="A Mac notification was posted." ;;
      asleep) note="The Mac notification was held while you were asleep." ;;
      no-notifier) note="There was no Mac notification: ${ndetail:-no notifier was found}." ;;
      *) note="The Mac notification has not gone out (${nstate:-not recorded}: ${ndetail:--}); the counter tries again." ;;
    esac
    named=yes
    [ -n "$count" ] || named=no
    num "$ptotal" || ptotal="$total"
    line_reached=no; total_reached=no; also=""
    case "$why" in *total*) total_reached=yes ;; esac
    [ "$limit" -gt 0 ] && [ $((ptotal * 2)) -ge "$limit" ] && total_reached=yes
    case "$why" in *line*) line_reached=yes ;; esac
    num "$peak" && [ "$peak" -ge "$threshold" ] && line_reached=yes
    [ "$total_reached" = yes ] || line_reached=yes
    total_said="your user has $total processes, more than half of its limit of $limit."
    [ "$ptotal" -le "$total" ] || total_said="your user reached $ptotal processes, more than half of its limit of $limit, and has $total now."
    if ! num "$pnow"; then peak_since=". No command line could be read on the last poll, so how many it has now is not known."
    elif num "$unread" && [ "$unread" -gt 0 ]; then peak_since=", and has $pnow now, counting only the processes that could be read: $unread could not be."
    else peak_since=", and has $pnow now."; fi
    if [ "$line_reached" = no ]; then
      lead="Process counter: $total_said"
      if [ "$named" = no ]; then
        lead="$lead No command line could be read on the last poll, so no command is named."
      else
        lead="$lead The most copies of one command line is $count ($(what "$prog" "$first"), line id $lid)."
        num "$unread" && [ "$unread" -gt 0 ] && lead="$lead $unread could not be read, so they are in no command's count."
      fi
    elif [ "$named" = yes ] && [ "$count" -ge "$threshold" ]; then
      lead="Process counter: $count live copies of one command line ($(what "$prog" "$first"), line id $lid), past the warning threshold of $threshold."
      others=$((lines - 1))
      if num "$peak" && [ "$lid" != "$plid" ]; then
        case "$lids" in *" $plid "*) others=$((others - 1)) ;; esac
        also=" Another command line ($(what "$pprog" "$pfirst"), line id $plid) reached $peak live copies$peak_since"
      elif num "$peak" && [ "$peak" -gt "$count" ]; then
        lead="$lead It reached $peak at its highest."
        num "$unread" && [ "$unread" -gt 0 ] && lead="$lead The $count counts only the processes that could be read: $unread could not be."
      fi
      [ "$others" -gt 0 ] && lead="$lead $others other line(s) are past the threshold too."
    elif num "$peak"; then
      lead="Process counter: one command line ($(what "$pprog" "$pfirst"), line id $plid) reached $peak live copies, past the warning threshold of $threshold$peak_since"
      [ "$lid" = "$plid" ] || named=no
    elif [ "$named" = yes ]; then
      lead="Process counter: a command line passed the warning threshold of $threshold earlier, and the most copies of one is $count now ($(what "$prog" "$first"), line id $lid)."
    else
      lead="Process counter: a command line passed the warning threshold of $threshold earlier. No command line could be read on the last poll, so no command is named."
    fi
    [ "$line_reached$total_reached" = yesyes ] && also="$also Your${total_said#your}"
    started=""; look=""
    if [ "$named" = yes ]; then
      started=" The oldest copy started at $(et "$oldest") as process $opid."
      look=" To see the whole command: ps -o pid,ppid,lstart,command -p $opid."
    fi
    at_limit="Your user has $total of its limit of $limit processes; at the limit"
    [ "$total_reached" = no ] || at_limit="At the limit"
    msg="$lead$started$also $at_limit no new process can start, and every hook stops. Nothing was stopped.$look $note This is said once in this session, and again when it ends."
    remember "$TOLD" "begin $episode"
  fi
fi

if [ ! -e "$WARNING" ] && [ -s "$HISTORY" ]; then
  last="$(awk 'END { print }' "$HISTORY" 2>/dev/null)"
  IFS=$'\t' read -r hstart hend hpeak hprog hfirst hlid htotal hlimit hfilled <<< "$last"
  case "$hstart$hend" in
    ''|*[!0-9]*) ;;
    *)
      if [ "$hfilled" = yes ]; then filled="Your user's processes came within 10 of its limit of $hlimit, so the table filled and new processes, hooks among them, could not start."
      else filled="At most $htotal processes of its limit of $hlimit, so the table did not fill."; fi
      if [ "$hpeak" = 0 ]; then most="no command line could be read while it ran."
      else most="the most copies the counter read of one command line was $hpeak ($(what "$hprog" "$hfirst"), line id $hlid)."; fi
      story="$most $filled Nothing was stopped by the counter."
      if told "$TOLD" "begin $hstart"; then
        if ! told "$TOLD" "end $hstart"; then
          msg="Process counter: the runaway said earlier in this session has ended, at $(et "$hend"): $story"
          remember "$TOLD" "end $hstart"
        fi
      elif ! grep -qxF -- "$hstart" "$MAC_TOLD" 2>/dev/null; then
        # An episode over a week old is recorded as dealt with but not said.
        if [ $(( now - hend )) -le 604800 ]; then
          msg="Process counter: a runaway ran from $(et "$hstart") to $(et "$hend"): $story The counter's history is in $HISTORY. This is said once on this Mac."
        fi
        remember "$MAC_TOLD" "$hstart"
      fi ;;
  esac
fi

[ -n "$msg" ] || exit 0
hook_allow_notice "$msg" "$event"
