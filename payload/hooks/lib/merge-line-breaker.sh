#!/usr/bin/env bash

MAH_BREAKER_SECONDS=86400
MAH_ROOT=""; MAH_DIR=""; MAH_SCRIPT=""; MAH_BOUND=""
MAH_BREAKER_LOOK=""; MAH_UNTIL=""; MAH_WHY=""

mah_init(){
  MAH_ROOT="${MWR_LINE_DIR:-$HOME/.claude/state/merge-line}"
  MAH_DIR=""; MAH_SCRIPT="$2"; MAH_BOUND="$3"
  [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 1
  case "/$1/" in */./*|*/../*) return 1 ;; esac
  MAH_DIR="$MAH_ROOT/${1%%/*}/${1#*/}"
}

_mah_field(){
  local line
  [ -f "$1" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "$2 "*) printf '%s' "${line#"$2 "}"; return 0 ;; esac
  done < "$1" 2>/dev/null
  return 0
}

_mah_whole(){
  case "$1" in ''|*[!0-9]*|0?*) return 0 ;; esac
  [ "${#1}" -le "$2" ] || return 0
  printf '%s' "$1"
}

mah_breaker_look(){
  local f="$1" t="$2" u
  MAH_BREAKER_LOOK=none; MAH_UNTIL=""; MAH_WHY=""
  [ -e "$f" ] || return 0
  u="$(_mah_whole "$(_mah_field "$f" until)" 12)"
  MAH_WHY="$(_mah_field "$f" why)"
  if [ -z "$u" ] || [ "$u" -gt $(( t + MAH_BREAKER_SECONDS )) ]; then
    MAH_BREAKER_LOOK=unread
    return 0
  fi
  MAH_UNTIL="$u"
  if [ "$t" -ge "$u" ]; then MAH_BREAKER_LOOK=ended; else MAH_BREAKER_LOOK=standing; fi
  return 0
}

mah_why_said(){
  if [ -n "$MAH_WHY" ]; then printf 'Its breaker file records this reason: %s.' "${MAH_WHY%.}"
  else printf 'Its breaker file records no reason.'; fi
}
