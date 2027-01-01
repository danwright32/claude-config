#!/usr/bin/env bash

FULL_RUN_SLOT_HELD=""
FULL_RUN_SLOT_ERR=""
FULL_RUN_SLOT_WHY="Whole runs take turns so parallel builders do not compete for the Mac (claude-config#2012); a run naming directories that hold under half the suites or only one or two, a single suite and SECTION_ONLY never wait."
FULL_RUN_SLOT_WAITED=0
full_run_slot_say(){ echo "run-all-tests: $1"; }

full_run_slot_dir(){ printf '%s' "${HOOK_TESTS_SLOT_DIR:-${CLAUDE_HOME:-$HOME/.claude}/state/full-run-slot}"; }

# Reads the clock into FULL_RUN_SLOT_T, without a subshell so a failure's reason survives. An injected
# clock printing anything but a whole number returns 1 with FULL_RUN_SLOT_ERR (claude-config#2828),
# never answered from the real clock: a wait started on one clock and judged on the other looks
# decades long, so the run was refused, or the holder passed over, for a reason that had nothing to
# do with the bad read (the class of #2778). Without HOOK_TESTS_SLOT_NOW this is the real clock.
FULL_RUN_SLOT_T=""
full_run_slot_clock(){
  local t
  FULL_RUN_SLOT_T=""
  if [ -n "${HOOK_TESTS_SLOT_NOW:-}" ]; then
    t="$(${HOOK_TESTS_SLOT_NOW} 2>/dev/null)"
    case "$t" in
      ''|*[!0-9]*)
        FULL_RUN_SLOT_ERR="HOOK_TESTS_SLOT_NOW (${HOOK_TESTS_SLOT_NOW}) printed '$(printf '%s' "$t" | tr '\n\t' '  ' | cut -c1-80)', not a whole number of seconds"
        return 1 ;;
    esac
    FULL_RUN_SLOT_T="$t"; return 0
  fi
  FULL_RUN_SLOT_T="$(date +%s)"
}
# Says the clock refusal, gives back any place taken, and returns the refusal's status.
full_run_slot_clock_refused(){
  full_run_slot_say "REFUSED: $FULL_RUN_SLOT_ERR, so this run stopped rather than judge its wait for this Mac's full suite slot by any other clock. Nothing was run (claude-config#2828)."
  full_run_slot_release
  return 1
}

full_run_slot_settings(){
  local v isset val
  FULL_RUN_SLOT_ERR=""
  for v in HOOK_TESTS_SLOT_STILL HOOK_TESTS_SLOT_WAIT HOOK_TESTS_SLOT_HOLD HOOK_TESTS_SLOT_SAY_EVERY; do
    # Read by indirection, never eval: an eval can bind any name, so the Slack drafts gate stopped
    # following a script's variables past it (claude-config#2465).
    isset="${!v+set}"; val="${!v-}"
    [ -n "$isset" ] || continue
    case "$val" in
      ''|*[!0-9]*) FULL_RUN_SLOT_ERR="$v='$val' is not a whole number of seconds"; return 1 ;;
    esac
  done
  case "${HOOK_TESTS_SLOT_POLL:-2}" in
    ''|*[!0-9.]*|*.*.*|.) FULL_RUN_SLOT_ERR="HOOK_TESTS_SLOT_POLL='${HOOK_TESTS_SLOT_POLL:-}' is not a number of seconds"; return 1 ;;
  esac
  return 0
}

# Is pid $1 this process or one of its ancestors? Walked through ps, a few hundred levels at most.
full_run_slot_is_ancestor(){
  local p="$$" d=0
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  while [ -n "$p" ] && [ "$p" != 0 ] && [ "$d" -lt 200 ]; do
    [ "$p" = "$1" ] && return 0
    [ "$p" = 1 ] && return 1
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    d=$((d + 1))
  done
  return 1
}

full_run_slot_ancestor_holds(){
  local n f
  for n in $(turn_tickets); do
    f="$TURN_REPO_DIR/$n"
    [ -s "$f" ] || continue
    full_run_slot_is_ancestor "$(turn_field "$f" pid)" \
      && turn_alive "$(turn_field "$f" pid)" "$(turn_field "$f" start)" "$(turn_field "$f" startc)" && return 0
  done
  return 1
}

