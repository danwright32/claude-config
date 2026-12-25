#!/usr/bin/env bash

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
  _wall_judge within "${1:-}" "${2:-}" "$@"
}

wall_within_reference(){
  _wall_judge within-reference "${2:-}" "${3:-}" "$@"
}

_wall_judge(){
  local mode="$1" ceiling="$2" fault="$3" got rc verdict rest bound factor
  shift 3
  if [ -z "$WALL_T0" ]; then
    WALL_TOOK=""; WALL_SAID="no wall_begin reading to judge from, so how long it took is not known"
    return 1
  fi
  got="$(WALL_YARDSTICK_NAME="$WALL_NAME" python3 "$_WY_LIB/wall_yardstick.py" "$mode" "$WALL_T0" "$WALL_U0" "$@")"; rc=$?
  verdict="${got%% *}"; rest="${got#* }"
  WALL_TOOK="${rest%% *}"; rest="${rest#* }"; bound="${rest%% *}"; factor="${rest#* }"
  if [ "$mode" = within ]; then
    WALL_SAID="took ${WALL_TOOK} s against a ceiling of ${bound} s (${ceiling} s on a quiet Mac, times ${factor} for this run's yardstick)"
  else
    WALL_SAID="took ${WALL_TOOK} s against a ceiling of ${bound} s (the same subject timed in this run, ${1} s, plus ${ceiling} s)"
  fi
  case "$rc:$verdict" in
    0:within) return 0 ;;
    3:unmeasured)
      printf 'SUITE-PART-UNMEASURED %s: %s, which reaches the %s s the fault it guards takes, so this run cannot tell the two apart (claude-config#5677)\n' \
        "${WALL_NAME:-a timed row}" "$WALL_SAID" "$fault" >&2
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

wall_deadline(){
  local got rc
  got="$(python3 "$_WY_LIB/wall_yardstick.py" deadline "$1" ${2:+"$2"})"; rc=$?
  case "$rc:$got" in
    0:|3:|0:*[!0-9]*|3:*[!0-9]*) ;;
    0:*) printf '%s\n' "$got"; return 0 ;;
    3:*)
      printf 'SUITE-PART-UNMEASURED %s: a kill at %s s (%s s on a quiet Mac, scaled by this run'"'"'s yardstick) reaches the %s s the fault it guards takes, so this run cannot catch it (claude-config#5677)\n' \
        "${3:-${WALL_NAME:-a deadline kill}}" "$got" "$1" "$2" >&2
      printf '%s\n' "$got"; return 0 ;;
  esac
  echo "wall_deadline: the yardstick could not scale $1 s (exit $rc, said '$got'), so the kill comes at $1 s unscaled" >&2
  printf '%s\n' "$1"
}

wall_scaled(){
  local got rc from="$WALL_U0"
  if [ -z "$from" ]; then
    echo "wall_scaled: no wall_begin reading to scale $1 s from, so it is scaled by a reading taken now" >&2
    from=now
  fi
  got="$(python3 "$_WY_LIB/wall_yardstick.py" scaled "$from" "$1" ${2:+"$2"})"; rc=$?
  case "$rc:$got" in
    0:|0:*[!0-9]*) ;;
    0:*) printf '%s\n' "$got"; return 0 ;;
  esac
  echo "wall_scaled: the yardstick could not scale $1 s (exit $rc, said '$got'), so it stays $1 s unscaled" >&2
  printf '%s\n' "$1"
}

wall_took(){
  wall_at_least 0
}
