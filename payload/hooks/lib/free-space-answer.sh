#!/usr/bin/env bash

fs_match() { [[ $1 =~ $2 ]] && return 0; local LC_ALL=C; [[ $1 =~ $2 ]]; }

fs_setup() {
  FS_CHECK="$1/check-free-space.sh"
  FS_DIR="${FREE_SPACE_NUDGE_STATE_DIR:-${TMPDIR:-/tmp}/claude-free-space-nudge}"
  FS_CACHE="$FS_DIR/last-check"
  FS_NOW="${FREE_SPACE_NOW:-$(date +%s)}"
  case "$FS_NOW" in ''|*[!0-9]*) FS_NOW="$(date +%s)" ;; esac
  answer=""; verdict=""
  [ -f "$FS_CHECK" ]
}

fs_reuse() {
  local seconds="$1" all head at was text
  [ -f "$FS_CACHE" ] || return 1
  all="$(< "$FS_CACHE")" 2>/dev/null || return 1
  head="${all%%$'\n'*}"; at="${head%% *}"; was="${head#* }"
  case "$all" in *$'\n'*) text="${all#*$'\n'}" ;; *) text="" ;; esac
  case "$at:$was" in *[!0-9:]*|:*|*:) return 1 ;; esac
  [ "$FS_NOW" -ge "$at" ] && [ $(( FS_NOW - at )) -lt "$seconds" ] || return 1
  answer="$text"; verdict="$was"
}

fs_measure() {
  answer="$(bash "$FS_CHECK" 2>&1)"; verdict=$?
  [ -d "$FS_DIR" ] || mkdir -p "$FS_DIR" 2>/dev/null
  { printf '%s %s\n%s' "$FS_NOW" "$verdict" "$answer" > "$FS_CACHE.$$" && mv -f "$FS_CACHE.$$" "$FS_CACHE"; } 2>/dev/null \
    || rm -f "$FS_CACHE.$$" 2>/dev/null
}

fs_hearer_files() {
  FS_FILES=("$FS_DIR/$1" "$FS_DIR/$1-tool" "$FS_DIR/$1"-agent-*)
}

fs_recovered() {
  local file
  fs_match "$1" '"session_id"[[:space:]]*:[[:space:]]*"([^"]+)"' || return 0
  fs_hearer_files "${BASH_REMATCH[1]//[^A-Za-z0-9]/_}"
  for file in "${FS_FILES[@]}"; do
    [ -f "$file" ] || continue
    if [ "$verdict" -eq 5 ] && fs_read "${file##*/}"; then
      case " $fs_kinds " in *" 5 "*) printf '%s' "- 5" > "$file" 2>/dev/null; continue ;; esac
    fi
    rm -f "$file" 2>/dev/null
  done
  return 0
}

fs_session() {
  local session
  session="$(printf '%s' "$1" | python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
except Exception:
    d = {}
print(d.get("session_id") or d.get("transcript_path") or "")
' 2>/dev/null || true)"
  [ -n "$session" ] || session="no-session"
  printf '%s' "$session" | tr -c 'A-Za-z0-9' '_'
}

fs_level() {
  local gb=""
  case "$answer" in
    *" GB free on "*)
      gb="${answer%% GB free on *}"
      gb="${gb##* }"
      gb="${gb%%.*}"
      ;;
    *" MB free on "*|*" KB free on "*) gb=0 ;;
  esac
  fs_kind="$verdict"; fs_band="-"
  [ "$verdict" -eq 5 ] && return 0
  case "$gb" in ''|*[!0-9]*) ;; *) fs_band=$((gb / 5)) ;; esac
  case "$answer" in *"Swap holds "*) fs_kind="$fs_kind-swap" ;; esac
}

fs_read() {
  fs_lowest="-"; fs_kinds=""
  [ -f "$FS_DIR/$1" ] || return 1
  local was; was="$(< "$FS_DIR/$1")" 2>/dev/null
  case "$was" in *" "*) ;; *) return 1 ;; esac
  fs_lowest="${was%% *}"; fs_kinds="${was#* }"
  case "$fs_lowest" in -) ;; ''|*[!0-9]*) fs_lowest="-"; fs_kinds=""; return 1 ;; esac
}

fs_told() {
  fs_read "$1" || return 1
  case " $fs_kinds " in *" $fs_kind "*) ;; *) return 1 ;; esac
  [ "$fs_band" = "-" ] && return 0
  [ "$fs_lowest" != "-" ] && [ "$fs_band" -ge "$fs_lowest" ]
}

fs_tell() {
  mkdir -p "$FS_DIR" 2>/dev/null
  fs_read "$1"
  case " $fs_kinds " in *" $fs_kind "*) ;; *) fs_kinds="${fs_kinds:+$fs_kinds }$fs_kind" ;; esac
  if [ "$fs_band" != "-" ] && { [ "$fs_lowest" = "-" ] || [ "$fs_band" -lt "$fs_lowest" ]; }; then fs_lowest="$fs_band"; fi
  printf '%s %s' "$fs_lowest" "$fs_kinds" > "$FS_DIR/$1" 2>/dev/null || true
}
