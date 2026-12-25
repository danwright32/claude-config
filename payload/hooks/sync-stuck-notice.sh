#!/usr/bin/env bash
#
# sync-stuck-notice.sh: say, in the session, when the automatic config sync has been stuck for a
# long time, and say again when it clears (claude-config#391).
#
# On 2026-09-17 Dans-MacBook-Pro skipped 57 sends in a row over 11 hours and refused 52 receives,
# because the newest shared commit was red in CI and the clone was behind. Edits to CLAUDE.md, hooks
# and lessons made in that window existed on one Mac only, and nothing said so: it was found only
# because `claude-sync status` happened to be run while investigating something else. The detection
# existed. The delivery did not, and a number nobody is shown is not a detector (L357).
#
# So this runs on UserPromptSubmit, which is where a person working is, and asks the clone that runs
# the automatic sync whether it is stuck.
#
# IT COPIES NO PREDICATE. It runs `claude-sync stuck`, which is the function `claude-sync status`
# prints its "sending is stuck" and "receiving is stuck" lines from, so the notice and status cannot
# disagree about what stuck means (L41, L370). A new kind of stuck added there reaches this hook with
# nothing here to change.
#
# CHEAP, because it runs on every prompt in every project. No network and no CI query: `stuck` reads
# the small records the sync already keeps, and since #4675 the clone's own range of commits not yet sent, read through
# git. It takes no lock, so it never waits on a watcher that is busy (L110). Measured 2026-09-17 on this Mac over 20 prompts
# each: 70ms per prompt with one clone to ask (75ms while a stuck stretch is on record), and 16ms on
# a Mac with no automatic sync installed, which never starts claude-sync at all. Most of the 70 is
# bash reading claude-sync itself. A fast path that skipped the tool when neither record file exists
# would save that on the healthy day, and was deliberately not taken: it would put the names of the
# records in this file, so a third kind of stuck added to the tool would be skipped here in silence
# on exactly the day it mattered (L289).
#
# WHICH clone: the ones the launch agents run, read from the plists the installer writes, because
# those name the script each automatic job runs (the same derivation status uses, L41). A clone
# nobody runs automatically is not "the sync": a development checkout keeps whatever record its last
# hand run left, and treating that as a stalled sync would speak in every session about something a
# person already watched happen. No automatic job installed means nothing runs unattended, so there
# is nothing that can be stuck without somebody watching the run that stuck, and it says nothing.
#
# ONCE PER STRETCH, PER SESSION. A stretch is keyed on its clone, its direction and the moment it
# started, which the sync records and keeps for as long as the condition lasts. A count going up is
# the same stretch and is not said again; a record that went away and came back is a new one. Per
# session rather than once per Mac, because a session that was never told has not been told, and the
# edits at risk are the ones made in whichever session is open. A notice on every prompt would be the
# noise this exists to prevent (L36).
#
# ITS END IS SAID TOO, once, in each session that heard it begin, so the stretch visibly ends rather
# than being assumed to (L160). Only when the clone was actually asked and answered: a clone that
# could not be asked has told us nothing about recovery (L11).
#
# FAILS LOUD, NOT NOISY. A record that is there and cannot be read, a stretch whose start cannot be
# read, and a clone that cannot be asked are each said once, in their own words, because each is a
# sync nobody can vouch for and none of them is a healthy one (L98). A payload with no session is
# said as a systemMessage on every prompt it arrives on (#1906), since without a session a first
# prompt cannot be told from a later one; it used to be said only on stderr, which the person never
# saw, and a platform that stops sending the session is worth hearing about each time.
#
# IT ALSO CARRIES what issue-spool-session-end.sh could not say as a session ended: a marker that
# hook leaves (lib/spool-end-marker.sh) is said here once, at the next prompt, and removed
# (claude-config#1949). See the comment where it is taken. Likewise an end of turn issue review that
# ran out of time leaves a file (lib/review-timeout-marker.sh), said once at that session's next
# prompt, because Claude Code shows nothing when it stops waiting for the review.
#
# Env:
#   SYNC_STUCK_NOTICE_AFTER     seconds a stretch must have lasted before it is said (default 3600)
#   SYNC_LAUNCHAGENTS            where the launch agents are (default ~/Library/LaunchAgents, and
#                                none when CLAUDE_HOME is not this user's own ~/.claude)
#   CLAUDE_HOME                  the config root (default ~/.claude), read only for that rule
#   CLAUDE_SYNC_STUCK_STATE_DIR  where each session's record of what it was told is kept (default
#                                TMPDIR). Losing it costs one repeated notice and nothing else.
#   CLAUDE_SYNC_STUCK_NOW        the clock, as an epoch, so a test can cross the threshold without
#                                waiting for it (L290)
set -uo pipefail

