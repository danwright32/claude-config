#!/usr/bin/env bash

# shellcheck source=shared-turn.sh
. "${BASH_SOURCE[0]%/*}/shared-turn.sh" 2>/dev/null || early "${BASH_SOURCE[0]%/*}/shared-turn.sh is missing, so the turn both Macs share cannot be read. Nothing was merged."
num_or_get "${MWR_SHARED_TURN_TTL_SECONDS:-}" 600; SH_TTL="$num_r"
num_or_get "${MWR_SHARED_TURN_RENEW_SECONDS:-}" 60; SH_RENEW="$num_r"
num_or_get "${MWR_SHARED_TURN_TRIES:-}" 3; SH_TRIES="$num_r"; [ "$SH_TRIES" -ge 1 ] || SH_TRIES=1
num_or_get "${MWR_SHARED_LINE_TTL_SECONDS:-}" 300; ST_LINE_TTL="$num_r"
num_or_get "${MWR_SHARED_LINE_RENEW_SECONDS:-}" 120; ST_LINE_RENEW="$num_r"
ST_LINE_KEPT=""
SH_DIR="${MWR_SHARED_TURN_DIR:-$HOME/.claude/state/merge-turns-shared}"
sh_on=""; sh_fails=0; sh_lost=""; sh_key=""; sh_state=""; sh_now=""; sh_gave=""; sh_tried=0; sh_unplaced=""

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
sh_wait(){
  turn_line="$1"; turn_extra="$2"
  [ "$turn_state" != off ] || return 0
  [ -n "$turn_waited_from" ] || { now_get; turn_waited_from="$now_r"; }
  turn_state=waiting
}
sh_failed(){
  sh_fails=$(( sh_fails + 1 ))
  [ "$sh_fails" -lt "$SH_TRIES" ] \
    || stop 1 "Stopped: the turn both Macs share to merge in $slug could not be $1 on $sh_fails tries in a row (MWR_SHARED_TURN_TRIES): $ST_ERR. Nothing was merged without it; run the same command again."
}
sh_look(){
  local s=working
  if st_free_now; then
    s=free; [ "$ST_AHEAD" -eq 0 ] || s=queued
  elif [ $(( $1 - ST_SEEN_AT )) -ge $(( ST_TTL / 2 )) ]; then s=stalled
  fi
  sh_now="$s $ST_AHEAD $ST_NEXT $ST_KEY"
}
sh_waiting(){
  local age=$(( $1 - ST_SEEN_AT )) who="${ST_HOLDER:-a holder that left no name}${ST_HOST:+ on $ST_HOST}" line="this run is next in line for it"
  if [ "$ST_KEY" != "$sh_key" ]; then sh_key="$ST_KEY"; line_moved_at="$1"; line_spare; fi
  sh_look "$1"; sh_state="$sh_now"
  [ "$ST_AHEAD" -eq 0 ] || line="$ST_AHEAD ahead of this run in line for it"
  case "$sh_state" in
    free*)
      sh_wait "Head ${head:0:7}: another holder took the turn both Macs share to merge in $slug just before this run, and it is free again; this run asks for it at the next look." "" ;;
    queued*)
      sh_wait "Head ${head:0:7}: waiting for the turn both Macs share to merge in $slug, which goes next to $ST_NEXT${ST_NEXT_HOST:+ on $ST_NEXT_HOST}, whose run asked for it first ($line)." \
        " That run last renewed its place in line $(dur $(( $1 - ST_NEXT_SEEN ))) ago, and loses it at $(st_et "$ST_NEXT_LAPSE") unless it renews it again." ;;
    stalled*)
      sh_wait "Head ${head:0:7}: waiting for the turn both Macs share to merge in $slug, which $who holds but has stopped renewing its lease (its Mac may be asleep, its run may have stopped, or one step of it may be taking that long); $line." \
        " Not renewed for $(dur "$age"); it lapses at $(st_et "$ST_LAPSE_AT"), and the next in line takes the turn then." ;;
    *)
      sh_wait "Head ${head:0:7}: waiting for the turn both Macs share to merge in $slug, which $who holds; $line." \
        " It has held it for $(dur $(( $1 - ST_KEY_AT ))); its lease was renewed $(dur "$age") ago and lapses at $(st_et "$ST_LAPSE_AT") unless renewed again." ;;
  esac
}
sh_took(){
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
sh_check(){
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
  turn_restart "$t"
  case "$rc" in
    0) sh_fails=0; sh_unplaced=""; sh_gave=""; sh_took "$t"; return 0 ;;
    1) sh_fails=0; sh_unplaced=""; sh_waiting "$t"; return 1 ;;
  esac
  sh_failed "read or written"
  sh_wait "Head ${head:0:7}: the turn both Macs share to merge in $slug could not be read or written (try $sh_fails of $SH_TRIES): $ST_ERR. Trying again at the next look." ""
  return 1
}
sh_moved(){
  [ "$sh_on" = on ] && [ -z "$ST_MY_SHA" ] || return 0
  [ $(( $1 - last_said )) -lt "$HEARTBEAT" ] || return 0
  st_read "$1" "$TURN_HOLD" || return 0
  turn_restart "$1"
  sh_look "$1"
  [ "$sh_now" = "$sh_state" ] && [ "${sh_now%% *}" != free ] && ! st_place_due "$1" || return 0
  return 1
}
sh_place_lost(){
  [ "$turn_state" != off ] && ! turn_holding || return 1
  turn_look "$1" "$TURN_HOLD"; turn_say_passed
  [ "$TURN_MINE" != 1 ]
}
sh_gone(){
  local who="another holder has it"
  [ -n "$ST_TIP" ] || who="its lease is no longer on GitHub"
  sh_gone_said="$who. This run had last renewed it $(dur $(( $1 - ST_RENEWED ))) before, and a lease lasts $(mins "$SH_TTL") without a renewal"
}
sh_renew_due(){
  [ $(( $1 - ST_RENEWED )) -ge "$SH_RENEW" ] && [ $(( $1 - sh_tried )) -ge "$SH_RENEW" ] || return 0
  sh_tried="$1"
  st_renew "$1"
  case $? in
    0) sh_fails=0 ;;
    1) sh_lost=1; sh_gone "$1"
       say "The turn both Macs share to merge in $slug is no longer #$pr's: $sh_gone_said. #$pr merges nothing until it holds the turn again, and waits for it now." ;;
    *) sh_failed renewed ;;
  esac
}
sh_keep_place(){
  st_place_due "$1" && [ $(( $1 - sh_tried )) -ge "$SH_RENEW" ] || return 0
  sh_tried="$1"
  if st_place_renew "$1" "#$pr${branch:+ ($branch)}"; then sh_unplaced=""; return 0; fi
  [ -z "$sh_unplaced" ] || return 0
  sh_unplaced=1
  say "Could not renew #$pr's place in line for the turn both Macs share to merge in $slug ($ST_ERR). It tries again every $(mins "$SH_RENEW") while it waits; a place lapses $(mins "$ST_LINE_TTL") after its last renewal, and then #$pr joins the line again at the back."
}
sh_tick(){
  local t
  [ "$sh_on" = on ] && [ -n "$ST_MY_SHA$ST_PLACE" ] || return 0
  now_get; t="$now_r"
  if sh_place_lost "$t"; then sh_yield
  elif [ -n "$ST_MY_SHA" ]; then sh_renew_due "$t"
  else sh_keep_place "$t"; fi
}
sh_confirm(){
  local t
  [ "$sh_on" = on ] || return 0
  now_get; t="$now_r"
  if sh_place_lost "$t"; then sh_yield; sh_gave=1; fi
  if [ -n "$ST_MY_SHA" ] && [ -z "$sh_lost" ]; then
    st_renew "$t"
    case $? in
      0) sh_fails=0; return 0 ;;
      2) stop 1 "Stopped: whether #$pr still holds the turn both Macs share to merge in $slug could not be confirmed just before its merge: $ST_ERR. Nothing was merged; run the same command again." ;;
    esac
  fi
  if [ -n "$sh_gave" ]; then
    say "Did not merge #$pr: it gave back the turn both Macs share to merge in $slug when it lost its place in line on this Mac. It waits for both again."
    return 1
  fi
  if [ -n "$sh_lost" ]; then
    say "Did not merge #$pr: it no longer holds the turn both Macs share to merge in $slug. It waits for the turn again."
    return 1
  fi
  sh_lost=1; sh_gone "$t"
  say "Did not merge #$pr: the turn both Macs share to merge in $slug is no longer its own, as the renewal just before the merge found: $sh_gone_said. It waits for the turn again."
  return 1
}
sh_give_back(){
  if ! st__settle; then
    ST_MY_SHA=""; ST_MY_KEY=""; ST_MY_TRY=""
    say "Could not give back the turn both Macs share to merge in $slug ($ST_ERR), so a lease it may hold lapses by itself about $(mins "$SH_TTL") after it was asked for."
  elif [ -n "$ST_MY_SHA" ]; then
    st_leave
    case $? in
      0) say "Gave back the turn both Macs share to merge in $slug${1:-}." ;;
      1) say "Left the turn both Macs share to merge in $slug where it stands: another holder has it now." ;;
      *) say "Could not give back the turn both Macs share to merge in $slug ($ST_ERR), so its lease lapses by itself about $(mins "$SH_TTL") after its last renewal." ;;
    esac
  fi
  st_place_leave \
    || say "Could not take #$pr out of the line for the turn both Macs share to merge in $slug ($ST_ERR), so its place lapses by itself about $(mins "$ST_LINE_TTL") after its last renewal."
}
sh_yield(){
  [ "$sh_on" = on ] && [ -n "$ST_MY_SHA$ST_MY_TRY$ST_PLACE" ] || return 0
  sh_give_back ", since #$pr no longer has its place in line on this Mac"
  sh_lost=""; sh_gave=1
}
sh_head_waited(){ [ -n "${TURN_HEAD_SINCE:-}" ] && [ "${TURN_HEAD_HELD:-$TURN_HEAD_SINCE}" -lt "$TURN_HEAD_SINCE" ]; }
sh_extra(){
  local since="${TURN_HEAD_SINCE:-$1}" held="${TURN_HEAD_HELD:-${TURN_HEAD_SINCE:-$1}}"
  if sh_head_waited; then
    turn_extra=" #${TURN_HEAD_PR:-?} has held it for $(dur $(( $1 - held ))). The time it waited for the turn both Macs share is not counted, so $(dur $(( $1 - since ))) of the $(mins "$TURN_HOLD") any one pull request may hold it has passed."
  else
    turn_extra=" #${TURN_HEAD_PR:-?} has held it for $(dur $(( $1 - since ))), of the $(mins "$TURN_HOLD") any one pull request may hold it."
  fi
}
sh_leave(){
  [ "$sh_on" = on ] || return 0
  sh_give_back
  st_close
  sh_on=off
}
