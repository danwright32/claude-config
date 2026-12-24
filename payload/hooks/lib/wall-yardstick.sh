#!/usr/bin/env bash
#
# wall-yardstick.sh: the one way a shell suite judges how long its subject took (claude-config#5677).
# Sourced, never executed. The measuring is lib/wall_yardstick.py's; read it for why and how.
#
#   wall_begin <name>              before the subject: the yardstick, then the clock
#   wall_within <ceiling> [fault]  after it: 0 when the subject took no more than <ceiling> seconds
#                                  at a quiet Mac's speed, scaled by this run's yardstick; 1 when
#                                  more. Where the scaled ceiling reaches <fault>, the seconds the
#                                  fault it guards takes, it says SUITE-PART-UNMEASURED on stderr
#                                  and returns 0, since the run cannot tell the two apart.
#   wall_at_least <seconds>        0 when at least that long has passed since wall_begin
#
# Each sets WALL_TOOK, and wall_within sets WALL_SAID, a sentence for a failure line.

_WY_LIB="${BASH_SOURCE[0]%/*}"; [ "$_WY_LIB" != "${BASH_SOURCE[0]}" ] || _WY_LIB=.
WALL_T0=""; WALL_U0=""; WALL_NAME=""; WALL_TOOK=""; WALL_SAID=""

wall_begin(){
  local got
  WALL_NAME="${1:-}"
  got="$(python3 "$_WY_LIB/wall_yardstick.py" begin "$WALL_NAME")" || got=""
  WALL_T0="${got%% *}"; WALL_U0="${got#* }"
  case "$WALL_T0" in ''|*[!0-9.]*) WALL_T0=""; WALL_U0="" ;; esac
}

wall_within(){
  local got rc verdict rest bound factor
  if [ -z "$WALL_T0" ]; then
    WALL_TOOK=""; WALL_SAID="no wall_begin reading to judge from, so how long it took is not known"
    return 1
  fi
  got="$(WALL_YARDSTICK_NAME="$WALL_NAME" python3 "$_WY_LIB/wall_yardstick.py" within "$WALL_T0" "$WALL_U0" "$@")"; rc=$?
  verdict="${got%% *}"; rest="${got#* }"
  WALL_TOOK="${rest%% *}"; rest="${rest#* }"; bound="${rest%% *}"; factor="${rest#* }"
  WALL_SAID="took ${WALL_TOOK} s against a ceiling of ${bound} s (${1} s on a quiet Mac, times ${factor} for this run's yardstick)"
  case "$rc:$verdict" in
    0:within) return 0 ;;
    3:unmeasured)
      printf 'SUITE-PART-UNMEASURED %s: %s, which reaches the %s s the fault it guards takes, so this run cannot tell the two apart (claude-config#5677)\n' \
        "${WALL_NAME:-a timed row}" "$WALL_SAID" "${2:-}" >&2
      return 0 ;;
    1:over) return 1 ;;
  esac
  WALL_SAID="the yardstick could not judge it (exit $rc, said '$got')"
  return 1
}

wall_at_least(){
  local got rc
  if [ -z "$WALL_T0" ]; then WALL_TOOK=""; return 1; fi
  got="$(python3 "$_WY_LIB/wall_yardstick.py" atleast "$WALL_T0" "$1")"; rc=$?
  WALL_TOOK="$got"
  return "$rc"
}