# A check that could not run is said as a systemMessage (#1906). The hooks documentation says
# Claude Code discards a hook's stderr on exit 0, and that a UserPromptSubmit hook's plain stdout
# reaches only Claude, as context; its systemMessage is not among those it says are discarded.
# Cut in bash, since this runs on every prompt; a bare name (run from its own folder) is ".".
case "${BASH_SOURCE[0]}" in */*) SSN_DIR="${BASH_SOURCE[0]%/*}" ;; *) SSN_DIR=. ;; esac
# shellcheck source=lib/hook-notice.sh
. "$SSN_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing
  printf '%s\n' "$1" >&2
  printf '{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }

input="$(cat 2>/dev/null || true)"
# Cleaned by the shared reader when it loads: a lone surrogate escape anywhere in the payload
# (an emoji cut in half is enough) makes jq read none of it (claude-config#1944). Without the
# library the payload is read as it came, as before.
case "${BASH_SOURCE[0]}" in */*) _ps_dir="${BASH_SOURCE[0]%/*}" ;; *) _ps_dir=. ;; esac
. "$_ps_dir/lib/push-scope.sh" 2>/dev/null && input="$(ps_clean_payload "$input")"

# A failure an ended session left behind (claude-config#1949). issue-spool-session-end.sh runs as a
# session ends, when nothing it says has been seen to reach the person, so it leaves its failure in
# a marker file and the first prompt after, in any session, says it here, once. This hook carries it
# because it is the per prompt hook that already reports on the config's own machinery, and a
# second registration would be a second process on every prompt. Taken before anything below can
# exit, so it is said on every path. With no marker it starts no process.
# Without lib/spool-end-marker.sh it cannot know where a marker would be, so it says that on every
# prompt, an install fault worth hearing. Without lib/hook-notice.sh it cannot take one, so a marker
# that is there is named for the person to read, and with none there it says nothing.
SSN_NOTE=""
. "$SSN_DIR/lib/spool-end-marker.sh" 2>/dev/null || { sem_paths() { SEM_SPOOL_FILE=""; SEM_TMP_FILE=""; }
  SSN_NOTE="sync-stuck-notice: could not load lib/spool-end-marker.sh beside this hook, so whether a session that ended left a failure to report was not checked."; }
sem_paths
if [ -n "$SEM_SPOOL_FILE" ]; then
  if declare -F hook_take_deferred >/dev/null 2>&1; then
    hook_take_deferred "$SEM_SPOOL_FILE" "$SEM_TMP_FILE"
    [ -n "$HN_DEFERRED" ] && SSN_NOTE="Left by a session that ended earlier, and said here because nothing said as a session ends has been seen to reach anyone: $HN_DEFERRED"
  else
    for _sem_f in "$SEM_SPOOL_FILE" "$SEM_TMP_FILE"; do
      [ -e "$_sem_f" ] && SSN_NOTE="${SSN_NOTE:+$SSN_NOTE }sync-stuck-notice: a session that ended earlier left a failure in $_sem_f, and lib/hook-notice.sh is missing beside this hook, so it cannot be read out here. Read that file, then delete it."
    done
  fi
