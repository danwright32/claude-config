#!/usr/bin/env bash

_ST_LIB="${BASH_SOURCE[0]%/*}"; [ "$_ST_LIB" != "${BASH_SOURCE[0]}" ] || _ST_LIB=.
# shellcheck source=whole-number.sh
. "$_ST_LIB/whole-number.sh" 2>/dev/null
# shellcheck source=this-mac.sh
. "$_ST_LIB/this-mac.sh" 2>/dev/null
ST_REF="refs/merge-turn/lease"
ST_TTL_DEFAULT=600; ST_TTL_MIN=60; ST_TTL_MAX=3600
ST_GIT_SECONDS="$(whole_above_zero "${SHARED_TURN_GIT_SECONDS:-}" 2>/dev/null)" || ST_GIT_SECONDS=30
ST_SLUG=""; ST_URL=""; ST_DIR=""; ST_WORK=""; ST_TOKEN="${ST_TOKEN:-}"; ST_ERR=""; ST_OUT=""
ST_SHA=""; ST_HOLDER=""; ST_KEY=""; ST_HOST=""; ST_TTL=0; ST_SEEN_AT=0; ST_KEY_AT=0; ST_LAPSE_AT=0
ST_EXPIRED=""; ST_OVER=""; ST_MINE=""; ST_TIP=""
ST_MY_SHA=""; ST_MY_TRY=""; ST_MY_KEY=""; ST_MY_HOLDER=""; ST_MY_TTL=0; ST_MY_SINCE=0; ST_RENEWED=0; ST_N=0
ST__READ_SHA=""
ST_LINE_REF="refs/merge-turn/line"
ST_LINE_TTL=""; ST_LINE_TTL_MAX=1200; ST_LINE_RENEW=120; ST_LINE_KEPT=1
ST_PLACE=""; ST_PLACE_SHA=""; ST_PLACE_AT=0
ST_AHEAD=0; ST_NEXT=""; ST_NEXT_HOST=""; ST_NEXT_SEEN=0; ST_NEXT_LAPSE=0
ST__LINE=""; ST__TOP=0; ST__LAPSED=""; ST__SWEPT=""; ST__AT=""
ST__NL=$'\n'

st_et(){ TZ=America/New_York date -r "$1" '+%-I:%M %p ET' 2>/dev/null || TZ=America/New_York date -d "@$1" '+%-I:%M %p ET' 2>/dev/null || printf 'epoch second %s' "$1"; }
st__num(){ case "$1" in ''|*[!0-9]*) return 1 ;; esac; }

st__git(){
  local env_args=(GIT_TERMINAL_PROMPT=0)
  [ -z "$ST_TOKEN" ] || env_args+=("GH_TOKEN=$ST_TOKEN")
  env "${env_args[@]}" perl -e '
    my $t = shift @ARGV; my $pid = fork(); exit 127 unless defined $pid;
    if ($pid == 0) { setpgrp(0, 0); exec @ARGV or exit 127; }
    my $timed = 0;
    $SIG{ALRM} = sub { $timed = 1; kill "TERM", -$pid; select(undef, undef, undef, 0.5); kill "KILL", -$pid; };
    alarm $t; waitpid($pid, 0); my $st = $?; alarm 0;
    exit 124 if $timed;
    exit($st & 127 ? 128 + ($st & 127) : $st >> 8);' "$ST_GIT_SECONDS" git -C "$ST_WORK" "$@"
}
st__said(){
  if [ "$2" -eq 124 ]; then ST_ERR="git did not answer within ${ST_GIT_SECONDS}s (SHARED_TURN_GIT_SECONDS) when asked $1"
  else ST_ERR="git exited $2 when asked $1: $(printf '%s' "$3" | tr '\n' ' ' | cut -c1-300)"; fi
}

