#!/usr/bin/env bash
# The merge line's part of merge-when-ready.sh (claude-config#4770, #4772): its switch, the ahead
# test at depth 2 and the record of each merge, as that script's header describes them. It is
# sourced at top level by merge-when-ready.sh, at the place these lines held, and reads that
# script's settings and functions; it is not run on its own. It is a file of its own so that
# merge-when-ready.sh stays within the size the merge guard reads a script to (shell-words.py's
# SCRIPT_MAX_BYTES), which is what tells a copy of the helper from the helper.
# shellcheck shell=bash disable=SC2034

# THE MERGE LINE'S SWITCH (claude-config#4770, see merge-when-ready.sh's header). ahead_on is set only by a switch read
# cleanly as on, in this run, with no breaker standing, and every fault clears it, so each use of the
# line below is one test of it and a run with it empty asks GitHub what it always asked. ahead_record
# is set with it, and a fault clears it only before this run built a tree, so a merge that may consume
# one is still recorded after a fault or the breaker stops new ahead work. The script
# and its bound are named from the environment only under the test marker (see mwr_script_get).
mwr_script_get "${MWR_LINE_SCRIPT:-}" "$MWR_LIB/merge-ahead.sh"; AHEAD_SCRIPT="$script_r"
num_or_get "${MWR_LINE_TIMEOUT_SECONDS:-}" 60; AHEAD_BOUND="$num_r"; [ "$AHEAD_BOUND" -ge 1 ] || AHEAD_BOUND=1
ahead_on=""; ahead_record=""; ahead_asked=""; ahead_breaker=""
ahead_et(){ TZ=America/New_York date -r "$1" '+%Y-%m-%d %-I:%M %p ET' 2>/dev/null || TZ=America/New_York date -d "@$1" '+%Y-%m-%d %-I:%M %p ET' 2>/dev/null || printf 'epoch second %s' "$1"; }
ahead_spool(){
  bash "$MWR_LIB/issue-spool.sh" note "$top" "$1" "merge-when-ready.sh" >/dev/null 2>&1 \
    || say "That could not be noted in the issue spool (lib/issue-spool.sh), so it is said only here."
}
ahead_off_until(){ printf 'Until then every run here merges as it would without the line. To end that sooner, remove %s.' "$MAH_DIR/breaker"; }
ahead_breaker_said(){ say "The merge line (lib/merge-ahead.sh) is off for $slug on this Mac until $(ahead_et "$MAH_UNTIL"). $(mah_why_said) $(ahead_off_until)"; }
# Before the first look: a breaker standing in this repository is said at the start of every run.
ahead_start(){
  if ! declare -F mah_run >/dev/null; then
    ahead_breaker=1
    say "$MWR_LIB/merge-ahead-call.sh is missing, so the merge line (lib/merge-ahead.sh) cannot be run and this run merges as it would without it. Reinstall the hooks with claude-sync pull."
    return 0
  fi
  if ! mah_init "$slug" "$AHEAD_SCRIPT" "$AHEAD_BOUND"; then
    ahead_breaker=1
    say "The merge line (lib/merge-ahead.sh) keeps what it knows by owner and name, and $slug is not one, so this run merges as it would without the line."
    return 0
  fi
  now_get; now_v="$now_r"; if mah_breaker "$now_v"; then ahead_breaker=1; fi
  case "$MAH_BREAKER" in
    standing) ahead_breaker_said ;;
    rewritten) say "The merge line's breaker for $slug ($MAH_DIR/breaker) could not be read as a breaker ending within $(( MAH_BREAKER_SECONDS / 3600 )) hours, so it was written again and ends at $(ahead_et "$MAH_UNTIL"). $(ahead_off_until)" ;;
    ended) say "The merge line's breaker for $slug ended at $(ahead_et "$MAH_UNTIL"), so its switch is asked again." ;;
  esac
}
# After a fault, which mah_run or mah_fault has counted: said, and the line is off for this run.
ahead_faulted(){
  ahead_on=""
  # A faulting script is not run again, unless a tree this run built may be consumed by the merge.
  [ -n "$ahead_ticked" ] || ahead_record=""
  case "${ahead_line:-off}" in off|not-next|unhandled|attempted) ahead_line=fault ;; esac
  say "The merge line's script faulted ($MAH_FAULT), so this run merges as it would without the line ($(if [ -n "$MAH_COUNT" ]; then printf 'fault %s of %s running in %s' "$MAH_COUNT" "$MAH_FAULTS" "$slug"; else printf 'the fault could not be counted in %s' "$MAH_DIR"; fi))."
  [ -n "$MAH_TRIPPED" ] || return 0
  ahead_breaker=1
  ahead_breaker_said
  ahead_spool "merge-when-ready.sh turned the merge line off for $slug on this Mac until $(ahead_et "$MAH_UNTIL"): lib/merge-ahead.sh faulted $MAH_FAULTS times running, the last time because ${MAH_WHY:0:160}. Merges there go on as they did without the line. Once the cause is fixed, remove $MAH_DIR/breaker to end it sooner."
}
ahead_call(){   # ahead_call <subcommand> [arguments]: 0 with its answer in MAH_ANS; 1 on a fault, said
  local tok=""
  [ -z "$account" ] || tok="$(gh auth token -u "$account" 2>/dev/null)" || tok=""
  now_get; now_v="$now_r"; mah_run "$now_v" "$tok" "$@" && return 0
  ahead_faulted
  return 1
}
ahead_unread(){ mah_fault "$(now)" "$1" "$1 answered '${MAH_ANS:0:120}', which is not an answer it gives"; ahead_faulted; }
# Once a run, at the first look that finds the pull request open on the default branch.
ahead_switch(){
  local verdict reason how n names
  ahead_on=""
  [ -z "$ahead_breaker" ] || return 0
  ahead_call enabled --repo "$slug" || return 0
  read -r verdict reason how _ <<<"$MAH_ANS"
  case "$verdict $how" in
    "on read=clean"|"off read=clean"|"off read=absent"|"off read=failed"|"off read=none") ;;
    *) ahead_unread enabled; return 0 ;;
  esac
  # Each subcommand's run of faults ends at its own answer and no other's (see merge-ahead-call.sh):
  # this one is asked first in every run, so its answer must not end the count of what follows it.
  mah_ok enabled
  now_get; now_v="$now_r"; mah_switch_read "$now_v" "$verdict" "${how#read=}"
  [ -z "$MAH_SWITCH_UNKEPT" ] || say "The read of the merge line's switch in $slug could not be recorded in $MAH_DIR/switch, so a switch that stops being readable there will not be noticed."
  if [ "$how" = "read=failed" ] && [ "$MAH_LAST_CLEAN" = on ]; then
    say "The merge line's switch in $slug (.claude/merge-ahead.json) could not be read ($reason), and it was on when last read, so the line is off for this run."
  fi
  # A switch-off made by hand has no end of its own, so every run it turns off says where it is.
  [ "$reason" != off-file ] || say "The merge line (lib/merge-ahead.sh) is off on this Mac for every repository, because the file $MAH_ROOT/OFF is there. Remove that file to have each repository's own switch asked again."
  [ -z "$MAH_SWITCH_LOST" ] || ahead_spool "merge-when-ready.sh could not read the merge line's switch (.claude/merge-ahead.json) in $slug $MAH_SWITCH_LOST times running ($reason), and it was on when last read cleanly, so pull requests there are merging without the line."
  [ "$verdict" = on ] || return 0
  ahead_on=1; ahead_record=1; ahead_line=not-next
  say "The merge line (lib/merge-ahead.sh) is switched on for $slug."
  # The turn is not joined yet, so its folder is named here: the sweep leaves alone a tree whose
  # run still holds a ticket there.
  [ -n "$TURN_REPO_DIR" ] || turn_open "$slug"
  ahead_call sweep --repo "$slug" --now "$(now)" --turn-dir "$TURN_REPO_DIR" --orphan-age "$AHEAD_ORPHAN_AGE" --retention "$AHEAD_RETENTION" || return 0
  case "$MAH_ANS" in
    "clean calls="*) mah_ok sweep ;;
    "done "*) mah_ok sweep; ahead_swept "$MAH_ANS" ;;
    "unreadable allowance-floor "*)
      mah_ok sweep
      say "The merge line's sweep in $slug stopped at the GitHub allowance floor kept for merges, so what it would clean up is left for a later sweep." ;;
    "unreadable notes-locked "*)
      mah_ok sweep
      say "The merge line's sweep in $slug stopped because another sweep on this Mac held its record of what was cleaned up, so the rest is left for a later sweep." ;;
    "unreadable "*)
      mah_ok sweep
      say "The merge line could not list the branches under merge-line/ in $slug, so whether one was left behind is not known." ;;
    *) ahead_unread sweep; return 0 ;;
  esac
  ahead_missed
}
# A merge this run made, recorded in this Mac's merged ledger. $1 is the view it was read back in,
# whose merge commit is absent when the merge was found by a later look.
ahead_record_merge(){
  local sha at
  [ -n "$ahead_record" ] || return 0
  sha="$(printf '%s' "$1" | jq -r '.mergeCommit.oid // ""' 2>/dev/null)" || sha=""
  at="$(printf '%s' "$1" | jq -r '.mergedAt // ""' 2>/dev/null)" || at=""
  # Each is passed as one word or not at all: anything but a commit or a time is left out.
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || sha=""
  [[ "$at" =~ ^[0-9TZ:-]+$ ]] || at=""
  ahead_call record-merge --repo "$slug" --pr "$pr" --head "$head" --now "$(now)" ${sha:+--sha "$sha"} ${at:+--merged-at "$at"} || return 0
  case "$MAH_ANS" in
    "recorded sha="*) mah_ok record-merge ;;
    *) ahead_unread record-merge ;;
  esac
}