fi

# The session, matched in bash rather than by starting python, because this runs on every prompt.
session=""
re_sid='"session_id"[[:space:]]*:[[:space:]]*"([^"]+)"'
re_tp='"transcript_path"[[:space:]]*:[[:space:]]*"([^"]+)"'
# Under a UTF-8 locale bash's =~ stops at a byte that is not UTF-8, so each is also looked for in the
# C locale, which reads every byte as a character (claude-config#1885).
payload_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }
if payload_match "$input" "$re_sid"; then session="${BASH_REMATCH[1]}"
elif payload_match "$input" "$re_tp"; then session="${BASH_REMATCH[1]}"
fi
if [ -z "$session" ]; then
  hook_allow_notice "${SSN_NOTE:+$SSN_NOTE

}sync-stuck-notice: the hook payload carried neither a session id nor a transcript path, so a first prompt cannot be told from a later one and the sync was not checked."
fi
key="${session//[^A-Za-z0-9_-]/_}"
[ "${#key}" -le 120 ] || key="${key: -120}"

# ONE HOUR, and a chosen number rather than a measurement. It has to sit above an ordinary wait on
# CI, which is one run of five to eight minutes (gh run list, 2026-09-17) and routinely two when a
# push lands behind another, so a normal push never reaches it. It has to sit well below a working
# day, because what it protects is edits made while the stretch lasts: on 2026-09-17 that was eleven
# hours. An hour is also the window the sync already waits before escalating a red shared repo to a
# desktop notification (SYNC_CI_RED_ALERT_AFTER), so the session hears it when the desktop does.
# Being wrong costs an hour of edits on one Mac in one direction, and one notice about a stretch that
# was about to clear in the other.
# A threshold nobody can read is told to the person as a systemMessage at the end, beside whatever
# else this prompt says, and on stderr for the debug log (#1906); on stderr alone Claude Code
# discarded it.
after="${SYNC_STUCK_NOTICE_AFTER:-3600}"
case "$after" in
  ''|*[!0-9]*)
    SSN_NOTE="${SSN_NOTE:+$SSN_NOTE

}sync-stuck-notice: SYNC_STUCK_NOTICE_AFTER='$after' is not a whole number of seconds, so the default of 3600 is used instead."
    after=3600 ;;
esac
now="${CLAUDE_SYNC_STUCK_NOW:-}"
case "$now" in ''|*[!0-9]*) now="$(date +%s)" ;; esac

# AN END OF TURN ISSUE REVIEW THAT RAN OUT OF TIME in this session (#4357). Claude Code stops waiting
# for feature-issue-review.sh at its limit and shows nothing, so a turn end that started no review
# looks like one with nothing to file. That hook keeps a file while it runs and removes it when it
# ends in time (lib/review-timeout-marker.sh); one left behind is said here once and removed. With no
# file this starts no process. Without the library nothing is checked, and nothing is said about it,
# since the hook writing the file needs the same library and writes nothing without it.
if . "$SSN_DIR/lib/review-timeout-marker.sh" 2>/dev/null; then
  rtm_take "$session" "$now"
  [ -n "$RTM_SAID" ] && SSN_NOTE="${SSN_NOTE:+$SSN_NOTE

}$RTM_SAID"
fi

# The clones the automatic jobs run, from the plists that name them. The launch agents are the Mac's,
# so they are read by claude-sync's own rule (claude-config#1470): SYNC_LAUNCHAGENTS when named, the
# real folder only when the config is this user's own ~/.claude (an unset CLAUDE_HOME means it), and
# none for any other home, which would otherwise be told about whatever clone this Mac's real
# agents name (L2).
agentdir="${SYNC_LAUNCHAGENTS:-}"
if [ -z "$agentdir" ]; then
  _home="${CLAUDE_HOME:-$HOME/.claude}"
  [ "${_home%/}" = "${HOME%/}/.claude" ] && agentdir="$HOME/Library/LaunchAgents"