full_run_slot_take(){
  local label wait still hold say poll sleep_cmd t0 t elapsed last_say=0 last_head="" hpid hlabel ahead msg retold=""
  local moved_at prev_head="" prev_ahead="" bounds stands said
  label="$(printf '%s' "${1:-?}" | tr '\n\t' '  ')"
  TURN_LIMIT="${2:-}"; FULL_RUN_SLOT_WAITED=0
  wait="${HOOK_TESTS_SLOT_WAIT:-}"; still="${HOOK_TESTS_SLOT_STILL:-3600}"; hold="${HOOK_TESTS_SLOT_HOLD:-2700}"
  say="${HOOK_TESTS_SLOT_SAY_EVERY:-60}"; poll="${HOOK_TESTS_SLOT_POLL:-2}"
  sleep_cmd="${HOOK_TESTS_SLOT_SLEEP:-sleep}"
  TURN_PID="$$"; TURN_PID_START=""; TURN_TICKET=""
  MWR_TURN_DIR="$(full_run_slot_dir)" turn_open "full-run"
  if full_run_slot_ancestor_holds; then
    return 0
  fi
  full_run_slot_clock || { full_run_slot_clock_refused; return; }
  t0="$FULL_RUN_SLOT_T"
  if ! turn_join "$label" "$t0"; then
    full_run_slot_say "could not take a place in this Mac's full suite slot ($TURN_ERR), so this run goes ahead without queueing and may compete with other full runs on this Mac (claude-config#2012)."
    return 0
  fi
  FULL_RUN_SLOT_HELD=1
  t="$t0"; moved_at="$t0"
  while :; do
    elapsed=$(( t - t0 )); FULL_RUN_SLOT_WAITED="$elapsed"
    turn_look "$t" "$hold"
    if [ -n "$TURN_SAID" ]; then
      while IFS= read -r said; do full_run_slot_say "$said"; done <<<"$(printf '%s\n' "$TURN_SAID" | sed \
        -e "s/^#\(.*\)'s place in line was passed over: its run/the full run in \1 was passed over in this Mac's full suite slot: its run/" \
        -e "s/^#\(.*\)'s turn ran out after \(.*\), past the \(.*\) any one pull request may hold it, so it passed to the next in line\./the full run in \1 had held this Mac's full suite slot for \2, past the \3 any one full run may hold it (HOOK_TESTS_SLOT_HOLD), so it passed to the next in line, though that run may still be going./" \
        -e "s/^#\(.*\)'s turn ran out after \(.*\), past the \(.*\) its own ticket gives it, so it passed to the next in line\./the full run in \1 had held this Mac's full suite slot for \2, past the \3 its own ticket gives it, so it passed to the next in line, though that run may still be going./")"
    fi
    if [ -n "$TURN_GONE" ]; then
      # Another run removed this run's ticket while it waited (it judged the run gone). A run here
      # has never held the slot, since one that does returns at once, so it takes the same number
      # back and keeps the order it arrived in (claude-config#2828); joining at the back put every
      # run that arrived after it ahead of it. Said once, however often it happens.
      if turn_retake "$label" "$t0"; then
        [ -n "$retold" ] || full_run_slot_say "another run removed this run's place in this Mac's full suite slot while it waited, so it took the same place back and keeps the order it arrived in (claude-config#2828)."
        retold=1
      else
        full_run_slot_say "another run removed this run's place in this Mac's full suite slot while it waited, and it could not take that place back ($TURN_ERR), so it joins again at the back of the line (claude-config#2828)."
        TURN_TICKET=""
        if ! turn_join "$label" "$t"; then
          FULL_RUN_SLOT_HELD=""
          full_run_slot_say "lost this run's place in this Mac's full suite slot and could not join again ($TURN_ERR), so it goes ahead without queueing (claude-config#2012)."
          return 0
        fi
      fi
      full_run_slot_clock || { full_run_slot_clock_refused; return; }
      t="$FULL_RUN_SLOT_T"; continue
    fi
    if [ "$TURN_MINE" = 1 ]; then
      [ -z "$last_head" ] || full_run_slot_say "took this Mac's full suite slot after waiting $(turn_dur "$elapsed")."
      return 0
    fi
    # The line moved: the run holding the slot changed, or fewer runs are ahead of this one (one
    # finished, left or was passed over). A run joining behind is not movement (#2835). Judged by
    # the queue's own turn_line_moved, the same answer the merge helper's time in line uses.
    if turn_line_moved "$prev_head" "$prev_ahead"; then
      moved_at="$t"
    fi
    prev_head="$TURN_HEAD_TICKET"; prev_ahead="$TURN_AHEAD"
    hpid="$(turn_field "$TURN_REPO_DIR/$TURN_HEAD_TICKET" pid)"
    hlabel="${TURN_HEAD_PR:-?}"
    ahead=$(( TURN_AHEAD - 1 ))
    msg="pid ${hpid:-?}, a full run in $hlabel, has held it for $(turn_dur $(( t - ${TURN_HEAD_SINCE:-$t} )))"
    if [ "$ahead" -eq 1 ]; then msg="$msg, and 1 other run is waiting ahead of this one"
    elif [ "$ahead" -gt 1 ]; then msg="$msg, and $ahead other runs are waiting ahead of this one"; fi
    if [ -n "$wait" ] && [ "$elapsed" -ge "$wait" ]; then
      full_run_slot_say "REFUSED: waited $(turn_dur "$elapsed") for this Mac's full suite slot, the most HOOK_TESTS_SLOT_WAIT allows, and $msg. Nothing was run. Run it again once that run ends, or run the one suite you need directly (bash <its path>), which never waits for the slot (claude-config#2012)."
      full_run_slot_release
      return 75
    fi
    stands="$still"
    if [ -z "${HOOK_TESTS_SLOT_STILL:-}" ] && [ -n "$TURN_HEAD_LIMIT" ] && [ $(( TURN_HEAD_LIMIT + 900 )) -gt "$stands" ]; then
      stands=$(( TURN_HEAD_LIMIT + 900 ))
    fi
    if [ $(( t - moved_at )) -ge "$stands" ]; then
      full_run_slot_say "REFUSED: waited $(turn_dur "$elapsed") for this Mac's full suite slot, and the line stood still for the last $(turn_dur $(( t - moved_at ))), the most HOOK_TESTS_SLOT_STILL allows, with no run ahead of this one finishing or leaving: $msg. Nothing was run. Run it again once that run ends, or run the one suite you need directly (bash <its path>), which never waits for the slot (claude-config#2835)."
      full_run_slot_release
      return 75
    fi
    if [ "$TURN_HEAD_TICKET" != "$last_head" ]; then
      bounds="this run refuses once the line stands still for $(turn_dur "$stands"), with no run ahead of it finishing or leaving"
      [ -z "$wait" ] || bounds="$bounds, or once it has waited $(turn_dur "$wait") in all"
      full_run_slot_say "waiting for this Mac's full suite slot: $msg. $FULL_RUN_SLOT_WHY It waits as long as the line keeps moving: $bounds."
      last_head="$TURN_HEAD_TICKET"; last_say="$elapsed"
    elif [ $(( elapsed - last_say )) -ge "$say" ]; then
      full_run_slot_say "still waiting for this Mac's full suite slot, $(turn_dur "$elapsed") so far: $msg."
      last_say="$elapsed"
    fi
    "$sleep_cmd" "$poll"
    full_run_slot_clock || { full_run_slot_clock_refused; return; }
    t="$FULL_RUN_SLOT_T"
  done
}

full_run_slot_release(){
  [ -n "$FULL_RUN_SLOT_HELD" ] || return 0
  turn_leave
  FULL_RUN_SLOT_HELD=""
  return 0
}

full_run_slot_line(){
  MWR_TURN_DIR="$(full_run_slot_dir)" turn_open "full-run"
  turn_line
}