# THE AHEAD TEST AT DEPTH 2 (claude-config#4772, see the header). Every step is a child process call
# of the line's script through ahead_call, made only with ahead_on, so a repository switched off asks
# GitHub nothing more. ahead_line is what the line did for this run, written into its timing record
# for the missed run detector: off, not-next (never next behind a run holding the turn), unhandled
# (next behind one with no answer from the line yet), declined:<why> (an ineligible one as
# declined:ineligible:<its first clause>), attempted, canceled:<why>, fault, or what after-update
# found. ahead_whys keeps every decline and cancel the run met, each once and in the order met, as
# "<line value><tab><the line's whole reason>" a line: the record's line_why (claude-config#5486).
ahead_line=off; ahead_whys=""; ahead_ticked=""; ahead_stop=""; ahead_tick_key=""; ahead_said=""
ahead_at=""; ahead_at_tip=""; ahead_rec_from=""; ahead_after_for=""; ahead_look=""
# A run of misses this long is said and noted. The wait on a test still running at the turn is
# bounded by how long the repository's recent ahead runs took (at-turn's took), or by its recent check
# runs (turn_weigh) when those cannot be read, plus AHEAD_RECORD_WAIT for its tree's reuse record,
# which a repository may store from a workflow of its own once the run has ended; by
# AHEAD_WAIT_DEFAULT when neither is measured, and never past AHEAD_WAIT_CEILING. A passed test whose
# record is not stored yet is waited on for AHEAD_RECORD_WAIT from the first look that found it so.
# Settings, not measurements: the writer has been seen up to a minute behind its run (#5083).
AHEAD_MISSED_K=3
AHEAD_WAIT_DEFAULT=1800
AHEAD_RECORD_WAIT=300
AHEAD_WAIT_CEILING=3600
# A branch under merge-line/ this Mac has no record of may still be used by a run of the other Mac's
# for its time in line, its deadline and the longest a turn is held, so it is deleted only past all
# three and an hour; a consumed tree whose push to main is never found is kept a day after its merge.
AHEAD_ORPHAN_AGE=$(( LINE + DEADLINE + TURN_HOLD + 3600 ))
AHEAD_RETENTION=86400
ahead_first(){   # ahead_first <key>: 0 the first time a run gives the key, 1 every time after
  case $'\n'"$ahead_said" in *$'\n'"$1"$'\n'*) return 1 ;; esac
  ahead_said="$ahead_said$1"$'\n'; return 0
}
ahead_once(){   # ahead_once <key> <line>: said once a run for each key; 1 when it was said before
  ahead_first "$1" || return 1
  say "$2"; return 0
}
# How many of the owner's runs are stale changes from one look to the next and is no reason of its
# own, so two reasons that differ only in it are one reason, kept and said as first met.
ahead_why_add(){   # ahead_why_add <line value> <whole reason>
  local w="${2//$'\t'/ }"
  w="${w//$'\n'/ }"
  ahead_first "why:$1 ${w% stale-queued=*}" || return 0
  ahead_whys="$ahead_whys$1"$'\t'"$w"$'\n'
}
# The line value of a decline ($1, the reason the tick gave), in ahead_line: declined:<its first
# word>, and an ineligible decline's first clause after it without whose it is (1, 2 or both), as
# merge-ahead.sh names the clause: declined:ineligible:queue, declined:ineligible:missing:queue.applied.
ahead_decline_line(){
  local w c
  read -r w c _ <<<"$1"
  case "$w:$c" in
    ineligible:|ineligible:all=*) ahead_line="declined:$w" ;;
    ineligible:*)
      case "$c" in *:1|*:2|*:both) c="${c%:*}" ;; esac
      ahead_line="declined:ineligible:$c" ;;
    *) ahead_line="declined:$w" ;;
  esac
}
ahead_word(){   # ahead_word <name> <answer>: the value of <name>=, up to the next space
  local w=" $2 "
  [[ "$w" == *" $1="* ]] || return 0
  w="${w#* "$1"=}"; printf '%s' "${w%% *}"
}
ahead_prev_said(){   # $1 = why the tree before was canceled, as <why>:<what>
  local why="${1%%:*}" what="${1#*:}"
  case "$why" in
    outside-move) printf 'main moved to %s, a merge outside the line' "${what:0:7}" ;;
    new-holder) printf 'the turn passed to #%s' "$what" ;;
    new-head-1) printf "the pull request it was built on has a new head, %s" "${what:0:7}" ;;
    new-head-2) printf '#%s has a new head, %s' "$pr" "${what:0:7}" ;;
    *) printf '%s' "$1" ;;
  esac
}
# A reason that holds for the whole run: the line is asked nothing more in it.
ahead_lasting(){
  case "$1" in off-file|brake|brake-tripped|no-switch|switched-off|ahead-off|depth-unbuilt|depth-1|malformed-*|account-not-listed|not-own|undeclared|restarts-spent) return 0 ;; esac
  return 1
}
ahead_key(){ printf '%s %s' "${TURN_HEAD_TICKET:-}" "$(turn_hint_read "${TURN_HEAD_TICKET:-}")"; }
# Whether the wait for the turn should end for a tick: this run is next behind the holder, and the
# holder (or the head it says it has brought up to date) is not the one last ticked for.
ahead_hint_moved(){
  [ -n "$ahead_on" ] && [ -z "$ahead_stop" ] && [ "${TURN_AHEAD:-0}" = 1 ] && [ -n "${TURN_HEAD_TICKET:-}" ] \
    && [ "$(ahead_key)" != "$ahead_tick_key" ]
}
# While this run waits next behind the run holding the turn: at each look at GitHub, and between
# them when the holder or its hint changed. What the tree's test does is said once each.
ahead_maybe_tick(){   # $1 = 1 at a look at GitHub
  local ans verdict why url id prev branch job
  [ -n "$ahead_on" ] && [ -z "$ahead_stop" ] || return 0
  [ "${TURN_AHEAD:-0}" = 1 ] && [ -n "${TURN_HEAD_TICKET:-}" ] && [ -n "${TURN_HEAD_PR:-}" ] || return 0
  [ "$ahead_line" != not-next ] || ahead_line=unhandled
  if [ -z "${1:-}" ] && [ "$(ahead_key)" = "$ahead_tick_key" ]; then return 0; fi
  ahead_tick_key="$(ahead_key)"
  ahead_call tick --repo "$slug" --pr "$pr" --holder-pr "$TURN_HEAD_PR" --ticket "$TURN_TICKET" --pid "$TURN_PID" ${account:+--account "$account"} --now "$(now)" || return 0
  ans="$MAH_ANS"; read -r verdict why _ <<<"$ans"
  url="$(ahead_word url "$ans")"; id="$(ahead_word run "$ans")"; prev="$(ahead_word prev "$ans")"; branch="$(ahead_word branch "$ans")"
  case "$verdict" in
    started|running|passed|failed|canceled)
      mah_ok tick; ahead_ticked=1
      case "$ahead_line" in unhandled|declined:*) ahead_line=attempted ;; esac
      if [ -n "$prev" ] && [ "$prev" != none ]; then
        ahead_why_add "canceled:${prev%%:*}" "prev=$prev"
        ahead_once "prev:$prev" "The ahead test before it was canceled: $(ahead_prev_said "$prev")." || true
      fi
      [ -z "$(ahead_word resent "$ans")" ] || ahead_once "resent:$branch$id" "The merge line's start of $(ahead_word resent "$ans") for #$pr's ahead test was recorded but never started a run, so it was sent again." || true
      case "$verdict" in
        started) ahead_once "started:$branch" "Testing #$pr ahead of its turn, on top of #$TURN_HEAD_PR on top of main: built $branch on GitHub and started its checks there." ;;
        running) ahead_once "running:$id" "#$pr's ahead test on top of #$TURN_HEAD_PR is running: $url." ;;
        passed) ahead_once "passed:$id" "#$pr's ahead test on top of #$TURN_HEAD_PR passed: $url." ;;
        canceled) ahead_once "canceled:$id" "#$pr's ahead test on top of #$TURN_HEAD_PR was canceled: $url." ;;
        failed)
          # Said here and in the issue spool only, never on either pull request (claude-config#4772).
          job="${ans#* job=}"
          if ahead_once "failed:$id" "#$pr's ahead test on top of #$TURN_HEAD_PR failed: $job (the fault may be in either pull request): $url. #$pr keeps its place in line, and its own checks decide."; then
            ahead_spool "The ahead test of $slug#$pr on top of #$TURN_HEAD_PR failed: $job (the fault may be in either pull request), run $url. #$pr kept its place in line and its own checks decide; nothing was said on either pull request."
          fi ;;
      esac ;;
    conflict) mah_ok tick; ahead_line="declined:conflict"; ahead_why_add "$ahead_line" conflict
      ahead_once conflict "#$pr and #$TURN_HEAD_PR cannot be merged together, so #$pr is not tested ahead of its turn on top of it." || true ;;
    wait) mah_ok tick ;;
    # Each distinct reason is said and kept once; the brake's is noted once a run whatever its count.
    off) mah_ok tick; why="${ans#off }"; why="${why% calls=*}"
      ahead_decline_line "$why"; ahead_why_add "$ahead_line" "$why"
      ahead_once "off:${why% stale-queued=*}" "#$pr is not tested ahead of its turn on top of #$TURN_HEAD_PR (the merge line's reason: $why)." || true
      case "$why" in
        brake-unreadable*|brake-unpriced*)
          ! ahead_first "spool:${why%% *}" \
            || ahead_spool "The merge line in $slug did not test #$pr ahead of its turn: its spending brake could not count what the line has spent ($why), so no ahead test starts until it can." ;;
      esac
      ! ahead_lasting "${why%% *}" || ahead_stop=1 ;;
    unreadable) mah_ok tick
      ahead_once "unreadable:$why" "The merge line could not read what it needs to test #$pr ahead of its turn (${ans% calls=*}), so it asks again at the next look." || true ;;
    *) ahead_unread tick ;;
  esac
  return 0
}
# The bound on the wait for a test still running, from at-turn's took: sets ahead_bound, in seconds
# from the run's start, and ahead_basis, what it rests on, as said.
ahead_bound_of(){   # $1 = took
  local ck; num_or_get "${checks_took:-}" ""; ck="$num_r"
  case "$1" in
    ''|*[!0-9]*)
      if [ "$1" = none ]; then ahead_basis="no ahead run has passed in $slug yet"; else ahead_basis="$slug's recent ahead runs could not be read"; fi
      if [ -n "$ck" ]; then
        ahead_bound=$(( ck + AHEAD_RECORD_WAIT ))
        ahead_basis="$ahead_basis, so the longest of its recent check runs, $(dur "$ck"), and $(dur "$AHEAD_RECORD_WAIT") more for its reuse record"
      else
        ahead_bound="$AHEAD_WAIT_DEFAULT"
        ahead_basis="$ahead_basis, and its check runs were not measured either, so $(dur "$AHEAD_WAIT_DEFAULT")"
      fi ;;
    *) ahead_bound=$(( $1 + AHEAD_RECORD_WAIT ))
      ahead_basis="the longest of $slug's recent ahead runs took $(dur "$1"), and $(dur "$AHEAD_RECORD_WAIT") more for its reuse record" ;;
  esac
  [ "$ahead_bound" -le "$AHEAD_WAIT_CEILING" ] && return 0
  ahead_bound="$AHEAD_WAIT_CEILING"; ahead_basis="$ahead_basis, held to the ceiling of $(dur "$AHEAD_WAIT_CEILING")"
}
# A passed test: updated once its tree's reuse record is stored, since an update before then has its
# own run test every job again. 0 while it waits, so the caller looks again; 1 when the run goes on.
ahead_record_wait(){   # $1 = run, $2 = url, $3 = record, $4 = tree
  local name="green-tree-${4:0:7}" waited
  case "$3" in
    yes) ahead_at=passed
      say "#$pr's ahead test passed for the tree its update will make, and that tree's reuse record is stored, so it is updated now and its own run can stand on that one."
      return 1 ;;
    no) ;;
    *) ahead_at=passed
      say "#$pr's ahead test passed for the tree its update will make, but whether that tree's reuse record is stored could not be read, so it is updated now without waiting for it."
      return 1 ;;
  esac
  [ -n "$ahead_rec_from" ] || { now_get; ahead_rec_from="$now_r"; }
  now_get; now_v="$now_r"; waited=$(( now_v - ahead_rec_from ))
  if [ "$waited" -ge "$AHEAD_RECORD_WAIT" ]; then
    ahead_at=passed
    say "#$pr's ahead test passed, but the reuse record of the tree its update will make ($name) was still not stored after $(dur "$waited"), so it is updated now, and its own run may run every job again."
    return 1
  fi
  ahead_at=record
  out_of_time "is waiting for its ahead test's reuse record"
  wait_a_look "record:$1" "Head ${head:0:7}: its ahead test passed ($2); waiting up to $(dur "$AHEAD_RECORD_WAIT") for the reuse record of the tree its update will make ($name), since its own run can stand on the test only once that record is stored." "" " $(dur $(( AHEAD_RECORD_WAIT - waited ))) of that is left."
  return 0
}
# Once this run holds the turn, for a tree the line built for it: how its test stands. 0 when it
# waited on a test still running or on its reuse record, so the caller looks again; 1 when the run
# goes on.
ahead_at_turn(){
  local ans verdict why url id el whole
  [ -n "$ahead_on" ] && [ -n "$ahead_ticked" ] || return 1
  case "$ahead_at" in ''|running|record) ;; *) return 1 ;; esac
  ahead_call at-turn --repo "$slug" --pr "$pr" --now "$(now)" || { ahead_at=fault; return 1; }
  ans="$MAH_ANS"; read -r verdict why _ <<<"$ans"
  url="$(ahead_word url "$ans")"; id="$(ahead_word run "$ans")"
  case "$verdict" in
    passed) mah_ok at-turn; ahead_at_tip="$(ahead_word sha "$ans")"
      ahead_record_wait "$id" "$url" "$(ahead_word record "$ans")" "$(ahead_word tree "$ans")" && return 0 ;;
    running) mah_ok at-turn
      el="$(num_or "$(ahead_word elapsed "$ans")" 0)"
      ahead_bound_of "$(ahead_word took "$ans")"
      if [ "$el" -ge "$ahead_bound" ]; then
        ahead_at=gave-up
        say "#$pr's ahead test has run for $(dur "$el"), past the $(dur "$ahead_bound") it is waited on for ($ahead_basis), so it is updated without waiting on it."
        return 1
      fi
      ahead_at=running
      out_of_time "is waiting for its ahead test to finish"
      wait_a_look "ahead:$id" "Head ${head:0:7}: waiting up to $(dur "$ahead_bound") from its start for its ahead test ($url) to finish and its reuse record to be stored ($ahead_basis), since its own run after the update can then stand on it." grows " $(dur $(( ahead_bound - el ))) of that is left."
      return 0 ;;
    failed) mah_ok at-turn; ahead_at=failed
      say "#$pr's ahead test failed: ${ans#* job=} (the fault may be in either pull request). It is updated as usual, and its own checks decide." ;;
    canceled) mah_ok at-turn; ahead_at=canceled; ahead_line="canceled:$why"; whole="${ans#canceled }"; ahead_why_add "$ahead_line" "${whole% calls=*}"
      case "$why" in
        outside-move) say "#$pr's ahead test was canceled: main moved to $(ahead_word sha "$ans" | cut -c 1-7), a merge outside the line." ;;
        holder-not-merged) say "#$pr's ahead test was canceled: the pull request it was built on stopped without merging, so main is still at $(ahead_word sha "$ans" | cut -c 1-7)." ;;
        new-head-2) say "#$pr's ahead test was canceled: #$pr has a new head, $(ahead_word sha "$ans" | cut -c 1-7)." ;;
        run-canceled) say "#$pr's ahead test was canceled: its run was canceled." ;;
        *) say "#$pr's ahead test was canceled: it never started a run." ;;
      esac ;;
    none) mah_ok at-turn; ahead_at=none ;;
    unreadable) mah_ok at-turn; ahead_at=unreadable
      say "The merge line could not read how #$pr's ahead test stands (${ans% calls=*}), so it is updated without it." ;;
    *) ahead_unread at-turn; ahead_at=fault ;;
  esac
  return 1
}
# Whether the update may skip waiting for main to be still: only for the main tip the passed test
# was measured on, never for a later move in the same run.
ahead_skips_settle(){ [ "$ahead_at" = passed ] && [ -n "$ahead_at_tip" ] && [ "$ahead_at_tip" = "$base_tip" ]; }
# What a head's checks showed of the repository's reuse switch ($1 = off or on). That it is off is
# said by the first run to read it there, which makes the mark, and a run that stood on an earlier
# one removes the mark (lib/merge-ahead-call.sh's mah_reuse).
ahead_reuse_seen(){
  local once=" This is said once for $slug on this Mac."
  MAH_REUSE_FIRST=""
  if declare -F mah_reuse >/dev/null; then mah_reuse "$(now)" "$1"
  elif [ "$1" = off ]; then MAH_REUSE_FIRST=1; once=""; fi
  [ -n "$MAH_REUSE_FIRST" ] || return 0
  say "Reuse is switched off in $slug's CI, so the merge line's ahead tests cannot save CI time there until reuse is switched on.$once"
}
# Once every run of the head after the update has finished: whether they stood on the ahead test, and
# what the line spent. A predicted hit that ran in full writes the breaker at once, unless the
# repository's reuse is switched off and the run named the ahead test as the one it would have stood
# on (observed-match, claude-config#5126), which is said and recorded and writes nothing.
ahead_after_update(){
  local ans verdict id net
  [ -n "$ahead_on" ] && [ -n "$ahead_ticked" ] && [ "$ahead_after_for" != "$head" ] || return 0
  case "$ahead_at" in passed|running|gave-up|failed|unreadable) ;; *) return 0 ;; esac
  ahead_call after-update --repo "$slug" --pr "$pr" --head "$head" --now "$(now)" || return 0
  ans="$MAH_ANS"; read -r verdict _ <<<"$ans"
  id="$(ahead_word run "$ans")"; net="$(ahead_word net "$ans")"
  case "$net" in ''|*[!0-9.]*) net="not measured" ;; *) net="$net Linux minutes" ;; esac
  case "$verdict" in
    waiting) mah_ok after-update; return 0 ;;
    # A read it could not make is an answer, never a fault: asked again at the next look.
    unreadable) mah_ok after-update
      if [ "$(printf '%s' "$ans" | cut -d ' ' -f 2)" = allowance-floor ]; then
        ahead_once "floor:after:$head" "The merge line did not read whether #$pr's own run stood on its ahead test: the GitHub allowance is under the floor kept for merges." || true
      else
        ahead_once "unreadable:after:$head" "The merge line could not read whether #$pr's own run stood on its ahead test (${ans% calls=*}), so it asks again at the next look." || true
      fi
      return 0 ;;
    none) mah_ok after-update; ahead_after_for="$head"; return 0 ;;
    hit|observed-match|miss-tree|reused-other|full-despite-match|wasted-*) mah_ok after-update; ahead_after_for="$head"; ahead_line="$verdict" ;;
    *) ahead_unread after-update; return 0 ;;
  esac
  case "$verdict" in
    hit) say "#$pr's own run stood on its ahead test (run $id); the line's net spend on it: $net." ;;
    observed-match) say "#$pr's ahead test passed the same tree, and its own run would have stood on it with reuse on; reuse is off in $slug, so every check ran." ;;
    miss-tree) say "#$pr's own run tested another tree than its ahead test did (run $id), so the ahead test saved nothing; its net spend: $net." ;;
    reused-other) say "#$pr's own run stood on a run other than its ahead test (run $id); the ahead test's net spend: $net." ;;
    wasted-*) say "#$pr's ahead test (run $id) saved nothing (${verdict#wasted-}); its net spend: $net." ;;
    full-despite-match)
      mah_trip "$(now)" "full-despite-match on #$pr (run $id)"
      ahead_on=""; ahead_breaker=1
      if [ -n "$MAH_TRIPPED" ]; then
        say "#$pr's own run ran in full though its ahead test had passed the same tree, so the merge line is off for $slug on this Mac until $(ahead_et "$MAH_UNTIL"). $(ahead_off_until)"
        ahead_spool "merge-when-ready.sh turned the merge line off for $slug on this Mac until $(ahead_et "$MAH_UNTIL"): #$pr's own run (run $id) ran in full though its ahead test had passed the same tree, so the line spent its ahead runs for nothing there. Merges go on as they did without the line. Once the cause is fixed, remove $MAH_DIR/breaker to end it sooner."
      else
        say "#$pr's own run ran in full though its ahead test had passed the same tree; the merge line's breaker for $slug already stands."
      fi ;;
  esac
  case "$verdict" in hit|reused-other) ahead_reuse_seen on ;; esac
  if [ "$verdict" = observed-match ] || [ "$(ahead_word reuse "$ans")" = off ]; then ahead_reuse_seen off; fi
}
# What the sweep at the start of the run did, said only when it deleted, canceled or could not read.
ahead_swept(){   # $1 = its answer
  local d c k o u x gone said
  d="$(num_or "$(ahead_word deleted "$1")" 0)"; c="$(num_or "$(ahead_word canceled "$1")" 0)"
  k="$(num_or "$(ahead_word kept "$1")" 0)"; o="$(num_or "$(ahead_word orphans "$1")" 0)"; u="$(num_or "$(ahead_word unread "$1")" 0)"
  gone=$(( d + o ))
  if [ $(( gone + c )) -gt 0 ]; then
    said="The merge line's sweep in $slug deleted $gone $([ "$gone" -eq 1 ] && echo branch || echo branches) under merge-line/ and canceled $c $([ "$c" -eq 1 ] && echo run || echo runs) left behind"
    [ "$k" -eq 0 ] || said="$said; $k kept for a run that may still read it"
    say "$said."
  fi
  x="$(num_or "$(ahead_word uncanceled "$1")" 0)"
  if [ "$x" -gt 0 ]; then
    said="The merge line's sweep in $slug could not cancel $x $([ "$x" -eq 1 ] && echo "run under merge-line/, so it may still be running and its branch was" || echo "runs under merge-line/, so they may still be running and their branches were") left for the next sweep."
    say "$said"; ahead_spool "$said"
  fi
  if [ "$u" -eq 1 ]; then say "The merge line's sweep in $slug could not read 1 branch or run under merge-line/, so it was left in place."
  elif [ "$u" -gt 1 ]; then say "The merge line's sweep in $slug could not read $u branches or runs under merge-line/, so they were left in place."; fi
}
# THE MISSED RUN DETECTOR, after the sweep (lib/merge-ahead-call.sh's mah_missed).
ahead_missed(){
  local said
  if ! declare -F mah_missed >/dev/null; then
    said="The merge line's missed run detector could not run in $slug ($MWR_LIB/merge-ahead-call.sh defines no mah_missed), so whether the line missed merges it should have tested ahead is not known."
    say "$said"; ahead_spool "merge-when-ready.sh: $said"; return 0
  fi
  if ! mah_missed "${MWR_TIMINGS_DIR:-$HOME/.claude/state/merge-timings}/${slug%%/*}/${slug#*/}.jsonl" "$AHEAD_MISSED_K"; then
    said="The merge line's missed run detector could not read this Mac's merge ledger for $slug, so whether the line missed merges it should have tested ahead is not known."
    say "$said"; ahead_spool "merge-when-ready.sh: $said"; return 0
  fi
  [ "$(num_or "$MAH_MISSED" 0)" -ge "$AHEAD_MISSED_K" ] || return 0
  say "The merge line did not test ahead the last $MAH_MISSED merges this Mac made in $slug that it should have ($MAH_TALLY)."
  [ -z "$MAH_MISS_NOTE" ] || ahead_spool "merge-when-ready.sh: the merge line did not test ahead the last $MAH_MISSED merges this Mac made in $slug that it should have (every merge by what the line did: $MAH_TALLY). Each was next behind a run holding the turn with the line switched on and had no answer from it, or left no timing record. The merges are unaffected; the line's tick (lib/merge-ahead.sh) is where to look."
}