fi
re_script='<string>(/[^<]*)/claude-sync</string>'
clones=""
[ -n "$agentdir" ] && for plist in "$agentdir"/com.claudesync.*.plist; do
  [ -f "$plist" ] || continue
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ $line =~ $re_script ]]; then
      c="${BASH_REMATCH[1]}"
      case "
$clones
" in *"
$c
"*) ;; *) clones="${clones:+$clones
}$c" ;; esac
    fi
  done < "$plist"
done

STATE_DIR="${CLAUDE_SYNC_STUCK_STATE_DIR:-${TMPDIR:-/tmp}}"
mkdir -p "$STATE_DIR" 2>/dev/null || true
STATE="$STATE_DIR/claude-sync-stuck-${key}.state"
ERRF="$STATE.err"

# What this session has been told: one line per stretch, clone TAB kind TAB start.
told=""
[ -f "$STATE" ] && told="$(cat "$STATE" 2>/dev/null || true)"
if [ -z "$clones" ] && [ -z "$told" ]; then
  [ -n "$SSN_NOTE" ] && hook_allow_notice "$SSN_NOTE"
  exit 0
fi

T=$'\t'
keep=""
notices=""
in_list(){ # in_list <newline list> <line>
  case "
$1
" in *"
$2
"*) return 0 ;; esac
  return 1
}
remember(){ in_list "$keep" "$1" || keep="${keep:+$keep
}$1"; }
say(){ notices="${notices:+$notices

}$1"; }

