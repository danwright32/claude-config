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
  out="$(st__git ls-remote "$ST_URL" "$ST_REF" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then st__said "where $ST_REF stands in $ST_SLUG" "$rc" "$out"; return 2; fi
  ST_TIP=""
  while IFS=$'\t' read -r s l; do [ "$l" = "$ST_REF" ] && ST_TIP="$s"; done <<< "$out"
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
st__commit(){
  local tree host="${SHARED_TURN_HOST:-$(this_mac_name 2>/dev/null)}"
  tree="$(git -C "$ST_WORK" hash-object -t tree -w --stdin < /dev/null 2>/dev/null)" || return 1
  GIT_AUTHOR_NAME="merge turn" GIT_AUTHOR_EMAIL="merge-turn@${host:-mac}.invalid" GIT_AUTHOR_DATE="@$1 +0000" \
  GIT_COMMITTER_NAME="merge turn" GIT_COMMITTER_EMAIL="merge-turn@${host:-mac}.invalid" GIT_COMMITTER_DATE="@$1 +0000" \
    git -C "$ST_WORK" -c commit.gpgsign=false commit-tree "$tree" \
      -m "merge turn of $ST_SLUG" \
      -m "$(printf 'holder %s\nkey %s\nhost %s\nttl %s\nsince %s\nrenewed %s\nnonce %s' \
        "$ST_MY_HOLDER" "$ST_MY_KEY" "${host:-unknown}" "$ST_MY_TTL" "$ST_MY_SINCE" "$1" "$ST_N")" 2>/dev/null
}
st__move(){
  local exp="$1" new="$2" spec rc=0
  if [ -n "$new" ]; then spec="$new:$ST_REF"; else spec=":$ST_REF"; fi
  ST_OUT="$(st__git push -q "--force-with-lease=$ST_REF:$exp" "$ST_URL" "$spec" 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] && return 0
  st__tip || { ST_ERR="the push was refused ($(printf '%s' "$ST_OUT" | tr '\n' ' ' | cut -c1-200)), and then $ST_ERR"; return 2; }
  [ "$ST_TIP" = "$new" ] && return 0
  [ "$ST_TIP" != "$exp" ] && return 1
  st__said "to move $ST_REF in $ST_SLUG" "$rc" "$ST_OUT"
  return 2
}

st_take(){
  local exp new
  st_read "$1" "${4:-0}" || return 2
  [ -z "$ST_MINE" ] || return 0
  [ -z "$ST_SHA" ] || [ -n "$ST_EXPIRED" ] || [ -n "$ST_OVER" ] || return 1
  exp="$ST_SHA"
  ST_MY_HOLDER="$2"; ST_MY_TTL="$3"; ST_MY_SINCE="$1"; ST_MY_KEY="$$.$RANDOM$RANDOM.$1"
  st__next; new="$(st__commit "$1")" || { ST_ERR="git could not make a lease commit"; ST_MY_KEY=""; return 2; }
  st__move "$exp" "$new"
  case $? in
    0) ST_MY_SHA="$new"; ST_RENEWED="$1"; return 0 ;;
    1) ST_MY_KEY=""; st_read "$1" "${4:-0}" || return 2; return 1 ;;
    *) ST_MY_TRY="$new"; return 2 ;;
  esac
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