# A DRAFT IS MARKED READY AT ITS TURN (claude-config#5018, phase 3), here for the size reason above.
# In a repository that opens its pull requests as drafts (.claude/drafts-until-turn.json on its
# default branch, judged by lib/drafts_until_turn.py, the one reading the opening step and the old
# pull request sorter ask too), a draft's suites skip, so nothing has tested it on GitHub before its
# turn. merge-when-ready.sh calls this holding the turn and up to date with its base, so the run that
# marking it ready starts tests the tree that merges, and no update after it cancels that run.
# Anywhere else a draft still means held, and it goes on to the stop it always met. The switch is
# read once a run, and only for a draft. Returns 0 to go on as before, 1 to look again.
DUT_LIB="$MWR_LIB/drafts_until_turn.py"
DUT_FILE=".claude/drafts-until-turn.json"
dut_verdict=""; dut_fails=0; dut_why=""; ready_for=""; ready_at=0
# dut_read <what the stop says first, as "#7 is a draft">: sets dut_verdict to on or off, once a run. Returns 1
# to look again (dut_why says why): paused for the rate limit, or a read that failed, tried again as the
# shared turn's own reads are (MWR_SHARED_TURN_TRIES), since phase 4 reads it at every run's turn. A
# switch still unread after those tries, or one that says neither on nor off, stops the run.
dut_read(){
  local out err ef rc ans
  [ -z "$dut_verdict" ] || return 0
  # The file is judged from gh's standard output alone: gh can print a notice on its error output
  # after a clean read. Its error output is read only when the read failed.
  ef="$(mktemp "${TMPDIR:-/tmp}/mwr-dut.XXXXXX" 2>/dev/null)" || ef=""
  [ -n "$ef" ] || stop 1 "Stopped: $1, and whether $slug opens its pull requests as drafts that are marked ready at their turn could not be read: no file could be made for gh's error output. Nothing was merged; run the same command again."
  out="$(gh_as api "repos/$slug/contents/$DUT_FILE" -H "Accept: application/vnd.github.raw" 2>"$ef")"; rc=$?
  err="$(cat "$ef" 2>/dev/null)"; rm -f "$ef"
  [ "$rc" -eq 0 ] || out="$out${out:+$'\n'}$err"
  if [ "$rc" -ne 0 ] && ghp_rate_limited "$out"; then dut_why="paused for GitHub's rate limit"; rate_pause "whether $slug opens its pull requests as drafts" "$out"; return 1; fi
  ans="$(printf '%s' "$out" | python3 "$DUT_LIB" judge --rc "$rc" 2>&1)"
  case "$ans" in
    on) dut_verdict=on ;;
    off|"off "*) dut_verdict=off ;;
    "broken "*) stop 1 "Stopped: $1, and $slug's drafts switch ($DUT_FILE on its default branch) says neither on nor off: ${ans#broken }. Nothing was merged; fix the file on $slug's default branch, then run the same command again." ;;
    *)
      dut_fails=$(( dut_fails + 1 ))
      if [ "$dut_fails" -lt "${SH_TRIES:-3}" ]; then
        dut_why="its last read failed"
        say "Whether $slug opens its pull requests as drafts that are marked ready at their turn ($DUT_FILE on its default branch) could not be read (try $dut_fails of ${SH_TRIES:-3}): ${ans#unread }. It is read again at the next look."
        return 1
      fi
      stop 1 "Stopped: $1, and whether $slug opens its pull requests as drafts that are marked ready at their turn ($DUT_FILE on its default branch) could not be read: ${ans#unread }. Nothing was merged; run the same command again." ;;
  esac
}
# A base pull request held only by being a draft (wait_for_base names a conflict or a failed check
# first) is held only where a draft means held: where drafts wait for their turn it merges at its
# own, so the pull request stacked on it waits for it. Returns 1 to look again.
base_draft_held(){
  dut_read "#$base_pr, the pull request for $base, is a draft" || return 1
  [ "$dut_verdict" != on ] || base_pr_held=""
}
draft_ready(){
  local out h="${head:0:7}"
  dut_read "#$pr is a draft" || return 1
  [ "$dut_verdict" = on ] || return 0
  # A run going on with no turn never reaches this draft's turn, so it is not marked ready.
  [ "$turn_state" != off ] \
    || stop 1 "Stopped: #$pr is a draft in $slug, whose drafts are marked ready only at their turn to merge, and this run could not take a turn ($TURN_ERR), so it was not marked ready. Nothing was merged; run the same command again."
  if [ "$ready_for" = "$head" ]; then
    now_get
    [ $(( now_r - ready_at )) -lt "$LAG_WAIT" ] \
      || stop 1 "Stopped: #$pr was marked ready for review at its turn $(mins "$LAG_WAIT") ago, and GitHub still shows it as a draft on head $h, so the run that tests it may never start. Nothing was merged; look at it on GitHub, then run the same command again."
    out_of_time "was marked ready for review, waiting for GitHub to show it"
    wait_a_look "ready:$head" "Head $h: marked ready for review at its turn; waiting up to $(mins "$LAG_WAIT") for GitHub to show it as ready."
    return 1
  fi
  if ! out="$(gh_as pr ready "$pr" --repo "$slug" 2>&1)"; then
    if ghp_rate_limited "$out"; then rate_pause "marking #$pr ready for review" "$out"; return 1; fi
    stop 1 "Stopped: GitHub refused to mark #$pr ready for review at its turn: ${out:0:300}. It is still a draft, so no run has tested head $h on GitHub. Nothing was merged."
  fi
  ready_for="$head"; now_get; ready_at="$now_r"
  say "#$pr is a draft in $slug, which opens its pull requests as drafts that wait for their turn, so it was marked ready for review now, at its turn and up to date with $base: the run that tests head $h starts now. Waiting for its checks and lessons review."
  rest "$POLL"
  return 1
}