while IFS= read -r clone; do
  [ -n "$clone" ] || continue
  sync="$clone/claude-sync"
  # A plist naming a script that is not there is a broken job, which status reports. It is not a
  # stuck sync, and saying so here would put a second fault in the middle of this one.
  [ -f "$sync" ] || continue
  recs="$(SYNC_REPO="$clone" SYNC_NO_NOTIFY=1 "$sync" stuck 2>"$ERRF")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    entry="$clone${T}unavailable$T"
    if ! in_list "$told" "$entry"; then
      err="$(cat "$ERRF" 2>/dev/null || true)"
      case "$err" in
        *"unknown command 'stuck'"*)
          say "claude-sync: whether the automatic config sync has stalled cannot be checked, because the clone it runs from, $clone, does not have the 'stuck' command yet. That clone updates itself on its own schedule and this config reached this Mac first, so it should clear by itself; run 'claude-sync pull' from that clone to hurry it." ;;
        *)
          err="${err%%$'\n'*}"
          say "claude-sync: whether the automatic config sync has stalled cannot be checked, because asking the clone it runs from, $clone, failed (exit $rc): ${err:0:300}" ;;
      esac
    fi
    remember "$entry"
    # Nothing was learned about any stretch this session was told about, so all of them stand.
    while IFS= read -r t; do
      case "$t" in "$clone$T"*) remember "$t" ;; esac
    done <<< "$told"
    continue
  fi

  while IFS="$T" read -r kind count first sentence; do
    [ -n "$kind" ] || continue
    case "$kind" in
      sending|receiving)
        case "$first" in ''|*[!0-9]*) entry="$clone$T$kind$T?"; due=1 ;;
          *) entry="$clone$T$kind$T$first"; due=0; [ $(( now - first )) -ge "$after" ] && due=1 ;;
        esac
        if in_list "$told" "$entry"; then remember "$entry"; continue; fi
        [ "$due" -eq 1 ] || continue
        if [ "$kind" = sending ]; then what="config edited on this Mac is not reaching the other Mac"
        else what="config changed on the other Mac is not arriving here"; fi
        unread=""
        case "$first" in
          ''|*[!0-9]*) unread=" When this started could not be read from its record, so it is said now rather than held back until it is old enough." ;;
        esac
        say "claude-sync: $what. From the automatic sync in $clone: ${sentence}${unread} This is said once in this session, and again here when it clears."
        remember "$entry" ;;
      watcher-stale|watcher-looping)
        # The change watcher runs an older claude-sync and cannot restart onto the one on disk,
        # because that one is broken (claude-config#1569), or it kept ending as soon as it started
        # and has stopped restarting (claude-config#1594). Said AT ONCE, with no threshold: every
        # other stale watcher restarts by itself, so either is already the case that did not clear,
        # and no wait will clear it. Once per stretch, keyed on its start, like the two above.
        case "$first" in ''|*[!0-9]*) entry="$clone$T$kind$T?" ;; *) entry="$clone$T$kind$T$first" ;; esac
        if in_list "$told" "$entry"; then remember "$entry"; continue; fi
        say "claude-sync: in the automatic sync at $clone, ${sentence} This is said once in this session, and again here when it clears."
        remember "$entry" ;;
      send-refused)
        # A send refused by the secret scan or the work names scan (claude-config#2530). Said AT
        # ONCE: a refusal never clears by itself, since every later send meets the same content, and
        # before this it reached only ~/.claude-sync.log (71 times on one Mac). Keyed on when the run
        # of refusals began, so a count going up is the same stretch; a record from before the count
        # has no start and is keyed as unknown.
        case "$first" in ''|*[!0-9]*) entry="$clone$T$kind$T?" ;; *) entry="$clone$T$kind$T$first" ;; esac
        if in_list "$told" "$entry"; then remember "$entry"; continue; fi
        say "claude-sync: in the automatic sync at $clone, ${sentence} This is said once in this session, and again here when a send gets through."
        remember "$entry" ;;
      send-blocked|sync-pr-failed|sync-pr-waiting)
        # A push GitHub's rules refused, a sync pull request that could not be opened or read, or one
        # that failed or has waited past its bound (claude-config#4675). Said at once: stuck emits them
        # only when they are due, and
        # keyed on when the stretch began, so a later failure of a new head is said again.
        case "$first" in ''|*[!0-9]*) entry="$clone$T$kind$T?" ;; *) entry="$clone$T$kind$T$first" ;; esac
        if in_list "$told" "$entry"; then remember "$entry"; continue; fi
        say "claude-sync: in the automatic sync at $clone, ${sentence} This is said once in this session, and again here when it clears."
        remember "$entry" ;;
      trend-alarm)
        entry="$clone$T$kind$T$first"
        if in_list "$told" "$entry"; then remember "$entry"; continue; fi
        say "claude-sync: in the automatic sync at $clone, ${sentence} This is said once in this session, and again here when it clears."
        remember "$entry" ;;
      unverified)
        # A receive whose hook suite was stopped at its limit, or never got the suite slot, so the
        # hooks it installed are live and unchecked (claude-config#3396). Said AT ONCE: the session
        # is already running on them. Keyed on when the record became owed, so a deferred rerun of
        # the same stretch, which rewrites the record, is not a new notice.
        case "$first" in ''|*[!0-9]*) entry="$clone$T$kind$T?" ;; *) entry="$clone$T$kind$T$first" ;; esac
        if in_list "$told" "$entry"; then remember "$entry"; continue; fi
        say "claude-sync: in the automatic sync at $clone, ${sentence} This is said once in this session, and again here when a run of the suite completes."
        remember "$entry" ;;
      *)
        # An unreadable record, or a kind added to the tool after this hook was written: said once
        # in the tool's own words rather than dropped, because a kind nobody handles would otherwise
        # take the silent default and read as nothing wrong (L113).
        entry="$clone$T$kind$T"
        if ! in_list "$told" "$entry"; then
          say "claude-sync: in the automatic sync at $clone, ${sentence:-a record of kind $kind came back with nothing to say about it.}"
        fi
        remember "$entry" ;;
    esac
  done <<< "$recs"

  # Every stretch this session was told about that the clone no longer reports has ENDED. Only the
  # two stuck directions, a stuck watcher, a refused send, unverified config (#3396), a blocked send,
  # and a sync pull request that failed or waited too long (send-blocked, sync-pr-failed and
  # sync-pr-waiting, #4675) have an end worth saying; an unreadable record that
  # became readable is followed by whatever it now says, which is its own notice if anything is wrong.
  while IFS= read -r t; do
    case "$t" in "$clone$T"*) ;; *) continue ;; esac
    in_list "$keep" "$t" && continue
    rest="${t#"$clone$T"}"; kind="${rest%%"$T"*}"
    case "$kind" in
      sending)   say "claude-sync: sending from this Mac is moving again. The stuck stretch reported earlier in this session, in the automatic sync at $clone, has ended." ;;
      receiving) say "claude-sync: receiving on this Mac is moving again. The stuck stretch reported earlier in this session, in the automatic sync at $clone, has ended." ;;
      watcher-stale) say "claude-sync: the change watcher in the automatic sync at $clone is no longer stuck on an older claude-sync. The stretch reported earlier in this session has ended." ;;
      watcher-looping) say "claude-sync: the change watcher in the automatic sync at $clone is no longer stopped for ending as soon as it started. The stretch reported earlier in this session has ended." ;;
      send-refused) say "claude-sync: sending from this Mac is no longer refused. A send from the automatic sync at $clone got past the scans that refused it earlier in this session." ;;
      send-blocked) say "claude-sync: sending from this Mac is no longer refused. A send from the automatic sync at $clone got through since it was reported earlier in this session." ;;
      sync-pr-failed|sync-pr-waiting)
        case "
