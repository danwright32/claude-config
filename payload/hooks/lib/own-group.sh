#!/usr/bin/env bash

OG_PID=""
OG__HELD=""

og__settle() {
  [ -s "$1" ] || return 0
  perl -e 'my $p = getppid(); for (1 .. 100) { if (getpgrp($p) == $p) { print "$p\n"; exit 0 } select(undef, undef, undef, 0.01) } exit 1' \
    </dev/null > "$1.led" 2>/dev/null
  return 0
}

og_restore() {
  [ -n "$OG__HELD" ] || return 0
  exec 2>&9 9>&-
  OG__HELD=""
}

og_start() {
  local said="$1" in="$2" out="$3" err="$4" was_on="" pid=""
  shift 4
  OG_PID=""
  exec 9>&2 || return 1
  OG__HELD=1
  if ! exec 2> "$said"; then
    exec 9>&-
    OG__HELD=""
    return 1
  fi
  case "$-" in *m*) was_on=1 ;; esac
  set -m
  ( set +m; og__settle "$said"; "$@" ) < "$in" > "$out" 2> "$err" 9>&- &
  pid=$!
  [ -n "$was_on" ] || set +m
  og_restore
  OG_PID="$pid"
  [ -n "$OG_PID" ]
}

og_wait() {
  local pid="$1"
  wait "$pid" 2>/dev/null
}

og_said() {
  local line led=""
  [ -s "$1" ] || return 0
  [ -n "$2" ] && read -r led 2>/dev/null < "$1.led"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      *": child setpgid ($2 to $2): Operation not permitted")
        [ -n "$2" ] && [ "$led" = "$2" ] && continue ;;
    esac
    printf '%s\n' "$line" >&2
  done < "$1"
  return 0
}
