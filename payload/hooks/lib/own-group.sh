#!/usr/bin/env bash

OG_PID=""

og__settle() {
  [ -s "$1" ] || return 0
  perl -e 'my $p = getppid(); for (1 .. 100) { exit 0 if getpgrp($p) == $p; select(undef, undef, undef, 0.01) } exit 1' \
    </dev/null >/dev/null 2>&1 && : > "$1.led"
  return 0
}

og_start() {
  local said="$1" in="$2" out="$3" err="$4" was_on="" pid=""
  shift 4
  OG_PID=""
  case "$-" in *m*) was_on=1 ;; esac
  rm -f "$said.led" 2>/dev/null
  set -m
  { ( set +m; og__settle "$said"; "$@" ) < "$in" > "$out" 2> "$err" &
    pid=$!; } 2> "$said"
  [ -n "$was_on" ] || set +m
  OG_PID="$pid"
  [ -n "$OG_PID" ]
}

og_wait() {
  local pid="$1"
  wait "$pid" 2>/dev/null
}

og_said() {
  local line
  [ -s "$1" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      *": child setpgid ($2 to $2): Operation not permitted")
        [ -n "$2" ] && [ -e "$1.led" ] && continue ;;
    esac
    printf '%s\n' "$line" >&2
  done < "$1"
  return 0
}