$keep" in *"
$clone${T}sync-pr-"*) continue ;; esac
        say "claude-sync: the sync pull request reported earlier in this session, from the automatic sync at $clone, has merged, been closed, or had new commits sent to it since, so it is no longer reported as stuck." ;;
      trend-alarm)
        case "
$keep" in *"
$clone${T}trend-alarm-unreadable$T"*) remember "$t"; continue ;; *"
$clone${T}trend-alarm$T"*) continue ;; esac
        say "claude-sync: the cost trend alarm reported earlier in this session is no longer red on the shared commit the automatic sync at $clone holds." ;;
      # Only when nothing unverified is reported at all: a new chain (a later hook whose own run was
      # stopped too) replaces the old record without any run having completed in between.
      unverified)
        case "
$keep" in *"
$clone${T}unverified$T"*) continue ;; esac
        say "claude-sync: the config reported earlier in this session as unverified is no longer unverified: a run of the hook suite in the automatic sync at $clone has completed since. Whether it passed is on the hook suite line of 'claude-sync status'." ;;
    esac
  done <<< "$told"
done <<< "$clones"
rm -f "$ERRF" 2>/dev/null || true

# Recorded BEFORE speaking, so a notice cannot repeat itself if anything below fails: the safe
# direction is saying it once too few, not once per prompt for the rest of the session. A clone no
# longer run automatically drops out of the record without a word, since nothing about it was
# measured this time.
if [ -n "$keep" ]; then
  printf '%s\n' "$keep" > "$STATE" 2>/dev/null || true
else
  rm -f "$STATE" 2>/dev/null || true
fi

# The notices reach the session as context, plain or, beside a note for the person, as this
# event's additionalContext, which the hooks documentation says is injected the same way.
if [ -n "$SSN_NOTE" ] && [ -n "$notices" ]; then
  hook_allow_notice "$SSN_NOTE" UserPromptSubmit "$notices"
elif [ -n "$SSN_NOTE" ]; then
  hook_allow_notice "$SSN_NOTE"
elif [ -n "$notices" ]; then
  printf '%s\n' "$notices"
fi
exit 0
