#!/usr/bin/env bash
#
# merge-shared-turn.sh: the merge helper's part of the turn to merge that both Macs share
# (claude-config#5018, phase 4; the lease itself is lib/shared-turn.sh).
#
# Sourced by merge-when-ready.sh only, after merge-when-ready-line.sh, and part of it: its functions
# read the helper's state (pr, slug, head, branch, account, turn_state and the line's budget) and call
# its say, stop, clock and dut_read at the time they run. It sits in a file of its own because the
# command reader leaves a script over SCRIPT_MAX_BYTES (lib/shell-words.py) unread.
#
# WHERE IT APPLIES. Where the repository's pull requests open as drafts that wait for their turn
# (.claude/drafts-until-turn.json, the one reading lib/drafts_until_turn.py judges), the turn is
# shared: a run holding this Mac's turn (lib/merge-turn.sh) also takes the lease both Macs read
# before it updates, marks ready or merges, so no merge from either Mac moves main under a test the
# other Mac's run is waiting on. Everywhere else nothing changes and no lease is read. The switch is
# read once a run, when the run first reaches its turn on this Mac.
#
# WHAT A RUN DOES WITH IT.
#   sh_check   at each look holding this Mac's turn: takes the lease, or waits for it saying who
#              holds it, on which Mac, for how long and when its lease lapses, as working (renewed
#              within half its lease time) or stalled (not renewed for longer), the heartbeat saying
#              it is still alive between. The deadline starts only once both turns are held, as it
#              starts at the take of this Mac's turn; the wait counts against the line's budget, and
#              a new holder of the lease is the line moving. A run passed over by this Mac's line
#              while it waits joins it again, as any holder passed over does.
#   sh_tick    at each sleep (rest) while holding it: renews the lease every
#              MWR_SHARED_TURN_RENEW_SECONDS (60), well inside its lease time
#              MWR_SHARED_TURN_TTL_SECONDS (600), so only a Mac that stopped (asleep, killed) loses it.
#   sh_confirm just before the merge: a renewal that must succeed. A lease taken over meanwhile is
#              said, nothing merges, and the run waits for the turn again; one that cannot be written
#              stops the run.
#   sh_leave   at the run's exit, merged or stopped: gives the lease back, conditioned on its own, so
#              a lease another holder took is left where it stands.
# FAIL LOUD (L5, L98). A lease that cannot be read or written is never read as free: the run waits a
# look and tries again, and MWR_SHARED_TURN_TRIES (3) failures in a row stop it, saying why. Nothing is
# merged without the lease, and no wait for it is unbounded: the line's budget ends a wait that stands
# still, and a holder that stops renewing loses the lease after its lease time.

# shellcheck source=shared-turn.sh
. "${BASH_SOURCE[0]%/*}/shared-turn.sh" 2>/dev/null || early "${BASH_SOURCE[0]%/*}/shared-turn.sh is missing, so the turn both Macs share cannot be read. Nothing was merged."
num_or_get "${MWR_SHARED_TURN_TTL_SECONDS:-}" 600; SH_TTL="$num_r"
num_or_get "${MWR_SHARED_TURN_RENEW_SECONDS:-}" 60; SH_RENEW="$num_r"
num_or_get "${MWR_SHARED_TURN_TRIES:-}" 3; SH_TRIES="$num_r"; [ "$SH_TRIES" -ge 1 ] || SH_TRIES=1
SH_DIR="${MWR_SHARED_TURN_DIR:-$HOME/.claude/state/merge-turns-shared}"
sh_on=""; sh_fails=0; sh_lost=""; sh_key=""; sh_state=""

