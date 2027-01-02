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
  local room=""
  answer="$(FREE_SPACE_SAY_ROOM=1 bash "$FS_CHECK" 2>&1)"; verdict=$?
  if [[ "$answer" =~ (^|$'\n')'GiB above the floor: '([0-9]+)$ ]]; then
    room="${BASH_REMATCH[2]}"
    answer="${answer%"${BASH_REMATCH[0]}"}"
  fi
  [ -d "$FS_DIR" ] || mkdir -p "$FS_DIR" 2>/dev/null
  { printf '%s %s\n%s' "$FS_NOW" "$verdict" "$answer" > "$FS_CACHE.$$" && mv -f "$FS_CACHE.$$" "$FS_CACHE"; } 2>/dev/null \
    || rm -f "$FS_CACHE.$$" 2>/dev/null
  fs_settle "$room"
}

fs_settle() {
  local room="$1" record="$FS_DIR/healthy-since" since="" healthy=no
  local clear_gb="${FREE_SPACE_NUDGE_CLEAR_GB:-5}" clear_seconds="${FREE_SPACE_NUDGE_CLEAR_SECONDS:-1800}"
  case "$clear_gb" in ''|*[!0-9]*) clear_gb=5 ;; esac
  case "$clear_seconds" in ''|*[!0-9]*) clear_seconds=1800 ;; esac
  case "$verdict" in 0|5) healthy=yes ;; 3|4) ;; *) return 0 ;; esac
  [ "$verdict" -ne 0 ] || fs_forget_told swap
  if [ "$healthy" = yes ] && [ -n "$room" ] && [ "$room" -ge "$clear_gb" ]; then
    fs_forget_told disk
    [ ! -e "$record" ] || rm -f "$record" 2>/dev/null
    return 0
  fi
  [ ! -f "$record" ] || IFS= read -r since 2>/dev/null < "$record" || [ -n "$since" ] || since=""
  case "$since" in *[!0-9]*) since="" ;; esac
  [ -z "$since" ] || [ "$since" -le "$FS_NOW" ] || since=""
  if [ -n "$since" ] && [ $((FS_NOW - since)) -ge "$clear_seconds" ]; then fs_forget_told disk; fi
  if [ "$healthy" = no ]; then
    [ ! -e "$record" ] || rm -f "$record" 2>/dev/null
  elif [ -z "$since" ]; then
    printf '%s\n' "$FS_NOW" 2>/dev/null > "$record"
  fi
  return 0
}

fs_forget_told() {
  local file was kinds keep swap gone=()
  for file in "$FS_DIR"/*; do
    [ -f "$file" ] || continue
    case "${file##*/}" in last-check*|healthy-since) continue ;; esac
    was=""; IFS= read -r was 2>/dev/null < "$file"
    kinds=" ${was#* } "; keep=""; swap=no
    case "$kinds" in *" 5 "*) swap=yes ;; esac
    if [ "$1" = disk ]; then
      [ "$swap" = no ] || keep="- 5"
    else
      [ "$swap" = yes ] || continue
      kinds="${kinds/ 5 / }"; kinds="${kinds% }"
      [ -z "$kinds" ] || keep="${was%% *}$kinds"
    fi
    if [ -n "$keep" ]; then
      [ "$was" = "$keep" ] || printf '%s' "$keep" 2>/dev/null > "$file"
      continue
    fi
    gone+=("$file")
  done
  [ "${#gone[@]}" -eq 0 ] || rm -f "${gone[@]}" 2>/dev/null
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