st_open(){
  ST_SLUG="$1"; ST_URL="$2"; ST_DIR="$3"; ST_ERR=""
  mkdir -p "$ST_DIR" 2>/dev/null || { ST_ERR="its record folder $ST_DIR could not be made"; return 1; }
  [ -n "$ST_WORK" ] && [ -d "$ST_WORK" ] && return 0
  ST_WORK="$(mktemp -d "${TMPDIR:-/tmp}/shared-turn.XXXXXX" 2>/dev/null)" || { ST_ERR="no scratch folder could be made"; ST_WORK=""; return 1; }
  git init -q --bare "$ST_WORK" >/dev/null 2>&1 || { ST_ERR="git could not make a scratch repository in $ST_WORK"; return 1; }
}
st_close(){ [ -z "$ST_WORK" ] || rm -rf "$ST_WORK"; ST_WORK=""; }

st__tip(){
  local out rc=0 s l
  out="$(st__git ls-remote "$ST_URL" "$ST_REF" "$ST_LINE_REF/*" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then st__said "where $ST_REF stands in $ST_SLUG" "$rc" "$out"; return 2; fi
  ST_TIP=""; ST__LINE=""
  while IFS=$'\t' read -r s l; do
    case "$l" in
      "$ST_REF") ST_TIP="$s" ;;
      "$ST_LINE_REF"/*) ST__LINE="$ST__LINE${l#"$ST_LINE_REF"/} $s$ST__NL" ;;
    esac
  done <<< "$out"
  return 0
}

st__listed(){
  local name sha
  ST__AT=""
  while read -r name sha; do [ "$name" != "$1" ] || ST__AT="$sha"; done <<< "$ST__LINE"
}
st__place_parts(){
  local n ttl pr id
  IFS=_ read -r n ttl pr id PL_HOST <<< "$1"
  st__num "$n" && st__num "$ttl" && st__num "$pr" && st__num "$id" || return 1
  [ "${#n}" -le 15 ] && [ "${#ttl}" -le 15 ] && [ "${#pr}" -le 15 ] && [ "${#id}" -le 15 ] || return 1
  PL_N=$((10#$n)); PL_TTL=$((10#$ttl)); PL_PR=$((10#$pr)); PL_ID=$((10#$id))
  [ "$PL_TTL" -ge "$ST_TTL_MIN" ] || PL_TTL="$ST_TTL_MIN"
  [ "$PL_TTL" -le "$ST_LINE_TTL_MAX" ] || PL_TTL="$ST_LINE_TTL_MAX"
}
st__line_look(){
  local now="$1" name sha at rest old="$ST__NL" new="" l my_n=0 my_id=0 best_n="" best_id=0 f="$ST_DIR/line-seen"
  local PL_N PL_TTL PL_PR PL_ID PL_HOST
  ST_AHEAD=0; ST_NEXT=""; ST_NEXT_HOST=""; ST_NEXT_SEEN=0; ST_NEXT_LAPSE=0; ST__LAPSED=""; ST__TOP=0
  if [ -n "$ST_PLACE" ]; then
    st__listed "$ST_PLACE"; ST_PLACE_SHA="$ST__AT"
    if [ -n "$ST_PLACE_SHA" ] && st__place_parts "$ST_PLACE"; then my_n="$PL_N"; my_id="$PL_ID"; else ST_PLACE=""; fi
  fi
  if [ -z "$ST__LINE" ]; then [ ! -e "$f" ] || rm -f "$f"; return 0; fi
  while IFS= read -r l; do old="$old$l$ST__NL"; done 2>/dev/null < "$f"
  while read -r name sha; do
    [ -n "$name" ] && st__place_parts "$name" || continue
    [ "$PL_N" -le "$ST__TOP" ] || ST__TOP="$PL_N"
    [ "$name" != "$ST_PLACE" ] || continue
    at="$now"
    case "$old" in
      *"$ST__NL$name $sha "*)
        rest="${old#*"$ST__NL$name $sha "}"; rest="${rest%%"$ST__NL"*}"
        st__num "$rest" && [ "$rest" -le "$now" ] && at="$rest" ;;
    esac
    new="$new$name $sha $at$ST__NL"
    if [ $(( now - at )) -ge "$PL_TTL" ]; then ST__LAPSED="$ST__LAPSED $name:$sha"; continue; fi
    if [ -n "$ST_PLACE" ]; then
      [ "$PL_N" -lt "$my_n" ] || { [ "$PL_N" -eq "$my_n" ] && [ "$PL_ID" -lt "$my_id" ]; } || continue
    fi
    ST_AHEAD=$(( ST_AHEAD + 1 ))
    if [ -z "$best_n" ] || [ "$PL_N" -lt "$best_n" ] || { [ "$PL_N" -eq "$best_n" ] && [ "$PL_ID" -lt "$best_id" ]; }; then
      if [ "$PL_PR" -gt 0 ]; then ST_NEXT="#$PL_PR"; else ST_NEXT="a run that left no number"; fi
      best_n="$PL_N"; best_id="$PL_ID"; ST_NEXT_HOST="$PL_HOST"; ST_NEXT_SEEN="$at"; ST_NEXT_LAPSE=$(( at + PL_TTL ))
    fi
  done <<< "$ST__LINE"
  [ "$old" != "$ST__NL$new" ] || return 0
  printf '%s' "$new" > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" 2>/dev/null
  return 0
}

st__observe(){
  local a b c s_sha="" s_t="" k_key="" k_t="" f="$ST_DIR/seen"
  while read -r a b c; do
    case "$a" in sha) s_sha="$b"; s_t="$c" ;; key) k_key="$b"; k_t="$c" ;; esac
  done 2>/dev/null < "$f"
  if [ "$s_sha" = "$ST_SHA" ] && st__num "$s_t" && [ "$s_t" -le "$1" ]; then ST_SEEN_AT="$s_t"; else ST_SEEN_AT="$1"; fi
  if [ -n "$ST_KEY" ] && [ "$k_key" = "$ST_KEY" ] && st__num "$k_t" && [ "$k_t" -le "$1" ]; then ST_KEY_AT="$k_t"; else ST_KEY_AT="$1"; fi
  [ "$s_sha" = "$ST_SHA" ] && [ "$s_t" = "$ST_SEEN_AT" ] && [ "$k_key" = "${ST_KEY:--}" ] && [ "$k_t" = "$ST_KEY_AT" ] && return 0
  printf 'sha %s %s\nkey %s %s\n' "$ST_SHA" "$ST_SEEN_AT" "${ST_KEY:--}" "$ST_KEY_AT" > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" 2>/dev/null
  return 0
}

st__free(){ ST_SHA=""; ST_HOLDER=""; ST_KEY=""; ST_HOST=""; ST_TTL=0; ST__READ_SHA=""; }
st_read(){
  local now="$1" bound="${2:-0}" out rc=0 got l msg
  ST_ERR=""; ST_EXPIRED=""; ST_OVER=""; ST_MINE=""
  st__tip || return 2
  st__place_load
  st__line_look "$now"
  ST_SHA="$ST_TIP"
  [ -n "$ST_SHA" ] || { st__free; return 0; }
  if [ "$ST_SHA" != "$ST__READ_SHA" ]; then
    out="$(st__git fetch -q --no-tags --no-write-fetch-head "$ST_URL" "+$ST_REF:refs/seen/lease" 2>&1)" || rc=$?
    if [ "$rc" -ne 0 ]; then
      st__tip || return 2
      [ -n "$ST_TIP" ] || { st__free; return 0; }
      st__said "for the lease $ST_SHA in $ST_SLUG" "$rc" "$out"; return 2
    fi
    got="$(git -C "$ST_WORK" rev-parse -q --verify refs/seen/lease 2>/dev/null)"
    [ -n "$got" ] || { ST_ERR="git fetched the lease in $ST_SLUG but left no commit to read"; return 2; }
    ST_SHA="$got"; ST_HOLDER=""; ST_KEY=""; ST_HOST=""; ST_TTL=""
    msg="$(git -C "$ST_WORK" cat-file commit "$ST_SHA" 2>/dev/null)"
    while IFS= read -r l; do
      case "$l" in
        "holder "*) ST_HOLDER="${l#holder }" ;; "key "*) ST_KEY="${l#key }" ;;
        "host "*) ST_HOST="${l#host }" ;; "ttl "*) ST_TTL="${l#ttl }" ;;
      esac
    done <<< "$msg"
    st__num "$ST_TTL" || ST_TTL="$ST_TTL_DEFAULT"
    [ "$ST_TTL" -ge "$ST_TTL_MIN" ] || ST_TTL="$ST_TTL_MIN"
    [ "$ST_TTL" -le "$ST_TTL_MAX" ] || ST_TTL="$ST_TTL_MAX"
    ST__READ_SHA="$ST_SHA"
  fi
  [ "$ST_SHA" != "$ST_MY_SHA" ] || ST_MINE=1
  if [ -z "$ST_MINE" ] && [ -n "$ST_MY_TRY" ] && [ "$ST_SHA" = "$ST_MY_TRY" ]; then ST_MY_SHA="$ST_MY_TRY"; ST_MINE=1; fi
  ST_MY_TRY=""
  st__observe "$now"
  ST_LAPSE_AT=$(( ST_SEEN_AT + ST_TTL ))
  [ "$now" -lt "$ST_LAPSE_AT" ] || ST_EXPIRED=1
  if st__num "$bound" && [ "$bound" -gt 0 ] && [ $(( now - ST_KEY_AT )) -ge "$bound" ]; then ST_OVER=1; fi
  return 0
}

st__next(){ ST_N=$(( ST_N + 1 )); }
st__commit_text(){
  local tree host="$2"
  tree="$(git -C "$ST_WORK" hash-object -t tree -w --stdin < /dev/null 2>/dev/null)" || return 1
  GIT_AUTHOR_NAME="merge turn" GIT_AUTHOR_EMAIL="merge-turn@${host:-mac}.invalid" GIT_AUTHOR_DATE="@$1 +0000" \
  GIT_COMMITTER_NAME="merge turn" GIT_COMMITTER_EMAIL="merge-turn@${host:-mac}.invalid" GIT_COMMITTER_DATE="@$1 +0000" \
    git -C "$ST_WORK" -c commit.gpgsign=false commit-tree "$tree" -m "$3" -m "$4" 2>/dev/null
}
st__commit(){
  local host="${SHARED_TURN_HOST:-$(this_mac_name 2>/dev/null)}"
  st__commit_text "$1" "$host" "merge turn of $ST_SLUG" \
    "$(printf 'holder %s\nkey %s\nhost %s\nttl %s\nsince %s\nrenewed %s\nnonce %s' \
      "$ST_MY_HOLDER" "$ST_MY_KEY" "${host:-unknown}" "$ST_MY_TTL" "$ST_MY_SINCE" "$1" "$ST_N")"
}
st__move(){
  local exp="$1" new="$2" ref="${3:-$ST_REF}" spec rc=0
  if [ -n "$new" ]; then spec="$new:$ref"; else spec=":$ref"; fi
  ST_OUT="$(st__git push -q "--force-with-lease=$ref:$exp" "$ST_URL" "$spec" 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] && return 0
  st__tip || { ST_ERR="the push was refused ($(printf '%s' "$ST_OUT" | tr '\n' ' ' | cut -c1-200)), and then $ST_ERR"; return 2; }
  if [ "$ref" = "$ST_REF" ]; then ST__AT="$ST_TIP"; else st__listed "${ref#"$ST_LINE_REF"/}"; fi
  [ "$ST__AT" = "$new" ] && return 0
  [ "$ST__AT" != "$exp" ] && return 1
  st__said "to move $ref in $ST_SLUG" "$rc" "$ST_OUT"
  return 2
}

st__place_save(){
  [ -n "$ST_LINE_KEPT" ] || return 0
  if [ -n "$ST_PLACE" ]; then
    printf '%s %s\n' "$ST_PLACE" "$ST_PLACE_AT" > "$ST_DIR/place.$$" 2>/dev/null && mv -f "$ST_DIR/place.$$" "$ST_DIR/place" 2>/dev/null
  elif [ -e "$ST_DIR/place" ]; then rm -f "$ST_DIR/place"; fi
  return 0
}
st__place_load(){
  local name at PL_N PL_TTL PL_PR PL_ID PL_HOST
  [ -n "$ST_LINE_KEPT" ] && [ -z "$ST_PLACE" ] && [ -e "$ST_DIR/place" ] || return 0
  read -r name at 2>/dev/null < "$ST_DIR/place" || return 0
  st__place_parts "$name" && st__num "$at" || return 0
  ST_PLACE="$name"; ST_PLACE_SHA=""; ST_PLACE_AT="$at"
}
st_place_due(){ [ -z "$ST_PLACE" ] || [ "$1" -lt "$ST_PLACE_AT" ] || [ $(( $1 - ST_PLACE_AT )) -ge "$ST_LINE_RENEW" ]; }
st__holder_pr(){
  local pr=""
  case "$1" in *#*) pr="${1#*#}"; pr="${pr%%[!0-9]*}" ;; esac
  st__num "$pr" && [ "${#pr}" -le 15 ] || pr=0
  ST__PR=$((10#$pr))
}
st__place_own(){
  local PL_N PL_TTL PL_PR PL_ID PL_HOST
  st__place_load
  [ -n "$ST_PLACE" ] && st__place_parts "$ST_PLACE" || return 0
  st__holder_pr "$1"
  [ "$PL_PR" -ne "$ST__PR" ] || return 0
  st_place_leave || { ST_ERR="the place in line of #$PL_PR, which this run no longer waits for, could not be given up: $ST_ERR"; return 2; }
}
st_place_renew(){
  [ -n "$ST_PLACE" ] && st_place_due "$1" || return 0
  st__tip || return 2
  st__listed "$ST_PLACE"; ST_PLACE_SHA="$ST__AT"
  if [ -z "$ST_PLACE_SHA" ]; then ST_PLACE=""; st__place_save; return 0; fi
  st__place_keep "$1" "$2" ""
}
st__place_keep(){
  local now="$1" holder="$2" ttl="${ST_LINE_TTL:-$3}" new host="${SHARED_TURN_HOST:-$(this_mac_name 2>/dev/null)}"
  st_place_due "$now" || return 0
  if [ -z "$ST_PLACE" ]; then
    st__num "$ttl" || ttl="$ST_TTL_DEFAULT"
    [ "$ttl" -le "$ST_LINE_TTL_MAX" ] || ttl="$ST_LINE_TTL_MAX"
    st__holder_pr "$holder"
    ST_PLACE="$(( ST__TOP + 1 ))_${ttl}_${ST__PR}_$(( RANDOM * 1073741824 + RANDOM * 32768 + RANDOM ))_${host//[!A-Za-z0-9-]/-}"
    ST_PLACE_SHA=""; ST_PLACE_AT=0
  fi
  st__next
  new="$(st__commit_text "$now" "$host" "a place in line for the merge turn of $ST_SLUG" "$(printf 'holder %s\nhost %s\nrenewed %s\nnonce %s' "$holder" "${host:-unknown}" "$now" "$ST_N")")" \
    || { ST_ERR="git could not make a commit for its place in line"; return 2; }
  st__move "$ST_PLACE_SHA" "$new" "$ST_LINE_REF/$ST_PLACE"
  case $? in
    0) ST_PLACE_SHA="$new"; ST_PLACE_AT="$now"; st__place_save; return 0 ;;
    1) ST_PLACE=""; ST_PLACE_SHA=""; st__place_save; return 0 ;;
  esac
  ST_ERR="its place in line for it could not be written: $ST_ERR"
  st__place_save
  return 2
}
st_place_leave(){
  local rc
  st__place_load
  [ -n "$ST_PLACE" ] || return 0
  st__move "$ST_PLACE_SHA" "" "$ST_LINE_REF/$ST_PLACE"; rc=$?
  if [ "$rc" -eq 1 ] && [ -n "$ST__AT" ]; then
    ST_PLACE_SHA="$ST__AT"; st__move "$ST_PLACE_SHA" "" "$ST_LINE_REF/$ST_PLACE"; rc=$?
  fi
  [ "$rc" -ne 2 ] || return 2
  ST_PLACE=""; ST_PLACE_SHA=""; st__place_save
}
st__sweep(){
  local one
  for one in $ST__LAPSED; do
    case " $ST__SWEPT " in *" $one "*) continue ;; esac
    ST__SWEPT="$ST__SWEPT $one"
    st__move "${one##*:}" "" "$ST_LINE_REF/${one%:*}" || true
  done
  ST_ERR=""
}

st_free_now(){ [ -z "$ST_SHA" ] || [ -n "$ST_EXPIRED" ] || [ -n "$ST_OVER" ]; }
st_take(){
  local exp new
  st__place_own "$2" || return 2
  st_read "$1" "${4:-0}" || return 2
  [ -z "$ST_MINE" ] || { st_place_leave || true; return 0; }
  st__sweep
  if st_free_now && [ "$ST_AHEAD" -eq 0 ]; then
    exp="$ST_SHA"
    ST_MY_HOLDER="$2"; ST_MY_TTL="$3"; ST_MY_SINCE="$1"; ST_MY_KEY="$$.$RANDOM$RANDOM.$1"
    st__next; new="$(st__commit "$1")" || { ST_ERR="git could not make a lease commit"; ST_MY_KEY=""; return 2; }
    st__move "$exp" "$new"
    case $? in
      0) ST_MY_SHA="$new"; ST_RENEWED="$1"; st_place_leave || true; return 0 ;;
      1) ST_MY_KEY=""; st_read "$1" "${4:-0}" || return 2 ;;
      *) ST_MY_TRY="$new"; return 2 ;;
    esac
  fi
  st__place_keep "$1" "$2" "$3" || return 2
  return 1
}
st__settle(){
  [ -n "$ST_MY_TRY" ] || return 0
  st__tip || return 2
  [ "$ST_TIP" != "$ST_MY_TRY" ] || ST_MY_SHA="$ST_MY_TRY"
  ST_MY_TRY=""
}
st_renew(){
  local new
  st__settle || return 2
  [ -n "$ST_MY_SHA" ] || return 1
  st__next; new="$(st__commit "$1")" || { ST_ERR="git could not make a lease commit"; return 2; }
  st__move "$ST_MY_SHA" "$new"
  case $? in
    0) ST_MY_SHA="$new"; ST_RENEWED="$1"; return 0 ;;
    1) ST_MY_SHA=""; ST_MY_KEY=""; return 1 ;;
    *) ST_MY_TRY="$new"; return 2 ;;
  esac
}
st_leave(){
  local rc
  st__settle || return 2
  [ -n "$ST_MY_SHA" ] || return 0
  st__move "$ST_MY_SHA" ""; rc=$?
  ST_MY_SHA=""; ST_MY_KEY=""
  return "$rc"
}
st_save(){ printf '%s %s %s %s %s %s\n%s\n' "${ST_MY_SHA:--}" "${ST_MY_KEY:--}" "$ST_MY_TTL" "$ST_MY_SINCE" "$ST_RENEWED" "${ST_MY_TRY:--}" "$ST_MY_HOLDER" > "$1.$$" 2>/dev/null && mv -f "$1.$$" "$1"; }
st_load(){
  local s k t si r tr h
  { read -r s k t si r tr; IFS= read -r h; } 2>/dev/null < "$1" || return 1
  [ "$s" != - ] || s=""; [ "${tr:--}" != - ] || tr=""
  { [ "${#s}" -ge 40 ] || [ "${#tr}" -ge 40 ]; } && st__num "$t" && st__num "$si" && st__num "$r" || return 1
  ST_MY_SHA="$s"; ST_MY_TRY="$tr"; ST_MY_KEY="$k"; ST_MY_TTL="$t"; ST_MY_SINCE="$si"; ST_RENEWED="$r"; ST_MY_HOLDER="$h"
}