# 0 where the turn is shared, 1 where it is not, 2 when paused for GitHub's rate limit (look again).
sh_switch(){
  case "$sh_on" in on) return 0 ;; off) return 1 ;; esac
  dut_read "The turn both Macs share decides #$pr's merge where drafts wait for their turn" || return 2
  [ "$dut_verdict" = on ] || { sh_on=off; return 1; }
  st_open "$slug" "https://github.com/$slug.git" "$SH_DIR/${slug%%/*}/${slug#*/}" \
    || stop 1 "Stopped: the turn both Macs share to merge in $slug could not be read: $ST_ERR. Nothing was updated, marked ready or merged; run the same command again."
  if [ -n "$account" ]; then ST_TOKEN="$(gh auth token -u "$account" 2>/dev/null)" || ST_TOKEN=""; fi
  sh_on=on
}
sh_ours(){ [ "$sh_on" != on ] || [ -n "$ST_MY_SHA" ]; }
sh_wait(){   # $1 = the wait's line, $2 = what grows with it
  turn_line="$1"; turn_extra="$2"
  [ "$turn_state" != off ] || return 0
  [ -n "$turn_waited_from" ] || { now_get; turn_waited_from="$now_r"; }
  turn_state=waiting
}
sh_failed(){   # $1 = what could not be done
  sh_fails=$(( sh_fails + 1 ))
  [ "$sh_fails" -lt "$SH_TRIES" ] \
    || stop 1 "Stopped: the turn both Macs share to merge in $slug could not be $1 on $sh_fails tries in a row (MWR_SHARED_TURN_TRIES): $ST_ERR. Nothing was merged without it; run the same command again."
}
sh_waiting(){   # $1 = now
  local age=$(( $1 - ST_SEEN_AT )) who="${ST_HOLDER:-a holder that left no name}${ST_HOST:+ on $ST_HOST}"
  if [ "$ST_KEY" != "$sh_key" ]; then sh_key="$ST_KEY"; line_moved_at="$1"; line_spare; fi
  if [ "$age" -ge $(( ST_TTL / 2 )) ]; then
    sh_state=stalled
    sh_wait "Head ${head:0:7}: waiting for the turn both Macs share to merge in $slug, which $who holds but has stopped renewing its lease (its Mac may be asleep, or its run stopped)." \
      " Not renewed for $(dur "$age"); it lapses at $(st_et "$ST_LAPSE_AT"), and this run takes the turn then."
  else
    sh_state=working
    sh_wait "Head ${head:0:7}: waiting for the turn both Macs share to merge in $slug, which $who holds." \
      " It has held it for $(dur $(( $1 - ST_KEY_AT ))); its lease was renewed $(dur "$age") ago and lapses at $(st_et "$ST_LAPSE_AT") unless renewed again."
  fi
}
sh_took(){   # $1 = now
  local from="${ST_HOLDER:-a holder that left no name}${ST_HOST:+ on $ST_HOST}"
  if [ -n "$ST_MINE" ]; then
    say "Holds the turn both Macs share to merge in $slug: the lease #$pr asked for earlier, which it could not confirm then, had reached GitHub. Helpers and syncs on both Macs wait until #$pr has merged or stopped."
  elif [ -z "$ST_SHA" ]; then
    say "Took the turn both Macs share to merge in $slug: helpers and syncs on both Macs wait until #$pr has merged or stopped. Its lease is renewed every $(mins "$SH_RENEW") and lapses $(mins "$SH_TTL") after the last renewal this Mac makes, so a Mac that sleeps holding it does not hold the other Mac up for longer."
  elif [ -n "$ST_EXPIRED" ]; then
    say "Took the turn both Macs share to merge in $slug from $from: its lease had lapsed, not renewed for $(dur $(( $1 - ST_SEEN_AT ))) as this Mac saw it. Helpers and syncs on both Macs now wait until #$pr has merged or stopped."
  else
    say "Took the turn both Macs share to merge in $slug from $from, which had held it for $(dur $(( $1 - ST_KEY_AT ))), past the $(mins "$TURN_HOLD") one pull request may hold it while another waits."
  fi
}
sh_check(){   # $1 = now: 0 to go on (not shared here, or held), 1 to wait (turn_line, turn_extra)
  local t="$1" rc
  sh_switch; rc=$?
  [ "$rc" -ne 1 ] || return 0
  if [ "$rc" -eq 2 ]; then sh_wait "Head ${head:0:7}: waiting to read again whether the turn to merge in $slug is shared by both Macs ($dut_why)." ""; return 1; fi
  if [ -n "$ST_MY_SHA" ] && [ -z "$sh_lost" ]; then sh_renew_due "$t"; [ -n "$sh_lost" ] || return 0; fi
  if [ -n "$sh_lost" ]; then
    sh_lost=""
    if [ "$turn_state" = held ]; then turn_lost "$t"; turn_state=waiting; fi
  fi
  st_take "$t" "#$pr${branch:+ ($branch)}" "$SH_TTL" "$TURN_HOLD"; rc=$?
  case "$rc" in
    0) sh_fails=0; sh_took "$t"; return 0 ;;
    1) sh_fails=0; sh_waiting "$t"; return 1 ;;
  esac
  sh_failed read
  sh_wait "Head ${head:0:7}: the turn both Macs share to merge in $slug could not be read (try $sh_fails of $SH_TRIES): $ST_ERR. Trying again at the next look." ""
  return 1
}
# Between the sleeps of a wait for it, from turn_moved: 0 to end the wait (the lease is free, lapsed,
# held past the bound or by someone new, it went from working to stalled, it could not be read, or
# the heartbeat is due), 1 to sleep on. Read through git, never the API.
sh_moved(){   # $1 = now
  local s=working
  [ "$sh_on" = on ] && [ -z "$ST_MY_SHA" ] || return 0
  [ $(( $1 - last_said )) -lt "$HEARTBEAT" ] || return 0
  st_read "$1" "$TURN_HOLD" || return 0
  [ -n "$ST_SHA" ] && [ -z "$ST_EXPIRED" ] && [ -z "$ST_OVER" ] && [ "$ST_KEY" = "$sh_key" ] || return 0
  [ $(( $1 - ST_SEEN_AT )) -lt $(( ST_TTL / 2 )) ] || s=stalled
  [ "$s" = "$sh_state" ] || return 0
  return 1
}
sh_renew_due(){   # $1 = now
  [ $(( $1 - ST_RENEWED )) -ge "$SH_RENEW" ] || return 0
  st_renew "$1"
  case $? in
    0) sh_fails=0 ;;
    1) sh_lost=1
       say "The turn both Macs share to merge in $slug is no longer #$pr's: another holder took its lease over, most likely because this Mac did not renew it for its lease time (asleep). #$pr merges nothing until it holds the turn again, and waits for it now." ;;
    *) sh_failed renewed ;;
  esac
}
sh_tick(){ local t; [ -n "$ST_MY_SHA" ] || return 0; now_get; t="$now_r"; sh_renew_due "$t"; }
sh_confirm(){
  local t
  [ "$sh_on" = on ] || return 0
  now_get; t="$now_r"
  if [ -n "$ST_MY_SHA" ] && [ -z "$sh_lost" ]; then
    st_renew "$t"
    case $? in
      0) sh_fails=0; return 0 ;;
      2) stop 1 "Stopped: whether #$pr still holds the turn both Macs share to merge in $slug could not be confirmed just before its merge: $ST_ERR. Nothing was merged; run the same command again." ;;
    esac
  fi
  sh_lost=1
  say "Did not merge #$pr: the turn both Macs share to merge in $slug is no longer its own, as the renewal just before the merge found (another holder took its lease over). It waits for the turn again."
  return 1
}
sh_leave(){
  [ "$sh_on" = on ] || return 0
  if [ -n "$ST_MY_SHA" ]; then
    st_leave
    case $? in
      0) say "Gave back the turn both Macs share to merge in $slug." ;;
      1) say "Left the turn both Macs share to merge in $slug where it stands: another holder has it now." ;;
      *) say "Could not give back the turn both Macs share to merge in $slug ($ST_ERR), so its lease lapses by itself about $(mins "$SH_TTL") after its last renewal." ;;
    esac
  fi
  st_close
}
